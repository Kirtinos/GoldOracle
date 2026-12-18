-- GoldOracle: today's posts. The footer's "N new posts today" shows them: hover for a
-- quick look, click for a window that stays until you close it.
local _, ns = ...
ns.spareLoaded = (ns.spareLoaded or 0) + 1   -- lets Core.lua check the spares loaded

local DAY = 86400
local C_UP, C_DOWN, C_MUTED, C_GOLD = "|cff66e07a", "|cffff6b6b", "|cff9a9080", "|cffffc84d"

-- Posts and hotfixes from the last 24 hours, one entry per post (a post can touch many
-- items), newest first: { title, kind, t, url, line, items = { {name, dir, reason}, ... } }
function ns.TodayPosts()
  local now, byKey, out = ns.Now(), {}, {}
  for _, s in ipairs(ns.db.signals or {}) do
    if s.src ~= "seen in game" and s.t and now - s.t < DAY and now - s.t >= -3600 then
      local key = s.url or s.src or ("?" .. s.t)
      local p = byKey[key]
      if not p then
        p = { title = s.src or "Post", kind = s.kind, t = s.t, url = s.url, line = s.line, items = {}, seen = {} }
        byKey[key] = p; out[#out + 1] = p
      end
      if s.t > p.t then p.t = s.t end
      if s.kind == "announce" then p.kind = "announce" end
      local name = (s.id and ns.ItemName and ns.ItemName(s.id)) or s.name or "?"
      if not p.seen[name] then
        p.seen[name] = true
        p.items[#p.items + 1] = { name = name, id = s.id, dir = s.dir or 0, reason = s.reason }
      end
    end
  end
  for _, p in ipairs(out) do p.seen = nil end
  table.sort(out, function(a, b) return a.t > b.t end)
  return out
end

local function ago(t)
  local s = ns.Now() - t
  if s < 3600 then return math.max(1, math.floor(s / 60)) .. " min ago" end
  return math.floor(s / 3600) .. " h ago"
end

local function kindText(p) return p.kind == "announce" and "blue post" or "hotfix" end

local function itemLine(it)
  local arrow = it.dir > 0 and (C_UP .. "up|r ") or (it.dir < 0 and (C_DOWN .. "down|r ") or "")
  return arrow .. it.name .. (it.reason and (C_MUTED .. " · " .. it.reason .. "|r") or "")
end

-- The short version for the hover window: every post, its first few items.
function ns.TodayPostsText(posts)
  posts = posts or ns.TodayPosts()
  if #posts == 0 then return C_MUTED .. "No new posts or hotfixes in the last 24 hours.|r" end
  local lines = {}
  for i, p in ipairs(posts) do
    if i > 6 then lines[#lines + 1] = C_MUTED .. "+" .. (#posts - 6) .. " more · click to see all|r"; break end
    if i > 1 then lines[#lines + 1] = " " end
    lines[#lines + 1] = C_GOLD .. p.title .. "|r" .. C_MUTED .. "  " .. kindText(p) .. " · " .. ago(p.t) .. "|r"
    for k, it in ipairs(p.items) do
      if k > 3 then lines[#lines + 1] = C_MUTED .. "   +" .. (#p.items - 3) .. " more items|r"; break end
      lines[#lines + 1] = "   " .. itemLine(it)
    end
  end
  return table.concat(lines, "\n")
end

function ns.TodayPostsTitle(posts)
  local n = #(posts or ns.TodayPosts())
  return n == 1 and "1 new post today" or (n .. " new posts today")
end

-- The window that stays: every post in full, with its link.
local win
local function build()
  win = ns.DialogFrame("GoldOracleTodayPosts", 560, 480, "New posts today")
  local sc = CreateFrame("ScrollFrame", nil, win)
  sc:SetPoint("TOPLEFT", 14, win.top); sc:SetPoint("BOTTOMRIGHT", -14, 14)
  local body = CreateFrame("Frame", nil, sc)
  body:SetSize(532, 400)
  sc:SetScrollChild(body)
  sc:EnableMouseWheel(true)
  sc:SetScript("OnMouseWheel", function(self, delta)
    local maxS = math.max(0, (body:GetHeight() or 0) - (self:GetHeight() or 0))
    self:SetVerticalScroll(math.max(0, math.min(maxS, (self:GetVerticalScroll() or 0) - delta * 40)))
  end)
  win.sc, win.body, win.cards, win.empty = sc, body, {}, false
end

local function card(i)
  local c = win.cards[i]
  if c then return c end
  c = CreateFrame("Frame", nil, win.body)
  c.box = ns.Box(c, { radius = 12, fill = { "card1", "card2" }, border = "cardBorder" })
  c.title = ns.Text(c, "GoldOracleFont_Label"); c.title:SetPoint("TOPLEFT", 14, -12); c.title:SetPoint("RIGHT", -120, 0)
  c.title:SetJustifyH("LEFT")
  c.sub = ns.Text(c, "GoldOracleFont_Muted"); c.sub:SetPoint("TOPLEFT", c.title, "BOTTOMLEFT", 0, -4)
  c.text = ns.Text(c, "GoldOracleFont_Body"); c.text:SetPoint("TOPLEFT", c.sub, "BOTTOMLEFT", 0, -8)
  c.text:SetPoint("RIGHT", -14, 0); c.text:SetJustifyH("LEFT"); c.text:SetWordWrap(true); c.text:SetSpacing(2)
  c.link = ns.Button(c, "Copy link", 96, 26, nil, "Copy link", "Opens the link to copy into your browser.")
  c.link:SetPoint("TOPRIGHT", -12, -10)
  c.link:SetScript("OnClick", function(self) if self.url then ns.ShowLink(self.url, self.label) end end)
  win.cards[i] = c
  return c
end

function ns.RefreshTodayPosts()
  if not (win and win:IsShown()) then return end
  local posts = ns.TodayPosts()
  win.title:SetText(ns.TodayPostsTitle(posts))
  local y = 0
  for i, p in ipairs(posts) do
    local c = card(i)
    c:ClearAllPoints(); c:SetPoint("TOPLEFT", 0, -y); c:SetWidth(532)
    c.title:SetText(p.title)
    c.sub:SetText(kindText(p) .. " · " .. date("%d %b %H:%M", p.t) .. " · " .. ago(p.t))
    local lines = {}
    if p.line then lines[#lines + 1] = C_MUTED .. "“" .. p.line .. "”|r" end
    for _, it in ipairs(p.items) do lines[#lines + 1] = itemLine(it) end
    c.text:SetText(table.concat(lines, "\n"))
    c.link.url, c.link.label = p.url, p.title
    if p.url then c.link:Show() else c.link:Hide() end
    local h = 12 + (c.title:GetStringHeight() or 16) + 4 + (c.sub:GetStringHeight() or 14) + 8 + (c.text:GetStringHeight() or 16) + 14
    c:SetHeight(h); c:Show()
    y = y + h + 8
  end
  for i = #posts + 1, #win.cards do win.cards[i]:Hide() end
  if not win.empty then
    win.empty = ns.Text(win.body, "GoldOracleFont_Muted"); win.empty:SetPoint("TOPLEFT", 4, -4)
    win.empty:SetText("No new posts or hotfixes in the last 24 hours.")
  end
  if #posts == 0 then win.empty:Show() else win.empty:Hide() end
  win.body:SetHeight(math.max(40, y))
  win:SetHeight(math.min(560, math.max(160, y - win.top + 14)))   -- as tall as the posts need
  win.sc:SetVerticalScroll(0)
end

function ns.ShowTodayPosts()
  if not win then build() end
  win:Show()
  if ns.FocusWindow then ns.FocusWindow(win) end
  ns.RefreshTodayPosts()
end
function ns.TodayPostsWindow() return win end
