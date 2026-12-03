-- Ebonhold Tracker: the Hero's Call Board contracts and the Death Contracts of every character (moved here from
-- Ebonhold Planner's Alts page): one character at a time, or the weeklies of all of them. What it shows is what Ebonhold's own interface is told by the server:
--   weeklies and dailies  - ProjectEbonhold.Callboard.board (filled when the Call Board data comes)
--   Death Contracts       - ProjectEbonhold.Contracts (filled when you talk to a Spirit Healer)
-- The profession contracts of the board are kept too: the Recipes tab says how many more times this week a
-- contract asks for a pinned recipe.
local ADDON, ns = ...
local C = setmetatable({}, { __index = function(_, k) return ns.C[k] end })

local PREFIX, ID_CONTRACTS = "AAM0x9", "1237"

-- ---------------------------------------------------------------- collecting
-- Everything here is saved at level 80 only (below it the offers change with every level, so nothing stays
-- comparable); the profession contracts are saved at any level (they don't depend on it).
local function at80() return (UnitLevel("player") or 0) >= 80 end

function ns.CollectContracts()
  local ct = rawget(_G, "ProjectEbonhold") and ProjectEbonhold.Contracts
  if not (ct and ct.received) or not at80() or ns.contractsStale then return end
  local now, clock = time(), GetTime and GetTime() or 0
  local taken = {}
  for _, k in ipairs(ct.list or {}) do
    -- taken, done or on offer, and not old content whose level window ends below 80 (nothing counts there any more)
    if type(k) == "table" and not ((k.levelMax or 0) > 0 and k.levelMax < 80) then
      taken[#taken + 1] = { title = k.title, name = k.name, state = k.state or 0, progress = k.progress, required = k.required,
                            bonus = k.bonus, kind = k.kind, torment = k.torment, duration = k.duration,
                            -- the hourglass, as a clock time (the server sends seconds left)
                            endsAt = k.endsAt and (now + math.floor(k.endsAt - clock + 0.5)) or nil }
    end
  end
  ns.Char().contracts = { gauge = ct.gauge, used = ct.used, max = ct.max, taken = taken, seen = now }
end

-- which raid of Ebonhold's raid list a Call Board quest is about (by its name in the quest, or its map)
local function raidOf(q)
  local text = ((q.title or "") .. " " .. (q.objectives or "") .. " " .. (q.description or "")):lower()
  for _, r in ipairs(rawget(_G, "ProjectEbonhold") and ProjectEbonhold.RaidLockoutData or {}) do
    if (r.name and r.name ~= "" and text:find(r.name:lower(), 1, true)) or ((q.poiArea or 0) > 0 and q.poiArea == r.map) then return r.map end
  end
end
ns.RaidOfQuest = raidOf

function ns.CollectCallboard()
  local cb = rawget(_G, "ProjectEbonhold") and ProjectEbonhold.Callboard
  local b = cb and cb.board
  if not (b and b.quests) then return end
  local c = ns.Char()
  local dIn, wIn = 0, 0
  if cb.GetResetTimers then dIn, wIn = cb.GetResetTimers() end
  local now = time()
  -- profession contracts (category 4), any level: what they ask for and how often it can still be claimed
  local prof = {}
  for _, q in ipairs(b.quests) do
    if q.category == 4 then
      prof[#prof + 1] = { id = q.questId, title = q.title, objectives = q.objectives, description = q.description,
                          done = q.done, max = q.max, state = q.state, cadence = q.cadence, ashes = q.ashes, shards = q.shards }
    end
  end
  c.profession = { list = prof, seen = now, reset = now + (wIn or 0), dailyReset = now + (dIn or 0) }
  if (wIn or 0) > 0 then ns.SetWeeklyReset(now + wIn) end
  if not at80() then return end
  -- Dungeon and Raid contracts (categories 1 and 2), daily and weekly
  local week, quests, day = {}, {}, { open = 0, done = 0 }
  for _, q in ipairs(b.quests) do
    if (q.category == 1 or q.category == 2) and (q.cadence == 0 or q.cadence == 1) then
      quests[#quests + 1] = { id = q.questId, title = q.title, objectives = q.objectives, category = q.category, cadence = q.cadence,
                              state = q.state, done = q.done, max = q.max, ashes = q.ashes, shards = q.shards, raid = raidOf(q) }
    end
    if q.cadence == 1 and (q.category == 1 or q.category == 2) then
      week[#week + 1] = { title = q.title, state = q.state, done = q.done, max = q.max, category = q.category,
                          shards = q.shards, ashes = q.ashes }
    elseif q.cadence == 0 then
      if q.state == 3 or (q.max and q.done and q.done >= q.max and q.state ~= 1) then day.done = day.done + 1 else day.open = day.open + 1 end
    end
  end
  c.callboard = { weekly = week, quests = quests, daily = day, dailyReset = now + (dIn or 0), weeklyReset = now + (wIn or 0), seen = now }
end

-- The live board of this character (for the Recipes tab): its profession contracts
function ns.ProfessionContracts()
  local c = ns.db and ns.db.chars[ns.charKey]
  local p = c and c.profession
  if not p then return {} end
  if p.reset and time() > p.reset then return {} end      -- a new week: the old ones are gone
  -- the dailies change every day: after the daily reset only the weekly contracts are still the same
  if p.dailyReset and time() > p.dailyReset then
    local keep = {}
    for _, q in ipairs(p.list or {}) do if q.cadence ~= 0 then keep[#keep + 1] = q end end
    return keep
  end
  return p.list or {}
end

local later = CreateFrame("Frame"); later:Hide()
later:SetScript("OnUpdate", function(self, el)
  self.t = (self.t or 0) + el
  if self.t < 0.5 then return end
  self.t = 0; self:Hide()
  if not ns.db then return end
  pcall(ns.CollectContracts); pcall(ns.CollectCallboard)
  if ns.frame and ns.frame:IsShown() and (ns.db.settings.tab == "week" or ns.db.settings.tab == "craft") then ns.Render() end
end)
local function soon() later.t = 0; later:Show() end


-- Entering a raid whose weekly isn't taken: say so once (raid warning text, chat and a sound), so the loot of
-- this week also brings the quest's reward.
local warned = {}
local function raidCheck()
  if not (ns.db and ns.db.settings.raidWarn ~= false) then return end
  if not IsInInstance then return end
  local inside, kind = IsInInstance()
  if not inside or kind ~= "raid" then return end
  local zone = ((GetRealZoneText and GetRealZoneText()) or ""):lower()
  local raid
  for _, r in ipairs(rawget(_G, "ProjectEbonhold") and ProjectEbonhold.RaidLockoutData or {}) do
    local n = (r.name or ""):lower()
    if n ~= "" and (zone == n or zone:find(n, 1, true) or n:find(zone, 1, true)) and zone ~= "" then raid = r end
  end
  local b = raid and rawget(_G, "ProjectEbonhold") and ProjectEbonhold.Callboard and ProjectEbonhold.Callboard.board
  if not (b and b.quests) or warned[raid.map] then return end
  for _, q in ipairs(b.quests) do
    if q.category == 2 and q.cadence == 1 and (q.state or 0) == 0 and (q.done or 0) < (q.max or 1) and raidOf(q) == raid.map then
      warned[raid.map] = true
      local msg = ("%s has a Call Board weekly you haven't taken: %s"):format(raid.name, q.title or "?")
      ns.raidWarned = msg
      pcall(RaidNotice_AddMessage, RaidWarningFrame, msg, ChatTypeInfo and ChatTypeInfo["RAID_WARNING"])
      pcall(PlaySound, "RaidWarning")
      print("|cff9be29bEbonhold Tracker:|r " .. msg)
      return
    end
  end
end
ns.RaidCheck = raidCheck
local zoneWatch = CreateFrame("Frame")
zoneWatch:RegisterEvent("PLAYER_ENTERING_WORLD")
zoneWatch:RegisterEvent("ZONE_CHANGED_NEW_AREA")
zoneWatch:SetScript("OnEvent", function(_, event)
  if event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA" then pcall(raidCheck) end
end)

-- Death Contracts are dealt anew on dying: the saved list is old until the character is 80 again
local death = CreateFrame("Frame")
death:RegisterEvent("PLAYER_DEAD")
death:SetScript("OnEvent", function(_, event)
  if event ~= "PLAYER_DEAD" then return end
  local c = ns.db and ns.db.chars[ns.charKey]
  -- the list and the bonus start over; what the interface still holds is the old list until the server sends anew
  if c then c.contracts = { taken = {}, gauge = 0, dead = time(), seen = time() } end
  ns.contractsStale = true
end)

local sniff = CreateFrame("Frame")
sniff:RegisterEvent("CHAT_MSG_ADDON")
sniff:RegisterEvent("PLAYER_ENTERING_WORLD")
sniff:SetScript("OnEvent", function(_, event, prefix, msg)
  if not ns.db then return end
  if event ~= "CHAT_MSG_ADDON" then soon() return end
  if prefix == PREFIX and type(msg) == "string" and msg:match("^" .. ID_CONTRACTS .. "\t") then
    ns.contractsStale = nil                 -- a fresh list from the server
    soon()                                  -- their handler fills ProjectEbonhold.Contracts first
  end
end)

ns.OnLogin(function()
  local cb = rawget(_G, "ProjectEbonhold") and ProjectEbonhold.Callboard
  if cb and cb.OnChanged then cb.OnChanged(function(evt) if evt == "board" then soon() end end) end
end)

-- ---------------------------------------------------------------- one character
-- Pick a character of this account: its Death Contracts (bonus and hourglass), the raid weeklies with what it
-- already looted in each raid (a forgotten quest doesn't stop the loot), the dungeon dailies and weeklies, and
-- the profession dailies and weeklies.
local function clock(sec)
  sec = math.max(0, math.floor(sec + 0.5))
  local h, m, s = math.floor(sec / 3600), math.floor((sec % 3600) / 60), sec % 60
  if h > 0 then return ("%d:%02d:%02d"):format(h, m, s) end
  return ("%d:%02d"):format(m, s)
end
local function until_(t) return SecondsToTime and SecondsToTime(math.max(0, t - time())) or clock(t - time()) end

local function questState(q)
  if q.state == 3 then return "|cff59d973claimed|r" end
  if q.state == 2 then return "|cffffd24dready to claim|r" end
  if q.state == 1 then return ("|cff66b3ff%d / %d|r"):format(q.done or 0, q.max or 1) end
  if (q.max or 1) > 1 then return ("|cff8c8c99not taken  %d of %d claimed|r"):format(q.done or 0, q.max) end
  return "|cff8c8c99not taken|r"
end
local function reward(q)
  local bits = {}
  if (q.ashes or 0) > 0 then bits[#bits + 1] = ("|cffe6b34d%s ashes|r"):format(ns.FmtNum(q.ashes)) end
  if (q.shards or 0) > 0 then bits[#bits + 1] = ("|cff9ad0ff%s shards|r"):format(ns.FmtNum(q.shards)) end
  return #bits > 0 and ("  " .. table.concat(bits, " ")) or ""
end

local function looted(c)
  local r = c.raids
  if not r or (r.reset and time() > r.reset) then return {}, r ~= nil end
  return r.looted or {}, true
end
local function raidById(map)
  for _, r in ipairs(rawget(_G, "ProjectEbonhold") and ProjectEbonhold.RaidLockoutData or {}) do if r.map == map then return r end end
end
local function lootLine(c, raid)
  local lt, known = looted(c)
  if not known then return "|cff8c8c99loot: not seen this week|r" end
  local n, nb = 0, #(raid.bosses or {})
  for _, b in ipairs(raid.bosses or {}) do if lt[b.id] then n = n + 1 end end
  if n == 0 then return "|cff8c8c99nothing looted|r", 0 end
  return (n >= nb and "|cff59d973" or "|cffffd24d") .. ("looted %d/%d|r"):format(n, nb), n
end


-- The fastest way to fill the contract bonus: it stops at +400%, anything above is wasted. From the contracts on
-- offer, the most bonus per minute first (the time a contract gives is taken as its cost; a contract without an
-- hourglass, a raid, as 45 minutes), until the bonus reaches the cap; then any pick the cap doesn't need is dropped.
local CAP = 400
function ns.ContractPlan(ct)
  local have, running = ct.gauge or 0, 0
  local offers = {}
  for _, k in ipairs(ct.taken or {}) do
    if k.state == 1 then running = running + (k.bonus or 0)
    elseif (k.state or 0) == 0 and (k.bonus or 0) > 0 then
      local min = (k.duration or 0) > 0 and k.duration / 60 or 45
      offers[#offers + 1] = { k = k, min = min, rate = k.bonus / min }
    end
  end
  local need = CAP - have - running
  if need <= 0 then return { need = need, have = have, running = running, picks = {} } end
  table.sort(offers, function(a, b) return a.rate > b.rate end)
  local picks, sum = {}, 0
  for _, o in ipairs(offers) do
    if sum >= need then break end
    picks[#picks + 1] = o; sum = sum + o.k.bonus
  end
  -- drop the slowest picks the cap doesn't need
  table.sort(picks, function(a, b) return a.min > b.min end)
  local i = 1
  while i <= #picks do
    if sum - picks[i].k.bonus >= need then sum = sum - picks[i].k.bonus; table.remove(picks, i) else i = i + 1 end
  end
  table.sort(picks, function(a, b) return a.rate > b.rate end)
  local min = 0
  for _, o in ipairs(picks) do min = min + o.min end
  return { need = need, have = have, running = running, picks = picks, sum = sum, min = min, short = sum < need }
end

local function planRows(ct, label)
  local p = ns.ContractPlan(ct)
  local open = ns.db.open["ct:plan"]
  local head = p.need <= 0 and "|cff59d973the cap is reached with what you have taken|r"
    or ("|cffffd100+%d%% to go|r"):format(p.need)
  ns.Row((open and "- " or "+ ") .. "Fill the bonus to +" .. CAP .. "%", { indent = 12, size = 11, right = head,
    onClick = function() ns.db.open["ct:plan"] = not open or nil; ns.Render() end,
    tooltip = function(tt)
      tt:AddLine("Contract bonus plan", 1, 1, 1)
      tt:AddLine(("The bonus stops at +%d%%: anything above is wasted. Now +%d%%, +%d%% more in the contracts you have taken."):format(CAP, p.have, p.running), 0.8, 0.8, 0.8, true)
      tt:AddLine("The quickest contracts on offer first: the time a contract gives counts as its cost (45 min for one without an hourglass).", 0.6, 0.6, 0.65, true)
    end })
  if not open or p.need <= 0 then return end
  if #p.picks == 0 then ns.Row("Nothing on offer adds bonus.", { indent = 22, size = 11, color = C.muted }) return end
  for _, o in ipairs(p.picks) do
    ns.Row(label(o.k), { indent = 22, size = 11, right = ("|cffffd100+%d%%|r  |cff8c8c99~%d min|r"):format(o.k.bonus, math.floor(o.min + 0.5)) })
  end
  ns.Row(p.short and ("All of them give +%d%% of the +%d%% needed: take what you can, the Spirit Healer offers more."):format(p.sum, p.need)
      or ("Together +%d%%, about %d min%s"):format(p.sum, math.floor(p.min + 0.5), p.sum > p.need and ("; +%d%% over the cap"):format(p.sum - p.need) or ""),
    { indent = 22, size = 11, color = p.short and C.warn or C.muted, wrap = true })
end

-- A section that folds into its title (click it); remembered. Open unless folded once.
local function folded(key) return ns.db.folded and ns.db.folded[key] end
local function fold(key, title, opts)
  opts = opts or {}
  local shut = folded(key)
  opts.onClick = function()
    ns.db.folded = ns.db.folded or {}
    ns.db.folded[key] = not shut or nil
    ns.Render()
  end
  ns.Row((shut and "|cff8c8c99+|r " or "|cff8c8c99-|r ") .. title, opts)
  return not shut
end
ns.Fold = fold

local function contracts(e)
  local c, ct = e.c, e.c.contracts
  if not fold("ct", "Death Contracts", { header = true, size = 12,
    right = ct and (("|cffffd100+%s%% bonus|r  |cff8c8c99%s|r"):format(ct.gauge or 0, ns.Ago(ct.seen))) or "" }) then return end
  if not ct then
    ns.Row((c.level or 0) < 80 and (c.level or 0) > 0 and "Saved at level 80 only." or "Talk to a Spirit Healer once at level 80.",
      { indent = 12, size = 11, color = C.muted })
    return
  end
  if ct.dead and #(ct.taken or {}) == 0 then
    ns.Row("Died: the contracts and their bonus start over. At level 80, talk to a Spirit Healer to load the new list.",
      { indent = 12, size = 11, color = C.warn, wrap = true })
    return
  end
  local groups = { [1] = {}, [0] = {}, [2] = {} }
  for _, k in ipairs(ct.taken or {}) do table.insert(groups[k.state or 0] or groups[0], k) end
  for _, g in pairs(groups) do table.sort(g, function(a, b) return (a.bonus or 0) > (b.bonus or 0) end) end
  local function label(k)
    local l = (k.name and k.name ~= "") and k.name or k.title or "?"
    if k.title and k.title ~= "" and k.title ~= l then l = l .. "  |cff8c8c99" .. k.title .. "|r" end
    if (k.torment or 0) > 0 then l = l .. ("  |cffff7070T%d+|r"):format(k.torment) end
    return l
  end
  local function hourglass(k)
    if k.endsAt then
      local left = k.endsAt - time()
      return left > 0 and ("|cffedc261%s left|r"):format(clock(left)) or "|cffe23b3btime out|r"
    end
    if (k.duration or 0) > 0 then return ("|cff8c8c99%d min|r"):format(math.floor(k.duration / 60 + 0.5)) end
    return ""
  end
  local bonus = function(k) return (k.bonus or 0) > 0 and ("  |cffffd100+%s%%|r"):format(k.bonus) or "" end
  if #groups[1] == 0 then ns.Row("No contract taken", { indent = 12, size = 11, color = C.muted }) end
  for _, k in ipairs(groups[1]) do
    local p = (k.kind == 1) and ("|cff66b3ff%d / %d|r  "):format(k.progress or 0, k.required or 1) or ""
    ns.Row(label(k), { indent = 12, size = 11, right = p .. hourglass(k) .. bonus(k),
      bar = (k.required or 0) > 0 and math.min(1, (k.progress or 0) / k.required) or nil })
  end
  planRows(ct, label)
  if #groups[0] > 0 then
    local open = ns.db.open["ct:offer"]
    ns.Row((open and "- " or "+ ") .. ("%d on offer"):format(#groups[0]), { indent = 12, size = 11, color = C.muted,
      onClick = function() ns.db.open["ct:offer"] = not open or nil; ns.Render() end })
    if open then
      for _, k in ipairs(groups[0]) do ns.Row(label(k), { indent = 22, size = 11, color = C.muted, right = hourglass(k) .. bonus(k) }) end
    end
  end
  if #groups[2] > 0 then
    local sum = 0
    for _, k in ipairs(groups[2]) do sum = sum + (k.bonus or 0) end
    ns.Row(("%d completed"):format(#groups[2]), { indent = 12, size = 11, color = C.muted,
      right = ("|cff59d973done|r  |cffffd100+%s%%|r"):format(sum),
      tooltip = function(tt)
        tt:AddLine("Completed contracts", 1, 1, 1)
        for _, k in ipairs(groups[2]) do tt:AddDoubleLine(label(k), "+" .. (k.bonus or 0) .. "%", 0.35, 0.85, 0.45, 1, 0.82, 0) end
      end })
  end
end

local function questGroup(key, title, qs, resetAt)
  if #qs == 0 then return end
  local stale = resetAt and time() > resetAt
  local left = 0
  for _, q in ipairs(qs) do if q.state ~= 3 and not ((q.max or 1) > 0 and (q.done or 0) >= (q.max or 1)) then left = left + 1 end end
  local open = fold(key, title, { indent = 8, size = 11, color = C.muted,
    right = stale and "|cff59d973reset since - open again|r"
      or (("|cffffd24d%d to do|r  "):format(left) .. (resetAt and ("|cff8c8c99resets in %s|r"):format(until_(resetAt)) or "")) })
  if stale or not open then return end
  for _, q in ipairs(qs) do ns.Row(q.title or "?", { indent = 18, size = 11, right = questState(q) .. reward(q) }) end
end

local function callboard(e)
  local c, cb = e.c, e.c.callboard
  ns.Gap(4)
  local qs = cb and cb.quests
  local raidsOpen = fold("raids", "Raids", { header = true, size = 12, right = ("|cff8c8c99loot resets in %s|r"):format(until_(ns.NextWeeklyReset())) })
  if not qs and raidsOpen then
    ns.Row((c.level or 0) > 0 and (c.level or 0) < 80 and "Saved at level 80 only." or "Open the Call Board once on this character at level 80.",
      { indent = 12, size = 11, color = C.muted })
  end
  if not raidsOpen then qs = nil end
  local wStale = cb and cb.weeklyReset and time() > cb.weeklyReset
  local shown = {}
  for _, q in ipairs(qs or {}) do
    if q.category == 2 and q.cadence == 1 then
      local raid = q.raid and raidById(q.raid)
      if raid then shown[raid.map] = true end
      ns.Row(q.title or "?", { indent = 12, size = 11,
        right = (wStale and "|cff59d973open again|r" or (questState(q) .. reward(q))) .. (raid and ("   " .. lootLine(c, raid)) or "") })
    end
  end
  -- looted without its quest (the quest forgotten, or none this week)
  for _, raid in ipairs(raidsOpen and rawget(_G, "ProjectEbonhold") and ProjectEbonhold.RaidLockoutData or {}) do
    if not shown[raid.map] then
      local txt, n = lootLine(c, raid)
      if (n or 0) > 0 then ns.Row(raid.name .. "  |cff8c8c99no quest|r", { indent = 12, size = 11, right = txt }) end
    end
  end
  for _, q in ipairs(qs or {}) do
    if q.category == 2 and q.cadence == 0 then
      ns.Row(q.title or "?", { indent = 12, size = 11, right = questState(q) .. reward(q) .. "  |cff8c8c99daily|r" })
    end
  end
  qs = cb and cb.quests
  ns.Gap(4)
  if fold("dungeons", "Dungeons", { header = true, size = 12 }) and qs then
    local d, w = {}, {}
    for _, q in ipairs(qs) do
      if q.category == 1 then table.insert(q.cadence == 0 and d or w, q) end
    end
    questGroup("dungeons:d", "Daily", d, cb.dailyReset)
    questGroup("dungeons:w", "Weekly", w, cb.weeklyReset)
    if #d + #w == 0 then ns.Row("None on the board.", { indent = 12, size = 11, color = C.muted }) end
  end
  ns.Gap(4)
  local p = c.profession
  if not fold("profs", "Professions", { header = true, size = 12, right = p and ("|cff8c8c99%s|r"):format(ns.Ago(p.seen)) or "" }) then return end
  if not p then ns.Row("Open the Call Board once on this character.", { indent = 12, size = 11, color = C.muted }) return end
  local d, w, o = {}, {}, {}
  for _, q in ipairs(p.list or {}) do table.insert(q.cadence == 0 and d or q.cadence == 1 and w or o, q) end
  questGroup("profs:d", "Daily", d, p.dailyReset)
  questGroup("profs:w", "Weekly", w, p.reset)
  questGroup("profs:o", "Other", o, nil)
  if #d + #w + #o == 0 then ns.Row("None on the board.", { indent = 12, size = 11, color = C.muted }) end
end

-- The character shown on Weeklies > Character: the one being played, until another is chosen from the menu
-- (right-click the sub tab). Not saved: every login starts on the character being played.
local function weekChosen(list)
  list = list or ns.SortedChars()
  local first, mine
  for _, e in ipairs(list) do
    if e.key == ns.weekChar then return e end
    if e.key == ns.charKey then mine = e end
    first = first or e
  end
  return mine or first
end
function ns.WeekCharLabel()
  local e = ns.db and weekChosen()
  return e and ns.NameOf(e.key) or "Character"
end
function ns.WeekCharMenu(btn)
  local menu = {}
  for _, e in ipairs(ns.SortedChars()) do
    local key = e.key
    local cc = ns.ClassColor(e.c)
    menu[#menu + 1] = { text = ("|cff%02x%02x%02x%s|r%s"):format(math.floor(cc[1] * 255), math.floor(cc[2] * 255), math.floor(cc[3] * 255), ns.NameOf(key),
        (e.c.level or 0) > 0 and (" |cff8c8c99" .. e.c.level .. "|r") or ""),
      checked = weekChosen().key == key,
      func = function() ns.weekChar = key; ns.Show("week", "char") end }
  end
  if #menu == 0 then return end
  ns.charMenu = ns.charMenu or CreateFrame("Frame", "EBTrackerCharMenu", UIParent, "UIDropDownMenuTemplate")
  EasyMenu(menu, ns.charMenu, btn, 0, 0, "MENU")
end

function ns.CharPage(list)
  local chosen = weekChosen(list)
  if not chosen then ns.Row("No character seen yet.", { color = C.muted }) return end
  if ns.Stale(chosen.c) then ns.StaleRow(chosen) return end
  contracts(chosen)
  callboard(chosen)
end

-- ---------------------------------------------------------------- the page
-- ---------------------------------------------------------------- Soul Ashes not banked, per character
-- What Ebonhold's run window holds (EbonholdPlayerRunData.soulPoints): the Soul Ashes of the current run, not yet
-- banked. Banking (or anything else that empties it) makes it 0. Read at login, logout, after a fight and once a
-- minute; shown for every character, so a leftover on an alt is easy to spot.
function ns.CollectUnbanked()
  local r = rawget(_G, "EbonholdPlayerRunData")
  if type(r) ~= "table" or r.soulPoints == nil or not ns.db then return end
  local c = ns.Char()
  c.unbanked, c.unbankedSeen = tonumber(r.soulPoints) or 0, time()
end
local ashEv = CreateFrame("Frame")
for _, e in ipairs({ "PLAYER_ENTERING_WORLD", "PLAYER_LOGOUT", "PLAYER_REGEN_ENABLED" }) do ashEv:RegisterEvent(e) end
ashEv:SetScript("OnEvent", function() pcall(ns.CollectUnbanked) end)
local ashTick = CreateFrame("Frame")
ashTick:SetScript("OnUpdate", function(self, el)
  self.t = (self.t or 0) + el
  if self.t < 60 then return end
  self.t = 0
  pcall(ns.CollectUnbanked)
end)

-- (Ebonhold Planner's Alts page shows these too: only here when the Planner isn't installed)
local function unbankedRows(list)
  if IsAddOnLoaded and IsAddOnLoaded("EBPlanner") then return end
  local any = false
  for _, e in ipairs(list) do if e.c.unbanked then any = true end end
  if not any then return end
  ns.Row("Soul Ashes not banked", { header = true, right = "|cff8c8c99the run window's Soul Ashes, per character|r" })
  for _, e in ipairs(list) do
    if e.c.unbanked then
      local old = time() - (e.c.unbankedSeen or 0) > 7 * 86400
      local n = e.c.unbanked
      ns.Row(ns.NameOf(e.key), { indent = 8, size = 11, color = ns.ClassColor(e.c),
        right = old and "|cff8c8c99?|r"
          or (n > 0 and ("|cffffd24d%s|r  |cff8c8c99%s|r"):format(ns.FmtNum and ns.FmtNum(n) or n, ns.Ago(e.c.unbankedSeen))
          or "|cff59d973none|r"),
        tooltip = function(tt)
          tt:AddLine(ns.NameOf(e.key), 1, 1, 1)
          tt:AddLine(("Soul Ashes in the run, not banked: %s"):format(n), 0.8, 0.8, 0.8)
          tt:AddLine("As of " .. ns.Ago(e.c.unbankedSeen) .. " (updates when that character plays).", 0.6, 0.6, 0.65, true)
        end })
    end
  end
  ns.Gap(6)
end

ns.pages.week = function(sub)
  pcall(ns.CollectContracts); pcall(ns.CollectCallboard); pcall(ns.CollectUnbanked)
  local list = ns.SortedChars()
  if sub ~= "weekly" then return ns.CharPage(list) end
  unbankedRows(list)
  ns.Row("Hero's Call Board weeklies - Dungeons and Raids, level 80", { header = true,
    right = ("|cff8c8c99reset in %s|r"):format(SecondsToTime and SecondsToTime(ns.NextWeeklyReset() - time()) or "") })
  for _, e in ipairs(list) do
    if ns.Stale(e.c) then ns.StaleRow(e) else
      local cb = e.c.callboard
      local stale = cb and cb.weeklyReset and time() > cb.weeklyReset
      local open, total = 0, 0
      for _, q in ipairs((cb and cb.weekly) or {}) do total = total + 1; if q.state ~= 3 then open = open + 1 end end
      local charOpen = fold("all:" .. e.key, ns.NameOf(e.key) .. ((e.c.level and e.c.level > 0) and (" |cff8c8c99" .. e.c.level .. "|r") or ""), { header = true, size = 12, color = ns.ClassColor(e.c),
        right = not cb and ((e.c.level or 0) < 80 and "|cff8c8c99level 80 only|r" or "|cff8c8c99open the Call Board once on this character|r")
          or stale and "|cff59d973reset since - all open again|r"
          or ("%d of %d still to claim  |cff8c8c99dailies: %d open|r"):format(open, total, (cb.daily or {}).open or 0) })
      if cb and not stale and charOpen then
        local groups = { [1] = {}, [2] = {} }
        for _, q in ipairs(cb.weekly or {}) do if groups[q.category] then table.insert(groups[q.category], q) end end
        for _, g in ipairs({ { 1, "Dungeons" }, { 2, "Raids" } }) do
          local qs = groups[g[1]]
          if #qs > 0 then
            local left = 0
            for _, q in ipairs(qs) do if q.state ~= 3 then left = left + 1 end end
            local gOpen = fold("all:" .. e.key .. ":" .. g[1], g[2], { indent = 8, size = 11, color = C.muted, right = ("|cff8c8c99%d of %d to claim|r"):format(left, #qs) })
            for _, q in ipairs(gOpen and qs or {}) do
              local st = q.state == 3 and "|cff59d973claimed|r" or q.state == 2 and "|cffffd24dready to claim|r"
                or q.state == 1 and ("|cff66b3ff%d / %d|r"):format(q.done or 0, q.max or 1) or "|cff8c8c99not taken|r"
              ns.Row(q.title or "?", { indent = 18, size = 11, right = st .. ((q.shards or 0) > 0 and ("  |cff9ad0ff%s shards|r"):format(ns.FmtNum(q.shards)) or "") })
            end
          end
        end
      end
    end
  end
end
