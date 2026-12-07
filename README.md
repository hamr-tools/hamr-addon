<img src="icon.png" width="128" align="right" alt="">

# HAMR

The officers' addon for Clan Battlehammer. One addon for both World of Warcraft: Forever and retail.

It helps officers with the clan's logistics: events and who came, Call to Arms (CTA) and Help Wanted (HW) ticks in
the guild notes, who's up for promotion, building raids on the raid leader's word, and talking with recruits.
**HAMR never acts for you**: it doesn't send messages, and the game only lets it invite or change a note when you
click. It talks only to other officers' copies of HAMR, over the guild's hidden addon channel.

## Install

HAMR goes in the game's **AddOns** folder, as a folder named exactly `HAMR` with `HAMR.toc` directly inside it
(not `HAMR/HAMR/HAMR.toc`, and not `hamr-addon-main`).

**Finding the AddOns folder.** In the Battle.net app, pick the game (Forever or retail), click the gear next to
Play, then **Show in Explorer** (Finder on a Mac). That opens the game's folder. Go into the version folder
(`_retail_` for retail, Forever's own one next to it), then `Interface`, then `AddOns`. If `Interface` or `AddOns`
isn't there yet, create it. One copy per game: Forever and retail each need their own.

Then pick one of these:

### With an addon manager (updates itself)
In **WowUp**, choose Get Addons › **Install from URL** and paste `https://github.com/hamr-tools/hamr-addon`.
CurseBreaker and instawow take the same address. They install the latest release and offer each new version as an
update. If your manager doesn't list the Forever client, use git or the ZIP below for that game.

### With git (one command to update)
Open a terminal (or Git Bash on Windows) in the AddOns folder and run:

    git clone https://github.com/hamr-tools/hamr-addon.git HAMR

The last word makes the folder `HAMR`. To update later: `git -C HAMR pull` from the same place. GitHub Desktop works
too: File › Clone repository, URL `https://github.com/hamr-tools/hamr-addon`, local path ending in `AddOns\HAMR`;
then Fetch origin and Pull to update.

### By hand
From **Releases** (on the right of the GitHub page), download `HAMR-<version>.zip` and unzip it into the AddOns
folder: it already holds the `HAMR` folder. (Code › Download ZIP works too, but its folder is called
`hamr-addon-main`: rename it to `HAMR`.) To update, delete the old `HAMR` folder and do the same again.

**Afterwards.** Update with the game closed, or type `/reload` once it's done; a version that adds new files needs
the game restarted. At character select, the **AddOns** button should list HAMR. If it says it's out of date after
a patch, tick "Load out of date AddOns" until a new version is out. `/hamr` opens it.

## Using it

Open it with `/hamr`, or the HAMR tab beside the guild window (with **Guildy**, under Guildy's side tabs). A minimap
button is off at first (turn it on in the options or with `/hamr minimap`). The tabs:

### Events
Shared with everyone in the guild who has HAMR.

1. **Create**: type the event's name, tick **CTA** or **HW** (what it's worth, shown before its name), press Create.
2. **Track my raid**: everyone in your group, and whoever joins it, goes on the event's list and stays on it (even
   if they move raids to change layers). Each group you track is one of the event's **raids**.
3. **End event** when it's over (tick **Ended events** to see ended ones; **Reopen** brings one back).
4. **Add CTA ticks** (or HW), best once it's ended: HAMR works out everyone's new note and opens **Update notes** with
   the list, for you to paste. It counts from everyone's note **when the event was made** (HAMR keeps a copy, shared
   with the other officers), +1. So it's safe to press again, by any officer, any time: notes already done show as
   done, and two officers can share the list. A note someone changed some other way since is flagged, not changed.

Also: **Who's on it** lists everyone, raid by raid (and how many were heard using Overlord). **Copy for the site**
gives the list for the site's event page. **Delete** (your own events only, click twice) removes it for everyone.

### Update notes
The game doesn't let any addon save a guild note, so **you paste each note and HAMR does the rest**:

1. Open the guild window beside HAMR, sorted by **Name**.
2. HAMR shows the next note, already selected: press **Ctrl+C**.
3. In the guild window, click that member, then their note, **Ctrl+V**, **Enter**. With **Guildy**, **Find in
   Guildy** (with the guild window open) goes back to Guildy's member list if a member's page is open, switches to
   its Members tab and puts their name in the search: click
   them there, then the note. Without Guildy (and on retail, where Guildy doesn't run) the button is greyed out. (Find is new: if the game ever refuses to
   save a note after using it, `/reload` and tell us.)
4. HAMR sees the change, turns the row green and selects the next one by itself (**Next** moves on straight away).

The list comes from **Add ticks** (Events), or from a paste of the site's totals. Only the numbers after `CTA:` and
`HW:` change. HAMR flags what needs a look instead of changing it: a note with no CTA/HW count (an alt? add the tick
to their main), names no longer in the guild, a note saved with the wrong numbers. An empty note is a new member's
and gets `Main CTA:1`. Two officers can share the list; your place is kept through a `/reload`.

**Promotions** (on the paste screen) lists who has the CTA count for the next rank: Beardling to Hammer at 5,
Hammer to Veteran at 15 (change the rules in the options). After Add ticks, the list's last row counts them with the
new numbers. Nobody is promoted for you.

### Guild notes
Every note with CTA or HW in it, as text: paste it on the site's Tallies page under **Compare with the game** to
bring the game's counts to the site (the notes are the record; the site doesn't add ticks itself any more).

### RFD (raid building)
Named after the keyword. Nothing happens unless you press or tick something.

- **Your group**: **Save group**; **Disband** (click twice: it saves your group first, then removes everyone and
  leaves); **Make raid**; **Make raid by itself** (untick it to keep a party). **Raid size**: when your raid counts
  as full; 39 keeps a place for someone moving layers.
- **Saved raids**, newest first: your saved groups (with the event you tracked) and the tracked event's raids.
  **Re-invite (N)** invites whoever isn't in your group, skipping anyone offline. To move a raid to another layer:
  Disband, join a raid on the right layer, leave once you've moved, Re-invite.
- **The event you track**: tick **Take asks ("RFD")** when it's your turn: the row turns green and the tab says
  **RFD ON**. Then whoever whispers you the keyword, or
  says it in guild chat, is queued for an invite (case and punctuation don't matter). It unticks itself when your
  raid is full, for the next officer. **Invite everyone (N)** queues everyone on the event who isn't in your group.
- **Invites go out by themselves**, a little apart: alone it sends 4, the party becomes a raid as soon as someone accepts
  (unless you untick Make raid by itself), and it keeps inviting until the raid size. If the game ever refuses an
  invite from HAMR, the names wait on an **Invite** button at the bottom instead, one click per batch. An invite the
  game never confirms is said in chat, with the name it went to.
- Below, the officers taking asks, how full their raids are, whether they're on **your layer** (HAMR reads it from
  any NPC you target or mouse over), and who's waiting for room. **Who asked** lists the last asks and what came of
  them.

### Onboarding
For talking with a recruit; **nothing is sent for you**. Whoever whispers you is listed with their race (green for a
dwarf), under the guild your character was in: another guild's character doesn't see them, and each guild keeps its
own Discord link. **Reply** opens your chat to them; **Put in chat** types the Discord link into it, for you to send. Talking
points and notes are your own reminders. Then **Guild invite**, and an outcome: Joined (recorded by itself), Didn't
join, or Not a recruit. **History** lists the outcomes.

### Raid list
Hidden unless turned on in the options: your group as text, for the site.

**Who has HAMR?** (top of the window, or `/hamr who`) lists everyone online with HAMR and their version, and who was
heard using Overlord. Someone on an older version is marked: everyone filling raids together should update.

## Options

**Options › AddOns › HAMR** (or `/hamr options`). Just for you:

- **The window**: background, size, minimap button, lock in place, open on the last tab, show the Raid list tab,
  put the window back in the middle.
- **Raids**: invites by HAMR (untick if another addon does them); take asks from whispers, guild chat, and (for
  testing) whispers from outside the guild; untick Take asks when your raid is full; raid assist in raids you lead
  for the ranks you tick (your guild's ranks, read from the game; Herald and up until you tick); the keyword (RFD);
  raid size (40).
- **Notes**: the promotion rules, written `Rank>Next rank:CTA`, a comma between (blank puts the clan's back).

## Commands

- `/hamr`: open or close the window
- `/hamr notes`, `/hamr roster`, `/hamr raid`, `/hamr welcome`, `/hamr events`: open a tab
- `/hamr who`: everyone online with HAMR
- `/hamr done`: which events' notes were updated, and by whom
- `/hamr errors`: the game's last red error messages, and whether HAMR had just done something
- `/hamr testcap 4`: practice run, raids full at 4 until `/reload` (`/hamr testcap off`)
- `/hamr minimap`, `/hamr options`, `/hamr help`
