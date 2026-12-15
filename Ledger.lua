-- GoldOracle: sales ledger for all your characters.
-- Reads auction-house mail (sold, bought, expired, cancelled), records your posts,
-- and works out what each sale earned and which strategy it came from:
--   flipped = bought on the auction house, crafted = you made it, looted = farmed or dropped.
local _, ns = ...

local DAY = 86400
local MAX_EVENTS = 4000

local function charName()
  local name = UnitName and UnitName("player") or "?"
  local fac = UnitFactionGroup and UnitFactionGroup("player") or ""
  return name .. (fac ~= "" and (" (" .. fac .. ")") or "")
end

local function pattern(fmt, fallback)
  fmt = fmt or fallback
  local a, b = fmt:match("^(.-)%%s(.*)$")
  if not a then return nil end
  local esc = function(x) return (x:gsub("([%(%)%.%+%-%*%?%[%]%^%$%%])", "%%%1")) end
  return "^" .. esc(a) .. "(.+)" .. esc(b) .. "$"
end

local PAT = {}
local function buildPatterns()
  PAT.sold      = pattern(AUCTION_SOLD_MAIL_SUBJECT, "Auction successful: %s")
  PAT.won       = pattern(AUCTION_WON_MAIL_SUBJECT, "Auction won: %s")
  PAT.expired   = pattern(AUCTION_EXPIRED_MAIL_SUBJECT, "Auction expired: %s")
  PAT.cancelled = pattern(AUCTION_REMOVED_MAIL_SUBJECT, "Auction cancelled: %s")
  PAT.outbid    = pattern(AUCTION_OUTBID_MAIL_SUBJECT, "Outbid on %s")
end

local function L() return ns.db.ledger end

local function idFor(name)
  if not name then return nil end
  ns.BuildNameIndex()
  local e = ns.nameByLower and ns.nameByLower[string.lower(name)]
  return e and e.id
end

local function addEvent(ev)
  ev.t = ev.t or ns.Now()
  ev.char = ev.char or charName()
  local list = L().events
  list[#list + 1] = ev
  if ns.ClearCache then ns.ClearCache("ledger30") end
  while #list > MAX_EVENTS do table.remove(list, 1) end
end

-- Stock you hold, by where it came from. Sales use bought stock first (so flips show
-- their real profit), then crafted, then looted.
function ns.LedgerAcquire(name, how, qty, cost)
  if not name or not qty or qty <= 0 then return end
  local b = L().stock[name] or { bought = 0, cost = 0, crafted = 0, looted = 0 }
  if how == "bought" then b.bought = b.bought + qty; b.cost = b.cost + (cost or 0)
  elseif how == "crafted" then b.crafted = b.crafted + qty
  else b.looted = b.looted + qty end
  L().stock[name] = b
end

local function consume(name, qty)
  local b = L().stock[name]
  local out = {}
  if not b then out[#out + 1] = { strat = "unknown", qty = qty, cost = 0 }; return out end
  local left = qty
  if b.bought > 0 then
    local take = math.min(left, b.bought)
    local unitCost = b.cost / b.bought
    out[#out + 1] = { strat = "flipped", qty = take, cost = unitCost * take }
    b.bought = b.bought - take; b.cost = b.cost - unitCost * take; left = left - take
  end
  for _, k in ipairs({ "crafted", "looted" }) do
    if left > 0 and b[k] > 0 then
      local take = math.min(left, b[k])
      out[#out + 1] = { strat = k, qty = take, cost = 0 }
      b[k] = b[k] - take; left = left - take
    end
  end
  if left > 0 then out[#out + 1] = { strat = "unknown", qty = left, cost = 0 } end
  return out
end

-- Mail -------------------------------------------------------------------------------
-- Mail has no ID, so each one is keyed by subject, money and its estimated arrival hour.
local function mailKey(subject, money, daysLeft)
  local arrival = ns.Now() - (30 - (daysLeft or 30)) * DAY
  return subject .. "|" .. tostring(money or 0), math.floor(arrival / 3600)
end

local function seen(key, hour)
  local s = L().mailSeen
  return s[key .. "|" .. hour] or s[key .. "|" .. (hour - 1)] or s[key .. "|" .. (hour + 1)]
end

-- GetInboxInvoiceInfo returns: invoiceType, itemName, playerName, bid, buyout, deposit,
-- consignment, moneyDelay, etaHour, etaMin, count, commerceAuction. Count is the 11th.
-- If the count is missing, use "(N)" from the subject, else 1.
local function invoice(i, subjectName)
  local _, itemName, player, bid, buyout, _, cut, _, _, _, count = GetInboxInvoiceInfo(i)
  local fromSubject = subjectName and tonumber(subjectName:match("%((%d+)%)%s*$"))
  local name = itemName or (subjectName and subjectName:gsub("%s*%(%d+%)%s*$", ""))
  count = tonumber(count)
  if not count or count < 1 then count = fromSubject or 1 end
  return name, count, bid or 0, buyout or 0, cut or 0, player
end

function ns.ScanMail()
  if not GetInboxNumItems then return end
  if not PAT.sold then buildPatterns() end
  local n = GetInboxNumItems()
  local added = 0
  for i = 1, n do
    local _, _, _, subject, money, _, daysLeft = GetInboxHeaderInfo(i)
    if subject then
      local key, hour = mailKey(subject, money, daysLeft)
      if not seen(key, hour) then
        local handled = false
        local name = subject:match(PAT.sold)
        if name then
          local itemName, count, bid, buyout, cut, buyer = invoice(i, name)
          local gross = (buyout > 0) and buyout or bid
          local net = (money and money > 0) and money or (gross - cut)
          local cost, parts = 0, consume(itemName, count)
          for _, p in ipairs(parts) do
            cost = cost + p.cost
            addEvent({ type = "sold", name = itemName, id = idFor(itemName), qty = p.qty,
              gross = gross * p.qty / count, cut = cut * p.qty / count,
              net = net * p.qty / count, cost = p.cost, strat = p.strat, buyer = buyer })
          end
          handled = true
        end
        name = not handled and subject:match(PAT.won)
        if name then
          local itemName, count, bid, buyout = invoice(i, name)
          local paid = (buyout > 0) and buyout or bid
          addEvent({ type = "bought", name = itemName, id = idFor(itemName), qty = count, cost = paid })
          ns.LedgerAcquire(itemName, "bought", count, paid)
          handled = true
        end
        for _, kind in ipairs({ "expired", "cancelled" }) do
          name = not handled and subject:match(PAT[kind])
          if name then
            local itemName, itemID, _, count = GetInboxItem(i, 1)
            addEvent({ type = kind, name = itemName or name, id = itemID or idFor(name), qty = count or 1 })
            handled = true
          end
        end
        if handled then
          L().mailSeen[key .. "|" .. hour] = ns.Now()
          added = added + 1
        end
      end
    end
  end
  -- forget mail keys older than 35 days
  local cutoff = ns.Now() - 35 * DAY
  for k, t in pairs(L().mailSeen) do if t < cutoff then L().mailSeen[k] = nil end end
  if added > 0 then
    ns.Print(string.format("Ledger: %d auction mail(s) recorded. /go ledger", added))
    if ns.RefreshLedgerUI then ns.RefreshLedgerUI() end
  end
end

-- Posts ------------------------------------------------------------------------------
local function itemNameFromLocation(loc)
  local ok, id = pcall(C_Item.GetItemID, loc)
  if not ok or not id then return nil, nil end
  local name = ns.ItemName(id)
  if (not name or name == "") and C_Item.GetItemNameByID then name = C_Item.GetItemNameByID(id) end
  if name == "" then name = nil end      -- not loaded yet: the ledger fills it in from the id later
  return name, id
end

function ns.HookPosts()
  if not (hooksecurefunc and C_AuctionHouse) then return end
  if C_AuctionHouse.PostCommodity then
    hooksecurefunc(C_AuctionHouse, "PostCommodity", function(loc, duration, quantity, unitPrice)
      local name, id = itemNameFromLocation(loc)
      if name or id then addEvent({ type = "posted", name = name, id = id, qty = quantity or 1, price = unitPrice }) end
    end)
  end
  if C_AuctionHouse.PostItem then
    hooksecurefunc(C_AuctionHouse, "PostItem", function(loc, duration, quantity, bid, buyout)
      local name, id = itemNameFromLocation(loc)
      if name or id then addEvent({ type = "posted", name = name, id = id, qty = quantity or 1, price = buyout or bid }) end
    end)
  end
end

-- Loot and crafting feed the stock buckets.
function ns.LedgerOnLoot(msg)
  if type(msg) ~= "string" then return end
  pcall(function()
    local created = LOOT_ITEM_CREATED_SELF and LOOT_ITEM_CREATED_SELF:match("^(.-)%%s") or "You create: "
    local looted = LOOT_ITEM_SELF and LOOT_ITEM_SELF:match("^(.-)%%s") or "You receive loot: "
    local how
    if msg:sub(1, #created) == created then how = "crafted"
    elseif msg:sub(1, #looted) == looted then how = "looted" end
    if not how then return end
    local name = msg:match("%[(.-)%]")
    local n = tonumber(msg:match("x(%d+)%.?%s*$")) or 1
    if name then ns.LedgerAcquire(name, how, n, 0) end
  end)
end

-- Reports ----------------------------------------------------------------------------
-- An entry's item name; entries saved before the name was loaded get it from the id
-- (and keep it, so it only has to be looked up once).
local function entryName(e)
  if e.name and e.name ~= "" then return e.name end
  local n = e.id and (ns.ItemName(e.id) or (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(e.id)))
  if n and n ~= "" then e.name = n; return n end
  return e.id and ("item " .. e.id) or "unknown item"
end
function ns.LedgerReport(days)
  local from = days and (ns.Now() - days * DAY) or 0
  local r = { income = 0, cut = 0, spent = 0, profit = 0, byStrat = {}, byChar = {}, items = {} }
  local function item(name)
    local it = r.items[name]
    if not it then
      it = { name = name, sold = 0, net = 0, cost = 0, posted = 0, expired = 0, cancelled = 0, bought = 0 }
      r.items[name] = it
    end
    return it
  end
  for _, e in ipairs(L().events) do
    if e.t >= from then
      local it = item(entryName(e))
      it.id = it.id or e.id
      local ch = r.byChar[e.char] or { net = 0, spent = 0 }
      r.byChar[e.char] = ch
      if e.type == "sold" then
        r.income = r.income + e.net; r.cut = r.cut + (e.cut or 0)
        it.sold = it.sold + e.qty; it.net = it.net + e.net; it.cost = it.cost + (e.cost or 0)
        local st = r.byStrat[e.strat] or { net = 0, cost = 0, qty = 0 }
        st.net = st.net + e.net; st.cost = st.cost + (e.cost or 0); st.qty = st.qty + e.qty
        r.byStrat[e.strat] = st
        ch.net = ch.net + e.net
      elseif e.type == "bought" then
        r.spent = r.spent + (e.cost or 0); it.bought = it.bought + e.qty; ch.spent = ch.spent + (e.cost or 0)
      elseif e.type == "posted" then it.posted = it.posted + e.qty
      elseif e.type == "expired" then it.expired = it.expired + e.qty
      elseif e.type == "cancelled" then it.cancelled = it.cancelled + e.qty end
    end
  end
  r.profit = r.income - r.spent
  return r
end

-- Your own sell-through for one item over 30 days: share of what left the AH that sold.
function ns.MySellThrough(name)
  if not name then return nil end
  local it = ns.Cached("ledger30", 20, ns.LedgerReport, 30).items[name]
  if not it then return nil end
  local out = it.sold + it.expired + it.cancelled
  if out == 0 then return nil end
  return it.sold / out, it.sold, out
end

local STRAT = { flipped = "Flipping", crafted = "Crafting", looted = "Farming / loot", unknown = "Older stock" }

function ns.LedgerLines(days)
  local r = ns.LedgerReport(days)
  local out = {}
  out[#out + 1] = string.format("|cffffc84d%s|r", days and ("Last " .. days .. " days") or "All time")
  out[#out + 1] = string.format("Sales after cut: |cffffffff%s|r   Spent buying: %s   Net: |cff66e07a%s|r   (AH cut paid: %s)",
    ns.Money(r.income), ns.Money(r.spent), ns.Money(r.profit), ns.Money(r.cut))
  out[#out + 1] = " "
  out[#out + 1] = "|cffffc84dBy strategy|r"
  for k, st in pairs(r.byStrat) do
    local profit = st.net - st.cost
    out[#out + 1] = string.format("  %s: %s from %d sold%s", STRAT[k] or k, ns.Money(profit), st.qty,
      st.cost > 0 and string.format(" (after %s cost)", ns.Money(st.cost)) or "")
  end
  out[#out + 1] = " "
  out[#out + 1] = "|cffffc84dBy character|r"
  for name, ch in pairs(r.byChar) do
    if ch.net > 0 or ch.spent > 0 then
      out[#out + 1] = string.format("  %s: sold %s, bought %s", name, ns.Money(ch.net), ns.Money(ch.spent))
    end
  end
  local list = {}
  for _, it in pairs(r.items) do list[#list + 1] = it end
  table.sort(list, function(a, b) return (a.net - a.cost) > (b.net - b.cost) end)
  out[#out + 1] = " "
  out[#out + 1] = "|cffffc84dTop items|r  (profit, sold, your sell-through)"
  for i = 1, math.min(12, #list) do
    local it = list[i]
    local left = it.sold + it.expired + it.cancelled
    local st = left > 0 and string.format("%.0f%%", it.sold / left * 100) or "-"
    out[#out + 1] = string.format("  %s: %s, %d sold, %s", it.name, ns.Money(it.net - it.cost), it.sold, st)
  end
  if #list == 0 then out[#out + 1] = "  Nothing yet. Open your mailbox after auctions sell, expire or are won." end
  return out
end

-- Ledger page ------------------------------------------------------------------------
-- Tiles: money in, money out, net, net worth. Three views: Overview (by category, like a
-- bank statement summary), Transactions (every change to your gold), Auction items (what
-- sold, for how much, and what it cost you). Net worth chart along the bottom.
local win, tiles, chips, views, view, range = nil, {}, {}, {}, "overview", 7
local ovRows, txList, itemList, chart, hint

local function money(c, sign)
  if not c then return "-" end
  local col = (c > 0 and ns.C.good) or (c < 0 and ns.C.bad) or ns.C.muted
  return col .. (sign and (c > 0 and "+" or c < 0 and "-" or "") or "") .. ns.Money(math.abs(c)) .. "|r"
end

local HINTS = {
  overview = "Every change to your gold on all characters, by what you were doing at the time. Auction sales are split by what you sold.",
  tx = "Newest first. Category is worked out from where you were: vendor, mailbox, auction house, trade, flight master, trainer, loot, quest.",
  items = "Earned: what you got after the 5% auction cut.  Cost: what you paid, for items you bought to resell.  Sold rate: sold out of everything that left the auction house.",
}

local function buildOverview(parent, x, y, w, h)
  local f = CreateFrame("Frame", nil, parent)
  f:SetPoint("TOPLEFT", x, y); f:SetSize(w, h)
  local rh = ns.RowH()
  local colW = math.floor((w - 20) / 2)
  local rowsPer = math.max(3, math.floor((h - rh - 6) / rh))
  ovRows = { ["in"] = {}, out = {} }
  for side, cx in pairs({ ["in"] = 0, out = colW + 20 }) do
    local head = ns.Text(f, "GoldOracleFont_Header"); head:SetPoint("TOPLEFT", cx, 0)
    ovRows[side].head = head
    for r = 1, rowsPer do
      local yy = -rh - 4 - (r - 1) * rh
      local bar = f:CreateTexture(nil, "BACKGROUND")
      bar:SetPoint("TOPLEFT", cx, yy - 2); bar:SetHeight(rh - 4); bar:SetWidth(1)
      local lab = ns.Text(f, "GoldOracleFont_Body"); lab:SetPoint("TOPLEFT", cx + 6, yy - 3)
      local val = ns.Text(f, "GoldOracleFont_Body"); val:SetPoint("TOPRIGHT", f, "TOPLEFT", cx + colW - 6, yy - 3)
      val:SetJustifyH("RIGHT")
      ovRows[side][r] = { bar = bar, lab = lab, val = val }
    end
  end
  ovRows.colW = colW
  return f
end

local function refreshOverview(sum)
  local C = ns.C
  for _, side in ipairs({ "in", "out" }) do
    local list = {}
    for _, c in ipairs(ns.MoneyCats) do
      local v = sum.cats[c.key]
      if c.side == side and v and v ~= 0 then list[#list + 1] = { label = c.label, v = math.abs(v) } end
    end
    table.sort(list, function(a, b) return a.v > b.v end)
    local total = side == "in" and sum.inTotal or sum.outTotal
    local rows = ovRows[side]
    rows.head:SetText((side == "in" and "Money in  " or "Money out  ") .. money(side == "in" and total or -total, true))
    local col = side == "in" and ns.Skin.good or ns.Skin.bad
    for r, row in ipairs(rows) do
      local e = list[r]
      if r == #rows and #list > #rows then    -- fold what doesn't fit into one line
        local rest = 0
        for k = r, #list do rest = rest + list[k].v end
        e = { label = (#list - r + 1) .. " more", v = rest }
      end
      if e then
        local share = total > 0 and e.v / total or 0
        row.bar:SetWidth(math.max(1, (ovRows.colW) * share))
        row.bar:SetColorTexture(col[1], col[2], col[3], 0.22)
        row.lab:SetText(e.label .. C.muted .. string.format("  %d%%|r", math.floor(share * 100 + 0.5)))
        row.val:SetText(ns.Money(e.v))
        row.bar:Show(); row.lab:Show(); row.val:Show()
      else
        row.bar:Hide(); row.lab:Hide(); row.val:Hide()
      end
    end
    if #list == 0 then
      rows[1].lab:SetText(C.muted .. (side == "in" and "Nothing yet." or "Nothing yet.") .. "|r"); rows[1].lab:Show()
    end
  end
end

local function txItems()
  local from = range and (ns.Now() - range * 86400) or 0
  local out, tx = {}, ns.MoneyTransactions(from)
  for i = #tx, 1, -1 do
    local x = tx[i]
    local cat = ns.MoneyCatByKey[x.cat]
    out[#out + 1] = { key = i, title = cat and cat.label or x.cat, cols = {
      when = date("%a %d %b %H:%M", x.t), char = x.char or "?", cat = cat and cat.label or x.cat,
      amt = money(x.amt, true), note = ns.C.muted .. (x.note or "") .. "|r" } }
  end
  return out
end

local function itemItems()
  local r = ns.LedgerReport(range)
  local list = {}
  for _, it in pairs(r.items) do
    if it.sold > 0 or it.bought > 0 or it.expired > 0 or it.cancelled > 0 then list[#list + 1] = it end
  end
  table.sort(list, function(a, b) return (a.net - a.cost) > (b.net - b.cost) end)
  local out = {}
  for _, it in ipairs(list) do
    local left = it.sold + it.expired + it.cancelled
    local e = ns.nameByLower and ns.nameByLower[string.lower(it.name)]
    out[#out + 1] = { key = it.name, itemID = it.id or (e and e.id), title = it.name, cols = {
      name = it.name, sold = tostring(it.sold), earned = money(it.net), cost = it.cost > 0 and ns.Money(it.cost) or "-",
      profit = money(it.net - it.cost, true), rate = left > 0 and string.format("%.0f%%", it.sold / left * 100) or "-",
      unsold = tostring(it.expired + it.cancelled) } }
  end
  return out
end

function ns.RefreshLedgerUI()
  if not win or not win:IsShown() then return end
  local sum = ns.MoneySummary(range)
  local per = range and ("last " .. range .. " days") or "all time"
  tiles.inT.value:SetText(money(sum.inTotal, true))
  tiles.outT.value:SetText(money(-sum.outTotal, true))
  tiles.net.value:SetText(money(sum.net, true))
  local w = ns.db.money.worth
  local cur = w[#w]
  tiles.worth.value:SetText(cur and ns.Money(cur[2]) or (ns.C.muted .. "not yet|r"))
  local chars = {}
  for name, c in pairs(sum.byChar) do
    chars[#chars + 1] = string.format("%s: +%s / -%s", name, ns.Money(c.gain), ns.Money(c.spent))
  end
  table.sort(chars)
  ns.SetTip(tiles.inT, "Money in, " .. per, #chars > 0 and ("By character:\n" .. table.concat(chars, "\n")) or "Nothing yet.")
  ns.SetTip(tiles.outT, "Money out, " .. per, "Repairs, auction house, vendors, trades, mail, flights, training.")
  ns.SetTip(tiles.net, "Net, " .. per, "Money in minus money out.")
  ns.SetTip(tiles.worth, "Net worth now", cur and string.format("Gold %s + items %s (bags and banks of all characters, at market value)",
    ns.Money(cur[3] or 0), ns.Money(cur[2] - (cur[3] or 0))) or "Recorded as you play.")
  for k, b in pairs(chips) do
    local on = (k == "r7" and range == 7) or (k == "r30" and range == 30) or (k == "rall" and range == nil) or k == "v" .. view
    if on then b:LockHighlight() else b:UnlockHighlight() end
  end
  for k, f in pairs(views) do if k == view then f:Show() else f:Hide() end end
  hint:SetText(HINTS[view])
  if view == "overview" then refreshOverview(sum)
  elseif view == "tx" then txList:SetItems(txItems(), "No gold changes recorded yet. They're recorded from now on as you play.")
  else itemList:SetItems(itemItems(), "No auction sales yet. Open your mailbox after auctions sell, expire or are won.") end
  local pts = {}
  for _, p in ipairs(w) do pts[#pts + 1] = { p[1], p[2] } end
  -- end the line at your worth right now, so it shows from the first visit
  local a = ns.Assets and ns.Assets()
  if a and (not pts[#pts] or ns.Now() - pts[#pts][1] > 60) then pts[#pts + 1] = { ns.Now(), (a.gold or 0) + (a.items or 0) } end
  chart:SetSeries(pts, { name = "net worth", span = 30 * 86400,
    legend = "|cfff2cc59—|r net worth: gold on all characters + bags and banks at market value",
    emptyText = "Net worth is recorded as you play (every 30 minutes at most).\nCome back after a session or two." })
end

-- for tests and slash commands
function ns.SetLedgerView(v, days) view = v; if days ~= nil then range = days or nil end; ns.RefreshLedgerUI() end

function ns.ToggleLedger()
  if not win then
    win = ns.Window("GoldOracleLedger", "ledger", "money in and out, all characters")
    local W, y = ns.WIN_W, win.top
    local tw = math.floor((W - 24 - 3 * 8) / 4)
    tiles.inT = ns.Tile(win, 12, y, tw, "Money in", "good")
    tiles.outT = ns.Tile(win, 12 + (tw + 8), y, tw, "Money out", "bad")
    tiles.net = ns.Tile(win, 12 + 2 * (tw + 8), y, tw, "Net")
    tiles.worth = ns.Tile(win, 12 + 3 * (tw + 8), y, tw, "Net worth (all characters)")
    y = y - tiles.inT.h - 10
    local x = 12
    for _, d in ipairs({ { "r7", "7 days", 7 }, { "r30", "30 days", 30 }, { "rall", "All time", false } }) do
      local b = ns.Button(win, d[2], 84, 26, "tab"); b:SetPoint("TOPLEFT", x, y); x = x + 88
      b:SetScript("OnClick", function() range = d[3] or nil; ns.RefreshLedgerUI() end)
      chips[d[1]] = b
    end
    x = W - 12
    for i = 3, 1, -1 do
      local d = ({ { "overview", "Overview" }, { "tx", "Transactions" }, { "items", "Auction items" } })[i]
      local b = ns.Button(win, d[2], 120, 26, "tab"); b:SetPoint("TOPRIGHT", -(W - x), y); x = x - 124
      b:SetScript("OnClick", function() view = d[1]; ns.RefreshLedgerUI() end)
      chips["v" .. d[1]] = b
    end
    y = y - 32
    hint = ns.Text(win, "GoldOracleFont_Muted"); hint:SetPoint("TOPLEFT", 12, y); hint:SetWidth(W - 24)
    hint:SetJustifyH("LEFT")
    y = y - 22
    -- net worth chart along the bottom
    local CH = 190
    chart = ns.Chart(win)
    chart:SetPoint("BOTTOMLEFT", 12, 12); chart:SetPoint("BOTTOMRIGHT", -12, 12); chart:SetHeight(CH)
    local h = ns.WIN_H + y - CH - 12 - 10
    local rows = math.max(3, math.floor(h / ns.RowH()) - 1)
    views.overview = buildOverview(win, 12, y, W - 24, h)
    txList = ns.RowList(win, 12, y, W - 24, { rows = rows, cols = {
      { key = "when", label = "When", w = 150 }, { key = "char", label = "Character", w = 110 },
      { key = "cat", label = "Category", w = 190 }, { key = "amt", label = "Amount", w = 110, justify = "RIGHT" },
      { key = "note", label = "Note", w = W - 24 - 150 - 110 - 190 - 110 - 50 } } })
    views.tx = txList.frame
    itemList = ns.RowList(win, 12, y, W - 24, { rows = rows, icon = true, cols = {
      { key = "name", label = "Item", w = 210 }, { key = "sold", label = "Sold", w = 60, justify = "RIGHT" },
      { key = "earned", label = "Earned", w = 110, justify = "RIGHT" }, { key = "cost", label = "Cost", w = 100, justify = "RIGHT" },
      { key = "profit", label = "Profit", w = 110, justify = "RIGHT" }, { key = "rate", label = "Sold rate", w = 80, justify = "RIGHT" },
      { key = "unsold", label = "Unsold", w = 60, justify = "RIGHT" } } })
    views.items = itemList.frame
    win:HookScript("OnShow", function() ns.RecordWorth(); ns.RefreshLedgerUI() end)
  end
  if win:IsShown() then win:Hide() else win:Show(); ns.RefreshLedgerUI() end
end
