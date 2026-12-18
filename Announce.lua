-- GoldOracle: reads Blizzard announcements and blue posts for things the hotfix parser
-- can't use, because they don't name an item with a number:
--   1. Dates: "Blackwing Lair opens January 13" becomes an event on the calendar.
--   2. Connections: raids, zones, professions and factions named in a post are linked
--      to the items they move ("fewer herb nodes in Felwood" -> Felwood's herbs).
--   3. These signals have their own kind, "announce", so forecast grading learns how
--      much to trust them.
local _, ns = ...

local find, lower, sub, format = string.find, string.lower, string.sub, string.format
local DAY = 86400

-- Topics: words in a post -> the items they affect.
--   event: calendar kind when a date is mentioned with this topic.
--   cats:  item categories from Items.lua.  ids: specific items.
ns.Topics = {
  { label = "Molten Core",      words = { "molten core" },            event = "fire", ids = { 7068, 7077, 7078, 13457 } },
  { label = "fire resistance",  words = { "fire resistance", "fire resist" },       ids = { 7068, 7077, 7078, 13457 } },
  { label = "Blackwing Lair",   words = { "blackwing lair", "bwl" },  event = "raid", cats = { flask = true, potion = true, elixir = true } },
  { label = "Onyxia's Lair",    words = { "onyxia" },                 event = "fire", cats = { flask = true, potion = true }, ids = { 13457 } },
  { label = "Zul'Gurub",        words = { "zul'gurub", "zulgurub" },  event = "raid", cats = { potion = true, elixir = true } },
  { label = "Ahn'Qiraj",        words = { "ahn'qiraj", "ahn’qiraj", "aq40", "aq20" }, event = "raid", cats = { flask = true, potion = true, elixir = true } },
  { label = "Naxxramas",        words = { "naxxramas" },              event = "raid", cats = { flask = true, potion = true, elixir = true } },
  { label = "Barrow Deeps",     words = { "barrow deeps" },           event = "raid", cats = { flask = true, potion = true, elixir = true } },
  { label = "Hyjal Summit",     words = { "hyjal summit" },           event = "raid", cats = { flask = true, potion = true, elixir = true } },
  { label = "new raid",         words = { "raid opens", "raids open", "new raid", "raid tier" }, event = "raid", cats = { flask = true, potion = true, elixir = true } },
  { label = "new phase",        words = { "next phase", "new phase", "content update" }, event = "launch", cats = { herb = true, ore = true, bar = true, cloth = true, leather = true } },
  { label = "Alchemy",          words = { "alchemy", "alchemist" },   cats = { herb = true } },
  { label = "Herbalism",        words = { "herbalism", "herb node", "herbs " }, cats = { herb = true } },
  { label = "Mining",           words = { "mining", "mineral vein", "ore node" }, cats = { ore = true, bar = true } },
  { label = "Blacksmithing",    words = { "blacksmith" },             cats = { bar = true, ore = true } },
  { label = "Engineering",      words = { "engineering", "engineer" }, cats = { bar = true } },
  { label = "Tailoring",        words = { "tailoring", "tailor" },    cats = { cloth = true } },
  { label = "Leatherworking",   words = { "leatherworking", "skinning" }, cats = { leather = true } },
  { label = "Enchanting",       words = { "enchanting", "enchanter", "disenchant" }, cats = { ench = true } },
  { label = "Argent Dawn",      words = { "argent dawn", "scourge invasion", "scourgestone" }, ids = { 12811, 20520 } },
  { label = "PvP",              words = { "battleground", "honor system", "world pvp", "warsong", "alterac valley", "arathi basin" }, ids = { 13446, 13444 } },
}

local ITEM_CATS -- built lazily: category -> list of item ids

-- Zones come from the farm data, so a zone named in a post links to what is farmed there.
local zoneItems
local function buildZones()
  zoneItems = {}
  for _, f in ipairs(ns.Farms or {}) do
    if f.zone then
      local z = lower(f.zone)
      zoneItems[z] = zoneItems[z] or { label = f.zone, ids = {} }
      for id in pairs(f.yields or {}) do zoneItems[z].ids[id] = true end
    end
  end
end

-- What a sentence says will happen.
local CONTENT = { "opens", "open on", "will open", "arriv", "launch", "releas", "goes live", "go live", "begins",
  "will begin", "starts", "will start", "coming", "unlock", "available on", "available starting", "returns" }
local SUPPLY_UP = { "more nodes", "additional nodes", "more herb", "more ore", "respawn faster", "faster respawn",
  "increased spawn", "spawn more", "drop more", "increased drop", "more often", "easier", "doubled", "boosted",
  "dropping from", "now drops", "now drop", "can drop from", "drops from random", "from random" }
-- Wording that says a change is big (an item named with these gets a bigger effect).
local STRONG = { "massive", "huge", "significant", "greatly", "drastically", "dramatically", "major", "doubled",
  "tripled", "now drop", "dropping from", "from random", "no longer drop", "removed from", "can no longer" }
local SUPPLY_DOWN = { "fewer", "reduced", "slower", "less often", "harder", "nerf",
  "lower population", "population reduc" }
-- Words that only mean less supply when the sentence is about gathering or drops: "Removed two
-- enemies near the portal" or "no longer requires Raptor Riding" are not.
local WEAK_DOWN = { "removed", "no longer", "limit", "cap ", "capped" }
-- What a sentence must be about before a zone or supply change counts as farming news.
local RESOURCE = { "node", "herb", "ore ", "ore.", "ores", "vein", "deposit", "respawn", "spawn rate", "drop rate",
  "drop chance", "loot", "skinning", "skinnable", "mining", "herbalism", "fishing", "farm", "gather", "material",
  "reagent", "leather", "hide", "cloth", "essence", "elemental" }
-- Raid nerfs (fewer consumables needed): counted over the whole post.
local NERF = { "health reduced", "damage reduced", "health decreased", "damage decreased", "nerfed", "now deals less" }
local DEMAND_UP = { "new recipe", "new pattern", "new schematic", "new formula", "new plans", "require more",
  "more demand", "consumables will be needed" }
local SKIP = { "maintenance", "restart", "downtime", "server", "hotfix", "known issue", "investigating" }

local function anyOf(l, words)
  for _, w in ipairs(words) do if find(l, w, 1, true) then return true end end
  return false
end
-- Like anyOf, but each word must start a word: "hide" is not in "Venomhide".
local function anyWord(l, words)
  for _, w in ipairs(words) do
    if find(l, "%f[%w]" .. w:gsub("[%p]", "%%%0")) then return true end
  end
  return false
end

local MONTHS = { january = 1, february = 2, march = 3, april = 4, may = 5, june = 6, july = 7,
  august = 8, september = 9, october = 10, november = 11, december = 12,
  jan = 1, feb = 2, mar = 3, apr = 4, jun = 6, jul = 7, aug = 8, sep = 9, sept = 9, oct = 10, nov = 11, dec = 12 }

-- First calendar date in a sentence ("January 13", "Jan 13th, 2027", "13 January").
-- Without a year, the next such date on or after the post. Returns epoch (midday) or nil.
local function findDate(l, postT)
  local mname, d, y
  for a, b, c in l:gmatch("(%a+)%.?%s+(%d%d?)%a*(,?%s*%d*)") do          -- "january 13", "jan 13th, 2027"
    if MONTHS[a] then mname, d, y = a, b, c:match("(%d%d%d%d)"); break end
  end
  if not mname then
    for b, a in l:gmatch("(%d%d?)%a*%s+(%a+)") do                           -- "13 january"
      if MONTHS[a] then mname, d = a, b; break end
    end
  end
  if not mname then return nil end
  local m, dd = MONTHS[mname], tonumber(d)
  if not dd or dd < 1 or dd > 31 then return nil end
  local base = date("*t", postT)
  local year = tonumber(y) or base.year
  local t = time({ year = year, month = m, day = dd, hour = 12 })
  if not y and t < postT - 2 * DAY then t = time({ year = year + 1, month = m, day = dd, hour = 12 }) end
  return t
end

local function topicItems(tp)
  local ids = {}
  for _, id in ipairs(tp.ids or {}) do ids[#ids + 1] = id end
  if tp.cats then
    if not ITEM_CATS then
      ITEM_CATS = {}
      for id, info in pairs(ns.Items) do
        ITEM_CATS[info.cat] = ITEM_CATS[info.cat] or {}
        table.insert(ITEM_CATS[info.cat], id)
      end
    end
    for c in pairs(tp.cats) do for _, id in ipairs(ITEM_CATS[c] or {}) do ids[#ids + 1] = id end end
  end
  return ids
end

-- Returns signals, events. Signals have kind "announce"; events are not yet saved.
function ns.ParseAnnouncement(text, src, t)
  local signals, events = {}, {}
  if not text or text == "" then return signals, events end
  t = t or ns.Now()
  if not zoneItems then buildZones() end
  ns.BuildNameIndex()
  local seen = {}
  -- one signal per item and direction; a stronger one (an item named outright) replaces a weaker one
  local function signal(id, dir, mag, why, line, conf, watch)
    conf = conf or 0.4
    local key = id .. "|" .. dir
    local old = seen[key]
    -- only an item named outright replaces what's already there (a zone link beats a whole topic)
    if old and (not watch or old.mag * old.conf >= mag * conf) then
      if (old.line == nil or old.line == "") and line ~= "" then old.line = sub(line, 1, 180) end   -- quote the post, not its title
      return
    end
    local sg = old or {}
    sg.id, sg.name, sg.dir, sg.mag, sg.conf = id, ns.ItemName(id) or ("item " .. id), dir, mag, conf
    sg.kind, sg.reason, sg.src, sg.t, sg.watch = "announce", why, src or "blue post", t, watch or nil
    if line ~= "" or not sg.line then sg.line = sub(line, 1, 180) end
    if not old then seen[key] = sg; signals[#signals + 1] = sg end
  end
  -- An item named outright in a sentence (or the title) about a change in how easy it is to
  -- get, or how much it's needed: sized by the wording, and watched (see Extra5.lua).
  local function named(raw, inTitle)
    local l = lower(raw)
    if not ns.FindItems then return end
    local hits = ns.FindItems(l)
    if #hits == 0 then return end
    local about = anyWord(l, RESOURCE)
    local up = anyOf(l, SUPPLY_UP) or (about and find(l, "buff", 1, true) ~= nil)
    local down = anyOf(l, SUPPLY_DOWN) or (about and anyOf(l, WEAK_DOWN)) or (about and find(l, "nerf", 1, true) ~= nil)
    local demand = anyOf(l, DEMAND_UP)
    local dir, what
    if up and not down then dir, what = -1, "easier to get, more supply"
    elseif down and not up then dir, what = 1, "harder to get, less supply"
    elseif demand then dir, what = 1, "new uses, more demand" end
    if not dir then return end
    -- big enough for what really happens: a named item can halve (Black Lotus from every
    -- flower) or double; at 60% confidence that's -21% to -42% before the price confirms it
    local mag = anyOf(l, STRONG) and 0.6 or 0.35
    if inTitle then mag = mag + 0.1 end
    for _, h in ipairs(hits) do
      if h.id then signal(h.id, dir, mag, "blue post: " .. what .. " (named in the post)", inTitle and "" or raw, 0.6, true) end
    end
  end
  if src and src ~= "" then named(src, true) end

  local nerfs, raids = 0, {}
  for _, raw in ipairs(ns.SplitSentences(text)) do
    local l = lower(raw)
    if not anyOf(l, SKIP) then
      local content = anyOf(l, CONTENT)
      local about = anyWord(l, RESOURCE)
      -- supply words only count when the sentence is about gathering or drops: "health
      -- reduced by 20%" in a raid is not "harder to get"
      local sUp = about and anyOf(l, SUPPLY_UP)
      local sDown = about and (anyOf(l, SUPPLY_DOWN) or anyOf(l, WEAK_DOWN))
      if anyOf(l, NERF) then nerfs = nerfs + 1 end
      local demand = anyOf(l, DEMAND_UP)
        or (find(l, "new ", 1, true) and anyOf(l, { "recipe", "pattern", "schematic", "formula", "plans", "design" })) or false

      -- topics named in this sentence
      local topics = {}
      for _, tp in ipairs(ns.Topics) do
        if anyOf(l, tp.words) then
          topics[#topics + 1] = tp
          if tp.event == "raid" or tp.event == "fire" then raids[tp] = true end
        end
      end

      -- 1. a date with new content -> calendar event
      local when = (content or #topics > 0) and findDate(l, t)
      if when and when >= t - DAY and when <= t + 120 * DAY then
        local tp
        for _, x in ipairs(topics) do if x.event then tp = x; break end end
        if tp or content then
          local items = tp and topicItems(tp) or nil
          for _, x in ipairs(topics) do
            if x ~= tp then for _, id in ipairs(topicItems(x)) do items = items or {}; items[#items + 1] = id end end
          end
          local name = tp and tp.label or raw:gsub("^%s+", ""):sub(1, 48)
          events[#events + 1] = { name = name, t = when, kind = (tp and tp.event) or (items and "custom" or "launch"),
            items = items, src = src, auto = true, line = sub(raw, 1, 180) }
        end
      end

      -- 2. zones named with a supply change -> what is farmed there (checked before the
      --    broader topics, so the more specific link wins)
      if sUp ~= sDown and about then
        for z, e in pairs(zoneItems) do
          if find(l, z, 1, true) then
            local dir = sDown and 1 or -1
            local why = format("blue post: %s farming %s", e.label, sDown and "gets harder, less supply" or "gets easier, more supply")
            for id in pairs(e.ids) do signal(id, dir, 0.04, why, raw) end
          end
        end
      end
      -- 3. items named outright: bigger and watched
      named(raw, false)
      -- 4. topics -> item signals (a named item keeps its bigger signal)
      for _, tp in ipairs(topics) do
        local dir, mag, why
        if tp.event and content then dir, mag, why = 1, 0.06, tp.label .. " coming: more demand"
        elseif demand then dir, mag, why = 1, 0.05, tp.label .. ": new uses, more demand"
        elseif sDown and not sUp then dir, mag, why = 1, 0.05, tp.label .. ": harder to get, less supply"
        elseif sUp and not sDown then dir, mag, why = -1, 0.05, tp.label .. ": easier to get, more supply" end
        if dir then for _, id in ipairs(topicItems(tp)) do signal(id, dir, mag, "blue post: " .. why, raw) end end
      end

    end
  end
  -- A post that makes raids easier (several "health reduced", "damage reduced" lines and a
  -- raid named): raiders need fewer flasks and potions, so less demand for them.
  if nerfs >= 3 and next(raids) then
    local mag = math.min(0.12, 0.04 + nerfs * 0.004)
    for tp in pairs(raids) do
      local why = format("blue post: %s made easier (%d nerfs): fewer consumables needed", tp.label, nerfs)
      for _, id in ipairs(topicItems({ cats = { flask = true, potion = true, elixir = true } })) do
        signal(id, -1, mag, why, tp.label .. ": " .. nerfs .. " encounter nerfs")
      end
    end
  end
  return signals, events
end

-- Save events from a post: skip ones already on the calendar (same day and name).
function ns.SaveAnnouncedEvents(events, url)
  local added = 0
  for _, ev in ipairs(events) do
    local dup = false
    for _, e in ipairs(ns.db.events) do
      if e.name == ev.name and math.abs(e.t - ev.t) < DAY then dup = true; break end
    end
    if not dup then
      ev.url = url
      table.insert(ns.db.events, ev)
      added = added + 1
    end
  end
  if added > 0 then
    table.sort(ns.db.events, function(a, b) return a.t < b.t end)
    if ns.RefreshEventsUI then ns.RefreshEventsUI() end
  end
  return added
end

-- Signals saved by older versions with the looser rules (a zone plus "removed"/"no longer",
-- with nothing about gathering): drop them, so they stop moving forecasts and the chart.
function ns.CleanAnnounceSignals()
  local keep, dropped = {}, 0
  for _, sg in ipairs(ns.db.signals or {}) do
    local bad = false
    if sg.kind == "announce" and sg.line then
      local l = lower(sg.line)
      local isZone = sg.reason and find(sg.reason, " farming gets ", 1, true)
      local strong = anyOf(l, SUPPLY_DOWN) or anyOf(l, SUPPLY_UP)
      if isZone and not anyWord(l, RESOURCE) then bad = true
      elseif sg.reason and (find(sg.reason, "less supply", 1, true) or find(sg.reason, "more supply", 1, true))
        and not sg.watch and not anyWord(l, RESOURCE) then bad = true end
    end
    if bad then dropped = dropped + 1 else keep[#keep + 1] = sg end
  end
  if dropped > 0 then
    ns.db.signals = keep
    if ns.ClearCache then ns.ClearCache() end
  end
  return dropped
end
