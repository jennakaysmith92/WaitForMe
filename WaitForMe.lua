-- Wait For Me: compare completed and accepted quests with a party member.
-- Read-only: this addon only reads quest data, sends hidden addon messages to a
-- partner who accepted a compare, and writes to its own saved table.

local addonName, ns = ...

ns.PREFIX = "|cff66ccffWait For Me:|r"
ns.ready = false

-- Prints a message to chat with the light blue "Wait For Me:" prefix.
function ns.Print(fmt, ...)
    print(ns.PREFIX .. " " .. fmt:format(...))
end

-- Runs fn, and if it hits an error, says so in chat with the file and line.
-- Some UIs hide the game's error popups, so without this a broken click looks
-- like nothing happened.
function ns.Try(fn, ...)
    local ok, err = pcall(fn, ...)
    if not ok then
        ns.Print("|cffff6666Something went wrong:|r %s", tostring(err))
    end
end

---------------------------------------------------------------------------
-- Reading quest data
---------------------------------------------------------------------------

-- Returns a sorted list of the quest IDs this character has completed.
function ns.GetCompletedQuestIDs()
    local ids = {}
    if C_QuestLog and C_QuestLog.GetAllCompletedQuestIDs then
        -- Newer API: returns a list of quest IDs
        local list = C_QuestLog.GetAllCompletedQuestIDs()
        if list then
            for _, id in ipairs(list) do
                ids[#ids + 1] = id
            end
        end
    elseif GetQuestsCompleted then
        -- Older Classic API: returns a table of { [questID] = true }
        local completed = GetQuestsCompleted()
        if completed then
            for id in pairs(completed) do
                ids[#ids + 1] = id
            end
        end
    end
    table.sort(ids)
    return ids
end

-- The quest log never has this many lines; the loop stops at the first empty one.
local MAX_QUEST_LOG_LINES = 100

-- Returns two sorted lists of quest IDs from this character's quest log:
-- every quest in it, and the ones whose objectives are done (ready to turn in).
function ns.GetAcceptedQuestIDs()
    local ids, ready = {}, {}
    for i = 1, MAX_QUEST_LOG_LINES do
        local isHeader, questID, isComplete
        if C_QuestLog and C_QuestLog.GetInfo then
            local info = C_QuestLog.GetInfo(i)
            if not info then
                break
            end
            isHeader, questID = info.isHeader, info.questID
        elseif GetQuestLogTitle then
            local title, _, _, header, _, complete, _, id = GetQuestLogTitle(i)
            if not title then
                break
            end
            -- complete is 1 when ready to turn in, -1 when failed
            isHeader, questID, isComplete = header, id, complete == 1
        else
            break
        end
        -- Zone headers are lines in the log too; skip them.
        if not isHeader and questID and questID > 0 then
            ids[#ids + 1] = questID
            if C_QuestLog and C_QuestLog.IsComplete then
                isComplete = C_QuestLog.IsComplete(questID)
            end
            if isComplete then
                ready[#ready + 1] = questID
            end
        end
    end
    table.sort(ids)
    table.sort(ready)
    return ids, ready
end

---------------------------------------------------------------------------
-- Sharing quests (the one thing the addon does in the game, and only on a click)
---------------------------------------------------------------------------

-- Returns the quest log line number of a quest, or nil if it isn't in your log.
local function FindLogIndex(questID)
    if C_QuestLog and C_QuestLog.GetLogIndexForQuestID then
        return C_QuestLog.GetLogIndexForQuestID(questID)
    end
    for i = 1, MAX_QUEST_LOG_LINES do
        local title, _, _, _, _, _, _, id = GetQuestLogTitle(i)
        if not title then
            break
        end
        if id == questID then
            return i
        end
    end
    return nil
end

-- True if the game allows this quest in your log to be shared. Some quests
-- (escorts, some event quests) can never be shared.
function ns.IsQuestShareable(questID)
    if C_QuestLog and C_QuestLog.IsPushableQuest then
        local ok, pushable = pcall(C_QuestLog.IsPushableQuest, questID)
        if ok then
            return pushable and true or false
        end
    end
    -- Older way: select the quest in the log, then ask about the selected one.
    local index = FindLogIndex(questID)
    if index and SelectQuestLogEntry and GetQuestLogPushable then
        SelectQuestLogEntry(index)
        return GetQuestLogPushable() and true or false
    end
    return true -- can't tell; let the game decide when you click Share
end

-- Shares a quest from your log with your group, like the quest log's Share button.
function ns.ShareQuest(questID, name)
    local index = FindLogIndex(questID)
    if not index then
        ns.Print("%s isn't in your quest log anymore.", name or "That quest")
        return
    end
    if SelectQuestLogEntry then
        SelectQuestLogEntry(index)
    end
    QuestLogPushQuest(index)
    ns.lastShared = { id = questID, time = GetTime() }
    ns.Print("Sharing %s with your group.", name or "the quest")
end

-- When someone accepts a quest you just shared, the game says so in chat
-- ("Bob has accepted your quest."). We note it in your saved compare with them,
-- so the quest leaves your Share section without comparing again.
local SHARE_ACCEPTED_WINDOW = 30 -- seconds after sharing that an accept counts
local acceptedPattern = ERR_QUEST_PUSH_ACCEPTED_S
    and "^" .. ERR_QUEST_PUSH_ACCEPTED_S:gsub("([%.%-%+%*%?%[%]%^%$%(%)])", "%%%1"):gsub("%%s", "(.+)") .. "$"

local function OnSystemMessage(message)
    local shared = ns.lastShared
    if not (acceptedPattern and shared and GetTime() - shared.time < SHARE_ACCEPTED_WINDOW) then
        return
    end
    local who = message:match(acceptedPattern)
    local compares = who and WaitForMeDB.compares[UnitName("player")]
    local saved = compares and compares[Ambiguate(who, "none")]
    if saved then
        table.insert(saved.theirs.accepted, shared.id)
        if ns.UI then
            ns.Try(ns.UI.RenderList)
        end
    end
end

-- Returns the unit ("party1", "raid4", ...) of the group member with this name, or nil.
function ns.FindGroupUnit(name)
    local inRaid = IsInRaid()
    local count = inRaid and GetNumGroupMembers() or GetNumSubgroupMembers()
    for i = 1, count do
        local unit = (inRaid and "raid" or "party") .. i
        local full = GetUnitName(unit, true)
        if full and Ambiguate(full, "none") == name then
            return unit
        end
    end
    return nil
end

---------------------------------------------------------------------------
-- Saved data
---------------------------------------------------------------------------

local function InitDB()
    WaitForMeDB = WaitForMeDB or {}
    WaitForMeDB.characters = WaitForMeDB.characters or {}
    -- compares[yourCharacter][partner] = { time, mine, theirs, race, class }
    WaitForMeDB.compares = WaitForMeDB.compares or {}
end

-- Stores the result of a finished compare for the current character.
-- race and class are the partner's race and class IDs (nil if unknown).
function ns.SaveCompare(partner, mine, theirs, race, class, level)
    local me = UnitName("player")
    WaitForMeDB.compares[me] = WaitForMeDB.compares[me] or {}
    WaitForMeDB.compares[me][partner] = {
        time = time(),
        mine = mine,
        theirs = theirs,
        race = race,
        class = class,
        level = level, -- their level when you compared
    }
end

local function UpdateAndPrintCount()
    local name = UnitName("player")
    if not name then
        return
    end
    local count = #ns.GetCompletedQuestIDs()
    WaitForMeDB.characters[name] = count
    ns.Print("%s has completed %d quests.", name, count)
end

local function PrintLastCompares()
    local mine = WaitForMeDB.compares[UnitName("player")]
    if not mine or not next(mine) then
        ns.Print("No compares saved for this character yet.")
        return
    end
    for partner, result in pairs(mine) do
        ns.Print("%s on %s: you %d completed, %d accepted; %s %d completed, %d accepted.",
            partner, date("%Y-%m-%d %H:%M", result.time),
            #result.mine.completed, #result.mine.accepted,
            partner, #result.theirs.completed, #result.theirs.accepted)
    end
end

local function PrintHelp()
    ns.Print("commands (everything is also in the window):")
    print("  /wfm - open or close the window")
    print("  /wfm count - show your completed quest count")
    print("  /wfm minimap - show or hide the minimap button")
    print("  /wfm with - compare with your target (must be in your group)")
    print("  /wfm with <name> - compare with a group member by name")
    print("  /wfm last - show your saved compares")
    print("  /wfm cancel - stop a compare in progress")
    print("  /wfm skills - list your skills as Wait For Me sees them")
end

---------------------------------------------------------------------------
-- Startup
---------------------------------------------------------------------------

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:RegisterEvent("CHAT_MSG_SYSTEM")
frame:SetScript("OnEvent", function(self, event, message)
    if event == "CHAT_MSG_SYSTEM" then
        if ns.ready then
            ns.Try(OnSystemMessage, message)
        end
    elseif event == "PLAYER_LOGIN" then
        InitDB()
        ns.ready = true
        UpdateAndPrintCount()
        ns.UI.Setup()
        if not ns.Comm then
            ns.Print("AceComm didn't load, so comparing is turned off.")
        end
    end
end)

---------------------------------------------------------------------------
-- Slash commands: /wfm, with /waitforme as a longer backup
---------------------------------------------------------------------------

SLASH_WAITFORME1 = "/wfm"
SLASH_WAITFORME2 = "/waitforme"
local HandleSlash -- defined below

SlashCmdList["WAITFORME"] = function(msg)
    ns.Try(HandleSlash, msg)
end

HandleSlash = function(msg)
    if not ns.ready then
        ns.Print("not ready yet, try again after login finishes.")
        return
    end

    local cmd, rest = strtrim(msg or ""):match("^(%S*)%s*(.-)$")
    cmd = cmd:lower()

    if cmd == "" then
        ns.UI.Toggle()
    elseif cmd == "help" then
        PrintHelp()
    elseif cmd == "count" then
        UpdateAndPrintCount()
    elseif cmd == "minimap" then
        ns.UI.ToggleMinimapButton()
    elseif cmd == "last" then
        PrintLastCompares()
    elseif cmd == "with" or cmd == "cancel" then
        if not ns.Comm then
            ns.Print("Comparing is turned off because AceComm didn't load.")
        elseif cmd == "with" then
            ns.Comm.StartCompare(rest)
        else
            ns.Comm.Cancel()
        end
    elseif cmd == "skills" then
        ns.MyList.PrintSkills()
    elseif cmd == "export" then
        -- Developer only (not in /wfm help): rebuilds our quest data from Questie.
        ns.Export.Run(rest)
    else
        ns.Print("Unknown command. Type /wfm help.")
    end
end
