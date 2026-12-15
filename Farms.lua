-- GoldOracle: farm logic (ranking, gold per hour, sessions blend). Data is in FarmsData.lua.
local _, ns = ...

ns.FarmByKey = {}
for _, f in ipairs(ns.Farms) do ns.FarmByKey[f.key] = f end

-- Which gathering skills and class you have.
function ns.PlayerProfile()
  local p = { class = nil, profs = {} }
  if UnitClass then local _, cls = UnitClass("player"); p.class = cls end
  local ok = pcall(function()
    if GetProfessions then
      local a, b, _, fish = GetProfessions()
      for _, i in ipairs({ a or 0, b or 0, fish or 0 }) do
        if i and i ~= 0 then
          local name, _, rank = GetProfessionInfo(i)
          if name then p.profs[name] = rank or 1 end
        end
      end
    end
  end)
  if (not ok or not next(p.profs)) and GetNumSkillLines then   -- Classic-style fallback
    pcall(function()
      for i = 1, GetNumSkillLines() do
        local name, header, _, rank = GetSkillLineInfo(i)
        if name and not header then p.profs[name] = rank end
      end
    end)
  end
  ns.profile = p
  return p
end

function ns.FarmFitsMe(f, p)
  p = p or ns.profile or ns.PlayerProfile()
  if f.classes and not (p.class and f.classes[p.class]) then return false end
  if f.prof and not p.profs[f.prof] then return false end
  return true
end

-- Value of one item to you: auction price after the 5% cut, else vendor price, else estimate.
function ns.ItemValue(id, useForecast)
  local cur = ns.CurrentPrice(id)
  if cur then
    if useForecast then
      local p = ns.Predict(id, 7)
      if p.target then cur = p.target end
    end
    return cur * 0.95, "ah"
  end
  local vendor = ns.db.vendor[id]
  local est = ns.FallbackPrice[id]
  if est then return est * 0.95, "est" end
  if vendor and vendor > 0 then return vendor, "vendor" end
  return 0, "none"
end

-- Yields combined with your measured sessions. After about 1 hour of your own
-- farming your numbers carry half the weight; after 5 hours, most of it.
local PRIOR_HOURS = 1
function ns.FarmModel(f, p)
  p = p or ns.profile or ns.PlayerProfile()
  local prior = {}
  for id, q in pairs(f.yields) do prior[id] = q end
  if f.bonus then
    for prof, extra in pairs(f.bonus) do
      if p.profs[prof] then for id, q in pairs(extra) do prior[id] = (prior[id] or 0) + q end end
    end
  end
  local m = ns.db.farmStats[f.key]
  local hrs = m and m.hours or 0
  local w = hrs / (hrs + PRIOR_HOURS)
  local yields = {}
  for id, q in pairs(prior) do yields[id] = q * (1 - w) end
  if m and hrs > 0 then
    for id, n in pairs(m.items) do yields[id] = (yields[id] or 0) + (n / hrs) * w end
  end
  local raw = f.raw * (1 - w) + ((m and hrs > 0) and (m.money / hrs) * w or 0)
  -- Deaths per hour: measured, or a prior from the zone's PvP risk.
  local priorDeaths = ({ 0, 0.4, 1.2 })[f.risk or 1]
  local dph = priorDeaths * (1 - w) + ((m and hrs > 0) and (m.deaths / hrs) * w or 0)
  return { yields = yields, raw = raw, deathsPerHour = dph, measuredHours = hrs }
end

local DEATH_MINUTES = 4   -- corpse run, rebuffing and repairs per death
function ns.FarmValue(f, p)
  local model = ns.FarmModel(f, p)
  local items, itemsFc, fromAH, total = 0, 0, 0, 0
  local parts = {}
  for id, q in pairs(model.yields) do
    if q > 0.01 then
      local v, src = ns.ItemValue(id)
      local vf = ns.ItemValue(id, true)
      -- If the market sells only a little of this, you can't turn all of it into gold quickly.
      local liq = ns.Liquidity and ns.Liquidity(id, q)
      local mult = liq and (0.5 + 0.5 * liq) or 1
      items = items + q * v * mult
      itemsFc = itemsFc + q * vf * mult
      total = total + 1
      if src == "ah" then fromAH = fromAH + 1 end
      parts[#parts + 1] = { id = id, name = ns.ItemName(id) or ("item " .. id), qty = q, value = q * v * mult, src = src, liq = liq }
    end
  end
  table.sort(parts, function(a, b) return a.value > b.value end)
  local uptime = math.max(0.3, 1 - model.deathsPerHour * DEATH_MINUTES / 60)
  local gross = model.raw + items
  return {
    farm = f, gross = gross, perHour = gross * uptime,
    forecast = (model.raw + itemsFc) * uptime,
    raw = model.raw, items = items, deathsPerHour = model.deathsPerHour, uptime = uptime,
    measuredHours = model.measuredHours, parts = parts,
    priced = total == 0 and 1 or fromAH / total,
  }
end

-- All farms ranked by risk-adjusted gold per hour.
function ns.RankFarms(onlyMine)
  local p = ns.PlayerProfile()
  local out = {}
  for _, f in ipairs(ns.Farms) do
    if not onlyMine or ns.FarmFitsMe(f, p) then out[#out + 1] = ns.FarmValue(f, p) end
  end
  table.sort(out, function(a, b) return a.perHour > b.perHour end)
  return out
end

-- Items worth price-checking: every drop of the farms you can do.
function ns.FarmItemIDs()
  local p = ns.PlayerProfile()
  local ids = {}
  for _, f in ipairs(ns.Farms) do
    if ns.FarmFitsMe(f, p) then
      for id in pairs(ns.FarmModel(f, p).yields) do ids[id] = true end
    end
  end
  return ids
end
