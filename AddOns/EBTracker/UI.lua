-- Ebonhold Tracker: the window. Top bar (title, character, quick buttons), main tabs,
-- sub tabs and a scrolling main area. Same look as Ebonhold Planner.
local ADDON, ns = ...

local C = {
  bg = { 0.05, 0.05, 0.07, 0.96 }, panel = { 0.09, 0.09, 0.12, 1 }, line = { 0.22, 0.19, 0.30, 1 },
  accent = { 0.62, 0.45, 1.00, 1 }, text = { 0.90, 0.90, 0.92 }, muted = { 0.55, 0.55, 0.60 },
  good = { 0.35, 0.85, 0.45 }, warn = { 1.0, 0.75, 0.30 }, bad = { 0.95, 0.35, 0.35 },
  gold = { 1.0, 0.82, 0.30 }, ice = { 0.55, 0.82, 1.0 }, ember = { 1.0, 0.55, 0.30 },
}
-- each main tab has its own colour (tab, headers and bars on that page)
local TAB_COLOR = { ach = { 1.00, 0.78, 0.30, 1 }, week = { 1.00, 0.55, 0.45, 1 }, affix = { 0.70, 0.50, 1.00, 1 },
                    raid = { 0.40, 0.75, 1.00, 1 }, legend = { 1.00, 0.55, 0.10, 1 }, craft = { 0.45, 0.90, 0.45, 1 },
                    settings = { 0.62, 0.45, 1.00, 1 } }
ns.TAB_COLOR = TAB_COLOR
function ns.PageColor() return TAB_COLOR[ns.db and ns.db.settings.tab or "craft"] or C.accent end
-- progress colour: red -> yellow -> green
function ns.ProgressColor(f, a)
  f = math.max(0, math.min(1, f or 0))
  local r, g = f < 0.5 and 0.85 or 0.85 - (f - 0.5) * 1.1, f < 0.5 and 0.25 + f * 1.1 or 0.80
  return { r, g, 0.25, a or 0.45 }
end
ns.C = C
local WHITE = "Interface\\Buttons\\WHITE8X8"
local W, H = 640, 760

function ns.Size(f, w, h) f:SetWidth(w); f:SetHeight(h) end

local function skin(f, color, border)
  f:SetBackdrop({ bgFile = WHITE, edgeFile = WHITE, edgeSize = 1 })
  f:SetBackdropColor(unpack(color or C.panel))
  f:SetBackdropBorderColor(unpack(border or C.line))
end

local function text(parent, size, color, justify)
  local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  fs:SetFont(STANDARD_TEXT_FONT, size or 12)
  fs:SetTextColor(unpack(color or C.text))
  fs:SetJustifyH(justify or "LEFT")
  return fs
end
ns.Text = text

local function button(parent, label, w, h)
  local b = CreateFrame("Button", nil, parent)
  ns.Size(b, w or 90, h or 22)
  skin(b, C.panel)
  b.label = text(b, 12)
  b.label:SetPoint("CENTER")
  b.label:SetText(label or "")
  b:SetScript("OnEnter", function(self) if not self.active then self:SetBackdropBorderColor(unpack(C.accent)) end end)
  b:SetScript("OnLeave", function(self) if not self.active then self:SetBackdropBorderColor(unpack(C.line)) end end)
  function b:SetActive(on, color)
    self.active = on
    local c = color or self.color or C.accent
    self:SetBackdropColor(unpack(on and { c[1] * 0.28, c[2] * 0.28, c[3] * 0.28, 1 } or C.panel))
    self:SetBackdropBorderColor(unpack(on and c or C.line))
    self.label:SetTextColor(unpack(on and { 1, 1, 1 } or (self.color and { c[1] * 0.85 + 0.1, c[2] * 0.85 + 0.1, c[3] * 0.85 + 0.1 } or C.text)))
  end
  return b
end
ns.Button = button

-- ---------------------------------------------------------------- the window

local TABS = {
  { key = "craft", label = "Recipes", subs = { { "pins", "Pinned" }, { "find", "Find a recipe" } } },
  { key = "affix", label = "Affixes", subs = { { "hunt", "Hunt list" }, { "book", "Affix Book" }, { "bags", "In your bags" } } },
  { key = "legend", label = "Legendaries", subs = {} },
  { key = "raid", label = "Raids", subs = {} },
  { key = "week", label = "Weeklies", subs = { { "char", function() return ns.WeekCharLabel() end,
      menu = function(btn) ns.WeekCharMenu(btn) end, tip = "Right-click to choose a character" }, { "weekly", "All characters" } } },
  { key = "ach", label = "Achievements", subs = { { "overview", "Overview" }, { "best", "Best next" }, { "all", "All" } } },
  { key = "settings", label = "Settings", subs = {}, hidden = true },
}
ns.TABS = TABS
ns.pages = {}

function ns.SetupUI()
  local s = ns.db.settings
  local f = CreateFrame("Frame", "EBTrackerFrame", UIParent)
  ns.frame = f
  ns.Size(f, W, H)
  f:SetPoint("CENTER")
  f:SetScale(s.scale or 1)
  f:SetFrameStrata("HIGH")
  f:SetClampedToScreen(true)
  f:SetMovable(true)
  f:EnableMouse(true)
  f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", function(self) if not ns.db.settings.locked then self:StartMoving() end end)
  f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
  skin(f, C.bg, C.line)
  f:Hide()
  tinsert(UISpecialFrames, "EBTrackerFrame")      -- Escape closes it

  -- top bar: title, character, quick buttons
  local top = CreateFrame("Frame", nil, f)
  top:SetPoint("TOPLEFT", 6, -6); top:SetPoint("TOPRIGHT", -6, -6); top:SetHeight(30)
  skin(top, C.panel)
  local glow = top:CreateTexture(nil, "BACKGROUND", nil, 1)
  glow:SetTexture(WHITE); glow:SetPoint("TOPLEFT", 1, -1); glow:SetPoint("BOTTOMRIGHT", -1, 1)
  glow:SetGradientAlpha("HORIZONTAL", 0.45, 0.25, 0.85, 0.35, 0.09, 0.09, 0.12, 0)
  local title = text(top, 14, C.accent)
  title:SetPoint("LEFT", 10, 0)
  title:SetText("Ebonhold Tracker")
  ns.charLabel = text(top, 12, C.muted)
  ns.charLabel:SetPoint("LEFT", title, "RIGHT", 12, 0)
  local close = button(top, "x", 24, 22)
  close:SetPoint("RIGHT", -4, 0)
  close:SetScript("OnClick", function() f:Hide() end)
  local gear = button(top, "Settings", 70, 22)
  gear:SetPoint("RIGHT", close, "LEFT", -4, 0)
  gear:SetScript("OnClick", function() ns.Show("settings") end)
  local refresh = button(top, "Refresh", 64, 22)
  refresh:SetPoint("RIGHT", gear, "LEFT", -4, 0)
  refresh:SetScript("OnClick", function() ns.Refresh(true) end)

  -- main tabs
  local tabs = CreateFrame("Frame", nil, f)
  tabs:SetPoint("TOPLEFT", top, "BOTTOMLEFT", 0, -6); tabs:SetPoint("TOPRIGHT", top, "BOTTOMRIGHT", 0, -6)
  tabs:SetHeight(28)
  ns.tabButtons = {}
  local x = 0
  for _, t in ipairs(TABS) do
    if not t.hidden then
      local b = button(tabs, t.label, 101, 28)
      b.color = TAB_COLOR[t.key]
      b:SetActive(false)
      local stripe = b:CreateTexture(nil, "OVERLAY")
      stripe:SetTexture(WHITE); stripe:SetHeight(2)
      stripe:SetPoint("BOTTOMLEFT", 1, 1); stripe:SetPoint("BOTTOMRIGHT", -1, 1)
      stripe:SetVertexColor(b.color[1], b.color[2], b.color[3], 0.8)
      b:SetPoint("LEFT", x, 0)
      x = x + 104
      b:SetScript("OnClick", function() ns.Show(t.key) end)
      ns.tabButtons[t.key] = b
    end
  end

  -- sub tabs
  local subs = CreateFrame("Frame", nil, f)
  subs:SetPoint("TOPLEFT", tabs, "BOTTOMLEFT", 0, -4); subs:SetPoint("TOPRIGHT", tabs, "BOTTOMRIGHT", 0, -4)
  subs:SetHeight(22)
  ns.subBar = subs
  ns.subButtons = {}

  -- main area: a scroll frame with a content child
  local area = CreateFrame("Frame", nil, f)
  area:SetPoint("TOPLEFT", subs, "BOTTOMLEFT", 0, -6); area:SetPoint("BOTTOMRIGHT", -6, 6)
  skin(area, C.panel)
  local sf = CreateFrame("ScrollFrame", "EBTrackerScroll", area, "UIPanelScrollFrameTemplate")
  sf:SetPoint("TOPLEFT", 6, -6); sf:SetPoint("BOTTOMRIGHT", -26, 6)
  local content = CreateFrame("Frame", nil, sf)
  ns.Size(content, W - 50, 10)
  sf:SetScrollChild(content)
  ns.scroll, ns.content = sf, content

  f:SetScript("OnShow", function() ns.Refresh() end)
  ns.SetupMinimap()
end

function ns.Toggle()
  if not ns.frame then return end
  if ns.frame:IsShown() then ns.frame:Hide() else ns.frame:Show() end
end

-- ---------------------------------------------------------------- tabs

local function tabDef(key)
  for _, t in ipairs(TABS) do if t.key == key then return t end end
end

function ns.Show(tab, sub)
  local s = ns.db.settings
  s.tab = tab or s.tab or "craft"
  local def = tabDef(s.tab) or TABS[1]
  if sub then s.sub[s.tab] = sub end
  if not s.sub[s.tab] and def.subs[1] then s.sub[s.tab] = def.subs[1][1] end
  for key, b in pairs(ns.tabButtons) do b:SetActive(key == s.tab) end
  -- rebuild the sub tab buttons
  for _, b in ipairs(ns.subButtons) do b:Hide() end
  local x = 0
  for i, sd in ipairs(def.subs) do
    local b = ns.subButtons[i]
    if not b then
      b = button(ns.subBar, "", 100, 22)
      b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
      b:HookScript("OnEnter", function(self)
        if not self.tip then return end
        GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
        GameTooltip:AddLine(self.tip, 0.8, 0.8, 0.8)
        GameTooltip:Show()
      end)
      b:HookScript("OnLeave", function() GameTooltip:Hide() end)
      ns.subButtons[i] = b
    end
    b.label:SetText(type(sd[2]) == "function" and sd[2]() or sd[2])
    b.tip = sd.tip
    b:SetWidth(math.max(70, b.label:GetStringWidth() + 20))
    b:ClearAllPoints(); b:SetPoint("LEFT", x, 0)
    x = x + b:GetWidth() + 4
    b:SetScript("OnClick", function(self, mouse)
      if mouse == "RightButton" and sd.menu then sd.menu(self) else ns.Show(s.tab, sd[1]) end
    end)
    b.color = TAB_COLOR[s.tab]
    b:SetActive(s.sub[s.tab] == sd[1])
    b:Show()
  end
  if not ns.frame:IsShown() then ns.frame:Show() return end
  ns.Render()
end

function ns.Refresh(force)
  if force then ns.achIndex = nil end
  if ns.frame and ns.frame:IsShown() then ns.Show(ns.db.settings.tab) end
end

-- ---------------------------------------------------------------- rows (a simple pooled list)

local rows = {}
ns.y = 0

-- rows are hidden after the page is drawn, not before: a box you are typing in keeps its focus
function ns.Clear()
  for _, r in ipairs(rows) do r.inUse = false end
  ns.y = 0
end
local function hideUnused()
  for _, r in ipairs(rows) do
    if not r.inUse then
      if r.input:HasFocus() then r.input:ClearFocus() end
      r:Hide()
    end
  end
end

local function getRow()
  for _, r in ipairs(rows) do
    if not r.inUse then r.inUse = true; return r end
  end
  local r = CreateFrame("Button", nil, ns.content)
  r:SetHeight(20)
  r.left = text(r, 12)
  r.left:SetPoint("LEFT", 6, 0)
  r.right = text(r, 12, C.muted, "RIGHT")
  r.right:SetPoint("RIGHT", -6, 0)
  r.bar = r:CreateTexture(nil, "BACKGROUND")
  r.bar:SetTexture(WHITE)
  r.bar:SetPoint("TOPLEFT", 0, 0); r.bar:SetPoint("BOTTOMLEFT", 0, 0)
  r.bg = r:CreateTexture(nil, "BACKGROUND", nil, -1)
  r.bg:SetTexture(WHITE)
  r.bg:SetAllPoints()
  r.stripe = r:CreateTexture(nil, "ARTWORK")
  r.stripe:SetTexture(WHITE); r.stripe:SetWidth(3)
  r.stripe:SetPoint("TOPLEFT"); r.stripe:SetPoint("BOTTOMLEFT")
  r.hl = r:CreateTexture(nil, "HIGHLIGHT")
  r.hl:SetTexture(WHITE); r.hl:SetAllPoints(); r.hl:SetVertexColor(1, 1, 1, 0.06)
  r.icon = r:CreateTexture(nil, "ARTWORK")
  r.icon:SetPoint("LEFT", 4, 0)
  -- the < and > step buttons (settings), hidden unless a row asks for them
  local function step(label)
    local b = CreateFrame("Button", nil, r)
    ns.Size(b, 20, 16)
    skin(b, { 0.14, 0.11, 0.22, 1 }, C.line)
    b.label = text(b, 12, C.accent, "CENTER"); b.label:SetPoint("CENTER", 0, 1); b.label:SetText(label)
    b:SetScript("OnEnter", function(self) if self:IsEnabled() == 1 or self:IsEnabled() == true then self:SetBackdropBorderColor(unpack(C.accent)) end end)
    b:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(C.line)) end)
    b:Hide()
    return b
  end
  r.plus = step(">"); r.plus:SetPoint("RIGHT", -4, 0)
  r.minus = step("<")
  -- a number or text box (pins: how many to craft; the recipe search)
  local eb = CreateFrame("EditBox", nil, r)
  eb:SetAutoFocus(false)
  eb:SetFontObject(ChatFontNormal)
  eb:SetFont(STANDARD_TEXT_FONT, 12)
  eb:SetTextInsets(4, 4, 0, 0)
  eb:SetHeight(18)
  skin(eb, { 0.03, 0.03, 0.05, 1 }, C.line)
  eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  eb:SetScript("OnEnterPressed", function(self)
    local onEnter, t = self.onEnter, self:GetText()
    self:ClearFocus()
    if onEnter then onEnter(t) end
  end)
  eb:SetScript("OnEditFocusGained", function(self) self:SetBackdropBorderColor(unpack(C.accent)) end)
  eb:Hide()
  r.input = eb
  -- a small labelled button (Pin, Unpin)
  r.btn = button(r, "", 50, 18)
  r.btn:Hide()
  -- the little X in the corner (remove a pin)
  r.close = CreateFrame("Button", nil, r)
  ns.Size(r.close, 14, 14)
  r.close:SetPoint("TOPRIGHT", -1, -1)
  r.close.t = text(r.close, 11, C.muted, "CENTER"); r.close.t:SetPoint("CENTER", 0, 1); r.close.t:SetText("x")
  r.close:SetScript("OnEnter", function(self) self.t:SetTextColor(1, 0.35, 0.35) end)
  r.close:SetScript("OnLeave", function(self) self.t:SetTextColor(unpack(C.muted)) end)
  r.close:Hide()
  -- a green glow around the row (a pin that is done)
  r.glow = CreateFrame("Frame", nil, r)
  r.glow:SetPoint("TOPLEFT", -2, 2); r.glow:SetPoint("BOTTOMRIGHT", 2, -2)
  r.glow:SetBackdrop({ edgeFile = WHITE, edgeSize = 2 })
  r.glow:SetBackdropBorderColor(0.35, 0.95, 0.45, 0.9)
  r.glow.fill = r:CreateTexture(nil, "BACKGROUND", nil, 0)
  r.glow.fill:SetTexture(WHITE); r.glow.fill:SetAllPoints(); r.glow.fill:SetVertexColor(0.30, 0.85, 0.40, 0.12)
  r.glow:Hide(); r.glow.fill:Hide()
  r.glow:SetScript("OnUpdate", function(self, el)   -- a slow pulse
    self.t = (self.t or 0) + el
    self:SetAlpha(0.65 + 0.35 * math.sin(self.t * 3))
  end)
  r.inUse = true
  rows[#rows + 1] = r
  return r
end

-- opts: right, color, rightColor, bar (0..1), barColor, height, tooltip(fn), onClick, header, indent
function ns.Row(leftText, opts)
  opts = opts or {}
  local r = getRow()
  local h = opts.height or 20
  r:SetHeight(h)
  r:ClearAllPoints()
  r:SetPoint("TOPLEFT", 0, -ns.y); r:SetPoint("RIGHT", ns.content, "RIGHT", 0, 0)
  r.left:SetFont(STANDARD_TEXT_FONT, opts.size or (opts.header and 13 or 12))
  r.left:SetText(leftText or "")
  r.left:SetTextColor(unpack(opts.color or (opts.header and ns.PageColor() or C.text)))
  local iconW = 0
  if opts.icon then
    r.icon:SetTexture(opts.icon); ns.Size(r.icon, h - 4, h - 4); r.icon:Show(); iconW = h
  else
    r.icon:Hide()
  end
  r.left:ClearAllPoints(); r.left:SetPoint("LEFT", 6 + iconW + (opts.indent or 0), 0)
  r.left:SetPoint("RIGHT", r.right, "LEFT", -8, 0)
  if opts.wrap then
    -- a long line (a warning, a note) wraps onto as many lines as it needs instead of ending in "..."
    local w = math.max(100, ((ns.content and ns.content:GetWidth()) or 500) - 20 - iconW - (opts.indent or 0))
    r.left:SetWidth(w)
    r.left:SetHeight(400)
    local sh = r.left:GetStringHeight() or 0
    local est = math.ceil(#(leftText or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") * (opts.size or 12) * 0.5 / w) * ((opts.size or 12) + 3)
    if sh < 1 then sh = est end
    h = math.max(h, math.ceil(sh) + 8)
    r:SetHeight(h)
    r.left:SetHeight(h - 4)
  else
    r.left:SetHeight(h)
  end
  -- extras on the right: [box] [button] (x); the right text sits left of them
  local rightEdge = -6
  if opts.close then
    r.close:SetScript("OnClick", opts.close); r.close:Show(); rightEdge = -18
  else r.close:Hide() end
  if opts.button then
    r.btn.label:SetText(opts.button.label)
    r.btn:SetWidth(math.max(44, r.btn.label:GetStringWidth() + 16))
    r.btn:ClearAllPoints(); r.btn:SetPoint("RIGHT", rightEdge, 0)
    r.btn:SetScript("OnClick", opts.button.onClick)
    r.btn:Show()
    rightEdge = rightEdge - r.btn:GetWidth() - 6
  else r.btn:Hide() end
  local eb = r.input
  if opts.input then
    local inp = opts.input
    eb:ClearAllPoints()
    if inp.full then
      eb:SetPoint("LEFT", 6 + (opts.indent or 0), 0); eb:SetPoint("RIGHT", rightEdge, 0)
      r.left:SetText("")
    else
      eb:SetWidth(inp.width or 46); eb:SetPoint("RIGHT", rightEdge, 0)
      rightEdge = rightEdge - (inp.width or 46) - 6
    end
    eb:SetNumeric(inp.numeric and true or false)
    eb:SetMaxLetters(inp.numeric and 5 or 60)
    eb.onChange, eb.onEnter = inp.onChange, inp.onEnter
    eb.live = inp.live
    if not eb:HasFocus() then eb:SetText(inp.value ~= nil and tostring(inp.value) or "") end
    eb:SetScript("OnEditFocusLost", function(self)
      self:SetBackdropBorderColor(unpack(C.line))
      if self.onChange and not self.live then self.onChange(self:GetText()) end
    end)
    eb:SetScript("OnTextChanged", function(self, user)
      if user and self.live and self.onChange then self.onChange(self:GetText()) end
    end)
    eb:Show()
    if inp.focus and not eb:HasFocus() then eb:SetFocus(); eb:SetCursorPosition(#(eb:GetText() or "")) end
  else
    eb.onChange, eb.onEnter = nil, nil
    if eb:HasFocus() then eb:ClearFocus() end
    eb:Hide()
  end
  if opts.glow then r.glow:Show(); r.glow.fill:Show() else r.glow:Hide(); r.glow.fill:Hide() end
  r.right:SetText(opts.right or "")
  r.right:SetTextColor(unpack(opts.rightColor or C.muted))
  r.right:ClearAllPoints()
  if opts.step then
    -- [<] value [>]: separate buttons, the rest of the line does nothing; shift-click steps by 5
    r.minus:ClearAllPoints(); r.minus:SetPoint("RIGHT", r.plus, "LEFT", -64, 0)
    r.right:SetPoint("RIGHT", r.plus, "LEFT", -6, 0); r.right:SetPoint("LEFT", r.minus, "RIGHT", 4, 0)
    r.right:SetJustifyH("CENTER")
    local st = opts.step
    local function setup(b, dir, allowed)
      b:SetScript("OnClick", function() st.onStep(dir * (IsShiftKeyDown() and (st.big or 1) or 1)); ns.Render() end)
      if allowed then b:Enable(); b.label:SetTextColor(unpack(C.accent)) else b:Disable(); b.label:SetTextColor(0.35, 0.35, 0.4) end
      b:Show()
    end
    setup(r.minus, -1, not st.atMin)
    setup(r.plus, 1, not st.atMax)
  else
    r.right:SetPoint("RIGHT", rightEdge, 0)
    r.right:SetJustifyH("RIGHT")
    r.minus:Hide(); r.plus:Hide()
  end
  local bw = (ns.content:GetWidth() or 500)
  if opts.bar then
    r.bar:SetWidth(math.max(1, bw * math.min(1, opts.bar)))
    r.bar:SetVertexColor(unpack(opts.barColor or ns.ProgressColor(opts.bar)))
    r.bar:Show()
  else
    r.bar:Hide()
  end
  ns.zebra = not ns.zebra
  local pc = ns.PageColor()
  if opts.header then
    r.bg:SetVertexColor(pc[1], pc[2], pc[3], 0.10)
    r.stripe:SetVertexColor(pc[1], pc[2], pc[3], 0.9); r.stripe:Show()
  else
    r.bg:SetVertexColor(1, 1, 1, ns.zebra and 0.025 or 0)
    if opts.stripe then r.stripe:SetVertexColor(unpack(opts.stripe)); r.stripe:Show() else r.stripe:Hide() end
  end
  local tip = opts.tooltip
  if opts.item then        -- the game's own item tooltip (stats, sockets, sets) for planned and imported items
    tip = function(tt) tt:SetHyperlink(type(opts.item) == "number" and ("item:" .. opts.item) or opts.item)
      if opts.tooltip then opts.tooltip(tt) end end
  end
  r:SetScript("OnEnter", tip and function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    tip(GameTooltip)
    GameTooltip:Show()
  end or nil)
  r:SetScript("OnLeave", tip and function() GameTooltip:Hide() end or nil)
  r:SetScript("OnClick", opts.onClick)
  r:Show()
  ns.y = ns.y + h + 1
  return r
end

function ns.Gap(px) ns.y = ns.y + (px or 8) end

function ns.Render()
  ns.Clear()
  ns.zebra = false
  local s = ns.db.settings
  local page = ns.pages[s.tab]
  ns.charLabel:SetText(ns.charKey or "")
  if page then
    page(s.sub[s.tab])
  else
    ns.Row("Coming in the next step.", { color = C.muted })
  end
  hideUnused()
  ns.content:SetHeight(math.max(10, ns.y))
end

-- ---------------------------------------------------------------- minimap button

function ns.SetupMinimap()
  local s = ns.db.settings
  local b = CreateFrame("Button", "EBTrackerMinimapButton", Minimap)
  ns.minimapButton = b
  ns.Size(b, 31, 31)
  b:SetFrameStrata("MEDIUM")
  b:SetFrameLevel(8)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  local icon = b:CreateTexture(nil, "BACKGROUND")
  icon:SetTexture("Interface\\Icons\\INV_Misc_Spyglass_02")
  ns.Size(icon, 20, 20)
  icon:SetPoint("TOPLEFT", 7, -5)
  local ring = b:CreateTexture(nil, "OVERLAY")
  ring:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
  ns.Size(ring, 53, 53)
  ring:SetPoint("TOPLEFT")
  local function place()
    local a = math.rad(ns.db.settings.minimapAngle or 215)
    b:ClearAllPoints()
    b:SetPoint("CENTER", Minimap, "CENTER", 80 * math.cos(a), 80 * math.sin(a))
  end
  ns.PlaceMinimap = place
  b:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local cx, cy = GetCursorPosition()
      local sc = Minimap:GetEffectiveScale()
      ns.db.settings.minimapAngle = math.deg(math.atan2(cy / sc - my, cx / sc - mx))
      place()
    end)
  end)
  b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  b:SetScript("OnClick", function(_, btn)
    if btn == "RightButton" then ns.Show("settings") else ns.Toggle() end
  end)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("Ebonhold Tracker")
    local a = ns.db.account.ash
    if a then GameTooltip:AddLine(("Soul Ash from achievements: +%d%% of +%d%%"):format(a.total, a.max), 1, 1, 1) end
    if ns.PinSummary then local done, n = ns.PinSummary(); if n > 0 then GameTooltip:AddLine(("Pinned recipes: %d of %d done"):format(done, n), 1, 1, 1) end end
    GameTooltip:AddLine("Left-click: open / close", 0.6, 0.6, 0.6)
    GameTooltip:AddLine("Right-click: settings · drag: move", 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  place()
  if s.minimap then b:Show() else b:Hide() end
end
