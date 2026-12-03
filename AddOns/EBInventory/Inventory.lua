-- Ebonhold Inventory: what every character of this account holds, and what of it is soulbound.
-- Read-only: it reads your bags, worn gear and bank, and listens to the Extended / Warband Bank packet the
-- server sends Ebonhold's bank window (hooksecurefunc - their window works exactly as before). It never moves
-- anything and never sends anything to the server.
--
-- Saved (EBInventoryDB):
--   chars["Name - Realm"] = { class, level, at,
--     worn/bags/bank/ext = { [itemId] = count },
--     bound = { [itemId] = count }     soulbound pieces in worn/bags/bank (worn gear is always bound)
--     gear  = { { "item:id:ench:g1:g2:g3:g4:suffix", where, bound }, ... }   equipment only, for builds }
--   warband = { items = { [itemId] = count }, gold, at }    the Warband Bank belongs to the whole account
--   bop = { [itemId] = true / false }                        "Binds when picked up", for the Extended Bank
--
-- For other addons (EBInventory):
--   Count(id)          -> total, places   places = { { where, who (nil = this character), n, bound }, ... }
--   CountFor(id, who)  -> how many `who` (a "Name - Realm" key or a name; default this character) can use:
--                         its own, the Warband Bank, and what other characters hold that is not soulbound
--   Describe(id)       -> total, "bags 20, Testalt's bank 40, Warband Bank 5"
--   Chars()            -> { { key, name, class, level, at }, ... } this character first
--   Gear(who)          -> that character's equipment list (see gear above)
--   OnChange(fn)       -> fn() after a reading changed (throttled)
local ADDON = ...
EBInventory = EBInventory or {}
local API = EBInventory
API.version = "1.0.0"

local WHERE = { worn = "worn", bags = "bags", bank = "bank", ext = "Extended Bank" }
local PARTS = { "worn", "bags", "bank", "ext" }

local me
local function key()
  if not me then me = (UnitName("player") or "?") .. " - " .. (GetRealmName() or "?") end
  return me
end
local function nameOf(k) return (tostring(k):match("^(.-) %- ")) or k end

local function db()
  EBInventoryDB = EBInventoryDB or {}
  local d = EBInventoryDB
  d.chars = d.chars or {}
  d.warband = d.warband or {}
  d.bop = d.bop or {}
  local c = d.chars[key()] or {}
  d.chars[key()] = c
  return d, c
end
API.DB = db

local function linkId(link) return tonumber(tostring(link or ""):match("item:(%-?%d+)")) end
local function itemString(link) return tostring(link or ""):match("(item:[%-%d:]+)") end

local function isGear(link)
  local loc = select(9, GetItemInfo(link))
  return loc and loc ~= "" and loc ~= "INVTYPE_BAG" and loc ~= "INVTYPE_QUIVER" and loc ~= "INVTYPE_AMMO"
end

-- ---------------------------------------------------------------- soulbound, read from a hidden tooltip
local tip
local function lines(fill)
  if not tip then
    tip = CreateFrame("GameTooltip", "EBInventoryScanTip", nil, "GameTooltipTemplate")
  end
  tip:SetOwner(WorldFrame or UIParent, "ANCHOR_NONE")
  tip:ClearLines()
  local ok = pcall(fill, tip)
  local out = {}
  if ok then
    for i = 2, math.min(tip:NumLines() or 0, 6) do
      local fs = _G["EBInventoryScanTipTextLeft" .. i]
      local t = fs and fs:GetText()
      if t then out[#out + 1] = t end
    end
  end
  tip:Hide()
  return out
end
local function has(list, text)
  if not text then return false end
  for _, t in ipairs(list) do if t == text then return true end end
  return false
end
local SOULBOUND = function() return ITEM_SOULBOUND or "Soulbound" end
local BOP = function() return ITEM_BIND_ON_PICKUP or "Binds when picked up" end

-- one slot: is the item there soulbound? (bag -1 is the bank's own slots)
local function slotBound(bag, slot)
  local l = lines(function(t)
    if bag == (BANK_CONTAINER or -1) then t:SetInventoryItem("player", BankButtonIDToInvSlotID(slot))
    else t:SetBagItem(bag, slot) end
  end)
  return has(l, SOULBOUND())
end

-- an item id in general: does it bind when picked up? (nil while the game doesn't know the item yet)
function API.IsBoP(id)
  local d = db()
  if d.bop[id] ~= nil then return d.bop[id] end
  if not GetItemInfo(id) then return nil end
  local l = lines(function(t) t:SetHyperlink("item:" .. id) end)
  if #l == 0 then return nil end
  d.bop[id] = has(l, BOP()) or has(l, SOULBOUND())
  return d.bop[id]
end

-- ---------------------------------------------------------------- reading
-- Equipment is checked slot by slot (a Bind-on-Equip piece is bound once worn); other things once per link.
local slotCache, linkCache = {}, {}
local function readContainers(bags, where, c, bound, gear)
  local t = {}
  for _, bag in ipairs(bags) do
    for slot = 1, GetContainerNumSlots(bag) or 0 do
      local link = GetContainerItemLink(bag, slot)
      local id = linkId(link)
      if id then
        local _, count = GetContainerItemInfo(bag, slot)
        count = count or 1
        t[id] = (t[id] or 0) + count
        local s, b = itemString(link), nil
        if isGear(link) then
          local ck = bag .. ":" .. slot
          local hit = slotCache[ck]
          if hit and hit[1] == s then b = hit[2] else b = slotBound(bag, slot); slotCache[ck] = { s, b } end
          gear[#gear + 1] = { s, where, b }
        else
          b = linkCache[s]
          if b == nil then b = slotBound(bag, slot); linkCache[s] = b end
        end
        if b then bound[id] = (bound[id] or 0) + count end
      end
    end
  end
  return t
end

local function withoutPart(c, part)
  local gear = {}
  for _, g in ipairs(c.gear or {}) do if g[2] ~= part then gear[#gear + 1] = g end end
  return gear
end

local function recountBound(c)
  -- bound = worn (all) + whatever bags/bank readings marked; kept per part so one part can be re-read alone
  local b = {}
  for id, n in pairs(c.worn or {}) do b[id] = (b[id] or 0) + n end
  for _, part in ipairs({ "bags", "bank" }) do
    for id, n in pairs((c.boundIn or {})[part] or {}) do b[id] = (b[id] or 0) + n end
  end
  c.bound = b
end

function API.ReadBags()
  local _, c = db()
  local bound, gear = {}, withoutPart(withoutPart(c, "bags"), "worn")
  local bags = {}
  for b = 0, NUM_BAG_SLOTS or 4 do bags[#bags + 1] = b end
  c.bags = readContainers(bags, "bags", c, bound, gear)
  c.boundIn = c.boundIn or {}
  c.boundIn.bags = bound
  local w = {}
  for slot = 1, 19 do
    local link = GetInventoryItemLink("player", slot)
    local id = linkId(link)
    if id then
      w[id] = (w[id] or 0) + 1
      gear[#gear + 1] = { itemString(link), "worn", true, slot }
    end
  end
  c.worn, c.gear = w, gear
  c.class = select(2, UnitClass("player"))
  c.level = UnitLevel("player")
  c.at = time()
  recountBound(c)
end

local atBank = false
function API.ReadBank()
  if not atBank then return end
  local _, c = db()
  local bags = { BANK_CONTAINER or -1 }
  for b = (NUM_BAG_SLOTS or 4) + 1, (NUM_BAG_SLOTS or 4) + (NUM_BANKBAGSLOTS or 7) do bags[#bags + 1] = b end
  local bound, gear = {}, withoutPart(c, "bank")
  c.bank = readContainers(bags, "bank", c, bound, gear)
  c.boundIn = c.boundIn or {}
  c.boundIn.bank = bound
  c.gear, c.bankAt = gear, time()
  recountBound(c)
end

-- ---------------------------------------------------------------- Extended Bank and Warband Bank
-- Packet layout as in Ebonhold's extBank.lua: kind, ?, bag count, [bags], cell count, cells, store, gold, open.
local model = { [0] = {}, [1] = {} }        -- store -> [bag][slot] = { itemId, count, enchant }
local function parse(hex)
  local b, n = {}, 0
  for i = 1, #hex, 2 do n = n + 1; b[n] = tonumber(hex:sub(i, i + 1), 16) or 0 end
  local p = 1
  local function u8() local v = b[p] or 0; p = p + 1; return v end
  local function u16() local v = (b[p] or 0) + (b[p + 1] or 0) * 256; p = p + 2; return v end
  local function u32() local v = (b[p] or 0) + (b[p + 1] or 0) * 256 + (b[p + 2] or 0) * 65536 + (b[p + 3] or 0) * 16777216; p = p + 4; return v end
  local kind = u8(); u8(); local nBags = u8()
  if kind == 0 then for _ = 1, nBags do u8(); u32(); u32(); u8() end end
  local cells = {}
  for _ = 1, u16() do
    local bag, slot, id, count = u8(), u8(), u32(), u32()
    u32(); local ench = u32(); u32(); u8()
    cells[#cells + 1] = { bag - 20, slot, id, count, ench }
  end
  local store, gold = 0, nil
  if p <= n then
    store = u8()
    if p + 7 <= n then local lo, hi = u32(), u32(); gold = lo + hi * 4294967296 end
  end
  return kind, cells, store, gold
end
API.ParsePacket = parse

local changed
function API.OnPacket(hex)
  if type(hex) ~= "string" or #hex < 8 then return end
  local ok, kind, cells, store, gold = pcall(parse, hex)
  if not ok then return end
  local m = model[store] or {}
  model[store] = m
  if kind == 0 then for k in pairs(m) do m[k] = nil end end
  for _, cell in ipairs(cells) do
    m[cell[1]] = m[cell[1]] or {}
    m[cell[1]][cell[2]] = cell[3] ~= 0 and { cell[3], cell[4], cell[5] } or nil
  end
  local d, c = db()
  local t, gear = {}, (store == 0) and withoutPart(c, "ext") or nil
  for _, page in pairs(m) do
    for _, e in pairs(page) do
      t[e[1]] = (t[e[1]] or 0) + (e[2] or 1)
      if gear and GetItemInfo(e[1]) and isGear("item:" .. e[1]) then
        gear[#gear + 1] = { "item:" .. e[1] .. ":" .. (e[3] or 0), "ext" }
      end
    end
  end
  if store == 1 then
    d.warband.items, d.warband.at = t, time()
    if gold then d.warband.gold = gold end
  else
    c.ext, c.extAt, c.gear = t, time(), gear
  end
  changed()
end

-- ---------------------------------------------------------------- questions
local function boundAmount(c, id, part)
  -- how many of `id` in this part of a character are soulbound
  if part == "worn" then return (c.worn or {})[id] or 0 end
  if part == "ext" then
    local bop = API.IsBoP(id)
    if bop == false then return 0 end
    return (c.ext or {})[id] or 0          -- bound, or not known yet: count it as bound (never lend what you can't)
  end
  return math.min(((c.boundIn or {})[part] or {})[id] or 0, (c[part] or {})[id] or 0)
end

function API.Count(id)
  id = tonumber(id)
  if not id then return 0, {} end
  local d = db()
  local total, places = 0, {}
  for k, c in pairs(d.chars) do
    local who = k ~= key() and nameOf(k) or nil
    for _, part in ipairs(PARTS) do
      local n = c[part] and c[part][id]
      if n and n > 0 then
        total = total + n
        places[#places + 1] = { where = WHERE[part], who = who, n = n, bound = boundAmount(c, id, part) }
      end
    end
  end
  local w = d.warband.items and d.warband.items[id]
  if w and w > 0 then total = total + w; places[#places + 1] = { where = "Warband Bank", n = w, bound = 0 } end
  local ORDER = { worn = 1, bags = 2, bank = 3, ["Extended Bank"] = 4 }
  local function group(p) return p.where == "Warband Bank" and 3 or (p.who and 2 or 1) end
  table.sort(places, function(a, b)
    local ga, gb = group(a), group(b)
    if ga ~= gb then return ga < gb end
    if (a.who or "") ~= (b.who or "") then return (a.who or "") < (b.who or "") end
    return (ORDER[a.where] or 5) < (ORDER[b.where] or 5)
  end)
  return total, places
end

local function resolve(who)
  local d = db()
  if who == nil then return key() end
  if d.chars[who] then return who end
  for k in pairs(d.chars) do if nameOf(k) == who then return k end end
  return who
end

function API.CountFor(id, who)
  id = tonumber(id)
  if not id then return 0 end
  local d = db()
  local mine = resolve(who)
  local n = (d.warband.items or {})[id] or 0
  for k, c in pairs(d.chars) do
    for _, part in ipairs(PARTS) do
      local have = c[part] and c[part][id] or 0
      if have > 0 then
        n = n + (k == mine and have or math.max(0, have - boundAmount(c, id, part)))
      end
    end
  end
  return n
end

function API.Describe(id)
  local total, places = API.Count(id)
  local bits = {}
  for _, p in ipairs(places) do bits[#bits + 1] = (p.who and (p.who .. "'s ") or "") .. p.where .. " " .. p.n end
  return total, table.concat(bits, ", ")
end

function API.Chars()
  local d = db()
  local out = {}
  for k, c in pairs(d.chars) do
    out[#out + 1] = { key = k, name = nameOf(k), class = c.class, level = c.level, at = c.at }
  end
  table.sort(out, function(a, b)
    if (a.key == key()) ~= (b.key == key()) then return a.key == key() end
    return a.key < b.key
  end)
  return out
end

function API.Gear(who)
  local c = db().chars[resolve(who)]
  return c and c.gear or {}
end

local listeners = {}
function API.OnChange(fn) listeners[#listeners + 1] = fn end

-- ---------------------------------------------------------------- Bagster Plus kept this before
local function migrate()
  local d = db()
  local old = rawget(_G, "EBBagsterInvDB")
  if d.migrated or type(old) ~= "table" then return end
  for k, oc in pairs(old.chars or {}) do
    local c = d.chars[k] or {}
    d.chars[k] = c
    for _, part in ipairs({ "worn", "bags", "bank" }) do c[part] = c[part] or oc[part] end
    c.ext = c.ext or oc.ext
  end
  if old.warband and old.warband.items and not d.warband.items then
    d.warband.items, d.warband.at = old.warband.items, old.warband.at
  end
  d.migrated = date("%Y-%m-%d")
end

-- ---------------------------------------------------------------- when
local pending, notify = false, false
local ev = CreateFrame("Frame")
function changed() notify = true end
local waited = 0
ev:SetScript("OnUpdate", function(_, el)
  waited = waited + el
  if waited < 2 then return end
  waited = 0
  if pending then
    pending = false
    pcall(API.ReadBags); pcall(API.ReadBank)
    notify = true
  end
  if notify then
    notify = false
    for _, fn in ipairs(listeners) do pcall(fn) end
  end
end)

local hooked = false
local function hook()
  if hooked or type(rawget(_G, "ExtBank_OnPacket")) ~= "function" then return end
  hooksecurefunc("ExtBank_OnPacket", API.OnPacket)
  hooked = true
end

for _, e in ipairs({ "PLAYER_LOGIN", "PLAYER_ENTERING_WORLD", "BAG_UPDATE", "BANKFRAME_OPENED", "BANKFRAME_CLOSED",
                     "PLAYERBANKSLOTS_CHANGED", "UNIT_INVENTORY_CHANGED", "PLAYER_LEVEL_UP", "PLAYER_LOGOUT" }) do
  ev:RegisterEvent(e)
end
ev:SetScript("OnEvent", function(_, event, arg1)
  if event == "PLAYER_LOGIN" then
    migrate(); hook(); pcall(API.ReadBags); notify = true
  elseif event == "PLAYER_ENTERING_WORLD" then hook()
  elseif event == "BANKFRAME_OPENED" then atBank = true; pcall(API.ReadBank); notify = true
  elseif event == "BANKFRAME_CLOSED" then atBank = false      -- can't be read any more: keep the last reading
  elseif event == "PLAYER_LOGOUT" then pcall(API.ReadBags)
  elseif event == "UNIT_INVENTORY_CHANGED" and arg1 ~= "player" then return
  else pending = true end
end)
