-- Wait For Me: the quest data export (developer only).
--
-- Wait For Me ships its own quest data (Data\GameData.lua) so players don't
-- need Questie. That data comes from the Questie project (GPLv3; see the README
-- credits). This file is how we refresh it:
--
--   1. With Questie installed and loaded, type  /wfm export
--      It reads every quest from Questie and writes our data file's text into
--      the WaitForMeExport saved variable, a little at a time so the game
--      doesn't freeze.
--   2. /reload (the game only writes saved variables to disk on reload/logout).
--   3. Run tools\build-data.ps1, which copies that text into Data\GameData.lua.
--   4. /wfm export clear  empties WaitForMeExport again.
--
-- Only the parts Wait For Me uses are kept, and long lists of spawn points are
-- cut down to a few spots per zone, so the file stays small.

local addonName, ns = ...

local Export = {}
ns.Export = Export

local QUESTS_PER_STEP = 40   -- quests read per frame
local ENTITIES_PER_STEP = 150 -- NPCs, objects or items read per frame
local LINES_PER_CHUNK = 400  -- records per function in the output (see Chunk below)
local MAX_POINTS = 3         -- spawn points kept per zone
local MAX_SOURCES = 8        -- NPCs/objects kept per item drop list

---------------------------------------------------------------------------
-- Reaching Questie (only the export does this)
---------------------------------------------------------------------------

local QuestieDB, ZoneDB, l10n

-- Fetches Questie's modules. Returns true once its quest database is usable.
local function LoadQuestie()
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
    end)
    -- QuestPointers is filled in once Questie has finished loading its database.
    return ok and QuestieDB ~= nil and QuestieDB.QuestPointers ~= nil
end

-- What kind of quest each of Questie's category groups holds.
local KIND_BY_CATEGORY = {
    [9] = "dungeon",     -- dungeons and raids
    [10] = "pvp",        -- battlegrounds
    [11] = "class",      -- Warrior, Mage, ...
    [12] = "profession", -- Cooking, Fishing, First Aid, ...
    [13] = "special",    -- events, seasonal, Camping, ...
    [14] = "special",    -- battle pets
    [15] = "dungeon",    -- scenarios
}

local kindByZoneOrSort

-- Turns Questie's zoneOrSort number into the group name a quest is listed
-- under and its kind ("zone", "dungeon", "class", "profession", "special" or
-- "pvp"). Positive numbers are places; negative ones are categories like "Warrior".
local function GetGroup(zoneOrSort)
    if not kindByZoneOrSort then
        kindByZoneOrSort = { [-25] = "pvp" } -- the "Battlegrounds" category
        for category, kind in pairs(KIND_BY_CATEGORY) do
            for number in pairs((l10n.zoneCategoryLookup or {})[category] or {}) do
                kindByZoneOrSort[number] = kind
            end
        end
    end
    if type(zoneOrSort) ~= "number" or zoneOrSort == 0 then
        return "Other", "special"
    end
    local kind = kindByZoneOrSort[zoneOrSort]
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

---------------------------------------------------------------------------
-- Writing Lua text
---------------------------------------------------------------------------

-- Rounds a map coordinate to one decimal place.
local function Round(x)
    return math.floor(x * 10 + 0.5) / 10
end

local Serialize

-- Lua text for a number: whole numbers plain, others with one decimal.
local function NumberText(n)
    if n == math.floor(n) then
        -- "%.0f", not "%d": race lists can be bigger than "%d" allows
        -- (WoW Forever's Skyborne races use very high bits).
        return ("%.0f"):format(n)
    end
    return (("%.1f"):format(n))
end

-- Lua text for a table. Lists are written as {a,b,c}; other keys are sorted,
-- so re-exports only change where the data really changed.
local function TableText(t)
    local parts = {}
    local n = #t
    for i = 1, n do
        parts[#parts + 1] = Serialize(t[i])
    end
    local keys = {}
    for k in pairs(t) do
        if not (type(k) == "number" and k >= 1 and k <= n and k == math.floor(k)) then
            keys[#keys + 1] = k
        end
    end
    table.sort(keys, function(a, b)
        if type(a) == type(b) then
            return a < b
        end
        return type(a) == "number" -- numbers before names
    end)
    for _, k in ipairs(keys) do
        local key
        if type(k) == "string" and k:match("^[%a_][%w_]*$") then
            key = k
        else
            key = "[" .. Serialize(k) .. "]"
        end
        parts[#parts + 1] = key .. "=" .. Serialize(t[k])
    end
    return "{" .. table.concat(parts, ",") .. "}"
end

Serialize = function(value)
    local kind = type(value)
    if kind == "number" then
        return NumberText(value)
    elseif kind == "string" then
        -- %q writes a newline as a backslash then a real line break; keep each record on one line.
        return (("%q"):format(value):gsub("\\\n", "\\n"))
    elseif kind == "boolean" then
        return tostring(value)
    elseif kind == "table" then
        return TableText(value)
    end
    return "nil"
end

---------------------------------------------------------------------------
-- Trimming Questie's data down to what we use
---------------------------------------------------------------------------

-- True if a value is a table with at least one entry.
local function HasItems(t)
    return type(t) == "table" and next(t) ~= nil
end

-- Copies up to `max` IDs from a list (all of them if max is nil). nil if empty.
local function IDs(list, max)
    if not HasItems(list) then
        return nil
    end
    local out = {}
    for _, id in ipairs(list) do
        if type(id) == "number" then
            out[#out + 1] = math.abs(id)
            if max and #out >= max then
                break
            end
        end
    end
    return #out > 0 and out or nil
end

-- Cuts a zone's spawn points down to a few: the one nearest the middle of the
-- group, then each time the point farthest from those already kept. That keeps
-- separate camps (e.g. two hills of the same mobs) instead of three neighbours.
local function PickPoints(points)
    local valid = {}
    for _, p in ipairs(points) do
        if type(p) == "table" and type(p[1]) == "number" and type(p[2]) == "number" then
            valid[#valid + 1] = p
        end
    end
    if #valid == 0 then
        return nil
    end
    local cx, cy = 0, 0
    for _, p in ipairs(valid) do
        cx, cy = cx + p[1], cy + p[2]
    end
    cx, cy = cx / #valid, cy / #valid

    local function Dist2(a, x, y)
        return (a[1] - x) ^ 2 + (a[2] - y) ^ 2
    end
    local kept, used = {}, {}
    local best, bestD
    for i, p in ipairs(valid) do
        local d = Dist2(p, cx, cy)
        if not bestD or d < bestD then
            best, bestD = i, d
        end
    end
    kept[1], used[best] = valid[best], true
    while #kept < MAX_POINTS and #kept < #valid do
        local far, farD
        for i, p in ipairs(valid) do
            if not used[i] then
                local nearest
                for _, k in ipairs(kept) do
                    local d = Dist2(p, k[1], k[2])
                    if not nearest or d < nearest then
                        nearest = d
                    end
                end
                if not farD or nearest > farD then
                    far, farD = i, nearest
                end
            end
        end
        kept[#kept + 1], used[far] = valid[far], true
    end

    local out = { n = #valid }
    for _, p in ipairs(kept) do
        out[#out + 1] = { Round(p[1]), Round(p[2]) }
    end
    return out
end

-- Turns Questie's spawn list {[zone] = {{x,y}, ...}} into
-- {[zone] = {n = how many spawns, {x,y}, {x,y}, ...}}. Records each zone used.
local function Where(spawnList, zonesUsed)
    if not HasItems(spawnList) then
        return nil
    end
    local out
    for area, points in pairs(spawnList) do
        if type(area) == "number" and type(points) == "table" then
            local picked = PickPoints(points)
            if picked then
                out = out or {}
                out[area] = picked
                zonesUsed[area] = true
            end
        end
    end
    return out
end

-- Questie's waypoint list {[zone] = {{{x,y}, ...}, ...}} as a spawn list,
-- using the first point of each path. For NPCs that walk and have no spawns.
local function WaypointsAsSpawns(waypoints)
    if not HasItems(waypoints) then
        return nil
    end
    local spawns = {}
    for area, paths in pairs(waypoints) do
        if type(paths) == "table" then
            for _, path in ipairs(paths) do
                if type(path) == "table" and type(path[1]) == "table" then
                    spawns[area] = spawns[area] or {}
                    table.insert(spawns[area], path[1])
                end
            end
        end
    end
    return spawns
end

---------------------------------------------------------------------------
-- The export
---------------------------------------------------------------------------

local running = false

local function Metadata(addon, field)
    local get = (C_AddOns and C_AddOns.GetAddOnMetadata) or GetAddOnMetadata
    return get and get(addon, field) or "?"
end

-- Reads everything from Questie, a step at a time. Runs inside a coroutine:
-- `pause()` hands control back to the game until the next frame.
local function DoExport(pause)
    local QuestieCorrections = QuestieLoader:ImportModule("QuestieCorrections")
    local hidden = (QuestieCorrections and QuestieCorrections.hiddenQuests) or {}
    -- Reads one field of a quest. If Questie can't answer (say, it renamed a
    -- field), we get nil for that field instead of the whole export failing.
    local Q = function(id, key)
        local ok, value = pcall(QuestieDB.QueryQuestSingle, id, key)
        return ok and value or nil
    end

    local npcsUsed, objectsUsed, itemsUsed, zonesUsed, factionsUsed = {}, {}, {}, {}, {}
    local function UseAll(set, list)
        for _, id in ipairs(list or {}) do
            set[id] = true
        end
    end

    -- Every quest ID Questie knows, in order.
    local ids = {}
    for id in pairs(QuestieDB.QuestPointers) do
        ids[#ids + 1] = id
    end
    table.sort(ids)

    local quests, count = {}, 0
    for i, id in ipairs(ids) do
        local name = Q(id, "name")
        if name and not hidden[id] then
            local group, kind = GetGroup(Q(id, "zoneOrSort"))
            local quest = {
                name = name,
                level = Q(id, "questLevel"),
                reqLevel = Q(id, "requiredLevel"),
                maxLevel = Q(id, "requiredMaxLevel"),
                group = group,
                kind = kind,
                races = Q(id, "requiredRaces"),
                classes = Q(id, "requiredClasses"),
                preGroup = IDs(Q(id, "preQuestGroup")),
                preSingle = IDs(Q(id, "preQuestSingle")),
                next = Q(id, "nextQuestInChain"),
                exclusive = IDs(Q(id, "exclusiveTo")),
                breadcrumbFor = Q(id, "breadcrumbForQuestId"),
                sourceItem = Q(id, "sourceItemId"),
                needsItems = IDs(Q(id, "requiredSourceItems")),
            }
            if quest.next == 0 then
                quest.next = nil
            end
            if quest.races == 0 then
                quest.races = nil
            end
            if quest.classes == 0 then
                quest.classes = nil
            end
            if quest.sourceItem == 0 then
                quest.sourceItem = nil
            end
            if quest.breadcrumbFor == 0 then
                quest.breadcrumbFor = nil
            end
            local flags = Q(id, "specialFlags")
            if type(flags) == "number" and flags % 2 == 1 then
                quest.repeatable = true
            end

            local text = Q(id, "objectivesText")
            if HasItems(text) then
                quest.text = text
            end

            -- Who starts and who ends it.
            local startedBy = Q(id, "startedBy") or {}
            if HasItems(startedBy[1]) or HasItems(startedBy[2]) or HasItems(startedBy[3]) then
                quest.starts = { npc = IDs(startedBy[1]), object = IDs(startedBy[2]), item = IDs(startedBy[3]) }
                UseAll(npcsUsed, quest.starts.npc)
                UseAll(objectsUsed, quest.starts.object)
                UseAll(itemsUsed, quest.starts.item)
            end
            local finishedBy = Q(id, "finishedBy") or {}
            if HasItems(finishedBy[1]) or HasItems(finishedBy[2]) then
                quest.ends = { npc = IDs(finishedBy[1]), object = IDs(finishedBy[2]) }
                UseAll(npcsUsed, quest.ends.npc)
                UseAll(objectsUsed, quest.ends.object)
            end

            -- What you do: {id, text} for each mob, object and item, and so on.
            local objectives = Q(id, "objectives")
            if HasItems(objectives) then
                local out = {}
                local function Pairs(list, set)
                    local result
                    for _, entry in ipairs(list or {}) do
                        if type(entry) == "table" and type(entry[1]) == "number" then
                            result = result or {}
                            result[#result + 1] = { entry[1], entry[2] }
                            if set then
                                set[entry[1]] = true
                            end
                        end
                    end
                    return result
                end
                out.kill = Pairs(objectives[1], npcsUsed)
                out.object = Pairs(objectives[2], objectsUsed)
                out.item = Pairs(objectives[3], itemsUsed)
                if type(objectives[4]) == "table" and objectives[4][1] then
                    out.reputation = { objectives[4][1], objectives[4][2] }
                    factionsUsed[objectives[4][1]] = true
                end
                for _, credit in ipairs(objectives[5] or {}) do
                    -- Kill credit: any of several mobs counts, e.g. "Slay 10 Defias".
                    if type(credit) == "table" and type(credit[1]) == "table" then
                        out.credit = out.credit or {}
                        table.insert(out.credit, { IDs(credit[1], MAX_SOURCES), credit[3] })
                        UseAll(npcsUsed, IDs(credit[1], MAX_SOURCES))
                    end
                end
                for _, spell in ipairs(objectives[6] or {}) do
                    if type(spell) == "table" then
                        out.spell = out.spell or {}
                        table.insert(out.spell, { spell[2], spell[3] })
                        if type(spell[3]) == "number" then
                            itemsUsed[spell[3]] = true
                        end
                    end
                end
                if next(out) then
                    quest.objectives = out
                end
            end

            -- "Explore an area" objectives.
            local trigger = Q(id, "triggerEnd")
            if type(trigger) == "table" and trigger[1] then
                quest.explore = { text = trigger[1], where = Where(trigger[2], zonesUsed) }
            end
            -- Extra objectives with their own map spots ("use the item here").
            for _, extra in ipairs(Q(id, "extraObjectives") or {}) do
                if type(extra) == "table" and (extra[3] or extra[1]) then
                    quest.extra = quest.extra or {}
                    table.insert(quest.extra, { text = extra[3], where = Where(extra[1], zonesUsed) })
                end
            end

            -- Requirements and rewards.
            local skill = Q(id, "requiredSkill")
            if type(skill) == "table" and skill[1] then
                quest.skill = { skill[1], skill[2] }
            end
            local minRep = Q(id, "requiredMinRep")
            if type(minRep) == "table" and minRep[1] then
                quest.minRep = { minRep[1], minRep[2] }
                factionsUsed[minRep[1]] = true
            end
            local reward = Q(id, "reputationReward")
            if HasItems(reward) then
                quest.repReward = {}
                for _, pair in ipairs(reward) do
                    if type(pair) == "table" and pair[1] then
                        table.insert(quest.repReward, { pair[1], pair[2] })
                        factionsUsed[pair[1]] = true
                    end
                end
            end
            UseAll(itemsUsed, quest.needsItems)
            if quest.sourceItem then
                itemsUsed[quest.sourceItem] = true
            end

            quests[id] = quest
            count = count + 1
        end
        if i % QUESTS_PER_STEP == 0 then
            if i % 2000 == 0 then
                ns.Print("Export: read %d of %d quests...", i, #ids)
            end
            pause()
        end
    end

    -- Items: their names and where they come from (which adds NPCs and objects).
    local items, steps = {}, 0
    for id in pairs(itemsUsed) do
        local name = QuestieDB.QueryItemSingle(id, "name")
        if name then
            local item = {
                name = name,
                drops = IDs(QuestieDB.QueryItemSingle(id, "npcDrops"), MAX_SOURCES),
                objects = IDs(QuestieDB.QueryItemSingle(id, "objectDrops"), MAX_SOURCES),
                containers = IDs(QuestieDB.QueryItemSingle(id, "itemDrops"), 4),
                vendors = IDs(QuestieDB.QueryItemSingle(id, "vendors"), 4),
            }
            UseAll(npcsUsed, item.drops)
            UseAll(npcsUsed, item.vendors)
            UseAll(objectsUsed, item.objects)
            items[id] = item
        end
        steps = steps + 1
        if steps % ENTITIES_PER_STEP == 0 then
            pause()
        end
    end
    ns.Print("Export: read %d items.", steps)

    -- NPCs: name, title and where they stand.
    local npcs = {}
    steps = 0
    for id in pairs(npcsUsed) do
        local name = QuestieDB.QueryNPCSingle(id, "name")
        if name then
            local spawns = QuestieDB.QueryNPCSingle(id, "spawns")
            if not HasItems(spawns) then
                spawns = WaypointsAsSpawns(QuestieDB.QueryNPCSingle(id, "waypoints"))
            end
            local title = QuestieDB.QueryNPCSingle(id, "subName")
            npcs[id] = {
                name = name,
                title = (title and title ~= "") and title or nil,
                where = Where(spawns, zonesUsed),
            }
        end
        steps = steps + 1
        if steps % ENTITIES_PER_STEP == 0 then
            pause()
        end
    end
    ns.Print("Export: read %d NPCs.", steps)

    -- Objects (chests, wanted posters, ...): name and where they are.
    local objects = {}
    steps = 0
    for id in pairs(objectsUsed) do
        local name = QuestieDB.QueryObjectSingle(id, "name")
        if name then
            objects[id] = { name = name, where = Where(QuestieDB.QueryObjectSingle(id, "spawns"), zonesUsed) }
        end
        steps = steps + 1
        if steps % ENTITIES_PER_STEP == 0 then
            pause()
        end
    end
    ns.Print("Export: read %d objects.", steps)

    -- Zone names and their world-map numbers (TomTom arrows need the map number).
    local zones = {}
    for area in pairs(zonesUsed) do
        local ok, zoneName = pcall(ZoneDB.GetZoneName, area)
        local okMap, map = pcall(ZoneDB.GetUiMapIdByAreaId, ZoneDB, area)
        zones[area] = { name = ok and zoneName or nil, map = okMap and map or nil }
    end
    -- Faction names, from the game.
    local factions = {}
    for faction in pairs(factionsUsed) do
        local ok, factionName = pcall(GetFactionInfoByID, faction)
        factions[faction] = ok and factionName or nil
    end

    -- Write the data file's text, one record per line. Records are wrapped in
    -- functions of LINES_PER_CHUNK each: Lua limits how many different values
    -- one function can hold, and a single huge one would fail to load.
    local lines = {
        "-- Wait For Me quest data. GENERATED by /wfm export and tools\\build-data.ps1: don't edit by hand.",
        ("-- Source: Questie %s / QuestieDB %s, exported %s."):format(
            Metadata("Questie", "Version"), Metadata("QuestieDB", "Version"), date("%Y-%m-%d")),
        "-- This data comes from the Questie project and its contributors, used under the GPLv3.",
        "-- See README.md (Credits) and LICENSE.md.",
        "",
        "local addonName, ns = ...",
        "local D = { quests = {}, npcs = {}, objects = {}, items = {}, zones = {}, factions = {} }",
        "ns.Data = D",
        ("D.meta = %s"):format(Serialize({
            questie = Metadata("Questie", "Version"),
            questieDB = Metadata("QuestieDB", "Version"),
            exported = date("%Y-%m-%d"),
        })),
    }
    local function WriteTable(name, records)
        local keys = {}
        for k in pairs(records) do
            keys[#keys + 1] = k
        end
        table.sort(keys)
        for i, k in ipairs(keys) do
            if (i - 1) % LINES_PER_CHUNK == 0 then
                if i > 1 then
                    lines[#lines + 1] = "end)()"
                end
                -- The leading ";" matters: a line starting with "(" right after
                -- another statement is ambiguous to Lua, which then won't load the file.
                lines[#lines + 1] = (";(function() local T = D.%s"):format(name)
            end
            lines[#lines + 1] = ("T[%d]=%s"):format(k, Serialize(records[k]))
            if i % 500 == 0 then
                pause()
            end
        end
        if #keys > 0 then
            lines[#lines + 1] = "end)()"
        end
    end
    WriteTable("quests", quests)
    WriteTable("npcs", npcs)
    WriteTable("objects", objects)
    WriteTable("items", items)
    WriteTable("zones", zones)
    WriteTable("factions", factions)

    WaitForMeExport = {
        note = "Developer export. Run tools\\build-data.ps1, then /wfm export clear.",
        lines = lines,
    }
    return count
end

-- /wfm export        - start the export
-- /wfm export clear  - delete the saved export text
function Export.Run(arg)
    if arg == "clear" then
        WaitForMeExport = nil
        ns.Print("Export cleared. /reload to remove it from your saved files.")
        return
    end
    if running then
        ns.Print("Export is already running.")
        return
    end
    if not LoadQuestie() then
        ns.Print("Export needs Questie installed and fully loaded. Wait a few seconds after login and try again.")
        return
    end

    running = true
    ns.Print("Export started. This takes a minute or two; the game may stutter a little.")
    local started = debugprofilestop()
    local routine = coroutine.create(function()
        return DoExport(coroutine.yield)
    end)
    local ticker
    ticker = C_Timer.NewTicker(0.01, function()
        local ok, result = coroutine.resume(routine)
        if not ok then
            ticker:Cancel()
            running = false
            ns.Print("Export failed: %s", tostring(result))
        elseif coroutine.status(routine) == "dead" then
            ticker:Cancel()
            running = false
            ns.Print("Export done: %d quests, %d lines, in %.0f seconds. Now /reload, then run tools\\build-data.ps1.",
                result, #WaitForMeExport.lines, (debugprofilestop() - started) / 1000)
        end
    end)
end
