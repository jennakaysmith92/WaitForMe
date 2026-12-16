-- Wait For Me: talking to your partner's copy of the addon.
--
-- How a compare works:
--   1. You click a name in the window (or type /wfm with <name>). Your addon sends them a hidden "REQ".
--   2. Their addon answers "SEEN" right away, so you know they have Wait For Me.
--      If no "SEEN" comes back within a few seconds, they probably don't have it.
--      Their addon shows a popup. If they accept, it sends "ACC" and their quest data.
--   3. When your addon gets "ACC", it sends your quest data back.
--   4. Once each side has sent its data and received the other's, the result is saved.
--
-- Messages are invisible addon whispers, never chat. AceComm splits big messages
-- into pieces and paces them so the game doesn't drop them. We use our own
-- copy of AceComm, in Libs (loaded first by the .toc).

local addonName, ns = ...

local AceComm = LibStub and LibStub("AceComm-3.0", true)
if not AceComm then
    -- WaitForMe.lua tells the player at login that comparing is off.
    return
end

local COMM_PREFIX = "WaitForMe"    -- the game allows at most 16 characters
local PROTOCOL = "3"               -- bump when the message format changes
                                   -- (2 added "SEEN", 3 marks quests ready to turn in)
local SEEN_TIMEOUT = 10            -- seconds to wait for proof the partner has the addon
local REQUEST_TIMEOUT = 60         -- seconds to wait for the partner to accept
local POPUP_TIMEOUT = REQUEST_TIMEOUT - 5 -- the popup closes before the asker gives up
local DATA_TIMEOUT = 120           -- seconds to wait for the quest lists to arrive

local Comm = {}
AceComm:Embed(Comm)
ns.Comm = Comm

-- The last way a compare ended ("finished", "timed out", ...), shown in the window.
Comm.lastResult = nil

-- The compare in progress, or nil. Only one at a time.
--   partner   - the other player's name
--   seen      - true once their addon has answered our request
--   waiting   - true while our accept popup is showing
--   sentData  - true once we've started sending our quest data
--   sending   - true until the last piece of our data has gone out
--   bytesSent, bytesTotal - how far along our send is (for the progress bar)
--   mine      - our quest data, as sent
--   theirs    - their quest data, once received
--   timer     - gives up if the partner goes quiet
--   deadline, duration - when the current wait runs out (for the countdown)
local session

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

-- "Name" for players on your realm, "Name-Realm" for others.
local function Normalize(name)
    return name and Ambiguate(name, "none")
end

-- Returns the proper name of a group member matching `name` and their unit
-- ("party1", "raid7", ...), or nil.
local function FindGroupMember(name)
    if not name or name == "" then
        return nil
    end
    local wanted = Normalize(name):lower()
    local inRaid = IsInRaid()
    local count = inRaid and GetNumGroupMembers() or GetNumSubgroupMembers()
    for i = 1, count do
        local unit = (inRaid and "raid" or "party") .. i
        local full = GetUnitName(unit, true)
        local short = UnitName(unit)
        if full and (Normalize(full):lower() == wanted or (short and short:lower() == wanted)) then
            return Normalize(full), unit
        end
    end
    return nil
end

local function EncodeIDs(ids)
    return table.concat(ids, ",")
end

local function DecodeIDs(text)
    local ids = {}
    for id in (text or ""):gmatch("%d+") do
        ids[#ids + 1] = tonumber(id)
    end
    return ids
end

-- Quest log IDs, with an "r" after the ones ready to turn in: "120,456r,789"
local function EncodeLog(ids, ready)
    local readySet = {}
    for _, id in ipairs(ready) do
        readySet[id] = true
    end
    local parts = {}
    for i, id in ipairs(ids) do
        parts[i] = readySet[id] and (id .. "r") or tostring(id)
    end
    return table.concat(parts, ",")
end

-- Reads EncodeLog's text back into two lists: all IDs, and the ready ones.
local function DecodeLog(text)
    local ids, ready = {}, {}
    for id, mark in (text or ""):gmatch("(%d+)(r?)") do
        id = tonumber(id)
        ids[#ids + 1] = id
        if mark == "r" then
            ready[#ready + 1] = id
        end
    end
    return ids, ready
end

-- Every message is: kind <tab> protocol version <tab> payload
-- onProgress, if given, is called as pieces go out: onProgress(bytesSent, bytesTotal)
local function Send(target, kind, payload, priority, onProgress)
    local text = kind .. "\t" .. PROTOCOL .. "\t" .. (payload or "")
    local callback = onProgress and function(_, sent, total)
        onProgress(sent, total)
    end
    Comm:SendCommMessage(COMM_PREFIX, text, "WHISPER", target, priority or "NORMAL", callback)
end

local function EndSession()
    if session and session.timer then
        session.timer:Cancel()
    end
    session = nil
end

-- Ends the compare and remembers why, so the window can show it.
-- Prints to chat too, unless quiet is true.
local function Finish(message, quiet)
    EndSession()
    Comm.lastResult = message
    if not quiet then
        ns.Print(message)
    end
end

-- Remembers when the current wait runs out, so the window can count down.
local function SetDeadline(seconds)
    session.deadline = GetTime() + seconds
    session.duration = seconds
end

-- (Re)starts the give-up timer for the current session.
local function StartTimer(seconds, message)
    if session.timer then
        session.timer:Cancel()
    end
    SetDeadline(seconds)
    local current = session
    session.timer = C_Timer.NewTimer(seconds, function()
        if session == current then
            session.timer = nil
            Finish(message)
        end
    end)
end

local function SendMyData()
    local accepted, ready = ns.GetAcceptedQuestIDs()
    session.mine = {
        completed = ns.GetCompletedQuestIDs(),
        accepted = accepted,
        ready = ready,
    }
    session.sentData = true
    session.sending = true
    session.bytesSent = 0
    local current = session
    Send(session.partner, "DATA",
        EncodeIDs(session.mine.completed) .. "\t" .. EncodeLog(accepted, ready),
        "BULK",
        function(sent, total)
            if session ~= current then
                return -- this compare already ended
            end
            session.bytesSent, session.bytesTotal = sent, total
            if sent >= total then
                session.sending = false
            end
        end)
end

-- Saves the result once both sides have their data.
local function TryFinish()
    if not (session and session.sentData and session.theirs) then
        return
    end
    local partner, mine, theirs = session.partner, session.mine, session.theirs
    -- Their race and class let us leave out quests they can't do; their level
    -- says which quests they could pick up.
    local race, class, level
    local _, unit = FindGroupMember(partner)
    if unit then
        race = select(3, UnitRace(unit))
        class = select(3, UnitClass(unit))
        level = UnitLevel(unit)
    end
    ns.SaveCompare(partner, mine, theirs, race, class, level)
    Finish(("Compare with %s finished. Your lists are in the Wait For Me window."):format(partner))
    if ns.UI then
        ns.Try(ns.UI.ShowPartner, partner)
    end
end

---------------------------------------------------------------------------
-- What's happening right now (the window reads this to draw itself)
---------------------------------------------------------------------------

-- Returns nil when no compare is running. Otherwise a table:
--   phase     - "checking" (making sure they have Wait For Me)
--               "asking"  (waiting for them to accept)
--               "answer"  (they asked us; our popup is showing)
--               "sending" (our quest list is going out)
--               "waiting" (ours is sent; waiting for theirs)
--   partner   - their name
--   remaining, duration - seconds left in the current wait, and its full length
--   sent, total - bytes of our quest list sent so far (only while sending)
function Comm.GetStatus()
    if not session then
        return nil
    end
    local status = {
        partner = session.partner,
        duration = session.duration,
        remaining = session.deadline and math.max(0, session.deadline - GetTime()),
    }
    if session.waiting then
        status.phase = "answer"
    elseif not session.sentData and not session.seen then
        status.phase = "checking"
    elseif not session.sentData then
        status.phase = "asking"
    elseif session.sending then
        status.phase = "sending"
        status.sent, status.total = session.bytesSent, session.bytesTotal
    else
        status.phase = "waiting"
    end
    return status
end

---------------------------------------------------------------------------
-- Accept popup (shown to the person being asked)
---------------------------------------------------------------------------

function Comm.AcceptRequest(requester)
    if not (session and session.waiting and session.partner == requester) then
        return
    end
    session.waiting = nil
    Send(requester, "ACC", nil, "ALERT")
    SendMyData()
    StartTimer(DATA_TIMEOUT, ("Compare with %s timed out before their quest list arrived."):format(requester))
    ns.Print("Exchanging quest lists with %s. This can take up to a minute.", requester)
end

function Comm.DeclineRequest(requester)
    if not (session and session.waiting and session.partner == requester) then
        return
    end
    Finish(("You declined %s's compare."):format(requester), true)
    Send(requester, "DEC", nil, "ALERT")
end

local function SecondsLeftText(seconds)
    return ("%d seconds left"):format(math.max(0, math.ceil(seconds)))
end

StaticPopupDialogs["WAITFORME_REQUEST"] = {
    -- The first %s is the name, the second is the countdown.
    text = "%s wants to compare quests with you using Wait For Me.\n\n%s",
    button1 = ACCEPT,
    button2 = DECLINE,
    timeout = POPUP_TIMEOUT,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
    OnAccept = function(self, requester)
        Comm.AcceptRequest(requester)
    end,
    -- Runs for the Decline button, Escape, and the popup timing out.
    OnCancel = function(self, requester)
        Comm.DeclineRequest(requester)
    end,
    -- Updates the countdown line every frame while the popup is open.
    OnUpdate = function(self)
        local text = self.text or self.Text
        if text and session and session.waiting and session.deadline then
            text:SetFormattedText(StaticPopupDialogs["WAITFORME_REQUEST"].text,
                self.data or "", SecondsLeftText(session.deadline - GetTime()))
        end
    end,
}

---------------------------------------------------------------------------
-- Starting and cancelling (called from the window and /wfm)
---------------------------------------------------------------------------

function Comm.StartCompare(name)
    if session then
        ns.Print("A compare with %s is already in progress. Cancel it first.", session.partner)
        return
    end

    if not name or name == "" then
        if UnitExists("target") and UnitIsPlayer("target") then
            name = GetUnitName("target", true)
        else
            ns.Print("Target a group member first.")
            return
        end
    end

    local partner = FindGroupMember(name)
    if not partner then
        ns.Print("%s isn't in your group. Invite them first.", name)
        return
    end
    if partner == UnitName("player") then
        ns.Print("You can't compare with yourself.")
        return
    end

    Comm.lastResult = nil
    session = { partner = partner, sentData = false }
    StartTimer(SEEN_TIMEOUT,
        ("%s didn't answer. They probably don't have Wait For Me installed, or have an older version."):format(partner))
    Send(partner, "REQ", nil, "ALERT")
    ns.Print("Asking %s to compare quests...", partner)
end

function Comm.Cancel()
    if not session then
        ns.Print("No compare in progress.")
        return
    end
    local partner = session.partner
    Finish(("Compare with %s cancelled."):format(partner))
    StaticPopup_Hide("WAITFORME_REQUEST")
    Send(partner, "DEC", nil, "ALERT")
end

---------------------------------------------------------------------------
-- Live updates, after you've compared
--
-- Once you've compared with someone, your two addons keep each other's lists
-- current while you're in a group together: whenever you pick up, finish or
-- turn in a quest, yours sends theirs a small hidden "UPD" with your quest log
-- and the quests you just turned in. When you group up again (or log in while
-- grouped), it also sends what you turned in since you compared, so nothing
-- done while you were apart is missed.
--
-- Only people you've compared with get these (they agreed to the compare), and
-- only while they're in your group.
---------------------------------------------------------------------------

local LIVE_DELAY = 2 -- seconds to wait after a quest change, so a burst sends once

-- When this character turned in each quest: turnIns[character][questID] = time.
-- Lets a catch-up send only what's new since a compare.
local function TurnIns()
    WaitForMeDB.turnIns = WaitForMeDB.turnIns or {}
    local me = UnitName("player")
    WaitForMeDB.turnIns[me] = WaitForMeDB.turnIns[me] or {}
    return WaitForMeDB.turnIns[me]
end

-- The people you've compared with who are in your group right now.
local function GroupPartners()
    local list = {}
    for name in pairs(WaitForMeDB.compares[UnitName("player")] or {}) do
        if FindGroupMember(name) then
            table.insert(list, name)
        end
    end
    return list
end

-- Sends one update: your whole quest log (it's small) and the given
-- turned-in quests.
local function SendUpdate(target, doneIDs)
    local accepted, ready = ns.GetAcceptedQuestIDs()
    Send(target, "UPD", EncodeIDs(doneIDs) .. "\t" .. EncodeLog(accepted, ready), "NORMAL")
end

local pendingDone = {}   -- turned in since the last update went out
local lastLogSent        -- the log text in the last update, to skip repeats
local updateTimer

-- Sends an update to everyone you've compared with in your group, if anything
-- changed since the last one.
local function SendLiveUpdates()
    updateTimer = nil
    local accepted, ready = ns.GetAcceptedQuestIDs()
    local logText = EncodeLog(accepted, ready)
    if logText == lastLogSent and #pendingDone == 0 then
        return
    end
    local partners = GroupPartners()
    if #partners == 0 then
        return -- keep pendingDone; a catch-up covers it when you regroup
    end
    for _, partner in ipairs(partners) do
        SendUpdate(partner, pendingDone)
    end
    lastLogSent = logText
    pendingDone = {}
end

local function ScheduleLiveUpdate()
    if not updateTimer then
        updateTimer = C_Timer.NewTimer(LIVE_DELAY, function()
            ns.Try(SendLiveUpdates)
        end)
    end
end

-- Catches one partner up: everything you turned in since you compared.
local function SendCatchUp(partner)
    local saved = ns.Compare.GetSaved(partner)
    if not saved then
        return
    end
    local since = saved.time or 0
    local doneIDs = {}
    for id, when in pairs(TurnIns()) do
        if when >= since then
            table.insert(doneIDs, id)
        end
    end
    table.sort(doneIDs)
    SendUpdate(partner, doneIDs)
end

-- Who was in the group last time we looked, to spot people joining.
local inGroup = {}

local function CatchUpNewcomers()
    local now = {}
    for _, partner in ipairs(GroupPartners()) do
        now[partner] = true
        if not inGroup[partner] then
            SendCatchUp(partner)
        end
    end
    inGroup = now
end

-- Applies an update from a partner to your saved compare with them.
local function ReceiveUpdate(sender, doneText, logText)
    local saved = ns.Compare.GetSaved(sender)
    if not (saved and FindGroupMember(sender)) then
        return -- only from people you've compared with, while they're grouped with you
    end
    local theirs = saved.theirs
    local known = {}
    for _, id in ipairs(theirs.completed) do
        known[id] = true
    end
    for _, id in ipairs(DecodeIDs(doneText)) do
        if not known[id] then
            known[id] = true
            table.insert(theirs.completed, id)
        end
    end
    theirs.accepted, theirs.ready = DecodeLog(logText)
    local _, unit = FindGroupMember(sender)
    saved.level = (unit and UnitLevel(unit)) or saved.level
    saved.updated = time()
    if ns.UI then
        ns.Try(ns.UI.RenderList)
        ns.Try(ns.UI.RefreshTabs)
    end
end

local liveEvents = CreateFrame("Frame")
liveEvents:RegisterEvent("QUEST_TURNED_IN")
liveEvents:RegisterEvent("QUEST_ACCEPTED")
liveEvents:RegisterEvent("QUEST_REMOVED")
liveEvents:RegisterEvent("QUEST_LOG_UPDATE") -- objectives finished: "ready to turn in"
liveEvents:RegisterEvent("GROUP_ROSTER_UPDATE")
liveEvents:RegisterEvent("PLAYER_ENTERING_WORLD")
liveEvents:SetScript("OnEvent", function(_, event, questID)
    if not ns.ready then
        return
    end
    if event == "QUEST_TURNED_IN" then
        TurnIns()[questID] = time()
        table.insert(pendingDone, questID)
        ScheduleLiveUpdate()
    elseif event == "GROUP_ROSTER_UPDATE" or event == "PLAYER_ENTERING_WORLD" then
        -- A moment later, so the group's names are known.
        C_Timer.After(3, function()
            ns.Try(CatchUpNewcomers)
        end)
    else
        ScheduleLiveUpdate()
    end
end)

---------------------------------------------------------------------------
-- Receiving messages
---------------------------------------------------------------------------

function Comm:OnCommReceived(prefix, message, distribution, sender)
    if prefix ~= COMM_PREFIX or distribution ~= "WHISPER" or not ns.ready then
        return
    end
    sender = Normalize(sender)
    local kind, version, part1, part2 = strsplit("\t", message)

    if version ~= PROTOCOL then
        if kind == "REQ" or kind == "ACC" then
            ns.Print("%s has a different version of Wait For Me. You both need the same version to compare.", sender)
        end
        return
    end

    if kind == "REQ" then
        -- Ignore requests from anyone outside your group.
        if not FindGroupMember(sender) then
            return
        end
        if session then
            Send(sender, "BUSY", nil, "ALERT")
            return
        end
        Send(sender, "SEEN", nil, "ALERT")
        Comm.lastResult = nil
        session = { partner = sender, waiting = true, sentData = false }
        SetDeadline(POPUP_TIMEOUT)
        if not StaticPopup_Show("WAITFORME_REQUEST", sender, SecondsLeftText(POPUP_TIMEOUT), sender) then
            -- The game couldn't show the popup (too many already open).
            EndSession()
            Send(sender, "DEC", nil, "ALERT")
        end
        return
    end

    if kind == "UPD" then
        ReceiveUpdate(sender, part1, part2)
        return
    end

    -- Everything else must come from the partner of the compare in progress.
    if not session or session.partner ~= sender then
        return
    end

    if kind == "SEEN" then
        if session.seen or session.sentData then
            return
        end
        session.seen = true
        StartTimer(REQUEST_TIMEOUT,
            ("%s didn't accept the compare in time."):format(sender))
        ns.Print("%s has Wait For Me. Waiting for them to accept...", sender)
    elseif kind == "ACC" then
        if session.sentData then
            return
        end
        ns.Print("%s accepted. Exchanging quest lists. This can take up to a minute.", sender)
        SendMyData()
        StartTimer(DATA_TIMEOUT, ("Compare with %s timed out before their quest list arrived."):format(sender))
        TryFinish()
    elseif kind == "DEC" then
        Finish(("%s declined or cancelled the compare."):format(sender))
        StaticPopup_Hide("WAITFORME_REQUEST")
    elseif kind == "BUSY" then
        Finish(("%s is busy with another compare. Try again in a minute."):format(sender))
    elseif kind == "DATA" then
        if session.waiting then
            return -- we haven't accepted yet
        end
        local accepted, ready = DecodeLog(part2)
        session.theirs = {
            completed = DecodeIDs(part1),
            accepted = accepted,
            ready = ready,
        }
        TryFinish()
    end
end

Comm:RegisterComm(COMM_PREFIX, "OnCommReceived")
