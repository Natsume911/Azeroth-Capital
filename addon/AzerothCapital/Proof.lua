-- Azeroth Capital — the proof beside the advice: how the bargains like one
-- turned out. The website follows every bargain this same rule finds at
-- every auction house and looks at it three days later: it worked when it
-- was back at its resale price and enough units had sold
-- (docs/MARKET-DATA.md). The numbers come with the app's data, or, for the
-- addon alone, with its starting prices (Pack.lua), whose date is said.
-- They are the market's results; the player's own are Learn.lua's. With
-- too few of them nothing is said.

local _, ns = ...
local P = {}
ns.Proof = P

local DAY = 86400
P.FAST = 50     -- sold a day: over it a bargain is of the fast ones
P.LEAST = 20    -- bargains followed under which nothing is said
P.OLD = 14      -- days after which the app's numbers say nothing

local function line(l)
	if type(l) ~= "table" then return nil end
	local p, n = tonumber(l[1]), tonumber(l[2])
	if not (p and n and p >= 0 and p <= 100 and n >= P.LEAST) then return nil end
	return p, n, l[3] == true
end

-- The numbers for a bargain that sells `sold` a day (not known: the lower
-- of the two): { p = back at their resale price of a hundred, n =
-- followed, house = at this house alone, since = the record's first day
-- (Unix time) while it is under a week old, upTo = the day they are of,
-- when they came with the addon }; nil without them.
function P.Of(sold)
	local d = ns.AppData and ns.AppData()
	local from, upTo
	if d then
		from = d.proof
		local at = type(from) == "table" and tonumber(from.at)
		if not at or ns.Now() - at > P.OLD * DAY then return nil end
	elseif ns.Pack and ns.Pack.Proof then
		from, upTo = ns.Pack.Proof(ns.Scan and ns.Scan.Market and ns.Scan.Market())
	end
	if type(from) ~= "table" then return nil end
	sold = tonumber(sold)
	local list = sold and (sold >= P.FAST and { from.fast } or { from.steady }) or { from.steady or from.fast, from.fast }
	local out
	for _, l in ipairs(list) do
		local p, n, house = line(l)
		if p and (not out or p < out.p) then out = { p = p, n = n, house = house, since = tonumber(from.since), upTo = upTo } end
	end
	return out
end

-- The numbers for a bargain's line ({ i, sold }): not for what a merchant
-- pays more, nor for what is bought to disenchant, nor for one that counts
-- on the days ahead (Why.lua W.AheadText says how those turned out).
local function ofDeal(l)
	if type(l) ~= "table" or l.vendor or l.de or l.back or l.up then return nil end
	local sold = tonumber(l.sold)
	if not sold and ns.GetPrice and l.i then
		local _, _, s = ns.GetPrice(l.i)
		sold = tonumber(s)
	end
	return P.Of(sold)
end

-- «94 su 100 riuscite», for a place with little room (P.Text says of
-- what, and when it counts as such).
function P.Short(l)
	local o = ofDeal(l)
	return o and string.format(ns.T("%d su 100 riuscite", "%d in 100 worked"), o.p) or nil
end

-- The whole of it, in a sentence.
function P.Text(l)
	local o = ofDeal(l)
	if not o then return nil end
	local function day(at)
		return ns.History.DayText(math.floor(at / DAY))
	end
	local when
	if o.since then
		local text, vowel = day(o.since)
		when = string.format(vowel and ns.T("dall'%s", "since %s") or ns.T("dal %s", "since %s"), text)
	elseif o.upTo then
		when = ns.T("in una settimana", "over a week")
	else
		when = ns.T("negli ultimi 7 giorni", "in the last 7 days")
	end
	local cases
	if o.upTo then
		local text, vowel = day(o.upTo)
		cases = string.format(vowel and ns.T("%d seguite fino all'%s", "%d followed up to %s") or ns.T("%d seguite fino al %s", "%d followed up to %s"), o.n, text)
	else
		cases = string.format(ns.T("%d seguite", "%d followed"), o.n)
	end
	return string.format(ns.T("Occasioni come questa %s %s: %d su 100 sono tornate al prezzo di rivendita entro 3 giorni (%s).", "Bargains like this one %s %s: %d in 100 were back at their resale price within 3 days (%s)."),
		o.house and ns.T("in questa casa d'aste", "at this auction house") or ns.T("in tutte le case d'asta", "at every auction house"), when, o.p, cases)
end
