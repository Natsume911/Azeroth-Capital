-- Azeroth Capital — the terminal's Quests and goods view («Missioni e
-- merce», in the Professions tab; the figures are Quests.lua's and
-- Levels.lua's). On the left the goods quests ask players to bring, those
-- the character can make at a profit first, or the quests this character
-- can still do, with what it lacks; on the right what is chosen: who asks
-- for the goods and from which level, or what the quest takes and what it
-- costs, with the button that puts it on the auction house's list. Over it
-- the level of who buys at this house. Nothing is bought, crafted or
-- handed in from here: the player does.

local _, ns = ...
local T = ns.Terminal
local G = ns.QuestGoods
local V = ns.Levels
local F = ns.Favor
local B = ns.Browse
-- (A file that waits for the game to be started again.)
if not (T and G and V and F and B) then return end
local U
local dim, coins, toItem = B.Dim, B.Coins, B.ToItem

local function W() return T.W end
local function num(v) return tonumber(v) or 0 end
local function signed(v) return (v >= 0 and "+" or "") .. coins(v) end
local function name(id) return ns.Items.Name(id) or string.format("#%d", id) end

-- The levels' chips: the quests that start in each.
local BANDS = { { 0, 60 }, { 1, 29 }, { 30, 49 }, { 50, 57 }, { 58, 60 } }
local band = 1

local function inBand(level) return level >= BANDS[band][1] and level <= BANDS[band][2] end
local function bandLabel(b) return b[1] == 0 and ns.T("Tutte", "All") or string.format("%d–%d", b[1], b[2]) end

local function bars()
	local row = {}
	for i, b in ipairs(BANDS) do
		row[i] = { key = i, label = bandLabel(b), on = i == band, click = function() band = i U.Again() end,
			tip = { i == 1 and ns.T("Missioni di ogni livello", "Quests of every level") or string.format(ns.T("Missioni dal livello %d al %d", "Quests from level %d to %d"), b[1], b[2]) } }
	end
	return { row }
end

-- ------------------------------------------------------------- the lists

local CLICK = { "Clic con la casa d'aste aperta: lo cerca lì. Altrimenti apre la sua scheda nel Mercato.", "Click with the auction house open: it searches it there. Else it opens its page in the Market tab." }

-- The quest of the chips' levels to name for a good; nil: none in them.
local function asked(e)
	if band == 1 then return e.x.main end
	local best
	for _, q in ipairs(e.x.list) do if inBand(q.level) and (not best or q == e.x.main or best ~= e.x.main and q.level > best.level) then best = q end end
	return best
end

local function goodsLines()
	local lines, made = {}, 0
	for _, e in ipairs(G.Goods()) do
		if asked(e) then
			local v = e.value
			local right
			if v then
				made = made + 1
				right = W().GREEN .. (e.day and string.format(ns.T("%s al giorno", "%s a day"), signed(e.day)) or string.format(ns.T("%s l'una", "%s each"), signed(v.profit / math.max(1, num(v.yield or 1))))) .. "|r"
			else
				right = e.low and coins(e.low) or dim("?")
			end
			local function tip()
				local out = { name(e.item), G.Line(e.item).text .. "." }
				if v then out[#out + 1] = ns.T("La sai creare, e a venderla ci guadagni.", "You can craft it, and it pays to sell.") end
				if e.sold then out[#out + 1] = string.format(ns.T("Se ne vendono circa %s al giorno in questa casa d'aste.", "About %s sell a day at this auction house."), (ns.Count(e.sold))) end
				return out
			end
			lines[#lines + 1] = { v and name(e.item) or dim(name(e.item)), right, false, tip, function() U.Choose(e.item) end, false, false, W().iconOf(e.item), key = e.item }
		end
	end
	return lines, made > 0 and ns.T("Prima quello che sai creare con guadagno", "First what you can craft at a profit") or ns.T("Merce che le missioni chiedono", "Goods that quests ask for")
end

local function questLines()
	local lines = {}
	for _, x in ipairs(G.Mine()) do
		if inBand(x.q.level) then
			local title = G.Title(x.q, #lines < 40)
			local left = x.ready and (ns.TICK .. " " .. title) or x.low and dim(title) or title
			if x.log then left = left .. "  " .. dim(ns.T("nel registro", "in your log")) end
			local right = x.ready and (W().GREEN .. ns.T("hai tutto", "you have it all") .. "|r") or x.spend and (x.est and "~" or "") .. coins(x.spend) or dim("?")
			local tip = { title, string.format(ns.T("Dal livello %d.", "From level %d."), x.q.level) }
			if x.q.aim then tip[#tip + 1] = ns.Native.Capital(G.AimText(x.q.aim)) .. "." end
			if not x.ready and x.spend then tip[#tip + 1] = string.format(ns.T("Quello che ti manca costa circa %s.", "What you lack costs about %s."), coins(x.spend)) end
			lines[#lines + 1] = { left, right, false, tip, function() U.Choose(x.q.id) end, false, false, W().iconOf(x.q.goods[1][1]), key = x.q.id }
		end
	end
	return lines, ns.T("Missioni per te · quanto ti manca", "Quests for you · what you lack")
end

-- ----------------------------------------------------------- what is chosen

-- How many more (or fewer) buyers of a level in two weeks, in words; nil:
-- not known, or about as many.
local function growth(level)
	local g = V.Growth(V.View(), level)
	if not g then return nil end
	local p = math.floor((g - 1) * 100 + (g >= 1 and 0.5 or -0.5))
	if p >= 5 then return string.format(ns.T("Chi compra a quel livello cresce: circa +%d %% in due settimane.", "Buyers of that level are growing: about +%d %% in two weeks."), p) end
	if p <= -5 then return string.format(ns.T("Chi compra a quel livello cala: circa %d %% in due settimane.", "Buyers of that level are falling: about %d %% in two weeks."), p) end
	return nil
end

local function goodsView(id)
	local pick
	for _, e in ipairs(G.Goods()) do if e.item == id and asked(e) then pick = e end end
	if not pick then for _, e in ipairs(G.Goods()) do if asked(e) then pick = e break end end end
	if not pick then return nil end
	local e, v = pick, pick.value
	local out = { id = e.item, name = name(e.item), icon = W().iconOf(e.item), rows = {}, buttons = {} }
	if v then
		out.first = string.format(ns.T("La crei con %s e la vendi a %s: %s l'una.", "You make it for %s and sell it at %s: %s each."),
			coins(v.cost / math.max(1, num(v.yield))), coins(v.ask or e.low or 0), signed(v.profit / math.max(1, num(v.yield))))
	else
		out.first = e.low and string.format(ns.T("Costa %s.", "It costs %s."), coins(e.low)) or ns.T("Manca un prezzo: scansiona la casa d'aste.", "A price is missing: scan the auction house.")
	end
	out.second = e.sold and string.format(ns.T("Se ne vendono circa %s al giorno in questa casa d'aste.", "About %s sell a day at this auction house."), (ns.Count(e.sold))) or ns.T("Le vendite non si conoscono ancora.", "Its sales are not known yet.")
	out.third = growth(asked(e).level) or ns.T("Le missioni dicono chi la compra, non quanti: conta quanto si vende.", "Quests say who buys it, not how many: what counts is how much sells.")
	if v then
		local text = ns.T("Vai a crearla", "Go and craft it")
		out.buttons[1] = { text = text, click = function() T.ShowTab("production") end, tip = { text, ns.T("Apre «Da creare e comprare»: quante farne oggi e i materiali.", "Opens \"To craft and buy\": how many to make today, and the materials.") } }
	end
	local look = ns.T("Vedi il prezzo", "See the price")
	out.buttons[#out.buttons + 1] = { text = look, click = toItem(e.item), tip = { look, ns.T(CLICK[1], CLICK[2]) } }
	out.title = ns.T("Chi la chiede", "Who asks for it")
	local list = {}
	for _, q in ipairs(e.x.list) do if inBand(q.level) then list[#list + 1] = q end end
	table.sort(list, function(a, b)
		if a.level ~= b.level then return a.level > b.level end
		return a.id < b.id
	end)
	for _, q in ipairs(list) do
		local title = G.Title(q, true)
		local about = G.AimText(q.aim) or G.WhoText(q.who)
		local tip = { title, string.format(ns.T("Dal livello %d, ne chiede %d.", "From level %d, it asks for %d."), q.level, G.Units(q, e.item)) }
		if q.who then tip[#tip + 1] = string.format(ns.T("Solo: %s.", "Only: %s."), G.WhoText(q.who)) end
		if q.aim then tip[#tip + 1] = ns.Native.Capital(G.AimText(q.aim)) .. "." end
		out.rows[#out.rows + 1] = { string.format("%d× %s%s", G.Units(q, e.item), title, about and "  " .. dim(about) or ""), string.format(ns.T("dal livello %d", "from level %d"), q.level), false, tip,
			G.ForMe(q) and not G.Done(q) and function() band = 1 U.mode = "mine" U.pick.mine = q.id U.Again() end or nil }
	end
	return out
end

local function questView(id)
	local x
	for _, e in ipairs(G.Mine()) do if inBand(e.q.level) and (e.q.id == id or not x) then x = e if e.q.id == id then break end end end
	if not x then return nil end
	local q = x.q
	local out = { id = q.id, name = G.Title(q, true), icon = W().iconOf(q.goods[1][1]), rows = {}, buttons = {} }
	local about = G.AimText(q.aim)
	out.first = (x.ready and ns.T("Hai già la merce che chiede.", "You already have the goods it asks for.")
		or x.spend and string.format(ns.T("Quello che ti manca costa circa %s.", "What you lack costs about %s."), coins(x.spend)) or ns.T("Manca un prezzo: scansiona la casa d'aste.", "A price is missing: scan the auction house."))
		.. (about and " " .. ns.Native.Capital(about) .. "." or "")
	out.second = x.log and ns.T("È nel tuo registro: questa merce non ti viene proposta da vendere.", "It is in your log: these goods are not offered for you to sell.")
		or string.format(ns.T("Si prende dal livello %d. Può chiederti prima altre missioni.", "It is taken from level %d. It may ask for other quests first."), q.level)
	local on = F.Wanted("quest", q.id) ~= nil
	if on or #G.Missing(q.id) > 0 then
		local text = on and ns.T("Togli dalla lista", "Take off the list") or ns.T("Metti nella lista", "Put on the list")
		out.buttons[1] = { text = text, click = function() F.Want("quest", q.id) end,
			tip = { text, ns.T("Quello che manca va nella lista sopra la ricerca della casa d'aste, col prezzo massimo. Compri tu, coi pulsanti del gioco. Di nuovo, lo toglie.",
				"What is missing goes on the list over the auction house's search, with the most to pay. You buy it, with the game's buttons. Again, it is taken off.") } }
	end
	out.title = ns.T("Merce che chiede", "Goods it asks for")
	for _, r in ipairs(x.rows) do
		local price = r.have >= r.n and dim(ns.T("ce l'hai", "you have it")) or r.how == "make" and (W().GREEN .. coins(r.make) .. "|r") or r.spend and (r.est and "~" or "") .. coins(r.spend) or dim("?")
		local tip = { name(r.i), ns.T(CLICK[1], CLICK[2]) }
		if r.make then table.insert(tip, 2, string.format(ns.T("La sai creare: ti costa %s invece di %s.", "You can craft it: it costs you %s instead of %s."), coins(r.make), r.spend and coins(r.spend) or "?")) end
		out.rows[#out.rows + 1] = { B.Need(r.have, r.n, name(r.i)) .. (r.how == "make" and "  " .. dim(ns.T("la crei tu", "you make it")) or ""), price, r.i, tip, toItem(r.i) }
	end
	return out
end

-- ----------------------------------------------------------- the top cards

local function rangeLines(view)
	local tip = { ns.T("Il livello di chi compra", "The level of who buys"),
		ns.T("Si ricava da quello che si vende: un oggetto per il livello 24 lo compra chi è intorno al 24.", "It is worked out from what sells: an item for level 24 is bought by those around 24.") }
	for r = 1, V.RANGES do
		local now, later = math.floor(view.share[r] * 100 + 0.5), math.floor(view.later[r] * 100 + 0.5)
		if now > 0 or later > 0 then
			tip[#tip + 1] = view.was and string.format(ns.T("Livello %s: %d %% delle vendite, circa %d %% tra due settimane", "Level %s: %d %% of the sales, about %d %% in two weeks"), V.Label(r), now, later)
				or string.format(ns.T("Livello %s: %d %% delle vendite", "Level %s: %d %% of the sales"), V.Label(r), now)
		end
	end
	return tip
end

local function cards()
	local view = V.View()
	local out = {}
	out[1] = { glyph = "chart", label = ns.T("Livello di chi compra", "Level of who buys"), figure = view and view.median and tostring(math.floor(view.median + 0.5)) or "?",
		sub = view and view.ahead and string.format(ns.T("circa %d tra due settimane", "about %d in two weeks"), math.floor(view.ahead + 0.5)) or view and ns.T("il confronto tra qualche giorno", "the comparison in a few days") or ns.T("dopo la prossima scansione", "after the next scan"),
		tip = function() return view and rangeLines(view) or { ns.T("Il livello di chi compra", "The level of who buys"), ns.T("Lo dice la prossima scansione completa della casa d'aste.", "The next full scan of the auction house tells it.") } end }
	local made, best = 0, nil
	for _, e in ipairs(G.Goods()) do if e.value then made, best = made + 1, best or e end end
	out[2] = { glyph = "tag", label = ns.T("Merce che sai creare", "Goods you can craft"), figure = tostring(made), sub = best and name(best.item) or "",
		tip = function() return { ns.T("Merce che sai creare", "Goods you can craft"), ns.T("Chieste da qualche missione, e a crearle oggi ci guadagni.", "Some quest asks for them, and crafting them pays today.") } end,
		click = function() U.View("goods") end }
	local mine, ready, log = G.Mine(), 0, 0
	for _, x in ipairs(mine) do
		if x.ready then ready = ready + 1 end
		if x.log then log = log + 1 end
	end
	out[3] = { glyph = "list", label = ns.T("Missioni per te", "Quests for you"), figure = tostring(#mine), sub = ready > 0 and string.format(ns.T("%d con tutta la merce", "%d with all the goods"), ready) or "",
		tip = function() return { ns.T("Missioni per te", "Quests for you"), ns.T("Del tuo livello, ancora da fare, che chiedono merce venduta all'asta.", "Of your level, still to do, that ask for goods sold at auction.") } end,
		click = function() U.View("mine") end }
	local lack = 0
	for _, x in ipairs(mine) do if x.log and x.spend then lack = lack + x.spend end end
	out[4] = { glyph = "coin", label = ns.T("Nel tuo registro", "In your log"), figure = tostring(log), sub = log > 0 and (lack > 0 and string.format(ns.T("mancano circa %s", "about %s missing"), B.Round(lack)) or ns.T("hai tutto", "you have it all")) or "",
		tip = function() return { ns.T("Nel tuo registro", "In your log"), ns.T("Missioni già prese che chiedono merce venduta all'asta: quella che hai non ti viene proposta da vendere.", "Quests already taken that ask for goods sold at auction: those you have are not offered for you to sell.") } end,
		click = function() U.View("mine") end }
	return out
end

-- --------------------------------------------------------------- the view

local LISTS, VIEWS = { goods = goodsLines, mine = questLines }, { goods = goodsView, mine = questView }

U = B.New({
	id = "quests", views = { "goods", "mine", },
	name = function(v) return v == "goods" and ns.T("Da vendere", "To sell") or ns.T("Per te", "For you") end,
	cards = cards, bars = bars,
	list = function(mode) return LISTS[mode]() end, detail = function(mode, id) return VIEWS[mode](id) end,
	empty = function(mode) return mode == "mine" and ns.T("Nessuna missione di questi livelli ti chiede merce d'asta.", "No quest of these levels asks you for auction goods.") or ns.T("Nessuna merce per questi livelli.", "No goods for these levels.") end,
	events = { "QUEST_LOG_UPDATE" },
	sizes = { right = 120 },
})
ns.QuestsUI = U
B.Register(U, "quests", { "Missioni e merce", "Quests and goods" }, "favor")
