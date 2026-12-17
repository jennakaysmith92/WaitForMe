-- Wait For Me: the addon's look. A flat, modern style instead of the game's
-- textured red and gold: dark panels, thin light borders, and one accent color.
--
-- All colors live in Skin.colors, so a later appearance setting only has to
-- change this table. If EllesmereUI is installed, its accent color is used, so
-- Wait For Me matches the rest of your UI; otherwise we use our own light blue.

local addonName, ns = ...

local Skin = {}
ns.Skin = Skin

local FLAT = "Interface\\Buttons\\WHITE8X8" -- a plain white square, tinted to any color

Skin.colors = {
    window = { 0.06, 0.06, 0.07, 0.96 },  -- window background
    panel = { 0.09, 0.09, 0.11, 0.98 },   -- side panels (Filters)
    border = { 1, 1, 1, 0.10 },           -- thin outlines
    divider = { 1, 1, 1, 0.07 },          -- lines between sections
    button = { 1, 1, 1, 0.06 },
    buttonHover = { 1, 1, 1, 0.12 },
    buttonDown = { 1, 1, 1, 0.18 },
    input = { 0, 0, 0, 0.35 },            -- text boxes
    text = { 0.92, 0.92, 0.92 },
    muted = { 0.62, 0.62, 0.62 },
    accent = { 0.40, 0.80, 1.00 },        -- used when EllesmereUI isn't installed
}

-- The accent color: EllesmereUI's if it's installed, otherwise ours.
function Skin.Accent()
    if EllesmereUI and EllesmereUI.ResolveActiveAccent then
        local ok, r, g, b = pcall(EllesmereUI.ResolveActiveAccent)
        if ok and type(r) == "number" then
            return r, g, b
        end
    end
    return unpack(Skin.colors.accent)
end

-- The accent color as a text color code, for coloring part of a line.
function Skin.AccentCode()
    local r, g, b = Skin.Accent()
    return ("|cff%02x%02x%02x"):format(r * 255, g * 255, b * 255)
end

---------------------------------------------------------------------------
-- Building blocks
---------------------------------------------------------------------------

-- Fills a frame with a flat color. Returns the texture.
function Skin.Fill(frame, color, layer)
    local texture = frame:CreateTexture(nil, layer or "BACKGROUND")
    texture:SetTexture(FLAT)
    texture:SetVertexColor(unpack(color))
    texture:SetAllPoints()
    return texture
end

-- Draws a 1-pixel outline around a frame.
function Skin.Border(frame, color)
    color = color or Skin.colors.border
    local edges = {}
    for _, side in ipairs({ "TOP", "BOTTOM", "LEFT", "RIGHT" }) do
        local edge = frame:CreateTexture(nil, "BORDER")
        edge:SetTexture(FLAT)
        edge:SetVertexColor(unpack(color))
        if side == "TOP" or side == "BOTTOM" then
            edge:SetPoint(side .. "LEFT")
            edge:SetPoint(side .. "RIGHT")
            edge:SetHeight(1)
        else
            edge:SetPoint("TOP" .. side)
            edge:SetPoint("BOTTOM" .. side)
            edge:SetWidth(1)
        end
        edges[side] = edge
    end
    return edges
end

-- A thin horizontal line across a frame, `y` pixels down from its top.
function Skin.Divider(frame, y, left, right)
    local line = frame:CreateTexture(nil, "ARTWORK")
    line:SetTexture(FLAT)
    line:SetVertexColor(unpack(Skin.colors.divider))
    line:SetHeight(1)
    line:SetPoint("TOPLEFT", left or 1, -y)
    line:SetPoint("TOPRIGHT", -(right or 1), -y)
    return line
end

-- Gives a frame the dark background and thin outline.
function Skin.Panel(frame, color)
    Skin.Fill(frame, color or Skin.colors.window)
    Skin.Border(frame)
end

-- Colors a font string with one of Skin.colors ("text", "muted") or the accent.
function Skin.Color(fontString, which)
    if which == "accent" then
        fontString:SetTextColor(Skin.Accent())
    else
        fontString:SetTextColor(unpack(Skin.colors[which or "text"]))
    end
end

---------------------------------------------------------------------------
-- Buttons
---------------------------------------------------------------------------

-- A flat button. style "accent" fills it with the accent color (for the main
-- action on a row, like Share or Go). Errors in onClick are reported in chat.
function Skin.Button(parent, width, label, onClick, style)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(width, 22)

    local isAccent = style == "accent"
    local background = button:CreateTexture(nil, "BACKGROUND")
    background:SetTexture(FLAT)
    background:SetAllPoints()
    Skin.Border(button)

    local text = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    text:SetPoint("CENTER")
    button:SetFontString(text)
    button:SetText(label)

    -- Sets the background for the button's state: "normal", "hover" or "down".
    local function Paint(state)
        if isAccent then
            local r, g, b = Skin.Accent()
            local alpha = (state == "down" and 0.55) or (state == "hover" and 0.45) or 0.32
            background:SetVertexColor(r, g, b, alpha)
        else
            local color = (state == "down" and Skin.colors.buttonDown)
                or (state == "hover" and Skin.colors.buttonHover) or Skin.colors.button
            background:SetVertexColor(unpack(color))
        end
    end
    Paint("normal")

    -- Switches between the plain and "accent" look (list rows reuse their buttons).
    function button:SetStyle(newStyle)
        isAccent = newStyle == "accent"
        Paint("normal")
    end

    button:SetScript("OnEnter", function(self)
        if self:IsEnabled() then
            Paint("hover")
        end
    end)
    button:SetScript("OnLeave", function()
        Paint("normal")
    end)
    button:SetScript("OnMouseDown", function(self)
        if self:IsEnabled() then
            Paint("down")
        end
    end)
    button:SetScript("OnMouseUp", function(self)
        Paint(self:IsMouseOver() and "hover" or "normal")
    end)
    button:SetScript("OnEnable", function(self)
        self:SetAlpha(1)
    end)
    button:SetScript("OnDisable", function(self)
        self:SetAlpha(0.4)
        Paint("normal")
    end)
    button:SetScript("OnClick", function(self)
        if onClick then
            ns.Try(onClick, self)
        end
    end)
    return button
end

-- A small "x" button for closing a window or panel.
function Skin.CloseButton(parent, onClick)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(20, 20)
    local text = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightLarge")
    text:SetPoint("CENTER", 0, 1)
    text:SetText("×")
    Skin.Color(text, "muted")
    button:SetScript("OnEnter", function()
        Skin.Color(text, "text")
    end)
    button:SetScript("OnLeave", function()
        Skin.Color(text, "muted")
    end)
    button:SetScript("OnClick", function()
        ns.Try(onClick or function()
            parent:Hide()
        end)
    end)
    return button
end

-- A tab: plain text, with an accent-colored line under it when selected.
-- Call tab:SetSelected(true or false).
function Skin.Tab(parent, label, onClick)
    local tab = CreateFrame("Button", nil, parent)
    tab:SetHeight(24)
    local text = tab:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("CENTER", 0, 1)
    tab:SetFontString(text)

    local hover = Skin.Fill(tab, Skin.colors.button, "BACKGROUND")
    hover:Hide()
    local underline = tab:CreateTexture(nil, "ARTWORK")
    underline:SetTexture(FLAT)
    underline:SetHeight(2)
    underline:SetPoint("BOTTOMLEFT", 4, 0)
    underline:SetPoint("BOTTOMRIGHT", -4, 0)

    function tab:SetSelected(selected)
        self.selected = selected
        underline:SetVertexColor(Skin.Accent())
        underline:SetShown(selected)
        Skin.Color(text, selected and "text" or "muted")
    end

    -- A small "x" on the right of the tab, for closing it. Hidden unless the tab
    -- is closable; clicking it calls tab.onClose (not the tab's own click).
    local close = CreateFrame("Button", nil, tab)
    close:SetSize(16, 16)
    close:SetPoint("RIGHT", -4, 1)
    local closeText = close:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    closeText:SetPoint("CENTER")
    closeText:SetText("×")
    Skin.Color(closeText, "muted")
    close:SetScript("OnEnter", function()
        Skin.Color(closeText, "text")
        hover:Show()
    end)
    close:SetScript("OnLeave", function()
        Skin.Color(closeText, "muted")
        if not tab:IsMouseOver() then
            hover:Hide()
        end
    end)
    close:SetScript("OnClick", function()
        if tab.onClose then
            ns.Try(tab.onClose, tab)
        end
    end)
    close:Hide()

    -- The tab's width follows its text (plus room for the "x" if it has one).
    function tab:SetLabel(newLabel)
        self:SetText(newLabel)
        local closeRoom = close:IsShown() and 14 or 0
        text:ClearAllPoints()
        text:SetPoint("CENTER", -closeRoom / 2, 1)
        self:SetWidth(math.max(60, text:GetStringWidth() + 24 + closeRoom))
    end

    -- Turns the "x" on or off. Call before SetLabel so the width fits.
    function tab:SetClosable(closable)
        close:SetShown(closable)
    end

    tab:SetScript("OnEnter", function()
        hover:Show()
    end)
    tab:SetScript("OnLeave", function()
        hover:Hide()
    end)
    tab:SetScript("OnClick", function(self)
        ns.Try(onClick, self)
    end)
    tab:SetLabel(label)
    tab:SetSelected(false)
    return tab
end

-- A small square checkbox, filled with the accent color when checked.
function Skin.CheckButton(parent)
    local check = CreateFrame("CheckButton", nil, parent)
    check:SetSize(16, 16)
    Skin.Fill(check, Skin.colors.input)
    Skin.Border(check, { 1, 1, 1, 0.25 })
    local mark = check:CreateTexture(nil, "ARTWORK")
    mark:SetTexture(FLAT)
    mark:SetPoint("TOPLEFT", 3, -3)
    mark:SetPoint("BOTTOMRIGHT", -3, 3)
    mark:SetVertexColor(Skin.Accent())
    check:SetCheckedTexture(mark)
    return check
end

---------------------------------------------------------------------------
-- Text boxes
---------------------------------------------------------------------------

-- A flat text box. placeholder, if given, shows in grey while the box is empty.
function Skin.EditBox(parent, width, placeholder)
    local box = CreateFrame("EditBox", nil, parent)
    box:SetSize(width, 22)
    box:SetAutoFocus(false)
    box:SetFontObject("GameFontHighlight")
    box:SetTextInsets(6, 6, 0, 0)
    Skin.Fill(box, Skin.colors.input)
    local edges = Skin.Border(box)

    -- The outline turns to the accent color while you type in the box.
    local function Outline(color)
        for _, edge in pairs(edges) do
            edge:SetVertexColor(unpack(color))
        end
    end
    box:HookScript("OnEditFocusGained", function()
        local r, g, b = Skin.Accent()
        Outline({ r, g, b, 0.8 })
    end)
    box:HookScript("OnEditFocusLost", function()
        Outline(Skin.colors.border)
    end)

    if placeholder then
        local hint = box:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
        hint:SetPoint("LEFT", 7, 0)
        hint:SetText(placeholder)
        Skin.Color(hint, "muted")
        local function Update()
            hint:SetShown(box:GetText() == "" and not box:HasFocus())
        end
        box:HookScript("OnTextChanged", Update)
        box:HookScript("OnEditFocusGained", Update)
        box:HookScript("OnEditFocusLost", Update)
    end
    return box
end

-- Adds a small "×" inside the right end of a text box, shown while there's
-- text in it. Clicking it empties the box (for search boxes).
function Skin.AddClearButton(box)
    box:SetTextInsets(6, 22, 0, 0) -- so typing doesn't run under the ×
    local clear = CreateFrame("Button", nil, box)
    clear:SetSize(18, 18)
    clear:SetPoint("RIGHT", -2, 0)
    local text = clear:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    text:SetPoint("CENTER", 0, 1)
    text:SetText("×")
    Skin.Color(text, "muted")
    clear:SetScript("OnEnter", function()
        Skin.Color(text, "text")
    end)
    clear:SetScript("OnLeave", function()
        Skin.Color(text, "muted")
    end)
    clear:SetScript("OnClick", function()
        box:SetText("")
        box:ClearFocus()
    end)
    clear:Hide()
    box:HookScript("OnTextChanged", function(self)
        clear:SetShown(self:GetText() ~= "")
    end)
    return clear
end

---------------------------------------------------------------------------
-- Scrolling
---------------------------------------------------------------------------

-- A scrolling area with a thin scroll bar on its right, and mouse-wheel scrolling.
-- Put the contents in scroll.content. The bar hides when everything fits.
function Skin.ScrollFrame(parent)
    local scroll = CreateFrame("ScrollFrame", nil, parent)
    local content = CreateFrame("Frame", nil, scroll)
    content:SetSize(1, 1)
    scroll:SetScrollChild(content)
    scroll.content = content

    local bar = CreateFrame("Slider", nil, scroll)
    bar:SetOrientation("VERTICAL")
    bar:SetWidth(6)
    bar:SetPoint("TOPLEFT", scroll, "TOPRIGHT", 6, 0)
    bar:SetPoint("BOTTOMLEFT", scroll, "BOTTOMRIGHT", 6, 0)
    Skin.Fill(bar, { 1, 1, 1, 0.08 })
    local thumb = bar:CreateTexture(nil, "OVERLAY")
    thumb:SetTexture(FLAT)
    thumb:SetVertexColor(1, 1, 1, 0.30)
    thumb:SetSize(6, 40)
    bar:SetThumbTexture(thumb)
    bar:SetMinMaxValues(0, 0)
    bar:SetValueStep(1)
    bar:SetScript("OnValueChanged", function(_, value)
        scroll:SetVerticalScroll(value)
    end)
    bar:Hide()
    scroll.bar = bar

    -- Keeps the bar's range in step with how much there is to scroll.
    scroll:SetScript("OnScrollRangeChanged", function(self, _, yRange)
        yRange = yRange or self:GetVerticalScrollRange()
        bar:SetMinMaxValues(0, yRange)
        bar:SetShown(yRange > 0)
        if bar:GetValue() > yRange then
            bar:SetValue(yRange)
        end
    end)
    scroll:EnableMouseWheel(true)
    scroll:SetScript("OnMouseWheel", function(self, delta)
        local _, max = bar:GetMinMaxValues()
        bar:SetValue(math.max(0, math.min(max, bar:GetValue() - delta * 40)))
    end)

    -- Jumps back to the top.
    function scroll:ScrollToTop()
        bar:SetValue(0)
        self:SetVerticalScroll(0)
    end
    return scroll
end
