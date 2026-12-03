-- Ebonhold Card Picker: picks your loot cards (a raid or dungeon boss's hand, a gear cache) by priorities you set,
-- and tells you why it took each one.
--
-- How it works: Ebonhold's server sends each waiting choice to its own card window as an addon message
-- (SEND_LOOT_CARDS_OFFER, "OFFER|<entry>~<map>~<map name>~<count>~<affix>;...|<bonus>|<waiting>|<disenchantable 0/1 per
-- card>"). This addon reads the same message, scores the cards, and then
--   Suggest: marks the best card (or its Disenchant button, or Pass) on Ebonhold's window, with the reason - you click;
--   Auto:    clicks it on Ebonhold's window for you, after a short pause (hold Shift to choose yourself).
-- The click goes through Ebonhold's own buttons (the card, its Disenchant button, Pass), so the pick, the animation,
-- the next waiting choice and the "bags full" answer are all theirs. Nothing else is sent. Every decision is kept in a log (/cards log).
-- Ebonhold's own "Card Loot Setting" must be "Always choose" (or "Choose in raids") for cards to reach the window.
local ADDON, ns = ...
EBCardPickerDB = EBCardPickerDB or {}

local PREFIX = "AAM0x9"
local OFFER_ID = "1248"
local CHAT = "|cffa070ffCard Picker:|r "

-- The rules, in the order they are tried by default. The first rule that one of the cards meets decides; inside a
-- rule the strongest match wins (the biggest item level gain, the highest missing affix rank ...).
ns.RULES = {
  { key = "affix",     label = "Affix I haven't learned",          tip = "The card's item carries an affix rank this character hasn't learned yet (a higher rank than the one learned counts too)." },
  { key = "legendary", label = "Legendary pieces",                 tip = "Legendary quality, Frozen Relic Fragments and other legendary pieces." },
  { key = "mark",      label = "Mark of Torment",                  tip = "Marks of Torment." },
  { key = "upgrade",   label = "Item level upgrade",               tip = "Gear this character can use, with a higher item level than what it wears in that slot (the weaker of two rings, trinkets or weapons)." },
  { key = "tome",      label = "Tome of Echo",                     tip = "Tomes of Echo (an Echo you haven't discovered first, when Project Ebonhold reports it)." },
  { key = "orb",       label = "Orbs",                             tip = "Orbs." },
}
ns.RULE = {}
for _, r in ipairs(ns.RULES) do ns.RULE[r.key] = r end

ns.FALLBACK_QUALITIES = {
  { 0, "Poor" }, { 1, "Common" }, { 2, "Uncommon" }, { 3, "Rare" },
  { 4, "Epic" }, { 5, "Legendary" }, { 6, "Artifact" }, { 7, "Heirloom" },
  { "other", "Unlisted quality" },
}
local qualityKeys = {}
for _, quality in ipairs(ns.FALLBACK_QUALITIES) do qualityKeys[quality[1]] = true end

local DEFAULTS = {
  mode = "suggest",            -- off / suggest / auto
  delay = 0.6,                 -- seconds the cards stay up before an automatic pick
  order = { "affix", "legendary", "mark", "upgrade", "tome", "orb" },
  on = { affix = true, legendary = true, mark = true, upgrade = true, tome = true, orb = false },
  minGain = 1,                 -- item levels an upgrade must gain
  fallback = "me",             -- by_quality / pass / me
  fallbackActions = { [4] = "de" }, -- unconfigured qualities default to Pass
  qualityOtherwise = "manual",    -- when all requested Disenchants are unavailable
  forceDisenchant = false,
  noDisenchant = "menu",       -- when forced disenchant is unavailable: "menu" or "random"
  openWaiting = true,          -- in Auto: open the waiting choices (the glowing bag) by itself, out of combat
  chat = true,                 -- a chat line per pick
}

local function copy(t) local o = {}; for k, v in pairs(t) do o[k] = type(v) == "table" and copy(v) or v end; return o end
local function db()
  local d = EBCardPickerDB
  for k, v in pairs(DEFAULTS) do
    if d[k] == nil then d[k] = type(v) == "table" and copy(v) or v end
  end
  -- Migrate saved priority lists without changing the order of the remaining rules.
  d.on.build, d.on.value = nil, nil
  for i = #d.order, 1, -1 do
    if d.order[i] == "build" or d.order[i] == "value" then table.remove(d.order, i) end
  end
  -- Retired fallbacks leave the offer open until the player selects a replacement.
  if d.fallback ~= "by_quality" and d.fallback ~= "pass" then d.fallback = "me" end
  for _, r in ipairs(ns.RULES) do                 -- rules added in a later version: append them
    local found = false
    for _, k in ipairs(d.order) do if k == r.key then found = true end end
    if not found then table.insert(d.order, r.key); if d.on[r.key] == nil then d.on[r.key] = DEFAULTS.on[r.key] end end
  end
  d.log = d.log or {}
  return d
end
ns.db = db

function ns.QualityCanDisenchant(quality)
  return quality ~= 0 and quality ~= 1
end

function ns.FallbackAction(actions, quality)
  local action = actions[qualityKeys[quality] and quality or "other"]
  if action == "take" or (action == "de" and ns.QualityCanDisenchant(quality)) then return action end
  return "pass"
end

-- ---------------------------------------------------------------- item facts
local scan = CreateFrame("GameTooltip", "EBCardPickerScan", nil, "GameTooltipTemplate")
scan:SetOwner(WorldFrame, "ANCHOR_NONE")

-- Red tooltip text is treated as a sign that this character cannot use the item.
local function isUnusable(item)
  scan:ClearLines()
  scan:SetHyperlink(item)
  for i = 2, scan:NumLines() do
    for _, side in ipairs({ "Left", "Right" }) do
      local fs = _G["EBCardPickerScanText" .. side .. i]
      if fs and fs:GetText() and fs:IsShown() then
        local r, g, b = fs:GetTextColor()
        if r > 0.95 and g < 0.2 and b < 0.2 then return true end
      end
    end
  end
  return false
end

local SLOTS = {
  INVTYPE_HEAD = { 1 }, INVTYPE_NECK = { 2 }, INVTYPE_SHOULDER = { 3 }, INVTYPE_BODY = { 4 }, INVTYPE_CHEST = { 5 },
  INVTYPE_ROBE = { 5 }, INVTYPE_WAIST = { 6 }, INVTYPE_LEGS = { 7 }, INVTYPE_FEET = { 8 }, INVTYPE_WRIST = { 9 },
  INVTYPE_HAND = { 10 }, INVTYPE_FINGER = { 11, 12 }, INVTYPE_TRINKET = { 13, 14 }, INVTYPE_CLOAK = { 15 },
  INVTYPE_WEAPON = { 16, 17 }, INVTYPE_SHIELD = { 17 }, INVTYPE_2HWEAPON = { 16 }, INVTYPE_WEAPONMAINHAND = { 16 },
  INVTYPE_WEAPONOFFHAND = { 17 }, INVTYPE_HOLDABLE = { 17 }, INVTYPE_RANGED = { 18 }, INVTYPE_THROWN = { 18 },
  INVTYPE_RANGEDRIGHT = { 18 }, INVTYPE_RELIC = { 18 },
}
local function wornLevel(equipLoc)
  local low
  for _, slot in ipairs(SLOTS[equipLoc] or {}) do
    local link = GetInventoryItemLink("player", slot)
    local lvl = link and select(4, GetItemInfo(link)) or 0
    if not low or lvl < low then low = lvl end
  end
  return low
end

-- the highest rank of an affix family this character knows (0 = none)
local function learnedRank(fam)
  local best = 0
  for r, e in pairs(fam.ranks or {}) do
    if type(e) == "table" and e.spellId and IsSpellKnown and IsSpellKnown(e.spellId) and r > best then best = r end
  end
  local es = rawget(_G, "ExtractionService")
  if es and type(es.learnedAffixes) == "table" then
    for _, a in ipairs(es.learnedAffixes) do
      for r, e in pairs(fam.ranks or {}) do
        if a.learned and type(e) == "table" and a.id == e.spellId and r > best then best = r end
      end
    end
  end
  return best
end

local function undiscoveredTome(name)
  -- "Tome of Echo: <echo>" - discovered echoes are known to Ebonhold's PerkService
  local pe = rawget(_G, "ProjectEbonhold")
  local ps = pe and pe.PerkService
  local echo = name and name:match("^Tome of Echo:?%s*(.+)$")
  if not (ps and echo and ps.GetDiscoveredEchoes) then return nil end
  local ok, disc = pcall(ps.GetDiscoveredEchoes)
  if not ok or type(disc) ~= "table" then return nil end
  for spellId in pairs(disc) do
    if GetSpellInfo(spellId) == echo then return false end
  end
  return true
end

-- What a card is worth for each rule: score (higher is better) and a reason, or nil
function ns.Judge(card)
  local d = db()
  local name, link, q, ilvl, _, class, sub, _, equipLoc, _, price = GetItemInfo(card.item)
  local out = { name = name or ("item " .. card.entry), link = link or card.item, q = q }
  if not name then out.unknown = true; return out end
  local unusable = isUnusable(card.item)
  -- affix
  if card.affix and card.affix ~= 0 then
    local ad = rawget(_G, "ProjectEbonhold") and ProjectEbonhold.AffixDatabase
    local fam, _, _, rank
    if ad and ad.GetByEnchant then fam, _, _, rank = ad.GetByEnchant(math.abs(card.affix)) end
    if fam then
      local have = learnedRank(fam)
      if rank > have and not unusable then
        out.affix = { rank * 10 + (have == 0 and 5 or 0), ("%s %s - %s"):format(fam.name, (ad.roman or {})[rank] or rank,
          have == 0 and "not learned yet" or ("you know rank " .. ((ad.roman or {})[have] or have))) }
      end
    else
      out.affix = { 1, "an affix this addon doesn't know (new?)" }
    end
  end
  -- legendary pieces
  if (q or 0) >= 5 or name:find("Relic Fragment") or name:find("Legendary") then out.legendary = { (q or 0) * 10, "legendary piece" } end
  -- Mark of Torment
  if name:find("Mark of Torment") then out.mark = { card.count or 1, "Mark of Torment" } end
  -- upgrade
  if equipLoc and SLOTS[equipLoc] and not unusable then
    local worn = wornLevel(equipLoc) or 0
    local gain = (ilvl or 0) - worn
    if gain >= (d.minGain or 1) then out.upgrade = { gain, ("+%d item levels over what you wear"):format(gain) } end
  end
  -- tome / orb
  if name:find("^Tome of Echo") then
    local new = undiscoveredTome(name)
    out.tome = { new and 2 or 1, new and "Tome of an Echo you haven't discovered" or "Tome of Echo" }
  end
  if name:find("Orb") then out.orb = { card.count or 1, "orb" } end
  -- vendor price
  out.vendorValue = (price or 0) * (card.count or 1)
  return out
end

local function bestDisenchant(offer, judged, unavailable)
  local best, bestScore
  for i, j in ipairs(judged) do
    local score = j.vendorValue or 0
    if offer.cards[i].de and not (unavailable and unavailable[i])
      and (not bestScore or score > bestScore) then
      best, bestScore = i, score
    end
  end
  return best
end

local function chooseByQuality(offer, judged, unavailable, d)
  local best = {}
  local blocked = {}
  for i, item in ipairs(judged) do
    if item.q == nil then return nil, "item info not loaded yet", judged end
    local action = ns.FallbackAction(d.fallbackActions, item.q)
    if action == "de" and (not offer.cards[i].de or (unavailable and unavailable[i])) then
      blocked[#blocked + 1] = i
    elseif action ~= "pass" then
      local previous = best[action]
      if not previous or item.vendorValue > judged[previous].vendorValue then best[action] = i end
    end
  end
  if best.de then return best.de, "fallback - disenchant " .. judged[best.de].name, judged, "de" end
  if best.take then return best.take, "fallback - pick " .. judged[best.take].name, judged, "take" end
  if #blocked == 0 then return 0, "fallback - all cards set to Pass", judged, "pass" end
  if d.qualityOtherwise == "random" then
    return blocked[math.random(#blocked)], "fallback - Disenchant unavailable, picked randomly", judged, "take"
  end
  if d.qualityOtherwise == "pass" then
    return 0, "fallback - Disenchant unavailable, pass", judged, "pass"
  end
  return nil, "fallback - Disenchant unavailable", judged
end

-- Returns the card index, reason, judged cards and action. A nil index leaves the choice to the player.
function ns.Choose(offer, unavailable, waitForItemInfo)
  local d = db()
  local judged, itemInfoMissing = {}, false
  for i, c in ipairs(offer.cards) do
    judged[i] = ns.Judge(c)
    itemInfoMissing = itemInfoMissing or judged[i].unknown
  end
  if d.forceDisenchant then
    local bestDE = bestDisenchant(offer, judged, unavailable)
    if bestDE then
      if itemInfoMissing and waitForItemInfo then return nil, "item info not loaded yet", judged end
      return bestDE, "force disenchant", judged, "de"
    end
    if d.noDisenchant == "random" then
      return math.random(#offer.cards), "no disenchant available - random pick", judged, "take"
    end
  end
  if itemInfoMissing then return nil, "item info not loaded yet", judged end
  for _, key in ipairs(d.order) do
    if d.on[key] then
      local best, bestScore
      for i, j in ipairs(judged) do
        local m = j[key]
        if m and (not bestScore or m[1] > bestScore) then best, bestScore = i, m[1] end
      end
      if best then return best, ns.RULE[key].label .. ": " .. judged[best][key][2], judged, "take" end
    end
  end
  if d.fallback == "by_quality" then return chooseByQuality(offer, judged, unavailable, d) end
  if d.fallback == "pass" then return 0, "nothing on your list - pass", judged, "pass" end
  return nil, "nothing on your list", judged
end

-- ---------------------------------------------------------------- the offer, from the server's message
local function parseOffer(body)
  local list, bonus, waiting = body:match("^OFFER|([^|]*)|(%d)|?(%d*)")
  if not list then return nil end
  local offer = { cards = {}, waiting = tonumber(waiting) or 0, bonus = bonus == "1" }
  -- one 0/1 per card: 1 = this character can disenchant it (a Disenchant button under the card); older servers: none
  local de = body:match("^OFFER|[^|]*|%d|%d*|([01]*)") or ""
  for part in list:gmatch("[^;]+") do
    local entry, map, mapName, count, affix = part:match("^(%d+)~(%d+)~([^~]*)~?(%d*)~?(%-?%d*)$")
    if entry and #offer.cards < 3 then
      affix = tonumber(affix) or 0
      offer.cards[#offer.cards + 1] = { entry = tonumber(entry), map = tonumber(map), mapName = mapName,
        count = tonumber(count) or 1, affix = affix, de = de:sub(#offer.cards + 1, #offer.cards + 1) == "1",
        item = affix ~= 0 and ("item:" .. entry .. ":0:0:0:0:0:" .. affix) or ("item:" .. entry) }
    end
  end
  return #offer.cards > 0 and offer or nil
end
ns.ParseOffer = parseOffer

-- Ebonhold's card buttons: the 216 x 340 buttons of its card window, in the order the cards are dealt
local function cardButtons()
  local f = rawget(_G, "EbonholdCacheCards")
  if not f then return {} end
  local out = {}
  for _, c in ipairs({ f:GetChildren() }) do
    if c:GetObjectType() == "Button" and math.floor((c:GetWidth() or 0) + 0.5) == 216 and math.floor((c:GetHeight() or 0) + 0.5) == 340 then
      out[#out + 1] = c
    end
  end
  return out
end
ns.CardButtons = cardButtons

-- Ebonhold's smaller buttons on the card window (130 x 24): a Disenchant button under each card that can be
-- disenchanted (anchored to that card), and Pass (anchored to the screen). Only the shown ones count.
local function actionButtons(cardBtns)
  local f = rawget(_G, "EbonholdCacheCards")
  local de, pass = {}, nil
  if not f then return de, pass end
  for _, c in ipairs({ f:GetChildren() }) do
    if c:GetObjectType() == "Button" and math.floor((c:GetWidth() or 0) + 0.5) == 130 and c:IsShown() then
      local _, rel = c:GetPoint(1)
      local found
      for i, b in ipairs(cardBtns) do if rel == b then de[i], found = c, true end end
      if not found then pass = c end
    end
  end
  return de, pass
end
ns.ActionButtons = actionButtons

local current            -- { offer, pick, why, judged, at, done }
local marker, reason

local function showMarker(btn, why, pad, card, bottomButton)
  if not marker then
    marker = CreateFrame("Frame", "EBCardPickerMarker", UIParent)
    marker:SetFrameStrata("FULLSCREEN_DIALOG")
    marker.glow = marker:CreateTexture(nil, "OVERLAY")
    marker.glow:SetTexture("Interface\\Buttons\\UI-ActionButton-Border")
    marker.glow:SetBlendMode("ADD")
    marker.glow:SetVertexColor(0.3, 1, 0.4)
    marker.glow:SetAllPoints()

    reason = CreateFrame("Frame", nil, UIParent)
    reason:SetFrameStrata("FULLSCREEN_DIALOG")
    reason:SetFrameLevel(marker:GetFrameLevel() + 1)
    reason:SetClampedToScreen(true)
    reason:SetWidth(420)
    reason:SetBackdrop({bgFile = "Interface\\Buttons\\WHITE8X8"})
    reason:SetBackdropColor(0.04, 0.06, 0.05, 0.96)
    reason.text = reason:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    reason.text:SetPoint("TOPLEFT", 10, -7)
    reason.text:SetPoint("TOPRIGHT", -10, -7)
    reason.text:SetJustifyH("CENTER")
    reason.text:SetTextColor(0.75, 1, 0.78)
  end
  marker:ClearAllPoints()
  marker:SetPoint("TOPLEFT", btn, "TOPLEFT", -pad, pad)
  marker:SetPoint("BOTTOMRIGHT", btn, "BOTTOMRIGHT", pad, -pad)
  marker:Show()

  local message = "Card Picker: " .. why
  if reason.text:GetText() ~= message then
    reason.text:SetText(message)
    reason:SetHeight(reason.text:GetStringHeight() + 14)
  end
  reason:ClearAllPoints()
  local cardTop = (card:GetTop() or 0) * card:GetEffectiveScale()
  local spaceAbove = UIParent:GetHeight() * UIParent:GetEffectiveScale() - cardTop
  if spaceAbove >= (reason:GetHeight() + 12) * reason:GetEffectiveScale() then
    reason:SetPoint("BOTTOM", card, "TOP", 0, 12)
  else
    reason:SetPoint("TOP", bottomButton or card, "BOTTOM", 0, -12)
  end
  reason:Show()
end

local function hideMarker()
  if marker then marker:Hide(); reason:Hide() end
end

local function logDecision(offer, pick, why, judged, how)
  local d = db()
  local cards = {}
  for i, j in ipairs(judged or {}) do cards[i] = j.link or j.name end
  table.insert(d.log, 1, { t = date("%Y-%m-%d %H:%M"), who = UnitName("player"), cards = cards, pick = pick, why = why, how = how,
                           from = offer.cards[1] and offer.cards[1].mapName or "" })
  while #d.log > 300 do table.remove(d.log) end
  if ns.RefreshLog then ns.RefreshLog() end
end

-- runs while a choice is waiting: once Ebonhold's window has dealt the cards, mark or click
local runner = CreateFrame("Frame")
runner:Hide()
runner:SetScript("OnUpdate", function(self, el)
  local cur = current
  if not cur then self:Hide(); hideMarker(); return end
  local win = rawget(_G, "EbonholdCacheCards")
  if not (win and win:IsShown()) then
    -- not on screen (a fight, an echo choice, closed with the cross): wait for it
    hideMarker()
    if cur.shownAt and not cur.done and not InCombatLockdown() and not UnitAffectingCombat("player") then
      -- the player closed the cards: no automatic opening for a while
      ns.pausedUntil = GetTime() + 120
      cur.shownAt = nil
    end
    if GetTime() - cur.at > 600 then current = nil end
    return
  end
  if cur.done and cur.clickedAt and GetTime() - cur.clickedAt > 3 then
    cur.done, cur.clickedAt = nil, nil          -- the click came too early (still dealing): try again
  end
  local d = db()
  if d.mode == "off" then hideMarker(); return end
  local btns = cardButtons()
  local de, pass = actionButtons(btns)
  local now = GetTime()
  if cur.pick == nil then
    -- Give the native window time to reveal its action buttons, including on offers
    -- that omit the disenchant flags.
    if not cur.dealStartedAt then cur.dealStartedAt = now end
    if not btns[1] or now - cur.dealStartedAt < 1.1 then return end
    for i, card in ipairs(cur.offer.cards) do
      if de[i] then card.de = true end
    end
    local waitForItemInfo = now - cur.at < 5
    local pick, why, judged, action = ns.Choose(cur.offer, cur.unavailableDE, waitForItemInfo)
    if not pick and why == "item info not loaded yet" and waitForItemInfo then return end
    cur.pick, cur.why, cur.judged, cur.action = pick or false, why, judged, action or "take"
    cur.shownAt = GetTime()
    if not pick then
      if d.chat then print(CHAT .. "your choice (" .. why .. ")") end
      logDecision(cur.offer, nil, why, judged, "left to you")
    end
  end
  local btn
  if cur.action == "take" then btn = cur.pick and btns[cur.pick]
  else
    if cur.action == "de" then btn = cur.pick and de[cur.pick] else btn = pass end
  end
  local canClick = btn and btn:IsVisible()
  if canClick and cur.action == "de" then
    local enabled = btn:IsEnabled()
    canClick = enabled and enabled ~= 0
  end
  if not canClick then
    hideMarker()
    -- A flagged card may lack a usable native Disenchant button.
    if cur.action == "de" and not cur.done and now - cur.shownAt >= 1.1 then
      cur.unavailableDE = cur.unavailableDE or {}
      cur.unavailableDE[cur.pick] = true
      cur.pick = nil
    end
    return
  end
  local card = btns[cur.pick] or btns[1] or btn
  local bottomButton = de[cur.pick]
  if pass and (not bottomButton or (pass:GetBottom() or 0) < (bottomButton:GetBottom() or 0)) then
    bottomButton = pass
  end
  showMarker(btn, cur.why, cur.action == "take" and 40 or 6, card, bottomButton)
  if d.mode ~= "auto" or cur.done then return end
  if IsShiftKeyDown() then cur.shownAt = GetTime(); return end          -- hold Shift: choose yourself
  if GetTime() - cur.shownAt < (d.delay or 0.6) then return end
  local click = btn:GetScript("OnClick")
  if click then
    cur.tries = (cur.tries or 0) + 1
    local pick, action, why = cur.pick, cur.action, cur.why
    cur.done, cur.clickedAt = true, GetTime()
    click(btn, "LeftButton")
    if cur.pick ~= pick or cur.action ~= action or cur.why ~= why then return end
    local j = cur.judged and cur.judged[cur.pick]
    if not cur.logged then
      cur.logged = true
      local verb = cur.action == "pass" and "passed" or cur.action == "de" and "disenchanted" or "took"
      if d.chat then print(CHAT .. verb .. (cur.action == "pass" and "" or (" " .. (j and (j.link or j.name) or "?"))) .. " - " .. cur.why) end
      logDecision(cur.offer, cur.pick, cur.why, cur.judged, "auto")
    end
  end
end)

local function onOffer(body)
  local kind = body:match("^(%u+)|")
  local d = db()
  if kind == "OFFER" then
    if d.mode == "off" then return end
    local offer = parseOffer(body)
    if not offer then return end
    for _, c in ipairs(offer.cards) do       -- ask the server for the items now
      if not GetItemInfo(c.item) then scan:SetHyperlink(c.item) end
    end
    hideMarker()
    current = { offer = offer, at = GetTime() }
    runner:Show()
  elseif kind == "OK" then
    -- in Suggest mode the player picked: note whether it was our card
    if current and not current.done and current.pick then
      local entry = tonumber(body:match("^OK|(%d+)"))
      local took
      for i, c in ipairs(current.offer.cards) do if c.entry == entry then took = i end end
      logDecision(current.offer, took or current.pick, current.why, current.judged,
        took == current.pick and "you took the suggestion" or "you chose another card")
    end
    current = nil; hideMarker()
  elseif kind == "SKIP" then
    -- the choice was passed on (by us or the player)
    if current and not current.done then
      logDecision(current.offer, nil, current.why or "", current.judged,
        current.action == "pass" and "you took the suggestion (pass)" or "you passed")
    end
    current = nil; hideMarker()
  elseif kind == "FAIL" then
    if body:match("^FAIL|disenchant") then
      if current and current.pick and current.action == "de" then
        current.unavailableDE = current.unavailableDE or {}
        current.unavailableDE[current.pick] = true
        current.pick, current.done, current.clickedAt, current.logged = nil, nil, nil, nil
        hideMarker()
      end
    elseif body:match("^FAIL|bags") then
      if d.mode == "auto" then print(CHAT .. "your bags are full - make room, then click the bag on your player frame (or /cache).") end
      if current then current.done, current.clickedAt = true, nil end
      ns.pausedUntil = GetTime() + 60
    else
      current = nil; hideMarker()
    end
  end
end

-- addon messages, with Ebonhold's chunking ("<id>\t@<mid>\t<idx>/<total>\t<slice>")
local parts = {}
local ev = CreateFrame("Frame")
ev:RegisterEvent("CHAT_MSG_ADDON")
ev:SetScript("OnEvent", function(_, event, prefix, msg)
  if event == "CHAT_MSG_ADDON" then
    if prefix ~= PREFIX or type(msg) ~= "string" then return end
    local id, rest = msg:match("^(%d+)\t(.*)$")
    if id ~= OFFER_ID then return end
    local mid, idx, tot, slice = rest:match("^@(%x%x%x%x)\t(%x%x%x)/(%x%x%x)\t(.*)$")
    if mid then
      local p = parts[mid] or {}
      parts[mid] = p
      p[tonumber(idx, 16)] = slice
      local total = tonumber(tot, 16)
      for i = 1, total do if not p[i] then return end end
      rest = table.concat(p, "", 1, total)
      parts[mid] = nil
    end
    local ok, err = pcall(onOffer, rest)
    if not ok and db().debug then print(CHAT .. "error: " .. tostring(err)) end
  end
end)

ns.loginAt = GetTime()
-- Auto: when Ebonhold's bag appears (cards closed with the cross, or new hands while the window was closed)
local bagWatch = CreateFrame("Frame")
bagWatch:SetScript("OnUpdate", function(self, el)
  self.t = (self.t or 0) + el
  if self.t < 2 then return end
  self.t = 0
  local d = db()
  if d.mode ~= "auto" or not d.openWaiting or InCombatLockdown() or UnitAffectingCombat("player") then return end
  if GetTime() < (ns.pausedUntil or 0) or GetTime() - (ns.loginAt or 0) < 15 then return end
  local bag, win = rawget(_G, "EbonholdLootCardsBag"), rawget(_G, "EbonholdCacheCards")
  if bag and bag:IsShown() and not (win and win:IsShown()) and not (current and current.done) then
    local click = bag:GetScript("OnClick")
    if click then click(bag, "LeftButton") end
  end
end)
