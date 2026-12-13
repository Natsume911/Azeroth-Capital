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
-- figure always says how much it rests on.

local _, ns = ...
local H = {}
ns.History = H

local DAY = 86400
H.KEEP_DAYS = 8       -- days kept per house: a week to compare, and today
H.PAIR_HOURS = 6      -- two scans further apart tell nothing about sales
H.MIN_DAYS = 3        -- days of prices before a usual price is said
H.MIN_HOURS = 4       -- hours of scan pairs before sales a day are said
H.FLAT = 0.03         -- a move within ±3 % is flat
-- The app's own rules (capital-core trading.rs and cross.rs), so both
-- say the same. `profit`: the least a unit must earn (the bargains'
-- `min_profit_per_unit`; the merchant resales and the gear to
-- disenchant keep it too). `least`: the capital whose share (`discount`)
-- a bargain line earns at the least (trading.rs `LEAST_LINE_CAPITAL`).
H.DEAL = { discount = 0.20, sold = 5, share = 0.25, keep = 0.98, profit = 1, least = 500 }
H.CARRY = { margin = 0.10, sold = 0.5, share = 0.10, days = 3, profit = 5000, age = DAY }

local function now() return ns.Now() end
local function today(at) return math.floor((at or now()) / DAY) end

-- ------------------------------------------------------------- storage
--
-- db.history[market] = {
--   day = the last day pruned,
--   hours = { [day] = hours covered by scan pairs },
--   items = { [itemID] = "day:mv:min:qty:gone;day:mv:min:qty:gone;…" },
-- }
-- One string per item keeps the saved file small; it is read on demand.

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
function H.Gone(before, after)
	local out = {}
	for id, a in pairs(type(before) == "table" and before or {}) do
		local b = after and after[id]
		local limit = math.min(top(a), b and top(b) or math.huge)
		if limit > 0 then
			local gone = unitsUpTo(a, limit) - (b and unitsUpTo(b, limit) or 0)
			if gone > 0 then out[id] = gone end
		end
	end
	return out
end

-- ------------------------------------------------------------- recording

-- Records a finished scan; `previous` is the last scan of the same house
-- before it, if any.
function H.Record(scan, previous)
	if type(scan) ~= "table" or type(scan.items) ~= "table" then return end
	local h = house(scan.market, true)
	if not h then return end
	local day = today(scan.at)
	local oldest = day - H.KEEP_DAYS + 1
	local gone = {}
	local gap = previous and previous.market == scan.market and ((tonumber(scan.at) or 0) - (tonumber(previous.at) or 0)) / 3600
	if gap and gap > 0 and gap <= H.PAIR_HOURS then
		gone = H.Gone(previous.items, scan.items)
		h.hours[day] = (h.hours[day] or 0) + gap
		H.CountUndercuts(scan.market, previous.items, scan.items)
	end
	local function put(id, mv, min, qty)
		local days = parse(h.items[id])
		local last = days[#days]
		if last and last[1] == day then
			-- The day's latest prices; what went adds up.
			if qty then last[2], last[3], last[4] = mv, min, qty end
			last[5] = last[5] + (gone[id] or 0)
		else
			days[#days + 1] = { day, mv or 0, min or 0, qty or 0, gone[id] or 0 }
		end
		h.items[id] = join(days, oldest)
	end
	for id, p in pairs(scan.items) do
		if type(p) == "table" and tonumber(p[1]) then
			put(id, math.floor(tonumber(p[4]) or p[1]), math.floor(p[1]), math.floor(tonumber(p[2]) or 0))
		end
	end
	-- Sold out since the previous scan: the units went, the prices are
	-- not known today.
	for id in pairs(gone) do
		if not scan.items[id] then put(id) end
	end
	-- Once a day, what is older than a week goes.
	if h.day ~= day then
		h.day = day
		for id, s in pairs(h.items) do
			local days = parse(s)
			if #days == 0 or days[#days][1] < oldest then
				h.items[id] = nil
			elseif days[1][1] < oldest then
				h.items[id] = join(days, oldest)
			end
		end
		for d in pairs(h.hours) do
			if d < oldest then h.hours[d] = nil end
		end
	end
	-- A house not scanned for a week is forgotten.
	for m, other in pairs(ns.db.history) do
		if m ~= scan.market and (type(other) ~= "table" or (tonumber(other.day) or 0) < oldest) then
			ns.db.history[m] = nil
		end
	end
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

-- Hours between two undercuts of an item at the house the player is at,
-- from the scans (each pair a few hours apart counts as one look): nil
-- with fewer than six looks.
function H.UndercutHours(itemID, market)
	market = market or (ns.Scan and ns.Scan.Market and ns.Scan.Market())
	local u = ns.db and type(ns.db.under) == "table" and market and ns.db.under[market]
	local s = type(u) == "table" and u[itemID]
	local pairs_, falls = type(s) == "string" and s:match("(%d+):(%d+)")
	pairs_, falls = tonumber(pairs_), tonumber(falls)
	if not (pairs_ and falls and pairs_ >= 6 and falls > 0) then return nil end
	return pairs_ / falls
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

-- What the item usually sold for at the house over the past week: the
-- median of its daily market values, once there are three days of them.
function H.Usual(itemID, market)
	local values = {}
	for _, e in ipairs(H.Days(itemID, market)) do
		if e[2] > 0 then values[#values + 1] = e[2] end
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

-- Estimated units sold a day at the house, and the hours of scans it
-- rests on (nil below four hours).
function H.Sold(itemID, market)
	local h = house(marketOf(market))
	if not h then return nil end
	local hours = 0
	for _, v in pairs(h.hours) do hours = hours + v end
	if hours < H.MIN_HOURS then return nil end
	local days = parse(itemID and h.items[itemID])
	if #days == 0 then return nil end
	local gone = 0
	for _, e in ipairs(days) do gone = gone + e[5] end
	return gone / hours * 24, hours
end

-- Hours of scan pairs at a house (how much the sales estimates rest on).
function H.Hours(market)
	local h = house(marketOf(market))
	local hours = 0
	for _, v in pairs(h and h.hours or {}) do hours = hours + v end
	return hours
end

-- The market's move at a house between its last two days: items up, down
-- and flat, and the median change in per cent. Items with a handful of
-- units on sale are left out: their price is one seller's.
function H.Trend(market)
	local h = house(marketOf(market))
	if not h then return nil end
	local up, down, flat, changes = 0, 0, 0, {}
	for _, s in pairs(h.items) do
		local days = parse(s)
		local last, before = days[#days], days[#days - 1]
		if last and before and last[1] == before[1] + 1 and last[2] > 0 and before[2] > 0 and last[4] >= 5 and before[4] >= 5 then
			local c = (last[2] - before[2]) / before[2]
			changes[#changes + 1] = c
			if c > H.FLAT then up = up + 1 elseif c < -H.FLAT then down = down + 1 else flat = flat + 1 end
		end
	end
	if #changes < 10 then return nil end
	table.sort(changes)
	local m = changes[math.floor((#changes + 1) / 2)]
	return { up = up, down = down, flat = flat, index = m * 100 }
end

-- The items that moved most since the day before, among those that sell
-- (an estimate of a sale a day at least, or twenty units on sale).
function H.Movers(market, limit)
	local h = house(marketOf(market))
	local out = {}
	for id, s in pairs(h and h.items or {}) do
		local days = parse(s)
		local last, before = days[#days], days[#days - 1]
		if last and before and last[2] > 0 and before[2] > 0 then
			local sold = H.Sold(id, market)
			if (sold and sold >= 1) or last[4] >= 20 then
				out[#out + 1] = { i = id, pct = (last[2] - before[2]) / before[2] * 100, mv = last[2] }
			end
		end
	end
	table.sort(out, function(a, b)
		if math.abs(a.pct) ~= math.abs(b.pct) then return math.abs(a.pct) > math.abs(b.pct) end
		return a.i < b.i
	end)
	while #out > (limit or 10) do table.remove(out) end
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
-- market value, and low enough that a unit nets 20 % of its price, that
-- sell five a day or more, bought up to a quarter of a day's sales and
-- resold just under that price; a line kept when it earns 20 % of its
-- capital and 1s at least. The app's rule, on the addon's own figures.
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

function H.Deals(market, limit)
	market = marketOf(market)
	local scan = ns.Scan and ns.Scan.ForHouse and ns.Scan.ForHouse(market)
	if not scan or now() - (tonumber(scan.at) or 0) > 3600 then return {} end
	return trim(cached(table.concat({ "deals", tostring(market), tostring(scan.at), tostring(purse()), tostring(H.Hours(market)) }, "|"), function() return H.WorkDeals(market, scan) end), limit)
end

function H.WorkDeals(market, scan)
	local cut, budget, out = cutAt(market), purse(), {}
	for id, p in pairs(scan.items) do
		local usual = H.Usual(id, market)
		local sold = usual and H.Sold(id, market)
		if sold and sold >= H.DEAL.sold then
			local base = math.min(usual, tonumber(p[4]) or usual)
			local sell = math.floor(base * H.DEAL.keep)
			local through = G().SellThrough(sold, p[2])
			-- What a unit nets once sold, and the most worth paying for it.
			local net = math.floor(sell * (1 - cut)) - deposit(id, 1, through, market)
			local max = H.Ceiling(net, math.floor(base * (1 - H.DEAL.discount)), H.DEAL.discount)
			if max and p[1] <= max then
				local units = walk(p, max)
				local n = math.min(units, math.max(1, math.floor(sold * H.DEAL.share)))
				-- Cheapest first, within the gold there is.
				local cost, bought = 0, 0
				local flat = p[5] or {}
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
					out[#out + 1] = { i = id, n = bought, max = max, sell = sell, p = profit, cost = cost, name = name(id), sold = sold, deposits = deposits }
				end
			end
		end
	end
	table.sort(out, function(a, b) if a.p ~= b.p then return a.p > b.p end return a.i < b.i end)
	return out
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
-- the other one, on that house's usual price (three days of it at least)
-- and its last scan (a day old at most): a tenth of its sales over three
-- days, a margin of 10 % after its cut, 50 silver of profit at least.
-- The lines the app sends for the same trade: { i, n, max, sell, at, to,
-- p, d, name, age }.
local carryCache = {}
function H.Carry(limit)
	local here = marketOf()
	local there = H.OtherHouse(here)
	local scan = ns.Scan and ns.Scan.ForHouse and ns.Scan.ForHouse(here)
	local dest = there and ns.Scan.ForHouse(there)
	if not (scan and dest) or now() - (tonumber(scan.at) or 0) > 3600 or now() - (tonumber(dest.at) or 0) > H.CARRY.age then return {} end
	local key = table.concat({ tostring(here), tostring(scan.at), tostring(dest.at), tostring(purse()), tostring(H.Hours(there)) }, "|")
	if carryCache.key ~= key then carryCache.key, carryCache.value = key, H.WorkCarry(here, there, scan, dest) end
	return trim(carryCache.value, limit)
end

function H.WorkCarry(here, there, scan, dest)
	local cut, budget, out = cutAt(there), purse(), {}
	for id, p in pairs(scan.items) do
		local usual = H.Usual(id, there)
		local sold = usual and H.Sold(id, there)
		if sold and sold >= H.CARRY.sold then
			local q = dest.items[id]
			local base = math.min(usual, q and tonumber(q[4]) or usual)
			local sell = math.floor(base * H.DEAL.keep)
			local net = sell * (1 - cut)
			local max = math.floor(net / (1 + H.CARRY.margin))
			if p[1] <= max then
				local want = math.max(1, math.floor(sold * H.CARRY.share * H.CARRY.days))
				local bought, cost = 0, 0
				local flat = p[5] or {}
				for k = 1, #flat - 1, 2 do
					if flat[k] <= max and bought < want then
						local take = math.min(want - bought, flat[k + 1])
						if cost + take * flat[k] > budget then take = math.floor((budget - cost) / flat[k]) end
						if take <= 0 then break end
						bought, cost = bought + take, cost + take * flat[k]
					end
				end
				local deposits = deposit(id, bought, G().SellThrough(sold, q and q[2] or 0), there)
				local profit = math.floor(bought * net) - cost - deposits
				if bought > 0 and profit >= H.CARRY.profit then
					out[#out + 1] = {
						i = id, n = bought, max = max, sell = sell, p = profit, cost = cost,
						at = here:match("(%a+)$"), to = there:match("(%a+)$"),
						d = math.max(1, math.ceil(bought / sold)), name = name(id), age = now() - (tonumber(dest.at) or 0),
					}
				end
			end
		end
	end
	table.sort(out, function(a, b) if a.p ~= b.p then return a.p > b.p end return a.i < b.i end)
	return out
end

-- The most traded items at a house: estimated gold a day changing hands
-- (sales a day times the usual price, or today's value).
function H.Best(market, limit)
	market = marketOf(market)
	local h = house(market)
	local out = {}
	for id, s in pairs(h and h.items or {}) do
		local days = parse(s)
		local last = days[#days]
		local sold = last and H.Sold(id, market)
		local price = sold and sold > 0 and (H.Usual(id, market) or (last[2] > 0 and last[2]) or nil)
		if price then out[#out + 1] = { i = id, day = math.floor(sold * price) } end
	end
	table.sort(out, function(a, b) if a.day ~= b.day then return a.day > b.day end return a.i < b.i end)
	while #out > (limit or 10) do table.remove(out) end
	return out
end
