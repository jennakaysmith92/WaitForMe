-- QuestCompare: talking to your partner's copy of the addon.
--
-- How a compare works:
--   1. You type /qcompare with <name>. Your addon sends them a hidden "REQ".
--   2. Their addon shows a popup. If they accept, it sends "ACC" and their quest data.
--   3. When your addon gets "ACC", it sends your quest data back.
--   4. Once each side has sent its data and received the other's, the result is saved.
--
-- Messages are invisible addon whispers, never chat. AceComm (loaded by Questie)
-- splits big messages into pieces and paces them so the game doesn't drop them.

local addonName, ns = ...

local AceComm = LibStub and LibStub("AceComm-3.0", true)
if not AceComm then
    -- QuestCompare.lua tells the player at login that comparing is off.
    return
end

local COMM_PREFIX = "QuestCompare" -- the game allows at most 16 characters
local PROTOCOL = "1"               -- bump when the message format changes
local REQUEST_TIMEOUT = 60         -- seconds to wait for the partner to accept
local DATA_TIMEOUT = 120           -- seconds to wait for the quest lists to arrive

local Comm = {}
AceComm:Embed(Comm)
ns.Comm = Comm

-- The compare in progress, or nil. Only one at a time.
--   partner  - the other player's name
--   waiting  - true while our accept popup is showing
--   sentData - true once we've sent our quest data
--   mine     - our quest data, as sent
--   theirs   - their quest data, once received
--   timer    - gives up if the partner goes quiet
local session

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

-- "Name" for players on your realm, "Name-Realm" for others.
local function Normalize(name)
    return name and Ambiguate(name, "none")
end

-- Returns the proper name of a group member matching `name`, or nil.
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
            return Normalize(full)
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

-- Every message is: kind <tab> protocol version <tab> payload
local function Send(target, kind, payload, priority)
    local text = kind .. "\t" .. PROTOCOL .. "\t" .. (payload or "")
    Comm:SendCommMessage(COMM_PREFIX, text, "WHISPER", target, priority or "NORMAL")
end

local function EndSession()
    if session and session.timer then
        session.timer:Cancel()
    end
    session = nil
end

-- (Re)starts the give-up timer for the current session.
local function StartTimer(seconds, message)
    if session.timer then
        session.timer:Cancel()
    end
    local current = session
    session.timer = C_Timer.NewTimer(seconds, function()
        if session == current then
            session = nil
            ns.Print(message)
        end
    end)
end

local function SendMyData()
    session.mine = {
        completed = ns.GetCompletedQuestIDs(),
        accepted = ns.GetAcceptedQuestIDs(),
    }
    session.sentData = true
    Send(session.partner, "DATA",
        EncodeIDs(session.mine.completed) .. "\t" .. EncodeIDs(session.mine.accepted),
        "BULK")
end

-- Saves the result once both sides have their data.
local function TryFinish()
    if not (session and session.sentData and session.theirs) then
        return
    end
    local partner, mine, theirs = session.partner, session.mine, session.theirs
    EndSession()
    ns.SaveCompare(partner, mine, theirs)
    ns.Print("Compare with %s finished. You: %d completed, %d accepted. %s: %d completed, %d accepted.",
        partner, #mine.completed, #mine.accepted,
        partner, #theirs.completed, #theirs.accepted)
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
    EndSession()
    Send(requester, "DEC", nil, "ALERT")
end

StaticPopupDialogs["QUESTCOMPARE_REQUEST"] = {
    text = "%s wants to compare quests with you using QuestCompare.",
    button1 = ACCEPT,
    button2 = DECLINE,
    timeout = REQUEST_TIMEOUT - 5, -- close before the asker gives up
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
}

---------------------------------------------------------------------------
-- Starting and cancelling (called from /qcompare)
---------------------------------------------------------------------------

function Comm.StartCompare(name)
    if session then
        ns.Print("A compare with %s is already in progress. Type /qcompare cancel to stop it.", session.partner)
        return
    end

    if not name or name == "" then
        if UnitExists("target") and UnitIsPlayer("target") then
            name = GetUnitName("target", true)
        else
            ns.Print("Target a group member, or type /qcompare with <name>.")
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

    session = { partner = partner, sentData = false }
    StartTimer(REQUEST_TIMEOUT,
        ("No answer from %s. They may not have QuestCompare, or they didn't accept."):format(partner))
    Send(partner, "REQ", nil, "ALERT")
    ns.Print("Asked %s to compare quests. Waiting for them to accept...", partner)
end

function Comm.Cancel()
    if not session then
        ns.Print("No compare in progress.")
        return
    end
    local partner = session.partner
    EndSession()
    StaticPopup_Hide("QUESTCOMPARE_REQUEST")
    Send(partner, "DEC", nil, "ALERT")
    ns.Print("Compare with %s cancelled.", partner)
end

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
            ns.Print("%s has a different version of QuestCompare. You both need the same version to compare.", sender)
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
        session = { partner = sender, waiting = true, sentData = false }
        if not StaticPopup_Show("QUESTCOMPARE_REQUEST", sender, nil, sender) then
            -- The game couldn't show the popup (too many already open).
            EndSession()
            Send(sender, "DEC", nil, "ALERT")
        end
        return
    end

    -- Everything else must come from the partner of the compare in progress.
    if not session or session.partner ~= sender then
        return
    end

    if kind == "ACC" then
        if session.sentData then
            return
        end
        ns.Print("%s accepted. Exchanging quest lists. This can take up to a minute.", sender)
        SendMyData()
        StartTimer(DATA_TIMEOUT, ("Compare with %s timed out before their quest list arrived."):format(sender))
        TryFinish()
    elseif kind == "DEC" then
        StaticPopup_Hide("QUESTCOMPARE_REQUEST")
        EndSession()
        ns.Print("%s declined or cancelled the compare.", sender)
    elseif kind == "BUSY" then
        EndSession()
        ns.Print("%s is busy with another compare. Try again in a minute.", sender)
    elseif kind == "DATA" then
        if session.waiting then
            return -- we haven't accepted yet
        end
        session.theirs = {
            completed = DecodeIDs(part1),
            accepted = DecodeIDs(part2),
        }
        TryFinish()
    end
end

Comm:RegisterComm(COMM_PREFIX, "OnCommReceived")
