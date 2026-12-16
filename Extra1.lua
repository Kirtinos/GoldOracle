-- GoldOracle: holidays from the in-game calendar (Darkmoon Faire, Winter Veil, ...).
-- They go on GoldOracle's event calendar with their real start and end, and holidays
-- that move prices push the forecast for their items: demand builds before the start,
-- holds while it runs, eases off after. Other holidays are shown but move nothing.
-- (This was spare file 1: updates never add files, so a /reload is always enough.)
local _, ns = ...
ns.spareLoaded = (ns.spareLoaded or 0) + 1   -- lets Core.lua check the spares loaded

local DAY = 86400

-- Holiday -> what it moves. Matched on words in the calendar's title (any language
-- the client shows in English; other languages simply match nothing and move nothing).
-- peak: price change at the height of the holiday; ramp: how early demand starts.
ns.HolidayEffects = {
  { words = { "darkmoon" }, label = "Darkmoon Faire", peak = 0.06, ramp = 3 * DAY,
    -- ticket turn-ins: crafted from these leathers and bars, or these beast drops
    ids = { 2318, 2319, 4234, 4304, 8170, 2840, 2841, 3575, 3860, 12359,
            5134, 11407, 4582, 5117, 11404, 19933 } },
  { words = { "winter veil", "winterveil" }, label = "Feast of Winter Veil", peak = 0.10, ramp = 2 * DAY,
    ids = { 6889 } },          -- Small Egg: Egg Nog and the cookies for Greatfather Winter
}

local function effectFor(title)
  local l = string.lower(title or "")
  for _, h in ipairs(ns.HolidayEffects) do
    for _, w in ipairs(h.words) do if l:find(w, 1, true) then return h end end
  end
end

local function epoch(ct)
  if type(ct) ~= "table" or not ct.year then return nil end
  return time({ year = ct.year, month = ct.month, day = ct.monthDay or ct.day, hour = ct.hour or 0, min = ct.minute or 0 })
end

-- Read holidays for this month and next from the game's calendar. The calendar only
-- has data after it's been asked for (C_Calendar.OpenCalendar, done at login); the
-- answer arrives with CALENDAR_UPDATE_EVENT_LIST, which calls this again.
local lastRead = 0
function ns.ReadGameCalendar(force)
  local C = C_Calendar
  if not (C and C.GetNumDayEvents and C.GetDayEvent and C.SetAbsMonth and C.GetMonthInfo) then return 0 end
  local nowT = GetTime and GetTime() or 0
  if not force and nowT - lastRead < 60 then return 0 end
  lastRead = nowT
  local ok, found = pcall(function()
    local shown = C.GetMonthInfo(0)                      -- the month the calendar window shows
    local today = date("*t", ns.Now())
    C.SetAbsMonth(today.month, today.year)
    local out, seen = {}, {}
    for offset = 0, 1 do
      local info = C.GetMonthInfo(offset)
      for day = 1, (info and info.numDays or 31) do
        for i = 1, (C.GetNumDayEvents(offset, day) or 0) do
          local ev = C.GetDayEvent(offset, day, i)
          if ev and ev.calendarType == "HOLIDAY" and ev.title then
            local t0, t1 = epoch(ev.startTime), epoch(ev.endTime)
            local key = ev.title .. "|" .. tostring(t0)
            if t0 and not seen[key] then
              seen[key] = true
              out[#out + 1] = { title = ev.title, t = t0, endT = (t1 and t1 > t0) and t1 or nil }
            end
          end
        end
      end
    end
    if shown and shown.month then C.SetAbsMonth(shown.month, shown.year) end   -- put the window back
    return out
  end)
  if not ok or type(found) ~= "table" then return 0 end
  return ns.SaveCalendarHolidays(found)
end

-- Replace the holidays read last time with this read (dates can move), keep the rest.
function ns.SaveCalendarHolidays(list)
  if #list == 0 then return 0 end
  local kept = {}
  for _, e in ipairs(ns.db.events) do if not e.cal then kept[#kept + 1] = e end end
  local moving = 0
  for _, h in ipairs(list) do
    local fx = effectFor(h.title)
    kept[#kept + 1] = { name = h.title, t = h.t, endT = h.endT, kind = "holiday", cal = true, auto = true,
      line = "From the in-game calendar", items = fx and fx.ids or nil, peak = fx and fx.peak or 0,
      ramp = fx and fx.ramp or nil }
    if fx then moving = moving + 1 end
  end
  table.sort(kept, function(a, b) return a.t < b.t end)
  ns.db.events = kept
  ns.db.calendarRead = ns.Now()
  if ns.RefreshEventsUI then ns.RefreshEventsUI() end
  return #list, moving
end

-- At login: ask the game for calendar data (quietly; no window opens).
function ns.RequestGameCalendar()
  if C_Calendar and C_Calendar.OpenCalendar then pcall(C_Calendar.OpenCalendar) end
  ns.ReadGameCalendar(true)
end
