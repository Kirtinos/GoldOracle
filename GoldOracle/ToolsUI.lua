-- GoldOracle: the "Tools" tab. Only appears when at least one tool module is on,
-- and only shows sub-tabs for the modules you switched on.
local _, ns = ...

local ROWS, ROW_H = 16, 18
local SUBS = {
  { key = "crafting",   label = "Crafting" },
  { key = "cooldowns",  label = "Cooldowns" },
  { key = "alerts",     label = "Price alerts" },
  { key = "enchanting", label = "Enchanting" },
}
local win, subBtns, rows, detail, controls
local sub, selected

local function nameOf(id) return ns.ItemName(id) or ("item " .. tostring(id)) end
local function col(c, t) return "|cff" .. c .. t .. "|r" end

local function firstEnabled()
  for _, s in ipairs(SUBS) do if ns.ModuleOn(s.key) then return s.key end end
end

-- Row content per sub-tab --------------------------------------------------------------
local function buildRows()
  local list = {}
  if sub == "crafting" then
    for _, r in ipairs(ns.CraftList()) do
      local e = r.eval
      local text
      if e.noOutput then
        text = string.format("%s  |cff999999no price for the result yet|r", r.rec.name)
      else
        text = string.format("%s  %s  cost %s -> %s  %s%s",
          col(e.color or "ffffff", "[" .. (e.advice or "?") .. "]"), r.rec.name, ns.Money(e.cost), ns.Money(e.value or 0),
          (e.profit or 0) >= 0 and col("40ff40", "+" .. ns.Money(e.profit or 0)) or col("ff5050", "-" .. ns.Money(-(e.profit or 0))),
          (e.canMake and e.canMake > 0) and col("999999", "  (you can make " .. e.canMake .. ")") or "")
      end
      list[#list + 1] = { text = text, data = r }
    end
  elseif sub == "cooldowns" then
    local now = ns.Now()
    for _, cd in ipairs(ns.CooldownList()) do
      list[#list + 1] = { data = cd, text = string.format("%s  %s  %s%s",
        cd.ready and col("40ff40", "READY") or col("999999", ns.FmtLeft(cd.readyAt - now)),
        cd.char, cd.name,
        cd.profit and ("  " .. (cd.profit >= 0 and col("40ff40", "+" .. ns.Money(cd.profit)) or col("ff5050", "-" .. ns.Money(-cd.profit)))) or "") }
    end
  elseif sub == "alerts" then
    for i, a in ipairs(ns.db.alerts) do
      local cur = ns.CurrentPrice(a.id)
      list[#list + 1] = { index = i, data = a, text = string.format("%d. %s %s %s   |cff999999now %s|r",
        i, nameOf(a.id), a.op == "<" and "under" or "over", ns.Money(a.price), ns.Money(cur)) }
    end
  elseif sub == "enchanting" then
    for _, e in ipairs(ns.EnchantList()) do
      list[#list + 1] = { data = e, text = e.missing and string.format("%s  |cffff9933price-check the materials|r", e.short)
        or string.format("%s  mats %s, charge |cffffffff%s|r (fee %s)", e.short, ns.Money(e.cost), ns.Money(e.price), ns.Money(e.fee)) }
    end
  end
  return list
end

local EMPTY = {
  crafting = "No recipes yet. Open each profession window once on each character.",
  cooldowns = "No cooldowns yet. Open your Alchemy, Tailoring or Leatherworking window once (Salt Shaker is found in your bags).",
  alerts = "No alerts. Type an item and a price below, or: /go alert Black Lotus < 11g",
  enchanting = "No enchants known. Open your Enchanting window once (on your enchanter).",
}
local HELP = {
  crafting = "Profit = what the result sells for after the 5% cut, minus materials at current prices. Next week uses the forecasts.",
  cooldowns = "Alerts you in chat when one comes ready. Profit uses current prices of materials and result.",
  alerts = "Checked on every scan and search, and on the market data at login. Each alert repeats at most every 30 minutes.",
  enchanting = "Enchants can't go on the auction house in Forever: sell them in trade chat. Price = materials + your fee.",
}

local function showDetail()
  local lines = { "|cffaaaaaa" .. (HELP[sub] or "") .. "|r" }
  local d = selected and selected.data
  if sub == "crafting" and d then
    local e = d.eval
    lines[#lines + 1] = " "
    lines[#lines + 1] = "|cffffd100" .. d.rec.name .. "|r  (" .. table.concat(d.chars, ", ") .. ")"
    for id, q in pairs(d.rec.reagents or {}) do
      local p, how = ns.BuyPrice(id)
      lines[#lines + 1] = string.format("   %d x %s  %s%s", q, nameOf(id), p and ns.Money(p * q) or "no price",
        how == "vendor" and " (vendor)" or "")
    end
    if e.profitFc then lines[#lines + 1] = string.format("Next week: %s%s per craft", e.profitFc >= 0 and "+" or "-", ns.Money(math.abs(e.profitFc))) end
    local sell = e.perDay and string.format("Result sells ~%s/day", ns.Short(e.perDay))
    if sell then lines[#lines + 1] = sell end
  elseif sub == "enchanting" then
    lines[#lines + 1] = " "
    lines[#lines + 1] = "Trade chat line (click the box, Ctrl+A, Ctrl+C, then paste in /2):"
  end
  detail:SetText(table.concat(lines, "\n"))
end

function ns.RefreshToolsUI()
  if not win or not win:IsShown() then return end
  if not sub or not ns.ModuleOn(sub) then sub = firstEnabled(); selected = nil end
  local x = 12
  for _, s in ipairs(SUBS) do
    local b = subBtns[s.key]
    if ns.ModuleOn(s.key) then
      b:ClearAllPoints(); b:SetPoint("TOPLEFT", x, win.top); b:Show(); x = x + 124
      if s.key == sub then b:LockHighlight() else b:UnlockHighlight() end
    else b:Hide() end
  end
  if not sub then
    for _, r in ipairs(rows) do r:Hide() end
    detail:SetText("All tool modules are off. Click Modules in the header to turn some on.")
    for _, c in pairs(controls) do for _, w in ipairs(c) do w:Hide() end end
    return
  end
  local list = buildRows()
  for i, r in ipairs(rows) do
    local item = list[i]
    if item then
      r.item = item
      r.text:SetText((selected and selected.data == item.data) and ("> " .. item.text) or item.text)
      r:Show()
    elseif i == 1 then
      r.item = nil; r.text:SetText("|cff999999" .. EMPTY[sub] .. "|r"); r:Show()
    else r:Hide() end
  end
  for key, c in pairs(controls) do for _, w in ipairs(c) do w:SetShown(key == sub) end end
  if sub == "enchanting" then
    controls.enchanting.line:SetText(ns.EnchantTradeLine() or "")
    controls.enchanting.tip:SetText(tostring(ns.db.opts.enchantTip or 15))
  end
  showDetail()
end

local function build()
  win = ns.Window("GoldOracleTools", "tools", "optional tools")
  local top = win.top
  subBtns = {}
  for _, s in ipairs(SUBS) do
    local b = ns.Button(win, s.label, 120, 22)
    b:SetScript("OnClick", function() sub = s.key; selected = nil; ns.RefreshToolsUI() end)
    subBtns[s.key] = b
  end
  rows = {}
  for i = 1, ROWS do
    local r = CreateFrame("Button", nil, win)
    r:SetSize(ns.WIN_W - 28, ROW_H); r:SetPoint("TOPLEFT", 14, top - 30 - (i - 1) * ROW_H)
    r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    if i % 2 == 0 then
      local stripe = r:CreateTexture(nil, "BACKGROUND"); stripe:SetAllPoints(); stripe:SetColorTexture(1, 1, 1, 0.03)
    end
    r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.text:SetPoint("LEFT", 4, 0); r.text:SetWidth(ns.WIN_W - 36); r.text:SetJustifyH("LEFT"); r.text:SetWordWrap(false)
    r:SetScript("OnClick", function(self) if self.item then selected = self.item; ns.RefreshToolsUI() end end)
    rows[i] = r
  end
  detail = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  detail:SetPoint("TOPLEFT", 14, top - 38 - ROWS * ROW_H); detail:SetPoint("RIGHT", -14, 0)
  detail:SetJustifyH("LEFT"); detail:SetJustifyV("TOP")

  controls = { crafting = {}, cooldowns = {}, alerts = {}, enchanting = {} }
  -- crafting / cooldowns: refresh
  for _, k in ipairs({ "crafting", "cooldowns" }) do
    local b = ns.Button(win, "Refresh", 100, 22); b:SetPoint("BOTTOMLEFT", 12, 10)
    b:SetScript("OnClick", function() if k == "cooldowns" then ns.CheckItemCooldowns() end; ns.RefreshToolsUI() end)
    table.insert(controls[k], b)
  end
  local pc = ns.Button(win, "Price-check materials", 160, 22); pc:SetPoint("BOTTOMLEFT", 118, 10)
  pc:SetScript("OnClick", function()
    local ids = {}
    for _, r in ipairs(ns.CraftList()) do
      ids[r.rec.out] = true
      for id in pairs(r.rec.reagents or {}) do ids[id] = true end
    end
    ns.ScanIDs(ids, "Crafting price check")
  end)
  table.insert(controls.crafting, pc)

  -- alerts: item box, price box, under/over, remove
  local function editbox(w)
    local e = CreateFrame("EditBox", nil, win, "InputBoxTemplate")
    e:SetSize(w, 20); e:SetAutoFocus(false)
    e:SetScript("OnEscapePressed", e.ClearFocus); e:SetScript("OnEnterPressed", e.ClearFocus)
    return e
  end
  local item = editbox(220); item:SetPoint("BOTTOMLEFT", 18, 12)
  local price = editbox(80); price:SetPoint("LEFT", item, "RIGHT", 10, 0)
  local function add(op)
    local id = ns.ItemFromArg(item:GetText() or "")
    local copper = ns.ParseMoney(price:GetText())
    if not id or not copper then ns.Print("Enter an item (name, ID or shift-click) and a price like 11g or 2g50s."); return end
    ns.AddAlert(id, op, copper); item:SetText(""); price:SetText("")
  end
  local under = ns.Button(win, "Alert under", 100, 22); under:SetPoint("LEFT", price, "RIGHT", 8, 0)
  under:SetScript("OnClick", function() add("<") end)
  local over = ns.Button(win, "Alert over", 100, 22); over:SetPoint("LEFT", under, "RIGHT", 6, 0)
  over:SetScript("OnClick", function() add(">") end)
  local rm = ns.Button(win, "Remove selected", 130, 22); rm:SetPoint("BOTTOMRIGHT", -12, 10)
  rm:SetScript("OnClick", function() if selected and selected.index then ns.RemoveAlert(selected.index); selected = nil end end)
  controls.alerts = { item, price, under, over, rm }
  if hooksecurefunc and ChatEdit_InsertLink then
    hooksecurefunc("ChatEdit_InsertLink", function(link) if item:HasFocus() and link then item:SetText(link) end end)
  end

  -- enchanting: fee % and the copyable trade line
  local tipLabel = win:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  tipLabel:SetPoint("BOTTOMLEFT", 14, 42); tipLabel:SetText("Your fee (% of materials, min 1g):")
  local tip = editbox(40); tip:SetPoint("LEFT", tipLabel, "RIGHT", 10, 0)
  tip:SetScript("OnEnterPressed", function(self)
    local v = tonumber(self:GetText())
    if v and v >= 0 then ns.db.opts.enchantTip = v end
    self:ClearFocus(); ns.RefreshToolsUI()
  end)
  local line = editbox(ns.WIN_W - 40); line:SetPoint("BOTTOMLEFT", 18, 12)
  line:SetScript("OnEditFocusGained", function(self) self:HighlightText() end)
  controls.enchanting = { tipLabel, tip, line }
  controls.enchanting.tip, controls.enchanting.line = tip, line
end

function ns.ToggleTools()
  if not ns.AnyToolModule() then ns.Print("Turn on a tool module first: click Modules in the header, or /go modules."); return end
  if not win then build() end
  if win:IsShown() then win:Hide() else win:Show(); ns.RefreshToolsUI() end
end

function ns.OpenTool(key)
  if not ns.ModuleOn(key) then ns.Print("That module is off. Turn it on: /go module " .. key .. " on"); return end
  sub = key; selected = nil
  if not win then build() end
  if not win:IsShown() then win:Show() end
  ns.RefreshToolsUI()
end
