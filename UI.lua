-- GoldOracle: windows and tooltip lines.
local _, ns = ...

local COLORS = { RISING = "|cff40ff40", FALLING = "|cffff5050", STABLE = "|cffcccccc" }
local SIGNAL = { BUY = "|cff40ff40[BUY]|r", SELL = "|cffff5050[SELL]|r", HOLD = "|cff777777[HOLD]|r" }

-- Small standalone dialog (the paste box). The main panes use ns.Window.
local function makeWindow(name, title, w, h)
  local f = CreateFrame("Frame", name, UIParent, "BackdropTemplate")
  f:SetSize(w, h)
  f:SetPoint("CENTER")
  ns.Backdrop(f, ns.Skin.bg)
  f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f:SetFrameStrata("FULLSCREEN_DIALOG")
  f.title = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
  f.title:SetPoint("TOPLEFT", 12, -10)
  f.title:SetText(title)
  local close = ns.Button(f, "x", 22, 20)
  close:SetPoint("TOPRIGHT", -6, -6)
  close:SetScript("OnClick", function() f:Hide() end)
  tinsert(UISpecialFrames, name)   -- Escape closes it
  f:Hide()
  return f
end

local function button(parent, text, w, onClick)
  local b = ns.Button(parent, text, w, 22)
  b:SetScript("OnClick", onClick)
  return b
end

-- Stat tile used at the top of the forecast pane.
local function tile(parent, x, y, w, label)
  local t = CreateFrame("Frame", nil, parent, "BackdropTemplate")
  t:SetSize(w, 46); t:SetPoint("TOPLEFT", x, y)
  ns.Backdrop(t, { 0.09, 0.09, 0.11, 1 })
  t.label = t:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  t.label:SetPoint("TOPLEFT", 8, -6); t.label:SetText(label)
  t.value = t:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
  t.value:SetPoint("BOTTOMLEFT", 8, 7); t.value:SetPoint("RIGHT", -8, 0)
  t.value:SetJustifyH("LEFT"); t.value:SetWordWrap(false)
  return t
end

-- Main forecast pane -----------------------------------------------------------
local main, body
local tiles = {}
local function buildMain()
  main = ns.Window("GoldOracleFrame", "forecast", "7-day price forecast")
  local top = main.top
  local w = (ns.WIN_W - 24 - 18) / 4
  tiles.goal   = tile(main, 12, top, w, "GOAL")
  tiles.deals  = tile(main, 12 + (w + 6), top, w, "DEALS NOW")
  tiles.acc    = tile(main, 12 + (w + 6) * 2, top, w, "FORECAST TRACK RECORD")
  tiles.market = tile(main, 12 + (w + 6) * 3, top, w, "MARKET DATA")

  local sf = CreateFrame("ScrollFrame", nil, main, "UIPanelScrollFrameTemplate")
  sf:SetPoint("TOPLEFT", 12, top - 54)
  sf:SetPoint("BOTTOMRIGHT", -32, 40)
  local content = CreateFrame("Frame", nil, sf)
  content:SetSize(ns.WIN_W - 60, 10)
  sf:SetScrollChild(content)
  body = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  body:SetPoint("TOPLEFT")
  body:SetWidth(ns.WIN_W - 60)
  body:SetJustifyH("LEFT")
  body:SetSpacing(3)
  main.content = content

  local b1 = button(main, "Price check", 100, function() ns.ScanWatchlist() end)
  b1:SetPoint("BOTTOMLEFT", 12, 10)
  local b2 = button(main, "Full scan", 90, function() ns.FullScan() end)
  b2:SetPoint("LEFT", b1, "RIGHT", 6, 0)
  local b3 = button(main, "Snipe pass", 90, function() ns.SnipePass() end)
  b3:SetPoint("LEFT", b2, "RIGHT", 6, 0)
  local b4 = button(main, "Paste notes", 100, function() ns.ShowPaste() end)
  b4:SetPoint("LEFT", b3, "RIGHT", 6, 0)
  local b5 = button(main, "Events", 70, function() ns.ToggleEvents() end)
  b5:SetPoint("LEFT", b4, "RIGHT", 6, 0)
  local b6 = button(main, "Accuracy", 80, function() for _, l in ipairs(ns.AccuracyLines()) do ns.Print(l) end end)
  b6:SetPoint("LEFT", b5, "RIGHT", 6, 0)
  -- forecast horizon
  main.hBtns = {}
  local prev
  for i = #ns.Horizons, 1, -1 do
    local h = ns.Horizons[i]
    local hb = ns.Button(main, h .. "d", 38, 22)
    if prev then hb:SetPoint("RIGHT", prev, "LEFT", -4, 0) else hb:SetPoint("BOTTOMRIGHT", -12, 10) end
    hb:SetScript("OnClick", function() ns.db.opts.horizon = h; ns.RefreshUI() end)
    main.hBtns[h] = hb
    prev = hb
  end
end

function ns.FormatForecast(p, withReasons)
  local col = COLORS[p.label] or ""
  local price = p.cur and string.format("%s -> %s", ns.Money(p.cur), ns.Money(p.target)) or "no price yet"
  local range = p.low and string.format(" (%s - %s)", ns.Money(p.low), ns.Money(p.high)) or ""
  local sig = SIGNAL[p.signal or "HOLD"]
  local line = string.format("%s %s%s %+.0f%%|r  %s  |cff999999%s%s  (confidence %d%%)|r",
    sig, col, p.label, p.pct * 100, p.name, price, range, math.floor(p.confidence * 100 + 0.5))
  if withReasons then
    if p.signal ~= "HOLD" and p.signalWhy then line = line .. "\n      " .. sig .. " |cffdddddd" .. p.signalWhy .. "|r" end
    local m = p.model
    if m and m.peak and m.trough then
      line = line .. string.format("\n      |cff999999Usually cheapest %s, priciest %s (weekly pattern)|r",
        date("%a %H:00", m.trough[1]), date("%a %H:00", m.peak[1]))
    end
    local sell = ns.SellLine and ns.SellLine(p.id)
    local st, sold, out = ns.MySellThrough(p.name)
    if sell or st then
      line = line .. "\n      |cff6fa8dc" .. (sell and ("Market: " .. sell) or "")
        .. (st and string.format("%sYou: %d of %d sold (%.0f%%)", sell and "   " or "", sold, out, st * 100) or "") .. "|r"
    end
    for i = 1, math.min(3, #p.reasons) do
      local r = p.reasons[i]
      line = line .. string.format("\n      |cff888888%+.1f%%  %s|r", r.v * 100, r.text)
    end
  end
  return line
end

function ns.RefreshUI()
  if not main or not main:IsShown() then return end
  local H = ns.db.opts.horizon or 7
  for h, b in pairs(main.hBtns) do if h == H then b:LockHighlight() else b:UnlockHighlight() end end
  main.subtitle:SetText(H .. "-day price forecast")
  -- tiles
  local goal = ns.db.goal and ns.GoalProgressLine and ns.GoalProgressLine()
  tiles.goal.value:SetText(goal and goal:match("(%d+%%)") and (goal:match("(%d+%%)") .. " done") or (ns.db.goal and "weekly kit" or "|cff777777none set (Plan tab)|r"))
  local best = ns.deals and ns.deals[1]
  tiles.deals.value:SetText(best and string.format("%d, best |cff40ff40+%s|r", #ns.deals, ns.Money(best.profit)) or "|cff777777none (Snipe pass)|r")
  local acc = ns.Cached("acc60", 30, ns.Accuracy, 60)
  local mdl = ns.market and ns.market.model
  local accText = (mdl and mdl.tests and mdl.tests > 0) and string.format("model %+.0f%% vs no change", mdl.skill * 100) or nil
  tiles.acc.value:SetText(acc.n > 0 and string.format("%.0f%% right (%d)", acc.hitRate * 100, acc.n) or accText
    or string.format("|cff777777%d waiting to be graded|r", #ns.db.predLog))
  if ns.market and ns.market.generated and ns.market.generated > 0 then
    local h = (ns.Now() - ns.market.generated) / 3600
    tiles.market.value:SetText(string.format("%s%.0f h old|r", h > 3 and "|cffff9933" or "|cff40ff40", h))
  else
    tiles.market.value:SetText("|cff777777not set up (README)|r")
  end
  -- list
  local lines = {}
  local news = ns.db.newsLog[#ns.db.newsLog]
  if news then
    lines[#lines + 1] = string.format("|cffffd100Latest notes:|r %s  (%d signals)", news.title, news.count)
    lines[#lines + 1] = " "
  end
  for _, p in ipairs(ns.ForecastAll()) do lines[#lines + 1] = ns.FormatForecast(p, true) end
  if #lines == 0 then lines[1] = "Nothing tracked yet. Open the auction house and press Price check." end
  lines[#lines + 1] = " "
  lines[#lines + 1] = "|cff777777Rule-based estimates from hotfix text, market data, your scans and the raid week. They tune themselves as they are graded.|r"
  body:SetText(table.concat(lines, "\n"))
  main.content:SetHeight(body:GetStringHeight() + 10)
end

function ns.ToggleMain()
  if not main then buildMain() end
  if main:IsShown() then main:Hide() else main:Show(); ns.RefreshUI() end
end

-- Paste window -------------------------------------------------------------------
local paste
local function buildPaste()
  paste = makeWindow("GoldOraclePaste", "Paste hotfix or patch notes", 520, 380)
  local t = paste:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  t:SetPoint("TOPLEFT", 14, -32); t:SetText("Title:")
  local title = CreateFrame("EditBox", nil, paste, "InputBoxTemplate")
  title:SetSize(400, 20); title:SetPoint("LEFT", t, "RIGHT", 10, 0); title:SetAutoFocus(false)
  title:SetText("Pasted notes")
  local sf = CreateFrame("ScrollFrame", nil, paste, "UIPanelScrollFrameTemplate")
  sf:SetPoint("TOPLEFT", 14, -60); sf:SetPoint("BOTTOMRIGHT", -34, 42)
  local eb = CreateFrame("EditBox", nil, sf)
  eb:SetMultiLine(true); eb:SetFontObject(ChatFontNormal); eb:SetWidth(460); eb:SetAutoFocus(false)
  eb:SetMaxLetters(0)
  eb:SetScript("OnEscapePressed", eb.ClearFocus)
  sf:SetScrollChild(eb)
  sf:SetScript("OnMouseDown", function() eb:SetFocus() end)
  local go = button(paste, "Analyze", 100, function()
    local n = ns.IngestText(eb:GetText(), title:GetText(), ns.Now())
    ns.Print(string.format("Found %d price signals in the pasted notes.", n))
    eb:SetText(""); paste:Hide()
    if not main or not main:IsShown() then ns.ToggleMain() else ns.RefreshUI() end
  end)
  go:SetPoint("BOTTOMRIGHT", -14, 10)
  local hint = paste:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
  hint:SetPoint("BOTTOMLEFT", 14, 16)
  hint:SetText("Copy the notes from the Blizzard forum, click the box, Ctrl+V.")
  paste.eb = eb
end

function ns.ShowPaste()
  if not paste then buildPaste() end
  paste:Show(); paste.eb:SetFocus()
end

-- News log: what each set of notes changed --------------------------------------
function ns.ShowNewsLog()
  local log = ns.db.newsLog
  if #log == 0 then ns.Print("No notes analyzed yet."); return end
  for i = math.max(1, #log - 4), #log do
    local n = log[i]
    ns.Print(string.format("|cffffd100%s|r (%s): %d signals", n.title, date("%d %b %H:%M", n.t), n.count))
  end
  local shown = 0
  for i = #ns.db.signals, 1, -1 do
    local s = ns.db.signals[i]
    ns.Print(string.format("  %s %s: %s", s.dir > 0 and "|cff40ff40UP|r" or "|cffff5050DOWN|r", s.name or s.id, s.reason))
    shown = shown + 1
    if shown >= 12 then break end
  end
end

-- Tooltip line --------------------------------------------------------------------
local function onTooltip(tt, data)
  if not ns.db or not ns.db.opts.tooltip then return end
  local id = data and data.id
  if not id then return end
  local tracked = ns.db.watch[id] or ns.db.prices[id]
  if not tracked then
    for _, s in ipairs(ns.db.signals) do if s.id == id then tracked = true; break end end
  end
  if not tracked then return end
  local p = ns.Predict(id)
  tt:AddLine(" ")
  tt:AddLine("GoldOracle: " .. ns.FormatForecast(p, false), 1, 1, 1, true)
  if p.low then
    tt:AddLine(string.format("  %s  |cffaaaaaa%dd range %s - %s|r", SIGNAL[p.signal or "HOLD"], p.horizon, ns.Money(p.low), ns.Money(p.high)), 1, 1, 1)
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
