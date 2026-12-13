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

-- Turns Questie's zoneOrSort number into a group name, and whether it's a dungeon.
-- Positive numbers are places (zones and dungeons). Negative numbers are
-- categories that aren't a place, like "Warrior" or "Fishing".
local function GetGroup(zoneOrSort)
    if type(zoneOrSort) ~= "number" or zoneOrSort == 0 then
        return "Other", false
    end
    if zoneOrSort > 0 then
        local dungeonName = ZoneDB.GetLocalizedDungeonName and ZoneDB:GetLocalizedDungeonName(zoneOrSort)
        if dungeonName then
            return dungeonName, true
        end
        return ZoneDB.GetZoneName(zoneOrSort), false
    end
    local category = l10n.questCategoryLookup and l10n.questCategoryLookup[zoneOrSort]
    return category and l10n(category) or "Other", false
end

-- Returns what we know about a quest, or nil if it's a quest we don't show:
-- hidden markers the game uses behind the scenes, or quests Questie doesn't know.
--   id, name, level, requiredLevel
--   group     - the zone, dungeon or category name to list it under
--   isDungeon - true if group is a dungeon
--   races, classes - who can do it, as bit masks (nil or 0 means anyone)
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
        local group, isDungeon = GetGroup(QuestieDB.QueryQuestSingle(id, "zoneOrSort"))
        info = {
            id = id,
            name = name,
            level = QuestieDB.QueryQuestSingle(id, "questLevel"),
            requiredLevel = QuestieDB.QueryQuestSingle(id, "requiredLevel"),
            group = group,
            isDungeon = isDungeon,
            races = QuestieDB.QueryQuestSingle(id, "requiredRaces"),
            classes = QuestieDB.QueryQuestSingle(id, "requiredClasses"),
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
