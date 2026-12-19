-- GoldOracle: market data from tools/fetch_auctions.py (Blizzard's hourly auction
-- data for your faction house and Blackwater), plus sell-through figures.
local _, ns = ...

-- q: how many were listed (market data from v0.19.1 on); added to a sample that lacks it.
local function insertSample(h, t, p, q)
  if q and q <= 0 then q = nil end
  for _, smp in ipairs(h) do
    if math.abs(smp[1] - t) < 1800 then                    -- already have a price for that half hour
      if q and not smp[3] then smp[3] = q end
      return false
    end
  end
  h[#h + 1] = q and { t, p, q } or { t, p }
  return true
end

-- Histories are sorted. Walk the two lists backwards together, so filling a
-- weekend's gaps doesn't rescan hundreds of old prices for each missing hour.
local function fillHourly(m, id, h, since)
  local a = m.all and m.all[id]
  local n = #h
  local changed = false
  if a and a[2] > 0 and (n == 0 or h[n][1] < m.allTs) then
    h[n + 1] = {m.allTs, a[1], a[2]}
    changed = true
  end
  if not ns.WideHistory or m.allTs - since <= 5400 then return changed end
  local w = ns.WideHistory(id)
  local j, nextTime = #h, math.huge
  for i = w and #w or 0, 1, -1 do
    local pt = w[i]
    local t = pt[1]
    if t <= since then break end
    while j > 0 and h[j][1] > t do nextTime = h[j][1]; j = j - 1 end
    if nextTime - t >= 1800 and (j == 0 or t - h[j][1] >= 1800) then
      h[#h + 1] = {t, pt[2], pt[3]}
      nextTime, changed = t, true
    end
  end
  return changed
end

-- Merge the market file's price history into the price history the rest of the addon uses.
function ns.LoadMarket()
  local m = GoldOracle_Market
  if type(m) ~= "table" or type(m.items) ~= "table" or not m.generated then return end
  ns.market = m
  local db = ns.db
  if db.marketGenerated == m.generated and db.hourlyGenerated == m.allTs then return end
  for id, entry in pairs(m.items) do
    if entry.f then db.prices[id] = db.prices[id] or {} end
  end
  local since = math.max(db.hourlyGenerated or 0, (m.allTs or 0) - 48 * 3600)
  for id, h in pairs(db.prices) do
    local f = m.items[id] and m.items[id].f
    local changed = m.allTs and fillHourly(m, id, h, since)
    if f then
      if f.min and f.ts and (f.qty or 0) > 0 then insertSample(h, f.ts, f.min, f.qty) end
      for _, pt in ipairs(f.hist or {}) do
        insertSample(h, pt[1], pt[2], pt[3])
      end
    end
    if f or changed then
      table.sort(h, function(a, b) return a[1] < b[1] end)
      ns.CompactPrices(h)
    end
  end
  db.hourlyGenerated = m.allTs
  db.marketGenerated = m.generated
  ns.marketFresh = true
  ns.ClearCache()
  local ageH = (ns.Now() - m.generated) / 3600
  ns.Print(string.format("Market data loaded (%s, %d items, %.0f h old).", m.factionHouse or "?", ns.CountKeys(m.items), ageH))
end

function ns.Buyout(id)
  local item = ns.market and ns.market.items and ns.market.items[id]
  return item and item.f and item.f.rs
end

-- Past prices from tools/history_import.py (Data by Umbral Market): merged into the
-- price history once per download.
function ns.LoadPastPrices()
  local pp = GoldOracle_PastPrices
  if type(pp) ~= "table" or type(pp.items) ~= "table" or not pp.generated or pp.generated == 0 then return end
  local db = ns.db
  if pp.untilT then db.pastUntil = math.max(db.pastUntil or 0, pp.untilT) end
  if db.pastGenerated == pp.generated then return end
  local added, items = 0, 0
  for id, pts in pairs(pp.items) do
    local h = db.prices[id] or {}
    db.prices[id] = h
    local n = 0
    for _, pt in ipairs(pts) do if insertSample(h, pt[1], pt[2]) then n = n + 1 end end
    if n > 0 then
      table.sort(h, function(a, b) return a[1] < b[1] end)
      ns.CompactPrices(h)
      added, items = added + n, items + 1
    end
  end
  db.pastGenerated = pp.generated
  ns.ClearCache()
  ns.Print(string.format("Past prices loaded: %d prices for %d items (Data by Umbral Market).", added, items))
end

function ns.CountKeys(t) local n = 0; for _ in pairs(t) do n = n + 1 end; return n end

-- Sell-through for one item. Returns nil without market data.
function ns.MarketInfo(id)
  local m = ns.market
  local e = m and m.items and m.items[id]
  if not e then return nil end
  local f, n = e.f or {}, e.n
  local perDay = f.s7 or (f.s24 and f.s24 > 0 and f.s24) or nil
  local info = {
    perDay = perDay, partial = f.s7 == nil, listed = f.qty, listings = f.n,
    min = f.min, market = f.mkt, neutralMin = n and n.min, neutralListed = n and n.qty,
    neutralPerDay = n and (n.s7 or n.s24), ageHours = (ns.Now() - (m.generated or 0)) / 3600,
  }
  if perDay and perDay > 0 and f.qty then info.daysSupply = f.qty / perDay end
  return info
end

-- Supply pressure as a forecast input: lots of stock vs sales pushes prices down.
function ns.SupplySignal(id)
  local mi = ns.MarketInfo(id)
  if not mi or not mi.daysSupply or mi.partial then return nil end
  local f = ns.market.items[id].f
  if f.stockRatio and f.salesRatio and mi.ageHours <= 6 then
    if f.stockRatio < 0.8 and f.salesRatio > 1.2 then
      return 0.035, "stock is falling and sales are speeding up"
    elseif f.stockRatio > 1.2 and f.salesRatio < 0.8 then
      return -0.035, "stock is building up and sales are slowing"
    end
  end
  if mi.daysSupply > 10 then return -0.04, string.format("%.0f days of stock listed at current sales", mi.daysSupply) end
  if mi.daysSupply > 5 then return -0.02, string.format("%.0f days of stock listed", mi.daysSupply) end
  if mi.daysSupply < 0.5 then return 0.04, "stock sells out within half a day" end
  if mi.daysSupply < 1 then return 0.02, "less than a day of stock listed" end
  return nil
end

function ns.SellLine(id)
  local mi = ns.MarketInfo(id)
  if not mi then return nil end
  local parts = {}
  if mi.perDay then
    parts[#parts + 1] = string.format("sells ~%s/day%s", ns.Short(mi.perDay), mi.partial and " (early data)" or "")
  end
  if mi.listed then parts[#parts + 1] = string.format("%s listed", ns.Short(mi.listed)) end
  if mi.daysSupply then parts[#parts + 1] = string.format("%.1f days of stock", mi.daysSupply) end
  if #parts == 0 then return nil end
  return table.concat(parts, ", ")
end

function ns.Short(x)
  if x >= 10000 then return string.format("%.0fk", x / 1000) end
  if x >= 1000 then return string.format("%.1fk", x / 1000) end
  if x >= 10 then return string.format("%.0f", x) end
  return string.format("%.1f", x)
end
