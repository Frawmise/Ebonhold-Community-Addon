-- Ebonhold Tracker: recipes learned in the game, so the Recipes tab works without Ebonhold DB.
--   a profession window (yours, or one linked in chat): every recipe shown - what it makes, how many, the
--       materials; and for your own window, which recipes this character knows;
--   a profession trainer: every recipe it teaches, with the skill it needs.
-- Saved for the whole account (a recipe is the same on every character). When Ebonhold DB's data is there too,
-- both are used; for a recipe in both, what the game showed wins (it is the server's own).
-- Nothing here changes the windows: collapsed headers and search filters are left as they are, and only what
-- they show is read - open a section once and its recipes are learned.
local ADDON, ns = ...

local function store()
  ns.db.learned = ns.db.learned or { recipes = {}, items = {}, ver = 0 }
  local L = ns.db.learned
  L.recipes, L.items, L.byName = L.recipes or {}, L.items or {}, L.byName or {}
  return L
end
local function changed() local L = store(); L.ver = (L.ver or 0) + 1 end

local function idOf(link) return link and tonumber(link:match("item:(%d+)")) end
local function qualityOf(link)
  local hex = link and link:match("|c%x%x(%x%x%x%x%x%x)")
  local Q = { ["9d9d9d"] = 0, ffffff = 1, ["1eff00"] = 2, ["0070dd"] = 3, a335ee = 4, ff8000 = 5, e6cc80 = 6 }
  return hex and Q[hex:lower()] or 1
end
local function noteItem(id, link, name)
  if not id then return end
  local L = store()
  local n, _, q, _, _, kind = nil, nil, nil, nil, nil, nil
  if GetItemInfo then n, _, q, _, _, kind = GetItemInfo(link or id) end
  local old = L.items[id]
  L.items[id] = { n or name or (old and old[1]) or ("item " .. id), q or qualityOf(link) or (old and old[2]) or 1, "",
                  (kind == "Consumable" or (old and old[4] == 1)) and 1 or 0 }
end

-- a batch recipe's size from its name: "Bolt of Frostweave x10" -> 10
local function batchOf(name) return tonumber(tostring(name or ""):match("[xX]%s?(%d+)%s*$")) end

-- a recipe without a spell id (a trainer that couldn't tell): a stable stand-in from its profession and name,
-- replaced by the real one when a profession window shows the recipe
local function pseudoId(prof, name)
  local h = 0
  for c in (tostring(prof) .. ":" .. tostring(name)):gmatch(".") do h = (h * 31 + c:byte()) % 2000000000 end
  return -(h + 1)
end

local function save(spell, r)
  local L = store()
  local key = (r[2] or "") .. ":" .. (r[1] or "")
  local before = L.byName[key]
  -- a real id found for a recipe kept under a stand-in: move it, pins included
  local old = L.recipes[spell]
  if spell > 0 and before and before < 0 and before ~= spell then
    old = old or L.recipes[before]
    L.recipes[before] = nil
    local pins = ns.db.pins
    if pins and pins[before] and not pins[spell] then pins[spell], pins[before] = pins[before], nil end
  end
  if spell < 0 and before and before > 0 then spell = before; old = L.recipes[before] end   -- known with its real id
  if old then
    -- keep what the other source knew (a trainer knows the skill, a profession window the materials)
    r[3] = (r[3] and r[3] > 0) and r[3] or old[3]
    if (not r[6] or #r[6] == 0) and old[6] then r[6] = old[6] end
    if r.partial and old[6] and #old[6] > 0 and not old.partial then r[6], r.partial = old[6], nil end
  end
  L.recipes[spell] = r
  L.byName[key] = spell
end

-- ---------------------------------------------------------------- a profession window
-- Light on the game: a recipe already read from a profession window is only marked as known (no more calls for
-- its materials), the work is spread over frames (CHUNK lines each), and it starts over if the window switches to
-- another profession meanwhile (Ebonhold's profession tabs). Nothing is read while you are casting (crafting).
local CHUNK = 40
local BUDGET_MS = 4          -- and at most this long per frame: a first read of a big window spreads out, no hitch
local function readLine(i, prof, linked, c, jb, force)
  local ok, name, kind, _, expanded = pcall(GetTradeSkillInfo, i)
  if not ok or not name then return false end
  if kind == "header" then
    if jb and not expanded then jb.collapsed = jb.collapsed + 1 end
    return false
  end
  if jb then jb.recipes = jb.recipes + 1 end
  local ok2, link = pcall(GetTradeSkillRecipeLink, i)
  local spell = ok2 and link and tonumber(link:match("enchant:(%d+)"))
  if not spell then return false end
  if not linked then c.known[spell] = true end
  local have = store().recipes[spell]
  if have and have.win and not have.partial and have[2] == prof and not force then return false end   -- read before
  local itemLink = GetTradeSkillItemLink and GetTradeSkillItemLink(i)
  local created = idOf(itemLink) or 0
  if created > 0 then noteItem(created, itemLink) end
  local minMade = 1
  if GetTradeSkillNumMade then minMade = GetTradeSkillNumMade(i) end
  local reag, partial = {}, nil
  for r = 1, (GetTradeSkillNumReagents and GetTradeSkillNumReagents(i) or 0) do
    local rName, _, rCount = GetTradeSkillReagentInfo(i, r)
    local rLink = GetTradeSkillReagentItemLink and GetTradeSkillReagentItemLink(i, r)
    local rid = idOf(rLink)
    if rid and rCount then
      reag[#reag + 1] = rid; reag[#reag + 1] = rCount
      noteItem(rid, rLink, rName)
    else partial = true end
  end
  local r = { name, prof, 0, created, math.max(1, minMade or 1, batchOf(name) or 1), reag }
  r.partial, r.win = partial, true
  save(spell, r)
  return true
end

-- scan state: { prof, n, linked, next, new }
local job
local function startTradeScan(force)
  if not (GetNumTradeSkills and GetTradeSkillInfo and GetTradeSkillRecipeLink) then return nil end
  local prof = GetTradeSkillLine and GetTradeSkillLine() or nil
  if not prof or prof == "UNKNOWN" then return nil end
  local linked = IsTradeSkillLinked and IsTradeSkillLinked() or nil
  local c = ns.Char()
  local n = GetNumTradeSkills() or 0
  if not linked then
    c.known = c.known or {}
    if force then return { prof = prof, n = n, linked = linked, next = 1, new = false, recipes = 0, collapsed = 0 } end
    -- read in full before, at this skill, within a week, and the list isn't longer (a search or "Have Materials"
    -- makes it shorter; a new recipe makes it longer): nothing to read
    local _, rank = GetTradeSkillLine()
    local sig = c.scanned and c.scanned[prof]
    if sig and sig.rank == rank and n <= sig.n and time() - (sig.at or 0) < 7 * 86400 then
      ns.lastScan = { prof = prof, recipes = sig.recipes, collapsed = 0, at = sig.at }
      return nil
    end
  end
  return { prof = prof, n = n, linked = linked, next = 1, new = false, recipes = 0, collapsed = 0 }
end
-- one step: up to `chunk` lines (and `budget` ms when given); true when the job is finished (or given up)
local function stepTradeScan(jb, chunk, budget)
  local prof = GetTradeSkillLine and GetTradeSkillLine() or nil
  if prof ~= jb.prof or (GetNumTradeSkills() or 0) ~= jb.n then return true, true end   -- switched: start over
  local c = ns.Char()
  local clock = budget and rawget(_G, "debugprofilestop")
  local t0 = clock and clock()
  local last = math.min(jb.n, jb.next + chunk - 1)
  for i = jb.next, last do
    local ok, isNew = pcall(readLine, i, jb.prof, jb.linked, c, jb)
    if ok and isNew then jb.new = true end
    jb.next = i + 1
    if t0 and clock() - t0 > budget then break end
  end
  if jb.next > jb.n then
    if jb.new then changed() end
    if not jb.linked then
      ns.lastScan = { prof = jb.prof, recipes = jb.recipes, collapsed = jb.collapsed, at = time() }
      if jb.collapsed == 0 then              -- a full read: remembered, so the next openings can skip it
        local c = ns.Char()
        local _, rank = GetTradeSkillLine()
        c.scanned = c.scanned or {}
        c.scanned[jb.prof] = { n = jb.n, rank = rank, recipes = jb.recipes, at = time() }
      end
    end
    return true
  end
  return false
end
-- for the line under the profession window: reading now (done, of all) or the last read of this window
function ns.ScanStatus()
  if job then return { prof = job.prof, reading = true, done = job.next - 1, n = job.n } end
  return ns.lastScan
end

-- the whole window at once (tests, and /ebt learn)
local function scanTradeSkill()
  local jb = startTradeScan(true)       -- asked for (the Pin button): always read
  if not jb then return end
  stepTradeScan(jb, jb.n)
  if jb.new then changed() end
end

-- the recipe you click in the profession window is read again: a change on the server shows up for it
local function rereadSelected(i)
  if not (ns.db and i and GetTradeSkillLine) then return end
  local prof = GetTradeSkillLine()
  if not prof or prof == "UNKNOWN" then return end
  local ok, link = pcall(GetTradeSkillRecipeLink, i)
  local spell = ok and link and tonumber(link:match("enchant:(%d+)"))
  if not spell then return end
  local old = store().recipes[spell]
  local before = old and old[6] and table.concat(old[6], ",")
  local linked = IsTradeSkillLinked and IsTradeSkillLinked() or nil
  local c = ns.Char()
  if not linked then c.known = c.known or {} end
  if pcall(readLine, i, prof, linked, c, nil, true) then
    local now = store().recipes[spell]
    if (now and now[6] and table.concat(now[6], ",")) ~= before then changed() end
  end
end
ns.RereadSelected = rereadSelected
if hooksecurefunc and rawget(_G, "SelectTradeSkill") then
  hooksecurefunc("SelectTradeSkill", function(i) pcall(rereadSelected, i) end)
end

-- ---------------------------------------------------------------- a trainer
local tip
local function trainerSpellId(i)
  if not tip then
    tip = CreateFrame("GameTooltip", "EBTrackerScanTip", UIParent, "GameTooltipTemplate")
    tip:SetOwner(UIParent, "ANCHOR_NONE")
  end
  if not (tip and tip.SetTrainerService and tip.GetSpell) then return nil end
  tip:ClearLines()
  tip:SetTrainerService(i)
  local _, _, id = tip:GetSpell()
  return tonumber(id)
end

local function scanTrainer()
  if not (GetNumTrainerServices and GetTrainerServiceInfo) then return end
  if IsTradeskillTrainer and not IsTradeskillTrainer() then return end
  for i = 1, GetNumTrainerServices() or 0 do
    local ok, name, _, category = pcall(GetTrainerServiceInfo, i)
    if ok and name and category ~= "header" then
      local prof = GetTrainerServiceSkillLine and GetTrainerServiceSkillLine(i)
      local _, skill = nil, 0
      if GetTrainerServiceSkillReq then _, skill = GetTrainerServiceSkillReq(i) end
      if prof and prof ~= "" then
        local okId, sid = pcall(trainerSpellId, i)
        local spell = (okId and sid) or pseudoId(prof, name)
        local itemLink = GetTrainerServiceItemLink and GetTrainerServiceItemLink(i)
        local created = idOf(itemLink) or 0
        if created > 0 then noteItem(created, itemLink) end
        local reag, partial = {}, nil
        for r = 1, (GetTrainerServiceNumReagents and GetTrainerServiceNumReagents(i) or 0) do
          local rName, _, rCount = GetTrainerServiceReagentInfo(i, r)
          -- a trainer gives the material's name only: its id comes from the game's item cache
          local _, rLink = nil, nil
          if rName and GetItemInfo then _, rLink = GetItemInfo(rName) end
          local rid = idOf(rLink)
          if rid and rCount then
            reag[#reag + 1] = rid; reag[#reag + 1] = rCount
            noteItem(rid, rLink, rName)
          else partial = true end
        end
        local r = { name, prof, tonumber(skill) or 0, created, batchOf(name) or 1, reag }
        r.partial = partial
        save(spell, r)
      end
    end
  end
  changed()
end

-- ---------------------------------------------------------------- events (throttled: a profession window
-- updates on every craft)
local pending = {}
local ev = CreateFrame("Frame")
ev:RegisterEvent("TRADE_SKILL_SHOW")
ev:RegisterEvent("TRADE_SKILL_UPDATE")
ev:RegisterEvent("TRAINER_SHOW")
ev:RegisterEvent("TRAINER_UPDATE")
local function busy() return UnitCastingInfo and UnitCastingInfo("player") ~= nil end
local function refresh()
  if ns.frame and ns.frame:IsShown() and ns.db.settings.tab == "craft" then ns.Render() end
end
local function tick(self, el)
  self.t = self.t + el
  if self.t < 0.5 then return end
  if job then
    if busy() then return end
    local done, restart = stepTradeScan(job, CHUNK, BUDGET_MS)
    if done then
      local hadNew = job.new
      job = nil
      if restart then pending.trade = true; self.t = 0 return end
      if hadNew then refresh() end
    end
    return
  end
  if pending.trade then
    if busy() then return end
    pending.trade = nil
    job = startTradeScan()
    return
  end
  if pending.trainer then pending.trainer = nil; pcall(scanTrainer); refresh() end
  if not (job or pending.trade or pending.trainer) then self:SetScript("OnUpdate", nil) end
end
ev:SetScript("OnEvent", function(self, event)
  if not ns.db then return end
  if event == "TRADE_SKILL_SHOW" or event == "TRADE_SKILL_UPDATE" then
    if job then return end                   -- a scan is running: it notices a switch by itself
    pending.trade = true
  elseif event == "TRAINER_SHOW" or event == "TRAINER_UPDATE" then pending.trainer = true
  else return end
  self.t = 0
  self:SetScript("OnUpdate", tick)
end)
ns.ScanTradeSkill, ns.ScanTrainer = scanTradeSkill, scanTrainer
ns.TradeScanSteps = { start = startTradeScan, step = stepTradeScan }   -- for the tests

-- ---------------------------------------------------------------- one view of both sources
-- { recipes, items, makes, built } like TrackerData.lua; rebuilt only when either source changed
local view, viewKey
function ns.RecipeData()
  local app = rawget(_G, "EBTrackerData")
  local L = ns.db and store()
  local key = tostring(app and app.built) .. ":" .. tostring(L and L.ver or 0)
  if view and viewKey == key then return view end
  local hasApp = app and app.recipes and next(app.recipes)
  local hasLearned = L and next(L.recipes)
  if not hasApp and not hasLearned then view, viewKey = nil, key; return nil end
  local v = { recipes = {}, items = {}, makes = {}, built = key, legend = app and app.legend }
  if hasApp then
    for k, r in pairs(app.recipes) do v.recipes[k] = r end
    for k, i in pairs(app.items or {}) do v.items[k] = i end
    for k, s in pairs(app.makes or {}) do v.makes[k] = s end
  end
  if hasLearned then
    for k, i in pairs(L.items) do
      local a = v.items[k]
      v.items[k] = a and { i[1], i[2], a[3], (i[4] == 1 or a[4] == 1) and 1 or 0 } or i
    end
    for k, r in pairs(L.recipes) do
      local a = v.recipes[k]
      if a and (r.partial or not r[6] or #r[6] == 0) then r = { r[1], r[2], (r[3] or 0) > 0 and r[3] or a[3], r[4] ~= 0 and r[4] or a[4], r[5], a[6] } end
      if a and (r[3] or 0) == 0 then r = { r[1], r[2], a[3], r[4], r[5], r[6], partial = r.partial } end
      v.recipes[k] = r
    end
    -- the recipe making an item: the single craft (smallest batch) wins
    for k, r in pairs(v.recipes) do
      local item = r[4]
      if item and item ~= 0 then
        local cur = v.makes[item] and v.recipes[v.makes[item]]
        if not cur or (r[5] or 1) < (cur[5] or 1) or ((r[5] or 1) == (cur[5] or 1) and k > 0 and (v.makes[item] < 0)) then v.makes[item] = k end
      end
    end
  end
  view, viewKey = v, key
  return v
end
