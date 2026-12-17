-- Wait For Me: My list, the quests you've chosen to catch up on.
--
-- Nothing goes on it by itself: you add quests from a partner's tab (the "+"
-- beside a quest, or "Add all I'm missing"). Earlier quests you need first come
-- along with it. Quests tick off by themselves when you turn them in.
-- You can also make your own to-dos ("Leatherworking to 125"), with steps you
-- tick yourself and an optional goal the game checks for you.
--
-- Saved per character (name and realm), since each character has its own quests:
--   WaitForMeDB.myList["Savvy-Realm"] = { item, item, ... } in your order, where
--   item = { id, added = time,
--            from = { [partner] = classFile or true },  -- who it came from
--            neededFor = quest ID,   -- set when it came along as an earlier step
--            priority = "high" or "low",  -- nil means normal
--            todo = { ... } }        -- only for your own to-dos, see below
-- A quest's id is its quest ID (a number); a to-do's id is "todo1", "todo2", ...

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

-- The priorities you can give a quest, highest first, each with its flag's
-- color. "normal" is the default; its flag is drawn faintly in the list.
MyList.PRIORITIES = {
    { key = "high", label = "High", color = "|cffff5a4a", rgb = { 1, 0.35, 0.29 } },
    { key = "normal", label = "Normal", rgb = { 0.85, 0.85, 0.85 } },
    { key = "low", label = "Low", color = "|cff5aa0ff", rgb = { 0.35, 0.63, 1 } },
}

-- The priority's entry above, by key.
function MyList.PriorityInfo(key)
    for _, priority in ipairs(MyList.PRIORITIES) do
        if priority.key == key then
            return priority
        end
    end
    return MyList.PRIORITIES[2]
end

-- Whether My list shows the flag column. For all your characters.
function MyList.FlagsShown()
    return not WaitForMeDB.hideFlags
end

function MyList.SetFlagsShown(shown)
    WaitForMeDB.hideFlags = (not shown) or nil
end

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

-- Takes every finished quest and to-do off the list. Returns how many.
function MyList.ClearDone()
    local done = ns.Compare.MyQuestSets().done
    local list, removed = MyList.Get(), 0
    for i = #list, 1, -1 do
        if MyList.IsDone(list[i], done) then
            table.remove(list, i)
            removed = removed + 1
        end
    end
    return removed
end

function MyList.ClearAll()
    wipe(MyList.Get())
end

-- How many things on the list are done, and how many there are.
function MyList.Progress(done)
    done = done or ns.Compare.MyQuestSets().done
    local count = 0
    for _, item in ipairs(MyList.Get()) do
        if MyList.IsDone(item, done) then
            count = count + 1
        end
    end
    return count, #MyList.Get()
end

---------------------------------------------------------------------------
-- Your own to-dos
---------------------------------------------------------------------------
-- item.todo = {
--   title = "Leatherworking to 125",
--   goal = nil, or one thing the game can check, which ticks off by itself:
--     { kind = "level", target = 30 }
--     { kind = "item",  target = 20, itemID = 4304, itemName = "Thick Leather" }
--     { kind = "skill", target = 125, skill = "Leatherworking" }
--   steps = { { text = "Farm Thick Leather", done = true }, ... },  -- ticked by you
--   checked = true,  -- only for a to-do with no goal and no steps: you ticked it
--   reached = true,  -- the goal was reached last time we looked (for the chat line)
-- }
-- A to-do is done when its goal is reached and all its steps are ticked.

MyList.MAX_STEPS = 12

function MyList.IsToDo(item)
    return item.todo ~= nil
end

-- Your rank in a skill ("Leatherworking"), and its current cap, or nil if you
-- don't have it. Only sees skills under open headings in your Skills tab.
function MyList.SkillRank(skill)
    if not (GetNumSkillLines and skill) then
        return nil
    end
    local wanted = skill:lower()
    for i = 1, GetNumSkillLines() do
        local name, isHeader, _, rank, _, _, maxRank = GetSkillLineInfo(i)
        if name and not isHeader and name:lower() == wanted then
            return rank, maxRank
        end
    end
    return nil
end

-- Your professions and secondary skills, for picking one: { "Cooking", ... }.
function MyList.Professions()
    local found = {}
    if not GetNumSkillLines then
        return found
    end
    -- The headings the game uses for them (English names as a fallback).
    local headings = { ["professions"] = true, ["secondary skills"] = true }
    for _, global in ipairs({ TRADE_SKILLS, SECONDARY_SKILLS }) do
        if type(global) == "string" then
            headings[global:gsub(":$", ""):lower()] = true
        end
    end
    local inside = false
    for i = 1, GetNumSkillLines() do
        local name, isHeader = GetSkillLineInfo(i)
        if isHeader then
            inside = name and headings[name:gsub(":$", ""):lower()] or false
        elseif inside and name then
            table.insert(found, name)
        end
    end
    return found
end

-- How many of an item you're carrying.
local function BagCount(goal)
    local item = goal.itemID or goal.itemName
    if not item then
        return 0
    end
    return (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(item))
        or (GetItemCount and GetItemCount(item)) or 0
end

-- Where you are with a goal: how far along, the target, and a short line for
-- the list ("Leatherworking 87 / 125").
function MyList.GoalProgress(goal)
    local target = goal.target or 0
    if goal.kind == "level" then
        local level = UnitLevel("player") or 0
        return level, target, ("Level %d / %d"):format(level, target)
    elseif goal.kind == "item" then
        local have = BagCount(goal)
        return have, target, ("%s in your bags: %d / %d"):format(goal.itemName or "Item", have, target)
    elseif goal.kind == "skill" then
        local rank = MyList.SkillRank(goal.skill)
        if not rank then
            return 0, target, ("%s: not found. Learn it, or open its heading in your Skills tab."):format(
                goal.skill or "Skill")
        end
        return rank, target, ("%s %d / %d"):format(goal.skill, rank, target)
    end
    return 0, target, ""
end

function MyList.GoalReached(goal)
    local have, target = MyList.GoalProgress(goal)
    return have >= target
end

-- True if a quest or to-do on the list is done. done is the set of quests
-- you've completed (Compare.MyQuestSets().done).
function MyList.IsDone(item, done)
    local todo = item.todo
    if not todo then
        return (done or ns.Compare.MyQuestSets().done)[item.id] == true
    end
    local steps = todo.steps or {}
    if not todo.goal and #steps == 0 then
        return todo.checked == true
    end
    if todo.goal and not MyList.GoalReached(todo.goal) then
        return false
    end
    for _, step in ipairs(steps) do
        if not step.done then
            return false
        end
    end
    return true
end

-- Makes a new to-do at the top of the list. todo is { title, goal, steps }.
-- Returns its id.
function MyList.NewToDo(todo)
    WaitForMeDB.nextToDo = (WaitForMeDB.nextToDo or 0) + 1
    local id = "todo" .. WaitForMeDB.nextToDo
    todo.reached = todo.goal and MyList.GoalReached(todo.goal) or nil
    table.insert(MyList.Get(), 1, { id = id, added = time(), from = {}, todo = todo })
    return id
end

-- Replaces a to-do's title, goal and steps with the edited ones.
function MyList.UpdateToDo(id, todo)
    local index = MyList.Find(id)
    local item = index and MyList.Get()[index]
    if item and item.todo then
        item.todo.title = todo.title
        item.todo.goal = todo.goal
        item.todo.steps = todo.steps
        item.todo.reached = todo.goal and MyList.GoalReached(todo.goal) or nil
    end
end

local function GetToDo(id)
    local index = MyList.Find(id)
    local item = index and MyList.Get()[index]
    return item and item.todo
end

-- Ticks or unticks step number n of a to-do.
function MyList.ToggleStep(id, n)
    local todo = GetToDo(id)
    local step = todo and todo.steps and todo.steps[n]
    if step then
        step.done = not step.done or nil
    end
end

-- Ticks or unticks a to-do that has no goal and no steps.
function MyList.ToggleChecked(id)
    local todo = GetToDo(id)
    if todo then
        todo.checked = not todo.checked or nil
    end
end

-- Says in chat when a to-do's goal is reached (your level, bags or skill
-- changed). Returns true if any goal changed, so the list can redraw.
local function CheckGoals()
    local changed = false
    for _, item in ipairs(MyList.Get()) do
        local todo = item.todo
        if todo and todo.goal then
            local reached = MyList.GoalReached(todo.goal) or nil
            if reached ~= todo.reached then
                changed = true
                todo.reached = reached
                if reached then
                    ns.Print("Goal reached: %s.", todo.title or "your to-do")
                end
            end
        end
    end
    return changed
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

-- Goals the game can check: your level, your bags and your skills. These
-- events come in bursts, so we look at most once a second.
local goalEvents = CreateFrame("Frame")
goalEvents:RegisterEvent("PLAYER_LEVEL_UP")
goalEvents:RegisterEvent("BAG_UPDATE_DELAYED")
goalEvents:RegisterEvent("SKILL_LINES_CHANGED")
local goalCheckPending = false
goalEvents:SetScript("OnEvent", function()
    if goalCheckPending or not ns.ready then
        return
    end
    goalCheckPending = true
    C_Timer.After(1, function()
        goalCheckPending = false
        ns.Try(function()
            CheckGoals()
            -- Redraw even when no goal was reached: the numbers ("87 / 125") move.
            ns.UI.RenderMyList()
            ns.UI.RefreshTabs()
        end)
    end)
end)
