-- Ebonhold Tracker: core - saved data, settings, events, and the Soul Ash achievement calculations.
-- Raid bosses still to loot this week on each character, the Call Board weeklies and Death Contracts, and the
-- Soul Ash achievements. (The recipe, affix and profession contract pages and the item tooltip lines were dropped
-- in 1.6.0: Ebonhold's own interface tracks those now.)
-- Read-only towards the game: it reads what Ebonhold's own interface is told, and never acts for you.
local ADDON, ns = ...
ns.VERSION = "1.6.0"

local DEFAULTS = {
  settings = {
    scale = 1.0, locked = false, minimap = true, minimapAngle = 245,
    tab = "week", sub = {}, raidWarn = true,
  },
  chars = {}, account = {}, history = {}, open = {},
}

-- What the recipe, affix and profession pages and the tooltip lines saved (before 1.6.0): cleared once.
local DROPPED = { "pins", "wanted", "learned", "vendors", "view" }
local DROPPED_SETTINGS = { "chat", "tooltip", "affixLine" }
local DROPPED_CHAR = { "known", "scanned", "profession" }
local function dropOld(db)
  for _, k in ipairs(DROPPED) do db[k] = nil end
  for _, k in ipairs(DROPPED_SETTINGS) do db.settings[k] = nil end
  for _, c in pairs(db.chars) do for _, k in ipairs(DROPPED_CHAR) do c[k] = nil end end
  if db.settings.tab == "craft" or db.settings.tab == "affix" then db.settings.tab = "week" end
  db.settings.sub.craft, db.settings.sub.affix = nil, nil
end

local function fill(dst, src)
  for k, v in pairs(src) do
    if type(v) == "table" then
      if type(dst[k]) ~= "table" then dst[k] = {} end
      fill(dst[k], v)
    elseif dst[k] == nil then
      dst[k] = v
    end
  end
end

function ns.Init()
  ns.LoadGuide()
  EBTrackerDB = EBTrackerDB or {}
  fill(EBTrackerDB, DEFAULTS)
  dropOld(EBTrackerDB)
  ns.db = EBTrackerDB
  ns.charKey = UnitName("player") .. " - " .. (GetRealmName() or "?")
  local c = ns.db.chars[ns.charKey] or {}
  ns.db.chars[ns.charKey] = c
  local _, class = UnitClass("player")
  c.class, c.level = class, UnitLevel("player")
  c.seen = time()                                -- last login with the Tracker: older than a week = no data shown
end

function ns.Char() local c = ns.db.chars[ns.charKey] or {}; ns.db.chars[ns.charKey] = c; return c end
function ns.NameOf(key) return key:match("^(.-) %- ") or key end
function ns.FmtNum(n)
  n = math.floor((n or 0) + 0.5)
  local s = tostring(n)
  while true do local k; s, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2"); if k == 0 then break end end
  return s
end
function ns.Ago(t)
  if not t then return "never" end
  local d = time() - t
  if d < 3600 then return math.max(1, math.floor(d / 60)) .. " min ago" end
  if d < 86400 then return math.floor(d / 3600) .. " h ago" end
  return math.floor(d / 86400) .. " d ago"
end
function ns.ClassColor(c)
  local cc = c and c.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[c.class]
  return cc and { cc.r, cc.g, cc.b } or ns.C.text
end
-- characters of this account, highest level first
function ns.SortedChars()
  local list = {}
  for key, c in pairs(ns.db.chars or {}) do list[#list + 1] = { key = key, c = c } end
  table.sort(list, function(a, b)
    if (a.c.level or 0) ~= (b.c.level or 0) then return (a.c.level or 0) > (b.c.level or 0) end
    return a.key < b.key
  end)
  return list
end
-- When a character's data was last saved: its last login with the Tracker (or, from before that was kept, the
-- newest of its saved parts). Older than a week: its numbers are not shown, only its name with a "?".
function ns.CharSeen(c)
  local t = c.seen or 0
  for _, k in ipairs({ "raids", "callboard", "contracts" }) do
    local v = c[k] and c[k].seen
    if v and v > t then t = v end
  end
  return t > 0 and t or nil
end
function ns.Stale(c)
  local t = ns.CharSeen(c)
  return not t or time() - t > 7 * 86400
end
function ns.StaleRow(e, opts)
  opts = opts or {}
  ns.Row(ns.NameOf(e.key) .. " |cff8c8c99?|r", { header = true, size = opts.size or 12, color = ns.C.muted,
    right = "|cff8c8c99" .. (ns.CharSeen(e.c) and ("last seen " .. ns.Ago(ns.CharSeen(e.c))) or "not seen yet") .. "|r" })
end
-- A character's section that folds into its name (click it). The character being played starts open, the
-- others folded; a click is remembered per page (scope).
function ns.CharFold(scope, e, opts)
  ns.db.charOpen = ns.db.charOpen or {}
  local k = scope .. ":" .. e.key
  local open = ns.db.charOpen[k]
  if open == nil then open = e.key == ns.charKey end
  opts = opts or {}
  opts.header, opts.size = true, opts.size or 12
  opts.color = opts.color or ns.ClassColor(e.c)
  opts.onClick = function() ns.db.charOpen[k] = not open; ns.Render() end
  ns.Row((open and "- " or "+ ") .. ns.NameOf(e.key) .. ((e.c.level or 0) > 0 and (" |cff8c8c99" .. e.c.level .. "|r") or ""), opts)
  return open
end

-- The raid loot lock and the weekly Call Board reset: Tuesday 03:00 server time.
-- Best source: the Call Board's own countdown (the server's), saved account-wide whenever the board is seen;
-- a reset time once passed moves on by whole weeks. Without it: the game's server clock (GetGameTime) against
-- UTC gives the server's offset, and the reset is Tuesday 03:00 on that clock.
function ns.ServerOffset()
  if not GetGameTime then return 0 end
  local h, m = GetGameTime()
  if not h then return 0 end
  local u = date("!*t")
  local diff = ((h * 60 + m) - (u.hour * 60 + u.min)) * 60
  if diff > 14 * 3600 then diff = diff - 86400 elseif diff < -12 * 3600 then diff = diff + 86400 end
  return math.floor(diff / 900 + 0.5) * 900
end
function ns.SetWeeklyReset(at)
  if ns.db and at and at > time() then ns.db.account.weeklyReset = at end
end
function ns.NextWeeklyReset(from)
  from = from or time()
  local known = ns.db and ns.db.account and ns.db.account.weeklyReset
  if known then
    while known <= from do known = known + 7 * 86400 end
    if known - from <= 7 * 86400 then return known end
  end
  local off = ns.ServerOffset()
  local t = from + off
  local d = date("!*t", t)
  local days = (3 - d.wday) % 7
  local base = t - (d.hour * 3600 + d.min * 60 + d.sec) + days * 86400 + 3 * 3600
  if base <= t then base = base + 7 * 86400 end
  return base - off
end

-- Debug output only into chat, and only with /ebt debug
function ns.Debug(fmt, ...)
  if not ns.debugOn then return end
  local ok, t = pcall(string.format, fmt, ...)
  print("|cff9be29bEbonhold Tracker:|r " .. (ok and t or fmt))
end

-- ---------------------------------------------------------------- roman numerals and Torment

local ROMAN = { I = 1, II = 2, III = 3, IV = 4, V = 5, VI = 6, VII = 7, VIII = 8, IX = 9, X = 10,
  XI = 11, XII = 12, XIII = 13, XIV = 14, XV = 15, XVI = 16, XVII = 17, XVIII = 18, XIX = 19, XX = 20,
  XXI = 21, XXII = 22, XXIII = 23, XXIV = 24, XXV = 25, XXVI = 26, XXVII = 27, XXVIII = 28, XXIX = 29, XXX = 30 }
ns.ROMAN = ROMAN
ns.ROMAN_OF = {}
for k, v in pairs(ROMAN) do ns.ROMAN_OF[v] = k end

-- The Soul Ash achievements (names, bonus, group) come from GuideData.lua (from the player guide). Whether
-- you have one, and how far along you are, is read from the game.
function ns.LoadGuide()
  local g = rawget(_G, "EBTrackerGuide")
  ns.ASH = (g and g.ash) or nil
end

-- ---------------------------------------------------------------- achievements: find them in game

-- The achievement window lists only the newest step of a series; the lower steps are
-- reached through GetPreviousAchievement. Build name -> id for everything once per session.
function ns.IndexAchievements()
  if ns.achIndex then return ns.achIndex end
  local idx, seen = {}, {}
  -- Some names exist more than once (Blizzard's "Level 80" and Ebonhold's, or two Ebonhold
  -- "Grand Master" versions): all ids are kept, and any of them being done counts.
  local function add(id)
    while id and not seen[id] do
      seen[id] = true
      local _, name = GetAchievementInfo(id)
      if not name then break end
      idx[name] = idx[name] or {}
      table.insert(idx[name], id)
      id = GetPreviousAchievement and GetPreviousAchievement(id)
    end
  end
  local high = {}
  for _, cat in ipairs(GetCategoryList() or {}) do
    for i = 1, (GetCategoryNumAchievements(cat)) or 0 do
      local id = GetAchievementInfo(cat, i)
      if id then
        add(id)
        -- the steps after the one shown (Smelter: 10,000 after Smelter: 1,000) aren't listed anywhere
        local nxt = GetNextAchievement and GetNextAchievement(id)
        while nxt and not seen[nxt] do add(nxt); nxt = GetNextAchievement(nxt) end
        if id >= 10000 then high[#high + 1] = id end
      end
    end
  end
  -- Still missing: look at the ids around Ebonhold's own achievements (series steps are numbered close together)
  local want = {}
  for _, g in ipairs(ns.ASH or {}) do for _, e in ipairs(g.list) do if not idx[e[1]] then want[e[1]] = true end end end
  if next(want) and #high > 0 then
    table.sort(high)
    local lo, hi = high[1] - 50, high[#high] + 400
    for id = lo, hi do
      if not seen[id] then
        local _, name = GetAchievementInfo(id)
        if name and want[name] then idx[name] = idx[name] or {}; table.insert(idx[name], id) end
      end
    end
  end
  ns.achIndex = idx
  if ns.debugOn then
    local n = 0
    for _ in pairs(idx) do n = n + 1 end
    ns.Debug("achievement index: %d names from %d categories", n, #(GetCategoryList() or {}))
  end
  return idx
end

-- Progress of one achievement: done (date), or have/need with the missing steps
function ns.AchProgress(id)
  local _, name, points, done, month, day, year, desc = GetAchievementInfo(id)
  local p = { id = id, desc = desc }
  if done then
    p.done = ("%04d-%02d-%02d"):format(2000 + (year or 0), month or 0, day or 0)
    return p
  end
  local n = GetAchievementNumCriteria(id) or 0
  if n == 1 then
    local cname, _, cdone, qty, req = GetAchievementCriteriaInfo(id, 1)
    if req and req > 1 then p.have, p.need = qty or 0, req
    else p.have, p.need = cdone and 1 or 0, 1 end
    p.missing = (not cdone and cname and cname ~= "") and { cname } or nil
  elseif n > 1 then
    local got, missing = 0, {}
    for c = 1, n do
      local cname, _, cdone = GetAchievementCriteriaInfo(id, c)
      if cdone then got = got + 1 else missing[#missing + 1] = cname end
    end
    p.have, p.need, p.missing = got, n, missing
  end
  return p
end

-- ---------------------------------------------------------------- Soul Ash status

-- Everything the Achievements tab shows. Cheap enough to run when the window opens.
function ns.AshStatus()
  if not ns.ASH then return nil end
  local idx = ns.IndexAchievements()
  local st = { total = 0, max = 0, groups = {}, list = {} }
  for _, g in ipairs(ns.ASH) do
    local grp = { name = g.group, done = 0, count = #g.list, bonus = 0, max = 0, rows = {} }
    for _, e in ipairs(g.list) do
      local name, bonus, gdesc = e[1], e[2], e[3]
      local ids = idx[name]
      local r = { name = name, bonus = bonus, group = g.group }
      if ids then
        local p
        for _, id in ipairs(ids) do
          local q = ns.AchProgress(id)
          if q.done then p = q break end
          -- otherwise the version furthest along (Ebonhold's own ids are the high ones)
          if not p or ((q.have or 0) / (q.need or 1)) > ((p.have or 0) / (p.need or 1))
             or (q.id > p.id and (q.have or 0) == (p.have or 0)) then p = q end
        end
        r.id = p.id
        r.done, r.have, r.need, r.missing, r.desc = p.done, p.have, p.need, p.missing, p.desc or gdesc
      else
        r.unknown, r.desc = true, gdesc
      end
      grp.max, st.max = grp.max + bonus, st.max + bonus
      if r.done then grp.done, grp.bonus, st.total = grp.done + 1, grp.bonus + bonus, st.total + bonus end
      grp.rows[#grp.rows + 1] = r
      st.list[#st.list + 1] = r
    end
    st.groups[#st.groups + 1] = grp
  end
  if ns.debugOn then
    local unknown = {}
    for _, r in ipairs(st.list) do if r.unknown then unknown[#unknown + 1] = r.name end end
    ns.Debug("soul ash: +%d of +%d, %d not found in game: %s", st.total, st.max, #unknown, table.concat(unknown, "; "))
  end
  ns.db.account.ash = { total = st.total, max = st.max, at = time() }
  return st
end

-- ---------------------------------------------------------------- events

local ev = CreateFrame("Frame")
ns.events = ev
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("ACHIEVEMENT_EARNED")
ev:RegisterEvent("PLAYER_LEVEL_UP")
ev:SetScript("OnEvent", function(self, event, ...)
  if event == "PLAYER_LOGIN" then
    ns.Init()
    if ns.SetupUI then ns.SetupUI() end
    for _, f in ipairs(ns.onLogin or {}) do pcall(f) end
  elseif event == "PLAYER_LEVEL_UP" then
    if ns.db then ns.Char().level = ... end
  elseif event == "ACHIEVEMENT_EARNED" then
    if ns.Refresh then ns.Refresh() end
  end
end)
ns.onLogin = ns.onLogin or {}
function ns.OnLogin(f) table.insert(ns.onLogin, f) end

SLASH_EBTRACKER1, SLASH_EBTRACKER2 = "/ebt", "/ebtracker"
SlashCmdList["EBTRACKER"] = function(msg)
  msg = (msg or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  if msg == "debug" then ns.debugOn = not ns.debugOn; print("Ebonhold Tracker debug " .. (ns.debugOn and "on" or "off")) return end
  local tab = ({ raid = "raid", raids = "raid", weekly = "week", weeklies = "week", ach = "ach", achievements = "ach" })[msg]
  if tab and ns.Show then ns.Show(tab) elseif ns.Toggle then ns.Toggle() end
end
