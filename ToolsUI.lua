-- GoldOracle: the "Tools" tab. Only appears when at least one tool module is on,
-- and only shows sub-tabs for the modules you switched on.
local _, ns = ...

local SUBS = {
  { key = "crafting",   label = "Crafting" },
  { key = "cooldowns",  label = "Cooldowns" },
  { key = "alerts",     label = "Price alerts" },
  { key = "enchanting", label = "Enchanting" },
}
local win, subBtns, lists, detail, controls
local sub, selected

local function nameOf(id) return ns.ItemName(id) or ("item " .. tostring(id)) end

local function firstEnabled()
  for _, s in ipairs(SUBS) do if ns.ModuleOn(s.key) then return s.key end end
end

local function signed(v)
  local c = ns.C
  if not v then return c.muted .. "-|r" end
  return v >= 0 and (c.good .. "+" .. ns.Money(v) .. "|r") or (c.bad .. "-" .. ns.Money(-v) .. "|r")
end

-- Row content per sub-tab --------------------------------------------------------------
local function itemsFor(key)
  local c, items = ns.C, {}
  if key == "crafting" then
    for _, r in ipairs(ns.CraftList()) do
      local e = r.eval
      items[#items + 1] = { key = r.rid, itemID = r.rec.out, data = r, title = r.rec.name, cols = {
        name = r.rec.name,
        advice = e.noOutput and (c.muted .. "no price for the result|r") or ("|cff" .. (e.color or "ffffff") .. (e.advice or "?") .. "|r"),
        cost = ns.Money(e.cost), value = e.value and ns.Money(e.value) or c.muted .. "-|r",
        profit = signed(e.profit), next = signed(e.profitFc),
        can = (e.canMake and e.canMake > 0) and (c.text .. e.canMake .. "|r") or c.muted .. "0|r",
      } }
    end
  elseif key == "cooldowns" then
    local now = ns.Now()
    for _, cd in ipairs(ns.CooldownList()) do
      items[#items + 1] = { key = cd.char .. cd.key, itemID = cd.out, data = cd, title = cd.name, cols = {
        name = cd.name, char = cd.char,
        left = cd.ready and (c.good .. "READY|r") or (c.muted .. ns.FmtLeft(cd.readyAt - now) .. "|r"),
        profit = signed(cd.profit),
      } }
    end
  elseif key == "alerts" then
    for i, a in ipairs(ns.db.alerts) do
      local cur = ns.CurrentPrice(a.id)
      local hit = cur and ((a.op == "<" and cur < a.price) or (a.op == ">" and cur > a.price))
      items[#items + 1] = { key = "al" .. i, itemID = a.id, index = i, data = a, title = nameOf(a.id), cols = {
        name = nameOf(a.id), rule = (a.op == "<" and "under " or "over ") .. ns.Money(a.price),
        now = cur and ((hit and c.good or c.text) .. ns.Money(cur) .. "|r") or c.muted .. "no price|r",
      } }
    end
  elseif key == "enchanting" then
    for _, e in ipairs(ns.EnchantList()) do
      items[#items + 1] = { key = e.rid, data = e, title = e.short, icon = "Interface\\Icons\\Trade_Engraving", cols = {
        name = e.short, mats = e.missing and (c.warn .. "price-check mats|r") or ns.Money(e.cost),
        price = e.missing and "" or (c.text .. ns.Money(e.price) .. "|r"), fee = c.muted .. ns.Money(e.fee) .. "|r",
      } }
    end
  end
  return items
end

local COLS = {
  crafting = {
    { key = "name", label = "Recipe", w = 220 }, { key = "advice", label = "Advice", w = 230 },
    { key = "cost", label = "Mats", w = 80, justify = "RIGHT" }, { key = "value", label = "Sells for", w = 80, justify = "RIGHT" },
    { key = "profit", label = "Profit", w = 80, justify = "RIGHT" }, { key = "next", label = "Next week", w = 80, justify = "RIGHT" },
    { key = "can", label = "Can make", w = 60, justify = "RIGHT" } },
  cooldowns = {
    { key = "name", label = "Cooldown", w = 300 }, { key = "char", label = "Character", w = 160 },
    { key = "left", label = "Ready in", w = 120, justify = "RIGHT" }, { key = "profit", label = "Profit per use", w = 120, justify = "RIGHT" } },
  alerts = {
    { key = "name", label = "Item", w = 300 }, { key = "rule", label = "Alert when", w = 200 },
    { key = "now", label = "Now", w = 120, justify = "RIGHT" } },
  enchanting = {
    { key = "name", label = "Enchant", w = 320 }, { key = "mats", label = "Materials", w = 120, justify = "RIGHT" },
    { key = "price", label = "Charge", w = 110, justify = "RIGHT" }, { key = "fee", label = "Your fee", w = 100, justify = "RIGHT" } },
}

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
  local c = ns.C
  local lines = { c.muted .. (HELP[sub] or "") .. "|r" }
  local d = selected and selected.data
  if sub == "crafting" and d then
    local e = d.eval
    lines[#lines + 1] = " "
    lines[#lines + 1] = c.accent .. d.rec.name .. "|r  " .. c.muted .. "(" .. table.concat(d.chars, ", ") .. ")|r"
    for id, q in pairs(d.rec.reagents or {}) do
      local p, how = ns.BuyPrice(id)
      lines[#lines + 1] = string.format("   %d x %s  %s%s", q, nameOf(id), p and ns.Money(p * q) or "no price",
        how == "vendor" and " (vendor)" or "")
    end
    local sell = e.perDay and string.format("Result sells ~%s/day", ns.Short(e.perDay))
    if sell then lines[#lines + 1] = sell end
  elseif sub == "enchanting" then
    lines[#lines + 1] = "Trade chat line below: click it, Ctrl+A, Ctrl+C, then paste in /2."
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
      b:ClearAllPoints(); b:SetPoint("TOPLEFT", x, win.top); b:Show(); x = x + 134
      if s.key == sub then b:LockHighlight() else b:UnlockHighlight() end
    else b:Hide() end
  end
  for k, l in pairs(lists) do l.frame:SetShown(k == sub) end
  for key, cs in pairs(controls) do for _, w in ipairs(cs) do w:SetShown(key == sub) end end
  if not sub then
    detail:SetText("All tool modules are off. Click Settings in the header to turn some on.")
    return
  end
  lists[sub]:SetItems(itemsFor(sub), EMPTY[sub])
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
    local b = ns.Button(win, s.label, 130, 28, "tab")
    b:SetScript("OnClick", function() sub = s.key; selected = nil; ns.RefreshToolsUI() end)
    subBtns[s.key] = b
  end

  lists = {}
  for _, s in ipairs(SUBS) do
    local key = s.key
    lists[key] = ns.RowList(win, 12, top - 36, ns.WIN_W - 24, {
      rows = 11, icon = true, cols = COLS[key],
      onSelect = function(it) selected = it; showDetail() end,
      menu = function(it)
        local e = {}
        if key == "alerts" then
          e[#e + 1] = { text = "Remove this alert", func = function() ns.RemoveAlert(it.index); selected = nil end }
        end
        if it.itemID then
          e[#e + 1] = { text = "Explain the forecast", func = function() SlashCmdList.GOLDORACLE("explain " .. it.itemID) end }
          if ns.ModuleOn("alerts") and key ~= "alerts" then
            local cur = ns.CurrentPrice(it.itemID)
            if cur then e[#e + 1] = { text = "Alert if it drops 10%", func = function() ns.AddAlert(it.itemID, "<", math.floor(cur * 0.9)) end } end
          end
        end
        return e, it.title
      end,
    })
    lists[key].frame:Hide()
  end

  local panel = ns.Panel(win)
  panel:SetPoint("TOPLEFT", 12, top - 36 - lists.crafting:Height() - 6); panel:SetPoint("BOTTOMRIGHT", -12, 84)
  detail = ns.Text(panel)
  detail:SetPoint("TOPLEFT", 10, -8); detail:SetPoint("BOTTOMRIGHT", -10, 8)
  detail:SetJustifyH("LEFT"); detail:SetJustifyV("TOP"); detail:SetSpacing(3)

  controls = { crafting = {}, cooldowns = {}, alerts = {}, enchanting = {} }
  for _, k in ipairs({ "crafting", "cooldowns" }) do
    local b = ns.Button(win, "Refresh", 110, 26)
    b:SetPoint("BOTTOMLEFT", 12, 12)
    b:SetScript("OnClick", function() if k == "cooldowns" then ns.CheckItemCooldowns() end; ns.RefreshToolsUI() end)
    table.insert(controls[k], b)
  end
  local pc = ns.Button(win, "Price-check materials", 190, 26, "primary", "Price-check materials",
    "Searches every material and result of your recipes on the auction house.")
  pc:SetPoint("BOTTOMLEFT", 128, 12)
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
  local itemL = ns.Text(win, "GoldOracleFont_Label"); itemL:SetPoint("BOTTOMLEFT", 14, 50); itemL:SetText("Item (name, ID or shift-click)")
  local item = ns.EditBox(win, 280, 26); item:SetPoint("BOTTOMLEFT", 12, 12)
  local priceL = ns.Text(win, "GoldOracleFont_Label"); priceL:SetPoint("BOTTOMLEFT", 304, 50); priceL:SetText("Price (11g, 2g50s)")
  local price = ns.EditBox(win, 110, 26); price:SetPoint("LEFT", item, "RIGHT", 10, 0)
  local function add(op)
    local id = ns.ItemFromArg(item:GetText() or "")
    local copper = ns.ParseMoney(price:GetText())
    if not id or not copper then ns.Print("Enter an item (name, ID or shift-click) and a price like 11g or 2g50s."); return end
    ns.AddAlert(id, op, copper); item:SetText(""); price:SetText("")
  end
  local under = ns.Button(win, "Alert under", 110, 26, "primary"); under:SetPoint("LEFT", price, "RIGHT", 10, 0)
  under:SetScript("OnClick", function() add("<") end)
  local over = ns.Button(win, "Alert over", 110, 26); over:SetPoint("LEFT", under, "RIGHT", 6, 0)
  over:SetScript("OnClick", function() add(">") end)
  local rm = ns.Button(win, "Remove selected", 140, 26); rm:SetPoint("BOTTOMRIGHT", -12, 12)
  rm:SetScript("OnClick", function() if selected and selected.index then ns.RemoveAlert(selected.index); selected = nil end end)
  controls.alerts = { itemL, item, priceL, price, under, over, rm }
  if hooksecurefunc and ChatEdit_InsertLink then
    hooksecurefunc("ChatEdit_InsertLink", function(link) if item:HasFocus() and link then item:SetText(link) end end)
  end

  -- enchanting: fee % and the copyable trade line
  local tipLabel = ns.Text(win, "GoldOracleFont_Label")
  tipLabel:SetPoint("BOTTOMLEFT", 14, 52); tipLabel:SetText("Your fee (% of materials, min 1g):")
  local tip = ns.EditBox(win, 60, 26); tip:SetPoint("LEFT", tipLabel, "RIGHT", 10, 0)
  tip:SetScript("OnEnterPressed", function(self)
    local v = tonumber(self:GetText())
    if v and v >= 0 then ns.db.opts.enchantTip = v end
    self:ClearFocus(); ns.RefreshToolsUI()
  end)
  local line = ns.EditBox(win, ns.WIN_W - 24, 26); line:SetPoint("BOTTOMLEFT", 12, 12)
  line:HookScript("OnEditFocusGained", function(self) self:HighlightText() end)
  controls.enchanting = { tipLabel, tip, line }
  controls.enchanting.tip, controls.enchanting.line = tip, line
end

function ns.ToggleTools()
  if not ns.AnyToolModule() then ns.Print("Turn on a tool module first: click Settings in the header, or /go modules."); return end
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
