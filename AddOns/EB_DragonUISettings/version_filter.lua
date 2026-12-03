-- EB_DragonUISettings: show only the settings Ebonhold's DragonUI actually has.
-- Ebonhold embeds its own version of DragonUI (some modules removed or changed). Every control that
-- stores a setting names it (opts.dbPath). If that setting doesn't exist in Ebonhold's DragonUI - not
-- saved and not among its defaults - the control is left out, so nothing can be set that their copy
-- doesn't read. Controls that fail to build (a module Ebonhold removed) are skipped instead of erroring.
local addon = DragonUI
local C = addon and addon.PanelControls
if not C then return end

local hidden = 0
local function exists(path)
  local ok, v = pcall(C.GetDBValue, C, path)
  return ok and v ~= nil
end

local function stub()
  -- a do-nothing widget: callers may call SetDisabled / SetValue / etc. on it
  return setmetatable({}, { __index = function() return function() end end })
end

for _, name in ipairs({ "AddToggle", "AddModuleToggle", "AddSlider", "AddDropdown", "AddColorPicker", "AddColor",
                        "AddEditBox", "AddKeybinding", "AddVisibilityFadeToggles" }) do
  local orig = C[name]
  if type(orig) == "function" then
    C[name] = function(self, parent, opts, ...)
      if type(opts) == "table" and opts.dbPath and not exists(opts.dbPath) then
        hidden = hidden + 1
        return stub()
      end
      local ok, w = pcall(orig, self, parent, opts, ...)
      if not ok then
        hidden = hidden + 1
        if EBDUISettings then EBDUISettings.lastError = w end
        return stub()
      end
      return w
    end
  end
end

function C.EBHiddenCount() return hidden end
