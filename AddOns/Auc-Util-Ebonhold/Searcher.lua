--[[
	Auc-Util-Ebonhold: the "Ebonhold" searcher for Auctioneer's Search tab.
	Finds auctions by affix (any rank or a minimum rank), Torment version and item level - the item level range
	goes past 300, for Torment's raised levels. Works on the last scan (like every Auctioneer searcher).
	License: GNU General Public License, version 2 or later.
--]]
if not (AucAdvanced and AucSearchUI) then return end
local lib, parent, private = AucSearchUI.NewSearcher("Ebonhold")
if not lib then return end
local get, set, default, Const = AucSearchUI.GetSearchLocals()
lib.tabname = "Ebonhold"

default("ebonhold.affix", "any")
default("ebonhold.rank", 1)
default("ebonhold.tier", "any")
default("ebonhold.ilevel.min", 0)
default("ebonhold.ilevel.max", 999)
default("ebonhold.maxbuy", 0)
default("ebonhold.allow.bid", false)

function private.affixes()
  local list = { { "any", "Any item (affix or not)" }, { "some", "Any affix" }, { "none", "No affix" } }
  local pe = rawget(_G, "ProjectEbonhold")
  local db = pe and pe.AffixDatabase
  local fams = {}
  for fid, fam in pairs((db and db.families) or {}) do fams[#fams + 1] = { "f" .. fid, fam.name or ("Affix " .. fid) } end
  table.sort(fams, function(a, b) return a[2] < b[2] end)
  for _, f in ipairs(fams) do list[#list + 1] = f end
  return list
end

function private.tiers()
  return { { "any", "Any" }, { "0", "Plain item (no Torment)" }, { "1", "Torment I-III" }, { "2", "Torment IV-VII" },
           { "3", "Torment VIII-IX" }, { "4", "Torment X+" }, { "t", "Any Torment version" } }
end

function lib:MakeGuiConfig(gui)
  local id = gui:AddTab(lib.tabname, "Searchers")
  gui:AddSearcher("Ebonhold", "Project Ebonhold: by affix, Torment version and item level", 100)
  gui:AddHelp(id, "ebonhold searcher", "What does this searcher do?",
    "It lists the auctions of your last scan that carry the affix you pick (from a minimum rank), are the Torment version you pick and sit in the item level range. Scan first.")
  gui:AddControl(id, "Header", 0, "Ebonhold search")
  gui:AddControl(id, "Note", 0, 1, 100, 14, "Affix:")
  gui:AddControl(id, "Selectbox", 0, 1, private.affixes, "ebonhold.affix", "Affix")
  gui:AddControl(id, "NumeriSlider", 0, 1, "ebonhold.rank", 1, 5, 1, "From rank")
  gui:AddControl(id, "Note", 0, 1, 100, 14, "Torment version:")
  gui:AddControl(id, "Selectbox", 0, 1, private.tiers, "ebonhold.tier", "Torment version")
  gui:AddControl(id, "NumeriSlider", 0, 1, "ebonhold.ilevel.min", 0, 999, 1, "Min item level")
  gui:AddControl(id, "NumeriSlider", 0, 1, "ebonhold.ilevel.max", 0, 999, 1, "Max item level")
  gui:AddControl(id, "MoneyFramePinned", 0, 1, "ebonhold.maxbuy", 0, 999999999, "Maximum buyout (0 = any)")
  gui:AddControl(id, "Checkbox", 0, 1, "ebonhold.allow.bid", "Also auctions without a buyout (bids)")
end

function lib.Search(item)
  local E = rawget(_G, "AucEbonhold")
  local id, suffix = item[Const.ITEMID], item[Const.SUFFIX] or 0
  if not id then return false, "No item" end
  -- affix
  local want = get("ebonhold.affix")
  if want == "none" and suffix ~= 0 then return false, "Has an affix" end
  if want == "some" and suffix == 0 then return false, "No affix" end
  if type(want) == "string" and want:match("^f%d+$") then
    if suffix == 0 then return false, "No affix" end
    local name, rank, fid = nil, nil, nil
    if E then name, rank, fid = E.AffixInfo(suffix) end
    if not fid or ("f" .. fid) ~= want then return false, "Other affix" end
    if (rank or 0) < (get("ebonhold.rank") or 1) then return false, "Rank too low" end
  end
  -- Torment version
  local tier = math.floor(id / 1000000)
  local wt = get("ebonhold.tier")
  if wt == "t" and tier == 0 then return false, "Not a Torment version" end
  if wt ~= "any" and wt ~= "t" and tostring(tier) ~= tostring(wt) then return false, "Other Torment version" end
  -- item level
  local ilvl = item[Const.ILEVEL] or 0
  if ilvl < (get("ebonhold.ilevel.min") or 0) or ilvl > (get("ebonhold.ilevel.max") or 999) then return false, "Item level" end
  -- price
  local buy, bid = item[Const.BUYOUT] or 0, item[Const.PRICE] or 0
  local maxbuy = get("ebonhold.maxbuy") or 0
  local value
  if E then
    local plain, any, this = E.GetPrices(item[Const.LINK])
    local rec = this or (suffix == 0 and plain) or any
    value = rec and rec[1] and rec[1] * (item[Const.COUNT] or 1) or nil
  end
  if buy > 0 and (maxbuy == 0 or buy <= maxbuy) then return "buy", value or buy end
  if get("ebonhold.allow.bid") and (maxbuy == 0 or bid <= maxbuy) then return "bid", value or bid end
  return false, "Price"
end
