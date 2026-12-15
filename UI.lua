-- GoldOracle: windows and tooltip lines.
local _, ns = ...

local function COLORS() return { RISING = ns.C.good, FALLING = ns.C.bad, STABLE = ns.C.text } end
local function SIGNALS()
  return { BUY = ns.C.good .. "BUY|r", SELL = ns.C.bad .. "SELL|r", HOLD = ns.C.muted .. "HOLD|r" }
end
local function sigTag(s) return "[" .. (SIGNALS()[s or "HOLD"]) .. "]" end

-- Small standalone dialog (the paste box). The main panes use ns.Window.
local function makeWindow(name, title, w, h)
  local f = CreateFrame("Frame", name, UIParent, "BackdropTemplate")
  f:SetSize(w, h)
  f:SetPoint("CENTER")
  ns.Backdrop(f, ns.Skin.bg, ns.Skin.accent)
  f:SetMovable(true); f:EnableMouse(true); f:RegisterForDrag("LeftButton")
  f:SetScript("OnDragStart", f.StartMoving)
  f:SetScript("OnDragStop", f.StopMovingOrSizing)
  f:SetFrameStrata("FULLSCREEN_DIALOG")
  f.title = ns.Text(f, "GoldOracleFont_Title")
  f.title:SetPoint("TOPLEFT", 14, -12)
  f.title:SetText(title)
  local close = ns.Button(f, "X", 26, 24)
  close:SetPoint("TOPRIGHT", -8, -8)
  close:SetScript("OnClick", function() f:Hide() end)
  tinsert(UISpecialFrames, name)   -- Escape closes it
  f:Hide()
  return f
end
ns.Dialog = makeWindow

local function button(parent, text, w, onClick, kind, tipTitle, tipText)
  local b = ns.Button(parent, text, w, 26, kind, tipTitle, tipText)
  b:SetScript("OnClick", onClick)
  return b
end

-- Main forecast pane -----------------------------------------------------------
local main, list, detail, search
local tiles = {}
local filter, sortKey, sortDesc = "all", "change", true
local FILTERS = { { "all", "All" }, { "BUY", "Buy" }, { "SELL", "Sell" }, { "rising", "Rising" }, { "falling", "Falling" },
  { "watched", "Watched" }, { "posts", "New posts", "Items touched by a hotfix or blue post in the last 7 days, newest first." } }

local detailLinks = {}
local function showDetail(p)
  detailLinks = {}
  if p and ns.UpdateChart then ns.UpdateChart(p) end      -- an open chart follows horizon switches
  if not p then
    detail:SetText(ns.C.muted .. "Click an item for the full reasoning and its price chart. Right-click for options, shift-click to link it.|r")
    return
  end
  detail:SetText(ns.FormatForecast(p, true, detailLinks))
end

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

local function itemMenu(p)
  local id = p.id
  local watched = ns.db.watch[id]
  local entries = {
    { text = "Price chart", func = function() ns.ShowChart(p) end },
    { text = "Explain in chat", func = function() SlashCmdList.GOLDORACLE("explain " .. id) end },
    { text = "Search it on the auction house", disabled = not ns.ahOpen, func = function()
      local sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
      pcall(C_AuctionHouse.SendSearchQuery, C_AuctionHouse.MakeItemKey(id), sorts, true)
    end },
    { text = watched and "Stop watching" or "Watch this item", func = function()
      ns.db.watch[id] = (not watched) or nil; ns.RefreshUI()
    end },
  }
  for i, l in ipairs(sourceLinks(p)) do
    if i > 4 then break end
    local label = l.label:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
    if #label > 46 then label = label:sub(1, 44) .. "..." end
    entries[#entries + 1] = { text = "Source: " .. label, func = function() ns.ShowLink(l.url, l.label) end }
  end
  if ns.ModuleOn("alerts") and p.cur then
    entries[#entries + 1] = { text = "Alert me if it drops 10%", func = function() ns.AddAlert(id, "<", math.floor(p.cur * 0.9)) end }
    entries[#entries + 1] = { text = "Alert me if it rises 10%", func = function() ns.AddAlert(id, ">", math.floor(p.cur * 1.1)) end }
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

local function buildMain()
  main = ns.Window("GoldOracleFrame", "forecast", "7-day price forecast")
  local top = main.top
  local gap = 8
  local w = (ns.WIN_W - 24 - gap * 3) / 4
  tiles.goal   = ns.Tile(main, 12, top, w, "GOAL", "accent")
  tiles.deals  = ns.Tile(main, 12 + (w + gap), top, w, "DEALS NOW", "good")
  tiles.acc    = ns.Tile(main, 12 + (w + gap) * 2, top, w, "FORECAST TRACK RECORD", "accent2")
  tiles.market = ns.Tile(main, 12 + (w + gap) * 3, top, w, "MARKET DATA", "warn")
  ns.SetTip(tiles.goal, "Goal", "Click to open the gold planner.")
  ns.SetTip(tiles.deals, "Deals", "Click to open Operations. Run a snipe pass at the auction house to find deals.")
  ns.SetTip(tiles.acc, "Track record", "How often past forecasts got the direction right. Click for details in chat.")
  ns.SetTip(tiles.market, "Market data", "Age of the Blizzard auction data from the companion. Click for what is saved.")
  tiles.goal:SetScript("OnClick", function() ns.ShowPane("plan") end)
  tiles.deals:SetScript("OnClick", function() ns.ShowPane("operations") end)
  tiles.acc:SetScript("OnClick", function() for _, l in ipairs(ns.AccuracyLines()) do ns.Print(l) end end)
  tiles.market:SetScript("OnClick", function() SlashCmdList.GOLDORACLE("data") end)

  -- filter chips + search
  local y = top - tiles.goal.h - 10
  main.filters = {}
  local x = 12
  for _, f in ipairs(FILTERS) do
    local b = ns.Button(main, f[2], f[1] == "posts" and 110 or 74, 26, "tab", f[3] and f[2], f[3])
    b:SetPoint("TOPLEFT", x, y)
    b:SetScript("OnClick", function() filter = f[1]; ns.RefreshUI() end)
    main.filters[f[1]] = b
    x = x + (f[1] == "posts" and 114 or 78)
  end
  search = ns.EditBox(main, 200, 26)
  search:SetPoint("TOPRIGHT", -12, y)
  search:SetScript("OnTextChanged", function() ns.RefreshUI() end)
  local ph = ns.Text(search, "GoldOracleFont_Muted"); ph:SetPoint("LEFT", 8, 0); ph:SetText("Search items...")
  search:HookScript("OnEditFocusGained", function() ph:Hide() end)
  search:HookScript("OnEditFocusLost", function(self) ph:SetShown(self:GetText() == "") end)

  list = ns.RowList(main, 12, y - 34, ns.WIN_W - 24, {
    rows = ns.db.opts.forecastRows or 9, icon = true,
    cols = {
      { key = "name", label = "Item", w = 220, sort = true },
      { key = "sig", label = "Signal", w = 60, sort = true },
      { key = "now", label = "Now", w = 95, justify = "RIGHT", sort = true },
      { key = "target", label = "Forecast", w = 95, justify = "RIGHT" },
      { key = "range", label = "Likely range", w = 160, justify = "RIGHT" },   -- "Latest post" in New posts
      { key = "change", label = "Change", w = 70, justify = "RIGHT", sort = true },
      { key = "conf", label = "Conf.", w = 50, justify = "RIGHT", sort = true },
    },
    onSort = function(key)
      if sortKey == key then sortDesc = not sortDesc else sortKey, sortDesc = key, key ~= "name" end
      ns.RefreshUI()
    end,
    onSelect = function(it, btn)                     -- a left click also opens the chart window
      showDetail(it.data)
      if btn == "LeftButton" then ns.ShowChart(it.data) end
    end,
    menu = function(it) return itemMenu(it.data) end,
  })

  -- Drag handle between the list and the details: drag up for bigger details, down for a
  -- longer list. Remembered between sessions.
  local listTop = -(y - 34)                       -- list's distance from the window top
  local function maxRows()
    local avail = ns.WIN_H - listTop - 46 - 14 - 90   -- keep at least ~90px of details
    return math.max(3, math.floor((avail - ns.RowH()) / ns.RowH()))
  end
  local grip = CreateFrame("Button", nil, main)
  grip:SetPoint("TOPLEFT", list.frame, "BOTTOMLEFT", 0, -1)
  grip:SetPoint("TOPRIGHT", list.frame, "BOTTOMRIGHT", 0, -1)
  grip:SetHeight(12)
  local gl = grip:CreateTexture(nil, "ARTWORK")
  gl:SetPoint("CENTER"); gl:SetSize(60, 3); gl:SetColorTexture(1, 1, 1, 0.18)
  grip:SetScript("OnEnter", function(self)
    gl:SetColorTexture(ns.Skin.accent[1], ns.Skin.accent[2], ns.Skin.accent[3], 0.9)
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR")
    GameTooltip:SetText("Drag to resize the details")
    GameTooltip:Show()
  end)
  grip:SetScript("OnLeave", function()
    if not grip.drag then gl:SetColorTexture(1, 1, 1, 0.18) end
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
    gl:SetColorTexture(1, 1, 1, 0.18)
  end)
  function ns.SetForecastRows(n)
    n = math.max(3, math.min(maxRows(), math.floor(n)))
    if n == list:Rows() then return end
    list:SetRows(n)
    ns.db.opts.forecastRows = n
  end
  if list:Rows() > maxRows() then ns.SetForecastRows(maxRows()) end   -- e.g. after a bigger text size

  local panel = ns.Panel(main)
  panel:SetPoint("TOPLEFT", list.frame, "BOTTOMLEFT", 0, -14)
  panel:SetPoint("BOTTOMRIGHT", -12, 46)
  detail = ns.Text(panel)
  detail:SetPoint("TOPLEFT", 10, -8); detail:SetPoint("BOTTOMRIGHT", -10, 8)
  detail:SetJustifyH("LEFT"); detail:SetJustifyV("TOP"); detail:SetSpacing(3)
  -- [source] links in the reasons are clickable
  if panel.SetHyperlinksEnabled then pcall(panel.SetHyperlinksEnabled, panel, true) end
  pcall(panel.SetScript, panel, "OnHyperlinkClick", function(_, link)
    local n = tonumber(type(link) == "string" and link:match("^goldoracle:link:(%d+)$"))
    local l = n and detailLinks[n]
    if l then ns.ShowLink(l.url, l.label) end
  end)
  pcall(panel.SetScript, panel, "OnHyperlinkEnter", function(self)
    GameTooltip:SetOwner(self, "ANCHOR_CURSOR"); GameTooltip:SetText("Click to copy the link to the Blizzard post")
    GameTooltip:Show()
  end)
  pcall(panel.SetScript, panel, "OnHyperlinkLeave", function() GameTooltip:Hide() end)

  local b1 = button(main, "Price check", 104, function() ns.ScanWatchlist() end, nil,
    "Price check", "Searches your watchlist and farm drops on the auction house.")
  b1:SetPoint("BOTTOMLEFT", 12, 12)
  local b2 = button(main, "Full scan", 90, function() ns.FullScan() end, nil,
    "Full scan", "Reads every listing at once. Allowed about once per 15 minutes.")
  b2:SetPoint("LEFT", b1, "RIGHT", 6, 0)
  local b3 = button(main, "Snipe pass", 96, function() ns.SnipePass() end, "primary",
    "Snipe pass", "Looks for underpriced listings. Results go to Operations.")
  b3:SetPoint("LEFT", b2, "RIGHT", 6, 0)
  local b4 = button(main, "Paste notes", 104, function() ns.ShowPaste() end, nil,
    "Paste notes", "Paste Blizzard hotfix notes to turn them into price signals.")
  b4:SetPoint("LEFT", b3, "RIGHT", 6, 0)
  local b5 = button(main, "Events", 76, function() ns.ToggleEvents() end, nil, "Event calendar", "Raid resets, launches and your own events.")
  b5:SetPoint("LEFT", b4, "RIGHT", 6, 0)
  -- forecast horizon
  main.hBtns = {}
  local prev
  for i = #ns.Horizons, 1, -1 do
    local h = ns.Horizons[i]
    local hb = ns.Button(main, h .. "d", 44, 26, nil, h .. "-day forecast", "Show forecasts for the next " .. h .. (h == 1 and " day." or " days."))
    if prev then hb:SetPoint("RIGHT", prev, "LEFT", -4, 0) else hb:SetPoint("BOTTOMRIGHT", -12, 12) end
    hb:SetScript("OnClick", function() ns.db.opts.horizon = h; ns.RefreshUI() end)
    main.hBtns[h] = hb
    prev = hb
  end
end

-- links: when given, reasons with a source get a clickable [source] link, and the
-- link details are stored in this table by number.
local function linkTag(links, url, label)
  if not (links and url) then return "" end
  for n, l in ipairs(links) do if l.url == url then return string.format(" |cff66bbff|Hgoldoracle:link:%d|h[source]|h|r", n) end end
  links[#links + 1] = { url = url, label = label }
  return string.format(" |cff66bbff|Hgoldoracle:link:%d|h[source]|h|r", #links)
end

function ns.FormatForecast(p, withReasons, links)
  local C = ns.C
  local col = COLORS()[p.label] or ""
  local price = p.cur and string.format("%s -> %s", ns.Money(p.cur), ns.Money(p.target)) or "no price yet"
  local range = p.low and string.format(" (%s - %s)", ns.Money(p.low), ns.Money(p.high)) or ""
  local sig = sigTag(p.signal)
  local line = string.format("%s %s%s %+.0f%%|r  %s  %s%s%s  (confidence %d%%)|r",
    sig, col, p.label, p.pct * 100, p.name, C.muted, price, range, math.floor(p.confidence * 100 + 0.5))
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
  for h, b in pairs(main.hBtns) do if h == H then b:LockHighlight() else b:UnlockHighlight() end end
  for k, b in pairs(main.filters) do if k == filter then b:LockHighlight() else b:UnlockHighlight() end end
  main.subtitle:SetText(H .. "-day price forecast")
  -- tiles
  local goal = ns.db.goal and ns.GoalProgressLine and ns.GoalProgressLine()
  tiles.goal.value:SetText(goal and goal:match("(%d+%%)") and (C.text .. goal:match("(%d+%%)") .. " done|r")
    or (ns.db.goal and "weekly kit" or C.muted .. "none set|r"))
  local best = ns.deals and ns.deals[1]
  tiles.deals.value:SetText(best and string.format("%d, best %s+%s|r", #ns.deals, C.good, ns.Money(best.profit)) or C.muted .. "none yet|r")
  local acc = ns.Cached("acc60", 30, ns.Accuracy, 60)
  local mdl = ns.market and ns.market.model
  local accText = (mdl and mdl.tests and mdl.tests > 0) and string.format("model %+.0f%% vs no change", mdl.skill * 100) or nil
  tiles.acc.value:SetText(acc.n > 0 and string.format("%.0f%% right (%d)", acc.hitRate * 100, acc.n) or accText
    or string.format("%s%d waiting|r", C.muted, #ns.db.predLog))
  if ns.market and ns.market.generated and ns.market.generated > 0 then
    local h = (ns.Now() - ns.market.generated) / 3600
    tiles.market.value:SetText(string.format("%s%.0f h old|r", h > 3 and C.warn or C.good, h))
  else
    tiles.market.value:SetText(C.muted .. "not set up|r")
  end
  -- list
  local q = ((search and search:GetText()) or ""):lower()
  local all = ns.ForecastAll()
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
    if ps[1] then posts[p.id] = ps; nPosts = nPosts + 1 end
  end
  main.filters.posts:SetText(nPosts > 0 and ("New posts (" .. nPosts .. ")") or "New posts")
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
          name = p.name, sig = SIGNALS()[p.signal or "HOLD"],
          now = p.cur and ns.Money(p.cur) or C.muted .. "no price|r",
          target = p.target and (col .. ns.Money(p.target) .. "|r") or "",
          range = (filter == "posts" and posts[p.id])
            and string.format("%s%s|r %s", (posts[p.id][1].kind == "announce") and "|cff66bbff" or "|cffffc74d",
              date("%d %b", posts[p.id][1].t), C.muted .. (posts[p.id][1].reason or "") .. "|r")
            or (p.low and (C.muted .. ns.Money(p.low) .. " - " .. ns.Money(p.high) .. "|r") or ""),
          change = string.format("%s%+.0f%%|r", col, p.pct * 100),
          conf = string.format("%s%d%%|r", C.muted, math.floor(p.confidence * 100 + 0.5)),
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
  paste = makeWindow("GoldOraclePaste", "Paste hotfix or patch notes", 560, 420)
  local t = ns.Text(paste, "GoldOracleFont_Label")
  t:SetPoint("TOPLEFT", 14, -46); t:SetText("Title:")
  local title = ns.EditBox(paste, 420, 26)
  title:SetPoint("LEFT", t, "RIGHT", 10, 0)
  title:SetText("Pasted notes")
  local sf = CreateFrame("ScrollFrame", nil, paste, "UIPanelScrollFrameTemplate")
  sf:SetPoint("TOPLEFT", 14, -80); sf:SetPoint("BOTTOMRIGHT", -34, 48)
  local eb = CreateFrame("EditBox", nil, sf)
  eb:SetMultiLine(true); eb:SetFontObject("GoldOracleFont_Body"); eb:SetWidth(500); eb:SetAutoFocus(false)
  eb:SetMaxLetters(0)
  eb:SetScript("OnEscapePressed", eb.ClearFocus)
  sf:SetScrollChild(eb)
  sf:SetScript("OnMouseDown", function() eb:SetFocus() end)
  local go = button(paste, "Analyze", 110, function()
    local n = ns.IngestText(eb:GetText(), title:GetText(), ns.Now())
    ns.Print(string.format("Found %d price signals in the pasted notes.", n))
    eb:SetText(""); paste:Hide()
    if not main or not main:IsShown() then ns.ToggleMain() else ns.RefreshUI() end
  end, "primary")
  go:SetPoint("BOTTOMRIGHT", -14, 12)
  local hint = ns.Text(paste, "GoldOracleFont_Muted")
  hint:SetPoint("BOTTOMLEFT", 14, 18)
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
  -- Normally just the verdict. Hold Shift for the full forecast.
  if not (IsShiftKeyDown and IsShiftKeyDown()) then
    tt:AddLine("GoldOracle: " .. SIGNALS()[p.signal or "HOLD"], 1, 1, 1)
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
    local f = CreateFrame("Frame", "GoldOracleLinkBox", UIParent, "BackdropTemplate")
    f:SetSize(520, 120); f:SetPoint("CENTER", 0, 120); f:SetFrameStrata("FULLSCREEN_DIALOG")
    if ns.Skin and f.SetBackdrop then
      f:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
      f:SetBackdropColor(unpack(ns.Skin.panel)); f:SetBackdropBorderColor(unpack(ns.Skin.accent))
    end
    f:EnableMouse(true); f:SetMovable(true); f:RegisterForDrag("LeftButton")
    f:SetScript("OnDragStart", f.StartMoving); f:SetScript("OnDragStop", f.StopMovingOrSizing)
    f.title = ns.Text(f, "GoldOracleFont_Header"); f.title:SetPoint("TOPLEFT", 12, -10); f.title:SetPoint("RIGHT", -40, 0)
    f.title:SetJustifyH("LEFT"); if f.title.SetWordWrap then f.title:SetWordWrap(false) end
    f.eb = ns.EditBox(f, 496, 26); f.eb:SetPoint("TOPLEFT", 12, -40)
    f.eb:SetScript("OnTextChanged", function(self, user) if user then self:SetText(f.url); self:HighlightText() end end)
    f.eb:SetScript("OnEscapePressed", function() f:Hide() end)
    f.eb:SetScript("OnEnterPressed", function() f:Hide() end)
    f.eb:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
    f.hint = ns.Text(f, "GoldOracleFont_Muted"); f.hint:SetPoint("TOPLEFT", 12, -76)
    f.hint:SetText("Press Ctrl+C to copy, then paste it into your browser. Escape closes this.")
    local close = ns.Button(f, "X", 26, 24); close:SetPoint("TOPRIGHT", -8, -8)
    close:SetScript("OnClick", function() f:Hide() end)
    tinsert(UISpecialFrames, "GoldOracleLinkBox")
    linkBox = f
  end
  label = (label or "Blizzard post"):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
  linkBox.url = url
  linkBox.title:SetText(label)
  linkBox.eb:SetText(url)
  linkBox:Show()
  linkBox.eb:SetFocus(); linkBox.eb:HighlightText()
end
