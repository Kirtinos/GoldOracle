-- GoldOracle: turns hotfix / patch-note text into price signals.
-- A signal says: this item's auction price should move up (+1) or down (-1),
-- by roughly `mag` (0.10 = 10%), with confidence `conf` (0..1).
local _, ns = ...

local find, lower, gsub, sub = string.find, string.lower, string.gsub, string.sub

local KINDS = {   -- checked in this order; first match wins
  { kind = "vendor",   words = { "vendor", "sell price", "sells for", "merchant", "sold to" } },
  { kind = "duration", words = { "duration", "now last", "lasts", "last for" } },
  { kind = "craft",    words = { "requir", "reagent", "material", "now uses", "now needs", "to craft", "recipe", "cost of" } },
  { kind = "drop",     words = { "drop rate", "drop chance", "now drops", "now contain", "contains", "loot", "yield", "chance to", "pays out", "rewards" } },
  { kind = "avail",    words = { "removed", "no longer", "now available", "now sold", "added to" } },
  { kind = "farm",     words = { "respawn", "spawn rate", "hit harder", "damage", "experience" } },
}
local UP   = { "increas", "raised", "higher", "more ", "doubled", "improved", "up from", "longer" }
-- These say that something now drops or was added, not more or less of it. They only
-- give the direction when no real more/less word is in the sentence
-- ("now drops less often" is less).
local WEAK_UP = { "now contain", "now drops", "added" }
local DOWN = { "reduc", "decreas", "lower", "fewer", "less ", "halved", "down from", "cheaper", "removed", "no longer", "shorter", "nerf" }
local SAME = { "unchanged", "remains", "still ", "stays", "not changed", "no change" }

local CATWORDS = { { "flask", "flask" }, { "elixir", "elixir" }, { "potion", "potion" } }

local UNIT = {
  g = 10000, gold = 10000, s = 100, silver = 100, c = 1, copper = 1,
  min = 60, mins = 60, minute = 60, minutes = 60,
  h = 3600, hr = 3600, hrs = 3600, hour = 3600, hours = 3600,
}

local function qty(num, unit)
  local n = tonumber(num)
  if not n then return nil end
  return n * (UNIT[lower(unit or "")] or 1)
end

local function firstPos(text, words)
  local best
  for i = 1, #words do
    local p = find(text, words[i], 1, true)
    if p and (not best or p < best) then best = p end
  end
  return best
end

local function anyOf(text, words) return firstPos(text, words) ~= nil end

local function sum(list) local s = 0; for i = 1, #list do s = s + list[i] end; return s end

local function numbersIn(text)
  local out = {}
  for n in string.gmatch(text, "(%d+%.?%d*)") do out[#out + 1] = tonumber(n) end
  return out
end

-- Returns old, new (in comparable units) or nil.
local function extractChange(l, kpos)
  local a, au, b, bu = string.match(l, "from%s+(%d+%.?%d*)%s*(%a*)%s+to%s+(%d+%.?%d*)%s*(%a*)")
  if a then return qty(a, au), qty(b, bu) end
  b, bu, a, au = string.match(l, "(%d+%.?%d*)%s*(%a*)%s*%(was%s+(%d+%.?%d*)%s*(%a*)%)")
  if a then return qty(a, au), qty(b, bu) end
  b, a = string.match(l, "(%d+%.?%d*)%s*%a*[^%d]-instead of%s+(%d+%.?%d*)")
  if a then return tonumber(a), tonumber(b) end
  -- "... 20 Gromsblood and 6 Stonescale Oil (down from 30 and 10)"
  local ps, _, inner = find(l, "%(%s*[%a]*%s*from%s+([^%)]+)%)")
  if not ps then ps, _, inner = find(l, "%(%s*previously%s+([^%)]+)%)") end
  if ps then
    local olds = numbersIn(inner)
    local news = numbersIn(sub(l, kpos or 1, ps - 1))
    if #olds > 0 and #news >= #olds then
      local trimmed = {}
      for i = #news - #olds + 1, #news do trimmed[#trimmed + 1] = news[i] end
      return sum(olds), sum(trimmed)
    end
  end
  a, au, b, bu = string.match(l, "(%d+%.?%d*)%s*(%a*)%s+to%s+(%d+%.?%d*)%s*(%a*)")
  if a then return qty(a, au), qty(b, bu) end
  return nil
end

-- Name index: longest names first so "Flask of the Titans" wins over shorter names.
function ns.BuildNameIndex()
  local seen, list = {}, {}
  local function add(name, id)
    if not name or name == "" then return end
    local ln = lower(name)
    if seen[ln] then
      if id and not seen[ln].id then seen[ln].id = id end
      return
    end
    local e = { lname = ln, name = name, id = id }
    seen[ln] = e; list[#list + 1] = e
  end
  for id, info in pairs(ns.Items) do add(info.name, id) end
  local db = ns.db
  if db and db.names then for id, name in pairs(db.names) do add(name, id) end end
  for name in pairs(ns.CeilingByName) do add(name, nil) end
  table.sort(list, function(x, y) return #x.lname > #y.lname end)
  ns.nameIndex, ns.nameByLower = list, seen
  return list
end

local function findItems(l)
  local hits, taken = {}, {}
  for _, e in ipairs(ns.nameIndex or ns.BuildNameIndex()) do
    local init = 1
    while true do
      local s, f = find(l, e.lname, init, true)
      if not s then break end
      local before = s > 1 and sub(l, s - 1, s - 1) or " "
      local after = sub(l, f + 1, f + 1)
      local clear = not before:match("%a") and not after:match("%a") or after == "s"
      local overlap = false
      for i = s, f do if taken[i] then overlap = true; break end end
      if clear and not overlap then
        for i = s, f do taken[i] = true end
        hits[#hits + 1] = { id = e.id, name = e.name, pos = s, stop = f }
      end
      init = f + 1
    end
  end
  table.sort(hits, function(x, y) return x.pos < y.pos end)
  return hits
end

ns.FindItems = findItems   -- item names in a lower-case text, with their positions

local function itemCat(hit)
  local info = hit.id and ns.Items[hit.id]
  return info and info.cat
end

local function isProduct(hit)
  local c = itemCat(hit)
  return c == "flask" or c == "potion" or c == "elixir" or (hit.id and ns.GetLinks(hit.id) ~= nil)
end

local function clamp(x, lo, hi) if x < lo then return lo elseif x > hi then return hi end return x end

local function splitSentences(text)
  text = gsub(text, "\r", "\n")
  local out = {}
  for line in string.gmatch(text, "[^\n]+") do
    -- split on ". " but keep decimals like 2.50g
    local start = 1
    while true do
      local s = find(line, "%.%s+%u", start)
      if not s then break end
      out[#out + 1] = sub(line, start, s)
      start = s + 1
    end
    out[#out + 1] = sub(line, start)
  end
  return out
end

ns.SplitSentences = splitSentences

-- text: notes; src: title; t: epoch seconds the notes were posted.
function ns.CategoryMention(line, category)
  local l = lower(line or "")
  if find(l, "%f[%a]quests?%f[%A]") or find(l, "%f[%a]writs?%f[%A]") then return false end
  -- A singular "Potion of ..." can name an item we don't track.
  return find(l, "%f[%a]" .. category .. "s%f[%A]") ~= nil
end

function ns.ParseNotes(text, src, t)
  local signals, unchanged = {}, {}
  if not text or text == "" then return signals end
  ns.BuildNameIndex()
  for _, raw in ipairs(splitSentences(text)) do
    local l = lower(raw)
    local kind, kpos
    for _, k in ipairs(KINDS) do
      kpos = firstPos(l, k.words)
      if kpos then kind = k.kind; break end
    end
    local hits = kind and findItems(l) or {}

    -- "raid flasks now require ..." with no item names: apply to the whole category
    if kind and #hits == 0 then
      for _, cw in ipairs(CATWORDS) do
        if ns.CategoryMention(l, cw[1]) then
          for id, info in pairs(ns.Items) do
            if info.cat == cw[2] then hits[#hits + 1] = { id = id, name = info.name, pos = 0, stop = 0, viaCat = true } end
          end
          if kind == "craft" then
            local extra = {}
            for _, h in ipairs(hits) do
              for _, rid in ipairs(ns.GetLinks(h.id) or {}) do
                if not extra[rid] then
                  extra[rid] = true
                  hits[#hits + 1] = { id = rid, name = ns.Items[rid] and ns.Items[rid].name or tostring(rid), pos = 1e9, stop = 1e9, viaCat = true, reagent = true }
                end
              end
            end
          end
        end
      end
    end

    if kind and #hits > 0 then
      local old, new = extractChange(l, kpos)
      local ratio = (old and new and old > 0) and (new / old) or nil
      local wordDir = 0
      local up, down = firstPos(l, UP), firstPos(l, DOWN)
      if not up and not down then up = firstPos(l, WEAK_UP) end
      if up and (not down or up < down) then wordDir = 1 elseif down then wordDir = -1 end
      local qdir = ratio and ((ratio > 1 and 1) or (ratio < 1 and -1) or 0) or wordDir
      local conf = ratio and 0.75 or 0.5
      local change = ratio and math.abs(1 - ratio) or nil

      for _, h in ipairs(hits) do
        local tail = sub(l, h.stop + 1, h.stop + 40)
        local same = anyOf(tail, SAME)
        if same then unchanged[string.lower(h.name)] = true end
        local dir, mag, why = 0, 0, nil
        if not same and qdir ~= 0 then
          if kind == "vendor" then
            if anyOf(l, { "now sells", "now sold", "available from", "unlimited" }) then
              dir, mag, why = -1, 0.15, "new vendor supply caps the price"
            else
              dir, mag = qdir, change and clamp(change * 0.5, 0.05, 0.5) or 0.2
              why = qdir < 0 and "vendor sell price cut: price floor drops" or "vendor sell price raised: price floor rises"
            end
          elseif kind == "duration" then
            dir = -qdir
            mag = (ratio and ratio > 0) and clamp(math.abs(1 - 1 / ratio) * 0.4, 0.03, 0.3) or 0.1
            why = qdir > 0 and "lasts longer: fewer bought per raid" or "lasts shorter: more bought per raid"
          elseif kind == "craft" then
            local reagent
            if h.viaCat then reagent = h.reagent and true or false
            else reagent = not isProduct(h) end
            if reagent then
              dir, mag = qdir, change and clamp(change * 0.6, 0.03, 0.5) or 0.12
              why = qdir < 0 and "recipes need less of it: demand falls" or "recipes need more of it: demand rises"
            else
              dir, mag = qdir, change and clamp(change * 0.35, 0.03, 0.3) or 0.07
              why = qdir < 0 and "cheaper to craft: more supply, lower price" or "dearer to craft: less supply, higher price"
            end
          elseif kind == "drop" then
            dir, mag = -qdir, change and clamp(change * 0.4, 0.03, 0.4) or 0.12
            why = qdir > 0 and "drops more often: supply rises" or "drops less often: supply falls"
          elseif kind == "avail" then
            if anyOf(l, { "removed", "no longer" }) then dir, mag, why = 1, 0.2, "source removed: supply falls"
            else dir, mag, why = -1, 0.12, "new source: supply rises" end
          elseif kind == "farm" then
            dir, mag, conf = 1, 0.08, 0.35
            why = "farming it got harder: supply falls"
          end
        end
        if dir ~= 0 then
          signals[#signals + 1] = {
            id = h.id, name = h.name, dir = dir, mag = mag, conf = conf, kind = kind,
            reason = why, src = src or "notes", t = t or 0, line = sub(raw, 1, 180),
            old = (kind == "vendor") and old or nil, viaCat = h.viaCat,
          }
        end
      end
    end
    -- a line like "Black Lotus remains at one per flask" with no change keyword
    if not kind and anyOf(l, SAME) then
      for _, h in ipairs(findItems(l)) do
        if anyOf(sub(l, h.stop + 1, h.stop + 40), SAME) then unchanged[string.lower(h.name)] = true end
      end
    end
  end
  -- Same notes: drop items said to be unchanged, keep one signal per item and kind
  local best = {}
  for _, s in ipairs(signals) do
    if not (s.kind == "craft" and unchanged[string.lower(s.name)]) then
      local k = string.lower(s.name) .. "|" .. s.kind
      local b = best[k]
      if not b or (s.mag * s.conf > b.mag * b.conf) or (b.viaCat and not s.viaCat) then best[k] = s end
    end
  end
  local out = {}
  for _, s in ipairs(signals) do
    local k = string.lower(s.name) .. "|" .. s.kind
    if best[k] == s then out[#out + 1] = s end
  end
  return out
end

function ns.GetLinks(id)
  local db = ns.db
  if db and db.links and db.links[id] then return db.links[id] end
  return ns.Links[id]
end
