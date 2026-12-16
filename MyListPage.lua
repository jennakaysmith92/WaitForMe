-- Wait For Me: the My list tab. The quests you chose to catch up on, in your
-- own order (drag them around), with a priority, where you stand on each, and
-- where everyone in your group stands right now.
-- Typing in the search box finds any quest in the game to add, even ones no
-- partner has. The list itself is kept in MyList.lua; this file draws it.

local _, ns = ...
local UI = ns.UI
local H = UI.ListHelpers -- status icons, level tags and notes, shared with ListPage.lua

local LINE_HEIGHT = 18
local STATUS_HEIGHT = 18
local NOTES_HEIGHT = 16
local BUTTON_WIDTH = 52   -- Go, Info and Add
local SMALL_WIDTH = 22    -- remove
local TEXT_LEFT = 32      -- room for the drag grip and your icon, left of the name
local DONE_COLOR = "|cff808080"
local CONFIRM_TIME = 3    -- seconds "Clear all" waits for the second click
local MAX_PARTY = 4
local MAX_RESULTS = 50    -- search results shown at once
local MIN_SEARCH = 2      -- letters to type before searching
local SCROLL_EDGE = 24    -- while dragging, this close to the top or bottom scrolls
local SCROLL_STEP = 6

local FLAT = "Interface\\Buttons\\WHITE8X8"
local TICK = "|TInterface\\RaidFrame\\ReadyCheck-Ready:12:12|t" -- finished objectives

local page
local drag -- the quest being dragged: { id, row, beforeID, afterID }

---------------------------------------------------------------------------
-- Small pieces
---------------------------------------------------------------------------

-- Shows a button's hover text (button.tip), if it has one.
local function AddTip(button)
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
end

-- A status icon you can hover for its explanation (badge.tip), with an
-- optional name beside it.
local function MakeBadge(parent)
    local badge = CreateFrame("Frame", nil, parent)
    badge:SetSize(16, STATUS_HEIGHT)
    badge.icon = badge:CreateTexture(nil, "ARTWORK")
    badge.icon:SetSize(14, 14)
    badge.icon:SetPoint("LEFT")
    badge.name = badge:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    badge.name:SetPoint("LEFT", badge.icon, "RIGHT", 4, 0)
    badge:EnableMouse(true)
    badge:SetScript("OnEnter", H.ShowStatusTip)
    badge:SetScript("OnLeave", function()
        GameTooltip:Hide()
    end)
    return badge
end

-- The drag grip: three short lines, like a handle.
local function MakeGrip(parent)
    local grip = CreateFrame("Frame", nil, parent)
    grip:SetSize(10, 12)
    for i = 1, 3 do
        local line = grip:CreateTexture(nil, "ARTWORK")
        line:SetTexture(FLAT)
        line:SetVertexColor(1, 1, 1, 0.35)
        line:SetSize(10, 2)
        line:SetPoint("TOPLEFT", 0, -(i - 1) * 4 - 1)
    end
    return grip
end

-- "High" in its color, for the front of a quest's line ("" for normal).
local function PriorityTag(item)
    local key = ns.MyList.GetPriority(item)
    for _, priority in ipairs(ns.MyList.PRIORITIES) do
        if priority.key == key and priority.color then
            return priority.color .. priority.label .. "|r  "
        end
    end
    return ""
end

---------------------------------------------------------------------------
-- Building the page
---------------------------------------------------------------------------

function UI.BuildMyListPage(f)
    page = CreateFrame("Frame", nil, f)
    page:SetAllPoints()
    page:Hide()

    page.header = page:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    page.header:SetPoint("TOPLEFT", 18, -62)
    page.header:SetPoint("TOPRIGHT", -18, -62)
    page.header:SetJustifyH("LEFT")
    page.header:SetText("The quests you're catching up on. They tick off by themselves when you turn them in.")

    -- "3 of 12 done"  [?]                           [Clear done] [Clear all]
    page.title = page:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    page.title:SetPoint("TOPLEFT", 18, -89)
    ns.Skin.Color(page.title, "muted")

    page.legendButton = UI.MakeButton(page, 22, "?", function() end)
    page.legendButton:SetHeight(20)
    page.legendButton:SetPoint("LEFT", page.title, "RIGHT", 10, 0)
    page.legend = H.BuildLegend(page.legendButton)
    page.legendButton:HookScript("OnEnter", function()
        page.legend:Show()
    end)
    page.legendButton:HookScript("OnLeave", function()
        page.legend:Hide()
    end)

    -- Clear all asks for a second click, so one slip doesn't empty your list.
    page.clearAll = UI.MakeButton(page, 90, "Clear all", function(self)
        if self.armedAt and GetTime() - self.armedAt < CONFIRM_TIME then
            self.armedAt = nil
            self:SetText("Clear all")
            ns.MyList.ClearAll()
            ns.Print("My list is empty now.")
            UI.RenderMyList(true)
            UI.RefreshTabs()
            return
        end
        local armedAt = GetTime()
        self.armedAt = armedAt
        self:SetText("Click again")
        C_Timer.After(CONFIRM_TIME, function()
            if self.armedAt == armedAt then
                self.armedAt = nil
                self:SetText("Clear all")
            end
        end)
    end)
    page.clearAll:SetPoint("TOPRIGHT", -18, -84)
    page.clearAll.tip = "Takes every quest off My list. Click twice to be sure."
    AddTip(page.clearAll)

    page.clearDone = UI.MakeButton(page, 90, "Clear done", function()
        local removed = ns.MyList.ClearDone()
        ns.Print(removed > 0 and ("Took %d done quests off My list."):format(removed)
            or "No done quests to clear.")
        UI.RenderMyList()
        UI.RefreshTabs()
    end)
    page.clearDone:SetPoint("RIGHT", page.clearAll, "LEFT", -4, 0)
    page.clearDone.tip = "Takes the quests you've turned in off My list."
    AddTip(page.clearDone)

    -- Show [All (12)] [High (3)] [Normal (8)] [Low (1)]        [Find any quest]
    page.showLabel = page:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    page.showLabel:SetPoint("TOPLEFT", 18, -118)
    page.showLabel:SetText("Show")
    ns.Skin.Color(page.showLabel, "muted")
    page.chips = {}
    local filters = { { key = "all", label = "All" } }
    for _, priority in ipairs(ns.MyList.PRIORITIES) do
        table.insert(filters, priority)
    end
    for i, filter in ipairs(filters) do
        local chip = UI.MakeButton(page, 60, filter.label, function(self)
            ns.MyList.SetFilter(self.filter)
            UI.RenderMyList(true)
        end)
        chip:SetHeight(20)
        chip.filter = filter.key
        chip.label = filter.label
        if i == 1 then
            chip:SetPoint("LEFT", page.showLabel, "RIGHT", 10, 0)
        else
            chip:SetPoint("LEFT", page.chips[i - 1], "RIGHT", 4, 0)
        end
        page.chips[i] = chip
    end

    -- Search: find any quest in the game and add it.
    local search = ns.Skin.EditBox(page, 150, "Find any quest")
    search:SetPoint("TOPRIGHT", -18, -113)
    search:HookScript("OnTextChanged", function()
        ns.Try(UI.RenderMyList, true)
    end)
    search:HookScript("OnEnterPressed", search.ClearFocus)
    search:HookScript("OnEscapePressed", function(self)
        self:SetText("")
        self:ClearFocus()
    end)
    page.search = search

    ns.Skin.Divider(page, 140, 10, 10)
    page.scroll = ns.Skin.ScrollFrame(page)
    page.scroll:SetPoint("TOPLEFT", 16, -148)
    page.scroll:SetPoint("BOTTOMRIGHT", -28, 40)
    page.content = page.scroll.content
    local bottomLine = ns.Skin.Divider(page, 0)
    bottomLine:ClearAllPoints()
    bottomLine:SetPoint("BOTTOMLEFT", 10, 34)
    bottomLine:SetPoint("BOTTOMRIGHT", -10, 34)
    page.rows = {}
    page.results = {}

    -- While dragging: a line in the accent color shows where the quest will land.
    page.dropLine = page.content:CreateTexture(nil, "OVERLAY")
    page.dropLine:SetTexture(FLAT)
    page.dropLine:SetHeight(2)
    page.dropLine:Hide()

    page.footer = page:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    page.footer:SetPoint("BOTTOMLEFT", 18, 14)
    page.footer:SetPoint("BOTTOMRIGHT", -24, 14)
    page.footer:SetJustifyH("LEFT")

    page:SetScript("OnHide", function()
        UI.HideMenu()
    end)
    return page
end

---------------------------------------------------------------------------
-- Dragging quests to put them in order
---------------------------------------------------------------------------

-- Where the mouse is: pixels down from the top of the list, and its height
-- on screen.
local function CursorOffset()
    local _, y = GetCursorPosition()
    y = y / page.content:GetEffectiveScale()
    return page.content:GetTop() - y, y
end

-- Runs every frame while dragging: moves the drop line, and scrolls when the
-- mouse is near the top or bottom of the list.
local function DragUpdate(drag)
    local offset, y = CursorOffset()
    local rows = page.visible or {}
    local target -- the quest the dragged one will go in front of
    for _, row in ipairs(rows) do
        if offset < row.top + row.height / 2 then
            target = row
            break
        end
    end
    local lineY
    if target then
        drag.beforeID, drag.afterID = target.id, nil
        lineY = target.top - 5
    else
        local last = rows[#rows]
        drag.beforeID, drag.afterID = nil, last and last.id
        lineY = last and (last.top + last.height + 3) or 0
    end
    page.dropLine:ClearAllPoints()
    page.dropLine:SetPoint("TOPLEFT", page.content, "TOPLEFT", 0, -math.max(0, lineY))
    page.dropLine:SetPoint("RIGHT", page.content, "RIGHT")
    page.dropLine:SetVertexColor(ns.Skin.Accent())
    page.dropLine:Show()

    -- Near the edges, scroll so you can drag past what's on screen.
    local bar = page.scroll.bar
    local _, max = bar:GetMinMaxValues()
    if y > page.scroll:GetTop() - SCROLL_EDGE then
        bar:SetValue(math.max(0, bar:GetValue() - SCROLL_STEP))
    elseif y < page.scroll:GetBottom() + SCROLL_EDGE then
        bar:SetValue(math.min(max, bar:GetValue() + SCROLL_STEP))
    end
end

local dragger = CreateFrame("Frame")

local function StartDrag(row)
    if not row.itemID or drag then
        return
    end
    drag = { id = row.itemID, row = row }
    row:SetAlpha(0.4)
    UI.HideMenu()
    GameTooltip:Hide()
    dragger:SetScript("OnUpdate", function()
        if drag then
            ns.Try(DragUpdate, drag)
        end
    end)
end

local function StopDrag()
    if not drag then
        return
    end
    dragger:SetScript("OnUpdate", nil)
    page.dropLine:Hide()
    drag.row:SetAlpha(1)
    local moved = drag
    drag = nil
    if moved.beforeID then
        ns.MyList.MoveBefore(moved.id, moved.beforeID)
    elseif moved.afterID then
        ns.MyList.MoveAfter(moved.id, moved.afterID)
    end
    UI.RenderMyList()
end

---------------------------------------------------------------------------
-- Rows
---------------------------------------------------------------------------

-- Returns row number i, making it if needed:
--   = [your icon] 3. High  [24] Gann's Reclamation           [Go][Info][x]
--       Party Members' Status: [icon] Divinley  [icon] Bob
--       Can pick it up · The Barrens · from Divinley
--       • objectives / Pick it up from ... / Needed first for ...
local function GetRow(i)
    local row = page.rows[i]
    if row then
        return row
    end
    row = CreateFrame("Frame", nil, page.content)

    row.grip = MakeGrip(row)
    row.grip:SetPoint("TOPLEFT", 0, -2)
    -- Your own status icon, left of the name.
    row.myBadge = MakeBadge(row)
    row.myBadge:SetHeight(LINE_HEIGHT)
    row.myBadge:SetPoint("TOPLEFT", 14, 1)
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.text:SetPoint("TOPLEFT", TEXT_LEFT, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(true)

    -- Everyone in your group, each with their icon for this quest, right now.
    row.status = CreateFrame("Frame", nil, row)
    row.status:SetHeight(STATUS_HEIGHT)
    row.status:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -2)
    row.status:SetPoint("RIGHT")
    row.partyLabel = row.status:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    row.partyLabel:SetPoint("LEFT")
    row.partyLabel:SetText("Party Members' Status:")
    row.party = {}
    for b = 1, MAX_PARTY do
        local badge = MakeBadge(row.status)
        if b == 1 then
            badge:SetPoint("LEFT", row.partyLabel, "RIGHT", 8, 0)
        else
            badge:SetPoint("LEFT", row.party[b - 1], "RIGHT", 14, 0)
        end
        row.party[b] = badge
    end

    row.notes = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.notes:SetJustifyH("LEFT")
    row.notes:SetWordWrap(true)

    -- The magnifying glass in notes opens that quest in the Info window.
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
    row:SetScript("OnHyperlinkClick", function(_, link)
        local id = tonumber(link:match("^wfmquest:(%d+)"))
        if id then
            ns.Try(ns.QuestData.ShowInfo, id)
        end
    end)
    -- Right-click for the menu; drag to move.
    row:SetScript("OnMouseUp", function(self, mouseButton)
        if mouseButton == "RightButton" and self.menu then
            ns.Try(function()
                UI.ShowMenu(self.menu())
            end)
        end
    end)
    row:RegisterForDrag("LeftButton")
    row:SetScript("OnDragStart", function(self)
        ns.Try(StartDrag, self)
    end)
    row:SetScript("OnDragStop", function()
        ns.Try(StopDrag)
    end)

    -- Right to left: remove, Info, Go.
    local function Run(self)
        if self.action then
            self.action()
        end
    end
    row.remove = UI.MakeButton(row, SMALL_WIDTH, "×", Run)
    row.info = UI.MakeButton(row, BUTTON_WIDTH, "Info", Run)
    row.go = UI.MakeButton(row, BUTTON_WIDTH, "Go", Run, "accent")
    row.remove.tip = "Take it off My list."
    local previous
    for _, button in ipairs({ row.remove, row.info, row.go }) do
        button:SetHeight(20)
        if previous then
            button:SetPoint("RIGHT", previous, "LEFT", -2, 0)
        else
            button:SetPoint("TOPRIGHT")
        end
        AddTip(button)
        previous = button
    end

    page.rows[i] = row
    return row
end

-- Returns search result row number i, making it if needed:
--   [icon] [24] Gann's Reclamation · The Barrens          [Info][Add]
local function GetResultRow(i)
    local row = page.results[i]
    if row then
        return row
    end
    row = CreateFrame("Frame", nil, page.content)
    row:SetHeight(LINE_HEIGHT + 6)
    row.myBadge = MakeBadge(row)
    row.myBadge:SetHeight(LINE_HEIGHT)
    row.myBadge:SetPoint("TOPLEFT", 0, 1)
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.text:SetPoint("TOPLEFT", 20, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    local function Run(self)
        if self.action then
            self.action()
        end
    end
    row.add = UI.MakeButton(row, BUTTON_WIDTH, "Add", Run, "accent")
    row.add:SetHeight(20)
    row.add:SetPoint("TOPRIGHT")
    AddTip(row.add)
    row.info = UI.MakeButton(row, BUTTON_WIDTH, "Info", Run)
    row.info:SetHeight(20)
    row.info:SetPoint("RIGHT", row.add, "LEFT", -2, 0)
    page.results[i] = row
    return row
end

---------------------------------------------------------------------------
-- What goes in a row
---------------------------------------------------------------------------

-- "from Divinley, Bob", in their class colors, A to Z.
local function FromText(from)
    local names = {}
    for name in pairs(from or {}) do
        table.insert(names, name)
    end
    if #names == 0 then
        return nil
    end
    table.sort(names)
    for i, name in ipairs(names) do
        local classFile = from[name]
        names[i] = H.ClassColoredName(name, type(classFile) == "string" and classFile or nil)
    end
    return "from " .. table.concat(names, ", ")
end

-- The people in your group right now (not you), up to four:
--   { name, classFile, unit, sets }
-- sets is what you know about their quests (see Compare.PartnerSets), or nil if
-- you've never compared with them. In a raid, only people you've compared with.
local function GroupMembers()
    local members = {}
    local inRaid = IsInRaid()
    local count = inRaid and GetNumGroupMembers() or GetNumSubgroupMembers()
    local me = UnitName("player")
    for i = 1, count do
        local unit = (inRaid and "raid" or "party") .. i
        local full = GetUnitName(unit, true)
        local name = full and Ambiguate(full, "none")
        if name and name ~= me then
            local sets = ns.Compare.PartnerSets(name)
            if sets or not inRaid then
                local _, classFile = UnitClass(unit)
                table.insert(members, { name = name, classFile = classFile, unit = unit, sets = sets })
            end
        end
        if #members >= MAX_PARTY then
            break
        end
    end
    return members
end

-- True if the game says this group member has the quest in their log. (The
-- game only tells us that much about people we haven't compared with.)
local function UnitHasQuest(unit, id)
    if C_QuestLog and C_QuestLog.IsUnitOnQuest then
        local ok, onQuest = pcall(C_QuestLog.IsUnitOnQuest, unit, id)
        return ok and onQuest == true
    end
    return false
end

-- Where a group member stands on a quest, and the hover text for their icon.
-- mine is your own standing, for hints like "Ask them to share it".
local function MemberStatus(member, quest, mine)
    if member.sets then
        local standing = ns.Compare.PartnerStanding(quest, member.sets)
        return standing.state, H.StatusSentence(member.name, standing, quest.id, false, mine)
    end
    if UnitHasQuest(member.unit, quest.id) then
        return "log", ("%s has this quest in their log. Compare with them to see more, like whether "
            .. "they've finished it."):format(member.name)
    end
    return "unknown", ("Wait For Me doesn't know where %s stands yet. Compare with them once (you both "
        .. "need Wait For Me) and it stays up to date while you're grouped."):format(member.name)
end

-- The lines under a quest:
--   Can pick it up · The Barrens · from Divinley
--   your objectives, if it's in your log ("Razormane Backstabber slain: 2/5")
--   • what to do next, and why it's on the list
local function Notes(item, quest, standing, done)
    local state = standing.state

    -- What your icon means, where, and who it came from.
    local info = H.STATUS[state].label
    local extra = {}
    if quest and quest.group then
        table.insert(extra, quest.group)
    end
    table.insert(extra, FromText(item.from))
    if #extra > 0 then
        info = info .. H.Extra("  ·  " .. table.concat(extra, "  ·  "))
    end
    if state == "done" then
        -- All grey once it's done: drop the other colors (names, the grey dots).
        local plain = info:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
        return DONE_COLOR .. plain .. "|r"
    end
    if not quest then
        return info
    end
    local lines = { info }

    -- How far along you are, live from your quest log.
    if (state == "log" or state == "ready") and C_QuestLog and C_QuestLog.GetQuestObjectives then
        for _, objective in ipairs(C_QuestLog.GetQuestObjectives(quest.id) or {}) do
            if objective.text and objective.text ~= "" then
                if objective.finished then
                    table.insert(lines, TICK .. " " .. H.Extra(objective.text))
                else
                    table.insert(lines, "• " .. objective.text)
                end
            end
        end
    end

    -- What to do next, and why it's on the list.
    local notes = {}
    if state == "blocked" then
        table.insert(notes, { text = standing.reason, questID = standing.reasonID })
    elseif state == "available" then
        local giver = ns.QuestData.GiverText(quest.id)
        if giver then
            table.insert(notes, ("Pick it up from %s."):format(giver))
        end
    elseif state == "ready" then
        local ender = ns.QuestData.EnderText(quest.id)
        if ender then
            table.insert(notes, ("Turn it in to %s."):format(ender))
        end
    end
    -- Came along as an earlier step: say which quest it unlocks.
    if item.neededFor and not done[item.neededFor] then
        local name = ns.QuestData.GetName(item.neededFor)
        if name then
            table.insert(notes, { text = ("Needed first for %s."):format(name), questID = item.neededFor })
        end
    end
    local more = H.NotesText({ notes = notes })
    if more then
        table.insert(lines, more)
    end
    return table.concat(lines, "\n")
end

-- The text at the top of the Info window: where you stand.
local function InfoStatus(quest, standing)
    local _, classFile = UnitClass("player")
    return H.StatusMarkup(standing.state) .. " " .. H.StatusSentence(
        H.ClassColoredName(UnitName("player"), classFile), standing, quest.id, true)
end

local function Removed()
    UI.RenderMyList()
    UI.RefreshTabs()
end

-- The right-click menu for a quest on My list.
local function RowMenu(item, name, quest, standing)
    local id = item.id
    return function()
        local items = {}
        -- Priority: High / Normal / Low, with a tick on the current one.
        local current = ns.MyList.GetPriority(item)
        for _, priority in ipairs(ns.MyList.PRIORITIES) do
            local label = "Priority: " .. (priority.color or "") .. priority.label
                .. (priority.color and "|r" or "")
            if priority.key == current then
                label = label .. " " .. TICK
            end
            table.insert(items, { label = label, action = function()
                ns.MyList.SetPriority(id, priority.key)
                UI.RenderMyList()
            end })
        end
        table.insert(items, { label = "Move to top", action = function()
            ns.MyList.MoveTo(id, "top")
            UI.RenderMyList()
        end })
        table.insert(items, { label = "Move to bottom", action = function()
            ns.MyList.MoveTo(id, "bottom")
            UI.RenderMyList()
        end })
        table.insert(items, { label = "Remove from My list", action = function()
            ns.MyList.Remove(id)
            Removed()
        end })
        if quest then
            table.insert(items, { label = "Info", action = function()
                ns.QuestData.ShowInfo(id, InfoStatus(quest, standing))
            end })
        end
        return name, items
    end
end

-- Fills in the group line: an icon and name for each group member, as they
-- stand right now. Returns true if anyone is shown.
local function SetPartyLine(row, members, quest, mine)
    for b, badge in ipairs(row.party) do
        local member = members[b]
        if member and quest then
            local state, tip = MemberStatus(member, quest, mine)
            H.SetStatusIcon(badge.icon, state)
            badge.name:SetText(H.ClassColoredName(member.name, member.classFile))
            badge:SetWidth(18 + badge.name:GetStringWidth())
            badge.tip = { state = state, text = tip }
            badge:Show()
        else
            badge:Hide()
        end
    end
    local shown = quest ~= nil and #members > 0
    row.status:SetShown(shown)
    if shown then
        row.partyLabel:SetTextColor(ns.Skin.Accent())
    end
    return shown
end

---------------------------------------------------------------------------
-- Drawing
---------------------------------------------------------------------------

-- Shows a message in the list area (an empty list, no search results, ...),
-- y pixels down. Returns the height used so far.
local function ShowMessage(text, y)
    if not page.message then
        page.message = page.content:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        page.message:SetJustifyH("LEFT")
        ns.Skin.Color(page.message, "muted")
    end
    page.message:ClearAllPoints()
    page.message:SetPoint("TOPLEFT", 4, -(y + 4))
    page.message:SetWidth(page.content:GetWidth() - 8)
    page.message:SetText(text)
    page.message:Show()
    return y + page.message:GetStringHeight() + 12
end

-- Draws search results: any quest your race and class can do, whose name
-- contains what you typed. Quests you haven't done come first, then by level.
local function RenderSearch(query, listWidth, sets)
    local found = {}
    for _, id in ipairs(ns.QuestData.Search(query)) do
        local quest = ns.QuestData.Get(id)
        if quest and ns.Compare.CanIDo(quest) then
            table.insert(found, { quest = quest, standing = ns.Compare.MyStanding(quest, sets) })
        end
    end
    table.sort(found, function(a, b)
        local aDone, bDone = a.standing.state == "done", b.standing.state == "done"
        if aDone ~= bDone then
            return bDone
        end
        if (a.quest.level or 0) ~= (b.quest.level or 0) then
            return (a.quest.level or 0) < (b.quest.level or 0)
        end
        return a.quest.name < b.quest.name
    end)

    local y = 0
    local shown = math.min(#found, MAX_RESULTS)
    for i = 1, shown do
        local quest, standing = found[i].quest, found[i].standing
        local row = GetResultRow(i)
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", 0, -y)
        row:SetWidth(listWidth)
        H.SetStatusIcon(row.myBadge.icon, standing.state)
        row.myBadge.tip = { state = standing.state,
                            text = H.StatusSentence(UnitName("player"), standing, quest.id, true) }
        row.text:SetWidth(listWidth - 20 - 2 * (BUTTON_WIDTH + 2) - 4)
        row.text:SetText(H.LevelTag(quest.level, quest.requiredLevel) .. " " .. quest.name
            .. H.Extra("  ·  " .. (quest.group or "")))

        if standing.state == "done" then
            row.add:SetText("Done")
            row.add:SetEnabled(false)
            row.add.tip = nil
        elseif ns.MyList.Has(quest.id) then
            row.add:SetText("On list")
            row.add:SetEnabled(false)
            row.add.tip = nil
        else
            row.add:SetText("Add")
            row.add:SetEnabled(true)
            row.add.tip = "Add it to My list. Earlier quests you need first come along with it."
            row.add.action = function()
                ns.MyList.Add(quest.id)
                UI.RenderMyList()
                UI.RefreshTabs()
            end
        end
        row.info.action = function()
            ns.QuestData.ShowInfo(quest.id, InfoStatus(quest, standing))
        end
        row:Show()
        y = y + LINE_HEIGHT + 6
    end
    for i = shown + 1, #page.results do
        page.results[i]:Hide()
    end

    if #found == 0 then
        y = ShowMessage(("No quests found for \"%s\"."):format(query), y)
    elseif #found > shown then
        y = ShowMessage(("Showing %d of %d. Type more of the name to narrow it down."):format(shown, #found), y)
    end
    page.footer:SetText("Search covers every quest your race and class can do. Clear the box to see My list.")
    return y
end

function UI.RenderMyList(resetScroll)
    local window = UI.GetWindow()
    if not (window and window:IsShown() and UI.selected == UI.MYLIST and page) then
        return
    end
    if drag then
        return -- redrawn when the drag ends
    end

    local sets = ns.Compare.MyQuestSets()
    local list = ns.MyList.Get()
    local doneCount, total = ns.MyList.Progress(sets.done)
    page.title:SetFormattedText("%d of %d done", doneCount, total)
    page.clearDone:SetEnabled(doneCount > 0)
    page.clearAll:SetEnabled(total > 0)

    -- The priority chips: "High (3)", the chosen one highlighted.
    local filter = ns.MyList.GetFilter()
    local counts = { all = #list }
    for _, item in ipairs(list) do
        local key = ns.MyList.GetPriority(item)
        counts[key] = (counts[key] or 0) + 1
    end
    for _, chip in ipairs(page.chips) do
        chip:SetText(("%s (%d)"):format(chip.label, counts[chip.filter] or 0))
        chip:SetWidth(math.ceil(chip:GetFontString():GetStringWidth()) + 16)
        chip:SetStyle(chip.filter == filter and "accent" or nil)
    end

    local listWidth = page.scroll:GetWidth()
    if listWidth < 100 then
        listWidth = window:GetWidth() - 52
    end
    page.content:SetWidth(listWidth)
    if page.message then
        page.message:Hide()
    end

    -- Typing in the search box shows search results instead of the list.
    local query = strtrim(page.search:GetText() or "")
    if query ~= "" then
        for _, row in ipairs(page.rows) do
            row:Hide()
        end
        local y
        if #query < MIN_SEARCH then
            for _, row in ipairs(page.results) do
                row:Hide()
            end
            y = ShowMessage("Keep typing a quest's name...", 0)
        else
            y = RenderSearch(query, listWidth, sets)
        end
        page.content:SetHeight(math.max(1, y))
        if resetScroll then
            page.scroll:ScrollToTop()
        end
        return
    end
    for _, row in ipairs(page.results) do
        row:Hide()
    end
    page.footer:SetText("Drag a quest to move it. Right-click for its priority and more.")

    local members = GroupMembers()
    local canGo = ns.QuestData.CanSetArrow()
    local me = UnitName("player")
    local y, n = 0, 0
    page.visible = {} -- where each shown quest is, for dragging

    for position, item in ipairs(list) do
        if filter == "all" or ns.MyList.GetPriority(item) == filter then
            n = n + 1
            local row = GetRow(n)
            local id = item.id
            local quest = ns.QuestData.Get(id)
            local name = (quest and quest.name) or ns.QuestData.GetName(id) or ("Quest " .. id)
            local standing = quest and ns.Compare.MyStanding(quest, sets)
                or { state = sets.done[id] and "done" or "available" }
            local isDone = standing.state == "done"
            row.itemID = id

            row:ClearAllPoints()
            row:SetPoint("TOPLEFT", 0, -y)
            row:SetWidth(listWidth)
            row:SetAlpha(1)

            -- Buttons: Go only for quests still to do (and with TomTom); Info
            -- for quests we know.
            local buttonSpace = SMALL_WIDTH + 2
            row.go:SetShown(canGo and quest ~= nil and not isDone)
            row.info:SetShown(quest ~= nil)
            for _, button in ipairs({ row.info, row.go }) do
                if button:IsShown() then
                    buttonSpace = buttonSpace + BUTTON_WIDTH + 2
                end
            end
            buttonSpace = buttonSpace + 4
            row.remove.action = function()
                ns.MyList.Remove(id)
                Removed()
            end
            row.info.action = function()
                ns.QuestData.ShowInfo(id, InfoStatus(quest, standing))
            end
            row.go.action = function()
                UI.GoToQuest(quest, standing.state)
            end
            row.menu = RowMenu(item, name, quest, standing)

            -- [your icon] "3. High  [24] Gann's Reclamation", grey once it's done.
            -- The number is its place in the whole list, even when filtered.
            H.SetStatusIcon(row.myBadge.icon, standing.state)
            row.myBadge.tip = {
                state = standing.state,
                text = quest and H.StatusSentence(me, standing, id, true) or H.STATUS[standing.state].label,
            }
            row.text:SetWidth(listWidth - TEXT_LEFT - buttonSpace)
            if isDone then
                row.text:SetText(("%s%d. [%s] %s|r"):format(DONE_COLOR, position,
                    (quest and quest.level and quest.level > 0) and quest.level or "?", name))
            else
                row.text:SetText(("%d. %s%s %s"):format(position, PriorityTag(item),
                    H.LevelTag(quest and quest.level, quest and quest.requiredLevel), name))
            end

            -- Your group, as they stand right now; then the notes under it.
            local hasParty = SetPartyLine(row, members, quest, standing)
            local notes = Notes(item, quest, standing, sets.done)
            row.notes:ClearAllPoints()
            if hasParty then
                row.notes:SetPoint("TOPLEFT", row.status, "BOTTOMLEFT", 0, -1)
            else
                row.notes:SetPoint("TOPLEFT", row.text, "BOTTOMLEFT", 0, -2)
            end
            row.notes:SetWidth(listWidth - TEXT_LEFT - buttonSpace)
            row.notes:SetText(notes)
            row:Show()

            local height = math.max(LINE_HEIGHT, math.ceil(row.text:GetStringHeight()) + 4)
            if hasParty then
                height = height + STATUS_HEIGHT
            end
            height = height + math.max(NOTES_HEIGHT, math.ceil(row.notes:GetStringHeight()) + 4)
            row:SetHeight(height)
            table.insert(page.visible, { id = id, top = y, height = height })
            y = y + height + 10 -- a little space between quests
        end
    end

    for i = n + 1, #page.rows do
        page.rows[i]:Hide()
    end

    -- Nothing to show: say why, and how to add quests.
    if #list == 0 then
        y = ShowMessage("Nothing on My list yet.\n\nOpen a partner's tab and click the + beside a quest, "
            .. "or one of the \"Add all\" buttons. Or type in \"Find any quest\" above to add any quest "
            .. "in the game. Quests you need to do first come along by themselves.", 0)
    elseif n == 0 then
        y = ShowMessage("No quests with this priority. Right-click a quest to set its priority, or click All.", 0)
    end

    page.content:SetHeight(math.max(1, y))
    if resetScroll then
        page.scroll:ScrollToTop()
    end
end
