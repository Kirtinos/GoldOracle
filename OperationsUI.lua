-- GoldOracle: the "Operations" window and the buy / cancel buttons.
-- Every purchase and cancel is one click = one call to the game, made first thing in
-- the click handler (Forever blocks protected calls if the button changes before them).
local _, ns = ...

local TABS = { "Snipes", "Arbitrage", "Undercuts", "Resets", "Sell bags" }
local win, rows, detail, tabBtns, leftBtn, findBtn, actBtn, topBtn, setBtn
local tab, selected = 1, nil
ns.buy = nil

local function nameOf(id) return ns.ItemName(id) or ("item " .. tostring(id)) end

-- Buying ------------------------------------------------------------------------------
function ns.FindForBuy(id, maxUnit, wantQty)
  if not ns.ahOpen then ns.Print("Open the auction house first."); return end
  local cap = ns.Ceiling(id)
  if cap then maxUnit = math.min(maxUnit, ns.db.opts.bartering and math.floor(cap * 0.9) or cap) end
  ns.buy = { id = id, maxUnit = maxUnit, want = wantQty, stage = "searching" }
  local sorts = { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
  pcall(C_AuctionHouse.SendSearchQuery, C_AuctionHouse.MakeItemKey(id), sorts, true)
  ns.RefreshOperationsUI()
end

function ns.OnBuyResults(id, isCommodity)
  local b = ns.buy
  if not b or b.id ~= id or (b.stage ~= "searching" and b.stage ~= "ready") then return end
  local d = ns.depth[id]
  local cap = ns.SpendCap()
  b.commodity = isCommodity
  b.qty, b.total, b.aid = 0, 0, nil
  if d then
    if isCommodity then
      for _, r in ipairs(d.rows) do
        if not r.mine and r.p <= b.maxUnit then
          local take = r.q
          if b.want then take = math.min(take, b.want - b.qty) end
          take = math.min(take, math.floor((cap - b.total) / r.p))
          if take <= 0 then break end
          b.qty = b.qty + take; b.total = b.total + take * r.p
        end
      end
    else
      for _, r in ipairs(d.rows) do
        if not r.mine and r.p <= b.maxUnit and (r.total or r.p) <= cap then
          b.aid, b.total, b.qty = r.aid, r.total or r.p, r.q
          break
        end
      end
    end
  end
  b.stage = (b.qty > 0) and "ready" or "none"
  ns.RefreshOperationsUI()
end

function ns.OnPriceQuote(unitPrice, totalPrice)
  local b = ns.buy
  if not b or b.stage ~= "quoting" then return end
  b.quoteUnit, b.quoteTotal = unitPrice, totalPrice
  if unitPrice and unitPrice <= b.maxUnit * 1.02 and totalPrice <= ns.SpendCap() then
    b.stage = "confirm"
  else
    b.stage = "moved"
  end
  ns.RefreshOperationsUI()
end

function ns.OnPurchaseResult(ok)
  local b = ns.buy
  if b and ns.DropDeal then ns.DropDeal(b.id) end
  if b then
    ns.Print(ok and string.format("Bought %d x %s.", b.qty, nameOf(b.id)) or "Purchase failed: the listing was gone or the price changed.")
    b.stage = ok and "done" or "none"
  end
  ns.RefreshOperationsUI()
end

local function onAction()
  -- Undercuts tab: cancel the selected auction (one click, one cancel)
  if tab == 3 then
    if selected and selected.aid then
      C_AuctionHouse.CancelAuction(selected.aid)
      ns.Print("Cancel requested for " .. nameOf(selected.id) .. ". Repost at " .. ns.Money(selected.repost) .. ".")
      selected = nil
      C_Timer.After(1, ns.QueryOwned)
    end
    return
  end
  ns.BuyStep()
end

-- One step of the current purchase. Called by the action button and the hotkey.
-- Each call makes at most one call to the game, and makes it first.
function ns.BuyStep()
  local b = ns.buy
  if not b then return false end
  if b.stage == "ready" and b.commodity then
    C_AuctionHouse.StartCommoditiesPurchase(b.id, b.qty)
    b.stage = "quoting"
  elseif b.stage == "ready" and not b.commodity and b.aid then
    C_AuctionHouse.PlaceBid(b.aid, b.total)
    b.stage = "done"
    ns.Print(string.format("Bought %s for %s.", nameOf(b.id), ns.Money(b.total)))
  elseif b.stage == "confirm" then
    C_AuctionHouse.ConfirmCommoditiesPurchase(b.id, b.qty)
    b.stage = "buying"
  elseif b.stage == "moved" then
    C_AuctionHouse.CancelCommoditiesPurchase()
    b.stage = "none"
  else
    return false
  end
  if b.stage == "done" and ns.DropDeal then ns.DropDeal(b.id) end
  ns.RefreshOperationsUI()
  return true
end

-- Hotkey / "Buy top deal": find the top deal, then buy, then confirm (one step per press).
function ns.KeyAction()
  if not ns.ahOpen then ns.Print("Open the auction house first."); return end
  local b = ns.buy
  if b and (b.stage == "ready" or b.stage == "confirm" or b.stage == "moved") then ns.BuyStep(); return end
  if b and (b.stage == "searching" or b.stage == "quoting" or b.stage == "buying") then return end
  if b and (b.stage == "none" or b.stage == "done") and ns.DropDeal then ns.DropDeal(b.id) end
  local d = ns.deals[1]
  if not d then ns.Print("No deals right now. Run a snipe pass first."); return end
  tab = 1
  selected = { id = d.id, maxUnit = d.maxUnit, want = d.qty, data = d }
  ns.Print(string.format("Finding %s (%d x up to %s)... press again to buy.", d.name or nameOf(d.id), d.qty, ns.Money(d.maxUnit)))
  ns.FindForBuy(d.id, d.maxUnit, d.qty)
end

function ns.BindKey(force)
  if not (GetBindingKey and SetBinding) then return end
  if InCombatLockdown and InCombatLockdown() then return end
  if GetBindingKey("GOLDORACLE_ACTION") and not force then return end
  local cur = GetBindingAction("PAGEUP")
  if cur == "" or cur == nil or force then
    SetBinding("PAGEUP", "GOLDORACLE_ACTION")
    if SaveBindings and GetCurrentBindingSet then SaveBindings(GetCurrentBindingSet()) end
    ns.Print("Page Up = Buy top deal (find, then buy, then confirm: one step per press).")
  else
    ns.Print("Page Up is already used for " .. cur .. ". Type /go bindkey to use it for GoldOracle anyway, " ..
      "or choose a key in Key Bindings > AddOns > GoldOracle.")
  end
end

-- Global hooks for Bindings.xml
BINDING_HEADER_GOLDORACLE = "GoldOracle"
BINDING_NAME_GOLDORACLE_ACTION = "Buy top deal (press again to buy, again to confirm)"
BINDING_NAME_GOLDORACLE_SNIPE = "Snipe pass"
function GoldOracle_KeyAction() ns.KeyAction() end
function GoldOracle_KeySnipe() ns.SnipePass() end

local function actionLabel()
  if tab == 3 then return selected and "Cancel auction" or "Select an auction" , selected ~= nil end
  if tab == 5 then return "-", false end
  local b = ns.buy
  if not b or not selected or b.id ~= selected.id then return "Find it first", false end
  if b.stage == "searching" then return "Searching...", false end
  if b.stage == "none" then return "Nothing at that price", false end
  if b.stage == "ready" then return "Buy " .. b.qty .. " for " .. ns.Money(b.total), true end
  if b.stage == "quoting" then return "Getting price...", false end
  if b.stage == "confirm" then return "Confirm " .. ns.Money(b.quoteTotal), true end
  if b.stage == "moved" then return "Price moved: cancel", true end
  if b.stage == "buying" then return "Buying...", false end
  return "Done", false
end

-- Lists ------------------------------------------------------------------------------
local lists = {}
local function C() return ns.C end
local function kindTag(d)
  local c = ns.C
  if d.typo then return c.bad .. "TYPO|r" end
  if d.kind == "vendor" then return c.accent .. "vendor|r" end
  if d.kind == "disenchant" then return "|cffb57dff" .. "DE|r" end
  if d.kind == "blackwater" then return c.accent2 .. "BW|r" end
  return c.muted .. "resale|r"
end

local function selectItem(it)
  local d = it.data
  selected = { id = d.id, maxUnit = d.maxUnit, want = d.qty, aid = d.aid, repost = d.repost, data = d }
end

local function rowsFor(t)
  local c, items = ns.C, {}
  if t == 1 then
    for _, d in ipairs(ns.deals) do
      items[#items + 1] = { key = d.id .. ":" .. d.kind, itemID = d.id, data = d, title = d.name, cols = {
        name = d.name or nameOf(d.id), kind = kindTag(d),
        buy = string.format("%d x %s", d.qty, ns.Money(d.maxUnit)),
        resell = d.relist and ns.Money(d.relist) or c.muted .. "-|r",
        profit = c.good .. "+" .. ns.Money(d.profit) .. "|r",
        roi = string.format("%s%.0f%%|r", c.text, (d.roi or 0) * 100),
        days = d.days and string.format("%s~%.1fd|r", c.muted, d.days) or c.muted .. "-|r",
        note = d.crash and (c.warn .. "falling market|r") or "",
      } }
    end
  elseif t == 2 then
    for _, a in ipairs(ns.Cached("arb", 30, ns.Arbitrage)) do
      items[#items + 1] = { key = a.id .. a.dir, itemID = a.id, data = a, title = nameOf(a.id), cols = {
        name = nameOf(a.id), dir = a.dir, buy = ns.Money(a.buy), sell = ns.Money(a.sell),
        gap = string.format("%s+%.0f%%|r", c.good, a.pct * 100),
        listed = c.muted .. ns.Short(a.avail or 0) .. "|r", per = c.muted .. ns.Short(a.perDay) .. "/day|r",
      } }
    end
  elseif t == 3 then
    for _, u in ipairs(ns.Undercuts()) do
      u.maxUnit = nil
      items[#items + 1] = { key = "a" .. u.aid, itemID = u.id, data = u, title = nameOf(u.id), cols = {
        name = nameOf(u.id), qty = "x" .. u.qty, mine = ns.Money(u.mine), low = c.bad .. ns.Money(u.low) .. "|r",
        repost = c.good .. ns.Money(u.repost) .. "|r", how = c.muted .. (u.how or "") .. "|r",
      } }
    end
  elseif t == 4 then
    for _, r in ipairs(ns.Resets()) do
      items[#items + 1] = { key = "r" .. r.id, itemID = r.id, data = r, title = nameOf(r.id), cols = {
        name = nameOf(r.id), units = tostring(r.units), cost = ns.Money(r.cost), relist = ns.Money(r.relist),
        profit = c.good .. "+" .. ns.Money(r.profit) .. "|r", days = string.format("%s~%.1fd|r", c.muted, r.days),
      } }
    end
  else
    for _, sItem in ipairs(ns.BagSellList()) do
      local a = sItem.advice
      local what = a.vendor and (c.accent .. "vendor it|r") or (a.hold and (c.warn .. "hold|r, or " .. ns.Money(a.price)) or ("post at " .. ns.Money(a.price)))
      items[#items + 1] = { key = "b" .. sItem.id, itemID = sItem.id, data = sItem, title = nameOf(sItem.id), cols = {
        name = nameOf(sItem.id), count = "x" .. sItem.count, value = ns.Money(sItem.total), what = what,
        dur = c.muted .. (a.duration or "") .. "|r",
      } }
    end
  end
  return items
end

local EMPTY = {
  "No deals yet. Open the auction house and press Snipe pass (or do a full scan).",
  "No gaps above your threshold, or no market data yet (run the companion).",
  "None of your auctions are undercut (or press Check my auctions).",
  "No reset candidates. Run a Snipe pass first.",
  "Nothing sellable in your bags.",
}

local HELP = {
  "Ranked by return on gold spent and how fast it resells. Profit is after buying the cheap listings and reselling just under the next listing up, minus cut and deposit. Double-click a deal to find it.",
  "Price gaps between your faction house and Blackwater after the 15%/5% cuts. Mail between your characters takes time; never use Blackwater to move gold to yourself.",
  "Your auctions that someone has undercut. Cancel here, then repost at the suggested price.",
  "Thin markets: buy the cheap listings and relist at the normal price. Needs fresh searches (Snipe pass).",
  "What in your bags is worth selling, where, at what price and for how long.",
}

local function showDetail()
  local c = ns.C
  local lines = { c.muted .. HELP[tab] .. "|r" }
  local d = tab == 1 and selected and selected.data
  if d and d.cost then
    lines[#lines + 1] = " "
    lines[#lines + 1] = string.format("%s%s|r  buy %d for %s, profit %s%s|r (%.0f%%)", c.accent, d.name or nameOf(d.id),
      d.qty, ns.Money(d.cost), c.good, ns.Money(d.profit), (d.roi or 0) * 100)
    lines[#lines + 1] = d.why
    for _, n in ipairs(d.notes or {}) do lines[#lines + 1] = "  - " .. n end
    if d.crash then lines[#lines + 1] = c.warn .. "  - Several listings are this cheap: the price may be dropping, not a one-off mistake.|r" end
    if d.typo then lines[#lines + 1] = c.bad .. "  - Priced at a tenth or less of normal: probably a typo. Be quick.|r" end
    if d.ladder then
      local parts = {}
      for i = 1, math.min(6, #d.ladder) do parts[#parts + 1] = string.format("%s x%d", ns.Money(d.ladder[i].p), d.ladder[i].q) end
      lines[#lines + 1] = c.muted .. "Cheapest listings: " .. table.concat(parts, ", ") .. "|r"
    end
  elseif selected then
    local a = ns.PostAdvice(selected.id)
    lines[#lines + 1] = " "
    lines[#lines + 1] = c.accent .. nameOf(selected.id) .. "|r"
    local ref, src = ns.RefValue(selected.id)
    if ref then lines[#lines + 1] = "Normal price: " .. ns.Money(ref) .. " (" .. src .. ")" end
    local sell = ns.SellLine(selected.id)
    if sell then lines[#lines + 1] = "Market: " .. sell end
    if a then
      lines[#lines + 1] = "To sell: " .. ns.Money(a.price) .. (a.duration and (", " .. a.duration) or "")
      for _, n in ipairs(a.notes) do lines[#lines + 1] = "  - " .. n end
    end
  end
  detail:SetText(table.concat(lines, "\n"))
end

function ns.RefreshOperationsUI()
  if not win or not win:IsShown() then return end
  for i, b in ipairs(tabBtns) do if i == tab then b:LockHighlight() else b:UnlockHighlight() end end
  for i, l in ipairs(lists) do l.frame:SetShown(i == tab) end
  local L = lists[tab]
  L:SetItems(rowsFor(tab), EMPTY[tab])
  if selected and not L:GetSelected() then selected = nil end
  showDetail()
  tabBtns[1]:SetText(#ns.deals > 0 and string.format("Snipes (%d)", #ns.deals) or "Snipes")
  leftBtn:SetText(({ "Snipe pass", "Snipe pass", "Check my auctions", "Snipe pass", "Refresh" })[tab])
  findBtn:SetShown(tab == 1 or tab == 2 or tab == 4)
  topBtn:SetShown(tab == 1); setBtn:SetShown(tab == 1)
  local label, enabled = actionLabel()
  actBtn:SetText(label)
  actBtn:SetEnabled(enabled)
  actBtn:SetShown(tab ~= 5)
end

local function findSelected()
  if selected and selected.maxUnit then ns.FindForBuy(selected.id, selected.maxUnit, selected.want)
  else ns.Print("Select a row first.") end
end

local function menuFor(it)
  local d = it.data
  local entries = {}
  if tab == 1 or tab == 2 or tab == 4 then
    entries[#entries + 1] = { text = "Find on the auction house", disabled = not ns.ahOpen, func = function() selectItem(it); findSelected() end }
  end
  if tab == 1 then
    entries[#entries + 1] = { text = "Ignore this deal", func = function() ns.DropDeal(d.id); selected = nil; ns.RefreshOperationsUI() end }
  end
  if tab == 3 then
    -- the cancel is the first thing this click does (protected call)
    entries[#entries + 1] = { text = "Cancel this auction", func = function()
      C_AuctionHouse.CancelAuction(d.aid)
      ns.Print("Cancel requested for " .. nameOf(d.id) .. ". Repost at " .. ns.Money(d.repost) .. ".")
      C_Timer.After(1, ns.QueryOwned)
    end }
  end
  entries[#entries + 1] = { text = "Explain the forecast", func = function() SlashCmdList.GOLDORACLE("explain " .. it.itemID) end }
  if ns.ModuleOn("alerts") then
    entries[#entries + 1] = { text = "Price alert at this price", func = function()
      local p = d.maxUnit or d.low or d.buy or ns.CurrentPrice(it.itemID)
      if p then ns.AddAlert(it.itemID, "<", math.floor(p) + 1) end
    end }
  end
  return entries, it.title
end

local COLS = {
  { { key = "name", label = "Item", w = 210 }, { key = "kind", label = "Type", w = 60 }, { key = "buy", label = "Buy", w = 130, justify = "RIGHT" },
    { key = "resell", label = "Resell at", w = 90, justify = "RIGHT" }, { key = "profit", label = "Profit", w = 90, justify = "RIGHT" },
    { key = "roi", label = "Return", w = 60, justify = "RIGHT" }, { key = "days", label = "Sells in", w = 60, justify = "RIGHT" },
    { key = "note", label = "", w = 100 } },
  { { key = "name", label = "Item", w = 210 }, { key = "dir", label = "Direction", w = 190 }, { key = "buy", label = "Buy", w = 90, justify = "RIGHT" },
    { key = "sell", label = "Sell", w = 90, justify = "RIGHT" }, { key = "gap", label = "Gap", w = 60, justify = "RIGHT" },
    { key = "listed", label = "Listed", w = 60, justify = "RIGHT" }, { key = "per", label = "Sales", w = 80, justify = "RIGHT" } },
  { { key = "name", label = "Item", w = 230 }, { key = "qty", label = "Qty", w = 50, justify = "RIGHT" }, { key = "mine", label = "Yours", w = 100, justify = "RIGHT" },
    { key = "low", label = "Lowest", w = 100, justify = "RIGHT" }, { key = "repost", label = "Repost at", w = 100, justify = "RIGHT" },
    { key = "how", label = "Seen", w = 80 } },
  { { key = "name", label = "Item", w = 230 }, { key = "units", label = "Units", w = 60, justify = "RIGHT" }, { key = "cost", label = "Cost", w = 100, justify = "RIGHT" },
    { key = "relist", label = "Relist at", w = 100, justify = "RIGHT" }, { key = "profit", label = "Profit", w = 100, justify = "RIGHT" },
    { key = "days", label = "Sells in", w = 70, justify = "RIGHT" } },
  { { key = "name", label = "Item", w = 250 }, { key = "count", label = "Count", w = 60, justify = "RIGHT" }, { key = "value", label = "Worth", w = 110, justify = "RIGHT" },
    { key = "what", label = "Advice", w = 220 }, { key = "dur", label = "Duration", w = 70 } },
}

local function build()
  win = ns.Window("GoldOracleOperations", "operations", "snipes, arbitrage, undercuts")
  local top = win.top

  tabBtns = {}
  for i, name in ipairs(TABS) do
    local b = ns.Button(win, name, 120, 28, "tab")
    b:SetPoint("TOPLEFT", 12 + (i - 1) * 124, top)
    b:SetScript("OnClick", function() tab = i; selected = nil; ns.RefreshOperationsUI() end)
    tabBtns[i] = b
  end

  for i = 1, #TABS do
    local lastClick, lastKey = 0, nil
    lists[i] = ns.RowList(win, 12, top - 36, ns.WIN_W - 24, {
      rows = 11, icon = true, cols = COLS[i],
      onSelect = function(it)
        selectItem(it)
        local now = GetTime()
        if i ~= 3 and i ~= 5 and lastKey == it.key and now - lastClick < 0.4 then findSelected() end
        lastClick, lastKey = now, it.key
        ns.RefreshOperationsUI()
      end,
      menu = menuFor,
    })
    lists[i].frame:Hide()
  end

  local panel = ns.Panel(win)
  panel:SetPoint("TOPLEFT", 12, top - 36 - lists[1]:Height() - 6); panel:SetPoint("BOTTOMRIGHT", -12, 46)
  detail = ns.Text(panel)
  detail:SetPoint("TOPLEFT", 10, -8); detail:SetPoint("BOTTOMRIGHT", -10, 8)
  detail:SetJustifyH("LEFT"); detail:SetJustifyV("TOP"); detail:SetSpacing(3)

  leftBtn = ns.Button(win, "", 150, 26, nil, "Scan", "Snipe pass: looks for deals. On Undercuts: re-checks your auctions.")
  leftBtn:SetPoint("BOTTOMLEFT", 12, 12)
  leftBtn:SetScript("OnClick", function()
    if tab == 3 then ns.QueryOwned()
    elseif tab == 5 then ns.RefreshOperationsUI()
    else ns.SnipePass() end
  end)

  findBtn = ns.Button(win, "Find on AH", 120, 26, nil, "Find on AH", "Searches the selected item so you can buy it. Double-click a row does the same.")
  findBtn:SetPoint("LEFT", leftBtn, "RIGHT", 6, 0)
  topBtn = ns.Button(win, "Buy top deal", 120, 26, nil, "Buy top deal (Page Up)", "Each press is one step: find, buy, confirm.")
  topBtn:SetPoint("LEFT", findBtn, "RIGHT", 6, 0)
  topBtn:SetScript("OnClick", function() ns.KeyAction() end)
  setBtn = ns.Button(win, "Sniper settings", 130, 26)
  setBtn:SetPoint("LEFT", topBtn, "RIGHT", 6, 0)
  setBtn:SetScript("OnClick", function() ns.ToggleSniperSettings() end)
  findBtn:SetScript("OnClick", findSelected)

  actBtn = ns.Button(win, "", 230, 26, "primary")
  actBtn:SetPoint("BOTTOMRIGHT", -12, 12)
  actBtn:SetScript("OnClick", onAction)
end

function ns.ToggleOperations()
  if not win then build() end
  if win:IsShown() then win:Hide() else win:Show(); ns.RefreshOperationsUI() end
end

-- Sniper settings ----------------------------------------------------------------------
local sdlg, sw
function ns.RefreshSniperSettings()
  if not sdlg then return end
  local o = ns.OpsOpts()
  sw.smart:SetChecked(o.smartPass); sw.learn:SetChecked(o.learn)
  sw.sound:SetChecked(o.dealSound); sw.typo:SetChecked(o.typoAlert)
  sw.pct:SetText(string.format("%.0f", o.snipePct * 100)); sw.cap:SetText(tostring(math.floor(o.spendCap / 10000)))
  sw.share:SetText(string.format("%.0f", (o.goldShare or 0) * 100)); sw.profit:SetText(string.format("%g", o.minProfit / 10000))
end

function ns.ToggleSniperSettings()
  if not sdlg then
    sdlg = CreateFrame("Frame", "GoldOracleSniper", UIParent, "BackdropTemplate")
    sdlg:SetSize(470, 330); sdlg:SetPoint("CENTER"); ns.Backdrop(sdlg, ns.Skin.bg)
    sdlg:SetFrameStrata("FULLSCREEN_DIALOG")
    sdlg:SetMovable(true); sdlg:EnableMouse(true); sdlg:RegisterForDrag("LeftButton")
    sdlg:SetScript("OnDragStart", sdlg.StartMoving); sdlg:SetScript("OnDragStop", sdlg.StopMovingOrSizing)
    tinsert(UISpecialFrames, "GoldOracleSniper")
    local t = sdlg:CreateFontString(nil, "OVERLAY", "GoldOracleFont_Title"); t:SetPoint("TOPLEFT", 12, -10); t:SetText("Sniper settings")
    local close = ns.Button(sdlg, "x", 22, 20); close:SetPoint("TOPRIGHT", -6, -6)
    close:SetScript("OnClick", function() sdlg:Hide() end)
    sw = {}
    local o = ns.OpsOpts()
    local y = -36
    local function check(key, field, label, desc)
      local c = CreateFrame("CheckButton", nil, sdlg, "UICheckButtonTemplate")
      c:SetPoint("TOPLEFT", 10, y)
      c:SetScript("OnClick", function(self) o[field] = self:GetChecked() and true or false end)
      local n = sdlg:CreateFontString(nil, "OVERLAY", "GoldOracleFont_Header"); n:SetPoint("TOPLEFT", 42, y - 4); n:SetText(label)
      local d = sdlg:CreateFontString(nil, "OVERLAY", "GoldOracleFont_Muted"); d:SetPoint("TOPLEFT", 42, y - 19)
      d:SetWidth(410); d:SetJustifyH("LEFT"); d:SetText(desc)
      sw[key] = c; y = y - 40
    end
    check("smart", "smartPass", "Smart snipe pass", "Check items that produced deals first; mostly skip items that never do.")
    check("learn", "learn", "Learn from my results", "Stricter on items whose flips lost money, looser where they paid well.")
    check("sound", "dealSound", "Sound on a new deal", "Plays a sound when the top deal changes.")
    check("typo", "typoAlert", "Loud alert on typo listings", "Raid-warning sound and on-screen message for listings at 1/10 of normal or less.")
    local function num(key, label, x, yy, apply)
      local l = sdlg:CreateFontString(nil, "OVERLAY", "GoldOracleFont_Label"); l:SetPoint("TOPLEFT", x, yy); l:SetText(label)
      local e = CreateFrame("EditBox", nil, sdlg, "InputBoxTemplate")
      e:SetSize(50, 20); e:SetPoint("TOPLEFT", x + 150, yy + 4); e:SetAutoFocus(false)
      local function commit(self) local v = tonumber(self:GetText()); if v and v >= 0 then apply(v) end; self:ClearFocus(); ns.RefreshSniperSettings() end
      e:SetScript("OnEnterPressed", commit); e:SetScript("OnEditFocusLost", commit)
      e:SetScript("OnEscapePressed", e.ClearFocus)
      sw[key] = e
    end
    num("pct", "Flag at % under normal:", 14, y - 6, function(v) o.snipePct = math.min(0.9, v / 100) end)
    num("cap", "Spend cap (gold):", 240, y - 6, function(v) o.spendCap = v * 10000 end)
    num("share", "Max % of my gold (0 = off):", 14, y - 34, function(v) o.goldShare = math.min(1, v / 100) end)
    num("profit", "Min profit (gold):", 240, y - 34, function(v) o.minProfit = v * 10000 end)
    local key = sdlg:CreateFontString(nil, "OVERLAY", "GoldOracleFont_Muted")
    key:SetPoint("BOTTOMLEFT", 12, 12); key:SetWidth(440); key:SetJustifyH("LEFT")
    key:SetText("Hotkey: Page Up (or Key Bindings > AddOns > GoldOracle). Each press is one step: find, buy, confirm.")
    sdlg:Hide()
  end
  if sdlg:IsShown() then sdlg:Hide() else sdlg:Show(); ns.RefreshSniperSettings() end
end
