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

-- Settings dialog: appearance + optional modules --------------------------------------
local dlg, checks, fsText, scText, themeBtns, fontBtns
function ns.RefreshModulesUI()
  if not dlg then return end
  local o = ns.db.opts
  for i, m in ipairs(ns.Modules) do checks[i]:SetChecked(ns.ModuleOn(m.key)) end
  fsText:SetText(tostring(o.fontSize or 14))
  scText:SetText(string.format("%d%%", math.floor((o.scale or 1) * 100 + 0.5)))
  for k, b in pairs(themeBtns) do if k == (o.theme or "gold") then b:LockHighlight() else b:UnlockHighlight() end end
  for k, b in pairs(fontBtns) do if k == (o.font or "arial") then b:LockHighlight() else b:UnlockHighlight() end end
end

-- Font size and scale apply at once; theme colours and row heights fully apply after /reload.
function ns.SetFontSize(n)
  ns.db.opts.fontSize = math.max(11, math.min(20, n))
  ns.ApplyFonts()
  ns.RefreshModulesUI()
end
function ns.SetScale(s)
  ns.db.opts.scale = math.max(0.7, math.min(1.5, s))
  ns.ApplyScale()
  ns.RefreshModulesUI()
end

function ns.ToggleModules()
  if not dlg then
    dlg = CreateFrame("Frame", "GoldOracleModules", UIParent, "BackdropTemplate")
    dlg:SetSize(560, 274 + #ns.Modules * 52)
    dlg:SetPoint("CENTER")
    ns.Backdrop(dlg, ns.Skin.bg, ns.Skin.accent)
    dlg:SetFrameStrata("FULLSCREEN_DIALOG")
    dlg:SetMovable(true); dlg:EnableMouse(true); dlg:RegisterForDrag("LeftButton")
    dlg:SetScript("OnDragStart", dlg.StartMoving); dlg:SetScript("OnDragStop", dlg.StopMovingOrSizing)
    tinsert(UISpecialFrames, "GoldOracleModules")
    local close = ns.Button(dlg, "X", 26, 24); close:SetPoint("TOPRIGHT", -8, -8)
    close:SetScript("OnClick", function() dlg:Hide() end)

    -- Appearance
    ns.Section(dlg, "Appearance", 16, -14)
    local y = -48
    local l1 = ns.Text(dlg, "GoldOracleFont_Label"); l1:SetPoint("TOPLEFT", 18, y - 5); l1:SetText("Text size")
    local minus = ns.Button(dlg, "-", 28, 24); minus:SetPoint("TOPLEFT", 140, y)
    fsText = ns.Text(dlg, "GoldOracleFont_Header"); fsText:SetPoint("LEFT", minus, "RIGHT", 10, 0)
    local plus = ns.Button(dlg, "+", 28, 24); plus:SetPoint("LEFT", minus, "RIGHT", 40, 0)
    minus:SetScript("OnClick", function() ns.SetFontSize((ns.db.opts.fontSize or 14) - 1) end)
    plus:SetScript("OnClick", function() ns.SetFontSize((ns.db.opts.fontSize or 14) + 1) end)
    local l2 = ns.Text(dlg, "GoldOracleFont_Label"); l2:SetPoint("TOPLEFT", 300, y - 5); l2:SetText("Window size")
    local sm = ns.Button(dlg, "-", 28, 24); sm:SetPoint("TOPLEFT", 420, y)
    scText = ns.Text(dlg, "GoldOracleFont_Header"); scText:SetPoint("LEFT", sm, "RIGHT", 8, 0)
    local sp = ns.Button(dlg, "+", 28, 24); sp:SetPoint("LEFT", sm, "RIGHT", 54, 0)
    sm:SetScript("OnClick", function() ns.SetScale((ns.db.opts.scale or 1) - 0.05) end)
    sp:SetScript("OnClick", function() ns.SetScale((ns.db.opts.scale or 1) + 0.05) end)

    y = y - 36
    local l3 = ns.Text(dlg, "GoldOracleFont_Label"); l3:SetPoint("TOPLEFT", 18, y - 5); l3:SetText("Colours")
    themeBtns = {}
    local x = 140
    for _, k in ipairs({ "gold", "arcane", "horde", "frost" }) do
      local t = ns.Themes[k]
      local b = ns.Button(dlg, t.name, 86, 24, nil, t.name .. " theme", "Applies after /reload.")
      b:SetPoint("TOPLEFT", x, y)
      local sw = b:CreateTexture(nil, "ARTWORK"); sw:SetSize(8, 8); sw:SetPoint("LEFT", 6, 0)
      sw:SetColorTexture(t.accent[1], t.accent[2], t.accent[3])
      b:SetScript("OnClick", function()
        ns.db.opts.theme = k; ns.RefreshModulesUI()
        ns.Print(t.name .. " theme saved. Type /reload to apply it.")
      end)
      themeBtns[k] = b
      x = x + 92
    end
    y = y - 36
    local l4 = ns.Text(dlg, "GoldOracleFont_Label"); l4:SetPoint("TOPLEFT", 18, y - 5); l4:SetText("Body font")
    fontBtns = {}
    x = 140
    for _, k in ipairs({ { "arial", "Clean (Arial)" }, { "friz", "Classic (Friz)" } }) do
      local b = ns.Button(dlg, k[2], 130, 24)
      b:SetPoint("TOPLEFT", x, y)
      b:SetScript("OnClick", function() ns.db.opts.font = k[1]; ns.ApplyFonts(); ns.RefreshModulesUI() end)
      fontBtns[k[1]] = b
      x = x + 136
    end
    local note = ns.Text(dlg, "GoldOracleFont_Muted"); note:SetPoint("TOPLEFT", 18, y - 34)
    note:SetText("Text size and window size apply at once. Colours and row spacing fully update after /reload.")

    -- Credit for the month of past prices the companion imports once
    local credit = CreateFrame("Button", nil, dlg)
    credit:SetPoint("BOTTOMLEFT", 18, 10); credit:SetSize(520, 16)
    local ct = ns.Text(credit, "GoldOracleFont_Muted"); ct:SetAllPoints(); ct:SetJustifyH("LEFT")
    ct:SetText("Older prices (from before you ran the companion): |cff66bbffData by Umbral Market|r")
    credit:SetScript("OnClick", function() ns.ShowLink("https://umbralmarket.com/forever", "Umbral Market") end)

    -- Modules
    y = y - 64
    ns.Section(dlg, "Optional modules", 16, y)
    local sub = ns.Text(dlg, "GoldOracleFont_Muted"); sub:SetPoint("TOPLEFT", 18, y - 24)
    sub:SetText("Off by default so the window stays clean. Only what you switch on is shown.")
    checks = {}
    for i, m in ipairs(ns.Modules) do
      local yy = y - 48 - (i - 1) * 52
      local c = CreateFrame("CheckButton", nil, dlg, "UICheckButtonTemplate")
      c:SetPoint("TOPLEFT", 12, yy)
      c:SetScript("OnClick", function(self) ns.SetModule(m.key, self:GetChecked()) end)
      local n = ns.Text(dlg, "GoldOracleFont_Header"); n:SetPoint("TOPLEFT", 46, yy - 4); n:SetText(m.name)
      local d = ns.Text(dlg, "GoldOracleFont_Muted"); d:SetPoint("TOPLEFT", 46, yy - 24); d:SetWidth(490)
      d:SetJustifyH("LEFT"); d:SetText(m.desc)
      checks[i] = c
    end
    dlg:Hide()
  end
  dlg:SetScale(ns.db.opts.scale or 1)
  if dlg:IsShown() then dlg:Hide() else dlg:Show(); ns.RefreshModulesUI() end
end
