-- GoldOracle: shared look. One dark, gold-accented window style. All the main
-- windows share one position and a tab bar, so switching tabs feels like one window.
local ADDON, ns = ...
local unpack = unpack or table.unpack

ns.WIN_W, ns.WIN_H = 820, 560
local HEADER = 34

ns.Skin = {
  bg      = { 0.055, 0.055, 0.07, 0.96 },
  header  = { 0.10, 0.09, 0.07, 1 },
  border  = { 0.30, 0.26, 0.16, 1 },
  btn     = { 0.13, 0.13, 0.16, 1 },
  btnHover= { 0.20, 0.18, 0.12, 1 },
  btnSel  = { 0.35, 0.28, 0.08, 1 },
  gold    = { 1.00, 0.82, 0.20 },
}

-- Small cache for expensive look-ups that tooltips call often.
local cache = {}
function ns.Cached(key, ttl, fn, ...)
  local c = cache[key]
  local now = GetTime and GetTime() or 0
  if c and now - c.t < ttl then return c.v end
  local v = fn(...)
  cache[key] = { t = now, v = v }
  return v
end
function ns.ClearCache(key) if key then cache[key] = nil else cache = {} end end

local function backdrop(f, bg, border)
  if not f.SetBackdrop then return end
  f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
  f:SetBackdropColor(unpack(bg))
  f:SetBackdropBorderColor(unpack(border or ns.Skin.border))
end
ns.Backdrop = backdrop

-- Flat button. Keeps LockHighlight/UnlockHighlight working as "selected".
function ns.Button(parent, text, w, h)
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(w or 100, h or 22)
  backdrop(b, ns.Skin.btn)
  b:SetNormalFontObject("GameFontHighlightSmall")
  b:SetHighlightFontObject("GameFontHighlightSmall")
  b:SetDisabledFontObject("GameFontDisableSmall")
  b:SetText(text or "")
  b.selected = false
  b:SetScript("OnEnter", function(self) if self:IsEnabled() and not self.selected then self:SetBackdropColor(unpack(ns.Skin.btnHover)) end end)
  b:SetScript("OnLeave", function(self) if not self.selected then self:SetBackdropColor(unpack(ns.Skin.btn)) end end)
  b.LockHighlight = function(self)
    self.selected = true; self:SetBackdropColor(unpack(ns.Skin.btnSel)); self:SetBackdropBorderColor(1, 0.82, 0.2, 1)
  end
  b.UnlockHighlight = function(self)
    self.selected = false; self:SetBackdropColor(unpack(ns.Skin.btn)); self:SetBackdropBorderColor(unpack(ns.Skin.border))
  end
  return b
end

-- Panes: the tabbed windows ---------------------------------------------------------
ns.panes, ns.paneOrder = {}, {}
local PANES = {
  { "forecast", "Forecast", function() ns.ToggleMain() end },
  { "farms",    "Farms",    function() ns.ToggleFarms() end },
  { "operations",   "Operations",   function() ns.ToggleOperations() end },
  { "ledger",   "Ledger",   function() ns.ToggleLedger() end },
  { "plan",     "Plan",     function() ns.TogglePlanner() end },
  { "tools",    "Tools",    function() ns.ToggleTools() end, function() return ns.AnyToolModule() end },
}

local function savePos(f)
  local point, _, rel, x, y = f:GetPoint()
  ns.db.opts.winPos = { point, rel, x, y }
  for _, p in pairs(ns.panes) do
    if p ~= f then p:ClearAllPoints(); p:SetPoint(point, UIParent, rel, x, y) end
  end
end

local function place(f)
  f:ClearAllPoints()
  local pos = ns.db and ns.db.opts.winPos
  if pos then f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else f:SetPoint("CENTER") end
end

function ns.ShowPane(key)
  for k, p in pairs(ns.panes) do if k ~= key and p:IsShown() then p:Hide() end end
  for _, def in ipairs(PANES) do
    if def[1] == key then
      local p = ns.panes[key]
      if p and p:IsShown() then return end
      def[3]()
      return
    end
  end
end

-- name: global frame name; key: pane key; subtitle: shown next to the logo.
function ns.Window(name, key, subtitle)
  local f = CreateFrame("Frame", name, UIParent, "BackdropTemplate")
  f:SetSize(ns.WIN_W, ns.WIN_H)
  backdrop(f, ns.Skin.bg)
  f:SetFrameStrata("DIALOG")
  f:SetClampedToScreen(true)
  f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); savePos(self) end)
  tinsert(UISpecialFrames, name)

  local hdr = CreateFrame("Frame", nil, f, "BackdropTemplate")
  hdr:SetPoint("TOPLEFT", 1, -1); hdr:SetPoint("TOPRIGHT", -1, -1); hdr:SetHeight(HEADER - 2)
  backdrop(hdr, ns.Skin.header, ns.Skin.header)
  local line = hdr:CreateTexture(nil, "ARTWORK")
  line:SetColorTexture(1, 0.82, 0.2, 0.6); line:SetHeight(1)
  line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT")
  local icon = hdr:CreateTexture(nil, "ARTWORK")
  icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_02"); icon:SetSize(20, 20); icon:SetPoint("LEFT", 8, 0)
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  local title = hdr:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  title:SetPoint("LEFT", icon, "RIGHT", 6, 0); title:SetText("|cffffd100Gold|r|cffffffffOracle|r")
  f.subtitle = hdr:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  f.subtitle:SetPoint("LEFT", title, "RIGHT", 8, -1); f.subtitle:SetText(subtitle or "")

  local close = ns.Button(hdr, "x", 22, 20)
  close:SetPoint("RIGHT", -6, 0)
  close:SetScript("OnClick", function() f:Hide() end)
  local mods = ns.Button(hdr, "Modules", 62, 20)
  mods:SetPoint("RIGHT", close, "LEFT", -10, 0)
  mods:SetScript("OnClick", function() ns.ToggleModules() end)
  f.modsBtn = mods

  -- tab bar (right side of the header); optional tabs only show when their modules are on
  f.tabs = {}
  for _, def in ipairs(PANES) do
    local t = ns.Button(hdr, def[2], 76, 20)
    t:SetScript("OnClick", function() ns.ShowPane(def[1]) end)
    f.tabs[def[1]] = t
  end
  f.layoutTabs = function()
    local prev = mods
    for i = #PANES, 1, -1 do
      local def, t = PANES[i], f.tabs[PANES[i][1]]
      if not def[4] or def[4]() then
        t:ClearAllPoints(); t:SetPoint("RIGHT", prev, "LEFT", -4, 0); t:Show(); prev = t
      else
        t:Hide()
      end
    end
  end
  f.layoutTabs()
  if f.tabs[key] then f.tabs[key]:LockHighlight() end

  f:HookScript("OnShow", function(self)
    place(self)
    if ns.db then ns.db.opts.lastPane = key end
    for k, p in pairs(ns.panes) do if k ~= key and p:IsShown() then p:Hide() end end
  end)
  ns.panes[key] = f
  f.top = -HEADER - 4        -- y offset where content starts
  f:Hide()
  return f
end

function ns.RefreshTabs()
  for _, p in pairs(ns.panes) do if p.layoutTabs then p.layoutTabs() end end
end

-- Section title + divider inside a pane.
function ns.Section(parent, text, x, y)
  local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  fs:SetPoint("TOPLEFT", x, y); fs:SetText(text)
  return fs
end

-- Minimap button ----------------------------------------------------------------------
local mm
local function mmUpdatePos()
  local a = math.rad(ns.db.opts.minimapAngle or 210)
  mm:ClearAllPoints()
  mm:SetPoint("CENTER", Minimap, "CENTER", math.cos(a) * 104, math.sin(a) * 104)
end

function ns.MinimapButton()
  if not Minimap or mm then return end
  if ns.db.opts.minimap == false then return end
  mm = CreateFrame("Button", "GoldOracleMinimapButton", Minimap)
  mm:SetSize(31, 31); mm:SetFrameStrata("MEDIUM"); mm:SetFrameLevel(8)
  mm:RegisterForClicks("LeftButtonUp", "RightButtonUp"); mm:RegisterForDrag("LeftButton")
  local icon = mm:CreateTexture(nil, "BACKGROUND")
  icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_02"); icon:SetSize(20, 20); icon:SetPoint("CENTER", 0, 1)
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  local border = mm:CreateTexture(nil, "OVERLAY")
  border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder"); border:SetSize(53, 53); border:SetPoint("TOPLEFT")
  mm:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight")
  mm:SetScript("OnClick", function(_, btn)
    if btn == "RightButton" then ns.ShowPane("operations") else
      local any = false
      for _, p in pairs(ns.panes) do if p:IsShown() then p:Hide(); any = true end end
      if not any then ns.ShowPane(ns.db.opts.lastPane or "forecast") end
    end
  end)
  mm:SetScript("OnDragStart", function(self)
    self:SetScript("OnUpdate", function()
      local mx, my = Minimap:GetCenter()
      local cx, cy = GetCursorPosition()
      local s = Minimap:GetEffectiveScale()
      ns.db.opts.minimapAngle = math.deg(math.atan2(cy / s - my, cx / s - mx))
      mmUpdatePos()
    end)
  end)
  mm:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
  mm:SetScript("OnEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_LEFT")
    GameTooltip:AddLine("|cffffd100Gold|rOracle")
    local goal = ns.GoalProgressLine and ns.GoalProgressLine()
    if goal then GameTooltip:AddLine(goal, 1, 1, 1, true) end
    if ns.deals and #ns.deals > 0 then GameTooltip:AddLine(#ns.deals .. " deal(s) waiting", 0.25, 1, 0.25) end
    local s = ns.SessionInfo and ns.SessionInfo()
    if s then GameTooltip:AddLine("Farming: " .. (ns.FarmByKey[s.key] and ns.FarmByKey[s.key].name or s.key), 0.6, 0.8, 1) end
    if ns.market and ns.market.generated and ns.market.generated > 0 then
      GameTooltip:AddLine(string.format("Market data %.0f h old", (ns.Now() - ns.market.generated) / 3600), 0.6, 0.6, 0.6)
    end
    GameTooltip:AddLine("Left-click: open / close   Right-click: operations", 0.6, 0.6, 0.6)
    GameTooltip:AddLine("Drag: move   /go: all commands", 0.6, 0.6, 0.6)
    GameTooltip:Show()
  end)
  mm:SetScript("OnLeave", function() GameTooltip:Hide() end)
  mmUpdatePos()
end

function ns.SetMinimap(on)
  ns.db.opts.minimap = on
  if on then ns.MinimapButton(); if mm then mm:Show() end elseif mm then mm:Hide() end
end
