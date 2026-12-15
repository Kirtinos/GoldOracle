-- GoldOracle: price alerts. Checked whenever a price comes in (your scans and
-- searches, and the market data at login). Sound + chat + on-screen message.
local _, ns = ...

local REFIRE = 30 * 60   -- the same alert fires at most every 30 minutes

-- "11g", "11g50s", "50s", "11.5" (gold), "11 50" -> copper
function ns.ParseMoney(s)
  if not s then return nil end
  s = s:lower():gsub("%s+", "")
  local g = tonumber(s:match("([%d%.]+)g")) or 0
  local sv = tonumber(s:match("(%d+)s")) or 0
  local c = tonumber(s:match("(%d+)c")) or 0
  if g == 0 and sv == 0 and c == 0 then
    local plain = tonumber(s)
    if plain then return math.floor(plain * 10000) end
    return nil
  end
  return math.floor(g * 10000 + sv * 100 + c)
end

function ns.AddAlert(id, op, price)
  table.insert(ns.db.alerts, { id = id, op = op, price = price, fired = 0 })
  ns.Print(string.format("Alert set: %s %s %s", ns.ItemName(id) or id, op == "<" and "under" or "over", ns.Money(price)))
  local cur = ns.CurrentPrice(id)
  if cur then ns.CheckAlerts(id, cur) end
  if ns.RefreshToolsUI then ns.RefreshToolsUI() end
end

function ns.RemoveAlert(i)
  local a = table.remove(ns.db.alerts, i)
  if a then ns.Print("Alert removed: " .. (ns.ItemName(a.id) or a.id)) end
  if ns.RefreshToolsUI then ns.RefreshToolsUI() end
end

local function fire(a, price, where)
  a.fired = ns.Now()
  local msg = string.format("%s is %s (alert %s %s)%s", ns.ItemName(a.id) or a.id, ns.Money(price),
    a.op == "<" and "under" or "over", ns.Money(a.price), where and (" - " .. where) or "")
  if PlaySound then pcall(PlaySound, (SOUNDKIT and SOUNDKIT.RAID_WARNING) or 8959) end
  ns.Alert(msg)
end

function ns.CheckAlerts(id, price, where)
  if not ns.ModuleOn("alerts") or not ns.db.alerts[1] then return end
  for _, a in ipairs(ns.db.alerts) do
    if a.id == id and ns.Now() - (a.fired or 0) > REFIRE then
      if (a.op == "<" and price < a.price) or (a.op == ">" and price > a.price) then fire(a, price, where) end
    end
  end
end

-- At login: check the market data's prices.
function ns.CheckAlertsMarket()
  if not ns.ModuleOn("alerts") or not ns.market or not ns.market.items then return end
  for _, a in ipairs(ns.db.alerts) do
    local e = ns.market.items[a.id]
    if e and e.f and e.f.min and (e.f.qty or 0) > 0 then ns.CheckAlerts(a.id, e.f.min, "market data") end
  end
end

-- /go alert <item> < 11g   |   /go alert <item> > 2g   |   /go alert list   |   /go alert remove 2
function ns.AlertCommand(rest)
  if not ns.ModuleOn("alerts") then ns.Print("Price alerts are off. Turn them on: /go module alerts on"); return end
  if rest == "" or rest == "list" then
    if #ns.db.alerts == 0 then ns.Print("No alerts. Example: /go alert Black Lotus < 11g") end
    for i, a in ipairs(ns.db.alerts) do
      ns.Print(string.format("%d. %s %s %s", i, ns.ItemName(a.id) or a.id, a.op == "<" and "under" or "over", ns.Money(a.price)))
    end
    return
  end
  local n = rest:match("^remove%s+(%d+)$")
  if n then ns.RemoveAlert(tonumber(n)); return end
  local item, op, price = rest:match("^(.-)%s*([<>])%s*(.+)$")
  local id = item and ns.ItemFromArg and ns.ItemFromArg(item)
  local copper = ns.ParseMoney(price)
  if not id or not copper then
    ns.Print("Usage: /go alert <item> < 11g  or  /go alert <item> > 2g50s  (shift-click the item)")
    return
  end
  ns.AddAlert(id, op, copper)
end
