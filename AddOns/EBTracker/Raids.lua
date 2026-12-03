-- Ebonhold Tracker: raid bosses each character has already looted this week.
-- Ebonhold raids have no ID: each character may loot each raid boss once a week, until Tuesday 03:00 UTC.
-- The server tells Ebonhold's interface which bosses this character looted (ProjectEbonhold.RaidLockout,
-- shown in the Raid Information window); this page remembers it for every character, so you can see who
-- can still loot what.
local ADDON, ns = ...
local C = setmetatable({}, { __index = function(_, k) return ns.C[k] end })

local function RL() return rawget(_G, "ProjectEbonhold") and ProjectEbonhold.RaidLockout end
local function DATA() return rawget(_G, "ProjectEbonhold") and ProjectEbonhold.RaidLockoutData or {} end

function ns.CollectLockouts()
  local rl = RL()
  if not (rl and rl.IsLooted) then return end
  if (UnitLevel("player") or 0) < 80 then return end   -- saved at level 80 only, like the rest of the week
  local looted = {}
  for _, raid in ipairs(DATA()) do
    for _, b in ipairs(raid.bosses or {}) do
      if rl.IsLooted(b.id) then looted[b.id] = true end
    end
  end
  ns.Char().raids = { looted = looted, seen = time(), reset = ns.NextWeeklyReset() }
end

ns.OnLogin(function()
  local rl = RL()
  if rl and type(rl.Refresh) == "function" then hooksecurefunc(rl, "Refresh", function() pcall(ns.CollectLockouts) end) end
  pcall(ns.CollectLockouts)
end)
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("BOSS_KILL")
ev:RegisterEvent("LOOT_CLOSED")
ev:SetScript("OnEvent", function() if ns.db then pcall(ns.CollectLockouts) end end)

local function lootedOf(c)
  local r = c.raids
  if not r or (r.reset and time() > r.reset) then return {}, r ~= nil end   -- a new week: everything open again
  return r.looted or {}, true
end

ns.pages.raid = function()
  pcall(ns.CollectLockouts)
  local chars = {}
  for _, e in ipairs(ns.SortedChars()) do if (e.c.level or 0) >= 80 or e.c.raids then chars[#chars + 1] = e end end
  ns.Row("Raid bosses looted this week", { header = true,
    right = ("|cff8c8c99reset in %s|r"):format(SecondsToTime and SecondsToTime(ns.NextWeeklyReset() - time()) or "") })
  ns.Row("Each character may loot each raid boss once a week. Click a character, then a raid for its bosses.", { color = C.muted, size = 11, wrap = true })
  if #chars == 0 then ns.Row("No level 80 character seen yet.", { color = C.muted }) return end
  local release = rawget(_G, "ProjectEbonhold") and ProjectEbonhold.RaidFinder and ProjectEbonhold.RaidFinder.GetRelease
    and ProjectEbonhold.RaidFinder.GetRelease() or nil
  local raids = {}
  for _, raid in ipairs(DATA()) do
    if not release or (raid.release or 1) <= release then raids[#raids + 1] = raid end
  end
  for _, e in ipairs(chars) do
    local looted, known = lootedOf(e.c)
    if not known or ns.Stale(e.c) then
      ns.StaleRow(e)
    else
      local all, got = 0, 0
      for _, raid in ipairs(raids) do
        for _, b in ipairs(raid.bosses or {}) do all = all + 1; if looted[b.id] then got = got + 1 end end
      end
      local open = ns.CharFold("raid", e, { right = got >= all and "|cff59d973all looted|r"
        or ("|cffffd24d%d of %d bosses looted|r"):format(got, all) })
      if open then
        for _, raid in ipairs(raids) do
          local nb, n = #(raid.bosses or {}), 0
          for _, b in ipairs(raid.bosses or {}) do if looted[b.id] then n = n + 1 end end
          local rk = "raid:" .. e.key .. ":" .. raid.map
          local ropen = ns.db.open[rk]
          ns.Row((ropen and "- " or "+ ") .. raid.name .. ("  |cff8c8c99item level %d|r"):format(raid.ilvl or 0),
            { header = true, indent = 10, size = 11, onClick = function() ns.db.open[rk] = not ropen or nil; ns.Render() end,
              right = n >= nb and "|cff59d973done|r" or ("|cffffd24d%d/%d|r"):format(n, nb),
              stripe = n < nb and { 1.0, 0.82, 0.3, 0.8 } or { 0.35, 0.85, 0.45, 0.8 } })
          if ropen then
            for _, b in ipairs(raid.bosses or {}) do
              ns.Row(b.name, { indent = 22, size = 11,
                right = looted[b.id] and "|cff59d973looted|r" or "|cffffd24dopen|r" })
            end
          end
        end
      end
    end
  end
  ns.Gap(6)
  ns.Row("A character shows '?' until it has logged in with Ebonhold Tracker this week, or when its data is over a week old.", { color = C.muted, size = 11, wrap = true })
end
