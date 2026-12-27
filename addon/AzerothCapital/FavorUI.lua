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
local U = {}
ns.FavorUI = U

-- Where the parts sit, each on a card (`pad` in): the cards at the top,
-- the left column with its three buttons, the right one with what is
-- chosen (`head` high) over its rows.
local P = { x = 16, w = 330, rx = 384, pad = 12, top = 66, chip = 22, right = 104, rows = 24, parts = 20, partsRight = 150, head = 126, gap = 8 }
U.P = P

U.VIEWS = { "crates", "writs", "goods" }
U.mode = "crates"
U.pick = {}                       -- what is chosen in each view
U.at = { list = 0, parts = 0 }    -- how far each list is scrolled

local function W() return T.W end
local function coins(v) return ns.Coins(math.floor(v + 0.5)) end
-- A sum of many things: from ten gold on, the gold alone.
local function round(v) return coins(v >= 100000 and math.floor(v / 10000 + 0.5) * 10000 or v) end

local function tipLines(owner, lines)
	if not (GameTooltip and lines and lines[1]) then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	for i, line in ipairs(lines) do
		if i == 1 then GameTooltip:AddLine(tostring(line), 0.85, 0.72, 0.4) else GameTooltip:AddLine(tostring(line), 1, 1, 1, true) end
	end
	GameTooltip:Show()
end
local function hideTip() if GameTooltip then GameTooltip:Hide() end end

local function open() return T.frame ~= nil and T.frame:IsShown() and T.tab == "favor" and not T.IsMini() end

function U.Refresh() if open() then T.Refresh() end end

function U.Choose(id)
	U.pick[U.mode] = id
	U.at.parts, U.good = 0, nil
	U.Refresh()
end

function U.View(mode)
	if mode == U.mode then return end
	U.mode, U.at.list, U.at.parts = mode, 0, 0
	U.Refresh()
end

-- The view on one of its three lists; false when the window cannot open.
function U.Open(mode)
	for _, v in ipairs(U.VIEWS) do if v == mode then U.mode, U.at.list, U.at.parts = v, 0, 0 end end
	return T.ShowTab("favor")
end

-- To the item at the open auction house, else its page.
local function toItem(id)
	return function() if not (ns.Items and ns.Items.ToAuction and ns.Items.ToAuction(id, F.Name(id))) then T.ShowItem(id) end end
end

-- ------------------------------------------------------------- the lists

local function dim(s) return W().GREY .. s .. "|r" end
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
local function need(g, name)
	local have = g.have > 0 and g.have < g.n and dim("  " .. string.format(ns.T("ne hai %d", "you have %d"), g.have)) or ""
	return string.format("%s%d× %s%s", g.have >= g.n and (ns.TICK .. " ") or "", g.n, name, have)
end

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
		local convert = b.convert and ns.Leveling and ns.Sets and ns.Sets.ConvertText and ns.Sets.ConvertText({ cv = b.convert })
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
	if not x.done and not v.place then v.note = ns.T("Quando la accetti, il gioco segna sulla mappa dove va.", "Where it goes: the game marks it on the map once you accept the writ.") end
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
		if g.day and not g.known and (P.rw or 400) >= 360 then left = left .. "  " .. w.GREEN .. ns.Coined("+" .. coins(g.day)) .. "|r" .. dim(ns.T(" al giorno", " a day")) end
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

-- ----------------------------------------------------------- the top cards

function U.Cards()
	local favor, rep = F.Held()
	local camp = F.Camp()
	local sealed = F.Sealed()
	local sum = F.WritSum()
	local cards = {}
	cards[1] = { glyph = "shield", label = rep and rep.name or ns.T("Reputazione", "Standing"), figure = rep and F.Standing(rep.reaction) or "?",
		sub = rep and rep.max > 0 and string.format("%d / %d", rep.value, rep.max) or "",
		tip = function() return { rep and rep.name or ns.T("Reputazione", "Standing"),
			ns.T("Sale con le commesse. Più è alta, più ricette puoi comprare col Favore.", "It rises with the writs. The higher it is, the more recipes you can buy with Favor.") } end }
	cards[2] = { glyph = "coin", label = ns.T("Favore del Mercante", "Merchant's Favor"), figure = favor and tostring(favor) or "?",
		sub = sealed.count > 0 and string.format(ns.T("%s%d nelle casse piene", "%s%d in the filled crates"), sealed.sure and "+" or "+~", sealed.favor) or "",
		tip = function() return { ns.T("Favore del Mercante", "Merchant's Favor"),
			ns.T("Lo danno le casse riempite e consegnate. Ci compri ricette, insegne e una cavalcatura.", "Filled crates, handed in, give it. It buys recipes, a tabard and a mount.") } end,
		click = function() U.View("goods") end }
	cards[3] = { glyph = "tag", label = ns.T("Commesse convenienti", "Writs worth doing"), figure = tostring(sum.n),
		sub = sum.n > 0 and string.format(ns.T("%s · fino a %s", "%s · up to %s"), round(sum.cost), round(sum.most)) or "",
		tip = function() return { ns.T("Commesse convenienti", "Writs worth doing"),
			string.format(ns.T("Costano meno di metà del massimo che possono pagare: %s in tutto, per %d reputazione e fino a %s.", "They cost less than half of the most they can pay: %s in all, for %d reputation and up to %s."), coins(sum.cost), sum.rep, coins(sum.most)) } end,
		click = function() U.View("writs") end }
	cards[4] = { glyph = "pin", label = ns.T("Consegna delle casse", "Where crates go"), figure = camp and camp.n or "?", sub = camp and camp.z or "",
		tip = function() return { camp and ns.Places.Describe(camp) or "?", ns.T("Clic: apre la mappa sul posto, col segnalino.", "Click: opens the map on the place, with a pin.") } end,
		click = function() if camp then ns.Places.Show(camp) end end }
	return cards
end

-- --------------------------------------------------------------- the view

local function button(p, width, click, tip)
	local b = ns.Theme.Button(CreateFrame("Button", nil, p, "UIPanelButtonTemplate"))
	b:SetSize(width, 22)
	b:SetScript("OnClick", function() ns.Safe(click) end)
	b:SetScript("OnEnter", function(self) ns.Safe(function() tipLines(self, tip()) end) end)
	b:SetScript("OnLeave", hideTip)
	return b
end

local function wheel(col, key)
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

function U.ViewName(v)
	return v == "crates" and ns.T("Casse", "Crates") or v == "writs" and ns.T("Commesse", "Writs") or ns.T("Ricompense", "Rewards")
end

function U.Build(p)
	local w = W()
	p.cards = {}
	for i = 1, 4 do p.cards[i] = w.statCard(p) end
	p.left = ns.Theme.Panel(p)
	p.chips = {}
	for i, v in ipairs(U.VIEWS) do
		local b = ns.Theme.Chip(CreateFrame("Button", nil, p, BackdropTemplateMixin and "BackdropTemplate" or nil))
		b.view = v
		b:SetScript("OnClick", function() ns.Safe(U.View, v) end)
		p.chips[i] = b
	end
	p.list = w.column(p, "", P.x, -P.top - 34, P.w, P.rows, P.right, true)
	wheel(p.list, "list")
	p.head = ns.Theme.Panel(p)
	p.icon = ns.Theme.Icon(p:CreateTexture(nil, "ARTWORK"))
	p.icon:SetSize(30, 30)
	p.name = w.text(p, "title", 300)
	p.first, p.second = wrapped(p, 2), wrapped(p, 2)
	-- What it lacks, on the auction house's list; again, off it.
	p.buy = button(p, 150, function()
		local v = p.view
		if v and v.want then F.Want(v.want[1], v.want[2]) end
		U.Refresh()
	end, function()
		return { p.buy:GetText(), ns.T("Quello che manca va nella lista sopra la ricerca della casa d'aste, col prezzo massimo. Compri tu, coi pulsanti del gioco. Di nuovo, lo toglie.",
			"What is missing goes on the list over the auction house's search, with the most to pay. You buy it, with the game's buttons. Again, it is taken off.") }
	end)
	p.map = button(p, 150, function() if p.view and p.view.place then ns.Places.Show(p.view.place) end end, function()
		return { p.map:GetText(), p.view and p.view.place and ns.Places.Describe(p.view.place) or nil }
	end)
	p.map:SetText(ns.T("Mostra sulla mappa", "Show on the map"))
	p.note = wrapped(p, 2)
	p.parts = w.column(p, "", P.rx, -P.top - P.head, 372, P.parts, P.partsRight, true):Card()
	wheel(p.parts, "parts")
end

function U.Layout(p, w, h)
	p.w, p.h = w, h
	local kit = W()
	local pad, gap = P.pad, P.gap
	-- (In a low window the lists take the cards' room.)
	local cards = h >= 330
	local top = cards and P.top or 0
	local cw = math.floor((w - 2 * (P.x - pad) - 3 * gap) / 4)
	for i, b in ipairs(p.cards) do
		kit.placeStat(b, p, P.x - pad + (i - 1) * (cw + gap), -4, cw)
		if cards then b:Show() else b:Hide() end
	end
	local lw = math.max(250, math.min(P.w, math.floor(w * 0.42)))
	P.rx = P.x + lw + 2 * pad + gap
	local rw = math.max(240, w - P.rx - P.x)
	P.rw = rw
	p.left:Place(P.x - pad, -top, lw + 2 * pad, h - top)
	local one = math.floor((lw - 8) / 3)
	for i, b in ipairs(p.chips) do
		b:SetSize(one, P.chip)
		b.label:SetWidth(one - 6)
		b:ClearAllPoints()
		b:SetPoint("TOPLEFT", p, "TOPLEFT", P.x + (i - 1) * (one + 4), -top - 8)
	end
	p.list:Resize(P.x, lw)
	p.list:Place(-top - 40, math.max(3, math.min(P.rows, math.floor((h - top - 40 - 26) / 20))))
	p.head:Place(P.rx - pad, -top, rw + 2 * pad, P.head)
	p.icon:ClearAllPoints()
	p.icon:SetPoint("TOPLEFT", p, "TOPLEFT", P.rx, -top - 8)
	local half = math.min(170, math.floor((rw - 8) / 2))
	for _, x in ipairs({ { p.name, 40, 12, rw - 40 }, { p.first, 0, 42, rw }, { p.second, 0, 0, rw }, { p.buy, 0, P.head - 30 }, { p.note, half + 8, P.head - 32, rw - half - 8 } }) do
		x[1]:ClearAllPoints()
		x[1]:SetPoint("TOPLEFT", p, "TOPLEFT", P.rx + x[2], -top - x[3])
		if x[4] then x[1]:SetWidth(x[4]) end
	end
	p.buy:SetWidth(half)
	p.map:SetWidth(half)
	p.alone = nil -- (placed by U.Fill)
	p.second:ClearAllPoints()
	p.second:SetPoint("TOPLEFT", p.first, "BOTTOMLEFT", 0, -2)
	p.parts:Resize(P.rx, rw)
	p.parts.boxH = h - top - P.head - gap
	p.parts:Place(-top - P.head - gap - 10, math.max(2, math.min(P.parts, math.floor((h - top - P.head - gap - 36) / 20))))
end

-- A list's lines from where it is scrolled to, and the scroll kept in it.
-- Second value: which of how many show («1–12 di 30»), when not all do.
local function window(lines, key, room)
	U.at[key] = math.max(0, math.min(U.at[key], #lines - room))
	if U.at[key] == 0 and #lines <= room then return lines, "" end
	local out = {}
	for k = U.at[key] + 1, math.min(#lines, U.at[key] + room) do out[#out + 1] = lines[k] end
	return out, dim("  " .. string.format(ns.T("%d–%d di %d", "%d–%d of %d"), U.at[key] + 1, U.at[key] + #out, #lines))
end

-- A list's title with which of its lines show, or without where the window
-- is too narrow for both.
local function titled(list, title, range)
	list:SetTitle(title .. range)
	local t = list.title
	if range ~= "" and t and t.GetUnboundedStringWidth and (tonumber((t:GetUnboundedStringWidth())) or 0) > (tonumber((t:GetWidth())) or math.huge) then list:SetTitle(title) end
end

function U.Fill(p)
	if not p.h then U.Layout(p, 760, 364) end
	for i, card in ipairs(U.Cards()) do
		local b = p.cards[i]
		b.card = card
		if b.glyph then ns.Theme.SetGlyph(b.glyph, card.glyph) end
		b.label:SetText(card.label)
		b.figure:SetText(ns.Coined(card.figure))
		b.sub:SetText(dim(ns.Coined(card.sub)))
	end
	for _, b in ipairs(p.chips) do
		b.label:SetText(U.ViewName(b.view))
		ns.Theme.Choose(b, b.view == U.mode)
	end
	U.waiting = false
	local v = VIEW[U.mode](U.pick[U.mode])
	p.view = v or false
	local lines, title = LISTS[U.mode]()
	-- (What is chosen, in the accent.)
	for _, l in ipairs(lines) do if v and l.key == v.id then l[1] = W().GOLD_TEXT .. ns.Plain(l[1]) .. "|r" end end
	local range
	lines, range = window(lines, "list", p.list:Capacity())
	titled(p.list, title, range)
	p.list:Fill(lines, ns.T("Qui non c'è ancora niente.", "Nothing here yet."))
	p.name:SetText(v and v.name or "")
	p.first:SetText(v and v.first or "")
	p.second:SetText(v and dim(v.second or "") or "")
	if v and v.icon then p.icon:SetTexture(v.icon) p.icon:Show() else p.icon:Hide() end
	local want = v and v.want or nil
	local on = want and F.Wanted(want[1], want[2]) ~= nil
	p.buy:SetText(on and ns.T("Togli dalla lista", "Take off the list") or ns.T("Metti nella lista", "Put on the list"))
	if want and (on or #F.Missing(want[1], want[2]) > 0) then p.buy:Show() else p.buy:Hide() end
	if v and v.place then p.map:Show() else p.map:Hide() end
	-- (Alone, in the first one's place.)
	local alone = not p.buy:IsShown()
	if alone ~= p.alone then
		p.alone = alone
		p.map:ClearAllPoints()
		p.map:SetPoint("TOPLEFT", p.buy, alone and "TOPLEFT" or "TOPRIGHT", alone and 0 or 8, 0)
	end
	p.note:SetText(v and not v.place and v.note and dim(v.note) or "")
	local rows
	rows, range = window(v and v.rows or {}, "parts", p.parts:Capacity())
	titled(p.parts, v and v.title or "", range)
	p.parts:Fill(rows, "")
	-- (Names the client had not loaded: drawn again when they come.)
	p.unnamed = U.waiting or p.name:GetText() ~= nil and p.name:GetText():find("^#%d") ~= nil
	for _, l in ipairs(lines) do if not p.unnamed and l[1]:find("#%d") then p.unnamed = true end end
end

if T and T.TABS and F then
	-- After what to craft and buy, in its tab (Terminal.lua T.GROUPS).
	for i, tab in ipairs(T.TABS) do
		if tab.id == "production" then
			table.insert(T.TABS, i + 1, { id = "favor", label = { "Casse e commesse", "Crates and writs" }, build = U.Build, fill = U.Fill, layout = U.Layout })
			break
		end
	end
end
ns.On("GET_ITEM_INFO_RECEIVED", function()
	local p = T.panes and T.panes.favor
	if p and p.unnamed then ns.Debounce("favornames", 0.3, U.Refresh) end
end)
for _, event in ipairs({ "CURRENCY_DISPLAY_UPDATE", "UPDATE_FACTION", "QUEST_LOG_UPDATE" }) do
	ns.On(event, function() if open() then ns.Debounce("favorpage", 0.5, U.Refresh) end end)
end
