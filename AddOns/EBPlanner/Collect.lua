-- Ebonhold Planner: personal game data for Ebonhold DB's planner.
-- Read-only: it reads what the game and Ebonhold's own interface already know. It never sends anything to
-- the server and never moves items. (What each character holds is Ebonhold Inventory's job.)
--
-- Saved per character (chars["Name - Realm"]): echoes, affixes (learned), prestige, torment.
-- Per account (account): affix catalogue (spec/class per family).
local ADDON, ns = ...

local function now() return date("%Y-%m-%d %H:%M") end
local function char() local c = ns.db.chars[ns.charKey] or {}; ns.db.chars[ns.charKey] = c; return c end
local PE = function() return rawget(_G, "ProjectEbonhold") end

-- ---------------------------------------------------------------- Echoes
-- ProjectEbonhold.PerkService: GetGrantedPerks() = { [name] = { {spellId, stack, maxStack, quality}, ... } },
-- GetDiscoveredEchoes() = { [spellId] = times obtained }, GetLockedPerks() = the permanent ones.
local function spellIdsIn(t, out, depth)
  if type(t) ~= "table" or (depth or 0) > 3 then return out end
  for k, v in pairs(t) do
    if type(v) == "table" then
      if type(v.spellId) == "number" then out[v.spellId] = (out[v.spellId] or 0) + (tonumber(v.stack) or 1)
      else spellIdsIn(v, out, (depth or 0) + 1) end
    elseif type(k) == "number" and k > 1000 and (v == true or type(v) == "number") then
      out[k] = (out[k] or 0) + (type(v) == "number" and v or 1)
    end
  end
  return out
end

function ns.CollectEchoes()
  local pe = PE(); local ps = pe and pe.PerkService
  if not ps then ns.Debug("collect: Ebonhold's PerkService not found - Echoes skipped") return end
  local c = char()
  local owned, quality = {}, {}
  local ok, granted = pcall(ps.GetGrantedPerks)
  if ok and type(granted) == "table" then
    for _, list in pairs(granted) do
      if type(list) == "table" then
        for _, e in ipairs(list) do
          if type(e) == "table" and e.spellId then
            owned[e.spellId] = (owned[e.spellId] or 0) + (tonumber(e.stack) or 1)
            quality[e.spellId] = e.quality
          end
        end
      end
    end
  end
  local okL, locked = pcall(ps.GetLockedPerks)
  local okD, disc = pcall(ps.GetDiscoveredEchoes)
  local okM, maxPerm = pcall(ps.GetMaximumPermanentEchoes)
  c.echoes = { owned = owned, quality = quality, locked = okL and spellIdsIn(locked, {}) or {},
               discovered = okD and type(disc) == "table" and disc or {}, maxPermanent = okM and maxPerm or nil,
               seen = now() }
  local n, d = 0, 0
  for _ in pairs(owned) do n = n + 1 end
  for _ in pairs(c.echoes.discovered) do d = d + 1 end
  ns.Debug("collect: %d Echoes owned, %d discovered", n, d)
end

-- ---------------------------------------------------------------- affixes
-- ProjectEbonhold.AffixDatabase: families[id] = { name, category, classMask, spec, ranks = { [r] = {spellId, enchantId} } }.
-- A learned rank is a known spell. The anvil's list (ExtractionService.learnedAffixes) is a cross-check.
function ns.CollectAffixes()
  local pe = PE(); local db = pe and pe.AffixDatabase
  if not db or not db.families then ns.Debug("collect: Ebonhold's AffixDatabase not found - affixes skipped") return end
  local learned, catalog, n = {}, {}, 0
  for fid, fam in pairs(db.families) do
    if type(fam) == "table" and fam.ranks then
      local ranks = {}
      for r, e in pairs(fam.ranks) do
        if type(e) == "table" and e.spellId then
          ranks[r] = { e.spellId, e.enchantId }
          if IsSpellKnown and IsSpellKnown(e.spellId) then learned[e.spellId] = r; n = n + 1 end
        end
      end
      catalog[fid] = { key = fam.key, name = fam.name, category = fam.category, classMask = fam.classMask or 0, spec = fam.spec or "",
                       ranks = ranks }
    end
  end
  local es = rawget(_G, "ExtractionService")
  if es and type(es.learnedAffixes) == "table" then
    for _, a in ipairs(es.learnedAffixes) do
      if a.learned and a.id and not learned[a.id] then learned[a.id] = a.rank or true; n = n + 1 end
    end
  end
  local c = char()
  c.affixes = { learned = learned, seen = now() }
  ns.db.account.affixCatalog = catalog
  ns.Debug("collect: %d affix ranks learned", n)
end

-- ---------------------------------------------------------------- Prestige, Torment
function ns.CollectProgress()
  local pe = PE(); if not pe then return end
  local c = char()
  local p = pe.PrestigeService
  if p then
    local function g(f) local ok, v = pcall(p[f]); return ok and v or nil end
    c.prestige = { total = g("GetTotalPrestiges"), rank = g("GetRank"), committed = g("GetCommittedSoulAshes"),
                   bonus = g("GetPrestigeBonusPct") }
  end
  local h = pe.HardmodeService
  if h and h.GetCurrentDifficulty then
    local ok, t = pcall(h.GetCurrentDifficulty)
    if ok then c.torment = t end
  end
end

-- ---------------------------------------------------------------- when
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGOUT")
f:SetScript("OnEvent", function(_, event)
  if not ns.db then return end
  if event == "PLAYER_LOGOUT" then
    -- everything Ebonhold's interface knows by now (it asks the server at login)
    for _, fn in ipairs({ ns.CollectEchoes, ns.CollectAffixes, ns.CollectProgress }) do
      local ok, err = pcall(fn)
      if not ok then ns.Debug("collect error: %s", tostring(err)) end
    end
  end
end)
