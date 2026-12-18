-- GoldOracle: gold planner. Turns a goal (an amount, an item, or a weekly raid kit)
-- into a plan: what you already have, what to sell, which deals to take, and which
-- farms to run for how long each day, with an expected finish date.
local _, ns = ...

local floor, min, max, ceil = math.floor, math.min, math.max, math.ceil
local DAY, G = 86400, 10000
local RISK_NAMES = { "instances and quiet spots only", "no high-risk zones", "any zone" }

-- Characters: gold, bags and bank -----------------------------------------------------
local function charKey()
  local n = UnitName and UnitName("player") or "?"
  return n
end

local function bankBagIDs()
  local ids = { -1 }
  for i = 5, 12 do ids[#ids + 1] = i end
  if Enum and Enum.BagIndex then
    for k, v in pairs(Enum.BagIndex) do
      if type(k) == "string" and k:find("CharacterBankTab") then ids[#ids + 1] = v end
    end
  end
  return ids
end

local function readBags(bagIDs)
  local out = {}
  if not C_Container then return out end
  for _, bag in ipairs(bagIDs) do
    local ok, slots = pcall(C_Container.GetContainerNumSlots, bag)
    if ok and slots then
      for slot = 1, slots do
        local ok2, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
        if ok2 and info and info.itemID and not info.isBound then
          out[info.itemID] = (out[info.itemID] or 0) + (info.stackCount or 1)
        end
      end
    end
  end
  return out
end

function ns.SnapshotChar(what)
  local db = ns.db
  local c = db.chars[charKey()] or { gold = 0, bags = {}, bank = {} }
  db.chars[charKey()] = c
  -- the game can report 0 gold while logging out: keep the last real amount then
  local g = GetMoney and GetMoney()
  if g and not (ns.loggingOut and g == 0) then c.gold = g end
  c.t = ns.Now()
  if UnitClass then local _, cls = UnitClass("player"); c.class = cls or c.class end
  if what == "bags" or what == "all" then c.bags = readBags({ 0, 1, 2, 3, 4 }) end
  if what == "bank" then c.bank = readBags(bankBagIDs()) end
end

-- How many of an item this character has in bags and bank (from the last snapshot).
function ns.CountOwned(id)
  local c = ns.db.chars[charKey()]
  if not c then return nil end
  return ((c.bags or {})[id] or 0) + ((c.bank or {})[id] or 0)
end
ns.CharKey = charKey

-- What you own, valued as if sold (after the auction cut).
function ns.Assets()
  local a = { gold = 0, items = 0, chars = {}, top = {}, byChar = {} }
  local byItem = {}
  for name, c in pairs(ns.db.chars) do
    a.gold = a.gold + (c.gold or 0)
    a.chars[#a.chars + 1] = { name = name, gold = c.gold or 0 }
    for _, src in ipairs({ c.bags or {}, c.bank or {} }) do
      for id, n in pairs(src) do byItem[id] = (byItem[id] or 0) + n end
    end
  end
  local eachOf = {}
  for id, n in pairs(byItem) do
    local each, how = ns.ItemValue(id)
    local vendor = ns.VendorPrice and ns.VendorPrice(id)
    if vendor and vendor > each then each, how = vendor, "vendor" end
    eachOf[id] = each
    if each > 0 then
      -- goals of type "item" or "kit" may want to keep some of these; counted anyway
      a.items = a.items + each * n
      a.top[#a.top + 1] = { id = id, n = n, value = each * n, how = how }
    end
  end
  table.sort(a.top, function(x, y) return x.value > y.value end)
  -- each character on its own: gold plus its own bags and bank
  for name, c in pairs(ns.db.chars) do
    local items = 0
    for _, src in ipairs({ c.bags or {}, c.bank or {} }) do
      for id, n in pairs(src) do items = items + (eachOf[id] or 0) * n end
    end
    a.byChar[name] = { gold = c.gold or 0, items = items, class = c.class }
  end
  if not ns.db.goal or ns.db.goal.countItems ~= false then a.total = a.gold + a.items else a.total = a.gold end
  return a
end

-- Goals ----------------------------------------------------------------------------
-- kit text: "Flask of the Titans x2, Major Healing Potion x5" (names or item IDs)
function ns.ParseKit(text)
  local kit = {}
  ns.BuildNameIndex()
  for part in string.gmatch(text or "", "[^,;\n]+") do
    local name, n = part:match("^%s*(.-)%s*[xX]%s*(%d+)%s*$")
    name = name or part:match("^%s*(.-)%s*$")
    n = tonumber(n) or 1
    local id = tonumber(name:match("item:(%d+)") or name:match("^(%d+)$"))
    if not id and ns.nameByLower then
      local e = ns.nameByLower[string.lower(name:gsub("^%[", ""):gsub("%]$", ""))]
      id = e and e.id
    end
    if id then kit[#kit + 1] = { id = id, n = n } end
  end
  return kit
end

local function unitPrice(id, useForecast)
  local p = ns.CurrentPrice(id) or (ns.RefValue and ns.RefValue(id)) or ns.FallbackPrice[id]
  if useForecast and p then
    local f = ns.Predict(id, 7)
    if f.target then p = f.target end
  end
  local cap = ns.Ceiling(id)
  if p and cap then p = min(p, ns.db.opts.bartering and floor(cap * 0.9) or cap) end
  return p
end

-- Gold the goal needs. For a kit: per week.
function ns.GoalCost(goal)
  if goal.kind == "gold" then return goal.amount, nil end
  if goal.kind == "item" then
    local p = unitPrice(goal.id)
    return p and floor(p * goal.qty * 1.03) or nil, p   -- 3% slack for price moving while you farm
  end
  if goal.kind == "kit" then
    local week, lines = 0, {}
    for _, k in ipairs(goal.kit or {}) do
      local p = unitPrice(k.id, true)
      local cost = (p or 0) * k.n * (goal.nights or 1)
      week = week + cost
      lines[#lines + 1] = { id = k.id, n = k.n * (goal.nights or 1), unit = p, cost = cost, missing = not p }
    end
    return floor(week), lines
  end
end

-- Income sources -------------------------------------------------------------------
-- How many hours a day a farm can run before its main drop floods the market.
local function farmCapHours(v, hoursPerDay)
  local cap = hoursPerDay
  for _, p in ipairs(v.parts) do
    if p.value > v.items * 0.3 then          -- a main drop of this farm
      local mi = ns.MarketInfo and ns.MarketInfo(p.id)
      if mi and mi.perDay and not mi.partial and p.qty > 0 then
        cap = min(cap, max(0.5, mi.perDay * 0.25 / p.qty))
      end
    end
  end
  return cap
end

function ns.TradingPerDay()
  if not ns.LedgerReport then return 0 end
  local r = ns.LedgerReport(14)
  local st = r.byStrat.flipped
  if not st then return 0 end
  return max(0, (st.net - st.cost) / 14)
end

-- Build the plan ---------------------------------------------------------------------
function ns.MakePlan(goal)
  goal = goal or ns.db.goal
  if not goal then return nil end
  local plan = { goal = goal, steps = {}, schedule = {} }
  local assets = ns.Assets()
  plan.assets = assets
  local cost, extra = ns.GoalCost(goal)
  plan.cost, plan.extra = cost, extra
  if not cost then plan.error = "No price for that item yet. Search it on the auction house once."; return plan end

  local useForecast = (goal.days or 7) > 3
  local have = (goal.kind == "kit") and 0 or assets.total
  plan.have = have
  plan.need = max(0, cost - have)

  -- One-off: current deals (vendor snipes are near-certain; resale snipes counted at half)
  local deals = 0
  for _, d in ipairs(ns.deals or {}) do deals = deals + (d.kind == "vendor" and d.profit or d.profit * 0.5) end
  plan.deals = deals

  -- Farms within your risk limit, with daily hour caps from market depth
  local p = ns.PlayerProfile()
  local options = {}
  for _, f in ipairs(ns.Farms) do
    if ns.FarmFitsMe(f, p) and (f.risk or 1) <= (goal.maxRisk or 3) then
      local v = ns.FarmValue(f, p)
      local gph = useForecast and v.forecast or v.perHour
      if gph > 0 then options[#options + 1] = { v = v, gph = gph, cap = farmCapHours(v, goal.hours) } end
    end
  end
  table.sort(options, function(a, b) return a.gph > b.gph end)

  -- Fill the daily hours: best farm first, up to its cap, then the next one.
  local left, perDay = goal.hours, 0
  for _, o in ipairs(options) do
    if left <= 0.01 then break end
    local h = min(left, o.cap)
    plan.schedule[#plan.schedule + 1] = { farm = o.v.farm, hours = h, gph = o.gph, value = o.v }
    perDay = perDay + h * o.gph
    left = left - h
  end
  plan.unusedHours = left > 0.01 and left or 0
  plan.trading = ns.TradingPerDay()
  plan.perDay = perDay + plan.trading
  plan.options = options

  if goal.kind == "kit" then
    plan.farmHoursPerWeek = (perDay > 0) and cost / (perDay / goal.hours) or nil
    return plan
  end

  local remaining = max(0, plan.need - deals)
  plan.days = (plan.perDay > 0) and (remaining / plan.perDay) or nil
  if remaining == 0 then plan.days = 0 end
  if plan.days then plan.eta = ns.Now() + ceil(plan.days * 10) / 10 * DAY end
  if goal.deadline and plan.days then
    local daysLeft = (goal.deadline - ns.Now()) / DAY
    plan.daysLeft = daysLeft
    plan.onTrack = plan.days <= daysLeft
    if not plan.onTrack and daysLeft > 0 and goal.hours > 0 then
      -- what would it take: hours per day at the current mix's average rate
      local avg = perDay / goal.hours
      plan.hoursNeeded = avg > 0 and remaining / daysLeft / avg or nil
    end
  end

  -- Item goals: buy now or wait?
  if goal.kind == "item" then
    local f = ns.Predict(goal.id, 7)
    plan.itemForecast = f
  end
  return plan
end

-- Plan as text -----------------------------------------------------------------------
local function goalTitle(goal)
  if goal.kind == "gold" then return "Reach " .. ns.Money(goal.amount) end
  if goal.kind == "item" then return string.format("Buy %d x %s", goal.qty, ns.ItemName(goal.id) or goal.id) end
  return string.format("Weekly raid kit (%d raid night%s)", goal.nights or 1, (goal.nights or 1) > 1 and "s" or "")
end

function ns.PlanLines(plan)
  local out = {}
  local goal = plan.goal
  out[#out + 1] = "|cffffc84d" .. goalTitle(goal) .. "|r"
  out[#out + 1] = string.format("|cff9aa0ac%.1f h/day, %s%s|r", goal.hours, RISK_NAMES[goal.maxRisk or 3],
    goal.deadline and (", by " .. date("%a %d %b", goal.deadline)) or "")
  if plan.error then out[#out + 1] = plan.error; return out end

  if goal.kind == "kit" then
    out[#out + 1] = string.format("Kit costs about |cffffffff%s|r a week at next week's forecast prices:", ns.Money(plan.cost))
    for _, l in ipairs(plan.extra or {}) do
      if l.missing then
        out[#out + 1] = string.format("   %d x %s: |cffffa64dno price yet, search it on the auction house once|r", l.n, ns.ItemName(l.id) or l.id)
      else
        out[#out + 1] = string.format("   %d x %s at %s = %s", l.n, ns.ItemName(l.id) or l.id, ns.Money(l.unit), ns.Money(l.cost))
      end
    end
    if plan.farmHoursPerWeek then
      out[#out + 1] = string.format("That is about |cffffffff%.1f hours|r of farming a week with the schedule below.", plan.farmHoursPerWeek)
    end
  else
    local pct = plan.cost > 0 and min(1, plan.have / plan.cost) or 1
    out[#out + 1] = string.format("Need %s. You have %s (%.0f%%): gold %s + items %s across %d character(s).",
      ns.Money(plan.cost), ns.Money(plan.have), pct * 100, ns.Money(plan.assets.gold),
      ns.Money(plan.assets.items), #plan.assets.chars)
    if plan.need == 0 then out[#out + 1] = "|cff66e07aYou can afford it now.|r" end
  end

  if plan.itemForecast then
    local f = plan.itemForecast
    if f.label == "FALLING" then
      out[#out + 1] = string.format("|cff66e07aTip: price forecast %+.0f%% this week. Waiting may save %s.|r", f.pct * 100,
        ns.Money(-f.pct * plan.cost))
    elseif f.label == "RISING" then
      out[#out + 1] = string.format("|cffffa64dTip: price forecast %+.0f%%. Buy as soon as you can.|r", f.pct * 100)
    end
  end

  if goal.kind ~= "kit" and plan.need > 0 then
    out[#out + 1] = " "
    out[#out + 1] = "|cffffc84dStep 1: sell what you don't need|r"
    local shown = 0
    for _, t in ipairs(plan.assets.top) do
      if shown >= 5 then break end
      local keep = goal.kind == "item" and t.id == goal.id
      if not keep then
        out[#out + 1] = string.format("   %d x %s: %s (%s)", t.n, ns.ItemName(t.id) or t.id, ns.Money(t.value),
          t.how == "vendor" and "vendor" or "auction house")
        shown = shown + 1
      end
    end
    if shown == 0 then out[#out + 1] = "   Nothing big to sell. Visit your bank once so it gets counted." end
    if plan.deals > 0 then
      out[#out + 1] = " "
      out[#out + 1] = string.format("|cffffc84dStep 2: take today's deals|r  about %s profit (/go operations)", ns.Money(plan.deals))
    end
  end

  out[#out + 1] = " "
  out[#out + 1] = "|cffffc84dDaily schedule|r"
  if #plan.schedule == 0 then
    out[#out + 1] = "   No farms fit your class, skills and risk limit. Try allowing more risk."
  end
  for _, s in ipairs(plan.schedule) do
    out[#out + 1] = string.format("   %.1f h  %s (%s): ~%s/h, PvP risk %s", s.hours, s.farm.name, s.farm.zone,
      ns.Money(s.gph), ({ "low", "some", "high" })[s.farm.risk or 1])
  end
  if plan.unusedHours > 0 and #plan.schedule > 0 then
    out[#out + 1] = string.format("   |cff9aa0ac%.1f h left over: the markets for these farms can't take more. Use it for snipes and selling.|r", plan.unusedHours)
  end
  if plan.trading > 0 then
    out[#out + 1] = string.format("   + flipping: ~%s/day (your last 14 days)", ns.Money(plan.trading))
  end
  out[#out + 1] = string.format("   = about |cffffffff%s per day|r", ns.Money(plan.perDay))

  if goal.kind ~= "kit" and plan.need > 0 then
    out[#out + 1] = " "
    if plan.days then
      local eta = string.format("about %.1f days (%s)", plan.days, date("%a %d %b", plan.eta))
      if plan.onTrack == true then
        out[#out + 1] = "|cff66e07aOn track:|r done in " .. eta .. "."
      elseif plan.onTrack == false then
        out[#out + 1] = "|cffff6b6bBehind:|r at this pace it takes " .. eta .. "."
        if plan.hoursNeeded then
          out[#out + 1] = string.format("   To make the deadline: about %.1f h/day.", plan.hoursNeeded)
        end
        if (goal.maxRisk or 3) < 3 then out[#out + 1] = "   Or allow riskier zones in the setup: they often pay more." end
      else
        out[#out + 1] = "Done in " .. eta .. "."
      end
    else
      out[#out + 1] = "Can't estimate yet: no farm income. Scan prices or allow more zones."
    end
  end
  out[#out + 1] = " "
  out[#out + 1] = "|cff7d8290Re-plans itself as prices, your sessions and your gold change. Gold is counted for characters you have logged in on.|r"
  return out
end

-- Progress line for chat / the main window.
function ns.GoalProgressLine()
  local goal = ns.db.goal
  if not goal or goal.kind == "kit" then return nil end
  local plan = ns.MakePlan(goal)
  if not plan or not plan.cost or plan.cost == 0 then return nil end
  local pct = min(1, plan.have / plan.cost)
  local eta = plan.days and plan.days > 0 and string.format(", ~%.1f days to go", plan.days) or ""
  return string.format("%s: %.0f%% (%s of %s)%s", goalTitle(goal), pct * 100, ns.Money(plan.have), ns.Money(plan.cost), eta)
end
