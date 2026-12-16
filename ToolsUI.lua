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
    { key = "name", label = "Recipe", w = 196 }, { key = "advice", label = "Advice", w = 180 },
    { key = "cost", label = "Mats", w = 80, justify = "RIGHT" }, { key = "value", label = "Sells for", w = 80, justify = "RIGHT" },
    { key = "profit", label = "Profit", w = 80, justify = "RIGHT" }, { key = "next", label = "Next week", w = 80, justify = "RIGHT" },
    { key = "can", label = "Can make", w = 62, justify = "RIGHT" } },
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

local function hexColor(h)
  h = tostring(h or "ffffff")
  return { (tonumber(h:sub(1, 2), 16) or 255) / 255, (tonumber(h:sub(3, 4), 16) or 255) / 255, (tonumber(h:sub(5, 6), 16) or 255) / 255, 1 }
end

local function showDetail()
  local c = ns.C
  local d = selected and selected.data
  if sub == "crafting" and d then
    local e = d.eval
    local rows = {}
    local mats = {}
    for id, q in pairs(d.rec.reagents or {}) do
      local p, how = ns.BuyPrice(id)
      local have = ns.CountOwned and ns.CountOwned(id) or nil
      mats[#mats + 1] = string.format("%d × %s %s· %s%s|r%s", q, nameOf(id), c.muted, p and ns.Money(p * q) or "no price",
        how == "vendor" and " (vendor)" or "", have and (have >= q and string.format(" %shave %d|r", c.good, have) or string.format(" %sneed %d|r", c.bad, q - have)) or "")
    end
    for i = 1, #mats, 2 do rows[#rows + 1] = { i == 1 and "materials" or nil, "muted", mats[i] .. (mats[i + 1] and ("    " .. mats[i + 1]) or "") } end
    if e.perDay then rows[#rows + 1] = { "market", "accent2", string.format("The result sells about %s a day", ns.Short(e.perDay)) } end
    rows[#rows + 1] = { "who", "muted", table.concat(d.chars, ", ") }
    detail:Show({
      itemID = d.rec.out, name = d.rec.name,
      badge = e.noOutput and "no price" or string.upper(e.advice or "?"), badgeRole = e.noOutput and "muted" or hexColor(e.color),
      line = string.format("Materials %s %s»|r sells for %s %s· after the 5%% AH cut|r %s each", ns.Money(e.cost), c.muted,
        e.value and ns.Money(e.value) or "?", c.muted, e.profit and ((e.profit >= 0 and c.good .. "+" or c.bad .. "-") .. ns.Money(math.abs(e.profit)) .. "|r") or "?"),
      rows = rows,
      sideTitle = "Next week", sideText = e.profitFc and (string.format("Profit %s %s", e.profitFc >= (e.profit or 0) and "grows to" or "drops to",
        (e.profitFc >= 0 and c.good .. "+" or c.bad .. "-") .. ns.Money(math.abs(e.profitFc)) .. "|r")) or (c.muted .. "No forecast for it yet.|r"),
    })
  elseif d and selected.itemID then
    detail:Show({ itemID = selected.itemID, name = selected.title, line = c.muted .. (HELP[sub] or "") .. "|r" })
  elseif sub == "enchanting" then
    detail:Show({ help = c.muted .. HELP[sub] .. "|r\n\nTrade chat line below: click it, Ctrl+A, Ctrl+C, then paste in /2." })
  else
    detail:Show({ help = c.muted .. (HELP[sub] or "") .. "|r" })
  end
end

local tiles = {}
local function refreshTiles()
  local c = ns.C
  local best, recipes, chars = nil, 0, {}
  for _, r in ipairs(ns.ModuleOn("crafting") and ns.CraftList() or {}) do
    recipes = recipes + 1
    for _, ch in ipairs(r.chars or {}) do chars[ch] = true end
    if r.eval and r.eval.profit and (not best or r.eval.profit > best.eval.profit) then best = r end
  end
  tiles.craft.value:SetText(best and ((best.eval.profit >= 0 and c.good .. "+" or c.bad .. "-") .. ns.Money(math.abs(best.eval.profit)) .. "|r") or c.muted .. "—|r")
  tiles.craft.sub:SetText(best and (best.rec.name .. ((best.eval.canMake or 0) > 0 and (" · " .. best.eval.canMake .. " ready") or "")) or "turn on Crafting, open your professions")
  local ready, total, names = 0, 0, {}
  for _, cd in ipairs(ns.ModuleOn("cooldowns") and ns.CooldownList() or {}) do
    total = total + 1
    if cd.ready then ready = ready + 1; if #names < 2 then names[#names + 1] = cd.name .. " on " .. cd.char end end
  end
  tiles.cds.value:SetText(string.format("%d%s of %d|r", ready, c.muted, total))
  tiles.cds.sub:SetText(#names > 0 and table.concat(names, " · ") or (total > 0 and "none ready right now" or "no cooldowns found yet"))
  local n, today = #(ns.db.alerts or {}), 0
  local from = ns.Now() - 86400
  for _, a in ipairs(ns.db.alerts or {}) do if (a.fired or 0) >= from then today = today + 1 end end
  tiles.alerts.value:SetText(n .. c.muted .. " active|r")
  tiles.alerts.sub:SetText(today > 0 and (today .. " triggered today") or "checked on every scan")
  local nc = 0; for _ in pairs(chars) do nc = nc + 1 end
  tiles.recipes.value:SetText(tostring(recipes))
  tiles.recipes.sub:SetText(nc > 0 and ("on " .. nc .. (nc == 1 and " character" or " characters")) or "open each profession window once")
end

function ns.RefreshToolsUI()
  if not win or not win:IsShown() then return end
  if not sub or not ns.ModuleOn(sub) then sub = firstEnabled(); selected = nil end
  for _, s in ipairs(SUBS) do subBtns[s.key]:SetShown(ns.ModuleOn(s.key)) end
  win.seg:Relayout()
  win.seg:Select(sub)
  if ns.ModuleOn("cooldowns") then
    local ready = 0
    for _, cd in ipairs(ns.CooldownList()) do if cd.ready then ready = ready + 1 end end
    win.seg:SetCount("cooldowns", ready)
  end
  if ns.ModuleOn("alerts") then win.seg:SetCount("alerts", #ns.db.alerts) end
  for k, l in pairs(lists) do l.frame:SetShown(k == sub) end
  for key, cs in pairs(controls) do for _, w in ipairs(cs) do w:SetShown(key == sub) end end
  refreshTiles()
  win.footer:Set({ { dot = "good", text = "Prices from your latest scans" }, { text = "Turn modules on or off in Settings" } }, "Right-click a row for more")
  if not sub then
    detail:Show({ help = "All tool modules are off. Click Settings in the header to turn some on." })
    return
  end
  local items = itemsFor(sub)
  -- crafting advice as a coloured badge
  if sub == "crafting" then
    for _, it in ipairs(items) do
      local e = it.data.eval
      it.cols.advice = e.noOutput and { badge = "no price", color = "muted" } or { badge = e.advice or "?", color = hexColor(e.color) }
    end
  end
  lists[sub]:SetItems(items, EMPTY[sub])
  if sub == "enchanting" then
    controls.enchanting.line:SetText(ns.EnchantTradeLine() or "")
    controls.enchanting.tip:SetText(tostring(ns.db.opts.enchantTip or 15))
  end
  showDetail()
end

local function build()
  win = ns.Window("GoldOracleTools", "tools", "optional tools")
  local top = win.top
  local gap = 8
  local w = (ns.WIN_W - 24 - gap * 3) / 4
  local th = 74
  tiles.craft = ns.Tile(win, 12, top, w, "Best craft right now", "good", th)
  tiles.cds = ns.Tile(win, 12 + (w + gap), top, w, "Cooldowns ready", "accent", th)
  tiles.alerts = ns.Tile(win, 12 + (w + gap) * 2, top, w, "Price alerts", "accent2", th)
  tiles.recipes = ns.Tile(win, 12 + (w + gap) * 3, top, w, "Recipes known", "muted", th)
  tiles.craft:SetScript("OnClick", function() if ns.ModuleOn("crafting") then sub = "crafting"; ns.RefreshToolsUI() end end)
  tiles.cds:SetScript("OnClick", function() if ns.ModuleOn("cooldowns") then sub = "cooldowns"; ns.RefreshToolsUI() end end)
  tiles.alerts:SetScript("OnClick", function() if ns.ModuleOn("alerts") then sub = "alerts"; ns.RefreshToolsUI() end end)

  local y = top - th - 10
  local segItems = {}
  for _, s in ipairs(SUBS) do segItems[#segItems + 1] = { key = s.key, label = s.label } end
  win.seg = ns.Seg(win, segItems, function(k) sub = k; selected = nil; ns.RefreshToolsUI() end, { h = 32, pad = 26 })
  win.seg:SetPoint("TOPLEFT", 12, y)
  subBtns = win.seg.btns

  lists = {}
  for _, s in ipairs(SUBS) do
    local key = s.key
    lists[key] = ns.RowList(win, 12, y - 40, ns.WIN_W - 24, {
      rows = 7, icon = true, cols = COLS[key],
      onSelect = function(it) selected = it; showDetail() end,
      menu = function(it)
        local e = {}
        if key == "alerts" then
          e[#e + 1] = { text = "Remove this alert", func = function() ns.RemoveAlert(it.index); selected = nil end }
        end
        if it.itemID then
          e[#e + 1] = { text = "Explain the forecast", func = function() SlashCmdList.GOLDORACLE("explain " .. it.itemID) end }
          if ns.Predict then e[#e + 1] = { text = "Price chart", func = function() ns.ShowChart(ns.Predict(it.itemID)) end } end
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

  local BOT = ns.FOOT_H + 10
  detail = ns.DetailPanel(win)
  detail:SetPoint("TOPLEFT", 12, y - 40 - lists.crafting:Height() - 12)
  detail:SetPoint("BOTTOMRIGHT", -12, BOT + 66)

  controls = { crafting = {}, cooldowns = {}, alerts = {}, enchanting = {} }
  for _, k in ipairs({ "crafting", "cooldowns" }) do
    local b = ns.Button(win, "Refresh", 110, 30)
    b:FitWidth(30)
    b:SetPoint("BOTTOMLEFT", 12, BOT)
    b:SetScript("OnClick", function() if k == "cooldowns" then ns.CheckItemCooldowns() end; ns.RefreshToolsUI() end)
    table.insert(controls[k], b)
  end
  local pc = ns.Button(win, "Price-check materials", 190, 30, "primary", "Price-check materials",
    "Searches every material and result of your recipes on the auction house.")
  pc:FitWidth(30)
  pc:SetPoint("LEFT", controls.crafting[1], "RIGHT", 6, 0)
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
  local itemL = ns.Text(win, "GoldOracleFont_Small"); itemL:SetPoint("BOTTOMLEFT", 14, BOT + 36); itemL:SetText("ITEM (NAME, ID OR SHIFT-CLICK)")
  local item = ns.EditBox(win, 280, 30); item:SetPoint("BOTTOMLEFT", 12, BOT)
  local priceL = ns.Text(win, "GoldOracleFont_Small"); priceL:SetPoint("BOTTOMLEFT", 304, BOT + 36); priceL:SetText("PRICE (11G, 2G50S)")
  local price = ns.EditBox(win, 110, 30); price:SetPoint("LEFT", item, "RIGHT", 10, 0)
  local function add(op)
    local id = ns.ItemFromArg(item:GetText() or "")
    local copper = ns.ParseMoney(price:GetText())
    if not id or not copper then ns.Print("Enter an item (name, ID or shift-click) and a price like 11g or 2g50s."); return end
    ns.AddAlert(id, op, copper); item:SetText(""); price:SetText("")
  end
  local under = ns.Button(win, "Alert under", 110, 30, "primary"); under:SetPoint("LEFT", price, "RIGHT", 10, 0)
  under:SetScript("OnClick", function() add("<") end)
  local over = ns.Button(win, "Alert over", 110, 30); over:SetPoint("LEFT", under, "RIGHT", 6, 0)
  over:SetScript("OnClick", function() add(">") end)
  local rm = ns.Button(win, "Remove selected", 140, 30); rm:SetPoint("BOTTOMRIGHT", -12, BOT)
  rm:SetScript("OnClick", function() if selected and selected.index then ns.RemoveAlert(selected.index); selected = nil end end)
  controls.alerts = { itemL, item, priceL, price, under, over, rm }
  if hooksecurefunc and ChatEdit_InsertLink then
    hooksecurefunc("ChatEdit_InsertLink", function(link) if item:HasFocus() and link then item:SetText(link) end end)
  end

  -- enchanting: fee % and the copyable trade line
  local tipLabel = ns.Text(win, "GoldOracleFont_Small")
  tipLabel:SetPoint("BOTTOMLEFT", 14, BOT + 44); tipLabel:SetText("YOUR FEE (% OF MATERIALS, MIN 1G)")
  local tip = ns.EditBox(win, 60, 28); tip:SetPoint("LEFT", tipLabel, "RIGHT", 10, 0)
  tip:SetScript("OnEnterPressed", function(self)
    local v = tonumber(self:GetText())
    if v and v >= 0 then ns.db.opts.enchantTip = v end
    self:ClearFocus(); ns.RefreshToolsUI()
  end)
  local line = ns.EditBox(win, ns.WIN_W - 24, 30); line:SetPoint("BOTTOMLEFT", 12, BOT)
  line:HookScript("OnEditFocusGained", function(self) self:HighlightText() end)
  controls.enchanting = { tipLabel, tip, line }
  controls.enchanting.tip, controls.enchanting.line = tip, line
end

function ns.ToggleTools()
  if not ns.AnyToolModule() then ns.Print("Turn on a tool module first: click Settings in the header, or /go modules."); return end
  if not win then build() end
  if win:IsShown() then win:Hide() else win:Show(); ns.RefreshToolsUI() end
end

-- for tests and the layout preview: select the n-th row of the open sub-tab
function ns.ToolsSelect(n)
  local L = sub and lists[sub]
  local it = L and L.items[n or 1]
  if it then L.selected = it.key; L:Refresh(); selected = it; showDetail() end
end

function ns.OpenTool(key)
  if not ns.ModuleOn(key) then ns.Print("That module is off. Turn it on: /go module " .. key .. " on"); return end
  sub = key; selected = nil
  if not win then build() end
  if not win:IsShown() then win:Show() end
  ns.RefreshToolsUI()
end
