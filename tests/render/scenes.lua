-- Sample data and one picture per window. Run: lua-host scenes.lua (from tests/render)
dofile((os.getenv("GOLDORACLE_DIR") or "../..") .. "/tests/render/sim.lua")
local ns = NS
local OUT = os.getenv("OUT") or "."
local DAY = 86400
local now = ns.Now()
math.randomseed(7)

-- prices: 30 days, every 12 hours, with listed counts
local items = { [13463] = 8060, [13468] = 421000, [13510] = 680000, [8846] = 7100, [12363] = 92000, [14047] = 1050,
  [13466] = 6000, [14256] = 56000, [7078] = 18000, [12360] = 194000 }
local shape = { [13463] = function(d) return d < 15 and (0.92 + d * 0.012) or (1.10 - (d - 15) * 0.008) end }
for id, base in pairs(items) do
  local h = {}
  for i = 60, 0, -1 do
    local d = (60 - i) / 2
    local k = shape[id] and shape[id](d) or (1 + 0.06 * math.sin(d / 4))
    h[#h + 1] = { now - i * DAY / 2, math.floor(base * k * (0.97 + math.random() * 0.06)), math.random(300, 1400) }
  end
  h[#h][2] = base
  ns.db.prices[id] = h
  ns.db.watch[id] = (id == 13463 or id == 13468) or nil
end
ns.market = ns.market or {}
ns.market.generated = now - 12 * 60
ns.db.pastUntil = now - 14 * DAY
-- news and events
ns.db.signals = {
  { id = 13463, name = "Dreamfoil", kind = "craft", dir = -1, mag = 0.2, conf = 0.8, reason = "recipes need less of it: demand falls",
    src = "2026-12-11 hotfix", t = now - 5 * DAY, url = "https://example.invalid/hotfix" },
  { id = 13463, name = "Dreamfoil", kind = "announce", dir = 1, mag = 0.03, conf = 0.4, reason = "Blackwing Lair opens Jan 13: raid demand",
    src = "Forever roadmap", url = "https://example.invalid/post", t = now - 20 * DAY },
  { id = 13510, name = "Flask of the Titans", kind = "announce", dir = 1, mag = 0.06, conf = 0.6, reason = "Blackwing Lair opens: flask demand",
    src = "blue post", t = now - 1 * DAY },
}
ns.db.events = {
  { name = "Feast of Winter Veil", t = now - 2 * DAY, endT = now + 17 * DAY, kind = "holiday", items = { 6889 } },
  { name = "Darkmoon Faire", t = now + 19 * DAY, endT = now + 25 * DAY, kind = "holiday" },
  { name = "Blackwing Lair opens", t = now + 28 * DAY, kind = "raid", auto = true },
}
-- ledger: sales, buys, gold changes on two characters
local L = ns.db.ledger.events
local function ev(t) L[#L + 1] = t end
ev({ type = "sold", name = "Dreamfoil", id = 13463, qty = 40, net = 40 * 8810, cost = 0, strat = "looted", t = now - 7 * DAY, char = "Zug" })
ev({ type = "bought", name = "Dreamfoil", id = 13463, qty = 20, cost = 20 * 7140, t = now - 20 * DAY, char = "Zug" })
ev({ type = "sold", name = "Flask of the Titans", id = 13510, qty = 3, net = 3 * 670000, cost = 3 * 500000, strat = "flipped", t = now - 2 * DAY, char = "Zug" })
ns.db.money.since = now - 9 * DAY
local cats = { { "herb", 1012000 }, { "alch", 660500 }, { "skin", 364000 }, { "loot", 221000 }, { "vendor", 120700 }, { "quest", 73000 },
  { "tradein", 50000 }, { "mailin", 50000 }, { "repair", -129500 }, { "ahbuy", -397000 }, { "ahfee", -82000 }, { "flight", -46500 }, { "vendbuy", -29000 } }
for i, c in ipairs(cats) do
  ns.db.money.tx[#ns.db.money.tx + 1] = { t = now - (i % 7) * DAY - i * 3000, char = (i % 3 == 0) and "Huntoid" or "Zug", amt = c[2], cat = c[1] }
end
ns.db.chars["Zug"] = { gold = 5880000, bags = { [13463] = 40, [8846] = 12 }, bank = {}, class = "ROGUE" }
ns.db.chars["Huntoid"] = { gold = 2110000, bags = {}, bank = {}, class = "HUNTER" }
ns.db.chars["Healbot"] = { gold = 1180000, bags = {}, bank = {}, class = "PRIEST" }
ns.db.money.worth = {}
for i = 7 * 6, 0, -1 do
  local t = now - i * DAY / 6
  local v = 7000000 + (42 - i) * 120000 + math.random(0, 200000)
  ns.db.money.worth[#ns.db.money.worth + 1] = { t, v, v * 0.6, { Zug = v * 0.7, Huntoid = v * 0.2, Healbot = v * 0.1 } }
end
-- graded forecasts for the track record card
ns.db.grades = {}
for i = 1, 48 do ns.db.grades[i] = { t = now - (48 - i) * DAY / 2, pct = -0.1, actual = (i % 3 == 0) and 0.05 or -0.09, hit = i % 3 ~= 0, dirHit = i % 4 ~= 0 } end

if os.getenv("NOMEDIA") then ns.MEDIA = nil end
local theme = os.getenv("THEME")
if os.getenv("GO_FONT_SIZE") then ns.db.opts.fontSize = tonumber(os.getenv("GO_FONT_SIZE")); ns.ApplyFonts() end
if theme then ns.SetTheme(theme) end
local suffix = theme and ("-" .. theme) or ""
if os.getenv("GO_FONT_SIZE") then suffix = suffix .. "-" .. os.getenv("GO_FONT_SIZE") end

-- Forecast
ns.ToggleMain()
SETTLE(); ns.RefreshUI()
DUMP(OUT .. "/forecast" .. suffix .. ".json", { GoldOracleFrame })
-- Chart window
ns.ShowChart(ns.Predict(13463))
SETTLE(); ns.ShowChart(ns.Predict(13463))
DUMP(OUT .. "/chart" .. suffix .. ".json", { GoldOracleChart })
GoldOracleChart:Hide()
-- a spike after a hotfix and a dip during a holiday: the chart links each move to its cause
do
  local id = 8836          -- Arthas' Tears
  local h = {}
  for i = 28, 0, -1 do
    local d = 14 - i / 2
    local v = 13000
    if d >= 6.5 and d <= 9 then v = 13000 + (d - 6.5) / 2.5 * 10500 end       -- climbs after the hotfix
    if d > 9 and d <= 10 then v = 23500 - (d - 9) * 11000 end                -- falls back
    if d > 10.5 and d <= 12 then v = 12500 - (d - 10.5) / 1.5 * 3800 end     -- holiday glut
    if d > 12 then v = 8700 + (d - 12) * 2300 end
    h[#h + 1] = { now - i * DAY / 2, math.floor(v * (0.985 + math.random() * 0.03)), math.random(200, 600) }
  end
  ns.db.prices[id] = h
  table.insert(ns.db.signals, { id = id, name = "Arthas' Tears", kind = "craft", dir = 1, mag = 0.2, conf = 0.8,
    reason = "Flask of Supreme Power now needs more of it", src = "2026-12-08 hotfix", t = now - 6.6 * DAY })
  table.insert(ns.db.events, { name = "Gift-giving weekend", t = now - 3.6 * DAY, endT = now - 2 * DAY, kind = "holiday" })
  ns.ClearCache()
  ns.ShowChart(ns.Predict(id)); SETTLE(); ns.ShowChart(ns.Predict(id))
  DUMP(OUT .. "/chart-moves" .. suffix .. ".json", { GoldOracleChart })
  -- click the peak: the side panel shows that moment
  local peak
  for _, pt in ipairs(ns.db.prices[id]) do if not peak or pt[2] > peak[2] then peak = pt end end
  GoldOracleChart.chart.picked = peak
  ns.ShowChart(ns.Predict(id), true); ns.ChartPicked(peak); SETTLE()
  DUMP(OUT .. "/chart-moment" .. suffix .. ".json", { GoldOracleChart })
  -- click a long row: the whole text in a small window
  local rows = {}
  for _, k in ipairs(GoldOracleChart.rows) do if k.fullText and k:IsShown() then rows[#rows + 1] = k end end
  if rows[1] then
    rows[1]:GetScript("OnEnter")(rows[1]); SETTLE()
    DUMP(OUT .. "/chart-popup" .. suffix .. ".json", { GoldOracleChart, GoldOracleTextPopup })
    GoldOracleTextPopup:Hide()
  end
  -- compare: two more items, and the picker
  GoldOracleChart.chart.picked = false
  ns.ShowChart(ns.Predict(id)); SETTLE()
  ns.ShowComparePicker(); SETTLE()
  ns.SetChartCompares({ { id = 13463, name = "Dreamfoil", pts = ns.db.prices[13463] }, { id = 13467, name = "Icecap", pts = ns.db.prices[13467] } })
  ns.RefreshComparePicker(); SETTLE()
  GoldOracleChart:SetSize(900, 610)
  GoldOracleCompare:ClearAllPoints(); GoldOracleCompare:SetPoint("TOPLEFT", GoldOracleChart, "TOPRIGHT", 8, 0)
  DUMP(OUT .. "/chart-compare" .. suffix .. ".json", { GoldOracleChart, GoldOracleCompare })
  GoldOracleCompare:Hide(); ns.SetChartCompares(nil)
  GoldOracleChart:SetSize(760, 520); ns.ShowChart(ns.Predict(id), true); ns.ChartPicked(peak); SETTLE()
  DUMP(OUT .. "/chart-moment-small" .. suffix .. ".json", { GoldOracleChart })
  GoldOracleChart:SetSize(900, 610)
  GoldOracleChart.chart.picked = false
  GoldOracleChart:Hide()
end
-- Operations with deals
ns.deals = {
  { id = 13468, name = "Black Lotus", kind = "resale", qty = 2, maxUnit = 315000, relist = 421000, profit = 94000, roi = 0.30, days = 0.4, score = 9, cost = 630000 },
  { id = 13510, name = "Flask of the Titans", kind = "resale", qty = 1, maxUnit = 520000, relist = 660000, profit = 129000, roi = 0.25, days = 2, score = 8.6, cost = 520000,
    notes = { "14 sold this week" } },
  { id = 12363, name = "Arcane Crystal", kind = "vendor", qty = 4, maxUnit = 74000, relist = 92000, profit = 13500, roi = 0.2, days = 1.1, score = 6, cost = 296000 },
  { id = 14047, name = "Runecloth", kind = "resale", qty = 20, maxUnit = 800, relist = 1050, profit = 3800, roi = 0.24, days = 0.6, score = 4, cost = 16000, crash = true },
  { id = 7078, name = "Essence of Fire", kind = "blackwater", qty = 3, maxUnit = 14000, relist = 18000, profit = 9000, roi = 0.21, days = 1.5, score = 3, cost = 42000, typo = false },
}
for _, d in ipairs(ns.deals) do d.t = now - 120 end
do
  local oldName, oldMoney = UnitName, GetMoney
  UnitName = function() return "Kirtinos" end
  GetMoney = function() return 12406000 end
  ns.db.chars.Kirtinos = {bags = {[13468]=1},bank={},gold=12406000}
  ns.LedgerAcquire("Dreamfoil","bought",40,240000)
  ns.LedgerAcquire("Black Lotus","bought",1,390000)
  ns.LedgerAcquire("Arcane Crystal","bought",1,82500)
  ns.TradeStock()["Arcane Crystal"].lots[1].t = now-9*DAY
  ns.market.generated = now - 1620
  ns.ShowPane("today"); SETTLE()
  DUMP(OUT .. "/today" .. suffix .. ".json", { GoldOracleToday })
  ns.TodayView("invest"); SETTLE()
  DUMP(OUT .. "/invest" .. suffix .. ".json", { GoldOracleToday })
  GoldOracleToday:Hide()
  UnitName, GetMoney = oldName, oldMoney
end
ns.lastPass = { t = now - 120, label = "Snipe pass", items = 148, secs = 41 }
ns.ToggleOperations()
ns.OperationsSelect(1, 2)
DUMP(OUT .. "/operations" .. suffix .. ".json", { GoldOracleOperations })
-- Ledger
ns.ToggleLedger()
DUMP(OUT .. "/ledger" .. suffix .. ".json", { GoldOracleLedger })
ns.db.opts.worthChar = "Zug"; ns.RefreshLedgerUI()
DUMP(OUT .. "/ledger-char" .. suffix .. ".json", { GoldOracleLedger })
ns.db.opts.worthChar = nil
ns.db.chars["Zug"].bank = { [13468] = 3, [14047] = 160 }
ns.db.chars["Huntoid"].bags = { [13463] = 12, [12363] = 6, [7078] = 9 }
ns.SetLedgerView("inv")
DUMP(OUT .. "/ledger-inv" .. suffix .. ".json", { GoldOracleLedger })
ns.SetLedgerView("overview")
-- Tools (crafting)
for _, k in ipairs({ "crafting", "cooldowns", "alerts" }) do ns.SetModule(k, true) end
CORE:Fire("TRADE_SKILL_SHOW"); RUN_TIMERS()
ns.AddAlert(13468, "<", 400000)
ns.OpenTool("crafting")
ns.ToolsSelect(1)
DUMP(OUT .. "/tools" .. suffix .. ".json", { GoldOracleTools })
-- Flip: daily profiles for a few items (cheap at 03-05 UTC, dear at 18-20 UTC)
ns.market.items = ns.market.items or {}
local function profile(depth, rise, sales)
  local hp, hq, hs = {}, {}, {}
  for h = 0, 23 do
    local v = 1 + rise * math.exp(-((h - 19) ^ 2) / 6) - depth * math.exp(-((h - 4) ^ 2) / 5)
    hp[h + 1] = math.floor(v * 1000)
    hq[h + 1] = math.floor((1 + 0.5 * math.exp(-((h - 4) ^ 2) / 8) - 0.2 * math.exp(-((h - 19) ^ 2) / 8)) * 1000)
    hs[h + 1] = math.floor(sales * (0.3 + 1.4 * math.exp(-((h - 19) ^ 2) / 10)) * 10) / 10
  end
  return hp, hq, hs
end
for id, d in pairs({ [13463] = { 0.07, 0.06, 30 }, [13468] = { 0.05, 0.05, 1.5 }, [14047] = { 0.09, 0.08, 80 }, [8846] = { 0.06, 0.05, 12 },
    [12363] = { 0.04, 0.05, 3 }, [7078] = { 0.08, 0.04, 5 } }) do
  local hp, hq, hs = profile(d[1], d[2], d[3])
  ns.market.items[id] = { f = { min = items[id], ts = now - 600, hp = hp, hq = hq, hs = hs, hd = 14 } }
end
ns.db.flips = { [8846] = { added = now - DAY, buyAt = 6700, sellAt = 7500, qty = 12, name = "Gromsblood" },
  [13463] = { added = now - 3 * DAY, buyAt = 7600, sellAt = 8600, qty = 20, name = "Dreamfoil" } }
ev({ type = "bought", name = "Gromsblood", id = 8846, qty = 12, cost = 12 * 6650, t = now - DAY / 2, char = "Zug" })
ev({ type = "sold", name = "Runecloth", id = 14047, qty = 20, net = 20 * 1080, cost = 20 * 960, strat = "flipped", t = now - 3 * DAY, char = "Zug" })
ev({ type = "sold", name = "Dreamfoil", id = 13463, qty = 20, net = 20 * 8350, cost = 20 * 7550, strat = "flipped", t = now - DAY, char = "Zug" })
ns.ClearCache()
ns.OpenFlip("today")
ns.FlipSelect(1)
DUMP(OUT .. "/flip" .. suffix .. ".json", { GoldOracleFlip })
ns.OpenFlip("mine")
ns.FlipSelect(1)
DUMP(OUT .. "/flip-mine" .. suffix .. ".json", { GoldOracleFlip })
GoldOracleFlip:Hide()
-- Market tab: the whole house
do
  local function b36(n) local d, o = "0123456789abcdefghijklmnopqrstuvwxyz", "" repeat local r = n % 36; o = d:sub(r + 1, r + 1) .. o; n = math.floor(n / 36) until n == 0 return o end
  local grid = {}
  for k = 16, 1, -1 do grid[#grid + 1] = now - 14 * DAY - k * DAY end
  for k = 72, 1, -1 do grid[#grid + 1] = now - 2 * DAY - k * 4 * 3600 end
  for k = 47, 0, -1 do grid[#grid + 1] = now - k * 3600 end
  local wide, all, day = {}, {}, {}
  local ids = { 13468, 13463, 13464, 13465, 13466, 13467, 8831, 8836, 8838, 8839, 8845, 8846, 3820, 2589, 2592, 4306, 4338, 14047, 12359, 12360 }
  for n, id in ipairs(ids) do
    local p = 2000 + n * 3100 + (id == 13468 and 150000 or 0)
    local ps, qs, prev = {}, {}, p
    for k = 1, #grid do
      local wave = 1 + 0.08 * math.sin(k / 9 + n) + (k > #grid - 30 and id == 13468 and -0.004 * (k - #grid + 30) or 0)
      local v = math.floor(p * wave)
      local d = math.floor((v / prev - 1) * 2000 + 0.5)
      ps[k] = (k == 1) and b36(v) or (d == 0 and "=" or ((d > 0 and "+" or "-") .. b36(math.abs(d))))
      prev = math.floor(prev * (1 + d / 2000) + 0.5)
      qs[k] = b36(200 + math.floor(120 * math.abs(math.sin(k / 5 + n))))
    end
    wide[id] = table.concat(ps, ";") .. "|" .. table.concat(qs, ";")
    all[id] = { prev, 300 + n * 17, (n * 37) % 260 }
    local hp, hq, hs = {}, {}, {}
    for h = 0, 23 do
      hp[#hp + 1] = tostring(1000 + math.floor(90 * math.sin((h - 9) / 24 * 2 * math.pi)))
      hq[#hq + 1] = tostring(1000 - math.floor(150 * math.sin((h - 9) / 24 * 2 * math.pi)))
      hs[#hs + 1] = tostring((h >= 17 and h <= 21) and 14 or 3)
    end
    day[id] = table.concat(hp, ",") .. "|" .. table.concat(hq, ",") .. "|" .. table.concat(hs, ",") .. "|9"
  end
  ns.market.wideTs, ns.market.wide, ns.market.wideDay, ns.market.all, ns.market.allTs = grid, wide, day, all, now - 900
  ns.ShowPane("market"); SETTLE()
  ns.MarketSelect(1); SETTLE(); ns.MarketSelect(1); SETTLE()
  DUMP(OUT .. "/market" .. suffix .. ".json", { GoldOracleMarket })
  ns.MarketSearch("lotus"); ns.MarketSelect(1); SETTLE()
  DUMP(OUT .. "/market-search" .. suffix .. ".json", { GoldOracleMarket })
  local h, a = ns.MarketHistory(13468)
  ns.ShowChart(ns.MarketChartData(13468, "Black Lotus", h, a)); SETTLE(); ns.ShowChart(ns.MarketChartData(13468, "Black Lotus", h, a)); SETTLE()
  DUMP(OUT .. "/market-big" .. suffix .. ".json", { GoldOracleChart })
  local old = ns.market.items[13468]
  local jump = #h - 12
  local base = h[jump-1][2]
  local raised = math.floor(base * 2.3)
  local sample = {}
  for i, pt in ipairs(h) do sample[i] = i < jump and pt or {pt[1], raised, i == jump and 5 or 214} end
  ns.market.items[13468] = { f = { rs = { t = h[jump][1], base = base, price = raised, units = 214, relist = raised } } }
  ns.ShowChart(ns.MarketChartData(13468, "Black Lotus", sample, {raised,214,214})); SETTLE()
  DUMP(OUT .. "/market-buyout" .. suffix .. ".json", { GoldOracleChart })
  ns.market.items[13468] = old
  GoldOracleChart:Hide()
  ns.MarketSearch(""); ns.market.wide[13463] = nil; ns.MarketSearch("dreamfoil"); ns.MarketSelect(1); SETTLE()
  DUMP(OUT .. "/market-new" .. suffix .. ".json", { GoldOracleMarket })
  GoldOracleMarket:Hide()
end
ns.ShowPane("forecast"); ns.RefreshUI()
DUMP(OUT .. "/forecast-hours" .. suffix .. ".json", { GoldOracleFrame })
-- footer: hover "new posts today", then the window that stays
do
  table.insert(ns.db.signals, { id = 13463, name = "Dreamfoil", kind = "announce", dir = -1, mag = 0.1, conf = 0.5,
    reason = "easier to get, more supply", src = "Herbalism changes coming", url = "https://example.invalid/herb",
    line = "Herb nodes will respawn faster in all level 50+ zones.", t = now - 2 * 3600 })
  table.insert(ns.db.signals, { id = 13464, name = "Golden Sansam", kind = "announce", dir = -1, mag = 0.1, conf = 0.5,
    reason = "easier to get, more supply", src = "Herbalism changes coming", url = "https://example.invalid/herb", t = now - 2 * 3600 })
  table.insert(ns.db.signals, { id = 13510, name = "Flask of the Titans", kind = "craft", dir = 1, mag = 0.1, conf = 0.6,
    reason = "recipe now needs more Stonescale Oil", src = "2026-12-18 hotfix", t = now - 5 * 3600 })
  for i, n in ipairs({ "Sungrass", "Blindweed", "Gromsblood", "Icecap", "Plaguebloom", "Mountain Silversage" }) do
    table.insert(ns.db.signals, { id = 13465 + i, name = n, kind = "announce", dir = -1, mag = 0.1, conf = 0.5,
      reason = "blue post: Herbalism: easier to get, more supply", src = "Herbalism changes coming", url = "https://example.invalid/herb", t = now - 2 * 3600 })
  end
  for i = 1, 5 do
    table.insert(ns.db.signals, { id = 20000 + i, name = "Potion " .. i, kind = "drop", dir = 1, mag = 0.1, conf = 0.5,
      reason = "source removed: supply falls", src = "WoW: Forever Hotfixes - December 17, 2026 (post 27) / 2026-12-17", t = now - 9 * 3600 })
  end
  ns.ClearCache(); ns.RefreshUI(); SETTLE()
  local part
  for _, p in ipairs(GoldOracleFrame.footer.parts) do if p.hit and p.hit:IsShown() then part = p end end
  if part then
    part.hit:GetScript("OnEnter")(part.hit); SETTLE()
    DUMP(OUT .. "/posts-hover" .. suffix .. ".json", { GoldOracleFrame, GoldOracleTextPopup })
    GoldOracleTextPopup:Hide()
  end
  ns.ShowTodayPosts(); SETTLE()
  DUMP(OUT .. "/posts-window" .. suffix .. ".json", { GoldOracleTodayPosts })
  GoldOracleTodayPosts:Hide()
end
for _, p in pairs(ns.panes) do p:Hide() end
-- dialogs
ns.ToggleModules(); DUMP(OUT .. "/settings" .. suffix .. ".json", { GoldOracleModules }); ns.ToggleModules()
ns.ToggleSniperSettings(); DUMP(OUT .. "/sniper" .. suffix .. ".json", { GoldOracleSniper }); ns.ToggleSniperSettings()
ns.ToggleEvents(); DUMP(OUT .. "/events" .. suffix .. ".json", { GoldOracleEvents }); ns.ToggleEvents()
ns.ShowPaste(); DUMP(OUT .. "/paste" .. suffix .. ".json", { GoldOraclePaste }); GoldOraclePaste:Hide()
ns.ShowLink("https://example.invalid/hotfixes-december-11", "Dec 11 hotfix · Blizzard forums"); DUMP(OUT .. "/link" .. suffix .. ".json", { GoldOracleLinkBox })
-- small pieces
for _, p in pairs(ns.panes) do p:Hide() end
ns.ProgressStart("Snipe pass · Arcane Crystal", 148, function() end)
ns.ProgressUpdate(92)
GoldOracleProgress.value = 0.62; GoldOracleProgress.bar:SetValue(0.62)
GoldOracleProgress:ClearAllPoints(); GoldOracleProgress:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 40, -40)
DUMP(OUT .. "/progress" .. suffix .. ".json", { GoldOracleProgress })
ns.Menu({ { text = "Price chart" }, { text = "Explain in chat" }, { text = "Watch this item" }, { sep = true }, { text = "Find on AH", disabled = true },
  { text = "Source: Dec 11 hotfix" } }, "Dreamfoil")
GoldOracleMenu:ClearAllPoints(); GoldOracleMenu:SetPoint("TOPLEFT", UIParent, "TOPLEFT", 40, -140)
DUMP(OUT .. "/menu" .. suffix .. ".json", { GoldOracleMenu })
