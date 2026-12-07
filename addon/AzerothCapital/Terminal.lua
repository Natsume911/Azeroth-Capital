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

local GOLD = { 0.85, 0.72, 0.4 }
local GREEN, RED, GREY = "|cff3fbf7f", "|cffe0604a", "|cff9d9d9d"
local W, H = 760, 480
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
	local dir, event = nil, nil
	if ns.EventFor then dir, event = ns.EventFor(id) end
	if dir and event then
		item.notes[#item.notes + 1] = (dir > 0 and ns.T("Evento, domanda in salita: ", "Event, demand rising: ") or ns.T("Evento, prezzo in calo: ", "Event, price falling: ")) .. ns.Plain(event.title)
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

-- A titled column of clickable rows: left text, right text, an item to
-- open in the Market tab when clicked.
local function column(parent, title, x, y, width, rows)
	local col = { rows = {} }
	col.title = text(parent, "GameFontNormal", width)
	col.title:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
	col.title:SetText(title)
	col.title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
	for r = 1, rows do
		local b = CreateFrame("Button", nil, parent)
		b:SetSize(width, 18)
		b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y - 18 - (r - 1) * 19)
		b.left = text(b, "GameFontHighlightSmall", width - 110)
		b.left:SetPoint("LEFT", b, "LEFT", 0, 0)
		b.right = text(b, "GameFontHighlightSmall", 108, "RIGHT")
		b.right:SetPoint("RIGHT", b, "RIGHT", 0, 0)
		b:SetScript("OnClick", function(self) if self.item then ns.Safe(T.ShowItem, self.item) end end)
		col.rows[r] = b
	end
	function col:Fill(lines, empty)
		for r, b in ipairs(self.rows) do
			local l = lines[r]
			if l then
				b.left:SetText(l[1] or "")
				b.right:SetText(l[2] or "")
				b.item = l[3]
				b:Show()
			elseif r == 1 and empty then
				b.left:SetText(GREY .. empty .. "|r")
				b.right:SetText("")
				b.item = nil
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

local function fillToday(p)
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
	-- A week of prices as bars.
	p.chart = CreateFrame("Frame", nil, p)
	p.chart:SetSize(340, 110)
	p.chart:SetPoint("TOPLEFT", p, "TOPLEFT", 16, -104)
	p.bars = {}
	for i = 1, BARS do
		local bar = p.chart:CreateTexture(nil, "ARTWORK")
		bar:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.8)
		bar:SetWidth(9)
		bar:SetPoint("BOTTOMLEFT", p.chart, "BOTTOMLEFT", (i - 1) * 12, 0)
		bar:Hide()
		p.bars[i] = bar
	end
	p.range = text(p, "GameFontDisableSmall", 340)
	p.range:SetPoint("TOPLEFT", p.chart, "BOTTOMLEFT", 0, -4)
	p.notes = {}
	for r = 1, 5 do
		local n = text(p, "GameFontHighlightSmall", 350)
		n:SetPoint("TOPLEFT", p, "TOPLEFT", 16, -238 - (r - 1) * 18)
		p.notes[r] = n
	end
	p.trend = text(p, "GameFontHighlightSmall", 340)
	p.trend:SetPoint("TOPLEFT", p, "TOPLEFT", 384, -48)
	p.movers = column(p, ns.T("Si muovono di più (24 h)", "Moving most (24 h)"), 384, -70, 340, 7)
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
	for i, bar in ipairs(p.bars) do
		local h = heights[i]
		if h then bar:SetHeight(math.max(2, 110 * h)) bar:Show() else bar:Hide() end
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

local function buildProduction(p)
	p.crafts = column(p, ns.T("Da creare", "To craft"), 16, -8, 340, 18)
	p.shop = column(p, ns.T("Da comprare", "To buy"), 384, -8, 340, 18)
end

local function fillProduction(p)
	local c = T.Cycle()
	local crafts = {}
	for _, k in ipairs(c.crafts) do
		crafts[#crafts + 1] = { string.format("%d× %s", k.n, k.name), GREEN .. "+" .. money(k.profit) .. "|r" }
	end
	p.crafts:Fill(crafts, ns.T("Niente da creare: il piano è fatto.", "Nothing to craft: the plan is done."))
	local bought = (ns.Queue and ns.Queue.Ledger and ns.Queue.Ledger().bought) or {}
	local shop = {}
	for _, l in ipairs(ns.Lists().shopping or {}) do
		local need = positive(l.n) and l.n - (bought[l.i] or 0) or 0
		local left = string.format("%d× %s", math.max(0, need), ns.Plain(l.name or ""))
		local right = need <= 0 and GREEN .. ns.T("comprato", "bought") .. "|r" or (l.vendor and ns.T("mercante", "merchant") or ("≤ " .. money(l.max)))
		shop[#shop + 1] = { left, right, l.i }
	end
	p.shop:Fill(shop, ns.T("Niente da comprare.", "Nothing to buy."))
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
	p.posts:Fill(posts, ns.T("Niente da mettere all'asta nelle borse.", "Nothing to post in your bags."))
	local notices = {}
	for _, n in ipairs((data() or {}).notices or {}) do
		if n.kind == "undercut" then notices[#notices + 1] = { ns.Plain(n.text or ""), "", n.i } end
	end
	p.notices:Fill(notices, ns.T("Nessuna asta superata.", "No undercut auctions."))
end

local TABS = {
	{ id = "today", label = { "Oggi", "Today" }, build = buildToday, fill = fillToday },
	{ id = "market", label = { "Mercato", "Market" }, build = buildMarket, fill = fillMarket },
	{ id = "production", label = { "Produzione", "Production" }, build = buildProduction, fill = fillProduction },
	{ id = "sell", label = { "Vendi", "Sell" }, build = buildSell, fill = fillSell },
}

-- ------------------------------------------------------------------ window

local function build()
	local f = CreateFrame("Frame", "AzerothCapitalTerminal", UIParent, "BasicFrameTemplateWithInset")
	f:SetSize(W, H)
	f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
	f:SetFrameStrata("HIGH")
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self) self:StartMoving() end)
	f:SetScript("OnDragStop", function(self) self:StopMovingOrSizing() end)
	f:Hide()
	-- Escape closes it, as the game's own windows.
	if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "AzerothCapitalTerminal") end
	local title = text(f, "GameFontHighlight", 300, "CENTER")
	title:SetPoint("TOP", f, "TOP", 0, -6)
	title:SetText("Azeroth Capital")
	f.tabs, T.panes = {}, {}
	for i, tab in ipairs(TABS) do
		local b = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		b:SetSize(120, 24)
		b:SetPoint("TOPLEFT", f, "TOPLEFT", 14 + (i - 1) * 124, -30)
		b:SetText(ns.T(tab.label[1], tab.label[2]))
		b:SetScript("OnClick", function() ns.Safe(T.Select, tab.id) end)
		f.tabs[tab.id] = b
		local pane = CreateFrame("Frame", nil, f)
		pane:SetSize(W - 20, H - 110)
		pane:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -62)
		pane:Hide()
		tab.build(pane)
		T.panes[tab.id] = pane
	end
	f.footer = text(f, "GameFontDisableSmall", W - 30)
	f.footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 12)
	T.frame = f
	return f
end

-- "Data from the app: 3 h ago · eu/normal/alliance · Data by Umbral Market"
function T.Footer()
	local d = data()
	if not d then return ns.T("Nessun dato dall'app: aprila (o il companion su Windows), poi /reload.", "No data from the app: open it (or the Windows companion), then /reload.") end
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
			f.tabs[tab.id]:Disable()
			tab.fill(pane)
		else
			pane:Hide()
			f.tabs[tab.id]:Enable()
		end
	end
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

for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_MONEY", "AUCTION_HOUSE_CLOSED", "TRADE_SKILL_ITEM_CRAFTED_RESULT" }) do
	ns.On(event, function() if ns.Debounce then ns.Debounce("terminal", 0.5, T.Refresh) else T.Refresh() end end)
end
