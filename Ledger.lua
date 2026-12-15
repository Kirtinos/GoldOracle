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
  if not name and C_Item.GetItemNameByID then name = C_Item.GetItemNameByID(id) end
  return name, id
end

function ns.HookPosts()
  if not (hooksecurefunc and C_AuctionHouse) then return end
  if C_AuctionHouse.PostCommodity then
    hooksecurefunc(C_AuctionHouse, "PostCommodity", function(loc, duration, quantity, unitPrice)
      local name, id = itemNameFromLocation(loc)
      if name then addEvent({ type = "posted", name = name, id = id, qty = quantity or 1, price = unitPrice }) end
    end)
  end
  if C_AuctionHouse.PostItem then
    hooksecurefunc(C_AuctionHouse, "PostItem", function(loc, duration, quantity, bid, buyout)
      local name, id = itemNameFromLocation(loc)
      if name then addEvent({ type = "posted", name = name, id = id, qty = quantity or 1, price = buyout or bid }) end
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
      local it = item(e.name)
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

-- Window ---------------------------------------------------------------------------
local win, body, range
function ns.RefreshLedgerUI()
  if not win or not win:IsShown() then return end
  body:SetText(table.concat(ns.LedgerLines(range), "\n"))
  win.content:SetHeight(body:GetStringHeight() + 10)
end

function ns.ToggleLedger()
  if not win then
    win = ns.Window("GoldOracleLedger", "ledger", "sales and profit, all characters")
    local sf = CreateFrame("ScrollFrame", nil, win, "UIPanelScrollFrameTemplate")
    sf:SetPoint("TOPLEFT", 12, win.top); sf:SetPoint("BOTTOMRIGHT", -32, 40)
    local content = CreateFrame("Frame", nil, sf); content:SetSize(ns.WIN_W - 60, 10); sf:SetScrollChild(content)
    body = content:CreateFontString(nil, "OVERLAY", "GoldOracleFont_Body")
    body:SetPoint("TOPLEFT"); body:SetWidth(ns.WIN_W - 60); body:SetJustifyH("LEFT"); body:SetSpacing(3)
    win.content = content
    local x, btns = 12, {}
    for _, opt in ipairs({ { "7 days", 7 }, { "30 days", 30 }, { "All time", false } }) do
      local b = ns.Button(win, opt[1], 100, 28, "tab")
      b:SetPoint("BOTTOMLEFT", x, 10)
      b:SetScript("OnClick", function(self)
        range = opt[2] or nil
        for _, o in ipairs(btns) do o:UnlockHighlight() end
        self:LockHighlight()
        ns.RefreshLedgerUI()
      end)
      btns[#btns + 1] = b
      x = x + 96
    end
    btns[1]:LockHighlight()
    range = 7
  end
  if win:IsShown() then win:Hide() else win:Show(); ns.RefreshLedgerUI() end
end
