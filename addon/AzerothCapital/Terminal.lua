-- Azeroth Capital — the terminal: one window in the game with what the app
-- worked out, so nothing needs the desktop while playing.
--   Today: the cycle (buy, craft, sell) with the expected profit, the best
--          bargains, what to do with your stock, the next event;
--   Market: any item (search by name or ID): prices, sales a day, a week of
--          prices as a chart, and what your plan says about it; the market's
--          move today and its most traded items;
--   Production: the planned crafts and the shopping list, with what is done;
--   Sell: what your bags can post and at what price, undercut auctions.
-- It only shows: every action stays one click or key press of yours.

local _, ns = ...
local T = { tab = "today" }
ns.Terminal = T

-- The app's look: warm near-black surfaces, gold accents.
local GOLD = { 0.85, 0.72, 0.4 }
local CANVAS = { 0.055, 0.047, 0.039, 0.96 }
local SURFACE = { 0.09, 0.078, 0.063, 0.92 }
local EDGE = { 0.85, 0.72, 0.4, 0.45 }
local HAIRLINE = { 0.85, 0.72, 0.4, 0.18 }
local WHITE8 = "Interface\\Buttons\\WHITE8X8"
-- Frames with a backdrop, where the client has the template (it always
-- does on the current engine; a plain frame with a texture otherwise).
local BACKDROP = BackdropTemplateMixin and "BackdropTemplate" or nil
local GREEN, RED, GREY = "|cff3fbf7f", "|cffe0604a", "|cff9d9d9d"
local W, H = 780, 500
local ROWS = 12

local function positive(v)
	return type(v) == "number" and v == v and v > 0 and v < 1e15
end

local function money(v)
	if type(v) ~= "number" then return "—" end
	if v < 0 then return "-" .. ns.Money(-v) end
	return ns.Money(v)
end

local function pct(v)
	if type(v) ~= "number" or v ~= v then return "" end
	local s = string.format("%+.1f%%", v)
	return (v >= 0 and GREEN or RED) .. s .. "|r"
end

local function data() return ns.AppData() end
local function term() local d = data() return d and type(d.terminal) == "table" and d.terminal or {} end

-- ------------------------------------------------------------------ names

-- Item names the app sent with its lists, for search and display.
local function knownNames()
	local names = {}
	local function add(list)
		for _, l in ipairs(type(list) == "table" and list or {}) do
			if type(l) == "table" and l.i and type(l.name) == "string" then names[l.i] = ns.Plain(l.name) end
		end
	end
	local d, lists, t = data(), ns.Lists(), term()
	add(lists.shopping) add(lists.posts) add(d and d.deals) add(t.movers) add(t.best) add(t.stock)
	-- What the bags hold and what the known recipes make and use: the
	-- search finds them without the app too.
	local function known(id)
		if id and not names[id] then
			local n = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
			if not n and C_Item and C_Item.GetItemInfo then n = C_Item.GetItemInfo(id) end
			if type(n) == "string" then names[id] = ns.Plain(n) end
		end
	end
	if C_Container then
		for bag = 0, 5 do
			for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
				local info = C_Container.GetContainerItemInfo(bag, slot)
				known(info and info.itemID)
			end
		end
	end
	for _, sch in pairs(ns.db and ns.db.schematics or {}) do
		if type(sch) == "table" then
			known(sch.out)
			for _, r in ipairs(type(sch.r) == "table" and sch.r or {}) do known(r[1]) end
		end
	end
	return names
end

function T.Name(id, names)
	local n = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
	if not n and C_Item and C_Item.GetItemInfo then n = C_Item.GetItemInfo(id) end
	return n or (names or knownNames())[id] or ("#" .. tostring(id))
end

-- The item a search means: an ID, a name the app sent (whole word first,
-- then part of one), or a name the client knows.
function T.Find(text)
	if type(text) ~= "string" then return nil end
	text = text:gsub("^%s+", ""):gsub("%s+$", "")
	if text == "" then return nil end
	local id = tonumber(text) or tonumber(text:match("item:(%d+)"))
	if id then return id end
	local wanted = text:lower()
	local part
	for i, name in pairs(knownNames()) do
		local low = name:lower()
		if low == wanted then return i end
		if not part and low:find(wanted, 1, true) then part = i end
	end
	if part then return part end
	if C_Item and C_Item.GetItemInfo then
		local _, link = C_Item.GetItemInfo(text)
		local found = link and tonumber(link:match("item:(%d+)"))
		if found then return found end
	end
	return nil
end

-- ------------------------------------------------------------------- data

-- The cycle as the app planned it, with what is already done this session.
function T.Cycle()
	local lists = ns.Lists()
	local bought = (ns.Queue and ns.Queue.Ledger and ns.Queue.Ledger().bought) or {}
	local c = { buy = 0, cost = 0, merchant = 0, crafts = {}, posts = 0 }
	for _, l in ipairs(lists.shopping or {}) do
		local need = positive(l.n) and l.n - (bought[l.i] or 0) or 0
		if need > 0 then
			if l.vendor then c.merchant = c.merchant + 1
			elseif positive(l.max) then c.buy, c.cost = c.buy + 1, c.cost + need * l.max end
		end
	end
	for _, line in ipairs(lists.crafts or {}) do
		local left = math.max(0, (tonumber(line.n) or 0) - (ns.CraftQueue and ns.CraftQueue.Done(line.spell) or 0))
		if left > 0 then
			c.crafts[#c.crafts + 1] = { name = ns.Plain(line.name or ""), n = left, profit = tonumber(line.profit) or 0,
				ready = ns.CraftQueue and ns.CraftQueue.Craftable(line.spell) or 0 }
		end
	end
	table.sort(c.crafts, function(a, b) return a.profit > b.profit end)
	for _, l in ipairs(lists.posts or {}) do
		local n = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(l.i, false)) or 0
		if n > 0 then c.posts = c.posts + 1 end
	end
	local plan = type(lists.plan) == "table" and lists.plan or {}
	c.profit, c.cash = tonumber(plan.profit), tonumber(plan.cash)
	return c
end

-- What the bags hold that can be sold, from the addon's own prices: at the
-- auction house when that nets more than a merchant pays, else to a
-- merchant. The most valuable first. Only items with a price here.
function T.LocalStock(limit)
	local G = ns.Guard
	if not (C_Container and G) then return {} end
	local count, order = {}, {}
	for bag = 0, 5 do
		for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID and not info.isBound and ns.VariantFromLink(info.hyperlink) == "" then
				if not count[info.itemID] then order[#order + 1] = info.itemID end
				count[info.itemID] = (count[info.itemID] or 0) + (info.stackCount or 1)
			end
		end
	end
	local cut, out = G.Cut(), {}
	for _, id in ipairs(order) do
		local ask = G.Ask(id)
		local net = ask and math.floor(ask * (1 - cut))
		if net then
			local vendor = G.VendorPrice(id)
			local toVendor = vendor ~= nil and vendor >= net
			out[#out + 1] = { i = id, n = count[id], action = toVendor and "vendor" or "sell", unit = toVendor and vendor or ask,
				value = (toVendor and vendor or net) * count[id], name = T.Name(id) }
		end
	end
	table.sort(out, function(a, b) return a.value > b.value end)
	while limit and #out > limit do table.remove(out) end
	return out
end

-- The recipes this character knows that pay at today's prices, the best
-- first (see Crafting.lua for the sum).
function T.Recipes(limit)
	local out = {}
	for _, v in ipairs((ns.CraftQueue and ns.CraftQueue.Recipes and ns.CraftQueue.Recipes()) or {}) do
		if v.profit and v.profit > 0 and (not limit or #out < limit) then out[#out + 1] = v end
	end
	return out
end

local function recipeLines(limit)
	local lines = {}
	for _, v in ipairs(T.Recipes(limit)) do
		lines[#lines + 1] = { v.name, GREEN .. "+" .. money(v.profit) .. "|r" .. (v.craftable > 0 and string.format(" · %d", v.craftable) or ""), v.out }
	end
	return lines
end

local function stockLines(limit, only)
	local lines = {}
	for _, l in ipairs(T.LocalStock()) do
		if (not only or l.action == only) and #lines < limit then
			lines[#lines + 1] = { string.format("%d× %s", l.n, l.name), (l.action == "vendor" and ns.T("al mercante", "to a merchant") or ns.T("all'asta", "at auction")) .. " · " .. money(l.unit), l.i }
		end
	end
	return lines
end

-- What the terminal knows of one item.
function T.Item(id)
	local d = data()
	local min, market, sold = ns.GetPrice(id)
	local item = { id = id, name = T.Name(id), min = min, market = market, sold = sold, notes = {} }
	local week = term().history and term().history[id]
	if type(week) == "table" and #week >= 2 then
		item.week = week
		local first, last = tonumber(week[1]), tonumber(week[#week])
		if first and last and first > 0 then item.change7 = (last - first) / first * 100 end
	end
	for _, m in ipairs(term().movers or {}) do
		if m.i == id then item.change24 = tonumber(m.pct) end
	end
	local lists = ns.Lists()
	for _, l in ipairs(lists.shopping or {}) do
		if l.i == id then item.notes[#item.notes + 1] = string.format(ns.T("Nel piano: compra %d, al massimo %s l'uno.", "In the plan: buy %d, at most %s each."), l.n or 0, money(l.max)) end
	end
	for _, l in ipairs(lists.posts or {}) do
		if l.i == id then item.notes[#item.notes + 1] = string.format(ns.T("Da vendere: %d a %s, mai sotto %s.", "To sell: %d at %s, never below %s."), l.n or 0, money(l.normal), money(l.min)) end
	end
	for _, l in ipairs(d and d.deals or {}) do
		if l.i == id then item.notes[#item.notes + 1] = string.format(ns.T("Occasione: compra fino a %s, rivendi a %s.", "Bargain: buy up to %s, resell at %s."), money(l.max), money(l.sell)) end
	end
	for _, l in ipairs(term().stock or {}) do
		if l.i == id and type(l.text) == "string" then item.notes[#item.notes + 1] = ns.T("Le tue scorte: ", "Your stock: ") .. ns.Plain(l.text) end
	end
	-- An item that teaches a recipe: whether it is worth buying.
	local advice = ns.RecipeItems and ns.RecipeItems.Advice(id)
	if advice then
		item.notes[#item.notes + 1] = string.format(ns.T("Insegna %s. %s", "Teaches %s. %s"), advice.teaches, advice.verdict)
	end
	local dir, event = nil, nil
	if ns.EventFor then dir, event = ns.EventFor(id) end
	if dir and event then
		item.notes[#item.notes + 1] = (dir > 0 and ns.T("Evento, domanda in salita: ", "Event, demand rising: ") or ns.T("Evento, prezzo in calo: ", "Event, price falling: ")) .. ns.Plain(event.title)
	end
	-- What is on sale, cheapest first, from the last scan of this house.
	local scan = ns.Scan and ns.Scan.Last()
	local p = scan and scan.items[id]
	if type(p) == "table" and type(p[5]) == "table" and scan.market == ns.Scan.Market() then
		local levels = {}
		for i = 1, math.min(#p[5] - 1, 7), 2 do levels[#levels + 1] = string.format("%d %s %s", p[5][i + 1], ns.T("a", "at"), money(p[5][i])) end
		if #levels > 0 then
			item.notes[#item.notes + 1] = string.format(ns.T("In vendita (%s): %s. In tutto %d.", "On sale (%s): %s. %d in all."), ns.Scan.AgeText() or "", table.concat(levels, " · "), tonumber(p[2]) or 0)
		end
	end
	return item
end

-- Bar heights (0..1) for a series: the lowest value at a small floor, the
-- highest at the top, so even a quiet week shows its shape.
function T.Bars(values)
	local lo, hi
	for _, v in ipairs(values or {}) do
		v = tonumber(v)
		if v then lo, hi = math.min(lo or v, v), math.max(hi or v, v) end
	end
	local out = {}
	if not lo then return out end
	for i, v in ipairs(values) do
		v = tonumber(v) or lo
		out[i] = hi > lo and (0.12 + 0.88 * (v - lo) / (hi - lo)) or 0.6
	end
	return out, lo, hi
end

-- ---------------------------------------------------------------- widgets

local function text(parent, template, width, justify)
	local fs = parent:CreateFontString(nil, "OVERLAY", template or "GameFontHighlightSmall")
	if width then fs:SetWidth(width) end
	fs:SetJustifyH(justify or "LEFT")
	if fs.SetWordWrap then fs:SetWordWrap(false) end
	return fs
end

-- A flat surface with a thin border, in the app's colours.
local function surface(f, bg, border)
	if f.SetBackdrop then
		f:SetBackdrop({ bgFile = WHITE8, edgeFile = WHITE8, edgeSize = 1 })
		f:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
		f:SetBackdropBorderColor(border[1], border[2], border[3], border[4])
	else
		local t = f:CreateTexture(nil, "BACKGROUND")
		t:SetAllPoints(f)
		t:SetColorTexture(bg[1], bg[2], bg[3], bg[4])
	end
end

local function hairline(parent, x, y, width)
	local t = parent:CreateTexture(nil, "ARTWORK")
	t:SetColorTexture(HAIRLINE[1], HAIRLINE[2], HAIRLINE[3], HAIRLINE[4])
	t:SetSize(width, 1)
	t:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
	return t
end

-- An item's icon, when the client knows it.
local function iconOf(id)
	if not id then return nil end
	if C_Item and C_Item.GetItemIconByID then return C_Item.GetItemIconByID(id) end
	if GetItemIcon then return GetItemIcon(id) end
	return nil
end

-- A section of clickable rows: a gold title over a hairline, then rows with
-- the item's icon, a left and a right text; hovering shows the game's own
-- tooltip (with this addon's prices), clicking opens the item in Market.
local function column(parent, title, x, y, width, rows)
	local col = { rows = {} }
	col.title = text(parent, "GameFontNormalSmall", width)
	col.title:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
	col.title:SetText(string.upper(title))
	col.title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
	hairline(parent, x, y - 14, width)
	for r = 1, rows do
		local b = CreateFrame("Button", nil, parent)
		b:SetSize(width, 19)
		b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y - 20 - (r - 1) * 20)
		local hl = b:CreateTexture(nil, "HIGHLIGHT")
		hl:SetAllPoints(b)
		hl:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.08)
		b.icon = b:CreateTexture(nil, "ARTWORK")
		b.icon:SetSize(16, 16)
		b.icon:SetPoint("LEFT", b, "LEFT", 2, 0)
		b.left = text(b, "GameFontHighlightSmall", width - 132)
		b.left:SetPoint("LEFT", b, "LEFT", 22, 0)
		b.right = text(b, "GameFontHighlightSmall", 108, "RIGHT")
		b.right:SetPoint("RIGHT", b, "RIGHT", -2, 0)
		b:SetScript("OnClick", function(self) if self.item then ns.Safe(T.ShowItem, self.item) end end)
		b:SetScript("OnEnter", function(self)
			if self.item and GameTooltip and GameTooltip.SetItemByID then
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:SetItemByID(self.item)
				GameTooltip:Show()
			end
		end)
		b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		col.rows[r] = b
	end
	function col:SetTitle(t) self.title:SetText(string.upper(t)) end
	function col:Fill(lines, empty)
		for r, b in ipairs(self.rows) do
			local l = lines[r]
			if l then
				b.left:SetText(l[1] or "")
				b.right:SetText(l[2] or "")
				b.item = l[3]
				local icon = iconOf(l[3])
				if icon then b.icon:SetTexture(icon) b.icon:Show() else b.icon:Hide() end
				b:Show()
			elseif r == 1 and empty then
				b.left:SetText(GREY .. empty .. "|r")
				b.right:SetText("")
				b.item = nil
				b.icon:Hide()
				b:Show()
			else
				b:Hide()
			end
		end
	end
	return col
end

-- -------------------------------------------------------------------- tabs

local function buildToday(p)
	p.cycle = column(p, ns.T("Il tuo giro", "Your cycle"), 16, -8, 340, ROWS)
	p.deals = column(p, ns.T("Occasioni di oggi", "Today's bargains"), 384, -8, 340, 5)
	p.stock = column(p, ns.T("Le tue scorte", "Your stock"), 384, -138, 340, 6)
	p.event = text(p, "GameFontHighlightSmall", 340)
	p.event:SetPoint("TOPLEFT", p, "TOPLEFT", 384, -290)
	if p.event.SetWordWrap then p.event:SetWordWrap(true) end
end

-- Without the app the addon still knows prices (its scan), the recipes
-- and the bags: Today says what to do with them, and what the app adds.
local function fillTodayAlone(p)
	local scan = ns.Scan and ns.Scan.AgeText()
	local recipes = (ns.CraftQueue and ns.CraftQueue.Recipes and #ns.CraftQueue.Recipes()) or 0
	local todo = GREY .. ns.T("da fare", "to do") .. "|r"
	local lines = {
		{ "1. " .. ns.T("Apri la casa d'aste: leggo i prezzi", "Open the auction house: I read the prices"), scan and (GREEN .. scan .. "|r") or todo },
		{ "2. " .. ns.T("Apri una professione: profitto per ricetta", "Open a profession: profit per recipe"), recipes > 0 and (GREEN .. string.format(ns.T("%d ricette", "%d recipes"), recipes) .. "|r") or todo },
		{ "3. " .. ns.T("Vendi: ti avviso se il prezzo è un'esca", "Sell: I warn you if the price is bait"), (ns.Guard and ns.Guard.Enabled()) and (GREEN .. ns.T("attiva", "on") .. "|r") or GREY .. ns.T("spenta", "off") .. "|r" },
	}
	local gold = ns.Session and ns.Session.SessionGold and ns.Session.SessionGold()
	if gold then lines[#lines + 1] = { ns.T("Oro in questa sessione", "Gold this session"), gold } end
	lines[#lines + 1] = { GREY .. ns.T("Con l'app gratuita: piano, occasioni, previsioni", "With the free app: plan, bargains, forecasts") .. "|r", "" }
	p.cycle:SetTitle(ns.T("Per cominciare", "To start"))
	p.cycle:Fill(lines)
	p.deals:SetTitle(ns.T("Da creare con profitto", "Worth crafting"))
	p.deals:Fill(recipeLines(5), scan and ns.T("Apri una professione per vedere le ricette.", "Open a profession to see the recipes.") or ns.T("Servono i prezzi: apri la casa d'aste.", "Prices needed: open the auction house."))
	p.stock:SetTitle(ns.T("Da vendere dalle borse", "To sell from your bags"))
	p.stock:Fill(stockLines(6), scan and ns.T("Niente di valore nelle borse.", "Nothing of value in your bags.") or ns.T("Servono i prezzi: apri la casa d'aste.", "Prices needed: open the auction house."))
	p.event:SetText("")
end

local function fillToday(p)
	if not data() then return fillTodayAlone(p) end
	p.cycle:SetTitle(ns.T("Il tuo giro", "Your cycle"))
	p.deals:SetTitle(ns.T("Occasioni di oggi", "Today's bargains"))
	p.stock:SetTitle(ns.T("Le tue scorte", "Your stock"))
	local c = T.Cycle()
	local lines = {}
	if c.profit then lines[#lines + 1] = { ns.T("Guadagno atteso del piano", "The plan's expected profit"), GREEN .. money(c.profit) .. "|r" } end
	if c.cash then lines[#lines + 1] = { ns.T("Oro da spendere", "Gold to spend"), money(c.cash) } end
	local gold = ns.Session and ns.Session.SessionGold and ns.Session.SessionGold()
	if gold then lines[#lines + 1] = { ns.T("Oro in questa sessione", "Gold this session"), gold } end
	lines[#lines + 1] = { "1. " .. string.format(ns.T("Compra %d materiali all'asta", "Buy %d materials at auction"), c.buy), c.buy > 0 and ("≤ " .. money(c.cost)) or GREEN .. ns.T("fatto", "done") .. "|r" }
	if c.merchant > 0 then lines[#lines + 1] = { "   " .. string.format(ns.T("%d dal mercante", "%d from a merchant"), c.merchant), "" } end
	lines[#lines + 1] = { "2. " .. string.format(ns.T("Crea: %d ricette", "Craft: %d recipes"), #c.crafts), #c.crafts == 0 and GREEN .. ns.T("fatto", "done") .. "|r" or "" }
	for i = 1, math.min(4, #c.crafts) do
		local k = c.crafts[i]
		lines[#lines + 1] = { string.format("   %d× %s", k.n, k.name), k.ready > 0 and string.format(ns.T("%d pronti", "%d ready"), k.ready) or GREY .. ns.T("mancano reagenti", "reagents missing") .. "|r" }
	end
	lines[#lines + 1] = { "3. " .. string.format(ns.T("Vendi: %d oggetti nelle borse", "Sell: %d items in your bags"), c.posts), "" }
	p.cycle:Fill(lines)

	local deals = {}
	for _, l in ipairs((data() or {}).deals or {}) do
		if #deals >= 5 then break end
		deals[#deals + 1] = { string.format("%d× %s", l.n or 0, ns.Plain(l.name or "")), "≤ " .. money(l.max), l.i }
	end
	p.deals:Fill(deals, ns.T("Nessuna occasione sicura adesso.", "No safe bargain right now."))

	local stock = {}
	local words = { craft = ns.T("crea", "craft"), sell = ns.T("vendi", "sell"), vendor = ns.T("al mercante", "to vendor") }
	for _, l in ipairs(term().stock or {}) do
		if #stock >= 6 then break end
		stock[#stock + 1] = { string.format("%d× %s", l.n or 0, ns.Plain(l.name or "")), (words[l.action] or "") .. " · " .. money(l.value), l.i }
	end
	p.stock:Fill(stock, ns.T("Niente da fare con le tue scorte.", "Nothing to do with your stock."))

	local soon = ns.NextEvent and ns.NextEvent()
	p.event:SetText(soon and (ns.T("Prossimo evento: ", "Next event: ") .. soon) or "")
end

local BARS = 28
local function buildMarket(p)
	p.search = CreateFrame("EditBox", "AzerothCapitalTerminalSearch", p, "InputBoxTemplate")
	p.search:SetSize(240, 22)
	p.search:SetPoint("TOPLEFT", p, "TOPLEFT", 22, -6)
	p.search:SetAutoFocus(false)
	p.search:SetScript("OnEnterPressed", function(self)
		local id = T.Find(self:GetText())
		if self.ClearFocus then self:ClearFocus() end
		if id then ns.Safe(T.ShowItem, id) else T.panes.market.name:SetText(GREY .. ns.T("Oggetto non trovato: scrivi il nome esatto o l'ID.", "Item not found: type its exact name or ID.") .. "|r") end
	end)
	p.search:SetScript("OnEscapePressed", function(self) if self.ClearFocus then self:ClearFocus() end end)
	p.hint = text(p, "GameFontDisableSmall", 130)
	p.hint:SetPoint("LEFT", p.search, "RIGHT", 10, 0)
	p.hint:SetText(ns.T("nome o ID, poi Invio", "name or ID, then Enter"))
	-- The full scan of the house, from here too.
	p.scan = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
	p.scan:SetSize(150, 22)
	p.scan:SetPoint("TOPRIGHT", p, "TOPRIGHT", -16, -6)
	p.scan:SetText(ns.T("Scansiona l'asta", "Scan the auction house"))
	p.scan:SetScript("OnClick", function()
		ns.Safe(ns.Scan.Start)
		T.Refresh()
	end)
	p.scanStatus = text(p, "GameFontDisableSmall", 340, "RIGHT")
	p.scanStatus:SetPoint("TOPRIGHT", p, "TOPRIGHT", -16, -30)

	p.name = text(p, "GameFontNormalLarge", 360)
	p.name:SetPoint("TOPLEFT", p, "TOPLEFT", 16, -40)
	p.prices = text(p, "GameFontHighlightSmall", 360)
	p.prices:SetPoint("TOPLEFT", p, "TOPLEFT", 16, -64)
	p.change = text(p, "GameFontHighlightSmall", 360)
	p.change:SetPoint("TOPLEFT", p, "TOPLEFT", 16, -82)
	-- A week of prices: a gold line over faint columns, on a dark card.
	p.chart = CreateFrame("Frame", nil, p, BACKDROP)
	p.chart:SetSize(346, 116)
	p.chart:SetPoint("TOPLEFT", p, "TOPLEFT", 14, -102)
	surface(p.chart, SURFACE, HAIRLINE)
	p.bars, p.lines = {}, {}
	for i = 1, BARS do
		local bar = p.chart:CreateTexture(nil, "BORDER")
		bar:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.14)
		bar:SetWidth(10)
		bar:SetPoint("BOTTOMLEFT", p.chart, "BOTTOMLEFT", 4 + (i - 1) * 12, 4)
		bar:Hide()
		p.bars[i] = bar
		-- The line between this point and the next, where the client can
		-- draw lines.
		local line = i < BARS and p.chart.CreateLine and p.chart:CreateLine(nil, "ARTWORK")
		if line then
			line:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 1)
			if line.SetThickness then line:SetThickness(2) end
			line:Hide()
			p.lines[i] = line
		end
	end
	p.range = text(p, "GameFontDisableSmall", 340)
	p.range:SetPoint("TOPLEFT", p.chart, "BOTTOMLEFT", 2, -4)
	p.notes = {}
	for r = 1, 5 do
		local n = text(p, "GameFontHighlightSmall", 350)
		n:SetPoint("TOPLEFT", p, "TOPLEFT", 16, -238 - (r - 1) * 18)
		p.notes[r] = n
	end
	p.trend = text(p, "GameFontHighlightSmall", 340)
	p.trend:SetPoint("TOPLEFT", p, "TOPLEFT", 384, -48)
	p.movers = column(p, ns.T("Si muovono di più (24 h)", "Moving most (24 h)"), 384, -70, 340, 6)
	p.best = column(p, ns.T("Più scambiati (oro al giorno)", "Most traded (gold a day)"), 384, -222, 340, 7)
end

function T.FillItem(p, id)
	local item = T.Item(id)
	p.name:SetText(item.name)
	p.prices:SetText(string.format(ns.T("Minimo %s · Mercato %s · Venduti al giorno %s", "Lowest %s · Market %s · Sold a day %s"),
		money(item.min), money(item.market), item.sold and string.format("%.1f", item.sold) or "—"))
	local parts = {}
	if item.change24 then parts[#parts + 1] = "24 h " .. pct(item.change24) end
	if item.change7 then parts[#parts + 1] = ns.T("7 giorni ", "7 days ") .. pct(item.change7) end
	p.change:SetText(#parts > 0 and table.concat(parts, "   ") or GREY .. ns.T("Nessuno storico per questo oggetto nei dati dell'app.", "No history for this item in the app's data.") .. "|r")
	local heights, lo, hi = T.Bars(item.week)
	local top = 104
	for i, bar in ipairs(p.bars) do
		local h = heights[i]
		if h then bar:SetHeight(math.max(2, top * h)) bar:Show() else bar:Hide() end
		local line, nextH = p.lines[i], heights[i + 1]
		if line then
			if h and nextH then
				line:SetStartPoint("BOTTOMLEFT", p.chart, 9 + (i - 1) * 12, 4 + top * h)
				line:SetEndPoint("BOTTOMLEFT", p.chart, 9 + i * 12, 4 + top * nextH)
				line:Show()
			else
				line:Hide()
			end
		end
	end
	p.range:SetText(lo and string.format(ns.T("Ultimi 7 giorni: da %s a %s", "Last 7 days: from %s to %s"), money(lo), money(hi)) or "")
	for r, n in ipairs(p.notes) do n:SetText(item.notes[r] or "") end
end

local function fillMarket(p)
	local t = term()
	local scan = ns.Scan
	if scan.atAuctionHouse and not scan.running and scan.Wait() == 0 then p.scan:Enable() else p.scan:Disable() end
	p.scanStatus:SetText(scan.status or (scan.AgeText() and (ns.T("Ultima: ", "Last: ") .. scan.AgeText())) or ns.T("All'asta: prezzi di questo momento.", "At the auction house: prices of this moment."))
	if t.trend then
		p.trend:SetText(string.format(ns.T("Mercato oggi %s · in salita %d · in calo %d · stabili %d", "Market today %s · rising %d · falling %d · flat %d"),
			pct(tonumber(t.trend.index)), tonumber(t.trend.up) or 0, tonumber(t.trend.down) or 0, tonumber(t.trend.flat) or 0))
	else
		p.trend:SetText(GREY .. ns.T("Andamento del mercato: dall'app al prossimo /reload.", "Market trend: from the app at the next /reload.") .. "|r")
	end
	local movers = {}
	for _, m in ipairs(t.movers or {}) do movers[#movers + 1] = { ns.Plain(m.name or ""), pct(tonumber(m.pct)), m.i } end
	p.movers:Fill(movers, ns.T("Nessun dato.", "No data."))
	local best = {}
	for _, b in ipairs(t.best or {}) do best[#best + 1] = { ns.Plain(b.name or ""), money(b.day), b.i } end
	p.best:Fill(best, ns.T("Nessun dato.", "No data."))
	if T.item then T.FillItem(p, T.item) else
		p.name:SetText(ns.T("Cerca un oggetto", "Search an item"))
		p.prices:SetText(GREY .. ns.T("Oppure clicca un oggetto a destra o in un'altra scheda.", "Or click an item on the right or in another tab.") .. "|r")
		p.change:SetText("")
		for _, bar in ipairs(p.bars) do bar:Hide() end
		p.range:SetText("")
		for _, n in ipairs(p.notes) do n:SetText("") end
	end
end

local PROFESSION_BUTTONS = 4
local function buildProduction(p)
	p.crafts = column(p, ns.T("Da creare", "To craft"), 16, -8, 340, 15)
	p.shop = column(p, ns.T("Da comprare", "To buy"), 384, -8, 340, 15)
	-- One button per profession of the plan: it opens its window (a secure
	-- button that casts the profession, as clicking it in the spellbook).
	p.open = {}
	for i = 1, PROFESSION_BUTTONS do
		local b = CreateFrame("Button", nil, p, "SecureActionButtonTemplate,UIPanelButtonTemplate")
		b:SetSize(176, 24)
		b:SetPoint("TOPLEFT", p, "TOPLEFT", 16 + (i - 1) * 182, -348)
		b:RegisterForClicks("AnyUp", "AnyDown")
		b:SetAttribute("type", "spell")
		b:Hide()
		p.open[i] = b
	end
end

-- The professions of the planned crafts still to make, most crafts first.
function T.Professions()
	local count, order = {}, {}
	for _, line in ipairs(ns.Lists().crafts or {}) do
		local left = (tonumber(line.n) or 0) - (ns.CraftQueue and ns.CraftQueue.Done(line.spell) or 0)
		local sch = ns.db and ns.db.schematics and ns.db.schematics[line.spell]
		local prof = sch and type(sch.prof) == "string" and sch.prof
		if prof and left > 0 then
			if not count[prof] then order[#order + 1] = prof end
			count[prof] = (count[prof] or 0) + left
		end
	end
	if #order == 0 and not data() then
		-- No plan: the professions of the recipes this character knows.
		local c = ns.Char()
		for spell in pairs(c and c.recipes or {}) do
			local sch = ns.db.schematics and ns.db.schematics[spell]
			local prof = sch and type(sch.prof) == "string" and sch.prof
			if prof then
				if not count[prof] then order[#order + 1] = prof end
				count[prof] = (count[prof] or 0) + 1
			end
		end
	end
	table.sort(order, function(a, b) if count[a] ~= count[b] then return count[a] > count[b] end return a < b end)
	local out = {}
	for _, prof in ipairs(order) do out[#out + 1] = { name = prof, crafts = count[prof] } end
	return out
end

local function fillProduction(p)
	local c = T.Cycle()
	local crafts = {}
	for _, k in ipairs(c.crafts) do
		crafts[#crafts + 1] = { string.format("%d× %s", k.n, k.name), GREEN .. "+" .. money(k.profit) .. "|r" }
	end
	if data() then
		p.crafts:SetTitle(ns.T("Da creare", "To craft"))
		p.crafts:Fill(crafts, ns.T("Niente da creare: il piano è fatto.", "Nothing to craft: the plan is done."))
	else
		-- No plan without the app: the recipes that pay, per craft.
		p.crafts:SetTitle(ns.T("Ricette che rendono (per craft · pronti)", "Recipes that pay (per craft · ready)"))
		p.crafts:Fill(recipeLines(15), ns.T("Apri una professione, e la casa d'aste per i prezzi.", "Open a profession, and the auction house for prices."))
	end
	local bought = (ns.Queue and ns.Queue.Ledger and ns.Queue.Ledger().bought) or {}
	local shop = {}
	for _, l in ipairs(ns.Lists().shopping or {}) do
		local need = positive(l.n) and l.n - (bought[l.i] or 0) or 0
		local left = string.format("%d× %s", math.max(0, need), ns.Plain(l.name or ""))
		local right = need <= 0 and GREEN .. ns.T("comprato", "bought") .. "|r" or (l.vendor and ns.T("mercante", "merchant") or ("≤ " .. money(l.max)))
		shop[#shop + 1] = { left, right, l.i }
	end
	p.shop:Fill(shop, data() and ns.T("Niente da comprare.", "Nothing to buy.") or ns.T("La lista della spesa nasce dal piano dell'app.", "The shopping list comes from the app's plan."))
	-- Secure buttons change only out of combat.
	if not (InCombatLockdown and InCombatLockdown()) then
		local profs = T.Professions()
		for i, b in ipairs(p.open) do
			local prof = profs[i]
			if prof then
				b:SetAttribute("spell", prof.name)
				b:SetText(string.format(ns.T("Apri %s (%d)", "Open %s (%d)"), prof.name, prof.crafts))
				b:Show()
			else
				b:Hide()
			end
		end
	end
end

local function buildSell(p)
	p.posts = column(p, ns.T("Da mettere all'asta", "To post"), 16, -8, 340, 18)
	p.notices = column(p, ns.T("Aste superate", "Undercut auctions"), 384, -8, 340, 18)
end

local function fillSell(p)
	local posts = {}
	for _, l in ipairs(ns.Lists().posts or {}) do
		local n = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(l.i, false)) or 0
		if n > 0 then
			posts[#posts + 1] = { string.format("%d× %s", math.min(n, l.n or n), ns.Plain(l.name or "")), money(l.normal) .. GREY .. " ≥ " .. money(l.min) .. "|r", l.i }
		end
	end
	if data() then
		p.posts:SetTitle(ns.T("Da mettere all'asta", "To post"))
		p.posts:Fill(posts, ns.T("Niente da mettere all'asta nelle borse.", "Nothing to post in your bags."))
	else
		p.posts:SetTitle(ns.T("Dalle borse: dove rende di più", "From your bags: where it pays more"))
		p.posts:Fill(stockLines(18), ns.T("Servono i prezzi: apri la casa d'aste.", "Prices needed: open the auction house."))
	end
	local notices = {}
	for _, n in ipairs((data() or {}).notices or {}) do
		if n.kind == "sold" then table.insert(notices, 1, { GREEN .. ns.Plain(n.text or "") .. "|r", "", n.i }) end
		if n.kind == "undercut" then notices[#notices + 1] = { ns.Plain(n.text or ""), "", n.i } end
	end
	p.notices:Fill(notices, data() and ns.T("Nessuna asta superata.", "No undercut auctions.") or ns.T("All'asta: la scheda Superate del pannello le controlla.", "At the auction house: the panel's Undercut tab checks them."))
end

local TABS = {
	{ id = "today", label = { "Oggi", "Today" }, build = buildToday, fill = fillToday },
	{ id = "market", label = { "Mercato", "Market" }, build = buildMarket, fill = fillMarket },
	{ id = "production", label = { "Produzione", "Production" }, build = buildProduction, fill = fillProduction },
	{ id = "sell", label = { "Vendi", "Sell" }, build = buildSell, fill = fillSell },
}

-- ------------------------------------------------------------------ window

-- A tab: its label, gold and underlined when chosen.
local function tabButton(f, label, x)
	local b = CreateFrame("Button", nil, f)
	b:SetSize(118, 26)
	b:SetPoint("TOPLEFT", f, "TOPLEFT", x, -34)
	b.label = text(b, "GameFontNormal", 118, "CENTER")
	b.label:SetPoint("CENTER", b, "CENTER", 0, 1)
	b.label:SetText(label)
	b.underline = b:CreateTexture(nil, "ARTWORK")
	b.underline:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 1)
	b.underline:SetSize(118, 2)
	b.underline:SetPoint("BOTTOM", b, "BOTTOM", 0, 0)
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints(b)
	hl:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.07)
	function b:SetChosen(on)
		if on then
			self.label:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
			self.underline:Show()
		else
			self.label:SetTextColor(0.62, 0.6, 0.56)
			self.underline:Hide()
		end
	end
	return b
end

local function savePosition(f)
	local point, _, relative, x, y = f:GetPoint()
	if point and ns.db then ns.db.settings.terminalPos = { point, relative, x, y } end
end

local function build()
	local f = CreateFrame("Frame", "AzerothCapitalTerminal", UIParent, BACKDROP)
	f:SetSize(W, H)
	local pos = ns.db and ns.db.settings.terminalPos
	if type(pos) == "table" and type(pos[1]) == "string" then
		f:SetPoint(pos[1], UIParent, pos[2] or pos[1], tonumber(pos[3]) or 0, tonumber(pos[4]) or 0)
	else
		f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
	end
	f:SetFrameStrata("HIGH")
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self) self:StartMoving() end)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		ns.Safe(savePosition, self)
	end)
	surface(f, CANVAS, EDGE)
	f:Hide()
	-- Escape closes it, as the game's own windows.
	if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "AzerothCapitalTerminal") end
	-- Header: the name in gold, the market and the close button.
	local title = text(f, "GameFontNormalLarge", 260)
	title:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -10)
	title:SetText("AZEROTH CAPITAL")
	title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
	f.market = text(f, "GameFontDisableSmall", 300, "RIGHT")
	f.market:SetPoint("TOPRIGHT", f, "TOPRIGHT", -36, -14)
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", f, "TOPRIGHT", 2, 2)
	f.tabs, T.panes = {}, {}
	for i, tab in ipairs(TABS) do
		local b = tabButton(f, ns.T(tab.label[1], tab.label[2]), 14 + (i - 1) * 122)
		b:SetScript("OnClick", function() ns.Safe(T.Select, tab.id) end)
		f.tabs[tab.id] = b
		local pane = CreateFrame("Frame", nil, f)
		pane:SetSize(W - 20, H - 112)
		pane:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -70)
		pane:Hide()
		tab.build(pane)
		T.panes[tab.id] = pane
	end
	hairline(f, 12, -61, W - 24)
	hairline(f, 12, -(H - 32), W - 24)
	f.footer = text(f, "GameFontDisableSmall", W - 220)
	f.footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 12)
	-- Sync with the app: save and reload, then load what it prepared.
	f.sync = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.sync:SetSize(180, 22)
	f.sync:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -12, 6)
	f.sync:SetScript("OnClick", function() ns.Safe(ns.Sync) end)
	f.sync:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(ns.T("Sincronizza con l'app", "Sync with the app"), 0.85, 0.72, 0.4)
		GameTooltip:AddLine(ns.T("Il gioco passa i dati all'app solo quando salva. Il primo clic salva e ricarica; dopo pochi secondi l'app ha preparato i dati nuovi e un secondo clic li carica.", "The game hands its data to the app only when it saves. The first click saves and reloads; a few seconds later the app has prepared the new data and a second click loads it."), 1, 1, 1, true)
		GameTooltip:Show()
	end)
	f.sync:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	T.frame = f
	return f
end

-- "Data from the app: 3 h ago · eu/normal/alliance · Data by Umbral Market"
function T.Footer()
	local d = data()
	if not d then
		local scan = ns.Scan and ns.Scan.AgeText()
		if scan then return string.format(ns.T("Senza app: prezzi dalla tua %s. L'app gratuita aggiunge piano, occasioni e previsioni.", "Without the app: prices from your %s. The free app adds the plan, bargains and forecasts."), scan) end
		return ns.T("Nessun dato dall'app né scansione: apri la casa d'aste (la scansione parte da sola), o l'app e poi /reload.", "No data from the app and no scan: open the auction house (the scan starts by itself), or the app and then /reload.")
	end
	local hours = math.max(0, (ns.Now() - (tonumber(d.generated) or ns.Now())) / 3600)
	local age = hours < 1 and ns.T("meno di un'ora fa", "less than an hour ago") or string.format(ns.T("%d h fa", "%d h ago"), math.floor(hours))
	local s = ns.T("Dati dall'app: ", "Data from the app: ") .. age .. " · " .. tostring(d.market or "")
	if type(d.attribution) == "string" and d.attribution ~= "" then s = s .. " · " .. ns.Plain(d.attribution) end
	if hours > 12 then s = RED .. s .. "|r" end
	local scan = ns.Scan and ns.Scan.AgeText()
	if scan then s = s .. " · " .. scan end
	return s
end

function T.Refresh()
	local f = T.frame
	if not (f and f:IsShown()) then return end
	for _, tab in ipairs(TABS) do
		local pane = T.panes[tab.id]
		if tab.id == T.tab then
			pane:Show()
			f.tabs[tab.id]:SetChosen(true)
			tab.fill(pane)
		else
			pane:Hide()
			f.tabs[tab.id]:SetChosen(false)
		end
	end
	local d = data()
	f.sync:SetText(ns.Session and ns.Session.syncReady and ns.T("Carica i dati nuovi", "Load the new data") or ns.T("Sincronizza con l'app", "Sync with the app"))
	f.market:SetText(d and tostring(d.market or "") or "")
	f.footer:SetText(T.Footer())
end

function T.Select(id)
	T.tab = id
	T.Refresh()
end

-- The Market tab on one item.
function T.ShowItem(id)
	T.item = id
	T.Show()
	T.Select("market")
end

function T.Show()
	-- It holds secure buttons (open a profession): it opens out of combat.
	if InCombatLockdown and InCombatLockdown() then
		ns.Print(ns.T("Il terminale si apre fuori dal combattimento.", "The terminal opens out of combat."))
		return
	end
	T.frame = T.frame or build()
	T.frame:Show()
	T.Refresh()
end

function T.Toggle()
	if T.frame and T.frame:IsShown() then T.frame:Hide() return false end
	T.Show()
	return true
end

-- Key binding (Options → Keybindings → AddOns) and /click macros.
BINDING_NAME_AZEROTHCAPITAL_TERMINAL = ns.T("Apri o chiudi il terminale", "Open or close the terminal")
function AzerothCapital_Terminal() ns.Safe(T.Toggle) end

-- Combat begins: the terminal closes (the game lets it, just before the
-- lockdown).
ns.On("PLAYER_REGEN_DISABLED", function() if T.frame and T.frame:IsShown() then T.frame:Hide() end end)

for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_MONEY", "AUCTION_HOUSE_CLOSED", "TRADE_SKILL_ITEM_CRAFTED_RESULT" }) do
	ns.On(event, function() if ns.Debounce then ns.Debounce("terminal", 0.5, T.Refresh) else T.Refresh() end end)
end
