-- Wait For Me: the minimap button, the main window, its tabs and the Compare tab.
--
-- The window has a row of tabs across the top:
--   "Compare"       - pick a group member to compare with, and watch it happen
--   "My list"       - the quests you've chosen to catch up on (see MyListPage.lua)
--   one per partner - your catch-up list from that person (see ListPage.lua)
--
-- The minimap button uses two shared libraries, fetched through LibStub:
--   LibDataBroker - describes our launcher (icon, tooltip, what a click does)
--   LibDBIcon     - draws that launcher as a draggable minimap button
-- We ship our own copies in Libs. If they fail to load, the window still opens with /wfm.

local addonName, ns = ...

local UI = {}
ns.UI = UI

-- Our own icon (a waving hand), shipped in the Media folder. The game reads the
-- .tga; the large .png beside it is the same picture for the README and GitHub.
local ICON = "Interface\\AddOns\\WaitForMe\\Media\\WaitForMe_icon"
-- The window starts at this size; drag its bottom-right corner to resize it.
-- The size you choose is saved.
local WINDOW_WIDTH, WINDOW_HEIGHT = 540, 620
local MIN_WIDTH, MIN_HEIGHT = 520, 420 -- narrower than this, the top row overlaps
local MAX_WIDTH, MAX_HEIGHT = 1000, 1200
local MAX_PARTY_BUTTONS = 4      -- a party has at most 4 other players
local REFRESH_INTERVAL = 0.1     -- seconds between countdown updates

local window       -- built the first time it's opened
-- The open tab: a partner's name, UI.MYLIST, or nil for the Compare tab.
-- (Player names can't contain "*", so this never clashes with a partner.)
UI.MYLIST = "*mylist*"
UI.selected = nil

-- Returns the window if it has been built, else nil.
function UI.GetWindow()
    return window
end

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

-- Makes a flat button (see Skin.lua). style "accent" is for a row's main action.
-- Errors in onClick are reported in chat.
function UI.MakeButton(parent, width, label, onClick, style)
    return ns.Skin.Button(parent, width, label, onClick, style)
end
local MakeButton = UI.MakeButton

-- Makes the window: a dark panel with a title bar, a close button, and a thin
-- line under the tabs.
local function MakeWindowFrame()
    local frame = CreateFrame("Frame", "WaitForMeWindow", UIParent)
    ns.Skin.Panel(frame)

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 14, -9)
    title:SetText("Wait For Me")
    ns.Skin.Color(title, "accent")

    local close = ns.Skin.CloseButton(frame)
    close:SetPoint("TOPRIGHT", -6, -6)

    ns.Skin.Divider(frame, 54) -- under the tabs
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
    ns.Skin.Color(page.compareLabel, "muted")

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
    -- (Text and the bar are pinned to both sides, so they stretch with the window.)
    page.note = page:CreateFontString(nil, "OVERLAY", "GameFontDisable")
    page.note:SetPoint("TOPLEFT", 20, -116)
    page.note:SetPoint("TOPRIGHT", -20, -116)
    page.note:SetJustifyH("LEFT")

    -- What's happening right now, or how the last compare ended.
    page.status = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    page.status:SetPoint("TOPLEFT", 20, -180)
    page.status:SetPoint("TOPRIGHT", -20, -180)
    page.status:SetJustifyH("LEFT")

    -- The bar shows a countdown while waiting, and how much is sent while sending.
    page.bar = CreateFrame("StatusBar", nil, page)
    page.bar:SetHeight(18)
    page.bar:SetPoint("TOPLEFT", 20, -216)
    page.bar:SetPoint("TOPRIGHT", -20, -216)
    page.bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8") -- flat, in the accent color
    page.bar:SetStatusBarColor(ns.Skin.Accent())
    page.bar:SetMinMaxValues(0, 1)
    ns.Skin.Fill(page.bar, ns.Skin.colors.input)
    ns.Skin.Border(page.bar)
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
        noteText = "Comparing is off because AceComm didn't load."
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
-- Tabs
---------------------------------------------------------------------------

-- Remakes the tab row: "Compare", "My list", then one tab per person you've
-- compared with.
local function RefreshTabs()
    local f = window
    local labels = { "Compare", "My list" }
    local keys = { false, UI.MYLIST } -- what each tab opens (false: Compare)
    -- "My list (9)": how many quests on it are left to do.
    local done, total = ns.MyList.Progress()
    if total > done then
        labels[2] = ("My list (%d)"):format(total - done)
    end
    for _, name in ipairs(ns.Compare.GetPartners()) do
        labels[#labels + 1] = name
        keys[#keys + 1] = name
    end

    local x = 10
    for i, label in ipairs(labels) do
        local tab = f.tabs[i]
        if not tab then
            tab = ns.Skin.Tab(f, "", function(self)
                UI.selected = self.partner
                UI.ShowPage()
            end)
            tab.onClose = function(self)
                UI.ClosePartner(self.partner)
            end
            f.tabs[i] = tab
        end
        tab.partner = keys[i] or nil
        -- Partner tabs can be closed; Compare and My list always stay.
        tab:SetClosable(tab.partner ~= nil and tab.partner ~= UI.MYLIST)
        tab:SetLabel(label)
        tab:ClearAllPoints()
        tab:SetPoint("TOPLEFT", x, -30)
        x = x + tab:GetWidth() + 2
        -- Tabs that don't fit are left off for now (a wider window fits more).
        tab:SetShown(x <= f:GetWidth())
        tab:SetSelected(tab.partner == UI.selected)
    end
    for i = #labels + 1, #f.tabs do
        f.tabs[i]:Hide()
    end
end

-- Updates the tab row (e.g. the count on "My list") if the window is open.
function UI.RefreshTabs()
    if window and window:IsShown() then
        RefreshTabs()
    end
end

-- Closes a person's tab by forgetting your saved compare with them.
-- Comparing with them again brings the tab back.
function UI.ClosePartner(partner)
    if not partner then
        return
    end
    ns.Compare.Forget(partner)
    if UI.selected == partner then
        UI.selected = nil -- back to the Compare tab
    end
    ns.Print(("Closed %s's tab. Compare with them again any time to bring it back."):format(partner))
    UI.ShowPage()
end

-- Shows the page for the selected tab.
function UI.ShowPage()
    if not window then
        return
    end
    RefreshTabs()
    if UI.selected == UI.MYLIST then
        window.comparePage:Hide()
        window.listPage:Hide()
        window.myListPage:Show()
        UI.RenderMyList(true)
    elseif UI.selected then
        window.comparePage:Hide()
        window.myListPage:Hide()
        window.listPage:Show()
        UI.RenderList(true)
    else
        window.listPage:Hide()
        window.myListPage:Hide()
        UI.HideFilters()
        if UI.HideQuestInfo then
            UI.HideQuestInfo()
        end
        window.comparePage:Show()
        UI.Refresh()
    end
end

---------------------------------------------------------------------------
-- The right-click menu
---------------------------------------------------------------------------

local MENU_WIDTH = 170
local menu -- built the first time it's needed

-- Shows a small menu at the mouse. items is a list of
-- { label = "Add to My list", action = function }. Clicking one runs it and
-- closes the menu; so does clicking anywhere else, or pressing Escape.
function UI.ShowMenu(title, items)
    if not menu then
        menu = CreateFrame("Frame", "WaitForMeMenu", UIParent)
        menu:SetFrameStrata("FULLSCREEN_DIALOG")
        menu:SetClampedToScreen(true)
        menu:EnableMouse(true)
        ns.Skin.Panel(menu, ns.Skin.colors.panel)
        menu.title = menu:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
        menu.title:SetPoint("TOPLEFT", 8, -7)
        menu.title:SetPoint("TOPRIGHT", -8, -7)
        menu.title:SetJustifyH("LEFT")
        menu.title:SetWordWrap(false)
        ns.Skin.Color(menu.title, "accent")
        menu.buttons = {}
        tinsert(UISpecialFrames, "WaitForMeMenu") -- Escape closes it
        -- A click anywhere outside the menu closes it. (Older clients don't have
        -- this event, so we ask carefully.)
        pcall(menu.RegisterEvent, menu, "GLOBAL_MOUSE_DOWN")
        menu:SetScript("OnEvent", function(self)
            if self:IsShown() and not self:IsMouseOver() then
                self:Hide()
            end
        end)
        -- It also closes after the mouse has been away from it for a moment.
        menu:SetScript("OnUpdate", function(self, elapsed)
            if self:IsMouseOver(8, -8, -8, 8) then
                self.away = 0
            else
                self.away = (self.away or 0) + elapsed
                if self.away > 1.5 then
                    self:Hide()
                end
            end
        end)
    end
    menu.away = 0

    menu.title:SetText(title or "")
    for i, item in ipairs(items) do
        local button = menu.buttons[i]
        if not button then
            button = MakeButton(menu, MENU_WIDTH - 12, "", function(self)
                menu:Hide()
                if self.action then
                    self.action()
                end
            end)
            button:SetHeight(20)
            button:SetPoint("TOPLEFT", 6, -22 - (i - 1) * 22)
            menu.buttons[i] = button
        end
        button:SetText(item.label)
        button.action = item.action
        button:Show()
    end
    for i = #items + 1, #menu.buttons do
        menu.buttons[i]:Hide()
    end
    menu:SetSize(MENU_WIDTH, 22 + #items * 22 + 6)

    -- Open with its top left corner at the mouse.
    local x, y = GetCursorPosition()
    local scale = UIParent:GetEffectiveScale()
    menu:ClearAllPoints()
    menu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / scale - 4, y / scale + 4)
    menu:Show()
end

function UI.HideMenu()
    if menu then
        menu:Hide()
    end
end

---------------------------------------------------------------------------
-- The window
---------------------------------------------------------------------------

-- Adds a grip to the bottom-right corner that resizes the window when dragged,
-- and saves the new size.
local function AddResizeGrip(f)
    f:SetResizable(true)
    if f.SetResizeBounds then
        f:SetResizeBounds(MIN_WIDTH, MIN_HEIGHT, MAX_WIDTH, MAX_HEIGHT)
    elseif f.SetMinResize then -- older clients
        f:SetMinResize(MIN_WIDTH, MIN_HEIGHT)
        f:SetMaxResize(MAX_WIDTH, MAX_HEIGHT)
    end

    local grip = CreateFrame("Button", nil, f)
    grip:SetSize(16, 16)
    grip:SetPoint("BOTTOMRIGHT", -4, 4)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
    grip:SetScript("OnMouseDown", function()
        f:StartSizing("BOTTOMRIGHT")
    end)
    grip:SetScript("OnMouseUp", function()
        f:StopMovingOrSizing()
        WaitForMeDB.window = { width = f:GetWidth(), height = f:GetHeight() }
        ns.Try(UI.ShowPage)
    end)
end

local function BuildWindow()
    local f = MakeWindowFrame()
    local saved = WaitForMeDB.window
    f:SetSize(math.max(MIN_WIDTH, saved and saved.width or WINDOW_WIDTH),
        math.max(MIN_HEIGHT, saved and saved.height or WINDOW_HEIGHT))
    f:SetPoint("CENTER")
    f:SetFrameStrata("DIALOG")
    f:SetClampedToScreen(true)
    f:SetMovable(true)
    f:EnableMouse(true)
    f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving)
    f:SetScript("OnDragStop", f.StopMovingOrSizing)
    AddResizeGrip(f)
    f:Hide()
    -- Lets the Escape key close the window, like the game's own windows.
    tinsert(UISpecialFrames, "WaitForMeWindow")

    f.tabs = {}
    f.comparePage = BuildComparePage(f)
    f.listPage = UI.BuildListPage(f)
    f.myListPage = UI.BuildMyListPage(f)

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
        ns.Print("The minimap button couldn't load its library (LibDBIcon). Type /wfm to open the window.")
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
-- Turning in, picking up or dropping a quest changes your list.
events:RegisterEvent("QUEST_TURNED_IN")
events:RegisterEvent("QUEST_ACCEPTED")
events:RegisterEvent("QUEST_REMOVED")
-- Finishing a quest's objectives makes it "ready to turn in". The game sends this
-- one very often, so the list redraws at most once a second.
events:RegisterEvent("QUEST_LOG_UPDATE")
-- Levelling up moves the default level range.
events:RegisterEvent("PLAYER_LEVEL_UP")
-- Moving to a new zone puts that zone first in the list.
events:RegisterEvent("ZONE_CHANGED_NEW_AREA")

local redrawPending = false
events:SetScript("OnEvent", function(_, event)
    if event == "GROUP_ROSTER_UPDATE" then
        UI.Refresh() -- the party buttons on the Compare tab
    end
    -- People joining or leaving also change My list's group line.
    if not redrawPending then
        -- The game updates its quest lists and your level a moment after these events.
        redrawPending = true
        C_Timer.After(1, function()
            redrawPending = false
            ns.Try(UI.RenderList) -- draws whichever list tab is open
            ns.Try(UI.RefreshTabs) -- "My list (9)" counts down as you turn quests in
        end)
    end
end)
