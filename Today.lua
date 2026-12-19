-- Current character's opportunities, auction purchases and trade notices.
local _, ns = ...
local DAY = 86400
local function age(seconds)
  if seconds >= DAY then return math.floor(seconds / DAY) .. "d" end
  if seconds >= 3600 then return math.floor(seconds / 3600) .. "h" end
  return math.max(0, math.floor(seconds / 60)) .. "m"
end
local function amount(n)
  return n and ((n > 0 and "+" or "") .. ns.Money(n)) or "Unknown"
end
local function quote(id)
  if not id then return end
  local p, t = ns.CurrentPrice(id)
  local m = ns.market
  if m and m.allTs and m.all and (not t or t <= m.allTs) then
    p, t = m.all[id] and m.all[id][1], m.allTs
  end
  if p and t and ns.Now() - t < 21600 then return p end
end

function ns.TradeOverview()
  local now, m = ns.Now(), ns.market
  local who = ns.CharKey()
  local report = ns.LedgerReport(30, who)
  local stamp = m and (m.allTs or m.generated)
  local data = { invested = 0, report = report, ideas = {}, invest = {}, alerts = {},
    freshness = stamp and ("Prices " .. age(now - stamp) .. " old") or "No market data" }
  local function add(view, kind, id, name, net, risk, time, note)
    local group = data[view]
    local key = kind .. ":" .. tostring(id or name)
    group[#group + 1] = { key = key, itemID = id, title = name, note = note, value = net or 0,
      cols = { action = {badge=kind, color=({Sell="good",Flip="accent",Craft="accent2",Review="warn",Vendor="link"})[kind] or "accent2"},
        name = name, net = net and ((net >= 0 and ns.C.good or ns.C.bad) .. amount(net) .. "|r") or "-",
        risk = (risk == "High" and ns.C.warn or ns.C.text) .. risk .. "|r", time = time } }
  end
  local function alert(kind, id, name, note)
    add("alerts", kind, id, name, nil, "Review", "Now", note)
  end
  if not stamp or now - stamp >= 21600 then
    alert("Data", nil, data.freshness, "Check the companion's last successful refresh, then /reload.")
  end
  for name, b in pairs(ns.TradeStock()) do
    if b.bought > 0 then
      local lot = b.lots[1]
      local entry = ns.nameByLower and ns.nameByLower[name:lower()]
      local id = lot.id or (entry and entry.id)
      local price = quote(id)
      local net = price and math.floor(price * b.bought * 0.95 - b.cost)
      local held = now - lot.t
      local past = report.items[name]
      local action = not net and "Check" or held >= 7 * DAY and "Review" or net > 0 and "Sell" or "Hold"
      local note = string.format("%d bought for %s   /   Break-even %s each   /   Now %s each   /   Sold profit %s",
        b.bought, ns.Money(b.cost), ns.Money(math.ceil(b.cost / b.bought / 0.95)), ns.Money(price),
        past and past.realized and ns.Money(past.realized) or "-")
      data.invested = data.invested + b.cost
      add("invest", action, id, name, net, (not net or net < 0) and "High" or "Medium", age(held), note)
      if held >= 7 * DAY then alert("Aged stock", id, name, "Oldest open purchase held " .. age(held) .. ". " .. note) end
    end
  end
  local char = ns.db.chars[who] or {}
  local seen = {}
  for _, source in ipairs({char.bags or {}, char.bank or {}}) do
    for id in pairs(source) do
      if not seen[id] then
        seen[id] = true
        local name = ns.ItemName(id) or ("Item " .. id)
        local p, ref = quote(id), ns.RefValue(id)
        local reset = ns.Buyout(id)
        if reset and now - reset.t < DAY then alert("Buy-out", id, name, "You own this item. Check the price before listing.") end
        if p and ref and p >= ref * 1.25 then
          local qty = ns.CountOwned(id)
          local note = string.format("%d owned at %s each, %.0f%% above usual. Estimate is sale proceeds after the cut.", qty, ns.Money(p), (p/ref-1)*100)
          add("ideas", "Sell", id, name, math.floor(qty*p*0.95), "Medium", "Now", note)
          alert("Price jump", id, name, note)
        end
      end
    end
  end
  for _, deal in ipairs(ns.deals or {}) do
    if deal.t and now - deal.t < 600 then
      local note = deal.warning or deal.why or "Recheck the listing in Operations."
      add("ideas", deal.kind == "disenchant" and "Disenchant" or deal.kind == "vendor" and "Vendor" or "Flip",
        deal.id, deal.name or ns.ItemName(deal.id), deal.profit, (deal.warning or deal.crash) and "High" or
        deal.kind == "vendor" and "Low" or "Medium", deal.days and age(deal.days*DAY) or "Unknown",
        string.format("Cost %s for %d. %s", ns.Money(deal.cost), deal.qty, note))
      if deal.warning then alert("Market risk", deal.id, deal.name, deal.warning) end
    end
  end
  -- Include the best time-of-day opportunities even before a live scan.
  local count = 0
  for _, p in ipairs(ns.FlipCandidates()) do
    if count == 4 then break end
    if p.buyAt > 0 and p.buyAt * p.qty <= math.min(ns.SpendCap(), GetMoney()) and quote(p.id) and p.daySales >= 2 then
      local risk = ns.MarketRisk(p.id, p.sellAt, p.buyAt, 0, p.daySales)
      local note = string.format("Buy up to %d at %s each. List near %s around %s. %s",
        p.qty,ns.Money(p.buyAt),ns.Money(p.sellAt),ns.HourText(p.hours.sell),risk or "Based on daily price history.")
      add("ideas", "Watch", p.id, p.name, p.perDay, risk and "High" or "Medium", ns.HourText(p.hours.buy), note)
      count = count + 1
    end
  end
  if ns.ModuleOn("crafting") then
    for _, row in ipairs(ns.CraftList()) do
      local e, rec = row.eval, row.rec
      if e.profit and e.profit > 0 and #e.missing == 0 and rec.out and quote(rec.out) then
        local name = rec.name or ns.ItemName(rec.out)
        local note = string.format("%s can make it. Materials %s. %s.", table.concat(row.chars, ", "), ns.Money(e.cost), e.advice)
        add("ideas", "Craft", rec.out, name, e.profit, (e.perDay or 0) < 1 and "High" or "Medium",
          (e.canMake or 0) > 0 and "In stock" or "Need mats", note)
        if e.profit >= 10000 and (e.canMake or 0) > 0 then alert("Craft", rec.out, name, amount(e.profit) .. " per craft. " .. note) end
      end
    end
  end
  table.sort(data.ideas, function(a,b) return a.value > b.value end)
  table.sort(data.invest, function(a,b) return a.value < b.value end)
  return data
end

local win, list, tabs, view, chosen = nil, nil, nil, "ideas", nil
local tiles = {}
local function show(it)
  chosen = it
  win.heading:SetText(it and it.title or "Trade details")
  local c = ns.Color("accent")
  win.heading:SetTextColor(c[1],c[2],c[3])
  if it and it.itemID then
    local h, a = ns.MarketHistory(it.itemID)
    win.trend:SetForecast(ns.MarketChartData(it.itemID, it.title, h, a))
  else win.trend:SetForecast(nil) end
  win.detail:SetText(it and it.note or "Select a row for details. Estimates use the last known prices and exclude repeat deposits.")
  win.open:SetShown(it and it.itemID ~= nil or false)
end

function ns.RefreshToday()
  if not win or not win:IsShown() then return end
  local d = ns.TradeOverview()
  tiles[1].value:SetText(ns.Money(GetMoney()))
  tiles[1].sub:SetText(ns.CharKey() .. "   /   Cash flow " .. amount(d.report.cashFlow))
  tiles[2].value:SetText(ns.Money(d.invested))
  tiles[2].sub:SetText(#d.invest .. " items with open purchases")
  tiles[3].value:SetText(amount(d.report.realized))
  tiles[3].sub:SetText("Matched purchases and sales only")
  tabs:Select(view)
  win.status:SetText(d.freshness)
  tabs:SetCount("alerts", #d.alerts > 0 and #d.alerts or nil)
  local first = d[view][list.offset+1] or d[view][1]
  list.selected = first and first.key
  list:SetItems(d[view], view == "ideas" and "No opportunities yet. Run a snipe pass or check your recipes." or
    view == "invest" and "No open purchases. Visit your mailbox to record trades." or "No current warnings.")
  show(first)
  win.footer:Set({{text = ns.CharKey() .. "   /   " .. #d[view] .. " results"}}, view == "invest" and
    "Check bags for transfers or used items" or "Shift-click a row to open Market")
end

function ns.TodayView(key)
  view = key
  if list then list.offset = 0 end
  ns.RefreshToday()
end

function ns.ToggleToday()
  if win then
    if win:IsShown() then win:Hide() else win:Show(); ns.RefreshToday() end
    return
  end
  win = ns.Window("GoldOracleToday", "today", "Trading overview")
  for i, label in ipairs({"Available gold", "Invested", "Realized flips / 30 days"}) do
    tiles[i] = ns.Tile(win, 12+(i-1)*295, win.top, 286, label, ({"accent","accent2","good"})[i], 84)
    tiles[i]:SetScript("OnClick", function() if i == 2 then ns.TodayView("invest") else ns.ShowPane("ledger") end end)
  end
  tabs = ns.Seg(win, {{label="Opportunities",key="ideas"},{label="Investments",key="invest"},{label="Alerts",key="alerts"}},
    ns.TodayView, {h=36,pad=30})
  tabs:SetPoint("TOPLEFT", 12, win.top-96)
  win.status = ns.Text(win, "GoldOracleFont_Body")
  win.status:SetPoint("TOPRIGHT", -20, win.top-105)
  list = ns.RowList(win,12,win.top-144,876,{
    rows=math.max(4,math.floor(254/ns.RowH())-1), icon=true,
    cols={{key="action",label="Action",w=126},{key="name",label="Item",w=270},
      {key="net",label="Est. net",w=154},{key="risk",label="Risk",w=110},{key="time",label="Timing",w=106}},
    onSelect=show, onShift=function(it) ns.MarketFind(it.itemID) end, shiftHint="Shift-click: Market",
    tip=function(it,tt) tt:AddLine(it.note,1,1,1,true) end})
  local panel = ns.Panel(win)
  panel:SetPoint("TOPLEFT",list.frame,"BOTTOMLEFT",0,-10)
  panel:SetPoint("BOTTOMRIGHT",-12,win.bottom)
  win.heading = ns.Text(panel,"GoldOracleFont_Title")
  win.heading:SetPoint("TOPLEFT",16,-12)
  win.detail = ns.Text(panel,"GoldOracleFont_Body")
  win.detail:SetPoint("TOPLEFT",16,-40); win.detail:SetPoint("TOPRIGHT",-274,-40); win.detail:SetJustifyH("LEFT")
  win.open = ns.Button(panel,"View market",138,34,"primary")
  win.open:SetPoint("BOTTOMLEFT",14,10)
  win.trend = ns.Chart(panel, {compact=true})
  win.trend:SetPoint("TOPRIGHT",-14,-8); win.trend:SetPoint("BOTTOMRIGHT",-14,6); win.trend:SetWidth(245)
  win.open:SetScript("OnClick",function() if chosen then ns.MarketFind(chosen.itemID) end end)
  win:Show()
  ns.RefreshToday()
end

function ns.CheckTradeAlerts()
  if not ns.ModuleOn("alerts") then return end
  local db, now = ns.db, ns.Now()
  db.tradeNotices = db.tradeNotices or {}
  local sent = 0
  for _, notice in ipairs(ns.TradeOverview().alerts) do
    local key = ns.CharKey() .. ":" .. notice.key
    if now - (db.tradeNotices[key] or 0) >= 21600 then
      db.tradeNotices[key] = now
      if sent < 3 then ns.Alert(notice.title .. " - " .. notice.note) end
      sent = sent + 1
    end
  end
  if sent > 3 then ns.Print((sent-3) .. " more notices in Today / Alerts.") end
  for key, t in pairs(db.tradeNotices) do if now - t > 7*DAY then db.tradeNotices[key] = nil end end
end
