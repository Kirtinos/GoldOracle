-- GoldOracle: disenchant values for gear, used by the optional disenchant snipes.
-- Tables follow the original game's disenchanting results. Forever may have tuned
-- them, so treat values as estimates.
local _, ns = ...

-- Materials
local STRANGE, SOUL, VISION, DREAM, ILLUSION = 10940, 11083, 11137, 11176, 16204
local LMAGIC, GMAGIC, LASTRAL, GASTRAL, LMYSTIC, GMYSTIC = 10938, 10939, 10998, 11082, 11134, 11135
local LNETHER, GNETHER, LETERNAL, GETERNAL = 11174, 11175, 16202, 16203
local SGLIM, LGLIM, SGLOW, LGLOW, SRAD, LRAD, SBRIL, LBRIL, NEXUS = 10978, 11084, 11138, 11139, 11177, 11178, 14343, 14344, 20725

local NAMES = {
  [STRANGE] = "Strange Dust", [SOUL] = "Soul Dust", [VISION] = "Vision Dust", [DREAM] = "Dream Dust",
  [ILLUSION] = "Illusion Dust", [LMAGIC] = "Lesser Magic Essence", [GMAGIC] = "Greater Magic Essence",
  [LASTRAL] = "Lesser Astral Essence", [GASTRAL] = "Greater Astral Essence", [LMYSTIC] = "Lesser Mystic Essence",
  [GMYSTIC] = "Greater Mystic Essence", [LNETHER] = "Lesser Nether Essence", [GNETHER] = "Greater Nether Essence",
  [LETERNAL] = "Lesser Eternal Essence", [GETERNAL] = "Greater Eternal Essence", [SGLIM] = "Small Glimmering Shard",
  [LGLIM] = "Large Glimmering Shard", [SGLOW] = "Small Glowing Shard", [LGLOW] = "Large Glowing Shard",
  [SRAD] = "Small Radiant Shard", [LRAD] = "Large Radiant Shard", [SBRIL] = "Small Brilliant Shard",
  [LBRIL] = "Large Brilliant Shard", [NEXUS] = "Nexus Crystal",
}
for id, name in pairs(NAMES) do if not ns.Items[id] then ns.Items[id] = { name = name, cat = "ench" } end end

-- Uncommon (green) armor: { maxLevel, dust, dustAvg, essence, essenceAvg, shard }
-- Armor: 75% dust, 20% essence, 5% shard. Weapons swap dust and essence chances.
local GREEN = {
  { 15, STRANGE, 1.5, LMAGIC, 1.5, nil },
  { 20, STRANGE, 2.5, GMAGIC, 1.5, SGLIM },
  { 25, STRANGE, 5.0, LASTRAL, 1.5, SGLIM },
  { 30, SOUL, 1.5, GASTRAL, 1.5, LGLIM },
  { 35, SOUL, 3.5, LMYSTIC, 1.5, SGLOW },
  { 40, VISION, 1.5, GMYSTIC, 1.5, LGLOW },
  { 45, VISION, 3.5, LNETHER, 1.5, SRAD },
  { 50, DREAM, 1.5, GNETHER, 1.5, LRAD },
  { 55, DREAM, 3.5, LETERNAL, 1.5, SBRIL },
  { 60, ILLUSION, 1.5, GETERNAL, 1.5, LBRIL },
  { 65, ILLUSION, 3.5, GETERNAL, 2.5, LBRIL },
}
-- Rare (blue): one shard; Nexus Crystal sometimes at the top.
local BLUE = {
  { 25, SGLIM }, { 30, LGLIM }, { 35, SGLOW }, { 40, LGLOW }, { 45, SRAD },
  { 50, LRAD }, { 55, SBRIL }, { 65, LBRIL, 0.005 },
}

local function matValue(id)
  local p = ns.CurrentPrice(id) or ns.RefValue(id) or ns.FallbackPrice[id]
  return p and p * 0.95 or 0, p ~= nil
end

local infoCache = {}
local function itemInfo(id)
  local c = infoCache[id]
  if c ~= nil then return c or nil end
  local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  local ok, name, _, quality, ilvl, _, _, _, _, _, _, _, classID = pcall(getInfo, id)
  if not ok or not name then return nil end         -- not cached yet: try again next time
  c = (classID == 2 or classID == 4) and quality and quality >= 2 and quality <= 4 and ilvl
      and { q = quality, ilvl = ilvl, weapon = classID == 2 } or false
  infoCache[id] = c
  return c or nil
end

-- Expected value of disenchanting one item, and what it usually gives.
function ns.DisenchantEV(id)
  local i = itemInfo(id)
  if not i or i.ilvl < 5 then return nil end
  if i.q == 2 then
    for _, row in ipairs(GREEN) do
      if i.ilvl <= row[1] then
        local dustP, essP = i.weapon and 0.20 or 0.75, i.weapon and 0.75 or 0.20
        local ev = dustP * row[3] * matValue(row[2]) + essP * row[5] * matValue(row[4])
        if row[6] then ev = ev + 0.05 * matValue(row[6]) end
        return ev, NAMES[row[2]] .. " / " .. NAMES[row[4]]
      end
    end
  elseif i.q == 3 then
    for _, row in ipairs(BLUE) do
      if i.ilvl <= row[1] then
        local nexus = row[3] or 0
        local ev = (1 - nexus) * matValue(row[2]) + nexus * matValue(NEXUS)
        return ev, NAMES[row[2]]
      end
    end
  elseif i.q == 4 and i.ilvl >= 56 then
    local n = i.ilvl <= 60 and 1 or 1.5
    return n * matValue(NEXUS), "Nexus Crystal"
  end
  return nil
end
