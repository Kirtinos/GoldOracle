-- GoldOracle: grades its own forecasts and tunes itself.
-- Once a day per item it saves the forecast. Seven days later it looks up the real
-- price, records whether the forecast was right, and nudges the weight of every
-- rule that contributed (normalised least-mean-squares). Rules that keep being
-- wrong fade out; rules that keep being right get more say.
local _, ns = ...

local abs, max, min, floor = math.abs, math.max, math.min, math.floor
local DAY = 86400
local HORIZON = 7 * DAY
local LOG_GAP = 20 * 3600       -- at most one saved forecast per item per ~day
local LEARN_RATE = 0.15
local W_MIN, W_MAX = 0, 3
local STABLE = 0.04             -- moves under 4% count as "stable" (direction score)
local MARGIN = 0.04             -- a forecast is right if the real change lands within 4 points of it

local function closeEnough(pred, actual) return abs(actual - pred) <= MARGIN end

ns.KindLabels = {
  craft = "Recipe changes", vendor = "Vendor price changes", drop = "Drop-rate changes",
  avail = "Items added or removed", farm = "Farm nerfs", duration = "Buff duration changes",
  pass = "Reagent knock-on effects", demand = "Product demand knock-on", trend = "Price momentum",
  raid = "Raid-week cycle", supply = "Stock vs sales", stat = "Statistical model",
  lead = "Other markets moving first", event = "Events and raid resets",
  announce = "Announcements and blue posts", floor = "Material costs", buyout = "Likely buy-outs",
}

-- Price nearest to time t (within `tol` seconds), from your scans and the market file.
function ns.PriceAt(id, t, tol)
  tol = tol or 18 * 3600
  local h = ns.db.prices[id]
  if not h then return nil end
  local best, bestDist
  for _, smp in ipairs(h) do
    local d = abs(smp[1] - t)
    if d <= tol and (not bestDist or d < bestDist) then best, bestDist = smp[2], d end
  end
  return best
end

function ns.LogPredictions()
  local db, now = ns.db, ns.Now()
  local last = {}
  for _, e in ipairs(db.predLog) do
    if not last[e.id] or e.t > last[e.id] then last[e.id] = e.t end
  end
  local n = 0
  for _, p in ipairs(ns.ForecastAll(7)) do
    if p.cur and (not last[p.id] or now - last[p.id] >= LOG_GAP) then
      local c = {}
      for k, v in pairs(p.contrib or {}) do c[k] = floor(v * 10000 + 0.5) / 10000 end
      -- also keep the 1- and 3-day forecasts so each horizon gets its own track record
      local p1, p3 = ns.Predict(p.id, 1), ns.Predict(p.id, 3)
      table.insert(db.predLog, { t = now, id = p.id, cur = p.cur, pct = p.pct, c = c, p1 = p1.pct, p3 = p3.pct,
        raw1 = p1.confidenceInfo.raw, raw3 = p3.confidenceInfo.raw, raw7 = p.confidenceInfo.raw,
        shown1 = p1.confidence, shown3 = p3.confidence, shown7 = p.confidence })
      n = n + 1
    end
  end
  return n
end

local function sign(x) if x >= STABLE then return 1 elseif x <= -STABLE then return -1 end return 0 end

-- Normalised LMS: move each weight in proportion to how much its rule contributed.
local function learn(c, actual, predicted)
  local w = ns.db.weights
  local norm = 0
  for _, v in pairs(c) do norm = norm + v * v end
  if norm < 1e-6 then return end
  local err = actual - predicted
  for k, v in pairs(c) do
    local cur = w[k] or 1
    w[k] = max(W_MIN, min(W_MAX, cur + LEARN_RATE * err * v / norm))
  end
end

function ns.GradePredictions()
  local db, now = ns.db, ns.Now()
  local keep, graded = {}, 0
  db.gradesShort = db.gradesShort or {}
  for _, e in ipairs(db.predLog) do
    -- short horizons: graded on their own, no weight learning
    for _, hz in ipairs({ { 1, "p1", "g1" }, { 3, "p3", "g3" } }) do
      local days, pk, gk = hz[1], hz[2], hz[3]
      if e[pk] and not e[gk] and now - e.t >= days * DAY then
        local ap = ns.PriceAt(e.id, e.t + days * DAY, 8 * 3600)
        if ap and e.cur and e.cur > 0 then
          local a = max(-1, min(1, ap / e.cur - 1))
          table.insert(db.gradesShort, { t = e.t, id = e.id, h = days, pct = e[pk], actual = a,
            raw = e["raw" .. days], shown = e["shown" .. days],
            hit = closeEnough(e[pk], a), dirHit = sign(e[pk]) == sign(a), v = 2 })
          e[gk] = true
        elseif now - e.t > (days + 2) * DAY then
          e[gk] = true
        end
      end
    end
    if now - e.t >= HORIZON then
      local actualPrice = ns.PriceAt(e.id, e.t + HORIZON)
      if actualPrice and e.cur and e.cur > 0 then
        local a = max(-1, min(1, actualPrice / e.cur - 1))
        -- what the forecast would be with today's weights, so learning does not overshoot
        local pred = 0
        for k, v in pairs(e.c) do pred = pred + v * (db.weights[k] or 1) end
        pred = max(-0.6, min(0.6, pred))
        local dominant, dv = nil, 0
        for k, v in pairs(e.c) do if abs(v) > dv then dominant, dv = k, abs(v) end end
        table.insert(db.grades, {
          t = e.t, id = e.id, pct = e.pct, actual = a, raw = e.raw7, shown = e.shown7,
          hit = closeEnough(e.pct, a), dirHit = sign(e.pct) == sign(a), kind = dominant, v = 2,
        })
        learn(e.c, a, pred)
        graded = graded + 1
      elseif now - e.t < HORIZON + 4 * DAY then
        keep[#keep + 1] = e          -- no price yet near day 7; wait for a scan
      end
    else
      keep[#keep + 1] = e
    end
  end
  db.predLog = keep
  ns.ClearCache()
  while #db.grades > 3000 do table.remove(db.grades, 1) end
  while #db.gradesShort > 4000 do table.remove(db.gradesShort, 1) end
  if graded > 0 then ns.Print(string.format("Graded %d forecasts from a week ago. /go accuracy", graded)) end
  return graded
end

-- Track record over the last `days` days.
function ns.Accuracy(days)
  local now = ns.Now()
  local from = now - (days or 60) * DAY - HORIZON
  local n, hits, dirHits, err, naive = 0, 0, 0, 0, 0
  local byKind = {}
  for _, g in ipairs(ns.db.grades) do
    if g.t >= from then
      n = n + 1
      -- grades saved before 0.13.3 only stored the direction score: rescore them
      local hit = closeEnough(g.pct, g.actual)
      local dir = g.dirHit
      if dir == nil then dir = sign(g.pct) == sign(g.actual) end
      g.hit = hit
      if hit then hits = hits + 1 end
      if dir then dirHits = dirHits + 1 end
      err = err + abs(g.actual - g.pct)
      naive = naive + abs(g.actual)          -- "price will not change" baseline
      if g.kind then
        local k = byKind[g.kind] or { n = 0, hits = 0 }
        k.n = k.n + 1; if hit then k.hits = k.hits + 1 end
        byKind[g.kind] = k
      end
    end
  end
  return {
    n = n, hitRate = n > 0 and hits / n or nil, dirRate = n > 0 and dirHits / n or nil,
    mae = n > 0 and err / n or nil, naiveMae = n > 0 and naive / n or nil, byKind = byKind,
  }
end

function ns.AccuracyLines()
  local a = ns.Accuracy(60)
  local out = {}
  local m = ns.market and ns.market.model
  if m and m.tests and m.tests > 0 then
    out[#out + 1] = string.format("Statistical model backtest: %s%.0f%% vs \"no change\", %.0f%% direction right (%d tests on %d items).",
      m.skill >= 0 and "better by " or "worse by ", math.abs(m.skill) * 100, m.hit * 100, m.tests, m.items)
  end
  -- Compare the score actually displayed with outcomes, separately from model backtests.
  for _, h in ipairs({1, 3, 7}) do
    local n, total, hits = 0, 0, 0
    local log = h == 7 and ns.db.grades or ns.db.gradesShort
    for _, g in ipairs(log or {}) do
      if (g.h or 7) == h and g.shown and g.dirHit ~= nil and g.t and g.t >= ns.Now() - (60 + h) * DAY then
        n, total = n + 1, total + g.shown
        if g.dirHit then hits = hits + 1 end
      end
    end
    if n > 0 then
      out[#out+1] = string.format("%d-day confidence shown: %.0f%% average, %.0f%% direction right (%d graded).",
        h, total * 100 / n, hits * 100 / n, n)
    end
  end
  if a.n == 0 then
    out[#out+1] = "No graded 7-day forecasts yet. Forecasts are graded 7 days after they are made, using prices from your scans or the market data."
    out[#out+1] = string.format("Waiting to be graded: %d", #ns.db.predLog)
    return out
  end
  out[#out + 1] = string.format("7-day forecasts, last 60 days: %d graded. %.0f%% right (real change within 4 points of the forecast), %.0f%% got the direction right.",
    a.n, a.hitRate * 100, a.dirRate * 100)
  for _, days in ipairs({ 1, 3 }) do
    local n, hits, dirs = 0, 0, 0
    for _, g in ipairs(ns.db.gradesShort or {}) do
      if g.h == days then
        n = n + 1
        if closeEnough(g.pct, g.actual) then hits = hits + 1 end
        local d = g.dirHit; if d == nil then d = sign(g.pct) == sign(g.actual) end
        if d then dirs = dirs + 1 end
      end
    end
    if n > 0 then out[#out + 1] = string.format("%d-day forecasts: %d graded, %.0f%% right, %.0f%% direction right.", days, n, hits / n * 100, dirs / n * 100) end
  end
  local better = (a.naiveMae - a.mae) / max(a.naiveMae, 1e-6) * 100
  out[#out + 1] = string.format("Average miss %.1f%% vs %.1f%% for guessing \"no change\" (%s%.0f%%).",
    a.mae * 100, a.naiveMae * 100, better >= 0 and "better by " or "worse by ", abs(better))
  for k, v in pairs(a.byKind) do
    out[#out + 1] = string.format("  %s: %d/%d right, weight now %.2f", ns.KindLabels[k] or k, v.hits, v.n, ns.db.weights[k] or 1)
  end
  out[#out + 1] = string.format("Waiting to be graded: %d", #ns.db.predLog)
  return out
end

-- Grading of one item for tooltips: "this item: 4/6 right".
function ns.ItemTrackRecord(id)
  local n, hits = 0, 0
  for _, g in ipairs(ns.db.grades) do
    if g.id == id then n = n + 1; if closeEnough(g.pct, g.actual) then hits = hits + 1 end end
  end
  return n, hits
end
