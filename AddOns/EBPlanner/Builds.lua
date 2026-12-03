-- Ebonhold Planner: build codes. Ebonhold DB gives each build as a code you paste here (EBB1); the game gives
-- back what you wear as a "finished build" code (EBG1) for Ebonhold DB. Nothing is written into the game folder.
--
-- EBB1:<CLASS>:<build name>:<slots>:<glyphs>:<echoes>:<talents>
--   slots  "," between slots; per slot "." between: invSlot.itemId.tier.quality.itemName.source.affix.affixKey.
--          enchantId.enchantName.gems.flags   gems = "-" between gem item ids, "t" after a Tormented one;
--          flags "e" = engraved prismatic socket
--   glyphs "-" between glyph names;  echoes "-" between spellId_quality_stacks
-- EBG1:<CLASS>:<level>:<slots>
--   per slot "." between: invSlot.itemId.enchantId.affixEnchantId.affixKey.affixRank.gems  (gems "-", item ids, 0 = empty)
-- Text fields are percent-encoded (%XX for anything but letters, digits, space and ' ! ( ) & + /), so the
-- separators never show up inside them. Item ids include Ebonhold's Torment versions (tier * 1,000,000 + id).
local ADDON, ns = ...

local function enc(s)
  return (tostring(s or ""):gsub("[^%w %'!%(%)&%+/]", function(c) return ("%%%02X"):format(c:byte()) end))
end
local function dec(s) return (tostring(s or ""):gsub("%%(%x%x)", function(h) return string.char(tonumber(h, 16)) end)) end
ns.Enc, ns.Dec = enc, dec

local function split(s, sep)
  local out = {}
  if s == nil or s == "" then return out end
  for part in (s .. sep):gmatch("(.-)" .. sep:gsub("%p", "%%%0")) do out[#out + 1] = part end
  return out
end

local function num(s) return tonumber(s) or 0 end

-- ---------------------------------------------------------------- EBB1 in
function ns.DecodeBuild(code)
  code = tostring(code or ""):gsub("^%s+", ""):gsub("%s+$", ""):gsub("[\r\n]", "")
  local f = split(code, ":")
  if f[1] ~= "EBB1" or #f < 4 then return nil, "That isn't a build code from Ebonhold DB (it starts with EBB1:)." end
  local b = { class = f[2], name = dec(f[3]), slots = {}, glyphs = {}, echoes = {}, tg = dec(f[7] or "") }
  if b.name == "" then b.name = "Build" end
  for _, entry in ipairs(split(f[4], ",")) do
    local p = split(entry, ".")
    local inv = tonumber(p[1])
    if inv and inv >= 1 and inv <= 19 and num(p[2]) > 0 then
      local s = { id = num(p[2]), tier = num(p[3]), q = tonumber(p[4]) or 4, name = dec(p[5]), src = dec(p[6]),
                  affix = dec(p[7]), affixKey = dec(p[8]) }
      if num(p[9]) > 0 or (p[10] or "") ~= "" then s.enchant = { id = num(p[9]), name = dec(p[10]) } end
      for _, g in ipairs(split(p[11] or "", "-")) do
        local id, t = g:match("^(%d+)(t?)$")
        if id then
          s.gems = s.gems or {}
          s.gems[#s.gems + 1] = { id = tonumber(id), t = t == "t" and 1 or 0 }
        end
      end
      if (p[12] or ""):find("e", 1, true) then s.engraved = true end
      b.slots[inv] = s
    end
  end
  for _, g in ipairs(split(f[5] or "", "-")) do if g ~= "" then b.glyphs[#b.glyphs + 1] = dec(g) end end
  for _, e in ipairs(split(f[6] or "", "-")) do
    local id, q, n = e:match("^(%d+)_(%d*)_(%d*)$")
    if id then b.echoes[#b.echoes + 1] = { id = tonumber(id), q = tonumber(q) or 3, stacks = math.max(1, tonumber(n) or 1) } end
  end
  if not next(b.slots) and #b.echoes == 0 then return nil, "The code has no items and no Echoes." end
  return b
end

-- ---------------------------------------------------------------- the builds of each character
local function charData(key)
  local c = ns.db.chars[key or ns.charKey] or {}
  ns.db.chars[key or ns.charKey] = c
  c.builds = c.builds or {}
  return c
end

function ns.MyBuilds(key) return charData(key).builds end

-- a build with the same name replaces the old one
function ns.AddBuild(b)
  local list = ns.MyBuilds()
  b.added = date("%Y-%m-%d %H:%M")
  for i, old in ipairs(list) do
    if old.name == b.name then list[i] = b; ns.planIdx = i; ns.plannedIdx = nil; return i, true end
  end
  list[#list + 1] = b
  ns.planIdx, ns.plannedIdx = #list, nil
  return #list, false
end

function ns.RemoveBuild(i)
  table.remove(ns.MyBuilds(), i)
  ns.planIdx, ns.plannedIdx = 1, nil
end

local function base(id) id = tonumber(id) or 0; return id >= 1000000 and id % 1000000 or id end

-- item (any Torment version) -> { "Name: build", ... } over every character's builds
function ns.Planned(id)
  if not ns.plannedIdx then
    local idx = {}
    for key, c in pairs(ns.db.chars or {}) do
      for _, b in ipairs(c.builds or {}) do
        for _, s in pairs(b.slots or {}) do
          local t = idx[base(s.id)] or {}
          idx[base(s.id)] = t
          t[#t + 1] = (key:match("^(.-) %- ") or key) .. ": " .. b.name
        end
      end
    end
    ns.plannedIdx = idx
  end
  return ns.plannedIdx[base(id)]
end

-- ---------------------------------------------------------------- EBG1 out: what you wear now
local function affixMap()
  local pe = rawget(_G, "ProjectEbonhold")
  local fams = pe and pe.AffixDatabase and pe.AffixDatabase.families
  local m = {}
  for _, fam in pairs(type(fams) == "table" and fams or {}) do
    if type(fam) == "table" and type(fam.ranks) == "table" then
      for r, e in pairs(fam.ranks) do
        if type(e) == "table" and tonumber(e.enchantId) then m[tonumber(e.enchantId)] = { fam.key or "", r } end
      end
    end
  end
  return m
end

function ns.EncodeWorn()
  local amap = affixMap()
  local parts = {}
  for slot = 1, 19 do
    local link = GetInventoryItemLink("player", slot)
    local istr = link and link:match("item:([%-%d:]+)")
    if istr then
      local f = split(istr, ":")
      local id, ench = num(f[1]), num(f[2])
      local aEnch, aKey, aRank = 0, "", 0
      for i = 3, 9 do
        local v = tonumber(f[i])
        if v and amap[v] then aEnch, aKey, aRank = v, amap[v][1], amap[v][2] break end
      end
      local gems = {}
      for i = 1, 3 do
        local _, glink = GetItemGem(link, i)
        gems[i] = tostring(tonumber(tostring(glink or ""):match("item:(%d+)")) or 0)
      end
      parts[#parts + 1] = table.concat({ slot, id, ench, aEnch, enc(aKey), aRank, table.concat(gems, "-") }, ".")
    end
  end
  local _, class = UnitClass("player")
  return ("EBG1:%s:%d:%s"):format(class or "", UnitLevel("player") or 0, table.concat(parts, ","))
end

-- ---------------------------------------------------------------- the code box (paste in / copy out)
local box
local function codeBox()
  if box then return box end
  local C = ns.C
  local f = CreateFrame("Frame", "EBPlannerCodeBox", UIParent)
  ns.Size(f, 460, 230)
  f:SetPoint("CENTER")
  f:SetFrameStrata("DIALOG")
  f:EnableMouse(true)
  f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1 })
  f:SetBackdropColor(unpack(C.bg)); f:SetBackdropBorderColor(unpack(C.accent))
  tinsert(UISpecialFrames, "EBPlannerCodeBox")
  f.title = ns.Text(f, 13, C.accent); f.title:SetPoint("TOPLEFT", 10, -10)
  f.note = ns.Text(f, 11, C.muted); f.note:SetPoint("TOPLEFT", 10, -30); f.note:SetPoint("RIGHT", -10, 0)
  local sf = CreateFrame("ScrollFrame", "EBPlannerCodeScroll", f, "UIPanelScrollFrameTemplate")
  sf:SetPoint("TOPLEFT", 10, -50); sf:SetPoint("BOTTOMRIGHT", -30, 40)
  local eb = CreateFrame("EditBox", nil, sf)
  eb:SetMultiLine(true); eb:SetMaxLetters(0); eb:SetAutoFocus(false)
  eb:SetFontObject(ChatFontNormal); eb:SetWidth(410)
  eb:SetScript("OnEscapePressed", function() f:Hide() end)
  sf:SetScrollChild(eb)
  sf:EnableMouse(true)
  sf:SetScript("OnMouseDown", function() eb:SetFocus() end)
  f.edit = eb
  f.ok = ns.Button(f, "Import", 90, 22); f.ok:SetPoint("BOTTOMRIGHT", -10, 10)
  f.cancel = ns.Button(f, "Close", 70, 22); f.cancel:SetPoint("RIGHT", f.ok, "LEFT", -6, 0)
  f.cancel:SetScript("OnClick", function() f:Hide() end)
  f.msg = ns.Text(f, 11, C.bad); f.msg:SetPoint("BOTTOMLEFT", 10, 14); f.msg:SetPoint("RIGHT", f.cancel, "LEFT", -6, 0)
  box = f
  return f
end

-- paste a code: onAccept(text) returns nil to close, or an error text to show
function ns.AskCode(title, note, onAccept)
  local f = codeBox()
  f.title:SetText(title); f.note:SetText(note or ""); f.msg:SetText("")
  f.edit:SetScript("OnTextChanged", nil)
  f.edit:SetText("")
  f.ok:Show()
  f.ok:SetScript("OnClick", function()
    local err = onAccept(f.edit:GetText() or "")
    if err then f.msg:SetText(err) else f:Hide() end
  end)
  f:Show(); f.edit:SetFocus()
end

-- show a code to copy (selected, Ctrl+C)
function ns.ShowCode(title, note, code)
  local f = codeBox()
  f.title:SetText(title); f.note:SetText(note or ""); f.msg:SetText("")
  f.ok:Hide()
  f.edit:SetText(code)
  f.edit:SetScript("OnTextChanged", function(self, user) if user then self:SetText(code); self:HighlightText() end end)
  f:Show(); f.edit:SetFocus(); f.edit:HighlightText()
end

function ns.ImportBuild()
  ns.AskCode("Import a build", "Paste the build code from Ebonhold DB's planner (Copy for the game), then Import.",
    function(text)
      local b, err = ns.DecodeBuild(text)
      if not b then return err end
      local _, class = UnitClass("player")
      if b.class ~= "" and class and b.class ~= class then
        return ("That build is for a %s - you are a %s. Import it on that character."):format(b.class:lower(), class:lower())
      end
      local _, replaced = ns.AddBuild(b)
      print(("|cffa070ffEbonhold Planner:|r %s '%s'."):format(replaced and "Updated" or "Imported", b.name))
      if ns.Render and ns.frame and ns.frame:IsShown() then ns.Render() end
    end)
end

function ns.ExportWorn()
  ns.ShowCode("Finished build", "Ctrl+C, then paste it in Ebonhold DB's planner (Import from game).", ns.EncodeWorn())
end
