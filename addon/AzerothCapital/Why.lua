-- Azeroth Capital — why a price stands where it stands, and whether it
-- lasts: the market price against the usual one, the units on sale against
-- the days before, what the rest of its kind did, and how often such a
-- price is at least half way back two days later. Facts, never a cause: a
-- hotfix (History.lua) and a market reset (Anomaly.lua) have lines of their
-- own. The engine's rule and its figures (capital-core moves.rs, where the
-- measure is told; fixtures/parity.lua's `moved`): a rise beside more units
-- than usual comes back, a fall beside more stays.
--
-- From the player's own scans when they give the prices, else from the
-- app's data (`moves`); the rest of the kind is the app's alone. Said for
-- an item a tenth or more from its usual price; how often it comes back
-- only for what was measured (it sells five a day or more, with twenty
-- units usually on sale).

local _, ns = ...
local W = {}
ns.Why = W

W.MOVED, W.BIG = 0.10, 0.30
W.FEWER, W.MORE = 0.6, 1.6
W.MIN_DAYS, W.DAYS = 3, 7
W.MIN_SOLD, W.MIN_OFFER, W.MIN_GAP = 5, 20, 2
W.KIND_MOVED = 5 -- per cent
-- Of ten: by the move (up big, up, down, down big), then the units on sale.
W.BACK = {
	{ fewer = 6, same = 7, more = 8 },
	{ fewer = 5, same = 6, more = 7 },
	{ fewer = 6, same = 4, more = 3 },
	{ fewer = 5, same = 4, more = 2 },
}

-- Of a hundred bargains, those that did not pay: with much more on sale
-- than usual (W.MORE), and the others (moves.rs `CROWDED_FAIL`).
W.CROWDED = { 12, 4 }

local DAY = 86400

local function median(list)
	local v = {}
	for i, x in ipairs(list) do v[i] = x end
	table.sort(v)
	local n = #v
	if n % 2 == 1 then return v[(n + 1) / 2] end
	return (v[n / 2] + v[n / 2 + 1]) / 2
end

-- An item's price `value` against `usual`, with the units `onSale`, those
-- of the days `before` (one a day; or `usually`, their median when it is
-- known already) and its sales a day. nil without a price or a usual one.
function W.Moved(value, usual, onSale, before, sold, usually)
	value, usual, onSale = tonumber(value), tonumber(usual), tonumber(onSale)
	if not (value and usual) or value <= 0 or usual <= 0 then return nil end
	local m = { now = value, usual = usual, change = value / usual - 1, onSale = onSale }
	m.away = math.abs(m.change) >= W.MOVED and math.abs(value - usual) >= W.MIN_GAP
	if not usually and type(before) == "table" and #before >= W.MIN_DAYS then usually = median(before) end
	if onSale and usually and usually > 0 then
		local r = onSale / usually
		m.usually = usually
		m.offer = r <= W.FEWER and "fewer" or r >= W.MORE and "more" or "same"
	end
	if m.away and m.offer and usually >= W.MIN_OFFER and (tonumber(sold) or 0) >= W.MIN_SOLD then
		local c = m.change
		m.back = W.BACK[c >= W.BIG and 1 or c > 0 and 2 or c > -W.BIG and 3 or 4][m.offer]
	end
	return m
end

-- The units on sale on each day before the scan's, a week back at most,
-- from the day its price level began.
local function daysBefore(itemID, market, at)
	local H = ns.History
	local out = {}
	if not (H and H.Days) then return out end
	local on, from = math.floor(at / DAY), H.LevelFrom and H.LevelFrom(itemID, market) or nil
	for _, d in ipairs(H.Days(itemID, market)) do
		if d[1] < on and d[1] >= on - W.DAYS and (not from or d[1] >= from) then out[#out + 1] = d[4] or 0 end
	end
	return out
end

-- The move of an item at the house the player is at (W.Moved's table, with
-- `kind`, how far the rest of its kind moved in per cent, when the app
-- knows it); nil without a usual price, for gear sold in versions and in a
-- market reset.
function W.Of(itemID)
	local S, H = ns.Scan, ns.History
	if not (itemID and ns.GetPrice and ns.Usual) then return nil end
	local market = S and S.Market and S.Market()
	if H and H.Versions and H.Versions(itemID, market) then return nil end
	local _, value, sold = ns.GetPrice(itemID)
	local usual = value and ns.Usual(itemID)
	if not usual then return nil end
	if ns.Anomaly and ns.Anomaly.At and ns.Anomaly.At(itemID) then return nil end
	local d = ns.AppData and ns.AppData()
	local app = d and type(d.moves) == "table" and d.moves[itemID]
	if type(app) ~= "table" then app = nil end
	local onSale, before, usually
	if ns.PriceSource and ns.PriceSource(itemID) == "scan" then
		local scan = S.ForHouse(market)
		local p = scan and scan.items[itemID]
		if type(p) == "table" then onSale, before = tonumber(p[2]), daysBefore(itemID, market, tonumber(scan.at) or ns.Now()) end
		if (not before or #before < W.MIN_DAYS) and app then usually = tonumber(app.u) end
	elseif app then
		onSale, usually = tonumber(app.s), tonumber(app.u)
	end
	local m = W.Moved(value, usual, onSale, before, sold, usually)
	if m then m.kind = app and tonumber(app.k) or nil end
	return m
end

local function percent(v) return math.floor(math.abs(v) * 100 + 0.5) end

-- What is said of a move, one short line each: how far and what is on
-- sale, how often such a price comes back, what the rest of its kind did.
-- Nothing at its usual price.
function W.Say(m)
	if not (m and m.away) then return {} end
	local out = {}
	local usual = ns.Coins(m.usual)
	local head
	if m.change >= 2 then
		head = string.format(ns.T("%d volte il prezzo solito (%s)", "%d times its usual price (%s)"), math.floor(m.change + 1.5), usual)
	elseif m.change > 0 then
		head = string.format(ns.T("%d%% sopra il prezzo solito (%s)", "%d%% above its usual price (%s)"), percent(m.change), usual)
	else
		head = string.format(ns.T("%d%% sotto il prezzo solito (%s)", "%d%% below its usual price (%s)"), percent(m.change), usual)
	end
	if m.offer == "same" then
		head = head .. " · " .. string.format(ns.T("in vendita %d, come al solito", "%d on sale, as usual"), m.onSale)
	elseif m.offer then
		head = head .. " · " .. string.format(ns.T("in vendita %d, di solito %d", "%d on sale, usually %d"), m.onSale, math.floor(m.usually + 0.5))
	end
	out[1] = head
	if m.back then
		out[#out + 1] = string.format(m.change > 0
			and ns.T("Rialzi così: %d su 10 rientrano almeno a metà in due giorni.", "Rises like this: %d in 10 are at least half way back in two days.")
			or ns.T("Cali così: %d su 10 risalgono almeno a metà in due giorni.", "Falls like this: %d in 10 are at least half way back up in two days."), m.back)
	end
	if m.kind then
		local k = (m.kind > 0 and "+" or m.kind < 0 and "-" or "") .. math.abs(m.kind) .. "%"
		if math.abs(m.kind) < W.KIND_MOVED then
			out[#out + 1] = ns.T("Si muove da solo: il resto della sua categoria è fermo.", "It moved on its own: the rest of its kind stands still.")
		elseif (m.kind > 0) == (m.change > 0) then
			out[#out + 1] = string.format(ns.T("Si muove tutta la sua categoria: %s.", "Its whole kind moved: %s."), k)
		else
			out[#out + 1] = string.format(ns.T("Il resto della sua categoria va dall'altra parte: %s.", "The rest of its kind goes the other way: %s."), k)
		end
	end
	return out
end

function W.Lines(itemID) return W.Say(W.Of(itemID)) end

-- The same for an item's page, where somebody asks whether the price is a
-- good one: at its usual price that is said too, never silence. (Not of a
-- starting price, which is the usual one itself.)
function W.Page(itemID)
	local m = W.Of(itemID)
	if not m or m.away or ns.PriceSource and ns.PriceSource(itemID) == "pack" then return W.Say(m) end
	return { string.format(ns.T("Prezzo nella norma: di solito %s.", "A normal price: usually %s."), ns.Coins(m.usual)) }
end

-- Whether much more of a bargain is on sale than usual: by the player's own
-- scan when it can say, else by the app's line (`crowd`). Not for what is
-- disenchanted or sold to a merchant.
function W.Crowded(l)
	if type(l) ~= "table" or l.de or l.vendor or l.kind == "carry" then return false end
	local m = W.Of(l.i)
	if m and m.offer then return m.offer == "more" end
	return l.crowd == true
end

-- What a bargain counts on beyond today's prices, when the app's line says
-- it does: on a price that fell at this house alone coming back (`back`), or
-- on part of a rise staying (`up`). In a sentence, and in a few words. The
-- app alone can tell (it knows the prices of every house); of ten like it,
-- how many paid: trading.rs AHEAD_PAID (fixtures/parity.lua `ahead_paid`).
W.AHEAD = { 8, 9 }
function W.AheadText(l)
	if type(l) ~= "table" or l.de or l.vendor or l.kind == "carry" then return nil end
	if l.back == true then
		return string.format(ns.T("Il prezzo è sceso soprattutto qui, non nelle altre case d'aste. Cali così di solito si recuperano in tre giorni, e l'affare conta su questo: di 10 così, %d hanno reso.", "The price fell mostly here, not at the other auction houses. Falls like this usually recover within three days, and the bargain counts on it: of 10 like this, %d paid."), W.AHEAD[1]),
			ns.T("sceso solo qui: conta che risalga entro tre giorni", "fell only here: counts on it recovering within three days")
	elseif l.up == true then
		return string.format(ns.T("Il prezzo è salito in questi giorni, e una parte di un aumento di solito resta: il prezzo di rivendita ci conta. Di 10 affari così, %d hanno reso.", "The price rose these days, and part of a rise usually stays: the resale price counts on it. Of 10 bargains like this, %d paid."), W.AHEAD[2]),
			ns.T("salito da poco: conta che in parte resti", "rose lately: counts on part of it staying")
	end
	return nil
end

-- What a buyer of a bargain should know, if anything: AheadText's and
-- CrowdText's, whole and in a few words.
function W.Risk(l)
	local whole, short = W.AheadText(l)
	local crowd = W.CrowdText(l)
	if crowd then
		local few = ns.T("in vendita ce n'è molto più del solito", "much more on sale than usual")
		whole, short = whole and (whole .. " " .. crowd) or crowd, short and (short .. " · " .. few) or few
	end
	return whole, short
end

-- What became of the bargains like that, in one sentence; nil for another.
function W.CrowdText(l)
	if not W.Crowded(l) then return nil end
	return string.format(ns.T("In vendita ce n'è molto più del solito: di 100 affari così %d non hanno reso, contro %d degli altri.", "Much more on sale than usual: of 100 bargains like this %d did not pay, against %d of the others."), W.CROWDED[1], W.CROWDED[2])
end

-- The price of a unit under which what sells `units` at `price` for a gain
-- of `gain` in all brings nothing (the engine's `break_even`, today.rs);
-- nil when it brings nothing already or no price would stop it.
function W.Even(price, gain, units, cut)
	price, gain, units = tonumber(price) or 0, tonumber(gain) or 0, tonumber(units) or 0
	if price <= 0 or gain <= 0 or units <= 0 then return nil end
	local even = math.ceil(price - gain / (units * (1 - cut)))
	return even > 0 and even < price and even or nil
end

-- What would change an advice: the most a unit may cost, the price under
-- which it brings nothing.
function W.Change(max, even)
	if max and even then
		return string.format(ns.T("Cosa lo cambierebbe: pagarlo più di %s l'uno, o rivenderlo sotto %s.", "What would change it: paying more than %s each, or selling under %s."), ns.Coins(max), ns.Coins(even))
	elseif even then
		return string.format(ns.T("Cosa lo cambierebbe: venderlo sotto %s l'uno.", "What would change it: selling under %s each."), ns.Coins(even))
	end
	return nil
end
