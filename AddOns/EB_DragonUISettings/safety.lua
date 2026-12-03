-- EB_DragonUISettings: safety around Ebonhold's built-in DragonUI.
--  * Before the panel opens the first time in a session, a copy of DragonUI's saved settings is kept
--    (the last 5 copies). "/duo restore" puts the newest copy back and reloads the interface.
--  * Changes that need a reload are staged by the panel and only applied on /rl (upstream behaviour).
--  * Only settings that Ebonhold's DragonUI actually has are shown (version_filter.lua).
local addon = DragonUI
if not addon then
  print("|cffff4444DragonUI Settings:|r Ebonhold's DragonUI isn't loaded - nothing to configure.")
  return
end

EBDUISettings = EBDUISettings or {}
local S = EBDUISettings

local function copy(t, seen)
  if type(t) ~= "table" then return t end
  seen = seen or {}
  if seen[t] then return nil end
  seen[t] = true
  local o = {}
  for k, v in pairs(t) do if type(v) ~= "function" and type(v) ~= "userdata" then o[k] = copy(v, seen) end end
  return o
end

function S.Backup(reason)
  if not DragonUIDB then return end
  EBDUISettingsBackup = EBDUISettingsBackup or {}
  table.insert(EBDUISettingsBackup, 1, { time = date("%Y-%m-%d %H:%M:%S"), reason = reason, data = copy(DragonUIDB) })
  while #EBDUISettingsBackup > 5 do table.remove(EBDUISettingsBackup) end
end

function S.Restore(i)
  local b = EBDUISettingsBackup and EBDUISettingsBackup[i or 1]
  if not b then print("|cff1784d1DragonUI Settings:|r no backup yet.") return end
  for k in pairs(DragonUIDB) do DragonUIDB[k] = nil end
  for k, v in pairs(copy(b.data)) do DragonUIDB[k] = v end
  print("|cff1784d1DragonUI Settings:|r settings from " .. b.time .. " restored - reloading.")
  ReloadUI()
end

local backedUp = false
function S.Open(tab)
  if not backedUp then S.Backup("before opening the settings"); backedUp = true end
  if addon.OptionsPanel then addon.OptionsPanel:Toggle(tab) end
end

SLASH_EBDUISETTINGS1 = "/duo"
SLASH_EBDUISETTINGS2 = "/dragonsettings"
SlashCmdList["EBDUISETTINGS"] = function(msg)
  msg = (msg or ""):lower():match("^%s*(.-)%s*$")
  if msg == "restore" then S.Restore(1)
  elseif msg:match("^restore %d$") then S.Restore(tonumber(msg:match("%d")))
  elseif msg == "backups" then
    for i, b in ipairs(EBDUISettingsBackup or {}) do print(("  %d. %s (%s)"):format(i, b.time, b.reason or "")) end
    print("  /duo restore [n] puts one back (1 = newest).")
  else S.Open() end
end
