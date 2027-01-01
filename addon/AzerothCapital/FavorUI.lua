-- Azeroth Capital — the terminal's Crates and writs view («Casse e
-- commesse», in the Professions tab; the figures are Favor.lua's). Over it
-- the standing with the traders, the Merchant's Favor held and where the
-- crates go, with the way there on the map; on the left what to choose
-- from: the crates by what a point of Favor costs, the writs by what they
-- cost against what they pay, the professions with goods sold for Favor;
-- on the right what is chosen, with what it takes, the button that puts it
-- on the auction house's list and the one that opens the map on its place.
-- Nothing is bought, handed in or walked to from here: the player does.

local _, ns = ...
local T = ns.Terminal
local F = ns.Favor
local B = ns.Browse
-- (A file that waits for the game to be started again.)
if not (T and F and B) then return end
local U
local dim, coins, round, toItem = B.Dim, B.Coins, B.Round, B.ToItem

local function W() return T.W end

-- ------------------------------------------------------------- the lists

-- What a crate or a writ is of, without the words every one starts with
-- («Waylaid Crate: Expert Herbs»).
local function short(name) return ns.Native.Capital(name:match("^[^:]+:%s*(.+)$") or name) end
local function cost(v, est) return (est and "~" or "") .. coins(v) end

local CLICK = { "Clic con la casa d'aste aperta: lo cerca lì. Altrimenti apre la sua scheda nel Mercato.", "Click with the auction house open: it searches it there. Else it opens its page in the Market tab." }

local function crateLines()
	local lines = {}
	for _, x in ipairs(F.Crates()) do
		local name = short(F.Name(x.id))
		if x.held > 0 then name = name .. " ×" .. x.held end
		local left = x.low and dim(name) or x.ready and (ns.TICK .. " " .. name) or name
		local tip = { F.Name(x.id), x.per and string.format(ns.T("Un punto di Favore ti costa %s.", "A point of Favor costs you %s."), cost(x.per, x.est)) or ns.T("Manca un prezzo: scansiona la casa d'aste.", "A price is missing: scan the auction house.") }
		if x.ready then tip[#tip + 1] = ns.T("Hai già la cassa e quello che la riempie.", "You already have the crate and what fills it.") end
		if x.low then tip[#tip + 1] = string.format(ns.T("Si riempie dal livello %d.", "It is filled from level %d."), x.level) end
		lines[#lines + 1] = { left, x.per and cost(x.per, x.est) or dim("?"), false, tip, function() U.Choose(x.id) end, false, false, W().iconOf(x.id), key = x.id }
	end
	return lines, ns.T("Oro per ogni punto di Favore", "Gold for each point of Favor")
end

local function writLines()
	local lines, sum = {}, F.WritSum()
	for _, x in ipairs(F.Writs()) do
		local name = F.Name(x.item)
		local left = (x.done or x.low) and dim((x.done and (ns.TICK .. " ") or "") .. name) or x.ready and (ns.TICK .. " " .. name) or name
		if x.how == "make" and not x.done then left = left .. "  " .. dim(ns.T("la crei tu", "you make it")) end
		local right = x.done and dim(ns.T("fatta", "done")) or x.cost and cost(x.cost, x.est) or dim("?")
		local tip = { name, string.format(ns.T("+%d reputazione e fino a %s", "+%d reputation and up to %s"), x.rep, ns.Coins(x.most)) }
		if x.done then tip[#tip + 1] = ns.T("Già consegnata da questo personaggio: non la prende due volte.", "Already handed in by this character: it is taken once only.") end
		if x.low then tip[#tip + 1] = string.format(ns.T("Si consegna dal livello %d.", "It is handed in from level %d."), x.level) end
		lines[#lines + 1] = { left, right, false, tip, function() U.Choose(x.quest) end, false, false, W().iconOf(x.item), key = x.quest }
	end
	return lines, string.format(ns.T("Commesse da fare: %d · costo in tutto", "Writs to do: %d · cost in all"), sum.left)
end

local function slugName(slug) return slug == "other" and ns.T("Altro", "Other") or ns.ProfessionLabel(slug) or slug end

local function goodsLines()
	local lines = {}
	for _, e in ipairs(F.Professions()) do
		local name = slugName(e.slug)
		local count = e.known and string.format("%d/%d", e.known, e.n) or tostring(e.n)
		lines[#lines + 1] = { e.mine and name or dim(name), e.mine and count or dim(count), false,
			{ name, e.known and string.format(ns.T("Ne conosci %d su %d.", "You know %d of %d."), e.known, e.n) or string.format(ns.T("In vendita per Favore: %d.", "On sale for Favor: %d."), e.n) },
			function() U.Choose(e.slug) end, false, false, T.SkillIcon(e.slug) or false, key = e.slug }
	end
	return lines, ns.T("Cosa si compra col Favore", "What Favor buys")
end

local LISTS = { crates = crateLines, writs = writLines, goods = goodsLines }

-- ------------------------------------------------------------- what is chosen

-- { name, icon, first, second, title, rows, place, want = { kind, id } }.
local function need(g, name) return B.Need(g.have, g.n, name) end

local function crateView(id)
	local x = F.Crate(id) or F.Crates()[1]
	if not x then return nil end
	local v = { id = x.id, name = F.Name(x.id), icon = W().iconOf(x.id), place = F.Camp(), want = { "crate", x.id }, rows = {} }
	local favor = (x.said == "paid" and "" or "~") .. tostring(x.favor or "?")
	v.first = x.cost and string.format(ns.T("Riempila con %d %s: %s in tutto per %s Favore (%s a punto).", "Fill it with %d %s: %s in all for %s Favor (%s a point)."),
		x.best.n, F.Name(x.best.i), cost(x.cost, x.est), favor, cost(x.per or 0, x.est)) or ns.T("Manca un prezzo: scansiona la casa d'aste.", "A price is missing: scan the auction house.")
	v.second = x.low and string.format(ns.T("Si riempie dal livello %d.", "It is filled from level %d."), x.level)
		or x.said == "paid" and ns.T("Il Favore è quello delle tue consegne.", "The Favor is that of your own hand-ins.")
		or ns.T("~: riferito dai giocatori. Dalla tua prima consegna vedi quello vero.", "~: as players report it. From your first hand-in you see the real one.")
	v.title = ns.T("Basta uno di questi, più la cassa", "Any one of these, and the crate")
	v.rows[1] = { need(x.crate, v.name), x.crate.cost and cost(x.crate.cost, x.crate.est) or dim("?"), x.crate.i, nil, toItem(x.crate.i) }
	for k, b in ipairs(x.bundles) do
		local text = b.cost and cost(b.cost, b.est) or dim("?")
		local tip = { string.format("%d× %s", b.n, F.Name(b.i)), b.vendor and ns.T("Si compra dal mercante.", "Bought from a merchant.") or ns.T(CLICK[1], CLICK[2]) }
		local convert = b.convert and ns.Disenchant and ns.Disenchant.HereText(b.convert, b.i)
		if convert then table.insert(tip, 2, convert .. ".") end
		v.rows[#v.rows + 1] = { need(b, F.Name(b.i)), k == 1 and b.cost and (W().GREEN .. text .. "|r") or text, b.i, tip, toItem(b.i) }
	end
	return v
end

local function writView(quest)
	local x = F.Writ(quest) or F.Writs()[1]
	if not x then return nil end
	local v = { id = x.quest, name = F.Name(x.item), icon = W().iconOf(x.item), want = { "writ", x.quest }, rows = {} }
	v.first = string.format(ns.T("+%d reputazione e una borsa con fino a %s. Una volta sola per personaggio.", "+%d reputation and a purse with up to %s. Once only for each character."), x.rep, ns.Coins(x.most))
	v.place = not x.done and F.Place(x) or nil
	local share, purses = F.Share()
	if x.done then
		v.second, v.want = ns.T("Già consegnata da questo personaggio: non la prende due volte.", "Already handed in by this character: it is taken once only."), nil
	elseif x.low then
		v.second = string.format(ns.T("Si consegna dal livello %d.", "It is handed in from level %d."), x.level)
	elseif not x.cost then
		v.second = x.spell and ns.T("La sai creare: apri la professione una volta, così so quanto ti costa.", "You can make it: open the profession once, so its cost is known.")
			or ns.T("Nessun prezzo per l'oggetto o per la commessa: scansiona la casa d'aste, o fallo creare.", "No price for the item or the writ: scan the auction house, or have it made.")
	elseif share then
		v.second = string.format(ns.T("In tutto %s. Le tue ultime borse (%d) davano in media il %d %% del massimo: qui circa %s.", "%s in all. Your last purses (%d) gave %d %% of the most on average: about %s here."),
			cost(x.cost, x.est), purses, math.floor(share * 100 + 0.5), coins(x.most * share))
	else
		v.second = string.format(ns.T("In tutto %s. Il contenuto della borsa varia: l'addon segna le tue e ti dirà la media.", "%s in all. What the purse holds varies: the addon notes yours and will tell you the average."), cost(x.cost, x.est))
	end
	if x.spell and not x.done and x.how ~= "have" then v.craft = { x.spell, x.buy.have and x.n - x.buy.have } end
	if not x.done and not v.place then v.note = ns.T("Quando la accetti, il gioco segna sulla mappa dove va.", "The map shows where it goes once you accept it.") end
	v.title = ns.T("Cosa serve", "What it takes")
	v.rows[1] = { need(x.writ, F.Name(x.id)), x.writ.cost and cost(x.writ.cost, x.writ.est) or dim("?"), x.id, nil, toItem(x.id) }
	local bought = x.buy.cost and cost(x.buy.cost, x.buy.est) or dim(ns.T("nessuno la vende", "nobody sells it"))
	v.rows[2] = { need(x.buy, v.name), (x.how == "buy" or x.how == "have") and x.buy.cost and (W().GREEN .. bought .. "|r") or bought, x.item, nil, toItem(x.item) }
	if x.spell and x.how ~= "have" then
		local made = x.make and cost(x.make) or dim("?")
		v.rows[3] = { ns.T("Oppure creala tu: i materiali", "Or make it yourself: the materials"), x.how == "make" and (W().GREEN .. made .. "|r") or made, false,
			{ v.name, ns.T(CLICK[1], CLICK[2]) }, toItem(x.item), false, false, W().iconOf(x.item) }
	elseif x.how ~= "have" and ns.ArtisansUI then
		v.rows[3] = { ns.T("Oppure falla creare: chi la sa fare", "Or have it made: who can make it"), "", false,
			{ v.name, ns.T("Clic: gli artigiani che la sanno creare e la richiesta pronta.", "Click: the crafters who can make it, and the request ready.") }, function() ns.ArtisansUI.Open(x.item) end }
	end
	return v
end

-- What is missing for a good: the Favor with today's crates, the standing
-- with the cheapest writs; "" when nothing is.
local function missing(x, favor)
	local out = {}
	local n = favor and x.favor - favor or 0
	if n > 0 then
		local w = F.ForFavor(n)
		out[1] = w and w.all and string.format(ns.T("Ti mancano %d Favore: con le casse di oggi circa %s.", "You lack %d Favor: about %s with today's crates."), n, coins(w.cost))
			or string.format(ns.T("Ti mancano %d Favore.", "You lack %d Favor."), n)
	end
	local rep = x.need and not x.met and F.RepMissing(x.need) or 0
	if rep > 0 then
		local w = F.ForRep(rep)
		out[#out + 1] = w and w.all and string.format(ns.T("Per %s: %d commesse, circa %s, e ne pagano fino a %s.", "For %s: %d writs, about %s, and they pay up to %s."), F.Standing(x.need), w.count, coins(w.cost), coins(w.most))
			or string.format(ns.T("Per %s ti mancano %d di reputazione.", "For %s you lack %d reputation."), F.Standing(x.need), rep)
	end
	return table.concat(out, " ")
end

local function goodsView(slug)
	local top = F.Professions()[1]
	slug = slug or top and top.slug
	if not slug then return nil end
	local w = W()
	local goods, waiting = F.Goods(slug)
	local favor = F.Held()
	-- (The one chosen in the list, else the first still to take.)
	local x = goods[1]
	for _, g in ipairs(goods) do if g.item == U.good then x = g end end
	if not x then return nil end
	local v = { id = slug, name = F.Name(x.item), icon = w.iconOf(x.item), rows = {}, place = x.seller }
	if x.known then
		v.first = ns.T("La conosci già.", "You already know it.")
	elseif x.day and x.day > 0 then
		local worth = F.ForFavor(x.favor)
		v.first = worth and worth.all and string.format(ns.T("%d Favore (circa %s di casse). Vendendo la tua parte rende circa %s al giorno.", "%d Favor (about %s of crates). Selling your share, it earns about %s a day."), x.favor, coins(worth.cost), coins(x.day))
			or string.format(ns.T("%d Favore. Vendendo la tua parte rende circa %s al giorno.", "%d Favor. Selling your share, it earns about %s a day."), x.favor, coins(x.day))
	elseif x.profit and x.profit <= 0 then
		v.first = string.format(ns.T("%d Favore. Oggi crearla per venderla è in perdita.", "%d Favor. Today crafting it to sell is a loss."), x.favor)
	elseif slug == "other" then
		v.first = string.format(ns.T("%d Favore.", "%d Favor."), x.favor)
	else
		v.first = string.format(ns.T("%d Favore. Quanto rende lo saprò quando avrai aperto la professione e scansionato la casa d'aste.", "%d Favor. What it earns is known once you have opened the profession and scanned the auction house."), x.favor)
	end
	v.second = not x.known and missing(x, favor) or ""
	if v.second == "" and not x.known and favor then v.second = ns.T("Hai tutto per comprarla.", "You have all it takes to buy it.") end
	v.title = slugName(slug) .. (slug ~= "other" and top and " · " .. ns.T("prima quella che rende di più", "the best earner first") or "")
	for _, g in ipairs(goods) do
		local name = F.Name(g.item)
		local left = g.known and dim(ns.TICK .. " " .. name) or g == x and w.GOLD_TEXT .. name .. "|r" or name
		-- (In a narrow window a name leaves no room for it: the card says it.)
		if g.day and not g.known and (U.P.rw or 400) >= 360 then left = left .. "  " .. w.GREEN .. ns.Coined("+" .. coins(g.day)) .. "|r" .. dim(ns.T(" al giorno", " a day")) end
		local standing = g.need and F.Standing(g.need) or nil
		local right = string.format(ns.T("%d Favore", "%d Favor"), g.favor)
		if g.known then right = dim(ns.T("la sai", "known")) elseif standing then right = (g.met and w.GREEN or w.RED) .. standing .. "|r · " .. right end
		-- (Under the mouse, the game's own tooltip: what it teaches.)
		v.rows[#v.rows + 1] = { left, right, g.item, false, function() U.good = g.item U.Refresh() end, false, false, w.iconOf(g.item) }
	end
	U.waiting = waiting > 0
	return v
end

local VIEW = { crates = crateView, writs = writView, goods = goodsView }

-- What is chosen with its buttons: what it lacks, on the auction house's
-- list (again, off it), and the way there on the map.
local function detail(mode, pick)
	local v = VIEW[mode](pick)
	if not v then return nil end
	v.buttons = {}
	local want = v.want
	local on = want and F.Wanted(want[1], want[2]) ~= nil
	if want and (on or #F.Missing(want[1], want[2]) > 0) then
		local text = on and ns.T("Togli dalla lista", "Take off the list") or ns.T("Metti nella lista", "Put on the list")
		v.buttons[1] = { text = text, click = function() F.Want(want[1], want[2]) end,
			tip = { text, ns.T("Quello che manca va nella lista sopra la ricerca della casa d'aste, col prezzo massimo. Compri tu, coi pulsanti del gioco. Di nuovo, lo toglie.",
				"What is missing goes on the list over the auction house's search, with the most to pay. You buy it, with the game's buttons. Again, it is taken off.") } }
	end
	if v.craft then
		local text = ns.T("Apri la ricetta", "Open the recipe")
		v.buttons[#v.buttons + 1] = { text = text, click = function() ns.Home.OpenRecipe(v.craft[1], v.craft[2]) end,
			tip = { text, ns.T("Apre la professione su questa ricetta. Creare resta un tuo clic.", "Opens the profession on this recipe. Crafting stays your click.") } }
	end
	if v.place then
		local text = ns.T("Mostra sulla mappa", "Show on the map")
		v.buttons[#v.buttons + 1] = { text = text, click = function() ns.Places.Show(v.place) end, tip = { text, ns.Places.Describe(v.place) } }
		v.note = nil
	end
	return v
end

-- ----------------------------------------------------------- the top cards

local function cards()
	local favor, rep = F.Held()
	local camp = F.Camp()
	local sealed = F.Sealed()
	local sum = F.WritSum()
	local out = {}
	out[1] = { glyph = "shield", label = rep and rep.name or ns.T("Reputazione", "Standing"), figure = rep and F.Standing(rep.reaction) or "?",
		sub = rep and rep.max > 0 and string.format("%d / %d", rep.value, rep.max) or "",
		tip = function() return { rep and rep.name or ns.T("Reputazione", "Standing"),
			ns.T("Sale con le commesse. Più è alta, più ricette puoi comprare col Favore.", "It rises with the writs. The higher it is, the more recipes you can buy with Favor.") } end }
	out[2] = { glyph = "coin", label = ns.T("Favore del Mercante", "Merchant's Favor"), figure = favor and tostring(favor) or "?",
		sub = sealed.count > 0 and string.format(ns.T("%s%d nelle casse piene", "%s%d in the filled crates"), sealed.sure and "+" or "+~", sealed.favor) or "",
		tip = function() return { ns.T("Favore del Mercante", "Merchant's Favor"),
			ns.T("Lo danno le casse riempite e consegnate. Ci compri ricette, insegne e una cavalcatura.", "Filled crates, handed in, give it. It buys recipes, a tabard and a mount.") } end,
		click = function() U.View("goods") end }
	out[3] = { glyph = "tag", label = ns.T("Commesse convenienti", "Writs worth doing"), figure = tostring(sum.n),
		sub = sum.n > 0 and string.format(ns.T("%s · fino a %s", "%s · up to %s"), round(sum.cost), round(sum.most)) or "",
		tip = function() return { ns.T("Commesse convenienti", "Writs worth doing"),
			string.format(ns.T("Costano meno di metà del massimo che possono pagare: %s in tutto, per %d reputazione e fino a %s.", "They cost less than half of the most they can pay: %s in all, for %d reputation and up to %s."), coins(sum.cost), sum.rep, coins(sum.most)) } end,
		click = function() U.View("writs") end }
	out[4] = { glyph = "pin", label = ns.T("Consegna delle casse", "Where crates go"), figure = camp and camp.n or "?", sub = camp and camp.z or "",
		tip = function() return { camp and ns.Places.Describe(camp) or "?", ns.T("Clic: apre la mappa sul posto, col segnalino.", "Click: opens the map on the place, with a pin.") } end,
		click = function() if camp then ns.Places.Show(camp) end end }
	return out
end

-- --------------------------------------------------------------- the view

U = B.New({
	id = "favor", views = { "crates", "writs", "goods", },
	name = function(v) return v == "crates" and ns.T("Casse", "Crates") or v == "writs" and ns.T("Commesse", "Writs") or ns.T("Ricompense", "Rewards") end,
	cards = cards, list = function(mode) return LISTS[mode]() end, detail = detail,
	events = { "CURRENCY_DISPLAY_UPDATE", "UPDATE_FACTION", "QUEST_LOG_UPDATE" },
})
ns.FavorUI = U
-- After what to craft and buy, in its tab.
B.Register(U, "favor", { "Casse e commesse", "Crates and writs" }, "production")
