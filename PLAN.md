# Wait For Me: plan

Wait For Me (short name: wfm) is a WoW Forever addon for the player who has fallen behind. Two players in a group compare quests. The one who is behind gets a grouped, clickable to-do list to catch up, so quests can be shared again.

## Decisions
- **Game:** WoW Forever (`_forever_` folder, `## Interface: 16001`). Tag it for Forever on CurseForge.
- **Name:** "Wait For Me". The chat prefix is "Wait For Me:" in light blue. The slash command is `/wfm`, with `/waitforme` as a backup.
- **Author:** Savvy. The CurseForge account is `_Savvy_`.
- **Data source:** Questie, read while the game is running. Questie is a required dependency **for now**. We plan to stop relying on Questie soon. All Questie lookups will go through one file, so switching data sources later only changes that file.
- **Libraries:** For now we use the copies Questie loads (AceComm, plus LibDBIcon and LibDataBroker for the minimap button), fetched only through LibStub. When we drop Questie we'll bundle our own copies (through the packager's `.pkgmeta`). No code changes needed.
- **Read-only:** The addon never changes anything in the game. It reads quest data, sends hidden addon messages to a partner who accepted, and writes only its own saved data (`WaitForMeDB`).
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
4. Progress tracking: remember the list as it was at the compare, show "x of N done" per zone and overall, a "Compare again" button that merges new items in. Ticking off is automatic on turn-in, never by hand.
5. List window grouped by zone and dungeon, with progress bars.
6. Failed-share detection, adding prerequisite chains to the list.
7. Map: TomTom arrow if installed, otherwise our own pin; a map view showing only list quests.
8. CurseForge prep: bundled libraries, license, description.

## Later
- Replace the placeholder pocket watch minimap icon with a better look.
- Edit the chat and window messages (shorter, friendlier wording).

## Things to check in game
- Whether quests under collapsed quest log headers are counted as accepted.
- Which system message Forever shows when a quest share fails.
- Whether "Compare quests" can be added to the party portrait right-click menu safely on this client.
