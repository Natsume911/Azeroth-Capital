-- Azeroth Capital — the terminal: one window in the game with what the app
-- and the addon worked out, so nothing needs the desktop while playing.
--   Today («Fammi fare oro» / «Make me gold»): the home, where the minimap
--          button's click leads. One line with the gold, the session's
--          gold and the prices' source and age; the one action now
--          (Home.lua H.Hero: where the player stands the guide's step,
--          Session.lua; else the best opportunity) with one big button that
--          does its first step; then every opportunity of every source in
--          one list ranked by the gold an hour of the player's time
--          (Home.lua H.Ranking), farm spots included, filtered by chips
--          (All · Farm · Craft · Trade), each row with its own button; the
--          news feed (News.lua) a chip of its own. The first time, before
--          any price, only the welcome's steps (Welcome.lua);
--   Market: any item (search by name or ID): prices, sales a day, a week of
--          prices as a chart, and what your plan says about it; the market's
--          move today and its most traded items;
--   Professions, two views: each profession of the character as a card
--          with its bar from 1 to 300, the stretch now, what a point costs,
--          what to learn next and where, a button that opens its window on
--          the recipe; then the planned crafts and the shopping list, with
--          what is done, and the stock for the next weekly reset;
--   Trade, two views: what your bags can post and at what price, the app's
--          advice on your stock, undercut auctions and who sells under them
--          (a click: a whisper to them in the chat box, written and sent by
--          you); the vendor flips (VendorUI.lua), once a scan has found one;
--   Services: for an enchanter, the enchanting requests now (the panel's
--          rows, Reply and menu: Services.lua), this week's counts and your
--          services;
--   Commands: every command as a button, under the headings of /ac help
--          all, and what each answers in a window beside them (Results.lua)
--          instead of the chat.
-- Its corner drags its size (remembered); the first time it opens at a
-- size suited to the screen, shrunk to fit where it would not (T.Room,
-- T.FirstSize, T.FitScale). The lists reflow with it. Its look is the style
-- chosen (Theme.lua: Obsidian or Classic).
-- It only shows: every action stays one click or key press of yours.

local _, ns = ...
local T = { tab = "today" }
ns.Terminal = T

-- Its look: the style chosen (Theme.lua: Obsidian, the app's warm
-- near-black and gold, or Classic, the game's own frames). The colours are
-- live: the same tables and the same table of escapes whatever the style,
-- their values changed when it changes; a text colour (TX.gain, TX.muted…)
-- is read when a line is written.
local Th = ns.Theme
local GOLD, CANVAS, SURFACE, EDGE, HAIRLINE = Th.C.accent, Th.C.canvas, Th.C.surface, Th.C.edge, Th.C.hairline
local TX = Th.X
-- Frames with a backdrop, where the client has the template (it always
-- does on the current engine; a plain frame with a texture otherwise).
local BACKDROP = BackdropTemplateMixin and "BackdropTemplate" or nil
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
	local _, decimal = ns.NumberSeparators()
	if decimal ~= "." then s = s:gsub("%.", decimal) end
	return (v >= 0 and TX.gain or TX.loss) .. s .. "|r"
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

-- Item names the app sent with its lists, for search and display. (An
-- item's own name never changes: once the client said it, it is kept.)
local plainOf = {}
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
			local n = plainOf[id]
			if not n then
				n = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
				if not n and C_Item and C_Item.GetItemInfo then n = C_Item.GetItemInfo(id) end
				n = type(n) == "string" and ns.Plain(n) or nil
				plainOf[id] = n
			end
			names[id] = n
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

-- The name the game client gives an item (the one its auction house
-- searches), nil while the client has not loaded it.
local function clientName(id)
	id = tonumber(id)
	if not id then return nil end
	local n = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
	if not n and C_Item and C_Item.GetItemInfo then n = C_Item.GetItemInfo(id) end
	return n
end
T.ClientName = clientName

function T.Name(id, names)
	return clientName(id) or (names or knownNames())[id] or ("#" .. tostring(id))
end

-- A gold amount in a list of large ones: whole gold from 100 up, with the
-- language's thousands' separator («2.596g»); below, as everywhere.
local function bigMoney(v)
	if type(v) ~= "number" then return "—" end
	if math.abs(v) < 1000000 then return money(v) end
	local sep = ns.NumberSeparators()
	local g = tostring(math.floor(math.abs(v) / 10000 + 0.5)):reverse():gsub("(%d%d%d)", "%1" .. sep):reverse()
	if g:sub(1, #sep) == sep then g = g:sub(#sep + 1) end
	return (v < 0 and "-" or "") .. g .. ns.Symbol("coin.gold")
end

-- The item a search means: an ID, a whole name (known here, or to the
-- client), else the known name closest to it that has it as a part: the
-- shortest («runecloth» is never the Runecloth Bag while the client knows
-- Runecloth).
function T.Find(text)
	if type(text) ~= "string" then return nil end
	text = text:gsub("^%s+", ""):gsub("%s+$", "")
	if text == "" then return nil end
	local id = tonumber(text) or tonumber(text:match("item:(%d+)"))
	if id then return id end
	local wanted = text:lower()
	local part, length
	for i, name in pairs(knownNames()) do
		local low = name:lower()
		if low == wanted then return i end
		if low:find(wanted, 1, true) and (not part or #low < length or (#low == length and i < part)) then part, length = i, #low end
	end
	if C_Item and C_Item.GetItemInfo then
		local _, link = C_Item.GetItemInfo(text)
		local found = link and tonumber(link:match("item:(%d+)"))
		if found then return found end
	end
	return part
end

-- ------------------------------------------------------------------- data

-- The cycle as the app planned it, with what is already done this session.
function T.Cycle()
	local lists = ns.Lists()
	local c = { buy = 0, cost = 0, merchant = 0, crafts = {}, posts = 0 }
	-- What there is to buy: the plan's complete sets only (Sets.lua).
	local sets = ns.AppData() and ns.Sets and ns.Sets.Current()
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
-- (`all`: every reagent, those the bags hold in full too; `own`: a craft
-- worked out here, not the plan's.) Second value: what is to be made first
-- (Sets.lua S.Takes), a material made by the player taken apart.
function T.Missing(spell, crafts, names, all, own)
	local sch = ns.db and ns.db.schematics and ns.db.schematics[spell]
	local out = {}
	if not (sch and type(sch.r) == "table") then return out, {} end
	local count = C_Item and C_Item.GetItemCount
	local line
	for _, l in ipairs(not own and ns.Lists().crafts or {}) do if l.spell == spell then line = l end end
	local takes, first = ns.Sets.Takes(spell, tonumber(crafts) or 1, line)
	-- What the plan buys now: the complete sets' lines only.
	local shop = {}
	local sets = ns.AppData() and ns.Sets and ns.Sets.Current()
	for _, l in ipairs(sets and ns.Sets.All(sets) or {}) do shop[l.i] = l end
	for _, r in ipairs(takes) do
		local id, need = r.i, r.n
		local bags = count and count(id, false) or 0
		if id and need > 0 and (all or need > bags) then
			local owned = count and count(id, true) or bags
			local l = shop[id]
			-- A reagent of a craft whose set cannot be completed: why.
			local b = not l and sets and ns.Sets.BatchOf(sets, id)
			out[#out + 1] = { i = id, name = T.Name(id, names), need = need, have = bags, bank = math.max(0, (tonumber(owned) or bags) - bags),
				buy = l and not l.vendor and tonumber(l.max) or nil, own = own,
				vendor = l and l.vendor and true or not l and own and ns.VendorBuyPrice and ns.VendorBuyPrice(id) and true or false,
				wait = b and b.fit == 0 and ns.Sets.WhyNot(b) or nil }
		end
	end
	return out, first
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
	return { ns.T("Richieste di incantamento", "Enchanting requests"), TX.gain .. string.format(ns.T("%d adesso", "%d now"), #rows) .. "|r", nil, tip, toServices }
end

-- A material short, in a sentence: how many, and where the rest is.
function T.LacksText(m)
	local where
	if m.bank >= m.need - m.have then where = string.format(ns.T("in banca (%d)", "in the bank (%d)"), m.bank)
	elseif m.buy then where = string.format(ns.T("nella lista d'acquisto, max %s", "on the shopping list, max %s"), money(m.buy))
	elseif m.vendor then where = ns.T("dal mercante", "from a merchant")
	elseif m.wait then where = m.wait
	elseif m.own then where = ns.T("da comprare all'asta", "to buy at auction")
	else where = ns.T("non nella lista: sincronizza per un piano nuovo", "not on the list: sync for a new plan") end
	-- Another character holds it (Alts.lua): said unless the bank covers it.
	local other = m.bank < m.need - m.have and ns.Alts and ns.Alts.Line(m.i)
	return string.format(ns.T("%s: ne servono %d, nelle borse %d (%s)", "%s: %d needed, %d in your bags (%s)"), m.name, m.need, m.have, where) .. (other and (". " .. other) or "")
end

-- The materials of a planned craft, one row each under it: «12/60», green
-- when the bags hold them all, and that the bank has the rest. A click
-- searches it at the auction house, as on the shopping list.
function T.MaterialLines(k, names)
	local lines = {}
	for _, m in ipairs(T.Missing(k.spell, k.n, names, true, k.own)) do
		local whole = m.have >= m.need
		local right = (whole and TX.gain or TX.warn) .. string.format("%d/%d", math.min(m.have, m.need), m.need) .. "|r"
		if not whole and m.bank >= m.need - m.have then right = TX.muted .. ns.T("in banca", "in the bank") .. "|r  " .. right end
		local item, name = m.i, m.name
		local tip = { name, whole and string.format(ns.T("Li hai tutti nelle borse: %d.", "Your bags hold them all: %d."), m.have) or T.LacksText(m) .. "." }
		lines[#lines + 1] = { TX.muted .. name .. "|r", right, item, tip,
			function() if not (ns.Items and ns.Items.ToAuction(item, name)) then T.ShowItem(item) end end, false, true }
	end
	return lines
end

-- A planned craft at a glance, and in sentences: how many the bags allow,
-- or which materials are short and where the rest is. `names`: a table
-- kept between calls, so the item names are read once.
function T.CraftState(k, names)
	local right, tip
	if k.ready >= k.n then
		right = TX.gain .. string.format(ns.T("%d pronti", "%d ready"), k.ready) .. "|r"
		tip = { k.name, ns.T("Hai i materiali nelle borse per tutti. Apri la professione: un clic per infornata.", "Your bags hold the materials for all of them. Open the profession: one click per batch.") }
	else
		if names and not names.read then
			for id, name in pairs(knownNames()) do names[id] = name end
			names.read = true
		end
		local missing, first = T.Missing(k.spell, k.n, names, nil, k.own)
		right = #missing == 0 and #first > 0 and TX.gain .. ns.T("materiali pronti", "materials ready") .. "|r"
			or k.ready > 0 and string.format(ns.T("%d pronti", "%d ready"), k.ready)
			or TX.muted .. (#missing == 1 and ns.T("manca 1 materiale", "1 material short") or #missing > 0 and string.format(ns.T("mancano %d materiali", "%d materials short"), #missing) or ns.T("mancano materiali", "materials short")) .. "|r"
		tip = { string.format("%d× %s", k.n, k.name) }
		for _, m in ipairs(missing) do
			if #tip < 8 then
				tip[#tip + 1] = T.LacksText(m)
			end
		end
		for _, p in ipairs(first) do tip[#tip + 1] = ns.CraftQueue.FirstText(p) end
		if #missing == 0 and #first == 0 then tip[#tip + 1] = ns.T("Apri la professione una volta: da lì l'addon legge i materiali di questa ricetta.", "Open the profession once: the addon reads this recipe's materials from there.") end
	end
	tip[#tip + 1] = ns.T("Clic: Da creare e comprare, con i pulsanti che aprono la professione.", "Click: To craft and buy, with the buttons that open the profession.")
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
		lines[#lines + 1] = { TX.accent .. T.Headline(today) .. "|r", ranged and (TX.muted .. ns.T("stima iniziale", "first estimate") .. "|r") or "", nil, tip, toProduction }
	elseif c.profit then
		lines[#lines + 1] = { ns.T("Guadagno atteso del piano", "The plan's expected profit"), TX.gain .. money(c.profit) .. "|r", nil, {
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
	local lines = ns.Never and ns.Never.ResetLines() or {}
	if #lines == 0 then return out end
	local head = tostring(r.head or "")
	-- The amount, after the reset's date and hour: the title says when.
	local amount = head:match("^.*:%s+(.+)$") or head
	amount = amount:gsub("^%l", string.upper)
	local tip = { head }
	for _, k in ipairs({ "note", "risk", "ctx" }) do
		if type(r[k]) == "string" and r[k] ~= "" then tip[#tip + 1] = ns.Plain(r[k]) end
	end
	out[1] = { TX.accent .. ns.Plain(amount) .. "|r", "", nil, tip, toProduction }
	for _, l in ipairs(lines) do
		local name = ns.Plain(l.name or "")
		local make, held, n = tonumber(l.n) or 0, tonumber(l.h) or 0, tonumber(l.lots) or 0
		local left = make > 0 and string.format("%d× %s", make, name) or name
		local right = string.format(ns.T("hai %d · %s", "have %d · %s"), held, n == 1 and ns.T("1 lotto", "1 lot") or string.format(ns.T("%d lotti", "%d lots"), n))
		local lineTip = { make > 0 and string.format(ns.T("%s: da fare %d", "%s: %d to make"), name, make) or name }
		if type(l.why) == "string" and l.why ~= "" then lineTip[#lineTip + 1] = ns.Plain(l.why) end
		if type(l.risk) == "string" and l.risk ~= "" then lineTip[#lineTip + 1] = ns.Plain(l.risk) end
		local item = l.i
		local click
		if make > 0 and tonumber(l.spell) and tonumber(l.spell) > 0 then
			lineTip[#lineTip + 1] = ns.Home.RecipeHint()
			click = function() ns.Home.OpenRecipe(l.spell, make) end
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
	local own = ns.History and ns.History.Carry() or {}
	return ns.Never and ns.Never.Without(own) or own, true
end

-- The kinds of bargains beside the plain ones, tagged at the start of
-- their row: gear to disenchant, goods from a merchant to resell.

-- The bargains with what each earns: bought within its ceiling and sold
-- again at the auction house (after the cut) or to a merchant; gear to
-- buy and disenchant («Da disincantare», what it gives on average); what a
-- merchant sells for less than the auction house nets («Dal mercante
-- all'asta», where, the profit of a unit: Resale.lua). The highest expected
-- profit first (AuctionQueue.lua Q.DealProfit), times the chance that a
-- bargain seen so long ago is still there (Spots.lua P.Chance).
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
		local there, seen = 1, nil
		if ns.Spots then there, seen = (ns.Spots.Chance(l)), ns.Spots.ChanceText(l) end
		if l.de then
			-- What one gives disenchanted is already net, and an average.
			local gain = ns.Queue.DealProfit(l, n, cut)
			local right = "max " .. money(max) .. (gain > 0 and ("  " .. TX.gain .. ns.T("in media +", "avg +") .. short(gain) .. "|r") or "")
			local average, observed
			if D then average, observed = D.AverageText(l) end
			local tip = { name,
				string.format(ns.T("Da disincantare: compra fino a %d, a non più di %s l'uno.", "To disenchant: buy up to %d, at no more than %s each."), n, money(max)),
				string.format(ns.T("Disincantato rende %s.", "Disenchanted it gives %s."), average or money(sell)),
				observed and ns.T("Stima dalle regole del gioco e dai tuoi disincanti di questa fascia, ai prezzi di oggi dopo il taglio.", "An estimate from the game's rules and your own disenchants of this band, at today's prices after the cut.")
					or ns.T("Stima dalle regole del gioco, ai prezzi di oggi dopo il taglio.", "An estimate from the game's rules, at today's prices after the cut."),
				ns.T("Il Disincanto lo lanci tu, dalle borse.", "You cast Disenchant yourself, from your bags.") }
			if own then tip[#tip + 1] = ns.T("Dalla tua scansione di questa casa d'aste.", "From your scan of this auction house.") end
			tip[#tip + 1] = seen
			tip[#tip + 1] = ns.T("Clic: prezzi e storico.", "Click: prices and history.")
			rows[#rows + 1] = { gain * there, k, { TX.teal .. ns.T("Da disincantare", "To disenchant") .. "|r " .. string.format("%d× %s", n, name), right, l.i, tip } }
		else
			local net = l.vendor and sell or math.floor(sell * (1 - cut))
			local gain, expected = ns.Queue.DealProfit(l, n, cut)
			local right = "max " .. money(max) .. (gain > 0 and ("  " .. TX.gain .. "+" .. short(gain) .. "|r") or "")
			local tip = { name, string.format(ns.T("Compra fino a %d, a non più di %s l'uno.", "Buy up to %d, at no more than %s each."), n, money(max)) }
			if n < upTo then
				tip[#tip + 1] = string.format(ns.T("Fino a %d: con l'oro che hai, tolta la riserva, la lista sopra la ricerca ne chiede %d.", "Up to %d: with your gold less the reserve, the list over the search asks %d."), upTo, n)
			end
			if l.vendor then
				tip[#tip + 1] = string.format(ns.T("Rivendi a un mercante qualsiasi a %s l'uno: guadagno sicuro, senza taglio.", "Sell to any merchant at %s each: a sure profit, with no cut."), money(sell))
			else
				tip[#tip + 1] = string.format(ns.T("Rimetti all'asta a %s: dopo il taglio del %d%% restano %s l'uno.", "List again at %s: after the %d%% cut %s each is left."), money(sell), math.floor(cut * 100 + 0.5), money(net))
			end
			if expected and gain > 0 then
				tip[#tip + 1] = string.format(ns.T("Agli ultimi prezzi letti rende circa %s in tutto.", "At the last prices read it earns about %s in all."), money(gain))
			end
			if own then
				tip[#tip + 1] = string.format(ns.T("Dalle tue scansioni: circa %.0f venduti al giorno (stima), una settimana di prezzi.", "From your scans: about %.0f sold a day (estimate), a week of prices."), tonumber(l.sold) or 0)
			end
			tip[#tip + 1] = seen
			tip[#tip + 1] = ns.Why and ns.Why.Risk(l) or nil
			tip[#tip + 1] = ns.Proof and ns.Proof.Text(l) or nil
			tip[#tip + 1] = ns.T("Clic: prezzi e storico.", "Click: prices and history.")
			rows[#rows + 1] = { gain * there, k, { string.format("%d× %s", n, name), right, l.i, tip } }
		end
	end
	-- From a merchant to the auction house: what, where, the profit of a unit.
	for k, o in ipairs(ns.Resale and ns.Resale.List(limit or 5) or {}) do
		local n = tonumber(o.n) or 1
		local where = (ns.Resale.Who and ns.Resale.Who(o)) or o.m or ns.T("un mercante", "a merchant")
		local right = (o.m and (o.m:sub(1, 16) .. " · ") or "") .. TX.gain .. "+" .. short(o.profit) .. "|r"
		local tip = { o.name,
			string.format(ns.T("Dal mercante all'asta: compra %d da %s a %s l'uno.", "Merchant to auction: buy %d from %s at %s each."), n, where, money(o.buy)),
			string.format(ns.T("All'asta a %s: dopo il taglio e i depositi restano %s l'uno, %s in più.", "At auction at %s: after the cut and deposits %s each is left, %s more."), money(o.sell), money(o.net), money(o.profit)) }
		if tonumber(o.sold) and o.sold > 0 then
			tip[#tip + 1] = string.format(ns.T("Se ne vendono circa %s al giorno.", "About %s sell a day."), o.sold >= 1 and tostring(math.floor(o.sold + 0.5)) or string.format("%.1f", o.sold))
		end
		if tonumber(o.lim) then tip[#tip + 1] = string.format(ns.T("Il mercante ne aveva %d.", "The merchant had %d."), o.lim) end
		tip[#tip + 1] = ns.T("Il clic sulla merce è tuo: l'addon non compra.", "The click on the goods is yours: the addon does not buy.")
		rows[#rows + 1] = { o.profit * n, 1000 + k, { TX.violet .. ns.T("Dal mercante all'asta", "Merchant to auction") .. "|r " .. string.format("%d× %s", n, o.name), right, o.i, tip } }
	end
	table.sort(rows, function(a, b) if a[1] ~= b[1] then return a[1] > b[1] end return a[2] < b[2] end)
	local out = {}
	for k = 1, math.min(#rows, limit or 5) do out[k] = rows[k][3] end
	return out
end

-- The units a line of the app's advice on the stock still holds for: never
-- the sale of what the player keeps or a profession may use (of what the
-- path to 300 would buy again, those left over), nothing of what is never
-- to be offered.
function T.StockUnits(l)
	local Q, N = ns.Queue, ns.Native
	local n = tonumber(l.n) or 0
	if ns.Never and ns.Never.Is(l.i) then return 0 end
	if l.action ~= "sell" and l.action ~= "vendor" then return n end
	if (Q and Q.Kept and Q.Kept(l.i)) or (N and N.UnreadFor and N.UnreadFor(l.i)) then return 0 end
	return Q and Q.Spare and Q.Spare(l.i, n) or n
end

-- The app's advice on what the characters hold, with its sentence.
-- `shown`: the items a list above says already ({ [itemID] = true }).
function T.StockAdvice(limit, shown)
	local out = {}
	local words = { craft = ns.T("usalo", "use it"), sell = ns.T("vendi", "sell"), vendor = ns.T("al mercante", "to vendor"), keep = ns.T("tieni", "keep") }
	local list = {}
	for _, l in ipairs(term().stock or {}) do
		local n = shown and shown[l.i] and 0 or T.StockUnits(l)
		if n > 0 then list[#list + 1] = { l = l, n = n } end
	end
	for _, e in ipairs(list) do
		if #out >= (limit or 5) then break end
		local l, n = e.l, e.n
		local name = ns.Plain(l.name or "")
		local tip = { string.format("%d× %s", n, name) }
		-- (The app's sentence says all of them.)
		if type(l.text) == "string" and l.text ~= "" and n == l.n then tip[#tip + 1] = ns.Plain(l.text) end
		-- What the units held were bought for, beside what they net today.
		local paid = ns.PaidLine and ns.PaidLine(l.i)
		if paid then tip[#tip + 1] = paid .. "." end
		tip[#tip + 1] = ns.T("Clic: prezzi e storico dell'oggetto.", "Click: the item's prices and history.")
		local value = tonumber(l.value)
		out[#out + 1] = { string.format("%d× %s", n, name), (words[l.action] or "") .. " · " .. short(value and value * n / l.n), l.i, tip }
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
			tip[#tip + 1] = l.age >= 2 * 86400 and string.format(ns.T("Dalle tue scansioni: i prezzi di %s sono di %d giorni fa.", "From your scans: the %s prices are %d days old."), house(l.to), math.floor(l.age / 86400))
				or string.format(ns.T("Dalle tue scansioni: i prezzi di %s sono di %d h fa.", "From your scans: the %s prices are %d h old."), house(l.to), math.floor(l.age / 3600))
		end
		out[#out + 1] = { string.format("%d× %s", n, name), house(l.at) .. "  " .. TX.gain .. "+" .. short(gain) .. "|r", l.i, tip }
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
			local rows = L.Rows(path, skill, max, slug)
			local first = rows[1]
			local left, right = string.format("%s %d", tostring(p.name), skill), ""
			local tip = { string.format(ns.T("%s da %d a %d", "%s from %d to %d"), tostring(p.name), skill, tonumber(path.to) or skill), L.Status(path, rows, skill, max, slug) }
			if not first then
				local there = skill >= (tonumber(path.target) or 300)
				right = there and TX.gain .. ns.T("arrivato", "there") .. "|r" or TX.muted .. (path.own and ns.T("fermo: vedi perché", "stuck: see why") or ns.T("sincronizza", "sync")) .. "|r"
				-- The addon's own path says what it lacks to go on.
				if path.own and not there then
					for i, line in ipairs(type(path.notes) == "table" and path.notes or {}) do
						if i > 1 and #tip < 7 then tip[#tip + 1] = tostring(line) end
					end
				end
			else
				local row = first
				if first.kind == "r" and first.due then
					left = left .. " · " .. TX.accent .. ns.T("impara ", "learn ") .. tostring(first.step.n) .. "|r"
				else
					if first.kind ~= "c" then row = rows[2] or first end
					left = left .. " · " .. (row.learn and (TX.accent .. ns.T("impara ", "learn ") .. "|r") or "") .. (row.kind == "c" and L.Name(row.step) or tostring(row.step.n))
				end
				-- One horizon, the profession window's: the next step (the rank's
				-- cost and the rest of the path to 300 on hover).
				if row.kind == "c" and row.crafts then
					right = ns.Words(ns.T("%d creazioni fino a %d", "%d crafts to %d"), row.crafts, tonumber(row.to) or skill)
				elseif row.kind == "c" and row.to then
					right = string.format(ns.T("fino a %d", "to %d"), tonumber(row.to) or skill)
				end
				for i, line in ipairs(L.Explain(row, skill, slug, path)) do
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
-- recipe it learns, a recipe of yours not known yet: Native.lua), the units
-- your next raid nights use (Raid.lua R.Keep), nor what you keep (/ac keep: NativeAuction.lua A.Kept) or never want offered,
-- nor what this character gets more for disenchanted (Disenchant.lua D.Rather).
-- Second value: what is left out for your professions, with its price here
-- (what it gives disenchanted), the most valuable first.
local function localStock()
	local G = ns.Guard
	if not (C_Container and G) then return { out = {} } end
	local N = ns.Native
	local needed = N and N.NeededNow and N.NeededNow() or {}
	local A = ns.NativeAuction
	local kept = {}
	for _, id in ipairs(A and A.KeptItems and A.KeptItems() or {}) do kept[id] = true end
	for id in pairs(ns.Never and ns.Never.Items() or {}) do kept[id] = true end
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
	local out, yours = {}, {}
	for _, id in ipairs(order) do
		local need = not held[id] and not kept[id] and N and N.Needs and N.Needs(id, needed) or nil
		local price = need and ns.GetPrice(id)
		if price then yours[#yours + 1] = { i = id, n = count[id], unit = price, value = price * count[id], name = T.Name(id) } end
		local v = not held[id] and not kept[id] and not need and G.Outlet and G.Outlet(id)
		-- What the house sells and has a price for here, or what a merchant
		-- pays more for; nothing on a guess ("unknown") or where nothing pays.
		local toVendor = v and v.outlet == "merchant" and tonumber(v.merchant)
		local toHouse = v and v.outlet == "auction" and v.ask and tonumber(v.auction)
		local dust, de
		if (toVendor or toHouse) and ns.Disenchant and ns.Disenchant.Rather then dust, de = ns.Disenchant.Rather(id) end
		if dust then
			toVendor, toHouse = nil, nil
			if de then yours[#yours + 1] = { i = id, n = count[id], unit = de, value = de * count[id], name = T.Name(id) } end
		end
		local free = (toVendor or toHouse) and N and N.Spare and N.Spare(id, count[id]) or count[id]
		if (toVendor or toHouse) and free > 0 then
			out[#out + 1] = { i = id, n = free, action = toVendor and "vendor" or "sell", unit = toVendor and v.merchant or (G.HoldNow and G.HoldNow(id) or {}).price or v.ask,
				value = (toVendor and v.merchant or v.auction) * free, name = T.Name(id), poor = toVendor and G.Poor(id) or nil }
		end
	end
	table.sort(out, function(a, b) return a.value > b.value end)
	table.sort(yours, function(a, b) return a.value > b.value end)
	return { out = out, yours = yours }
end
function T.LocalStock(limit)
	-- (Asked four times by one draw of the bar or of Today.)
	local v = ns.Memo("terminal.stock", localStock)
	if not limit or #v.out <= limit then return v.out, v.yours end
	local out = {}
	for i = 1, limit do out[i] = v.out[i] end
	return out, v.yours
end

-- What the bags hold for a merchant, together: { n (units), kinds, value,
-- poor (all of it grey), names (the most valuable first), want (the units
-- by item: Errands.lua E.SellHere) }; nil when nothing. `poor`: the grey items alone, whose price rests on no scan.
function T.Junk(poor)
	local j = { n = 0, kinds = 0, value = 0, poor = true, names = {}, want = {} }
	for _, l in ipairs(T.LocalStock()) do
		if l.action == "vendor" and (l.poor or not poor) then
			j.n, j.kinds, j.value, j.poor = j.n + l.n, j.kinds + 1, j.value + l.value, j.poor and l.poor or false
			j.names[j.kinds], j.want[l.i] = l.name, l.n
		end
	end
	return j.n > 0 and j or nil
end
-- One line for all of it, never one each: «Vendi al mercante 14 oggetti
-- grigi» / «Sell 14 grey items to a merchant».
function T.JunkWords(j)
	if j.poor then
		return j.n == 1 and ns.T("Vendi al mercante 1 oggetto grigio", "Sell 1 grey item to a merchant") or string.format(ns.T("Vendi al mercante %d oggetti grigi", "Sell %d grey items to a merchant"), j.n)
	end
	return j.n == 1 and ns.T("Vendi al mercante 1 oggetto", "Sell 1 item to a merchant") or string.format(ns.T("Vendi al mercante %d oggetti", "Sell %d items to a merchant"), j.n)
end

-- The recipes this character knows that pay, the best first, those that pay
-- at today's price only last (see Crafting.lua for the sum).
-- `all`: of every profession, whichever window is open.
function T.Recipes(limit, all)
	local out = {}
	for _, v in ipairs((ns.CraftQueue and ns.CraftQueue.Recipes and ns.CraftQueue.Recipes(all)) or {}) do
		if v.profit and v.profit > 0 and (not limit or #out < limit) then out[#out + 1] = v end
	end
	return out
end

-- Rows cut to the `room` there is: the last one says how many more there
-- are (in a single row, the first of them). The same list when all fit.
function T.CutList(lines, room)
	room = math.max(1, math.floor(tonumber(room) or #lines))
	if #lines <= room then return lines end
	local out = {}
	for k = 1, math.max(1, room - 1) do out[k] = lines[k] end
	if room > 1 then
		local more = string.format(ns.T("+%d altre", "+%d more"), #lines - #out)
		out[#out + 1] = { TX.muted .. more .. "|r", "", nil, { more, ns.T("Una finestra più alta ne mostra di più.", "A taller window shows more of them.") } }
	end
	return out
end

-- Why no recipe is listed: none read yet, no price to weigh them with, or
-- none that pays.
function T.NoRecipesText()
	if #((ns.CraftQueue and ns.CraftQueue.Recipes and ns.CraftQueue.Recipes()) or {}) == 0 then
		return ns.T("Apri una professione una volta: qui vedi quali ricette rendono.", "Open a profession once: the recipes that pay show here.")
	end
	if not (ns.Welcome and ns.Welcome.Prices()) then return ns.T("Servono i prezzi: apri la casa d'aste.", "Prices needed: open the auction house.") end
	return ns.T("Nessuna delle tue ricette rende ai prezzi di adesso.", "None of your recipes pays at the prices of now.")
end

-- The recipes that pay, per craft; last and dimmed those at a price to
-- check, as Today and All recipes do (Home.lua H.Doubt).
local function recipeLines(limit)
	local lines, last = {}, {}
	for _, v in ipairs(T.Recipes()) do
		local doubt, usually
		if ns.Home and ns.Home.Sure then doubt, usually = select(2, ns.Home.Sure(v)) end
		local to = doubt and last or lines
		to[#to + 1] = { v.name, (doubt and TX.muted or TX.gain) .. "+" .. money(v.profit) .. "|r" .. (v.onlyToday and ns.T(" (solo oggi)", " (today only)") or "") .. (v.craftable > 0 and string.format(" · %d", v.craftable) or ""), v.out,
			doubt and { v.name, ns.Native.Capital(ns.Home.DoubtText(usually)) .. "." } or nil, function() ns.Home.OpenRecipe(v.spell) end }
	end
	for _, l in ipairs(last) do lines[#lines + 1] = l end
	return T.CutList(lines, limit)
end

-- The crafts Today works out here (Home.lua H.OwnCrafts: without the app, or
-- beside what is left of its plan), as T.Cycle tells the plan's.
function T.OwnCrafts()
	local H = ns.Home
	if not (H and H.OwnCrafts and ns.CraftQueue and ns.db) or data() and ns.Guard.ForeignHouse and ns.Guard.ForeignHouse() then return {} end
	local function work()
		local list, out = {}, {}
		H.OwnCrafts(list, H.PlanLeft())
		for _, e in ipairs(list) do
			local sch = ns.db.schematics and ns.db.schematics[e.spell]
			out[#out + 1] = { own = true, spell = e.spell, n = e.n, name = ns.Plain(sch and sch.name or ""), profit = tonumber(e.gold) or 0, prof = e.prof,
				ready = ns.CraftQueue.Craftable(e.spell) or 0, doubt = e.doubt, later = e.later, why = e.why, what = e.what, cost = e.cost }
		end
		return out
	end
	return ns.Memo and ns.Memo("terminal:own", work) or work()
end

-- The grey items' one row, their names on hover.
local function greyLine()
	local j = T.Junk(true)
	if not j then return nil end
	local tip = { T.JunkWords(j), ns.T("Un mercante qualsiasi li compra a prezzo fisso:", "Any merchant buys them, at a fixed price:") }
	for k = 1, math.min(12, j.kinds) do tip[#tip + 1] = ns.Plain(j.names[k]) end
	if j.kinds > 12 then tip[#tip + 1] = string.format(ns.T("+%d altri", "+%d more"), j.kinds - 12) end
	return { j.n == 1 and ns.T("1 oggetto grigio", "1 grey item") or string.format(ns.T("%d oggetti grigi", "%d grey items"), j.n), ns.T("al mercante", "to a merchant") .. " · " .. money(j.value), nil, tip }
end
local function stockLines(limit, only)
	local lines, grey = {}, (not only or only == "vendor") and greyLine() or nil
	for _, l in ipairs(T.LocalStock()) do
		if l.poor then
			lines[#lines + 1], grey = grey, nil
		elseif not only or l.action == only then
			lines[#lines + 1] = { string.format("%d× %s", l.n, l.name), (l.action == "vendor" and ns.T("al mercante", "to a merchant") or ns.T("all'asta", "at auction")) .. " · " .. money(l.unit), l.i }
		end
	end
	return T.CutList(lines, limit)
end

-- The Sell list: what to sell (`posts`, the app's plan's, and the grey
-- items under them; without the app what the bags hold that pays), then what your professions may use, apart,
-- with its prices (three rows of it at least). An item is in one of the two
-- (one the path leaves some of is to sell, that many).
function T.SellLines(limit, posts)
	local _, all = T.LocalStock()
	local yours, listed, grey = {}, {}, posts and greyLine() or nil
	if grey then
		posts = T.CutList(posts, math.max(1, limit - 1))
		posts[#posts + 1] = grey
	end
	for _, l in ipairs(posts or {}) do if l[3] then listed[l[3]] = true end end
	for _, l in ipairs(all or {}) do if not listed[l.i] then yours[#yours + 1] = l end end
	if #yours == 0 then return posts and T.CutList(posts, limit) or stockLines(limit) end
	local most = math.max(1, limit - 1 - math.min(3, #yours))
	local lines = {}
	for _, l in ipairs(posts and T.CutList(posts, most) or stockLines(most)) do lines[#lines + 1] = l end
	if #lines == 0 then lines[1] = { TX.muted .. ns.T("Niente da mettere all'asta nelle borse.", "Nothing to post in your bags.") .. "|r", "" } end
	local total = 0
	for _, l in ipairs(yours) do total = total + l.value end
	local title = ns.T("Le tue professioni possono usarli", "Your professions may use these")
	lines[#lines + 1] = { TX.accent .. title .. "|r", money(total), nil, { title,
		ns.T("Non sono nella lista da vendere: il tooltip di ognuno dice perché.", "They are not in the list to sell: each one's tooltip says why.") } }
	local rows = {}
	for _, l in ipairs(yours) do
		rows[#rows + 1] = { string.format("%d× %s", l.n, l.name), money(l.unit) .. (l.n > 1 and (" · " .. money(l.value)) or ""), l.i }
	end
	if #lines < limit then
		for _, l in ipairs(T.CutList(rows, limit - #lines)) do lines[#lines + 1] = l end
	end
	return lines
end

-- Sales a day, in the language's figures: «0,4», «12», «1.540».
function T.PerDay(v)
	local thousands, point = ns.NumberSeparators()
	if v < 10 then return (string.format("%.1f", v):gsub("%.0$", ""):gsub("%.", point or ".")) end
	local g = string.format("%.0f", v):reverse():gsub("(%d%d%d)", "%1" .. (thousands or "")):reverse()
	if thousands and thousands ~= "" and g:sub(1, #thousands) == thousands then g = g:sub(#thousands + 1) end
	return g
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
	local from = ns.SalesSource and ns.SalesSource(id)
	item.soldOwn = from == "scans" or from == "listed" or from == "pack"
	local lists = ns.Lists()
	-- The plan's purchase of it (a complete set: which craft it is for and
	-- what else the set needs), or what it is held for, or why to wait.
	local sets = d and ns.Sets and ns.Sets.Current()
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
		local n = l.i == id and T.StockUnits({ i = id, n = l.n, action = "sell" }) or 0
		if n > 0 then item.notes[#item.notes + 1] = string.format(ns.T("Da vendere: %d a %s, mai sotto %s.", "To sell: %d at %s, never below %s."), n, money(l.normal), money(l.min)) end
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
		if l.i == id and type(l.text) == "string" and T.StockUnits(l) == (tonumber(l.n) or 0) and T.StockUnits(l) > 0 then item.notes[#item.notes + 1] = ns.T("Le tue scorte: ", "Your stock: ") .. ns.Plain(l.text) end
	end
	-- What the units held were bought for, beside what they net today.
	local paid = ns.PaidLine and ns.PaidLine(id)
	if paid then item.notes[#item.notes + 1] = paid .. "." end
	-- Where its price stands and whether it lasts (Why.lua).
	for _, l in ipairs(ns.Why and ns.Why.Page(id) or {}) do item.notes[#item.notes + 1] = l end
	-- An item that teaches a recipe: whether it is worth buying.
	local advice = ns.RecipeItems and ns.RecipeItems.Advice(id)
	if advice then
		item.notes[#item.notes + 1] = string.format(ns.T("Insegna %s. %s", "Teaches %s. %s"), advice.teaches, advice.verdict)
	end
	local event = ns.EventText and ns.EventText(id)
	if event then item.notes[#item.notes + 1] = event end
	-- What is on sale, cheapest first, from the last scan of this house or
	-- from what was searched after it (Guard.lua G.Newest).
	local scan = ns.Scan and ns.Scan.ForHouse(ns.Scan.Market())
	local now, came = nil, nil
	local seenAt
	if ns.Guard and ns.Guard.Newest then now, came, seenAt = ns.Guard.Newest(id, math.huge) end
	if now and now.levels[1] then
		local levels = {}
		for i = 1, math.min(#now.levels, 4) do levels[i] = string.format("%d %s %s", now.levels[i][2], ns.T("a", "at"), money(now.levels[i][1])) end
		local when = came == "scan" and scan and ns.Scan.AgeText(scan) or ns.Scan.SeenText(seenAt)
		item.notes[#item.notes + 1] = string.format(ns.T("In vendita (%s): %s. In tutto %d.", "On sale (%s): %s. %d in all."), when, table.concat(levels, " · "), tonumber(now.total) or 0)
	end
	-- Who asks for it (Quests.lua).
	local quest = ns.QuestGoods and ns.QuestGoods.Line(id)
	if quest then item.notes[#item.notes + 1] = quest.text .. "." end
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

-- A text of a part (Theme.lua Th.TYPE, or the game's font that stands for
-- it), on one line.
local function text(parent, part, width, justify)
	local fs = Th.Text(parent, part or "body", width, justify or "LEFT")
	if fs.SetWordWrap then fs:SetWordWrap(false) end
	return fs
end

-- A frame's ground and edge in the style chosen: the window's own
-- (`bg` the canvas), else a block inside it (Theme.lua Th.Surface).
local function surface(f, bg)
	return Th.Surface(f, bg == CANVAS and "window" or "card")
end

local function hairline(parent, x, y, width)
	local t = parent:CreateTexture(nil, "ARTWORK")
	Th.Tint(t, "hairline")
	t:SetSize(width, 1)
	t:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
	return t
end

-- A row's glow under the mouse, in the style's colour.
local glow = Th.Glow

-- An item's icon, when the client knows it.
local function iconOf(id)
	if not id then return nil end
	if C_Item and C_Item.GetItemIconByID then return C_Item.GetItemIconByID(id) end
	if GetItemIcon then return GetItemIcon(id) end
	return nil
end

-- A right click on a row of an item, or on the one action (`hero`): its
-- menu (Never.lua N.Menu). True when it was one.
local function itemMenu(row, item, button, hero)
	if button ~= "RightButton" or not ((item or hero and ns.NotNow and ns.NotNow.Offers(hero)) and ns.Never) then return false end
	if IsShiftKeyDown and IsShiftKeyDown() then return false end
	ns.Safe(ns.Never.Menu, item, row, hero)
	return true
end

-- A section's row: its height, and from one to the next. Its title takes
-- `COL_HEAD` over the first.
local ROW_H, ROW_STEP, COL_HEAD = 21, 22, 26
-- From a card's edge to the section it holds; a row under another's inset.
local COL_PAD, ROW_IN = 12, 18

-- A section of clickable rows: its title over a hairline, then rows with
-- the item's icon, a left and a right text; hovering shows the game's own
-- tooltip (with this addon's prices), clicking opens the item in Market.
-- (`tight`: rows 20 apart, for a page drawn at one size: the enchanting
-- requests'.)
local function column(parent, title, x, y, width, rows, rightWidth, tight)
	rightWidth = rightWidth or 108
	local step, head = tight and 20 or ROW_STEP, tight and 20 or COL_HEAD
	local col = { rows = {}, x = x, y = y, width = width, rightWidth = rightWidth, step = step, head = head }
	col.title = text(parent, "label", width)
	col.title:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
	col.title:SetText(title)
	col.hair = hairline(parent, x, y - head + 5, width)
	for r = 1, rows do
		local b = CreateFrame("Button", nil, parent)
		b:SetSize(width, tight and 19 or ROW_H)
		b.alone, b.deep, b.bare, b.wide, b.takes = false, false, false, false, rightWidth
		b:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y - head - (r - 1) * step)
		glow(b)
		b.icon = Th.Icon(b:CreateTexture(nil, "ARTWORK"))
		b.icon:SetSize(tight and 16 or 18, tight and 16 or 18)
		b.icon:SetPoint("LEFT", b, "LEFT", 3, 0)
		b.left = text(b, "body", width - rightWidth - 30)
		b.left:SetPoint("LEFT", b, "LEFT", 27, 0)
		b.right = text(b, "body", rightWidth, "RIGHT")
		b.right:SetPoint("RIGHT", b, "RIGHT", -4, 0)
		-- A row's own action, else its item in the Market tab. A row with a
		-- menu of its own (a line's sixth field) opens it on a right click;
		-- an item's row right-clicked opens the item's (Never.lua: its page
		-- at the auction house or its name, never this item); shift-clicked,
		-- its link goes in the chat.
		if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
		b:SetScript("OnClick", function(self, button)
			if button == "RightButton" and self.menu then
				ns.Safe(self.menu, self)
				return
			end
			if itemMenu(self, self.item, button) then return end
			if self.item and ns.Items and ns.Items.Click(self.item, nil, button) then return end
			if self.click then ns.Safe(self.click) elseif self.item then ns.Safe(T.ShowItem, self.item) end
		end)
		-- A row's own sentences, else the game's tooltip of its item.
		b:SetScript("OnEnter", function(self)
			if not GameTooltip then return end
			local hint = self.item and ns.Never and ns.Never.Hint()
			-- (A long list's sentences are put together only when read.)
			local tip = self.tip
			if type(tip) == "function" then ns.Safe(function() tip = tip() end) end
			if type(tip) == "table" and tip[1] then
				GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
				for i, line in ipairs(tip) do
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
	function col:SetTitle(t) self.title:SetText(t) end
	-- A card under the whole section, `boxH` high (as its rows, else).
	function col:Card()
		self.panel = Th.Panel(parent)
		return self
	end
	-- The section moved to `top`, showing at most `max` of its rows.
	function col:Place(top, max)
		self.y, self.max = top, max
		self.title:ClearAllPoints()
		self.title:SetPoint("TOPLEFT", parent, "TOPLEFT", self.x, top)
		self.hair:ClearAllPoints()
		self.hair:SetPoint("TOPLEFT", parent, "TOPLEFT", self.x, top - head + 5)
		for r, b in ipairs(self.rows) do
			b:ClearAllPoints()
			b:SetPoint("TOPLEFT", parent, "TOPLEFT", self.x, top - head - (r - 1) * step)
		end
		if self.panel then
			self.panel:Place(self.x - COL_PAD, top + 10, self.width + 2 * COL_PAD, self.boxH or (10 + head + self:Capacity() * step + 6))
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
			b.left:SetWidth(self:Room(b))
		end
		self:Place(self.y, self.max)
	end
	-- The left text's width: the row's when nothing is on its right, else
	-- what the words there leave (never less than their share).
	function col:Room(b)
		local from = b.alone and 8 or (b.bare and 8 or 28) + (b.deep and ROW_IN or 0)
		return math.max(40, self.width - ((b.alone or b.wide) and 0 or b.takes) - from - 4)
	end
	-- Where a row's parts sit. `alone`: the sentence of an empty section,
	-- the whole row and the empty one under it, on two lines; `deep`: a row
	-- under the one before it (a craft's material), further in and smaller;
	-- `bare`: a list with no icon, its text at the row's edge; `wide`:
	-- nothing on its right.
	function col:Seat(b, alone, deep, bare, wide)
		if b.alone == alone and b.deep == deep and b.bare == bare and b.wide == wide then return end
		local lines = b.alone ~= alone
		b.alone, b.deep, b.bare, b.wide = alone, deep, bare, wide
		local size = (tight and 16 or 18) - (deep and 3 or 0)
		b.icon:SetSize(size, size)
		b.icon:ClearAllPoints()
		b.icon:SetPoint("LEFT", b, "LEFT", deep and 3 + ROW_IN or 3, 0)
		b.left:SetWidth(self:Room(b))
		b.left:ClearAllPoints()
		if alone then b.left:SetPoint("TOPLEFT", b, "TOPLEFT", 4, -4)
		else b.left:SetPoint("LEFT", b, "LEFT", bare and 6 or deep and 25 + ROW_IN or 27, 0) end
		if lines and b.left.SetWordWrap then b.left:SetWordWrap(alone) end
		if lines and b.left.SetMaxLines then b.left:SetMaxLines(alone and (self.emptyLines or 2) or 1) end
	end
	-- How many rows it shows at most (fewer than it has when the terminal
	-- is short).
	function col:Capacity()
		return math.min(#self.rows, self.max or #self.rows)
	end
	-- The whole section shown or hidden (its rows come back with Fill).
	function col:SetShown(on)
		self.hidden = not on
		if self.panel then self.panel:SetShown(on) end
		if on then self.title:Show() self.hair:Show() else
			self.title:Hide() self.hair:Hide()
			for _, b in ipairs(self.rows) do b:Hide() end
		end
	end
	-- (A list with no line says why over the whole row, and again on hover:
	-- the left text alone cut the sentence short.)
	-- A line: { left, right, item, tip, click, menu, deep, icon }.
	function col:Fill(lines, empty)
		local bare = true
		for r = 1, math.min(#lines, #self.rows) do if lines[r][3] or lines[r][8] then bare = false break end end
		for r, b in ipairs(self.rows) do
			local l = lines[r]
			if self.hidden or (self.max and r > self.max) or (l and l.rest) then
				b:Hide()
			elseif l then
				-- (One sentence and nothing else: the section is empty.)
				local wide = (l[2] or "") == ""
				-- (So does one too long for its row with nothing under it.)
				local alone = #lines == 1 and not l[3] and wide
				if not alone and wide and not l[3] and not l[8] and r < self:Capacity() and (not lines[r + 1] or lines[r + 1].rest) then
					b.left:SetText(l[1] or "")
					alone = T.TextWidth(b.left) > self.width - 40
				end
				self:Seat(b, alone, l[7] and true or false, bare, wide)
				b.left:SetText(l[1] or "")
				b.right:SetText(ns.Coined(l[2] or ""))
				-- (Figures are never cut: past the room meant for them they take
				-- the words', up to six tenths of the row.)
				local takes = wide and rightWidth or math.min(math.max(rightWidth, math.floor(self.width * 0.6)), T.TextWidth(b.right) + 10)
				if takes ~= b.takes then
					if math.max(rightWidth, takes) ~= math.max(rightWidth, b.takes) then b.right:SetWidth(math.max(rightWidth, takes)) end
					b.takes = takes
					b.left:SetWidth(self:Room(b))
				end
				-- (false, not nil: a field left unset is never read as set)
				b.item, b.tip, b.click, b.menu = l[3] or false, l[4] or false, l[5] or false, l[6] or false
				local icon = l[8] or iconOf(l[3])
				if icon then b.icon:SetTexture(icon) b.icon:Show() else b.icon:Hide() end
				b:Show()
			elseif r == 1 and empty then
				self:Seat(b, true, false, true, true)
				b.left:SetText(TX.muted .. empty .. "|r")
				b.right:SetText("")
				b.item, b.tip, b.click, b.menu = false, { empty }, false, false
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
-- The colours are the style's, read when asked (GREEN, RED, GREY,
-- GOLD_TEXT: the text colours of the moment).
local TEXT_NAMES = { GREEN = "gain", RED = "loss", GREY = "muted", GOLD_TEXT = "accent" }
T.W = setmetatable({ text = text, surface = surface, hairline = hairline, iconOf = iconOf, money = money, short = short, column = column,
	GOLD = GOLD, SURFACE = SURFACE, HAIRLINE = HAIRLINE, CANVAS = CANVAS, EDGE = EDGE }, {
	__index = function(_, k) return TEXT_NAMES[k] and TX[TEXT_NAMES[k]] or nil end,
})

-- -------------------------------------------------------------------- tabs

-- ---------------------------------------------------------------- the home
-- Today, «Fammi fare oro» / «Make me gold», the home, top to bottom:
--   * one line: the gold the character has, the gold this session made,
--     the day's number when the app sent one, where the prices come from
--     and how old they are (today's figures on hover: T.FigureLines);
--   * the goal's card (T.FillGoal, below): the chips to choose one, or
--     its odds, its bar and, under the one action, its next steps;
--   * the one action now (Home.lua H.Hero): what, about how much, how
--     long, how sure, with one big button that does its first step (a
--     secure one when it opens a profession, the terminal being closed in
--     combat);
--   * the chips: Tutto · Farm · Creazioni · Compravendita / All · Farm ·
--     Craft · Trade, and the news, secondary, a chip of its own with the
--     count not read;
--   * the list: every opportunity of the chip's kinds ranked by the gold
--     an hour of the player's time (H.Ranking): each row its icon, what,
--     what it brings and how long, where and why, the gold an hour in big
--     figures and its action button; the rows with no figure yet (a farm
--     spot whose pace is not measured, a request with no fee) after them,
--     saying so. Never a figure made up.
-- The first time, before any price, only the welcome's steps
-- (Welcome.lua), with the button of the first one that has one where the
-- one action's goes.

-- Where its parts sit at the terminal's first size: the header line, the
-- hero card (its height, its button's width), the chips, the list (its
-- rows' height, the gold an hour's and the button's width). T.LayoutToday
-- widens them with the window and gives the list the rows the height
-- allows, up to `rowsMax` (the news up to `newsMax`).
local HOME = { left = 12, width = 736, header = -6, hero = -24, heroH = 84, heroButton = 220, chips = -116, chipH = 22, list = -145,
	rowH = 36, rateW = 104, buttonW = 88, rows = 7, rowsMax = 16, newsMax = 30, figures = 4,
	-- The figures at the top (T.StatCards): four cards in place of the
	-- header line, where the list keeps `cardRows` rows under them (cardsH:
	-- the room they take over the line's; 0 when the line shows).
	cards = 4, cardTop = -4, cardH = 54, cardGap = 8, cardRows = 4, cardsH = 0,
	-- The goal's card over the one action (its height with the gap under
	-- it; 0 when hidden) and the goal's next steps under the one action
	-- (T.FillGoal): the hero, the chips and the list move down by them.
	goalH = 0, stepsH = 0, stepH = 22, goalGap = 6 }
T.HOME = HOME

-- The chips over the list (Home.lua H.FILTERS), and the news.
T.CHIPS = { "all", "farm", "craft", "trade", "news" }
T.filter = "all"

local function chipLabel(id)
	if id == "all" then return ns.T("Tutto", "All") end
	if id == "farm" then return ns.T("Farm", "Farm") end
	if id == "craft" then return ns.T("Creazioni", "Craft") end
	if id == "trade" then return ns.T("Compravendita", "Trade") end
	local unseen = ns.News and ns.News.Unseen() or 0
	return unseen > 0 and string.format(ns.T("Novità · %d", "News · %d"), unseen) or ns.T("Novità", "News")
end
T.ChipLabel = chipLabel

-- A chip chosen: the list shows its kinds (or the news).
function T.SetFilter(id)
	local known = false
	for _, c in ipairs(T.CHIPS) do if c == id then known = true end end
	T.filter = known and id or "all"
	T.Refresh()
	return T.filter
end

-- The rows that bring almost nothing (Home.lua H.PENNIES) shown again:
-- the «Mostra tutto» / «Show all» chip, remembered for the account
-- (settings.todayAll).
function T.AllRows()
	return (ns.db and ns.db.settings and ns.db.settings.todayAll == true) or false
end

function T.SetAllRows(on)
	if ns.db then ns.db.settings.todayAll = on and true or nil end
	T.Refresh()
	return T.AllRows()
end

-- The chip's words: how many rows it would show, while they are left out.
function T.AllRowsLabel(hidden)
	if T.AllRows() or (tonumber(hidden) or 0) <= 0 then return ns.T("Mostra tutto", "Show all") end
	return string.format(ns.T("Mostra tutto (+%d)", "Show all (+%d)"), hidden)
end

-- Today's figures, for the header line's hover: with the app's data its
-- number, the gold the plan spends, this session's gold and the
-- enchanting requests (T.CycleLines); without it this session's gold and
-- the requests; the next event the app knows of. At most HOME.figures
-- rows.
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

-- Where the prices come from and how old they are: «prezzi dall'app, 3 h
-- fa» (in red after 12 hours), «prezzi dalla tua scansione di 12 min fa»,
-- Auctionator's, those that come with the addon with their date, or what
-- to do for some.
function T.PricesText()
	local d = data()
	if d then
		local hours = math.max(0, (ns.Now() - (ns.AppPriced(d) or ns.Now())) / 3600)
		local s = string.format(ns.T("prezzi dall'app, %s", "prices from the app, %s"), ns.AgoText(hours * 3600))
		-- Old because the app cannot reach their source: nothing to load.
		if d.cutOff == true and hours >= 2 then s = s .. " · " .. ns.T("l'app non riesce a scaricarne di nuovi", "the app cannot download new ones") end
		return hours > 12 and (TX.loss .. s .. "|r") or s
	end
	local scan = ns.Scan and ns.Scan.AgeText and ns.Scan.AgeText()
	if scan then return string.format(ns.T("prezzi dalla tua %s", "prices from your %s"), scan) end
	local source = ns.Welcome and ns.Welcome.Prices and ns.Welcome.Prices()
	local from = source == "auctionator" and ns.T("prezzi di Auctionator", "prices from Auctionator")
		or source == "pack" and ns.Pack and ns.Pack.SourceText and ns.Pack.SourceText()
	if from and from ~= "" then return string.format(ns.T("%s: per quelli di oggi apri la casa d'aste", "%s: open the auction house for today's"), from) end
	return ns.T("ancora nessun prezzo: apri la casa d'aste", "no prices yet: open the auction house")
end

-- Today's one line: «Oro: 312g · in questa sessione +4g 20s · Oggi circa
-- 38 g (tra 21 e 52)». Where the prices come from and how old they are is
-- the footer's, said once for every tab (T.Footer); here on hover.
function T.HeaderLine()
	local parts = {}
	if GetMoney then parts[1] = string.format(ns.T("Oro: %s", "Gold: %s"), short(GetMoney())) end
	local S = ns.Session
	local gold = S and S.SessionGold and S.SessionGold()
	if gold then
		local colour = gold:sub(1, 1) == "-" and TX.loss or TX.gain
		parts[#parts + 1] = string.format(ns.T("in questa sessione %s", "this session %s"), colour .. gold .. "|r")
	end
	local today = type(ns.Lists().today) == "table" and ns.Lists().today or nil
	if today then parts[#parts + 1] = TX.accent .. T.Headline(today) .. "|r" end
	return table.concat(parts, "  ·  ")
end

-- The figures at the top of Today, each a card: { glyph, label, figure,
-- sub, tint (the glyph's colour), tip (its lines on hover), click }. The
-- gold and what this session made of it; the day's number (the app's plan),
-- else the best pay of the list; what is on sale, and how many to check
-- again; what waits at the mailbox. A figure nobody knows is a dash, with
-- how to have it.
function T.StatCards()
	local out = {}
	local S, A, c = ns.Session, ns.Auctions, ns.Char and ns.Char()
	-- The gold.
	local start = S and tonumber(S.startMoney)
	local moved = start and GetMoney and (GetMoney() - start) or 0
	out[1] = { glyph = "coin", label = ns.T("Il tuo oro", "Your gold"), figure = short((GetMoney and GetMoney()) or 0),
		sub = moved ~= 0 and string.format(ns.T("%s in sessione", "%s this session"), (moved < 0 and TX.loss .. "-" or TX.gain .. "+") .. short(math.abs(moved)) .. "|r")
			or ns.T("come a inizio sessione", "as the session began"), tint = "accent", tip = T.HeaderTip, click = ns.EarningsUI and function() T.Select("gold") end or nil }
	-- The day.
	local today = type(ns.Lists().today) == "table" and ns.Lists().today or nil
	if today and tonumber(today.lines) ~= 0 then
		local lo, mid, hi = tonumber(today.p10), tonumber(today.p50), tonumber(today.p90)
		out[2] = { glyph = "rise", label = ns.T("Il piano di oggi", "Today's plan"), figure = "~" .. T.Gold(mid or today.mean) .. "g",
			sub = (lo and mid and hi) and string.format(ns.T("tra %d e %d g", "%d to %dg"), T.Gold(lo), T.Gold(hi)) or ns.T("senza fascia", "no range"), tint = "gain",
			tip = function() return T.CycleLines()[1][4] end, click = toProduction }
	else
		local best = ns.Home and ns.Home.Ranking and ns.Home.Ranking("all", 1, true)[1]
		local paid = best and tonumber(best.rate) and best.rate > 0
		out[2] = { glyph = "rise", label = ns.T("Resa migliore adesso", "Best pay right now"), figure = paid and ns.Home.RateFigure(best) or "—",
			sub = paid and ns.T("all'ora, la prima della lista", "an hour, the first of the list") or ns.T("servono i prezzi di oggi", "today's prices needed"), tint = "gain",
			tip = paid and function() return T.OpportunityTip(best) end or function() return { ns.T("Resa migliore adesso", "Best pay right now"), T.PricesText() } end }
	end
	-- On sale: what would come after the cut, were all of it to sell.
	local seen = type(c) == "table" and type(c.seen) == "table" and tonumber(c.seen.auctions)
	local n, worth, now = 0, 0, ns.Now()
	for _, a in ipairs(seen and type(c.auctions) == "table" and c.auctions or {}) do
		if a.s ~= 1 and not (tonumber(a.t) and seen + a.t <= now) then
			n = n + 1
			worth = worth + (tonumber(a.p) or 0) * (tonumber(a.n) or 1) * (a.h == "neutral" and 0.85 or 0.95)
		end
	end
	local under = S and S.UndercutSentence and select(2, S.UndercutSentence()) or 0
	out[3] = { glyph = "tag", label = ns.T("In vendita", "On sale"), figure = seen and short(math.floor(worth + 0.5)) or "—",
		sub = not seen and ns.T("apri la casa d'aste", "open the auction house") or n == 0 and ns.T("nessuna asta", "no auctions")
			or (n == 1 and ns.T("1 asta", "1 auction") or string.format(ns.T("%d aste", "%d auctions"), n))
				.. (under > 0 and (" · " .. TX.warn .. string.format(ns.T("%d da rivedere", "%d to check"), under) .. "|r") or ""),
		tint = under > 0 and "warn" or "soft", click = function() T.Select("sell") end,
		tip = function()
			return { ns.T("In vendita", "On sale"), ns.T("Quanto incassi se si vende tutto quello che hai all'asta, dopo il taglio; com'era l'ultima volta che l'hai aperta.",
				"What you take if everything you have at auction sells, after the cut; as it was when you last opened it."), (S.UndercutSentence()) }
		end }
	-- At the mailbox.
	local w = A and A.Waiting and A.Waiting(c) or { n = 0, gold = 0 }
	local e = S and not S.mailSeen and A and A.EndedAway and A.EndedAway(c) or { n = 0, upTo = 0 }
	local sold, ended = tonumber(w.n) or 0, tonumber(e.n) or 0
	local parts = {}
	if sold > 0 then parts[1] = sold == 1 and ns.T("1 venduta", "1 sold") or string.format(ns.T("%d vendute", "%d sold"), sold) end
	if ended > 0 then parts[#parts + 1] = ended == 1 and ns.T("1 finita", "1 ended") or string.format(ns.T("%d finite", "%d ended"), ended) end
	-- (A sale whose price nobody told is not worth nothing: a dash, or «at
	-- least» what the others bring.)
	local got = tonumber(w.gold) or 0
	local taken = got <= 0 and "—" or (tonumber(w.unpriced) or 0) > 0 and string.format(ns.T("almeno %s", "at least %s"), short(got)) or short(got)
	out[4] = { glyph = "mail", label = ns.T("Alla cassetta", "At the mailbox"),
		figure = sold > 0 and taken or ended > 0 and string.format(ns.T("fino a %s", "up to %s"), short(e.upTo)) or short(0),
		sub = parts[1] and table.concat(parts, " · ") or ns.T("niente da ritirare", "nothing to collect"), tint = parts[1] and "gain" or "soft",
		tip = function()
			return { ns.T("Alla cassetta", "At the mailbox"), (S and S.WaitingText and S.WaitingText()) or ns.T("Le aste vendute e quelle finite che non hai ancora ritirato.", "The auctions sold, and those over, that you have not collected yet.") }
		end }
	return out
end

-- The header line's hover: today's figures, one a line.
function T.HeaderTip()
	local tip = { ns.T("Oggi", "Today") }
	for _, l in ipairs(T.FigureLines()) do
		local right = tostring(l[2] or "")
		tip[#tip + 1] = tostring(l[1] or "") .. (right ~= "" and (": " .. right) or "")
	end
	tip[#tip + 1] = T.PricesText()
	-- What waits on the other characters, one a line.
	local others = ns.Session and ns.Session.OtherLines and ns.Session.OtherLines() or {}
	if others[1] then
		tip[#tip + 1] = ns.T("Altri personaggi", "Other characters") .. ":"
		for k = 1, math.min(#others, 8) do tip[#tip + 1] = others[k] end
	end
	return tip
end

-- "+1g 20s" in green, a cost in red; whole gold from a gold up.
local function signed(v)
	v = tonumber(v) or 0
	return (v < 0 and TX.loss or TX.gain) .. (v < 0 and "-" or "+") .. short(math.abs(math.floor(v + 0.5))) .. "|r"
end

-- An opportunity at a glance: { left (what), right (what it brings and
-- how long), sub (where and why), rate (the gold an hour) }; a row with no
-- figure yet: nothing on the right, a dash for the rate.
function T.OpportunityText(o)
	local sub = tostring(o.where or "") .. ((o.why and o.why ~= "") and (((o.where and o.where ~= "") and " · " or "") .. o.why) or "")
	if not tonumber(o.rate) then return o.what, "", sub, TX.muted .. "—|r" end
	local H = ns.Home
	-- A stretch of the path to 300 is spent to level, not to earn: its cost
	-- on the left, no gold an hour.
	if o.kind == "path" then
		return o.what, signed(o.gold) .. "  " .. TX.muted .. H.MinutesText(o.minutes) .. "|r", sub, TX.muted .. ns.T("per salire", "to level") .. "|r"
	end
	return o.what, signed(o.gold) .. "  " .. TX.muted .. H.MinutesText(o.minutes) .. "|r", sub,
		(o.rate < 0 and TX.loss or TX.accent) .. H.RateWords(o) .. "|r"
end

-- A row's hover: the sum behind its place (Home.lua H.Tip); a row with no
-- figure yet says what it lacks.
function T.OpportunityTip(o)
	if tonumber(o.rate) and tonumber(o.gold) then return ns.Home.Tip(o) end
	local tip = { o.what }
	if o.where and o.where ~= "" then tip[#tip + 1] = o.where end
	if o.why and o.why ~= "" then tip[#tip + 1] = o.why end
	tip[#tip + 1] = ns.T("Nessuna cifra di oro all'ora: l'addon non ne inventa. Il suo posto nella lista viene quando c'è.", "No gold an hour figure: the addon never makes one up. Its place in the list comes once there is one.")
	return tip
end

-- The colour of a kind of news not read yet: what wants a look (an
-- undercut, a warning) in orange, what earns (a flip, a sale) in green.
local NEWS_COLOURS = { undercut = "warn", alert = "warn", vendor = "gain", sold = "gain" }

-- The news, as rows: newest first, those not read yet in white with a gold
-- dot, the rest in grey; how long ago on the right; the whole line and
-- what a click does on hover. A click marks it read and runs its action.
function T.NewsLines(limit)
	local N = ns.News
	local out = {}
	for _, e in ipairs(N and N.Items(limit or HOME.newsRows or 14) or {}) do
		local colour = NEWS_COLOURS[e.kind] and TX[NEWS_COLOURS[e.kind]]
		local words = N.Text(e)
		local left = e.seen and (TX.muted .. words .. "|r") or (TX.accent .. "•|r " .. (colour and (colour .. words .. "|r") or words))
		local tip = { e.seen and ns.T("Novità", "News") or ns.T("Novità da leggere", "News, unread"), words }
		local hint = N.ActionText(e.action)
		tip[#tip + 1] = hint or ns.T("Clic: segna come letta.", "Click: mark it read.")
		out[#out + 1] = { left, TX.muted .. N.Age(e.at) .. "|r", nil, tip, function()
			N.Open(e)
			T.Refresh()
		end, item = e }
	end
	return out
end

-- What an opportunity, or the one action, shows without an item: a coin,
-- a sword for a kill, a flower for a herb, a fishing pole, the enchanter's
-- quill.
local KIND_ICONS = {
	farm = "Interface\\Icons\\INV_Sword_04", service = "Interface\\Icons\\Trade_Engraving", vendor = "Interface\\Icons\\INV_Misc_Coin_02",
	path = "Interface\\Icons\\INV_Misc_Note_01", default = "Interface\\Icons\\INV_Misc_Coin_01",
}
function T.KindIcon(o)
	if type(o) ~= "table" then return KIND_ICONS.default end
	local icon = iconOf(o.item)
	if icon then return icon end
	if o.kind == "farm" and type(o.farm) == "string" then
		local k = o.farm:sub(1, 1)
		if k == "o" then return "Interface\\Icons\\INV_Misc_Flower_02" end
		if k == "f" then return "Interface\\Icons\\Trade_Fishing" end
	end
	return KIND_ICONS[o.kind] or KIND_ICONS.default
end
-- The one action's (Home.lua H.Hero): its row's, its item's, the farm's.
function T.HeroIcon(hero)
	hero = hero or {}
	local farm = hero.source == "trip" or hero.source == "farming"
	return T.KindIcon(hero.o or { item = hero.item, kind = farm and "farm" or nil, farm = hero.farm })
end

-- Sentences on hover, the first as the title; `hint`: what a click does, in
-- grey under them.
local function showLines(owner, lines, hint)
	if not (GameTooltip and type(lines) == "table" and lines[1]) then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	for i, line in ipairs(lines) do
		if i == 1 then GameTooltip:AddLine(tostring(line), GOLD[1], GOLD[2], GOLD[3]) else GameTooltip:AddLine(tostring(line), 1, 1, 1, true) end
	end
	if hint then GameTooltip:AddLine(hint, 0.6, 0.6, 0.6, true) end
	GameTooltip:Show()
end

-- A secure button that opens a profession (a click of the player's, as in
-- the spellbook), with the recipe to pick once it opens (Home.lua
-- H.PickOnOpen). Its spell changes only out of combat.
local function openButton(parent, width, height, kind)
	local b = CreateFrame("Button", nil, parent, "SecureActionButtonTemplate,UIPanelButtonTemplate")
	Th.Button(b, kind, true)
	b:SetSize(width, height)
	b:RegisterForClicks("AnyUp", "AnyDown")
	b:SetAttribute("type", "spell")
	b:SetScript("PostClick", function(self)
		if self.spell and ns.Home then ns.Safe(ns.Home.PickOnOpen, self.spell, self.n) end
		if self.start then ns.Safe(ns.Home.Begin, self.start) end
		-- A step taken on the addon's advice (the session's summary).
		if ns.Recap then ns.Safe(ns.Recap.Acted, self.o) end
	end)
	b:Hide()
	return b
end

-- The short word a row's button says (the one action's button has room
-- for the whole label).
local function shortLabel(a)
	if not a then return "" end
	return a.short or a.label or ""
end

-- Where a row's words begin, after its icon.
local ROW_X = 44

-- A row of the list: its icon, what, what it brings and how long, where
-- and why, the gold an hour in big figures, its button (and a secure twin
-- for a profession to open); the sum on hover; a click on the row leads
-- to where it is done.
local function rankRow(parent)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(HOME.width, HOME.rowH - 2)
	glow(b)
	b.icon = Th.Icon(b:CreateTexture(nil, "ARTWORK"))
	b.icon:SetSize(28, 28)
	b.icon:SetPoint("LEFT", b, "LEFT", 6, 0)
	b.left = text(b, "body", 300)
	b.left:SetPoint("TOPLEFT", b, "TOPLEFT", ROW_X, -3)
	b.right = text(b, "body", 124, "RIGHT")
	b.sub = text(b, "small", 400)
	b.sub:SetPoint("TOPLEFT", b, "TOPLEFT", ROW_X, -19)
	b.rate = text(b, "figure", HOME.rateW, "RIGHT")
	b.go = Th.Button(CreateFrame("Button", nil, b, "UIPanelButtonTemplate"))
	b.go:SetSize(HOME.buttonW, 22)
	b.go:SetPoint("RIGHT", b, "RIGHT", -6, 0)
	b.go:SetScript("OnClick", function(self)
		local a = self.action
		if a and type(a.run) == "function" then
			local ok, err = pcall(a.run)
			if not ok then ns.RecordError(err) end
			if ok and err ~= false and ns.Recap then ns.Safe(ns.Recap.Acted, b.o) end
		end
		T.Refresh()
	end)
	b.go:Hide()
	b.open = openButton(b, HOME.buttonW, 22)
	b.open:SetPoint("RIGHT", b, "RIGHT", -6, 0)
	if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
	b:SetScript("OnClick", function(self, button)
		if itemMenu(self, self.o and self.o.item, button) or button == "RightButton" then return end
		if self.click then ns.Safe(self.click) end
	end)
	-- (The right click is said while there is room: H.TIP lines in all.)
	b:SetScript("OnEnter", function(self)
		local room = type(self.tip) == "table" and #self.tip < ns.Home.TIP
		showLines(self, self.tip, room and self.o and self.o.item and ns.Never and ns.T("Clic destro: mai questo oggetto, o il suo nome da copiare", "Right-click: never this item, or its name to copy") or nil)
	end)
	b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	b:Hide()
	return b
end

-- A chip: a small switch over the list, gold when chosen.
local function chipButton(parent, id)
	local b = Th.Chip(CreateFrame("Button", nil, parent, BACKDROP))
	b:SetSize(80, HOME.chipH)
	b.id = id
	b:SetScript("OnClick", function(self) ns.Safe(T.SetFilter, self.id) end)
	return b
end

-- ------------------------------------------------------- the goal's card
-- «Obiettivo da zero» on Today (Goal.lua G.Card says what; nothing here
-- works the odds out):
--   * no goal: one line that reads as a sentence, every word a chip to
--     click: «Obiettivo: [10g] [50g] [100g] … entro [1 settimana]
--     [2 settimane] [1 mese]». An amount and a deadline: two clicks, and
--     the goal is set (the usual play time, changed after). Never a typed
--     number. The small close button puts the invitation away (/ac goal
--     brings it back);
--   * a goal: the target and the deadline with the odds and the likely
--     day in one line (when no day is likely, said on a line of its own),
--     a bar from nothing to the target with the gold now, the one change
--     that helps most, and «Cambia» (the chips again,
--     the play time among them: one click changes one thing) and «Togli»;
--   * the first step is the one action under it (Home.lua H.Hero: its big
--     button, the bar's, the Next step key); the two after it in two slim
--     rows under the one action, each with its button where there is
--     something to press;
--   * reached, or the deadline passed: said, with the chips for the next.

-- The goal being chosen: { target, days, chip, changing }.
T.goalPick = nil

function T.GoalHidden()
	return (ns.db and ns.db.settings and ns.db.settings.goalInvite == false) or false
end

-- The invitation put away or brought back (remembered for the account).
function T.SetGoalHidden(on)
	if ns.db then
		if on then ns.db.settings.goalInvite = false else ns.db.settings.goalInvite = nil end
	end
	T.goalPick = nil
	T.Refresh()
	return T.GoalHidden()
end

-- A chip of the goal's card clicked: `group` "amount" | "span" | "chip",
-- or "longer" (the goal that is likely: Goal.lua G.Switch). The goal is
-- set as soon as an amount and a deadline are chosen. True when it was
-- set.
function T.PickGoal(group, value)
	local G = ns.Goal
	if not G then return false end
	if group == "longer" then
		T.goalPick = nil
		local done = G.Switch()
		T.Refresh()
		if ns.Hud and ns.Hud.Soon then ns.Hud.Soon() end
		return done
	end
	local pick = T.goalPick or {}
	T.goalPick = pick
	if group == "amount" then pick.target = value elseif group == "span" then pick.days = value elseif group == "chip" then pick.chip = value end
	local g = G.Get()
	local done = false
	-- The play time alone waits for the rest, unless a goal is being changed.
	if pick.target and pick.days and (group ~= "chip" or pick.changing) then
		-- (Its price chosen again: the item wanted stays.)
		local item = g and not g.done and g.target == pick.target and g.item or nil
		done = G.Set(pick.target, pick.days, pick.chip or (g and g.chip) or "usual", item)
		if done then T.goalPick = nil end
	end
	T.Refresh()
	if ns.Hud and ns.Hud.Soon then ns.Hud.Soon() end
	if ns.Welcome and ns.Welcome.RefreshSoon then ns.Welcome.RefreshSoon() end
	return done
end

-- «Cambia»: the chips again, with the goal's own chosen.
function T.ChangeGoal(on)
	local g = ns.Goal and ns.Goal.Get()
	T.goalPick = (on and g) and { target = g.target, days = g.days, chip = g.chip, changing = true } or nil
	T.Refresh()
end

function T.ClearGoal()
	T.goalPick = nil
	if ns.Goal then ns.Goal.Clear() end
	T.Refresh()
	if ns.Hud and ns.Hud.Soon then ns.Hud.Soon() end
end

local function goalChip(parent, group)
	local b = Th.Chip(CreateFrame("Button", nil, parent, BACKDROP))
	b:SetSize(60, HOME.chipH)
	b.group = group
	b:SetScript("OnClick", function(self) ns.Safe(T.PickGoal, self.group, self.value) end)
	b:SetScript("OnEnter", function(self) if self.tip then showLines(self, self.tip) end end)
	b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	b:Hide()
	return b
end

local function smallButton(parent, onClick)
	local b = Th.Button(CreateFrame("Button", nil, parent, "UIPanelButtonTemplate"))
	b:SetSize(70, 18)
	b:SetScript("OnClick", function() ns.Safe(onClick) end)
	b:Hide()
	return b
end

-- A slim row for a step after the first: its words, its button (and a
-- secure twin for a profession to open).
local function goalStepRow(parent)
	local b = CreateFrame("Button", nil, parent)
	b:SetSize(HOME.width, HOME.stepH - 2)
	glow(b)
	b.text = text(b, "body", 400)
	b.text:SetPoint("LEFT", b, "LEFT", ROW_X, 0)
	b.go = Th.Button(CreateFrame("Button", nil, b, "UIPanelButtonTemplate"))
	b.go:SetSize(HOME.buttonW, 18)
	b.go:SetPoint("RIGHT", b, "RIGHT", -6, 0)
	b.go:SetScript("OnClick", function(self)
		local a = self.action
		if a and type(a.run) == "function" then
			local ok, err = pcall(a.run)
			if not ok then ns.RecordError(err) end
			if ok and err ~= false and ns.Recap then ns.Safe(ns.Recap.Acted, b.o) end
		end
		T.Refresh()
	end)
	b.go:Hide()
	b.open = openButton(b, HOME.buttonW, 18)
	b.open:SetPoint("RIGHT", b, "RIGHT", -6, 0)
	b:SetScript("OnEnter", function(self) showLines(self, self.tip) end)
	b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	b:Hide()
	return b
end

function T.BuildGoal(p)
	local g = CreateFrame("Frame", nil, p, BACKDROP)
	surface(g, SURFACE)
	g:SetSize(HOME.width, 32)
	g:SetPoint("TOPLEFT", p, "TOPLEFT", HOME.left, HOME.hero)
	g.title = text(g, "normal", 500)
	g.title:SetPoint("TOPLEFT", g, "TOPLEFT", 12, -7)
	g.bar = Th.Meter(g, "bar")
	g.have = text(g, "muted", 240, "RIGHT")
	g.lever = text(g, "body", 500)
	g.note = text(g, "body", 500)
	-- The goal that is likely when this one is not, and its chip.
	g.longer = text(g, "body", 500)
	g.switch = goalChip(g, "longer")
	-- The sentence's words between the chips.
	g.words = { goal = text(g, "label"), by = text(g, "body"), play = text(g, "body") }
	Th.Ink(g.words.goal, "accent")
	g.amounts, g.spans, g.times = {}, {}, {}
	for i = 1, 5 do g.amounts[i] = goalChip(g, "amount") end
	for i = 1, 3 do g.spans[i] = goalChip(g, "span") end
	for i = 1, 3 do g.times[i] = goalChip(g, "chip") end
	g.change = smallButton(g, function() T.ChangeGoal(true) end)
	g.clear = smallButton(g, T.ClearGoal)
	g.cancel = smallButton(g, function() T.ChangeGoal(false) end)
	-- The gold for the item wanted is there: where it is bought. A goal
	-- reached: its line to copy. How the goals went, and a price that moved.
	g.buy = smallButton(g, function()
		if ns.Want.Buy() then return end
		local goal = ns.Goal.Get()
		ns.Items.Copy(ns.Items.Name(goal and goal.item) or "", ns.T("Asta chiusa: copia il nome e incollalo nella sua ricerca", "Auction house closed: copy the name and paste it in its search"))
	end)
	g.share = smallButton(g, function() ns.Want.Share() end)
	g.record = text(g, "muted", 500)
	g.moved = text(g, "body", 500)
	-- The invitation put away: the game's small close button.
	g.hide = Th.IconButton(g, "close", "×", 22, function() T.SetGoalHidden(true) end, function()
		return { ns.T("Nascondi", "Hide"), ns.T("Toglie l'invito da Oggi. /ac goal lo riporta.", "Takes the invitation off Today. /ac goal brings it back.") }
	end)
	g.hide:Hide()
	g:Hide()
	p.goal = g
	p.goalSteps = { goalStepRow(p), goalStepRow(p) }
end

-- A chip as wide as its words.
local function chipWidth(c)
	c.label:SetWidth(0)
	return math.max(36, math.min(160, T.TextWidth(c.label, 6) + (HOME.width < 700 and 10 or 16)))
end

-- The card's chips laid out as a sentence from `y` down, wrapping at the
-- card's width (less `right`, the room its buttons take on the first
-- line). `times`: the play time's chips too. Returns the y under them.
local function flowGoal(g, y, times, right)
	local G = ns.Goal
	local presets = G.Presets()
	local pick = T.goalPick or {}
	local current = G.Get()
	local x, first = 12, true
	local width = HOME.width - 12
	local gap = HOME.width < 700 and 3 or 5
	local function put(w, wide)
		local limit = width - (first and right or 0)
		if x + wide > limit and x > 12 then
			x, y, first = 12, y - HOME.chipH - 4, false
		end
		w:ClearAllPoints()
		w:SetPoint("TOPLEFT", g, "TOPLEFT", x, y)
		w:Show()
		x = x + wide + gap
	end
	local function word(fs, label)
		fs:SetText(label)
		fs:SetWidth(0)
		local wide = T.TextWidth(fs, 7) + 4
		fs:SetWidth(wide)
		put(fs, wide)
		-- (A word sits a little lower than a chip's top: its text's line.)
		fs:ClearAllPoints()
		fs:SetPoint("TOPLEFT", g, "TOPLEFT", x - wide - gap, y - 4)
	end
	local function chips(list, values, chosen)
		for i, c in ipairs(list) do
			local v = values[i]
			if v then
				c.value, c.tip = v.value, v.tip and { v.label, v.tip } or nil
				c.label:SetText(v.label)
				local wide = chipWidth(c)
				c:SetSize(wide, HOME.chipH)
				c.label:SetWidth(wide - 4)
				Th.Choose(c, v.value == chosen)
				put(c, wide)
			else
				c:Hide()
			end
		end
	end
	word(g.words.goal, ns.T("Obiettivo:", "Goal:"))
	chips(g.amounts, presets.amounts, pick.target)
	word(g.words.by, ns.T("entro", "within"))
	chips(g.spans, presets.spans, pick.days)
	if times then
		word(g.words.play, ns.T("giocando", "playing"))
		chips(g.times, presets.chips, pick.chip or (current and current.chip) or "usual")
	else
		g.words.play:Hide()
		for _, c in ipairs(g.times) do c:Hide() end
	end
	return y - HOME.chipH
end

-- A step's row from a step of the goal (`n`: its number).
local function fillGoalStep(b, step, n, acts)
	local G, H = ns.Goal, ns.Home
	b.text:SetText(TX.muted .. n .. ".|r " .. (step.text or G.StepText(step, acts)))
	local a, o = H.StepAction(step, acts)
	b.o, b.go.action = o, a
	b.tip = { step.text }
	local byKey = {}
	for _, act in ipairs(acts or {}) do byKey[act.key] = act end
	local first = byKey[step.keys[1]]
	if first and first.src and first.src ~= "" then b.tip[#b.tip + 1] = first.src end
	if first and first.learn and first.learn ~= "" then b.tip[#b.tip + 1] = first.learn end
	if InCombatLockdown and InCombatLockdown() then return end
	if a and a.kind == "open" then
		b.go:Hide()
		b.open:SetAttribute("spell", a.prof)
		b.open.spell, b.open.n, b.open.start = a.spell or false, a.n or false, a.start or false
		b.open.o = o
		b.open:SetText(shortLabel(a))
		b.open:Show()
	else
		b.open:Hide()
		if a and a.kind == "action" then
			b.go:SetText(shortLabel(a))
			b.go:Show()
		else
			b.go:Hide()
		end
	end
end

-- The goal's card and the steps' rows filled; the heights they take kept
-- in HOME.goalH and HOME.stepsH. `top`: where the card goes (under the
-- welcome's steps the first time). Returns true when a height changed
-- (the rest of Today is placed again).
function T.FillGoal(p, top, hero)
	local G = ns.Goal
	local g = p.goal
	local card = G and G.Card and G.Card()
	T.goalCard = card
	local wasGoal, wasSteps = HOME.goalH, HOME.stepsH
	p.goalTop = top or false
	local pick = T.goalPick
	local picking = card and (card.state == "none" or card.state == "achieved" or card.state == "expired" or (pick and pick.changing))
	for _, w in ipairs({ g.change, g.clear, g.cancel, g.hide, g.have, g.lever, g.note, g.bar, g.longer, g.switch, g.buy, g.share, g.record, g.moved }) do w:Hide() end
	if not card or (card.state == "none" and T.GoalHidden() and not pick) then
		g:Hide()
		HOME.goalH = 0
	else
		g:ClearAllPoints()
		g:SetPoint("TOPLEFT", p, "TOPLEFT", HOME.left, top or HOME.hero - HOME.cardsH)
		g:SetWidth(HOME.width)
		local y
		if picking then
			local right = 0
			local corner
			if card.state == "none" then
				g.hide:ClearAllPoints()
				g.hide:SetPoint("TOPRIGHT", g, "TOPRIGHT", -3, -5)
				g.hide:Show()
				right = 28
			elseif pick and pick.changing then
				corner = g.cancel
				corner:SetText(ns.T("Annulla", "Cancel"))
			end
			y = -6
			if card.state == "none" or (pick and pick.changing) then
				g.title:Hide()
			else
				-- Reached, or the deadline passed: said over the chips.
				local bx = -8
				if card.share then
					g.share:SetText(ns.T("Racconta", "Share"))
					g.share:ClearAllPoints()
					g.share:SetPoint("TOPRIGHT", g, "TOPRIGHT", bx, -5)
					g.share:Show()
					bx = bx - 74
				end
				if card.buy then
					g.buy:SetText(ns.T("Compralo", "Buy it"))
					g.buy:ClearAllPoints()
					g.buy:SetPoint("TOPRIGHT", g, "TOPRIGHT", bx, -5)
					g.buy:Show()
					bx = bx - 74
				end
				g.title:SetText(TX.accent .. card.title .. "|r")
				g.title:SetWidth(HOME.width - 24 + bx + 8)
				g.title:Show()
				y = -26
				if card.record then
					g.record:ClearAllPoints()
					g.record:SetPoint("TOPLEFT", g, "TOPLEFT", 12, y)
					g.record:SetWidth(HOME.width - 24)
					g.record:SetText(card.record)
					g.record:Show()
					y = y - 16
				end
			end
			if corner then
				corner:ClearAllPoints()
				corner:SetPoint("TOPRIGHT", g, "TOPRIGHT", -8, -7)
				corner:Show()
				right = 84
			end
			y = flowGoal(g, y, card.state ~= "none", right) - 6
		else
			for _, w in pairs(g.words) do w:Hide() end
			for _, list in ipairs({ g.amounts, g.spans, g.times }) do
				for _, c in ipairs(list) do c:Hide() end
			end
			-- The line has the card's whole width: its buttons sit on the
			-- bar's row.
			g.title:SetText(TX.white .. card.title .. "|r")
			g.title:SetWidth(HOME.width - 24)
			g.title:Show()
			g.change:SetText(ns.T("Cambia", "Change"))
			g.clear:SetText(ns.T("Togli", "Clear"))
			g.clear:ClearAllPoints()
			g.clear:SetPoint("TOPRIGHT", g, "TOPRIGHT", -8, -23)
			g.change:ClearAllPoints()
			g.change:SetPoint("TOPRIGHT", g, "TOPRIGHT", -82, -23)
			g.change:Show()
			g.clear:Show()
			-- From nothing to the target, with the gold now.
			local barW = math.max(60, HOME.width - 24 - 250 - 160)
			g.bar:ClearAllPoints()
			g.bar:SetPoint("TOPLEFT", g, "TOPLEFT", 12, -31)
			g.bar:SetSize(barW, 6)
			g.bar:Show()
			g.bar:SetValue(card.progress or 0)
			g.have:ClearAllPoints()
			g.have:SetPoint("TOPRIGHT", g, "TOPRIGHT", -166, -26)
			g.have:SetText(card.have .. " · " .. string.format(ns.T("%d min al giorno", "%d min a day"), math.floor(card.goal.minutes + 0.5)))
			g.have:Show()
			y = -46
			if card.moved then
				g.moved:ClearAllPoints()
				g.moved:SetPoint("TOPLEFT", g, "TOPLEFT", 12, y)
				g.moved:SetWidth(HOME.width - 24)
				g.moved:SetText(card.moved)
				g.moved:Show()
				y = y - 16
			end
			if card.note then
				g.note:ClearAllPoints()
				g.note:SetPoint("TOPLEFT", g, "TOPLEFT", 12, y)
				g.note:SetWidth(HOME.width - 24)
				g.note:SetText(card.note)
				g.note:Show()
				y = y - 16
			end
			if card.lever then
				g.lever:ClearAllPoints()
				g.lever:SetPoint("TOPLEFT", g, "TOPLEFT", 12, y)
				g.lever:SetWidth(HOME.width - 24)
				g.lever:SetText(TX.muted .. card.lever .. "|r")
				g.lever:Show()
				y = y - 16
			end
			if card.longer then
				g.switch.label:SetText(card.switch)
				local wide = chipWidth(g.switch)
				g.switch:ClearAllPoints()
				g.switch:SetPoint("TOPRIGHT", g, "TOPRIGHT", -8, y + 2)
				g.switch:SetSize(wide, HOME.chipH)
				g.switch.label:SetWidth(wide - 4)
				Th.Choose(g.switch, false)
				g.switch.tip = { card.switch, card.longer }
				g.switch:Show()
				g.longer:ClearAllPoints()
				g.longer:SetPoint("TOPLEFT", g, "TOPLEFT", 12, y - 2)
				g.longer:SetWidth(HOME.width - 32 - wide)
				g.longer:SetText(card.longer)
				g.longer:Show()
				y = y - HOME.chipH - 2
			end
		end
		g:SetHeight(-y)
		g:Show()
		HOME.goalH = -y + HOME.goalGap
	end
	-- The steps after the first, under the one action.
	local steps = (card and not picking and card.steps) or {}
	local shown = 0
	-- (While the one action is another, the goal's own first step too.)
	local after = (not hero or (hero.source == "goal" and hero.step == steps[1])) and 1 or 0
	for i, b in ipairs(p.goalSteps) do
		local step = (not top) and steps[i + after]
		if step then
			fillGoalStep(b, step, i + after, card.acts)
			b:Show()
			shown = shown + 1
		else
			b:Hide()
			if not (InCombatLockdown and InCombatLockdown()) then b.open:Hide() end
		end
	end
	HOME.stepsH = shown > 0 and (shown * HOME.stepH + 4) or 0
	return wasGoal ~= HOME.goalH or wasSteps ~= HOME.stepsH
end

-- A card of the figures at the top: a line icon on a round block, the name,
-- the figure (large), a line under it.
local function statCard(parent)
	local b = CreateFrame("Button", nil, parent, BACKDROP)
	surface(b, SURFACE)
	b:SetSize(170, HOME.cardH)
	glow(b)
	b.well = Th.Block(b, "BORDER", "hover", nil, 6)
	b.well:ClearAllPoints()
	b.well:SetSize(32, 32)
	b.well:SetPoint("LEFT", b, "LEFT", 10, 0)
	b.glyph = Th.Glyph(b, "coin", 18, "accent") or false
	if b.glyph then b.glyph:SetPoint("CENTER", b.well, "CENTER", 0, 0) end
	b.label = text(b, "small", 110)
	b.figure = text(b, "number", 110)
	b.sub = text(b, "small", 110)
	b:SetScript("OnClick", function(self) if self.card and self.card.click then ns.Safe(self.card.click) end end)
	b:SetScript("OnEnter", function(self) ns.Safe(function() if self.card and self.card.tip then showLines(self, self.card.tip()) end end) end)
	b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	b:Hide()
	return b
end

-- A card placed at `x`, `y` of its pane, `w` wide; narrow, without its icon.
local function placeStat(b, parent, left, top, w)
	local icon = b.glyph and w >= 168
	local x = icon and 52 or 12
	b:SetSize(w, HOME.cardH)
	b:ClearAllPoints()
	b:SetPoint("TOPLEFT", parent, "TOPLEFT", left, top)
	for k, fs in ipairs({ b.label, b.figure, b.sub }) do
		fs:SetWidth(w - x - 8)
		fs:ClearAllPoints()
		fs:SetPoint("TOPLEFT", b, "TOPLEFT", x, ({ -6, -18, -38 })[k])
	end
	if icon then b.well:Show() b.glyph:Show() else b.well:Hide() if b.glyph then b.glyph:Hide() end end
end
T.W.statCard, T.W.placeStat = statCard, placeStat

-- The cards as wide as the pane gives.
local function layoutStats(p)
	local w = math.floor((HOME.width - (HOME.cards - 1) * HOME.cardGap) / HOME.cards)
	for i, b in ipairs(p.stats) do placeStat(b, p, HOME.left + (i - 1) * (w + HOME.cardGap), HOME.cardTop, w) end
end

local function fillStats(p)
	local on = HOME.cardsH > 0
	local cards = on and T.StatCards() or {}
	for i, b in ipairs(p.stats) do
		local c = cards[i]
		b.card = c or false
		if c then
			b.label:SetText(c.label)
			b.figure:SetText(ns.Coined(c.figure))
			b.sub:SetText(ns.Coined(c.sub or ""))
			if b.glyph then
				Th.SetGlyph(b.glyph, c.glyph)
				Th.Tint(b.glyph, c.tint or "soft")
			end
			b:Show()
		else
			b:Hide()
		end
	end
	if on then p.header:Hide() else p.header:Show() end
end

local function buildToday(p)
	-- The one line over everything.
	p.header = CreateFrame("Button", nil, p)
	p.header:SetSize(HOME.width, 16)
	p.header:SetPoint("TOPLEFT", p, "TOPLEFT", HOME.left, HOME.header)
	p.header.text = text(p.header, "body", HOME.width)
	p.header.text:SetPoint("LEFT", p.header, "LEFT", 2, 0)
	p.header:SetScript("OnEnter", function(self) ns.Safe(function() showLines(self, T.HeaderTip()) end) end)
	p.header:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	-- The figures, in a window tall enough: in the line's place.
	p.stats = {}
	for i = 1, HOME.cards do p.stats[i] = statCard(p) end
	-- The one action: a card with a gold edge, its icon, what (large), the
	-- figures, where and why, the big button on the right.
	p.hero = CreateFrame("Button", nil, p, BACKDROP)
	surface(p.hero, SURFACE)
	Th.Mark(p.hero, "barCap")
	p.hero:SetSize(HOME.width, HOME.heroH)
	p.hero:SetPoint("TOPLEFT", p, "TOPLEFT", HOME.left, HOME.hero)
	p.hero.icon = Th.Icon(p.hero:CreateTexture(nil, "ARTWORK"))
	p.hero.icon:SetSize(48, 48)
	p.hero.icon:SetPoint("LEFT", p.hero, "LEFT", 16, 0)
	-- (What the card is, small over the title.)
	p.hero.now = text(p.hero, "small", 400)
	Th.Ink(p.hero.now, "accent")
	p.guideTitle = text(p.hero, "hero", 400)
	p.heroFigures = text(p.hero, "normal", 400)
	p.guideLines = { text(p.hero, "body", 400) }
	if p.hero.RegisterForClicks then p.hero:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
	p.hero:SetScript("OnClick", function(self, button)
		local o = T.hero and T.hero.o
		if itemMenu(self, o and o.item, button, T.hero) or button == "RightButton" then return end
		if o and o.click then ns.Safe(o.click) end
	end)
	p.hero:SetScript("OnEnter", function(self)
		local hero = T.hero
		local hint = hero and ns.NotNow and ns.NotNow.Hint(hero)
		if hero and (hero.tip or hint) then showLines(self, hero.tip or { hero.title }, hint) end
	end)
	p.hero:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	-- Its button: the step's own, or the opportunity's first step (Home.lua
	-- H.Press); the welcome's step's the first time. A profession opens by
	-- the secure twin beside it.
	p.guideButton = Th.Button(CreateFrame("Button", nil, p, "UIPanelButtonTemplate"), "primary")
	p.guideButton:SetSize(HOME.heroButton, 30)
	p.guideButton:SetScript("OnClick", function(self)
		if self.step then
			if ns.Welcome then ns.Safe(ns.Welcome.Press, self.step) end
		elseif ns.Home and T.hero then
			ns.Safe(ns.Home.Press, T.hero)
		end
		T.Refresh()
	end)
	p.guideOpen = openButton(p, HOME.heroButton, 30, "primary")
	local level = p.hero.GetFrameLevel and tonumber((p.hero:GetFrameLevel()))
	if level then
		if p.guideButton.SetFrameLevel then p.guideButton:SetFrameLevel(level + 3) end
		if p.guideOpen.SetFrameLevel then p.guideOpen:SetFrameLevel(level + 3) end
	end
	T.BuildGoal(p)
	-- The chips, the note on the right of them.
	p.chips = {}
	for i, id in ipairs(T.CHIPS) do
		p.chips[i] = chipButton(p, id)
	end
	-- After them, while the list leaves rows out: «Mostra tutto».
	p.allRows = chipButton(p, "allRows")
	p.allRows:SetScript("OnClick", function() ns.Safe(T.SetAllRows, not T.AllRows()) end)
	p.allRows:SetScript("OnEnter", function(self)
		showLines(self, { ns.T("Mostra tutto", "Show all"),
			string.format(ns.T("Le righe che rendono quasi niente accanto alle altre (meno di un decimo della migliore e meno di %s) restano fuori dalla lista finché non le chiedi. Un clic le mostra, e resta così.",
				"Rows that bring almost nothing beside the others (under a tenth of the best one and under %s) stay out of the list until you ask. A click shows them, and stays so."),
				ns.Home and ns.Home.RateText(ns.Home.PENNIES) or "") })
	end)
	p.allRows:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	p.allRows:Hide()
	p.opps = { rows = {} }
	p.opps.title = text(p, "muted", 220, "RIGHT")
	p.opps.title:SetText(ns.T("oro per ora del tuo tempo", "gold per hour of your time"))
	p.opps.empty = text(p, "muted", HOME.width)
	if p.opps.empty.SetWordWrap then p.opps.empty:SetWordWrap(true) end
	for r = 1, HOME.rowsMax do p.opps.rows[r] = rankRow(p) end
	-- The news, where the list goes when its chip is chosen.
	p.news = column(p, ns.T("Novità", "News"), HOME.left, HOME.list, HOME.width, HOME.newsMax, 64)
	p.news:SetShown(false)
	p.markRead = Th.Button(CreateFrame("Button", nil, p, "UIPanelButtonTemplate"))
	p.markRead:SetSize(150, 18)
	p.markRead:SetText(ns.T("Segna tutto come letto", "Mark all read"))
	p.markRead:SetScript("OnClick", function()
		if ns.News then ns.News.MarkAllRead() end
		T.Refresh()
	end)
	p.markRead:Hide()
	-- The first time: the welcome's steps, each ticked when done.
	p.steps = {}
	for i = 1, 5 do
		local st = { card = Th.Panel(p), sign = Th.Glyph(p, "tick", 20, "accent") or false }
		-- (The game's own mark of a step done or not, without the addon's.)
		st.tick = p:CreateTexture(nil, "ARTWORK")
		st.tick:SetSize(22, 22)
		st.text = text(p, "label", 560)
		st.note = text(p, "body", 560)
		p.steps[i] = st
	end
	p.stepsTitle = text(p, "title", 420)
	p.stepsTitle:SetPoint("TOPLEFT", p, "TOPLEFT", HOME.left, -12)
end

-- The welcome's steps on the tab, or hidden (`steps` nil).
local STEP_GLYPHS = { open = "hammer", auction = "coin", goal = "goal" }
local function fillSteps(p, steps)
	p.stepsTitle:SetText(steps and (TX.accent .. string.format(ns.T("Per cominciare, %d passi:", "To start, %d steps:"), #steps) .. "|r") or "")
	if steps then p.stepsTitle:Show() else p.stepsTitle:Hide() end
	-- A step every 54 pixels, closer in a short window, so the goal's
	-- chips under them stay inside the pane.
	local gap = math.max(42, math.min(54, math.floor(((p.paneH or 400) - 84) / #p.steps)))
	p.stepsGap = gap
	for i, st in ipairs(p.steps) do
		local step = steps and steps[i]
		st.card:SetShown(step ~= nil)
		if step then
			local y = -44 - (i - 1) * gap
			st.card:Place(HOME.left, y, HOME.width, gap - 6)
			local mark = st.sign or st.tick
			mark:ClearAllPoints()
			mark:SetPoint("LEFT", p, "TOPLEFT", HOME.left + 16, y - (gap - 6) / 2)
			st.text:ClearAllPoints()
			st.text:SetPoint("TOPLEFT", p, "TOPLEFT", HOME.left + 52, y - (gap - 6) / 2 + 17)
			st.note:ClearAllPoints()
			st.note:SetPoint("TOPLEFT", p, "TOPLEFT", HOME.left + 52, y - (gap - 6) / 2 - 1)
			if st.sign then
				Th.SetGlyph(st.sign, step.done and "tick" or STEP_GLYPHS[step.key] or "arrow")
				Th.Tint(st.sign, step.done and "gain" or "accent")
				st.sign:Show()
			else
				st.tick:SetTexture(step.done and "Interface\\RaidFrame\\ReadyCheck-Ready" or "Interface\\RaidFrame\\ReadyCheck-Waiting")
				st.tick:Show()
			end
			local words = i .. ". " .. step.title
			st.text:SetText(step.done and TX.muted .. words .. "|r" or words)
			st.note:SetText(TX.muted .. (step.note or "") .. (step.more and (" · " .. step.more) or "") .. "|r")
			st.text:Show() st.note:Show()
		else
			st.tick:Hide() st.text:Hide() st.note:Hide()
			if st.sign then st.sign:Hide() end
		end
	end
end

-- The one action's buttons where they go: on the hero card's right, or
-- (the first time) at the top right of the tab, for the welcome's step.
-- Secure: placed out of combat only.
local function placeButtons(p, welcome)
	if InCombatLockdown and InCombatLockdown() then return end
	for _, b in ipairs({ p.guideButton, p.guideOpen }) do
		b:ClearAllPoints()
		if welcome then
			b:SetWidth(HOME.heroButton)
			b:SetPoint("TOPRIGHT", p, "TOPRIGHT", -16, -12)
		else
			b:SetPoint("RIGHT", p.hero, "RIGHT", -14, 0)
		end
	end
end

-- The button of the welcome's first step that has one, where the one
-- action's goes: a secure one when it opens a profession.
local function fillStepButton(p, steps)
	if InCombatLockdown and InCombatLockdown() then return end
	placeButtons(p, true)
	local b, step = ns.Welcome.MainButton(steps)
	-- (false, not nil: a field left unset is never read as set)
	p.guideButton.key, p.guideButton.step = false, false
	if b and b.kind == "open" then
		p.guideButton:Hide()
		ns.Home.Arm(p.guideOpen, b)
		p.guideOpen.spell = false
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

-- The parts of the home shown or hidden (the first time only the steps).
local function showHome(p, on)
	for _, w in ipairs({ p.header, p.hero, p.guideTitle, p.heroFigures, p.guideLines[1], p.opps.title, p.opps.empty }) do
		if on then w:Show() else w:Hide() end
	end
	if not on then for _, b in ipairs(p.stats) do b:Hide() end end
	for _, c in ipairs(p.chips) do if on then c:Show() else c:Hide() end end
	if not on then
		p.allRows:Hide()
		for _, b in ipairs(p.opps.rows) do b:Hide() end
		p.news:SetShown(false)
		p.news:Fill({})
		p.markRead:Hide()
		p.guideButton:Hide()
		if not (InCombatLockdown and InCombatLockdown()) then p.guideOpen:Hide() end
	end
end

-- The one action (Home.lua H.Hero) on the card: what, the figures (about
-- how much, how long, how sure, the gold an hour), where and why or the
-- guide's line, and its one button. Kept in T.hero for the button and the
-- hover.
local HERO_X = 78
-- The room of its texts: what its button leaves. In a narrow window the
-- button is as wide as its words, not more (never in combat: one of the
-- two is secure).
function T.HeroRoom(p, button)
	if not (InCombatLockdown and InCombatLockdown()) then
		local bw = HOME.heroButton
		if button and HOME.width < 700 then
			local chars = ns.Results and ns.Results.Chars and ns.Results.Chars(button.label or "") or 0
			bw = math.max(120, math.min(bw, chars * 8 + 28))
		end
		p.heroButtonW = bw
		p.guideButton:SetWidth(bw)
		p.guideOpen:SetWidth(bw)
	end
	local inner = math.max(160, HOME.width - HERO_X - (p.heroButtonW or HOME.heroButton) - 28)
	for _, t in ipairs({ p.hero.now, p.guideTitle, p.heroFigures, p.guideLines[1] }) do t:SetWidth(inner) end
end

function T.FillHero(p, hero)
	local H = ns.Home
	hero = hero or (H and H.Hero and H.Hero())
	T.hero = hero
	if not hero then return end
	local opp = hero.source == "opportunity"
	T.HeroRoom(p, hero.button)
	-- A title too long for its line gives its last part (after « · », else
	-- after the colon) to the line under it: «Vendi 6× …» / «Prima prendilo
	-- dalla banca · …»; «2 delle tue aste sono vendute» / «Ritira alla
	-- cassetta».
	local title, tail = hero.title or "", nil
	p.guideTitle:SetText(title)
	if p.guideTitle.GetStringWidth and p.guideTitle.GetWidth and (tonumber((p.guideTitle:GetStringWidth())) or 0) > (tonumber((p.guideTitle:GetWidth())) or math.huge) then
		local head, rest = title:match("^(.-) · (.+)$")
		if not head then head, rest = title:match("^(.+): (.+)$") end
		if head then title, tail = head, rest:sub(1, 1):upper() .. rest:sub(2) end
	end
	-- One colour for the title whatever its source (the app's plan, the
	-- guide, an opportunity): white, what to do. Gold stays for the figure
	-- to compare (the gold an hour) and the chip chosen, so the eye reads
	-- what, then how much, the same way on every card.
	p.guideTitle:SetText(TX.white .. title .. "|r")
	p.hero.now:SetText(ns.T("Da fare adesso", "To do now"))
	local figures = hero.figures and (hero.figures .. (tonumber(hero.rate) and ("  ·  " .. TX.accent .. H.RateWords(hero) .. "|r") or "")) or nil
	p.heroFigures:SetText(figures or "")
	local detail = hero.detail or ""
	if tail then detail = tail .. (detail ~= "" and (" · " .. detail) or "") end
	p.guideLines[1]:SetText(opp and (TX.muted .. detail .. "|r") or detail)
	-- The lines it has, together in the middle of the card.
	local lines = { { p.hero.now, 15 }, { p.guideTitle, 21 } }
	if figures then lines[#lines + 1] = { p.heroFigures, 18 } end
	if detail ~= "" then lines[#lines + 1] = { p.guideLines[1], 15 } end
	local tall = 0
	for _, l in ipairs(lines) do tall = tall + l[2] end
	local y = -math.floor((HOME.heroH - tall) / 2 + 0.5)
	for _, l in ipairs(lines) do
		l[1]:ClearAllPoints()
		l[1]:SetPoint("TOPLEFT", p.hero, "TOPLEFT", HERO_X, y)
		y = y - l[2]
	end
	p.hero.icon:SetTexture(T.HeroIcon(hero))
	p.hero.icon:Show()
	local b = hero.button or { kind = "none" }
	p.guideButton.key = (b.kind == "guide" and b.key) or false
	p.guideButton.step = false
	-- Secure buttons change only out of combat.
	if InCombatLockdown and InCombatLockdown() then return end
	placeButtons(p, false)
	if b.kind == "open" then
		p.guideButton:Hide()
		ns.Home.Arm(p.guideOpen, b)
		p.guideOpen.spell, p.guideOpen.n = b.spell or false, b.n or false
		p.guideOpen.o = hero.o or hero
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

-- The chips: the one chosen in gold.
local function fillChips(p)
	for _, c in ipairs(p.chips) do
		c.label:SetText(chipLabel(c.id))
		Th.Choose(c, c.id == T.filter)
	end
end

-- What the list says when a chip has nothing to show: why, never a row
-- made up.
function T.EmptyText(filter)
	if filter == "farm" then
		local W = ns.World
		if W and W.Loaded and not W.Loaded() then
			return (W.state and W.state ~= "combat" and W.Why) and W.Why() or ns.T("Il catalogo del mondo si carica…", "The world catalogue is loading…")
		end
		return ns.T("Nessun posto noto con abbastanza dati qui per il tuo livello.", "No spot known with enough data here for your level.")
	elseif filter == "craft" then
		return ns.T("Nessuna creazione che renda ai prezzi di adesso: apri le tue professioni, e la casa d'aste per i prezzi.",
			"No craft that pays at today's prices: open your professions, and the auction house for prices.")
	elseif filter == "trade" then
		return ns.T("Nessuno scambio che renda adesso: la prossima scansione della casa d'aste ne cerca di nuovi.",
			"No trade that pays right now: the next auction house scan looks for new ones.")
	end
	return ns.T("Ancora nessuna opportunità ai prezzi di adesso: il prossimo passo qui sopra dice cosa fare.", "No opportunity at today's prices yet: the next step above says what to do.")
end

-- One row of the list from an opportunity (its button: Home.lua H.Action;
-- a secure one out of combat only).
local function fillRow(b, o)
	local left, right, sub, rate = T.OpportunityText(o)
	b.left:SetText(left or "")
	b.right:SetText(ns.Coined(right or ""))
	b.sub:SetText(sub or "")
	-- (A range is wider than one figure: in the small letters.)
	Th.Role(b.rate, o.low and "strong" or "figure")
	b.rate:SetText(ns.Coined(rate or ""))
	b.tip, b.click, b.o = T.OpportunityTip(o), o.click or false, o
	b.icon:SetTexture(T.KindIcon(o))
	b.icon:Show()
	local a = ns.Home.Action(o)
	b.go.action = a
	if InCombatLockdown and InCombatLockdown() then return end
	if a and a.kind == "open" then
		b.go:Hide()
		b.open:SetAttribute("spell", a.prof)
		b.open.spell, b.open.n, b.open.start = a.spell or false, a.n or false, a.start or false
		b.open.o = o
		b.open:SetText(shortLabel(a))
		b.open:Show()
	else
		b.open:Hide()
		if a and a.kind == "action" then
			b.go:SetText(shortLabel(a))
			b.go:Show()
		else
			b.go:Hide()
		end
	end
end

-- The note on the right of the chips («oro per ora del tuo tempo»), in
-- the room the chips leave it (`room`, pixels): shown only when it fits
-- whole there, in any language at any width. True when it fits.
function T.FitNote(p, room)
	local t = p.opps.title
	room = math.max(0, tonumber(room) or 0)
	t:SetWidth(math.max(1, room))
	local need
	for _, m in ipairs({ "GetUnboundedStringWidth", "GetStringWidth" }) do
		if not (need and need > 0) and type(t[m]) == "function" then need = tonumber((t[m](t))) end
	end
	-- (No measure from the client: about the small font's width a letter.)
	if not (need and need > 0) then need = (ns.Results and ns.Results.Chars and ns.Results.Chars(t:GetText() or "") or 0) * 5.5 end
	p.opps.fits = need <= room
	return p.opps.fits
end

-- The «Mostra tutto» chip after the others, while the list has rows that
-- bring almost nothing (`small` of them): gold once chosen (they show);
-- the note on the right keeps the room left.
function T.FillAllRows(p, small)
	local c = p.allRows
	small = tonumber(small) or 0
	local all = T.AllRows()
	local right = HOME.left + HOME.width
	if small > 0 then
		c.label:SetText(T.AllRowsLabel(small))
		local width = math.max(56, math.min(160, (ns.Results and ns.Results.Chars and ns.Results.Chars(c.label:GetText() or "") or 10) * 7 + 18))
		c:SetSize(width, HOME.chipH)
		c.label:SetWidth(width - 4)
		c:ClearAllPoints()
		c:SetPoint("TOPLEFT", p, "TOPLEFT", HOME.chipsEnd or HOME.left, p.chipsY or HOME.chips)
		Th.Choose(c, all)
		c:Show()
		T.FitNote(p, right - (HOME.chipsEnd or HOME.left) - width - 14)
	else
		c:Hide()
		T.FitNote(p, right - (HOME.chipsEnd or HOME.left) - 8)
	end
end

local function fillToday(p)
	local Wc = ns.Welcome
	if Wc and Wc.TodayFirst() then
		-- Only the welcome's steps: nothing else would have anything to say
		-- yet.
		local steps = Wc.Steps()
		showHome(p, false)
		fillSteps(p, steps)
		fillStepButton(p, steps)
		-- The goal's chips under the steps (the fourth is choosing one).
		T.FillGoal(p, -44 - #steps * (p.stepsGap or 54) - 4)
		-- (It takes no room of the home's, which is not shown.)
		HOME.goalH, HOME.stepsH = 0, 0
		if p.placed ~= HOME.cardsH then T.PlaceToday(p) end
		return
	end
	local P = ns.Perf
	local t0 = P and P.Clock()
	fillSteps(p, nil)
	showHome(p, true)
	if Wc and Wc.HomeShown then Wc.HomeShown() end
	local hero = ns.Home and ns.Home.Hero and ns.Home.Hero()
	p.header.text:SetText(T.HeaderLine())
	-- The goal's card first: what it takes moves the rest down.
	if T.FillGoal(p, nil, hero) or p.placed ~= HOME.goalH + HOME.stepsH + HOME.cardsH then T.PlaceToday(p) end
	fillStats(p)
	T.FillHero(p, hero)
	fillChips(p)
	-- The farm spots come with the world catalogue: loaded once, put off.
	if ns.Home and ns.Home.WantWorld then ns.Home.WantWorld() end
	local S = ns.Services
	T.todayRequests = (S and S.Enchanter and S.Enchanter() and S.ToFulfil) and #S.ToFulfil() or 0
	if T.filter == "news" then
		for _, b in ipairs(p.opps.rows) do b:Hide() end
		p.opps.title:Hide()
		T.FillAllRows(p, 0)
		local room = math.max(1, math.min(HOME.newsMax, HOME.newsRows or 10))
		local news = T.NewsLines(room)
		local unseen = ns.News and ns.News.Unseen() or 0
		p.news:SetTitle(unseen > 0 and string.format(ns.T("Novità · %d da leggere", "News · %d unread"), unseen) or ns.T("Novità", "News"))
		p.news:Place(p.listY or HOME.list, room)
		p.news:SetShown(true)
		p.news:Fill(news, ns.T("Nessuna novità per ora.", "No news for now."))
		if #news > 0 then
			p.markRead:Show()
			if unseen > 0 then p.markRead:Enable() else p.markRead:Disable() end
		else
			p.markRead:Hide()
		end
		p.opps.empty:SetText("")
		p.opps.empty:Hide()
	else
		p.news:SetShown(false)
		p.news:Fill({})
		p.markRead:Hide()
		-- The rows that bring almost nothing left out, unless asked.
		local list, small = {}, 0
		if ns.Home then
			list, small = ns.Home.Ranking(T.filter, HOME.rows, true)
			if T.AllRows() then list = ns.Home.Ranking(T.filter, HOME.rows) end
		end
		T.FillAllRows(p, small)
		if #list > 0 and p.opps.fits ~= false then p.opps.title:Show() else p.opps.title:Hide() end
		for r, b in ipairs(p.opps.rows) do
			local o = r <= HOME.rows and list[r]
			if o then
				fillRow(b, o)
				b:Show()
			else
				b:Hide()
				if not (InCombatLockdown and InCombatLockdown()) then b.open:Hide() end
			end
		end
		if #list == 0 then
			p.opps.empty:SetText(TX.muted .. T.EmptyText(T.filter) .. "|r")
			p.opps.empty:Show()
		else
			p.opps.empty:SetText("")
			p.opps.empty:Hide()
		end
	end
	if P then P.Add("today", P.Clock() - t0) end
end

-- Today at the pane's width and height (`w`, `h`): every part as wide as
-- the pane; the list takes the rows the height gives (the news too).
function T.LayoutToday(p, w, h)
	HOME.width = math.max(300, w - 2 * HOME.left)
	p.paneH = h
	p.header:SetWidth(HOME.width)
	p.header.text:SetWidth(HOME.width - 4)
	p.hero:SetWidth(HOME.width)
	T.HeroRoom(p, T.hero and T.hero.button)
	-- The chips from the left, as wide as their words (in a small font
	-- under 64); the note at the right.
	local x = HOME.left
	for _, c in ipairs(p.chips) do
		local width = math.max(56, math.min(120, (ns.Results and ns.Results.Chars and ns.Results.Chars(chipLabel(c.id)) or 8) * 7 + 18))
		c:SetSize(width, HOME.chipH)
		c.label:SetWidth(width - 4)
		c.x = x
		x = x + width + 6
	end
	HOME.chipsEnd = x + 6
	p.opps.title:SetWidth(math.max(60, HOME.left + HOME.width - x - 8))
	p.opps.empty:SetWidth(HOME.width - 8)
	local textW = HOME.width - ROW_X - HOME.rateW - HOME.buttonW - 24
	for _, b in ipairs(p.goalSteps) do
		b:SetWidth(HOME.width)
		b.text:SetWidth(math.max(60, HOME.width - ROW_X - HOME.buttonW - 18))
	end
	for _, b in ipairs(p.opps.rows) do
		b:SetWidth(HOME.width)
		b.left:SetWidth(math.max(60, textW - 128))
		b.sub:SetWidth(math.max(60, textW))
		b.right:ClearAllPoints()
		b.right:SetPoint("TOPRIGHT", b, "TOPLEFT", ROW_X + textW, -3)
		b.rate:ClearAllPoints()
		b.rate:SetPoint("RIGHT", b, "RIGHT", -(HOME.buttonW + 18), 0)
	end
	p.news:Resize(HOME.left, HOME.width)
	for _, st in ipairs(p.steps) do
		st.text:SetWidth(HOME.width - 64)
		st.note:SetWidth(HOME.width - 64)
	end
	layoutStats(p)
	T.PlaceToday(p)
end

-- Today's parts from the top down, at the heights the goal's card and its
-- steps take now (HOME.goalH, HOME.stepsH; T.FillGoal): the one action,
-- the steps after the first, the chips, the list with the rows the height
-- left gives (the news too). Out of combat only (the rows hold secure
-- buttons).
function T.PlaceToday(p)
	if InCombatLockdown and InCombatLockdown() then return end
	local goal, steps = HOME.goalH, HOME.stepsH
	local h = p.paneH or 0
	-- The figures' cards, where the list keeps its rows all the same.
	local cards = HOME.cardH + HOME.cardGap - HOME.cardTop + HOME.hero
	HOME.cardsH = (h - 8 + HOME.list - goal - steps - cards) / HOME.rowH >= HOME.cardRows and cards or 0
	goal = goal + HOME.cardsH
	local down = goal + steps
	p.placed = down
	HOME.rows = math.max(1, math.min(HOME.rowsMax, math.floor((h - 8 + HOME.list - down) / HOME.rowH)))
	HOME.newsRows = math.max(1, math.min(HOME.newsMax, math.floor((h - 8 + HOME.list - down - COL_HEAD) / ROW_STEP)))
	-- (Under the figures at home; under the welcome's steps where it was put.)
	if not p.goalTop then
		p.goal:ClearAllPoints()
		p.goal:SetPoint("TOPLEFT", p, "TOPLEFT", HOME.left, HOME.hero - HOME.cardsH)
	end
	p.hero:ClearAllPoints()
	p.hero:SetPoint("TOPLEFT", p, "TOPLEFT", HOME.left, HOME.hero - goal)
	for i, b in ipairs(p.goalSteps) do
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", p, "TOPLEFT", HOME.left, HOME.hero - goal - HOME.heroH - 4 - (i - 1) * HOME.stepH)
	end
	local chips, list = HOME.chips - down, HOME.list - down
	for _, c in ipairs(p.chips) do
		c:ClearAllPoints()
		c:SetPoint("TOPLEFT", p, "TOPLEFT", c.x or HOME.left, chips)
	end
	p.chipsY = chips
	p.opps.title:ClearAllPoints()
	p.opps.title:SetPoint("TOPRIGHT", p, "TOPLEFT", HOME.left + HOME.width, chips - 4)
	p.markRead:ClearAllPoints()
	p.markRead:SetPoint("TOPRIGHT", p, "TOPLEFT", HOME.left + HOME.width, chips - 1)
	p.opps.empty:ClearAllPoints()
	p.opps.empty:SetPoint("TOPLEFT", p, "TOPLEFT", HOME.left + 4, list - 4)
	for r, b in ipairs(p.opps.rows) do
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", p, "TOPLEFT", HOME.left, list - (r - 1) * HOME.rowH)
	end
	p.listY = list
	p.news:Place(list, HOME.newsRows)
end

-- The page's two cards: the item's on the left (`w` wide, its content
-- `pad` in), the market's lists on the right; both from `top` down.
local BARS = 28
local MARKET = { left = 12, w = 364, pad = 12, gap = 10, top = -36, notes = 5 }
local function buildMarket(p)
	p.search = CreateFrame("EditBox", "AzerothCapitalTerminalSearch", p, "InputBoxTemplate")
	p.search:SetSize(MARKET.w - 12, 24)
	p.search:SetPoint("TOPLEFT", p, "TOPLEFT", 20, -4)
	p.search:SetAutoFocus(false)
	p.search:SetScript("OnEnterPressed", function(self)
		local id = T.Find(self:GetText())
		if self.ClearFocus then self:ClearFocus() end
		if id then ns.Safe(T.ShowItem, id) else T.panes.market.name:SetText(TX.muted .. ns.T("Oggetto non trovato: scrivi il nome esatto o l'ID.", "Item not found: type its exact name or ID.") .. "|r") end
	end)
	p.search:SetScript("OnEscapePressed", function(self) if self.ClearFocus then self:ClearFocus() end end)
	p.hint = Th.Search(p.search, ns.T("Cerca un oggetto: nome o ID, poi Invio", "Search for an item: name or ID, then Enter"), MARKET.w - 48)
	-- The full scan of the house, from here too.
	p.scan = Th.Button(CreateFrame("Button", nil, p, "UIPanelButtonTemplate"))
	p.scan:SetSize(150, 24)
	p.scan:SetPoint("TOPRIGHT", p, "TOPRIGHT", -12, -4)
	p.scan:SetText(ns.T("Scansiona l'asta", "Scan the auction house"))
	local words = p.scan.GetFontString and p.scan:GetFontString()
	p.scanW = math.max(150, type(words) == "table" and T.TextWidth(words) + 24 or 0)
	p.scan:SetWidth(p.scanW)
	p.scan:SetScript("OnClick", function()
		ns.Safe(ns.Scan.Start)
		T.Refresh()
	end)
	p.scanStatus = text(p, "muted", 200, "RIGHT")
	p.scanStatus:SetPoint("RIGHT", p.scan, "LEFT", -10, 0)

	p.itemCard, p.listCard = Th.Panel(p), Th.Panel(p)
	p.icon = Th.Icon(p:CreateTexture(nil, "ARTWORK"))
	p.icon:SetSize(38, 38)
	p.icon:SetPoint("TOPLEFT", p, "TOPLEFT", MARKET.left + MARKET.pad, MARKET.top - 11)
	p.icon:Hide()
	p.blank = Th.Glyph(p, "search", 30, "barCap") or false
	p.name = text(p, "title", 288)
	-- The item at the auction house (its page), or its name to copy.
	p.toAH = Th.Button(CreateFrame("Button", nil, p, "UIPanelButtonTemplate"))
	p.toAH:SetSize(64, 22)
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
	p.copy = Th.Button(CreateFrame("Button", nil, p, "UIPanelButtonTemplate"))
	p.copy:SetSize(46, 22)
	p.copy:SetText(ns.T("Copia", "Copy"))
	p.copy:SetScript("OnClick", function()
		if T.item then ns.Items.Copy(ns.Items.Name(T.item) or "") end
	end)
	-- Too dear for the gold now: one click makes it the goal (Want.lua).
	p.want = Th.Button(CreateFrame("Button", nil, p, "UIPanelButtonTemplate"))
	p.want:SetSize(100, 22)
	p.want:SetText(ns.T("Voglio questo", "I want this"))
	p.want:SetScript("OnClick", function()
		if not (T.item and ns.Want) then return end
		local done, why = ns.Want.Set(T.item)
		if done then
			T.ShowTab("today")
		elseif why then
			ns.Flash(why)
		end
	end)
	p.want:SetScript("OnEnter", function(self) if T.item and ns.Want then showLines(self, ns.Want.OfferLines(T.item)) end end)
	p.want:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	p.want:Hide()
	-- Something a profession makes: who can make it, what it costs that way
	-- (ArtisansUI.lua).
	p.makers = Th.Button(CreateFrame("Button", nil, p, "UIPanelButtonTemplate"))
	p.makers:SetSize(100, 22)
	p.makers:SetScript("OnClick", function() if T.item and ns.ArtisansUI then ns.Safe(ns.ArtisansUI.Open, T.item) end end)
	p.makers:SetScript("OnEnter", function(self)
		local line = T.item and ns.Artisans and ns.Artisans.ItemLine(T.item)
		showLines(self, { ns.T("Chi lo crea", "Who makes it"), line and (line .. ".") or ns.T("Quanto costa fartelo fare e chi lo sa fare.", "What having it made costs and who can make it.") })
	end)
	p.makers:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	p.makers:Hide()
	p.prices = text(p, "muted", 300, "CENTER")
	if p.prices.SetWordWrap then p.prices:SetWordWrap(true) end
	p.change = text(p, "body", 288)
	p.change:SetPoint("TOPLEFT", p.icon, "TOPRIGHT", 10, -22)
	-- Its three figures: the lowest price, the market's, the sales a day.
	p.figures = {}
	for i = 1, 3 do
		local x = MARKET.left + MARKET.pad + (i - 1) * 114
		local fig = { label = text(p, "small", 110), value = text(p, "figure", 110) }
		fig.label:SetPoint("TOPLEFT", p, "TOPLEFT", x, MARKET.top - 58)
		fig.value:SetPoint("TOPLEFT", p, "TOPLEFT", x, MARKET.top - 72)
		Th.Ink(fig.value, "ink")
		p.figures[i] = fig
	end
	-- A week of prices: a gold line over faint columns.
	p.chart = CreateFrame("Frame", nil, p, BACKDROP)
	p.chart:SetSize(340, 96)
	p.chart:SetPoint("TOPLEFT", p, "TOPLEFT", MARKET.left + MARKET.pad, MARKET.top - 96)
	Th.Surface(p.chart, "well")
	p.bars, p.lines = {}, {}
	for i = 1, BARS do
		local bar = p.chart:CreateTexture(nil, "BORDER")
		Th.Tint(bar, "accent", 0.14)
		bar:SetWidth(10)
		bar:SetPoint("BOTTOMLEFT", p.chart, "BOTTOMLEFT", 4 + (i - 1) * 12, 4)
		bar:Hide()
		p.bars[i] = bar
		-- The line between this point and the next, where the client can
		-- draw lines.
		local line = i < BARS and p.chart.CreateLine and p.chart:CreateLine(nil, "ARTWORK")
		if line then
			Th.Tint(line, "accent", 1)
			if line.SetThickness then line:SetThickness(2) end
			line:Hide()
			p.lines[i] = line
		end
	end
	p.range = text(p, "small", 340)
	p.range:SetPoint("TOPLEFT", p.chart, "BOTTOMLEFT", 2, -4)
	p.notes = {}
	for r = 1, MARKET.notes do
		local n = text(p, "body", 340)
		if r == 1 then n:SetPoint("TOPLEFT", p.range, "BOTTOMLEFT", -2, -8) else n:SetPoint("TOPLEFT", p.notes[r - 1], "BOTTOMLEFT", 0, -5) end
		p.notes[r] = n
	end
	p.trend = text(p, "body", 340)
	p.trend:SetPoint("TOPLEFT", p, "TOPLEFT", 398, -48)
	if p.trend.SetWordWrap then p.trend:SetWordWrap(true) end
	p.movers = column(p, ns.T("Si muovono di più (24 h)", "Moving most (24 h)"), 398, -70, 340, 6)
	p.best = column(p, ns.T("Più scambiati (oro al giorno)", "Most traded (gold a day)"), 398, -222, 340, 14)
	p.best:Place(-222, 7)
end

-- The Market tab at the pane's size: the item's card keeps its width on
-- the left; the market's lists on the right take the rest, and the rows
-- the height gives (fewer movers in a short window). A list with nothing to
-- show yet leaves its place to the next one.
function T.LayoutMarket(p, w, h)
	local rx = MARKET.left + MARKET.w + MARKET.gap
	local boxH, rw = h + MARKET.top - 4, math.max(200, w - rx - 12 - 2 * MARKET.pad)
	p.w, p.h = w, h
	-- (The search gives the scan's words the room they need, down to 230.)
	local free = w - 12 - p.scanW - 10 - 12 - MARKET.left
	local status = math.max(60, free - MARKET.w, math.min(free - 230, T.TextWidth(p.scanStatus) + 4))
	p.scanStatus:SetWidth(status)
	p.search:SetWidth(math.min(MARKET.w, free - status) - 12)
	p.itemCard:Place(MARKET.left, MARKET.top, MARKET.w, boxH)
	p.listCard:Place(rx, MARKET.top, rw + 2 * MARKET.pad, boxH)
	p.listCard:SetShown(not (p.noTrend and p.movers.hidden and p.best.hidden))
	rx = rx + MARKET.pad
	p.trend:SetWidth(rw)
	p.trend:ClearAllPoints()
	p.trend:SetPoint("TOPLEFT", p, "TOPLEFT", rx, -48)
	local movers = h >= 360 and 6 or 4
	-- (The market's line on a second one where the card is too narrow.)
	local top = p.noTrend and -48 or T.TextWidth(p.trend) > rw and -84 or -70
	p.movers:Resize(rx, rw)
	p.movers:Place(top, movers)
	if not p.movers.hidden then top = top - COL_HEAD - movers * ROW_STEP - 12 end
	p.best:Resize(rx, rw)
	p.best:Place(top, math.max(2, math.min(#p.best.rows, math.floor((h - 12 + top - COL_HEAD) / ROW_STEP))))
	-- The chart takes what the notes and the buttons under it leave.
	local chartH = math.max(48, math.min(150, h - 292))
	p.chart:SetHeight(chartH)
	p.chartH = chartH
	p.noteLines = math.max(0, math.floor((h - 40 - 14 - (-MARKET.top + 96 + chartH + 4 + 14 + 8)) / 19) + 1)
	T.SeatNotes(p)
	-- Nothing searched yet: what to do, in the middle of the card.
	local cx, cy = MARKET.left + MARKET.w / 2, MARKET.top - math.floor(boxH * 0.36)
	p.middle = { cx, cy }
	if p.blank then
		p.blank:ClearAllPoints()
		p.blank:SetPoint("CENTER", p, "TOPLEFT", cx, cy)
	end
	p.prices:ClearAllPoints()
	p.prices:SetPoint("TOP", p, "TOPLEFT", cx, cy - 46)
	T.PlaceItemButtons(p)
end

-- The sentences under the chart: each on two lines where the card has the
-- room and it needs them, else on one; those past the card's foot wait for
-- a taller window.
function T.SeatNotes(p)
	local left, more = p.noteLines or MARKET.notes, 0
	for _, n in ipairs(p.notes) do if (n:GetText() or "") ~= "" then more = more + 1 end end
	for _, n in ipairs(p.notes) do
		local said = (n:GetText() or "") ~= ""
		if said then more = more - 1 end
		local lines = said and left - more >= 2 and T.TextWidth(n) > 340 and 2 or 1
		if n.SetWordWrap then n:SetWordWrap(lines == 2) end
		if n.SetMaxLines then n:SetMaxLines(lines) end
		if left >= lines then n:Show() else n:Hide() end
		left = left - lines
	end
end

-- The buttons of the item's card along its bottom, each as wide as its
-- words (all of them a little less where they would not fit).
function T.PlaceItemButtons(p)
	local shown, words = {}, 0
	for _, b in ipairs({ p.toAH, p.copy, p.want, p.makers }) do
		if b:IsShown() then
			local fs = b.GetFontString and b:GetFontString()
			b.need = (fs and T.TextWidth(fs, 7) or 60) + 20
			words = words + b.need
			shown[#shown + 1] = b
		end
	end
	local room = MARKET.w - 2 * MARKET.pad - math.max(0, #shown - 1) * 4
	local x = MARKET.left + MARKET.pad
	for _, b in ipairs(shown) do
		local bw = math.floor(b.need * math.min(1, room / math.max(1, words)))
		b:SetWidth(bw)
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", p, "TOPLEFT", x, -((p.h or PANE_H) - 34))
		x = x + bw + 4
	end
end

-- The card's title: beside the icon with an item, else in its middle.
local function placeItemName(p, item)
	p.name:ClearAllPoints()
	p.name:SetJustifyH(item and "LEFT" or "CENTER")
	if item then
		p.name:SetPoint("TOPLEFT", p.icon, "TOPRIGHT", 10, -2)
	else
		p.name:SetPoint("TOP", p, "TOPLEFT", p.middle and p.middle[1] or 0, (p.middle and p.middle[2] or 0) - 22)
	end
	if p.blank then if item then p.blank:Hide() else p.blank:Show() end end
	for _, fig in ipairs(p.figures) do
		if item then fig.label:Show() fig.value:Show() else fig.label:Hide() fig.value:Hide() end
	end
end

function T.FillItem(p, id)
	local item = T.Item(id)
	placeItemName(p, true)
	p.name:SetText(ns.Plain(tostring(item.name or "")))
	local art = iconOf(id)
	if art then p.icon:SetTexture(art) end
	p.icon:Show()
	p.toAH:Show()
	p.copy:Show()
	p.prices:SetText("")
	local figures = {
		{ ns.T("Il più basso", "Lowest"), money(item.min), item.min },
		{ ns.T("Mercato", "Market"), money(item.market), item.market },
		{ item.soldOwn and ns.T("Venduti al giorno (stima)", "Sold a day (estimate)") or ns.T("Venduti al giorno", "Sold a day"), item.sold and T.PerDay(item.sold) or "—" },
	}
	for i, fig in ipairs(p.figures) do
		fig.label:SetText(figures[i][1])
		fig.value:SetText(ns.Coined(figures[i][2]))
		-- (Wider than its place: without the coppers.)
		if figures[i][3] and T.TextWidth(fig.value) > 110 then fig.value:SetText(ns.Coined(short(figures[i][3]))) end
	end
	local parts = {}
	if item.change24 then parts[#parts + 1] = "24 h " .. pct(item.change24) end
	if item.change7 then parts[#parts + 1] = ns.T("7 giorni ", "7 days ") .. pct(item.change7) end
	p.change:SetText(#parts > 0 and table.concat(parts, "   ") or TX.muted .. ns.T("Nessuno storico: lo fanno le tue scansioni.", "No history yet: your scans build it.") .. "|r")
	local heights, lo, hi = T.Bars(item.week)
	local top = (p.chartH or 96) - 12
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
		.. (item.ownWeek and (TX.muted .. ns.T(" · dalle tue scansioni", " · from your scans") .. "|r") or "")) or "")
	-- What it takes to afford it, first, with its button.
	local when = ns.Want and ns.Want.When(id)
	local offer = ns.Want and ns.Want.Offer(id) or false
	if offer and not when then when = string.format(ns.T("Costa più del tuo oro: hai %s.", "It costs more than your gold: you have %s."), ns.Coins((GetMoney and GetMoney()) or 0)) end
	if when then table.insert(item.notes, 1, when) end
	if offer then p.want:Show() else p.want:Hide() end
	local A = ns.Artisans
	local makers = p.makers and A and A.On() and #A.MakersOf(id) > 0
	if p.makers then
		local _, n = nil, nil
		if makers then _, n = A.ItemLine(id) end
		p.makers:SetText(n and string.format(ns.T("Chi lo crea · %d", "Who makes it · %d"), n) or ns.T("Chi lo crea", "Who makes it"))
		if makers then p.makers:Show() else p.makers:Hide() end
	end
	for r, n in ipairs(p.notes) do n:SetText(item.notes[r] or "") end
	T.SeatNotes(p)
	T.PlaceItemButtons(p)
end

local function fillMarket(p)
	local t = term()
	local scan = ns.Scan
	if scan.atAuctionHouse and not scan.running and scan.Wait() == 0 then p.scan:Enable() else p.scan:Disable() end
	p.scanStatus:SetText(scan.status or (scan.AgeText() and (ns.T("Ultima: ", "Last: ") .. scan.AgeText())) or scan.atAuctionHouse and "" or ns.T("Apri la casa d'aste", "Open the auction house"))
	-- Without the app's figures: the addon's own, from its scans of this
	-- house over the week.
	local own = not data() and ns.History
	local trend = t.trend or (own and ns.History.Trend())
	if trend then
		p.trend:SetText(string.format(ns.T("Mercato oggi %s · in salita %d · in calo %d · stabili %d", "Market today %s · rising %d · falling %d · flat %d"),
			pct(tonumber(trend.index)), tonumber(trend.up) or 0, tonumber(trend.down) or 0, tonumber(trend.flat) or 0)
			.. (t.trend and "" or (TX.muted .. ns.T(" · dalle tue scansioni", " · from your scans") .. "|r")))
	else
		p.trend:SetText("")
	end
	-- (The room is worked out for both lists before either is filled.)
	local movers = {}
	-- The client's names first: the ones its auction house searches (the
	-- app may send another language's).
	for _, m in ipairs(t.movers or {}) do movers[#movers + 1] = { clientName(m.i) or ns.Plain(m.name or ""), pct(tonumber(m.pct)), m.i } end
	if #movers == 0 and own then
		for _, m in ipairs(ns.History.Movers(nil, #p.movers.rows)) do movers[#movers + 1] = { T.Name(m.i), pct(m.pct), m.i } end
	end
	local best = {}
	for _, b in ipairs(t.best or {}) do best[#best + 1] = { clientName(b.i) or ns.Plain(b.name or ""), bigMoney(b.day), b.i } end
	if #best == 0 and own then
		for _, b in ipairs(ns.History.Best(nil, #p.best.rows)) do best[#best + 1] = { T.Name(b.i), bigMoney(b.day), b.i } end
	end
	-- A list with nothing yet (the scans of a few hours, of a few days) is
	-- not drawn: the page is the item's until it has something to say.
	p.noTrend = trend == nil
	p.movers:SetShown(#movers > 0)
	p.best:SetShown(#best > 0)
	T.LayoutMarket(p, p.w or W - 20, p.h or PANE_H)
	p.movers:Fill(movers)
	p.best:Fill(best)
	-- The chart's box only with an item in it.
	p.chart:SetShown(T.item ~= nil)
	if T.item then T.FillItem(p, T.item) else
		placeItemName(p, false)
		p.icon:Hide()
		p.name:SetText(ns.T("Cerca un oggetto", "Search for an item"))
		for _, b in ipairs({ p.toAH, p.copy, p.want, p.makers }) do b:Hide() end
		p.prices:SetText(TX.muted .. (#movers + #best > 0 and ns.T("Oppure clicca un oggetto a destra o in un'altra scheda.", "Or click an item on the right or in another tab.")
			or ns.T("Oppure clicca un oggetto in un'altra scheda.", "Or click an item in another tab.")) .. "|r")
		p.change:SetText("")
		for _, bar in ipairs(p.bars) do bar:Hide() end
		p.range:SetText("")
		for _, n in ipairs(p.notes) do n:SetText("") end
	end
end

-- ------------------------------------------------------------ professions
-- Professioni / Professions, the first view of its tab: each profession of
-- the character as a card, from the path to 300 the addon already has
-- (Leveling.lua: the app's path, else the addon's own, Planner.lua):
--   * its name and skill, and a bar from 1 to 300 (the skill filled, the
--     rank's cap lighter, a mark at each rank's cap: 75, 150, 225);
--   * the stretch now: how many of which recipe to where, and what a skill
--     point costs at today's prices (or that it pays for itself);
--   * what comes next: the rank due to learn now and where its trainer
--     is, the recipe to learn first (and how), or the next rank and from
--     which skill;
--   * one button: the profession's window opened on the stretch's recipe
--     (a secure button; the recipe picked once it opens), the recipe
--     picked when its window is open, the way to the trainer for a rank
--     due; for a gathering profession, where to farm (Today's Farm chip).
-- Nothing invented: a profession with no path says why, the path's own
-- words on hover.

-- A card's height and the gap between two; the button's width.
local PROF = { cardH = 64, gap = 6, buttonW = 170, cards = 6, x = 62 }
T.PROF = PROF
-- The professions that rise by gathering, not by a path of recipes.
local GATHERING = { herbalism = true, mining = true, skinning = true, fishing = true }

-- The game's icon of a profession of the character, nil when it gives none.
function T.ProfessionIcon(name)
	if not (GetProfessions and GetProfessionInfo) then return nil end
	for _, index in pairs({ GetProfessions() }) do
		if index then
			local own, icon = GetProfessionInfo(index)
			if own == name and icon then return icon end
		end
	end
	return nil
end

-- The game's icon of a profession by its key («alchemy»), had or not.
function T.SkillIcon(slug)
	local C = C_TradeSkillUI
	local line = ns.Leveling and ns.Leveling.SKILL_LINE[slug]
	if not (line and C and C.GetTradeSkillTexture) then return nil end
	local ok, icon = pcall(C.GetTradeSkillTexture, line)
	return ok and icon or nil
end

-- What a skill point of a stretch costs: «circa 4s a punto», or that it
-- pays for itself.
function T.PointText(point)
	point = tonumber(point)
	if not point then return nil end
	if point <= 0 then return ns.T("si ripaga", "it pays for itself") end
	return string.format(ns.T("circa %s a punto", "about %s a point"), ns.Coins(math.floor(point + 0.5)))
end

-- The button of a profession's card: { kind = "open", prof, spell, label }
-- (a secure button), { kind = "action", label, run }, or nil.
function T.ProfessionButton(card)
	local H = ns.Home
	if card.rank then
		local place = card.rank.place
		if place and (tonumber(place.map) or 0) > 0 then
			return { kind = "action", label = card.rank.by and ns.T("Portami lì", "Take me there") or ns.T("Portami dall'istruttore", "Take me to the trainer"), run = function() return ns.Places.Go(place) end }
		end
		return nil
	end
	if card.route then
		local leg = card.route.legs[1]
		if leg and leg.place then
			return { kind = "action", label = ns.T("Portami lì", "Take me there"), run = function() return ns.Gather.Go(card.route) end }
		end
	end
	if card.gather then
		return { kind = "action", label = ns.T("Dove farmare", "Where to farm"), run = function()
			T.ShowTab("today")
			T.SetFilter("farm")
			return true
		end }
	end
	local spell = card.stretch and card.stretch.known and card.stretch.spell or nil
	if spell and H and H.WindowOn(card.name) then
		return { kind = "action", label = ns.T("Scegli la ricetta", "Pick the recipe"), run = function() return ns.NativeCraft.Pick(spell) end }
	end
	return H and H.OpenButton(card.name, spell) or nil
end

-- Each profession of the character, as its card: { name (the game's),
-- label, slug, skill, max, target (300), stretch = { from, to, crafts,
-- recipe, spell, point (copper a skill point; 0 or less: it pays), known,
-- tool }, next (the stretch in a line), rank = { name, place } (due now:
-- learn it first), nextRank = { name, at }, learn (what to do first about
-- the recipe to learn, short; the whole of it in `tip`), status (the
-- path's line when no step is left), there, done (at its end: after the
-- others), gather (it rises by gathering), route (its zones to 300,
-- Gather.lua; nil without the world catalogue), off (the player does not
-- raise it, Leveling.lua L.Off: after all the others), tip, button }.
function T.ProfessionCards()
	local L, c = ns.Leveling, ns.Char and ns.Char()
	local out = {}
	if not (L and type(c) == "table" and type(c.professions) == "table") then return out end
	for _, p in ipairs(c.professions) do
		if type(p.name) == "string" and p.name ~= "" then
			local slug = ns.ProfessionSlug(p.name)
			local card = { name = p.name, slug = slug, label = ns.Plain((slug and ns.ProfessionLabel and ns.ProfessionLabel(slug)) or p.name),
				skill = tonumber(p.rank) or 0, max = tonumber(p.max) or 0, target = 300 }
			local path, rows, skill, max
			if slug and L.Current then path, rows, skill, max = L.Current(slug) end
			if skill then card.skill, card.max = skill, max end
			-- What rises by gathering goes by its zones; mining's smelts, once
			-- its window was read, are said on hover.
			local G = ns.Gather
			local route, loading
			if G and G.SLUGS[slug or ""] and not L.Off(slug) then route, loading = G.Route(slug, card.skill, card.max) end
			if L.Off(slug) then
				card.off, card.gather = true, GATHERING[slug] or nil
				card.tip = { string.format("%s %d", card.label, card.skill), ns.T("Non la sali: nessun passo, niente da comprare o tenere da parte per salire. Quello che sa già creare te lo propongo ancora.",
					"You are not levelling it: no step, nothing to buy or keep aside to level. What it can already make is still offered.") }
			elseif route then
				card.gather, card.route, card.there = true, route, card.skill >= 300
				local tip = { string.format("%s %d · %s", card.label, card.skill, string.format(ns.T("fino a %d", "to %d"), 300)) }
				for _, line in ipairs(G.Lines(route)) do tip[#tip + 1] = line end
				local smelt = path and rows and L.NextRow(rows)
				if smelt and smelt.kind == "c" and smelt.known then tip[#tip + 1] = string.format(ns.T("Anche fondendo: %s.", "By smelting too: %s."), L.NextText(smelt)) end
				if route.rank and route.rank.due then card.rank = route.rank end
				card.tip = tip
			elseif path and rows then
				card.target = tonumber(path.target) or 300
				local tip = { string.format("%s %d · %s", card.label, card.skill, string.format(ns.T("fino a %d", "to %d"), tonumber(path.to) or card.target)), L.Status(path, rows, card.skill, card.max, slug) }
				local first = rows[1]
				if first and first.kind == "r" and first.due then
					-- (`by`: from a book or with a quest, no trainer's.)
					card.rank = { name = tostring(first.step.n), title = L.RankTitle(first.step), place = L.RankPlace(slug, first.step), by = first.step.how ~= nil and first.step.how ~= "trainer" and first.step.how or nil }
				end
				local row = L.NextRow(rows)
				-- A rank due first: the stretch after it, all the same.
				if not row and card.rank then
					for _, r in ipairs(rows) do
						if r.kind == "c" or r.kind == "t" then row = r break end
					end
				end
				if row and row.kind == "c" then
					local cost = L.RowCost(row)
					card.stretch = { from = row.from, to = row.to, crafts = row.crafts, recipe = L.Name(row.step), spell = tonumber(row.step.id), known = row.known,
						point = cost and cost.point, lacks = not cost and row.np and L.LacksText({ row }) or nil }
					-- The card's line: what to do first, short (the stretch is the
					-- line above it); the whole of it on hover (L.Explain).
					card.learn = L.LearnStep(row, slug)
				elseif row and row.kind == "t" then
					card.stretch = { tool = true, recipe = row.name, spell = row.spell, known = row.known, cost = row.cost }
				end
				card.next = row and L.NextText(row) or nil
				for _, r in ipairs(rows) do
					if r.kind == "r" and not r.due then
						card.nextRank = { name = tostring(r.step.n), at = tonumber(r.step.a) }
						break
					end
				end
				if row then
					for i, line in ipairs(L.Explain(row, card.skill, slug, path)) do
						if i <= 4 then tip[#tip + 1] = line end
					end
				end
				for _, line in ipairs(L.HorizonLines and L.HorizonLines(rows, card.skill) or {}) do tip[#tip + 1] = line end
				card.there = not row and not card.rank and card.skill >= card.target
				if not row and not card.rank then card.status = L.Status(path, rows, card.skill, card.max, slug) end
				card.tip = tip
			elseif GATHERING[slug or ""] then
				card.gather = true
				card.tip = { card.label, ns.T("Nessun percorso da creare: sale raccogliendo. Oggi, Farm: dove farmare al tuo livello.",
					"No path to craft: it rises as you gather. Today, Farm: where to farm at your level.") }
				if loading then
					if ns.Home and ns.Home.WantWorld then ns.Home.WantWorld() end
				elseif G and G.SLUGS[slug or ""] and ns.World and ns.World.Why then
					card.tip[#card.tip + 1] = ns.World.Why()
				end
			else
				-- A crafting profession with no path yet: said, never guessed.
				card.nopath = true
				card.tip = { card.label, ns.T("Nessun percorso ancora: apri la professione una volta, l'addon lo calcola dalle sue ricette.",
					"No path yet: open the profession once, the addon works it out from its recipes.") }
			end
			if not (card.off and card.gather) then card.button = T.ProfessionButton(card) end
			out[#out + 1] = card
		end
	end
	-- The professions still on their way first, those at their end (the
	-- path's end reached, or 300) after them, those not raised last; among
	-- each, the crafting ones (a path to follow) before the gathering ones;
	-- the character's own order otherwise.
	local order = {}
	for i, card in ipairs(out) do
		order[card] = i
		card.done = card.there or card.skill >= 300 or nil
	end
	table.sort(out, function(a, b)
		if (a.off or false) ~= (b.off or false) then return not a.off end
		if (a.done or false) ~= (b.done or false) then return not a.done end
		if (a.gather or false) ~= (b.gather or false) then return not a.gather end
		return order[a] < order[b]
	end)
	return out
end

-- A card's two lines: the stretch now and what a point costs; what comes
-- next.
function T.ProfessionLines(card)
	local one, two
	if card.off then
		return TX.muted .. ns.T("Non la sali: nessun passo, niente tenuto da parte.", "You are not levelling it: no step, nothing kept aside.") .. "|r", ""
	elseif card.stretch then
		local cost = card.stretch.tool and (card.stretch.cost and string.format(ns.T("una volta %s", "once %s"), ns.Coins(card.stretch.cost)))
			or T.PointText(card.stretch.point) or card.stretch.lacks
		one = (card.next or card.stretch.recipe or "") .. (cost and ("  ·  " .. cost) or "")
	elseif card.route then
		local G, legs = ns.Gather, card.route.legs
		local leg = legs[1]
		local what = leg and G.WhatText(leg, card.route.slug, 2)
		one = leg and (G.LegText(leg, card.skill) .. (what and ("  ·  " .. what) or "")) or ""
	elseif card.gather then
		one = ns.T("Sale raccogliendo: nessuna ricetta da creare.", "It rises as you gather: no recipe to craft.")
	elseif card.nopath then
		one = ns.T("Nessun percorso ancora: apri la professione una volta, l'addon lo calcola dalle sue ricette.",
			"No path yet: open the profession once, the addon works it out from its recipes.")
	else
		-- (The skill is at the end of its bar already.)
		one = card.status or ""
		local head = string.format(ns.T("Abilità %d di %d. ", "Skill %d of %d. "), tonumber(card.skill) or 0, tonumber(card.max) or 0)
		if one:sub(1, #head) == head then one = one:sub(#head + 1) end
	end
	if card.rank then
		local place = card.rank.place
		local where = place and (place.n or place.z) and (" · " .. ns.Plain(tostring(place.n or "")) .. ((place.z and place.z ~= "") and (", " .. ns.Plain(tostring(place.z))) or "")) or ""
		two = TX.accent .. (card.rank.title or string.format(ns.T("Impara %s dall'istruttore", "Learn %s at the trainer"), card.rank.name)) .. "|r" .. where
	elseif card.learn then
		two = TX.accent .. card.learn .. "|r"
	elseif card.nextRank and card.nextRank.at then
		two = TX.muted .. string.format(ns.T("Prossimo rango: %s, da abilità %d", "Next rank: %s, from skill %d"), card.nextRank.name, card.nextRank.at) .. "|r"
	elseif card.route and card.route.legs[1] then
		-- What the goods sell for, then the zone after this one.
		local G, legs = ns.Gather, card.route.legs
		local sells = G.GoodsText(legs[1], 2)
		local after = legs[2] and string.format(ns.T("poi %s", "then %s"), G.LegText(legs[2], card.skill)) or nil
		two = TX.muted .. (sells or "") .. ((sells and after) and "  ·  " or "") .. (after or "") .. "|r"
	elseif card.there then
		-- Said once, in green: the first line keeps the skill alone.
		local done = ns.T("Sei arrivato.", "You are there.")
		if type(one) == "string" and one:sub(-#done) == done then one = (one:sub(1, -#done - 1):gsub("%s+$", "")) end
		two = TX.gain .. done .. "|r"
	end
	return one, two
end

local function professionCard(parent)
	local b = CreateFrame("Button", nil, parent, BACKDROP)
	surface(b, SURFACE)
	b:SetSize(700, PROF.cardH)
	b.name = text(b, "label", 260)
	b.name:SetPoint("TOPLEFT", b, "TOPLEFT", PROF.x, -7)
	-- The game's icon of it, on a well where it has none.
	b.well = Th.Block(b, "BORDER", "hover", nil, 6)
	b.well:ClearAllPoints()
	b.well:SetSize(38, 38)
	b.well:SetPoint("LEFT", b, "LEFT", 12, 0)
	b.icon = Th.Icon(b:CreateTexture(nil, "ARTWORK"))
	b.icon:SetSize(38, 38)
	b.icon:SetPoint("LEFT", b, "LEFT", 12, 0)
	b.icon:Hide()
	b.skill = text(b, "body", 200, "RIGHT")
	-- The bar: its ground, the rank's cap, the skill, a mark at each cap.
	b.cap = Th.Meter(b, "barCap")
	b.cap:SetMinMaxValues(0, 300)
	b.bar = Th.Meter(b, "bar")
	b.bar:SetMinMaxValues(0, 300)
	b.bar.back:Hide()
	local level = b.cap.GetFrameLevel and tonumber((b.cap:GetFrameLevel()))
	if level and b.bar.SetFrameLevel then b.bar:SetFrameLevel(level + 1) end
	b.marks = {}
	for i, at in ipairs({ 75, 150, 225 }) do
		local m = b.bar:CreateTexture(nil, "OVERLAY")
		Th.Tint(m, "hairline", 0.9)
		m:SetSize(1, 6)
		m.at = at
		b.marks[i] = m
	end
	b.one = text(b, "body", 400)
	b.one:SetPoint("TOPLEFT", b, "TOPLEFT", PROF.x, -33)
	b.two = text(b, "body", 400)
	b.two:SetPoint("TOPLEFT", b, "TOPLEFT", PROF.x, -47)
	b.go = Th.Button(CreateFrame("Button", nil, b, "UIPanelButtonTemplate"))
	b.go:SetSize(PROF.buttonW, 22)
	b.go:SetPoint("RIGHT", b, "RIGHT", -10, 0)
	b.go:SetScript("OnClick", function(self)
		local a = self.action
		if a and type(a.run) == "function" then
			local ok, err = pcall(a.run)
			if not ok then ns.RecordError(err) end
		end
		T.Refresh()
	end)
	b.go:Hide()
	b.open = openButton(b, PROF.buttonW, 22)
	b.open:SetPoint("RIGHT", b, "RIGHT", -10, 0)
	-- «Non la salgo» / «Torna a salirla», in small under the button.
	b.off = CreateFrame("Button", nil, b)
	b.off:SetSize(PROF.buttonW, 14)
	b.off:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -10, 3)
	b.off.text = text(b.off, "muted", PROF.buttonW, "CENTER")
	b.off.text:SetPoint("CENTER", b.off, "CENTER", 0, 0)
	b.off:SetScript("OnClick", function(self)
		local L = ns.Leveling
		if self.slug then ns.Safe(L.SetOff, self.slug, not L.Off(self.slug)) end
	end)
	b.off:SetScript("OnEnter", function(self) showLines(self, self.tip) end)
	b.off:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	-- «Portami a 300» (Follow.lua), over the button; once it is followed,
	-- «Smetti di seguire» in small.
	-- (One with no step now has nothing to follow: the click says why.)
	local function toggle(self)
		if self.why then ns.Flash(ns.ProfessionLabel(self.slug) .. ": " .. self.why .. ".")
		elseif self.slug then ns.Safe(ns.Follow.Toggle, self.slug) end
	end
	b.take = Th.Button(CreateFrame("Button", nil, b, "UIPanelButtonTemplate"), "primary")
	b.take:SetSize(PROF.buttonW, 20)
	b.take:SetPoint("TOPRIGHT", b, "TOPRIGHT", -10, -5)
	b.take:SetScript("OnClick", toggle)
	b.take:SetScript("OnEnter", function(self)
		if self.slug then showLines(self, self.why and { ns.Follow.Label(self.slug), ns.ProfessionLabel(self.slug) .. ": " .. self.why .. "." } or ns.Follow.Tip(self.slug)) end
	end)
	b.take:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	b.take:Hide()
	b.follow = CreateFrame("Button", nil, b)
	b.follow:SetSize(PROF.buttonW, 14)
	b.follow:SetPoint("TOPRIGHT", b, "TOPRIGHT", -10, -4)
	b.follow.text = text(b.follow, "muted", PROF.buttonW, "CENTER")
	b.follow.text:SetPoint("CENTER", b.follow, "CENTER", 0, 0)
	b.follow:SetScript("OnClick", toggle)
	b.follow:SetScript("OnEnter", function(self) if self.slug then showLines(self, ns.Follow.Tip(self.slug)) end end)
	b.follow:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	b.follow:Hide()
	b:SetScript("OnEnter", function(self) showLines(self, self.tip) end)
	b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	b:Hide()
	return b
end

local function buildProfessions(p)
	p.cards = {}
	for i = 1, PROF.cards do p.cards[i] = professionCard(p) end
	p.empty = text(p, "muted", 600)
	if p.empty.SetWordWrap then p.empty:SetWordWrap(true) end
	p.empty:SetPoint("TOPLEFT", p, "TOPLEFT", 16, -12)
	-- With no profession: to the trainer of the one that pays most here.
	p.go = Th.Button(CreateFrame("Button", nil, p, "UIPanelButtonTemplate"), "primary")
	p.go:SetSize(PROF.buttonW, 22)
	p.go:SetPoint("TOPLEFT", p.empty, "BOTTOMLEFT", 0, -10)
	p.go:SetScript("OnClick", function(self) if self.place then ns.Safe(ns.Places.Go, self.place) end end)
	p.go:SetScript("OnEnter", function(self) if self.place then showLines(self, { ns.T("Portami lì", "Take me there"), ns.Places.Describe(self.place) }) end end)
	p.go:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	p.go:Hide()
	-- The character's sheet to copy (Export.lua), under the cards.
	p.sheet = Th.Button(CreateFrame("Button", nil, p, "UIPanelButtonTemplate"))
	p.sheet:SetSize(PROF.buttonW, 22)
	p.sheet:SetScript("OnClick", function() if not ns.Waits("Export") then ns.Safe(ns.Export.Show) end end)
	p.sheet:SetScript("OnEnter", function(self)
		showLines(self, { ns.T("Scheda da copiare", "Sheet to copy"), ns.T("Professioni, ogni ricetta che sai con costo, prezzo, profitto e vendite al giorno, tempi di ricarica, aste, vendite e merce, in un testo solo da copiare. Senza il tuo nome.",
			"Professions, every recipe you know with cost, price, profit and sales a day, cooldowns, auctions, sales and goods, in one text to copy. Without your name.") })
	end)
	p.sheet:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	p.sheet:Hide()
end

-- The cards one under the other, as wide as the pane; as many as fit.
function T.LayoutProfessions(p, w, h)
	local cardW = math.max(300, w - 24)
	local barW = math.max(100, cardW - PROF.x - PROF.buttonW - 26)
	-- (Closer to each other in a low window: four still fit.)
	local gap = h < 4 * (PROF.cardH + PROF.gap) + 4 and PROF.gap - 2 or PROF.gap
	p.step = PROF.cardH + gap
	p.fits = math.max(1, math.min(PROF.cards, math.floor((h - 4) / p.step)))
	for i, b in ipairs(p.cards) do
		b:SetWidth(cardW)
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", p, "TOPLEFT", 12, -4 - (i - 1) * p.step)
		b.skill:ClearAllPoints()
		b.skill:SetPoint("TOPRIGHT", b, "TOPLEFT", PROF.x + barW, -8)
		for _, part in ipairs({ b.cap, b.bar }) do
			part:ClearAllPoints()
			part:SetPoint("TOPLEFT", b, "TOPLEFT", PROF.x, -25)
			part:SetSize(barW, 6)
		end
		for _, m in ipairs(b.marks) do
			m:ClearAllPoints()
			m:SetPoint("TOPLEFT", b, "TOPLEFT", PROF.x + math.floor(barW * m.at / 300), -25)
		end
		b.one:SetWidth(barW)
		b.two:SetWidth(barW)
	end
	p.empty:SetWidth(math.max(200, w - 32))
	p.tall = h
end

local function fillProfessions(p)
	local cards = T.ProfessionCards()
	-- Under the last card, where the pane has the room (/ac export always).
	local under = 4 + math.min(#cards, p.fits or PROF.cards) * (p.step or PROF.cardH + PROF.gap)
	if #cards > 0 and under + 26 <= (p.tall or 388) then
		p.sheet:SetText(ns.T("Scheda da copiare", "Sheet to copy"))
		p.sheet:ClearAllPoints()
		p.sheet:SetPoint("TOPRIGHT", p, "TOPRIGHT", -22, -under - 2)
		p.sheet:Show()
	else
		p.sheet:Hide()
	end
	local combat = InCombatLockdown and InCombatLockdown()
	for i, b in ipairs(p.cards) do
		local card = cards[i]
		if card and i <= (p.fits or PROF.cards) then
			b.name:SetText(card.label)
			local art = T.ProfessionIcon(card.name)
			if art then b.icon:SetTexture(art) b.icon:Show() else b.icon:Hide() end
			-- The skill and the rank's cap; the bar runs to 300, the path's end
			-- is said only when it stops before.
			local target = (tonumber(card.target) or 300) < 300 and (TX.muted .. "  ·  " .. string.format(ns.T("fino a %d", "to %d"), card.target) .. "|r") or ""
			b.skill:SetText(string.format("%d / %d", card.skill, card.max) .. target)
			b.cap:SetValue(math.min(300, math.max(card.skill, card.max)))
			b.bar:SetValue(math.min(300, card.skill))
			local one, two = T.ProfessionLines(card)
			b.one:SetText(one or "")
			b.two:SetText(two or "")
			b.tip = card.tip
			-- (One at its end has nothing left to raise.)
			local mine = (card.off or not card.done) and card.slug or false
			b.off.slug = mine
			if mine then
				b.off.text:SetText(TX.muted .. (card.off and ns.T("Torna a salirla", "Level it again") or ns.T("Non la salgo", "Not levelling this one")) .. "|r")
				b.off.tip = card.off and { ns.T("Torna a salirla", "Level it again"), ns.T("Il suo percorso torna qui, in Oggi e nella finestra della professione.", "Its path is back here, in Today and in the profession's window.") }
					or { ns.T("Non la salgo", "Not levelling this one"), ns.T("Nessun passo del percorso, niente da comprare o tenere da parte per salire; quello che sa già creare te lo propongo ancora.", "No step of the path, nothing to buy or keep aside to level; what it can already make is still offered.") }
				b.off:Show()
			else
				b.off:Hide()
			end
			local F = ns.Follow
			b.follow.slug = F and card.slug and F.IsPath(card.slug) and card.slug or false
			b.take.slug = F and card.slug and not b.follow.slug and not card.off and not card.there and F.CanPath(card.slug) and card.slug or false
			if b.follow.slug then
				b.follow.text:SetText(TX.accent .. F.Label(card.slug) .. "|r")
				b.follow:Show()
			else
				b.follow:Hide()
			end
			b.take.why = b.take.slug and not (card.stretch or card.rank or card.nopath) and F.NoStep(card.slug) or false
			if b.take.slug then
				-- (Gold for what there is to do now, plain with no step.)
				local kind = b.take.why and "ghost" or "primary"
				if b.take.themeKind ~= kind then Th.Button(b.take, kind) end
				b.take:SetText(F.Label(card.slug))
				b.take:Show()
			else
				b.take:Hide()
			end
			local a = card.button
			b.go.action = a
			if not combat then
				-- (Under the gold one, when there is one.)
				for _, x in ipairs({ b.go, b.open }) do
					x:ClearAllPoints()
					x:SetHeight(b.take.slug and 20 or 22)
					if b.take.slug then x:SetPoint("TOPRIGHT", b, "TOPRIGHT", -10, -27) else x:SetPoint("RIGHT", b, "RIGHT", -10, 0) end
				end
				if a and a.kind == "open" then
					b.go:Hide()
					b.open:SetAttribute("spell", a.prof)
					b.open.spell, b.open.n, b.open.start = a.spell or false, a.n or false, a.start or false
					b.open:SetText(a.label)
					b.open:Show()
				else
					b.open:Hide()
					if a and a.kind == "action" then
						b.go:SetText(a.label)
						b.go:Show()
					else
						b.go:Hide()
					end
				end
			end
			b:Show()
		else
			b:Hide()
			if not combat then b.open:Hide() end
		end
	end
	local up, place
	if #cards == 0 then
		if ns.Home and ns.Home.TakeUp then up, place = ns.Home.TakeUp() end
		p.empty:SetText(TX.muted .. (up or ns.T("Nessuna professione letta: le leggo all'accesso. Ne hai appena imparata una? Apri la sua finestra una volta.",
			"No profession read: they are read at login. Just learned one? Open its window once.")) .. "|r")
		p.empty:Show()
	else
		p.empty:Hide()
	end
	p.go.place = place
	if place then
		p.go:SetText(ns.T("Portami lì", "Take me there"))
		p.go:Show()
	else
		p.go:Hide()
	end
end

local PROFESSION_BUTTONS = 4
-- The rows a list of Production and Sell has at most (a tall terminal
-- shows more of them).
local LIST_ROWS = 34
-- Where the titles of two lists side by side stand.
local PAIR_TOP = -14
local function buildProduction(p)
	p.crafts = column(p, ns.T("Da creare", "To craft"), 24, PAIR_TOP, 340, LIST_ROWS, 170):Card()
	p.shop = column(p, ns.T("Da comprare", "To buy"), 384, PAIR_TOP, 340, LIST_ROWS):Card()
	-- One button per profession of the plan: it opens its window (a secure
	-- button that casts the profession, as clicking it in the spellbook).
	p.open = {}
	for i = 1, PROFESSION_BUTTONS do
		local b = Th.Button(CreateFrame("Button", nil, p, "SecureActionButtonTemplate,UIPanelButtonTemplate"), nil, true)
		b:SetSize(176, 24)
		b:SetPoint("TOPLEFT", p, "TOPLEFT", 16 + (i - 1) * 182, -348)
		b:RegisterForClicks("AnyUp", "AnyDown")
		b:SetAttribute("type", "spell")
		b:Hide()
		p.open[i] = b
	end
	-- What sold and still pays, back on the list (Earnings.lua): beside them,
	-- where there is room for it.
	p.again = Th.Button(CreateFrame("Button", nil, p, "UIPanelButtonTemplate"))
	p.again:SetSize(176, 24)
	p.again:SetScript("OnClick", function()
		ns.Safe(ns.Earnings.MakeAgain)
		T.Refresh()
	end)
	p.again:SetScript("OnEnter", function(self) ns.Safe(function() if self.tip then showLines(self, self.tip) end end) end)
	p.again:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	p.again.tip = false
	p.again:Hide()
end

-- Two lists side by side at the pane's width, as many rows as fit above
-- `bottom` (Production, Sell).
local function layoutPair(left, right, w, h, bottom)
	local box = math.floor((w - 24 - 10) / 2)
	local colW, boxH = box - 2 * COL_PAD, h - bottom + PAIR_TOP + 6
	local rows = math.max(3, math.min(#left.rows, math.floor((boxH - 16 - COL_HEAD) / ROW_STEP)))
	left.boxH, right.boxH = boxH, boxH
	left:Resize(12 + COL_PAD, colW)
	right:Resize(12 + box + 10 + COL_PAD, colW)
	left:Place(PAIR_TOP, rows)
	right:Place(PAIR_TOP, rows)
end

-- Production at the pane's size: the two lists, the buttons that open
-- the professions along the bottom (out of combat: they are secure).
function T.LayoutProduction(p, w, h)
	layoutPair(p.crafts, p.shop, w, h, 46)
	p.paneW, p.paneH = w, h
	if InCombatLockdown and InCombatLockdown() then return end
	local bw = math.min(176, math.floor((w - 24 - (PROFESSION_BUTTONS - 1) * 6) / PROFESSION_BUTTONS))
	for i, b in ipairs(p.open) do
		b:ClearAllPoints()
		b:SetSize(bw, 24)
		b:SetPoint("TOPLEFT", p, "TOPLEFT", 12 + (i - 1) * (bw + 6), -(h - 38))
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
	-- (Beside the app's plan, those worked out here.)
	for _, k in ipairs(data() and T.OwnCrafts() or {}) do
		if type(k.prof) == "string" then
			if not count[k.prof] then order[#order + 1] = k.prof end
			count[k.prof] = (count[k.prof] or 0) + k.n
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
-- a night's cost, the stock-up line, the items; nothing before the first
-- night. A list with no row keeps its own line.
function T.WithRaid(lines, room, empty)
	local R = ns.Raid
	if not (R and R.TerminalLines) then return lines end
	local left = room - #lines - ((#lines == 0 and empty) and 1 or 0)
	local raid = R.TerminalLines(left)
	if #raid == 0 then return lines end
	if #lines == 0 and empty then lines[1] = { TX.muted .. empty .. "|r", "" } end
	for _, l in ipairs(raid) do lines[#lines + 1] = l end
	return lines
end

-- A list cut to the `room` rows its column shows: the `rows`, then the
-- `keep` lines after them (why a craft cannot be bought: what the gold
-- lacks), which stay whatever is cut. When not all fit, the row before
-- them says how many more there are, and a click on it shows the whole
-- shopping list (/ac shop, its answer in the Commands tab). A new list.
function T.FitList(rows, keep, room)
	keep = keep or {}
	room = math.max(1, math.floor(tonumber(room) or (#rows + #keep)))
	local out = {}
	if #rows + #keep <= room then
		for _, l in ipairs(rows) do out[#out + 1] = l end
		for _, l in ipairs(keep) do out[#out + 1] = l end
		return out
	end
	-- One row says what is left out; the lines to keep first, then the
	-- rows in the room left.
	local kept = math.min(#keep, room - 1)
	local shown = math.max(0, room - 1 - kept)
	for k = 1, shown do out[#out + 1] = rows[k] end
	local more = (#rows - shown) + (#keep - kept)
	out[#out + 1] = { TX.muted .. string.format(ns.T("+%d altre: clic per la lista intera", "+%d more: click for the whole list"), more) .. "|r", TX.muted .. "/ac shop|r", nil,
		{ string.format(ns.T("+%d altre", "+%d more"), more), ns.T("La lista intera: /ac shop, o un clic qui. La finestra più alta ne mostra di più.", "The whole list: /ac shop, or a click here. A taller window shows more of it.") },
		function() if ns.Typed then ns.Typed("shop") end end }
	for k = 1, kept do out[#out + 1] = keep[k] end
	return out
end

-- Under each craft its materials, while there is room for all of a
-- craft's: what is there and what is not, without asking. `lines`: the list,
-- the rows of `crafts` first.
local function withMaterials(lines, crafts, room, names)
	local free, at = room - #lines, 0
	for _, k in ipairs(crafts) do
		at = at + 1
		local mats = T.MaterialLines(k, names)
		if #mats > free then break end
		-- (The rows under it say what is short.)
		if #mats > 0 and k.ready <= 0 then lines[at][2] = k.gain end
		for m, l in ipairs(mats) do table.insert(lines, at + m, l) end
		at, free = at + #mats, free - #mats
	end
end

local function fillProduction(p)
	local c = T.Cycle()
	local crafts = {}
	local names = {}
	-- The plan's crafts, then those Today works out beside them.
	local todo = {}
	for _, k in ipairs(c.crafts) do todo[#todo + 1] = k end
	for _, k in ipairs(T.OwnCrafts()) do todo[#todo + 1] = k end
	for _, k in ipairs(todo) do
		local state, tip = T.CraftState(k, names)
		-- The plan's profit, and what the bags allow now.
		tip[#tip] = k.own and k.what .. ": " .. k.why .. "." or string.format(ns.T("Profitto atteso del piano: +%s.", "The plan's expected profit: +%s."), money(k.profit))
		-- Where the batch goes when it is not the auction house: «5× X (da disincantare)».
		local outlet = ns.CraftQueue and ns.CraftQueue.OutletText and ns.CraftQueue.OutletText(k) or ""
		-- (Its product is the row's item, for its icon and its menu on a
		-- right click; a click opens the recipe in its profession.)
		local sch = ns.db and ns.db.schematics and ns.db.schematics[k.spell]
		-- (One at a price to check, or that the gold does not pay yet, is not
		-- gold to count on.)
		k.gain = ((k.doubt or k.later) and TX.muted or TX.gain) .. "+" .. short(k.profit) .. "|r"
		tip[#tip + 1] = ns.Home.RecipeHint()
		crafts[#crafts + 1] = { string.format("%d× %s%s", k.n, k.name, outlet), k.gain .. "  " .. state, type(sch) == "table" and tonumber(sch.out) or nil, tip,
			function() ns.Home.OpenRecipe(k.spell, k.n) end }
	end
	if data() then
		-- (Cut, the last row says how many more there are: no materials then.)
		local shown = #crafts <= p.crafts:Capacity() and todo or {}
		crafts = T.CutList(crafts, p.crafts:Capacity())
		-- The stock for the next weekly reset after the plan's crafts, under
		-- a row of its own with what it should bring (it left Today, which
		-- is the home now).
		local reset = T.ResetLines()
		if #reset > 0 and #crafts + #reset <= p.crafts:Capacity() then
			local when = data().reset.when
			reset[1][2] = TX.muted .. ns.T("scorte per il reset", "stock for the reset") .. (type(when) == "string" and when ~= "" and (" · " .. ns.Plain(when)) or "") .. "|r"
			for _, l in ipairs(reset) do crafts[#crafts + 1] = l end
		end
		p.crafts:SetTitle(ns.T("Da creare", "To craft"))
		local empty = ns.T("Niente da creare: il piano è fatto.", "Nothing to craft: the plan is done.")
		local lines = T.WithRaid(crafts, p.crafts:Capacity(), empty)
		withMaterials(lines, shown, p.crafts:Capacity(), names)
		p.crafts:Fill(lines, empty)
	else
		-- No plan without the app: what Today says to craft, then the recipes
		-- that pay, per craft.
		local room, title = p.crafts:Capacity(), ns.T("Ricette che rendono (a creazione · pronte)", "Recipes that pay (per craft · ready)")
		local empty = T.NoRecipesText()
		local head = #crafts > 0 and #crafts + 3 <= room
		p.crafts:SetTitle(head and ns.T("Da creare", "To craft") or title)
		local rows = recipeLines(head and room - #crafts - 1 or room)
		if head then
			-- (With another profession's window open the list below is that one's:
			-- none of its recipes pays, no title over nothing.)
			if #rows > 0 then crafts[#crafts + 1] = { TX.muted .. title .. "|r", "" } end
			for _, l in ipairs(rows) do crafts[#crafts + 1] = l end
			rows = crafts
		end
		rows = T.WithRaid(rows, room, empty)
		if head then withMaterials(rows, todo, room, names) end
		p.crafts:Fill(rows, empty)
	end
	-- What to buy now: the plan's complete sets, a craft's reagents
	-- together, each saying which craft it is for; then a line for each
	-- craft whose set cannot be completed, and why (kept when the rows do
	-- not all fit: T.FitList).
	local shop, whys = {}, {}
	local sets = c.sets
	for _, l in ipairs(sets and ns.Sets.All(sets) or {}) do
		local left = string.format("%d× %s", l.need, l.name or "")
		local right = l.vendor and ns.T("mercante", "merchant") or ("max " .. money(l.max))
		-- (What it is for after its name: the price stays whole.)
		if l.set then left = left .. "  " .. TX.muted .. ns.Sets.For(l) .. "|r" end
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
		whys[#whys + 1] = { TX.loss .. why .. "|r", "", nil, { why, ns.Sets.GoldText(sets) } }
	end
	-- Without the app: what the auction house's list holds (the path to
	-- 300, the bargains and trades from your scans), each with its purpose;
	-- the bargains the gold does not pay, when that leaves nothing. With it,
	-- what your raid nights, the crates and the writs lack, after the plan's.
	local unpaid
	local A = ns.NativeAuction
	local lines = {}
	if data() then
		for _, e in ipairs(A and A.AllLines and A.AllLines() or {}) do
			if e.kind == "raid" or e.kind == "favor" then lines[#lines + 1] = e end
		end
	elseif A and A.ToBuy then
		local own
		lines, own = A.ToBuy()
		unpaid = own and own.dealNote
	end
	for _, e in ipairs(lines) do
		local item, name = e.i, e.name or ""
		local tag = A.PurposeTag and A.PurposeTag(e) or ""
		local tip = { name, string.format(ns.T("Ne mancano %d, a non più di %s l'uno.", "%d still to buy, at no more than %s each."), e.need, money(e.max)) }
		-- (An essence bought as the other one of its tier: what to do with it.)
		local convert = ns.Sets and ns.Sets.ConvertText(e)
		if convert then tip[#tip + 1] = convert .. "." end
		if e.why then tip[#tip + 1] = e.why end
		tip[#tip + 1] = ns.T("Clic con la casa d'aste aperta: lo cerca lì. Altrimenti apre la sua scheda nel Mercato.", "Click with the auction house open: it searches it there. Else it opens its page in the Market tab.")
		shop[#shop + 1] = { string.format("%d× %s", e.need, name), tag .. "  max " .. money(e.max), item, tip,
			function() if not (ns.Items and ns.Items.ToAuction(item, name)) then T.ShowItem(item) end end }
	end
	-- (Each of them has a second line where there is room.)
	if #shop + 2 * #whys <= p.shop:Capacity() then
		for k = #whys, 1, -1 do table.insert(whys, k + 1, { rest = true }) end
	end
	p.shop:Fill(T.FitList(shop, whys, p.shop:Capacity()), unpaid or ns.T("Niente da comprare adesso.", "Nothing to buy right now."))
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
	T.FillAgain(p)
end

-- «Rifai quello che si vende» / "Make again what sells": in the place after
-- the last profession's button, when one is free and something is to make.
function T.FillAgain(p)
	local all = ns.Earnings and ns.Earnings.Again() or {}
	local at = 0
	for i, b in ipairs(p.open) do if b:IsShown() then at = i end end
	if #all == 0 or at >= #p.open then p.again:Hide() return end
	local bw = math.min(176, math.floor(((p.paneW or 760) - 24 - (#p.open - 1) * 6) / #p.open))
	p.again:ClearAllPoints()
	p.again:SetSize(bw, 24)
	p.again:SetPoint("TOPLEFT", p, "TOPLEFT", 12 + at * (bw + 6), -((p.paneH or 386) - 38))
	p.again:SetText(string.format(ns.T("Rifai i venduti (%d)", "Make sold again (%d)"), #all))
	local tip = { ns.T("Rifai quello che si vende", "Make again what sells"), ns.T("Mette nella lista della spesa le ricette di quello che hai venduto e che rende ancora, quante conviene farne adesso, e ti segue fino alla vendita.",
		"Puts on the shopping list the recipes of what you sold that still pays, as many as pay now, and follows you to the sale.") }
	for _, e in ipairs(all) do tip[#tip + 1] = string.format("%d× %s  +%s", e.n, e.name, money(e.gain)) end
	p.again.tip = tip
	p.again:Show()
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
	return { left, TX.accent .. ns.Plain(who) .. "|r", n.i, tip, function() R.Whisper(who) end }
end

-- That nobody sells under your auctions: as of when the app read the
-- prices, since its word is as old as they are; not when what the auction
-- house itself shows says someone does.
function T.NoUndercutText()
	local d, A = data(), ns.NativeAuction
	if not d then
		return ns.T("Alla casa d'aste, scheda Aste: un'etichetta rossa dice chi vende sotto di te.", "At the auction house, Auctions tab: a red label says who sells below you.")
	end
	if A and A.HasUndercut and A.HasUndercut() then
		return ns.T("Qualcuno vende sotto di te: alla casa d'aste, scheda Aste, l'etichetta rossa dice chi.", "Someone sells below you: at the auction house, Auctions tab, the red label says who.")
	end
	local at = ns.AppPriced(d)
	if at and ns.Now() - at >= 3600 and ns.News then
		return string.format(ns.T("Nessuno vendeva sotto le tue aste ai prezzi di %s fa.", "Nobody sold under your auctions at the prices of %s ago."), ns.News.Age(at))
	end
	return ns.T("Nessuno vende sotto le tue aste.", "No auction of yours is undercut.")
end

local function buildSell(p)
	-- (The right text's room: «im Auktionshaus · 38s 14c», the amount whole.)
	p.posts = column(p, ns.T("Da mettere all'asta", "To post"), 24, PAIR_TOP, 340, LIST_ROWS, 136):Card()
	p.notices = column(p, ns.T("Le tue aste", "Your auctions"), 384, PAIR_TOP, 340, LIST_ROWS):Card()
end

function T.LayoutSell(p, w, h)
	layoutPair(p.posts, p.notices, w, h, 0)
end

local function fillSell(p)
	local posts = {}
	local A, Q, N2 = ns.NativeAuction, ns.Queue, ns.Native
	for _, l in ipairs(ns.Lists().posts or {}) do
		local n = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(l.i, false)) or 0
		-- (Never what you keep, /ac keep, nor what your professions use: the
		-- same units as the key posts.)
		if Q and Q.Spare then n = math.min(tonumber(l.n) or n, Q.Spare(l.i, n)) end
		if n > 0 and not (A and A.Kept and A.Kept(l.i)) and not (N2 and N2.UnreadFor and N2.UnreadFor(l.i)) then
			posts[#posts + 1] = { string.format("%d× %s", n, ns.Plain(l.name or "")), money(l.normal) .. TX.muted .. " min " .. money(l.min) .. "|r", l.i }
		end
	end
	if data() then
		-- (Two prices a row, then: what each of them is.)
		local floor = #posts > 0
		posts = T.SellLines(p.posts:Capacity(), posts)
		-- Then the app's advice on the rest of the stock (it left Today, the
		-- home now).
		local shown = {}
		for _, l in ipairs(posts) do if l[3] then shown[l[3]] = true end end
		local advice = T.StockAdvice(5, shown)
		if #advice > 0 and #posts + #advice + 2 <= p.posts:Capacity() then
			if #posts == 0 then posts[1] = { TX.muted .. ns.T("Niente da mettere all'asta nelle borse.", "Nothing to post in your bags.") .. "|r", "" } end
			posts[#posts + 1] = { TX.accent .. ns.T("Le tue scorte", "Your stock") .. "|r", "", nil, { ns.T("Le tue scorte", "Your stock"),
				ns.T("Cosa fare di quello che i tuoi personaggi tengono, secondo l'app.", "What to do with what your characters hold, according to the app.") } }
			for _, l in ipairs(advice) do posts[#posts + 1] = l end
		end
		p.posts:SetTitle(floor and ns.T("Da mettere all'asta · prezzo e minimo", "To post · price and minimum") or ns.T("Da mettere all'asta", "To post"))
		p.posts:Fill(posts, ns.T("Niente da mettere all'asta nelle borse.", "Nothing to post in your bags."))
	else
		p.posts:SetTitle(ns.T("Dalle borse: dove rende di più", "From your bags: where it pays more"))
		p.posts:Fill(T.SellLines(p.posts:Capacity()), ns.Welcome and ns.Welcome.Prices() and ns.T("Niente da mettere all'asta nelle borse.", "Nothing to post in your bags.")
			or ns.T("Servono i prezzi: apri la casa d'aste.", "Prices needed: open the auction house."))
	end
	local notices, hold = {}, {}
	for _, n in ipairs((data() or {}).notices or {}) do
		if n.kind == "sold" then table.insert(notices, 1, { TX.gain .. ns.Plain(n.text or "") .. "|r", "", n.i }) end
		if n.kind == "undercut" then notices[#notices + 1] = T.UndercutLine(n) end
		-- Undercut but not worth chasing: after the rest, in grey, with why.
		if n.kind == "undercut_hold" then hold[#hold + 1] = T.UndercutLine(n, TX.muted) end
	end
	for _, l in ipairs(hold) do notices[#notices + 1] = l end
	p.notices:Fill(T.CutList(notices, p.notices:Capacity()), T.NoUndercutText())
end

-- ---------------------------------------------------------------- services
-- The enchanting business at a glance. Left, the requests now: the panel's
-- rows (Services.lua's S.NewRow and S.FillRow: the same data, Rispondi and
-- right-click menu), what the addon is doing when there is none, the
-- session's path under them. Right, this week's counts from the demand
-- (no verdict: the app gives one), then your last services, one summary
-- line and the panel's «Cerco un incantamento».


-- Where it sits in the pane (T.SERVICES: the tests check it fits the pane
-- at the terminal's size, under the views' small buttons): the requests'
-- card, its content at x, w, with the buyer's button beside its title; the
-- right column's two at rx, rw; eight rows of two lines; the week's seven
-- rows, the services' five and the summary (two lines at most).
local SV = { x = 16, w = 376, rx = 424, rw = 320, rowTop = -46, rowH = 36, rows = 8, weekTop = -10, weekRows = 7, logTop = -194, logRows = 5, buyerW = 170 }
SV.funnelTop = SV.rowTop - SV.rows * SV.rowH - 3
-- With no request now, where the rows go: what will show there (from
-- idleTop: a heading, how, an example in grey), the enchants asked most
-- that the character makes (askedRows), the ad for Trade.
SV.idleTop, SV.askedTop, SV.askedRows = -64, -152, 4
SV.adTop = SV.askedTop - 20 - SV.askedRows * 20 - 10
SV.summaryTop = SV.logTop - 20 - SV.logRows * 20 - 5
SV.bottom = math.min(SV.funnelTop - 14, SV.summaryTop - 28) - 6
SV.paneW, SV.paneH = W - 20, PANE_H - 28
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
		lines[#lines + 1] = { e.label, "×" .. e.n .. (e.known and "" or (" · " .. TX.warn .. ns.T("non la sai fare", "you can't make it") .. "|r")), nil, {
			e.label, string.format(ns.T("Chiesta %s %s.", "Asked %s %s."), times, when),
			e.known and ns.T("La sai fare: chi la chiede compare tra le richieste, con Rispondi.", "You can make it: who asks for it shows among the requests, with Reply.")
				or ns.T("Non la sai fare: chi la chiede non compare tra le richieste.", "You can't make it: who asks for it does not show among the requests."),
		} }
	end
	return lines
end

-- With no request now: an example of what shows on the left (an enchant
-- the character makes, the one asked most first), and the enchants it
-- makes that were asked most this week (S.Week's top), each with its
-- price: the player's fee, else what its own materials are worth today;
-- none when not known. `w`: S.Week. { example = enchant's name, asked =
-- rows, title }.
function T.ServicesIdle(w)
	local S = ns.Services
	w = w or S.Week()
	local when = w.previous and ns.T("la settimana scorsa", "last week") or ns.T("questa settimana", "this week")
	local out = { asked = {}, title = w.previous and ns.T("Le più chieste la settimana scorsa che sai fare", "Asked most last week that you can make")
		or ns.T("Le più chieste questa settimana che sai fare", "Asked most this week that you can make") }
	local memo = {}
	for _, e in ipairs(w.top or {}) do
		if e.known and tonumber(e.spell) then
			out.example = out.example or e.label
			local fee = S.Fee and S.Fee(e.spell)
			local m = S.Materials and S.Materials(e.spell, memo) or nil
			local price = (fee and string.format(ns.T("la tua tariffa: %s", "your fee: %s"), ns.Coins(fee)))
				or (m and m.cost and string.format(ns.T("materiali %s", "materials %s"), ns.Coins(m.cost))) or ""
			local times = e.n == 1 and ns.T("1 volta", "once") or string.format(ns.T("%d volte", "%d times"), e.n)
			local tip = { e.label, string.format(ns.T("Chiesta %s %s.", "Asked %s %s."), times, when) }
			for _, l in ipairs(S.PriceLines and S.PriceLines(m, nil, fee) or {}) do tip[#tip + 1] = l end
			out.asked[#out.asked + 1] = { e.label .. "  " .. TX.muted .. "×" .. e.n .. "|r", price, nil, tip }
		end
	end
	-- No such ask counted yet: the enchant whose materials are worth most.
	if not out.example and S.AdEntries then
		local first = S.AdEntries()[1]
		if first and first.r and first.r.name then out.example = S.ShortName(first.r.name) end
	end
	return out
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
		local tip = (tonumber(e.t) and tonumber(e.t) ~= 0) and (" · " .. ns.T("mancia ", "tip ") .. ns.Signed(e.t)) or ""
		local lead = S.Ago(e.at) .. " · "
		local hover = { name, S.Ago(e.at), S.ServiceLine(e) }
		if e.presumed then
			lead = lead .. TX.warn .. ns.T("da confermare", "to confirm") .. "|r · "
			hover[#hover + 1] = ns.T("Da confermare: entrambi avete accettato, ma lo scambio non ha mosso denaro e il gioco non ha detto che si è concluso. Non conta nei totali finché non lo confermi.",
				"To confirm: you both accepted, but the trade moved no money and the game did not say it completed. It counts in no total until you confirm it.")
			hover[#hover + 1] = ns.T("Clic destro: «Confermato», «I materiali erano del cliente» o «Togli dal registro».",
				"Right click: «Confirmed», «The materials were the client's» or «Remove from the log».")
		else
			hover[#hover + 1] = ns.T("Clic destro: «I materiali erano del cliente» o «Togli dal registro».",
				"Right click: «The materials were the client's» or «Remove from the log».")
		end
		local paid = tonumber(e.m) or 0
		lines[#lines + 1] = { lead .. S.ShortName(name), ((paid == 0 and tip == "") and (TX.muted .. ns.T("gratis", "free") .. "|r") or ns.Coins(paid)) .. tip, nil, hover,
			nil, function(b) S.OpenServiceMenu(e, b) end }
	end
	return lines
end

-- The summary line: «Servizi: 2 questa settimana, 12 in tutto (+ 2 da
-- confermare) · ricevuti 24g · mancia mediana +50s» (the median from three
-- services, S.TipMedian: the reply's rule), and its tooltip. The figures
-- count the confirmed services; the presumed ones are said apart.
function T.ServiceSummaryText(s)
	local median = s.median and string.format(ns.T("mancia mediana %s", "median tip %s"), ns.Signed(s.median)) or ns.T("mancia mediana: dal terzo servizio", "median tip: from your third service")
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
	p.asks = Th.Panel(p)
	p.asks:Place(SV.x - 12, 0, SV.w + 24, -SV.bottom)
	p.title = text(p, "label", SV.w - SV.buyerW - 70)
	p.title:SetPoint("TOPLEFT", p, "TOPLEFT", SV.x, -8)
	p.title:SetText(ns.T("Richieste adesso", "Requests now"))
	p.more = text(p, "muted", 60, "RIGHT")
	p.more:SetPoint("TOPLEFT", p, "TOPLEFT", SV.x + SV.w - SV.buyerW - 68, -9)
	hairline(p, SV.x, -26, SV.w)
	-- What the addon is doing while there is no request: up to three lines.
	p.status = text(p, "muted", SV.w)
	p.status:SetPoint("TOPLEFT", p, "TOPLEFT", SV.x, -30)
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
	-- No request now: what will show here and how, an example in grey,
	-- the enchants asked most that you make with their price, and the ad
	-- for Trade (written in the chat box: you send it). «Cerco un
	-- incantamento» stays on the right.
	p.idle = {}
	p.idle.head = text(p, "heading", SV.w)
	p.idle.head:SetPoint("TOPLEFT", p, "TOPLEFT", SV.x, SV.idleTop)
	p.idle.how = text(p, "body", SV.w)
	p.idle.how:SetPoint("TOPLEFT", p, "TOPLEFT", SV.x, SV.idleTop - 16)
	if p.idle.how.SetWordWrap then p.idle.how:SetWordWrap(true) end
	if p.idle.how.SetMaxLines then p.idle.how:SetMaxLines(2) end
	p.idle.example = text(p, "muted", SV.w - 12)
	p.idle.example:SetPoint("TOPLEFT", p, "TOPLEFT", SV.x + 12, SV.idleTop - 48)
	p.idle.example2 = text(p, "muted", SV.w - 12)
	p.idle.example2:SetPoint("TOPLEFT", p, "TOPLEFT", SV.x + 12, SV.idleTop - 62)
	-- (Two lines where a language's words are longer, German and French:
	-- the room down to the enchants asked most holds them.)
	if p.idle.example2.SetWordWrap then p.idle.example2:SetWordWrap(true) end
	if p.idle.example2.SetMaxLines then p.idle.example2:SetMaxLines(2) end
	p.idle.asked = column(p, "", SV.x, SV.askedTop, SV.w, SV.askedRows, 150, true)
	p.idle.ad = Th.Button(CreateFrame("Button", nil, p, "UIPanelButtonTemplate"))
	p.idle.ad:SetSize(200, 22)
	p.idle.ad:SetPoint("TOPLEFT", p, "TOPLEFT", SV.x, SV.adTop)
	p.idle.ad:SetText(ns.T("Annuncio per Commercio", "Ad for Trade"))
	p.idle.ad:SetScript("OnClick", function() ns.Safe(S.PrepareAd) end)
	p.idle.ad:SetScript("OnEnter", function(self)
		ns.Safe(function()
			showTip(self, { ns.T("Annuncio per Commercio", "Ad for Trade"),
				ns.T("Scrive l'annuncio dei tuoi incantamenti nella chat: lo mandi tu, con Invio.", "Writes the ad of your enchants in the chat box: you send it, with Enter."),
				TX.muted .. "«" .. S.AdText() .. "»|r" })
		end)
	end)
	p.idle.ad:SetScript("OnLeave", hideTip)
	-- The session's path, as under the panel's rows.
	p.funnel = CreateFrame("Button", nil, p)
	p.funnel:SetSize(SV.w, 14)
	p.funnel:SetPoint("TOPLEFT", p, "TOPLEFT", SV.x, SV.funnelTop)
	p.funnel.text = text(p.funnel, "muted", SV.w - 4)
	p.funnel.text:SetPoint("LEFT", p.funnel, "LEFT", 2, 0)
	p.funnel:SetScript("OnEnter", function(self) ns.Safe(function() showTip(self, S.FunnelTip()) end) end)
	p.funnel:SetScript("OnLeave", hideTip)
	-- The wheel scrolls past eight requests.
	if p.EnableMouseWheel then p:EnableMouseWheel(true) end
	p:SetScript("OnMouseWheel", function(_, delta) ns.Safe(T.ScrollServices, delta) end)
	-- Right: this week, your services.
	p.week = column(p, ns.T("Questa settimana", "This week"), SV.rx, SV.weekTop, SV.rw, SV.weekRows, 150, true):Card()
	p.week.boxH = 10 + 20 + SV.weekRows * 20 + 6
	p.week:Place(SV.weekTop)
	p.log = column(p, ns.T("I tuoi servizi", "Your services"), SV.rx, SV.logTop, SV.rw, SV.logRows, 124, true):Card()
	-- (Its card holds the summary under the rows too.)
	p.log.boxH = 10 + SV.logTop - SV.bottom
	-- (the terminal closes a service's menu when it hides)
	for _, b in ipairs(p.log.rows) do b.terminal = true end
	p.summary = CreateFrame("Button", nil, p)
	p.summary:SetSize(SV.rw, 28)
	p.summary:SetPoint("TOPLEFT", p, "TOPLEFT", SV.rx, SV.summaryTop)
	p.summary.text = text(p.summary, "body", SV.rw - 4)
	p.summary.text:SetPoint("TOPLEFT", p.summary, "TOPLEFT", 2, 0)
	if p.summary.text.SetWordWrap then p.summary.text:SetWordWrap(true) end
	if p.summary.text.SetMaxLines then p.summary.text:SetMaxLines(2) end
	p.summary.tip = false
	p.summary:SetScript("OnEnter", function(self) if self.tip then showTip(self, self.tip) end end)
	p.summary:SetScript("OnLeave", hideTip)
	-- The panel's buyer's tab: an enchant to ask for, for any character.
	p.buyer = Th.Button(CreateFrame("Button", nil, p, "UIPanelButtonTemplate"))
	p.buyer:SetSize(SV.buyerW, 20)
	p.buyer:SetPoint("TOPLEFT", p, "TOPLEFT", SV.x + SV.w - SV.buyerW, -4)
	p.buyer:SetText(ns.T("Cerco un incantamento", "Looking for an enchant"))
	p.buyer:SetScript("OnClick", function() ns.Safe(S.Show, "buyer") end)
	p.buyer:SetScript("OnEnter", function(self)
		showTip(self, { ns.T("Cerco un incantamento", "Looking for an enchant"),
			ns.T("Apre il pannello delle richieste sulla scheda «Cerco un incantamento»: cosa costa un incantamento oggi, chi lo offre e la richiesta pronta per Commercio.",
				"Opens the requests panel on its «Looking for an enchant» tab: what an enchant costs today, who offers it and a request ready for Trade.") })
	end)
	p.buyer:SetScript("OnLeave", hideTip)
end

-- The left column with no request now (`on`), else hidden.
function T.FillServicesIdle(p, on)
	local I = p.idle
	if not I then return end
	local parts = { I.head, I.how, I.example, I.example2, I.ad }
	if not on then
		for _, w in ipairs(parts) do w:Hide() end
		I.asked:SetShown(false)
		I.asked:Fill({})
		return
	end
	local S = ns.Services
	local idle = T.ServicesIdle()
	I.head:SetText(ns.T("Cosa comparirà qui", "What will show up here"))
	I.how:SetText(ns.T("Ogni richiesta, con chi chiede, i materiali e il prezzo, Invita e Rispondi (la risposta la mandi tu). Per esempio:",
		"Each request, with who asks, the materials and the price, Invite and Reply (you send the reply). For example:"))
	I.example:SetText(TX.muted .. string.format(ns.T("Un giocatore · %s", "A player · %s"), idle.example or ns.T("un incantamento", "an enchant")) .. "|r")
	I.example2:SetText(TX.muted .. ns.T("chiede in Commercio · i tuoi materiali e il prezzo · Invita · Rispondi", "asks in Trade · your materials and the price · Invite · Reply") .. "|r")
	I.ad:SetText(ns.T("Annuncio per Commercio", "Ad for Trade"))
	for _, w in ipairs(parts) do w:Show() end
	I.asked:SetTitle(idle.title)
	I.asked:SetShown(#idle.asked > 0)
	I.asked:Fill(idle.asked)
	I.ad:ClearAllPoints()
	I.ad:SetPoint("TOPLEFT", p, "TOPLEFT", SV.x, #idle.asked > 0 and SV.adTop or SV.askedTop)
	if S.Known and #S.Known() > 0 then I.ad:Enable() else I.ad:Disable() end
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
	p.title:SetText(ns.T("Richieste adesso", "Requests now"))
	T.FillServicesIdle(p, #rows == 0 and S.Enchanter())
	-- The week and the services: each drawn once it has something, the next
	-- one taking its place until then.
	local week = S.Week()
	local lines, top = T.WeekLines(week), SV.weekTop
	p.week:SetTitle(week.previous and ns.T("La settimana scorsa", "Last week") or ns.T("Questa settimana", "This week"))
	p.week:SetShown(#lines > 0)
	p.week:Fill(lines)
	if #lines > 0 then top = SV.logTop end
	local s = S.ServiceSummary(SV.logRows)
	lines = T.ServiceLogLines(s)
	local any = #lines > 0
	p.log:SetTitle(ns.T("I tuoi servizi", "Your services"))
	p.log:SetShown(any)
	p.log:Place(top)
	p.log:Fill(lines)
	top = top - (SV.logTop - SV.summaryTop)
	p.summary:ClearAllPoints()
	p.summary:SetPoint("TOPLEFT", p, "TOPLEFT", SV.rx, top)
	if any then p.summary:Show() else p.summary:Hide() end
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
		if ns.Debounce then ns.Debounce("terminal", 0.5, T.Redraw) else T.Refresh() end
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
local CMD = { cellH = 34, argH = 54, gap = 6, minCell = 148, head = 22, wide = 700, chip = 20 }
T.COMMANDS = CMD

-- What to type after /ac, as the game writes it: «|» opens one of its codes
-- («[all|name]» lost its n), and two of them are the bar itself.
function T.UsageOf(e)
	return ((e.usage and ns.T(e.usage[1], e.usage[2]) or e.cmd):gsub("|", "||"))
end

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
	lines[#lines + 1] = TX.muted .. "/ac " .. T.UsageOf(e) .. "|r"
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
	surface(b, SURFACE)
	b.e = e
	b.kind = (e.arg and "arg") or (e.picks and "pick") or (e.on and "toggle") or "run"
	-- (false, not nil: a part a button lacks is never read as there)
	b.input, b.go, b.hint, b.chips = false, false, false, false
	glow(b)
	b.label = text(b, "body", 120)
	b.label:SetPoint("TOPLEFT", b, "TOPLEFT", 8, -5)
	b.label:SetText(ns.T(e.label[1], e.label[2]))
	b.cmd = text(b, "muted", 120)
	b.cmd:SetPoint("TOPLEFT", b, "TOPLEFT", 8, -19)
	b.cmd:SetText("/ac " .. T.UsageOf(e))
	-- A switch's state, a setting's value, the choice of a short list:
	-- beside the command, so the name keeps the whole width.
	b.state = text(b, "muted", 70, "RIGHT")
	b.state:SetPoint("TOPRIGHT", b, "TOPRIGHT", -8, -19)
	if e.arg then
		b.input = CreateFrame("EditBox", "AzerothCapitalCommandInput" .. n, b, "InputBoxTemplate")
		b.input:SetSize(120, 20)
		b.input:SetAutoFocus(false)
		Th.Input(b.input)
		b.input:SetScript("OnEnterPressed", function() ns.Safe(T.RunArg, b) end)
		b.input:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
		b.hint = text(b.input, "muted", 120)
		b.hint:SetPoint("LEFT", b.input, "LEFT", 2, 0)
		b.hint:SetText(ns.T(e.arg.hint[1], e.arg.hint[2]))
		-- The hint stays in the empty box only.
		b.input:SetScript("OnTextChanged", function(self) if (self:GetText() or "") == "" then b.hint:Show() else b.hint:Hide() end end)
		b.go = Th.Button(CreateFrame("Button", nil, b, "UIPanelButtonTemplate"))
		b.go:SetSize(40, 20)
		b.go:SetText(ns.T("Vai", "Go"))
		b.go:SetScript("OnClick", function() ns.Safe(T.RunArg, b) end)
	end
	if e.picks then
		b.chips = {}
		for i, pk in ipairs(e.picks) do
			local c = Th.Button(CreateFrame("Button", nil, b, "UIPanelButtonTemplate"))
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
	local stateW = (b.kind == "toggle" or b.e.value or b.e.state) and 74 or 0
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

-- The main commands first (Commands.lua's `main`), every one behind one
-- switch over the list, «Tutti i comandi» / «All commands», remembered for
-- the account (settings.allCommands). What is typed works either way.
function T.AllCommands()
	return (ns.db and ns.db.settings and ns.db.settings.allCommands == true) or false
end

function T.SetAllCommands(on)
	if ns.db then ns.db.settings.allCommands = on and true or nil end
	local p = T.panes and T.panes.commands
	if p and p.cells and T.frame and T.frame:IsShown() then
		T.Layout()
		T.Refresh()
	end
	return T.AllCommands()
end

-- The switch's words: how many more it shows, while they are hidden.
function T.AllCommandsLabel(hidden)
	if T.AllCommands() or (tonumber(hidden) or 0) <= 0 then return ns.T("Tutti i comandi", "All commands") end
	return string.format(ns.T("Tutti i comandi (+%d)", "All commands (+%d)"), hidden)
end

local function buildCommands(p)
	local groups = ns.COMMAND_GROUPS or {}
	p.list = CreateFrame("ScrollFrame", "AzerothCapitalCommandList", p, "UIPanelScrollFrameTemplate")
	p.content = CreateFrame("Frame", nil, p.list)
	p.content:SetSize(300, 200)
	p.list:SetScrollChild(p.content)
	-- The switch: a chip, gold while every command shows.
	p.all = Th.Chip(CreateFrame("Button", nil, p.content, BACKDROP))
	p.all:SetSize(160, CMD.chip)
	p.all:SetScript("OnClick", function() ns.Safe(T.SetAllCommands, not T.AllCommands()) end)
	p.all:SetScript("OnEnter", function(self)
		showTip(self, { ns.T("Tutti i comandi", "All commands"),
			ns.T("Prima i comandi principali, quelli che servono a chi comincia; un clic li mostra tutti, e resta così. Ogni comando scritto in chat funziona comunque.",
				"The main commands first, the ones a new player needs; a click shows every one, and stays so. Every command typed in the chat works either way.") })
	end)
	p.all:SetScript("OnLeave", hideTip)
	p.heads, p.cells = {}, {}
	local n = 0
	for gi, g in ipairs(groups) do
		local head = text(p.content, "heading", 200)
		head:SetText(ns.T(g.label[1], g.label[2]))
		local hair = p.content:CreateTexture(nil, "ARTWORK")
		Th.Tint(hair, "hairline")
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
	-- The main commands, or every one: the others hidden, their heading
	-- too when none of its own shows.
	local all, hidden = T.AllCommands(), 0
	local listed = {}
	for _, b in ipairs(p.cells) do
		b.listed = all or b.e.main == true
		if b.listed then
			listed[b.group] = true
			b:Show()
		else
			hidden = hidden + 1
			b:Hide()
		end
	end
	p.hidden = hidden
	p.all.label:SetText(T.AllCommandsLabel(hidden))
	local chipW = math.max(120, math.min(cw, (ns.Results and ns.Results.Chars and ns.Results.Chars(p.all.label:GetText() or "") or 16) * 7 + 24))
	p.all:SetSize(chipW, CMD.chip)
	p.all.label:SetWidth(chipW - 4)
	p.all:ClearAllPoints()
	p.all:SetPoint("TOPLEFT", p.content, "TOPLEFT", 0, -2)
	Th.Choose(p.all, all)
	local y = -(CMD.chip + 8)
	for gi, head in ipairs(p.heads) do
		local shown = listed[gi] == true
		if shown then head.text:Show() head.hair:Show() else head.text:Hide() head.hair:Hide() end
		head.shown = shown
		head.text:ClearAllPoints()
		head.text:SetPoint("TOPLEFT", p.content, "TOPLEFT", 2, y - 4)
		head.text:SetWidth(cw - 4)
		head.hair:ClearAllPoints()
		head.hair:SetPoint("TOPLEFT", p.content, "TOPLEFT", 0, y - 18)
		head.hair:SetWidth(cw)
		if shown then y = y - CMD.head end
		local col = 0
		for pass = 1, 2 do
			for _, b in ipairs(p.cells) do
				local small = b.kind == "run" or b.kind == "toggle"
				if b.group == gi and b.listed and ((pass == 1) == small) then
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
		if shown then y = y - 6 end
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
			b.state:SetText(b.on and (TX.gain .. ns.T("acceso", "on") .. "|r") or (TX.muted .. ns.T("spento", "off") .. "|r"))
		elseif e.value then
			local ok, v = pcall(e.value)
			b.state:SetText(ok and v and (TX.accent .. tostring(v) .. "|r") or "")
		elseif e.state then
			local ok, chosen = pcall(e.state)
			chosen = ok and chosen or nil
			local said
			for i, c in ipairs(b.chips or {}) do
				c.chosen = c.word == chosen
				if c.chosen then said = ns.T(e.picks[i][2][1], e.picks[i][2][2]) end
				if c.chosen and c.LockHighlight then c:LockHighlight() elseif c.UnlockHighlight then c:UnlockHighlight() end
			end
			b.state:SetText(said and (TX.accent .. said .. "|r") or "")
		end
	end
	p.viewer:Render()
end

-- A view shows only where it has something for this character: the
-- enchanting requests for an enchanter, Under merchant price (VendorUI.lua) once a scan found one. The
-- commands open them all the same (/ac services, /ac vendor), and the view
-- open stays while it is.
T.SHOWN = {
	-- (The commands as buttons: from the options, or by a command's answer;
	-- their tab is there while it is open.)
	commands = function() return false end,
	services = function() local S = ns.Services return S and S.Enchanter and S.Enchanter() and true or false end,
}

-- The views, each a pane: `layout` how it reflows at the pane's width and
-- height (without one, it is drawn at its first size and scaled down to
-- fit: T.Layout). VendorUI.lua adds the Under merchant price view, ArtisansUI.lua
-- the Crafters one.
local TABS = {
	{ id = "today", label = { "Oggi", "Today" }, build = buildToday, fill = fillToday, layout = T.LayoutToday },
	{ id = "market", label = { "Mercato", "Market" }, build = buildMarket, fill = fillMarket, layout = T.LayoutMarket },
	{ id = "professions", label = { "Le tue professioni", "Your professions" }, build = buildProfessions, fill = fillProfessions, layout = T.LayoutProfessions },
	{ id = "production", label = { "Da creare e comprare", "To craft and buy" }, build = buildProduction, fill = fillProduction, layout = T.LayoutProduction },
	{ id = "sell", label = { "Vendi", "Sell" }, build = buildSell, fill = fillSell, layout = T.LayoutSell },
	{ id = "services", label = { "Incantamenti", "Enchanting" }, build = buildServices, fill = fillServices },
	{ id = "commands", label = { "Comandi", "Commands" }, build = buildCommands, fill = fillCommands, layout = T.LayoutCommands },
}
T.TABS = TABS

-- The tabs, one button each: a tab holds one view, or several chosen by
-- the small buttons under the tabs (Professions: your professions, what to
-- craft and buy, every recipe, crates and writs, quests; Trade: what to sell, the vendor flips, where the gold comes from). Fewer tabs, every
-- view still there: a command that opens a view opens its tab on it.
-- (A list of views ends with a comma: two words in braces would read as a
-- text and its translation.)
local GROUPS = {
	{ id = "today", label = { "Oggi", "Today" }, views = { "today" } },
	{ id = "market", label = { "Mercato", "Market" }, views = { "market" } },
	{ id = "crafting", label = { "Professioni", "Professions" }, views = { "professions", "production", "recipes", "favor", "quests", } },
	{ id = "trade", label = { "Compravendita", "Trade" }, views = { "sell", "vendor", "gold", } },
	-- (An id of its own: «services» is the enchanting requests' view. `alone`:
	-- with one view to show, for who does not enchant, the tab goes by its
	-- name and the small button goes: «Crafters», no «Services › Crafters».)
	{ id = "hire", label = { "Servizi", "Services" }, views = { "services", "crafters", }, alone = true },
	{ id = "commands", label = { "Comandi", "Commands" }, views = { "commands" } },
}
T.GROUPS = GROUPS
-- The height the views' small buttons take, under the tabs.
local VIEWS_H = 28
T.VIEWS_H = VIEWS_H

-- The tab a view is in (a group's id: "crafting" for "production"), and
-- whether the tab has more than one view.
function T.GroupOf(id)
	for _, g in ipairs(GROUPS) do
		for _, v in ipairs(g.views) do
			if v == id then return g, #g.views > 1 end
		end
	end
	return nil, false
end

-- The one view a tab shows, when it goes by its name (`alone`); nil else.
local function only(g)
	if not (g and g.alone) then return nil end
	local one
	for _, v in ipairs(g.views) do
		if T.TabShown(v) then
			if one then return nil end
			one = v
		end
	end
	return one
end

-- The room over a view's pane for its tab's small buttons: none for a
-- view that has the tab for itself now (one button alone chooses nothing).
function T.ViewsTop(id)
	local g, shared = T.GroupOf(id)
	if not shared then return 0 end
	local n = 0
	for _, v in ipairs(g.views) do if T.TabShown(v) then n = n + 1 end end
	return n > 1 and VIEWS_H or 0
end

-- A tab's name.
local function tabLabel(g)
	local one = only(g)
	if one then for _, tab in ipairs(TABS) do if tab.id == one then return ns.T(tab.label[1], tab.label[2]) end end end
	return ns.T(g.label[1], g.label[2])
end

local function groupById(id)
	for _, g in ipairs(GROUPS) do if g.id == id then return g end end
	return nil
end

-- The view a name means: a view's own id, else a tab's (its view last
-- chosen, or its first shown).
function T.ViewFor(id)
	local g = groupById(id)
	if g and not (#g.views == 1 and g.views[1] == id) then
		local last = T.lastView and T.lastView[g.id]
		if last and T.TabShown(last) then return last end
		for _, v in ipairs(g.views) do
			if T.TabShown(v) then return v end
		end
		return g.views[1]
	end
	return id
end

-- ------------------------------------------------------------------ window

-- A tab: its small icon and its word, light with a gold line under it when
-- chosen, grey else. Each as wide as its word while they all fit; tighter
-- (without the icons, then sharing the room in a smaller letter) as more
-- show or the terminal narrows, so all fit even at its smallest.
local TAB_GAP, TAB_SHARE = 4, 108
local TAB_GLYPHS = { today = "coin", market = "chart", crafting = "hammer", trade = "tag", hire = "people", commands = "more" }

-- The width of each of `n` tabs sharing the room of a terminal `width`
-- wide, and the step from one to the next.
function T.TabMetrics(width, n)
	local room = (tonumber(width) or W) - 28
	local step = math.max(40, math.min(TAB_SHARE, math.floor(room / math.max(1, n or 1))))
	return step - TAB_GAP, step
end

-- How wide a text is written, on one line (about, where the client does not
-- say).
function T.TextWidth(fs, letter)
	local got
	for _, m in ipairs({ "GetUnboundedStringWidth", "GetStringWidth" }) do
		if not (got and got > 0) and type(fs[m]) == "function" then got = tonumber((fs[m](fs))) end
	end
	if got and got > 0 then return math.ceil(got) end
	return (ns.Results and ns.Results.Chars and ns.Results.Chars(fs:GetText() or "") or 0) * (letter or 7)
end

local function tabButton(f, g)
	local b = CreateFrame("Button", nil, f)
	b:SetSize(100, 28)
	b.glyph = Th.Glyph(b, TAB_GLYPHS[g.id] or "list", 16, "soft") or false
	b.label = text(b, "label", nil, "CENTER")
	b.label:SetText(ns.T(g.label[1], g.label[2]))
	b.underline = Th.Block(b, "ARTWORK", "accent", 1, 3)
	b.underline:ClearAllPoints()
	b.underline:SetHeight(2)
	b.underline:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 6, 0)
	b.underline:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -6, 0)
	glow(b)
	function b:SetChosen(on)
		self.chosen = on and true or false
		Th.Ink(self.label, on and "ink" or "idle")
		if self.glyph then Th.Tint(self.glyph, on and "accent" or "soft") end
		if on then self.underline:Show() else self.underline:Hide() end
	end
	-- `icon`: with it; `small`: its word in the smaller letter.
	function b:SetTabWidth(width, icon, small)
		icon = icon and self.glyph and true or false
		self.width, self.small = width, small or nil
		self:SetSize(width, 28)
		Th.Role(self.label, small and "small" or "label")
		self.label:SetWidth(width - (icon and 30 or 4))
		self.label:ClearAllPoints()
		self.label:SetPoint("CENTER", self, "CENTER", icon and 11 or 0, 1)
		if self.glyph then
			self.glyph:ClearAllPoints()
			self.glyph:SetPoint("LEFT", self, "LEFT", 9, 1)
			if icon then self.glyph:Show() else self.glyph:Hide() end
		end
		self:SetChosen(self.chosen)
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
-- (`top`: the room the views' small buttons take over it.)
local function fitPane(pane, pw, ph, s, top)
	top = top or 0
	pane.fit = s
	if pane.SetScale then pane:SetScale(s) end
	pane:ClearAllPoints()
	pane:SetPoint("TOPLEFT", T.frame, "TOPLEFT", 10 / s, -(70 + top) / s)
	pane:SetSize(pw / s, (ph - top) / s)
	pane.w, pane.h = pw / s, (ph - top) / s
end

-- Everything placed again at the terminal's size: the header's rules, the
-- footer, the tabs, each pane. A tab with a layout of its own (Today,
-- Market, Production, Sell, Commands) reflows its lists with the room; the
-- others (Under merchant price, Services) are drawn at their first size, scaled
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
	T.LayoutTabs(true)
	for _, tab in ipairs(TABS) do
		local pane = T.panes[tab.id]
		if pane then
			-- A view that shares its tab: its small buttons over it.
			local top = T.ViewsTop(tab.id)
			if tab.layout then
				fitPane(pane, pw, ph, 1, top)
				ns.Safe(tab.layout, pane, pw, ph - top)
			else
				fitPane(pane, pw, ph, math.min(1, pw / SV.paneW, (ph - top) / (tab.tall or SV.paneH)), top)
			end
		end
	end
end

-- The window lies over the game's map: opened from one of its buttons, the
-- map would be behind it. It goes under the map until the map closes (the
-- game's own notice, EventRegistry "WorldMapOnHide"), after the fight if
-- one began meanwhile: the window holds the game's own secure buttons.
-- `T.lowered`: what it is under, each until that closes.
T.lowered = {}
local function sink(why)
	local f = T.frame
	if not f or not f:IsShown() or ns.InCombat() then return false end
	T.lowered[why] = true
	f:SetFrameStrata("LOW")
	return true
end
local function rise(why)
	if not T.lowered[why] or ns.InCombat() or not T.frame then return false end
	T.lowered[why] = nil
	if next(T.lowered) == nil then T.frame:SetFrameStrata("HIGH") end
	return true
end

function T.UnderMap()
	local E = EventRegistry
	if not (E and E.RegisterCallback) then return false end
	if not T.mapHeard then
		T.mapHeard = pcall(E.RegisterCallback, E, "WorldMapOnHide", function() T.OverMap() end, T)
		if not T.mapHeard then return false end
	end
	return sink("map")
end
function T.OverMap() return rise("map") end

-- The same for a recipe opened from it: the profession's window would be
-- behind. Over it again once that closes, or as soon as the player turns to
-- this one (a tab, its title dragged, its key).
function T.UnderCraft() return sink("craft") end
function T.OverCraft() return rise("craft") end
ns.On("TRADE_SKILL_CLOSE", function() T.OverCraft() end)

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
	f:SetScript("OnDragStart", function(self)
		T.OverCraft()
		self:StartMoving()
	end)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		ns.Safe(savePosition, self)
	end)
	surface(f, CANVAS)
	f:Hide()
	-- The requests' menu opened from the Services tab goes with it.
	f:SetScript("OnHide", function() ns.Safe(T.CloseMenu) end)
	-- Escape closes it, as the game's own windows.
	if type(UISpecialFrames) == "table" then table.insert(UISpecialFrames, "AzerothCapitalTerminal") end
	-- Header: the mark and the name, the market, and three small buttons:
	-- the options, the fold to a bar, the close.
	f.logo = f:CreateTexture(nil, "ARTWORK")
	f.logo:SetSize(20, 20)
	f.logo:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -9)
	f.logo:SetTexture(Th.Media("LogoRound"))
	local title = text(f, "name", 260)
	title:SetPoint("LEFT", f.logo, "RIGHT", 8, 0)
	title:SetText("AZEROTH CAPITAL")
	f.close = Th.IconButton(f, "close", "×", 24, function() f:Hide() end, function() return { ns.T("Chiudi", "Close") } end)
	f.close:SetPoint("TOPRIGHT", f, "TOPRIGHT", -8, -7)
	-- Fold the terminal to its title bar, today's number beside the name;
	-- the same button opens it again.
	f.mini = Th.IconButton(f, "minus", "–", 24, function() T.SetMini(not T.IsMini()) end,
		function() return { T.IsMini() and ns.T("Apri la finestra intera", "Open the whole window") or ns.T("Riduci a una barra", "Fold to a bar") } end)
	f.mini:SetPoint("RIGHT", f.close, "LEFT", -2, 0)
	f.miniText = text(f, "normal", MINI_W - 264)
	f.miniText:SetPoint("LEFT", f.logo, "RIGHT", 172, 0)
	f.miniText:Hide()
	-- The options page, one click away.
	f.options = Th.IconButton(f, "options", "?", 24, function() if ns.Options then ns.Options.Open() end end,
		function() return { ns.T("Opzioni", "Options") } end)
	f.options:SetPoint("RIGHT", f.mini, "LEFT", -2, 0)
	f.market = text(f, "small", 300, "RIGHT")
	f.market:SetPoint("RIGHT", f.options, "LEFT", -10, 0)
	-- One button a tab; one small button a view, for a tab with several.
	f.tabs, f.views, T.panes = {}, {}, {}
	for _, g in ipairs(GROUPS) do
		local b = tabButton(f, g)
		b:SetScript("OnClick", function() ns.Safe(T.Select, g.id) end)
		f.tabs[g.id] = b
	end
	for _, tab in ipairs(TABS) do
		local pane = CreateFrame("Frame", nil, f)
		pane:SetSize(w - 20, h - 112)
		pane:SetPoint("TOPLEFT", f, "TOPLEFT", 10, -70)
		pane:Hide()
		tab.build(pane)
		T.panes[tab.id] = pane
		local _, shared = T.GroupOf(tab.id)
		if shared then f.views[tab.id] = T.ViewButton(f, tab) end
	end
	-- What the folded bar leaves out.
	f.topRule, f.bottomRule = hairline(f, 12, -64, w - 24), hairline(f, 12, -(h - 32), w - 24)
	f.full = { f.market, f.options, f.topRule, f.bottomRule }
	for _, b in pairs(f.tabs) do f.full[#f.full + 1] = b end
	f.footer = text(f, "muted", w - 240)
	f.footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 12)
	-- Sync with the app: save and reload, then load what it prepared.
	local function syncTip(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		if T.SyncState() == "app" then
			GameTooltip:AddLine(ns.T("App desktop gratuita (facoltativa)", "Free desktop app (optional)"), GOLD[1], GOLD[2], GOLD[3])
			GameTooltip:AddLine(ns.T("Aggiunge il piano del giorno, i dati della regione e gli avvisi a gioco chiuso. Senza app l'addon funziona lo stesso. Clic: il link da copiare.", "It adds the day's plan, the region's data and alerts while the game is closed. Without it the addon works all the same. Click: the link to copy."), 1, 1, 1, true)
		elseif T.SyncState() == "installed" then
			GameTooltip:AddLine(ns.T("Ricarica il gioco", "Reload the game"), GOLD[1], GOLD[2], GOLD[3])
			GameTooltip:AddLine(ns.T("Con l'app installata e aperta: ricarico il gioco e leggo i suoi dati.", "With the app installed and open: I reload the game and read its data."), 1, 1, 1, true)
		else
			GameTooltip:AddLine(ns.T("Sincronizza con l'app", "Sync with the app"), GOLD[1], GOLD[2], GOLD[3])
			GameTooltip:AddLine(ns.T("Il gioco passa i dati all'app solo quando salva. Il primo clic salva e ricarica; quando l'app ha preparato i dati nuovi, «Carica» (qui o nel Prossimo passo) li carica.", "The game hands its data to the app only when it saves. The first click saves and reloads; once the app has prepared the new data, “Load” (here or in Next step) loads it."), 1, 1, 1, true)
		end
		GameTooltip:Show()
	end
	f.sync = Th.Button(CreateFrame("Button", nil, f, "UIPanelButtonTemplate"))
	f.sync:SetSize(180, 22)
	f.sync:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -22, 6)
	f.sync:SetScript("OnClick", function() ns.Safe(ns.Sync) end)
	f.sync:SetScript("OnEnter", syncTip)
	f.sync:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	-- Without the app: its offer, said once, one short line in a quiet chip
	-- where the sync button goes. A click shows its link to copy (the game
	-- cannot open one); a second press, for an app just installed,
	-- reloads (ns.Sync).
	f.app = CreateFrame("Button", nil, f, BACKDROP)
	Th.Surface(f.app, "chip")
	f.app:SetSize(180, 18)
	f.app:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -22, 8)
	glow(f.app)
	f.app.label = text(f.app, "muted", 172, "CENTER")
	f.app.label:SetPoint("CENTER", f.app, "CENTER", 0, 0)
	f.app.label:SetText(ns.T("Piano del giorno: app gratuita", "Daily plan: free app"))
	f.app:SetScript("OnClick", function() ns.Safe(ns.Sync) end)
	f.app:SetScript("OnEnter", syncTip)
	f.app:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	f.app:Hide()
	f.full[#f.full + 1] = f.footer
	f.full[#f.full + 1] = f.sync
	f.full[#f.full + 1] = f.app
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
		GameTooltip:AddLine(ns.T("Misura della finestra", "The window's size"), GOLD[1], GOLD[2], GOLD[3])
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

-- Whether a view shows (T.SHOWN; the view open always does); a tab's
-- button shows while one of its views does.
function T.TabShown(id)
	if id == T.tab then return true end
	local g = groupById(id)
	if g and not (#g.views == 1 and g.views[1] == id) then
		for _, v in ipairs(g.views) do
			if T.TabShown(v) then return true end
		end
		return false
	end
	local rule = T.SHOWN[id]
	if not rule then return true end
	local ok, on = pcall(rule)
	return ok and on == true
end

-- A view's small button, under the tabs: its name, gold and underlined
-- when it is the one open.
function T.ViewButton(f, tab)
	local b = Th.Chip(CreateFrame("Button", nil, f, BACKDROP))
	b:SetSize(140, HOME.chipH)
	b.label:SetText(ns.T(tab.label[1], tab.label[2]))
	b.id = tab.id
	b:SetScript("OnClick", function(self) ns.Safe(T.Select, self.id) end)
	b:Hide()
	return b
end

-- The small buttons of the tab open's views. Where the words of all of
-- them and their margins do not fit, the margins go first, then a little
-- of the longest.
function T.LayoutViews(f)
	local open = T.GroupOf(T.tab)
	local views, words = {}, 0
	for _, g in ipairs(GROUPS) do
		for _, v in ipairs(g.views) do
			local b = f.views and f.views[v]
			if b and g == open and T.TabShown(v) and T.ViewsTop(v) > 0 then
				b.need = math.min(196, T.TextWidth(b.label, 6))
				views[#views + 1], words = b, words + b.need
				b.view = v
			elseif b then
				b:Hide()
			end
		end
	end
	local x, n = 22, #views
	local room = (T.size and T.size.w or W) - 2 * x - 6 * (n - 1)
	local margin = math.max(8, math.min(24, math.floor((room - words) / math.max(1, n))))
	local least, wide = 90, 0
	for _, b in ipairs(views) do wide = wide + math.max(least, b.need + margin) end
	if wide > room then least = 0 end
	local part = math.min(1, (room - n * margin) / math.max(1, words))
	for _, b in ipairs(views) do
		local chip = math.max(least, math.floor(b.need * part) + margin)
		b:SetSize(chip, HOME.chipH)
		b.label:SetWidth(chip - 4)
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", f, "TOPLEFT", x, -72)
		x = x + chip + 6
		Th.Choose(b, b.view == T.tab)
		b:Show()
	end
end

-- The buttons of the tabs shown, one after the other from the left, as
-- wide as the room shared among them allows; under them, the views of the
-- tab open when it has several.
-- (`whole`: from T.Layout. Folded to its bar, it has none.)
function T.LayoutTabs(whole)
	local f = T.frame
	if not (f and f.tabs) or T.IsMini() then return end
	-- A tab that has one view now, or no more (Trade, with its first
	-- merchant price to beat): its panes move.
	local tops = ""
	for _, g in ipairs(GROUPS) do tops = tops .. T.ViewsTop(g.views[1]) .. " " end
	if f.tops ~= tops then
		f.tops = tops
		if not whole then return T.Layout() end
	end
	local shown = {}
	for _, g in ipairs(GROUPS) do
		local b = f.tabs[g.id]
		if b then
			b.label:SetText(tabLabel(g))
			if T.TabShown(g.id) then shown[#shown + 1] = b else b:Hide() end
		end
	end
	-- As wide as the words, with the icons and then without; else the room
	-- shared.
	local width = T.size and T.size.w or W
	local words = 0
	for _, b in ipairs(shown) do
		Th.Role(b.label, "label")
		b.label:SetWidth(0)
		b.need = T.TextWidth(b.label) + 24
		words = words + b.need + TAB_GAP
	end
	local room = width - 28
	local icons = words + #shown * 22 <= room
	local own = icons or words <= room
	local shared = T.TabMetrics(width, #shown)
	T.tabs = own and (icons and "icons" or "words") or "shared"
	local at = 14
	for _, b in ipairs(shown) do
		local tabW = own and b.need + (icons and 22 or 0) or shared
		b:SetTabWidth(tabW, icons, not own)
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", f, "TOPLEFT", at, -36)
		b:Show()
		at = at + tabW + TAB_GAP
	end
	T.LayoutViews(f)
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
		for _, b in pairs(f.views or {}) do b:Hide() end
		f.miniText:Show()
	else
		f.miniText:Hide()
		T.Layout()
	end
	Th.SetIcon(f.mini, on and "down" or "minus", on and "+" or "–")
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
	-- (It holds secure buttons: placed again after the fight.)
	if ns.InCombat() then
		T.placeLater = true
		return
	end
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
	if ns.AppFile() or (S and S.SyncPending and S.SyncPending()) then return "sync" end
	if S and S.syncAsked and ns.Now() - S.syncAsked < 120 then return "installed" end
	return "app"
end

-- The footer, one line on every tab: where the prices come from and how
-- old they are (T.PricesText, in red after 12 hours), the app's source and
-- this house's scan: «Prezzi dall'app, 3 h fa · Data by Umbral Market ·
-- scansione di 5 min fa»; «Prezzi dalla tua scansione di 5 min fa». The
-- market is the header's (top right), the free app's offer the chip
-- beside it.
function T.Footer()
	local s = T.PricesText()
	-- Its first letter in capitals, after a colour.
	local colour, rest = s:match("^(|c%x%x%x%x%x%x%x%x)(.*)$")
	if not colour then colour, rest = "", s end
	s = colour .. rest:sub(1, 1):upper() .. rest:sub(2)
	local d = data()
	if not d then return s end
	if type(d.attribution) == "string" and d.attribution ~= "" then s = s .. " · " .. ns.Plain(d.attribution) end
	local scan = ns.Scan and ns.Scan.AgeText()
	if scan then s = s .. " · " .. scan end
	return s
end

-- The market of the app's data in the player's words (Scan.lua
-- S.MarketText: «EU · GdR · Alleanza»), for the header; "" without.
function T.MarketText()
	local d = data()
	local S = ns.Scan
	return d and S and S.MarketText and S.MarketText(d.market) or ""
end

-- Over a page that stays as it was last drawn until it is ready: a click
-- on a row of then (a craft made meanwhile) does nothing.
function T.Veil(pane)
	local v = T.veil
	if not pane then
		if v then v:Hide() end
		return
	end
	if not v then
		v = CreateFrame("Frame", nil, T.frame)
		v:EnableMouse(true)
		T.veil = v
	end
	v:ClearAllPoints()
	v:SetAllPoints(pane)
	v:SetFrameLevel((tonumber((pane:GetFrameLevel())) or 1) + 200)
	v:Show()
end

-- (`bare`: the window round the page, which stays as it was last drawn.)
local draw = ns.Steadily(function(bare)
	local f = T.frame
	if not (f and f:IsShown()) then return end
	-- Folded: only today's number beside the name.
	if T.IsMini() then
		T.Veil(nil)
		local today = type(ns.Lists().today) == "table" and ns.Lists().today or nil
		f.miniText:SetText(today and (TX.accent .. T.Headline(today) .. "|r") or (TX.muted .. ns.T("Apri per il piano di oggi", "Open for today's plan") .. "|r"))
		return
	end
	T.LayoutTabs()
	local open = T.GroupOf(T.tab)
	for _, g in ipairs(GROUPS) do f.tabs[g.id]:SetChosen(g == open) end
	for _, tab in ipairs(TABS) do
		local pane = T.panes[tab.id]
		if tab.id == T.tab then
			pane:Show()
			-- (First the veil: a page that breaks as it is drawn is not left
			-- under it.)
			T.Veil(bare and pane or nil)
			if not bare then tab.fill(pane) end
		else
			pane:Hide()
		end
	end
	-- Without the app, its offer alone (a quiet chip); else the sync button.
	local state = T.SyncState()
	if state == "app" then
		f.sync:Hide()
		f.app:Show()
	else
		f.app:Hide()
		f.sync:Show()
		f.sync:SetText((state == "load" and ns.T("Carica i dati nuovi", "Load the new data"))
			or (state == "installed" and ns.T("Ricarica: app installata", "Reload: app installed")) or ns.T("Sincronizza con l'app", "Sync with the app"))
	end
	f.market:SetText(T.MarketText())
	f.footer:SetText(T.Footer())
end)
function T.Refresh() return draw() end
-- Whether the page chosen is Today with its plan, which rests on
-- everything (not folded, not the welcome's steps).
local function plan()
	return T.tab == "today" and not T.IsMini() and not (ns.Welcome and ns.Welcome.TodayFirst())
end
-- The page just opened: at once; Today, which rests on everything, as it
-- was last drawn while that is worked out in the frames after this one,
-- unless it is ready (Home.lua H.IsReady). Opening it stopped the game for
-- a fifth of a second.
local function arrive()
	if plan() and not ns.InCombat() and not ns.Home.IsReady() then
		draw(true)
		ns.Home.Soon("terminal", T.Refresh, true)
	else
		T.Refresh()
	end
end
-- Drawn again after a change: Today, which rests on everything, once that
-- is ready (Home.lua H.Soon).
function T.Redraw()
	if not (T.frame and T.frame:IsShown()) then return end
	if plan() then ns.Home.Soon("terminal", T.Refresh) else T.Refresh() end
end

-- A view chosen, or a tab (its view last chosen). Remembered for the tab.
local function choose(id)
	id = T.ViewFor(id)
	T.tab = id
	ns.Trail.Add("page " .. id)
	local g = T.GroupOf(id)
	if g then
		T.lastView = T.lastView or {}
		T.lastView[g.id] = id
	end
	return id
end

function T.Select(id)
	id = choose(id)
	T.OverCraft()
	if id ~= "services" then T.CloseMenu() end
	arrive()
end

-- The terminal open on one tab, unfolded (`/ac servizi`). False when it
-- cannot open (in combat).
function T.ShowTab(id)
	-- (Chosen before it opens, or the tab it was left on would be drawn
	-- first, for nothing.)
	local open = T.frame and T.frame:IsShown()
	if not open and ns.InCombat() then
		T.Show()
		return false
	end
	choose(id)
	T.OverCraft()
	if not open then T.Show() end
	if not (T.frame and T.frame:IsShown()) then return false end
	if T.IsMini() then T.SetMini(false) elseif open then arrive() end
	return true
end

-- The Market tab on one item.
function T.ShowItem(id)
	T.item = id
	if T.frame and T.frame:IsShown() then return T.Select("market") end
	if not ns.InCombat() then choose("market") end
	T.Show()
end

function T.Show()
	-- It holds secure buttons (open a profession): it opens out of combat.
	if InCombatLockdown and InCombatLockdown() then
		ns.Print(ns.T("La finestra di Azeroth Capital si apre fuori dal combattimento.", "The Azeroth Capital window opens out of combat."))
		return
	end
	local fresh = not T.frame
	T.frame = T.frame or build()
	T.OverCraft()
	T.frame:Show()
	if fresh and T.IsMini() then T.SetMini(true) else arrive() end
end

function T.Toggle()
	-- (Behind the profession's window it comes back over it.)
	if T.frame and T.frame:IsShown() and not T.OverCraft() then T.frame:Hide() return false end
	T.Show()
	return true
end

-- Key binding (Options → Keybindings → AddOns) and /click macros.
BINDING_NAME_AZEROTHCAPITAL_TERMINAL = ns.T("Apri o chiudi Azeroth Capital", "Open or close Azeroth Capital")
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
ns.On("PLAYER_REGEN_ENABLED", function()
	if not (WorldMapFrame and WorldMapFrame.IsShown and WorldMapFrame:IsShown()) then T.OverMap() end
	if not (ns.NativeCraft and ns.NativeCraft.Showing()) then T.OverCraft() end
	if T.placeLater then
		T.placeLater = nil
		ns.Safe(T.ResetPlace)
	elseif T.later then
		ns.Safe(refit)
	end
end)

-- Combat begins: the terminal closes (the game lets it, just before the
-- lockdown).
ns.On("PLAYER_REGEN_DISABLED", function() if T.frame and T.frame:IsShown() then T.frame:Hide() end end)

for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_MONEY", "AUCTION_HOUSE_CLOSED", "TRADE_SKILL_ITEM_CRAFTED_RESULT" }) do
	ns.On(event, function() if ns.Debounce then ns.Debounce("terminal", 0.5, T.Redraw) else T.Refresh() end end)
end

-- Today, the home, follows the news and where the player stands (its
-- Next line is the step of the place whose window is open).
local function refreshToday()
	if T.tab == "today" and T.frame and T.frame:IsShown() then
		if ns.Debounce then ns.Debounce("terminal", 0.5, T.Redraw) else T.Refresh() end
	end
end
if ns.News then ns.News.OnChange(refreshToday) end
for _, event in ipairs({ "AUCTION_HOUSE_SHOW", "MERCHANT_SHOW", "MERCHANT_CLOSED", "MAIL_SHOW", "MAIL_CLOSED", "BANKFRAME_OPENED", "BANKFRAME_CLOSED",
	-- (What is near, and the farming, change with the zone: the bar and the
	-- minimap follow it too.)
	"TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD" }) do
	ns.On(event, refreshToday)
end
T.RefreshToday = refreshToday

-- The style changed (Theme.lua): drawn again.
Th.OnChange(function() if T.frame and T.frame:IsShown() then T.Layout() T.Refresh() end end)

-- The enchanting requests changed (Services.lua): the Services tab, and
-- Today's line.
if ns.Services and ns.Services.OnChange then ns.Services.OnChange(function() T.OnServices() end) end
