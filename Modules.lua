-- GoldOracle: optional modules. All off by default so the UI stays clean.
-- Turn them on from the Modules button in the header or with /go module <name> on.
local _, ns = ...

ns.Modules = {
  { key = "crafting",   name = "Crafting advisor",
    desc = "Craft or sell the materials? Profit now and next week for every recipe you know." },
  { key = "cooldowns",  name = "Cooldowns across alts",
    desc = "Transmutes, Mooncloth and other cooldowns on every character, with alerts." },
  { key = "alerts",     name = "Price alerts",
    desc = "Price thresholds, inventory jumps, buy-outs, crafting margins and stale data." },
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
local dlg, toggles, fsText, scText, themeCards, fontSeg, watchChat, watchSound
function ns.RefreshModulesUI()
  if not dlg then return end
  local o = ns.db.opts
  for i, m in ipairs(ns.Modules) do toggles[i]:SetChecked(ns.ModuleOn(m.key)) end
  fsText:SetText(tostring(o.fontSize or 14))
  scText:SetText(string.format("%d%%", math.floor((o.scale or 1) * 100 + 0.5)))
  for k, c in pairs(themeCards) do c:SetSelected(k == (ns.Skin.key or "gold")) end
  fontSeg:Select(o.font or "arial")
  if watchChat then watchChat:SetChecked(o.watchChat ~= false); watchSound:SetChecked(o.watchSound == true) end
end

-- Theme, font and window size apply at once; a new text size changes row spacing after /reload.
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

-- A small preview card of a theme: its own window colours, dark cards and accent.
local function themeCard(parent, key, w)
  local t = ns.Themes[key]
  local f = CreateFrame("Button", nil, parent)
  w = w or 118
  f:SetSize(w, 62)
  local function c(v, a) return { v[1], v[2], v[3], a or 1 } end
  f.glow = ns.Box(f, { radius = 14, fill = { 0, 0, 0, 0 }, border = c(t.accent, 0.35), inset = -3 })
  f.box = ns.Box(f, { radius = 12, fill = { c(t.win[1]), c(t.win[3]) }, border = c(t.tint, 0.3) })
  local half = math.floor((w - 24) / 2)
  for i, x in ipairs({ { 8, half }, { 16 + half, w - 24 - half } }) do
    local p = CreateFrame("Frame", nil, f); p:SetSize(x[2], 18); p:SetPoint("TOPLEFT", x[1], -8)
    p.box = ns.Box(p, { radius = 6, fill = c(t.shade[1], 0.75) })
    if i == 1 then local d = ns.Dot(p, 5, c(t.accent), "OVERLAY"); d:SetPoint("LEFT", 6, 0) end
  end
  local bar = CreateFrame("Frame", nil, f); bar:SetSize(w-16, 3); bar:SetPoint("BOTTOMRIGHT", -8, 3)
  bar.box = ns.Box(bar, { radius = 5, fill = c(t.accent) })
  f.name = ns.Text(f, "GoldOracleFont_Header"); f.name:SetPoint("BOTTOMLEFT", 9, 7)
  f.name:SetText(t.name); f.name:SetTextColor(t.text[1], t.text[2], t.text[3])
  function f:SetSelected(on)
    self.glow:SetShown(on)
    self.box:SetBorder(on and c(t.accent) or c(t.tint, 0.3))
    self.name:SetText(t.name)
  end
  f:SetScript("OnClick", function() ns.SetTheme(key) end)
  ns.SetTip(f, t.name .. " theme", "Switches straight away.")
  f:SetScript("OnEnter", function(self) ns.ShowTip(self) end)
  f:SetScript("OnLeave", function() GameTooltip:Hide() end)
  return f
end

local function stepper(parent, onMinus, onPlus)
  local f = CreateFrame("Frame", nil, parent); f:SetSize(120, 28)
  local m = ns.Button(f, "-", 28, 28); m:SetPoint("LEFT")
  local p = ns.Button(f, "+", 28, 28); p:SetPoint("RIGHT")
  m:SetScript("OnClick", onMinus); p:SetScript("OnClick", onPlus)
  f.text = ns.Text(f, "GoldOracleFont_Header"); f.text:SetPoint("CENTER")
  return f
end

function ns.ToggleModules()
  if not dlg then
    dlg = ns.DialogFrame("GoldOracleModules", 640, 210 + 154 + #ns.Modules * 62 + 96, "Settings")
    local L = 18
    local y = -60
    ns.Section(dlg, "Appearance", L, y)
    y = y - 26
    local card = ns.Panel(dlg)
    card:SetPoint("TOPLEFT", L, y); card:SetPoint("TOPRIGHT", dlg, "TOPRIGHT", -L, y); card:SetHeight(190)
    local th = ns.Text(card, "GoldOracleFont_Small"); th:SetPoint("TOPLEFT", 14, -12); th:SetText("THEME")
    themeCards = {}
    local n = #ns.ThemeOrder
    local cw = math.floor((640 - 2 * L - 28 - (n - 1) * 8) / n)
    for i, k in ipairs(ns.ThemeOrder) do
      local tc = themeCard(card, k, cw)
      tc:SetPoint("TOPLEFT", 14 + (i - 1) * (cw + 8), -30)
      themeCards[k] = tc
    end
    local l1 = ns.Text(card, "GoldOracleFont_Small"); l1:SetPoint("TOPLEFT", 14, -106); l1:SetText("TEXT SIZE")
    local s1 = stepper(card, function() ns.SetFontSize((ns.db.opts.fontSize or 14) - 1) end,
      function() ns.SetFontSize((ns.db.opts.fontSize or 14) + 1) end)
    s1:SetPoint("TOPLEFT", 14, -122); fsText = s1.text
    local l2 = ns.Text(card, "GoldOracleFont_Small"); l2:SetPoint("TOPLEFT", 160, -106); l2:SetText("WINDOW SIZE")
    local s2 = stepper(card, function() ns.SetScale((ns.db.opts.scale or 1) - 0.05) end,
      function() ns.SetScale((ns.db.opts.scale or 1) + 0.05) end)
    s2:SetPoint("TOPLEFT", 160, -122); scText = s2.text
    local l3 = ns.Text(card, "GoldOracleFont_Small"); l3:SetPoint("TOPLEFT", 306, -106); l3:SetText("BODY FONT")
    fontSeg = ns.Seg(card, { { key = "arial", label = "Clean" }, { key = "friz", label = "Classic" } },
      function(k) ns.db.opts.font = k; ns.ApplyFonts(); ns.RefreshModulesUI() end, { h = 30, pad = 28 })
    fontSeg:SetPoint("TOPLEFT", 306, -121)
    local note = ns.Text(card, "GoldOracleFont_Small"); note:SetPoint("TOPLEFT", 14, -164)
    note:SetText("Theme, font and window size apply straight away. A new text size spaces the rows after /reload.")
    y = y - 190 - 16

    -- Modules
    local mh = ns.Section(dlg, "Optional modules", L, y)
    local sub = ns.Text(dlg, "GoldOracleFont_Small"); sub:SetPoint("LEFT", mh, "RIGHT", 12, -1)
    sub:SetText("off by default so the window stays clean")
    y = y - 26
    toggles = {}
    for i, m in ipairs(ns.Modules) do
      local row = ns.Panel(dlg, { radius = 12 })
      row:SetPoint("TOPLEFT", L, y - (i - 1) * 62); row:SetPoint("TOPRIGHT", dlg, "TOPRIGHT", -L, y - (i - 1) * 62); row:SetHeight(54)
      local tg = ns.Toggle(row, function(on) ns.SetModule(m.key, on) end)
      tg:SetPoint("LEFT", 14, 0)
      local n = ns.Text(row, "GoldOracleFont_Header"); n:SetPoint("TOPLEFT", 62, -9); n:SetText(m.name)
      local d = ns.Text(row, "GoldOracleFont_Muted"); d:SetPoint("TOPLEFT", 62, -29); d:SetPoint("TOPRIGHT", -14, -29)
      d:SetJustifyH("LEFT"); d:SetWordWrap(false); d:SetText(m.desc)
      toggles[i] = tg
    end
    y = y - #ns.Modules * 62 - 8

    -- Items named in a blue post or Wowhead article: what to do when they start moving as said
    ns.Section(dlg, "When a post comes true", L, y)
    y = y - 26
    local row = ns.Panel(dlg, { radius = 12 })
    row:SetPoint("TOPLEFT", L, y); row:SetPoint("TOPRIGHT", dlg, "TOPRIGHT", -L, y); row:SetHeight(54)
    watchChat = ns.Toggle(row, function(on) ns.db.opts.watchChat = on end)
    watchChat:SetPoint("LEFT", 14, 0)
    local n1 = ns.Text(row, "GoldOracleFont_Header"); n1:SetPoint("LEFT", watchChat, "RIGHT", 10, 0); n1:SetText("Chat message")
    watchSound = ns.Toggle(row, function(on) ns.db.opts.watchSound = on end)
    watchSound:SetPoint("LEFT", 230, 0)
    local n2 = ns.Text(row, "GoldOracleFont_Header"); n2:SetPoint("LEFT", watchSound, "RIGHT", 10, 0); n2:SetText("Sound")
    local d = ns.Text(row, "GoldOracleFont_Muted"); d:SetPoint("RIGHT", -14, 0); d:SetJustifyH("RIGHT")
    d:SetText("an item named in a post moves 5% the way it said")

    -- Credit for the month of past prices the companion imports once
    local credit = CreateFrame("Button", nil, dlg)
    credit:SetPoint("BOTTOMLEFT", L, 14); credit:SetSize(300, 18)
    local ct = ns.Text(credit, "GoldOracleFont_Small"); ct:SetPoint("LEFT"); ct:SetJustifyH("LEFT")
    local function creditText() ct:SetText("Older prices: " .. ns.C.link .. "Data by Umbral Market|r") end
    creditText(); ns.OnTheme(creditText)
    credit:SetScript("OnClick", function() ns.ShowLink("https://umbralmarket.com/forever", "Umbral Market") end)
    local ver = ns.Text(dlg, "GoldOracleFont_Small"); ver:SetPoint("BOTTOMRIGHT", -L, 16)
    ver:SetText("GoldOracle v" .. (ns.VERSION or "?") .. " · /go help for commands")
    dlg:Hide()
  end
  dlg:SetScale(ns.db.opts.scale or 1)
  if dlg:IsShown() then dlg:Hide() else dlg:Show(); ns.RefreshModulesUI() end
end
