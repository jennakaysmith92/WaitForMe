-- Wait For Me: working out who needs which quests.
--
-- A saved compare holds both players' quest IDs as they were when you compared.
-- Your own side is always read fresh from the game, so when you turn in a quest
-- it drops off your list by itself. Their side is the snapshot from the compare;
-- comparing again updates it.

local addonName, ns = ...

local Compare = {}
ns.Compare = Compare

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

-- Builds one side of the compare: quests `ahead` has done or accepted that
-- `behind` hasn't completed. Returns groups, the quest count, and counts of
-- quests left out (hidden/unknown, and ones behind's race or class can't do).
--   aheadDone, aheadLog, behindDone, behindLog - sets of quest IDs
--   race, class - behind's race and class IDs, to filter out what they can't do
--   labels      - what to write next to a quest that's in someone's log
local function BuildSide(aheadDone, aheadLog, behindDone, behindLog, race, class, labels)
    local byGroup, groups = {}, {}
    local count, hidden, cantDo = 0, 0, 0
    local seen = {}

    local function Consider(id)
        if seen[id] or behindDone[id] then
            return
        end
        seen[id] = true
        local quest = ns.QuestData.Get(id)
        if not quest then
            hidden = hidden + 1
            return
        end
        if not (Allows(quest.races, race) and Allows(quest.classes, class)) then
            cantDo = cantDo + 1
            return
        end
        local group = byGroup[quest.group]
        if not group then
            group = { name = quest.group, isDungeon = quest.isDungeon, quests = {} }
            byGroup[quest.group] = group
            groups[#groups + 1] = group
        end
        local note
        if behindLog[id] then
            note = labels.inBehindLog
        elseif aheadLog[id] and not aheadDone[id] then
            note = labels.inAheadLog
        end
        group.quests[#group.quests + 1] = { quest = quest, note = note }
        count = count + 1
    end

    for id in pairs(aheadDone) do
        Consider(id)
    end
    for id in pairs(aheadLog) do
        Consider(id)
    end

    -- Zones first, then dungeons, each A to Z. Inside a group, lowest level first.
    table.sort(groups, function(a, b)
        if a.isDungeon ~= b.isDungeon then
            return not a.isDungeon
        end
        return a.name < b.name
    end)
    for _, group in ipairs(groups) do
        table.sort(group.quests, function(a, b)
            local la, lb = a.quest.level or 0, b.quest.level or 0
            if la ~= lb then
                return la < lb
            end
            return a.quest.name < b.quest.name
        end)
    end

    return { groups = groups, count = count, hidden = hidden, cantDo = cantDo }
end

-- Returns the saved compare with `partner` for this character, or nil.
function Compare.GetSaved(partner)
    local mine = WaitForMeDB.compares[UnitName("player")]
    return mine and mine[partner]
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

-- Builds both lists for a saved compare:
--   you  - quests the partner has done or has, that you haven't completed
--   them - quests you've done or have, that the partner hasn't completed
-- Returns nil if there's no saved compare with them.
function Compare.Build(partner)
    local saved = Compare.GetSaved(partner)
    if not saved then
        return nil
    end

    local myDone = ToSet(ns.GetCompletedQuestIDs())
    local myLog = ToSet(ns.GetAcceptedQuestIDs())
    local theirDone = ToSet(saved.theirs.completed)
    local theirLog = ToSet(saved.theirs.accepted)

    local _, _, myRace = UnitRace("player")
    local _, _, myClass = UnitClass("player")

    return {
        partner = partner,
        time = saved.time,
        you = BuildSide(theirDone, theirLog, myDone, myLog, myRace, myClass, {
            inBehindLog = "in your log",
            inAheadLog = ("in %s's log, ask them to share"):format(partner),
        }),
        -- Older saves don't know the partner's race and class; then nothing is filtered.
        them = BuildSide(myDone, myLog, theirDone, theirLog, saved.race, saved.class, {
            inBehindLog = ("in %s's log"):format(partner),
            inAheadLog = "in your log, you can share it",
        }),
    }
end
