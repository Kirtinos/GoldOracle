-- GoldOracle: optional modules. All off by default so the UI stays clean.
-- Turn them on from the Modules button in the header or with /go module <name> on.
local _, ns = ...

ns.Modules = {
  { key = "crafting",   name = "Crafting advisor",
    desc = "Craft or sell the materials? Profit now and next week for every recipe you know." },
  { key = "cooldowns",  name = "Cooldowns across alts",
    desc = "Transmutes, Mooncloth, Cured Rugged Hide and Salt Shaker on every character, with alerts." },
  { key = "alerts",     name = "Price alerts",
    desc = "Sound and chat alert when an item goes under or over a price you set." },
  { key = "disenchant", name = "Disenchant snipes",
    desc = "Adds gear listed below its disenchant value to the Operations snipes." },
  { key = "enchanting", name = "Enchanting services",
    desc = "Prices for the enchants you know and a ready-made trade chat line." },
}
local TOOL_MODULES = { crafting = true, cooldowns = true, alerts = true, enchanting = true }

function ns.ModuleOn(key)
  return ns.db and ns.db.opts.modules and ns.db.opts.modules[key] == true
end

function ns.AnyToolModule()
  for k in pairs(TOOL_MODULES) do if ns.ModuleOn(k) then return true end end
  return false
end

function ns.SetModule(key, on)
  ns.db.opts.modules = ns.db.opts.modules or {}
  ns.db.opts.modules[key] = on and true or false
  ns.OnModulesChanged()
end

function ns.OnModulesChanged()
  if ns.RefreshTabs then ns.RefreshTabs() end
  if ns.StartCooldownWatch then ns.StartCooldownWatch() end
  if not ns.ModuleOn("disenchant") and ns.DropDealKind then ns.DropDealKind("disenchant") end
  if not ns.AnyToolModule() and ns.panes and ns.panes.tools and ns.panes.tools:IsShown() then ns.panes.tools:Hide() end
  if ns.RefreshToolsUI then ns.RefreshToolsUI() end
  if ns.RefreshModulesUI then ns.RefreshModulesUI() end
end

-- Modules dialog -----------------------------------------------------------------------
local dlg, checks
function ns.RefreshModulesUI()
  if not dlg then return end
  for i, m in ipairs(ns.Modules) do checks[i]:SetChecked(ns.ModuleOn(m.key)) end
end

function ns.ToggleModules()
  if not dlg then
    dlg = CreateFrame("Frame", "GoldOracleModules", UIParent, "BackdropTemplate")
    dlg:SetSize(460, 60 + #ns.Modules * 44)
    dlg:SetPoint("CENTER")
    ns.Backdrop(dlg, ns.Skin.bg)
    dlg:SetFrameStrata("FULLSCREEN_DIALOG")
    dlg:SetMovable(true); dlg:EnableMouse(true); dlg:RegisterForDrag("LeftButton")
    dlg:SetScript("OnDragStart", dlg.StartMoving); dlg:SetScript("OnDragStop", dlg.StopMovingOrSizing)
    tinsert(UISpecialFrames, "GoldOracleModules")
    local t = dlg:CreateFontString(nil, "OVERLAY", "GameFontNormal")
    t:SetPoint("TOPLEFT", 12, -10); t:SetText("Optional modules")
    local sub = dlg:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    sub:SetPoint("TOPLEFT", 12, -26); sub:SetText("Only what you switch on is shown. Changes apply at once.")
    local close = ns.Button(dlg, "x", 22, 20); close:SetPoint("TOPRIGHT", -6, -6)
    close:SetScript("OnClick", function() dlg:Hide() end)
    checks = {}
    for i, m in ipairs(ns.Modules) do
      local y = -44 - (i - 1) * 44
      local c = CreateFrame("CheckButton", nil, dlg, "UICheckButtonTemplate")
      c:SetPoint("TOPLEFT", 10, y)
      c:SetScript("OnClick", function(self) ns.SetModule(m.key, self:GetChecked()) end)
      local n = dlg:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
      n:SetPoint("TOPLEFT", 42, y - 4); n:SetText(m.name)
      local d = dlg:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
      d:SetPoint("TOPLEFT", 42, y - 20); d:SetWidth(400); d:SetJustifyH("LEFT"); d:SetText(m.desc)
      checks[i] = c
    end
    dlg:Hide()
  end
  if dlg:IsShown() then dlg:Hide() else dlg:Show(); ns.RefreshModulesUI() end
end
