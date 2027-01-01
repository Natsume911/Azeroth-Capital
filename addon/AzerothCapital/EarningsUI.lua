-- Azeroth Capital — the terminal's My gold view («Il mio oro», in the Trade
-- tab; the figures are Earnings.lua's). Over it all the gold of the
-- player's characters, today, the last seven days and what is still to
-- come; on the left where the gold comes from and goes, the days, the goods
-- sold or the characters; on the right the one chosen, line by line. The
-- goods that still pay go back on the shopping list with one click. Nothing
-- is bought, crafted or posted from here: the player does.

local _, ns = ...
local T = ns.Terminal
local E = ns.Earnings
local X = ns.Export
local B = ns.Browse
-- (A file that waits for the game to be started again.)
if not (T and E and X and B) then return end
local U
local dim, coins = B.Dim, B.Coins

local function W() return T.W end
local function num(v) return tonumber(v) or 0 end
local function green(v) return W().GREEN .. "+" .. coins(v) .. "|r" end
local function red(v) return W().RED .. "-" .. coins(v) .. "|r" end
local function signed(v) return v < 0 and red(-v) or v > 0 and green(v) or coins(0) end
local function name(id) return ns.Items.Name(id) or string.format("#%d", id) end
local function dayName(at) return ns.Native.Capital(ns.Goal.PastDay(at)) end

-- ------------------------------------------------------------- the chips

local days, alone = 7, false
local PERIODS = { 1, 7, 30, }

local function periodText()
	return days == 1 and ns.T("oggi", "today") or string.format(ns.T("negli ultimi %d giorni", "in the last %d days"), days)
end

-- The characters counted: all whose gold can reach this one, or it alone.
local function counted()
	local list = {}
	for _, p in ipairs(E.Characters()) do if p.me or not alone then list[#list + 1] = p.c end end
	return list
end

local function againChip()
	local all, gain = E.Again(), 0
	for _, e in ipairs(all) do gain = gain + e.gain end
	if #all == 0 then return nil end
	local tip = { ns.T("Rifai quello che si vende", "Make again what sells"), ns.T("Mette nella lista della spesa le ricette di quello che hai venduto e che rende ancora, quante conviene farne adesso, e ti segue fino alla vendita.",
		"Puts on the shopping list the recipes of what you sold that still pays, as many as pay now, and follows you to the sale.") }
	for _, e in ipairs(all) do tip[#tip + 1] = string.format("%d× %s  +%s", e.n, e.name, coins(e.gain)) end
	return { key = "again", label = string.format(ns.T("Rifai tutto (%d) · +%s", "Make it all again (%d) · +%s"), #all, ns.Coined(B.Round(gain))), tip = tip, click = function() E.MakeAgain() U.Again() end }
end

local function bars(view)
	local out = {}
	if view == "goods" then
		local chip = againChip()
		if chip then out[1] = { chip, } end
		return out
	end
	if view == "chars" then return out end
	local row = {}
	for i, n in ipairs(PERIODS) do
		if n > 1 or view == "sources" then
			row[#row + 1] = { key = i, label = n == 1 and ns.T("Oggi", "Today") or string.format(ns.T("%d giorni", "%d days"), n), on = n == days or view == "days" and n == 7 and days == 1, click = function() days = n U.Again() end }
		end
	end
	out[1] = row
	if #E.Characters() > 1 then
		out[2] = {
			{ key = "all", label = ns.T("Tutti i personaggi", "All characters"), on = not alone, click = function() alone = false U.Again() end },
			{ key = "one", label = ns.T("Solo questo", "Only this one"), on = alone, click = function() alone = true U.Again() end },
		}
	end
	return out
end

-- ------------------------------------------------------------- the lists

-- What has no source: before the record, or changed with the addon off.
local function unknownLine(v)
	return { dim(ns.T("Senza origine", "No source known")), signed(v), false, { ns.T("Senza origine", "No source known"),
		ns.T("Oro cambiato prima che l'addon tenesse il conto, o con l'addon spento.", "Gold that changed before the addon kept count, or with the addon off.") } }
end

-- Gold sent from one of the player's characters to another: neither earned
-- nor spent.
local function movedLine(v)
	return { dim(ns.T("Spostato tra i tuoi personaggi", "Moved between your characters")), signed(v), false, { ns.T("Spostato tra i tuoi personaggi", "Moved between your characters"),
		ns.T("Spedito da un tuo personaggio a un altro: non conta come entrata né come uscita.", "Mailed from one of your characters to another: it counts neither as in nor as out.") } }
end

-- The sources of a sum, the most first: { src, out, copper }.
local function sourcesOf(sum)
	local out = {}
	for _, side in ipairs({ { E.IN, sum.into, false }, { E.OUT, sum.out, true }, }) do
		local from = #out
		for _, src in ipairs(side[1]) do if num(side[2][src]) > 0 then out[#out + 1] = { src = src, out = side[3], copper = side[2][src], k = #out } end end
		local part = {}
		for k = from + 1, #out do part[#part + 1] = out[k] end
		table.sort(part, function(a, b) if a.copper ~= b.copper then return a.copper > b.copper end return a.k < b.k end)
		for k, e in ipairs(part) do out[from + k] = e end
	end
	return out
end
local function keyOf(e) return (e.out and "o" or "i") .. e.src end

local function sourceLines()
	local sum, lines = E.Total(counted(), days), {}
	for _, e in ipairs(sourcesOf(sum)) do
		lines[#lines + 1] = { E.SourceName(e.src, e.out), (e.out and red or green)(e.copper), false, nil, function() U.Choose(keyOf(e)) end, key = keyOf(e) }
	end
	if sum.unknown ~= 0 then lines[#lines + 1] = unknownLine(sum.unknown) end
	if sum.moved ~= 0 then lines[#lines + 1] = movedLine(sum.moved) end
	if #lines == 0 then return lines, ns.T("Da dove viene il tuo oro", "Where your gold comes from") end
	return lines, string.format(ns.T("Entrate %s · uscite %s", "In %s · out %s"), ns.Coined(coins(sum.earned)), ns.Coined(coins(sum.spent)))
end

local function dayLines()
	local lines = {}
	for _, d in ipairs(E.Days(counted(), math.max(7, days))) do
		lines[#lines + 1] = { dayName(d.at), signed(d.net), false, nil, function() U.Choose(d.key) end, key = d.key }
	end
	return lines, ns.T("Entrate meno uscite, giorno per giorno", "In minus out, day by day")
end

local function soldLines()
	local lines = {}
	for _, r in ipairs((X.Sales(ns.Char()))) do
		local id = r.id or r.name
		local more = r.id and E.AgainOf(r.id)
		lines[#lines + 1] = { string.format("%d× %s", r.n, r.id and name(r.id) or ns.Plain(r.name or "?")), (r.profit and signed(r.profit) or dim(coins(r.gold))) .. (more and "  " .. W().GOLD_TEXT .. ns.T("rifallo", "again") .. "|r" or ""), false,
			nil, function() U.Choose(id) end, false, false, r.id and W().iconOf(r.id), key = id }
	end
	return lines, ns.T("Venduto in 30 giorni · guadagno", "Sold in 30 days · gain")
end

local function charLines()
	local lines = {}
	for _, p in ipairs(E.Characters()) do lines[#lines + 1] = { p.name, coins(p.gold), false, nil, function() U.Choose(p.key) end, key = p.key } end
	return lines, ns.T("Personaggi a cui puoi spedire oro", "Characters you can mail gold to")
end

-- ----------------------------------------------------------- what is chosen

-- The goods of the letters behind a source, the most copper first: sales by
-- when their gold was taken, purchases by when their letter came, none from
-- before the record; and what of `all`, the source's copper, they do not say
-- (a letter not seen yet, a bid still open).
local function letterRows(kind, all)
	local by, list, said = {}, {}, 0
	local from = select(2, E.DayBack(days - 1)) - 12 * 3600
	E.Settle()
	for _, c in ipairs(counted()) do
		for _, e in ipairs(type(c.invoices) == "table" and c.invoices or {}) do
			local at = type(e) == "table" and e.kind == kind and num(kind == "sale" and e.got or kind ~= "sale" and e.at) or 0
			if at >= math.max(from, num(c.purseSince), 1) and num(e.amount) > 0 then
				said = said + num(e.amount)
				local id = tonumber(e.itemId) or tostring(e.item)
				local r = by[id]
				if not r then
					r = { id = id, n = 0, gold = 0, item = e.item }
					by[id], list[#list + 1] = r, r
				end
				r.n, r.gold = r.n + num(e.n), r.gold + num(e.amount)
			end
		end
	end
	table.sort(list, function(a, b) if a.gold ~= b.gold then return a.gold > b.gold end return tostring(a.id) < tostring(b.id) end)
	local rows = {}
	for k, r in ipairs(list) do
		local item = type(r.id) == "number" and r.id
		rows[k] = { string.format("%d× %s", r.n, item and name(item) or ns.Plain(r.item or "?")), coins(r.gold), item or false }
	end
	if #rows > 0 and all > said then rows[#rows + 1] = { dim(ns.T("Altro", "Other")), coins(all - said) } end
	return rows
end

local function sourceView(_, pick)
	local list = counted()
	local sum = E.Total(list, days)
	local all, e = sourcesOf(sum), nil
	for _, s in ipairs(all) do if keyOf(s) == pick then e = s end end
	e = e or all[1]
	if not e then return nil end
	local side = e.out and sum.spent or sum.earned
	local v = { id = keyOf(e), name = E.SourceName(e.src, e.out), first = (e.out and red or green)(e.copper) .. " " .. periodText() .. ".",
		second = string.format(e.out and ns.T("%d%% di quello che hai speso.", "%d%% of what you spent.") or ns.T("%d%% di quello che hai guadagnato.", "%d%% of what you earned."), math.floor(e.copper * 100 / math.max(1, side) + 0.5)), buttons = {} }
	if e.src == "a" then
		v.title, v.rows = ns.T("Che cosa hai venduto", "What you sold"), letterRows("sale", e.copper)
		v.buttons[1] = { text = ns.T("Vedi il guadagno", "See the gain"), tip = { ns.T("Vedi il guadagno", "See the gain"), ns.T("Quanto ti è costato quello che hai venduto e quanto ci hai guadagnato.", "What the goods you sold cost you and what you gained.") }, click = function() U.View("goods") end }
	elseif e.src == "b" then
		v.title, v.rows = ns.T("Che cosa hai comprato", "What you bought"), letterRows("purchase", e.copper)
	end
	if e.src == "d" then
		v.third = ns.T("Il deposito torna con la vendita: qui resta quello delle aste scadute, annullate o ancora aperte.", "A deposit comes back with the sale: what stays here is that of auctions expired, cancelled or still open.")
	end
	if not (v.rows and #v.rows > 0) then
		v.title, v.rows = ns.T("Giorno per giorno", "Day by day"), {}
		for _, d in ipairs(E.Days(list, days)) do
			local copper, back = num((e.out and d.out or d.into)[e.src]), e.out and num(d.back[e.src]) or 0
			if copper > 0 then v.rows[#v.rows + 1] = { dayName(d.at), coins(copper) } end
			-- (More came back that day than went.)
			if back > 0 then v.rows[#v.rows + 1] = { dayName(d.at), green(back) } end
		end
	end
	return v
end

local function dayView(_, pick)
	local all = E.Days(counted(), math.max(7, days))
	local d = all[1]
	for _, x in ipairs(all) do if x.key == pick then d = x end end
	if not d then return nil end
	local v = { id = d.key, name = dayName(d.at), first = signed(d.net), second = string.format(ns.T("Entrate %s, uscite %s.", "In %s, out %s."), coins(d.earned), coins(d.spent)),
		title = ns.T("Da dove viene e dove va", "Where it comes from and goes"), rows = {} }
	for _, e in ipairs(sourcesOf(d)) do v.rows[#v.rows + 1] = { E.SourceName(e.src, e.out), (e.out and red or green)(e.copper) } end
	if d.unknown ~= 0 then v.rows[#v.rows + 1] = unknownLine(d.unknown) end
	if d.moved ~= 0 then v.rows[#v.rows + 1] = movedLine(d.moved) end
	return v
end

local HOW = {
	bought = function() return ns.T("Quello che hai pagato comprandolo.", "What you paid buying it.") end,
	made = function() return ns.T("Quello che hai pagato i materiali.", "What you paid for the materials.") end,
	today = function() return ns.T("Quanto costano oggi i materiali: non so quanto li hai pagati.", "What the materials cost today: what you paid is not known.") end,
}

local function soldView(_, pick)
	local all = X.Sales(ns.Char())
	local r = all[1]
	for _, x in ipairs(all) do if (x.id or x.name) == pick then r = x end end
	if not r then return nil end
	local v = { id = r.id or r.name, name = r.id and name(r.id) or ns.Plain(r.name or "?"), icon = r.id and W().iconOf(r.id), buttons = {}, title = ns.T("In 30 giorni", "In 30 days"), rows = {} }
	v.first = r.profit and string.format(r.profit >= 0 and ns.T("Ci hai guadagnato %s.", "You gained %s.") or ns.T("Ci hai perso %s.", "You lost %s."), r.profit < 0 and W().RED .. coins(-r.profit) .. "|r" or signed(r.profit)) or string.format(ns.T("Ti ha reso %s.", "It brought you %s."), coins(r.gold))
	v.rows[1] = { ns.T("Pezzi venduti", "Units sold"), tostring(r.n) }
	v.rows[2] = { ns.T("Incassato, dopo il taglio", "Taken in, after the cut"), coins(r.gold) }
	v.rows[3] = { ns.T("L'uno", "Each"), coins(r.gold / math.max(1, r.n)) }
	-- What the cost is, on the line itself too: the words above give way to
	-- the advice when there is one (small windows have room for one).
	local how = r.how and HOW[r.how] and HOW[r.how]()
	if r.each then v.rows[4] = { ns.T("Costato l'uno", "Cost each"), coins(r.each), false, how and { ns.T("Costato l'uno", "Cost each"), how } or false } end
	v.second = how or ns.T("Non so quanto ti è costato: raccolto, trovato o comprato altrove.", "What it cost you is not known: gathered, found or bought elsewhere.")
	if num(r.backUnits) > 0 then v.rows[#v.rows + 1] = { ns.T("Tornati invenduti", "Came back unsold"), tostring(r.backUnits) } end
	local e = r.id and E.AgainOf(r.id)
	if e then
		v.second = string.format(ns.T("Conviene rifarlo: %s, circa %s.", "It pays to make again: %s, about %s."), ns.Words(ns.T("%d creazioni", "%d crafts"), e.n), green(e.gain))
		v.buttons[1] = { text = ns.T("Rifallo", "Make it again"), tip = { ns.T("Rifallo", "Make it again"), ns.T("Va nella lista della spesa e ti seguo fino alla vendita.", "It goes on the shopping list and I follow you to the sale.") }, click = function() E.MakeAgain(e.spell) end }
	end
	if r.id then v.buttons[#v.buttons + 1] = { text = ns.T("Cercalo", "Search it"), tip = { v.name, ns.T("Con la casa d'aste aperta lo cerca lì; altrimenti apre la sua scheda nel Mercato.", "With the auction house open it searches it there; else it opens its page in the Market tab.") }, click = B.ToItem(r.id) } end
	return v
end

local function charView(_, pick)
	local all = E.Characters()
	local p = all[1]
	for _, x in ipairs(all) do if x.key == pick then p = x end end
	if not p then return nil end
	local week, month = E.Total({ p.c, }, 7), E.Total({ p.c, }, 30)
	local coming, n = E.Coming(p.c)
	local v = { id = p.key, name = p.name, first = coins(p.gold), second = p.me and ns.T("Il personaggio con cui stai giocando.", "The character you are playing.") or p.seen and ns.News and string.format(ns.T("Visto %s fa.", "Seen %s ago."), ns.News.Age(p.seen)) or "", title = ns.T("In breve", "In short"), rows = {} }
	v.rows[1] = { ns.T("In vendita e alla cassetta", "On sale and at the mailbox"), coins(coming) }
	v.rows[2] = { ns.T("Aste aperte", "Open auctions"), tostring(n) }
	v.rows[3] = { ns.T("Ultimi 7 giorni", "Last 7 days"), signed(week.net) }
	v.rows[4] = { ns.T("Ultimi 30 giorni", "Last 30 days"), signed(month.net) }
	return v
end

-- --------------------------------------------------------------- the cards

local function inOut(sum) return sum.earned + sum.spent > 0 and string.format("+%s · -%s", B.Round(sum.earned), B.Round(sum.spent)) or "" end

local function cards()
	local chars, far = E.Characters()
	local gold, coming, n = 0, 0, 0
	local list = {}
	for k, p in ipairs(chars) do
		list[k] = p.c
		gold = gold + p.gold
		local c, a = E.Coming(p.c)
		coming, n = coming + c, n + a
	end
	local today, week = E.Total(list, 1), E.Total(list, 7)
	local function figure(sum) return (sum.net < 0 and "-" or sum.net > 0 and "+" or "") .. B.Round(math.abs(sum.net)) end
	local function sumTip(title, sum)
		return function()
			local tip = { title, string.format(ns.T("Entrate %s, uscite %s.", "In %s, out %s."), coins(sum.earned), coins(sum.spent)) }
			if #chars > 1 then tip[#tip + 1] = ns.T("Di tutti i personaggi: l'oro che ti spedisci da uno all'altro non conta.", "Of all your characters: gold you mail from one to another does not count.") end
			return tip
		end
	end
	return {
		{ glyph = "coin", label = ns.T("Tutto il tuo oro", "All your gold"), figure = B.Round(gold), sub = #chars > 1 and string.format(ns.T("%d personaggi", "%d characters"), #chars) or "",
			tip = function()
				local tip = { ns.T("Tutto il tuo oro", "All your gold") }
				for k = 1, math.min(10, #chars) do tip[#tip + 1] = chars[k].name .. "  " .. coins(chars[k].gold) end
				if far then tip[#tip + 1] = ns.T("Non conta i personaggi dell'altra fazione o di un altro reame.", "Characters of the other faction or of another realm are not counted.") end
				return tip
			end, click = function() U.View("chars") end },
		{ glyph = today.net < 0 and "fall" or "rise", label = ns.T("Oggi", "Today"), figure = figure(today), sub = inOut(today), tip = sumTip(ns.T("Oggi", "Today"), today), click = function() days = 1 U.View("sources") U.Again() end },
		{ glyph = "chart", label = ns.T("Ultimi 7 giorni", "Last 7 days"), figure = figure(week), sub = inOut(week), tip = sumTip(ns.T("Ultimi 7 giorni", "Last 7 days"), week), click = function() days = 7 U.View("days") U.Again() end },
		{ glyph = "tag", label = ns.T("Ancora da incassare", "Still to take in"), figure = B.Round(coming), sub = n == 1 and ns.T("1 asta", "1 auction") or string.format(ns.T("%d aste", "%d auctions"), n),
			tip = function() return { ns.T("Ancora da incassare", "Still to take in"), ns.T("Quanto rendono le aste aperte se si vendono tutte, dopo il taglio, e l'oro già alla cassetta.", "What the open auctions bring if they all sell, after the cut, and the gold already at the mailbox.") } end, click = function() T.Select("sell") end },
	}
end

-- --------------------------------------------------------------- the view

local LISTS = { sources = sourceLines, days = dayLines, goods = soldLines, chars = charLines }
local VIEWS = { sources = sourceView, days = dayView, goods = soldView, chars = charView }

U = B.New({
	id = "gold", views = { "sources", "days", "goods", "chars", },
	keep = function(was)
		if was then days, alone = was[1], was[2] end
		return { days, alone }
	end,
	name = function(v)
		if v == "sources" then return ns.T("Da dove", "Sources") end
		if v == "days" then return ns.T("Giorni", "Days") end
		if v == "goods" then return ns.T("Venduto", "Sold") end
		return ns.T("Personaggi", "Characters")
	end,
	cards = cards, bars = bars,
	list = function(mode) return LISTS[mode]() end, detail = function(mode, id) return VIEWS[mode](mode, id) end,
	empty = function(mode)
		if mode == "goods" then return ns.T("Nessuna vendita in 30 giorni: si contano le lettere delle aste, quando apri la cassetta.", "No sale in 30 days: the auction letters are counted when you open the mailbox.") end
		return ns.T("Il conto comincia adesso: gioca, vendi, e qui trovi ogni entrata e ogni uscita.", "The count starts now: play, sell, and every gain and expense shows here.")
	end,
	events = { "PLAYER_MONEY", "MAIL_INBOX_UPDATE", },
	sizes = { right = 120 },
})
ns.EarningsUI = U
B.Register(U, "gold", { "Il mio oro", "My gold" }, "vendor")
