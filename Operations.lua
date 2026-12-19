-- GoldOracle: auction house operations.
-- Finds snipes, vendor snipes, arbitrage between your house and Blackwater, undercut
-- auctions of yours, and "reset" opportunities. Everything here only LOOKS at the
-- auction house. Buying and cancelling happen in OperationsUI.lua, one click per action.
local _, ns = ...

local floor, min, max, abs = math.floor, math.min, math.max, math.abs
local G = 10000
local FRESH = 15 * 60

ns.depth = {}         -- [itemID] = { t = time, rows = { { p = unit, q = qty, aid = id, mine = bool }, ... } }
ns.deals = {}         -- current snipe list
local dealsByKey, hasDeal = {}, {}

-- Settings (changed with /go set ... or the Sniper settings panel)
function ns.OpsOpts()
  local o = ns.db.opts
  if o.snipePct == nil then o.snipePct = 0.30 end           -- flag at 30%+ under normal price
  if o.minProfit == nil then o.minProfit = 1 * G end        -- per purchase
  if o.spendCap == nil then o.spendCap = 200 * G end        -- never suggest a buy above this
  if o.goldShare == nil then o.goldShare = 0 end            -- 0 = off; else max share of your gold per buy
  if o.arbPct == nil then o.arbPct = 0.25 end               -- Blackwater spread after cuts
  if o.undercut == nil then o.undercut = false end          -- false = match the lowest price
  if o.smartPass == nil then o.smartPass = false end        -- smart snipe pass
  if o.learn == nil then o.learn = false end                -- tune thresholds from your flips
  if o.dealSound == nil then o.dealSound = false end        -- sound on a new top deal
  if o.typoAlert == nil then o.typoAlert = true end         -- loud alert on typo listings
  return o
end

-- The spend cap actually used: fixed cap, or a share of your gold if that is lower.
function ns.SpendCap()
  local o = ns.OpsOpts()
  local cap = o.spendCap
  if o.goldShare and o.goldShare > 0 and GetMoney then
    cap = min(cap, floor(GetMoney() * o.goldShare))
  end
  return max(cap, 1)
end

-- Materials and consumables only for resale snipes (gear prices are too unreliable).
-- classID: 0 consumable, 5 reagent, 7 trade goods.
local RESALE_CLASSES = { [0] = true, [5] = true, [7] = true }
local classCache = {}
local function resaleOK(id)
  if ns.Items[id] then return true end
  local c = classCache[id]
  if c == nil then
    local getInstant = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local ok, _, _, _, _, _, classID = pcall(getInstant, id)
    c = ok and classID and RESALE_CLASSES[classID] or false
    classCache[id] = c
  end
  return c
end

local vendorCache = {}
function ns.VendorPrice(id)
  if ns.db.vendor[id] then return ns.db.vendor[id] end
  if vendorCache[id] ~= nil then return vendorCache[id] or nil end
  local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  local ok, name, _, _, _, _, _, _, _, _, _, sell = pcall(getInfo, id)
  if ok and name then vendorCache[id] = (sell and sell > 0) and sell or false end
  return vendorCache[id] or nil
end

local function median(list)
  if #list == 0 then return nil end
  table.sort(list)
  local m = floor((#list + 1) / 2)
  if #list % 2 == 1 then return list[m] end
  return (list[m] + list[m + 1]) / 2
end

-- "Normal price": median of the last 14 days of market data, else of your own scans
-- over 7 days, else the current market value. Capped at the Black Market ceiling.
function ns.RefValue(id)
  local ref, src
  local e = ns.market and ns.market.items and ns.market.items[id]
  if e and e.f and e.f.sp then
    ref, src = e.f.sp, "7-day median sale price"
  elseif e and e.f then
    local pts = {}
    for _, pt in ipairs(e.f.hist or {}) do pts[#pts + 1] = pt[2] end
    if #pts >= 4 then ref, src = median(pts), "14-day market median"
    elseif e.f.mkt then ref, src = e.f.mkt, "market value" end
  end
  if not ref then
    local h = ns.db.prices[id]
    if h then
      local now, pts = ns.Now(), {}
      for _, smp in ipairs(h) do if now - smp[1] < 7 * 86400 then pts[#pts + 1] = smp[2] end end
      if #pts >= 3 then ref, src = median(pts), "7-day median of your scans" end
    end
  end
  local cap = ns.Ceiling(id)
  if ref and cap then
    local capNow = ns.db.opts.bartering and floor(cap * 0.9) or cap
    if ref > capNow then ref, src = capNow, "Black Market price" end
  end
  return ref, src
end

-- Snipes ------------------------------------------------------------------------------
-- Listings are collected per item during a scan (the cheapest few per item), then each
-- item is judged with its whole price ladder: what you'd really resell at, whether the
-- market is falling, what your past flips say, and whether a listing is a typo.
local BUF_ROWS = 8
local buf, bufNames = {}, {}
local refCache = {}

function ns.OperationsBeginScan(label)
  ns.scanLabel = label
  ns.scanStarted = GetTime and GetTime() or 0
end

local function addDeal(d)
  hasDeal[d.id] = true
  dealsByKey[d.id .. ":" .. d.kind] = d
end

-- Called for every listing that isn't yours.
function ns.OperationsOnListing(id, unit, qty, name)
  if not id or not unit or unit <= 0 then return end
  local rows = buf[id]
  if not rows then rows = {}; buf[id] = rows end
  if name and name ~= "" then bufNames[id] = name end     -- a full scan can give "" before it loads
  -- keep the BUF_ROWS cheapest, sorted
  local n = #rows
  if n >= BUF_ROWS and unit >= rows[n].p then return end
  local pos = n + 1
  for i = 1, n do if unit < rows[i].p then pos = i; break end end
  table.insert(rows, pos, { p = unit, q = qty or 1 })
  if #rows > BUF_ROWS then rows[#rows] = nil end
end

-- Your past flips per item (from the ledger): profit and cost of what you bought to resell.
function ns.FlipStats()
  return ns.Cached("flips", 60, function()
    local out = {}
    local from = ns.Now() - 60 * 86400
    for _, e in ipairs(ns.db.ledger.events) do
      if e.type == "sold" and e.name and e.strat == "flipped" and e.t >= from and (e.char or ""):gsub(" %(.*%)$", "") == ns.CharKey() then
        local s = out[e.name] or { net = 0, cost = 0, n = 0 }
        s.net = s.net + e.net; s.cost = s.cost + (e.cost or 0); s.n = s.n + 1
        if e.held then
          s.seconds = (s.seconds or 0) + e.held * e.qty
          s.units = (s.units or 0) + e.qty
        end
        out[e.name] = s
      end
    end
    return out
  end)
end

-- Threshold for one item, adjusted by what your flips of it earned.
function ns.SnipeThreshold(id, name)
  local o = ns.OpsOpts()
  local pct, note = o.snipePct, nil
  if o.learn then
    local s = ns.FlipStats()[name or ns.ItemName(id) or ""]
    if s and s.n >= 3 and s.cost > 0 then
      local r = (s.net - s.cost) / s.cost
      if r < 0 then pct, note = min(0.6, pct + 0.10), string.format("stricter: your flips lost %s", ns.Money(s.cost - s.net))
      elseif r > 0.3 then pct, note = max(0.15, pct - 0.05), string.format("looser: your flips made %.0f%%", r * 100) end
    end
  end
  return pct, note
end

local function depositPerUnit(id)
  local v = ns.VendorPrice(id) or 0
  return v * 0.3          -- rough 24h deposit; tiny for most materials
end

local function smartNote(id, gotDeal)
  local st = ns.db.snipeStats
  if not st then return end
  local s = st[id] or { passes = 0, deals = 0 }
  if gotDeal then s.deals = s.deals + 1; s.last = ns.Now() end
  st[id] = s
end

-- Evaluate one item as soon as its search results are in (a snipe pass shows deals while it
-- runs, not only at the end).
local refreshPending = false
function ns.OperationsItemDone(id)
  local rows = buf[id]
  if not rows then ns.DropDeal(id); return end
  buf[id] = nil
  local got = (#rows > 0) and ns.EvaluateDeal(id, rows) or false
  if ns.scanLabel == "Snipe pass" and ns.SmartNote then ns.SmartNote(id, got) end
  if got and not refreshPending and C_Timer then
    refreshPending = true
    C_Timer.After(0.3, function()
      refreshPending = false
      if ns.SortDeals then ns.SortDeals(true) end
    end)
  end
end

function ns.MarketRisk(id, ref, unit, wall, perDay)
  local reset = ns.Buyout(id)
  if reset and ns.Now() - reset.t < 2 * 86400 then return "Recent buy-out. The higher price may not hold." end
  if perDay and perDay > 0 and wall >= 3 * perDay then return "Price wall: at least three days of supply ahead." end
  local mi = ns.MarketInfo(id)
  if mi and mi.ageHours > 6 then return "Market reference is over six hours old." end
  if mi and mi.listed and perDay and mi.listed < perDay * 0.1 and ref > unit * 1.5 then
    return "Thin supply. Check for temporary scarcity."
  end
  if mi and mi.market and ref > mi.market * 1.6 then return "Reference far above the current market." end
end

local function evaluate(id, rows)
  ns.DropDeal(id)
  local o = ns.OpsOpts()
  local name = bufNames[id] or ns.ItemName(id) or ("item " .. id)
  local cap = ns.SpendCap()
  local now = ns.Now()

  -- Vendor snipes: guaranteed profit
  local vendor = ns.VendorPrice(id)
  if vendor then
    local q, cost, maxU = 0, 0, 0
    for _, r in ipairs(rows) do
      if r.p < vendor * 0.97 and cost + r.p * r.q <= cap then q = q + r.q; cost = cost + r.p * r.q; maxU = r.p end
    end
    local profit = vendor * q - cost
    if q > 0 and profit >= 1000 then
      addDeal({ id = id, name = name, kind = "vendor", maxUnit = maxU, qty = q, cost = cost, profit = profit,
        roi = profit / cost, days = 0, t = now, why = "a vendor pays " .. ns.Money(vendor) })
      return true
    end
  end

  -- Disenchant snipes (module)
  if ns.ModuleOn("disenchant") and ns.DisenchantEV and rows[1].q == 1 then
    local ev, gives = ns.DisenchantEV(id)
    local u = rows[1].p
    if ev and u < ev * 0.85 and ev - u >= max(5000, o.minProfit / 2) and u <= cap then
      addDeal({ id = id, name = name, kind = "disenchant", maxUnit = u, qty = 1, cost = u, profit = ev - u,
        roi = (ev - u) / u, days = 0, t = now, why = string.format("disenchants into ~%s (%s)", ns.Money(ev), gives) })
      return true
    end
  end

  if not resaleOK(id) then return false end
  local ref, refSrc = ns.RefValue(id)
  if not ref then return false end
  local notes = {}
  local baseRef = ref
  -- A falling forecast lowers what we expect to resell at
  local f = ns.Predict(id, 7)
  if f.pct <= -0.04 then
    ref = ref * (1 + f.pct)
    notes[#notes + 1] = string.format("forecast %+.0f%%", f.pct * 100)
  end
  local pct, learnNote = ns.SnipeThreshold(id, name)
  if learnNote then notes[#notes + 1] = learnNote end
  local limit = ref * (1 - pct)
  if rows[1].p > limit then return false end

  -- Which listings are the cheap ones, and what's the next price up (your resale price)
  local q, cost, maxU, nextUp = 0, 0, 0, nil
  for _, r in ipairs(rows) do
    if r.p <= limit then
      if cost + r.p * r.q <= cap then q = q + r.q; cost = cost + r.p * r.q; maxU = r.p
      else
        local afford = floor((cap - cost) / r.p)
        if afford > 0 then q = q + afford; cost = cost + afford * r.p; maxU = r.p end
        break
      end
    elseif not nextUp then nextUp = r.p end
  end
  if q == 0 then return false end
  -- No listing above the cheap ones (all the cheapest few are under the line): that's just
  -- today's price, and the "normal" price is out of date. Not a deal.
  if not nextUp and #rows >= 3 then return false end
  local relist = nextUp and min(nextUp - (o.undercut and 1 or 0), ref) or ref
  if relist <= maxU then return false end

  -- Falling market: most of the cheapest five listings are well under normal
  local crash = false
  if #rows >= 5 and rows[5].p < ref * (1 - pct / 2) then
    crash = true
    notes[#notes + 1] = "prices are falling across the board"
  end

  -- How fast you can resell, and don't buy more than ~3 days of sales
  local mi = ns.MarketInfo and ns.MarketInfo(id)
  local perDay = mi and not mi.partial and mi.perDay or nil
  if perDay and perDay < 1 then return false end
  if perDay then
    local maxQ = max(1, floor(perDay * 3))
    if q > maxQ then                     -- only the cheapest maxQ, priced listing by listing
      local left, c2, top = maxQ, 0, 0
      for _, r in ipairs(rows) do
        if left <= 0 or r.p > limit then break end
        local take = min(left, r.q)
        c2, left, top = c2 + take * r.p, left - take, r.p
      end
      cost, q, maxU = c2, maxQ, top
    end
  end
  -- Reprice against the first unit still on sale after both caps.
  local left, wall = q, 0
  for _, r in ipairs(rows) do
    if left < r.q then
      relist = min(relist, r.p - (o.undercut and 1 or 0))
      wall = r.q - left
      break
    end
    left = left - r.q
  end
  if relist <= maxU then return false end
  local rate, sold, attempts = ns.MySellThrough(name)
  local share = 0.5
  if rate and attempts >= 5 then
    share = min(share, max(0.05, rate))
    notes[#notes + 1] = string.format("Your sales: %d of %d units in 30 days", sold, attempts)
  end
  local days = perDay and q / (perDay * share) or nil
  local warning = ns.MarketRisk(id, ref, rows[1].p, wall, perDay)


  local kind = ns.atNeutral and "blackwater" or "resale"
  local deposit = depositPerUnit(id) * q
  local profit = q * relist * 0.95 - cost - deposit
  if profit < o.minProfit then return false end

  local typo = baseRef >= 5000 and rows[1].p <= baseRef / 8
  local why = string.format("%.0f%% under %s (%s); resell at %s", (1 - rows[1].p / ref) * 100,
    ns.Money(ref), refSrc or "normal price", ns.Money(relist))
  if kind == "blackwater" then why = why .. " on your faction house (mail ~1h)" end
  addDeal({ id = id, name = name, kind = kind, maxUnit = maxU, qty = q, cost = cost, profit = profit,
    relist = relist, roi = profit / max(cost, 1), days = days, t = now, typo = typo, crash = crash, warning = warning, wall = wall,
    why = why, notes = notes, ladder = rows })
  return true
end

-- Rank: typos first, then return on gold spent weighted by how fast it resells.
local function score(d)
  if d.typo and not d.warning then return 1e9 + d.profit end
  local speed = d.days and 1 / (1 + d.days) or 0.5
  if d.kind == "vendor" then speed = 1 end
  local s = (d.roi or 0) * speed
  if d.warning then s = s * 0.15 end
  if d.crash then s = s * 0.25 end
  return s
end

ns.EvaluateDeal = function(id, rows) return evaluate(id, rows) end
ns.SmartNote = function(id, got) smartNote(id, got) end

-- Sort the deals and update the window; live = during a scan (no chat summary yet, but a
-- sound for a new best deal so you can buy it right away).
function ns.SortDeals(live)
  local list, now = {}, ns.Now()
  for key, d in pairs(dealsByKey) do
    if now - d.t < 3600 then list[#list + 1] = d else dealsByKey[key] = nil end
  end
  for _, d in ipairs(list) do d.score = score(d) end
  table.sort(list, function(a, b) return a.score > b.score end)
  ns.deals = list
  if live then
    local o = ns.OpsOpts()
    local top = list[1] and (list[1].id .. ":" .. list[1].kind) or nil
    if top and top ~= ns.liveTop then
      ns.liveTop = top
      if o.dealSound and PlaySound then pcall(PlaySound, (SOUNDKIT and SOUNDKIT.AUCTION_WINDOW_OPEN) or 5274) end
    end
    if ns.RefreshOperationsUI then ns.RefreshOperationsUI() end
  end
  return list
end

function ns.OperationsEndScan()
  local o = ns.OpsOpts()
  local nItems = 0
  for _ in pairs(buf) do nItems = nItems + 1 end
  ns.lastPass = { t = ns.Now(), label = ns.scanLabel, items = nItems,
    secs = (GetTime and ns.scanStarted) and (GetTime() - ns.scanStarted) or nil }
  for id, rows in pairs(buf) do
    local got = (#rows > 0) and evaluate(id, rows) or false
    if ns.scanLabel == "Snipe pass" then smartNote(id, got) end
  end
  buf, bufNames = {}, {}
  local list, now = {}, ns.Now()
  for key, d in pairs(dealsByKey) do
    if now - d.t < 3600 then list[#list + 1] = d else dealsByKey[key] = nil end
  end
  for _, d in ipairs(list) do d.score = score(d) end
  table.sort(list, function(a, b) return a.score > b.score end)
  ns.deals = list

  -- Announce only when the top deal changes. Typos get the loud alert if switched on.
  local top = list[1] and (list[1].id .. ":" .. list[1].kind .. ":" .. floor(list[1].profit / 100)) or nil
  if top and top ~= ns.lastTopDeal then
    local d = list[1]
    if d.warning then
      ns.Print((d.name or tostring(d.id)) .. " - " .. d.warning)
    elseif d.typo and o.typoAlert then
      if PlaySound then pcall(PlaySound, (SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959) end
      ns.Alert(string.format("TYPO LISTING: %s at %s (normal %s). Page Up / Buy top deal.", d.name or d.id,
        ns.Money(d.maxUnit), ns.Money(d.relist or 0)))
    else
      if o.dealSound and PlaySound then pcall(PlaySound, (SOUNDKIT and SOUNDKIT.AUCTION_WINDOW_OPEN) or 5274) end
      ns.Print(string.format("%d deal(s) found (%s). Best: %s, about %s profit (%.0f%% return). /go operations",
        #list, ns.scanLabel or "browsing", d.name or d.id, ns.Money(d.profit), (d.roi or 0) * 100))
    end
  end
  ns.lastTopDeal = top
  if ns.scanLabel and ns.CheckTradeAlerts then ns.CheckTradeAlerts() end
  if ns.RefreshToday then ns.RefreshToday() end
  ns.scanLabel = nil
  if ns.RefreshOperationsUI then ns.RefreshOperationsUI() end
end

function ns.ClearDeals() dealsByKey, hasDeal = {}, {}; ns.deals = {} end

function ns.DropDeal(id)
  if not hasDeal[id] then return end
  hasDeal[id] = nil
  for key, d in pairs(dealsByKey) do if d.id == id then dealsByKey[key] = nil end end
  local keep = {}
  for _, d in ipairs(ns.deals) do if d.id ~= id then keep[#keep + 1] = d end end
  ns.deals = keep
end

function ns.DropDealKind(kind)
  for key, d in pairs(dealsByKey) do if d.kind == kind then dealsByKey[key] = nil end end
  local keep = {}
  for _, d in ipairs(ns.deals) do if d.kind ~= kind then keep[#keep + 1] = d end end
  ns.deals = keep
end

-- Search results feed both the depth view and the sniper.
function ns.RecordDepth(id, rows)
  table.sort(rows, function(a, b) return a.p < b.p end)
  ns.depth[id] = { t = ns.Now(), rows = rows }
end

function ns.LowestOther(id)
  local d = ns.depth[id]
  if d and ns.Now() - d.t < FRESH then
    for _, r in ipairs(d.rows) do if not r.mine then return r.p, "live" end end
    return nil, "live"
  end
  local p, t = ns.CurrentPrice(id)
  if p and t and ns.Now() - t < 2 * 3600 then return p, "recent" end
  return nil
end

-- Arbitrage: your faction house vs Blackwater, after cuts --------------------------------
-- Buying has no cut. Selling costs 5% on your house and 15% on Blackwater (plus a bigger deposit).
function ns.Arbitrage()
  local o, out = ns.OpsOpts(), {}
  local m = ns.market
  if not m or not m.items then return out end
  for id, e in pairs(m.items) do
    local f, n = e.f, e.n
    if f and n and f.min and n.min and (f.qty or 0) > 0 and (n.qty or 0) > 0 then
      local sellF = (f.mkt or f.min) * 0.95
      local sellN = (n.mkt or n.min) * 0.85
      local fPer = f.s7 or f.s24 or 0
      local nPer = n.s7 or n.s24 or 0
      if n.min > 0 and sellF / n.min - 1 >= o.arbPct and fPer >= 2 then
        out[#out + 1] = { id = id, dir = "Blackwater -> your house", buy = n.min, sell = sellF,
          pct = sellF / n.min - 1, avail = n.qty, perDay = fPer, maxUnit = n.min }
      end
      if f.min > 0 and sellN / f.min - 1 >= o.arbPct and nPer >= 2 then
        out[#out + 1] = { id = id, dir = "your house -> Blackwater", buy = f.min, sell = sellN,
          pct = sellN / f.min - 1, avail = f.qty, perDay = nPer, maxUnit = f.min }
      end
    end
  end
  table.sort(out, function(a, b) return a.pct > b.pct end)
  return out
end

-- Resets: thin markets where buying the cheap listings and relisting at the normal price pays.
function ns.Resets()
  local out = {}
  for id, d in pairs(ns.depth) do
    if ns.Now() - d.t < 3600 and resaleOK(id) then
      local ref = ns.RefValue(id)
      local mi = ns.MarketInfo and ns.MarketInfo(id)
      if ref and mi and mi.perDay and not mi.partial and mi.perDay > 0 then
        local units, cost = 0, 0
        for _, r in ipairs(d.rows) do
          if not r.mine and r.p < ref * 0.85 then units = units + r.q; cost = cost + r.p * r.q end
        end
        if units > 0 then
          local resale = ref
          for _, r in ipairs(d.rows) do
            if not r.mine and r.p >= ref * 0.85 then resale = min(resale, r.p) end
          end
          local revenue = units * resale * 0.95
          local days = units / (mi.perDay * 0.5)      -- assume you win half the sales
          local profit = revenue - cost
          if profit >= 5 * G and days <= 4 and cost <= ns.SpendCap() then
            out[#out + 1] = { id = id, units = units, cost = cost, profit = profit, days = days,
              relist = resale, maxUnit = math.ceil(ref * 0.85) - 1 }
          end
        end
      end
    end
  end
  table.sort(out, function(a, b) return a.profit > b.profit end)
  return out
end

-- Your auctions: which ones are undercut ---------------------------------------------
ns.owned = {}
function ns.QueryOwned()
  if not ns.ahOpen or not C_AuctionHouse.QueryOwnedAuctions then return end
  pcall(C_AuctionHouse.QueryOwnedAuctions, {})
end

function ns.OnOwnedUpdated()
  local list = {}
  local n = C_AuctionHouse.GetNumOwnedAuctions and C_AuctionHouse.GetNumOwnedAuctions() or 0
  for i = 1, n do
    local a = C_AuctionHouse.GetOwnedAuctionInfo(i)
    if a and a.auctionID and a.itemKey and a.status == 0 then   -- 0 = active, 1 = sold
      local q = a.quantity or 1
      local unit = a.buyoutAmount and (a.buyoutAmount / q) or nil
      list[#list + 1] = { aid = a.auctionID, id = a.itemKey.itemID, qty = q, unit = unit,
        left = a.timeLeftSeconds, link = a.itemLink }
    end
  end
  ns.owned = list
  if ns.RefreshOperationsUI then ns.RefreshOperationsUI() end
end

function ns.Undercuts()
  local out = {}
  for _, a in ipairs(ns.owned) do
    local low, how = ns.LowestOther(a.id)
    if a.unit and low and low < a.unit then
      local advice = ns.PostAdvice(a.id)
      out[#out + 1] = { aid = a.aid, id = a.id, qty = a.qty, mine = a.unit, low = low, how = how,
        repost = advice and advice.price }
    end
  end
  table.sort(out, function(x, y) return (x.mine - x.low) * x.qty > (y.mine - y.low) * y.qty end)
  return out
end

-- Posting advice ------------------------------------------------------------------------
function ns.PostAdvice(id)
  local o = ns.OpsOpts()
  local low = ns.LowestOther(id)
  local ref = ns.RefValue(id)
  local vendor = ns.VendorPrice(id)
  local mi = ns.MarketInfo and ns.MarketInfo(id)
  local a = { notes = {} }
  if low then
    if ref and low < ref * 0.8 then
      a.price = floor(ref * 0.95)
      a.notes[#a.notes + 1] = string.format("lowest is %.0f%% under normal: someone is dumping, wait or post at %s",
        (1 - low / ref) * 100, ns.Money(a.price))
      a.hold = true
    else
      a.price = o.undercut and max(1, low - 1) or low
      a.notes[#a.notes + 1] = o.undercut and "1c under the lowest" or "match the lowest (newest listing sells first)"
    end
  elseif ref then
    a.price = floor(ref)
    a.notes[#a.notes + 1] = "no live price: using the normal price"
  else
    return nil
  end
  if vendor and a.price * 0.95 <= vendor * 1.05 then
    a.vendor = true
    a.notes[#a.notes + 1] = "a vendor pays " .. ns.Money(vendor) .. ": just vendor it"
  end
  if mi and mi.daysSupply and not mi.partial then
    a.duration = (mi.daysSupply < 1 and "12h") or (mi.daysSupply < 3 and "24h") or "48h"
  end
  if mi and mi.neutralMin and a.price and mi.neutralMin * 0.85 > a.price * 0.95 * 1.1 then
    a.notes[#a.notes + 1] = string.format("Blackwater pays more after its 15%% cut (%s)", ns.Money(mi.neutralMin))
  end
  local e = ns.market and ns.market.items and ns.market.items[id]
  if e and e.f and e.f.best and #e.f.best > 0 then
    local times = {}
    for _, ts in ipairs(e.f.best) do times[#times + 1] = date("%a %H:00", ts) end
    a.notes[#a.notes + 1] = "sells most around " .. table.concat(times, ", ")
  end
  return a
end

-- What in your bags is worth selling, and how.
function ns.BagSellList()
  local counts = {}
  if not C_Container then return {} end
  for bag = 0, 4 do
    for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
      local info = C_Container.GetContainerItemInfo(bag, slot)
      if info and info.itemID and not info.isBound then
        counts[info.itemID] = (counts[info.itemID] or 0) + (info.stackCount or 1)
      end
    end
  end
  local out = {}
  for id, n in pairs(counts) do
    local a = ns.PostAdvice(id)
    if a and a.price then
      local each = a.vendor and ns.VendorPrice(id) or a.price * 0.95
      out[#out + 1] = { id = id, count = n, advice = a, total = each * n }
    end
  end
  table.sort(out, function(x, y) return x.total > y.total end)
  return out
end
