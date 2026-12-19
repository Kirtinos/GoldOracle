-- GoldOracle: price chart for one item.
--   line + soft fill   price history (your scans, Blizzard's market data, older days from
--                      Umbral Market when the companion has them)
--   dashed line + fan  where the forecast expects the price to go, and its likely range
--   flags              hotfixes, blue posts and calendar events; hover for what it was,
--                      click to copy the link to the post
--   bars               how many were listed (from your scans), crafting cost as a floor
-- Mouse: wheel zooms, drag moves, hover reads a price, right-click resets the view.
-- ns.Chart(parent, { compact = true }) is the small preview on the Forecast tab.
local _, ns = ...

local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local DAY = 86400
local MAX_POINTS = 160
local MIN_SPAN = 2 * DAY
local STRIP = 3          -- width of the fill strips under the line

local function num(v, fallback) return type(v) == "number" and v or fallback end
local function col(role) return ns.Color and ns.Color(role) or { 1, 1, 1, 1 } end
local function rgba(c, a) return c[1], c[2], c[3], a or c[4] or 1 end

-- Average neighbouring points down to at most MAX_POINTS, keeping the shape.
local function thin(pts)
  if #pts <= MAX_POINTS then return pts end
  local out, step = {}, #pts / MAX_POINTS
  for i = 0, MAX_POINTS - 1 do
    local a, b = floor(i * step) + 1, floor((i + 1) * step)
    local st, sp, sq, nq = 0, 0, 0, 0
    for k = a, b do
      st = st + pts[k][1]; sp = sp + pts[k][2]
      if pts[k][3] then sq = max(sq, pts[k][3]); nq = nq + 1 end
    end
    out[#out + 1] = { st / (b - a + 1), sp / (b - a + 1), nq > 0 and sq or nil }
  end
  return out
end

local function shortMoney(c)
  if not c then return "?" end
  if c >= 10000 then
    local g = c / 10000
    return g >= 100 and string.format("%.0fg", g) or string.format("%.1fg", g)
  end
  if c >= 100 then return string.format("%.0fs", c / 100) end
  return string.format("%dc", floor(c + 0.5))
end
ns.ShortMoney = shortMoney
-- A big move in words: "8s to 25s" (and "x3" when it more than doubled).
function ns.MoveText(m)
  local from, to = m.base or m.from[2], m.to[2]
  local t = shortMoney(from) .. " to " .. shortMoney(to)
  if from > 0 and to / from >= 2 then t = t .. string.format(" (x%.0f)", to / from) end
  return t
end

-- A small rounded label (pill): price on the axis, "now", the forecast's end.
local function makePill(parent)
  local f = CreateFrame("Frame", nil, parent)
  f:SetSize(40, 18)
  f.box = ns.Box(f, { radius = 9, fill = "text", border = { 0, 0, 0, 0 } })
  f.text = ns.Text(f, "GoldOracleFont_Small")
  f.text:SetPoint("CENTER", 0, 0)
  function f:Set(text, fill, textColor, border)
    self.text:SetText(text)
    self:SetWidth(max(28, (self.text:GetStringWidth() or 20) + 16))
    self.box.opts.fill, self.box.opts.border = fill, border or { 0, 0, 0, 0 }
    self.box:Paint()
    local tc = col(textColor or "dark")
    self.text:SetTextColor(tc[1], tc[2], tc[3])
    self:Show()
  end
  return f
end

function ns.Chart(parent, opts)
  opts = opts or {}
  local compact = opts.compact
  local c = CreateFrame("Frame", nil, parent)
  c.compact = compact
  c.highDot, c.endDot, c.nowDot, c.vol, c.series, c.seriesOpts, c.usedUmbral = false, false, false, false, false, false, false
  c.pickDot, c.picked, c.onPick = false, false, false
  c.lines, c.usedLines = {}, 0
  c.rects, c.usedRects = {}, 0
  c.marks, c.usedMarks = {}, 0
  c.labels, c.usedLabels = {}, 0
  c.pills, c.usedPills = {}, 0
  c.show = { events = true, forecast = true, volume = true, floor = true }
  local tries, waiting = 0, false     -- redraw retries before the first layout
  local view = {}                     -- span / t1 when you zoomed or moved; empty = default
  local drag, lastDraw = nil, 0
  local shown                         -- the forecast on screen
  local compare                       -- { { pts, name, color }, ... } drawn as extra lines
  local st = {}                       -- what's drawn: pts, X, Y, W, H (for the hover read-out)

  c.plot = CreateFrame("Frame", nil, c)
  if compact then
    c.plot:SetPoint("TOPLEFT", 2, -10); c.plot:SetPoint("BOTTOMRIGHT", -2, 22)
  else
    -- flags on top, price axis on the right, listed bars and dates below
    c.plot:SetPoint("TOPLEFT", 12, -30); c.plot:SetPoint("BOTTOMRIGHT", -56, 80)
    c.vol = CreateFrame("Frame", nil, c)
    c.vol:SetPoint("TOPLEFT", c.plot, "BOTTOMLEFT", 0, -14); c.vol:SetPoint("TOPRIGHT", c.plot, "BOTTOMRIGHT", 0, -14)
    c.vol:SetHeight(40)
  end
  c.empty = ns.Text(c, "GoldOracleFont_Muted")
  c.empty:SetPoint("CENTER"); c.empty:SetWidth(320); c.empty:SetJustifyH("CENTER")
  -- kept for older callers; the window shows the legend itself
  c.legend = ns.Text(c, "GoldOracleFont_Muted"); c.legend:SetPoint("TOPLEFT", 10, -8); c.legend:Hide()
  c.credit = CreateFrame("Button", nil, c); c.credit:SetSize(1, 1); c.credit:Hide()
  c.hint = ns.Text(c, "GoldOracleFont_Muted"); c.hint:Hide()

  -- crosshair, tooltip and axis pill (not pooled: always exist)
  c.crossV, c.crossH = {}, {}
  c.crossDot = ns.Dot(c.plot, 11, "accent", "OVERLAY"); c.crossDot:Hide()
  c.crossIn = ns.Dot(c.plot, 6, "text", "OVERLAY"); c.crossIn:SetDrawLayer("OVERLAY", 2); c.crossIn:Hide()
  c.tip = CreateFrame("Frame", nil, c.plot)
  c.tip:SetFrameLevel((c.plot:GetFrameLevel() or 1) + 10)
  c.tip:SetSize(150, 70)
  c.tip.box = ns.Box(c.tip, { radius = 10, fill = "solid", border = "selBorder" })
  c.tip.head = ns.Text(c.tip, "GoldOracleFont_Body"); c.tip.head:SetPoint("TOPLEFT", 10, -8)
  c.crossText = ns.Text(c.tip, "GoldOracleFont_Body"); c.crossText:SetPoint("TOPLEFT", c.tip.head, "BOTTOMLEFT", 0, -3)
  c.crossText:SetJustifyH("LEFT")
  c.tip:Hide()
  c.axisPill = makePill(c); c.axisPill:Hide()

  local function line(color, thick)
    c.usedLines = c.usedLines + 1
    local l = c.lines[c.usedLines]
    if not l then l = c.plot:CreateLine(nil, "ARTWORK"); c.lines[c.usedLines] = l end
    l:SetThickness(thick or 1.5)
    l:SetColorTexture(rgba(color))
    l:Show()
    return l
  end
  local function seg(x1, y1, x2, y2, color, thick)
    local l = line(color, thick)
    l:SetStartPoint("BOTTOMLEFT", c.plot, x1, y1)
    l:SetEndPoint("BOTTOMLEFT", c.plot, x2, y2)
  end
  local function dashed(x1, y1, x2, y2, color, thick, dash)
    local dx, dy = x2 - x1, y2 - y1
    local len = math.sqrt(dx * dx + dy * dy)
    local n = max(1, floor(len / (dash or 8)))
    for i = 0, n - 1 do
      local a, b = i / n, (i + 0.55) / n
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
  -- plain rectangles (fill strips, bars, shading), in the plot or the volume strip
  local function rect(holder, x, y, w, h, top, bottom, sub)
    c.usedRects = c.usedRects + 1
    local t = c.rects[c.usedRects]
    if not t then t = c:CreateTexture(nil, "BACKGROUND"); c.rects[c.usedRects] = t end
    t:SetDrawLayer("BACKGROUND", sub or 2)
    t:ClearAllPoints(); t:SetPoint("BOTTOMLEFT", holder, "BOTTOMLEFT", x, y); t:SetSize(max(w, 0.5), max(h, 0.5))
    ns.Gradient(t, top, bottom or top)
    t:Show()
    return t
  end
  local function label(text, point, x, y, justify, holder, font)
    c.usedLabels = c.usedLabels + 1
    local fs = c.labels[c.usedLabels]
    if not fs then fs = ns.Text(c, "GoldOracleFont_Small"); c.labels[c.usedLabels] = fs end
    fs:SetFontObject(font or "GoldOracleFont_Small")
    fs:ClearAllPoints(); fs:SetPoint(point, holder or c.plot, "BOTTOMLEFT", x, y)
    if justify then fs:SetJustifyH(justify) end
    fs:SetText(text); fs:SetTextColor(rgba(col("muted"))); fs:Show()
    return fs
  end
  local function pill(text, point, x, y, fill, textColor, border)
    c.usedPills = c.usedPills + 1
    local p = c.pills[c.usedPills]
    if not p then p = makePill(c.plot); c.pills[c.usedPills] = p end
    p:ClearAllPoints(); p:SetPoint(point, c.plot, "BOTTOMLEFT", x, y)
    p:SetFrameLevel((c.plot:GetFrameLevel() or 1) + 5)
    p:Set(text, fill, textColor, border)
    return p
  end
  -- event flag: small rounded square on top with a name, dashed line down the chart
  local lastFlagX = -1000
  local function marker(x, h, role, title, body, url, urlLabel, short)
    c.usedMarks = c.usedMarks + 1
    local m = c.marks[c.usedMarks]
    if not m then
      m = CreateFrame("Button", nil, c.plot)
      m:SetSize(11, 11)
      m.sq = CreateFrame("Frame", nil, m); m.sq:SetAllPoints()
      m.sq.box = ns.Box(m.sq, { radius = 3, fill = "accent" })
      m.name = ns.Text(m, "GoldOracleFont_Small"); m.name:SetPoint("LEFT", m, "RIGHT", 4, 0)
      m:SetScript("OnEnter", function(self)
        GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
        local A = ns.Skin.accent
        GameTooltip:AddLine(self.title, A[1], A[2], A[3], true)
        for _, ln in ipairs(self.body or {}) do GameTooltip:AddLine(ln, 0.85, 0.85, 0.85, true) end
        if self.url then GameTooltip:AddLine("Click to copy the link to the post", 0.62, 0.83, 1) end
        GameTooltip:Show()
      end)
      m:SetScript("OnLeave", function() GameTooltip:Hide() end)
      m:SetScript("OnClick", function(self) if self.url then ns.ShowLink(self.url, self.urlLabel) end end)
      c.marks[c.usedMarks] = m
    end
    m.title, m.body, m.url, m.urlLabel = title, body, url, urlLabel
    m.sq.box:SetFill(role)
    m:ClearAllPoints(); m:SetPoint("CENTER", c.plot, "BOTTOMLEFT", x, h + (compact and 2 or 12))
    if compact then m:SetSize(7, 7) end
    local cc = col(role)
    m.name:SetText((not compact and short and x - lastFlagX > 90) and short or "")
    m.name:SetTextColor(cc[1], cc[2], cc[3])
    if m.name:GetText() ~= "" then lastFlagX = x end
    m:Show()
    dashed(x, 0, x, h + (compact and 0 or 6), { cc[1], cc[2], cc[3], 0.75 }, 1, 6)
  end

  function c:Clear()
    for i = 1, #self.lines do self.lines[i]:Hide() end
    for i = 1, #self.rects do self.rects[i]:Hide() end
    for i = 1, #self.marks do self.marks[i]:Hide() end
    for i = 1, #self.labels do self.labels[i]:Hide() end
    for i = 1, #self.pills do self.pills[i]:Hide() end
    self.usedLines, self.usedRects, self.usedMarks, self.usedLabels, self.usedPills = 0, 0, 0, 0, 0
    self.empty:SetText("")
    lastFlagX = -1000
    self.usedUmbral = false
    st = {}
  end

  -- The time window shown: by default the last 14 days up to the forecast's end (30 days
  -- for the full chart); zooming, moving and the range buttons change it.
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
    local h = (shown and (shown.series or shown.hist)) or ns.db.prices[id]
    return h and h[1] and h[1][1] or nil
  end

  -- p: a forecast from ns.Predict (cur, target, low, high, horizon, signal).
  function c:SetForecast(p, keepView)
    if not keepView and (not shown or not p or shown.id ~= p.id) then view = {}; compare = nil end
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
    local series = p.series ~= nil

    -- one point past each edge, so the line runs to the edge of the chart
    local all = p.series or p.hist or ns.db.prices[p.id] or {}     -- hist: the Market tab's whole-house history
    local pts = {}
    for i, smp in ipairs(all) do
      local nextIn = all[i + 1] and all[i + 1][1] >= t0
      local prevIn = all[i - 1] and all[i - 1][1] <= t1
      if smp[1] <= now and ((smp[1] >= t0 and smp[1] <= t1) or (smp[1] < t0 and nextIn) or (smp[1] > t1 and prevIn)) then
        pts[#pts + 1] = { smp[1], smp[2], smp[3] }
      end
    end
    table.sort(pts, function(a, b) return a[1] < b[1] end)
    pts = thin(pts)
    if #pts < 2 then
      self.empty:SetText((series or p.emptyText) and (p.emptyText or "Not enough history yet.")
        or "Not enough price history here.\nScan on the auction house, run the companion,\nor zoom out (mouse wheel).")
      if self.vol then self.vol:Hide() end
      return
    end

    -- price scale from what's visible
    local lo, hi = math.huge, 0
    for _, pt in ipairs(pts) do if pt[1] >= t0 and pt[1] <= t1 then lo = min(lo, pt[2]); hi = max(hi, pt[2]) end end
    if compare and not compact then             -- the compared lines fit on the chart too
      for _, cmp in ipairs(compare) do
        if cmp.k then
          for _, smp in ipairs(cmp.pts or {}) do
            if smp[1] >= t0 and smp[1] <= min(t1, now) then
              local v = smp[2] * cmp.k
              lo = min(lo, v); hi = max(hi, v)
            end
          end
        end
      end
    end
    local showFc = self.show.forecast and not series
    if now >= t0 and now <= t1 and showFc then
      for _, v in ipairs({ p.cur, p.target, p.low, p.high }) do if v then lo = min(lo, v); hi = max(hi, v) end end
    end
    local floorPrice = (not series and self.show.floor and ns.CraftFloor) and ns.CraftFloor(p.id) or nil
    if floorPrice and floorPrice > lo * 0.6 and floorPrice < hi * 1.4 then lo = min(lo, floorPrice); hi = max(hi, floorPrice) else floorPrice = nil end
    if lo == math.huge then lo, hi = min(pts[1][2], pts[#pts][2]), max(pts[1][2], pts[#pts][2]) end
    if hi <= lo then hi = lo * 1.05 + 1 end
    local pad = (hi - lo) * 0.10
    lo, hi = max(0, lo - pad), hi + pad
    local function X(t) return (t - t0) / (t1 - t0) * W end
    local function Y(v) return max(0, min(H, (v - lo) / (hi - lo) * H)) end
    st = { X = X, Y = Y, pts = pts, W = W, H = H, lo = lo, hi = hi }
    local tint, accent = col("tint"), col("accent")
    local volOn = false
    if self.vol and self.show.volume and not series then
      for _, pt in ipairs(pts) do if pt[3] and pt[1] >= t0 then volOn = true; break end end
    end

    -- forecast area: a lighter band from now to the end
    if showFc and now >= t0 and now < t1 then
      rect(self.plot, X(now), 0, W - X(now), H + (compact and 0 or 14), { tint[1], tint[2], tint[3], 0.04 }, nil, 0)
    end
    -- grid and labels
    if not compact then
      local rows = 4
      local lastText
      for i = 0, rows do
        local v = lo + (hi - lo) * i / rows
        seg(0, Y(v), W, Y(v), { tint[1], tint[2], tint[3], 0.08 }, 1)
        local t = shortMoney(v)
        if t ~= lastText then label(t, "LEFT", W + 8, Y(v), "LEFT") end   -- tiny ranges: no "2c 2c 2c"
        lastText = t
      end
      -- dates under the plot; a day that repeats shows its time instead ("Wed 16", "12:00")
      local span = t1 - t0
      local fmt = span > 20 * DAY and "%b %d" or "%a %d"
      local nT = 5
      local prevDay
      for i = 0, nT do
        local t = t0 + span * i / nT
        local just = (i == 0) and "LEFT" or ((i == nT) and "RIGHT" or "CENTER")
        local pt = (i == 0) and "TOPLEFT" or ((i == nT) and "TOPRIGHT" or "TOP")
        local text = date(fmt, floor(t))
        if text == prevDay then text = date("%H:%M", floor(t)) else prevDay = text end
        label(text, pt, X(t), volOn and -60 or -8, just)
      end
    end

    -- soft fill under the price line (thin vertical strips, fading downwards)
    local function yAt(x)
      for i = 2, #pts do
        local xa, xb = X(pts[i - 1][1]), X(pts[i][1])
        if x >= xa and x <= xb then
          local f = (xb > xa) and (x - xa) / (xb - xa) or 0
          return Y(pts[i - 1][2] + (pts[i][2] - pts[i - 1][2]) * f)
        end
      end
    end
    local xStart, xEnd = max(0, X(pts[1][1])), min(W, X(pts[#pts][1]))
    local x = xStart
    while x < xEnd do
      local y = yAt(x + STRIP / 2)
      if y and y > 0 then
        rect(self.plot, x, 0, min(STRIP, xEnd - x), y, { accent[1], accent[2], accent[3], 0.34 * (y / H) + 0.02 },
          { accent[1], accent[2], accent[3], 0 }, 1)
      end
      x = x + STRIP
    end

    -- crafting cost floor
    if floorPrice then
      local a2 = col("accent2")
      dashed(0, Y(floorPrice), W, Y(floorPrice), { a2[1], a2[2], a2[3], 0.8 }, 1, 6)
      if not compact then
        local fs = label("crafting floor " .. shortMoney(floorPrice), "BOTTOMLEFT", 6, Y(floorPrice) + 3, "LEFT")
        fs:SetTextColor(a2[1], a2[2], a2[3])
      end
    end

    -- price history
    for i = 2, #pts do
      clipSeg(X(pts[i - 1][1]), Y(pts[i - 1][2]), X(pts[i][1]), Y(pts[i][2]), W, seg, accent, compact and 2 or 2.4)
    end
    -- older days from Umbral Market are on screen: the window shows the credit
    local m = ns.market
    local ext = math.max((m and m.umbralUntil) or 0, ns.db.pastUntil or 0)
    if ext > 0 and t0 < ext and not series then self.usedUmbral = true end

    -- other items, each in its own colour, scaled so its average matches this item's over the
    -- time both have prices (worked out once per item, not per view: zooming and moving keep
    -- every line in place, just like the item's own line)
    if compare and not compact then
      for _, cmp in ipairs(compare) do
        local cp, all = {}, cmp.pts or {}
        for i, smp in ipairs(all) do          -- plus one point past each edge, like the main line
          local nextIn = all[i + 1] and all[i + 1][1] >= t0
          local prevIn = all[i - 1] and all[i - 1][1] <= t1
          if smp[1] <= now and ((smp[1] >= t0 and smp[1] <= t1) or (smp[1] < t0 and nextIn) or (smp[1] > t1 and prevIn)) then
            cp[#cp + 1] = smp
          end
        end
        if cmp.k and #cp >= 2 then
          for i = 2, #cp do
            clipSeg(X(cp[i - 1][1]), Y(cp[i - 1][2] * cmp.k), X(cp[i][1]), Y(cp[i][2] * cmp.k), W, seg, cmp.color, 1.6)
          end
        end
      end
    end

    -- highest point on screen
    local highPt, highFs
    if not compact and not series then
      local best
      for _, pt in ipairs(pts) do if pt[1] >= t0 and pt[1] <= t1 and (not best or pt[2] > best[2]) then best = pt end end
      if best then
        local good = col("good")
        local hx, hy = X(best[1]), Y(best[2])
        local fs = label("high " .. ns.Money(best[2]), "BOTTOM", hx, hy + 8, "CENTER")
        fs:SetTextColor(good[1], good[2], good[3])
        highPt, highFs = best, fs
        if not self.highDot then self.highDot = ns.Dot(self.plot, 7, "good", "OVERLAY") end
        self.highDot:ClearAllPoints(); self.highDot:SetPoint("CENTER", self.plot, "BOTTOMLEFT", hx, hy); self.highDot:Show()
      end
    elseif self.highDot then
      self.highDot:Hide()
    end

    -- forecast from the current price: dashed line, likely range as a fan, label at the end
    local cur = p.cur or pts[#pts][2]
    if showFc and p.target and now <= t1 and now >= t0 then
      local role = (p.pct or 0) >= 0.04 and "good" or ((p.pct or 0) <= -0.04 and "bad" or "muted")
      local fc = col(role)
      local fEnd = now + (p.horizon or 7) * DAY
      local sx, sy = X(now), Y(cur)
      local last = pts[#pts]
      if last[1] < now then clipSeg(X(last[1]), Y(last[2]), sx, sy, W, dashed, accent, 1) end
      local ex = X(fEnd)
      if p.low and p.high then
        local x2 = sx
        while x2 < min(ex, W) do
          local f = (ex > sx) and (x2 + STRIP / 2 - sx) / (ex - sx) or 0
          local yl = sy + (Y(p.low) - sy) * f
          local yh = sy + (Y(p.high) - sy) * f
          rect(self.plot, x2, min(yl, yh), STRIP, abs(yh - yl), { fc[1], fc[2], fc[3], 0.06 + 0.18 * f }, nil, 3)
          x2 = x2 + STRIP
        end
        clipSeg(sx, sy, ex, Y(p.high), W, dashed, { fc[1], fc[2], fc[3], 0.35 }, 1)
        clipSeg(sx, sy, ex, Y(p.low), W, dashed, { fc[1], fc[2], fc[3], 0.35 }, 1)
      end
      clipSeg(sx, sy, ex, Y(p.target), W, dashed, fc, compact and 1.8 or 2.2)
      if fEnd <= t1 and not compact then
        if not self.endDot then self.endDot = ns.Dot(self.plot, 8, role, "OVERLAY") end
        local endDot = self.endDot
        endDot.dot:SetRole(role)
        endDot:ClearAllPoints(); endDot:SetPoint("CENTER", self.plot, "BOTTOMLEFT", ex, Y(p.target)); endDot:Show()
        pill(string.format("%s in %d days", shortMoney(p.target), p.horizon or 7), "TOPRIGHT", ex - 4, Y(p.target) - 8,
          { fc[1] * 0.45, fc[2] * 0.25, fc[3] * 0.2, 0.55 }, role, { fc[1], fc[2], fc[3], 0.6 })
      elseif self.endDot then
        self.endDot:Hide()
      end
    elseif self.endDot then
      self.endDot:Hide()
    end
    -- now: line, dot and a pill under the chart
    if now >= t0 and now <= t1 and not series then
      seg(X(now), 0, X(now), H + (compact and 0 or 14), { tint[1], tint[2], tint[3], 0.45 }, 1)
      -- (the "now" pill sits just under the chart)
      if not compact then
        if not self.nowDot then self.nowDot = ns.Dot(self.plot, 10, "accent", "OVERLAY") end
        self.nowDot:ClearAllPoints(); self.nowDot:SetPoint("CENTER", self.plot, "BOTTOMLEFT", X(now), Y(cur)); self.nowDot:Show()
        pill("now", "TOP", X(now), -2, "accent", "dark")
      end
    elseif self.nowDot then
      self.nowDot:Hide()
    end

    -- the moment you clicked
    if c.picked and not compact and c.picked[1] >= t0 and c.picked[1] <= t1 then
      local A = col("accent")
      local px, py = X(c.picked[1]), Y(c.picked[2])
      seg(px, 0, px, H, { A[1], A[2], A[3], 0.9 }, 1.6)
      if not self.pickDot then self.pickDot = ns.Dot(self.plot, 12, "accent", "OVERLAY") end
      self.pickDot:ClearAllPoints(); self.pickDot:SetPoint("CENTER", self.plot, "BOTTOMLEFT", px, py); self.pickDot:Show()
    elseif self.pickDot then
      self.pickDot:Hide()
    end

    -- hotfix and blue-post markers (also kept as possible causes of the big moves)
    local causes = {}
    if self.show.events then
      local name = p.name and string.lower(p.name)
      for _, s in ipairs(series and {} or ns.db.signals) do
        local mine = (s.id and s.id == p.id) or (not s.id and name and s.name and string.lower(s.name) == name)
        if mine and s.t and s.t >= t0 and s.t <= min(now, t1) then
          local role = (s.kind == "announce") and "accent2" or "accent"
          local url = s.url or (ns.HistoryURL and ns.HistoryURL(s.src))
          local body = {}
          if s.src then body[#body + 1] = "From: " .. s.src end
          if s.line then body[#body + 1] = s.line end
          marker(X(s.t), H, role, date("%d %b", s.t) .. ": " .. (s.reason or "change"), body, url, s.src,
            s.kind == "announce" and "Blue post" or "Hotfix")
          causes[#causes + 1] = { t = s.t, dir = s.dir, role = role, label = s.kind == "announce" and "blue post" or "hotfix",
            why = s.reason, line = s.line, src = s.src }
        end
      end
      -- calendar events in the window (the weekly reset is left out: it's every week)
      -- only events that move this item: the rest are never shown or named as a cause
      local function related(ev) return p.id and ns.EventAffects and ns.EventAffects(ev, p.id) end
      for _, ev in ipairs(series and {} or ns.db.events or {}) do
        if not related(ev) then
          -- skip
        elseif ev.t >= t0 and ev.t <= t1 then
          local body = { ev.auto and "From a blue post" or (ev.kind == "holiday" and "From the in-game calendar" or "From your calendar") }
          if ev.line then body[#body + 1] = ev.line end
          local short = ev.name and (#ev.name > 14 and (ev.name:sub(1, 13) .. "…") or ev.name)
          marker(X(ev.t), H, "muted", date("%d %b", ev.t) .. ": " .. ev.name, body, ev.url, ev.name, short)
        end
        if related(ev) and ev.t <= t1 and (ev.endT or ev.t) >= t0 and ev.t <= now then
          causes[#causes + 1] = { t = ev.t, endT = ev.endT, role = "muted", label = ev.name, why = ev.name }
        end
      end
    end

    -- Big moves and what probably caused them: each rise or fall of 12% or more on screen
    -- is matched with the hotfix, post or event closest to where it started (from 2 days
    -- before the move up to its turn). A dashed line joins the event to the peak or dip,
    -- and a pill there says how big the move was and why.
    st.moves = {}
    local placed = {}
    local reset = ns.Buyout(p.id)
    if reset and not compact and not series and not compare and (p.plain or self.show.events)
        and reset.t >= t0 and reset.t <= min(now, t1) then
      local text = string.format("Likely buy-out · %d sold · relisted x%.1f", reset.units, reset.relist / reset.base)
      local x, y = X(reset.t), Y(reset.price)
      local note = pill(text, "BOTTOM", x, y, "dark", "good", col("good"))
      local w = note:GetWidth()
      local left = max(0, min(W - w, x - w / 2))
      local bottom = y + 32 < H and y + 9 or max(0, y - 28)
      if bottom < y and x > w + 12 then left, bottom = x - w - 12, y - 9 end
      note:ClearAllPoints()
      note:SetPoint("BOTTOMLEFT", self.plot, "BOTTOMLEFT", left, bottom)
      placed[1] = { left, bottom, left + w, bottom + 18 }
      if highPt and abs(X(highPt[1]) - x) < w / 2 + 38 then highFs:SetText("") end
    end
    if not compact and not series and self.show.events then
      local vis = {}
      for _, pt in ipairs(pts) do if pt[1] >= t0 and pt[1] <= min(now, t1) then vis[#vis + 1] = pt end end
      local TH = 0.12
      local moves = {}
      if #vis >= 4 then
        local lo, hi = vis[1], vis[1]
        local dir, start, ext = 0, nil, nil
        for i = 2, #vis do
          local v = vis[i]
          if dir == 0 then
            if v[2] < lo[2] then lo = v end
            if v[2] > hi[2] then hi = v end
            if v[2] >= lo[2] * (1 + TH) and lo[1] < v[1] then dir, start, ext = 1, lo, v
            elseif v[2] <= hi[2] * (1 - TH) and hi[1] < v[1] then dir, start, ext = -1, hi, v end
          elseif dir == 1 then
            if v[2] > ext[2] then ext = v
            elseif v[2] <= ext[2] * (1 - TH) then moves[#moves + 1] = { from = start, to = ext, dir = 1 }; dir, start, ext = -1, ext, v end
          else
            if v[2] < ext[2] then ext = v
            elseif v[2] >= ext[2] * (1 + TH) then moves[#moves + 1] = { from = start, to = ext, dir = -1 }; dir, start, ext = 1, ext, v end
          end
        end
        if dir ~= 0 then moves[#moves + 1] = { from = start, to = ext, dir = dir } end
      end
      for _, m in ipairs(moves) do m.pct = m.to[2] / m.from[2] - 1 end
      table.sort(moves, function(a, b) return abs(a.pct) > abs(b.pct) end)
      local function priceAt(t)
        for i = 2, #pts do
          if pts[i][1] >= t then
            local a, b = pts[i - 1], pts[i]
            local f = (b[1] > a[1]) and (t - a[1]) / (b[1] - a[1]) or 0
            return a[2] + (b[2] - a[2]) * max(0, min(1, f))
          end
        end
        return pts[#pts][2]
      end
      for i = 1, min(3, #moves) do
        local m = moves[i]
        if abs(m.pct) >= TH then
          local best, bestD
          for _, cz in ipairs(causes) do
            local agrees = not cz.dir or cz.dir == 0 or (cz.dir > 0) == (m.dir > 0)
            local fits = cz.t <= m.to[1] and (cz.endT or cz.t) >= m.from[1] - 2 * DAY
            if agrees and fits then
              local d = abs(cz.t - m.from[1])
              if not bestD or d < bestD then best, bestD = cz, d end
            end
          end
          m.cause = best
          local mx, my = X(m.to[1]), Y(m.to[2])
          local role = m.dir > 0 and "good" or "bad"
          local rc = col(role)
          if best and best.t > m.from[1] then                 -- what moved after the cause
            local base = priceAt(best.t)
            if base > 0 then m.pct = m.to[2] / base - 1 end
          end
          -- plain prices read better than percentages: "8s to 25s", not "+216%"
          m.base = m.to[2] / (1 + m.pct)
          local text = ns.MoveText(m)
          if best then
            -- a soft band from the cause to the peak or dip ties the two together
            local ex = X(max(t0, best.t))
            if mx > ex then rect(self.plot, ex, 0, mx - ex, H, { rc[1], rc[2], rc[3], 0.10 }, { rc[1], rc[2], rc[3], 0.02 }, 1) end
            local name = best.label
            if #name > 16 then name = name:sub(1, 15) .. "…" end
            text = text .. " · " .. name
          end
          if highPt and highPt == m.to and highFs then highFs:SetText("") end   -- the pill shows the high already
          -- above a peak / below a dip; beside it when that would hit the flags or the bottom
          local fill, border = { rc[1], rc[2], rc[3], 0.16 }, { rc[1], rc[2], rc[3], 0.55 }
          local px = max(60, min(W - 60, mx))
          local point, ax, ay
          if m.dir > 0 and my + 34 < H - 22 then point, ax, ay = "BOTTOM", px, my + 10
          elseif m.dir < 0 and my - 34 > 24 then point, ax, ay = "TOP", px, my - 10
          elseif mx < W - 170 then point, ax, ay = "LEFT", mx + 12, my
          else point, ax, ay = "RIGHT", mx - 12, my end
          local p = pill(text, point, ax, ay, fill, role, border)
          -- the box it takes; a smaller move whose pill would sit on a bigger one's is left unlabelled
          local w, h = (p.GetWidth and p:GetWidth() or 0), (p.GetHeight and p:GetHeight() or 0)
          if not w or w < 10 then w = #text * 6 + 20 end
          if not h or h < 10 then h = 20 end
          local x0 = (point == "LEFT") and ax or (point == "RIGHT" and ax - w or ax - w / 2)
          local y0 = (point == "BOTTOM") and ay or (point == "TOP" and ay - h or ay - h / 2)
          local hit = false
          for _, r in ipairs(placed) do
            if x0 < r[3] + 4 and x0 + w > r[1] - 4 and y0 < r[4] + 3 and y0 + h > r[2] - 3 then hit = true end
          end
          if hit then
            p:Hide(); c.usedPills = c.usedPills - 1
          else
            placed[#placed + 1] = { x0, y0, x0 + w, y0 + h }
          end
          st.moves[#st.moves + 1] = m
        end
      end
    end

    -- how many were listed (only scans record it)
    if self.vol then
      local anyQ, maxQ = false, 0
      for _, pt in ipairs(pts) do if pt[3] and pt[1] >= t0 then anyQ = true; maxQ = max(maxQ, pt[3]) end end
      if anyQ and self.show.volume and not series then
        self.vol:Show()
        local VH = self.vol:GetHeight() or 40
        for _, pt in ipairs(pts) do
          if pt[3] and pt[1] >= t0 and pt[1] <= t1 then
            local h = max(1, VH * pt[3] / max(1, maxQ))
            rect(self.vol, X(pt[1]) - 2.5, 0, 5, h, { tint[1], tint[2], tint[3], 0.20 }, { tint[1], tint[2], tint[3], 0.12 }, 2)
          end
        end
        label("listed", "TOPLEFT", 2, VH, "LEFT", self.vol)
      else
        self.vol:Hide()
        if self.show.volume and not series and not anyQ then
          label("No listing counts for this item yet: they come with the companion's market data.", "BOTTOMLEFT", 6, 6, "LEFT")
        end
      end
    end
    self.series = series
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

  -- Show the last `days` days up to the forecast's end (nil = everything we have).
  function c:SetRange(days)
    if not shown then return end
    local now = ns.Now()
    local _, _, defEnd = window(shown, now)
    local first = firstPrice(shown.id) or (now - 30 * DAY)
    view.t1 = defEnd
    view.span = days and (days * DAY + (defEnd - now)) or max(MIN_SPAN, defEnd - first)
    self:SetForecast(shown, true)
  end

  -- Turn a layer on or off: events, forecast, volume, floor.
  function c:SetLayer(key, on) self.show[key] = on and true or false; if shown then self:SetForecast(shown, true) end end

  -- Draw a second item on top, scaled to start where this one starts.
  ns.CompareColors = { { 0.42, 0.68, 1 }, { 0.78, 0.52, 1 }, { 0.36, 0.88, 0.74 }, { 1, 0.6, 0.38 } }
  function c:SetCompare(pts, name)                     -- one item (older callers)
    self:SetCompares(pts and { { pts = pts, name = name } } or nil)
  end
  -- list: { { pts, name, id }, ... }, up to 4
  local function scaleFor(main, other)
    if not main or not other or #main == 0 or #other == 0 then return nil end
    local a0 = max(main[1][1], other[1][1])
    local a1 = min(main[#main][1], other[#other][1])
    local function avg(h)
      local sm, n = 0, 0
      for _, p in ipairs(h) do if p[1] >= a0 and p[1] <= a1 and p[2] > 0 then sm = sm + p[2]; n = n + 1 end end
      return n > 0 and sm / n or nil
    end
    local am, ao = avg(main), avg(other)
    if not (am and ao) then                         -- no time in common: match the latest prices
      am, ao = main[#main][2], other[#other][2]
    end
    return (ao and ao > 0) and am / ao or nil
  end
  function c:SetCompares(list)
    compare = nil
    if list and #list > 0 then
      compare = {}
      local main = shown and (shown.series or shown.hist or ns.db.prices[shown.id])
      for i, it in ipairs(list) do
        if i > #ns.CompareColors then break end
        compare[i] = { pts = it.pts, name = it.name, id = it.id, color = ns.CompareColors[i], k = scaleFor(main, it.pts) }
      end
    end
    if shown then self:SetForecast(shown, true) end
  end
  function c:Compares() return compare or {} end
  function c:CompareName() return compare and compare[1] and compare[1].name end

  -- Any value over time (net worth): pts = { {t, value}, ... } oldest first.
  -- opts: name, legend, span (seconds shown at first), emptyText, tip(pt) -> extra lines.
  function c:SetSeries(pts, sopts)
    sopts = sopts or {}
    self.seriesOpts = sopts
    -- show what exists: no wider than the history (at least 2 days), at most sopts.span
    local span = sopts.span or 30 * DAY
    if pts[1] then span = min(span, max(MIN_SPAN, (ns.Now() - pts[1][1]) * 1.15)) end
    self:SetForecast({ id = "series:" .. (sopts.name or ""), name = sopts.name, horizon = 0, series = pts,
      span = span, emptyText = sopts.emptyText }, shown and shown.series ~= nil and shown.name == sopts.name)
  end

  -- What's under the cursor: nearest price point, shown with lines, a ring and a tooltip.
  local function hideCross()
    for _, l in ipairs(c.crossV) do l:Hide() end
    for _, l in ipairs(c.crossH) do l:Hide() end
    c.crossDot:Hide(); c.crossIn:Hide(); c.tip:Hide(); c.axisPill:Hide()
  end
  local function dotted(pool, x1, y1, x2, y2)
    for _, l in ipairs(pool) do l:Hide() end
    local dx, dy = x2 - x1, y2 - y1
    local len = math.sqrt(dx * dx + dy * dy)
    local n = max(1, floor(len / 5))
    local tc = col("text")
    for i = 1, n do
      local l = pool[i]
      if not l then l = c.plot:CreateLine(nil, "OVERLAY"); l:SetThickness(1); pool[i] = l end
      l:SetColorTexture(tc[1], tc[2], tc[3], 0.5)
      local a, b = (i - 1) / n, (i - 0.5) / n
      l:SetStartPoint("BOTTOMLEFT", c.plot, x1 + dx * a, y1 + dy * a)
      l:SetEndPoint("BOTTOMLEFT", c.plot, x1 + dx * b, y1 + dy * b)
      l:Show()
    end
  end
  local function crosshair(x)
    if compact or not (st.pts and st.X and x) or x < 0 or x > (st.W or 0) then hideCross(); return end
    local best, bd
    for _, pt in ipairs(st.pts) do
      local d = abs(st.X(pt[1]) - x)
      if not bd or d < bd then best, bd = pt, d end
    end
    if not best then return end
    local px, py = st.X(best[1]), st.Y(best[2])
    dotted(c.crossV, px, 0, px, st.H)
    dotted(c.crossH, 0, py, st.W, py)
    c.crossDot:ClearAllPoints(); c.crossDot:SetPoint("CENTER", c.plot, "BOTTOMLEFT", px, py); c.crossDot:Show()
    c.crossIn:ClearAllPoints(); c.crossIn:SetPoint("CENTER", c.plot, "BOTTOMLEFT", px, py); c.crossIn:Show()
    c.axisPill:ClearAllPoints(); c.axisPill:SetPoint("LEFT", c.plot, "BOTTOMLEFT", st.W + 4, py)
    c.axisPill:Set(shortMoney(best[2]), "text", "dark")
    -- tooltip
    local A, M = ns.C.accent, ns.C.muted
    c.tip.head:SetText(A .. date("%a %d %b · %H:%M", floor(best[1])) .. "|r")
    local lines = {}
    if c.series then
      local so = c.seriesOpts or {}
      lines[#lines + 1] = M .. (so.valueLabel or "value") .. "|r  " .. ns.Money(best[2])
      if so.tip then for _, l in ipairs(so.tip(best) or {}) do lines[#lines + 1] = l end end
    else
      lines[#lines + 1] = M .. "price|r  " .. ns.Money(best[2])
      if best[3] then lines[#lines + 1] = M .. "listed|r  " .. ns.C.text .. best[3] .. "|r" end
      for _, m in ipairs(st.moves or {}) do
        if m.to == best then
          lines[#lines + 1] = string.format("%s%s|r %s%s|r %ssince %s|r", M, m.dir > 0 and "rose" or "fell",
            m.dir > 0 and ns.C.good or ns.C.bad, ns.MoveText(m), M, date("%d %b", m.cause and m.cause.t > m.from[1] and m.cause.t or m.from[1]))
          if m.cause then
            local why = m.cause.why or m.cause.label
            if #why > 46 then why = why:sub(1, 45) .. "…" end
            lines[#lines + 1] = M .. "likely|r  " .. why .. M .. " (" .. date("%d %b", m.cause.t) .. ")|r"
          else
            lines[#lines + 1] = M .. "no hotfix or event found for it|r"
          end
        end
      end
      local cur = shown and shown.cur
      if cur and cur > 0 then
        local d = best[2] / cur - 1
        lines[#lines + 1] = string.format("%svs now|r  %s%+.1f%%|r", M, d >= 0 and ns.C.good or ns.C.bad, d * 100)
      end
    end
    c.crossText:SetText(table.concat(lines, "\n"))
    c.crossText:SetSpacing(2)
    local tw = max(c.tip.head:GetStringWidth() or 100, c.crossText:GetStringWidth() or 100) + 22
    local th = (c.tip.head:GetStringHeight() or 14) + (c.crossText:GetStringHeight() or 40) + 20
    c.tip:SetSize(tw, min(th, 170))
    local right = px > st.W / 2
    c.tip:ClearAllPoints()
    local ty = (py > st.H / 2) and (py - 16) or (py + 16 + th)
    c.tip:SetPoint("TOPLEFT", c.plot, "BOTTOMLEFT", right and (px - tw - 14) or (px + 14), min(st.H + 20, max(th, ty)))
    c.tip:Show()
    c.hover = best
  end
  c.Crosshair = function(_, x) crosshair(x) end
  -- the big move a moment belongs to (from where it started to its peak or dip), if any
  function c:MoveAt(t)
    for _, m in ipairs(st.moves or {}) do
      local from = (m.cause and m.cause.t > m.from[1]) and m.cause.t or m.from[1]
      if t >= from - 3600 and t <= m.to[1] + 3600 then return m end
    end
  end
  function c:PriceAt(t, back)       -- price at or just before t
    local h = shown and (shown.hist or ns.db.prices[shown.id])
    local best
    for _, pt in ipairs(h or {}) do if pt[1] <= t then best = pt else break end end
    return best
  end

  if compact then
    c.plot:EnableMouse(false)
  else
    c.plot:EnableMouse(true)
    if c.plot.EnableMouseWheel then c.plot:EnableMouseWheel(true) end
    c.plot:SetScript("OnMouseWheel", function(_, delta) c:Zoom(delta, cursorX()) end)
    c.plot:SetScript("OnMouseDown", function(_, button)
      if button == "LeftButton" and c.t1 then drag = { x = cursorX(), t1 = c.t1, span = c.t1 - c.t0 } end
    end)
    c.plot:SetScript("OnMouseUp", function(_, button)
      if button == "RightButton" then c:ResetView() end
      -- a click that didn't move the chart picks that moment (click it again to let go)
      local x = cursorX()
      if button == "LeftButton" and drag and drag.x and x and abs(x - drag.x) < 4 and st.pts and st.X and c.onPick then
        local best, bd
        for _, pt in ipairs(st.pts) do
          local d = abs(st.X(pt[1]) - x)
          if not bd or d < bd then best, bd = pt, d end
        end
        if best and c.picked and c.picked[1] == best[1] then best = nil end
        c.picked = best or false
        if shown then c:SetForecast(shown, true) end
        c.onPick(best)
      end
      drag = nil
    end)
    local function onUpdate()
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
      if not x and not drag then c.plot:SetScript("OnUpdate", nil) end   -- idle: stop running every frame
    end
    c.plot:SetScript("OnEnter", function() c.plot:SetScript("OnUpdate", onUpdate) end)
    c.plot:SetScript("OnLeave", function() crosshair(nil); if not drag then c.plot:SetScript("OnUpdate", nil) end end)
    -- hovering the "listed" bars shows the same read-out, with how many were listed
    c.vol:EnableMouse(true)
    c.vol:SetScript("OnEnter", function()
      c.vol:SetScript("OnUpdate", function() if c.vol:IsMouseOver() then crosshair(cursorX()) end end)
    end)
    c.vol:SetScript("OnLeave", function() c.vol:SetScript("OnUpdate", nil); crosshair(nil) end)
  end

  c:SetScript("OnSizeChanged", function(self) if shown then self:SetForecast(shown, true) end end)
  c:SetScript("OnShow", function(self) if shown then self:SetForecast(shown, true) end end)
  ns.OnTheme(function() if shown then c:SetForecast(shown, true) end end)
  return c
end

-- Chart window ----------------------------------------------------------------------------
-- Opens when you click an item on the Forecast tab. Movable, resizable; Escape closes.
local win
local RANGES = { { key = "7", label = "7d", days = 7 }, { key = "30", label = "30d", days = 30 },
  { key = "90", label = "90d", days = 90 }, { key = "all", label = "All" } }

-- Price 24 hours ago and the 30-day statistics.
local function stats(id, hist)
  local h = hist or ns.db.prices[id] or {}
  local now = ns.Now()
  local s = { n = 0, sum = 0 }
  for _, smp in ipairs(h) do
    if smp[1] >= now - 30 * DAY then
      s.n = s.n + 1; s.sum = s.sum + smp[2]
      if not s.lo or smp[2] < s.lo[2] then s.lo = smp end
      if not s.hi or smp[2] > s.hi[2] then s.hi = smp end
    end
    if smp[1] <= now - DAY then s.day = smp end
  end
  s.avg = s.n > 0 and s.sum / s.n or nil
  return s
end

-- What kind of item it is, for the line under its name.
local function itemLine(id)
  local parts = {}
  local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  if getInfo then
    local ok, _, _, _, _, _, _, sub = pcall(getInfo, id)
    if ok and type(sub) == "string" and sub ~= "" then parts[#parts + 1] = sub end
  end
  local n = 0
  for _, reagents in pairs(ns.Recipes or {}) do if type(reagents) == "table" and reagents[id] then n = n + 1 end end
  if n > 0 then parts[#parts + 1] = "used in " .. n .. (n == 1 and " recipe" or " recipes") end
  local cats = ns.Items and ns.Items[id] and ns.Items[id].cat
  if cats and #parts == 0 then parts[#parts + 1] = cats end
  return table.concat(parts, " · ")
end

-- Upcoming events that touch this item.
local function comingUp(id)
  local out, now = {}, ns.Now()
  for _, ev in ipairs(ns.db.events or {}) do
    if (ev.endT or ev.t) >= now and ev.t <= now + 45 * DAY and ns.EventAffects and ns.EventAffects(ev, id) then
      out[#out + 1] = ev
      if #out >= 3 then break end
    end
  end
  return out
end

-- Your own trades of this item, newest first.
local function myTrades(id, name)
  local out = {}
  local ev = ns.db.ledger and ns.db.ledger.events or {}
  local lname = name and string.lower(name)
  for i = #ev, 1, -1 do
    local e = ev[i]
    if (e.type == "sold" or e.type == "bought") and ((e.id and e.id == id) or (lname and e.name and string.lower(e.name) == lname)) then
      out[#out + 1] = e
      if #out >= 3 then break end
    end
  end
  return out
end

-- A small badge + text row for the side panel.
local function sideRow(parent)
  local r = CreateFrame("Frame", nil, parent)
  r:SetHeight(34)
  r.badge = CreateFrame("Frame", nil, r); r.badge:SetSize(54, 18); r.badge:SetPoint("TOPLEFT", 0, -1)
  r.badge.box = ns.Box(r.badge, { radius = 9, fill = "sel", border = "selBorder" })
  r.badge.text = ns.Text(r.badge, "GoldOracleFont_Small"); r.badge.text:SetPoint("CENTER")
  r.text = ns.Text(r, "GoldOracleFont_Body"); r.text:SetPoint("TOPLEFT", 62, 0); r.text:SetPoint("TOPRIGHT", 0, 0)
  r.text:SetJustifyH("LEFT"); r.text:SetSpacing(1)
  if r.text.SetMaxLines then pcall(r.text.SetMaxLines, r.text, 2) end   -- longer text ends in "..."
  ns.ClickToRead(r, r.text)                                              -- hover: the whole text
  function r:Set(badge, role, text, full, fullTitle)
    self.fullText, self.fullTitle = full or false, fullTitle or badge
    self.badge.text:SetText(badge)
    local c = col(role)
    self.badge.box.opts.fill = { c[1], c[2], c[3], 0.16 }; self.badge.box.opts.border = { c[1], c[2], c[3], 0.55 }
    self.badge.box:Paint()
    self.badge.text:SetTextColor(c[1], c[2], c[3])
    self.badge:SetWidth(max(46, (self.badge.text:GetStringWidth() or 30) + 16))
    self.text:ClearAllPoints(); self.text:SetPoint("TOPLEFT", self.badge:GetWidth() + 8, 0); self.text:SetPoint("TOPRIGHT", 0, 0)
    self.text:SetText(text)
    -- at most two lines, from the top: a cut-short text otherwise sits centred in the height
    -- the whole text would need, below its badge
    local _, size = self.text:GetFont()
    local twoLines = 2 * ((size or 14) + 3)
    local h = min(self.text:GetStringHeight() or 16, twoLines)
    if self.text.SetJustifyV then self.text:SetJustifyV("TOP") end
    self.text:SetHeight(h)
    self:SetHeight(max(22, h + 6))
    self:Show()
  end
  return r
end

local function buildWindow()
  win = ns.DialogFrame("GoldOracleChart", 900, 610, "")   -- opens in front (see ns.Focusable)
  win:SetResizable(true)
  if win.SetResizeBounds then win:SetResizeBounds(780, 520, 1400, 900) elseif win.SetMinResize then win:SetMinResize(780, 520) end
  local hdr = win.hdr
  -- item icon, name, signal badge, what it is
  win.icon = ns.Icon(hdr, 32); win.icon:SetPoint("LEFT", 12, 0)
  win.title:ClearAllPoints(); win.title:SetPoint("TOPLEFT", win.icon, "TOPRIGHT", 10, 1)
  win.title:SetFontObject("GoldOracleFont_Title")
  win.badge = CreateFrame("Frame", nil, hdr); win.badge:SetSize(50, 18)
  win.badge.box = ns.Box(win.badge, { radius = 9, fill = "sel", border = "selBorder" })
  win.badge.text = ns.Text(win.badge, "GoldOracleFont_Small"); win.badge.text:SetPoint("CENTER")
  win.badge:SetPoint("LEFT", win.title, "RIGHT", 8, 0)
  win.sub:ClearAllPoints(); win.sub:SetPoint("TOPLEFT", win.title, "BOTTOMLEFT", 0, -2); win.sub:SetFontObject("GoldOracleFont_Small")
  win.alertBtn = ns.Button(hdr, "Price alert", 104, 28, nil, "Price alert", "Chat message and sound when the price crosses a level.")
  win.alertBtn:SetPoint("RIGHT", win.close, "LEFT", -8, 0)
  win.watchBtn = ns.Button(hdr, "Watch", 86, 28, nil, "Watch", "Adds it to your Watched list (Forecast tab) and to Price check.")
  win.watchBtn:SetPoint("RIGHT", win.alertBtn, "LEFT", -6, 0)

  -- five summary cards
  win.tiles = {}
  local defs = { { "now", "Now", "accent" }, { "avg", "30-day average", "muted" }, { "range", "30-day range", "good" },
    { "fc", "Forecast", "bad" }, { "conf", "Confidence", "accent2" } }
  for i, d in ipairs(defs) do
    local t = ns.Tile(win, 12, -56, 168, d[2], d[3], 74)
    win.tiles[d[1]] = t
  end
  win.tiles.conf:HookScript("OnEnter", function(self)
    if not win.p or not win.p.confidenceInfo or not win.confBar:IsShown() then return end
    GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
    ns.ConfidenceTip(win.p, GameTooltip)
    GameTooltip:Show()
  end)
  win.confBar = CreateFrame("Frame", nil, win.tiles.conf); win.confBar:SetSize(80, 6)
  win.confBar:SetPoint("TOPRIGHT", -14, -36)
  win.confBar.track = ns.Box(win.confBar, { radius = 3, fill = "track" })
  win.confBar.fillF = CreateFrame("Frame", nil, win.confBar); win.confBar.fillF:SetPoint("LEFT"); win.confBar.fillF:SetHeight(6)
  win.confBar.fill = ns.Box(win.confBar.fillF, { radius = 3, fill = { "accent", "text" } })

  -- range switch and layer pills
  win.range = ns.Seg(win, (function()
    local t = {}; for _, r in ipairs(RANGES) do t[#t + 1] = { key = r.key, label = r.label } end; return t end)(),
    function(key)
      for _, r in ipairs(RANGES) do if r.key == key then win.chart:SetRange(r.days) end end
    end, { h = 28, w = 44 })
  win.range:SetPoint("TOPLEFT", 12, -140)
  win.layers = {}
  local prev = win.range
  for _, l in ipairs({ { "events", "Events" }, { "forecast", "Forecast" }, { "volume", "Volume" }, { "floor", "Crafting floor" } }) do
    local b = ns.Button(win, "", 80, 28, "chip")
    b.key = l[1]
    b.label = l[2]
    b:SetScript("OnClick", function(self)
      local on = not win.chart.show[self.key]
      win.chart:SetLayer(self.key, on)
      self:SetSelected(on); self:FitWidth(26)
    end)
    b:SetPoint("LEFT", prev, "RIGHT", prev == win.range and 12 or 6, 0)
    b:SetSelected(true); b:SetText(l[2]); b:FitWidth(26)
    win.layers[l[1]] = b
    prev = b
  end
  win.compareBtn = ns.Button(win, "Compare…", 90, 28, "chip", "Compare", "Draw another item on the same chart, scaled to start at the same price.")
  win.compareBtn:FitWidth(26)
  win.compareBtn:SetPoint("LEFT", prev, "RIGHT", 6, 0)
  win.compareBtn:SetScript("OnClick", function() ns.ShowComparePicker() end)

  -- chart card and side card
  win.chartCard = ns.Panel(win)
  win.chartCard:SetPoint("TOPLEFT", 12, -178)
  win.chartCard:SetPoint("BOTTOMRIGHT", -266, 78)
  win.plainMode, win.savedShow = false, false
  win.chart = ns.Chart(win.chartCard)
  win.chart.onPick = function(pt) if ns.ChartPicked then ns.ChartPicked(pt) end end
  win.chart:SetPoint("TOPLEFT", 4, -4); win.chart:SetPoint("BOTTOMRIGHT", -4, 4)
  win.side = ns.Panel(win)
  win.side:SetPoint("TOPLEFT", win.chartCard, "TOPRIGHT", 8, 0)
  win.side:SetPoint("BOTTOMRIGHT", -12, 78)
  win.sideParts = {}
  -- the side panel's content scrolls (mouse wheel) when it's longer than the panel
  local sc = CreateFrame("ScrollFrame", nil, win.side)
  sc:SetPoint("TOPLEFT", 0, -4); sc:SetPoint("BOTTOMRIGHT", 0, 6)
  local body = CreateFrame("Frame", nil, sc)
  body:SetSize(240, 400)
  sc:SetScrollChild(body)
  sc:EnableMouseWheel(true)
  sc:SetScript("OnMouseWheel", function(self, delta)
    local maxS = max(0, (body:GetHeight() or 0) - (self:GetHeight() or 0))
    self:SetVerticalScroll(max(0, min(maxS, (self:GetVerticalScroll() or 0) - delta * 40)))
    if win.UpdateThumb then win:UpdateThumb() end
  end)
  local thumb = CreateFrame("Frame", nil, win.side)
  thumb:SetWidth(4)
  thumb.box = ns.Box(thumb, { radius = 2, fill = "muted" })
  function win:UpdateThumb()
    local viewH, fullH = sc:GetHeight() or 0, body:GetHeight() or 0
    if fullH <= viewH + 2 or viewH <= 0 then thumb:Hide(); return end
    local h = max(24, viewH * viewH / fullH)
    local top = (sc:GetVerticalScroll() or 0) / (fullH - viewH) * (viewH - h)
    thumb:ClearAllPoints(); thumb:SetPoint("TOPRIGHT", win.side, "TOPRIGHT", -4, -4 - top); thumb:SetHeight(h); thumb:Show()
  end
  win.sideScroll, win.sideBody = sc, body
  local function head(text)
    local fs = ns.Text(body, "GoldOracleFont_Label"); fs:SetText(text); return fs
  end
  win.hMoving, win.hComing, win.hTrades = head("What's moving it"), head("Coming up"), head("Your trades")
  win.rows = {}
  for i = 1, 14 do win.rows[i] = sideRow(body) end
  win.seps = {}
  for i = 1, 2 do
    local s = body:CreateTexture(nil, "ARTWORK"); s:SetHeight(1); win.seps[i] = s
  end
  local so = { Paint = function() for _, s in ipairs(win.seps) do s:SetColorTexture(unpack(ns.Skin.line)) end end }
  ns.Painted(so); so.Paint()

  -- legend and hints under the cards
  win.legend = ns.Text(win, "GoldOracleFont_Small")
  win.legend:SetPoint("BOTTOMLEFT", 16, 46); win.legend:SetJustifyH("LEFT")
  win.hint = ns.Text(win, "GoldOracleFont_Small")
  win.hint:SetPoint("BOTTOMRIGHT", -16, 46)
  win.legend:SetWordWrap(false); win.hint:SetWordWrap(false); win.hint:SetText("scroll: zoom · drag: move · right-click: reset")
  win.footer = ns.Footer(win)
  win.credit = CreateFrame("Button", nil, win.footer)
  win.credit:SetPoint("RIGHT", -28, 0); win.credit:SetSize(150, 18)
  win.credit:SetScript("OnClick", function() ns.ShowLink("https://umbralmarket.com/forever", "Umbral Market") end)
  win.footer.right:SetText("")
  win.creditText = ns.Text(win.credit, "GoldOracleFont_Small"); win.creditText:SetPoint("RIGHT")

  -- resize grip (bottom right)
  local grip = CreateFrame("Button", nil, win)
  grip:SetSize(16, 16); grip:SetPoint("BOTTOMRIGHT", -4, 4)
  grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
  grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
  grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
  grip:SetScript("OnMouseDown", function() win:StartSizing("BOTTOMRIGHT") end)
  grip:SetScript("OnMouseUp", function() win:StopMovingOrSizing(); if win.p then ns.ShowChart(win.p, true) end end)

  -- tiles share the width
  function win:LayoutTiles()
    local W = (self:GetWidth() or 900) - 24
    local gap = 8
    local tw = (W - gap * 4) / 5
    local i = 0
    for _, k in ipairs({ "now", "avg", "range", "fc", "conf" }) do
      local t = self.tiles[k]
      t:ClearAllPoints(); t:SetPoint("TOPLEFT", 12 + i * (tw + gap), -56); t:SetWidth(tw)
      t.value:SetWordWrap(false); t.sub:SetWordWrap(false)
      i = i + 1
    end
  end
  win:HookScript("OnSizeChanged", function(self) self:LayoutTiles() end)
  win:LayoutTiles()
  win:Hide()
end

local function fillSide(p)
  local C = ns.C
  local y = -12
  local ri = 0
  local W = win.side:GetWidth() or 240
  win.sideBody:SetWidth(W)
  local function place(fs)
    fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", 14, y); fs:Show(); y = y - 22
  end
  local function row(badge, role, text, full, fullTitle)
    ri = ri + 1
    local r = win.rows[ri]
    if not r then r = sideRow(win.sideBody); win.rows[ri] = r end
    r:ClearAllPoints(); r:SetPoint("TOPLEFT", 14, y); r:SetWidth(W - 28)
    r:Set(badge, role, text, full, fullTitle)
    y = y - r:GetHeight() - 5
  end
  local function sep(i)
    local s = win.seps[i]
    s:ClearAllPoints(); s:SetPoint("TOPLEFT", 14, y - 2); s:SetPoint("TOPRIGHT", win.sideBody, "TOPRIGHT", -14, y - 2); s:Show()
    y = y - 12
  end
  win.hMoving:SetText("What's moving it"); win.hComing:SetText("Coming up"); win.hTrades:SetText("Your trades")
  place(win.hMoving)
  local n = 0
  for _, r in ipairs(p.reasons or {}) do
    n = n + 1; if n > 3 then break end
    row(string.format("%+.1f%%", r.v * 100), r.v >= 0 and "good" or "bad", r.text)
  end
  if n == 0 then row("—", "muted", C.muted .. "No news has touched this item lately.|r") end
  sep(1)
  place(win.hComing)
  local cu = comingUp(p.id)
  for _, ev in ipairs(cu) do
    local src = ev.kind == "holiday" and "calendar" or (ev.auto and "blue post" or "your event")
    row(date("%b %d", ev.t), "muted", ev.name .. " " .. C.muted .. "· " .. src .. "|r")
  end
  if #cu == 0 then row("—", "muted", C.muted .. "Nothing on the calendar for it.|r") end
  sep(2)
  place(win.hTrades)
  local tr = myTrades(p.id, p.name)
  for _, e in ipairs(tr) do
    if e.type == "sold" then
      local each = (e.net or 0) / max(1, e.qty or 1)
      local profit = (e.cost and e.cost > 0) and ((e.net or 0) - e.cost) or nil
      row("Sold", "bad", string.format("%d × %s %s· %s|r%s", e.qty or 1, ns.Money(each), C.muted, date("%b %d", e.t or 0),
        profit and string.format(" %s%s%s|r", profit >= 0 and C.good or C.bad, profit >= 0 and "+" or "-", ns.Money(abs(profit))) or ""))
    else
      local each = (e.cost or 0) / max(1, e.qty or 1)
      row("Bought", "good", string.format("%d × %s %s· %s|r", e.qty or 1, ns.Money(each), C.muted, date("%b %d", e.t or 0)))
    end
  end
  if #tr == 0 then row("—", "muted", C.muted .. "You haven't traded it yet.|r") end
  for i = ri + 1, #win.rows do win.rows[i]:Hide() end
  win.sideBody:SetHeight(-y + 10)
  win.sideScroll:SetVerticalScroll(0)
  win:UpdateThumb()
  win.hint:SetText("click: that moment · scroll: zoom · drag: move")
end

-- The side panel for one moment you clicked on the chart: the price then, how it had moved,
-- the move it was part of and its likely cause, what happened around then, and your trades.
local function fillMoment(p, pt)
  local C = ns.C
  local y, ri = -12, 0
  local W = win.side:GetWidth() or 240
  local t = pt[1]
  win.sideBody:SetWidth(W)
  local function place(fs, text)
    fs:SetText(text)
    fs:ClearAllPoints(); fs:SetPoint("TOPLEFT", 14, y); fs:Show(); y = y - 22
  end
  local function row(badge, role, text, full, fullTitle)
    ri = ri + 1
    local r = win.rows[ri]
    if not r then r = sideRow(win.sideBody); win.rows[ri] = r end
    r:ClearAllPoints(); r:SetPoint("TOPLEFT", 14, y); r:SetWidth(W - 28)
    r:Set(badge, role, text, full, fullTitle)
    y = y - r:GetHeight() - 5
  end
  local function sep(i)
    local s = win.seps[i]
    s:ClearAllPoints(); s:SetPoint("TOPLEFT", 14, y - 2); s:SetPoint("TOPRIGHT", win.sideBody, "TOPRIGHT", -14, y - 2); s:Show()
    y = y - 12
  end
  local function pctRow(label, a, b, what)
    if not (a and b and b > 0) then return end
    local d = a / b - 1
    row(label, d >= 0 and "good" or "bad", string.format("%s%+.0f%%|r %s", d >= 0 and C.good or C.bad, d * 100, what))
  end
  place(win.hMoving, date("%a %d %b · %H:%M", t))
  row("price", "accent", C.text .. ns.Money(pt[2]) .. "|r" .. (pt[3] and (C.muted .. "  · " .. pt[3] .. " listed|r") or ""))
  local m = win.chart:MoveAt(t)
  if m then
    local why = m.cause and (m.cause.why or m.cause.label) or nil
    if why and #why > 60 then why = why:sub(1, 59) .. "…" end
    local full = m.cause and ((m.cause.why or m.cause.label) .. (m.cause.line and ("\n\n" .. C.muted .. "“" .. m.cause.line .. "”|r") or "")
      .. (m.cause.src and ("\n" .. C.muted .. m.cause.src .. "|r") or "")) or nil
    row(m.dir > 0 and "rose" or "fell", m.dir > 0 and "good" or "bad", string.format("%s%s|r %s", m.dir > 0 and C.good or C.bad,
      ns.MoveText(m), why and ("likely: " .. why) or (C.muted .. "no hotfix or event found for it|r")), full,
      string.format("%s %s · likely cause", m.dir > 0 and "Rose" or "Fell", ns.MoveText(m)))
  end
  local before = win.chart:PriceAt(t - 86400)
  pctRow("24 h", pt[2], before and before[2], C.muted .. "since the day before|r")
  pctRow("now", p.cur, pt[2], C.muted .. "from then to now|r")
  sep(1)
  place(win.hComing, "Around then")
  local n, lname = 0, p.name and string.lower(p.name)
  for _, sg in ipairs(ns.db.signals or {}) do
    local mine = (sg.id and sg.id == p.id) or (not sg.id and lname and sg.name and string.lower(sg.name) == lname)
    if mine and sg.t and math.abs(sg.t - t) <= 2 * DAY and n < 3 then
      n = n + 1
      local src = sg.src and #sg.src <= 18 and (C.muted .. " · " .. sg.src .. "|r") or ""
      local full = (sg.reason or "change") .. (sg.line and ("\n\n" .. C.muted .. "“" .. sg.line .. "”|r") or "")
        .. (sg.src and ("\n" .. C.muted .. sg.src .. "|r") or "")
      row(date("%b %d", sg.t), sg.kind == "announce" and "accent2" or "accent", (sg.reason or "change") .. src, full,
        date("%d %b", sg.t) .. " · " .. (sg.kind == "announce" and "blue post" or "hotfix"))
    end
  end
  for _, ev in ipairs(ns.db.events or {}) do
    if n < 3 and ev.t - DAY <= t and (ev.endT or ev.t) + DAY >= t and ns.EventAffects and ns.EventAffects(ev, p.id) then
      n = n + 1
      row(date("%b %d", ev.t), "muted", ev.name .. (ev.endT and (C.muted .. " · until " .. date("%b %d", ev.endT) .. "|r") or ""))
    end
  end
  if n == 0 then row("—", "muted", C.muted .. "No hotfixes, posts or events within 2 days.|r") end
  sep(2)
  place(win.hTrades, "Your trades then")
  local k = 0
  for _, e in ipairs(ns.db.ledger and ns.db.ledger.events or {}) do
    local same = (e.id and e.id == p.id) or (lname and e.name and string.lower(e.name) == lname)
    if k < 2 and same and (e.type == "sold" or e.type == "bought") and math.abs((e.t or 0) - t) <= DAY then
      k = k + 1
      local each = ((e.type == "sold" and e.net or e.cost) or 0) / max(1, e.qty or 1)
      row(e.type == "sold" and "Sold" or "Bought", e.type == "sold" and "bad" or "good",
        string.format("%d × %s %s· %s|r", e.qty or 1, ns.Money(each), C.muted, date("%b %d %H:%M", e.t or 0)))
    end
  end
  if k == 0 then row("—", "muted", C.muted .. "None within a day.|r") end
  for i = ri + 1, #win.rows do win.rows[i]:Hide() end
  win.sideBody:SetHeight(-y + 10)
  win.sideScroll:SetVerticalScroll(0)
  win:UpdateThumb()
  win.hint:SetText("click it again: back · right-click: reset")
end

function ns.ChartPicked(pt)          -- a click on the big chart: that moment, or back
  if not win or not win.p or win.p.plain then return end
  if pt then fillMoment(win.p, pt) else fillSide(win.p) end
end

function ns.ShowChart(p, keepView)
  if not p then return end
  if not win then buildWindow() end
  local C = ns.C
  local S = ns.Skin
  -- header
  win.icon:SetIcon(ns.ItemIcon(p.id)); win.icon:SetQuality(ns.ItemQuality(p.id))
  win.title:SetText(C.text .. (p.name or ("item " .. tostring(p.id))) .. "|r")
  local sig = p.signal or "HOLD"
  local role = sig == "BUY" and "good" or (sig == "SELL" and "bad" or "muted")
  local rc = ns.Color(role)
  win.badge.text:SetText(sig)
  win.badge.text:SetTextColor(rc[1], rc[2], rc[3])
  win.badge.box.opts.fill = { rc[1], rc[2], rc[3], 0.16 }; win.badge.box.opts.border = { rc[1], rc[2], rc[3], 0.6 }
  win.badge.box:Paint(); win.badge:SetWidth((win.badge.text:GetStringWidth() or 30) + 18)
  win.sub:SetText(itemLine(p.id))
  if not keepView and type(win.p) == "table" and win.p.id ~= p.id then
    win.compareBtn:SetText("Compare…"); win.compareBtn:SetSelected(false); win.compareBtn:FitWidth(26)
  end
  local watched = ns.db.watch[p.id]
  win.watchBtn:SetText(watched and "Watching" or "Watch"); win.watchBtn:SetSelected(watched and true or false)
  win.watchBtn:SetScript("OnClick", function()
    ns.db.watch[p.id] = (not ns.db.watch[p.id]) or nil
    if ns.RefreshUI then ns.RefreshUI() end
    ns.ShowChart(p, true)
  end)
  win.alertBtn:SetScript("OnClick", function()
    local entries = {}
    if not ns.ModuleOn("alerts") then
      entries[#entries + 1] = { text = "Turn on the Price alerts module", func = function() ns.SetModule("alerts", true) end }
    elseif p.cur then
      entries[#entries + 1] = { text = "Alert if it drops 10% (" .. ns.Money(math.floor(p.cur * 0.9)) .. ")", func = function() ns.AddAlert(p.id, "<", math.floor(p.cur * 0.9)) end }
      entries[#entries + 1] = { text = "Alert if it rises 10% (" .. ns.Money(math.floor(p.cur * 1.1)) .. ")", func = function() ns.AddAlert(p.id, ">", math.floor(p.cur * 1.1)) end }
      if p.target then entries[#entries + 1] = { text = "Alert at the forecast (" .. ns.Money(p.target) .. ")", func = function()
        ns.AddAlert(p.id, p.target < p.cur and "<" or ">", p.target) end } end
      entries[#entries + 1] = { sep = true }
      entries[#entries + 1] = { text = "Other price… (Tools › Price alerts)", func = function() ns.OpenTool("alerts") end }
    else
      entries[#entries + 1] = { text = "No price yet: scan it first", disabled = true }
    end
    ns.Menu(entries, "Price alert")
  end)

  -- Plain mode (from the Market tab): price and volume only, no events, forecast or side panel.
  local plain = p.plain and true or false
  if plain ~= (win.plainMode or false) then
    win.plainMode = plain
    if plain then
      win.savedShow = { events = win.chart.show.events, forecast = win.chart.show.forecast, floor = win.chart.show.floor }
      win.chart.show.events, win.chart.show.forecast, win.chart.show.floor = false, false, false
      win.chart.show.volume = true
    elseif win.savedShow then
      for k, v in pairs(win.savedShow) do win.chart.show[k] = v end
    end
    for k, b in pairs(win.layers) do
      b:SetShown(not plain or k == "volume"); b:SetSelected(win.chart.show[k] and true or false); b:FitWidth(26)
    end
    win.compareBtn:SetShown(not plain)
    win.side:SetShown(not plain)
    win.chartCard:SetPoint("BOTTOMRIGHT", plain and -12 or -266, 78)
    win.confBar:SetShown(not plain)
  end
  if plain then
    win.badge.text:SetText("MARKET")
    local mc = ns.Color("muted")
    win.badge.text:SetTextColor(mc[1], mc[2], mc[3])
    win.badge.box.opts.fill = { mc[1], mc[2], mc[3], 0.16 }; win.badge.box.opts.border = { mc[1], mc[2], mc[3], 0.6 }
    win.badge.box:Paint(); win.badge:SetWidth((win.badge.text:GetStringWidth() or 30) + 18)
  end

  -- cards
  local s = stats(p.id, p.hist)
  local T = win.tiles
  T.now.value:SetText(p.cur and ns.Money(p.cur) or C.muted .. "no price|r")
  if p.cur and s.day and s.day[2] > 0 then
    local d = p.cur / s.day[2] - 1
    T.now.sub:SetText(string.format("%s%+.1f%%|r today", d >= 0 and C.good or C.bad, d * 100))
  else
    T.now.sub:SetText(C.muted .. "no price a day ago|r")
  end
  T.avg.value:SetText(s.avg and ns.Money(s.avg) or C.muted .. "—|r")
  if s.avg and p.cur then
    local d = p.cur / s.avg - 1
    T.avg.sub:SetText(abs(d) < 0.02 and "right at average" or string.format("now %.0f%% %s average", abs(d) * 100, d < 0 and "under" or "over"))
  else
    T.avg.sub:SetText(string.format("%d prices", s.n))
  end
  T.range.value:SetText((s.lo and s.hi) and (ns.ShortMoney(s.lo[2]) .. " – " .. ns.ShortMoney(s.hi[2])) or C.muted .. "—|r")
  T.range.sub:SetText((s.lo and s.hi) and ("high " .. date("%b %d", s.hi[1]) .. " · low " .. date("%b %d", s.lo[1])) or "")
  if plain then
    T.fc:SetLabel("Sold · 24 hours"); T.fc:SetDot("good")
    T.fc.value:SetText(p.sold24 and ((p.sold24 > 0 and C.good or C.muted) .. p.sold24 .. "|r") or (C.muted .. "—|r"))
    T.fc.sub:SetText(p.sold24 and "units, from the hourly snapshots" or "not measured yet")
    T.conf:SetLabel("Listed now"); T.conf:SetDot("accent2")
    T.conf.value:SetText(p.listed and tostring(p.listed) or (C.muted .. "—|r"))
    T.conf.sub:SetText(string.format("%d price points", #(p.hist or {})))
  else
  T.fc:SetLabel("Forecast · " .. (p.horizon or 7) .. " days")
  T.fc:SetDot(role)
  local fcol = (p.pct or 0) >= 0.04 and C.good or ((p.pct or 0) <= -0.04 and C.bad or C.text)
  T.fc.value:SetText(p.target and (fcol .. ns.Money(p.target) .. "|r") or C.muted .. "—|r")
  T.fc.sub:SetText(p.low and ("likely " .. ns.ShortMoney(p.low) .. " – " .. ns.ShortMoney(p.high)) or "")
  local conf = math.floor((p.confidence or 0) * 100 + 0.5)
  T.conf.value:SetText(p.cur and (conf .. "%") or "-")
  win.confBar.fillF:SetWidth(max(1, 80 * conf / 100))
  local info = p.confidenceInfo
  T.conf:SetLabel("Confidence")
  T.conf.sub:SetText(not p.cur and "Waiting for a price" or
    (info and info.n >= 20 and (info.n .. " similar forecasts") or "Early estimate"))
  end

  -- chart
  win.p = p
  -- An explicit open raises the chart. Price, theme and horizon updates
  -- must leave it behind whichever window the player is using.
  if not win:IsShown() then win:Show()
  elseif not keepView then ns.FocusWindow(win) end
  if not keepView then win.chart.picked = false end
  win.chart:SetForecast(p, keepView)
  if not keepView then win.range:Select(nil) end
  if plain then win.hint:SetText("scroll: zoom · drag: move · right-click: reset")   -- no side panel
  elseif win.chart.picked then fillMoment(p, win.chart.picked) else fillSide(p) end
  -- legend, footer
  local A, B, M = C.accent, C.accent2, C.muted
  local fcC = (p.pct or 0) <= -0.04 and C.bad or ((p.pct or 0) >= 0.04 and C.good or C.text)
  if plain then
    win.legend:SetText(string.format("%s—|r %sPrice|r    %s %sListed|r", A, M, ns.Glyph("dot", "muted", 9), M))
  else
  win.legend:SetText(string.format("%s—|r %sPrice|r    %s- -|r %sForecast|r    %s %sEvent|r    %s %sListed|r%s",
    A, M, fcC, M, ns.Glyph("dot", "accent", 9), M, ns.Glyph("dot", "muted", 9), M,
    (function()
      local out = {}
      for _, cmp in ipairs(win.chart:Compares()) do
        local cc = cmp.color
        out[#out + 1] = string.format("    |cff%02x%02x%02x—|r %s%s|r", floor(cc[1] * 255), floor(cc[2] * 255), floor(cc[3] * 255), M, cmp.name)
      end
      return #out > 0 and (table.concat(out) .. M .. " (scaled)|r") or ""
    end)()))
  end
  local h = p.hist or ns.db.prices[p.id] or {}
  local last = h[#h]
  local age = last and (ns.Now() - last[1]) or nil
  win.footer:Set({
    { dot = (age and age < 6 * 3600) and "good" or "warn", text = age and ("Updated " .. (age < 3600 and (math.floor(age / 60) .. " min") or (math.floor(age / 3600) .. " h")) .. " ago") or "No scan yet" },
    { text = #h .. " price points" },
  })
  local um = win.chart.usedUmbral or (ns.db.pastUntil and ns.db.pastUntil > 0)
  win.creditText:SetText(um and (C.link .. "Data by Umbral Market|r") or "")
  win.credit:SetShown(um and true or false)
end

-- Keep an open chart window in step with the Forecast tab (horizon switches, new prices).
function ns.UpdateChart(p)
  if win and win.p and win.p.plain then return end     -- a Market chart isn't a forecast
  if not p and win and win:IsShown() and win.p and ns.Predict and type(win.p.id) == "number" then
    p = ns.Predict(win.p.id, win.p.horizon)
  end
  if win and win:IsShown() and p and win.p and win.p.id == p.id then ns.ShowChart(p, true) end
end

function ns.ChartShown() return win and win:IsShown() and win.p and win.p.id or nil end
function ns.ChartLayer(k) return win and win.chart.show[k] end     -- for tests

-- The items drawn next to the chart's own (Compare…): get and set them.
function ns.ChartCompares() return (win and win.chart:Compares()) or {} end
function ns.ChartMainId() return win and win.p and win.p.id end
function ns.SetChartCompares(list)
  if not win then return end
  win.chart:SetCompares(list)
  local n = #(list or {})
  win.compareBtn:SetText(n == 0 and "Compare…" or (n == 1 and ("vs " .. list[1].name) or ("vs " .. n .. " items")))
  win.compareBtn:SetSelected(n > 0); win.compareBtn:FitWidth(26)
  if win.p then ns.ShowChart(win.p, true) end
  local pk = _G.GoldOracleCompare                     -- keep the picker in front while choosing
  if pk and pk:IsShown() and ns.FocusWindow then ns.FocusWindow(pk) end
end
