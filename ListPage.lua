-- Wait For Me: a partner's tab. Shows what you can share with that person,
-- the quest list between you, the level range boxes, and the Filters panel
-- beside the window.

local addonName, ns = ...
local UI = ns.UI

local LINE_HEIGHT = 18                    -- one line of text in the list
local NOTES_HEIGHT = 16                   -- the notes line under a quest
local STATUS_HEIGHT = 18                  -- the icons-and-names line under a quest
-- Notes colors are kept neutral (white and grey) so they never look like a
-- class color; only player names are colored.
local NOTES_COLOR = { 0.95, 0.95, 0.95 }
local EXTRA_COLOR = "|cffb0b0b0"          -- extra info: "leads to ...", "needs ..."
local BUTTON_WIDTH = 52                   -- the small buttons on list rows
local ADD_SIZE = 16                       -- the "+" (add to My list) left of a quest
local FILTERS_WIDTH = 240
local MAX_HIDDEN_ZONES_SHOWN = 12         -- in the Filters panel

local page    -- the partner tab, built with the window
local filters -- the Filters panel, built the first time it's opened
local QuestButtons -- defined below, used while drawing the list
local BuildLegend  -- defined below, used while building the page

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
    ns.Skin.AddClearButton(search)
    page.search = search

    -- "3 to share, 42 in the quest list"
    page.title = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    page.title:SetPoint("TOPLEFT", 18, -117)
    ns.Skin.Color(page.title, "muted")

    -- "?": hover it to see what the status icons mean.
    page.legendButton = UI.MakeButton(page, 22, "?", function() end)
    page.legendButton:SetHeight(20)
    page.legendButton:SetPoint("LEFT", page.title, "RIGHT", 10, 0)
    page.legend = BuildLegend(page.legendButton)
    page.legendButton:HookScript("OnEnter", function()
        page.legend:Show()
    end)
    page.legendButton:HookScript("OnLeave", function()
        page.legend:Hide()
    end)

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

---------------------------------------------------------------------------
-- Status icons: where each person stands on a quest
---------------------------------------------------------------------------

-- One icon per state (see Standing in Compare.lua). These are the game's own
-- pictures. "blocked" is the yellow ! greyed out.
local STATUS = {
    done      = { texture = "Interface\\RaidFrame\\ReadyCheck-Ready", label = "Completed",
                  short = "completed and turned in" },
    ready     = { texture = "Interface\\GossipFrame\\ActiveQuestIcon", label = "Ready to turn in",
                  short = "objectives done, not turned in yet" },
    log       = { texture = "Interface\\Icons\\INV_Scroll_03", label = "In quest log",
                  short = "taken, not finished yet", trim = true },
    available = { texture = "Interface\\GossipFrame\\AvailableQuestIcon", label = "Can pick it up",
                  short = "not taken yet, can pick it up" },
    blocked   = { texture = "Interface\\GossipFrame\\AvailableQuestIcon", label = "Can't pick it up yet",
                  short = "not taken yet, can't pick it up yet", grey = true },
    -- My list only: a party member we know nothing about yet.
    unknown   = { texture = "Interface\\Icons\\INV_Misc_QuestionMark", label = "Unknown",
                  short = "compare with them to see", trim = true, grey = true },
    -- My list only: a to-do you made yourself, not finished yet.
    todo      = { texture = "Interface\\Icons\\INV_Misc_Note_01", label = "Your own task",
                  short = "one you made yourself", trim = true },
}
local STATUS_ORDER = { "done", "ready", "log", "available", "blocked", "unknown", "todo" }

-- Shows a state's icon on a texture.
local function SetStatusIcon(texture, state)
    local info = STATUS[state] or STATUS.available
    texture:SetTexture(info.texture)
    if info.trim then
        texture:SetTexCoord(0.08, 0.92, 0.08, 0.92) -- cut off the item icon's border
    else
        texture:SetTexCoord(0, 1, 0, 1)
    end
    texture:SetDesaturated(info.grey or false)
    if info.grey then
        texture:SetVertexColor(0.85, 0.85, 0.85)
    else
        texture:SetVertexColor(1, 1, 1)
    end
end

-- The same icon inside text (for the Info window). Text can't grey a picture
-- out, so "blocked" is drawn dimmed instead.
local function StatusMarkup(state)
    local info = STATUS[state] or STATUS.available
    local coords = info.trim and ":0:0:64:64:5:59:5:59" or ""
    if info.grey then
        coords = ":0:0:64:64:0:64:0:64:140:140:140"
    end
    return ("|T%s:14:14%s|t"):format(info.texture, coords)
end

-- The longer explanation of where someone stands, shown when you hover their
-- icon and at the top of the Info window:
-- "Divinley has completed this quest and turned it in."
-- isMe is true for your own line; mine is your own standing, for hints about
-- theirs (they can only share it if you could pick it up yourself).
local function StatusSentence(name, standing, questID, isMe, mine)
    local state = standing.state
    local myState = mine and mine.state
    if state == "done" then
        return ("%s has completed this quest and turned it in."):format(name)
    elseif state == "ready" then
        local ender = ns.QuestData.EnderText(questID)
        if isMe and ender then
            return ("%s has finished the objectives. Turn it in to %s."):format(name, ender)
        end
        return ("%s has finished the objectives but hasn't turned it in yet."):format(name)
    elseif state == "log" then
        local text = ("%s has this quest but hasn't finished it."):format(name)
        if not isMe and myState == "available" then
            text = text .. " Ask them to share it with you."
        elseif not isMe and myState == "blocked" then
            -- Sharing would fail: you're missing something first.
            text = text .. " They can't share it with you yet. " .. (mine.reason or "")
        end
        return text
    elseif state == "available" then
        local giver = ns.QuestData.GiverText(questID)
        if giver then
            return ("%s hasn't taken this quest yet and can pick it up from %s."):format(name, giver)
        end
        return ("%s hasn't taken this quest yet and can pick it up."):format(name)
    end
    return ("%s hasn't taken this quest yet and can't pick it up yet. %s"):format(name,
        standing.reason or "")
end

-- Shows the hover text for a status icon (badge.tip = { state, text }).
local function ShowStatusTip(badge)
    local tip = badge.tip
    if not tip then
        return
    end
    GameTooltip:SetOwner(badge, "ANCHOR_RIGHT")
    local r, g, b = ns.Skin.Accent()
    GameTooltip:AddLine(STATUS[tip.state].label, r, g, b)
    GameTooltip:AddLine(tip.text, 1, 1, 1, true)
    GameTooltip:Show()
end

-- Makes the small "what the icons mean" panel, shown while you hover the "?"
-- at the top of the list.
function BuildLegend(anchor)
    local legend = CreateFrame("Frame", nil, anchor)
    legend:SetFrameStrata("TOOLTIP")
    legend:SetSize(330, 40 + #STATUS_ORDER * 22 + 26 + 30 + 4 * 18)
    legend:SetPoint("TOPLEFT", anchor, "BOTTOMLEFT", 0, -4)
    ns.Skin.Panel(legend, ns.Skin.colors.panel)
    legend:Hide()

    local title = legend:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOPLEFT", 12, -12)
    title:SetText("What the icons mean")
    ns.Skin.Color(title, "accent")
    local widest = 12 + title:GetStringWidth() -- the longest line, to size the box
    for i, state in ipairs(STATUS_ORDER) do
        local top = -36 - (i - 1) * 22
        local icon = legend:CreateTexture(nil, "ARTWORK")
        icon:SetSize(16, 16)
        icon:SetPoint("TOPLEFT", 14, top)
        SetStatusIcon(icon, state)
        local text = legend:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        text:SetPoint("LEFT", icon, "RIGHT", 8, 0)
        text:SetText(STATUS[state].label .. EXTRA_COLOR .. ": " .. STATUS[state].short .. "|r")
        widest = math.max(widest, 14 + 16 + 8 + text:GetStringWidth())
    end

    -- Level colors: the [12] in front of each quest.
    local levelsTop = -36 - #STATUS_ORDER * 22 - 10
    local levelsTitle = legend:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    levelsTitle:SetPoint("TOPLEFT", 12, levelsTop)
    levelsTitle:SetText("Level colors")
    ns.Skin.Color(levelsTitle, "accent")
    local LEVEL_LINES = {
        "|cffff3333[24]|r" .. EXTRA_COLOR .. "  you can't take it yet (level too low)|r",
        "|cffffd100[24]|r" .. EXTRA_COLOR .. "  above your level|r",
        "|cff40d040[24]|r" .. EXTRA_COLOR .. "  your level, or up to 6 below|r",
        "|cff9d9d9d[24]|r" .. EXTRA_COLOR .. "  low level: 7 or more below yours|r",
    }
    for i, line in ipairs(LEVEL_LINES) do
        local text = legend:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        text:SetPoint("TOPLEFT", 14, levelsTop - 22 - (i - 1) * 18)
        text:SetText(line)
        widest = math.max(widest, 14 + text:GetStringWidth())
    end
    local hint = legend:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    hint:SetPoint("BOTTOMLEFT", 12, 12)
    hint:SetText("Hover over an icon in the list for more.")
    widest = math.max(widest, 12 + hint:GetStringWidth())
    -- As wide as its longest line, plus a margin on the right.
    legend:SetWidth(math.ceil(widest) + 16)
    return legend
end

-- Returns row number i of the list, making it if needed. A row is a line of
-- text, an optional status line (an icon and name for each of you), optional
-- notes underneath, and up to two buttons on the right ("Hide" on zone
-- headings, "Share" on quests you can share).
local function GetRow(i)
    local row = page.rows[i]
    if not row then
        row = CreateFrame("Frame", nil, page.content)
        -- The "+" on the left: adds the quest to My list (a tick once it's on it).
        row.add = UI.MakeButton(row, ADD_SIZE, "+", function(self)
            if self.action then
                self.action()
            end
        end)
        row.add:SetHeight(ADD_SIZE)
        row.add:SetPoint("TOPLEFT", 0, 0)
        row.add:HookScript("OnEnter", function(self)
            if self.tip then
                GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
                GameTooltip:AddLine(self.tip, 1, 1, 1, true)
                GameTooltip:Show()
            end
        end)
        row.add:HookScript("OnLeave", function()
            GameTooltip:Hide()
        end)
        row.text = row:CreateFontString(nil, "OVERLAY")
        row.text:SetJustifyH("LEFT")
        row.text:SetWordWrap(true) -- long names wrap onto a second line

        -- The status line: [icon] Savvy    [icon] Divinley. Each icon and name
        -- shows its hover text.
        row.status = CreateFrame("Frame", nil, row)
        row.status:SetHeight(STATUS_HEIGHT)
        row.status:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 12, -2)
        row.status:SetPoint("RIGHT", row, "RIGHT")
        row.badges = {}
        for b = 1, 2 do
            local badge = CreateFrame("Frame", nil, row.status)
            badge:SetHeight(STATUS_HEIGHT)
            badge.icon = badge:CreateTexture(nil, "ARTWORK")
            badge.icon:SetSize(14, 14)
            badge.icon:SetPoint("LEFT")
            badge.name = badge:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
            badge.name:SetPoint("LEFT", badge.icon, "RIGHT", 4, 0)
            if b == 1 then
                badge:SetPoint("LEFT")
            else
                badge:SetPoint("LEFT", row.badges[1], "RIGHT", 18, 0)
            end
            badge:EnableMouse(true)
            badge:SetScript("OnEnter", ShowStatusTip)
            badge:SetScript("OnLeave", function()
                GameTooltip:Hide()
            end)
            row.badges[b] = badge
        end

        row.notes = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        row.notes:SetTextColor(unpack(NOTES_COLOR))
        row.notes:SetJustifyH("LEFT")
        row.notes:SetWordWrap(true) -- long notes too

        -- Links in the notes ("needs Unending Torment step 1 first") open that
        -- quest in the Info window.
        row:EnableMouse(true)
        if row.SetHyperlinksEnabled then
            row:SetHyperlinksEnabled(true)
        end
        row:SetScript("OnHyperlinkEnter", function(self, link)
            local id = tonumber(link:match("^wfmquest:(%d+)"))
            if id then
                GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
                GameTooltip:AddLine(ns.QuestData.GetName(id) or "Quest", 1, 1, 1)
                GameTooltip:AddLine("Click to open it in the Info window: where to pick it up and what to do.",
                    0.7, 0.7, 0.7, true)
                GameTooltip:Show()
            end
        end)
        row:SetScript("OnHyperlinkLeave", function()
            GameTooltip:Hide()
        end)
        row:SetScript("OnHyperlinkClick", function(self, link)
            local id = tonumber(link:match("^wfmquest:(%d+)"))
            if id then
                self.linkClickedAt = GetTime()
                ns.Try(ns.QuestData.ShowInfo, id)
            end
        end)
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
            button:HookScript("OnEnter", function(self)
                if self.tip then
                    GameTooltip:SetOwner(self, "ANCHOR_TOP")
                    GameTooltip:AddLine(self.tip, 1, 1, 1, true)
                    GameTooltip:Show()
                end
            end)
            button:HookScript("OnLeave", function()
                GameTooltip:Hide()
            end)
            row.buttons[b] = button
        end
        -- Clickable lines: chains open and close; some lines run a function instead.
        -- Waits a moment first, so clicking a link in the notes doesn't also
        -- open or close the chain. Right-clicking a quest opens its menu.
        row:SetScript("OnMouseUp", function(self, mouseButton)
            if mouseButton == "RightButton" then
                if self.menu then
                    ns.Try(function()
                        UI.ShowMenu(self.menu())
                    end)
                end
                return
            end
            if not self.chainKey then
                return
            end
            local clickedAt = GetTime()
            C_Timer.After(0, function()
                if self.linkClickedAt == clickedAt then
                    return
                end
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

-- "[12]" with the number colored by how it compares to your level (see
-- Compare.LevelColor). `text` replaces the number, e.g. "20-24" for a chain.
local function LevelTag(level, requiredLevel, text)
    text = text or LevelText(level)
    local _, code = ns.Compare.LevelColor(level, requiredLevel)
    if code then
        text = code .. text .. "|r"
    end
    return "[" .. text .. "]"
end

-- Turns a list entry into its text: "[12] Unending Torment (step 2)".
-- Inside an open chain the name is left out, since the chain line shows it.
local function QuestText(entry, insideChain)
    local quest = entry.quest
    local text = LevelTag(quest.level, quest.requiredLevel) .. " "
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

-- A quest's name for messages and menus: "Unending Torment (step 2)".
local function QuestLabel(entry)
    if entry.step and entry.step ~= "any order" then
        return ("%s (%s)"):format(entry.quest.name, entry.step)
    end
    return entry.quest.name
end

-- Turns a chain into its line: "[+] [20-24] Unending Torment (4 steps)".
-- A closed chain also says which step is next: "(4 steps, next: step 2)".
local function ChainText(chain, isOpen)
    local levels = LevelText(chain.level)
    if chain.maxLevel and chain.maxLevel > chain.level then
        levels = levels .. "-" .. chain.maxLevel
    end
    local next = ""
    local first = chain.steps[1]
    if not isOpen and first.step then
        next = ", next: " .. first.step
    end
    -- Colored by the first step, the one you'd do next.
    return ("%s[%s]|r %s %s |cffcccccc(%d steps%s)|r"):format(
        ns.Skin.AccentCode(), isOpen and "-" or "+",
        LevelTag(first.quest.level, first.quest.requiredLevel, levels), chain.name, #chain.steps, next)
end

-- The game's green ready-check tick and red cross, drawn inside text.
local CHECK_MARK = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14:14|t"
local CROSS_MARK = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:14:14|t"
local CHECK_MARK_SMALL = "|TInterface\\RaidFrame\\ReadyCheck-Ready:12:12|t" -- fits the "+" button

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

-- The small magnifying glass at the end of a note about another quest.
-- Hover it to see which quest; click it to open that quest in the Info window.
local LOOK_ICON = "|TInterface\\Common\\UI-Searchbox-Icon:14:14:0:-1|t"

-- The extra lines under a quest's status line, or nil if there are none:
--   • needs Unending Torment step 1 first (magnifying glass)  (grey; click the glass)
--   • leads to Wenikee Boltbucket                             (grey)
local function NotesText(entry)
    local lines = {}
    for _, note in ipairs(entry.notes) do
        if type(note) == "table" and note.questID then
            table.insert(lines, Extra("• " .. note.text) .. " "
                .. ("|Hwfmquest:%d|h%s|h"):format(note.questID, LOOK_ICON))
        else
            table.insert(lines, Extra("• " .. (type(note) == "table" and note.text or note)))
        end
    end
    return #lines > 0 and table.concat(lines, "\n") or nil
end

-- Where both of you stand, for the top of the Info window:
--   (icon) Savvy hasn't taken this quest yet and can pick it up from Thrall in Orgrimmar.
--   (icon) Divinley has completed this quest and turned it in.
local function StatusDetails(entry)
    local id = entry.quest.id
    return StatusMarkup(entry.mine.state) .. " " .. StatusSentence(
            ClassColoredName(current.me, current.myClassFile), entry.mine, id, true)
        .. "\n" .. StatusMarkup(entry.theirs.state) .. " " .. StatusSentence(
            ClassColoredName(current.partner, current.theirClassFile), entry.theirs, id, false,
            entry.mine)
end

-- Fills in a row's status line: an icon and name for you, then for them.
local function SetStatusLine(row, entry)
    local people = {
        { name = current.me, classFile = current.myClassFile, standing = entry.mine, isMe = true },
        { name = current.partner, classFile = current.theirClassFile, standing = entry.theirs },
    }
    for b, person in ipairs(people) do
        local badge = row.badges[b]
        SetStatusIcon(badge.icon, person.standing.state)
        badge.name:SetText(ClassColoredName(person.name, person.classFile))
        badge:SetWidth(18 + badge.name:GetStringWidth())
        badge.tip = {
            state = person.standing.state,
            text = StatusSentence(person.name, person.standing, entry.quest.id, person.isMe,
                entry.mine),
        }
    end
end

-- What the Go button points the TomTom arrow at, from your state on a quest.
local function ArrowStage(state)
    if state == "ready" then
        return "turnin"
    elseif state == "log" then
        return "doing"
    end
    return "pickup"
end

local ARROW_MESSAGES = {
    pickup = "TomTom arrow set: pick up %s from %s.",
    doing = "TomTom arrow set to your next objective for %s.",
    turnin = "TomTom arrow set: turn in %s to %s.",
}

-- Points the TomTom arrow where you need to go next for a quest: the quest
-- giver, your next objective, or the turn-in, from your state on it.
function UI.GoToQuest(quest, state)
    local stage = ArrowStage(state)
    local ok, place = ns.QuestData.SetArrow(quest.id, stage)
    if not ok then
        ns.Print("Couldn't find where to go for %s. It may start from an item or have no known location.",
            quest.name)
    elseif stage == "doing" and not place then
        ns.Print(ARROW_MESSAGES.doing, quest.name)
    else
        ns.Print(ARROW_MESSAGES[stage] or ARROW_MESSAGES.turnin, quest.name, place or "the quest giver")
    end
end

-- Opens a quest's Info window, with where you (and your partner) stand at the top.
local function ShowInfo(entry)
    ns.QuestData.ShowInfo(entry.quest.id, StatusDetails(entry))
end

-- The buttons on a quest row: Go (a TomTom arrow, only if TomTom is installed)
-- and Info (the quest's details, in our own window).
function QuestButtons(entry)
    local buttons = {
        { label = "Info", action = function()
            ShowInfo(entry)
        end },
    }
    if ns.QuestData.CanSetArrow() then
        table.insert(buttons, 1, { label = "Go", style = "accent", action = function()
            UI.GoToQuest(entry.quest, entry.mine.state)
        end })
    end
    return buttons
end

-- The pieces My list draws with too (see MyListPage.lua).
UI.ListHelpers = {
    STATUS = STATUS,
    SetStatusIcon = SetStatusIcon,
    StatusMarkup = StatusMarkup,
    StatusSentence = StatusSentence,
    ShowStatusTip = ShowStatusTip,
    BuildLegend = BuildLegend,
    LevelTag = LevelTag,
    NotesText = NotesText,
    ClassColoredName = ClassColoredName,
    Extra = Extra,
}

---------------------------------------------------------------------------
-- My list: the "+" beside quests, right-click menus, "Add all I'm missing"
---------------------------------------------------------------------------

-- The partner this list came from, to note on My list who a quest came from.
local function From()
    return { name = current.partner, classFile = current.theirClassFile }
end

-- True if every one of these quests is on My list.
local function AllOnMyList(ids)
    for _, id in ipairs(ids) do
        if not ns.MyList.Has(id) then
            return false
        end
    end
    return #ids > 0
end

-- Redraws after My list changed: this list's ticks and the tab's count.
local function MyListChanged()
    UI.RenderList()
    UI.RefreshTabs()
end

-- Adds quests to My list (with the earlier quests they need) and says so.
local function AddToMyList(ids, label)
    if #ids == 1 then
        ns.MyList.Add(ids[1], From())
    else
        local picked, earlier = ns.MyList.AddMany(ids, From())
        if picked + earlier == 0 then
            ns.Print("%s is already on My list.", label)
        elseif earlier > 0 then
            ns.Print("Added %s to My list (%d quests), with %d earlier %s you need first.", label, picked,
                earlier, earlier == 1 and "quest" or "quests")
        else
            ns.Print("Added %s to My list (%d quests).", label, picked)
        end
    end
    MyListChanged()
end

local function RemoveFromMyList(ids, label)
    for _, id in ipairs(ids) do
        ns.MyList.Remove(id)
    end
    ns.Print("Took %s off My list.", label)
    MyListChanged()
end

-- Hides quests from the compare lists (they come back from "Hidden quests").
local function HideQuests(ids, label)
    for _, id in ipairs(ids) do
        ns.Compare.SetHidden(id, true)
    end
    ns.Print("Hid %s. Find it under Hidden quests at the bottom of the list.", label)
    UI.RenderList()
end

-- Sets up the "+" for a quest row, or for a chain (all its steps).
local function SetAddButton(button, ids, label)
    local onList = AllOnMyList(ids)
    if onList then
        button:SetText(CHECK_MARK_SMALL)
        button.tip = label .. " is on My list. Click to take it off."
        button.action = function()
            RemoveFromMyList(ids, label)
        end
    else
        button:SetText("+")
        button.tip = "Add " .. label .. " to My list. Earlier quests you need first come along with it."
        button.action = function()
            AddToMyList(ids, label)
        end
    end
end

-- The right-click menu for a quest row, or a chain (entry is nil for a chain).
local function RowMenu(ids, label, entry)
    return function()
        local items = {}
        if AllOnMyList(ids) then
            table.insert(items, { label = "Remove from My list", action = function()
                RemoveFromMyList(ids, label)
            end })
        else
            table.insert(items, { label = "Add to My list", action = function()
                AddToMyList(ids, label)
            end })
        end
        table.insert(items, { label = "Hide", action = function()
            HideQuests(ids, label)
        end })
        if entry then
            table.insert(items, { label = "Info", action = function()
                ShowInfo(entry)
            end })
        end
        return label, items
    end
end

-- The quests in these groups that your partner has done or has, and you
-- haven't taken yet: what "Add all I'm missing" adds.
local function MissingQuests(groups)
    local ids = {}
    local function Check(entry)
        local theirs, mine = entry.theirs.state, entry.mine.state
        if (theirs == "done" or theirs == "ready" or theirs == "log")
                and (mine == "available" or mine == "blocked") then
            table.insert(ids, entry.quest.id)
        end
    end
    for _, group in ipairs(groups) do
        for _, item in ipairs(group.items) do
            if item.isChain then
                for _, step in ipairs(item.steps) do
                    Check(step)
                end
            else
                Check(item)
            end
        end
    end
    return ids
end

-- The "Add all" button for a list of missing quests: for the whole list
-- (zone nil) or one zone. The count is how many aren't on My list yet; once
-- they all are, the button says so and can't be clicked. nil if nothing's missing.
local function AddAllButton(ids, zone)
    if #ids == 0 then
        return nil
    end
    local left = 0
    for _, id in ipairs(ids) do
        if not ns.MyList.Has(id) then
            left = left + 1
        end
    end
    if left == 0 then
        return { label = "All on My list", width = "auto", disabled = true }
    end
    local label = zone and ("Add all missing in %s (%d)"):format(zone, left)
        or ("Add all I'm missing (%d)"):format(left)
    return {
        label = label,
        width = "auto",
        style = zone and nil or "accent",
        tip = ("Adds the %d %s that %s has done or has, and you haven't taken, to My list. "
            .. "Earlier quests you need first come along. Uses your levels, filters and search.")
            :format(left, zone and ("quests in " .. zone) or "quests below", current.partner),
        action = function()
            AddToMyList(ids, zone and ("missing quests in " .. zone) or ("quests from " .. current.partner))
        end,
    }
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
-- (When My list is the open tab, draws that instead.)
function UI.RenderList(resetScroll)
    if UI.selected == UI.MYLIST then
        return UI.RenderMyList(resetScroll)
    end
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

    -- Live updates keep their side current while you're grouped (see Comm.lua).
    local saved = ns.Compare.GetSaved(partner)
    if saved and saved.updated then
        page.header:SetFormattedText("Compared with %s on %s. Kept up to date while you're grouped (last update %s).",
            partner, date("%b %d", result.time), date("%H:%M", saved.updated))
    else
        page.header:SetFormattedText("Compared with %s on %s. Their side updates live while you're grouped.",
            partner, date("%b %d at %H:%M", result.time))
    end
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
    -- buttons, if given, is a list of up to two
    -- { label = "Share", action = function, width, style, tip }, right to left.
    -- status, if given, is a quest entry: its row gets the icons-and-names line
    -- under the text.
    -- myList, if given, is { ids, label, entry } for a quest or chain: its row gets
    -- the "+" (add to My list) on the left and a right-click menu.
    local function AddRow(text, font, indent, notes, buttons, chainKey, status, myList)
        n = n + 1
        local row = GetRow(n)
        row.chainKey = chainKey
        row.linkClickedAt = nil
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", indent, -y)
        row:SetSize(listWidth - indent, LINE_HEIGHT)
        -- The buttons on the right. width "auto" fits the label.
        local buttonSpace = 0
        for b, button in ipairs(row.buttons) do
            local spec = buttons and buttons[b]
            if spec then
                button:SetText(spec.label)
                local width = spec.width or BUTTON_WIDTH
                if width == "auto" then
                    width = math.ceil(button:GetFontString():GetStringWidth()) + 20
                end
                button:SetWidth(width)
                button:SetStyle(spec.style)
                button:SetEnabled(not spec.disabled)
                button.action = spec.action
                button.tip = spec.tip
                buttonSpace = buttonSpace + width + 2
            end
            button:SetShown(spec ~= nil)
        end
        if buttonSpace > 0 then
            buttonSpace = buttonSpace + 4
        end
        -- The "+" on the left pushes the text over.
        local addSpace = 0
        row.add:SetShown(myList ~= nil)
        row.menu = nil
        if myList then
            addSpace = ADD_SIZE + 6
            SetAddButton(row.add, myList.ids, myList.label)
            row.menu = RowMenu(myList.ids, myList.label, myList.entry)
        end
        row.text:ClearAllPoints()
        row.text:SetPoint("TOPLEFT", addSpace, 0)
        row.text:SetFontObject(font)
        -- Big section headings in the accent color, everything else in plain text color.
        ns.Skin.Color(row.text, font == "GameFontNormalHuge" and "accent" or "text")
        row.text:SetWidth(listWidth - indent - buttonSpace - addSpace)
        row.text:SetText(text)
        row.status:SetShown(status ~= nil)
        if status then
            SetStatusLine(row, status)
        end
        -- Notes go under the status line, or right under the text if there isn't one.
        row.notes:ClearAllPoints()
        if status then
            row.notes:SetPoint("TOPLEFT", row.status, "BOTTOMLEFT", 0, -1)
        else
            row.notes:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 12, -2)
        end
        row.notes:SetWidth(listWidth - indent - 12 - buttonSpace - addSpace)
        row.notes:SetText(notes or "")
        row.notes:SetShown(notes ~= nil)
        row:Show()
        -- Move down past this row, however many lines its text wrapped onto.
        local height = math.max(LINE_HEIGHT, math.ceil(row.text:GetStringHeight()) + 4)
        if status then
            height = height + STATUS_HEIGHT
        end
        if notes then
            height = height + math.max(NOTES_HEIGHT, math.ceil(row.notes:GetStringHeight()) + 4)
        end
        row:SetHeight(height)
        y = y + height
    end

    -- At the very top: add everything you're missing to My list in one go.
    local allMissing = MissingQuests(groups)
    if #allMissing > 0 then
        AddRow(("%d %s %s has done or has that you haven't taken."):format(#allMissing,
                #allMissing == 1 and "quest" or "quests", partner),
            "GameFontHighlight", 0, nil, { AddAllButton(allMissing) })
        y = y + 10
    end

    -- Section 1: quests in your log you can share with them now, with Share buttons.
    AddRow(("Share with %s (%d)"):format(partner, #canShare), "GameFontNormalHuge", 0)
    if #canShare == 0 then
        AddRow(("Nothing in your log you can share with %s right now."):format(partner),
            "GameFontHighlight", 12)
    end
    for _, item in ipairs(canShare) do
        AddRow(LevelTag(item.level, item.quest and item.quest.requiredLevel) .. " " .. item.name,
            "GameFontHighlight", 12,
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
                AddRow(LevelTag(item.level, item.quest and item.quest.requiredLevel) .. " " .. item.name,
                    "GameFontHighlight", 32,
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
            tip = "Hide this whole zone. Bring it back from Filters.",
            action = function()
                ns.Compare.GetSettings().hiddenGroups[group.name] = true
                UI.RenderList()
                UI.RefreshFilters()
            end,
        }, AddAllButton(MissingQuests({ group }), group.name) })
        local closedChains = ns.Compare.GetSettings().closedChains
        for _, item in ipairs(group.items) do
            if item.isChain then
                table.insert(page.chainKeys, item.key)
                local isOpen = not closedChains[item.key]
                -- A closed chain shows its first step left, so you see where you are.
                local first = item.steps[1]
                local stepIDs = {}
                for _, step in ipairs(item.steps) do
                    table.insert(stepIDs, step.quest.id)
                end
                local chainList = { ids = stepIDs, label = item.name }
                if isOpen then
                    AddRow(ChainText(item, isOpen), "GameFontHighlight", 12, nil, nil, item.key, nil,
                        chainList)
                    for _, step in ipairs(item.steps) do
                        AddRow(QuestText(step, true), "GameFontHighlight", 32, NotesText(step),
                            QuestButtons(step), nil, step,
                            { ids = { step.quest.id }, label = QuestLabel(step), entry = step })
                    end
                else
                    AddRow(ChainText(item, isOpen), "GameFontHighlight", 12, NotesText(first), nil,
                        item.key, first, chainList)
                end
            else
                AddRow(QuestText(item), "GameFontHighlight", 12, NotesText(item), QuestButtons(item),
                    nil, item, { ids = { item.quest.id }, label = QuestLabel(item), entry = item })
            end
        end
    end

    -- Quests you hid, at the bottom. Starts closed; open it to bring one back.
    local hidden = {}
    for _, quest in ipairs(result.hidden) do
        if Matches(query, quest.name, quest.group) then
            table.insert(hidden, quest)
        end
    end
    if #hidden > 0 then
        y = y + 14
        local settings = ns.Compare.GetSettings()
        local isOpen = settings.hiddenOpen
        AddRow(("%s[%s]|r Hidden quests (%d)"):format(ns.Skin.AccentCode(), isOpen and "-" or "+", #hidden),
            "GameFontHighlight", 12, nil, nil, function()
                settings.hiddenOpen = not settings.hiddenOpen or nil
                UI.RenderList()
            end)
        if isOpen then
            for _, quest in ipairs(hidden) do
                AddRow(LevelTag(quest.level, quest.requiredLevel) .. " " .. quest.name, "GameFontHighlight", 32,
                    Extra(quest.group), { {
                        label = "Unhide",
                        action = function()
                            ns.Compare.SetHidden(quest.id, false)
                            UI.RenderList()
                        end,
                    } })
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
    local widest = 0 -- the longest checkbox line, to size the panel
    for i, kind in ipairs(ns.Compare.KINDS) do
        local check = ns.Skin.CheckButton(filters)
        check:SetPoint("TOPLEFT", 18, -72 - (i - 1) * 24)
        check.kind = kind.key
        local label = filters:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        label:SetPoint("LEFT", check, "RIGHT", 8, 0)
        label:SetText(kind.label)
        widest = math.max(widest, 18 + check:GetWidth() + 8 + label:GetStringWidth())
        check:SetScript("OnClick", function(self)
            ns.Try(function()
                ns.Compare.GetSettings().kinds[self.kind] = self:GetChecked() and true or false
                UI.RenderList(true)
            end)
        end)
        filters.checks[i] = check
    end
    -- Wide enough for the longest line, plus a margin on the right.
    filters:SetWidth(math.max(FILTERS_WIDTH, math.ceil(widest) + 18))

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
    if not filters:IsShown() and UI.HideToDoEditor then
        UI.HideToDoEditor() -- and the to-do form
    end
    filters:SetShown(not filters:IsShown())
    UI.RefreshFilters()
end

function UI.HideFilters()
    if filters then
        filters:Hide()
    end
end
