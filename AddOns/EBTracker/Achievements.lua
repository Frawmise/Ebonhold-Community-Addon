-- Ebonhold Tracker: the Soul Ash achievements page (moved from Ebonhold Planner) and the settings.
local ADDON, ns = ...
local C = setmetatable({}, { __index = function(_, k) return ns.C[k] end })

local function pct(n) return ("+%d%%"):format(n) end
local function num(n)
  n = math.floor(n or 0)
  local s = tostring(n)
  while true do
    local k
    s, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2")
    if k == 0 then break end
  end
  return s
end

-- Effort as a range (runs, drops and luck vary): minutes or hours while it fits in one of your play
-- days, else days at your hours per day. Low end ~0.7x, high end ~1.5x the estimate.
local function span(lo, hi, unit, fmt)
  local a, b = fmt(lo), fmt(hi)
  return a == b and ("~" .. a .. " " .. unit) or (a .. "-" .. b .. " " .. unit)
end
local function hoursText(h)
  if not h then return "" end
  local perDay = ns.db.settings.hoursPerDay or 3
  local lo, hi = h * 0.7, h * 1.5
  if hi < 1 then return span(lo * 60, hi * 60, "min", function(m) return tostring(math.max(5, math.floor(m / 5 + 0.5) * 5)) end) end
  if hi <= perDay then return span(lo, hi, "h", function(x) return tostring(math.max(1, math.floor(x + 0.5))) end) end
  return span(lo / perDay, hi / perDay, "days", function(d) return d < 10 and (("%.1f"):format(d):gsub("%.0$", "")) or tostring(math.floor(d + 0.5)) end)
end

local function progressText(r)
  if r.done then return "done" end
  if r.have and r.need and r.need > 1 then return num(r.have) .. " / " .. num(r.need) end
  return ""
end

-- tooltip for one Soul Ash achievement
local function achTooltip(r)
  return function(tt)
    tt:AddLine(r.name, 1, 1, 1)
    tt:AddLine(pct(r.bonus) .. " Soul Ashes  ·  " .. r.group, 0.62, 0.45, 1)
    if r.desc then tt:AddLine(r.desc, 0.8, 0.8, 0.8, true) end
    if r.unknown then tt:AddLine("Not found in your achievement list.", 1, 0.5, 0.3, true) end
    if r.done then tt:AddLine("Completed " .. r.done, 0.35, 0.85, 0.45) return end
    if r.have and r.need and r.need > 1 then tt:AddLine(("Progress: %s / %s"):format(num(r.have), num(r.need)), 1, 1, 1) end
    if r.missing and #r.missing > 0 then
      tt:AddLine(" ")
      tt:AddLine("Still to do:", 1, 0.82, 0)
      for i = 1, math.min(15, #r.missing) do tt:AddLine("  " .. r.missing[i], 0.85, 0.85, 0.85) end
      if #r.missing > 15 then tt:AddLine(("  ... and %d more"):format(#r.missing - 15), 0.6, 0.6, 0.6) end
    end
    if r.hours then
      tt:AddLine(" ")
      tt:AddLine(("Estimated effort: %s (about %.1f h of play, varies with drops and luck)"):format(hoursText(r.hours), r.hours), 0.8, 0.8, 0.8)
      if r.why then
        tt:AddLine(("Why: ~%.0f h for all of it x %d%% left x Torment %.2f"):format(r.why.base, math.floor(r.why.left * 100 + 0.5),
          r.why.hard), 0.6, 0.6, 0.65, true)
      end
      if r.paceDays then tt:AddLine(("At your pace: about %d day(s)"):format(math.ceil(r.paceDays)), 0.8, 0.8, 0.8) end
      if r.torment then
        tt:AddLine(("Torment %s - your comfort Torment is %s"):format(ns.ROMAN_OF[r.torment] or r.torment,
          ns.ComfortTorment() > 0 and ns.ROMAN_OF[ns.ComfortTorment()] or "Normal"), 0.8, 0.8, 0.8)
      end
      if r.outOfReach then tt:AddLine("Far above your comfort Torment for now.", 1, 0.5, 0.3, true) end
    end
  end
end

local function achRow(r, indent)
  local color = r.done and C.good or (r.outOfReach or r.unknown) and C.muted or C.text
  local mark = r.done and "|cff59d973+|r " or "|cff8c8c99-|r "
  local bar = (not r.done and r.have and r.need and r.need > 1) and (r.have / r.need) or nil
  ns.Row(mark .. r.name, { indent = indent, color = color, bar = bar,
    right = (r.done and "" or progressText(r) .. "   ") .. pct(r.bonus),
    rightColor = r.done and C.good or C.gold, tooltip = achTooltip(r),
    stripe = r.done and { 0.35, 0.85, 0.45, 0.8 } or (r.outOfReach and { 1.0, 0.55, 0.30, 0.6 }) or nil })
end

-- ---------------------------------------------------------------- Achievements

ns.collapsed = {}

ns.pages.ach = function(sub)
  local st = ns.AshStatus()
  if not st then
    ns.Row("Soul Ash achievements", { header = true })
    for _, l in ipairs({ "The list of Soul Ash achievements comes from the Project Ebonhold player guide.",
                         "In Ebonhold DB press 'Send to the Tracker' (Settings > Ebonhold Tracker) - it reads",
                         "the guide and gives the list to this addon. Then /reload." }) do
      ns.Row(l, { color = C.muted })
    end
    return
  end
  ns.lastStatus = st
  ns.Row("Soul Ash from achievements",
    { header = true, height = 26, size = 15, bar = st.total / math.max(1, st.max),
      right = ("|cffffd24d%s|r |cff8c8c99of %s|r"):format(pct(st.total), pct(st.max)),
      tooltip = function(tt)
        tt:AddLine("Soul Ash multiplier from achievements", 1, 1, 1)
        tt:AddLine("Each bonus adds to your account's multiplier. Ranks you skipped count too:", 0.8, 0.8, 0.8, true)
        tt:AddLine("a higher rank completes the lower ones.", 0.8, 0.8, 0.8, true)
        tt:AddLine(" ")
        tt:AddLine("Comfort Torment weighs the 'Best next' list - set it in Settings.", 0.6, 0.6, 0.6, true)
      end })
  ns.Row(("Comfort Torment: %s%s   ·   %d h a day"):format(st.comfort > 0 and ns.ROMAN_OF[st.comfort] or "Normal",
    ns.db.settings.comfortAuto and " (auto, from your clears)" or "", ns.db.settings.hoursPerDay or 3),
    { color = C.muted, size = 11, onClick = function() ns.Show("settings") end,
      tooltip = function(tt) tt:AddLine("Change these in Settings", 1, 1, 1) end })
  ns.Gap(6)
  if sub == "best" then
    ns.Row("Best value for your time", { header = true, right = "est. effort   bonus" })
    for _, r in ipairs(ns.BestNext(st, 30)) do
      local color = (r.outOfReach or r.unknown) and C.muted or C.text
      ns.Row(r.name, { color = color, indent = 4, right = hoursText(r.hours) .. "     |cffffd24d" .. pct(r.bonus) .. "|r",
        bar = (r.have and r.need and r.need > 1) and r.have / r.need or nil, tooltip = achTooltip(r),
        stripe = r.outOfReach and { 1.0, 0.55, 0.30, 0.6 } or { 1.0, 0.78, 0.30, 0.5 } })
    end
    ns.Gap(8)
    ns.Row("Weighted by: what's left, how much harder its Torment is than your comfort Torment,", { color = C.muted, size = 11 })
    ns.Row("and your own pace on counters (learned from your saves).", { color = C.muted, size = 11 })
  elseif sub == "all" then
    for _, g in ipairs(st.groups) do
      local open = not ns.collapsed[g.name]
      ns.Row((open and "- " or "+ ") .. g.name, { header = true, right = ("%d/%d   %s / %s"):format(g.done, g.count, pct(g.bonus), pct(g.max)),
        onClick = function() ns.collapsed[g.name] = open; ns.Render() end })
      if open then
        for _, r in ipairs(g.rows) do achRow(r, 10) end
      end
    end
  else -- overview
    for _, g in ipairs(st.groups) do
      ns.Row(g.name, { bar = g.bonus / math.max(1, g.max), right = ("%d/%d   %s / %s"):format(g.done, g.count, pct(g.bonus), pct(g.max)),
        rightColor = g.bonus == g.max and C.good or C.text,
        onClick = function() ns.collapsed = {}; for _, o in ipairs(st.groups) do ns.collapsed[o.name] = o.name ~= g.name end; ns.Show("ach", "all") end,
        tooltip = function(tt) tt:AddLine(g.name, 1, 1, 1); tt:AddLine("Click to see its achievements", 0.6, 0.6, 0.6) end })
    end
    ns.Gap(10)
    ns.Row("Next up", { header = true, right = "est. effort   bonus" })
    for _, r in ipairs(ns.BestNext(st, 5)) do
      ns.Row(r.name, { indent = 4, right = hoursText(r.hours) .. "     |cffffd24d" .. pct(r.bonus) .. "|r", tooltip = achTooltip(r),
        stripe = { 1.0, 0.78, 0.30, 0.5 } })
    end
  end
end

-- ---------------------------------------------------------------- settings

local function toggle(label, key, after, tip)
  local s = ns.db.settings
  ns.Row(label, { right = s[key] and "|cff59d973On|r" or "|cff8c8c99Off|r",
    onClick = function() s[key] = not s[key]; if after then after(s[key]) end; ns.Render() end,
    tooltip = tip and function(tt) tt:AddLine(label, 1, 1, 1); tt:AddLine(tip, 0.8, 0.8, 0.8, true); tt:AddLine("Click to switch", 0.6, 0.6, 0.6) end })
end

-- label ............ [<] value [>]   (shift-click: bigger steps; the ends grey out at the limits)
local function stepper(label, value, onStep, tip, opts)
  opts = opts or {}
  local r = ns.Row(label, { right = value, rightColor = C.text,
    step = { onStep = onStep, big = opts.big, atMin = opts.atMin, atMax = opts.atMax },
    tooltip = function(tt) tt:AddLine(label, 1, 1, 1); if tip then tt:AddLine(tip, 0.8, 0.8, 0.8, true) end
      tt:AddLine("< and > change it" .. (opts.big and " · shift-click: steps of " .. opts.big or ""), 0.6, 0.6, 0.6) end })
  -- right-click on the line still goes down, for anyone used to it
  r:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  r:SetScript("OnClick", function(_, btn) if btn == "RightButton" and not opts.atMin then onStep(-1); ns.Render() end end)
end

ns.pages.settings = function()
  local s = ns.db.settings
  ns.Row("Settings", { header = true })
  ns.Gap(4)
  ns.Row("Achievements", { header = true, size = 12 })
  toggle("Comfort Torment: automatic", "comfortAuto", nil,
    "Automatic: two steps below the highest Torment you have unlocked. Switch it off to set it yourself.")
  if not s.comfortAuto then
    stepper("Comfort Torment", s.comfort > 0 and ns.ROMAN_OF[s.comfort] or "Normal", function(d)
      s.comfort = math.max(0, math.min(30, (s.comfort or 0) + d))
    end, "The Torment you clear comfortably today. Lower ones count as quicker, higher ones as slower in 'Best next'.",
    { big = 5, atMin = (s.comfort or 0) <= 0, atMax = (s.comfort or 0) >= 30 })
  else
    ns.Row("Comfort Torment", { right = (ns.ComfortTorment() > 0 and ns.ROMAN_OF[ns.ComfortTorment()] or "Normal") ..
      ((ns.highestClear or 0) > 0 and " (auto: your highest dungeon clears)" or " (auto: two below your highest unlock)") })
  end
  stepper("Hours you play per day", tostring(s.hoursPerDay or 3), function(d)
    s.hoursPerDay = math.max(1, math.min(16, (s.hoursPerDay or 3) + d))
  end, "Effort longer than one play day is shown in days at this many hours a day.",
  { big = 4, atMin = (s.hoursPerDay or 3) <= 1, atMax = (s.hoursPerDay or 3) >= 16 })
  ns.Gap(6)
  ns.Row("Recipes", { header = true, size = 12 })
  toggle("Chat note when a pin is done", "chat", nil, "A short line in chat when you have crafted as many as a pinned recipe asks for.")
  toggle("Warn when entering a raid whose weekly isn't taken", "raidWarn", nil, "Raid warning text, a chat line and a sound, once per raid each session.")
  toggle("Item tooltip lines", "tooltip", nil,
    "A few lines under an item's tooltip: what it is, which professions use it, who sells it, and how many your pins and the Call Board need.")
  local AL = { both = "Known and unknown", unknown = "Only unknown", off = "Off" }
  local ALN = { both = "unknown", unknown = "off", off = "both" }
  ns.Row("Affix line in item tooltips", { right = AL[s.affixLine or "both"], rightColor = C.text,
    onClick = function() s.affixLine = ALN[s.affixLine or "both"]; ns.Render() end,
    tooltip = function(tt)
      tt:AddLine("Affix line in item tooltips", 1, 1, 1)
      tt:AddLine("On gear with an affix: green when you know it, red when you don't (needs the Enchanted Anvil opened once). Click to switch: known and unknown / only unknown / off.", 0.8, 0.8, 0.8, true)
    end })
  ns.Gap(6)
  ns.Row("Window", { header = true, size = 12 })
  stepper("Window scale", ("%d%%"):format(math.floor((s.scale or 1) * 100 + 0.5)), function(d)
    s.scale = math.max(0.6, math.min(1.6, (s.scale or 1) + d * 0.05))
    ns.frame:SetScale(s.scale)
  end, nil, { big = 4, atMin = (s.scale or 1) <= 0.6, atMax = (s.scale or 1) >= 1.6 })
  toggle("Lock window position", "locked")
  toggle("Minimap button", "minimap", function(on) if on then ns.minimapButton:Show() else ns.minimapButton:Hide() end end)
  ns.Gap(10)
  ns.Row(("Ebonhold Tracker %s  ·  /ebt opens this window  ·  /ebt recipes, affixes, legendaries, raids, weeklies, ach"):format(ns.VERSION), { color = C.muted, size = 11, wrap = true })
end
