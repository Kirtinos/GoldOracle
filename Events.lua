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

ns.EventAffects = affects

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
local dlg, cards, nameBox, dateBox, itemsBox, itemsLabel, kindSeg, chosenKind, resetTg, moreText
local KIND_ROLE = { holiday = "accent2", raid = "accent", fire = "bad", launch = "good", custom = "muted" }
local EFFECT = {
  raid = "Flasks, potions, elixirs and elementals up", fire = "Fire resistance materials up",
  launch = "Herbs, ore, bars, cloth and leather up", custom = "Your chosen items up",
}

local function countdown(ev, now)
  local s, e = ev.t, ev.endT or ev.t
  if s <= now and e >= now then return "now", "bad" end
  local d = (s - now) / DAY
  if d < 1 and date("%d", s) == date("%d", now) then return "today", "good" end
  if d < 2 then return "tomorrow", "good" end
  return "in " .. math.floor(d + 0.5) .. " days", "muted"
end

local function eventCard(parent)
  local c = ns.Panel(parent, { radius = 12 })
  c:SetHeight(56)
  c.stripe = CreateFrame("Frame", nil, c); c.stripe:SetSize(8, 36); c.stripe:SetPoint("LEFT", 14, 0)
  c.stripe.box = ns.Box(c.stripe, { radius = 4, fill = "accent" })
  c.name = ns.Text(c, "GoldOracleFont_Header"); c.name:SetPoint("TOPLEFT", 34, -10); c.name:SetPoint("TOPRIGHT", -110, -10)
  c.name:SetJustifyH("LEFT"); c.name:SetWordWrap(false)
  c.line = ns.Text(c, "GoldOracleFont_Muted"); c.line:SetPoint("TOPLEFT", 34, -31); c.line:SetPoint("TOPRIGHT", -110, -31)
  c.line:SetJustifyH("LEFT"); c.line:SetWordWrap(false)
  c.badge = CreateFrame("Frame", nil, c); c.badge:SetSize(80, 20); c.badge:SetPoint("RIGHT", -14, 0)
  c.badge.box = ns.Box(c.badge, { radius = 10, fill = "sel", border = "selBorder" })
  c.badge.text = ns.Text(c.badge, "GoldOracleFont_Small"); c.badge.text:SetPoint("CENTER")
  c:EnableMouse(true)
  c:SetScript("OnMouseUp", function(self, btn)
    if btn == "RightButton" and self.index then
      local i = self.index
      ns.Menu({ { text = "Remove this event", func = function()
        local ev = table.remove(ns.db.events, i)
        if ev then ns.Print("Removed event: " .. ev.name) end
        ns.RefreshEventsUI()
        if ns.RefreshUI then ns.RefreshUI() end
      end } }, self.evName)
    end
  end)
  return c
end

function ns.RefreshEventsUI()
  if not dlg or not dlg:IsShown() then return end
  local now = ns.Now()
  local C = ns.C
  local list = {}
  for i, ev in ipairs(ns.db.events) do
    if (ev.endT or ev.t) >= now then list[#list + 1] = { ev = ev, index = i } end
  end
  if ns.db.opts.raidResetEvent ~= false then
    local r = nextReset(now)
    list[#list + 1] = { ev = { name = "Weekly raid reset", t = r, kind = "reset", weekly = true } }
  end
  for _, rm in ipairs(ns.Roadmap or {}) do
    list[#list + 1] = { ev = { name = rm.what, kind = "custom", roadmap = rm.when, t = math.huge } }
  end
  table.sort(list, function(a, b) return a.ev.t < b.ev.t end)
  for i, card in ipairs(cards) do
    local it = list[i]
    if it then
      local ev = it.ev
      local role = ev.weekly and "muted" or (KIND_ROLE[ev.kind] or "muted")
      card.stripe.box:SetFill(role)
      local src = ev.weekly and "built in" or (ev.roadmap and "announced" or (ev.kind == "holiday" and "calendar" or (ev.auto and "blue post" or "your event")))
      card.name:SetText(ev.name .. " " .. C.muted .. "· " .. src .. "|r")
      local when
      if ev.roadmap then when = ev.roadmap
      elseif ev.endT then
        when = (ev.t <= now) and ("until " .. date("%a %d %b", ev.endT)) or (date("%a %d %b", ev.t) .. " – " .. date("%a %d %b", ev.endT))
      else when = date("%a %d %b %H:%M", ev.t) end
      local effect = ev.weekly and "Consumables sell best the evening before" or (ev.line or EFFECT[ev.kind])
      if ev.kind == "holiday" then
        for _, h in ipairs(ns.HolidayEffects or {}) do
          for _, w in ipairs(h.words) do if string.lower(ev.name):find(w, 1, true) then effect = effect or (h.label .. ": related items up") end end
        end
        effect = effect or "Related items up"
      end
      card.line:SetText(when .. (effect and (" · " .. effect) or ""))
      local txt, brole = "no date", "muted"
      if not ev.roadmap then txt, brole = countdown(ev, now) end
      local bc = ns.Color(brole)
      card.badge.text:SetText(txt); card.badge.text:SetTextColor(bc[1], bc[2], bc[3])
      card.badge.box.opts.fill = { bc[1], bc[2], bc[3], 0.15 }; card.badge.box.opts.border = { bc[1], bc[2], bc[3], 0.55 }
      card.badge.box:Paint(); card.badge:SetWidth((card.badge.text:GetStringWidth() or 50) + 22)
      card.index, card.evName = it.index, ev.name
      card:Show()
    else
      card:Hide()
    end
  end
  moreText:SetText(#list > #cards and (C.muted .. (#list - #cards) .. " more: /go event list|r") or "")
  if #list == 0 then cards[1]:Show(); cards[1].name:SetText(C.muted .. "Nothing coming up.|r"); cards[1].line:SetText(""); cards[1].badge:Hide() end
  kindSeg:Select(chosenKind)
  itemsBox:SetShown(chosenKind == "custom"); itemsLabel:SetShown(chosenKind == "custom")
  resetTg:SetChecked(ns.db.opts.raidResetEvent ~= false)
end

function ns.ToggleEvents()
  if not dlg then
    dlg = ns.DialogFrame("GoldOracleEvents", 580, 668, "Event calendar")
    ns.Section(dlg, "Coming up", 18, -60)
    cards = {}
    for i = 1, 5 do
      local c = eventCard(dlg)
      c:SetPoint("TOPLEFT", 18, -86 - (i - 1) * 62); c:SetPoint("TOPRIGHT", dlg, "TOPRIGHT", -18, -86 - (i - 1) * 62)
      cards[i] = c
    end
    moreText = ns.Text(dlg, "GoldOracleFont_Small"); moreText:SetPoint("TOPRIGHT", -20, -62)
    local y = -86 - 5 * 62 - 2
    resetTg = ns.Toggle(dlg, function(on) ns.db.opts.raidResetEvent = on; ns.RefreshEventsUI(); if ns.RefreshUI then ns.RefreshUI() end end)
    resetTg:SetPoint("TOPLEFT", 22, y - 4)
    local rl = ns.Text(dlg, "GoldOracleFont_Body"); rl:SetPoint("LEFT", resetTg, "RIGHT", 10, 0); rl:SetText("Include weekly raid resets")
    y = y - 38
    ns.Section(dlg, "Add an event", 18, y)
    y = y - 26
    local form = ns.Panel(dlg)
    form:SetPoint("TOPLEFT", 18, y); form:SetPoint("TOPRIGHT", dlg, "TOPRIGHT", -18, y); form:SetHeight(164)
    local nl = ns.Text(form, "GoldOracleFont_Small"); nl:SetPoint("TOPLEFT", 14, -12); nl:SetText("NAME")
    nameBox = ns.EditBox(form, 330, 30); nameBox:SetPoint("TOPLEFT", 12, -28)
    local dl = ns.Text(form, "GoldOracleFont_Small"); dl:SetPoint("TOPLEFT", 356, -12); dl:SetText("DATE (YYYY-MM-DD HH:MM)")
    dateBox = ns.EditBox(form, 170, 30); dateBox:SetPoint("TOPLEFT", 354, -28)
    local kl = ns.Text(form, "GoldOracleFont_Small"); kl:SetPoint("TOPLEFT", 14, -70); kl:SetText("KIND")
    chosenKind = "raid"
    local segItems = {}
    for _, k in ipairs({ "raid", "fire", "launch", "custom" }) do
      segItems[#segItems + 1] = { key = k, label = ns.EventKinds[k].label:match("^(%S+)"):gsub("/", "") }
    end
    kindSeg = ns.Seg(form, segItems, function(k) chosenKind = k; ns.RefreshEventsUI() end, { h = 30, pad = 26 })
    kindSeg:SetPoint("TOPLEFT", 12, -86)
    itemsLabel = ns.Text(form, "GoldOracleFont_Small"); itemsLabel:SetPoint("TOPLEFT", 14, -126); itemsLabel:SetText("ITEMS")
    itemsBox = ns.EditBox(form, 300, 30); itemsBox:SetPoint("TOPLEFT", 60, -120)
    local ip = ns.Text(itemsBox, "GoldOracleFont_Muted"); ip:SetPoint("LEFT", 10, 0); ip:SetText("names or IDs, comma separated")
    itemsBox:HookScript("OnEditFocusGained", function() ip:Hide() end)
    itemsBox:HookScript("OnEditFocusLost", function(self) ip:SetShown(self:GetText() == "") end)
    local add = ns.Button(form, "Add event", 110, 30, "primary")
    add:SetPoint("BOTTOMRIGHT", -12, 14)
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
    local hint = ns.Text(dlg, "GoldOracleFont_Small")
    hint:SetPoint("BOTTOMLEFT", 20, 16); hint:SetText("Right-click an event to remove it · holidays come from the in-game calendar")
    dlg:Hide()
  end
  if dlg:IsShown() then dlg:Hide() else dlg:Show(); ns.RefreshEventsUI() end
end
