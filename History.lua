-- GoldOracle: what has changed in WoW: Forever since launch, for context.
-- Summarised in our own words from Blizzard's hotfix posts and news coverage
-- (Nov 4 - Dec 11, 2026). On first load these become price signals with their
-- real dates, so old changes count for less as they age, and each item's
-- forecast panel can show the changes that touched it.
--
-- notes: lines the hotfix parser reads (item names and numbers).
-- context: lines shown in the timeline only (no direct item effect).
-- signals: effects stated directly, where the wording is too loose for the parser.
local _, ns = ...

ns.HistoryVersion = 1   -- bump when entries are added, so they load once

-- Blizzard keeps every WoW: Forever hotfix in one article that it updates in place with
-- each new date. Hotfix entries link there; an entry can also set its own url.
ns.HotfixURL = "https://news.blizzard.com/en-us/article/24315281"

local function entryURL(h)
  if h.url then return h.url end
  if h.title and h.title:find("^Hotfix") then return ns.HotfixURL end
end

-- Link for a signal source like "2026-12-11 hotfix" (signals made from this history).
function ns.HistoryURL(src)
  local d = type(src) == "string" and src:match("^(%d%d%d%d%-%d%d%-%d%d) hotfix$")
  if not d then return nil end
  for _, h in ipairs(ns.History) do if h.date == d then return entryURL(h) end end
end

ns.History = {
  { date = "2026-11-04", title = "WoW: Forever launches",
    context = { "Launch at 3pm PST with Normal, PvP, Roleplay and Roleplay-PvP rulesets. No WoW Token, no GDKP." } },

  { date = "2026-11-09", title = "Hotfixes: dungeon XP, crowded zones",
    context = { "Experience from dungeon kills raised by 50%.",
                "Population in crowded zones reduced, with tighter limits on PvP rulesets." } },

  { date = "2026-11-10", title = "Hotfixes: auction deposit, quest gold, vendor shuffle",
    context = { "Minimum auction deposit cut from 1 silver to 1 copper (went live with the Nov 17/18 maintenance).",
                "Most quests from level 48 up now also reward gold.",
                "Vendors pay less for some crafted Blacksmithing, Leatherworking and Tailoring armor, ending the buy-materials-craft-vendor trick.",
                "Racial vendor mounts are now bind on pickup." } },

  { date = "2026-11-13", title = "Hotfixes: professions (week of Nov 9-16)",
    notes = { "Red Mageweave Bag now requires 5 Bolt of Mageweave (up from 4)." },
    context = { "Several Tailoring bags need one more bolt of cloth and hold more slots (wool, silk and mageweave bags).",
                "Minor Arcane Elixir now sells to vendors for 5 copper (was 25). Iron Grenade vendor price cut.",
                "Coarse Grinding Stone now gives skill-ups to 90.",
                "Swiftstrike Shot and Swiftfeather Arrow are no longer bind on pickup (tradeable raid ammo)." } },

  { date = "2026-11-16", title = "Hotfixes: Fishing Rack",
    context = { "The camping Fishing Rack now gives lures to everyone; Bloated Fish drop more often with adjusted loot." } },

  { date = "2026-11-17", title = "Maintenance: auction house",
    context = { "1-copper minimum deposit live (EU: Nov 18). Auction house mail takes the full hour again." } },

  { date = "2026-11-20", title = "Hotfixes: dungeon resets halved",
    context = { "Dungeon resets limited to 5 per hour (was 10): instance farms got slower.",
                "Stormshroud Armor set: smaller and rarer Energy proc." },
    signals = { { name = "Runecloth", dir = 1, mag = 0.05, kind = "farm", reason = "dungeon resets halved: less farmed supply" } } },

  { date = "2026-11-23", title = "Hotfixes: Uldaman gold farm nerfed",
    context = { "Obsidian Sentinel loot was removed, then returned with lower value, ending a popular gold farm." } },

  { date = "2026-12-01", title = "Hotfixes: enemies hit harder, consumables heal more",
    context = { "Outdoor enemies deal 20% more damage; level 50+ dungeons 10% more. Big-pull farms got riskier.",
                "Food, bandages and healing potions heal 25% more; drinks restore 25% more mana." } },

  { date = "2026-12-07", title = "Hotfixes and a silent vendor change",
    context = { "Class tuning for the raid opening. Dire Maul Tribute chest items can no longer be sold.",
                "Vendor price of several new endgame dungeon materials cut from 2.50g to 50s (not in the notes); their auction prices fell sharply." } },

  { date = "2026-12-08", title = "Hotfixes: writs, crates and recipe costs",
    context = { "Craftsman's Writs give more reputation and gold, and drop slightly more often; new one-time crate and writ quests.",
                "Crafting costs of many reputation recipes significantly reduced (about 190 recipes, roughly a quarter fewer reagents per a client data reading).",
                "Pattern: Stormshroud Pants and Schematic: Gyrofreeze Ice Reflector are sold again. Sacred Cloth now teaches Mooncloth Boots." } },

  { date = "2026-12-09", title = "Raids open: Barrow Deeps, Hyjal Summit, Onyxia's Lair",
    context = { "First raid tier opens (10, 20 and 40 players). World buffs now reach all capital cities.",
                "Raid consumable demand jumped in the week before; flasks and fire resistance materials rose most." } },

  { date = "2026-12-10", title = "Hotfix: Undermine Real crates",
    context = { "Tarnished Undermine Real crates from Pix Xizzix in Booty Bay give more and better materials." } },

  { date = "2026-12-11", title = "Hotfixes: cheaper raid consumables, crate changes",
    notes = {
      "Flask of the Titans now requires 20 Gromsblood and 6 Stonescale Oil (down from 30 and 10).",
      "Flask of Distilled Wisdom now requires 20 Dreamfoil and 6 Icecap (down from 30 and 10).",
      "Flask of Supreme Power now requires 20 Dreamfoil and 6 Mountain Silversage (down from 30 and 10).",
      "Flask of Chromatic Resistance now requires 20 Icecap and 6 Mountain Silversage (down from 30 and 10).",
      "Major Mana Potion now requires 2 Dreamfoil and 1 Icecap (down from 3 and 2).",
      "Mighty Rage Potion now requires 2 Gromsblood (down from 3).",
      "Greater Arcane Elixir now requires 2 Dreamfoil (down from 3).",
      "Elixir of Shadow Power now requires 2 Ghost Mushroom (down from 3).",
      "Elixir of Sages now requires 3 Dreamfoil (down from 4).",
      "Superior Mana Potion now requires 1 Sungrass and 1 Blindweed (down from 2 and 2).",
    },
    context = { "Stat elixirs that lasted 30 minutes now last 1 hour (1-hour elixirs unchanged), so raiders need fewer of them.",
                "Black Lotus is unchanged at one per flask, so it is now a much bigger share of a flask's cost.",
                "Damaged Undermine Supply Crate: bigger yields weighted toward raid herbs, and a higher rare chance." },
    signals = {
      { name = "Dark Rune", dir = -1, mag = 0.12, kind = "drop", reason = "now comes from Damaged Undermine Supply Crates" },
      { name = "Death Lotus", dir = -1, mag = 0.12, kind = "drop", reason = "now comes from Damaged Undermine Supply Crates" },
      { name = "Stonescale Eel", dir = 1, mag = 0.08, kind = "avail", reason = "no longer comes from supply crates" },
      { name = "Devilsaur Leather", dir = 1, mag = 0.10, kind = "avail", reason = "no longer comes from supply crates" },
      { name = "Huge Emerald", dir = 1, mag = 0.08, kind = "avail", reason = "no longer comes from supply crates" },
      { name = "Raw Winter Squid", dir = 1, mag = 0.06, kind = "avail", reason = "no longer comes from supply crates" },
      { name = "Gromsblood", dir = -1, mag = 0.06, kind = "drop", reason = "supply crates now weighted toward raid herbs" },
      { name = "Dreamfoil", dir = -1, mag = 0.06, kind = "drop", reason = "supply crates now weighted toward raid herbs" },
    } },
}

-- Announced but undated (shown in the event calendar, not used as dated events).
ns.Roadmap = {
  { when = "Winter 2026/27", what = "Hardcore ruleset launches (no date yet)" },
  { when = "Spring 2027", what = "2 new raids (10 and 20 players), 2 dungeons, new zone and quests, legendary questline, PvP season refresh" },
  { when = "Summer 2027", what = "Revamped iconic raid, a new raid, more world content" },
}

-- Item names the history mentions that the rest of the addon may not know yet.
local EXTRA = {
  [8839] = "Blindweed", [13754] = "Raw Winter Squid", [13442] = "Mighty Rage Potion",
  [13443] = "Superior Mana Potion", [13454] = "Greater Arcane Elixir", [9264] = "Elixir of Shadow Power",
  [13447] = "Elixir of Sages", [4338] = "Mageweave Cloth", [4339] = "Bolt of Mageweave",
}
for id, name in pairs(EXTRA) do if not ns.Items[id] then ns.Items[id] = { name = name, cat = "other" } end end
local CATS = { [13442] = "potion", [13443] = "potion", [13454] = "elixir", [9264] = "elixir", [13447] = "elixir", [8839] = "herb" }
for id, cat in pairs(CATS) do ns.Items[id].cat = cat end

local function epoch(d)
  local y, m, dd = d:match("^(%d+)%-(%d+)%-(%d+)$")
  return time({ year = tonumber(y), month = tonumber(m), day = tonumber(dd), hour = 12 })
end

-- Turn the history into dated signals once (and again only if the history is updated).
function ns.LoadHistory()
  local db = ns.db
  if (db.historyLoaded or 0) >= ns.HistoryVersion then return end
  local added = 0
  ns.BuildNameIndex()
  for i, h in ipairs(ns.History) do
    local t = epoch(h.date)
    h.t = t
    local key = "hist:" .. h.date .. ":" .. i
    if not db.newsSeen[key] then
      if h.notes then
        local sigs = ns.ParseNotes(table.concat(h.notes, "\n"), h.title, t)
        for _, s in ipairs(sigs) do s.src = h.date .. " hotfix"; s.url = entryURL(h); table.insert(db.signals, s); added = added + 1 end
      end
      for _, s in ipairs(h.signals or {}) do
        local e = ns.nameByLower and ns.nameByLower[string.lower(s.name)]
        table.insert(db.signals, { id = e and e.id, name = s.name, dir = s.dir, mag = s.mag, conf = 0.6, kind = s.kind,
          reason = s.reason, src = h.date .. " hotfix", url = entryURL(h), t = t })
        added = added + 1
      end
      db.newsSeen[key] = true
    end
  end
  db.historyLoaded = ns.HistoryVersion
  if added > 0 then ns.Print(string.format("Loaded Forever's change history since launch (%d price signals).", added)) end
end

-- History entries that mention an item, newest first.
function ns.HistoryFor(name)
  if not name then return {} end
  local ln, out = string.lower(name), {}
  for i = #ns.History, 1, -1 do
    local h = ns.History[i]
    local hit
    for _, list in ipairs({ h.notes or {}, h.context or {} }) do
      for _, line in ipairs(list) do if string.lower(line):find(ln, 1, true) then hit = line; break end end
      if hit then break end
    end
    if not hit then
      for _, s in ipairs(h.signals or {}) do if string.lower(s.name) == ln then hit = s.name .. ": " .. s.reason; break end end
    end
    if hit then out[#out + 1] = { date = h.date, title = h.title, line = hit, url = entryURL(h) } end
  end
  return out
end

function ns.PrintHistory(filter)
  local C = ns.C
  local list = ns.History
  if filter and filter ~= "" then
    local found = ns.HistoryFor(filter)
    if #found == 0 then ns.Print("No recorded changes mention " .. filter .. "."); return end
    for _, f in ipairs(found) do ns.Print(string.format("%s%s|r %s", C.accent, f.date, f.line)) end
    return
  end
  for i = #list, math.max(1, #list - 9), -1 do
    local h = list[i]
    ns.Print(string.format("%s%s|r %s", C.accent, h.date, h.title))
  end
  ns.Print("Roadmap:")
  for _, r in ipairs(ns.Roadmap) do ns.Print(string.format("  %s%s|r %s", C.muted, r.when, r.what)) end
  ns.Print("/go history <item> shows the changes that touched one item.")
end
