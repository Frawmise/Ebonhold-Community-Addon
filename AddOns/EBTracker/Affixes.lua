-- Ebonhold Tracker: affixes to hunt. The Affix Book is what the Enchanted Anvil lets you engrave: every affix
-- family in ranks I-V, learned by extracting an item that carries it. This page shows
--   Hunt list   - the affixes you want (ticked in the Affix Book),
--                 the rank you know, and items in your bags that would teach a higher rank;
--   Affix Book  - every family for your class with the best rank you know (click one to hunt it);
--   In your bags - items carrying an affix or rank you don't know yet (extract them at the anvil to learn it).
-- What you know comes from Ebonhold's own anvil (ExtractionService.learnedAffixes, sent by the server).
local ADDON, ns = ...
local C = setmetatable({}, { __index = function(_, k) return ns.C[k] end })

local CATEGORY = { "Offensive", "Defensive", "Resource", "Utility", "Mobility" }
local CLASS_BIT = { WARRIOR = 1, PALADIN = 2, HUNTER = 4, ROGUE = 8, PRIEST = 16, DEATHKNIGHT = 32, SHAMAN = 64,
                    MAGE = 128, WARLOCK = 256, DRUID = 1024 }

local function DB() return rawget(_G, "ProjectEbonhold") and ProjectEbonhold.AffixDatabase end
local function roman(r) local db = DB(); return (db and db.roman and db.roman[r]) or tostring(r) end
local ROMAN_TO = { I = 1, II = 2, III = 3, IV = 4, V = 5 }

-- best known rank per family, kept per character (the anvil only tells the character you play)
function ns.CollectAffixes()
  local es = rawget(_G, "ExtractionService")
  if not (es and es.learnedAffixes and #es.learnedAffixes > 0) then return end
  local best = {}
  for _, a in ipairs(es.learnedAffixes) do
    if a.learned and a.familyId and (best[a.familyId] or 0) < (a.rank or 0) then best[a.familyId] = a.rank end
  end
  ns.Char().affixes = { best = best, seen = time() }
end
local function known(fid)
  pcall(ns.CollectAffixes)
  local a = ns.Char().affixes
  return a and a.best and a.best[fid] or 0, a ~= nil
end

-- items in this character's bags carrying an affix: { link, fid, rank, name }
local function bagAffixes()
  local db = DB()
  local out = {}
  if not (db and db.GetByEnchant) then return out end
  for bag = 0, NUM_BAG_SLOTS or 4 do
    for slot = 1, GetContainerNumSlots(bag) or 0 do
      local link = GetContainerItemLink(bag, slot)
      local suffix = link and tonumber((link:match("item:%-?%d+:%-?%d+:%-?%d+:%-?%d+:%-?%d+:%-?%d+:(%-?%d+)")))
      if suffix and suffix ~= 0 then
        local fam, _, fid, rank = db.GetByEnchant(math.abs(suffix))
        if fam then out[#out + 1] = { link = link, item = link:match("|H(item:[^|]+)|h") or link, fid = fid, rank = rank,
                                      name = fam.name, bag = bag, slot = slot } end
      end
    end
  end
  return out
end
ns.BagAffixes = bagAffixes

-- what you want: the families ticked in the Affix Book (target rank V unless set)
local function wantedList()
  local want = {}
  for fid, rank in pairs(ns.db.wanted or {}) do want[tonumber(fid)] = { rank = tonumber(rank) or 5, why = { "your list" } } end
  return want
end

-- the affix an item carries (its suffix field): name, rank, known rank - for the item tooltip line
function ns.ItemAffix(link)
  local db = DB()
  if not (db and db.GetByEnchant and link) then return nil end
  local suffix = tonumber((tostring(link):match("item:%-?%d+:%-?%d+:%-?%d+:%-?%d+:%-?%d+:%-?%d+:(%-?%d+)")))
  if not suffix or suffix == 0 then return nil end
  local fam, _, fid, rank = db.GetByEnchant(math.abs(suffix))
  if not fam then return nil end
  local k, have = known(fid)
  return fam.name .. " " .. roman(rank or 1), rank or 1, k, have, roman(k)
end

local function affixTip(fid, rank)
  return function(tt)
    local db = DB()
    local f = db and db.families[fid]
    if not f then return end
    tt:AddLine(f.name, 0.62, 0.45, 1)
    local r = f.ranks[rank or 5] or f.ranks[1]
    if r and r.text then
      local txt = r.text:gsub("@value@(.-)@value@", "%1"):gsub("@range@(.-)@range@", "|cff8c8c99%1|r")
      tt:AddLine(txt, 1, 1, 1, true)
    end
    local k = known(fid)
    tt:AddLine(" ")
    tt:AddLine(k > 0 and ("You know rank " .. roman(k)) or "Not learned yet", 0.8, 0.8, 0.8)
    if r and r.applyCost then tt:AddLine(("Engraving rank %s costs %s"):format(roman(rank or 5), GetCoinTextureString and GetCoinTextureString(r.applyCost) or r.applyCost), 0.8, 0.8, 0.8) end
  end
end

ns.pages.affix = function(sub)
  local db = DB()
  if not db then ns.Row("Ebonhold's affix list isn't loaded.", { color = C.muted }) return end
  pcall(ns.CollectAffixes)
  local _, have = known(-1)
  if not have then
    ns.Row("Open the Enchanted Anvil once (Toolbelt or Dalaran) so the Tracker learns which affixes you know.",
      { color = C.warn, size = 11, wrap = true })
    ns.Gap(4)
  end
  local bags = bagAffixes()
  if sub == "book" then
    local _, cls = UnitClass("player")
    local bit = CLASS_BIT[cls] or 0
    local show = ns.db.settings.affixShow or "all"          -- all / unknown / known
    local LABEL = { all = "showing all", unknown = "showing not at V", known = "showing known" }
    local NEXT = { all = "unknown", unknown = "known", known = "all" }
    ns.Row("Affix Book - click an affix to hunt it", { header = true, right = "|cffa070ff" .. LABEL[show] .. " >|r",
      onClick = function() ns.db.settings.affixShow = NEXT[show]; ns.Render() end,
      tooltip = function(tt) tt:AddLine("Click: all affixes / the ones you don't know at rank V / the ones you know", 1, 1, 1, true) end })
    for ci, cname in ipairs(CATEGORY) do
      local rows = {}
      for fid = 0, (db.familyCount or 0) - 1 do
        local f = db.families[fid]
        if f and f.category == ci and ((f.classMask or 0) == 0 or (bit > 0 and (f.classMask % (bit * 2)) >= bit)) then
          rows[#rows + 1] = { fid = fid, f = f }
        end
      end
      table.sort(rows, function(a, b) return a.f.name < b.f.name end)
      if #rows > 0 then
        local open = ns.db.open["affix:" .. ci] ~= false
        local n = 0
        for _, r in ipairs(rows) do if known(r.fid) >= 5 then n = n + 1 end end
        ns.Row((open and "- " or "+ ") .. cname, { header = true, size = 12, right = ("%d of %d at rank V"):format(n, #rows),
          onClick = function() ns.db.open["affix:" .. ci] = not open; ns.Render() end })
        if open then
          for _, r in ipairs(rows) do
            local k = known(r.fid)
            local hunting = ns.db.wanted[r.fid]
            if (show == "unknown" and k >= 5) or (show == "known" and k == 0) then hunting = "skip" end
            if hunting ~= "skip" then
            ns.Row((hunting and "|cffffd24d* |r" or "") .. r.f.name, { indent = 10, size = 11, icon = r.f.icon, height = 18,
              right = k > 0 and (k >= 5 and "|cff59d973V|r" or ("|cffffd24d%s|r / V"):format(roman(k))) or "|cff8c8c99-|r",
              bar = k / 5, barColor = { 0.62, 0.45, 1, 0.18 },
              onClick = function() ns.db.wanted[r.fid] = (not hunting) and 5 or nil; ns.Render() end,
              tooltip = affixTip(r.fid, math.min(5, k + 1)) })
            end
          end
        end
      end
    end
    return
  end
  if sub == "bags" then
    ns.Row("Items in your bags that teach something new", { header = true })
    local any = false
    for _, b in ipairs(bags) do
      local k = known(b.fid)
      if b.rank > k then
        any = true
        ns.Row(b.link, { indent = 4, size = 11, item = b.item, height = 20,
          right = ("|cffa070ff%s %s|r  |cff8c8c99you know %s|r"):format(b.name, roman(b.rank), k > 0 and roman(k) or "none") })
      end
    end
    if not any then ns.Row("Nothing new in your bags.", { color = C.muted }) end
    ns.Gap(6)
    ns.Row("Extract them at the Enchanted Anvil to learn the affix (the item is destroyed).", { color = C.muted, size = 11, wrap = true })
    return
  end
  -- hunt list
  local want = wantedList()
  local list = {}
  for fid, w in pairs(want) do
    local f = db.families[fid]
    if f then list[#list + 1] = { fid = fid, f = f, w = w, k = known(fid) } end
  end
  table.sort(list, function(a, b)
    local da, db_ = a.k >= a.w.rank, b.k >= b.w.rank
    if da ~= db_ then return db_ end
    return a.f.name < b.f.name
  end)
  ns.Row("Affixes you are hunting", { header = true, right = "known / wanted" })
  if #list == 0 then
    ns.Row("Nothing yet. Tick affixes in the Affix Book.", { color = C.muted, size = 11, wrap = true })
    return
  end
  for _, e in ipairs(list) do
    local done = e.k >= e.w.rank
    local inBags
    for _, b in ipairs(bags) do if b.fid == e.fid and b.rank > e.k then inBags = b end end
    ns.Row(e.f.name, { icon = e.f.icon, height = 22, glow = done,
      right = (done and "|cff59d973" or "|cffffd24d") .. (e.k > 0 and roman(e.k) or "-") .. "|r / " .. roman(e.w.rank),
      close = ns.db.wanted[e.fid] and function() ns.db.wanted[e.fid] = nil; ns.Render() end or nil,
      tooltip = function(tt)
        affixTip(e.fid, e.w.rank)(tt)
        tt:AddLine(" ")
        tt:AddLine("Wanted for: " .. table.concat(e.w.why, ", "), 0.8, 0.8, 0.8, true)
      end })
    if inBags then
      ns.Row(("in your bags: %s - extract it to learn %s"):format(inBags.link, roman(inBags.rank)),
        { indent = 26, size = 11, color = C.good, item = inBags.item })
    end
  end
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("BAG_UPDATE")
ev:SetScript("OnEvent", function()
  if ns.frame and ns.frame:IsShown() and ns.db.settings.tab == "affix" then ns.Render() end
end)
