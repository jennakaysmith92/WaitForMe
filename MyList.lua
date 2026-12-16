-- Wait For Me: My list, the quests you've chosen to catch up on.
--
-- Nothing goes on it by itself: you add quests from a partner's tab (the "+"
-- beside a quest, or "Add all I'm missing"). Earlier quests you need first come
-- along with it. Quests tick off by themselves when you turn them in.
--
-- Saved per character (name and realm), since each character has its own quests:
--   WaitForMeDB.myList["Savvy-Realm"] = { item, item, ... } in your order, where
--   item = { id, added = time,
--            from = { [partner] = classFile or true },  -- who it came from
--            neededFor = quest ID,   -- set when it came along as an earlier step
--            priority = "high" or "low" }  -- nil means normal

local addonName, ns = ...

local MyList = {}
ns.MyList = MyList

-- "Savvy-Realm", so two characters with the same name on different realms
-- keep separate lists.
local function CharacterKey()
    local name = UnitName("player")
    local realm = (GetNormalizedRealmName and GetNormalizedRealmName()) or GetRealmName() or ""
    return name .. "-" .. realm
end

-- Returns this character's list, creating it the first time.
function MyList.Get()
    WaitForMeDB.myList = WaitForMeDB.myList or {}
    local key = CharacterKey()
    WaitForMeDB.myList[key] = WaitForMeDB.myList[key] or {}
    return WaitForMeDB.myList[key]
end

-- Returns the position of a quest in the list, or nil.
function MyList.Find(id)
    for i, item in ipairs(MyList.Get()) do
        if item.id == id then
            return i
        end
    end
    return nil
end

function MyList.Has(id)
    return MyList.Find(id) ~= nil
end

-- Puts one quest on the list, or just notes who else it came from if it's
-- already there. Returns true if it was new.
local function Put(id, from, neededFor)
    local index = MyList.Find(id)
    local item = index and MyList.Get()[index]
    local isNew = item == nil
    if isNew then
        item = { id = id, added = time(), from = {}, neededFor = neededFor }
        table.insert(MyList.Get(), item)
    elseif not neededFor then
        item.neededFor = nil -- you added it yourself now, not only as an earlier step
    end
    if from then
        item.from[from.name] = from.classFile or true
    end
    return isNew
end

-- Adds quests, each after the earlier quests you need first.
-- ids is a list of quest IDs; from is { name, classFile } for the partner they
-- came from, or nil. Quests you've completed are skipped.
-- Returns how many you picked and how many earlier steps came along.
function MyList.AddMany(ids, from)
    local done = ns.Compare.MyQuestSets().done
    local picked, earlier = 0, 0
    for _, id in ipairs(ids) do
        if not done[id] then
            for _, before in ipairs(ns.Compare.NeededFirst(id, done)) do
                if Put(before, from, id) then
                    earlier = earlier + 1
                end
            end
            if Put(id, from) then
                picked = picked + 1
            end
        end
    end
    return picked, earlier
end

-- Adds one quest (and the earlier quests it needs), and says so in chat.
function MyList.Add(id, from)
    local picked, earlier = MyList.AddMany({ id }, from)
    local name = ns.QuestData.GetName(id) or "The quest"
    if picked == 0 and earlier == 0 then
        ns.Print("%s is already on My list.", name)
    elseif earlier > 0 then
        ns.Print("Added %s to My list, with %d earlier %s you need first.", name, earlier,
            earlier == 1 and "quest" or "quests")
    else
        ns.Print("Added %s to My list.", name)
    end
end

function MyList.Remove(id)
    local index = MyList.Find(id)
    if index then
        table.remove(MyList.Get(), index)
    end
end

-- Moves a quest up (delta -1) or down (+1) one place.
function MyList.Move(id, delta)
    local list = MyList.Get()
    local index = MyList.Find(id)
    local target = index and index + delta
    if target and target >= 1 and target <= #list then
        list[index], list[target] = list[target], list[index]
    end
end

-- Moves a quest to just before another one (where you dropped it), or to the
-- end of the list if beforeID is nil.
function MyList.MoveBefore(id, beforeID)
    if id == beforeID then
        return
    end
    local list = MyList.Get()
    local index = MyList.Find(id)
    if not index then
        return
    end
    local item = table.remove(list, index)
    local target = beforeID and MyList.Find(beforeID)
    table.insert(list, target or #list + 1, item)
end

-- Moves a quest to just after another one.
function MyList.MoveAfter(id, afterID)
    if id == afterID then
        return
    end
    local list = MyList.Get()
    local index = MyList.Find(id)
    if not index then
        return
    end
    local item = table.remove(list, index)
    local target = MyList.Find(afterID)
    table.insert(list, target and target + 1 or #list + 1, item)
end

---------------------------------------------------------------------------
-- Priorities
---------------------------------------------------------------------------

-- The priorities you can give a quest, highest first. "normal" is the default
-- and has no tag in the list.
MyList.PRIORITIES = {
    { key = "high", label = "High", color = "|cffff7a3d" },
    { key = "normal", label = "Normal" },
    { key = "low", label = "Low", color = "|cff9d9d9d" },
}

function MyList.GetPriority(item)
    return item.priority or "normal"
end

function MyList.SetPriority(id, priority)
    local index = MyList.Find(id)
    if index then
        MyList.Get()[index].priority = (priority ~= "normal") and priority or nil
    end
end

-- Which priority My list is showing: "all" or a priority key. Per character.
function MyList.GetFilter()
    WaitForMeDB.myListFilter = WaitForMeDB.myListFilter or {}
    return WaitForMeDB.myListFilter[CharacterKey()] or "all"
end

function MyList.SetFilter(filter)
    WaitForMeDB.myListFilter = WaitForMeDB.myListFilter or {}
    WaitForMeDB.myListFilter[CharacterKey()] = (filter ~= "all") and filter or nil
end

-- Moves a quest to the top or the bottom of the list.
function MyList.MoveTo(id, where)
    local list = MyList.Get()
    local index = MyList.Find(id)
    if not index then
        return
    end
    local item = table.remove(list, index)
    table.insert(list, where == "top" and 1 or #list + 1, item)
end

-- Takes every completed quest off the list. Returns how many.
function MyList.ClearDone()
    local done = ns.Compare.MyQuestSets().done
    local list, removed = MyList.Get(), 0
    for i = #list, 1, -1 do
        if done[list[i].id] then
            table.remove(list, i)
            removed = removed + 1
        end
    end
    return removed
end

function MyList.ClearAll()
    wipe(MyList.Get())
end

-- How many quests on the list are done, and how many there are.
function MyList.Progress(done)
    done = done or ns.Compare.MyQuestSets().done
    local count = 0
    for _, item in ipairs(MyList.Get()) do
        if done[item.id] then
            count = count + 1
        end
    end
    return count, #MyList.Get()
end

---------------------------------------------------------------------------
-- Ticking off on turn-in
---------------------------------------------------------------------------

-- When you turn in a quest that's on My list, say so in chat. (The list itself
-- redraws with the rest of the window; see the events in UI.lua.)
local events = CreateFrame("Frame")
events:RegisterEvent("QUEST_TURNED_IN")
events:SetScript("OnEvent", function(_, _, questID)
    if not (ns.ready and questID and MyList.Has(questID)) then
        return
    end
    -- The game adds it to your completed quests a moment later.
    C_Timer.After(1, function()
        ns.Try(function()
            local done = ns.Compare.MyQuestSets().done
            done[questID] = true
            local count, total = MyList.Progress(done)
            ns.Print("Done: %s (%d of %d on My list).", ns.QuestData.GetName(questID) or "quest",
                count, total)
        end)
    end)
end)
