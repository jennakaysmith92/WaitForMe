-- Wait For Me: making and editing your own to-dos for My list. Opens beside
-- the main window (in the same spot as Info and Filters).
--
-- A to-do has:
--   a name              "Leatherworking to 125"
--   a goal (optional)   one thing the game can check, so it ticks off by itself:
--                       reach a level, have items in your bags, or a skill rank
--   steps (optional)    things you tick off yourself, like "Farm Thick Leather"
-- With no goal and no steps, it gets one box to tick when you're done.
-- The to-do itself is kept in MyList.lua; this file is only the form.

local _, ns = ...
local UI = ns.UI

local PANEL_WIDTH = 330
local CONTENT_WIDTH = 288
local MAX_SKILL_CHIPS = 6
local CONFIRM_TIME = 3 -- seconds Delete waits for the second click

local panel   -- built the first time it opens
local editing -- the id of the to-do being edited, or nil for a new one
local draft   -- what's in the form: { kind, steps = { { text, done } } }

-- The kinds of goal, in the order of their buttons.
local KINDS = {
    { key = "none", label = "Nothing" },
    { key = "level", label = "Level" },
    { key = "item", label = "Items" },
    { key = "skill", label = "Skill" },
}

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------

-- Text you typed, with the "|" character swapped out: the game reads it as
-- the start of a color or link, which would garble the list.
local function Clean(text)
    local cleaned = (text or ""):gsub("|", "/")
    return strtrim(cleaned)
end

-- A grey label in the form.
local function Label(parent, text)
    local label = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    label:SetJustifyH("LEFT")
    label:SetText(text)
    ns.Skin.Color(label, "muted")
    return label
end

-- A small grey note, for "You have 3." and hints.
local function Note(parent)
    local note = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    note:SetJustifyH("LEFT")
    note:SetWidth(CONTENT_WIDTH)
    ns.Skin.Color(note, "muted")
    return note
end

-- A box for a number.
local function NumberBox(parent, width)
    local box = ns.Skin.EditBox(parent, width)
    box:SetNumeric(true)
    box:SetMaxLetters(4)
    return box
end

-- Every text box: Enter and Escape let go of the keyboard.
local function LetGo(box)
    box:HookScript("OnEnterPressed", box.ClearFocus)
    box:HookScript("OnEscapePressed", box.ClearFocus)
end

-- The item in the Items box: { itemID, itemName }. Shift-clicking an item puts
-- its link in the box; a typed name works too if the game knows the item.
local function ReadItem(text)
    local id = tonumber(text:match("|Hitem:(%d+)"))
    local name = text:match("|h%[(.-)%]|h")
    if not id and text ~= "" and GetItemInfo then
        local found, link = GetItemInfo(text)
        if link then
            id = tonumber(link:match("item:(%d+)"))
            name = found
        end
    end
    if not name and text ~= "" then
        name = Clean(text)
    end
    return id, name
end

---------------------------------------------------------------------------
-- Reading the form
---------------------------------------------------------------------------

-- The goal in the form, or nil plus why it isn't ready ("Type the item's name.").
local function ReadGoal()
    local kind = draft.kind
    if kind == "level" then
        local target = tonumber(panel.levelBox:GetText())
        if not target or target < 1 then
            return nil, "Type the level you want to reach."
        end
        return { kind = "level", target = target }
    elseif kind == "item" then
        local id, name = ReadItem(panel.itemBox:GetText() or "")
        if not name then
            return nil, "Type the item's name, or shift-click it in your bags."
        end
        local target = tonumber(panel.countBox:GetText()) or 1
        return { kind = "item", target = math.max(1, target), itemID = id, itemName = name }
    elseif kind == "skill" then
        local skill = Clean(panel.skillBox:GetText())
        local target = tonumber(panel.skillTarget:GetText())
        if skill == "" then
            return nil, "Type the skill's name, or click one of yours."
        end
        if not target or target < 1 then
            return nil, "Type the skill rank you want to reach."
        end
        return { kind = "skill", target = target, skill = skill }
    end
    return nil
end

-- A name made from the goal, for when you leave the name empty.
local function NameFromGoal(goal)
    if not goal then
        return nil
    elseif goal.kind == "level" then
        return ("Reach level %d"):format(goal.target)
    elseif goal.kind == "item" then
        return ("%d %s"):format(goal.target, goal.itemName)
    end
    return ("%s to %d"):format(goal.skill, goal.target)
end

---------------------------------------------------------------------------
-- Laying out the form
---------------------------------------------------------------------------

local Layout -- defined below; the step rows call it

-- Returns step row number i in the form, making it if needed:
--   • Farm Thick Leather                                    [x]
local function GetStepRow(i)
    local row = panel.stepRows[i]
    if row then
        return row
    end
    row = CreateFrame("Frame", nil, panel.content)
    row:SetSize(CONTENT_WIDTH, 20)
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.text:SetPoint("LEFT", 4, 0)
    row.text:SetPoint("RIGHT", -26, 0)
    row.text:SetJustifyH("LEFT")
    row.text:SetWordWrap(false)
    row.remove = UI.MakeButton(row, 22, "×", function(self)
        table.remove(draft.steps, self.index)
        Layout()
    end)
    row.remove:SetHeight(20)
    row.remove:SetPoint("RIGHT")
    panel.stepRows[i] = row
    return row
end

-- Puts a frame y pixels down the form, x across. Returns the next free y.
local function Place(frame, x, y, gap)
    frame:ClearAllPoints()
    frame:SetPoint("TOPLEFT", x, -y)
    frame:Show()
    return y + frame:GetHeight() + (gap or 6)
end

-- Fills in the live notes under the goal: "You're level 23." and so on.
local function UpdateLive()
    if not (panel and panel:IsShown()) then
        return
    end
    local kind = draft.kind
    if kind == "level" then
        panel.levelNote:SetFormattedText("You're level %d now.", UnitLevel("player") or 0)
    elseif kind == "item" then
        local id, name = ReadItem(panel.itemBox:GetText() or "")
        if name then
            local count = ns.MyList.GoalProgress({ kind = "item", target = 1, itemID = id, itemName = name })
            panel.itemNote:SetFormattedText("You have %d in your bags now. Shift-click an item to put it in the box.",
                count)
        else
            panel.itemNote:SetText("Shift-click an item in your bags to put it in the box, or type its name.")
        end
    elseif kind == "skill" then
        local skill = Clean(panel.skillBox:GetText())
        local rank, maxRank, name = ns.MyList.SkillRank(skill)
        if rank then
            panel.skillNote:SetFormattedText("Found it: %s, you're at %d of %d now.", name, rank, maxRank or rank)
        elseif skill ~= "" then
            panel.skillNote:SetText("The game isn't showing that skill. Make sure its heading is open in your "
                .. "Skills tab (K), or type /wfm skills to see what the game reports.")
        else
            panel.skillNote:SetText("")
        end
    end
end

-- Lays out the whole form for the chosen goal and the steps so far.
function Layout()
    local y = 2
    y = Place(panel.titleLabel, 0, y, 4)
    y = Place(panel.titleBox, 0, y, 14)

    -- Ticks off by itself when...  [Nothing] [Level] [Items] [Skill]
    y = Place(panel.goalLabel, 0, y, 4)
    local x = 0
    for _, chip in ipairs(panel.kindChips) do
        chip:SetStyle(chip.kind == draft.kind and "accent" or nil)
        chip:ClearAllPoints()
        chip:SetPoint("TOPLEFT", x, -y)
        x = x + chip:GetWidth() + 4
    end
    y = y + 26

    -- The boxes for the chosen goal; the others hide.
    for _, frame in ipairs(panel.goalFrames) do
        frame:Hide()
    end
    local kind = draft.kind
    if kind == "none" then
        panel.noneNote:SetText("Nothing for the game to check. You tick it off yourself, or tick its steps.")
        y = Place(panel.noneNote, 0, y, 14)
    elseif kind == "level" then
        Place(panel.levelLabel, 0, y + 4)
        y = Place(panel.levelBox, 90, y, 4)
        y = Place(panel.levelNote, 0, y, 14)
    elseif kind == "item" then
        Place(panel.itemLabel, 0, y + 4)
        y = Place(panel.itemBox, 90, y, 6)
        Place(panel.countLabel, 0, y + 4)
        y = Place(panel.countBox, 90, y, 4)
        y = Place(panel.itemNote, 0, y, 14)
    elseif kind == "skill" then
        Place(panel.skillLabel, 0, y + 4)
        y = Place(panel.skillBox, 90, y, 6)
        Place(panel.skillTargetLabel, 0, y + 4)
        y = Place(panel.skillTarget, 90, y, 4)
        -- Your professions, to pick one with a click.
        x = 0
        local professions = ns.MyList.Professions()
        for i, chip in ipairs(panel.skillChips) do
            local name = professions[i]
            if name and i <= MAX_SKILL_CHIPS then
                chip:SetText(name)
                chip:SetWidth(math.ceil(chip:GetFontString():GetStringWidth()) + 16)
                if x + chip:GetWidth() > CONTENT_WIDTH then
                    x, y = 0, y + 24
                end
                chip:ClearAllPoints()
                chip:SetPoint("TOPLEFT", x, -y)
                chip:Show()
                x = x + chip:GetWidth() + 4
            else
                chip:Hide()
            end
        end
        if #professions > 0 then
            y = y + 26
        end
        y = Place(panel.skillNote, 0, y, 14)
    end

    -- Steps (you tick these off yourself)
    y = Place(panel.stepsLabel, 0, y, 4)
    for i, step in ipairs(draft.steps) do
        local row = GetStepRow(i)
        row.text:SetText("• " .. step.text)
        row.remove.index = i
        y = Place(row, 0, y, 2)
    end
    for i = #draft.steps + 1, #panel.stepRows do
        panel.stepRows[i]:Hide()
    end
    local full = #draft.steps >= ns.MyList.MAX_STEPS
    panel.stepBox:SetShown(not full)
    panel.addStep:SetShown(not full)
    if full then
        panel.stepsFull:SetFormattedText("That's the most steps you can have (%d).", ns.MyList.MAX_STEPS)
        y = Place(panel.stepsFull, 0, y + 4, 4)
    else
        panel.stepsFull:Hide()
        Place(panel.addStep, CONTENT_WIDTH - panel.addStep:GetWidth(), y + 4)
        y = Place(panel.stepBox, 0, y + 4, 4)
    end
    panel.content:SetHeight(y + 10)
    UpdateLive()
end

---------------------------------------------------------------------------
-- Building the panel
---------------------------------------------------------------------------

-- Adds what's in the step box as a new step.
local function AddStep()
    local text = Clean(panel.stepBox:GetText())
    if text == "" or #draft.steps >= ns.MyList.MAX_STEPS then
        return
    end
    table.insert(draft.steps, { text = text })
    panel.stepBox:SetText("")
    Layout()
end

local function Save()
    local goal, problem = ReadGoal()
    if problem then
        panel.problem:SetText(problem)
        return
    end
    local title = Clean(panel.titleBox:GetText())
    if title == "" then
        title = NameFromGoal(goal) or ""
    end
    if title == "" then
        panel.problem:SetText("Give it a name.")
        return
    end
    -- A step still in the box counts too, so it isn't lost.
    if Clean(panel.stepBox:GetText()) ~= "" then
        AddStep()
    end
    local steps = {}
    for _, step in ipairs(draft.steps) do
        table.insert(steps, { text = step.text, done = step.done })
    end
    local todo = { title = title, goal = goal, steps = steps }
    if editing and ns.MyList.Has(editing) then
        ns.MyList.UpdateToDo(editing, todo)
        ns.Print("Changed %s.", title)
    else
        ns.MyList.NewToDo(todo)
        ns.Print("Added %s to the top of My list.", title)
    end
    panel:Hide()
    UI.RenderMyList()
    UI.RefreshTabs()
end

local function Build()
    local window = UI.GetWindow()
    panel = CreateFrame("Frame", "WaitForMeToDoEditor", window)
    panel:SetWidth(PANEL_WIDTH)
    panel:SetPoint("TOPLEFT", window, "TOPRIGHT", 4, 0)
    panel:SetPoint("BOTTOMLEFT", window, "BOTTOMRIGHT", 4, 0)
    ns.Skin.Panel(panel, ns.Skin.colors.panel)
    panel:EnableMouse(true)
    panel:Hide()

    panel.title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    panel.title:SetPoint("TOPLEFT", 16, -12)
    ns.Skin.Color(panel.title, "accent")
    local close = ns.Skin.CloseButton(panel)
    close:SetPoint("TOPRIGHT", -6, -6)
    ns.Skin.Divider(panel, 36)

    panel.scroll = ns.Skin.ScrollFrame(panel)
    panel.scroll:SetPoint("TOPLEFT", 16, -46)
    panel.scroll:SetPoint("BOTTOMRIGHT", -24, 72)
    local content = panel.scroll.content
    content:SetWidth(CONTENT_WIDTH)
    panel.content = content

    -- Name
    panel.titleLabel = Label(content, "What do you want to do?")
    panel.titleBox = ns.Skin.EditBox(content, CONTENT_WIDTH, "Like \"Leatherworking to 125\"")
    panel.titleBox:SetMaxLetters(80)
    LetGo(panel.titleBox)

    -- Goal
    panel.goalLabel = Label(content, "Tick it off by itself when I reach...")
    panel.kindChips = {}
    for _, kind in ipairs(KINDS) do
        local chip = UI.MakeButton(content, 60, kind.label, function(self)
            draft.kind = self.kind
            panel.problem:SetText("")
            Layout()
        end)
        chip:SetHeight(20)
        chip:SetWidth(math.ceil(chip:GetFontString():GetStringWidth()) + 20)
        chip.kind = kind.key
        table.insert(panel.kindChips, chip)
    end

    panel.goalFrames = {}
    local function Goal(frame)
        table.insert(panel.goalFrames, frame)
        return frame
    end
    panel.noneNote = Goal(Note(content))

    panel.levelLabel = Goal(Label(content, "Level"))
    panel.levelBox = Goal(NumberBox(content, 50))
    panel.levelNote = Goal(Note(content))

    panel.itemLabel = Goal(Label(content, "Item"))
    panel.itemBox = Goal(ns.Skin.EditBox(content, CONTENT_WIDTH - 90, "Shift-click it in your bags"))
    panel.countLabel = Goal(Label(content, "How many"))
    panel.countBox = Goal(NumberBox(content, 50))
    panel.itemNote = Goal(Note(content))

    panel.skillLabel = Goal(Label(content, "Skill"))
    panel.skillBox = Goal(ns.Skin.EditBox(content, CONTENT_WIDTH - 90, "Like Leatherworking"))
    panel.skillTargetLabel = Goal(Label(content, "Up to"))
    panel.skillTarget = Goal(NumberBox(content, 50))
    panel.skillNote = Goal(Note(content))
    panel.skillChips = {}
    for i = 1, MAX_SKILL_CHIPS do
        local chip = UI.MakeButton(content, 60, "", function(self)
            panel.skillBox:SetText(self:GetText())
            UpdateLive()
        end)
        chip:SetHeight(20)
        panel.skillChips[i] = Goal(chip)
    end

    for _, box in ipairs({ panel.levelBox, panel.itemBox, panel.countBox, panel.skillBox, panel.skillTarget }) do
        LetGo(box)
        box:HookScript("OnTextChanged", function()
            panel.problem:SetText("")
            ns.Try(UpdateLive)
        end)
    end

    -- Shift-clicking an item while the Items box is being typed in puts the
    -- item there. (The game sends item links to the chat box; we only watch.)
    if ChatEdit_InsertLink then
        hooksecurefunc("ChatEdit_InsertLink", function(link)
            if panel:IsShown() and panel.itemBox:HasFocus() and type(link) == "string"
                and link:find("|Hitem:") then
                panel.itemBox:SetText(link)
            end
        end)
    end

    -- Steps
    panel.stepsLabel = Label(content, "Steps (you tick these off yourself)")
    panel.stepRows = {}
    panel.stepBox = ns.Skin.EditBox(content, CONTENT_WIDTH - 54, "Add a step, then press Enter")
    panel.stepBox:SetMaxLetters(80)
    panel.stepBox:HookScript("OnEnterPressed", function()
        ns.Try(AddStep) -- the box keeps the keyboard, so you can type the next one
    end)
    panel.stepBox:HookScript("OnEscapePressed", panel.stepBox.ClearFocus)
    panel.addStep = UI.MakeButton(content, 50, "Add", function()
        AddStep()
    end)
    panel.addStep:SetHeight(22)
    panel.stepsFull = Note(content)

    -- Bottom: what's missing, then [Cancel] [Save]
    local bottomLine = ns.Skin.Divider(panel, 0)
    bottomLine:ClearAllPoints()
    bottomLine:SetPoint("BOTTOMLEFT", 1, 64)
    bottomLine:SetPoint("BOTTOMRIGHT", -1, 64)
    panel.problem = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    panel.problem:SetPoint("BOTTOMLEFT", 16, 44)
    panel.problem:SetPoint("BOTTOMRIGHT", -16, 44)
    panel.problem:SetJustifyH("LEFT")
    panel.problem:SetTextColor(1, 0.45, 0.4)
    panel.save = UI.MakeButton(panel, 80, "Save", Save, "accent")
    panel.save:SetPoint("BOTTOMRIGHT", -16, 12)
    panel.cancel = UI.MakeButton(panel, 80, "Cancel", function()
        panel:Hide()
    end)
    panel.cancel:SetPoint("RIGHT", panel.save, "LEFT", -6, 0)

    -- Delete (only when editing): takes it off My list for good. It asks for
    -- a second click, so one slip doesn't lose it.
    panel.delete = UI.MakeButton(panel, 80, "Delete", function(self)
        if self.armedAt and GetTime() - self.armedAt < CONFIRM_TIME then
            self.armedAt = nil
            self:SetText("Delete")
            local index = editing and ns.MyList.Find(editing)
            local item = index and ns.MyList.Get()[index]
            if item then
                ns.MyList.Remove(editing)
                ns.Print("Deleted %s.", item.todo and item.todo.title or "it")
            end
            panel:Hide()
            UI.RenderMyList()
            UI.RefreshTabs()
            return
        end
        local armedAt = GetTime()
        self.armedAt = armedAt
        self:SetText("Click again")
        C_Timer.After(CONFIRM_TIME, function()
            if self.armedAt == armedAt then
                self.armedAt = nil
                self:SetText("Delete")
            end
        end)
    end)
    panel.delete:SetPoint("BOTTOMLEFT", 16, 12)

    -- Keep "You have 3" current while it's open.
    local sinceUpdate = 0
    panel:SetScript("OnUpdate", function(_, elapsed)
        sinceUpdate = sinceUpdate + elapsed
        if sinceUpdate > 1 then
            sinceUpdate = 0
            ns.Try(UpdateLive)
        end
    end)
end

---------------------------------------------------------------------------
-- Opening and closing
---------------------------------------------------------------------------

-- Opens the form: empty for a new to-do, or filled in to edit to-do id.
function UI.ShowToDoEditor(id)
    if not panel then
        Build()
    end
    -- They share the spot beside the window.
    UI.HideFilters()
    if UI.HideQuestInfo then
        UI.HideQuestInfo()
    end
    UI.HideMenu()

    local index = id and ns.MyList.Find(id)
    local item = index and ns.MyList.Get()[index]
    local todo = item and item.todo
    editing = todo and id or nil
    draft = { kind = "none", steps = {} }
    for _, box in ipairs({ panel.titleBox, panel.levelBox, panel.itemBox, panel.countBox, panel.skillBox,
                           panel.skillTarget, panel.stepBox }) do
        box:SetText("")
        box:ClearFocus()
    end
    panel.problem:SetText("")
    panel.delete:SetShown(todo ~= nil)
    panel.delete.armedAt = nil
    panel.delete:SetText("Delete")

    if todo then
        panel.title:SetText("Edit your own task")
        panel.titleBox:SetText(todo.title or "")
        for _, step in ipairs(todo.steps or {}) do
            table.insert(draft.steps, { text = step.text, done = step.done })
        end
        local goal = todo.goal
        if goal then
            draft.kind = goal.kind
            if goal.kind == "level" then
                panel.levelBox:SetText(tostring(goal.target))
            elseif goal.kind == "item" then
                local link = goal.itemID and GetItemInfo and select(2, GetItemInfo(goal.itemID))
                panel.itemBox:SetText(link or goal.itemName or "")
                panel.countBox:SetText(tostring(goal.target))
            elseif goal.kind == "skill" then
                panel.skillBox:SetText(goal.skill or "")
                panel.skillTarget:SetText(tostring(goal.target))
            end
        end
    else
        panel.title:SetText("Add your own")
        panel.levelBox:SetText(tostring(math.min(60, (UnitLevel("player") or 1) + 1)))
        panel.countBox:SetText("1")
    end

    panel:Show()
    panel.scroll:ScrollToTop()
    Layout()
    if not todo then
        panel.titleBox:SetFocus()
    end
end

function UI.HideToDoEditor()
    if panel then
        panel:Hide()
    end
end
