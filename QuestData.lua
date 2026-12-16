-- Wait For Me: quest information (names, levels, zones, who gives and ends a
-- quest, where its objectives are).
--
-- The game can't tell an addon about quests you've never had, so Wait For Me
-- ships its own data in Data\GameData.lua (ns.Data). That data comes from the
-- Questie project (GPLv3; see the README credits) and is refreshed with
-- /wfm export (see Export.lua). Everything else in the addon asks QuestData,
-- never the data tables directly, so the data's layout can change in one place.

local addonName, ns = ...

local QuestData = {}
ns.QuestData = QuestData

local EMPTY = {}

-- Answers we've already worked out, so each quest is only built once.
-- false means "not a quest we know".
local cache = {}

-- True once quest information can be looked up (the data file loaded).
function QuestData.IsReady()
    return ns.Data ~= nil and ns.Data.quests ~= nil
end

-- Returns a quest's name, or nil if unknown.
function QuestData.GetName(id)
    local quest = ns.Data and ns.Data.quests[id]
    return quest and quest.name
end

-- Returns what we know about a quest, or nil if it's a quest we don't know
-- (including hidden markers the game uses behind the scenes).
--   id, name, level, requiredLevel
--   group     - the zone, dungeon or category name to list it under
--   kind      - "zone", "dungeon", "class", "profession", "special" or "pvp"
--   races, classes - who can do it, as bit masks (nil means anyone)
--   preGroup  - quests that must ALL be done first
--   preSingle - quests where ANY ONE must be done first
--   nextInChain - the quest this one leads to (nil if none)
--   data      - the full record from Data\GameData.lua, for the Info window
function QuestData.Get(id)
    if cache[id] ~= nil then
        return cache[id] or nil
    end
    local quest = ns.Data and ns.Data.quests[id]
    local info = false
    if quest and quest.name then
        info = {
            id = id,
            name = quest.name,
            level = quest.level,
            requiredLevel = quest.reqLevel,
            group = quest.group or "Other",
            kind = quest.kind or "special",
            races = quest.races,
            classes = quest.classes,
            preGroup = quest.preGroup or EMPTY,
            preSingle = quest.preSingle or EMPTY,
            nextInChain = quest.next,
            data = quest,
        }
    end
    cache[id] = info
    return info or nil
end

-- Returns the IDs of every quest whose name contains `text` (any case).
function QuestData.Search(text)
    local ids = {}
    text = (text or ""):lower()
    if text == "" or not (ns.Data and ns.Data.quests) then
        return ids
    end
    for id, quest in pairs(ns.Data.quests) do
        if quest.name and quest.name:lower():find(text, 1, true) then
            ids[#ids + 1] = id
        end
    end
    return ids
end

---------------------------------------------------------------------------
-- NPCs, objects, items, zones and factions
---------------------------------------------------------------------------

function QuestData.GetNPC(id)
    return ns.Data and ns.Data.npcs[id]
end

function QuestData.GetObject(id)
    return ns.Data and ns.Data.objects[id]
end

function QuestData.GetItem(id)
    return ns.Data and ns.Data.items[id]
end

-- A zone's name, from its area number.
function QuestData.GetZoneName(area)
    local zone = ns.Data and ns.Data.zones[area]
    return zone and zone.name
end

-- A faction's name (for reputation), asked from the game.
function QuestData.GetFactionName(id)
    local name = ns.Data and ns.Data.factions[id]
    if name then
        return name
    end
    if C_Reputation and C_Reputation.GetFactionDataByID then
        local ok, faction = pcall(C_Reputation.GetFactionDataByID, id)
        if ok and type(faction) == "table" and faction.name then
            return faction.name
        end
    end
    if GetFactionInfoByID then
        local ok, factionName = pcall(GetFactionInfoByID, id)
        if ok and factionName then
            return factionName
        end
    end
    return nil
end

---------------------------------------------------------------------------
-- Places: where a quest starts, ends, and where its objectives are
---------------------------------------------------------------------------

-- Adds every spot in a `where` table ({[zone] = {n = count, {x,y}, ...}})
-- to `places`, labelled with `label`.
local function AddPlaces(places, where, label)
    for area, points in pairs(where or EMPTY) do
        for _, point in ipairs(points) do
            if point[1] >= 0 and point[2] >= 0 then -- -1 means "inside a dungeon"
                places[#places + 1] = { area = area, x = point[1], y = point[2], label = label }
            end
        end
    end
end

local function AddNPCs(places, ids)
    for _, id in ipairs(ids or EMPTY) do
        local npc = QuestData.GetNPC(id)
        if npc then
            AddPlaces(places, npc.where, npc.name)
        end
    end
end

local function AddObjects(places, ids)
    for _, id in ipairs(ids or EMPTY) do
        local object = QuestData.GetObject(id)
        if object then
            AddPlaces(places, object.where, object.name)
        end
    end
end

-- Where an item comes from: the mobs that drop it, objects that hold it, vendors.
local function AddItemSources(places, ids)
    for _, id in ipairs(ids or EMPTY) do
        local item = QuestData.GetItem(id)
        if item then
            AddNPCs(places, item.drops)
            AddObjects(places, item.objects)
            AddNPCs(places, item.vendors)
        end
    end
end

-- Spots for one thing, for the Info window's Go buttons.
function QuestData.NPCPlaces(ids)
    local places = {}
    AddNPCs(places, ids)
    return places
end

function QuestData.ObjectPlaces(ids)
    local places = {}
    AddObjects(places, ids)
    return places
end

function QuestData.ItemPlaces(ids)
    local places = {}
    AddItemSources(places, ids)
    return places
end

function QuestData.WherePlaces(where, label)
    local places = {}
    AddPlaces(places, where, label)
    return places
end

-- Every known spot for one stage of a quest:
--   "pickup" - who (or what) gives it
--   "doing"  - where its objectives are
--   "turnin" - who (or what) you hand it in to
function QuestData.GetPlaces(id, stage)
    local quest = ns.Data and ns.Data.quests[id]
    local places = {}
    if not quest then
        return places
    end
    if stage == "pickup" then
        local starts = quest.starts or EMPTY
        AddNPCs(places, starts.npc)
        AddObjects(places, starts.object)
        if #places == 0 then
            AddItemSources(places, starts.item) -- starts from an item you find
        end
    elseif stage == "doing" then
        local objectives = quest.objectives or EMPTY
        for _, kill in ipairs(objectives.kill or EMPTY) do
            AddNPCs(places, { kill[1] })
        end
        for _, credit in ipairs(objectives.credit or EMPTY) do
            AddNPCs(places, credit[1])
        end
        for _, object in ipairs(objectives.object or EMPTY) do
            AddObjects(places, { object[1] })
        end
        for _, item in ipairs(objectives.item or EMPTY) do
            AddItemSources(places, { item[1] })
        end
        if quest.explore then
            AddPlaces(places, quest.explore.where, quest.explore.text)
        end
        for _, extra in ipairs(quest.extra or EMPTY) do
            AddPlaces(places, extra.where, extra.text or quest.name)
        end
    else
        local ends = quest.ends or EMPTY
        AddNPCs(places, ends.npc)
        AddObjects(places, ends.object)
    end
    return places
end

-- "Thrall in Orgrimmar": the first NPC or object in a list, and the zone it's in.
local function FirstWho(npcs, objects)
    local thing = (npcs and npcs[1] and QuestData.GetNPC(npcs[1]))
        or (objects and objects[1] and QuestData.GetObject(objects[1]))
    if not (thing and thing.name) then
        return nil
    end
    local area = thing.where and next(thing.where)
    local zone = area and QuestData.GetZoneName(area)
    return zone and (thing.name .. " in " .. zone) or thing.name
end

-- Who gives a quest, for hover text: "Thrall in Orgrimmar", or for a quest
-- that starts from an item, "an item: Sealed Letter". nil if we don't know.
function QuestData.GiverText(id)
    local quest = ns.Data and ns.Data.quests[id]
    local starts = quest and quest.starts or EMPTY
    local who = FirstWho(starts.npc, starts.object)
    if not who and starts.item and starts.item[1] then
        local item = QuestData.GetItem(starts.item[1])
        who = item and item.name and ("an item: " .. item.name)
    end
    return who
end

-- Who you hand a quest in to: "Thrall in Orgrimmar". nil if we don't know.
function QuestData.EnderText(id)
    local quest = ns.Data and ns.Data.quests[id]
    local ends = quest and quest.ends or EMPTY
    return FirstWho(ends.npc, ends.object)
end

---------------------------------------------------------------------------
-- TomTom arrows
---------------------------------------------------------------------------

-- True if TomTom is installed, so arrows can be set.
function QuestData.CanSetArrow()
    return TomTom ~= nil and TomTom.AddWaypoint ~= nil
end

-- Where you are in the world, for picking the nearest spot. nil if unknown.
local function PlayerWorldPosition()
    local map = C_Map.GetBestMapForUnit("player")
    local position = map and C_Map.GetPlayerMapPosition(map, "player")
    if not position then
        return nil
    end
    local continent, world = C_Map.GetWorldPosFromMapPos(map, position)
    return continent, world
end

-- Picks the spot nearest you. Spots on another continent count as far away;
-- if your position is unknown, the first spot is used.
local function Nearest(places)
    local myContinent, me = PlayerWorldPosition()
    local best, bestDistance
    for _, place in ipairs(places) do
        local zone = ns.Data.zones[place.area]
        local map = zone and zone.map
        if map then
            local distance = math.huge
            if me then
                local ok, continent, world = pcall(C_Map.GetWorldPosFromMapPos, map,
                    CreateVector2D(place.x / 100, place.y / 100))
                if ok and continent == myContinent and world then
                    distance = (world.x - me.x) ^ 2 + (world.y - me.y) ^ 2
                end
            end
            if not best or distance < bestDistance then
                best, bestDistance = place, distance
                place.map = map
            end
        end
    end
    return best
end
QuestData.NearestPlace = Nearest

local lastWaypoint

-- Points a TomTom arrow at a spot from QuestData.GetPlaces.
function QuestData.SetArrowTo(place, title)
    if not (place and place.map and QuestData.CanSetArrow()) then
        return false
    end
    if lastWaypoint and TomTom.RemoveWaypoint then
        pcall(TomTom.RemoveWaypoint, TomTom, lastWaypoint)
    end
    lastWaypoint = TomTom:AddWaypoint(place.map, place.x / 100, place.y / 100,
        { title = title or place.label, crazy = true, from = "Wait For Me" })
    return true
end

-- Points a TomTom arrow at the nearest spot for one stage of a quest
-- ("pickup", "doing" or "turnin"; "doing" falls back to the turn-in).
-- Returns true and the place's name, or false if no location is known.
function QuestData.SetArrow(id, stage)
    if not QuestData.CanSetArrow() then
        return false
    end
    local place = Nearest(QuestData.GetPlaces(id, stage))
    if not place and stage == "doing" then
        place = Nearest(QuestData.GetPlaces(id, "turnin"))
    end
    if not place then
        return false
    end
    local quest = QuestData.Get(id)
    local title = quest and (quest.name .. ": " .. (place.label or "")) or place.label
    QuestData.SetArrowTo(place, title)
    return true, place.label
end

-- Opens the quest's Info window (built in InfoPanel.lua). status, if given, is
-- the "you / your friend" text from the list, shown at the top.
function QuestData.ShowInfo(id, status)
    if ns.UI and ns.UI.ShowQuestInfo then
        ns.UI.ShowQuestInfo(id, status)
        return true
    end
    return false
end
