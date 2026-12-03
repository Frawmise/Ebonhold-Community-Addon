-- Ebonhold Toolbox: a small box of buttons, anywhere on the screen, for what your Toolbelt holds.
-- Only the tools this character owns appear, and only the Waystone shortcuts that hold a waystone. A button
-- clicks Ebonhold's own Toolbelt entry (the same as /click ProjectEbonholdToolbeltMenuMailbox), so everything
-- happens exactly as from their menu. Open and close it with the minimap button or /ebtb.
-- /ebtb lock | cols <n> | scale <0.5-2> | reset
local ADDON = ...
EBToolboxDB = EBToolboxDB or {}

local SIZE, PAD = 32, 4
local TOOLS = {   -- Toolbelt row key, what Ebonhold calls owning it, label
  { "Callboard", "callboard", "Hero's Call Board" },
  { "Mailbox", "mail", "Mailbox" },
  { "Vault", "bank", "Bank" },
  { "GuildBank", "guildBank", "Guild Bank" },
  { "Eye", "loot", "Scavenger's Eye" },
  { "Peddler", "vendor", "Vendor" },
  { "Auction", "auction", "Auction House" },
  { "AffixAnvil", "anvil", "Portable Affix-Anvil" },
  { "Forge", "forge", "Portable Forge" },
}
local WAYSTONE_ICON = { MEETINGSTONE = "Interface\\Icons\\INV_Misc_Bone_HumanSkull_01", MEETINGSTONE_RAID = "Interface\\Icons\\INV_Misc_Head_Dragon_01" }

local function db()
  local d = EBToolboxDB
  if d.shown == nil then d.shown = true end
  d.cols = d.cols or 5
  d.scale = d.scale or 1
  d.minimap = d.minimap or 200
  return d
end

local function service() local pe = rawget(_G, "ProjectEbonhold"); return pe and pe.ToolbeltService end

local function checkpoint(id)
  local cs = ProjectEbonhold.CheckpointService
  if not (cs and cs.GetCheckpoints) then return nil end
  for _, cp in ipairs(cs.GetCheckpoints()) do if cp.id == id then return cp end end
end

-- ---------------------------------------------------------------- the box
local box = CreateFrame("Frame", "EBToolboxFrame", UIParent)
-- a bar like the action bars, not a window: low strata (other windows open over it) and Esc leaves it alone
box:SetFrameStrata("LOW")
box:SetClampedToScreen(true)
box:SetMovable(true)
box:EnableMouse(true)
box:RegisterForDrag("LeftButton")
box:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8",
  tile = false, edgeSize = 1, insets = { left = 1, right = 1, top = 1, bottom = 1 } })   -- a thin 1-pixel border
box:SetBackdropColor(0.05, 0.05, 0.08, 0.8)
box:SetBackdropBorderColor(0.55, 0.45, 0.75, 0.9)
box:Hide()
box:SetScript("OnDragStart", function(self) if not db().locked then self:StartMoving() end end)
box:SetScript("OnDragStop", function(self)
  self:StopMovingOrSizing()
  local point, _, rel, x, y = self:GetPoint(1)
  db().pos = { point, rel, x, y }
end)
-- a small X in the top right corner (the minimap button or /ebtb brings it back)
local closeX = CreateFrame("Button", "EBToolboxClose", box)
closeX:SetSize(12, 12)
closeX:SetPoint("TOPRIGHT", box, "TOPRIGHT", 5, 5)
closeX:SetFrameLevel(box:GetFrameLevel() + 5)
closeX:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Buttons\\WHITE8X8", edgeSize = 1,
  insets = { left = 1, right = 1, top = 1, bottom = 1 } })
closeX:SetBackdropColor(0.12, 0.08, 0.14, 0.95)
closeX:SetBackdropBorderColor(0.55, 0.45, 0.75, 0.9)
closeX.t = closeX:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
closeX.t:SetPoint("CENTER", 0, 0); closeX.t:SetText("x"); closeX.t:SetTextColor(0.85, 0.8, 0.95)
closeX:SetScript("OnEnter", function(self) self.t:SetTextColor(1, 0.3, 0.3) end)
closeX:SetScript("OnLeave", function(self) self.t:SetTextColor(0.85, 0.8, 0.95) end)
local setShown                                -- defined further down
closeX:SetScript("OnClick", function() setShown(false) end)

local buttons = {}
local function button(i)
  local b = buttons[i]
  if b then return b end
  b = CreateFrame("Button", "EBToolboxButton" .. i, box)
  b:SetSize(SIZE, SIZE)
  b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
  b:RegisterForDrag("LeftButton")
  b.icon = b:CreateTexture(nil, "ARTWORK")
  b.icon:SetAllPoints()
  b.icon:SetTexCoord(0.07, 0.93, 0.07, 0.93)
  b:SetHighlightTexture("Interface\\Buttons\\ButtonHilight-Square", "ADD")
  b:SetPushedTexture("Interface\\Buttons\\UI-Quickslot-Depress")
  b.num = b:CreateFontString(nil, "OVERLAY", "NumberFontNormalSmall")
  b.num:SetPoint("BOTTOMRIGHT", -1, 2)
  b:SetScript("OnDragStart", function() if not db().locked then box:StartMoving() end end)
  b:SetScript("OnDragStop", function() box:GetScript("OnDragStop")(box) end)
  b:SetScript("OnClick", function(self, mouse)
    local target = _G[self.target]
    if target then target:Click(mouse) end
  end)
  b:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    GameTooltip:SetText(self.label, 1, 1, 1)
    if self.sub then GameTooltip:AddLine(self.sub, 0.7, 0.7, 0.7) end
    if self.target == "ProjectEbonholdToolbeltMenuPeddler" then GameTooltip:AddLine("Right-click: sell and repair rules", 0.1, 1, 0.1) end
    GameTooltip:Show()
  end)
  b:SetScript("OnLeave", function() GameTooltip:Hide() end)
  buttons[i] = b
  return b
end

local function refresh()
  local s = service()
  local state = s and s.GetState and s.GetState()
  local d = db()
  local n = 0
  local function add(target, icon, label, sub, num)
    if not _G[target] then return end
    n = n + 1
    local b = button(n)
    b.target, b.label, b.sub = target, label, sub
    b.icon:SetTexture(icon or "Interface\\Icons\\INV_Misc_QuestionMark")
    b.num:SetText(num or "")
    b:Show()
  end
  if state then
    for _, t in ipairs(TOOLS) do
      if state.owned and state.owned[t[2]] then
        local row = _G["ProjectEbonholdToolbeltMenu" .. t[1]]
        add("ProjectEbonholdToolbeltMenu" .. t[1], row and row.icon and row.icon:GetTexture(), t[3])
      end
    end
    for slot = 0, 9 do
      local id = state.waystones and state.waystones[slot]
      if id then
        local cp = checkpoint(id)
        add("ProjectEbonholdWaystoneRow" .. slot, WAYSTONE_ICON[cp and cp.kind or ""] or "Interface\\Icons\\INV_Misc_Rune_01",
          cp and cp.name or ("Waystone " .. (slot + 1)), "Waystone shortcut " .. (slot + 1), slot + 1)
      end
    end
  end
  for i = n + 1, #buttons do buttons[i]:Hide() end
  local cols = math.max(1, math.min(d.cols, n))
  local rows = math.max(1, math.ceil(n / cols))
  for i = 1, n do
    local c, r = (i - 1) % cols, math.floor((i - 1) / cols)
    buttons[i]:ClearAllPoints()
    buttons[i]:SetPoint("TOPLEFT", box, "TOPLEFT", 6 + c * (SIZE + PAD), -6 - r * (SIZE + PAD))
  end
  box:SetSize(12 + cols * (SIZE + PAD) - PAD, 12 + rows * (SIZE + PAD) - PAD)
  box:SetScale(d.scale)
  if n == 0 then box.empty = true end
end

local function place()
  local p = db().pos
  box:ClearAllPoints()
  if p then box:SetPoint(p[1], UIParent, p[2] or p[1], p[3], p[4]) else box:SetPoint("CENTER", UIParent, "CENTER", 0, -180) end
end

setShown = function(v)
  db().shown = v
  if v then refresh(); box:Show() else box:Hide() end
end

-- ---------------------------------------------------------------- minimap button
local mm = CreateFrame("Button", "EBToolboxMinimapButton", Minimap)
mm:SetSize(31, 31)
mm:SetFrameStrata("MEDIUM")
mm:SetFrameLevel(8)
mm:RegisterForClicks("LeftButtonUp", "RightButtonUp")
mm:RegisterForDrag("LeftButton")
mm:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
local mmIcon = mm:CreateTexture(nil, "BACKGROUND")
mmIcon:SetSize(20, 20); mmIcon:SetPoint("CENTER", 0, 1)
mmIcon:SetTexture("Interface\\Icons\\INV_Misc_EngGizmos_30")
local mmBorder = mm:CreateTexture(nil, "OVERLAY")
mmBorder:SetSize(53, 53); mmBorder:SetPoint("TOPLEFT")
mmBorder:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
local function mmPlace()
  local a = math.rad(db().minimap)
  mm:ClearAllPoints()
  mm:SetPoint("CENTER", Minimap, "CENTER", 80 * math.cos(a), 80 * math.sin(a))
end
mm:SetScript("OnClick", function(_, mouse)
  if mouse == "RightButton" then db().locked = not db().locked; print("|cffa070ffToolbox:|r " .. (db().locked and "locked" or "unlocked - drag it where you like"))
  else setShown(not box:IsShown()) end
end)
mm:SetScript("OnDragStart", function(self)
  self:SetScript("OnUpdate", function()
    local mx, my = Minimap:GetCenter()
    local cx, cy = GetCursorPosition()
    local s = Minimap:GetEffectiveScale()
    db().minimap = math.deg(math.atan2(cy / s - my, cx / s - mx))
    mmPlace()
  end)
end)
mm:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
mm:SetScript("OnEnter", function(self)
  GameTooltip:SetOwner(self, "ANCHOR_LEFT")
  GameTooltip:SetText("Ebonhold Toolbox", 1, 1, 1)
  GameTooltip:AddLine("Click: show / hide the box", 0.8, 0.8, 0.8)
  GameTooltip:AddLine("Right-click: lock / unlock its place", 0.8, 0.8, 0.8)
  GameTooltip:Show()
end)
mm:SetScript("OnLeave", function() GameTooltip:Hide() end)

-- ---------------------------------------------------------------- start
local ev = CreateFrame("Frame")
ev:RegisterEvent("PLAYER_LOGIN")
ev:SetScript("OnEvent", function()
  local d = db()
  place(); mmPlace()
  if d.hideMinimap then mm:Hide() end
  local s = service()
  if s then
    if s.OnChange then s.OnChange(function() if box:IsShown() then refresh() end end) end
    if s.Request then s.Request() end
  end
  if d.shown then setShown(true) end
  -- the waystone names come with the checkpoint list: refresh once it has had time to arrive
  local t, el = CreateFrame("Frame"), 0
  t:SetScript("OnUpdate", function(self, e) el = el + e; if el > 5 then self:SetScript("OnUpdate", nil); if box:IsShown() then refresh() end end end)
  local cs = ProjectEbonhold.CheckpointService
  if cs and cs.RequestCheckpoints then pcall(cs.RequestCheckpoints) end
end)

SLASH_EBTOOLBOX1 = "/ebtb"
SLASH_EBTOOLBOX2 = "/toolbox"
SlashCmdList["EBTOOLBOX"] = function(msg)
  local d = db()
  local cmd, arg = (msg or ""):lower():match("^(%S*)%s*(.-)$")
  if cmd == "lock" then d.locked = not d.locked
  elseif cmd == "cols" and tonumber(arg) then d.cols = math.max(1, math.min(20, math.floor(tonumber(arg))))
  elseif cmd == "scale" and tonumber(arg) then d.scale = math.max(0.5, math.min(2, tonumber(arg)))
  elseif cmd == "reset" then d.pos = nil; place()
  elseif cmd == "minimap" then d.hideMinimap = not d.hideMinimap; if d.hideMinimap then mm:Hide() else mm:Show() end
  else setShown(not box:IsShown()); return end
  refresh()
  print(("|cffa070ffToolbox:|r %s, %d columns, scale %.1f  (/ebtb lock | cols <n> | scale <n> | reset | minimap)"):format(d.locked and "locked" or "unlocked", d.cols, d.scale))
end
