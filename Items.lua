-- GoldOracle: built-in item knowledge.
-- IDs are the original vanilla item IDs. Forever reuses vanilla items, but if an
-- ID is wrong the addon still learns names and IDs in-game from the auction house.
local _, ns = ...

-- cat: herb, ore, bar, cloth, leather, ench, elemental, flask, potion, elixir, other
ns.Items = {
  [13468] = { name = "Black Lotus",                   cat = "herb" },
  [8846]  = { name = "Gromsblood",                    cat = "herb" },
  [13463] = { name = "Dreamfoil",                     cat = "herb" },
  [13464] = { name = "Golden Sansam",                 cat = "herb" },
  [13465] = { name = "Mountain Silversage",           cat = "herb" },
  [13466] = { name = "Plaguebloom",                   cat = "herb" },
  [13467] = { name = "Icecap",                        cat = "herb" },
  [8838]  = { name = "Sungrass",                      cat = "herb" },
  [8836]  = { name = "Arthas' Tears",                 cat = "herb" },
  [13423] = { name = "Stonescale Oil",                cat = "other" },
  [13510] = { name = "Flask of the Titans",           cat = "flask" },
  [13511] = { name = "Flask of Distilled Wisdom",     cat = "flask" },
  [13512] = { name = "Flask of Supreme Power",        cat = "flask" },
  [13513] = { name = "Flask of Chromatic Resistance", cat = "flask" },
  [13444] = { name = "Major Mana Potion",             cat = "potion" },
  [13446] = { name = "Major Healing Potion",          cat = "potion" },
  [13457] = { name = "Greater Fire Protection Potion",cat = "potion" },
  [13452] = { name = "Elixir of the Mongoose",        cat = "elixir" },
  [12363] = { name = "Arcane Crystal",                cat = "ore" },
  [10620] = { name = "Thorium Ore",                   cat = "ore" },
  [12359] = { name = "Thorium Bar",                   cat = "bar" },
  [12360] = { name = "Arcanite Bar",                  cat = "bar" },
  [14047] = { name = "Runecloth",                     cat = "cloth" },
  [14256] = { name = "Felcloth",                      cat = "cloth" },
  [14342] = { name = "Mooncloth",                     cat = "cloth" },
  [8171]  = { name = "Rugged Hide",                   cat = "leather" },
  [8170]  = { name = "Rugged Leather",                cat = "leather" },
  [15407] = { name = "Cured Rugged Hide",             cat = "leather" },
  [15417] = { name = "Devilsaur Leather",             cat = "leather" },
  [8150]  = { name = "Deeprock Salt",                 cat = "other" },
  [7068]  = { name = "Elemental Fire",                cat = "elemental" },
  [7077]  = { name = "Heart of Fire",                 cat = "elemental" },
  [7078]  = { name = "Essence of Fire",               cat = "elemental" },
  [14344] = { name = "Large Brilliant Shard",         cat = "ench" },
  [16204] = { name = "Illusion Dust",                 cat = "ench" },
  [16203] = { name = "Greater Eternal Essence",       cat = "ench" },
  [12811] = { name = "Righteous Orb",                 cat = "other" },
  [20520] = { name = "Dark Rune",                     cat = "other" },
}

-- Product -> reagents. Used to pass a hotfix on one item through to related items.
-- Recipes seen in your profession windows are added to this at runtime.
ns.Links = {
  [13510] = { 13468, 8846, 13423 },   -- Titans
  [13511] = { 13468, 13463, 13467 },  -- Distilled Wisdom
  [13512] = { 13468, 13463, 13465 },  -- Supreme Power
  [13513] = { 13468, 13467, 13465 },  -- Chromatic Resistance
  [13444] = { 13463, 13467 },         -- Major Mana
  [13446] = { 13464, 13465 },         -- Major Healing
  [13452] = { 13465, 13466 },         -- Mongoose
  [13457] = { 7068, 13463 },          -- Greater Fire Protection
  [12360] = { 12363, 12359 },         -- Arcanite Bar
  [14342] = { 14256 },                -- Mooncloth
  [15407] = { 8171, 8150 },           -- Cured Rugged Hide
}

-- Product -> { [reagent] = count }, for the crafting cost floor. Forever amounts (the
-- Dec 11 2026 hotfix cut flask and Major Mana costs). Vendor reagents such as vials are
-- left out. Recipes captured from your own profession windows are used first.
ns.Recipes = {
  [13510] = { [8846] = 20, [13423] = 6, [13468] = 1 },    -- Flask of the Titans
  [13511] = { [13463] = 20, [13467] = 6, [13468] = 1 },   -- Flask of Distilled Wisdom
  [13512] = { [13463] = 20, [13465] = 6, [13468] = 1 },   -- Flask of Supreme Power
  [13513] = { [13467] = 20, [13465] = 6, [13468] = 1 },   -- Flask of Chromatic Resistance
  [13444] = { [13463] = 2, [13467] = 1 },                 -- Major Mana Potion
  [13446] = { [13464] = 2, [13465] = 1 },                 -- Major Healing Potion
  [13452] = { [13465] = 2, [13466] = 2 },                 -- Elixir of the Mongoose
  [13457] = { [7068] = 1, [13463] = 1 },                  -- Greater Fire Protection Potion
  [12360] = { [12359] = 1, [12363] = 1 },                 -- Arcanite Bar
  [14342] = { [14256] = 2 },                              -- Mooncloth
}

-- Black Market vendor (Mister Graphed): unlimited stock caps the auction price.
-- Values in copper. 50g, or 45g with the Bartering legacy perk.
ns.CeilingByName = {
  ["Black Lotus"]    = 500000,
  ["Arcane Crystal"] = 500000,
  ["Death Lotus"]    = 500000,
  ["Fel Crystal"]    = 500000,
}

-- Categories bought for raid nights (used by the raid-cycle heuristic).
ns.RaidCats = { flask = true, potion = true, elixir = true, elemental = true }

-- Items tracked from the first login. Add more with /go add <item link>.
ns.DefaultWatch = { 13468, 8846, 13423, 13510, 13512, 13511, 13444, 12363, 12360, 14342, 7068, 7077 }
