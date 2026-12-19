-- GoldOracle: the "Operations" window and the buy / cancel buttons.
-- Every purchase and cancel is one click = one call to the game, made first thing in
-- the click handler (Forever blocks protected calls if the button changes before them).
local _, ns = ...
local floor = math.floor

local TABS = { "Snipes", "Arbitrage", "Undercuts", "Resets", "Sell bags" }
local win, rows, detail, tabBtns, leftBtn, findBtn, actBtn, topBtn, setBtn
local tab, selected = 1, nil
ns.buy = nil

local function nameOf(id) return ns.ItemName(id) or ("item " .. tostring(id)) end

-- Buying ------------------------------------------------------------------------------
function ns.FindForBuy(id, maxUnit, wantQty)
  if not ns.ahOpen then ns.Print("Open the auction house first."); return end
  local cap = ns.Ceiling(id)
  if cap then maxUnit = math.min(maxUnit, ns.db.opts.bartering and math.floor(cap * 0.9) or cap) end
  ns.buy = { id = id, maxUnit = maxUnit, want = wantQty, stage = "searching" }
  local sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
  pcall(C_AuctionHouse.SendSearchQuery, C_AuctionHouse.MakeItemKey(id), sorts, true)
  ns.RefreshOperationsUI()
end

function ns.OnBuyResults(id, isCommodity)
  local b = ns.buy
  if not b or b.id ~= id or (b.stage ~= "searching" and b.stage ~= "ready") then return end
  local d = ns.depth[id]
  local cap = ns.SpendCap()
  b.commodity = isCommodity
  b.qty, b.total, b.aid = 0, 0, nil
  if d then
    if isCommodity then
      for _, r in ipairs(d.rows) do
        if not r.mine and r.p <= b.maxUnit then
          local take = r.q
          if b.want then take = math.min(take, b.want - b.qty) end
          take = math.min(take, math.floor((cap - b.total) / r.p))
          if take <= 0 then break end
          b.qty = b.qty + take; b.total = b.total + take * r.p
        end
      end
    else
      for _, r in ipairs(d.rows) do
        if not r.mine and r.p <= b.maxUnit and (r.total or r.p) <= cap then
          -- one purchase buys one of them, at exactly this price (press again for the next)
          b.aid, b.total, b.qty = r.aid, r.total or r.p, r.each and 1 or r.q
          break
        end
      end
    end
  end
  b.stage = (b.qty > 0) and "ready" or "none"
  ns.RefreshOperationsUI()
end

-- The game's price for the amount you asked for. It must be what you were shown (or less),
-- or nothing is bought: the purchase is cancelled straight away.
function ns.OnPriceQuote(unitPrice, totalPrice)
  local b = ns.buy
  if not b or b.stage ~= "quoting" then return end
  b.quoteUnit, b.quoteTotal = unitPrice, totalPrice
  if totalPrice and totalPrice > 0 and totalPrice <= (b.total or 0) and totalPrice <= ns.SpendCap() then
    b.stage = "confirm"
  else
    pcall(C_AuctionHouse.CancelCommoditiesPurchase)
    ns.Print(string.format("Not bought: %d x %s now cost %s, not the %s shown (someone bought the cheap ones first).",
      b.qty, nameOf(b.id), ns.Money(totalPrice or 0), ns.Money(b.total or 0)))
    b.stage = "none"
    if ns.DropDeal then ns.DropDeal(b.id) end
  end
  ns.RefreshOperationsUI()
end

function ns.OnPurchaseResult(ok)
  local b = ns.buy
  if b and ns.DropDeal then ns.DropDeal(b.id) end
  if b then
    ns.Print(ok and string.format("Bought %d x %s.", b.qty, nameOf(b.id)) or "Purchase failed: the listing was gone or the price changed.")
    b.stage = ok and "done" or "none"
  end
  ns.RefreshOperationsUI()
end

local function onAction()
  -- Undercuts tab: cancel the selected auction (one click, one cancel)
  if tab == 3 then
    if selected and selected.aid then
      C_AuctionHouse.CancelAuction(selected.aid)
      ns.Print("Cancel requested for " .. nameOf(selected.id) .. ". Repost at " .. ns.Money(selected.repost) .. ".")
      selected = nil
      C_Timer.After(1, ns.QueryOwned)
    end
    return
  end
  ns.BuyStep()
end

-- One step of the current purchase. Called by the action button and the hotkey.
-- Each call makes at most one call to the game, and makes it first.
function ns.BuyStep()
  local b = ns.buy
  if not b then return false end
  if (b.stage == "ready" or b.stage == "confirm") and (b.quoteTotal or b.total) > ns.SpendCap() then
    if b.stage == "confirm" then C_AuctionHouse.CancelCommoditiesPurchase() end
    b.stage = "none"
    ns.Print("Spend limit changed. Check the listing again.")
    ns.RefreshOperationsUI()
    return false
  end
  if b.stage == "ready" and b.commodity then
    C_AuctionHouse.StartCommoditiesPurchase(b.id, b.qty)
    b.stage = "quoting"
  elseif b.stage == "ready" and not b.commodity and b.aid then
    C_AuctionHouse.PlaceBid(b.aid, b.total)               -- that one auction, at exactly its buyout
    b.stage = "done"
    ns.Print(b.qty > 1 and string.format("Bought %d x %s for %s (%s each).", b.qty, nameOf(b.id), ns.Money(b.total), ns.Money(floor(b.total / b.qty)))
      or string.format("Bought %s for %s.", nameOf(b.id), ns.Money(b.total)))
  elseif b.stage == "confirm" then
    C_AuctionHouse.ConfirmCommoditiesPurchase(b.id, b.qty)
    b.stage = "buying"
  elseif b.stage == "moved" then
    C_AuctionHouse.CancelCommoditiesPurchase()
    b.stage = "none"
  else
    return false
  end
  if b.stage == "done" and ns.DropDeal then ns.DropDeal(b.id) end
  ns.RefreshOperationsUI()
  return true
end

-- Hotkey / "Buy top deal": find the top deal, then buy, then confirm (one step per press).
function ns.KeyAction()
  if not ns.ahOpen then ns.Print("Open the auction house first."); return end
  local b = ns.buy
  if b and (b.stage == "ready" or b.stage == "confirm" or b.stage == "moved") then ns.BuyStep(); return end
  if b and (b.stage == "searching" or b.stage == "quoting" or b.stage == "buying") then return end
  if b and (b.stage == "none" or b.stage == "done") and ns.DropDeal then ns.DropDeal(b.id) end
  local d = ns.deals[1]
  if not d then ns.Print("No deals right now. Run a snipe pass first."); return end
  tab = 1
  selected = { id = d.id, maxUnit = d.maxUnit, want = d.qty, data = d }
  ns.Print(string.format("Finding %s (%d x up to %s)... press again to buy.", d.name or nameOf(d.id), d.qty, ns.Money(d.maxUnit)))
  ns.FindForBuy(d.id, d.maxUnit, d.qty)
end

function ns.BindKey(force)
  if not (GetBindingKey and SetBinding) then return end
  if InCombatLockdown and InCombatLockdown() then return end
  if GetBindingKey("GOLDORACLE_ACTION") and not force then return end
  local cur = GetBindingAction("PAGEUP")
  if cur == "" or cur == nil or force then
    SetBinding("PAGEUP", "GOLDORACLE_ACTION")
    if SaveBindings and GetCurrentBindingSet then SaveBindings(GetCurrentBindingSet()) end
    ns.Print("Page Up = Buy top deal (find, then buy, then confirm: one step per press).")
  else
    ns.Print("Page Up is already used for " .. cur .. ". Type /go bindkey to use it for GoldOracle anyway, " ..
      "or choose a key in Key Bindings > AddOns > GoldOracle.")
  end
end

-- Global hooks for Bindings.xml
BINDING_HEADER_GOLDORACLE = "GoldOracle"
BINDING_NAME_GOLDORACLE_ACTION = "Buy top deal (press again to buy, again to confirm)"
BINDING_NAME_GOLDORACLE_SNIPE = "Snipe pass"
function GoldOracle_KeyAction() ns.KeyAction() end
function GoldOracle_KeySnipe() ns.SnipePass() end

local function actionLabel()
  if tab == 3 then return selected and "Cancel auction" or "Select an auction" , selected ~= nil end
  if tab == 5 then return "-", false end
  local b = ns.buy
  if not b or not selected or b.id ~= selected.id then return "Find it first", false end
  if b.stage == "searching" then return "Searching...", false end
  if b.stage == "none" then return "Nothing at that price", false end
  if b.stage == "ready" then
    return b.qty > 1 and string.format("Buy %d for %s (%s each)", b.qty, ns.ShortMoney(b.total), ns.ShortMoney(b.total / b.qty))
      or ("Buy for " .. ns.Money(b.total)), true
  end
  if b.stage == "quoting" then return "Getting price...", false end
  if b.stage == "confirm" then return "Confirm " .. ns.Money(b.quoteTotal), true end
  if b.stage == "moved" then return "Price moved: cancel", true end
  if b.stage == "buying" then return "Buying...", false end
  return "Done", false
end

-- Lists ------------------------------------------------------------------------------
local lists = {}
local tiles = {}
local KIND = {
  vendor = { "vendor", "accent" }, disenchant = { "DE", "accent2" }, blackwater = { "BW", "accent2" },
}
local function kindBadge(d)
  if d.typo then return { badge = "TYPO", color = "bad" } end
  local k = KIND[d.kind]
  if k then return { badge = k[1], color = k[2] } end
  return { badge = "resale", color = "muted" }
end

local function selectItem(it)
  local d = it.data
  selected = { id = d.id, maxUnit = d.maxUnit, want = d.qty, aid = d.aid, repost = d.repost, data = d }
end

local function rowsFor(t)
  local c, items = ns.C, {}
  if t == 1 then
    local top = 0
    for _, d in ipairs(ns.deals) do top = math.max(top, d.score or 0) end
    for _, d in ipairs(ns.deals) do
      items[#items + 1] = { key = d.id .. ":" .. d.kind, itemID = d.id, data = d, title = d.name, cols = {
        name = d.name or nameOf(d.id), kind = kindBadge(d),
        buy = string.format("%s %s(%d)|r", ns.ShortMoney(d.cost or d.qty * d.maxUnit), c.muted, d.qty),
        resell = d.relist and ns.Money(d.relist) or c.muted .. "–|r",
        profit = c.good .. "+" .. ns.Money(d.profit) .. "|r",
        roi = string.format("%s%.0f%%|r", c.good, (d.roi or 0) * 100),
        days = d.days and string.format("~%.1fd", d.days) or c.muted .. "–|r",
        deal = { bar = top > 0 and (d.score or 0) / top or 0, color = d.crash and "warn" or "accent", color2 = d.crash and "warn" or "text" },
      } }
    end
  elseif t == 2 then
    for _, a in ipairs(ns.Cached("arb", 30, ns.Arbitrage)) do
      items[#items + 1] = { key = a.id .. a.dir, itemID = a.id, data = a, title = nameOf(a.id), cols = {
        name = nameOf(a.id), dir = a.dir, buy = ns.Money(a.buy), sell = ns.Money(a.sell),
        gap = string.format("%s+%.0f%%|r", c.good, a.pct * 100),
        listed = c.muted .. ns.Short(a.avail or 0) .. "|r", per = c.muted .. ns.Short(a.perDay) .. "/day|r",
      } }
    end
  elseif t == 3 then
    for _, u in ipairs(ns.Undercuts()) do
      u.maxUnit = nil
      items[#items + 1] = { key = "a" .. u.aid, itemID = u.id, data = u, title = nameOf(u.id), cols = {
        name = nameOf(u.id), qty = "×" .. u.qty, mine = ns.Money(u.mine), low = c.bad .. ns.Money(u.low) .. "|r",
        repost = c.good .. ns.Money(u.repost) .. "|r", how = c.muted .. (u.how or "") .. "|r",
      } }
    end
  elseif t == 4 then
    for _, r in ipairs(ns.Resets()) do
      items[#items + 1] = { key = "r" .. r.id, itemID = r.id, data = r, title = nameOf(r.id), cols = {
        name = nameOf(r.id), units = tostring(r.units), cost = ns.Money(r.cost), relist = ns.Money(r.relist),
        profit = c.good .. "+" .. ns.Money(r.profit) .. "|r", days = string.format("~%.1fd", r.days),
      } }
    end
  else
    for _, sItem in ipairs(ns.BagSellList()) do
      local a = sItem.advice
      local what = a.vendor and { badge = "vendor it", color = "accent" }
        or (a.hold and { badge = "hold", color = "warn" } or { badge = "post " .. ns.Money(a.price), color = "good" })
      items[#items + 1] = { key = "b" .. sItem.id, itemID = sItem.id, data = sItem, title = nameOf(sItem.id), cols = {
        name = nameOf(sItem.id), count = "×" .. sItem.count, value = ns.Money(sItem.total), what = what,
        dur = c.muted .. (a.duration or "") .. "|r",
      } }
    end
  end
  return items
end

local EMPTY = {
  "No deals yet. Open the auction house and press Snipe pass (or do a full scan).",
  "No gaps above your threshold, or no market data yet (run the companion).",
  "None of your auctions are undercut (or press Check my auctions).",
  "No reset candidates. Run a Snipe pass first.",
  "Nothing sellable in your bags.",
}

local HELP = {
  "Ranked by return on gold spent and how fast it resells. Profit is after buying the cheap listings and reselling just under the next listing up, minus cut and deposit. Double-click a deal to find it.",
  "Price gaps between your faction house and Blackwater after the 15%/5% cuts. Mail between your characters takes time; never use Blackwater to move gold to yourself.",
  "Your auctions that someone has undercut. Cancel here, then repost at the suggested price.",
  "Thin markets: buy the cheap listings and relist at the normal price. Needs fresh searches (Snipe pass).",
  "What in your bags is worth selling, where, at what price and for how long.",
}

local function historyCard(id)
  local name = nameOf(id)
  local fs = ns.FlipStats and ns.FlipStats()[name]
  if not fs or fs.n == 0 then return nil end
  local net = fs.net - fs.cost
  local avg = fs.units and string.format("\nAvg held %.1fh", fs.seconds / fs.units / 3600) or ""
  return string.format("%d flip%s · %s%s%s|r total", fs.n, fs.n == 1 and "" or "s", net >= 0 and ns.C.good or ns.C.bad,
    net >= 0 and "+" or "-", ns.Money(math.abs(net))) .. avg
end

local function showDetail()
  local c = ns.C
  local d = tab == 1 and selected and selected.data
  if d and d.cost then
    local ref = d.ref or (ns.RefValue and ns.RefValue(d.id))
    local under = (ref and ref > 0 and d.maxUnit) and (1 - d.maxUnit / ref) or nil
    local rows = {
      { "+" .. ns.Money(d.profit), "good", string.format("profit after the 5%% AH cut if you relist at %s", d.relist and ns.Money(d.relist) or "the normal price") },
    }
    if d.days then
      local mi = ns.MarketInfo and ns.MarketInfo(d.id)
      rows[#rows + 1] = { string.format("~%.1f days", d.days), "muted", "usual time to sell" ..
        ((mi and mi.perDay) and string.format(" %s· about %s sold a day|r", c.muted, ns.Short(mi.perDay)) or "") }
    end
    if d.warning then table.insert(rows, 1, { "Review", "warn", d.warning }) end
    if d.typo and not d.warning then rows[#rows + 1] = { "TYPO", "bad", "Priced at a tenth or less of normal: probably a typo. Be quick." } end
    if d.crash then rows[#rows + 1] = { "careful", "warn", "Several listings are this cheap: the price may be dropping, not a one-off mistake." } end
    for _, n in ipairs(d.notes or {}) do rows[#rows + 1] = { "note", "muted", n } end
    if d.ladder then
      local parts = {}
      for i = 1, math.min(5, #d.ladder) do parts[#parts + 1] = string.format("%s ×%d", ns.Money(d.ladder[i].p), d.ladder[i].q) end
      rows[#rows + 1] = { "listings", "muted", c.muted .. table.concat(parts, " · ") .. "|r" }
    end
    detail:Show({
      itemID = d.id, name = d.name or nameOf(d.id),
      badge = d.warning and "REVIEW" or d.typo and "TYPO" or "GOOD DEAL", badgeRole = d.warning and "warn" or d.typo and "bad" or "good",
      line = string.format("Buy %d for %s %s(up to %s each)|r%s%s", d.qty, ns.Money(d.cost or d.qty * d.maxUnit), c.muted, ns.Money(d.maxUnit),
        ref and (c.muted .. " · normally|r " .. ns.Money(ref)) or "",
        under and string.format(" %s·|r %s%.0f%% under|r", c.muted, c.good, under * 100) or ""),
      rows = rows,
      sideTitle = "Your history with it", sideText = historyCard(d.id) or (c.muted .. "You haven't flipped it yet.|r"),
    })
  elseif selected then
    local a = ns.PostAdvice(selected.id)
    local rows = {}
    local ref, src = ns.RefValue(selected.id)
    if ref then rows[#rows + 1] = { "normal", "muted", ns.Money(ref) .. c.muted .. " (" .. src .. ")|r" } end
    local sell = ns.SellLine(selected.id)
    if sell then rows[#rows + 1] = { "market", "accent2", sell } end
    if a then
      rows[#rows + 1] = { "sell at", "good", ns.Money(a.price) .. (a.duration and (c.muted .. " · " .. a.duration .. "|r") or "") }
      for _, n in ipairs(a.notes) do rows[#rows + 1] = { "note", "muted", n } end
    end
    detail:Show({ itemID = selected.id, name = nameOf(selected.id), line = c.muted .. HELP[tab] .. "|r", rows = rows,
      sideTitle = historyCard(selected.id) and "Your history with it" or nil, sideText = historyCard(selected.id) })
  else
    detail:Show({ help = c.muted .. HELP[tab] .. "|r" })
  end
end

local function spentToday()
  local from = ns.Now() - (ns.Now() % 86400)
  local s = 0
  for _, e in ipairs(ns.db.ledger.events) do
    if e.type == "bought" and (e.t or 0) >= from then s = s + (e.cost or 0) end
  end
  return s
end

local function flipWeek()
  local from = ns.Now() - 7 * 86400
  local net, n, good = 0, 0, 0
  for _, e in ipairs(ns.db.ledger.events) do
    if e.type == "sold" and e.strat == "flipped" and (e.t or 0) >= from then
      local p = (e.net or 0) - (e.cost or 0)
      net = net + p; n = n + 1; if p > 0 then good = good + 1 end
    end
  end
  return net, n, good
end

function ns.RefreshOperationsUI()
  if not win or not win:IsShown() then return end
  local c = ns.C
  win.seg:Select(tab)
  for i, l in ipairs(lists) do l.frame:SetShown(i == tab) end
  local L = lists[tab]
  L:SetItems(rowsFor(tab), EMPTY[tab])
  if selected and not L:GetSelected() then selected = nil end
  showDetail()
  win.seg:SetCount(1, #ns.deals)
  win.seg:SetCount(2, #ns.Cached("arb", 30, ns.Arbitrage))
  win.seg:SetCount(3, #ns.Undercuts())
  -- tiles
  local best = ns.deals[1]
  tiles.deals.value:SetText((#ns.deals > 0 and c.good or c.muted) .. #ns.deals .. "|r")
  tiles.deals.sub:SetText(best and string.format("best: %s +%s", best.name or nameOf(best.id), ns.Money(best.profit)) or "open the AH, press Snipe pass")
  local spent = spentToday()
  tiles.spent.value:SetText(spent > 0 and ns.Money(spent) or (c.muted .. "nothing yet|r"))
  tiles.spent.sub:SetText("cap per purchase " .. ns.Money(ns.SpendCap()))
  local net, n, good = flipWeek()
  tiles.flips.value:SetText(n > 0 and string.format("%s%s%s|r", net >= 0 and c.good or c.bad, net >= 0 and "+" or "-", ns.Money(math.abs(net))) or c.muted .. "—|r")
  tiles.flips.sub:SetText(n > 0 and string.format("%d flip%s · %d paid off", n, n == 1 and "" or "s", good) or "no flips sold this week")
  local lp = ns.lastPass
  if lp then
    local m = math.floor((ns.Now() - lp.t) / 60)
    tiles.last.value:SetText(m < 1 and "just now" or (m < 60 and (m .. " min ago") or (math.floor(m / 60) .. " h ago")))
    tiles.last.sub:SetText(string.format("%s · %d items%s", string.lower(lp.label or "scan"), lp.items or 0, lp.secs and string.format(" · %.0fs", lp.secs) or ""))
  else
    tiles.last.value:SetText(c.muted .. "not yet|r")
    tiles.last.sub:SetText(ns.ahOpen and "press Snipe pass" or "open the auction house")
  end
  -- buttons
  leftBtn:SetText(({ "Snipe pass", "Snipe pass", "Check my auctions", "Snipe pass", "Refresh" })[tab]); leftBtn:FitWidth(30)
  findBtn:SetShown(tab == 1 or tab == 2 or tab == 4)
  topBtn:SetShown(tab == 1); setBtn:SetShown(tab == 1)
  local label, enabled = actionLabel()
  actBtn:SetText(label); actBtn:FitWidth(36)
  actBtn:SetEnabled(enabled)
  actBtn:SetShown(tab ~= 5)
  win.footer:Set({
    { dot = ns.ahOpen and "good" or "muted", text = ns.ahOpen and "Auction house open" or "Auction house closed" },
    { dot = "accent", text = "Each press is one step: find, buy, confirm" },
  }, "Double-click a row to find it")
end

local function findSelected()
  if selected and selected.maxUnit then ns.FindForBuy(selected.id, selected.maxUnit, selected.want)
  else ns.Print("Select a row first.") end
end

local function menuFor(it)
  local d = it.data
  local entries = {}
  if tab == 1 or tab == 2 or tab == 4 then
    entries[#entries + 1] = { text = "Find on the auction house", disabled = not ns.ahOpen, func = function() selectItem(it); findSelected() end }
  end
  if tab == 1 then
    entries[#entries + 1] = { text = "Ignore this deal", func = function() ns.DropDeal(d.id); selected = nil; ns.RefreshOperationsUI() end }
  end
  if tab == 3 then
    -- the cancel is the first thing this click does (protected call)
    entries[#entries + 1] = { text = "Cancel this auction", func = function()
      C_AuctionHouse.CancelAuction(d.aid)
      ns.Print("Cancel requested for " .. nameOf(d.id) .. ". Repost at " .. ns.Money(d.repost) .. ".")
      C_Timer.After(1, ns.QueryOwned)
    end }
  end
  entries[#entries + 1] = { text = "Explain the forecast", func = function() SlashCmdList.GOLDORACLE("explain " .. it.itemID) end }
  if it.itemID and ns.Predict then
    entries[#entries + 1] = { text = "Price chart", func = function() ns.ShowChart(ns.Predict(it.itemID)) end }
  end
  if ns.ModuleOn("alerts") then
    entries[#entries + 1] = { text = "Price alert at this price", func = function()
      local p = d.maxUnit or d.low or d.buy or ns.CurrentPrice(it.itemID)
      if p then ns.AddAlert(it.itemID, "<", math.floor(p) + 1) end
    end }
  end
  return entries, it.title
end

local COLS = {
  { { key = "name", label = "Item", w = 198 }, { key = "kind", label = "Type", w = 66 }, { key = "buy", label = "You pay", w = 116, justify = "RIGHT" },
    { key = "resell", label = "Resell at", w = 84, justify = "RIGHT" }, { key = "profit", label = "Profit", w = 84, justify = "RIGHT" },
    { key = "roi", label = "Return", w = 58, justify = "RIGHT" }, { key = "days", label = "Sells in", w = 58, justify = "RIGHT" },
    { key = "deal", label = "Deal", w = 84, padL = 14 } },
  { { key = "name", label = "Item", w = 210 }, { key = "dir", label = "Direction", w = 190 }, { key = "buy", label = "Buy", w = 90, justify = "RIGHT" },
    { key = "sell", label = "Sell", w = 90, justify = "RIGHT" }, { key = "gap", label = "Gap", w = 60, justify = "RIGHT" },
    { key = "listed", label = "Listed", w = 60, justify = "RIGHT" }, { key = "per", label = "Sales", w = 80, justify = "RIGHT" } },
  { { key = "name", label = "Item", w = 230 }, { key = "qty", label = "Qty", w = 50, justify = "RIGHT" }, { key = "mine", label = "Yours", w = 100, justify = "RIGHT" },
    { key = "low", label = "Lowest", w = 100, justify = "RIGHT" }, { key = "repost", label = "Repost at", w = 100, justify = "RIGHT" },
    { key = "how", label = "Seen", w = 120 } },
  { { key = "name", label = "Item", w = 230 }, { key = "units", label = "Units", w = 60, justify = "RIGHT" }, { key = "cost", label = "Cost", w = 100, justify = "RIGHT" },
    { key = "relist", label = "Relist at", w = 100, justify = "RIGHT" }, { key = "profit", label = "Profit", w = 100, justify = "RIGHT" },
    { key = "days", label = "Sells in", w = 70, justify = "RIGHT" } },
  { { key = "name", label = "Item", w = 250 }, { key = "count", label = "Count", w = 60, justify = "RIGHT" }, { key = "value", label = "Worth", w = 110, justify = "RIGHT" },
    { key = "what", label = "Advice", w = 200 }, { key = "dur", label = "Duration", w = 90 } },
}

local function build()
  win = ns.Window("GoldOracleOperations", "operations", "snipes, arbitrage, undercuts")
  local top = win.top
  local gap = 8
  local w = (ns.WIN_W - 24 - gap * 3) / 4
  local th = 74
  tiles.deals = ns.Tile(win, 12, top, w, "Deals found", "good", th)
  tiles.spent = ns.Tile(win, 12 + (w + gap), top, w, "Spent today", "accent", th)
  tiles.flips = ns.Tile(win, 12 + (w + gap) * 2, top, w, "Flip results · 7 days", "accent2", th)
  tiles.last = ns.Tile(win, 12 + (w + gap) * 3, top, w, "Last snipe pass", "muted", th)
  ns.SetTip(tiles.deals, "Deals", "Underpriced listings found by the last snipe pass or full scan.")
  ns.SetTip(tiles.spent, "Spent today", "Auction house purchases today (from the Ledger).")
  ns.SetTip(tiles.flips, "Flip results", "Profit from things you bought to resell and sold this week.")
  ns.SetTip(tiles.last, "Last snipe pass", "When deals were last searched for.")

  local y = top - th - 10
  local segItems = {}
  for i, name in ipairs(TABS) do segItems[#segItems + 1] = { key = i, label = name } end
  win.seg = ns.Seg(win, segItems, function(i) tab = i; selected = nil; ns.RefreshOperationsUI() end, { h = 32, pad = 26 })
  win.seg:SetPoint("TOPLEFT", 12, y)
  tabBtns = win.seg.btns

  for i = 1, #TABS do
    local lastClick, lastKey = 0, nil
    lists[i] = ns.RowList(win, 12, y - 40, ns.WIN_W - 24, {
      rows = 8, icon = true, cols = COLS[i],
      onSelect = function(it)
        selectItem(it)
        local now = GetTime()
        if i ~= 3 and i ~= 5 and lastKey == it.key and now - lastClick < 0.4 then findSelected() end
        lastClick, lastKey = now, it.key
        ns.RefreshOperationsUI()
      end,
      menu = menuFor,
    })
    lists[i].frame:Hide()
  end

  detail = ns.DetailPanel(win)
  detail:SetPoint("TOPLEFT", 12, y - 40 - lists[1]:Height() - 12)
  detail:SetPoint("BOTTOMRIGHT", -12, ns.FOOT_H + 50)

  leftBtn = ns.Button(win, "", 150, 30, nil, "Scan", "Snipe pass: looks for deals. On Undercuts: re-checks your auctions.")
  leftBtn:SetPoint("BOTTOMLEFT", 12, ns.FOOT_H + 10)
  leftBtn:SetScript("OnClick", function()
    if tab == 3 then ns.QueryOwned()
    elseif tab == 5 then ns.RefreshOperationsUI()
    else ns.SnipePass() end
  end)

  findBtn = ns.Button(win, "Find on AH", 120, 30, nil, "Find on AH", "Searches the selected item so you can buy it. Double-click a row does the same.")
  findBtn:FitWidth(30)
  findBtn:SetPoint("LEFT", leftBtn, "RIGHT", 6, 0)
  topBtn = ns.Button(win, "Buy top deal   PgUp", 170, 30, nil, "Buy top deal (Page Up)", "Each press is one step: find, buy, confirm.")
  topBtn:FitWidth(30)
  topBtn:SetPoint("LEFT", findBtn, "RIGHT", 6, 0)
  topBtn:SetScript("OnClick", function() ns.KeyAction() end)
  setBtn = ns.Button(win, "Sniper settings", 130, 30)
  setBtn:FitWidth(30)
  setBtn:SetPoint("LEFT", topBtn, "RIGHT", 6, 0)
  setBtn:SetScript("OnClick", function() ns.ToggleSniperSettings() end)
  findBtn:SetScript("OnClick", findSelected)

  actBtn = ns.Button(win, "", 230, 30, "primary")
  actBtn:SetPoint("BOTTOMRIGHT", -12, ns.FOOT_H + 10)
  actBtn:SetScript("OnClick", onAction)
end

-- for tests and the layout preview: pick a tab and select its n-th row
function ns.OperationsSelect(t, n)
  tab = t or tab
  ns.RefreshOperationsUI()
  local L = lists[tab]
  local it = L and L.items[n or 1]
  if it then L.selected = it.key; selectItem(it); ns.RefreshOperationsUI() end
end

function ns.ToggleOperations()
  if not win then build() end
  if win:IsShown() then win:Hide() else win:Show(); ns.RefreshOperationsUI() end
end

-- Sniper settings ----------------------------------------------------------------------
local sdlg, sw
function ns.RefreshSniperSettings()
  if not sdlg then return end
  local o = ns.OpsOpts()
  sw.smart:SetChecked(o.smartPass); sw.learn:SetChecked(o.learn)
  sw.sound:SetChecked(o.dealSound); sw.typo:SetChecked(o.typoAlert)
  sw.pct:SetText(string.format("%.0f", o.snipePct * 100)); sw.cap:SetText(tostring(math.floor(o.spendCap / 10000)))
  sw.share:SetText(string.format("%.0f", (o.goldShare or 0) * 100)); sw.profit:SetText(string.format("%g", o.minProfit / 10000))
end

function ns.ToggleSniperSettings()
  if not sdlg then
    sdlg = ns.DialogFrame("GoldOracleSniper", 500, 552, "Sniper settings")
    sw = {}
    local o = ns.OpsOpts()
    local y = -60
    local function check(key, field, label, desc)
      local row = ns.Panel(sdlg, { radius = 12 })
      row:SetPoint("TOPLEFT", 16, y); row:SetPoint("TOPRIGHT", sdlg, "TOPRIGHT", -16, y); row:SetHeight(54)
      local tg = ns.Toggle(row, function(on) o[field] = on end)
      tg:SetPoint("LEFT", 14, 0)
      local n = ns.Text(row, "GoldOracleFont_Header"); n:SetPoint("TOPLEFT", 62, -9); n:SetText(label)
      local d = ns.Text(row, "GoldOracleFont_Muted"); d:SetPoint("TOPLEFT", 62, -29); d:SetPoint("TOPRIGHT", -12, -29)
      d:SetJustifyH("LEFT"); d:SetWordWrap(false); d:SetText(desc)
      sw[key] = tg; y = y - 62
    end
    check("smart", "smartPass", "Smart snipe pass", "Check items that produced deals first; mostly skip items that never do.")
    check("learn", "learn", "Learn from my results", "Stricter on items whose flips lost money, looser where they paid well.")
    check("sound", "dealSound", "Sound on a new deal", "Plays a sound when the top deal changes.")
    check("typo", "typoAlert", "Loud alert on typo listings", "Raid-warning sound and a message for listings at 1/10 of normal or less.")
    ns.Section(sdlg, "Limits", 16, y - 6)
    y = y - 34
    local function num(key, label, unit, col, row, apply)
      local x = 16 + (col - 1) * 238
      local yy = y - (row - 1) * 54
      local l = ns.Text(sdlg, "GoldOracleFont_Small"); l:SetPoint("TOPLEFT", x + 2, yy); l:SetText(string.upper(label))
      local e = ns.EditBox(sdlg, 220, 30); e:SetPoint("TOPLEFT", x, yy - 16)
      local u = ns.Text(e, "GoldOracleFont_Muted"); u:SetPoint("RIGHT", -10, 0); u:SetText(unit)
      local function commit(self) local v = tonumber(self:GetText()); if v and v >= 0 then apply(v) end; self:ClearFocus(); ns.RefreshSniperSettings() end
      e:SetScript("OnEnterPressed", commit); e:HookScript("OnEditFocusLost", commit)
      sw[key] = e
    end
    num("pct", "Flag at % under normal", "%", 1, 1, function(v) o.snipePct = math.min(0.9, v / 100) end)
    num("cap", "Spend cap per purchase", "gold", 2, 1, function(v) o.spendCap = v * 10000 end)
    num("share", "Max share of my gold", "% · 0 = off", 1, 2, function(v) o.goldShare = math.min(1, v / 100) end)
    num("profit", "Minimum profit", "gold", 2, 2, function(v) o.minProfit = v * 10000 end)
    local keyCard = ns.Panel(sdlg, { radius = 12 })
    keyCard:SetPoint("BOTTOMLEFT", 16, 16); keyCard:SetPoint("BOTTOMRIGHT", -16, 16); keyCard:SetHeight(52)
    local kb = CreateFrame("Frame", nil, keyCard); kb:SetSize(44, 20); kb:SetPoint("TOPLEFT", 12, -9)
    kb.box = ns.Box(kb, { radius = 6, fill = "input", border = "btnBorder" })
    local kt = ns.Text(kb, "GoldOracleFont_Small"); kt:SetPoint("CENTER"); kt:SetText("PgUp")
    local key = ns.Text(keyCard, "GoldOracleFont_Body"); key:SetPoint("TOPLEFT", 64, -10); key:SetPoint("TOPRIGHT", -12, -10)
    key:SetJustifyH("LEFT"); key:SetSpacing(2)
    key:SetText("Buy top deal. Each press is one step: find, buy, confirm. Change it in Key Bindings › AddOns › GoldOracle.")
    sdlg:Hide()
  end
  if sdlg:IsShown() then sdlg:Hide() else sdlg:Show(); ns.RefreshSniperSettings() end
end
