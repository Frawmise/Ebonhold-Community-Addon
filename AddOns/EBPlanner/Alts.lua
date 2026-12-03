-- Ebonhold Planner: your characters side by side - the Soul Ashes and Shards they hold - and a warning before a
-- Prestige would erase Soul Ashes another character still holds. Read-only, like the rest of the addon.
-- (The Call Board weeklies and the Death Contracts moved to Ebonhold Tracker on 2026-12-01.)
--
-- Where it comes from (all of it is what Ebonhold's own interface is told by the server):
--   run Soul Ashes / Shards  - EbonholdPlayerRunData (the run frame's data, a global of Ebonhold's)
--   banked Soul Ashes, Shards, Essence - the skill tree's currency messages (SEND_LOADOUTS, SEND_PLAYER_UPDATED_COMMITTED_SOUL_POINTS)
local ADDON, ns = ...
local C = setmetatable({}, { __index = function(_, k) return ns.C[k] end })

local PREFIX = "AAM0x9"
local ID_LOADOUTS, ID_POINTS = "3", "15"

local function char() local c = ns.db.chars[ns.charKey] or {}; ns.db.chars[ns.charKey] = c; return c end
local function nums(s) local t = {}; for n in (s or ""):gmatch("(%d+)") do t[#t + 1] = tonumber(n) end; return t end
local function fmt(n)
  n = math.floor((n or 0) + 0.5)
  local s = tostring(n)
  while true do local k; s, k = s:gsub("^(-?%d+)(%d%d%d)", "%1,%2"); if k == 0 then break end end
  return s
end
ns.FmtNum = fmt

-- ---------------------------------------------------------------- collecting
function ns.CollectRun()
  local r = rawget(_G, "EbonholdPlayerRunData")
  if type(r) ~= "table" or r.soulPoints == nil then return end
  local w = char().wallet or {}
  w.runAsh, w.runShards = r.soulPoints or 0, r.soulShards or 0
  w.offerings, w.offeringsMax = r.banksUsedWeek, r.banksMaxWeek
  w.seen = time()
  char().wallet = w
end

local function onPools(t)          -- ash, shard, essence, artisan as spendable,banked pairs
  local w = char().wallet or {}
  if t[2] then w.ashSpendable, w.ashBanked = t[1], t[2] end
  if t[8] then
    w.shardSpendable, w.shardBanked = t[3], t[4]
    w.essence, w.artisan = t[6], t[8]
  end
  w.seen = time()
  char().wallet = w
end

-- Ebonhold's addon messages (the same ones their windows get), chunks put back together
local parts = {}
local sniff = CreateFrame("Frame")
sniff:RegisterEvent("CHAT_MSG_ADDON")
sniff:RegisterEvent("PLAYER_ENTERING_WORLD")
sniff:RegisterEvent("PLAYER_LOGOUT")
sniff:RegisterEvent("PLAYER_REGEN_ENABLED")
local later = CreateFrame("Frame"); later:Hide()
later:SetScript("OnUpdate", function(self, el)
  self.t = (self.t or 0) + el
  if self.t < 0.5 then return end
  self.t = 0; self:Hide()
  if not ns.db then return end
  pcall(ns.CollectRun)
  if ns.frame and ns.frame:IsShown() and ns.db.settings.tab == "alts" then ns.Render() end
end)
sniff:SetScript("OnEvent", function(_, event, prefix, msg)
  if not ns.db then return end
  if event ~= "CHAT_MSG_ADDON" then
    pcall(ns.CollectRun)
    return
  end
  if prefix ~= PREFIX or type(msg) ~= "string" then return end
  local id, rest = msg:match("^(%d+)\t(.*)$")
  if not id then return end
  local mid, idx, tot, slice = rest:match("^@(%x%x%x%x)\t(%x%x%x)/(%x%x%x)\t(.*)$")
  if mid then
    if id ~= ID_LOADOUTS then return end
    local p = parts[mid] or {}
    parts[mid] = p
    p[tonumber(idx, 16)] = slice
    for i = 1, tonumber(tot, 16) do if not p[i] then return end end
    rest = table.concat(p, "", 1, tonumber(tot, 16))
    parts[mid] = nil
  end
  if id == ID_LOADOUTS then
    -- header: selectedId,ashSpendable,ashBanked,permEchoes[,shardSpendable,shardBanked,essenceSpendable,essenceBanked,artisanSpendable,artisanBanked]
    local t = nums((rest:match("^([^_]*)") or ""))
    if t[3] then onPools({ t[2], t[3], t[5], t[6], t[7], t[8], t[9], t[10] }) end
  elseif id == ID_POINTS then
    onPools(nums(rest))
  end
end)

-- ---------------------------------------------------------------- the Prestige warning
-- A Prestige takes the Soul Ashes of EVERY character. Before Ebonhold sends it, this asks again when another
-- character of this account still holds some (as last seen by this addon).
local function othersHolding()
  local out = {}
  for key, c in pairs(ns.db.chars or {}) do
    local w = c.wallet
    if key ~= ns.charKey and w then
      local ash = (w.ashSpendable or 0) + (w.runAsh or 0)
      if ash > 0 then out[#out + 1] = { key:match("^(.-) %- ") or key, ash, w.ashSpendable or 0, w.runAsh or 0 } end
    end
  end
  table.sort(out, function(a, b) return a[2] > b[2] end)
  return out
end
ns.OthersHoldingAsh = othersHolding

local guarded = false
local function guardPrestige()
  local ps = rawget(_G, "ProjectEbonhold") and ProjectEbonhold.PrestigeService
  if guarded or not (ps and type(ps.DoPrestige) == "function") then return end
  guarded = true
  local orig = ps.DoPrestige
  StaticPopupDialogs["EBPLANNER_PRESTIGE_ASH"] = {
    text = "%s", button1 = "Prestige anyway", button2 = CANCEL, timeout = 0, whileDead = 1, hideOnEscape = 1, showAlert = 1,
    OnAccept = function() orig() end,
  }
  ps.DoPrestige = function(...)
    if ns.db and ns.db.settings.prestigeWarn ~= false then
      local list = othersHolding()
      if #list > 0 then
        local lines = {}
        for i, e in ipairs(list) do
          if i > 6 then lines[#lines + 1] = ("... and %d more"):format(#list - 6); break end
          lines[#lines + 1] = ("%s: %s Soul Ashes (%s unspent, %s in the run)"):format(e[1], fmt(e[2]), fmt(e[3]), fmt(e[4]))
        end
        StaticPopup_Show("EBPLANNER_PRESTIGE_ASH", "A Prestige erases the Soul Ashes of every character.\nThese still hold some (last time you played them):\n\n"
          .. table.concat(lines, "\n") .. "\n\nSpend them first, or Prestige anyway?")
        return
      end
    end
    return orig(...)
  end
end

local start = CreateFrame("Frame")
start:RegisterEvent("PLAYER_LOGIN")
start:SetScript("OnEvent", function() guardPrestige() end)

-- ---------------------------------------------------------------- the page
local function ago(t)
  if not t then return "never" end
  local d = time() - t
  if d < 3600 then return math.max(1, math.floor(d / 60)) .. " min ago" end
  if d < 86400 then return math.floor(d / 3600) .. " h ago" end
  return math.floor(d / 86400) .. " d ago"
end
local function nameOf(key) return key:match("^(.-) %- ") or key end
local function sortedChars()
  local list = {}
  for key, c in pairs(ns.db.chars or {}) do list[#list + 1] = { key = key, c = c } end
  table.sort(list, function(a, b) return (a.c.level or 0) == (b.c.level or 0) and a.key < b.key or (a.c.level or 0) > (b.c.level or 0) end)
  return list
end
local function classColor(c)
  local cc = c.class and RAID_CLASS_COLORS and RAID_CLASS_COLORS[c.class]
  return cc and { cc.r, cc.g, cc.b } or C.text
end

ns.pages.alts = function(sub)
  pcall(ns.CollectRun)
  local list = sortedChars()
  -- Ashes & shards
  ns.Row("Soul Ashes and Shards on each character", { header = true })
  local totalAsh = 0
  for _, e in ipairs(list) do
    local w = e.c.wallet
    local ash = w and ((w.ashSpendable or 0) + (w.runAsh or 0)) or 0
    totalAsh = totalAsh + ash
    ns.Row(nameOf(e.key) .. ((e.c.level and e.c.level > 0) and (" |cff8c8c99" .. e.c.level .. "|r") or "") .. (e.key == ns.charKey and " |cffa070ff(you)|r" or ""),
      { header = true, size = 12, color = classColor(e.c), right = w and ("|cff8c8c99%s|r"):format(ago(w.seen)) or "|cff8c8c99log in once with this version|r" })
    if w then
      ns.Row(("Soul Ashes: |cffffd24d%s|r unspent  ·  |cffffd24d%s|r in the run (not offered yet)"):format(fmt(w.ashSpendable), fmt(w.runAsh)),
        { indent = 12, size = 11, icon = "Interface\\Icons\\inv_soulash", height = 18,
          tooltip = function(tt)
            tt:AddLine("Soul Ashes", 1, 1, 1)
            tt:AddLine(("Banked: %s (%s of it not spent on the tree)"):format(fmt(w.ashBanked), fmt(w.ashSpendable)), 0.8, 0.8, 0.8)
            tt:AddLine(("This run: %s - kept by an offering at a Spirit Healer or when you accept death"):format(fmt(w.runAsh)), 0.8, 0.8, 0.8, true)
            tt:AddLine("A Prestige on ANY character erases all of them.", 1, 0.4, 0.4, true)
          end })
      ns.Row(("Soul Shards: |cff9ad0ff%s|r banked  ·  |cff9ad0ff%s|r in the run  ·  Essence |cff59d973%s|r"):format(fmt(w.shardBanked), fmt(w.runShards), fmt(w.essence)),
        { indent = 12, size = 11, icon = "Interface\\Icons\\inv_10_jewelcrafting3_soulcage_frost", height = 18 })
      if w.offeringsMax and w.offeringsMax > 0 then
        ns.Row(("Offerings this week: %d of %d"):format(w.offerings or 0, w.offeringsMax), { indent = 12, size = 11, color = C.muted })
      end
    end
  end
  ns.Gap(6)
  local others = othersHolding()
  if #others > 0 then
    ns.Row(("|cffff6060Before a Prestige:|r %d other character%s still hold Soul Ashes - a Prestige erases them. You'll be asked again before it goes."):format(#others, #others == 1 and "" or "s"),
      { size = 11, color = C.warn, wrap = true })
  else
    ns.Row("No other character holds Soul Ashes (as last seen).", { size = 11, color = C.muted })
  end
end
