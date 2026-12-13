-- HAMR events: a named event anyone in the guild can start (its creator's rank is shown with it), shared with every
-- guildie running the addon. Starting one tracks your group for it: everyone in it goes on the event's list and stays
-- on it (people swap raids to change layers, so the list only grows), with a mark for anyone who had raid assist.
--
-- An event has raids. Each group you track is one raid, remembered with everyone who was ever in it, so an officer who
-- builds several raids (one after another, to keep everyone on one layer) can disband one and rebuild it: Rebuild
-- invites its people back, Invite missing fills a raid that lost some. A group is recognised as one of the event's
-- raids when most of it was in that raid; otherwise it's the event's next raid. Each tracked raid tells the others how
-- many it has right now, so the event shows one live total. "Copy for the site" gives a list the event page's "Who was
-- there" box takes as it is; the Raid list tab stays for doing it by hand. Ended events stay here to look back on.
--
-- Shared over the guild's addon channel (prefix HAMR, see HAMR.lua), one message per line of tab-separated fields:
--   E  id  title  by  rank  created  status  changed  changedBy  kind  ticked
--                                                                    an event, or its new status: the latest change wins;
--                                                                    kind cta/hw (blank: older copies), ticked "who:when"
--                                                                    once someone added its ticks to the notes
--   P  id  name,name*,...                                            people seen (* had raid assist): lists only grow
--   R  id  raid  name,name,...                                       who was in one of its raids ("Name:time"): grows
--   L  id  leader  count  raid                                       a tracked raid's size now (0: closed), every minute
--   F  id  officer  count  marker  in  layer                         an officer filling raids for it (-1: stopped):
--                                                                      count is in the raid + invites out, in is in it,
--                                                                      layer "zone:uid" from a creature's id (blank: unknown)
--   W  id  name,name,...                                             taken off the waiting list (invited)
--   H  id  name,name,...                                             asked, didn't fit in a full raid: waiting
--   B  id  Name:cta:hw,...                                           the notes' counts when the event was made (Add
--                                                                      ticks counts from them); the first value kept
-- An addon that logs in asks with Q (HAMR.lua); the others whisper it what's open or changed lately. Messages go out
-- through a queue, a few at once and then one a second; one the game reports as throttled waits and goes again.
-- Invites go out one at a time, a little apart, and slow down if the game complains.

local _, ns = ...
if not (ns and ns.addTab) then return end

local ORANGE, GREY, GOLD, GREEN = ns.ORANGE, ns.GREY, ns.GOLD, ns.GREEN
local SHOWN = 5               -- events listed at once (scroll for more)
local LIVE_FOR = 150          -- seconds a raid's count is believed without news (it repeats it every BEAT)
local BEAT = 60
local SCAN = 10               -- how often a tracked raid's members are read, besides when the group changes
local SHARE_DAYS = 3          -- ended events whispered to someone logging in, if changed this recently
local KEEP_DAYS = 120         -- ended events forgotten after this
local MAX_TITLE = 48
local MAX_MESSAGE = 250       -- the game's limit is 255
local INVITE_GAP = 0.4        -- seconds between invites, doubled (up to 3) whenever the game complains
local RAID_MAX = 40           -- when a raid counts as full: the options' raid size (40 unless changed), or /hamr testcap
local testCap = nil
local function setCap() RAID_MAX = testCap or ns.raidCap or 40 end

local function store()
  local d = ns.db()
  d.events = type(d.events) == "table" and d.events or {}
  d.tied = type(d.tied) == "table" and d.tied or {}       -- character -> the event their group is tracked for
  d.raid = type(d.raid) == "table" and d.raid or {}       -- character -> which of that event's raids their group is
  d.rfd = type(d.rfd) == "table" and d.rfd or {}          -- event -> true/false: taking asks on your side
  d.saved = type(d.saved) == "table" and d.saved or {}    -- character -> saved groups, newest first (Save group, Disband)
  return d
end
local function events() return store().events end
local function me() return UnitName("player") or "?" end
-- The keyword tick (RFD unless the options change it): this officer takes asks for this event (whoever whispers or
-- says the keyword is invited). Each officer ticks it for themselves, on the raid leader's word: it starts off,
-- and it unticks itself when your raid is full (unless the options say not to). Rebuild, Invite missing and
-- Invite all don't need it. The options' Raid invites switch turns all of it off.
local function keyword() return ns.keyword or "RFD" end
local function rfdOn(e)
  if ns.raidInvites == false then return false end
  return store().rfd[e.id] == true          -- off until the officer ticks it, whatever the event is called
end
local function tiedId() return store().tied[me()] end
local function clean(s, n) return ns.trim((tostring(s or ""):gsub("[\t\r\n|]", " "))):sub(1, n) end      -- | starts the game's text codes
local function count(t) local n = 0 for _ in pairs(t) do n = n + 1 end return n end

---------------------------------------------------------------------------------------------------------------------
-- Ranks and who's online, from the guild roster: the creator's rank comes from our own roster when we can see them, so
-- it can't be faked.

-- Forever's names have a surname: the roster and raid list say "Uthark Wintersworn", but the character's own name,
-- the one the game whispers from and invites by, is "Uthark". So people are matched by their first word (keeping a
-- realm: retail's "Name-Realm" has no space), stored with the fullest name seen, and invited by the first word.
local function firstWord(s) s = tostring(s or "") return s:match("^(%S+)") or s end
local function nameKey(n) return ns.lower(firstWord(n)) end
local inviteName          -- below, once fullName is there
-- First names aren't unique on Forever: CBH's roster (2026-12-02) had 15 pairs, a General and a Beardling among them
-- ("Drogar Firetips", "Drogar Skybreaker"). who.full is my whole name, from the roster's GUIDs; who.same is every
-- member by first name, so a shared one can still be told apart.
local who = { full = nil, same = {} }
local function isMe(n)
  n = tostring(n or "")
  if who.full and n:find(" ", 1, true) then return ns.lower(n) == ns.lower(who.full) end
  return nameKey(n) == nameKey(me())
end

local ranks, online, byKey, rankIdx, ranksAt = {}, {}, {}, {}, -100
local function readRoster()
  if GetTime() - ranksAt <= 30 then return end
  ranks, online, byKey, rankIdx, ranksAt, who.same, who.whole = {}, {}, {}, {}, GetTime(), {}, false
  local myGuid = UnitGUID and UnitGUID("player")
  for i = 1, (GetNumGuildMembers() or 0) do
    local n, r, ri, _, _, _, _, _, isOnline, _, class, _, _, _, _, _, guid = GetGuildRosterInfo(i)
    if n and r then
      local on = isOnline and true or false
      for _, k in ipairs({ ns.lower(n), ns.lower(ns.shortName(n)), nameKey(n), nameKey(ns.shortName(n)) }) do
        if ranks[k] == nil then ranks[k], online[k] = r, on end
      end
      if not on then who.whole = true end          -- offline members are listed too: the whole guild was read
      rankIdx[ns.lower(ns.shortName(n))] = tonumber(ri)
      local k = nameKey(ns.shortName(n))
      byKey[k] = (byKey[k] == nil) and ns.shortName(n) or false      -- false: two members share that first name
      who.same[k] = who.same[k] or {}
      table.insert(who.same[k], { name = ns.shortName(n), on = on, class = class })
      if guid and myGuid and guid == myGuid then who.full = ns.shortName(n) end
    end
  end
end
local function rankOf(name)
  if not name then return nil end
  readRoster()
  return ranks[ns.lower(name)] or ranks[ns.lower(ns.shortName(name))] or ranks[nameKey(ns.shortName(name))]
end
-- Left the guild: not on a roster that lists offline members too (a roster of only who's online proves nothing).
function who.left(name)
  if not name or rankOf(name) then return false end
  return who.whole == true
end
local function isOffline(name)          -- only when the roster says so: someone outside the guild is worth a try
  readRoster()
  local v = online[ns.lower(name)]
  if v == nil then v = online[nameKey(name)] end
  return v == false
end
-- The rank's place in the guild (0: Guild Master), by full name, or by first name when only one member has it.
local function rankIndexOf(name)
  readRoster()
  local full = ns.lower(ns.shortName(name))
  if rankIdx[full] then return rankIdx[full] end
  local only = byKey[nameKey(full)]
  return only and rankIdx[ns.lower(only)] or nil
end
-- The guild roster's full name for "Uthark". When two members share it: the one online (not me), of the asker's
-- class when a whisper's GUID tells us; still two, the first name stays (the invite watch says it didn't arrive).
local function fullName(name, guid)
  if tostring(name):find(" ", 1, true) then return name end
  readRoster()
  local k = nameKey(name)
  if byKey[k] ~= false then return byKey[k] or name end
  local class = guid and GetPlayerInfoByGUID and select(2, GetPlayerInfoByGUID(guid))
  local pick
  for _, m in ipairs(who.same[k] or {}) do
    if m.on and m.name ~= who.full and (not class or m.class == class) then
      if pick then return name end
      pick = m.name
    end
  end
  return pick or name
end
-- The name an invite goes to: the whole name the guild roster has. On WoW Forever a character is "First Surname"
-- and an invite to just "First" never arrives (Overlord invites with the whole name; HAMR used the first name until
-- 0.9.0's test in game, 2026-12-01). On retail it's "Name-Realm", whole too.
inviteName = function(n) return fullName(n) end

---------------------------------------------------------------------------------------------------------------------
-- Sending: a few at once, then one a second. A newer count for a raid replaces one still waiting to go. Retail tells
-- us when a message was throttled: it goes back in front, and the queue rests a couple of seconds.

local queue, tokens, lastFill = {}, 5, 0
local slow = {}          -- B lines (a snapshot of the notes): only when nothing else waits, keeping tokens in hand
local throttles = {}
if Enum and Enum.SendAddonMessageResult then
  for _, k in ipairs({ "AddonMessageThrottle", "ChannelThrottle" }) do
    if Enum.SendAddonMessageResult[k] then throttles[Enum.SendAddonMessageResult[k]] = true end
  end
end
local pump = CreateFrame("Frame")
pump:Hide()
local function refill()
  local t = GetTime()
  tokens, lastFill = math.min(5, tokens + (t - lastFill)), t
end
pump:SetScript("OnUpdate", function(self)
  refill()
  while tokens >= 1 and queue[1] do
    tokens = tokens - 1
    local m = table.remove(queue, 1)
    local _, result = ns.sendAddon(m[1], m[2], m[3])
    if throttles[result] then
      table.insert(queue, 1, m)
      tokens = -2            -- about three seconds before the next try
      break
    end
  end
  if not queue[1] and slow[1] and tokens >= 4 then          -- one at a time, with room left for anything urgent
    tokens = tokens - 1
    local m = table.remove(slow, 1)
    local _, result = ns.sendAddon(m[1], m[2], m[3])
    if throttles[result] then table.insert(slow, 1, m); tokens = -2 end
  end
  if not queue[1] and not slow[1] then self:Hide() end
end)

-- During a rush (dozens joining in a minute) every join adds a P and an R line: ones still waiting for the same list
-- are merged, and an officer's F (which raid takes the next ask) goes ahead of everything, so the others hear at once.
local function send(message, channel, target)
  local kind = message:sub(1, 2)
  if kind == "B\t" then
    slow[#slow + 1] = { message, channel, target }
    if not pump:IsShown() then refill() end
    pump:Show()
    return
  elseif kind == "L\t" then
    local key = message:match("^(L\t[^\t]*\t[^\t]*\t)")
    for i, m in ipairs(queue) do
      if m[2] == channel and m[1]:sub(1, #key) == key then queue[i] = { message, channel, target } return end
    end
  elseif kind == "RW" then                  -- Warn all raids: ahead of everything
    if not pump:IsShown() then refill() end
    table.insert(queue, 1, { message, channel, target })
    pump:Show()
    return
  elseif kind == "F\t" then
    local key = message:match("^(F\t[^\t]*\t)")
    for i = #queue, 1, -1 do
      if queue[i][2] == channel and queue[i][1]:sub(1, #key) == key then table.remove(queue, i) end
    end
    if not pump:IsShown() then refill() end
    table.insert(queue, 1, { message, channel, target })
    pump:Show()
    return
  elseif kind == "P\t" or kind == "R\t" then
    local head, items = message:match(kind == "P\t" and "^(P\t[^\t]*\t)(.*)$" or "^(R\t[^\t]*\t[^\t]*\t)(.*)$")
    if head and items ~= "" then
      for i, m in ipairs(queue) do
        if m[2] == channel and m[3] == target and m[1]:sub(1, #head) == head and #m[1] + 1 + #items <= MAX_MESSAGE then
          queue[i] = { m[1] .. "," .. items, channel, target }
          return
        end
      end
    end
  end
  if not pump:IsShown() then refill() end
  queue[#queue + 1] = { message, channel, target }
  pump:Show()
end

local function eventLine(e)
  return table.concat({ "E", e.id, e.title, e.by, e.rank or "", e.created, e.status, e.changed, e.changedBy or "",
                        e.kind or "", e.ticked or "" }, "\t")
end

-- Splits a list of names over as many messages as it takes.
local function chunked(head, items)
  local out, cur, len = {}, {}, #head
  for _, item in ipairs(items) do
    if #cur > 0 and len + #item + 1 > MAX_MESSAGE then
      out[#out + 1] = head .. table.concat(cur, ",")
      cur, len = {}, #head
    end
    cur[#cur + 1] = item
    len = len + #item + 1
  end
  if #cur > 0 then out[#out + 1] = head .. table.concat(cur, ",") end
  return out
end

local function peopleLines(e, names)
  local items = {}
  for i, n in ipairs(names) do items[i] = n .. ((e.people[n] and e.people[n].assist) and "*" or "") end
  return chunked("P\t" .. e.id .. "\t", items)
end

local function raidLines(e, key, names)
  return chunked("R\t" .. e.id .. "\t" .. key .. "\t", names)
end

---------------------------------------------------------------------------------------------------------------------
-- Each event belongs to one guild: HAMRDB is shared by all the account's characters, and a character only sees and
-- shares its own guild's events. Events from before this have no guild yet: they go to the guild their creator is in,
-- as soon as a character in that guild sees the roster.

local function guildName()
  local g = GetGuildInfo and GetGuildInfo("player")
  return (g and g ~= "") and g or nil
end

local function belongs(e)
  local g = guildName()
  if not (g and e) then return false end
  if e.guild then return e.guild == g end
  if rankOf(e.by) then e.guild = g return true end
  return false
end

---------------------------------------------------------------------------------------------------------------------
-- The events, their lists and raids. Merging is simple on purpose: the latest status change wins, and people only
-- get added. A deleted event stays as a short record (no names), so another officer's copy can't bring it back.

local function upsert(id, title, by, rank, created, status, changed, changedBy, kind, ticked)
  created, changed = tonumber(created), tonumber(changed)
  kind = (kind == "cta" or kind == "hw") and kind or nil
  ticked = (type(ticked) == "string" and ticked:match("^[^:]+:%d+$")) and clean(ticked, 60) or nil
  if not (id and id ~= "" and created and changed) or (status ~= "open" and status ~= "archived" and status ~= "deleted") then return nil end
  title = clean(title, MAX_TITLE)
  if title == "" then return nil end
  local e = events()[id]
  if not e then
    e = { id = clean(id, 60), title = title, by = clean(by, 40), rank = clean(rank, 30), created = created, people = {},
          raids = {}, status = status, changed = changed, changedBy = clean(changedBy, 40), guild = guildName(),
          kind = kind, ticked = ticked }
    events()[e.id] = e
    return e, true
  end
  if e.status == "deleted" then return e, false end          -- deleted stays deleted
  e.kind = e.kind or kind                                     -- set when it's made; a copy that didn't know learns it
  if changed > (e.changed or 0) then
    e.status, e.changed, e.changedBy = status, changed, clean(changedBy, 40)
    e.ticked = ticked or e.ticked                             -- once added, never taken back by an older copy's line
    if status == "deleted" then e.people, e.raids = {}, {} end
    return e, true
  end
  return e, false
end

-- Adds "Name" or "Name*" (had assist). Returns who was new, or newly had assist, to pass on.
local function addPeople(e, items, at)
  local fresh = {}
  for _, item in ipairs(items) do
    local name, star = ns.trim(tostring(item)):match("^(.-)(%*?)$")
    name = ns.trim(name or "")
    if name ~= "" and not name:find("[,|\t\r\n]") then
      local p = e.people[name]
      local new = not p
      if new then p = { at = at }; e.people[name] = p end
      if star == "*" and not p.assist then p.assist, new = true, true end
      if new then fresh[#fresh + 1] = name end
    end
  end
  return fresh
end

-- A raid's key is "whoever started it:when", the same in every officer's copy.
local function raidOf(e, key)
  e.raids = type(e.raids) == "table" and e.raids or {}
  key = clean(key, 60)
  local r = e.raids[key]
  if r then return r end
  local by, at = key:match("^(.+):(%d+)$")
  if not by then return nil end
  r = { key = key, by = by, at = tonumber(at), people = {} }
  e.raids[key] = r
  return r
end

local function addToRaid(r, names)
  local fresh = {}
  for _, name in ipairs(names) do
    name = ns.trim((tostring(name):gsub("%*$", "")))
    if name ~= "" and not name:find("[,|\t\r\n]") and not r.people[name] then r.people[name] = true; fresh[#fresh + 1] = name end
  end
  return fresh
end

local function raidSize(r)
  local seen, n = {}, 0
  for name in pairs(r.people) do local k = nameKey(name) if not seen[k] then seen[k], n = true, n + 1 end end
  return n
end

-- The event's raids in the order they were started: Raid 1, Raid 2...
local function raidList(e)
  local list = {}
  for _, r in pairs(e.raids or {}) do list[#list + 1] = r end
  table.sort(list, function(a, b) if a.at ~= b.at then return a.at < b.at end return a.key < b.key end)
  return list
end

local function assists(e)
  local list = {}
  for name, p in pairs(e.people) do if p.assist then list[#list + 1] = name end end
  table.sort(list)
  return list
end

-- Live counts: event id -> raid leader -> { leader, count, raid, at }. Keyed by the raid's leader, so two officers who
-- track the same raid count it once.
local live = {}

local function setLive(id, leader, n, raid)
  if not (id and leader) then return end
  live[id] = live[id] or {}
  if (tonumber(n) or 0) > 0 then live[id][leader] = { leader = leader, count = tonumber(n), raid = raid, at = GetTime() }
  else live[id][leader] = nil end
end

local function liveOf(e)
  local total, raids, t = 0, {}, GetTime()
  for leader, r in pairs(live[e.id] or {}) do
    if t - r.at <= LIVE_FOR then
      total = total + r.count
      raids[#raids + 1] = r
    else
      live[e.id][leader] = nil
    end
  end
  table.sort(raids, function(a, b) return a.count > b.count end)
  return total, raids
end

local function prune()
  for id, e in pairs(events()) do
    if type(e) ~= "table" or type(e.people) ~= "table" then events()[id] = nil
    elseif e.status ~= "open" and ns.now() - (e.changed or 0) > KEEP_DAYS * 86400 then events()[id] = nil
    elseif type(e.raids) ~= "table" then e.raids = {} end
  end
  for id in pairs(store().rfd) do if not events()[id] then store().rfd[id] = nil end end
  for who, id in pairs(store().tied) do
    if not events()[id] then store().tied[who], store().raid[who] = nil, nil end
  end
end

-- The waiting list: whoever asks while no filling raid has room is remembered for WAIT_FOR seconds, in the order they
-- asked, and invited as soon as you're the officer filling with room (a raid reformed, someone left, another officer
-- started filling). A whisper to you while your raid is full waits for yours (mine). Someone taken from the list goes
-- out as W, so the other officers' lists drop them; so does anyone seen joining one of the event's raids.
local WAIT_FOR = 600
local waiting = {}          -- { name, where, at, id, mine }, oldest first
local function unwait(name)
  for i = #waiting, 1, -1 do if nameKey(waiting[i].name) == nameKey(name) then table.remove(waiting, i) end end
end
local function addWaiting(e, name, where, mine, front)
  for _, w in ipairs(waiting) do if nameKey(w.name) == nameKey(name) then w.mine = w.mine or mine return end end
  table.insert(waiting, front and 1 or (#waiting + 1), { name = name, where = where, at = GetTime(), id = e.id, mine = mine })
end
local function waitingFor(e)
  local list, t = {}, GetTime()
  for i = #waiting, 1, -1 do if t - waiting[i].at > WAIT_FOR then table.remove(waiting, i) end end
  for _, w in ipairs(waiting) do if w.id == e.id then list[#list + 1] = w end end
  return list
end

-- Invites out and not answered yet: they count toward the raid's 40 until they join, decline or are found in a group,
-- or PENDING_FOR seconds pass (the game's invite box closes by itself before that). So when a rush of asks comes in,
-- the next officer takes over as soon as the 40 places are spoken for, not when 40 have actually joined.
local PENDING_FOR = 75
local pending = {}          -- name key -> { name, at, id }
local function unpend(name) pending[nameKey(name)] = nil end
local function pendingFor(e)
  local n, t = 0, GetTime()
  for k, p in pairs(pending) do
    if t - p.at > PENDING_FOR then pending[k] = nil elseif p.id == e.id then n = n + 1 end
  end
  return n
end

---------------------------------------------------------------------------------------------------------------------
-- Your tracked group: everyone in it goes on the event's list and its raid's, and its size goes out to everyone else.

local draw, invites, deleteEvent
-- What the others were last told about our raid (its leader is the key they count it under), and when.
local sentCount, sentLeader, lastBeat, lastId = -1, nil, -100, nil

local function groupNow()          -- name -> had assist, and who leads
  local names, leader = {}, nil
  if IsInRaid() then
    for i = 1, GetNumGroupMembers() do
      local name, rank = GetRaidRosterInfo(i)
      if name then
        names[name] = (rank or 0) >= 1
        if rank == 2 then leader = name end
      end
    end
  elseif IsInGroup() then
    local function add(unit)
      local n, realm = UnitName(unit)
      if not n then return end
      local full = (realm and realm ~= "") and (n .. "-" .. realm) or n
      names[full] = false
      if UnitIsGroupLeader(unit) then leader = full end
    end
    add("player")
    for i = 1, GetNumSubgroupMembers() do add("party" .. i) end
  end
  return names, leader
end

-- Which of the event's raids this group is: the one most of it was in (at least two others, and half of them).
local function matchRaid(e, names)
  local best, bestN, others = nil, 0, count(names) - 1
  for key, r in pairs(e.raids or {}) do
    local was, n = {}, 0
    for name in pairs(r.people) do was[nameKey(name)] = true end
    for name in pairs(names) do if not isMe(name) and was[nameKey(name)] then n = n + 1 end end
    if n > bestN then best, bestN = key, n end
  end
  if best and bestN >= 2 and bestN * 2 >= others then return best end
end

local function newRaid(e)
  local t, key = ns.now(), nil
  repeat key = me() .. ":" .. t; t = t + 1 until not (e.raids or {})[key]
  return raidOf(e, key).key
end

local function sendCount(id, leader, n, raid)
  setLive(id, leader, n, raid)
  send(table.concat({ "L", id, leader, n, raid or "" }, "\t"), "GUILD")
end

local function scan(force)
  local id = tiedId()
  local e = id and events()[id]
  if id and (not e or e.status ~= "open" or not belongs(e)) then store().tied[me()], store().raid[me()], id, e = nil, nil, nil, nil end
  if lastId ~= id then
    if lastId and sentLeader then sendCount(lastId, sentLeader, 0) end      -- closed, or tracking another event
    sentCount, sentLeader = -1, nil
  end
  lastId = id
  if not e then return end
  local names, leader = groupNow()
  local n = count(names)
  if n == 0 then           -- left the group: that raid is done, the next group is the event's next raid (or a rebuild)
    if sentLeader then sendCount(id, sentLeader, 0) end
    sentCount, sentLeader = 0, nil
    if not (invites.run and invites.run.e == e) then store().raid[me()] = nil end
    return
  end
  local key = store().raid[me()]
  if not (key and e.raids[key]) then
    key = matchRaid(e, names) or newRaid(e)
    store().raid[me()] = key
  end
  leader = leader or me()
  local items, plain = {}, {}
  for name, assist in pairs(names) do
    items[#items + 1] = name .. (assist and "*" or "")
    plain[#plain + 1] = name
  end
  local fresh = addPeople(e, items, ns.now())
  table.sort(fresh)
  for _, m in ipairs(peopleLines(e, fresh)) do send(m, "GUILD") end
  for _, name in ipairs(plain) do unwait(name); unpend(name) end
  local freshRaid = addToRaid(e.raids[key], plain)
  table.sort(freshRaid)
  for _, m in ipairs(raidLines(e, key, freshRaid)) do send(m, "GUILD") end
  if sentLeader and sentLeader ~= leader then          -- the lead changed hands: the old key goes
    sendCount(id, sentLeader, 0)
    sentLeader = nil
  end
  setLive(id, leader, n, key)
  local t = GetTime()
  if force or t - lastBeat >= BEAT or ((n ~= sentCount or leader ~= sentLeader) and t - lastBeat >= 3) then
    sendCount(id, leader, n, key)          -- a change held back for coming too soon goes out on the next scan
    sentCount, sentLeader, lastBeat = n, leader, t
  end
  if (#fresh > 0 or #freshRaid > 0) and draw then draw() end
end

-- What HAMR last asked the game to do (invite, raid assist, convert), so a red error message right after it can be
-- told apart from another addon's: /hamr errors lists the last ones.
local lastAct = { what = nil, at = -100 }
local function acted(what) lastAct.what, lastAct.at = what, GetTime() end
ns.uiErrors = {}                  -- newest first: { text, at, after }

local function convertToRaid()
  if ns.raidInvites == false or ns.autoRaid == false then return end   -- another addon builds raids, or the officer does
  if IsInGroup() and not IsInRaid() and UnitIsGroupLeader("player") then
    local convert = (C_PartyInfo and C_PartyInfo.ConvertToRaid) or ConvertToRaid
    if convert then acted("turning the party into a raid"); pcall(convert) end
  end
end

-- Raid assist by guild rank: while you lead a raid you track for an event, guildies of the ranks ticked in the options
-- (HAMR.lua: per guild, by name; never ticked, Herald and above) get raid assist as they join, one every half second.
-- Nothing happens with no rank ticked, and it stops for the session if the game blocks it.
local promoted, promoteBlocked, promoteSoon = {}, false, false
local function assistSet()          -- rank index (0: the guild master) -> true
  local ticked, set, any = ns.assistTicks and ns.assistTicks() or {}, {}, false
  for i, r in ipairs(ns.guildRanks and ns.guildRanks() or {}) do
    if ticked[ns.lower(r)] then set[i - 1], any = true, true end
  end
  return any and set or nil
end
local function promoteAssists()
  local promote = PromoteToAssistant
  if ns.autoAssist == false or promoteBlocked or not promote or promoteSoon then return end
  if not (IsInRaid() and UnitIsGroupLeader("player")) then return end
  local e = tiedId() and events()[tiedId()]
  if not (e and e.status == "open" and belongs(e)) then return end
  local wanted = assistSet()
  if not wanted then return end
  for i = 1, GetNumGroupMembers() do
    local name, rank = GetRaidRosterInfo(i)
    local k = name and nameKey(name)
    if name and (rank or 0) == 0 and not isMe(name) and GetTime() - (promoted[k] or -100) > 15 then
      local idx = rankIndexOf(name)
      if idx and wanted[idx] then
        promoted[k] = GetTime()
        acted("raid assist for " .. name)
        pcall(promote, "raid" .. i)
        promoteSoon = true          -- the rest in a moment: one at a time
        C_Timer.After(0.5, function() promoteSoon = false; promoteAssists() end)
        return
      end
    end
  end
end

local function closeRaid()
  store().tied[me()], store().raid[me()] = nil, nil
  scan()
  if ns.announceFill then ns.announceFill(true) end
end

local function openRaid(e)
  if tiedId() ~= e.id then store().raid[me()] = nil end
  store().tied[me()] = e.id
  convertToRaid()
  scan(true)
  if ns.announceFill then ns.announceFill(true) end
  if IsInGroup() then
    ns.status:SetText(GREEN .. "Tracking your raid for " .. e.title .. ": everyone in it goes on the list.|r")
  else
    ns.status:SetText("Tracking for " .. e.title .. ". Invite people: whoever joins your group goes on its list.")
  end
end

local function setStatus(e, status)
  e.status, e.changed, e.changedBy = status, math.max(ns.now(), (e.changed or 0) + 1), me()
  send(eventLine(e), "GUILD")
  if status ~= "open" and tiedId() == e.id then closeRaid() end
end


local ticks = {}          -- Add ticks (below, with everyone())
local function create(title, kind)
  title = clean(title, MAX_TITLE)
  if title == "" then ns.status:SetText(ORANGE .. "Give the event a name first.|r") return nil end
  if not IsInGuild() then ns.status:SetText(ORANGE .. "You're not in a guild.|r") return nil end
  local t = ns.now()
  local _, rank = GetGuildInfo("player")
  local id = me() .. ":" .. t
  while events()[id] do t = t + 1; id = me() .. ":" .. t end         -- two made in the same second stay two
  local e = upsert(id, title, me(), rank or rankOf(me()) or "", t, "open", t, me(), kind)
  if e then
    send(eventLine(e), "GUILD")
    if ticks then ticks.snapshot(e) end          -- everyone's counts now, for Add ticks once it's ended
  end
  return e
end

-- Everyone ever on the event, once each: its list and its raids' (raid lists from before 0.7.0's fix hold first names
-- only), with the fullest name known.
local function everyone(e)
  local best = {}
  local function take(name)
    local k, full = nameKey(name), fullName(name)
    if not best[k] or (#full > #best[k]) then best[k] = full end
  end
  for name in pairs(e.people) do take(name) end
  for _, r in pairs(e.raids or {}) do for name in pairs(r.people) do take(name) end end
  local names = {}
  for _, n in pairs(best) do names[#names + 1] = n end
  table.sort(names)
  return names
end

-- Ticks from the addon alone: on an ended event, everyone on it gets +1 of its kind (CTA or HW, picked when it was
-- made; older events go by their name) on their note. HAMR.lua works out each new note and hands the list to Update
-- notes, where the officer pastes them by hand as always. The event is marked as ticked for every officer's HAMR
-- (E's 11th field), so nobody adds them twice.
function ticks.kindOf(e)
  if e.kind then return e.kind end
  local t = " " .. (e.title or ""):upper() .. " "
  if t:find("[^%a]HW[^%a]") or t:find("HELP WANTED", 1, true) then return "hw" end
  return "cta"
end
function ticks.label(e) return ticks.kindOf(e) == "hw" and "HW" or "CTA" end
function ticks.by(e)
  local who, at = tostring(e.ticked or ""):match("^([^:]+):(%d+)$")
  return who, tonumber(at)
end
-- The base: everyone's counts when the event was made (read by its creator, shared as B lines, kept by everyone). Add
-- ticks works from it, so its new notes are the same for every officer and pressing it again never adds twice: a note
-- already at base +1 is done, one still at base gets +1, any other has been changed by someone (flagged). People
-- the base doesn't have (joined later, or the event was made by an older HAMR) get theirs at the first Add ticks,
-- shared the same way.
function ticks.takeBase(e, items)
  e.base = type(e.base) == "table" and e.base or {}
  for _, item in ipairs(items) do
    local name, c, h = tostring(item):match("^(.-):(%d+):(%d+)$")
    name = name and ns.trim(name)
    if name and name ~= "" and not e.base[name] then e.base[name] = { cta = tonumber(c), hw = tonumber(h) } end
  end
end
function ticks.baseLines(e)
  local items = {}
  for name, b in pairs(e.base or {}) do items[#items + 1] = name .. ":" .. b.cta .. ":" .. b.hw end
  table.sort(items)
  return chunked("B\t" .. e.id .. "\t", items)
end
function ticks.shareBase(e, rows)            -- rows from ns.readNotes: { name, cta, hw }, only the ones it lacks
  local items = {}
  for _, r in ipairs(rows) do
    if not (e.base and e.base[r.name]) then items[#items + 1] = r.name .. ":" .. r.cta .. ":" .. r.hw end
  end
  if #items == 0 then return end
  ticks.takeBase(e, items)
  for _, m in ipairs(chunked("B\t" .. e.id .. "\t", items)) do send(m, "GUILD") end
end
function ticks.snapshot(e, after)
  if not ns.readNotes then if after then after() end return end
  ns.readNotes(function(rows)
    ticks.shareBase(e, rows)
    if after then after() end
  end)
end
function ticks.add(e)
  if not ns.addTicks or e.status == "deleted" then return end
  if not e.ticked then                         -- the first time: who started it, for the button's tooltip
    e.ticked = me() .. ":" .. ns.now()
    e.changed, e.changedBy = math.max(ns.now(), (e.changed or 0) + 1), me()
    send(eventLine(e), "GUILD")
  end
  ticks.snapshot(e, function() ns.addTicks(everyone(e), ticks.kindOf(e), e.title, e.base) end)
end

local function exportText(e)
  local names = everyone(e)
  -- when the event was made, not now: every officer's copy carries the same time, so the site's Import finds one event
  return "HAMR-EVENT " .. (e.created or ns.now()) .. " " .. ns.GAME .. " " .. me() .. " " .. e.title .. "\n" .. table.concat(names, "\n"), #names
end

---------------------------------------------------------------------------------------------------------------------
-- Invites: Rebuild (you're not in a group: invite everyone who was in that raid) and Invite missing (you're in it:
-- invite whoever left). One invite at a time, INVITE_GAP apart; a party is turned into a raid as soon as someone
-- accepts. Offline guildies are skipped. If the game blocks addons from inviting, each click invites one instead.
-- Answers come back as system messages ("X is already in a group"), counted for the summary.

-- Who asked, and what came of it, for the keyword's tab: newest first, the last 15.
local asks = {}
local function noteAsk(name, where, outcome)
  for i, a in ipairs(asks) do
    if nameKey(a.name) == nameKey(name) and GetTime() - a.at < 120 then
      table.remove(asks, i)
      break
    end
  end
  table.insert(asks, 1, { name = name, where = where, outcome = outcome, at = GetTime() })
  while #asks > 15 do table.remove(asks) end
end
local function answerAsk(name, outcome)
  for _, a in ipairs(asks) do
    if nameKey(a.name) == nameKey(name) then a.outcome = outcome return true end
  end
end

-- byClick: invites go out through the RFD tab's Invite button, a batch per click (a secure button running /invite,
-- which the game allows), once the game has refused an invite from HAMR itself. Otherwise HAMR invites by itself:
-- the group fills, becomes a raid and keeps inviting up to the raid size, with no clicks (what the officers want).
invites = { run = nil, byClick = false }
local inviteFrame = CreateFrame("Frame")
inviteFrame:Hide()

local function pattern(fmt)            -- "%s is already in a group." -> "^(.+) is already in a group%.$"
  if type(fmt) ~= "string" then return nil end
  local p = fmt:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%%%s", "(.+)")
  return "^" .. p .. "$"
end
local ANSWERS = {}
for _, a in ipairs({ { "ERR_ALREADY_IN_GROUP_S", "busy" }, { "ERR_BAD_PLAYER_NAME_S", "missing" },
                     { "ERR_DECLINE_GROUP_S", "declined" }, { "ERR_JOINED_GROUP_S", "joined" },
                     { "ERR_RAID_MEMBER_ADDED_S", "joined" }, { "ERR_PLAYER_WRONG_FACTION", "missing" } }) do
  local p = pattern(_G[a[1]])
  if p then ANSWERS[#ANSWERS + 1] = { p, a[2] } end
end

-- "You have invited X to join your group.": the game sent it. An invite with no word back within a few seconds
-- (neither that nor an answer) is said in chat once, with the name it went to: it's how a refused invite shows.
local SENT = pattern(_G.ERR_INVITE_PLAYER_S)
invites.confirmed = {}
function invites.watch(name, sentAs)
  local k, at = nameKey(name), GetTime()
  C_Timer.After(4, function()
    if (invites.confirmed[k] or 0) >= at or not pending[k] then return end
    answerAsk(name, "the game didn't send the invite")
    if not invites.toldSilent then
      invites.toldSilent = true
      ns.say(ORANGE .. "The game didn't confirm the invite to " .. sentAs .. ". /hamr errors may say why; if it's empty, the game "
             .. "dropped it without a word.|r")
    end
  end)
end

local function inviteCall(name)
  local invite = (C_PartyInfo and C_PartyInfo.InviteUnit) or InviteUnit
  if not invite then return false end
  acted("invite to " .. name)
  return pcall(invite, name)
end

local function canInvite()
  if not IsInGroup() then return true end
  if UnitIsGroupLeader("player") then return true end
  return IsInRaid() and UnitIsGroupAssistant and UnitIsGroupAssistant("player") or false
end

local function summary(run)
  local c = run.counts
  local parts = { (c.sent or 0) .. " invited" }
  if (c.joined or 0) > 0 then parts[#parts + 1] = c.joined .. " joined" end
  if #run.busy > 0 then parts[#parts + 1] = #run.busy .. " already in a group (" .. table.concat(run.busy, ", ", 1, math.min(#run.busy, 6)) .. (#run.busy > 6 and "..." or "") .. ")" end
  if (c.declined or 0) > 0 then parts[#parts + 1] = c.declined .. " declined" end
  if (c.missing or 0) > 0 then parts[#parts + 1] = c.missing .. " not found" end
  if run.offline > 0 then parts[#parts + 1] = run.offline .. " offline, skipped" end
  return table.concat(parts, ", ")
end

-- Whoever asked and wasn't invited yet when a run stops (full, Stop, a Rebuild) goes back on everyone's waiting list,
-- at the front: the officer with room invites them. Nobody who asked is dropped.
local function returnAsks(run)
  if not (run.e and run.e.status == "open") then return end
  local back = {}
  for i = #run.names, 1, -1 do
    local n = run.names[i]
    if run.fromAsk[n] then addWaiting(run.e, n, "waited", false, true); table.insert(back, 1, n) end
  end
  run.names = {}
  if #back == 0 then return end
  for _, m in ipairs(chunked("H\t" .. run.e.id .. "\t", back)) do send(m, "GUILD") end
  ns.say(#back .. " who asked for " .. keyword() .. " weren't invited yet: they're back on the waiting list, for the next raid with room.")
end

local function stopInvites(why)
  local run = invites.run
  if not run then return end
  returnAsks(run)
  invites.run = nil
  inviteFrame:Hide()
  ns.status:SetText((why and (why .. " ") or "") .. summary(run) .. ".")
  if draw then draw() end
end

-- Who of raid r isn't in your group now, online as far as the roster knows.
local function missingFrom(r)
  local here, list, offline, seen = {}, {}, 0, {}
  for name in pairs(groupNow()) do here[nameKey(name)] = true end
  for name in pairs(r.people) do
    local k = nameKey(name)
    if not isMe(name) and not here[k] and not seen[k] then
      seen[k] = true
      if isOffline(name) then offline = offline + 1 else list[#list + 1] = fullName(name) end
    end
  end
  table.sort(list)
  return list, offline
end

-- Everyone on the event who isn't in your group now (online as far as the roster knows), for Invite all: people of
-- the latest raid first, then the one before, then the rest of the list.
local function missingFromAll(e)
  local here, list, offline, seen = {}, {}, 0, {}
  for name in pairs(groupNow()) do here[nameKey(name)] = true end
  local function take(names)
    table.sort(names)
    for _, name in ipairs(names) do
      local k = nameKey(name)
      if not isMe(name) and not here[k] and not seen[k] then
        seen[k] = true
        if isOffline(name) then offline = offline + 1 else list[#list + 1] = fullName(name) end
      end
    end
  end
  local raids = raidList(e)
  for i = #raids, 1, -1 do
    local names = {}
    for name in pairs(raids[i].people) do names[#names + 1] = name end
    take(names)
  end
  local rest = {}
  for name in pairs(e.people) do rest[#rest + 1] = name end
  take(rest)
  return list, offline
end

-- Sends the next invite. From a click (byClick) it's one per click; from the timer it waits as the group needs.
local function inviteNext(fromClick)
  local run = invites.run
  if not run then return end
  if not canInvite() then stopInvites(ORANGE .. "Only the raid leader or an assistant can invite.|r") return end
  if IsInGroup() and not IsInRaid() then
    if ns.autoRaid == false then          -- the officer makes the raid: a party holds five
      if GetNumGroupMembers() + pendingFor(run.e) >= 5 then
        stopInvites(ORANGE .. "Your party is full: press Convert to raid (Raid tab) to invite more.|r")
        return
      end
    else
      if UnitIsGroupLeader("player") then convertToRaid() end
      run.wait = GetTime() + 1             -- the raid takes a moment to exist
      if not fromClick then return end
    end
  end
  if not IsInGroup() and pendingFor(run.e) >= 4 then       -- a party holds five: wait for someone to accept
    -- People who asked are worth waiting for (an invite not answered in 75 s stops counting, and the next go out).
    local asked = false
    for _, n in ipairs(run.names) do if run.fromAsk[n] then asked = true break end end
    if not asked and GetTime() - run.lastSent > 60 then stopInvites(ORANGE .. "Nobody has accepted yet.|r") end
    return
  end
  if IsInRaid() and GetNumGroupMembers() >= RAID_MAX then
    stopInvites(ORANGE .. "The raid is full (" .. RAID_MAX .. ")" .. (#run.names > 0 and (": " .. #run.names .. " not invited, " .. table.concat(run.names, ", ", 1, math.min(#run.names, 6)) .. (#run.names > 6 and "..." or "")) or "") .. ".|r")
    return
  end
  local name
  repeat
    name = table.remove(run.names, 1)
  until not name or not (function() for n in pairs(groupNow()) do if nameKey(n) == nameKey(name) then return true end end end)()      -- joined meanwhile
  if not name then stopInvites(GREEN .. "Invites sent.|r") return end
  run.current, run.lastSent = name, GetTime()
  local ok = inviteCall(inviteName(name))
  if ok then
    run.counts.sent = (run.counts.sent or 0) + 1
    pending[nameKey(name)] = { name = name, at = GetTime(), id = run.e.id }
    invites.watch(name, inviteName(name))
  end
  ns.status:SetText("Inviting " .. name .. " (" .. #run.names .. " left)")
  if draw then draw() end
end

local function startInvites(e, r, names, offline)
  if invites.run then stopInvites() end
  if ns.raidInvites == false then ns.status:SetText("Raid invites are off in HAMR's options.") return end
  if not canInvite() then ns.status:SetText(ORANGE .. "Only the leader or an assistant can invite.|r") return end
  store().tied[me()], store().raid[me()] = e.id, r.key       -- whoever joins counts in this raid
  invites.run = { e = e, raid = r, names = names, offline = offline, counts = {}, busy = {},
                  lastSent = GetTime(), wait = 0, gap = INVITE_GAP, fromAsk = {} }
  scan(true)
  if invites.byClick then
    ns.status:SetText(GREEN .. #names .. " to invite: press Invite on the Raid tab.|r")
    if draw then draw() end
    return
  end
  inviteFrame:Show()
end

-- Click mode: how many the next click may invite (a party holds five, and a raid its size), and why not, if none.
function invites.room(run)
  if not canInvite() then return 0, "Only the leader or an assistant can invite." end
  local out = pendingFor(run.e)
  if not IsInGroup() then
    return math.max(0, 4 - out), "Wait for someone to accept: a party holds five."
  end
  local n = GetNumGroupMembers()
  if not IsInRaid() then
    if ns.autoRaid ~= false and UnitIsGroupLeader("player") then convertToRaid(); return 0, "Making it a raid..." end
    return math.max(0, 5 - n - out), "Your party is full: Convert to raid to invite more."
  end
  return math.max(0, RAID_MAX - n - out), "The raid is full (" .. RAID_MAX .. ")."
end
-- The names the next click sends: not in your group yet, as many as there's room for, 10 at most.
function invites.batch()
  local run = invites.run
  if not run then return {} end
  local here = {}
  for n in pairs(groupNow()) do here[nameKey(n)] = true end
  for i = #run.names, 1, -1 do if here[nameKey(run.names[i])] then table.remove(run.names, i) end end
  local room, why = invites.room(run)
  local list = {}
  for i = 1, math.min(room, 10, #run.names) do list[i] = run.names[i] end
  return list, (#list == 0 and #run.names > 0) and why or nil
end
-- After the button ran /invite for them: they're out, like an invite from the timer.
function invites.clicked(list)
  local run = invites.run
  if not run then return end
  for _, name in ipairs(list) do
    for i, n in ipairs(run.names) do if n == name then table.remove(run.names, i) break end end
    run.counts.sent = (run.counts.sent or 0) + 1
    pending[nameKey(name)] = { name = name, at = GetTime(), id = run.e.id }
    acted("invite to " .. name)
    invites.watch(name, inviteName(name))
  end
  run.lastSent = GetTime()
  ns.status:SetText("Invited " .. table.concat(list, ", ") .. (#run.names > 0 and (". " .. #run.names .. " still to invite.") or "."))
  if #run.names == 0 then invites.run = nil end
  if ns.announceFill then ns.announceFill() end
  if draw then draw() end
end

inviteFrame:SetScript("OnUpdate", function(self)
  local run = invites.run
  if not run or invites.byClick then self:Hide() return end
  local t = GetTime()
  if t < run.wait or t - run.lastSent < run.gap then return end
  inviteNext(false)
end)

-- Your group by hand, for following the raid leader's orders (moving a raid to another layer, say), whatever the
-- events are doing. Save group keeps who's in it now, with the event you track (if any), in a short history per
-- character; Disband saves it first, then removes everyone and leaves (the game wants a click for that: all of it
-- happens in the one click). Re-invite on a saved group, or on one of the tracked event's raids, invites whoever of
-- it isn't in your group, through the same paced invites, skipping guildies the roster shows offline. Nothing here
-- is automatic.
local grp = { KEEP = 8 }
grp.GROUP = { id = "group", title = "your saved group", status = "open", raids = {}, people = {} }
function grp.history()
  local list = store().saved[me()]
  if type(list) ~= "table" or list.names then list = {}; store().saved[me()] = list end
  return list
end
function grp.saveGroup(how)
  local names = {}
  for n in pairs(groupNow()) do if not isMe(n) then names[#names + 1] = n end end
  table.sort(names)
  if #names == 0 then return 0 end
  local e = tiedId() and events()[tiedId()]
  local entry = { names = names, at = ns.now(), how = how or "saved", event = e and e.title or nil }
  local list = grp.history()
  table.insert(list, 1, entry)
  while #list > grp.KEEP do table.remove(list) end
  return #names
end
function grp.savedGroup() return grp.history()[1] end
-- Who of names isn't in your group now: online ones to invite, and how many the roster shows offline.
function grp.missingOf(names)
  local list, offline, here = {}, 0, {}
  for n in pairs(groupNow()) do here[nameKey(n)] = true end
  for _, n in ipairs(names or {}) do
    if not here[nameKey(n)] and not isMe(n) then
      if isOffline(n) then offline = offline + 1 else list[#list + 1] = fullName(n) end
    end
  end
  return list, offline
end
function grp.missingSaved() local s = grp.savedGroup() return grp.missingOf(s and s.names) end
-- source: what's being re-invited (a saved entry or a raid), so its own button can say Stop.
function grp.reinvite(names, offline, source)
  if ns.raidInvites == false then ns.status:SetText("Raid invites are off in HAMR's options.") return end
  if not canInvite() then ns.status:SetText(ORANGE .. "Only the leader or an assistant can invite.|r") return end
  if #names == 0 then ns.status:SetText("Everyone is here" .. ((offline or 0) > 0 and (" (" .. offline .. " offline)") or "") .. ".") return end
  if invites.run then stopInvites() end
  invites.run = { e = grp.GROUP, names = names, offline = offline or 0, counts = {}, busy = {},
                  lastSent = GetTime(), wait = 0, gap = INVITE_GAP, fromAsk = {}, group = true, source = source }
  if invites.byClick then ns.status:SetText(GREEN .. #names .. " to invite: press Invite.|r") return end
  inviteFrame:Show()
end
function grp.reinviteSaved()
  local s = grp.savedGroup()
  local names, offline = grp.missingOf(s and s.names)
  grp.reinvite(names, offline, s)
end
function grp.disbandGroup()
  if not IsInGroup() then ns.status:SetText("You aren't in a group.") return end
  if not UnitIsGroupLeader("player") then ns.status:SetText(ORANGE .. "Only the group's leader can disband it.|r") return end
  if invites.run then stopInvites() end
  local n = grp.saveGroup("disbanded")
  local kick = (C_PartyInfo and C_PartyInfo.UninviteUnit) or UninviteUnit
  local leave = (C_PartyInfo and C_PartyInfo.LeaveParty) or LeaveParty
  for name in pairs(groupNow()) do
    if not isMe(name) and kick then acted("removing " .. name); pcall(kick, inviteName(name)) end
  end
  if leave then pcall(leave) end
  ns.status:SetText(GREEN .. "Disbanded. " .. n .. " saved: Re-invite brings them back.|r")
end
-- Convert to raid: the party you lead becomes a raid, now (Auto convert to raid, under it, does it by itself).
function grp.makeRaid()
  if not (IsInGroup() and not IsInRaid() and UnitIsGroupLeader("player")) then return end
  local convert = (C_PartyInfo and C_PartyInfo.ConvertToRaid) or ConvertToRaid
  if convert then acted("turning the party into a raid"); pcall(convert) end
end
ns.group = { save = grp.saveGroup, saved = grp.savedGroup, history = grp.history, missing = grp.missingSaved,
             reinvite = grp.reinviteSaved, disband = grp.disbandGroup, makeRaid = grp.makeRaid }

local listen = CreateFrame("Frame")
listen:RegisterEvent("CHAT_MSG_SYSTEM")
listen:RegisterEvent("UI_ERROR_MESSAGE")
listen:RegisterEvent("ADDON_ACTION_BLOCKED")
listen:RegisterEvent("ADDON_ACTION_FORBIDDEN")
listen:SetScript("OnEvent", function(_, event, a, b)
  local run = invites.run
  if event == "CHAT_MSG_SYSTEM" then
    local text = tostring(a or "")
    local sentTo = SENT and text:match(SENT)
    if sentTo then invites.confirmed[nameKey(sentTo)] = GetTime() end
    for _, ans in ipairs(ANSWERS) do
      local who = text:match(ans[1])
      if who then
        local said = { joined = "joined", busy = "already in a group", declined = "declined", missing = "not found" }
        answerAsk(who, said[ans[2]])
        if pending[nameKey(who)] then
          unpend(who)
          if ns.announceFill then ns.announceFill() end          -- a place may have opened
        end
        break
      end
    end
  end
  if event == "ADDON_ACTION_BLOCKED" or event == "ADDON_ACTION_FORBIDDEN" then
    if a == "HAMR" and tostring(b):lower():find("promote") and not promoteBlocked then
      promoteBlocked = true
      ns.say("The game doesn't let addons give raid assist here: HAMR stops trying until you /reload.")
    end
    if a == "HAMR" and tostring(b):lower():find("uninvite") then
      ns.say(ORANGE .. "The game didn't let HAMR remove people from the group: disband it from the raid window.|r")
      return
    end
    if run and a == "HAMR" and tostring(b):lower():find("invite") then
      invites.byClick = true            -- from now on, one invite per click
      unpend(run.current)
      table.insert(run.names, 1, run.current)
      inviteFrame:Hide()
      ns.status:SetText(ORANGE .. "The game only lets addons invite on a click: press Invite on the Raid tab.|r")
      if draw then draw() end
    end
    return
  end
  if event == "UI_ERROR_MESSAGE" then
    local text = type(b) == "string" and b or (type(a) == "string" and a) or nil       -- (type, text); older clients (text)
    if text then
      local after = (GetTime() - lastAct.at <= 1.5) and lastAct.what or nil
      table.insert(ns.uiErrors, 1, { text = text, at = GetTime(), after = after })
      while #ns.uiErrors > 15 do table.remove(ns.uiErrors) end
      ns.saidError = ns.saidError or {}
      if after and not ns.saidError[text] then          -- once per message a session
        ns.saidError[text] = true
        ns.say(ORANGE .. "The game said \"" .. text .. "\" right after HAMR's " .. after .. "." .. (run and " HAMR slows its invites down." or "") .. "|r")
      end
    end
  end
  if not run then return end
  if event == "UI_ERROR_MESSAGE" then
    -- Something the game refused while we invite (too fast, most likely): slow down, and try that name again once.
    if GetTime() - run.lastSent < 1.5 and run.current and not run.retried then
      run.retried = true
      table.insert(run.names, 1, run.current)
      run.counts.sent = math.max(0, (run.counts.sent or 1) - 1)
      unpend(run.current)
      run.gap = math.min(3, run.gap * 2)
      run.wait = GetTime() + 2
    end
    return
  end
  local text = tostring(a or "")
  for _, ans in ipairs(ANSWERS) do
    local who = text:match(ans[1])
    if who then
      if ans[2] == "busy" then run.busy[#run.busy + 1] = who else run.counts[ans[2]] = (run.counts[ans[2]] or 0) + 1 end
      run.retried = nil
      return
    end
  end
end)

-- Gone for everyone: the others' copies get the deletion and drop the names. Kept as a short record for a while, so
-- an addon that had it doesn't share it again.
function deleteEvent(e)
  local wasTied = tiedId() == e.id
  if invites.run and invites.run.e == e then stopInvites() end
  e.status, e.changed, e.changedBy = "deleted", math.max(ns.now(), (e.changed or 0) + 1), me()
  e.people, e.raids = {}, {}
  store().rfd[e.id] = nil
  send(eventLine(e), "GUILD")
  if wasTied then closeRaid() end
  ns.status:SetText(e.title .. " is deleted, for everyone in the guild who has HAMR.")
  if draw then draw() end
end

-- Asking for an invite with the keyword: while you track an event that has it ticked, someone who whispers you just
-- the keyword, or says it in guild chat, is invited through the same paced queue. Case, spaces and punctuation don't
-- matter ("Rfd!"). Guild members only, unless the options allow whispers from outside (for testing). When the word is
-- heard but nobody is invited, the chat frame says why (whispers each time, guild chat at most once a minute).
-- Nothing is ever sent back: HAMR never messages anyone for you.
-- Filling raids one at a time. Every officer tracking an event with the keyword ticked tells the others how big their
-- group is, and the marker on its leader (F id officer count marker; -1 when they stop), every 30 s and on each change. An ask in guild chat goes to one
-- of them: the fullest raid that still has room (ties: the name first in the alphabet), so raids fill one after
-- another and the next officer takes over when one is full. A whisper is for the officer whispered.
local FILL_FRESH = 75

-- Which layer you're on, read from a creature's id ("Creature-0-server-instance-zoneUID-npc-spawn"): everyone on the
-- same layer of a zone sees the same zoneUID on its creatures, another layer a different one. Read from your target,
-- mouseover and nameplates; it's for the zone it was read in, and forgotten after LAYER_FOR seconds, on a zone change
-- and on joining or leaving a group (the game moves you to the group's layer). Sent as F's 7th field, "zone:uid".
-- It can't say which layer (1, 2...), only whether two officers in the same zone share one.
local LAYER_FOR = 600
local layer = nil                 -- { zone, uid, at }
local function zoneNow()
  if IsInInstance and IsInInstance() then return nil end
  local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
  if map then return tostring(map) end
  local text = GetRealZoneText and GetRealZoneText()
  return (text and text ~= "") and text:gsub("[:\t]", "") or nil
end
local function myLayer()
  if layer and (GetTime() - layer.at > LAYER_FOR or layer.zone ~= zoneNow()) then layer = nil end
  return layer
end
local function layerWire()
  local l = myLayer()
  return l and (l.zone .. ":" .. l.uid) or ""
end
local function readLayer(unit)
  local guid = UnitGUID and UnitGUID(unit)
  local uid = type(guid) == "string" and guid:match("^Creature%-%d+%-%d+%-%d+%-(%d+)%-")
  local zone = uid and zoneNow()
  if not zone then return end
  local was = layer and layer.uid
  layer = { zone = zone, uid = uid, at = GetTime() }
  if was ~= uid and ns.announceFill then ns.announceFill() end
end
local layerWatch = CreateFrame("Frame")
for _, ev in ipairs({ "PLAYER_TARGET_CHANGED", "UPDATE_MOUSEOVER_UNIT", "NAME_PLATE_UNIT_ADDED", "ZONE_CHANGED_NEW_AREA",
                      "PLAYER_ENTERING_WORLD", "GROUP_JOINED", "GROUP_LEFT" }) do
  pcall(layerWatch.RegisterEvent, layerWatch, ev)          -- one a client doesn't have is skipped
end
layerWatch:SetScript("OnEvent", function(_, event, unit)
  if event == "PLAYER_TARGET_CHANGED" then readLayer("target")
  elseif event == "UPDATE_MOUSEOVER_UNIT" then readLayer("mouseover")
  elseif event == "NAME_PLATE_UNIT_ADDED" then if unit then readLayer(unit) end
  else layer = nil end
end)
-- Another officer's layer next to yours: "same", "other" (same zone, another layer), "zone" (elsewhere) or nil.
local function layerVs(f)
  local l = myLayer()
  if not (l and f.uid) or GetTime() - (f.layerAt or 0) > LAYER_FOR then return nil end
  if f.uid == l.uid then return "same" end
  return f.zone == l.zone and "other" or "zone"
end

local fillers = {}                -- event id -> name key -> { name, count, icon, at, zone, uid }
local function setFiller(id, name, n, icon, inRaid, where)
  if not (id and name) then return end
  fillers[id] = fillers[id] or {}
  icon, inRaid = tonumber(icon), tonumber(inRaid)
  if (tonumber(n) or -1) < 0 then fillers[id][nameKey(name)] = nil
  else
    local zone, uid = tostring(where or ""):match("^([^:]+):(%d+)$")
    fillers[id][nameKey(name)] = { name = name, count = tonumber(n), icon = (icon and icon >= 1 and icon <= 8) and icon or nil,
                                   inRaid = inRaid, at = GetTime(), zone = zone, uid = uid, layerAt = uid and GetTime() or nil }
  end
end
-- The marker (star, skull...) on your raid's leader: officers mark themselves so people can tell the raids apart.
local function leaderIcon()
  if not GetRaidTargetIndex then return 0 end
  local unit = "player"
  if IsInRaid() then
    for i = 1, GetNumGroupMembers() do
      local _, rank = GetRaidRosterInfo(i)
      if rank == 2 then unit = "raid" .. i break end
    end
  end
  return GetRaidTargetIndex(unit) or 0
end
local function iconText(i) return i and ("|TInterface\\TargetingFrame\\UI-RaidTargetingIcon_" .. i .. ":14|t ") or "" end
local function fillersOf(e)
  local list, t = {}, GetTime()
  for k, f in pairs(fillers[e.id] or {}) do
    if t - f.at <= FILL_FRESH then list[#list + 1] = f else fillers[e.id][k] = nil end
  end
  table.sort(list, function(a, b) if a.count ~= b.count then return a.count > b.count end return ns.lower(a.name) < ns.lower(b.name) end)
  return list
end
local function onDuty(e)
  for _, f in ipairs(fillersOf(e)) do if f.count < RAID_MAX then return f end end
end
local function amFilling()
  local e = tiedId() and events()[tiedId()]
  if e and e.status == "open" and belongs(e) and rfdOn(e) then return e end
end
-- Invites someone who asked: into the invites already going out, or a new run into your raid.
local function inviteAsker(e, name)
  local run = invites.run
  if run and run.e == e then
    for _, n in ipairs(run.names) do if n == name then return end end
    table.insert(run.names, name)
    run.fromAsk[name] = true
    if not invites.byClick then inviteFrame:Show() end
    if draw then draw() end
    return
  end
  local key = store().raid[me()]
  local r = (key and e.raids[key]) or raidOf(e, newRaid(e))
  startInvites(e, r, { name }, 0)
  if invites.run then invites.run.fromAsk[name] = true end
end

-- Your raid's places spoken for: who's in it (you, alone), invites out, and names still to invite for it.
local function committed(e)
  local run = invites.run
  return (IsInGroup() and GetNumGroupMembers() or 1) + pendingFor(e) + ((run and run.e == e) and #run.names or 0)
end

-- Takes people off the waiting list while your raid has room: guild chat's when it's your turn, whispers to you always.
local lastDrain = -100
local function drainWaiting(e)
  if not (e and waiting[1]) or GetTime() - lastDrain < 1 or not canInvite() then return end
  local list = waitingFor(e)
  if #list == 0 then return end
  lastDrain = GetTime()
  local run = invites.run
  if run and run.e ~= e then return end
  local duty = onDuty(e)
  local myTurn = duty and isMe(duty.name)
  local room = RAID_MAX - committed(e)
  local here, taken = {}, {}
  for n in pairs(groupNow()) do here[nameKey(n)] = true end
  for _, w in ipairs(list) do
    local out = pending[nameKey(w.name)]
    if here[nameKey(w.name)] or (out and out.id == e.id) then
      unwait(w.name)
    elseif room > 0 and (w.mine or myTurn) then
      unwait(w.name)
      room = room - 1
      taken[#taken + 1] = w.name
      noteAsk(w.name, w.where, "invited by you, after waiting " .. math.max(1, math.floor((GetTime() - w.at) / 60 + 0.5)) .. " min")
      inviteAsker(e, w.name)
    end
  end
  if #taken > 0 then
    for _, m in ipairs(chunked("W\t" .. e.id .. "\t", taken)) do send(m, "GUILD") end
    ns.say("Inviting " .. #taken .. " from the waiting list for " .. e.title .. ": " .. table.concat(taken, ", ", 1, math.min(#taken, 6)) .. (#taken > 6 and "..." or "") .. ".")
    if ns.announceFill then ns.announceFill() end          -- the places are spoken for: tell the others now
    if draw then draw() end
  end
end

local sentFill = { id = nil, n = -2, icon = 0, at = -100 }
local filledAt = -100          -- when our raid's 40 places were last all spoken for
-- Your raid is full: stop taking asks (the options can turn this off), like officers switching their RFD addon off
-- in turn, so the asks go to the next raid even if a place opens in yours later. Whispers waiting for you go to
-- everyone's waiting list; a whisper after this does too.
local fullUnticked = {}           -- event id -> true: unticked because the raid filled up (this session)
local function untickWhenFull(e)
  if not (e and ns.untickFull ~= false and IsInRaid() and GetNumGroupMembers() >= RAID_MAX) then return false end
  store().rfd[e.id] = false
  fullUnticked[e.id] = true
  local mine = {}
  for _, w in ipairs(waiting) do if w.id == e.id and w.mine then w.mine = false; mine[#mine + 1] = w.name end end
  for _, m in ipairs(chunked("H\t" .. e.id .. "\t", mine)) do send(m, "GUILD") end
  ns.say(GREEN .. "Your raid is full (" .. RAID_MAX .. "): " .. keyword() .. " is unticked for " .. e.title
         .. ", so asks go to the next raid. Tick it again to take more.|r")
  return true
end

local function announceFill(force)
  local e = amFilling()
  if untickWhenFull(e) then
    e = nil
    if draw then C_Timer.After(0, function() draw() end) end
  end
  if sentFill.id and (not e or e.id ~= sentFill.id) then          -- stopped, or now filling another event
    send(table.concat({ "F", sentFill.id, me(), -1 }, "\t"), "GUILD")
    setFiller(sentFill.id, me(), -1)
    sentFill = { id = nil, n = -2, icon = 0, at = -100 }
  end
  if not e then return end
  local n = math.min(RAID_MAX, committed(e))
  local inRaid = IsInGroup() and GetNumGroupMembers() or 0
  local icon = leaderIcon()
  local where = layerWire()
  setFiller(e.id, me(), n, icon, inRaid, where)
  local t = GetTime()
  local turned = (n >= RAID_MAX) ~= (sentFill.n >= RAID_MAX)          -- just filled up, or has room again: say so now
  if turned and n >= RAID_MAX then filledAt = t end
  if force or turned or t - sentFill.at >= 30
     or ((n ~= sentFill.n or icon ~= sentFill.icon or where ~= sentFill.where) and t - sentFill.at >= 3) then
    local wire = n >= RAID_MAX and 40 or n          -- with a test cap, full is said as 40: full for everyone, capped or not
    send(table.concat({ "F", e.id, me(), wire, icon, inRaid, where }, "\t"), "GUILD")
    sentFill = { id = e.id, n = n, icon = icon, at = t, where = where }
  end
  drainWaiting(e)
end
ns.announceFill = announceFill

-- The moment a raid fills up, the other officers take a second to hear it: a guild-chat ask in between would be
-- skipped by them (still our turn, as far as they know) and by us (full). So whatever we skip in the HANDOVER seconds
-- after filling goes out as H: on everyone's waiting list, invited by whoever has room. One who already invited them
-- answers with W, so nobody keeps them.
local HANDOVER = 3
local handing = {}
local function handOver(e, name)
  addWaiting(e, name, "guild chat")
  if not handing[1] then
    C_Timer.After(1, function()
      local list = handing
      handing = {}
      for _, m in ipairs(chunked("H\t" .. e.id .. "\t", list)) do send(m, "GUILD") end
    end)
  end
  handing[#handing + 1] = name
end

local asked, lastWhy = {}, -100
local function heard(text, sender, where, guid)
  if ns.whisperInvites == false or not sender or sender == "" then return end
  local said = ns.lower((tostring(text or ""):gsub("[^%w]", "")))
  if said ~= ns.lower(keyword()) then return end
  local inGuild = rankOf(sender) ~= nil
  local name = inGuild and fullName(ns.shortName(sender), guid) or sender
  local myGuid = UnitGUID and UnitGUID("player")
  local mine          -- by GUID when the game gives one: someone sharing my first name isn't me
  if guid and myGuid then mine = guid == myGuid else mine = isMe(ns.shortName(name)) end
  local function why(reason)
    if where == "guild chat" then
      if GetTime() - lastWhy < 60 then return end
      lastWhy = GetTime()
    end
    ns.say(name .. " asked for an invite (" .. where .. "), but " .. reason .. ".")
  end
  local function skip(reason, outcome)     -- outcome: for the keyword's tab, when it isn't the reason itself
    noteAsk(name, where, outcome or reason)
    why(reason)
  end
  if mine then why("that's you") return end
  local e = tiedId() and events()[tiedId()]
  local tracking = e and e.status == "open" and belongs(e)
  if where == "guild chat" and not (tracking and rfdOn(e)) then
    -- Not filling: guild chat is none of our business. But an officer tracking the event keeps a quiet note of who
    -- asked while no raid had room, in case they start filling.
    if tracking and inGuild and ns.raidInvites ~= false and not mine and not onDuty(e) then addWaiting(e, name, where) end
    return
  end
  if not (e and e.status == "open" and belongs(e)) then why("you aren't tracking an event: Track my raid on one first") return end
  if not rfdOn(e) then
    if where == "whisper" and fullUnticked[e.id] and onDuty(e) then          -- full: the officer on duty takes them
      addWaiting(e, name, "whisper")
      send("H\t" .. e.id .. "\t" .. name, "GUILD")
      skip("your raid is full: passed to " .. onDuty(e).name .. " (on everyone's waiting list)", "passed on: your raid is full")
      return
    end
    why(keyword() .. " isn't ticked on " .. e.title)
    return
  end
  if not inGuild and not (where == "whisper" and ns.outsiders) then
    skip("they aren't in the guild" .. (where == "whisper" and " (the options can allow whispers from outside, for testing)" or ""), "not in the guild")
    return
  end
  for n in pairs(groupNow()) do if nameKey(n) == nameKey(name) then noteAsk(name, where, "already in your raid") return end end
  local out = pending[nameKey(name)]          -- asking again right after the invite: it's on its way (later: invite again)
  if out and out.id == e.id and GetTime() - out.at < 20 then noteAsk(name, where, "invited by you, not answered yet") return end
  announceFill()
  if where == "guild chat" then              -- one officer takes it: the fullest raid with room
    local duty = onDuty(e)
    if duty and nameKey(duty.name) ~= nameKey(me()) then
      noteAsk(name, where, duty.name .. "'s turn")
      if GetTime() - filledAt < HANDOVER then handOver(e, name) end
      return
    end
  end
  if committed(e) >= RAID_MAX then          -- guild chat gets here only when every raid is full (counting invites out)
    local duty = onDuty(e)
    addWaiting(e, name, where, where == "whisper")
    local n = #waitingFor(e)
    if where == "whisper" then
      skip("your raid is full (counting invites out): they wait for room in it (" .. n .. " waiting)" .. (duty and ("; " .. duty.name .. " has room") or ""), "waiting for room in your raid")
    else
      skip("every raid is full: they're on the waiting list (" .. n .. " waiting)", "waiting: every raid is full")
    end
    return
  end
  if asked[name] and GetTime() - asked[name] < 10 then return end      -- asking twice is one invite
  asked[name] = GetTime()
  unwait(name)
  noteAsk(name, where, "invited by you")
  local fresh = not (invites.run and invites.run.e == e)
  inviteAsker(e, name)
  if fresh then
    ns.say(name .. " asked for " .. keyword() .. " (" .. where .. ")" .. (invites.byClick and ": press Invite on HAMR's Raid tab." or (": inviting them for " .. e.title .. ".")))
  end
  announceFill()          -- the place is spoken for: if that was the last one, the next officer takes over now
end
local listenAsk = CreateFrame("Frame")
listenAsk:RegisterEvent("CHAT_MSG_WHISPER")
listenAsk:RegisterEvent("CHAT_MSG_GUILD")
listenAsk:SetScript("OnEvent", function(_, event, text, sender, _, _, _, _, _, _, _, _, _, guid)
  if event == "CHAT_MSG_GUILD" then
    if ns.guildChatInvites ~= false then heard(text, sender, "guild chat", guid) end
  else
    heard(text, sender, "whisper", guid)
  end
end)

---------------------------------------------------------------------------------------------------------------------
-- Messages from the other addons (HAMR.lua hands over everything but its own A and Q).

local function fromStranger(channel, sender)       -- a whisper from outside the guild is ignored, once we know the roster
  if channel ~= "WHISPER" then return false end
  local known = rankOf(sender)          -- reads the roster first, if it's been a while
  return not known and next(ranks) ~= nil
end

function ns.onEventMessage(p, channel, sender)
  if fromStranger(channel, sender) then return end
  local kind, changed = p[1], false
  if kind == "E" then
    local old = events()[p[2] or ""]
    -- only its creator deletes it, or anyone once the creator has left the guild
    if p[7] == "deleted" and old and ns.shortName(clean(p[9], 40)) ~= ns.shortName(old.by) and not who.left(old.by) then return end
    local e, new = upsert(p[2], p[3], p[4], p[5], p[6], p[7], p[8], p[9], p[10], p[11])
    if e and new and tiedId() == e.id and e.status ~= "open" then scan() end
    changed = new
  elseif kind == "P" then
    local e = events()[p[2] or ""]
    if e and e.status ~= "deleted" then
      local items = {}
      for item in (p[3] or ""):gmatch("[^,]+") do items[#items + 1] = item end
      changed = #addPeople(e, items, ns.now()) > 0
    end
  elseif kind == "R" then
    local e = events()[p[2] or ""]
    local r = e and e.status ~= "deleted" and raidOf(e, p[3] or "")
    if r then
      local names = {}
      for item in (p[4] or ""):gmatch("[^,]+") do names[#names + 1] = item end
      local fresh = addToRaid(r, names)
      for _, n in ipairs(fresh) do unwait(n) end           -- in a raid now: nobody needs to invite them
      changed = #fresh > 0
    end
  elseif kind == "B" then                    -- the notes' counts when the event was made
    local e = events()[p[2] or ""]
    if e and e.status ~= "deleted" and p[3] then
      local items = {}
      for item in tostring(p[3]):gmatch("[^,]+") do items[#items + 1] = item end
      ticks.takeBase(e, items)
    end
  elseif kind == "W" then                    -- another officer invited these from the waiting list
    for item in (p[3] or ""):gmatch("[^,]+") do unwait(ns.trim(item)) end
    changed = true
  elseif kind == "H" then                    -- asked, but didn't fit in another officer's raid: our waiting list too
    local e = events()[p[2] or ""]
    if e and e.status == "open" then
      local here, mine = {}, {}
      for n in pairs(groupNow()) do here[nameKey(n)] = true end
      for item in (p[3] or ""):gmatch("[^,]+") do
        local n = ns.trim(item)
        local out = pending[nameKey(n)]
        if here[nameKey(n)] or (out and out.id == e.id) then mine[#mine + 1] = n          -- we invited them already
        else addWaiting(e, n, "guild chat") end
      end
      for _, m in ipairs(chunked("W\t" .. e.id .. "\t", mine)) do send(m, "GUILD") end
      local mine = amFilling()
      if mine and mine.id == e.id then drainWaiting(mine) end
      changed = true
    end
  elseif kind == "F" then
    if events()[p[2] or ""] and (p[3] or "") ~= "" then
      setFiller(p[2], clean(p[3], 40), tonumber(p[4]) or -1, p[5], p[6], p[7])
      changed = true
      local mine = amFilling()
      if mine and mine.id == p[2] then drainWaiting(mine) end        -- their raid filled up: our turn, maybe
    end
  elseif kind == "L" then
    if events()[p[2] or ""] and p[3] and p[3] ~= "" then
      setLive(p[2], clean(p[3], 40), tonumber(p[4]) or 0, (p[5] or "") ~= "" and clean(p[5], 60) or nil)
      changed = true
    end
  elseif kind == "RW" then                   -- Warn all raids, from an officer on the event we track
    if p[2] and p[2] == tiedId() and ns.onWarn then ns.onWarn(clean(p[3], 40), clean(p[4], 200)) end
  end
  if changed and draw then draw() end
end

function ns.onQuery(sender)        -- someone just logged in: tell them what's open, or changed in the last few days
  local list = {}
  for _, e in pairs(events()) do
    if belongs(e) and (e.status == "open" or ns.now() - (e.changed or 0) < SHARE_DAYS * 86400) then list[#list + 1] = e end
  end
  if #list == 0 then return end
  C_Timer.After(1 + math.random() * 5, function()        -- so the officers online don't all answer in the same instant
    for _, e in ipairs(list) do
      send(eventLine(e), "WHISPER", sender)
      local names = {}
      for name in pairs(e.people) do names[#names + 1] = name end
      table.sort(names)
      for _, m in ipairs(peopleLines(e, names)) do send(m, "WHISPER", sender) end
      for _, r in ipairs(raidList(e)) do
        local rn = {}
        for name in pairs(r.people) do rn[#rn + 1] = name end
        table.sort(rn)
        for _, m in ipairs(raidLines(e, r.key, rn)) do send(m, "WHISPER", sender) end
      end
      if e.base then for _, m in ipairs(ticks.baseLines(e)) do send(m, "WHISPER", sender) end end
    end
    if tiedId() and sentLeader and sentCount > 0 then
      send(table.concat({ "L", tiedId(), sentLeader, sentCount, store().raid[me()] or "" }, "\t"), "WHISPER", sender)
    end
  end)
end

local watcher = CreateFrame("Frame")
watcher:RegisterEvent("GROUP_ROSTER_UPDATE")
watcher:RegisterEvent("PLAYER_ENTERING_WORLD")
watcher:RegisterEvent("RAID_TARGET_UPDATE")          -- the raid leader's marker, for the keyword's tab
local wasGrouped = false
watcher:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_ENTERING_WORLD" then prune() end
  if wasGrouped and not IsInGroup() then          -- left the group: invites sent from it no longer count
    for k in pairs(pending) do pending[k] = nil end
  end
  wasGrouped = IsInGroup()
  -- Someone accepted: the party becomes a raid, whether or not invites are still going out (the last one may have
  -- left before anyone accepted; that left a party in the 2026-12-01 test). While you track an event, invite, or
  -- have invites out; not with "Auto convert to raid" unticked.
  if event == "GROUP_ROSTER_UPDATE" and IsInGroup() and not IsInRaid() and UnitIsGroupLeader("player")
     and (tiedId() or invites.run or next(pending)) then
    convertToRaid()
  end
  scan()
  if event ~= "RAID_TARGET_UPDATE" then promoteAssists() end
  announceFill()
  if draw then draw() end          -- the keyword's tab: who's in your group, Re-invite's count
end)
C_Timer.NewTicker(SCAN, function()
  scan()
  promoteAssists()
  announceFill()
  if draw then draw() end           -- counts from raids that went quiet fade away
end)

---------------------------------------------------------------------------------------------------------------------
-- The Events tab, also opened from the event in the title bar. Make an event at the top; every
-- event in the guild below it, going ones first, then ended ones: Track my raid on a going one, Add ticks on an ended
-- one nobody has ticked. The one picked has its other buttons along the bottom. Built from plain frames like the rest
-- of the window. Widgets that aren't needed by name elsewhere live in `pk`: this file is near Lua's limit of locals.

local pk = {}
local panel = CreateFrame("Frame", nil, ns.frame)
panel:SetPoint("TOPLEFT", 24, -92)
panel:SetPoint("BOTTOMRIGHT", -24, 54)
panel:Hide()
table.insert(ns.panels, panel)

function pk.head(y, text)
  local t = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  t:SetPoint("TOPLEFT", 0, y)
  t:SetText(text)
  return t
end
pk.head(-2, "New event")

local nameBox = CreateFrame("EditBox", nil, panel)
nameBox:SetSize(220, 24)
nameBox:SetPoint("TOPLEFT", 0, -18)
nameBox:SetAutoFocus(false)
nameBox:SetMaxLetters(MAX_TITLE)
nameBox:SetFontObject(ChatFontNormal)
nameBox:SetTextInsets(6, 6, 0, 0)
pk.nameBack = nameBox:CreateTexture(nil, "BACKGROUND")
pk.nameBack:SetAllPoints()
pk.nameBack:SetColorTexture(0, 0, 0, 0.45)
local namePrompt = nameBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
namePrompt:SetPoint("LEFT", 7, 0)
namePrompt:SetText("Its name, e.g. Friday CTA")
nameBox:SetScript("OnEditFocusGained", function() namePrompt:Hide() end)
nameBox:SetScript("OnEditFocusLost", function(self) if self:GetText() == "" then namePrompt:Show() end end)
nameBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)

-- What the event is worth, picked when it's made: one tick of CTA or HW for everyone on it (Add ticks, once ended).
ticks.pick = "cta"
ticks.radios = {}
for i, k in ipairs({ "cta", "hw" }) do
  local r = CreateFrame("CheckButton", nil, panel)
  r:SetSize(20, 20)
  r:SetPoint("LEFT", nameBox, "RIGHT", 10 + (i - 1) * 50, 0)
  r:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
  r:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
  r:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
  r:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
  local label = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  label:SetPoint("LEFT", r, "RIGHT", 1, 0)
  label:SetText(k == "cta" and "|cffff9a2eCTA|r" or "|cff6fb7ffHW|r")
  r:SetChecked(k == ticks.pick)
  r:SetScript("OnClick", function()
    ticks.pick = k
    for kk, other in pairs(ticks.radios) do other:SetChecked(kk == k) end
  end)
  ticks.radios[k] = r
end
local startButton = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
startButton:SetSize(80, 24)
startButton:SetText("Create")
startButton:SetPoint("LEFT", nameBox, "RIGHT", 114, 0)

pk.listHead = pk.head(-56, "Events")
local pager = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
pager:SetPoint("TOPRIGHT", 0, -56)
local empty = panel:CreateFontString(nil, "OVERLAY", "GameFontDisable")
empty:SetPoint("TOPLEFT", 4, -80)
empty:SetPoint("RIGHT", -4, 0)
empty:SetJustifyH("LEFT")

local picks = {}
for i = 1, SHOWN do
  local b = CreateFrame("Button", nil, panel)
  b:SetSize(552, 38)
  b:SetPoint("TOPLEFT", 0, -72 - (i - 1) * 40)
  b.back = b:CreateTexture(nil, "BACKGROUND")
  b.back:SetAllPoints()
  local glow = b:CreateTexture(nil, "HIGHLIGHT")
  glow:SetAllPoints()
  glow:SetColorTexture(1, 0.82, 0, 0.08)
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.text:SetPoint("LEFT", 8, 0)
  b.text:SetPoint("RIGHT", -128, 0)
  b.text:SetJustifyH("LEFT")
  b.go = CreateFrame("Button", nil, b, "UIPanelButtonTemplate")
  b.go:SetSize(120, 22)
  b.go:SetPoint("RIGHT", -4, 0)
  picks[i] = b
end

-- The picked event's buttons.
pk.picked = panel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
pk.picked:SetPoint("TOPLEFT", 0, -284)
pk.picked:SetPoint("RIGHT", 0, 0)
pk.picked:SetJustifyH("LEFT")
if pk.picked.SetWordWrap then pk.picked:SetWordWrap(false) end
function pk.button(width, label, x)
  local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  b:SetSize(width, 22)
  b:SetPoint("TOPLEFT", x, -304)
  b:SetText(label)
  return b
end
local whoButton = pk.button(100, "Who came", 0)
pk.copy = pk.button(124, "Copy for the site", 106)
ticks.button = pk.button(124, "Add CTA ticks", 236)
pk.ends = pk.button(96, "End event", 366)
local deleteButton = pk.button(84, "Delete", 468)
pk.tip = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
pk.tip:SetPoint("TOPLEFT", 0, -338)
pk.tip:SetPoint("RIGHT", 0, 0)
pk.tip:SetJustifyH("LEFT")
pk.tip:SetText("Track my raid: everyone in your group goes on the event's list, and the Raid tab takes asks for it.")

local selected, offset = nil, 0

-- Going events first, then ended ones, newest first in each.
local function shownList()
  local list = {}
  for _, e in pairs(events()) do
    if e.status ~= "deleted" and belongs(e) then list[#list + 1] = e end
  end
  table.sort(list, function(a, b)
    local ao, bo = a.status == "open", b.status == "open"
    if ao ~= bo then return ao end
    return a.created > b.created
  end)
  return list
end

local function when(t)
  local days = math.floor((ns.now() - t) / 86400)
  return date(days < 6 and "%a %H:%M" or "%d %b %Y", t)
end

local function rowText(e)
  local rank = rankOf(e.by) or e.rank
  local seen, helpers = #everyone(e), #assists(e)
  local total, raids = liveOf(e)
  local kind = e.kind and ((e.kind == "hw" and "|cff6fb7ff" or "|cffff9a2e") .. (e.kind == "hw" and "HW" or "CTA") .. "|r  ") or ""
  local line1 = kind .. GOLD .. e.title .. "|r"
  if total > 0 then line1 = line1 .. GREEN .. "   " .. total .. " in " .. (#raids == 1 and "1 raid" or (#raids .. " raids")) .. " now|r" end
  if tiedId() == e.id then line1 = line1 .. GREEN .. "   · you're tracking it|r" end
  if e.status == "archived" then
    local who = ticks.by(e)
    line1 = line1 .. GREY .. "   ended|r" .. (who and (GREEN .. " · ticks added by " .. who .. "|r") or (seen > 0 and (ORANGE .. " · ticks not added yet|r") or ""))
  end
  return line1 .. "\n" .. GREY .. "by " .. e.by .. ((rank or "") ~= "" and (", " .. rank) or "") .. " · " .. when(e.created) .. " · "
         .. seen .. (seen == 1 and " person" or " people") .. (helpers > 0 and (", " .. helpers .. " with assist") or "") .. "|r"
end

local showEvents

-- Everyone on an event, raid by raid (* had assist; green: in your group now), for anyone in the guild to look at.
local function whoText(e)
  local here, lines, placed = {}, {}, {}
  for n in pairs(groupNow()) do here[nameKey(n)] = true end
  local assist = {}
  for name, p in pairs(e.people) do if p.assist then assist[nameKey(name)] = true end end
  local function show(name) return assist[nameKey(name)] and (name .. "*") or name end
  for i, r in ipairs(raidList(e)) do
    local names, inRaid = {}, {}
    for name in pairs(r.people) do
      local k = nameKey(name)
      if not inRaid[k] then inRaid[k] = true; names[#names + 1] = fullName(name); placed[k] = true end
    end
    table.sort(names)
    local now = 0
    for k, name in ipairs(names) do if here[nameKey(name)] then now = now + 1 end; names[k] = show(name) end
    lines[#lines + 1] = "Raid " .. i .. ", started by " .. r.by .. " (" .. #names .. " were in it" .. (now > 0 and (", " .. now .. " in your group now") or "") .. "):"
    lines[#lines + 1] = table.concat(names, ", ")
    lines[#lines + 1] = ""
  end
  local rest = {}
  for name in pairs(e.people) do if not placed[nameKey(name)] then placed[nameKey(name)] = true; rest[#rest + 1] = show(fullName(name)) end end
  table.sort(rest)
  if #rest > 0 then
    lines[#lines + 1] = (#lines > 0 and "Not in a raid HAMR saw" or "Everyone") .. " (" .. #rest .. "):"
    lines[#lines + 1] = table.concat(rest, ", ")
  end
  -- Overlord: of the people on it, how many were heard using it since you logged in (at least that many have it).
  local seen, all = 0, everyone(e)
  for _, n in ipairs(all) do if (ns.overlordSeen or {})[ns.lower(firstWord(ns.shortName(n)))] then seen = seen + 1 end end
  if #all > 0 then
    table.insert(lines, 1, "")
    table.insert(lines, 1, "Overlord: " .. seen .. " of " .. #all .. " (" .. math.floor(seen * 100 / #all + 0.5) .. "%) heard using it since you logged in."
                           .. " At least that many have it: someone who hasn't sent anything yet isn't known.")
  end
  return table.concat(lines, "\n")
end

local deleteFor, deleteUntil = nil, 0
-- The picked event's buttons: Who came, Copy for the site, Add ticks, End event (or Reopen), Delete (the creator's own,
-- or anyone's once the creator has left the guild).
local function drawPicked(e)
  local parts = { whoButton, pk.copy, ticks.button, pk.ends, deleteButton }
  if not e then
    pk.picked:SetText(GREY .. "Pick an event above for its buttons.|r")
    for _, b in ipairs(parts) do b:Hide() end
    return
  end
  local n = #everyone(e)
  pk.picked:SetText(GOLD .. e.title .. "|r" .. GREY .. (e.status == "open" and "   open" or "   ended") .. " · " .. n .. (n == 1 and " person" or " people") .. "|r")
  -- Add ticks: an ended event, once (for every officer). Before it ends, the tooltip says so.
  local tickedBy, at = ticks.by(e)
  ticks.button:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Add one " .. ticks.label(e) .. " tick for everyone on it")
    GameTooltip:AddLine("Works out everyone's new note (their count when the event was made, +1) and opens Ticks with the "
                        .. "list. Safe to press again, by any officer: notes already done show as done"
                        .. (e.status == "open" and ". Still going: press it again at the end for whoever came later." or "."), 1, 1, 1, true)
    if tickedBy then GameTooltip:AddLine("First added by " .. tickedBy .. (at and (", " .. date("%b %d %H:%M", at)) or "") .. ".", 0.7, 0.7, 0.7, true) end
    GameTooltip:Show()
  end)
  ticks.button:SetScript("OnLeave", function() GameTooltip:Hide() end)
  ticks.button:SetScript("OnClick", function() ticks.add(e); draw() end)
  ticks.button:SetText("Add " .. ticks.label(e) .. " ticks")
  if n > 0 then ticks.button:Enable(); whoButton:Enable(); pk.copy:Enable() else ticks.button:Disable(); whoButton:Disable(); pk.copy:Disable() end
  whoButton:SetScript("OnClick", function()
    ns.showText("events", GOLD .. e.title .. "|r: " .. n .. (n == 1 and " person" or " people") .. ", raid by raid. * had raid assist.",
                whoText(e), "Back", function() showEvents() end)
  end)
  pk.copy:SetScript("OnClick", function()
    local text, count = exportText(e)
    local helpers = #assists(e)
    ns.showText("events", "Press Ctrl+C to copy, then paste it into the event's \"Who was there\" on the site. " .. count .. (count == 1 and " name." or " names.")
                .. (helpers > 0 and (GREY .. " " .. helpers .. " had raid assist: Who came marks them with *.|r") or ""),
                text, "Back", function() showEvents() end)
  end)
  pk.ends:SetText(e.status == "open" and "End event" or "Reopen")
  pk.ends:SetScript("OnClick", function()
    setStatus(e, e.status == "open" and "archived" or "open")
    ns.status:SetText(e.title .. (e.status == "open" and " is open again." or " has ended: Add ticks when you're ready."))
    draw()
  end)
  -- Delete: the creator's own events, or one whose creator has left the guild; a second click within 5 seconds to be sure.
  local gone = ns.shortName(e.by) ~= me() and who.left(e.by)
  deleteButton:SetScript("OnEnter", gone and function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP")
    GameTooltip:AddLine("Delete")
    GameTooltip:AddLine(e.by .. " made it and has left the guild, so any officer can delete it. Officers with HAMR older than 0.9.2 keep their copy.", 1, 1, 1, true)
    GameTooltip:Show()
  end or nil)
  deleteButton:SetScript("OnLeave", function() GameTooltip:Hide() end)
  if ns.shortName(e.by) == me() or gone then
    local armed = deleteFor == e.id and GetTime() < deleteUntil
    deleteButton:SetText(armed and "Sure?" or "Delete")
    deleteButton:SetScript("OnClick", function()
      if deleteFor == e.id and GetTime() < deleteUntil then
        deleteFor = nil
        deleteEvent(e)
      else
        deleteFor, deleteUntil = e.id, GetTime() + 5
        ns.status:SetText(ORANGE .. "Click again within 5 seconds to delete " .. e.title .. " for everyone in the guild who has HAMR.|r")
        draw()
      end
    end)
    deleteButton:Show()
  else
    deleteButton:Hide()
  end
  whoButton:Show(); pk.copy:Show(); ticks.button:Show(); pk.ends:Show()
end

draw = function()
  if not panel:IsVisible() then return end         -- not while the page is closed
  local list = shownList()
  offset = math.max(0, math.min(offset, #list - SHOWN))
  if not (selected and events()[selected]) and list[1] then selected = list[1].id end
  for i, b in ipairs(picks) do
    local e = list[i + offset]
    if e then
      b.text:SetText(rowText(e))
      b.back:SetColorTexture(1, 0.82, 0, e.id == selected and 0.16 or (i % 2 == 0 and 0.03 or 0.06))
      b:SetScript("OnClick", function() selected = e.id; draw() end)
      b.go:Show()
      if e.status == "open" then
        local mine = tiedId() == e.id
        -- Stop tracking takes two clicks: it's easy to take for "stop taking asks", which is the Raid tab's switch.
        -- While tracked, whoever joins your group goes on the list, so stopping early leaves late comers off it.
        local armed = mine and pk.stopFor == e.id and GetTime() < (pk.stopUntil or 0)
        b.go:SetText(mine and (armed and (ORANGE .. "Sure? Stop|r") or "Stop tracking") or "Track my raid")
        b.go:SetScript("OnEnter", mine and function(self)
          GameTooltip:SetOwner(self, "ANCHOR_TOP")
          GameTooltip:AddLine("Stop tracking (two clicks)")
          GameTooltip:AddLine("Keep tracking until the raid is over: whoever joins your group goes on the event's list. "
                              .. "To stop taking " .. keyword() .. " asks, turn off the switch on the Raid tab instead. "
                              .. "End event stops tracking for everyone at the end.", 1, 1, 1, true)
          GameTooltip:Show()
        end or nil)
        b.go:SetScript("OnLeave", function() GameTooltip:Hide() end)
        b.go:SetScript("OnClick", function()
          selected = e.id
          if mine and not (pk.stopFor == e.id and GetTime() < (pk.stopUntil or 0)) then
            pk.stopFor, pk.stopUntil = e.id, GetTime() + 5
            ns.status:SetText(ORANGE .. "Stop tracking? Whoever joins your group after this won't go on " .. e.title .. "'s list. "
                              .. "To stop taking asks, use the Raid tab's switch. Click again within 5 seconds to stop.|r")
            C_Timer.After(5.1, function() if pk.stopFor == e.id and GetTime() >= pk.stopUntil then pk.stopFor = nil; draw() end end)
            draw()
          elseif mine then
            pk.stopFor = nil
            closeRaid()
            ns.status:SetText("Your raid isn't tracked for " .. e.title .. " any more. Its list stays: Track my raid picks it up again.")
            draw()
          else
            openRaid(e)
            ns.showTab("rfd")          -- on to the Raid tab, where the asks are taken
          end
        end)
      elseif not e.ticked and next(e.people) then
        b.go:SetText("Add " .. ticks.label(e) .. " ticks")
        b.go:SetScript("OnClick", function() selected = e.id; ticks.add(e) end)
      else
        b.go:Hide()
      end
      b:Show()
    else
      b:Hide()
    end
  end
  if #list == 0 then
    empty:SetText("No events yet. Name one above, pick CTA or HW, and Create: it's shared with the guild. Then Track my raid.")
    empty:Show()
  else
    empty:Hide()
  end
  pager:SetText(#list > SHOWN and ((offset + 1) .. "-" .. math.min(offset + SHOWN, #list) .. " of " .. #list .. ", scroll for more") or "")
  local e = selected and events()[selected]
  if e and (e.status == "deleted" or not belongs(e)) then e = nil end
  drawPicked(e)
end

startButton:SetScript("OnClick", function()
  local e = create(nameBox:GetText(), ticks.pick)
  if not e then return end
  nameBox:SetText("")
  nameBox:ClearFocus()
  namePrompt:Show()
  selected, offset = e.id, 0
  ns.status:SetText(GREEN .. e.title .. " is created and shared with the guild.|r Track my raid puts your group on its list.")
  draw()
end)
nameBox:SetScript("OnEnterPressed", function() startButton:Click() end)
panel:EnableMouseWheel(true)
panel:SetScript("OnMouseWheel", function(_, delta) offset = offset - delta; draw() end)

showEvents = function()
  ns.open("events", "")
  panel:Show()
  draw()
end
ns.addTab("events", "Events", function() showEvents() end)

-- The event in the title bar: the one you track, else how many are open. Clicking it opens the Events tab, or goes
-- back to the tab you were on.
ns.pill:SetScript("OnClick", function() if panel:IsVisible() then ns.backTab() else showEvents() end end)
function pk.pill()
  local e = tiedId() and events()[tiedId()]
  if e and e.status == "open" and belongs(e) then
    local kind = (ticks.kindOf(e) == "hw" and "|cff6fb7ffHW|r  " or "|cffff9a2eCTA|r  ")
    ns.pill.text:SetText(kind .. e.title .. GREY .. "  · tracking" .. "|r" .. (rfdOn(e) and (GREEN .. "  · " .. keyword() .. " ON|r") or ""))
    return
  end
  local going = 0
  for _, x in pairs(events()) do if x.status == "open" and belongs(x) then going = going + 1 end end
  ns.pill.text:SetText(going > 0 and (GOLD .. "Pick an event|r" .. GREY .. "  · " .. going .. " open|r") or (GOLD .. "Events|r" .. GREY .. "  · none open: make one|r"))
end
function ns.onOpen(key)
  local on = key == "events"
  ns.pill.arrow:SetTexture(on and "Interface\\Buttons\\Arrow-Up-Up" or "Interface\\Buttons\\Arrow-Down-Up")
  ns.pill.edge:SetColorTexture(1, 0.82, 0, on and 0.9 or 0.35)
  pk.pill()
end

-- For Ticks' first step: the newest ended event in this guild with people on it and no ticks added yet.
function ns.toTick()
  local best
  for _, e in pairs(events()) do
    if e.status == "archived" and belongs(e) and not e.ticked and next(e.people) and (not best or e.created > best.created) then best = e end
  end
  return best and { title = best.title, label = ticks.label(best), add = function() ticks.add(best) end }
end

---------------------------------------------------------------------------------------------------------------------
-- The Raid tab: everything about building raids on one page. On the left your raid: how full it is, the switch for
-- taking asks (the keyword, RFD unless changed) for the event you track, and your group's buttons. On the right the
-- officers filling for that event and their layers, the last few asks and what came of them, and saved raids to
-- re-invite (your saved groups and the event's raids). Who asked, in full, is a button at the bottom. The fields
-- live in one table (`ui`): this file is near Lua's limit of 200 locals.
local ui = { ROWS = 4, ASKS = 5, FILLERS = 5, disbandArmed = -100 }
local drawFill          -- below
local fill = CreateFrame("Frame", nil, ns.frame)
fill:SetPoint("TOPLEFT", 24, -92)
fill:SetPoint("BOTTOMRIGHT", -24, 54)
fill:Hide()
table.insert(ns.panels, fill)

function ui.text(font, x, y, width)
  local t = (ui.parent or fill):CreateFontString(nil, "OVERLAY", font)
  t:SetPoint("TOPLEFT", x, y)
  if width then t:SetWidth(width) end
  t:SetJustifyH("LEFT")
  return t
end
function ui.head(x, y, text)
  local t = ui.text("GameFontNormalSmall", x, y)
  t:SetText(text)
  return t
end
function ui.button(width, label, x, y)
  local b = CreateFrame("Button", nil, ui.parent or fill, "UIPanelButtonTemplate")
  b:SetSize(width, 22)
  b:SetPoint("TOPLEFT", x, y)
  b:SetText(label)
  return b
end
function ui.tick(x, y, label)
  local c = CreateFrame("CheckButton", nil, ui.parent or fill)
  c:SetSize(22, 22)
  c:SetPoint("TOPLEFT", x, y)
  c:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
  c:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
  c:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
  c:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
  c.label = (ui.parent or fill):CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  c.label:SetPoint("LEFT", c, "RIGHT", 2, 0)
  c.label:SetText(label)
  return c
end
function ui.box(x, y, w, h, a)
  local t = (ui.parent or fill):CreateTexture(nil, "BACKGROUND")
  t:SetPoint("TOPLEFT", x, y)
  t:SetSize(w, h)
  t:SetColorTexture(0, 0, 0, a)
  return t
end

-- The left column is a frame of its own, so Raid options can take its place while the right side stays in view.
ui.left = CreateFrame("Frame", nil, fill)
ui.left:SetPoint("TOPLEFT", 0, 0)
ui.left:SetPoint("BOTTOMLEFT", 0, 0)
ui.left:SetWidth(260)
ui.parent = ui.left

-- Your raid: how many are in it, of the raid size (the options' "Raid size", here too: 39 keeps a place for someone
-- moving layers), a bar, and what kind of group it is.
ui.box(0, 0, 260, 92, 0.3)
ui.head(10, -8, "Your raid")
ui.count = ui.left:CreateFontString(nil, "OVERLAY")
ui.count:SetFontObject(rawget(_G, "GameFontNormalHuge") or GameFontNormalLarge)          -- the biggest the client has
ui.count:SetPoint("TOPLEFT", 10, -24)
ui.count:SetTextColor(1, 1, 1)
ui.of = ui.left:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
ui.of:SetPoint("BOTTOMLEFT", ui.count, "BOTTOMRIGHT", 6, 1)
ui.of:SetTextColor(0.7, 0.7, 0.7)
ui.of:SetText("/")
ui.capBox = CreateFrame("EditBox", nil, ui.left)
ui.capBox:SetSize(34, 20)
ui.capBox:SetPoint("LEFT", ui.of, "RIGHT", 4, 0)
ui.capBox:SetAutoFocus(false)
ui.capBox:SetMaxLetters(2)
ui.capBox:SetNumeric(true)
ui.capBox:SetFontObject(ChatFontNormal)
ui.capBox:SetTextInsets(6, 6, 0, 0)
ui.capBack = ui.capBox:CreateTexture(nil, "BACKGROUND")
ui.capBack:SetAllPoints()
ui.capBack:SetColorTexture(0, 0, 0, 0.5)
ui.capLabel = ui.left:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
ui.capLabel:SetPoint("LEFT", ui.capBox, "RIGHT", 6, 0)
ui.capLabel:SetText("raid size")
function ui.saveCap(self)
  ns.setOption("raidCap", tonumber(self:GetText()))
  self:SetText(tostring(ns.raidCap or 40))
  self:ClearFocus()
  if drawFill then drawFill() end
end
ui.capBox:SetScript("OnEnterPressed", function(self) ui.saveCap(self) end)
ui.capBox:SetScript("OnEditFocusLost", function(self) if self:GetText() ~= tostring(ns.raidCap or 40) then ui.saveCap(self) end end)
ui.capBox:SetScript("OnEscapePressed", function(self) self:SetText(tostring(ns.raidCap or 40)); self:ClearFocus() end)
ui.barBack = ui.box(10, -58, 240, 8, 0.5)
ui.bar = ui.left:CreateTexture(nil, "ARTWORK")
ui.bar:SetPoint("TOPLEFT", ui.barBack, "TOPLEFT")
ui.bar:SetHeight(8)
ui.bar:SetColorTexture(1, 0.82, 0, 1)
ui.state = ui.text("GameFontHighlightSmall", 10, -72, 240)
if ui.state.SetWordWrap then ui.state:SetWordWrap(false) end

-- The switch: taking asks for the event you track. Green while on; it turns itself off when your raid is full (the
-- options say whether), so the next officer takes over. With no event tracked it opens the Events tab instead.
ui.askTick = CreateFrame("CheckButton", nil, ui.left)
ui.askTick:SetSize(260, 50)
ui.askTick:SetPoint("TOPLEFT", 0, -100)
ui.askBack = ui.askTick:CreateTexture(nil, "BACKGROUND")
ui.askBack:SetAllPoints()
ui.askGlow = ui.askTick:CreateTexture(nil, "HIGHLIGHT")
ui.askGlow:SetAllPoints()
ui.askGlow:SetColorTexture(1, 0.82, 0, 0.08)
ui.track = ui.askTick:CreateTexture(nil, "ARTWORK")
ui.track:SetSize(36, 18)
ui.track:SetPoint("LEFT", 10, 0)
ui.knob = ui.askTick:CreateTexture(nil, "OVERLAY")
ui.knob:SetSize(14, 14)
ui.askTitle = ui.askTick:CreateFontString(nil, "OVERLAY", "GameFontNormal")
ui.askTitle:SetPoint("TOPLEFT", 56, -9)
ui.askTitle:SetPoint("RIGHT", -6, 0)
ui.askTitle:SetJustifyH("LEFT")
ui.askSub = ui.askTick:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
ui.askSub:SetPoint("TOPLEFT", 56, -27)
ui.askSub:SetPoint("RIGHT", -6, 0)
ui.askSub:SetJustifyH("LEFT")
if ui.askSub.SetWordWrap then ui.askSub:SetWordWrap(false) end
function ui.askLook(on)
  ui.askTick:SetChecked(on and true or false)
  ui.askBack:SetColorTexture(on and 0.11 or 1, on and 0.3 or 1, on and 0.14 or 1, on and 0.95 or 0.06)
  ui.track:SetColorTexture(on and 0.36 or 0.3, on and 0.81 or 0.3, on and 0.46 or 0.3, 1)
  ui.knob:SetColorTexture(on and 0.09 or 0.85, on and 0.07 or 0.85, on and 0.06 or 0.85, 1)
  ui.knob:ClearAllPoints()
  ui.knob:SetPoint(on and "RIGHT" or "LEFT", ui.track, on and "RIGHT" or "LEFT", on and -2 or 2, 0)
end

-- Your group's buttons: Invite everyone on the event, then Save group, Convert to raid and Disband.
ui.allBtn = ui.button(260, "Invite everyone", 0, -158)
ui.allBtn:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_TOP")
  GameTooltip:AddLine("Invite everyone on the event")
  GameTooltip:AddLine("Everyone on the event who isn't in your group (the latest raid's people first), into your group. Offline guildies are skipped.", 1, 1, 1, true)
  GameTooltip:Show()
end)
ui.allBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
ui.saveBtn = ui.button(84, "Save group", 0, -186)
ui.raidBtn = ui.button(100, "Convert to raid", 88, -186)
ui.disbandBtn = ui.button(68, "Disband", 192, -186)
ui.autoRaid = ui.tick(0, -212, "Auto convert to raid")

-- Warn all raids (the raid leader's ask, 2026-12-12): the warning goes out in your own raid, since you pressed the
-- button, and to every officer whose HAMR tracks the same event. They see it with Put in chat, which types /rw and
-- the warning into their chat box for them to send: HAMR never speaks for an officer.
ui.warnBox = CreateFrame("EditBox", nil, ui.left)
ui.warnBox:SetSize(150, 22)
ui.warnBox:SetPoint("TOPLEFT", 0, -240)
ui.warnBox:SetAutoFocus(false)
ui.warnBox:SetMaxLetters(200)
ui.warnBox:SetFontObject(ChatFontNormal)
ui.warnBox:SetTextInsets(6, 6, 0, 0)
ui.warnBack = ui.warnBox:CreateTexture(nil, "BACKGROUND")
ui.warnBack:SetAllPoints()
ui.warnBack:SetColorTexture(0, 0, 0, 0.5)
ui.warnHint = ui.warnBox:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
ui.warnHint:SetPoint("LEFT", 6, 0)
ui.warnHint:SetText("Type a raid warning")
ui.warnBtn = ui.button(106, "Warn all raids", 154, -240)
-- The officer's own choice (off at first): pass the others' warnings on in your raid without a click, but only from
-- ranks ticked for raid assist (Raid options), so not just anyone with HAMR can speak in your raid.
ui.passTick = ui.tick(0, -266, "Pass on warnings by itself")
ui.notes = ui.text("GameFontHighlightSmall", 0, -294, 260)
ui.notes:SetJustifyV("TOP")

ui.parent = nil

-- Raid options, in the left column's place (the window's Raid options button, which then reads Done): the raid
-- settings an officer changes mid-raid, while officers filling, asks and saved raids stay in view on the right. The
-- rest is in HAMR's options (More options). The bottom 30 px stay free for the Invite button, when it shows.
ui.setup = CreateFrame("Frame", nil, fill)
ui.setup:SetPoint("TOPLEFT", 0, 0)
ui.setup:SetPoint("BOTTOMLEFT", 0, 0)
ui.setup:SetWidth(260)
ui.setup:Hide()
ui.parent = ui.setup
ui.box(0, 0, 260, 322, 0.3)
ui.head(10, -8, "Raid options")
function ui.edit(x, y, width, letters, numeric)
  local b = CreateFrame("EditBox", nil, ui.setup)
  b:SetSize(width, 20)
  b:SetPoint("TOPLEFT", x, y)
  b:SetAutoFocus(false)
  b:SetMaxLetters(letters)
  if numeric then b:SetNumeric(true) end
  b:SetFontObject(ChatFontNormal)
  b:SetTextInsets(6, 6, 0, 0)
  local back = b:CreateTexture(nil, "BACKGROUND")
  back:SetAllPoints()
  back:SetColorTexture(0, 0, 0, 0.5)
  return b
end
ui.text("GameFontHighlightSmall", 10, -32):SetText("Raid size")
ui.setCap = ui.edit(66, -28, 34, 2, true)
ui.text("GameFontHighlightSmall", 118, -32):SetText("Keyword")
ui.setWord = ui.edit(170, -28, 80, 12)
ui.text("GameFontDisableSmall", 10, -54, 240):SetText("39 keeps a place for someone moving layers.")
function ui.keep(box, key, now)
  ns.setOption(key, key == "raidCap" and tonumber(box:GetText()) or box:GetText())
  box:SetText(tostring(now()))
  box:ClearFocus()
  if drawFill then drawFill() end
end
for _, f in ipairs({ { ui.setCap, "raidCap", function() return ns.raidCap or 40 end },
                     { ui.setWord, "keyword", function() return ns.keyword or "RFD" end } }) do
  local box, key, now = f[1], f[2], f[3]
  box:SetScript("OnEnterPressed", function(self) ui.keep(self, key, now) end)
  box:SetScript("OnEditFocusLost", function(self) if self:GetText() ~= tostring(now()) then ui.keep(self, key, now) end end)
  box:SetScript("OnEscapePressed", function(self) self:SetText(tostring(now())); self:ClearFocus() end)
end
ui.head(10, -78, "Take asks from")
ui.setTicks = {
  { ui.tick(10, -94, "Whispers"), "whisperInvites", function() return ns.whisperInvites ~= false end },
  { ui.tick(130, -94, "Guild chat"), "guildChat", function() return ns.guildChatInvites ~= false end },
  { ui.tick(10, -118, "Turn off taking asks when I'm full"), "untickFull", function() return ns.untickFull ~= false end },
  { ui.tick(10, -150, "Raid assist, in raids I lead, for:"), "autoAssist", function() return ns.autoAssist ~= false end },
}
for _, t in ipairs(ui.setTicks) do
  local key = t[2]
  t[1]:SetScript("OnClick", function(self) ns.setOption(key, self:GetChecked() and true or false); drawFill() end)
end
-- This guild's ranks, two columns of five (the game allows ten), ticked as in the options.
ui.rankTicks = {}
for i = 1, 10 do
  local c = ui.tick(26 + math.floor((i - 1) / 5) * 116, -172 - ((i - 1) % 5) * 22, "")
  c.label:SetWidth(92)
  c.label:SetJustifyH("LEFT")
  if c.label.SetWordWrap then c.label:SetWordWrap(false) end
  c:SetScript("OnClick", function(self) if ns.setAssistTick then ns.setAssistTick(self.rank, self:GetChecked()) end end)
  ui.rankTicks[i] = c
end
ui.rankNote = ui.text("GameFontDisableSmall", 26, -176, 220)
ui.moreBtn = ui.button(120, "More options", 10, -292)
ui.moreBtn:SetScript("OnClick", function() if ns.openOptions then ns.openOptions() end end)
ui.parent = nil

function ui.drawSetup()
  if not ui.setCap:HasFocus() then ui.setCap:SetText(tostring(ns.raidCap or 40)) end
  if not ui.setWord:HasFocus() then ui.setWord:SetText(ns.keyword or "RFD") end
  for _, t in ipairs(ui.setTicks) do t[1]:SetChecked(t[3]()) end
  local ranks = ns.guildRanks and ns.guildRanks() or {}
  local ticked = ns.assistTicks and ns.assistTicks() or {}
  for i, c in ipairs(ui.rankTicks) do
    local r = ranks[i]
    if r and r ~= "" then
      c.rank = r
      c.label:SetText(r)
      c:SetChecked(ticked[ns.lower(r)] == true)
      c:Show()
      c.label:Show()
    else
      c:Hide()
      c.label:Hide()
    end
  end
  ui.rankNote:SetText(#ranks == 0 and "Your guild's ranks show here once you're in a guild." or "")
end
-- Raid options and Done: swaps the left column. Not in combat: the Disband and Invite buttons laid over it can't
-- move then.
function ui.showSetup(on)
  if on and InCombatLockdown and InCombatLockdown() then
    ns.status:SetText("Raid options open after combat.")
    return
  end
  ui.setupOn = on and true or false
  if ui.setupOn then ui.left:Hide(); ui.drawSetup(); ui.setup:Show() else ui.setup:Hide(); ui.left:Show() end
  ns.second:SetText(ui.setupOn and "Done" or "Raid options")
  if ui.sync then ui.sync() end
end

-- The right side: officers filling, the last asks, saved raids.
ui.fillHead = ui.head(276, -2, "Officers filling")
ui.fillers = ui.text("GameFontHighlightSmall", 276, -18, 276)
ui.fillers:SetJustifyV("TOP")
ui.askHead = ui.head(276, -112, "Asks")
ui.askRows = {}
for i = 1, ui.ASKS do
  ui.askRows[i] = ui.text("GameFontHighlightSmall", 276, -128 - (i - 1) * 16, 276)
  if ui.askRows[i].SetWordWrap then ui.askRows[i]:SetWordWrap(false) end
end
ui.savedHead = ui.head(276, -214, "Saved raids")
ui.rows = {}
for i = 1, ui.ROWS do
  local b = CreateFrame("Frame", nil, fill)
  b:SetSize(276, 22)
  b:SetPoint("TOPLEFT", 276, -230 - (i - 1) * 25)
  b.back = b:CreateTexture(nil, "BACKGROUND")
  b.back:SetAllPoints()
  b.back:SetColorTexture(1, 1, 1, i % 2 == 0 and 0.03 or 0.06)
  b.text = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  b.text:SetPoint("LEFT", 6, 0)
  b.text:SetPoint("RIGHT", -104, 0)
  b.text:SetJustifyH("LEFT")
  b.text:SetWordWrap(false)
  b.go = CreateFrame("Button", nil, b, "UIPanelButtonTemplate")
  b.go:SetSize(100, 20)
  b.go:SetPoint("RIGHT", -2, 0)
  ui.rows[i] = b
end

local function rowTime(at) return date("%H:%M", at) end

-- Saved raids, newest first: your saved groups, and the raids of the event you track.
function ui.savedItems()
  local items = {}
  for _, s in ipairs(grp.history()) do
    items[#items + 1] = { at = s.at or 0, names = s.names, source = s,
                          text = GOLD .. (s.how == "disbanded" and "Disbanded " or "Saved ") .. rowTime(s.at or 0) .. "|r" .. GREY .. "  "
                                 .. #s.names .. " people" .. (s.event and (" · " .. s.event) or "") .. "|r" }
  end
  local e = tiedId() and events()[tiedId()]
  if e and belongs(e) then
    local mine = store().raid[me()]
    for i, r in ipairs(raidList(e)) do
      local names = {}
      for n in pairs(r.people) do names[#names + 1] = n end
      items[#items + 1] = { at = r.at or 0, names = names, source = r,
                            text = (mine == r.key and GREEN or GOLD) .. "Raid " .. i .. "|r" .. GREY .. "  " .. raidSize(r) .. " · by " .. r.by
                                   .. (mine == r.key and " · yours" or "") .. "|r" }
    end
  end
  table.sort(items, function(a, b) return a.at > b.at end)
  return items
end

function ui.drawGroup(e)
  local leadsParty = IsInGroup() and UnitIsGroupLeader("player")
  if IsInGroup() then ui.saveBtn:Enable() else ui.saveBtn:Disable() end
  if leadsParty then ui.disbandBtn:Enable() else ui.disbandBtn:Disable() end
  if leadsParty and not IsInRaid() then ui.raidBtn:Enable() else ui.raidBtn:Disable() end
  ui.autoRaid:SetChecked(ns.autoRaid ~= false)
  ui.passTick:SetChecked(ns.passWarnings == true)
  if not ui.capBox:HasFocus() then ui.capBox:SetText(tostring(ns.raidCap or 40)) end
  -- Your raid's card.
  local n = IsInGroup() and GetNumGroupMembers() or 1
  ui.count:SetText(tostring(n))
  ui.bar:SetWidth(math.max(1, math.floor(240 * math.min(1, n / RAID_MAX))))
  local out = e and pendingFor(e) or 0
  local kind = (IsInRaid() and (UnitIsGroupLeader("player") and "A raid you lead" or "In someone else's raid"))
               or (IsInGroup() and (UnitIsGroupLeader("player") and "A party you lead" or "In someone else's party"))
               or (GREY .. "Not in a group: just you|r")
  ui.state:SetText(kind .. (out > 0 and (GREY .. " · " .. out .. " invited|r") or "") .. (n >= RAID_MAX and (GREY .. " · full|r") or ""))
  -- Saved raids.
  local items = ui.savedItems()
  ui.savedHead:SetText("Saved raids" .. GREY .. (#items == 0 and "   none yet: Save group keeps one"
                                                   or (#items > ui.ROWS and ("   newest " .. ui.ROWS .. " of " .. #items) or "")) .. "|r")
  local run = invites.run
  for i, b in ipairs(ui.rows) do
    local item = items[i]
    if item then
      b.text:SetText(item.text)
      if run and run.group and run.source == item.source then
        b.go:SetText("Stop")
        b.go:SetScript("OnClick", function()
          stopInvites("Stopped.")
          drawFill()
        end)
        b.go:Enable()
      else
        local missing = grp.missingOf(item.names)
        b.go:SetText("Re-invite (" .. #missing .. ")")
        b.go:SetScript("OnClick", function()
          local names, offline = grp.missingOf(item.names)
          grp.reinvite(names, offline, item.source)
          drawFill()
        end)
        if #missing > 0 and ns.raidInvites ~= false then b.go:Enable() else b.go:Disable() end
      end
      b:Show()
    else
      b:Hide()
    end
  end
end

ui.saveBtn:SetScript("OnClick", function()
  local n = grp.saveGroup()
  ns.status:SetText(n > 0 and (GREEN .. "Saved your group: " .. n .. " people.|r") or "Nobody to save: you're alone.")
  drawFill()
end)
-- (Disband itself is a secure button laid over this one: see ui.secure below.)
ui.raidBtn:SetScript("OnClick", function() grp.makeRaid(); C_Timer.After(0.5, function() drawFill() end) end)
ui.autoRaid:SetScript("OnClick", function(self)
  ns.setOption("autoRaid", self:GetChecked() and true or false)
  drawFill()
end)

-- Where a warning goes in your own group, and the slash that types it: a raid warning needs lead or assist; without,
-- it's said in raid (or party) chat.
function ui.warnKind()
  if IsInRaid() then
    if UnitIsGroupLeader("player") or (UnitIsGroupAssistant and UnitIsGroupAssistant("player")) then return "RAID_WARNING", "/rw " end
    return "RAID", "/raid "
  elseif IsInGroup() then
    return "PARTY", "/p "
  end
end
-- From the box (its text) or /rwa (typed: tell says how it went in chat, since the window may be closed).
function ui.warn(typed)
  local text = clean(typed or ui.warnBox:GetText(), 200)
  local tell = typed and ns.say or function(t) ns.status:SetText(t) end
  if not typed then ui.warnBox:ClearFocus() end
  if text == "" then
    if typed and not ui.passOn() then
      tell("/rwa <message> - a raid warning in your raid, and for every officer tracking your event. /rwa alone passes "
           .. "on the last warning you got, in your raid.")
    end
    return
  end
  local e = tiedId() and events()[tiedId()]
  if not (e and e.status == "open") then
    tell(ORANGE .. "Not sent: track an event first (Events tab). The warning goes to every raid tracking it.|r")
    return
  end
  if GetTime() - (ui.warnAt or -100) < 3 then
    tell(ORANGE .. "Not sent: wait a few seconds between warnings.|r")
    return
  end
  ui.warnAt = GetTime()
  local kind = ui.warnKind()
  local say = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
  if kind and say then pcall(say, text, kind) end
  send(table.concat({ "RW", e.id, me(), text }, "\t"), "GUILD")
  if not typed then ui.warnBox:SetText("") end
  tell(GREEN .. "Warning sent" .. (kind and " in your group" or "") .. ", and to every officer whose HAMR tracks " .. e.title
       .. ".|r Each of them presses Put in chat to pass it on.")
end
SLASH_HAMRRWA1 = "/rwa"
SlashCmdList.HAMRRWA = function(msg) ui.warn(msg or "") end
ui.warnBox:SetScript("OnEnterPressed", function() ui.warn() end)
ui.warnBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
ui.warnBox:SetScript("OnTextChanged", function(self)
  if self:GetText() == "" then ui.warnHint:Show() else ui.warnHint:Hide() end
end)
ui.warnBtn:SetScript("OnClick", function() ui.warn() end)
ui.warnBtn:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_TOP")
  GameTooltip:AddLine("Warn all raids")
  GameTooltip:AddLine("Your raid gets it at once (a raid warning if you lead or have assist). Every officer whose HAMR tracks the same event sees it on screen, with Put in chat to pass it to their raid.", 1, 1, 1, true)
  GameTooltip:AddLine("Or type /rwa and your message, without opening HAMR.", 0.7, 0.7, 0.7, true)
  GameTooltip:Show()
end)
ui.warnBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
ui.passTick:SetScript("OnClick", function(self)
  ns.setOption("passWarnings", self:GetChecked() and true or false)
  ns.status:SetText(self:GetChecked() and ("Warnings from the ranks ticked for raid assist (Raid options) now go out in your raid by "
                    .. "themselves. Others still pop up for you to pass on.") or "Warnings pop up again, for you to pass on.")
end)
ui.passTick:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_TOP")
  GameTooltip:AddLine("Pass on warnings by itself")
  GameTooltip:AddLine("Another raid's Warn all raids goes out in your raid without a click, when it comes from a rank ticked for raid assist in Raid options. Off: it pops up, and you pass it on (Put in chat, or /rwa).", 1, 1, 1, true)
  GameTooltip:Show()
end)
ui.passTick:SetScript("OnLeave", function() GameTooltip:Hide() end)

-- Another officer's warning, for the event we track. Shown on screen with Put in chat, unless they're in our group
-- (it's there already). Put in chat types it for us: we press Enter to send it, or Escape not to.
-- The last warning we got, said in our own group (/rwa alone, or by itself with the tick). False if there's none from
-- the last few minutes, or we're not in a group; true once it's dealt with (said, or said already).
function ui.passOn(auto)
  local w = ui.lastWarn
  if not (w and GetTime() - w.at <= 300) then return false end
  local kind = ui.warnKind()
  if not kind then return false end
  if w.passed then
    if not auto then ns.say(GREY .. "Already passed on: " .. w.text .. "|r") end
    return true
  end
  local say = (C_ChatInfo and C_ChatInfo.SendChatMessage) or SendChatMessage
  if not (say and pcall(say, w.text, kind)) then return false end
  w.passed = true
  if StaticPopup_Hide then StaticPopup_Hide("HAMR_WARN") end
  ns.say(GREEN .. "Passed on " .. w.from .. "'s warning in your " .. (kind == "PARTY" and "party" or "raid") .. ".|r")
  return true
end

function ui.warnToChat()
  local w, _, slash = ui.lastWarn, ui.warnKind()
  local open = ChatFrame_OpenChat or (ChatFrameUtil and ChatFrameUtil.OpenChat)
  if not (w and slash and open) then return end
  open(slash .. w.text)
  ns.status:SetText("The warning is in your chat box. Press Enter to send it, or Escape not to.")
end
function ui.warned(from, text)
  if from == "" or text == "" then return end
  for n in pairs(groupNow()) do if nameKey(n) == nameKey(from) then return end end
  local w = ui.lastWarn
  if w and w.from == from and w.text == text and GetTime() - w.at < 10 then return end          -- the same one again
  ui.lastWarn = { from = from, text = text, at = GetTime() }
  ns.say(GOLD .. from .. "|r warns all raids: |cffffffff" .. text .. "|r")
  if not IsInGroup() then return end
  local rank = rankOf(from)
  if ns.passWarnings and rank and ns.assistTicks()[ns.lower(rank)] and ui.passOn(true) then return end
  if PlaySound and SOUNDKIT and SOUNDKIT.RAID_WARNING then pcall(PlaySound, SOUNDKIT.RAID_WARNING) end
  if StaticPopupDialogs and StaticPopup_Show then
    StaticPopupDialogs.HAMR_WARN = StaticPopupDialogs.HAMR_WARN or {
      text = "%s warns all raids:\n\n|cffffffff%s|r\n\n(or type /rwa to pass it on)", button1 = "Put in chat", button2 = "Not now",
      OnAccept = function() ui.warnToChat() end, timeout = 120, whileDead = true, hideOnEscape = true, preferredIndex = 3,
    }
    if StaticPopup_Hide then StaticPopup_Hide("HAMR_WARN") end
    StaticPopup_Show("HAMR_WARN", from, text)
  end
end
ns.onWarn = ui.warned

function ui.drawEvent(e)
  local on = e and rfdOn(e)
  ui.askLook(on)
  if e then ui.warnBtn:Enable() else ui.warnBtn:Disable() end
  if not e then
    ui.askTitle:SetText(GREY .. "Take " .. keyword() .. " asks|r")
    ui.askSub:SetText("Track an event first (Events tab).")
    ui.askTick:SetScript("OnClick", function() ui.askLook(false); ns.showTab("events") end)
    ui.allBtn:SetText("Invite everyone")
    ui.allBtn:Disable()
    return
  end
  ui.askTitle:SetText(on and (GREEN .. "Taking " .. keyword() .. " asks|r") or ("|cffffffffTake " .. keyword() .. " asks|r"))
  ui.askSub:SetText(on and (ns.untickFull ~= false and ("Off at " .. RAID_MAX .. ", for the next officer.") or "Stays on when full.")
                    or (GREY .. "Off. Your raid is still tracked.|r"))
  ui.askTick:SetScript("OnClick", function(self)
    store().rfd[e.id] = self:GetChecked() and true or false
    fullUnticked[e.id] = nil
    announceFill(true)
    if not store().rfd[e.id] and invites.run and invites.run.e == e and next(invites.run.fromAsk) then stopInvites("Not taking asks for " .. e.title .. ".")
    elseif not store().rfd[e.id] then
      ns.status:SetText("Not taking asks. Your raid is still tracked for " .. e.title .. ": whoever joins still goes on its list.")
    end
    drawFill()
  end)
  local run = invites.run
  ui.allBtn:Enable()
  if run and run.all and run.e == e then
    ui.allBtn:SetText("Stop")
    ui.allBtn:SetScript("OnClick", function()
      stopInvites("Stopped.")
      drawFill()
    end)
  else
    local names = missingFromAll(e)
    ui.allBtn:SetText("Invite everyone (" .. #names .. ")")
    ui.allBtn:SetScript("OnClick", function()
      local fresh, off = missingFromAll(e)
      local key = IsInGroup() and store().raid[me()]
      local r = (key and e.raids[key]) or raidOf(e, newRaid(e))
      startInvites(e, r, fresh, off)
      if invites.run then invites.run.all = true end
      drawFill()
    end)
    if #names == 0 or ns.raidInvites == false then ui.allBtn:Disable() end
  end
end

-- The officers filling for the event: their marker, how full, whose turn, and their layer next to yours.
ui.LAYER_TEXT = { same = GREEN .. "  same layer as you|r", other = ORANGE .. "  another layer|r", zone = GREY .. "  in another zone|r" }
function ui.fillerLines(e)
  local lines, duty, list = {}, onDuty(e), fillersOf(e)
  for i, f in ipairs(list) do
    if i > ui.FILLERS then lines[#lines + 1] = GREY .. "and " .. (#list - ui.FILLERS) .. " more|r" break end
    local turn = duty == f
    local out = (f.inRaid and f.inRaid < f.count) and (f.count - math.max(1, f.inRaid)) or 0      -- invites out
    local shown = math.min(f.count, RAID_MAX)
    out = math.min(out, math.max(0, shown - math.max(1, f.inRaid or 0)))
    lines[#lines + 1] = iconText(f.icon) .. (turn and GREEN or (f.count >= RAID_MAX and GREY or "|cffffffff")) .. f.name .. "|r" .. GREY .. "  "
                        .. shown .. " / " .. RAID_MAX .. (out > 0 and (" (" .. out .. " invited)") or "") .. (f.count >= RAID_MAX and "  full" or "") .. "|r"
                        .. (turn and (GREEN .. "  taking asks|r") or "")
                        .. (isMe(f.name) and (GREY .. "  (you)|r") or (ui.LAYER_TEXT[layerVs(f) or ""] or ""))
                        .. ((ns.isOld and ns.isOld(f.name)) and (ORANGE .. "  older HAMR: needs the update|r") or "")
  end
  if #list == 0 then lines[#lines + 1] = GREY .. "Nobody is taking asks for it right now.|r" end
  return lines
end

-- The last asks: when, who, what came of it.
function ui.drawAsks()
  ui.askHead:SetText("Asks" .. GREY .. (#asks > ui.ASKS and ("   last " .. ui.ASKS .. " of " .. #asks .. ": Who asked, below, has them all") or "") .. "|r")
  for i, row in ipairs(ui.askRows) do
    local a = asks[i]
    if a then
      local mins = math.floor((GetTime() - a.at) / 60)
      local outcome = tostring(a.outcome or "")
      local color = (outcome:find("join") or outcome:find("invit")) and GREEN
                    or ((outcome:find("turn") or outcome:find("your raid")) and GREY) or ORANGE
      row:SetText(GREY .. (mins < 1 and "now" or (mins .. " min")) .. "|r   " .. a.name .. GREY .. " (" .. a.where .. ")|r   "
                  .. color .. outcome .. "|r")
    else
      row:SetText(i == 1 and (GREY .. "Nobody yet. Guildies ask by whispering you,|r")
                  or (i == 2 and (GREY .. "or saying in guild chat, just \"" .. keyword() .. "\".|r") or ""))
    end
  end
end

drawFill = function()
  if ui.tabLabel then ui.tabLabel() end          -- RFD ON / off on the tab, also when the switch changes here
  if not fill:IsVisible() then return end
  local e = tiedId() and events()[tiedId()]
  if not (e and e.status == "open" and belongs(e)) then e = nil end
  ui.drawGroup(e)
  ui.drawEvent(e)
  ui.drawAsks()
  local lines = {}
  if testCap then
    lines[#lines + 1] = ORANGE .. "PRACTICE: raids count as full at " .. RAID_MAX .. ". /hamr testcap off (or /reload) for the real thing.|r"
  end
  if e and not rfdOn(e) and fullUnticked[e.id] then
    lines[#lines + 1] = GREY .. "Your raid filled up, so taking asks turned itself off: asks go to the next raid. Turn it on to take more.|r"
  end
  if e and rfdOn(e) then           -- is this officer set to take asks?
    if ns.raidInvites == false then
      lines[#lines + 1] = ORANGE .. "Raid invites are off in HAMR's options: HAMR won't invite anyone.|r"
    elseif IsInGroup() and not canInvite() then
      lines[#lines + 1] = ORANGE .. "You can't invite in this group: you need to lead it, or have assist.|r"
    elseif ns.isOld and next(fillers[e.id] or {}) and (function() for _, f in ipairs(fillersOf(e)) do if ns.isOld(f.name) then return true end end end)() then
      lines[#lines + 1] = ORANGE .. "An officer filling has an older HAMR: their raid may take more than its share. Ask them to update.|r"
    end
  end
  if e then
    local total, raids = liveOf(e)
    ui.fillHead:SetText("Officers filling" .. (total > 0 and (GREEN .. "   " .. total .. " in " .. #raids .. (#raids == 1 and " raid" or " raids") .. "|r") or ""))
    ui.fillers:SetText(table.concat(ui.fillerLines(e), "\n"))
    local others = false
    for _, f in ipairs(fillersOf(e)) do if not isMe(f.name) then others = true end end
    if others and not myLayer() then
      lines[#lines + 1] = GREY .. "Layers: target or mouse over any NPC, and HAMR tells you who is on yours.|r"
    end
    local wait = waitingFor(e)
    if #wait > 0 then
      local names = {}
      for i, w in ipairs(wait) do if i > 8 then break end names[i] = w.name end
      lines[#lines + 1] = ORANGE .. "Waiting for room: " .. #wait .. "|r" .. GREY .. "   " .. table.concat(names, ", ") .. (#wait > 8 and "..." or "")
                          .. "  (invited in order as a raid has room)|r"
    end
  else
    ui.fillHead:SetText("Officers filling")
    ui.fillers:SetText(GREY .. "No event tracked. On the Events tab, Track my raid on one.|r")
  end
  ui.notes:SetText(table.concat(lines, "\n"))
  ns.action:SetText("Who asked (" .. #asks .. ")")
  ui.sync()
end

-- Secure buttons, the game's own kind: a click runs /invite or /uninvite as if the officer typed it, the only way an
-- addon may invite on WoW Forever. They're parented to UIParent and placed over their spot by position, never
-- anchored to HAMR's window, so the window stays free to close in combat (Guildy does the same). They're changed only
-- out of combat. Invite sends the next batch (up to 10, as many as the group has room for); Disband arms on the first
-- click and removes everyone on the second, saving the group first.
function ui.secure(name, spot)
  local b = CreateFrame("Button", name, UIParent, "SecureActionButtonTemplate,UIPanelButtonTemplate")
  b:RegisterForClicks("AnyUp", "AnyDown")
  b:Hide()
  b.spot = spot
  return b
end
function ui.isAction(down)          -- the edge the game acts on: key down or up, as its setting says
  local onDown = GetCVarBool and GetCVarBool("ActionButtonUseKeyDown")
  return (down and onDown and true) or (not down and not onDown) or false
end
function ui.place(b, show)
  if not show then b:Hide() return end
  local spot = b.spot
  local left, bottom = spot:GetLeft(), spot:GetBottom()
  if not (left and bottom) then b:Hide() return end
  b:SetScale(spot:GetEffectiveScale() / UIParent:GetEffectiveScale())
  b:SetSize(spot:GetWidth(), spot:GetHeight())
  b:ClearAllPoints()
  b:SetPoint("BOTTOMLEFT", UIParent, "BOTTOMLEFT", left, bottom)
  b:SetFrameStrata(ns.frame:GetFrameStrata())
  b:SetFrameLevel(ns.frame:GetFrameLevel() + 30)
  b:Show()
end

ui.inviteSpot = CreateFrame("Frame", nil, fill)
ui.inviteSpot:SetSize(260, 24)
ui.inviteSpot:SetPoint("BOTTOMLEFT", 0, 0)
ui.invite = ui.secure("HAMRInviteButton", ui.inviteSpot)
ui.invite:SetScript("PostClick", function(self, _, down)
  if not ui.isAction(down) or not (ui.batch and ui.batch[1]) then return end
  local list = ui.batch
  ui.batch = nil
  invites.clicked(list)
  ui.sync()
end)
ui.disband = ui.secure("HAMRDisbandButton", ui.disbandBtn)
ui.disband:SetScript("PreClick", function(self, _, down)
  if ui.isAction(down) and ui.armed then grp.saveGroup("disbanded") end         -- before anyone is removed
end)
ui.disband:SetScript("PostClick", function(self, _, down)
  if not ui.isAction(down) then return end
  if ui.armed then
    ui.armed = nil
    local leave = (C_PartyInfo and C_PartyInfo.LeaveParty) or LeaveParty
    if leave then pcall(leave) end
    ns.status:SetText(GREEN .. "Disbanded. Your group is saved: Re-invite brings it back.|r")
  else
    ui.armed = GetTime()
    ns.status:SetText("Disband removes everyone and leaves. Your group is saved first, for Re-invite.")
    C_Timer.After(4.1, function() if ui.armed and GetTime() - ui.armed > 4 then ui.armed = nil; ui.sync() end end)
  end
  ui.sync()
  drawFill()
end)

function ui.short(list)
  local text = table.concat(list, ", ")
  return #text > 24 and (text:sub(1, 22) .. "...") or text
end
function ui.sync()
  if InCombatLockdown and InCombatLockdown() then return end
  local shown = fill:IsVisible()
  local run = invites.run
  local b = ui.invite
  if shown and run and invites.byClick then
    local list, why = invites.batch()
    local lines = {}
    for i, n in ipairs(list) do lines[i] = "/invite " .. inviteName(n) end
    ui.batch = list
    b:SetAttribute("type", #list > 0 and "macro" or nil)
    b:SetAttribute("macrotext", table.concat(lines, "\n"))
    b:SetText(#list > 0 and ("Invite " .. #list .. ": " .. ui.short(list)) or (why or "Nobody to invite"))
    if #list > 0 then b:Enable() else b:Disable() end
    ui.place(b, true)
  else
    ui.batch = nil
    b:SetAttribute("type", nil)
    ui.place(b, false)
  end
  local d = ui.disband
  if shown and ui.left:IsShown() and IsInGroup() and UnitIsGroupLeader("player") then
    local lines = {}
    if ui.armed then for n in pairs(groupNow()) do if not isMe(n) then lines[#lines + 1] = "/uninvite " .. inviteName(n) end end end
    d:SetAttribute("type", "macro")
    d:SetAttribute("macrotext", table.concat(lines, "\n"))
    d:SetText(ui.armed and (ORANGE .. "Sure?|r") or "Disband")
    ui.place(d, true)
    ui.disbandBtn:SetAlpha(0)
  else
    ui.armed = nil
    d:SetAttribute("type", nil)
    ui.place(d, false)
    ui.disbandBtn:SetAlpha(1)
  end
end
ui.since = 0
fill:SetScript("OnUpdate", function(_, elapsed)          -- follows the window when it's moved
  ui.since = ui.since + elapsed
  if ui.since < 0.5 then return end
  ui.since = 0
  ui.sync()
end)
fill:SetScript("OnHide", function() ui.sync() end)

-- Who asked, and what came of it: a page of its own, Back returns.
function ui.askList()
  local out = {}
  for _, a in ipairs(asks) do
    local mins = math.floor((GetTime() - a.at) / 60)
    out[#out + 1] = a.name .. "  (" .. a.where .. ", " .. (mins < 1 and "just now" or (mins .. " min ago")) .. "): " .. a.outcome
  end
  return #out > 0 and table.concat(out, "\n") or ("Nobody yet. A guildie whispers you, or says in guild chat, just \"" .. keyword() .. "\".")
end

local function showFill()
  ns.open("rfd", "")
  fill:Show()
  ns.action:SetScript("OnClick", function()
    ns.showText("rfd", "Who asked for \"" .. keyword() .. "\", newest first, and what came of it.", ui.askList(), "Back", function() ns.showTab("rfd") end)
  end)
  ns.action:Show()
  ns.second:SetScript("OnClick", function() ui.showSetup(not ui.setupOn) end)
  ns.second:Show()
  ui.showSetup(false)          -- the tab opens on your raid
  drawFill()
end
local fillTab = ns.addTab("rfd", "Raid", function() showFill() end)
-- /hamr testcap: for a practice run with a handful of people, raids count as full at n (nil: 40). Not saved.
function ns.setTestCap(n)
  testCap = n
  setCap()
  announceFill(true)
  drawFill()
end
-- The tab's name says RFD ON in green while you take asks for the event you track, whatever is showing; the event in
-- the title bar keeps up too.
function ui.tabLabel()
  local e = tiedId() and events()[tiedId()]
  local on = e and e.status == "open" and belongs(e) and rfdOn(e)
  fillTab.label:SetText(on and ("Raid  " .. GREEN .. keyword() .. " ON|r") or "Raid")
  pk.pill()
end
local redrawFill = draw
draw = function() ui.tabLabel(); redrawFill(); drawFill() end

function ns.onOptions()
  setCap()
  ui.tabLabel()
  if ui.setupOn and ui.setup:IsVisible() then ui.drawSetup() end          -- changed in HAMR's options window
  if draw then draw() end
end

-- For tests and other files.
ns.events = { rfd = ui, ticks = ticks, create = create, openRaid = openRaid, closeRaid = closeRaid, setStatus = setStatus, scan = scan, liveOf = liveOf,
              exportText = exportText, all = events, upsert = upsert, addPeople = addPeople, send = send, raidList = raidList,
              missingFrom = missingFrom, startInvites = startInvites, inviteNext = inviteNext, invites = invites,
              stopInvites = stopInvites, whoText = whoText, deleteEvent = function(e) deleteEvent(e) end, belongs = belongs,
              shownList = function() return shownList() end }
