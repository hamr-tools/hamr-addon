-- HAMR: copies the raid list and the guild's tick notes out of the game for the HAMR Tools site, and lines up the site's
-- totals as a list of notes for officers to paste into the game's guild window, one after another. Since Blizzard's
-- March 2026 hotfix addons can't write guild notes (C_GuildInfo.SetNote is only allowed from the game's own, untouched
-- UI, even on a click), so HAMR never tries: it copies, the officer pastes, and HAMR watches the roster to tick it off.
-- Nothing leaves the game. The only messages are between guildies' copies of the addon (which notes are done, and
-- Events.lua's shared events).

local MAX_NOTE = 31
-- Exports say which game they came from, so the site won't match retail names against Forever's guild or the other way.
local GAME = (WOW_PROJECT_ID and WOW_PROJECT_MAINLINE and WOW_PROJECT_ID == WOW_PROJECT_MAINLINE) and "retail" or "forever"
local GAME_LABEL = GAME == "retail" and "Retail" or "Forever"
local ADDON_NAME, ns = ...
ADDON_NAME, ns = ADDON_NAME or "HAMR", ns or {}      -- ns is shared with the addon's other files (Onboarding.lua)
ns.game = GAME          -- Events.lua: on Forever, invites need a click
local getMeta = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
local VERSION = (getMeta and getMeta(ADDON_NAME, "Version")) or "?"          -- from HAMR.toc
local ICON = "Interface\\AddOns\\" .. ADDON_NAME .. "\\icon"
local KINDS = { { key = "cta", label = "CTA", pattern = "[Cc][Tt][Aa]" }, { key = "hw", label = "HW", pattern = "[Hh][Ww]" } }

local function trim(s) return (s:gsub("^%s*(.-)%s*$", "%1")) end
local function lower(s) return string.lower(s or "") end
local function shortName(name) return name:match("^([^%-]+)") or name end
local function firstWord(name) return name:match("^(%S+)") or name end
local function now() return GetServerTime and GetServerTime() or time() end
local function say(text) DEFAULT_CHAT_FRAME:AddMessage("|cffe08a43HAMR|r " .. text) end

---------------------------------------------------------------------------------------------------------------------
-- Notes: "Main CTA:15 HW:", a blank meaning none.

local function noteCounts(note)
  local counts, found = {}, false
  for _, k in ipairs(KINDS) do
    local n = note:match(k.pattern .. "[%s:%.]*(%d*)")      -- "CTA:4", "CTA: 4", "CTA 4", "HW:.3"
    if n then found = true end
    counts[k.key] = tonumber(n) or 0
  end
  return found and counts or nil
end

-- CBH writes an alt's note "Alt Skargrim CTA: HW:" (or "Alt of Mundo ..."): counts, but the ticks belong on the main's.
-- Returns the main's name when the note gives one, else true; nil for anything else.
local function altOf(note)
  local t = trim(note or "")
  if lower(t:match("^(%a+)") or "") ~= "alt" then return nil end
  local main = t:match("^%a+%s+[Oo][Ff]%s+([^%s%d:]+)") or t:match("^%a+%s+([^%s%d:]+)")
  if main and (lower(main) == "cta" or lower(main) == "hw") then main = nil end
  return main or true
end

-- Changes only the numbers, so "Main" and anything else the officers wrote stays as it was.
local function withCounts(note, counts)
  if not noteCounts(note) then
    note = "Main"
  end
  for _, k in ipairs(KINDS) do
    local text = counts[k.key] > 0 and tostring(counts[k.key]) or ""
    local out, n = note:gsub("(" .. k.pattern .. "[%s:%.]*)%d+", "%1" .. text, 1)     -- keeps however the number was written
    if n == 0 then out, n = note:gsub("(" .. k.pattern .. "%s*:)", "%1" .. text, 1) end     -- "CTA:" with nothing after
    note = n > 0 and out or (note .. " " .. k.label .. ":" .. text)
  end
  return note
end

---------------------------------------------------------------------------------------------------------------------
-- The guild roster. Offline members are only listed while "Show offline members" is on, so it is on while we work.

local savedShowOffline

local function showOffline()
  if SetGuildRosterShowOffline and GetGuildRosterShowOffline and savedShowOffline == nil then
    savedShowOffline = GetGuildRosterShowOffline()
    SetGuildRosterShowOffline(true)
  end
end

local function restoreOffline()
  if savedShowOffline ~= nil and SetGuildRosterShowOffline then
    SetGuildRosterShowOffline(savedShowOffline)
  end
  savedShowOffline = nil
end

local function rosterEntries()
  local list = {}
  for i = 1, (GetNumGuildMembers() or 0) do
    local name, rank, rankIndex, _, _, _, note, _, _, _, _, _, _, _, _, _, guid = GetGuildRosterInfo(i)
    if name then list[#list + 1] = { index = i, name = name, note = note or "", guid = guid, rank = rank or "", rankIndex = rankIndex } end
  end
  return list
end

local function askForRoster()
  if C_GuildInfo and C_GuildInfo.GuildRoster then C_GuildInfo.GuildRoster() elseif GuildRoster then GuildRoster() end
end

local pending, rosterChanged = {}, nil          -- pending: what waits for a fresh roster, in order
local waiter = CreateFrame("Frame")
waiter:SetScript("OnEvent", function()
  if rosterChanged then rosterChanged() end
  local run = pending
  pending = {}
  for _, fn in ipairs(run) do fn() end
end)
waiter:RegisterEvent("GUILD_ROSTER_UPDATE")

-- Runs fn with a fresh roster. The game only refreshes it every few seconds, so after a short wait we use what we have.
-- Several can wait at once (a new event's snapshot while Update notes reads the roster): each runs once.
local function withRoster(fn)
  if not IsInGuild() then say("You're not in a guild.") return end
  showOffline()
  pending[#pending + 1] = fn
  askForRoster()
  C_Timer.After(2, function()
    for i, f in ipairs(pending) do if f == fn then table.remove(pending, i); fn() return end end
  end)
end

local function canEditNotes()
  if C_GuildInfo and C_GuildInfo.CanEditPublicNote then return C_GuildInfo.CanEditPublicNote() end
  if CanEditPublicNote then return CanEditPublicNote() end
  return true
end

-- Finds a roster entry from a name as the site writes it: "Name", "Name Surname" or "Name-Realm".
local function rosterIndex(entries)
  local full, short, first = {}, {}, {}
  local function put(map, key, e) if map[key] == nil then map[key] = e elseif map[key] ~= e then map[key] = false end end
  for _, e in ipairs(entries) do
    full[lower(e.name)] = e
    put(short, lower(shortName(e.name)), e)
    put(first, lower(firstWord(shortName(e.name))), e)
  end
  return function(wanted)
    local w = lower(trim(wanted))
    return full[w] or short[lower(shortName(w))] or first[lower(firstWord(shortName(w)))] or nil
  end
end

---------------------------------------------------------------------------------------------------------------------
-- The window: the event you're on in the title bar (click it for the Events tab), and four tabs: Raid (building
-- raids), Events, Ticks (notes, in four steps) and Recruits. Built from plain frames and textures plus three of
-- the game's oldest templates, so a patch is unlikely to break it.

local frame = CreateFrame("Frame", "HAMRFrame", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
frame:SetSize(600, 530)
frame:SetPoint("CENTER")
frame:SetFrameStrata("DIALOG")
frame:SetMovable(true)
frame:SetClampedToScreen(true)
frame:EnableMouse(true)
frame:RegisterForDrag("LeftButton")
frame:SetScript("OnDragStart", function(self) if not ns.locked then self:StartMoving() end end)      -- unless locked in the options
frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
frame:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
                    tile = true, tileSize = 32, edgeSize = 32, insets = { left = 11, right = 12, top = 12, bottom = 11 } })
-- The dialog background texture is see-through even at full strength, so a solid layer sits under it: at 100% in the
-- options the window is fully opaque.
local solid = frame:CreateTexture(nil, "BACKGROUND", nil, -8)
solid:SetPoint("TOPLEFT", 11, -12)
solid:SetPoint("BOTTOMRIGHT", -12, 11)
solid:SetColorTexture(0.05, 0.05, 0.05, 1)
frame:SetScript("OnHide", restoreOffline)
frame:Hide()
tinsert(UISpecialFrames, "HAMRFrame")       -- Escape closes it

local crest = frame:CreateTexture(nil, "ARTWORK")
crest:SetSize(30, 30)
crest:SetPoint("TOPLEFT", 20, -16)
crest:SetTexture(ICON)
local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
title:SetPoint("LEFT", crest, "RIGHT", 8, 0)
title:SetText("HAMR")
-- The event you're on, beside the name: Events.lua writes it in and opens the Events tab from it.
local pill = CreateFrame("Button", nil, frame)
pill:SetSize(310, 28)
pill:SetPoint("LEFT", title, "RIGHT", 14, 0)
pill.edge = pill:CreateTexture(nil, "BACKGROUND", nil, -8)
pill.edge:SetPoint("TOPLEFT", -1, 1)
pill.edge:SetPoint("BOTTOMRIGHT", 1, -1)
pill.edge:SetColorTexture(1, 0.82, 0, 0.35)
pill.back = pill:CreateTexture(nil, "BACKGROUND")
pill.back:SetAllPoints()
pill.back:SetColorTexture(0.12, 0.1, 0.08, 1)
local pillGlow = pill:CreateTexture(nil, "HIGHLIGHT")
pillGlow:SetAllPoints()
pillGlow:SetColorTexture(1, 0.82, 0, 0.12)
pill.text = pill:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
pill.text:SetPoint("LEFT", 8, 0)
pill.text:SetPoint("RIGHT", -24, 0)
pill.text:SetJustifyH("LEFT")
if pill.text.SetWordWrap then pill.text:SetWordWrap(false) end
pill.text:SetText("Events")
pill.arrow = pill:CreateTexture(nil, "ARTWORK")
pill.arrow:SetSize(16, 16)
pill.arrow:SetPoint("RIGHT", -5, 0)
pill.arrow:SetTexture("Interface\\Buttons\\Arrow-Down-Up")
local gameTag = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
gameTag:SetPoint("TOPRIGHT", -42, -20)
gameTag:SetJustifyH("RIGHT")
gameTag:SetText(GAME_LABEL .. "  v" .. VERSION)
-- "Who has HAMR?", under the version: everyone online with the addon, and which version.
local whoLink = CreateFrame("Button", nil, frame)
whoLink:SetPoint("TOPRIGHT", -42, -34)
whoLink:SetSize(110, 16)
local whoLinkText = whoLink:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
whoLinkText:SetPoint("RIGHT")
whoLinkText:SetText("Who has HAMR?")
whoLink:SetScript("OnEnter", function() whoLinkText:SetTextColor(1, 1, 1) end)
whoLink:SetScript("OnLeave", function() whoLinkText:SetTextColor(1, 0.82, 0) end)
local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
close:SetPoint("TOPRIGHT", -6, -6)

local divider = frame:CreateTexture(nil, "ARTWORK")
divider:SetPoint("TOPLEFT", 20, -82)
divider:SetPoint("TOPRIGHT", -20, -82)
divider:SetHeight(1)
divider:SetColorTexture(1, 0.82, 0, 0.25)

local hint = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
hint:SetPoint("TOPLEFT", 24, -94)
hint:SetPoint("RIGHT", -24, 0)
hint:SetJustifyH("LEFT")
local action = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
action:SetSize(130, 24)
action:SetPoint("BOTTOMRIGHT", -24, 18)
local second = CreateFrame("Button", nil, frame, "UIPanelButtonTemplate")
second:SetSize(110, 24)
second:SetPoint("RIGHT", action, "LEFT", -8, 0)
local status = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
status:SetPoint("BOTTOMLEFT", 24, 24)
status:SetPoint("RIGHT", second, "LEFT", -10, 0)
status:SetJustifyH("LEFT")

-- Reading the roster can take a couple of seconds (the game sends it when it's ready), so say so while it happens,
-- and turn the crest like a spinner.
local busyText, busyDots, busySince, spin = nil, 0, 0, 0
local ticker = CreateFrame("Frame", nil, frame)
ticker:Hide()
ticker:SetScript("OnUpdate", function(_, elapsed)
  busySince, spin = busySince + elapsed, spin - elapsed * 4
  if crest.SetRotation then crest:SetRotation(spin) end
  if busySince > 0.3 then
    busySince, busyDots = 0, (busyDots % 3) + 1
    status:SetText(busyText .. string.rep(".", busyDots))
  end
end)

local function setBusy(text)
  if text then
    busyText, busyDots, busySince = text, 0, 0
    status:SetText(text .. "...")
    action:Disable()
    second:Disable()
    ticker:Show()
  else
    ticker:Hide()
    spin = 0
    if crest.SetRotation then crest:SetRotation(0) end
    action:Enable()
    second:Enable()
    status:SetText("")
  end
end

local textScroll = CreateFrame("ScrollFrame", "HAMRTextScroll", frame, "UIPanelScrollFrameTemplate")
textScroll:SetPoint("TOPLEFT", 24, -146)
textScroll:SetPoint("BOTTOMRIGHT", -44, 54)
local function well(scroll)        -- a darker well behind a scrolling area, so it reads as a box; hides with it
  local back = scroll:CreateTexture(nil, "BACKGROUND")
  back:SetPoint("TOPLEFT", scroll, "TOPLEFT", -6, 6)
  back:SetPoint("BOTTOMRIGHT", scroll, "BOTTOMRIGHT", 26, -6)
  back:SetColorTexture(0, 0, 0, 0.35)
end
well(textScroll)
local edit = CreateFrame("EditBox", nil, textScroll)
edit:SetMultiLine(true)
edit:SetAutoFocus(false)
edit:SetMaxLetters(0)
edit:SetFontObject(ChatFontNormal)
edit:SetWidth(510)
edit:SetScript("OnEscapePressed", function() frame:Hide() end)
textScroll:SetScrollChild(edit)
textScroll:EnableMouse(true)
textScroll:SetScript("OnMouseDown", function() edit:SetFocus() end)

local listScroll = CreateFrame("ScrollFrame", "HAMRListScroll", frame, "UIPanelScrollFrameTemplate")
listScroll:SetPoint("TOPLEFT", 24, -220)         -- under the note being copied (cur, below)
listScroll:SetPoint("BOTTOMRIGHT", -44, 54)
well(listScroll)
local list = CreateFrame("Frame", nil, listScroll)
list:SetSize(510, 10)
listScroll:SetScrollChild(list)
local rows = {}

-- Tabs: plain buttons with a gold line under the open one, always Raid, Events, Ticks, Recruits whichever file adds
-- them first (ns.addTab). Other screens are pages without a tab of their own (ns.addPage): Who has HAMR, and the
-- copies for the site. A page lights up the tab it belongs to; Ticks' pages also light up their step.
local tabButtons, currentTab, view = {}, nil, 0
local tabOrder = {}
local TAB_RANK = { rfd = 1, events = 2, notes = 3, welcome = 4 }
local PAGE_OF = { ticks = { "notes", 1 }, notes = { "notes", 2 }, promos = { "notes", 3 }, send = { "notes", 4 },
                  roster = { "notes", 4 }, raid = { "notes", 4 } }
ns.panels, ns.tabs = {}, {}         -- frames hidden whenever a tab opens; {key = function that opens it}

local function layoutTabs()
  table.sort(tabOrder, function(a, b) return (TAB_RANK[a] or 9) < (TAB_RANK[b] or 9) end)
  for i, key in ipairs(tabOrder) do
    local b = tabButtons[key]
    b:ClearAllPoints()
    b:SetPoint("BOTTOMLEFT", divider, "TOPLEFT", (i - 1) * 124, 0)
  end
end
ns.layoutTabs = layoutTabs

local function tabLook(b, selected)
  b.label:SetFontObject(selected and GameFontHighlight or GameFontNormal)
  b.back:SetColorTexture(1, 1, 1, selected and 0.08 or 0.03)
  if selected then b.line:Show() else b.line:Hide() end
end

function ns.addPage(key, run) ns.tabs[key] = run end

function ns.addTab(key, label, run)
  local b = CreateFrame("Button", nil, frame)
  b:SetSize(120, 26)
  b.back = b:CreateTexture(nil, "BACKGROUND")
  b.back:SetAllPoints()
  local glow = b:CreateTexture(nil, "HIGHLIGHT")
  glow:SetAllPoints()
  glow:SetColorTexture(1, 0.82, 0, 0.1)
  b.line = b:CreateTexture(nil, "ARTWORK")
  b.line:SetPoint("BOTTOMLEFT")
  b.line:SetPoint("BOTTOMRIGHT")
  b.line:SetHeight(2)
  b.line:SetColorTexture(1, 0.82, 0, 1)
  b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  b.label:SetPoint("CENTER", 0, 1)
  b.label:SetText(label)
  b.key = key
  b:SetScript("OnClick", function() ns.showTab(key) end)
  tabButtons[key] = b
  tabOrder[#tabOrder + 1] = key
  ns.tabs[key] = run
  tabLook(b, false)
  layoutTabs()
  return b
end

-- Ticks, in four steps: a row of buttons under the tabs. The rest of the Ticks pages sit lower to make room.
local STEPS = { "Get ticks", "Paste notes", "Promotions", "Send to the site" }
local stepBar = CreateFrame("Frame", nil, frame)
stepBar:SetPoint("TOPLEFT", 24, -90)
stepBar:SetSize(552, 24)
stepBar:Hide()
ns.steps = {}
for i, name in ipairs(STEPS) do
  local b = CreateFrame("Button", nil, stepBar)
  b:SetSize(135, 24)
  b:SetPoint("TOPLEFT", (i - 1) * 139, 0)
  b.back = b:CreateTexture(nil, "BACKGROUND")
  b.back:SetAllPoints()
  local glow = b:CreateTexture(nil, "HIGHLIGHT")
  glow:SetAllPoints()
  glow:SetColorTexture(1, 0.82, 0, 0.1)
  b.label = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  b.label:SetPoint("CENTER")
  b.name = i .. "   " .. name
  b.label:SetText(b.name)
  ns.steps[i] = b
end
local function stepLook(current)
  for i, b in ipairs(ns.steps) do
    b.back:SetColorTexture(1, 0.82, 0, i == current and 0.22 or 0.05)
    b.label:SetFontObject(i == current and GameFontHighlightSmall or GameFontNormalSmall)
  end
end
local cur          -- the note being copied (below): it moves with the steps

-- Opens a tab with a fresh screen. Returns a number that changes with every screen, so a roster that arrives after
-- someone has moved on to another tab is dropped instead of drawn over it.
local function open(key, hintText)
  view = view + 1
  setBusy(nil)
  currentTab = key
  local page = PAGE_OF[key]
  local tab = page and page[1] or key
  for k, b in pairs(tabButtons) do tabLook(b, k == tab) end
  local down = page and 30 or 0
  if page then stepLook(page[2]); stepBar:Show() else stepBar:Hide() end
  hint:SetPoint("TOPLEFT", 24, -94 - down)
  textScroll:SetPoint("TOPLEFT", 24, -146 - down)
  cur:SetPoint("TOPLEFT", 24, -150 - down)
  listScroll:SetPoint("TOPLEFT", 24, -220 - down)
  second:SetWidth(110)
  hint:SetText(hintText)
  textScroll:Hide()
  listScroll:Hide()
  for _, p in ipairs(ns.panels) do p:Hide() end
  action:Hide()
  action:SetScript("OnClick", nil)
  second:Hide()
  second:SetScript("OnClick", nil)
  frame:Show()
  if ns.onOpen then ns.onOpen(key) end
  return view
end

local function showText(key, hintText, text, againText, again)
  open(key, hintText)
  listScroll:Hide()
  textScroll:Show()
  edit:SetText(text)
  edit:SetFocus()
  edit:HighlightText()
  action:SetText("Select all")
  action:SetScript("OnClick", function() edit:SetFocus(); edit:HighlightText() end)
  action:Show()
  if again then
    second:SetText(againText)
    second:SetScript("OnClick", again)
    second:Show()
  end
end

local function showPaste(key, hintText, buttonText, onRead)
  open(key, hintText)
  listScroll:Hide()
  textScroll:Show()
  edit:SetText("")
  edit:SetFocus()
  action:SetText(buttonText)
  action:SetScript("OnClick", function() onRead(edit:GetText()) end)
  action:Show()
end

local ROW_H = 42
local function row(i)
  local r = rows[i]
  if not r then
    r = CreateFrame("Frame", nil, list)
    r:SetSize(510, ROW_H - 2)
    r:SetPoint("TOPLEFT", 0, -(i - 1) * ROW_H)
    if i % 2 == 0 then
      local stripe = r:CreateTexture(nil, "BACKGROUND")
      stripe:SetAllPoints()
      stripe:SetColorTexture(1, 1, 1, 0.04)
    end
    r.mark = r:CreateTexture(nil, "BACKGROUND", nil, 1)      -- the row being copied now
    r.mark:SetAllPoints()
    r.mark:SetColorTexture(1, 0.82, 0, 0.14)
    r.mark:Hide()
    r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.text:SetPoint("LEFT", 6, 0)
    r.text:SetPoint("RIGHT", -90, 0)
    r.text:SetJustifyH("LEFT")
    r.button = CreateFrame("Button", nil, r, "UIPanelButtonTemplate")
    r.button:SetSize(80, 22)
    r.button:SetPoint("RIGHT", -4, 0)
    rows[i] = r
  end
  r:Show()
  return r
end

---------------------------------------------------------------------------------------------------------------------
-- /hamr notes: the site's totals, checked against each note before anything is written.

local ORANGE, GREY, GOLD, GREEN = "|cffff9a2e", "|cff9d9d9d", "|cffffd100", "|cff4fd86a"

local function judge(item)
  if item.info then item.state = "info" return end       -- something to look at, nothing to change
  local have = noteCounts(item.entry.note)
  item.after = withCounts(item.entry.note, item.want)
  item.problem = nil
  if have and have.cta == item.want.cta and have.hw == item.want.hw then
    item.state = item.rankNote and "info" or "same"
  elseif #item.after > MAX_NOTE then
    item.state, item.problem = "long", "The new note is longer than the game's " .. MAX_NOTE .. " letters: shorten it as you paste."
  elseif not have and trim(item.entry.note) ~= "" then       -- an empty note is just someone new
    item.state, item.problem = "warn", "This note has no ticks yet. Is it an alt? Then skip it, and pair it with its main on the site."
  elseif have and (have.cta > item.want.cta or have.hw > item.want.hw) then
    item.state, item.problem = "warn", "The note is higher than the site. Someone may have changed it by hand: check before lowering it."
  else
    item.state = "change"
  end
end

local function drawItem(r, item, current)
  local note = item.entry.note ~= "" and item.entry.note or ((item.info or item.promo) and "" or (GREY .. "(empty)|r"))
  local line = GOLD .. item.entry.name .. "|r   " .. note .. (item.state == "info" and "" or ("   ->   " .. item.after))
  local extra = ""
  if item.saved then
    extra = "\n" .. GREEN .. "Done: the guild roster shows it.|r"
  else
    if item.mismatch then
      extra = extra .. "\n" .. ORANGE .. "The note now reads \"" .. item.mismatch .. "\": the numbers don't match. Fix it in the guild window.|r"
    elseif item.passed then
      extra = extra .. "\n" .. GREY .. "Waiting for the guild roster to show it (a few seconds). Skipped it? Press Go to.|r"
    end
    if item.problem then extra = extra .. "\n" .. ORANGE .. item.problem .. "|r" end
    if item.info then extra = extra .. "\n" .. ORANGE .. item.info .. "|r" end
    if item.promo then extra = extra .. "\n" .. GREEN .. item.promo .. "|r" end
    if item.rankNote then extra = extra .. "\n" .. GREY .. item.rankNote .. "|r" end
  end
  r.text:SetText(line .. extra)
  if current then r.mark:Show() else r.mark:Hide() end
  if item.all then r.button:SetText("Show all"); r.button:Show()
  elseif item.state == "info" or item.saved or current then r.button:Hide() else r.button:SetText("Go to"); r.button:Show() end
end

---------------------------------------------------------------------------------------------------------------------
-- Which events' notes are done. An event's export from the site says which event it is; the first officer to save a
-- note from it records that, and tells every other officer's addon in the guild. An addon that logs in later asks
-- the others for what it missed. Running an event again is always safe; this only says it's been done.

local PREFIX = "HAMR"

local function db()
  HAMRDB = type(HAMRDB) == "table" and HAMRDB or {}
  return HAMRDB
end

local function applied()
  local d = db()
  d.applied = type(d.applied) == "table" and d.applied or {}
  return d.applied
end

local function ago(at)
  local s = math.max(0, now() - (at or 0))
  if s < 90 then return "just now" end
  if s < 5400 then return math.floor(s / 60 + 0.5) .. " min ago" end
  if s < 129600 then return math.floor(s / 3600 + 0.5) .. " h ago" end
  return math.floor(s / 86400 + 0.5) .. " days ago"
end

local function split(text)
  local parts = {}
  for part in (text .. "\t"):gmatch("(.-)\t") do parts[#parts + 1] = part end
  return parts
end

-- Returns what the game said, so Events.lua's queue can tell a throttled message (retail returns a result code) and
-- send it again later. Never worth an error.
local function sendAddon(message, channel, target)
  local send = (C_ChatInfo and C_ChatInfo.SendAddonMessage) or SendAddonMessage
  if not (send and IsInGuild()) then return true end
  local ok, result = pcall(send, PREFIX, message, channel, target)
  return ok, result
end

local function remember(game, id, at, by, title)
  id, at = tonumber(id), tonumber(at) or 0
  if not (game and id and by) then return end
  local key = game .. ":" .. id
  local old = applied()[key]
  if old and old.at <= at then return end           -- keep the first officer who did it
  applied()[key] = { game = game, id = id, at = at, by = by, title = title or "" }
end

local function wireRecord(r)
  return table.concat({ "A", r.game, r.id, r.at, r.by, (r.title or ""):sub(1, 60) }, "\t")
end

local function markApplied(ev)
  if not ev or ev.marked then return end
  ev.marked = true
  remember(GAME, ev.id, now(), UnitName("player") or "?", ev.title)
  sendAddon(wireRecord(applied()[GAME .. ":" .. ev.id]), "GUILD")
end

local function recentApplied(limit)
  local list = {}
  for _, r in pairs(applied()) do if r.game == GAME then list[#list + 1] = r end end
  table.sort(list, function(a, b) return a.at > b.at end)
  while #list > limit do table.remove(list) end
  return list
end

---------------------------------------------------------------------------------------------------------------------
-- Who has HAMR, and which version. A copy logging in sends its version with Q; the others answer with theirs (V), all
-- in guild, so everyone's list fills in. "Who has HAMR?" asks again (WHO). Versions before 0.8.0 don't say theirs:
-- anyone heard from without a version is one of those. A newer version than ours is said once in chat.

local function versionParts(v) local t = {} for n in tostring(v or ""):gmatch("%d+") do t[#t + 1] = tonumber(n) end return t end
local function newer(a, b)              -- is version a newer than b?
  local x, y = versionParts(a), versionParts(b)
  for i = 1, math.max(#x, #y) do
    local p, q = x[i] or 0, y[i] or 0
    if p ~= q then return p > q end
  end
  return false
end
local peers = {}                 -- first name, lowercased -> { name, version (nil: before 0.8.0), at }
-- Forever gives an addon message's sender as "First Surname" and retail as "Name-Realm", while UnitName gives just the
-- first name: compare first names, or our own messages look like someone else's.
local function senderKey(sender) return lower(firstWord(shortName(sender or ""))) end
local function isMyName(sender) return senderKey(sender) == lower(UnitName("player") or "") end
local toldNewer, lastV = nil, -100
local drawWho
-- Overlord (a world PvP addon) talks to the guild under its own prefixes: whoever is heard on them has it. Its
-- messages aren't read, only who sent them.
local OVERLORD = { OverlordF = true, OverlordGF = true }
local overlord = {}          -- first name key -> { name, at }
ns.overlordSeen = overlord
local function answerVersion()           -- one answer covers several asks close together
  if GetTime() - lastV < 10 then return end
  lastV = GetTime()
  C_Timer.After(math.random() * 4, function() sendAddon("V\t" .. VERSION, "GUILD") end)
end
local function seePeer(sender, version)
  local name, key = shortName(sender or ""), senderKey(sender)
  if key == "" or isMyName(sender) then return end
  local p = peers[key] or {}
  p.name = name
  if version and version ~= "" then p.version = version:sub(1, 12) end
  p.at = GetTime()
  peers[key] = p
  if p.version and newer(p.version, VERSION) and not (toldNewer and not newer(p.version, toldNewer)) then
    toldNewer = p.version
    say(ORANGE .. "A newer HAMR is out: " .. p.version .. " (" .. name .. " has it). Yours is " .. VERSION
        .. ". Update it the way you installed it, then type /reload.|r")
    gameTag:SetText(ORANGE .. p.version .. " is out|r")          -- short: the event button is beside it
  end
  if drawWho then drawWho() end
end
function ns.peerVersion(name)          -- our version for ourselves; nil when they have one from before 0.8.0
  if isMyName(name) then return VERSION end
  return peers[senderKey(name)] and peers[senderKey(name)].version
end
function ns.isOld(name)                 -- heard from, and older than ours
  if isMyName(name) then return false end
  local p = peers[senderKey(name)]
  return p ~= nil and (not p.version or newer(VERSION, p.version))
end

local who = CreateFrame("Frame", nil, frame)
who:SetPoint("TOPLEFT", 24, -146)
who:SetPoint("BOTTOMRIGHT", -24, 54)
who:Hide()
table.insert(ns.panels, who)
local whoText = who:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
whoText:SetPoint("TOPLEFT")
whoText:SetWidth(552)
whoText:SetJustifyH("LEFT")
whoText:SetJustifyV("TOP")
local lastWho = -100
local function askWho()
  if GetTime() - lastWho < 15 then return end
  lastWho = GetTime()
  sendAddon("WHO\t" .. VERSION, "GUILD")
end
drawWho = function()
  if not who:IsVisible() then return end
  local list = {}
  for _, p in pairs(peers) do list[#list + 1] = p end
  table.sort(list, function(a, b) return lower(a.name) < lower(b.name) end)
  local lines = { GOLD .. UnitName("player") .. "|r   " .. VERSION .. GREY .. "   (you)|r" }
  local old = 0
  for _, p in ipairs(list) do
    local mins = math.floor((GetTime() - p.at) / 60)
    local seen = GREY .. "   " .. (mins < 1 and "just now" or (mins .. " min ago")) .. "|r"
    if not p.version then
      old = old + 1
      lines[#lines + 1] = "|cffffffff" .. p.name .. "|r   " .. ORANGE .. "an older version: needs the update|r" .. seen
    elseif newer(VERSION, p.version) then
      old = old + 1
      lines[#lines + 1] = "|cffffffff" .. p.name .. "|r   " .. ORANGE .. p.version .. ": needs the update|r" .. seen
    else
      lines[#lines + 1] = "|cffffffff" .. p.name .. "|r   " .. GREEN .. p.version .. "|r" .. seen
    end
  end
  if #list == 0 then lines[#lines + 1] = GREY .. "Nobody else yet. Answers take a few seconds.|r" end
  local ol = {}
  for _, o in pairs(overlord) do ol[#ol + 1] = o.name end
  table.sort(ol, function(a, b) return lower(a) < lower(b) end)
  lines[#lines + 1] = ""
  lines[#lines + 1] = GOLD .. "Overlord|r" .. GREY .. " (heard in guild since you logged in; it has no way to ask, so someone quiet isn't listed): |r"
                      .. (#ol > 0 and table.concat(ol, ", ") or (GREY .. "nobody yet|r"))
  lines[#lines + 1] = ""
  lines[#lines + 1] = (old > 0 and (ORANGE .. old .. " need the update.|r ") or "")
                      .. GREY .. (1 + #list) .. " with HAMR. Copies older than 0.8.0 can't answer: they show up here once their addon sends"
                      .. " anything (logging in, tracking a raid, filling).|r"
  whoText:SetText(table.concat(lines, "\n"))
end
local function showWho()
  open("who", "Everyone online with HAMR, and their version. Everyone filling raids together should have the same one.")
  who:Show()
  askWho()
  drawWho()
  action:SetText("Ask again")
  action:SetScript("OnClick", function() lastWho = -100; askWho(); drawWho() end)
  action:Show()
end
whoLink:SetScript("OnClick", showWho)

local comms = CreateFrame("Frame")
comms:RegisterEvent("CHAT_MSG_ADDON")
comms:SetScript("OnEvent", function(_, event, prefix, message, channel, sender)
  if event == "CHAT_MSG_ADDON" and OVERLORD[prefix] and channel == "GUILD" and type(sender) == "string" then
    overlord[senderKey(sender)] = { name = shortName(sender), at = GetTime() }        -- only who sent: never read
    if drawWho then drawWho() end
    return
  end
  if event ~= "CHAT_MSG_ADDON" or prefix ~= PREFIX or type(message) ~= "string" then return end
  local p = split(message)
  local fromMe = isMyName(sender)
  if not fromMe then seePeer(sender, (p[1] == "Q" or p[1] == "V" or p[1] == "WHO") and p[2] or nil) end
  if p[1] == "V" then return
  elseif p[1] == "WHO" then
    if not fromMe then answerVersion() end
    return
  elseif p[1] == "A" then
    remember(p[2], p[3], p[4], p[5], p[6])
  elseif p[1] == "Q" then      -- someone just logged in
    if fromMe then return end
    answerVersion()
    for _, r in ipairs(recentApplied(5)) do sendAddon(wireRecord(r), "WHISPER", sender) end
    if ns.onQuery then ns.onQuery(sender) end
  elseif ns.onEventMessage and not fromMe then       -- Events.lua's: events, who's on them, raid sizes
    ns.onEventMessage(p, channel, sender)
  end
end)

function ns.startComms()
  local register = (C_ChatInfo and C_ChatInfo.RegisterAddonMessagePrefix) or RegisterAddonMessagePrefix
  if register then
    register(PREFIX)
    for p in pairs(OVERLORD) do pcall(register, p) end        -- to hear who has Overlord, even without it here
  end
  for key, r in pairs(applied()) do         -- forget events done more than 60 days ago
    if type(r) ~= "table" or (now() - (r.at or 0)) > 60 * 86400 then applied()[key] = nil end
  end
  C_Timer.After(15, function() sendAddon("Q\t" .. VERSION, "GUILD") end)
end

---------------------------------------------------------------------------------------------------------------------
-- Updating notes by hand, down the list. The note being copied sits in a box, already selected: Ctrl+C, then in the
-- game's guild window click the member, their note, Ctrl+V, Enter. HAMR sees the roster change, ticks the row off and
-- selects the next. The list is in name order, like the guild window sorted by Name, so both go down together.
-- HAMR never touches the guild window itself: an addon reaching into it could stop the game's own note saving too.

cur = CreateFrame("Frame", nil, frame)
cur:SetPoint("TOPLEFT", 24, -150)
cur:SetPoint("RIGHT", -24, 0)
cur:SetHeight(62)
cur:Hide()
table.insert(ns.panels, cur)
local curBack = cur:CreateTexture(nil, "BACKGROUND")
curBack:SetAllPoints()
curBack:SetColorTexture(1, 0.82, 0, 0.1)
cur.name = cur:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
cur.name:SetPoint("TOPLEFT", 10, -8)
cur.was = cur:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
cur.was:SetPoint("LEFT", cur.name, "RIGHT", 12, 0)
cur.was:SetPoint("RIGHT", cur, "RIGHT", -110, 0)
cur.was:SetJustifyH("LEFT")
cur.box = CreateFrame("EditBox", nil, cur)
cur.box:SetSize(250, 22)
cur.box:SetPoint("BOTTOMLEFT", 12, 8)
cur.box:SetFontObject(ChatFontNormal)
cur.box:SetAutoFocus(false)
cur.box:SetMaxLetters(100)
if cur.box.SetTextInsets then cur.box:SetTextInsets(4, 4, 0, 0) end
local boxBack = cur.box:CreateTexture(nil, "BACKGROUND")
boxBack:SetPoint("TOPLEFT", -2, 2)
boxBack:SetPoint("BOTTOMRIGHT", 2, -2)
boxBack:SetColorTexture(0, 0, 0, 0.6)
cur.tip = cur:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
cur.tip:SetPoint("LEFT", cur.box, "RIGHT", 12, 0)
cur.tip:SetPoint("RIGHT", cur, "RIGHT", -110, 0)
cur.tip:SetJustifyH("LEFT")
cur.next = CreateFrame("Button", nil, cur, "UIPanelButtonTemplate")
cur.next:SetSize(96, 24)
cur.next:SetPoint("BOTTOMRIGHT", -8, 6)
cur.next:SetText("Next")

-- With Guildy: Find puts the member's name in Guildy's member search, so the officer clicks them there and edits the
-- note in Blizzard's panel. An experiment (2026-12-01): HAMR only types into Guildy's own box, never into anything of
-- Blizzard's. If the game then refuses to save a note, /reload and don't use it.
local function guildyFind(match)          -- the first of Guildy's frames that match says yes to
  local g = rawget(_G, "GuildyFrame")
  if type(g) ~= "table" or not g.GetChildren then return nil end
  local found
  local function walk(f, depth)
    if found or depth > 8 then return end
    for _, c in ipairs({ f:GetChildren() }) do
      if match(c) then found = c return end
      walk(c, depth + 1)
    end
  end
  walk(g, 0)
  return found
end
local function guildySearch()          -- its member search: "Search name, zone, note ..."
  return guildyFind(function(c)
    if not (c.GetObjectType and c:GetObjectType() == "EditBox") then return false end
    local hint = rawget(c, "Hint")
    local text = type(hint) == "table" and hint.GetText and hint:GetText() or ""
    return text:lower():find("note", 1, true) ~= nil
  end)
end
local function guildyBack()          -- the Back button of a member's page, when one is open
  return guildyFind(function(c)
    return c.GetObjectType and c:GetObjectType() == "Button" and c.IsVisible and c:IsVisible()
           and c.GetText and c:GetText() == "Back"
  end)
end
cur.find = CreateFrame("Button", nil, cur, "UIPanelButtonTemplate")
cur.find:SetSize(96, 20)
cur.find:SetPoint("TOPRIGHT", -8, -6)
cur.find:SetText("Find in Guildy")
cur.find:SetMotionScriptsWhileDisabled(true)
cur.find:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_TOP")
  GameTooltip:AddLine("Find in Guildy")
  GameTooltip:AddLine(self:IsEnabled() and "Shows this member in Guildy's Members tab (open the guild window first): click them there, then their note."
                      or "Needs the Guildy addon.", 1, 1, 1, true)
  GameTooltip:Show()
end)
cur.find:SetScript("OnLeave", function() GameTooltip:Hide() end)
local function guildyLoaded()
  local loaded = (C_AddOns and C_AddOns.IsAddOnLoaded) or IsAddOnLoaded
  return rawget(_G, "GuildyFrame") ~= nil or rawget(_G, "GuildyAPI") ~= nil or (loaded and loaded("Guildy")) and true or false
end
-- Guildy's Members tab: its bottom tabs are GuildyFrameTab1, 2... (Members by its label, else the second).
local function guildyMembersTab()
  for i = 1, 12 do
    local tab = rawget(_G, "GuildyFrameTab" .. i)
    if type(tab) == "table" and tab.GetText and tostring(tab:GetText() or ""):find("Members", 1, true) then return tab end
  end
  return rawget(_G, "GuildyFrameTab2")
end
local function findInGuildy(name)
  local g = rawget(_G, "GuildyFrame")
  if not (g and g.IsShown and g:IsShown()) then
    status:SetText(ORANGE .. "Open the guild window first (J), in Guildy, then press Find again.|r")
    return
  end
  local back = guildyBack()
  if back then back:Click() end                  -- a member's page is open: back to the list first
  local box = guildySearch()
  if not (box and box:IsVisible()) then          -- another of Guildy's tabs is showing: its Members tab first
    local tab = guildyMembersTab()
    if tab and tab.Click then tab:Click() end
  end
  C_Timer.After(0, function()
    local b = guildySearch()
    if not b then status:SetText(ORANGE .. "Couldn't find Guildy's member search: open its Members tab, then press Find again.|r") return end
    b:SetText(shortName(name))
    status:SetText("In Guildy: click " .. name .. ", then their note, Ctrl+V, Enter.")
  end)
end

local lastNotes, lastSummary, curIndex        -- the checked list stays while you look at another tab

local function actionable(item) return item.state ~= "info" and item.state ~= "same" end
local function todo(item) return actionable(item) and not item.saved and not item.passed end

-- Step 2 says how many are left on its button.
local function stepCount()
  local left = 0
  for _, item in ipairs(lastNotes or {}) do if actionable(item) and not item.saved then left = left + 1 end end
  ns.steps[2].label:SetText(ns.steps[2].name .. (left > 0 and ("  (" .. left .. ")") or ""))
end

-- Puts the keyboard in the box with the note selected, unless the officer is typing somewhere else (the guild
-- window's note): then it waits for them.
local function focusBox()
  if not cur:IsShown() or not cur.item then return end
  local f = GetCurrentKeyBoardFocus and GetCurrentKeyBoardFocus()
  if f and f ~= cur.box then return end
  cur.box:SetFocus()
  cur.box:HighlightText()
end

-- The first row still to do after `from`, round to the top again.
local function nextTodo(from)
  local items = lastNotes or {}
  for k = 0, #items - 1 do
    local j = ((from or 0) + k) % #items + 1
    if todo(items[j]) then return j end
  end
end

local function drawNotes()
  local items = lastNotes or {}
  local total, done = 0, 0
  for i, item in ipairs(items) do
    drawItem(row(i), item, i == curIndex)
    if actionable(item) then
      total = total + 1
      if item.saved then done = done + 1 end
    end
  end
  local item = curIndex and items[curIndex]
  cur.item = item
  if item then
    cur.name:SetText(item.entry.name)
    cur.was:SetText(GREY .. "Now:|r " .. (item.entry.note ~= "" and item.entry.note or (GREY .. "(empty)|r")))
    cur.box:SetText(item.after)
    if cur.box:HasFocus() then cur.box:HighlightText() end
    cur.box:Show()
    cur.next:Show()
    cur.find:SetScript("OnClick", function() findInGuildy(item.entry.name); focusBox() end)
    if guildyLoaded() then cur.find:Enable() else cur.find:Disable() end
    cur.find:Show()
    cur.tip:SetText("Ctrl+C, then in the guild window: their note, Ctrl+V, Enter. Next comes up by itself.")
  else
    cur.name:SetText((done == total) and (total == 0 and "Nothing to change" or "All done") or "Waiting for the roster")
    cur.was:SetText("")
    cur.box:SetText("")
    cur.box:Hide()
    cur.next:Hide()
    cur.find:Hide()
    cur.tip:SetText(done == total and "" or "The rest turn green once the game's roster shows them. Go to any row to do it again.")
  end
  if total > 0 then status:SetText(done .. " of " .. total .. " done" .. (done == total and ": every note matches the site." or ".")) end
  stepCount()
end

-- Makes row i the one being copied, scrolled into view.
local function pick(i, focus)
  curIndex = i
  if not cur:IsShown() then return end
  drawNotes()
  if i then
    local top, height, at = (i - 1) * ROW_H, listScroll:GetHeight() or 200, listScroll:GetVerticalScroll()
    if top < at or top + ROW_H > at + height then
      listScroll:SetVerticalScroll(math.max(0, math.min(top - ROW_H, listScroll:GetVerticalScrollRange() or 0)))
    end
  end
  if focus then focusBox() end
end

-- Next (or Enter in the box): this one's pasted, on to the next. It goes green when the roster shows it.
local function passOn()
  local item = cur.item
  if not item then return end
  item.passed = true
  pick(nextTodo(curIndex), true)
end
cur.next:SetScript("OnClick", passOn)
cur.box:SetScript("OnEnterPressed", passOn)
cur.box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
cur.box:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
cur.box:SetScript("OnTextChanged", function(self, typed)      -- it's for copying: typing puts the note back
  if typed and cur.item then self:SetText(cur.item.after); self:HighlightText() end
end)

-- Every roster update ticks off the notes that now carry the site's numbers, whoever changed them (two officers can
-- split the list). A note that changed to other numbers is flagged: a typo, or someone else got there first.
rosterChanged = function()
  if not lastNotes then return end
  local notes = {}
  for _, e in ipairs(rosterEntries()) do notes[e.name] = e.note end
  local moved = false
  for i, item in ipairs(lastNotes) do
    local note = notes[item.entry.name]
    if actionable(item) and not item.saved and note then
      local has = noteCounts(note)
      if has and has.cta == item.want.cta and has.hw == item.want.hw then
        item.saved, item.mismatch = true, nil
        markApplied(item.event)
        if i == curIndex then moved = true end
      elseif note ~= item.entry.note then
        item.mismatch = note
      else
        item.mismatch = nil
      end
    end
  end
  if moved then pick(nextTodo(curIndex), true) elseif cur:IsShown() then drawNotes() end
end

-- The game only sends the roster when asked (and at most every few seconds), so keep asking while there's work left.
local sinceAsked = 0
cur:SetScript("OnUpdate", function(_, elapsed)
  sinceAsked = sinceAsked + elapsed
  if sinceAsked < 5 then return end
  sinceAsked = 0
  for _, item in ipairs(lastNotes or {}) do
    if actionable(item) and not item.saved then askForRoster() return end
  end
end)

local importNotes

local function showNotes(items, summary)
  if items ~= lastNotes then curIndex = nil end
  lastNotes, lastSummary = items, summary
  open("notes", summary)
  edit:ClearFocus()         -- the paste box had the keyboard; the note to copy gets it now
  textScroll:Hide()
  cur:Show()
  listScroll:Show()
  for _, r in ipairs(rows) do r:Hide() end
  for i, item in ipairs(items) do
    row(i).button:SetScript("OnClick", function()
      if item.all then         -- the names the site has that this guild doesn't: to copy or read
        showText("notes", item.entry.name .. ". Press Back to return to the list.", table.concat(item.all, "\n"), "Back", function() showNotes(lastNotes, lastSummary) end)
        return
      end
      item.passed = nil
      pick(i, true)
    end)
  end
  list:SetHeight(math.max(#items * ROW_H, 10))
  listScroll:SetVerticalScroll(0)
  second:SetText("Paste again")
  second:SetScript("OnClick", function() lastNotes = nil; importNotes() end)
  second:Show()
  pick((curIndex and items[curIndex] and todo(items[curIndex])) and curIndex or nextTodo(0), true)
  if not canEditNotes() then status:SetText(ORANGE .. "Your guild rank can't edit public notes: ask someone whose rank can.|r") end
end

---------------------------------------------------------------------------------------------------------------------
-- Up for promotion: members at a rank whose CTA count reaches the next rank's, by the clan's rules (in the options,
-- "Beardling>Hammer:5, Hammer>Veteran:15" unless changed). Counts come from the tick notes, or from the site's totals
-- just checked, which are newer. Like the site's list: eligible, not promoted. Officers decide, and promote by hand.

local DEFAULT_PROMOS = "Beardling>Hammer:5, Hammer>Veteran:15"
local function promoRules()
  local o = db().options
  local text = (type(o) == "table" and type(o.promos) == "string") and o.promos or DEFAULT_PROMOS
  local rules = {}
  for from, to, need in text:gmatch("([^>,;]+)>([^:,;]+):%s*(%d+)") do
    from, to = trim(from), trim(to)
    if from ~= "" and to ~= "" then rules[#rules + 1] = { from = from, to = to, need = tonumber(need) } end
  end
  return rules
end
ns.promoRules, ns.DEFAULT_PROMOS = promoRules, DEFAULT_PROMOS

local lastWant          -- roster name -> CTA from the site's totals, as of the last Check

local function promotions(entries, want)
  local rules, out = promoRules(), {}
  for _, e in ipairs(entries) do
    local counts = noteCounts(e.note)          -- tick notes only: alts' notes don't count
    if counts and not altOf(e.note) then
      local cta = (want and want[e.name]) or counts.cta
      for _, r in ipairs(rules) do
        if lower(trim(e.rank)) == lower(r.from) and cta >= r.need then
          out[#out + 1] = { name = e.name, from = e.rank, to = r.to, cta = cta, need = r.need }
        end
      end
    end
  end
  table.sort(out, function(a, b) if a.cta ~= b.cta then return a.cta > b.cta end return lower(a.name) < lower(b.name) end)
  return out
end

local function promoLines(list)
  local lines = {}
  for _, p in ipairs(list) do
    lines[#lines + 1] = p.name .. ": " .. p.from .. " to " .. p.to .. ", " .. p.cta .. " CTA (" .. p.need .. " needed)"
  end
  return lines
end

local function rulesText()
  local parts = {}
  for _, r in ipairs(promoRules()) do parts[#parts + 1] = r.to .. " at " .. r.need .. " CTA" end
  return #parts > 0 and table.concat(parts, ", ") or "none set"
end

local function showPromos()
  local asked = open("promos", "Reading the guild roster.")
  setBusy("Reading the guild roster")
  withRoster(function()
    if asked ~= view then return end
    setBusy(nil)
    local list = promotions(rosterEntries(), lastNotes and lastWant or nil)
    local lines = promoLines(list)
    showText("promos", GOLD .. #list .. " up for promotion|r" .. GREY .. " (" .. rulesText() .. "; change the rules in HAMR's options). "
             .. "From the notes" .. (lastNotes and lastWant and " and the site's totals you just checked" or "") .. ". Nobody is promoted for you.|r",
             #lines > 0 and table.concat(lines, "\n") or "Nobody yet.", "Read again", showPromos)
  end)
end

local function readTotals(text)
  local lines = {}
  for line in text:gmatch("[^\r\n]+") do lines[#lines + 1] = trim(line) end
  if not lines[1] or not lines[1]:match("^HAMR%-NOTES") then
    status:SetText(ORANGE .. "That isn't the export from the site. Copy all of it, including the first line.|r")
    return
  end
  local from = lines[1]:match("^HAMR%-NOTES%s+%d+%s+(%a+)")
  if from and from ~= GAME then
    status:SetText(ORANGE .. "Those totals are from the " .. from .. " site. Copy them from this game's site: " .. GAME_LABEL .. ".|r")
    return
  end
  if not IsInGuild() then status:SetText(ORANGE .. "You're not in a guild.|r") return end
  db().lastPaste = { text = text, at = now() }        -- survives a /reload halfway down the list
  local eventId, eventTitle = lines[1]:match("event=(%d+)%s*(.-)$")
  local fromAddon = lines[1]:match("^HAMR%-NOTES%s+%d+%s+%a+%s+addon%s+(.-)$")     -- Add ticks on an addon event
  local ev = eventId and { id = tonumber(eventId), title = (eventTitle ~= "" and eventTitle) or ("event " .. eventId) } or nil
  hint:SetText("Checking each name against the guild roster. Nothing is saved yet.")
  setBusy("Checking against the guild roster")
  local asked = view
  withRoster(function()
    if asked ~= view then return end        -- they went to another tab meanwhile
    setBusy(nil)
    local entries = rosterEntries()
    local find = rosterIndex(entries)
    local items, same, missing = {}, 0, {}
    lastWant = {}
    for i = 2, #lines do
      local alt, main = lines[i]:match("^(.-)=alt,(.+)$")
      local name, cta, hw, rank = lines[i]:match("^(.-)=(%d+),(%d+),?(.*)$")
      local check, why = lines[i]:match("^(.-)=check,(.+)$")
      if check then          -- something for the officer to look into: nothing is changed for them
        items[#items + 1] = { entry = find(check) or { name = check, note = "" }, info = why, state = "info" }
      elseif alt then
        -- The site counts this character as an alt: its ticks belong on its main's note. Only flag a tick note left here.
        local entry = find(alt)
        local counts = entry and noteCounts(entry.note)
        if counts and (counts.cta > 0 or counts.hw > 0) then
          items[#items + 1] = { entry = entry, info = "The site has this as an alt of " .. main .. ", whose note keeps the count. Was the main changed?", state = "info" }
        end
      elseif name then
        local entry = find(name)
        if entry then
          local item = { entry = entry, want = { cta = tonumber(cta), hw = tonumber(hw) }, event = ev }
          lastWant[entry.name] = tonumber(cta)
          rank = trim(rank or "")
          if rank ~= "" and lower(rank) ~= lower(entry.rank) then
            item.rankNote = "Rank: " .. (entry.rank ~= "" and entry.rank or "none") .. " here, " .. rank .. " in the other game. Change it by hand if it should match."
          end
          judge(item)
          if item.state == "same" then same = same + 1 else items[#items + 1] = item end
        else
          missing[#missing + 1] = name
        end
      end
    end
    table.sort(items, function(a, b)          -- name order, like the guild window sorted by Name; nothing-to-do rows last
      local ia, ib = a.state == "info", b.state == "info"
      if ia ~= ib then return ib end
      return lower(a.entry.name) < lower(b.entry.name)
    end)
    if #missing > 0 then
      local shown = table.concat(missing, ", ", 1, math.min(#missing, 4)) .. (#missing > 4 and (" and " .. (#missing - 4) .. " more") or "")
      items[#items + 1] = { entry = { name = #missing .. " not in the guild", note = "" }, state = "info", info = shown, all = missing }
    end
    local promos = promotions(entries, lastWant)
    if #promos > 0 then
      items[#items + 1] = { entry = { name = #promos .. " up for promotion", note = "" }, state = "info", all = promoLines(promos),
                            promo = "With these totals, by the rules in HAMR's options. Promote by hand if you agree." }
    end
    local changes, flags = 0, 0
    for _, item in ipairs(items) do
      if item.promo then elseif item.state == "info" then flags = flags + 1 else changes = changes + 1 end
    end
    local summary = changes .. " to change, " .. same .. " already right" .. (flags > 0 and (", " .. flags .. " to look at at the end.") or ".")
      .. " In name order: sort the guild window by Name."
    if #missing > 0 then summary = summary .. " " .. #missing .. " not in the guild." end
    if changes == 0 and same == 0 and #missing > 0 then
      summary = ORANGE .. "None of these names are in this guild. Is it the export from another guild's site?|r"
    end
    if fromAddon then summary = GOLD .. "Ticks for " .. fromAddon .. "|r: everyone's note +1, worked out from their note now.\n" .. summary end
    local done = ev and applied()[GAME .. ":" .. ev.id]
    if done then
      summary = GOLD .. ev.title .. " was already done by " .. done.by .. ", " .. ago(done.at) .. ". Running it again is safe.|r\n" .. summary
    end
    showNotes(items, summary)
  end)
end

-- Everyone's counts now, from the guild roster: a tick note's numbers, an empty note as 0 (a new member). Alts' notes
-- (words, no counts) are left out. For Events.lua's base (Add ticks).
function ns.readNotes(fn)
  if not IsInGuild() then return end
  withRoster(function()
    local rows = {}
    for _, e in ipairs(rosterEntries()) do
      local c = noteCounts(e.note)
      if (c or trim(e.note) == "") and not altOf(e.note) then rows[#rows + 1] = { name = e.name, cta = c and c.cta or 0, hw = c and c.hw or 0 } end
    end
    fn(rows)
  end)
end

-- Add ticks (Events.lua, an ended event): everyone on it gets +1 of kind, counted from base (their counts when the
-- event was made), so every officer gets the same new notes and pressing it again never adds twice. A note already at
-- base +1 shows as done; one changed some other way since is flagged, not changed. Without a base for someone, it's
-- their note now +1. The new notes go through Update notes like the site's totals (kept the same way, so a /reload
-- carries on). An alt's note ("Alt Skargrim CTA: HW:") or one with no counts is only flagged. An empty note gets "Main CTA:1".
function ns.addTicks(names, kind, title, base)
  lastNotes = nil
  local label = kind == "hw" and "HW" or "CTA"
  local asked = open("ticks", "Working out everyone's new note: their count when the event was made, +1 " .. label .. ".")
  setBusy("Reading the guild roster")
  withRoster(function()
    if asked ~= view then return end
    setBusy(nil)
    local find = rosterIndex(rosterEntries())
    local out, seen = { "HAMR-NOTES " .. now() .. " " .. GAME .. " addon " .. (title or "event") }, {}
    for _, n in ipairs(names) do
      local e = find(n)
      if not e then
        out[#out + 1] = n .. "=0,0"             -- listed with the names not in the guild
      elseif not seen[e.name] then
        seen[e.name] = true
        local c = noteCounts(e.note)
        local b = type(base) == "table" and base[e.name] or nil
        local alt = altOf(e.note)
        if alt then
          out[#out + 1] = e.name .. "=check,Was there on an alt" .. (alt ~= true and (" (" .. alt .. "'s, says the note)") or "")
                          .. ". Add the tick to their main's note by hand."
        elseif not c and trim(e.note) ~= "" then
          out[#out + 1] = e.name .. "=check,Was there, but the note has no CTA/HW count: an alt? Add the tick to their main's note by hand."
        else
          c = c or { cta = 0, hw = 0 }
          if b and c[kind] == b[kind] + 1 then
            out[#out + 1] = e.name .. "=" .. c.cta .. "," .. c.hw          -- done already
          elseif b and c[kind] ~= b[kind] then
            out[#out + 1] = e.name .. "=check," .. label .. " was " .. b[kind] .. " when the event was made and is " .. c[kind]
                            .. " now: someone changed it. Check it by hand."
          else
            c[kind] = c[kind] + 1
            out[#out + 1] = e.name .. "=" .. c.cta .. "," .. c.hw
          end
        end
      end
    end
    readTotals(table.concat(out, "\n"))
  end)
end

---------------------------------------------------------------------------------------------------------------------
-- The raid list and the guild's notes: text to copy into the site.

local function groupNames()
  local names = {}
  if IsInRaid() then
    for i = 1, GetNumGroupMembers() do
      local name = GetRaidRosterInfo(i)
      if name then names[#names + 1] = name end
    end
  else
    local function add(unit)
      local name, realm = UnitName(unit)
      if name then names[#names + 1] = (realm and realm ~= "") and (name .. "-" .. realm) or name end
    end
    add("player")
    for i = 1, GetNumSubgroupMembers() do add("party" .. i) end
  end
  table.sort(names)
  return names
end

local exportRaid, exportRoster

exportRaid = function()
  local names = groupNames()
  showText("raid", "Press Ctrl+C to copy, then paste it into the event's list on the site. " .. #names .. " names.",
           "HAMR " .. now() .. " " .. GAME .. " " .. (UnitName("player") or "") .. "\n" .. table.concat(names, "\n"),       -- whose raid, for the site
           "Refresh", function() exportRaid() end)
end

exportRoster = function()
  if not IsInGuild() then
    open("roster", ORANGE .. "You're not in a guild.|r")
    textScroll:Hide()
    listScroll:Hide()
    return
  end
  local asked = open("roster", "Reading everyone's notes. Offline members are shown while this window is open.")
  textScroll:Show()
  listScroll:Hide()
  edit:SetText("")
  setBusy("Reading the guild roster")
  withRoster(function()
    if asked ~= view then return end
    setBusy(nil)
    local lines, count = { "HAMR-ROSTER " .. now() .. " " .. GAME }, 0
    if GuildControlGetNumRanks and GuildControlGetRankName then        -- so the site can check its rank names against the game's
      local ranks = {}
      for i = 1, GuildControlGetNumRanks() do ranks[#ranks + 1] = GuildControlGetRankName(i) or "" end
      lines[#lines + 1] = "RANKS=" .. table.concat(ranks, ";")
    end
    for _, e in ipairs(rosterEntries()) do
      if noteCounts(e.note) then
        lines[#lines + 1] = e.name .. ";" .. (e.rankIndex or "") .. ";" .. e.rank .. "=" .. e.note
        count = count + 1
      end
    end
    local said = count > 0 and (count .. " tick notes.")
      or (ORANGE .. "No note in this guild has CTA: or HW: in it yet|r, so the site has nothing to compare: it reads notes like \"Main CTA:3 HW:1\".")
    showText("roster", "Press Ctrl+C to copy, then paste it under \"Compare with the game\" on the site's Tallies page. " .. said,
             table.concat(lines, "\n"), "Read again", function() exportRoster() end)
  end)
end

-- Step 1: the ticks come from an ended event (HAMR works out the notes) or from the site's totals, pasted.
importNotes = function()
  local last = recentApplied(1)[1]
  local ended = ns.toTick and ns.toTick()
  showPaste("ticks", (ended and (GOLD .. ended.title .. "|r has ended and nobody has added its ticks: Add ticks below. ") or
                      "An event's ticks: once it's ended, Add ticks on the Events tab. ")
            .. GREY .. "Or paste the site's totals here (\"Copy for the addon\" on the site), then Check.|r", "Check", readTotals)
  if ended then
    second:SetText("Add " .. ended.label .. " ticks: " .. (#ended.title > 16 and (ended.title:sub(1, 15) .. "...") or ended.title))
    second:SetWidth(220)
    second:SetScript("OnClick", ended.add)
    second:Show()
  end
  local kept = db().lastPaste
  if type(kept) == "table" and type(kept.text) == "string" and now() - (kept.at or 0) < 86400 then
    edit:SetText(kept.text)
    edit:HighlightText()
    status:SetText(GREY .. "Your last paste (" .. ago(kept.at) .. ") is still here: Check carries on where you left off, or paste a new one.|r")
  elseif last then
    status:SetText(GREY .. "Last done: " .. last.title .. ", by " .. last.by .. ", " .. ago(last.at) .. ". /hamr done lists more.|r")
  end
end

-- Step 2 with nothing checked yet says where the list comes from.
local function showList()
  if lastNotes then showNotes(lastNotes, lastSummary) return end
  open("notes", "Nothing to paste yet. " .. GREY .. "Step 1 first: an ended event's ticks, or the site's totals.|r")
  action:SetText("Get ticks")
  action:SetScript("OnClick", function() importNotes() end)
  action:Show()
end

-- Step 4: copies for the site. An event's list of who came is on the Events tab (Copy for the site).
local send = CreateFrame("Frame", nil, frame)
send:SetPoint("TOPLEFT", 24, -150)
send:SetPoint("BOTTOMRIGHT", -24, 54)
send:Hide()
table.insert(ns.panels, send)
for i, s in ipairs({ { "Copy guild notes", "Every tick note, for \"Compare with the game\" on the site's Tallies page.", function() exportRoster() end },
                     { "Copy raid list", "Your group now, for an event's list on the site.", function() exportRaid() end } }) do
  local b = CreateFrame("Button", nil, send, "UIPanelButtonTemplate")
  b:SetSize(150, 26)
  b:SetPoint("TOPLEFT", 0, -(i - 1) * 44)
  b:SetText(s[1])
  b:SetScript("OnClick", s[3])
  local t = send:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  t:SetPoint("LEFT", b, "RIGHT", 12, 0)
  t:SetPoint("RIGHT", send, "RIGHT", 0, 0)
  t:SetJustifyH("LEFT")
  t:SetText(s[2])
end
local sendNote = send:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
sendNote:SetPoint("TOPLEFT", 0, -100)
sendNote:SetPoint("RIGHT", 0, 0)
sendNote:SetJustifyH("LEFT")
sendNote:SetText("Who came to an event: on the Events tab, pick the event, Copy for the site.")
local function showSend()
  open("send", "What the site needs from the game. Each is text to copy (Ctrl+C) and paste on the site.")
  send:Show()
end

ns.addTab("notes", "Ticks", function() if lastNotes then showNotes(lastNotes, lastSummary) else importNotes() end end)      -- step 2, or 1 with no list yet
ns.addPage("ticks", function() importNotes() end)
ns.addPage("promos", function() showPromos() end)
ns.addPage("send", showSend)
ns.addPage("raid", function() exportRaid() end)
ns.addPage("roster", function() exportRoster() end)
for i, run in ipairs({ function() importNotes() end, showList, function() showPromos() end, showSend }) do
  ns.steps[i]:SetScript("OnClick", run)
end

local options          -- below, with the options page
local lastTab = "rfd"
local function firstTab() return ns.tabs.rfd and "rfd" or "notes" end
local function showTab(key)
  if not ns.tabs[key] then key = firstTab() end
  local page = PAGE_OF[key]
  local tab = page and page[1] or key
  if tabButtons[tab] then          -- remembered: a tab, not a page without one
    lastTab = tab
    db().lastTab = tab
    if tab ~= "events" then ns.workTab = tab end
  end
  ns.tabs[key]()
end
ns.showTab = showTab
function ns.backTab() showTab(ns.workTab or firstTab()) end      -- from Events (the title bar's button) to the tab you were on

local function toggleWindow()
  if frame:IsShown() then frame:Hide() else showTab(options().keepTab and lastTab or firstTab()) end      -- Raid, unless they keep the last tab
end

---------------------------------------------------------------------------------------------------------------------
-- A HAMR tab on the side of the game's guild window, for Update notes. It's our own button that only sits beside it:
-- nothing of the guild window is changed or called, so the game still lets that window save notes.

local docked = {}          -- parent name -> our tab on it
local function openFromTab()
  if frame:IsShown() then frame:Hide() else showTab(options().keepTab and lastTab or firstTab()) end
end
local function tabTip(self)
  GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
  GameTooltip:AddLine("HAMR Tools")
  GameTooltip:AddLine("Open or close HAMR", 1, 1, 1)
  GameTooltip:AddLine("Drag the HAMR window beside this one; it stays where you put it.", 0.7, 0.7, 0.7, true)
  GameTooltip:Show()
end
local function squareTab(parent)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(36, 36)
  local edge = b:CreateTexture(nil, "BACKGROUND", nil, -8)
  edge:SetPoint("TOPLEFT", -1, 1)
  edge:SetPoint("BOTTOMRIGHT", 1, -1)
  edge:SetColorTexture(1, 0.82, 0, 0.6)
  local back = b:CreateTexture(nil, "BACKGROUND")
  back:SetAllPoints()
  back:SetColorTexture(0.05, 0.05, 0.05, 0.95)
  local icon = b:CreateTexture(nil, "ARTWORK")
  icon:SetPoint("TOPLEFT", 3, -3)
  icon:SetPoint("BOTTOMRIGHT", -3, 3)
  icon:SetTexture(ICON)
  local glow = b:CreateTexture(nil, "HIGHLIGHT")
  glow:SetAllPoints()
  glow:SetColorTexture(1, 0.82, 0, 0.2)
  b:SetScript("OnClick", openFromTab)
  b:SetScript("OnEnter", tabTip)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return b
end

-- Guildy (another addon) lays its own window over the game's guild window and fades the game's out, our tab with
-- it. Then HAMR's tab sits under Guildy's side tabs instead, in their look, and the faded one is hidden. Only our own
-- button on Guildy's frame: nothing of Guildy's or the game's is called or changed.
local guildyTab
local function dockGuildy()
  local g = rawget(_G, "GuildyFrame")
  if guildyTab or type(g) ~= "table" or not g.CreateTexture then return end
  local ok, b = pcall(CreateFrame, "Frame", nil, g, "LargeSideTabButtonTemplate")
  if ok and b and type(b.Icon) == "table" and b.SetCustomOnMouseUpHandler then
    b.Icon:SetTexture(ICON)
    if b.SetFillToInterior then b:SetFillToInterior(true) end
    b:SetCustomOnMouseUpHandler(function(_, button, upInside) if button == "LeftButton" and upInside ~= false then openFromTab() end end)
    b:HookScript("OnEnter", tabTip)
    b:HookScript("OnLeave", function() GameTooltip:Hide() end)
  else
    b = squareTab(g)
  end
  local above = rawget(g, "CommunitiesTab") or rawget(g, "GuildTab")
  if type(above) == "table" and above.GetBottom then b:SetPoint("TOPLEFT", above, "BOTTOMLEFT", 0, -8)
  else b:SetPoint("TOPLEFT", g, "TOPRIGHT", 0, -170) end
  local function fadedTabs(shown) for _, t in pairs(docked) do if shown then t:Show() else t:Hide() end end end
  b:SetScript("OnShow", function() fadedTabs(false) end)
  b:SetScript("OnHide", function() fadedTabs(true) end)
  fadedTabs(not g:IsShown())
  guildyTab = b
end
ns.dockGuildy = dockGuildy

local function dockTab(parentName)
  local parent = _G[parentName]
  if docked[parentName] or type(parent) ~= "table" or not parent.CreateTexture then return end
  local b = squareTab(parent)
  b:SetPoint("BOTTOMLEFT", parent, "BOTTOMRIGHT", 0, 48)
  b:SetScript("OnShow", function()           -- the guild window opened: Guildy builds its window when first shown
    C_Timer.After(0, dockGuildy)
    C_Timer.After(1, dockGuildy)
  end)
  docked[parentName] = b
end
local docker = CreateFrame("Frame")
docker:RegisterEvent("PLAYER_LOGIN")
docker:RegisterEvent("ADDON_LOADED")        -- the guild window loads when first opened on some clients
docker:SetScript("OnEvent", function()
  dockTab("GuildFrame")
  dockTab("CommunitiesFrame")
  dockGuildy()
end)

---------------------------------------------------------------------------------------------------------------------
-- The minimap button: the clan's crossed hammers. Click to open, drag it round the edge. Retail also lists the addon
-- under the minimap's addon menu (the TOC's AddonCompartmentFunc).

local mini = CreateFrame("Button", "HAMRMinimapButton", Minimap)
mini:SetSize(28, 28)
mini:SetFrameStrata("MEDIUM")
mini:SetFrameLevel(8)
mini:RegisterForClicks("AnyUp")
mini:RegisterForDrag("LeftButton")
local miniIcon = mini:CreateTexture(nil, "ARTWORK")
miniIcon:SetAllPoints()
miniIcon:SetTexture(ICON)
mini:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")

local function settings()
  db()
  HAMRDB.minimap = type(HAMRDB.minimap) == "table" and HAMRDB.minimap or {}
  if type(HAMRDB.minimap.angle) ~= "number" then HAMRDB.minimap.angle = 205 end      -- lower left, clear of the clock and mail
  if HAMRDB.minimap.hide == nil then HAMRDB.minimap.hide = true end     -- off at first: the tab on the guild window and /hamr open it
  return HAMRDB.minimap
end

local function placeButton()
  local angle = math.rad(settings().angle)
  local r = (Minimap:GetWidth() or 140) / 2 + 5
  local x, y = math.cos(angle), math.sin(angle)
  if GetMinimapShape and GetMinimapShape() == "SQUARE" then        -- some UIs square the minimap: follow its edge
    x, y = math.max(-r, math.min(r, x * r * 1.42)), math.max(-r, math.min(r, y * r * 1.42))
  else
    x, y = x * r, y * r
  end
  mini:ClearAllPoints()
  mini:SetPoint("CENTER", Minimap, "CENTER", x, y)
end

local atan2 = math.atan2 or math.atan
local function followCursor()
  local mx, my = Minimap:GetCenter()
  local scale = Minimap:GetEffectiveScale()
  local cx, cy = GetCursorPosition()
  settings().angle = math.deg(atan2(cy / scale - my, cx / scale - mx))
  placeButton()
end

mini:SetScript("OnDragStart", function(self) self:LockHighlight(); self:SetScript("OnUpdate", followCursor) end)
mini:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil); self:UnlockHighlight() end)
mini:SetScript("OnClick", function(_, which) if which == "RightButton" then ns.openOptions() else toggleWindow() end end)
mini:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_LEFT")
  GameTooltip:AddLine("HAMR Tools")
  GameTooltip:AddLine("Click to open or close", 1, 1, 1)
  GameTooltip:AddLine("Right-click for options", 0.7, 0.7, 0.7)
  GameTooltip:AddLine("Drag to move this button", 0.7, 0.7, 0.7)
  GameTooltip:Show()
end)
mini:SetScript("OnLeave", function() GameTooltip:Hide() end)

---------------------------------------------------------------------------------------------------------------------
-- Options: in the game's own Options > AddOns > HAMR, not in the HAMR window. Built from plain frames too: a slider
-- here is a Slider with its own track and the game's long-standing thumb texture, so no template can go missing.

options = function()
  local d = db()
  d.options = type(d.options) == "table" and d.options or {}
  local o = d.options
  if type(o.opacity) ~= "number" then o.opacity = 1 end
  if type(o.scale) ~= "number" then o.scale = 1 end
  return o
end

local function applyOptions()
  local o = options()
  frame:SetScale(o.scale)
  if frame.SetBackdropColor then
    frame:SetBackdropColor(1, 1, 1, o.opacity)
    frame:SetBackdropBorderColor(1, 1, 1, math.max(o.opacity, 0.5))     -- the border stays visible, so the window has an edge
  end
  solid:SetAlpha(o.opacity * o.opacity)       -- solid at 100%, fading faster than the texture so low settings stay clear
  ns.locked = o.locked == true
  ns.raidInvites = o.raidInvites ~= false          -- on unless turned off
  ns.whisperInvites = o.whisperInvites ~= false
  ns.guildChatInvites = o.guildChat ~= false
  ns.outsiders = o.outsiders == true
  ns.autoAssist = o.autoAssist ~= false
  ns.untickFull = o.untickFull ~= false
  ns.autoRaid = o.autoRaid ~= false          -- a party you lead becomes a raid by itself (the Raid tab's tick)
  ns.passWarnings = o.passWarnings == true          -- the others' Warn all raids said in your raid without a click
  local cap = math.floor(tonumber(o.raidCap) or 40)
  ns.raidCap = (cap >= 2 and cap <= 40) and cap or 40
  ns.assistRank = (type(o.assistRank) == "string" and trim(o.assistRank) ~= "") and trim(o.assistRank):sub(1, 30) or "Herald"
  local word = trim(tostring(o.keyword or "")):gsub("[^%w]", "")
  ns.keyword = word ~= "" and word:sub(1, 12) or "RFD"
  if ns.onOptions then ns.onOptions() end
  if settings().hide then mini:Hide() else mini:Show() end
end

-- Raid assist by rank: the ranks ticked in the options, per guild, by name (a renamed rank loses its tick, so nobody
-- new gets assist by accident). A guild never ticked keeps the old setting: one rank and every rank above it (Herald).
function ns.guildRanks()          -- this guild's rank names, the guild master's first
  local list = {}
  if not (IsInGuild() and GuildControlGetNumRanks and GuildControlGetRankName) then return list end
  for i = 1, math.min(GuildControlGetNumRanks() or 0, 10) do list[#list + 1] = trim(GuildControlGetRankName(i) or "") end
  return list
end
function ns.assistTicks()          -- lowercased rank name -> true, for this guild
  local o, guild = options(), GetGuildInfo and GetGuildInfo("player")
  local saved = type(o.assistRanks) == "table" and guild and o.assistRanks[guild]
  if type(saved) == "table" then return saved end
  local set, want = {}, lower(ns.assistRank or "Herald")
  for _, r in ipairs(ns.guildRanks()) do
    set[lower(r)] = true
    if lower(r) == want then return set end
  end
  return {}          -- that rank isn't in this guild: nobody
end
function ns.setAssistTick(rank, on)
  local o, guild = options(), GetGuildInfo and GetGuildInfo("player")
  if not guild or not rank or rank == "" then return end
  local set = {}
  for k, v in pairs(ns.assistTicks()) do set[k] = v end
  set[lower(rank)] = on and true or nil
  if type(o.assistRanks) ~= "table" then o.assistRanks = {} end
  o.assistRanks[guild] = set
end

-- The page the options window shows scrolls: its controls (on optionsPanel) run taller than the window.
local optionsPage = CreateFrame("Frame")
optionsPage:Hide()          -- so the options window's first show of it counts as a show, and fills in the values
optionsPage.name = "HAMR"
local optionsScroll = CreateFrame("ScrollFrame", "HAMROptionsScroll", optionsPage, "UIPanelScrollFrameTemplate")
optionsScroll:SetPoint("TOPLEFT", 0, -4)
optionsScroll:SetPoint("BOTTOMRIGHT", -28, 4)
local optionsPanel = CreateFrame("Frame", nil, optionsScroll)
optionsPanel:SetSize(600, 690)          -- down to the Promotions note, with a margin
optionsScroll:SetScrollChild(optionsPanel)
optionsScroll:SetScript("OnSizeChanged", function(self, w) if w and w > 0 then optionsPanel:SetWidth(w) end end)
local refreshers = {}

local optTitle = optionsPanel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
optTitle:SetPoint("TOPLEFT", 16, -16)
optTitle:SetText("HAMR Tools")
local optSub = optionsPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
optSub:SetPoint("TOPLEFT", optTitle, "BOTTOMLEFT", 0, -6)
optSub:SetWidth(580)
optSub:SetJustifyH("LEFT")
optSub:SetText("Open HAMR with its tab beside the guild window (or Guildy's), or type /hamr. "
               .. "These settings are yours alone: nothing here changes anything for other officers.")
local function optHead(y, text)
  local t = optionsPanel:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  t:SetPoint("TOPLEFT", 16, y)
  t:SetText(text)
end
optHead(-62, "The window")
optHead(-288, "Raids (the Raid tab)")
optHead(-576, "Notes")

local function optSlider(y, label, low, high, step, get, set, shown)
  local s = CreateFrame("Slider", nil, optionsPanel)
  s:SetOrientation("HORIZONTAL")
  s:SetSize(260, 16)
  s:SetPoint("TOPLEFT", 20, y)
  s:SetMinMaxValues(low, high)
  s:SetValueStep(step)
  if s.SetObeyStepOnDrag then s:SetObeyStepOnDrag(true) end
  s:EnableMouse(true)
  local track = s:CreateTexture(nil, "BACKGROUND")
  track:SetPoint("LEFT")
  track:SetPoint("RIGHT")
  track:SetHeight(6)
  track:SetColorTexture(0, 0, 0, 0.6)
  s:SetThumbTexture("Interface\\Buttons\\UI-SliderBar-Button-Horizontal")
  local title = s:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("BOTTOMLEFT", s, "TOPLEFT", 0, 6)
  title:SetText(label)
  local value = s:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  value:SetPoint("LEFT", s, "RIGHT", 12, 0)
  s:SetScript("OnValueChanged", function(_, v)
    v = math.floor(v / step + 0.5) * step
    value:SetText(shown(v))
    set(v)
    applyOptions()
  end)
  refreshers[#refreshers + 1] = function() s:SetValue(get()); value:SetText(shown(get())) end
  return s
end

local function optCheck(y, label, get, set)
  local c = CreateFrame("CheckButton", nil, optionsPanel)
  c:SetSize(24, 24)
  c:SetPoint("TOPLEFT", 16, y)
  c:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
  c:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
  c:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
  c:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
  local text = optionsPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  text:SetPoint("LEFT", c, "RIGHT", 4, 0)
  text:SetText(label)
  c:SetScript("OnClick", function(self) set(self:GetChecked() and true or false); applyOptions() end)
  refreshers[#refreshers + 1] = function() c:SetChecked(get()) end
  return c
end

local function percent(v) return math.floor(v * 100 + 0.5) .. "%" end
optSlider(-100, "Window background", 0.2, 1, 0.05, function() return options().opacity end, function(v) options().opacity = v end, percent)
optSlider(-150, "Window size", 0.7, 1.4, 0.05, function() return options().scale end, function(v) options().scale = v end, percent)
optCheck(-178, "Show the button by the minimap", function() return not settings().hide end, function(on) settings().hide = not on end)
optCheck(-204, "Lock the window in place", function() return options().locked == true end, function(on) options().locked = on end)
optCheck(-230, "Open on the tab I used last, even after logging out", function() return options().keepTab == true end, function(on) options().keepTab = on end)
optCheck(-308, "Invites by HAMR (Invite, Re-invite, Disband). Untick if another addon does your invites",
         function() return options().raidInvites ~= false end, function(on) options().raidInvites = on end)
optCheck(-334, "Take asks: guildies who whisper you the keyword (while the Raid tab's switch is on)",
         function() return options().whisperInvites ~= false end, function(on) options().whisperInvites = on end)
optCheck(-360, "... and guildies who say it in guild chat",
         function() return options().guildChat ~= false end, function(on) options().guildChat = on end)
optCheck(-386, "... and whispers from outside the guild (only for testing)",
         function() return options().outsiders == true end, function(on) options().outsiders = on end)

-- Raid assist: this guild's ranks, read from the game, each a tick (two rows of five: the game allows ten ranks).
optCheck(-438, "Raid assist in raids you lead, for the ranks ticked here:",
         function() return options().autoAssist ~= false end, function(on) options().autoAssist = on end)
local rankTicks = {}
local rankNote = optionsPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
rankNote:SetPoint("TOPLEFT", 44, -464)
for i = 1, 10 do
  local c = CreateFrame("CheckButton", nil, optionsPanel)
  c:SetSize(20, 20)
  c:SetPoint("TOPLEFT", 40 + ((i - 1) % 5) * 112, -460 - math.floor((i - 1) / 5) * 22)
  c:SetNormalTexture("Interface\\Buttons\\UI-CheckBox-Up")
  c:SetPushedTexture("Interface\\Buttons\\UI-CheckBox-Down")
  c:SetHighlightTexture("Interface\\Buttons\\UI-CheckBox-Highlight", "ADD")
  c:SetCheckedTexture("Interface\\Buttons\\UI-CheckBox-Check")
  local label = optionsPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  label:SetPoint("LEFT", c, "RIGHT", 2, 0)
  label:SetWidth(88)
  label:SetJustifyH("LEFT")
  if label.SetWordWrap then label:SetWordWrap(false) end
  c:SetScript("OnClick", function(self) ns.setAssistTick(self.rank, self:GetChecked()) end)
  c:Hide()
  label:Hide()
  rankTicks[i] = { box = c, label = label }
end
refreshers[#refreshers + 1] = function()
  local ranks, ticked = ns.guildRanks(), ns.assistTicks()
  for i, t in ipairs(rankTicks) do
    local r = ranks[i]
    if r and r ~= "" then
      t.box.rank = r
      t.label:SetText(r)
      t.box:SetChecked(ticked[lower(r)] == true)
      t.box:Show()
      t.label:Show()
    else
      t.box:Hide()
      t.label:Hide()
    end
  end
  rankNote:SetText(#ranks == 0 and "Your guild's ranks show here once you're in a guild." or "")
end

-- The keyword: the tick beside each event (off until the officer ticks it), and the word that asks for an invite.
local keyLabel = optionsPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
keyLabel:SetPoint("TOPLEFT", 20, -512)
keyLabel:SetText("Keyword")
local keyBox = CreateFrame("EditBox", nil, optionsPanel)
keyBox:SetSize(110, 22)
keyBox:SetPoint("LEFT", keyLabel, "RIGHT", 10, 0)
keyBox:SetAutoFocus(false)
keyBox:SetMaxLetters(12)
keyBox:SetFontObject(ChatFontNormal)
if keyBox.SetTextInsets then keyBox:SetTextInsets(6, 6, 0, 0) end
local keyBack = keyBox:CreateTexture(nil, "BACKGROUND")
keyBack:SetAllPoints()
keyBack:SetColorTexture(0, 0, 0, 0.5)
local keyNote = optionsPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
keyNote:SetPoint("TOPLEFT", keyLabel, "BOTTOMLEFT", 0, -10)
keyNote:SetWidth(560)
keyNote:SetJustifyH("LEFT")
keyNote:SetText("Keyword: the word people say to ask for an invite (blank is RFD). Raid size: 2 to 40; 39 keeps a place for someone moving layers. Press Enter to keep a change.")
local function saveKeyword(self)
  options().keyword = self:GetText()
  applyOptions()
  self:SetText(ns.keyword)
  self:ClearFocus()
end
keyBox:SetScript("OnEnterPressed", saveKeyword)
keyBox:SetScript("OnEditFocusLost", function(self) if self:GetText() ~= ns.keyword then saveKeyword(self) end end)
keyBox:SetScript("OnEscapePressed", function(self) self:SetText(ns.keyword or "RFD"); self:ClearFocus() end)
refreshers[#refreshers + 1] = function() keyBox:SetText(ns.keyword or "RFD") end

-- Raid size: when your raid counts as full (39 leaves a place for an officer hopping in to change layers).
local capLabel = optionsPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
capLabel:SetPoint("TOPLEFT", 260, -512)
capLabel:SetText("Raid size")
local capBox = CreateFrame("EditBox", nil, optionsPanel)
capBox:SetSize(44, 22)
capBox:SetPoint("LEFT", capLabel, "RIGHT", 10, 0)
capBox:SetAutoFocus(false)
capBox:SetMaxLetters(2)
capBox:SetNumeric(true)
capBox:SetFontObject(ChatFontNormal)
if capBox.SetTextInsets then capBox:SetTextInsets(6, 6, 0, 0) end
local capBack = capBox:CreateTexture(nil, "BACKGROUND")
capBack:SetAllPoints()
capBack:SetColorTexture(0, 0, 0, 0.5)
local function saveCap(self)
  options().raidCap = tonumber(self:GetText())
  applyOptions()
  self:SetText(tostring(ns.raidCap))
  self:ClearFocus()
end
capBox:SetScript("OnEnterPressed", saveCap)
capBox:SetScript("OnEditFocusLost", function(self) if self:GetText() ~= tostring(ns.raidCap) then saveCap(self) end end)
capBox:SetScript("OnEscapePressed", function(self) self:SetText(tostring(ns.raidCap or 40)); self:ClearFocus() end)
refreshers[#refreshers + 1] = function() capBox:SetText(tostring(ns.raidCap or 40)) end
optCheck(-412, "Turn off taking asks when my raid is full, so the next officer takes over",
         function() return options().untickFull ~= false end, function(on) options().untickFull = on end)

-- Promotion rules for Ticks' Promotions step: "Rank>Next rank:CTA", comma between rules.
local promoLabel = optionsPanel:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
promoLabel:SetPoint("TOPLEFT", 20, -602)
promoLabel:SetText("Promotions")
local promoBox = CreateFrame("EditBox", nil, optionsPanel)
promoBox:SetSize(330, 22)
promoBox:SetPoint("LEFT", promoLabel, "RIGHT", 10, 0)
promoBox:SetAutoFocus(false)
promoBox:SetMaxLetters(120)
promoBox:SetFontObject(ChatFontNormal)
if promoBox.SetTextInsets then promoBox:SetTextInsets(6, 6, 0, 0) end
local promoBack = promoBox:CreateTexture(nil, "BACKGROUND")
promoBack:SetAllPoints()
promoBack:SetColorTexture(0, 0, 0, 0.5)
local promoNote = optionsPanel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
promoNote:SetPoint("TOPLEFT", promoLabel, "BOTTOMLEFT", 0, -10)
promoNote:SetWidth(560)
promoNote:SetJustifyH("LEFT")
promoNote:SetText("Who the Ticks tab's Promotions step lists as up for promotion. Write Rank>Next rank:CTA needed, a comma between rules. Blank puts back " .. ns.DEFAULT_PROMOS .. ".")
local function promoShown() local o = options() return type(o.promos) == "string" and o.promos or ns.DEFAULT_PROMOS end
local function savePromos(self)
  local text = trim(self:GetText())
  options().promos = text ~= "" and text or nil
  self:SetText(promoShown())
  self:ClearFocus()
end
promoBox:SetScript("OnEnterPressed", savePromos)
promoBox:SetScript("OnEditFocusLost", function(self) if self:GetText() ~= promoShown() then savePromos(self) end end)
promoBox:SetScript("OnEscapePressed", function(self) self:SetText(promoShown()); self:ClearFocus() end)
refreshers[#refreshers + 1] = function() promoBox:SetText(promoShown()) end

local resetPos = CreateFrame("Button", nil, optionsPanel, "UIPanelButtonTemplate")
resetPos:SetSize(220, 24)
resetPos:SetPoint("TOPLEFT", 360, -146)
resetPos:SetText("Put the window back in the middle")
resetPos:SetScript("OnClick", function()
  if frame.SetUserPlaced then frame:SetUserPlaced(false) end
  frame:ClearAllPoints()
  frame:SetPoint("CENTER")
end)
-- Each control shows the saved value. One that fails doesn't stop the rest, and says why in chat (once).
local refreshFailed
local function refreshOptions()
  for _, refresh in ipairs(refreshers) do
    local ok, err = pcall(refresh)
    if not ok and not refreshFailed then refreshFailed = true; say("Options couldn't show a setting: " .. tostring(err)) end
  end
end
optionsPage:SetScript("OnShow", refreshOptions)

local optionsCategory
local function registerOptions()
  if Settings and Settings.RegisterCanvasLayoutCategory and Settings.RegisterAddOnCategory then
    optionsCategory = Settings.RegisterCanvasLayoutCategory(optionsPage, "HAMR")
    Settings.RegisterAddOnCategory(optionsCategory)
  elseif InterfaceOptions_AddCategory then           -- clients from before the new settings window
    InterfaceOptions_AddCategory(optionsPage)
  end
end

function ns.openOptions()
  if Settings and Settings.OpenToCategory and optionsCategory then
    local id = optionsCategory.GetID and optionsCategory:GetID() or optionsCategory.ID
    pcall(Settings.OpenToCategory, id)
  elseif InterfaceOptionsFrame_OpenToCategory then
    InterfaceOptionsFrame_OpenToCategory(optionsPage)
    InterfaceOptionsFrame_OpenToCategory(optionsPage)        -- the old window needs asking twice the first time
  end
end

local loader = CreateFrame("Frame")
loader:RegisterEvent("ADDON_LOADED")
loader:SetScript("OnEvent", function(self, event, name)
  if event ~= "ADDON_LOADED" or name ~= ADDON_NAME then return end
  self:UnregisterEvent("ADDON_LOADED")
  placeButton()
  applyOptions()
  registerOptions()
  refreshOptions()
  if options().keepTab and type(db().lastTab) == "string" and tabButtons[db().lastTab] then lastTab = db().lastTab end
  ns.startComms()
end)

function HAMR_OnAddonCompartmentClick()
  toggleWindow()
end

SLASH_HAMR1 = "/hamr"
SlashCmdList.HAMR = function(msg)
  local command = lower(trim(msg or ""))
  if command == "raid" then showTab("raid")
  elseif command == "roster" then showTab("roster")
  elseif command == "notes" then lastNotes = nil; showTab("notes")
  elseif command == "minimap" then
    local s = settings()
    s.hide = not s.hide
    if s.hide then mini:Hide(); say("Minimap button hidden. /hamr minimap brings it back.") else mini:Show() end
    refreshOptions()
  elseif command == "welcome" or command == "recruits" then showTab("welcome")
  elseif command == "events" then showTab("events")
  elseif command == "options" then ns.openOptions()
  elseif command == "who" then showWho()
  elseif command == "errors" then
    local list = ns.uiErrors or {}
    if #list == 0 then say("No game error messages since you logged in (or /reload).") return end
    say("The game's last error messages, newest first:")
    for i, x in ipairs(list) do
      if i > 10 then break end
      local ago = math.floor(GetTime() - x.at)
      say("  " .. x.text .. GREY .. "  (" .. (ago < 60 and (ago .. " s") or (math.floor(ago / 60) .. " min")) .. " ago) |r"
          .. (x.after and (ORANGE .. "right after HAMR's " .. x.after .. "|r") or (GREY .. "HAMR did nothing just before: not HAMR|r")))
    end
  elseif command:match("^testcap") then
    local n = tonumber(command:match("(%d+)"))
    if n and n >= 2 and n < 40 then
      ns.setTestCap(n)
      say(ORANGE .. "Testing: raids count as full at " .. n .. " for you until you /reload (or /hamr testcap off). Everyone testing should do the same.|r")
    else
      ns.setTestCap(nil)
      say("Raids count as full at 40 again.")
    end
  elseif command == "done" then
    local list = recentApplied(10)
    if #list == 0 then say("No event's notes recorded as done yet.") end
    for _, r in ipairs(list) do say(r.title .. ": done by " .. r.by .. ", " .. ago(r.at)) end
  elseif command == "" then toggleWindow()
  else
    say("/hamr - open or close the window")
    say("/hamr events - Events: create one, track your raid, add its ticks once it's ended")
    say("/hamr notes - Ticks: paste each new note into the guild window, one after another")
    say("/hamr roster - every tick note as text, for the site's Compare with the game")
    say("/hamr raid - your group as text, for an event's list on the site")
    say("/hamr recruits - the Recruits tab, for talking with a recruit")
    say("/hamr who - everyone online with HAMR, and their version")
    say("/hamr done - which events' notes have been updated, and by whom")
    say("/hamr errors - the game's last red error messages, and whether HAMR did something just before")
    say("/hamr minimap - hide or show the minimap button")
    say("/hamr options - HAMR's options (also under Options > AddOns > HAMR)")
    say("/rwa <message> - a raid warning in your raid, and for every officer tracking your event; /rwa alone passes on the last one you got")
    say("/hamr testcap 4 - for a practice run: raids count as full at 4 until you /reload (/hamr testcap off)")
  end
end

-- What the addon's other files need from this one.
ns.frame, ns.open, ns.status, ns.hint, ns.action, ns.second = frame, open, status, hint, action, second
ns.showText = showText
ns.pill = pill
ns.applyOptions = applyOptions
function ns.setOption(key, value) options()[key] = value; applyOptions(); refreshOptions() end
ns.VERSION, ns.newer = VERSION, newer
ns.sendAddon = sendAddon
ns.say, ns.db, ns.now, ns.trim, ns.lower, ns.shortName = say, db, now, trim, lower, shortName
ns.GAME, ns.ORANGE, ns.GREY, ns.GOLD, ns.GREEN = GAME, ORANGE, GREY, GOLD, GREEN
