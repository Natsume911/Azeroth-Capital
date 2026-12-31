-- Azeroth Capital — what the addon remembers of the houses it scanned, so
-- it stands on its own without the desktop app. Per house and per item, a
-- record a day: the market value, the lowest price, the units on sale and
-- the units that went between two scans close together. From it: the
-- price an item usually sells for, its week, the market's move, an
-- estimate of the sales a day, the bargains of the house you are at and
-- the trades worth carrying to the other house.
--
-- Sales are an estimate. Two scans of the same house a few hours apart
-- show how many of the cheapest units went (bought, or taken down and
-- not put back cheaper); units listed in between and bought before the
-- second scan are not seen. The hours the pairs cover are kept, so a
-- figure always says how much it rests on, and so is their share of a
-- day's sales by the hours' rhythm (Guard.lua `G.RHYTHM`, the engine's
-- `RHYTHM`): an evening sells more than a morning, so units seen in the
-- evening are not a day's in proportion to the hours. A few hours watched
-- miss most of what sells once a day, so «none seen» never means «nobody
-- buys it»: what was seen is weighed against a starting figure (H.Sales).
-- The week is the website's (seven days and today); its rule, the median of the days, is
-- not: a few scans a day never cover half a day's sales, so the addon
-- adds every hour of the week together.

local _, ns = ...
local H = {}
ns.History = H

local DAY = 86400
H.KEEP_DAYS = 8       -- days kept per house: a week to compare, and today
H.MAX_AGE = 8         -- days: an older record says nothing of today
H.PAIR_HOURS = 6      -- two scans further apart tell nothing about sales
H.MIN_DAYS = 3        -- days of prices before a usual price is said
H.MIN_HOURS = 4       -- hours of scan pairs before sales count as seen
H.FLAT = 0.03         -- a move within ±3 % is flat
-- The app's own rules (capital-core trading.rs and cross.rs), so both
-- say the same. `profit`: the least a unit must earn (the bargains'
-- `min_profit_per_unit`; the merchant resales and the gear to
-- disenchant keep it too). `least`: the capital whose share (`discount`)
-- a bargain line earns at the least (trading.rs `LEAST_LINE_CAPITAL`).
H.DEAL = { discount = 0.20, sold = 5, share = 0.25, keep = 0.98, profit = 1, least = 500 }
H.CARRY = { margin = 0.10, sold = 0.5, share = 0.10, days = 3, profit = 5000, age = DAY }

-- What an item sells by the auctions on sale in one scan: the usual units a
-- day, and the chance that at least one sells within two days. Measured on
-- the project's own hourly collection of 36 houses (docs/MARKET-DATA.md,
-- "What sells, by the auctions on sale"): one auction, 2 to 4, 5 to 9, 10 to
-- 24, 25 to 59, 60 to 149, more. `hours`: how many hours of an average day's
-- sales the figure weighs against what the scans saw (4 gave the figures
-- closest to the real sales).
H.LISTED = {
	upTo = { 1, 4, 9, 24, 59, 149 },
	faction = { day = { 0.5, 1, 2.6, 6.5, 19, 120, 1100 }, chance = { 0.57, 0.72, 0.85, 0.93, 0.965, 0.98, 0.99 } },
	neutral = { day = { 0.3, 0.55, 2.2, 9, 80, 300, 1200 }, chance = { 0.43, 0.62, 0.77, 0.87, 0.96, 0.99, 0.99 } },
	hours = 4,
}
-- The same weight for the sales of the starting prices (Pack.lua): a whole
-- day's, they were measured over a week of that very item at that house.
H.PACK_HOURS = 24
-- Sales that rest on the number of auctions alone count for half in a
-- bargain or a trade to carry: of the items the table puts at five a day
-- one in two really sells five, of those at ten or more four in five.
H.LISTED_BARGAIN = 0.5

local function now() return ns.Now() end
local function today(at) return math.floor((at or now()) / DAY) end

-- ------------------------------------------------------------- storage
--
-- db.history[market] = {
--   day = the last day pruned,
--   hours = { [day] = hours covered by scan pairs },
--   weight = { [day] = the same hours weighed by the rhythm of the day
--     (H.RhythmHours: 24 for a whole day); a day without it counts its
--     hours },
--   items = { [itemID] = "day:mv:min:qty:gone;day:mv:min:qty:gone;…" },
--   variants = { [itemID] = { [variant] = "day:mv:min:qty:0;…" } },
-- }
-- One string per item keeps the saved file small; it is read on demand.
-- A piece of gear with a random suffix also has each variant's days (the
-- scan's `variants`), so it has a usual price of its own; what went
-- between two scans is the item's only (0 for a variant).

local function house(market, create)
	local db = ns.db
	if not db or type(market) ~= "string" then return nil end
	if type(db.history) ~= "table" then
		if not create then return nil end
		db.history = {}
	end
	local h = db.history[market]
	if type(h) ~= "table" or type(h.items) ~= "table" then
		if not create then return nil end
		h = { day = 0, hours = {}, items = {} }
		db.history[market] = h
	end
	if type(h.hours) ~= "table" then h.hours = {} end
	return h
end

-- The days of an item, oldest first: { { day, mv, min, qty, gone }, … }.
local function parse(s)
	local out = {}
	if type(s) ~= "string" then return out end
	for d, mv, min, qty, gone in s:gmatch("(%d+):(%d+):(%d+):(%d+):(%d+)") do
		out[#out + 1] = { tonumber(d), tonumber(mv), tonumber(min), tonumber(qty), tonumber(gone) }
	end
	table.sort(out, function(a, b) return a[1] < b[1] end)
	return out
end
H.Parse = parse

local function join(days, oldest)
	local parts = {}
	for _, e in ipairs(days) do
		if e[1] >= oldest then
			parts[#parts + 1] = string.format("%d:%d:%d:%d:%d", e[1], e[2], e[3], e[4], e[5])
		end
	end
	return #parts > 0 and table.concat(parts, ";") or nil
end

-- A scan touches every item it saw: reading each string whole into
-- tables, sorting and writing it again made garbage by the tens of
-- megabytes. A string as join writes it (each day once, oldest first)
-- changes only at its ends: the days older than a week go from the
-- front, today's is replaced or added at the back. shape() walks it once
-- without building its days: where the first day on or after `oldest`
-- starts (nil when none is), where the last day starts, and that day.
-- nil for any other string (days out of order, a stray character): the
-- full parse and join decide it, as they always did. Every string is
-- written with %d: a number left as it stands reads as the same number.
local function shape(s, oldest)
	if type(s) ~= "string" then return nil end
	local pos, len, prev, keep = 1, #s, nil, nil
	while true do
		local _, stop, d = s:find("^(%d+):%d+:%d+:%d+:%d+", pos)
		if not stop then return nil end
		d = tonumber(d)
		if prev and d <= prev then return nil end
		if not keep and d >= oldest then keep = pos end
		if stop == len then return keep, pos, d end
		if s:byte(stop + 1) ~= 59 then return nil end -- ";"
		prev, pos = d, stop + 2
	end
end

local ENTRY = "%d:%d:%d:%d:%d"
local AFTER, BEHIND = "%s" .. ENTRY, "%s;" .. ENTRY

-- The item's string with today's figures: the day's latest prices, what
-- went added up (no prices: an item sold out since the previous scan).
-- The same string parse, sort and join give, without them when it can.
local function withDay(s, day, oldest, mv, min, qty, gone)
	if s == nil then return string.format(ENTRY, day, mv or 0, min or 0, qty or 0, gone) end
	local keep, at, last = shape(s, oldest)
	if at then
		if last == day then
			local lgone
			if qty then
				lgone = s:match("^%d+:%d+:%d+:%d+:(%d+)$", at)
			else
				local _, lmv, lmin, lqty
				_, lmv, lmin, lqty, lgone = s:match("^(%d+):(%d+):(%d+):(%d+):(%d+)$", at)
				mv, min, qty = tonumber(lmv), tonumber(lmin), tonumber(lqty)
			end
			return string.format(AFTER, s:sub(keep, at - 1), day, mv, min, qty, tonumber(lgone) + gone)
		end
		if not keep then return string.format(ENTRY, day, mv or 0, min or 0, qty or 0, gone) end
		return string.format(BEHIND, keep == 1 and s or s:sub(keep), day, mv or 0, min or 0, qty or 0, gone)
	end
	local days = parse(s)
	local e = days[#days]
	if e and e[1] == day then
		if qty then e[2], e[3], e[4] = mv, min, qty end
		e[5] = e[5] + gone
	else
		days[#days + 1] = { day, mv or 0, min or 0, qty or 0, gone }
	end
	return join(days, oldest)
end

-- The item's string once the days older than a week go: the same string
-- when nothing goes, false when every day goes.
local function pruned(s, oldest)
	local keep, at, last = shape(s, oldest)
	if at then
		if last < oldest then return false end
		return keep > 1 and s:sub(keep) or s
	end
	local days = parse(s)
	if #days == 0 or days[#days][1] < oldest then return false end
	if days[1][1] < oldest then return join(days, oldest) or false end
	return s
end

-- ------------------------------------------------------- sales between scans

-- Units of a scanned item at prices up to `limit`, and the highest price
-- the scan kept for it (math.huge when it kept every unit).
local function unitsUpTo(p, limit)
	local flat = type(p) == "table" and p[5]
	if type(flat) ~= "table" then return 0 end
	local n = 0
	for k = 1, #flat - 1, 2 do
		if flat[k] <= limit then n = n + flat[k + 1] end
	end
	return n
end
local function top(p)
	local flat = type(p) == "table" and p[5]
	if type(flat) ~= "table" or #flat < 2 then return 0 end
	local kept = 0
	for k = 2, #flat, 2 do kept = kept + flat[k] end
	if kept >= (tonumber(p[2]) or 0) then return math.huge end
	return flat[#flat - 1]
end

-- Units gone from the cheapest prices between two scans of one house:
-- what was on sale up to the price both scans still see, then minus what
-- is on sale there now. A seller who takes his units down and puts them
-- back cheaper moves nothing; new cheap units make it count less, never
-- more. { [itemID] = units }.
-- `pause`, when given, is called now and then (H.Prepare).
function H.Gone(before, after, pause)
	local out, n = {}, 0
	for id, a in pairs(type(before) == "table" and before or {}) do
		local b = after and after[id]
		local limit = math.min(top(a), b and top(b) or math.huge)
		if limit > 0 then
			local gone = unitsUpTo(a, limit) - (b and unitsUpTo(b, limit) or 0)
			if gone > 0 then out[id] = gone end
		end
		n = n + 1
		if pause and n % 32 == 0 then pause() end
	end
	return out
end

-- The hours between two moments weighed by the hours' rhythm (UTC): 24
-- for a whole day, more for an evening than for as long a morning. The
-- engine's `rhythm_share` times 24 (fixtures/parity.lua's `rhythm_hours`).
function H.RhythmHours(from, to)
	local rhythm = ns.Guard and ns.Guard.RHYTHM
	from, to = tonumber(from), tonumber(to)
	if not (rhythm and from and to) or to <= from then return 0 end
	local sum, t = 0, from
	while t < to do
		local stop = math.min((math.floor(t / 3600) + 1) * 3600, to)
		sum = sum + (stop - t) * rhythm[math.floor((t % DAY) / 3600)]
		t = stop
	end
	return sum / 3600
end

-- ------------------------------------------------------------- recording

-- How many times this session each house's record was written: what is
-- worked out from a record is kept until it is written again.
local stamps = setmetatable({}, { __mode = "k" })

-- A finished scan in its house's record, worked out without writing it:
-- Scan.lua spreads this over frames (`pause`, when given, is called now
-- and then and may wait for the next frame), then H.Commit writes it
-- all in one go, so the record is never seen, or left, half written.
-- `previous` is the last scan of the same house before it, if any.
function H.Prepare(scan, previous, pause)
	if type(scan) ~= "table" or type(scan.items) ~= "table" then return nil end
	local market = scan.market
	if not ns.db or type(market) ~= "string" then return nil end
	local h = house(market)
	local items = h and h.items or {}
	local day = today(scan.at)
	local oldest = day - H.KEEP_DAYS + 1
	local gap = previous and previous.market == market and ((tonumber(scan.at) or 0) - (tonumber(previous.at) or 0)) / 3600
	local pair = gap and gap > 0 and gap <= H.PAIR_HOURS or false
	local weight = pair and H.RhythmHours(previous.at, scan.at) or 0
	local gone = pair and H.Gone(previous.items, scan.items, pause) or {}
	-- { [itemID] = its new string, or false when it goes }.
	local out, n = {}, 0
	for id, p in pairs(scan.items) do
		if type(p) == "table" and tonumber(p[1]) then
			out[id] = withDay(items[id], day, oldest, math.floor(tonumber(p[4]) or p[1]), math.floor(p[1]), math.floor(tonumber(p[2]) or 0), gone[id] or 0)
		end
		n = n + 1
		if pause and n % 16 == 0 then pause() end
	end
	-- Sold out since the previous scan: the units went, the prices are
	-- not known today.
	for id, units in pairs(gone) do
		if not scan.items[id] then out[id] = withDay(items[id], day, oldest, nil, nil, nil, units) end
		n = n + 1
		if pause and n % 16 == 0 then pause() end
	end
	-- Once a day, what is older than a week goes (today's strings already
	-- start within the week).
	if h and h.day ~= day then
		for id, s in pairs(items) do
			if out[id] == nil then
				local kept = pruned(s, oldest)
				if kept ~= s then out[id] = kept end
			end
			n = n + 1
			if pause and n % 32 == 0 then pause() end
		end
	end
	-- Each variant of gear the scan saw: today's figures; the others, once
	-- a day, without the days older than a week.
	-- { [itemID] = { [variant] = its new string, or false when it goes } }.
	local vout = {}
	local had = h and type(h.variants) == "table" and h.variants or {}
	local parseVariant = ns.Scan and ns.Scan.ParseVariant
	for id, row in pairs(parseVariant and type(scan.variants) == "table" and scan.variants or {}) do
		local before = type(had[id]) == "table" and had[id] or nil
		for variant, text in pairs(type(row) == "table" and row or {}) do
			local min, qty, _, mv = parseVariant(text)
			if min then
				vout[id] = vout[id] or {}
				vout[id][variant] = withDay(before and before[variant], day, oldest, math.floor(mv or min), math.floor(min), math.floor(qty or 0), 0)
			end
			n = n + 1
			if pause and n % 16 == 0 then pause() end
		end
	end
	if h and h.day ~= day then
		for id, row in pairs(had) do
			for variant, s in pairs(type(row) == "table" and row or {}) do
				if not (vout[id] and vout[id][variant] ~= nil) then
					local kept = pruned(s, oldest)
					if kept ~= s then
						vout[id] = vout[id] or {}
						vout[id][variant] = kept
					end
				end
				n = n + 1
				if pause and n % 32 == 0 then pause() end
			end
		end
	end
	return {
		scan = scan, previous = previous, market = market, today = day, oldest = oldest, pair = pair, gap = gap, weight = weight, out = out, vout = vout,
		-- The record as it was read, to tell whether it changed since.
		h = h, items = h and h.items, day = h and h.day, stamp = h and stamps[h],
	}
end

-- Writes what H.Prepare worked out. A record written meanwhile by
-- another way (H.Record) is worked out again first, in one go.
function H.Commit(c)
	local h = house(c.market)
	if h ~= c.h or (h and (h.items ~= c.items or h.day ~= c.day or stamps[h] ~= c.stamp)) then
		return H.Record(c.scan, c.previous)
	end
	h = h or house(c.market, true)
	if not h then return end
	local day, oldest = c.today, c.oldest
	if c.pair then
		-- A day begun before the weights counts its earlier hours as they are.
		if type(h.weight) ~= "table" then h.weight = {} end
		h.weight[day] = (h.weight[day] or h.hours[day] or 0) + (c.weight or c.gap)
		h.hours[day] = (h.hours[day] or 0) + c.gap
	end
	local items = h.items
	for id, s in pairs(c.out) do items[id] = s or nil end
	if next(c.vout or {}) then
		if type(h.variants) ~= "table" then h.variants = {} end
		for id, row in pairs(c.vout) do
			local t = type(h.variants[id]) == "table" and h.variants[id] or {}
			for variant, s in pairs(row) do t[variant] = s or nil end
			h.variants[id] = next(t) and t or nil
		end
	end
	if h.day ~= day then
		h.day = day
		for d in pairs(h.hours) do
			if d < oldest then h.hours[d] = nil end
		end
		for d in pairs(type(h.weight) == "table" and h.weight or {}) do
			if d < oldest then h.weight[d] = nil end
		end
	end
	-- A house not scanned for a week is forgotten.
	for m, other in pairs(ns.db.history) do
		if m ~= c.market and (type(other) ~= "table" or (tonumber(other.day) or 0) < oldest) then
			ns.db.history[m] = nil
		end
	end
	stamps[h] = (stamps[h] or 0) + 1
	if c.pair then H.CountUndercuts(c.market, c.previous.items, c.scan.items) end
end

-- Records a finished scan at once; `previous` is the last scan of the
-- same house before it, if any.
function H.Record(scan, previous)
	local c = H.Prepare(scan, previous)
	if c then H.Commit(c) end
end

-- ------------------------------------------------------------ undercuts
-- How often the lowest price of the items the player sells or makes falls
-- between two scans of a house close together: db.under[market][item] =
-- "pairs:falls", 300 items at most. The app reads how often an item is
-- undercut from it where it has no hourly prices of its own.
H.UNDER_MAX = 300

local function watched()
	local out = {}
	local lists = ns.Lists and ns.Lists() or {}
	for _, l in ipairs(lists.posts or {}) do out[l.i] = true end
	for _, l in ipairs(lists.crafts or {}) do
		local s = l.spell and ns.db.schematics and ns.db.schematics[l.spell]
		if s and s.out then out[s.out] = true end
	end
	local c = ns.Char and ns.Char()
	for _, a in ipairs(c and c.auctions or {}) do if a.i then out[a.i] = true end end
	return out
end

function H.CountUndercuts(market, before, after)
	if type(market) ~= "string" or type(before) ~= "table" or type(after) ~= "table" then return end
	if type(ns.db.under) ~= "table" then ns.db.under = {} end
	if type(ns.db.under[market]) ~= "table" then ns.db.under[market] = {} end
	local u = ns.db.under[market]
	local n = 0
	for _ in pairs(u) do n = n + 1 end
	for id in pairs(watched()) do
		local a, b = before[id], after[id]
		local x, y = type(a) == "table" and tonumber(a[1]), type(b) == "table" and tonumber(b[1])
		if x and y and (u[id] or n < H.UNDER_MAX) then
			if not u[id] then n = n + 1 end
			local pairs_, falls = (u[id] or "0:0"):match("(%d+):(%d+)")
			pairs_, falls = (tonumber(pairs_) or 0) + 1, (tonumber(falls) or 0) + (y < x and 1 or 0)
			u[id] = pairs_ .. ":" .. falls
		end
	end
end

-- ---------------------------------------------------------------- reading

-- The market whose figures to use: the house the player is at, or the
-- one named.
local function marketOf(market)
	if market then return market end
	return ns.Scan and ns.Scan.Market and ns.Scan.Market() or nil
end

local function median(values)
	if #values == 0 then return nil end
	table.sort(values)
	local m = math.floor((#values + 1) / 2)
	if #values % 2 == 1 then return values[m] end
	return math.floor((values[m] + values[m + 1]) / 2 + 0.5)
end

-- The item's days at a house (oldest first), or an empty list.
function H.Days(itemID, market)
	local h = house(marketOf(market))
	return parse(h and itemID and h.items[itemID])
end

-- --------------------------------------------------------- price levels
-- The hotfixes that moved prices overnight (HotfixData.lua, written from
-- data/hotfixes.json): twice the herbs a node, and herbs and what is made
-- of them at half the price in a night. The app's rule (capital-core
-- hotfix.rs; fixtures/parity.lua `regime`): an item a hotfix moved starts
-- a new price level the day after the hotfix (the day itself mixes the
-- two levels); the days before do not count toward its usual price, and
-- until three days exist since, it has none.

-- The game's class and subclass of an item (GetItemInfoInstant); nil
-- while the client does not know it.
local function itemClass(id)
	local info = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
	if not info then return nil end
	local ok, _, _, _, _, _, class, subclass = pcall(info, id)
	if ok and class then return class, subclass end
	return nil
end

local function names(g, id, class, subclass)
	if g.items and g.items[id] then return true end
	if not g.class or (g.except and g.except[id]) or class ~= g.class then return false end
	return g.subclass == nil or subclass == g.subclass
end

-- Each item's changes of level, oldest first, in every region (kept once
-- its class is known; most items share the one empty list).
local NONE = {}
local levels = {}
local function changesOf(id)
	local list = levels[id]
	if list then return list end
	local data = ns.HotfixData
	if type(data) ~= "table" or not id then return NONE end
	local class, subclass = itemClass(id)
	list = {}
	for _, h in ipairs(data) do
		for _, g in ipairs(h.groups or {}) do
			if names(g, id, class, subclass) then
				list[#list + 1] = { day = h.day, from = h.day + 1, note = g.note, regions = h.regions, source = h.source }
				break
			end
		end
	end
	table.sort(list, function(a, b) return a.day < b.day end)
	if #list == 0 then list = NONE end
	if class then levels[id] = list end
	return list
end

local function regionOf(market)
	return type(market) == "string" and market:match("^(%a+)/") or nil
end

-- The first day counted at `region` on `day`, and the change.
local function fromDay(id, region, day)
	local list = changesOf(id)
	for k = #list, 1, -1 do
		local c = list[k]
		if c.day <= day and (not region or not c.regions or c.regions[region]) then return c.from, c end
	end
	return nil
end

-- The first day of an item's price level at a house today (nil: no hotfix
-- moved it), and the change: { day, from, note = { it, en }, source }.
function H.LevelFrom(itemID, market)
	if not itemID then return nil end
	return fromDay(itemID, regionOf(marketOf(market)), today())
end

local MONTHS = {
	{ "gen", "Jan" }, { "feb", "Feb" }, { "mar", "Mar" }, { "apr", "Apr" }, { "mag", "May" }, { "giu", "Jun" },
	{ "lug", "Jul" }, { "ago", "Aug" }, { "set", "Sep" }, { "ott", "Oct" }, { "nov", "Nov" }, { "dic", "Dec" },
}

-- The day of the month and the month of a day number (days since
-- 1970-01-01, UTC).
local function civil(d)
	local z = d + 719468
	local era = math.floor(z / 146097)
	local doe = z - era * 146097
	local yoe = math.floor((doe - math.floor(doe / 1460) + math.floor(doe / 36524) - math.floor(doe / 146096)) / 365)
	local doy = doe - (365 * yoe + math.floor(yoe / 4) - math.floor(yoe / 100))
	local mp = math.floor((5 * doy + 2) / 153)
	local day = doy - math.floor((153 * mp + 2) / 5) + 1
	return day, mp < 10 and mp + 3 or mp - 9
end

-- «22 dic» / «22 Dec» for a day number, and whether Italian elides the
-- article before it («dall'11 dic», «dell'8 dic»).
function H.DayText(d)
	local day, m = civil(d)
	return day .. " " .. ns.T(MONTHS[m][1], MONTHS[m][2]), day == 8 or day == 11
end

-- What the player reads beside the item's price: "New price level since
-- 17 Dec (game update: twice the herbs per node)" (the app's words, hotfix.rs
-- `note_text`; in Italian "dall'11 dic").
function H.NoteText(c)
	local day, m = civil(c.day)
	local since = ns.T((day == 8 or day == 11) and "dall'" or "dal ", "since ")
	return string.format(ns.T("Nuovo livello di prezzo %s%d %s (aggiornamento del gioco: %s)", "New price level %s%d %s (game update: %s)"), since, day, ns.T(MONTHS[m][1], MONTHS[m][2]), ns.T(c.note[1], c.note[2]))
end

-- The line for an item whose level started within the week its usual
-- price looks back at; nil otherwise.
function H.LevelNote(itemID, market)
	local from, c = H.LevelFrom(itemID, market)
	if not from or today() >= from + 7 then return nil end
	return H.NoteText(c)
end

-- The first day whose figures still say something of today: a house last
-- scanned two weeks ago has no usual price and no sales a day.
local function oldestDay() return today() - H.MAX_AGE end

-- The starting price of an item at a house (Pack.lua): price, sales a day
-- and its date; nil without the pack, past its thirty days, and for an item
-- whose price level a hotfix moved after most of the days it rests on.
local function packOf(itemID, market)
	local P = ns.Pack
	if not (P and P.Price and itemID and market) then return nil end
	return P.Price(itemID, market)
end
-- Moves when the starting prices are loaded or run out: what is kept of a
-- pass is worked out again.
local function packStamp() return ns.Pack and ns.Pack.Stamp and ns.Pack.Stamp() or 0 end

-- H.Usual and H.Sold are asked item by item, hundreds of times by one list,
-- and the passes below read every item of a house (25 000). Parsing a
-- string into tables twice for each is seconds and hundreds of megabytes
-- over a house: read() takes an item's string in one pass instead:
-- how many days, the usual price (H.Usual's), the units gone (H.Sold's
-- sum), and its last two days in the string's order (day, value, units
-- on sale), with whether that order is the days' own (each after the one
-- before, as join writes them). The values and the units on sale are read
-- from their digits where they stand: a string for each made a quarter of
-- a million strings of garbage a pass (the days and the units gone are a
-- few numbers seen again and again, and the game keeps one string of each).
local byte = string.byte
local function number(s, from, to)
	local v = 0
	for k = from, to do v = v * 10 + byte(s, k) - 48 end
	return v
end
local values, valuesN = {}, 0
-- `first`: the first day the usual price counts (H.LevelFrom), if any. Days
-- too old to say anything of today (H.MAX_AGE) count for neither the usual
-- price nor the units gone.
local function read(s, first)
	local days, n, gone, ordered, oldest = 0, 0, 0, true, oldestDay()
	local d1, m1, a1, b1, d0, m0, a0, b0
	if type(s) == "string" then
		for d, from, to, qFrom, qTo, g in s:gmatch("(%d+):()%d+():%d+:()%d+():(%d+)") do
			d = tonumber(d)
			local mv = number(s, from, to - 1)
			if d1 and d <= d1 then ordered = false end
			d0, m0, a0, b0, d1, m1, a1, b1 = d1, m1, a1, b1, d, mv, qFrom, qTo
			days = days + 1
			if d >= oldest then
				if mv > 0 and (not first or d >= first) then n = n + 1 values[n] = mv end
				gone = gone + tonumber(g)
			end
		end
	end
	for k = n + 1, valuesN do values[k] = nil end
	valuesN = n
	local usual = n >= H.MIN_DAYS and median(values) or nil
	return days, usual, gone, ordered, d1, m1, a1 and number(s, a1, b1 - 1), d0, m0, a0 and number(s, a0, b0 - 1)
end

-- What a string says of its item, kept until the day turns (a string never
-- changes: a new day of the item is a new string): the usual price of its
-- own days (nil with too few) and the units gone.
local OWN_MAX = 4000
local own = { day = nil, n = 0, by = {} }
local function ownOf(s, first)
	if type(s) ~= "string" then return nil, 0 end
	local day = today()
	if own.day ~= day or own.n >= OWN_MAX then own.day, own.n, own.by = day, 0, {} end
	local e = own.by[s]
	if not e or e.first ~= first then
		if not e then own.n = own.n + 1 end
		local _, usual, gone = read(s, first)
		e = { first = first, usual = usual, gone = gone }
		own.by[s] = e
	end
	return e.usual, e.gone
end

-- What the item usually sold for at the house over the past week: the
-- median of its daily market values, once there are three days of them
-- (eight days old at most); for an item a hotfix moved, of its days since
-- (H.LevelFrom). Else the starting price shipped with the addon. Second
-- value: "own" (this account's scans) or "pack" (a price up to thirty days
-- old: a cap, never the only reason to buy).
function H.Usual(itemID, market)
	market = marketOf(market)
	local h = house(market)
	local usual = itemID and h and ownOf(h.items[itemID], (H.LevelFrom(itemID, market))) or nil
	if usual then return usual, "own" end
	local price = packOf(itemID, market)
	if price then return price, "pack" end
	return nil
end

-- Whether the item is a piece of gear sold in versions ("of the …") at
-- the house: its last scan (`scan`), or the week before it, saw one. Its
-- prices as an item are then those of every version together: the
-- cheapest is some version nobody wants, the usual one another's. Nothing
-- is advised on them to sell again (only H.VariantUsual and
-- G.VariantAsk tell a version's own).
function H.Versions(itemID, market, scan)
	market = marketOf(market)
	scan = scan or (ns.Scan and ns.Scan.ForHouse and ns.Scan.ForHouse(market))
	if scan and type(scan.variants) == "table" and scan.variants[itemID] then return true end
	local h = house(market)
	return h and type(h.variants) == "table" and h.variants[itemID] ~= nil or false
end

-- What a variant of a piece of gear (ns.VariantFromLink's) usually sold
-- for at the house over the past week: the median of its own daily
-- market values, once there are three days of them. Other variants are
-- no reference.
function H.VariantUsual(itemID, variant, market)
	local h = house(marketOf(market))
	local row = h and type(h.variants) == "table" and h.variants[itemID]
	local days = parse(type(row) == "table" and row[variant] or nil)
	local from, oldest = H.LevelFrom(itemID, market), oldestDay()
	local values = {}
	for _, e in ipairs(days) do
		if e[2] > 0 and e[1] >= oldest and (not from or e[1] >= from) then values[#values + 1] = e[2] end
	end
	if #values < H.MIN_DAYS then return nil end
	return median(values)
end

-- Its daily market values, oldest first, for a chart (at least two).
function H.Week(itemID, market)
	local values = {}
	for _, e in ipairs(H.Days(itemID, market)) do
		if e[2] > 0 then values[#values + 1] = e[2] end
	end
	return #values >= 2 and values or nil
end

-- The change of its market value since the day before it was last seen,
-- in per cent.
function H.Change(itemID, market)
	local days = H.Days(itemID, market)
	local last, before = days[#days], days[#days - 1]
	if not (last and before) or last[2] <= 0 or before[2] <= 0 then return nil end
	return (last[2] - before[2]) / before[2] * 100
end

-- The hours of scan pairs of a record over its days eight days old at most,
-- and the same hours weighed by the rhythm of the day (24 a whole day's
-- sales), the days before the weights by their hours; added in the hours'
-- order (the figures stay the same to the last digit whichever pass asks).
local function hoursOf(h)
	local hours, oldest = 0, oldestDay()
	for d, v in pairs(h and h.hours or {}) do
		if d >= oldest then hours = hours + v end
	end
	return hours
end
local function weightOf(h)
	local w, sum, oldest = type(h) == "table" and type(h.weight) == "table" and h.weight or {}, 0, oldestDay()
	for d, v in pairs(h and h.hours or {}) do
		if d >= oldest then sum = sum + (w[d] or v) end
	end
	return sum
end

-- ------------------------------------------------------------ what sells
-- «None seen selling» is not «nobody buys it»: two scans a few hours apart
-- see nothing go of most items that sell once a day. The units seen are
-- weighed against a starting figure, by the hours watched:
--
--   (units seen + start × K / 24) / (hours watched + K) × 24
--
-- the hours weighed by the rhythm of the day. The start is the sales a day
-- of the starting prices (Pack.lua, K = H.PACK_HOURS), else what an item
-- with as many auctions on sale usually sells (H.LISTED). The more hours
-- are watched, the less the start weighs. Never 0.

-- The usual units a day and the chance one sells within two days, for so
-- many auctions on sale; nil with none.
local function listed(auctions, neutral)
	auctions = tonumber(auctions) or 0
	if auctions < 1 then return nil end
	local t, k = H.LISTED, 1
	while t.upTo[k] and auctions > t.upTo[k] do k = k + 1 end
	local c = neutral and t.neutral or t.faction
	return c.day[k], c.chance[k]
end

-- Units a day, and what the figure rests on: "scans" (what was seen
-- outweighs the start), "pack" or "listed"; then the start and its chance.
-- `gone` units seen going in `weight` weighed hours (`hours` as they are),
-- `auctions` on sale at the last scan, `sold` the pack's sales a day. An
-- item not on sale now with nothing seen going: nil.
local function mixed(gone, hours, weight, auctions, sold, neutral)
	local start, chance, k = sold, nil, H.PACK_HOURS
	if not start then
		k = H.LISTED.hours
		start, chance = listed(auctions, neutral)
		-- Sold out at the last scan: what was seen going, tempered as one
		-- auction is.
		if not start and gone > 0 then start, chance = listed(1, neutral) end
		if not start then return nil end
	end
	local day = (gone + start * k / 24) / (weight + k) * 24
	if hours >= H.MIN_HOURS and weight >= k then return day, "scans", start, chance end
	return day, sold and "pack" or "listed", start, chance
end

-- The chance (0 to 1) that at least one sells within two days, from the
-- units a day: the table's own at its own figure, moving with it (odds in
-- proportion); without the table 2 × day / (1 + 2 × day), which on the
-- project's data is within a few points of what sold.
local function chanceOf(day, start, chance)
	local odds = chance and start and chance / (1 - chance) * day / start or 2 * day
	return odds / (1 + odds)
end

-- The house's last scan and whether it is Blackwater's: what a pass over
-- many items reads once.
local function atHouse(market)
	local scan = ns.Scan and ns.Scan.ForHouse and ns.Scan.ForHouse(market)
	return scan and scan.items or {}, type(market) == "string" and market:match("neutral$") ~= nil
end

-- What the app measured at this house (not its estimate for the region),
-- while its advice stands aside for the player's own scan (Market.lua
-- ns.AppAside): sales a day do not age as prices do, and a measure of some
-- days ago says more than a starting figure. nil otherwise.
local MEASURED = { observed = true, house = true, inferred = true }
local function measured(itemID, market)
	local d = ns.AppAside and ns.AppAside() and ns.AppFile()
	if not (d and d.market == market and type(d.sales) == "table" and MEASURED[d.sales.from]) then return nil end
	local p = d.prices[itemID]
	local sold = type(p) == "table" and tonumber(p[3]) or 0
	return sold > 0 and sold / 10 or nil
end

local function salesOf(itemID, market)
	market = marketOf(market)
	if not (itemID and market) then return nil end
	local h = house(market)
	local _, gone = ownOf(h and h.items[itemID], fromDay(itemID, regionOf(market), today()))
	local on, neutral = atHouse(market)
	local p = on[itemID]
	local _, sold = packOf(itemID, market)
	local app = measured(itemID, market)
	local hours = hoursOf(h)
	local day, from, start, chance = mixed(gone, hours, weightOf(h), type(p) == "table" and p[3], app or sold, neutral)
	return day, hours, app and from == "pack" and "app" or from, start, chance
end

-- What an item sells at a house: { day = units a day, chance = the chance
-- (0 to 1) that one sells within two days, basis = "seen" (the hours
-- watched outweigh the starting figure) or "about" (it rests on the number
-- of auctions on sale or on the starting prices: words say "about"), hours =
-- the hours watched, from = "scans", "pack", "listed" or "app" (measured by
-- the app, some days ago) }. nil when nothing
-- tells: never on sale at the last scan, never seen going, not in the pack.
function H.Sales(itemID, market)
	local day, hours, from, start, chance = salesOf(itemID, market)
	if not day then return nil end
	return { day = day, chance = chanceOf(day, start, chance), basis = from == "scans" and "seen" or "about", hours = hours, from = from }
end

-- Its units a day alone (nil when unknown, never 0), the hours watched and
-- what it rests on (H.Sales' `from`).
function H.Sold(itemID, market)
	return salesOf(itemID, market)
end

-- Whether anybody is known to have bought the item at the house: units seen
-- going between two scans, sales in the starting prices, the player's own,
-- or those the app measured there (not its estimate for the region).
-- Without, its price is only what a seller asks.
function H.Bought(itemID, market)
	market = marketOf(market)
	if not (itemID and market) then return false end
	local _, sold = packOf(itemID, market)
	if (tonumber(sold) or 0) > 0 or ns.OwnSales(itemID, market) > 0 then return true end
	local d = ns.AppFile and ns.AppFile()
	if d and d.market == market and type(d.sales) == "table" and MEASURED[d.sales.from] and type(d.prices) == "table" then
		local p = d.prices[itemID]
		if type(p) == "table" and (tonumber(p[3]) or 0) > 0 then return true end
	end
	local h = house(market)
	local _, gone = ownOf(h and h.items[itemID], fromDay(itemID, regionOf(market), today()))
	return gone > 0
end

-- Hours of scan pairs at a house (how much the sales estimates rest on).
function H.Hours(market)
	return hoursOf(house(marketOf(market)))
end

-- ------------------------------------------------- passes over a house
-- The bargains, the trades to carry and the market's move read every
-- item of a house: read() above takes each one's string in one pass, and
-- the hours are added once.

-- What a bargain or a trade to carry at a house rests on, item by item:
-- figures(id) gives its usual price, its sales a day and whether that price
-- is the starting one ("pack": it caps what the item resells for, beside the
-- price of a scan; it is never the only reason to buy). `on`: the items of
-- the house's scan. Both nil when unknown.
local function passOf(market, on)
	local h = house(market)
	local items, hours, weight = h and h.items or {}, hoursOf(h), weightOf(h)
	local region, day = regionOf(market), today()
	local neutral = type(market) == "string" and market:match("neutral$") ~= nil
	return function(id)
		local _, usual, gone = read(items[id], fromDay(id, region, day))
		local price, packSold = packOf(id, market)
		packSold = measured(id, market) or packSold
		local source = usual and "own" or "pack"
		usual = usual or price
		if not usual then return nil end
		local p = on[id]
		local sold, from = mixed(gone, hours, weight, type(p) == "table" and p[3], packSold, neutral)
		if from == "listed" then sold = sold * H.LISTED_BARGAIN end
		return usual, sold, source
	end
end

-- The k-th smallest of a list of numbers (the list is reordered): what
-- sorting it and taking its k-th gives, in a third of the time.
local function kth(list, k)
	local lo, hi = 1, #list
	while lo < hi do
		local pivot = list[math.floor((lo + hi) / 2)]
		local i, j = lo, hi
		while i <= j do
			while list[i] < pivot do i = i + 1 end
			while pivot < list[j] do j = j - 1 end
			if i <= j then
				list[i], list[j] = list[j], list[i]
				i, j = i + 1, j - 1
			end
		end
		-- Up to j: none above the pivot; from i: none below; between: the pivot.
		if k <= j then hi = j elseif k >= i then lo = i else return list[k] end
	end
	return list[k]
end

-- The first `size` of a list ranked by a score, highest first, then by
-- item ID: kept while the list is built, so the rest never becomes a
-- table. `a` and `b` are what an entry carries. Past 200 kept, every
-- entry is kept and sorted at the end.
local function ranking(size)
	return { size = size, n = 0, all = size > 200, score = {}, id = {}, a = {}, b = {} }
end
local function ahead(score, id, other, otherID)
	if score ~= other then return score > other end
	return id < otherID
end
local function rank(r, score, id, a, b)
	local n = r.n
	if r.all then
		n = n + 1
		r.score[n], r.id[n], r.a[n], r.b[n], r.n = score, id, a, b, n
		return
	end
	if n >= r.size then
		if n == 0 or not ahead(score, id, r.score[n], r.id[n]) then return end
		n = n - 1
	end
	local k = n
	while k >= 1 and ahead(score, id, r.score[k], r.id[k]) do
		r.score[k + 1], r.id[k + 1], r.a[k + 1], r.b[k + 1] = r.score[k], r.id[k], r.a[k], r.b[k]
		k = k - 1
	end
	r.score[k + 1], r.id[k + 1], r.a[k + 1], r.b[k + 1] = score, id, a, b
	r.n = n + 1
end
local function ranked(r)
	if not r.all then return r end
	local order = {}
	for k = 1, r.n do order[k] = k end
	table.sort(order, function(x, y) return ahead(r.score[x], r.id[x], r.score[y], r.id[y]) end)
	local out = ranking(r.size)
	for k = 1, math.min(r.n, r.size) do
		local j = order[k]
		out.score[k], out.id[k], out.a[k], out.b[k] = r.score[j], r.id[j], r.a[j], r.b[j]
	end
	out.n, out.all = math.min(r.n, r.size), true
	return out
end

-- The terminal's Market tab asks for the market's move, the movers and
-- the most traded on every refresh (a bag update, a coin): the three are
-- worked out together in one pass over the house's items and kept until
-- its record is written again (a scan, a new day). `size`: how many of
-- each list to keep (a call asking for more works them out again).
-- `pause`, when given, is called now and then (H.Warm); pause(true) waits
-- for the next frame whatever is left of this one.
H.LISTED_ROWS = 40
local figures = {}
local function marketFigures(market, size, pause)
	local h = house(market)
	if not h then return nil end
	local hours, weight = hoursOf(h), weightOf(h)
	local f, on, pack = figures, today(), packStamp()
	-- (As many as the longest list on screen: a call for more than were kept
	-- goes over the whole house again.)
	size = math.max(size, H.LISTED_ROWS)
	if f.h == h and f.market == market and f.items == h.items and f.day == h.day and f.stamp == stamps[h] and f.hours == hours and f.on == on and f.pack == pack and f.size >= size then
		return f
	end
	size = math.max(size, f.h == h and f.size or 0)
	local items, day, stamp = h.items, h.day, stamps[h]
	local up, down, flat, changes, n = 0, 0, 0, {}, 0
	local movers, best = ranking(size), ranking(size)
	local region = regionOf(market)
	local onSale, neutral = atHouse(market)
	for id, s in pairs(items) do
		local days, usual, gone, ordered, d1, m1, q1, d0, m0, q0 = read(s, fromDay(id, region, on))
		if days > 0 then
			if not ordered then
				-- Days out of order (a scan dated before the last one): the
				-- last two as the full parse sorts them.
				local list = parse(s)
				local last, before = list[#list], list[#list - 1]
				d1, m1, q1 = last[1], last[2], last[4]
				d0, m0, q0 = before and before[1], before and before[2], before and before[4]
			end
			-- The market's move: items on sale both days, five units at least.
			if d0 and d1 == d0 + 1 and m1 > 0 and m0 > 0 and q1 >= 5 and q0 >= 5 then
				local c = (m1 - m0) / m0
				changes[#changes + 1] = c
				if c > H.FLAT then up = up + 1 elseif c < -H.FLAT then down = down + 1 else flat = flat + 1 end
			end
			-- (Never on the number of auctions alone: a ranking of the whole
			-- house by it would only count auctions.)
			local _, packSold = packOf(id, market)
			local p, sold = onSale[id], nil
			if packSold or hours >= H.MIN_HOURS then sold = mixed(gone, hours, weight, type(p) == "table" and p[3], packSold, neutral) end
			if d0 and m1 > 0 and m0 > 0 and ((sold and sold >= 1) or q1 >= 20) then
				local pct = (m1 - m0) / m0 * 100
				rank(movers, math.abs(pct), id, pct, m1)
			end
			local price = sold and (usual or (m1 > 0 and m1) or nil)
			if price then
				local gold = math.floor(sold * price)
				rank(best, gold, id, gold)
			end
		end
		n = n + 1
		if pause and n % 32 == 0 then pause() end
	end
	local trend
	if #changes >= 10 then
		-- The median of 25 000 changes wants a frame of its own.
		if pause then pause(true) end
		trend = { up = up, down = down, flat = flat, index = kth(changes, math.floor((#changes + 1) / 2)) * 100 }
	end
	-- Kept under the record as it was when the pass began.
	f = { market = market, h = h, items = items, day = day, stamp = stamp, hours = hours, on = on, pack = pack, size = size,
		trend = trend, movers = ranked(movers), best = ranked(best) }
	figures = f
	return f
end

-- The market's move at a house between its last two days: items up, down
-- and flat, and the median change in per cent. Items with a handful of
-- units on sale are left out: their price is one seller's.
function H.Trend(market)
	local f = marketFigures(marketOf(market), 0)
	local t = f and f.trend
	if not t then return nil end
	return { up = t.up, down = t.down, flat = t.flat, index = t.index }
end

-- The items that moved most since the day before, among those that sell
-- (an estimate of a sale a day at least, or twenty units on sale).
function H.Movers(market, limit)
	limit = limit or 10
	local f = marketFigures(marketOf(market), limit)
	local out, r = {}, f and f.movers
	for k = 1, r and math.min(r.n, limit) or 0 do
		out[k] = { i = r.id[k], pct = r.a[k], mv = r.b[k] }
	end
	return out
end

-- ------------------------------------------------------------- decisions

local function cutAt(market)
	return type(market) == "string" and market:match("neutral$") and 0.15 or 0.05
end
H.Cut = cutAt

local function name(id)
	local n = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
	if not n and C_Item and C_Item.GetItemInfo then n = C_Item.GetItemInfo(id) end
	return n or ("#" .. tostring(id))
end

local function G() return ns.Guard end

-- Deposits expected to be lost listing `n` units of an item at a house.
local function deposit(id, n, p, market)
	local guard = G()
	if not guard then return 0 end
	return guard.ExpectedDepositLoss(guard.VendorPrice(id), n, p, type(market) == "string" and market:match("neutral$") ~= nil)
end

-- The gold the player can spend (all of it: the addon knows no reserve).
local function purse()
	return (GetMoney and GetMoney()) or 0
end

-- Units on sale up to `limit` and what buying them all costs.
local function walk(p, limit)
	local units, cost = 0, 0
	local flat = type(p) == "table" and p[5] or {}
	for k = 1, #flat - 1, 2 do
		if flat[k] <= limit then
			units, cost = units + flat[k + 1], cost + flat[k] * flat[k + 1]
		end
	end
	return units, cost
end

-- What the player bought at auction since a scan (AuctionQueue.lua
-- Q.BoughtSince), by item, and a key that moves with each purchase: they
-- were the scan's cheapest units, and count in what a line lets him buy,
-- so a bargain bought is not offered again until the next scan.
local function boughtSince(scan)
	local Q = ns.Queue
	return Q and Q.BoughtSince and Q.BoughtSince(tonumber(scan.at) or 0) or {}
end
local function purchaseKey()
	local p = ns.db and ns.db.purchases
	local log = type(p) == "table" and type(p.log) == "table" and p.log or {}
	local last = log[#log]
	return type(last) == "table" and string.format("%d:%s:%s:%s", #log, tostring(last.at), tostring(last.i), tostring(last.n)) or "0"
end
-- The scan's price levels less the `gone` cheapest units.
local function without(flat, gone)
	if not gone or gone <= 0 then return flat end
	local out = {}
	for k = 1, #flat - 1, 2 do
		local took = math.min(gone, flat[k + 1])
		gone = gone - took
		if flat[k + 1] > took then out[#out + 1], out[#out + 2] = flat[k], flat[k + 1] - took end
	end
	return out
end

-- The highest price a unit of a bargain is worth paying: no more than the
-- discount's `threshold`, and low enough that the unit nets `share` of
-- what it cost (`net`: what it brings once sold, after the cut and the
-- deposits expected to be lost). nil when nothing is worth paying. The
-- app's rule (trading.rs `bargain_ceiling`; fixtures/parity.lua
-- `bargain`).
function H.Ceiling(net, threshold, share)
	net, threshold = tonumber(net), tonumber(threshold)
	if not (net and threshold) then return nil end
	share = math.max(0, tonumber(share) or 0)
	local ceiling = math.min(threshold, math.floor(net / (1 + share) + 1e-9))
	if ceiling >= 1 then return ceiling end
	return nil
end

-- Whether a bargain line earns enough to be offered: its net profit at
-- least `share` of the capital it takes, and at least that share of
-- H.DEAL.least. The app's rule (trading.rs `bargain_worth`).
function H.Worth(profit, cost, share)
	profit, cost = tonumber(profit) or 0, math.max(0, tonumber(cost) or 0)
	share = math.max(0, tonumber(share) or 0)
	local least = math.ceil(H.DEAL.least * share - 1e-9)
	return profit > 0 and profit >= least and profit >= share * cost - 1e-9
end

-- The bargains at a house from its last scan (an hour old at most): items
-- on sale at least 20 % under the lower of their usual price and today's
-- market value (the starting price stands in for a usual price not known
-- yet: a cap, never a reason alone), and low enough that a unit nets 20 %
-- of its price, that sell five a day or more (H.LISTED_BARGAIN where only
-- the number of auctions says so), bought up to a quarter of a day's sales and
-- resold just under that price; a line kept when it earns 20 % of its
-- capital and 1s at least. The app's rule, on the addon's own figures;
-- never gear sold in versions (H.Versions).
-- { { i, n, max, sell, p = profit, name }, … }.
local cache = {}
local function cached(key, f)
	if cache.key ~= key then cache.key, cache.value = key, f() end
	return cache.value
end
local function trim(list, limit)
	local out = {}
	for i = 1, math.min(#list, limit or 20) do out[i] = list[i] end
	return out
end

-- A scan's line as a buyer sees it: without the levels only the player's
-- own characters sell at (Scan.lua S.ToBuy). The line itself when none is;
-- nil when nobody else is known to sell it.
local function forSale(scan, id, p)
	local flat, own = ns.Scan.ToBuy(scan, id)
	if own == 0 then return p end
	if not flat[1] then return nil end
	return { flat[1], math.max(0, (tonumber(p[2]) or 0) - own), p[3], p[4], flat, p[6] }
end

-- Every coin changes the gold a bargain may cost: working the rule out
-- again over every scanned item took seconds after each purchase. Most of
-- it does not depend on the gold: which items sell enough, at what price
-- they resell, and whether any of their units is on sale under the most
-- worth paying even before the deposits (which only lower it). Those few
-- candidates are kept per house, scan and record; the deposits (an item's
-- merchant price can load later), the gold and the lines are worked out
-- on them as H.WorkDeals always did, when the lines are asked again.
local function dealCandidates(market, scan, pause)
	local out, n = {}, 0
	local cut, deal = cutAt(market), H.DEAL
	local figuresOf = passOf(marketOf(market), scan.items)
	for id, p in pairs(scan.items) do
		n = n + 1
		if pause and n % 32 == 0 then pause() end
		local usual, sold = figuresOf(id)
		if sold and sold >= deal.sold then
			local base = math.min(usual, tonumber(p[4]) or usual)
			local sell = math.floor(base * deal.keep)
			local net = math.floor(sell * (1 - cut))
			local threshold = math.floor(base * (1 - deal.discount))
			local most = H.Ceiling(net, threshold, deal.discount)
			if most and p[1] <= most then p = forSale(scan, id, p) end
			if most and p and p[1] <= most and not H.Versions(id, market, scan) then
				-- What a unit nets at the price expected in three days.
				local coming = math.max(net, math.floor(math.floor(H.InThreeDays(p[4] or usual, usual) * deal.keep) * (1 - cut)))
				out[#out + 1] = { i = id, p = p, sold = sold, sell = sell, net = net, coming = coming, threshold = threshold, through = G().SellThrough(sold) }
			end
		end
	end
	return out
end

-- The units still worth buying of an item to sell: the player's share of a
-- day's sales (`cap`, at least one unit), less what the character already
-- has to sell (`waiting`). None left: no line. The app's rule (trading.rs
-- `share_left`; shared cases: fixtures/parity.lua `share_left`).
function H.ShareLeft(cap, waiting)
	return math.max(0, math.max(1, cap) - waiting)
end

-- What the character has to sell of an item: bags, bank, mailbox and what
-- was bought since, less what its path and raid nights keep (Native.lua
-- N.Spare), and its auctions at the house it is at.
function H.WaitingUnits()
	local held = ns.Sets and ns.Sets.Holdings and ns.Sets.Holdings(true)
	local onSale = ns.Auctions and ns.Auctions.OnSale and ns.Auctions.OnSale() or {}
	local spare = ns.Native and ns.Native.Spare
	return function(id)
		local n = held and held(id) or 0
		if n > 0 and spare then n = spare(id, n) end
		return n + (tonumber(onSale[id]) or 0)
	end
end

-- What a line that costs `cost` and is expected to earn `gain` is worth to a
-- purse: the gold it earns for each coin it takes, itself and a purchase's
-- share of the purse. With gold to spare the lines that earn the most come
-- first; with little, those that earn the most on it. The app's order
-- (trading.rs `purse_worth`, which says what it was measured to bring;
-- shared cases: fixtures/parity.lua `purse_worth`).
H.PURCHASES = 60
function H.PurseWorth(gain, cost, gold)
	return gain / math.max(1, math.max(0, cost) + math.max(0, gold) / H.PURCHASES)
end

-- The price expected in three days: a third of the way from the usual one
-- to today's, in logarithms (the app's, pricing.rs `toward_usual`; shared
-- cases: fixtures/parity.lua `in_three_days`). For the order alone: what a
-- line says it earns stays the prudent figure.
function H.InThreeDays(today, usual)
	today, usual = tonumber(today) or 0, tonumber(usual) or 0
	if today <= 0 or usual <= 0 then return math.max(1, today) end
	return math.max(1, math.floor(math.exp(0.35 * math.log(today) + 0.65 * math.log(usual)) + 0.5))
end

local function applyDeals(market, candidates, scan)
	local cut, budget, out = cutAt(market), purse(), {}
	local mine, waiting = boughtSince(scan), H.WaitingUnits()
	for _, c in ipairs(candidates) do
		local id, p, sold, sell, through = c.i, c.p, c.sold, c.sell, c.through
		-- What a unit nets once sold, and the most worth paying for it.
		local net = c.net - deposit(id, 1, through, market)
		local max = H.Ceiling(net, c.threshold, H.DEAL.discount)
		if max and p[1] <= max then
			local gone = mine[id] or 0
			local units = walk(p, max) - gone
			-- (What was bought since the scan waits in the mailbox: once.)
			local n = math.min(units, H.ShareLeft(math.floor(sold * H.DEAL.share), math.max(gone, waiting(id))))
			-- Cheapest first, within the gold there is.
			local cost, bought = 0, 0
			local flat = without(p[5] or {}, gone)
			for k = 1, #flat - 1, 2 do
				if flat[k] <= max and bought < n then
					local take = math.min(n - bought, flat[k + 1])
					if cost + take * flat[k] > budget then take = math.floor((budget - cost) / flat[k]) end
					if take <= 0 then break end
					bought, cost = bought + take, cost + take * flat[k]
				end
			end
			-- Deposits expected to be lost while the units wait to sell.
			local deposits = deposit(id, bought, through, market)
			local profit = math.floor(bought * sell * (1 - cut)) - cost - deposits
			if bought > 0 and H.Worth(profit, cost, H.DEAL.discount) then
				out[#out + 1] = { i = id, n = bought, max = max, sell = sell, p = profit, cost = cost, name = name(id), sold = sold, deposits = deposits, w = H.PurseWorth(bought * c.coming - cost - deposits, cost, budget) }
			end
		end
	end
	table.sort(out, function(a, b)
		if a.w ~= b.w then return a.w > b.w end
		if a.p ~= b.p then return a.p > b.p end
		return a.i < b.i
	end)
	return out
end

-- The candidates of the house's scan, kept until the scan, the record or
-- its hours change (under them as they were when the pass began).
local dealsKept = {}
local function dealsOf(market, scan, pause)
	local h = house(marketOf(market))
	local k, hours, pack = dealsKept, hoursOf(h), packStamp()
	if not (k.market == market and k.scan == scan and k.at == scan.at and k.h == h and k.hours == hours and k.pack == pack
		and (not h or (k.items == h.items and k.day == h.day and k.stamp == stamps[h]))) then
		k = { market = market, scan = scan, at = scan.at, h = h, hours = hours, pack = pack, items = h and h.items, day = h and h.day, stamp = h and stamps[h] }
		k.list = dealCandidates(market, scan, pause)
		dealsKept = k
	end
	return k.list
end

function H.Deals(market, limit)
	market = marketOf(market)
	local scan = ns.Scan and ns.Scan.ForHouse and ns.Scan.ForHouse(market)
	if not scan or now() - (tonumber(scan.at) or 0) > 3600 then return {} end
	return trim(cached(table.concat({ "deals", tostring(market), tostring(scan.at), tostring(purse()), tostring(H.Hours(market)), tostring(packStamp()), purchaseKey() }, "|"), function() return applyDeals(market, dealsOf(market, scan), scan) end), limit)
end

-- The items of `list` ({ { id, days }, … }: Pack.lua P.Spots) with the price
-- to buy each under, by the bargains' rule at the house's last scan (a day
-- old at most: its market value, never its lowest price), in the same
-- order: the lines the app sends for the same (Spots.lua P.List).
function H.Spots(market, list)
	market = marketOf(market)
	local scan = ns.Scan and ns.Scan.ForHouse and ns.Scan.ForHouse(market)
	if not (scan and list) or now() - (tonumber(scan.at) or 0) > DAY then return {} end
	local out, cut, deal = {}, cutAt(market), H.DEAL
	local figuresOf, mine, waiting = passOf(market, scan.items), boughtSince(scan), H.WaitingUnits()
	for _, l in ipairs(list) do
		local id = l[1]
		local p = scan.items[id]
		local usual, sold
		if p then usual, sold = figuresOf(id) end
		if sold and sold >= deal.sold and not H.Versions(id, market, scan) then
			local base = math.min(usual, tonumber(p[4]) or usual)
			local sell = math.floor(base * deal.keep)
			local net = math.floor(sell * (1 - cut)) - deposit(id, 1, G().SellThrough(sold), market)
			local max = H.Ceiling(net, math.floor(base * (1 - deal.discount)), deal.discount)
			local n = H.ShareLeft(math.floor(sold * deal.share), math.max(mine[id] or 0, waiting(id)))
			if max and n > 0 then out[#out + 1] = { i = id, k = l[2], n = n, max = max, sell = sell, net = math.floor(net), sold = sold, name = name(id) } end
		end
	end
	return out
end

function H.WorkDeals(market, scan)
	return applyDeals(market, dealCandidates(market, scan), scan)
end

-- The other house of the player's economy: Blackwater from the faction's
-- house, the faction's from Blackwater.
function H.OtherHouse(market)
	market = marketOf(market)
	if type(market) ~= "string" then return nil end
	local base, side = market:match("^(.*)/(%a+)$")
	if not base then return nil end
	if side == "neutral" then
		local faction = ((UnitFactionGroup and UnitFactionGroup("player")) or ""):lower()
		if faction ~= "alliance" and faction ~= "horde" then return nil end
		return base .. "/" .. faction
	end
	return base .. "/neutral"
end

-- What to buy at this house (its scan an hour old at most) and sell at
-- the other one, on that house's usual price (three days of it at least,
-- or the starting price beside what its last scan saw) and its last scan
-- (a day old at most): a tenth of its sales over three days, a margin of
-- 10 % after its cut, 50 silver of profit at least.
-- The lines the app sends for the same trade: { i, n, max, sell, at, to,
-- p, d, name, age }. As for the bargains, what does not depend on the
-- gold is kept per pair of scans and the other house's record.
local function carryCandidates(there, scan, dest, pause)
	local out, n = {}, 0
	local cut = cutAt(there)
	local figuresOf = passOf(marketOf(there), dest.items)
	for id, p in pairs(scan.items) do
		n = n + 1
		if pause and n % 32 == 0 then pause() end
		local usual, sold, source = figuresOf(id)
		local q = dest.items[id]
		if sold and sold >= H.CARRY.sold and (q or source == "own") then
			local base = math.min(usual, q and tonumber(q[4]) or usual)
			local sell = math.floor(base * H.DEAL.keep)
			local net = sell * (1 - cut)
			local max = math.floor(net / (1 + H.CARRY.margin))
			if p[1] <= max then p = forSale(scan, id, p) end
			if p and p[1] <= max and not H.Versions(id, there, dest) and not H.Versions(id, nil, scan) then out[#out + 1] = { i = id, p = p, q = q, sold = sold, sell = sell, net = net, max = max } end
		end
	end
	return out
end

local function applyCarry(here, there, dest, candidates, scan)
	local budget, out = purse(), {}
	local mine = boughtSince(scan)
	for _, c in ipairs(candidates) do
		local id, p, q, sold, net, max = c.i, c.p, c.q, c.sold, c.net, c.max
		local gone = mine[id] or 0
		local want = math.max(1, math.floor(sold * H.CARRY.share * H.CARRY.days)) - gone
		local bought, cost = 0, 0
		local flat = without(p[5] or {}, gone)
		for k = 1, #flat - 1, 2 do
			if flat[k] <= max and bought < want then
				local take = math.min(want - bought, flat[k + 1])
				if cost + take * flat[k] > budget then take = math.floor((budget - cost) / flat[k]) end
				if take <= 0 then break end
				bought, cost = bought + take, cost + take * flat[k]
			end
		end
		local deposits = deposit(id, bought, G().SellThrough(sold, bought), there)
		local profit = math.floor(bought * net) - cost - deposits
		if bought > 0 and profit >= H.CARRY.profit then
			-- The other house's units under the price they are sold at there.
			local ahead, others = 0, q and q[5] or {}
			for k = 1, #others - 1, 2 do if others[k] < c.sell then ahead = ahead + others[k + 1] end end
			out[#out + 1] = {
				i = id, n = bought, max = max, sell = c.sell, p = profit, cost = cost,
				at = here:match("(%a+)$"), to = there:match("(%a+)$"),
				d = math.max(1, math.ceil(bought / sold)), sold = sold, ahead = ahead, name = name(id), age = now() - (tonumber(dest.at) or 0),
			}
		end
	end
	table.sort(out, function(a, b) if a.p ~= b.p then return a.p > b.p end return a.i < b.i end)
	return out
end

local carryKept = {}
local function carryOf(here, there, scan, dest, pause)
	local h = house(marketOf(there))
	local k, hours, pack = carryKept, hoursOf(h), packStamp()
	if not (k.here == here and k.there == there and k.scan == scan and k.at == scan.at and k.dest == dest and k.destAt == dest.at
		and k.h == h and k.hours == hours and k.pack == pack and (not h or (k.items == h.items and k.day == h.day and k.stamp == stamps[h]))) then
		k = { here = here, there = there, scan = scan, at = scan.at, dest = dest, destAt = dest.at, h = h, hours = hours, pack = pack,
			items = h and h.items, day = h and h.day, stamp = h and stamps[h] }
		k.list = carryCandidates(there, scan, dest, pause)
		carryKept = k
	end
	return k.list
end

-- The pair of scans a trade to carry is worked out from: this house's (an
-- hour old at most) and the other one's (a day old at most).
local function carryScans()
	local here = marketOf()
	local there = H.OtherHouse(here)
	local scan = ns.Scan and ns.Scan.ForHouse and ns.Scan.ForHouse(here)
	local dest = there and ns.Scan.ForHouse(there)
	-- (Not sent to a goblin town above its level: World.lua.)
	if there and there:match("/neutral$") and ns.World and ns.World.BlackwaterInReach and not ns.World.BlackwaterInReach() then return nil end
	if not (scan and dest) or now() - (tonumber(scan.at) or 0) > 3600 or now() - (tonumber(dest.at) or 0) > H.CARRY.age then return nil end
	return here, there, scan, dest
end

local carryCache = {}
function H.Carry(limit)
	local here, there, scan, dest = carryScans()
	if not here then return {} end
	local key = table.concat({ tostring(here), tostring(scan.at), tostring(dest.at), tostring(purse()), tostring(H.Hours(there)), tostring(packStamp()), purchaseKey() }, "|")
	if carryCache.key ~= key then carryCache.key, carryCache.value = key, applyCarry(here, there, dest, carryOf(here, there, scan, dest), scan) end
	return trim(carryCache.value, limit)
end

function H.WorkCarry(here, there, scan, dest)
	return applyCarry(here, there, dest, carryCandidates(there, scan, dest), scan)
end

-- The most traded items at a house: estimated gold a day changing hands
-- (sales a day times the usual price, or today's value).
function H.Best(market, limit)
	limit = limit or 10
	local f = marketFigures(marketOf(market), limit)
	local out, r = {}, f and f.best
	for k = 1, r and math.min(r.n, limit) or 0 do
		out[k] = { i = r.id[k], day = r.a[k] }
	end
	return out
end

-- The bargains and the trades to carry alone: what a login's one line in
-- chat counts (Session.lua).
function H.WarmDeals(pause)
	if ns.AppData and ns.AppData() then return end
	local market = marketOf()
	local scan = ns.Scan and ns.Scan.ForHouse and ns.Scan.ForHouse(market)
	if scan and now() - (tonumber(scan.at) or 0) <= 3600 then dealsOf(market, scan, pause) end
	local here, there, from, dest = carryScans()
	if here then carryOf(here, there, from, dest, pause) end
end

-- After a scan (Scan.lua, before it says its prices are ready): what is
-- asked first of the new prices, the bargains, the trades to carry and
-- the market's move, worked out over a few frames (`pause`) instead of in
-- the one frame that shows them. Without the app's data only: with it,
-- those figures are the app's.
function H.Warm(pause)
	if ns.AppData and ns.AppData() then return end
	H.WarmDeals(pause)
	marketFigures(marketOf(), 0, pause)
end
