-- Tests of the work the addon spreads over frames, and of what it keeps
-- worked out (Scan.lua, History.lua): the end of a full scan done a few
-- milliseconds a frame, with the same saved data the scan wrote when it
-- ended in one go; the listings read within each frame's share; the
-- bargains and the trades to carry the same for any gold; the market's
-- move kept until a new scan or a new day. The rules as they were before
-- are copied here, as the reference. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_frames.lua

package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end

-- ------------------------------------------------------------ the clock
-- The game's profiling clock, moved by the tests: by `perListing` for each
-- listing the server hands over, by `perLook` each time it is read, and by
-- a frame's length between frames.
local clock = { ms = 0, perListing = 0, perLook = 0 }
function debugprofilestop()
	clock.ms = clock.ms + clock.perLook
	return clock.ms
end
local replicateInfo = C_AuctionHouse.GetReplicateItemInfo
C_AuctionHouse.GetReplicateItemInfo = function(i)
	clock.ms = clock.ms + clock.perListing
	return replicateInfo(i)
end

-- Timers by frame: After(0) runs in the next frame, a delay once that
-- many seconds of frames went by.
local timers, frameTime = {}, 0
C_Timer = { After = function(delay, f) timers[#timers + 1] = { at = frameTime + math.max(0, delay or 0), f = f } end }
local FRAME = 1 / 60
local function frame()
	frameTime = frameTime + FRAME
	clock.ms = clock.ms + FRAME * 1000
	local due, keep = {}, {}
	for _, t in ipairs(timers) do
		if t.at <= frameTime + 1e-9 then due[#due + 1] = t else keep[#keep + 1] = t end
	end
	timers = keep
	for _, t in ipairs(due) do t.f() end
end

local ns = mock.loadAddon("../AzerothCapital")
-- (Jobs that fail, on purpose, below.)
mock.expectErrors("broken record", "broken sum")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
for _ = 1, 600 do frame() end
AzerothCapitalDB.settings.autoScan = false
AzerothCapitalAppData = nil
local S, H = ns.Scan, ns.History
local HOUR, DAY = 3600, 86400
local ALLIANCE, NEUTRAL = "eu/normal/alliance", "eu/normal/neutral"
local BLACKWATER = { map = 1434, x = 0.27, y = 0.77, name = "Stranglethorn" }

-- Deterministic numbers.
local seed = 4242
local function rand(n)
	seed = (seed * 1103515245 + 12345) % 2147483648
	return n and (seed % n + 1) or seed / 2147483648
end

local function copy(v, seen)
	if type(v) ~= "table" then return v end
	seen = seen or {}
	if seen[v] then return seen[v] end
	local out = {}
	seen[v] = out
	for k, x in pairs(v) do out[copy(k, seen)] = copy(x, seen) end
	return out
end
local function same(a, b) return mock.serialize("x", a) == mock.serialize("x", b) end

-- -------------------------------------------- the rules as they were
-- Scan.lua and History.lua before the work was spread over frames: the
-- scan's end and the record, in one go.
local REF = {}
do
	local LEVELS, CHEAPEST, HOUSE_KEEP = 5, 0.15, 7 * 86400
	local function marketValue(levels, total)
		local want = math.max(1, math.floor(total * CHEAPEST + 0.5))
		local units, sum = 0, 0
		for _, l in ipairs(levels) do
			local take = math.min(l[2], want - units)
			units, sum = units + take, sum + take * l[1]
			if units >= want then break end
		end
		return units > 0 and math.floor(sum / units + 0.5) or nil
	end
	local function parse(s)
		local out = {}
		if type(s) ~= "string" then return out end
		for d, mv, min, qty, gone in s:gmatch("(%d+):(%d+):(%d+):(%d+):(%d+)") do
			out[#out + 1] = { tonumber(d), tonumber(mv), tonumber(min), tonumber(qty), tonumber(gone) }
		end
		table.sort(out, function(a, b) return a[1] < b[1] end)
		return out
	end
	REF.parse = parse
	local function join(days, oldest)
		local parts = {}
		for _, e in ipairs(days) do
			if e[1] >= oldest then parts[#parts + 1] = string.format("%d:%d:%d:%d:%d", e[1], e[2], e[3], e[4], e[5]) end
		end
		return #parts > 0 and table.concat(parts, ";") or nil
	end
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
	function REF.Record(scan, previous)
		if type(scan) ~= "table" or type(scan.items) ~= "table" then return end
		local h = house(scan.market, true)
		if not h then return end
		local day = math.floor(scan.at / 86400)
		local oldest = day - H.KEEP_DAYS + 1
		local gone = {}
		local gap = previous and previous.market == scan.market and ((tonumber(scan.at) or 0) - (tonumber(previous.at) or 0)) / 3600
		if gap and gap > 0 and gap <= H.PAIR_HOURS then
			gone = H.Gone(previous.items, scan.items)
			if type(h.weight) ~= "table" then h.weight = {} end
			h.weight[day] = (h.weight[day] or h.hours[day] or 0) + H.RhythmHours(previous.at, scan.at)
			h.hours[day] = (h.hours[day] or 0) + gap
			H.CountUndercuts(scan.market, previous.items, scan.items)
		end
		local function put(id, mv, min, qty)
			local days = parse(h.items[id])
			local last = days[#days]
			if last and last[1] == day then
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
		for id in pairs(gone) do
			if not scan.items[id] then put(id) end
		end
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
			for d in pairs(type(h.weight) == "table" and h.weight or {}) do
				if d < oldest then h.weight[d] = nil end
			end
		end
		for m, other in pairs(ns.db.history) do
			if m ~= scan.market and (type(other) ~= "table" or (tonumber(other.day) or 0) < oldest) then
				ns.db.history[m] = nil
			end
		end
	end
	-- The scan's end on `db` (ns.db for the time of it), at `at`, from the
	-- listings as the server hands them over.
	function REF.Finish(db, listings, market, at)
		local saved = ns.db
		ns.db = db
		local acc, auctions, read = {}, {}, 0
		for _, r in ipairs(listings) do
			local count, buyout, itemID = r.count, r.buyout, r.itemID
			if itemID and type(buyout) == "number" and buyout > 0 and type(count) == "number" and count > 0 then
				local unit = math.floor(buyout / count)
				acc[itemID] = acc[itemID] or {}
				acc[itemID][unit] = (acc[itemID][unit] or 0) + count
				auctions[itemID] = (auctions[itemID] or 0) + 1
				read = read + 1
			end
		end
		local items = {}
		for id, byPrice in pairs(acc) do
			local levels, total = {}, 0
			for price, units in pairs(byPrice) do
				levels[#levels + 1] = { price, units }
				total = total + units
			end
			table.sort(levels, function(a, b) return a[1] < b[1] end)
			local flat = {}
			for i = 1, math.min(LEVELS, #levels) do
				flat[#flat + 1] = levels[i][1]
				flat[#flat + 1] = levels[i][2]
			end
			items[id] = { levels[1][1], total, auctions[id] or 0, marketValue(levels, total), flat }
		end
		local scan = { at = at, market = market, listings = read, items = items }
		if type(db.scans) ~= "table" then db.scans = {} end
		local function last()
			local s = db.scan
			return type(s) == "table" and type(s.items) == "table" and s or nil
		end
		local previous = last()
		if not (previous and previous.market == market) then
			local o = db.scans[market]
			previous = type(o) == "table" and type(o.items) == "table" and at - (tonumber(o.at) or 0) <= HOUSE_KEEP and o or nil
		end
		local old = last()
		if old and type(old.market) == "string" and old.market ~= scan.market then db.scans[old.market] = old end
		db.scans[scan.market or ""] = nil
		for m, o in pairs(db.scans) do
			if type(o) ~= "table" or at - (tonumber(o.at) or 0) > HOUSE_KEEP then db.scans[m] = nil end
		end
		db.scan = scan
		REF.Record(scan, previous)
		ns.db = saved
	end
end

-- ------------------------------------------------- a scan, frame by frame
-- Listings of `n` items, a few levels each; with a few the reading must
-- leave out (no buyout, no count, no item) and units under a copper each.
local function listings(n, first, spread)
	local out = {}
	for k = 1, n do
		local id = (first or 1000) + k
		local base = 50 + (k * 7919) % 20000
		for _ = 1, 1 + rand(spread or 6) do
			local count = rand(20)
			out[#out + 1] = { itemID = id, count = count, buyout = math.floor(base * (0.8 + rand(40) / 50)) * count }
		end
	end
	out[#out + 1] = { itemID = 999001, count = 10, buyout = 5 }
	out[#out + 1] = { itemID = 999002, count = 3, buyout = 0 }
	out[#out + 1] = { itemID = 999003, count = 0, buyout = 100 }
	out[#out + 1] = { count = 1, buyout = 100 }
	return out
end

-- Starts a scan of the house the player is at and runs it to the end,
-- frame by frame; `during(n)` is called after each frame of its end.
-- Returns the frames spent reading and those spent ending.
local function scanHere(list, during)
	mock.replicate = list
	S.requested = nil
	S.atAuctionHouse = true
	assert(S.Start(), "the scan starts: " .. tostring(S.status))
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	local reading, ending = 0, 0
	while S.running and reading + ending < 100000 do
		local wasReading = S.index < S.total
		frame()
		if wasReading then reading = reading + 1 else ending = ending + 1 end
		if not (S.index < S.total) and S.running and during then during(ending) end
	end
	S.atAuctionHouse = false
	return reading, ending
end

-- The end of each scan against the reference: the same scan, the same
-- record of every house, the same undercuts, written all at once.
do
	-- Some of the items are this character's auctions: their undercuts are
	-- counted between scans close together.
	local c = ns.Char()
	c.auctions = {}
	for k = 1, 40 do c.auctions[k] = { i = 1000 + k * 3 } end
	clock.perLook = 0.2
	local start = mock.now - (mock.now % DAY) + DAY + 6 * HOUR
	local function scenario(label, at, setup)
		mock.now = at
		setup()
		local before = copy(AzerothCapitalDB)
		local list = mock.replicate
		local db0 = mock.serialize("h", AzerothCapitalDB.history)
		local scan0 = AzerothCapitalDB.scan
		local ended, swappedEarly, historyEarly = {}, false, false
		local vendorEnd = ns.Vendor.EndScan
		ns.Vendor.EndScan = function(when)
			ended[#ended + 1] = { at = when, scan = AzerothCapitalDB.scan, history = mock.serialize("h", AzerothCapitalDB.history) }
			return vendorEnd(when)
		end
		local startOK, replicateIgnored = true, true
		local reading, ending = scanHere(list, function(n)
			-- Until the record is written, nothing changed; a scan cannot start.
			if AzerothCapitalDB.scan == scan0 then
				if mock.serialize("h", AzerothCapitalDB.history) ~= db0 then historyEarly = true end
			elseif not AzerothCapitalDB.history then
				swappedEarly = true
			end
			if S.Start() then startOK = false end
			local acc = S.acc
			mock.fire("REPLICATE_ITEM_LIST_UPDATE")
			if S.acc ~= acc then replicateIgnored = false end
			if n == 2 then mock.fire("AUCTION_HOUSE_CLOSED") end
		end)
		ns.Vendor.EndScan = vendorEnd
		local scan = AzerothCapitalDB.scan
		check(scan ~= scan0 and scan.market == S.Market(), label .. ": the new scan is in")
		check(ending >= 4, label .. ": the end is spread over frames: " .. ending)
		check(not historyEarly and not swappedEarly, label .. ": nothing is written before the end is worked out")
		check(startOK and replicateIgnored, label .. ": no second scan while the first ends")
		check(#ended == 1 and ended[1].at == scan.at and ended[1].scan == scan and ended[1].history == mock.serialize("h", AzerothCapitalDB.history),
			label .. ": the merchant's prices end once, after the record, with the scan's time")
		check(S.status and S.status:find("Prezzi aggiornati", 1, true) == 1, label .. ": prices updated, said at the end: " .. tostring(S.status))
		REF.Finish(before, list, S.Market(), scan.at)
		check(same(AzerothCapitalDB.scan, before.scan), label .. ": the same scan as in one go")
		check(same(AzerothCapitalDB.scans, before.scans), label .. ": the same other houses' scans")
		check(same(AzerothCapitalDB.history, before.history), label .. ": the same record of every house")
		check(same(AzerothCapitalDB.under, before.under), label .. ": the same undercuts")
		return reading, ending
	end
	local base = listings(600)
	scenario("first scan", start, function() mock.replicate = base end)
	-- Three hours later: units went, some items sold out.
	scenario("a pair", start + 3 * HOUR, function()
		local list = {}
		for k, r in ipairs(base) do
			if r.itemID and r.itemID % 9 ~= 0 and k % 4 ~= 0 then list[#list + 1] = r end
		end
		mock.replicate = list
	end)
	-- The next day, with days to drop: a string over a week old, one in
	-- part, one with its days out of order, an empty one.
	scenario("a new day", start + DAY + 4 * HOUR, function()
		local h = AzerothCapitalDB.history[ALLIANCE]
		local today = math.floor(mock.now / DAY)
		h.items[5001] = string.format("%d:100:90:5:0;%d:110:95:6:1", today - 12, today - 10)
		h.items[5002] = string.format("%d:100:90:5:0;%d:110:95:6:1;%d:120:99:7:2", today - 9, today - 3, today - 1)
		h.items[1005] = string.format("%d:300:200:9:1;%d:310:210:8:0;%d:290:190:7:3", today - 2, today - 4, today - 1)
		h.items[5003] = ""
		h.hours[today - 9] = 3
		mock.replicate = listings(600)
	end)
	-- An item whose last day comes after the scan's (a clock put back).
	scenario("out of order", start + DAY + 4 * HOUR + 20 * 60, function()
		local h = AzerothCapitalDB.history[ALLIANCE]
		local today = math.floor(mock.now / DAY)
		h.items[1007] = string.format("%d:300:200:9:1;%d:310:210:8:0", today - 1, today + 1)
		mock.replicate = listings(500)
	end)
	-- Blackwater: its own scan and record, the faction's kept.
	mock.position = BLACKWATER
	scenario("another house", start + DAY + 6 * HOUR, function() mock.replicate = listings(300, 3000) end)
	mock.position = nil
	-- Nine days later at home: Blackwater's record and scan are forgotten.
	scenario("a week later", start + 10 * DAY, function() mock.replicate = listings(400) end)
	check(AzerothCapitalDB.history[NEUTRAL] == nil and AzerothCapitalDB.scans[NEUTRAL] == nil, "a house not scanned for a week is forgotten")
	clock.perLook = 0
end

-- A failure while the record is worked out: the scan is in, the record as
-- it was, never half written (as an error in the record always left it).
do
	mock.now = mock.now + DAY
	local history = mock.serialize("h", AzerothCapitalDB.history)
	local scan0 = AzerothCapitalDB.scan
	local prepare = H.Prepare
	H.Prepare = function(scan, previous, pause)
		pause()
		error("broken record")
	end
	clock.perLook = 0.5
	local list = listings(200)
	scanHere(list)
	clock.perLook = 0
	H.Prepare = prepare
	check(AzerothCapitalDB.scan ~= scan0 and AzerothCapitalDB.scan.listings == #list - 3, "the scan is in")
	check(mock.serialize("h", AzerothCapitalDB.history) == history, "the record is as it was")
	check(not S.running and S.status:find("Prezzi aggiornati", 1, true) == 1, "and the scan ends")
	-- A failure in the scan's own work: nothing is written, and the watchdog
	-- gives the scan up a minute later.
	mock.now = mock.now + HOUR
	local scan = AzerothCapitalDB.scan
	local value = S.MarketValue
	S.MarketValue = function() error("broken sum") end
	mock.replicate = listings(50)
	S.requested, S.atAuctionHouse = nil, true
	S.Start()
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	for _ = 1, 10 do frame() end
	S.MarketValue = value
	check(S.running and S.job == nil and AzerothCapitalDB.scan == scan and mock.serialize("h", AzerothCapitalDB.history) == history, "a broken end writes nothing")
	mock.now = mock.now + 61
	check(S.Watchdog() and not S.running and S.acc == nil, "the watchdog gives it up")
	S.atAuctionHouse = false
end

-- -------------------------------------------- the listings of a frame
do
	mock.now = mock.now + DAY
	-- 9 µs a listing: the frame's 3 ms are used after 334, and the clock
	-- is looked at every 32 listings: 352 a frame.
	local COST = 0.009
	local SHARE = math.ceil(S.BUDGET / COST / 32) * 32
	clock.perListing = COST
	local list = listings(1500, 1000, 3)
	mock.replicate = list
	S.requested, S.atAuctionHouse = nil, true
	assert(S.Start())
	-- How often the status line (/ac scan's) changes, frame by frame.
	local said, last = 0, S.status
	local function heard()
		if S.status ~= last then said, last = said + 1, S.status end
	end
	local reads, work = {}, {}
	local index = 0
	local t0 = clock.ms
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	heard()
	reads[1], work[1] = S.index - index, clock.ms - t0
	while S.running and S.index < S.total do
		index = S.index
		local before = clock.ms + FRAME * 1000
		frame()
		heard()
		reads[#reads + 1], work[#work + 1] = S.index - index, clock.ms - before
	end
	local readingSaid = said
	while S.running do frame() end
	clock.perListing = 0
	local even, within = true, true
	for k = 1, #reads - 1 do
		if reads[k] ~= SHARE then even = false end
		if work[k] > S.BUDGET + 32 * COST + 1e-9 then within = false end
	end
	check(SHARE == 352 and #reads > 10 and even and reads[#reads] <= SHARE, "each frame reads what its share allows: " .. table.concat(reads, ","))
	check(within, "no frame reads past its share and one look of the clock")
	-- The status line: about four times a second while reading, not each frame.
	local seconds = #reads * FRAME
	check(readingSaid <= math.ceil(seconds * 4) + 2 and readingSaid < #reads / 3, string.format("the status line is said %d times in %d frames", readingSaid, #reads))
	check(AzerothCapitalDB.scan.listings == #list - 3, "every listing read")
	S.atAuctionHouse = false
end

-- ------------------------------------- bargains and trades, for any gold
-- The rules as they were: the bargains and the trades worked out over
-- every scanned item, on the gold there is at that moment; the market's
-- move over every item of the house, each call.
local REFDEALS = {}
do
	local function cutAt(market) return type(market) == "string" and market:match("neutral$") and 0.15 or 0.05 end
	local function name(id)
		local n = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
		if not n and C_Item and C_Item.GetItemInfo then n = C_Item.GetItemInfo(id) end
		return n or ("#" .. tostring(id))
	end
	local function deposit(id, n, p, market)
		local guard = ns.Guard
		return guard.ExpectedDepositLoss(guard.VendorPrice(id), n, p, type(market) == "string" and market:match("neutral$") ~= nil)
	end
	local function purse() return GetMoney() end
	local function walk(p, limit)
		local units, cost = 0, 0
		local flat = type(p) == "table" and p[5] or {}
		for k = 1, #flat - 1, 2 do
			if flat[k] <= limit then units, cost = units + flat[k + 1], cost + flat[k] * flat[k + 1] end
		end
		return units, cost
	end
	function REFDEALS.WorkDeals(market, scan)
		local cut, budget, out = cutAt(market), purse(), {}
		for id, p in pairs(scan.items) do
			local usual = H.Usual(id, market)
			local sold = usual and H.Sold(id, market)
			if sold and sold >= H.DEAL.sold then
				local base = math.min(usual, tonumber(p[4]) or usual)
				local sell = math.floor(base * H.DEAL.keep)
				local through = ns.Guard.SellThrough(sold, p[2])
				local net = math.floor(sell * (1 - cut)) - deposit(id, 1, through, market)
				local max = H.Ceiling(net, math.floor(base * (1 - H.DEAL.discount)), H.DEAL.discount)
				if max and p[1] <= max then
					local units = walk(p, max)
					local n = math.min(units, math.max(1, math.floor(sold * H.DEAL.share)))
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
					local deposits = deposit(id, bought, through, market)
					local profit = math.floor(bought * sell * (1 - cut)) - cost - deposits
					if bought > 0 and H.Worth(profit, cost, H.DEAL.discount) then
						-- (What makes the most of the purse first, at the price
						-- expected in three days: a line's cost and a sixtieth of
						-- the gold.)
						local today = tonumber(p[4]) or usual
						local later = math.floor(today ^ 0.35 * usual ^ 0.65 + 0.5)
						local gain = bought * math.max(math.floor(sell * (1 - cut)), math.floor(math.floor(later * H.DEAL.keep) * (1 - cut))) - cost - deposits
						out[#out + 1] = { i = id, n = bought, max = max, sell = sell, p = profit, cost = cost, name = name(id), sold = sold, deposits = deposits, w = gain / math.max(1, cost + budget / 60) }
					end
				end
			end
		end
		table.sort(out, function(a, b) if a.w ~= b.w then return a.w > b.w end if a.p ~= b.p then return a.p > b.p end return a.i < b.i end)
		return out
	end
	function REFDEALS.WorkCarry(here, there, scan, dest)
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
					local deposits = deposit(id, bought, ns.Guard.SellThrough(sold, q and q[2] or 0), there)
					local profit = math.floor(bought * net) - cost - deposits
					if bought > 0 and profit >= H.CARRY.profit then
						local ahead, there2 = 0, q and q[5] or {}
						for k = 1, #there2 - 1, 2 do if there2[k] < sell then ahead = ahead + there2[k + 1] end end
						out[#out + 1] = {
							i = id, n = bought, max = max, sell = sell, p = profit, cost = cost,
							at = here:match("(%a+)$"), to = there:match("(%a+)$"),
							d = math.max(1, math.ceil(bought / sold)), sold = sold, ahead = ahead, name = name(id), age = mock.now - (tonumber(dest.at) or 0),
						}
					end
				end
			end
		end
		table.sort(out, function(a, b) if a.p ~= b.p then return a.p > b.p end return a.i < b.i end)
		return out
	end
	function REFDEALS.Trend(market)
		local h = AzerothCapitalDB.history and AzerothCapitalDB.history[market]
		if not h then return nil end
		local up, down, flat, changes = 0, 0, 0, {}
		for _, s in pairs(h.items) do
			local days = REF.parse(s)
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
	function REFDEALS.Movers(market, limit)
		local h = AzerothCapitalDB.history and AzerothCapitalDB.history[market]
		local out = {}
		for id, s in pairs(h and h.items or {}) do
			local days = REF.parse(s)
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
	function REFDEALS.Best(market, limit)
		local h = AzerothCapitalDB.history and AzerothCapitalDB.history[market]
		local out = {}
		for id, s in pairs(h and h.items or {}) do
			local days = REF.parse(s)
			local last = days[#days]
			local sold = last and H.Sold(id, market)
			local price = sold and sold > 0 and (H.Usual(id, market) or (last[2] > 0 and last[2]) or nil)
			if price then out[#out + 1] = { i = id, day = math.floor(sold * price) } end
		end
		table.sort(out, function(a, b) if a.day ~= b.day then return a.day > b.day end return a.i < b.i end)
		while #out > (limit or 10) do table.remove(out) end
		return out
	end
end

-- A week at two houses: per item a usual price, sales a day, and today's
-- scans with units on sale under it, some far under.
local function week(market, first, n, today, ids)
	local h = { day = today, hours = {}, items = {} }
	for d = today - 6, today do h.hours[d] = 1.5 + (d % 3) * 0.7 end
	for k = 1, n do
		local id = first + k
		ids[#ids + 1] = id
		local usual = 200 + (k * 7919) % 30000
		local parts = {}
		for d = today - 6, today do
			if rand(10) > 2 then
				local mv = rand(10) == 1 and 0 or math.floor(usual * (0.85 + rand(30) / 100))
				parts[#parts + 1] = string.format("%d:%d:%d:%d:%d", d, mv, math.floor(mv * 0.9), rand(60) - 1, rand(25) - 1)
			end
		end
		h.items[id] = #parts > 0 and table.concat(parts, ";") or nil
	end
	AzerothCapitalDB.history[market] = h
end
local function todayScan(market, at, ids)
	local items = {}
	for _, id in ipairs(ids) do
		if rand(10) > 1 then
			local base = 200 + ((id % 1000) * 7919) % 30000
			local flat, units = {}, 0
			local price = math.floor(base * (0.4 + rand(80) / 100))
			for _ = 1, rand(5) do
				local u = rand(30)
				flat[#flat + 1], flat[#flat + 2] = price, u
				units = units + u
				price = price + rand(math.max(1, math.floor(base / 10)))
			end
			items[id] = { flat[1], units + rand(20) - 1, #flat / 2, math.floor(base * (0.8 + rand(40) / 100)), flat }
		end
	end
	return { at = at, market = market, listings = 1, items = items }
end
local function deals(list)
	local out = {}
	for k, l in ipairs(list) do out[k] = l end
	return out
end

do
	mock.now = mock.now + 30 * DAY
	mock.position = nil
	local today = math.floor(mock.now / DAY)
	AzerothCapitalDB.history, AzerothCapitalDB.scans = {}, {}
	local here = {}
	week(ALLIANCE, 20000, 700, today, here)
	week(NEUTRAL, 20000, 700, today, {})
	local scan = todayScan(ALLIANCE, mock.now - 600, here)
	local dest = todayScan(NEUTRAL, mock.now - 5 * HOUR, here)
	AzerothCapitalDB.scan, AzerothCapitalDB.scans = scan, { [NEUTRAL] = dest }
	-- Merchants buy some of them (deposits to lose); one loads later.
	for k = 1, 700, 7 do
		local id = 20000 + k
		mock.itemInfo[id] = { "Good " .. id, 1, 20, 0, 20, 5 + k % 40, 7, 0, 0 }
		mock.cachedItems[id] = true
	end
	local late = 20000 + 3
	mock.itemInfo[late] = { "Late Good", 1, 20, 0, 20, 300, 7, 0, 0 }
	-- Gold from none to plenty, and amounts at the edges of a purchase.
	local golds = { 0, 1, 2, 99, 100, 101, 999, 1000, 5000, 12345, 99999, 100000, 1000000, 10000000, 2147483647 }
	for _ = 1, 50 do golds[#golds + 1] = rand(3000000) end
	for k, l in ipairs(REFDEALS.WorkDeals(ALLIANCE, scan)) do
		if k % 3 == 1 and k <= 30 then
			for _, d in ipairs({ l.cost - 1, l.cost, l.cost + 1 }) do golds[#golds + 1] = math.max(0, d) end
		end
	end
	local some, equal, carryEqual, carrySome, work = 0, true, true, 0, true
	for k, gold in ipairs(golds) do
		mock.player.money = gold
		if k == 60 then mock.cachedItems[late] = true end -- its merchant price loads
		local ref = REFDEALS.WorkDeals(ALLIANCE, scan)
		if not same(deals(H.Deals(ALLIANCE, 100000)), ref) then equal = false io.stderr:write("  deals differ at gold " .. gold .. "\n") end
		if k % 10 == 0 and not same(H.WorkDeals(ALLIANCE, scan), ref) then work = false end
		local refCarry = REFDEALS.WorkCarry(ALLIANCE, NEUTRAL, scan, dest)
		if not same(deals(H.Carry(100000)), refCarry) then carryEqual = false io.stderr:write("  trades differ at gold " .. gold .. "\n") end
		if #ref > 0 then some = some + 1 end
		if #refCarry > 0 then carrySome = carrySome + 1 end
	end
	check(some > #golds / 2 and carrySome > #golds / 2, string.format("the world has bargains (%d golds) and trades (%d golds)", some, carrySome))
	check(equal, "the bargains are the same for every gold")
	check(work, "and so are the bargains worked out for a scan in hand")
	check(carryEqual, "the trades to carry are the same for every gold")
	check(same(deals(H.Deals(ALLIANCE, 3)), (function() local r = REFDEALS.WorkDeals(ALLIANCE, scan) return { r[1], r[2], r[3] } end)()), "the first three when three are asked")

	-- A gold change works out only the few candidates: no item's days read.
	local gmatch, reads = string.gmatch, 0
	string.gmatch = function(...) reads = reads + 1 return gmatch(...) end
	mock.player.money = mock.player.money + 7
	H.Deals(ALLIANCE)
	H.Carry()
	string.gmatch = gmatch
	check(reads == 0, "a coin more reads no item's days: " .. reads)

	-- A new scan of the house, a new record: worked out again.
	local scan2 = todayScan(ALLIANCE, mock.now - 60, here)
	H.Record(scan2, scan)
	AzerothCapitalDB.scan, AzerothCapitalDB.scans = scan2, { [NEUTRAL] = dest }
	check(same(deals(H.Deals(ALLIANCE, 100000)), REFDEALS.WorkDeals(ALLIANCE, scan2)), "a new scan: the bargains follow it")
	check(same(deals(H.Carry(100000)), REFDEALS.WorkCarry(ALLIANCE, NEUTRAL, scan2, dest)), "and the trades")
	-- The other house's record changes: the trades follow it.
	local destScan2 = todayScan(NEUTRAL, mock.now - 30, here)
	H.Record(destScan2, dest)
	AzerothCapitalDB.scans[NEUTRAL] = destScan2
	check(same(deals(H.Carry(100000)), REFDEALS.WorkCarry(ALLIANCE, NEUTRAL, scan2, destScan2)), "the other house's new scan: the trades follow it")
	-- A record written with no new scan kept (a scan of its own, no hours
	-- added): at the next coin, the figures are the new record's.
	H.Record(todayScan(ALLIANCE, mock.now - 20, here))
	H.Record(todayScan(NEUTRAL, mock.now - 20, here))
	AzerothCapitalDB.scan, AzerothCapitalDB.scans = scan2, { [NEUTRAL] = destScan2 }
	mock.player.money = mock.player.money + 1
	check(same(deals(H.Deals(ALLIANCE, 100000)), REFDEALS.WorkDeals(ALLIANCE, scan2)), "a record written again: the bargains follow it")
	check(same(deals(H.Carry(100000)), REFDEALS.WorkCarry(ALLIANCE, NEUTRAL, scan2, destScan2)), "and the trades")
end

-- ----------------------------------------- the market's move, kept
do
	local market = ALLIANCE
	local function sameFigures(label)
		check(same(H.Trend(market), REFDEALS.Trend(market)), label .. ": the market's move")
		check(same(H.Movers(market, 6), REFDEALS.Movers(market, 6)) and same(H.Movers(market), REFDEALS.Movers(market)), label .. ": the movers")
		check(same(H.Best(market, 7), REFDEALS.Best(market, 7)) and same(H.Best(market, 250), REFDEALS.Best(market, 250)), label .. ": the most traded")
		check(same(H.Movers(market, 400), REFDEALS.Movers(market, 400)), label .. ": a long list of movers")
	end
	sameFigures("the week")
	local gmatch, reads = string.gmatch, 0
	string.gmatch = function(...) reads = reads + 1 return gmatch(...) end
	for _ = 1, 3 do H.Trend(market) H.Movers(market, 6) H.Best(market, 7) end
	string.gmatch = gmatch
	check(reads == 0, "asked again with nothing new: kept, no item read: " .. reads)
	-- A scan of the day: worked out again.
	local ids = {}
	for id in pairs(AzerothCapitalDB.history[market].items) do ids[#ids + 1] = id end
	table.sort(ids)
	mock.now = mock.now + 2 * HOUR
	local scan3 = todayScan(market, mock.now, ids)
	H.Record(scan3, AzerothCapitalDB.scan)
	AzerothCapitalDB.scan = scan3
	sameFigures("a new scan")
	-- A scan of the day that pairs with none (no hours added): still new.
	mock.now = mock.now + 7 * HOUR
	local lone = todayScan(market, mock.now, ids)
	H.Record(lone)
	AzerothCapitalDB.scan = lone
	sameFigures("a scan of its own")
	-- The next day: today's figures become yesterday's.
	mock.now = mock.now + DAY
	local scan4 = todayScan(market, mock.now, ids)
	H.Record(scan4, scan3)
	AzerothCapitalDB.scan = scan4
	sameFigures("a new day")
	-- A record replaced whole (another character's file): worked out again.
	AzerothCapitalDB.history = copy(AzerothCapitalDB.history)
	AzerothCapitalDB.history[market].items[ids[1]] = nil
	sameFigures("another record")
	-- Days out of order: the full parse's last two days.
	AzerothCapitalDB.history[market].items[ids[2]] = string.format("%d:500:400:30:9;%d:300:200:30:9", math.floor(mock.now / DAY), math.floor(mock.now / DAY) - 1)
	AzerothCapitalDB.history = copy(AzerothCapitalDB.history)
	sameFigures("days out of order")
	check(H.Trend(NEUTRAL .. "x") == nil and #H.Movers(NEUTRAL .. "x") == 0 and #H.Best(NEUTRAL .. "x") == 0, "a house with no record: nothing")
end

-- After a scan, the end works out ahead what the panels ask first: the
-- bargains and the market's move cost no item read in the frame that
-- shows the new prices.
do
	mock.now = mock.now + 20 * 60
	local ids = {}
	for id in pairs(AzerothCapitalDB.history[ALLIANCE].items) do ids[#ids + 1] = id end
	table.sort(ids)
	local list = {}
	for _, id in ipairs(ids) do
		local base = 200 + ((id % 1000) * 7919) % 30000
		list[#list + 1] = { itemID = id, count = 2, buyout = math.floor(base * 0.5) * 2 }
		list[#list + 1] = { itemID = id, count = 100, buyout = base * 100 }
	end
	clock.perLook = 0.2
	local reads, gmatch, inEnd = 0, string.gmatch, false
	string.gmatch = function(...) if inEnd then reads = reads + 1 end return gmatch(...) end
	local refreshChips = ns.NativeAuction.RefreshChips
	local shown
	ns.NativeAuction.RefreshChips = function(...)
		inEnd = true
		shown = { deals = H.Deals(), trend = H.Trend(), movers = H.Movers(nil, 6), best = H.Best(nil, 7) }
		inEnd = false
		return refreshChips(...)
	end
	scanHere(list)
	ns.NativeAuction.RefreshChips = refreshChips
	string.gmatch = gmatch
	clock.perLook = 0
	check(shown and #shown.deals > 0, "the bargains of the new scan are there at its end")
	check(reads == 0, "worked out ahead: no item read when the prices are shown: " .. reads)
	check(same(shown.deals, deals((function() local r, out = REFDEALS.WorkDeals(ALLIANCE, AzerothCapitalDB.scan), {} for k = 1, math.min(20, #r) do out[k] = r[k] end return out end)())),
		"and they are the rule's")
	check(same(shown.trend, REFDEALS.Trend(ALLIANCE)) and same(shown.movers, REFDEALS.Movers(ALLIANCE, 6)) and same(shown.best, REFDEALS.Best(ALLIANCE, 7)), "the market's move too")
end

io.write(string.format("frame tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
