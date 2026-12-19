local _, ns = ...
function ns.ItemValue(id, useForecast)
  local cur = ns.CurrentPrice(id)
  if cur then
    if useForecast then
      local p = ns.Predict(id, 7)
      if p.target then cur = p.target end
    end
    return cur * 0.95, "ah"
  end
  local vendor = ns.db.vendor[id]
  local est = ns.FallbackPrice[id]
  if est then return est * 0.95, "est" end
  if vendor and vendor > 0 then return vendor, "vendor" end
  return 0, "none"
end

-- Characters: gold, bags and bank -----------------------------------------------------
local function charKey()
  local n = UnitName and UnitName("player") or "?"
  return n
end

local function bankBagIDs()
  local ids = { -1 }
  for i = 5, 12 do ids[#ids + 1] = i end
  if Enum and Enum.BagIndex then
    for k, v in pairs(Enum.BagIndex) do
      if type(k) == "string" and k:find("CharacterBankTab") then ids[#ids + 1] = v end
    end
  end
  return ids
end

local function readBags(bagIDs)
  local out = {}
  if not C_Container then return out end
  for _, bag in ipairs(bagIDs) do
    local ok, slots = pcall(C_Container.GetContainerNumSlots, bag)
    if ok and slots then
      for slot = 1, slots do
        local ok2, info = pcall(C_Container.GetContainerItemInfo, bag, slot)
        if ok2 and info and info.itemID and not info.isBound then
          out[info.itemID] = (out[info.itemID] or 0) + (info.stackCount or 1)
        end
      end
    end
  end
  return out
end

function ns.SnapshotChar(what)
  local db = ns.db
  local c = db.chars[charKey()] or { gold = 0, bags = {}, bank = {} }
  db.chars[charKey()] = c
  -- the game can report 0 gold while logging out: keep the last real amount then
  local g = GetMoney and GetMoney()
  if g and not (ns.loggingOut and g == 0) then c.gold = g end
  c.t = ns.Now()
  if UnitClass then local _, cls = UnitClass("player"); c.class = cls or c.class end
  if what == "bags" or what == "all" then c.bags = readBags({ 0, 1, 2, 3, 4 }) end
  if what == "bank" then c.bank = readBags(bankBagIDs()) end
end

-- How many of an item this character has in bags and bank (from the last snapshot).
function ns.CountOwned(id)
  local c = ns.db.chars[charKey()]
  if not c then return nil end
  return ((c.bags or {})[id] or 0) + ((c.bank or {})[id] or 0)
end
ns.CharKey = charKey

-- What you own, valued as if sold (after the auction cut).
function ns.Assets()
  local a = { gold = 0, items = 0, chars = {}, top = {}, byChar = {} }
  local byItem = {}
  for name, c in pairs(ns.db.chars) do
    a.gold = a.gold + (c.gold or 0)
    a.chars[#a.chars + 1] = { name = name, gold = c.gold or 0 }
    for _, src in ipairs({ c.bags or {}, c.bank or {} }) do
      for id, n in pairs(src) do byItem[id] = (byItem[id] or 0) + n end
    end
  end
  local eachOf = {}
  for id, n in pairs(byItem) do
    local each, how = ns.ItemValue(id)
    local vendor = ns.VendorPrice and ns.VendorPrice(id)
    if vendor and vendor > each then each, how = vendor, "vendor" end
    eachOf[id] = each
    if each > 0 then
      a.items = a.items + each * n
      a.top[#a.top + 1] = { id = id, n = n, value = each * n, how = how }
    end
  end
  table.sort(a.top, function(x, y) return x.value > y.value end)
  -- each character on its own: gold plus its own bags and bank
  for name, c in pairs(ns.db.chars) do
    local items = 0
    for _, src in ipairs({ c.bags or {}, c.bank or {} }) do
      for id, n in pairs(src) do items = items + (eachOf[id] or 0) * n end
    end
    a.byChar[name] = { gold = c.gold or 0, items = items, class = c.class }
  end
  a.total = a.gold + a.items
  return a
end
