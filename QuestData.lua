-- Wait For Me: quest information (names, levels, zones, who can do a quest).
--
-- The game can't tell an addon about quests you've never had, so for now this
-- information comes from Questie's database. THIS IS THE ONLY FILE THAT TALKS TO
-- QUESTIE'S DATA. When we stop relying on Questie, only this file changes:
-- everything else asks QuestData, never Questie directly.

local addonName, ns = ...

local QuestData = {}
ns.QuestData = QuestData

-- Questie's modules, fetched the first time we need them.
local QuestieDB, ZoneDB, l10n, QuestieCorrections

-- Answers we've already looked up, so each quest is only looked up once.
-- false means "not a quest we show" (hidden, or unknown to Questie).
local cache = {}

-- Fetches Questie's modules. Returns true once its quest database is usable.
local function Load()
    if QuestieDB and QuestieDB.QuestPointers then
        return true
    end
    if not QuestieLoader then
        return false
    end
    local ok = pcall(function()
        QuestieDB = QuestieLoader:ImportModule("QuestieDB")
        ZoneDB = QuestieLoader:ImportModule("ZoneDB")
        l10n = QuestieLoader:ImportModule("l10n")
        QuestieCorrections = QuestieLoader:ImportModule("QuestieCorrections")
    end)
    -- QuestPointers is filled in once Questie has finished loading its database.
    return ok and QuestieDB ~= nil and QuestieDB.QuestPointers ~= nil
end

-- True once quest information can be looked up. Questie loads its database a few
-- seconds after login, so this can be false right after logging in.
function QuestData.IsReady()
    return Load()
end

-- What kind of quest each of Questie's categories holds. The numbers are
-- Questie's category groups (its Journey uses the same ones).
local KIND_BY_CATEGORY = {
    [9] = "dungeon",     -- dungeons and raids
    [10] = "pvp",        -- battlegrounds
    [11] = "class",      -- Warrior, Mage, ...
    [12] = "profession", -- Cooking, Fishing, First Aid, ...
    [13] = "special",    -- events, seasonal, Camping, ...
    [14] = "special",    -- battle pets
    [15] = "dungeon",    -- scenarios
}

-- zoneOrSort number -> kind, built from Questie's category lists the first time.
local kindByZoneOrSort

local function GetKindTable()
    if not kindByZoneOrSort then
        kindByZoneOrSort = { [-25] = "pvp" } -- the "Battlegrounds" category
        for category, kind in pairs(KIND_BY_CATEGORY) do
            for zoneOrSort in pairs((l10n.zoneCategoryLookup or {})[category] or {}) do
                kindByZoneOrSort[zoneOrSort] = kind
            end
        end
    end
    return kindByZoneOrSort
end

-- Turns Questie's zoneOrSort number into a group name and a kind
-- ("zone", "dungeon", "class", "profession", "special" or "pvp").
-- Positive numbers are places (zones and dungeons). Negative numbers are
-- categories that aren't a place, like "Warrior" or "Fishing".
local function GetGroup(zoneOrSort)
    if type(zoneOrSort) ~= "number" or zoneOrSort == 0 then
        return "Other", "special"
    end
    local kind = GetKindTable()[zoneOrSort]
    if zoneOrSort > 0 then
        local dungeonName = ZoneDB.GetLocalizedDungeonName and ZoneDB:GetLocalizedDungeonName(zoneOrSort)
        if dungeonName then
            return dungeonName, kind or "dungeon"
        end
        return ZoneDB.GetZoneName(zoneOrSort), kind or "zone"
    end
    local category = l10n.questCategoryLookup and l10n.questCategoryLookup[zoneOrSort]
    return category and l10n(category) or "Other", kind or "special"
end

-- Copies a list of quest IDs. Questie marks some prerequisites with a minus
-- sign for its own bookkeeping; we only need the ID.
local function CopyIDs(list)
    local ids = {}
    for _, id in ipairs(list or {}) do
        ids[#ids + 1] = math.abs(id)
    end
    return ids
end

---------------------------------------------------------------------------
-- Quest details and TomTom arrows (borrowed from Questie for now)
---------------------------------------------------------------------------

-- Opens Questie's details page for a quest (in its Journey window).
-- Returns true if it worked.
function QuestData.ShowInfo(id)
    if not Load() then
        return false
    end
    local ok = pcall(function()
        local JourneyWindow = QuestieLoader:ImportModule("JourneyWindow")
        JourneyWindow.Show("quests")
        JourneyWindow.OpenLink("quest", id)
    end)
    return ok
end

-- True if TomTom is installed, so arrows can be set.
function QuestData.CanSetArrow()
    return TomTom ~= nil and TomTom.AddWaypoint ~= nil
end

-- Points a TomTom arrow at where you need to go next for a quest.
--   stage "pickup" - the quest giver
--   stage "doing"  - your nearest unfinished objective (falls back to the turn-in)
--   stage "turnin" - who you turn it in to
-- Returns true and the place's name (may be nil for objectives), or false.
function QuestData.SetArrow(id, stage)
    if not (Load() and QuestData.CanSetArrow()) then
        return false
    end
    local ok, found, name = pcall(function()
        local TrackerUtils = QuestieLoader:ImportModule("TrackerUtils")
        if stage == "doing" and TrackerUtils.SetQuestTomTomTarget(id) then
            return true, nil
        end
        local quest = QuestieDB.GetQuest(id)
        if not quest then
            return false
        end
        local DistanceUtils = QuestieLoader:ImportModule("DistanceUtils")
        local target = (stage == "pickup") and quest.Starts or quest.Finisher
        local spawn, zone, placeName = DistanceUtils.GetNearestFinisherOrStarter(target)
        if not spawn then
            return false
        end
        TrackerUtils:SetTomTomTarget(placeName, zone, spawn[1], spawn[2])
        return true, placeName
    end)
    return ok and found, name
end

---------------------------------------------------------------------------
-- Looking up quests
---------------------------------------------------------------------------

-- Returns a quest's name, even for quests we don't list. nil if unknown.
function QuestData.GetName(id)
    if not Load() then
        return nil
    end
    local ok, name = pcall(QuestieDB.QueryQuestSingle, id, "name")
    return ok and name or nil
end

-- Returns what we know about a quest, or nil if it's a quest we don't show:
-- hidden markers the game uses behind the scenes, or quests Questie doesn't know.
--   id, name, level, requiredLevel
--   group     - the zone, dungeon or category name to list it under
--   kind      - "zone", "dungeon", "class", "profession", "special" or "pvp"
--   races, classes - who can do it, as bit masks (nil or 0 means anyone)
--   preGroup  - quests that must ALL be done first
--   preSingle - quests where ANY ONE must be done first
--   nextInChain - the quest this one leads to (nil or 0 if none)
function QuestData.Get(id)
    if cache[id] ~= nil then
        return cache[id] or nil
    end
    if not Load() then
        return nil -- not ready yet; don't remember this answer
    end

    local info = false
    local ok, err = pcall(function()
        if not QuestieDB.QuestPointers[id] then
            return
        end
        if QuestieCorrections and QuestieCorrections.hiddenQuests and QuestieCorrections.hiddenQuests[id] then
            return
        end
        local name = QuestieDB.QueryQuestSingle(id, "name")
        if not name then
            return
        end
        local group, kind = GetGroup(QuestieDB.QueryQuestSingle(id, "zoneOrSort"))
        info = {
            id = id,
            name = name,
            level = QuestieDB.QueryQuestSingle(id, "questLevel"),
            requiredLevel = QuestieDB.QueryQuestSingle(id, "requiredLevel"),
            group = group,
            kind = kind,
            races = QuestieDB.QueryQuestSingle(id, "requiredRaces"),
            classes = QuestieDB.QueryQuestSingle(id, "requiredClasses"),
            preGroup = CopyIDs(QuestieDB.QueryQuestSingle(id, "preQuestGroup")),
            preSingle = CopyIDs(QuestieDB.QueryQuestSingle(id, "preQuestSingle")),
            nextInChain = QuestieDB.QueryQuestSingle(id, "nextQuestInChain"),
        }
    end)
    if not ok then
        -- Questie may have changed how its data works. Skip this quest, but say so once.
        if not QuestData.warned then
            QuestData.warned = true
            ns.Print("Couldn't read quest info from Questie: %s", tostring(err))
        end
        info = false
    end
    cache[id] = info
    return info or nil
end
