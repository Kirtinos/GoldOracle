-- GoldOracle: gold planner window (setup at the top, the plan below).
local _, ns = ...

local win, body, kindBtns, riskBtns, targetBox, qtyBox, daysBox, hoursBox, countChk, targetLabel, qtyLabel, presetBtns
local KINDS = { { "gold", "Gold amount" }, { "item", "An item" }, { "kit", "Weekly raid kit" } }
local RISKS = { { 1, "Instances & quiet only" }, { 2, "Avoid high-risk zones" }, { 3, "Any zone" } }
local PRESETS = {
  { "Caster", "Flask of Supreme Power x1, Major Mana Potion x4" },
  { "Healer", "Flask of Distilled Wisdom x1, Major Mana Potion x5" },
  { "Melee", "Elixir of the Mongoose x2, Major Healing Potion x3" },
  { "Tank", "Flask of the Titans x1, Major Healing Potion x4" },
}
local draft = { kind = "gold", maxRisk = 2 }

local function label(parent, text, x, y)
  local fs = parent:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
  fs:SetPoint("TOPLEFT", x, y); fs:SetText(text)
  return fs
end

local function box(parent, w, x, y, numeric)
  local e = CreateFrame("EditBox", nil, parent, "InputBoxTemplate")
  e:SetSize(w, 20); e:SetPoint("TOPLEFT", x, y); e:SetAutoFocus(false)
  if numeric then e:SetNumeric(false) end
  e:SetScript("OnEscapePressed", e.ClearFocus)
  e:SetScript("OnEnterPressed", e.ClearFocus)
  return e
end

local function button(parent, text, w, x, y, fn)
  local b = ns.Button(parent, text, w, 22)
  b:SetPoint("TOPLEFT", x, y); b:SetScript("OnClick", fn)
  return b
end

local function refreshSetup()
  for i, b in ipairs(kindBtns) do if KINDS[i][1] == draft.kind then b:LockHighlight() else b:UnlockHighlight() end end
  for i, b in ipairs(riskBtns) do if RISKS[i][1] == draft.maxRisk then b:LockHighlight() else b:UnlockHighlight() end end
  if draft.kind == "gold" then
    targetLabel:SetText("Amount (gold):"); qtyLabel:SetText(""); qtyBox:Hide()
  elseif draft.kind == "item" then
    targetLabel:SetText("Item (name, ID or shift-click):"); qtyLabel:SetText("How many:"); qtyBox:Show()
  else
    targetLabel:SetText("Per raid night (Item xN, ...):"); qtyLabel:SetText("Raid nights/week:"); qtyBox:Show()
  end
  for _, b in ipairs(presetBtns) do b:SetShown(draft.kind == "kit") end
end

local function showPlan()
  if not ns.db.goal then
    body:SetText("Set a goal above and press Make plan.")
  else
    body:SetText(table.concat(ns.PlanLines(ns.MakePlan(ns.db.goal)), "\n"))
  end
  win.content:SetHeight(body:GetStringHeight() + 10)
end

local function makeGoal()
  local hours = tonumber(hoursBox:GetText())
  if not hours or hours <= 0 then ns.Print("Enter how many hours a day you can play (for example 2)."); return end
  local days = tonumber(daysBox:GetText())
  local goal = { kind = draft.kind, hours = hours, maxRisk = draft.maxRisk,
    countItems = countChk:GetChecked() and true or false, created = ns.Now() }
  if days and days > 0 then goal.days = days; goal.deadline = ns.Now() + days * 86400 end
  local t = targetBox:GetText() or ""
  if draft.kind == "gold" then
    goal.amount = (tonumber((t:gsub("[^%d%.]", ""))) or 0) * 10000
    if goal.amount <= 0 then ns.Print("Enter an amount of gold."); return end
  elseif draft.kind == "item" then
    ns.BuildNameIndex()
    local id = tonumber(t:match("item:(%d+)") or t:match("^%s*(%d+)%s*$"))
    if not id then
      local e = ns.nameByLower[string.lower((t:gsub("^%s+", ""):gsub("%s+$", "")))]
      id = e and e.id
    end
    if not id then ns.Print("Couldn't find that item. Shift-click it into the box, or search it on the auction house first."); return end
    goal.id = id
    goal.qty = tonumber(qtyBox:GetText()) or 1
  else
    goal.kit = ns.ParseKit(t)
    goal.kitText = t
    goal.nights = tonumber(qtyBox:GetText()) or 1
    if #goal.kit == 0 then ns.Print("No items recognised in the kit. Use names like: Flask of the Titans x1"); return end
  end
  ns.db.goal = goal
  ns.SnapshotChar("bags")
  showPlan()
end

local function build()
  win = ns.Window("GoldOraclePlanner", "plan", "gold planner")
  -- the setup rows below were laid out from y = -30; shift them under the header
  local dy = win.top + 30
  local function Y(y) return y + dy end

  label(win, "Goal:", 14, Y(-34))
  kindBtns = {}
  for i, k in ipairs(KINDS) do
    kindBtns[i] = button(win, k[2], 130, 60 + (i - 1) * 134, Y(-30), function() draft.kind = k[1]; refreshSetup() end)
  end
  targetLabel = label(win, "", 14, Y(-62))
  targetBox = box(win, 300, 200, Y(-58))
  qtyLabel = label(win, "", 14, Y(-86))
  qtyBox = box(win, 50, 200, Y(-82))
  presetBtns = {}
  for i, pr in ipairs(PRESETS) do
    presetBtns[i] = button(win, pr[1], 70, 260 + (i - 1) * 74, Y(-82), function() targetBox:SetText(pr[2]) end)
  end
  label(win, "Deadline in days (optional):", 14, Y(-110))
  daysBox = box(win, 50, 200, Y(-106))
  label(win, "Hours per day:", 270, Y(-110))
  hoursBox = box(win, 50, 370, Y(-106))
  label(win, "World PvP risk:", 14, Y(-136))
  riskBtns = {}
  for i, r in ipairs(RISKS) do
    riskBtns[i] = button(win, r[2], 150, 110 + (i - 1) * 154, Y(-132), function() draft.maxRisk = r[1]; refreshSetup() end)
  end
  countChk = CreateFrame("CheckButton", nil, win, "UICheckButtonTemplate")
  countChk:SetPoint("TOPLEFT", 10, Y(-158)); countChk:SetChecked(true)
  label(win, "Count items in bags and bank as money", 40, Y(-165))
  local mk = button(win, "Make plan", 140, ns.WIN_W - 154, Y(-160), makeGoal)
  mk:SetBackdropBorderColor(1, 0.82, 0.2, 1)

  local sf = CreateFrame("ScrollFrame", nil, win, "UIPanelScrollFrameTemplate")
  sf:SetPoint("TOPLEFT", 12, Y(-198)); sf:SetPoint("BOTTOMRIGHT", -32, 12)
  local content = CreateFrame("Frame", nil, sf); content:SetSize(ns.WIN_W - 60, 10); sf:SetScrollChild(content)
  body = content:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
  body:SetPoint("TOPLEFT"); body:SetWidth(ns.WIN_W - 60); body:SetJustifyH("LEFT"); body:SetSpacing(2)
  win.content = content

  -- shift-clicking an item while the box has focus puts its link in the box
  if hooksecurefunc and ChatEdit_InsertLink then
    hooksecurefunc("ChatEdit_InsertLink", function(link)
      if targetBox:HasFocus() and link then targetBox:SetText(link) end
    end)
  end

  -- load the saved goal into the form
  local g = ns.db.goal
  if g then
    draft.kind, draft.maxRisk = g.kind, g.maxRisk or 2
    hoursBox:SetText(tostring(g.hours or 2))
    if g.kind == "gold" then targetBox:SetText(tostring(math.floor((g.amount or 0) / 10000)))
    elseif g.kind == "item" then targetBox:SetText(ns.ItemName(g.id) or tostring(g.id)); qtyBox:SetText(tostring(g.qty or 1))
    else targetBox:SetText(g.kitText or ""); qtyBox:SetText(tostring(g.nights or 1)) end
    countChk:SetChecked(g.countItems ~= false)
  else
    hoursBox:SetText("2")
  end
  refreshSetup()
end

function ns.RefreshPlanner() if win and win:IsShown() then showPlan() end end

function ns.TogglePlanner()
  if not win then build() end
  if win:IsShown() then win:Hide() else win:Show(); showPlan() end
end
