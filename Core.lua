-- GoldOracle: saved data, events and slash commands.
local ADDON, ns = ...

local DEFAULTS = {
  watch = {}, prices = {}, names = {}, signals = {}, newsSeen = {}, newsLog = {},
  recipes = {}, links = {}, vendor = {}, lastFull = 0, farmStats = {},
  predLog = {}, grades = {}, weights = {}, chars = {}, alerts = {}, nprices = {}, snipeStats = {}, events = {},
  ledger = { events = {}, stock = {}, mailSeen = {} },
  money = { tx = {}, worth = {} },
  opts = { tooltip = true, bartering = false, recordAll = false, region = nil, zoneHints = true, modules = {}, horizon = 7,
    watchChat = true, watchSound = false },
}
local SIGNAL_MAX_AGE = 60 * 86400
ns.VERSION = "0.20.15"
-- Saved data format. Bump only with a migration below; never wipe the player's data.
local SCHEMA = 1

function ns.Print(msg) print("|cffffc84dGoldOracle|r: " .. tostring(msg)) end
function ns.Alert(msg)
  ns.Print(msg)
  if RaidNotice_AddMessage and RaidWarningFrame then
    RaidNotice_AddMessage(RaidWarningFrame, "GoldOracle: " .. msg, ChatTypeInfo["RAID_WARNING"])
  end
end

local function hash(s)
  local h = 5381
  for i = 1, #s do h = (h * 33 + string.byte(s, i)) % 4294967296 end
  return string.format("%08x", h)
end

function ns.InitDB(saved)
  local db = saved or {}
  for k, v in pairs(DEFAULTS) do
    if db[k] == nil then
      if type(v) == "table" then
        local copy = {}; for a, b in pairs(v) do copy[a] = b end; db[k] = copy
      else db[k] = v end
    end
  end
  for k, v in pairs(DEFAULTS.opts) do if db.opts[k] == nil then db.opts[k] = v end end
  for k, v in pairs(DEFAULTS.ledger) do if db.ledger[k] == nil then db.ledger[k] = {} end end
  db.money = db.money or {}
  db.money.tx = db.money.tx or {}
  db.money.worth = db.money.worth or {}
  if not next(db.watch) then for _, id in ipairs(ns.DefaultWatch) do db.watch[id] = true end end
  -- migrations go here, oldest first, e.g. if (db.schema or 0) < 2 then ... end
  if db.opts.horizon == 30 then db.opts.horizon = 7 end   -- the 30-day view was removed in 0.11
  -- Before 0.12.1 the ledger read the wrong invoice value as the item count (usually 0):
  -- sales were dropped and purchases saved with quantity 0. Remove those broken entries.
  if not db.ledgerFix1 then
    local kept = {}
    for _, e in ipairs(db.ledger.events) do
      local bad = (e.qty or 0) <= 0 or (e.net and e.net ~= e.net)
      if not bad then kept[#kept + 1] = e end
    end
    db.ledger.events = kept
    for _, b in pairs(db.ledger.stock) do
      if (b.bought or 0) <= 0 then b.bought, b.cost = 0, 0 end
    end
    db.ledgerFix1 = true
  end
  db.schema = SCHEMA
  db.created = db.created or time()
  ns.db = db
  return db
end

local function pruneSignals()
  local now, keep = ns.Now(), {}
  for _, s in ipairs(ns.db.signals) do
    if now - (s.t or now) < SIGNAL_MAX_AGE then keep[#keep + 1] = s end
  end
  ns.db.signals = keep
end

-- Parse a block of notes once. Returns the number of signals added.
function ns.IngestText(text, title, t, key, url, trust)
  if not text or text:match("^%s*$") then return 0 end
  key = key or ("text:" .. hash(text))
  if ns.db.newsSeen[key] then return 0 end
  local sigs = ns.ParseNotes(text, title, t or ns.Now())
  -- announcements and blue posts: dates go on the calendar, named raids, zones and
  -- professions become weaker "announce" signals for the items they affect
  if ns.ParseAnnouncement then
    local ann, events = ns.ParseAnnouncement(text, title, t or ns.Now())
    local direct = {}
    for _, s in ipairs(sigs) do direct[s.id or s.name] = true end
    for _, s in ipairs(ann) do if not direct[s.id] then sigs[#sigs + 1] = s end end   -- a hotfix line about the item wins
    local n = ns.SaveAnnouncedEvents(events, url)
    if n > 0 then ns.Print(string.format("%d date(s) from \"%s\" added to the event calendar. /go event", n, title or "notes")) end
  end
  -- Skip a change already known from another post or the built-in history: same item,
  -- same kind of change, same direction, within a day and a half.
  local kept = {}
  for _, s in ipairs(sigs) do
    local dup = false
    local sn = s.name and string.lower(s.name)
    for _, o in ipairs(ns.db.signals) do
      if o.kind == s.kind and o.dir == s.dir and math.abs((o.t or 0) - (s.t or 0)) < 36 * 3600
        and ((s.id and o.id == s.id) or (sn and o.name and string.lower(o.name) == sn)) then
        dup = true; break
      end
    end
    if not dup then kept[#kept + 1] = s end
  end
  sigs = kept
  for _, s in ipairs(sigs) do
    s.url = url
    if trust and trust < 1 then s.conf = (s.conf or 0.5) * trust end   -- e.g. Wowhead: not Blizzard's own words
    table.insert(ns.db.signals, s)
  end
  ns.db.newsSeen[key] = true
  ns.db.newsSeen["text:" .. hash(text)] = true
  table.insert(ns.db.newsLog, { title = title or "notes", t = t or ns.Now(), count = #sigs })
  while #ns.db.newsLog > 50 do table.remove(ns.db.newsLog, 1) end
  return #sigs
end

-- Blizzard's hotfix posts are rolling logs: one post holds several dated sections
-- ("December 11, 2026") and is edited as days are added. Split a post into its sections,
-- each dated by the day the changes went live (midday). Text before the first date
-- heading keeps the post's own date.
local MONTH_N = { january = 1, february = 2, march = 3, april = 4, may = 5, june = 6, july = 7,
  august = 8, september = 9, october = 10, november = 11, december = 12 }
function ns.SplitDatedSections(text, postT)
  local out, cur = {}, { t = postT, tag = "intro", lines = {} }
  for line in (text .. "\n"):gmatch("([^\n]*)\n") do
    local mo, d, y = line:match("^%s*(%a+)%s+(%d%d?),?%s+(%d%d%d%d)%s*$")
    local m = mo and MONTH_N[string.lower(mo)]
    if m then
      if #cur.lines > 0 then out[#out + 1] = cur end
      local t = time({ year = tonumber(y), month = m, day = tonumber(d), hour = 12 })
      cur = { t = t, tag = string.format("%04d-%02d-%02d", tonumber(y), m, tonumber(d)), lines = {} }
    elseif line:match("%S") then
      cur.lines[#cur.lines + 1] = line
    end
  end
  if #cur.lines > 0 then out[#out + 1] = cur end
  for _, s in ipairs(out) do s.text = table.concat(s.lines, "\n"); s.lines = nil end
  return out
end

-- Notes fetched by tools/fetch_news.py and written into NewsData.lua.
function ns.ProcessExternalNews()
  local feed = GoldOracle_ExternalNews
  if type(feed) ~= "table" or type(feed.posts) ~= "table" then return end
  local newPosts, newSignals = 0, 0
  -- Signals saved before links were kept get their post's link back.
  local urlByTitle = {}
  for _, post in ipairs(feed.posts) do
    if post.title and type(post.url) == "string" and post.url ~= "" then urlByTitle[post.title] = post.url end
  end
  for _, s in ipairs(ns.db.signals) do
    if not s.url and s.src and urlByTitle[s.src] then s.url = urlByTitle[s.src] end
  end
  for _, post in ipairs(feed.posts) do
    local url = (type(post.url) == "string" and post.url ~= "") and post.url or nil
    local old = "post:" .. tostring(post.id)
    -- Before 0.13.1 a whole post was read once, with the post's date on every change.
    -- Drop those signals so the post is read again section by section, correctly dated.
    if ns.db.newsSeen[old] and not ns.db.newsSeen[old .. ":v2"] then
      local keep = {}
      for _, s in ipairs(ns.db.signals) do
        if not ((url and s.url == url) or (post.title and s.src == post.title)) then keep[#keep + 1] = s end
      end
      ns.db.signals = keep
      ns.db.newsSeen[old .. ":v2"] = true
    end
    if post.text then
      local any = false
      for _, sec in ipairs(ns.SplitDatedSections(post.text, post.date)) do
        local key = old .. ":" .. sec.tag
        if not ns.db.newsSeen[key] then
          local title = post.title .. (sec.tag ~= "intro" and (" / " .. sec.tag) or "")
          newSignals = newSignals + ns.IngestText(sec.text, title, sec.t, key, url,
            post.source == "wowhead" and 0.7 or nil)
          any = true
        end
      end
      ns.db.newsSeen[old] = true
      ns.db.newsSeen[old .. ":v2"] = true
      if any then newPosts = newPosts + 1 end
    end
  end
  if newPosts > 0 then
    ns.Alert(string.format("%d new Blizzard post(s), %d price signals. Type /go posts to see the items.", newPosts, newSignals))
  end
end

local function itemFromArg(arg)
  if not arg or arg == "" then return nil end
  local id = tonumber(arg:match("item:(%d+)") or arg:match("^%s*(%d+)%s*$"))
  if id then return id end
  ns.BuildNameIndex()
  local e = ns.nameByLower[string.lower((arg:gsub("^%s+", ""):gsub("%s+$", "")))]
  return e and e.id
end

-- Every command, grouped. Printed by a plain /go (and /go help).
ns.ItemFromArg = itemFromArg

local HELP = {
  { "Windows", {
    { "show", "open or close GoldOracle (or click the minimap coin)" },
    { "posts", "items touched by a hotfix or blue post in the last 7 days" },
    { "operations", "(or /go ops) snipes, vendor snipes, Blackwater arbitrage, undercuts, resets, sell list" },
    { "ledger", "sales, purchases and profit for all your characters" },
  } },
  { "Auction house (open it first)", {
    { "scan", "price-check your watchlist" },
    { "snipe", "snipe pass: look for deals" },
    { "full", "full scan of the whole auction house (once per 15 min)" },
  } },
  { "Forecasts and news", {
    { "explain <item>", "why an item is forecast to rise or fall (and its range)" },
    { "horizon 1|3|7", "forecast window in days (default 7)" },
    { "events", "event calendar: raid resets, launches, your own events" },
    { "event add 2026-12-20 raid <name>", "add an event (raid, fire, launch, custom)" },
    { "accuracy", "how often past forecasts were right" },
    { "paste", "paste hotfix notes to analyze" },
    { "news", "recent notes and the price signals they gave" },
    { "history [item]", "what Blizzard changed since launch (or for one item)" },
  } },
  { "Watchlist", {
    { "add <item>", "track an item (shift-click it or give its ID)" },
    { "remove <item>", "stop tracking an item" },
    { "list", "show tracked items and prices" },
  } },
  { "Optional modules (off until you turn them on)", {
    { "modules", "choose which optional modules to show" },
    { "module <name> on|off", "crafting, cooldowns, alerts, disenchant, enchanting" },
    { "crafting", "craft or sell the materials? (crafting module)" },
    { "cooldowns", "transmutes and other cooldowns on all characters" },
    { "alert <item> < 11g", "price alert (also > for over, alert list, alert remove 2)" },
    { "enchants", "enchant prices and a trade chat line (enchanting module)" },
  } },
  { "Settings", {
    { "set snipe 30", "flag deals this % under the normal price" },
    { "set spend 200", "most gold to spend on one purchase" },
    { "set profit 1", "smallest profit worth showing, in gold" },
    { "set arb 25", "Blackwater price gap to show, in %" },
    { "set pricing match|undercut", "match the lowest price or undercut by 1c" },
    { "set share 20", "also cap one purchase at this % of your gold (0 = off)" },
    { "set fontsize 15", "text size, 11 to 20 (also in Settings)" },
    { "set scale 110", "window size in % (also in Settings)" },
    { "set theme gold|horde|arcane|frost|noir", "colour theme (also in Settings)" },
    { "set smart|learn|sound|typo on|off", "sniper extras (or Sniper settings in Operations)" },
    { "bindkey", "bind Page Up to Buy top deal (each press is one step)" },
    { "region us|eu", "raid reset schedule (auto-detected)" },
    { "bartering on|off", "you have the Bartering perk (45g Black Market)" },
    { "tooltip on|off", "GoldOracle lines in item tooltips" },
    { "minimap on|off", "show or hide the minimap button" },
    { "weights reset", "start forecast self-tuning over" },
    { "data", "what history is saved and where (it survives addon updates)" },
    { "check", "health check: are all the game functions GoldOracle uses still there?" },
    { "clear", "forget all hotfix signals" },
  } },
}

-- What is saved, and where (shown after an update and by /go data).
function ns.DataSummary()
  local db = ns.db
  local prices = 0
  for _, h in pairs(db.prices) do prices = prices + #h end
  local sessions = 0
  for _, st in pairs(db.farmStats) do sessions = sessions + (st.sessions or 0) end
  return string.format("%d price records, %d graded forecasts, %d ledger entries, %d farm sessions, %d characters",
    prices, #db.grades + #(db.gradesShort or {}), #db.ledger.events, sessions, ns.CountKeys(db.chars))
end

function ns.PrintHelp()
  print("|cffffc84dGoldOracle|r commands (type them in chat):")
  for _, group in ipairs(HELP) do
    print("  |cffffc84d" .. group[1] .. "|r")
    for _, c in ipairs(group[2]) do
      print(string.format("    |cff4fc3dc/go %s|r |cffb0b5c0- %s|r", c[1], c[2]))
    end
  end
end

local function slash(msg)
  local cmd, rest = (msg or ""):match("^%s*(%S*)%s*(.-)%s*$")
  cmd = string.lower(cmd or "")
  if cmd == "" or cmd == "help" or cmd == "?" then ns.PrintHelp()
  elseif cmd == "show" or cmd == "ui" or cmd == "open" then
    local any = false
    for _, p in pairs(ns.panes) do if p:IsShown() then p:Hide(); any = true end end
    if not any then ns.ShowPane(ns.db.opts.lastPane or "forecast") end
  elseif cmd == "forecast" then ns.ShowPane("forecast")
  elseif cmd == "posts" then ns.ShowPane("forecast"); ns.SetForecastFilter("posts")
  elseif cmd == "modules" then ns.ToggleModules()
  elseif cmd == "check" then ns.PrintHealth()
  elseif cmd == "data" then
    ns.Print("Saved: " .. ns.DataSummary())
    ns.Print("Kept by WoW in WTF\\Account\\<account>\\SavedVariables\\GoldOracle.lua (not in the addon folder).")
    ns.Print("The companion keeps market history, settings and daily backups in %LOCALAPPDATA%\\GoldOracle.")
  elseif cmd == "events" then ns.ToggleEvents()
  elseif cmd == "event" then ns.EventCommand(rest)
  elseif cmd == "horizon" and tonumber(rest) then
    local h = tonumber(rest)
    if h == 1 or h == 3 or h == 7 then ns.db.opts.horizon = h; ns.Print("Forecast horizon: " .. h .. " days"); ns.RefreshUI()
    else ns.Print("Choose 1, 3 or 7.") end
  elseif cmd == "module" then
    local key, state = rest:match("^(%S+)%s*(%S*)$")
    local found = false
    for _, m in ipairs(ns.Modules) do if m.key == key then found = true end end
    if not found then
      ns.Print("Modules: crafting, cooldowns, alerts, disenchant, enchanting. Example: /go module crafting on")
    else
      ns.SetModule(key, state ~= "off")
      ns.Print(key .. " module " .. (state ~= "off" and "on" or "off"))
    end
  elseif cmd == "crafting" then ns.OpenTool("crafting")
  elseif cmd == "cooldowns" or cmd == "cds" then ns.OpenTool("cooldowns")
  elseif cmd == "enchants" or cmd == "enchanting" then ns.OpenTool("enchanting")
  elseif cmd == "alert" or cmd == "alerts" then ns.AlertCommand(rest)
  elseif cmd == "minimap" then ns.SetMinimap(rest ~= "off"); ns.Print("Minimap button: " .. (rest ~= "off" and "on" or "off"))
  elseif cmd == "paste" then ns.ShowPaste()
  elseif cmd == "ledger" then ns.ToggleLedger()
  elseif cmd == "flip" or cmd == "flips" then ns.OpenFlip(rest == "mine" and "mine" or (rest == "results" and "results" or "today"))
  elseif cmd == "hours" then
    local id = ns.ItemFromArg(rest or "")
    local p = id and ns.FlipPlan(id)
    if not id then ns.Print("Usage: /go hours <item>")
    elseif not p then ns.Print("Not enough hourly prices for that item's day yet (needs about 4 days).")
    else ns.Print(string.format("%s: cheapest %s (%s), dearest %s (%s), daily swing +%.0f%%.", p.name,
      ns.WindowText(p.hours.buyFrom, p.hours.buyTo), ns.Money(p.buyAt), ns.WindowText(p.hours.sellFrom, p.hours.sellTo), ns.Money(p.sellAt), p.spread * 100)) end
  elseif cmd == "operations" or cmd == "ops" or cmd == "tricks" then ns.ToggleOperations()
  elseif cmd == "snipe" then ns.SnipePass()
  elseif cmd == "set" then
    local o = ns.OpsOpts()
    local key, val = rest:match("^(%S+)%s*(%S*)$")
    local num = tonumber(val)
    if key == "snipe" and num then o.snipePct = num / 100
    elseif key == "spend" and num then o.spendCap = num * 10000
    elseif key == "profit" and num then o.minProfit = num * 10000
    elseif key == "arb" and num then o.arbPct = num / 100
    elseif key == "pricing" and (val == "match" or val == "undercut") then o.undercut = (val == "undercut")
    elseif key == "share" and num then o.goldShare = num / 100
    elseif key == "fontsize" and num then ns.SetFontSize(num); ns.Print("Text size " .. o.fontSize); return
    elseif key == "scale" and num then ns.SetScale(num > 3 and num / 100 or num); ns.Print(string.format("Window size %d%%", o.scale * 100)); return
    elseif key == "theme" and ns.Themes[val] then ns.SetTheme(val); ns.Print(ns.Themes[val].name .. " theme."); return
    elseif key == "font" and (val == "arial" or val == "friz") then o.font = val; ns.ApplyFonts(); return
    elseif key == "smart" then o.smartPass = (val ~= "off")
    elseif key == "learn" then o.learn = (val ~= "off")
    elseif key == "sound" then o.dealSound = (val ~= "off")
    elseif key == "typo" then o.typoAlert = (val ~= "off")
    end
    ns.Print(string.format("Snipe at %.0f%% under normal, spend cap %s%s, min profit %s, arbitrage at %.0f%%, pricing: %s",
      o.snipePct * 100, ns.Money(o.spendCap), o.goldShare > 0 and string.format(" (or %.0f%% of your gold)", o.goldShare * 100) or "",
      ns.Money(o.minProfit), o.arbPct * 100, o.undercut and "undercut 1c" or "match lowest"))
    ns.Print(string.format("Smart pass %s, learning %s, deal sound %s, typo alert %s",
      o.smartPass and "on" or "off", o.learn and "on" or "off", o.dealSound and "on" or "off", o.typoAlert and "on" or "off"))
    if ns.RefreshSniperSettings then ns.RefreshSniperSettings() end
  elseif cmd == "bindkey" then ns.BindKey(true)
  elseif cmd == "accuracy" then for _, l in ipairs(ns.AccuracyLines()) do ns.Print(l) end
  elseif cmd == "weights" and rest == "reset" then ns.db.weights = {}; ns.Print("Forecast weights reset to 1.")
  elseif cmd == "scan" then ns.ScanWatchlist()
  elseif cmd == "full" then ns.FullScan()
  elseif cmd == "stop" then ns.StopScan(true); if ns.ProgressDone then ns.ProgressDone("Stopped") end; ns.Print("Scan stopped.")
  elseif cmd == "add" or cmd == "remove" then
    local id = itemFromArg(rest)
    if not id then ns.Print("Shift-click an item into chat after the command, or give its item ID."); return end
    ns.db.watch[id] = (cmd == "add") or nil
    ns.Print((cmd == "add" and "Watching " or "Stopped watching ") .. (ns.ItemName(id) or id))
    if cmd == "add" then ns.CheckVendorPrice(id) end
    ns.RefreshUI()
  elseif cmd == "list" then
    for id in pairs(ns.db.watch) do ns.Print(string.format("%s  %s", ns.ItemName(id) or id, ns.Money(ns.CurrentPrice(id)))) end
  elseif cmd == "explain" then
    local id = itemFromArg(rest)
    if not id then ns.Print("Which item? /go explain <item link or name>"); return end
    local p = ns.Predict(id)
    ns.Print(ns.FormatForecast(p, false))
    if p.low then ns.Print(string.format("  Likely range in %d days: %s - %s (about 70%%). %s: %s", p.horizon, ns.Money(p.low), ns.Money(p.high), p.signal, p.signalWhy)) end
    if #p.reasons == 0 then ns.Print("  No signals for this item yet.") end
    for _, r in ipairs(p.reasons) do ns.Print(string.format("  %+.1f%%  %s", r.v * 100, r.text)) end
  elseif cmd == "news" then ns.ShowNewsLog()
  elseif cmd == "history" then ns.PrintHistory(rest)
  elseif cmd == "region" and (rest == "us" or rest == "eu") then
    ns.db.opts.region = string.upper(rest); ns.region = ns.db.opts.region; ns.Print("Region set to " .. ns.region)
  elseif cmd == "bartering" then ns.db.opts.bartering = (rest == "on"); ns.Print("Bartering: " .. tostring(ns.db.opts.bartering))
  elseif cmd == "tooltip" then ns.db.opts.tooltip = (rest ~= "off"); ns.Print("Tooltip: " .. tostring(ns.db.opts.tooltip))
  elseif cmd == "clear" then ns.db.signals = {}; ns.db.newsSeen = {}; ns.db.newsLog = {}; ns.Print("Signals cleared."); ns.RefreshUI()
  else ns.Print("Unknown command. Type /go to see them all.") end
end

-- Run fn; if it errors, print the error in chat instead of failing silently (the game
-- hides Lua errors by default, and an error in a slash command leaves the chat box stuck).
function ns.Safe(fn, what)
  return function(...)
    local ok, err = xpcall(fn, function(e) return tostring(e) .. "\n" .. (debugstack and debugstack(2, 4, 0) or "") end, ...)
    if not ok then
      ns.Print("|cffff5555Error in " .. (what or "GoldOracle") .. ":|r " .. tostring(err):gsub("Interface\\AddOns\\", ""))
      ns.Print("Please send this to whoever maintains your GoldOracle.")
    end
  end
end

-- Click on GoldOracle in the game's addons list (the minimap addons button).
GoldOracle_OnAddonCompartmentClick = function(_, button)
  ns.Safe(function()
    if button == "RightButton" then ns.ShowPane("operations") else SlashCmdList.GOLDORACLE("show") end
  end, "addons list click")()
end

-- Files added by an update only load when the game starts: a /reload after unzipping a
-- new version leaves them out. Check one function per file; if one is missing, put a
-- harmless stand-in in its place so the rest keeps working, and say what to do.
local FILE_CHECK = {
  { "Announce.lua", "ParseAnnouncement", "SaveAnnouncedEvents" },
  { "Chart.lua", "Chart", "ShowChart", "UpdateChart", "ChartShown" },
  { "Money.lua", "MoneyHooks", "MoneyInit", "OnMoneyTx", "MoneyContext", "MoneyMark", "MoneyQuestReward",
    "MoneySummary", "RecordWorth", "ClassifyMoney", "SaleCategory", "MoneyTransactions" },
  { "History.lua", "LoadHistory", "HistoryFor", "HistoryURL", "PrintHistory" },
  { "Health.lua", "LoginHealth", "PrintHealth" },
  { "FarmsData.lua" },
  { "Round.lua" },
  { "Extra1.lua", "ReadGameCalendar", "SaveCalendarHolidays", "RequestGameCalendar" },
}
function ns.CheckFiles()
  local missing = {}
  for _, f in ipairs(FILE_CHECK) do
    local gone = false
    for i = 2, #f do
      if ns[f[i]] == nil then gone = true; ns[f[i]] = function() end end
    end
    if f[1] == "FarmsData.lua" and type(ns.Farms) ~= "table" then gone = true; ns.Farms = {}; ns.FallbackPrice = ns.FallbackPrice or {} end
    if f[1] == "Round.lua" and not ns.MEDIA then gone = true end   -- square corners until a restart
    if gone then missing[#missing + 1] = f[1] end
  end
  if (ns.spareLoaded or 0) < 6 then missing[#missing + 1] = "Extra1-6.lua (spare files)" end
  if type(GoldOracle_PastPrices) ~= "table" then GoldOracle_PastPrices = { generated = 0, items = {} } end
  local gone = {}
  for _, m in ipairs(missing) do gone[m] = true end
  if gone["Money.lua"] then
    ns.MoneySummary = function() return { inTotal = 0, outTotal = 0, net = 0, cats = {}, byChar = {}, n = 0 } end
    ns.MoneyCats, ns.MoneyCatByKey = ns.MoneyCats or {}, ns.MoneyCatByKey or {}
  end
  if gone["Chart.lua"] then
    ns.Chart = function(parent)
      local f = CreateFrame("Frame", nil, parent)
      f.SetForecast, f.SetSeries = function() end, function() end
      return f
    end
  end
  ns.missingFiles = missing
  return missing
end

-- Events --------------------------------------------------------------------------
local f = CreateFrame("Frame")
-- Register an event; if a patch removed it, remember that for /go check instead of erroring.
local function listen(e)
  local ok = pcall(f.RegisterEvent, f, e)
  if not ok then ns.eventErrors = ns.eventErrors or {}; table.insert(ns.eventErrors, e) end
end
listen("ADDON_LOADED")
listen("PLAYER_LOGIN")
f:SetScript("OnEvent", function(_, event, ...)
  if event == "ADDON_LOADED" and ... == ADDON then
    GoldOracleDB = ns.InitDB(GoldOracleDB)
    ns.CheckFiles()
    local regionID = GetCurrentRegion and GetCurrentRegion()
    ns.region = ns.db.opts.region or ((regionID == 3) and "EU" or "US")
    ns.ApplyStyle()
    ns.BuildNameIndex()
    pruneSignals()
    ns.LoadMarket()
    ns.LoadPastPrices()
    ns.OpsOpts()
    ns.HookPosts()
    ns.MoneyHooks()
    SLASH_GOLDORACLE1 = "/go"
    SLASH_GOLDORACLE2 = "/goldoracle"
    SlashCmdList.GOLDORACLE = ns.Safe(slash, "/go")
    ns.HookTooltip()
  elseif event == "PLAYER_LOGIN" then
    if ns.CleanAnnounceSignals then
      local n = ns.CleanAnnounceSignals()
      if n > 0 then ns.Print(n .. " blue-post link(s) that weren't about farming were removed.") end
    end
    listen("AUCTION_HOUSE_SHOW")
    listen("AUCTION_HOUSE_CLOSED")
    listen("COMMODITY_SEARCH_RESULTS_UPDATED")
    listen("ITEM_SEARCH_RESULTS_UPDATED")
    listen("REPLICATE_ITEM_LIST_UPDATE")
    listen("TRADE_SKILL_SHOW")
    listen("GET_ITEM_INFO_RECEIVED")
    for _, e in ipairs({ "PLAYER_MONEY", "CHAT_MSG_LOOT", "PLAYER_DEAD", "ZONE_CHANGED_NEW_AREA",
      "MERCHANT_SHOW", "MERCHANT_CLOSED", "MAIL_SHOW", "MAIL_CLOSED", "SKILL_LINES_CHANGED",
      "MAIL_INBOX_UPDATE", "COMMODITY_PRICE_UPDATED", "COMMODITY_PURCHASE_SUCCEEDED",
      "COMMODITY_PURCHASE_FAILED", "OWNED_AUCTIONS_UPDATED", "AUCTION_CANCELED",
      "BAG_UPDATE_DELAYED", "BANKFRAME_OPENED", "PLAYERBANKSLOTS_CHANGED", "PLAYER_LOGOUT",
      "BAG_UPDATE_COOLDOWN", "TRADE_SHOW", "TRADE_CLOSED", "TAXIMAP_OPENED", "TAXIMAP_CLOSED",
      "TRAINER_SHOW", "TRAINER_CLOSED", "LOOT_OPENED", "LOOT_CLOSED", "QUEST_TURNED_IN",
      "CALENDAR_UPDATE_EVENT_LIST" }) do
      listen(e)
    end
    ns.PlayerProfile()
    ns.MoneyInit()
    ns.ResumeSession()
    ns.MinimapButton()
    if not ns.db.opts.bindAsked then ns.db.opts.bindAsked = true; C_Timer.After(6, function() ns.BindKey(false) end) end
    if ns.missingFiles and #ns.missingFiles > 0 then
      C_Timer.After(3, function()
        ns.Alert("Update not finished: restart WoW (a /reload doesn't load new files). Your data is safe.")
        ns.Print("Not loaded yet: " .. table.concat(ns.missingFiles, ", ") .. ". Close the game fully and start it again.")
      end)
    end
    C_Timer.After(10, function() ns.RequestGameCalendar() end)   -- holidays from the in-game calendar
    C_Timer.After(5, function()
      ns.LoginHealth()
      ns.LoadHistory()
      ns.ProcessExternalNews()
      ns.CheckAllVendorPrices()
      ns.GradePredictions()
      ns.LogPredictions()
      ns.CheckSignalFlips()
      if ns.db.addonVersion and ns.db.addonVersion ~= ns.VERSION then
        ns.Print(string.format("Updated %s -> %s. Your history is kept: %s.", ns.db.addonVersion, ns.VERSION, ns.DataSummary()))
      end
      ns.db.addonVersion = ns.VERSION
      ns.SnapshotChar("all")
      ns.CooldownLogin()
      ns.CheckAlertsMarket()
      local line = ns.GoalProgressLine()
      if line then ns.Print(line .. "  /go plan") end
    end)
  elseif event == "AUCTION_HOUSE_SHOW" then
    ns.ahOpen = true
    ns.MoneyContext("ah", true)
    local sz = GetSubZoneText and GetSubZoneText() or ""
    local z = GetZoneText and GetZoneText() or ""
    ns.atNeutral = (sz == "Booty Bay" or sz == "Gadgetzan" or sz == "Everlook") or nil
    if ns.atNeutral then ns.Print("Blackwater auction house: deals are judged by resale on your faction house.") end
    C_Timer.After(1, ns.QueryOwned)
  elseif event == "COMMODITY_PRICE_UPDATED" then ns.OnPriceQuote(...)
  elseif event == "COMMODITY_PURCHASE_SUCCEEDED" then ns.OnPurchaseResult(true)
  elseif event == "COMMODITY_PURCHASE_FAILED" then ns.OnPurchaseResult(false)
  elseif event == "OWNED_AUCTIONS_UPDATED" then ns.OnOwnedUpdated()
  elseif event == "AUCTION_CANCELED" then C_Timer.After(0.5, ns.QueryOwned)
  elseif event == "AUCTION_HOUSE_CLOSED" then
    ns.ahOpen = false; ns.StopScan(); ns.CancelReplicate(); ns.buy = nil; ns.atNeutral = nil
    ns.MoneyContext("ah", false)
    if ns.SessionInfo() then ns.SessionInfo().lastMoney = GetMoney() end
  elseif event == "COMMODITY_SEARCH_RESULTS_UPDATED" then ns.OnCommodityResults(...)
  elseif event == "ITEM_SEARCH_RESULTS_UPDATED" then ns.OnItemResults(...)
  elseif event == "REPLICATE_ITEM_LIST_UPDATE" then ns.OnReplicateList()
  elseif event == "TRADE_SKILL_SHOW" then C_Timer.After(1, ns.SnapshotRecipes)
  elseif event == "GET_ITEM_INFO_RECEIVED" then ns.OnItemInfo(...)
  elseif event == "PLAYER_MONEY" then ns.OnMoneyTx(); ns.OnMoney(); ns.SnapshotChar("gold")
  elseif event == "BAG_UPDATE_DELAYED" then
    if not ns.bagTimer then
      ns.bagTimer = true
      C_Timer.After(5, function() ns.bagTimer = nil; ns.SnapshotChar("bags") end)
    end
  elseif event == "BANKFRAME_OPENED" then ns.SnapshotChar("bank")
  elseif event == "PLAYERBANKSLOTS_CHANGED" then          -- fires per slot: read the bank once it settles
    if not ns.bankTimer then
      ns.bankTimer = true
      C_Timer.After(2, function() ns.bankTimer = nil; ns.SnapshotChar("bank") end)
    end
  elseif event == "PLAYER_LOGOUT" then ns.loggingOut = true; ns.SnapshotChar("bags")
  elseif event == "BAG_UPDATE_COOLDOWN" then
    if ns.ModuleOn("cooldowns") and not ns.cdTimer then
      ns.cdTimer = true
      C_Timer.After(2, function() ns.cdTimer = nil; ns.CheckItemCooldowns() end)
    end
  elseif event == "CHAT_MSG_LOOT" then ns.OnLoot(...); ns.LedgerOnLoot(...)
  elseif event == "MAIL_INBOX_UPDATE" then                -- fires in bursts while mail loads
    if not ns.mailTimer then
      ns.mailTimer = true
      C_Timer.After(0.5, function() ns.mailTimer = nil; ns.ScanMail() end)
    end
  elseif event == "PLAYER_DEAD" then ns.OnDeath(false)
  elseif event == "ZONE_CHANGED_NEW_AREA" then ns.OnZone()
  elseif event == "SKILL_LINES_CHANGED" then ns.PlayerProfile()
  elseif event == "MERCHANT_SHOW" then ns.atMerchant = true; ns.MoneyContext("merchant", true)
  elseif event == "MERCHANT_CLOSED" then
    ns.atMerchant = false; ns.MoneyContext("merchant", false)
    if ns.SessionInfo() then ns.SessionInfo().lastMoney = GetMoney() end
  elseif event == "MAIL_SHOW" then ns.atMailbox = true; ns.MoneyContext("mailbox", true); ns.ScanMail()
  elseif event == "MAIL_CLOSED" then
    ns.atMailbox = false; ns.MoneyContext("mailbox", false)
    if ns.SessionInfo() then ns.SessionInfo().lastMoney = GetMoney() end
  elseif event == "TRADE_SHOW" then ns.MoneyContext("trade", true)
  elseif event == "TRADE_CLOSED" then ns.MoneyContext("trade", false)
  elseif event == "TAXIMAP_OPENED" then ns.MoneyContext("taxi", true)
  elseif event == "TAXIMAP_CLOSED" then ns.MoneyContext("taxi", false)
  elseif event == "TRAINER_SHOW" then ns.MoneyContext("trainer", true)
  elseif event == "TRAINER_CLOSED" then ns.MoneyContext("trainer", false)
  elseif event == "LOOT_OPENED" then ns.MoneyContext("loot", true)
  elseif event == "LOOT_CLOSED" then ns.MoneyContext("loot", false)
  elseif event == "CALENDAR_UPDATE_EVENT_LIST" then ns.ReadGameCalendar()
  elseif event == "QUEST_TURNED_IN" then ns.MoneyQuestReward(select(3, ...))
  end
end)
