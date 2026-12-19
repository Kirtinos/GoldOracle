-- GoldOracle: windows and tooltip lines.
local _, ns = ...

local function COLORS() return { RISING = ns.C.good, FALLING = ns.C.bad, STABLE = ns.C.text } end
local function SIGNALS()
  return { BUY = ns.C.good .. "BUY|r", SELL = ns.C.bad .. "SELL|r", HOLD = ns.C.muted .. "HOLD|r" }
end
local function sigTag(s) return "[" .. (SIGNALS()[s or "HOLD"]) .. "]" end

-- Small standalone dialog (the paste box). The main panes use ns.Window.
local function makeWindow(name, title, w, h)
  local f = ns.DialogFrame(name, w, h, title)
  f:Hide()
  return f
end
ns.Dialog = makeWindow

local function button(parent, text, w, onClick, kind, tipTitle, tipText)
  local b = ns.Button(parent, text, w, 30, kind, tipTitle, tipText)
  b:SetScript("OnClick", onClick)
  return b
end

-- Main forecast pane -----------------------------------------------------------
local main, list, search
local tiles = {}
local filter, sortKey, sortDesc = "all", "change", true
local FILTERS = { { "all", "All" }, { "BUY", "Buy" }, { "SELL", "Sell" }, { "rising", "Rising" }, { "falling", "Falling" },
  { "watched", "Watched" }, { "posts", "New posts", "Items touched by a hotfix or blue post in the last 7 days, newest first." } }

local SIG_ROLE = { BUY = "good", SELL = "bad", HOLD = "muted" }
local detailLinks = {}
local D = {}          -- the details panel's parts

-- Links behind a forecast: hotfix and news posts that moved it, newest reasons first.
local function sourceLinks(p)
  local out, seen = {}, {}
  for _, r in ipairs(p.reasons or {}) do
    if r.url and not seen[r.url] then seen[r.url] = true; out[#out + 1] = { url = r.url, label = r.text } end
  end
  for _, h in ipairs(ns.HistoryFor and ns.HistoryFor(p.name) or {}) do
    if h.url and not seen[h.url] then seen[h.url] = true; out[#out + 1] = { url = h.url, label = h.date .. " " .. h.title } end
  end
  return out
end

local linkTag   -- defined below (used by the details)

-- The details under the list: icon, name, verdict, then one row per reason with its effect.
local function showDetail(p)
  detailLinks = {}
  if p and ns.UpdateChart then ns.UpdateChart(p) end      -- an open chart follows horizon switches
  for _, r in ipairs(D.rows) do r:Hide() end
  if not p then
    D.icon:Hide(); D.badge:Hide(); D.name:SetText(""); D.line:SetText("")
    D.empty:SetText(ns.C.muted .. "Click an item for the full reasoning. Shift-click it, or click the small chart, for the big price chart. Right-click for options.|r")
    D.mini:SetForecast(nil)
    return
  end
  local C = ns.C
  D.empty:SetText("")
  D.icon:SetIcon(ns.ItemIcon(p.id)); D.icon:SetQuality(ns.ItemQuality(p.id)); D.icon:Show()
  D.name:SetText(C.text .. p.name .. "|r")
  local role = SIG_ROLE[p.signal or "HOLD"]
  local rc = ns.Color(role)
  D.badge.text:SetText(p.signal or "HOLD"); D.badge.text:SetTextColor(rc[1], rc[2], rc[3])
  D.badge.box.opts.fill = { rc[1], rc[2], rc[3], 0.15 }; D.badge.box.opts.border = { rc[1], rc[2], rc[3], 0.6 }
  D.badge.box:Paint(); D.badge:SetWidth((D.badge.text:GetStringWidth() or 30) + 18); D.badge:Show()
  local col = (p.pct or 0) >= 0.04 and C.good or ((p.pct or 0) <= -0.04 and C.bad or C.text)
  if p.cur then
    D.line:SetText(string.format("%s %s»|r %s%s  %+.0f%% in %d days|r %s· likely %s – %s · confidence %d%%|r",
      ns.Money(p.cur), C.muted, col, ns.Money(p.target), p.pct * 100, p.horizon or 7, C.muted,
      p.low and ns.Money(p.low) or "?", p.high and ns.Money(p.high) or "?", math.floor(p.confidence * 100 + 0.5)))
  else
    D.line:SetText(C.muted .. "No price yet: open the auction house and press Price check.|r")
  end
  -- rows: reasons first, then the signal's reason, the market and history lines
  local rows = {}
  for i = 1, math.min(4, #p.reasons) do
    local r = p.reasons[i]
    rows[#rows + 1] = { string.format("%+.1f%%", r.v * 100), r.v >= 0 and "good" or "bad",
      r.text .. linkTag(detailLinks, r.url, r.text) }
  end
  if p.signal ~= "HOLD" and p.signalWhy then rows[#rows + 1] = { p.signal, role, p.signalWhy } end
  local sell = ns.SellLine and ns.SellLine(p.id)
  local st, sold, out = ns.MySellThrough(p.name)
  if sell or st then
    rows[#rows + 1] = { "market", "accent2", (sell or "") .. (st and string.format("%sYou: %d of %d sold (%.0f%%)", sell and " · " or "", sold, out, st * 100) or "") }
  end
  local plan = ns.FlipPlan and ns.FlipPlan(p.id)
  if plan then
    table.insert(rows, math.min(2, #rows + 1), { "hours", "accent", string.format("Cheapest %s, dearest %s (daily swing +%.0f%%)",
      ns.WindowText(plan.hours.buyFrom, plan.hours.buyTo), ns.WindowText(plan.hours.sellFrom, plan.hours.sellTo), plan.spread * 100) })
  end
  for _, h in ipairs(ns.HistoryFor and ns.HistoryFor(p.name) or {}) do
    if #rows >= 7 then break end
    rows[#rows + 1] = { h.date, "muted", h.line .. linkTag(detailLinks, h.url, h.date .. " " .. h.title) }
  end
  local avail = math.max(1, math.floor(((D.panel:GetHeight() or 130) - 64) / 24))
  for i = 1, math.min(avail, #rows) do
    local r = D.rows[i]
    r:Set(rows[i][1], rows[i][2], rows[i][3])
    r:Show()
  end
  D.mini:SetForecast(p)
end

local function itemMenu(p)
  local id = p.id
  local watched = ns.db.watch[id]
  local entries = {
    { text = "Price chart", func = function() ns.ShowChart(p) end },
    { text = "Explain in chat", func = function() SlashCmdList.GOLDORACLE("explain " .. id) end },
    { text = "Link in chat", func = function()
      local link = ns.ItemLink(id)
      if link and ChatEdit_InsertLink then ChatEdit_InsertLink(link) end
    end },
    { text = watched and "Stop watching" or "Watch this item", func = function()
      ns.db.watch[id] = (not watched) or nil; ns.RefreshUI()
    end },
  }
  if ns.ModuleOn("alerts") and p.cur then
    entries[#entries + 1] = { text = "Alert if it drops 10%", func = function() ns.AddAlert(id, "<", math.floor(p.cur * 0.9)) end }
    entries[#entries + 1] = { text = "Alert if it rises 10%", func = function() ns.AddAlert(id, ">", math.floor(p.cur * 1.1)) end }
  end
  entries[#entries + 1] = { sep = true }
  entries[#entries + 1] = { text = "Find on AH", disabled = not ns.ahOpen, func = function()
    local sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
    pcall(C_AuctionHouse.SendSearchQuery, C_AuctionHouse.MakeItemKey(id), sorts, true)
  end }
  for i, l in ipairs(sourceLinks(p)) do
    if i > 4 then break end
    local label = l.label:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    if #label > 46 then label = label:sub(1, 44) .. "..." end
    entries[#entries + 1] = { text = "Source: " .. label, func = function() ns.ShowLink(l.url, l.label) end }
  end
  return entries, p.name
end

local SORTERS = {
  change = function(a, b) return a.pct > b.pct end,
  name   = function(a, b) return a.name < b.name end,
  now    = function(a, b) return (a.cur or 0) > (b.cur or 0) end,
  conf   = function(a, b) return a.confidence > b.confidence end,
  sig    = function(a, b)
    local o = { BUY = 3, SELL = 2, HOLD = 1 }
    return (o[a.signal] or 0) > (o[b.signal] or 0)
  end,
}

-- one reason row in the details: a coloured badge and a line of text (links clickable)
local function reasonRow(parent)
  local r = CreateFrame("Frame", nil, parent)
  r:SetHeight(22)
  r.badge = CreateFrame("Frame", nil, r); r.badge:SetSize(62, 19); r.badge:SetPoint("LEFT", 0, 0)
  r.badge.box = ns.Box(r.badge, { radius = 10, fill = "sel", border = "selBorder" })
  r.badge.text = ns.Text(r.badge, "GoldOracleFont_Small"); r.badge.text:SetPoint("CENTER")
  r.text = ns.Text(r, "GoldOracleFont_Body"); r.text:SetPoint("LEFT", 70, 0); r.text:SetPoint("RIGHT", 0, 0)
  r.text:SetJustifyH("LEFT"); r.text:SetWordWrap(false)
  if r.SetHyperlinksEnabled then pcall(r.SetHyperlinksEnabled, r, true) end
  pcall(r.SetScript, r, "OnHyperlinkClick", function(_, link)
    local n = tonumber(type(link) == "string" and link:match("^goldoracle:link:(%d+)$"))
    local l = n and detailLinks[n]
    if l then ns.ShowLink(l.url, l.label) end
  end)
  pcall(r.SetScript, r, "OnHyperlinkEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR"); GameTooltip:SetText("Click to copy the link to the post")
    GameTooltip:Show()
  end)
  pcall(r.SetScript, r, "OnHyperlinkLeave", function() GameTooltip:Hide() end)
  function r:Set(badge, role, text)
    local c = ns.Color(role)
    self.badge.text:SetText(badge); self.badge.text:SetTextColor(c[1], c[2], c[3])
    self.badge.box.opts.fill = { c[1], c[2], c[3], 0.15 }; self.badge.box.opts.border = { c[1], c[2], c[3], 0.55 }
    self.badge.box:Paint()
    self.badge:SetWidth(math.max(56, (self.badge.text:GetStringWidth() or 40) + 16))
    self.text:ClearAllPoints(); self.text:SetPoint("LEFT", self.badge:GetWidth() + 8, 0); self.text:SetPoint("RIGHT", 0, 0)
    self.text:SetText(text)
  end
  r:Hide()
  return r
end

local function buildMain()
  main = ns.Window("GoldOracleFrame", "forecast", "price forecast")
  local top = main.top
  local gap = 8
  local w = (ns.WIN_W - 24 - gap * 3) / 4
  local th = 74
  tiles.buy    = ns.Tile(main, 12, top, w, "Buy signals", "good", th)
  tiles.sell   = ns.Tile(main, 12 + (w + gap), top, w, "Sell signals", "bad", th)
  tiles.acc    = ns.Tile(main, 12 + (w + gap) * 2, top, w, "Track record", "accent2", th)
  tiles.market = ns.Tile(main, 12 + (w + gap) * 3, top, w, "Market data", "accent", th)
  ns.SetTip(tiles.buy, "Buy signals", "Items worth buying now. Click to show only those.")
  ns.SetTip(tiles.sell, "Sell signals", "Items worth selling now. Click to show only those.")
  ns.SetTip(tiles.acc, "Track record", "How often past forecasts landed within 4 points of what happened. Click for details in chat.")
  ns.SetTip(tiles.market, "Market data", "Age of the auction data from the companion. Click for what is saved.")
  tiles.buy:SetScript("OnClick", function() filter = "BUY"; ns.RefreshUI() end)
  tiles.sell:SetScript("OnClick", function() filter = "SELL"; ns.RefreshUI() end)
  tiles.acc:SetScript("OnClick", function() for _, l in ipairs(ns.AccuracyLines()) do ns.Print(l) end end)
  tiles.market:SetScript("OnClick", function() SlashCmdList.GOLDORACLE("data") end)

  -- filter chips + search
  local y = top - th - 10
  main.filters = {}
  local prev
  for _, f in ipairs(FILTERS) do
    local b = ns.Button(main, f[2], 70, 28, "chip", f[3] and f[2], f[3])
    b:FitWidth(28)
    if prev then b:SetPoint("LEFT", prev, "RIGHT", 6, 0) else b:SetPoint("TOPLEFT", 12, y) end
    b:SetScript("OnClick", function() filter = f[1]; ns.RefreshUI() end)
    main.filters[f[1]] = b
    prev = b
  end
  search = ns.EditBox(main, 200, 28)
  search:SetPoint("TOPRIGHT", -12, y)
  local searchGen = 0
  search:SetScript("OnTextChanged", function()      -- refresh once typing pauses, not on every key
    searchGen = searchGen + 1
    local g = searchGen
    C_Timer.After(0.15, function() if g == searchGen then ns.RefreshUI() end end)
  end)
  local ph = ns.Text(search, "GoldOracleFont_Muted"); ph:SetPoint("LEFT", 10, 0); ph:SetText("Search items…")
  search:HookScript("OnEditFocusGained", function() ph:Hide() end)
  search:HookScript("OnEditFocusLost", function(self) ph:SetShown(self:GetText() == "") end)

  local listY = y - 38
  list = ns.RowList(main, 12, listY, ns.WIN_W - 24, {
    rows = ns.db.opts.forecastRows or 8, icon = true,
    cols = {
      { key = "name", label = "Item", w = 196, sort = true },
      { key = "sig", label = "Signal", w = 66, sort = true },
      { key = "now", label = "Now", w = 82, justify = "RIGHT", sort = true },
      { key = "target", label = "Forecast", w = 82, justify = "RIGHT" },
      { key = "change", label = "Change", w = 118, sort = true, padL = 14, textW = 44 },
      { key = "range", label = "Likely range", w = 136, justify = "RIGHT" },   -- "Latest post" in New posts
      { key = "conf", label = "Confidence", w = 90, sort = true, padL = 8 },
    },
    onSort = function(key)
      if sortKey == key then sortDesc = not sortDesc else sortKey, sortDesc = key, key ~= "name" end
      ns.RefreshUI()
    end,
    onSelect = function(it) showDetail(it.data) end,  -- a click shows the details; the small chart opens the big one
    onShift = function(it) showDetail(it.data); ns.ShowChart(it.data) end,
    tip = function(it, tip) ns.ConfidenceTip(it.data, tip) end,
    shiftHint = "Shift-click: price chart",
    menu = function(it) return itemMenu(it.data) end,
  })

  -- Drag handle between the list and the details: drag up for bigger details, down for a
  -- longer list. Remembered between sessions.
  local listTop = -listY                          -- list's distance from the window top
  local BOTTOM = 76                               -- buttons and footer under the details
  local function maxRows()
    local avail = ns.WIN_H - listTop - BOTTOM - 14 - 96   -- keep at least ~96px of details
    return math.max(3, math.floor((avail - ns.RowH()) / ns.RowH()))
  end
  local grip = CreateFrame("Button", nil, main)
  grip:SetPoint("TOPLEFT", list.frame, "BOTTOMLEFT", 0, -1)
  grip:SetPoint("TOPRIGHT", list.frame, "BOTTOMRIGHT", 0, -1)
  grip:SetHeight(12)
  local glF = CreateFrame("Frame", nil, grip); glF:SetSize(46, 4); glF:SetPoint("CENTER")
  local gl = ns.Box(glF, { radius = 2, fill = { 1, 1, 1, 0.2 } })
  grip:SetScript("OnEnter", function(self)
    gl:SetFill("accent")
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
    GameTooltip:SetText("Drag to resize the details")
    GameTooltip:Show()
  end)
  grip:SetScript("OnLeave", function()
    if not grip.drag then gl:SetFill({ 1, 1, 1, 0.2 }) end
    GameTooltip:Hide()
  end)
  grip:SetScript("OnMouseDown", function(self, btn)
    if btn ~= "LeftButton" then return end
    local _, cy = GetCursorPosition()
    self.drag = { y = cy / self:GetEffectiveScale(), rows = list:Rows() }
    self:SetScript("OnUpdate", function(me)
      local _, yy = GetCursorPosition()
      local dy = me.drag.y - yy / me:GetEffectiveScale()          -- positive = dragged down
      ns.SetForecastRows(me.drag.rows + math.floor(dy / ns.RowH() + 0.5))
    end)
  end)
  grip:SetScript("OnMouseUp", function(self)
    self:SetScript("OnUpdate", nil); self.drag = nil
    gl:SetFill({ 1, 1, 1, 0.2 })
  end)
  function ns.SetForecastRows(n)
    n = math.max(3, math.min(maxRows(), math.floor(n)))
    if n == list:Rows() then return end
    list:SetRows(n)
    ns.db.opts.forecastRows = n
    if list.selected then showDetail(list:GetSelected() and list:GetSelected().data) end
  end
  if list:Rows() > maxRows() then ns.SetForecastRows(maxRows()) end   -- e.g. after a bigger text size

  -- details: icon, name and verdict on the left, a small chart on the right
  local panel = ns.Panel(main)
  panel:SetPoint("TOPLEFT", list.frame, "BOTTOMLEFT", 0, -14)
  panel:SetPoint("BOTTOMRIGHT", -12, BOTTOM)
  D.panel = panel
  D.icon = ns.Icon(panel, 38); D.icon:SetPoint("TOPLEFT", 12, -12)
  D.name = ns.Text(panel, "GoldOracleFont_Title"); D.name:SetPoint("TOPLEFT", 60, -10)
  D.badge = CreateFrame("Frame", nil, panel); D.badge:SetSize(50, 19)
  D.badge.box = ns.Box(D.badge, { radius = 10, fill = "sel", border = "selBorder" })
  D.badge.text = ns.Text(D.badge, "GoldOracleFont_Small"); D.badge.text:SetPoint("CENTER")
  D.badge:SetPoint("LEFT", D.name, "RIGHT", 10, 0)
  D.line = ns.Text(panel, "GoldOracleFont_Body"); D.line:SetPoint("TOPLEFT", 60, -34); D.line:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -290, -34)
  D.line:SetJustifyH("LEFT"); D.line:SetWordWrap(false)
  D.empty = ns.Text(panel, "GoldOracleFont_Body"); D.empty:SetPoint("TOPLEFT", 14, -14); D.empty:SetPoint("TOPRIGHT", -290, -14)
  D.empty:SetJustifyH("LEFT")
  D.rows = {}
  for i = 1, 7 do
    local r = reasonRow(panel)
    r:SetPoint("TOPLEFT", 14, -62 - (i - 1) * 24); r:SetPoint("TOPRIGHT", panel, "TOPRIGHT", -290, -62 - (i - 1) * 24)
    D.rows[i] = r
  end
  -- small chart (click: open the chart window)
  local mini = CreateFrame("Button", nil, panel)
  mini:SetPoint("TOPRIGHT", -12, -12); mini:SetPoint("BOTTOMRIGHT", -12, 12); mini:SetWidth(262)
  mini.box = ns.Box(mini, { radius = 10, fill = "list", border = "cardBorder" })
  D.mini = ns.Chart(mini, { compact = true })
  D.mini:SetAllPoints()
  local hint = ns.Text(mini, "GoldOracleFont_Small"); hint:SetPoint("BOTTOMLEFT", 8, 5); hint:SetText("click: open chart")
  mini:SetScript("OnClick", function() local it = list:GetSelected(); if it then ns.ShowChart(it.data) end end)
  mini:SetScript("OnEnter", function(self) self.box:SetBorder("selBorder") end)
  mini:SetScript("OnLeave", function(self) self.box:SetBorder("cardBorder") end)

  -- buttons
  local b1 = button(main, "Price check", 112, function() ns.ScanWatchlist() end, "primary",
    "Price check", "Searches your watchlist and tracked items on the auction house.")
  b1:SetPoint("BOTTOMLEFT", 12, ns.FOOT_H + 10)
  local b2 = button(main, "Full scan", 96, function() ns.FullScan() end, nil,
    "Full scan", "Reads every listing at once. Allowed about once per 15 minutes.")
  b2:SetPoint("LEFT", b1, "RIGHT", 6, 0)
  local b3 = button(main, "Snipe pass", 104, function() ns.SnipePass() end, nil,
    "Snipe pass", "Looks for underpriced listings. Results go to Operations.")
  b3:SetPoint("LEFT", b2, "RIGHT", 6, 0)
  local b4 = button(main, "Paste notes", 112, function() ns.ShowPaste() end, nil,
    "Paste notes", "Paste Blizzard hotfix notes to turn them into price signals.")
  b4:SetPoint("LEFT", b3, "RIGHT", 6, 0)
  local b5 = button(main, "Events", 84, function() ns.ToggleEvents() end, nil, "Event calendar", "Raid resets, holidays, launches and your own events.")
  b5:SetPoint("LEFT", b4, "RIGHT", 6, 0)
  for _, b in ipairs({ b1, b2, b3, b4, b5 }) do b:FitWidth(30) end
  -- forecast horizon
  local hItems = {}
  for _, h in ipairs(ns.Horizons) do hItems[#hItems + 1] = { key = h, label = h .. "d", tip = "Forecasts for the next " .. h .. (h == 1 and " day." or " days.") } end
  main.hSeg = ns.Seg(main, hItems, function(h) ns.db.opts.horizon = h; ns.RefreshUI() end, { h = 30, w = 42 })
  main.hSeg:SetPoint("BOTTOMRIGHT", -12, ns.FOOT_H + 10)
  ns.OnTheme(function() if main:IsShown() then local it = list:GetSelected(); showDetail(it and it.data) end end)
end

-- links: when given, reasons with a source get a clickable [source] link, and the
-- link details are stored in this table by number.
linkTag = function(links, url, label)
  if not (links and url) then return "" end
  local lc = ns.C.link or "|cff9fd4ff"
  for n, l in ipairs(links) do if l.url == url then return string.format(" %s|Hgoldoracle:link:%d|h[source]|h|r", lc, n) end end
  links[#links + 1] = { url = url, label = label }
  return string.format(" %s|Hgoldoracle:link:%d|h[source]|h|r", lc, #links)
end

-- Shared by the Forecast rows and the chart.
function ns.ConfidenceTip(p, tip)
  local d = p and p.confidenceInfo
  if not d then return end
  local function line(s) tip:AddLine(s, 0.88, 0.9, 1, true) end
  local function pct(n) return string.format("%.0f%%", 100 * n) end
  if not d.age then line("Confidence unavailable. Run a price check first."); return end
  tip:AddLine(string.format("%d-day direction confidence   %s", p.horizon, pct(p.confidence)), 1, 0.81, 0.36)
  line("Grades rising, falling or stable (under 4% change).")
  line(string.format("Item record: %s. Model: %s.",
    d.recent > 0 and (d.correct .. "/" .. d.recent .. " correct") or "no grades yet",
    d.tests > 0 and (pct(d.hit) .. " over " .. d.tests .. " tests") or "no tests yet"))
  line("Adjusted track record " .. pct(d.track) .. "   /   Signal factor " .. pct(d.signal))
  local function factor(label, value)
    line(label .. (value < 1 and ("   (-" .. pct(1 - value) .. ")") or "   (no reduction)"))
  end
  factor("Sample size: " .. (d.tests + d.recent) .. " results", d.sample)
  factor(string.format("Price age: %.1f hours", d.age), d.fresh)
  factor(d.sales and string.format("%.1f sold %s", d.sales, d.daily and "per day" or "in 24h") or "Sales unknown", d.liquid)
  line("Before calibration " .. pct(d.raw) .. "   /   Final " .. pct(p.confidence))
  line(d.n > 0 and string.format("Same score band: %d/%d directions right.", d.hits, d.n) or "No graded forecasts in this score band yet.")
  if d.n < 20 then line("Early estimate. Limited calibration history.") end
end

function ns.FormatForecast(p, withReasons, links)
  local C = ns.C
  local col = COLORS()[p.label] or ""
  local price = p.cur and string.format("%s -> %s", ns.Money(p.cur), ns.Money(p.target)) or "no price yet"
  local range = p.low and string.format(" (%s - %s)", ns.Money(p.low), ns.Money(p.high)) or ""
  local sig = sigTag(p.signal)
  local line = string.format("%s %s%s %+.0f%%|r  %s  %s%s%s  (confidence %s)|r",
    sig, col, p.label, p.pct * 100, p.name, C.muted, price, range, p.cur and (math.floor(p.confidence * 100 + 0.5) .. "%") or "unavailable")
  if withReasons then
    if p.signal ~= "HOLD" and p.signalWhy then line = line .. "\n" .. sig .. " " .. C.text .. p.signalWhy .. "|r" end
    local m = p.model
    if m and m.peak and m.trough then
      line = line .. string.format("\n%sUsually cheapest %s, priciest %s (weekly pattern)|r", C.muted,
        date("%a %H:00", m.trough[1]), date("%a %H:00", m.peak[1]))
    end
    local sell = ns.SellLine and ns.SellLine(p.id)
    local st, sold, out = ns.MySellThrough(p.name)
    if sell or st then
      line = line .. "\n" .. C.accent2 .. (sell and ("Market: " .. sell) or "")
        .. (st and string.format("%sYou: %d of %d sold (%.0f%%)", sell and "   " or "", sold, out, st * 100) or "") .. "|r"
    end
    for i = 1, math.min(4, #p.reasons) do
      local r = p.reasons[i]
      line = line .. string.format("\n%s%+.1f%%|r  %s%s|r%s", r.v >= 0 and C.good or C.bad, r.v * 100, C.muted, r.text,
        linkTag(links, r.url, r.text))
    end
    local hist = ns.HistoryFor and ns.HistoryFor(p.name) or {}
    for i = 1, math.min(2, #hist) do
      line = line .. string.format("\n%sHistory %s:|r %s%s|r%s", C.accent2, hist[i].date, C.muted, hist[i].line,
        linkTag(links, hist[i].url, hist[i].date .. " " .. hist[i].title))
    end
  end
  return line
end

function ns.RefreshUI()
  if not main or not main:IsShown() then return end
  local C = ns.C
  local H = ns.db.opts.horizon or 7
  main.hSeg:Select(H)
  local all = ns.ForecastAll()
  -- tiles
  local nb, ns_, best, worst = 0, 0, nil, nil
  for _, p in ipairs(all) do
    if p.signal == "BUY" then nb = nb + 1; if not best or p.pct > best.pct then best = p end end
    if p.signal == "SELL" then ns_ = ns_ + 1; if not worst or p.pct < worst.pct then worst = p end end
  end
  tiles.buy.value:SetText(C.good .. nb .. "|r")
  tiles.buy.sub:SetText(best and string.format("best: %s %+.0f%%", best.name, best.pct * 100) or C.muted .. "none right now|r")
  tiles.sell.value:SetText(C.bad .. ns_ .. "|r")
  tiles.sell.sub:SetText(worst and string.format("worst: %s %+.0f%%", worst.name, worst.pct * 100) or C.muted .. "none right now|r")
  local acc = ns.Cached("acc60", 30, ns.Accuracy, 60)
  local mdl = ns.market and ns.market.model
  if acc.n > 0 then
    tiles.acc.value:SetText(string.format("%.0f%%%s right|r", acc.hitRate * 100, C.muted))
    tiles.acc.sub:SetText(string.format("%.0f%% direction · %d graded", (acc.dirRate or 0) * 100, acc.n))
  elseif mdl and mdl.tests and mdl.tests > 0 then
    tiles.acc.value:SetText(string.format("%+.0f%%", mdl.skill * 100))
    tiles.acc.sub:SetText("model vs no change · " .. mdl.tests .. " tests")
  else
    tiles.acc.value:SetText(C.muted .. "—|r")
    tiles.acc.sub:SetText(#ns.db.predLog .. " forecasts waiting to be graded")
  end
  -- little trend of the last graded forecasts (share right, in groups)
  local g = ns.db.grades or {}
  if #g >= 12 then
    local vals, groups = {}, 6
    local per = math.floor(math.min(#g, 60) / groups)
    local start = #g - per * groups + 1
    for k = 0, groups - 1 do
      local hit = 0
      for i = start + k * per, start + (k + 1) * per - 1 do if g[i] and g[i].hit then hit = hit + 1 end end
      vals[#vals + 1] = hit / math.max(1, per)
    end
    tiles.acc:SetSpark(vals, "accent2")
  end
  if ns.market and ns.market.generated and ns.market.generated > 0 then
    local h = (ns.Now() - ns.market.generated) / 3600
    tiles.market.value:SetText(h < 1 and string.format("%d%s min ago|r", math.floor(h * 60), C.muted) or string.format("%.0f%s h ago|r", h, C.muted))
    tiles.market:SetDot(h > 3 and "warn" or "good")
    tiles.market.sub:SetText(string.format("%d items · %s", ns.CountKeys(ns.market.items or {}), date("updated %H:%M", ns.market.generated)))
  else
    tiles.market.value:SetText(C.muted .. "not set up|r")
    tiles.market.sub:SetText("run the companion on your PC")
  end
  -- list
  local q = ((search and search:GetText()) or ""):lower()
  local sorter = SORTERS[sortKey] or SORTERS.change
  table.sort(all, function(a, b)
    if sortKey == "change" then
      if sortDesc then return math.abs(a.pct) > math.abs(b.pct) else return math.abs(a.pct) < math.abs(b.pct) end
    end
    if sortDesc then return sorter(a, b) else return sorter(b, a) end
  end)
  -- New posts: items touched by a post in the last 7 days, newest post first
  local posts, nPosts = {}, 0
  for _, p in ipairs(all) do
    local ps = ns.PostSignals(p.id)
    if ps[1] then
      posts[p.id] = ps; nPosts = nPosts + 1
    end
  end
  local counts = { all = #all, BUY = nb, SELL = ns_, posts = nPosts }
  for k, b in pairs(main.filters) do
    b:SetSelected(k == filter)
    b:SetCount((k == "BUY" or k == "SELL") and 0 or counts[k])   -- buy/sell totals are on the cards above
  end
  -- re-flow the chips (counts change their width)
  local prev
  for _, f in ipairs(FILTERS) do
    local b = main.filters[f[1]]
    b:FitWidth(28)
    if prev then b:ClearAllPoints(); b:SetPoint("LEFT", prev, "RIGHT", 6, 0) end
    prev = b
  end
  if filter == "posts" and sortKey == "change" then          -- unless you sorted by a column
    table.sort(all, function(a, b)
      local ta, tb = posts[a.id] and posts[a.id][1].t or 0, posts[b.id] and posts[b.id][1].t or 0
      if ta ~= tb then return ta > tb end
      return math.abs(a.pct) > math.abs(b.pct)
    end)
  end
  for _, c in ipairs(list.opts.cols) do
    if c.key == "range" then c.label = (filter == "posts") and "Latest post" or "Likely range" end
  end
  local items = {}
  for _, p in ipairs(all) do
    local keep = (filter == "all") or (p.signal == filter) or (filter == "rising" and p.label == "RISING")
      or (filter == "falling" and p.label == "FALLING") or (filter == "watched" and ns.db.watch[p.id])
      or (filter == "posts" and posts[p.id] ~= nil)
    if keep and (q == "" or p.name:lower():find(q, 1, true)) then
      local col = COLORS()[p.label]
      items[#items + 1] = {
        key = p.id, itemID = p.id, data = p, title = p.name,
        cols = {
          name = (ns.db.watch[p.id] and (ns.Glyph("dot", "accent", 8) .. " ") or "") .. p.name,
          sig = { badge = p.signal or "HOLD", color = SIG_ROLE[p.signal or "HOLD"] },
          now = p.cur and ns.Money(p.cur) or C.muted .. "no price|r",
          target = p.target and ns.Money(p.target) or "",
          change = { text = string.format("%s%+.0f%%|r", col, p.pct * 100), div = math.max(-1, math.min(1, p.pct * 2.5)) },
          range = (filter == "posts" and posts[p.id])
            and string.format("%s%s|r %s", (posts[p.id][1].kind == "announce") and C.accent2 or C.accent,
              date("%d %b", posts[p.id][1].t), C.muted .. (posts[p.id][1].reason or "") .. "|r")
            or (p.low and (C.muted .. ns.Money(p.low) .. " – " .. ns.Money(p.high) .. "|r") or ""),
          conf = p.cur and { bar = p.confidence or 0, color = "muted", color2 = "text" } or "-",
        },
      }
    end
  end
  list:SetItems(items, q ~= "" and "No items match your search."
    or (filter == "posts" and "No hotfix or blue post has touched your items in the last 7 days.")
    or "Nothing here yet. Open the auction house and press Price check.")
  list:SetSortMark(sortKey, sortDesc)
  local sel = list:GetSelected()
  if not sel and items[1] then list.selected = items[1].key; list:Refresh(); sel = items[1] end
  showDetail(sel and sel.data)
  -- footer: data age, news today, the next holiday or event
  local parts = {}
  if ns.market and ns.market.generated and ns.market.generated > 0 then
    local h = (ns.Now() - ns.market.generated) / 3600
    parts[#parts + 1] = { dot = h > 3 and "warn" or "good", text = h < 1 and string.format("Market data %d min ago", math.floor(h * 60)) or string.format("Market data %.0f h ago", h) }
  else
    parts[#parts + 1] = { dot = "warn", text = "No market data yet" }
  end
  local today = ns.TodayPosts()
  parts[#parts + 1] = { dot = "link", text = ns.TodayPostsTitle(today),
    hover = function() return ns.TodayPostsTitle(), ns.TodayPostsText() .. "\n\n|cff9a9080Click to keep this open.|r" end,
    click = ns.ShowTodayPosts }
  local now = ns.Now()
  for _, ev in ipairs(ns.db.events or {}) do
    if ev.endT and ev.t <= now and ev.endT >= now then
      parts[#parts + 1] = { dot = "accent", text = ev.name .. " until " .. date("%b %d", ev.endT) }; break
    elseif ev.t >= now then
      parts[#parts + 1] = { dot = "accent", text = string.format("%s in %d days", ev.name, math.floor((ev.t - now) / 86400 + 0.5)) }; break
    end
  end
  main.footer:Set(parts, (ns.db.pastUntil and ns.db.pastUntil > 0) and "Data by Umbral Market" or "")
end

-- for tests and slash commands
function ns.SetForecastFilter(f) filter = f; ns.RefreshUI() end
function ns.ForecastListItems() return list and list.items or {} end

function ns.ToggleMain()
  if not main then buildMain() end
  if main:IsShown() then main:Hide() else main:Show(); ns.RefreshUI() end
end

-- Paste window -------------------------------------------------------------------
local paste
local function buildPaste()
  paste = makeWindow("GoldOraclePaste", "Paste notes", 470, 540)
  local intro = ns.Text(paste, "GoldOracleFont_Muted")
  intro:SetPoint("TOPLEFT", 16, -58); intro:SetPoint("TOPRIGHT", -16, -58); intro:SetJustifyH("LEFT")
  intro:SetText("Paste patch notes, a blue post or a Wowhead article. GoldOracle finds the items it mentions and adjusts their forecast.")
  local tl = ns.Text(paste, "GoldOracleFont_Small"); tl:SetPoint("TOPLEFT", 16, -100); tl:SetText("TITLE")
  local title = ns.EditBox(paste, 438, 28)
  title:SetPoint("TOPLEFT", 16, -116)
  title:SetText("Pasted notes")
  local holder = CreateFrame("Frame", nil, paste)
  holder:SetPoint("TOPLEFT", 16, -154); holder:SetPoint("BOTTOMRIGHT", -16, 60)
  holder.box = ns.Box(holder, { radius = 12, fill = "input", border = "btnBorder" })
  local sf = CreateFrame("ScrollFrame", nil, holder, "UIPanelScrollFrameTemplate")
  sf:SetPoint("TOPLEFT", 10, -10); sf:SetPoint("BOTTOMRIGHT", -28, 10)
  local eb = CreateFrame("EditBox", nil, sf)
  eb:SetMultiLine(true); eb:SetFontObject("GoldOracleFont_Body"); eb:SetWidth(390); eb:SetAutoFocus(false)
  eb:SetMaxLetters(0)
  eb:SetScript("OnEscapePressed", eb.ClearFocus)
  eb:HookScript("OnEditFocusGained", function() holder.box:SetBorder("accent") end)
  eb:HookScript("OnEditFocusLost", function() holder.box:SetBorder("btnBorder") end)
  sf:SetScrollChild(eb)
  sf:SetScript("OnMouseDown", function() eb:SetFocus() end)
  local found = ns.Text(paste, "GoldOracleFont_Muted")
  found:SetPoint("BOTTOMLEFT", 18, 24)
  local hintText = "Click the box, then Ctrl+V."
  found:SetText(hintText)
  local token = 0
  eb:SetScript("OnTextChanged", function(self)
    local t = self:GetText() or ""
    if t == "" then found:SetText(hintText); return end
    token = token + 1
    local mine = token
    C_Timer.After(0.4, function()          -- count once typing or pasting stops
      if mine ~= token then return end
      local n = ns.CountMentionedItems(self:GetText() or "")
      found:SetText(string.format("Found %s%d item%s|r", ns.C.accent, n, n == 1 and "" or "s"))
    end)
  end)
  local go = button(paste, "Read it", 96, function()
    local n = ns.IngestText(eb:GetText(), title:GetText(), ns.Now())
    ns.Print(string.format("Found %d price signals in the pasted notes.", n))
    eb:SetText(""); paste:Hide()
    if not main or not main:IsShown() then ns.ToggleMain() else ns.RefreshUI() end
  end, "primary")
  go:SetPoint("BOTTOMRIGHT", -16, 16)
  local clear = button(paste, "Clear", 76, function() eb:SetText(""); eb:SetFocus() end)
  clear:SetPoint("RIGHT", go, "LEFT", -6, 0)
  paste.eb = eb
end

function ns.ShowPaste()
  if not paste then buildPaste() end
  paste:Show(); paste.eb:SetFocus()
end

-- How many known items a text names (for the Paste window's counter).
function ns.CountMentionedItems(text)
  if ns.BuildNameIndex then ns.BuildNameIndex() end
  local low = string.lower(text or "")
  local n = 0
  for name in pairs(ns.nameByLower or {}) do
    if #name > 3 and low:find(name, 1, true) then n = n + 1 end
  end
  return n
end

-- News log: what each set of notes changed --------------------------------------
function ns.ShowNewsLog()
  local log = ns.db.newsLog
  if #log == 0 then ns.Print("No notes analyzed yet."); return end
  for i = math.max(1, #log - 4), #log do
    local n = log[i]
    ns.Print(string.format("|cffffc84d%s|r (%s): %d signals", n.title, date("%d %b %H:%M", n.t), n.count))
  end
  local shown = 0
  for i = #ns.db.signals, 1, -1 do
    local s = ns.db.signals[i]
    ns.Print(string.format("  %s %s: %s", s.dir > 0 and "|cff66e07aUP|r" or "|cffff6b6bDOWN|r", s.name or s.id, s.reason))
    shown = shown + 1
    if shown >= 12 then break end
  end
end

-- Tooltip line --------------------------------------------------------------------
-- "5h", "3d", "<1h": how long ago
local function ago(t)
  local s = ns.Now() - t
  if s < 3600 then return "<1h" end
  if s < 48 * 3600 then return math.floor(s / 3600) .. "h" end
  return math.floor(s / 86400) .. "d"
end

-- Auction price, sold in the last 24 hours and how old the newest price is:
-- the newest of your own scans and the companion's market data.
-- Money with the game's coin icons, each part in its coin's colour: 12[g] 34[s] 56[c].
local COIN = "|TInterface\\MoneyFrame\\UI-%sIcon:0:0:2:0|t"
function ns.CoinText(copper)
  copper = math.floor((copper or 0) + 0.5)
  local g, s, c = math.floor(copper / 10000), math.floor(copper / 100) % 100, copper % 100
  local parts = {}
  if g > 0 then parts[#parts + 1] = "|cffffd24a" .. g .. "|r" .. COIN:format("Gold") end
  if g > 0 or s > 0 then parts[#parts + 1] = "|cffd8dde6" .. s .. "|r" .. COIN:format("Silver") end
  if g < 10 then parts[#parts + 1] = "|cfff0a060" .. c .. "|r" .. COIN:format("Copper") end
  return table.concat(parts, " ")
end

function ns.TooltipPriceLines(id)
  local price, t = ns.CurrentPrice(id)
  local m = ns.market and ns.market.items and ns.market.items[id]
  local f = m and m.f
  if f and f.ts and f.min and f.min > 0 and (f.qty or 0) > 0 and (not t or f.ts > t) then price, t = f.min, f.ts end
  local s24 = f and f.s24
  -- items GoldOracle doesn't track: the companion's latest snapshot of every item on your house
  local a = ns.market and ns.market.all and ns.market.all[id]
  local at = ns.market and ns.market.allTs
  if a and at and (not t or at > t) then price, t = a[1], at; s24 = s24 or a[3] end
  if not price then return nil end
  local L = "|cffffd100"                                   -- labels: the game's tooltip yellow
  local out = { L .. "Auction:|r " .. ns.CoinText(price) }
  if s24 then
    local n = math.floor(s24 + 0.5)
    out[#out + 1] = L .. "Last 24h:|r " .. (n > 0 and "|cff5cff8a" or "|cff9a9a9a") .. n .. " sold|r"
  end
  local age = ns.Now() - t
  local ac = age < 6 * 3600 and "|cff5cff8a" or (age < 48 * 3600 and "|cffffe066" or "|cffff8a6b")
  out[#out + 1] = L .. "Latest:|r " .. ac .. ago(t) .. "|r"
  -- Shift: what the ones you have would sell for (this character's bags and bank)
  if IsShiftKeyDown and IsShiftKeyDown() then
    local n = (GetItemCount and GetItemCount(id, true)) or (ns.CountOwned and ns.CountOwned(id)) or 0
    if type(n) == "number" and n > 0 then
      out[#out + 1] = string.format("%sYour %d:|r %s |cff9a9a9a· %s after the 5%% cut|r", L, n,
        ns.CoinText(price * n), ns.CoinText(price * n * 0.95))
    end
  end
  return out
end

-- Bold (outlined) text for our lines; tooltip lines are reused, so put the font back after.
local boldFont
local function boldLine(tt)
  local name = tt.GetName and tt:GetName()
  local fs = name and _G[name .. "TextLeft" .. tt:NumLines()]
  if not fs or not fs.GetFont then return end
  local file, size = fs:GetFont()
  if not file then return end
  fs:SetFont(file, size, "OUTLINE")
  tt.goBold = tt.goBold or {}
  tt.goBold[#tt.goBold + 1] = fs
  if not tt.goBoldHooked and tt.HookScript then
    tt.goBoldHooked = true
    tt:HookScript("OnTooltipCleared", function(self)
      for _, f in ipairs(self.goBold or {}) do
        local fl, sz = f:GetFont()
        if fl then f:SetFont(fl, sz, "") end
      end
      self.goBold = {}
    end)
  end
end
ns.BoldTooltipLine = boldLine

local function onTooltip(tt, data)
  if not ns.db or not ns.db.opts.tooltip then return end
  local id = data and data.id
  if not id then return end
  local priceLines = ns.TooltipPriceLines(id)
  local tracked = ns.db.watch[id] or ns.db.prices[id]
  if not tracked then
    for _, s in ipairs(ns.db.signals) do if s.id == id then tracked = true; break end end
  end
  if not tracked and not priceLines then return end
  tt:AddLine(" ")
  for _, l in ipairs(priceLines or {}) do tt:AddLine(l, 1, 1, 1); pcall(boldLine, tt) end
  if not tracked then return end
  local p = ns.Predict(id)
  -- Normally just the verdict. Hold Shift for the full forecast.
  if not (IsShiftKeyDown and IsShiftKeyDown()) then
    tt:AddLine(ns.C.accent .. "GoldOracle: |r" .. SIGNALS()[p.signal or "HOLD"], 1, 1, 1)
    return
  end
  tt:AddLine("GoldOracle: " .. ns.FormatForecast(p, false), 1, 1, 1, true)
  if p.low then
    tt:AddLine(string.format("  %s  |cffb0b5c0%dd range %s - %s|r", sigTag(p.signal), p.horizon, ns.Money(p.low), ns.Money(p.high)), 1, 1, 1)
  end
  if p.reasons[1] then tt:AddLine("  " .. p.reasons[1].text, 0.6, 0.6, 0.6, true) end
  local sell = ns.SellLine and ns.SellLine(id)
  if sell then tt:AddLine("  Market: " .. sell, 0.44, 0.66, 0.86, true) end
  local mi = ns.MarketInfo and ns.MarketInfo(id)
  if mi and mi.neutralMin and mi.min then
    tt:AddLine(string.format("  Blackwater: %s (your house %s)", ns.Money(mi.neutralMin), ns.Money(mi.min)), 0.44, 0.66, 0.86)
  end
  local st, sold, out = ns.MySellThrough(p.name)
  if st then tt:AddLine(string.format("  You: %d of %d sold in 30 days (%.0f%%)", sold, out, st * 100), 0.44, 0.66, 0.86) end
  if ns.ahOpen and ns.PostAdvice then
    local a = ns.PostAdvice(id)
    if a and a.price then
      tt:AddLine(string.format("  Sell: %s%s%s", a.vendor and "vendor it" or ns.Money(a.price),
        a.duration and (", " .. a.duration) or "", a.hold and " (or wait: someone is dumping)" or ""), 1, 0.82, 0)
    end
  end
  local tr = ns.Cached("tr" .. id, 60, function() local n, h = ns.ItemTrackRecord(id); return { n, h } end)
  local n, hits = tr[1], tr[2]
  if n > 0 then tt:AddLine(string.format("  Forecasts for this item: %d of %d right", hits, n), 0.6, 0.6, 0.6) end
end

function ns.HookTooltip()
  if TooltipDataProcessor and Enum.TooltipDataType then
    TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, onTooltip)
  end
end

-- Link box: WoW can't open a browser, so the address is shown selected for Ctrl+C.
local linkBox
function ns.ShowLink(url, label)
  if not url then return end
  if not linkBox then
    local f = ns.DialogFrame("GoldOracleLinkBox", 540, 136, "", "TOOLTIP")    -- above every window
    f:ClearAllPoints(); f:SetPoint("CENTER", 0, 120)
    f.title:SetFontObject("GoldOracleFont_Title")
    f.title:SetPoint("RIGHT", f.close, "LEFT", -10, 0); f.title:SetJustifyH("LEFT")
    if f.title.SetWordWrap then f.title:SetWordWrap(false) end
    f.eb = ns.EditBox(f, 508, 30); f.eb:SetPoint("TOPLEFT", 16, -60)
    f.eb:SetScript("OnTextChanged", function(self, user) if user then self:SetText(f.url); self:HighlightText() end end)
    -- Escape mustn't close it (or, passed on, the addon's windows): only the x or a click
    -- outside does. Escape and Enter just leave the text box.
    f.eb:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    f.eb:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
    for i = #UISpecialFrames, 1, -1 do
      if UISpecialFrames[i] == "GoldOracleLinkBox" then table.remove(UISpecialFrames, i) end
    end
    f.watch = CreateFrame("Frame")
    if pcall(f.watch.RegisterEvent, f.watch, "GLOBAL_MOUSE_DOWN") then
      f.watch:SetScript("OnEvent", function()
        if f:IsShown() and not f:IsMouseOver() and not f.justOpened then f:Hide() end
      end)
    end
    f.eb:HookScript("OnEditFocusGained", function(self) self:HighlightText() end)
    f.hint = ns.Text(f, "GoldOracleFont_Muted"); f.hint:SetPoint("TOPLEFT", 18, -102)
    f.hint:SetText("Press Ctrl+C to copy, then paste it in your browser. Click outside or x to close.")
    linkBox = f
  end
  label = (label or "Blizzard post"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  linkBox.url = url
  linkBox.title:SetText(label)
  linkBox.eb:SetText(url)
  linkBox:Show(); linkBox:Raise()          -- also when it was already open behind something
  -- the click that opened it mustn't count as a click outside
  linkBox.justOpened = true
  C_Timer.After(0.1, function() linkBox.justOpened = false end)
  linkBox.eb:SetFocus(); linkBox.eb:HighlightText()
end
