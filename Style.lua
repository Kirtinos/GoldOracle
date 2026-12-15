-- GoldOracle: shared look and shared widgets.
--  * Palette + themes, font objects you can resize (/go set fontsize 15)
--  * Buttons (normal / primary / tab), windows that act like one tabbed window
--  * RowList: scrollable list with icons, columns, sorting, hover tooltips,
--    shift-click to link, right-click menus
--  * Progress bar shown during scans, snipe passes and full scans
local ADDON, ns = ...
local unpack = unpack or table.unpack
local floor, max, min = math.floor, math.max, math.min

ns.WIN_W, ns.WIN_H = 900, 640
local HEADER = 40

-- Themes ------------------------------------------------------------------------------
-- accent: borders, selected tabs, progress fill, title.  accent2: secondary highlights.
ns.Themes = {
  gold   = { name = "Gold",   accent = { 1.00, 0.78, 0.25 }, accent2 = { 0.31, 0.76, 0.86 } },
  arcane = { name = "Arcane", accent = { 0.71, 0.49, 1.00 }, accent2 = { 0.31, 0.86, 0.80 } },
  horde  = { name = "Horde",  accent = { 0.95, 0.33, 0.26 }, accent2 = { 1.00, 0.76, 0.30 } },
  frost  = { name = "Frost",  accent = { 0.40, 0.78, 1.00 }, accent2 = { 0.75, 0.92, 1.00 } },
}

local function buildSkin(themeKey)
  local t = ns.Themes[themeKey] or ns.Themes.gold
  local a, a2 = t.accent, t.accent2
  return {
    bg       = { 0.055, 0.060, 0.080, 0.97 },
    panel    = { 0.085, 0.092, 0.120, 1 },
    panel2   = { 0.110, 0.118, 0.150, 1 },
    headTop  = { a[1] * 0.22, a[2] * 0.22, a[3] * 0.22, 1 },
    headBot  = { 0.070, 0.075, 0.095, 1 },
    border   = { 0.20, 0.21, 0.27, 1 },
    btn      = { 0.135, 0.145, 0.185, 1 },
    btnHover = { 0.185, 0.195, 0.245, 1 },
    btnSel   = { a[1] * 0.35, a[2] * 0.35, a[3] * 0.35, 1 },
    accent   = { a[1], a[2], a[3], 1 },
    accent2  = { a2[1], a2[2], a2[3], 1 },
    rowHover = { a[1], a[2], a[3], 0.10 },
    rowSel   = { a[1], a[2], a[3], 0.18 },
    stripe   = { 1, 1, 1, 0.025 },
    text     = { 0.93, 0.94, 0.96 },
    muted    = { 0.60, 0.63, 0.70 },
    good     = { 0.40, 0.88, 0.48 },
    bad      = { 1.00, 0.42, 0.42 },
    warn     = { 1.00, 0.65, 0.30 },
  }
end
ns.Skin = buildSkin("gold")

local function hex(c) return string.format("|cff%02x%02x%02x", floor(c[1] * 255), floor(c[2] * 255), floor(c[3] * 255)) end
ns.C = {}   -- colour codes for text, rebuilt with the theme
local function buildCodes()
  local S = ns.Skin
  ns.C.accent, ns.C.accent2 = hex(S.accent), hex(S.accent2)
  ns.C.good, ns.C.bad, ns.C.warn = hex(S.good), hex(S.bad), hex(S.warn)
  ns.C.muted, ns.C.text = hex(S.muted), hex(S.text)
end
buildCodes()

-- Fonts ---------------------------------------------------------------------------------
local FONT_FILES = {
  friz  = "Fonts\\FRIZQT__.TTF",
  arial = "Fonts\\ARIALN.TTF",
}
local fonts = {}
local function font(name, r, g, b)
  local f = CreateFont(name)
  f:SetTextColor(r, g, b)
  fonts[#fonts + 1] = f
  return f
end
ns.Fonts = {
  title  = font("GoldOracleFont_Title", 1, 0.82, 0.3),
  header = font("GoldOracleFont_Header", 0.95, 0.96, 0.98),
  body   = font("GoldOracleFont_Body", 0.92, 0.93, 0.95),
  label  = font("GoldOracleFont_Label", 1, 0.80, 0.35),
  muted  = font("GoldOracleFont_Muted", 0.60, 0.63, 0.70),
  big    = font("GoldOracleFont_Big", 1, 1, 1),
  button = font("GoldOracleFont_Button", 0.95, 0.95, 0.97),
  btnDis = font("GoldOracleFont_ButtonDisabled", 0.45, 0.47, 0.52),
}

-- size: body text size (default 14). Others scale from it.
function ns.ApplyFonts()
  local o = ns.db and ns.db.opts or {}
  local size = o.fontSize or 14
  local body = FONT_FILES[o.font or "arial"] or FONT_FILES.arial
  local deco = FONT_FILES.friz
  local F = ns.Fonts
  F.title:SetFont(deco, size + 2, "")
  F.header:SetFont(deco, size, "")
  F.body:SetFont(body, size, "")
  F.label:SetFont(deco, size - 2, "")
  F.muted:SetFont(body, size - 1, "")
  F.big:SetFont(deco, size + 5, "")
  F.button:SetFont(deco, size - 2, "")
  F.btnDis:SetFont(deco, size - 2, "")
  local a = ns.Skin.accent
  F.title:SetTextColor(a[1], a[2], a[3])
  F.label:SetTextColor(a[1] * 0.95 + 0.05, a[2] * 0.95 + 0.05, a[3] * 0.85 + 0.1)
end
ns.ApplyFonts()

-- Row height follows the font size.
function ns.RowH() return floor(((ns.db and ns.db.opts.fontSize) or 14) * 1.65 + 0.5) end

-- Called once saved settings are loaded.
function ns.ApplyStyle()
  ns.Skin = buildSkin(ns.db.opts.theme or "gold")
  buildCodes()
  ns.ApplyFonts()
end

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

local function gradient(tex, top, bottom)
  tex:SetColorTexture(1, 1, 1, 1)
  local ok = pcall(function()
    tex:SetGradient("VERTICAL", CreateColor(unpack(bottom)), CreateColor(unpack(top)))
  end)
  if not ok then tex:SetColorTexture(unpack(top)) end
end
ns.Gradient = gradient

function ns.ItemIcon(id)
  if not id then return nil end
  if C_Item and C_Item.GetItemIconByID then
    local ok, icon = pcall(C_Item.GetItemIconByID, id)
    if ok and icon then return icon end
  end
  if GetItemIcon then return GetItemIcon(id) end
  return "Interface\\Icons\\INV_Misc_QuestionMark"
end

function ns.ItemLink(id)
  local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  local ok, _, link = pcall(getInfo, id)
  return ok and link or nil
end

-- Simple tooltip helper for any frame.
function ns.SetTip(frame, title, text)
  frame.tipTitle, frame.tipText = title, text
end
local function showTip(self)
  if not self.tipTitle then return end
  GameTooltip:SetOwner(self, "ANCHOR_TOP")
  GameTooltip:AddLine(self.tipTitle, 1, 0.82, 0.3)
  if self.tipText then GameTooltip:AddLine(self.tipText, 0.9, 0.9, 0.9, true) end
  GameTooltip:Show()
end

-- Buttons -------------------------------------------------------------------------------
-- kind: nil (normal), "primary" (filled accent), "tab" (underline when selected)
function ns.Button(parent, text, w, h, kind, tipTitle, tipText)
  local S = ns.Skin
  local b = CreateFrame("Button", nil, parent, "BackdropTemplate")
  b:SetSize(w or 100, h or 24)
  backdrop(b, kind == "tab" and { 0, 0, 0, 0 } or S.btn, kind == "tab" and { 0, 0, 0, 0 } or S.border)
  b:SetNormalFontObject("GoldOracleFont_Button")
  b:SetHighlightFontObject("GoldOracleFont_Button")
  b:SetDisabledFontObject("GoldOracleFont_ButtonDisabled")
  b:SetText(text or "")
  b.kind, b.selected = kind, false
  -- soft top sheen
  local sheen = b:CreateTexture(nil, "BORDER")
  sheen:SetPoint("TOPLEFT", 1, -1); sheen:SetPoint("TOPRIGHT", -1, -1); sheen:SetHeight(floor((h or 24) / 2))
  sheen:SetColorTexture(1, 1, 1, kind == "tab" and 0 or 0.04)
  -- underline for tabs
  b.under = b:CreateTexture(nil, "ARTWORK")
  b.under:SetPoint("BOTTOMLEFT", 6, 0); b.under:SetPoint("BOTTOMRIGHT", -6, 0); b.under:SetHeight(2)
  b.under:SetColorTexture(unpack(S.accent)); b.under:Hide()

  local function paint(self)
    local Sk = ns.Skin
    if self.kind == "tab" then
      self:SetBackdropColor(1, 1, 1, self.hover and 0.06 or 0)
      self.under:SetShown(self.selected)
      local fs = self:GetFontString()
      if fs then
        if self.selected then fs:SetTextColor(Sk.accent[1], Sk.accent[2], Sk.accent[3])
        else fs:SetTextColor(Sk.text[1], Sk.text[2], Sk.text[3]) end
      end
      return
    end
    if self.kind == "primary" then
      local a = Sk.accent
      local k = self.hover and 0.55 or 0.42
      self:SetBackdropColor(a[1] * k, a[2] * k, a[3] * k, 1)
      self:SetBackdropBorderColor(a[1], a[2], a[3], 1)
      return
    end
    if self.selected then
      self:SetBackdropColor(unpack(Sk.btnSel)); self:SetBackdropBorderColor(unpack(Sk.accent))
    else
      self:SetBackdropColor(unpack(self.hover and Sk.btnHover or Sk.btn)); self:SetBackdropBorderColor(unpack(Sk.border))
    end
  end
  b.Paint = paint
  b:SetScript("OnEnter", function(self) if self:IsEnabled() then self.hover = true; paint(self) end; showTip(self) end)
  b:SetScript("OnLeave", function(self) self.hover = false; paint(self); GameTooltip:Hide() end)
  b:SetScript("OnMouseDown", function(self) if self:IsEnabled() then self:SetAlpha(0.8) end end)
  b:SetScript("OnMouseUp", function(self) self:SetAlpha(1) end)
  b.LockHighlight = function(self) self.selected = true; paint(self) end
  b.UnlockHighlight = function(self) self.selected = false; paint(self) end
  if tipTitle then ns.SetTip(b, tipTitle, tipText) end
  paint(b)
  return b
end

-- Font string helper
function ns.Text(parent, fontObj, layer)
  return parent:CreateFontString(nil, layer or "OVERLAY", fontObj or "GoldOracleFont_Body")
end

-- A panel (card) with a slightly lighter background.
function ns.Panel(parent)
  local p = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  backdrop(p, ns.Skin.panel, ns.Skin.border)
  return p
end

-- Edit box styled to match.
function ns.EditBox(parent, w, h)
  local e = CreateFrame("EditBox", nil, parent, "BackdropTemplate")
  e:SetSize(w or 120, h or 24)
  backdrop(e, { 0.04, 0.045, 0.06, 1 }, ns.Skin.border)
  e:SetFontObject("GoldOracleFont_Body")
  e:SetTextInsets(6, 6, 0, 0)
  e:SetAutoFocus(false)
  e:SetScript("OnEscapePressed", e.ClearFocus)
  e:SetScript("OnEnterPressed", e.ClearFocus)
  e:SetScript("OnEditFocusGained", function(self) self:SetBackdropBorderColor(unpack(ns.Skin.accent)) end)
  e:SetScript("OnEditFocusLost", function(self) self:SetBackdropBorderColor(unpack(ns.Skin.border)) end)
  return e
end

-- Right-click menu ------------------------------------------------------------------------
-- entries: { { text = "...", func = fn, disabled = bool }, ... }
local menu
function ns.Menu(entries, title)
  if not menu then
    menu = CreateFrame("Frame", "GoldOracleMenu", UIParent, "BackdropTemplate")
    menu:SetFrameStrata("TOOLTIP")
    backdrop(menu, ns.Skin.panel2, ns.Skin.accent)
    menu.btns = {}
    menu.title = ns.Text(menu, "GoldOracleFont_Label")
    menu.title:SetPoint("TOPLEFT", 10, -8)
    menu:EnableMouse(true)
    menu:SetScript("OnUpdate", function(self, el)
      self.t = (self.t or 0) + el
      if self:IsMouseOver() then self.t = 0 elseif self.t > 1.2 then self:Hide() end
    end)
    tinsert(UISpecialFrames, "GoldOracleMenu")
  end
  local rh = ns.RowH()
  local y = title and -26 or -6
  menu.title:SetText(title or "")
  local width = 180
  for i, e in ipairs(entries) do
    local b = menu.btns[i]
    if not b then
      b = CreateFrame("Button", nil, menu)
      b.hl = b:CreateTexture(nil, "BACKGROUND"); b.hl:SetAllPoints(); b.hl:SetColorTexture(1, 1, 1, 0.08); b.hl:Hide()
      b.text = ns.Text(b); b.text:SetPoint("LEFT", 10, 0)
      b:SetScript("OnEnter", function(self) self.hl:Show() end)
      b:SetScript("OnLeave", function(self) self.hl:Hide() end)
      menu.btns[i] = b
    end
    b:ClearAllPoints(); b:SetPoint("TOPLEFT", 4, y); b:SetPoint("RIGHT", -4, 0); b:SetHeight(rh)
    b.text:SetText(e.text)
    b.text:SetTextColor(e.disabled and 0.5 or 0.95, e.disabled and 0.5 or 0.95, e.disabled and 0.5 or 0.97)
    -- run the action first (it may be a protected call), then close the menu
    b:SetScript("OnClick", function() if not e.disabled and e.func then e.func() end; menu:Hide() end)
    width = max(width, b.text:GetStringWidth() + 30)
    b:Show()
    y = y - rh
  end
  for i = #entries + 1, #menu.btns do menu.btns[i]:Hide() end
  menu:SetSize(width, -y + 6)
  local x, cy = GetCursorPosition()
  local s = UIParent:GetEffectiveScale()
  menu:ClearAllPoints(); menu:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", x / s - 6, cy / s + 6)
  menu.t = 0
  menu:Show()
end

-- RowList --------------------------------------------------------------------------------
-- opts = {
--   cols = { { key = "name", label = "Item", w = 200, justify = "LEFT", sort = true }, ... },
--   icon = true,            -- first column gets an item icon (item.itemID or item.icon)
--   rows = 14,              -- visible rows
--   onSelect(item, button), onSort(key), menu(item) -> entries, tip(item, tooltip)
-- }
-- items: { { key = unique, itemID = id, cols = { name = "...", ... }, data = ... }, ... }
function ns.RowList(parent, x, y, width, opts)
  local L = { items = {}, offset = 0, opts = opts, parent = parent }
  local rh = ns.RowH()
  L.rowH = rh
  local hasHeader = opts.header ~= false
  local top = y
  local f = CreateFrame("Frame", nil, parent)
  f:SetPoint("TOPLEFT", x, y); f:SetSize(width, (hasHeader and rh or 0) + opts.rows * rh)
  f:EnableMouseWheel(true)
  L.frame = f

  -- header
  local colX = {}
  local cx = opts.icon and (rh + 4) or 6
  for i, c in ipairs(opts.cols) do colX[i] = cx; cx = cx + c.w + 8 end
  L.headers = {}
  if hasHeader then
    local hb = f:CreateTexture(nil, "BACKGROUND")
    hb:SetPoint("TOPLEFT"); hb:SetPoint("TOPRIGHT"); hb:SetHeight(rh)
    hb:SetColorTexture(1, 1, 1, 0.04)
    local line = f:CreateTexture(nil, "ARTWORK")
    line:SetPoint("TOPLEFT", 0, -rh + 1); line:SetPoint("TOPRIGHT", 0, -rh + 1); line:SetHeight(1)
    line:SetColorTexture(ns.Skin.accent[1], ns.Skin.accent[2], ns.Skin.accent[3], 0.35)
    for i, c in ipairs(opts.cols) do
      local h = CreateFrame("Button", nil, f)
      h:SetPoint("TOPLEFT", colX[i] - (i == 1 and opts.icon and (rh + 4) or 0), 0)
      h:SetSize(c.w + (i == 1 and opts.icon and (rh + 4) or 0), rh)
      h.text = ns.Text(h, "GoldOracleFont_Label")
      h.text:SetPoint("LEFT", i == 1 and opts.icon and (rh + 4) or 0, 0); h.text:SetWidth(c.w)
      h.text:SetJustifyH(c.justify or "LEFT"); h.text:SetText(c.label or "")
      if c.sort and opts.onSort then
        h:SetScript("OnClick", function() opts.onSort(c.key) end)
        h:SetScript("OnEnter", function(self) self.text:SetAlpha(0.7) end)
        h:SetScript("OnLeave", function(self) self.text:SetAlpha(1) end)
      end
      L.headers[c.key] = h
    end
    top = -rh
  else
    top = 0
  end

  -- rows (made on demand, so the list can grow: L:SetRows)
  L.rows = {}
  local function makeRow(r)
    local row = CreateFrame("Button", nil, f)
    row:SetPoint("TOPLEFT", 0, top - (r - 1) * rh); row:SetSize(width - 8, rh)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    if r % 2 == 0 then
      local st = row:CreateTexture(nil, "BACKGROUND"); st:SetAllPoints(); st:SetColorTexture(unpack(ns.Skin.stripe))
    end
    row.sel = row:CreateTexture(nil, "BACKGROUND", nil, 1); row.sel:SetAllPoints(); row.sel:SetColorTexture(unpack(ns.Skin.rowSel)); row.sel:Hide()
    row.bar = row:CreateTexture(nil, "ARTWORK"); row.bar:SetPoint("TOPLEFT"); row.bar:SetPoint("BOTTOMLEFT"); row.bar:SetWidth(3)
    row.bar:SetColorTexture(unpack(ns.Skin.accent)); row.bar:Hide()
    row.hov = row:CreateTexture(nil, "BACKGROUND", nil, 2); row.hov:SetAllPoints(); row.hov:SetColorTexture(unpack(ns.Skin.rowHover)); row.hov:Hide()
    row.icon = false
    if opts.icon then
      row.icon = row:CreateTexture(nil, "ARTWORK")
      row.icon:SetSize(rh - 6, rh - 6); row.icon:SetPoint("LEFT", 6, 0); row.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
    end
    row.cells = {}
    for i, c in ipairs(opts.cols) do
      local fs = ns.Text(row, c.font or "GoldOracleFont_Body")
      fs:SetPoint("LEFT", colX[i], 0); fs:SetWidth(c.w); fs:SetJustifyH(c.justify or "LEFT"); fs:SetWordWrap(false)
      row.cells[c.key] = fs
    end
    row:SetScript("OnEnter", function(self)
      self.hov:Show()
      local it = self.item
      if not it then return end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      local shown = false
      if it.itemID then shown = pcall(GameTooltip.SetItemByID, GameTooltip, it.itemID) end
      if not shown then GameTooltip:AddLine(it.title or "", 1, 0.82, 0.3) end
      if opts.tip then opts.tip(it, GameTooltip) end
      local hints = {}
      if it.itemID then hints[#hints + 1] = "Shift-click: link in chat" end
      if opts.menu then hints[#hints + 1] = "Right-click: options" end
      if #hints > 0 then GameTooltip:AddLine(table.concat(hints, "   "), 0.5, 0.55, 0.62) end
      GameTooltip:Show()
    end)
    row:SetScript("OnLeave", function(self) self.hov:Hide(); GameTooltip:Hide() end)
    row:SetScript("OnClick", function(self, btn)
      local it = self.item
      if not it then return end
      if btn == "RightButton" and opts.menu then
        L.selected = it.key; L:Refresh(); if opts.onSelect then opts.onSelect(it, "RightButton") end
        local entries, title = opts.menu(it)
        if entries and #entries > 0 then ns.Menu(entries, title) end
        return
      end
      if IsShiftKeyDown and IsShiftKeyDown() and it.itemID then
        local link = ns.ItemLink(it.itemID)
        if link and ChatEdit_InsertLink then ChatEdit_InsertLink(link) end
        return
      end
      L.selected = it.key
      L:Refresh()
      if opts.onSelect then opts.onSelect(it, "LeftButton") end
    end)
    L.rows[r] = row
  end
  for r = 1, opts.rows do makeRow(r) end

  -- scrollbar
  local track = f:CreateTexture(nil, "BACKGROUND")
  track:SetPoint("TOPRIGHT", 0, top); track:SetPoint("BOTTOMRIGHT", 0, 0); track:SetWidth(4)
  track:SetColorTexture(1, 1, 1, 0.05)
  local thumb = f:CreateTexture(nil, "ARTWORK")
  thumb:SetWidth(4); thumb:SetColorTexture(unpack(ns.Skin.accent))
  L.track, L.thumb, L.listTop = track, thumb, top

  f:SetScript("OnMouseWheel", function(_, delta)
    local maxOff = max(0, #L.items - opts.rows)
    L.offset = max(0, min(maxOff, L.offset - delta * 3))
    L:Refresh()
  end)

  function L:SetItems(items, empty)
    self.items = items or {}
    self.empty = empty
    local maxOff = max(0, #self.items - opts.rows)
    if self.offset > maxOff then self.offset = maxOff end
    self:Refresh()
  end

  function L:Refresh()
    for r, row in ipairs(self.rows) do
      local it = (r <= opts.rows) and self.items[r + self.offset] or nil
      row.item = it
      if it then
        for _, c in ipairs(opts.cols) do row.cells[c.key]:SetText(it.cols[c.key] or "") end
        if row.icon then
          local tex = it.icon or (it.itemID and ns.ItemIcon(it.itemID))
          row.icon:SetTexture(tex); row.icon:SetShown(tex ~= nil)
        end
        local sel = self.selected ~= nil and it.key == self.selected
        row.sel:SetShown(sel); row.bar:SetShown(sel)
        row:Show()
      elseif r == 1 and self.empty and r <= opts.rows then
        for _, c in ipairs(opts.cols) do row.cells[c.key]:SetText("") end
        row.cells[opts.cols[1].key]:SetWidth(width - 40)
        row.cells[opts.cols[1].key]:SetText(ns.C.muted .. self.empty .. "|r")
        if row.icon then row.icon:Hide() end
        row.sel:Hide(); row.bar:Hide()
        row:Show()
      else
        row:Hide()
      end
      if it and row.cells[opts.cols[1].key]:GetWidth() ~= opts.cols[1].w then row.cells[opts.cols[1].key]:SetWidth(opts.cols[1].w) end
    end
    local n = #self.items
    if n > opts.rows then
      local h = (opts.rows * rh)
      local th = max(16, h * opts.rows / n)
      local pos = (h - th) * self.offset / (n - opts.rows)
      self.thumb:ClearAllPoints(); self.thumb:SetPoint("TOPRIGHT", self.frame, "TOPRIGHT", 0, self.listTop - pos)
      self.thumb:SetHeight(th); self.thumb:Show(); self.track:Show()
    else
      self.thumb:Hide(); self.track:Hide()
    end
  end

  function L:SetSortMark(key, desc)
    for k, h in pairs(self.headers) do
      local c
      for _, cc in ipairs(opts.cols) do if cc.key == k then c = cc end end
      if c then h.text:SetText((c.label or "") .. (k == key and (desc and " -" or " +") or "")) end
    end
  end

  function L:GetSelected()
    for _, it in ipairs(self.items) do if it.key == self.selected then return it end end
  end

  function L:Height() return (hasHeader and rh or 0) + opts.rows * rh end

  -- Show n rows (the list's height follows; extra rows are made when first needed).
  function L:SetRows(n)
    n = max(1, floor(n))
    if n == opts.rows then return end
    for r = #self.rows + 1, n do makeRow(r) end
    opts.rows = n
    f:SetHeight(self:Height())
    local maxOff = max(0, #self.items - n)
    if self.offset > maxOff then self.offset = maxOff end
    self:Refresh()
  end
  function L:Rows() return opts.rows end
  return L
end

-- Stat tile -------------------------------------------------------------------------------
function ns.Tile(parent, x, y, w, label, colorKey)
  local t = CreateFrame("Button", nil, parent, "BackdropTemplate")
  local h = floor(ns.RowH() * 2.3)
  t:SetSize(w, h); t:SetPoint("TOPLEFT", x, y)
  backdrop(t, ns.Skin.panel, ns.Skin.border)
  local strip = t:CreateTexture(nil, "ARTWORK")
  strip:SetPoint("TOPLEFT", 1, -1); strip:SetPoint("BOTTOMLEFT", 1, 1); strip:SetWidth(3)
  strip:SetColorTexture(unpack(ns.Skin[colorKey or "accent"]))
  t.label = ns.Text(t, "GoldOracleFont_Muted")
  t.label:SetPoint("TOPLEFT", 12, -7); t.label:SetText(label)
  t.value = ns.Text(t, "GoldOracleFont_Header")
  t.value:SetPoint("BOTTOMLEFT", 12, 8); t.value:SetPoint("RIGHT", -8, 0)
  t.value:SetJustifyH("LEFT"); t.value:SetWordWrap(false)
  t:SetScript("OnEnter", function(self) self:SetBackdropBorderColor(unpack(ns.Skin.accent)); showTip(self) end)
  t:SetScript("OnLeave", function(self) self:SetBackdropBorderColor(unpack(ns.Skin.border)); GameTooltip:Hide() end)
  t.h = h
  return t
end

-- Panes: the tabbed windows ---------------------------------------------------------
ns.panes, ns.paneOrder = {}, {}
local PANES = {
  { "forecast",   "Forecast",   function() ns.ToggleMain() end },
  { "farms",      "Farms",      function() ns.ToggleFarms() end },
  { "operations", "Operations", function() ns.ToggleOperations() end },
  { "ledger",     "Ledger",     function() ns.ToggleLedger() end },
  { "plan",       "Plan",       function() ns.TogglePlanner() end },
  { "tools",      "Tools",      function() ns.ToggleTools() end, function() return ns.AnyToolModule() end },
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
  f:SetScale((ns.db and ns.db.opts.scale) or 1)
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

function ns.AnyPaneShown()
  for _, p in pairs(ns.panes) do if p:IsShown() then return p end end
end

-- name: global frame name; key: pane key; subtitle: shown next to the logo.
function ns.Window(name, key, subtitle)
  local S = ns.Skin
  local f = CreateFrame("Frame", name, UIParent, "BackdropTemplate")
  f:SetSize(ns.WIN_W, ns.WIN_H)
  backdrop(f, S.bg, S.border)
  f:SetFrameStrata("DIALOG")
  f:SetClampedToScreen(true)
  f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); savePos(self) end)
  tinsert(UISpecialFrames, name)

  local hdr = CreateFrame("Frame", nil, f)
  hdr:SetPoint("TOPLEFT", 1, -1); hdr:SetPoint("TOPRIGHT", -1, -1); hdr:SetHeight(HEADER - 2)
  local hbg = hdr:CreateTexture(nil, "BACKGROUND"); hbg:SetAllPoints()
  gradient(hbg, S.headTop, S.headBot)
  local line = hdr:CreateTexture(nil, "ARTWORK")
  line:SetColorTexture(S.accent[1], S.accent[2], S.accent[3], 0.7); line:SetHeight(1)
  line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT")
  local icon = hdr:CreateTexture(nil, "ARTWORK")
  icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_02"); icon:SetSize(24, 24); icon:SetPoint("LEFT", 10, 0)
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  local title = ns.Text(hdr, "GoldOracleFont_Title")
  title:SetPoint("LEFT", icon, "RIGHT", 8, 0); title:SetText("Gold" .. ns.C.text .. "Oracle|r")
  f.subtitle = ns.Text(hdr, "GoldOracleFont_Muted")
  f.subtitle:SetPoint("LEFT", title, "RIGHT", 10, -1); f.subtitle:SetText(subtitle or "")
  f.subtitle:SetJustifyH("LEFT")
  if f.subtitle.SetWordWrap then f.subtitle:SetWordWrap(false) end   -- too long: ends in "..."

  local close = ns.Button(hdr, "X", 26, 24, nil, "Close", "Escape also closes it.")
  close:SetPoint("RIGHT", -8, 0)
  close:SetScript("OnClick", function() f:Hide() end)
  local mods = ns.Button(hdr, "Settings", 76, 24, nil, "Settings", "Look and feel, and optional modules.")
  mods:SetPoint("RIGHT", close, "LEFT", -8, 0)
  mods:SetScript("OnClick", function() ns.ToggleModules() end)
  f.modsBtn = mods

  -- tab bar (right side of the header); optional tabs only show when their modules are on
  f.tabs = {}
  for _, def in ipairs(PANES) do
    local t = ns.Button(hdr, def[2], 88, 30, "tab")
    t:SetScript("OnClick", function() ns.ShowPane(def[1]) end)
    f.tabs[def[1]] = t
  end
  f.layoutTabs = function()
    local prev = mods
    for i = #PANES, 1, -1 do
      local def, t = PANES[i], f.tabs[PANES[i][1]]
      if not def[4] or def[4]() then
        t:ClearAllPoints(); t:SetPoint("RIGHT", prev, "LEFT", -2, 0); t:Show(); prev = t
      else
        t:Hide()
      end
    end
    -- The subtitle stops 12px before the first tab and hides when there is no room,
    -- so it never runs under the tabs (bigger text sizes make the tabs wider).
    f.subtitle:SetPoint("RIGHT", prev, "LEFT", -12, 0)
    -- Before the first draw the game returns no position at all, so check the type.
    local l, r = prev:GetLeft(), title:GetRight()
    if type(l) == "number" and type(r) == "number" then f.subtitle:SetShown(l - r - 22 >= 60) end
  end
  f:HookScript("OnShow", function() C_Timer.After(0, f.layoutTabs) end)
  f.layoutTabs()
  if f.tabs[key] then f.tabs[key]:LockHighlight() end

  -- gentle fade-in
  local fade = f:CreateAnimationGroup()
  local a = fade:CreateAnimation("Alpha")
  a:SetFromAlpha(0); a:SetToAlpha(1); a:SetDuration(0.12)
  f:HookScript("OnShow", function(self)
    place(self)
    if ns.db then ns.db.opts.lastPane = key end
    for k, p in pairs(ns.panes) do if k ~= key and p:IsShown() then p:Hide() end end
    fade:Play()
    if ns.PlaceProgress then ns.PlaceProgress() end
  end)
  f:HookScript("OnHide", function() if ns.PlaceProgress then C_Timer.After(0, ns.PlaceProgress) end end)
  ns.panes[key] = f
  f.top = -HEADER - 8        -- y offset where content starts
  f:Hide()
  return f
end

function ns.RefreshTabs()
  for _, p in pairs(ns.panes) do if p.layoutTabs then p.layoutTabs() end end
end

function ns.ApplyScale()
  local s = ns.db.opts.scale or 1
  for _, p in pairs(ns.panes) do p:SetScale(s) end
  if ns.progressFrame then ns.progressFrame:SetScale(s) end
end

-- Section title + divider inside a pane.
function ns.Section(parent, text, x, y)
  local fs = ns.Text(parent, "GoldOracleFont_Title")
  fs:SetPoint("TOPLEFT", x, y); fs:SetText(text)
  return fs
end

-- Progress bar ------------------------------------------------------------------------------
-- One bar for whatever is running (price check, snipe pass, full scan...). It sits on top of
-- the GoldOracle window, or on top of the auction house if GoldOracle is closed.
local P = { active = false }
local function buildProgress()
  local S = ns.Skin
  local f = CreateFrame("Frame", "GoldOracleProgress", UIParent, "BackdropTemplate")
  f:SetSize(460, ns.RowH() + 14)
  backdrop(f, S.panel2, S.accent)
  f:SetFrameStrata("FULLSCREEN_DIALOG")
  f:SetClampedToScreen(true)
  local bar = CreateFrame("StatusBar", nil, f)
  bar:SetPoint("TOPLEFT", 6, -6); bar:SetPoint("BOTTOMRIGHT", -34, 6)
  bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8x8")
  bar:SetStatusBarColor(S.accent[1] * 0.75, S.accent[2] * 0.75, S.accent[3] * 0.75, 1)
  bar:SetMinMaxValues(0, 1); bar:SetValue(0)
  local bbg = bar:CreateTexture(nil, "BACKGROUND"); bbg:SetAllPoints(); bbg:SetColorTexture(0, 0, 0, 0.45)
  local spark = bar:CreateTexture(nil, "OVERLAY")
  spark:SetSize(12, ns.RowH() + 4); spark:SetBlendMode("ADD")
  spark:SetTexture("Interface\\CastingBar\\UI-CastingBar-Spark")
  f.spark = spark
  f.label = ns.Text(bar, "GoldOracleFont_Body"); f.label:SetPoint("LEFT", 8, 0); f.label:SetJustifyH("LEFT")
  f.right = ns.Text(bar, "GoldOracleFont_Body"); f.right:SetPoint("RIGHT", -8, 0); f.right:SetJustifyH("RIGHT")
  local cancel = ns.Button(f, "X", 24, ns.RowH(), nil, "Stop", "Stops the scan. Nothing is bought or posted.")
  cancel:SetPoint("RIGHT", -5, 0)
  cancel:SetScript("OnClick", function() if P.cancel then P.cancel() end; ns.ProgressDone("Stopped") end)
  f.cancel = cancel
  f.bar = bar
  f:SetScript("OnUpdate", function(self, el)
    -- smooth fill + indeterminate shimmer
    if P.indeterminate then
      P.phase = ((P.phase or 0) + el * 0.6) % 1
      local v = P.phase < 0.5 and P.phase * 2 or (1 - P.phase) * 2
      bar:SetValue(0.15 + v * 0.7)
    else
      local cur = bar:GetValue()
      bar:SetValue(cur + (P.target - cur) * min(1, el * 10))
    end
    local w = bar:GetWidth()
    spark:SetPoint("CENTER", bar, "LEFT", w * bar:GetValue(), 0)
    if P.doneAt and GetTime() - P.doneAt > 2.5 then
      self:SetAlpha(max(0, 1 - (GetTime() - P.doneAt - 2.5) * 2))
      if GetTime() - P.doneAt > 3 then self:Hide(); P.doneAt = nil end
    end
  end)
  f:Hide()
  ns.progressFrame = f
  return f
end

function ns.PlaceProgress()
  local f = ns.progressFrame
  if not f or not f:IsShown() then return end
  f:ClearAllPoints()
  local pane = ns.AnyPaneShown()
  if pane then
    f:SetPoint("BOTTOM", pane, "TOP", 0, 6)
  elseif AuctionHouseFrame and AuctionHouseFrame:IsShown() then
    f:SetPoint("BOTTOM", AuctionHouseFrame, "TOP", 0, 6)
  else
    f:SetPoint("TOP", UIParent, "TOP", 0, -140)
  end
end

local function fmtEta(sec)
  if sec >= 60 then return string.format("~%dm %02ds", floor(sec / 60), floor(sec % 60)) end
  return string.format("~%ds", math.ceil(sec))
end

-- total = number of steps; cancel = function to stop the work (optional)
function ns.ProgressStart(label, total, cancel)
  local f = ns.progressFrame or buildProgress()
  P.label, P.total, P.done, P.cancel, P.start = label, total, 0, cancel, GetTime()
  P.indeterminate = not total or total <= 0
  P.target, P.doneAt, P.active = 0, nil, true
  f.bar:SetValue(0)
  local a = ns.Skin.accent
  f.bar:SetStatusBarColor(a[1] * 0.75, a[2] * 0.75, a[3] * 0.75, 1)
  f.cancel:SetShown(cancel ~= nil)
  f.label:SetText(label)
  f.right:SetText(P.indeterminate and "" or ("0 / " .. total))
  f:SetAlpha(1); f:SetScale((ns.db and ns.db.opts.scale) or 1)
  f:Show(); ns.PlaceProgress()
end

-- extra: short text after the counter, e.g. "3 deals"
function ns.ProgressUpdate(done, extra, label)
  local f = ns.progressFrame
  if not f or not P.active then return end
  P.done = done
  if label then P.label = label; f.label:SetText(label) end
  if P.total and P.total > 0 then
    P.indeterminate = false
    P.target = min(1, done / P.total)
    local el = GetTime() - P.start
    local eta = (done > 0 and done < P.total) and fmtEta(el / done * (P.total - done)) or ""
    f.right:SetText(string.format("%d / %d%s%s", done, P.total, extra and ("  " .. extra) or "", eta ~= "" and ("  " .. eta) or ""))
  elseif extra then
    f.right:SetText(extra)
  end
end

-- Switch to a counted phase (e.g. after the auction house answers a full scan).
function ns.ProgressTotal(total, label)
  if not P.active then return end
  P.total, P.done, P.start, P.indeterminate = total, 0, GetTime(), false
  if label and ns.progressFrame then P.label = label; ns.progressFrame.label:SetText(label) end
end

function ns.ProgressDone(summary)
  local f = ns.progressFrame
  if not f or not P.active then return end
  P.active, P.indeterminate, P.target, P.cancel = false, false, 1, nil
  local g = ns.Skin.good
  f.bar:SetStatusBarColor(g[1] * 0.6, g[2] * 0.6, g[3] * 0.6, 1)
  f.label:SetText(summary or (P.label .. ": done"))
  f.right:SetText("")
  f.cancel:Hide()
  P.doneAt = GetTime()
end

function ns.ProgressActive() return P.active end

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
    if btn == "RightButton" then ns.Safe(ns.ShowPane, "minimap click")("operations")
    else SlashCmdList.GOLDORACLE("show") end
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
    GameTooltip:AddLine("|cffffc84dGold|rOracle")
    local goal = ns.GoalProgressLine and ns.GoalProgressLine()
    if goal then GameTooltip:AddLine(goal, 1, 1, 1, true) end
    if ns.deals and #ns.deals > 0 then GameTooltip:AddLine(#ns.deals .. " deal(s) waiting", 0.4, 0.88, 0.48) end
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
