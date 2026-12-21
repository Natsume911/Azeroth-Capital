-- Azeroth Capital — personal rates: what the player's own outcomes say of
-- each kind of advice, shrunk toward the market's estimate, always with a
-- plain reason («perché le tue ultime 5 aste di questo oggetto sono state
-- vendute entro un giorno» / "because your last 5 auctions of this item
-- sold within a day"). An API for the ranking and the goal planner, no
-- window of its own; nothing here buys, posts or crafts.
--
-- The record, per character (`characters[guid].learn`, docs/ADDON.md):
--   o = { "kind:key:at:end:exp:got:mins:emins:adv", … }  oldest first
--     kind   sell (goods from the bags), craft, deal (a bargain bought at
--            auction), resale (a merchant's goods), vendor (a vendor flip),
--            farm, gather, service (enchanting), disenchant
--     key    the item's id; a farm source's key (c1234, h2447); the
--            enchant's spell
--     end    s sold, e expired, c cancelled (auctions); d done; k skipped
--     exp    the gold the player was told to expect (copper; for an
--            auction the lot at the price expected), got the gold it
--            brought (an auction sold: the lot at its price)
--     mins   minutes from the post to the end (auctions), a session's
--            active minutes; emins the minutes it was expected to take
--     adv    the number of the app's advice it answers
--   kept L.KEEP_DAYS days, the newest L.KEEP; read by the app
--   (capital-savedvars), which works out the same rates (capital-core
--   learn.rs).
--   p = { ["<posted at>:<item>"] = "kind:unit:emins" }  what an auction on
--     sale was expected to fetch and take, until it ends (L.POST_DAYS)
--   a = { { at, k = kind, i = item, key, g = gold, h = gold an hour }, … }
--     the rows the player acted on (L.ACTED_DAYS, L.ACTED_MAX): what an
--     auction posted or a session after them answers
--
-- Where the cases come from (one line each, in the module that already
-- records it): Auctions.lua (a post kept, an auction's end), Vendor.lua (a
-- flip sold to a merchant), Sessions.lua (a farming session kept),
-- Services.lua (a service logged), Disenchant.lua (a disenchant recorded),
-- Recap.lua (a step taken on the addon's advice).
--
-- The rates (L.Personal, the engine's learn.rs `personal`; checked on
-- fixtures/parity.lua's `personal`), each from the newest L.LAST cases
-- that bear on it, the item's own once it has L.MIN_CASES, else its
-- kind's, else none (the market's estimate holds):
--   sell-through  p = (N0·p_m + sold) / (N0 + n), auctions sold or expired
--                 (a cancellation is the player's choice: left out),
--                 N0 = L.SELL_N0, p_m the market's chance (L.UNKNOWN_SALE
--                 when it says none);
--   price reached m = (N0 + Σx) / (N0 + n), x = got / exp held to
--                 L.RATIO_FLOOR..L.RATIO_CAP, N0 = L.PRICE_N0;
--   time to sell  e^(Σ ln(mins / emins) / (N0 + n)), N0 = L.HOURS_N0;
--   gold an hour  (H0·g_m + Σgold) / (H0 + Σhours), H0 = L.HOUR_H0 hours;
--                 without g_m the player's own Σgold / Σhours.
-- An action the market says loses gold is never moved (L.Adjust), and the
-- tie-break (L.BreakTies, an upper-confidence rule) only reorders rows
-- that earn, within L.NEAR_TIE of each other. The constants are
-- conventions, not estimates.

local _, ns = ...
local L = {}
ns.Learn = L

L.KEEP_DAYS, L.KEEP, L.LAST, L.MIN_CASES = 400, 500, 100, 3
L.SELL_N0, L.PRICE_N0, L.HOURS_N0, L.HOUR_H0 = 6, 10, 5, 1
L.RATIO_FLOOR, L.RATIO_CAP = -1, 3
L.STREAK, L.DAY_MINUTES, L.MOVED = 3, 1440, 0.05
L.NEAR_TIE, L.UCB_Z, L.UNKNOWN_SALE = 0.05, 1, 0.5
-- An auction's expectation waits this long for its end (the posts' own
-- record); the rows acted on are kept this long, this many; a craft or a
-- purchase this recent says where goods posted came from.
L.POST_DAYS, L.ACTED_DAYS, L.ACTED_MAX, L.ORIGIN_DAYS = 30, 7, 20, 14

local DAY = 86400
local KEY_MAX, GOLD_MAX, MINUTES_MAX = 24, 1e12, 400 * 1440
local floor = math.floor

local AUCTION = { sell = true, craft = true, deal = true, resale = true }
local ACTIVITY = { farm = true, gather = true }
local STRATEGIES = { sell = true, craft = true, deal = true, resale = true, vendor = true, farm = true, gather = true, service = true, disenchant = true }
local ENDS = { s = true, e = true, c = true, d = true, k = true }
-- A ranked row's kind (Home.lua) or a plan line's (the engine's) to its
-- strategy: the engine's `flip` is a bargain resold; `vendor` a vendor
-- flip. A stretch of a path is no way to earn.
local KINDS = {
	sell = "sell", craft = "craft", cooldown = "craft", deal = "deal", flip = "deal", carry = "deal",
	resale = "resale", restock = "resale", vendor = "vendor", farm = "farm", gather = "gather",
	service = "service", disenchant = "disenchant",
}

function L.StrategyOf(kind) return KINDS[kind] end
-- A ranked row's strategy: its own when the row says it (Home.lua's farm
-- rows are all of kind "farm": a herb, a vein or a fishing spot says
-- "gather"), else its kind's.
local function strategyOf(o)
	if type(o) ~= "table" then return nil end
	if STRATEGIES[o.strategy] then return o.strategy end
	return KINDS[o.kind]
end
L.RowStrategy = strategyOf
function L.Auction(kind) return AUCTION[kind] == true end
function L.Activity(kind) return ACTIVITY[kind] == true end

-- Halves away from zero (learn.rs `round_half_away`).
function L.Round(x)
	if x ~= x or x == math.huge or x == -math.huge then return 0 end
	if x >= 0 then return floor(x + 0.5) end
	return -floor(-x + 0.5)
end

-- ------------------------------------------------------------ the lines

local function int(f, lo, hi)
	if f == "" then return nil, true end
	if not f:match("^%-?%d+$") then return nil, false end
	local v = tonumber(f)
	if not v or v < lo or v > hi then return nil, false end
	return v, true
end

-- A whole number as text, never in exponent form (the record's numbers
-- stay under 1e14).
local function whole(v) return tostring(floor(v)) end

-- A case as the record keeps it (learn.rs `OwnCase::encode`).
function L.Encode(c)
	local function opt(v) return v and whole(v) or "" end
	return table.concat({ c.kind, c.key, whole(c.at), c.e, opt(c.exp), opt(c.got), opt(c.mins), opt(c.emins), opt(c.adv) }, ":")
end

-- A line of the record: { kind, key, at, e, exp, got, mins, emins, adv, s
-- (the line) }, nil for one that is not (learn.rs `OwnCase::decode`).
function L.Decode(text)
	if type(text) ~= "string" or #text > 160 then return nil end
	local f = {}
	for part in (text .. ":"):gmatch("([^:]*):") do f[#f + 1] = part end
	if #f ~= 9 then return nil end
	local key = f[2]
	if not (STRATEGIES[f[1]] and #key >= 1 and #key <= KEY_MAX and not key:find("[^%w]") and ENDS[f[4]]) then return nil end
	local at = f[3]:match("^%d+$") and tonumber(f[3])
	if not (at and at > 0) then return nil end
	local c = { kind = f[1], key = key, at = at, e = f[4] }
	local ok
	c.exp, ok = int(f[5], -GOLD_MAX, GOLD_MAX)
	if not ok then return nil end
	c.got, ok = int(f[6], -GOLD_MAX, GOLD_MAX)
	if not ok then return nil end
	c.mins, ok = int(f[7], 0, MINUTES_MAX)
	if not ok then return nil end
	c.emins, ok = int(f[8], 0, MINUTES_MAX)
	if not ok then return nil end
	c.adv, ok = int(f[9], 1, 2 ^ 53)
	if not ok then return nil end
	c.s = L.Encode(c)
	return c
end

-- The character's record; with `make` ("o", "p" or "a"), that part of it
-- created on first use.
local function store(c, make)
	if type(c) ~= "table" then return nil end
	if type(c.learn) ~= "table" then
		if not make then return nil end
		c.learn = {}
	end
	local s = c.learn
	if make and type(s[make]) ~= "table" then s[make] = {} end
	return s
end
L.Store = store

-- Every case read once per change of the record, newest first (the
-- rates read it on each draw of the ranking).
L.version = 0
local memo = { list = nil, o = nil, n = -1, last = nil, version = -1 }

local function newestFirst(a, b)
	if a.at ~= b.at then return a.at > b.at end
	return a.s < b.s
end

-- The character's cases, parsed, newest first (`sorted`).
function L.Cases(c)
	local s = store(c or (ns.Char and ns.Char()))
	local o = s and type(s.o) == "table" and s.o or nil
	if not o then return { sorted = true } end
	if memo.o == o and memo.n == #o and memo.last == o[#o] and memo.version == L.version then return memo.list end
	local list = { sorted = true }
	for _, text in ipairs(o) do
		local x = L.Decode(text)
		if x then list[#list + 1] = x end
	end
	table.sort(list, newestFirst)
	memo.list, memo.o, memo.n, memo.last, memo.version = list, o, #o, o[#o], L.version
	return list
end

-- Keeps a case: the line at the end, the record trimmed to L.KEEP_DAYS
-- and the newest L.KEEP.
function L.Record(c, case)
	if not (type(c) == "table" and type(case) == "table" and STRATEGIES[case.kind] and ENDS[case.e] and tonumber(case.at)) then return nil end
	case.key = tostring(case.key or "0")
	if #case.key < 1 or #case.key > KEY_MAX or case.key:find("[^%w]") then return nil end
	local line = L.Encode(case)
	if not L.Decode(line) then return nil end
	local s = store(c, "o")
	local o = s.o
	o[#o + 1] = line
	local oldest = ns.Now() - L.KEEP_DAYS * DAY
	local first = tonumber((tostring(o[1]):match("^[^:]*:[^:]*:(%d+):")))
	if #o > L.KEEP or (first and first < oldest) then
		local keep = {}
		for _, text in ipairs(o) do
			local at = tonumber((tostring(text):match("^[^:]*:[^:]*:(%d+):")))
			if at and at >= oldest then keep[#keep + 1] = text end
		end
		while #keep > L.KEEP do table.remove(keep, 1) end
		s.o = keep
	end
	L.version = L.version + 1
	return line
end

-- ------------------------------------------------------------ the rates

-- The cases a measure rests on (learn.rs `level`): the item's own when it
-- has L.MIN_CASES, else the kind's, newest first, at most L.LAST; whether
-- they are the item's; how many of the kind bear on it.
local function level(cases, key, keep)
	local all = {}
	for _, c in ipairs(cases) do if keep(c) then all[#all + 1] = c end end
	local total = #all
	if key then
		local own = {}
		for _, c in ipairs(all) do
			if c.key == key and #own < L.LAST then own[#own + 1] = c end
		end
		if #own >= L.MIN_CASES then return own, true, total end
	end
	if total >= L.MIN_CASES then
		local out = {}
		for k = 1, math.min(total, L.LAST) do out[k] = all[k] end
		return out, false, total
	end
	return {}, false, total
end

local function movedBy(value, market)
	if market == nil then return math.huge end
	if market > 0 then return math.abs(value / market - 1) end
	if value > 0 then return math.huge end
	return 0
end

local function reason(code, strategy, item, n, pct, gold)
	return { code = code, strategy = strategy, item = item or false, n = n or 0, pct = pct or 0, gold = gold or 0 }
end

-- The player's own figures for `strategy` (and the item `key`) against
-- `market` ({ sale, gold, revenue, hours, goldHour }), from `cases`
-- (parsed lines, any kind: those that bear on it are picked), at `now`
-- (learn.rs `personal`). { strategy, key, cases, itemCases, skipped,
-- sale, price, hours, goldHour (each { market, value, cases, item, used },
-- nil where it does not apply), reason }.
function L.Personal(cases, strategy, key, market, now)
	market = market or {}
	now = now or ns.Now()
	key = key ~= nil and tostring(key) or nil
	local oldest = now - L.KEEP_DAYS * DAY
	local mine, skipped = {}, 0
	for _, c in ipairs(cases or {}) do
		if c.kind == strategy and c.at >= oldest and c.at <= now + DAY then
			if c.e == "k" then skipped = skipped + 1 else mine[#mine + 1] = c end
		end
	end
	if not (cases and cases.sorted) then table.sort(mine, newestFirst) end
	local itemCases = 0
	if key then
		for _, c in ipairs(mine) do if c.key == key then itemCases = itemCases + 1 end end
	end
	local out = { strategy = strategy, key = key, cases = #mine, itemCases = itemCases, skipped = skipped, reason = reason("none", strategy) }
	local moves = {}
	local most, anyUsed, usedCases = 0, false, 0

	if AUCTION[strategy] then
		local sale = tonumber(market.sale)
		local pm = (sale and sale == sale) and math.max(0, math.min(1, sale)) or L.UNKNOWN_SALE
		local set, item, total = level(mine, key, function(c) return c.e == "s" or c.e == "e" end)
		most = math.max(most, total)
		local m = { market = pm, value = pm, cases = #set, item = item, used = #set > 0 }
		if m.used then
			local n = #set
			local sold = 0
			for _, c in ipairs(set) do if c.e == "s" then sold = sold + 1 end end
			local p = (L.SELL_N0 * pm + sold) / (L.SELL_N0 + n)
			m.value = p
			anyUsed, usedCases = true, math.max(usedCases, m.cases)
			local size = movedBy(p, pm)
			if size >= L.MOVED then
				local function run(f)
					local k = 0
					for _, c in ipairs(set) do
						if not f(c) then break end
						k = k + 1
					end
					return k
				end
				local withinDay = run(function(c) return c.e == "s" and c.mins ~= nil and c.mins <= L.DAY_MINUTES end)
				local soldRun = run(function(c) return c.e == "s" end)
				local expiredRun = run(function(c) return c.e == "e" end)
				local up = p >= pm
				local r = reason("share", strategy, item, m.cases, L.Round(sold / n * 100))
				if up and withinDay >= L.STREAK then
					r = reason("sold_within_day", strategy, item, withinDay)
				elseif up and soldRun >= L.STREAK then
					r = reason("sold", strategy, item, soldRun)
				elseif not up and expiredRun >= L.STREAK then
					r = reason("expired", strategy, item, expiredRun)
				end
				moves[#moves + 1] = { size, r }
			end
		end
		out.sale = m
	end

	if not ACTIVITY[strategy] then
		local set, item, total = level(mine, key, function(c) return (c.e == "s" or c.e == "d") and c.exp ~= nil and c.exp > 0 and c.got ~= nil end)
		most = math.max(most, total)
		local m = { market = 1, value = 1, cases = #set, item = item, used = #set > 0 }
		if m.used then
			local n = #set
			local sum = 0
			for _, c in ipairs(set) do sum = sum + math.max(L.RATIO_FLOOR, math.min(L.RATIO_CAP, c.got / c.exp)) end
			local v = (L.PRICE_N0 * 1 + sum) / (L.PRICE_N0 + n)
			m.value = v
			anyUsed, usedCases = true, math.max(usedCases, m.cases)
			local size = math.abs(v - 1)
			if size >= L.MOVED then
				moves[#moves + 1] = { size, reason(v < 1 and "price_less" or "price_more", strategy, item, m.cases, L.Round(math.abs(sum / n - 1) * 100)) }
			end
		end
		out.price = m
	end

	if ACTIVITY[strategy] then
		local gm = tonumber(market.goldHour)
		local set, item, total = level(mine, key, function(c) return c.e == "d" and c.mins ~= nil and c.mins > 0 and c.got ~= nil end)
		most = math.max(most, total)
		local m = { market = gm, value = gm, cases = #set, item = item, used = #set > 0 }
		if m.used then
			local gold, hours = 0, 0
			for _, c in ipairs(set) do gold = gold + c.got end
			for _, c in ipairs(set) do hours = hours + c.mins / 60 end
			local v
			if gm then v = (L.HOUR_H0 * gm + gold) / (L.HOUR_H0 + hours) else v = gold / hours end
			m.value = v
			anyUsed, usedCases = true, math.max(usedCases, m.cases)
			local size = movedBy(v, gm)
			if size >= L.MOVED then
				moves[#moves + 1] = { size, reason("gold_hour", strategy, item, m.cases, 0, math.max(0, L.Round(gold / hours))) }
			end
		end
		out.goldHour = m
	end

	local hoursMove
	if AUCTION[strategy] then
		local set, item, total = level(mine, key, function(c) return c.e == "s" and c.mins ~= nil and c.mins > 0 and c.emins ~= nil and c.emins > 0 end)
		most = math.max(most, total)
		local m = { market = 1, value = 1, cases = #set, item = item, used = #set > 0 }
		if m.used then
			local n = #set
			local sum = 0
			for _, c in ipairs(set) do sum = sum + math.log(c.mins / c.emins) end
			local v = math.exp((L.HOURS_N0 * 0 + sum) / (L.HOURS_N0 + n))
			m.value = v
			anyUsed, usedCases = true, math.max(usedCases, m.cases)
			local size = math.abs(v - 1)
			if size >= L.MOVED then
				hoursMove = reason(v < 1 and "hours_less" or "hours_more", strategy, item, m.cases, L.Round(math.abs(math.exp(sum / n) - 1) * 100))
			end
		end
		out.hours = m
	end

	-- The biggest move says the reason (sell-through, price, gold an hour
	-- first on a tie); the time to sell only when none of them moved.
	local best
	for _, mv in ipairs(moves) do
		if not best or mv[1] > best[1] then best = mv end
	end
	if best then
		out.reason = best[2]
	elseif hoursMove then
		out.reason = hoursMove
	elseif anyUsed then
		out.reason = reason("in_line", strategy, false, usedCases)
	elseif most > 0 then
		out.reason = reason("few", strategy, false, most)
	end
	return out
end

local MOVED_CODES = { sold_within_day = true, sold = true, expired = true, share = true, price_less = true, price_more = true, hours_less = true, hours_more = true, gold_hour = true }
function L.Moved(code) return MOVED_CODES[code] == true end

-- The market's figures with the player's own where they moved them
-- (learn.rs `adjust`): { gold, sale, hours, goldHour, expected, moved },
-- and the reason. An action the market says loses gold stays exactly as
-- the market says (the reason "loses").
function L.Adjust(p, market)
	market = market or {}
	local gold = tonumber(market.gold)
	local a = { gold = gold, sale = tonumber(market.sale), hours = tonumber(market.hours), goldHour = tonumber(market.goldHour), moved = false }
	a.expected = gold and gold * (a.sale or L.UNKNOWN_SALE) or nil
	if gold and gold <= 0 then return a, reason("loses", p.strategy) end
	local function value(m) return m and m.used and m.value or nil end
	local sale = value(p.sale)
	if sale then a.sale = sale end
	local f = value(p.price)
	if f and gold then
		local base = gold
		if AUCTION[p.strategy] and tonumber(market.revenue) and market.revenue > 0 then base = market.revenue end
		a.gold = L.Round(gold - base * (1 - f))
	end
	local h = value(p.hours)
	if h and a.hours then a.hours = a.hours * h end
	local gh = value(p.goldHour)
	if gh then
		a.goldHour = L.Round(gh)
		local gm = tonumber(market.goldHour)
		if gold and gm and gm > 0 then a.gold = L.Round(gold * gh / gm) end
	end
	local s = AUCTION[p.strategy] and a.sale or tonumber(market.sale)
	a.expected = a.gold and a.gold * (s or L.UNKNOWN_SALE) or nil
	a.moved = L.Moved(p.reason.code)
	return a, p.reason
end

-- The rate of a kind of advice for the goal planner and the ranking:
-- { personal, adjusted, reason, text }. `kind` a strategy or a row's
-- kind; `key` the item (or source, or spell); `c` the character (the one
-- played by default).
function L.Rate(kind, key, market, c)
	local strategy = STRATEGIES[kind] and kind or KINDS[kind]
	if not strategy then return nil end
	local p = L.Personal(L.Cases(c), strategy, key, market, ns.Now())
	local a, r = L.Adjust(p, market)
	return { personal = p, adjusted = a, reason = r, text = L.Text(r) }
end

-- The ranking's chance of selling for a row (Home.lua H.Rate): the
-- player's own for the row's kind and item, shrunk toward `sale`; the row
-- keeps it with its reason (`o.learn`). Unchanged for a row the market
-- says loses gold, one of no auction kind, or without enough cases.
local function saleOf(o, sale)
	if type(o) ~= "table" then return sale end
	local strategy = strategyOf(o)
	if not (strategy and AUCTION[strategy] and (tonumber(o.gold) or 0) > 0) then return sale end
	local c = ns.Char and ns.Char()
	local cases = c and L.Cases(c)
	if not (cases and cases[1]) then return sale end
	local p = L.Personal(cases, strategy, o.item, { sale = sale }, ns.Now())
	local m = p.sale
	if not (m and m.used) then return sale end
	o.learn = { sale = m.value, cases = m.cases, reason = p.reason, text = L.Text(p.reason) }
	return m.value
end
function L.Sale(o, sale)
	local ok, v = pcall(saleOf, o, sale)
	if ok and type(v) == "number" then return v end
	if not ok and ns.RecordError then ns.RecordError(v) end
	return sale
end

-- ------------------------------------------------------------ tie-break

-- The rate if the chance of selling were at its upper bound (learn.rs
-- `upper_rate`). `row`: { rate, sale, cases }.
function L.UpperRate(row)
	local p, rate = tonumber(row.sale), tonumber(row.rate) or 0
	if not (p and p > 0 and p == p and p ~= math.huge) then return rate end
	p = math.min(p, 1)
	local sd = math.sqrt(p * (1 - p) / (L.SELL_N0 + (tonumber(row.cases) or 0) + 1))
	return rate * math.min(1, p + L.UCB_Z * sd) / p
end

-- The rows' order once near ties are broken (learn.rs `break_ties`):
-- `rows` in ranking order, each { rate, gold (what the market says it
-- brings), sale, cases }; the indices in the new order. A row the market
-- says loses gold keeps its place and nothing that earns moves under it.
function L.BreakTies(rows)
	local function earns(r)
		local rate = tonumber(r.rate) or 0
		return (tonumber(r.gold) or 0) > 0 and rate > 0 and rate ~= math.huge
	end
	local out, i, n = {}, 1, #rows
	while i <= n do
		if not earns(rows[i]) then
			out[#out + 1] = i
			i = i + 1
		else
			local floorRate = rows[i].rate * (1 - L.NEAR_TIE)
			local j = i + 1
			while j <= n and earns(rows[j]) and rows[j].rate >= floorRate do j = j + 1 end
			local run, upper = {}, {}
			for k = i, j - 1 do
				run[#run + 1] = k
				upper[k] = L.UpperRate(rows[k])
			end
			table.sort(run, function(a, b)
				if upper[a] ~= upper[b] then return upper[a] > upper[b] end
				return a < b
			end)
			for _, k in ipairs(run) do out[#out + 1] = k end
			i = j
		end
	end
	return out
end

-- The ranked opportunities (Home.lua H.Rank's list) with near ties
-- broken: a new list; a row moved up gets the reason (`o.learnTie`).
function L.BreakRanked(list)
	local rows = {}
	for k, o in ipairs(list or {}) do
		local l = type(o.learn) == "table" and o.learn or nil
		rows[k] = { rate = tonumber(o.rate) or 0, gold = tonumber(o.gold) or 0, sale = (l and l.sale) or tonumber(o.sale), cases = l and l.cases or 0 }
	end
	local out = {}
	for pos, k in ipairs(L.BreakTies(rows)) do
		local o = list[k]
		o.learnTie = pos < k and L.Text(reason("explore", strategyOf(o) or "sell")) or nil
		out[pos] = o
	end
	return out
end

-- ------------------------------------------------------------ the words

-- Whose auctions a reason speaks of: the item's, else the kind's.
local function subject(r)
	if r.item then return ns.T("di questo oggetto", "of this item") end
	if r.strategy == "sell" then return ns.T("di oggetti trovati o raccolti", "of goods you looted or gathered") end
	if r.strategy == "craft" then return ns.T("di oggetti creati da te", "of goods you crafted") end
	if r.strategy == "deal" then return ns.T("di occasioni comprate all'asta", "of bargains you bought") end
	if r.strategy == "resale" then return ns.T("di merce del mercante", "of goods bought from a merchant") end
	return ns.T("di questo oggetto", "of this item")
end

-- A percentage as a sentence says it: «il 12%», «l'80%» (the article
-- elided before uno, otto, undici, ottanta…), "12%" (learn.rs `percent`).
function L.Percent(p)
	p = tonumber(p) or 0
	if p == 1 or p == 11 or (p >= 11000 and p <= 11999) or tostring(p):sub(1, 1) == "8" then return string.format(ns.T("l'%d%%", "%d%%"), p) end
	return string.format(ns.T("il %d%%", "%d%%"), p)
end

-- A reason in words, in the language spoken (the engine's learn.rs
-- `reason_text` says the same). "" for "loses".
function L.Text(r)
	if type(r) ~= "table" then return "" end
	local code, n = r.code, r.n or 0
	local f = string.format
	local pct = L.Percent(r.pct)
	if code == "none" then return ns.T("nessun tuo risultato ancora: vale la stima del mercato", "no results of yours yet: the market's estimate holds") end
	if code == "few" then return f(ns.T("ancora pochi tuoi risultati (%d): vale la stima del mercato", "still few results of yours (%d): the market's estimate holds"), n) end
	if code == "in_line" then return f(ns.T("i tuoi ultimi %d risultati sono in linea con la stima del mercato", "your last %d results are in line with the market's estimate"), n) end
	if code == "sold_within_day" then return f(ns.T("perché le tue ultime %d aste %s sono state vendute entro un giorno", "because your last %d auctions %s sold within a day"), n, subject(r)) end
	if code == "sold" then return f(ns.T("perché le tue ultime %d aste %s sono state vendute", "because your last %d auctions %s sold"), n, subject(r)) end
	if code == "expired" then return f(ns.T("perché le tue ultime %d aste %s sono scadute", "because your last %d auctions %s expired"), n, subject(r)) end
	if code == "share" then return f(ns.T("perché %s delle tue ultime %d aste %s è stato venduto", "because %s of your last %d auctions %s sold"), pct, n, subject(r)) end
	if code == "price_less" or code == "price_more" then
		local less = code == "price_less"
		local s = r.strategy
		if AUCTION[s] then
			if less then return f(ns.T("perché le tue ultime %d vendite %s hanno reso %s in meno del previsto", "because your last %d sales %s fetched %s less than expected"), n, subject(r), pct) end
			return f(ns.T("perché le tue ultime %d vendite %s hanno reso %s in più del previsto", "because your last %d sales %s fetched %s more than expected"), n, subject(r), pct)
		elseif s == "vendor" then
			if less then return f(ns.T("perché i tuoi ultimi %d affari col mercante hanno reso %s in meno del previsto", "because your last %d vendor flips made %s less than expected"), n, pct) end
			return f(ns.T("perché i tuoi ultimi %d affari col mercante hanno reso %s in più del previsto", "because your last %d vendor flips made %s more than expected"), n, pct)
		elseif s == "service" then
			if less then return f(ns.T("perché i tuoi ultimi %d servizi di incantamento hanno reso %s in meno del previsto", "because your last %d enchanting services brought %s less than expected"), n, pct) end
			return f(ns.T("perché i tuoi ultimi %d servizi di incantamento hanno reso %s in più del previsto", "because your last %d enchanting services brought %s more than expected"), n, pct)
		elseif s == "disenchant" then
			if less then return f(ns.T("perché i tuoi ultimi %d disincantamenti hanno reso %s in meno del previsto", "because your last %d disenchants gave %s less than expected"), n, pct) end
			return f(ns.T("perché i tuoi ultimi %d disincantamenti hanno reso %s in più del previsto", "because your last %d disenchants gave %s more than expected"), n, pct)
		end
		if less then return f(ns.T("perché i tuoi ultimi %d risultati hanno reso %s in meno del previsto", "because your last %d results brought %s less than expected"), n, pct) end
		return f(ns.T("perché i tuoi ultimi %d risultati hanno reso %s in più del previsto", "because your last %d results brought %s more than expected"), n, pct)
	end
	if code == "hours_less" then return f(ns.T("perché le tue ultime %d vendite %s sono arrivate %s prima del previsto", "because your last %d sales %s came %s sooner than expected"), n, subject(r), pct) end
	if code == "hours_more" then return f(ns.T("perché le tue ultime %d vendite %s sono arrivate %s più tardi del previsto", "because your last %d sales %s came %s later than expected"), n, subject(r), pct) end
	if code == "gold_hour" then return f(ns.T("perché nelle tue ultime %d sessioni hai fatto %s l'ora", "because your last %d sessions made %s an hour"), n, ns.Coins(math.max(0, r.gold or 0))) end
	if code == "explore" then return ns.T("alla pari con quella sopra: ne hai pochi risultati, vale la pena provarla", "level with the one above: few results of yours, worth trying") end
	return ""
end

-- ------------------------------------------------------------ the hooks
-- Each is called once, through ns.Safe, by the module that records the
-- event: nothing here changes what that module keeps.

local function num(v) return tonumber(v) end

-- A step taken on the addon's advice (Recap.lua R.Acted): kept to tell
-- what an auction posted, or a session farmed, after it answers.
function L.Acted(o)
	if type(o) ~= "table" then return end
	local strategy = strategyOf(o)
	local s = strategy and store(ns.Char and ns.Char(), "a")
	if not s then return end
	local now = ns.Now()
	local keep = {}
	for _, a in ipairs(s.a) do
		if type(a) == "table" and (num(a.at) or 0) >= now - L.ACTED_DAYS * DAY then keep[#keep + 1] = a end
	end
	keep[#keep + 1] = { at = now, k = strategy, i = num(o.item), key = o.farm or (o.item and tostring(o.item)) or nil, g = num(o.gold) and L.Round(o.gold) or nil, h = num(o.hour) and L.Round(o.hour) or nil }
	while #keep > L.ACTED_MAX do table.remove(keep, 1) end
	s.a = keep
end

-- Where goods of `item` posted at `at` came from: the row acted on for
-- it (a craft, a bargain, a merchant's goods), else the newest of this
-- character's crafts of it and purchases of it (L.ORIGIN_DAYS): a
-- merchant's ("resale"), at auction ("deal"); else from the bags
-- ("sell").
function L.Origin(c, item, at)
	at = at or ns.Now()
	local s = store(c)
	local best, bestAt
	for _, a in ipairs(s and type(s.a) == "table" and s.a or {}) do
		if type(a) == "table" and num(a.i) == item and AUCTION[a.k] and (num(a.at) or 0) <= at and (not bestAt or a.at > bestAt) then best, bestAt = a.k, a.at end
	end
	if best then return best end
	local since = at - L.ORIGIN_DAYS * DAY
	local guid = c and c.guid
	local db = ns.db or {}
	local schematics = type(db.schematics) == "table" and db.schematics or {}
	for _, e in ipairs(type(db.produced) == "table" and db.produced or {}) do
		local sch = type(e) == "table" and schematics[e.s]
		local t = type(e) == "table" and num(e.at)
		if sch and num(sch.out) == item and (not e.c or e.c == guid) and t and t >= since and t <= at and (not bestAt or t > bestAt) then best, bestAt = "craft", t end
	end
	local log = type(db.purchases) == "table" and type(db.purchases.log) == "table" and db.purchases.log or {}
	for _, e in ipairs(log) do
		local t = type(e) == "table" and num(e.at)
		if t and num(e.i) == item and not e.de and (not e.c or e.c == guid) and t >= since and t <= at and (not bestAt or t > bestAt) then
			best, bestAt = e.v and "resale" or "deal", t
		end
	end
	return best or "sell"
end

-- What a unit of `item` posted was expected to fetch: the app's price for
-- it on the sell list, else the market's value here; and the minutes `qty`
-- of it were expected to take: the app's hours to sell, else the units
-- over the sales a day. nil where nothing says.
function L.Expected(item, qty)
	local unit, mins
	local lists = ns.Lists and ns.Lists() or {}
	for _, l in ipairs(type(lists.posts) == "table" and lists.posts or {}) do
		if type(l) == "table" and l.i == item and num(l.normal) and l.normal > 0 then unit = floor(l.normal) end
	end
	local _, market, sold
	if ns.GetPrice then _, market, sold = ns.GetPrice(item) end
	if not unit and num(market) and market > 0 then unit = floor(market) end
	local d = ns.AppData and ns.AppData()
	local sell = d and type(d.sell) == "table" and d.sell[item]
	if type(sell) == "table" and num(sell.t) and sell.t > 0 then
		mins = L.Round(sell.t * 60)
	elseif num(sold) and sold > 0 then
		mins = L.Round((num(qty) or 1) / sold * 1440)
	end
	if mins then mins = math.max(1, math.min(MINUTES_MAX, mins)) end
	return unit, mins
end

-- A post the game confirmed (Auctions.lua): what it was expected to fetch
-- and take, kept until it ends. `f`: the post's fields.
function L.OnPost(c, f)
	local item, at = num(f and f[2]), num(f and f[5])
	local s = item and at and store(c, "p")
	if not s then return end
	local unit, mins = L.Expected(item, f[3])
	s.p[at .. ":" .. item] = table.concat({ L.Origin(c, item, at), unit or "", mins or "" }, ":")
	local oldest = ns.Now() - L.POST_DAYS * DAY
	for k in pairs(s.p) do
		local t = num(tostring(k):match("^(%d+):"))
		if not t or t < oldest then s.p[k] = nil end
	end
end

-- An auction's end (Auctions.lua): a case, once per auction posted with
-- its expectation kept (L.OnPost). `id` the game's; `qty` the units the
-- end says (0: not said).
function L.OnEnd(c, id, _, qty, outcome, at)
	id = num(id)
	local s = store(c)
	if not (s and type(s.p) == "table" and id and id ~= 0 and ns.Auctions) then return end
	local post
	for _, p in ipairs(ns.Auctions.Posts(c)) do
		if p.id == id then post = p end
	end
	if not (post and post.item) then return end
	local k = post.at .. ":" .. post.item
	local pending = s.p[k]
	if not pending then return end
	s.p[k] = nil
	local kind, unit, mins = tostring(pending):match("^(%a+):(%-?%d*):(%d*)$")
	if not AUCTION[kind] then return end
	local units = (num(qty) and qty > 0) and qty or post.qty
	at = num(at) or ns.Now()
	return L.Record(c, {
		kind = kind, key = post.item, at = at, e = outcome,
		exp = num(unit) and unit * units or nil,
		got = (outcome == "s" and num(post.price)) and post.price * units or nil,
		mins = math.max(0, floor((at - post.at) / 60)), emins = num(mins), adv = num(post.advice),
	})
end

-- A vendor flip sold to a merchant (Vendor.lua): what the units were to
-- earn when bought (the newest purchase of them), what they made.
function L.OnFlip(entry)
	if type(entry) ~= "table" or not num(entry.i) then return end
	local c = ns.Char and ns.Char()
	local V = ns.Vendor
	local exp
	local log = V and V.DB and V.DB().log or {}
	for k = #log, 1, -1 do
		local b = log[k]
		if type(b) == "table" and b.e == "b" and b.i == entry.i and (not b.g or not entry.g or b.g == entry.g) and num(b.p) and num(b.n) and b.n > 0 then
			exp = L.Round(b.p / b.n * (num(entry.n) or 0))
			break
		end
	end
	return L.Record(c, { kind = "vendor", key = entry.i, at = num(entry.at) or ns.Now(), e = "d", exp = exp, got = num(entry.p) and L.Round(entry.p) or nil })
end

-- A farming session kept (Sessions.lua): its main source, what its loot
-- made at today's prices over its active minutes; what the row acted on
-- for that source said an hour makes.
function L.OnFarm(rec)
	local F, W = ns.Farming, ns.World
	if type(rec) ~= "table" or not (F and F.Loot and W and W.LootValue) then return end
	local main, most
	for key, text in pairs(type(rec.src) == "table" and rec.src or {}) do
		local n = type(text) == "table" and num(text.n) or (F.DecodeSource and F.DecodeSource(text).n) or 0
		if not most or n > most or (n == most and tostring(key) < tostring(main)) then main, most = key, n end
	end
	local mins = L.Round((num(rec.s) or 0) / 60)
	if not main or mins <= 0 then return end
	local value = W.LootValue(F.Loot(rec))
	if not num(value) then return end
	local kind = tostring(main):sub(1, 1) == "c" and "farm" or "gather"
	local exp
	local s = store(ns.Char and ns.Char())
	for _, a in ipairs(s and type(s.a) == "table" and s.a or {}) do
		if type(a) == "table" and a.key == main and ACTIVITY[a.k] and num(a.h) and (num(a.at) or 0) >= (num(rec.at) or 0) - 3600 and (num(a.at) or 0) <= (num(rec.e) or ns.Now()) then
			exp = L.Round(a.h * mins / 60)
		end
	end
	return L.Record(ns.Char and ns.Char(), { kind = kind, key = main, at = num(rec.e) or num(rec.at) or ns.Now(), e = "d", exp = exp, got = L.Round(value), mins = mins })
end

-- An enchanting service logged (Services.lua), before it joins the log:
-- what the addon said one brings (the player's fee, else the median of
-- the tips before it), what it brought (the tip, else the money). A
-- service the game did not confirm is no case.
function L.OnService(e)
	local S = ns.Services
	if type(e) ~= "table" or e.presumed or not S then return end
	local exp = (S.Fee and S.Fee(e.s)) or (S.TipMedian and S.TipMedian())
	local got = num(e.t) or num(e.m)
	if got == nil then return end
	return L.Record(ns.Char and ns.Char(), { kind = "service", key = num(e.s) or 0, at = num(e.at) or ns.Now(), e = "d", exp = exp, got = L.Round(got) })
end

-- A disenchant recorded (Disenchant.lua): what one of the item was
-- expected to give at today's prices, what came out at the same prices.
-- Nothing when a result has no price.
function L.OnDisenchant(itemID, got)
	local D = ns.Disenchant
	if not (D and D.UnitHere and num(itemID) and type(got) == "table") then return end
	local value = 0
	for id, units in pairs(got) do
		local unit = D.UnitHere(id)
		if not unit then return end
		value = value + unit * (num(units) or 0)
	end
	local advice = D.Advice and D.Advice(itemID)
	local exp = advice and advice.value and num(advice.value.de)
	return L.Record(ns.Char and ns.Char(), { kind = "disenchant", key = itemID, at = ns.Now(), e = "d", exp = exp, got = L.Round(value) })
end
