-- GoldOracle: a bank-statement style record of every change to your gold, on every
-- character. The game only says "your gold changed", so each change is put in a
-- category from what you were doing at that moment: at a vendor, repairing, at the
-- mailbox (an auction sale is split by what was sold: Herbalism, Mining...), at the
-- auction house, trading, flying, training, looting, handing in a quest.
-- Also keeps a net worth history (gold + what bags and banks are worth) for the chart.
local _, ns = ...
local floor = math.floor

local MAX_TX = 6000
local WORTH_GAP = 1800          -- at most one net worth point per 30 minutes
local GRACE = 3                 -- seconds a context counts after its window closes

-- Categories: label and which side they are on (shown in this order).
ns.MoneyCats = {
  -- money in
  { key = "herb",     label = "Herbalism",               side = "in" },
  { key = "mining",   label = "Mining",                  side = "in" },
  { key = "skin",     label = "Skinning",                side = "in" },
  { key = "cloth",    label = "Cloth",                   side = "in" },
  { key = "ench",     label = "Enchanting materials",    side = "in" },
  { key = "alch",     label = "Potions, flasks, elixirs", side = "in" },
  { key = "elem",     label = "Elementals",              side = "in" },
  { key = "ahother",  label = "Other auction sales",     side = "in" },
  { key = "loot",     label = "Raw gold (looted)",       side = "in" },
  { key = "quest",    label = "Quest rewards",           side = "in" },
  { key = "vendor",   label = "Vendoring",               side = "in" },
  { key = "tradein",  label = "Incoming trade",          side = "in" },
  { key = "mailin",   label = "Mail from players",       side = "in" },
  { key = "otherin",  label = "Other income",            side = "in" },
  -- money out
  { key = "repair",   label = "Repairs",                 side = "out" },
  { key = "ahbuy",    label = "Auction house purchases", side = "out" },
  { key = "ahfee",    label = "Auction deposits",        side = "out" },
  { key = "vendbuy",  label = "Vendor purchases",        side = "out" },
  { key = "tradeout", label = "Outgoing trade",          side = "out" },
  { key = "mailout",  label = "Mail sent and postage",   side = "out" },
  { key = "flight",   label = "Flight paths",            side = "out" },
  { key = "train",    label = "Training",                side = "out" },
  { key = "otherout", label = "Other spending",          side = "out" },
}
ns.MoneyCatByKey = {}
for _, c in ipairs(ns.MoneyCats) do ns.MoneyCatByKey[c.key] = c end

-- What an auction sale counts as, from the item: GoldOracle's own list first, then the
-- game's item class (trade goods 7: cloth 5, leather 6, metal & stone 7, herb 9,
-- elemental 10, enchanting 12; consumables 0).
local CAT_OF = { herb = "herb", ore = "mining", bar = "mining", leather = "skin", cloth = "cloth",
  ench = "ench", flask = "alch", potion = "alch", elixir = "alch", elemental = "elem" }
local SUBCLASS = { [5] = "cloth", [6] = "skin", [7] = "mining", [9] = "herb", [10] = "elem", [12] = "ench" }
function ns.SaleCategory(id)
  local info = id and ns.Items[id]
  if info and CAT_OF[info.cat] then return CAT_OF[info.cat] end
  if id then
    local get = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
    local ok, _, _, _, _, _, classID, subID = pcall(get, id)
    if ok then
      if classID == 7 and SUBCLASS[subID] then return SUBCLASS[subID] end
      if classID == 0 then return "alch" end
    end
  end
  return "ahother"
end

local function charName()
  local n = UnitName and UnitName("player") or "?"
  return n
end

local function now() return GetTime and GetTime() or 0 end

-- Context, kept up to date by events (see Core.lua) and a few hooks.
local ctx = { until_ = {} }
local function mark(k, secs) ctx.until_[k] = now() + (secs or GRACE) end
local function active(k) return (ctx.until_[k] or 0) >= now() end
-- You can only be at one of these at a time: opening one clears the others, so a
-- window that somehow never reported closing can't claim later changes.
local PLACES = { merchant = true, mailbox = true, ah = true, trainer = true, taxi = true }
function ns.MoneyContext(k, open)
  if open then
    if PLACES[k] then
      for p in pairs(PLACES) do if p ~= k then ctx[p] = nil; ctx.until_[p] = nil end end
    end
    ctx[k] = true
  else
    ctx[k] = nil; mark(k)
  end
end
function ns.MoneyMark(k, secs) mark(k, secs) end
local function inCtx(k) return ctx[k] or active(k) end

-- Sale mails: what's in the mail you take money from decides the category.
local soldPat
local function saleItem(subject)
  if not soldPat then
    local fmt = AUCTION_SOLD_MAIL_SUBJECT or "Auction successful: %s"
    local a, b = fmt:match("^(.-)%%s(.*)$")
    local esc = function(x) return (x:gsub("([%(%)%.%+%-%*%?%[%]%^%$%%])", "%%%1")) end
    soldPat = a and ("^" .. esc(a) .. "(.+)" .. esc(b) .. "$") or "^Auction successful: (.+)$"
  end
  local name = subject and subject:match(soldPat)
  return name and name:gsub("%s*%(%d+%)%s*$", "")
end

local function onTakeMail(index)
  if not (GetInboxHeaderInfo and index) then return end
  local _, _, sender, subject, money = GetInboxHeaderInfo(index)
  if not money or money <= 0 then return end
  local name = saleItem(subject)
  local id
  if name then
    ns.BuildNameIndex()
    local e = ns.nameByLower and ns.nameByLower[string.lower(name)]
    id = e and e.id
    if not id and C_Item and C_Item.GetItemIDForItemInfo then id = C_Item.GetItemIDForItemInfo(name) end
  end
  ctx.mail = { amount = money, cat = name and ns.SaleCategory(id) or "mailin",
    note = name and ("sold " .. name) or (sender and ("from " .. sender) or nil), t = now() }
end

function ns.MoneyHooks()
  if not hooksecurefunc then return end
  if TakeInboxMoney then hooksecurefunc("TakeInboxMoney", onTakeMail) end
  if AutoLootMailItem then hooksecurefunc("AutoLootMailItem", onTakeMail) end
  if SendMail then hooksecurefunc("SendMail", function() mark("sendmail", 10) end) end
  if RepairAllItems then hooksecurefunc("RepairAllItems", function() mark("repair", 5) end) end
  if C_AuctionHouse then
    for _, fn in ipairs({ "PostCommodity", "PostItem" }) do
      if C_AuctionHouse[fn] then hooksecurefunc(C_AuctionHouse, fn, function() mark("post", 5) end) end
    end
  end
end

-- Which category a change of `delta` copper falls in, and a short note.
function ns.ClassifyMoney(delta)
  if delta > 0 then
    local m = ctx.mail
    if m and now() - m.t < 30 and inCtx("mailbox") then
      if math.abs(m.amount - delta) <= 1 then ctx.mail = nil; return m.cat, m.note end
    end
    if inCtx("trade") then return "tradein" end
    if inCtx("loot") then return "loot" end
    if active("quest") then return "quest" end
    if inCtx("merchant") then return "vendor" end
    if inCtx("mailbox") then return "mailin" end
    return "otherin"
  else
    if inCtx("trade") then return "tradeout" end
    if inCtx("merchant") then
      if active("repair") or (InRepairMode and InRepairMode()) then return "repair" end
      return "vendbuy"
    end
    if inCtx("ah") then return active("post") and "ahfee" or "ahbuy" end
    if inCtx("mailbox") then return "mailout", active("sendmail") and "sent mail" or "postage or COD" end
    if inCtx("taxi") then return "flight" end
    if inCtx("trainer") then return "train" end
    return "otherout"
  end
end

-- Called on PLAYER_MONEY.
local last
function ns.MoneyInit()
  last = GetMoney and GetMoney() or nil
  ns.db.money.since = ns.db.money.since or ns.Now()     -- when this record started
  ns.RecordWorth(true)
end

-- Every gold change since `from`, oldest first: the record above, plus auction sales and
-- purchases from the older ledger (mail) for the time before this record started, so
-- nothing is counted twice.
-- who: one character's transactions only (the Ledger's character picker); nil = everyone
function ns.MoneyTransactions(from, who)
  from = from or 0
  local since = ns.db.money.since or ns.Now()
  local out = {}
  for _, e in ipairs(ns.db.ledger.events) do
    if e.t >= from and e.t < since then
      local name = (e.name and e.name ~= "") and e.name or (e.id and ns.ItemName(e.id)) or "item"
      if e.type == "sold" and e.net and e.net == e.net then
        out[#out + 1] = { t = e.t, char = (e.char or "?"):gsub(" %(.*%)$", ""), amt = math.floor(e.net + 0.5),
          cat = ns.SaleCategory(e.id), note = "sold " .. name .. " (from the ledger)" }
      elseif e.type == "bought" and (e.cost or 0) > 0 then
        out[#out + 1] = { t = e.t, char = (e.char or "?"):gsub(" %(.*%)$", ""), amt = -math.floor(e.cost + 0.5),
          cat = "ahbuy", note = "bought " .. name .. " (from the ledger)" }
      end
    end
  end
  for _, x in ipairs(ns.db.money.tx) do if x.t >= from then out[#out + 1] = x end end
  if who then
    local mine = {}
    for _, x in ipairs(out) do if x.char == who then mine[#mine + 1] = x end end
    out = mine
  end
  table.sort(out, function(a, b) return a.t < b.t end)
  return out
end
function ns.OnMoneyTx()
  local cur = GetMoney and GetMoney()
  if not cur then return end
  if not last then last = cur; return end
  local delta = cur - last
  last = cur
  if delta == 0 then return end
  local cat, note = ns.ClassifyMoney(delta)
  local tx = ns.db.money.tx
  tx[#tx + 1] = { t = ns.Now(), char = charName(), amt = delta, cat = cat, note = note }
  while #tx > MAX_TX do table.remove(tx, 1) end
  if ns.ClearCache then ns.ClearCache("money") end
  ns.RecordWorth()
  if ns.RefreshLedgerUI then ns.RefreshLedgerUI() end
end

-- Quest hand-in: the reward's gold may have arrived just before this event, in which case
-- that entry is re-labelled; otherwise the next gain in 3 seconds counts as a quest reward.
function ns.MoneyQuestReward(money)
  money = tonumber(money)
  local tx = ns.db.money.tx
  local x = tx[#tx]
  if money and money > 0 and x and x.cat == "otherin" and x.amt == money and ns.Now() - x.t <= 3 then
    x.cat = "quest"
    if ns.ClearCache then ns.ClearCache("money") end
    return
  end
  mark("quest", 3)
end

-- Net worth: gold on all characters plus what their bags and banks are worth.
function ns.RecordWorth(force)
  local w = ns.db.money.worth
  local t = ns.Now()
  local lastP = w[#w]
  if not force and lastP and t - lastP[1] < WORTH_GAP then return end
  if ns.SnapshotChar then ns.SnapshotChar("gold") end
  local a = ns.Assets and ns.Assets() or { gold = GetMoney and GetMoney() or 0, items = 0 }
  local total = (a.gold or 0) + (a.items or 0)
  local per = {}
  for name, c in pairs(a.byChar or {}) do per[name] = floor(c.gold + c.items) end
  if lastP and t - lastP[1] < WORTH_GAP then lastP[2], lastP[3], lastP[4] = total, a.gold, per
  else w[#w + 1] = { t, total, a.gold, per } end
  if ns.CompactPrices then ns.CompactPrices(w, t) end   -- same thinning as prices: daily after 2 weeks
end

-- Totals by category since `days` ago (nil = all time).
function ns.MoneySummary(days, who)
  local from = days and (ns.Now() - days * 86400) or 0
  local s = { inTotal = 0, outTotal = 0, cats = {}, byChar = {}, n = 0 }
  for _, x in ipairs(ns.MoneyTransactions(from, who)) do
    do
      s.n = s.n + 1
      s.cats[x.cat] = (s.cats[x.cat] or 0) + x.amt
      if x.amt > 0 then s.inTotal = s.inTotal + x.amt else s.outTotal = s.outTotal - x.amt end
      local c = s.byChar[x.char] or { gain = 0, spent = 0 }
      s.byChar[x.char] = c
      if x.amt > 0 then c.gain = c.gain + x.amt else c.spent = c.spent - x.amt end
    end
  end
  s.net = s.inTotal - s.outTotal
  return s
end
