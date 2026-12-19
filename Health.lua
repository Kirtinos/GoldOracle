-- GoldOracle: health check. Blizzard patches can rename or remove game functions;
-- this tests every one GoldOracle relies on and says which feature is affected.
-- /go check prints the full report. At login a one-line warning appears only if
-- something is wrong.
local _, ns = ...

ns.TOC_INTERFACE = 16001   -- keep in step with "## Interface:" in the .toc files

-- feature = { { "Table.Function" or "GlobalFunction", ... } }
local NEEDS = {
  { feature = "Price checks and snipe passes", fns = {
    "C_AuctionHouse.SendSearchQuery", "C_AuctionHouse.MakeItemKey", "C_AuctionHouse.IsThrottledMessageSystemReady",
    "C_AuctionHouse.GetNumCommoditySearchResults", "C_AuctionHouse.GetCommoditySearchResultInfo",
    "C_AuctionHouse.GetNumItemSearchResults", "C_AuctionHouse.GetItemSearchResultInfo" },
    enums = { "AuctionHouseSortOrder.Price" } },
  { feature = "Full scan", fns = {
    "C_AuctionHouse.ReplicateItems", "C_AuctionHouse.GetNumReplicateItems", "C_AuctionHouse.GetReplicateItemInfo" } },
  { feature = "Buying (Buy top deal, Find on AH)", fns = {
    "C_AuctionHouse.StartCommoditiesPurchase", "C_AuctionHouse.ConfirmCommoditiesPurchase",
    "C_AuctionHouse.CancelCommoditiesPurchase", "C_AuctionHouse.PlaceBid" } },
  { feature = "Undercut check and cancelling", fns = {
    "C_AuctionHouse.QueryOwnedAuctions", "C_AuctionHouse.GetNumOwnedAuctions",
    "C_AuctionHouse.GetOwnedAuctionInfo", "C_AuctionHouse.CancelAuction" } },
  { feature = "Ledger: recording your posts", fns = { "C_AuctionHouse.PostCommodity", "C_AuctionHouse.PostItem", "hooksecurefunc" } },
  { feature = "Ledger: reading auction mail", fns = {
    "GetInboxNumItems", "GetInboxHeaderInfo", "GetInboxInvoiceInfo", "GetInboxItem" } },
  { feature = "Recipes, crafting advisor, cooldowns", fns = {
    "C_TradeSkillUI.GetAllRecipeIDs", "C_TradeSkillUI.GetRecipeSchematic", "C_TradeSkillUI.GetRecipeCooldown" } },
  { feature = "Item names, prices and icons", fns = {
    "C_Item.GetItemInfo|GetItemInfo", "C_Item.GetItemInfoInstant|GetItemInfoInstant",
    "C_Item.GetItemIconByID|GetItemIcon", "C_Item.RequestLoadItemDataByID", "C_Item.GetItemCount" } },
  { feature = "Bags, bank and Salt Shaker", fns = {
    "C_Container.GetContainerNumSlots", "C_Container.GetContainerItemInfo", "C_Container.GetItemCooldown" } },
  { feature = "Character and gold", fns = {
    "UnitClass", "GetMoney", "GetCurrentRegion" } },
  { feature = "Item tooltips", fns = { "TooltipDataProcessor.AddTooltipPostCall" }, enums = { "TooltipDataType.Item" } },
  { feature = "Windows, timers and hotkeys", fns = {
    "C_Timer.After", "C_Timer.NewTicker", "CreateFont", "SetBinding", "GetBindingKey" } },
}

local function exists(path)
  for alt in string.gmatch(path, "[^|]+") do
    local obj = _G
    for part in string.gmatch(alt, "[^%.]+") do
      obj = type(obj) == "table" and obj[part] or nil
    end
    if obj ~= nil then return true end
  end
  return false
end

local function enumExists(path)
  local obj = Enum
  for part in string.gmatch(path, "[^%.]+") do obj = type(obj) == "table" and obj[part] or nil end
  return obj ~= nil
end

-- Events the addon listens to; Core records any the game refused.
ns.eventErrors = ns.eventErrors or {}

function ns.HealthCheck()
  local report = { problems = 0, features = {} }
  for _, need in ipairs(NEEDS) do
    local missing = {}
    for _, fn in ipairs(need.fns or {}) do if not exists(fn) then missing[#missing + 1] = fn end end
    for _, e in ipairs(need.enums or {}) do if not enumExists(e) then missing[#missing + 1] = "Enum." .. e end end
    report.features[#report.features + 1] = { name = need.feature, missing = missing }
    if #missing > 0 then report.problems = report.problems + 1 end
  end
  -- client version vs the .toc
  if GetBuildInfo then
    local version, build, _, toc = GetBuildInfo()
    report.version, report.build, report.toc = version, build, toc
    report.tocMismatch = toc and toc ~= ns.TOC_INTERFACE
  end
  report.eventErrors = ns.eventErrors
  if #ns.eventErrors > 0 then report.problems = report.problems + 1 end
  return report
end

local function age(t)
  if not t or t == 0 then return nil end
  local h = (ns.Now() - t) / 3600
  if h < 1 then return "under an hour" end
  if h < 48 then return string.format("%.0f hours", h) end
  return string.format("%.0f days", h / 24)
end

function ns.PrintHealth()
  local C = ns.C
  local r = ns.HealthCheck()
  ns.Print(string.format("Health check, GoldOracle %s:", ns.VERSION))
  if r.version then
    ns.Print(string.format("  Game client %s (build %s), interface %s%s", r.version, tostring(r.build), tostring(r.toc),
      r.tocMismatch and (C.warn .. " - GoldOracle is marked for " .. ns.TOC_INTERFACE .. ". Usually harmless; update the .toc after testing.|r") or ""))
  end
  for _, f in ipairs(r.features) do
    if #f.missing == 0 then
      ns.Print("  " .. C.good .. "OK|r  " .. f.name)
    else
      ns.Print("  " .. C.bad .. "BROKEN|r  " .. f.name .. C.muted .. " (missing: " .. table.concat(f.missing, ", ") .. ")|r")
    end
  end
  for _, e in ipairs(r.eventErrors) do ns.Print("  " .. C.bad .. "Event refused|r  " .. e) end
  -- data freshness
  local m = ns.market and (ns.market.allTs or ns.market.generated)
  local news = GoldOracle_ExternalNews and GoldOracle_ExternalNews.generated
  ns.Print(string.format("  Market data: %s", m and m > 0 and (age(m) .. " old") or (C.muted .. "none (companion not set up or not running)|r")))
  ns.Print(string.format("  Hotfix news: %s", news and news > 0 and (age(news) .. " old") or (C.muted .. "none from the companion (paste notes with /go paste)|r")))
  if m and ns.Now() - m > 21600 then
    ns.Print(C.warn .. "  Prices are stale.|r Check the companion refresh log and cloud status.")
  end
  if ns.market and ns.market.generated and m and ns.market.generated - m > 7200 then
    ns.Print("  The companion wrote the file more recently than the auction scan.")
  end
  ns.Print("  Saved: " .. ns.DataSummary())
  if r.problems == 0 then
    ns.Print(C.good .. "Everything GoldOracle needs is there.|r")
  else
    ns.Print(C.warn .. "Something changed in the game. Send this output to whoever maintains GoldOracle (or Claude).|r")
  end
end

-- Quiet check at login: only speaks up when something is wrong.
function ns.LoginHealth()
  local r = ns.HealthCheck()
  if r.problems > 0 then
    local names = {}
    for _, f in ipairs(r.features) do if #f.missing > 0 then names[#names + 1] = f.name end end
    if #r.eventErrors > 0 then names[#names + 1] = "events" end
    ns.Print(ns.C.warn .. "Some game functions changed; affected: " .. table.concat(names, "; ") .. ". Type /go check.|r")
  end
end
