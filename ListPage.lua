-- Wait For Me: a partner's tab. Shows what you can share with that person,
-- the quest list between you, the level range boxes, and the Filters panel
-- beside the window.

local addonName, ns = ...
local UI = ns.UI

local LINE_HEIGHT = 18                    -- one line of text in the list
local NOTES_HEIGHT = 16                   -- the notes line under a quest
-- Notes colors are kept neutral (white and grey) so they never look like a
-- class color; only player names are colored.
local NOTES_COLOR = { 0.95, 0.95, 0.95 }  -- status lines: "Savvy: in your log"
local EXTRA_COLOR = "|cffb0b0b0"          -- extra info: "leads to ...", "needs ..."
local BUTTON_WIDTH = 52                   -- the small buttons on list rows
local FILTERS_WIDTH = 240
local MAX_HIDDEN_ZONES_SHOWN = 12         -- in the Filters panel

local page    -- the partner tab, built with the window
local filters -- the Filters panel, built the first time it's opened
local QuestButtons -- defined below, used while drawing the list

---------------------------------------------------------------------------
-- Level range boxes
---------------------------------------------------------------------------

-- Makes a small number box. `key` is "minLevel" or "maxLevel" in the settings.
-- Typing a number and pressing Enter (or clicking away) saves it;
-- emptying the box goes back to following your level. Escape undoes the typing.
local function MakeLevelBox(parent, key)
    local box = ns.Skin.EditBox(parent, 34)
    box:SetNumeric(true)
    box:SetMaxLetters(2)
    box:SetJustifyH("CENTER")

    box:SetScript("OnEnterPressed", function(self)
        self:ClearFocus() -- saving happens in OnEditFocusLost
    end)
    box:SetScript("OnEscapePressed", function(self)
        self.undo = true
        self:ClearFocus()
    end)
    box:SetScript("OnTabPressed", function(self)
        self:ClearFocus()
        if self.next then
            self.next:SetFocus()
        end
    end)
    box:SetScript("OnEditFocusLost", function(self)
        ns.Try(function()
            if not self.undo then
                ns.Compare.GetSettings()[key] = tonumber(self:GetText())
            end
            self.undo = nil
            UI.RenderList()
        end)
    end)
    return box
end

---------------------------------------------------------------------------
-- Building the page
---------------------------------------------------------------------------

function UI.BuildListPage(f)
    page = CreateFrame("Frame", nil, f)
    page:SetAllPoints()

    -- "Compared with Bob on Dec 12 at 20:15."
    page.header = page:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    page.header:SetPoint("TOPLEFT", 18, -62)
    page.header:SetPoint("TOPRIGHT", -18, -62) -- stretches with the window
    page.header:SetJustifyH("LEFT")

    -- Levels [ 9 ] to [ 20 ]  [Reset]          [Filters]
    page.levelsLabel = page:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    page.levelsLabel:SetPoint("TOPLEFT", 18, -88)
    page.levelsLabel:SetText("Levels")
    ns.Skin.Color(page.levelsLabel, "muted")
    page.minBox = MakeLevelBox(page, "minLevel")
    page.minBox:SetPoint("LEFT", page.levelsLabel, "RIGHT", 12, 0)
    page.toLabel = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    page.toLabel:SetPoint("LEFT", page.minBox, "RIGHT", 6, 0)
    page.toLabel:SetText("to")
    page.maxBox = MakeLevelBox(page, "maxLevel")
    page.maxBox:SetPoint("LEFT", page.toLabel, "RIGHT", 10, 0)
    page.minBox.next, page.maxBox.next = page.maxBox, page.minBox
    page.resetButton = UI.MakeButton(page, 60, "Reset", function()
        local settings = ns.Compare.GetSettings()
        settings.minLevel, settings.maxLevel = nil, nil
        UI.RenderList()
    end)
    page.resetButton:SetPoint("LEFT", page.maxBox, "RIGHT", 8, 0)

    page.filtersButton = UI.MakeButton(page, 80, "Filters", function()
        UI.ToggleFilters()
    end)
    page.filtersButton:SetPoint("TOPRIGHT", -18, -84)

    -- Search: typing narrows both lists to quests or zones whose name contains it.
    local search = ns.Skin.EditBox(page, 160, "Search")
    search:SetPoint("RIGHT", page.filtersButton, "LEFT", -8, 0)
    search:HookScript("OnTextChanged", function()
        ns.Try(UI.RenderList, true)
    end)
    search:HookScript("OnEnterPressed", search.ClearFocus)
    search:HookScript("OnEscapePressed", search.ClearFocus)
    page.search = search

    -- "3 to share, 42 in the quest list"
    page.title = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    page.title:SetPoint("TOPLEFT", 18, -117)
    ns.Skin.Color(page.title, "muted")

    -- Open or close every chain in the list at once.
    page.collapseAll = UI.MakeButton(page, 90, "Collapse all", function()
        local closed = ns.Compare.GetSettings().closedChains
        for _, key in ipairs(page.chainKeys or {}) do
            closed[key] = true
        end
        UI.RenderList()
    end)
    page.collapseAll:SetPoint("TOPRIGHT", -18, -112)
    page.expandAll = UI.MakeButton(page, 90, "Expand all", function()
        local closed = ns.Compare.GetSettings().closedChains
        for _, key in ipairs(page.chainKeys or {}) do
            closed[key] = nil
        end
        UI.RenderList()
    end)
    page.expandAll:SetPoint("RIGHT", page.collapseAll, "LEFT", -4, 0)

    -- The list itself scrolls; the mouse wheel works on it.
    ns.Skin.Divider(page, 138, 10, 10)
    page.scroll = ns.Skin.ScrollFrame(page)
    page.scroll:SetPoint("TOPLEFT", 16, -146)
    page.scroll:SetPoint("BOTTOMRIGHT", -28, 40)
    page.content = page.scroll.content -- its width is set each time the list is drawn
    local bottomLine = ns.Skin.Divider(page, 0) -- above the footer
    bottomLine:ClearAllPoints()
    bottomLine:SetPoint("BOTTOMLEFT", 10, 34)
    bottomLine:SetPoint("BOTTOMRIGHT", -10, 34)
    page.rows = {} -- reused each time the list is drawn

    -- What was left out of the list, and why.
    page.footer = page:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    page.footer:SetPoint("BOTTOMLEFT", 18, 14)
    page.footer:SetPoint("BOTTOMRIGHT", -24, 14)
    page.footer:SetJustifyH("LEFT")

    page:SetScript("OnHide", function()
        UI.HideFilters()
    end)

    return page
end

-- Returns row number i of the list, making it if needed. A row is a line of
-- text, optional notes underneath, and an optional button on the right
-- ("Hide" on zone headings, "Share" on quests you can share).
local function GetRow(i)
    local row = page.rows[i]
    if not row then
        row = CreateFrame("Frame", nil, page.content)
        row.text = row:CreateFontString(nil, "OVERLAY")
        row.text:SetPoint("TOPLEFT")
        row.text:SetJustifyH("LEFT")
        row.text:SetWordWrap(true) -- long names wrap onto a second line
        row.notes = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        row.notes:SetTextColor(unpack(NOTES_COLOR))
        row.notes:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 12, -2)
        row.notes:SetJustifyH("LEFT")
        row.notes:SetWordWrap(true) -- long notes too
        -- Up to two buttons on the right. What each does is set each time the
        -- row is drawn (button.action).
        row.buttons = {}
        for b = 1, 2 do
            local button = UI.MakeButton(row, BUTTON_WIDTH, "", function(self)
                if self.action then
                    self.action()
                end
            end)
            button:SetHeight(20)
            if b == 1 then
                button:SetPoint("TOPRIGHT", row, "TOPRIGHT", 0, 0)
            else
                button:SetPoint("RIGHT", row.buttons[b - 1], "LEFT", -2, 0)
            end
            row.buttons[b] = button
        end
        -- Clickable lines: chains open and close; some lines run a function instead.
        row:SetScript("OnMouseUp", function(self)
            if type(self.chainKey) == "function" then
                ns.Try(self.chainKey)
            elseif self.chainKey then
                ns.Try(function()
                    local closed = ns.Compare.GetSettings().closedChains
                    closed[self.chainKey] = (not closed[self.chainKey]) or nil
                    UI.RenderList()
                end)
            end
        end)
        page.rows[i] = row
    end
    return row
end

---------------------------------------------------------------------------
-- Drawing the list
---------------------------------------------------------------------------

-- 12 -> "12"; unknown or 0 -> "?"
local function LevelText(level)
    return (level and level > 0) and tostring(level) or "?"
end

-- Turns a list entry into its text: "[12] Unending Torment (step 2)".
-- Inside an open chain the name is left out, since the chain line shows it.
local function QuestText(entry, insideChain)
    local quest = entry.quest
    local text = "[" .. LevelText(quest.level) .. "] "
    if insideChain then
        if entry.step == "any order" then
            text = text .. "Step (any order)"
        else
            text = text .. (entry.step and (entry.step:gsub("^%l", string.upper)) or quest.name)
        end
    else
        text = text .. quest.name
        if entry.step then
            text = text .. " |cffcccccc(" .. entry.step .. ")|r"
        end
    end
    return text
end

-- Turns a chain into its line: "[+] [20-24] Unending Torment (4 steps)".
local function ChainText(chain, isOpen)
    local levels = LevelText(chain.level)
    if chain.maxLevel and chain.maxLevel > chain.level then
        levels = levels .. "-" .. chain.maxLevel
    end
    return ("%s[%s]|r [%s] %s |cffcccccc(%d steps)|r"):format(
        ns.Skin.AccentCode(), isOpen and "-" or "+", levels, chain.name, #chain.steps)
end

-- The game's green ready-check tick and red cross, drawn inside text.
local CHECK_MARK = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14:14|t"
local CROSS_MARK = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:14:14|t"

-- The list being drawn right now (names and class colors come from it).
local current

-- "Savvy" in her class color. classFile is e.g. "DRUID"; unknown classes stay white.
local function ClassColoredName(name, classFile)
    local color = classFile and RAID_CLASS_COLORS and RAID_CLASS_COLORS[classFile]
    if not color then
        return name
    end
    return ("|cff%02x%02x%02x%s|r"):format(color.r * 255, color.g * 255, color.b * 255, name)
end

-- Grey text for extra info, so it reads apart from the status lines.
local function Extra(text)
    return EXTRA_COLOR .. text .. "|r"
end

-- The lines under a quest:
--   Savvy: in your log                (white, name in class color)
--   Divinley: (check) completed
--   • needs steps 1-3 first           (grey, one line per extra note)
--   • leads to Wenikee Boltbucket
local function NotesText(entry)
    local lines = {
        ClassColoredName(current.me, current.myClassFile) .. ": " .. entry.mine,
        ClassColoredName(current.partner, current.theirClassFile) .. ": "
            .. (entry.done and (CHECK_MARK .. " ") or "") .. entry.theirs,
    }
    for _, note in ipairs(entry.notes) do
        table.insert(lines, Extra("• " .. note))
    end
    return table.concat(lines, "\n")
end

-- What the Go button points the TomTom arrow at, from where you stand on a quest.
local function ArrowStage(entry)
    if entry.mine == "ready to turn in" then
        return "turnin"
    elseif entry.mine == "in your log" then
        return "doing"
    end
    return "pickup"
end

local ARROW_MESSAGES = {
    pickup = "TomTom arrow set: pick up %s from %s.",
    doing = "TomTom arrow set to your next objective for %s.",
    turnin = "TomTom arrow set: turn in %s to %s.",
}

-- The buttons on a quest row: Go (a TomTom arrow, only if TomTom is installed)
-- and Info (the quest's details, in our own window).
function QuestButtons(entry)
    local quest = entry.quest
    local buttons = {
        { label = "Info", action = function()
            if not ns.QuestData.ShowInfo(quest.id, NotesText(entry)) then
                ns.Print("The quest info window is coming in the next update.")
            end
        end },
    }
    if ns.QuestData.CanSetArrow() then
        table.insert(buttons, 1, { label = "Go", style = "accent", action = function()
            local stage = ArrowStage(entry)
            local ok, place = ns.QuestData.SetArrow(quest.id, stage)
            if not ok then
                ns.Print("Couldn't find where to go for %s. It may start from an item or have no known location.",
                    quest.name)
            elseif stage == "doing" and not place then
                ns.Print(ARROW_MESSAGES.doing, quest.name)
            else
                ns.Print(ARROW_MESSAGES[stage] or ARROW_MESSAGES.turnin, quest.name, place or "the quest giver")
            end
        end })
    end
    return buttons
end

-- True if any of the texts contains the search query (an empty search matches everything).
local function Matches(query, ...)
    if query == "" then
        return true
    end
    for i = 1, select("#", ...) do
        local text = select(i, ...)
        if text and text:lower():find(query, 1, true) then
            return true
        end
    end
    return false
end

-- Narrows the zone groups to what the search matches. A zone whose name matches
-- keeps all its quests. Returns the groups to draw and how many quests are in them.
local function SearchGroups(groups, query)
    if query == "" then
        local count = 0
        for _, group in ipairs(groups) do
            count = count + group.count
        end
        return groups, count
    end
    local shown, count = {}, 0
    for _, group in ipairs(groups) do
        local items, quests = {}, 0
        for _, item in ipairs(group.items) do
            local name = item.isChain and item.name or item.quest.name
            if Matches(query, group.name, name) then
                table.insert(items, item)
                quests = quests + (item.isChain and #item.steps or 1)
            end
        end
        if #items > 0 then
            table.insert(shown, { name = group.name, kind = group.kind, isHere = group.isHere,
                count = quests, items = items })
            count = count + quests
        end
    end
    return shown, count
end

-- Draws the open partner tab. resetScroll jumps back to the top of the list.
function UI.RenderList(resetScroll)
    local window = UI.GetWindow()
    if not (window and window:IsShown() and UI.selected and page) then
        return
    end
    local partner = UI.selected

    if not ns.QuestData.IsReady() then
        page.header:SetText("Wait For Me's quest data didn't load. Try reinstalling the addon.")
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
    current = result

    page.header:SetFormattedText("Compared with %s on %s. Compare again to update their side.",
        partner, date("%b %d at %H:%M", result.time))
    -- Don't overwrite a box while someone is typing in it.
    local minLevel, maxLevel = ns.Compare.GetLevelRange()
    if not page.minBox:HasFocus() then
        page.minBox:SetText(minLevel)
    end
    if not page.maxBox:HasFocus() then
        page.maxBox:SetText(maxLevel)
    end
    -- What's typed in the search box, if anything.
    local query = strtrim(page.search:GetText() or ""):lower()

    -- Split the share list: ones you can share now, and ones you can't yet.
    local canShare, cantShare = {}, {}
    for _, item in ipairs(ns.Compare.BuildShare(partner)) do
        if Matches(query, item.name, item.quest and item.quest.group) then
            table.insert(item.canShare and canShare or cantShare, item)
        end
    end
    local groups, shownCount = SearchGroups(result.groups, query)
    if query ~= "" then
        page.title:SetFormattedText("Search: %d to share, %d in the quest list", #canShare, shownCount)
    else
        page.title:SetFormattedText("%d to share, %d in the quest list", #canShare, shownCount)
    end
    page.scroll:Show()

    -- The list is as wide as the scroll area, which stretches with the window.
    local listWidth = page.scroll:GetWidth()
    if listWidth < 100 then
        listWidth = window:GetWidth() - 52
    end
    page.content:SetWidth(listWidth)

    local n, y = 0, 0
    page.chainKeys = {} -- every chain in the list, for Expand all / Collapse all
    -- Adds one row at the current height and moves down past it.
    -- buttons, if given, is a list of up to two { label = "Share", action = function },
    -- right to left.
    local function AddRow(text, font, indent, notes, buttons, chainKey)
        n = n + 1
        local row = GetRow(n)
        row.chainKey = chainKey
        row:EnableMouse(chainKey ~= nil)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", indent, -y)
        row:SetSize(listWidth - indent, LINE_HEIGHT)
        local buttonSpace = buttons and (#buttons * (BUTTON_WIDTH + 2) + 6) or 0
        row.text:SetFontObject(font)
        -- Big section headings in the accent color, everything else in plain text color.
        ns.Skin.Color(row.text, font == "GameFontNormalHuge" and "accent" or "text")
        row.text:SetWidth(listWidth - indent - buttonSpace)
        row.text:SetText(text)
        row.notes:SetWidth(listWidth - indent - 12 - buttonSpace)
        row.notes:SetText(notes or "")
        row.notes:SetShown(notes ~= nil)
        for b, button in ipairs(row.buttons) do
            local spec = buttons and buttons[b]
            if spec then
                button:SetText(spec.label)
                button:SetStyle(spec.style)
                button.action = spec.action
            end
            button:SetShown(spec ~= nil)
        end
        row:Show()
        -- Move down past this row, however many lines its text wrapped onto.
        local height = math.max(LINE_HEIGHT, math.ceil(row.text:GetStringHeight()) + 4)
        if notes then
            height = height + math.max(NOTES_HEIGHT, math.ceil(row.notes:GetStringHeight()) + 4)
        end
        row:SetHeight(height)
        y = y + height
    end

    -- Section 1: quests in your log you can share with them now, with Share buttons.
    AddRow(("Share with %s (%d)"):format(partner, #canShare), "GameFontNormalHuge", 0)
    if #canShare == 0 then
        AddRow(("Nothing in your log you can share with %s right now."):format(partner),
            "GameFontHighlight", 12)
    end
    for _, item in ipairs(canShare) do
        AddRow(("[%s] %s"):format(LevelText(item.level), item.name), "GameFontHighlight", 12,
            CHECK_MARK .. " can share", { {
                label = "Share",
                style = "accent",
                action = function()
                    ns.ShareQuest(item.id, item.name)
                end,
            } })
    end

    -- Quests they need but you can't share yet, and why. Click the line to open it.
    -- Starts closed, to save space.
    if #cantShare > 0 then
        local settings = ns.Compare.GetSettings()
        local isOpen = settings.cantShareOpen
        AddRow(("%s[%s]|r Can't share yet (%d)"):format(ns.Skin.AccentCode(), isOpen and "-" or "+", #cantShare),
            "GameFontHighlight", 12, nil, nil, function()
                settings.cantShareOpen = not settings.cantShareOpen or nil
                UI.RenderList()
            end)
        if isOpen then
            for _, item in ipairs(cantShare) do
                AddRow(("[%s] %s"):format(LevelText(item.level), item.name), "GameFontHighlight", 32,
                    CROSS_MARK .. " " .. Extra(item.reason))
            end
        end
    end

    -- Section 2: every quest one of you has that the other hasn't finished, by zone.
    y = y + 14
    AddRow(("Quest list (%d)"):format(shownCount), "GameFontNormalHuge", 0)
    if shownCount == 0 then
        if query ~= "" then
            AddRow("No quests or zones match your search.", "GameFontHighlight", 12)
        else
            AddRow(("Nothing between you and %s with these filters. You're caught up!"):format(partner),
                "GameFontHighlight", 12)
        end
    end
    for _, group in ipairs(groups) do
        y = y + 4 -- a little space above each heading
        local label = group.name
        if group.kind == "dungeon" then
            label = label .. " (dungeon)"
        end
        if group.isHere then
            label = label .. " " .. ns.Skin.AccentCode() .. "(you're here)|r"
        end
        AddRow(("%s (%d)"):format(label, group.count), "GameFontNormalLarge", 0, nil, { {
            label = "Hide",
            action = function()
                ns.Compare.GetSettings().hiddenGroups[group.name] = true
                UI.RenderList()
                UI.RefreshFilters()
            end,
        } })
        local closedChains = ns.Compare.GetSettings().closedChains
        for _, item in ipairs(group.items) do
            if item.isChain then
                table.insert(page.chainKeys, item.key)
                local isOpen = not closedChains[item.key]
                -- A closed chain shows the notes of its first step left, so you see where you are.
                local first = item.steps[1]
                local closedNotes = NotesText(first)
                if first.step then
                    closedNotes = Extra("Next, " .. first.step .. ":") .. "\n" .. closedNotes
                end
                AddRow(ChainText(item, isOpen), "GameFontHighlight", 12,
                    (not isOpen) and closedNotes or nil, nil, item.key)
                if isOpen then
                    for _, step in ipairs(item.steps) do
                        AddRow(QuestText(step, true), "GameFontHighlight", 32, NotesText(step),
                            QuestButtons(step))
                    end
                end
            else
                AddRow(QuestText(item), "GameFontHighlight", 12, NotesText(item), QuestButtons(item))
            end
        end
    end

    -- The Expand all / Collapse all buttons only make sense when there are chains.
    page.expandAll:SetShown(#page.chainKeys > 0)
    page.collapseAll:SetShown(#page.chainKeys > 0)

    -- Hide rows left over from a longer list.
    for i = n + 1, #page.rows do
        page.rows[i]:Hide()
    end
    page.content:SetHeight(math.max(1, y))
    if resetScroll then
        page.scroll:ScrollToTop()
    end

    page.footer:SetFormattedText("Not shown: %d outside your levels or filters, %d for other races or classes, %d hidden game markers.",
        result.filtered, result.cantDo, result.unknown)
end

---------------------------------------------------------------------------
-- The Filters panel (opens beside the window)
---------------------------------------------------------------------------

local function BuildFilters()
    local window = UI.GetWindow()
    filters = CreateFrame("Frame", "WaitForMeFilters", window)
    filters:SetWidth(FILTERS_WIDTH)
    filters:SetPoint("TOPLEFT", window, "TOPRIGHT", 4, 0)
    filters:SetPoint("BOTTOMLEFT", window, "BOTTOMRIGHT", 4, 0) -- as tall as the window
    ns.Skin.Panel(filters, ns.Skin.colors.panel)
    filters:EnableMouse(true)
    filters:Hide()

    local title = filters:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOPLEFT", 16, -12)
    title:SetText("Filters")
    ns.Skin.Color(title, "accent")

    local close = ns.Skin.CloseButton(filters)
    close:SetPoint("TOPRIGHT", -6, -6)
    ns.Skin.Divider(filters, 36)

    local kindsLabel = filters:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    kindsLabel:SetPoint("TOPLEFT", 16, -50)
    kindsLabel:SetText("Show these kinds of quests:")
    ns.Skin.Color(kindsLabel, "muted")

    -- One checkbox per kind of quest.
    filters.checks = {}
    for i, kind in ipairs(ns.Compare.KINDS) do
        local check = ns.Skin.CheckButton(filters)
        check:SetPoint("TOPLEFT", 18, -72 - (i - 1) * 24)
        check.kind = kind.key
        local label = filters:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        label:SetPoint("LEFT", check, "RIGHT", 8, 0)
        label:SetText(kind.label)
        check:SetScript("OnClick", function(self)
            ns.Try(function()
                ns.Compare.GetSettings().kinds[self.kind] = self:GetChecked() and true or false
                UI.RenderList(true)
            end)
        end)
        filters.checks[i] = check
    end

    local hiddenTop = -72 - #ns.Compare.KINDS * 24 - 14
    local hiddenLabel = filters:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    hiddenLabel:SetPoint("TOPLEFT", 16, hiddenTop)
    hiddenLabel:SetText("Hidden zones:")
    ns.Skin.Color(hiddenLabel, "muted")

    filters.noneHidden = filters:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    filters.noneHidden:SetPoint("TOPLEFT", 18, hiddenTop - 20)
    filters.noneHidden:SetWidth(FILTERS_WIDTH - 36)
    filters.noneHidden:SetJustifyH("LEFT")
    filters.noneHidden:SetText("None. Click Hide on a zone heading to hide it.")

    -- One line per hidden zone, with a Show button to bring it back.
    filters.hiddenRows = {}
    for i = 1, MAX_HIDDEN_ZONES_SHOWN do
        local row = CreateFrame("Frame", nil, filters)
        row:SetSize(FILTERS_WIDTH - 36, 20)
        row:SetPoint("TOPLEFT", 18, hiddenTop - 18 - (i - 1) * 22)
        row.show = UI.MakeButton(row, 50, "Show", function(self)
            ns.Compare.GetSettings().hiddenGroups[self.group] = nil
            UI.RefreshFilters()
            UI.RenderList()
        end)
        row.show:SetHeight(18)
        row.show:SetPoint("RIGHT")
        row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
        row.text:SetPoint("LEFT")
        row.text:SetPoint("RIGHT", row.show, "LEFT", -4, 0)
        row.text:SetJustifyH("LEFT")
        row.text:SetWordWrap(false)
        filters.hiddenRows[i] = row
    end
    filters.more = filters:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    filters.more:SetPoint("TOPLEFT", 18, hiddenTop - 22 - MAX_HIDDEN_ZONES_SHOWN * 22)
end

-- Updates the Filters panel's checkboxes and hidden zones, if it's open.
function UI.RefreshFilters()
    if not (filters and filters:IsShown()) then
        return
    end
    for _, check in ipairs(filters.checks) do
        check:SetChecked(ns.Compare.IsKindShown(check.kind))
    end

    local hidden = {}
    for name in pairs(ns.Compare.GetSettings().hiddenGroups) do
        hidden[#hidden + 1] = name
    end
    table.sort(hidden)
    for i, row in ipairs(filters.hiddenRows) do
        local name = hidden[i]
        if name then
            row.text:SetText(name)
            row.show.group = name
        end
        row:SetShown(name ~= nil)
    end
    filters.noneHidden:SetShown(#hidden == 0)
    local extra = #hidden - MAX_HIDDEN_ZONES_SHOWN
    filters.more:SetText(extra > 0 and ("...and %d more"):format(extra) or "")
end

function UI.ToggleFilters()
    if not filters then
        BuildFilters()
    end
    if not filters:IsShown() and UI.HideQuestInfo then
        UI.HideQuestInfo() -- Filters and Info share the spot beside the window
    end
    filters:SetShown(not filters:IsShown())
    UI.RefreshFilters()
end

function UI.HideFilters()
    if filters then
        filters:Hide()
    end
end
