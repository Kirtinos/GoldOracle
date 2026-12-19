-- GoldOracle: combines hotfix signals, your price history and the raid week
-- into a rough 7-day forecast per item. It is a rule-based estimate, not a promise.
local _, ns = ...

local abs, max, min, floor = math.abs, math.max, math.min, math.floor
local HALF_LIFE_DAYS = 10     -- a hotfix's effect on the forecast halves every 10 days
local WEEK = 7 * 86400
-- Weekly raid reset, in seconds after Thursday 00:00 UTC (the Unix epoch was a Thursday).
local RESET = { US = 5 * 86400 + 15 * 3600,   -- Tuesday 7:00 PST
                EU = 6 * 86400 + 4 * 3600 }   -- Wednesday 5:00 CET

local FLOOR_SLACK = 0.85

-- Break-even price for a crafter who buys the materials: material cost per item,
-- plus the 5% auction cut. Returns price, short explanation; nil if a price is missing.
-- Things that drop, are skinned, mined, picked or disenchanted: anyone can get them without
-- crafting, so what it costs to craft them says nothing about how low they can go.
local GATHERED = { herb = true, ore = true, leather = true, cloth = true, ench = true, elemental = true }
local function gathered(id)
  if ns.Recipes and ns.Recipes[id] then return false end        -- known crafted-only (Cured Rugged Hide)
  local info = ns.Items and ns.Items[id]
  if info and GATHERED[info.cat] then return true end
  for _, ids in pairs(ns.ZoneSupply) do
    for _, source in ipairs(ids) do if source == id then return true end end
  end
  return false
end
ns.IsGathered = gathered

function ns.CraftFloor(id)
  if gathered(id) then return nil end
  local reagents, outQ
  for _, c in pairs(ns.db.chars or {}) do
    for _, r in pairs(c.crafts or {}) do
      if r.out == id and r.reagents and next(r.reagents) then
        reagents, outQ = r.reagents, ((r.qMin or 1) + (r.qMax or r.qMin or 1)) / 2
        break
      end
    end
    if reagents then break end
  end
  local src = "your recipe"
  if not reagents then reagents, outQ, src = ns.Recipes and ns.Recipes[id], 1, "recipe" end
  if not reagents then return nil end
  local cost = 0
  for rid, q in pairs(reagents) do
    local p = ns.CurrentPrice(rid) or ns.RefValue(rid)
    if not p then return nil end
    cost = cost + p * q
  end
  if cost <= 0 then return nil end
  return floor(cost / (outQ or 1) / 0.95 + 0.5), "material cost, " .. src
end

function ns.Now() return (ns.clock and ns.clock()) or time() end

function ns.ItemName(id)
  if ns.Items[id] then return ns.Items[id].name end
  if ns.db and ns.db.names and ns.db.names[id] then return ns.db.names[id] end
  if ns.db and ns.db.mnames and ns.db.mnames[id] and ns.db.mnames[id] ~= "" then return ns.db.mnames[id] end   -- Market tab's names
  -- the game's own cache (anything you've seen): kept, so lists never show a blank name
  local get = C_Item and C_Item.GetItemNameByID
  local n = get and type(id) == "number" and get(id)
  if type(n) == "string" and n ~= "" then
    if ns.db then ns.db.mnames = ns.db.mnames or {}; ns.db.mnames[id] = n end
    return n
  end
  return nil
end

local function sameItem(s, id, lname)
  -- Recheck previously saved category matches without changing the saved posts.
  if s.viaCat and s.line and not (ns.CategoryMention(s.line, "potion")
      or ns.CategoryMention(s.line, "flask") or ns.CategoryMention(s.line, "elixir")) then return false end
  if s.id then return s.id == id end
  return lname and s.name and string.lower(s.name) == lname
end

local function signalValue(s, now)
  local ageDays = max(0, now - (s.t or now)) / 86400
  -- one post can halve an item's price or double it, not more
  local full = max(-0.6, min(1.0, s.dir * s.mag * (s.boost or 1) * s.conf))
  return full * (0.5 ^ (ageDays / HALF_LIFE_DAYS))
end

-- Sum of direct signals for an item; `onlyKinds` filters by kind when given.
local function direct(id, now, onlyKinds)
  local name = ns.ItemName(id)
  local lname = name and string.lower(name)
  local total = 0
  for _, s in ipairs(ns.db.signals) do
    if sameItem(s, id, lname) and (not onlyKinds or onlyKinds[s.kind]) then
      total = total + signalValue(s, now)
    end
  end
  return total
end

local function avgPrice(samples, from, to)
  local sum, n = 0, 0
  for _, smp in ipairs(samples) do
    if smp[1] >= from and smp[1] < to then sum = sum + smp[2]; n = n + 1 end
  end
  if n == 0 then return nil end
  return sum / n
end

function ns.CurrentPrice(id)
  local h = ns.db.prices[id]
  if h and #h > 0 then return h[#h][2], h[#h][1] end
  return nil
end

function ns.Ceiling(id)
  local name = ns.ItemName(id)
  return name and ns.CeilingByName[name] or nil
end

function ns.HoursSinceReset(now)
  local off = RESET[ns.region or "US"] or RESET.US
  return ((now - off) % WEEK) / 3600
end

local PASS_KINDS = { vendor = true, drop = true, avail = true, farm = true }
local DEMAND_KINDS = { duration = true }

-- How much of a 7-day rule effect shows up within each horizon.
local RULE_SCALE = { [1] = 0.35, [3] = 0.7, [7] = 1 }
local LEAD_SCALE = { [1] = 0.6, [3] = 0.9, [7] = 1 }
ns.Horizons = { 1, 3, 7 }
local Z70 = 1.04

function ns.ModelFor(id)
  local e = ns.market and ns.market.items and ns.market.items[id]
  return e and e.f and e.f.m, e and e.f and e.f.lead
end

-- Day-to-day volatility from your own price history (fallback for the range).
local function ownSigma(h, days)
  if not h or #h < 4 then return 0.08 * math.sqrt(days / 7) end
  local logs, prev = {}, nil
  for _, smp in ipairs(h) do
    if prev and smp[1] - prev[1] >= 12 * 3600 and prev[2] > 0 and smp[2] > 0 then
      logs[#logs + 1] = math.log(smp[2] / prev[2]) / math.sqrt((smp[1] - prev[1]) / 86400)
    end
    if not prev or smp[1] - prev[1] >= 12 * 3600 then prev = smp end
  end
  if #logs < 3 then return 0.08 * math.sqrt(days / 7) end
  local m = 0
  for _, v in ipairs(logs) do m = m + v end
  m = m / #logs
  local var = 0
  for _, v in ipairs(logs) do var = var + (v - m) ^ 2 end
  return math.min(0.4, math.sqrt(var / (#logs - 1)) * math.sqrt(days))
end

-- Map a score to past direction outcomes for the same horizon and type of call.
-- Grade the original score, never a score recomputed after seeing the outcome.
local function band(score) return min(10, floor(score * 10) + 1) end
local function reliability(H, stable)
  local bins, items = {}, {}
  for i = 1, 10 do bins[i] = { n = 0, hits = 0 } end
  local log = H == 7 and ns.db.grades or ns.db.gradesShort
  for i = #(log or {}), 1, -1 do
    local g = log[i]
    if (g.h or 7) == H and g.dirHit ~= nil then
      if g.id then
        local r = items[g.id] or { n = 0, hits = 0 }
        items[g.id] = r
        if r.n < 20 then
          r.n = r.n + 1
          if g.dirHit then r.hits = r.hits + 1 end
        end
      end
      if g.raw and g.pct and (abs(g.pct) < 0.04) == stable then
        local b = bins[band(g.raw)]
        b.n = b.n + 1
        if g.dirHit then b.hits = b.hits + 1 end
      end
    end
  end
  -- Shrink sparse rates towards the bin centre with 20 prior observations.
  -- Pool adjacent reversals so worse data cannot produce higher confidence.
  local blocks = {}
  for i, b in ipairs(bins) do
    local a = { first = i, last = i, sum = b.hits + 20 * (i - 0.5) / 10, weight = b.n + 20 }
    while #blocks > 0 do
      local prev = blocks[#blocks]
      if prev.sum / prev.weight <= a.sum / a.weight then break end
      a.first, a.sum, a.weight = prev.first, prev.sum + a.sum, prev.weight + a.weight
      blocks[#blocks] = nil
    end
    blocks[#blocks + 1] = a
  end
  for _, a in ipairs(blocks) do
    for i = a.first, a.last do bins[i].rate = a.sum / a.weight end
  end
  return { bins = bins, items = items }
end

local function confidenceFor(id, H, total, strength, agree, model, method, stamp, now)
  local stable = abs(total) < 0.04
  local history = ns.Cached("reliability:" .. H .. tostring(stable), 60, reliability, H, stable)
  local r = history.items[id] or { n = 0, hits = 0 }
  local tests = method and model["bt" .. H] or 0
  local hit = method and model["hit" .. H] or 0
  local prior = (4 + tests * hit) / (8 + tests)
  local track = (prior * 6 + r.hits) / (6 + r.n)
  local sample = 0.7 + 0.3 * min(1, (tests + r.n) / 20)
  local age = stamp and max(0, (now - stamp) / 3600)
  local fresh = not age and 0 or age <= 2 and 1 or age <= 6 and 0.9 or age <= 24 and 0.7 or 0.4
  local e = ns.market and ns.market.items and ns.market.items[id]
  local f = e and e.f or {}
  local sales = f.s7 or f.s24
  local liquid = not sales and 0.85 or sales < 1 and 0.55 or sales < 5 and 0.75 or sales < 20 and 0.9 or 1
  -- A steady forecast can be right even without a strong directional signal.
  local signal = stable and (1 - 0.35 * strength) or (0.65 + 0.35 * strength) * (0.5 + 0.5 * agree)
  local raw = max(0, min(1, track * signal * sample * fresh * liquid))
  local bins = history.bins
  local pos = raw * 10 + 0.5
  local i = floor(pos)
  local left = i == 0 and 0 or bins[i].rate
  local right = i == 10 and 1 or bins[i+1].rate
  local t = i == 0 and raw * 20 or i == 10 and (raw - 0.95) * 20 or pos - i
  local score = max(0, min(1, left + (right - left) * t))
  local b = bins[band(raw)]
  return score, { raw = raw, n = b.n, hits = b.hits, tests = tests, hit = hit,
    recent = r.n, correct = r.hits, track = track, signal = signal, sample = sample,
    age = age, fresh = fresh, sales = sales, daily = f.s7 ~= nil, liquid = liquid }
end

local function predict(id, horizon)
  local H = horizon or (ns.db.opts and ns.db.opts.horizon) or 7
  local rs = RULE_SCALE[H] or 1
  local now = ns.Now()
  local db = ns.db
  local name = ns.ItemName(id)
  local lname = name and string.lower(name)
  local reasons, total, evidence, contrib = {}, 0, 0, {}
  local weights = db.weights or {}
  local model, lead = ns.ModelFor(id)
  -- kind: which rule produced it. Grading.lua learns a weight per kind from how
  -- past forecasts turned out; contrib keeps the unweighted values for that.
  local function add(v, text, kind, url)
    if abs(v) < 0.002 then return end
    contrib[kind] = (contrib[kind] or 0) + v
    v = v * (weights[kind] or 1)
    total = total + v; evidence = evidence + abs(v)
    reasons[#reasons + 1] = { v = v, text = text, kind = kind, url = url }
  end

  local cur, stamp = ns.CurrentPrice(id)

  -- 1. Hotfix / news / in-game change signals for this item.
  -- Notes and in-game detection often report the same change, so per kind the
  -- strongest signal counts fully and the others count a quarter.
  local byKind = {}
  local newsDir          -- an item named in a recent post: the price is moving to a new level
  for _, s in ipairs(db.signals) do
    if sameItem(s, id, lname) then
      local v = signalValue(s, now)
      local text = s.reason .. " [" .. (s.src or "?") .. "]"
      if s.watch and s.t and now - s.t < 14 * 86400 then newsDir = s.dir end
      -- Already priced in: if we know the price from when the change went live, the
      -- forecast only expects the part of the move that hasn't happened yet. Without
      -- that price, the effect just fades with age. Watched items (named in a post) use
      -- the last price before the post, from an hour after it.
      local p0
      if cur and s.t and s.watch and s.t < now - 3600 then
        for _, smp in ipairs(db.prices[id] or {}) do
          if smp[1] <= s.t and smp[1] >= s.t - 24 * 3600 then p0 = smp[2] end
        end
      elseif cur and s.t and s.t < now - 6 * 3600 and ns.PriceAt then
        p0 = ns.PriceAt(id, s.t, 24 * 3600)
      end
      if p0 and p0 > 0 then
        local full = max(-0.6, min(1.0, s.dir * s.mag * (s.boost or 1) * s.conf))
        local moved = cur / p0 - 1
        if moved * full > 0 then
          -- what's left, as a change from today's price: where the news says it ends up
          -- (the price before it, moved by the full effect) compared with now
          local left = (abs(moved) >= abs(full)) and 0 or (p0 * (1 + full) / cur - 1)
          if abs(left) < abs(v) then v = left end   -- never more than the age-faded effect
          text = text .. string.format(" (already moved %+.0f%% of an expected %+.0f%%)", moved * 100, full * 100)
        end
      end
      if s.kind == "vendor" and s.old and s.old > 0 then
        if cur then v = v * min(1, (2 * s.old) / cur) else v = v * 0.5 end
      end
      byKind[s.kind] = byKind[s.kind] or {}
      table.insert(byKind[s.kind], { v = v * rs, text = text, kind = s.kind,
        url = s.url or (ns.HistoryURL and ns.HistoryURL(s.src)) })
    end
  end
  for _, list in pairs(byKind) do
    table.sort(list, function(a, b) return abs(a.v) > abs(b.v) end)
    for i, e in ipairs(list) do add(i == 1 and e.v or e.v * 0.25, e.text, e.kind, e.url) end
  end

  -- 2. Supply changes on reagents pass through to what is crafted from them.
  -- With a recipe: by cost. When a post moves a reagent, the material cost the post implies
  -- (each reagent at its price before the post, moved by what the post says) is compared
  -- with the cost before it, and the product is expected to follow 80% of that change, from
  -- its own price before the post. So a flask whose Black Lotus halves is expected to fall
  -- by Black Lotus's share of its cost, and a fall that already happened isn't counted twice.
  local links = ns.GetLinks(id)
  local recipe = ns.Recipes and ns.Recipes[id]
  local passed = false
  if recipe and cur then
    local t0
    for rid in pairs(recipe) do
      local rname = ns.ItemName(rid)
      for _, sg in ipairs(db.signals) do
        if (PASS_KINDS[sg.kind] or sg.kind == "announce") and sg.t and now - sg.t < 14 * 86400
          and sameItem(sg, rid, rname and string.lower(rname)) then
          if not t0 or sg.t < t0 then t0 = sg.t end
        end
      end
    end
    if t0 then
      local function before(i)                       -- last price at or before t0 (within 2 days)
        local b
        for _, smp in ipairs(db.prices[i] or {}) do
          if smp[1] <= t0 and smp[1] >= t0 - 2 * 86400 then b = smp[2] end
        end
        return b
      end
      local costB, costE, ok, top, topV = 0, 0, true, nil, 0
      for rid, q in pairs(recipe) do
        local b = before(rid) or ns.CurrentPrice(rid)
        if not b then ok = false; break end
        local eff = max(-0.6, min(1.0, direct(rid, now, nil)))
        costB = costB + q * b
        costE = costE + q * b * (1 + eff)
        if abs(q * b * eff) > topV then top, topV = rid, abs(q * b * eff) end
      end
      local p0 = before(id)
      if ok and costB > 0 and p0 and p0 > 0 then
        local d = costE / costB - 1
        if abs(d) >= 0.02 then
          local v = p0 * (1 + d * 0.8) / cur - 1          -- from where it was, compared with now
          if v * d > 0 then
            add(v * rs, string.format("materials %+.0f%% after news on %s: crafters follow", d * 100,
              ns.ItemName(top) or "a reagent"), "pass")
          end
          passed = true
        end
      end
    end
  end
  if links and #links > 0 and not passed then
    for _, rid in ipairs(links) do
      local v = direct(rid, now, PASS_KINDS)
      if v ~= 0 then add(v * 0.4 / #links * rs, "reagent " .. (ns.ItemName(rid) or rid) .. " is expected to move", "pass") end
    end
  end
  -- 3. Demand changes on products pass back to their reagents
  local allLinks = {}
  for pid, l in pairs(ns.Links) do allLinks[pid] = l end
  if db.links then for pid, l in pairs(db.links) do allLinks[pid] = l end end
  for pid, l in pairs(allLinks) do
    for _, rid in ipairs(l) do
      if rid == id then
        local v = direct(pid, now, DEMAND_KINDS)
        if v ~= 0 then add(v * 0.5 * rs, "demand for " .. (ns.ItemName(pid) or pid) .. " changes", "demand") end
      end
    end
  end

  -- 4. The companion selects a method separately for each item and horizon.
  --    When it exists it replaces the simple momentum rule.
  local hk = "h" .. H
  local method = model and model["method" .. H]
  local methods = { trend = "recent trend", median = "return toward the recent median",
    weekly = "weekly pattern", flat = "steady price" }
  if model and model[hk] then
    local skill = model[method and ("skill" .. H) or "skill"]
    local trust = method and 1 or (skill and max(0.2, min(1, skill + 0.3)) or 0.5)
    local v = (math.exp(model[hk]) - 1) * trust
    local bt = skill and string.format(" (backtest: %s%.0f%% vs no change)", skill >= 0 and "better by " or "worse by ", abs(skill) * 100) or ""
    -- After a post that names the item, its old prices no longer say where it's heading:
    -- the model would pull it back towards the old average. Mostly ignore that pull.
    if newsDir and v * newsDir < 0 then
      v = v * 0.15
      bt = bt .. " (mostly set aside: a post changed its price level)"
    end
    add(v, "statistical model: " .. (methods[method] or "trend and weekly pattern") .. bt, "stat")
  else
    local h = db.prices[id]
    if h and #h >= 3 then
      local recent = avgPrice(h, now - 86400, now + 1)
      local before = avgPrice(h, now - 4 * 86400, now - 86400)
      if recent and before and before > 0 then
        local mom = (recent - before) / before
        add(max(-0.15, min(0.15, mom * 0.25)) * rs, string.format("price trend %+.0f%% over the last day", mom * 100), "trend")
      end
    end
  end

  -- 5. Early signal: another market moved first and yours hasn't caught up
  if lead and lead.gap then
    local v = (math.exp(lead.gap) - 1) * 0.4 * (LEAD_SCALE[H] or 1)
    add(v, string.format("%s moved %+.0f%% in 24h; yours hasn't yet", lead.src or "another market", (math.exp(lead.move or lead.gap) - 1) * 100), "lead")
  end

  -- 6. Events (incl. the weekly raid reset unless the model already knows the weekly pattern)
  if ns.EventEffect then
    local v, names = ns.EventEffect(id, H, method == "weekly" or (not method and model and model.amp ~= nil))
    if v ~= 0 then add(v, "event: " .. table.concat(names, ", "), "event") end
  end

  -- Only part of a recent buy-out premium is expected to unwind.
  local reset = ns.Buyout(id)
  if reset and cur and cur > reset.base and now >= reset.t and now - reset.t < 2 * 86400 then
    local remaining = 1 - (now - reset.t) / (2 * 86400)
    add(-min(0.25, 0.5 * (1 - reset.base / cur)) * remaining * rs,
        "After a likely buy-out, the price may slip back", "buyout")
  end

  -- 7. Stock vs sales from the market data
  if ns.SupplySignal then
    local v, why = ns.SupplySignal(id)
    if v then add(v * rs, why, "supply") end
  end

  -- Cheap stock can persist. Cost is a small, learnable influence only.
  local fl = ns.CraftFloor(id)
  if fl and cur and cur > 0 and cur < fl * FLOOR_SLACK then
    add(min(0.03, (fl * FLOOR_SLACK / cur - 1) * 0.1) * rs,
        "below material cost, so fewer crafters may restock", "floor")
  end
  local signed = total
  total = max(-0.6, min(0.6, total))
  local target = cur and floor(cur * (1 + total) + 0.5) or nil

  -- Range (about 70% likely): from the model's backtested error, else from your price history
  local sigma = (model and model["s" .. H]) or ownSigma(db.prices[id], H)
  local low, high
  if target then
    low = floor(target * math.exp(-Z70 * sigma) + 0.5)
    high = floor(target * math.exp(Z70 * sigma) + 0.5)
  end

  -- Black Market vendor ceiling
  local cap = ns.Ceiling(id)
  if cap and cur then
    local capNow = (db.opts and db.opts.bartering) and floor(cap * 0.9) or cap
    if cur > capNow * 0.95 then
      reasons[#reasons + 1] = { v = -0.05, text = "near the Black Market vendor's price ceiling" }
      signed, evidence = signed - 0.05, evidence + 0.05
      total = min(total, -0.05)
      target = floor(cur * (1 + total) + 0.5)
    end
    if target and target > capNow then target = capNow end
    if high and high > capNow then high = capNow end
  end

  local label = "STABLE"
  if total >= 0.04 then label = "RISING" elseif total <= -0.04 then label = "FALLING" end

  local strength = min(1, evidence / rs * 3)
  local agree = evidence > 0 and min(1, abs(signed) / evidence) or 0
  local confidence, info = confidenceFor(id, H, total, strength, agree, model, method, stamp, now)
  table.sort(reasons, function(a, b) return abs(a.v) > abs(b.v) end)
  local p = {
    id = id, name = name or ("item " .. id), pct = total, label = label, horizon = H,
    confidence = confidence, confidenceInfo = info, cur = cur, target = target, low = low, high = high, sigma = sigma,
    reasons = reasons, contrib = contrib, model = model,
  }
  p.signal, p.signalWhy = ns.Signal(p)
  return p
end

-- BUY / SELL / HOLD (balanced): buy when +8% or more is expected, the low end of the
-- range is no worse than -2%, and reselling still clears 5% after the auction cut.
function ns.Signal(p)
  if not p.cur or not p.target then return "HOLD", "no price yet" end
  local o = ns.db.opts
  local buyAt, sellAt = o.buyPct or 0.08, o.sellPct or -0.05
  local lowPct = p.low and (p.low / p.cur - 1) or -1
  local afterCut = (1 + p.pct) * 0.95 - 1
  local days = p.horizon == 1 and "1 day" or (p.horizon .. " days")
  if p.pct >= buyAt and lowPct >= -0.02 and afterCut >= 0.05 then
    return "BUY", string.format("buy now: ~%+.0f%% after the cut in %s", afterCut * 100, days)
  elseif p.pct <= sellAt then
    return "SELL", string.format("sell now: expected %+.0f%% in %s", p.pct * 100, days)
  end
  return "HOLD", "no clear move"
end

-- Changes from posts (hotfix posts, blue posts, the built-in history, pasted notes) that
-- touch an item, newest first; not changes the addon spotted in game itself.
local POST_DAYS = 7
function ns.PostSignals(id, days)
  local now, out = ns.Now(), {}
  local name = ns.ItemName(id)
  local lname = name and string.lower(name)
  local from = now - (days or POST_DAYS) * 86400
  for _, s in ipairs(ns.db.signals) do
    if s.src ~= "seen in game" and (s.t or 0) >= from and sameItem(s, id, lname) then out[#out + 1] = s end
  end
  table.sort(out, function(a, b) return (a.t or 0) > (b.t or 0) end)
  return out
end

-- Forecast every watched item and every item that has a signal.
function ns.ForecastAll(horizon)
  local ids, seen = {}, {}
  local function push(id) if id and not seen[id] then seen[id] = true; ids[#ids + 1] = id end end
  for id in pairs(ns.db.watch) do push(id) end
  for _, s in ipairs(ns.db.signals) do push(s.id) end
  local out = {}
  for _, id in ipairs(ids) do out[#out + 1] = ns.Predict(id, horizon) end
  table.sort(out, function(a, b) return abs(a.pct) > abs(b.pct) end)
  return out
end

-- Tell you when an item you watch or own changes to BUY or SELL.
function ns.CheckSignalFlips()
  local db = ns.db
  db.lastSignal = db.lastSignal or {}
  local owned = {}
  for _, c in pairs(db.chars) do
    for _, src in ipairs({ c.bags or {}, c.bank or {} }) do for id in pairs(src) do owned[id] = true end end
  end
  local flips = {}
  db.flipAlerts = db.flipAlerts or {}
  for _, p in ipairs(ns.ForecastAll(7)) do
    local prev = db.lastSignal[p.id]
    if p.cur and prev and prev ~= p.signal and p.signal ~= "HOLD" and (db.watch[p.id] or owned[p.id])
        and ns.Now() - (db.flipAlerts[p.id] or 0) >= 1800 then
      db.flipAlerts[p.id] = ns.Now()
      flips[#flips + 1] = string.format("%s: %s -> %s (%s)", p.name, prev, p.signal, p.signalWhy)
    end
    if p.cur then db.lastSignal[p.id] = p.signal end
  end
  for i = 1, math.min(5, #flips) do ns.Alert(flips[i]) end
  if #flips > 5 then ns.Print(string.format("...and %d more signal changes. /go", #flips - 5)) end
end

function ns.Money(c)
  if not c then return "?" end
  if c < 0 then return "-" .. ns.Money(-c) end
  c = floor(c + 0.5)
  local g, s, cc = floor(c / 10000), floor(c / 100) % 100, c % 100
  if g > 0 then return string.format("%dg %02ds", g, s) end
  if s > 0 then return string.format("%ds %02dc", s, cc) end
  return string.format("%dc", cc)
end

-- Forecasts are cached for a few seconds: tooltips refresh several times a second and the
-- Forecast list, sorting and search would otherwise redo every item each time. A new
-- price for an item (RecordPrice) or new market data drops its cached forecast at once.
ns.PRED_TTL = 3          -- seconds (the tests set 0: they change prices directly)
local lastSig
function ns.Predict(id, horizon)
  local H = horizon or (ns.db.opts and ns.db.opts.horizon) or 7
  -- new or removed news signals or events change forecasts: start afresh when they do
  local sig = #ns.db.signals .. ":" .. #(ns.db.events or {}) .. ":" .. tostring(ns.db.marketGenerated)
  if sig ~= lastSig then lastSig = sig; ns.ClearCache() end
  return ns.Cached("pred" .. tostring(id) .. ":" .. H, ns.PRED_TTL, predict, id, H)
end
function ns.ForgetPrediction(id)
  for _, h in ipairs({ 1, 3, 7, 14 }) do ns.ClearCache("pred" .. tostring(id) .. ":" .. h) end
end
