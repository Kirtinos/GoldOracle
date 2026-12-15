-- GoldOracle: price chart for one item, shown next to the forecast's reasoning.
--   solid line   price history (your scans, Blizzard's market data, older days from
--                Umbral Market when the companion has them)
--   dashed lines where the forecast expects the price to go, and its likely range
--   markers      hotfixes (gold), blue posts (blue) and calendar events (purple);
--                hover for what it was, click to copy the link to the post
-- Mouse: wheel zooms, drag moves, hover reads a price, right-click resets the view.
local _, ns = ...

local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local DAY = 86400
local MAX_POINTS = 160
local MIN_SPAN = 2 * DAY

local COLORS = {
  price    = { 0.95, 0.80, 0.35, 1 },
  grid     = { 1, 1, 1, 0.07 },
  now      = { 1, 1, 1, 0.25 },
  cross    = { 1, 1, 1, 0.35 },
  up       = { 0.40, 0.88, 0.48, 1 },
  down     = { 1.00, 0.36, 0.36, 1 },
  flat     = { 0.70, 0.72, 0.78, 1 },
  hotfix   = { 1.00, 0.78, 0.30, 0.85 },
  announce = { 0.40, 0.73, 1.00, 0.85 },
  event    = { 0.75, 0.55, 1.00, 0.85 },
}

local function num(v, fallback) return type(v) == "number" and v or fallback end

-- Average neighbouring points down to at most MAX_POINTS, keeping the shape.
local function thin(pts)
  if #pts <= MAX_POINTS then return pts end
  local out, step = {}, #pts / MAX_POINTS
  for i = 0, MAX_POINTS - 1 do
    local a, b = floor(i * step) + 1, floor((i + 1) * step)
    local st, sp = 0, 0
    for k = a, b do st = st + pts[k][1]; sp = sp + pts[k][2] end
    out[#out + 1] = { st / (b - a + 1), sp / (b - a + 1) }
  end
  return out
end

local function shortMoney(c)
  if not c then return "?" end
  if c >= 10000 then return string.format("%.1fg", c / 10000) end
  if c >= 100 then return string.format("%.0fs", c / 100) end
  return string.format("%dc", floor(c + 0.5))
end

function ns.Chart(parent)
  local c = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  if ns.Backdrop then ns.Backdrop(c, { 0.03, 0.035, 0.05, 1 }, ns.Skin.border) end
  c.lines, c.usedLines = {}, 0
  c.marks, c.usedMarks = {}, 0
  c.labels, c.usedLabels = {}, 0
  local tries, waiting = 0, false     -- redraw retries before the first layout
  local view = {}                     -- span / t1 when you zoomed or moved; empty = default
  local drag, lastDraw = nil, 0
  local shown                         -- the forecast on screen
  local st = {}                       -- what's drawn: pts, X, Y, W, H (for the hover read-out)

  c.plot = CreateFrame("Frame", nil, c)
  -- rows: key on top, plot, dates under the plot, hints and credit at the bottom
  c.plot:SetPoint("TOPLEFT", 56, -36); c.plot:SetPoint("BOTTOMRIGHT", -16, 52)
  c.empty = ns.Text(c, "GoldOracleFont_Muted")
  c.empty:SetPoint("CENTER"); c.empty:SetWidth(300); c.empty:SetJustifyH("CENTER")
  c.legend = ns.Text(c, "GoldOracleFont_Muted")
  c.legend:SetPoint("TOPLEFT", 10, -10); c.legend:SetJustifyH("LEFT")
  c.legend:SetText("|cfff2cc59—|r price  |cffb3b8c7- -|r forecast  |cffffc74d|||r hotfix  |cff66bbff|||r blue post  |cffbf8cff|||r event")
  -- credit for older prices (Umbral Market's terms ask for it wherever prices show)
  c.credit = CreateFrame("Button", nil, c)
  c.credit:SetPoint("BOTTOMRIGHT", -10, 8); c.credit:SetSize(220, 16)
  c.credit.text = ns.Text(c.credit, "GoldOracleFont_Muted"); c.credit.text:SetAllPoints(); c.credit.text:SetJustifyH("RIGHT")
  c.credit.text:SetText("|cff66bbffData by Umbral Market|r")
  c.credit:SetScript("OnClick", function() ns.ShowLink("https://umbralmarket.com/forever", "Umbral Market") end)
  c.credit:Hide()
  c.hint = ns.Text(c, "GoldOracleFont_Muted")
  c.hint:SetPoint("BOTTOMLEFT", 10, 8); c.hint:SetJustifyH("LEFT")
  c.hint:SetText("wheel: zoom   drag: move   right-click: reset")

  -- crosshair (not pooled: always exists)
  c.crossLine = c.plot:CreateLine(nil, "OVERLAY")
  c.crossLine:SetThickness(1); c.crossLine:SetColorTexture(COLORS.cross[1], COLORS.cross[2], COLORS.cross[3], COLORS.cross[4])
  c.crossLine:Hide()
  c.crossDot = c.plot:CreateTexture(nil, "OVERLAY")
  c.crossDot:SetSize(6, 6); c.crossDot:SetColorTexture(1, 1, 1, 1); c.crossDot:Hide()
  c.crossText = ns.Text(c.plot, "GoldOracleFont_Body"); c.crossText:Hide()

  local function line(color, thick)
    c.usedLines = c.usedLines + 1
    local l = c.lines[c.usedLines]
    if not l then l = c.plot:CreateLine(nil, "ARTWORK"); c.lines[c.usedLines] = l end
    l:SetThickness(thick or 1.5)
    l:SetColorTexture(color[1], color[2], color[3], color[4] or 1)
    l:Show()
    return l
  end
  local function seg(x1, y1, x2, y2, color, thick)
    local l = line(color, thick)
    l:SetStartPoint("BOTTOMLEFT", c.plot, x1, y1)
    l:SetEndPoint("BOTTOMLEFT", c.plot, x2, y2)
  end
  local function dashed(x1, y1, x2, y2, color, thick)
    local dx, dy = x2 - x1, y2 - y1
    local len = math.sqrt(dx * dx + dy * dy)
    local n = max(1, floor(len / 8))
    for i = 0, n - 1 do
      local a, b = i / n, (i + 0.5) / n
      seg(x1 + dx * a, y1 + dy * a, x1 + dx * b, y1 + dy * b, color, thick)
    end
  end
  -- clip a segment to the plot's left/right edges (x only; the y scale always fits)
  local function clipSeg(x1, y1, x2, y2, W, draw, color, thick)
    if (x1 < 0 and x2 < 0) or (x1 > W and x2 > W) or x1 == x2 and (x1 < 0 or x1 > W) then return end
    if x1 < 0 and x2 ~= x1 then y1 = y1 + (y2 - y1) * (0 - x1) / (x2 - x1); x1 = 0 end
    if x2 > W and x2 ~= x1 then y2 = y1 + (y2 - y1) * (W - x1) / (x2 - x1); x2 = W end
    draw(x1, y1, x2, y2, color, thick)
  end
  local function label(text, point, x, y, justify)
    c.usedLabels = c.usedLabels + 1
    local fs = c.labels[c.usedLabels]
    if not fs then fs = ns.Text(c, "GoldOracleFont_Muted"); c.labels[c.usedLabels] = fs end
    fs:ClearAllPoints(); fs:SetPoint(point, c.plot, "BOTTOMLEFT", x, y)
    if justify then fs:SetJustifyH(justify) end
    fs:SetText(text); fs:Show()
    return fs
  end
  local function marker(x, h, color, title, body, url, urlLabel)
    c.usedMarks = c.usedMarks + 1
    local m = c.marks[c.usedMarks]
    if not m then
      m = CreateFrame("Button", nil, c.plot)
      m:SetSize(10, 10)
      m.tex = m:CreateTexture(nil, "OVERLAY"); m.tex:SetAllPoints()
      m:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        GameTooltip:AddLine(self.title, 1, 0.82, 0.3, true)
        for _, ln in ipairs(self.body or {}) do GameTooltip:AddLine(ln, 0.85, 0.85, 0.85, true) end
        if self.url then GameTooltip:AddLine("Click to copy the link to the post", 0.4, 0.73, 1) end
        GameTooltip:Show()
      end)
      m:SetScript("OnLeave", function() GameTooltip:Hide() end)
      m:SetScript("OnClick", function(self) if self.url then ns.ShowLink(self.url, self.urlLabel) end end)
      c.marks[c.usedMarks] = m
    end
    m.title, m.body, m.url, m.urlLabel = title, body, url, urlLabel
    m.tex:SetColorTexture(color[1], color[2], color[3], 1)
    m:ClearAllPoints(); m:SetPoint("CENTER", c.plot, "BOTTOMLEFT", x, h + 4)
    m:Show()
    dashed(x, 0, x, h, color, 1)
  end

  function c:Clear()
    for i = 1, #self.lines do self.lines[i]:Hide() end
    for i = 1, #self.marks do self.marks[i]:Hide() end
    for i = 1, #self.labels do self.labels[i]:Hide() end
    self.usedLines, self.usedMarks, self.usedLabels = 0, 0, 0
    self.empty:SetText("")
    self.credit:Hide()
    st = {}
  end

  -- The time window shown: by default the last 7 days (14 for the 7-day forecast)
  -- up to the forecast's end; zooming and moving change it.
  local function window(p, now)
    local horizon = p.horizon or 7
    local defEnd = now + horizon * DAY
    local defSpan = p.span or ((max(7, 2 * horizon) + horizon) * DAY)
    local span = view.span or defSpan
    local t1 = view.t1 or defEnd
    return t1 - span, t1, defEnd
  end

  -- Earliest price we have for the item (limits zooming out and moving left).
  local function firstPrice(id)
    local h = (shown and shown.series) or ns.db.prices[id]
    return h and h[1] and h[1][1] or nil
  end

  -- p: a forecast from ns.Predict (cur, target, low, high, horizon, signal).
  function c:SetForecast(p, keepView)
    if not keepView and (not shown or not p or shown.id ~= p.id) then view = {} end
    shown = p
    self:Clear()
    if not p then self.empty:SetText("Click an item to see its price chart."); return end
    local W = num(self.plot:GetWidth(), 0)
    local H = num(self.plot:GetHeight(), 0)
    if W < 50 or H < 30 then
      -- not laid out yet (first time the window opens): draw again next frame, a few
      -- times at most. A hidden chart is drawn by OnShow instead.
      tries = tries + 1
      if not waiting and C_Timer and tries <= 5 and self:IsVisible() == true then
        waiting = true
        C_Timer.After(0, function() waiting = false; if shown == p then self:SetForecast(p, true) end end)
      end
      return
    end
    tries = 0
    local now = ns.Now()
    local t0, t1 = window(p, now)
    self.t0, self.t1, self.W, self.H = t0, t1, W, H

    -- one point past each edge, so the line runs to the edge of the chart
    local all = p.series or ns.db.prices[p.id] or {}
    local pts = {}
    for i, smp in ipairs(all) do
      local nextIn = all[i + 1] and all[i + 1][1] >= t0
      local prevIn = all[i - 1] and all[i - 1][1] <= t1
      if smp[1] <= now and ((smp[1] >= t0 and smp[1] <= t1) or (smp[1] < t0 and nextIn) or (smp[1] > t1 and prevIn)) then
        pts[#pts + 1] = { smp[1], smp[2] }
      end
    end
    table.sort(pts, function(a, b) return a[1] < b[1] end)
    pts = thin(pts)
    if #pts < 2 then
      self.empty:SetText(p.series and (p.emptyText or "Not enough history yet.")
        or "Not enough price history here.\nScan on the auction house, run the companion,\nor zoom out (mouse wheel).")
      return
    end

    -- price scale from what's visible
    local lo, hi = math.huge, 0
    for _, pt in ipairs(pts) do if pt[1] >= t0 and pt[1] <= t1 then lo = min(lo, pt[2]); hi = max(hi, pt[2]) end end
    if now >= t0 and now <= t1 then
      for _, v in ipairs({ p.cur, p.target, p.low, p.high }) do if v then lo = min(lo, v); hi = max(hi, v) end end
    end
    if lo == math.huge then lo, hi = min(pts[1][2], pts[#pts][2]), max(pts[1][2], pts[#pts][2]) end
    if hi <= lo then hi = lo * 1.05 + 1 end
    local pad = (hi - lo) * 0.08
    lo, hi = max(0, lo - pad), hi + pad
    local function X(t) return (t - t0) / (t1 - t0) * W end
    local function Y(v) return max(0, min(H, (v - lo) / (hi - lo) * H)) end
    st = { X = X, Y = Y, pts = pts, W = W, H = H }

    -- grid and labels
    for i = 0, 2 do
      local v = lo + (hi - lo) * i / 2
      seg(0, Y(v), W, Y(v), COLORS.grid, 1)
      label(shortMoney(v), "RIGHT", -4, Y(v), "RIGHT")
    end
    local fmt = (t1 - t0) > 20 * DAY and "%d %b" or "%a %d"
    label(date(fmt, floor(t0)), "TOPLEFT", 0, -4, "LEFT")
    label(date(fmt, floor((t0 + t1) / 2)), "TOP", W / 2, -4, "CENTER")
    label(date(fmt, floor(t1)), "TOPRIGHT", W, -4, "RIGHT")
    if now >= t0 and now <= t1 then seg(X(now), 0, X(now), H, COLORS.now, 1) end

    -- price history
    for i = 2, #pts do
      clipSeg(X(pts[i - 1][1]), Y(pts[i - 1][2]), X(pts[i][1]), Y(pts[i][2]), W, seg, COLORS.price, 2)
    end
    -- older days from Umbral Market are on screen: show the credit
    local m = ns.market
    local ext = math.max((m and m.umbralUntil) or 0, ns.db.pastUntil or 0)
    if ext > 0 and t0 < ext and not p.series then self.credit:Show() end

    -- forecast from the current price, dashed, with the likely range fainter
    local cur = p.cur or pts[#pts][2]
    if p.target and now <= t1 then
      local col = (p.pct or 0) >= 0.04 and COLORS.up or ((p.pct or 0) <= -0.04 and COLORS.down or COLORS.flat)
      local faint = { col[1], col[2], col[3], 0.35 }
      local fEnd = now + (p.horizon or 7) * DAY
      local sx, sy = X(now), Y(cur)
      local last = pts[#pts]
      if last[1] < now then clipSeg(X(last[1]), Y(last[2]), sx, sy, W, dashed, COLORS.price, 1) end
      if p.low and p.high then
        clipSeg(sx, sy, X(fEnd), Y(p.high), W, dashed, faint, 1)
        clipSeg(sx, sy, X(fEnd), Y(p.low), W, dashed, faint, 1)
      end
      clipSeg(sx, sy, X(fEnd), Y(p.target), W, dashed, col, 2)
      if fEnd <= t1 then label(shortMoney(p.target), "RIGHT", X(fEnd) - 2, Y(p.target) + 9, "RIGHT") end
    end

    -- hotfix and blue-post markers
    local name = p.name and string.lower(p.name)
    for _, s in ipairs(ns.db.signals) do
      local mine = (s.id and s.id == p.id) or (not s.id and name and s.name and string.lower(s.name) == name)
      if mine and s.t and s.t >= t0 and s.t <= min(now, t1) then
        local col = (s.kind == "announce") and COLORS.announce or COLORS.hotfix
        local url = s.url or (ns.HistoryURL and ns.HistoryURL(s.src))
        local body = {}
        if s.src then body[#body + 1] = "From: " .. s.src end
        if s.line then body[#body + 1] = s.line end
        marker(X(s.t), H, col, date("%d %b", s.t) .. ": " .. (s.reason or "change"), body, url, s.src)
      end
    end
    -- calendar events in the window (the weekly reset is left out: it's every week)
    for _, ev in ipairs(p.series and {} or ns.db.events or {}) do
      if ev.t >= t0 and ev.t <= t1 then
        local body = { ev.auto and "From a blue post" or "From your calendar" }
        if ev.line then body[#body + 1] = ev.line end
        marker(X(ev.t), H, COLORS.event, date("%d %b", ev.t) .. ": " .. ev.name, body, ev.url, ev.name)
      end
    end
  end

  -- Interaction ------------------------------------------------------------------------
  local function cursorX()
    local x = GetCursorPosition and GetCursorPosition()
    local s = c.plot:GetEffectiveScale()
    local left = c.plot:GetLeft()
    if type(x) ~= "number" or type(s) ~= "number" or type(left) ~= "number" then return nil end
    return x / s - left
  end

  -- Zoom around the time under the cursor. steps > 0 zooms in.
  function c:Zoom(steps, atX)
    if not shown or not self.t0 then return end
    local now = ns.Now()
    local t0, t1 = self.t0, self.t1
    local span = t1 - t0
    local frac = (atX and self.W and self.W > 0) and max(0, min(1, atX / self.W)) or 0.5
    local anchor = t0 + frac * span
    local first = firstPrice(shown.id) or (now - 14 * DAY)
    local _, _, defEnd = window(shown, now)
    local maxSpan = max(defEnd - first, MIN_SPAN)
    local newSpan = max(MIN_SPAN, min(maxSpan, span * (0.8 ^ steps)))
    view.span = newSpan
    view.t1 = anchor - frac * newSpan + newSpan
    self:Pan(0)
  end

  -- Move by seconds (positive = later), kept between the first price and the forecast end.
  function c:Pan(dt)
    if not shown or not self.t0 then return end
    local now = ns.Now()
    local span = view.span or (self.t1 - self.t0)
    local first = firstPrice(shown.id) or (now - span)
    local _, _, defEnd = window(shown, now)
    local t1 = (view.t1 or self.t1) + dt
    t1 = min(defEnd, max(first + span, t1))
    view.span, view.t1 = span, t1
    self:SetForecast(shown, true)
  end

  function c:ResetView() view = {}; if shown then self:SetForecast(shown, true) end end

  -- Any value over time (net worth): pts = { {t, value}, ... } oldest first.
  -- opts: name, legend, span (seconds shown at first), emptyText.
  function c:SetSeries(pts, opts)
    opts = opts or {}
    self.legend:SetText(opts.legend or ("|cfff2cc59—|r " .. (opts.name or "value")))
    self.hint:SetText("wheel: zoom   drag: move   right-click: reset")
    -- show what exists: no wider than the history (at least 2 days), at most opts.span
    local span = opts.span or 30 * DAY
    if pts[1] then span = min(span, max(MIN_SPAN, (ns.Now() - pts[1][1]) * 1.15)) end
    self:SetForecast({ id = "series:" .. (opts.name or ""), name = opts.name, horizon = 0, series = pts,
      span = span, emptyText = opts.emptyText }, shown and shown.series ~= nil)
  end

  -- What's under the cursor: nearest price point, shown with a line, a dot and a label.
  local function crosshair(x)
    if not (st.pts and st.X and x) or x < 0 or x > (st.W or 0) then
      c.crossLine:Hide(); c.crossDot:Hide(); c.crossText:Hide(); return
    end
    local best, bd
    for _, pt in ipairs(st.pts) do
      local d = abs(st.X(pt[1]) - x)
      if not bd or d < bd then best, bd = pt, d end
    end
    if not best then return end
    local px, py = st.X(best[1]), st.Y(best[2])
    c.crossLine:SetStartPoint("BOTTOMLEFT", c.plot, px, 0); c.crossLine:SetEndPoint("BOTTOMLEFT", c.plot, px, st.H)
    c.crossLine:Show()
    c.crossDot:ClearAllPoints(); c.crossDot:SetPoint("CENTER", c.plot, "BOTTOMLEFT", px, py); c.crossDot:Show()
    local right = px > st.W / 2
    c.crossText:ClearAllPoints()
    c.crossText:SetPoint(right and "BOTTOMRIGHT" or "BOTTOMLEFT", c.plot, "BOTTOMLEFT", px + (right and -6 or 6), min(py + 6, st.H - 14))
    c.crossText:SetText(date("%a %d %b %H:%M", floor(best[1])) .. "  " .. ns.Money(best[2]))
    c.crossText:Show()
    c.hover = best
  end
  c.Crosshair = function(_, x) crosshair(x) end

  c.plot:EnableMouse(true)
  if c.plot.EnableMouseWheel then c.plot:EnableMouseWheel(true) end
  c.plot:SetScript("OnMouseWheel", function(_, delta) c:Zoom(delta, cursorX()) end)
  c.plot:SetScript("OnMouseDown", function(_, button)
    if button == "LeftButton" and c.t1 then drag = { x = cursorX(), t1 = c.t1, span = c.t1 - c.t0 } end
  end)
  c.plot:SetScript("OnMouseUp", function(_, button)
    if button == "RightButton" then c:ResetView() end
    drag = nil
  end)
  c.plot:SetScript("OnUpdate", function()
    local x = (c.plot:IsMouseOver() == true) and cursorX() or nil
    if drag and drag.x and x and c.W and c.W > 0 then
      local t = GetTime and GetTime() or 0
      if t - lastDraw > 0.03 then
        lastDraw = t
        view.span, view.t1 = drag.span, drag.t1
        c:Pan(-(x - drag.x) / c.W * drag.span)
      end
    end
    crosshair(x)
  end)
  c.plot:SetScript("OnLeave", function() crosshair(nil) end)

  c:SetScript("OnSizeChanged", function(self) if shown then self:SetForecast(shown, true) end end)
  c:SetScript("OnShow", function(self) if shown then self:SetForecast(shown, true) end end)
  return c
end

-- Chart window: opens when you click an item on the Forecast tab. Movable; Escape closes.
local win
function ns.ShowChart(p)
  if not p then return end
  if not win then
    win = CreateFrame("Frame", "GoldOracleChart", UIParent, "BackdropTemplate")
    win:SetSize(820, 480); win:SetPoint("CENTER", 0, 40)
    win:SetFrameStrata("FULLSCREEN"); win:SetClampedToScreen(true)   -- above the main window (DIALOG)
    if ns.Backdrop then ns.Backdrop(win, ns.Skin.bg, ns.Skin.accent) end
    win:EnableMouse(true); win:SetMovable(true); win:RegisterForDrag("LeftButton")
    win:SetScript("OnDragStart", win.StartMoving); win:SetScript("OnDragStop", win.StopMovingOrSizing)
    tinsert(UISpecialFrames, "GoldOracleChart")
    win.title = ns.Text(win, "GoldOracleFont_Title"); win.title:SetPoint("TOPLEFT", 14, -12)
    win.title:SetPoint("RIGHT", -50, 0); win.title:SetJustifyH("LEFT")
    if win.title.SetWordWrap then win.title:SetWordWrap(false) end
    win.sub = ns.Text(win, "GoldOracleFont_Body"); win.sub:SetPoint("TOPLEFT", 14, -40)
    win.sub:SetPoint("RIGHT", -14, 0); win.sub:SetJustifyH("LEFT")
    if win.sub.SetWordWrap then win.sub:SetWordWrap(false) end
    local close = ns.Button(win, "X", 26, 24, nil, "Close", "Escape also closes it.")
    close:SetPoint("TOPRIGHT", -10, -10)
    close:SetScript("OnClick", function() win:Hide() end)
    win.chart = ns.Chart(win)
    win.chart:SetPoint("TOPLEFT", 12, -66); win.chart:SetPoint("BOTTOMRIGHT", -12, 12)
  end
  local C = ns.C or {}
  win.title:SetText((p.name or ("item " .. p.id)) .. (C.muted or "") .. "  " .. (p.horizon or 7) .. "-day forecast|r")
  local range = (p.low and p.high) and string.format("  (likely %s - %s)", ns.Money(p.low), ns.Money(p.high)) or ""
  win.sub:SetText(string.format("%s now -> %s %+.0f%%%s   [%s]", ns.Money(p.cur), ns.Money(p.target),
    (p.pct or 0) * 100, range, p.signal or "HOLD"))
  win.p = p
  win:Show()
  if win.Raise then win:Raise() end
  win.chart:SetForecast(p)
end

-- Keep an open chart window in step with the Forecast tab (horizon switches, new prices).
function ns.UpdateChart(p)
  if win and win:IsShown() and p and win.p and win.p.id == p.id then ns.ShowChart(p) end
end

function ns.ChartShown() return win and win:IsShown() and win.p and win.p.id or nil end
