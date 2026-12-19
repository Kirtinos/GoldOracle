-- GoldOracle: the "Market" tab. Every item on your auction house: search it, see its price
-- over 30 days with how many were listed, what sold in the last 24 hours, and its best hours
-- to buy and sell. The companion packs each item's history into one short string; it is
-- only unpacked when you open that item, so the whole house costs little at login.
local _, ns = ...
ns.spareLoaded = (ns.spareLoaded or 0) + 1   -- lets Core.lua check the spares loaded

local floor, max, min = math.floor, math.max, math.min
local DAY = 86400
local function count(n) return n >= 1000 and ns.Short(n) or tostring(floor(n)) end
local SHOW = 300               -- rows listed at most (search narrows it down)

-- Unpacking --------------------------------------------------------------------------
-- "price;+3;=;;price|qty;=;;qty": base 36, empty = not listed then, "=" = same as before,
-- "+x"/"-x" = changed by x/2000 from the value before (prices only).
local function unpack(s, rel)
  local out, prev, k = {}, nil, 0
  for f in (s .. ";"):gmatch("([^;]*);") do
    k = k + 1
    if f == "" then prev = nil
    elseif f == "=" then out[k] = prev
    else
      local c = f:sub(1, 1)
      if (c == "+" or c == "-") and prev then
        local d = tonumber(f:sub(2), 36) * (c == "+" and 1 or -1)
        prev = floor(prev * (1 + d / 2000) + 0.5)
      else
        prev = tonumber(f, 36)
      end
      out[k] = prev
    end
  end
  return out, k
end
ns.UnpackWide = unpack

local cache, order = {}, {}
-- Whole-house history for one item: { {t, price, listed}, ... } oldest first, or nil.
function ns.WideHistory(id)
  if cache[id] then return cache[id] end
  local m = ns.market
  local s = m and m.wide and m.wide[id]
  local grid = m and m.wideTs
  if not s or not grid then return nil end
  local ps, qs = s:match("^([^|]*)|?(.*)$")
  local p = unpack(ps or "", true)
  local q = unpack(qs or "", false)
  local h = {}
  for k, t in ipairs(grid) do
    if p[k] then h[#h + 1] = { t, p[k], q[k] } end
  end
  cache[id] = h; order[#order + 1] = id
  if #order > 30 then cache[table.remove(order, 1)] = nil end    -- keep the last 30 opened
  return h
end

-- An item's day from the companion: the same shape ns.HourProfile returns.
function ns.WideDay(id)
  local m = ns.market
  local s = m and m.wideDay and m.wideDay[id]
  if not s then return nil end
  local a, b, c, d = s:match("^([^|]*)|([^|]*)|([^|]*)|(%d+)$")
  if not a then return nil end
  local hp, hq, hs = {}, {}, {}
  for v in a:gmatch("[^,]+") do hp[#hp + 1] = tonumber(v) / 1000 end
  for v in b:gmatch("[^,]+") do hq[#hq + 1] = tonumber(v) / 1000 end
  for v in c:gmatch("[^,]+") do hs[#hs + 1] = tonumber(v) end
  if #hp ~= 24 or #hq ~= 24 or #hs ~= 24 then return nil end
  return { hp = hp, hq = hq, hs = hs, days = tonumber(d), src = "companion" }
end

-- Names ------------------------------------------------------------------------------
-- The game knows an item's name once it has loaded it: ask for the ones we don't know a few
-- at a time in the background and keep them (ns.db.mnames), so search works for everything.
local loader, win            -- win: the tab (made further down)
local idsFor, idsCache, namesVersion, leftCount = nil, nil, 0, nil   -- see ns.MarketIds
-- A real name, or nil: the game can answer "" for an item it hasn't loaded yet.
local function real(n) if type(n) == "string" and n ~= "" then return n end end
local function nameOf(id) return real(ns.ItemName(id)) end

local function knownName(id)
  ns.db.mnames = ns.db.mnames or {}
  local n = nameOf(id)
  if n then return n end
  local get = C_Item and C_Item.GetItemNameByID
  n = real(get and get(id)) or real(GetItemInfo and GetItemInfo(id))
  if n then
    ns.db.mnames[id] = n
    namesVersion = namesVersion + 1
    if leftCount and leftCount > 0 then leftCount = leftCount - 1 end
  end
  return n
end

-- Every item id on the house, worked out once per market file (not on every refresh).
function ns.MarketIds()
  local m = ns.market
  if idsCache and idsFor == m then return idsCache end
  local ids, seen = {}, {}
  for id in pairs((m and m.all) or {}) do if not seen[id] then seen[id] = true; ids[#ids + 1] = id end end
  for id in pairs((m and m.wide) or {}) do if not seen[id] then seen[id] = true; ids[#ids + 1] = id end end
  idsFor, idsCache, leftCount = m, ids, nil
  return ids
end

-- How many names are still missing: counted once, then kept up to date as names arrive.
function ns.MarketNamesLeft()
  if not leftCount or idsFor ~= ns.market then
    local ids = ns.MarketIds()
    leftCount = 0
    for _, id in ipairs(ids) do if not nameOf(id) then leftCount = leftCount + 1 end end
  end
  return leftCount
end

-- Ask the game for one item's name; when it arrives, keep it and update the list (once a second).
local pending = false
local function got(id, n)
  n = real(n)
  ns.db.mnames = ns.db.mnames or {}
  if not n then return end
  if ns.db.mnames[id] ~= n then namesVersion = namesVersion + 1 end
  if not ns.db.mnames[id] and not nameOf(id) then
    if leftCount and leftCount > 0 then leftCount = leftCount - 1 end
  end
  ns.db.mnames[id] = n
  if not pending and C_Timer then
    pending = true
    C_Timer.After(2, function() pending = false; if ns.RefreshMarketUI then ns.RefreshMarketUI(true) end end)
  end
end
local asked = {}
function ns.AskName(id)
  if asked[id] or nameOf(id) then return end
  asked[id] = true
  if Item and Item.CreateFromItemID then
    local ok, item = pcall(Item.CreateFromItemID, Item, id)
    if ok and item and item.ContinueOnItemLoad and not (item.IsItemEmpty and item:IsItemEmpty()) then
      pcall(item.ContinueOnItemLoad, item, function()
        got(id, (item.GetItemName and item:GetItemName()) or (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)))
      end)
      return
    end
  end
  if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
end
ns.GotName = got

-- In passes: ask for every unknown name, then go round again for the ones that didn't come
-- back (the game drops requests when asked for too many). Stops when a pass finds no new
-- names twice in a row, or the tab closes.
function ns.LoadMarketNames(onDone)
  ns.db.mnames = ns.db.mnames or {}
  for id, n in pairs(ns.db.mnames) do if not real(n) then ns.db.mnames[id] = nil end end   -- blanks saved earlier
  if loader or not (C_Timer and C_Timer.NewTicker) then return end
  local todo, i, stale, before = nil, 0, 0, nil
  local function newPass()
    todo, i = {}, 0
    for _, id in ipairs(ns.MarketIds()) do if not knownName(id) then todo[#todo + 1] = id end end
    if before and #todo >= before then stale = stale + 1 else stale = 0 end
    before = #todo
    return #todo > 0 and stale < 2
  end
  if not newPass() then if onDone then onDone() end return end
  loader = C_Timer.NewTicker(0.25, function(t)
    if not (win and win:IsShown()) then t:Cancel(); loader = nil; return end
    for _ = 1, 40 do                                     -- 160 a second: gentle on the game
      i = i + 1
      local id = todo[i]
      if not id then
        if not newPass() then
          t:Cancel(); loader = nil
          if onDone then onDone() end
        end
        return
      end
      if not knownName(id) then asked[id] = nil; ns.AskName(id) end   -- a new pass may ask again
    end
    if ns.RefreshMarketUI and i % 400 < 40 then ns.RefreshMarketUI(true) end
  end)
end

local ev = CreateFrame("Frame")
ev:RegisterEvent("ITEM_DATA_LOAD_RESULT")
ev:RegisterEvent("GET_ITEM_INFO_RECEIVED")
ev:SetScript("OnEvent", function(_, _, id, ok)
  if ok ~= false and type(id) == "number" and ns.db and ns.db.mnames and not nameOf(id) then
    local get = C_Item and C_Item.GetItemNameByID
    got(id, real(get and get(id)) or real(GetItemInfo and GetItemInfo(id)))
  end
end)

-- The tab ----------------------------------------------------------------------------
local list, detail, chart, dayChart, search, sortSeg
local selected, exactID
local sortKey = "sold"
local btn = {}

local SORTS = { { key = "sold", label = "Most sold" }, { key = "price", label = "Price" },
  { key = "listed", label = "Listed" }, { key = "name", label = "Name" } }

local COLS = {
  { key = "name", label = "Item", w = 300 }, { key = "price", label = "Cheapest", w = 110, justify = "RIGHT" },
  { key = "listed", label = "Listed", w = 90, justify = "RIGHT" }, { key = "sold", label = "Sold 24h", w = 90, justify = "RIGHT" },
  { key = "days", label = "History", w = 90, justify = "RIGHT" }, { key = "mine", label = "", w = 80 },
}

local function marketRow(it, m, c)
  local tracked = ns.db.watch[it.id]          -- only what you chose to track
  return { key = it.id, itemID = it.id, title = it.name, cols = {
    name = it.name or (c.muted .. "item " .. it.id .. " (loading name…)|r"),
    price = it.price and ns.Money(it.price) or (c.muted .. "-|r"),
    listed = it.listed and count(it.listed) or (c.muted .. "-|r"),
    sold = it.sold and (it.sold > 0 and (c.good .. count(it.sold) .. "|r") or (c.muted .. "0|r")) or (c.muted .. "-|r"),
    days = (m.wide and m.wide[it.id]) and (c.muted .. "30 days|r") or (c.muted .. "today|r"),
    mine = tracked and (c.accent .. "tracked|r") or "",
  } }
end

local sorted = { key = nil, items = nil }
local function rows()
  local m, c = ns.market or {}, ns.C
  local all = m.all or {}
  -- Direct lookups stay on the clicked item through delayed name loads, timers
  -- and sort changes. Never use its display text as a substring filter.
  if exactID then
    local id = exactID
    local a = all[id]
    if not a and not (m.wide and m.wide[id]) then return {}, 0 end
    a = a or {}
    local it = { id = id, name = nameOf(id), price = a[1], listed = a[2], sold = a[3] }
    return { marketRow(it, m, c) }, 1
  end
  local q = search and search:GetText() or ""
  q = q:lower():gsub("^%s+", ""):gsub("%s+$", "")
  -- names only change the order when sorting or searching by name; prices only change with
  -- a new market file: reuse the sorted list until one of those changes
  local byName = (sortKey == "name" or q ~= "")
  local key = table.concat({ tostring(m), sortKey, q, byName and namesVersion or 0 }, "|")
  if sorted.key == key then return sorted.out(), #sorted.items end
  local items = {}
  for _, id in ipairs(ns.MarketIds()) do
    local name = nameOf(id)
    if not name and q ~= "" then name = knownName(id) end        -- searching: try the game's cache too
    if q == "" or (name and name:lower():find(q, 1, true)) then
      local a = all[id] or {}
      items[#items + 1] = { id = id, name = name, price = a[1], listed = a[2], sold = a[3] }
    end
  end
  local function by(k, desc)
    return function(x, y)
      local a, b = x[k] or -1, y[k] or -1
      if a == b then return (x.name or "~") < (y.name or "~") end
      if desc then return a > b end
      return a < b
    end
  end
  if sortKey == "name" then table.sort(items, function(x, y) return (x.name or "~" .. x.id) < (y.name or "~" .. y.id) end)
  elseif sortKey == "price" then table.sort(items, by("price", true))
  elseif sortKey == "listed" then table.sort(items, by("listed", true))
  else table.sort(items, by("sold", true)) end
  sorted.key, sorted.items = key, items
  sorted.out = function()
  local out = {}
  for i = 1, min(SHOW, #items) do
    local it = items[i]
    it.name = it.name or nameOf(it.id)
    if not it.name then it.name = knownName(it.id); if not it.name then ns.AskName(it.id) end end   -- shown: ask now
    out[i] = marketRow(it, m, c)
  end
  return out
  end
  return sorted.out(), #items
end

local function showDetail()
  local c = ns.C
  local id = selected and selected.itemID
  if not id then
    chart:SetForecast(nil); chart:Hide(); dayChart:Set(nil)
    btn.track:SetText("Track it"); btn.track:SetSelected(false)
    detail:Show({ help = c.muted .. "Every item on your auction house. Search by name, pick one to see 30 days of its price and how many were listed, "
      .. "what sold in the last day, and the hours it's cheapest and dearest. Track an item to get forecasts for it in the Forecast tab.|r", right = -352 })
    return
  end
  local name = nameOf(id) or knownName(id) or ("item " .. id)
  local h, a = ns.MarketHistory(id)
  local lo, hi
  for _, pt in ipairs(h) do lo = min(lo or pt[2], pt[2]); hi = max(hi or 0, pt[2]) end
  local prof = ns.HourProfile(id)
  local bh = prof and ns.BestHours(prof)
  local parts = { ns.Money(a[1] or (h[#h] and h[#h][2]) or 0) }
  if a[2] then parts[#parts + 1] = c.muted .. count(a[2]) .. " listed|r" end
  if a[3] then parts[#parts + 1] = (a[3] > 0 and c.good or c.muted) .. count(a[3]) .. " sold in 24h|r" end
  if lo and hi and hi > lo then parts[#parts + 1] = c.muted .. "30 days " .. ns.Money(lo) .. " – " .. ns.Money(hi) .. "|r" end
  detail:Show({ itemID = id, name = name, line = table.concat(parts, c.muted .. "  ·  |r"), right = -352 })
  chart:Show()
  chart:SetForecast(ns.MarketChartData(id, name, h, a))
  dayChart:Set(bh and { prof = prof, hours = bh } or nil,
    "Its day needs about 4 days of hourly prices:\nit fills in by itself as the companion runs.")
  local tracked = ns.db.watch[id]
  btn.track:SetText(tracked and "Tracking" or "Track it"); btn.track:SetSelected(tracked and true or false)
end

-- An item's history for the Market tab: the whole-house points, or your own scans if there
-- are more of them, with the latest price on top. Also returns its { price, listed, sold24 }.
function ns.MarketHistory(id)
  local a = (ns.market and ns.market.all and ns.market.all[id]) or {}
  local w, own = ns.WideHistory(id), ns.db.prices[id]
  local src = (own and #own > #(w or {})) and own or w or {}
  local h = {}
  for i, pt in ipairs(src) do h[i] = pt end
  local ts = ns.market and ns.market.allTs
  if a[1] and ts and (not h[#h] or h[#h][1] < ts - 1800) then h[#h + 1] = { ts, a[1], a[2] } end
  return h, a
end

-- What the charts get: price and volume only (the big chart shows it "plain").
function ns.MarketChartData(id, name, h, a)
  return { id = id, name = name, hist = h, horizon = 0, span = 30 * DAY, cur = a[1], plain = true,
    sold24 = a[3], listed = a[2], signal = "MARKET",
    emptyText = "Only today's price so far.\nThe companion adds a point every hour from now on:\nthe chart fills in over the next hours and days." }
end

local function openBig()
  local id = selected and selected.itemID
  if not id then return end
  local h, a = ns.MarketHistory(id)
  ns.ShowChart(ns.MarketChartData(id, nameOf(id) or ("item " .. id), h, a))
end

function ns.RefreshMarketUI(quiet)
  if not win or not win:IsShown() then return end
  if exactID then
    local name = nameOf(exactID)
    if name and search:GetText() ~= name then
      search:SetText(name)
      quiet = false
    end
  end
  local items, total = rows()
  local m = ns.market
  if not m or not (m.all or m.wide) then
    list:SetItems({}, "No market data yet: run the companion (or wait for its next download).")
  else
    list:SetItems(items, "Nothing on your auction house matches that.")
  end
  sortSeg:Select(sortKey)
  local left = ns.MarketNamesLeft()
  local n = #ns.MarketIds()
  local parts = { { dot = "good", text = string.format("%s items on your auction house", count(n)) } }
  if total > SHOW then parts[#parts + 1] = { dot = "muted", text = string.format("showing the first %d · search to narrow it", SHOW) } end
  if left > 0 then parts[#parts + 1] = { dot = "warn", text = string.format("loading names: %s to go", count(left)) } end
  if m and m.allTs then
    local age = (ns.Now() - m.allTs) / 3600
    parts[#parts + 1] = { dot = age > 3 and "warn" or "good", text = string.format("prices %s ago", age < 1 and (floor(age * 60) .. " min") or (floor(age) .. " h")) }
  end
  if exactID then parts[#parts+1] = { dot = "accent", text = "Exact item" } end
  win.footer:Set(parts, (m and m.wideUmbral) and "Older prices: Data by Umbral Market" or "Shift-click: big chart")
  if not quiet then
    if selected then
      local still
      for _, it in ipairs(list.items) do if it.key == selected.key then still = it end end
      if still then selected = still end
    end
    showDetail()
  end
end

local function build()
  win = ns.Window("GoldOracleMarket", "market", "whole auction house")
  local y = win.top
  search = ns.EditBox(win, 300, 30)
  search:SetPoint("TOPLEFT", 12, y)
  local ph = ns.Text(search, "GoldOracleFont_Muted"); ph:SetPoint("LEFT", 12, 0); ph:SetText("Search every item…")
  search:HookScript("OnEditFocusGained", function() ph:Hide() end)
  search:HookScript("OnEditFocusLost", function(self) ph:SetShown(self:GetText() == "") end)
  local gen = 0
  search:SetScript("OnTextChanged", function(self, userInput)
    if userInput then exactID = nil; list.offset = 0 end
    ph:SetShown(self:GetText() == "" and not self:HasFocus())
    gen = gen + 1
    local g = gen
    C_Timer.After(0.2, function() if g == gen then ns.RefreshMarketUI(true) end end)
  end)
  search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  search:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
  sortSeg = ns.Seg(win, SORTS, function(k) sortKey = k; ns.RefreshMarketUI(true) end, { h = 30, pad = 22 })
  sortSeg:SetPoint("TOPRIGHT", -12, y)

  list = ns.RowList(win, 12, y - 40, ns.WIN_W - 24, {
    rows = 7, icon = true, cols = COLS,
    onSelect = function(it) selected = it; showDetail(); if not it.title then ns.RefreshMarketUI(true) end end,
    onShift = function(it) selected = it; showDetail(); openBig() end, shiftHint = "Shift-click: big chart",
    menu = function(it)
      local id = it.itemID
      return {
        { text = ns.db.watch[id] and "Stop tracking" or "Track it (forecasts in the Forecast tab)", func = function()
          ns.db.watch[id] = (not ns.db.watch[id]) or nil; ns.RefreshMarketUI(); if ns.RefreshUI then ns.RefreshUI() end end },
        { text = "Find on AH", disabled = not ns.ahOpen, func = function()
          local sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
          pcall(C_AuctionHouse.SendSearchQuery, C_AuctionHouse.MakeItemKey(id), sorts, true) end },
      }, it.title
    end,
  })

  local BOT = ns.FOOT_H + 10
  detail = ns.DetailPanel(win)
  detail:SetPoint("TOPLEFT", 12, y - 40 - list:Height() - 12)
  detail:SetPoint("BOTTOMRIGHT", -12, BOT + 40)
  chart = ns.Chart(detail)
  chart:SetPoint("TOPLEFT", 4, -58); chart:SetPoint("BOTTOMRIGHT", -346, 2)
  chart.show.events, chart.show.forecast, chart.show.floor = false, false, false
  chart.onPick = function() openBig() end                 -- click the chart: the big one
  dayChart = ns.DayChart(detail)
  dayChart:SetPoint("TOPRIGHT", -10, -10); dayChart:SetPoint("BOTTOMRIGHT", -10, 10); dayChart:SetWidth(330)

  btn.track = ns.Button(win, "Track it", 120, 30, nil, "Track it",
    "Adds it to your tracked items: forecasts, alerts and the full chart in the Forecast tab. The companion keeps its full hourly history from then on.")
  btn.track:SetPoint("BOTTOMLEFT", 12, BOT)
  btn.track:SetScript("OnClick", function()
    local id = selected and selected.itemID
    if not id then return end
    ns.db.watch[id] = (not ns.db.watch[id]) or nil
    ns.RefreshMarketUI(); if ns.RefreshUI then ns.RefreshUI() end
  end)
  btn.big = ns.Button(win, "Big chart", 110, 30, nil, "Big chart", "The price and amount listed in a big window. Clicking the small chart opens it too.")
  btn.big:SetPoint("LEFT", btn.track, "RIGHT", 6, 0)
  btn.big:SetScript("OnClick", openBig)
  btn.find = ns.Button(win, "Find on AH", 110, 30, nil, "Find on AH", "Searches the selected item on the auction house. One click, one search.")
  btn.find:SetPoint("LEFT", btn.big, "RIGHT", 6, 0)
  btn.find:SetScript("OnClick", function()
    local id = selected and selected.itemID
    if not id or not ns.ahOpen then return end
    local sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
    pcall(C_AuctionHouse.SendSearchQuery, C_AuctionHouse.MakeItemKey(id), sorts, true)
  end)
end

function ns.ToggleMarket()
  if not win then build() end
  if win:IsShown() then win:Hide() else
    win:Show(); ns.RefreshMarketUI()
    ns.LoadMarketNames(function() ns.RefreshMarketUI(true) end)
  end
end

-- for tests and previews
function ns.MarketSearch(text)
  if not search then return end
  exactID, list.offset = nil, 0
  search:SetText(text or "")
  ns.RefreshMarketUI(true)
end
function ns.MarketListItems() return list and list.items or {} end
function ns.MarketSelect(i)
  if not list then return end
  selected = list.items[i]; list.selected = selected and selected.key; list:Refresh(); showDetail()
end
function ns.MarketSelected() return selected and selected.itemID end

-- Alt-click an item anywhere (bags, bank, chat links, GoldOracle's lists): the Market tab
-- opens on it.
function ns.MarketFind(id)
  if not id then return end
  if ns.ShowPane then ns.ShowPane("market") elseif not (win and win:IsShown()) then ns.ToggleMarket() end
  if not win then return end
  local name = nameOf(id) or knownName(id)
  if not name then ns.AskName(id) end
  exactID, list.offset = id, 0
  search:SetText(name or ("item " .. id))
  ns.RefreshMarketUI(true)
  local pick
  for i, it in ipairs(list.items) do if it.itemID == id then pick = i; break end end
  if pick then
    ns.MarketSelect(pick)
  else                                   -- not on the house right now: show it anyway
    selected = { key = id, itemID = id, title = name }
    list.selected = nil; list:Refresh(); showDetail()
  end
end

local function idFromLink(link)
  return type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
end
if hooksecurefunc and HandleModifiedItemClick then
  hooksecurefunc("HandleModifiedItemClick", function(link)
    if IsAltKeyDown and IsAltKeyDown() and not (IsShiftKeyDown() or IsControlKeyDown()) then
      local id = idFromLink(link)
      if id then ns.MarketFind(id) end
    end
  end)
end
ns.MarketIdFromLink = idFromLink

-- Compare picker: search any item (tracked or anywhere on the house), tick up to 4, and
-- they're drawn on the open chart, each scaled to start at the same price.
local picker
local function historyFor(id)
  local own = ns.db.prices[id]
  if own and #own >= 4 then return own end
  return (ns.MarketHistory(id))
end

local function candidates(q)
  q = (q or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
  local out, seen = {}, {}
  local main = ns.ChartMainId and ns.ChartMainId()
  local function push(id)
    if seen[id] or id == main then return end
    local name = nameOf(id) or knownName(id)
    local ticked = false
    for _, cmp in ipairs(ns.ChartCompares()) do if cmp.id == id then ticked = true; name = name or cmp.name end end
    if not name or (q ~= "" and not ticked and not name:lower():find(q, 1, true)) then return end
    seen[id] = true
    out[#out + 1] = { id = id, name = name, watched = ns.db.watch[id] and true or false }
  end
  for _, cmp in ipairs(ns.ChartCompares()) do if cmp.id then push(cmp.id) end end   -- ticked: always listed
  for id in pairs(ns.db.watch) do push(id) end
  for id, h in pairs(ns.db.prices) do if #h >= 4 then push(id) end end
  if q ~= "" then for _, id in ipairs(ns.MarketIds()) do push(id); if #out >= 200 then break end end end
  table.sort(out, function(a, b)
    if a.watched ~= b.watched then return a.watched end
    return a.name < b.name
  end)
  return out
end

local function buildPicker()
  picker = ns.DialogFrame("GoldOracleCompare", 420, 430, "Compare with")
  picker.sub:SetText("up to 4 items")
  picker.search = ns.EditBox(picker, 388, 30)
  picker.search:SetPoint("TOPLEFT", 16, picker.top)
  local ph = ns.Text(picker.search, "GoldOracleFont_Muted"); ph:SetPoint("LEFT", 12, 0); ph:SetText("Search any item…")
  picker.search:HookScript("OnEditFocusGained", function() ph:Hide() end)
  picker.search:HookScript("OnEditFocusLost", function(self) ph:SetShown(self:GetText() == "") end)
  local gen = 0
  picker.search:SetScript("OnTextChanged", function(self)
    ph:SetShown(self:GetText() == "" and not self:HasFocus())
    gen = gen + 1
    local g = gen
    C_Timer.After(0.2, function() if g == gen then ns.RefreshComparePicker() end end)
  end)
  picker.search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
  -- filters: only your tracked items, only what's on the chart
  picker.onlyTracked, picker.onlyChart = false, false
  local function filter(x, label, key)
    local t = ns.Toggle(picker, function(on) picker[key] = on; ns.RefreshComparePicker() end)
    t:SetPoint("TOPLEFT", x, picker.top - 42)
    local l = ns.Text(picker, "GoldOracleFont_Body"); l:SetPoint("LEFT", t, "RIGHT", 8, 0); l:SetText(label)
    return t
  end
  picker.tTracked = filter(18, "Tracked only", "onlyTracked")
  picker.tChart = filter(208, "On the chart only", "onlyChart")
  picker.list = ns.RowList(picker, 16, picker.top - 74, 388, {
    rows = 9, icon = true, header = false,
    cols = { { key = "name", label = "Item", w = 256 }, { key = "tag", label = "", w = 70, justify = "RIGHT" } },
    onSelect = function(it)
      local cur = ns.ChartCompares()
      local list, found = {}, false
      for _, c in ipairs(cur) do
        if c.id == it.itemID then found = true else list[#list + 1] = { id = c.id, name = c.name, pts = c.pts } end
      end
      if not found then
        if #list >= #ns.CompareColors then ns.Print("Up to " .. #ns.CompareColors .. " items at once: untick one first."); return end
        list[#list + 1] = { id = it.itemID, name = it.title, pts = historyFor(it.itemID) }
      end
      ns.SetChartCompares(list)
      picker.list.selected = nil
      ns.RefreshComparePicker()
    end,
  })
  picker.clear = ns.Button(picker, "Clear all", 110, 30)
  picker.clear:SetPoint("BOTTOMLEFT", 16, 14)
  picker.clear:SetScript("OnClick", function() ns.SetChartCompares(nil); ns.RefreshComparePicker() end)
  picker.done = ns.Button(picker, "Done", 110, 30, "primary")
  picker.done:SetPoint("BOTTOMRIGHT", -16, 14)
  picker.done:SetScript("OnClick", function() picker:Hide() end)
  -- as tall as its parts (rows are taller with a bigger text size): buttons never overlap the list
  picker:SetHeight(-picker.top + 74 + picker.list:Height() + 12 + 30 + 16)
end

function ns.RefreshComparePicker()
  if not (picker and picker:IsShown()) then return end
  local c = ns.C
  local chosen = {}
  for i, cmp in ipairs(ns.ChartCompares()) do if cmp.id then chosen[cmp.id] = i end end
  local items = {}
  for _, cand in ipairs(candidates(picker.search:GetText())) do
    local k = chosen[cand.id]
    if (not picker.onlyTracked or cand.watched) and (not picker.onlyChart or k) then
      local col = k and ns.CompareColors[k]
      local hex = col and string.format("%02x%02x%02x", floor(col[1] * 255), floor(col[2] * 255), floor(col[3] * 255))
      -- on the chart: the row is highlighted (like a selected row) and the name is in its chart colour
      items[#items + 1] = { key = cand.id, itemID = cand.id, title = cand.name, picked = k ~= nil, cols = {
        name = k and ("|cff" .. hex .. cand.name .. "|r") or cand.name,
        tag = cand.watched and (c.muted .. "tracked|r") or "",
      } }
    end
  end
  picker.list:SetItems(items, picker.onlyChart and "Nothing on the chart yet: click items to add them." or "No item with prices matches that.")
end

function ns.ShowComparePicker()
  if not picker then buildPicker() end
  local chart = _G.GoldOracleChart
  if chart and chart:IsShown() and not picker.placed then         -- next to the chart, the first time
    picker:ClearAllPoints(); picker:SetPoint("TOPLEFT", chart, "TOPRIGHT", 8, 0)
    picker.placed = true
  end
  picker:Show()
  if ns.FocusWindow then ns.FocusWindow(picker) end
  ns.RefreshComparePicker()
end
