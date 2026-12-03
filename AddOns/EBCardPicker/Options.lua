-- Ebonhold Card Picker: settings (Interface > AddOns > Ebonhold Card Picker, or /cards) and the decision log.
local ADDON, ns = ...
local CHAT = "|cffa070ffCard Picker:|r "

local panel = CreateFrame("Frame", "EBCardPickerOptions", UIParent)
panel.name = "Ebonhold Card Picker"
panel:Hide()

local function label(parent, text, x, y, font)
  local fs = parent:CreateFontString(nil, "OVERLAY", font or "GameFontHighlightSmall")
  fs:SetPoint("TOPLEFT", x, y)
  fs:SetJustifyH("LEFT")
  fs:SetText(text)
  return fs
end

local function check(parent, name, text, x, y, get, set, tip)
  local cb = CreateFrame("CheckButton", name, parent, "InterfaceOptionsCheckButtonTemplate")
  cb:SetPoint("TOPLEFT", x, y)
  _G[name .. "Text"]:SetText(text)
  cb:SetChecked(get() and 1 or nil)
  cb:SetScript("OnShow", function(self) self:SetChecked(get() and 1 or nil) end)
  cb:SetScript("OnClick", function(self) set(self:GetChecked() and true or false) end)
  if tip then
    cb:SetScript("OnEnter", function(self) GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:SetText(text, 1, 1, 1); GameTooltip:AddLine(tip, nil, nil, nil, true); GameTooltip:Show() end)
    cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
  end
  return cb
end

local function createDropdown(parent, name, width, choices, get, set)
  local dropdown = CreateFrame("Frame", name, parent, "UIDropDownMenuTemplate")
  UIDropDownMenu_SetWidth(dropdown, width)
  UIDropDownMenu_Initialize(dropdown, function()
    for _, choice in ipairs(choices) do
      local action, text = choice[1], choice[2]
      local info = UIDropDownMenu_CreateInfo()
      info.text = text
      info.value = action
      info.checked = get() == action
      info.func = function()
        set(action)
        UIDropDownMenu_SetText(dropdown, text)
      end
      UIDropDownMenu_AddButton(info)
    end
  end)
  local function refreshText()
    local action = get()
    for _, choice in ipairs(choices) do
      if choice[1] == action then UIDropDownMenu_SetText(dropdown, choice[2]); break end
    end
  end
  dropdown:HookScript("OnShow", refreshText)
  refreshText()
  return dropdown
end

local function buildQualityActions()
  local frame = CreateFrame("Frame", "EBCardPickerQualityActions", UIParent)
  frame:SetSize(354, 420)
  frame:SetPoint("CENTER")
  frame:SetFrameStrata("DIALOG")
  frame:SetToplevel(true)
  frame:EnableMouse(true)
  frame:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark",
    edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = true, tileSize = 32, edgeSize = 32,
    insets = { left = 11, right = 12, top = 12, bottom = 11 } })
  frame:Hide()
  tinsert(UISpecialFrames, frame:GetName())

  local close = CreateFrame("Button", nil, frame, "UIPanelCloseButton")
  close:SetPoint("TOPRIGHT", -4, -4)
  close:SetScript("OnClick", function() frame:Hide() end)
  label(frame, "Fallback actions by item quality", 20, -18, "GameFontNormal")
  label(frame, "Disenchant comes before Pick. Ties use vendor value.\nUnlisted quality covers any quality without its own row.", 20, -42)

  local function actionDropdown(id, name, y, choices, get, set)
    label(frame, name, 26, y - 9)
    local dropdown = createDropdown(frame, "EBCardPickerQualityAction" .. id, 150, choices, get, set)
    dropdown:SetPoint("TOPLEFT", 138, y)
  end

  local pickOrPass = { { "take", "Pick" }, { "pass", "Pass" } }
  local withDisenchant = { pickOrPass[1], pickOrPass[2], { "de", "Disenchant" } }
  for index, quality in ipairs(ns.FALLBACK_QUALITIES) do
    local key, name = quality[1], quality[2]
    local choices = ns.QualityCanDisenchant(key) and withDisenchant or pickOrPass
    actionDropdown(index, name, -74 - (index - 1) * 30, choices,
      function() return ns.FallbackAction(ns.db().fallbackActions, key) end,
      function(action) ns.db().fallbackActions[key] = action end)
  end
  actionDropdown("Otherwise", "Otherwise", -356,
    { { "random", "Pick randomly" }, { "manual", "Pick manually" }, { "pass", "Pass" } },
    function() return ns.db().qualityOtherwise end,
    function(action) ns.db().qualityOtherwise = action end)
  label(frame, "When Disenchant is unavailable and no card is set to Pick.", 26, -390)

  return frame
end

local rows = {}
local function refreshRules()
  local d = ns.db()
  for i, key in ipairs(d.order) do
    local r = rows[i]
    local rule = ns.RULE[key]
    if r and rule then
      r.key = key
      r.num:SetText(i .. ".")
      _G[r.cb:GetName() .. "Text"]:SetText(rule.label)
      r.cb:SetChecked(d.on[key] and 1 or nil)
      if i > 1 then r.up:Enable() else r.up:Disable() end
      if i < #d.order then r.down:Enable() else r.down:Disable() end
    end
  end
end

local function move(i, dir)
  local d = ns.db()
  local j = i + dir
  if j < 1 or j > #d.order then return end
  d.order[i], d.order[j] = d.order[j], d.order[i]
  refreshRules()
end

local built = false
local function build()
  if built then return end
  built = true
  local d = ns.db()
  label(panel, "Ebonhold Card Picker " .. (GetAddOnMetadata(ADDON, "Version") or ""), 16, -16, "GameFontNormalLarge")
  label(panel, "Picks your loot cards by the list below, top first, and says why. Ebonhold's own \"Card Loot Setting\"\n(right-click your portrait) must be \"Always choose\" so the cards come to the window.", 16, -40)

  label(panel, "Mode:", 16, -80, "GameFontNormal")
  local modes = { { "off", "Off", 70 }, { "suggest", "Assisted", 145 }, { "auto", "Auto", 250 } }
  local radios = {}
  for i, m in ipairs(modes) do
    local rb = CreateFrame("CheckButton", "EBCardPickerMode" .. i, panel, "UIRadioButtonTemplate")
    rb:SetPoint("TOPLEFT", m[3], -80)
    _G[rb:GetName() .. "Text"]:SetText(m[2])
    rb:SetChecked(d.mode == m[1] and 1 or nil)
    rb:SetScript("OnShow", function(self) self:SetChecked(ns.db().mode == m[1] and 1 or nil) end)
    rb:SetScript("OnClick", function()
      ns.db().mode = m[1]
      for _, o in ipairs(radios) do o:SetChecked(o == radios[i] and 1 or nil) end
    end)
    radios[i] = rb
  end

  check(panel, "EBCardPickerForceDE", "Force disenchant", 16, -103,
    function() return ns.db().forceDisenchant end, function(v) ns.db().forceDisenchant = v end,
    "Prefer Disenchant over every loot rule and fallback. Assisted marks the button, Auto clicks it.")
  check(panel, "EBCardPickerRandomNoDE", "Random pick if nothing can be disenchanted", 171, -103,
    function() return ns.db().noDisenchant == "random" end,
    function(v) ns.db().noDisenchant = v and "random" or "menu" end,
    "Only applies with Force disenchant enabled. If unchecked, use your normal loot priorities and fallback when Disenchant is unavailable.")

  label(panel, "What to take first (the first line that one of the cards meets decides):", 16, -132, "GameFontNormal")
  for i = 1, #d.order do
    local y = -150 - (i - 1) * 22
    local r = {}
    r.num = label(panel, "", 20, y - 6)
    r.cb = CreateFrame("CheckButton", "EBCardPickerRule" .. i, panel, "InterfaceOptionsCheckButtonTemplate")
    r.cb:SetPoint("TOPLEFT", 36, y)
    r.cb:SetScript("OnClick", function(self) ns.db().on[r.key] = self:GetChecked() and true or false end)
    r.cb:SetScript("OnEnter", function(self)
      local rule = ns.RULE[r.key]
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:SetText(rule.label, 1, 1, 1)
      GameTooltip:AddLine(rule.tip, nil, nil, nil, true); GameTooltip:Show()
    end)
    r.cb:SetScript("OnLeave", function() GameTooltip:Hide() end)
    r.up = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    r.up:SetSize(24, 20); r.up:SetPoint("TOPLEFT", 300, y - 2); r.up:SetText("^")
    r.up:SetScript("OnClick", function() move(i, -1) end)
    r.down = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
    r.down:SetSize(24, 20); r.down:SetPoint("LEFT", r.up, "RIGHT", 2, 0); r.down:SetText("v")
    r.down:SetScript("OnClick", function() move(i, 1) end)
    rows[i] = r
  end
  local y = -150 - #d.order * 22 - 10

  local slider = CreateFrame("Slider", "EBCardPickerDelay", panel, "OptionsSliderTemplate")
  slider:SetPoint("TOPLEFT", 24, y - 10)
  slider:SetWidth(200)
  slider:SetMinMaxValues(0, 5); slider:SetValueStep(0.1)
  _G[slider:GetName() .. "Low"]:SetText("0 s"); _G[slider:GetName() .. "High"]:SetText("5 s")
  slider:SetScript("OnShow", function(self) self:SetValue(ns.db().delay or 0.6) end)
  slider:SetScript("OnValueChanged", function(self, v)
    v = math.floor(v * 10 + 0.5) / 10
    ns.db().delay = v
    _G[self:GetName() .. "Text"]:SetText(("Auto: pause before picking %.1f s (hold Shift to choose yourself)"):format(v))
  end)

  local gain = CreateFrame("Slider", "EBCardPickerGain", panel, "OptionsSliderTemplate")
  gain:SetPoint("TOPLEFT", 24, y - 48)
  gain:SetWidth(180)
  gain:SetMinMaxValues(1, 50); gain:SetValueStep(1)
  _G[gain:GetName() .. "Low"]:SetText("1"); _G[gain:GetName() .. "High"]:SetText("50")
  gain:SetScript("OnShow", function(self) self:SetValue(ns.db().minGain or 1) end)
  gain:SetScript("OnValueChanged", function(self, v)
    v = math.floor(v + 0.5); ns.db().minGain = v
    _G[self:GetName() .. "Text"]:SetText(("Upgrade: at least +%d item levels"):format(v))
  end)

  for _, control in ipairs({ slider, gain }) do
    local caption = _G[control:GetName() .. "Text"]
    caption:ClearAllPoints()
    caption:SetPoint("BOTTOMLEFT", control, "TOPLEFT", 0, 2)
    caption:SetJustifyH("LEFT")
  end

  y = y - 88
  local fallbacks = {
    { "by_quality", "use an action for each item quality" },
    { "pass", "pass (take none)" },
    { "me", "leave the choice to me" },
  }
  local fbLabel = label(panel, "When nothing on the list matches:", 20, y - 4, "GameFontHighlight")
  local refreshFallback
  local fb = createDropdown(panel, "EBCardPickerFallback", 248, fallbacks,
    function() return ns.db().fallback end,
    function(action)
      ns.db().fallback = action
      refreshFallback()
    end)
  fb:SetPoint("TOPLEFT", fbLabel, "TOPRIGHT", -4, 9)

  local qualityActions
  local configure = CreateFrame("Button", "EBCardPickerConfigureQuality", panel, "UIPanelButtonTemplate")
  configure:SetSize(182, 22)
  configure:SetPoint("TOPLEFT", fb, "TOPLEFT", 16, -32)
  configure:SetText("Set actions by quality...")
  configure:SetScript("OnClick", function()
    if ns.db().fallback ~= "by_quality" then return end
    qualityActions = qualityActions or buildQualityActions()
    qualityActions:Show()
    qualityActions:Raise()
  end)
  panel:SetScript("OnHide", function()
    if qualityActions then qualityActions:Hide() end
  end)

  local openWaiting = check(panel, "EBCardPickerOpen", "Auto: open waiting choices by itself (the glowing bag on the player frame)", 16, y - 32,
    function() return ns.db().openWaiting end, function(v) ns.db().openWaiting = v end,
    "Out of combat only, and not for two minutes after you close the cards yourself.")
  local chat = check(panel, "EBCardPickerChat", "A chat line for every pick", 16, y - 58,
    function() return ns.db().chat end, function(v) ns.db().chat = v end)
  local logBtn = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  logBtn:SetSize(140, 22); logBtn:SetPoint("TOPLEFT", 320, y - 84); logBtn:SetText("Decision log")
  logBtn:SetScript("OnClick", function() ns.ShowLog() end)

  refreshFallback = function()
    local byQuality = ns.db().fallback == "by_quality"
    if byQuality then
      configure:Show()
    else
      configure:Hide()
      if qualityActions then qualityActions:Hide() end
    end
    local gap = byQuality and 26 or 0
    openWaiting:ClearAllPoints()
    openWaiting:SetPoint("TOPLEFT", 16, y - 32 - gap)
    chat:ClearAllPoints()
    chat:SetPoint("TOPLEFT", 16, y - 58 - gap)
  end
  refreshFallback()
end

panel:SetScript("OnShow", function() build(); refreshRules() end)
InterfaceOptions_AddCategory(panel)

-- ---------------------------------------------------------------- the decision log
local logFrame, logText
function ns.RefreshLog()
  if not (logFrame and logFrame:IsShown()) then return end
  local lines = {}
  for i, e in ipairs(ns.db().log) do
    if i > 150 then break end
    local cards = {}
    for k, c in ipairs(e.cards or {}) do cards[k] = (k == e.pick and "|cff59d973> " or "|cff888888") .. tostring(c) .. "|r" end
    lines[#lines + 1] = ("|cffbbbbbb%s  %s  %s|r  |cffa070ff%s|r\n   %s\n   |cffffd24d%s|r"):format(e.t, e.who or "", e.from or "", e.how or "",
      table.concat(cards, "  "), e.why or "")
  end
  logText:SetText(#lines > 0 and table.concat(lines, "\n") or "No decisions yet.")
end

function ns.ShowLog()
  if not logFrame then
    logFrame = CreateFrame("Frame", "EBCardPickerLog", UIParent)
    logFrame:SetSize(620, 420)
    logFrame:SetPoint("CENTER")
    logFrame:SetFrameStrata("DIALOG")
    logFrame:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
      tile = true, tileSize = 32, edgeSize = 32, insets = { left = 11, right = 12, top = 12, bottom = 11 } })
    logFrame:EnableMouse(true); logFrame:SetMovable(true); logFrame:RegisterForDrag("LeftButton")
    logFrame:SetScript("OnDragStart", logFrame.StartMoving); logFrame:SetScript("OnDragStop", logFrame.StopMovingOrSizing)
    tinsert(UISpecialFrames, "EBCardPickerLog")
    local title = logFrame:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    title:SetPoint("TOP", 0, -16); title:SetText("Card Picker - what was picked and why (newest first)")
    local close = CreateFrame("Button", nil, logFrame, "UIPanelCloseButton")
    close:SetPoint("TOPRIGHT", -4, -4)
    local clear = CreateFrame("Button", nil, logFrame, "UIPanelButtonTemplate")
    clear:SetSize(70, 20); clear:SetPoint("BOTTOMRIGHT", -16, 14); clear:SetText("Clear")
    clear:SetScript("OnClick", function() ns.db().log = {}; ns.RefreshLog() end)
    local scroll = CreateFrame("ScrollFrame", "EBCardPickerLogScroll", logFrame, "UIPanelScrollFrameTemplate")
    scroll:SetPoint("TOPLEFT", 20, -40); scroll:SetPoint("BOTTOMRIGHT", -40, 40)
    local child = CreateFrame("Frame", nil, scroll)
    child:SetSize(560, 10)
    scroll:SetScrollChild(child)
    logText = child:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    logText:SetPoint("TOPLEFT"); logText:SetWidth(555); logText:SetJustifyH("LEFT")
    logText:SetSpacing(2)
    logFrame:SetScript("OnShow", function() ns.RefreshLog(); child:SetHeight(math.max(10, logText:GetStringHeight() + 10)) end)
  end
  logFrame:Show()
  ns.RefreshLog()
end

SLASH_EBCARDPICKER1 = "/cards"
SlashCmdList["EBCARDPICKER"] = function(msg)
  msg = (msg or ""):lower()
  local d = ns.db()
  if msg == "assisted" then msg = "suggest" end
  if msg == "log" then ns.ShowLog()
  elseif msg == "auto" or msg == "suggest" or msg == "off" then
    d.mode = msg
    print(CHAT .. "mode " .. msg)
  else
    InterfaceOptionsFrame_OpenToCategory(panel)
    InterfaceOptionsFrame_OpenToCategory(panel)
  end
end
