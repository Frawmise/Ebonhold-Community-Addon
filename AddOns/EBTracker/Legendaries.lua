-- Ebonhold Tracker: the road to each raid legendary. Raid bosses drop Relic Fragments; enough of them fold
-- into a Relic, and the Relic with the boss's Essence becomes the legendary. Marks of Torment raise a
-- legendary (or a tier set piece) to a Torment bracket at the Enchanted Anvil.
-- Which fragments, how many, which essence: from TrackerData.lua (Ebonhold DB writes it from its database).
-- What you hold: Ebonhold Inventory (every character's bags, bank, Extended and Warband Bank) when it is
-- installed, otherwise this character's bags and bank.
local ADDON, ns = ...
local C = setmetatable({}, { __index = function(_, k) return ns.C[k] end })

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

-- the item or any of its Torment versions (id + 1,000,000 x bracket)
function ns.HoldingAny(id)
  local total = 0
  for t = 0, 4 do total = total + (ns.Holding(id + t * 1000000)) end
  return total
end

local function placesText(places)
  local bits = {}
  for _, p in ipairs(places or {}) do bits[#bits + 1] = (p.who and (p.who .. "'s ") or "") .. p.where .. " " .. p.n end
  return table.concat(bits, ", ")
end
ns.PlacesText = placesText

-- how many of an item one character holds: its bags and banks (the Warband Bank belongs to no one character)
local function holdingOf(id, name)
  local _, places = ns.Holding(id)
  local n = 0
  for _, p in ipairs(places or {}) do
    if p.where ~= "Warband Bank" and (p.who or ns.NameOf(ns.charKey)) == name then n = n + (p.n or 0) end
  end
  return n
end
local function holdingAnyOf(id, name)
  local n = 0
  for t = 0, 4 do n = n + holdingOf(id + t * 1000000, name) end
  return n
end
ns.HoldingOf, ns.HoldingAnyOf = holdingOf, holdingAnyOf

local function itemRow(label, id, need, name)
  local have = holdingOf(id, name)
  local done = need and have >= need or (not need and have > 0)
  ns.Row(label, { indent = 22, size = 11, height = 20, icon = GetItemIcon and GetItemIcon(id) or nil, item = id,
    bar = need and math.min(1, have / need) or nil, glow = need and done or nil,
    right = need and ((done and "|cff59d973" or "|cffffd24d") .. have .. " / " .. need .. "|r")
      or (have > 0 and "|cff59d973have|r" or "|cff8c8c99not yet|r"),
    tooltip = function(tt)
      local total, places = ns.Holding(id)
      tt:AddLine(" ")
      if total > 0 then tt:AddLine("Held: " .. placesText(places), 0.35, 0.85, 0.45, true)
      else tt:AddLine("None on any character Ebonhold Inventory has seen.", 0.6, 0.6, 0.65, true) end
      tt:AddLine("Soulbound: the character itself has to hold them.", 0.8, 0.8, 0.8, true)
    end })
  return done
end

ns.pages.legend = function()
  local data = rawget(_G, "EBTrackerData")
  local L = data and data.legend
  if not L then
    ns.Row("Legendaries", { header = true })
    ns.Row("The legendary list comes from Ebonhold DB: press 'Send to the Tracker' there (Settings), then /reload.",
      { color = C.muted, size = 11, wrap = true })
    return
  end
  local chars = {}
  if rawget(_G, "EBInventory") then
    for _, e in ipairs(ns.SortedChars()) do if (e.c.level or 0) >= 80 then chars[#chars + 1] = e end end
  else
    ns.Row("Counting this character only - Ebonhold Inventory counts every character's bags and banks.",
      { color = C.muted, size = 11, wrap = true })
  end
  if #chars == 0 then chars[1] = { key = ns.charKey, c = ns.Char() } end
  ns.Row("Raid legendaries", { header = true, right = "per character (all soulbound)" })
  local list = L.list or {}
  for _, e in ipairs(chars) do
    if ns.Stale(e.c) then
      ns.StaleRow(e)
    else
      local name = ns.NameOf(e.key)
      local owned = 0
      for _, l in ipairs(list) do if holdingAnyOf(l.id, name) > 0 then owned = owned + 1 end end
      local marks = L.mark and holdingOf(L.mark.id, name) or 0
      local open = ns.CharFold("legend", e, { right = ("|cff8c8c99%d of %d legendaries%s|r"):format(owned, #list,
        marks > 0 and ("  -  %d Mark%s of Torment"):format(marks, marks == 1 and "" or "s") or "") })
      if open then
        for _, l in ipairs(list) do
          local has = holdingAnyOf(l.id, name) > 0
          ns.Row(l.name, { indent = 10, size = 11, icon = GetItemIcon and GetItemIcon(l.id) or nil, item = l.id, height = 22,
            right = has and "|cff59d973has it|r" or ("|cff8c8c99" .. (l.raid or "") .. "|r"), glow = has })
          if not has then
            if l.frag then itemRow(l.frag.name, l.frag.id, l.frag.need, name) end
            if l.relic and (l.relic.id or 0) > 0 then itemRow(l.relic.name .. " (from the fragments)", l.relic.id, nil, name) end
            if l.essence then itemRow(l.essence.name .. (l.essence.boss and (" - " .. l.essence.boss) or ""), l.essence.id, nil, name) end
          end
        end
        if L.mark then
          ns.Row(L.mark.name or "Mark of Torment", { indent = 10, size = 11, icon = GetItemIcon and GetItemIcon(L.mark.id) or nil, item = L.mark.id,
            right = "|cffffd24d" .. marks .. "|r",
            tooltip = function(tt) tt:AddLine(" ")
              tt:AddLine("Raises a legendary or a tier set piece to this Torment bracket at the Enchanted Anvil of Dalaran.", 0.8, 0.8, 0.8, true) end })
        end
      end
    end
  end
end
