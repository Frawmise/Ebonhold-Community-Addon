--[[
	Auc-Util-Ebonhold: Project Ebonhold for Auctioneer.
	License: GNU General Public License, version 2 or later (same as Auctioneer).

	Ebonhold items differ from stock 3.3.5 items in two ways Auctioneer already keeps apart:
	  * Torment versions are their own items: id = tier x 1,000,000 + base id (4021635 = tier 4 of 21635)
	  * an affix sits in the item link's random-suffix field (item:4021635:0:0:0:0:0:10043 = Iron Will rank IV)
	This module adds what a player wants from that, without one tooltip line per affix:
	  * tooltip: the price of this item (this Torment version) with no affix, with any affix (all affixes pooled,
	    and how often seen), and with exactly this affix when the item has one
	  * prices are learnt from every new auction seen in an Auctioneer scan (ScanProcessors.create), kept as a
	    running average, the lowest buyout of the last day seen, and a count. Only items that really appear on the
	    auction house are stored, so the data stays small.
	The "Ebonhold" searcher (Searcher.lua) finds auctions by affix, Torment version and item level.
--]]
if not AucAdvanced then return end
local lib, parent, private = AucAdvanced.NewModule("Util", "Ebonhold")
if not lib then return end
AucEbonhold = lib            -- for the searcher (Searcher.lua) and other addons
local get, set, default = AucAdvanced.Settings.GetSetting, AucAdvanced.Settings.SetSetting, AucAdvanced.Settings.SetDefault

local TIER = { [0] = "", [1] = "Torment I-III", [2] = "Torment IV-VII", [3] = "Torment VIII-IX", [4] = "Torment X+" }
lib.TIER = TIER

function lib.GetName() return "Ebonhold" end

-- ---------------------------------------------------------------- data
-- AucEbonholdData[serverKey][itemId] = { p = rec, a = rec, x = { [suffix] = rec } }
--   rec = { avg, count, lowToday, day }   (copper per item)
local function store(serverKey)
  AucEbonholdData = AucEbonholdData or { version = 1 }
  local s = AucEbonholdData[serverKey]
  if not s then s = {}; AucEbonholdData[serverKey] = s end
  return s
end

local function today() return math.floor(time() / 86400) end

local function learn(rec, price)
  local d = today()
  if not rec[1] then rec[1], rec[2], rec[3], rec[4] = price, 0, price, d end
  local n = rec[2] + 1
  -- running average; after 10 sightings it follows the market (newer prices weigh more)
  local w = math.max(1 / n, 0.1)
  rec[1] = rec[1] + (price - rec[1]) * w
  rec[2] = n
  if rec[4] ~= d then rec[3], rec[4] = price, d elseif price < rec[3] then rec[3] = price end
  return rec
end

function lib.Decode(link)
  local itype, id, suffix = AucAdvanced.DecodeLink(link)
  if itype ~= "item" or not id then return end
  return id, suffix or 0, math.floor(id / 1000000), id % 1000000
end

-- the affix of a suffix: name and rank, from Ebonhold's own affix catalogue
function lib.AffixInfo(suffix)
  if not suffix or suffix == 0 then return nil end
  local pe = rawget(_G, "ProjectEbonhold")
  local db = pe and pe.AffixDatabase
  if db and db.GetByEnchant then
    local fam, _, fid, rank = db.GetByEnchant(math.abs(suffix))
    if fam then return fam.name, rank, fid, (db.roman or {})[rank] or tostring(rank) end
  end
  return nil
end

lib.ScanProcessors = {}
function lib.ScanProcessors.create(operation, itemData)
  if get("util.ebonhold.enable") == false then return end
  local buyout = itemData.buyoutPrice
  if not buyout or buyout <= 0 or not itemData.link then return end
  local id, suffix = lib.Decode(itemData.link)
  if not id then return end
  local per = math.ceil(buyout / math.max(1, itemData.stackSize or 1))
  local s = store(AucAdvanced.GetFaction())
  local e = s[id]
  if not e then e = {}; s[id] = e end
  if suffix == 0 then
    e.p = learn(e.p or {}, per)
  else
    e.a = learn(e.a or {}, per)
    e.x = e.x or {}
    e.x[suffix] = learn(e.x[suffix] or {}, per)
  end
end

-- prices for a link: plain, any affix, this affix (each { avg, count, lowToday, day } or nil)
function lib.GetPrices(link, serverKey)
  local id, suffix = lib.Decode(link)
  if not id then return end
  local e = store(serverKey or AucAdvanced.GetFaction())[id]
  if not e then return nil, nil, nil, id, suffix end
  return e.p, e.a, suffix ~= 0 and e.x and e.x[suffix] or nil, id, suffix
end

-- all affixes seen on an item, best price first: { { suffix, rec }, ... }
function lib.GetAffixList(id, serverKey)
  local e = store(serverKey or AucAdvanced.GetFaction())[id]
  local out = {}
  for sfx, rec in pairs((e and e.x) or {}) do out[#out + 1] = { sfx, rec } end
  table.sort(out, function(a, b) return (a[2][1] or 0) > (b[2][1] or 0) end)
  return out
end

-- ---------------------------------------------------------------- tooltip
-- Affixes come on equipment only: armor, weapons, shields, rings, necks, trinkets, cloaks and the ranged / relic
-- slot. Anything else (trade goods, consumables, bags, shirts, tabards) shows one plain price line.
local NOT_GEAR = { [""] = true, INVTYPE_BAG = true, INVTYPE_QUIVER = true, INVTYPE_AMMO = true, INVTYPE_BODY = true,
  INVTYPE_TABARD = true, INVTYPE_NON_EQUIP = true }
local function isGear(link, suffix)
  if suffix and suffix ~= 0 then return true end
  local loc = GetItemInfo and select(9, GetItemInfo(link))
  return loc ~= nil and not NOT_GEAR[loc]
end
lib.IsGear = isGear
lib.Processors = {}
function lib.Processors.tooltip(callbackType, tooltip, name, hyperlink, quality, quantity)
  if get("util.ebonhold.tooltip") == false or not hyperlink then return end
  local plain, any, this, id, suffix = lib.GetPrices(hyperlink)
  if not id then return end
  quantity = (quantity and quantity > 0 and get("util.ebonhold.quantmul") ~= false) and quantity or 1
  local tier = math.floor(id / 1000000)
  local head = "Ebonhold prices" .. (tier > 0 and (" (" .. TIER[tier] .. ")") or "")
  local affName, _, _, roman = lib.AffixInfo(suffix)
  if not (plain or any or this) then
    if get("util.ebonhold.tooltip.empty") ~= false then
      tooltip:AddLine(head .. ": |cff888888not seen in a scan yet|r")
    end
    return
  end
  if not isGear(hyperlink, suffix) then
    if plain and plain[1] then
      tooltip:AddLine(("%s |cff888888(seen %d)|r"):format((head:gsub("prices", "price")), plain[2]), plain[1] * quantity)
    end
    return
  end
  tooltip:AddLine(head .. ":")
  local function line(label, rec)
    if rec and rec[1] then
      tooltip:AddLine(("  %s |cff888888(seen %d)|r"):format(label, rec[2]), rec[1] * quantity)
    end
  end
  line("No affix", plain)
  line("Any affix", any)
  if suffix ~= 0 then
    local lbl = affName and (affName .. " " .. roman) or ("affix " .. suffix)
    if this then line(lbl, this) else tooltip:AddLine("  " .. lbl .. ": |cff888888not seen yet|r") end
  end
  if any and get("util.ebonhold.tooltip.best") ~= false then
    local list = lib.GetAffixList(id)
    if #list > 1 then
      local best = list[1]
      local n, _, _, r = lib.AffixInfo(best[1])
      tooltip:AddLine(("  Best affix: %s |cff888888(%d affixes seen)|r"):format(n and (n .. " " .. r) or tostring(best[1]), #list), best[2][1] * quantity)
    end
  end
end

function lib.Processors.scanfinish()
  if lib.OnScanFinish then lib.OnScanFinish() end
end
-- an auction bought through Auctioneer (from the Ebonhold window or anywhere else): it leaves the search window's
-- results at once; its price stays in the price history. CallBackString: "link;seller;count;buyout;price;reason"
function lib.Processors.bidplaced(callbackType, cb)
  if type(cb) ~= "string" then return end
  local link, seller, count, buyout, price = strsplit(";", cb)
  -- a buyout (price = buyout) ends the auction; a plain bid leaves it up
  if link and buyout and price and tonumber(price) and tonumber(price) >= (tonumber(buyout) or math.huge) then
    if lib.MarkGone then lib.MarkGone(link, seller, count, buyout) end
    if lib.OnScanFinish then lib.OnScanFinish(true) end
  end
end

function lib.Processors.config(callbackType, gui)
  local id = gui:AddTab("Ebonhold")
  gui:MakeScrollable(id)
  gui:AddControl(id, "Header", 0, "Project Ebonhold")
  gui:AddControl(id, "Checkbox", 0, 1, "util.ebonhold.enable", "Learn prices per Torment version and affix from scans")
  gui:AddControl(id, "Checkbox", 0, 1, "util.ebonhold.tooltip", "Show them in tooltips (no affix / any affix / this affix)")
  gui:AddControl(id, "Checkbox", 0, 2, "util.ebonhold.tooltip.best", "Also the best-selling affix of the item")
  gui:AddControl(id, "Checkbox", 0, 2, "util.ebonhold.tooltip.empty", "Say so when an item hasn't been seen yet")
  gui:AddControl(id, "Checkbox", 0, 2, "util.ebonhold.quantmul", "Multiply by the stack size")
  gui:AddControl(id, "Checkbox", 0, 1, "util.ebonhold.hidesellprice", "Hide the game's own \"Sell Price\" line in tooltips (Auctioneer shows the vendor price)")
  gui:AddControl(id, "Note", 0, 1, 600, 60, "Search by affix, Torment version and item level: Search tab, searcher \"Ebonhold\". It works on the last scan, so scan first.")
end

function lib.OnLoad()
  default("util.ebonhold.enable", true)
  default("util.ebonhold.tooltip", true)
  default("util.ebonhold.tooltip.best", true)
  default("util.ebonhold.tooltip.empty", false)
  default("util.ebonhold.quantmul", true)
  default("util.ebonhold.hidesellprice", true)
  -- The game's own "Sell Price:" coins line: Auctioneer already shows the vendor price ("Sell to vendor"), and the
  -- coins line came loose from long tooltips (set lists, Auctioneer's extra lines) and floated over them. The game
  -- adds it through the tooltip's OnTooltipAddMoney script; while the option is on, that script adds nothing.
  for _, name in ipairs({ "GameTooltip", "ItemRefTooltip", "ShoppingTooltip1", "ShoppingTooltip2", "ShoppingTooltip3" }) do
    local tt = rawget(_G, name)
    if tt and tt.GetScript and not tt.aucEbonholdMoney then
      local orig = tt:GetScript("OnTooltipAddMoney")
      tt.aucEbonholdMoney = true
      tt:SetScript("OnTooltipAddMoney", function(self, ...)
        if get("util.ebonhold.hidesellprice") ~= false then return end
        if orig then return orig(self, ...) end
      end)
    end
  end
end
