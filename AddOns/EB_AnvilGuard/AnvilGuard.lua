-- EB Anvil Guard: the Enchanted Anvil's "Upgrade to <Phase>" button shows the upgraded item in its tooltip
-- (GameTooltip:SetHyperlink("item:" .. ExtractionService.upgradeInfo.nextEntry)). When the game doesn't know that
-- item yet, the client crashes (ERROR #132) instead of showing "Retrieving item information".
-- This skips only that one item line while the item is unknown to the game; the rest of the tooltip (what the
-- upgrade costs, where it is earned) still shows. Everything else goes to the game's own SetHyperlink untouched.
local orig = GameTooltip.SetHyperlink
GameTooltip.SetHyperlink = function(self, link, ...)
  if self == GameTooltip and type(link) == "string" then
    local es = rawget(_G, "ExtractionService")
    local up = es and es.upgradeInfo
    if up and up.nextEntry and link == "item:" .. up.nextEntry and not GetItemInfo(up.nextEntry) then
      self:AddLine("Upgraded item not loaded by the game yet", 1, 0.3, 0.3)
      self:AddLine("(item " .. up.nextEntry .. " - skipped to avoid a crash)", 0.6, 0.6, 0.6)
      return
    end
  end
  return orig(self, link, ...)
end
