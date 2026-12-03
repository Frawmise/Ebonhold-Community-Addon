-- Ebonhold Planner: the pages shown in the main area.
local ADDON, ns = ...
local C = setmetatable({}, { __index = function(_, k) return ns.C[k] end })

-- ---------------------------------------------------------------- pages that come with the next steps

local function soon(lines)
  for _, l in ipairs(lines) do ns.Row(l, { color = C.muted }) end
end

local SLOT_NAMES = { "Head", "Neck", "Shoulder", "Shirt", "Chest", "Waist", "Legs", "Feet", "Wrist", "Hands",
  "Finger 1", "Finger 2", "Trinket 1", "Trinket 2", "Back", "Main Hand", "Off Hand", "Ranged / Relic", "Tabard" }
local TIER_NAMES = { [1] = "Torment I-III", [2] = "Torment IV-VII", [3] = "Torment VIII-IX", [4] = "Torment X+" }
local QCOL = { [0] = { 0.62, 0.62, 0.62 }, { 1, 1, 1 }, { 0.12, 1, 0 }, { 0, 0.44, 0.87 }, { 0.64, 0.21, 0.93 }, { 1, 0.5, 0 }, { 0.9, 0.8, 0.5 }, { 0.9, 0.8, 0.5 } }

ns.pages.char = function(sub)
  local plans = ns.MyBuilds and #ns.MyBuilds() > 0
  ns.Row(ns.charKey, { header = true })
  if sub == "gear" or not sub then
    ns.Row("What you wear now - hover for the item's tooltip", { color = C.muted, size = 11 })
    for slot = 1, 19 do
      local link = GetInventoryItemLink("player", slot)
      if link then
        local name, _, q, ilvl, _, _, _, _, _, tex = GetItemInfo(link)
        local id = tonumber(link:match("item:(%d+)")) or 0
        local tier = id >= 1000000 and math.floor(id / 1000000) or 0
        ns.Row(name or link, { icon = tex, height = 22, item = link, color = QCOL[q or 1],
          right = (TIER_NAMES[tier] and ("|cffff8c4d" .. TIER_NAMES[tier] .. "|r  ") or "") .. (ilvl and ("iLvl " .. ilvl) or ""),
          tooltip = function(tt) tt:AddLine(" "); tt:AddLine(SLOT_NAMES[slot], 0.6, 0.6, 0.65) end })
      else
        ns.Row(SLOT_NAMES[slot] .. ": empty", { color = C.muted, height = 22 })
      end
    end
    ns.Gap(8)
  end
  if not plans then
    soon({ "Builds imported from Ebonhold DB's planner show in 'Plan', with where to get each item.",
           "Ebonhold DB already reads this gear after each logout (planner: 'In game')." })
  end
end

ns.pages.echo = function(sub)
  ns.Row("Echo Plan", { header = true })
  soon({ "Your planned Echoes, the tomes still to farm and your Orb budget",
         "show up here once a plan with Echoes was sent from Ebonhold DB.",
         "(This page arrives with the next update.)" })
end

ns.pages.loot = function()
  ns.Row("Loot Log", { header = true })
  soon({ "Items on any of your characters' plans that you loot get listed here,",
         "with who needs them - handy for mailing to alts.",
         "(This page arrives with the plans.)" })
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
  ns.Row("Plans & loot", { header = true, size = 12 })
  toggle("Loot alerts", "lootAlerts", nil, "A short note when you loot an item that is on one of your characters' plans.")
  toggle("Plan line in item tooltips", "tooltipLine", nil, "Shows '* In plan: character - plan' on items you planned.")
  ns.Gap(6)
  ns.Row("Window", { header = true, size = 12 })
  stepper("Window scale", ("%d%%"):format(math.floor((s.scale or 1) * 100 + 0.5)), function(d)
    s.scale = math.max(0.6, math.min(1.6, (s.scale or 1) + d * 0.05))
    ns.frame:SetScale(s.scale)
  end, nil, { big = 4, atMin = (s.scale or 1) <= 0.6, atMax = (s.scale or 1) >= 1.6 })
  toggle("Lock window position", "locked")
  toggle("Minimap button", "minimap", function(on) if on then ns.minimapButton:Show() else ns.minimapButton:Hide() end end)
  ns.Gap(6)
  ns.Row("Troubleshooting", { header = true, size = 12 })
  toggle("Debug log", "debug", function(on) ns.Debug("debug log switched on") end,
    "Writes what the addon reads (snapshots, banks, plans) into its saved file. Ebonhold DB copies it to ebonhold_data\\logs\\addon-<account>.log after you log out or /reload - handy to fine-tune things. Leave it off otherwise.")
  ns.Row(("%d lines in the debug log"):format(#(ns.db.debug or {})), { color = C.muted, size = 11,
    right = "|cffa070ffclear|r", onClick = function() ns.db.debug = {}; ns.Render() end })
  ns.Gap(10)
  ns.Row(("Ebonhold Planner %s  ·  /ebp opens this window"):format(ns.VERSION), { color = C.muted, size = 11 })
end
