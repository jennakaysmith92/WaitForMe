-- Wait For Me: the minimap button and the main window.
--
-- The minimap button uses two shared libraries, fetched through LibStub:
--   LibDataBroker - describes our launcher (icon, tooltip, what a click does)
--   LibDBIcon     - draws that launcher as a draggable minimap button
-- For now we borrow Questie's copies; later the addon will ship its own.
-- If they're missing, the window still opens with /wfm.

local addonName, ns = ...

local UI = {}
ns.UI = UI

local ICON = "Interface\\Icons\\INV_Misc_PocketWatch_01"
local WINDOW_WIDTH, WINDOW_HEIGHT = 320, 250
local MAX_PARTY_BUTTONS = 4      -- a party has at most 4 other players
local REFRESH_INTERVAL = 0.1     -- seconds between countdown updates

local window -- built the first time it's opened

---------------------------------------------------------------------------
-- Helpers
---------------------------------------------------------------------------

-- 75 -> "1:15", 9 -> "9s"
local function FormatTime(seconds)
    seconds = math.max(0, math.ceil(seconds or 0))
    if seconds >= 60 then
        return ("%d:%02d"):format(math.floor(seconds / 60), seconds % 60)
    end
    return seconds .. "s"
end

-- Returns the names of your party members, and whether you're in a raid.
-- In a raid there are too many people for buttons, so you compare with your target.
local function GetPartyNames()
    local names = {}
    if IsInRaid() then
        return names, true
    end
    for i = 1, GetNumSubgroupMembers() do
        local name = GetUnitName("party" .. i, true)
        if name then
            names[#names + 1] = Ambiguate(name, "none")
        end
    end
    return names, false
end

-- Makes a standard red game button.
local function MakeButton(parent, width, label, onClick)
    local button = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
    button:SetSize(width, 22)
    button:SetText(label)
    button:SetScript("OnClick", function(self)
        ns.Try(onClick, self)
    end)
    return button
end

-- Makes the window frame. Tries the game's standard window look first,
-- and falls back to a plain dark box if this client doesn't have it.
local function MakeWindowFrame()
    local ok, frame = pcall(CreateFrame, "Frame", "WaitForMeWindow", UIParent, "BasicFrameTemplateWithInset")
    if ok and frame then
        if frame.TitleText then
            frame.TitleText:SetText("Wait For Me")
            return frame
        end
    else
        frame = CreateFrame("Frame", "WaitForMeWindow", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
        if frame.SetBackdrop then
            frame:SetBackdrop({
                bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background",
                edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
                tile = true, tileSize = 32, edgeSize = 32,
                insets = { left = 11, right = 12, top = 12, bottom = 11 },
            })
        end
        local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
        close:SetPoint("TOPRIGHT", -4, -4)
    end
    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOP", 0, -6)
    title:SetText("Wait For Me")
    return frame
end

---------------------------------------------------------------------------
-- Building the window
---------------------------------------------------------------------------

local function BuildWindow()
    local f = MakeWindowFrame()
    f:SetSize(WINDOW_WIDTH, WINDOW_HEIGHT)
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f:Hide()
    -- Lets the Escape key close the window, like the game's own windows.
    tinsert(UISpecialFrames, "WaitForMeWindow")

    -- "You have completed 123 quests."
    f.count = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    f.count:SetPoint("TOP", 0, -36)

    f.compareLabel = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    f.compareLabel:SetPoint("TOPLEFT", 20, -62)
    f.compareLabel:SetText("Compare with:")

    -- One button per party member, in a 2 x 2 grid.
    f.partyButtons = {}
    for i = 1, MAX_PARTY_BUTTONS do
        local button = MakeButton(f, 135, "", function(self)
            ns.Comm.StartCompare(self.partner)
            UI.Refresh()
        end)
        local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
        button:SetPoint("TOPLEFT", 20 + col * 145, -82 - row * 26)
        f.partyButtons[i] = button
    end

    -- Shown instead of the party buttons when you're in a raid.
    f.targetButton = MakeButton(f, 200, "Compare with my target", function()
        ns.Comm.StartCompare("")
        UI.Refresh()
    end)
    f.targetButton:SetPoint("TOP", 0, -82)

    -- Shown when there's nobody to compare with.
    f.note = f:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    f.note:SetPoint("TOPLEFT", 20, -86)
    f.note:SetWidth(WINDOW_WIDTH - 40)
    f.note:SetJustifyH("LEFT")

    -- What's happening right now, or how the last compare ended.
    f.status = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.status:SetPoint("TOPLEFT", 20, -142)
    f.status:SetWidth(WINDOW_WIDTH - 40)
    f.status:SetJustifyH("LEFT")

    -- The bar shows a countdown while waiting, and how much is sent while sending.
    f.bar = CreateFrame("StatusBar", nil, f)
    f.bar:SetSize(WINDOW_WIDTH - 40, 18)
    f.bar:SetPoint("TOPLEFT", 20, -180)
    f.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    f.bar:SetStatusBarColor(0.4, 0.8, 1)
    f.bar:SetMinMaxValues(0, 1)
    local barBackground = f.bar:CreateTexture(nil, "BACKGROUND")
    barBackground:SetAllPoints()
    barBackground:SetColorTexture(0, 0, 0, 0.5)
    f.bar.text = f.bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    f.bar.text:SetPoint("CENTER")

    f.cancelButton = MakeButton(f, 100, CANCEL, function()
        ns.Comm.Cancel()
        UI.Refresh()
    end)
    f.cancelButton:SetPoint("BOTTOM", 0, 14)

    f:SetScript("OnShow", function()
        f.count:SetFormattedText("You have completed %d quests.", #ns.GetCompletedQuestIDs())
        UI.Refresh()
    end)

    -- Keeps the countdown moving while the window is open.
    local sinceRefresh = 0
    f:SetScript("OnUpdate", function(_, elapsed)
        sinceRefresh = sinceRefresh + elapsed
        if sinceRefresh >= REFRESH_INTERVAL then
            sinceRefresh = 0
            UI.Refresh()
        end
    end)

    return f
end

---------------------------------------------------------------------------
-- Updating the window
---------------------------------------------------------------------------

-- Shows the party buttons, the raid target button, or a note.
-- This runs 10 times a second, so it only changes what actually needs changing.
-- (Hiding and re-showing a button, even for an instant, makes the game drop a
-- click that's in progress.)
local function RefreshPartners(busy)
    local f = window
    local names, inRaid = {}, false
    local noteText

    if not ns.Comm then
        noteText = "Comparing is off because AceComm wasn't found. Is Questie enabled?"
    else
        names, inRaid = GetPartyNames()
        if not inRaid and #names == 0 then
            noteText = "Invite someone to your group to compare quests."
        end
    end

    for i, button in ipairs(f.partyButtons) do
        local name = names[i]
        if name and button.partner ~= name then
            button.partner = name
            button:SetText(name)
        end
        button:SetEnabled(not busy)
        button:SetShown(name ~= nil)
    end

    f.targetButton:SetEnabled(not busy)
    f.targetButton:SetShown(inRaid)

    if noteText then
        f.note:SetText(noteText)
    end
    f.note:SetShown(noteText ~= nil)
end

-- Shows a countdown on the bar: full at the start of the wait, empty when time runs out.
local function ShowCountdown(bar, status, label)
    local fraction = (status.duration and status.duration > 0) and (status.remaining / status.duration) or 0
    bar:SetValue(fraction)
    bar.text:SetText(label .. " " .. FormatTime(status.remaining))
end

-- Shows how much of our quest list has gone out.
local function ShowSendProgress(bar, status)
    local fraction = (status.total and status.total > 0) and (status.sent / status.total) or 0
    bar:SetValue(fraction)
    bar.text:SetFormattedText("Sending: %d%%", math.floor(fraction * 100))
end

function UI.Refresh()
    if not (window and window:IsShown()) then
        return
    end
    local f = window
    local status = ns.Comm and ns.Comm.GetStatus()
    RefreshPartners(status ~= nil)

    if not status then
        f.bar:Hide()
        f.cancelButton:Hide()
        f.status:SetText(ns.Comm and ns.Comm.lastResult or "")
        return
    end

    f.bar:Show()
    f.cancelButton:Show()
    local who = status.partner
    if status.phase == "checking" then
        f.status:SetFormattedText("Checking that %s has Wait For Me...", who)
        ShowCountdown(f.bar, status, "Time left:")
    elseif status.phase == "asking" then
        f.status:SetFormattedText("Waiting for %s to accept...", who)
        ShowCountdown(f.bar, status, "Time left:")
    elseif status.phase == "answer" then
        f.status:SetFormattedText("%s wants to compare. Answer the popup.", who)
        ShowCountdown(f.bar, status, "Time left:")
    elseif status.phase == "sending" then
        f.status:SetFormattedText("Sending your quest list to %s...", who)
        ShowSendProgress(f.bar, status)
    else -- "waiting"
        f.status:SetFormattedText("Your list is sent. Waiting for %s's quest list...", who)
        ShowCountdown(f.bar, status, "Time left:")
    end
end

function UI.Toggle()
    window = window or BuildWindow()
    window:SetShown(not window:IsShown())
end

---------------------------------------------------------------------------
-- Minimap button
---------------------------------------------------------------------------

local LDB = LibStub and LibStub("LibDataBroker-1.1", true)
local LDBIcon = LibStub and LibStub("LibDBIcon-1.0", true)

-- Called once at login, after saved data is loaded.
function UI.Setup()
    -- Where the button sits and whether it's hidden; LibDBIcon saves this for us.
    WaitForMeDB.minimap = WaitForMeDB.minimap or {}

    if not (LDB and LDBIcon) then
        ns.Print("The minimap button needs LibDBIcon (Questie normally loads it). Type /wfm to open the window.")
        return
    end

    local launcher = LDB:NewDataObject(addonName, {
        type = "launcher",
        text = "Wait For Me",
        icon = ICON,
        OnClick = function()
            UI.Toggle()
        end,
        OnTooltipShow = function(tooltip)
            tooltip:AddLine("Wait For Me")
            tooltip:AddLine("Click to open or close the window.", 1, 1, 1)
            tooltip:AddLine("Drag to move this button.", 1, 1, 1)
        end,
    })
    LDBIcon:Register(addonName, launcher, WaitForMeDB.minimap)
end

-- Shows or hides the minimap button (/wfm minimap).
function UI.ToggleMinimapButton()
    if not LDBIcon then
        ns.Print("The minimap button isn't available because LibDBIcon wasn't found.")
        return
    end
    local settings = WaitForMeDB.minimap
    settings.hide = not settings.hide
    if settings.hide then
        LDBIcon:Hide(addonName)
        ns.Print("Minimap button hidden. Type /wfm minimap to bring it back.")
    else
        LDBIcon:Show(addonName)
        ns.Print("Minimap button shown.")
    end
end

---------------------------------------------------------------------------
-- Keep the party buttons current when people join or leave
---------------------------------------------------------------------------

local events = CreateFrame("Frame")
events:RegisterEvent("GROUP_ROSTER_UPDATE")
events:SetScript("OnEvent", function()
    UI.Refresh()
end)
