-- Ebonhold Collector 1.9.0 (WoW 3.3.5a)
--
-- Click the minimap icon (or type /ebdb) -> it collects -> click "Save now".
-- WoW only writes an addon's data when the UI reloads or you log out, so
-- "Save now" reloads the UI. The file is then:
--   <WoW>\WTF\Account\<ACCOUNT NAME>\SavedVariables\EbonholdCollector.lua
--
-- Safe: it only reads what your game already shows or has cached, sends
-- nothing anywhere, changes no settings, and never asks the server for items.
-- It also records quietly while you play (tooltips, loot, targets, vendors,
-- trainers, profession windows), so every click saves more.

local ADDON = "EbonholdCollector"
local loadItems                          -- defined further down
local DB
-- Items are kept as one compact text line each and saved into companion addons' files
-- (EbonholdCollector_Data1; Data2-4 came with older versions and are still read when installed). WoW can't load one very big save file (it drops it with "memory
-- allocation error"), so a file gets at most PER_FILE items before the next installed part is used. One part holds
-- the focused list; any part may be missing. Since 1.7 the list is focused (endgame gear and its Torment
-- copies, gems, enchanting items; under 20,000 readings) and readings of items off the list are dropped at save.
local ITEMS, nitems = {}, 0              -- item id -> packed line
local PARTS = {}                         -- companion files installed and loaded (any of 1-4, in order)
local PER_FILE = 12000                   -- items per save file: ~3 MB, far from what made the game drop files
local BUCKETS_OK = false                 -- at least EbonholdCollector_Data1 is installed and loaded
local MAX_TIP_LINES = 30
local CHUNK = 250                       -- cached items checked per frame during a collect

local function say(msg) DEFAULT_CHAT_FRAME:AddMessage("|cff9b59ffEbonhold Collector:|r " .. msg) end
local function count(t) local n = 0 for _ in pairs(t or {}) do n = n + 1 end return n end
local function group()
  local raid = GetNumRaidMembers()
  if raid > 0 then return raid end
  return GetNumPartyMembers() + 1
end

local function npcID(guid)
  -- 3.3.5 creature/vehicle GUID: 0xF130/0xF150 + npc id in hex digits 9-12
  if not guid then return nil end
  local kind = tonumber(guid:sub(5, 5), 16)
  if kind and (kind % 8 == 3 or kind % 8 == 5) then return tonumber(guid:sub(9, 12), 16) end
  return nil
end

-- Hidden tooltip for reading item and buff text
local tip = CreateFrame("GameTooltip", "EbonholdCollectorTip", nil, "GameTooltipTemplate")
tip:SetOwner(WorldFrame, "ANCHOR_NONE")
local function tipLines()
  local out = {}
  local n = math.min(tip:NumLines() or 0, MAX_TIP_LINES)
  for i = 2, n do
    local l = _G["EbonholdCollectorTipTextLeft" .. i]
    local r = _G["EbonholdCollectorTipTextRight" .. i]
    local t = l and l:GetText()
    if t and t ~= "" then
      local rt = r and r:IsShown() and r:GetText()
      if rt and rt ~= "" then t = t .. "\t" .. rt end
      out[#out + 1] = t
    end
  end
  return out
end

------------------------------------------------------------------ items
-- One item = "id;quality;ilvl;reqlevel;equip;class;subclass;sockets;scan date" + "\n" + name + "\n" + tooltip lines
local function packItem(id, name, q, ilvl, req, class, sub, equip, sockets, lines, seen)
  local sk = {}
  for c, n in pairs(sockets or {}) do sk[#sk + 1] = c .. n end
  table.sort(sk)
  local out = { table.concat({ id, q or "", ilvl or "", req or "", equip or "", class or "", sub or "",
                               table.concat(sk, ","), seen or date("%Y%m%d") }, ";"), name or "" }
  for _, l in ipairs(lines or {}) do out[#out + 1] = (tostring(l):gsub("\n", " ")) end
  return table.concat(out, "\n")
end
local function itemHead(packed)          -- quality, equip slot, sockets
  local q, equip, sk = packed:match("^%d+;([^;]*);[^;]*;[^;]*;([^;]*);[^;]*;[^;]*;([^;\n]*)")
  return tonumber(q), equip, sk
end

local SOCKETS = { EMPTY_SOCKET_RED = "red", EMPTY_SOCKET_YELLOW = "yellow", EMPTY_SOCKET_BLUE = "blue",
                  EMPTY_SOCKET_META = "meta", EMPTY_SOCKET_PRISMATIC = "prismatic" }
local BONUS = "^" .. (ITEM_SOCKET_BONUS or "Socket Bonus: %s"):gsub("%%s", "(.+)")

-- Returns true if the item was new
local function recordItem(link, force)
  if not DB or not link then return false end
  local id = tonumber(link) or tonumber(tostring(link):match("item:(%-?%d+)"))
  if not id or id <= 0 then return false end
  local had = ITEMS[id]
  if type(link) == "string" and had then
    -- Enchant and gems on a real copy (shows which enchant/gem ids are in use)
    local ench, g1, g2, g3, g4 = link:match("item:%-?%d+:(%-?%d*):(%-?%d*):(%-?%d*):(%-?%d*):(%-?%d*)")
    ench = tonumber(ench) or 0
    local o = DB.owned[id]
    if ench > 0 then o = o or {}; o.enchants = o.enchants or {}; o.enchants[ench] = true end
    for _, g in ipairs({ g1, g2, g3, g4 }) do
      g = tonumber(g) or 0
      if g > 0 then o = o or {}; o.gem_enchants = o.gem_enchants or {}; o.gem_enchants[g] = true end
    end
    DB.owned[id] = o
  end
  if had and not force then return false end
  -- GetItemInfo only answers for items the client has cached; it doesn't ask the server
  local name, ilink, quality, ilvl, reqlvl, class, subclass, _, equip = GetItemInfo(id)
  if not name then return false end
  local stats = GetItemStats and GetItemStats(ilink)
  local sockets
  if stats then
    for k, n in pairs(stats) do
      if SOCKETS[k] then sockets = sockets or {}; sockets[SOCKETS[k]] = n end
    end
  end
  tip:ClearLines()
  tip:SetHyperlink(ilink)
  ITEMS[id] = packItem(id, name, quality, ilvl, reqlvl, class, subclass, equip, sockets, tipLines())
  if not had then nitems = nitems + 1 end
  if DB.slow_none then DB.slow_none[id] = nil end
  return true
end

local function scanBagsAndGear()
  for bag = -1, 11 do                                    -- bags and bank (bank only while open)
    local n = GetContainerNumSlots(bag) or 0
    for slot = 1, n do
      local link = GetContainerItemLink(bag, slot)
      if link then recordItem(link) end
    end
  end
  for slot = 1, 19 do
    local link = GetInventoryItemLink("player", slot)
    if link then recordItem(link) end
  end
end

------------------------------------------------------------------ Torment level
-- Read from Project Ebonhold's own addon (read-only): the level that applies right now -
-- inside an instance running at another Torment, that instance's level. 0 = Normal.
-- Falls back to /ebdb torment <n> when the server hasn't told the addon yet (just after /reload).
local function currentTorment()
  local hs = ProjectEbonhold and ProjectEbonhold.HardmodeService
  if hs and hs.GetEffectiveDifficulty and (not hs.IsDifficultyKnown or hs.IsDifficultyKnown()) then
    local ok, tier = pcall(hs.GetEffectiveDifficulty)
    if ok and tonumber(tier) then return math.max(0, tonumber(tier) - 1), "auto" end
  end
  return DB.torment or 0, DB.torment and "manual" or "unknown"
end

------------------------------------------------------------------ bosses and elites
local function recordUnit(unit)
  if not DB or not UnitExists(unit) or UnitIsPlayer(unit) or UnitPlayerControlled(unit) then return end
  local id = npcID(UnitGUID(unit))
  if not id then return end
  local cls = UnitClassification(unit)
  local inInst, instType = IsInInstance()
  if not inInst and cls ~= "worldboss" and cls ~= "rareelite" then return end
  local iname, _, diff, diffName, maxPlayers = GetInstanceInfo()
  local torment, tsrc = currentTorment()
  local realm = GetRealmName() or ""
  local key = table.concat({ id, iname or "", diff or 0, torment, group(), realm }, "|")
  local hp = UnitHealthMax(unit) or 0
  local e = DB.creatures[key]
  if not e then
    e = { npc = id, name = UnitName(unit), instance = iname, type = instType, difficulty = diff,
          difficulty_name = diffName, max_players = maxPlayers, torment = torment, torment_source = tsrc, group = group(),
          class = cls, level = UnitLevel(unit), hp = hp, power = UnitPowerMax(unit), first = time(), realm = realm }
    DB.creatures[key] = e
  elseif hp > (e.hp or 0) then
    e.hp = hp                                           -- keep the highest seen
  end
  e.last = time()
end

------------------------------------------------------------------ buffs (Echoes and other server buffs)
local function recordAuras()
  if not DB then return end
  for i = 1, 40 do
    local name, rank, icon, stacks, _, duration, _, caster, _, _, spellId = UnitAura("player", i, "HELPFUL")
    if not name then break end
    local key = spellId or name
    if not DB.auras[key] then
      tip:ClearLines()
      tip:SetUnitAura("player", i, "HELPFUL")
      DB.auras[key] = { name = name, spell = spellId, rank = rank, icon = icon and icon:match("([^\\]+)$"),
                        stacks = stacks, duration = duration, mine = caster == "player",
                        text = tipLines(), first = time() }
    end
  end
end

------------------------------------------------------------------ trainers, professions, vendors
local function recordTrainer()
  if not DB or not GetNumTrainerServices then return end
  local npc = npcID(UnitGUID("npc"))
  local t = { npc = npc, name = UnitName("npc"), when = time(), services = {} }
  for i = 1, GetNumTrainerServices() do
    local name, rank, kind = GetTrainerServiceInfo(i)
    if name and kind ~= "header" then
      local skill, skillRank = GetTrainerServiceSkillReq(i)
      local link = GetTrainerServiceItemLink and GetTrainerServiceItemLink(i)
      t.services[#t.services + 1] = { name = name, rank = rank, skill = skill, skill_rank = skillRank,
        level = GetTrainerServiceLevelReq(i), cost = GetTrainerServiceCost(i),
        item = link and tonumber(link:match("item:(%d+)")) }
    end
  end
  t.realm = GetRealmName()
  DB.trainers[tostring(npc or UnitName("npc") or "?")] = t
end

local function recordTradeSkill()
  if not DB then return end
  local line, rank, maxRank = GetTradeSkillLine()
  if not line or line == "UNKNOWN" then return end
  local old = DB.professions[line]
  if old and old.n == GetNumTradeSkills() and old.rank == rank and time() - (old.when or 0) < 600 then return end
  local p = { rank = rank, max = maxRank, when = time(), recipes = {} }
  for i = 1, GetNumTradeSkills() do
    local name, kind = GetTradeSkillInfo(i)
    if name and kind ~= "header" then
      local rlink = GetTradeSkillRecipeLink and GetTradeSkillRecipeLink(i)
      local ilink = GetTradeSkillItemLink(i)
      local lo, hi = GetTradeSkillNumMade(i)
      local r = { name = name, color = kind, spell = rlink and tonumber(rlink:match("enchant:(%d+)")),
                  item = ilink and tonumber(ilink:match("item:(%d+)")),
                  made = (lo ~= hi) and (lo .. "-" .. hi) or lo, reagents = {} }
      for j = 1, GetTradeSkillNumReagents(i) do
        local rname, _, need = GetTradeSkillReagentInfo(i, j)
        r.reagents[#r.reagents + 1] = { rname, need }
      end
      p.recipes[#p.recipes + 1] = r
    end
  end
  p.n = GetNumTradeSkills()
  DB.professions[line] = p
  say(line .. ": " .. #p.recipes .. " recipes recorded.")
end

local function recordVendor()
  if not DB then return end
  local npc = npcID(UnitGUID("npc"))
  local v = { npc = npc, name = UnitName("npc"), zone = GetRealZoneText(), when = time(), items = {} }
  for i = 1, GetMerchantNumItems() do
    local name, _, price, qty, avail, _, extCost = GetMerchantItemInfo(i)
    local link = GetMerchantItemLink(i)
    if link then recordItem(link) end
    local row = { item = link and tonumber(link:match("item:(%d+)")), name = name, price = price, qty = qty }
    if avail and avail ~= -1 then row.limited = avail end
    if extCost and GetMerchantItemCostInfo then
      local honor, arena, n = GetMerchantItemCostInfo(i)
      if honor and honor > 0 then row.honor = honor end
      if arena and arena > 0 then row.arena = arena end
      row.cost = {}
      for j = 1, n or 0 do
        local _, value, clink = GetMerchantItemCostItem(i, j)
        row.cost[#row.cost + 1] = { clink and tonumber(clink:match("item:(%d+)")), value }
      end
    end
    v.items[#v.items + 1] = row
  end
  v.realm = GetRealmName()
  DB.vendors[tostring(npc or name or "?")] = v
end

------------------------------------------------------------------ collect + save
local sweep                              -- running collect: { i = position, new = count }
local pending = {}                       -- work to do on the next tick

StaticPopupDialogs["EBONHOLD_COLLECTOR_SAVE"] = {
  text = "Ebonhold Collector\n\n%s\n\nSave now? This reloads your UI (takes a few seconds).",
  button1 = "Save now", button2 = "Later",
  OnAccept = function() ReloadUI() end,
  timeout = 0, whileDead = true, hideOnEscape = true,
}

local function summary()
  return ("%d items (%d with sockets), %d boss/elite records, %d buffs, %d trainers, %d professions, %d vendors")
    :format(nitems, DB.socketed or 0, count(DB.creatures), count(DB.auras), count(DB.trainers),
            count(DB.professions), count(DB.vendors))
end

local function finishCollect()
  local socketed = 0
  for _, s in pairs(ITEMS) do local _, _, sk = itemHead(s) if sk and sk ~= "" then socketed = socketed + 1 end end
  DB.socketed = socketed
  DB.collected_at = date("%Y-%m-%d %H:%M:%S")
  DB.collected_by = (UnitName("player") or "?") .. " - " .. (GetRealmName() or "?")
  local msg = ("Found %d new items.\nTotal: %s."):format(sweep.new, summary())
  sweep = nil
  say(msg:gsub("\n", " "))
  StaticPopup_Show("EBONHOLD_COLLECTOR_SAVE", msg)
end

------------------------------------------------------------------ slow scan (opt-in)
-- Asks the server about items your game hasn't seen yet, one at a time, at an even pace
-- (never in bursts): 5 per second by default, /ebdb slow <1-20> to change it. Never in
-- combat, in instances or while dead. Gear comes first in the item list. It remembers
-- where it stopped, and the rate, across sessions.
local SLOW_DEFAULT, SLOW_MAX, SLOW_TESTED = 5, 20, 10   -- above 10/sec hasn't been tried on Ebonhold
local slow = { t = 0, asked = {}, force = {} }   -- force: check-list items to record again
local function slowRate()
  local r = tonumber(DB and DB.slow_rate) or SLOW_DEFAULT
  return math.max(1, math.min(SLOW_MAX, r))
end

local function slowBusy()
  return UnitAffectingCombat("player") or IsInInstance() or UnitIsDeadOrGhost("player")
end

-- The scan list: the item list, then Torment copies of good items that only the game files
-- have (queued while scanning: a rare or better piece of gear gets its Torment 1-4 copies checked too)
-- ItemIDs.lua comes from Ebonhold DB; until it is there (or if it was deleted) the list is simply empty
if type(rawget(_G, "EbonholdCollectorIDs")) ~= "table" then EbonholdCollectorIDs = {} end
local function slowLen() return #EbonholdCollectorIDs + #(DB.slow_more or {}) end
local function slowAt(pos)
  local n = #EbonholdCollectorIDs
  if pos <= n then return EbonholdCollectorIDs[pos] end
  return DB.slow_more and DB.slow_more[pos - n]
end
local function queueBands(id)
  local bands = EbonholdCollectorBands and EbonholdCollectorBands[id]
  local s = ITEMS[id]
  if not bands or not s then return end
  local q, equip = itemHead(s)
  if (q or 0) < 3 or not equip or equip == "" then return end
  DB.slow_queued = DB.slow_queued or {}
  if DB.slow_queued[id] then return end
  DB.slow_queued[id] = true
  DB.slow_more = DB.slow_more or {}
  for b in bands:gmatch("%d") do table.insert(DB.slow_more, tonumber(b) * 1000000 + id) end
end

local function slowTick(elapsed)
  if not DB or not DB.slow_on then return end
  slow.t = slow.t + elapsed
  if slow.t < 1 / slowRate() then return end
  slow.t = 0
  if slowBusy() then return end
  -- First pick up answers to earlier questions
  for id in pairs(slow.asked) do
    local force = slow.force[id]
    if recordItem(id, force) then
      DB.slow_found = (DB.slow_found or 0) + 1; queueBands(id)
      slow.asked[id], slow.force[id] = nil, nil
    elseif ITEMS[id] and not force then slow.asked[id] = nil
    elseif GetTime() - slow.asked[id] > 30 then
      slow.asked[id], slow.force[id] = nil, nil
      if not force then DB.slow_none[id] = true end   -- the server didn't answer: skipped on later scans
    end
  end
  -- A check list from Ebonhold DB (items to look at again after a patch) goes first, once
  local chk = EbonholdCollectorCheck
  if chk and chk.id and chk.items and DB.check_done ~= chk.id then
    if DB.check_id ~= chk.id then DB.check_id, DB.check_pos = chk.id, 0 end
    local cpos, cb = DB.check_pos or 0, 40
    while cpos < #chk.items do
      cb = cb - 1
      if cb < 0 then DB.check_pos = cpos return end
      cpos = cpos + 1
      local id = chk.items[cpos]
      if GetItemInfo(id) then
        recordItem(id, true)               -- refreshed from the game's item cache
      else
        tip:ClearLines()
        tip:SetHyperlink("item:" .. id)    -- not cached: ask the server
        slow.asked[id], slow.force[id] = GetTime(), true
        DB.check_pos = cpos
        return
      end
    end
    DB.check_pos = cpos
    if next(slow.force) then return end    -- wait for the last answers from the server
    DB.check_done = chk.id
    say(("Check list done (%d items). The normal scan continues; click the icon and Save when you like."):format(#chk.items))
  end
  local pos, budget = DB.slow_pos or 0, 40
  while pos < slowLen() do
    budget = budget - 1
    if budget < 0 then DB.slow_pos = pos return end   -- keep each frame light
    pos = pos + 1
    local id = slowAt(pos)
    if ITEMS[id] then queueBands(id)
    elseif DB.slow_none[id] and not DB.slow_retry then
      -- no answer last time: skip (/ebdb slow retry asks these again)
    else
      if not GetItemInfo(id) then
        tip:ClearLines()
        tip:SetHyperlink("item:" .. id)      -- the game asks the server for this item
        slow.asked[id] = GetTime()
        DB.slow_pos = pos
        return
      end
      recordItem(id)
      queueBands(id)
    end
  end
  DB.slow_pos = pos
  if next(slow.asked) then return end     -- wait for the last answers (up to 30 sec)
  DB.slow_on = nil
  DB.slow_retry = nil
  say("Slow scan finished: every known item has been checked. Click the icon and Save.")
end

local function slowToggle(rate, retry)
  if retry then
    DB.slow_retry, DB.slow_pos, DB.slow_on = true, 0, false
  end
  if rate then
    DB.slow_rate = math.max(1, math.min(SLOW_MAX, math.floor(rate)))
    if DB.slow_rate > SLOW_TESTED then
      say("|cffffa000" .. DB.slow_rate .. "/sec is faster than what's been tried on this server (10). If you get disconnected, go back to /ebdb slow 10.|r")
    end
    DB.slow_on = false                     -- the toggle below switches it on
  end
  DB.slow_on = not DB.slow_on
  if DB.slow_on then
    if (DB.slow_pos or 0) >= slowLen() then DB.slow_pos = 0 end
    local left = slowLen() - (DB.slow_pos or 0)
    say(("Slow scan on: %d items per second (%d / %d, about %d min left). Pauses in combat and instances. /ebdb slow to stop, /ebdb slow <1-%d> for another speed.")
      :format(slowRate(), DB.slow_pos or 0, slowLen(), math.ceil(left / slowRate() / 60), SLOW_MAX))
  else
    say("Slow scan paused at " .. (DB.slow_pos or 0) .. " / " .. slowLen() .. ".")
  end
end

local function startCollect()
  if not DB then return end
  if sweep then say("Already collecting - " .. sweep.i .. " / " .. #EbonholdCollectorIDs) return end
  scanBagsAndGear()
  recordAuras()
  recordUnit("target"); recordUnit("focus")
  for i = 1, 4 do recordUnit("boss" .. i) end
  if MerchantFrame and MerchantFrame:IsShown() then recordVendor() end
  if ClassTrainerFrame and ClassTrainerFrame:IsShown() then pending.trainer = GetTime() end
  if TradeSkillFrame and TradeSkillFrame:IsShown() then pending.trade = GetTime() end
  sweep = { i = 0, new = 0 }
  say("Collecting... (" .. #EbonholdCollectorIDs .. " known items to check against your game cache)")
  if #EbonholdCollectorIDs == 0 then
    say("|cffffa000No item list yet: in Ebonhold DB, Settings > Maintenance, press \"Send to the Collector\" (or let it update), then /reload.|r")
  end
end

------------------------------------------------------------------ minimap icon
local btn = CreateFrame("Button", "EbonholdCollectorMinimapButton", Minimap)
btn:SetWidth(31); btn:SetHeight(31)
btn:SetFrameStrata("MEDIUM"); btn:SetFrameLevel(8)
btn:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
local icon = btn:CreateTexture(nil, "BACKGROUND")
icon:SetTexture("Interface\\Icons\\INV_Misc_Book_09")
icon:SetWidth(20); icon:SetHeight(20); icon:SetPoint("TOPLEFT", 7, -5)
local border = btn:CreateTexture(nil, "OVERLAY")
border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
border:SetWidth(53); border:SetHeight(53); border:SetPoint("TOPLEFT")
btn:RegisterForClicks("LeftButtonUp", "RightButtonUp")
btn:RegisterForDrag("LeftButton")

local function placeButton()
  local a = math.rad((DB and DB.icon_angle) or 200)
  btn:ClearAllPoints()
  btn:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * 80, math.sin(a) * 80)
end
btn:SetScript("OnDragStart", function(self)
  self:SetScript("OnUpdate", function()
    local mx, my = Minimap:GetCenter()
    local cx, cy = GetCursorPosition()
    local s = Minimap:GetEffectiveScale()
    DB.icon_angle = math.deg(math.atan2(cy / s - my, cx / s - mx))
    placeButton()
  end)
end)
btn:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
btn:SetScript("OnClick", function(_, button)
  if button == "LeftButton" and IsShiftKeyDown() then
    slowToggle()
  elseif button == "RightButton" then
    local t, src = currentTorment()
    say(summary() .. ". Torment level: " .. (t > 0 and t or "Normal") .. " (" .. src .. ")")
  else
    startCollect()
  end
end)
btn:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_LEFT")
  GameTooltip:AddLine("Ebonhold Collector")
  GameTooltip:AddLine("Left-click: collect and save", 1, 1, 1)
  GameTooltip:AddLine("Right-click: what's collected so far", 1, 1, 1)
  GameTooltip:AddLine("Shift-click: slow scan " .. ((DB and DB.slow_on) and "|cff00ff00on|r" or "off")
    .. " (" .. ((DB and DB.slow_pos) or 0) .. " / " .. (DB and slowLen() or 0) .. ", " .. slowRate() .. "/sec)", 1, 1, 1)
  GameTooltip:AddLine("Drag: move this icon", 0.7, 0.7, 0.7)
  if DB then
    local t, src = currentTorment()
    GameTooltip:AddLine("Torment level: " .. (t > 0 and t or "Normal") .. (src == "auto" and " (from Project Ebonhold)" or "  (/ebdb torment <n>)"), 1, 0.5, 0.4)
  end
  GameTooltip:Show()
end)
btn:SetScript("OnLeave", function() GameTooltip:Hide() end)

------------------------------------------------------------------ events
local f = CreateFrame("Frame")
local wait = 0
f:SetScript("OnUpdate", function(_, elapsed)
  slowTick(elapsed)
  if sweep then                                          -- spread the cache check over frames
    local ids = EbonholdCollectorIDs
    local stop = math.min(sweep.i + CHUNK, #ids)
    for i = sweep.i + 1, stop do
      if recordItem(ids[i]) then sweep.new = sweep.new + 1 end
    end
    sweep.i = stop
    if stop >= #ids then finishCollect() end
  end
  wait = wait + elapsed
  if wait < 1 then return end
  wait = 0
  if pending.bags then pending.bags = nil; scanBagsAndGear() end
  if pending.auras then pending.auras = nil; recordAuras() end
  local t = GetTime()
  if pending.trade and t >= pending.trade then pending.trade = nil; recordTradeSkill() end
  if pending.trainer and t >= pending.trainer then pending.trainer = nil; recordTrainer() end
end)

-- Items from the 4 companion files (and older formats, converted once)
loadItems = function(fresh)
  PARTS = {}
  for k = 1, 4 do
    if IsAddOnLoaded and IsAddOnLoaded("EbonholdCollector_Data" .. k) then PARTS[#PARTS + 1] = k end
  end
  BUCKETS_OK = #PARTS > 0
  local function addPacked(list)
    for _, s in ipairs(list or {}) do
      local id = type(s) == "string" and tonumber(s:match("^(%d+);"))
      if id then ITEMS[id] = s end
    end
  end
  -- version 1.4 and older: a table per item
  for id, e in pairs(DB.items or {}) do
    if type(e) == "table" and e.name then
      ITEMS[id] = packItem(id, e.name, e.q, e.ilvl, e.req, e.class, e.sub, e.equip, e.sockets, e.tip, "")
      if e.enchants or e.gem_enchants then DB.owned[id] = { enchants = e.enchants, gem_enchants = e.gem_enchants } end
    elseif type(e) == "string" then
      ITEMS[id] = e
    end
  end
  DB.items = nil
  addPacked(DB.packed)                    -- used when the companion addons are missing
  local lost, removed = {}, 0
  for k = 1, 4 do                         -- every part still around (older versions used 4)
    local t = _G["EbonholdCollectorData" .. k]
    addPacked(type(t) == "table" and t or nil)
    local expected = DB.bucket_counts and DB.bucket_counts[k] or 0
    local loaded = IsAddOnLoaded and IsAddOnLoaded("EbonholdCollector_Data" .. k)
    if expected > 0 and loaded and (type(t) ~= "table" or #t == 0) then lost[#lost + 1] = k
    elseif expected > 0 and not loaded then removed = removed + expected end   -- folder removed on purpose
  end
  nitems = count(ITEMS)
  if fresh and nitems > 0 then
    print("|cffffa000Ebonhold Collector: the main save file couldn't be loaded (your items are fine). Scan progress and trainer/vendor data start over.|r")
  end
  if #lost > 0 then
    print("|cffff3030Ebonhold Collector: part " .. table.concat(lost, ", ") .. " of your saved items couldn't be loaded.|r")
    print("|cffff3030Before you log out or reload, copy WTF\\Account\\<name>\\SavedVariables\\EbonholdCollector*.lua somewhere safe.|r")
  end
  if removed > 0 and #lost == 0 then
    print(("|cff9be29bEbonhold Collector:|r a data part was removed - its %d items are read again while you scan."):format(removed))
  end
  if not BUCKETS_OK then
    print("|cffffa000Ebonhold Collector: the EbonholdCollector_Data1 addon is missing or disabled - items are saved in the main file, which can get too big. Install/enable it and restart the game.|r")
  end
end

-- Right before WoW writes the save files: spread the items over the 4 companion files
-- With the focused list (EbonholdCollectorFocused, written by Ebonhold DB), readings of items off the list are
-- dropped: low level gear and other things Ebonhold DB doesn't need. Items you own are kept.
local function pruneItems()
  if not (rawget(_G, "EbonholdCollectorFocused") and type(rawget(_G, "EbonholdCollectorIDs")) == "table") then return end
  if #EbonholdCollectorIDs == 0 then return end
  local keep = {}
  for _, id in ipairs(EbonholdCollectorIDs) do keep[id] = true end
  local chk = rawget(_G, "EbonholdCollectorCheck")
  for _, id in ipairs((type(chk) == "table" and chk.items) or {}) do keep[id] = true end
  for id in pairs(DB.owned or {}) do keep[id] = true end
  local dropped = 0
  for id in pairs(ITEMS) do
    if not (keep[id] or keep[id % 1000000]) then ITEMS[id] = nil; dropped = dropped + 1 end
  end
  if dropped > 0 then nitems = count(ITEMS) end
end

local function saveItems()
  if not DB then return end
  pruneItems()
  if BUCKETS_OK then
    local b = {}
    -- at most PER_FILE items per save file (a file the game can always load): as many files as that needs,
    -- of the ones installed; the rest are emptied
    local nb = math.min(#PARTS, math.max(1, math.ceil(nitems / PER_FILE)))
    if nitems > nb * PER_FILE and not DB.warnedFull then
      DB.warnedFull = true
      say("a very long item list - all of it is saved, in fewer files than it would like. Update Ebonhold DB's item list (Settings > Maintenance) to keep the files small.")
    end
    for i = 1, nb do b[PARTS[i]] = {} end
    for id, s in pairs(ITEMS) do local t = b[PARTS[id % nb + 1]]; t[#t + 1] = s end
    DB.bucket_counts = {}
    for k = 1, 4 do                       -- parts no longer used are emptied
      _G["EbonholdCollectorData" .. k] = b[k] or {}
      DB.bucket_counts[k] = b[k] and #b[k] or 0
    end
    DB.packed = nil
  else
    local all = {}
    for _, s in pairs(ITEMS) do all[#all + 1] = s end
    DB.packed = all
    DB.bucket_counts = nil
  end
  DB.item_count = nitems
end

local handlers = {
  ADDON_LOADED = function(name)
    if name ~= ADDON then return end
    local fresh = EbonholdCollectorDB == nil
    EbonholdCollectorDB = EbonholdCollectorDB or {}
    DB = EbonholdCollectorDB
    for _, k in ipairs({ "creatures", "auras", "trainers", "professions", "vendors", "owned", "slow_none", "cards" }) do
      DB[k] = DB[k] or {}
    end
    loadItems(fresh)
    -- A new item list (from Ebonhold DB) starts the slow scan over: the Torment copies queued for the old list
    -- would otherwise stay in the queue (an old full list left tens of thousands of them).
    local ids = EbonholdCollectorIDs
    local listId = rawget(_G, "EbonholdCollectorListId") or (#ids .. ":" .. tostring(ids[1]) .. ":" .. tostring(ids[#ids]))
    if DB.slow_list ~= listId then
      if DB.slow_list ~= nil or #(DB.slow_more or {}) > 0 then
        print(("|cff9be29bEbonhold Collector:|r new item list (%d items) - the slow scan starts over."):format(#ids))
      end
      DB.slow_list, DB.slow_pos, DB.slow_more, DB.slow_queued = listId, 0, {}, {}
    end
    DB.format, DB.client = 2, (GetBuildInfo())
    GameTooltip:HookScript("OnTooltipSetItem", function(self) local _, l = self:GetItem() if l then recordItem(l) end end)
    ItemRefTooltip:HookScript("OnTooltipSetItem", function(self) local _, l = self:GetItem() if l then recordItem(l) end end)
    placeButton()
    if DB.icon_hidden then btn:Hide() end
  end,
  PLAYER_LOGIN = function() pending.bags = true; pending.auras = true end,
  PLAYER_LOGOUT = function() saveItems() end,
  BAG_UPDATE = function() pending.bags = true end,
  PLAYER_EQUIPMENT_CHANGED = function() pending.bags = true end,
  UNIT_AURA = function(unit) if unit == "player" then pending.auras = true end end,
  PLAYER_TARGET_CHANGED = function() recordUnit("target") end,
  UPDATE_MOUSEOVER_UNIT = function() recordUnit("mouseover") end,
  INSTANCE_ENCOUNTER_ENGAGE_UNIT = function() for i = 1, 4 do recordUnit("boss" .. i) end end,
  LOOT_OPENED = function()
    for i = 1, GetNumLootItems() do local l = GetLootSlotLink(i) if l then recordItem(l) end end
  end,
  -- Read once, a moment after the window opens. (The *_UPDATE events fire constantly while
  -- these windows are open, and reading them again re-triggers them - that froze the game.)
  TRAINER_SHOW = function() pending.trainer = GetTime() + 1 end,
  TRADE_SKILL_SHOW = function() pending.trade = GetTime() + 1 end,
  TRADE_SKILL_CLOSE = function() pending.trade = nil end,
  TRAINER_CLOSED = function() pending.trainer = nil end,
  MERCHANT_SHOW = recordVendor,
  -- Loot cards (boss hands, gear caches): Ebonhold's server tells its card window which items a boss or a
  -- cache offers, with the dungeon or raid. That is where items drop now that bosses show no loot table:
  -- cards[item id] = { [map name] = times offered }. Read from the same message the window gets; nothing sent.
  CHAT_MSG_ADDON = function(prefix, msg)
    if prefix ~= "AAM0x9" or type(msg) ~= "string" then return end
    local list = msg:match("^1248\tOFFER|([^|]*)|")
    if not list then return end
    for part in list:gmatch("[^;]+") do
      local entry, map, mapName = part:match("^(%d+)~(%d+)~([^~]*)")
      entry = tonumber(entry)
      if entry then
        local where = (mapName and mapName ~= "") and mapName or (map ~= "0" and ("map " .. map) or "Gear cache")
        DB.cards[entry] = DB.cards[entry] or {}
        DB.cards[entry][where] = (DB.cards[entry][where] or 0) + 1
      end
    end
  end,
}
for ev in pairs(handlers) do pcall(f.RegisterEvent, f, ev) end
f:SetScript("OnEvent", function(_, ev, ...)
  local ok, err = pcall(handlers[ev], ...)
  if not ok and DB then DB.last_error = ev .. ": " .. tostring(err) end
end)

------------------------------------------------------------------ /ebdb
SLASH_EBONHOLDCOLLECTOR1 = "/ebdb"
SlashCmdList.EBONHOLDCOLLECTOR = function(msg)
  local cmd, arg = (msg or ""):lower():match("^(%S*)%s*(.-)$")
  if cmd == "" or cmd == "collect" or cmd == "save" then
    startCollect()
  elseif cmd == "torment" then
    local n = tonumber(arg)
    DB.torment = (n and n > 0) and n or nil
    say(DB.torment and ("Torment level set to " .. n .. " - boss health is now recorded with it.")
        or "Torment level cleared (Normal).")
  elseif cmd == "status" then
    say(summary())
  elseif cmd == "slow" then
    slowToggle(tonumber(arg), arg == "retry")
  elseif cmd == "icon" then
    DB.icon_hidden = not DB.icon_hidden
    if DB.icon_hidden then btn:Hide() else btn:Show() end
  elseif cmd == "reset" and arg == "yes" then
    for id in pairs(ITEMS) do ITEMS[id] = nil end
    nitems = 0
    for k = 1, 4 do _G["EbonholdCollectorData" .. k] = {} end
    EbonholdCollectorDB = nil; DB = nil; ReloadUI()
  else
    say("/ebdb - collect and save   /ebdb slow - slow scan on/off   /ebdb slow <1-20> - its speed per second   /ebdb slow retry - ask again about items that got no answer   /ebdb torment <n> - only if not read automatically   /ebdb status   /ebdb icon   /ebdb reset yes")
  end
end
