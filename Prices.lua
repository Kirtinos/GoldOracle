-- GoldOracle: records auction prices for watched items.
-- Uses only searches (not protected actions). Never posts, buys or cancels.
local _, ns = ...

local MAX_SAMPLES = 600
local KEEP_DETAIL = 14 * 86400   -- older than this: one price per day is kept

-- Keep a long history without letting it grow: prices older than two weeks are
-- thinned to the day's lowest, then the oldest go past MAX_SAMPLES.
-- h must be sorted oldest first.
function ns.CompactPrices(h, now)
  now = now or ns.Now()
  local cut = now - KEEP_DETAIL
  if #h > 0 and h[1][1] < cut then
    local out, day = {}, {}
    for _, smp in ipairs(h) do
      if smp[1] < cut then
        local d = math.floor(smp[1] / 86400)
        local e = day[d]
        if not e then e = { math.min(d * 86400 + 43200, cut - 1), smp[2], smp[3], smp[4] }; day[d] = e; out[#out + 1] = e
        else
          if smp[2] < e[2] then e[2] = smp[2]; if smp[4] then e[4] = smp[4] end end
          if smp[3] and (not e[3] or smp[3] > e[3]) then e[3] = smp[3] end
        end
      else
        out[#out + 1] = smp
      end
    end
    table.sort(out, function(x, y) return x[1] < y[1] end)
    for i = #h, 1, -1 do h[i] = nil end
    for i, v in ipairs(out) do h[i] = v end
  end
  while #h > MAX_SAMPLES do table.remove(h, 1) end
end
local MIN_GAP = 600            -- keep at most one sample per item every 10 minutes
local FULLSCAN_COOLDOWN = 15 * 60

-- qty: how many were listed when the price was read (for the chart's volume bars)
-- Only distrust ambiguous replicate readings. A direct search or the next
-- house snapshot can still establish a genuine jump in either direction.
local function suspectScan(id, price, now)
  local m = ns.market
  local quote = m and m.all and m.all[id]
  if not quote or not m.allTs or math.abs(now - m.allTs) > 3600 then return false end
  local ref = quote[1]
  return ref and ref > 0 and (price > ref * 3 or price * 3 < ref)
end

function ns.RecordPrice(id, unitPrice, name, qty, fullScan)
  if not id or not unitPrice or unitPrice <= 0 then return end
  if ns.ForgetPrediction then ns.ForgetPrediction(id) end
  local db = ns.db
  -- Prices seen at Blackwater are kept apart so they don't mix with your faction house's.
  if ns.atNeutral then
    db.nprices[id] = { ns.Now(), unitPrice }
    if name and not ns.Items[id] then db.names[id] = name end
    return
  end
  if name and not ns.Items[id] then db.names[id] = name end
  if fullScan and suspectScan(id, unitPrice, ns.Now()) then return end
  local h = db.prices[id]
  if not h then h = {}; db.prices[id] = h end
  local now = ns.Now()
  if ns.CheckAlerts then ns.CheckAlerts(id, unitPrice) end
  local last = h[#h]
  if last and now - last[1] < MIN_GAP then
    last[2] = math.min(last[2], unitPrice)   -- same window: keep the cheapest seen
    if qty and (not last[3] or qty > last[3]) then last[3] = qty end
  else
    h[#h + 1] = { now, unitPrice, qty }
    if #h > MAX_SAMPLES then ns.CompactPrices(h, now) end
  end
end

-- Commodity (stackable) search results: first row is the cheapest unit price.
-- All rows also go to the sniper and the depth view (used for undercuts and resets).
function ns.OnCommodityResults(itemID)
  if not itemID or not C_AuctionHouse.GetNumCommoditySearchResults then return end
  local n = C_AuctionHouse.GetNumCommoditySearchResults(itemID)
  local rows, cheapest, listed = {}, nil, 0
  for i = 1, n do
    local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, i)
    if r and r.unitPrice then
      local mine = r.containsOwnerItem or r.containsAccountItem
      rows[#rows + 1] = { p = r.unitPrice, q = r.quantity or 1, aid = r.auctionID, mine = mine }
      if not mine and (not cheapest or r.unitPrice < cheapest) then cheapest = r.unitPrice end
      listed = listed + (r.quantity or 1)
      if not mine and ns.OperationsOnListing then ns.OperationsOnListing(itemID, r.unitPrice, r.quantity or 1) end
    end
  end
  if cheapest then ns.RecordPrice(itemID, cheapest, nil, listed) end
  if ns.RecordDepth then ns.RecordDepth(itemID, rows) end
  if ns.OnBuyResults then ns.OnBuyResults(itemID, true) end
  if ns.scanning and ns.OperationsItemDone then ns.OperationsItemDone(itemID) end    -- show its deal now
  if not ns.scanning and ns.OperationsEndScan then ns.OperationsEndScan() end
end

-- Non-stackable item results (gear, recipes): cheapest buyout.
function ns.OnItemResults(itemKey)
  if not itemKey or not C_AuctionHouse.GetNumItemSearchResults then return end
  local n = C_AuctionHouse.GetNumItemSearchResults(itemKey)
  local best, rows, listed = nil, {}, 0
  for i = 1, n do
    local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, i)
    if r and r.buyoutAmount then
      local mine = r.containsOwnerItem or r.containsAccountItem
      local q = r.quantity or 1
      -- For items that aren't commodities the game groups identical auctions into one row:
      -- quantity is how many there are, buyoutAmount is the price of ONE, and a purchase
      -- buys one. (Dividing by the quantity showed 2 x 62s 95c as "31s each".)
      rows[#rows + 1] = { p = r.buyoutAmount, q = q, aid = r.auctionID, mine = mine, total = r.buyoutAmount, each = true }
      listed = listed + q
      if not mine and (not best or r.buyoutAmount < best) then best = r.buyoutAmount end
      if not mine and ns.OperationsOnListing then ns.OperationsOnListing(itemKey.itemID, r.buyoutAmount, q) end
    end
  end
  if best then ns.RecordPrice(itemKey.itemID, best, nil, listed) end
  if ns.RecordDepth then ns.RecordDepth(itemKey.itemID, rows) end
  if ns.OnBuyResults then ns.OnBuyResults(itemKey.itemID, false) end
  if ns.scanning and ns.OperationsItemDone then ns.OperationsItemDone(itemKey.itemID) end
  if not ns.scanning and ns.OperationsEndScan then ns.OperationsEndScan() end
end

-- Full scan results (ReplicateItems). Read in chunks over several frames so the game
-- never freezes, with a progress bar. Records every item, cheapest per-unit buyout.
-- The game fires REPLICATE_ITEM_LIST_UPDATE again whenever item details finish loading,
-- and reading the list makes it load item details. So the list is read once per scan you
-- start (ns.fullPending) and every other firing is ignored.
local CHUNK = 3000
local replicating = false
function ns.OnReplicateList()
  if replicating or not ns.fullPending then return end
  local n = C_AuctionHouse.GetNumReplicateItems and C_AuctionHouse.GetNumReplicateItems() or 0
  if n == 0 then return end
  replicating, ns.fullPending = true, nil
  local best, names, qty = {}, {}, {}
  if ns.OperationsBeginScan then ns.OperationsBeginScan("full scan") end
  local me = UnitName and UnitName("player")
  if ns.ProgressTotal then
    if not ns.ProgressActive() then ns.ProgressStart("Reading full scan", n) else ns.ProgressTotal(n, "Reading full scan") end
  end
  local i = 0
  -- Is the full scan's buyout the price of one item, or of the whole listing? It differs
  -- between game versions (on Forever it's the price of one: 87c Anti-Venom was read as
  -- 87c for 100, i.e. under 1c each). The first few thousand listings are held back and
  -- compared with prices you searched recently; then the right reading is used for all.
  local mode = ns.db.replicateMode          -- "each" or "total", remembered from the last scan
  local held, votes = {}, { each = 0, total = 0 }
  local function take(itemID, name, count, buyout, owner)
    local unit = (mode == "total") and (buyout / count) or buyout
    qty[itemID] = (qty[itemID] or 0) + count
    if owner ~= me and ns.OperationsOnListing then ns.OperationsOnListing(itemID, unit, count, name) end
    if not best[itemID] or unit < best[itemID] then best[itemID] = unit; names[itemID] = name end
  end
  local function decide()
    if votes.each + votes.total > 0 then mode = (votes.total > votes.each) and "total" or "each" end
    mode = mode or "each"
    ns.db.replicateMode = mode
    for _, h in ipairs(held) do take(h[1], h[2], h[3], h[4], h[5]) end
    held = nil
  end
  local function finish()
    if held then decide() end
    local c = 0
    for id, p in pairs(best) do
      if ns.db.watch[id] or ns.Items[id] or ns.FallbackPrice[id] or ns.db.opts.recordAll then ns.RecordPrice(id, p, names[id], qty[id], true) end
      if names[id] and not ns.Items[id] then ns.db.names[id] = names[id] end
      c = c + 1
    end
    replicating = false
    ns.Print(string.format("Full scan read %d listings of %d items.", n, c))
    if ns.OperationsEndScan then ns.OperationsEndScan() end
    if ns.ProgressDone then ns.ProgressDone(string.format("Full scan done: %d items, %d deal(s)", c, #(ns.deals or {}))) end
    if ns.RefreshUI then ns.RefreshUI() end
    ns.BuildNameIndex()
  end
  local function step()
    if not replicating then return end
    if not ns.ahOpen then
      replicating = false
      if ns.ProgressDone then ns.ProgressDone("Stopped: auction house closed") end
      return
    end
    -- read for about 6 ms per frame (fixed count when the timer isn't there)
    local clock = debugprofilestop
    local t0 = clock and clock()
    local last = math.min(n - 1, i + (clock and 20000 or CHUNK) - 1)
    for k = i, last do
      if clock and (k - i) % 250 == 249 and clock() - t0 > 6 then last = k - 1; break end
      local name, _, count, _, _, _, _, _, _, buyout, _, _, _, owner, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(k)
      if itemID and buyout and buyout > 0 and count and count > 0 then
        if held then
          held[#held + 1] = { itemID, name, count, buyout, owner }
          if count > 1 then                  -- which reading matches what you saw when searching?
            local cur, t = ns.CurrentPrice(itemID)
            if cur and cur > 0 and t and ns.Now() - t < 2 * 86400 then
              local de = math.abs(math.log(buyout / cur))
              local dt = math.abs(math.log(buyout / count / cur))
              if de < dt then votes.each = votes.each + 1 elseif dt < de then votes.total = votes.total + 1 end
            end
          end
          if #held >= 4000 then decide() end
        else
          take(itemID, name, count, buyout, owner)
        end
      end
    end
    i = last + 1
    if ns.ProgressUpdate then ns.ProgressUpdate(i) end
    if i >= n then finish() else C_Timer.After(0, step) end
  end
  step()
end

function ns.CancelReplicate() replicating = false; ns.fullPending = nil end

-- Watchlist scan: one search per watched item, paced by the game's throttle.
local queue, ticker = {}, nil

local function sendNext()
  if #queue == 0 then
    if ticker then ticker:Cancel(); ticker = nil end
    ns.scanning = false
    if ns.OperationsEndScan then ns.OperationsEndScan() end
    local label = ns.scanLabel or "Price check"
    ns.Print(label .. " finished. Rankings and deals now use these prices.")
    if ns.ProgressDone then
      ns.ProgressDone(string.format("%s done: %d item(s), %d deal(s)", label, ns.scanTotal or 0, #(ns.deals or {})))
    end
    if ns.RefreshUI then ns.RefreshUI() end
    -- grading and logging the forecasts touches every item: a moment later, not in the same frame
    if ns.GradePredictions then C_Timer.After(0.2, function() ns.GradePredictions(); ns.LogPredictions() end) end
    if ns.RefreshFarmUI then ns.RefreshFarmUI() end
    if ns.RefreshPlanner then ns.RefreshPlanner() end
    return
  end
  if not ns.ahOpen then queue = {}; if ns.ProgressDone then ns.ProgressDone("Stopped: auction house closed") end; return end
  if C_AuctionHouse.IsThrottledMessageSystemReady then
    if not C_AuctionHouse.IsThrottledMessageSystemReady() then return end
  elseif GetTime and ns.lastSearch and GetTime() - ns.lastSearch < 0.7 then
    return                                    -- no readiness signal: keep the old safe pace
  end
  ns.lastSearch = GetTime and GetTime() or 0
  local id = table.remove(queue, 1)
  if ns.scanLabel == "Snipe pass" then
    local s = ns.db.snipeStats[id] or { passes = 0, deals = 0 }
    s.passes = s.passes + 1
    ns.db.snipeStats[id] = s
  end
  local key = C_AuctionHouse.MakeItemKey(id)
  local sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
  local ok, err = pcall(C_AuctionHouse.SendSearchQuery, key, sorts, true)
  if not ok then ns.Print("Search refused for item " .. id .. ": " .. tostring(err)) end
  if ns.ProgressUpdate then
    local done = (ns.scanTotal or 0) - #queue
    ns.ProgressUpdate(done, (ns.deals and #ns.deals > 0) and (#ns.deals .. " deal(s)") or nil,
      (ns.scanLabel or "Scanning") .. ": " .. (ns.ItemName(id) or ("item " .. id)))
  end
end

-- One pass over a list of items. Started by you; it stops when the list is done
-- or the auction house closes. It never restarts on its own.
function ns.ScanIDs(ids, label)
  if not ns.ahOpen then ns.Print("Open the auction house first."); return end
  queue = {}
  if ids[1] then for _, id in ipairs(ids) do queue[#queue + 1] = id end      -- ordered list
  else for id in pairs(ids) do queue[#queue + 1] = id end end                -- set
  ns.scanning = true
  ns.scanTotal = #queue
  if ns.OperationsBeginScan then ns.OperationsBeginScan(label) end
  if ns.ProgressStart then
    ns.ProgressStart(label, #queue, function() ns.StopScan(true) end)
  else
    ns.Print(string.format("%s: checking %d items (about %d s)...", label, #queue, math.ceil(#queue * 0.7)))
  end
  -- as fast as the game lets searches through (it says when it's ready), checked 4 times a second
  if not ticker then ticker = C_Timer.NewTicker(0.25, sendNext) end
end

function ns.ScanWatchlist()
  local ids = {}
  for id in pairs(ns.db.watch) do ids[id] = true end
  ns.ScanIDs(ids, "Price check")
end

-- Snipe pass: your watchlist, tracked items, and the busiest items in the market data.
function ns.SnipePass()
  local ids = {}
  for id in pairs(ns.db.watch) do ids[id] = true end
  for id in pairs(ns.Items) do ids[id] = true end
  if ns.market and ns.market.items then
    local busy = {}
    for id, e in pairs(ns.market.items) do
      if e.f and (e.f.s7 or e.f.s24 or 0) >= 5 then busy[#busy + 1] = { id = id, v = (e.f.s7 or e.f.s24) * (e.f.mkt or 0) } end
    end
    table.sort(busy, function(a, b) return a.v > b.v end)
    for i = 1, math.min(100, #busy) do ids[busy[i].id] = true end
  end
  if ns.OpsOpts().smartPass then
    -- Smart pass: items that produced deals before go first; items that never do are
    -- mostly skipped (one in five passes still checks them, in case that changes).
    local st, list = ns.db.snipeStats, {}
    for id in pairs(ids) do
      local s = st[id]
      local dead = s and s.passes >= 8 and s.deals == 0
      if not dead or math.random() < 0.2 then
        list[#list + 1] = { id = id, score = s and (s.deals + 1) / (s.passes + 2) or 0.5 }
      end
    end
    table.sort(list, function(a, b) return a.score > b.score end)
    local ordered = {}
    for i = 1, math.min(80, #list) do ordered[i] = list[i].id end
    ns.ScanIDs(ordered, "Snipe pass")
    return
  end
  ns.ScanIDs(ids, "Snipe pass")
end

function ns.FullScan()
  if not ns.ahOpen then ns.Print("Open the auction house first."); return end
  local wait = (ns.db.lastFull or 0) + FULLSCAN_COOLDOWN - ns.Now()
  if wait > 0 then ns.Print(string.format("Full scan is limited to once per 15 minutes. Try again in %d min.", math.ceil(wait / 60))); return end
  if not C_AuctionHouse.ReplicateItems then ns.Print("Full scan is not available on this client. Use /go scan."); return end
  ns.db.lastFull = ns.Now()
  C_AuctionHouse.ReplicateItems()
  ns.fullPending = true
  if ns.ProgressStart then
    ns.ProgressStart("Full scan: waiting for the auction house...", 0, function() ns.CancelReplicate() end)
    C_Timer.After(90, function()
      if ns.fullPending then
        ns.fullPending = nil
        ns.ProgressDone("Full scan: no answer. Forever may limit it; try a Snipe pass.")
      end
    end)
  end
end

-- byUser: you pressed stop. The work done so far is still used.
function ns.StopScan(byUser)
  local was = ns.scanning
  queue = {}; ns.scanning = false
  if ticker then ticker:Cancel(); ticker = nil end
  if was and ns.OperationsEndScan then ns.OperationsEndScan() end
  if was and ns.ProgressDone and not byUser then ns.ProgressDone("Stopped: auction house closed") end
end
