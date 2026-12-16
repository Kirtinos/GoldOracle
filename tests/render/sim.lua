-- GoldOracle layout simulator: runs the addon against fake frames that really lay out
-- (anchors, sizes, layers), then writes every visible texture, line and text with its
-- screen rectangle to a JSON file. tests/render/render.py draws that into a PNG.
-- Not a test of the game itself: a way to look at windows without starting WoW.
local ROOT = (os.getenv("GOLDORACLE_DIR") or "../..") .. "/"
dofile(ROOT .. "tests/render/metrics.lua")

-- 1. the API stubs from the normal test (everything before the addon is loaded) ----------
do
  local src = io.open(ROOT .. "tests/addon_test.lua"):read("a")
  local cut = src:find("local ADDON, ns = ", 1, true)
  local chunk = assert(load(src:sub(1, cut - 1), "stubs"))
  ADDON_DIR = ROOT
  chunk()
end

-- 2. frames that lay out ---------------------------------------------------------------
local SW, SH = 1920, 1080
local nextId = 0
local all = {}
local fontObjs = {}
local STRATA = { BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5, FULLSCREEN = 6, FULLSCREEN_DIALOG = 7, TOOLTIP = 8 }
local LAYER = { BACKGROUND = 1, BORDER = 2, ARTWORK = 3, OVERLAY = 4, HIGHLIGHT = 5 }

local R = {}       -- region methods
-- unknown methods (Capitalised) do nothing; unknown fields are nil, as on real frames
local function noop() end
local Rmeta = { __index = function(t, k) local m = R[k]; if m then return m end
  if type(k) == "string" and k:match("^%u") then return noop end end }

local function new(kind, parent)
  nextId = nextId + 1
  local r = setmetatable({ _k = kind, parent = parent, points = {}, shown = true, id = nextId, alpha = 1,
    scripts = {}, layer = "ARTWORK", sub = 0, children = {} }, Rmeta)
  if parent and parent.children then parent.children[#parent.children + 1] = r end
  all[#all + 1] = r
  return r
end

function R:SetPoint(p, rel, rp, x, y)
  if type(rel) == "number" then x, y, rel, rp = rel, rp, nil, nil end
  if type(rel) == "string" then rel = _G[rel] end
  if type(rp) == "number" then x, y, rp = rp, x, nil end
  rel = rel or self.parent or UIParent
  rp = rp or p
  for i, q in ipairs(self.points) do if q.p == p then table.remove(self.points, i); break end end
  self.points[#self.points + 1] = { p = p, rel = rel, rp = rp, x = x or 0, y = y or 0 }
end
function R:SetAllPoints(rel)
  rel = rel or self.parent
  self.points = { { p = "TOPLEFT", rel = rel, rp = "TOPLEFT", x = 0, y = 0 }, { p = "BOTTOMRIGHT", rel = rel, rp = "BOTTOMRIGHT", x = 0, y = 0 } }
end
function R:ClearAllPoints() self.points = {} end
function R:GetNumPoints() return #self.points end
function R:GetPoint(i) local q = self.points[i or 1]; if q then return q.p, q.rel, q.rp, q.x, q.y end end
function R:SetSize(w, h) self.w, self.h = w, h; self:SizeChanged() end
function R:SetWidth(w) self.w = w; self:SizeChanged() end
function R:SetHeight(h) self.h = h; self:SizeChanged() end
function R:SizeChanged() end

-- text width with the generated metrics
local function fontOf(r)
  local fo = r.fontObj
  if type(fo) == "string" then fo = fontObjs[fo] end
  return fo
end
local function textInfo(r)
  local fo = fontOf(r)
  local size = (r.fontSize) or (fo and fo.size) or 14
  local deco = (r.fontFile or (fo and fo.file) or ""):upper():find("FRIZ") ~= nil
  return size, deco
end
local function plain(t)
  t = tostring(t or "")
  t = t:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", "  ")
  return t
end
local function measure(text, size, deco)
  local m = deco and METRICS.deco or METRICS.narrow
  local w, best = 0, 0
  for line in (plain(text) .. "\n"):gmatch("(.-)\n") do
    w = 0
    for _, c in utf8.codes(line) do w = w + (m[c] or m.default) end
    best = math.max(best, w)
  end
  return best * size / 100
end
local function lines(text, width, size, deco)
  local n = 0
  for line in (plain(text) .. "\n"):gmatch("(.-)\n") do
    if width and width > 0 then
      local w = measure(line, size, deco)
      n = n + math.max(1, math.ceil(w / width - 0.001))
    else
      n = n + 1
    end
  end
  return math.max(1, n)
end

local function rectOf(r, depth)
  depth = (depth or 0) + 1
  if depth > 60 then return nil end
  if r == UIParent then return { l = 0, b = 0, r = SW, t = SH } end
  if #r.points == 0 then return nil end
  local L, Rr, CX, T, B, CY
  for _, q in ipairs(r.points) do
    local rr = rectOf(q.rel, depth)
    if rr then
      local rp = q.rp
      local ax = rp:find("LEFT") and rr.l or (rp:find("RIGHT") and rr.r or (rr.l + rr.r) / 2)
      local ay = rp:find("TOP") and rr.t or (rp:find("BOTTOM") and rr.b or (rr.b + rr.t) / 2)
      local x, y = ax + q.x, ay + q.y
      local p = q.p
      if p:find("LEFT") then L = x elseif p:find("RIGHT") then Rr = x else CX = x end
      if p:find("TOP") then T = y elseif p:find("BOTTOM") then B = y else CY = y end
    end
  end
  local w, h = r.w or 0, r.h or 0
  if r._k == "font" then
    local size, deco = textInfo(r)
    local fixed = r.w or ((L and Rr) and (Rr - L))
    if not r.w then w = measure(r.text, size, deco) end
    h = lines(r.text, (r.wrap ~= false) and fixed or nil, size, deco) * (size * 1.18 + (r.spacing or 0))
  end
  local out = {}
  if L and Rr then out.l, out.r = L, Rr elseif L then out.l, out.r = L, L + w elseif Rr then out.l, out.r = Rr - w, Rr
  elseif CX then out.l, out.r = CX - w / 2, CX + w / 2 else return nil end
  if T and B then out.t, out.b = T, B elseif T then out.t, out.b = T, T - h elseif B then out.b, out.t = B, B + h
  elseif CY then out.b, out.t = CY - h / 2, CY + h / 2 else return nil end
  return out
end
R.Rect = rectOf
function R:GetWidth() local rr = rectOf(self); if rr then return rr.r - rr.l end; return self.w or 0 end
function R:GetHeight() local rr = rectOf(self); if rr then return rr.t - rr.b end; return self.h or 0 end
function R:GetLeft() local rr = rectOf(self); return rr and rr.l end
function R:GetRight() local rr = rectOf(self); return rr and rr.r end
function R:GetTop() local rr = rectOf(self); return rr and rr.t end
function R:GetBottom() local rr = rectOf(self); return rr and rr.b end
function R:GetCenter() local rr = rectOf(self); if rr then return (rr.l + rr.r) / 2, (rr.b + rr.t) / 2 end end
function R:GetEffectiveScale() return 1 end
function R:GetScale() return 1 end
function R:IsMouseOver() return false end
function R:GetParent() return self.parent end

local function fire(r, ev, ...)
  local f = r.scripts[ev]
  if f then f(r, ...) end
end
function R:Show() local was = self.shown; self.shown = true; if not was then fire(self, "OnShow") end end
function R:Hide() local was = self.shown; self.shown = false; if was then fire(self, "OnHide") end end
function R:SetShown(on) if on then self:Show() else self:Hide() end end
function R:IsShown() return self.shown end
function R:IsVisible()
  local r = self
  while r do if not r.shown then return false end; r = r.parent end
  return true
end
function R:SetAlpha(a) self.alpha = a end
function R:GetAlpha() return self.alpha end
function R:SetScript(ev, fn) self.scripts[ev] = fn end
function R:GetScript(ev) return self.scripts[ev] end
function R:HookScript(ev, fn)
  local prev = self.scripts[ev]
  self.scripts[ev] = prev and function(...) prev(...); fn(...) end or fn
end
function R:SetFrameStrata(s) self.strata = s end
function R:GetFrameStrata() local r = self; while r do if r.strata then return r.strata end; r = r.parent end; return "MEDIUM" end
function R:SetFrameLevel(l) self.level = l end
function R:GetFrameLevel()
  if self.level then return self.level end
  local p = self.parent
  return (p and p.GetFrameLevel and p._k == "frame" and p:GetFrameLevel() or 0) + 1
end
function R:Raise() self.level = (self:GetFrameLevel() or 1) + 50 end

-- frames
function R:CreateTexture(name, layer, _, sub)
  local t = new("texture", self); t.layer = layer or "ARTWORK"; t.sub = sub or 0; return t
end
function R:CreateFontString(name, layer, fontObj)
  local t = new("font", self); t.layer = layer or "OVERLAY"; t.fontObj = fontObj; t.text = ""; t.justifyH = "CENTER"; return t
end
function R:CreateLine(name, layer) local t = new("line", self); t.layer = layer or "ARTWORK"; t.thick = 1; return t end
function R:CreateMaskTexture() local t = new("mask", self); return t end
function R:CreateAnimationGroup()
  return setmetatable({ CreateAnimation = function() return setmetatable({}, { __index = function() return function() end end }) end },
    { __index = function() return function() end end })
end
-- textures
function R:SetTexture(f) self.file = f; self.color = nil; self.grad = nil end
function R:SetColorTexture(r, g, b, a) self.color = { r, g, b, a or 1 }; self.file = nil; self.grad = nil end
function R:SetGradient(dir, minC, maxC) self.grad = { dir = dir, min = minC, max = maxC } end
function R:SetVertexColor(r, g, b, a) self.vcolor = { r, g, b, a or 1 } end
function R:SetTexCoord(...) local n = select("#", ...); if n == 4 then self.tc = { ... } end end
function R:SetDrawLayer(l, s) self.layer = l; self.sub = s or 0 end
function R:AddMaskTexture(m) self.mask = m end
function R:SetThickness(t) self.thick = t end
function R:SetStartPoint(p, rel, x, y) self.sp = { p = p, rel = rel, x = x or 0, y = y or 0 } end
function R:SetEndPoint(p, rel, x, y) self.ep = { p = p, rel = rel, x = x or 0, y = y or 0 } end
-- font strings
function R:SetText(t)
  if self._k == "font" then self.text = t or ""; return end
  -- buttons: a font string made on demand
  if not self.fs then
    self.fs = self:CreateFontString(nil, "OVERLAY", self.normalFont or "GoldOracleFont_Button")
    self.fs:SetPoint("CENTER")
  end
  self.fs.text = t or ""
  self.btext = t
end
function R:GetText() if self._k == "font" then return self.text end; return self.btext end
function R:GetFontString() return self.fs end
function R:SetNormalFontObject(f) self.normalFont = f; if self.fs then self.fs.fontObj = f end end
function R:SetFontObject(f)
  if self._k == "font" then self.fontObj = f; self.fontFile, self.fontSize = nil, nil else self.ebFont = f end
end
function R:SetFont(file, size) self.fontFile, self.fontSize = file, size end
function R:SetTextColor(r, g, b, a) self.tcolor = { r, g, b, a or 1 } end
function R:SetJustifyH(j) self.justifyH = j end
function R:SetJustifyV(j) self.justifyV = j end
function R:GetStringWidth() local size, deco = textInfo(self); return measure(self.text, size, deco) end
function R:GetStringHeight()
  local size, deco = textInfo(self)
  local rr = rectOf(self)
  local fixed = self.w or (rr and #self.points >= 2 and (rr.r - rr.l)) or nil
  return lines(self.text, (self.wrap ~= false) and fixed or nil, size, deco) * (size * 1.18 + (self.spacing or 0))
end
function R:SetWordWrap(on) self.wrap = on end
function R:SetSpacing(n) self.spacing = n end
function R:SetEnabled(on) self.disabled = not on end
function R:Enable() self.disabled = false end
function R:Disable() self.disabled = true end
function R:IsEnabled() return not self.disabled end
function R:SetChecked(on) self.checked = on end
function R:GetChecked() return self.checked end
function R:SetNormalTexture(f) local t = self:CreateTexture(nil, "ARTWORK"); t:SetTexture(f); t:SetAllPoints(self) end
function R:Click() fire(self, "OnClick", "LeftButton") end
function R:Fire(...) fire(self, "OnEvent", ...) end
function R:HasFocus() return false end

local frames = {}
function CreateFrame(kind, name, parent)
  local f = new("frame", parent or UIParent)
  f.ftype = kind
  if name then _G[name] = f end
  frames[#frames + 1] = f
  return f
end
UIParent = setmetatable({ _k = "frame", points = {}, shown = true, id = 0, children = {}, scripts = {} }, Rmeta)
function UIParent:GetWidth() return SW end
function UIParent:GetHeight() return SH end
function CreateFont(name)
  local f = { name = name, size = 14, file = "Fonts\\ARIALN.TTF", color = { 1, 1, 1, 1 } }
  function f:SetFont(file, size) self.file, self.size = file, size end
  function f:SetTextColor(r, g, b, a) self.color = { r, g, b, a or 1 } end
  function f:GetFont() return self.file, self.size end
  fontObjs[name] = f
  _G[name] = f
  return f
end
GetCursorPosition = function() return 0, 0 end
ITEM_QUALITY_COLORS = { [0] = { r = 0.62, g = 0.62, b = 0.62 }, [1] = { r = 1, g = 1, b = 1 }, [2] = { r = 0.12, g = 1, b = 0 },
  [3] = { r = 0, g = 0.44, b = 0.87 }, [4] = { r = 0.64, g = 0.21, b = 0.93 } }
RAID_CLASS_COLORS = { MAGE = { r = 0.25, g = 0.78, b = 0.92 }, ROGUE = { r = 1, g = 0.96, b = 0.41 }, PRIEST = { r = 1, g = 1, b = 1 },
  WARLOCK = { r = 0.53, g = 0.53, b = 0.93 }, HUNTER = { r = 0.67, g = 0.83, b = 0.45 } }
GetRealmName = function() return "EU PvP" end
local timers = {}
C_Timer.After = function(d, fn) timers[#timers + 1] = fn end
C_Timer.NewTicker = function() return { Cancel = function() end } end
local function runTimers()
  for _ = 1, 5 do
    local t = timers; timers = {}
    for _, fn in ipairs(t) do pcall(fn) end
    if #timers == 0 then break end
  end
end

-- 3. load the addon -----------------------------------------------------------------------
local ADDON, ns = "GoldOracle", {}
NS = ns
for line in io.lines(ROOT .. "GoldOracle_Forever.toc") do
  local f = line:match("^([%w_]+)%.lua%s*$")
  if f and f ~= "NewsData" and f ~= "MarketData" then assert(loadfile(ROOT .. f .. ".lua"))(ADDON, ns) end
end
local core
for i = #frames, 1, -1 do if frames[i].scripts.OnEvent then core = frames[i]; break end end
core:Fire("ADDON_LOADED", "GoldOracle")
core:Fire("PLAYER_LOGIN")
runTimers()

-- 4. layout helpers and the JSON dump ----------------------------------------------------
-- In the game, sizes settle after a frame or two and OnSizeChanged runs; do the same.
local function settle()
  for _ = 1, 3 do
    for _, r in ipairs(all) do
      if r._k == "frame" and r.scripts.OnSizeChanged and r:IsVisible() then pcall(r.scripts.OnSizeChanged, r) end
    end
    runTimers()
  end
end
SETTLE = settle

local function jstr(s)
  s = tostring(s):gsub('\\', '\\\\'):gsub('"', '\\"'):gsub('\n', '\\n'):gsub('\r', '')
  return '"' .. s .. '"'
end
local function jnum(n) return string.format("%.2f", n or 0) end
local function jcol(c) if not c then return "null" end; return string.format("[%.3f,%.3f,%.3f,%.3f]", c[1] or 1, c[2] or 1, c[3] or 1, c[4] or 1) end
local function frameOf(r) return r._k == "frame" and r or r.parent end

function DUMP(path, roots)
  settle()
  local list = {}
  local function vis(r)
    if not r:IsVisible() then return false end
    if roots then
      local x = r
      while x do for _, root in ipairs(roots) do if x == root then return true end end; x = x.parent end
      return false
    end
    return true
  end
  for _, r in ipairs(all) do
    if (r._k == "texture" or r._k == "font" or r._k == "line") and vis(r) and r.layer ~= "HIGHLIGHT" then
      local f = frameOf(r)
      local alpha = 1
      local x = r
      while x do alpha = alpha * (x.alpha or 1); x = x.parent end
      local key = { STRATA[f:GetFrameStrata()] or 3, f:GetFrameLevel(), f.id, LAYER[r.layer] or 3, r.sub or 0, r.id }
      list[#list + 1] = { r = r, key = key, alpha = alpha }
    end
  end
  table.sort(list, function(a, b)
    for i = 1, 6 do if a.key[i] ~= b.key[i] then return a.key[i] < b.key[i] end end
    return false
  end)
  local out = {}
  for _, e in ipairs(list) do
    local r = e.r
    if r._k == "line" then
      if r.sp and r.ep then
        local function pt(q)
          local rr = rectOf(q.rel); if not rr then return nil end
          local ax = q.p:find("LEFT") and rr.l or (q.p:find("RIGHT") and rr.r or (rr.l + rr.r) / 2)
          local ay = q.p:find("TOP") and rr.t or (q.p:find("BOTTOM") and rr.b or (rr.b + rr.t) / 2)
          return ax + q.x, ay + q.y
        end
        local x1, y1 = pt(r.sp); local x2, y2 = pt(r.ep)
        if x1 and x2 then
          out[#out + 1] = string.format('{"t":"line","x1":%s,"y1":%s,"x2":%s,"y2":%s,"w":%s,"c":%s,"a":%s}',
            jnum(x1), jnum(SH - y1), jnum(x2), jnum(SH - y2), jnum(r.thick), jcol(r.color), jnum(e.alpha))
        end
      end
    else
      local rr = rectOf(r)
      if rr and rr.r - rr.l > 0.01 and rr.t - rr.b > 0.01 then
        local base = string.format('"x":%s,"y":%s,"w":%s,"h":%s,"a":%s', jnum(rr.l), jnum(SH - rr.t), jnum(rr.r - rr.l), jnum(rr.t - rr.b), jnum(e.alpha))
        if r._k == "font" then
          if r.text and r.text ~= "" then
            local fo = fontOf(r)
            local size, deco = textInfo(r)
            local both = false
            local hasL, hasR = false, false
            for _, q in ipairs(r.points) do
              if q.p:find("LEFT") then hasL = true end
              if q.p:find("RIGHT") then hasR = true end
            end
            both = r.w ~= nil or (hasL and hasR)
            out[#out + 1] = string.format('{"t":"text",%s,"s":%s,"deco":%s,"c":%s,"jh":%s,"jv":%s,"fixedw":%s,"wrap":%s,"sp":%s,"txt":%s}', base,
              jnum(size), deco and "true" or "false", jcol(r.tcolor or (fo and fo.color)), jstr(r.justifyH or "CENTER"),
              jstr(r.justifyV or "MIDDLE"), both and "true" or "false", (r.wrap ~= false) and "true" or "false", jnum(r.spacing or 0), jstr(r.text))
          end
        else
          local tc = r.tc and string.format("[%s,%s,%s,%s]", jnum(r.tc[1]), jnum(r.tc[2]), jnum(r.tc[3]), jnum(r.tc[4])) or "null"
          local grad = r.grad and string.format('{"dir":%s,"min":%s,"max":%s}', jstr(r.grad.dir), jcol(r.grad.min), jcol(r.grad.max)) or "null"
          local mask = r.mask and r.mask.file and jstr(r.mask.file) or "null"
          if r.file or r.color or r.grad then
            out[#out + 1] = string.format('{"t":"tex",%s,"file":%s,"c":%s,"vc":%s,"tc":%s,"grad":%s,"mask":%s}', base,
              r.file and jstr(r.file) or "null", jcol(r.color), jcol(r.vcolor), tc, grad, mask)
          end
        end
      end
    end
  end
  local f = io.open(path, "w")
  f:write("[\n" .. table.concat(out, ",\n") .. "\n]\n")
  f:close()
  print("wrote " .. #out .. " pieces to " .. path)
end
RUN_TIMERS = runTimers
CORE = core

-- scroll frames: the child sits at the top, moved up by the scroll offset (no clipping here)
function R:SetScrollChild(c) self._child = c; c:ClearAllPoints(); c:SetPoint("TOPLEFT", self, "TOPLEFT", 0, self._vs or 0) end
function R:GetVerticalScroll() return self._vs or 0 end
function R:SetVerticalScroll(v) self._vs = v; if self._child then self._child:ClearAllPoints(); self._child:SetPoint("TOPLEFT", self, "TOPLEFT", 0, v) end end
