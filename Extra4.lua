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

-- "blue post: Herbalism: easier to get" -> "easier to get": the card already says what the post is
local function shortReason(r)
  if not r then return nil end
  local n
  r, n = r:gsub("^blue post:%s*", "")
  if n > 0 then r = r:gsub("^[^:]+:%s+(.+)$", "%1") end   -- and the post's topic after it
  return r
end

-- Items with the same change and reason share a line:
-- "down Sungrass, Blindweed, Icecap · easier to get, more supply"
local function groupLines(items, maxNames)
  local groups, order = {}, {}
  for _, it in ipairs(items) do
    local key = (it.dir or 0) .. "|" .. (shortReason(it.reason) or "")
    local g = groups[key]
    if not g then g = { dir = it.dir or 0, reason = shortReason(it.reason), names = {} }; groups[key] = g; order[#order + 1] = g end
    g.names[#g.names + 1] = it.name
  end
  local out = {}
  for _, g in ipairs(order) do
    local arrow = g.dir > 0 and (C_UP .. "up|r ") or (g.dir < 0 and (C_DOWN .. "down|r ") or "")
    local names = g.names
    local shown = names
    if maxNames and #names > maxNames then
      shown = {}
      for i = 1, maxNames do shown[i] = names[i] end
    end
    local list = table.concat(shown, ", ") .. ((#shown < #names) and (C_MUTED .. " +" .. (#names - #shown) .. " more|r") or "")
    out[#out + 1] = arrow .. list .. (g.reason and (C_MUTED .. " · " .. g.reason .. "|r") or "")
  end
  return out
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
    for k, l in ipairs(groupLines(p.items, 4)) do
      if k > 3 then lines[#lines + 1] = C_MUTED .. "   and more · click to see all|r"; break end
      lines[#lines + 1] = "   " .. l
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
  sc:SetPoint("TOPLEFT", 14, win.top); sc:SetPoint("BOTTOMRIGHT", -16, 14)
  local body = CreateFrame("Frame", nil, sc)
  body:SetSize(532, 400)
  sc:SetScrollChild(body)
  sc:EnableMouseWheel(true)
  -- a thin bar on the right shows where you are; drag it or use the mouse wheel
  local thumb = CreateFrame("Frame", nil, win)
  thumb:SetWidth(5); thumb:EnableMouse(true)
  thumb.box = ns.Box(thumb, { radius = 2, fill = "muted" })
  local function maxScroll() return math.max(0, (body:GetHeight() or 0) - (sc:GetHeight() or 0)) end
  function win:UpdateThumb()
    local viewH, fullH = sc:GetHeight() or 0, body:GetHeight() or 0
    if fullH <= viewH + 2 or viewH <= 0 then thumb:Hide(); return end
    local h = math.max(28, viewH * viewH / fullH)
    local top = (sc:GetVerticalScroll() or 0) / (fullH - viewH) * (viewH - h)
    thumb:ClearAllPoints(); thumb:SetPoint("TOPRIGHT", win, "TOPRIGHT", -5, win.top - top); thumb:SetHeight(h); thumb:Show()
  end
  local function scrollTo(v)
    sc:SetVerticalScroll(math.max(0, math.min(maxScroll(), v))); win:UpdateThumb()
  end
  sc:SetScript("OnMouseWheel", function(self, delta) scrollTo((self:GetVerticalScroll() or 0) - delta * 50) end)
  thumb:SetScript("OnMouseDown", function(self)
    local _, y0 = GetCursorPosition(); local s0 = sc:GetVerticalScroll() or 0
    local scale = self:GetEffectiveScale()
    self:SetScript("OnUpdate", function()
      local _, y = GetCursorPosition()
      local viewH, fullH = sc:GetHeight() or 1, body:GetHeight() or 1
      local h = self:GetHeight() or 28
      local per = (fullH - viewH) / math.max(1, viewH - h)
      scrollTo(s0 + (y0 - y) / scale * per)
    end)
  end)
  thumb:SetScript("OnMouseUp", function(self) self:SetScript("OnUpdate", nil) end)
  win.sc, win.body, win.cards, win.empty, win.thumb = sc, body, {}, false, thumb
end

local function card(i)
  local c = win.cards[i]
  if c then return c end
  c = CreateFrame("Frame", nil, win.body)
  c.box = ns.Box(c, { radius = 12, fill = { "card1", "card2" }, border = "cardBorder" })
  c.title = ns.Text(c, "GoldOracleFont_Label"); c.title:SetPoint("TOPLEFT", 14, -12); c.title:SetWidth(526 - 14 - 124)
  c.title:SetJustifyH("LEFT"); c.title:SetWordWrap(true)
  c.sub = ns.Text(c, "GoldOracleFont_Muted"); c.sub:SetPoint("TOPLEFT", c.title, "BOTTOMLEFT", 0, -4)
  c.text = ns.Text(c, "GoldOracleFont_Body"); c.text:SetPoint("TOPLEFT", c.sub, "BOTTOMLEFT", 0, -8)
  c.text:SetWidth(526 - 28); c.text:SetJustifyH("LEFT"); c.text:SetWordWrap(true); c.text:SetSpacing(2)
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
    c:ClearAllPoints(); c:SetPoint("TOPLEFT", 0, -y); c:SetWidth(526)
    c.title:SetText(p.title)
    c.sub:SetText(kindText(p) .. " · " .. date("%d %b %H:%M", p.t) .. " · " .. ago(p.t))
    local lines = {}
    if p.line then lines[#lines + 1] = C_MUTED .. "“" .. p.line .. "”|r" end
    for _, l in ipairs(groupLines(p.items)) do lines[#lines + 1] = l end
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
  win:UpdateThumb()
end

function ns.ShowTodayPosts()
  if not win then build() end
  win:Show()
  if ns.FocusWindow then ns.FocusWindow(win) end
  ns.RefreshTodayPosts()
  -- once more next frame: text sizes are only exact after the first draw
  if C_Timer and C_Timer.After then C_Timer.After(0, function() if win:IsShown() then ns.RefreshTodayPosts() end end) end
end
function ns.TodayPostsWindow() return win end
