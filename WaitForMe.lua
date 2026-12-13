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

-- Returns a sorted list of the quest IDs currently in this character's quest log.
function ns.GetAcceptedQuestIDs()
    local ids = {}
    for i = 1, MAX_QUEST_LOG_LINES do
        local isHeader, questID
        if C_QuestLog and C_QuestLog.GetInfo then
            local info = C_QuestLog.GetInfo(i)
            if not info then
                break
            end
            isHeader, questID = info.isHeader, info.questID
        elseif GetQuestLogTitle then
            local title, _, _, header, _, _, _, id = GetQuestLogTitle(i)
            if not title then
                break
            end
            isHeader, questID = header, id
        else
            break
        end
        -- Zone headers are lines in the log too; skip them.
        if not isHeader and questID and questID > 0 then
            ids[#ids + 1] = questID
        end
    end
    table.sort(ids)
    return ids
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
function ns.SaveCompare(partner, mine, theirs, race, class)
    local me = UnitName("player")
    WaitForMeDB.compares[me] = WaitForMeDB.compares[me] or {}
    WaitForMeDB.compares[me][partner] = {
        time = time(),
        mine = mine,
        theirs = theirs,
        race = race,
        class = class,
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
end

---------------------------------------------------------------------------
-- Startup
---------------------------------------------------------------------------

local frame = CreateFrame("Frame")
frame:RegisterEvent("PLAYER_LOGIN")
frame:SetScript("OnEvent", function(self, event)
    if event == "PLAYER_LOGIN" then
        InitDB()
        ns.ready = true
        UpdateAndPrintCount()
        ns.UI.Setup()
        if not ns.Comm then
            ns.Print("AceComm wasn't found, so comparing is turned off. Is Questie enabled?")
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
            ns.Print("Comparing is turned off because AceComm wasn't found. Is Questie enabled?")
        elseif cmd == "with" then
            ns.Comm.StartCompare(rest)
        else
            ns.Comm.Cancel()
        end
    else
        ns.Print("Unknown command. Type /wfm help.")
    end
end
