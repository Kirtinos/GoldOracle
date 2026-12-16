-- GoldOracle: farming sessions. Counts coin, looted items and deaths while you farm,
-- and folds the results into that farm's numbers so the ranking learns from you.
local _, ns = ...

local MIN_SESSION = 10 * 60   -- shorter sessions are discarded as too noisy
local session                 -- the running session, also kept in the DB across /reload

local function prefixOf(fmt)
  return fmt and fmt:match("^(.-)%%s") or nil
end

function ns.FarmStart(key)
  local f = ns.FarmByKey[key]
  if not f then ns.Print("Unknown farm. Open /go farms and pick one."); return end
  if session then ns.FarmStop() end
  session = { key = key, start = ns.Now(), money = 0, items = {}, deaths = 0, lastMoney = GetMoney() }
  ns.db.activeSession = session
  ns.Print(string.format("Farming session started: %s (%s). /go farm stop when done.", f.name, f.zone))
  if ns.RefreshFarmUI then ns.RefreshFarmUI() end
end

function ns.FarmStop()
  if not session then ns.Print("No farming session is running."); return end
  local dur = ns.Now() - session.start
  local f = ns.FarmByKey[session.key]
  if dur < MIN_SESSION then
    ns.Print(string.format("Session was under %d minutes, so it was not counted.", MIN_SESSION / 60))
  else
    local hrs = dur / 3600
    local st = ns.db.farmStats[session.key] or { hours = 0, money = 0, items = {}, deaths = 0, sessions = 0 }
    st.hours = st.hours + hrs
    st.money = st.money + session.money
    st.deaths = st.deaths + session.deaths
    st.sessions = st.sessions + 1
    for id, n in pairs(session.items) do st.items[id] = (st.items[id] or 0) + n end
    ns.db.farmStats[session.key] = st

    local value = session.money
    for id, n in pairs(session.items) do value = value + n * (ns.ItemValue(id)) end
    ns.Print(string.format("%s: %.1f h, %s coin, items worth %s, %d deaths. That is %s per hour.",
      f and f.name or session.key, hrs, ns.Money(session.money), ns.Money(value - session.money),
      session.deaths, ns.Money(value / hrs)))
  end
  session = nil
  ns.db.activeSession = nil
  if ns.RefreshFarmUI then ns.RefreshFarmUI() end
end

function ns.ResumeSession()
  -- Farming sessions were removed in 0.18 (with the Farms tab): drop one left running.
  if ns.db.activeSession then ns.db.activeSession = nil end
  if false then
    session = ns.db.activeSession
    session.lastMoney = GetMoney()
    ns.Print("Resumed farming session: " .. (ns.FarmByKey[session.key] and ns.FarmByKey[session.key].name or session.key))
  end
end

function ns.SessionInfo() return session end

-- Coin: count only increases (looting). Spending or vendoring does not count against it.
function ns.OnMoney()
  if not session then return end
  local now = GetMoney()
  local diff = now - (session.lastMoney or now)
  if diff > 0 and not ns.atMerchant and not ns.ahOpen and not ns.atMailbox then
    session.money = session.money + diff
  end
  session.lastMoney = now
end

-- Loot: "You receive loot: [item]x3." and gathering pushes.
function ns.OnLoot(msg)
  if not session or type(msg) ~= "string" then return end
  local ok = pcall(function()
    local p1 = prefixOf(LOOT_ITEM_SELF) or "You receive loot: "
    local p2 = prefixOf(LOOT_ITEM_PUSHED_SELF) or "You receive item: "
    if msg:sub(1, #p1) ~= p1 and msg:sub(1, #p2) ~= p2 then return end
    local id = tonumber(msg:match("item:(%d+)"))
    if not id then return end
    local n = tonumber(msg:match("x(%d+)%.?%s*$")) or 1
    session.items[id] = (session.items[id] or 0) + n
    local name = msg:match("%[(.-)%]")
    if name and not ns.ItemName(id) then ns.db.names[id] = name end
  end)
  return ok
end

function ns.OnDeath(manual)
  if not session then
    if manual then ns.Print("No session running. Start one with /go farms.") end
    return
  end
  local now = ns.Now()
  if manual and session.lastDeath and now - session.lastDeath < 300 then
    -- the death was already counted by PLAYER_DEAD; just mark it as a gank
    session.ganks = (session.ganks or 0) + 1
  else
    session.deaths = session.deaths + 1
    if manual then session.ganks = (session.ganks or 0) + 1 end
  end
  session.lastDeath = now
  if manual then ns.Print("Gank logged. Deaths this session: " .. session.deaths) end
end

-- Hint when you arrive in a zone with farms for you.
local lastZoneHint
function ns.OnZone()
  do return end   -- zone farm hints went with the Farms tab (0.18)
  local zone = GetRealZoneText and GetRealZoneText()
  if not zone or zone == lastZoneHint or session then return end
  lastZoneHint = zone
  local p = ns.PlayerProfile()
  local best
  for _, f in ipairs(ns.Farms) do
    if f.zone == zone and ns.FarmFitsMe(f, p) then
      local v = ns.FarmValue(f, p)
      if not best or v.perHour > best.perHour then best = v end
    end
  end
  if best and ns.db.opts.zoneHints then
    ns.Print(string.format("%s farm here: %s, about %s/h. /go farm start %s",
      zone, best.farm.name, ns.Money(best.perHour), best.farm.key))
  end
end
