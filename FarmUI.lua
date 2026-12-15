-- GoldOracle: farm ranking window.
local _, ns = ...

local win, list, detail, startBtn, mineBtn
local onlyMine = true
local sortKey, sortDesc = "gph", true
local RISK_NAMES = { "low", "some", "high" }

local function riskText(r)
  local C = ns.C
  return ({ C.good .. "low|r", C.warn .. "some|r", C.bad .. "high|r" })[r or 1]
end

local function srcLabel(v)
  if v.measuredHours >= 0.2 then return string.format("%syou %.1fh|r", ns.C.good, v.measuredHours) end
  if v.priced >= 0.8 then return ns.C.text .. "AH prices|r" end
  return ns.C.muted .. "estimate|r"
end

local function showDetail(v)
  if not v then detail:SetText(ns.C.muted .. "Click a farm to see what it earns and why. Right-click for options.|r"); return end
  local f, C = v.farm, ns.C
  local lines = {
    string.format("%s%s|r  %s- %s, level %d+%s|r", C.accent, f.name, C.muted, f.zone, f.level or 1,
      f.prof and ("  needs " .. f.prof) or ""),
    string.format("%s%s|r per hour  %s(coin %s + items %s)  PvP risk %s  uptime %.0f%%  next week %s/h|r",
      C.text, ns.Money(v.perHour), C.muted, ns.Money(v.raw), ns.Money(v.items), riskText(f.risk), v.uptime * 100, ns.Money(v.forecast)),
  }
  for i = 1, math.min(4, #v.parts) do
    local p = v.parts[i]
    local slow = (p.liq and p.liq < 0.5) and ("  " .. C.warn .. "market can only take part of this|r") or ""
    lines[#lines + 1] = string.format("   %.1f x %s = %s/h  %s(%s)|r%s", p.qty, p.name, ns.Money(p.value), C.muted,
      p.src == "ah" and "auction" or (p.src == "vendor" and "vendor" or "estimated price"), slow)
  end
  if f.note then lines[#lines + 1] = C.muted .. f.note .. "|r" end
  detail:SetText(table.concat(lines, "\n"))
end

local SORTERS = {
  gph  = function(a, b) return a.perHour > b.perHour end,
  name = function(a, b) return a.farm.name < b.farm.name end,
  zone = function(a, b) return a.farm.zone < b.farm.zone end,
  risk = function(a, b) return (a.farm.risk or 1) < (b.farm.risk or 1) end,
  next = function(a, b) return a.forecast > b.forecast end,
}

local function build()
  win = ns.Window("GoldOracleFarms", "farms", "best farms by gold per hour")
  local top = win.top
  local W = ns.WIN_W - 24
  list = ns.RowList(win, 12, top, W, {
    rows = 13, icon = true,
    cols = {
      { key = "name", label = "Farm", w = 260, sort = true },
      { key = "zone", label = "Zone", w = 170, sort = true },
      { key = "gph", label = "Gold / hour", w = 110, justify = "RIGHT", sort = true },
      { key = "next", label = "Next week", w = 100, justify = "RIGHT", sort = true },
      { key = "risk", label = "PvP risk", w = 70, sort = true },
      { key = "src", label = "Data", w = 90 },
    },
    onSort = function(key)
      if sortKey == key then sortDesc = not sortDesc else sortKey, sortDesc = key, (key == "gph" or key == "next") end
      ns.RefreshFarmUI()
    end,
    onSelect = function(it) showDetail(it.data); ns.RefreshFarmUI() end,
    tip = function(it, tt)
      local v = it.data
      tt:AddLine(" ")
      tt:AddLine(string.format("%s/h now, %s/h next week", ns.Money(v.perHour), ns.Money(v.forecast)), 1, 1, 1)
      for i = 1, math.min(3, #v.parts) do
        tt:AddLine(string.format("%.1f x %s = %s/h", v.parts[i].qty, v.parts[i].name, ns.Money(v.parts[i].value)), 0.8, 0.8, 0.8)
      end
    end,
    menu = function(it)
      local f = it.data.farm
      local running = ns.SessionInfo()
      return {
        { text = running and "Stop the running session" or "Start farming session here",
          func = function() if running then ns.FarmStop() else ns.FarmStart(f.key) end end },
        { text = "Price-check this farm's drops", func = function()
          local ids = {}
          for _, p in ipairs(it.data.parts) do ids[#ids + 1] = p.id end
          ns.ScanIDs(ids, "Checking " .. f.name)
        end },
        { text = "Print chat command", func = function() ns.Print("/go farm start " .. f.key) end },
      }, f.name
    end,
  })

  local panel = ns.Panel(win)
  panel:SetPoint("TOPLEFT", 12, top - list:Height() - 8); panel:SetPoint("BOTTOMRIGHT", -12, 46)
  detail = ns.Text(panel)
  detail:SetPoint("TOPLEFT", 10, -8); detail:SetPoint("BOTTOMRIGHT", -10, 8)
  detail:SetJustifyH("LEFT"); detail:SetJustifyV("TOP"); detail:SetSpacing(3)

  mineBtn = ns.Button(win, "", 140, 26, nil, "Filter", "Only farms for your class and gathering skills, or all of them.")
  mineBtn:SetPoint("BOTTOMLEFT", 12, 12)
  mineBtn:SetScript("OnClick", function() onlyMine = not onlyMine; ns.RefreshFarmUI() end)

  local scan = ns.Button(win, "Price-check drops", 150, 26, nil, "Price-check drops",
    "Searches the auction house for everything your farms drop, so gold per hour uses live prices.")
  scan:SetPoint("LEFT", mineBtn, "RIGHT", 8, 0)
  scan:SetScript("OnClick", function() ns.ScanWatchlist(true) end)

  startBtn = ns.Button(win, "", 170, 26, "primary", "Farming session",
    "Counts coin, loot and deaths while you farm. Your results replace the estimates over time.")
  startBtn:SetPoint("BOTTOMRIGHT", -12, 12)
  startBtn:SetScript("OnClick", function()
    local sel = list:GetSelected()
    if ns.SessionInfo() then ns.FarmStop()
    elseif sel then ns.FarmStart(sel.data.farm.key)
    else ns.Print("Click a farm first.") end
  end)
end

function ns.RefreshFarmUI()
  if not win or not win:IsShown() then return end
  local ranked = ns.RankFarms(onlyMine)
  local sorter = SORTERS[sortKey] or SORTERS.gph
  table.sort(ranked, function(a, b) if sortDesc then return sorter(a, b) else return sorter(b, a) end end)
  local items = {}
  for _, v in ipairs(ranked) do
    local main = v.parts[1]
    items[#items + 1] = {
      key = v.farm.key, data = v, title = v.farm.name,
      icon = main and ns.ItemIcon(main.id) or "Interface\\Icons\\INV_Misc_Coin_02",
      cols = { name = v.farm.name, zone = v.farm.zone, gph = ns.C.text .. ns.Money(v.perHour) .. "|r",
        next = ns.C.muted .. ns.Money(v.forecast) .. "|r", risk = riskText(v.farm.risk), src = srcLabel(v) },
    }
  end
  if not list.selected and items[1] then list.selected = items[1].key end
  list:SetItems(items, "No farms match your class and gathering skills. Click 'Show all farms'.")
  list:SetSortMark(sortKey, sortDesc)
  local sel = list:GetSelected()
  showDetail(sel and sel.data)
  mineBtn:SetText(onlyMine and "Show all farms" or "Show my farms")
  local s = ns.SessionInfo()
  startBtn:SetText(s and "Stop session" or "Start session")
end

function ns.ToggleFarms()
  if not win then build() end
  if win:IsShown() then win:Hide() else win:Show(); ns.RefreshFarmUI() end
end
