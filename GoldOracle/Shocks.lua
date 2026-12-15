-- GoldOracle: catches silent changes the patch notes may not mention.
-- 1) Recipe reagent counts, read when you open a profession window.
-- 2) Vendor sell prices of tracked items, read at login.
-- Any change becomes a signal, just like a parsed hotfix line.
local _, ns = ...

local function addShock(id, name, dir, mag, kind, reason, line, old)
  table.insert(ns.db.signals, {
    id = id, name = name, dir = dir, mag = mag, conf = 0.9, kind = kind,
    reason = reason, src = "seen in game", t = ns.Now(), line = line, old = old,
  })
end

local function clamp(x, lo, hi) if x < lo then return lo elseif x > hi then return hi end return x end

function ns.SnapshotRecipes()
  if not (C_TradeSkillUI and C_TradeSkillUI.GetAllRecipeIDs and C_TradeSkillUI.GetRecipeSchematic) then return end
  local ok, ids = pcall(C_TradeSkillUI.GetAllRecipeIDs)
  if not ok or type(ids) ~= "table" then return end
  local db, changed = ns.db, 0
  for _, recipeID in ipairs(ids) do
    local ok2, sch = pcall(C_TradeSkillUI.GetRecipeSchematic, recipeID, false)
    if ok2 and sch and sch.reagentSlotSchematics then
      local reagents, total, links = {}, 0, {}
      for _, slot in ipairs(sch.reagentSlotSchematics) do
        local r = slot.reagents and slot.reagents[1]
        if r and r.itemID and slot.quantityRequired then
          reagents[r.itemID] = slot.quantityRequired
          total = total + slot.quantityRequired
          links[#links + 1] = r.itemID
        end
      end
      -- recipes per character, used by the crafting, cooldown and enchanting modules
      if ns.RecordCraft then ns.RecordCraft(recipeID, sch, reagents) end
      if #links > 0 and sch.outputItemID then
        db.links[sch.outputItemID] = links
        local prev = db.recipes[recipeID]
        if prev and prev.total and prev.total > 0 and prev.total ~= total then
          local ratio = total / prev.total
          local dir = ratio < 1 and -1 or 1
          local pname = sch.name or ns.ItemName(sch.outputItemID) or ("item " .. sch.outputItemID)
          local line = string.format("%s reagents changed from %d to %d", pname, prev.total, total)
          addShock(sch.outputItemID, pname, dir, clamp(math.abs(1 - ratio) * 0.35, 0.03, 0.3), "craft",
            dir < 0 and "recipe got cheaper: more supply" or "recipe got dearer: less supply", line)
          for rid, q in pairs(reagents) do
            local old = prev.reagents and prev.reagents[rid]
            if old and old ~= q then
              local rr = q / old
              addShock(rid, ns.ItemName(rid), rr < 1 and -1 or 1, clamp(math.abs(1 - rr) * 0.6, 0.03, 0.5), "craft",
                rr < 1 and "recipes need less of it: demand falls" or "recipes need more of it: demand rises", line)
            end
          end
          changed = changed + 1
        end
        db.recipes[recipeID] = { total = total, reagents = reagents }
      end
    end
  end
  if ns.RefreshToolsUI then ns.RefreshToolsUI() end
  if changed > 0 then
    ns.Alert(string.format("%d recipe(s) changed since last time. Forecasts updated: /go", changed))
    if ns.RefreshUI then ns.RefreshUI() end
  end
end

-- Vendor sell price check. Item data may not be cached yet; retried on GET_ITEM_INFO_RECEIVED.
local pending = {}

local function sellPrice(id)
  local getInfo = (C_Item and C_Item.GetItemInfo) or GetItemInfo
  local name, _, _, _, _, _, _, _, _, _, price = getInfo(id)
  return name, price
end

function ns.CheckVendorPrice(id)
  local name, price = sellPrice(id)
  if not name then
    pending[id] = true
    if C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
    return
  end
  pending[id] = nil
  if not ns.Items[id] then ns.db.names[id] = name end
  if not price or price <= 0 then return end
  local prev = ns.db.vendor[id]
  if prev and prev ~= price then
    local ratio = price / prev
    local line = string.format("%s vendor price %s -> %s", name, ns.Money(prev), ns.Money(price))
    addShock(id, name, ratio < 1 and -1 or 1, clamp(math.abs(1 - ratio) * 0.5, 0.05, 0.5), "vendor",
      ratio < 1 and "vendor sell price cut: price floor drops" or "vendor sell price raised: price floor rises", line, prev)
    ns.Alert("Silent change: " .. line)
  end
  ns.db.vendor[id] = price
end

function ns.CheckAllVendorPrices()
  for id in pairs(ns.db.watch) do ns.CheckVendorPrice(id) end
  for id in pairs(ns.Items) do ns.CheckVendorPrice(id) end
end

function ns.OnItemInfo(id, ok)
  if pending[id] and ok then ns.CheckVendorPrice(id) end
end
