-- Ebonhold Tracker: which vendor sells a material, and for how much. Three sources, the first that knows wins:
--   1. what you saw yourself: every merchant window you open is remembered for the whole account (who, where,
--      the price, limited stock) - this is Ebonhold's real vendors, custom items included;
--   2. Informant (part of Auctioneer, when installed): its list of vendor items from the original game, plus
--      the merchants it learned; it loads on demand, so the Tracker loads it the first time it is asked;
--   3. Ebonhold DB's data (TrackerData.lua), when the app has sent it.
local ADDON, ns = ...

-- ---------------------------------------------------------------- 1. merchants you visited
local function scanMerchant()
  if not (ns.db and GetMerchantNumItems) then return end
  ns.db.vendors = ns.db.vendors or {}
  local who = UnitName and UnitName("npc") or nil
  if not who then return end
  local where = GetRealZoneText and GetRealZoneText() or ""
  for i = 1, GetMerchantNumItems() or 0 do
    local link = GetMerchantItemLink(i)
    local id = link and tonumber(link:match("item:(%d+)"))
    if id then
      local _, _, price, quantity, available, _, extended = GetMerchantItemInfo(i)
      local v = ns.db.vendors[id] or { by = {} }
      ns.db.vendors[id] = v
      v.price = (price or 0) > 0 and price or v.price         -- copper for the stack the vendor sells
      v.per = math.max(1, quantity or 1)
      v.token = extended and true or nil                        -- costs honor, tokens or other items
      v.by[who] = { zone = where, limited = (available or -1) >= 0 or nil, seen = time() }
    end
  end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("MERCHANT_SHOW")
ev:RegisterEvent("MERCHANT_UPDATE")
ev:SetScript("OnEvent", function(_, event)
  if event == "MERCHANT_SHOW" or event == "MERCHANT_UPDATE" then pcall(scanMerchant) end
end)

-- ---------------------------------------------------------------- 2. Informant
local triedLoad
local function informant()
  local inf = rawget(_G, "Informant")
  if inf and inf.GetItem then return inf end
  if triedLoad or not (LoadAddOn and IsAddOnLoadOnDemand) then return nil end
  triedLoad = true
  local _, _, _, enabled = GetAddOnInfo and GetAddOnInfo("Informant")
  if enabled and IsAddOnLoadOnDemand("Informant") then pcall(LoadAddOn, "Informant") end
  inf = rawget(_G, "Informant")
  return inf and inf.GetItem and inf or nil
end

-- ---------------------------------------------------------------- the answer
-- { price = copper per item (nil if unknown), names = { "Vendor (Zone)", ... }, limited, token, source }, or nil
function ns.VendorInfo(id)
  if not id then return nil end
  local mine = ns.db and ns.db.vendors and ns.db.vendors[id]
  if mine and next(mine.by or {}) then
    local names, limited = {}, false
    for who, b in pairs(mine.by) do
      names[#names + 1] = who .. ((b.zone and b.zone ~= "") and (" (" .. b.zone .. ")") or "")
      if b.limited then limited = true end
    end
    table.sort(names)
    return { price = mine.price and math.floor(mine.price / (mine.per or 1) + 0.5), names = names,
             limited = limited or nil, token = mine.token, source = "seen" }
  end
  local inf = informant()
  if inf then
    local ok, d = pcall(inf.GetItem, id)
    if ok and d and d.vendors and #d.vendors > 0 then
      local names = {}
      for i, n in ipairs(d.vendors) do
        if i > 6 then names[#names + 1] = ("+%d more"):format(#d.vendors - 6) break end
        local loc = d.vendorLoc and d.vendorLoc[n]
        names[#names + 1] = n .. ((loc and not loc:find("No set location")) and (" (" .. loc .. ")") or "")
      end
      return { price = (tonumber(d.buy) or 0) > 0 and tonumber(d.buy) or nil, names = names,
               limited = (d.limited and d.limited ~= "" and d.limited ~= "0") or nil, source = "Informant" }
    end
  end
  local data = rawget(_G, "EBTrackerData")
  local ii = data and data.items and data.items[id]
  if ii and ii[3] and ii[3] ~= "" then return { names = { ii[3] }, source = "Ebonhold DB" } end
  return nil
end

-- tooltip lines for a vendor material; need = how many you still have to buy
function ns.VendorTooltip(tt, id, need)
  local v = ns.VendorInfo(id)
  if not v then return end
  local money = function(c) return GetCoinTextureString and GetCoinTextureString(c) or (c .. "c") end
  tt:AddLine(" ")
  tt:AddLine("Sold by: " .. table.concat(v.names, ", "), 1, 0.82, 0, true)
  if v.price then
    tt:AddLine(("%s each%s"):format(money(v.price), (need and need > 0) and ("  -  %s for the %d you still need"):format(money(v.price * need), need) or ""), 1, 1, 1)
  end
  if v.token then tt:AddLine("Costs tokens or other items too.", 0.8, 0.8, 0.8) end
  if v.limited then tt:AddLine("Limited stock.", 1, 0.55, 0.3) end
  tt:AddLine(v.source == "seen" and "From merchants you visited." or ("From " .. v.source .. "."), 0.55, 0.55, 0.6)
end
