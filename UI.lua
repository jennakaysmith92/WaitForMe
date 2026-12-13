-- Wait For Me: the minimap button and the main window.
--
-- The window has a row of tabs across the top:
--   "Compare"     - pick a group member to compare with, and watch it happen
--   one per partner - the quest lists from your last compare with that person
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
local WINDOW_WIDTH, WINDOW_HEIGHT = 440, 480
local MAX_PARTY_BUTTONS = 4      -- a party has at most 4 other players
local REFRESH_INTERVAL = 0.1     -- seconds between countdown updates
local ROW_HEIGHT = 16            -- height of one line in the quest list
local LIST_WIDTH = WINDOW_WIDTH - 16 - 40 -- leaves room for the scroll bar

local window       -- built the first time it's opened
UI.selected = nil  -- the partner whose tab is open, or nil for the Compare tab
UI.section = "you" -- on a partner tab: "you" (what you need) or "them" (what they need)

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

-- Makes a standard red game button. Errors in onClick are reported in chat.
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
-- The Compare tab
---------------------------------------------------------------------------

local function BuildComparePage(f)
    local page = CreateFrame("Frame", nil, f)
    page:SetAllPoints()

    -- "You have completed 123 quests."
    page.count = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    page.count:SetPoint("TOP", 0, -66)

    page.compareLabel = page:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    page.compareLabel:SetPoint("TOPLEFT", 20, -92)
    page.compareLabel:SetText("Compare with:")

    -- One button per party member, in a 2 x 2 grid.
    page.partyButtons = {}
    for i = 1, MAX_PARTY_BUTTONS do
        local button = MakeButton(page, 190, "", function(self)
            ns.Comm.StartCompare(self.partner)
            UI.Refresh()
        end)
        local col, row = (i - 1) % 2, math.floor((i - 1) / 2)
        button:SetPoint("TOPLEFT", 20 + col * 200, -112 - row * 26)
        page.partyButtons[i] = button
    end

    -- Shown instead of the party buttons when you're in a raid.
    page.targetButton = MakeButton(page, 200, "Compare with my target", function()
        ns.Comm.StartCompare("")
        UI.Refresh()
    end)
    page.targetButton:SetPoint("TOP", 0, -112)

    -- Shown when there's nobody to compare with.
    page.note = page:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    page.note:SetPoint("TOPLEFT", 20, -116)
    page.note:SetWidth(WINDOW_WIDTH - 40)
    page.note:SetJustifyH("LEFT")

    -- What's happening right now, or how the last compare ended.
    page.status = page:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    page.status:SetPoint("TOPLEFT", 20, -180)
    page.status:SetWidth(WINDOW_WIDTH - 40)
    page.status:SetJustifyH("LEFT")

    -- The bar shows a countdown while waiting, and how much is sent while sending.
    page.bar = CreateFrame("StatusBar", nil, page)
    page.bar:SetSize(WINDOW_WIDTH - 40, 18)
    page.bar:SetPoint("TOPLEFT", 20, -216)
    page.bar:SetStatusBarTexture("Interface\\TargetingFrame\\UI-StatusBar")
    page.bar:SetStatusBarColor(0.4, 0.8, 1)
    page.bar:SetMinMaxValues(0, 1)
    local barBackground = page.bar:CreateTexture(nil, "BACKGROUND")
    barBackground:SetAllPoints()
    barBackground:SetColorTexture(0, 0, 0, 0.5)
    page.bar.text = page.bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    page.bar.text:SetPoint("CENTER")

    page.cancelButton = MakeButton(page, 100, CANCEL, function()
        ns.Comm.Cancel()
        UI.Refresh()
    end)
    page.cancelButton:SetPoint("TOP", 0, -244)

    return page
end

-- Shows the party buttons, the raid target button, or a note.
-- This runs 10 times a second, so it only changes what actually needs changing.
-- (Hiding and re-showing a button, even for an instant, makes the game drop a
-- click that's in progress.)
local function RefreshPartners(page, busy)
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

    for i, button in ipairs(page.partyButtons) do
        local name = names[i]
        if name and button.partner ~= name then
            button.partner = name
            button:SetText(name)
        end
        button:SetEnabled(not busy)
        button:SetShown(name ~= nil)
    end

    page.targetButton:SetEnabled(not busy)
    page.targetButton:SetShown(inRaid)

    if noteText then
        page.note:SetText(noteText)
    end
    page.note:SetShown(noteText ~= nil)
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

local function RefreshComparePage(page)
    local status = ns.Comm and ns.Comm.GetStatus()
    RefreshPartners(page, status ~= nil)

    if not status then
        page.bar:Hide()
        page.cancelButton:Hide()
        page.status:SetText(ns.Comm and ns.Comm.lastResult or "")
        return
    end

    page.bar:Show()
    page.cancelButton:Show()
    local who = status.partner
    if status.phase == "checking" then
        page.status:SetFormattedText("Checking that %s has Wait For Me...", who)
        ShowCountdown(page.bar, status, "Time left:")
    elseif status.phase == "asking" then
        page.status:SetFormattedText("Waiting for %s to accept...", who)
        ShowCountdown(page.bar, status, "Time left:")
    elseif status.phase == "answer" then
        page.status:SetFormattedText("%s wants to compare. Answer the popup.", who)
        ShowCountdown(page.bar, status, "Time left:")
    elseif status.phase == "sending" then
        page.status:SetFormattedText("Sending your quest list to %s...", who)
        ShowSendProgress(page.bar, status)
    else -- "waiting"
        page.status:SetFormattedText("Your list is sent. Waiting for %s's quest list...", who)
        ShowCountdown(page.bar, status, "Time left:")
    end
end

---------------------------------------------------------------------------
-- A partner's tab: the two quest lists
---------------------------------------------------------------------------

local function BuildListPage(f)
    local page = CreateFrame("Frame", nil, f)
    page:SetAllPoints()

    -- "Compared with Bob on Dec 12 at 20:15."
    page.header = page:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    page.header:SetPoint("TOPLEFT", 18, -62)
    page.header:SetWidth(WINDOW_WIDTH - 36)
    page.header:SetJustifyH("LEFT")

    -- Switches between "what you need" and "what they need".
    page.youButton = MakeButton(page, 200, "", function()
        UI.section = "you"
        UI.RenderList(true)
    end)
    page.youButton:SetPoint("TOPLEFT", 16, -80)
    page.themButton = MakeButton(page, 200, "", function()
        UI.section = "them"
        UI.RenderList(true)
    end)
    page.themButton:SetPoint("LEFT", page.youButton, "RIGHT", 8, 0)

    -- The list itself scrolls; the mouse wheel works on it.
    page.scroll = CreateFrame("ScrollFrame", "WaitForMeListScroll", page, "UIPanelScrollFrameTemplate")
    page.scroll:SetPoint("TOPLEFT", 16, -110)
    page.scroll:SetPoint("BOTTOMRIGHT", -36, 36)
    page.content = CreateFrame("Frame", nil, page.scroll)
    page.content:SetSize(LIST_WIDTH, 1)
    page.scroll:SetScrollChild(page.content)
    page.rows = {} -- text lines, reused each time the list is drawn

    -- What was left out of the list, and why.
    page.footer = page:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    page.footer:SetPoint("BOTTOMLEFT", 18, 16)
    page.footer:SetWidth(WINDOW_WIDTH - 36)
    page.footer:SetJustifyH("LEFT")

    return page
end

-- Returns text line number i of the list, making it if needed.
local function GetRow(page, i)
    local row = page.rows[i]
    if not row then
        row = page.content:CreateFontString(nil, "OVERLAY")
        row:SetJustifyH("LEFT")
        row:SetWordWrap(false)
        page.rows[i] = row
    end
    return row
end

-- Draws the open partner tab. resetScroll jumps back to the top of the list.
function UI.RenderList(resetScroll)
    if not (window and window:IsShown() and UI.selected) then
        return
    end
    local page = window.listPage
    local partner = UI.selected

    if not ns.QuestData.IsReady() then
        page.header:SetText("Questie is still loading its quest data. This takes a few seconds after login...")
        page.youButton:Hide()
        page.themButton:Hide()
        page.scroll:Hide()
        page.footer:SetText("")
        C_Timer.After(2, function()
            ns.Try(UI.RenderList)
        end)
        return
    end

    local result = ns.Compare.Build(partner)
    if not result then
        UI.selected = nil
        UI.ShowPage()
        return
    end

    page.header:SetFormattedText("Compared with %s on %s. Compare again to update their side.",
        partner, date("%b %d at %H:%M", result.time))
    page.youButton:SetFormattedText("You need (%d)", result.you.count)
    page.themButton:SetFormattedText("%s needs (%d)", partner, result.them.count)
    page.youButton:Show()
    page.themButton:Show()
    page.scroll:Show()
    -- The open section's button is drawn pressed.
    if UI.section == "you" then
        page.youButton:LockHighlight()
        page.themButton:UnlockHighlight()
    else
        page.themButton:LockHighlight()
        page.youButton:UnlockHighlight()
    end

    local side = result[UI.section]
    local n = 0
    local function AddLine(text, font, indent)
        n = n + 1
        local row = GetRow(page, n)
        row:SetFontObject(font)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", indent, -(n - 1) * ROW_HEIGHT)
        row:SetWidth(LIST_WIDTH - indent)
        row:SetText(text)
        row:Show()
    end

    if side.count == 0 then
        if UI.section == "you" then
            AddLine(("You've done everything %s has. Nice!"):format(partner), "GameFontHighlight", 0)
        else
            AddLine(("%s has done everything you have."):format(partner), "GameFontHighlight", 0)
        end
    end
    for _, group in ipairs(side.groups) do
        local label = group.isDungeon and (group.name .. " (dungeon)") or group.name
        AddLine(("%s (%d)"):format(label, #group.quests), "GameFontNormal", 0)
        for _, entry in ipairs(group.quests) do
            local quest = entry.quest
            local text = ("[%s] %s"):format(quest.level or "?", quest.name)
            if entry.note then
                text = text .. "  |cff999999(" .. entry.note .. ")|r"
            end
            AddLine(text, "GameFontHighlightSmall", 12)
        end
    end

    -- Hide lines left over from a longer list.
    for i = n + 1, #page.rows do
        page.rows[i]:Hide()
    end
    page.content:SetHeight(math.max(1, n * ROW_HEIGHT))
    if resetScroll then
        page.scroll:SetVerticalScroll(0)
    end

    local who = UI.section == "you" and "you" or partner
    page.footer:SetFormattedText("Left out: %d hidden or unknown quests, %d that %s can't do (race or class).",
        side.hidden, side.cantDo, who)
end

---------------------------------------------------------------------------
-- Tabs
---------------------------------------------------------------------------

-- Remakes the tab row: "Compare", then one tab per person you've compared with.
local function RefreshTabs()
    local f = window
    local labels = { "Compare" }
    for _, name in ipairs(ns.Compare.GetPartners()) do
        labels[#labels + 1] = name
    end

    local x = 12
    for i, label in ipairs(labels) do
        local tab = f.tabs[i]
        if not tab then
            tab = MakeButton(f, 80, "", function(self)
                UI.selected = self.partner
                UI.section = "you"
                UI.ShowPage()
            end)
            f.tabs[i] = tab
        end
        tab.partner = (i > 1) and label or nil
        tab:SetText(label)
        tab:SetWidth(math.max(70, tab:GetFontString():GetStringWidth() + 24))
        tab:ClearAllPoints()
        tab:SetPoint("TOPLEFT", x, -28)
        x = x + tab:GetWidth() + 4
        -- Tabs that don't fit are left off for now.
        tab:SetShown(x <= WINDOW_WIDTH)
        if tab.partner == UI.selected then
            tab:LockHighlight()
        else
            tab:UnlockHighlight()
        end
    end
    for i = #labels + 1, #f.tabs do
        f.tabs[i]:Hide()
    end
end

-- Shows the page for the selected tab.
function UI.ShowPage()
    if not window then
        return
    end
    RefreshTabs()
    if UI.selected then
        window.comparePage:Hide()
        window.listPage:Show()
        UI.RenderList(true)
    else
        window.listPage:Hide()
        window.comparePage:Show()
        UI.Refresh()
    end
end

---------------------------------------------------------------------------
-- The window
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

    f.tabs = {}
    f.comparePage = BuildComparePage(f)
    f.listPage = BuildListPage(f)

    f:SetScript("OnShow", function()
        f.comparePage.count:SetFormattedText("You have completed %d quests.", #ns.GetCompletedQuestIDs())
        ns.Try(UI.ShowPage)
    end)

    -- Keeps the countdown moving while the Compare tab is open.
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

-- Updates the Compare tab (called 10 times a second while it's open).
function UI.Refresh()
    if window and window:IsShown() and not UI.selected then
        RefreshComparePage(window.comparePage)
    end
end

function UI.Toggle()
    window = window or BuildWindow()
    window:SetShown(not window:IsShown())
end

-- Opens the window on a partner's tab (used when a compare finishes).
function UI.ShowPartner(partner)
    window = window or BuildWindow()
    UI.selected = partner
    UI.section = "you"
    if window:IsShown() then
        UI.ShowPage()
    else
        window:Show() -- OnShow draws the page
    end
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
            ns.Try(UI.Toggle)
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
-- Keeping the window current
---------------------------------------------------------------------------

local events = CreateFrame("Frame")
-- People joining or leaving the group change the party buttons.
events:RegisterEvent("GROUP_ROSTER_UPDATE")
-- Turning in, picking up or dropping a quest changes your lists.
events:RegisterEvent("QUEST_TURNED_IN")
events:RegisterEvent("QUEST_ACCEPTED")
events:RegisterEvent("QUEST_REMOVED")
events:SetScript("OnEvent", function(_, event)
    if event == "GROUP_ROSTER_UPDATE" then
        UI.Refresh()
    else
        -- The game updates its completed-quest list a moment after these events.
        C_Timer.After(1, function()
            ns.Try(UI.RenderList)
        end)
    end
end)
