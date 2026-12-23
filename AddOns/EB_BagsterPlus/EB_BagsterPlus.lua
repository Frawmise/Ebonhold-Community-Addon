-- EB_BagsterPlus: extras for DragonUI's Bagster, the bag and bank windows that come with Project Ebonhold.
--
-- 1. Stacks as one icon: identical stackable items (4 stacks of 20 cloth and a stack of 4) show as ONE icon
--    with the total (84). That icon is the first of those stacks: a click, drag or right-click moves that real
--    stack, exactly as before - only the drawing changes. Hover it to see how many stacks it stands for.
-- 2. Automatic groups in the bank and the bags (AdiBags-style sections: Cloth, Herbs, Gems, Consumables ...), one
--    counted free slot, the window growing instead of the icons shrinking. Sorting is untouched: Bagster's sort moves
--    the real items, then this lays them out again.
-- 3. Ebonhold's Bank / Extended Bank / Warband Bank tabs no longer sit under Bagster's filter tabs.
--
-- How it hooks in (for anyone who wants to build this into Bagster itself): it wraps ItemFrame.Layout. Before
-- Bagster's own layout runs, the frame's item table is swapped for one without the extra stacks (ItemFrame.items
-- is only read by Layout); after it, the real table is put back, the extra stack buttons are hidden and the first
-- one shows the total. ItemSlot.SetCount is hooked so a refresh of one slot keeps the total. Nothing is moved in
-- the bags and nothing is sent anywhere. /ebbag stacks | bank | bags
-- 4. Above the bag and bank windows, the same buttons as on the Warband Bank: Bags / Packed, Groups: on/off, N free.

local ADDON = ...
EBBagsterPlusDB = EBBagsterPlusDB or {}
local DB = EBBagsterPlusDB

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

-- ---------------------------------------------------------------- bank tabs vs Bagster's filter tabs
-- Ebonhold hangs its "Bank / Extended Bank / Warband Bank" tabs under the bank window's bottom-left
-- corner - the same spot where DragonUI's Bagster puts its own filter tabs (All / Normal / Trade).
-- When Bagster's tabs are showing, Ebonhold's row is moved to start right after them.
local function bagsterTabs(panel)
  -- Bagster's filter tabs: buttons named "...BottomFilterTab<n>" somewhere under the bank window
  local found = {}
  local function scan(f, depth)
    if not f or depth > 3 then return end
    for _, c in ipairs({ f:GetChildren() }) do
      local n = c.GetName and c:GetName()
      if n and n:find("BottomFilterTab%d+$") and c:IsShown() then found[#found + 1] = c end
      scan(c, depth + 1)
    end
  end
  scan(panel, 0)
  if #found == 0 then          -- not under the same window: look at DragonUI's Bagster windows by name
    for i = 1, 6 do
      local fr = _G["DragonUI_BagsterFrame" .. i]
      if fr and fr:IsShown() then
        for _, nm in ipairs({ "DragonUI_BagsterFrame" .. i .. "BottomFilterTab", "DragonUI_BagsterFrame" .. i .. "TabTab" }) do
          for k = 1, 12 do
            local t = _G[nm .. k]
            if t and t:IsShown() and math.abs((t:GetTop() or 0) - (panel:GetBottom() or 0)) < 40 then found[#found + 1] = t end
          end
        end
      end
    end
  end
  local function num(t) return tonumber((t:GetName() or ""):match("(%d+)$")) or 0 end
  table.sort(found, function(a, b) return num(a) < num(b) end)
  return found
end

-- With automatic groups, Bagster's filter tabs on the bank are hidden (set to "All" first), so nothing
-- overlaps Ebonhold's Bank / Extended Bank / Warband Bank row, which keeps its own place.
local function fixBankTabs()
  local t1 = _G.ExtBankBankTab1
  if not (t1 and t1:IsShown()) then return end
  local panel = t1:GetParent()
  if not panel then return end
  if DB.bankGroups ~= false then
    local tabs = bagsterTabs(panel)
    if #tabs > 0 then
      local first = tabs[1]
      if first.set and panel.SetSubCategory and panel.GetSubCategory and panel:GetSubCategory() ~= first.set.name then
        pcall(panel.SetSubCategory, panel, first.set.name)
      end
      for _, tab in ipairs(tabs) do tab:Hide() end
    end
  end
  local _, rel = t1:GetPoint(1)
  if rel ~= panel then
    t1:ClearAllPoints()
    t1:SetPoint("TOPLEFT", panel, "BOTTOMLEFT", 12, 6)   -- Ebonhold's own spot
  end
end

-- While the bank is open, keep checking: Bagster changes its tabs when you pick another category
-- (All / Normal / Trade, Armor / Weapon / Trinket ...), and Ebonhold attaches its row a moment after opening.
local tabTimer = CreateFrame("Frame")
tabTimer:Hide()
tabTimer:SetScript("OnUpdate", function(self, el)
  self.t = (self.t or 0) + el
  if self.t < 0.25 then return end
  self.t = 0
  fixBankTabs()
end)
local function watchTabs() tabTimer.t = 1; tabTimer:Show() end

-- ---------------------------------------------------------------- the normal bank (DragonUI's Bagster)
-- Bagster's bank window gets the same automatic groups: its own item buttons (real bank slots, so every
-- click and drag is Bagster's / the game's own) are laid out in sections with a small heading each.
-- Its filter tabs are not needed then and are hidden. Bags (inventory) keep Bagster's normal layout.
local function bankItemLink(self, bag, slot)
  local ok, link = pcall(self.GetItemLink, self, bag, slot)
  if ok and link then return link end
  return GetContainerItemLink(bag, slot)
end

local grown = {}          -- bank windows we made taller (their own height comes back on close)
local relayoutTimer = CreateFrame("Frame")
relayoutTimer:Hide()
relayoutTimer:SetScript("OnUpdate", function(t)
  t:Hide()
  local f = t.target
  t.target = nil
  if f and f.Layout then pcall(f.Layout, f) end
end)
local function relayoutSoon(f) relayoutTimer.target = f; relayoutTimer:Show() end

-- flat: Packed with Groups off - one block without titles, the items in bag order and every free slot after them
-- (so selling from the middle leaves no holes).
local function GroupedLayout(self, flat)
  local width, height = self:GetWidth(), self:GetHeight()
  if not width or width <= 0 or height <= 0 then return end
  local mod = DragonUI.BagsterModule
  local cfg = mod.GetModuleConfig and mod.GetModuleConfig()
  local spacing = (cfg and cfg.item_spacing) or 2
  local size = 37 + spacing
  local maxScale = (cfg and cfg.item_scale) or 1
  local parent = self:GetParent()
  local by, order = {}, {}
  for _, bag in ipairs(self.bags or {}) do
    local showing = not parent or not parent.IsShowingBag or parent:IsShowingBag(bag)
    if showing then
      for slot = 1, (self:GetBagSize(bag) or 0) do
        local idx = (bag < 0 and bag * 100 - slot) or (bag * 100 + slot)
        local item = self.items[idx]
        if item then
          local link = bankItemLink(self, bag, slot)
          local id = link and tonumber(link:match("item:(%d+)"))
          local sec = flat and (id and "_all" or "_free") or (id and sectionOf(id) or "Free")
          if not by[sec] then by[sec] = {}; order[#order + 1] = sec end
          table.insert(by[sec], item)
        end
      end
    end
  end
  if self._ebHead then for _, h in ipairs(self._ebHead) do h:Hide() end end   -- nothing stale from the last view
  if flat then
    local all = by["_all"] or {}
    for _, it in ipairs(by["_free"] or {}) do all[#all + 1] = it end
    by, order = { _all = all }, (#all > 0) and { "_all" } or {}
  end
  if #order == 0 then return end
  local rank = {}
  for i, s0 in ipairs(ORDER) do rank[s0] = i end
  table.sort(order, function(a, b) return (rank[a] or 99) < (rank[b] or 99) end)
  local HEAD, GAP = flat and 0 or 14, 10
  -- free slots: one empty slot stands for all of them, with the count on it (AdiBags-style)
  local freeList = by["Free"]
  if freeList and #freeList > 1 then
    for k = 2, #freeList do freeList[k]:Hide() end
    by["Free"] = { freeList[1], n = #freeList }
  end
  self._ebHead = self._ebHead or {}
  local headW = {}
  for i, sec in ipairs(order) do
    local h = self._ebHead[i]
    if not h then h = self:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); self._ebHead[i] = h end
    local cnt = (sec == "Free" and freeList) and #freeList or #by[sec]
    h:SetText(("%s |cff888888(%d)|r"):format(sec, cnt))
    headW[sec] = flat and 0 or ((h:GetStringWidth() or 0) + 6)
  end
  -- AdiBags-style shelves: small sections sit side by side, a section wider than the window wraps.
  local function plan(scale)
    local cell = size * scale
    local cols = math.max(1, math.floor(width / cell))
    local blocks, x, y, shelfH = {}, 0, 0, 0
    for _, sec in ipairs(order) do
      local n = #by[sec]
      local bc = math.min(n, cols)
      local w = math.max(bc * cell, math.min(headW[sec] or 0, width))
      if x > 0 and x + w > width + 0.5 then x, y, shelfH = 0, y + shelfH, 0 end
      local h = HEAD + math.ceil(n / bc) * cell
      blocks[#blocks + 1] = { sec = sec, x = x, y = y, cols = bc }
      x = x + w + GAP
      if h > shelfH then shelfH = h end
    end
    return blocks, y + shelfH
  end
  -- Same cell size as Bagster's other tabs: its size setting, stretched so whole columns fill the width
  local cap = size * maxScale
  local scale = (width / math.max(1, math.floor(width / cap + 0.5))) / size
  local blocks, total = plan(scale)
  -- Too tall for the window: the window grows (once, up to most of the screen) instead of the icons
  -- shrinking. It only ever grows while the bank is open - no back-and-forth when switching tabs - and
  -- gets its own height back when the bank closes.
  local win = self:GetParent()
  if win and win.SetHeight and win.GetHeight and total > height + 1 then
    local maxH = (UIParent:GetHeight() or 768) * 0.92 / math.max(0.1, (win:GetEffectiveScale() or 1) / (UIParent:GetEffectiveScale() or 1))
    local cur = win:GetHeight()
    local want = math.min(maxH, cur + (total - height) + 2)
    local now = GetTime and GetTime() or 0
    if want > cur + 1 and (now - (rawget(win, "_ebGrewAt") or 0)) > 0.3 then
      if not rawget(win, "_ebBaseH") then
        rawset(win, "_ebBaseH", cur)
        -- the window gets its own height back when it closes (bags and bank alike)
        if not rawget(win, "_ebHooked") then
          rawset(win, "_ebHooked", true)
          win:HookScript("OnHide", function(w)
            local base = rawget(w, "_ebBaseH")
            if base then w:SetHeight(base); rawset(w, "_ebBaseH", nil) end
            grown[w] = nil
          end)
        end
      end
      rawset(win, "_ebGrewAt", now)
      grown[win] = true
      win:SetHeight(want)
      relayoutSoon(self)
    end
  end
  while total > height and scale > 0.5 do
    scale = scale - 0.02
    blocks, total = plan(scale)
  end
  for i, b in ipairs(blocks) do
    local h = self._ebHead[i]
    h:ClearAllPoints(); h:SetPoint("TOPLEFT", self, "TOPLEFT", b.x + 2, -b.y)
    local cnt = (b.sec == "Free" and freeList) and #freeList or #by[b.sec]
    h:SetText(("%s |cff888888(%d)|r"):format(b.sec, cnt))
    if flat then h:Hide() else h:Show() end
    for j, button in ipairs(by[b.sec]) do
      local c, r = (j - 1) % b.cols, math.floor((j - 1) / b.cols)
      button:ClearAllPoints()
      button:SetScale(scale)
      button:SetPoint("TOPLEFT", self, "TOPLEFT", b.x / scale + c * size, -((b.y + HEAD) / scale + r * size))
      button:Show()
      if b.sec == "Free" and freeList and #freeList > 1 then
        local fl = rawget(button, "_ebFree")
        if not fl then
          fl = button:CreateFontString(nil, "OVERLAY", "NumberFontNormalLarge")
          fl:SetPoint("CENTER"); rawset(button, "_ebFree", fl)
        end
        fl:SetText(#freeList); fl:Show()
      elseif rawget(button, "_ebFree") then
        rawget(button, "_ebFree"):Hide()
      end
    end
  end
  local order = blocks
  for i = #order + 1, #self._ebHead do self._ebHead[i]:Hide() end
end


-- ---------------------------------------------------------------- stacks as one icon
local function toIndex(bag, slot) return (bag < 0 and bag * 100 - slot) or (bag * 100 + slot) end

local function slotCount(self, bag, slot)
  local mod = DragonUI.BagsterModule
  local info = mod and mod.ItemSlotInfo
  if info and info.GetItemInfo then
    local ok, _, count = pcall(info.GetItemInfo, info, self:GetPlayer(), bag, slot)
    if ok and count then return count end
  end
  local _, count = GetContainerItemInfo(bag, slot)
  return count or 1
end

-- only items that stack (max stack > 1) are merged; gear, bags and other single items stay as they are
local function stackKey(link)
  if not link then return nil end
  local id = tonumber(link:match("item:(%d+)"))
  if not id then return nil end
  local _, _, _, _, _, _, _, maxStack = GetItemInfo(link)
  if not maxStack or maxStack <= 1 then return nil end
  return id
end

local function shortCount(n)
  if n >= 100000 then return ("%dk"):format(math.floor(n / 1000))
  elseif n >= 10000 then return ("%.1fk"):format(n / 1000) end
  return tostring(n)
end

local function showTotal(button)
  local total = rawget(button, "_ebTotal")
  local fs = button.GetName and button:GetName() and _G[button:GetName() .. "Count"]
  if total and fs then fs:SetText(shortCount(total)); fs:Show() end
end

-- The frame's items without the extra stacks; groups[key] = { primary, total, n, hidden = {} }
local function mergedItems(self)
  local full = self.items or {}
  local merged, groups = {}, {}
  local parent = self:GetParent()
  for idx, it in pairs(full) do merged[idx] = it end
  for _, bag in ipairs(self.bags or {}) do
    if not parent or not parent.IsShowingBag or parent:IsShowingBag(bag) then
      for slot = 1, (self:GetBagSize(bag) or 0) do
        local idx = toIndex(bag, slot)
        local it = full[idx]
        if it then
          local key = stackKey(bankItemLink(self, bag, slot))
          if key then
            local g = groups[key]
            local n = slotCount(self, bag, slot)
            if g then
              g.total, g.n = g.total + n, g.n + 1
              g.hidden[#g.hidden + 1] = it
              merged[idx] = nil
            else
              groups[key] = { primary = it, total = n, n = 1, hidden = {} }
            end
          end
        end
      end
    end
  end
  return merged, groups
end

local function applyMerge(self, groups)
  for _, it in pairs(self.items or {}) do
    if type(it) == "table" then
      rawset(it, "_ebFrame", self)
      if rawget(it, "_ebTotal") then
        rawset(it, "_ebTotal", nil); rawset(it, "_ebStacks", nil)
        if it.Update then pcall(it.Update, it) end
      end
    end
  end
  for _, g in pairs(groups or {}) do
    if g.n > 1 then
      rawset(g.primary, "_ebTotal", g.total); rawset(g.primary, "_ebStacks", g.n)
      showTotal(g.primary)
      for _, h in ipairs(g.hidden) do h:Hide() end
    end
  end
end

local hookedSlot = false
local function hookSlots()
  local mod = DragonUI.BagsterModule
  local IS = mod and mod.ItemSlot
  if hookedSlot or not (IS and type(IS.SetCount) == "function") then return end
  hookedSlot = true
  -- a slot refreshed on its own (a stack grew, one was taken) keeps the total; the frame lays out again
  hooksecurefunc(IS, "SetCount", function(self)
    if rawget(self, "_ebTotal") then showTotal(self) end
    local f = rawget(self, "_ebFrame")
    if f and DB.stacks ~= false and f.RequestLayout and rawget(self, "_ebTotal") then f:RequestLayout() end
  end)
  GameTooltip:HookScript("OnTooltipSetItem", function(tt)
    local owner = tt:GetOwner()
    local n = owner and rawget(owner, "_ebStacks")
    if n and n > 1 then
      tt:AddLine(("%d stacks, %s in all - this icon moves the first stack"):format(n, rawget(owner, "_ebTotal") or "?"), 0.6, 0.8, 1)
      tt:Show()
    end
  end)
end

-- ---------------------------------------------------------------- the button row, as on the Warband Bank
-- Just above the window's top-left, the same three as Bank Compact's on the Extended / Warband Bank:
--   Bags / Packed   Packed: identical stacks as one icon; Bags: Bagster's own layout, every stack in its slot
--   Groups: on/off  the sections (this window's own setting: bags and bank apart); only in the packed view
--   N free          free slots of this window's bags
local relayoutAll
local function packed() return DB.stacks ~= false end
local function groupsOn(win) if win.isBank then return DB.bankGroups ~= false end return DB.bagGroups ~= false end

local function freeSlots(win)
  local n, first, last = 0, 0, NUM_BAG_SLOTS or 4
  if win.isBank then
    n = (GetContainerNumFreeSlots(-1) or 0)
    first, last = (NUM_BAG_SLOTS or 4) + 1, (NUM_BAG_SLOTS or 4) + (NUM_BANKBAGSLOTS or 7)
  end
  for b = first, last do n = n + (GetContainerNumFreeSlots(b) or 0) end
  return n
end

local function updateRow(win)
  local row = rawget(win, "_ebRow")
  if not row then return end
  row.pack:SetText(packed() and "Bags" or "Packed")
  row.groups:SetText(groupsOn(win) and "Groups: on" or "Groups: off")
  if packed() then row.groups:Show() else row.groups:Hide() end
  row.free:ClearAllPoints()
  row.free:SetPoint("LEFT", packed() and row.groups or row.pack, "RIGHT", 8, 0)
  row.free:SetText(("%d free"):format(freeSlots(win)))
end

local function tip(btn, text)
  btn:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_TOP"); GameTooltip:AddLine(text(), 1, 1, 1, true); GameTooltip:Show()
  end)
  btn:SetScript("OnLeave", function() GameTooltip:Hide() end)
end

local function ensureRow(win)
  if not win then return end
  if rawget(win, "_ebRow") then updateRow(win) return end
  local row = {}
  row.pack = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
  row.pack:SetWidth(64); row.pack:SetHeight(20)
  row.pack:SetPoint("BOTTOMLEFT", win, "TOPLEFT", 70, -2)
  row.pack:SetScript("OnClick", function() DB.stacks = not packed(); if relayoutAll then relayoutAll() end end)
  tip(row.pack, function() return packed() and "Bags: every stack in its own slot, no sections" or "Packed: identical stacks as one icon" end)
  row.groups = CreateFrame("Button", nil, win, "UIPanelButtonTemplate")
  row.groups:SetWidth(86); row.groups:SetHeight(20)
  row.groups:SetPoint("LEFT", row.pack, "RIGHT", 4, 0)
  row.groups:SetScript("OnClick", function()
    if win.isBank then DB.bankGroups = not groupsOn(win) else DB.bagGroups = not groupsOn(win) end
    if relayoutAll then relayoutAll() end
  end)
  tip(row.groups, function() return groupsOn(win) and "Groups off: one grid, no sections" or "Groups on: sections (Herbs, Gems, Cloth...)" end)
  row.free = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  rawset(win, "_ebRow", row)
  win:HookScript("OnShow", function() updateRow(win) end)
  updateRow(win)
end

local function hookBagster()
  local mod = rawget(_G, "DragonUI") and DragonUI.BagsterModule
  local IF = mod and mod.ItemFrame
  if not (IF and type(IF.Layout) == "function") or IF._ebPlus then return end
  local orig = IF.Layout
  IF._ebPlus = true
  hookSlots()
  -- Bagster re-shows its filter tabs whenever the category changes: hide them right away on the bank
  local BF = mod.BottomFilter
  if BF and type(BF.UpdateFilters) == "function" then
    hooksecurefunc(BF, "UpdateFilters", function(self)
      local p = self:GetParent()
      if p and p.isBank and DB.bankGroups ~= false then
        for _, tab in pairs(rawget(self, "buttons") or {}) do tab:Hide() end
      end
    end)
  end
  IF.Layout = function(self, ...)
    local full, groups = self.items, nil
    if DB.stacks ~= false then
      local ok, merged, g = pcall(mergedItems, self)
      if ok then self.items, groups = merged, g end
    end
    local p = self:GetParent()
    pcall(ensureRow, p)
    local done = false
    if p and DB.stacks ~= false then
      done = pcall(GroupedLayout, self, not groupsOn(p))
    end
    if not done then
      if self._ebHead then for _, h in ipairs(self._ebHead) do h:Hide() end end
      for _, it in pairs(self.items or {}) do if type(it) == "table" and rawget(it, "_ebFree") then rawget(it, "_ebFree"):Hide() end end
      local ok, err = pcall(orig, self, ...)
      self.items = full
      pcall(applyMerge, self, groups)
      if not ok then error(err) end
      return
    end
    self.items = full
    pcall(applyMerge, self, groups)
  end
end

-- ---------------------------------------------------------------- start
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:RegisterEvent("GET_ITEM_INFO_RECEIVED")
f:RegisterEvent("BANKFRAME_OPENED")
f:RegisterEvent("BANKFRAME_CLOSED")
f:RegisterEvent("BAG_UPDATE")
f:RegisterEvent("PLAYERBANKSLOTS_CHANGED")
-- A stack that is hidden behind its group's icon gets no refresh of its own (a loot adding to it, say):
-- the open windows lay out again shortly after any bag change, so the totals stay right.
local bagTimer = CreateFrame("Frame")
bagTimer:Hide()
bagTimer:SetScript("OnUpdate", function(self, el)
  self.t = (self.t or 0) + el
  if self.t < 0.2 then return end
  self.t = 0; self:Hide()
  for i = 1, 6 do
    local fr = _G["DragonUI_BagsterFrame" .. i]
    if fr and fr:IsShown() and fr.itemFrame and fr.itemFrame.RequestLayout then fr.itemFrame:RequestLayout() end
  end
end)
f:SetScript("OnEvent", function(_, event)
  if (event == "BAG_UPDATE" or event == "PLAYERBANKSLOTS_CHANGED") then
    if DB.stacks ~= false then bagTimer.t = 0; bagTimer:Show()
    else for i = 1, 6 do local fr = _G["DragonUI_BagsterFrame" .. i]; if fr and fr:IsShown() then updateRow(fr) end end end
    return
  end
  if event == "PLAYER_LOGIN" then
    DB = EBBagsterPlusDB
    if DB.stacks == nil then DB.stacks = true end
    hookBagster()
    -- Ebonhold's bank window re-attaches its tab row when its Extended / Warband view closes
    if type(rawget(_G, "ExtBank_Close")) == "function" then hooksecurefunc("ExtBank_Close", watchTabs) end
  elseif event == "BANKFRAME_OPENED" then
    hookBagster()        -- in case Bagster finished setting up after login
    watchTabs()
  elseif event == "BANKFRAME_CLOSED" then
    tabTimer:Hide()
    for win in pairs(grown) do
      local base = rawget(win, "_ebBaseH")
      if base then win:SetHeight(base); rawset(win, "_ebBaseH", nil) end
      grown[win] = nil
    end
  elseif event == "GET_ITEM_INFO_RECEIVED" then
    for i = 1, 6 do
      local fr = _G["DragonUI_BagsterFrame" .. i]
      if fr and fr:IsShown() and fr.itemFrame and fr.itemFrame.Layout and not fr._ebPending then
        fr._ebPending = true
        local t = CreateFrame("Frame"); local el = 0
        t:SetScript("OnUpdate", function(self, d) el = el + d; if el > 0.3 then self:SetScript("OnUpdate", nil); fr._ebPending = nil; pcall(fr.itemFrame.Layout, fr.itemFrame) end end)
      end
    end
  end
end)

function relayoutAll()
  for i = 1, 6 do
    local fr = _G["DragonUI_BagsterFrame" .. i]
    if fr and fr.itemFrame then
      if DB.stacks == false then for _, it in pairs(fr.itemFrame.items or {}) do if type(it) == "table" then it:Show() end end end
      if fr:IsShown() and fr.itemFrame.Layout then pcall(fr.itemFrame.Layout, fr.itemFrame) end
      updateRow(fr)
    end
  end
end

SLASH_EBBAGSTERPLUS1 = "/ebbag"
SlashCmdList["EBBAGSTERPLUS"] = function(msg)
  msg = (msg or ""):lower()
  if msg == "stacks" then DB.stacks = DB.stacks == false
  elseif msg == "groups" or msg == "bank" then DB.bankGroups = DB.bankGroups == false
  elseif msg == "bags" then DB.bagGroups = DB.bagGroups == false
  end
  relayoutAll()
  for i = 1, 6 do
    local fr = _G["DragonUI_BagsterFrame" .. i]
    if fr then updateRow(fr) end
  end
  print(("|cff9be29bBagster Plus:|r stacks as one icon %s, groups in the bank %s, in the bags %s  (/ebbag stacks, /ebbag bank, /ebbag bags)")
    :format(DB.stacks == false and "off" or "on", DB.bankGroups == false and "off" or "on", DB.bagGroups == false and "off" or "on"))
end
