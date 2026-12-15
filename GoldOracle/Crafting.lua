-- GoldOracle: crafting advisor, cooldowns across alts, enchanting services.
-- Recipes are captured per character whenever you open a profession window.
local _, ns = ...

local floor, max, min = math.floor, math.max, math.min
local SALT_SHAKER, REFINED_SALT = 15846, 15409
local CD_PATTERNS = { "^Transmute", "Mooncloth", "Cured Rugged Hide", "Refined Deeprock Salt" }

local function charKey() return UnitName and UnitName("player") or "?" end

function ns.CharData()
  local c = ns.db.chars[charKey()]
  if not c then c = { gold = 0, bags = {}, bank = {} }; ns.db.chars[charKey()] = c end
  c.crafts = c.crafts or {}
  c.cds = c.cds or {}
  return c
end

local function profName()
  if C_TradeSkillUI and C_TradeSkillUI.GetBaseProfessionInfo then
    local ok, info = pcall(C_TradeSkillUI.GetBaseProfessionInfo)
    if ok and info and info.professionName then return info.professionName end
  end
  return nil
end

function ns.RecordCraft(recipeID, sch, reagents)
  local name = sch.name or ""
  local isEnchant = (not sch.outputItemID) and name:find("Enchant") ~= nil
  if not sch.outputItemID and not isEnchant then return end
  local c = ns.CharData()
  c.crafts[recipeID] = {
    name = name, out = sch.outputItemID, qMin = sch.quantityMin or 1,
    qMax = sch.quantityMax or sch.quantityMin or 1, reagents = reagents, prof = profName(), enchant = isEnchant,
  }
  -- cooldowns
  local cd = 0
  if C_TradeSkillUI.GetRecipeCooldown then
    local ok, v = pcall(C_TradeSkillUI.GetRecipeCooldown, recipeID)
    if ok and type(v) == "number" then cd = v end
  end
  local isCd = cd > 0
  if not isCd then for _, p in ipairs(CD_PATTERNS) do if name:find(p) then isCd = true; break end end end
  if isCd then
    c.cds["r" .. recipeID] = { name = name, recipeID = recipeID, readyAt = ns.Now() + cd, out = sch.outputItemID }
  end
end

-- Item cooldowns (Salt Shaker): checked at login and when bag cooldowns change.
function ns.CheckItemCooldowns()
  if not ns.ModuleOn("cooldowns") then return end
  local count = 0
  if C_Item and C_Item.GetItemCount then count = C_Item.GetItemCount(SALT_SHAKER) or 0 end
  local c = ns.CharData()
  if count > 0 and C_Container and C_Container.GetItemCooldown then
    local start, duration = C_Container.GetItemCooldown(SALT_SHAKER)
    local readyAt = ns.Now()
    if start and duration and duration > 0 and GetTime then readyAt = ns.Now() + max(0, start + duration - GetTime()) end
    c.cds["i" .. SALT_SHAKER] = { name = "Salt Shaker (Refined Deeprock Salt)", readyAt = readyAt, out = REFINED_SALT }
  else
    c.cds["i" .. SALT_SHAKER] = nil
  end
end

-- Prices ----------------------------------------------------------------------------
function ns.BuyPrice(id)
  local p = ns.CurrentPrice(id) or ns.RefValue(id) or ns.FallbackPrice[id]
  if p then return p, "ah" end
  local v = ns.VendorPrice and ns.VendorPrice(id)
  if v then return v * 4, "vendor" end   -- vendors usually sell at about 4x what they pay
  return nil
end

local function forecastPrice(id, now)
  local f = ns.Predict(id, 7)
  return f.target or now
end

-- Owned across all characters (bags + bank snapshots).
local function owned(id)
  local n = 0
  for _, c in pairs(ns.db.chars) do
    n = n + ((c.bags and c.bags[id]) or 0) + ((c.bank and c.bank[id]) or 0)
  end
  return n
end

function ns.CraftEval(rec)
  local e = { cost = 0, costFc = 0, missing = {}, canMake = nil }
  for id, q in pairs(rec.reagents or {}) do
    local p, how = ns.BuyPrice(id)
    if not p then e.missing[#e.missing + 1] = id
    else
      e.cost = e.cost + p * q
      e.costFc = e.costFc + (how == "ah" and forecastPrice(id, p) or p) * q
    end
    local can = floor(owned(id) / q)
    e.canMake = e.canMake and min(e.canMake, can) or can
  end
  if rec.enchant then return e end
  local outQ = ((rec.qMin or 1) + (rec.qMax or rec.qMin or 1)) / 2
  local outP = ns.CurrentPrice(rec.out) or ns.RefValue(rec.out) or ns.FallbackPrice[rec.out]
  if not outP then e.noOutput = true; return e end
  e.value = outQ * outP * 0.95
  e.valueFc = outQ * forecastPrice(rec.out, outP) * 0.95
  e.profit = e.value - e.cost
  e.profitFc = e.valueFc - e.costFc
  e.margin = e.cost > 0 and e.profit / e.cost or nil
  local mi = ns.MarketInfo and ns.MarketInfo(rec.out)
  e.perDay = mi and not mi.partial and mi.perDay or nil
  if #e.missing > 0 then e.advice, e.color = "price-check the materials", "ff9933"
  elseif e.profit <= 0 then e.advice, e.color = "sell the materials", "ff5050"
  elseif e.perDay and e.perDay < 1 then e.advice, e.color = "craft only to order (sells slowly)", "ffd100"
  elseif e.profitFc > e.profit * 1.15 + 1000 then e.advice, e.color = "craft, then hold: worth more next week", "40ff40"
  elseif e.profitFc < e.profit * 0.85 - 1000 then e.advice, e.color = "craft and sell now: margin forecast to shrink", "40ff40"
  else e.advice, e.color = "craft and sell", "40ff40" end
  return e
end

-- Unique recipes across characters (not enchants), best profit first.
function ns.CraftList()
  local seen, out = {}, {}
  for cname, c in pairs(ns.db.chars) do
    for rid, rec in pairs(c.crafts or {}) do
      if not rec.enchant then
        local row = seen[rid]
        if not row then
          row = { rid = rid, rec = rec, chars = {} }
          seen[rid] = row
          out[#out + 1] = row
        end
        row.chars[#row.chars + 1] = cname
      end
    end
  end
  for _, row in ipairs(out) do row.eval = ns.CraftEval(row.rec) end
  table.sort(out, function(a, b) return (a.eval.profit or -1e12) > (b.eval.profit or -1e12) end)
  return out
end

-- Cooldowns -------------------------------------------------------------------------
function ns.CooldownList()
  local out, now = {}, ns.Now()
  for cname, c in pairs(ns.db.chars) do
    for key, cd in pairs(c.cds or {}) do
      local rec = cd.recipeID and c.crafts and c.crafts[cd.recipeID]
      local profit
      if rec then local e = ns.CraftEval(rec); profit = e.profit end
      out[#out + 1] = { char = cname, key = key, name = cd.name, readyAt = cd.readyAt or now,
        ready = (cd.readyAt or now) <= now, profit = profit, out = cd.out }
    end
  end
  table.sort(out, function(a, b) return a.readyAt < b.readyAt end)
  return out
end

local function fmtLeft(sec)
  if sec <= 0 then return "ready" end
  if sec >= 86400 then return string.format("%dd %dh", floor(sec / 86400), floor(sec % 86400 / 3600)) end
  if sec >= 3600 then return string.format("%dh %dm", floor(sec / 3600), floor(sec % 3600 / 60)) end
  return string.format("%dm", math.ceil(sec / 60))
end
ns.FmtLeft = fmtLeft

local watch, announced = nil, {}
local function checkReady(atLogin)
  if not ns.ModuleOn("cooldowns") then return end
  local ready = {}
  for _, cd in ipairs(ns.CooldownList()) do
    local k = cd.char .. ":" .. cd.key
    if cd.ready and not announced[k] then
      announced[k] = true
      ready[#ready + 1] = string.format("%s: %s%s", cd.char, cd.name,
        cd.profit and string.format(" (%s%s)", cd.profit >= 0 and "+" or "", ns.Money(math.abs(cd.profit))) or "")
    elseif not cd.ready then
      announced[k] = nil
    end
  end
  if #ready > 0 then
    if atLogin then ns.Print("Cooldowns ready: " .. table.concat(ready, ", "))
    else ns.Alert("Cooldown ready: " .. table.concat(ready, ", ")) end
  end
end

function ns.StartCooldownWatch()
  if ns.ModuleOn("cooldowns") then
    if not watch and C_Timer then watch = C_Timer.NewTicker(60, function() checkReady(false) end) end
  elseif watch then
    watch:Cancel(); watch = nil
  end
end

function ns.CooldownLogin()
  ns.CheckItemCooldowns()
  checkReady(true)
  ns.StartCooldownWatch()
end

-- Enchanting services -------------------------------------------------------------------
local function shortEnchant(name)
  name = name:gsub("^Enchant ", "")
  name = name:gsub(" %- ", ": ")
  return name
end

function ns.EnchantList()
  local seen, out = {}, {}
  local tip = (ns.db.opts.enchantTip or 15) / 100
  for _, c in pairs(ns.db.chars) do
    for rid, rec in pairs(c.crafts or {}) do
      if rec.enchant and not seen[rid] then
        seen[rid] = true
        local e = ns.CraftEval(rec)
        local cost = e.cost
        local fee = max(10000, floor(cost * tip / 100) * 100)        -- at least 1g for your time
        out[#out + 1] = { rid = rid, name = rec.name, short = shortEnchant(rec.name), cost = cost,
          price = floor((cost + fee) / 10000 + 0.5) * 10000, fee = fee, missing = #e.missing > 0 }
      end
    end
  end
  table.sort(out, function(a, b) return a.cost > b.cost end)
  return out
end

-- One trade-chat line (max 255 characters) with the priciest enchants you know.
function ns.EnchantTradeLine(list)
  list = list or ns.EnchantList()
  local name = UnitName and UnitName("player") or "me"
  local head = "WTS enchants: "
  local tail = " | Your mats: tip only. /w " .. name
  local parts, len = {}, #head + #tail
  for _, e in ipairs(list) do
    if not e.missing then
      local piece = string.format("%s %dg", e.short, floor(e.price / 10000))
      if len + #piece + 2 > 255 then break end
      parts[#parts + 1] = piece
      len = len + #piece + 2
    end
  end
  if #parts == 0 then return nil end
  return head .. table.concat(parts, ", ") .. tail
end
