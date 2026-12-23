-- EB_BagsterPlus: one line under an item's tooltip with what your account holds of it on this realm - every
-- character's bags, worn gear, bank and Extended Bank, and the Warband Bank:
--   Ebonhold Total: 12 (Bags: 5, Alt's Bank: 2, Warband Bank: 5)
-- The counts come from Ebonhold Inventory's saved data (EBInventoryDB, characters saved as "Name - Realm"):
-- only characters of the realm you are playing on are counted, so another realm's (Legacy's) bags and banks stay
-- out. The Warband Bank is the one Ebonhold's bank window last showed. Without Ebonhold Inventory nothing is added.
-- (The same line a community member's Bagster version had, in its Inventory.lua.)
local ADDON = ...

local WHERE = { worn = "Worn", bags = "Bags", bank = "Bank", ext = "Extended Bank" }
local PARTS = { "worn", "bags", "bank", "ext" }

local function itemId(link)
  return link and tonumber(link:match("item:(%d+)"))
end

-- total and places on this realm: { where, who (nil = this character), n }, this character first, the Warband last
local function count(id)
  local d = rawget(_G, "EBInventoryDB")
  if type(d) ~= "table" then return 0, {} end
  local realm = GetRealmName and GetRealmName() or ""
  local me = (UnitName and UnitName("player") or "?") .. " - " .. realm
  local total, mine, others = 0, {}, {}
  for key, c in pairs(d.chars or {}) do
    local name, r = tostring(key):match("^(.-) %- (.+)$")
    if name and r == realm and type(c) == "table" then
      for _, part in ipairs(PARTS) do
        local n = type(c[part]) == "table" and c[part][id]
        if n and n > 0 then
          total = total + n
          if key == me then mine[#mine + 1] = { where = WHERE[part], n = n }
          else others[#others + 1] = { where = WHERE[part], who = name, n = n } end
        end
      end
    end
  end
  table.sort(others, function(a, b) if a.who ~= b.who then return a.who < b.who end return a.where < b.where end)
  for _, p in ipairs(others) do mine[#mine + 1] = p end
  local w = type(d.warband) == "table" and type(d.warband.items) == "table" and d.warband.items[id]
  if w and w > 0 then total = total + w; mine[#mine + 1] = { where = "Warband Bank", n = w } end
  return total, mine
end

local function addHoldings(tt)
  local _, link = tt:GetItem()
  local id = itemId(link)
  if not id then return end
  local ok, total, places = pcall(count, id)
  if not ok or not total or total <= 0 then return end
  local bits = {}
  for _, p in ipairs(places) do
    bits[#bits + 1] = (p.who and (p.who .. "'s ") or "") .. p.where .. ": " .. p.n
  end
  tt:AddDoubleLine("|cff9be29bEbonhold Total:|r", ("|cffffffff%d|r (%s)"):format(total, table.concat(bits, ", ")))
  tt:Show()
end

for _, name in ipairs({ "GameTooltip", "ItemRefTooltip" }) do
  local tt = rawget(_G, name)
  if tt and tt.HookScript then tt:HookScript("OnTooltipSetItem", addHoldings) end
end
