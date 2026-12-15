-- GoldOracle: price chart for one item, shown next to the forecast's reasoning.
--   solid line   price history (your scans and the market data)
--   dashed lines where the forecast expects the price to go, and its likely range
--   markers      hotfixes (gold), blue posts (blue) and calendar events (purple);
--                hover for what it was, click to copy the link to the post
local _, ns = ...

local floor, max, min = math.floor, math.max, math.min
local DAY = 86400
local MAX_POINTS = 160

local COLORS = {
  price    = { 0.95, 0.80, 0.35, 1 },
  grid     = { 1, 1, 1, 0.07 },
  now      = { 1, 1, 1, 0.25 },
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
  c.plot = CreateFrame("Frame", nil, c)
  c.plot:SetPoint("TOPLEFT", 44, -22); c.plot:SetPoint("BOTTOMRIGHT", -10, 18)
  c.empty = ns.Text(c, "GoldOracleFont_Muted")
  c.empty:SetPoint("CENTER"); c.empty:SetWidth(300); c.empty:SetJustifyH("CENTER")
  c.legend = ns.Text(c, "GoldOracleFont_Muted")
  c.legend:SetPoint("TOPLEFT", 8, -5); c.legend:SetJustifyH("LEFT")
  c.legend:SetText("|cfff2cc59—|r price   |cffb3b8c7- -|r forecast   |cffffc74d|||r hotfix   |cff66bbff|||r blue post   |cffbf8cff|||r event")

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
  end

  -- p: a forecast from ns.Predict (cur, target, low, high, horizon, signal).
  function c:SetForecast(p)
    self.p = p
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
        C_Timer.After(0, function() waiting = false; if self.p == p then self:SetForecast(p) end end)
      end
      return
    end
    tries = 0
    local now = ns.Now()
    local horizon = p.horizon or 7
    local back = max(7, 2 * horizon) * DAY
    local t0, t1 = now - back, now + horizon * DAY

    local pts = {}
    for _, smp in ipairs(ns.db.prices[p.id] or {}) do
      if smp[1] >= t0 and smp[1] <= now then pts[#pts + 1] = { smp[1], smp[2] } end
    end
    table.sort(pts, function(a, b) return a[1] < b[1] end)
    pts = thin(pts)
    if #pts < 2 then
      self.empty:SetText("Not enough price history yet.\nScan on the auction house or run the companion.")
      return
    end

    -- price scale
    local lo, hi = math.huge, 0
    for _, pt in ipairs(pts) do lo = min(lo, pt[2]); hi = max(hi, pt[2]) end
    for _, v in ipairs({ p.cur, p.target, p.low, p.high }) do if v then lo = min(lo, v); hi = max(hi, v) end end
    if hi <= lo then hi = lo * 1.05 + 1 end
    local pad = (hi - lo) * 0.08
    lo, hi = max(0, lo - pad), hi + pad
    local function X(t) return (t - t0) / (t1 - t0) * W end
    local function Y(v) return (v - lo) / (hi - lo) * H end

    -- grid and labels
    for i = 0, 2 do
      local v = lo + (hi - lo) * i / 2
      seg(0, Y(v), W, Y(v), COLORS.grid, 1)
      label(shortMoney(v), "RIGHT", -4, Y(v), "RIGHT")
    end
    label(date("%d %b", t0), "TOPLEFT", 0, -2, "LEFT")
    label("now", "TOP", X(now), -2, "CENTER")
    label(date("%d %b", t1), "TOPRIGHT", W, -2, "RIGHT")
    seg(X(now), 0, X(now), H, COLORS.now, 1)

    -- price history
    for i = 2, #pts do
      seg(X(pts[i - 1][1]), Y(pts[i - 1][2]), X(pts[i][1]), Y(pts[i][2]), COLORS.price, 2)
    end

    -- forecast from the current price, dashed, with the likely range fainter
    local cur = p.cur or pts[#pts][2]
    local lastX, lastY = X(pts[#pts][1]), Y(pts[#pts][2])
    if p.target then
      local col = (p.pct or 0) >= 0.04 and COLORS.up or ((p.pct or 0) <= -0.04 and COLORS.down or COLORS.flat)
      local faint = { col[1], col[2], col[3], 0.35 }
      local sx, sy = X(now), Y(cur)
      if lastX < sx - 1 then dashed(lastX, lastY, sx, sy, COLORS.price, 1) end
      if p.low and p.high then
        dashed(sx, sy, X(t1), Y(p.high), faint, 1)
        dashed(sx, sy, X(t1), Y(p.low), faint, 1)
      end
      dashed(sx, sy, X(t1), Y(p.target), col, 2)
      label(shortMoney(p.target), "RIGHT", X(t1) - 2, Y(p.target) + 9, "RIGHT")
    end

    -- hotfix and blue-post markers
    local name = p.name and string.lower(p.name)
    for _, s in ipairs(ns.db.signals) do
      local mine = (s.id and s.id == p.id) or (not s.id and name and s.name and string.lower(s.name) == name)
      if mine and s.t and s.t >= t0 and s.t <= now then
        local col = (s.kind == "announce") and COLORS.announce or COLORS.hotfix
        local url = s.url or (ns.HistoryURL and ns.HistoryURL(s.src))
        local body = {}
        if s.src then body[#body + 1] = "From: " .. s.src end
        if s.line then body[#body + 1] = s.line end
        marker(X(s.t), H, col, date("%d %b", s.t) .. ": " .. (s.reason or "change"), body, url, s.src)
      end
    end
    -- calendar events in the window (the weekly reset is left out: it's every week)
    for _, ev in ipairs(ns.UpcomingEvents and ns.UpcomingEvents(t0) or {}) do
      if not ev.weekly and ev.t >= t0 and ev.t <= t1 then
        local body = { ev.auto and "From a blue post" or "From your calendar" }
        if ev.line then body[#body + 1] = ev.line end
        marker(X(ev.t), H, COLORS.event, date("%d %b", ev.t) .. ": " .. ev.name, body, ev.url, ev.name)
      end
    end
  end

  c:SetScript("OnSizeChanged", function(self) if self.p then self:SetForecast(self.p) end end)
  c:SetScript("OnShow", function(self) if self.p then self:SetForecast(self.p) end end)
  return c
end
