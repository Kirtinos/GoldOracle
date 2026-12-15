-- GoldOracle: the "Operations" window and the buy / cancel buttons.
-- Every purchase and cancel is one click = one call to the game, made first thing in
-- the click handler (Forever blocks protected calls if the button changes before them).
local _, ns = ...

local ROWS, ROW_H = 14, 18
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

-- Rows ------------------------------------------------------------------------------
local function buildRows()
  local list = {}
  if tab == 1 then
    for _, d in ipairs(ns.deals) do
      local tag = (d.typo and "|cffff2020[TYPO]|r ") or (d.kind == "vendor" and "|cffffd100[vendor]|r ")
        or (d.kind == "disenchant" and "|cffa335ee[DE]|r ") or (d.kind == "blackwater" and "|cff40c0ff[BW]|r ") or ""
      local speed = d.days and string.format("  ~%.1fd", d.days) or ""
      list[#list + 1] = { id = d.id, maxUnit = d.maxUnit, want = d.qty, data = d,
        text = string.format("%s%s  %d x %s%s  |cff40ff40+%s|r  |cffffffff%.0f%%|r%s%s",
          tag, d.name or nameOf(d.id), d.qty, ns.Money(d.maxUnit),
          d.relist and (" -> " .. ns.Money(d.relist)) or "", ns.Money(d.profit), (d.roi or 0) * 100, speed,
          d.crash and "  |cffff9933falling market|r" or "") }
    end
  elseif tab == 2 then
    for _, a in ipairs(ns.Cached("arb", 30, ns.Arbitrage)) do
      list[#list + 1] = { id = a.id, maxUnit = a.maxUnit, data = a,
        text = string.format("%s  %s  buy %s, sell %s  |cff40ff40+%.0f%%|r  |cff999999%s listed, %s sold/day|r",
          nameOf(a.id), a.dir, ns.Money(a.buy), ns.Money(a.sell), a.pct * 100, ns.Short(a.avail or 0), ns.Short(a.perDay)) }
    end
  elseif tab == 3 then
    for _, u in ipairs(ns.Undercuts()) do
      list[#list + 1] = { id = u.id, aid = u.aid, repost = u.repost, data = u,
        text = string.format("%s x%d  yours %s, lowest |cffff5050%s|r  repost at %s",
          nameOf(u.id), u.qty, ns.Money(u.mine), ns.Money(u.low), ns.Money(u.repost)) }
    end
  elseif tab == 4 then
    for _, r in ipairs(ns.Resets()) do
      list[#list + 1] = { id = r.id, maxUnit = r.maxUnit, data = r,
        text = string.format("%s  buy %d for %s, relist at %s  |cff40ff40+%s|r in ~%.1f days",
          nameOf(r.id), r.units, ns.Money(r.cost), ns.Money(r.relist), ns.Money(r.profit), r.days) }
    end
  else
    for _, s in ipairs(ns.BagSellList()) do
      local a = s.advice
      local what = a.vendor and "vendor it" or (a.hold and ("hold, or post at " .. ns.Money(a.price)) or ("post at " .. ns.Money(a.price)))
      list[#list + 1] = { id = s.id, data = s,
        text = string.format("%s x%d  ~%s  %s%s", nameOf(s.id), s.count, ns.Money(s.total), what,
          a.duration and ("  |cff999999" .. a.duration .. "|r") or "") }
    end
  end
  return list
end

local HELP = {
  "Ranked by return on gold spent and how fast it resells. Profit is after buying the cheap listings and reselling just under the next listing up, minus cut and deposit.",
  "Price gaps between your faction house and Blackwater after the 15%/5% cuts. Mail between your characters takes time; never use Blackwater to move gold to yourself.",
  "Your auctions that someone has undercut. Cancel here, then repost at the suggested price.",
  "Thin markets: buy the cheap listings and relist at the normal price. Needs fresh searches (Snipe pass).",
  "What in your bags is worth selling, where, at what price and for how long.",
}

local function showDetail()
  local lines = { "|cffaaaaaa" .. HELP[tab] .. "|r" }
  local d = tab == 1 and selected and selected.data
  if d and d.cost then
    lines[#lines + 1] = " "
    lines[#lines + 1] = string.format("|cffffd100%s|r  buy %d for %s, profit %s (%.0f%%)", d.name or nameOf(d.id),
      d.qty, ns.Money(d.cost), ns.Money(d.profit), (d.roi or 0) * 100)
    lines[#lines + 1] = d.why
    for _, n in ipairs(d.notes or {}) do lines[#lines + 1] = "  - " .. n end
    if d.crash then lines[#lines + 1] = "|cffff9933  - Several listings are this cheap: the price may be dropping, not a one-off mistake.|r" end
    if d.typo then lines[#lines + 1] = "|cffff2020  - Priced at a tenth or less of normal: probably a typo. Be quick.|r" end
    if d.ladder then
      local parts = {}
      for i = 1, math.min(6, #d.ladder) do parts[#parts + 1] = string.format("%s x%d", ns.Money(d.ladder[i].p), d.ladder[i].q) end
      lines[#lines + 1] = "|cff999999Cheapest listings: " .. table.concat(parts, ", ") .. "|r"
    end
  elseif selected then
    local a = ns.PostAdvice(selected.id)
    lines[#lines + 1] = " "
    lines[#lines + 1] = "|cffffd100" .. nameOf(selected.id) .. "|r"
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
  local list = buildRows()
  for i, r in ipairs(rows) do
    local item = list[i]
    if item then
      r.item = item
      r.text:SetText((selected and selected.id == item.id and (item.aid == nil or item.aid == selected.aid)) and ("> " .. item.text) or item.text)
      r:Show()
    else r:Hide() end
  end
  if #list == 0 then
    rows[1].item = nil
    rows[1].text:SetText(({ "No deals yet. Open the auction house and press Snipe pass (or do a full scan).",
      "No gaps above your threshold, or no market data yet (run the companion).",
      "None of your auctions are undercut (or press Check my auctions).",
      "No reset candidates. Run a Snipe pass first.", "Nothing sellable in your bags." })[tab])
    rows[1]:Show()
  end
  showDetail()
  leftBtn:SetText(({ "Snipe pass", "Snipe pass", "Check my auctions", "Snipe pass", "Refresh" })[tab])
  findBtn:SetShown(tab == 1 or tab == 2 or tab == 4)
  topBtn:SetShown(tab == 1); setBtn:SetShown(tab == 1)
  local label, enabled = actionLabel()
  actBtn:SetText(label)
  actBtn:SetEnabled(enabled)
  actBtn:SetShown(tab ~= 5)
end

local function build()
  win = ns.Window("GoldOracleOperations", "operations", "snipes, arbitrage, undercuts")
  local top = win.top

  tabBtns = {}
  for i, name in ipairs(TABS) do
    local b = ns.Button(win, name, 110, 22)
    b:SetPoint("TOPLEFT", 12 + (i - 1) * 114, top)
    b:SetScript("OnClick", function() tab = i; selected = nil; ns.RefreshOperationsUI() end)
    tabBtns[i] = b
  end

  rows = {}
  for i = 1, ROWS do
    local r = CreateFrame("Button", nil, win)
    r:SetSize(ns.WIN_W - 28, ROW_H); r:SetPoint("TOPLEFT", 14, top - 30 - (i - 1) * ROW_H)
    if i % 2 == 0 then
      local stripe = r:CreateTexture(nil, "BACKGROUND"); stripe:SetAllPoints(); stripe:SetColorTexture(1, 1, 1, 0.03)
    end
    r:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
    r.text = r:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    r.text:SetPoint("LEFT", 4, 0); r.text:SetWidth(ns.WIN_W - 36); r.text:SetJustifyH("LEFT"); r.text:SetWordWrap(false)
    r:SetScript("OnClick", function(self) if self.item then selected = self.item; ns.RefreshOperationsUI() end end)
    rows[i] = r
  end

  detail = win:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  detail:SetPoint("TOPLEFT", 14, top - 38 - ROWS * ROW_H); detail:SetPoint("RIGHT", -14, 0)
  detail:SetJustifyH("LEFT"); detail:SetJustifyV("TOP")

  leftBtn = ns.Button(win, "", 140, 22); leftBtn:SetPoint("BOTTOMLEFT", 12, 10)
  leftBtn:SetScript("OnClick", function()
    if tab == 3 then ns.QueryOwned()
    elseif tab == 5 then ns.RefreshOperationsUI()
    else ns.SnipePass() end
  end)

  findBtn = ns.Button(win, "Find on AH", 120, 22); findBtn:SetPoint("LEFT", leftBtn, "RIGHT", 6, 0)
  topBtn = ns.Button(win, "Buy top deal", 110, 22); topBtn:SetPoint("LEFT", findBtn, "RIGHT", 6, 0)
  topBtn:SetScript("OnClick", function() ns.KeyAction() end)
  setBtn = ns.Button(win, "Sniper settings", 120, 22); setBtn:SetPoint("LEFT", topBtn, "RIGHT", 6, 0)
  setBtn:SetScript("OnClick", function() ns.ToggleSniperSettings() end)
  findBtn:SetScript("OnClick", function()
    if selected and selected.maxUnit then ns.FindForBuy(selected.id, selected.maxUnit, selected.want)
    else ns.Print("Select a row first.") end
  end)

  actBtn = ns.Button(win, "", 220, 22); actBtn:SetPoint("BOTTOMRIGHT", -12, 10)
  actBtn:SetBackdropBorderColor(1, 0.82, 0.2, 1)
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
    local t = sdlg:CreateFontString(nil, "OVERLAY", "GameFontNormal"); t:SetPoint("TOPLEFT", 12, -10); t:SetText("Sniper settings")
    local close = ns.Button(sdlg, "x", 22, 20); close:SetPoint("TOPRIGHT", -6, -6)
    close:SetScript("OnClick", function() sdlg:Hide() end)
    sw = {}
    local o = ns.OpsOpts()
    local y = -36
    local function check(key, field, label, desc)
      local c = CreateFrame("CheckButton", nil, sdlg, "UICheckButtonTemplate")
      c:SetPoint("TOPLEFT", 10, y)
      c:SetScript("OnClick", function(self) o[field] = self:GetChecked() and true or false end)
      local n = sdlg:CreateFontString(nil, "OVERLAY", "GameFontHighlight"); n:SetPoint("TOPLEFT", 42, y - 4); n:SetText(label)
      local d = sdlg:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall"); d:SetPoint("TOPLEFT", 42, y - 19)
      d:SetWidth(410); d:SetJustifyH("LEFT"); d:SetText(desc)
      sw[key] = c; y = y - 40
    end
    check("smart", "smartPass", "Smart snipe pass", "Check items that produced deals first; mostly skip items that never do.")
    check("learn", "learn", "Learn from my results", "Stricter on items whose flips lost money, looser where they paid well.")
    check("sound", "dealSound", "Sound on a new deal", "Plays a sound when the top deal changes.")
    check("typo", "typoAlert", "Loud alert on typo listings", "Raid-warning sound and on-screen message for listings at 1/10 of normal or less.")
    local function num(key, label, x, yy, apply)
      local l = sdlg:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall"); l:SetPoint("TOPLEFT", x, yy); l:SetText(label)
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
    local key = sdlg:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    key:SetPoint("BOTTOMLEFT", 12, 12); key:SetWidth(440); key:SetJustifyH("LEFT")
    key:SetText("Hotkey: Page Up (or Key Bindings > AddOns > GoldOracle). Each press is one step: find, buy, confirm.")
    sdlg:Hide()
  end
  if sdlg:IsShown() then sdlg:Hide() else sdlg:Show(); ns.RefreshSniperSettings() end
end
