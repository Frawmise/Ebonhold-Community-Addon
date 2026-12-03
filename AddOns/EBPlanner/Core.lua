-- Ebonhold Planner: core - saved data, settings and events. (The Soul Ash achievements moved to
-- Ebonhold Tracker on 2026-12-01, with the Call Board weeklies and the Death Contracts.)
-- Read-only towards the game: it asks the client for achievements, mounts and companions
-- and saves them to WTF\Account\<account>\SavedVariables\EBPlanner.lua when you log out.
local ADDON, ns = ...
ns.VERSION = "2.0.0"

local DEFAULTS = {
  settings = {
    scale = 1.0, locked = false, minimap = true, minimapAngle = 215,
    lootAlerts = true, tooltipLine = true, debug = false,
    tab = "char", sub = {},
  },
  chars = {}, account = {}, history = {}, lootlog = {}, debug = {}, debugSeq = 0,
}

-- Debug log (Settings > Debug log): kept in the saved file, read by Ebonhold DB into
-- ebonhold_data\logs\addon-<account>.log. Lines are "seq|time|text"; the last 2000 are kept.
function ns.Debug(fmt, ...)
  local db = ns.db
  if not db or not db.settings.debug then return end
  local ok, text = pcall(string.format, fmt, ...)
  db.debugSeq = (db.debugSeq or 0) + 1
  db.debug[#db.debug + 1] = db.debugSeq .. "|" .. date("%Y-%m-%d %H:%M:%S") .. " " .. (ok and text or fmt)
  while #db.debug > 2000 do table.remove(db.debug, 1) end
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
  EBPlannerDB = EBPlannerDB or {}
  fill(EBPlannerDB, DEFAULTS)
  ns.db = EBPlannerDB
  ns.charKey = UnitName("player") .. " - " .. (GetRealmName() or "?")
  -- bags and banks moved to Ebonhold Inventory (2.0.0): drop the old copies
  for _, c in pairs(ns.db.chars) do
    if type(c) == "table" then c.bags, c.bank, c.extbank = nil, nil, nil end
  end
  ns.db.account.warband = nil
end

-- ---------------------------------------------------------------- character snapshot (read by Ebonhold DB)

function ns.ReadGear()
  local eq = {}
  for slot = 1, 19 do
    local link = GetInventoryItemLink("player", slot)
    if link then eq[slot] = link:match("|H(item:[^|]+)|h") end
  end
  return eq
end

-- read the worn gear while playing (login, every equipment change)
function ns.SaveGear()
  if not ns.db then return end
  local eq = ns.ReadGear()
  if next(eq) then
    local c = ns.db.chars[ns.charKey] or {}
    c.equipped = eq
    ns.db.chars[ns.charKey] = c
  end
end

function ns.Snapshot()
  local _, class = UnitClass("player")
  local c = { class = class, level = UnitLevel("player"), faction = UnitFactionGroup("player"),
              updated = date("%Y-%m-%d %H:%M"), mounts = {}, pets = {} }
  for kind, list in pairs({ MOUNT = c.mounts, CRITTER = c.pets }) do
    for i = 1, GetNumCompanions(kind) do
      local _, _, spell = GetCompanionInfo(kind, i)
      if spell then list[#list + 1] = spell end
    end
  end
  local old = ns.db.chars[ns.charKey]
  if old and #c.mounts + #c.pets == 0 and ((#(old.mounts or {})) + (#(old.pets or {}))) > 0 then
    c.mounts, c.pets = old.mounts, old.pets     -- the client answered 0 too early
  end
  -- worn gear: at logout the game no longer answers, so keep what was read while playing
  c.equipped = ns.ReadGear()
  if not next(c.equipped) then c.equipped = (old and old.equipped) or {} end
  for k, v in pairs(old or {}) do if c[k] == nil then c[k] = v end end   -- keep Echoes, affixes, builds
  ns.db.chars[ns.charKey] = c
  ns.Debug("snapshot %s: level %s, %d mounts, %d pets, %d equipped", ns.charKey, tostring(c.level),
    #c.mounts, #c.pets, (function() local n = 0 for _ in pairs(c.equipped) do n = n + 1 end return n end)())
end

-- ---------------------------------------------------------------- events

local ev = CreateFrame("Frame")
ns.events = ev
ev:RegisterEvent("PLAYER_LOGIN")
ev:RegisterEvent("PLAYER_LOGOUT")
ev:RegisterEvent("PLAYER_ENTERING_WORLD")
ev:RegisterEvent("UNIT_INVENTORY_CHANGED")
ev:SetScript("OnEvent", function(self, event, ...)
  if event == "PLAYER_LOGIN" then
    ns.Init()
    if ns.db.settings.tab == "ach" then ns.db.settings.tab = "char" end   -- that page moved to Ebonhold Tracker
    ns.Debug("login %s, addon %s", ns.charKey, ns.VERSION)
    if ns.SetupUI then ns.SetupUI() end
  elseif event == "PLAYER_LOGOUT" then
    if ns.db then pcall(ns.Snapshot) end
  elseif event == "PLAYER_ENTERING_WORLD" or (event == "UNIT_INVENTORY_CHANGED" and ... == "player") then
    pcall(ns.SaveGear)
  end
end)

SLASH_EBPLANNER1, SLASH_EBPLANNER2 = "/ebp", "/ebplanner"
SlashCmdList["EBPLANNER"] = function() if ns.Toggle then ns.Toggle() end end
