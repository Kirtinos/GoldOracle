-- GoldOracle: daily rhythm and flips (v0.19).
-- Prices, listings and sales move through the day: listings pile up in the morning and the
-- price drops, people buy in the evening and the price climbs. From the hourly snapshots
-- (the companion's, or your own scans) this works out each item's best hour to buy and to
-- sell, and turns the biggest gaps into flips: buy at the cheap hour, post at the dear one.
-- Spare file (see CONTRIBUTING.md): this file is in the .toc from v0.16.2 on.
local _, ns = ...
ns.spareLoaded = (ns.spareLoaded or 0) + 1   -- lets Core.lua check the spares loaded

local floor, max, min = math.floor, math.max, math.min
local DAY = 86400
local CUT = 0.05

-- Local clock offset from UTC in whole hours (the profile is kept in UTC hours).
function ns.HourOffset()
  local t = time()
  local l, u = date("*t", t), date("!*t", t)
  return (l.hour - u.hour) % 24
end
function ns.LocalHour(utcH) return (utcH + ns.HourOffset()) % 24 end
function ns.HourText(utcH) return string.format("%02d:00", ns.LocalHour(utcH)) end
local function utcHourNow() return tonumber(date("!%H", ns.Now())) end

-- Hour-of-day profile: hp (price / day's median), hq (listed / day's median), hs (sold per
-- day in that hour), indexed 1..24 for UTC hours 0..23. From the companion when it has
-- one, otherwise built from your own scans (needs 4 days with most hours scanned).
local function ownProfile(id)
  local h = ns.db.prices[id]
  if not h or #h < 40 then return nil end
  local per = {}
  local from = ns.Now() - 21 * DAY
  for _, s in ipairs(h) do
    if s[1] >= from and s[2] and s[2] > 0 then
      local d, hr = floor(s[1] / DAY), floor(s[1] / 3600) % 24
      per[d] = per[d] or {}
      local c = per[d][hr]
      if not c or s[2] < c[1] then per[d][hr] = { s[2], max(s[3] or 0, c and c[2] or 0) } end
    end
  end
  local function median(v)
    table.sort(v)
    local n = #v
    if n == 0 then return nil end
    return n % 2 == 1 and v[(n + 1) / 2] or (v[n / 2] + v[n / 2 + 1]) / 2
  end
  local rp, rq = {}, {}
  for i = 0, 23 do rp[i], rq[i] = {}, {} end
  local used = 0
  for _, hours in pairs(per) do
    local ps, qs, n = {}, {}, 0
    for _, v in pairs(hours) do ps[#ps + 1] = v[1]; qs[#qs + 1] = v[2]; n = n + 1 end
    if n >= 12 then
      local mp, mq = median(ps), median(qs)
      used = used + 1
      for hr, v in pairs(hours) do
        rp[hr][#rp[hr] + 1] = v[1] / mp
        if mq and mq > 0 then rq[hr][#rq[hr] + 1] = v[2] / mq end
      end
    end
  end
  if used < 4 then return nil end
  local hp, hq, hs, have = {}, {}, {}, 0
  for i = 0, 23 do
    hp[i + 1] = #rp[i] >= 3 and median(rp[i]) or nil
    hq[i + 1] = #rq[i] >= 3 and median(rq[i]) or 1
    hs[i + 1] = 0
    if hp[i + 1] then have = have + 1 end
  end
  if have < 18 then return nil end
  for i = 1, 24 do
    if not hp[i] then
      local a, b = hp[(i - 2) % 24 + 1], hp[i % 24 + 1]
      hp[i] = (a and b) and (a + b) / 2 or a or b or 1
    end
  end
  return { hp = hp, hq = hq, hs = hs, days = used, src = "your scans" }
end

function ns.HourProfile(id)
  return ns.Cached("hprof" .. tostring(id), 300, function()
    local m = ns.market and ns.market.items and ns.market.items[id]
    local f = m and m.f
    if f and type(f.hp) == "table" and #f.hp == 24 then
      local hp, hq, hs = {}, {}, {}
      for i = 1, 24 do
        hp[i] = (f.hp[i] or 1000) / 1000
        hq[i] = ((f.hq and f.hq[i]) or 1000) / 1000
        hs[i] = (f.hs and f.hs[i]) or 0
      end
      return { hp = hp, hq = hq, hs = hs, days = f.hd or 0, src = "companion" }
    end
    return ownProfile(id) or (ns.WideDay and ns.WideDay(id)) or false
  end) or nil
end

-- Hours next to the best one that are nearly as good (within 1.5%): the buy/sell window.
local function window(hp, best, better)
  local a, b = best, best
  for k = 1, 4 do
    local h = (best - k) % 24
    if better(hp[h + 1], hp[best + 1] * (better(1, 2) and 1.015 or 0.985)) then a = h else break end
  end
  for k = 1, 4 do
    local h = (best + k) % 24
    if better(hp[h + 1], hp[best + 1] * (better(1, 2) and 1.015 or 0.985)) then b = h else break end
  end
  return a, b
end

-- Best hours (UTC) to buy and to sell. Buying: the cheapest hour (ties: more listed).
-- Selling: the dearest hour among the hours when it actually sells (half the busiest hour
-- or more); without sales data, the dearest hour.
function ns.BestHours(prof)
  if not prof then return nil end
  local hp, hq, hs = prof.hp, prof.hq, prof.hs
  local buy, sell
  for h = 0, 23 do
    local i = h + 1
    if not buy or hp[i] < hp[buy + 1] - 1e-9 or (math.abs(hp[i] - hp[buy + 1]) < 1e-9 and hq[i] > hq[buy + 1]) then buy = h end
  end
  local busiest = 0
  for i = 1, 24 do busiest = max(busiest, hs[i] or 0) end
  for h = 0, 23 do
    local i = h + 1
    local sells = busiest <= 0 or (hs[i] or 0) >= busiest * 0.5
    if sells and (not sell or hp[i] > hp[sell + 1]) then sell = h end
  end
  sell = sell or buy
  local ba, bb = window(hp, buy, function(x, y) return x <= y end)
  local sa, sb = window(hp, sell, function(x, y) return x >= y end)
  local daySales = 0
  for i = 1, 24 do daySales = daySales + (hs[i] or 0) end
  return { buy = buy, sell = sell, buyFrom = ba, buyTo = bb, sellFrom = sa, sellTo = sb,
    spread = hp[sell + 1] / hp[buy + 1] - 1, buyIdx = hp[buy + 1], sellIdx = hp[sell + 1], daySales = daySales }
end

-- "04:00-06:00" in your local time.
function ns.WindowText(a, b)
  if a == b then return ns.HourText(a) end
  return string.format("%02d-%02d:00", ns.LocalHour(a), (ns.LocalHour(b) + 1) % 24)
end

-- Hours from now until a UTC hour comes round (0 = it's that hour now).
local function hoursUntil(h) return (h - utcHourNow()) % 24 end
ns.HoursUntil = hoursUntil
local function inWindow(a, b)
  local now = utcHourNow()
  local len = (b - a) % 24
  return ((now - a) % 24) <= len
end
ns.InHourWindow = inWindow

-- A flip plan for one item: what to pay, what to ask, how many, what it makes.
-- Prices come from the latest cheapest listing, moved to the buy/sell hour by the profile.
function ns.FlipPlan(id)
  local prof = ns.HourProfile(id)
  if not prof then return nil end
  local bh = ns.BestHours(prof)
  local m = ns.market and ns.market.items and ns.market.items[id]
  local f = m and m.f
  local cur, at = nil, nil
  if f and f.min and f.min > 0 then cur, at = f.min, f.ts end
  local own = ns.db.prices[id]
  local last = own and own[#own]
  if last and (not at or last[1] > at) then cur, at = last[2], last[1] end
  if not cur or cur <= 0 then return nil end
  local hr = floor((at or ns.Now()) / 3600) % 24
  local base = cur / prof.hp[hr + 1]                          -- the day's middle price
  local buyAt = floor(base * bh.buyIdx)
  local sellAt = max(1, floor(base * bh.sellIdx) - 1)         -- just under the evening price
  local dep = 0
  if ns.VendorPrice then dep = floor((ns.VendorPrice(id) or 0) * 0.15) end
  local each = floor(sellAt * (1 - CUT) - buyAt - dep)
  -- how many: about a quarter of what sells around the sell hour, within your spend cap
  local near = 0
  for k = -2, 2 do near = near + (prof.hs[(bh.sell + k) % 24 + 1] or 0) end
  local qty = max(1, floor(near * 0.25))
  if near <= 0 then qty = 1 end
  local cap = ns.SpendCap and ns.SpendCap() or 0
  if cap > 0 and buyAt > 0 then qty = max(1, min(qty, floor(cap / buyAt))) end
  return {
    id = id, name = ns.ItemName and ns.ItemName(id) or ("item " .. id), prof = prof, hours = bh,
    cur = cur, base = base, buyAt = buyAt, sellAt = sellAt, deposit = dep, each = each, qty = qty,
    perDay = each * qty, spread = bh.spread, daySales = bh.daySales, near = near,
  }
end

-- Today's flips: every item with a daily rhythm worth trading, best gold per day first.
function ns.FlipCandidates()
  return ns.Cached("flipcands", 60, function()
    local ids = {}
    for id in pairs((ns.market and ns.market.items) or {}) do ids[id] = true end
    for id in pairs(ns.db.prices) do ids[id] = true end
    local out = {}
    for id in pairs(ids) do
      if type(id) == "number" then
        local p = ns.FlipPlan(id)
        if p and p.spread >= 0.06 and p.each > 0 and (p.daySales >= 2 or p.prof.src ~= "companion") then
          out[#out + 1] = p
        end
      end
    end
    table.sort(out, function(a, b) return a.perDay > b.perDay end)
    return out
  end)
end

-- Your flips ---------------------------------------------------------------------------
-- ns.db.flips[id] = { added = t, buyAt, sellAt, qty }: items you decided to flip. What
-- you bought and sold since comes from the Ledger.
function ns.FlipList()
  ns.db.flips = ns.db.flips or {}
  return ns.db.flips
end

function ns.AddFlip(p)
  if not p then return end
  ns.FlipList()[p.id] = { added = ns.Now(), buyAt = p.buyAt, sellAt = p.sellAt, qty = p.qty, name = p.name }
  ns.ClearCache("flipcands")
  ns.Print(string.format("Flip added: %s. Buy up to %d at %s or less around %s, post at %s around %s.",
    p.name, p.qty, ns.Money(p.buyAt), ns.WindowText(p.hours.buyFrom, p.hours.buyTo),
    ns.Money(p.sellAt), ns.WindowText(p.hours.sellFrom, p.hours.sellTo)))
  if ns.RefreshFlipUI then ns.RefreshFlipUI() end
end

function ns.RemoveFlip(id)
  ns.FlipList()[id] = nil
  ns.ClearCache("flipcands")
  if ns.RefreshFlipUI then ns.RefreshFlipUI() end
end

-- Where a flip stands: bought and sold since you added it, what you hold, what's next.
function ns.FlipStatus(id)
  local f = ns.FlipList()[id]
  if not f then return nil end
  local bought, spent, sold, earned, realized = 0, 0, 0, 0, 0
  local name = f.name and string.lower(f.name)
  for _, e in ipairs(ns.db.ledger.events) do
    if (e.char or ""):gsub(" %(.*%)$", "") == ns.CharKey() and (e.t or 0) >= f.added and ((e.id and e.id == id) or (name and e.name and string.lower(e.name) == name)) then
      if e.type == "bought" then bought = bought + (e.qty or 0); spent = spent + (e.cost or 0)
      elseif e.type == "sold" and e.strat == "flipped" then
        sold = sold + (e.qty or 0); earned = earned + (e.net or 0)
        realized = realized + (e.net or 0) - (e.cost or 0)
      end
    end
  end
  local have = ns.CountOwned and ns.CountOwned(id) or 0
  local p = ns.FlipPlan(id)
  local stage
  if have > 0 then stage = "sell" elseif bought >= (f.qty or 1) and sold > 0 then stage = "done" else stage = "buy" end
  return { flip = f, plan = p, bought = bought, spent = spent, sold = sold, earned = earned, have = have, stage = stage,
    profit = realized }
end

-- Reminders: a chat line when a buy or sell window opens for one of your flips.
local reminded = {}
local function remind()
  if not ns.db or ns.db.opts.flipRemind == false then return end
  local day = floor(ns.Now() / DAY)
  for id in pairs(ns.FlipList()) do
    local st = ns.FlipStatus(id)
    local p = st and st.plan
    if p then
      local key, line
      if st.stage == "buy" and inWindow(p.hours.buyFrom, p.hours.buyTo) then
        key = "b" .. id .. ":" .. day
        line = string.format("Flip: buy %s now, up to %d at %s or less (cheapest %s).", p.name, p.qty, ns.Money(p.buyAt),
          ns.WindowText(p.hours.buyFrom, p.hours.buyTo))
      elseif st.stage == "sell" and inWindow(p.hours.sellFrom, p.hours.sellTo) then
        key = "s" .. id .. ":" .. day
        line = string.format("Flip: post your %d %s now at %s (dearest %s).", st.have, p.name, ns.Money(p.sellAt),
          ns.WindowText(p.hours.sellFrom, p.hours.sellTo))
      end
      if key and not reminded[key] then
        reminded[key] = true
        ns.Print(line)
        if PlaySound and SOUNDKIT and SOUNDKIT.TELL_MESSAGE then pcall(PlaySound, SOUNDKIT.TELL_MESSAGE) end
      end
    end
  end
end
ns.FlipRemind = remind

local starter = CreateFrame("Frame")
starter:RegisterEvent("PLAYER_ENTERING_WORLD")
starter:SetScript("OnEvent", function(self)
  self:UnregisterEvent("PLAYER_ENTERING_WORLD")
  if C_Timer and C_Timer.NewTicker then
    C_Timer.After(20, remind)
    C_Timer.NewTicker(60, remind)
  end
end)
