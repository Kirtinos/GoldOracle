-- GoldOracle: the "Flip" tab (v0.19). Today's flips from each item's daily rhythm, the
-- flips you picked with where they stand, and what your flips earned.
-- Spare file (see CONTRIBUTING.md): this file is in the .toc from v0.16.2 on.
local _, ns = ...
ns.spareLoaded = (ns.spareLoaded or 0) + 1   -- lets Core.lua check the spares loaded

local floor, max, min, abs = math.floor, math.max, math.min, math.abs
local win, lists, detail, dayChart, tiles = nil, {}, nil, nil, {}
local sub, selected = "today", nil
local btn = {}

local SUBS = { { key = "today", label = "Today's flips" }, { key = "mine", label = "My flips" }, { key = "results", label = "Results" } }

local function signed(v)
  local c = ns.C
  if not v then return c.muted .. "-|r" end
  return v >= 0 and (c.good .. "+" .. ns.Money(v) .. "|r") or (c.bad .. "-" .. ns.Money(-v) .. "|r")
end

local function untilText(h)
  local n = ns.HoursUntil(h)
  if n == 0 then return ns.C.good .. "now|r" end
  return ns.C.muted .. "in " .. n .. "h|r"
end

-- When an item is in its buy or sell window right now: "BUY NOW", "SELL NOW" or "WAIT".
local function nowState(p)
  local h = p.hours
  if ns.InHourWindow(h.buyFrom, h.buyTo) then return "BUY NOW", "good" end
  if ns.InHourWindow(h.sellFrom, h.sellTo) then return "SELL NOW", "bad" end
  return "WAIT", "muted"
end

-- The 24-hour chart: price through the day (line), sales or listings (bars), buy and sell
-- windows shaded, a marker on each best hour and a line at the current hour. Local time.
local function DayChart(parent)
  local c = CreateFrame("Frame", nil, parent)
  c.box = ns.Box(c, { radius = 10, fill = "list", border = "cardBorder" })
  c.title = ns.Text(c, "GoldOracleFont_Small"); c.title:SetPoint("TOPLEFT", 10, -8)
  c.legend = ns.Text(c, "GoldOracleFont_Small"); c.legend:SetPoint("TOPRIGHT", -10, -8)
  c.plot = CreateFrame("Frame", nil, c)
  c.plot:SetPoint("TOPLEFT", 10, -26); c.plot:SetPoint("BOTTOMRIGHT", -10, 20)
  c.empty = ns.Text(c, "GoldOracleFont_Muted"); c.empty:SetPoint("CENTER", 0, -4)
  c.bars, c.lines, c.hours, c.p, c.emptyText = {}, {}, {}, false, false
  for i = 1, 24 do
    c.bars[i] = c.plot:CreateTexture(nil, "BORDER")
    if i < 24 then c.lines[i] = c.plot:CreateLine(nil, "ARTWORK"); c.lines[i]:SetThickness(2) end
  end
  for k = 0, 3 do
    local t = ns.Text(c, "GoldOracleFont_Small"); c.hours[k] = t
    t:SetText(string.format("%02d", k * 6))
  end
  c.buyZone = c.plot:CreateTexture(nil, "BACKGROUND", nil, 1)
  c.sellZone = c.plot:CreateTexture(nil, "BACKGROUND", nil, 1)
  c.buyZone2 = c.plot:CreateTexture(nil, "BACKGROUND", nil, 1)
  c.sellZone2 = c.plot:CreateTexture(nil, "BACKGROUND", nil, 1)
  c.nowLine = c.plot:CreateTexture(nil, "OVERLAY")
  c.buyDot = ns.Dot(c.plot, 9, "good", "OVERLAY")
  c.sellDot = ns.Dot(c.plot, 9, "bad", "OVERLAY")
  c.buyTag = ns.Text(c.plot, "GoldOracleFont_Small", "OVERLAY")
  c.sellTag = ns.Text(c.plot, "GoldOracleFont_Small", "OVERLAY")

  local function zone(t1, t2, a, b, pw, ph, col)
    -- a..b in local hours, may wrap past midnight: then two pieces
    local step = pw / 24
    local function put(t, x1, x2)
      t:ClearAllPoints(); t:SetPoint("BOTTOMLEFT", c.plot, "BOTTOMLEFT", x1, 0); t:SetSize(max(1, x2 - x1), ph)
      t:SetColorTexture(col[1], col[2], col[3], 0.13); t:Show()
    end
    if b >= a then put(t1, a * step, (b + 1) * step); t2:Hide()
    else put(t1, a * step, pw); put(t2, 0, (b + 1) * step) end
  end

  function c:Set(p, emptyText) self.p = p or false; self.emptyText = emptyText or false; self:Draw() end
  function c:Draw()
    local p = self.p
    local S = ns.Skin
    local muted = ns.Color("muted")
    self.title:SetText(string.upper("Through the day · your time"))
    local show = p and true or false
    for i = 1, 24 do self.bars[i]:SetShown(show); if self.lines[i] then self.lines[i]:SetShown(show) end end
    for _, t in ipairs({ self.buyZone, self.sellZone, self.buyZone2, self.sellZone2, self.nowLine, self.buyDot, self.sellDot, self.buyTag, self.sellTag }) do t:SetShown(show) end
    if not p then
      self.legend:SetText("")
      self.empty:SetText(self.emptyText or "Pick an item to see its day")
      return
    end
    self.empty:SetText("")
    local pw, ph = self.plot:GetWidth() or 300, self.plot:GetHeight() or 100
    if pw < 40 or ph < 30 then return end
    local prof, h = p.prof, p.hours
    local off = ns.HourOffset()
    local function at(k) return prof.hp[((k - off) % 24) + 1] end           -- k = local hour
    local useSold = false
    for i = 1, 24 do if (prof.hs[i] or 0) > 0 then useSold = true end end
    local function vol(k) local i = ((k - off) % 24) + 1; return useSold and (prof.hs[i] or 0) or (prof.hq[i] or 0) end
    local lo, hi, vmax = math.huge, -math.huge, 0
    for k = 0, 23 do lo = min(lo, at(k)); hi = max(hi, at(k)); vmax = max(vmax, vol(k)) end
    if hi - lo < 0.01 then hi = lo + 0.01 end
    local pad = (hi - lo) * 0.18
    lo, hi = lo - pad, hi + pad
    local step = pw / 24
    local A, G, B = ns.Color("accent"), ns.Color("good"), ns.Color("bad")
    local function y(v) return (v - lo) / (hi - lo) * (ph - 6) + 3 end
    for k = 0, 23 do
      local b = self.bars[k + 1]
      local bh = vmax > 0 and max(2, vol(k) / vmax * ph * 0.42) or 2
      b:ClearAllPoints(); b:SetPoint("BOTTOMLEFT", self.plot, "BOTTOMLEFT", k * step + 1.5, 0); b:SetSize(max(1, step - 3), bh)
      b:SetColorTexture(muted[1], muted[2], muted[3], 0.28)
      if k < 23 then
        local l = self.lines[k + 1]
        l:SetStartPoint("BOTTOMLEFT", self.plot, (k + 0.5) * step, y(at(k)))
        l:SetEndPoint("BOTTOMLEFT", self.plot, (k + 1.5) * step, y(at(k + 1)))
        l:SetColorTexture(A[1], A[2], A[3], 1)
      end
    end
    zone(self.buyZone, self.buyZone2, ns.LocalHour(h.buyFrom), ns.LocalHour(h.buyTo), pw, ph, G)
    zone(self.sellZone, self.sellZone2, ns.LocalHour(h.sellFrom), ns.LocalHour(h.sellTo), pw, ph, B)
    local kb, ks = ns.LocalHour(h.buy), ns.LocalHour(h.sell)
    self.buyDot:ClearAllPoints(); self.buyDot:SetPoint("CENTER", self.plot, "BOTTOMLEFT", (kb + 0.5) * step, y(at(kb)))
    self.sellDot:ClearAllPoints(); self.sellDot:SetPoint("CENTER", self.plot, "BOTTOMLEFT", (ks + 0.5) * step, y(at(ks)))
    self.buyTag:ClearAllPoints(); self.buyTag:SetPoint("TOP", self.buyDot, "BOTTOM", 0, -3)
    self.buyTag:SetText(ns.C.good .. "buy " .. ns.HourText(h.buy) .. "|r")
    self.sellTag:ClearAllPoints(); self.sellTag:SetPoint("BOTTOM", self.sellDot, "TOP", 0, 3)
    self.sellTag:SetText(ns.C.bad .. "sell " .. ns.HourText(h.sell) .. "|r")
    local kn = ns.LocalHour(tonumber(date("!%H", ns.Now())))
    self.nowLine:ClearAllPoints(); self.nowLine:SetPoint("BOTTOMLEFT", self.plot, "BOTTOMLEFT", (kn + 0.5) * step, 0)
    self.nowLine:SetSize(1, ph); self.nowLine:SetColorTexture(S.text and S.text[1] or 1, S.text and S.text[2] or 1, S.text and S.text[3] or 1, 0.35)
    for k = 0, 3 do
      local t = self.hours[k]
      t:ClearAllPoints(); t:SetPoint("TOP", self.plot, "BOTTOMLEFT", (k * 6 + 0.5) * step, -4)
    end
    self.legend:SetText(ns.C.accent .. "price|r  " .. ns.C.muted .. (useSold and "bars: sold" or "bars: listed") .. "|r")
  end
  c:SetScript("OnSizeChanged", function(self) self:Draw() end)
  ns.Painted({ Paint = function() c:Draw() end })
  return c
end

ns.DayChart = DayChart     -- the Market tab uses it too

-- Rows -----------------------------------------------------------------------------
local function itemsFor(key)
  local c, items = ns.C, {}
  if key == "today" then
    local best = 0
    local cands = ns.FlipCandidates()
    for _, p in ipairs(cands) do best = max(best, p.spread) end
    for _, p in ipairs(cands) do
      local h = p.hours
      local mine = ns.FlipList()[p.id] and (c.accent .. " ·  mine|r") or ""
      items[#items + 1] = { key = "c" .. p.id, itemID = p.id, data = p, title = p.name, cols = {
        name = p.name .. mine,
        buyAt = ns.WindowText(h.buyFrom, h.buyTo), buy = ns.Money(p.buyAt),
        sellAt = ns.WindowText(h.sellFrom, h.sellTo), sell = ns.Money(p.sellAt),
        gap = { bar = best > 0 and p.spread / best or 0, color = "accent" },
        gapPct = string.format("%s+%.0f%%|r", c.text, p.spread * 100),
        each = signed(p.each), day = string.format("%s%s|r %s× %d|r", c.good, ns.Money(p.perDay), c.muted, p.qty),
      } }
    end
  elseif key == "mine" then
    for id in pairs(ns.FlipList()) do
      local st = ns.FlipStatus(id)
      local p = st.plan
      local f = st.flip
      local stage = st.stage
      local badge = stage == "sell" and { badge = "SELL", color = "bad" } or (stage == "done" and { badge = "DONE", color = "muted" } or { badge = "BUY", color = "good" })
      local nextW = p and (stage == "sell" and (ns.WindowText(p.hours.sellFrom, p.hours.sellTo) .. "  " .. untilText(p.hours.sellFrom))
        or (ns.WindowText(p.hours.buyFrom, p.hours.buyTo) .. "  " .. untilText(p.hours.buyFrom))) or (c.muted .. "no day data|r")
      items[#items + 1] = { key = "m" .. id, itemID = id, data = st, title = f.name or ns.ItemName(id), cols = {
        name = f.name or ns.ItemName(id) or ("item " .. id), stage = badge, next = nextW,
        buy = ns.Money(f.buyAt or 0), sell = ns.Money(f.sellAt or 0),
        got = string.format("%s%d|r%s / %d|r", c.text, st.bought, c.muted, f.qty or 1),
        hold = st.have > 0 and (c.text .. st.have .. "|r") or (c.muted .. "0|r"),
        profit = (st.sold > 0) and signed(st.profit) or (c.muted .. "-|r"),
      } }
    end
    table.sort(items, function(a, b) return (a.data.flip.added or 0) > (b.data.flip.added or 0) end)
  elseif key == "results" then
    local from = ns.Now() - 30 * 86400
    local evs = ns.db.ledger.events
    for i = #evs, 1, -1 do
      local e = evs[i]
      if e.type == "sold" and e.strat == "flipped" and (e.t or 0) >= from then
        local profit = (e.net or 0) - (e.cost or 0)
        items[#items + 1] = { key = "r" .. i, itemID = e.id, data = e, title = e.name, cols = {
          date = c.muted .. date("%d %b %H:%M", e.t) .. "|r", name = e.name or "?", qty = tostring(e.qty or 1),
          paid = ns.Money(e.cost or 0), got = ns.Money(e.net or 0), profit = signed(profit),
          roi = (e.cost or 0) > 0 and string.format("%s%+.0f%%|r", profit >= 0 and c.good or c.bad, profit / e.cost * 100) or (c.muted .. "-|r"),
        } }
      end
    end
  end
  return items
end

local COLS = {
  today = {
    { key = "name", label = "Item", w = 160 }, { key = "buyAt", label = "Buy at", w = 86 },
    { key = "buy", label = "Pay", w = 72, justify = "RIGHT" }, { key = "sellAt", label = "Sell at", w = 86, padL = 14 },
    { key = "sell", label = "Ask", w = 72, justify = "RIGHT" }, { key = "gap", label = "Swing", w = 74, padL = 12 },
    { key = "gapPct", label = "", w = 38, justify = "RIGHT" },
    { key = "each", label = "Each", w = 64, justify = "RIGHT" }, { key = "day", label = "Per day", w = 112, justify = "RIGHT" } },
  mine = {
    { key = "name", label = "Item", w = 180 }, { key = "stage", label = "Next step", w = 74 },
    { key = "next", label = "When", w = 130 }, { key = "buy", label = "Pay up to", w = 76, justify = "RIGHT" },
    { key = "sell", label = "Ask", w = 76, justify = "RIGHT" }, { key = "got", label = "Bought", w = 64, justify = "RIGHT" },
    { key = "hold", label = "Holding", w = 62, justify = "RIGHT" }, { key = "profit", label = "Profit", w = 80, justify = "RIGHT" } },
  results = {
    { key = "date", label = "Sold", w = 110 }, { key = "name", label = "Item", w = 220 }, { key = "qty", label = "Qty", w = 44, justify = "RIGHT" },
    { key = "paid", label = "Paid", w = 90, justify = "RIGHT" }, { key = "got", label = "Got", w = 90, justify = "RIGHT" },
    { key = "profit", label = "Profit", w = 90, justify = "RIGHT" }, { key = "roi", label = "Return", w = 70, justify = "RIGHT" } },
}
local EMPTY = {
  today = "No flips yet: it needs a few days of hourly prices. Run the companion (or scan at different hours) for 4 days.",
  mine = "No flips picked. On Today's flips, select one and press Add to my flips.",
  results = "No flip sales in the last 30 days. Sales count as flips when you bought the item on the AH first.",
}

local function showDetail()
  local c = ns.C
  local d = selected and selected.data
  if not d then
    dayChart:Set(nil)
    detail:Show({ help = c.muted .. (sub == "results" and "Every sale of something you bought on the AH, from the Ledger: what you paid, what you got after the cut."
      or "Prices and listings follow a daily rhythm: more listings and lower prices when farmers log off, higher prices in the evening when people buy. "
      .. "GoldOracle learns each item's day from the hourly snapshots and shows when to buy and when to post.") .. "|r", right = -352 })
    return
  end
  local p = (sub == "today") and d or (sub == "mine" and d.plan) or ns.FlipPlan(selected.itemID or 0)
  dayChart:Set(p)
  if not p then
    detail:Show({ itemID = selected.itemID, name = selected.title, line = c.muted .. "Not enough hourly data for this item's day yet.|r", right = -352 })
    return
  end
  local h, prof = p.hours, p.prof
  local state, role = nowState(p)
  if sub == "mine" then
    if d.stage == "sell" then state, role = ns.InHourWindow(h.sellFrom, h.sellTo) and "POST NOW" or "HOLD", ns.InHourWindow(h.sellFrom, h.sellTo) and "bad" or "muted"
    elseif d.stage == "done" then state, role = "DONE", "muted" end
  end
  local qb = prof.hq[h.buy + 1] or 1
  local soldSell = prof.hs[h.sell + 1] or 0
  local rows = {
    { "buy", "good", string.format("Cheapest %s: price %.0f%% under the day's middle%s", ns.WindowText(h.buyFrom, h.buyTo),
      (1 - h.buyIdx) * 100, qb > 1.05 and string.format(", %.0f%% more listed", (qb - 1) * 100) or "") },
    { "sell", "bad", string.format("Dearest %s: %.0f%% over the middle%s", ns.WindowText(h.sellFrom, h.sellTo),
      (h.sellIdx - 1) * 100, soldSell > 0 and string.format(", about %s sold that hour", ns.Short(soldSell)) or "") },
    { "amount", "accent2", p.daySales > 0 and string.format("Buy about %d: a quarter of what sells around the sell hour (%s a day in all)", p.qty, ns.Short(p.daySales))
      or string.format("Buy %d to start: no sales data for this item yet", p.qty) },
    { "data", "muted", string.format("From %s, %d days of hourly prices", prof.src == "companion" and "the companion" or "your scans", prof.days or 0) },
  }
  if sub == "mine" then
    table.insert(rows, 1, { "so far", "accent", string.format("Bought %d for %s · sold %d for %s · holding %d", d.bought, ns.Money(d.spent), d.sold, ns.Money(d.earned), d.have) })
  end
  detail:Show({
    itemID = p.id, name = p.name, badge = state, badgeRole = role,
    line = (sub == "mine") and string.format("Your targets: pay up to %s %s»|r ask %s %s· today's day says|r %s %s»|r %s",
      ns.Money(d.flip.buyAt or 0), c.muted, ns.Money(d.flip.sellAt or 0), c.muted, ns.Money(p.buyAt), c.muted, ns.Money(p.sellAt))
      or string.format("Pay %s %s»|r ask %s %s· after the 5%% cut|r %s each %s· %d a day ≈|r %s", ns.Money(p.buyAt), c.muted, ns.Money(p.sellAt),
      c.muted, signed(p.each), c.muted, p.qty, signed(p.perDay)),
    rows = rows, right = -352,
  })
end

-- Buttons and details for the selected row (a click only needs this, not a full refresh).
local function refreshSelection()
  btn.add:SetShown(sub == "today"); btn.remove:SetShown(sub == "mine")
  btn.find:SetEnabled(ns.ahOpen and selected ~= nil and selected.itemID ~= nil)
  local mineSel = selected and selected.itemID and ns.FlipList()[selected.itemID]
  btn.add:SetEnabled(sub == "today" and selected ~= nil and not mineSel)
  btn.add:SetText(mineSel and "In my flips" or "Add to my flips")
  btn.remove:SetEnabled(selected ~= nil)
  showDetail()
end

function ns.RefreshFlipUI()
  if not win or not win:IsShown() then return end
  win.seg:Select(sub)
  local cands = ns.FlipCandidates()
  local mine, active, inFlips = 0, 0, 0
  local nextBuy
  for id in pairs(ns.FlipList()) do
    mine = mine + 1
    local st = ns.FlipStatus(id)
    if st.stage ~= "done" then active = active + 1 end
    if st.have > 0 and st.bought > 0 then inFlips = inFlips + st.spent * min(1, st.have / st.bought) end
    if st.stage == "buy" and st.plan then
      local n = ns.HoursUntil(st.plan.hours.buyFrom)
      if not nextBuy or n < nextBuy.n then nextBuy = { n = n, p = st.plan } end
    end
  end
  if not nextBuy and cands[1] then nextBuy = { n = ns.HoursUntil(cands[1].hours.buyFrom), p = cands[1], cand = true } end
  win.seg:SetCount("today", #cands); win.seg:SetCount("mine", active)
  local c = ns.C
  local b = cands[1]
  tiles.best.value:SetText(b and (c.good .. "+" .. ns.Money(b.perDay) .. "|r" .. c.muted .. " a day|r") or (c.muted .. "—|r"))
  tiles.best.sub:SetText(b and string.format("%s · buy %s, sell %s", b.name, ns.HourText(b.hours.buy), ns.HourText(b.hours.sell)) or "needs 4 days of hourly prices")
  tiles.next.value:SetText(nextBuy and (nextBuy.n == 0 and (c.good .. "Now|r") or ("in " .. nextBuy.n .. (nextBuy.n == 1 and " hour" or " hours"))) or (c.muted .. "—|r"))
  tiles.next.sub:SetText(nextBuy and (nextBuy.p.name .. " · " .. ns.WindowText(nextBuy.p.hours.buyFrom, nextBuy.p.hours.buyTo) .. (nextBuy.cand and " (top pick)" or "")) or "pick a flip first")
  tiles.held.value:SetText(ns.Money(floor(inFlips)))
  tiles.held.sub:SetText(string.format("%d active · %d picked", active, mine))
  local wk, wkCost, wkN, spark = 0, 0, 0, {}
  local from = ns.Now() - 7 * 86400
  for i = 1, 7 do spark[i] = 0 end
  for _, e in ipairs(ns.db.ledger.events) do
    if e.type == "sold" and e.strat == "flipped" and (e.t or 0) >= from then
      local pr = (e.net or 0) - (e.cost or 0)
      wk = wk + pr; wkCost = wkCost + (e.cost or 0); wkN = wkN + 1
      local d = min(7, max(1, 7 - floor((ns.Now() - e.t) / 86400)))
      spark[d] = spark[d] + pr
    end
  end
  tiles.week.value:SetText(signed(wk))
  tiles.week.sub:SetText(wkN > 0 and string.format("%d sales · %+.0f%% on cost", wkN, wkCost > 0 and wk / wkCost * 100 or 0) or "no flip sales yet")
  local acc = 0
  for i = 1, 7 do acc = acc + spark[i]; spark[i] = acc end
  if tiles.week.SetSpark then tiles.week:SetSpark(spark, wk >= 0 and "good" or "bad") end

  for k, l in pairs(lists) do l.frame:SetShown(k == sub) end
  lists[sub]:SetItems(itemsFor(sub), EMPTY[sub])
  if selected then
    local still
    for _, it in ipairs(lists[sub].items) do if it.key == selected.key then still = it end end
    selected = still
  end
  btn.remind:SetText(ns.db.opts.flipRemind == false and "Reminders: off" or "Reminders: on")
  local off = ns.HourOffset()
  win.footer:Set({ { dot = "good", text = "Hours in your time (UTC" .. (off == 0 and "" or string.format("%+d", off > 12 and off - 24 or off)) .. ")" },
    { dot = "accent", text = "Pay and ask follow the day's middle price" } }, "Right-click a row for more")
  refreshSelection()
end

local function findSelected()
  local id = selected and selected.itemID
  if not id or not ns.ahOpen then return end
  local sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
  pcall(C_AuctionHouse.SendSearchQuery, C_AuctionHouse.MakeItemKey(id), sorts, true)
end

local function build()
  win = ns.Window("GoldOracleFlip", "flip", "daily flips")
  local top = win.top
  local gap, th = 8, 74
  local w = (ns.WIN_W - 24 - gap * 3) / 4
  tiles.best = ns.Tile(win, 12, top, w, "Best flip today", "good", th)
  tiles.next = ns.Tile(win, 12 + (w + gap), top, w, "Next buy window", "accent", th)
  tiles.held = ns.Tile(win, 12 + (w + gap) * 2, top, w, "Gold in flips", "accent2", th)
  tiles.week = ns.Tile(win, 12 + (w + gap) * 3, top, w, "Flip profit, 7 days", "muted", th)
  tiles.best:SetScript("OnClick", function() sub = "today"; selected = nil; ns.RefreshFlipUI(); ns.FlipSelect(1) end)
  tiles.next:SetScript("OnClick", function() sub = "mine"; selected = nil; ns.RefreshFlipUI() end)
  tiles.week:SetScript("OnClick", function() sub = "results"; selected = nil; ns.RefreshFlipUI() end)

  local y = top - th - 10
  local segItems = {}
  for _, s in ipairs(SUBS) do segItems[#segItems + 1] = { key = s.key, label = s.label } end
  win.seg = ns.Seg(win, segItems, function(k) sub = k; selected = nil; ns.RefreshFlipUI() end, { h = 32, pad = 26 })
  win.seg:SetPoint("TOPLEFT", 12, y)

  for _, s in ipairs(SUBS) do
    local key = s.key
    lists[key] = ns.RowList(win, 12, y - 40, ns.WIN_W - 24, {
      rows = 6, icon = true, cols = COLS[key],
      onSelect = function(it) selected = it; refreshSelection() end,
      menu = function(it)
        local e = {}
        local id = it.itemID
        if key == "today" and not ns.FlipList()[id] then e[#e + 1] = { text = "Add to my flips", func = function() ns.AddFlip(it.data) end } end
        if ns.FlipList()[id] then e[#e + 1] = { text = "Remove from my flips", func = function() ns.RemoveFlip(id); selected = nil end } end
        if id then
          e[#e + 1] = { text = "Find on AH", disabled = not ns.ahOpen, func = function() selected = it; findSelected() end }
          if ns.Predict then e[#e + 1] = { text = "Price chart", func = function() ns.ShowChart(ns.Predict(id)) end } end
          if ns.ModuleOn("alerts") and it.data and it.data.buyAt then
            e[#e + 1] = { text = "Alert when it's under the buy price", func = function() ns.AddAlert(id, "<", it.data.buyAt + 1) end }
          end
        end
        return e, it.title
      end,
    })
    lists[key].frame:Hide()
  end

  local BOT = ns.FOOT_H + 10
  detail = ns.DetailPanel(win)
  detail:SetPoint("TOPLEFT", 12, y - 40 - lists.today:Height() - 12)
  detail:SetPoint("BOTTOMRIGHT", -12, BOT + 40)
  dayChart = DayChart(detail)
  dayChart:SetPoint("TOPRIGHT", -10, -10); dayChart:SetPoint("BOTTOMRIGHT", -10, 10); dayChart:SetWidth(330)

  btn.scan = ns.Button(win, "Price-check flips", 150, 30, nil, "Price-check flips",
    "Searches today's flips and your flips on the auction house. Scans at different hours teach GoldOracle each item's day.")
  btn.scan:FitWidth(30); btn.scan:SetPoint("BOTTOMLEFT", 12, BOT)
  btn.scan:SetScript("OnClick", function()
    local ids = {}
    for _, p in ipairs(ns.FlipCandidates()) do ids[p.id] = true end
    for id in pairs(ns.FlipList()) do ids[id] = true end
    if next(ids) then ns.ScanIDs(ids, "Flip price check") else ns.Print("No flips yet: scan the items you trade a few times a day, or run the companion.") end
  end)
  btn.find = ns.Button(win, "Find on AH", 110, 30, nil, "Find on AH", "Searches the selected item so you can buy it. One click, one search.")
  btn.find:FitWidth(30); btn.find:SetPoint("LEFT", btn.scan, "RIGHT", 6, 0)
  btn.find:SetScript("OnClick", findSelected)
  btn.remind = ns.Button(win, "Reminders: on", 130, 30, nil, "Reminders", "A chat line (and a soft sound) when a buy or sell window of one of your flips opens.")
  btn.remind:FitWidth(30); btn.remind:SetPoint("LEFT", btn.find, "RIGHT", 6, 0)
  btn.remind:SetScript("OnClick", function()
    ns.db.opts.flipRemind = (ns.db.opts.flipRemind == false) and true or false
    ns.RefreshFlipUI()
  end)
  btn.add = ns.Button(win, "Add to my flips", 160, 30, "primary")
  btn.add:SetPoint("BOTTOMRIGHT", -12, BOT)
  btn.add:SetScript("OnClick", function() if selected and selected.data then ns.AddFlip(selected.data) end end)
  btn.remove = ns.Button(win, "Remove flip", 130, 30)
  btn.remove:SetPoint("BOTTOMRIGHT", -12, BOT)
  btn.remove:SetScript("OnClick", function() if selected and selected.itemID then ns.RemoveFlip(selected.itemID); selected = nil end end)
end

function ns.ToggleFlip()
  if not win then build() end
  if win:IsShown() then win:Hide() else win:Show(); ns.RefreshFlipUI() end
end

function ns.OpenFlip(key)
  if not win then build() end
  sub = key or sub; selected = nil
  if not win:IsShown() then win:Show() end
  ns.RefreshFlipUI()
end

-- for tests and the layout preview: select the n-th row of the open sub-tab
function ns.FlipSelect(n)
  local L = lists[sub]
  local it = L and L.items[n or 1]
  if it then L.selected = it.key; L:Refresh(); selected = it; refreshSelection() end
end
