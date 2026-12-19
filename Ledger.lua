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
  if ns.ClearCache then ns.ClearCache("ledger30"); ns.ClearCache("flips") end
  while #list > MAX_EVENTS do table.remove(list, 1) end
end

-- Stock you hold, by where it came from. Sales use bought stock first (so flips show
-- their real profit), then crafted, then looted.
-- Keep legacy pooled inventory untouched. Only attribute lots with a known owner.
function ns.TradeStock()
  local l = L()
  l.byOwner = l.byOwner or {}
  local owner = charName()
  l.byOwner[owner] = l.byOwner[owner] or {}
  return l.byOwner[owner]
end

function ns.LedgerAcquire(name, how, qty, cost)
  if not name or not qty or qty <= 0 then return end
  local stock = ns.TradeStock()
  local b = stock[name] or { bought = 0, cost = 0, crafted = 0, looted = 0, lots = {} }
  if how == "bought" then
    b.bought, b.cost = b.bought + qty, b.cost + (cost or 0)
    b.lots[#b.lots + 1] = { t = ns.Now(), qty = qty, cost = cost or 0, id = idFor(name) }
  elseif how == "crafted" then b.crafted = b.crafted + qty
  else b.looted = b.looted + qty end
  stock[name] = b
end

local function consume(name, qty)
  local b = ns.TradeStock()[name]
  local out = {}
  if not b then return { { strat = "unknown", qty = qty, cost = 0 } } end
  local left = qty
  while left > 0 and b.lots[1] do
    local lot = b.lots[1]
    local take = math.min(left, lot.qty)
    local cost = lot.cost * take / lot.qty
    out[#out + 1] = { strat = cost > 0 and "flipped" or "unknown", qty = take, cost = cost, held = ns.Now() - lot.t }
    b.bought, b.cost, left = b.bought - take, b.cost - cost, left - take
    lot.cost, lot.qty = lot.cost - cost, lot.qty - take
    if lot.qty == 0 then table.remove(b.lots, 1) end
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
  local added, copies = 0, {}
  for i = 1, n do
    local _, _, _, subject, money, _, daysLeft = GetInboxHeaderInfo(i)
    if subject then
      local key, hour = mailKey(subject, money, daysLeft)
      local legacy = seen(key, hour)
      local base = charName() .. "|" .. key .. "|" .. hour
      copies[base] = (copies[base] or 0) + 1
      key = charName() .. "|" .. key .. "|" .. copies[base]
      if not seen(key, hour) and not (legacy and copies[base] == 1) then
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
              net = net * p.qty / count, cost = p.cost, strat = p.strat, held = p.held, buyer = buyer })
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
    if ns.RefreshToday then ns.RefreshToday() end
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
function ns.LedgerReport(days, who)
  local from = days and (ns.Now() - days * DAY) or 0
  local r = { realized = 0, income = 0, cut = 0, spent = 0, profit = 0, byStrat = {}, byChar = {}, items = {} }
  local function item(name)
    local it = r.items[name]
    if not it then
      it = { name = name, sold = 0, net = 0, cost = 0, posted = 0, expired = 0, cancelled = 0, bought = 0 }
      r.items[name] = it
    end
    return it
  end
  for _, e in ipairs(L().events) do
    if e.t >= from and (not who or (e.char or "?"):gsub(" %(.*%)$", "") == who) then
      local it = item(entryName(e))
      it.id = it.id or e.id
      local ck = e.char or "?"                 -- older entries may have no character
      local ch = r.byChar[ck] or { net = 0, spent = 0 }
      r.byChar[ck] = ch
      if e.type == "sold" then
        r.income = r.income + e.net; r.cut = r.cut + (e.cut or 0)
        it.sold = it.sold + e.qty; it.net = it.net + e.net; it.cost = it.cost + (e.cost or 0)
        if e.strat == "flipped" and (e.cost or 0) > 0 then
          local gain = e.net - e.cost
          r.realized = r.realized + gain
          it.realized = (it.realized or 0) + gain
        end
        local sk = e.strat or "unknown"
        local st = r.byStrat[sk] or { net = 0, cost = 0, qty = 0 }
        st.net = st.net + e.net; st.cost = st.cost + (e.cost or 0); st.qty = st.qty + e.qty
        r.byStrat[sk] = st
        ch.net = ch.net + e.net
      elseif e.type == "bought" then
        r.spent = r.spent + (e.cost or 0); it.bought = it.bought + e.qty; ch.spent = ch.spent + (e.cost or 0)
      elseif e.type == "posted" then it.posted = it.posted + e.qty
      elseif e.type == "expired" then it.expired = it.expired + e.qty
      elseif e.type == "cancelled" then it.cancelled = it.cancelled + e.qty end
    end
  end
  r.cashFlow = r.income - r.spent
  r.profit = r.realized
  return r
end

-- Your own sell-through for one item over 30 days: share of what left the AH that sold.
function ns.MySellThrough(name)
  if not name then return nil end
  local it = ns.Cached("ledger30", 20, ns.LedgerReport, 30, ns.CharKey()).items[name]
  if not it then return nil end
  local out = it.sold + it.expired + it.cancelled
  if out == 0 then return nil end
  return it.sold / out, it.sold, out
end

local STRAT = { flipped = "Flipping", crafted = "Crafting", looted = "Loot", unknown = "Older stock" }

function ns.LedgerLines(days)
  local r = ns.LedgerReport(days)
  local out = {}
  out[#out + 1] = string.format("|cffffc84d%s|r", days and ("Last " .. days .. " days") or "All time")
  out[#out + 1] = string.format("Sales after cut: |cffffffff%s|r   Spent buying: %s   Cash flow: |cff66e07a%s|r   (AH cut paid: %s)",
    ns.Money(r.income), ns.Money(r.spent), ns.Money(r.cashFlow), ns.Money(r.cut))
  out[#out + 1] = "Realized flip profit: " .. ns.Money(r.realized)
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
  out[#out + 1] = "|cffffc84dTop items|r  (flip profit, sold, your sell-through)"
  for i = 1, math.min(12, #list) do
    local it = list[i]
    local left = it.sold + it.expired + it.cancelled
    local st = left > 0 and string.format("%.0f%%", it.sold / left * 100) or "-"
    out[#out + 1] = string.format("  %s: %s, %d sold, %s", it.name, it.realized and ns.Money(it.realized) or "-", it.sold, st)
  end
  if #list == 0 then out[#out + 1] = "  Nothing yet. Open your mailbox after auctions sell, expire or are won." end
  return out
end

-- Ledger page ------------------------------------------------------------------------
-- Tiles: money in, money out, net, net worth (click it to pick one character). Three views:
-- Overview (by category, like a bank statement summary), Transactions (every change to your
-- gold), Auction items (what sold, for how much, and what it cost you). Net worth chart below.
local win, tiles, views, view, range = nil, {}, {}, "overview", 7
local ovCards, txList, itemList, invList, invNote, invTotal, chart, chartCard, periodSeg, viewSeg, dropdown

local function money(c, sign)
  if not c then return "-" end
  local col = (c > 0 and ns.C.good) or (c < 0 and ns.C.bad) or ns.C.muted
  return col .. (sign and (c > 0 and "+" or c < 0 and "-" or "") or "") .. ns.Money(math.abs(c)) .. "|r"
end

local HINTS = {
  overview = "Categories come from where you were: vendor, mailbox, auction house, trade…",
  tx = "Newest first · categories come from where you were",
  items = "Earned is after the 5% auction cut · cost is what you paid to resell",
  inv = "Bags and banks at auction price, or vendor price when that's higher",
}

local CAT_ICON = {
  herb = "INV_Misc_Flower_02", mining = "INV_Ore_Copper_01", skin = "INV_Misc_LeatherScrap_02", cloth = "INV_Fabric_Linen_01",
  ench = "INV_Enchant_DustArcane", alch = "INV_Potion_54", elem = "Spell_Fire_Fire", ahother = "INV_Misc_Bag_10",
  loot = "INV_Misc_Coin_02", quest = "INV_Misc_Note_01", vendor = "INV_Misc_Bag_07", tradein = "INV_Misc_Coin_01",
  mailin = "INV_Letter_15", otherin = "INV_Misc_QuestionMark", repair = "Trade_BlackSmithing", ahbuy = "INV_Misc_Bag_10",
  ahfee = "INV_Misc_Coin_03", vendbuy = "INV_Misc_Bag_07", tradeout = "INV_Misc_Coin_01", mailout = "INV_Letter_15",
  flight = "Ability_Mount_Wyvern_01", train = "INV_Misc_Book_09", otherout = "INV_Misc_QuestionMark",
}

-- Which character the net worth shows (nil = all).
local function worthChar() return ns.db.opts.worthChar end   -- the character picked (nil = all)

-- Net worth points for everyone, or for one character. Before a character's own record
-- starts, its gold is rebuilt from the ledger's transactions (items valued as of the first
-- record), so the line still reaches back.
local function worthPoints(who)
  local w = ns.db.money.worth
  local pts = {}
  if not who then
    for _, p in ipairs(w) do pts[#pts + 1] = { p[1], p[2] } end
    local a = ns.Assets and ns.Assets()
    if a and (not pts[#pts] or ns.Now() - pts[#pts][1] > 60) then pts[#pts + 1] = { ns.Now(), (a.gold or 0) + (a.items or 0) } end
    return pts
  end
  local first
  for _, p in ipairs(w) do
    if p[4] and p[4][who] then
      pts[#pts + 1] = { p[1], p[4][who] }
      first = first or p
    end
  end
  local a = ns.Assets and ns.Assets()
  local me = a and a.byChar and a.byChar[who]
  if me then pts[#pts + 1] = { ns.Now(), me.gold + me.items } end
  -- rebuild the gold part further back from the transactions
  local c = ns.db.chars[who]
  if c and ns.MoneyTransactions then
    local startT = (first and first[1]) or (pts[1] and pts[1][1]) or ns.Now()
    local itemsThen = 0
    local tx = ns.MoneyTransactions(0)
    -- gold at startT: current gold minus everything after startT
    local gold = c.gold or 0
    for i = #tx, 1, -1 do if tx[i].char == who and tx[i].t > startT then gold = gold - tx[i].amt end end
    if first then itemsThen = math.max(0, first[4][who] - gold) elseif me then itemsThen = me.items end
    local back, lastHour = {}, nil
    for i = #tx, 1, -1 do
      local x = tx[i]
      if x.char == who and x.t <= startT then
        local hour = math.floor(x.t / 3600)
        if hour ~= lastHour then back[#back + 1] = { x.t, math.max(0, gold) + itemsThen, rebuilt = true }; lastHour = hour end
        gold = gold - x.amt
      end
    end
    for i = #back, 1, -1 do table.insert(pts, #back - i + 1, back[i]) end
  end
  table.sort(pts, function(x, y) return x[1] < y[1] end)
  return pts
end

-- Older versions saved 0 gold at logout, so the record has sudden one-point drops that
-- never happened. Drop a point that's under a quarter of both its neighbours.
local function noFakeDips(pts)
  local out = {}
  for i, p in ipairs(pts) do
    local a, b = pts[i - 1], pts[i + 1]
    if not (a and b and p[2] < a[2] * 0.25 and p[2] < b[2] * 0.25) then out[#out + 1] = p end
  end
  return out
end
local rawWorth = worthPoints
worthPoints = function(who) return noFakeDips(rawWorth(who)) end

ns.WorthPoints = worthPoints

local function classColor(cls)
  local cc = cls and RAID_CLASS_COLORS and RAID_CLASS_COLORS[cls]
  if cc then return { cc.r, cc.g, cc.b, 1 } end
  return ns.Skin.muted
end

-- The character picker under the net worth card.
local function showPicker()
  if not dropdown then
    local f = CreateFrame("Frame", "GoldOracleWorthPicker", UIParent)
    f:SetFrameStrata("TOOLTIP")
    f.box = ns.Box(f, { radius = 14, fill = "solid", border = "selBorder" })
    f.title = ns.Text(f, "GoldOracleFont_Label"); f.title:SetPoint("TOPLEFT", 14, -10); f.title:SetText("Show the ledger for")
    f.rows, f.sep = {}, f:CreateTexture(nil, "ARTWORK")
    f.note = ns.Text(f, "GoldOracleFont_Small"); f.note:SetJustifyH("LEFT")
    f.note:SetText("Every character you've logged in\nwith GoldOracle on")
    ns.CaptureWindowClicks(f)
    f:SetScript("OnUpdate", function(self, el)
      self.t = (self.t or 0) + el
      if self:IsMouseOver() or (tiles.worth and tiles.worth:IsMouseOver()) then self.t = 0 elseif self.t > 1.2 then self:Hide() end
    end)
    tinsert(UISpecialFrames, "GoldOracleWorthPicker")
    dropdown = f
  end
  local f = dropdown
  local a = ns.Assets and ns.Assets() or { byChar = {} }
  local list = {}
  for name, c in pairs(a.byChar or {}) do list[#list + 1] = { name = name, v = c.gold + c.items, class = c.class } end
  local me = ns.CharKey and ns.CharKey()
  table.sort(list, function(x, y) if x.name == me then return true elseif y.name == me then return false end return x.v > y.v end)
  local entries = { { name = nil, label = "All characters", v = (a.gold or 0) + (a.items or 0) } }
  for _, c in ipairs(list) do entries[#entries + 1] = { name = c.name, label = c.name, v = c.v, class = c.class, me = c.name == me } end
  local rh = ns.RowH() - 2
  local y = -32
  local cur = worthChar()
  for i, e in ipairs(entries) do
    local b = f.rows[i]
    if not b then
      b = CreateFrame("Button", nil, f)
      b.hl = ns.Box(b, { radius = 8, fill = "sel" })
      b.dot = ns.Dot(b, 8, "muted"); b.dot:SetPoint("LEFT", 10, 0)
      b.text = ns.Text(b); b.text:SetPoint("LEFT", 24, 0)
      b.val = ns.Text(b); b.val:SetPoint("RIGHT", -10, 0)
      b:SetScript("OnEnter", function(self) self.hl:SetShown(true) end)
      b:SetScript("OnLeave", function(self) self.hl:SetShown(self.on) end)
      f.rows[i] = b
    end
    if i == 2 then
      f.sep:ClearAllPoints(); f.sep:SetPoint("TOPLEFT", 10, y - 3); f.sep:SetPoint("TOPRIGHT", -10, y - 3); f.sep:SetHeight(1)
      f.sep:SetColorTexture(unpack(ns.Skin.line)); y = y - 8
    end
    b:ClearAllPoints(); b:SetPoint("TOPLEFT", 6, y); b:SetPoint("TOPRIGHT", -6, y); b:SetHeight(rh)
    b.on = (e.name == cur)
    b.hl:SetShown(b.on)
    local A = ns.Skin.accent
    b.text:SetText((e.label or "") .. (e.me and (ns.C.muted .. " · you|r") or ""))
    if b.on then b.text:SetTextColor(A[1], A[2], A[3]) else local T = ns.Skin.text; b.text:SetTextColor(T[1], T[2], T[3]) end
    b.val:SetText((b.on and ns.C.accent or ns.C.muted) .. ns.Money(math.floor(e.v / 10000) * 10000) .. "|r")
    if e.name then b.dot.dot:SetRole(classColor(e.class)); b.dot:Show(); b.text:SetPoint("LEFT", 24, 0)
    else b.dot:Hide(); b.text:SetPoint("LEFT", 10, 0) end
    b:SetScript("OnClick", function() ns.db.opts.worthChar = e.name; f:Hide(); ns.RefreshLedgerUI() end)
    b:Show()
    y = y - rh
  end
  for i = #entries + 1, #f.rows do f.rows[i]:Hide() end
  f.note:ClearAllPoints(); f.note:SetPoint("TOPLEFT", 14, y - 6)
  f:SetSize(250, -y + 46)
  f:ClearAllPoints(); f:SetPoint("TOPRIGHT", tiles.worth, "BOTTOMRIGHT", 0, -4)
  f:SetScale((ns.db and ns.db.opts.scale) or 1)
  f.t = 0
  f:Show()
end

-- One side of the overview: header with the total, then category rows with icon and bar.
local function buildCard(parent, side)
  local card = ns.Panel(parent)
  card.head = ns.Section(card, side == "in" and "Money in" or "Money out", 14, -12)
  card.total = ns.Text(card, "GoldOracleFont_Header"); card.total:SetPoint("TOPRIGHT", -14, -11)
  local line = card:CreateTexture(nil, "ARTWORK")
  line:SetPoint("TOPLEFT", 1, -38); line:SetPoint("TOPRIGHT", -1, -38); line:SetHeight(1)
  local lo = { Paint = function() line:SetColorTexture(unpack(ns.Skin.line)) end }; ns.Painted(lo); lo.Paint()
  card.rows = {}
  card.side = side
  return card
end

local function cardRow(card, r)
  local row = card.rows[r]
  if row then return row end
  row = CreateFrame("Frame", nil, card)
  row:SetHeight(ns.RowH())
  row.icon = ns.Icon(row, ns.RowH() - 6); row.icon:SetPoint("LEFT", 8, 0)
  row.barF = CreateFrame("Frame", nil, row); row.barF:SetPoint("LEFT", ns.RowH() + 6, 0); row.barF:SetHeight(ns.RowH() - 8)
  row.bar = ns.Box(row.barF, { radius = 7, fill = "good" })
  row.lab = ns.Text(row); row.lab:SetPoint("LEFT", ns.RowH() + 12, 0)
  row.val = ns.Text(row); row.val:SetPoint("RIGHT", -12, 0); row.val:SetJustifyH("RIGHT")
  card.rows[r] = row
  return row
end

local function refreshCard(card, sum)
  local C = ns.C
  local side = card.side
  local list = {}
  for _, c in ipairs(ns.MoneyCats) do
    local v = sum.cats[c.key]
    if c.side == side and v and v ~= 0 then list[#list + 1] = { key = c.key, label = c.label, v = math.abs(v) } end
  end
  table.sort(list, function(a, b) return a.v > b.v end)
  local total = side == "in" and sum.inTotal or sum.outTotal
  card.total:SetText(money(side == "in" and total or -total, true))
  local H = card:GetHeight() or 200
  local rh = ns.RowH()
  local fit = math.max(1, math.floor((H - 46) / rh))
  local W = (card:GetWidth() or 400)
  local good, bad = ns.Skin.good, ns.Skin.bad
  local col = side == "in" and good or bad
  for r = 1, math.max(fit, #card.rows) do
    local e = list[r]
    if r == fit and #list > fit then
      local rest = 0
      for k = r, #list do rest = rest + list[k].v end
      e = { key = "more", label = (#list - r + 1) .. " more", v = rest }
    end
    local row = (r <= fit) and cardRow(card, r) or card.rows[r]
    if row then
      if e and r <= fit then
        row:ClearAllPoints(); row:SetPoint("TOPLEFT", 4, -44 - (r - 1) * rh); row:SetPoint("TOPRIGHT", card, "TOPRIGHT", -4, -44 - (r - 1) * rh)
        local share = total > 0 and e.v / total or 0
        row.icon:SetIcon("Interface\\Icons\\" .. (CAT_ICON[e.key] or "INV_Misc_QuestionMark")); row.icon:SetQuality(nil)
        row.barF:SetWidth(math.max(4, (W * 0.62) * share))
        row.bar:SetFill({ { col[1], col[2], col[3], 0.30 }, { col[1], col[2], col[3], 0.22 } })
        row.lab:SetText(e.label .. C.muted .. string.format("  %d%%|r", math.floor(share * 100 + 0.5)))
        row.val:SetText(ns.Money(e.v))
        row:Show()
      else
        row:Hide()
      end
    end
  end
  if #list == 0 then
    local row = cardRow(card, 1)
    row:ClearAllPoints(); row:SetPoint("TOPLEFT", 4, -44); row:SetPoint("TOPRIGHT", card, "TOPRIGHT", -4, -44)
    row.icon:Hide(); row.barF:SetWidth(1); row.lab:SetText(C.muted .. "Nothing yet.|r"); row.val:SetText(""); row:Show()
  else
    for _, row in ipairs(card.rows) do row.icon:Show() end
  end
end

local function txItems()
  local from = range and (ns.Now() - range * 86400) or 0
  local out, tx = {}, ns.MoneyTransactions(from, worthChar())
  for i = #tx, 1, -1 do
    local x = tx[i]
    local cat = ns.MoneyCatByKey[x.cat]
    out[#out + 1] = { key = i, title = cat and cat.label or x.cat, icon = "Interface\\Icons\\" .. (CAT_ICON[x.cat] or "INV_Misc_QuestionMark"), cols = {
      when = date("%a %d %b %H:%M", x.t), char = x.char or "?", cat = cat and cat.label or x.cat,
      amt = money(x.amt, true), note = ns.C.muted .. (x.note or "") .. "|r" } }
  end
  return out
end

local function itemItems()
  local r = ns.LedgerReport(range, worthChar())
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
      profit = it.realized and money(it.realized, true) or "-", rate = left > 0 and { bar = it.sold / left, color = "good", color2 = "text" } or "-",
      unsold = tostring(it.expired + it.cancelled) } }
  end
  return out
end

-- Inventory: every item in your bags and banks (one character, or all of them), what one is
-- worth (auction price, or the vendor price when that's higher) and what they're worth together.
local function invItems(who)
  local held, total = {}, 0
  for name, c in pairs(ns.db.chars) do
    if not who or who == name then
      for _, src in ipairs({ { c.bags or {}, false }, { c.bank or {}, true } }) do
        for id, n in pairs(src[1]) do
          local h = held[id]
          if not h then h = { id = id, n = 0, who = {} }; held[id] = h end
          h.n = h.n + n
          h.who[name] = (h.who[name] or 0) + n
          if src[2] then h.bank = (h.bank or 0) + n end
        end
      end
    end
  end
  local list = {}
  for id, h in pairs(held) do
    local each, how = ns.ItemValue(id)
    local vendor = ns.VendorPrice and ns.VendorPrice(id)
    if vendor and vendor > (each or 0) then each, how = vendor, "vendor" end
    h.each, h.how, h.value = each or 0, how, (each or 0) * h.n
    total = total + h.value
    list[#list + 1] = h
  end
  table.sort(list, function(a, b) if a.value ~= b.value then return a.value > b.value end return a.n > b.n end)
  local top = list[1] and list[1].value or 0
  local out, C = {}, ns.C
  for _, h in ipairs(list) do
    local name = ns.ItemName(h.id) or ("item " .. h.id)
    local where = {}
    for ch, n in pairs(h.who) do where[#where + 1] = ch .. " " .. n end
    table.sort(where)
    local whereText = table.concat(where, " · ")
    if h.bank and h.bank == h.n then whereText = whereText .. C.muted .. "  (bank)|r"
    elseif h.bank then whereText = whereText .. C.muted .. "  (" .. h.bank .. " in bank)|r" end
    out[#out + 1] = { key = "inv" .. h.id, itemID = h.id, title = name, cols = {
      name = name, where = whereText, qty = tostring(h.n),
      each = h.each > 0 and ns.Money(h.each) or (C.muted .. "no price|r"),
      value = h.value > 0 and (C.text .. ns.Money(h.value) .. "|r") or (C.muted .. "-|r"),
      share = (h.value > 0 and top > 0) and { bar = h.value / top, color = "accent" } or "",
      how = h.how == "vendor" and (C.muted .. "vendor|r") or (h.each > 0 and (C.muted .. "auction|r") or ""),
    } }
  end
  return out, total, #list
end

-- Daily totals of money in over the period, for the little trend on the card.
local function dailyIn(days)
  days = math.min(days or 14, 14)
  local now = ns.Now()
  local vals = {}
  for i = 1, days do vals[i] = 0 end
  for _, x in ipairs(ns.MoneyTransactions(now - days * 86400, worthChar())) do
    if x.amt > 0 then
      local i = days - math.floor((now - x.t) / 86400)
      if vals[i] then vals[i] = vals[i] + x.amt end
    end
  end
  return vals
end

function ns.RefreshLedgerUI()
  if not win or not win:IsShown() then return end
  local C = ns.C
  local sum = ns.MoneySummary(range, worthChar())          -- one character, when one is picked
  local per = (range and (range .. " days") or "all time") .. (worthChar() and (" · " .. worthChar()) or "")
  tiles.inT:SetLabel("Money in · " .. per); tiles.outT:SetLabel("Money out · " .. per); tiles.net:SetLabel("Net · " .. per)
  tiles.inT.value:SetText(money(sum.inTotal, true))
  tiles.outT.value:SetText(money(-sum.outTotal, true))
  tiles.net.value:SetText(money(sum.net, true))
  local chars, top = {}, nil
  for name, c in pairs(sum.byChar) do
    chars[#chars + 1] = { name = name, gain = c.gain }
  end
  table.sort(chars, function(a, b) return a.gain > b.gain end)
  local parts = {}
  for i = 1, math.min(2, #chars) do parts[#parts + 1] = chars[i].name .. " " .. ns.ShortMoney(chars[i].gain) end
  tiles.inT.sub:SetText(#parts > 0 and table.concat(parts, " · ") or C.muted .. "nothing yet|r")
  tiles.inT:SetSpark(dailyIn(range), "good")
  local big, bigV = nil, 0
  for _, c in ipairs(ns.MoneyCats) do
    local v = sum.cats[c.key]
    if c.side == "out" and v and math.abs(v) > bigV then big, bigV = c.label, math.abs(v) end
  end
  tiles.outT.sub:SetText(big and ("biggest: " .. string.lower(big)) or C.muted .. "nothing yet|r")
  local days = range or math.max(1, (ns.Now() - (ns.db.money.since or ns.Now())) / 86400)
  tiles.net.sub:SetText(string.format("about %s a day", ns.ShortMoney(math.abs(sum.net) / math.max(1, days))))
  -- net worth: everyone or one character
  local who = worthChar()
  if who and not ns.db.chars[who] then who = nil; ns.db.opts.worthChar = nil end
  local a = ns.Assets and ns.Assets() or { gold = 0, items = 0, byChar = {} }
  local wv, wg, wi
  if who and a.byChar and a.byChar[who] then wg, wi = a.byChar[who].gold, a.byChar[who].items
  else wg, wi = a.gold or 0, a.items or 0 end
  wv = wg + wi
  tiles.worth:SetLabel(who and ("Net worth · " .. who) or "Net worth")
  if tiles.worth.arrow then
    tiles.worth.arrow:ClearAllPoints()
    tiles.worth.arrow:SetPoint("LEFT", tiles.worth.label, "LEFT", (tiles.worth.label:GetStringWidth() or 100) + 4, 0)
  end
  tiles.worth.value:SetText(ns.Money(math.floor(wv / 10000) * 10000))
  tiles.worth.sub:SetText(string.format("gold %s · items %s", ns.ShortMoney(wg), ns.ShortMoney(wi)))
  local pts = worthPoints(who)
  local spark = {}
  for i = math.max(1, #pts - 7), #pts do spark[#spark + 1] = pts[i][2] end
  if #pts < 2 or wv <= 0 then spark = nil end               -- no history: no graph
  tiles.worth:SetSpark(spark, "accent")
  ns.SetTip(tiles.worth, "Net worth", "Click to show one character or all of them.")
  periodSeg:Select(range or "all")
  viewSeg:Select(view)
  viewSeg:SetCount("tx", #ns.MoneyTransactions(range and (ns.Now() - range * 86400) or 0))
  local nItems = 0
  for _, it in pairs(ns.LedgerReport(range).items) do if it.sold > 0 or it.bought > 0 then nItems = nItems + 1 end end
  viewSeg:SetCount("items", nItems)
  viewSeg:ClearAllPoints(); viewSeg:SetPoint("TOPRIGHT", -12, win.top - tiles.inT.h - 10)
  for k, f in pairs(views) do if k == view then f:Show() else f:Hide() end end
  if view == "overview" then refreshCard(ovCards["in"], sum); refreshCard(ovCards.out, sum)
  elseif view == "tx" then txList:SetItems(txItems(), "No gold changes recorded yet. They're recorded from now on as you play.")
  elseif view == "inv" then
    local rows, total, n = invItems(who)
    invList:SetItems(rows, "No bags or banks recorded yet. Open your bags, and your bank once, on each character.")
    invNote:SetText(string.format("%s%d items%s|r", C.muted, n, who and (" · " .. who .. " only (net worth card)") or " · all characters"))
    -- the total, under the list just above the chart, a quarter bigger than the body text
    local file, size, flags = GoldOracleFont_Body:GetFont()
    if file then invTotal:SetFont(file, math.floor((size or 14) * 1.25 + 0.5), flags or "") end
    invTotal:SetText(C.muted .. "Inventory worth  |r" .. C.accent .. ns.Money(total) .. "|r")
  else itemList:SetItems(itemItems(), "No auction sales yet. Open your mailbox after auctions sell, expire or are won.") end
  -- chart
  local weekAgo, nowV
  for _, p in ipairs(pts) do if p[1] <= ns.Now() - 7 * 86400 then weekAgo = p[2] end end
  nowV = pts[#pts] and pts[#pts][2]
  chartCard.title:SetText("Net worth · " .. (who or "all characters"))
  if weekAgo and nowV and weekAgo > 0 then
    local d = nowV / weekAgo - 1
    chartCard.badge.text:SetText(string.format("%+.0f%% this week", d * 100))
    local cc = ns.Color(d >= 0 and "good" or "bad")
    chartCard.badge.text:SetTextColor(cc[1], cc[2], cc[3])
    chartCard.badge.box.opts.fill = { cc[1], cc[2], cc[3], 0.16 }; chartCard.badge.box.opts.border = { cc[1], cc[2], cc[3], 0.6 }
    chartCard.badge.box:Paint(); chartCard.badge:SetWidth((chartCard.badge.text:GetStringWidth() or 60) + 18); chartCard.badge:Show()
  else
    chartCard.badge:Hide()
  end
  chartCard.note:SetText(who and (who .. " only: gold + bags and bank at market value · wheel: zoom · drag: move")
    or "gold on all characters + bags and banks at market value · wheel: zoom · drag: move")
  chart:SetSeries(pts, { name = "net worth " .. (who or "all"), span = 30 * 86400, valueLabel = "net worth",
    tip = function(pt) return pt.rebuilt and { C.muted .. "gold from the ledger, items as of later|r" } or nil end,
    emptyText = "Net worth is recorded as you play (every 30 minutes at most).\nCome back after a session or two." })
  local n7 = #ns.MoneyTransactions(ns.Now() - 7 * 86400)
  win.footer:Set({ { dot = "good", text = n7 .. " gold changes recorded this week" },
    { dot = "accent", text = ns.db.money.lastBackup and ("Backup: " .. date("%a %H:%M", ns.db.money.lastBackup)) or "Backups by the companion" } },
    HINTS[view])
end

-- for tests and slash commands
function ns.SetLedgerView(v, days) view = v; if days ~= nil then range = days or nil end; ns.RefreshLedgerUI() end

function ns.ToggleLedger()
  if not win then
    win = ns.Window("GoldOracleLedger", "ledger", "money in and out, all characters")
    local W, y = ns.WIN_W, win.top
    local tw = math.floor((W - 24 - 3 * 8) / 4)
    local th = 74
    tiles.inT = ns.Tile(win, 12, y, tw, "Money in", "good", th)
    tiles.outT = ns.Tile(win, 12 + (tw + 8), y, tw, "Money out", "bad", th)
    tiles.net = ns.Tile(win, 12 + 2 * (tw + 8), y, tw, "Net", "accent", th)
    tiles.worth = ns.Tile(win, 12 + 3 * (tw + 8), y, tw, "Net worth", "accent2", th)
    tiles.worth:SetScript("OnClick", function() if dropdown and dropdown:IsShown() then dropdown:Hide() else showPicker() end end)
    -- a small arrow says the card opens a menu
    local arrow = tiles.worth:CreateTexture(nil, "OVERLAY")
    arrow:SetSize(12, 12); arrow:SetPoint("LEFT", tiles.worth.label, "LEFT", 120, 0)
    tiles.worth.arrow = arrow
    local ao = { Paint = function()
      if ns.MEDIA then arrow:SetTexture(ns.MEDIA .. "Arrow"); arrow:SetVertexColor(unpack(ns.Skin.muted)) else arrow:Hide() end
    end }
    ns.Painted(ao); ao.Paint()
    y = y - th - 10
    periodSeg = ns.Seg(win, { { key = 7, label = "7 days" }, { key = 30, label = "30 days" }, { key = "all", label = "All time" } },
      function(k) range = (k ~= "all") and k or nil; ns.RefreshLedgerUI() end, { h = 32, pad = 28 })
    periodSeg:SetPoint("TOPLEFT", 12, y)
    viewSeg = ns.Seg(win, { { key = "overview", label = "Overview" }, { key = "inv", label = "Inventory" }, { key = "tx", label = "Transactions" }, { key = "items", label = "Auction items" } },
      function(k) view = k; ns.RefreshLedgerUI() end, { h = 32, pad = 26 })
    viewSeg:SetPoint("TOPRIGHT", -12, y)
    y = y - 42
    -- net worth chart along the bottom
    local CH = 190
    chartCard = ns.Panel(win)
    chartCard:SetPoint("BOTTOMLEFT", 12, ns.FOOT_H + 10); chartCard:SetPoint("BOTTOMRIGHT", -12, ns.FOOT_H + 10); chartCard:SetHeight(CH)
    chartCard.title = ns.Section(chartCard, "Net worth", 14, -12)
    chartCard.badge = CreateFrame("Frame", nil, chartCard); chartCard.badge:SetSize(90, 19)
    chartCard.badge.box = ns.Box(chartCard.badge, { radius = 10, fill = "sel", border = "selBorder" })
    chartCard.badge.text = ns.Text(chartCard.badge, "GoldOracleFont_Small"); chartCard.badge.text:SetPoint("CENTER")
    chartCard.badge:SetPoint("LEFT", chartCard.title, "RIGHT", 10, 0)
    chartCard.note = ns.Text(chartCard, "GoldOracleFont_Small"); chartCard.note:SetPoint("TOPRIGHT", -14, -14)
    chart = ns.Chart(chartCard)
    chart:SetPoint("TOPLEFT", 0, -30); chart:SetPoint("BOTTOMRIGHT", 0, 0)
    -- no volume strip here: dates right under the line, values on the right
    chart.plot:ClearAllPoints(); chart.plot:SetPoint("TOPLEFT", 16, -22); chart.plot:SetPoint("BOTTOMRIGHT", -62, 28)
    local h = ns.WIN_H + y - CH - (ns.FOOT_H + 10) - 12
    local rows = math.max(3, math.floor((h - 30) / ns.RowH()))
    local ov = CreateFrame("Frame", nil, win)
    ov:SetPoint("TOPLEFT", 12, y); ov:SetSize(W - 24, h)
    ovCards = { ["in"] = buildCard(ov, "in"), out = buildCard(ov, "out") }
    local half = math.floor((W - 24 - 10) / 2)
    ovCards["in"]:SetPoint("TOPLEFT", 0, 0); ovCards["in"]:SetSize(half, h)
    ovCards.out:SetPoint("TOPLEFT", half + 10, 0); ovCards.out:SetSize(half, h)
    views.overview = ov
    txList = ns.RowList(win, 12, y, W - 24, { rows = rows, icon = true, cols = {
      { key = "when", label = "When", w = 140 }, { key = "char", label = "Character", w = 110 },
      { key = "cat", label = "Category", w = 190 }, { key = "amt", label = "Amount", w = 110, justify = "RIGHT" },
      { key = "note", label = "Note", w = W - 24 - 140 - 110 - 190 - 110 - 90 } } })
    views.tx = txList.frame
    itemList = ns.RowList(win, 12, y, W - 24, { rows = rows, icon = true, cols = {
      { key = "name", label = "Item", w = 200 }, { key = "sold", label = "Sold", w = 56, justify = "RIGHT" },
      { key = "earned", label = "Earned", w = 106, justify = "RIGHT" }, { key = "cost", label = "Cost", w = 96, justify = "RIGHT" },
      { key = "profit", label = "Flip profit", w = 106, justify = "RIGHT" }, { key = "rate", label = "Sold rate", w = 86, padL = 14 },
      { key = "unsold", label = "Unsold", w = 56, justify = "RIGHT" } } })
    views.items = itemList.frame
    -- inventory: a line with the total, then the items
    local inv = CreateFrame("Frame", nil, win)
    inv:SetPoint("TOPLEFT", 12, y); inv:SetSize(W - 24, h)
    invNote = ns.Text(inv, "GoldOracleFont_Body"); invNote:SetPoint("TOPLEFT", 4, -2); invNote:SetJustifyH("LEFT")
    invTotal = ns.Text(inv, "GoldOracleFont_Body", "OVERLAY")
    invTotal:SetPoint("BOTTOMRIGHT", inv, "BOTTOMRIGHT", -6, 0); invTotal:SetJustifyH("RIGHT")
    invList = ns.RowList(inv, 0, -24, W - 24, { rows = math.max(3, rows - 2), icon = true, cols = {
      { key = "name", label = "Item", w = 196 }, { key = "where", label = "Where", w = 214 },
      { key = "qty", label = "Qty", w = 46, justify = "RIGHT" }, { key = "each", label = "Each", w = 88, justify = "RIGHT" },
      { key = "value", label = "Value", w = 98, justify = "RIGHT" }, { key = "share", label = "", w = 70, padL = 10 },
      { key = "how", label = "Price", w = 52 } } })
    views.inv = inv
    win:HookScript("OnShow", function() ns.RecordWorth(); ns.RefreshLedgerUI() end)
    win:HookScript("OnHide", function() if dropdown then dropdown:Hide() end end)
  end
  if win:IsShown() then win:Hide() else win:Show(); ns.RefreshLedgerUI() end
end
