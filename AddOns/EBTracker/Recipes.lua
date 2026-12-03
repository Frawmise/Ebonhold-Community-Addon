-- Ebonhold Tracker: recipes you want to craft, with everything they take.
--
-- The list looks like a recipe book: a CB mark when a Call Board contract (daily or weekly) asks for the
-- recipe, how many you plan to make, and the item's name. The Call Board's profession contracts are matched to
-- their recipes in the background (at login and whenever the board changes), so they are ready to pin.
-- Clicking a recipe opens its page, laid out like a profession window: the planned amount (change it there),
-- the materials with what you hold and where (all characters, banks, Extended and Warband Bank, through
-- Ebonhold Inventory) or which vendor sells them, and under a material that is crafted itself, its recipe
-- (the same link a profession window puts in chat); click it to open that recipe, or + to count its own
-- materials in.
--
-- Crafts are counted from the game's "You create: ..." lines, so extra copies count too. A pin glows green once
-- you have made as many as planned; the little x removes it.
-- Skill tree nodes that change crafting are taken into account: Efficient Assembly (a chance to get some
-- reagents back) and Endless Craftsmanship (consumables: a chance of one more copy). Hard Worker (faster
-- crafting) is shown.
--
-- Recipes and materials are learned in the game (Learn.lua: profession windows and trainers; vendors:
-- Vendors.lua). The addon never casts, buys or moves anything.
local ADDON, ns = ...
local C = setmetatable({}, { __index = function(_, k) return ns.C[k] end })

-- How many of an item you hold: Ebonhold Inventory (every character's bags, bank, Extended and Warband Bank)
-- when it is installed, otherwise this character's bags and bank.
-- how many of an item: total, and "where" text; per character for soulbound things
function ns.Holding(id)
  local api = rawget(_G, "EBInventory")
  if api and api.Count then
    local total, places = api.Count(id)
    return total, places
  end
  local n = GetItemCount and GetItemCount(id, true) or 0
  return n, n > 0 and { { where = "bags and bank", n = n } } or {}
end

local function placesText(places)
  local bits = {}
  for _, p in ipairs(places or {}) do bits[#bits + 1] = (p.who and (p.who .. "'s ") or "") .. p.where .. " " .. p.n end
  return table.concat(bits, ", ")
end
ns.PlacesText = placesText


local function DATA() return ns.RecipeData and ns.RecipeData() end   -- Learn.lua: the recipes learned in the game
local function recipe(spell) local d = DATA(); local r = d and d.recipes and d.recipes[spell]; return r end
-- recipe fields: [1] name, [2] profession, [3] skill, [4] created item, [5] count made, [6] { id, n, id, n, ... }
local function itemInfo(id) local d = DATA(); return d and d.items and d.items[id] end
-- item fields: [1] name, [2] quality, [3] vendor ("Name" or "Name (+2 more)"), [4] 1 = consumable

local QHEX = { [0] = "9d9d9d", "ffffff", "1eff00", "0070dd", "a335ee", "ff8000", "e6cc80", "e6cc80" }
local function itemName(id)
  local i = itemInfo(id)
  local name = i and i[1] or (GetItemInfo and GetItemInfo(id)) or ("item " .. tostring(id))
  return name, i and i[2] or 1
end
local function coloredName(id)
  local name, q = itemName(id)
  return "|cff" .. (QHEX[q] or "ffffff") .. name .. "|r"
end
-- what a recipe is called in the lists: the item it makes, or its own name (enchants, research)
local function recipeTitle(r)
  if r[4] and r[4] ~= 0 then return coloredName(r[4]) end
  return "|cffffd000" .. (r[1] or "?") .. "|r"
end

-- the link a profession window puts in chat for a recipe
local function recipeLink(spell)
  local r = recipe(spell)
  if not r or spell < 0 then return nil end          -- a trainer recipe without its spell id yet: no link
  return ("|cffffd000|Henchant:%d|h[%s: %s]|h|r"):format(spell, r[2] or "?", r[1] or "?")
end
ns.RecipeLink = recipeLink
local function recipeTip(tt, spell)
  if spell and spell > 0 then tt:SetHyperlink("enchant:" .. spell)
  else local r = recipe(spell); tt:AddLine(r and r[1] or "?", 1, 0.82, 0) end
end

-- ---------------------------------------------------------------- crafting bonuses from the skill tree
local function knows(id)
  if IsSpellKnown and IsSpellKnown(id) then return true end
  local name = GetSpellInfo and GetSpellInfo(id)
  return false, name
end
local function auraStacks(name)
  if not name then return 0 end
  for i = 1, 40 do
    local n, _, _, count = UnitAura("player", i, "HELPFUL")
    if not n then break end
    if n == name then return math.max(1, count or 1) end
  end
  return 0
end
function ns.CraftBonuses()
  local b = { refund = 0, multi = 0, faster = 0 }
  -- Efficient Assembly, ranks 1-8 (103480-103487): 5% per rank to recover some of the reagents
  for r = 8, 1, -1 do
    local ok, name = knows(103479 + r)
    if ok or (r == 1 and auraStacks(name) > 0) then b.refund = 5 * r; break end
  end
  if b.refund == 0 then
    -- the passive shows as an aura named after the node: read the rank from its name if the spell isn't "known"
    for i = 1, 40 do
      local n, rank = UnitAura("player", i, "HELPFUL")
      if not n then break end
      local r = n:match("^Efficient Assembly") and tonumber((rank or n):match("(%d+)"))
      if r then b.refund = math.min(40, 5 * r) end
    end
  end
  -- Endless Craftsmanship (120122): consumables, 0.2% per rank for one more copy
  local _, ecName = knows(120122)
  local stacks = auraStacks(ecName or "Endless Craftsmanship")
  if stacks == 0 and IsSpellKnown and IsSpellKnown(120122) then stacks = 1 end
  b.multi = 0.2 * stacks
  -- Hard Worker (101160-101167): 10% faster crafting each
  for id = 101160, 101167 do if knows(id) then b.faster = b.faster + 10 end end
  return b
end

-- ---------------------------------------------------------------- Call Board contracts -> recipes
-- "Craft 20 Bolts of Frostweave" -> the recipe that makes Bolt of Frostweave. Words lose a plural "s"/"es"
-- on both sides so "Bolts" finds "Bolt".
local function norm(s)
  s = " " .. tostring(s or ""):lower():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("[^%w' ]", " ") .. " "
  s = s:gsub("(%w)es ", "%1 "):gsub("(%w)s ", "%1 ")
  return (s:gsub("%s+", " "))
end
local cbCache, cbCacheKey
-- { [spell] = { title, per, done, max, cadence } } for this character's current board
function ns.CallboardRecipes()
  local d = DATA()
  local list = ns.ProfessionContracts and ns.ProfessionContracts() or {}
  local key = tostring(#list) .. ":" .. tostring(ns.Char().profession and ns.Char().profession.seen or 0) .. ":" .. tostring(d and d.built)
  if cbCache and cbCacheKey == key then return cbCache end
  local out = {}
  if d and d.recipes and #list > 0 then
    if not d.byCreated then
      -- created item name -> recipes making it (single crafts first)
      d.byCreated = {}
      for spell, r in pairs(d.recipes) do
        local nm = r[4] and itemName(r[4])
        if nm then
          local k = norm(nm)
          local t = d.byCreated[k] or {}
          d.byCreated[k] = t
          t[#t + 1] = spell
        end
      end
      for _, t in pairs(d.byCreated) do
        table.sort(t, function(a, b) return (d.recipes[a][5] or 1) < (d.recipes[b][5] or 1) or
          ((d.recipes[a][5] or 1) == (d.recipes[b][5] or 1) and a < b) end)
      end
    end
    for _, q in ipairs(list) do
      local text = norm((q.objectives or "") .. " " .. (q.title or "") .. " " .. (q.description or ""))
      local best, bestLen
      for k, spells in pairs(d.byCreated) do
        if #k > 4 and (not bestLen or #k > bestLen) and text:find(k, 1, true) then best, bestLen = spells[1], #k end
      end
      if best then
        local per = tonumber(tostring(q.objectives or ""):match("(%d+)")) or tonumber(tostring(q.title or ""):match("(%d+)")) or 1
        out[best] = { title = q.title, per = per, done = q.done or 0, max = q.max or 1, cadence = q.cadence, state = q.state }
      end
    end
  end
  cbCache, cbCacheKey = out, key
  return out
end
local function cbNote(cb)
  if not cb then return nil end
  local left = math.max(0, (cb.max or 1) - (cb.done or 0))
  return ("%s contract '%s': %d each time, %d of %d claimed %s - can be completed %d more time%s"):format(
    cb.cadence == 0 and "Daily" or "Weekly", cb.title or "?", cb.per or 1, cb.done or 0, cb.max or 1,
    cb.cadence == 0 and "today" or "this week", left, left == 1 and "" or "s"), left
end

-- ---------------------------------------------------------------- pins
local function pins() ns.db.pins = ns.db.pins or {}; return ns.db.pins end
function ns.Pin(spell, want)
  if not recipe(spell) then return end
  local p = pins()
  if p[spell] then p[spell].want = want or p[spell].want
  else p[spell] = { want = math.max(1, want or 1), made = 0, added = time() } end
  if ns.frame and ns.frame:IsShown() then ns.Render() end
end
function ns.Unpin(spell) pins()[spell] = nil; if ns.frame and ns.frame:IsShown() then ns.Render() end end
function ns.PinSummary()
  local done, n = 0, 0
  for _, p in pairs(pins()) do n = n + 1; if (p.made or 0) >= (p.want or 1) then done = done + 1 end end
  return done, n
end
local function pinDone(p) return (p.made or 0) >= (p.want or 1) end

-- crafts counted from "You create: [item]x2." (extra copies from a lucky craft count too)
local function createdPattern(fmt)
  if not fmt then return nil end
  return "^" .. fmt:gsub("([%(%)%.%%%+%-%*%?%[%]%^%$])", "%%%1"):gsub("%%%%s", "(.+)"):gsub("%%%%d", "(%%d+)") .. "$"
end
local PAT1 = createdPattern(rawget(_G, "LOOT_ITEM_CREATED_SELF"))
local PATN = createdPattern(rawget(_G, "LOOT_ITEM_CREATED_SELF_MULTIPLE"))
local function onCreated(msg)
  local link, n
  if PATN then link, n = msg:match(PATN) end
  if not link and PAT1 then link = msg:match(PAT1); n = 1 end
  local id = link and tonumber(link:match("item:(%d+)"))
  if not id then return end
  n = tonumber(n) or 1
  -- the same item from several recipes (a single craft, x10, x100): the recipe just cast gets it first
  local last = ns.lastCast and (GetTime and GetTime() or 0) - ns.lastCast.t < 5 and ns.lastCast.name
  local order = {}
  for spell, p in pairs(pins()) do
    local r = recipe(spell)
    if r and r[4] == id and not pinDone(p) then table.insert(order, (last and r[1] == last) and 1 or #order + 1, spell) end
  end
  local spell = order[1]
  if spell then
    local p, r = pins()[spell], recipe(spell)
    p.made = (p.made or 0) + n
    if pinDone(p) and ns.db.settings.chat then
      print(("|cff59d973Ebonhold Tracker:|r %s - %d of %d made, done."):format(r[1], p.made, p.want))
    end
  end
  if ns.frame and ns.frame:IsShown() and ns.db.settings.tab == "craft" then ns.Render() end
end

-- which characters know a recipe (Learn.lua reads it from their profession windows)
local function whoKnows(spell)
  local out = {}
  for key, c in pairs(ns.db.chars or {}) do
    if c.known and c.known[spell] then out[#out + 1] = ns.NameOf(key) end
  end
  table.sort(out)
  return out
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("CHAT_MSG_LOOT")
ev:RegisterEvent("UNIT_SPELLCAST_SUCCEEDED")
ev:RegisterEvent("BAG_UPDATE")
ev:SetScript("OnEvent", function(_, event, msg, ...)
  if not ns.db then return end
  if event == "CHAT_MSG_LOOT" then pcall(onCreated, msg or "")
  elseif event == "UNIT_SPELLCAST_SUCCEEDED" then
    -- 3.3.5 gives the spell's name, not its id: enough to tell "Bolt of Frostweave" from "Bolt of Frostweave x10"
    local name = select(1, ...)
    if msg == "player" and name then ns.lastCast = { name = name, t = GetTime and GetTime() or 0 } end
  elseif event == "BAG_UPDATE" then
    if ns.frame and ns.frame:IsShown() and ns.db.settings.tab == "craft" and not ns.renderSoon then
      ns.renderSoon = true
      ev.t = 0
      ev:SetScript("OnUpdate", function(self, el)
        self.t = self.t + el
        if self.t > 1 then self:SetScript("OnUpdate", nil); ns.renderSoon = false; if ns.frame:IsShown() then ns.Render() end end
      end)
    end
  end
end)

-- ---------------------------------------------------------------- materials
-- How much of each material a number of crafts takes, with craftable materials expanded when you asked for it.
-- Returns rows { id, need, expected, depth, spell (its recipe if crafted), open }.
local function materials(spell, crafts, out, depth, seen)
  out, depth, seen = out or {}, depth or 0, seen or {}
  local r = recipe(spell)
  if not r or seen[spell] or depth > 4 then return out end
  seen[spell] = true
  local bonus = ns.bonus or { refund = 0 }
  local reag = r[6] or {}
  for i = 1, #reag - 1, 2 do
    local id, n = reag[i], reag[i + 1]
    local need = n * crafts
    local d = DATA()
    local sub = d and d.makes and d.makes[id]
    local open = sub and ns.db.open["mat:" .. spell .. ":" .. id]
    out[#out + 1] = { id = id, need = need, expected = math.ceil(need * (1 - (bonus.refund or 0) / 100 * 0.5)),
                      depth = depth, spell = sub, parent = spell, open = open }
    if open then
      local sr = recipe(sub)
      local subCrafts = math.ceil(need / math.max(1, sr and sr[5] or 1))
      materials(sub, subCrafts, out, depth + 1, seen)
    end
  end
  seen[spell] = nil
  return out
end

local function craftsFor(spell, items)
  local r = recipe(spell)
  if not r then return 0 end
  local per = math.max(1, r[5] or 1)
  local ii = itemInfo(r[4])
  local multi = (ii and ii[4] == 1) and ((ns.bonus and ns.bonus.multi or 0) / 100) or 0
  local exact = math.ceil(items / per)
  local expected = math.ceil(items / (per * (1 + multi)))
  return exact, expected
end

local function matTooltip(m)
  return function(tt)
    local total, places = ns.Holding(m.id)
    tt:AddLine(" ")
    tt:AddLine(("Needed: %d   You hold: %d"):format(m.need, total), 1, 1, 1)
    if m.expected < m.need then
      tt:AddLine(("About %d with Efficient Assembly (if a lucky craft gives back half of the reagents)"):format(m.expected), 0.6, 0.6, 0.65, true)
    end
    if total > 0 then tt:AddLine(ns.PlacesText(places), 0.35, 0.85, 0.45, true) end
    ns.VendorTooltip(tt, m.id, math.max(0, m.need - total))
    if m.spell then tt:AddLine("Crafted: " .. (recipeLink(m.spell) or "?"), 1, 0.82, 0, true) end
  end
end

-- ---------------------------------------------------------------- batch recipes
-- Some items have batch recipes besides the single craft ("Bolt of Frostweave x10", "x100"): the same materials
-- per item, fewer casts. All recipes making an item, the biggest batch first.
local byItem, byItemFor
local function variants(item)
  if not item or item == 0 then return {} end
  local dv = DATA()
  if not byItem or byItemFor ~= dv then
    byItem, byItemFor = {}, dv
    local d = DATA()
    for spell, r in pairs(d and d.recipes or {}) do
      if r[4] and r[4] ~= 0 then
        byItem[r[4]] = byItem[r[4]] or {}
        table.insert(byItem[r[4]], { spell = spell, count = math.max(1, r[5] or 1) })
      end
    end
    for _, l in pairs(byItem) do table.sort(l, function(a, b) return a.count > b.count end) end
  end
  return byItem[item] or {}
end
ns.RecipeVariants = variants

-- the fewest casts for n items with the recipes this character knows (all of them when it hasn't opened its
-- profession window yet): { { spell, count, times } }
local function batchPlan(item, n)
  local known = ns.Char().known
  local list = {}
  for _, v in ipairs(variants(item)) do
    if not known or not next(known) or known[v.spell] then list[#list + 1] = v end
  end
  local out, left = {}, n
  for i, v in ipairs(list) do
    local times = i == #list and math.ceil(left / v.count) or math.floor(left / v.count)
    if times > 0 then out[#out + 1] = { spell = v.spell, count = v.count, times = times }; left = left - times * v.count end
  end
  return out
end
ns.BatchPlan = batchPlan

-- ---------------------------------------------------------------- the recipe page
local function recipePage(spell)
  local r = recipe(spell)
  ns.Row("< back", { color = C.accent, size = 11, onClick = function() ns.db.view = nil; ns.Render() end })
  if not r then ns.Row("This recipe isn't in the Tracker's data any more.", { color = C.muted }) return end
  ns.bonus = ns.CraftBonuses()
  local p = pins()[spell]
  local cb = ns.CallboardRecipes()[spell]
  local created = r[4]
  ns.Row(recipeTitle(r) .. ((r[5] or 1) > 1 and ("  |cff8c8c99x" .. r[5] .. " per craft|r") or ""),
    { header = true, size = 14, height = 30, icon = created and GetItemIcon and GetItemIcon(created) or nil, item = created,
      right = ("|cff8c8c99%s%s|r"):format(r[2] or "?", (r[3] or 0) > 0 and (" " .. r[3]) or ""), glow = p and pinDone(p) })
  ns.Row(recipeLink(spell) or r[1], { size = 11, indent = 4, color = C.muted,
    tooltip = function(tt) recipeTip(tt, spell) end })
  local who = whoKnows(spell)
  if #who > 0 then ns.Row("Known by: " .. table.concat(who, ", "), { size = 11, indent = 4, color = C.good }) end
  local note = cbNote(cb)
  if note then ns.Row("|cff66b3ffCB|r  " .. note, { size = 11, indent = 4, wrap = true }) end
  ns.Gap(4)
  -- planned amount
  local suggested = cb and (cb.per or 1) or 1          -- one completion of the contract
  local want = p and p.want or suggested
  ns.Row(p and "Planned" or "How many to make", { size = 12,
    input = { value = want, numeric = true, width = 56, onChange = function(v)
      v = tonumber(v); if not v or v < 1 then return end
      if pins()[spell] then pins()[spell].want = v else ns.tmpWant = v end
      ns.Render() end,
      onEnter = function(v)                     -- Enter: pin it with this amount (pinned: the new amount)
        v = tonumber(v); if not v or v < 1 then return end
        ns.Pin(spell, v); ns.tmpWant = nil; ns.Render() end },
    right = p and (("made |cff%s%d|r / %d"):format(pinDone(p) and "59d973" or "ffd24d", p.made or 0, p.want)) or "",
    button = { label = p and "Unpin" or "Pin", onClick = function()
      if pins()[spell] then ns.Unpin(spell) else ns.Pin(spell, ns.tmpWant or want); ns.tmpWant = nil end end } })
  if not p and ns.tmpWant then want = ns.tmpWant end
  local remaining = math.max(0, want - (p and p.made or 0))
  local exact, expected = craftsFor(spell, remaining)
  ns.Row(("%d still to make: %d craft%s%s"):format(remaining, exact, exact == 1 and "" or "s",
    expected < exact and (" (about %d with Endless Craftsmanship)"):format(expected) or ""), { size = 11, color = C.muted })
  local vs = variants(created)
  if #vs > 1 then
    local plan = batchPlan(created, remaining)
    local bits = {}
    for _, b in ipairs(plan) do
      bits[#bits + 1] = ("%d x %s"):format(b.times, b.count > 1 and ("the x" .. b.count) or "the single")
    end
    ns.Row("Batch recipes: " .. (#bits > 0 and table.concat(bits, ", ") or "nothing left to make"), { size = 11, color = C.muted, wrap = true,
      tooltip = function(tt)
        tt:AddLine("Recipes making this item", 1, 1, 1)
        tt:AddLine("The same materials per item; a batch is one cast. The fewest casts with the recipes you know.", 0.8, 0.8, 0.8, true)
        local known = ns.Char().known
        for _, v in ipairs(vs) do
          local r2 = recipe(v.spell)
          tt:AddDoubleLine(r2 and r2[1] or v.spell, (known and known[v.spell]) and "known" or "", 1, 1, 1, 0.35, 0.85, 0.45)
        end
      end })
    for _, v in ipairs(vs) do
      if v.spell ~= spell then
        ns.Row("|cffa070ff> |r" .. (recipeLink(v.spell) or v.spell), { indent = 12, size = 10, height = 16,
          onClick = function() ns.db.view = v.spell; ns.Render() end,
          tooltip = function(tt) recipeTip(tt, v.spell) end })
      end
    end
  end
  if ns.bonus.refund > 0 or ns.bonus.multi > 0 or ns.bonus.faster > 0 then
    local bits = {}
    if ns.bonus.refund > 0 then bits[#bits + 1] = ("Efficient Assembly %d%%"):format(ns.bonus.refund) end
    if ns.bonus.multi > 0 then bits[#bits + 1] = ("Endless Craftsmanship +%.1f%% copies"):format(ns.bonus.multi) end
    if ns.bonus.faster > 0 then bits[#bits + 1] = ("Hard Worker %d%% faster"):format(ns.bonus.faster) end
    ns.Row("Your skill tree: " .. table.concat(bits, " · "), { size = 11, color = C.muted, wrap = true,
      tooltip = function(tt)
        tt:AddLine("Crafting bonuses from your skill tree", 1, 1, 1)
        tt:AddLine("Efficient Assembly: a chance to recover some of the reagents. The amounts below are what you need at most; the 'about' figure assumes a lucky craft gives back half.", 0.8, 0.8, 0.8, true)
        tt:AddLine("Endless Craftsmanship: consumables have a small chance to make one more copy.", 0.8, 0.8, 0.8, true)
      end })
  end
  if r.partial then
    ns.Row("Some materials are still unknown: open this profession's window once and they are read from it.",
      { size = 11, color = C.warn, wrap = true })
  end
  ns.Gap(4)
  local mats = materials(spell, exact)
  -- what the vendor materials still to buy cost (the ones with a known price)
  local cost, priced = 0, 0
  for _, m in ipairs(mats) do
    if not m.open then
      local v = ns.VendorInfo(m.id)
      local short = math.max(0, m.need - ns.Holding(m.id))
      if v and v.price and short > 0 then cost = cost + v.price * short; priced = priced + 1 end
    end
  end
  ns.Row("Materials", { header = true, size = 12,
    right = (cost > 0 and ("|cffffd24dvendor %s|r   "):format(GetCoinTextureString and GetCoinTextureString(cost) or cost) or "") .. "have / need",
    tooltip = cost > 0 and function(tt)
      tt:AddLine("Vendor materials still to buy", 1, 1, 1)
      tt:AddLine(("%s for %d material%s with a known price (what you hold is taken off; a material you opened into its own materials is left out)."):format(
        GetCoinTextureString and GetCoinTextureString(cost) or cost, priced, priced == 1 and "" or "s"), 0.8, 0.8, 0.8, true)
    end or nil })
  for _, m in ipairs(mats) do
    local have = ns.Holding(m.id)
    local enough = have >= m.need
    local v = ns.VendorInfo(m.id)
    local vendor = v ~= nil
    ns.Row(coloredName(m.id) .. (vendor and ("  |cffffd24d(vendor%s)|r"):format(v.limited and ", limited" or "") or ""), { indent = 6 + m.depth * 16, size = 11, height = 20,
      icon = GetItemIcon and GetItemIcon(m.id) or nil, item = m.id,
      right = (enough and "|cff59d973" or "|cffff8c4d") .. have .. "|r / " .. m.need,
      bar = m.need > 0 and math.min(1, have / m.need) or nil, tooltip = matTooltip(m) })
    if m.spell then
      -- the material's own recipe, as a profession window links it; + counts its materials in
      local key = "mat:" .. m.parent .. ":" .. m.id
      ns.Row(((m.open and "|cffa070ff- |r" or "|cffa070ff+ |r") .. (recipeLink(m.spell) or "")), { indent = 26 + m.depth * 16, size = 10, height = 16,
        onClick = function()
          if IsShiftKeyDown() then ns.db.view = m.spell else ns.db.open[key] = not m.open or nil end
          ns.Render()
        end,
        tooltip = function(tt)
          recipeTip(tt, m.spell)
          tt:AddLine(" ")
          tt:AddLine("Click: count its materials in  ·  Shift-click: open this recipe", 0.6, 0.6, 0.65)
        end })
    end
  end
end

-- ---------------------------------------------------------------- the list (like a recipe book)
local function bookRow(spell, opts)
  local r = recipe(spell)
  if not r then return end
  local p = pins()[spell]
  local cb = ns.CallboardRecipes()[spell]
  local amount = p and p.want or (cb and (cb.per or 1)) or nil   -- not pinned: what one completion takes
  local done = p and pinDone(p)
  ns.Row(("%s %s  %s"):format(cb and "|cff66b3ffCB|r" or "|cff333333CB|r", amount and ("|cffffd24d%5d|r"):format(amount) or "     ",
    recipeTitle(r)), { height = 22, icon = r[4] and GetItemIcon and GetItemIcon(r[4]) or nil, glow = done,
    right = p and ((done and "|cff59d973" or "|cff8c8c99") .. (p.made or 0) .. " / " .. p.want .. "|r") or ("|cff8c8c99" .. (r[2] or "") .. "|r"),
    close = p and function() ns.Unpin(spell) end or nil,
    button = (not p and opts and opts.pinButton) and { label = "Pin", onClick = function() ns.Pin(spell, amount or 1) end } or nil,
    onClick = function() ns.db.view = spell; ns.Render() end,
    tooltip = function(tt)
      if r[4] and r[4] ~= 0 then tt:SetHyperlink("item:" .. r[4]) else recipeTip(tt, spell) end
      tt:AddLine(" ")
      tt:AddLine(recipeLink(spell) or r[1], 1, 0.82, 0)
      local note = cbNote(cb)
      if note then tt:AddLine(note, 0.4, 0.7, 1, true) end
      tt:AddLine("Click to open", 0.6, 0.6, 0.65)
    end })
end

local function findPage()
  local d = DATA()
  ns.Row("", { input = { full = true, value = ns.query or "", live = true, focus = ns.focusSearch,
    onChange = function(v) ns.query = v; ns.Render() end } })
  ns.focusSearch = nil
  local q = (ns.query or ""):lower()
  if #q < 3 then
    ns.Row("Type at least 3 letters of a recipe or an item - any profession, also ones you don't have.", { color = C.muted, size = 11, wrap = true })
    return
  end
  local hits = {}
  for spell, r in pairs(d.recipes) do
    local nm = r[4] and itemName(r[4]) or r[1]
    if (r[1] or ""):lower():find(q, 1, true) or (nm or ""):lower():find(q, 1, true) then hits[#hits + 1] = spell end
    if #hits >= 400 then break end
  end
  table.sort(hits, function(a, b)
    local ra, rb = d.recipes[a], d.recipes[b]
    if ra[2] ~= rb[2] then return (ra[2] or "") < (rb[2] or "") end
    if (ra[3] or 0) ~= (rb[3] or 0) then return (ra[3] or 0) > (rb[3] or 0) end
    return a < b
  end)
  ns.Row(("%d recipe%s"):format(#hits, #hits == 1 and "" or "s"), { color = C.muted, size = 11, right = #hits > 80 and "first 80 shown" or "" })
  local last
  for i = 1, math.min(80, #hits) do
    local r = d.recipes[hits[i]]
    if r[2] ~= last then ns.Row(r[2] or "?", { header = true, size = 12 }); last = r[2] end
    bookRow(hits[i], { pinButton = true })
  end
end

ns.pages.craft = function(sub)
  local d = DATA()
  if not (d and d.recipes) then
    ns.Row("Recipes", { header = true })
    ns.Row("Open a profession window or talk to a profession trainer once, and the Tracker learns its recipes - what they make and their materials.",
      { color = C.muted, size = 11, wrap = true })
    return
  end
  if ns.db.view then recipePage(ns.db.view) return end
  if sub == "find" then findPage() return end
  -- pinned, then the Call Board's recipes not pinned yet
  local list = {}
  for spell, p in pairs(pins()) do if recipe(spell) then list[#list + 1] = { spell = spell, p = p } end end
  table.sort(list, function(a, b)
    local da, db_ = pinDone(a.p), pinDone(b.p)
    if da ~= db_ then return db_ end
    return (a.p.added or 0) < (b.p.added or 0)
  end)
  ns.Row("Pinned recipes", { header = true, right = #list > 0 and ("%d of %d done"):format(ns.PinSummary()) or "" })
  if #list == 0 then
    ns.Row("Nothing pinned yet. Find a recipe (any profession) or pin one from the Call Board below.", { color = C.muted, size = 11, wrap = true })
  end
  for _, e in ipairs(list) do bookRow(e.spell) end
  local cbr = ns.CallboardRecipes()
  local extra = {}
  for spell in pairs(cbr) do if not pins()[spell] and recipe(spell) then extra[#extra + 1] = spell end end
  table.sort(extra, function(a, b)            -- by profession, then by name
    local ra, rb = recipe(a), recipe(b)
    if (ra[2] or "") ~= (rb[2] or "") then return (ra[2] or "") < (rb[2] or "") end
    return (ra[1] or "") < (rb[1] or "")
  end)
  ns.Gap(8)
  ns.Row("Asked for on the Call Board", { header = true, size = 12, right = "|cff8c8c99daily and weekly profession contracts|r" })
  if #extra == 0 then
    ns.Row(next(cbr) and "All of them are pinned." or "Open the Call Board once on this character to see its profession contracts.",
      { color = C.muted, size = 11 })
  end
  for _, spell in ipairs(extra) do bookRow(spell, { pinButton = true }) end
end

-- ---------------------------------------------------------------- a Pin button on the Call Board
-- On a profession contract's page of the Call Board: pins the recipe it asks for, with the amount it needs.
local function setupCallboardButton()
  local frame = rawget(_G, "EbonholdCallboardFrame")
  local panel = frame and frame.panel
  if not panel or panel.ebtPin or not panel.title then return end
  local b = CreateFrame("Button", nil, panel, "UIPanelButtonTemplate")
  b:SetWidth(150); b:SetHeight(22)
  -- left of their Accept / Claim button (their Travel button sits above it)
  if panel.action then b:SetPoint("RIGHT", panel.action, "LEFT", -10, 0) else b:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -20, -20) end
  b:Hide()
  panel.ebtPin = b
  local t = 0
  b:SetScript("OnClick", function(self)
    if self.spell then ns.Pin(self.spell, self.want); self:SetText("Pinned in Tracker"); self:Disable() end
  end)
  -- follow what the panel shows (their code redraws it; checking a few times a second is enough)
  panel:HookScript("OnUpdate", function(_, el)
    t = t + el
    if t < 0.3 then return end
    t = 0
    if not ns.db then return end
    local title = panel.title:GetText()
    local spell, want
    if title then
      for s, cb in pairs(ns.CallboardRecipes()) do
        if cb.title == title then spell, want = s, cb.per or 1 end
      end
    end
    if spell then
      if b.spell ~= spell then b.spell, b.want = spell, want end
      if pins()[spell] then b:SetText("Pinned in Tracker"); b:Disable() else b:SetText("Pin in Tracker"); b:Enable() end
      b:Show()
    else
      b.spell = nil; b:Hide()
    end
  end)
end
ns.OnLogin(function() pcall(setupCallboardButton) end)
local cbWatch = CreateFrame("Frame")
cbWatch:SetScript("OnUpdate", function(self, el)
  self.t = (self.t or 0) + el
  if self.t < 1 then return end
  self.t = 0
  local frame = rawget(_G, "EbonholdCallboardFrame")
  if frame and frame.panel then
    pcall(setupCallboardButton)
    if frame.panel.ebtPin then self:SetScript("OnUpdate", nil) end
  end
end)

-- ---------------------------------------------------------------- a Pin button under the profession window
-- Under Ebonhold's profession window (or the game's own): pins the recipe selected there, with what the Call Board
-- asks for (or 1; change it on the recipe's page). Already pinned: opens the recipe in the Tracker. It sits just
-- under the window, so it never covers their buttons, and hides with it. The window is found by its name
-- (a shown frame named like a profession or trade skill window); /ebt debug prints which one.
local profBtn, profWin
local function frameName(f) local ok, n = pcall(f.GetName, f); return ok and n or nil end
local function isProfWindow(f)
  local n = frameName(f)
  if not n or n:find("^EBT") or n == "MainFrameCore" then return false end
  if not (n:find("[Pp]rofession") or n:find("[Tt]rade[Ss]kill")) then return false end
  if not f:IsShown() then return false end
  local parent = f:GetParent()
  if parent and parent ~= UIParent then return false end     -- a window, not a part inside one
  return (f:GetWidth() or 0) > 250 and (f:GetHeight() or 0) > 250
end
-- The game's own TradeSkillFrame when it's open (Ebonhold's profession window is that frame, enlarged);
-- otherwise the biggest shown top-level window with such a name (not a long scroll list inside one)
local function findProfWindow()
  if profWin and profWin:IsShown() then return profWin end
  local tsf = rawget(_G, "TradeSkillFrame")
  if tsf and tsf.IsShown and tsf:IsShown() then
    ns.Debug("profession window: TradeSkillFrame")
    return tsf
  end
  if not EnumerateFrames then return nil end
  local best, area
  local f = EnumerateFrames()
  while f do
    local ok, yes = pcall(isProfWindow, f)
    if ok and yes then
      local a = f:GetWidth() * f:GetHeight()
      if not area or a > area then best, area = f, a end
    end
    f = EnumerateFrames(f)
  end
  if best then ns.Debug("profession window: %s", frameName(best) or "?") end
  return best
end
local function selectedSpell()
  local i = GetTradeSkillSelectionIndex and GetTradeSkillSelectionIndex()
  if not i or i < 1 or not GetTradeSkillRecipeLink then return nil end
  local ok, link = pcall(GetTradeSkillRecipeLink, i)
  return ok and link and tonumber(link:match("enchant:(%d+)")) or nil
end
local function cbAmount(spell)
  local cb = ns.CallboardRecipes()[spell]
  return cb and cb.per or 1
end
local function placeProfButton(win)
  if not profBtn then
    profBtn = CreateFrame("Button", "EBTrackerProfPin", UIParent, "UIPanelButtonTemplate")
    profBtn:SetWidth(150); profBtn:SetHeight(22)
    ns.profButton = profBtn
    profBtn:SetScript("OnClick", function(self)
      local spell = selectedSpell()
      if not spell then return end
      if not recipe(spell) and ns.ScanTradeSkill then pcall(ns.ScanTradeSkill) end   -- not read yet: read it now
      if not recipe(spell) then return end
      if pins()[spell] then
        ns.db.view = spell
        if ns.Show then ns.Show("craft", "pins") end
      else
        local want = cbAmount(spell)
        ns.Pin(spell, want)
        print(("|cff59d973Ebonhold Tracker:|r pinned %s (%d)."):format(recipe(spell)[1] or "?", want))
      end
    end)
    profBtn:SetScript("OnEnter", function(self)
      local spell = selectedSpell()
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      GameTooltip:AddLine(spell and recipe(spell) and recipe(spell)[1] or "Select a recipe", 1, 0.82, 0)
      GameTooltip:AddLine(spell and pins()[spell] and "Click to open it in Ebonhold Tracker"
        or "Click to pin it in Ebonhold Tracker (the amount can be changed there)", 0.6, 0.6, 0.65, true)
      GameTooltip:Show()
    end)
    profBtn:SetScript("OnLeave", function() GameTooltip:Hide() end)
    -- beside it: whether the Tracker has read this window's recipes
    profBtn.status = profBtn:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    profBtn.status:SetPoint("RIGHT", profBtn, "LEFT", -8, 0)
    local t = 0
    profBtn:SetScript("OnUpdate", function(self, el)
      t = t + el
      if t < 0.3 then return end
      t = 0
      if not (profWin and profWin:IsShown()) then self:Hide() return end
      local spell = selectedSpell()
      if spell and pins()[spell] then self:SetText("Open in Tracker") else self:SetText("Pin in Tracker") end
      if spell then self:Enable() else self:Disable() end
      self.status:SetText(ns.ScanStatusText and ns.ScanStatusText() or "")
    end)
  end
  if profWin ~= win then
    profWin = win
    profBtn:SetParent(win)
    profBtn:ClearAllPoints()
    profBtn:SetPoint("TOPRIGHT", win, "BOTTOMRIGHT", -8, -2)
  end
  profBtn:Show()
end
function ns.ScanStatusText()
  local st = ns.ScanStatus and ns.ScanStatus()
  local prof = GetTradeSkillLine and GetTradeSkillLine() or nil
  if not st or st.prof ~= prof then return "" end
  if st.reading then return ("|cff8c8c99Tracker: reading recipes %d / %d|r"):format(st.done, st.n) end
  if st.collapsed > 0 then
    return ("|cffffd24dTracker: %d recipes read - open the %d closed section%s to read the rest|r"):format(
      st.recipes, st.collapsed, st.collapsed == 1 and "" or "s")
  end
  return ("|cff59d973Tracker: all %d recipes read|r"):format(st.recipes)
end

local profEv = CreateFrame("Frame")
profEv:RegisterEvent("TRADE_SKILL_SHOW")
profEv:SetScript("OnEvent", function(self)
  if not ns.db then return end
  -- their window may draw a moment after the event: look for it over the next second
  local waited = 0
  self:SetScript("OnUpdate", function(s, el)
    waited = waited + el
    if waited < 0.2 then return end
    local ok, win = pcall(findProfWindow)
    if ok and win then pcall(placeProfButton, win); s:SetScript("OnUpdate", nil)
    elseif waited > 1.5 then ns.Debug("no profession window found"); s:SetScript("OnUpdate", nil) end
  end)
end)
ns.FindProfWindow = findProfWindow

-- the Call Board's recipes are worked out in the background once the board is known (login, board changes)
ns.OnLogin(function() pcall(ns.CallboardRecipes) end)
