-- GoldOracle: event calendar. Upcoming events push demand for related items up
-- before the event and let it ease off after. The weekly raid reset is built in.
local _, ns = ...

local DAY = 86400
-- What each kind of event moves, and how much at its peak.
ns.EventKinds = {
  raid   = { label = "Raid / new tier", peak = 0.08, cats = { flask = true, potion = true, elixir = true, elemental = true } },
  fire   = { label = "Fire raid", peak = 0.15, ids = { 7068, 7077, 7078, 13457 } },
  launch = { label = "Launch / new phase", peak = 0.10, cats = { herb = true, ore = true, bar = true, cloth = true, leather = true } },
  custom = { label = "Custom", peak = 0.10 },
  holiday = { label = "Holiday (in-game calendar)", peak = 0 },   -- items and size set per holiday (Extra1.lua)
}
local RAMP_BEFORE, FADE_AFTER = 7 * DAY, 3 * DAY

local function affects(ev, id)
  local k = ns.EventKinds[ev.kind] or ns.EventKinds.custom
  if ev.items then for _, i in ipairs(ev.items) do if i == id then return true end end end
  if k.ids then for _, i in ipairs(k.ids) do if i == id then return true end end end
  local info = ns.Items[id]
  return info and k.cats and k.cats[info.cat] or false
end

-- Demand shape around an event: rises over 7 days (or ev.ramp), peaks at the event, fades
-- over 3. An event with an end (holidays) stays at its peak until it ends, then fades.
local function shape(t, ev)
  local T = ev.t
  local E = ev.endT or T
  local ramp = ev.ramp or RAMP_BEFORE
  if t <= T - ramp or t >= E + FADE_AFTER then return 0 end
  if t <= T then return (t - (T - ramp)) / ramp end
  if t <= E then return 1 end
  return 1 - (t - E) / FADE_AFTER
end

-- Weekly raid reset (EU Wednesday 05:00 CET / US Tuesday 07:00 PST): a small, regular bump.
local function nextReset(now)
  local hrs = ns.HoursSinceReset(now)
  return now - hrs * 3600 + 7 * DAY
end

function ns.UpcomingEvents(now)
  now = now or ns.Now()
  local list = {}
  for _, ev in ipairs(ns.db.events) do
    if (ev.endT or ev.t) > now - FADE_AFTER then list[#list + 1] = ev end
  end
  if ns.db.opts.raidResetEvent ~= false then
    local r = nextReset(now)
    list[#list + 1] = { name = "Weekly raid reset", t = r, kind = "raid", weekly = true }
    list[#list + 1] = { name = "Weekly raid reset", t = r - 7 * DAY, kind = "raid", weekly = true }
  end
  table.sort(list, function(a, b) return a.t < b.t end)
  return list
end

-- Expected price change for an item from events, between now and now + days.
-- Skips the weekly reset when the statistical model already learned the weekly pattern.
function ns.EventEffect(id, days, hasSeason)
  local now = ns.Now()
  local total, names = 0, {}
  for _, ev in ipairs(ns.UpcomingEvents(now)) do
    if affects(ev, id) and not (ev.weekly and hasSeason) then
      local k = ns.EventKinds[ev.kind] or ns.EventKinds.custom
      local peak = ev.weekly and 0.03 or (ev.peak or k.peak)
      local d = peak * (shape(now + days * DAY, ev) - shape(now, ev))
      if math.abs(d) > 0.002 then
        total = total + d
        if not ev.weekly or not names[ev.name] then names[#names + 1] = ev.name; names[ev.name] = true end
      end
    end
  end
  return total, names
end

-- "2026-12-20" or "2026-12-20 18:00" in your local time.
function ns.ParseDate(s)
  local y, mo, d, h, mi = (s or ""):match("^(%d%d%d%d)%-(%d%d?)%-(%d%d?)%s*(%d*):?(%d*)")
  if not y then return nil end
  return time({ year = tonumber(y), month = tonumber(mo), day = tonumber(d),
    hour = tonumber(h) or 12, min = tonumber(mi) or 0 })
end

function ns.AddEvent(name, t, kind, items)
  table.insert(ns.db.events, { name = name, t = t, kind = kind, items = items })
  table.sort(ns.db.events, function(a, b) return a.t < b.t end)
  ns.Print(string.format("Event added: %s on %s (%s).", name, date("%a %d %b %H:%M", t), (ns.EventKinds[kind] or {}).label or kind))
  if ns.RefreshEventsUI then ns.RefreshEventsUI() end
  if ns.RefreshUI then ns.RefreshUI() end
end

-- /go event add 2026-12-20 raid Molten Core opens  |  /go event list  |  /go event remove 2
function ns.EventCommand(rest)
  local sub, args = rest:match("^(%S*)%s*(.-)$")
  if sub == "add" then
    local ds, kind, name = args:match("^(%d+%-%d+%-%d+)%s+(%a+)%s*(.*)$")
    local t = ns.ParseDate(ds)
    if not t or not ns.EventKinds[kind] then
      ns.Print("Usage: /go event add 2026-12-20 raid|fire|launch|custom <name>")
      return
    end
    ns.AddEvent(name ~= "" and name or ns.EventKinds[kind].label, t, kind)
  elseif sub == "remove" then
    local i = tonumber(args)
    local ev = i and table.remove(ns.db.events, i)
    if ev then ns.Print("Removed event: " .. ev.name) end
    if ns.RefreshEventsUI then ns.RefreshEventsUI() end
  else
    local list = ns.UpcomingEvents()
    for i, ev in ipairs(ns.db.events) do
      ns.Print(string.format("%d. %s - %s (%s)", i, date("%a %d %b %H:%M", ev.t), ev.name, (ns.EventKinds[ev.kind] or {}).label or ev.kind))
    end
    for _, ev in ipairs(list) do
      if ev.weekly and ev.t > ns.Now() then ns.Print("   " .. date("%a %d %b %H:%M", ev.t) .. " - Weekly raid reset (built in)") end
    end
    if #ns.db.events == 0 then ns.Print("No events of your own. Add one: /go event add 2026-12-20 launch Hardcore") end
  end
end

-- Calendar window -----------------------------------------------------------------------
local dlg, listText, nameBox, dateBox, itemsBox, kindBtns, chosenKind, resetChk
function ns.RefreshEventsUI()
  if not dlg or not dlg:IsShown() then return end
  local lines = {}
  for i, ev in ipairs(ns.db.events) do
    lines[#lines + 1] = string.format("%d. %s  |cffffffff%s|r  |cff9aa0ac%s%s|r", i, date("%a %d %b %H:%M", ev.t), ev.name,
      (ns.EventKinds[ev.kind] or {}).label or ev.kind, ev.auto and ", from a blue post (/go event remove " .. i .. " if wrong)" or "")
  end
  if #lines == 0 then lines[1] = "|cff9aa0acNo events of your own yet.|r" end
  for _, r in ipairs(ns.Roadmap or {}) do
    lines[#lines + 1] = string.format("   |cff9aa0ac%s (announced, no date):|r %s", r.when, r.what)
  end
  for _, ev in ipairs(ns.UpcomingEvents()) do
    if ev.weekly and ev.t > ns.Now() then
      lines[#lines + 1] = string.format("   %s  Weekly raid reset |cff9aa0ac(built in)|r", date("%a %d %b %H:%M", ev.t))
    end
  end
  listText:SetText(table.concat(lines, "\n"))
  for k, b in pairs(kindBtns) do if k == chosenKind then b:LockHighlight() else b:UnlockHighlight() end end
  resetChk:SetChecked(ns.db.opts.raidResetEvent ~= false)
end

function ns.ToggleEvents()
  if not dlg then
    dlg = CreateFrame("Frame", "GoldOracleEvents", UIParent, "BackdropTemplate")
    dlg:SetSize(520, 380); dlg:SetPoint("CENTER"); ns.Backdrop(dlg, ns.Skin.bg)
    dlg:SetFrameStrata("FULLSCREEN_DIALOG")
    dlg:SetMovable(true); dlg:EnableMouse(true); dlg:RegisterForDrag("LeftButton")
    dlg:SetScript("OnDragStart", dlg.StartMoving); dlg:SetScript("OnDragStop", dlg.StopMovingOrSizing)
    tinsert(UISpecialFrames, "GoldOracleEvents")
    local t = dlg:CreateFontString(nil, "OVERLAY", "GoldOracleFont_Title"); t:SetPoint("TOPLEFT", 12, -10); t:SetText("Event calendar")
    local close = ns.Button(dlg, "x", 22, 20); close:SetPoint("TOPRIGHT", -6, -6)
    close:SetScript("OnClick", function() dlg:Hide() end)
    listText = dlg:CreateFontString(nil, "OVERLAY", "GoldOracleFont_Body")
    listText:SetPoint("TOPLEFT", 14, -34); listText:SetWidth(490); listText:SetJustifyH("LEFT"); listText:SetSpacing(3)
    resetChk = CreateFrame("CheckButton", nil, dlg, "UICheckButtonTemplate")
    resetChk:SetPoint("BOTTOMLEFT", 10, 118)
    resetChk:SetScript("OnClick", function(self) ns.db.opts.raidResetEvent = self:GetChecked() and true or false; ns.RefreshEventsUI() end)
    local rl = dlg:CreateFontString(nil, "OVERLAY", "GoldOracleFont_Body"); rl:SetPoint("LEFT", resetChk, "RIGHT", 2, 0)
    rl:SetText("Weekly raid resets (consumables pick up before reset)")
    local function box(w, x, y, label)
      local l = dlg:CreateFontString(nil, "OVERLAY", "GoldOracleFont_Label"); l:SetPoint("BOTTOMLEFT", x, y + 22); l:SetText(label)
      local e = CreateFrame("EditBox", nil, dlg, "InputBoxTemplate")
      e:SetSize(w, 20); e:SetPoint("BOTTOMLEFT", x + 4, y); e:SetAutoFocus(false)
      e:SetScript("OnEscapePressed", e.ClearFocus); e:SetScript("OnEnterPressed", e.ClearFocus)
      return e
    end
    nameBox = box(200, 12, 76, "Name")
    dateBox = box(130, 230, 76, "Date (YYYY-MM-DD HH:MM)")
    itemsBox = box(360, 12, 42, "Items, custom only (names or IDs, comma separated)")
    kindBtns, chosenKind = {}, "raid"
    for _, k in ipairs({ "raid", "fire", "launch", "custom" }) do
      local b = ns.Button(dlg, ns.EventKinds[k].label:match("^(%S+)"), 60, 20)
      kindBtns[k] = b
      b:SetScript("OnClick", function() chosenKind = k; ns.RefreshEventsUI() end)
    end
    -- lay the kind buttons out in a 2x2 grid
    kindBtns.raid:SetPoint("BOTTOMLEFT", 384, 98); kindBtns.fire:SetPoint("BOTTOMLEFT", 448, 98)
    kindBtns.launch:SetPoint("BOTTOMLEFT", 384, 74); kindBtns.custom:SetPoint("BOTTOMLEFT", 448, 74)
    local add = ns.Button(dlg, "Add event", 110, 22); add:SetPoint("BOTTOMRIGHT", -12, 10)
    add:SetBackdropBorderColor(1, 0.82, 0.2, 1)
    add:SetScript("OnClick", function()
      local tm = ns.ParseDate(dateBox:GetText())
      if not tm then ns.Print("Date must look like 2026-12-20 or 2026-12-20 18:00"); return end
      local items
      if chosenKind == "custom" then
        items = {}
        for part in string.gmatch(itemsBox:GetText() or "", "[^,]+") do
          local id = ns.ItemFromArg(part:gsub("^%s+", ""):gsub("%s+$", ""))
          if id then items[#items + 1] = id end
        end
        if #items == 0 then ns.Print("Add at least one item for a custom event."); return end
      end
      local name = nameBox:GetText()
      ns.AddEvent(name ~= "" and name or ns.EventKinds[chosenKind].label, tm, chosenKind, items)
      nameBox:SetText(""); dateBox:SetText(""); itemsBox:SetText("")
    end)
    local hint = dlg:CreateFontString(nil, "OVERLAY", "GoldOracleFont_Muted")
    hint:SetPoint("BOTTOMLEFT", 14, 16); hint:SetText("Remove an event: /go event remove <number>")
    dlg:Hide()
  end
  if dlg:IsShown() then dlg:Hide() else dlg:Show(); ns.RefreshEventsUI() end
end
