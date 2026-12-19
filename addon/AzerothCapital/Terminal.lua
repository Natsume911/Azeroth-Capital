-- Azeroth Capital — the terminal: one window in the game with what the app
-- and the addon worked out, so nothing needs the desktop while playing.
--   Today: the home, where the minimap button's click leads. At the top the
--          Next line: the one most useful step now, where the player stands
--          (the Next step guide's, Session.lua S.Next), with one button that
--          does it; under it today's figures, the news feed (News.lua) and
--          the opportunities of every source in one list, ranked by the gold
--          an hour of the player's time brings (Home.lua). The first time,
--          before any price, only the welcome's four steps (Welcome.lua).
--          Every row says why on hover and leads to where it is done on a
--          click;
--   Market: any item (search by name or ID): prices, sales a day, a week of
--          prices as a chart, and what your plan says about it; the market's
--          move today and its most traded items;
--   Production: the planned crafts and the shopping list, with what is
--          done, then the stock for the next weekly reset;
--   Sell: what your bags can post and at what price, the app's advice on
--          your stock, undercut auctions and who sells under them (a click:
--          a whisper to them in the chat box, written and sent by you);
--   Vendor flip (VendorUI.lua): once a scan has found one;
--   Services: for an enchanter, the enchanting requests now (the panel's
--          rows, Reply and menu: Services.lua), this week's counts and your
--          services;
--   Commands: every command as a button, under the headings of /ac help
--          all, and what each answers in a window beside them (Results.lua)
--          instead of the chat.
-- Its corner drags its size (remembered); the first time it opens at a
-- size suited to the screen, shrunk to fit where it would not (T.Room,
-- T.FirstSize, T.FitScale). The lists reflow with it.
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
local GOLD_TEXT = "|cffd9b866"
-- The size the tabs were drawn for: a tab with no layout of its own is
-- drawn for its pane (760 × 388) and scaled down in a smaller one.
local W, H = 780, 500
-- The terminal folded to its title bar.
local MINI_W, MINI_H = 440, 34

local function positive(v)
	return type(v) == "number" and v == v and v > 0 and v < 1e15
end

local function money(v)
	if type(v) ~= "number" then return "—" end
	if v < 0 then return "-" .. ns.Money(-v) end
	return ns.Money(v)
end

-- A gain or a cost at a glance: from one gold up the coppers are dropped.
local function short(v)
	if type(v) ~= "number" then return "—" end
	if math.abs(v) >= 10000 then v = (v < 0 and -1 or 1) * math.floor(math.abs(v) / 100) * 100 end
	return money(v)
end

local function pct(v)
	if type(v) ~= "number" or v ~= v then return "" end
	local s = string.format("%+.1f%%", v)
	return (v >= 0 and GREEN or RED) .. s .. "|r"
end

local function data() return ns.AppData() end
local function term() local d = data() return d and type(d.terminal) == "table" and d.terminal or {} end

-- ------------------------------------------------------------- head line

-- Copper to whole gold, halves away from zero: the head figure shows no
-- silver or copper. outcome.rs `whole_gold` (fixtures/parity.lua).
function T.Gold(copper)
	local g = (tonumber(copper) or 0) / 10000
	if g >= 0 then return math.floor(g + 0.5) end
	return -math.floor(-g + 0.5)
end

-- Today's plan as one number: the median and the band (about eight cases
-- in ten); before the app's tables have their cases, or where they failed
-- their test, the mean, said to have no range, never an invented one;
-- "nothing to do" for a plan with no line. today.rs `headline_in`
-- (fixtures/parity.lua). `lang`: "it" or "en" (the addon's language when
-- nil).
function T.Headline(today, lang)
	local it
	if lang then it = lang == "it" else it = ns.Language() == "it" end
	local t = type(today) == "table" and today or {}
	if tonumber(t.lines) == 0 then return it and "Oggi: niente da fare" or "Today: nothing to do" end
	local lo, mid, hi = tonumber(t.p10), tonumber(t.p50), tonumber(t.p90)
	if lo and mid and hi then
		if it then return string.format("Oggi circa %d g (tra %d e %d)", T.Gold(mid), T.Gold(lo), T.Gold(hi)) end
		return string.format("Today: about %dg (%d to %d)", T.Gold(mid), T.Gold(lo), T.Gold(hi))
	end
	local mean = T.Gold(t.mean)
	if it then return string.format("Oggi circa %d g (senza fascia)", mean) end
	return string.format("Today: about %dg (no range)", mean)
end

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
	add(lists.shopping) add(lists.posts) add(d and d.deals) add(lists.deals) add(lists.resales) add(t.movers) add(t.best) add(t.stock)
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
	local c = { buy = 0, cost = 0, merchant = 0, crafts = {}, posts = 0 }
	-- What there is to buy: the plan's complete sets only (Sets.lua).
	local sets = ns.AppData() and ns.Sets and ns.Sets.Compute()
	c.sets = sets
	for _, l in ipairs(sets and ns.Sets.All(sets) or {}) do
		if l.need > 0 then
			if l.vendor then c.merchant = c.merchant + 1
			elseif positive(l.max) then c.buy, c.cost = c.buy + 1, c.cost + (l.cost or l.need * l.max) end
		end
	end
	for _, line in ipairs(lists.crafts or {}) do
		local left = math.max(0, (tonumber(line.n) or 0) - (ns.CraftQueue and ns.CraftQueue.Done(line.spell) or 0))
		if left > 0 then
			c.crafts[#c.crafts + 1] = { name = ns.Plain(line.name or ""), n = left, profit = tonumber(line.profit) or 0, spell = line.spell,
				ready = ns.CraftQueue and ns.CraftQueue.Craftable(line.spell) or 0, outlet = line.outlet, by = line.by }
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

-- What `crafts` crafts of a recipe still lack in the bags: for each reagent
-- that is short, how many are needed and held, how many the bank has, and
-- whether the plan buys it (with the most to pay) or a merchant sells it.
function T.Missing(spell, crafts, names)
	local sch = ns.db and ns.db.schematics and ns.db.schematics[spell]
	local out = {}
	if not (sch and type(sch.r) == "table") then return out end
	local count = C_Item and C_Item.GetItemCount
	-- What the plan buys now: the complete sets' lines only.
	local shop = {}
	local sets = ns.AppData() and ns.Sets and ns.Sets.Compute()
	for _, l in ipairs(sets and ns.Sets.All(sets) or {}) do shop[l.i] = l end
	for _, r in ipairs(sch.r) do
		local id, need = r[1], (tonumber(r[2]) or 0) * (tonumber(crafts) or 1)
		local bags = count and count(id, false) or 0
		if id and need > bags then
			local all = count and count(id, true) or bags
			local l = shop[id]
			-- A reagent of a craft whose set cannot be completed: why.
			local b = not l and sets and ns.Sets.BatchOf(sets, id)
			out[#out + 1] = { i = id, name = T.Name(id, names), need = need, have = bags, bank = math.max(0, (tonumber(all) or bags) - bags),
				buy = l and not l.vendor and tonumber(l.max) or nil, vendor = l and l.vendor and true or false,
				wait = b and b.fit == 0 and ns.Sets.WhyNot(b) or nil }
		end
	end
	return out
end

local HOUSES = { alliance = { "Alleanza", "Alliance" }, horde = { "Orda", "Horde" }, neutral = { "Blackwater", "Blackwater" } }
local function house(h)
	local n = HOUSES[h]
	return n and ns.T(n[1], n[2]) or tostring(h)
end

-- The cut of the house the app's prices are of.
local function exportedCut()
	local d = ns.AppData()
	return (d and type(d.market) == "string" and d.market:match("neutral$")) and 0.15 or 0.05
end

-- The lines of the Today tab. Each is { left, right, item, tip, click }:
-- `tip` the sentences shown on hover (the first is the title), `click` what
-- a click does (without one, a row with an item opens it in Market).

local function toProduction() T.Select("production") end
local function toServices() T.Select("services") end

-- Today's line for the enchanting requests the character can fulfil now
-- (an enchant it knows, not served yet): «Richieste di incantamento · 2
-- adesso», each request at a glance on hover; a click opens the Services
-- tab. nil without any. The number shown is kept (T.todayRequests): Today
-- is drawn again only when it changes.
function T.RequestLine()
	local S = ns.Services
	local rows = S and S.ToFulfil and S.ToFulfil() or {}
	T.todayRequests = #rows
	if #rows == 0 then return nil end
	local tip = { ns.T("Richieste di incantamento", "Enchanting requests") }
	for i, r in ipairs(rows) do
		if i > 5 then
			tip[#tip + 1] = "…"
			break
		end
		tip[#tip + 1] = S.AlertText(r) or ""
	end
	tip[#tip + 1] = ns.T("Clic: la scheda Servizi, con Rispondi su ogni richiesta.", "Click: the Services tab, with Reply on each request.")
	return { ns.T("Richieste di incantamento", "Enchanting requests"), GREEN .. string.format(ns.T("%d adesso", "%d now"), #rows) .. "|r", nil, tip, toServices }
end

-- A planned craft at a glance, and in sentences: how many the bags allow,
-- or which materials are short and where the rest is. `names`: a table
-- kept between calls, so the item names are read once.
function T.CraftState(k, names)
	local right, tip
	if k.ready >= k.n then
		right = GREEN .. string.format(ns.T("%d pronti", "%d ready"), k.ready) .. "|r"
		tip = { k.name, ns.T("Hai i materiali nelle borse per tutti. Apri la professione: un clic per infornata.", "Your bags hold the materials for all of them. Open the profession: one click per batch.") }
	else
		if names and not names.read then
			for id, name in pairs(knownNames()) do names[id] = name end
			names.read = true
		end
		local missing = T.Missing(k.spell, k.n, names)
		right = k.ready > 0 and string.format(ns.T("%d pronti", "%d ready"), k.ready)
			or GREY .. (#missing > 0 and string.format(ns.T("mancano %d materiali", "%d materials short"), #missing) or ns.T("mancano materiali", "materials short")) .. "|r"
		tip = { string.format("%d× %s", k.n, k.name) }
		for _, m in ipairs(missing) do
			if #tip < 8 then
				local where
				if m.bank >= m.need - m.have then where = string.format(ns.T("in banca (%d)", "in the bank (%d)"), m.bank)
				elseif m.buy then where = string.format(ns.T("nella lista d'acquisto, max %s", "on the shopping list, max %s"), money(m.buy))
				elseif m.vendor then where = ns.T("dal mercante", "from a merchant")
				elseif m.wait then where = m.wait
				else where = ns.T("non nella lista: sincronizza per un piano nuovo", "not on the list: sync for a new plan") end
				tip[#tip + 1] = string.format(ns.T("%s: ne servono %d, nelle borse %d (%s)", "%s: %d needed, %d in your bags (%s)"), m.name, m.need, m.have, where)
			end
		end
		if #missing == 0 then tip[#tip + 1] = ns.T("Apri la professione una volta: da lì l'addon legge i materiali di questa ricetta.", "Open the profession once: the addon reads this recipe's materials from there.") end
	end
	tip[#tip + 1] = ns.T("Clic: Produzione, con i pulsanti che aprono la professione.", "Click: Production, with the buttons that open the profession.")
	return right, tip
end
-- Today's figures under the guide's step: today's number (or the plan's
-- expected profit), the gold the plan spends, the gold this session made.
function T.CycleLines()
	local c = T.Cycle()
	local lists = ns.Lists()
	local lines = {}
	local today = type(lists.today) == "table" and lists.today or nil
	if today then
		-- The day's plan as one number, before everything else.
		local ranged = tonumber(today.p50) ~= nil
		local empty = tonumber(today.lines) == 0
		local tip = { T.Headline(today) }
		if empty then
			tip[#tip + 1] = ns.T("Con l'oro e il tempo che hai non c'è niente che renda: sincronizza per prezzi nuovi.",
				"With the gold and time you have nothing earns: sync for new prices.")
		elseif ranged then
			tip[#tip + 1] = string.format(ns.T("Sui %d lotti passati del piano, otto su dieci sono finiti nella fascia.",
				"Of the plan's %d past batches, eight in ten ended inside the range."), tonumber(today.n) or 0)
			local loss = tonumber(today.loss)
			if loss == 0 then
				tip[#tip + 1] = ns.T("Chiude in perdita meno di una volta su 10.", "It ends at a loss less than once in 10.")
			elseif loss and loss >= 10 then
				tip[#tip + 1] = ns.T("Chiude in perdita più di 9 volte su 10.", "It ends at a loss more than 9 times in 10.")
			elseif loss then
				tip[#tip + 1] = string.format(ns.T("Chiude in perdita %d volte su 10.", "It ends at a loss %d times in 10."), loss)
			end
		else
			tip[#tip + 1] = ns.T("Senza fascia: su questa casa l'app non l'ha ancora misurata, o non ha passato la sua prova. Il numero è la media del piano.",
				"No range: on this house the app has not measured one yet, or it failed its test. The number is the plan's mean.")
		end
		tip[#tip + 1] = ns.T("Netto di taglio e depositi.", "Net of the cut and deposits.")
		lines[#lines + 1] = { GOLD_TEXT .. T.Headline(today) .. "|r", ranged and (GREY .. ns.T("stima iniziale", "first estimate") .. "|r") or "", nil, tip, toProduction }
	elseif c.profit then
		lines[#lines + 1] = { ns.T("Guadagno atteso del piano", "The plan's expected profit"), GREEN .. money(c.profit) .. "|r", nil, {
			ns.T("Guadagno atteso del piano", "The plan's expected profit"),
			ns.T("Dalle creazioni del piano, dopo il taglio e i materiali. Solo ricette che questo personaggio conosce, in quantità che l'asta assorbe.",
				"From the plan's crafts, after the cut and the materials. Only recipes this character knows, in quantities the house takes."),
			ns.T("Clic: le creazioni una per una.", "Click: the crafts one by one."),
		}, toProduction }
	end
	-- The gold the plan spends today; nothing to say when its materials are
	-- already in the bags.
	if c.cash and c.cash > 0 then lines[#lines + 1] = { ns.T("Oro che il piano spende", "Gold the plan spends"), money(c.cash) } end
	local gold = ns.Session and ns.Session.SessionGold and ns.Session.SessionGold()
	if gold then lines[#lines + 1] = { ns.T("Oro in questa sessione", "Gold this session"), gold } end
	-- Enchanting requests the character can fulfil now.
	local asks = T.RequestLine()
	if asks then lines[#lines + 1] = asks end
	-- What to buy, craft and post is the guide's step, at the top of the
	-- tab: no second list of it here.
	return lines
end

-- The stock for the next weekly reset, as the app worked it out: a head
-- row with what it should bring, then one row per product (to make, held,
-- lots), its reason on hover. A craft leads to Production (the buttons that
-- open the profession); a product only to sell is searched at the open
-- auction house, else opened in the Market tab. Empty without one.
function T.ResetLines()
	local r = data() and data().reset
	local out = {}
	if type(r) ~= "table" or type(r.lines) ~= "table" or #r.lines == 0 then return out end
	local head = tostring(r.head or "")
	-- The amount, after the reset's date and hour: the title says when.
	local amount = head:match("^.*:%s+(.+)$") or head
	amount = amount:gsub("^%l", string.upper)
	local tip = { head }
	for _, k in ipairs({ "note", "risk", "ctx" }) do
		if type(r[k]) == "string" and r[k] ~= "" then tip[#tip + 1] = ns.Plain(r[k]) end
	end
	out[1] = { GOLD_TEXT .. ns.Plain(amount) .. "|r", "", nil, tip, toProduction }
	for _, l in ipairs(r.lines) do
		local name = ns.Plain(l.name or "")
		local make, held, n = tonumber(l.n) or 0, tonumber(l.h) or 0, tonumber(l.lots) or 0
		local left = make > 0 and string.format("%d× %s", make, name) or name
		local right = string.format(ns.T("hai %d · %s", "have %d · %s"), held, n == 1 and ns.T("1 lotto", "1 lot") or string.format(ns.T("%d lotti", "%d lots"), n))
		local lineTip = { make > 0 and string.format(ns.T("%s: da fare %d", "%s: %d to make"), name, make) or name }
		if type(l.why) == "string" and l.why ~= "" then lineTip[#lineTip + 1] = ns.Plain(l.why) end
		if type(l.risk) == "string" and l.risk ~= "" then lineTip[#lineTip + 1] = ns.Plain(l.risk) end
		local item, click = l.i, nil
		if make > 0 and tonumber(l.spell) and tonumber(l.spell) > 0 then
			lineTip[#lineTip + 1] = ns.T("Clic: Produzione, con i pulsanti che aprono la professione.", "Click: Production, with the buttons that open the profession.")
			click = toProduction
		else
			lineTip[#lineTip + 1] = ns.T("Clic con la casa d'aste aperta: lo cerca lì. Altrimenti apre la sua scheda nel Mercato.", "Click with the auction house open: it searches it there. Else it opens its page in the Market tab.")
			click = function() if not (ns.Items and ns.Items.ToAuction(item, name)) then T.ShowItem(item) end end
		end
		out[#out + 1] = { left, right, item, lineTip, click }
	end
	return out
end

-- The pane's height under the tabs (the Services tab's layout fits it).
local PANE_H = H - 112

-- The bargains: the app's, or without it the addon's own from its scans
-- of this house (and the cut of that house); the gear to disenchant among
-- them only for a character who can (AuctionQueue.lua Q.Deals).
function T.Deals()
	local d = data()
	local Q = ns.Queue
	if d then return Q and Q.AppDeals() or d.deals or {}, exportedCut(), false end
	if not ns.History then return {}, 0.05, false end
	return Q and Q.OwnDeals() or ns.History.Deals(), ns.History.Cut(ns.Scan and ns.Scan.Market and ns.Scan.Market()), true
end

-- The trades between houses: the app's, or the addon's own.
function T.Carry()
	if data() then
		local lists = ns.Lists()
		return type(lists.carry) == "table" and lists.carry or {}, false
	end
	return ns.History and ns.History.Carry() or {}, true
end

-- The kinds of bargains beside the plain ones, tagged at the start of
-- their row: gear to disenchant, goods from a merchant to resell.
local TEAL, VIOLET = "|cff4fd6c8", "|cffc79bff"

-- The bargains with what each earns: bought within its ceiling and sold
-- again at the auction house (after the cut) or to a merchant; gear to
-- buy and disenchant («Da disincantare», what it gives on average); what a
-- merchant sells for less than the auction house nets («Dal mercante
-- all'asta», where, the profit of a unit: Resale.lua). The most earned
-- first.
function T.DealLines(limit)
	local rows = {}
	local deals, cut, own = T.Deals()
	local D = ns.Disenchant
	-- What the list over the auction house's search asks of each bargain:
	-- the same number here, and why when the gold makes it fewer.
	local asks = ns.Queue and ns.Queue.DealAsks and ns.Queue.DealAsks() or {}
	for k, l in ipairs(deals) do
		local n, max, sell = tonumber(l.n) or 0, tonumber(l.max) or 0, tonumber(l.sell) or 0
		local ask = asks[l.i]
		local upTo = n
		if ask and ask.short then n = ask.ask end
		local name = ns.Plain(l.name or "")
		if l.de then
			-- What one gives disenchanted is already net, and an average.
			local gain = (sell - max) * n
			local right = "max " .. money(max) .. (gain > 0 and ("  " .. GREEN .. ns.T("in media +", "avg +") .. short(gain) .. "|r") or "")
			local average, observed
			if D then average, observed = D.AverageText(l) end
			local tip = { name,
				string.format(ns.T("Da disincantare: compra fino a %d, a non più di %s l'uno.", "To disenchant: buy up to %d, at no more than %s each."), n, money(max)),
				string.format(ns.T("Disincantato rende %s.", "Disenchanted it gives %s."), average or money(sell)),
				observed and ns.T("La media dei tuoi disincanti di questa fascia, ai prezzi di oggi dopo il taglio.", "The average of your own disenchants of this band, at today's prices after the cut.")
					or ns.T("Stima dalle regole del gioco, ai prezzi di oggi dopo il taglio.", "An estimate from the game's rules, at today's prices after the cut."),
				ns.T("Il Disincanto lo lanci tu, dalle borse.", "You cast Disenchant yourself, from your bags.") }
			if own then tip[#tip + 1] = ns.T("Dalla tua scansione di questa casa d'aste.", "From your scan of this auction house.") end
			tip[#tip + 1] = ns.T("Clic: prezzi e storico.", "Click: prices and history.")
			rows[#rows + 1] = { gain, k, { TEAL .. ns.T("Da disincantare", "To disenchant") .. "|r " .. string.format("%d× %s", n, name), right, l.i, tip } }
		else
			local net = l.vendor and sell or math.floor(sell * (1 - cut))
			local gain = (net - max) * n
			local right = "max " .. money(max) .. (gain > 0 and ("  " .. GREEN .. "+" .. short(gain) .. "|r") or "")
			local tip = { name, string.format(ns.T("Compra fino a %d, a non più di %s l'uno.", "Buy up to %d, at no more than %s each."), n, money(max)) }
			if n < upTo then
				tip[#tip + 1] = string.format(ns.T("Fino a %d: con l'oro che hai, tolta la riserva, la lista sopra la ricerca ne chiede %d.", "Up to %d: with your gold less the reserve, the list over the search asks %d."), upTo, n)
			end
			if l.vendor then
				tip[#tip + 1] = string.format(ns.T("Rivendi a un mercante qualsiasi a %s l'uno: guadagno sicuro, senza taglio.", "Sell to any merchant at %s each: a sure profit, with no cut."), money(sell))
			else
				tip[#tip + 1] = string.format(ns.T("Rimetti all'asta a %s: dopo il taglio del %d%% restano %s l'uno.", "List again at %s: after the %d%% cut %s each is left."), money(sell), math.floor(cut * 100 + 0.5), money(net))
			end
			if own then
				tip[#tip + 1] = string.format(ns.T("Dalle tue scansioni: circa %.0f venduti al giorno (stima), una settimana di prezzi.", "From your scans: about %.0f sold a day (estimate), a week of prices."), tonumber(l.sold) or 0)
			end
			tip[#tip + 1] = ns.T("Clic: prezzi e storico.", "Click: prices and history.")
			rows[#rows + 1] = { gain, k, { string.format("%d× %s", n, name), right, l.i, tip } }
		end
	end
	-- From a merchant to the auction house: what, where, the profit of a unit.
	for k, o in ipairs(ns.Resale and ns.Resale.List(limit or 5) or {}) do
		local n = tonumber(o.n) or 1
		local where = (ns.Resale.Who and ns.Resale.Who(o)) or o.m or ns.T("un mercante", "a merchant")
		local right = (o.m and (o.m:sub(1, 16) .. " · ") or "") .. GREEN .. "+" .. short(o.profit) .. "|r"
		local tip = { o.name,
			string.format(ns.T("Dal mercante all'asta: compra %d da %s a %s l'uno.", "Merchant to auction: buy %d from %s at %s each."), n, where, money(o.buy)),
			string.format(ns.T("All'asta a %s: dopo il taglio e i depositi restano %s l'uno, %s in più.", "At auction at %s: after the cut and deposits %s each is left, %s more."), money(o.sell), money(o.net), money(o.profit)) }
		if tonumber(o.sold) and o.sold > 0 then
			tip[#tip + 1] = string.format(ns.T("Se ne vendono circa %s al giorno.", "About %s sell a day."), o.sold >= 1 and tostring(math.floor(o.sold + 0.5)) or string.format("%.1f", o.sold))
		end
		if tonumber(o.lim) then tip[#tip + 1] = string.format(ns.T("Il mercante ne aveva %d.", "The merchant had %d."), o.lim) end
		tip[#tip + 1] = ns.T("Il clic sulla merce è tuo: l'addon non compra.", "The click on the goods is yours: the addon does not buy.")
		rows[#rows + 1] = { o.profit * n, 1000 + k, { VIOLET .. ns.T("Dal mercante all'asta", "Merchant to auction") .. "|r " .. string.format("%d× %s", n, o.name), right, o.i, tip } }
	end
	table.sort(rows, function(a, b) if a[1] ~= b[1] then return a[1] > b[1] end return a[2] < b[2] end)
	local out = {}
	for k = 1, math.min(#rows, limit or 5) do out[k] = rows[k][3] end
	return out
end

-- The app's advice on what the characters hold, with its sentence.
function T.StockAdvice(limit)
	local out = {}
	local words = { craft = ns.T("usalo", "use it"), sell = ns.T("vendi", "sell"), vendor = ns.T("al mercante", "to vendor"), keep = ns.T("tieni", "keep") }
	for _, l in ipairs(term().stock or {}) do
		if #out >= (limit or 5) then break end
		local name = ns.Plain(l.name or "")
		local tip = { string.format("%d× %s", l.n or 0, name) }
		if type(l.text) == "string" and l.text ~= "" then tip[#tip + 1] = ns.Plain(l.text) end
		-- What the units held were bought for, beside what they net today.
		local paid = ns.PaidLine and ns.PaidLine(l.i)
		if paid then tip[#tip + 1] = paid .. "." end
		tip[#tip + 1] = ns.T("Clic: prezzi e storico dell'oggetto.", "Click: the item's prices and history.")
		out[#out + 1] = { string.format("%d× %s", l.n or 0, name), (words[l.action] or "") .. " · " .. short(tonumber(l.value)), l.i, tip }
	end
	return out
end

-- What to buy at one auction house and sell at another.
function T.CarryLines(limit)
	local out = {}
	local carry, own = T.Carry()
	for _, l in ipairs(carry) do
		if #out >= (limit or 4) then break end
		local n, max, sell, gain = tonumber(l.n) or 0, tonumber(l.max) or 0, tonumber(l.sell) or 0, tonumber(l.p) or 0
		local name = ns.Plain(l.name or "")
		local days = tonumber(l.d)
		local tip = {
			name,
			string.format(ns.T("Compra a %s fino a %d, a non più di %s l'uno.", "Buy at %s up to %d, at no more than %s each."), house(l.at), n, money(max)),
			string.format(ns.T("Vendi alla casa %s a %s.", "Sell at the %s house at %s."), house(l.to), money(sell)),
			string.format(ns.T("Guadagno atteso +%s dopo taglio e depositi%s.", "Expected profit +%s after the cut and deposits%s."), money(gain),
				days and string.format(ns.T(", in circa %s", ", in about %s"), days < 1.5 and ns.T("un giorno", "a day") or string.format(ns.T("%d giorni", "%d days"), math.floor(days + 0.5))) or ""),
		}
		if own and tonumber(l.age) then
			tip[#tip + 1] = string.format(ns.T("Dalle tue scansioni: i prezzi di %s sono di %d h fa.", "From your scans: the %s prices are %d h old."), house(l.to), math.floor(l.age / 3600))
		end
		out[#out + 1] = { string.format("%d× %s", n, name), house(l.at) .. "  " .. GREEN .. "+" .. short(gain) .. "|r", l.i, tip }
	end
	return out
end

-- Where each profession's path to 300 stands: the next step and what is
-- left of it, from the skill the game last reported.
function T.PathLines(limit)
	local L, c = ns.Leveling, ns.Char and ns.Char()
	local out = {}
	if not (L and type(c) == "table" and type(c.professions) == "table") then return out end
	for _, p in ipairs(c.professions) do
		local path, slug = L.Path(p.name)
		if path and #out < (limit or 3) then
			local skill, max = tonumber(p.rank) or 0, tonumber(p.max) or 0
			local rows = L.Rows(path, skill, max)
			local first = rows[1]
			local left, right = string.format("%s %d", tostring(p.name), skill), ""
			local tip = { string.format("%s %d → %d", tostring(p.name), skill, tonumber(path.to) or skill), L.Status(path, rows, skill, max, slug) }
			if not first then
				local there = skill >= (tonumber(path.target) or 300)
				right = there and GREEN .. ns.T("arrivato", "there") .. "|r" or GREY .. (path.own and ns.T("fermo: vedi perché", "stuck: see why") or ns.T("sincronizza", "sync")) .. "|r"
				-- The addon's own path says what it lacks to go on.
				if path.own and not there then
					for i, line in ipairs(type(path.notes) == "table" and path.notes or {}) do
						if i > 1 and #tip < 7 then tip[#tip + 1] = tostring(line) end
					end
				end
			else
				local row = first
				if first.kind == "r" and first.due then
					left = left .. " · " .. GOLD_TEXT .. ns.T("impara ", "learn ") .. tostring(first.step.n) .. "|r"
				else
					if first.kind ~= "c" then row = rows[2] or first end
					left = left .. " · " .. (row.learn and (GOLD_TEXT .. ns.T("impara ", "learn ") .. "|r") or "") .. (row.kind == "c" and L.Name(row.step) or tostring(row.step.n))
				end
				-- One horizon, the profession window's: the next step (the rank's
				-- cost and the rest of the path to 300 on hover).
				if row.kind == "c" and row.crafts then
					right = string.format(ns.T("%d creazioni fino a %d", "%d crafts to %d"), row.crafts, tonumber(row.to) or skill)
				elseif row.kind == "c" and row.to then
					right = string.format(ns.T("fino a %d", "to %d"), tonumber(row.to) or skill)
				end
				for i, line in ipairs(L.Explain(row, skill, slug)) do
					if i <= 5 then tip[#tip + 1] = line end
				end
				for _, line in ipairs(L.HorizonLines and L.HorizonLines(rows, skill) or {}) do tip[#tip + 1] = line end
			end
			tip[#tip + 1] = ns.T("Apri la professione: la ricetta del percorso è segnata «per salire» e la finestra scrive quante creazioni fare.", "Open the profession: the path's recipe is marked “to level” and the window writes how many crafts to make.")
			out[#out + 1] = { left, right, nil, tip, toProduction }
		end
	end
	return out
end

-- What the bags hold that can be sold, from the addon's own prices: at the
-- auction house when that nets more than a merchant pays, else to a
-- merchant, by the one valuation the tooltip uses (Guard.lua G.Outlet:
-- the house's price after the cut and the deposits expected to be lost,
-- against a merchant's), so this list and the tooltip never send an item
-- two ways. The most valuable first. Only items with a price here; never
-- what your professions still need (a material of the path to 300, the
-- recipe it learns, a recipe of yours not known yet: Native.lua).
function T.LocalStock(limit)
	local G = ns.Guard
	if not (C_Container and G) then return {} end
	local N = ns.Native
	local needed = N and N.Needed and N.Needed() or {}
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
	-- What was bought to disenchant is not for sale.
	local held = ns.Disenchant and ns.Disenchant.Held and ns.Disenchant.Held() or {}
	local out = {}
	for _, id in ipairs(order) do
		local v = not held[id] and not (N and N.Needs and N.Needs(id, needed)) and G.Outlet and G.Outlet(id)
		-- What the house sells and has a price for here, or what a merchant
		-- pays more for; nothing on a guess ("unknown") or where nothing pays.
		local toVendor = v and v.outlet == "merchant" and tonumber(v.merchant)
		local toHouse = v and v.outlet == "auction" and v.ask and tonumber(v.auction)
		if toVendor or toHouse then
			out[#out + 1] = { i = id, n = count[id], action = toVendor and "vendor" or "sell", unit = toVendor and v.merchant or v.ask,
				value = (toVendor and v.merchant or v.auction) * count[id], name = T.Name(id) }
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
	local ownWeek = not (type(week) == "table" and #week >= 2) and ns.History and ns.History.Week(id)
	if ownWeek then week, item.ownWeek = ownWeek, true end
	if type(week) == "table" and #week >= 2 then
		item.week = week
		local first, last = tonumber(week[1]), tonumber(week[#week])
		if first and last and first > 0 then item.change7 = (last - first) / first * 100 end
	end
	for _, m in ipairs(term().movers or {}) do
		if m.i == id then item.change24 = tonumber(m.pct) end
	end
	if not item.change24 and ns.History then item.change24 = ns.History.Change(id) end
	-- A hotfix moved its price level this week: the week's change would
	-- compare two levels; the page says why instead (History.lua).
	local level = ns.History and ns.History.LevelNote and ns.History.LevelNote(id)
	if level then item.change7, item.notes[#item.notes + 1] = nil, level .. "." end
	item.soldOwn = ns.SalesSource and ns.SalesSource(id) == "scans"
	local lists = ns.Lists()
	-- The plan's purchase of it (a complete set: which craft it is for and
	-- what else the set needs), or what it is held for, or why to wait.
	local sets = d and ns.Sets and ns.Sets.Compute()
	local line = sets and ns.Sets.LineFor(sets, id)
	local reagent = sets and not line and ns.Sets.ReagentText(sets, id, true)
	if line and line.set then
		item.notes[#item.notes + 1] = string.format(ns.T("Nel piano: %s, al massimo %s l'uno.", "In the plan: %s, at most %s each."), ns.Sets.BuyText(line, true), money(line.max))
	elseif line then
		item.notes[#item.notes + 1] = string.format(ns.T("Nel piano: compra %d, al massimo %s l'uno.", "In the plan: buy %d, at most %s each."), line.need, money(line.max))
	elseif reagent then
		item.notes[#item.notes + 1] = ns.T("Nel piano: ", "In the plan: ") .. reagent .. "."
	end
	for _, l in ipairs(lists.posts or {}) do
		if l.i == id then item.notes[#item.notes + 1] = string.format(ns.T("Da vendere: %d a %s, mai sotto %s.", "To sell: %d at %s, never below %s."), l.n or 0, money(l.normal), money(l.min)) end
	end
	for _, l in ipairs(ns.Queue and ns.Queue.Deals() or {}) do
		if l.i == id and l.de then
			item.notes[#item.notes + 1] = string.format(ns.T("Da disincantare: compra fino a %s, disincantato rende %s.", "To disenchant: buy up to %s, disenchanted it gives %s."), money(l.max), (ns.Disenchant.AverageText(l)))
		elseif l.i == id then
			item.notes[#item.notes + 1] = string.format(ns.T("Occasione: compra fino a %s, rivendi a %s.", "Bargain: buy up to %s, resell at %s."), money(l.max), money(l.sell))
		end
	end
	for _, o in ipairs(ns.Resale and ns.Resale.List() or {}) do
		if o.i == id then
			item.notes[#item.notes + 1] = string.format(ns.T("Dal mercante all'asta: compralo da %s a %s, rende %s l'uno.", "Merchant to auction: buy it from %s at %s, it earns %s each."), (ns.Resale.Who and ns.Resale.Who(o)) or o.m or ns.T("un mercante", "a merchant"), money(o.buy), ns.Signed(o.profit))
		end
	end
	for _, l in ipairs(term().stock or {}) do
		if l.i == id and type(l.text) == "string" then item.notes[#item.notes + 1] = ns.T("Le tue scorte: ", "Your stock: ") .. ns.Plain(l.text) end
	end
	-- What the units held were bought for, beside what they net today.
	local paid = ns.PaidLine and ns.PaidLine(id)
	if paid then item.notes[#item.notes + 1] = paid .. "." end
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
	local scan = ns.Scan and ns.Scan.ForHouse(ns.Scan.Market())
	local p = scan and scan.items[id]
	if type(p) == "table" and type(p[5]) == "table" then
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
local function column(parent, title, x, y, width, rows, rightWidth)
	rightWidth = rightWidth or 108
	local col = { rows = {}, x = x, y = y, width = width, rightWidth = rightWidth }
	col.title = text(parent, "GameFontNormalSmall", width)
	col.title:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
	col.title:SetText(ns.Upper(title))
	col.title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
	col.hair = hairline(parent, x, y - 14, width)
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
		b.left = text(b, "GameFontHighlightSmall", width - rightWidth - 24)
		b.left:SetPoint("LEFT", b, "LEFT", 22, 0)
		b.right = text(b, "GameFontHighlightSmall", rightWidth, "RIGHT")
		b.right:SetPoint("RIGHT", b, "RIGHT", -2, 0)
		-- A row's own action, else its item in the Market tab. A row with a
		-- menu of its own (a line's sixth field) opens it on a right click;
		-- an item's row right-clicked opens it at the auction house (or
		-- copies its name); shift-clicked, its link goes in the chat.
		if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
		b:SetScript("OnClick", function(self, button)
			if button == "RightButton" and self.menu then
				ns.Safe(self.menu, self)
				return
			end
			if self.item and ns.Items and ns.Items.Click(self.item, nil, button) then return end
			if self.click then ns.Safe(self.click) elseif self.item then ns.Safe(T.ShowItem, self.item) end
		end)
		-- A row's own sentences, else the game's tooltip of its item.
		b:SetScript("OnEnter", function(self)
			if not GameTooltip then return end
			local hint = self.item and ns.Items and ns.Items.Hint()
			if type(self.tip) == "table" and self.tip[1] then
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				for i, line in ipairs(self.tip) do
					if i == 1 then GameTooltip:AddLine(tostring(line), GOLD[1], GOLD[2], GOLD[3]) else GameTooltip:AddLine(tostring(line), 1, 1, 1, true) end
				end
				if hint then GameTooltip:AddLine(hint, 0.6, 0.6, 0.6, true) end
				GameTooltip:Show()
			elseif self.item and GameTooltip.SetItemByID then
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				GameTooltip:SetItemByID(self.item)
				if hint then GameTooltip:AddLine(hint, 0.6, 0.6, 0.6, true) end
				GameTooltip:Show()
			end
		end)
		b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		col.rows[r] = b
	end
	function col:SetTitle(t) self.title:SetText(ns.Upper(t)) end
	-- The section moved to `top`, showing at most `max` of its rows.
	function col:Place(top, max)
		self.y, self.max = top, max
		self.title:ClearAllPoints()
		self.title:SetPoint("TOPLEFT", parent, "TOPLEFT", self.x, top)
		self.hair:ClearAllPoints()
		self.hair:SetPoint("TOPLEFT", parent, "TOPLEFT", self.x, top - 14)
		for r, b in ipairs(self.rows) do
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", parent, "TOPLEFT", self.x, top - 20 - (r - 1) * 20)
		end
	end
	-- The section moved to `x` and made `width` wide (the terminal resized):
	-- its title, hairline and rows, the right text keeping its width.
	function col:Resize(x, width)
		self.x, self.width = x, width
		self.title:SetWidth(width)
		self.hair:SetWidth(width)
		for _, b in ipairs(self.rows) do
			b:SetWidth(width)
			b.left:SetWidth(math.max(40, width - self.rightWidth - 24))
		end
		self:Place(self.y, self.max)
	end
	-- How many rows it shows at most (fewer than it has when the terminal
	-- is short).
	function col:Capacity()
		return math.min(#self.rows, self.max or #self.rows)
	end
	-- The whole section shown or hidden (its rows come back with Fill).
	function col:SetShown(on)
		self.hidden = not on
		if on then self.title:Show() self.hair:Show() else
			self.title:Hide() self.hair:Hide()
			for _, b in ipairs(self.rows) do b:Hide() end
		end
	end
	function col:Fill(lines, empty)
		for r, b in ipairs(self.rows) do
			local l = lines[r]
			if self.hidden or (self.max and r > self.max) then
				b:Hide()
			elseif l then
				b.left:SetText(l[1] or "")
				b.right:SetText(l[2] or "")
				-- (false, not nil: a field left unset is never read as set)
				b.item, b.tip, b.click, b.menu = l[3] or false, l[4] or false, l[5] or false, l[6] or false
				local icon = iconOf(l[3])
				if icon then b.icon:SetTexture(icon) b.icon:Show() else b.icon:Hide() end
				b:Show()
			elseif r == 1 and empty then
				b.left:SetText(GREY .. empty .. "|r")
				b.right:SetText("")
				b.item, b.tip, b.click, b.menu = false, false, false, false
				b.icon:Hide()
				b:Show()
			else
				b:Hide()
			end
		end
	end
	return col
end

-- What another file's tab is drawn with (VendorUI.lua).
T.W = { text = text, surface = surface, hairline = hairline, iconOf = iconOf, money = money, short = short,
	GOLD = GOLD, GREEN = GREEN, RED = RED, GREY = GREY, GOLD_TEXT = GOLD_TEXT, SURFACE = SURFACE, HAIRLINE = HAIRLINE }

-- -------------------------------------------------------------------- tabs

-- ---------------------------------------------------------------- the home
-- Today, top to bottom: the Next line (the guide's step and its one
-- button: a secure one when the step opens a profession, the terminal
-- being closed in combat), then on the left today's figures and the news
-- feed, on the right the opportunities. The first time, before any price,
-- only the welcome's four steps (Welcome.lua), with the button of the
-- first one that has one where the Next line's is. A block with nothing to
-- show is hidden.

-- Where its blocks sit at the terminal's first size; T.LayoutToday moves
-- and widens them with the window (`leftW`, `right`, `rightW`, `opps`,
-- `bottom`), up to `newsMax` news rows and `oppsMax` opportunities.
local HOME = { top = -62, left = 16, leftW = 340, right = 384, rightW = 360, figures = 4, news = 14, opps = 8, oppH = 36, bottom = -380, newsMax = 30, oppsMax = 14 }
T.HOME = HOME

-- Today's figures: with the app's data its number, the gold the plan
-- spends, this session's gold and the enchanting requests (T.CycleLines);
-- without it this session's gold and the requests; the next event the app
-- knows of. At most HOME.figures rows.
function T.FigureLines()
	local lines
	if data() then
		lines = T.CycleLines()
	else
		lines = {}
		local gold = ns.Session and ns.Session.SessionGold and ns.Session.SessionGold()
		if gold then lines[#lines + 1] = { ns.T("Oro in questa sessione", "Gold this session"), gold } end
		local asks = T.RequestLine()
		if asks then lines[#lines + 1] = asks end
	end
	local soon = ns.NextEvent and ns.NextEvent()
	if soon then
		lines[#lines + 1] = { ns.T("Prossimo evento", "Next event"), "", nil, { ns.T("Prossimo evento", "Next event"), soon } }
	end
	while #lines > HOME.figures do table.remove(lines) end
	return lines
end

-- The colour of a kind of news not read yet: what wants a look (an
-- undercut, a warning) in orange, what earns (a flip, a sale) in green.
local NEWS_COLOURS = { undercut = "|cffff9030", alert = "|cffff9030", vendor = GREEN, sold = GREEN }

-- The news, as rows: newest first, those not read yet in white with a gold
-- dot, the rest in grey; how long ago on the right; the whole line and
-- what a click does on hover. A click marks it read and runs its action.
function T.NewsLines(limit)
	local N = ns.News
	local out = {}
	for _, e in ipairs(N and N.Items(limit or HOME.news) or {}) do
		local colour = NEWS_COLOURS[e.kind]
		local words = N.Text(e)
		local left = e.seen and (GREY .. words .. "|r") or (GOLD_TEXT .. "•|r " .. (colour and (colour .. words .. "|r") or words))
		local tip = { e.seen and ns.T("Novità", "News") or ns.T("Novità da leggere", "News, unread"), words }
		local hint = N.ActionText(e.action)
		tip[#tip + 1] = hint or ns.T("Clic: segna come letta.", "Click: mark it read.")
		out[#out + 1] = { left, GREY .. N.Age(e.at) .. "|r", nil, tip, function()
			N.Open(e)
			T.Refresh()
		end, item = e }
	end
	return out
end

-- An opportunity's row: what and its gold and minutes; under it, where and
-- why now, and the gold an hour; the sum on hover; a click leads to where
-- it is done.
local function oppRow(parent, x, y, width)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(width, HOME.oppH - 2)
	b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints(b)
	hl:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.08)
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetSize(16, 16)
	b.icon:SetPoint("TOPLEFT", b, "TOPLEFT", 2, -2)
	b.left = text(b, "GameFontHighlightSmall", width - 24 - 116)
	b.left:SetPoint("TOPLEFT", b, "TOPLEFT", 22, -3)
	b.right = text(b, "GameFontHighlightSmall", 116, "RIGHT")
	b.right:SetPoint("TOPRIGHT", b, "TOPRIGHT", -2, -3)
	b.sub = text(b, "GameFontDisableSmall", width - 24 - 76)
	b.sub:SetPoint("TOPLEFT", b, "TOPLEFT", 22, -18)
	b.rate = text(b, "GameFontDisableSmall", 76, "RIGHT")
	b.rate:SetPoint("TOPRIGHT", b, "TOPRIGHT", -2, -18)
	b:SetScript("OnClick", function(self) if self.click then ns.Safe(self.click) end end)
	b:SetScript("OnEnter", function(self)
		if not (GameTooltip and type(self.tip) == "table" and self.tip[1]) then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		for i, line in ipairs(self.tip) do
			if i == 1 then GameTooltip:AddLine(tostring(line), GOLD[1], GOLD[2], GOLD[3]) else GameTooltip:AddLine(tostring(line), 1, 1, 1, true) end
		end
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	b:Hide()
	return b
end

-- "+1g 20s" in green, a cost in red; whole gold from a gold up.
local function signed(v)
	v = tonumber(v) or 0
	return (v < 0 and RED or GREEN) .. (v < 0 and "-" or "+") .. short(math.abs(math.floor(v + 0.5))) .. "|r"
end

-- An opportunity at a glance: { left, right, sub, rate }.
function T.OpportunityText(o)
	return o.what, signed(o.gold) .. "  " .. GREY .. ns.Home.MinutesText(o.minutes) .. "|r",
		tostring(o.where or "") .. ((o.why and o.why ~= "") and (" · " .. o.why) or ""),
		string.format(ns.T("%s/ora", "%s/h"), short(math.floor((o.rate or 0) + 0.5)))
end

local function buildToday(p)
	-- The Next line: the step, a line under it, the button on the right.
	p.guideTitle = text(p, "GameFontNormalLarge", 490)
	p.guideTitle:SetPoint("TOPLEFT", p, "TOPLEFT", 16, -10)
	p.guideLines = { text(p, "GameFontHighlightSmall", 490) }
	p.guideLines[1]:SetPoint("TOPLEFT", p, "TOPLEFT", 16, -32)
	p.guideButton = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
	p.guideButton:SetSize(220, 26)
	p.guideButton:SetPoint("TOPRIGHT", p, "TOPRIGHT", -16, -12)
	p.guideButton:SetScript("OnClick", function(self)
		-- A step of the welcome: its own action. The key's own action where
		-- the game's window is open; else the card's button, the same step.
		if self.step then
			if ns.Welcome then ns.Safe(ns.Welcome.Press, self.step) end
			T.Refresh()
		elseif self.key then
			if AzerothCapital_Next then AzerothCapital_Next() end
			T.Refresh()
		elseif ns.Session and ns.Session.Press then
			ns.Session.Press()
		end
	end)
	p.guideOpen = CreateFrame("Button", nil, p, "SecureActionButtonTemplate,UIPanelButtonTemplate")
	p.guideOpen:SetSize(220, 26)
	p.guideOpen:SetPoint("TOPRIGHT", p, "TOPRIGHT", -16, -12)
	p.guideOpen:RegisterForClicks("AnyUp", "AnyDown")
	p.guideOpen:SetAttribute("type", "spell")
	p.guideOpen:Hide()
	p.nextLine = hairline(p, 12, -54, W - 44)
	-- Left: today's figures, then the news; right: the opportunities.
	p.cycle = column(p, ns.T("Oggi", "Today"), HOME.left, HOME.top, HOME.leftW, HOME.figures, 120)
	p.news = column(p, ns.T("Novità", "News"), HOME.left, HOME.top, HOME.leftW, HOME.newsMax, 52)
	p.markRead = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
	p.markRead:SetSize(150, 16)
	p.markRead:SetText(ns.T("Segna tutto come letto", "Mark all read"))
	p.markRead:SetScript("OnClick", function()
		if ns.News then ns.News.MarkAllRead() end
		T.Refresh()
	end)
	p.opps = { rows = {} }
	p.opps.title = text(p, "GameFontNormalSmall", HOME.rightW)
	p.opps.title:SetPoint("TOPLEFT", p, "TOPLEFT", HOME.right, HOME.top)
	p.opps.title:SetText(ns.Upper(ns.T("Opportunità", "Opportunities")))
	p.opps.title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
	p.opps.hair = hairline(p, HOME.right, HOME.top - 14, HOME.rightW)
	p.opps.note = text(p, "GameFontDisableSmall", 200, "RIGHT")
	p.opps.note:SetPoint("TOPRIGHT", p, "TOPLEFT", HOME.right + HOME.rightW, HOME.top)
	p.opps.note:SetText(ns.T("oro per ora del tuo tempo", "gold per hour of your time"))
	for r = 1, HOME.oppsMax do
		p.opps.rows[r] = oppRow(p, HOME.right, HOME.top - 20 - (r - 1) * HOME.oppH, HOME.rightW)
	end
	-- The first time: the welcome's four steps, each ticked when done.
	p.steps = {}
	for i = 1, 4 do
		local y = -40 - (i - 1) * 58
		local st = {}
		st.tick = p:CreateTexture(nil, "ARTWORK")
		st.tick:SetSize(24, 24)
		st.tick:SetPoint("TOPLEFT", p, "TOPLEFT", 60, y)
		st.text = text(p, "GameFontNormalLarge", 560)
		st.text:SetPoint("TOPLEFT", p, "TOPLEFT", 100, y)
		st.note = text(p, "GameFontHighlightSmall", 560)
		if st.note.SetWordWrap then st.note:SetWordWrap(true) end
		st.note:SetPoint("TOPLEFT", p, "TOPLEFT", 100, y - 24)
		p.steps[i] = st
	end
	p.stepsTitle = text(p, "GameFontNormal", 600)
	p.stepsTitle:SetPoint("TOPLEFT", p, "TOPLEFT", 60, -12)
end

-- The welcome's four steps on the tab, or hidden (`steps` nil).
local function fillSteps(p, steps)
	p.stepsTitle:SetText(steps and (GOLD_TEXT .. ns.T("Per cominciare, quattro passi:", "To start, four steps:") .. "|r") or "")
	if steps then p.stepsTitle:Show() else p.stepsTitle:Hide() end
	for i, st in ipairs(p.steps) do
		local step = steps and steps[i]
		if step then
			st.tick:SetTexture(step.done and "Interface\\RaidFrame\\ReadyCheck-Ready" or "Interface\\RaidFrame\\ReadyCheck-Waiting")
			st.tick:Show()
			st.text:SetText((step.done and GREY or "|cffffffff") .. i .. ". " .. step.title .. "|r")
			st.note:SetText(GREY .. (step.note or "") .. (step.more and (" · " .. step.more) or "") .. "|r")
			st.text:Show() st.note:Show()
		else
			st.tick:Hide() st.text:Hide() st.note:Hide()
		end
	end
end

-- The button of the welcome's first step that has one, where the Next
-- line's goes: a secure one when it opens a profession.
local function fillStepButton(p, steps)
	if InCombatLockdown and InCombatLockdown() then return end
	local b, step = ns.Welcome.MainButton(steps)
	p.guideButton.key, p.guideButton.step = nil, nil
	if b and b.kind == "open" then
		p.guideButton:Hide()
		p.guideOpen:SetAttribute("spell", b.prof)
		p.guideOpen:SetText(b.label)
		p.guideOpen:Show()
	elseif b then
		p.guideOpen:Hide()
		for i, s in ipairs(steps) do if s == step then p.guideButton.step = i end end
		p.guideButton:SetText(b.label)
		p.guideButton:Enable()
		p.guideButton:Show()
	else
		p.guideOpen:Hide()
		p.guideButton:Hide()
	end
end

local function showNext(p, on)
	for _, w in ipairs({ p.guideTitle, p.guideLines[1], p.nextLine }) do if on then w:Show() else w:Hide() end end
	if not on then
		p.guideButton:Hide()
		if not (InCombatLockdown and InCombatLockdown()) then p.guideOpen:Hide() end
	end
end

-- The Next line: the step, the line under it, its one button.
function T.FillGuide(p)
	local S = ns.Session
	local n = S and S.Next and S.Next()
	if not n then return end
	p.guideTitle:SetText(GOLD_TEXT .. (n.title or "") .. "|r")
	p.guideLines[1]:SetText(n.detail or "")
	local b = n.button or { kind = "none" }
	p.guideButton.key = b.kind == "key" or nil
	p.guideButton.step = nil
	-- Secure buttons change only out of combat.
	if InCombatLockdown and InCombatLockdown() then return end
	if b.kind == "open" then
		p.guideButton:Hide()
		p.guideOpen:SetAttribute("spell", b.prof)
		p.guideOpen:SetText(b.label)
		p.guideOpen:Show()
	else
		p.guideOpen:Hide()
		if b.kind == "none" then
			p.guideButton:Hide()
		else
			p.guideButton:SetText(b.label or "")
			if b.enabled == false then p.guideButton:Disable() else p.guideButton:Enable() end
			p.guideButton:Show()
		end
	end
end

local function fillToday(p)
	local Wc = ns.Welcome
	if Wc and Wc.TodayFirst() then
		-- Only the welcome's steps: nothing else would have anything to say
		-- yet.
		local steps = Wc.Steps()
		showNext(p, false)
		p.cycle:SetShown(false) p.cycle:Fill({})
		p.news:SetShown(false) p.news:Fill({})
		p.markRead:Hide()
		p.opps.title:Hide() p.opps.hair:Hide() p.opps.note:Hide()
		for _, b in ipairs(p.opps.rows) do b:Hide() end
		fillSteps(p, steps)
		fillStepButton(p, steps)
		return
	end
	fillSteps(p, nil)
	showNext(p, true)
	T.FillGuide(p)
	-- Left: the figures (when there are any), the news under them.
	local figures = T.FigureLines()
	local top = HOME.top
	if #figures > 0 then
		p.cycle:Place(top, #figures)
		p.cycle:SetShown(true)
		p.cycle:Fill(figures)
		top = top - 20 - #figures * 20 - 8
	else
		p.cycle:SetShown(false)
		p.cycle:Fill({})
	end
	local room = math.max(0, math.min(HOME.newsMax, math.floor((top - 20 - HOME.bottom) / 20)))
	local news = T.NewsLines(room)
	local unseen = ns.News and ns.News.Unseen() or 0
	p.news:SetTitle(unseen > 0 and string.format(ns.T("Novità · %d da leggere", "News · %d unread"), unseen) or ns.T("Novità", "News"))
	if #news > 0 and room > 0 then
		p.news:Place(top, room)
		p.news:SetShown(true)
		p.news:Fill(news)
		p.markRead:ClearAllPoints()
		p.markRead:SetPoint("TOPRIGHT", p, "TOPLEFT", HOME.left + HOME.leftW, top + 2)
		p.markRead:Show()
		if unseen > 0 then p.markRead:Enable() else p.markRead:Disable() end
	else
		p.news:SetShown(false)
		p.news:Fill({})
		p.markRead:Hide()
	end
	-- Right: the opportunities, the best gold an hour first.
	local opps = ns.Home and ns.Home.Opportunities(HOME.opps) or {}
	local on = #opps > 0
	for _, w in ipairs({ p.opps.title, p.opps.hair, p.opps.note }) do if on then w:Show() else w:Hide() end end
	for r, b in ipairs(p.opps.rows) do
		local o = opps[r]
		if o then
			local left, right, sub, rate = T.OpportunityText(o)
			b.left:SetText(left)
			b.right:SetText(right)
			b.sub:SetText(sub)
			b.rate:SetText(rate)
			b.tip, b.click, b.o = ns.Home.Tip(o), o.click or false, o
			local icon = iconOf(o.item)
			if icon then b.icon:SetTexture(icon) b.icon:Show() else b.icon:Hide() end
			b:Show()
		else
			b:Hide()
		end
	end
end

-- Today at the pane's width and height (`w`, `h`): the left block keeps
-- its share of the width (340 of 700 at the first size), the right one the
-- rest; the news and the opportunities take the rows the height gives.
function T.LayoutToday(p, w, h)
	local total = w - 60
	HOME.leftW = math.floor(total * 340 / 700)
	HOME.rightW = total - HOME.leftW
	HOME.right = HOME.left + HOME.leftW + 28
	HOME.bottom = -(h - 8)
	HOME.opps = math.max(1, math.min(HOME.oppsMax, math.floor((h - 8 + HOME.top - 20) / HOME.oppH)))
	local guideW = math.max(200, w - 32 - 236)
	p.guideTitle:SetWidth(guideW)
	p.guideLines[1]:SetWidth(guideW)
	p.nextLine:SetWidth(w - 24)
	p.cycle:Resize(HOME.left, HOME.leftW)
	p.news:Resize(HOME.left, HOME.leftW)
	p.opps.title:SetWidth(HOME.rightW)
	p.opps.title:ClearAllPoints()
	p.opps.title:SetPoint("TOPLEFT", p, "TOPLEFT", HOME.right, HOME.top)
	p.opps.hair:SetWidth(HOME.rightW)
	p.opps.hair:ClearAllPoints()
	p.opps.hair:SetPoint("TOPLEFT", p, "TOPLEFT", HOME.right, HOME.top - 14)
	p.opps.note:ClearAllPoints()
	p.opps.note:SetPoint("TOPRIGHT", p, "TOPLEFT", HOME.right + HOME.rightW, HOME.top)
	for r, b in ipairs(p.opps.rows) do
		b:SetWidth(HOME.rightW)
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", p, "TOPLEFT", HOME.right, HOME.top - 20 - (r - 1) * HOME.oppH)
		b.left:SetWidth(HOME.rightW - 24 - 116)
		b.sub:SetWidth(HOME.rightW - 24 - 76)
	end
	for _, st in ipairs(p.steps) do
		st.text:SetWidth(math.min(560, w - 120))
		st.note:SetWidth(math.min(560, w - 120))
	end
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

	p.name = text(p, "GameFontNormalLarge", 236)
	p.name:SetPoint("TOPLEFT", p, "TOPLEFT", 16, -40)
	-- The item at the auction house (its page), or its name to copy.
	p.toAH = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
	p.toAH:SetSize(64, 20)
	p.toAH:SetPoint("TOPLEFT", p, "TOPLEFT", 256, -38)
	p.toAH:SetText(ns.T("All'asta", "At the AH"))
	p.toAH:SetScript("OnClick", function()
		if not T.item then return end
		if ns.Items.ToAuction(T.item) then return end
		ns.Items.Copy(ns.Items.Name(T.item) or "", ns.T("Asta chiusa: copia il nome e incollalo nella sua ricerca", "Auction house closed: copy the name and paste it in its search"))
	end)
	p.toAH:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(ns.T("All'asta", "At the auction house"), GOLD[1], GOLD[2], GOLD[3])
		GameTooltip:AddLine(ns.T("Con la casa d'aste aperta, apre la pagina dell'oggetto con le sue aste: compri col pulsante del gioco. Ad asta chiusa, ti dà il nome da copiare.", "With the auction house open, opens the item's page with its listings: you buy with the game's button. With it closed, gives you the name to copy."), 1, 1, 1, true)
		GameTooltip:Show()
	end)
	p.toAH:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	p.copy = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
	p.copy:SetSize(46, 20)
	p.copy:SetPoint("LEFT", p.toAH, "RIGHT", 4, 0)
	p.copy:SetText(ns.T("Copia", "Copy"))
	p.copy:SetScript("OnClick", function()
		if T.item then ns.Items.Copy(ns.Items.Name(T.item) or "") end
	end)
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
	p.best = column(p, ns.T("Più scambiati (oro al giorno)", "Most traded (gold a day)"), 384, -222, 340, 14)
	p.best:Place(-222, 7)
end

-- The Market tab at the pane's size: the item's page keeps its width on
-- the left; the market's lists on the right take the rest, and the rows
-- the height gives (fewer movers in a short window).
function T.LayoutMarket(p, w, h)
	local rx, rw = 384, math.max(200, w - 384 - 16)
	p.trend:SetWidth(rw)
	local movers = h >= 360 and 6 or 4
	p.movers:Resize(rx, rw)
	p.movers:Place(-70, movers)
	local top = -70 - 20 - movers * 20 - 12
	p.best:Resize(rx, rw)
	p.best:Place(top, math.max(2, math.min(#p.best.rows, math.floor((h - 4 + top - 20) / 20))))
	for r, n in ipairs(p.notes) do
		if -238 - (r - 1) * 18 - 14 >= -(h - 4) then n:Show() else n:Hide() end
	end
end

function T.FillItem(p, id)
	local item = T.Item(id)
	p.name:SetText(ns.Plain(tostring(item.name or "")))
	if p.toAH then p.toAH:Show() p.copy:Show() end
	p.prices:SetText(string.format(ns.T("Minimo %s · Mercato %s · Venduti al giorno %s", "Lowest %s · Market %s · Sold a day %s"),
		money(item.min), money(item.market), item.sold and (string.format("%.1f", item.sold) .. (item.soldOwn and (" " .. GREY .. ns.T("(stima)", "(estimate)") .. "|r") or "")) or "—"))
	local parts = {}
	if item.change24 then parts[#parts + 1] = "24 h " .. pct(item.change24) end
	if item.change7 then parts[#parts + 1] = ns.T("7 giorni ", "7 days ") .. pct(item.change7) end
	p.change:SetText(#parts > 0 and table.concat(parts, "   ") or GREY .. ns.T("Nessuno storico: serve qualche giorno di tue scansioni.", "No history yet: a few days of your scans are needed.") .. "|r")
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
	p.range:SetText(lo and (string.format(ns.T("Ultimi 7 giorni: da %s a %s", "Last 7 days: from %s to %s"), money(lo), money(hi))
		.. (item.ownWeek and (GREY .. ns.T(" · dalle tue scansioni", " · from your scans") .. "|r") or "")) or "")
	for r, n in ipairs(p.notes) do n:SetText(item.notes[r] or "") end
end

local function fillMarket(p)
	local t = term()
	local scan = ns.Scan
	if scan.atAuctionHouse and not scan.running and scan.Wait() == 0 then p.scan:Enable() else p.scan:Disable() end
	p.scanStatus:SetText(scan.status or (scan.AgeText() and (ns.T("Ultima: ", "Last: ") .. scan.AgeText())) or ns.T("All'asta: prezzi di questo momento.", "At the auction house: prices of this moment."))
	-- Without the app's figures: the addon's own, from its scans of this
	-- house over the week.
	local own = not data() and ns.History
	local trend = t.trend or (own and ns.History.Trend())
	if trend then
		p.trend:SetText(string.format(ns.T("Mercato oggi %s · in salita %d · in calo %d · stabili %d", "Market today %s · rising %d · falling %d · flat %d"),
			pct(tonumber(trend.index)), tonumber(trend.up) or 0, tonumber(trend.down) or 0, tonumber(trend.flat) or 0)
			.. (t.trend and "" or (GREY .. ns.T(" · dalle tue scansioni", " · from your scans") .. "|r")))
	else
		p.trend:SetText(GREY .. ns.T("Andamento del mercato: dopo due giorni di tue scansioni.", "Market trend: after two days of your scans.") .. "|r")
	end
	local movers = {}
	for _, m in ipairs(t.movers or {}) do movers[#movers + 1] = { ns.Plain(m.name or ""), pct(tonumber(m.pct)), m.i } end
	if #movers == 0 and own then
		for _, m in ipairs(ns.History.Movers(nil, p.movers:Capacity())) do movers[#movers + 1] = { T.Name(m.i), pct(m.pct), m.i } end
	end
	p.movers:Fill(movers, ns.T("Nessun dato: serve qualche giorno di scansioni.", "No data: a few days of scans are needed."))
	local best = {}
	for _, b in ipairs(t.best or {}) do best[#best + 1] = { ns.Plain(b.name or ""), money(b.day), b.i } end
	if #best == 0 and own then
		for _, b in ipairs(ns.History.Best(nil, p.best:Capacity())) do best[#best + 1] = { T.Name(b.i), money(b.day), b.i } end
	end
	p.best:Fill(best, ns.T("Nessun dato: serve qualche ora di scansioni.", "No data: a few hours of scans are needed."))
	if T.item then T.FillItem(p, T.item) else
		p.name:SetText(ns.T("Cerca un oggetto", "Search an item"))
		if p.toAH then p.toAH:Hide() p.copy:Hide() end
		p.prices:SetText(GREY .. ns.T("Oppure clicca un oggetto a destra o in un'altra scheda.", "Or click an item on the right or in another tab.") .. "|r")
		p.change:SetText("")
		for _, bar in ipairs(p.bars) do bar:Hide() end
		p.range:SetText("")
		for _, n in ipairs(p.notes) do n:SetText("") end
	end
end

local PROFESSION_BUTTONS = 4
-- The rows a list of Production and Sell has at most (a tall terminal
-- shows more of them).
local LIST_ROWS = 34
local function buildProduction(p)
	p.crafts = column(p, ns.T("Da creare", "To craft"), 16, -8, 340, LIST_ROWS, 170)
	p.shop = column(p, ns.T("Da comprare", "To buy"), 384, -8, 340, LIST_ROWS)
	p.crafts:Place(-8, 15)
	p.shop:Place(-8, 15)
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

-- Two lists side by side at the pane's width, as many rows as fit above
-- `bottom` (Production, Sell).
local function layoutPair(left, right, w, h, bottom)
	local colW = math.floor((w - 60) / 2)
	local rows = math.max(3, math.min(#left.rows, math.floor((h - bottom - 28) / 20)))
	left:Resize(16, colW)
	right:Resize(16 + colW + 28, colW)
	left:Place(-8, rows)
	right:Place(-8, rows)
end

-- Production at the pane's size: the two lists, the buttons that open
-- the professions along the bottom (out of combat: they are secure).
function T.LayoutProduction(p, w, h)
	layoutPair(p.crafts, p.shop, w, h, 46)
	if InCombatLockdown and InCombatLockdown() then return end
	local bw = math.min(176, math.floor((w - 32 - (PROFESSION_BUTTONS - 1) * 6) / PROFESSION_BUTTONS))
	for i, b in ipairs(p.open) do
		b:ClearAllPoints()
		b:SetSize(bw, 24)
		b:SetPoint("TOPLEFT", p, "TOPLEFT", 16 + (i - 1) * (bw + 6), -(h - 40))
	end
end

-- The professions of the planned crafts still to make, most crafts first.
-- Whether `name` is one of this character's professions, as the game
-- reports them right now.
function T.OwnProfession(name)
	if type(name) ~= "string" or name == "" then return false end
	if not (GetProfessions and GetProfessionInfo) then return ns.ProfessionSlug(name) ~= nil end
	for _, index in ipairs({ GetProfessions() }) do
		if index and GetProfessionInfo(index) == name then return true end
	end
	return false
end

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
	-- A profession's name becomes the spell its secure button casts: only
	-- a profession the game says this character has (saved data can be
	-- changed by any addon).
	for _, prof in ipairs(order) do
		if T.OwnProfession(prof) then out[#out + 1] = { name = prof, crafts = count[prof] } end
	end
	-- Then the professions with a path to 300 and nothing planned.
	local c = ns.Char and ns.Char()
	for _, p in ipairs(type(c) == "table" and type(c.professions) == "table" and c.professions or {}) do
		if type(p.name) == "string" and not count[p.name] and T.OwnProfession(p.name) and ns.Leveling and ns.Leveling.Path(p.name) then
			count[p.name] = 0
			out[#out + 1] = { name = p.name, crafts = 0, path = true }
		end
	end
	return out
end

-- The raid night's block (Raid.lua) after a list's rows, in the room left:
-- a night's cost, the stock-up line, the items; before any night, the one
-- row that says when it fills in. A list with no row keeps its own line.
function T.WithRaid(lines, room, empty)
	local R = ns.Raid
	if not (R and R.TerminalLines) then return lines end
	local left = room - #lines - ((#lines == 0 and empty) and 1 or 0)
	local raid = R.TerminalLines(left)
	if #raid == 0 then return lines end
	if #lines == 0 and empty then lines[1] = { GREY .. empty .. "|r", "" } end
	for _, l in ipairs(raid) do lines[#lines + 1] = l end
	return lines
end

local function fillProduction(p)
	local c = T.Cycle()
	local crafts = {}
	local names = {}
	for _, k in ipairs(c.crafts) do
		local state, tip = T.CraftState(k, names)
		-- The plan's profit, and what the bags allow now.
		tip[#tip] = string.format(ns.T("Profitto atteso del piano: +%s.", "The plan's expected profit: +%s."), money(k.profit))
		-- Where the batch goes when it is not the auction house: «5× X (da disincantare)».
		local outlet = ns.CraftQueue and ns.CraftQueue.OutletText and ns.CraftQueue.OutletText(k) or ""
		crafts[#crafts + 1] = { string.format("%d× %s%s", k.n, k.name, outlet), GREEN .. "+" .. short(k.profit) .. "|r  " .. state, nil, tip }
	end
	if data() then
		-- The stock for the next weekly reset after the plan's crafts, under
		-- a row of its own with what it should bring (it left Today, which
		-- is the home now).
		local reset = T.ResetLines()
		if #reset > 0 and #crafts + #reset <= p.crafts:Capacity() then
			local when = data().reset.when
			reset[1][2] = GREY .. ns.T("scorte per il reset", "stock for the reset") .. (type(when) == "string" and when ~= "" and (" · " .. ns.Plain(when)) or "") .. "|r"
			for _, l in ipairs(reset) do crafts[#crafts + 1] = l end
		end
		p.crafts:SetTitle(ns.T("Da creare", "To craft"))
		local empty = ns.T("Niente da creare: il piano è fatto.", "Nothing to craft: the plan is done.")
		p.crafts:Fill(T.WithRaid(crafts, p.crafts:Capacity(), empty), empty)
	else
		-- No plan without the app: the recipes that pay, per craft.
		p.crafts:SetTitle(ns.T("Ricette che rendono (a creazione · pronte)", "Recipes that pay (per craft · ready)"))
		local empty = ns.T("Apri una professione, e la casa d'aste per i prezzi.", "Open a profession, and the auction house for prices.")
		p.crafts:Fill(T.WithRaid(recipeLines(p.crafts:Capacity()), p.crafts:Capacity(), empty), empty)
	end
	-- What to buy now: the plan's complete sets, a craft's reagents
	-- together, each saying which craft it is for; then a line for each
	-- craft whose set cannot be completed, and why.
	local shop = {}
	local sets = c.sets
	for _, l in ipairs(sets and ns.Sets.All(sets) or {}) do
		local left = string.format("%d× %s", l.need, l.name or "")
		local right = l.vendor and ns.T("mercante", "merchant") or ("max " .. money(l.max))
		if l.set then right = GREY .. ns.Sets.For(l) .. "|r  " .. right end
		-- A click with the auction house open searches the material there,
		-- as a shopping list should; else its page in the Market tab.
		local item, name = l.i, l.name or ""
		local tip = { name, ns.Sets.BuyText(l, true) .. ".", l.vendor and ns.T("Si compra dal mercante.", "Bought from a merchant.")
			or ns.T("Clic con la casa d'aste aperta: lo cerca lì. Altrimenti apre la sua scheda nel Mercato.", "Click with the auction house open: it searches it there. Else it opens its page in the Market tab.") }
		shop[#shop + 1] = { left, right, item, tip, function()
			if not (ns.Items and ns.Items.ToAuction(item, name)) then T.ShowItem(item) end
		end }
	end
	for _, why in ipairs(sets and sets.why or {}) do
		shop[#shop + 1] = { RED .. why .. "|r", "", nil, { why, ns.Sets.GoldText(sets) } }
	end
	-- Without the app: what the auction house's list holds (the path to
	-- 300, the bargains and trades from your scans), each with its purpose.
	if not data() then
		local A = ns.NativeAuction
		for _, e in ipairs(A and A.ToBuy and A.ToBuy() or {}) do
			local item, name = e.i, e.name or ""
			local tag = A.PurposeTag and A.PurposeTag(e) or ""
			shop[#shop + 1] = { string.format("%d× %s", e.need, name), tag .. "  max " .. money(e.max), item,
				{ name, string.format(ns.T("Ne mancano %d, a non più di %s l'uno.", "%d still to buy, at no more than %s each."), e.need, money(e.max)),
					ns.T("Clic con la casa d'aste aperta: lo cerca lì. Altrimenti apre la sua scheda nel Mercato.", "Click with the auction house open: it searches it there. Else it opens its page in the Market tab.") },
				function() if not (ns.Items and ns.Items.ToAuction(item, name)) then T.ShowItem(item) end end }
		end
	end
	p.shop:Fill(shop, ns.T("Niente da comprare adesso.", "Nothing to buy right now."))
	-- Secure buttons change only out of combat.
	if not (InCombatLockdown and InCombatLockdown()) then
		local profs = T.Professions()
		for i, b in ipairs(p.open) do
			local prof = profs[i]
			if prof then
				b:SetAttribute("spell", prof.name)
				b:SetText(prof.crafts > 0 and string.format(ns.T("Apri %s (%d)", "Open %s (%d)"), prof.name, prof.crafts) or string.format(ns.T("Apri %s", "Open %s"), prof.name))
				b:Show()
			else
				b:Hide()
			end
		end
	end
end

-- An undercut auction of the app's notices, with who sells under it when
-- the auction house named them (NativeAuction.lua): their name on the
-- right, and a click opens the chat box with a whisper to them, nothing
-- written: the player writes and sends it, the addon never does. nil when
-- what the auction house shows now says only your own characters are
-- under it: your alts are no competition. The house the player is at
-- tells nothing of a notice for another house (the app's plan is for
-- one): the line is then as the app wrote it.
function T.UndercutLine(n, colour)
	local text = ns.Plain(n.text or "")
	local left = colour and (colour .. text .. "|r") or text
	local A, R, d = ns.NativeAuction, ns.Rivals, data()
	local here = not (d and type(d.market) == "string" and ns.Scan and d.market ~= ns.Scan.Market())
	local who
	if here and A and A.UndercutBy then who = A.UndercutBy(n.i) end
	if who == false then return nil end
	if not (who and R) then return { left, "", n.i } end
	local tip = { text, string.format(ns.T("Sotto di te: %s.", "Under you: %s."), ns.Plain(who)),
		string.format(ns.T("Clic: un sussurro a %s nella chat, da scrivere e mandare tu.", "Click: a whisper to %s in the chat box, for you to write and send."), ns.Plain(who)) }
	return { left, GOLD_TEXT .. ns.Plain(who) .. "|r", n.i, tip, function() R.Whisper(who) end }
end

local function buildSell(p)
	p.posts = column(p, ns.T("Da mettere all'asta", "To post"), 16, -8, 340, LIST_ROWS)
	p.notices = column(p, ns.T("Le tue aste", "Your auctions"), 384, -8, 340, LIST_ROWS)
	p.posts:Place(-8, 18)
	p.notices:Place(-8, 18)
end

function T.LayoutSell(p, w, h)
	layoutPair(p.posts, p.notices, w, h, 0)
end

local function fillSell(p)
	local posts = {}
	for _, l in ipairs(ns.Lists().posts or {}) do
		local n = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(l.i, false)) or 0
		if n > 0 then
			posts[#posts + 1] = { string.format("%d× %s", math.min(n, l.n or n), ns.Plain(l.name or "")), money(l.normal) .. GREY .. " min " .. money(l.min) .. "|r", l.i }
		end
	end
	if data() then
		-- Then the app's advice on the stock (it left Today, the home now).
		local advice = T.StockAdvice(5)
		if #advice > 0 and #posts + #advice + 2 <= p.posts:Capacity() then
			if #posts == 0 then posts[1] = { GREY .. ns.T("Niente da mettere all'asta nelle borse.", "Nothing to post in your bags.") .. "|r", "" } end
			posts[#posts + 1] = { GOLD_TEXT .. ns.T("Le tue scorte", "Your stock") .. "|r", "", nil, { ns.T("Le tue scorte", "Your stock"),
				ns.T("Cosa fare di quello che i tuoi personaggi tengono, secondo l'app.", "What to do with what your characters hold, according to the app.") } }
			for _, l in ipairs(advice) do posts[#posts + 1] = l end
		end
		p.posts:SetTitle(ns.T("Da mettere all'asta", "To post"))
		p.posts:Fill(posts, ns.T("Niente da mettere all'asta nelle borse.", "Nothing to post in your bags."))
	else
		p.posts:SetTitle(ns.T("Dalle borse: dove rende di più", "From your bags: where it pays more"))
		p.posts:Fill(stockLines(p.posts:Capacity()), ns.T("Servono i prezzi: apri la casa d'aste.", "Prices needed: open the auction house."))
	end
	local notices, hold = {}, {}
	for _, n in ipairs((data() or {}).notices or {}) do
		if n.kind == "sold" then table.insert(notices, 1, { GREEN .. ns.Plain(n.text or "") .. "|r", "", n.i }) end
		if n.kind == "undercut" then notices[#notices + 1] = T.UndercutLine(n) end
		-- Undercut but not worth chasing: after the rest, in grey, with why.
		if n.kind == "undercut_hold" then hold[#hold + 1] = T.UndercutLine(n, GREY) end
	end
	for _, l in ipairs(hold) do notices[#notices + 1] = l end
	p.notices:Fill(notices, data() and ns.T("Nessuno vende sotto le tue aste.", "No auction of yours is undercut.")
		or ns.T("Alla casa d'aste, scheda Aste: un'etichetta rossa dice chi vende sotto di te.", "At the auction house, Auctions tab: a red label says who sells below you."))
end

-- ---------------------------------------------------------------- services
-- The enchanting business at a glance. Left, the requests now: the panel's
-- rows (Services.lua's S.NewRow and S.FillRow: the same data, Rispondi and
-- right-click menu), what the addon is doing when there is none, the
-- session's path under them. Right, this week's counts from the demand
-- (no verdict: the app gives one), then your last services, one summary
-- line and the panel's «Cerco un incantamento».

local ORANGE = "|cffff9933"

-- Where it sits in the pane (T.SERVICES: the tests check it fits the pane
-- at the terminal's size): the requests' column at x, w; the right one at
-- rx, rw; eight rows of two lines; the week's seven rows, the services'
-- five, the summary (two lines at most) and the buyer's button.
local SV = { x = 16, w = 392, rx = 424, rw = 320, rowTop = -44, rowH = 36, rows = 8, weekTop = -8, weekRows = 7, logTop = -176, logRows = 5 }
SV.funnelTop = SV.rowTop - SV.rows * SV.rowH - 2
SV.summaryTop = SV.logTop - 20 - SV.logRows * 20 - 4
SV.buyerTop = SV.summaryTop - 30
SV.bottom = math.min(SV.funnelTop - 14, SV.buyerTop - 22)
SV.paneW, SV.paneH = W - 20, PANE_H
T.SERVICES = SV

-- Sentences on hover, the first as the title.
local function showTip(owner, lines)
	if not (GameTooltip and type(lines) == "table" and lines[1]) then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	for i, line in ipairs(lines) do
		if i == 1 then GameTooltip:AddLine(tostring(line), GOLD[1], GOLD[2], GOLD[3]) else GameTooltip:AddLine(tostring(line), 1, 1, 1, true) end
	end
	GameTooltip:Show()
end
local function hideTip() if GameTooltip then GameTooltip:Hide() end end

-- The line over the requests: how many, else what the addon is doing.
function T.ServicesStatus(n)
	local S = ns.Services
	if n == 1 then return ns.T("1 richiesta negli ultimi 15 minuti · clic destro: il resto", "1 request in the last 15 minutes · right-click: the rest") end
	if n > 1 then return string.format(ns.T("%d richieste negli ultimi 15 minuti · clic destro: il resto", "%d requests in the last 15 minutes · right-click: the rest"), n) end
	if not S.Enchanter() then
		return ns.T("Questo personaggio non incanta: usa «Cerco un incantamento».", "This character doesn't enchant: use «Looking for an enchant».")
	end
	if S.Listening() then
		return ns.T("In ascolto: Trade e sussurri. Ti avviso quando qualcuno chiede un incantamento che sai fare.",
			"Listening: Trade and whispers. I'll let you know when someone asks for an enchant you can make.")
	end
	return ns.T("Non in ascolto: in città le richieste arrivano qui.", "Not listening: in a city, requests show up here.")
end

-- «Questa settimana»: the listening hours, the requests counted, the
-- enchants asked most (those the character cannot make marked). `w`:
-- S.Week. Nothing when nothing was counted.
function T.WeekLines(w)
	local S = ns.Services
	local lines = {}
	if w.l == 0 and w.n == 0 then return lines end
	local when = w.previous and ns.T("la settimana scorsa", "last week") or ns.T("questa settimana", "this week")
	local listen = { ns.T("Ore di ascolto", "Listening hours"),
		ns.T("Il tempo in cui questo personaggio era in città o in una locanda con la chat leggibile: solo allora le richieste si contano.",
			"The time this character rested in a city or an inn with chat readable: only then are requests counted.") }
	if w.previous then
		local n = w.current.n
		local asks = n == 1 and ns.T("1 richiesta contata", "1 request counted") or string.format(ns.T("%d richieste contate", "%d requests counted"), n)
		listen[#listen + 1] = string.format(ns.T("Questa settimana è quasi vuota (%s, %s): qui c'è la scorsa.", "This week is nearly empty (%s, %s): this is last week's."),
			S.Duration(w.current.l), asks)
	end
	lines[1] = { ns.T("Ore di ascolto", "Listening hours"), S.Duration(w.l), nil, listen }
	lines[2] = { string.format(ns.T("Richieste contate: %d", "Requests counted: %d"), w.n), string.format(ns.T("le sai fare %d · generiche %d", "you can make %d · generic %d"), w.k, w.g), nil, {
		string.format(ns.T("Richieste contate: %d", "Requests counted: %d"), w.n),
		string.format(ns.T("Per incantamenti che sai fare: %d", "For enchants you can make: %d"), w.k),
		string.format(ns.T("Per incantamenti che non sai fare: %d", "For enchants you can't make: %d"), w.x),
		string.format(ns.T("Generiche (cercano un incantatore): %d", "Generic (looking for an enchanter): %d"), w.g),
		string.format(ns.T("Non lette (un incantamento senza nome, una domanda): %d", "Not read (an enchant with no name, a question): %d"), w.u),
		ns.T("La stessa richiesta dello stesso giocatore conta una volta in 5 minuti; nessun nome è tenuto.", "The same player's same request counts once in 5 minutes; no name is kept."),
	} }
	for _, e in ipairs(w.top) do
		local times = e.n == 1 and ns.T("1 volta", "once") or string.format(ns.T("%d volte", "%d times"), e.n)
		lines[#lines + 1] = { e.label, "×" .. e.n .. (e.known and "" or (" · " .. ORANGE .. ns.T("non la sai fare", "you can't make it") .. "|r")), nil, {
			e.label, string.format(ns.T("Chiesta %s %s.", "Asked %s %s."), times, when),
			e.known and ns.T("La sai fare: chi la chiede compare tra le richieste, con Rispondi.", "You can make it: who asks for it shows among the requests, with Reply.")
				or ns.T("Non la sai fare: chi la chiede non compare tra le richieste.", "You can't make it: who asks for it does not show among the requests."),
		} }
	end
	return lines
end

-- «I tuoi servizi»: the last ones, when, the enchant, what came in and the
-- tip (the items given as a tip included); one logged as presumed is
-- marked «da confermare». A right click confirms one, corrects it or takes
-- it off the log (Services.lua's menu). `s`: S.ServiceSummary.
function T.ServiceLogLines(s)
	local S = ns.Services
	local lines = {}
	for _, e in ipairs(s.last) do
		local name = S.Readable(e.e or "?")
		local tip = tonumber(e.t) and (" · " .. ns.T("mancia ", "tip ") .. ns.Signed(e.t)) or ""
		local lead = S.Ago(e.at) .. " · "
		local hover = { name, S.Ago(e.at), S.ServiceLine(e) }
		if e.presumed then
			lead = lead .. ORANGE .. ns.T("da confermare", "to confirm") .. "|r · "
			hover[#hover + 1] = ns.T("Da confermare: entrambi avete accettato, ma lo scambio non ha mosso denaro e il gioco non ha detto che si è concluso. Non conta nei totali finché non lo confermi.",
				"To confirm: you both accepted, but the trade moved no money and the game did not say it completed. It counts in no total until you confirm it.")
			hover[#hover + 1] = ns.T("Clic destro: «Confermato», «I materiali erano del cliente» o «Togli dal registro».",
				"Right click: «Confirmed», «The materials were the client's» or «Remove from the log».")
		else
			hover[#hover + 1] = ns.T("Clic destro: «I materiali erano del cliente» o «Togli dal registro».",
				"Right click: «The materials were the client's» or «Remove from the log».")
		end
		lines[#lines + 1] = { lead .. S.ShortName(name), ns.Coins(tonumber(e.m) or 0) .. tip, nil, hover,
			nil, function(b) S.OpenServiceMenu(e, b) end }
	end
	return lines
end

-- The summary line: «Servizi: 2 questa settimana, 12 in tutto (+ 2 da
-- confermare) · ricevuti 24g · mancia mediana +50s» (the median from three
-- services, S.TipMedian: the reply's rule), and its tooltip. The figures
-- count the confirmed services; the presumed ones are said apart.
function T.ServiceSummaryText(s)
	local median = s.median and string.format(ns.T("mancia mediana %s", "median tip %s"), ns.Signed(s.median)) or ns.T("mancia mediana: da 3 servizi", "median tip: from 3 services")
	local pending = (tonumber(s.p) or 0) > 0 and string.format(ns.T(" (+ %d da confermare)", " (+ %d to confirm)"), s.p) or ""
	return string.format(ns.T("Servizi: %d questa settimana, %d in tutto%s · ricevuti %s · %s", "Services: %d this week, %d in all%s · received %s · %s"), s.week, s.n, pending, ns.Coins(s.m), median)
end
function T.ServiceSummaryTip(s)
	local tvn = tonumber(s.tvn) or 0
	local items = (tvn == 1 and string.format(ns.T("Mancia in oggetti: %s (1 servizio).", "Tip in items: %s (1 service)."), ns.Coins(s.tv)))
		or (tvn > 1 and string.format(ns.T("Mancia in oggetti: %s (%d servizi).", "Tip in items: %s (%d services)."), ns.Coins(s.tv), tvn)) or nil
	local out = { ns.T("I tuoi servizi", "Your services"),
		string.format(ns.T("Questa settimana: %d, ricevuti %s.", "This week: %d, received %s."), s.week, ns.Coins(s.weekM)),
		string.format(ns.T("In tutto: %d, ricevuti %s.", "In all: %d, received %s."), s.n, ns.Coins(s.m)),
		items or ns.T("Mancia in oggetti: nessuna.", "Tip in items: none."),
		ns.T("Mancia mediana: metà delle tue mance sta sopra, metà sotto. Dai 3 servizi, quando è sopra zero, la risposta la dice «mancia (di solito …)».",
			"Median tip: half your tips are above it, half below. From 3 services, when it is above zero, the reply says «tip (usually …)»."),
		ns.T("Un servizio si registra da solo: uno scambio concluso con l'incantamento sull'oggetto, con gli scambi con lo stesso giocatore dei 20 minuti prima (i materiali) e dei 10 dopo (il pagamento, anche un oggetto). Concluso: il messaggio del gioco, o il denaro visto arrivare. Mai il nome dell'altro giocatore.",
			"A service is logged by itself: a trade completed with the enchant on the item, with the trades with the same player of the 20 minutes before (the materials) and the 10 after (the payment, an item too). Completed: the game's message, or the money seen to arrive. Never the other player's name.") }
	local p = tonumber(s.p) or 0
	if p > 0 then
		table.insert(out, 4, string.format(ns.T("Da confermare: %d (ricevuti %s), fuori da queste cifre: scambi accettati da entrambi che non hanno mosso denaro, senza il messaggio del gioco. Clic destro su uno: «Confermato».",
			"To confirm: %d (received %s), left out of these figures: trades you both accepted that moved no money, without the game's message. Right click on one: «Confirmed»."), p, ns.Coins(tonumber(s.pm) or 0)))
	end
	return out
end

local function buildServices(p)
	local S = ns.Services
	if not S then return end
	-- Left: the requests now.
	p.title = text(p, "GameFontNormalSmall", SV.w - 110)
	p.title:SetPoint("TOPLEFT", p, "TOPLEFT", SV.x, -8)
	p.title:SetText(ns.Upper(ns.T("Richieste adesso", "Requests now")))
	p.title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
	p.more = text(p, "GameFontDisableSmall", 100, "RIGHT")
	p.more:SetPoint("TOPLEFT", p, "TOPLEFT", SV.x + SV.w - 100, -8)
	hairline(p, SV.x, -22, SV.w)
	-- What the addon is doing while there is no request: up to three lines.
	p.status = text(p, "GameFontDisableSmall", SV.w)
	p.status:SetPoint("TOPLEFT", p, "TOPLEFT", SV.x, -28)
	if p.status.SetWordWrap then p.status:SetWordWrap(true) end
	if p.status.SetMaxLines then p.status:SetMaxLines(3) end
	p.rows = {}
	for i = 1, SV.rows do
		local b = S.NewRow(p, SV.w, { compact = true })
		b:SetPoint("TOPLEFT", p, "TOPLEFT", SV.x, SV.rowTop - (i - 1) * SV.rowH)
		-- (the terminal closes the row's menu when it hides)
		b.terminal = true
		b:Hide()
		p.rows[i] = b
	end
	-- The session's path, as under the panel's rows.
	p.funnel = CreateFrame("Button", nil, p)
	p.funnel:SetSize(SV.w, 14)
	p.funnel:SetPoint("TOPLEFT", p, "TOPLEFT", SV.x, SV.funnelTop)
	p.funnel.text = text(p.funnel, "GameFontDisableSmall", SV.w - 4)
	p.funnel.text:SetPoint("LEFT", p.funnel, "LEFT", 2, 0)
	p.funnel:SetScript("OnEnter", function(self) ns.Safe(function() showTip(self, S.FunnelTip()) end) end)
	p.funnel:SetScript("OnLeave", hideTip)
	-- The wheel scrolls past eight requests.
	if p.EnableMouseWheel then p:EnableMouseWheel(true) end
	p:SetScript("OnMouseWheel", function(_, delta) ns.Safe(T.ScrollServices, delta) end)
	-- Right: this week, your services.
	p.week = column(p, ns.T("Questa settimana", "This week"), SV.rx, SV.weekTop, SV.rw, SV.weekRows, 150)
	p.log = column(p, ns.T("I tuoi servizi", "Your services"), SV.rx, SV.logTop, SV.rw, SV.logRows, 110)
	-- (the terminal closes a service's menu when it hides)
	for _, b in ipairs(p.log.rows) do b.terminal = true end
	p.summary = CreateFrame("Button", nil, p)
	p.summary:SetSize(SV.rw, 28)
	p.summary:SetPoint("TOPLEFT", p, "TOPLEFT", SV.rx, SV.summaryTop)
	p.summary.text = text(p.summary, "GameFontHighlightSmall", SV.rw - 4)
	p.summary.text:SetPoint("TOPLEFT", p.summary, "TOPLEFT", 2, 0)
	if p.summary.text.SetWordWrap then p.summary.text:SetWordWrap(true) end
	if p.summary.text.SetMaxLines then p.summary.text:SetMaxLines(2) end
	p.summary.tip = false
	p.summary:SetScript("OnEnter", function(self) if self.tip then showTip(self, self.tip) end end)
	p.summary:SetScript("OnLeave", hideTip)
	-- The panel's buyer's tab: an enchant to ask for, for any character.
	p.buyer = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
	p.buyer:SetSize(200, 22)
	p.buyer:SetPoint("TOPLEFT", p, "TOPLEFT", SV.rx, SV.buyerTop)
	p.buyer:SetText(ns.T("Cerco un incantamento", "Looking for an enchant"))
	p.buyer:SetScript("OnClick", function() ns.Safe(S.Show, "buyer") end)
	p.buyer:SetScript("OnEnter", function(self)
		showTip(self, { ns.T("Cerco un incantamento", "Looking for an enchant"),
			ns.T("Apre il pannello delle richieste sulla scheda «Cerco un incantamento»: cosa costa un incantamento oggi, chi lo offre e la richiesta pronta per Commercio.",
				"Opens the requests panel on its «Looking for an enchant» tab: what an enchant costs today, who offers it and a request ready for Trade.") })
	end)
	p.buyer:SetScript("OnLeave", hideTip)
end

local function fillServices(p)
	local S = ns.Services
	if not (S and p.rows) then return end
	local rows = S.Active()
	T.servicesOffset = math.max(0, math.min(T.servicesOffset or 0, #rows - SV.rows))
	p.status:SetText(T.ServicesStatus(#rows))
	local memo = {}
	for i, b in ipairs(p.rows) do S.FillRow(b, rows[T.servicesOffset + i], memo) end
	p.more:SetText(#rows > SV.rows and string.format(ns.T("%d-%d di %d", "%d-%d of %d"), T.servicesOffset + 1, math.min(#rows, T.servicesOffset + SV.rows), #rows) or "")
	local foot = S.FooterText()
	p.funnel.text:SetText(foot or "")
	if foot then p.funnel:Show() else p.funnel:Hide() end
	p.title:SetText(ns.Upper(ns.T("Richieste adesso", "Requests now")))
	-- An empty block: a short grey line, the whole sentence on hover.
	local function empty(short, tip) return { { GREY .. short .. "|r", "", nil, tip } } end
	local week = S.Week()
	local lines = T.WeekLines(week)
	p.week:SetTitle(week.previous and ns.T("La settimana scorsa", "Last week") or ns.T("Questa settimana", "This week"))
	p.week:Fill(#lines > 0 and lines or empty(ns.T("Niente contato ancora", "Nothing counted yet"), { ns.T("Niente contato ancora", "Nothing counted yet"),
		ns.T("Le richieste si contano mentre questo personaggio è in città o in una locanda con la chat leggibile.",
			"Requests are counted while this character rests in a city or an inn with chat readable.") }))
	local s = S.ServiceSummary(SV.logRows)
	lines = T.ServiceLogLines(s)
	p.log:SetTitle(ns.T("I tuoi servizi", "Your services"))
	p.log:Fill(#lines > 0 and lines or empty(ns.T("Nessun servizio ancora", "No service yet"), { ns.T("Nessun servizio ancora", "No service yet"),
		ns.T("Uno scambio concluso con l'incantamento sull'oggetto si registra da solo.", "A trade completed with the enchant on the item is logged by itself.") }))
	p.summary.text:SetText(T.ServiceSummaryText(s))
	p.summary.tip = T.ServiceSummaryTip(s)
end

-- The wheel over the Services tab.
function T.ScrollServices(delta)
	T.servicesOffset = (T.servicesOffset or 0) - (tonumber(delta) or 0)
	T.Refresh()
end

-- The requests' menu (Services.lua's) goes with the terminal when it was
-- opened from one of its rows.
function T.CloseMenu()
	local S = ns.Services
	local p = S and S.pick
	if p and type(p.anchor) == "table" and rawget(p.anchor, "terminal") then S.ClosePick() end
end

-- The requests changed, or 20 seconds went by (S.OnChange): the Services
-- tab is drawn again; Today only when its line's number changed.
function T.OnServices()
	local f = T.frame
	if not (f and f:IsShown()) or T.IsMini() then return end
	local S = ns.Services
	if T.tab == "services" or (T.tab == "today" and #S.ToFulfil() ~= (T.todayRequests or 0)) then
		if ns.Debounce then ns.Debounce("terminal", 0.5, T.Refresh) else T.Refresh() end
	end
end

-- ---------------------------------------------------------------- commands
-- Every command as a button, under the headings of /ac help all
-- (Commands.lua ns.COMMAND_GROUPS): its name, the command written small
-- under it, what it does on hover. A switch shows whether it is on and
-- flips by its own command; a command that takes words has a small box
-- (and, for a few, a short list to pick from). What it answers shows in
-- the result's window beside the buttons (Results.lua), never in the
-- chat. A wide terminal has the buttons on the left and the results on
-- the right; a narrow one the buttons above and the results under them.

-- A button's height (one with a box: argH), the gap between buttons, the
-- narrowest a button gets before the row holds one fewer, a heading's
-- height, and the pane's width from which the results go beside the
-- buttons rather than under them.
local CMD = { cellH = 34, argH = 54, gap = 6, minCell = 148, head = 22, wide = 700 }
T.COMMANDS = CMD

-- What a button says on hover: its name, what it does, how a click works
-- for it, the command to type.
function T.CommandTip(e)
	local lines = { ns.T(e.label[1], e.label[2]) }
	local body = e.tipFn and e.tipFn() or (e.tip and ns.T(e.tip[1], e.tip[2]))
	if body then lines[#lines + 1] = body end
	if e.arg then
		lines[#lines + 1] = e.arg.optional and ns.T("Scrivi nel riquadro e premi Invio (o Vai); vuoto, un clic lo esegue così.", "Type in the box and press Enter (or Go); empty, a click runs it as it is.")
			or ns.T("Scrivi nel riquadro e premi Invio (o Vai).", "Type in the box and press Enter (or Go).")
	elseif e.on then
		lines[#lines + 1] = ns.T("Clic: acceso o spento, come le opzioni.", "Click: on or off, as in the options.")
	end
	lines[#lines + 1] = GREY .. "/ac " .. (e.usage and ns.T(e.usage[1], e.usage[2]) or e.cmd) .. "|r"
	return lines
end

-- Runs a command as a click on its button: its answer to the results,
-- never the chat; the buttons then show the switches as they are now.
function T.RunCommand(cmd)
	local R = ns.Results
	if R then R.Run(cmd) elseif ns.Command then ns.Command(cmd) end
	if T.frame and T.frame:IsShown() and T.tab == "commands" then T.Refresh() end
end

-- A button with a box: its words, else (when it may run without) the
-- command alone, else the box to type in.
function T.RunArg(b)
	local e = b.e
	local words = b.input and b.input:GetText() or ""
	words = words:gsub("^%s+", ""):gsub("%s+$", "")
	if b.input and b.input.ClearFocus then b.input:ClearFocus() end
	if words ~= "" then
		T.RunCommand(e.cmd .. " " .. words)
	elseif e.arg and e.arg.optional or e.bare then
		T.RunCommand(e.cmd)
	elseif b.input then
		b.input:SetFocus()
		return false
	end
	return true
end

local function commandCell(parent, e, n)
	local b = CreateFrame("Button", nil, parent, BACKDROP)
	surface(b, SURFACE, HAIRLINE)
	b.e = e
	b.kind = (e.arg and "arg") or (e.picks and "pick") or (e.on and "toggle") or "run"
	-- (false, not nil: a part a button lacks is never read as there)
	b.input, b.go, b.hint, b.chips = false, false, false, false
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints(b)
	hl:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 0.08)
	b.label = text(b, "GameFontHighlightSmall", 120)
	b.label:SetPoint("TOPLEFT", b, "TOPLEFT", 8, -5)
	b.label:SetText(ns.T(e.label[1], e.label[2]))
	b.cmd = text(b, "GameFontDisableSmall", 120)
	b.cmd:SetPoint("TOPLEFT", b, "TOPLEFT", 8, -19)
	b.cmd:SetText("/ac " .. (e.usage and ns.T(e.usage[1], e.usage[2]) or e.cmd))
	-- A switch's state, a setting's value, the choice of a short list:
	-- beside the command, so the name keeps the whole width.
	b.state = text(b, "GameFontDisableSmall", 60, "RIGHT")
	b.state:SetPoint("TOPRIGHT", b, "TOPRIGHT", -8, -19)
	if e.arg then
		b.input = CreateFrame("EditBox", "AzerothCapitalCommandInput" .. n, b, "InputBoxTemplate")
		b.input:SetSize(120, 20)
		b.input:SetAutoFocus(false)
		b.input:SetScript("OnEnterPressed", function() ns.Safe(T.RunArg, b) end)
		b.input:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
		b.hint = text(b, "GameFontDisableSmall", 120)
		b.hint:SetPoint("LEFT", b.input, "LEFT", 2, 0)
		b.hint:SetText(ns.T(e.arg.hint[1], e.arg.hint[2]))
		-- The hint stays in the empty box only.
		b.input:SetScript("OnTextChanged", function(self) if (self:GetText() or "") == "" then b.hint:Show() else b.hint:Hide() end end)
		b.go = CreateFrame("Button", nil, b, "UIPanelButtonTemplate")
		b.go:SetSize(40, 20)
		b.go:SetText(ns.T("Vai", "Go"))
		b.go:SetScript("OnClick", function() ns.Safe(T.RunArg, b) end)
	end
	if e.picks then
		b.chips = {}
		for i, pk in ipairs(e.picks) do
			local c = CreateFrame("Button", nil, b, "UIPanelButtonTemplate")
			local label = ns.T(pk[2][1], pk[2][2])
			c.width = math.max(30, ns.Results.Chars(label) * 7 + 16)
			c:SetSize(c.width, 18)
			c:SetText(label)
			c.word = pk[1]
			c:SetScript("OnClick", function() ns.Safe(T.RunCommand, e.cmd .. " " .. pk[1]) end)
			c:SetScript("OnEnter", function(self) showTip(self, T.CommandTip(e)) end)
			c:SetScript("OnLeave", hideTip)
			b.chips[i] = c
		end
	end
	b:SetScript("OnClick", function(self)
		local kind = self.kind
		if kind == "arg" or (kind == "pick" and e.bare) then ns.Safe(T.RunArg, self)
		elseif kind ~= "pick" then ns.Safe(T.RunCommand, e.cmd) end
	end)
	b:SetScript("OnEnter", function(self) showTip(self, T.CommandTip(e)) end)
	b:SetScript("OnLeave", hideTip)
	return b
end

-- Where a button's parts sit at its width: the box and its Go button on
-- the second line, the short list on the line after (or beside the name
-- when there is no box).
local function placeCell(b, width)
	b:SetWidth(width)
	local stateW = (b.kind == "toggle" or b.e.value or b.e.state) and 64 or 0
	b.label:SetWidth(math.max(40, width - 16))
	b.cmd:SetWidth(math.max(40, width - 16 - stateW))
	local h = CMD.cellH
	if b.input then
		b.input:ClearAllPoints()
		b.input:SetPoint("TOPLEFT", b, "TOPLEFT", 14, -32)
		b.input:SetWidth(math.max(60, width - 14 - 8 - 46))
		b.hint:SetWidth(math.max(40, width - 80))
		b.go:ClearAllPoints()
		b.go:SetPoint("TOPRIGHT", b, "TOPRIGHT", -6, -32)
		h = CMD.argH
	end
	if b.chips then
		local x, y = 8, b.input and -56 or -34
		for _, c in ipairs(b.chips) do
			if x + c.width > width - 6 then x, y = 8, y - 20 end
			c:ClearAllPoints()
			c:SetPoint("TOPLEFT", b, "TOPLEFT", x, y)
			x = x + c.width + 4
		end
		h = -y + 22
	end
	b:SetHeight(h)
	b.h = h
	return h
end

local function buildCommands(p)
	local groups = ns.COMMAND_GROUPS or {}
	p.list = CreateFrame("ScrollFrame", "AzerothCapitalCommandList", p, "UIPanelScrollFrameTemplate")
	p.content = CreateFrame("Frame", nil, p.list)
	p.content:SetSize(300, 200)
	p.list:SetScrollChild(p.content)
	p.heads, p.cells = {}, {}
	local n = 0
	for gi, g in ipairs(groups) do
		local head = text(p.content, "GameFontNormalSmall", 200)
		head:SetText(ns.Upper(ns.T(g.label[1], g.label[2])))
		head:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
		local hair = p.content:CreateTexture(nil, "ARTWORK")
		hair:SetColorTexture(HAIRLINE[1], HAIRLINE[2], HAIRLINE[3], HAIRLINE[4])
		hair:SetHeight(1)
		p.heads[gi] = { text = head, hair = hair, group = g }
		for _, e in ipairs(g.items) do
			n = n + 1
			local b = commandCell(p.content, e, n)
			b.group = gi
			p.cells[#p.cells + 1] = b
		end
	end
	p.viewer = ns.Results.NewViewer(p, "AzerothCapitalCommandResult")
end

-- The Commands tab at the pane's size: wide, the buttons on the left (two
-- or three to a row) and the results on the right; narrow, the buttons
-- above, the results under them. Within each heading the plain buttons
-- flow first, then those with a box or a list, a row each.
function T.LayoutCommands(p, w, h)
	local wide = w >= CMD.wide
	local listW, listH
	local vx, vy, vw, vh
	if wide then
		listW = math.max(300, math.min(460, math.floor(w * 0.42)))
		listH = h - 8
		vx, vy = 8 + listW + 14, -4
		vw, vh = w - vx - 8, h - 8
	else
		listW = w - 16
		listH = math.floor((h - 8) * 0.5)
		vx, vy = 8, -4 - listH - 10
		vw, vh = w - 16, h - 8 - listH - 10
	end
	p.layout = wide and "wide" or "narrow"
	-- (the list's scroll bar takes 22 on its right)
	local cw = listW - 26
	p.list:ClearAllPoints()
	p.list:SetPoint("TOPLEFT", p, "TOPLEFT", 8, -4)
	p.list:SetSize(cw, listH)
	p.listBox = { x = 8, y = -4, w = listW, h = listH }
	local cols = math.max(1, math.floor((cw + CMD.gap) / (CMD.minCell + CMD.gap)))
	local cellW = math.floor((cw - (cols - 1) * CMD.gap) / cols)
	p.cols, p.cellW = cols, cellW
	local y = 0
	for gi, head in ipairs(p.heads) do
		head.text:ClearAllPoints()
		head.text:SetPoint("TOPLEFT", p.content, "TOPLEFT", 2, y - 4)
		head.text:SetWidth(cw - 4)
		head.hair:ClearAllPoints()
		head.hair:SetPoint("TOPLEFT", p.content, "TOPLEFT", 0, y - 18)
		head.hair:SetWidth(cw)
		y = y - CMD.head
		local col = 0
		for pass = 1, 2 do
			for _, b in ipairs(p.cells) do
				local small = b.kind == "run" or b.kind == "toggle"
				if b.group == gi and ((pass == 1) == small) then
					if small then
						placeCell(b, cellW)
						b:ClearAllPoints()
						b:SetPoint("TOPLEFT", p.content, "TOPLEFT", col * (cellW + CMD.gap), y)
						b.x, b.y = col * (cellW + CMD.gap), y
						col = col + 1
						if col == cols then col, y = 0, y - CMD.cellH - CMD.gap end
					else
						if col > 0 then col, y = 0, y - CMD.cellH - CMD.gap end
						local ch = placeCell(b, cw)
						b:ClearAllPoints()
						b:SetPoint("TOPLEFT", p.content, "TOPLEFT", 0, y)
						b.x, b.y = 0, y
						y = y - ch - CMD.gap
					end
				end
			end
		end
		if col > 0 then y = y - CMD.cellH - CMD.gap end
		y = y - 6
	end
	p.content:SetSize(cw, -y)
	p.contentH = -y
	p.viewer:Place(vx, vy, vw, vh)
end

-- The buttons as things are now: each switch on or off, a setting's value,
-- the choice of a short list; the result chosen in the history.
local function fillCommands(p)
	for _, b in ipairs(p.cells) do
		local e = b.e
		if e.on then
			local ok, on = pcall(e.on)
			b.on = ok and on == true
			b.state:SetText(b.on and (GREEN .. ns.T("acceso", "on") .. "|r") or (GREY .. ns.T("spento", "off") .. "|r"))
		elseif e.value then
			local ok, v = pcall(e.value)
			b.state:SetText(ok and v and (GOLD_TEXT .. tostring(v) .. "|r") or "")
		elseif e.state then
			local ok, chosen = pcall(e.state)
			chosen = ok and chosen or nil
			local said
			for i, c in ipairs(b.chips or {}) do
				c.chosen = c.word == chosen
				if c.chosen then said = ns.T(e.picks[i][2][1], e.picks[i][2][2]) end
				if c.chosen and c.LockHighlight then c:LockHighlight() elseif c.UnlockHighlight then c:UnlockHighlight() end
			end
			b.state:SetText(said and (GOLD_TEXT .. said .. "|r") or "")
		end
	end
	p.viewer:Render()
end

-- A tab's button shows only where it has something for this character:
-- Services for an enchanter, Vendor flip (VendorUI.lua) once a scan found
-- one. The commands open them all the same (/ac services, /ac vendor), and
-- the button of the tab open stays while it is.
T.SHOWN = {
	services = function() local S = ns.Services return S and S.Enchanter and S.Enchanter() and true or false end,
}

-- `layout`: how a tab reflows at the pane's width and height (without
-- one, it is drawn at its first size and scaled down to fit: T.Layout).
local TABS = {
	{ id = "today", label = { "Oggi", "Today" }, build = buildToday, fill = fillToday, layout = T.LayoutToday },
	{ id = "market", label = { "Mercato", "Market" }, build = buildMarket, fill = fillMarket, layout = T.LayoutMarket },
	{ id = "production", label = { "Produzione", "Production" }, build = buildProduction, fill = fillProduction, layout = T.LayoutProduction },
	{ id = "sell", label = { "Vendi", "Sell" }, build = buildSell, fill = fillSell, layout = T.LayoutSell },
	{ id = "services", label = { "Servizi", "Services" }, build = buildServices, fill = fillServices },
	{ id = "commands", label = { "Comandi", "Commands" }, build = buildCommands, fill = fillCommands, layout = T.LayoutCommands },
}
T.TABS = TABS

-- ------------------------------------------------------------------ window

-- A tab: its label, gold and underlined when chosen. The tabs shown share
-- the room left of the Options button: 104 wide while that fits, narrower
-- (in a smaller font under 84) as more show or the terminal narrows, so
-- all seven fit even at its smallest (T.TabMetrics).
local TAB_W, TAB_STEP = 104, 108
T.TAB_W, T.TAB_STEP = TAB_W, TAB_STEP

-- The width of each of `n` tab buttons, and the step from one to the next,
-- in a terminal `width` wide.
function T.TabMetrics(width, n)
	local room = (tonumber(width) or W) - 14 - 96 - 14 - 8
	local step = math.max(40, math.min(TAB_STEP, math.floor(room / math.max(1, n or 1))))
	return step - 4, step
end

local function tabButton(f, label, x)
	local b = CreateFrame("Button", nil, f)
	b:SetSize(TAB_W, 26)
	b:SetPoint("TOPLEFT", f, "TOPLEFT", x, -34)
	b.label = text(b, "GameFontNormal", TAB_W, "CENTER")
	b.label:SetPoint("CENTER", b, "CENTER", 0, 1)
	b.label:SetText(label)
	b.underline = b:CreateTexture(nil, "ARTWORK")
	b.underline:SetColorTexture(GOLD[1], GOLD[2], GOLD[3], 1)
	b.underline:SetSize(TAB_W, 2)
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
	function b:SetTabWidth(width)
		self.width = width
		self:SetSize(width, 26)
		self.label:SetWidth(width)
		self.underline:SetSize(width, 2)
		self.small = width < 84 or nil
		self.label:SetFontObject(self.small and GameFontNormalSmall or GameFontNormal)
	end
	return b
end

-- Where the terminal was left (dragged by its title, or by its corner).
local function savePosition(f)
	local point, _, relative, x, y = f:GetPoint()
	if point and ns.db then ns.db.settings.terminalPos = { point, relative, x, y } end
end

-- ------------------------------------------------------------------- size
-- The terminal opens at the size the player dragged it to (its corner,
-- remembered for the account), else at one suited to the screen; never
-- smaller than T.MIN_W × T.MIN_H nor bigger than the screen. The options'
-- scale (80–130 %) applies as chosen unless the window would not fit at
-- it (a small screen, a large UI scale): then it is shrunk to fit.
T.MIN_W, T.MIN_H = 640, 420
-- The first size's ceiling: a very small UI scale would otherwise open a
-- window of tiny text across the whole screen.
T.FIRST_MAX_W, T.FIRST_MAX_H = 1400, 900

-- The room the screen gives, in UIParent's units (the UI scale already
-- applied), and the screen's physical lines when the client says them.
function T.Room()
	local P = UIParent
	local w = P and P.GetWidth and tonumber((P:GetWidth()))
	local h = P and P.GetHeight and tonumber((P:GetHeight()))
	if not (w and w > 0) and GetScreenWidth then w = tonumber((GetScreenWidth())) end
	if not (h and h > 0) and GetScreenHeight then h = tonumber((GetScreenHeight())) end
	if not (w and w > 0 and h and h > 0) then w, h = 1365, 768 end
	local lines
	if GetPhysicalScreenSize then
		local ok, _, physical = pcall(GetPhysicalScreenSize)
		lines = ok and tonumber(physical) or nil
	end
	return w, h, lines
end

-- The first size, from the room (sw × sh) and the screen's physical lines:
-- a share of the screen, smaller on a laptop's (under 900 lines: 1366 ×
-- 768), larger on a 1440p or 4K one; on a wide screen (21:9, 32:9) no
-- wider than 1.9 times its height; within the minimum and the ceiling.
function T.FirstSize(sw, sh, lines)
	local sx, sy = 0.6, 0.68
	if lines and lines < 900 then sx, sy = 0.54, 0.62
	elseif lines and lines >= 1440 then sx, sy = 0.66, 0.74 end
	local w = math.min(sw * sx, sh * sy * 1.9, T.FIRST_MAX_W)
	local h = math.min(sh * sy, T.FIRST_MAX_H)
	return math.max(T.MIN_W, math.floor(w + 0.5)), math.max(T.MIN_H, math.floor(h + 0.5))
end

-- The size to open at: the one remembered, else the first; within the
-- minimum and the screen.
function T.ChooseSize()
	local sw, sh, lines = T.Room()
	local saved = ns.db and ns.db.settings.terminalSize
	local w, h
	if type(saved) == "table" and tonumber(saved[1]) and tonumber(saved[2]) then
		w, h = tonumber(saved[1]), tonumber(saved[2])
	else
		w, h = T.FirstSize(sw, sh, lines)
	end
	w = math.max(T.MIN_W, math.min(math.floor(sw), math.floor(w + 0.5)))
	h = math.max(T.MIN_H, math.min(math.floor(sh), math.floor(h + 0.5)))
	return w, h
end

-- The scale the terminal is drawn at for w × h in a room sw × sh: the
-- options' own (80–130 %), or just what fits when the window would not
-- fit at it. Second value: the options' scale.
function T.FitScale(w, h, sw, sh)
	local want = math.max(0.8, math.min(1.3, tonumber(ns.db and ns.db.settings.terminalScale) or 1))
	local fit = math.min(sw / w, sh / h)
	return math.min(want, fit), want
end

-- The largest the terminal may be, in its own units: the screen, through
-- the effective scales (the terminal's own scale where the client does
-- not say them).
function T.MaxSize()
	local sw, sh = T.Room()
	local s = T.scale or 1
	local f = T.frame
	local pe = UIParent and UIParent.GetEffectiveScale and tonumber((UIParent:GetEffectiveScale()))
	local fe = f and f.GetEffectiveScale and tonumber((f:GetEffectiveScale()))
	if pe and fe and pe > 0 and fe > 0 then s = fe / pe end
	return math.max(T.MIN_W, math.floor(sw / s)), math.max(T.MIN_H, math.floor(sh / s))
end

-- What a drag of the corner allows: from the minimum to the screen.
function T.Bounds()
	local f = T.frame
	if not f then return end
	local maxW, maxH = T.MaxSize()
	T.bounds = { T.MIN_W, T.MIN_H, maxW, maxH }
	if f.SetResizeBounds then
		f:SetResizeBounds(T.MIN_W, T.MIN_H, maxW, maxH)
	else
		if f.SetMinResize then f:SetMinResize(T.MIN_W, T.MIN_H) end
		if f.SetMaxResize then f:SetMaxResize(maxW, maxH) end
	end
end

-- The terminal made w × h, within the minimum, the screen and what the
-- corner may reach at its scale, drawn at the scale that size takes (the
-- options', or what fits) and laid out again; `save`: remembered for the
-- account (the corner let go).
function T.Resize(w, h, save)
	local sw, sh = T.Room()
	local maxW, maxH = T.MaxSize()
	w = math.max(T.MIN_W, math.min(maxW, math.floor(sw), math.floor((tonumber(w) or W) + 0.5)))
	h = math.max(T.MIN_H, math.min(maxH, math.floor(sh), math.floor((tonumber(h) or H) + 0.5)))
	T.size = { w = w, h = h }
	if save and ns.db then ns.db.settings.terminalSize = { w, h } end
	local f = T.frame
	-- It holds secure buttons: in combat it is moved after the fight.
	if ns.InCombat() then
		T.later = true
		return w, h
	end
	T.ApplyScale()
	if f and not T.IsMini() then
		T.sizing = true
		f:SetSize(w, h)
		T.sizing = nil
		T.Layout()
	end
	return w, h
end

-- While the corner is dragged: the lists and the results follow.
function T.SizeChanged(width, height)
	if T.sizing or T.IsMini() or not T.size then return end
	width, height = tonumber(width), tonumber(height)
	if not (width and height) then return end
	if math.abs(width - T.size.w) < 1 and math.abs(height - T.size.h) < 1 then return end
	T.size = { w = math.floor(width + 0.5), h = math.floor(height + 0.5) }
	T.Layout()
	if ns.Debounce then ns.Debounce("terminalSize", 0.1, T.Refresh) else T.Refresh() end
end

-- The corner let go: the size kept, within its bounds, and where it is.
function T.EndSizing()
	local f = T.frame
	if not f then return end
	if f.StopMovingOrSizing then f:StopMovingOrSizing() end
	local width = f.GetWidth and tonumber((f:GetWidth())) or nil
	local height = f.GetHeight and tonumber((f:GetHeight())) or nil
	T.Resize(width or T.size.w, height or T.size.h, true)
	ns.Safe(savePosition, f)
	T.Refresh()
end

-- A pane at scale `s`, placed under the tabs and as big as the room left.
local function fitPane(pane, pw, ph, s)
	pane.fit = s
	if pane.SetScale then pane:SetScale(s) end
	pane:ClearAllPoints()
	pane:SetPoint("TOPLEFT", T.frame, "TOPLEFT", 10 / s, -70 / s)
	pane:SetSize(pw / s, ph / s)
	pane.w, pane.h = pw / s, ph / s
end

-- Everything placed again at the terminal's size: the header's rules, the
-- footer, the tabs, each pane. A tab with a layout of its own (Today,
-- Market, Production, Sell, Commands) reflows its lists with the room; the
-- others (Vendor flip, Services) are drawn at their first size, scaled
-- down when the pane is smaller.
function T.Layout()
	local f = T.frame
	if not (f and T.size) or T.IsMini() then return end
	if ns.InCombat() then
		T.later = true
		return
	end
	local w, h = T.size.w, T.size.h
	local pw, ph = w - 20, h - 112
	f.topRule:SetWidth(w - 24)
	f.bottomRule:SetWidth(w - 24)
	f.bottomRule:ClearAllPoints()
	f.bottomRule:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -(h - 32))
	f.footer:SetWidth(math.max(200, w - 240))
	T.LayoutTabs()
	for _, tab in ipairs(TABS) do
		local pane = T.panes[tab.id]
		if pane then
			if tab.layout then
				fitPane(pane, pw, ph, 1)
				ns.Safe(tab.layout, pane, pw, ph)
			else
				fitPane(pane, pw, ph, math.min(1, pw / SV.paneW, ph / SV.paneH))
			end
		end
	end
end

local function build()
	local f = CreateFrame("Frame", "AzerothCapitalTerminal", UIParent, BACKDROP)
	local w, h = T.ChooseSize()
	T.size = { w = w, h = h }
	f:SetSize(w, h)
	local pos = ns.db and ns.db.settings.terminalPos
	if type(pos) == "table" and type(pos[1]) == "string" then
		f:SetPoint(pos[1], UIParent, pos[2] or pos[1], tonumber(pos[3]) or 0, tonumber(pos[4]) or 0)
	else
		f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
	end
	f:SetFrameStrata("HIGH")
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	-- Its corner drags its size (T.Resize; the bounds: T.Bounds).
	if f.SetResizable then f:SetResizable(true) end
	f:SetScript("OnSizeChanged", function(_, width, height) ns.Safe(T.SizeChanged, width, height) end)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self) self:StartMoving() end)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		ns.Safe(savePosition, self)
	end)
	surface(f, CANVAS, EDGE)
	f:Hide()
	-- The requests' menu opened from the Services tab goes with it.
	f:SetScript("OnHide", function() ns.Safe(T.CloseMenu) end)
	-- Escape closes it, as the game's own windows.
	if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "AzerothCapitalTerminal") end
	-- Header: the name in gold, the market and the close button.
	local title = text(f, "GameFontNormalLarge", 260)
	title:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -10)
	title:SetText("AZEROTH CAPITAL")
	title:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
	f.market = text(f, "GameFontDisableSmall", 300, "RIGHT")
	f.market:SetPoint("TOPRIGHT", f, "TOPRIGHT", -62, -14)
	local close = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	close:SetPoint("TOPRIGHT", f, "TOPRIGHT", 2, 2)
	-- Fold the terminal to its title bar, today's number beside the name;
	-- the same button opens it again.
	f.mini = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.mini:SetSize(22, 20)
	f.mini:SetPoint("TOPRIGHT", f, "TOPRIGHT", -32, -6)
	f.mini:SetText("–")
	f.mini:SetScript("OnClick", function() ns.Safe(T.SetMini, not T.IsMini()) end)
	f.mini:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(T.IsMini() and ns.T("Apri il terminale", "Open the terminal") or ns.T("Riduci a una barra", "Fold to a bar"), 0.85, 0.72, 0.4)
		GameTooltip:Show()
	end)
	f.mini:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	f.miniText = text(f, "GameFontHighlight", MINI_W - 250)
	f.miniText:SetPoint("TOPLEFT", f, "TOPLEFT", 186, -12)
	f.miniText:Hide()
	-- The options page, one click away.
	f.options = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.options:SetSize(96, 20)
	f.options:SetPoint("TOPRIGHT", f, "TOPRIGHT", -14, -38)
	f.options:SetText(ns.T("Opzioni", "Options"))
	f.options:SetScript("OnClick", function() if ns.Options then ns.Safe(ns.Options.Open) end end)
	f.tabs, T.panes = {}, {}
	for i, tab in ipairs(TABS) do
		local b = tabButton(f, ns.T(tab.label[1], tab.label[2]), 14 + (i - 1) * TAB_STEP)
		b:SetScript("OnClick", function() ns.Safe(T.Select, tab.id) end)
		f.tabs[tab.id] = b
		local pane = CreateFrame("Frame", nil, f)
		pane:SetSize(w - 20, h - 112)
		pane:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -70)
		pane:Hide()
		tab.build(pane)
		T.panes[tab.id] = pane
	end
	-- What the folded bar leaves out.
	f.topRule, f.bottomRule = hairline(f, 12, -61, w - 24), hairline(f, 12, -(h - 32), w - 24)
	f.full = { f.market, f.options, f.topRule, f.bottomRule }
	for _, b in pairs(f.tabs) do f.full[#f.full + 1] = b end
	f.footer = text(f, "GameFontDisableSmall", w - 240)
	f.footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 12)
	-- Sync with the app: save and reload, then load what it prepared.
	f.sync = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.sync:SetSize(180, 22)
	f.sync:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -22, 6)
	f.sync:SetScript("OnClick", function() ns.Safe(ns.Sync) end)
	f.sync:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		if T.SyncState() == "app" then
			GameTooltip:AddLine(ns.T("App desktop gratuita (facoltativa)", "Free desktop app (optional)"), 0.85, 0.72, 0.4)
			GameTooltip:AddLine(ns.T("Aggiunge il piano del giorno, i dati della regione e gli avvisi a gioco chiuso. Senza app l'addon funziona lo stesso. Clic: il link da copiare.", "It adds the day's plan, the region's data and alerts while the game is closed. Without it the addon works all the same. Click: the link to copy."), 1, 1, 1, true)
		elseif T.SyncState() == "installed" then
			GameTooltip:AddLine(ns.T("Ricarica il gioco", "Reload the game"), 0.85, 0.72, 0.4)
			GameTooltip:AddLine(ns.T("Con l'app installata e aperta: ricarico il gioco e leggo i suoi dati.", "With the app installed and open: I reload the game and read its data."), 1, 1, 1, true)
		else
			GameTooltip:AddLine(ns.T("Sincronizza con l'app", "Sync with the app"), 0.85, 0.72, 0.4)
			GameTooltip:AddLine(ns.T("Il gioco passa i dati all'app solo quando salva. Il primo clic salva e ricarica; quando l'app ha preparato i dati nuovi, «Carica» (qui o nel Prossimo passo) li carica.", "The game hands its data to the app only when it saves. The first click saves and reloads; once the app has prepared the new data, “Load” (here or in Next step) loads it."), 1, 1, 1, true)
		end
		GameTooltip:Show()
	end)
	f.sync:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	f.full[#f.full + 1] = f.footer
	f.full[#f.full + 1] = f.sync
	-- The corner that drags the terminal's size.
	f.grip = CreateFrame("Button", nil, f)
	f.grip:SetSize(16, 16)
	f.grip:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -3, 3)
	f.grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
	f.grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
	f.grip:SetPushedTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Down")
	f.grip:SetScript("OnMouseDown", function(_, button)
		if button == "LeftButton" and f.StartSizing then f:StartSizing("BOTTOMRIGHT") end
	end)
	f.grip:SetScript("OnMouseUp", function() ns.Safe(T.EndSizing) end)
	f.grip:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(ns.T("Misura del terminale", "The terminal's size"), 0.85, 0.72, 0.4)
		GameTooltip:AddLine(ns.T("Trascina l'angolo: la misura resta per tutti i personaggi. /ac windows la rimette com'era.", "Drag the corner: the size stays for every character. /ac windows puts it back."), 1, 1, 1, true)
		GameTooltip:Show()
	end)
	f.grip:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	f.full[#f.full + 1] = f.grip
	T.frame = f
	T.ApplyScale()
	T.Layout()
	return f
end

-- Whether a tab's button shows (T.SHOWN; the tab open always does).
function T.TabShown(id)
	if id == T.tab then return true end
	local rule = T.SHOWN[id]
	if not rule then return true end
	local ok, on = pcall(rule)
	return ok and on == true
end

-- The buttons of the tabs shown, one after the other from the left, as
-- wide as the room shared among them allows.
function T.LayoutTabs()
	local f = T.frame
	if not (f and f.tabs) then return end
	local shown = {}
	for _, tab in ipairs(TABS) do
		local b = f.tabs[tab.id]
		if b then
			if T.TabShown(tab.id) then shown[#shown + 1] = b else b:Hide() end
		end
	end
	local tabW, step = T.TabMetrics(T.size and T.size.w or W, #shown)
	T.tabW, T.tabStep = tabW, step
	for i, b in ipairs(shown) do
		b:SetTabWidth(tabW)
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", f, "TOPLEFT", 14 + (i - 1) * step, -34)
		b:Show()
	end
end

function T.IsMini()
	return ns.db and ns.db.settings.terminalMini == true or false
end

-- The terminal folded to its title bar (today's number beside the name) or
-- open again, remembered between sessions. Its top left corner stays put:
-- the bar folds up, not to the middle of the screen.
function T.SetMini(on)
	local f = T.frame
	if not f then return end
	ns.db.settings.terminalMini = on and true or nil
	local left, top = f:GetLeft(), f:GetTop()
	if left and top then
		f:ClearAllPoints()
		f:SetPoint("TOPLEFT", UIParent, "BOTTOMLEFT", left, top)
		ns.Safe(savePosition, f)
	end
	local size = T.size or { w = W, h = H }
	T.sizing = true
	f:SetSize(on and MINI_W or size.w, on and MINI_H or size.h)
	T.sizing = nil
	for _, w in ipairs(f.full) do if on then w:Hide() else w:Show() end end
	if on then
		T.CloseMenu()
		for _, p in pairs(T.panes) do p:Hide() end
		f.miniText:Show()
	else
		f.miniText:Hide()
		T.Layout()
	end
	f.mini:SetText(on and "+" or "–")
	T.Refresh()
end

-- The size chosen in the options (80 % to 130 %), or less when the window
-- would not fit the screen at it; then what the corner may drag to.
function T.ApplyScale()
	local f = T.frame
	if not f then return end
	if ns.InCombat() then
		T.later = true
		return T.scale
	end
	local sw, sh = T.Room()
	local size = T.size or { w = W, h = H }
	T.scale = T.FitScale(size.w, size.h, sw, sh)
	if f.SetScale then f:SetScale(T.scale) end
	T.Bounds()
	return T.scale
end

-- /ac windows: the terminal back in the middle of the screen, at the size
-- suited to it (the size dragged is forgotten).
function T.ResetPlace()
	if ns.db then ns.db.settings.terminalSize = nil end
	local f = T.frame
	if not f then return end
	local w, h = T.ChooseSize()
	f:ClearAllPoints()
	f:SetPoint("CENTER", UIParent, "CENTER", 0, 40)
	T.size = { w = w, h = h }
	T.scale = nil
	T.Resize(w, h)
	if f:IsShown() then T.Refresh() end
end

-- What the button beside the footer does: "app" (no app data ever
-- loaded: the free app's link), "installed" (pressed once already: a
-- second press reloads for an app just installed), "load" (the app's new
-- data is ready), "sync".
function T.SyncState()
	local S = ns.Session
	if S and S.syncReady then return "load" end
	if data() or (S and S.SyncPending and S.SyncPending()) then return "sync" end
	if S and S.syncAsked and ns.Now() - S.syncAsked < 120 then return "installed" end
	return "app"
end

-- "Data from the app: 3 h ago · eu/normal/alliance · Data by Umbral Market"
function T.Footer()
	local d = data()
	if not d then
		local scan = ns.Scan and ns.Scan.AgeText()
		local app = ns.T("App gratuita (facoltativa): ", "Free app (optional): ") .. ns.APP_URL
		if scan then return string.format(ns.T("Senza app: prezzi dalla tua %s · %s", "Without the app: prices from your %s · %s"), scan, app) end
		return string.format(ns.T("Ancora nessun prezzo: apri la casa d'aste, li leggo in pochi secondi · %s", "No prices yet: open the auction house, I read them in a few seconds · %s"), app)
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
	-- Folded: only today's number beside the name.
	if T.IsMini() then
		local today = type(ns.Lists().today) == "table" and ns.Lists().today or nil
		f.miniText:SetText(today and (GOLD_TEXT .. T.Headline(today) .. "|r") or (GREY .. ns.T("Apri per il piano di oggi", "Open for today's plan") .. "|r"))
		return
	end
	T.LayoutTabs()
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
	local state = T.SyncState()
	f.sync:SetText((state == "load" and ns.T("Carica i dati nuovi", "Load the new data")) or (state == "app" and ns.T("App desktop gratuita", "Free desktop app"))
		or (state == "installed" and ns.T("Ricarica: app installata", "Reload: app installed")) or ns.T("Sincronizza con l'app", "Sync with the app"))
	f.market:SetText(d and tostring(d.market or "") or "")
	f.footer:SetText(T.Footer())
end

function T.Select(id)
	T.tab = id
	if id ~= "services" then T.CloseMenu() end
	T.Refresh()
end

-- The terminal open on one tab, unfolded (`/ac servizi`). False when it
-- cannot open (in combat).
function T.ShowTab(id)
	T.Show()
	if not (T.frame and T.frame:IsShown()) then return false end
	T.tab = id
	if T.IsMini() then T.SetMini(false) else T.Refresh() end
	return true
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
	local fresh = not T.frame
	T.frame = T.frame or build()
	T.frame:Show()
	if fresh and T.IsMini() then T.SetMini(true) else T.Refresh() end
end

function T.Toggle()
	if T.frame and T.frame:IsShown() then T.frame:Hide() return false end
	T.Show()
	return true
end

-- Key binding (Options → Keybindings → AddOns) and /click macros.
BINDING_NAME_AZEROTHCAPITAL_TERMINAL = ns.T("Apri o chiudi il terminale", "Open or close the terminal")
function AzerothCapital_Terminal() ns.Safe(T.Toggle) end

-- The screen changed (the UI scale, the game's window): the terminal
-- still fits it, its size within the new screen. What waited for the end
-- of a fight is done then.
local function refit()
	if not (T.frame and T.size) then return end
	if ns.InCombat() then
		T.later = true
		return
	end
	T.later = nil
	T.scale = nil
	T.Resize(T.size.w, T.size.h)
end
for _, event in ipairs({ "UI_SCALE_CHANGED", "DISPLAY_SIZE_CHANGED" }) do ns.On(event, refit) end
ns.On("PLAYER_REGEN_ENABLED", function() if T.later then ns.Safe(refit) end end)

-- Combat begins: the terminal closes (the game lets it, just before the
-- lockdown).
ns.On("PLAYER_REGEN_DISABLED", function() if T.frame and T.frame:IsShown() then T.frame:Hide() end end)

for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_MONEY", "AUCTION_HOUSE_CLOSED", "TRADE_SKILL_ITEM_CRAFTED_RESULT" }) do
	ns.On(event, function() if ns.Debounce then ns.Debounce("terminal", 0.5, T.Refresh) else T.Refresh() end end)
end

-- Today, the home, follows the news and where the player stands (its
-- Next line is the step of the place whose window is open).
local function refreshToday()
	if T.tab == "today" and T.frame and T.frame:IsShown() then
		if ns.Debounce then ns.Debounce("terminal", 0.5, T.Refresh) else T.Refresh() end
	end
end
if ns.News then ns.News.OnChange(refreshToday) end
for _, event in ipairs({ "AUCTION_HOUSE_SHOW", "MERCHANT_SHOW", "MERCHANT_CLOSED", "MAIL_SHOW", "MAIL_CLOSED", "BANKFRAME_OPENED", "BANKFRAME_CLOSED",
	"TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE" }) do
	ns.On(event, refreshToday)
end

-- The enchanting requests changed (Services.lua): the Services tab, and
-- Today's line.
if ns.Services and ns.Services.OnChange then ns.Services.OnChange(function() T.OnServices() end) end
