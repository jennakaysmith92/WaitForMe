# Wait For Me: plan

Wait For Me (short name: wfm) is a WoW Forever addon for the player who has fallen behind. Two players in a group compare quests. The one who is behind gets a grouped, clickable to-do list to catch up, so quests can be shared again.

## Decisions
- **Game:** WoW Forever (`_forever_` folder, `## Interface: 16001`). Tag it for Forever on CurseForge.
- **Name:** "Wait For Me". The chat prefix is "Wait For Me:" in light blue. The slash command is `/wfm`, with `/waitforme` as a backup.
- **Author:** Savvy. The CurseForge account is `_Savvy_`.
- **Data source:** Questie, read while the game is running. Questie is a required dependency **for now**. We plan to stop relying on Questie soon. All Questie lookups will go through one file, so switching data sources later only changes that file.
- **Libraries:** For now we use the copies Questie loads (AceComm, plus LibDBIcon and LibDataBroker for the minimap button), fetched only through LibStub. When we drop Questie we'll bundle our own copies (through the packager's `.pkgmeta`). No code changes needed.
- **Read-only, except when you click:** The addon reads quest data, sends hidden addon messages to a partner who accepted, and writes only its own saved data (`WaitForMeDB`). The one game action it takes is sharing a quest, and only when you click its Share button (the same thing as the quest log's Share button).
- **No commands needed:** Everything should be reachable from a minimap button and windows. Slash commands are only a backup.
- **Visible waiting:** Show a countdown while waiting for the partner, and a progress bar while lists send.

## What the compare shows
- Only quests at least one player has completed or accepted. Quests neither of you has touched are left out.
- Each quest shows both players' status: completed, accepted or not yet.
- By default it shows only differences, with a toggle to show matching quests.
- When a share fails because of missing prerequisites, that chain is added to the to-do list, merging with any existing list.
- The list is grouped by zone and by dungeon (e.g. Ragefire Chasm).

## Steps
1. **Done.** Handshake and quest list exchange (`Comm.lua`). Tested solo: the request times out cleanly with no partner. Not yet tested with two players.
2. **Done (solo).** Not yet tested with two players. Minimap button (`UI.lua`), small window with a button per party member (or "Compare with my target" in a raid), countdown and progress bar, and a countdown on the accept popup. `/wfm` now opens the window; the count moved to `/wfm count`.
3. **Built, testing.** Tabs across the top: "Compare", then one per partner. Each partner tab has "You need" and "They need" lists, grouped by zone (dungeons after zones), with hidden quests and quests your race or class can't do left out. Quest info comes from `QuestData.lua`, the only file that reads Questie's data. Your side is read live, so turned-in quests drop off by themselves.
   **3a, built, testing:** "My catch-up list" with level range boxes, Filters panel, Hide on zone headings, chain steps and prerequisite notes (`ListPage.lua`). **3b, built, testing:** a "Share with [them]" section at the top of their tab: quests in your log they haven't done or taken, each with ✓ can share / ✗ reason (can't be shared, race or class, missing prerequisite, level, not in your group) and a Share button. When they accept, the game's "has accepted your quest" message takes it off the list.

   **Feedback from the first test (2026-12-12):**
   - **Partner tab = two lists:** "My catch-up list" (the main one) and "Share with [them]": only quests in *your* log that they haven't done.
   - **Shareable marker** on each quest in your log: can it be shared, and can they accept it (prerequisites from their completed list, level, race/class)? Plus a **Share button** right in the list.
   - **Chains:** steps with the same name are numbered (step 1, step 2...), following the prerequisites. When a quest has a clear prerequisite you haven't done, say which one.
   - **Level range** at the top: two editable boxes, by default from 6 below your level up to the highest level you could normally pick up. You can type any number (e.g. 2). It replaces a separate "hide grey quests" option.
   - **Filters:** by type (zones, dungeons, professions, class, events and special including Camping, PvP), with professions off by default. A hide button on each zone heading. Keep settings few and obvious.
4. **"My list" tab** (decided 2026-12-12): one saved list built two ways, both at once:
   - an **"Add to my list"** button on each person's tab adds everything from that person;
   - a small **"+"** on any quest pins just that quest.
   When a quest comes from more than one person, it shows all of them ("from Divinley, Bob"). Progress: "x of N done" per zone and overall, a "Compare again" button that merges new items in. Ticking off is automatic on turn-in, never by hand.
5. List window grouped by zone and dungeon, with progress bars.
6. Failed-share detection, adding prerequisite chains to the list.
7. Map: TomTom arrow if installed, otherwise our own pin; a map view showing only list quests.
   **Started 2026-12-12:** each quest row has a **Go** button (only with TomTom) that points the arrow at the quest giver, your next objective, or the turn-in, whichever you need. An **Info** button opens Questie's details for the quest, for now; later we'll show the info in our own window. A **search box** narrows the lists by quest or zone name.
8. CurseForge prep: bundled libraries, license, description.

## Next: our own quest data and Info window (target v0.2.0)
Decided 2026-12-13. License is now GPLv3 so we can ship Questie's quest data, with a clear credit in the README. We use their data, not their look or code.
1. ~~License (LICENSE.md, GPLv3) and README credits.~~ Done.
2. ~~Bundle our own copies of the libraries~~ Done 2026-12-13, in Libs/ with Libs/README.md (LibStub, CallbackHandler, AceComm, ChatThrottleLib, LibDataBroker, LibDBIcon).
3. **Done 2026-12-13** (Data\GameData.lua: 5062 quests from Questie 12.20.0 / QuestieDB 1.1.14; QuestData.lua reads only our data; Go uses our coordinates; Questie is now an optional dependency). Data: a developer-only export command (needs Questie installed) saves the fields we use; a script turns that into our data file, stamped with the Questie version. QuestData.lua switches to it. Refresh only when Questie's data changes.
4. **Built 2026-12-13 (InfoPanel.lua), testing.** Also shows the quest's items in your bags and live progress. Info window, on the right side (shares the spot with Filters). Always ours, never Questie's. Shows: pick up, what to do and where, turn in (each with Go), requirements, rewards (reputation from the data; items/gold/XP from the game when the quest is in your log), and the quest chain.
5. Release v0.2.0: Questie no longer required.

## Next: icons, My list, to-dos (decided 2026-12-15)
Versions: we keep the v2.x.x numbering (v2.0.0 and v2.1.0 are out). New features bump the middle number (v2.2.0), fixes the last (v2.2.1).
1. **Built 2026-12-15, testing.** **Status icons and clickable prerequisites.** Each quest shows a small game icon per person, with the name beside it, instead of two lines of text. Hovering an icon explains it; a "?" at the top of the list explains them all.
   - Green check: completed ("Divinley has completed this quest and turned it in.")
   - Yellow ?: ready to turn in ("Savvy has finished the objectives. Turn it in to Thrall in Orgrimmar.")
   - Scroll: in their log, not finished.
   - Yellow !: not taken yet and can pick it up ("Savvy can pick this up from Thrall in Orgrimmar.")
   - Grey !: not taken yet and can't pick it up yet, with the reason ("needs Unending Torment step 1 first").
   Notes like "needs step 1 first" get a small magnifying glass at the end: hover it to see the quest, click it to open that quest in the Info window (with Go), so you never need Questie to find it. Tested and liked 2026-12-15.
   **Feedback round 2 (2026-12-15), built, testing:** the note text itself is plain (only the glass is clickable). Level numbers are colored, in the list and the Info window: red = you can't take it yet, yellow = above your level, green = your level down to 6 below, grey = 7+ below ("low level"); the legend explains them. Info window: "Your progress" only for quests really in your log; "What to do" shows counts, e.g. "Collect: Razormane Backstabber (1)", when the game knows them (our data has no counts); header reads "Level 24 quest · from level 17" and "Zone: The Barrens".
   **Wording (2026-12-15):** reasons always say who: "You need Gann's Reclamation first." / "Divinley needs ... first." If that quest is already in their log, a second sentence: "It's in your log, ready to turn in." / "It's in your log, not finished yet." "Leads to ..." notes get the magnifying glass too. The hover on their scroll only says "Ask them to share it" when you could accept it; otherwise "They can't share it with you yet." plus your reason.
   Level colors: rules to be revisited after research on when quest XP drops (Classic: full XP to 5 below, then 80/60/40/20/10%).
2. **Built 2026-12-15, testing.** (MyList.lua keeps the list, MyListPage.lua draws the tab.) Saved **per character** (name and realm), decided 2026-12-15. "Earlier quests" means every prerequisite you still need, not only same-name chain steps; they're marked "Needed first for ...". Done quests stay on the list greyed out until "Clear done"; "Clear all" needs a second click. Chat says "Done: X (4 of 12 on My list)" on turn-in. The tab reads "My list (9)" for quests left. "Add all I'm missing" sits on the Quest list heading and adds what's shown (levels, filters, search) that the partner has done or has and you haven't taken. Hidden quests are per character and listed under "Hidden quests" at the bottom of a partner's list, each with Unhide.
   **Feedback round 1 (2026-12-15), built, testing:** right-click menus liked. "Add all" is now per zone ("Add all missing in The Barrens (24)" on each zone heading; the count is quests not yet on My list, "All on My list" once they are) plus a big "Add all I'm missing (57)" at the very top of the partner tab. My list rows: your status icon left of the name; a line with everyone in your group and their icon **right now**; then "Can pick it up · zone · from ...", your objectives live from the quest log when you've started it, and what to do next.
   **Live updates (Comm.lua, "UPD" message):** after a compare, the two addons keep each other current while grouped: every pick-up, objective finish or turn-in sends your log plus new turn-ins; regrouping or logging in sends what you turned in since the compare (turn-in times saved in WaitForMeDB.turnIns). Only to people you've compared with, only while grouped. Partner tabs update live too. Group members you've never compared with show a grey "?" (or the scroll if the game says the quest is in their log). Both players need this version for live updates; compare protocol unchanged ("3").
   **Feedback round 2 (2026-12-15), built, testing:** "Find any quest" search on My list (every quest your race and class can do, not just a partner's missing ones; Add / On list / Done, plus Info). Group line labelled "Party Members' Status:" in the accent color (game fonts have no bold; emoji don't render, so the game's own icons are used). Priorities High / Normal / Low (set by right-click; High orange and Low grey tags, Normal untagged), "Show" filter chips with counts, saved per character. Drag a quest (grip on the left) to reorder, with a drop line and auto-scroll at the edges; the up/down arrows were removed in favour of dragging (Move to top/bottom stay in the right-click menu).
   **My list tab.** Nothing goes on it by itself; you add things: a "+" to the left of a quest, and an "Add all quests I'm missing" button on a partner's tab. Earlier chain steps a quest needs come along with it. Remove, up/down arrows to put it in order, "x of N done", and quests tick off on turn-in. Right-click a quest for a small menu (Add to my list, Hide, Info).
   - **Hide** takes a quest off the compare lists, search and "Add all" (a "N hidden, show" line brings them back). **Remove** takes it off My list.
3. **Built 2026-12-15 (ToDoEditor.lua), testing.** "New to-do" on My list opens a form beside the window: a name, an optional goal (level, items in bags, or skill rank, checked live; "Goal reached" in chat), and up to 12 steps ticked by clicking their box. With no goal and no steps it gets one tick box. Priorities are now colored flags (click to change), with a "Hide flags" button for the column. 2026-12-17: quests you turn in now come off My list by themselves (based only on you); "Clear done" is for finished to-dos. Search boxes (My list and partner tabs) have an × to clear them. (Editable priority names were tried and dropped: not wanted.) "New to-do" renamed "+ Add your own" (clearer). Skill goals now check both GetProfessions and the Skills tab, with /wfm skills to see what the game reports; "+ Add a step" under each task; Delete (two clicks) in the edit form. To decide: what happens to finished tasks (her idea: a Completed area kept a few days, then deleted). **Custom to-dos and quest search** (works solo, no partner needed). A to-do is a task with sub-tasks, e.g. "Leatherworking to 125" with "Farm Thick Leather" and "Craft 20 Heavy Armor Kits" under it. Sub-tasks you tick off yourself (the one exception to "never by hand"); goals the game can check tick off by themselves: profession skill, items in your bags, character level. Quest search: find any quest and add it to My list.
4. Later:
   - **Dungeon helper.** On entering a dungeon, share its quests with the group (only the sharer needs Wait For Me; must test the client allows sharing without a click; a second exception to "share only on click"; a setting). If nobody has a quest, say who hasn't done it and where to get it (only works for players who have Wait For Me). By default show it only to you or whisper; posting in party chat is a setting, and only one copy of the addon in the group posts.
   - A small on-screen box showing your top one or two My list items.

## Later
- Appearance options (the flat look from `Skin.lua` came first, 2026-12-12): let players pick the accent color, background opacity, and whether to follow EllesmereUI's accent. All colors are already in `Skin.colors`.
- Level range settings: let players choose and save how many levels below and above their own level the list covers (e.g. 3 below to 8 above), so the range keeps following them as they level. Today the boxes save fixed numbers, and the default is 6 below to 5 above.
- ~~Replace the placeholder pocket watch minimap icon.~~ Done 2026-12-12: her waving-hand icon, `Media/WaitForMe_icon.tga` (large PNG beside it for the README).
- Edit the chat and window messages (shorter, friendlier wording).

## Things to check in game
- Whether quests under collapsed quest log headers are counted as accepted.
- Which system message Forever shows when a quest share fails.
- Whether "Compare quests" can be added to the party portrait right-click menu safely on this client.
