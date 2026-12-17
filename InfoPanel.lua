-- Wait For Me: the quest Info window. Opens beside the main window (in the
-- same spot as Filters) when you click Info on a quest.
--
-- It shows, top to bottom:
--   the quest's name, level and zone, and where you and your friend stand
--   Your progress     - live from your quest log, if the quest is in it
--   Pick up           - who gives it and where (with Go)
--   What to do        - each objective and where (with Go)
--   Turn in           - who and where (with Go)
--   In your bags      - this quest's items you're carrying right now
--   Requirements      - level, race/class, profession, reputation, earlier quests
--   Rewards           - reputation from our data; items, gold and XP from the
--                       game when the quest is in your log
--   Story             - the quest text, if it's in your log
--   Quest chain       - every step, with a check on the ones you've done
-- Quest data comes from Data\GameData.lua (credited at the bottom).

local addonName, ns = ...
local UI = ns.UI
local QD = ns.QuestData

local PANEL_WIDTH = 330
local GO_WIDTH = 40
local EMPTY = {}

local panel          -- the frame, built the first time it opens
local shownId, shownStatus
local rows = {}      -- reused text rows

local CHECK = "|TInterface\\RaidFrame\\ReadyCheck-Ready:14|t"
local CROSS = "|TInterface\\RaidFrame\\ReadyCheck-NotReady:14|t"
local GREY = "|cffb0b0b0"

---------------------------------------------------------------------------
-- Small helpers
---------------------------------------------------------------------------

local function Grey(text)
    return GREY .. text .. "|r"
end

-- True if you've completed a quest.
local function IsDone(id)
    if C_QuestLog and C_QuestLog.IsQuestFlaggedCompleted then
        return C_QuestLog.IsQuestFlaggedCompleted(id)
    end
    return IsQuestFlaggedCompleted and IsQuestFlaggedCompleted(id) or false
end

-- How many of an item you're carrying.
local function BagCount(itemId)
    local count = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemId))
        or (GetItemCount and GetItemCount(itemId)) or 0
    return count
end

-- A small picture of an item (the same icon as in your bags), as text.
local function ItemIcon(itemId, texture)
    texture = texture
        or (C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(itemId))
        or (GetItemIcon and GetItemIcon(itemId))
    return texture and ("|T" .. texture .. ":18:18:0:0|t ") or ""
end

-- Selects a quest in your quest log (the game only gives rewards and story
-- text for the selected one) and returns a function that puts your selection back.
local function SelectInLog(id, index)
    local previous
    if GetQuestLogSelection then
        previous = GetQuestLogSelection()
    elseif C_QuestLog and C_QuestLog.GetSelectedQuest then
        previous = C_QuestLog.GetSelectedQuest()
    end
    if SelectQuestLogEntry then
        SelectQuestLogEntry(index)
    elseif C_QuestLog and C_QuestLog.SetSelectedQuest then
        C_QuestLog.SetSelectedQuest(id)
    end
    return function()
        if previous == nil then
            return
        end
        if SelectQuestLogEntry and GetQuestLogSelection then
            SelectQuestLogEntry(previous)
        elseif C_QuestLog and C_QuestLog.SetSelectedQuest then
            C_QuestLog.SetSelectedQuest(previous)
        end
    end
end

-- The quest's line number in your quest log, or nil if it's not there.
-- Asks the game directly first; if that gives nothing, reads the log line by line.
local function LogIndex(id)
    if C_QuestLog and C_QuestLog.GetLogIndexForQuestID then
        local index = C_QuestLog.GetLogIndexForQuestID(id)
        if index and index > 0 then
            return index
        end
    end
    for i = 1, 100 do
        local questId, isHeader
        if GetQuestLogTitle then
            local title, _, _, header, _, _, _, logQuestId = GetQuestLogTitle(i)
            if not title then
                return nil
            end
            questId, isHeader = logQuestId, header
        elseif C_QuestLog and C_QuestLog.GetInfo then
            local info = C_QuestLog.GetInfo(i)
            if not info then
                return nil
            end
            questId, isHeader = info.questID, info.isHeader
        else
            return nil
        end
        if not isHeader and questId == id then
            return i
        end
    end
end

-- "Mulgore (45.3, 60.1)" for something in one spot, or "Mulgore, The Barrens"
-- for something found all over. nil if we don't know where.
local function WhereText(where)
    if not where then
        return nil
    end
    local zones, total = {}, 0
    for area, points in pairs(where) do
        zones[#zones + 1] = { area = area, n = points.n or #points, first = points[1] }
        total = total + (points.n or #points)
    end
    if #zones == 0 then
        return nil
    end
    table.sort(zones, function(a, b)
        return a.n > b.n
    end)
    local function Name(area)
        return QD.GetZoneName(area) or "an unknown zone"
    end
    if total == 1 then
        local p = zones[1].first
        if p[1] < 0 then
            return Name(zones[1].area) .. " (inside)"
        end
        return ("%s (%.1f, %.1f)"):format(Name(zones[1].area), p[1], p[2])
    end
    local names = {}
    for i = 1, math.min(3, #zones) do
        names[i] = Name(zones[i].area)
    end
    local text = table.concat(names, ", ")
    if #zones > 3 then
        text = text .. (" and %d more"):format(#zones - 3)
    end
    return text
end

-- Where an NPC or object is, combining their `where` tables.
local function EntityWhere(list, getter)
    local combined
    for _, id in ipairs(list or EMPTY) do
        local thing = getter(id)
        if thing and thing.where then
            combined = combined or {}
            for area, points in pairs(thing.where) do
                local into = combined[area]
                if not into then
                    into = { n = 0 }
                    combined[area] = into
                end
                into.n = into.n + (points.n or #points)
                for _, p in ipairs(points) do
                    into[#into + 1] = p
                end
            end
        end
    end
    return combined
end

-- Names of NPCs (or objects) in a list, joined: "Grull Hawkwind, Mull Thunderhorn".
local function Names(list, getter, max)
    local names = {}
    for _, id in ipairs(list or EMPTY) do
        local thing = getter(id)
        if thing and thing.name then
            names[#names + 1] = thing.name
            if max and #names >= max then
                break
            end
        end
    end
    return table.concat(names, ", ")
end

local PROFESSIONS = {
    [129] = "First Aid", [164] = "Blacksmithing", [165] = "Leatherworking", [171] = "Alchemy",
    [182] = "Herbalism", [185] = "Cooking", [186] = "Mining", [197] = "Tailoring",
    [202] = "Engineering", [333] = "Enchanting", [356] = "Fishing", [393] = "Skinning",
    [633] = "Lockpicking", [755] = "Jewelcrafting", [762] = "Riding",
}

-- Reputation points (counted from Neutral) as a standing name.
local STANDINGS = {
    { 42000, "Exalted" }, { 21000, "Revered" }, { 9000, "Honored" }, { 3000, "Friendly" },
    { 0, "Neutral" }, { -3000, "Unfriendly" }, { -6000, "Hostile" },
}
local function StandingName(points)
    for _, standing in ipairs(STANDINGS) do
        if points >= standing[1] then
            return standing[2]
        end
    end
    return "Hated"
end

-- True if a bit mask (races or classes) includes number `id`.
local function MaskHas(mask, id)
    if not mask or mask == 0 then
        return true
    end
    local bit = 2 ^ (id - 1)
    return (mask % (bit * 2)) >= bit
end

-- The steps of the quest chain this quest is in, first to last, following
-- each quest's "next" link. Built from a reverse lookup made once.
local previousOf
local function ChainOf(id)
    if not previousOf then
        previousOf = {}
        for questId, quest in pairs(ns.Data.quests) do
            if quest.next and not previousOf[quest.next] then
                previousOf[quest.next] = questId
            end
        end
    end
    local first, seen = id, { [id] = true }
    while previousOf[first] and not seen[previousOf[first]] do
        first = previousOf[first]
        seen[first] = true
    end
    local chain, current = {}, first
    local visited = {}
    while current and not visited[current] and #chain < 40 do
        visited[current] = true
        if ns.Data.quests[current] then
            chain[#chain + 1] = current
        end
        current = ns.Data.quests[current] and ns.Data.quests[current].next
    end
    return chain
end

---------------------------------------------------------------------------
-- The frame
---------------------------------------------------------------------------

-- Points the TomTom arrow at the nearest of `places` and says so in chat.
local function GoTo(places, title)
    local place = QD.NearestPlace(places)
    if place and QD.SetArrowTo(place, title) then
        ns.Print("TomTom arrow set: %s.", title or place.label or "there")
    else
        ns.Print("No map location is known for that.")
    end
end

local function GetRow(i)
    local row = rows[i]
    if row then
        return row
    end
    row = CreateFrame("Frame", nil, panel.content)
    row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    row.text:SetPoint("TOPLEFT", 0, -2)
    row.text:SetJustifyH("LEFT")
    row.text:SetJustifyV("TOP")
    row.text:SetWordWrap(true)
    row.go = ns.Skin.Button(row, GO_WIDTH, "Go", function(self)
        GoTo(self.places, self.title)
    end, "accent")
    row.go:SetHeight(18)
    row.go:SetPoint("TOPRIGHT", 0, 0)
    -- Item links in the text show their tooltip on hover.
    row:EnableMouse(true)
    if row.SetHyperlinksEnabled then
        row:SetHyperlinksEnabled(true)
    end
    row:SetScript("OnHyperlinkEnter", function(self, link)
        GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
        GameTooltip:SetHyperlink(link)
        GameTooltip:Show()
    end)
    row:SetScript("OnHyperlinkLeave", function()
        GameTooltip:Hide()
    end)
    row:SetScript("OnMouseUp", function(self)
        if self.onClick then
            ns.Try(self.onClick)
        end
    end)
    rows[i] = row
    return row
end

local function Build()
    local window = UI.GetWindow()
    panel = CreateFrame("Frame", "WaitForMeQuestInfo", window)
    panel:SetWidth(PANEL_WIDTH)
    panel:SetPoint("TOPLEFT", window, "TOPRIGHT", 4, 0)
    panel:SetPoint("BOTTOMLEFT", window, "BOTTOMRIGHT", 4, 0)
    ns.Skin.Panel(panel, ns.Skin.colors.panel)
    panel:EnableMouse(true)
    panel:Hide()

    panel.title = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    panel.title:SetPoint("TOPLEFT", 16, -12)
    panel.title:SetPoint("RIGHT", -34, 0)
    panel.title:SetJustifyH("LEFT")
    panel.title:SetWordWrap(false)
    ns.Skin.Color(panel.title, "accent")

    local close = ns.Skin.CloseButton(panel)
    close:SetPoint("TOPRIGHT", -6, -6)
    ns.Skin.Divider(panel, 36)

    panel.scroll = ns.Skin.ScrollFrame(panel)
    panel.scroll:SetPoint("TOPLEFT", 14, -44)
    panel.scroll:SetPoint("BOTTOMRIGHT", -24, 30)
    panel.content = panel.scroll.content

    panel.credit = panel:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    panel.credit:SetPoint("BOTTOMLEFT", 14, 10)
    panel.credit:SetPoint("BOTTOMRIGHT", -14, 10)
    panel.credit:SetJustifyH("LEFT")
    panel.credit:SetText("Quest data from the Questie project (GPLv3).")
end

---------------------------------------------------------------------------
-- Drawing the quest
---------------------------------------------------------------------------

local renderedAt = 0

local function Render(resetScroll)
    renderedAt = GetTime()
    local quest = QD.Get(shownId)
    local data = quest and quest.data
    if not data then
        panel.title:SetText("Unknown quest")
        for _, row in ipairs(rows) do
            row:Hide()
        end
        return
    end
    panel.title:SetText(data.name)

    local width = panel.scroll:GetWidth()
    panel.content:SetWidth(width)
    local n, y = 0, 0

    -- Adds one line. opts: font, indent, color ("accent"/"text"), places +
    -- title (adds a Go button), onClick, gap (space above).
    local function Line(text, opts)
        opts = opts or EMPTY
        n = n + 1
        local row = GetRow(n)
        y = y + (opts.gap or 0)
        local indent = opts.indent or 0
        local hasGo = opts.places and #opts.places > 0 and QD.CanSetArrow()
        row:ClearAllPoints()
        row:SetPoint("TOPLEFT", indent, -y)
        row:SetWidth(width - indent)
        row.text:SetFontObject(opts.font or "GameFontHighlight")
        ns.Skin.Color(row.text, opts.color or "text")
        row.text:SetWidth(width - indent - (hasGo and (GO_WIDTH + 6) or 0))
        row.text:SetText(text)
        row.go:SetShown(hasGo and true or false)
        row.go.places, row.go.title = opts.places, opts.title
        row.onClick = opts.onClick
        local height = math.max(hasGo and 20 or 16, math.ceil(row.text:GetStringHeight()) + 4)
        row:SetHeight(height)
        row:Show()
        y = y + height
    end
    local function Section(title)
        Line(title, { font = "GameFontNormalLarge", color = "accent", gap = 10 })
    end

    -- Header: level (colored by how it compares to yours), zone and status.
    --   Level 24 quest · you need level 17      (red: you can't take it yet)
    --   Level 24 quest · from level 17          (yellow / green)
    --   Level 8 quest · low level               (grey)
    --   Zone: The Barrens
    local header
    if data.level and data.level > 0 then
        local color, code = ns.Compare.LevelColor(data.level, data.reqLevel)
        header = code .. ("Level %d quest"):format(data.level) .. "|r"
        if color == "red" then
            header = header .. code .. (" · you need level %d"):format(data.reqLevel) .. "|r"
        elseif color == "grey" then
            header = header .. Grey(" · low level")
        elseif data.reqLevel and data.reqLevel > 0 then
            header = header .. Grey((" · from level %d"):format(data.reqLevel))
        end
    else
        header = "Level unknown"
    end
    Line(header)
    Line(Grey("Zone: " .. (data.group or "unknown") .. (data.repeatable and " · repeatable" or "")))
    if shownStatus then
        Line(shownStatus, { gap = 6 })
    end

    -- Only quests really in your log have progress, rewards and story text.
    local inLog = false
    for _, id in ipairs((ns.GetAcceptedQuestIDs())) do
        if id == shownId then
            inLog = true
            break
        end
    end
    local logIndex = inLog and LogIndex(shownId)

    -- How many of something an objective needs, e.g. 8 for "Bristleback Quilboar
    -- slain: 0/8". Our data doesn't have counts, but the game often knows them
    -- (even for quests you don't have yet), matched here by name.
    local gameObjectives = C_QuestLog and C_QuestLog.GetQuestObjectives
        and C_QuestLog.GetQuestObjectives(shownId) or EMPTY
    local function Count(name)
        if not name then
            return ""
        end
        for _, objective in ipairs(gameObjectives) do
            if objective.text and objective.numRequired and objective.numRequired > 0
                    and objective.text:find(name, 1, true) then
                return (" (%d)"):format(objective.numRequired)
            end
        end
        return ""
    end

    -- Your progress, live from the quest log.
    if logIndex then
        local objectives = C_QuestLog and C_QuestLog.GetQuestObjectives
            and C_QuestLog.GetQuestObjectives(shownId)
        if objectives and #objectives > 0 then
            Section("Your progress")
            for _, objective in ipairs(objectives) do
                Line((objective.finished and CHECK or CROSS) .. " " .. (objective.text or ""), { indent = 8 })
            end
        end
    end

    -- Pick up.
    local starts = data.starts or EMPTY
    if starts.npc or starts.object or starts.item then
        Section("Pick up")
        if starts.npc then
            local npc = QD.GetNPC(starts.npc[1])
            local name = Names(starts.npc, QD.GetNPC, 3)
            if npc and npc.title then
                name = name .. Grey(" <" .. npc.title .. ">")
            end
            Line(name, { indent = 8, places = QD.NPCPlaces(starts.npc), title = "Pick up " .. data.name })
            local where = WhereText(EntityWhere(starts.npc, QD.GetNPC))
            if where then
                Line(Grey(where), { indent = 8 })
            end
        end
        if starts.object then
            Line(Names(starts.object, QD.GetObject, 3), { indent = 8,
                places = QD.ObjectPlaces(starts.object), title = "Pick up " .. data.name })
            local where = WhereText(EntityWhere(starts.object, QD.GetObject))
            if where then
                Line(Grey(where), { indent = 8 })
            end
        end
        if starts.item then
            local item = QD.GetItem(starts.item[1])
            Line("Starts from an item: " .. (item and item.name or "?"), { indent = 8,
                places = QD.ItemPlaces(starts.item), title = item and item.name })
            if item and item.drops then
                Line(Grey("Drops from " .. Names(item.drops, QD.GetNPC, 4)), { indent = 8 })
            end
        end
    end

    -- What to do.
    local objectives = data.objectives or EMPTY
    local hasObjectives = data.text or next(objectives) or data.explore or data.extra
    if hasObjectives then
        Section("What to do")
        for _, text in ipairs(data.text or EMPTY) do
            Line(text, { indent = 8 })
        end
        for _, kill in ipairs(objectives.kill or EMPTY) do
            local npc = QD.GetNPC(kill[1])
            local name = kill[2] or (npc and npc.name) or "?"
            Line("Kill: " .. name .. Count(name), { indent = 8, gap = 4, places = QD.NPCPlaces({ kill[1] }), title = name })
            local where = npc and WhereText(npc.where)
            if where then
                Line(Grey(where), { indent = 16 })
            end
        end
        for _, credit in ipairs(objectives.credit or EMPTY) do
            Line((credit[2] or ("Defeat " .. Names(credit[1], QD.GetNPC, 3))) .. Count(credit[2]), { indent = 8, gap = 4,
                places = QD.NPCPlaces(credit[1]), title = credit[2] })
            local where = WhereText(EntityWhere(credit[1], QD.GetNPC))
            if where then
                Line(Grey(where), { indent = 16 })
            end
        end
        for _, object in ipairs(objectives.object or EMPTY) do
            local thing = QD.GetObject(object[1])
            local name = object[2] or (thing and thing.name) or "?"
            Line("Use: " .. name .. Count(name), { indent = 8, gap = 4, places = QD.ObjectPlaces({ object[1] }), title = name })
            local where = thing and WhereText(thing.where)
            if where then
                Line(Grey(where), { indent = 16 })
            end
        end
        for _, entry in ipairs(objectives.item or EMPTY) do
            local item = QD.GetItem(entry[1])
            local name = entry[2] or (item and item.name) or "?"
            Line("Collect: " .. name .. Count(name), { indent = 8, gap = 4, places = QD.ItemPlaces({ entry[1] }), title = name })
            if item and item.drops then
                Line(Grey("Drops from " .. Names(item.drops, QD.GetNPC, 4)), { indent = 16 })
                local where = WhereText(EntityWhere(item.drops, QD.GetNPC))
                if where then
                    Line(Grey(where), { indent = 16 })
                end
            elseif item and item.objects then
                Line(Grey("Found in " .. Names(item.objects, QD.GetObject, 4)), { indent = 16 })
            elseif item and item.vendors then
                Line(Grey("Sold by " .. Names(item.vendors, QD.GetNPC, 3)), { indent = 16 })
            end
        end
        if objectives.reputation then
            local faction = QD.GetFactionName(objectives.reputation[1]) or "a faction"
            Line(("Reach %s with %s"):format(StandingName(objectives.reputation[2] or 0), faction),
                { indent = 8, gap = 4 })
        end
        for _, spell in ipairs(objectives.spell or EMPTY) do
            if spell[1] then
                Line(spell[1], { indent = 8, gap = 4 })
            end
        end
        if data.explore then
            Line("Explore: " .. (data.explore.text or "the area"), { indent = 8, gap = 4,
                places = QD.WherePlaces(data.explore.where, data.explore.text), title = data.explore.text })
            local where = WhereText(data.explore.where)
            if where then
                Line(Grey(where), { indent = 16 })
            end
        end
        for _, extra in ipairs(data.extra or EMPTY) do
            if extra.text then
                Line(extra.text, { indent = 8, gap = 4,
                    places = QD.WherePlaces(extra.where, extra.text), title = extra.text })
            end
        end
    end

    -- Turn in.
    local ends = data.ends or EMPTY
    if ends.npc or ends.object then
        Section("Turn in")
        local list, getter = ends.npc or ends.object, ends.npc and QD.GetNPC or QD.GetObject
        local first = getter(list[1])
        local name = Names(list, getter, 3)
        if first and first.title then
            name = name .. Grey(" <" .. first.title .. ">")
        end
        Line(name, { indent = 8, places = ends.npc and QD.NPCPlaces(ends.npc) or QD.ObjectPlaces(ends.object),
            title = "Turn in " .. data.name })
        local where = WhereText(EntityWhere(list, getter))
        if where then
            Line(Grey(where), { indent = 8 })
        end
    end

    -- In your bags: only for quests where you collect items. Each item the quest
    -- asks for, with its bag icon and how many you're carrying right now.
    if objectives.item then
        Section("In your bags")
        for _, entry in ipairs(objectives.item) do
            local id = entry[1]
            local item = QD.GetItem(id)
            local name = item and item.name or entry[2] or ("Item " .. id)
            local count = BagCount(id)
            local countText = count > 0 and ("  x%d"):format(count) or Grey("  none yet")
            Line(ItemIcon(id) .. name .. countText, { indent = 8 })
        end
    end

    -- Requirements.
    Section("Requirements")
    local myLevel = UnitLevel("player")
    if data.reqLevel and data.reqLevel > 0 then
        Line(((myLevel >= data.reqLevel) and CHECK or CROSS) .. (" Level %d"):format(data.reqLevel), { indent = 8 })
    end
    if data.maxLevel and data.maxLevel > 0 then
        Line(((myLevel <= data.maxLevel) and CHECK or CROSS) .. (" Level %d or lower"):format(data.maxLevel),
            { indent = 8 })
    end
    if data.races then
        local _, _, raceId = UnitRace("player")
        Line((MaskHas(data.races, raceId) and (CHECK .. " Your race can do it")
            or (CROSS .. " Not for your race")), { indent = 8 })
    end
    if data.classes then
        local names = {}
        for classId = 1, 12 do
            if MaskHas(data.classes, classId) then
                local className = GetClassInfo and GetClassInfo(classId)
                if className then
                    names[#names + 1] = className
                end
            end
        end
        local _, _, myClass = UnitClass("player")
        Line((MaskHas(data.classes, myClass) and CHECK or CROSS) .. " Class: " .. table.concat(names, ", "),
            { indent = 8 })
    end
    if data.skill then
        Line(("%s (%d)"):format(PROFESSIONS[data.skill[1]] or "A profession", data.skill[2] or 0), { indent = 8 })
    end
    if data.minRep then
        local faction = QD.GetFactionName(data.minRep[1]) or "a faction"
        Line(("%s with %s"):format(StandingName(data.minRep[2] or 0), faction), { indent = 8 })
    end
    local before = {}
    for _, id in ipairs(data.preGroup or EMPTY) do
        before[#before + 1] = { id = id }
    end
    for _, id in ipairs(data.preSingle or EMPTY) do
        before[#before + 1] = { id = id, any = #(data.preSingle) > 1 }
    end
    for _, pre in ipairs(before) do
        local name = QD.GetName(pre.id) or ("Quest " .. pre.id)
        Line((IsDone(pre.id) and CHECK or CROSS) .. " " .. name .. (pre.any and Grey(" (any one)") or ""),
            { indent = 8, onClick = function()
                UI.ShowQuestInfo(pre.id)
            end })
    end
    for _, id in ipairs(data.needsItems or EMPTY) do
        local item = QD.GetItem(id)
        Line(((BagCount(id) > 0) and CHECK or CROSS) .. " Have " .. (item and item.name or ("item " .. id)),
            { indent = 8 })
    end
    if not (data.reqLevel and data.reqLevel > 0) and #before == 0 and not (data.races or data.classes
            or data.skill or data.minRep or data.maxLevel and data.maxLevel > 0) then
        Line(Grey("None"), { indent = 8 })
    end

    -- Rewards: reputation from our data; the rest from the game when it's in your log.
    -- Each kind of reward gets its own small heading: Money, Experience, Items,
    -- Choose one, Reputation.
    Section("Rewards")
    local function SubHeading(text)
        Line(text, { font = "GameFontNormal", color = "text", indent = 8, gap = 4 })
    end
    local function ItemLine(link, name, texture, count, indent)
        Line(ItemIcon(nil, texture) .. (link or name or "?") .. ((count and count > 1) and (" x" .. count) or ""),
            { indent = indent })
    end

    local story
    local gotRewards = false
    if logIndex then
        -- The game only gives rewards and story text for the selected quest in
        -- your log, so select it, read, and put your selection back. The quest ID
        -- is passed too, for game versions whose functions ask for it.
        local restore = SelectInLog(shownId, logIndex)
        local ok, err = pcall(function()
            local money = GetQuestLogRewardMoney and GetQuestLogRewardMoney(shownId) or 0
            if money and money > 0 then
                gotRewards = true
                SubHeading("Money")
                Line(GetCoinTextureString and GetCoinTextureString(money) or (money .. " copper"), { indent = 16 })
            end
            local xp = GetQuestLogRewardXP and GetQuestLogRewardXP(shownId) or 0
            if xp and xp > 0 then
                gotRewards = true
                SubHeading("Experience")
                Line(("%d XP"):format(xp), { indent = 16 })
            end
            local numItems = GetNumQuestLogRewards and GetNumQuestLogRewards(shownId) or 0
            if numItems > 0 then
                gotRewards = true
                SubHeading("Items")
                for i = 1, numItems do
                    local name, texture, count = GetQuestLogRewardInfo(i, shownId)
                    ItemLine(GetQuestLogItemLink and GetQuestLogItemLink("reward", i), name, texture, count, 16)
                end
            end
            local numChoices = GetNumQuestLogChoices and GetNumQuestLogChoices(shownId) or 0
            if numChoices > 0 then
                gotRewards = true
                SubHeading("Choose one")
                for i = 1, numChoices do
                    local name, texture, count = GetQuestLogChoiceInfo(i, shownId)
                    ItemLine(GetQuestLogItemLink and GetQuestLogItemLink("choice", i), name, texture, count, 16)
                end
            end
            story = GetQuestLogQuestText and GetQuestLogQuestText(logIndex)
        end)
        restore()
        if not ok then
            Line(Grey("Couldn't read rewards from the game: " .. tostring(err)), { indent = 8 })
        end
    end

    if data.repReward then
        SubHeading("Reputation")
        for _, pair in ipairs(data.repReward) do
            local faction = QD.GetFactionName(pair[1]) or "a faction"
            Line(("%+d with %s"):format(pair[2] or 0, faction), { indent = 16 })
        end
    end
    if not logIndex then
        Line(Grey("Money, experience and item rewards show once the quest is in your log."), { indent = 8, gap = 4 })
    elseif not gotRewards and not data.repReward then
        Line(Grey("No rewards listed."), { indent = 8 })
    end

    -- Story, when the game gives it to us.
    if story and story ~= "" then
        Section("Story")
        Line(Grey(story), { indent = 8 })
    end

    -- Quest chain.
    local chain = ChainOf(shownId)
    if #chain > 1 then
        Section("Quest chain")
        for step, id in ipairs(chain) do
            local name = QD.GetName(id) or ("Quest " .. id)
            local mark = IsDone(id) and CHECK or "    "
            local text = ("%s %d. %s"):format(mark, step, name)
            if id == shownId then
                text = ns.Skin.AccentCode() .. ("%d. %s"):format(step, name) .. "|r" .. Grey("  (this one)")
                text = "    " .. text
            end
            Line(text, { indent = 8, onClick = id ~= shownId and function()
                UI.ShowQuestInfo(id)
            end or nil })
        end
    end

    for i = n + 1, #rows do
        rows[i]:Hide()
    end
    panel.content:SetHeight(math.max(1, y + 10))
    if resetScroll then
        panel.scroll:ScrollToTop()
    end
end

---------------------------------------------------------------------------
-- Opening and closing
---------------------------------------------------------------------------

-- Opens the Info window on a quest. status (optional) is the "you / your
-- friend" text from the list.
function UI.ShowQuestInfo(id, status)
    if not panel then
        Build()
    end
    UI.HideFilters() -- they share the spot beside the window
    if UI.HideToDoEditor then
        UI.HideToDoEditor()
    end
    shownId, shownStatus = id, status
    panel:Show()
    ns.Try(Render, true)
end

function UI.HideQuestInfo()
    if panel then
        panel:Hide()
    end
end

-- Keep it current while it's open: bags, quest progress, turn-ins. Redraws at
-- most once a second, since some of these events come in bursts.
local events = CreateFrame("Frame")
events:RegisterEvent("BAG_UPDATE_DELAYED")
events:RegisterEvent("QUEST_LOG_UPDATE")
events:RegisterEvent("QUEST_TURNED_IN")
events:RegisterEvent("PLAYER_LEVEL_UP")
local pending = false
events:SetScript("OnEvent", function(_, event)
    if pending or not (panel and panel:IsShown()) then
        return
    end
    -- Reading rewards selects the quest in your log, which can itself send
    -- QUEST_LOG_UPDATE; ignore that echo so we don't redraw forever.
    if event == "QUEST_LOG_UPDATE" and GetTime() - renderedAt < 2 then
        return
    end
    pending = true
    C_Timer.After(1, function()
        pending = false
        if panel and panel:IsShown() then
            ns.Try(Render)
        end
    end)
end)
