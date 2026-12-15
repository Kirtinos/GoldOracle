-- GoldOracle: farm ranking window.
local _, ns = ...

local ROWS, ROW_H = 16, 18
local RISK = { "|cff40ff40low|r", "|cffffd100some|r", "|cffff5050high|r" }
local win, rows, detail, startBtn, mineBtn, selected
local onlyMine = true

local function srcLabel(v)
  if v.measuredHours >= 0.2 then return string.format("|cff40ff40you %.1fh|r", v.measuredHours) end
  if v.priced >= 0.8 then return "|cffccccccAH prices|r" end
  return "|cff999999estimate|r"
end

local function showDetail(v)
  if not v then detail:SetText("Click a farm to see what it earns and why."); return end
  local f = v.farm
  local lines = {
    string.format("|cffffd100%s|r - %s (level %d+)%s", f.name, f.zone, f.level or 1,
      f.prof and ("  needs " .. f.prof) or ""),
    string.format("Gold per hour: |cffffffff%s|r  (coin %s + items %s), PvP risk %s, uptime %.0f%%",
      ns.Money(v.perHour), ns.Money(v.raw), ns.Money(v.items), RISK[f.risk or 1], v.uptime * 100),
    string.format("Next week, using the forecasts: %s per hour", ns.Money(v.forecast)),
  }
  for i = 1, math.min(5, #v.parts) do
    local p = v.parts[i]
    local slow = (p.liq and p.liq < 0.5) and "  |cffff9933market can only take part of this|r" or ""
    local sell = ns.SellLine and ns.SellLine(p.id)
    lines[#lines + 1] = string.format("   %.1f x %s = %s/h  |cff888888(%s%s)|r%s", p.qty, p.name, ns.Money(p.value),
      p.src == "ah" and "auction" or (p.src == "vendor" and "vendor" or "estimated price"),
      sell and (", " .. sell) or "", slow)
  end
  if f.note then lines[#lines + 1] = "|cffaaaaaa" .. f.note .. "|r" end
  lines[#lines + 1] = "|cff777777Chat command: /go farm start " .. f.key .. "|r"
  detail:SetText(table.concat(lines, "\n"))
end

local function build()
  win = ns.Window("GoldOracleFarms", "farms", "best farms by gold per hour")
  local top = win.top
  local function head(text, x, w, justify)
    local fs = win:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    fs:SetPoint("TOPLEFT", 14 + x, top - 2); fs:SetWidth(w); fs:SetJustifyH(justify or "LEFT"); fs:SetText(text)
  end
  head("#", 2, 20); head("Farm", 22, 230); head("Zone", 255, 140); head("Gold / hour", 395, 90, "RIGHT")
  head("PvP risk", 500, 60); head("Data", 570, 90)
  local rule = win:CreateTexture(nil, "ARTWORK"); rule:SetColorTexture(1, 0.82, 0.2, 0.25); rule:SetHeight(1)
  rule:SetPoint("TOPLEFT", 12, top - 16); rule:SetPoint("TOPRIGHT", -12, top - 16)

  rows = {}
  for i = 1, ROWS do
    local b = CreateFrame("Button", nil, win)
    b:SetSize(ns.WIN_W - 24, ROW_H); b:SetPoint("TOPLEFT", 12, top - 20 - (i - 1) * ROW_H)
    if i % 2 == 0 then
      local stripe = b:CreateTexture(nil, "BACKGROUND"); stripe:SetAllPoints(); stripe:SetColorTexture(1, 1, 1, 0.03)
    end
    b:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    local function col(x, w, justify)
      local fs = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
      fs:SetPoint("LEFT", x, 0); fs:SetWidth(w); fs:SetJustifyH(justify or "LEFT"); fs:SetWordWrap(false)
      return fs
    end
    b.n, b.name, b.zone, b.gph, b.risk, b.src = col(4, 20), col(24, 230), col(257, 140), col(397, 90, "RIGHT"), col(502, 60), col(572, 120)
    b:SetScript("OnClick", function(self) selected = self.value; showDetail(selected); ns.RefreshFarmUI() end)
    rows[i] = b
  end

  detail = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  detail:SetPoint("TOPLEFT", 14, top - 28 - ROWS * ROW_H)
  detail:SetPoint("RIGHT", -14, 0)
  detail:SetJustifyH("LEFT"); detail:SetJustifyV("TOP"); detail:SetHeight(0)

  mineBtn = ns.Button(win, "", 130, 22); mineBtn:SetPoint("BOTTOMLEFT", 12, 10)
  mineBtn:SetScript("OnClick", function() onlyMine = not onlyMine; ns.RefreshFarmUI() end)

  local scan = ns.Button(win, "Price-check drops", 140, 22); scan:SetPoint("LEFT", mineBtn, "RIGHT", 6, 0)
  scan:SetScript("OnClick", function() ns.ScanWatchlist(true) end)

  startBtn = ns.Button(win, "", 150, 22); startBtn:SetPoint("BOTTOMRIGHT", -12, 10)
  startBtn:SetScript("OnClick", function()
    if ns.SessionInfo() then ns.FarmStop()
    elseif selected then ns.FarmStart(selected.farm.key)
    else ns.Print("Click a farm first.") end
  end)
end

function ns.RefreshFarmUI()
  if not win or not win:IsShown() then return end
  local list = ns.RankFarms(onlyMine)
  if #list > ROWS then for i = #list, ROWS + 1, -1 do list[i] = nil end end
  detail:ClearAllPoints()
  detail:SetPoint("TOPLEFT", 14, win.top - 28 - math.max(#list, 1) * ROW_H)
  detail:SetPoint("RIGHT", -14, 0)
  for i, b in ipairs(rows) do
    local v = list[i]
    if v then
      b.value = v
      b.n:SetText(i)
      b.name:SetText(v.farm.name)
      b.zone:SetText(v.farm.zone)
      b.gph:SetText(ns.Money(v.perHour))
      b.risk:SetText(RISK[v.farm.risk or 1])
      b.src:SetText(srcLabel(v))
      b:Show()
      if selected and selected.farm.key == v.farm.key then selected = v end
    else b:Hide() end
  end
  if #list == 0 then
    detail:SetText("No farms match your class and gathering skills. Click 'Show all farms'.")
  else
    showDetail(selected or list[1])
  end
  mineBtn:SetText(onlyMine and "Show all farms" or "Show my farms")
  local s = ns.SessionInfo()
  startBtn:SetText(s and "Stop session" or "Start session")
end

function ns.ToggleFarms()
  if not win then build() end
  if win:IsShown() then win:Hide() else win:Show(); ns.RefreshFarmUI() end
end
