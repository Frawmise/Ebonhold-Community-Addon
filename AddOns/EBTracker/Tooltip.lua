-- Ebonhold Tracker: a few extra lines under an item's tooltip - what it is, what it's used for, who sells it,
-- and what you need it for (your pinned recipes, the Call Board). Plain lines in the item's own tooltip (no
-- second box), added once when the game shows the item. Switch: Settings > Item tooltip lines.
--
-- Where it comes from: the item itself (GetItemInfo), the recipes the Tracker knows (the ones read from your
-- profession windows and trainers, and Ebonhold DB's), the vendors it knows (Vendors.lua) and your pins.
local ADDON, ns = ...

local MUTED = { 0.6, 0.6, 0.65 }
local GOLD = { 1, 0.82, 0 }

local function recipes() local d = ns.RecipeData and ns.RecipeData(); return d and d.recipes end

-- ---------------------------------------------------------------- "Used for": material -> professions, recipes
-- built once from all known recipes, again only when they change
local usedIndex, usedKey
local function usedFor(id)
  local d = ns.RecipeData and ns.RecipeData()
  if not d then return nil end
  if not usedIndex or usedKey ~= d.built then
    local idx = {}
    for _, r in pairs(d.recipes or {}) do
      local reag = r[6]
      if reag then
        for k = 1, #reag, 2 do
          local e = idx[reag[k]]
          if not e then e = { n = 0, profs = {} }; idx[reag[k]] = e end
          e.n = e.n + 1
          e.profs[r[2] or "?"] = true
        end
      end
    end
    usedIndex, usedKey = idx, d.built
  end
  return usedIndex[id]
end
ns.UsedFor = usedFor

-- ---------------------------------------------------------------- "Needed for": your pins still to make
local function neededFor(id)
  local list, total = {}, 0
  local all = recipes()
  for spell, p in pairs(ns.db.pins or {}) do
    local r = all and all[spell]
    local left = math.max(0, (p.want or 1) - (p.made or 0))
    if r and left > 0 and r[6] then
      for k = 1, #r[6], 2 do
        if r[6][k] == id then
          local need = r[6][k + 1] * math.ceil(left / math.max(1, r[5] or 1))
          total = total + need
          list[#list + 1] = ("%s x%d"):format(r[1] or "?", need)
        end
      end
    end
  end
  table.sort(list)
  return list, total
end

-- ---------------------------------------------------------------- the Call Board asking for this item
local function callboardFor(id)
  local all = recipes()
  if not (all and ns.CallboardRecipes) then return nil end
  local ok, cbs = pcall(ns.CallboardRecipes)
  if not ok or not cbs then return nil end
  for spell, cb in pairs(cbs) do
    local r = all[spell]
    if r and r[4] == id then return cb end
  end
end

-- ---------------------------------------------------------------- the lines
local function shortList(t, max)
  if #t <= max then return table.concat(t, ", ") end
  local s = {}
  for i = 1, max do s[i] = t[i] end
  return table.concat(s, ", ") .. (" (+%d more)"):format(#t - max)
end

function ns.AddItemLines(tt, link)
  if not (ns.db and ns.db.settings.tooltip ~= false and tt and link) then return end
  local id = tonumber(link:match("item:(%d+)"))
  if not id then return end
  local base = id % 1000000                        -- a Torment version's base item
  local _, _, _, ilvl, _, class, sub, stack, equipLoc = GetItemInfo(link)
  local added = false
  local function line(text, c, wrap)
    if not added then added = true end
    tt:AddLine(text, c[1], c[2], c[3], wrap)
  end

  -- what it is: class > subclass, stack size; item level for things that don't show it themselves
  if class then
    local bits = { class .. ((sub and sub ~= "" and sub ~= class) and (" > " .. sub) or "") }
    if stack and stack > 1 then bits[#bits + 1] = "stacks of " .. stack end
    if (not equipLoc or equipLoc == "") and ilvl and ilvl > 1 then bits[#bits + 1] = "item level " .. ilvl end
    line(table.concat(bits, "  -  "), MUTED)
  end

  -- the affix on a piece of gear: green when you know it (at that rank or better), red when you don't
  local mode = ns.db.settings.affixLine or "both"
  if mode ~= "off" and ns.ItemAffix then
    local name, rank, k, have, kr = ns.ItemAffix(link)
    if name and have then
      if k >= rank then
        if mode == "both" then line("Affix " .. name .. ": known", { 0.35, 0.85, 0.45 }) end
      else
        line("Affix " .. name .. (k > 0 and (": you know rank " .. kr) or ": not learned"), { 1, 0.35, 0.35 })
      end
    end
  end

  -- used for
  local u = usedFor(id) or (base ~= id and usedFor(base))
  if u then
    local profs = {}
    for p in pairs(u.profs) do profs[#profs + 1] = p end
    table.sort(profs)
    line(("Used for: %s (%d recipe%s)"):format(table.concat(profs, ", "), u.n, u.n == 1 and "" or "s"), GOLD, true)
  end

  -- sold by
  local v = ns.VendorInfo and ns.VendorInfo(id)
  if v and v.names and #v.names > 0 then
    local price = v.price and (GetCoinTextureString and GetCoinTextureString(v.price) or (v.price .. "c"))
    line(("Sold by: %s%s"):format(shortList(v.names, 2), price and ("  -  " .. price .. " each") or ""), GOLD, true)
  end

  -- needed for: pins, the Call Board
  local list, total = neededFor(id)
  if #list > 0 then
    local have = ns.Holding and (ns.Holding(id)) or (GetItemCount and GetItemCount(id, true) or 0)
    line(("Needed for your pins: %d (you have %d)  -  %s"):format(total, have, shortList(list, 3)),
      have >= total and { 0.35, 0.85, 0.45 } or { 1, 0.55, 0.3 }, true)
  end
  local cb = callboardFor(id)
  if cb then
    line(("Call Board: %s '%s' asks for %d"):format(cb.cadence == 0 and "daily" or "weekly", cb.title or "?", cb.per or 1),
      { 0.4, 0.8, 1 }, true)
  end

  if added then tt:Show() end
end

-- once per item shown (OnTooltipSetItem fires each time a tooltip is filled with an item)
local function hook(tt)
  if not (tt and tt.HookScript) then return end
  tt:HookScript("OnTooltipSetItem", function(self)
    local _, link = self:GetItem()
    if link then pcall(ns.AddItemLines, self, link) end
  end)
end
hook(rawget(_G, "GameTooltip"))
hook(rawget(_G, "ItemRefTooltip"))
