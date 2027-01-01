-- Azeroth Capital — the terminal's All recipes view («Tutte le ricette», in
-- the Professions tab; the figures are Recipes.lua's). On the left every
-- recipe of a profession, had or not, what earns the most a day first (or
-- by the skill it asks), under a box that searches those of all of them by
-- name or by what they take; on the right the one chosen: what one costs
-- and earns, where it is learned, what it takes, how many to make today,
-- who else can make it, which quests ask for it. Nothing is bought, learned
-- or crafted from here: the player does.

local _, ns = ...
local T = ns.Terminal
local R = ns.AllRecipes
local B = ns.Browse
-- (A file that waits for the game to be started again.)
if not (T and R and B) then return end
local U
local dim, coins, toItem = B.Dim, B.Coins, B.ToItem

local function W() return T.W end
local function num(v) return tonumber(v) or 0 end
local function signed(v) return v < 0 and "-" .. coins(-v) or "+" .. coins(v) end
local function name(id) return ns.Items.Name(id) or string.format("#%d", id) end
-- A recipe's own name.
local function nameOf(spell)
	local e = R.Get(spell)
	return e and e.name or "?"
end

local slug            -- the profession shown (nil: the page never opened)
local order = "gain"  -- or "skill"

local function profession(s)
	slug = s
	U.pick = {}
	if U.query ~= "" then U.Search("") end
	U.Again()
end

local function iconOf(e)
	local icon = e.out and W().iconOf(e.out)
	if icon then return icon end
	local get = C_Spell and C_Spell.GetSpellTexture
	return get and get(e.id) or T.SkillIcon(e.slug) or false
end

-- ------------------------------------------------------------- the chips

local function bars()
	local own = R.Own()
	local list = {}
	for _, s in ipairs(R.SLUGS) do list[#list + 1] = s end
	table.sort(list, function(a, b)
		if (own[a] ~= nil) ~= (own[b] ~= nil) then return own[a] ~= nil end
		return a < b
	end)
	local row = {}
	for i, s in ipairs(list) do
		local label = ns.ProfessionLabel(s)
		local tip = { label, own[s] and string.format(ns.T("La tua abilità: %d.", "Your skill: %d."), own[s]) or ns.T("Non è una tua professione.", "Not a profession of yours.") }
		local known, all = R.Count(s)
		if known and all > 0 then tip[#tip + 1] = string.format(ns.T("Ne conosci %d su %d.", "You know %d of %d."), known, all) end
		row[i] = { key = s, label = label, icon = T.SkillIcon(s), off = not own[s], on = s == slug and U.query == "", tip = tip, click = function() profession(s) end }
	end
	return { row }
end

local function beside()
	local gain = order == "gain"
	return { label = gain and ns.T("Per guadagno", "By profit") or ns.T("Per abilità", "By skill"), on = false,
		tip = { ns.T("L'ordine delle ricette", "The order of the recipes"), gain and ns.T("Prima quelle che rendono di più al giorno. Clic: per abilità richiesta, dalla più alta.", "First what earns the most a day. Click: by the skill asked, the highest first.")
			or ns.T("Per abilità richiesta, dalla più alta. Clic: prima quelle che rendono di più.", "By the skill asked, the highest first. Click: first what earns the most.") },
		click = function()
			order = gain and "skill" or "gain"
			U.Again()
		end }
end

-- -------------------------------------------------------------- the list

-- The most recipes of a search worked out (a profession has under 600).
local MOST = 600
local FILTER = { all = function() return true end, known = R.Known, learn = function(e) return not R.Known(e) end }

-- What the list shows now: the recipes in order, and whether some are
-- still being read or worked out.
local function current(view)
	local found, reading, group
	if U.query ~= "" then found, reading, group = R.Find(U.query) else found, reading = R.List(slug) end
	local list = {}
	for _, e in ipairs(found) do if FILTER[view](e) then list[#list + 1] = e end end
	-- (A word many recipes have: the first by name are worked out.)
	local first = list
	if #list > MOST then
		first = {}
		for k = 1, MOST do first[k] = list[k] end
	end
	local busy = R.Work(first, U.Refresh)
	-- To learn: those nobody says how to learn after the others, so the
	-- first of the list is the one the tile calls the best.
	if view == "learn" then
		local by = group
		group = {}
		for _, e in ipairs(list) do group[e] = (by and by[e] or 0) * 2 + (R.Told(e) and 0 or 1) end
	end
	return R.Sorted(list, order, group), reading, busy
end

-- (`whole`: with «al giorno» / «l'una», which a narrow list leaves to the
-- line's sentences.)
local function figure(e, whole)
	local f = R.Facts(e)
	if not f then return dim("…") end
	if order == "skill" and not whole then
		if num(f.skill) <= 0 then return dim("?") end
		return (f.est and "~" or "") .. f.skill
	end
	local v = f.v
	if not v then return f.mats and dim(coins(f.mats)) or dim("?") end
	if not v.profit then return dim("?") end
	if v.profit <= 0 then return W().RED .. signed(v.profit) .. "|r" end
	local day = f.day and f.day >= 1
	local gain = signed(day and f.day or v.profit / math.max(1, num(v.yield)))
	if whole or U.lw >= 290 then gain = string.format(day and ns.T("%s al giorno", "%s a day") or ns.T("%s l'una", "%s each"), gain) end
	return f.sure and W().GREEN .. gain .. "|r" or dim(gain)
end

local function tipOf(e)
	return function()
		local f = R.Facts(e)
		local out = { e.name, ns.ProfessionLabel(e.slug) .. (f and num(f.skill) > 0 and " " .. (f.est and "~" or "") .. f.skill or "") }
		if R.Known(e) then out[#out + 1] = ns.T("La conosci già.", "You already know it.") end
		local v = f and f.v
		if v and num(v.profit) > 0 then out[#out + 1] = figure(e, true) end
		if v and v.cost then out[#out + 1] = string.format(ns.T("I materiali costano %s.", "The materials cost %s."), coins(v.cost))
		elseif f and f.mats then out[#out + 1] = string.format(ns.T("I materiali costano %s.", "The materials cost %s."), coins(f.mats)) end
		if v and v.sold then out[#out + 1] = string.format(ns.T("Se ne vendono circa %s al giorno in questa casa d'aste.", "About %s sell a day at this auction house."), (ns.Count(v.sold))) end
		return out
	end
end

-- (Worked out once a drawing: what is chosen is asked first.)
local shown

local function lines(view)
	local list, reading, busy
	if shown then list, reading, busy = shown[1], shown[2], shown[3] else list, reading, busy = current(view) end
	shown = nil
	local own, out = R.Own(), {}
	for _, e in ipairs(list) do
		local known, f = R.Known(e), R.Facts(e)
		local label = known and (ns.TICK .. " " .. e.name) or e.name
		local short = not known and f and own[e.slug] and num(f.skill) > own[e.slug]
		if short then label = dim(label .. "  " .. string.format(ns.T("da %d", "from %d"), f.skill)) end
		if U.query ~= "" then label = label .. "  " .. dim(ns.ProfessionLabel(e.slug)) end
		out[#out + 1] = { label, figure(e), false, tipOf(e), function() U.Choose(e.id) end, false, false, iconOf(e), key = e.id }
	end
	local title = U.query ~= "" and ns.T("In tutte le professioni", "In every profession") or ns.ProfessionLabel(slug)
	if reading then title = title .. dim(" · " .. ns.T("leggo le ricette…", "reading the recipes…"))
	elseif busy then title = title .. dim(" · " .. ns.T("faccio i conti…", "working it out…")) end
	return out, title
end

local function empty(view)
	if U.query ~= "" then return ns.T("Nessuna ricetta con questo nome.", "No recipe with this name.") end
	if #(R.List(slug)) > 0 then
		return view == "known" and ns.T("Non ne conosci ancora nessuna.", "You know none yet.") or ns.T("Le conosci tutte.", "You know them all.")
	end
	if select(2, R.List(slug)) then return ns.T("Leggo le ricette dal gioco: un momento.", "Reading the recipes from the game: one moment.") end
	return ns.T("Il gioco non le dice finché la professione è chiusa: aprila una volta.", "The game does not tell them while the profession is closed: open it once.")
end

-- ----------------------------------------------------------- what is chosen

-- What a unit costs to make, the price its gain counts and the gain:
-- halfway to the usual price when today's is higher (Guard.lua G.Shown), and
-- it says so; a merchant's, or what disenchanting brings, when that is where
-- the gain comes from (at that price too).
local function sells(v)
	local y = math.max(1, num(v.yield))
	local cost, each, got = coins(num(v.cost) / y), v.profit / y, coins(num(v.revenue) / y)
	local counted, outlet = v.counted, v.outlet
	if counted then outlet = v.revenue == v.merchant and "merchant" or v.revenue == v.disenchant and "disenchant" or outlet end
	if outlet == "merchant" then
		return string.format(ns.T("La crei con %s e un mercante la paga %s: %s l'una.", "You make it for %s and a merchant pays %s: %s each."), cost, got, signed(each))
	elseif outlet == "disenchant" then
		return string.format(ns.T("La crei con %s e a disincantarla ne ricavi %s: %s l'una.", "You make it for %s and disenchanting it brings %s: %s each."), cost, got, signed(each))
	elseif each <= 0 then
		return string.format(ns.T("La crei con %s e si vende a %s: ci perdi %s l'una.", "You make it for %s and it sells at %s: you lose %s each."), cost, coins(num(v.ask)), coins(-each))
	end
	return string.format(counted and ns.T("La crei con %s e la venderai a circa %s, tra il prezzo di oggi e il solito: %s l'una.", "You make it for %s and will sell it at about %s, between today's price and the usual one: %s each.")
		or ns.T("La crei con %s e la vendi a %s: %s l'una.", "You make it for %s and sell it at %s: %s each."), cost, coins(num(counted or v.ask)), signed(each))
end

-- What one costs and earns.
local function worth(e, f)
	local v = f.v
	if not e.out then
		return f.mats and string.format(ns.T("Non crea un oggetto da vendere. I materiali costano %s.", "It makes no item to sell. The materials cost %s."), coins(f.mats)) or ns.T("Manca un prezzo: scansiona la casa d'aste.", "A price is missing: scan the auction house.")
	end
	if ns.CraftQueue.IsTool and ns.CraftQueue.IsTool(e.out) then return ns.T("È un attrezzo del mestiere: si crea una volta e si tiene.", "It is a tool of the trade: made once and kept.") end
	if ns.Bound and ns.Bound(e.out) then
		return ns.T("Si lega a chi la crea: non si vende.", "It binds to whoever makes it: it cannot be sold.") .. (f.mats and " " .. string.format(ns.T("I materiali costano %s.", "The materials cost %s."), coins(f.mats)) or "")
	end
	if not (v and v.profit) then
		local lacks = v and v.missing and v.missing[1]
		return lacks and string.format(ns.T("Manca il prezzo di: %s. Scansiona la casa d'aste.", "No price for: %s. Scan the auction house."), table.concat(v.missing, ", ")) or ns.T("Manca un prezzo: scansiona la casa d'aste.", "A price is missing: scan the auction house.")
	end
	if v.outlet == "none" then return string.format(ns.T("La crei con %s, ma qui nessuno la compra.", "You make it for %s, but nobody buys it here."), coins(num(v.cost) / math.max(1, num(v.yield)))) end
	return sells(v)
end

-- How much of it sells, and the part of one seller.
local function sales(e, f)
	local v = f.v
	local paid = v and v.profit and v.outlet == "auction"
	if paid and v.onlyToday and v.usual then return ns.Guard.OnlyToday(v.usual) end
	if paid and f.doubt and v.profit > 0 then return ns.Native.Capital(ns.Home.DoubtText(f.usually)) .. "." end
	if f.slow then
		local _, running = ns.Home.Cooldown(e.id)
		if running then return ns.T("Ha un tempo di ricarica, adesso in corso.", "It has a cooldown, running now.") end
		local _, _, first = R.Crafts(e)
		if first then return string.format(ns.T("Condivide il tempo di ricarica con %s: prima quella.", "It shares its cooldown with %s: that one comes first."), nameOf(first)) end
		return ns.T("Ha un tempo di ricarica: se ne fa una alla volta.", "It has a cooldown: one is made at a time.")
	end
	if not paid then return "" end
	if not v.sold then return ns.T("Le vendite non si conoscono ancora.", "Its sales are not known yet.") end
	if f.day and f.day >= 1 then return string.format(ns.T("Se ne vendono circa %s al giorno: la tua parte rende circa %s.", "About %s sell a day: your share earns about %s."), (ns.Count(v.sold)), coins(f.day)) end
	return string.format(ns.T("Se ne vendono circa %s al giorno in questa casa d'aste.", "About %s sell a day at this auction house."), (ns.Count(v.sold)))
end

local SAY = {
	known = function() return ns.T("La conosci già.", "You already know it.") end,
	trainer = function(w) return w.price and string.format(ns.T("La insegna un istruttore per %s.", "A trainer teaches it for %s."), coins(w.price)) or ns.T("La insegna un istruttore.", "A trainer teaches it.") end,
	held = function() return ns.T("Hai già l'oggetto che la insegna: usalo.", "You already have the item that teaches it: use it.") end,
	merchant = function(w) return string.format(ns.T("La vende %s a %s.", "Sold by %s for %s."), w.text, coins(w.price)) end,
	auction = function(w) return string.format(ns.T("È in vendita all'asta a %s.", "On sale at the auction house for %s."), coins(w.price)) end,
	usual = function(w) return string.format(ns.T("All'asta di solito costa %s: una scansione dice se c'è adesso.", "At the auction house it usually costs %s: a scan tells if one is there now."), coins(w.price)) end,
	favor = function(w) return string.format(ns.T("Si compra con %d Favore: %s.", "Bought with %d Favor: %s."), w.favor, w.text) end,
	drop = function(w) return string.format(w.quest and ns.T("Si trova, durante la sua missione, da: %s.", "Found, on its quest, from: %s.") or ns.T("Si trova da: %s.", "Found from: %s."), w.text) end,
	said = function(w) return w.text .. (w.text:find("%.$") and "" or ".") end,
}

-- Where it is learned, the skill it asks when the character lacks it, and
-- in how many crafts what it costs comes back.
local function learned(e, f, ways)
	local w = ways[1]
	if w and w.how == "known" then
		local n = R.Ready(e)
		return SAY.known() .. (n > 0 and " " .. string.format(ns.T("Con quello che hai ne fai %d.", "With what you have you make %d."), n) or "")
	end
	local out
	if w then out = SAY[w.how](w)
	elseif ways.waiting then out = ns.T("Cerco dove si impara…", "Looking for where it is learned…")
	-- (Its product sells every day: it is in the game.)
	elseif f.v and num(f.v.sold) >= 1 then out = ns.T("Dove si impara non lo so ancora, ma qualcuno la crea già: il prodotto si vende.", "Where it is learned is not known yet, but somebody already makes it: it sells.")
	else out = ns.T("Dove si impara non lo so ancora: forse nel gioco non c'è ancora.", "Where it is learned is not known yet: it may not be in the game yet.") end
	local own = R.Own()[e.slug]
	local skill = num(ways.skill)
	if skill > 0 and not own then
		out = out .. " " .. string.format(ns.T("Chiede %s %s.", "It asks for %s %s."), ns.ProfessionLabel(e.slug), (ways.est and "~" or "") .. skill)
	elseif skill > num(own) then
		out = out .. " " .. string.format(ns.T("Chiede abilità %s, tu hai %d.", "It asks for skill %s, you have %d."), (ways.est and "~" or "") .. skill, num(own))
	elseif w and w.price and f.v and num(f.v.profit) > 0 and f.v.outlet == "auction" and f.sure then
		local crafts = ns.RecipeItems.Payback(w.price, f.v.profit, f.v.sold, f.slow)
		if crafts then out = out .. " " .. string.format(crafts == 1 and ns.T("Si ripaga in %d creazione.", "It pays for itself in %d craft.") or ns.T("Si ripaga in %d creazioni.", "It pays for itself in %d crafts."), crafts) end
	end
	return out
end

local CLICK = { "Clic con la casa d'aste aperta: lo cerca lì. Altrimenti apre la sua scheda nel Mercato.", "Click with the auction house open: it searches it there. Else it opens its page in the Market tab." }

-- What it takes, then what else there is to know, a line each.
local function rows(e, f, ways)
	local out = {}
	local held = ns.Sets and ns.Sets.Holdings and ns.Sets.Holdings() or function() return 0 end
	local by = {}
	for _, x in ipairs(f.v and f.v.reagents or {}) do by[x.i] = x end
	for _, x in ipairs(e.r) do
		local id, n = x[1], num(x[2])
		local have, r = num(held(id)), by[id]
		local unit = r and r.unit
		if not unit then
			local low = ns.GetPrice(id)
			unit = r and nil or tonumber(low)
		end
		local tip = { string.format("%d× %s", n, name(id)), r and r.vendor and ns.T("Si compra dal mercante.", "Bought from a merchant.") or ns.T(CLICK[1], CLICK[2]) }
		local convert = r and r.convert and ns.Disenchant and ns.Disenchant.HereText(r.convert, id)
		if convert then table.insert(tip, 2, convert .. ".") end
		local costs = unit and unit * n
		if convert and num(r.held) == 0 then costs = r.convert.worth end
		-- One the character makes for less than it costs: what it takes, under.
		local m = r and r.make and r.make.units > 0 and r.make or nil
		if m then table.insert(tip, 2, ns.T("Lo crei tu: ti costa meno che comprarlo.", "You make it yourself: it costs you less than buying it.")) end
		out[#out + 1] = { B.Need(have, n, name(id)), costs and coins(costs) or dim("?"), id, tip, toItem(id) }
		for _, g in ipairs(m and m.r or {}) do
			local units = m.crafts * g.per
			out[#out + 1] = { "   " .. B.Need(num(held(g.i)), units, name(g.i)), g.unit and dim(coins(g.unit * units)) or dim("?"), g.i,
				{ string.format("%d× %s", units, name(g.i)), string.format(ns.T("Per creare %d %s.", "To craft %d %s."), m.units, name(id)),
					g.vendor and ns.T("Si compra dal mercante.", "Bought from a merchant.") or ns.T(CLICK[1], CLICK[2]) }, toItem(g.i) }
		end
	end
	local cost = f.v and f.v.cost or f.mats
	if cost and #e.r > 1 then
		out[#out + 1] = { ns.T("In tutto", "In all"), coins(cost), false, { ns.T("In tutto", "In all"), ns.T("I materiali che hai contano quanto ne ricaveresti a venderli.", "The materials you have count as what selling them would bring.") }, false }
	end
	if R.Known(e) then
		if f.v and num(f.v.profit) > 0 then
			local n, worthIt, first = R.Crafts(e)
			out[#out + 1] = { ns.T("Da farne oggi", "To make today"), worthIt and tostring(n) or dim("0"), false,
				{ ns.T("Da farne oggi", "To make today"), worthIt and ns.T("Quante se ne vendono in fretta, contando quelle che hai già pronte o in vendita.", "How many sell soon, counting those you already have ready or on sale.")
					or not f.sure and ns.T("Aspetta che il prezzo sia confermato: oggi potrebbe non pagarlo nessuno.", "Wait for the price to be confirmed: today nobody may pay it.")
					or first and string.format(ns.T("Condivide il tempo di ricarica con %s: prima quella.", "It shares its cooldown with %s: that one comes first."), nameOf(first))
					or ns.T("Ne hai già abbastanza pronte o in vendita, o è in ricarica.", "You already have enough ready or on sale, or it is on cooldown.") }, function() T.ShowTab("production") end }
		end
	else
		for k, w in ipairs(ways) do
			if k <= 5 then
				local right = w.price and coins(w.price) or w.favor and string.format(ns.T("%d Favore", "%d Favor"), w.favor) or ""
				local left = w.how == "trainer" and ns.T("Da un istruttore", "From a trainer") or (w.how == "auction" or w.how == "usual") and ns.T("Ricetta all'asta", "Recipe at auction") or w.how == "held" and ns.T("Ricetta che hai già", "Recipe you already have")
					or w.how == "said" and w.text or string.format(w.how == "drop" and ns.T("Ricetta da: %s", "Recipe from: %s") or ns.T("Ricetta: %s", "Recipe: %s"), w.text or "?")
				local tip = { w.item and name(w.item) or left, SAY[w.how](w) }
				local click = w.item and toItem(w.item) or false
				if w.place then
					tip[#tip + 1] = ns.T("Clic: apre la mappa sul posto, col segnalino.", "Click: opens the map on the place, with a pin.")
					click = function() ns.Places.Show(w.place) end
				end
				out[#out + 1] = { left, right, w.item or false, tip, click }
			end
		end
	end
	if e.out and ns.ArtisansUI and not R.Known(e) and not (ns.Bound and ns.Bound(e.out)) then
		out[#out + 1] = { ns.T("Oppure falla creare: chi la sa fare", "Or have it made: who can make it"), "", false,
			{ e.name, ns.T("Clic: gli artigiani che la sanno creare e la richiesta pronta.", "Click: the crafters who can make it, and the request ready.") }, function() ns.ArtisansUI.Open(e.out) end }
	end
	local q = e.out and ns.QuestGoods and ns.QuestGoods.Of(e.out)
	if q then
		out[#out + 1] = { string.format(ns.T("Missione: %s", "Quest: %s"), ns.QuestGoods.Title(q.main, true)), string.format("%d×", q.units), false, { e.name, ns.QuestGoods.Line(e.out).text .. "." },
			function()
				if not ns.QuestsUI then return end
				ns.QuestsUI.pick.goods = e.out
				ns.QuestsUI.Open("goods")
			end }
	end
	return out
end

-- The two buttons: its materials on the list, and the step that follows.
local function buttons(e, ways)
	local out = {}
	local on = R.OnList(e)
	local n = R.Crafts(e)
	if on or R.Lacks(e, n) then
		local text = on and ns.T("Togli dalla lista", "Take off the list") or ns.T("Metti nella lista", "Put on the list")
		out[1] = { text = text, tip = { text, string.format(n == 1 and ns.T("I materiali di %d creazione vanno nella lista della spesa della casa d'aste. Compri tu, coi pulsanti del gioco. Di nuovo, li toglie.", "The materials of %d craft go on the auction house's shopping list. You buy them, with the game's buttons. Again, they are taken off.")
				or ns.T("I materiali di %d creazioni vanno nella lista della spesa della casa d'aste. Compri tu, coi pulsanti del gioco. Di nuovo, li toglie.", "The materials of %d crafts go on the auction house's shopping list. You buy them, with the game's buttons. Again, they are taken off."), n) },
			click = function()
				if R.Want(e) == "full" then ns.Flash(string.format(ns.T("La lista della spesa ha già %d ricette: compra quelle, o togline una.", "The shopping list has %d recipes already: buy those, or take one off."), ns.NativeCraft.LIST_MAX)) end
			end }
	end
	if R.Known(e) then
		local H, label = ns.Home, ns.ProfessionLabel(e.slug)
		if H and H.Crafting and H.Crafting(label) then
			local text = ns.T("Scegli la ricetta", "Pick the recipe")
			out[#out + 1] = { text = text, tip = { text, ns.T("La sceglie nella finestra della professione, che è aperta.", "Picks it in the profession's window, which is open.") }, click = function() ns.NativeCraft.Pick(e.id) end }
		else
			local text = ns.T("Le tue professioni", "Your professions")
			out[#out + 1] = { text = text, tip = { text, ns.T("Da lì apri la professione con un clic.", "From there one click opens the profession.") }, click = function() T.ShowTab("professions") end }
		end
		return out
	end
	for _, w in ipairs(ways) do
		if w.place and num(w.place.map) > 0 then
			local text = ns.T("Mostra sulla mappa", "Show on the map")
			out[#out + 1] = { text = text, tip = { text, ns.Places.Describe(w.place) }, click = function() ns.Places.Show(w.place) end }
			return out
		elseif w.how == "auction" or w.how == "usual" then
			local text = ns.T("Vedi la ricetta", "See the recipe")
			out[#out + 1] = { text = text, tip = { name(w.item), ns.T(CLICK[1], CLICK[2]) }, click = toItem(w.item) }
			return out
		end
	end
	return out
end

local function detail(view, id)
	slug = slug or R.First()
	-- (Who teaches and who sells: asked for once.)
	if ns.Home and ns.Home.WantWorld then ns.Home.WantWorld() end
	R.Gather(U.Refresh)
	local list, reading, busy = current(view)
	shown = { list, reading, busy }
	local e = list[1]
	for _, x in ipairs(list) do if x.id == id then e = x end end
	if not e then return nil end
	local f, ways = R.Now(e), R.Ways(e)
	local waiting = ways.waiting
	local yields = e.yield > 1 and string.format(ns.T("Cosa serve · ne escono %s", "What it takes · it makes %s"), (ns.Count(e.yield))) or ns.T("Cosa serve", "What it takes")
	U.waiting = waiting
	return { id = e.id, name = e.name, icon = iconOf(e), first = worth(e, f), second = sales(e, f), third = learned(e, f, ways),
		buttons = buttons(e, ways), title = yields, rows = rows(e, f, ways) }
end

-- ----------------------------------------------------------- the top cards

local function choose(view, e)
	return function()
		if U.query ~= "" then U.Search("") end
		U.mode, U.pick[view] = view, e.id
		U.Again()
	end
end

-- The best to make, the best to learn (one the character's skill allows,
-- that somebody says how to learn) and what the bags already make at a
-- profit, of the profession shown.
local function best()
	local own, never = R.Own()[slug], ns.Never
	local make, learn, ready, first = nil, nil, 0, nil
	for _, e in ipairs(R.Sorted((R.List(slug)), "gain")) do
		local rank = R.Rank(e)
		local f = R.Facts(e)
		if rank <= 1 and f and not (never and never.InRecipe and never.InRecipe(e)) then
			if R.Known(e) then
				-- (Of those that share a cooldown, the one to make alone.)
				local turn = ns.Home.Turn(e.id)
				if rank == 0 and turn then make = make or e end
				if turn and R.Ready(e) > 0 then ready, first = ready + 1, first or e end
			elseif rank == 0 and not learn and own and num(f.skill) <= own and R.Ways(e)[1] then
				learn = e
			end
		end
	end
	return make, learn, ready, first
end

local function gain(e)
	local f = R.Facts(e)
	return f.day and f.day >= 1 and signed(f.day) or signed(f.v.profit)
end

local function cards()
	slug = slug or R.First()
	local own = R.Own()[slug]
	local known, all = R.Count(slug)
	local make, learn, ready, first = best()
	local out = {}
	out[1] = { glyph = "list", label = ns.ProfessionLabel(slug), figure = known and all > 0 and string.format("%d / %d", known, all) or "?",
		sub = own and string.format(ns.T("abilità %d", "skill %d"), own) or ns.T("non è una tua professione", "not a profession of yours"),
		tip = function() return { ns.ProfessionLabel(slug), ns.T("Le ricette che conosci e quante ce ne sono in tutto nei dati del gioco.", "The recipes you know and how many there are in all in the game's data.") } end,
		click = function() U.View("all") end }
	out[2] = { glyph = "coin", label = ns.T("Rende di più", "Earns the most"), figure = make and gain(make) or "?", sub = make and make.name or "",
		tip = function() return { ns.T("Rende di più", "Earns the most"), ns.T("Tra quelle che conosci, quella che oggi rende di più in un giorno, vendendo la tua parte.", "Of those you know, the one that earns the most in a day now, selling your share.") } end,
		click = function() if make then choose("known", make)() end end }
	out[3] = { glyph = "goal", label = ns.T("Da imparare", "To learn"), figure = learn and gain(learn) or "?", sub = learn and learn.name or "",
		tip = function() return { ns.T("Da imparare", "To learn"), ns.T("Tra quelle che non conosci e puoi imparare adesso, quella che renderebbe di più in un giorno.", "Of those you do not know and can learn now, the one that would earn the most in a day.") } end,
		click = function() if learn then choose("learn", learn)() end end }
	out[4] = { glyph = "hammer", label = ns.T("Pronte da creare", "Ready to craft"), figure = tostring(ready), sub = first and first.name or "",
		tip = function() return { ns.T("Pronte da creare", "Ready to craft"), ns.T("Quelle che rendono e di cui hai già tutti i materiali nelle borse.", "Those that pay and whose materials you already have in the bags.") } end,
		click = function() if first then choose("known", first)() end end }
	return out
end

-- --------------------------------------------------------------- the view

U = B.New({
	id = "recipes", views = { "all", "known", "learn", },
	keep = function(was)
		if was then slug, order = was.slug, was.order end
		return { slug = slug, order = order }
	end,
	name = function(v) return v == "all" and ns.T("Tutte", "All") or v == "known" and ns.T("Le sai", "Known") or ns.T("Da imparare", "To learn") end,
	cards = cards, bars = bars, beside = beside, list = lines, detail = detail, empty = empty,
	search = function() return ns.T("Ricetta o materiale", "Recipe or material") end,
	events = { "NEW_RECIPE_LEARNED", "SKILL_LINES_CHANGED" },
	sizes = { list = 24, right = 118 }, head = 140,
})
ns.RecipesUI = U
U.Sells = sells

-- The page on a profession (its name in any of the game's languages, or its
-- key), or on a text searched in all of them; none: without a search.
function U.Show(text)
	text = ns.Plain(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
	local s = ns.ProfessionSlug(text)
	for _, x in ipairs(R.SLUGS) do if x == text:lower() then s = x end end
	if s then
		slug, U.pick = s, {}
		if U.query ~= "" then U.Search("") end
	else
		U.Search(text)
	end
	return U.Open()
end

B.Register(U, "recipes", { "Tutte le ricette", "All recipes" }, "production")
