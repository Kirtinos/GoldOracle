-- GoldOracle: items named in a blue post or a Wowhead article are watched closely.
-- During the first day after the post, if the price moves 5% or more the way the post
-- said, the post's effect on the forecast counts double. After that first day the
-- forecast "locks in": the doubling stops, and the effect keeps the size it had (so
-- the prediction is graded a week later from where it stood). None of this shows as
-- its own number: the forecast's usual % just includes it.
local _, ns = ...
ns.spareLoaded = (ns.spareLoaded or 0) + 1   -- lets Core.lua check the spares loaded

local DAY = 86400
ns.WATCH_CONFIRM = 0.05     -- how far the price must move the predicted way
ns.WATCH_BOOST = 2          -- how much more the post counts once it does

-- What to say when it happens (chat on by default, sound off; both in Settings).
local function announce(s, moved)
  local o = ns.db.opts or {}
  local name = ns.ItemName(s.id) or s.name or "?"
  if o.watchChat ~= false then
    ns.Print(string.format("%s is %s as the post said (%+.0f%% since): %s", name,
      s.dir < 0 and "|cffff6b6bfalling|r" or "|cff66e07arising|r", moved * 100, s.src or "blue post"))
  end
  if o.watchSound and PlaySound then
    local kit = SOUNDKIT and (SOUNDKIT.RAID_WARNING or SOUNDKIT.READY_CHECK)
    if kit then pcall(PlaySound, kit, "Master") end
  end
end

-- Check every watched item. Returns how many confirmed and how many locked this time.
function ns.UpdateWatched(now)
  now = now or ns.Now()
  local confirmed, locked, changed = 0, 0, false
  for _, s in ipairs(ns.db.signals or {}) do
    if s.watch and not s.locked and s.id and s.t then
      local age = now - s.t
      if age <= DAY and not s.boost then
        local p0 = ns.PriceAt and ns.PriceAt(s.id, s.t, 24 * 3600)
        local cur = ns.CurrentPrice and ns.CurrentPrice(s.id)
        if p0 and p0 > 0 and cur and cur > 0 then
          local moved = cur / p0 - 1
          -- dir is the price's direction: -1 = expected to fall
          if moved * s.dir >= ns.WATCH_CONFIRM then
            s.boost, s.confirmedT = ns.WATCH_BOOST, now
            confirmed, changed = confirmed + 1, true
            announce(s, moved)
          end
        end
      elseif age > DAY then
        -- lock in: the effect keeps its size from here, nothing multiplies it any more
        if s.boost then s.mag = s.mag * s.boost; s.boost = nil end
        s.locked = true
        locked, changed = locked + 1, true
      end
    end
  end
  if changed and ns.ClearCache then ns.ClearCache() end
  return confirmed, locked
end

-- Posts read by older versions gave every item the same small effect. Read their saved
-- lines again with today's rules, so an item the post names gets its bigger effect too.
-- They count as already locked (their first day is past, or is used up now).
function ns.RescoreAnnounceSignals()
  if not ns.ParseAnnouncement then return 0 end
  local n = 0
  for _, s in ipairs(ns.db.signals or {}) do
    if s.kind == "announce" and not s.watch and s.id and (s.line or s.src) then
      local best
      local text = (s.line and s.line ~= "") and s.line or s.src
      for _, x in ipairs(ns.ParseAnnouncement(text, s.src, s.t)) do     -- the title is read too
        if x.id == s.id and x.dir == s.dir and x.watch and (not best or x.mag * x.conf > best.mag * best.conf) then best = x end
      end
      if best and best.mag * best.conf > s.mag * s.conf then
        local trust = (s.src and s.src:lower():find("wowhead", 1, true)) and 0.7 or 1
        s.mag, s.conf, s.reason, s.watch = best.mag, best.conf * trust, best.reason, true
        if ns.Now() - (s.t or 0) > DAY then s.locked = true end
        n = n + 1
      end
    end
  end
  if n > 0 and ns.ClearCache then ns.ClearCache() end
  return n
end

-- v0.19.2 made named items' effects bigger: size the ones already saved again (keeping
-- whether the price confirmed them and whether they're locked in).
function ns.ResizeWatchedSignals()
  if not ns.ParseAnnouncement then return 0 end
  local n = 0
  for _, s in ipairs(ns.db.signals or {}) do
    if s.kind == "announce" and s.watch and s.id then
      local text = (s.line and s.line ~= "") and s.line or s.src
      for _, x in ipairs(ns.ParseAnnouncement(text, s.src, s.t)) do
        if x.id == s.id and x.dir == s.dir and x.watch and x.mag > s.mag / ((s.locked and s.confirmedT) and 2 or 1) then
          s.mag = x.mag * ((s.locked and s.confirmedT) and ns.WATCH_BOOST or 1)
          n = n + 1
          break
        end
      end
    end
  end
  if n > 0 and ns.ClearCache then ns.ClearCache() end
  return n
end

-- Check on login, every 5 minutes, and whenever a price comes in for a watched item.
local f = CreateFrame("Frame")
f:RegisterEvent("PLAYER_LOGIN")
f:SetScript("OnEvent", function()
  if not ns.db then return end
  if not ns.db.rescore1 then
    local n = ns.RescoreAnnounceSignals()
    ns.db.rescore1 = true
    if n > 0 then ns.Print(n .. " item(s) named in posts now get a bigger, watched effect.") end
  end
  if not ns.db.resize2 then
    ns.ResizeWatchedSignals()
    ns.db.resize2 = true
  end
  ns.UpdateWatched()
  if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(300, function() ns.UpdateWatched() end) end
end)

-- New market data in: check straight away rather than at the next 5-minute tick.
if ns.LoadMarket then
  local load = ns.LoadMarket
  ns.LoadMarket = function(...)
    local a, b, c = load(...)
    if ns.db then ns.UpdateWatched() end
    return a, b, c
  end
end
