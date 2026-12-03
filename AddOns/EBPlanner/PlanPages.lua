-- Ebonhold Planner: your builds in game (pasted as codes from Ebonhold DB, Builds.lua), the Echo wishlist,
-- the loot log and the "In plan" tooltip line. Read-only: it shows and notes, it never acts for you.
local ADDON, ns = ...
local C = setmetatable({}, { __index = function(_, k) return ns.C[k] end })

local SLOT = { "Head", "Neck", "Shoulder", "Shirt", "Chest", "Waist", "Legs", "Feet", "Wrist", "Hands",
  "Finger 1", "Finger 2", "Trinket 1", "Trinket 2", "Back", "Main Hand", "Off Hand", "Ranged / Relic", "Tabard" }
local TIER = { [1] = "T I-III", [2] = "T IV-VII", [3] = "T VIII-IX", [4] = "T X+" }
local QCOL = { [0] = { 0.62, 0.62, 0.62 }, { 1, 1, 1 }, { 0.12, 1, 0 }, { 0, 0.44, 0.87 }, { 0.64, 0.21, 0.93 },
  { 1, 0.5, 0 }, { 0.9, 0.8, 0.5 }, { 0.9, 0.8, 0.5 } }

local function base(id) id = tonumber(id) or 0; return id >= 1000000 and id % 1000000 or id end
local function tierOf(id) id = tonumber(id) or 0; return id >= 1000000 and math.floor(id / 1000000) or 0 end
local function linkId(link) return tonumber(tostring(link or ""):match("item:(%d+)")) end

local function myPlans() return ns.MyBuilds() end

ns.planIdx = ns.planIdx or 1
local function currentPlan()
  local list = myPlans()
  if not list or #list == 0 then return nil, 0 end
  if ns.planIdx > #list then ns.planIdx = 1 end
  return list[ns.planIdx], #list
end

-- Where an item is, for this character: worn, its bags / bank / Extended Bank, the Warband Bank, and what
-- other characters hold that isn't soulbound (a legendary on your paladin is not your warrior's).
-- From Ebonhold Inventory; without it, only this character's bags and bank.
function ns.WhereIs(id)
  local want, out = base(id), {}
  for slot = 1, 19 do
    local l = GetInventoryItemLink("player", slot)
    if l and base(linkId(l)) == want then out[#out + 1] = "worn" end
  end
  local inv = rawget(_G, "EBInventory")
  if not (inv and inv.Count) then
    local n = 0
    for t = 0, 4 do n = n + (GetItemCount and GetItemCount(want + t * 1000000, true) or 0) end
    if n > 0 and out[1] ~= "worn" then out[#out + 1] = "bags or bank" end
    return out
  end
  for t = 0, 4 do
    local _, places = inv.Count(want + t * 1000000)
    for _, p in ipairs(places) do
      local free = (p.n or 0) - (p.bound or 0)
      if not p.who then
        if p.where ~= "worn" then out[#out + 1] = p.where end
      elseif free > 0 then
        out[#out + 1] = p.who .. "'s " .. p.where
      end
    end
  end
  local seen, uniq = {}, {}
  for _, w in ipairs(out) do if not seen[w] then seen[w] = true; uniq[#uniq + 1] = w end end
  return uniq
end

local function itemRow(slotName, s, opts)
  opts = opts or {}
  local icon = GetItemIcon and GetItemIcon(s.id) or nil
  local where = ns.WhereIs(s.id)
  local worn = where[1] == "worn"
  local status, scol
  if worn then
    status, scol = "|cff59d973worn|r", C.good
  elseif #where > 0 then
    status = "|cffffd24dhave: " .. where[1] .. (#where > 1 and (" +" .. (#where - 1)) or "") .. "|r"
  else
    status = "|cffff8c4d" .. ((s.src and s.src ~= "") and s.src or "to get") .. "|r"
  end
  local iname = (s.name and s.name ~= "" and s.name) or (GetItemInfo(s.id)) or ("item " .. s.id)
  ns.Row(("%s%s"):format(slotName and ("|cff8c8c99" .. slotName .. ":|r  ") or "", iname),
    { icon = icon, height = 22, item = s.id, color = QCOL[s.q or 4],
      right = (TIER[s.tier or 0] and ("|cffff8c4d" .. TIER[s.tier] .. "|r  ") or "") .. status,
      tooltip = function(tt)
        tt:AddLine(" ")
        if s.affix and s.affix ~= "" then tt:AddLine("Planned affix: " .. s.affix, 0.62, 0.45, 1) end
        if s.src and s.src ~= "" then tt:AddLine("Source: " .. s.src, 1, 0.82, 0, true) end
        if #where > 0 then tt:AddLine("You have it: " .. table.concat(where, ", "), 0.35, 0.85, 0.45, true) end
      end })
  return worn, #where > 0
end

-- Gems and enchant planned for a slot, checked on the item worn there (when it is the planned one):
-- green = on it, red = missing, grey = the planned item isn't worn yet.
local GOOD, BAD, GREY = "|cff59d973", "|cffff6060", "|cff8c8c99"
local function extrasRow(invSlot, s)
  if not (s.gems or s.enchant or s.engraved) then return end
  local link = GetInventoryItemLink("player", invSlot)
  local worn = link and base(linkId(link)) == base(s.id)
  local parts, done, want, lines = {}, 0, 0, {}
  if s.enchant then
    want = want + 1
    local has = worn and (s.enchant.id or 0) > 0 and tonumber(link:match("item:%-?%d+:(%-?%d+)")) == s.enchant.id
    if has then done = done + 1 end
    local col = not worn and GREY or has and GOOD or BAD
    local ename = (s.enchant.name ~= "" and s.enchant.name) or ("enchant " .. (s.enchant.id or "?"))
    parts[#parts + 1] = col .. ename .. "|r"
    lines[#lines + 1] = { "Enchant: " .. ename, not worn and "item not worn" or has and "on it" or "missing" }
  end
  if s.gems then
    local onIt = {}
    if worn and GetItemGem then
      for i = 1, 4 do
        local _, glink = GetItemGem(link, i)
        local gid = linkId(glink)
        if gid then onIt[gid] = (onIt[gid] or 0) + 1 end
      end
    end
    for _, g in ipairs(s.gems) do
      want = want + 1
      local has = worn and (onIt[g.id] or 0) > 0
      if has then onIt[g.id] = onIt[g.id] - 1; done = done + 1 end
      local gname = g.name or (GetItemInfo(g.id)) or ("gem " .. g.id)
      if g.t == 1 and not gname:find("^Tormented") then gname = "Tormented " .. gname end
      parts[#parts + 1] = (not worn and GREY or has and GOOD or BAD) .. gname .. "|r"
      lines[#lines + 1] = { "Gem: " .. gname, not worn and "item not worn" or has and "in it" or "missing" }
    end
  end
  if s.engraved then lines[#lines + 1] = { "Engraved prismatic socket (Socket Engraving)", "" } end
  ns.Row("      " .. table.concat(parts, "  |cff555555·|r  "), { size = 11, height = 18,
    right = worn and ((done == want and GOOD or "|cffffd24d") .. done .. " / " .. want .. "|r") or (GREY .. "not worn yet|r"),
    tooltip = function(tt)
      tt:AddLine("Gems and enchant of this build", 1, 1, 1)
      for _, l in ipairs(lines) do
        local col = l[2] == "missing" and { 1, 0.38, 0.38 } or (l[2] == "on it" or l[2] == "in it") and { 0.35, 0.85, 0.45 } or { 0.6, 0.6, 0.65 }
        tt:AddDoubleLine(l[1], l[2], 1, 1, 1, col[1], col[2], col[3])
      end
    end })
end

-- Glyphs planned in the build, ticked when this character has them inscribed
local function glyphRow(plan)
  if not (plan.glyphs and #plan.glyphs > 0) then return end
  local have = {}
  if GetNumGlyphSockets and GetGlyphSocketInfo then
    for i = 1, GetNumGlyphSockets() do
      local _, _, sid = GetGlyphSocketInfo(i)
      local n = sid and GetSpellInfo(sid)
      if n then have[n] = true end
    end
  end
  local parts, n = {}, 0
  for _, g in ipairs(plan.glyphs) do
    local ok = have[g] or have[(g:gsub("^Glyph of ", ""))]
    if ok then n = n + 1 end
    parts[#parts + 1] = (ok and GOOD or "|cffffd24d") .. g:gsub("^Glyph of ", "") .. "|r"
  end
  ns.Gap(4)
  ns.Row("Glyphs: " .. table.concat(parts, ", "), { size = 11, wrap = true,
    right = ((n == #plan.glyphs) and GOOD or "|cffffd24d") .. n .. " / " .. #plan.glyphs .. "|r" })
end

-- ---------------------------------------------------------------- Character tab
local wornPage = ns.pages.char
ns.pages.char = function(sub)
  if sub == "gear" then return wornPage("gear") end
  local plan, n = currentPlan()
  local codeRow = ns.Row("|cffa070ff+ Import a build code|r", { size = 11, height = 18, onClick = ns.ImportBuild,
    right = "|cffa070ffCopy finished build >|r",
    tooltip = function(tt)
      tt:AddLine("Build codes", 1, 1, 1)
      tt:AddLine("Left part: paste a build from Ebonhold DB's planner ('Copy for the game').", 0.8, 0.8, 0.8, true)
      tt:AddLine("Right part (or right-click): a code of what you wear now, for Ebonhold DB ('Import from game').", 0.8, 0.8, 0.8, true)
    end })
  do
    local r = codeRow
    if r and r.RegisterForClicks then
      r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
      r:SetScript("OnClick", function(self, btn)
        local x = GetCursorPosition() / (self:GetEffectiveScale() or 1)
        if btn == "RightButton" or (self:GetRight() and x > self:GetLeft() + (self:GetRight() - self:GetLeft()) / 2) then ns.ExportWorn()
        else ns.ImportBuild() end
      end)
    end
  end
  if not plan then
    ns.Row(ns.charKey, { header = true })
    ns.Row("No build for this character yet.", { color = C.muted })
    ns.Row("In Ebonhold DB's planner press 'Copy for the game' on a build, then 'Import a build code' here.", { color = C.muted, wrap = true })
    ns.Row("'Worn now' shows your current gear meanwhile.", { color = C.muted })
    return
  end
  local head = ns.Row(plan.name, { header = true, right = n > 1 and ("|cffa070ff< build %d of %d >|r"):format(ns.planIdx, n) or "",
    onClick = n > 1 and function() ns.planIdx = ns.planIdx % n + 1; ns.Render() end or nil,
    tooltip = function(tt)
      if n > 1 then tt:AddLine("Click for your next build", 1, 1, 1) end
      tt:AddLine(("Imported %s. Shift-right-click removes this build."):format(plan.added or "?"), 0.7, 0.7, 0.7, true)
    end })
  do
    local r = head
    if r and r.RegisterForClicks then
      r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
      r:SetScript("OnClick", function(_, btn)
        if btn == "RightButton" then
          if IsShiftKeyDown() then ns.RemoveBuild(ns.planIdx); ns.Render() end
        elseif n > 1 then ns.planIdx = ns.planIdx % n + 1; ns.Render() end
      end)
    end
  end
  local done, have, total = 0, 0, 0
  local missing = {}
  for slot = 1, 19 do
    local s = plan.slots and plan.slots[slot]
    if s then
      total = total + 1
      if sub == "sources" then
        local w = ns.WhereIs(s.id)
        if w[1] ~= "worn" then missing[#missing + 1] = { slot, s, w } end
      else
        local worn, got = itemRow(SLOT[slot], s)
        if worn then done = done + 1 elseif got then have = have + 1 end
        extrasRow(slot, s)
      end
    end
  end
  if sub == "sources" then
    if #missing == 0 then ns.Row("Everything in this build is worn.", { color = C.good }) return end
    -- grouped by where it comes from
    local by, order = {}, {}
    for _, m in ipairs(missing) do
      local key = #m[3] > 0 and "You already have" or ((m[2].src and m[2].src ~= "") and m[2].src or "Other")
      if not by[key] then by[key] = {}; order[#order + 1] = key end
      table.insert(by[key], m)
    end
    table.sort(order, function(a, b) if a == "You already have" then return true elseif b == "You already have" then return false end return a < b end)
    for _, key in ipairs(order) do
      ns.Row(key, { header = true, size = 12 })
      for _, m in ipairs(by[key]) do itemRow(SLOT[m[1]], m[2]) end
      ns.Gap(4)
    end
  else
    ns.Gap(6)
    ns.Row(("%d of %d worn  ·  %d more you already have  ·  %d to get"):format(done, total, have, total - done - have),
      { color = C.muted, size = 11, bar = total > 0 and done / total or 0 })
    glyphRow(plan)
  end
end

-- ---------------------------------------------------------------- Echo Plan tab
local function liveEchoes()
  pcall(ns.CollectEchoes)
  local c = ns.db.chars[ns.charKey] or {}
  return (c.echoes or {}).owned or {}, (c.echoes or {}).discovered or {}
end

ns.pages.echo = function(sub)
  local plan = currentPlan()
  local list = plan and plan.echoes or {}
  ns.Row(plan and ("Echoes for " .. plan.name) or "Echo Plan", { header = true })
  if #list == 0 then
    ns.Row("No Echo wishlist in this build yet. In Ebonhold DB's planner, paste the build's", { color = C.muted })
    ns.Row("EBH1 code into 'Echo wishlist', then import the build code here again.", { color = C.muted })
    return
  end
  local owned, disc = liveEchoes()
  local okN = 0
  for _, e in ipairs(list) do
    local name, _, icon = GetSpellInfo(e.id)
    local have = owned[e.id] or 0
    local done = have >= (e.stacks or 1)
    if done then okN = okN + 1 end
    if sub ~= "tomes" or (not done and not disc[e.id]) then
      ns.Row(name or e.name or ("Echo " .. e.id), { icon = icon, height = 22, color = QCOL[e.q or 3],
        right = sub == "tomes" and "|cffff8c4dTome of Echo to find|r"
          or ((done and "|cff59d973" or "|cffffd24d") .. have .. " / " .. (e.stacks or 1) .. "|r"),
        tooltip = function(tt)
          if GetSpellLink and GetSpellLink(e.id) then tt:SetHyperlink(GetSpellLink(e.id)) else tt:AddLine(name or e.name or "") end
          tt:AddLine(" ")
          tt:AddLine(disc[e.id] and "Discovered (its tome is learned)" or "Not discovered yet - find its Tome of Echo", 0.8, 0.8, 0.8)
        end })
    end
  end
  ns.Gap(6)
  if sub == "tomes" then
    ns.Row("Echoes of this wishlist whose tome you haven't learned yet.", { color = C.muted, size = 11 })
  else
    ns.Row(("%d of %d Echoes complete"):format(okN, #list), { color = C.muted, size = 11, bar = okN / math.max(1, #list) })
  end
end

-- ---------------------------------------------------------------- loot log + "In plan" tooltip line
local function planned(id) return ns.Planned(id) end

local function lootPrefix(fmt)
  return fmt and (fmt:match("^(.-)%%s") or fmt) or nil
end
local PREFIXES

local lf = CreateFrame("Frame")
lf:RegisterEvent("CHAT_MSG_LOOT")
lf:SetScript("OnEvent", function(_, _, msg)
  if not ns.db then return end
  PREFIXES = PREFIXES or { lootPrefix(LOOT_ITEM_SELF), lootPrefix(LOOT_ITEM_SELF_MULTIPLE), lootPrefix(LOOT_ITEM_PUSHED_SELF),
                           lootPrefix(LOOT_ITEM_PUSHED_SELF_MULTIPLE) }
  local mine = false
  for _, p in ipairs(PREFIXES) do if p and p ~= "" and msg:sub(1, #p) == p then mine = true break end end
  if not mine then return end
  local link = msg:match("(|c%x+|Hitem:[^|]+|h%[[^%]]+%]|h|r)")
  local id = linkId(link)
  local who = id and planned(id)
  if not who then return end
  table.insert(ns.db.lootlog, 1, { t = date("%Y-%m-%d %H:%M"), link = link, id = id, by = ns.charKey, ["for"] = who })
  while #ns.db.lootlog > 200 do table.remove(ns.db.lootlog) end
  if ns.db.settings.lootAlerts then
    print(("|cffa070ffEbonhold Planner:|r %s is in a build: %s"):format(link, table.concat(who, ", ")))
    if UIErrorsFrame then UIErrorsFrame:AddMessage("Planned item looted: " .. (link or ""), 0.62, 0.45, 1) end
  end
  ns.Debug("loot log: %s for %s", tostring(link), table.concat(who, ", "))
  if ns.frame and ns.frame:IsShown() and ns.db.settings.tab == "loot" then ns.Render() end
end)

ns.pages.loot = function(sub)
  if sub == "need" then
    ns.Row("Who needs what (the builds imported on each character)", { header = true })
    local any = false
    for key, c in pairs(ns.db.chars or {}) do
      for _, pl in ipairs(c.builds or {}) do
        ns.Row(("%s  -  %s"):format(key:match("^(.-) %- ") or key, pl.name), { header = true, size = 12 })
        for slot = 1, 19 do
          local s = pl.slots and pl.slots[slot]
          if s then
            any = true
            itemRow(SLOT[slot], s)
          end
        end
      end
    end
    if not any then ns.Row("No builds imported yet.", { color = C.muted }) end
    return
  end
  local log = ns.db.lootlog or {}
  ns.Row("Loot Log", { header = true, right = #log > 0 and "|cffa070ffclear|r" or "",
    onClick = #log > 0 and function() ns.db.lootlog = {}; ns.Render() end or nil,
    tooltip = function(tt) tt:AddLine("Planned items you looted, newest first. Click to clear.", 1, 1, 1, true) end })
  if #log == 0 then
    ns.Row("Items on any of your builds that you loot show up here, with who needs them -", { color = C.muted })
    ns.Row("handy for mailing to alts. (Needs builds imported on your characters.)", { color = C.muted })
    return
  end
  for _, e in ipairs(log) do
    local name, _, q, _, _, _, _, _, _, tex = GetItemInfo(e.link or e.id)
    ns.Row(name or e.link or ("item " .. e.id), { icon = tex, height = 22, item = e.link or e.id, color = QCOL[q or 4],
      right = "|cff8c8c99for|r " .. table.concat(e["for"] or {}, ", "),
      tooltip = function(tt) tt:AddLine(" "); tt:AddLine(("Looted %s by %s"):format(e.t, (e.by or ""):match("^(.-) %- ") or e.by or ""), 0.7, 0.7, 0.7) end })
  end
end

local function tooltipLine(tt)
  if not (ns.db and ns.db.settings.tooltipLine) then return end
  local _, link = tt:GetItem()
  local who = link and planned(linkId(link))
  if who then tt:AddLine("|cffa070ff* In plan:|r " .. table.concat(who, ", "), 1, 1, 1, true) end
end
GameTooltip:HookScript("OnTooltipSetItem", tooltipLine)
if ItemRefTooltip then ItemRefTooltip:HookScript("OnTooltipSetItem", tooltipLine) end
