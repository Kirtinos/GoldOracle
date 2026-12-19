-- GoldOracle: shared look and shared widgets.
--  * Themes (each with its own window colours) that switch instantly, no /reload
--  * Rounded boxes: windows, cards, buttons, pills, inputs, all drawn from three small images
--  * Font objects you can resize (/go set fontsize 15)
--  * Buttons (normal / primary / tab / chip), segmented switches, toggles, tiles
--  * RowList: scrollable list with icons, columns, sorting, hover tooltips,
--    shift-click to link, right-click menus
--  * Progress bar shown during scans, snipe passes and full scans
local ADDON, ns = ...
local unpack = unpack or table.unpack
local floor, max, min, abs = math.floor, math.max, math.min, math.abs

ns.WIN_W, ns.WIN_H = 900, 730
local HEADER = 138
ns.HEADER = HEADER
ns.FOOT_H = 24

-- Themes ------------------------------------------------------------------------------
-- win: window background (top, middle, bottom). shade: the dark of cards and lists.
-- tint: the light used for borders and soft highlights. head: header/footer darkening.
local function rgb(r, g, b) return { r / 255, g / 255, b / 255 } end
ns.Themes = {
  midnight = { name = "Astral",
    win = { rgb(36,25,70), rgb(20,19,46), rgb(12,13,31) },
    shade = { rgb(41,36,77), rgb(25,23,54), rgb(17,17,39) }, lh = rgb(70,50,118), head = rgb(8,7,30),
    tint = rgb(174,151,248), text = rgb(242,247,255), muted = rgb(208,202,234), tab = rgb(218,231,247),
    accent = rgb(255,210,115), accent2 = rgb(191,159,255) },
  gold = { name = "Gold",
    win = { rgb(138, 100, 40), rgb(131, 80, 31), rgb(118, 60, 20) },
    shade = { rgb(38, 18, 4), rgb(30, 13, 2), rgb(28, 12, 2) }, lh = rgb(70, 36, 10), head = rgb(40, 20, 5),
    tint = rgb(255, 215, 165), text = rgb(255, 243, 226), muted = rgb(224, 196, 162), tab = rgb(242, 220, 192),
    accent = rgb(255, 211, 106), accent2 = rgb(120, 225, 235) },
  horde = { name = "Horde",
    win = { rgb(168, 22, 26), rgb(142, 18, 22), rgb(108, 16, 28) },
    shade = { rgb(38, 4, 9), rgb(30, 2, 6), rgb(28, 2, 5) }, lh = rgb(70, 10, 18), head = rgb(40, 5, 10),
    tint = rgb(255, 165, 177), text = rgb(255, 226, 230), muted = rgb(224, 162, 170), tab = rgb(242, 192, 199),
    accent = rgb(255, 184, 96), accent2 = rgb(255, 140, 140) },
  arcane = { name = "Arcane",
    win = { rgb(85, 48, 126), rgb(67, 40, 115), rgb(47, 33, 96) },
    shade = { rgb(20, 4, 38), rgb(15, 2, 30), rgb(14, 2, 28) }, lh = rgb(38, 10, 70), head = rgb(21, 5, 40),
    tint = rgb(207, 165, 255), text = rgb(240, 226, 255), muted = rgb(191, 162, 224), tab = rgb(215, 192, 242),
    accent = rgb(218, 178, 255), accent2 = rgb(120, 230, 215) },
  frost = { name = "Frost",
    win = { rgb(31, 88, 120), rgb(26, 71, 108), rgb(24, 55, 90) },
    shade = { rgb(4, 23, 38), rgb(2, 18, 30), rgb(2, 17, 28) }, lh = rgb(10, 44, 70), head = rgb(5, 25, 40),
    tint = rgb(165, 216, 255), text = rgb(226, 242, 255), muted = rgb(162, 197, 224), tab = rgb(192, 220, 242),
    accent = rgb(150, 222, 255), accent2 = rgb(215, 242, 255) },
  noir = { name = "Noir",
    win = { rgb(32, 24, 14), rgb(24, 18, 11), rgb(17, 13, 8) },
    shade = { rgb(9, 7, 4), rgb(7, 5, 3), rgb(7, 5, 3) }, lh = rgb(34, 26, 14), head = rgb(14, 10, 5),
    tint = rgb(214, 178, 110), text = rgb(238, 230, 214), muted = rgb(170, 158, 140), tab = rgb(206, 196, 178),
    accent = rgb(248, 211, 107), accent2 = rgb(112, 164, 235) },
}
ns.ThemeOrder = { "midnight", "gold", "horde", "arcane", "frost", "noir" }

local function a(c, alpha) return { c[1], c[2], c[3], alpha or 1 } end
local function mul(c, k, alpha) return { c[1] * k, c[2] * k, c[3] * k, alpha or 1 } end

local function buildSkin(themeKey)
  local t = ns.Themes[themeKey] or ns.Themes.gold
  local A, T, Sh = t.accent, t.tint, t.shade
  local S = {
    key = ns.Themes[themeKey] and themeKey or "gold",
    win1 = a(t.win[1]), win2 = a(t.win[2]), win3 = a(t.win[3]),
    winBorder = a(T, 0.30),
    head1 = a(t.head, 0.35), head2 = a(t.head, 0.12), foot = a(t.head, 0.28),
    card1 = a(Sh[1], 0.80), card2 = a(Sh[2], 0.84), cardBorder = a(T, 0.26),
    solid = a(Sh[3], 0.97),
    list = a(Sh[3], 0.86), lh = a(t.lh, 0.60), line = a(T, 0.15),
    stripe = a(T, 0.075), rowHover = a(A, 0.10), rowSel = a(A, 0.30), rowSel2 = a(A, 0.02),
    btn1 = a(T, 0.16), btn2 = a(T, 0.06), btnHover1 = a(T, 0.24), btnHover2 = a(T, 0.10), btnBorder = a(T, 0.28),
    chip = a(Sh[3], 0.50), chipBorder = a(T, 0.25), input = a(Sh[3], 0.62), track = a(T, 0.10),
    sel = a(A, 0.17), selBorder = a(A, 0.45), primary2 = mul(A, 0.80),
    accent = a(A), accent2 = a(t.accent2), tint = a(T),
    text = a(t.text), muted = a(t.muted), tab = a(t.tab), dark = { 0.16, 0.09, 0.02, 1 },
    good = { 0.46, 0.93, 0.80, 1 }, bad = { 1.00, 0.56, 0.53, 1 }, warn = { 1.00, 0.70, 0.35, 1 },
    link = { 0.62, 0.83, 1.00, 1 },
  }
  -- older names, still used here and there
  S.bg, S.panel, S.panel2, S.border = S.win2, S.card1, S.card2, S.cardBorder
  S.btn, S.btnHover, S.btnSel = S.btn1, S.btnHover1, S.sel
  S.headTop, S.headBot = S.head1, S.head2
  return S
end
ns.Skin = buildSkin("gold")

local function hex(c) return string.format("|cff%02x%02x%02x", floor(c[1] * 255), floor(c[2] * 255), floor(c[3] * 255)) end
ns.Hex = hex
ns.C = {}   -- colour codes for text, rebuilt with the theme
local function buildCodes()
  local S = ns.Skin
  ns.C.accent, ns.C.accent2 = hex(S.accent), hex(S.accent2)
  ns.C.good, ns.C.bad, ns.C.warn = hex(S.good), hex(S.bad), hex(S.warn)
  ns.C.muted, ns.C.text, ns.C.link = hex(S.muted), hex(S.text), hex(S.link)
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
  small  = font("GoldOracleFont_Small", 0.60, 0.63, 0.70),
  colh   = font("GoldOracleFont_ColHead", 1, 0.80, 0.35),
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
  local F, S = ns.Fonts, ns.Skin
  F.title:SetFont(deco, size + 3, "")
  F.header:SetFont(deco, size, "")
  F.body:SetFont(body, size, "")
  F.label:SetFont(deco, size - 1, "")
  F.muted:SetFont(body, size - 1, "")
  F.small:SetFont(body, math.max(12, size - 2), "")
  F.colh:SetFont(body, math.max(12, size - 1), "")
  F.big:SetFont(deco, size + 6, "")
  F.button:SetFont(deco, size - 1, "")
  F.btnDis:SetFont(deco, size - 1, "")
  local function col(f, c, k) k = k or 1; f:SetTextColor(c[1] * k, c[2] * k, c[3] * k) end
  col(F.title, S.accent); col(F.label, S.accent); col(F.colh, S.accent)
  col(F.header, S.text); col(F.body, S.text); col(F.big, S.text); col(F.button, S.text)
  col(F.muted, S.muted); col(F.small, S.muted); col(F.btnDis, S.muted, 0.7)
end
ns.ApplyFonts()

-- Row height follows the font size.
function ns.RowH() return floor(((ns.db and ns.db.opts.fontSize) or 14) * 1.9 + 0.5) end

-- Live theme: everything that draws with theme colours registers here and repaints
-- when the theme changes. Weak keys, so hidden-and-forgotten things do not pile up.
local painted = setmetatable({}, { __mode = "k" })
local themeHooks = {}
function ns.Painted(obj) painted[obj] = true; return obj end
function ns.OnTheme(fn) themeHooks[#themeHooks + 1] = fn end

-- Called once saved settings are loaded.
function ns.ApplyStyle()
  ns.Skin = buildSkin(ns.db.opts.theme or "midnight")
  buildCodes()
  ns.ApplyFonts()
end

-- Every open window and list re-renders its text (colour codes come from the theme).
function ns.RefreshAllUI()
  for _, fn in ipairs({ ns.RefreshUI, ns.RefreshOperationsUI, ns.RefreshLedgerUI, ns.RefreshToolsUI,
                        ns.RefreshToday, ns.RefreshMarketUI, ns.RefreshFlipUI, ns.RefreshModulesUI, ns.RefreshEventsUI, ns.RefreshSniperSettings, ns.UpdateChart }) do
    if fn then pcall(fn) end
  end
end

-- Repaint every themed piece. Used after a window opens for the first time: in game, some
-- pieces of a window built while it was hidden kept their first look (square or wrongly
-- coloured corners) until something repainted them.
function ns.RepaintAll(root)
  for obj in pairs(painted) do
    if obj.Paint then
      local ok = not root
      if root then
        local fr = obj.parent or (obj.GetParent and obj) or (obj.t and obj.t.GetParent and obj.t:GetParent())
        local depth = 0
        while fr and depth < 25 do
          if fr == root then ok = true; break end
          fr = fr.GetParent and fr:GetParent() or nil; depth = depth + 1
        end
      end
      if ok then pcall(obj.Paint, obj) end
    end
  end
end

function ns.SetTheme(key)
  if not ns.Themes[key] then return end
  ns.db.opts.theme = key
  ns.ApplyStyle()
  for obj in pairs(painted) do if obj.Paint then pcall(obj.Paint, obj) end end
  for _, fn in ipairs(themeHooks) do pcall(fn) end
  ns.RefreshAllUI()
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

local function color(v) if type(v) == "string" then return ns.Skin[v] or ns.Skin.text end; return v end
ns.Color = color

local function gradient(tex, top, bottom, dir)
  top, bottom = color(top), color(bottom or top)
  tex:SetColorTexture(1, 1, 1, 1)
  local ok = pcall(function()
    if dir == "HORIZONTAL" then
      tex:SetGradient("HORIZONTAL", CreateColor(unpack(top)), CreateColor(unpack(bottom)))
    else
      tex:SetGradient("VERTICAL", CreateColor(unpack(bottom)), CreateColor(unpack(top)))
    end
  end)
  if not ok then tex:SetColorTexture(unpack(top)) end
end
ns.Gradient = gradient

-- Rounded boxes ------------------------------------------------------------------------
-- A box fills its parent frame (optionally inset) with a rounded rectangle:
--   radius, fill = role or { topRole, bottomRole }, border = role, corners = "all"|"top"|"bottom"|"left"|"right"
--   shadow = true: the soft dark corner at the bottom right (windows)
--   layer / sub: draw layer for the fill
-- Colours are theme role names ("card1") or colour tables; roles repaint with the theme.
local CORNER_TC = {
  tl = { 0, 1, 0, 1 }, tr = { 1, 0, 0, 1 }, bl = { 0, 1, 1, 0 }, br = { 1, 0, 1, 0 },
}
local CORNER_SETS = {
  all = { tl = true, tr = true, bl = true, br = true }, none = {},
  top = { tl = true, tr = true }, bottom = { bl = true, br = true },
  left = { tl = true, bl = true }, right = { tr = true, br = true },
}
local function lerp(c1, c2, t)
  return { c1[1] + (c2[1] - c1[1]) * t, c1[2] + (c2[2] - c1[2]) * t, c1[3] + (c2[3] - c1[3]) * t, (c1[4] or 1) + ((c2[4] or 1) - (c1[4] or 1)) * t }
end

function ns.Box(parent, opts)
  opts = opts or {}
  local b = { parent = parent, opts = opts }
  local layer, sub = opts.layer or "BACKGROUND", opts.sub or -8
  local ins = opts.inset or 0
  local round = CORNER_SETS[opts.corners or "all"] or CORNER_SETS.all
  local media = ns.MEDIA
  local function tex(lyr, s) return parent:CreateTexture(nil, lyr or layer, nil, s or sub) end
  b.c = {}
  for k in pairs(CORNER_TC) do
    local t = tex()
    if round[k] and media then t:SetTexture(media .. "Round"); t:SetTexCoord(unpack(CORNER_TC[k])) end
    b.c[k] = t
  end
  b.top, b.mid, b.bot = tex(), tex(), tex()
  if opts.border then
    local bl = opts.borderLayer or "BORDER"
    b.ring, b.lines = {}, {}
    for k in pairs(CORNER_TC) do
      local t = parent:CreateTexture(nil, bl)
      if round[k] and media then t:SetTexture(media .. "Ring"); t:SetTexCoord(unpack(CORNER_TC[k])) else t:Hide() end
      b.ring[k] = t
    end
    for _, k in ipairs({ "t", "b", "l", "r" }) do b.lines[k] = parent:CreateTexture(nil, bl) end
  end
  if opts.shadow and media then
    b.shA, b.shB = tex(nil, sub + 1), tex(nil, sub + 1)
    b.shA:SetTexture(media .. "Shadow"); b.shB:SetTexture(media .. "Shadow")
    b.shC = tex(nil, sub + 1)
    if round.br then b.shC:SetTexture(media .. "Round"); b.shC:SetTexCoord(unpack(CORNER_TC.br)) end
  end

  local function hideAll(self)
    for _, t in pairs(self.c) do t:Hide() end
    self.top:Hide(); self.mid:Hide(); self.bot:Hide()
    if self.ring then for _, t in pairs(self.ring) do t:Hide() end; for _, t in pairs(self.lines) do t:Hide() end end
    if self.shA then self.shA:Hide(); self.shB:Hide(); self.shC:Hide() end
  end
  function b:Paint()
    if self.hidden then hideAll(self); return end
    self.mid:Show()
    if self.ring then for _, t in pairs(self.lines) do t:Show() end end
    if self.shA then self.shA:Show() end
    local W, H = parent:GetWidth() or 0, parent:GetHeight() or 0
    if type(W) ~= "number" or type(H) ~= "number" then return end
    W, H = W - 2 * ins, H - 2 * ins
    if W <= 0 or H <= 0 then return end
    local o = self.opts
    local r = max(1, min(o.radius or 12, floor(H / 2), floor(W / 2)))
    if not media then r = 0 end
    local fill = o.fill or "card1"
    local cTop = color(type(fill) == "table" and type(fill[1]) ~= "number" and fill[1] or fill)
    local cBot = color(type(fill) == "table" and type(fill[1]) ~= "number" and (fill[2] or fill[1]) or fill)
    local function at(y) return lerp(cTop, cBot, H > 0 and y / H or 0) end
    local P = self.parent
    -- corners
    for k, t in pairs(self.c) do
      t:ClearAllPoints(); t:SetSize(max(r, 0.01), max(r, 0.01))
      local isTop = (k == "tl" or k == "tr")
      local cc = isTop and at(r / 2) or at(H - r / 2)
      local pt = (isTop and "TOP" or "BOTTOM") .. ((k == "tl" or k == "bl") and "LEFT" or "RIGHT")
      t:SetPoint(pt, P, pt, ((k == "tl" or k == "bl") and ins or -ins), (isTop and -ins or ins))
      if round[k] and media then t:SetVertexColor(unpack(cc)) else t:SetColorTexture(unpack(cc)) end
      t:SetShown(r > 0)
    end
    self.top:ClearAllPoints(); self.top:SetPoint("TOPLEFT", P, "TOPLEFT", ins + r, -ins); self.top:SetPoint("TOPRIGHT", P, "TOPRIGHT", -ins - r, -ins)
    self.top:SetHeight(max(r, 0.01)); gradient(self.top, cTop, at(r)); self.top:SetShown(r > 0)
    self.bot:ClearAllPoints(); self.bot:SetPoint("BOTTOMLEFT", P, "BOTTOMLEFT", ins + r, ins); self.bot:SetPoint("BOTTOMRIGHT", P, "BOTTOMRIGHT", -ins - r, ins)
    self.bot:SetHeight(max(r, 0.01)); gradient(self.bot, at(H - r), cBot); self.bot:SetShown(r > 0)
    self.mid:ClearAllPoints(); self.mid:SetPoint("TOPLEFT", P, "TOPLEFT", ins, -ins - r); self.mid:SetPoint("BOTTOMRIGHT", P, "BOTTOMRIGHT", -ins, ins + r)
    gradient(self.mid, at(r), at(H - r))
    if self.ring then
      local bc = color(o.border)
      for k, t in pairs(self.ring) do
        t:ClearAllPoints(); t:SetSize(max(r, 0.01), max(r, 0.01))
        local pt = ((k == "tl" or k == "tr") and "TOP" or "BOTTOM") .. ((k == "tl" or k == "bl") and "LEFT" or "RIGHT")
        t:SetPoint(pt, P, pt, ((k == "tl" or k == "bl") and ins or -ins), ((k == "tl" or k == "tr") and -ins or ins))
        t:SetVertexColor(unpack(bc)); t:SetShown(round[k] and media and r > 0 and true or false)
      end
      local L = self.lines
      local function cut(k) return (round[k] and media) and r or 0 end
      L.t:ClearAllPoints(); L.t:SetPoint("TOPLEFT", P, "TOPLEFT", ins + cut("tl"), -ins); L.t:SetPoint("TOPRIGHT", P, "TOPRIGHT", -ins - cut("tr"), -ins); L.t:SetHeight(1)
      L.b:ClearAllPoints(); L.b:SetPoint("BOTTOMLEFT", P, "BOTTOMLEFT", ins + cut("bl"), ins); L.b:SetPoint("BOTTOMRIGHT", P, "BOTTOMRIGHT", -ins - cut("br"), ins); L.b:SetHeight(1)
      L.l:ClearAllPoints(); L.l:SetPoint("TOPLEFT", P, "TOPLEFT", ins, -ins - cut("tl")); L.l:SetPoint("BOTTOMLEFT", P, "BOTTOMLEFT", ins, ins + cut("bl")); L.l:SetWidth(1)
      L.r:ClearAllPoints(); L.r:SetPoint("TOPRIGHT", P, "TOPRIGHT", -ins, -ins - cut("tr")); L.r:SetPoint("BOTTOMRIGHT", P, "BOTTOMRIGHT", -ins, ins + cut("br")); L.r:SetWidth(1)
      for _, t in pairs(L) do t:SetColorTexture(unpack(bc)) end
      if o.noTopLine then L.t:Hide() end
    end
    if self.shA then
      -- soft dark corner, bottom right, fading up-left over ~40% of the diagonal
      local R = min(floor(math.sqrt(W * W + H * H) * 0.4), W, H)
      local rr = r
      local k = (R - rr) / R
      self.shA:ClearAllPoints(); self.shA:SetPoint("BOTTOMRIGHT", P, "BOTTOMRIGHT", -ins - rr, ins); self.shA:SetSize(R - rr, R)
      self.shA:SetTexCoord(0, k, 0, 1)
      self.shB:ClearAllPoints(); self.shB:SetPoint("BOTTOMRIGHT", P, "BOTTOMRIGHT", -ins, ins + rr); self.shB:SetSize(max(rr, 0.01), R - rr)
      self.shB:SetTexCoord(k, 1, 0, k)
      self.shC:ClearAllPoints(); self.shC:SetPoint("BOTTOMRIGHT", P, "BOTTOMRIGHT", -ins, ins); self.shC:SetSize(max(rr, 0.01), max(rr, 0.01))
      if round.br then self.shC:SetVertexColor(0, 0, 0, 0.56) else self.shC:SetColorTexture(0, 0, 0, 0.56) end
      self.shB:SetShown(rr > 0); self.shC:SetShown(rr > 0)
    end
  end
  function b:SetFill(f) self.opts.fill = f; self:Paint() end
  function b:SetBorder(c) self.opts.border = c; self:Paint() end
  function b:SetShown(on)
    self.hidden = not on
    self:Paint()
  end
  if parent.HookScript then parent:HookScript("OnSizeChanged", function() b:Paint() end) end
  ns.Painted(b)
  b:Paint()
  return b
end

-- A small round dot (tile markers, legend keys, class colours).
function ns.Dot(parent, size, role, layer)
  local t = parent:CreateTexture(nil, layer or "ARTWORK")
  t:SetSize(size or 8, size or 8)
  local obj = { t = t, role = role }
  function obj:Paint()
    local c = color(self.role)
    if ns.MEDIA then self.t:SetTexture(ns.MEDIA .. "Circle"); self.t:SetVertexColor(unpack(c)) else self.t:SetColorTexture(unpack(c)) end
  end
  function obj:SetRole(r) self.role = r; self:Paint() end
  ns.Painted(obj); obj:Paint()
  t.dot = obj
  return t
end

-- Item / spell icon with soft rounded corners and an optional quality-coloured ring.
function ns.Icon(parent, size)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(size, size)
  f.ringBox = ns.Box(f, { radius = floor(size * 0.24), fill = { 0, 0, 0, 0.35 }, border = { 0.62, 0.62, 0.62, 0.9 }, layer = "BACKGROUND" })
  f.tex = f:CreateTexture(nil, "ARTWORK")
  f.tex:SetPoint("TOPLEFT", 1, -1); f.tex:SetPoint("BOTTOMRIGHT", -1, 1)
  f.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  if ns.MEDIA and f.CreateMaskTexture then
    local ok = pcall(function()
      local m = f:CreateMaskTexture()
      m:SetTexture(ns.MEDIA .. "IconMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
      m:SetAllPoints(f.tex)
      f.tex:AddMaskTexture(m)
    end)
    if not ok then f.tex:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
  end
  function f:SetIcon(tex) self.tex:SetTexture(tex); self.tex:SetShown(tex ~= nil) end
  -- quality: item quality number (0..5) or nil for a neutral ring
  function f:SetQuality(q)
    local c = { 0.62, 0.62, 0.62, 0.9 }
    if q and ITEM_QUALITY_COLORS and ITEM_QUALITY_COLORS[q] then
      local qc = ITEM_QUALITY_COLORS[q]; c = { qc.r, qc.g, qc.b, 0.95 }
    end
    self.ringBox:SetBorder(c)
  end
  return f
end

function ns.ItemIcon(id)
  if not id then return nil end
  if C_Item and C_Item.GetItemIconByID then
    local ok, icon = pcall(C_Item.GetItemIconByID, id)
    if ok and icon then return icon end
  end
  if GetItemIcon then return GetItemIcon(id) end
  return "Interface\\Icons\\INV_Misc_QuestionMark"
end

function ns.ItemQuality(id)
  if not id then return nil end
  local getQ = C_Item and C_Item.GetItemQualityByID
  if getQ then local ok, q = pcall(getQ, id); if ok and q then return q end end
  local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if getInfo then local ok, _, _, q = pcall(getInfo, id); if ok then return q end end
end

function ns.ItemLink(id)
  local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  local ok, _, link = pcall(getInfo, id)
  return ok and link or nil
end

-- Small inline pictures for text (WoW's fonts lack symbols like a star or a check mark).
-- kind: "dot", "down", "up"; role: theme colour. Without the images: plain characters.
function ns.Glyph(kind, role, size)
  size = size or 10
  if not ns.MEDIA then return ({ dot = "*", down = "v", up = "^" })[kind] or "" end
  local c = color(role or "accent")
  local r, g, b = floor(c[1] * 255), floor(c[2] * 255), floor(c[3] * 255)
  local file = kind == "dot" and "Circle" or "Arrow"
  local tc = kind == "up" and "0:64:64:0" or "0:64:0:64"
  return string.format("|T%s%s:%d:%d:0:0:64:64:%s:%d:%d:%d|t", ns.MEDIA, file, size, size, tc, r, g, b)
end

-- Simple tooltip helper for any frame.
function ns.SetTip(frame, title, text)
  frame.tipTitle, frame.tipText = title, text
end
local function showTip(self)
  if not self.tipTitle then return end
  GameTooltip:SetOwner(self, "ANCHOR_TOP")
  local A = ns.Skin.accent
  GameTooltip:AddLine(self.tipTitle, A[1], A[2], A[3])
  if self.tipText then GameTooltip:AddLine(self.tipText, 0.9, 0.9, 0.9, true) end
  GameTooltip:Show()
end
ns.ShowTip = showTip

-- Buttons -------------------------------------------------------------------------------
-- kind: nil (normal), "primary" (filled accent), "tab" (header tab), "chip" (pill filter),
--       "flat" (no fill until hover/selected; used inside segmented switches)
function ns.Button(parent, text, w, h, kind, tipTitle, tipText)
  local b = CreateFrame("Button", nil, parent)
  b:SetSize(w or 100, h or 28)
  b:SetNormalFontObject("GoldOracleFont_Button")
  b:SetHighlightFontObject("GoldOracleFont_Button")
  b:SetDisabledFontObject("GoldOracleFont_ButtonDisabled")
  b:SetText(text or "")
  b.kind, b.selected, b.badge, b.hover = kind, false, false, false
  local radius = (kind == "chip" or kind == "flat") and 50 or (kind == "tab" and 12 or 10)
  b.box = ns.Box(b, { radius = radius, fill = "btn1", border = "btnBorder" })
  -- count badge (chips: "Buy 5")
  function b:SetCount(n)
    if not self.badge then
      self.badge = CreateFrame("Frame", nil, self)
      self.badge:SetSize(18, 16)
      self.badge.box = ns.Box(self.badge, { radius = 8, fill = "muted" })
      self.badge.text = self.badge:CreateFontString(nil, "OVERLAY", "GoldOracleFont_Small")
      self.badge.text:SetPoint("CENTER", 0, 0)
    end
    if n and n ~= "" and n ~= 0 then
      self.badge.text:SetText(tostring(n))
      self.badge:SetHeight(max(16, ns.db.opts.fontSize or 14))
      self.badge:SetWidth(max(18, self.badge.text:GetStringWidth() + 10))
      self.badge:Show()
    else
      self.badge:Hide()
    end
    self:Layout()
    self:Paint()
  end
  function b:Layout()
    local fs = self:GetFontString()
    if not fs then return end
    fs:ClearAllPoints()
    if self.badge and self.badge:IsShown() then
      local tw, bw = fs:GetStringWidth() or 0, self.badge:GetWidth()
      local total = tw + 10 + bw
      fs:SetPoint("LEFT", self, "CENTER", -total / 2, 0)
      self.badge:ClearAllPoints(); self.badge:SetPoint("LEFT", fs, "RIGHT", 10, 0)
    else
      fs:SetPoint("CENTER", 0, 0)
    end
  end
  -- width to fit the text (chips/tabs)
  function b:FitWidth(pad)
    local fs = self:GetFontString()
    local w2 = (fs and fs:GetStringWidth() or 40) + (pad or 26)
    if self.badge and self.badge:IsShown() then w2 = w2 + self.badge:GetWidth() + 10 end
    self:SetWidth(w2); self:Layout()
    return w2
  end

  function b:Paint()
    local S = ns.Skin
    local k, bx = self.kind, self.box
    local fs = self:GetFontString()
    local textC = S.text
    if k == "primary" and not self:IsEnabled() then
      bx.opts.fill = { "btn1", "btn2" }; bx.opts.border = "btnBorder"
    elseif k == "primary" then
      bx.opts.fill = { self.hover and S.accent or { S.accent[1] * 0.96, S.accent[2] * 0.96, S.accent[3] * 0.96, 1 }, S.primary2 }
      bx.opts.border = S.accent
      textC = S.dark
    elseif self.selected then
      bx.opts.fill, bx.opts.border = "sel", (k == "flat") and { 0, 0, 0, 0 } or "selBorder"
      textC = S.accent
    elseif k == "tab" or k == "flat" then
      bx.opts.fill = self.hover and { S.tint[1], S.tint[2], S.tint[3], 0.07 } or { 0, 0, 0, 0 }
      bx.opts.border = { 0, 0, 0, 0 }
      textC = k == "tab" and S.tab or S.text
    elseif k == "chip" then
      bx.opts.fill = self.hover and { S.tint[1], S.tint[2], S.tint[3], 0.10 } or "chip"
      bx.opts.border = "chipBorder"
      textC = S.tab
    else
      bx.opts.fill = self.hover and { "btnHover1", "btnHover2" } or { "btn1", "btn2" }
      bx.opts.border = "btnBorder"
    end
    bx:Paint()
    if fs then
      if self:IsEnabled() then fs:SetTextColor(textC[1], textC[2], textC[3]) else fs:SetTextColor(S.muted[1] * 0.7, S.muted[2] * 0.7, S.muted[3] * 0.7) end
    end
    if self.badge then
      self.badge.box:SetFill(self.selected and "accent" or "muted")
      self.badge.text:SetTextColor(S.dark[1], S.dark[2], S.dark[3])
    end
  end
  b:SetScript("OnEnter", function(self) if self:IsEnabled() then self.hover = true; self:Paint() end; showTip(self) end)
  b:SetScript("OnLeave", function(self) self.hover = false; self:Paint(); GameTooltip:Hide() end)
  b:SetScript("OnMouseDown", function(self) if self:IsEnabled() then self:SetAlpha(0.85) end end)
  b:SetScript("OnMouseUp", function(self) self:SetAlpha(1) end)
  b:HookScript("OnEnable", function(self) self:Paint() end)
  b:HookScript("OnDisable", function(self) self:Paint() end)
  b.LockHighlight = function(self) self.selected = true; self:Paint() end
  b.UnlockHighlight = function(self) self.selected = false; self:Paint() end
  b.SetSelected = function(self, on) self.selected = on and true or false; self:Paint() end
  local setEnabled = b.SetEnabled
  b.SetEnabled = function(self, on) setEnabled(self, on); self:Paint() end
  local setText = b.SetText
  b.SetText = function(self, t) setText(self, t); self:Layout() end
  if tipTitle then ns.SetTip(b, tipTitle, tipText) end
  ns.Painted(b)
  b:Paint(); b:Layout()
  return b
end

-- Segmented switch: a pill holding several flat buttons, one selected.
-- items = { { key = "7", label = "7d" }, ... }; onPick(key)
function ns.Seg(parent, items, onPick, opts)
  opts = opts or {}
  local f = CreateFrame("Frame", nil, parent)
  local h = opts.h or 30
  f:SetHeight(h)
  f.box = ns.Box(f, { radius = 50, fill = "input", border = "chipBorder" })
  f.btns, f.order = {}, {}
  local x = 3
  for _, it in ipairs(items) do
    local b = ns.Button(f, it.label, 40, h - 6, "flat", it.tip and it.label, it.tip)
    b:SetPoint("LEFT", x, 0)
    local w = opts.w or b:FitWidth(opts.pad or 24)
    b:SetWidth(w)
    b:SetScript("OnClick", function() f:Select(it.key); if onPick then onPick(it.key) end end)
    f.btns[it.key] = b; f.order[#f.order + 1] = it.key
    x = x + w + 2
  end
  f:SetWidth(x + 1)
  function f:Relayout()
    local xx = 3
    for _, k in ipairs(self.order) do
      local b = self.btns[k]
      if b:IsShown() then
        b:ClearAllPoints(); b:SetPoint("LEFT", xx, 0)
        if not opts.w then b:FitWidth(opts.pad or 24) end
        xx = xx + b:GetWidth() + 2
      end
    end
    self:SetWidth(xx + 1)
  end
  function f:Select(key) self.value = key; for k, b in pairs(self.btns) do b:SetSelected(k == key) end end
  function f:SetCount(key, n) local b = self.btns[key]; if b then b:SetCount(n); self:Relayout() end end
  function f:SetLabel(key, text) local b = self.btns[key]; if b then b:SetText(text); self:Relayout() end end
  return f
end

-- On/off switch. onChange(on)
function ns.Toggle(parent, onChange)
  local f = CreateFrame("Button", nil, parent)
  f:SetSize(36, 20)
  f.box = ns.Box(f, { radius = 10, fill = "track", border = "chipBorder" })
  f.knob = CreateFrame("Frame", nil, f)
  f.knob:SetSize(14, 14)
  f.knobDot = ns.Dot(f.knob, 14, "muted")
  f.knobDot:SetPoint("CENTER")
  function f:Paint()
    local S = ns.Skin
    self.box.opts.fill = self.on and "accent" or "track"
    self.box.opts.border = self.on and "accent" or "chipBorder"
    self.box:Paint()
    self.knobDot.dot:SetRole(self.on and S.dark or { S.text[1], S.text[2], S.text[3], 0.85 })
    self.knob:ClearAllPoints(); self.knob:SetPoint("LEFT", self.on and 19 or 3, 0)
  end
  function f:SetChecked(on) self.on = on and true or false; self:Paint() end
  function f:GetChecked() return self.on end
  f:SetScript("OnClick", function(self) self:SetChecked(not self.on); if onChange then onChange(self.on) end end)
  ns.Painted(f)
  f:SetChecked(false)
  return f
end

-- Font string helper
function ns.Text(parent, fontObj, layer)
  return parent:CreateFontString(nil, layer or "OVERLAY", fontObj or "GoldOracleFont_Body")
end

-- A card: dark rounded panel with a soft border.
function ns.Panel(parent, opts)
  local p = CreateFrame("Frame", nil, parent)
  opts = opts or {}
  p.box = ns.Box(p, { radius = opts.radius or 14, fill = opts.fill or { "card1", "card2" }, border = opts.border or "cardBorder" })
  return p
end

-- Edit box styled to match.
function ns.EditBox(parent, w, h)
  local e = CreateFrame("EditBox", nil, parent)
  e:SetSize(w or 120, h or 28)
  e.box = ns.Box(e, { radius = 9, fill = "input", border = "btnBorder" })
  e:SetFontObject("GoldOracleFont_Body")
  e:SetTextInsets(9, 9, 0, 0)
  e:SetAutoFocus(false)
  e:SetScript("OnEscapePressed", e.ClearFocus)
  e:SetScript("OnEnterPressed", e.ClearFocus)
  e:HookScript("OnEditFocusGained", function(self) self.box:SetBorder("accent") end)
  e:HookScript("OnEditFocusLost", function(self) self.box:SetBorder("btnBorder") end)
  return e
end

-- Section title with a small accent bar.
function ns.Section(parent, text, x, y)
  local bar = parent:CreateTexture(nil, "ARTWORK")
  bar:SetSize(3, 14); bar:SetPoint("TOPLEFT", x, y - 3)
  local fs = ns.Text(parent, "GoldOracleFont_Label")
  fs:SetPoint("TOPLEFT", x + 10, y); fs:SetText(text)
  local obj = { Paint = function() bar:SetColorTexture(unpack(ns.Skin.accent)) end }
  ns.Painted(obj); obj.Paint()
  fs.bar = bar; fs.paintObj = obj
  return fs
end

-- A window owns its empty space as well as its controls.
function ns.CaptureWindowClicks(f)
  f:EnableMouse(true)
  if f.SetPropagateMouseClicks then f:SetPropagateMouseClicks(false) end
end

-- Right-click menu ------------------------------------------------------------------------
-- entries: { { text = "...", func = fn, disabled = bool, icon = "x" }, { sep = true }, ... }
local menu
function ns.Menu(entries, title)
  if not menu then
    menu = CreateFrame("Frame", "GoldOracleMenu", UIParent)
    menu:SetFrameStrata("TOOLTIP")
    menu.box = ns.Box(menu, { radius = 14, fill = "solid", border = "selBorder" })
    menu.btns, menu.seps = {}, {}
    menu.title = ns.Text(menu, "GoldOracleFont_Label")
    menu.title:SetPoint("TOPLEFT", 14, -10)
    ns.CaptureWindowClicks(menu)
    menu:SetScript("OnUpdate", function(self, el)
      self.t = (self.t or 0) + el
      if self:IsMouseOver() then self.t = 0 elseif self.t > 1.2 then self:Hide() end
    end)
    tinsert(UISpecialFrames, "GoldOracleMenu")
  end
  local rh = ns.RowH() - 2
  local y = title and -32 or -6
  menu.title:SetText(title or "")
  local width = 190
  local bi, si = 0, 0
  for _, e in ipairs(entries) do
    if e.sep then
      si = si + 1
      local s = menu.seps[si]
      if not s then s = menu:CreateTexture(nil, "ARTWORK"); menu.seps[si] = s end
      s:ClearAllPoints(); s:SetPoint("TOPLEFT", 10, y - 4); s:SetPoint("TOPRIGHT", -10, y - 4); s:SetHeight(1)
      s:SetColorTexture(unpack(ns.Skin.line)); s:Show()
      y = y - 9
    else
      bi = bi + 1
      local b = menu.btns[bi]
      if not b then
        b = CreateFrame("Button", nil, menu)
        b.hl = ns.Box(b, { radius = 8, fill = "sel" }); b.hl:SetShown(false)
        b.text = ns.Text(b); b.text:SetPoint("LEFT", 10, 0)
        b.icon = ns.Text(b, "GoldOracleFont_Muted"); b.icon:SetPoint("RIGHT", -10, 0)
        b:SetScript("OnEnter", function(self)
          self.hl:SetShown(true)
          if not self.disabled then local A = ns.Skin.accent; self.text:SetTextColor(A[1], A[2], A[3]) end
        end)
        b:SetScript("OnLeave", function(self) self.hl:SetShown(false); self:ResetColor() end)
        menu.btns[bi] = b
      end
      b.disabled = e.disabled
      b.ResetColor = function(self)
        local c = self.disabled and ns.Skin.muted or ns.Skin.text
        self.text:SetTextColor(c[1], c[2], c[3])
      end
      b:ClearAllPoints(); b:SetPoint("TOPLEFT", 6, y); b:SetPoint("TOPRIGHT", -6, y); b:SetHeight(rh)
      b.text:SetText(e.text); b.icon:SetText(e.icon or "")
      b:ResetColor()
      -- run the action first (it may be a protected call), then close the menu
      b:SetScript("OnClick", function() if not e.disabled and e.func then e.func() end; menu:Hide() end)
      width = max(width, b.text:GetStringWidth() + (e.icon and (b.icon:GetStringWidth() + 46) or 34))
      b:Show()
      y = y - rh
    end
  end
  for i = bi + 1, #menu.btns do menu.btns[i]:Hide() end
  for i = si + 1, #menu.seps do menu.seps[i]:Hide() end
  if title then width = max(width, menu.title:GetStringWidth() + 30) end
  menu:SetSize(width, -y + 8)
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
-- A cell value can also be a table { bar = 0..1, color = role } to draw a small bar.
function ns.RowList(parent, x, y, width, opts)
  local L = { items = {}, offset = 0, opts = opts, parent = parent }
  local rh = ns.RowH()
  L.rowH = rh
  local hasHeader = opts.header ~= false
  local hh = hasHeader and floor(rh * 0.95) or 0
  local top
  local f = CreateFrame("Frame", nil, parent)
  f:SetPoint("TOPLEFT", x, y); f:SetSize(width, hh + opts.rows * rh + 4)
  f:EnableMouseWheel(true)
  L.frame = f
  f.box = ns.Box(f, { radius = 14, fill = "list", border = "cardBorder" })

  -- header
  local colX = {}
  local iconW = opts.icon and (rh + 8) or 0
  local cx = opts.icon and (iconW + 6) or 12
  for i, c in ipairs(opts.cols) do colX[i] = cx; cx = cx + c.w + 8 end
  L.headers = {}
  if hasHeader then
    local hf = CreateFrame("Frame", nil, f)
    hf:SetPoint("TOPLEFT"); hf:SetPoint("TOPRIGHT"); hf:SetHeight(hh)
    hf.box = ns.Box(hf, { radius = 14, corners = "top", fill = "lh", sub = -6 })
    local line = f:CreateTexture(nil, "ARTWORK")
    line:SetPoint("TOPLEFT", 1, -hh); line:SetPoint("TOPRIGHT", -1, -hh); line:SetHeight(1)
    local lo = { Paint = function() line:SetColorTexture(unpack(ns.Skin.line)) end }; ns.Painted(lo); lo.Paint()
    for i, c in ipairs(opts.cols) do
      local h = CreateFrame("Button", nil, f)
      local lead = (i == 1 and opts.icon) and (iconW + 6) or 0
      h:SetPoint("TOPLEFT", colX[i] - lead, 0)
      h:SetSize(c.w + lead, hh)
      h.text = ns.Text(h, "GoldOracleFont_ColHead")
      h.text:SetPoint("LEFT", lead + (c.padL or 0), 0); h.text:SetWidth(c.w - (c.padL or 0) + ((c.justify or "LEFT") == "LEFT" and 6 or 0))   -- left headers may use the gap
      h.text:SetJustifyH(c.justify or "LEFT"); h.text:SetText(string.upper(c.label or "")); h.text:SetWordWrap(false)
      if c.sort and opts.onSort then
        h:SetScript("OnClick", function() opts.onSort(c.key) end)
        h:SetScript("OnEnter", function(self) self.text:SetAlpha(0.7) end)
        h:SetScript("OnLeave", function(self) self.text:SetAlpha(1) end)
      end
      L.headers[c.key] = h
    end
    top = -hh - 1
  else
    top = -2
  end

  -- rows (made on demand, so the list can grow: L:SetRows)
  L.rows = {}
  local function makeRow(r)
    local row = CreateFrame("Button", nil, f)
    row:SetPoint("TOPLEFT", 1, top - (r - 1) * rh); row:SetSize(width - 10, rh)
    row:RegisterForClicks("LeftButtonUp", "RightButtonUp")
    row.st = row:CreateTexture(nil, "BACKGROUND"); row.st:SetAllPoints()
    row.sel = row:CreateTexture(nil, "BACKGROUND", nil, 1); row.sel:SetAllPoints(); row.sel:Hide()
    row.hov = row:CreateTexture(nil, "BACKGROUND", nil, 2); row.hov:SetAllPoints(); row.hov:Hide()
    row.barF = CreateFrame("Frame", nil, row); row.barF:SetPoint("LEFT", 3, 0); row.barF:SetSize(3, rh - 12)
    row.barF.box = ns.Box(row.barF, { radius = 2, fill = "accent" }); row.barF:Hide()
    row.bar = row.barF
    function row:Paint()
      local S = ns.Skin
      if r % 2 == 1 then self.st:SetColorTexture(unpack(S.stripe)) else self.st:SetColorTexture(0, 0, 0, 0) end
      gradient(self.sel, S.rowSel, S.rowSel2, "HORIZONTAL")
      self.hov:SetColorTexture(unpack(S.rowHover))
    end
    ns.Painted(row); row:Paint()
    row.icon, row.iconF = false, false
    if opts.icon then
      row.iconF = ns.Icon(row, rh - 6)
      row.iconF:SetPoint("LEFT", 10, 0)
      row.icon = row.iconF.tex
    end
    row.cells, row.bars, row.badges, row.divs = {}, {}, {}, {}
    for i, c in ipairs(opts.cols) do
      local fs = ns.Text(row, c.font or "GoldOracleFont_Body")
      fs:SetPoint("LEFT", colX[i] - 1 + (c.padL or 0), 0); fs:SetWidth(c.w - (c.padL or 0)); fs:SetJustifyH(c.justify or "LEFT"); fs:SetWordWrap(false)
      row.cells[c.key] = fs
    end
    row:SetScript("OnEnter", function(self)
      self.hov:Show()
      local it = self.item
      if not it then return end
      GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
      local shown = false
      if it.itemID then shown = pcall(GameTooltip.SetItemByID, GameTooltip, it.itemID) end
      if not shown then local A = ns.Skin.accent; GameTooltip:AddLine(it.title or "", A[1], A[2], A[3]) end
      if opts.tip then opts.tip(it, GameTooltip) end
      local hints = {}
      if opts.onShift then hints[#hints + 1] = opts.shiftHint or "Shift-click: more"
      elseif it.itemID then hints[#hints + 1] = "Shift-click: link in chat" end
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
      if IsShiftKeyDown and IsShiftKeyDown() and opts.onShift then
        L.selected = it.key; L:Refresh(); opts.onShift(it)
        return
      end
      if IsAltKeyDown and IsAltKeyDown() and it.itemID and ns.MarketFind then   -- Alt: the Market tab
        ns.MarketFind(it.itemID)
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

  -- small horizontal bars inside a cell ({ bar = 0..1 })
  local function cellBar(row, key, i)
    local b = row.bars[key]
    if not b then
      b = CreateFrame("Frame", nil, row)
      b:SetSize(min(70, opts.cols[i].w - 10), 6)
      b:SetPoint("LEFT", colX[i] - 1 + (opts.cols[i].padL or 0), 0)
      b.track = ns.Box(b, { radius = 3, fill = "track" })
      b.fillF = CreateFrame("Frame", nil, b); b.fillF:SetPoint("LEFT"); b.fillF:SetHeight(6)
      b.fill = ns.Box(b.fillF, { radius = 3, fill = { "accent", "accent" } })
      row.bars[key] = b
    end
    return b
  end

  -- badge pill inside a cell ({ badge = "BUY", color = "good" })
  local function cellBadge(row, key, i)
    row.badges = row.badges or {}
    local b = row.badges[key]
    if not b then
      b = CreateFrame("Frame", nil, row); b:SetSize(50, 19)
      b:SetPoint("LEFT", colX[i] - 1 + (opts.cols[i].padL or 0), 0)
      b.box = ns.Box(b, { radius = 10, fill = "sel", border = "selBorder" })
      b.text = ns.Text(b, "GoldOracleFont_Small"); b.text:SetPoint("CENTER", 0, 0)
      row.badges[key] = b
    end
    return b
  end
  -- signed change: text plus a small bar growing left (down) or right (up) from the middle
  local function cellDiv(row, key, i)
    row.divs = row.divs or {}
    local d = row.divs[key]
    if not d then
      d = CreateFrame("Frame", nil, row); d:SetSize(54, 6)
      d:SetPoint("LEFT", colX[i] - 1 + (opts.cols[i].padL or 0) + (opts.cols[i].textW or 46) + 6, 0)
      d.track = ns.Box(d, { radius = 3, fill = "track" })
      d.fillF = CreateFrame("Frame", nil, d); d.fillF:SetHeight(6)
      d.fill = ns.Box(d.fillF, { radius = 3, fill = "good" })
      d.mid = d:CreateTexture(nil, "OVERLAY"); d.mid:SetSize(1, 10); d.mid:SetPoint("CENTER")
      row.divs[key] = d
    end
    return d
  end

  -- scrollbar
  local trackF = CreateFrame("Frame", nil, f)
  trackF:SetPoint("TOPRIGHT", -3, top - 2); trackF:SetPoint("BOTTOMRIGHT", -3, 4); trackF:SetWidth(4)
  trackF.box = ns.Box(trackF, { radius = 2, fill = "track" })
  local thumb = CreateFrame("Frame", nil, f)
  thumb:SetWidth(4); thumb.box = ns.Box(thumb, { radius = 2, fill = "accent" })
  L.track, L.thumb, L.listTop = trackF, thumb, top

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
        for i, c in ipairs(opts.cols) do
          local v = it.cols[c.key]
          local bdg = row.badges and row.badges[c.key]
          local dv = row.divs and row.divs[c.key]
          if bdg then bdg:Hide() end
          if dv then dv:Hide() end
          if type(v) == "table" and v.badge then
            row.cells[c.key]:SetText("")
            local b = cellBadge(row, c.key, i)
            local cc = color(v.color or "muted")
            b.text:SetText(v.badge); b.text:SetTextColor(cc[1], cc[2], cc[3])
            b.box.opts.fill = { cc[1], cc[2], cc[3], 0.15 }; b.box.opts.border = { cc[1], cc[2], cc[3], 0.55 }
            local bw = min(c.w, max(40, (b.text:GetStringWidth() or 30) + 18))
            b.text:SetWidth(bw - 14); b.text:SetWordWrap(false)
            b:SetWidth(bw); b.box:Paint(); b:Show()
            if row.bars[c.key] then row.bars[c.key]:Hide() end
          elseif type(v) == "table" and v.div then
            row.cells[c.key]:SetText(v.text or "")
            local d = cellDiv(row, c.key, i)
            local amt = max(-1, min(1, v.div))
            local half = d:GetWidth() / 2
            d.fillF:ClearAllPoints()
            if amt >= 0 then d.fillF:SetPoint("LEFT", d, "CENTER", 0, 0) else d.fillF:SetPoint("RIGHT", d, "CENTER", 0, 0) end
            d.fillF:SetWidth(max(1, half * abs(amt)))
            d.fill:SetFill(amt >= 0 and "good" or "bad")
            local mc = ns.Skin.tint; d.mid:SetColorTexture(mc[1], mc[2], mc[3], 0.4)
            d:Show()
            if row.bars[c.key] then row.bars[c.key]:Hide() end
          elseif type(v) == "table" and v.bar then
            row.cells[c.key]:SetText("")
            local b = cellBar(row, c.key, i)
            b.fillF:SetWidth(max(1, b:GetWidth() * min(1, max(0, v.bar))))
            b.fill.opts.fill = v.color and { v.color, v.color2 or v.color } or { "accent", "text" }
            b.fill:Paint(); b:Show()
          else
            row.cells[c.key]:SetText(v or "")
            if row.bars[c.key] then row.bars[c.key]:Hide() end
          end
        end
        if row.iconF then
          local tex = it.icon or (it.itemID and ns.ItemIcon(it.itemID))
          row.iconF:SetIcon(tex); row.iconF:SetShown(tex ~= nil)
          row.iconF:SetQuality(it.itemID and ns.ItemQuality(it.itemID) or nil)
        end
        local sel = it.picked or (self.selected ~= nil and it.key == self.selected)   -- picked: several at once
        row.sel:SetShown(sel); row.bar:SetShown(sel)
        row:Show()
      elseif r == 1 and self.empty and r <= opts.rows then
        for _, c in ipairs(opts.cols) do row.cells[c.key]:SetText("") end
        for _, b in pairs(row.bars) do b:Hide() end
        for _, b in pairs(row.badges or {}) do b:Hide() end
        for _, b in pairs(row.divs or {}) do b:Hide() end
        row.cells[opts.cols[1].key]:SetWidth(width - 40)
        row.cells[opts.cols[1].key]:SetText(ns.C.muted .. self.empty .. "|r")
        if row.iconF then row.iconF:Hide() end
        row.sel:Hide(); row.bar:Hide()
        row:Show()
      else
        row:Hide()
      end
      if it and row.cells[opts.cols[1].key]:GetWidth() ~= opts.cols[1].w then row.cells[opts.cols[1].key]:SetWidth(opts.cols[1].w) end
    end
    local n = #self.items
    if n > opts.rows then
      local h = (opts.rows * rh) - 6
      local th = max(18, h * opts.rows / n)
      local pos = (h - th) * self.offset / (n - opts.rows)
      self.thumb:ClearAllPoints(); self.thumb:SetPoint("TOPRIGHT", self.frame, "TOPRIGHT", -3, self.listTop - 2 - pos)
      self.thumb:SetHeight(th); self.thumb:Show(); self.track:Show()
    else
      self.thumb:Hide(); self.track:Hide()
    end
  end

  function L:SetSortMark(key, desc)
    for k, h in pairs(self.headers) do
      local c
      for _, cc in ipairs(opts.cols) do if cc.key == k then c = cc end end
      if c then h.text:SetText(string.upper(c.label or "") .. (k == key and (" " .. ns.Glyph(desc and "down" or "up", "accent", 10)) or "")) end
    end
  end

  function L:GetSelected()
    for _, it in ipairs(self.items) do if it.key == self.selected then return it end end
  end

  function L:Height() return hh + opts.rows * rh + 4 end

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
-- A card with a coloured dot, a small label, a big value and a line under it.
-- t.label, t.value, t.sub are font strings; t:SetSpark(values) draws a tiny trend line.
function ns.Tile(parent, x, y, w, label, colorKey, h)
  local t = CreateFrame("Button", nil, parent)
  h = h or floor(ns.RowH() * 2.8)
  t:SetSize(w, h); t:SetPoint("TOPLEFT", x, y)
  t.box = ns.Box(t, { radius = 14, fill = { "card1", "card2" }, border = "cardBorder" })
  local tint = colorKey or "accent"
  local function paintTile()
    local c = color(tint)
    local rich = ns.Skin.key == "midnight"
    t.box.opts.fill = rich and { lerp(ns.Skin.card1, c, .20), ns.Skin.card2 } or { "card1", "card2" }
    t.box.opts.border = rich and a(c, .48) or "cardBorder"
    t.box:Paint()
  end
  ns.OnTheme(paintTile); paintTile()
  t.spark = false
  t.dot = ns.Dot(t, 8, colorKey or "accent")
  t.dot:SetPoint("TOPLEFT", 13, -12)
  t.label = ns.Text(t, "GoldOracleFont_Small")
  t.label:SetPoint("TOPLEFT", 28, -8); t.label:SetPoint("TOPRIGHT", -10, -8); t.label:SetHeight(16)
  t.label:SetText(string.upper(label or "")); t.label:SetJustifyH("LEFT"); t.label:SetWordWrap(false)
  t.value = ns.Text(t, "GoldOracleFont_Big")
  t.value:SetPoint("TOPLEFT", 13, -25); t.value:SetPoint("TOPRIGHT", -10, -25)
  t.value:SetJustifyH("LEFT"); t.value:SetWordWrap(false)
  t.sub = ns.Text(t, "GoldOracleFont_Muted")
  t.sub:SetPoint("BOTTOMLEFT", 13, 8); t.sub:SetPoint("BOTTOMRIGHT", -10, 8)
  t.sub:SetJustifyH("LEFT"); t.sub:SetWordWrap(false)
  function t:SetLabel(s) self.label:SetText(string.upper(s or "")) end
  function t:SetDot(role) tint = role; self.dot.dot:SetRole(role); paintTile() end
  -- tiny trend line in the top right corner
  function t:SetSpark(vals, role)
    if not self.spark then self.spark = {} end
    for _, l in ipairs(self.spark) do l:Hide() end
    local lo, hi = math.huge, -math.huge
    for _, v in ipairs(vals or {}) do lo = min(lo, v); hi = max(hi, v) end
    -- nothing to show (no data, or a flat line): no little graph at all
    if not vals or #vals < 2 or hi - lo < 1e-9 then
      self.value:SetPoint("TOPRIGHT", -12, -25)
      return
    end
    -- under the label (it used to sit on top of long labels), to the right of the value
    local W2, H2, n, TOP = 56, 20, #vals, -30
    for i = 2, n do
      local l = self.spark[i - 1]
      if not l then
        l = self:CreateLine(nil, "ARTWORK"); l:SetThickness(2); self.spark[i - 1] = l
      end
      local c = color(role or "accent")
      l:SetColorTexture(c[1], c[2], c[3], 1)
      local x1, x2 = (i - 2) / (n - 1) * W2, (i - 1) / (n - 1) * W2
      local y1, y2 = (vals[i - 1] - lo) / (hi - lo) * H2, (vals[i] - lo) / (hi - lo) * H2
      l:SetStartPoint("TOPRIGHT", self, -12 - W2 + x1, TOP - H2 + y1)
      l:SetEndPoint("TOPRIGHT", self, -12 - W2 + x2, TOP - H2 + y2)
      l:Show()
    end
    self.value:SetPoint("TOPRIGHT", -12 - W2 - 6, -25)
  end
  t:SetScript("OnEnter", function(self) self.box:SetBorder("selBorder"); showTip(self) end)
  t:SetScript("OnLeave", function(self) paintTile(); GameTooltip:Hide() end)
  t.h = h
  return t
end

-- Badge row: a coloured pill and a line of text (the reasons under a forecast, deal notes).
-- A small window with the whole of a long text, next to the row you're hovering.
local popup
function ns.HideTextPopup() if popup then popup:Hide() end end

-- where = "above": over the anchor (for the footer); otherwise beside it.
function ns.TextPopup(anchor, title, text, where)
  if not popup then
    popup = CreateFrame("Frame", "GoldOracleTextPopup", UIParent)
    popup:SetFrameStrata("TOOLTIP"); popup:SetClampedToScreen(true); ns.CaptureWindowClicks(popup)
    popup.box = ns.Box(popup, { radius = 12, fill = { "card1", "card2" }, border = "accent", shadow = true })
    popup.title = ns.Text(popup, "GoldOracleFont_Label"); popup.title:SetPoint("TOPLEFT", 14, -12); popup.title:SetPoint("TOPRIGHT", -14, -12)
    popup.title:SetJustifyH("LEFT")
    popup.body = ns.Text(popup, "GoldOracleFont_Body"); popup.body:SetPoint("TOPLEFT", popup.title, "BOTTOMLEFT", 0, -8)
    popup.body:SetPoint("TOPRIGHT", popup.title, "BOTTOMRIGHT", 0, -8)
    popup.body:SetJustifyH("LEFT"); popup.body:SetWordWrap(true); popup.body:SetSpacing(2)
    popup.watch = CreateFrame("Frame")
    if pcall(popup.watch.RegisterEvent, popup.watch, "GLOBAL_MOUSE_DOWN") then
      popup.watch:SetScript("OnEvent", function()
        if popup:IsShown() and not popup:IsMouseOver() then popup:Hide() end
      end)
    end
    if UISpecialFrames then table.insert(UISpecialFrames, "GoldOracleTextPopup") end
    popup:Hide()
  end
  popup:SetWidth(380)
  popup.title:SetText(title or "")
  popup.title:SetShown(title ~= nil and title ~= "")
  popup.body:SetText(text or "")
  local bh = popup.body:GetStringHeight() or 40
  popup:SetHeight(bh + ((title and title ~= "") and 52 or 30))
  if (title == nil or title == "") then
    popup.body:ClearAllPoints(); popup.body:SetPoint("TOPLEFT", 14, -14); popup.body:SetPoint("TOPRIGHT", -14, -14)
  else
    popup.body:ClearAllPoints(); popup.body:SetPoint("TOPLEFT", popup.title, "BOTTOMLEFT", 0, -8)
    popup.body:SetPoint("TOPRIGHT", popup.title, "BOTTOMRIGHT", 0, -8)
  end
  popup:ClearAllPoints()
  local x = anchor and anchor.GetCenter and anchor:GetCenter()
  local sw = UIParent and UIParent:GetWidth() or 1920
  if where == "above" then popup:SetPoint("BOTTOMLEFT", anchor, "TOPLEFT", -6, 10)
  elseif x and x > sw / 2 then popup:SetPoint("TOPRIGHT", anchor, "TOPLEFT", -8, 6)
  else popup:SetPoint("TOPLEFT", anchor, "TOPRIGHT", 8, 6) end
  popup:Show()
  if popup.Raise then popup:Raise() end
end

-- Hovering a row shows its whole text in the small window: always when it has a longer
-- version (frame.fullText), otherwise when its text was cut short. It goes when the mouse leaves.
function ns.ClickToRead(frame, fs)
  frame:EnableMouse(true)
  local function cut() return fs.IsTruncated and fs:IsTruncated() end
  frame:SetScript("OnEnter", function(self)
    if self.fullText or cut() then ns.TextPopup(self, self.fullTitle, self.fullText or fs:GetText()) end
  end)
  frame:SetScript("OnLeave", function() if popup then popup:Hide() end end)
end

function ns.BadgeRow(parent)
  local r = CreateFrame("Frame", nil, parent)
  r:SetHeight(22)
  r.badge = CreateFrame("Frame", nil, r); r.badge:SetSize(62, 19); r.badge:SetPoint("LEFT", 0, 0)
  r.badge.box = ns.Box(r.badge, { radius = 10, fill = "sel", border = "selBorder" })
  r.badge.text = ns.Text(r.badge, "GoldOracleFont_Small"); r.badge.text:SetPoint("CENTER")
  r.text = ns.Text(r, "GoldOracleFont_Body"); r.text:SetPoint("LEFT", 70, 0); r.text:SetPoint("RIGHT", 0, 0)
  r.text:SetJustifyH("LEFT"); r.text:SetWordWrap(false)
  ns.ClickToRead(r, r.text)
  function r:Set(badge, role, text, full, fullTitle)
    self.fullText, self.fullTitle = full or false, fullTitle or badge
    if badge then
      local c = color(role or "muted")
      self.badge.text:SetText(badge); self.badge.text:SetTextColor(c[1], c[2], c[3])
      self.badge.box.opts.fill = { c[1], c[2], c[3], 0.15 }; self.badge.box.opts.border = { c[1], c[2], c[3], 0.55 }
      self.badge.box:Paint()
      self.badge:SetWidth(max(56, (self.badge.text:GetStringWidth() or 40) + 16)); self.badge:Show()
      self.text:ClearAllPoints(); self.text:SetPoint("LEFT", self.badge:GetWidth() + 8, 0); self.text:SetPoint("RIGHT", 0, 0)
    else
      self.badge:Hide()
      self.text:ClearAllPoints(); self.text:SetPoint("LEFT", 0, 0); self.text:SetPoint("RIGHT", 0, 0)
    end
    self.text:SetText(text or "")
    self:Show()
  end
  r:Hide()
  return r
end

-- Details card used under the lists: icon, name and a badge, one line, then badge rows,
-- and an optional small card on the right (title + text).
function ns.DetailPanel(parent)
  local p = ns.Panel(parent)
  p.icon = ns.Icon(p, 38); p.icon:SetPoint("TOPLEFT", 12, -12)
  p.name = ns.Text(p, "GoldOracleFont_Title"); p.name:SetPoint("TOPLEFT", 60, -10)
  p.badge = CreateFrame("Frame", nil, p); p.badge:SetSize(50, 19)
  p.badge.box = ns.Box(p.badge, { radius = 10, fill = "sel", border = "selBorder" })
  p.badge.text = ns.Text(p.badge, "GoldOracleFont_Small"); p.badge.text:SetPoint("CENTER")
  p.badge:SetPoint("LEFT", p.name, "RIGHT", 10, 0)
  p.line = ns.Text(p, "GoldOracleFont_Body"); p.line:SetPoint("TOPLEFT", 60, -34); p.line:SetJustifyH("LEFT"); p.line:SetWordWrap(false)
  p.help = ns.Text(p, "GoldOracleFont_Muted"); p.help:SetPoint("TOPLEFT", 14, -12); p.help:SetJustifyH("LEFT"); p.help:SetJustifyV("TOP")
  p.rows = {}
  for i = 1, 6 do p.rows[i] = ns.BadgeRow(p) end
  p.side = CreateFrame("Frame", nil, p)
  p.side:SetPoint("TOPRIGHT", -12, -12); p.side:SetWidth(250)
  p.side.box = ns.Box(p.side, { radius = 12, fill = "list", border = "cardBorder" })
  p.side.title = ns.Text(p.side, "GoldOracleFont_Small"); p.side.title:SetPoint("TOPLEFT", 12, -10)
  p.side.text = ns.Text(p.side, "GoldOracleFont_Body"); p.side.text:SetPoint("TOPLEFT", 12, -28); p.side.text:SetPoint("TOPRIGHT", -12, -28)
  p.side.text:SetJustifyH("LEFT"); p.side.text:SetSpacing(3)
  p.side:Hide()
  -- d = { itemID, icon, name, badge, badgeRole, line, rows = { { badge, role, text } }, help, sideTitle, sideText }
  function p:Show(d)
    d = d or {}
    local right = d.right or (d.sideTitle and -276) or -14
    if d.itemID or d.icon then
      self.icon:SetIcon(d.icon or ns.ItemIcon(d.itemID)); self.icon:SetQuality(d.itemID and ns.ItemQuality(d.itemID) or nil); self.icon:Show()
    else
      self.icon:Hide()
    end
    local hasHead = d.name ~= nil
    self.name:SetText(d.name and (ns.C.text .. d.name .. "|r") or "")
    if d.badge then
      local c = color(d.badgeRole or "muted")
      self.badge.text:SetText(d.badge); self.badge.text:SetTextColor(c[1], c[2], c[3])
      self.badge.box.opts.fill = { c[1], c[2], c[3], 0.15 }; self.badge.box.opts.border = { c[1], c[2], c[3], 0.6 }
      self.badge.box:Paint(); self.badge:SetWidth((self.badge.text:GetStringWidth() or 30) + 18); self.badge:Show()
    else
      self.badge:Hide()
    end
    self.line:SetPoint("TOPRIGHT", self, "TOPRIGHT", right, -34)
    self.line:SetText(d.line or "")
    self.help:SetPoint("TOPRIGHT", self, "TOPRIGHT", right, -12)
    self.help:SetText((not hasHead and d.help) or "")
    local y = hasHead and -62 or (d.help and -12 - (self.help:GetStringHeight() or 16) - 8 or -12)
    local avail = max(0, floor(((self:GetHeight() or 130) + y - 6) / 24))
    for i, r in ipairs(self.rows) do
      local row = d.rows and d.rows[i]
      if row and i <= avail then
        r:ClearAllPoints(); r:SetPoint("TOPLEFT", 14, y - (i - 1) * 24); r:SetPoint("TOPRIGHT", self, "TOPRIGHT", right, y - (i - 1) * 24)
        r:Set(row[1], row[2], row[3], row[4], row[5])
      else
        r:Hide()
      end
    end
    if d.sideTitle then
      self.side.title:SetText(string.upper(d.sideTitle))
      self.side.text:SetText(d.sideText or "")
      self.side:SetHeight(min((self:GetHeight() or 130) - 24, (self.side.text:GetStringHeight() or 30) + 40))
      self.side:Show()
    else
      self.side:Hide()
    end
  end
  return p
end

-- Footer strip of a window: coloured dots with short texts, and a text on the right.
function ns.Footer(win)
  local f = CreateFrame("Frame", nil, win)
  f:SetPoint("BOTTOMLEFT", 1, 1); f:SetPoint("BOTTOMRIGHT", -1, 1); f:SetHeight(ns.FOOT_H)
  f.box = ns.Box(f, { radius = 15, corners = "bottom", fill = "foot", sub = -5 })
  local line = f:CreateTexture(nil, "ARTWORK")
  line:SetPoint("TOPLEFT"); line:SetPoint("TOPRIGHT"); line:SetHeight(1)
  local lo = { Paint = function() line:SetColorTexture(unpack(ns.Skin.line)) end }; ns.Painted(lo); lo.Paint()
  f.parts = {}
  f.right = ns.Text(f, "GoldOracleFont_Small"); f.right:SetPoint("RIGHT", -12, 0)
  -- items = { { text = "...", dot = role or nil }, ... }
  function f:Set(items, right)
    local x = 12
    for i, it in ipairs(items or {}) do
      local p = self.parts[i]
      if not p then
        p = { dot = ns.Dot(self, 7, "good"), text = ns.Text(self, "GoldOracleFont_Small") }
        self.parts[i] = p
      end
      if it.dot then
        p.dot:ClearAllPoints(); p.dot:SetPoint("LEFT", x, 0); p.dot.dot:SetRole(it.dot); p.dot:Show(); x = x + 12
      else
        p.dot:Hide()
      end
      p.text:ClearAllPoints(); p.text:SetPoint("LEFT", x, 0); p.text:SetText(it.text or ""); p.text:Show()
      -- a part can show more on hover (it.hover returns title, text) and open something on click
      if it.hover or it.click then
        if not p.hit then
          p.hit = CreateFrame("Button", nil, self)
          p.hit:SetScript("OnEnter", function(h)
            if h.hover then local t, body = h.hover(); ns.TextPopup(h, t, body, "above") end
            if not h.color then h.color = { p.text:GetTextColor() } end
            p.text:SetTextColor(1, 0.86, 0.45)
          end)
          p.hit:SetScript("OnLeave", function(h)
            if ns.HideTextPopup then ns.HideTextPopup() end
            if h.color and h.color[1] then p.text:SetTextColor(unpack(h.color)) end
          end)
          p.hit:SetScript("OnClick", function(h) if ns.HideTextPopup then ns.HideTextPopup() end; if h.click then h.click() end end)
        end
        p.hit.hover, p.hit.click = it.hover, it.click
        p.hit:ClearAllPoints()
        p.hit:SetPoint("LEFT", it.dot and p.dot or p.text, "LEFT", -2, 0)
        p.hit:SetPoint("RIGHT", p.text, "RIGHT", 2, 0); p.hit:SetHeight(18); p.hit:Show()
      elseif p.hit then
        p.hit:Hide()
      end
      x = x + p.text:GetStringWidth() + 18
    end
    for i = #(items or {}) + 1, #self.parts do
      local p = self.parts[i]; p.dot:Hide(); p.text:Hide(); if p.hit then p.hit:Hide() end
    end
    self.right:SetText(right or "")
  end
  return f
end

-- Panes: the tabbed windows ---------------------------------------------------------
ns.panes, ns.paneOrder = {}, {}
local PANES = {
  { "today", "Today", function() ns.ToggleToday() end },
  { "market",     "Market",     function() ns.ToggleMarket() end },
  { "forecast",   "Forecast",   function() ns.ToggleMain() end },
  { "operations", "Operations", function() ns.ToggleOperations() end },
  { "ledger",     "Ledger",     function() ns.ToggleLedger() end },
  { "flip",       "Flip",       function() ns.ToggleFlip() end },
  { "tools",      "Tools",      function() ns.ToggleTools() end, function() return ns.AnyToolModule() end },
}

BINDING_NAME_GOLDORACLE_TODAY = "Open trading overview"
BINDING_NAME_GOLDORACLE_NEXT = "Next GoldOracle tab"
BINDING_NAME_GOLDORACLE_PREV = "Previous GoldOracle tab"
function GoldOracle_KeyToday() ns.ShowPane("today") end
function GoldOracle_KeyPane(step)
  local visible, index = {}, 0
  for _, def in ipairs(PANES) do
    if not def[4] or def[4]() then
      visible[#visible+1] = def[1]
      local pane = ns.panes[def[1]]
      if pane and pane:IsShown() then index = #visible end
    end
  end
  ns.ShowPane(index == 0 and "today" or visible[(index-1+step) % #visible + 1])
end

local function savePos(f)
  local point, _, rel, x, y = f:GetPoint()
  ns.db.opts.winPos = { point, rel, x, y }
  for _, p in pairs(ns.panes) do
    if p ~= f then p:ClearAllPoints(); p:SetPoint(point, UIParent, rel, x, y) end
  end
end

local function paneScale()
  local s = (ns.db and ns.db.opts.scale) or 1
  if UIParent and UIParent.GetHeight and UIParent.GetWidth then
    local w, h = UIParent:GetWidth(), UIParent:GetHeight()
    if w and h and w > 400 and h > 300 then s = min(s, (w-12)/ns.WIN_W, (h-12)/ns.WIN_H) end
  end
  return s
end

local function place(f)
  f:ClearAllPoints()
  local pos = ns.db and ns.db.opts.winPos
  if pos then f:SetPoint(pos[1], UIParent, pos[2], pos[3], pos[4]) else f:SetPoint("CENTER") end
  f:SetScale(paneScale())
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

-- The rounded window base: background with the theme gradient, soft dark corner at the
-- bottom right, a border, and a header band. Used by the panes and the dialogs.
function ns.WindowBase(f, headerH)
  f.bgBox = ns.Box(f, { radius = 16, fill = { "win1", "win3" }, border = "winBorder", shadow = true, sub = -8 })
  local hdr = CreateFrame("Frame", nil, f)
  hdr:SetPoint("TOPLEFT", 1, -1); hdr:SetPoint("TOPRIGHT", -1, -1); hdr:SetHeight(headerH - 1)
  hdr.box = ns.Box(hdr, { radius = 15, corners = "top", fill = { "head1", "head2" }, sub = -4 })
  local line = hdr:CreateTexture(nil, "ARTWORK")
  line:SetHeight(1); line:SetPoint("BOTTOMLEFT"); line:SetPoint("BOTTOMRIGHT")
  local glow = f:CreateTexture(nil, "BACKGROUND", nil, -3)
  glow:SetPoint("TOPLEFT", hdr, "BOTTOMLEFT"); glow:SetPoint("TOPRIGHT", hdr, "BOTTOMRIGHT"); glow:SetHeight(10)
  local lo = { Paint = function()
    local A = ns.Skin.accent
    line:SetColorTexture(A[1], A[2], A[3], 0.35)
    gradient(glow, { A[1], A[2], A[3], 0.10 }, { A[1], A[2], A[3], 0 })
  end }
  ns.Painted(lo); lo.Paint()
  f.hdr = hdr
  return hdr
end

-- Let WoW raise the top-level owner of the actual click, including child controls.
-- Switching strata during GLOBAL_MOUSE_DOWN can expose another button mid-click.
function ns.FocusWindow(f)
  if f then f:Raise() end
end

function ns.Focusable(f)
  f:SetFrameStrata("MEDIUM")
  if f.SetToplevel then f:SetToplevel(true) end
  f:HookScript("OnShow", function(self) ns.FocusWindow(self) end)
  return f
end

-- A movable dialog (Settings, Sniper settings, Event calendar, Paste notes...).
function ns.DialogFrame(name, w, h, title, strata)
  local f = CreateFrame("Frame", name, UIParent)
  f:SetSize(w, h); f:SetPoint("CENTER")
  if strata then
    -- a small box that must sit above everything (the copy-link box): its own fixed layer
    f:SetFrameStrata(strata)
    if f.SetFixedFrameStrata then f:SetFixedFrameStrata(true) end
    f:HookScript("OnShow", function(self) self:Raise() end)
  else
    ns.Focusable(f)              -- windows: the one you click comes to the front
  end
  f:SetClampedToScreen(true)
  f:SetMovable(true); ns.CaptureWindowClicks(f); f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
  if name then tinsert(UISpecialFrames, name) end
  local hdr = ns.WindowBase(f, 46)
  f.title = ns.Text(hdr, "GoldOracleFont_Title")
  f.title:SetPoint("LEFT", 16, 0); f.title:SetText(title or "")
  f.sub = ns.Text(hdr, "GoldOracleFont_Muted")
  f.sub:SetPoint("LEFT", f.title, "RIGHT", 10, -1)
  local close = ns.Button(hdr, "x", 28, 28, nil, "Close", "Escape also closes it.")
  close:SetPoint("RIGHT", -9, 0)
  close:SetScript("OnClick", function() f:Hide() end)
  f.close = close
  f.top = -58
  f:SetScale((ns.db and ns.db.opts.scale) or 1)
  return f
end

local function headerLine()
  local faction = UnitFactionGroup and UnitFactionGroup("player") or ""
  local parts = { UnitName and UnitName("player") or "GoldOracle", "v" .. (ns.VERSION or "?") }

  if faction and faction ~= "" then parts[#parts + 1] = faction end
  return table.concat(parts, " · ")
end

-- name: global frame name; key: pane key; subtitle: kept for old callers (shown as a tooltip).
function ns.Window(name, key, subtitle)
  local f = CreateFrame("Frame", name, UIParent)
  f:SetSize(ns.WIN_W, ns.WIN_H)
  ns.Focusable(f)
  f:SetClampedToScreen(true)
  f:SetMovable(true); ns.CaptureWindowClicks(f); f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing(); savePos(self) end)
  tinsert(UISpecialFrames, name)

  local hdr = ns.WindowBase(f, HEADER)
  if ns.MEDIA then
    local skyline = hdr:CreateTexture(nil, "BACKGROUND", nil, -1)
    skyline:SetTexture(ns.MEDIA .. "Twilight")
    skyline:SetPoint("TOP", hdr, "TOP", 0, 0)
    skyline:SetSize(564, 114)
    local repaint = function() skyline:SetShown(ns.Skin.key == "midnight") end
    ns.OnTheme(repaint); repaint()
  end
  -- round coin logo with a soft ring
  local logoF = CreateFrame("Frame", nil, hdr)
  logoF:SetSize(44, 44); logoF:SetPoint("TOPLEFT", 18, -21)
  local ring = ns.Dot(logoF, 44, "accent", "BACKGROUND")
  ring:SetPoint("CENTER")
  local icon = logoF:CreateTexture(nil, "ARTWORK")
  icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_02"); icon:SetSize(39, 39); icon:SetPoint("CENTER")
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  if ns.MEDIA and logoF.CreateMaskTexture then
    pcall(function()
      local m = logoF:CreateMaskTexture()
      m:SetTexture(ns.MEDIA .. "Circle", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
      m:SetAllPoints(icon); icon:AddMaskTexture(m)
    end)
  end
  local title = ns.Text(hdr, "GoldOracleFont_Big")
  title:SetPoint("TOPLEFT", logoF, "TOPRIGHT", 11, 0)
  local to = { Paint = function() title:SetText("Gold" .. ns.C.text .. "Oracle|r") end }
  ns.Painted(to); to.Paint()
  f.subtitle = ns.Text(hdr, "GoldOracleFont_Small")
  f.subtitle:SetPoint("TOPLEFT", title, "BOTTOMLEFT", 0, -4); f.subtitle:SetText(headerLine())
  f.subtitle:SetJustifyH("LEFT")
  f.subtitleText = subtitle

  local close = ns.Button(hdr, "x", 30, 30, nil, "Close", "Escape also closes it.")
  close:SetPoint("TOPRIGHT", -12, -26)
  close:SetScript("OnClick", function() f:Hide() end)
  local mods = ns.Button(hdr, "Settings", 84, 30, nil, "Settings", "Look and feel, and optional modules.")
  mods:SetPoint("RIGHT", close, "LEFT", -8, 0)
  mods:SetScript("OnClick", function() ns.ToggleModules() end)
  f.modsBtn = mods

  local prev = mods
  for _, opt in ipairs({ { "A+", 0.1 }, { "A-", -0.1 } }) do
    local btn = ns.Button(hdr, opt[1], 42, 30, nil, "Window size", "Resize text and controls together. Reset with /go set scale 100.")
    btn:SetPoint("RIGHT", prev, "LEFT", -6, 0)
    btn:SetScript("OnClick", function() ns.SetScale((ns.db.opts.scale or 1) + opt[2]) end)
    prev = btn
  end

  f.tabs = {}
  for _, def in ipairs(PANES) do
    local t = ns.Button(hdr, def[2], 110, 36, def[1] == key and "primary" or "chip")
    t:SetScript("OnClick", function() ns.ShowPane(def[1]) end)
    f.tabs[def[1]] = t
  end
  f.layoutTabs = function()
    local count = 0
    for _, def in ipairs(PANES) do if not def[4] or def[4]() then count = count + 1 end end
    local width = floor((ns.WIN_W - 26 - (count - 1) * 6) / count)
    local x = 12
    for _, def in ipairs(PANES) do
      local t = f.tabs[def[1]]
      if not def[4] or def[4]() then
        t:ClearAllPoints(); t:SetPoint("BOTTOMLEFT", hdr, "BOTTOMLEFT", x, 8)
        t:SetWidth(width); t:Show(); x = x + width + 6
      else t:Hide() end
    end
  end
  f:HookScript("OnShow", function()
    C_Timer.After(0, f.layoutTabs); f.subtitle:SetText(headerLine())
    if not f.repainted then
      f.repainted = true
      C_Timer.After(0, function() ns.RepaintAll(f) end)
    end
  end)
  f.layoutTabs()


  f.footer = ns.Footer(f)

  -- gentle fade-in
  local fade = f:CreateAnimationGroup()
  local an = fade:CreateAnimation("Alpha")
  an:SetFromAlpha(0); an:SetToAlpha(1); an:SetDuration(0.12)
  f:HookScript("OnShow", function(self)
    place(self)
    if ns.db then ns.db.opts.lastPane = key end
    for k, p in pairs(ns.panes) do if k ~= key and p:IsShown() then p:Hide() end end
    fade:Play()
    if ns.PlaceProgress then ns.PlaceProgress() end
  end)
  f:HookScript("OnHide", function() if ns.PlaceProgress then C_Timer.After(0, ns.PlaceProgress) end end)
  ns.panes[key] = f
  f.top = -HEADER - 10       -- y offset where content starts
  f.bottom = ns.FOOT_H + 10  -- keep content this far above the bottom edge
  f:Hide()
  return f
end

function ns.RefreshTabs()
  for _, p in pairs(ns.panes) do if p.layoutTabs then p.layoutTabs() end end
end

function ns.ApplyScale()
  local s = ns.db.opts.scale or 1
  for _, p in pairs(ns.panes) do p:SetScale(paneScale()) end
  if ns.progressFrame then ns.progressFrame:SetScale(s) end
  for _, n in ipairs({ "GoldOracleModules", "GoldOracleEvents", "GoldOracleSniper", "GoldOracleChart", "GoldOraclePaste", "GoldOracleNews" }) do
    local d = _G[n]; if d and d.SetScale then d:SetScale(s) end
  end
end

-- Progress bar ------------------------------------------------------------------------------
-- One bar for whatever is running (price check, snipe pass, full scan...). It sits on top of
-- the GoldOracle window, or on top of the auction house if GoldOracle is closed.
local P = { active = false }
local function buildProgress()
  local f = CreateFrame("Frame", "GoldOracleProgress", UIParent)
  f:SetSize(460, ns.RowH() + 16)
  f.box = ns.Box(f, { radius = 50, fill = { "win1", "win3" }, border = "winBorder" })
  f:SetFrameStrata("FULLSCREEN_DIALOG")
  ns.CaptureWindowClicks(f)
  f:SetClampedToScreen(true)
  local holder = CreateFrame("Frame", nil, f)
  holder:SetPoint("TOPLEFT", 7, -7); holder:SetPoint("BOTTOMRIGHT", -40, 7)
  holder.box = ns.Box(holder, { radius = 50, fill = "input" })
  local fillF = CreateFrame("Frame", nil, holder)
  fillF:SetPoint("TOPLEFT"); fillF:SetPoint("BOTTOMLEFT"); fillF:SetWidth(1)
  fillF.box = ns.Box(fillF, { radius = 50, fill = "accent" })
  f.value = 0
  -- StatusBar-like helpers so the rest of the code stays the same
  local bar = {}
  function bar:SetValue(v)
    f.value = max(0, min(1, v or 0))
    fillF:SetWidth(max(1, (holder:GetWidth() or 0) * f.value))
  end
  function bar:GetValue() return f.value end
  function bar:GetWidth() return holder:GetWidth() end
  function bar:SetStatusBarColor(r, g, b) fillF.box:SetFill({ { r * 0.7, g * 0.7, b * 0.7, 1 }, { r, g, b, 1 } }); fillF.box.opts.fillDir = nil end
  local textF = CreateFrame("Frame", nil, holder)          -- above the fill
  textF:SetAllPoints(holder); textF:SetFrameLevel((holder:GetFrameLevel() or 1) + 5)
  f.label = ns.Text(textF, "GoldOracleFont_Body"); f.label:SetPoint("LEFT", 12, 0); f.label:SetJustifyH("LEFT")
  f.right = ns.Text(textF, "GoldOracleFont_Body"); f.right:SetPoint("RIGHT", -10, 0); f.right:SetJustifyH("RIGHT")
  local cancel = ns.Button(f, "x", 28, 28, nil, "Stop", "Stops the scan. Nothing is bought or posted.")
  cancel:SetPoint("RIGHT", -7, 0)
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
  if sec >= 60 then return string.format("%dm %02ds left", floor(sec / 60), floor(sec % 60)) end
  return string.format("%ds left", math.ceil(sec))
end

local function labelColors(f)
  local S = ns.Skin
  f.label:SetTextColor(S.dark[1], S.dark[2], S.dark[3])
  f.right:SetTextColor(S.text[1], S.text[2], S.text[3])
end

-- total = number of steps; cancel = function to stop the work (optional)
function ns.ProgressStart(label, total, cancel)
  local f = ns.progressFrame or buildProgress()
  P.label, P.total, P.done, P.cancel, P.start = label, total, 0, cancel, GetTime()
  P.indeterminate = not total or total <= 0
  P.target, P.doneAt, P.active = 0, nil, true
  f.bar:SetValue(0)
  local A = ns.Skin.accent
  f.bar:SetStatusBarColor(A[1], A[2], A[3])
  labelColors(f)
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
    f.right:SetText(string.format("%d / %d%s%s", done, P.total, extra and (" · " .. extra) or "", eta ~= "" and (" · " .. eta) or ""))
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
  f.bar:SetStatusBarColor(g[1], g[2], g[3])
  f.label:SetText(summary or (P.label .. ": done"))
  f.right:SetText("")
  f.cancel:Hide()
  P.doneAt = GetTime()
end

function ns.ProgressActive() return P.active end

-- Minimap button ----------------------------------------------------------------------
local mm
local function mmUpdatePos()
  local ang = math.rad(ns.db.opts.minimapAngle or 210)
  mm:ClearAllPoints()
  mm:SetPoint("CENTER", Minimap, "CENTER", math.cos(ang) * 104, math.sin(ang) * 104)
end

function ns.MinimapButton()
  if not Minimap or mm then return end
  if ns.db.opts.minimap == false then return end
  mm = CreateFrame("Button", "GoldOracleMinimapButton", Minimap)
  mm:SetSize(31, 31); mm:SetFrameStrata("MEDIUM"); mm:SetFrameLevel(8)
  mm:RegisterForClicks("LeftButtonUp", "RightButtonUp"); mm:RegisterForDrag("LeftButton")
  local back = ns.Dot(mm, 30, "solid", "BACKGROUND")
  back:SetPoint("CENTER")
  local ring = ns.Dot(mm, 30, "accent", "BORDER")
  ring:SetPoint("CENTER")
  local inner = ns.Dot(mm, 26, "solid", "BORDER")
  inner:SetPoint("CENTER")
  local icon = mm:CreateTexture(nil, "ARTWORK")
  icon:SetTexture("Interface\\Icons\\INV_Misc_Coin_02"); icon:SetSize(20, 20); icon:SetPoint("CENTER")
  icon:SetTexCoord(0.08, 0.92, 0.08, 0.92)
  if ns.MEDIA and mm.CreateMaskTexture then
    pcall(function()
      local m = mm:CreateMaskTexture()
      m:SetTexture(ns.MEDIA .. "Circle", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
      m:SetAllPoints(icon); icon:AddMaskTexture(m)
    end)
  else
    local border = mm:CreateTexture(nil, "OVERLAY")
    border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder"); border:SetSize(53, 53); border:SetPoint("TOPLEFT")
  end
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
    local A = ns.Skin.accent
    GameTooltip:AddLine("GoldOracle", A[1], A[2], A[3])
    if ns.deals and #ns.deals > 0 then GameTooltip:AddLine(#ns.deals .. " deal(s) waiting", 0.55, 0.94, 0.61) end
    if ns.market and ns.market.generated and ns.market.generated > 0 then
      GameTooltip:AddLine(string.format("Market data %.0f h old", (ns.Now() - ns.market.generated) / 3600), 0.7, 0.7, 0.7)
    end
    GameTooltip:AddLine("Left-click: open / close   Right-click: operations", 0.7, 0.7, 0.7)
    GameTooltip:AddLine("Drag: move   /go: all commands", 0.7, 0.7, 0.7)
    GameTooltip:Show()
  end)
  mm:SetScript("OnLeave", function() GameTooltip:Hide() end)
  mmUpdatePos()
end

function ns.SetMinimap(on)
  ns.db.opts.minimap = on
  if on then ns.MinimapButton(); if mm then mm:Show() end elseif mm then mm:Hide() end
end
