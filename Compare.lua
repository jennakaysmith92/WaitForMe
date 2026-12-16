-- Wait For Me: working out which quests you need, and the settings that filter them.
--
-- A saved compare holds both players' quest IDs as they were when you compared.
-- Your own side is always read fresh from the game, so when you turn in a quest
-- it drops off your list by itself. Their side is the snapshot from the compare;
-- comparing again updates it.

local addonName, ns = ...

local Compare = {}
ns.Compare = Compare

-- The kinds of quest you can switch on and off in Filters, in the order shown.
Compare.KINDS = {
    { key = "zone", label = "Zone quests" },
    { key = "dungeon", label = "Dungeons" },
    { key = "class", label = "Class quests" },
    { key = "profession", label = "Professions" },
    { key = "special", label = "Events and special (incl. Camping)" },
    { key = "pvp", label = "PvP" },
}
-- Professions start switched off; everything else starts on.
local KIND_DEFAULTS = { profession = false }

-- Order of groups in the list: zones first, then dungeons, and so on.
local KIND_ORDER = { zone = 1, dungeon = 2, class = 3, profession = 4, special = 5, pvp = 6 }

-- The default level range: from this many below your level...
local LEVELS_BELOW = 6
-- ...up to this many above (about the highest you can usually pick up).
local LEVELS_ABOVE = 5

---------------------------------------------------------------------------
-- Settings (saved per character, since each character has its own level)
---------------------------------------------------------------------------

-- Returns this character's filter settings, creating them the first time.
--   minLevel, maxLevel - typed by the player, or nil to follow your level
--   kinds        - [kind] = false for kinds switched off
--   hiddenGroups - [zone name] = true for zones hidden with their Hide button
--   closedChains - [chain key] = true for chains you've closed (chains start open)
--   hiddenQuests - [quest ID] = true for quests you've hidden from the lists
function Compare.GetSettings()
    WaitForMeDB.settings = WaitForMeDB.settings or {}
    local me = UnitName("player")
    local settings = WaitForMeDB.settings[me]
    if not settings then
        settings = { kinds = {}, hiddenGroups = {} }
        for kind, on in pairs(KIND_DEFAULTS) do
            settings.kinds[kind] = on
        end
        WaitForMeDB.settings[me] = settings
    end
    -- Added after the first saves, so older settings may not have it yet.
    settings.closedChains = settings.closedChains or {}
    settings.hiddenQuests = settings.hiddenQuests or {}
    settings.openChains = nil -- from a test version where chains started closed
    return settings
end

-- Returns the level range to show: what you typed, or the default for your level.
function Compare.GetLevelRange()
    local settings = Compare.GetSettings()
    local level = UnitLevel("player") or 1
    local min = settings.minLevel or math.max(1, level - LEVELS_BELOW)
    local max = settings.maxLevel or (level + LEVELS_ABOVE)
    return min, max
end

-- How many levels below yours a quest is still worth doing; lower is grey.
local LOW_LEVEL_GAP = 7

-- The color for a quest's level number, from where your level stands:
--   "red"    - you can't take it yet (below its required level)
--   "yellow" - it's above your level
--   "green"  - your level, down to 6 below
--   "grey"   - 7 or more below your level: a low level quest
-- Returns the color name and its text color code. nil for an unknown level.
local LEVEL_COLORS = {
    red = "|cffff3333", yellow = "|cffffd100", green = "|cff40d040", grey = "|cff9d9d9d",
}
function Compare.LevelColor(level, requiredLevel)
    if not level or level <= 0 then
        return nil
    end
    local myLevel = UnitLevel("player") or 1
    local color
    if requiredLevel and requiredLevel > 0 and myLevel < requiredLevel then
        color = "red"
    elseif level > myLevel then
        color = "yellow"
    elseif level > myLevel - LOW_LEVEL_GAP then
        color = "green"
    else
        color = "grey"
    end
    return color, LEVEL_COLORS[color]
end

function Compare.IsKindShown(kind)
    return Compare.GetSettings().kinds[kind] ~= false
end

-- Hidden quests stay off the compare lists, their search and "Add all".
function Compare.IsHidden(id)
    return Compare.GetSettings().hiddenQuests[id] == true
end

function Compare.SetHidden(id, hidden)
    Compare.GetSettings().hiddenQuests[id] = hidden or nil
end

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

-- { 12, 15 } -> { [12] = true, [15] = true }, so "is this quest in the list?" is quick.
local function ToSet(list)
    local set = {}
    for _, id in ipairs(list or {}) do
        set[id] = true
    end
    return set
end

-- True if a player of this race or class may do a quest with this mask.
-- The game numbers races and classes from 1; each one is a bit in the mask
-- (race 1 is bit 1, race 2 is bit 2, ...). No mask, or 0, means anyone.
local function Allows(mask, id)
    if not mask or mask == 0 or not id then
        return true
    end
    local bit = 2 ^ (id - 1)
    return (mask % (bit * 2)) >= bit
end

-- Returns the first prerequisite of `quest` that isn't in `done`, or nil if
-- it's ready to pick up. preGroup quests are all needed; from preSingle, any one.
local function MissingPrerequisite(quest, done)
    for _, id in ipairs(quest.preGroup) do
        if not done[id] then
            return id
        end
    end
    if #quest.preSingle > 0 then
        for _, id in ipairs(quest.preSingle) do
            if done[id] then
                return nil
            end
        end
        return quest.preSingle[1]
    end
    return nil
end

-- How many earlier steps with the same name come before this quest, following
-- its prerequisites. "Unending Torment" step 3 has two before it, so this is 2.
local chainDepthCache = {}
local function ChainDepth(id, name, visiting)
    if chainDepthCache[id] then
        return chainDepthCache[id]
    end
    visiting = visiting or {}
    if visiting[id] then
        return 0 -- the data loops back on itself; stop here
    end
    visiting[id] = true

    local depth = 0
    local quest = ns.QuestData.Get(id)
    if quest then
        for _, list in ipairs({ quest.preGroup, quest.preSingle }) do
            for _, before in ipairs(list) do
                if ns.QuestData.GetName(before) == name then
                    depth = math.max(depth, 1 + ChainDepth(before, name, visiting))
                end
            end
        end
    end
    chainDepthCache[id] = depth
    return depth
end

-- Adds "(step 2)" to quests that are steps of a same-name chain, and keeps each
-- chain together under one zone: the zone of the first step you still need.
-- A step given somewhere else gets a note saying where.
-- Quests only count as a chain when the prerequisites link them; two unrelated
-- quests that happen to share a name are left alone. Linked steps that could be
-- done in any order are marked "(any order)" instead of numbered.
local function NumberChainSteps(entries)
    local byName = {}
    for _, entry in ipairs(entries) do
        local name = entry.quest.name
        byName[name] = byName[name] or {}
        table.insert(byName[name], entry)
        entry.depth = ChainDepth(entry.quest.id, name)
        entry.home = entry.quest.group
    end
    for _, sameName in pairs(byName) do
        local depthCount, linked, first = {}, false, nil
        for _, entry in ipairs(sameName) do
            depthCount[entry.depth] = (depthCount[entry.depth] or 0) + 1
            if entry.depth > 0 then
                linked = true
            end
            if not first or entry.depth < first.depth then
                first = entry
            end
        end
        if linked then
            local inOrder = true
            for _, entry in ipairs(sameName) do
                if depthCount[entry.depth] > 1 then
                    entry.step = "any order"
                    inOrder = false
                else
                    entry.step = "step " .. (entry.depth + 1)
                end
            end
            -- A proper chain stays together under its first step's zone.
            if inOrder then
                for _, entry in ipairs(sameName) do
                    if entry.quest.group ~= first.quest.group then
                        entry.home = first.quest.group
                        entry.homeKind = first.quest.kind
                        table.insert(entry.notes, 1, "Given in " .. entry.quest.group .. ".")
                    end
                end
            end
        end
    end
end

-- Returns the same-name quests that come right before this one (its earlier
-- steps in a chain), from its prerequisites.
local function EarlierSteps(id, name)
    local steps = {}
    local quest = ns.QuestData.Get(id)
    if quest then
        for _, list in ipairs({ quest.preGroup, quest.preSingle }) do
            for _, before in ipairs(list) do
                if ns.QuestData.GetName(before) == name then
                    table.insert(steps, before)
                end
            end
        end
    end
    return steps
end

-- Walks back from a chain step to the earliest step in a row that isn't in `done`.
-- For step 3 when you've done only step 1, this returns step 2.
local function EarliestUndoneStep(id, name, done)
    local current = id
    for _ = 1, 50 do -- a chain is never this long; stops runaway data
        local earlier
        for _, before in ipairs(EarlierSteps(current, name)) do
            if not done[before] then
                earlier = before
                break
            end
        end
        if not earlier then
            break
        end
        current = earlier
    end
    return current
end

-- Who a reason is about. who is { isMe = true } for you, or { name = "Divinley" }.
--   "You need" / "Divinley needs"
local function Needs(who)
    return who.isMe and "You need" or (who.name .. " needs")
end
--   "your" / "Divinley's"
local function Whose(who)
    return who.isMe and "your" or (who.name .. "'s")
end

-- Says which earlier quest someone still needs, as whole sentences:
--   "You need The Barrens Oases first."
--   "Divinley needs Unending Torment steps 1-3 first."
-- If that quest is already in their log, a second sentence says how far along:
--   "You need Gann's Reclamation first. It's in your log, ready to turn in."
--   "You need Weapons of Choice first. It's in your log, not finished yet."
-- Also returns the quest to open in the Info window to go get it: the missing
-- quest, or for a chain the earliest step not done yet.
local function PrerequisiteNote(quest, missingID, done, log, ready, who)
    local name = ns.QuestData.GetName(missingID)
    if not name then
        return Needs(who) .. " an earlier quest first.", nil
    end
    local what, openID = name, missingID
    if name == quest.name then
        -- An earlier step of the same chain: say every step still needed,
        -- e.g. "steps 1-3", not just the one right before.
        local earliest = EarliestUndoneStep(missingID, name, done)
        local last = ChainDepth(missingID, name) + 1
        local first = ChainDepth(earliest, name) + 1
        if first < last then
            what = ("%s steps %d-%d"):format(name, first, last)
        else
            what = ("%s step %d"):format(name, last)
        end
        openID = earliest
    end
    local text = ("%s %s first."):format(Needs(who), what)
    -- The quest to do next is the one we'd open; is it already in their log?
    if ready and ready[openID] then
        text = text .. (" It's in %s log, ready to turn in."):format(Whose(who))
    elseif log and log[openID] then
        text = text .. (" It's in %s log, not finished yet."):format(Whose(who))
    end
    return text, openID
end

-- Where one person stands on a quest:
--   { state, reason, reasonID }
-- state is "done", "ready" (objectives finished, not turned in), "log" (taken,
-- not finished), "available" (not taken, can pick it up) or "blocked" (not
-- taken, can't pick it up yet). For "blocked", reason says why in whole
-- sentences ("You need Gann's Reclamation first."), and reasonID is the quest
-- to go get first, if that's the reason.
-- who is { isMe = true } or { name = "Divinley" } (see Needs).
-- level, race and class may be nil when we don't know them; they're skipped.
local function Standing(quest, done, log, ready, who, level, race, class)
    local id = quest.id
    if done[id] then
        return { state = "done" }
    elseif ready[id] then
        return { state = "ready" }
    elseif log[id] then
        return { state = "log" }
    end
    if not (Allows(quest.races, race) and Allows(quest.classes, class)) then
        local whose = Whose(who)
        return { state = "blocked",
                 reason = whose:sub(1, 1):upper() .. whose:sub(2) .. " race or class can't take it." }
    end
    local missing = MissingPrerequisite(quest, done)
    if missing then
        local reason, reasonID = PrerequisiteNote(quest, missing, done, log, ready, who)
        return { state = "blocked", reason = reason, reasonID = reasonID }
    end
    if quest.requiredLevel and level and level > 0 and level < quest.requiredLevel then
        return { state = "blocked",
                 reason = ("%s to be level %d."):format(Needs(who), quest.requiredLevel) }
    end
    return { state = "available" }
end

-- Your own quests, read fresh from the game, as quick lookups:
--   { done = set, log = set, ready = set }
function Compare.MyQuestSets()
    local logList, readyList = ns.GetAcceptedQuestIDs()
    return { done = ToSet(ns.GetCompletedQuestIDs()), log = ToSet(logList), ready = ToSet(readyList) }
end

-- True if your race and class may do this quest.
function Compare.CanIDo(quest)
    local _, _, race = UnitRace("player")
    local _, _, class = UnitClass("player")
    return Allows(quest.races, race) and Allows(quest.classes, class)
end

-- Where you stand on a quest (see Standing), from Compare.MyQuestSets().
function Compare.MyStanding(quest, sets)
    local _, _, race = UnitRace("player")
    local _, _, class = UnitClass("player")
    return Standing(quest, sets.done, sets.log, sets.ready, { isMe = true }, UnitLevel("player"),
        race, class)
end

-- A partner's quests from your saved compare with them (kept current by live
-- updates while you're grouped), as quick lookups like MyQuestSets, plus what
-- Standing needs to know about them. nil if you haven't compared with them.
function Compare.PartnerSets(partner)
    local saved = Compare.GetSaved(partner)
    if not saved then
        return nil
    end
    local unit = ns.FindGroupUnit(partner)
    return {
        done = ToSet(saved.theirs.completed),
        log = ToSet(saved.theirs.accepted),
        ready = ToSet(saved.theirs.ready),
        name = partner,
        level = (unit and UnitLevel(unit)) or saved.level,
        race = saved.race,
        class = saved.class,
    }
end

-- Where a partner stands on a quest, from Compare.PartnerSets(partner).
function Compare.PartnerStanding(quest, sets)
    return Standing(quest, sets.done, sets.log, sets.ready, { name = sets.name }, sets.level,
        sets.race, sets.class)
end

-- Every quest you still need to finish before you can pick up quest `id`,
-- earliest first, so they read in the order you'd do them. Follows the
-- prerequisites all the way back. When any one of several quests will do, it
-- picks the first one your race and class can take. `id` itself isn't included.
function Compare.NeededFirst(id, done)
    local _, _, myRace = UnitRace("player")
    local _, _, myClass = UnitClass("player")
    local list, visited, listed = {}, {}, {}

    local function Walk(questID, depth)
        if depth > 50 or visited[questID] then
            return -- a chain is never this long; stops data that loops
        end
        visited[questID] = true
        local quest = ns.QuestData.Get(questID)
        if not quest then
            return
        end
        local needed = {}
        for _, before in ipairs(quest.preGroup) do
            if not done[before] then
                table.insert(needed, before)
            end
        end
        -- Any one of preSingle will do; nothing is needed if one is done already.
        local anyDone, pick = false, nil
        for _, before in ipairs(quest.preSingle) do
            if done[before] then
                anyDone = true
            end
            local option = ns.QuestData.Get(before)
            if not pick and option and Allows(option.races, myRace) and Allows(option.classes, myClass) then
                pick = before
            end
        end
        if #quest.preSingle > 0 and not anyDone then
            table.insert(needed, pick or quest.preSingle[1])
        end
        for _, before in ipairs(needed) do
            Walk(before, depth + 1)
            if not listed[before] then
                listed[before] = true
                table.insert(list, before)
            end
        end
    end

    Walk(id, 0)
    return list
end

-- Puts the steps of each chain under one line, so a group's list holds plain
-- quests and chains. A chain with only one step left is shown as a plain quest.
-- Sorted lowest level first, then by name; a chain's steps go in step order.
local function GatherChains(group)
    local items, chains = {}, {}
    for _, entry in ipairs(group.quests) do
        local name = entry.quest.name
        if entry.step then
            local chain = chains[name]
            if not chain then
                chain = { isChain = true, name = name, key = group.name .. "|" .. name, steps = {} }
                chains[name] = chain
                table.insert(items, chain)
            end
            table.insert(chain.steps, entry)
        else
            table.insert(items, entry)
        end
    end

    for i, item in ipairs(items) do
        if item.isChain then
            table.sort(item.steps, function(a, b)
                return a.depth < b.depth
            end)
            if #item.steps == 1 then
                items[i] = item.steps[1]
            else
                item.level = item.steps[1].quest.level or 0
                item.maxLevel = item.level
                for _, step in ipairs(item.steps) do
                    item.level = math.min(item.level, step.quest.level or 0)
                    item.maxLevel = math.max(item.maxLevel, step.quest.level or 0)
                end
            end
        end
    end

    local function Level(item)
        return item.isChain and item.level or (item.quest.level or 0)
    end
    local function Name(item)
        return item.isChain and item.name or item.quest.name
    end
    table.sort(items, function(a, b)
        if Level(a) ~= Level(b) then
            return Level(a) < Level(b)
        end
        if Name(a) ~= Name(b) then
            return Name(a) < Name(b)
        end
        return (a.depth or 0) < (b.depth or 0)
    end)
    return items
end

---------------------------------------------------------------------------
-- Building the share list
---------------------------------------------------------------------------

-- Quests in your log that the partner hasn't done and doesn't have, and
-- whether you can share each one with them right now. Returns a list of
--   { quest, id, name, canShare, reason }
-- where reason says why not, e.g. "they need The Barrens Oases first".
function Compare.BuildShare(partner)
    local saved = Compare.GetSaved(partner)
    if not saved then
        return {}
    end
    local theirDone = ToSet(saved.theirs.completed)
    local theirLog = ToSet(saved.theirs.accepted)
    local unit = ns.FindGroupUnit(partner)
    local theirLevel = unit and UnitLevel(unit)

    local list = {}
    for _, id in ipairs((ns.GetAcceptedQuestIDs())) do
        if not theirDone[id] and not theirLog[id] then
            local quest = ns.QuestData.Get(id)
            local name = (quest and quest.name) or ns.QuestData.GetName(id) or ("Quest " .. id)
            local item = { quest = quest, id = id, name = name, level = quest and quest.level }
            local missing = quest and MissingPrerequisite(quest, theirDone)

            if not ns.IsQuestShareable(id) then
                item.reason = "this quest can't be shared"
            elseif quest and not (Allows(quest.races, saved.race) and Allows(quest.classes, saved.class)) then
                item.reason = "their race or class can't take it"
            elseif missing then
                local missingName = ns.QuestData.GetName(missing)
                if missingName == name then
                    item.reason = ("they need %s step %d first"):format(name, ChainDepth(missing, name) + 1)
                else
                    item.reason = ("they need %s first"):format(missingName or "an earlier quest")
                end
            elseif quest and quest.requiredLevel and theirLevel and theirLevel < quest.requiredLevel then
                item.reason = ("they need to be level %d"):format(quest.requiredLevel)
            elseif not unit then
                item.reason = "invite them to your group to share"
            else
                item.canShare = true
            end
            table.insert(list, item)
        end
    end

    -- Ones you can share first, then lowest level first.
    table.sort(list, function(a, b)
        if (a.canShare or false) ~= (b.canShare or false) then
            return a.canShare or false
        end
        if (a.level or 0) ~= (b.level or 0) then
            return (a.level or 0) < (b.level or 0)
        end
        return a.name < b.name
    end)
    return list
end

---------------------------------------------------------------------------
-- Building the catch-up list
---------------------------------------------------------------------------

-- Returns the saved compare with `partner` for this character, or nil.
function Compare.GetSaved(partner)
    local mine = WaitForMeDB.compares[UnitName("player")]
    return mine and mine[partner]
end

-- Deletes the saved compare with `partner` for this character.
function Compare.Forget(partner)
    local mine = WaitForMeDB.compares[UnitName("player")]
    if mine then
        mine[partner] = nil
    end
end

-- Returns the names of everyone this character has compared with, A to Z.
function Compare.GetPartners()
    local names = {}
    for name in pairs(WaitForMeDB.compares[UnitName("player")] or {}) do
        names[#names + 1] = name
    end
    table.sort(names)
    return names
end

-- Builds the quest list for a saved compare, after your filters:
--   - quests the partner has done or has in their log that you haven't completed
--   - quests in your log that the partner hasn't done or taken
--   - earlier steps of any chain that shows, so a chain isn't cut in half
-- A chain's last step notes the quest it leads to, if neither of you has it.
-- Returns nil if there's no saved compare with them. Otherwise:
--   partner, time, me
--   myClassFile, theirClassFile - e.g. "DRUID", for class colors (theirs may be nil)
--   groups   - { name, kind, count, items }, in display order. Each item is either
--              a quest entry { quest, step, mine, theirs, done, notes }, or a chain
--              { isChain, name, key, level, maxLevel, steps = { entries } }
--   count    - quests in the list
--   unknown  - left out: hidden markers, or quests our data doesn't know
--   cantDo   - left out: your race or class can't do them
--   filtered - left out by your level range, kinds or hidden zones
--   hidden   - quests you hid (their quest info), lowest level first
function Compare.Build(partner)
    local saved = Compare.GetSaved(partner)
    if not saved then
        return nil
    end

    local myDone = ToSet(ns.GetCompletedQuestIDs())
    local myLogList, myReadyList = ns.GetAcceptedQuestIDs()
    local myLog, myReady = ToSet(myLogList), ToSet(myReadyList)
    local theirDone = ToSet(saved.theirs.completed)
    local theirLog = ToSet(saved.theirs.accepted)
    local theirReady = ToSet(saved.theirs.ready) -- older saves don't have this
    local _, _, myRace = UnitRace("player")
    local _, _, myClass = UnitClass("player")
    -- Their level: live if they're in your group, otherwise from the compare.
    local unit = ns.FindGroupUnit(partner)
    local theirLevel = (unit and UnitLevel(unit)) or saved.level

    local settings = Compare.GetSettings()
    local minLevel, maxLevel = Compare.GetLevelRange()

    -- Class names like "DRUID" and "PALADIN", for coloring names in the list.
    local _, myClassFile = UnitClass("player")
    local theirClassFile = saved.class and GetClassInfo and select(2, GetClassInfo(saved.class))

    local result = { partner = partner, time = saved.time, groups = {},
                     me = UnitName("player"), myClassFile = myClassFile, theirClassFile = theirClassFile,
                     count = 0, unknown = 0, cantDo = 0, filtered = 0, hidden = {} }
    local entries, byGroup = {}, {}
    local seen = {}     -- [id] = true once looked at
    local included = {} -- [id] = true if it's in the list
    local filteredOut = {} -- [id] = true if your filters left it out

    -- Whether you can share each quest in your log with them (see BuildShare).
    local shareInfo = {}
    for _, item in ipairs(Compare.BuildShare(partner)) do
        shareInfo[item.id] = item
    end

    -- Adds a quest to the list unless it's done, unknown, not for you, or
    -- filtered out. force skips the filters (for earlier steps of a chain).
    local function Consider(id, force)
        if myDone[id] or included[id] then
            return
        end
        if seen[id] and not (force and filteredOut[id]) then
            return
        end
        seen[id] = true

        local quest = ns.QuestData.Get(id)
        if not quest then
            result.unknown = result.unknown + 1
            return
        end
        if not (Allows(quest.races, myRace) and Allows(quest.classes, myClass)) then
            result.cantDo = result.cantDo + 1
            return
        end
        -- Quests you hid stay out, even ones in your log and earlier chain steps.
        if settings.hiddenQuests[id] then
            table.insert(result.hidden, quest)
            return
        end
        -- Quests in your log always show, so you can see what you're working on.
        local level = quest.level or 0
        local inRange = level <= 0 or (level >= minLevel and level <= maxLevel)
        if not force and not myLog[id] and (not inRange or not Compare.IsKindShown(quest.kind)
                or settings.hiddenGroups[quest.group]) then
            result.filtered = result.filtered + 1
            filteredOut[id] = true
            return
        end
        if filteredOut[id] then
            -- Pulled back in as an earlier chain step; no longer filtered out.
            result.filtered = result.filtered - 1
            filteredOut[id] = nil
        end
        included[id] = true

        -- Where each of you stands on it (see Standing). The list draws each as
        -- an icon with your name beside it.
        --   mine, theirs - { state, reason, reasonID }
        --   notes        - extra lines under the quest; a note is either text,
        --                  or { text, questID } for a quest you can click to open
        local entry = { quest = quest, notes = {} }
        entry.mine = Standing(quest, myDone, myLog, myReady, { isMe = true }, UnitLevel("player"))
        entry.theirs = Standing(quest, theirDone, theirLog, theirReady, { name = partner }, theirLevel,
            saved.race, saved.class)
        -- For quests in your log they don't have: can you share it with them?
        local share = shareInfo[id]
        if share then
            table.insert(entry.notes, share.canShare and "You can share it with them."
                or ("You can't share it yet: " .. share.reason .. "."))
        end
        -- What you need to do before you can pick it up, clickable when it's a quest.
        if entry.mine.state == "blocked" then
            table.insert(entry.notes, { text = entry.mine.reason, questID = entry.mine.reasonID })
        end

        table.insert(entries, entry)
        result.count = result.count + 1
    end

    for id in pairs(theirDone) do
        Consider(id)
    end
    for id in pairs(theirLog) do
        Consider(id)
    end
    for id in pairs(myLog) do
        Consider(id)
    end

    -- Earlier steps of chains in the list, even if a filter would hide them.
    -- Walks back step by step: step 4 brings in 3, which brings in 2, and so on.
    local i = 1
    while i <= #entries do
        local quest = entries[i].quest
        for _, before in ipairs(EarlierSteps(quest.id, quest.name)) do
            Consider(before, true)
        end
        i = i + 1
    end

    -- "leads to Wenikee Boltbucket": where a chain goes next, when neither of
    -- you has that quest yet.
    for _, entry in ipairs(entries) do
        local nextID = entry.quest.nextInChain
        if nextID and nextID ~= 0 and not included[nextID] and not myDone[nextID]
                and not theirDone[nextID] and not theirLog[nextID] then
            local nextName = ns.QuestData.GetName(nextID)
            if nextName and nextName ~= entry.quest.name then
                table.insert(entry.notes, { text = "Leads to " .. nextName .. ".", questID = nextID })
            end
        end
    end

    -- Chain steps first, since that can move a step to its chain's zone.
    NumberChainSteps(entries)
    for _, entry in ipairs(entries) do
        if settings.hiddenGroups[entry.home] then
            -- You hid this zone with its Hide button: leave it out entirely, even
            -- quests in your log and earlier chain steps (which otherwise always show).
            result.count = result.count - 1
            result.filtered = result.filtered + 1
        else
            local group = byGroup[entry.home]
            if not group then
                group = { name = entry.home, kind = entry.homeKind or entry.quest.kind, quests = {} }
                byGroup[entry.home] = group
                table.insert(result.groups, group)
            end
            table.insert(group.quests, entry)
        end
    end

    -- The zone you're standing in comes first; then groups by kind (zones first),
    -- then A to Z.
    local here = GetRealZoneText()
    table.sort(result.groups, function(a, b)
        if (a.name == here) ~= (b.name == here) then
            return a.name == here
        end
        local ka, kb = KIND_ORDER[a.kind] or 99, KIND_ORDER[b.kind] or 99
        if ka ~= kb then
            return ka < kb
        end
        return a.name < b.name
    end)
    for _, group in ipairs(result.groups) do
        group.isHere = group.name == here
        group.count = #group.quests
        group.items = GatherChains(group)
    end
    table.sort(result.hidden, function(a, b)
        if (a.level or 0) ~= (b.level or 0) then
            return (a.level or 0) < (b.level or 0)
        end
        return a.name < b.name
    end)

    return result
end
