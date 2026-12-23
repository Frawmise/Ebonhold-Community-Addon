-- (formerly the separate EB_BankCompact addon, now part of Ebonhold Bagster Plus)
-- EB_BankCompact: a packed view for Project Ebonhold's Extended Bank and Warband Bank window (1.11: identical
-- stacks as one icon with the total).
--
-- Their window shows one block per bag (name line, rows, gap). This addon lays the same contents out as
-- one continuous grid - optionally grouped into sections like AdiBags (Trade Goods, Gems, Consumables...)
-- with a click-to-highlight per section. It changes nothing of theirs:
--   * contents: read from the same server packet their window gets (hooksecurefunc on ExtBank_OnPacket)
--   * clicks, drags, right-click withdraw, picking: our buttons use THEIR cell scripts (they only read
--     self.bag / self.slot), so every move still goes through their own code
--   * their scroll list is hidden while the packed view is on, and comes back with the "Bags" button;
--   * in the packed view their bag bar and Cost / Purchase line are hidden too, and the sections sit side by
--     side like the bag window's, so the window's space holds the items (/ebbank bar keeps the bag bar).
-- If their window changes so that something needed is missing, the addon stays off.

local ADDON = ...
EBBankCompactDB = EBBankCompactDB or {}
local DB

local CELL, PAD = 37, 4
local PITCH = CELL + PAD
local SECT_H = 16

-- ---------------------------------------------------------------- contents, from the packet
local model = { [0] = {}, [1] = {} }   -- store -> [bag][slot] = { itemId, count, enchant, rnd }
local bagSize = { [0] = {}, [1] = {} } -- store -> [bag] = size
local current = 0

local function parse(hex)
  local b, n = {}, 0
  for i = 1, #hex, 2 do n = n + 1; b[n] = tonumber(hex:sub(i, i + 1), 16) or 0 end
  local p = 1
  local function u8() local v = b[p] or 0; p = p + 1; return v end
  local function u16() local v = (b[p] or 0) + (b[p + 1] or 0) * 256; p = p + 2; return v end
  local function u32() local v = (b[p] or 0) + (b[p + 1] or 0) * 256 + (b[p + 2] or 0) * 65536 + (b[p + 3] or 0) * 16777216; p = p + 4; return v end
  local kind = u8(); u8(); local nBags = u8()
  local bags = {}
  if kind == 0 then
    for _ = 1, nBags do local idx, id = u8(), u32(); u32(); local size = u8(); bags[idx] = id ~= 0 and size or nil end
  end
  local cells = {}
  for _ = 1, u16() do
    local bag, slot, id, count = u8(), u8(), u32(), u32()
    u32(); local ench = u32(); local rnd = u32(); u8()
    if rnd >= 2147483648 then rnd = rnd - 4294967296 end
    cells[#cells + 1] = { bag - 20, slot, id, count, ench, rnd }
  end
  local store = (p <= n) and u8() or 0
  return kind, bags, cells, store
end

local Render
local function onPacket(hex)
  if type(hex) ~= "string" or #hex < 8 then return end
  local ok, kind, bags, cells, store = pcall(parse, hex)
  if not ok then return end
  current = store
  local m = model[store]
  if kind == 0 then
    for k in pairs(m) do m[k] = nil end
    bagSize[store] = bags
  end
  for _, c in ipairs(cells) do
    m[c[1]] = m[c[1]] or {}
    m[c[1]][c[2]] = c[3] ~= 0 and { c[3], c[4], c[5], c[6] } or nil
  end
  if Render then Render() end
end

-- ---------------------------------------------------------------- sections (AdiBags-style)
local TG = { ["Cloth"] = "Cloth", ["Metal & Stone"] = "Metal & Stone", ["Herb"] = "Herbs", ["Leather"] = "Leather",
             ["Elemental"] = "Elemental", ["Enchanting"] = "Enchanting", ["Jewelcrafting"] = "Jewelcrafting",
             ["Meat"] = "Cooking", ["Parts"] = "Engineering", ["Devices"] = "Engineering", ["Explosives"] = "Engineering" }
local ORDER = { "Tomes of Echo", "Quest", "Consumables", "Gems", "Cloth", "Metal & Stone", "Herbs", "Leather",
                "Elemental", "Enchanting", "Jewelcrafting", "Cooking", "Engineering", "Trade Goods", "Recipes",
                "Armor", "Weapons", "Containers", "Reagents", "Mounts & Pets", "Holiday", "Misc", "Junk", "Other", "Free" }
local function sectionOf(itemId)
  local name, _, q, _, _, class, sub = GetItemInfo(itemId)
  if not name and itemId >= 1000000 then         -- Ebonhold's Torment versions: ask for the base item
    name, _, q, _, _, class, sub = GetItemInfo(itemId % 1000000)
  end
  if not name then return "Other" end
  if name:find("^Tome of Echo") then return "Tomes of Echo" end
  if q == 0 then return "Junk" end
  if class == "Quest" then return "Quest" end
  if class == "Consumable" then return "Consumables" end
  if class == "Gem" then return "Gems" end
  if class == "Trade Goods" then return TG[sub or ""] or "Trade Goods" end
  if class == "Recipe" then return "Recipes" end
  if class == "Armor" then return "Armor" end
  if class == "Weapon" then return "Weapons" end
  if class == "Container" or class == "Quiver" then return "Containers" end
  if class == "Miscellaneous" then
    if sub == "Reagent" then return "Reagents" end
    if sub == "Mount" or sub == "Pet" or sub == "Companion Pets" then return "Mounts & Pets" end
    if sub == "Holiday" then return "Holiday" end
    if sub == "Junk" then return "Misc" end
    return "Misc"
  end
  return "Other"
end

-- ---------------------------------------------------------------- the packed view
local view, child, toggleBtn, modeBtn, freeText
local pool, headers = {}, {}
local highlight

local function theirCell() return _G.ExtBankCell1 end

local function newButton(i)
  local src = theirCell()
  local btn = CreateFrame("Button", "EBBankCompactCell" .. i, child, "ContainerFrameItemButtonTemplate")
  btn:SetWidth(CELL); btn:SetHeight(CELL)
  btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  btn:RegisterForDrag("LeftButton")
  btn:SetScript("OnUpdate", nil)
  btn.UpdateTooltip = nil
  for _, s in ipairs({ "OnClick", "OnDragStart", "OnReceiveDrag", "OnEnter", "OnLeave" }) do
    btn:SetScript(s, src and src:GetScript(s) or nil)
  end
  btn.icon = _G[btn:GetName() .. "IconTexture"]
  btn.count = _G[btn:GetName() .. "Count"]
  btn.glow = btn:CreateTexture(nil, "OVERLAY")
  btn.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
  btn.glow:SetBlendMode("ADD")
  btn.glow:SetPoint("CENTER"); btn.glow:SetWidth(CELL * 1.8); btn.glow:SetHeight(CELL * 1.8)
  btn.pick = btn:CreateTexture(nil, "OVERLAY")
  btn.pick:SetTexture("Interface\\Buttons\\CheckButtonHilight"); btn.pick:SetBlendMode("ADD"); btn.pick:SetAllPoints()
  btn:HookScript("OnEnter", function(self)
    if (self.stacks or 0) > 1 and GameTooltip:IsOwned(self) then
      GameTooltip:AddLine(("%d stacks in this bank - this icon moves the first one"):format(self.stacks), 0.6, 0.8, 1)
      GameTooltip:Show()
    end
  end)
  pool[i] = btn
  return btn
end

local function header(i)
  local h = headers[i]
  if not h then
    h = CreateFrame("Button", nil, child)
    h:SetHeight(SECT_H)
    h.text = h:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    h.text:SetPoint("LEFT", 2, 0)
    h:SetScript("OnClick", function(self)
      highlight = (highlight ~= self.section) and self.section or nil
      Render()
    end)
    h:SetScript("OnEnter", function(self)
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT"); GameTooltip:AddLine(self.section)
      GameTooltip:AddLine("Click: highlight only this section (click again to clear)", 0.7, 0.7, 0.7); GameTooltip:Show()
    end)
    h:SetScript("OnLeave", function() GameTooltip:Hide() end)
    headers[i] = h
  end
  return h
end

local function searchText()
  local box = _G.ExtBankSearchBox
  local t = box and box:GetText() or ""
  return t:lower()
end

local catTabs = {}
local function UpdateCatTabs(present)
  local frame = _G.ExtBankFrame
  if not frame then return end
  local list = { "All" }
  for _, s0 in ipairs(present) do list[#list + 1] = s0 end
  for i, label in ipairs(list) do
    local t = catTabs[i]
    if not t then
      t = CreateFrame("Button", "EBBankCompactCatTab" .. i, frame, "CharacterFrameTabButtonTemplate")
      t:SetScript("OnShow", nil); t:SetScript("OnEvent", nil)
      t:SetScript("OnClick", function(self)
        PlaySound("igCharacterInfoTab")
        DB.filter = self.cat ~= "All" and self.cat or nil
        Render()
      end)
      catTabs[i] = t
    end
    t.cat = label
    t:SetText(label)
    if PanelTemplates_TabResize then PanelTemplates_TabResize(t, 0) end
    t:ClearAllPoints()
    if i == 1 then t:SetPoint("TOPRIGHT", frame, "TOPLEFT", 4, -60)
    else t:SetPoint("TOPRIGHT", catTabs[i - 1], "BOTTOMRIGHT", 0, 6) end
    local sel = (label == "All" and not DB.filter) or label == DB.filter
    if sel then PanelTemplates_SelectTab(t) else PanelTemplates_DeselectTab(t) end
    t:Show()
  end
  for i = #list + 1, #catTabs do catTabs[i]:Hide() end
end
local function HideCatTabs() for _, t in ipairs(catTabs) do t:Hide() end end

function Render()
  if not (view and DB.on and _G.ExtBankFrame and _G.ExtBankFrame:IsShown()) then return end
  local w = view:GetWidth() or 0
  if w < PITCH and _G.ExtBankScrollFrame then w = _G.ExtBankScrollFrame:GetWidth() or 0 end
  local cols = math.max(1, math.floor((w + PAD) / PITCH))
  local m, sizes = model[current] or {}, bagSize[current] or {}
  -- every slot of every equipped bag: items first, free slots last
  local items, free = {}, {}
  local bagList = {}
  for b in pairs(sizes) do bagList[#bagList + 1] = b end
  table.sort(bagList)
  for _, b in ipairs(bagList) do
    for s = 0, (sizes[b] or 0) - 1 do
      local d = m[b] and m[b][s]
      if d then items[#items + 1] = { b, s, d } else free[#free + 1] = { b, s } end
    end
  end
  -- stacks as one icon: identical stackable items (4 x 20 cloth + 4) show once, with the total (84); the icon
  -- is the first of those stacks, so a click or right-click moves that real stack through their own code
  if DB.stacks ~= false then
    local first, merged = {}, {}
    for _, e in ipairs(items) do
      local id = e[3][1]
      local _, _, _, _, _, _, _, maxStack = GetItemInfo(id)
      local g = (maxStack and maxStack > 1) and first[id]
      if g then
        g.total = g.total + (e[3][2] or 1); g.n = g.n + 1
      else
        e.total, e.n = e[3][2] or 1, 1
        if maxStack and maxStack > 1 then first[id] = e end
        merged[#merged + 1] = e
      end
    end
    items = merged
  end
  -- left-side category tabs (All + every category present), like Bagster's
  local present, seen = {}, {}
  for _, e in ipairs(items) do
    local sec = sectionOf(e[3][1]); e.sec = sec
    if not seen[sec] then seen[sec] = true; present[#present + 1] = sec end
  end
  local rank0 = {}
  for i, s0 in ipairs(ORDER) do rank0[s0] = i end
  table.sort(present, function(a, b) return (rank0[a] or 99) < (rank0[b] or 99) end)
  DB.filter = nil
  if DB.filter then
    local only = {}
    for _, e in ipairs(items) do if e.sec == DB.filter then only[#only + 1] = e end end
    items = only
  end
  local groups = {}
  if DB.sections then
    local by = {}
    for _, e in ipairs(items) do
      local sec = sectionOf(e[3][1])
      if not by[sec] then by[sec] = {}; groups[#groups + 1] = sec end
      table.insert(by[sec], e)
    end
    local rank = {}
    for i, s in ipairs(ORDER) do rank[s] = i end
    table.sort(groups, function(a, b) return (rank[a] or 99) < (rank[b] or 99) end)
    for i, s in ipairs(groups) do groups[i] = { s, by[s] } end
  else
    groups[1] = { nil, items }
  end
  if DB.showFree ~= false and #free > 0 and not DB.filter then groups[#groups + 1] = { DB.sections and "Free" or nil, free, true } end

  local needle = searchText()
  local pick = rawget(_G, "ExtBank") and ExtBank.pickSrc
  -- groups flow side by side like the bag window's: a group as wide as its items (or its title), the next one
  -- beside it when it fits in the row, else on a new row; a group with more items than a row is full width
  local fullW = cols * PITCH
  local x, y, rowH, n, nh = 0, 0, 0, 0, 0
  for _, g in ipairs(groups) do
    local sec, list, isFree = g[1], g[2], g[3]
    local gcols = math.max(1, math.min(#list, cols))
    local grows = math.max(1, math.ceil(#list / gcols))
    local gw, h = gcols * PITCH, nil
    if sec then
      nh = nh + 1
      h = header(nh)
      h.section = sec
      h.text:SetText(("%s |cff888888(%d)|r"):format(sec, #list))
      h.text:SetTextColor(highlight == sec and 1 or 1, highlight == sec and 0.82 or 0.82, highlight == sec and 0.2 or 0.4)
      gw = math.min(fullW, math.max(gw, math.ceil((h.text:GetStringWidth() or 0) + 6)))
    end
    if x > 0 and x + gw > fullW then y = y + rowH; x, rowH = 0, 0 end
    local top = y
    if h then
      h:ClearAllPoints(); h:SetPoint("TOPLEFT", child, "TOPLEFT", x, -top); h:SetWidth(gw)
      h:Show()
      top = top + SECT_H
    end
    for i, e in ipairs(list) do
      n = n + 1
      local btn = pool[n] or newButton(n)
      local c = (i - 1) % gcols
      local r = math.floor((i - 1) / gcols)
      btn:ClearAllPoints(); btn:SetPoint("TOPLEFT", child, "TOPLEFT", x + c * PITCH, -(top + r * PITCH))
      btn.bag, btn.slot = e[1], e[2]
      local d = e[3]
      btn.glow:Hide(); btn.pick:Hide()
      if d then
        local name, _, q = GetItemInfo(d[1])
        btn.icon:SetTexture(GetItemIcon(d[1]) or "Interface\\Icons\\INV_Misc_QuestionMark"); btn.icon:Show()
        local total = e.total or d[2]
        btn.stacks = e.n
        if total and total > 1 then
          btn.count:SetText(total >= 100000 and ("%dk"):format(math.floor(total / 1000)) or total >= 10000 and ("%.1fk"):format(total / 1000) or total)
          btn.count:Show()
        else btn.count:Hide() end
        local dim = (needle ~= "" and not (name and name:lower():find(needle, 1, true))) or (highlight and highlight ~= sec)
        btn.icon:SetVertexColor(dim and 0.3 or 1, dim and 0.3 or 1, dim and 0.3 or 1)
        if q and q >= 2 and not dim then
          local col = ITEM_QUALITY_COLORS[q]
          if col then btn.glow:SetVertexColor(col.r, col.g, col.b); btn.glow:Show() end
        end
        if pick and pick.bag == e[1] and pick.slot == e[2] then btn.pick:Show() end
      else
        btn.icon:SetTexture(nil); btn.count:Hide(); btn.stacks = nil
      end
      btn:Show()
    end
    rowH = math.max(rowH, (top - y) + grows * PITCH + (sec and 4 or 0))
    x = x + gw + (sec and math.floor(PITCH / 2) or 0)
  end
  y = y + rowH
  for i = n + 1, #pool do pool[i]:Hide() end
  for i = nh + 1, #headers do headers[i]:Hide() end
  child:SetWidth(cols * PITCH); child:SetHeight(math.max(1, y))
  if freeText then freeText:SetText(("%d free"):format(#free)) end
end

-- ---------------------------------------------------------------- the bag bar, hidden in the packed view
-- In the packed view the bag slots under the list, their page arrows and the Cost / Purchase line are hidden, and
-- the view grows down to the Warband gold line (or the bottom bar). "Bags" brings their own layout back, bag bar
-- included, for buying or changing bags. Not while the Warband Bank is still locked, or before the first bag
-- slot is bought: then Purchase / Unlock is what the window is for.
local function barParts()
  local frame, buy = _G.ExtBankFrame, _G.ExtBankPurchaseButton
  local parts = {}
  for i = 1, 200 do
    local b = _G["ExtBankBagSlot" .. i]
    if not b then break end
    parts[#parts + 1] = b
  end
  if buy then parts[#parts + 1] = buy end
  local _, _, _, _, buyY = buy and buy:GetPoint(1)
  for _, k in ipairs({ frame:GetChildren() }) do      -- the page arrows have no name: scroll-arrow buttons of the window
    local tex = not k:GetName() and k.GetNormalTexture and k:GetNormalTexture()
    local path = tex and tex:GetTexture()
    if path and path:find("UI%-ScrollBar%-Scroll") then parts[#parts + 1] = k end
  end
  for _, r in ipairs({ frame:GetRegions() }) do       -- the Cost line has no name: the text on Purchase's line
    if r.GetText and r:GetNumPoints() > 0 then
      local _, rel, _, x, y = r:GetPoint(1)
      if rel == frame and buyY and y and math.abs(y - (buyY - 5)) < 1 and x and x < 60 then parts[#parts + 1] = r end
    end
  end
  return parts
end

local function packBar()
  local frame, theirs = _G.ExtBankFrame, _G.ExtBankScrollFrame
  if not (view and frame and theirs and frame:IsShown()) then return end
  local slot1, gold = _G.ExtBankBagSlot1, _G.ExtBankWarbandWithdrawButton
  local locked = current == 1 and not (gold and gold:IsShown())
  view:ClearAllPoints()
  view:SetPoint("TOPLEFT", theirs, "TOPLEFT", 0, 0)
  if not DB.on or DB.bagBar or locked or not (slot1 and slot1:IsShown()) then
    view:SetPoint("BOTTOMRIGHT", theirs, "BOTTOMRIGHT", 0, 0)
    return
  end
  for _, part in ipairs(barParts()) do part:Hide() end
  local top, bottom = theirs:GetTop(), (gold and gold:IsShown()) and (gold:GetTop() + 6) or (frame:GetBottom() + 34)
  if not (top and bottom) or top - bottom < 3 * PITCH then
    view:SetPoint("BOTTOMRIGHT", theirs, "BOTTOMRIGHT", 0, 0)
    return
  end
  view:SetWidth(theirs:GetWidth()); view:SetHeight(top - bottom)
end

local function apply()
  local theirs = _G.ExtBankScrollFrame
  if not (theirs and view) then return end
  if DB.on then theirs:Hide(); view:Show(); packBar(); Render()
  else
    view:Hide(); theirs:Show(); HideCatTabs()
    if type(rawget(_G, "ExtBank_Redraw")) == "function" then pcall(ExtBank_Redraw) end   -- their bag bar back
  end
  toggleBtn:SetText(DB.on and "Bags" or "Packed")
  modeBtn:SetText(DB.sections and "Groups: on" or "Groups: off")
  if DB.on then modeBtn:Show() else modeBtn:Hide() end
end

local function build()
  local frame, theirs = _G.ExtBankFrame, _G.ExtBankScrollFrame
  if view or not (frame and theirs and theirCell()) then return end
  view = CreateFrame("ScrollFrame", "EBBankCompactScroll", frame, "UIPanelScrollFrameTemplate")
  view:SetPoint("TOPLEFT", theirs, "TOPLEFT", 0, 0)
  view:SetPoint("BOTTOMRIGHT", theirs, "BOTTOMRIGHT", 0, 0)
  child = CreateFrame("Frame", nil, view)
  child:SetWidth(theirs:GetWidth()); child:SetHeight(1)
  view:SetScrollChild(child)
  view:EnableMouseWheel(true)
  toggleBtn = CreateFrame("Button", "EBBankCompactToggle", frame, "UIPanelButtonTemplate")
  toggleBtn:SetWidth(64); toggleBtn:SetHeight(20)
  toggleBtn:SetPoint("BOTTOMLEFT", frame, "TOPLEFT", 70, -2)    -- just above their window, clear of their controls
  toggleBtn:SetScript("OnClick", function() DB.on = not DB.on; apply() end)
  modeBtn = CreateFrame("Button", "EBBankCompactMode", frame, "UIPanelButtonTemplate")
  modeBtn:SetWidth(86); modeBtn:SetHeight(20)
  modeBtn:SetPoint("LEFT", toggleBtn, "RIGHT", 4, 0)
  modeBtn:SetScript("OnClick", function() DB.sections = not DB.sections; highlight = nil; apply() end)
  freeText = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  freeText:SetPoint("LEFT", modeBtn, "RIGHT", 8, 0)
  local box = _G.ExtBankSearchBox
  if box then box:HookScript("OnTextChanged", function() Render() end) end
  frame:HookScript("OnShow", function() apply() end)
  if type(rawget(_G, "ExtBank_Redraw")) == "function" then
    hooksecurefunc("ExtBank_Redraw", function() if DB.on and view and view:IsShown() then packBar(); Render() end end)
  end
  apply()
end

-- ---------------------------------------------------------------- start
-- (Bagster's own windows - automatic groups in the normal bank, stacks as one icon, the bank tabs - are in
-- the separate EB_BagsterPlus addon since 1.11.)
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("GET_ITEM_INFO_RECEIVED")
f:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_LOGIN" then
    DB = EBBankCompactDB
    if DB.on == nil then DB.on = true end
    if DB.stacks == nil then DB.stacks = true end
    if DB.sections == nil or DB.sectionsDefault ~= 2 then DB.sections = true; DB.sectionsDefault = 2 end
    if type(rawget(_G, "ExtBank_OnPacket")) ~= "function" then return end   -- not Ebonhold's bank: stay off
    hooksecurefunc("ExtBank_OnPacket", onPacket)
    if type(rawget(_G, "ExtBank_Redraw")) == "function" then
      hooksecurefunc("ExtBank_Redraw", function() build(); if view and DB.on then Render() end end)
    end
  elseif event == "GET_ITEM_INFO_RECEIVED" then
    if view and view:IsShown() then Render() end
  end
end)

SLASH_EBBANKCOMPACT1 = "/ebbank"
SlashCmdList["EBBANKCOMPACT"] = function(msg)
  msg = (msg or ""):lower()
  if msg == "groups" then DB.sections = not DB.sections
  elseif msg == "stacks" then DB.stacks = DB.stacks == false
  elseif msg == "free" then DB.showFree = DB.showFree == false
  elseif msg == "bar" then DB.bagBar = not DB.bagBar or nil
  else DB.on = not DB.on end
  apply()
  if not DB.on or DB.bagBar then if type(rawget(_G, "ExtBank_Redraw")) == "function" then pcall(ExtBank_Redraw) end end
  print(("|cff9be29bBank Compact:|r packed %s, groups %s, stacks as one icon %s, free slots %s, bag bar in the packed view %s  (/ebbank, /ebbank groups, /ebbank stacks, /ebbank free, /ebbank bar)")
    :format(DB.on and "on" or "off", DB.sections and "on" or "off", DB.stacks == false and "off" or "on", DB.showFree == false and "hidden" or "shown", DB.bagBar and "shown" or "hidden"))
end
