--[[
	Auc-Util-Ebonhold: the Ebonhold search window. Tick any number of affixes (with a filter box), pick a minimum rank,
	Torment versions and an item level range; the results come grouped by affix (click a group to open it), each
	group showing how many are up and the cheapest, and inside it every matching auction with a Buy button.
	Works on Auctioneer's last scan. Buying goes through Auctioneer's own buy queue (AucAdvanced.Buy.QueueBuy).
	Open it with the "Ebonhold" button on the auction house window or /aucebon.
	License: GNU General Public License, version 2 or later.
--]]
if not AucAdvanced then return end
local E = rawget(_G, "AucEbonhold")
if not E then return end
local Const = AucAdvanced.Const

AucEbonholdWindowDB = AucEbonholdWindowDB or {}
local S                                   -- saved choices
local W, H, ROW_H = 940, 630, 18
local LIST_W = 240
local LROWS = 16                           -- affix rows on the left
local RROWS = 28                           -- result rows on the right

local function db()
  S = AucEbonholdWindowDB
  S.affix = S.affix or {}                 -- [familyId] = true
  S.tier = S.tier or { [0] = true, [1] = true, [2] = true, [3] = true, [4] = true }
  S.rank = S.rank or 1
  S.ilmin, S.ilmax = S.ilmin or 0, S.ilmax or 999
  S.open = S.open or {}
  S.mode = S.mode or "affix"              -- "affix" or "echo": what the list on the left shows
  S.echo = S.echo or {}                   -- [echo spell id] = true
  S.bop = S.bop or {}                     -- [tome item id] = true (binds on pickup) / false: never on the AH
  return S
end
local function picks(d) d = d or db(); return d.mode == "echo" and d.echo or d.affix end

-- Tomes of Echo: tome item id = echo spell id + 100,000 (Ebonhold's echo_tome_tooltip.lua). Only tomes that can
-- be traded are listed: one that binds when picked up never reaches the auction house.
local TOME_OFFSET = 100000
local scanTip = CreateFrame("GameTooltip", "AucEbonholdScanTip", nil, "GameTooltipTemplate")
scanTip:SetOwner(WorldFrame or UIParent, "ANCHOR_NONE")
local function tomeBinds(tomeId)
  local d = db()
  if d.bop[tomeId] ~= nil then return d.bop[tomeId] end
  scanTip:ClearLines()
  scanTip:SetHyperlink("item:" .. tomeId)
  local n = scanTip:NumLines() or 0
  if n == 0 then return nil end                       -- not in the game's cache yet: asked for, known next time
  for i = 2, math.min(n, 5) do
    local l = _G["AucEbonholdScanTipTextLeft" .. i]
    local t = l and l:GetText()
    if t == ITEM_BIND_ON_PICKUP or t == ITEM_SOULBOUND then d.bop[tomeId] = true; return true end
  end
  d.bop[tomeId] = false
  return false
end
local function echoOfItem(id)
  local pdb = rawget(_G, "ProjectEbonhold") and ProjectEbonhold.PerkDatabase
  local e = pdb and id and pdb[id - TOME_OFFSET]
  return (e and e.isTome) and (id - TOME_OFFSET) or nil
end
E.EchoOfItem = echoOfItem
local function echoes()
  local pdb = rawget(_G, "ProjectEbonhold") and ProjectEbonhold.PerkDatabase
  local out = {}
  for sid, e in pairs(pdb or {}) do
    if e.isTome and not e.disabled and tomeBinds(sid + TOME_OFFSET) ~= true then
      out[#out + 1] = { fid = sid, name = (GetSpellInfo(sid)) or (e.comment or ("Echo " .. sid)):gsub(" %- %a+$", "") }
    end
  end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

local function families()
  local pe = rawget(_G, "ProjectEbonhold")
  local d = pe and pe.AffixDatabase
  local out = {}
  for fid, fam in pairs((d and d.families) or {}) do out[#out + 1] = { fid = fid, name = fam.name or ("Affix " .. fid) } end
  table.sort(out, function(a, b) return a.name < b.name end)
  return out
end

local function money(c)
  c = math.floor(c or 0)
  local g, s, cc = math.floor(c / 10000), math.floor(c / 100) % 100, c % 100
  if g > 0 then return ("|cffffd700%d|rg |cffc7c7cf%02d|rs"):format(g, s) end
  if s > 0 then return ("|cffc7c7cf%d|rs |cffeda55f%02d|rc"):format(s, cc) end
  return ("|cffeda55f%d|rc"):format(cc)
end

-- ---------------------------------------------------------------- the search
local results, flat = {}, {}

local MAX_GROUPS = 400

-- How long an auction can still be up. The auction house only tells a time-left band when the item is seen
-- (1: under 30 min, 2: 30 min - 2 h, 3: 2 - 12 h, 4: 12 - 48 h); the scan keeps when it saw it. Past the band's
-- upper end it has surely expired (hidden); past its lower end it may have (marked). Sold ones can't be known
-- until the next scan, but an auction a later full scan didn't find is marked "not found in the last scan".
local MIN_LEFT = { 0, 1800, 7200, 43200 }
local MAX_LEFT = { 1800, 7200, 43200, 172800 }
local FLAG_UNSEEN = 2
local hiddenOld = 0
local function band(it, now)
  local tl, seen = it[Const.TLEFT], it[Const.TIME]
  if not (tl and seen and MAX_LEFT[tl]) then return nil end
  local age = math.max(0, now - seen)
  return MAX_LEFT[tl] - age, MIN_LEFT[tl] - age, age
end
E.TimeBand = band
local function short(sec)
  sec = math.max(0, math.floor(sec))
  if sec >= 3600 then return ("%dh%02dm"):format(math.floor(sec / 3600), math.floor(sec % 3600 / 60)) end
  return ("%dm"):format(math.max(1, math.floor(sec / 60)))
end

-- auctions known to be gone: bought here, or "no longer exists" when Buy looked for them. Kept until the next full
-- scan; their prices stay in the price history.
local gone = {}
local function goneKey(link, seller, count, buyout)
  return tostring(link) .. "|" .. tostring(seller) .. "|" .. tostring(count) .. "|" .. tostring(buyout)
end
function E.MarkGone(link, seller, count, buyout) gone[goneKey(link, seller, tonumber(count) or count, tonumber(buyout) or buyout)] = true end
function E.ClearGone() gone = {} end

local function search()
  local d = db()
  results = {}
  hiddenOld = 0
  local now = time()
  local echoMode = d.mode == "echo"
  local byAffix = not echoMode and next(d.affix) ~= nil
  local anyEcho = echoMode and next(d.echo) ~= nil
  local needle = (d.name or ""):lower()
  local n = AucAdvanced.Scan.GetImageSize and AucAdvanced.Scan.GetImageSize() or 0
  local groups = {}
  for i = 1, n do
    local it = AucAdvanced.Scan.GetImageItem(i)
    local maxLeft, minLeft, age
    if it then maxLeft, minLeft, age = band(it, now) end
    local unseen = it and math.floor((it[Const.FLAG] or 0) / FLAG_UNSEEN) % 2 == 1
    if it and maxLeft and maxLeft <= 0 then
      hiddenOld = hiddenOld + 1                      -- its time ran out since it was seen
    elseif it and gone[goneKey(it[Const.LINK], it[Const.SELLER], it[Const.COUNT], it[Const.BUYOUT])] then
      hiddenOld = hiddenOld + 1                      -- bought (by you), or the auction house said it is gone
    elseif it and (it[Const.BUYOUT] or 0) > 0 then
      local suffix = it[Const.SUFFIX] or 0
      local id = it[Const.ITEMID] or 0
      local tier = math.floor(id / 1000000)
      local il = it[Const.ILEVEL] or 0
      local iname = it[Const.NAME] or ""
      local ok, echoId
      if echoMode then
        -- Tomes of Echo: every tome, or the ticked echoes (tier, rank and item level don't apply)
        echoId = echoOfItem(id)
        ok = echoId and (not anyEcho or d.echo[echoId]) and (needle == "" or iname:lower():find(needle, 1, true))
      else
        ok = d.tier[tier] and il >= d.ilmin and il <= d.ilmax and (needle == "" or iname:lower():find(needle, 1, true))
      end
      local name, rank, fid, roman
      if ok and suffix ~= 0 and not echoMode then name, rank, fid, roman = E.AffixInfo(suffix) end
      if ok and byAffix then ok = fid and d.affix[fid] and (rank or 0) >= d.rank end
      if ok then
        local key, label
        if echoMode then
          key, label = "e" .. echoId, it[Const.LINK] or iname
        elseif byAffix then
          key, label = "a" .. fid .. ":" .. rank, ("|cffa070ff%s %s|r"):format(name, roman)
        else
          -- one group per item version: the item, its Torment version and its affix (Auctionator-style rows)
          key = "i" .. id .. ":" .. suffix
          label = ("%s%s%s"):format(it[Const.LINK] or iname, tier > 0 and (" |cffff8c4d" .. E.TIER[tier] .. "|r") or "",
            name and (" |cffa070ff" .. name .. " " .. roman .. "|r") or (suffix ~= 0 and (" |cff888888affix " .. suffix .. "|r") or ""))
        end
        local g = groups[key]
        if not g and #results < MAX_GROUPS then
          g = { key = key, label = label, rank = rank or 0, list = {}, low = nil, sort = byAffix and label or iname }
          groups[key] = g
          results[#results + 1] = g
        end
        if g then
          local per = it[Const.BUYOUT] / math.max(1, it[Const.COUNT] or 1)
          g.list[#g.list + 1] = { link = it[Const.LINK], name = iname, tier = tier, il = il, count = it[Const.COUNT] or 1,
                                  buyout = it[Const.BUYOUT], minbid = it[Const.MINBID] or 0, seller = it[Const.SELLER], per = per,
                                  affix = name and (name .. " " .. roman) or nil,
                                  maxLeft = maxLeft, minLeft = minLeft, age = age, unseen = unseen }
          if not g.low or per < g.low then g.low = per end
        end
      end
    end
  end
  for _, g in ipairs(results) do table.sort(g.list, function(a, b) return a.per < b.per end) end
  table.sort(results, function(a, b)
    if a.sort == b.sort then if a.rank ~= b.rank then return a.rank > b.rank end return (a.low or 0) < (b.low or 0) end
    return a.sort < b.sort
  end)
end

local function flatten()
  flat = {}
  for _, g in ipairs(results) do
    flat[#flat + 1] = { group = g }
    if db().open[g.key] then for _, a in ipairs(g.list) do flat[#flat + 1] = { auction = a, group = g } end end
  end
end

-- ---------------------------------------------------------------- the window
local f = CreateFrame("Frame", "AucEbonholdWindow", UIParent)
f:SetSize(W, H)
f:SetPoint("CENTER")
f:SetFrameStrata("HIGH")                   -- under Auctioneer's buy prompt and the game's pop-ups (DIALOG)
f:SetBackdrop({ bgFile = "Interface\\DialogFrame\\UI-DialogBox-Background-Dark", edgeFile = "Interface\\DialogFrame\\UI-DialogBox-Border",
  tile = true, tileSize = 32, edgeSize = 32, insets = { left = 11, right = 12, top = 12, bottom = 11 } })
f:EnableMouse(true); f:SetMovable(true); f:RegisterForDrag("LeftButton")
f:SetClampedToScreen(true)
f:SetScript("OnDragStart", f.StartMoving)
f:SetScript("OnDragStop", function(self)
  self:StopMovingOrSizing()
  local p, _, rp, x, y = self:GetPoint(1)
  db().pos = { p, rp, x, y }                 -- where you put it is where it opens next time
end)
-- first time: next to the auction house window, so the two don't cover each other
local function place()
  local d = db()
  f:ClearAllPoints()
  if d.pos then f:SetPoint(d.pos[1], UIParent, d.pos[2], d.pos[3], d.pos[4])
  elseif AuctionFrame and AuctionFrame:IsVisible() then f:SetPoint("TOPLEFT", AuctionFrame, "TOPRIGHT", 4, 0)
  else f:SetPoint("CENTER") end
end
f:Hide()
tinsert(UISpecialFrames, "AucEbonholdWindow")
local title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
title:SetPoint("TOP", 0, -16); title:SetText("Ebonhold search - names, affixes, Torment versions, item levels")
local close = CreateFrame("Button", nil, f, "UIPanelCloseButton"); close:SetPoint("TOPRIGHT", -4, -4)
local status = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
status:SetPoint("BOTTOMLEFT", 20, 18); status:SetPoint("BOTTOMRIGHT", -20, 18); status:SetJustifyH("LEFT"); status:SetHeight(14)

-- left: affix checklist
local filter = CreateFrame("EditBox", "AucEbonholdFilter", f, "InputBoxTemplate")
filter:SetSize(LIST_W - 70, 20); filter:SetPoint("TOPLEFT", 24, -40); filter:SetAutoFocus(false)
local filterLabel = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
filterLabel:SetPoint("LEFT", filter, "LEFT", 4, 0); filterLabel:SetText("filter affixes")
local allBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate"); allBtn:SetSize(56, 20); allBtn:SetPoint("LEFT", filter, "RIGHT", 6, 0); allBtn:SetText("None")
local checks, fams, shown = {}, {}, {}
local listScroll = CreateFrame("ScrollFrame", "AucEbonholdAffixScroll", f, "FauxScrollFrameTemplate")
listScroll:SetPoint("TOPLEFT", 16, -66); listScroll:SetSize(LIST_W - 10, LROWS * ROW_H)
local ticked = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
ticked:SetPoint("TOPLEFT", 22, -66 - LROWS * ROW_H - 4); ticked:SetWidth(LIST_W - 10); ticked:SetJustifyH("LEFT")
local later                                -- re-runs the search a moment after a change (set further down)
local function refreshList()
  local d = db()
  local q = (filter:GetText() or ""):lower()
  shown = {}
  for _, fam in ipairs(fams) do if q == "" or fam.name:lower():find(q, 1, true) then shown[#shown + 1] = fam end end
  FauxScrollFrame_Update(listScroll, #shown, LROWS, ROW_H)
  local off = FauxScrollFrame_GetOffset(listScroll)
  for i = 1, LROWS do
    local cb, fam = checks[i], shown[off + i]
    if fam then
      cb.fid = fam.fid
      _G[cb:GetName() .. "Text"]:SetText(fam.name)
      cb:SetChecked(picks(d)[fam.fid] and 1 or nil)
      cb:Show()
    else cb:Hide() end
  end
  local n = 0; for _ in pairs(picks(d)) do n = n + 1 end
  local echo = d.mode == "echo"
  if (filter:GetText() or "") == "" and not filter:HasFocus() then filterLabel:Show() else filterLabel:Hide() end
  filterLabel:SetText(echo and "filter echoes" or "filter affixes")
  allBtn:SetText(n > 0 and "None" or "All")
  if echo then
    ticked:SetText(n == 0 and "No echo ticked: every Tome of Echo" or ("%d echo%s ticked"):format(n, n == 1 and "" or "es"))
  else
    ticked:SetText(n == 0 and "No affix ticked: every item" or ("%d affix%s ticked"):format(n, n == 1 and "" or "es"))
  end
end
for i = 1, LROWS do
  local cb = CreateFrame("CheckButton", "AucEbonholdAffixCheck" .. i, f, "UICheckButtonTemplate")
  cb:SetSize(20, 20)
  cb:SetPoint("TOPLEFT", 22, -66 - (i - 1) * ROW_H)
  _G[cb:GetName() .. "Text"]:SetFontObject(GameFontHighlightSmall)
  cb:SetScript("OnClick", function(self) picks()[self.fid] = self:GetChecked() and true or nil; refreshList(); if later then later() end end)
  checks[i] = cb
end
listScroll:SetScript("OnVerticalScroll", function(self, off) FauxScrollFrame_OnVerticalScroll(self, off, ROW_H, refreshList) end)
filter:SetScript("OnTextChanged", refreshList)
filter:SetScript("OnEditFocusGained", refreshList); filter:SetScript("OnEditFocusLost", refreshList)
filter:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
allBtn:SetScript("OnClick", function()
  local d = db()
  local t = picks(d)
  if next(t) then for k in pairs(t) do t[k] = nil end else for _, fam in ipairs(shown) do t[fam.fid] = true end end
  refreshList(); if later then later() end
end)
local hint = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
hint:SetPoint("TOPLEFT", 22, -66 - LROWS * ROW_H - 20); hint:SetWidth(LIST_W - 10); hint:SetJustifyH("LEFT")
local function setHint()
  hint:SetText(db().mode == "echo" and "Tomes that bind on pickup never reach the auction house: they are not listed."
    or "Ticked affixes: results grouped by affix. None: grouped by item.")
end
-- top left: what the list shows, affixes or Tomes of Echo
local modeBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
modeBtn:SetSize(120, 20); modeBtn:SetPoint("TOPLEFT", 18, -12)
local applyMode                              -- set further down (it needs the controls below)

-- under the list: rank, Torment, item level
local y0 = -66 - LROWS * ROW_H - 52
local rank = CreateFrame("Slider", "AucEbonholdRank", f, "OptionsSliderTemplate")
rank:SetPoint("TOPLEFT", 26, y0 - 14); rank:SetWidth(LIST_W - 30); rank:SetMinMaxValues(1, 5); rank:SetValueStep(1)
_G[rank:GetName() .. "Low"]:SetText("I"); _G[rank:GetName() .. "High"]:SetText("V")
rank:SetScript("OnValueChanged", function(self, v) v = math.floor(v + 0.5); local ch = db().rank ~= v; db().rank = v; _G[self:GetName() .. "Text"]:SetText("Affix from rank " .. ({ "I", "II", "III", "IV", "V" })[v]); if ch and later then later() end end)
local tierChecks = {}
local TIERS = { { 0, "Plain" }, { 1, "T I-III" }, { 2, "T IV-VII" }, { 3, "T VIII-IX" }, { 4, "T X+" } }
for i, t in ipairs(TIERS) do
  local cb = CreateFrame("CheckButton", "AucEbonholdTier" .. i, f, "UICheckButtonTemplate")
  cb:SetSize(20, 20)
  cb:SetPoint("TOPLEFT", 20 + ((i - 1) % 3) * 72, y0 - 44 - math.floor((i - 1) / 3) * 22)
  _G[cb:GetName() .. "Text"]:SetFontObject(GameFontHighlightSmall); _G[cb:GetName() .. "Text"]:SetText(t[2])
  cb:SetScript("OnClick", function(self) db().tier[t[1]] = self:GetChecked() and true or nil; if later then later() end end)
  tierChecks[i] = cb
end
local function numBox(name, x, y, label, key)
  local b = CreateFrame("EditBox", name, f, "InputBoxTemplate")
  b:SetSize(40, 20); b:SetPoint("TOPLEFT", x, y); b:SetAutoFocus(false); b:SetNumeric(true); b:SetMaxLetters(3)
  local l = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); l:SetPoint("RIGHT", b, "LEFT", -6, 0); l:SetText(label)
  b.label = l
  b:SetScript("OnTextChanged", function(self) db()[key] = tonumber(self:GetText()) or (key == "ilmax" and 999 or 0); if later then later() end end)
  b:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  return b
end
local ilmin = numBox("AucEbonholdIlMin", 84, y0 - 98, "Item level", "ilmin")
local ilmax = numBox("AucEbonholdIlMax", 150, y0 - 98, "to", "ilmax")
local go = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
go:SetSize(110, 22); go:SetPoint("TOPLEFT", 22, y0 - 128); go:SetText("Search again")

-- right, top: name, live search, saved searches
local nameBox = CreateFrame("EditBox", "AucEbonholdName", f, "InputBoxTemplate")
nameBox:SetSize(200, 20); nameBox:SetPoint("TOPLEFT", LIST_W + 90, -38); nameBox:SetAutoFocus(false)
local nameLabel = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
nameLabel:SetPoint("RIGHT", nameBox, "LEFT", -8, 0); nameLabel:SetText("Name")
nameBox:SetScript("OnTextChanged", function(self) db().name = self:GetText(); if later then later() end end)
nameBox:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
local liveBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
liveBtn:SetSize(90, 22); liveBtn:SetPoint("LEFT", nameBox, "RIGHT", 6, 0); liveBtn:SetText("Search AH")
local savedBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
savedBtn:SetSize(70, 22); savedBtn:SetPoint("LEFT", liveBtn, "RIGHT", 4, 0); savedBtn:SetText("Saved")
local saveBtn = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
saveBtn:SetSize(50, 22); saveBtn:SetPoint("LEFT", savedBtn, "RIGHT", 4, 0); saveBtn:SetText("Save")

-- right: grouped results
local rows = {}
local lookupName                           -- asks the auction house for one name (set further down)
local resScroll = CreateFrame("ScrollFrame", "AucEbonholdResultScroll", f, "FauxScrollFrameTemplate")
resScroll:SetPoint("TOPLEFT", LIST_W + 44, -66); resScroll:SetSize(W - LIST_W - 88, RROWS * ROW_H)   -- clear of the affix list's scroll bar
local function refreshResults()
  flatten()
  FauxScrollFrame_Update(resScroll, #flat, RROWS, ROW_H)
  local off = FauxScrollFrame_GetOffset(resScroll)
  for i = 1, RROWS do
    local r, e = rows[i], flat[off + i]
    if e then
      r.e = e
      if e.auction then
        local a = e.auction
        -- how fresh it is: green = still up (unless sold), yellow = may have expired, grey = not found in the last scan
        local fresh = ""
        if a.unseen then fresh = " |cff888888(not found in the last scan)|r"
        elseif a.maxLeft then
          fresh = (a.minLeft or 0) > 0 and (" |cff59d973%s+ left|r"):format(short(a.minLeft))
            or (" |cffffd24dup to %s left|r"):format(short(a.maxLeft))
        end
        r.left:SetText(("    %s%s |cff888888ilvl %d|r%s"):format(a.link or a.name or "?", a.tier > 0 and (" |cffff8c4d" .. E.TIER[a.tier] .. "|r") or "", a.il, fresh))
        r.right:SetText(("%s%s"):format(a.count > 1 and (a.count .. " x ") or "", money(a.per)))
        r.buy:Show()
      else
        local g = e.group
        r.left:SetText(("%s %s |cff888888(%d up)|r"):format(db().open[g.key] and "-" or "+", g.label, #g.list))
        r.right:SetText("from " .. money(g.low))
        r.buy:Hide()
      end
      r:Show()
    else r:Hide() end
  end
end
for i = 1, RROWS do
  local r = CreateFrame("Button", nil, f)
  r:SetSize(W - LIST_W - 88, ROW_H)
  r:SetPoint("TOPLEFT", LIST_W + 46, -66 - (i - 1) * ROW_H)
  r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
  r.left = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); r.left:SetPoint("LEFT", 2, 0); r.left:SetWidth(W - LIST_W - 254); r.left:SetHeight(ROW_H); r.left:SetJustifyH("LEFT")  -- one line: a long name is cut, not wrapped
  r.right = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall"); r.right:SetPoint("RIGHT", -60, 0)
  r.buy = CreateFrame("Button", nil, r, "UIPanelButtonTemplate"); r.buy:SetSize(50, 16); r.buy:SetPoint("RIGHT", -2, 0); r.buy:SetText("Buy")
  r.buy:SetScript("OnClick", function()
    local a = r.e and r.e.auction
    if a and AucAdvanced.Buy and AucAdvanced.Buy.QueueBuy then
      AucAdvanced.Buy.QueueBuy(a.link, a.seller, a.count, a.minbid, a.buyout, a.buyout, "Ebonhold search")
    end
  end)
  r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  r:SetScript("OnClick", function(self, button)
    local e = self.e
    if button == "RightButton" and e and e.auction then
      if lookupName then lookupName(e.auction.name) end      -- is it still up? ask the auction house again
    elseif e and not e.auction then db().open[e.group.key] = not db().open[e.group.key] or nil; refreshResults() end
  end)
  r:SetScript("OnEnter", function(self)
    local a = self.e and self.e.auction
    if a and a.link then
      -- the item's own tooltip, beside the window (a row is as wide as the window: anchoring to it put the tooltip
      -- far right while Auctioneer's price lines and the sell price were drawn back over the window). Nothing is
      -- added to it: how long the auction can still be up is on the row itself.
      GameTooltip:SetOwner(self, "ANCHOR_NONE")
      GameTooltip:ClearAllPoints()
      GameTooltip:SetPoint("TOPLEFT", f, "TOPRIGHT", 2, 0)
      GameTooltip:SetHyperlink(a.link)
      GameTooltip:Show()
    end
  end)
  r:SetScript("OnLeave", function()
    if GameTooltip_ClearMoney then GameTooltip_ClearMoney(GameTooltip) end
    GameTooltip:Hide()
  end)
  rows[i] = r
end
resScroll:SetScript("OnVerticalScroll", function(self, off) FauxScrollFrame_OnVerticalScroll(self, off, ROW_H, refreshResults) end)

local pendingLive = false
local function run()
  pendingLive = false
  search()
  local n = 0
  for _, g in ipairs(results) do n = n + #g.list end
  local size = AucAdvanced.Scan.GetImageSize and AucAdvanced.Scan.GetImageSize() or 0
  status:SetText(size == 0 and "No scan yet - type a name and press Search AH, or run a full scan in Auctioneer."
    or ("%d auctions in %d groups%s, from %d scanned auctions%s. Click a group to open it; right-click an auction to look it up again."):format(n, #results,
       #results >= MAX_GROUPS and " (first " .. MAX_GROUPS .. ")" or "", size,
       hiddenOld > 0 and (" (%d hidden: expired since they were seen)"):format(hiddenOld) or ""))
  refreshResults()
end
go:SetScript("OnClick", run)

-- any change in the filters searches again a moment later (typing doesn't search on every letter)
local timer = CreateFrame("Frame", nil, f)
timer:Hide()
timer:SetScript("OnUpdate", function(self, el)
  self.t = (self.t or 0) - el
  if self.t <= 0 then self:Hide(); if f:IsShown() then run() end end
end)
later = function() timer.t = 0.35; timer:Show() end

-- live search: Auctioneer asks the auction house for this name now; the results come in when its scan ends
liveBtn:SetScript("OnClick", function()
  local name = db().name or ""
  if not (AuctionFrame and AuctionFrame:IsVisible()) then status:SetText("Open the auction house first."); return end
  if name == "" then status:SetText("Type a name first (part of it is enough)."); return end
  pendingLive = true
  status:SetText("Asking the auction house for \"" .. name .. "\" ...")
  AucAdvanced.Scan.StartScan(name)
end)
lookupName = function(name)
  if not (AuctionFrame and AuctionFrame:IsVisible()) then status:SetText("Open the auction house first, to look it up again."); return end
  if not name or name == "" then return end
  pendingLive = true
  status:SetText("Looking up \"" .. name .. "\" again ...")
  AucAdvanced.Scan.StartScan(name)
end
-- every scan that ends (a full scan, a name lookup, or the search Auctioneer's Buy makes first, which drops an
-- auction that no longer exists) brings the results up to date, as does a purchase
function E.OnScanFinish()
  if f:IsShown() then run() end
end
nameBox:SetScript("OnEnterPressed", function(self) self:ClearFocus(); liveBtn:Click() end)

-- saved searches: everything set in the window, under a name
local function current()
  local d = db()
  local aff = {}
  for k in pairs(d.affix) do aff[#aff + 1] = k end
  local tiers = {}
  for k in pairs(d.tier) do tiers[#tiers + 1] = k end
  local ech = {}
  for k in pairs(d.echo) do ech[#ech + 1] = k end
  return { name = d.name or "", affix = aff, rank = d.rank, tier = tiers, ilmin = d.ilmin, ilmax = d.ilmax,
           mode = d.mode, echo = ech }
end
local function apply(sv)
  local d = db()
  d.name, d.rank, d.ilmin, d.ilmax = sv.name or "", sv.rank or 1, sv.ilmin or 0, sv.ilmax or 999
  d.affix, d.tier, d.echo, d.mode = {}, {}, {}, sv.mode or "affix"
  for _, k in ipairs(sv.affix or {}) do d.affix[k] = true end
  for _, k in ipairs(sv.echo or {}) do d.echo[k] = true end
  for _, k in ipairs(sv.tier or {}) do d.tier[k] = true end
  f:Hide(); f:Show()
end
StaticPopupDialogs["AUCEBONHOLD_SAVE"] = {
  text = "Name for this search:", button1 = SAVE or "Save", button2 = CANCEL, hasEditBox = 1, maxLetters = 40,
  timeout = 0, whileDead = 1, hideOnEscape = 1,
  OnAccept = function(self)
    local t = (self.editBox or _G[self:GetName() .. "EditBox"]):GetText()
    if t and t ~= "" then
      local d = db(); d.saved = d.saved or {}
      d.saved[t] = current()
    end
  end,
}
saveBtn:SetScript("OnClick", function() StaticPopup_Show("AUCEBONHOLD_SAVE") end)
local savedMenu = CreateFrame("Frame", "AucEbonholdSavedMenu", f, "UIDropDownMenuTemplate")
savedBtn:SetScript("OnClick", function(self)
  local d = db(); d.saved = d.saved or {}
  local names = {}
  for k in pairs(d.saved) do names[#names + 1] = k end
  table.sort(names)
  local menu = { { text = "Saved searches (Shift-click deletes)", isTitle = true, notCheckable = true } }
  for _, k in ipairs(names) do
    menu[#menu + 1] = { text = k, notCheckable = true, func = function()
      if IsShiftKeyDown() then d.saved[k] = nil else apply(d.saved[k]) end
    end }
  end
  if #names == 0 then menu[#menu + 1] = { text = "None yet - set a search, then Save", notCheckable = true, disabled = true } end
  EasyMenu(menu, savedMenu, self, 0, 0, "MENU")
  -- a click anywhere outside the little menu closes it (the game's menus only close with Esc or a choice)
  if not savedMenu.catcher then
    local c = CreateFrame("Button", nil, UIParent)
    c:SetAllPoints(UIParent)
    c:SetFrameStrata("FULLSCREEN")                 -- under the menu (FULLSCREEN_DIALOG), over everything else
    c:RegisterForClicks("LeftButtonDown", "RightButtonDown")
    c:SetScript("OnClick", function(self) self:Hide(); CloseDropDownMenus() end)
    c:Hide()
    if DropDownList1 then DropDownList1:HookScript("OnHide", function() c:Hide() end) end
    savedMenu.catcher = c
  end
  savedMenu.catcher:Show()
end)

-- affixes or echoes: the list, its hint, and the controls that only mean something for gear
applyMode = function()
  local d = db()
  local echo = d.mode == "echo"
  fams = echo and echoes() or families()
  modeBtn:SetText(echo and "Showing: Echoes" or "Showing: Affixes")
  setHint()
  local gear = { rank, ilmin, ilmax, ilmin.label, ilmax.label }
  for _, cb in ipairs(tierChecks) do gear[#gear + 1] = cb end
  for _, w in ipairs(gear) do if echo then w:Hide() else w:Show() end end
  refreshList()
end
modeBtn:SetScript("OnClick", function()
  local d = db()
  d.mode = d.mode == "echo" and "affix" or "echo"
  FauxScrollFrame_SetOffset(listScroll, 0)
  applyMode()
  run()
end)
modeBtn:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_TOPLEFT")
  GameTooltip:SetText("Switch the list", 1, 1, 1)
  GameTooltip:AddLine("Affixes: gear by affix, rank, Torment version and item level.", 0.8, 0.8, 0.8, true)
  GameTooltip:AddLine("Echoes: Tomes of Echo on the auction house (the ones that can be traded).", 0.8, 0.8, 0.8, true)
  GameTooltip:Show()
end)
modeBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)

f:SetScript("OnShow", function()
  local d = db()
  place()
  applyMode()
  rank:SetValue(d.rank)
  for i, t in ipairs(TIERS) do tierChecks[i]:SetChecked(d.tier[t[1]] and 1 or nil) end
  ilmin:SetText(tostring(d.ilmin)); ilmax:SetText(tostring(d.ilmax))
  nameBox:SetText(d.name or "")
  refreshList()
  run()
end)

function E.SearchResults() return results end
function E.ToggleWindow() if f:IsShown() then f:Hide() else f:Show() end end

-- a button on the auction house window
local hooked = false
local function addButton()
  if hooked or not AuctionFrame then return end
  hooked = true
  local b = CreateFrame("Button", "AucEbonholdAHButton", AuctionFrame, "UIPanelButtonTemplate")
  b:SetSize(80, 20); b:SetPoint("TOPRIGHT", AuctionFrame, "TOPRIGHT", -60, -14); b:SetText("Ebonhold")
  b:SetScript("OnClick", E.ToggleWindow)
end
local ev = CreateFrame("Frame")
ev:RegisterEvent("AUCTION_HOUSE_SHOW")
ev:RegisterEvent("AUCTION_HOUSE_CLOSED")
ev:SetScript("OnEvent", function(_, event)
  if event == "AUCTION_HOUSE_CLOSED" then
    if f:IsShown() then f:Hide() end           -- the search window closes with the auction house
  else
    addButton()
  end
end)

SLASH_AUCEBONHOLD1 = "/aucebon"
SlashCmdList["AUCEBONHOLD"] = function() E.ToggleWindow() end
