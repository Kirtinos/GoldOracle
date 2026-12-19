-- GoldOracle end-to-end test: runs the whole addon against a simulated WoW API.
-- Run with tests/run_tests.sh (builds a tiny Lua 5.4 host). Prints a long log; a Lua
-- error makes the run fail.
ADDON_DIR = (os.getenv("GOLDORACLE_DIR") or "..") .. "/"
FIXTURES = ADDON_DIR .. "tests/fixtures/"
-- Minimal WoW API stubs
NOW = 1765900000  -- mid Dec 2025-ish epoch; only differences matter
local function mock() local t = {}; return setmetatable(t, {__index=function(_, k)
  if k=="GetStringHeight" then return function() return 100 end end
  if k=="GetStringWidth" then return function() return 50 end end
  if k=="GetWidth" then return function() return 100 end end
  if k=="GetHeight" then return function() return 40 end end
  if k=="IsShown" or k=="IsEnabled" then return function() return true end end
  if k=="GetFrameLevel" or k=="GetEffectiveScale" or k=="GetScale" then return function() return 1 end end
  -- like the game: positions are nothing at all until a frame has been laid out
  if k=="GetLeft" or k=="GetRight" or k=="GetTop" or k=="GetBottom" then return function() end end
  return function() return mock() end end}) end
local frames = {}
function CreateFrame() local f = mock(); local h = {}
  rawset(f, "SetScript", function(self, ev, fn) h[ev]=fn end)
  rawset(f, "Fire", function(self, ...) if h.OnEvent then h.OnEvent(self, ...) end end)
  rawset(f, "Click", function(self) if h.OnClick then h.OnClick(self) end end)
  local txt; rawset(f, "SetText", function(self, t) txt = t end); rawset(f, "GetText", function() return txt end)
  frames[#frames+1]=f; return f end
UIParent, UISpecialFrames = mock(), {}
function CreateFont(name) local f = mock(); _G[name] = f; return f end
function CreateColor(r, g, b, a) return {r, g, b, a} end
local T0 = 1000; function GetTime() T0 = T0 + 0.1; return T0 end
function IsShiftKeyDown() return false end
DEFER = {}
tinsert = table.insert
function time(t) if t then return os.time(t) end return NOW end
unpack = table.unpack
function UnitClass() return "Mage", CLASS or "MAGE" end
function GetProfessions() return 1, 2, nil, nil end
function GetProfessionInfo(i) return ({"Herbalism","Alchemy"})[i], nil, 250 end
MONEY = 1000000
function GetMoney() return MONEY end
function GetRealZoneText() return "Felwood" end
LOOT_ITEM_SELF = "You receive loot: %s."
LOOT_ITEM_CREATED_SELF = "You create: %s."
function UnitName() return "Zug" end
function UnitFactionGroup() return "Horde" end
local hooks = {}
-- hooksecurefunc(table, "name", fn) or hooksecurefunc("globalName", fn); several hooks chain
function hooksecurefunc(t, k, fn)
  if type(t) == "string" then t, k, fn = _G, t, k end
  local prev = hooks[k]
  hooks[k] = prev and function(...) prev(...); fn(...) end or fn
end
function TakeInboxMoney() end; function AutoLootMailItem() end; function SendMail() end; function RepairAllItems() end
MAIL = {}
function GetInboxNumItems() return #MAIL end
function GetInboxHeaderInfo(i) local m = MAIL[i]; return nil, nil, "AH", m.subject, m.money, 0, m.days, m.item ~= nil end
function GetInboxInvoiceInfo(i) local m = MAIL[i]; return m.inv, m.name, "Buyer", 0, m.buyout, 0, m.cut, 0, 0, 0, m.count, false end
function GetInboxItem(i) local m = MAIL[i]; return m.name, m.id, nil, m.count end
dofile(FIXTURES .. "MarketData.lua")
LOOT_ITEM_PUSHED_SELF = "You receive item: %s."
date = os.date
SlashCmdList = {}
local printed = {}
function print(...) local t={} for i=1,select('#',...) do t[#t+1]=tostring(select(i,...)) end
  local s=table.concat(t," "); printed[#printed+1]=s; io.write(s:gsub("|c%x%x%x%x%x%x%x%x",""):gsub("|r",""),"\n") end
C_Timer = { After=function(d, fn) if d == 0 then DEFER[#DEFER+1] = fn elseif d < 60 then fn() end end, NewTicker=function(_, fn) TICK = fn; return {Cancel=function() TICK = nil end} end }
function GetCurrentRegion() return 3 end
Enum = { AuctionHouseSortOrder={Price=0}, TooltipDataType={Item=0} }
TooltipDataProcessor = { AddTooltipPostCall=function() end }
local vendorPrices = { [13468]=1000, [8846]=200 }
C_Item = { GetItemInfo=function(id) local n = id==8846 and "Gromsblood" or ("Item"..id)
  return n,nil,nil,nil,nil,nil,nil,nil,nil,nil, vendorPrices[id] or 50 end, RequestLoadItemDataByID=function() end }
C_Item.GetItemID = function(loc) return loc.id end
C_Item.GetItemInfoInstant = function(id) return id, nil, nil, nil, nil, (id == 9999 and 2 or 7) end
local oldInfo = C_Item.GetItemInfo
C_Item.GetItemInfo = function(id) if id == 9999 then return "Junk Sword",nil,nil,nil,nil,nil,nil,nil,nil,nil,2000 end return oldInfo(id) end
ROWS, CALLS = {}, {}
C_Container = { GetContainerNumSlots=function(b) return b==0 and 2 or 0 end,
  GetContainerItemInfo=function(b, s) return ({ {itemID=8846, stackCount=40}, {itemID=13468, stackCount=2} })[s] end }
local commodity = {}
C_AuctionHouse = {
  GetNumCommoditySearchResults=function(id) return commodity[id] and 1 or 0 end,
  GetCommoditySearchResultInfo=function(id) return {unitPrice=commodity[id]} end,
  IsThrottledMessageSystemReady=function() return true end,
  MakeItemKey=function(id) return {itemID=id} end, SendSearchQuery=function() end, PostCommodity=function() end, PostItem=function() end,
  GetNumCommoditySearchResults=function(id) return #(ROWS[id] or {}) end,
  GetCommoditySearchResultInfo=function(id, i) return ROWS[id][i] end,
  SendSearchQuery=function(key) SEARCHED=key.itemID; if ROWS[key.itemID] then core:Fire("COMMODITY_SEARCH_RESULTS_UPDATED", key.itemID) end end,
  StartCommoditiesPurchase=function(id, q) CALLS[#CALLS+1]="start "..id.." x"..q end,
  ConfirmCommoditiesPurchase=function(id, q) CALLS[#CALLS+1]="confirm "..id.." x"..q end,
  CancelCommoditiesPurchase=function() CALLS[#CALLS+1]="cancelquote" end,
  CancelAuction=function(aid) CALLS[#CALLS+1]="cancel "..aid end,
  QueryOwnedAuctions=function() end,
  GetNumOwnedAuctions=function() return 1 end,
  GetOwnedAuctionInfo=function() return {auctionID=777, itemKey={itemID=8846}, quantity=10, buyoutAmount=10*7500, status=0} end,
  GetNumReplicateItems=function() return 2 end,
  GetReplicateItemInfo=function(i) if i==0 then return "Junk Sword",nil,1,nil,nil,nil,nil,nil,nil,500,nil,nil,nil,"Other",nil,nil,9999 end
    return "Gromsblood",nil,10,nil,nil,nil,nil,nil,nil,10*6900,nil,nil,nil,"Other",nil,nil,8846 end,
}
local recipeQty = { gb=30, so=10 }
RECIPES = {
  [17635] = function() return { name="Flask of the Titans", outputItemID=13510, quantityMin=1, reagentSlotSchematics={
    {quantityRequired=1, reagents={{itemID=13468}}}, {quantityRequired=recipeQty.gb, reagents={{itemID=8846}}},
    {quantityRequired=recipeQty.so, reagents={{itemID=13423}}} } } end,
  [17187] = function() return { name="Transmute: Arcanite", outputItemID=12360, quantityMin=1, reagentSlotSchematics={
    {quantityRequired=1, reagents={{itemID=12363}}}, {quantityRequired=1, reagents={{itemID=12359}}} } } end,
  [20034] = function() return { name="Enchant Weapon - Crusader", reagentSlotSchematics={
    {quantityRequired=4, reagents={{itemID=16204}}}, {quantityRequired=2, reagents={{itemID=14344}}} } } end,
}
local recipeQty = { gb=30, so=10 }
C_TradeSkillUI = { GetAllRecipeIDs=function() return {17635, 17187, 20034} end,
  GetRecipeSchematic=function(id) return RECIPES[id]() end,
  GetRecipeCooldown=function(id) if id == 17187 then return CDLEFT or 0 end return 0 end,
  GetBaseProfessionInfo=function() return { professionName = "Alchemy" } end }
-- Fake companion output (my own sample wording, written in the style of hotfix notes)
GoldOracle_ExternalNews = { generated=NOW, posts = {
 { id="eu-1-1", title="WoW Forever Hotfixes - test", date=NOW-2*86400, text=[[
Professions
Flask of the Titans now requires 20 Gromsblood and 6 Stonescale Oil (down from 30 and 10).
Raid flasks now require 28 materials instead of 42.
The duration of 30-minute stat elixirs has been increased from 30 minutes to 1 hour.
The Damaged Undermine Supply Crate now contains Dark Rune more often.
Black Lotus remains at one per flask.
The vendor sell price of Arcane Crystal has been reduced from 2.50g to 50s.
Thorium Ore no longer drops from Scarlet Monastery chests.
]] } } }

local ADDON, ns = "GoldOracle", {}
-- load files in the TOC's order (NewsData and MarketData come from the fixtures instead)
local tocFiles = {}
for line in io.lines(ADDON_DIR .. "GoldOracle_Forever.toc") do
  local f = line:match("^([%w_]+)%.lua%s*$")
  if f then tocFiles[#tocFiles + 1] = f end
end
for _, f in ipairs(tocFiles) do
  if f ~= "NewsData" and f ~= "MarketData" then
    local chunk = assert(loadfile(ADDON_DIR .. f .. ".lua"))
    chunk(ADDON, ns)
  end
end
core = frames[#frames]
core:Fire("ADDON_LOADED", "GoldOracle")
print("region:", ns.region)
-- seed price history: Titans rising
for i=0,5 do ns.db.prices[13510] = ns.db.prices[13510] or {}; table.insert(ns.db.prices[13510], {NOW-3*86400+i*12*3600, 300000+i*8000}) end
commodity[13468] = 140000
core:Fire("PLAYER_LOGIN")   -- processes external news + vendor snapshot
print("signals:", #ns.db.signals)
for _, s in ipairs(ns.db.signals) do print(string.format("  %-28s %s %.2f conf %.2f  %s", s.name, s.dir>0 and "UP  " or "DOWN", s.mag, s.conf, s.reason)) end

core:Fire("AUCTION_HOUSE_SHOW")
core:Fire("COMMODITY_SEARCH_RESULTS_UPDATED", 13468)
print("BL price:", ns.Money(ns.CurrentPrice(13468)))

-- in-game recipe change detection
core:Fire("TRADE_SKILL_SHOW")
recipeQty.gb, recipeQty.so = 20, 6
core:Fire("TRADE_SKILL_SHOW")
-- silent vendor change
vendorPrices[8846] = 50; ns.CheckVendorPrice(8846)
-- re-processing news must not duplicate
local before = #ns.db.signals; ns.ProcessExternalNews(); assert(#ns.db.signals == before, "dup!")
print("\nFORECASTS")
for _, p in ipairs(ns.ForecastAll()) do print(ns.FormatForecast(p, true)) end
SlashCmdList.GOLDORACLE("explain Black Lotus")
-- prices arrive from a scan
for id, p in pairs({[8846]=7000, [13463]=7000, [13466]=8000, [14256]=20000, [14047]=800}) do commodity[id]=p; core:Fire("COMMODITY_SEARCH_RESULTS_UPDATED", id) end
print("\nMARKET"); print(ns.SellLine(8846)); local mi = ns.MarketInfo(8846); print("neutral", mi.neutralMin)
-- LEDGER: buy 20 Gromsblood, craft, loot, sell
MAIL = { {subject="Auction won: Gromsblood", money=0, days=29.9, inv="buyer", name="Gromsblood", buyout=20*6000, count=20} }
core:Fire("MAIL_SHOW"); core:Fire("MAIL_INBOX_UPDATE")
core:Fire("CHAT_MSG_LOOT", "You create: |cffffffff|Hitem:13510::::|h[Flask of the Titans]|h|rx3.")
hooks.PostCommodity({id=8846}, 1, 25, 7500)
MAIL = { {subject="Auction successful: Gromsblood", money=25*7500*0.95, days=29.5, inv="seller", name="Gromsblood", buyout=25*7500, cut=25*7500*0.05, count=25},
         {subject="Auction successful: Flask of the Titans", money=2*300000*0.95, days=29.5, inv="seller", name="Flask of the Titans", buyout=600000, cut=30000, count=2},
         {subject="Auction expired: Flask of the Titans", money=0, days=29.4, name="Flask of the Titans", id=13510, count=1} }
core:Fire("MAIL_INBOX_UPDATE"); core:Fire("MAIL_INBOX_UPDATE")  -- second scan must not duplicate
for _, l in ipairs(ns.LedgerLines(7)) do print((l:gsub("|c%x%x%x%x%x%x%x%x",""):gsub("|r",""))) end
do -- the ledger must count every sale with real numbers
  local r = ns.LedgerReport(7)
  local want = 25*7500*0.95 + 2*300000*0.95
  assert(math.abs(r.income - want) < 1, "ledger income " .. tostring(r.income) .. " want " .. want)
  assert(r.items["Gromsblood"].sold == 25, "Gromsblood sold " .. tostring(r.items["Gromsblood"].sold))
  assert(r.items["Flask of the Titans"].sold == 2, "flasks sold")
  print("ledger check: ok")
end
-- GRADING: forecasts logged now, prices a week later
print("\nGRADING")
print("logged", ns.LogPredictions(), "waiting", #ns.db.predLog)
local start = NOW
NOW = NOW + 7*86400 + 3600
for _, e in ipairs(ns.db.predLog) do ns.RecordPrice(e.id, math.floor(e.cur * (1 + (e.pct < 0 and -0.15 or 0.02)))) end
ns.GradePredictions()
for _, l in ipairs(ns.AccuracyLines()) do print((l:gsub("|c%x%x%x%x%x%x%x%x",""):gsub("|r",""))) end
ns.RefreshUI()
print("\nTRICKS")
core:Fire("AUCTION_HOUSE_SHOW")
ROWS[8846] = { {unitPrice=4000, quantity=30, auctionID=1}, {unitPrice=6900, quantity=50, auctionID=2}, {unitPrice=7500, quantity=10, auctionID=3, containsOwnerItem=true} }
SlashCmdList.GOLDORACLE("snipe")
for _ = 1, 400 do end
-- run the ticker manually: emulate the queue by sending the search directly
C_AuctionHouse.SendSearchQuery({itemID=8846})
for _, d in ipairs(ns.deals) do print("deal", d.name, d.kind, d.qty, ns.Money(d.maxUnit), ns.Money(d.profit), d.why) end
ns.db.lastFull = 0; ns.fullPending = true; core:Fire("REPLICATE_ITEM_LIST_UPDATE")
for _, d in ipairs(ns.deals) do print("deal", d.name, d.kind, d.qty, ns.Money(d.maxUnit), ns.Money(d.profit)) end
local a = ns.PostAdvice(8846); print("advice", ns.Money(a.price), a.duration, table.concat(a.notes, " | "))
-- buy flow
local before = #frames
ns.ToggleOperations()
local actBtn = frames[#frames]
ns.FindForBuy(8846, 4000, 30)
print("stage", ns.buy.stage, ns.buy.qty, ns.Money(ns.buy.total))
actBtn:Click()
core:Fire("COMMODITY_PRICE_UPDATED", 4000, 120000)
print("stage", ns.buy.stage); actBtn:Click()
core:Fire("COMMODITY_PURCHASE_SUCCEEDED")
-- spend cap
SlashCmdList.GOLDORACLE("set spend 5")
ns.FindForBuy(8846, 4000, 30); print("capped qty", ns.buy.qty, ns.Money(ns.buy.total))
SlashCmdList.GOLDORACLE("set spend 200")
-- undercuts
core:Fire("OWNED_AUCTIONS_UPDATED")
for _, u in ipairs(ns.Undercuts()) do print("undercut", u.aid, ns.Money(u.mine), ns.Money(u.low), ns.Money(u.repost)) end
print("calls:", table.concat(CALLS, ", "))
for _, r in ipairs(ns.BagSellList()) do print("bag", r.id, r.count, ns.Money(r.total), r.advice.vendor and "vendor" or ns.Money(r.advice.price)) end
for _, r in ipairs(ns.Resets()) do print("reset", r.id, r.units, ns.Money(r.cost), ns.Money(r.profit), r.days) end
core:Fire("PLAYER_MONEY")
ns.db.chars["Alt"] = { gold = 1500000, bags = { [13468] = 3 }, bank = {} }
-- exercise every window and the tooltip with mock frames
ns.ToggleMain(); ns.RefreshUI(); ns.ToggleLedger(); ns.RefreshLedgerUI()
local tt = { AddLine = function(_, s) print("TT", (tostring(s):gsub("|c%x%x%x%x%x%x%x%x",""):gsub("|r",""))) end }
local cb; TooltipDataProcessor.AddTooltipPostCall = function(_, f) cb = f end; ns.HookTooltip(); cb(tt, {id = 8846})
print(ns.FormatForecast(ns.Predict(8846), true):gsub("|c%x%x%x%x%x%x%x%x",""):gsub("|r",""))
print("\nHELP")
SlashCmdList.GOLDORACLE("")
SlashCmdList.GOLDORACLE("show"); SlashCmdList.GOLDORACLE("operations"); SlashCmdList.GOLDORACLE("ledger")
SlashCmdList.GOLDORACLE("minimap off"); SlashCmdList.GOLDORACLE("bogus")
ns.RefreshUI(); ns.RefreshOperationsUI(); ns.RefreshLedgerUI()
print("panes:", ns.CountKeys(ns.panes))
SlashCmdList.GOLDORACLE("ops"); SlashCmdList.GOLDORACLE("tricks")

print("\nMODULES")
SlashCmdList.GOLDORACLE("crafting")
SlashCmdList.GOLDORACLE("module bogus")
for _, k in ipairs({"crafting","cooldowns","alerts","disenchant","enchanting"}) do SlashCmdList.GOLDORACLE("module " .. k .. " on") end
CDLEFT = 3600; core:Fire("TRADE_SKILL_SHOW")
for _, r in ipairs(ns.CraftList()) do local e = r.eval; print("craft", r.rec.name, e.advice, ns.Money(e.cost), ns.Money(e.value or 0), e.profit and ns.Money(e.profit), "can", e.canMake) end
for _, c in ipairs(ns.CooldownList()) do print("cd", c.char, c.name, c.ready, c.readyAt - NOW) end
NOW = NOW + 3700; ns.CooldownLogin()
for _, e in ipairs(ns.EnchantList()) do print("ench", e.short, ns.Money(e.cost), ns.Money(e.price)) end
print(ns.EnchantTradeLine())
SlashCmdList.GOLDORACLE("alert Black Lotus < 15g"); SlashCmdList.GOLDORACLE("alert 8846 > 2g50s"); SlashCmdList.GOLDORACLE("alert list")
ns.RecordPrice(13468, 120000)
SlashCmdList.GOLDORACLE("alert remove 2"); SlashCmdList.GOLDORACLE("alert bad")
-- disenchant: green level 58 armor (id 5555) listed cheap
local gi = C_Item.GetItemInfo
C_Item.GetItemInfo = function(id) if id == 5555 then return "Green Boots", nil, 2, 58, nil, nil, nil, nil, nil, nil, 3000, 4 end return gi(id) end
ns.db.prices[16204] = {{NOW, 9000}}; ns.db.prices[16203] = {{NOW, 40000}}
ns.OperationsBeginScan("test"); ns.OperationsOnListing(5555, 5000, 1, "Green Boots"); ns.OperationsEndScan()
for _, d in ipairs(ns.deals) do if d.kind == "disenchant" then print("DE deal", d.name, ns.Money(d.unit), ns.Money(d.ref), d.why) end end
SlashCmdList.GOLDORACLE("module disenchant off")
local n = 0; for _, d in ipairs(ns.deals) do if d.kind == "disenchant" then n = n + 1 end end; print("DE deals after off:", n)
ns.ToggleTools(); ns.OpenTool("cooldowns"); ns.OpenTool("alerts"); ns.OpenTool("enchanting"); ns.OpenTool("crafting")
SlashCmdList.GOLDORACLE("modules")
for _, k in ipairs({"crafting","cooldowns","alerts","enchanting"}) do SlashCmdList.GOLDORACLE("module " .. k .. " off") end
ns.ToggleTools()
print("\nSNIPER")
SlashCmdList.GOLDORACLE("set learn on"); SlashCmdList.GOLDORACLE("set smart on"); SlashCmdList.GOLDORACLE("set share 20")
print("spend cap now", ns.Money(ns.SpendCap()))
ns.StopScan(); ns.db.signals = {}; ns.buy = nil
core:Fire("AUCTION_HOUSE_SHOW")
-- typo: one listing at 1/20, then a normal ladder
ROWS[8846] = { {unitPrice=300, quantity=5, auctionID=1}, {unitPrice=6000, quantity=40, auctionID=2}, {unitPrice=6200, quantity=40, auctionID=3} }
C_AuctionHouse.SendSearchQuery({itemID=8846})
for _, d in ipairs(ns.deals) do print("deal", d.name, d.kind, d.typo, d.qty, ns.Money(d.maxUnit), "relist", ns.Money(d.relist or 0), ns.Money(d.profit), string.format("%.0f%%", (d.roi or 0)*100), d.crash) end
-- crash: five cheap listings
ns.ClearDeals(); ns.lastTopDeal = nil
ROWS[8846] = { {unitPrice=3000, quantity=5, auctionID=1}, {unitPrice=3100, quantity=5, auctionID=2}, {unitPrice=3150, quantity=5, auctionID=3}, {unitPrice=3200, quantity=5, auctionID=4}, {unitPrice=3300, quantity=5, auctionID=5}, {unitPrice=6000, quantity=40, auctionID=6} }
C_AuctionHouse.SendSearchQuery({itemID=8846})
for _, d in ipairs(ns.deals) do print("deal", d.name, d.kind, d.qty, "crash", d.crash, ns.Money(d.profit), table.concat(d.notes or {}, "; ")) end
ns.buy = nil
-- hotkey flow: find, buy, confirm
CALLS = {}
ns.KeyAction(); print("stage", ns.buy and ns.buy.stage)
ns.KeyAction(); core:Fire("COMMODITY_PRICE_UPDATED", 3300, 3300*25)
ns.KeyAction(); core:Fire("COMMODITY_PURCHASE_SUCCEEDED")
print("calls", table.concat(CALLS, ", "), "deals left", #ns.deals)
ns.ClearDeals(); ns.buy = nil
-- Blackwater isolation
GetSubZoneText = function() return "Gadgetzan" end
core:Fire("AUCTION_HOUSE_SHOW")
local before = #ns.db.prices[8846]
ns.RecordPrice(8846, 1)
print("faction history unchanged:", #ns.db.prices[8846] == before, "neutral", ns.db.nprices[8846][2])
ROWS[8846] = { {unitPrice=3000, quantity=5, auctionID=1}, {unitPrice=6500, quantity=40, auctionID=2} }
C_AuctionHouse.SendSearchQuery({itemID=8846})
for _, d in ipairs(ns.deals) do print("deal", d.kind, d.why) end
core:Fire("AUCTION_HOUSE_CLOSED")
-- smart pass ordering
ns.db.snipeStats = { [8846] = {passes=10, deals=6}, [13468] = {passes=12, deals=0} }
core:Fire("AUCTION_HOUSE_SHOW"); SlashCmdList.GOLDORACLE("snipe")
ns.ToggleSniperSettings(); ns.RefreshSniperSettings()
ns.ToggleOperations(); ns.RefreshOperationsUI()
core:Fire("AUCTION_HOUSE_CLOSED"); GetSubZoneText = function() return "Orgrimmar" end
print("\nPREDICT")
dofile(FIXTURES .. "MarketData.lua"); ns.db.marketGenerated = nil; ns.LoadMarket()
ns.db.signals = {}
for _, h in ipairs({1,3,7,30}) do
  local p = ns.Predict(8846, h)
  print(h, string.format("%+.1f%%", p.pct*100), ns.Money(p.cur), ns.Money(p.target), ns.Money(p.low), ns.Money(p.high), p.signal, p.signalWhy)
end
local p = ns.Predict(8846, 7)
for _, r in ipairs(p.reasons) do print("  ", r.kind, string.format("%+.1f%%", r.v*100), r.text) end
print((ns.FormatForecast(p, true):gsub("|c%x%x%x%x%x%x%x%x",""):gsub("|r","")))
SlashCmdList.GOLDORACLE("event add 2026-12-20 fire Molten Core opens")
SlashCmdList.GOLDORACLE("event add bad")
NOW_SAVE = NOW
NOW = ns.ParseDate("2026-12-16")
local e = ns.EventEffect(7068, 7); print("fire event effect over 7d", string.format("%+.1f%%", e*100))
local e2 = ns.EventEffect(13510, 3); print("weekly raid effect flask 3d", string.format("%+.1f%%", e2*100))
NOW = NOW_SAVE
SlashCmdList.GOLDORACLE("event list")
SlashCmdList.GOLDORACLE("horizon 3"); SlashCmdList.GOLDORACLE("horizon 5")
ns.ToggleEvents(); ns.RefreshEventsUI()
ns.ShowPane("forecast"); ns.RefreshUI()
-- flips + grading short horizons
ns.db.lastSignal = { [8846] = "HOLD" }; ns.db.watch[8846] = true
ns.CheckSignalFlips()
NOW = os.time() + 7200; ns.db.prices[8846] = {{NOW - 3600, 6900}}; ns.db.predLog = {}; print("logged", ns.LogPredictions())
NOW = NOW + 86400 + 60; ns.RecordPrice(8846, 7000)
for _, e in ipairs(ns.db.predLog) do print("log", e.id, e.t, e.p1, NOW - e.t, ns.PriceAt(e.id, e.t + 86400, 8*3600)) end
ns.GradePredictions(); print("short", #(ns.db.gradesShort or {}))
for _, l in ipairs(ns.AccuracyLines()) do print((l:gsub("|c%x%x%x%x%x%x%x%x",""):gsub("|r",""))) end
SlashCmdList.GOLDORACLE("explain Gromsblood")
SlashCmdList.GOLDORACLE("data")
ns.db.addonVersion = "0.8"
core:Fire("PLAYER_LOGIN")

print("\nUI2")
ns.ShowPane("forecast"); ns.RefreshUI()
-- progress: price check
core:Fire("AUCTION_HOUSE_CLOSED"); GetSubZoneText = function() return "Orgrimmar" end
core:Fire("AUCTION_HOUSE_SHOW")
ns.ScanIDs({8846, 13468, 13510}, "Price check")
print("progress active", ns.ProgressActive(), "total", ns.scanTotal)
while TICK do TICK() end
print("progress after", ns.ProgressActive())
-- full scan chunked: 7000 listings
C_AuctionHouse.GetNumReplicateItems = function() return 7000 end
C_AuctionHouse.GetReplicateItemInfo = function(i) return "Gromsblood",nil,10,nil,nil,nil,nil,nil,nil,10*(6000 + i % 50),nil,nil,nil,"Other",nil,nil,8846 end
C_AuctionHouse.ReplicateItems = function() end
ns.db.lastFull = 0; ns.FullScan(); print("waiting", ns.ProgressActive(), ns.fullPending)
core:Fire("REPLICATE_ITEM_LIST_UPDATE")
local frames_run = 0
while #DEFER > 0 do local f = table.remove(DEFER, 1); f(); frames_run = frames_run + 1 end
print("full scan chunks run", frames_run + 1, "active", ns.ProgressActive())
do -- the game re-fires this event while item details load; nothing may re-read the scan
  local reads = 0
  local orig = C_AuctionHouse.GetReplicateItemInfo
  C_AuctionHouse.GetReplicateItemInfo = function(i) reads = reads + 1; return orig(i) end
  local before = #printed
  for _ = 1, 3 do core:Fire("REPLICATE_ITEM_LIST_UPDATE") end
  while #DEFER > 0 do table.remove(DEFER, 1)() end
  assert(reads == 0, "full scan re-read after it finished: " .. reads .. " rows")
  assert(#printed == before, "extra chat lines after the full scan finished")
  C_AuctionHouse.GetReplicateItemInfo = orig
  print("full scan re-fire check: ok")
end
ns.ShowPane("operations"); ns.RefreshOperationsUI()
ns.ShowPane("tools")
SlashCmdList.GOLDORACLE("module crafting on"); ns.ShowPane("tools"); ns.RefreshToolsUI()
ns.ToggleModules(); ns.SetFontSize(16); ns.SetScale(1.1); ns.RefreshModulesUI()
SlashCmdList.GOLDORACLE("set fontsize 30"); SlashCmdList.GOLDORACLE("set scale 90"); SlashCmdList.GOLDORACLE("set theme arcane"); SlashCmdList.GOLDORACLE("set theme nope")
print("font", ns.db.opts.fontSize, "scale", ns.db.opts.scale, "theme", ns.db.opts.theme, "rowH", ns.RowH())
-- RowList unit test
local parent = CreateFrame("Frame")
local selectedKey, sorted
local L = ns.RowList(parent, 0, 0, 500, { rows = 3, icon = true, cols = { {key="a", label="A", w=100, sort=true} },
  onSelect = function(it) selectedKey = it.key end, onSort = function(k) sorted = k end, menu = function() return {} end })
local items = {}
for i = 1, 10 do items[i] = { key = "k"..i, cols = { a = "row "..i } } end
L:SetItems(items)
print("visible first", L.rows[1].item.key, "offset", L.offset)
L.offset = 7; L:Refresh(); print("after scroll first", L.rows[1].item.key)
L.offset = 99; L:SetItems(items); print("clamped offset", L.offset)
L.selected = "k9"; print("selected", L:GetSelected().key)
L:SetItems({}, "Nothing here"); print("empty ok", rawget(L.rows[1], "item") == nil)
print("\nHISTORY")
ns.db.historyLoaded = nil; for k in pairs(ns.db.newsSeen) do if k:find("^hist:") then ns.db.newsSeen[k] = nil end end; ns.db.signals = {}
NOW = os.time()
ns.LoadHistory()
local seen = {}
for _, s in ipairs(ns.db.signals) do
  if s.src and s.src:find("hotfix") and not seen[s.name .. s.kind] then
    seen[s.name .. s.kind] = true
    print(string.format("  %-28s %s %.2f %-6s %s [%s]", s.name, s.dir > 0 and "UP  " or "DOWN", s.mag, s.kind, s.reason, s.src))
  end
end
ns.LoadHistory()  -- second time must add nothing
SlashCmdList.GOLDORACLE("history Gromsblood")
SlashCmdList.GOLDORACLE("horizon 30")
print("horizons", table.concat(ns.Horizons, ","))
local p = ns.Predict(8846, 7); print((ns.FormatForecast(p, true):gsub("|c%x%x%x%x%x%x%x%x",""):gsub("|r","")))
print("\nHEALTH")
GetBuildInfo = function() return "1.60.2", "71500", "Dec 20 2026", 16002 end
SlashCmdList.GOLDORACLE("check")
local saved = C_AuctionHouse.PlaceBid; C_AuctionHouse.PlaceBid = nil
ns.LoginHealth()
C_AuctionHouse.PlaceBid = saved
-- forecasts cache: tooltips and list refreshes reuse a forecast for a few seconds; a new
-- price for the item drops it at once. The rest of these tests change prices directly.
do
  ns.PRED_TTL = 3
  local saveGT = GetTime; local tt = 5000; GetTime = function() return tt end
  local a = ns.Predict(13468, 7)
  assert(ns.Predict(13468, 7) == a, "forecast not reused")
  ns.RecordPrice(13468, (a.cur or 400000) + 1000, "Black Lotus", 1)
  assert(ns.Predict(13468, 7) ~= a, "new price kept the old forecast")
  tt = tt + 5
  local b = ns.Predict(13468, 7); tt = tt + 5
  assert(ns.Predict(13468, 7) ~= b, "forecast kept past its time")
  GetTime = saveGT; ns.PRED_TTL = 0
  print("forecast cache check: ok")
end
-- market history brings listed counts: the chart's volume bars have something to show
do
  local saveM, saveGen = GoldOracle_Market, ns.db.marketGenerated
  local t = ns.Now() - 3 * 3600
  ns.db.prices[777001] = { { t + 60, 5000 } }                  -- a price you scanned, no count
  GoldOracle_Market = { generated = ns.Now() - 60, factionHouse = "Test", items = {
    [777001] = { f = { min = 5100, ts = ns.Now() - 600, qty = 30, hist = { { t, 5000, 120 }, { t - 21600, 5200, 90 } } } } } }
  ns.LoadMarket()
  local h = ns.db.prices[777001]
  local withQ = 0
  for _, s in ipairs(h) do if s[3] then withQ = withQ + 1 end end
  assert(withQ >= 3, "listed counts not kept: " .. withQ)
  GoldOracle_Market, ns.db.marketGenerated = saveM, saveGen
  ns.db.prices[777001] = nil
  if saveM then ns.market = saveM end
  print("market listed counts check: ok")
end
-- saved data from the broken ledger is cleaned on load
do
  local db = { ledger = { events = { {type="bought", name="X", qty=0, cost=500, t=1}, {type="sold", name="Y", qty=2, net=10, t=1} },
    stock = { X = { bought = 0, cost = 500, crafted = 0, looted = 0 } }, mailSeen = {} } }
  db = ns.InitDB(db)
  assert(#db.ledger.events == 1 and db.ledger.events[1].name == "Y", "broken ledger entries kept")
  assert(db.ledger.stock.X.cost == 0, "stock cost not reset")
  print("ledger cleanup check: ok")
end
-- hotfix links: a news post's link reaches the forecast reasons and the copy box
do
  GoldOracle_ExternalNews = { generated = 1, posts = { { id = "eu-1-1", title = "Hotfixes test", date = NOW,
    url = "https://eu.forums.blizzard.com/en/wow/t/1/1", text = "Gromsblood now drops less often." } } }
  ns.ProcessExternalNews()
  local p = ns.Predict(8846, 7)
  local url
  for _, r in ipairs(p.reasons) do if r.url then url = r.url end end
  assert(url == "https://eu.forums.blizzard.com/en/wow/t/1/1", "reason lost its link: " .. tostring(url))
  local links = {}
  local text = ns.FormatForecast(p, true, links)
  assert(text:find("|Hgoldoracle:link:1|h[source]|h", 1, true), "no clickable [source] link")
  assert(links[1].url == url, "link table")
  assert(not ns.FormatForecast(p, false):find("|H", 1, true), "tooltip line must not carry links")
  ns.ShowLink(url, "Hotfixes test")
  assert(ns.HistoryURL("2026-12-11 hotfix") == ns.HotfixURL, "history hotfix link")
  assert(ns.HistoryURL("2026-12-09 hotfix") == nil, "raid opening is not a hotfix post")
  print("hotfix links check: ok")
end
-- tooltip: price lines and the verdict, full forecast with Shift
do
  local cb
  TooltipDataProcessor.AddTooltipPostCall = function(_, fn) cb = fn end
  ns.HookTooltip()
  local lines = {}
  local tt = { AddLine = function(_, t) lines[#lines + 1] = t end }
  ns.db.watch[8846] = true
  local savedP = ns.db.prices[8846]
  ns.db.prices[8846] = { { ns.Now() - 5 * 3600 - 60, 7000 } }; ns.ForgetPrediction(8846)
  cb(tt, { id = 8846 })
  assert(lines[#lines - 1]:find("Latest:|r |cff5cff8a5h", 1, true), "age: " .. lines[#lines - 1])
  local function plainOf(l) return (l:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  -- price lines first: Auction: ..., (Last 24h: ... sold), Latest: 5h; then the verdict
  assert(plainOf(lines[2]):find("^Auction: "), "no auction price line: " .. tostring(lines[2]))
  assert(plainOf(lines[#lines - 1]):find("^Latest: %d+[hd]$") or plainOf(lines[#lines - 1]) == "Latest: <1h", plainOf(lines[#lines - 1]))
  assert(lines[#lines]:find("GoldOracle: ", 1, true), "verdict line last")
  local plain = plainOf(lines[#lines])
  assert(plain == "GoldOracle: BUY" or plain == "GoldOracle: SELL" or plain == "GoldOracle: HOLD", plain)
  local oldShift, oldCount = IsShiftKeyDown, GetItemCount
  IsShiftKeyDown = function() return true end
  GetItemCount = function(id) return id == 8846 and 20 or 0 end
  lines = {}; cb(tt, { id = 8846 })
  assert(#lines > 5, "Shift should show the full forecast")
  local yours
  for _, l in ipairs(lines) do if l:find("Your ", 1, true) then yours = l end end
  assert(yours and yours:find("after the 5% cut", 1, true), "Shift: value of the ones you have")
  IsShiftKeyDown, GetItemCount = oldShift, oldCount
  ns.db.prices[8846] = savedP; ns.ForgetPrediction(8846)
  -- an item GoldOracle doesn't track: price from the companion's every-item table
  local saveM = ns.market
  ns.market = { items = {}, allTs = ns.Now() - 3 * 86400, all = { [3825] = { 1150, 12, 4 } } }
  lines = {}; cb(tt, { id = 3825 })
  local got = {}
  for _, l in ipairs(lines) do got[#got + 1] = (l:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
  local function noIcons(x) return (x:gsub("|T.-|t", "")) end
  assert(noIcons(got[2]) == "Auction: 11 50" and got[3] == "Last 24h: 4 sold" and got[4] == "Latest: 3d" and #got == 4,
    table.concat(got, " / "))
  assert(lines[2]:find("UI-SilverIcon", 1, true) and lines[2]:find("UI-CopperIcon", 1, true), "coin icons")
  ns.market = saveM
  print("tooltip check: ok (" .. plain .. ")")
end
-- net worth per character: recorded per character, picker shows one character
do
  ns.db.chars["Zug"] = ns.db.chars["Zug"] or { gold = 0, bags = {}, bank = {} }
  ns.db.chars["Zug"].gold = 5000000
  ns.db.chars["Alt"] = { gold = 2000000, bags = {}, bank = {}, class = "MAGE" }
  ns.RecordWorth(true)
  local last = ns.db.money.worth[#ns.db.money.worth]
  assert(last[4] and last[4]["Alt"] and last[4]["Alt"] >= 2000000, "per-character worth recorded")
  local pts = ns.WorthPoints("Alt")
  assert(#pts >= 1 and pts[#pts][2] >= 2000000, "one character's points")
  ns.db.opts.worthChar = "Alt"
  ns.ToggleLedger(); ns.RefreshLedgerUI()
  ns.db.opts.worthChar = nil
  ns.SetLedgerView("inv"); ns.SetLedgerView("overview")
  ns.ToggleLedger()
  print("net worth per character check: ok")
end
-- themes switch live with the windows open; inline pictures and their fallback
do
  ns.ToggleMain(); ns.ToggleOperations(); ns.ToggleLedger()
  for _, k in ipairs({ "horde", "arcane", "frost", "noir", "gold" }) do
    ns.SetTheme(k)
    assert(ns.Skin.key == k and ns.db.opts.theme == k, "theme " .. k)
  end
  assert(ns.Glyph("dot", "accent"):find("|T", 1, true), "inline picture")
  local media = ns.MEDIA; ns.MEDIA = nil
  assert(ns.Glyph("down") == "v", "plain fallback without the images")
  ns.MEDIA = media
  for _, p in pairs(ns.panes) do p:Hide() end
  print("live theme check: ok")
end
-- daily rhythm: best hours from a profile, flip plans, my flips, the Flip tab
do
  local hp, hq, hs = {}, {}, {}
  for h = 0, 23 do
    hp[h + 1] = (h == 4 and 900) or (h == 19 and 1120) or (h == 3 and 1000) or 1000
    hq[h + 1] = h == 4 and 1500 or 1000
    hs[h + 1] = (h >= 18 and h <= 20) and 10 or 1
  end
  hp[3] = 1100   -- dear at 02:00 but nobody buys then: not the sell hour
  ns.market = ns.market or {}
  ns.market.items = ns.market.items or {}
  ns.market.items[4242] = { f = { min = 10000, ts = ns.Now(), hp = hp, hq = hq, hs = hs, hd = 10 } }
  ns.ClearCache()
  local prof = ns.HourProfile(4242)
  assert(prof and prof.src == "companion", "profile from market data")
  local bh = ns.BestHours(prof)
  assert(bh.buy == 4, "cheapest hour is the buy hour: " .. tostring(bh.buy))
  assert(bh.sell == 19, "dearest hour with buyers is the sell hour: " .. tostring(bh.sell))
  assert(bh.spread > 0.2, "swing")
  local p = ns.FlipPlan(4242)
  assert(p and p.sellAt > p.buyAt and p.each > 0 and p.qty >= 1, "flip plan")
  local found
  for _, c in ipairs(ns.FlipCandidates()) do if c.id == 4242 then found = c end end
  assert(found, "item is a flip candidate")
  ns.AddFlip(p)
  local st = ns.FlipStatus(4242)
  assert(st and st.stage == "buy", "new flip waits to buy")
  ns.OpenFlip("today"); ns.FlipSelect(1)
  ns.OpenFlip("mine"); ns.FlipSelect(1)
  ns.OpenFlip("results")
  ns.FlipRemind()
  ns.RemoveFlip(4242)
  assert(not ns.FlipList()[4242], "flip removed")
  ns.market.items[4242] = nil
  for _, pn in pairs(ns.panes) do pn:Hide() end
  print("flip check: ok")
end
-- addons-list click opens the window; errors are printed instead of thrown
do
  for _, p in pairs(ns.panes) do p:Hide() end
  GoldOracle_OnAddonCompartmentClick(nil, "LeftButton")
  local before = #printed
  local boom = ns.Safe(function() error("test failure") end, "test")
  boom()
  assert(#printed > before and printed[before + 1]:find("test failure", 1, true), "error not printed")
  print("addons list + error report check: ok")
end
-- Material cost is a small influence even far below break-even.
do
  local now = ns.Now()
  local function setPrice(id, p) ns.db.prices[id] = { { now - 60, p } }; ns.ForgetPrediction(id) end
  setPrice(8846, 5000); setPrice(13423, 3000); setPrice(13468, 400000)   -- Gromsblood, Stonescale, Lotus
  setPrice(13510, 300000)                                                  -- Titans at 30g
  local fl = ns.CraftFloor(13510)
  local want = math.floor((20 * 5000 + 6 * 3000 + 400000) / 0.95 + 0.5)
  assert(fl == want, "floor " .. tostring(fl) .. " want " .. want)
  local p = ns.Predict(13510, 7)
  assert(p.contrib.floor <= 0.03 and p.target < fl * 0.85, "material cost forced a price jump")
  local found
  for _, r in ipairs(p.reasons) do if r.kind == "floor" then found = r.text end end
  assert(found and found:find("below material cost", 1, true), "no floor reason")
  -- a flask already above its floor is left alone
  setPrice(13510, 900000)
  local q = ns.Predict(13510, 7)
  for _, r in ipairs(q.reasons) do assert(r.kind ~= "floor", "floor applied above break-even") end
  -- your own recipe beats the built-in one
  ns.CharData().crafts[999001] = { out = 13510, reagents = { [8846] = 10 }, qMin = 1 }
  assert(ns.CraftFloor(13510) == math.floor(10 * 5000 / 0.95 + 0.5), "own recipe not used")
  ns.CharData().crafts[999001] = nil
  print("craft floor check: ok (" .. found .. ")")
end
-- announcements: dates to the calendar, named raids/zones/professions linked to items
do
  local before = #ns.db.events
  local post = "Blackwing Lair opens on January 13 for all WoW: Forever realms. " ..
    "Phase 2 begins February 3. " ..
    "Herb nodes in Felwood will respawn faster. " ..
    "New alchemy recipes are on the way. " ..
    "Scheduled maintenance on December 18 will restart all realms."
  local sigs, evs = ns.ParseAnnouncement(post, "Forever roadmap", NOW)
  local names = {}
  for _, e in ipairs(evs) do names[#names + 1] = e.name .. "@" .. date("%m-%d", e.t) .. ":" .. e.kind end
  print("announce events", table.concat(names, " | "))
  assert(#evs == 2, "expected 2 events, got " .. #evs)
  assert(evs[1].name == "Blackwing Lair" and evs[1].kind == "raid" and date("%m-%d", evs[1].t) == "01-13", "BWL event")
  assert(date("%m-%d", evs[2].t) == "02-03" and evs[2].t > NOW, "phase 2 date must be next February")
  local felwood, alchemy, flask
  for _, s in ipairs(sigs) do
    assert(s.kind == "announce")
    if s.id == 8846 and s.dir == -1 then felwood = s.reason end       -- Gromsblood grows in Felwood
    if s.id == 13463 and s.dir == 1 and s.reason:find("Alchemy") then alchemy = s.reason end
    if s.id == 13510 and s.dir == 1 then flask = s.reason end
  end
  assert(felwood and felwood:find("Felwood"), "Felwood link missing")
  assert(alchemy, "alchemy -> herbs link missing")
  assert(flask and flask:find("Blackwing Lair"), "raid -> flask link missing")
  -- through the normal news path: saved once, with the post link
  GoldOracle_ExternalNews = { generated = 2, posts = { { id = "eu-9-1", title = "Forever roadmap", date = NOW,
    url = "https://eu.forums.blizzard.com/en/wow/t/9/1", text = post } } }
  ns.ProcessExternalNews(); ns.ProcessExternalNews()
  assert(#ns.db.events == before + 2, "events duplicated or missing: " .. (#ns.db.events - before))
  local p = ns.Predict(13510, 7)
  local hasAnn
  for _, r in ipairs(p.reasons) do if r.kind == "announce" and r.url then hasAnn = r.text end end
  assert(hasAnn, "flask forecast has no linked announcement reason")
  assert(ns.KindLabels.announce, "grading label")
  print("announcement check: ok (" .. hasAnn .. ")")
  -- a zone named in passing is not farming news
  local noise = "Removed two enemies that spawned directly outside of the Barrow Deeps instance portal in Winterspring. " ..
    "Venomhide Ravasaur no longer requires Raptor Riding, matching the Winterspring Frostsaber."
  local ns2 = ns.ParseAnnouncement(noise, "hotfixes", NOW)
  assert(#ns2 == 0, "zone mentioned in passing made " .. #ns2 .. " signal(s): " .. (ns2[1] and ns2[1].reason or ""))
  local real = ns.ParseAnnouncement("Herb nodes in Felwood have been removed from the cave.", "hotfixes", NOW)
  local felDown
  for _, s in ipairs(real) do if s.dir == 1 and s.reason:find("Felwood") then felDown = true end end
  assert(felDown, "removing herb nodes is less supply")
  -- old saved signals with the loose rule are cleaned at login
  table.insert(ns.db.signals, { id = 8171, name = "Rugged Hide", kind = "announce", dir = 1, mag = 0.04, conf = 0.4, t = NOW,
    reason = "blue post: Winterspring farming gets harder, less supply", line = noise:sub(1, 120) })
  assert(ns.CleanAnnounceSignals() == 1, "old loose signal not cleaned")
  print("blue-post noise check: ok")
end
-- rolling hotfix posts: sections dated by the day they went live, edits re-read, known changes skipped
do
  local secs = ns.SplitDatedSections("Intro line.\nDecember 10, 2026\nTrap fixes.\nDecember 11, 2026\nFlask of Distilled Wisdom now requires 20 Dreamfoil and 6 Icecap (down from 30 and 10).", NOW)
  assert(#secs == 3 and secs[2].tag == "2026-12-10" and secs[3].tag == "2026-12-11", "sections")
  assert(date("%Y-%m-%d", secs[3].t) == "2026-12-11", "section date")
  -- the Dec 11 flask change is already in the built-in history: a post repeating it adds nothing
  local function count(kind, name, day)
    local n = 0
    for _, s in ipairs(ns.db.signals) do
      if s.kind == kind and s.name == name and date("%Y-%m-%d", s.t) == day then n = n + 1 end
    end
    return n
  end
  ns.db.historyLoaded = 0                       -- an earlier step swapped in a fresh saved-data table
  for k in pairs(ns.db.newsSeen) do if k:find("^hist:") then ns.db.newsSeen[k] = nil end end
  ns.LoadHistory()
  local before = count("craft", "Dreamfoil", "2026-12-11")
  assert(before == 1, "history should hold the Dec 11 Dreamfoil change: " .. before)
  local post = { id = "us-2403040-23", title = "WoW: Forever Hotfixes - December 14, 2026 (post 23)", date = NOW,
    url = "https://us.forums.blizzard.com/en/wow/t/2403040/23",
    text = "December 11, 2026\nFlask of Distilled Wisdom now requires 20 Dreamfoil and 6 Icecap (down from 30 and 10)." }
  -- pretend 0.13.0 had read this post whole and dated everything Dec 14
  ns.db.newsSeen["post:us-2403040-23"] = true
  table.insert(ns.db.signals, { name = "Dreamfoil", id = 13463, kind = "craft", dir = -1, mag = 0.2, conf = 0.75,
    mag = 0.1, conf = 0.5, reason = "old", src = post.title, url = post.url, t = time({ year = 2026, month = 12, day = 14, hour = 12 }) })
  GoldOracle_ExternalNews = { generated = 3, posts = { post } }
  ns.ProcessExternalNews()
  assert(count("craft", "Dreamfoil", "2026-12-14") == 0, "wrongly dated signal not removed")
  assert(count("craft", "Dreamfoil", "2026-12-11") == before, "repeated change was added again")
  -- Blizzard edits the post to add Dec 14: only the new section is read
  post.text = post.text .. "\nDecember 14, 2026\nArcane Crystal now drops less often."
  local n0 = #ns.db.signals
  ns.ProcessExternalNews()
  assert(#ns.db.signals == n0 + 1 and ns.db.signals[#ns.db.signals].name == "Arcane Crystal", "edited post not re-read")
  assert(date("%Y-%m-%d", ns.db.signals[#ns.db.signals].t) == "2026-12-14", "new section date")
  print("rolling post check: ok")
end
-- already priced in: a change that already moved the price leaves less to forecast
do
  local saveNow = NOW
  local id = 13467   -- Icecap
  ns.db.signals = {}
  NOW = time({ year = 2026, month = 12, day = 15, hour = 12 })
  local t0 = time({ year = 2026, month = 12, day = 11, hour = 12 })
  ns.db.prices[id] = { { t0, 10000 }, { NOW - 60, 9000 } }       -- already fell 10%
  table.insert(ns.db.signals, { id = id, name = "Icecap", kind = "craft", dir = -1, mag = 0.3, conf = 1, reason = "test cut", src = "t", t = t0 })
  local p = ns.Predict(id, 7)
  local r
  for _, x in ipairs(p.reasons) do if x.kind == "craft" then r = x end end
  assert(r and r.text:find("already moved %-10%% of an expected %-30%%"), "no priced-in note: " .. tostring(r and r.text))
  assert(math.abs(r.v) < 0.25, "should expect only the remaining ~20%: " .. r.v)
  ns.db.prices[id] = { { t0, 10000 }, { NOW - 60, 6500 } }        -- already fell more than expected
  p = ns.Predict(id, 7)
  for _, x in ipairs(p.reasons) do assert(x.kind ~= "craft", "fully priced-in change still counted") end
  NOW = saveNow
  print("priced-in check: ok (" .. r.text .. ")")
end
-- direction words: "now drops less often" is less, "now drops from X" alone is more
do
  local function dirOf(line)
    local s = ns.ParseNotes(line, "t", NOW)[1]
    return s and s.kind, s and s.dir, s and s.reason
  end
  local k, d, why = dirOf("Arcane Crystal now drops less often.")
  assert(k == "drop" and d == 1, "less often should mean less supply, price up: " .. tostring(d) .. " " .. tostring(why))
  k, d = dirOf("Arcane Crystal now drops more often.")
  assert(k == "drop" and d == -1, "more often: price down")
  k, d = dirOf("Arcane Crystal now drops from Thorium Veins.")
  assert(k == "drop" and d == -1, "new drop source: price down")
  k, d = dirOf("Arcane Crystal drop rate reduced.")
  assert(k == "drop" and d == 1, "drop rate reduced: price up")
  print("direction words check: ok")
end
-- grading: right means the real change landed within 4 points of the forecast
do
  local saved = ns.db.grades
  ns.db.grades = {
    { t = ns.Now(), id = 1, pct = -0.24, actual = -0.01 },                 -- old-style grade, no dirHit: wrong both ways
    { t = ns.Now(), id = 1, pct = -0.24, actual = -0.05, dirHit = true },  -- direction right, size wrong
    { t = ns.Now(), id = 1, pct = -0.24, actual = -0.21, dirHit = true },  -- within 4 points: right
  }
  local a = ns.Accuracy(60)
  assert(a.n == 3 and math.abs(a.hitRate - 1/3) < 1e-9, "hit rate " .. tostring(a.hitRate))
  assert(math.abs(a.dirRate - 2/3) < 1e-9, "direction rate " .. tostring(a.dirRate))
  local n, hits = ns.ItemTrackRecord(1)
  assert(n == 3 and hits == 1, "item track record")
  ns.db.grades = saved
  print("grading margin check: ok")
end
-- price chart: history line, dashed forecast, hotfix / blue post / event markers
do
  local c = ns.Chart(CreateFrame("Frame"))
  rawset(c.plot, "GetWidth", function() return 380 end)
  rawset(c.plot, "GetHeight", function() return 160 end)
  local id, now = 13463, ns.Now()
  ns.db.prices[id] = {}
  for i = 14, 0, -1 do table.insert(ns.db.prices[id], { now - i * 86400, 8000 + i * 50 }) end
  ns.db.signals = {
    { id = id, name = "Dreamfoil", kind = "craft", dir = -1, mag = 0.2, conf = 0.75, reason = "recipes need less of it",
      src = "2026-12-11 hotfix", t = now - 4 * 86400 },
    { id = id, name = "Dreamfoil", kind = "announce", dir = 1, mag = 0.05, conf = 0.4, reason = "blue post: Alchemy",
      src = "Forever roadmap", url = "https://example.invalid/post", t = now - 2 * 86400 },
    { id = id, name = "Dreamfoil", kind = "craft", dir = -1, mag = 0.2, conf = 0.75, reason = "too old to show",
      src = "old", t = now - 40 * 86400 },
  }
  ns.db.events = { { name = "Phase 3", t = now + 3 * 86400, kind = "launch", auto = true } }   -- launches move herbs
  local p = ns.Predict(id, 7)
  c:SetForecast(p)
  assert(c.usedMarks == 3, "expected 3 markers (hotfix, blue post, event), got " .. c.usedMarks)
  assert(c.marks[2].url == "https://example.invalid/post", "blue post marker keeps its link")
  assert(c.usedLines > 40, "price line + dashed forecast should draw many segments: " .. c.usedLines)
  local used = c.usedLines
  c:SetForecast(p)                                 -- redraw reuses the same pieces
  assert(c.usedLines == used and #c.lines == used, "chart pieces not reused")
  ns.db.prices[id] = { { now, 8000 } }
  c:SetForecast(ns.Predict(id, 7))
  assert(c.usedLines == 0 and c.empty:GetText():find("Not enough price history", 1, true), "empty state")
  ns.db.events = {}
  print("chart check: ok (" .. used .. " segments)")
end
-- long price history: older than two weeks thinned to one price per day
do
  local now = ns.Now()
  local h = {}
  for i = 40 * 24, 0, -1 do h[#h + 1] = { now - i * 3600, 1000 + i } end      -- hourly for 40 days
  ns.CompactPrices(h, now)
  local old = 0
  for _, s in ipairs(h) do if s[1] < now - 14 * 86400 then old = old + 1 end end
  assert(old <= 27 and #h <= 600, "old " .. old .. " total " .. #h)
  for i = 2, #h do assert(h[i][1] > h[i - 1][1], "order kept") end
  print("price thinning check: ok (" .. #h .. " kept)")
end
-- chart: zoom, move, hover
do
  local c = ns.Chart(CreateFrame("Frame"))
  rawset(c.plot, "GetWidth", function() return 400 end)
  rawset(c.plot, "GetHeight", function() return 160 end)
  local id, now = 13463, ns.Now()
  ns.db.prices[id] = {}
  for i = 30, 0, -1 do table.insert(ns.db.prices[id], { now - i * 86400, 8000 + i * 30 }) end
  local p = ns.Predict(id, 7)
  c:SetForecast(p)
  local span0 = c.t1 - c.t0
  c:Zoom(2, 200)                                        -- wheel up twice in the middle
  assert(c.t1 - c.t0 < span0 * 0.7, "zoom in")
  c:Zoom(-20, 200)                                      -- zoom far out: stops at the first price
  assert(c.t0 >= now - 30 * 86400 - 1, "zoomed past the first price")
  c:Zoom(3, 400)                                        -- zoom in at the right edge (today)
  local t1 = c.t1
  c:Pan(-5 * 86400)                                     -- drag left = earlier
  assert(c.t1 < t1, "pan earlier")
  c:Pan(100 * 86400)                                    -- can't move past the forecast's end
  assert(c.t1 <= now + 7 * 86400 + 1, "panned past the forecast")
  c:Crosshair(120)
  assert(c.hover and c.crossText:GetText():find("g", 1, true) or c.crossText:GetText():find("s", 1, true), "hover label")
  c:ResetView()
  assert(math.abs((c.t1 - c.t0) - span0) < 1, "reset")
  c:SetForecast(ns.Predict(13510, 7))                   -- another item starts at the default view
  print("chart interaction check: ok")
end
-- big moves: a calendar event that moves nothing for this item is never named as its cause
do
  local c = ns.Chart(CreateFrame("Frame"))
  rawset(c.plot, "GetWidth", function() return 600 end)
  rawset(c.plot, "GetHeight", function() return 200 end)
  local id, now = 13463, ns.Now()
  ns.db.prices[id] = {}
  for i = 10, 0, -1 do
    table.insert(ns.db.prices[id], { now - i * 86400, (i <= 5 and i >= 3) and 6000 or 10000 })   -- a 40% dip
  end
  local keepEv, keepSig = ns.db.events, ns.db.signals
  ns.db.signals = {}
  ns.db.events = { { name = "Call to Arms: Arathi Basin", t = now - 6 * 86400, endT = now - 1 * 86400, kind = "holiday", cal = true } }
  c:SetForecast(ns.Predict(id, 7))
  local m = c:MoveAt(now - 4 * 86400)
  assert(m, "the dip is found")
  assert(not m.cause, "an unrelated event named as the cause: " .. tostring(m.cause and m.cause.label))
  ns.db.events[1].items = { id }                                     -- one that does move it
  ns.ClearCache(); c:SetForecast(ns.Predict(id, 7))
  m = c:MoveAt(now - 4 * 86400)
  assert(m and m.cause and m.cause.label == "Call to Arms: Arathi Basin", "a related event is the cause")
  ns.db.events, ns.db.signals = keepEv, keepSig
  print("move causes: only related events: ok")
end
-- footer: today's posts, one per post (not per item); hover text and a window that stays
do
  local now, keep = ns.Now(), ns.db.signals
  ns.db.signals = {
    { id = 13463, name = "Dreamfoil", kind = "announce", dir = -1, mag = 0.1, conf = 0.5, reason = "easier to get", src = "Herbalism changes", url = "https://example.invalid/a", t = now - 3600 },
    { id = 13464, name = "Golden Sansam", kind = "announce", dir = -1, mag = 0.1, conf = 0.5, reason = "easier to get", src = "Herbalism changes", url = "https://example.invalid/a", t = now - 3600 },
    { id = 13510, name = "Flask of the Titans", kind = "craft", dir = 1, mag = 0.1, conf = 0.5, reason = "needs more", src = "2026-12-18 hotfix", t = now - 7200 },
    { id = 8846, name = "Gromsblood", kind = "craft", dir = 1, mag = 0.1, conf = 0.5, reason = "old", src = "old hotfix", t = now - 3 * 86400 },
    { id = 13467, name = "Icecap", kind = "vendor", dir = 1, mag = 0.1, conf = 0.5, reason = "seen", src = "seen in game", t = now - 60 },
  }
  local posts = ns.TodayPosts()
  assert(#posts == 2, "two posts today, got " .. #posts)
  assert(posts[1].title == "Herbalism changes" and #posts[1].items == 2, "a post groups its items")
  assert(ns.TodayPostsTitle(posts) == "2 new posts today", ns.TodayPostsTitle(posts))
  local txt = ns.TodayPostsText(posts)
  assert(txt:find("Herbalism changes", 1, true) and txt:find("Flask of the Titans", 1, true), "hover text names posts and items")
  assert(not txt:find("Gromsblood", 1, true) and not txt:find("Icecap", 1, true), "old posts and own scans left out")
  ns.ShowPane("forecast"); ns.RefreshUI()
  ns.ShowTodayPosts()
  local w = ns.TodayPostsWindow()
  assert(w:IsShown() and w.cards[1]:IsShown() and w.cards[2]:IsShown(), "window shows both posts")
  assert(w.cards[1].link.url == "https://example.invalid/a" and type(w.cards[2].link.url) ~= "string", "copy link only where there is one: " .. tostring(w.cards[1].link.url))
  w:Hide()
  ns.db.signals = keep
  print("today's posts check: ok")
end
-- blue posts: an item named outright gets a bigger effect than the topic's other items, and is watched
do
  local keepSig, keepClock = ns.db.signals, ns.clock
  local now = ns.Now()
  local title = "Wowhead: Massive Buffs to Herbalism in WoW: Forever - Black Lotus from Random Flowers"
  local text = "Herbalism has just received a massive buff, as Black Lotus is dropping from random flowers and nodes are granting more herbs!"
  local sigs = ns.ParseAnnouncement(text, title, now - 3600)
  local lotus, sungrass
  for _, x in ipairs(sigs) do
    if x.id == 13468 then lotus = x end
    if x.id == 8838 then sungrass = x end
  end
  assert(lotus and lotus.dir == -1 and lotus.watch, "Black Lotus named: watched, more supply")
  assert(lotus.mag * lotus.conf >= 0.15, "named + strong + in title: big effect, got " .. lotus.mag * lotus.conf)
  assert(lotus.line and lotus.line:find("random flowers", 1, true), "quotes the sentence, not the title")
  assert(not sungrass or (not sungrass.watch and sungrass.mag * sungrass.conf < 0.05), "other herbs keep the small nudge")
  assert(#ns.ParseAnnouncement("Black Lotus is a herb.", "Herbalism notes", now) == 0, "a name with no change says nothing")

  -- watched: 5% the predicted way within a day doubles it; after a day it locks at that size
  ns.db.signals = { lotus }
  lotus.t = now - 3600
  ns.db.prices[13468] = { { now - 3700, 100000 }, { now - 60, 98000 } }
  ns.UpdateWatched(now)
  assert(not lotus.boost, "2% isn't enough")
  ns.ClearCache()
  local before = ns.Predict(13468, 7).pct
  ns.db.prices[13468][3] = { now, 93000 }                              -- down 7%, as the post said
  local printed = {}
  local p0 = ns.Print; ns.Print = function(m) printed[#printed + 1] = m end
  ns.UpdateWatched(now)
  ns.Print = p0
  assert(lotus.boost == 2, "confirmed: doubled")
  assert(printed[1] and printed[1]:find("Black Lotus", 1, true), "chat message on by default")
  ns.db.opts.watchChat = false
  local mag = lotus.mag
  ns.clock = function() return now + 2 * 86400 end
  ns.UpdateWatched(now + 2 * 86400)
  assert(lotus.locked and not lotus.boost and math.abs(lotus.mag - mag * 2) < 1e-9, "locked in at the doubled size")
  ns.UpdateWatched(now + 3 * 86400)
  assert(math.abs(lotus.mag - mag * 2) < 1e-9, "no more doubling after the lock")
  ns.clock, ns.db.signals, ns.db.opts.watchChat = keepClock, keepSig, nil
  ns.ClearCache()
  assert(before < 0, "Black Lotus forecast to fall")
  print("watched posts check: ok")
end
-- a named item that has already fallen a lot: the forecast aims at where the post says it
-- ends up (from the price before the post), and the old average doesn't pull it back up
do
  local keepSig, keepMarket = ns.db.signals, ns.market
  local now = ns.Now()
  local id = 13468
  local keepPrices = ns.db.prices[id]
  ns.db.prices[id] = {}
  for k = 72, 5, -1 do table.insert(ns.db.prices[id], { now - k * 3600, 150000 }) end
  table.insert(ns.db.prices[id], { now - 3 * 3600, 83000 })
  table.insert(ns.db.prices[id], { now - 60, 94800 })
  local sig = ns.ParseAnnouncement("Black Lotus is now dropping from random flowers, a massive buff to Herbalism.",
    "Massive Buffs to Herbalism - Black Lotus from Random Flowers", now - 4 * 3600)
  local lotus
  for _, x in ipairs(sig) do if x.id == id then lotus = x end end
  assert(lotus and lotus.mag >= 0.6, "named, strong, in the title: big")
  lotus.boost = 2                                                     -- it fell well past 5% within the day
  ns.db.signals = { lotus }
  -- a statistical model that would pull it back up 30%
  ns.market = { generated = now, items = { [id] = { f = { m = { h1 = 0.1, h3 = 0.2, h7 = 0.26, skill = 0.3, hit = 0.6, bt = 10 } } } } }
  ns.ClearCache()
  local p = ns.Predict(id, 7)
  local full = -lotus.mag * 2 * lotus.conf
  local aim = 150000 * (1 + math.max(-0.6, full))
  assert(p.pct < -0.1, "still expected to fall further, got " .. p.pct)
  assert(math.abs(p.target - aim) / aim < 0.25, string.format("aims near %d, got %d", aim, p.target))
  ns.db.signals, ns.market, ns.db.prices[id] = keepSig, keepMarket, keepPrices
  ns.ClearCache()
  print("named item already falling: ok (" .. string.format("%+.0f%%", p.pct * 100) .. ")")
end
-- confidence: the same reasons give about the same confidence over 1, 3 and 7 days
do
  local keepSig = ns.db.signals
  local now = ns.Now()
  ns.db.signals = { { id = 13463, name = "Dreamfoil", kind = "craft", dir = 1, mag = 0.2, conf = 0.8,
    reason = "recipes need more", src = "hotfix", t = now - 3600 } }
  ns.ClearCache()
  local c1, c7 = ns.Predict(13463, 1).confidence, ns.Predict(13463, 7).confidence
  assert(c7 > 0 and math.abs(c1 - c7) / c7 < 0.35, string.format("1 day %.2f vs 7 days %.2f", c1, c7))
  ns.db.signals = keepSig
  ns.ClearCache()
  print("confidence check: ok")
end
-- no crafting floor for things you can loot or gather (Rugged Leather), even with a recipe for it
do
  ns.CharData().crafts[999002] = { out = 8170, reagents = { [4304] = 5 }, qMin = 1 }
  ns.db.prices[4304] = ns.db.prices[4304] or { { ns.Now() - 60, 20000 } }
  assert(ns.CraftFloor(8170) == nil, "Rugged Leather is skinned: no floor")
  ns.CharData().crafts[999002] = nil
  assert(not ns.IsGathered(13512), "flasks are crafted")
  print("gathered items floor check: ok")
end
-- a post about a reagent moves what's made from it, by its share of the material cost
do
  local keepSig, keep = ns.db.signals, {}
  local now = ns.Now()
  local ids = { 13468, 13463, 13465, 13512 }
  for _, i in ipairs(ids) do keep[i] = ns.db.prices[i] end
  local function hist(i, before, after)
    ns.db.prices[i] = { { now - 3 * 86400, before }, { now - 5 * 3600, before }, { now - 60, after } }
  end
  hist(13468, 150000, 150000); hist(13463, 5000, 5000); hist(13465, 1200, 1200); hist(13512, 365000, 365000)
  ns.db.signals = { { id = 13468, name = "Black Lotus", kind = "announce", dir = -1, mag = 0.7, conf = 0.42, boost = 2,
    watch = true, reason = "blue post: easier to get, more supply (named in the post)", src = "Wowhead", t = now - 4 * 3600 } }
  ns.ClearCache()
  local p = ns.Predict(13512, 7)
  local pass
  for _, r in ipairs(p.reasons) do if r.kind == "pass" then pass = r end end
  assert(pass and pass.v < -0.15 and pass.text:find("Black Lotus", 1, true), "flask follows its Black Lotus: " .. tostring(pass and pass.v))
  hist(13512, 365000, 240000)                                       -- the flask already fell past that
  ns.ClearCache()
  p = ns.Predict(13512, 7)
  for _, r in ipairs(p.reasons) do assert(r.kind ~= "pass" or r.v > -0.05, "not counted twice") end
  ns.db.signals = keepSig
  for _, i in ipairs(ids) do ns.db.prices[i] = keep[i] end
  ns.ClearCache()
  print("reagent pass-through check: ok")
end
-- raid nerfs: less demand for consumables, not "harder to get"
do
  local post = "Hyjal Summit changes. All enemies' melee damage reduced by 25%. Bandalar health reduced by 20%. " ..
    "Treants' health reduced by 20%. Thorns aura damage reduced by 15%. Many bosses have too much health."
  local sigs = ns.ParseAnnouncement(post, "Hotfixes", ns.Now())
  local flask
  for _, x in ipairs(sigs) do
    assert(not (x.reason and x.reason:find("harder to get", 1, true)), "a raid nerf isn't less supply: " .. x.reason)
    if x.id == 13512 then flask = x end
  end
  assert(flask and flask.dir == -1 and flask.reason:find("made easier", 1, true), "fewer flasks needed")
  print("raid nerf check: ok")
end
-- the ledger follows the character picked; gold isn't wiped by a 0 read at logout
do
  local keepTx = ns.db.money.tx
  local now = ns.Now()
  ns.db.money.tx = { { t = now - 60, char = "Mainy", amt = 50000, cat = "loot" }, { t = now - 30, char = "Alty", amt = 700, cat = "loot" } }
  assert(#ns.MoneyTransactions(now - 3600, "Alty") == 1, "only the alt's")
  assert(ns.MoneySummary(1, "Alty").inTotal == 700, "the alt's total")
  assert(ns.MoneySummary(1).inTotal >= 50700, "everyone")
  ns.db.money.tx = keepTx
  local gm = GetMoney
  GetMoney = function() return 320000 end
  ns.SnapshotChar("gold")
  local me = ns.CharKey()
  GetMoney = function() return 0 end
  ns.loggingOut = true
  ns.SnapshotChar("bags")
  assert(ns.db.chars[me].gold == 320000, "logout's 0 ignored")
  ns.loggingOut, GetMoney = nil, gm
  print("ledger per character check: ok")
end
-- item listings (not commodities): two identical auctions come as one row, quantity 2, and the
-- price is per item; a vendor snipe isn't found when the vendor pays less than that
do
  local keepAH = C_AuctionHouse
  C_AuctionHouse = setmetatable({
    GetNumItemSearchResults = function() return 1 end,
    GetItemSearchResultInfo = function() return { buyoutAmount = 6295, quantity = 2, auctionID = 77 } end,
  }, { __index = keepAH })
  local keepVP = ns.VendorPrice
  ns.VendorPrice = function(id) if id == 15761 then return 6250 end return keepVP and keepVP(id) end
  ns.OperationsBeginScan("Snipe pass"); ns.scanning = true
  ns.OnItemResults({ itemID = 15761 })
  ns.scanning = false
  for _, d in ipairs(ns.SortDeals(false)) do assert(d.id ~= 15761, "62s 95c each is no vendor deal at 62s 50c") end
  local rows = ns.depth and ns.depth[15761] and ns.depth[15761].rows
  assert(rows and rows[1].p == 6295 and rows[1].q == 2, "per item price, two of them")
  C_AuctionHouse, ns.VendorPrice = keepAH, keepVP
  print("item listing price check: ok")
end
-- buying: only at the price shown, or not at all
do
  local printed = {}
  local p0 = ns.Print; ns.Print = function(m) printed[#printed + 1] = m end
  ns.buy = { id = 13463, qty = 2, total = 1000, maxUnit = 500, stage = "quoting" }
  ns.OnPriceQuote(600, 1200)
  assert(ns.buy.stage == "none" and printed[1] and printed[1]:find("Not bought", 1, true), "dearer: cancelled")
  ns.buy = { id = 13463, qty = 2, total = 1000, maxUnit = 500, stage = "quoting" }
  ns.OnPriceQuote(500, 1000)
  assert(ns.buy.stage == "confirm", "same price: can confirm")
  ns.Print = p0
  ns.buy = nil
  print("strict buy price check: ok")
end
-- a snipe pass shows each deal as soon as its item is searched
do
  ns.OperationsBeginScan("Snipe pass")
  ns.scanning = true
  local id = 13463
  local ref = ns.RefValue(id) or 10000
  ns.OperationsOnListing(id, math.floor(ref * 0.3), 5, "Dreamfoil")
  ns.OperationsOnListing(id, ref, 50, "Dreamfoil")
  ns.OperationsItemDone(id)
  local found = false
  for _, d in ipairs(ns.SortDeals(false)) do if d.id == id then found = true end end
  ns.scanning = false
  assert(found, "the deal is listed before the pass ends")
  print("live snipe check: ok")
end
-- compare: several items at once, picked in a searchable window
do
  local now = ns.Now()
  for _, i in ipairs({ 13463, 13467, 8846 }) do
    ns.db.prices[i] = ns.db.prices[i] or {}
    for k = 10, 1, -1 do table.insert(ns.db.prices[i], { now - k * 86400, 1000 * i % 9000 + k * 10 }) end
  end
  ns.ShowChart(ns.Predict(13463, 7))
  ns.ShowComparePicker()
  ns.SetChartCompares({ { id = 13467, name = "Icecap", pts = ns.db.prices[13467] }, { id = 8846, name = "Gromsblood", pts = ns.db.prices[8846] } })
  assert(#ns.ChartCompares() == 2 and ns.ChartCompares()[2].color, "two items compared, each with a colour")
  ns.RefreshComparePicker()
  ns.SetChartCompares(nil)
  assert(#ns.ChartCompares() == 0, "cleared")
  print("compare several check: ok")
end
-- Market tab: the whole house, unpacked only when opened
do
  local keepMarket = ns.market
  local now = ns.Now()
  local p0 = 150000
  local function b36(n) local d, o = "0123456789abcdefghijklmnopqrstuvwxyz", "" repeat local r = n % 36; o = d:sub(r + 1, r + 1) .. o; n = math.floor(n / 36) until n == 0 return o end
  ns.market = { generated = now, items = keepMarket and keepMarket.items or {}, allTs = now - 600,
    all = { [13468] = { 140000, 12, 3 }, [2589] = { 20, 500, 40 }, [99001] = { 5000, 1 } },
    wideTs = { now - 3 * 86400, now - 2 * 86400, now - 3600, now },
    wide = { [13468] = b36(p0) .. ";+14;=;-a|" .. b36(20) .. ";=;;" .. b36(12) },
    wideDay = { [13468] = "1000,1000,1000,880,880,1000,1000,1000,1000,1000,1000,1000,1000,1000,1000,1000,1000,1000,1120,1120,1000,1000,1000,1000|"
      .. string.rep("1000,", 23) .. "1000|" .. string.rep("1,", 18) .. "9,9,9,1,1,1|6" } }
  local h = ns.WideHistory(13468)
  assert(#h == 4, "four points, got " .. #h)
  assert(h[1][2] == p0 and h[2][2] == math.floor(p0 * (1 + 40 / 2000) + 0.5) and h[3][2] == h[2][2], "prices rebuilt from changes")
  assert(h[4][2] == math.floor(h[3][2] * (1 - 10 / 2000) + 0.5), "a fall")
  assert(h[1][3] == 20 and h[2][3] == 20 and h[3][3] == nil and h[4][3] == 12, "listed amounts")
  assert(ns.WideHistory(13468) == h, "kept after the first unpack")
  local prof = ns.WideDay(13468)
  local bh = ns.BestHours(prof)
  assert(bh.buy == 3 or bh.buy == 4, "cheapest hour from the companion's day")
  ns.ToggleMarket()
  ns.MarketSearch("lotus")
  local items = ns.MarketListItems and ns.MarketListItems() or nil
  ns.MarketSelect(1)
  assert(ns.MarketSelected() == 13468, "search finds Black Lotus")
  local h, a = ns.MarketHistory(13468)
  assert(#h == 4 or #h == 5, "history plus today's price")
  ns.ShowChart(ns.MarketChartData(13468, "Black Lotus", h, a))
  assert(ns.ChartLayer("events") == false and ns.ChartLayer("volume") == true, "big chart: plain, volume only")
  ns.ShowChart(ns.Predict(13468, 7))
  assert(ns.ChartLayer("events") == true, "a normal chart gets its layers back")
  ns.MarketSearch("")
  ns.MarketFind(13468)
  assert(ns.MarketSelected() == 13468, "Alt-click finds it in the Market tab")
  assert(ns.MarketIdFromLink("|cffffffff|Hitem:13468::::::::60:::::|h[Black Lotus]|h|r") == 13468, "id from a link")
  ns.MarketSearch("")
  -- a name the game sends later is kept and used
  ns.GotName(99001, "Glimmering Test Shard")
  assert(ns.ItemName(99001) == "Glimmering Test Shard", "name kept")
  ns.GotName(99002, "")
  assert(ns.ItemName(99002) == nil, "a blank name isn't kept")
  -- Direct lookup must not expand into a substring search when names arrive.
  ns.market = { all = {}, items = {}, allTs = now, generated = now }
  local names = {"Heavy Leather", "Heavy Leather Ball", "Craftsman's Writ: Heavy Leather Ball",
    "Pattern: Heavy Leather Ball", "Heavy Leather Ammo Pouch"}
  for i=1,5 do ns.market.all[99100+i] = { 324, 100, 6-i } end
  ns.GotName(99101, names[1])
  ns.MarketFind(99101)
  for i=2,5 do
    ns.GotName(99100+i, names[i])
    ns.RefreshMarketUI(true)
    assert(#ns.MarketListItems()==1 and ns.MarketListItems()[1].itemID==99101)
    assert(ns.MarketSelected()==99101)
  end
  ns.MarketSearch("heavy leather")
  assert(#ns.MarketListItems()==5, "typing still searches all names")
  ns.MarketFind(99102)
  assert(#ns.MarketListItems()==1 and ns.MarketSelected()==99102)
  ns.MarketFind(99106)
  assert(#ns.MarketListItems()==0 and ns.MarketSelected()==99106, "unlisted item")
  ns.GotName(99106, "Heavy Leather")
  ns.RefreshMarketUI(true)
  assert(#ns.MarketListItems()==0, "same name, different item")
  ns.MarketSearch("")
  assert(#ns.MarketListItems()==5)
  ns.ToggleMarket()
  ns.market = keepMarket
  print("market tab check: ok")
end
-- past prices file (no Battle.net keys needed) is merged once; chart window opens and follows
do
  local id, now = 13467, ns.Now()
  ns.db.prices[id] = { { now - 3600, 9000 } }
  local pts = {}
  for d = 30, 15, -1 do pts[#pts + 1] = { now - d * 86400, 10000 + d * 10 } end
  GoldOracle_PastPrices = { generated = 42, untilT = now - 14 * 86400, items = { [id] = pts } }
  ns.LoadPastPrices()
  assert(#ns.db.prices[id] == 17, "past prices merged: " .. #ns.db.prices[id])
  assert(ns.db.prices[id][1][1] < now - 29 * 86400 and ns.db.prices[id][17][1] == now - 3600, "oldest first, newest last")
  ns.LoadPastPrices()
  assert(#ns.db.prices[id] == 17, "merged twice")
  assert(ns.db.pastUntil == now - 14 * 86400, "credit range kept")
  local p = ns.Predict(id, 7)
  ns.ShowChart(p)
  assert(ns.ChartShown() == id, "chart window open")
  local focus, raised = ns.FocusWindow, 0
  ns.FocusWindow = function(f) raised = raised + 1; focus(f) end
  ns.UpdateChart(ns.Predict(id, 3))
  assert(raised == 0, "passive chart refresh stole focus")
  ns.ShowChart(p)
  assert(raised == 1, "explicit chart open should raise it once")
  ns.FocusWindow = focus
  print("past prices + chart window check: ok")
end
-- details panel resize: fewer list rows = taller details; remembered; kept in range
do
  local before = ns.db.opts.forecastRows
  ns.SetForecastRows(5)
  assert(ns.db.opts.forecastRows == 5, "rows saved")
  ns.SetForecastRows(1)
  assert(ns.db.opts.forecastRows == 3, "at least 3 rows")
  ns.SetForecastRows(99)
  assert(ns.db.opts.forecastRows < 99 and ns.db.opts.forecastRows >= 3, "kept room for the details")
  ns.SetForecastRows(12)
  ns.RefreshUI()
  ns.SetForecastRows(before or 9)
  print("details resize check: ok")
end
-- New posts filter: only items touched by a post in the last 7 days, newest first
do
  local now = ns.Now()
  ns.db.signals = {
    { id = 13463, name = "Dreamfoil", kind = "craft", dir = -1, mag = 0.1, conf = 0.7, reason = "recipes need less of it", src = "2026-12-11 hotfix", t = now - 4 * 86400 },
    { id = 13510, name = "Flask of the Titans", kind = "announce", dir = 1, mag = 0.05, conf = 0.4, reason = "blue post: Blackwing Lair coming", src = "Forever roadmap", t = now - 3600 },
    { id = 8846, name = "Gromsblood", kind = "drop", dir = 1, mag = 0.1, conf = 0.7, reason = "old news", src = "old", t = now - 20 * 86400 },
    { id = 13467, name = "Icecap", kind = "vendor", dir = 1, mag = 0.1, conf = 0.9, mag = 0.1, conf = 0.5, reason = "seen", src = "seen in game", t = now - 3600 },
  }
  ns.ShowPane("forecast")
  ns.SetForecastFilter("posts")
  local ids = {}
  for _, it in ipairs(ns.ForecastListItems()) do ids[#ids + 1] = it.key end
  assert(#ids == 2 and ids[1] == 13510 and ids[2] == 13463, "posts filter: " .. table.concat(ids, ","))
  assert(ns.ForecastListItems()[1].cols.range:find("Blackwing Lair", 1, true), "latest post shown")
  ns.SetForecastFilter("all")
  print("new posts filter check: ok")
end
SlashCmdList.GOLDORACLE("posts"); SlashCmdList.GOLDORACLE("show"); SlashCmdList.GOLDORACLE("show")
print("posts command check: ok")
-- money record: every gold change gets a category from what you were doing
do
  ns.db.money.tx = {}
  ns.MoneyInit()
  local function change(d) MONEY = MONEY + d; core:Fire("PLAYER_MONEY") end
  local function wait() T0 = T0 + 10 end
  local function lastCat() local tx = ns.db.money.tx; return tx[#tx] and tx[#tx].cat end
  core:Fire("MERCHANT_SHOW"); change(5000); assert(lastCat() == "vendor", "vendor sale: " .. tostring(lastCat()))
  hooks.RepairAllItems(); change(-2500); assert(lastCat() == "repair", "repair: " .. tostring(lastCat()))
  wait(); change(-300); assert(lastCat() == "vendbuy", "vendor purchase")
  core:Fire("MERCHANT_CLOSED"); wait()
  MAIL = { { subject = "Auction successful: Dreamfoil (20)", money = 150000, days = 29, inv = "seller", name = "Dreamfoil", buyout = 157894, cut = 7894, count = 20 },
           { subject = "Hello", money = 20000, days = 29 } }
  core:Fire("MAIL_SHOW")
  hooks.TakeInboxMoney(1); change(150000); assert(lastCat() == "herb", "herb sale: " .. tostring(lastCat()))
  assert(ns.db.money.tx[#ns.db.money.tx].note == "sold Dreamfoil", "sale note")
  hooks.TakeInboxMoney(2); change(20000); assert(lastCat() == "mailin", "player mail")
  hooks.SendMail(); change(-30); assert(lastCat() == "mailout", "postage: " .. tostring(lastCat()) .. " n=" .. #ns.db.money.tx)
  core:Fire("MAIL_CLOSED"); wait()
  core:Fire("AUCTION_HOUSE_SHOW"); change(-40000); assert(lastCat() == "ahbuy", "ah purchase")
  hooks.PostCommodity({ id = 8846 }, 1, 5, 7000); change(-600); assert(lastCat() == "ahfee", "deposit: " .. tostring(lastCat()))
  core:Fire("AUCTION_HOUSE_CLOSED"); wait()
  core:Fire("TRADE_SHOW"); change(100000); core:Fire("TRADE_CLOSED"); assert(lastCat() == "tradein", "trade in")
  wait(); core:Fire("TRADE_SHOW"); core:Fire("TRADE_CLOSED"); change(-5000); assert(lastCat() == "tradeout", "trade out after close")
  wait(); core:Fire("LOOT_OPENED"); change(1234); core:Fire("LOOT_CLOSED"); assert(lastCat() == "loot", "loot")
  wait(); change(5500); core:Fire("QUEST_TURNED_IN", 123, 0, 5500); assert(lastCat() == "quest", "quest reward after the gold")
  wait(); core:Fire("QUEST_TURNED_IN", 124, 0, 800); change(800); assert(lastCat() == "quest", "quest reward before the gold")
  wait(); core:Fire("TAXIMAP_OPENED"); core:Fire("TAXIMAP_CLOSED"); change(-900); assert(lastCat() == "flight", "flight")
  wait(); change(-77); assert(lastCat() == "otherout", "other")
  local s = ns.MoneySummary(7)
  assert(s.cats.herb == 150000 and s.cats.repair == -2500 and s.inTotal > 0 and s.outTotal > 0, "summary")
  assert(#ns.db.money.worth >= 1, "net worth recorded")
  -- the ledger page: all three views and the chart
  ns.ShowPane("ledger")
  for _, v in ipairs({ "overview", "tx", "items" }) do ns.SetLedgerView(v, 30) end
  ns.SetLedgerView("overview", false)
  print("money record check: ok (" .. #ns.db.money.tx .. " transactions)")
end
-- your real save file had posts with blank names: they get names from the item id
do
  local saved = ns.db.ledger.events
  ns.db.ledger.events = {
    { type = "posted", name = "", id = 8846, qty = 5, t = ns.Now(), char = "Zug" },
    { type = "posted", name = "", id = 777777, qty = 1, t = ns.Now(), char = "Zug" },
    { type = "sold", name = "Gromsblood", id = 8846, qty = 5, net = 30000, cost = 0, strat = "looted", t = ns.Now(), char = "Zug" },
  }
  local r = ns.LedgerReport(7)
  assert(r.items["Gromsblood"] and r.items["Gromsblood"].posted == 5 and r.items["Gromsblood"].sold == 5, "blank name joined by id")
  assert(r.items["item 777777"], "unknown id shown as item <id>")
  assert(not r.items[""], "no blank row")
  ns.db.ledger.events = saved
  print("blank names check: ok")
end
-- files skipped by a /reload: stand-ins, and the ledger page still works
do
  local real = { ns.MoneySummary, ns.MoneyCats, ns.Chart }
  ns.MoneySummary, ns.Chart = nil, nil
  local missing = ns.CheckFiles()
  local found = false
  for _, m in ipairs(missing) do if m == "Money.lua" then found = true end end
  assert(found, "missing Money.lua reported")
  assert(type(ns.MoneySummary(7)) == "table", "money stand-in")
  ns.MoneySummary, ns.MoneyCats, ns.Chart = real[1], real[2], real[3]
  assert(#ns.CheckFiles() == 0, "all files present")
  print("missing files check: ok")
end
assert(ns.spareLoaded == 6 and #ns.CheckFiles() == 0, "spare files loaded")
print("spare files check: ok")
-- sales from before the money record started count, once
do
  local now = ns.Now()
  ns.db.money.since = now - 3600
  ns.db.money.tx = { { t = now - 60, char = "Zug", amt = 9000, cat = "herb", note = "sold Dreamfoil" } }
  local savedEv = ns.db.ledger.events
  ns.db.ledger.events = {
    { type = "sold", name = "Light Leather", id = 2318, qty = 7, net = 587, t = now - 2 * 86400, char = "Kirtinos (Horde)" },
    { type = "bought", name = "Gromsblood", id = 8846, qty = 20, cost = 120000, t = now - 86400, char = "Kirtinos (Horde)" },
    { type = "sold", name = "Dreamfoil", id = 13463, qty = 1, net = 9000, t = now - 60, char = "Zug (Horde)" },   -- also in the record: not twice
  }
  local realInstant = C_Item.GetItemInfoInstant
  C_Item.GetItemInfoInstant = function(id) if id == 2318 then return id, nil, nil, nil, nil, 7, 6 end return realInstant(id) end  -- leather
  local s = ns.MoneySummary(7)
  C_Item.GetItemInfoInstant = realInstant
  assert(s.inTotal == 587 + 9000 and s.outTotal == 120000, "totals " .. s.inTotal .. " / " .. s.outTotal)
  assert(s.cats.skin == 587 and s.cats.herb == 9000 and s.cats.ahbuy == -120000, "categories")
  assert(s.byChar["Kirtinos"], "character name without faction")
  ns.SetLedgerView("tx", 7); ns.SetLedgerView("overview", 7)
  ns.db.ledger.events = savedEv
  print("earlier sales check: ok")
end
-- holidays from the in-game calendar
do
  local now = ns.Now()
  local function ct(t) local d = date("*t", t); return { year = d.year, month = d.month, monthDay = d.day, hour = d.hour, minute = d.min } end
  local hol = {
    { title = "Feast of Winter Veil", s = now - 86400, e = now + 17 * 86400 },
    { title = "Darkmoon Faire", s = now + 8 * 86400, e = now + 15 * 86400 },
    { title = "Gurubashi Arena Booty Run", s = now + 4 * 86400, e = now + 4 * 86400 + 7200 },
  }
  local cur = date("*t", now)
  local shown = { month = (cur.month % 12) + 1, year = cur.year }       -- calendar window was on another month
  local setTo
  C_Calendar = {
    OpenCalendar = function() end,
    GetMonthInfo = function(off) return { month = shown.month, year = shown.year, numDays = 31 } end,
    SetAbsMonth = function(m, y) setTo = { m, y } end,
    GetNumDayEvents = function(off, day) return 3 end,
    GetDayEvent = function(off, day, i)
      local h = hol[i]
      return { title = h.title, calendarType = "HOLIDAY", startTime = ct(h.s), endTime = ct(h.e), sequenceType = "ONGOING" }
    end,
  }
  ns.db.events = { { name = "Blackwing Lair", t = now + 20 * 86400, kind = "raid", auto = true } }
  local n, moving = ns.ReadGameCalendar(true)
  assert(n == 3 and moving == 2, "holidays read: " .. tostring(n) .. "/" .. tostring(moving))
  assert(setTo[1] == shown.month, "calendar window put back on its month")
  assert(#ns.db.events == 4, "kept your other events: " .. #ns.db.events)
  local wv
  for _, e in ipairs(ns.db.events) do if e.name == "Feast of Winter Veil" then wv = e end end
  assert(wv and wv.endT and wv.items[1] == 6889, "Winter Veil saved with its end and Small Egg")
  local egg = ns.EventEffect(6889, 7)
  assert(math.abs(egg) < 0.001, "Winter Veil already at its peak: no further rise this week (" .. egg .. ")")
  local egg20 = ns.EventEffect(6889, 21)
  assert(egg20 < -0.05, "Small Egg falls back after Winter Veil ends: " .. egg20)
  local leather = ns.EventEffect(2318, 7)
  assert(leather > 0.03, "Darkmoon Faire next week lifts Light Leather: " .. leather)
  n = ns.ReadGameCalendar(true)
  assert(#ns.db.events == 4, "re-reading replaces, doesn't duplicate")
  C_Calendar = nil
  assert(ns.ReadGameCalendar(true) == 0, "no calendar API: nothing happens")
  ns.db.events = {}
  print("game calendar check: ok")
end
-- Wowhead articles: read like Blizzard posts, but count a little less
do
  ns.db.signals = {}
  GoldOracle_ExternalNews = { generated = 77, posts = {
    { id = "wh-abc", title = "Wowhead: Black Lotus Drop Rate Reduced", date = NOW, url = "https://www.wowhead.com/forever/news/x",
      text = "Black Lotus drop rate reduced.", source = "wowhead" },
    { id = "eu-1-9", title = "Hotfixes", date = NOW, url = "https://eu.forums.blizzard.com/x",
      text = "Arcane Crystal drop rate reduced." } } }
  ns.ProcessExternalNews()
  local lotus, crystal
  for _, s in ipairs(ns.db.signals) do
    if s.name == "Black Lotus" then lotus = s end
    if s.name == "Arcane Crystal" then crystal = s end
  end
  assert(lotus and crystal, "both read")
  assert(math.abs(lotus.conf - crystal.conf * 0.7) < 1e-9, "Wowhead counts 70%: " .. lotus.conf .. " vs " .. crystal.conf)
  assert(lotus.src:find("^Wowhead:"), "source shown as Wowhead")
  print("wowhead weight check: ok")
end

do
  local id, t = 777009, ns.Now()
  local h = { { t - 10800, 100 }, { t - 7200, 101 } }
  ns.db.prices[id] = h
  ns.db.hourlyGenerated = nil
  GoldOracle_Market = { generated = t, allTs = t, items = {},
    wideTs = {t - 7200, t - 3600, t}, wide = {[id] = "2s;5k;=|a;b;c"},
    all = {[id] = {201, 12}, [777010] = {30, 2}} }
  ns.LoadMarket()
  ns.LoadMarket()
  assert(#h == 4 and h[2][2] == 101 and h[3][2] == 200 and h[4][2] == 201 and h[4][3] == 12)
  assert(not ns.db.prices[777010], "unseen items should stay out of saved history")
  local reset = {t=t-3600, base=100, price=200, units=214, relist=201}
  ns.market.items[id] = {f={rs=reset}}
  ns.ForgetPrediction(id)
  assert(ns.Predict(id, 7).contrib.buyout < 0)
  reset.t = t - 3 * 86400
  ns.ForgetPrediction(id)
  assert(not ns.Predict(id, 7).contrib.buyout)
  print("hourly fill and buy-out forecast: ok")
  local quest = "Archmage Xylem no longer offers the quest Artisan's Writ: Potion of Demonslaying."
  for _, signal in ipairs(ns.ParseAnnouncement(quest, "Hotfixes", t)) do
    assert(signal.id ~= 13446, "quest applied to Major Healing Potion")
  end
  assert(#ns.ParseNotes("Raid flasks now require 28 materials instead of 42.", "Hotfixes", t) > 0)
  ns.db.signals = {{id=id, viaCat=true, line=quest, kind="avail", dir=1, mag=.2, conf=.5, t=t, reason="quest"}}
  ns.ForgetPrediction(id)
  assert(not ns.Predict(id, 1).contrib.avail)
  ns.atNeutral = false
  ns.RecordPrice(id, 900, nil, 12, true)
  assert(ns.CurrentPrice(id) == 201, "full scan spike")
  ns.RecordPrice(id, 40, nil, 18)
  assert(ns.CurrentPrice(id) == 40 and h[#h][3] == 18, "direct search must be kept")
  ns.market.allTs = t - 7200
  ns.RecordPrice(id, 20, nil, 12, true)
  assert(ns.CurrentPrice(id) == 20, "stale quote blocked genuine change")
  local f = {qty=50, s7=50, stockRatio=.5, salesRatio=1.5}
  ns.market.items[id].f = f
  assert(ns.SupplySignal(id) > 0)
  f.stockRatio, f.salesRatio = 1.5, .5
  assert(ns.SupplySignal(id) < 0)
  f.m = {method1="trend", h1=.1, bt1=12, hit1=.8, method7="flat", h7=0}
  ns.db.gradesShort = {}
  ns.ClearCache()
  local before = ns.Predict(id, 1)
  assert(before.contrib.stat > .1 and not ns.Predict(id,7).contrib.stat)
  for i=1,10 do ns.db.gradesShort[i]={id=id,h=1,dirHit=false} end
  ns.ClearCache()
  assert(ns.Predict(id, 1).confidence < before.confidence)
  print("adaptive forecast, scan, category, confidence and supply checks: ok")
end

-- v0.30 trading regressions: one physical click per action, no live AH.
do
  ns.db.ledger = { events={}, stock={}, mailSeen={} }
  ns.ClearCache()
  local original = UnitName
  UnitName = function() return "Kirtinos" end
  local sale={subject="Auction successful: Gromsblood",money=95000,days=29.5,inv="seller",name="Gromsblood",buyout=100000,cut=5000,count=10}
  ns.LedgerAcquire("Gromsblood","bought",15,60000)
  ns.LedgerAcquire("Gromsblood","bought",10,60000)
  MAIL={sale,sale}
  ns.ScanMail(); ns.ScanMail()
  local r = ns.LedgerReport(7,"Kirtinos")
  assert(r.income==190000 and r.realized==100000 and r.cashFlow==190000)
  assert(ns.TradeStock().Gromsblood.cost==30000)
  UnitName = function() return "Huntoid" end
  MAIL={sale}
  ns.ScanMail(); ns.ScanMail()
  assert(ns.LedgerReport(7,"Huntoid").realized==0 and ns.LedgerReport(7,"Huntoid").income==95000)
  assert(not ns.TradeStock().Gromsblood)
  UnitName = function() return "Kirtinos" end
  assert(ns.TradeOverview().invested == 30000)
  ns.buy={id=8846,stage="quoting",qty=2,total=1000}
  ns.OnPriceQuote(501,1001)
  assert(ns.buy.stage=="none","one copper above the quote was accepted")
  ns.ClearDeals()
  ns.market={items={[8846]={f={s7=2,sp=100000,qty=100}}},generated=ns.Now()}
  local oldPredict,oldVendor,oldDE=ns.Predict,ns.VendorPrice,ns.DisenchantEV
  ns.Predict=function() return {pct=0} end
  ns.VendorPrice=function() return nil end
  ns.DisenchantEV=function() return nil end
  local o=ns.OpsOpts()
  o.spendCap,o.goldShare,o.minProfit,o.snipePct=20000000,0,10000,.3
  local ladder={{p=40000,q=100},{p=100000,q=50}}
  assert(not ns.EvaluateDeal(8846,ladder),"94 cheaper units would still be for sale")
  ladder[1].q=5
  assert(ns.EvaluateDeal(8846,ladder))
  assert(ns.SortDeals(false)[1].warning:find("wall"))
  o.spendCap=80000
  assert(not ns.EvaluateDeal(8846,ladder),"partial purchase with a spend cap")
  ns.Predict,ns.VendorPrice,ns.DisenchantEV=oldPredict,oldVendor,oldDE
  ns.ShowPane("today"); ns.TodayView("invest"); ns.TodayView("alerts")
  assert(not ns.FarmStart and not ns.MakePlan)
  UnitName=original
  print("v0.30 mail, character, FIFO, quote and resale checks: ok")
end

-- Confidence uses only saved forecasts, grouped by horizon and stable vs moving.
do
  local id, t = 987654, ns.Now()
  local f = { s7=50, m={method1="trend", h1=.15, bt1=30, hit1=.8} }
  ns.market.items[id] = { f=f }
  ns.db.prices[id] = {{t,10000}}
  ns.db.gradesShort = {}
  local function score()
    ns.ClearCache()
    return ns.Predict(id,1)
  end
  local base = score()
  local function lower() assert(score().confidence < base.confidence) end
  assert(math.abs(base.confidenceInfo.raw-base.confidence)<1e-8)
  ns.db.prices[id][1][1] = t-25*3600
  lower()
  ns.db.prices[id][1][1] = t
  f.s7=0; lower()
  f.s7=nil; lower()
  f.s7=50; f.m.bt1=1; lower()
  f.m.bt1=30
  local raw=base.confidenceInfo.raw
  local log=ns.db.gradesShort
  log[1]={h=3,pct=.1,raw=raw,dirHit=false}
  log[2]={h=1,pct=0,raw=raw,dirHit=false}
  log[3]={h=1,pct=.1,dirHit=false}
  assert(score().confidenceInfo.n==0)
  for i=1,60 do log[i+3]={h=1,pct=.1,raw=raw,dirHit=false} end
  lower()
  for i=1,60 do log[i+3].dirHit=true end
  local p=score()
  assert(p.confidence>base.confidence and p.confidence<=1 and p.confidenceInfo.n==60)
  local lines={}
  ns.ConfidenceTip(p,{AddLine=function(_,s) lines[#lines+1]=s end})
  assert(table.concat(lines," "):find("60/60"))
  ns.db.watch,ns.db.signals,ns.db.predLog,ns.db.grades,ns.db.gradesShort={[id]=true},{},{},{},{}
  ns.ClearCache()
  assert(ns.LogPredictions()==1)
  local e=ns.db.predLog[1]
  assert(e.raw1 and e.raw3 and e.raw7 and e.shown1 and e.shown3 and e.shown7)
  for _,h in ipairs({1,3,7}) do table.insert(ns.db.prices[id],{t+h*86400,11000}) end
  NOW=t+7*86400
  assert(ns.GradePredictions()==1)
  for _,g in ipairs({ns.db.gradesShort[1],ns.db.gradesShort[2],ns.db.grades[1]}) do
    assert(g.raw==e["raw"..(g.h or 7)] and g.shown==e["shown"..(g.h or 7)])
  end
  assert(#ns.db.gradesShort==2 and #ns.db.grades==1)
  assert(table.concat(ns.AccuracyLines()," "):find("confidence shown"))
  print("v0.30.1 calibration, quality, tooltip and saved outcomes: ok")
end

-- Same character name on two different WoW accounts, using the same market feed.
do
  local first = ns.InitDB({})
  first.ledger.events[1] = {t=ns.Now(), type="sold", name="Black Lotus", net=42000, qty=1, char="Test (Horde)"}
  first.ledger.mailSeen.test = true
  first.money.tx[1] = {delta=42000}
  first.chars.Test = {gold=42000}
  ns.LedgerAcquire("Black Lotus", "bought", 2, 20000)
  assert(ns.LedgerReport(30).income==42000)
  local second = ns.InitDB({})
  assert(ns.LedgerReport(30).income==0 and not next(second.ledger.events))
  assert(not next(second.ledger.mailSeen) and not next(second.chars))
  assert(not next(second.money.tx) and not next(ns.TradeStock()))
  second.money.tx[1]={delta=777}
  ns.InitDB(first)
  assert(ns.LedgerReport(30).income==42000 and first.money.tx[1].delta==42000)
  assert(ns.TradeStock()["Black Lotus"].bought==2)
  print("independent account ledgers and balances: ok")
end
