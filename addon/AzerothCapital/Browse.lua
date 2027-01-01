-- Azeroth Capital — the shape some of the terminal's views share (the
-- crates and writs, the quests' goods, every recipe): up to four cards over
-- it; on the left what to choose from, under a search box and rows of
-- chips; on the right what is chosen, in words, with its buttons, over its
-- rows. Each list scrolls by the wheel. The views say what goes in it;
-- nothing is reckoned here.

local _, ns = ...
local T = ns.Terminal
local B = {}
ns.Browse = B

B.CARDS, B.BARS, B.CHIPS, B.BUTTONS = 4, 3, 12, 2
B.pages = {} -- every view made here, by its tab (Checkup.lua goes through them)

local function W() return T.W end
local function dim(s) return W().GREY .. s .. "|r" end
B.Dim = dim

function B.Coins(v) return ns.Coins(math.floor(v + 0.5)) end
-- A sum of many things: from ten gold on, the gold alone.
function B.Round(v) return B.Coins(v >= 100000 and math.floor(v / 10000 + 0.5) * 10000 or v) end

function B.TipLines(owner, lines)
	if not (GameTooltip and lines and lines[1]) then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	for i, line in ipairs(lines) do
		if i == 1 then GameTooltip:AddLine(tostring(line), 0.85, 0.72, 0.4) else GameTooltip:AddLine(tostring(line), 1, 1, 1, true) end
	end
	GameTooltip:Show()
end
local function hideTip() if GameTooltip then GameTooltip:Hide() end end

-- To the item at the open auction house, else its page.
function B.ToItem(id)
	return function() if not (ns.Items and ns.Items.ToAuction and ns.Items.ToAuction(id, ns.Items.Name(id))) then T.ShowItem(id) end end
end

-- A material in a list of what something takes: «✓ 20× Name  you have 5».
function B.Need(have, n, name)
	local part = have > 0 and have < n and dim("  " .. string.format(ns.T("ne hai %d", "you have %d"), have)) or ""
	return string.format("%s%d× %s%s", have >= n and (ns.TICK .. " ") or "", n, name, part)
end

local function wheel(U, col, key)
	for _, b in ipairs(col.rows) do
		if b.EnableMouseWheel then b:EnableMouseWheel(true) end
		b:SetScript("OnMouseWheel", function(_, delta)
			U.at[key] = math.max(0, U.at[key] - delta * 2)
			ns.Safe(U.Refresh)
		end)
	end
end

local function wrapped(p, lines)
	local fs = W().text(p, "small", 372)
	if fs.SetWordWrap then fs:SetWordWrap(true) end
	if fs.SetMaxLines then fs:SetMaxLines(lines) end
	if fs.SetJustifyV then fs:SetJustifyV("TOP") end
	return fs
end

-- A view of the terminal. `o`:
--   id       the tab's
--   views    its lists' keys; the first is the one it opens on
--   name     function(view): the words on a view's chip
--   cards    function(): { { glyph, label, figure, sub, tip = function,
--            click }, … }, or nil: no cards
--   bars     function(view): rows of chips under the views' own:
--            { { { key, label or icon, tip = lines, on, click }, … }, … }
--            (a row of several is a filter, and the full check presses
--            each: a chip that does something stands alone in its row)
--   search   function(): what the search box says while empty; nil: no box
--   beside   function(): one chip on the box's right: { label, tip, on, click }
--   list     function(view): the lines (each with its `key`), their title
--   detail   function(view, key): what is chosen: { id, name, icon, first,
--            second, third, note, buttons = { { text, tip, click }, … },
--            title, rows }; nil: nothing
--   head     how high the part in words is (126)
--   keep     function(was): what its filters are on, as a list; with one,
--            they go back on it (the full check presses them all)
--   empty    function(view): what an empty list says
--   sizes    { list = its rows at most, right = the room of its figures,
--            partsRight = that of the rows on the right }
-- Returns the page: Build, Layout, Fill (the terminal's), Refresh, Choose,
-- View, Open, and what is chosen in it (mode, pick, at, query).
function B.New(o)
	local size = o.sizes or {}
	-- Where the parts sit, each on a card (`pad` in).
	local P = { x = 16, w = 330, rx = 384, pad = 12, top = 66, chip = 22, right = size.right or 104, rows = size.list or 24, parts = 20, partsRight = size.partsRight or 150, head = o.head or 126, gap = 8, beside = 96 }
	local U = { P = P, VIEWS = o.views, Lines = o.list, mode = o.views[1], pick = {}, at = { list = 0, parts = 0 }, query = "", lw = P.w }

	function U.IsOpen() return T.frame ~= nil and T.frame:IsShown() and T.tab == o.id and not T.IsMini() end
	function U.Refresh() if U.IsOpen() then T.Refresh() end end

	function U.Choose(id)
		U.pick[U.mode] = id
		U.at.parts, U.good = 0, nil
		U.Refresh()
	end

	-- The list anew, from its first line (another view, filter or search).
	function U.Again()
		U.at.list, U.at.parts = 0, 0
		U.Refresh()
	end

	function U.View(mode)
		if mode == U.mode then return end
		U.mode = mode
		ns.Trail.Add("list " .. o.id .. " " .. tostring(mode))
		U.Again()
	end

	-- A text in the search box, as if written there.
	function U.Search(text)
		U.query = ns.Plain(text or "")
		U.at.list, U.at.parts = 0, 0
		local p = T.panes and T.panes[o.id]
		if p and p.search then p.search:SetText(U.query) end
		U.Refresh()
	end

	-- The page on one of its lists; false when the window cannot open.
	function U.Open(mode)
		for _, v in ipairs(o.views) do if v == mode then U.mode, U.at.list, U.at.parts = v, 0, 0 end end
		return T.ShowTab(o.id)
	end

	-- The rows of chips over the list: the views' own first, when more than
	-- one.
	local function bars()
		local out = {}
		if #o.views > 1 then
			local row = {}
			for i, v in ipairs(o.views) do row[i] = { key = v, label = o.name(v), on = v == U.mode, click = function() U.View(v) end } end
			out[1] = row
		end
		for _, row in ipairs(o.bars and o.bars(U.mode) or {}) do out[#out + 1] = row end
		return out
	end

	function U.Build(p)
		local w = W()
		p.cards = {}
		for i = 1, o.cards and B.CARDS or 0 do p.cards[i] = w.statCard(p) end
		p.left = ns.Theme.Panel(p)
		if o.search then
			local box = CreateFrame("EditBox", nil, p, "InputBoxTemplate")
			box:SetSize(200, 22)
			box:SetAutoFocus(false)
			box:SetMaxLetters(60)
			ns.Theme.Search(box, o.search())
			if U.query ~= "" then box:SetText(U.query) end
			box:HookScript("OnTextChanged", function(self)
				local text = ns.Plain(self:GetText() or "")
				if text == U.query then return end
				U.query = text
				ns.Debounce("browse:" .. o.id, 0.2, U.Again)
			end)
			box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
			box:SetScript("OnEnterPressed", function(self) self:ClearFocus() end)
			p.search = box
		end
		local function chip()
			local b = ns.Theme.Chip(CreateFrame("Button", nil, p, BackdropTemplateMixin and "BackdropTemplate" or nil))
			b.icon = b:CreateTexture(nil, "ARTWORK")
			b.icon:SetSize(18, 18)
			b.icon:SetPoint("CENTER", b, "CENTER", 0, 0)
			if b.icon.SetTexCoord then b.icon:SetTexCoord(0.08, 0.92, 0.08, 0.92) end
			b.icon:Hide()
			b:SetScript("OnClick", function(self) if self.chip then ns.Safe(self.chip.click) end end)
			b:HookScript("OnEnter", function(self) if self.chip and self.chip.tip then ns.Safe(B.TipLines, self, self.chip.tip) end end)
			b:HookScript("OnLeave", hideTip)
			b.chip = false
			b:Hide()
			return b
		end
		p.beside = o.beside and chip() or false
		p.bars = {}
		for r = 1, B.BARS do
			p.bars[r] = {}
			for i = 1, B.CHIPS do p.bars[r][i] = chip() end
		end
		p.chips = p.bars[1]
		p.list = w.column(p, "", P.x, -P.top - 34, P.w, P.rows, P.right, true)
		wheel(U, p.list, "list")
		p.head = ns.Theme.Panel(p)
		p.icon = ns.Theme.Icon(p:CreateTexture(nil, "ARTWORK"))
		p.icon:SetSize(30, 30)
		p.name = w.text(p, "title", 300)
		p.first, p.second, p.third = wrapped(p, 2), wrapped(p, 2), wrapped(p, 2)
		p.buttons = {}
		for i = 1, B.BUTTONS do
			local b = ns.Theme.Button(CreateFrame("Button", nil, p, "UIPanelButtonTemplate"))
			b:SetSize(150, 22)
			b:SetScript("OnClick", function(self)
				if self.act then ns.Safe(self.act.click) end
				ns.Safe(U.Refresh)
			end)
			b:SetScript("OnEnter", function(self) if self.act and self.act.tip then ns.Safe(B.TipLines, self, self.act.tip) end end)
			b:SetScript("OnLeave", hideTip)
			b.act = false
			p.buttons[i] = b
		end
		p.note = wrapped(p, 2)
		p.parts = w.column(p, "", P.rx, -P.top - P.head, 372, P.parts, P.partsRight, true):Card()
		wheel(U, p.parts, "parts")
	end

	-- The left column under `rows` rows of chips.
	local shown
	local function layoutList(p, rows)
		shown = rows
		local top, lw = p.topH, p.lw
		local y = top + 8
		if o.search then
			p.search:ClearAllPoints()
			p.search:SetPoint("TOPLEFT", p, "TOPLEFT", P.x + 6, -y)
			p.search:SetWidth(lw - 8 - (p.beside and P.beside + 6 or 0))
			if p.beside then
				p.beside:ClearAllPoints()
				p.beside:SetPoint("TOPLEFT", p, "TOPLEFT", P.x + lw - P.beside, -y)
				p.beside:SetSize(P.beside, P.chip)
				p.beside.label:SetWidth(P.beside - 6)
			end
			y = y + 26
		end
		for r = 1, rows do
			for _, b in ipairs(p.bars[r]) do b.y = y end
			y = y + P.chip + 4
		end
		p.list:Resize(P.x, lw)
		p.list:Place(-y - 6, math.max(3, math.min(P.rows, math.floor((p.h - y - 6 - 26) / 20))))
	end

	function U.Bars(view) return o.bars and o.bars(view) or {} end
	U.Keep = o.keep

	function U.Layout(p, w, h)
		p.w, p.h = w, h
		local pad, gap = P.pad, P.gap
		-- (In a low window the lists take the cards' room.)
		local cards = h >= 330 and #p.cards > 0
		local top = cards and P.top or 0
		local cw = math.floor((w - 2 * (P.x - pad) - 3 * gap) / 4)
		for i, b in ipairs(p.cards) do
			W().placeStat(b, p, P.x - pad + (i - 1) * (cw + gap), -4, cw)
			if cards then b:Show() else b:Hide() end
		end
		local lw = math.max(250, math.min(P.w, math.floor(w * 0.42)))
		P.rx = P.x + lw + 2 * pad + gap
		local rw = math.max(240, w - P.rx - P.x)
		P.rw, U.lw = rw, lw
		p.topH, p.lw = top, lw
		p.left:Place(P.x - pad, -top, lw + 2 * pad, h - top)
		layoutList(p, shown or #bars())
		p.head:Place(P.rx - pad, -top, rw + 2 * pad, P.head)
		p.icon:ClearAllPoints()
		p.icon:SetPoint("TOPLEFT", p, "TOPLEFT", P.rx, -top - 8)
		local half = math.min(170, math.floor((rw - 8) / 2))
		for _, x in ipairs({ { p.name, 40, 12, rw - 40 }, { p.first, 0, 42, rw }, { p.note, half + 8, P.head - 32, rw - half - 8 } }) do
			x[1]:ClearAllPoints()
			x[1]:SetPoint("TOPLEFT", p, "TOPLEFT", P.rx + x[2], -top - x[3])
			x[1]:SetWidth(x[4])
		end
		for i, b in ipairs(p.buttons) do
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", p, "TOPLEFT", P.rx + (i - 1) * (half + 8), -top - P.head + 30)
			b:SetWidth(half)
		end
		for _, x in ipairs({ { p.second, p.first }, { p.third, p.second } }) do
			x[1]:SetWidth(rw)
			x[1]:ClearAllPoints()
			x[1]:SetPoint("TOPLEFT", x[2], "BOTTOMLEFT", 0, -2)
		end
		p.parts:Resize(P.rx, rw)
		p.parts.boxH = h - top - P.head - gap
		p.parts:Place(-top - P.head - gap - 10, math.max(2, math.min(P.parts, math.floor((h - top - P.head - gap - 36) / 20))))
	end

	local function fillBars(p)
		local rows = bars()
		if #rows ~= shown then layoutList(p, #rows) end
		if p.beside then
			local c = o.beside()
			p.beside.chip = c
			p.beside.label:SetText(c.label)
			ns.Theme.Choose(p.beside, c.on and true or false)
			p.beside:Show()
		end
		for r = 1, B.BARS do
			local row = rows[r] or {}
			local n = math.min(#row, B.CHIPS)
			local one = n > 0 and math.floor((p.lw - 4 * (n - 1)) / n) or 0
			for i, b in ipairs(p.bars[r]) do
				local c = i <= n and row[i] or false
				b.chip = c
				if c then
					b:SetSize(one, P.chip)
					b.label:SetWidth(one - 6)
					b:ClearAllPoints()
					b:SetPoint("TOPLEFT", p, "TOPLEFT", P.x + (i - 1) * (one + 4), -b.y)
					b.label:SetText(c.icon and "" or c.label or "")
					if c.icon then
						b.icon:SetTexture(c.icon)
						if b.icon.SetDesaturated then b.icon:SetDesaturated(c.off and true or false) end
						b.icon:Show()
					else
						b.icon:Hide()
					end
					ns.Theme.Choose(b, c.on and true or false)
					b:Show()
				else
					b:Hide()
				end
			end
		end
	end

	-- A list's lines from where it is scrolled to, and the scroll kept in
	-- it. Second value: which of how many show («1–12 di 30»), when not all
	-- do.
	local function window(lines, key, room)
		U.at[key] = math.max(0, math.min(U.at[key], #lines - room))
		if U.at[key] == 0 and #lines <= room then return lines, "" end
		local out = {}
		for k = U.at[key] + 1, math.min(#lines, U.at[key] + room) do out[#out + 1] = lines[k] end
		return out, dim("  " .. string.format(ns.T("%d–%d di %d", "%d–%d of %d"), U.at[key] + 1, U.at[key] + #out, #lines))
	end

	-- A list's title with which of its lines show, or without where the
	-- window is too narrow for both.
	local function titled(list, title, range)
		list:SetTitle(title .. range)
		local t = list.title
		if range ~= "" and t and t.GetUnboundedStringWidth and (tonumber((t:GetUnboundedStringWidth())) or 0) > (tonumber((t:GetWidth())) or math.huge) then list:SetTitle(title) end
	end

	function U.Fill(p)
		if not p.h then U.Layout(p, 760, 364) end
		for i, card in ipairs(o.cards and o.cards() or {}) do
			local b = p.cards[i]
			b.card = card
			if b.glyph then ns.Theme.SetGlyph(b.glyph, card.glyph) end
			b.label:SetText(card.label)
			b.figure:SetText(ns.Coined(card.figure))
			b.sub:SetText(dim(ns.Coined(card.sub or "")))
		end
		fillBars(p)
		U.waiting = false
		local v = o.detail(U.mode, U.pick[U.mode])
		p.view = v or false
		local lines, title = o.list(U.mode)
		-- (What is chosen, in the accent.)
		for _, l in ipairs(lines) do if v and l.key == v.id then l[1] = W().GOLD_TEXT .. l[1]:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") .. "|r" end end
		local range
		lines, range = window(lines, "list", p.list:Capacity())
		titled(p.list, title, range)
		p.list:Fill(lines, o.empty and o.empty(U.mode) or ns.T("Qui non c'è ancora niente.", "Nothing here yet."))
		p.name:SetText(v and v.name or "")
		p.first:SetText(v and ns.Coined(v.first or "") or "")
		p.second:SetText(v and dim(ns.Coined(v.second or "")) or "")
		p.third:SetText(v and dim(ns.Coined(v.third or "")) or "")
		if v and v.icon then p.icon:SetTexture(v.icon) p.icon:Show() else p.icon:Hide() end
		-- (With no icon the name takes its place.)
		local x = v and not v.icon and 0 or 40
		p.name:ClearAllPoints()
		p.name:SetPoint("TOPLEFT", p, "TOPLEFT", P.rx + x, -(p.topH or 0) - 12)
		p.name:SetWidth(math.max(60, (P.rw or 300) - x))
		local buttons = v and v.buttons or {}
		for i, b in ipairs(p.buttons) do
			b.act = buttons[i] or false
			if b.act then b:SetText(b.act.text) b:Show() else b:Hide() end
		end
		p.note:SetText(v and #buttons < 2 and v.note and dim(v.note) or "")
		local rows
		rows, range = window(v and v.rows or {}, "parts", p.parts:Capacity())
		titled(p.parts, v and v.title or "", range)
		p.parts:Fill(rows, v and v.none or "")
		-- (Names the client had not loaded: drawn again when they come.)
		p.unnamed = U.waiting or p.name:GetText() ~= nil and p.name:GetText():find("^#%d") ~= nil
		for _, l in ipairs(lines) do if not p.unnamed and l[1]:find("#%d") then p.unnamed = true end end
		for _, l in ipairs(rows) do if not p.unnamed and tostring(l[1]):find("#%d") then p.unnamed = true end end
	end

	ns.On("GET_ITEM_INFO_RECEIVED", function()
		local p = T.panes and T.panes[o.id]
		if p and p.unnamed then ns.Debounce("names:" .. o.id, 0.3, U.Refresh) end
	end)
	for _, event in ipairs(o.events or {}) do
		ns.On(event, function() if U.IsOpen() then ns.Debounce("page:" .. o.id, 0.5, U.Refresh) end end)
	end
	B.pages[o.id] = U
	return U
end

-- The page in the terminal's tabs, right after another (Terminal.lua
-- T.GROUPS has its place).
function B.Register(U, id, label, after)
	for i, tab in ipairs(T.TABS) do
		if tab.id == after then
			table.insert(T.TABS, i + 1, { id = id, label = label, build = U.Build, fill = U.Fill, layout = U.Layout })
			return
		end
	end
end
