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
button is off at first (turn it on in the options or with `/hamr minimap`).

At the top, beside HAMR, is **the event you're on**: the one you track, with **RFD ON** while you take asks. Click
it for the Events tab (click again to go back). Below are four tabs: **Raid**, **Events**, **Ticks** and **Recruits**.

### Events (the tab, or click the event at the top)
Shared with everyone in the guild who has HAMR.

1. **New event**: type its name, tick **CTA** or **HW** (what it's worth, shown before its name), press Create.
2. **Track my raid** on an open event (keep it on until the raid is over; to stop taking asks, use the Raid tab's
   switch; **Stop tracking** takes two clicks): everyone in your group, and whoever joins it, goes on the event's list and
   stays on it (even if they move raids to change layers). Each group you track is one of the event's **raids**.
   HAMR then opens the Raid tab, where you take asks.
3. Pick an event for its buttons along the bottom: **Who came** (everyone, raid by raid, and how many were heard
   using Overlord), **Copy for the site** (the list for the site's event page), **Add CTA ticks** (or HW),
   **End event** (or **Reopen**), and **Delete** (click twice: it's gone for everyone). Delete shows on your own
   events, and on anyone's once whoever made it has left the guild (officers on HAMR older than 0.9.2 keep their copy).
4. Ended events stay in the list under the open ones. One nobody has added ticks for says so, with an **Add ticks**
   button on its row.

Clicking the event at the top opens the Events tab; clicking it again returns to the tab you were on.

### Raid
Building raids, on the raid leader's word. Nothing happens unless you press something.

- **Your raid**: how many are in your group, of the **raid size** (type it there; 39 keeps a place for someone
  moving layers).
- **Take RFD asks**: the big switch, for the event you track. It turns green, and the tab and the top say **RFD ON**.
  Then whoever whispers you the keyword, or says it in guild chat, is queued for an invite (case and punctuation
  don't matter). It turns itself off when your raid is full, for the next officer. With no event tracked, it opens
  the Events tab instead.
- **Invite everyone (N)** queues everyone on the event who isn't in your group. **Save group**, **Convert to raid**,
  **Disband** (click twice: it saves your group first, then removes everyone and leaves), and **Auto convert to
  raid** (untick it to keep a party).
- **Invites go out by themselves**, a little apart: alone it sends 4, the party becomes a raid as soon as someone accepts
  (unless you untick Auto convert to raid), and it keeps inviting until the raid size. If the game ever refuses an
  invite from HAMR, the names wait on an **Invite** button at the bottom left instead, one click per batch. An invite
  the game never confirms is said in chat, with the name it went to.
- On the right: **Officers filling**, how full their raids are and whether they're on **your layer** (HAMR reads it
  from any NPC you target or mouse over); the last few **Asks** and what came of them (**Who asked**, at the
  bottom, has them all); and **Saved raids**, newest first: your saved groups and the tracked event's raids.
  **Re-invite (N)** invites whoever isn't in your group, skipping anyone offline. To move a raid to another layer:
  Disband, join a raid on the right layer, leave once you've moved, Re-invite.
- **Warn all raids**: type a warning in the box under Auto convert to raid and press the button (or Enter). Your
  raid gets it at once (a raid warning if you lead or have assist). Every officer tracking the same event with HAMR
  sees it on screen with **Put in chat**, which types it as `/rw` into their chat box: they press Enter to pass it
  to their raid; or they type `/rwa` alone, which says the last warning they got in their raid. Quicker still, without
  opening HAMR: type `/rwa` and the warning in chat (`/rwa Moving to Ironforge`). **Pass on warnings by itself**
  (under the box, off at first, your own choice) says them in your raid without a click, when they come from a rank
  ticked for raid assist in Raid options; anyone else's still pops up.
- **Raid options** (bottom) swaps the left side for the raid settings, while officers filling, asks and saved raids
  stay in view: raid size and keyword, take asks from whispers and guild chat, turn off taking asks when full, and
  raid assist by rank. **More options** opens HAMR's options; **Done** brings your raid back.

### Ticks
The notes, in four steps (the buttons along the top of the tab):

1. **Get ticks**: from an ended event (step 1 offers the newest one nobody has done: **Add ticks**), or paste the
   site's totals (**Copy for the addon** on the site) and press **Check**. Add ticks counts from everyone's note
   **when the event was made** (HAMR keeps a copy, shared with the other officers), +1. So it's safe to press again,
   by any officer, any time: notes already done show as done, and two officers can share the list.
2. **Paste notes**: the game doesn't let any addon save a guild note, so **you paste each note and HAMR does the
   rest**. Open the guild window beside HAMR, sorted by **Name**. HAMR shows the next note, already selected: press
   **Ctrl+C**. In the guild window, click that member, then their note, **Ctrl+V**, **Enter**. HAMR sees the change,
   turns the row green and selects the next one by itself (**Next** moves on straight away). The step's button
   counts what's left. With **Guildy**, **Find in Guildy** (with the guild window open) goes back to Guildy's member
   list if a member's page is open, switches to its Members tab and puts their name in the search: click them there,
   then the note. Without Guildy (and on retail, where Guildy doesn't run) the button is greyed out. (Find is new: if
   the game ever refuses to save a note after using it, `/reload` and tell us.)
3. **Promotions**: who has the CTA count for the next rank: Beardling to Hammer at 5, Hammer to Veteran at 15
   (change the rules in the options). After Add ticks, the list's last row counts them with the new numbers.
   Nobody is promoted for you.
4. **Send to the site**: **Copy guild notes** (every note with CTA or HW in it, for **Compare with the game** on the
   site's Tallies page: the notes are the record) and **Copy raid list** (your group now). An event's list of who
   came is **Copy for the site** on the Events tab.

Only the numbers after `CTA:` and `HW:` change. HAMR flags what needs a look instead of changing it: a note with no
CTA/HW count or an alt's note (add the tick to their main), names no longer in the guild, a note saved with the wrong
numbers. An empty note is a new member's and gets `Main CTA:1`. Your place is kept through a `/reload`.

### Recruits
For talking with a recruit; **nothing is sent for you**. Whoever whispers you is listed with their race (green for a
dwarf), under the guild your character was in: another guild's character doesn't see them, and each guild keeps its
own Discord link. The tab counts the recruits waiting. **Reply** opens your chat to them; **Put Discord link in
chat** types the link into it, for you to send; **Guild invite**. Talking points and notes are your own reminders.
Then **How did it go?**: Joined is recorded by itself, or press Didn't join or Not a recruit. **History** lists the
outcomes.

**Who has HAMR?** (top right, or `/hamr who`) lists everyone online with HAMR and their version, and who was heard
using Overlord. Someone on an older version is marked: everyone filling raids together should update.

## Options

**Options › AddOns › HAMR** (or `/hamr options`). Just for you:

- **The window**: background, size, minimap button, lock in place, open on the last tab, put the window back in
  the middle.
- **Raids**: invites by HAMR (untick if another addon does them); take asks from whispers, guild chat, and (for
  testing) whispers from outside the guild; turn off taking asks when your raid is full; raid assist in raids you lead
  for the ranks you tick (your guild's ranks, read from the game; Herald and up until you tick); the keyword (RFD);
  raid size (40).
- **Notes**: the promotion rules, written `Rank>Next rank:CTA`, a comma between (blank puts the clan's back).

## Commands

- `/hamr`: open or close the window
- `/hamr events`: Events; `/hamr notes`: Ticks; `/hamr recruits`: Recruits
- `/hamr roster`, `/hamr raid`: the guild notes or your raid list, as text for the site
- `/hamr who`: everyone online with HAMR
- `/hamr done`: which events' notes were updated, and by whom
- `/hamr errors`: the game's last red error messages, and whether HAMR had just done something
- `/rwa <message>`: Warn all raids (your raid, and every officer tracking your event); `/rwa` alone passes on
  the last warning you got, in your raid
- `/hamr testcap 4`: practice run, raids full at 4 until `/reload` (`/hamr testcap off`)
- `/hamr minimap`, `/hamr options`, `/hamr help`
