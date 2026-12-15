-- GoldOracle: farming spots.
-- Yields are STARTING ESTIMATES per hour of focused farming. Two things replace them:
--  * auction prices from your scans (value of every item, updated each scan)
--  * your own farming sessions (/go farm start): measured drops, coin and deaths
--    gradually take over from these guesses.
-- Forever notes: outdoor mobs hit 20% harder and dungeon mobs 10% harder since
-- Dec 1; solo mage mass-kiting was nerfed; the SM chest and Blackmaw Hold farms
-- were hotfixed and are left out.
local _, ns = ...

local G, S = 10000, 100

-- Rough December 2026 prices (copper), used only until you scan the auction house.
ns.FallbackPrice = {
  [13468] = 12 * G, [8846] = 70 * S, [13463] = 60 * S, [13466] = 70 * S, [13465] = 90 * S,
  [13464] = 40 * S, [13467] = 60 * S, [8838] = 25 * S, [8836] = 30 * S, [4625] = 15 * S,
  [8845] = 40 * S, [10620] = 15 * S, [12363] = 20 * G, [12799] = 1 * G, [12364] = 3 * G,
  [12800] = 2 * G, [12361] = 1 * G, [7910] = 80 * S, [3858] = 25 * S, [7911] = 60 * S,
  [11370] = 1 * G, [8170] = 20 * S, [15417] = 69 * S, [8167] = 30 * S, [4304] = 15 * S,
  [14047] = 7 * S, [14256] = 150 * S, [4338] = 5 * S, [12808] = 50 * S, [12811] = 1 * G,
  [7068] = 150 * S, [7077] = 2 * G, [7078] = 3 * G, [13422] = 40 * S, [13759] = 15 * S,
  [13760] = 15 * S, [12803] = 1 * G, [7076] = 1 * G, [14344] = 2 * G, [16204] = 60 * S,
  [12360] = 34 * G, [12359] = 19 * S, [14342] = 36 * G, [15407] = 31 * G,
  [13444] = 147 * S, [13446] = 1 * G, [13510] = 34 * G, [13512] = 33 * G, [13511] = 30 * G, [13452] = 2 * G,
}

-- Extra item names for items not in Items.lua (so the UI can show them).
local EXTRA = {
  [4625] = "Firebloom", [8845] = "Ghost Mushroom", [12799] = "Large Opal", [12364] = "Huge Emerald",
  [12800] = "Azerothian Diamond", [12361] = "Blue Sapphire", [7910] = "Star Ruby", [3858] = "Mithril Ore",
  [7911] = "Truesilver Ore", [11370] = "Dark Iron Ore", [8167] = "Turtle Scale", [4304] = "Thick Leather",
  [4338] = "Mageweave Cloth", [12808] = "Essence of Undeath", [13422] = "Stonescale Eel",
  [13759] = "Raw Nightfin Snapper", [13760] = "Raw Sunscale Salmon", [12803] = "Living Essence",
  [7076] = "Essence of Earth",
}
for id, name in pairs(EXTRA) do if not ns.Items[id] then ns.Items[id] = { name = name, cat = "other" } end end

-- risk: world PvP danger on the PvP ruleset. 1 = instance or quiet, 2 = some, 3 = contested.
-- prof: gathering skill required. classes: nil = any class.
-- bonus: extra yields if you also have that profession.
ns.Farms = {
  -- Herbalism -----------------------------------------------------------------------
  { key = "herb_felwood", name = "Felwood herb loop", zone = "Felwood", level = 55, risk = 3, prof = "Herbalism",
    raw = 3 * G, yields = { [8846] = 20, [13463] = 12, [13466] = 10, [13464] = 6, [13465] = 4, [13468] = 0.4 } },
  { key = "herb_epl", name = "Plaguebloom loop", zone = "Eastern Plaguelands", level = 55, risk = 3, prof = "Herbalism",
    raw = 3 * G, yields = { [13466] = 22, [13463] = 10, [13465] = 6, [8836] = 8, [13468] = 0.5 } },
  { key = "herb_winterspring", name = "Icecap loop", zone = "Winterspring", level = 55, risk = 2, prof = "Herbalism",
    raw = 2 * G, yields = { [13467] = 22, [13465] = 6, [13463] = 4, [13468] = 0.5 } },
  { key = "herb_ungoro", name = "Un'Goro herb loop", zone = "Un'Goro Crater", level = 50, risk = 2, prof = "Herbalism",
    raw = 2 * G, yields = { [13463] = 14, [13464] = 12, [13465] = 4, [13468] = 0.3 } },
  { key = "herb_bs", name = "Black Lotus and Silversage loop", zone = "Burning Steppes", level = 52, risk = 3, prof = "Herbalism",
    raw = 2 * G, yields = { [8838] = 10, [13465] = 8, [13464] = 6, [13468] = 0.6 } },
  { key = "herb_searing", name = "Firebloom loop", zone = "Searing Gorge", level = 45, risk = 2, prof = "Herbalism",
    raw = 2 * G, yields = { [4625] = 20, [8838] = 6, [8845] = 2 } },

  -- Mining ----------------------------------------------------------------------------
  { key = "mine_winterspring", name = "Thorium loop", zone = "Winterspring", level = 55, risk = 2, prof = "Mining",
    raw = 2 * G, yields = { [10620] = 50, [12363] = 1.5, [12799] = 1, [12364] = 0.4, [12800] = 0.6, [12361] = 1 } },
  { key = "mine_ungoro", name = "Thorium loop", zone = "Un'Goro Crater", level = 50, risk = 2, prof = "Mining",
    raw = 2 * G, yields = { [10620] = 55, [12363] = 1.5, [12799] = 1, [12364] = 0.4, [12800] = 0.7, [12361] = 1 } },
  { key = "mine_silithus", name = "Thorium loop", zone = "Silithus", level = 55, risk = 3, prof = "Mining",
    raw = 2 * G, yields = { [10620] = 45, [12363] = 1.2, [12799] = 0.8, [12800] = 0.6 } },
  { key = "mine_tanaris", name = "Mithril and Truesilver loop", zone = "Tanaris", level = 45, risk = 2, prof = "Mining",
    raw = 2 * G, yields = { [3858] = 40, [7911] = 8, [7910] = 1.5 } },

  -- Skinning --------------------------------------------------------------------------
  { key = "skin_devilsaur", name = "Devilsaurs", zone = "Un'Goro Crater", level = 55, risk = 3, prof = "Skinning",
    raw = 4 * G, yields = { [15417] = 10, [8170] = 30 } },
  { key = "skin_winterspring", name = "Bears and sabers", zone = "Winterspring", level = 55, risk = 2, prof = "Skinning",
    raw = 5 * G, yields = { [8170] = 70 } },
  { key = "skin_surfgliders", name = "Surf Gliders", zone = "Tanaris", level = 48, risk = 1, prof = "Skinning",
    raw = 6 * G, yields = { [8167] = 30, [4304] = 20 },
    note = "Near Steamwheedle goblins: reported as one of the safer spots on PvP." },

  -- Fishing ---------------------------------------------------------------------------
  { key = "fish_eels", name = "Stonescale Eel pools", zone = "Feralas", level = 45, risk = 1, prof = "Fishing",
    raw = 0, yields = { [13422] = 40 }, note = "Eels make Stonescale Oil for Flask of the Titans." },
  { key = "fish_nightfin", name = "Nightfin and Sunscale", zone = "Winterspring", level = 50, risk = 1, prof = "Fishing",
    raw = 0, yields = { [13759] = 35, [13760] = 30 } },

  -- Any class -------------------------------------------------------------------------
  { key = "cloth_jadefire", name = "Jadefire satyrs (Felcloth)", zone = "Felwood", level = 55, risk = 3,
    raw = 10 * G, yields = { [14256] = 20, [14047] = 60 } },
  { key = "cloth_azshara", name = "Azshara satyrs (Felcloth)", zone = "Azshara", level = 50, risk = 2,
    raw = 9 * G, yields = { [14256] = 12, [14047] = 70 } },
  { key = "fire_elementals", name = "Fire elementals", zone = "Burning Steppes", level = 52, risk = 3,
    raw = 4 * G, yields = { [7068] = 25, [7077] = 4, [7078] = 3 },
    note = "Fire-resistance demand for raids has pushed fire materials up sharply." },
  { key = "earth_ungoro", name = "Un'Goro elementals", zone = "Un'Goro Crater", level = 52, risk = 2,
    raw = 4 * G, yields = { [12803] = 4, [7076] = 3 } },

  -- Class farms -----------------------------------------------------------------------
  { key = "mage_lashers", name = "Whip Lasher pulls", zone = "Dire Maul", level = 58, risk = 1, classes = { MAGE = true },
    raw = 8 * G, yields = {}, bonus = { Herbalism = { [13463] = 8, [13465] = 6, [13464] = 8, [8846] = 6 } },
    note = "Pull packs of about 8 and AoE them. No whole-dungeon kiting on Forever." },
  { key = "mage_furbolgs", name = "Winterfall furbolg small pulls", zone = "Winterspring", level = 55, risk = 2, classes = { MAGE = true, PRIEST = true },
    raw = 12 * G, yields = { [14047] = 60 } },
  { key = "mage_zf", name = "Zul'Farrak with a tank", zone = "Zul'Farrak", level = 50, risk = 1, classes = { MAGE = true },
    raw = 25 * G, yields = { [4338] = 30 }, note = "Group farm: needs a tank. Split the gold." },
  { key = "rogue_brd", name = "BRD pickpocket route", zone = "Blackrock Depths", level = 58, risk = 2, classes = { ROGUE = true },
    raw = 50 * G, yields = { [11370] = 2 },
    note = "Players report 45-55 g/h, about 55-65 with two easy bosses. The mountain outside is contested." },
  { key = "rogue_strat", name = "Stratholme chests and pickpocket", zone = "Stratholme", level = 60, risk = 1, classes = { ROGUE = true },
    raw = 30 * G, yields = { [12811] = 2, [14047] = 30 } },
  { key = "war_mara", name = "Maraudon solo", zone = "Maraudon", level = 58, risk = 1, classes = { WARRIOR = true },
    raw = 45 * G, yields = {}, note = "Reported around 50-55 g/h for a geared warrior." },
  { key = "melee_dme", name = "Dire Maul East solo", zone = "Dire Maul", level = 60, risk = 1,
    classes = { WARRIOR = true, PALADIN = true, DRUID = true },
    raw = 30 * G, yields = {}, bonus = { Mining = { [10620] = 20, [12363] = 0.5 }, Herbalism = { [13463] = 6, [8846] = 4 } } },
  { key = "pala_strat", name = "Stratholme undead side", zone = "Stratholme", level = 60, risk = 1, classes = { PALADIN = true },
    raw = 30 * G, yields = { [14047] = 50, [12808] = 10 }, note = "Consecration on grouped undead." },
  { key = "pala_epl", name = "Scourge camps", zone = "Eastern Plaguelands", level = 57, risk = 3, classes = { PALADIN = true, PRIEST = true },
    raw = 14 * G, yields = { [14047] = 70, [12808] = 6 } },
  { key = "hunter_devilsaur", name = "Devilsaur kiting", zone = "Un'Goro Crater", level = 55, risk = 3, classes = { HUNTER = true }, prof = "Skinning",
    raw = 3 * G, yields = { [15417] = 14, [8170] = 30 } },
  { key = "lock_jadefire", name = "Jadefire satyrs with Fear and DoTs", zone = "Felwood", level = 55, risk = 3, classes = { WARLOCK = true },
    raw = 11 * G, yields = { [14256] = 24, [14047] = 60 } },
  { key = "druid_stealthherb", name = "Prowl herbing", zone = "Eastern Plaguelands", level = 55, risk = 2, classes = { DRUID = true }, prof = "Herbalism",
    raw = 2 * G, yields = { [13466] = 22, [13463] = 10, [13465] = 6, [13468] = 0.5 },
    note = "Same herbs as the Plaguebloom loop with less gank risk." },
  { key = "shaman_fire", name = "Fire elementals with Frost Shock", zone = "Searing Gorge", level = 50, risk = 2, classes = { SHAMAN = true },
    raw = 5 * G, yields = { [7068] = 22, [7077] = 3 } },
}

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
