-- Tests of what the addon remembers of the houses it scans (History.lua,
-- Scan.lua): one scan per house, a week of prices per item, sales a day
-- estimated between scans, and the bargains and trades worked out from
-- them without the desktop app. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_history.lua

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
local function near(a, b) return type(a) == "number" and math.abs(a - b) < 1e-6 end
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
AzerothCapitalAppData = nil
local H, S = ns.History, ns.Scan
local HOUR, DAY = 3600, 86400
local ALLIANCE, NEUTRAL = "eu/normal/alliance", "eu/normal/neutral"

-- A scanned item as Scan.lua sums it up: lowest, units, auctions, market
-- value, then the cheapest price levels (price, units, …).
local function item(levels, mv, qty)
	local flat, units = {}, 0
	for _, l in ipairs(levels) do
		flat[#flat + 1], flat[#flat + 2] = l[1], l[2]
		units = units + l[2]
	end
	return { levels[1][1], qty or units, #levels, mv or levels[1][1], flat }
end
local function scanOf(market, at, items) return { at = at, market = market, listings = 1, items = items } end

-- ---------------------------------------------------------- what went
do
	local gone = H.Gone(
		{ [1] = item({ { 100, 10 }, { 110, 5 } }), [2] = item({ { 100, 10 } }), [3] = item({ { 100, 10 } }), [4] = item({ { 100, 4 } }) },
		{ [1] = item({ { 100, 4 }, { 110, 5 }, { 120, 3 } }), [2] = item({ { 95, 10 } }), [4] = item({ { 100, 9 } }) })
	check(gone[1] == 3, "units gone from the cheapest prices, less the new ones")
	check(gone[2] == nil, "taken down and put back cheaper: nothing went")
	check(gone[3] == 10, "sold out: every unit went")
	check(gone[4] == nil, "more on sale than before: nothing counted")
	-- Five levels kept of a longer book: only up to the price both scans see.
	local before = item({ { 100, 10 }, { 110, 10 }, { 120, 10 }, { 130, 10 }, { 140, 10 } }, nil, 100)
	local after = item({ { 120, 10 }, { 130, 10 }, { 140, 10 }, { 150, 10 }, { 160, 10 } }, nil, 80)
	check(H.Gone({ [5] = before }, { [5] = after })[5] == 20, "a book kept in part is compared up to the price both scans see")
end

-- ------------------------------------------------- days, usual, sales
local t0 = mock.now - (mock.now % DAY) + 6 * HOUR -- 6:00 of a day
do
	AzerothCapitalDB.history, AzerothCapitalDB.scan, AzerothCapitalDB.scans = nil, nil, nil
	local function rec(at, q765, q2447, previous)
		local s = scanOf(ALLIANCE, at, { [765] = item({ { q765[1], q765[2] } }), [2447] = item({ { 100, q2447 }, { 150, 10 } }) })
		H.Record(s, previous)
		return s
	end
	local a = rec(t0, { 200, 5 }, 20)
	local b = rec(t0 + 2 * HOUR, { 200, 5 }, 12, a)
	mock.now = t0 + 2 * HOUR
	-- Two hours watched and eight units gone, the item not on sale at a kept
	-- scan: weighed as one auction is (half a unit a day, four hours of it).
	local w2 = H.RhythmHours(t0, t0 + 2 * HOUR)
	local s = H.Sales(2447, ALLIANCE)
	check(s and near(s.day, (8 + 0.5 * 4 / 24) / (w2 + 4) * 24) and s.basis == "about" and near(s.hours, 2), "two hours of scans: a figure said as about")
	local c = rec(t0 + 4 * HOUR, { 200, 5 }, 4, b)
	local sold, hours = H.Sold(2447, ALLIANCE)
	-- 06:00 to 10:00 hold 3.023 hours of an average day's sales (the
	-- hours' rhythm): 16 units in them are 127 a day (96 in proportion).
	check(near(H.RhythmHours(t0, t0 + 4 * HOUR), 3.023), "the morning's hours weighed by the rhythm")
	check(near(sold, (16 + 0.5 * 4 / 24) / (3.023 + 4) * 24) and near(hours, 4), "16 units in the 4 morning hours, against an auction's half a unit a day: " .. tostring(sold))
	check(H.Sold(765, ALLIANCE) == nil, "an item seen with nothing gone, not known to be on sale: unknown, never none")
	check(H.Sold(999, ALLIANCE) == nil and H.Sales(999, ALLIANCE) == nil, "an item never seen: unknown")
	-- A scan far from the one before says nothing of sales.
	rec(t0 + 14 * HOUR, { 200, 5 }, 0, c)
	check(near(H.Hours(ALLIANCE), 4), "ten hours apart: not a pair")
	check(H.Usual(765, ALLIANCE) == nil, "one day of prices: no usual price yet")
	rec(t0 + DAY, { 220, 5 }, 20)
	rec(t0 + 2 * DAY, { 180, 5 }, 20)
	check(H.Usual(765, ALLIANCE) == 200, "three days: the median of the daily values")
	local week = H.Week(765, ALLIANCE)
	check(week and #week == 3 and week[1] == 200 and week[3] == 180, "the week for the chart, oldest first")
	check(near(H.Change(765, ALLIANCE), (180 - 220) / 220 * 100), "the change since the day before")
	-- The tooltip's figures, without the app: the house the player is at.
	mock.now = t0 + 2 * DAY
	local usual, source = ns.Usual(765)
	check(usual == 200 and source == "scans", "the usual price from the addon's own scans")
	-- Days older than a week go.
	rec(t0 + 9 * DAY, { 300, 5 }, 20)
	local days = H.Days(765, ALLIANCE)
	check(#days == 2 and days[1][1] == math.floor((t0 + 2 * DAY) / DAY), "a week kept: older days pruned")
	check(H.Sold(2447, ALLIANCE) == nil, "the hours of old scan pairs go with them")
end

-- A record kept before the hours were weighed: its days count their hours
-- as they are, today's earlier ones included.
do
	AzerothCapitalDB.history, AzerothCapitalDB.scan, AzerothCapitalDB.scans = nil, nil, nil
	local day = math.floor(t0 / DAY)
	AzerothCapitalDB.history = { [ALLIANCE] = { day = day, hours = { [day - 1] = 10, [day] = 2 }, items = { [2447] = string.format("%d:100:90:20:30;%d:100:90:20:6", day - 1, day) } } }
	local a = scanOf(ALLIANCE, t0 + 14 * HOUR, { [2447] = item({ { 100, 10 } }) })
	local b = scanOf(ALLIANCE, t0 + 16 * HOUR, { [2447] = item({ { 100, 4 } }) })
	H.Record(a)
	H.Record(b, a)
	local w = H.RhythmHours(t0 + 14 * HOUR, t0 + 16 * HOUR)
	local h = AzerothCapitalDB.history[ALLIANCE]
	check(near(h.weight[day], 2 + w) and h.weight[day - 1] == nil and near(h.hours[day], 4), "today's earlier hours as they are, the new pair weighed")
	local sold, hours = H.Sold(2447, ALLIANCE)
	check(near(sold, (30 + 6 + 6 + 0.5 * 4 / 24) / (10 + 2 + w + 4) * 24) and near(hours, 14), "the old day by its hours, today by its weights")
	check(H.Sales(2447, ALLIANCE).basis == "seen", "fourteen hours watched outweigh the starting figure: seen")
end

-- --------------------------------------- none seen is not nobody buys
-- «None seen selling» is not «nobody buys it»: what the scans saw going is
-- weighed against what an item with as many auctions usually sells.
do
	AzerothCapitalDB.history, AzerothCapitalDB.scan, AzerothCapitalDB.scans = nil, nil, nil
	mock.position = nil
	local was = mock.now
	local at = mock.now - (mock.now % DAY) + 18 * HOUR
	local RING, CLOTH, NOBODY = 11980, 2589, 4001
	local cloth = {}
	for k = 1, 30 do cloth[k] = { 200 + k, 20 } end
	local function world(gone)
		-- One ring at 64s; thirty stacks of cloth; `gone` stacks bought.
		local levels = {}
		for k = 1 + (gone or 0), 30 do levels[#levels + 1] = cloth[k] end
		return { [RING] = item({ { 6400, 1 } }), [CLOTH] = item(levels) }
	end
	mock.now = at
	local a = scanOf(ALLIANCE, at, world())
	H.Record(a)
	AzerothCapitalDB.scan = a
	-- One scan, not an hour watched: the first evening has figures, and
	-- says they are about.
	local one, many = H.Sales(RING, ALLIANCE), H.Sales(CLOTH, ALLIANCE)
	check(one and one.day == 0.5 and near(one.chance, 0.57) and one.basis == "about" and one.hours == 0, "one auction: half a unit a day, a little over one chance in two within two days")
	check(many and many.day == 19 and near(many.chance, 0.965) and many.basis == "about", "thirty auctions: about nineteen a day")
	check(H.Sales(NOBODY, ALLIANCE) == nil and H.Sold(NOBODY, ALLIANCE) == nil, "nobody sells it and nothing was seen: nothing said")
	check(ns.SalesSource(CLOTH) == "listed" and has(ns.SalesLine(CLOTH, 19), "Se ne vendono circa 19 al giorno (stima da quante aste ci sono)"), "the words say where it comes from: " .. tostring(ns.SalesLine(CLOTH, 19)))
	-- Two scans five hours apart: the ring did not go, ten stacks did.
	mock.now = at + 5 * HOUR
	local b = scanOf(ALLIANCE, mock.now, world(10))
	H.Record(b, a)
	AzerothCapitalDB.scan = b
	local w = H.RhythmHours(at, at + 5 * HOUR)
	one, many = H.Sales(RING, ALLIANCE), H.Sales(CLOTH, ALLIANCE)
	check(one.basis == "seen" and one.day > 0 and one.day < 0.5 and one.chance < 0.57 and one.chance > 0.3, "five hours without a sale lower the ring's figure, never to none: " .. one.day)
	check(near(many.day, (200 + 6.5 * 4 / 24) / (w + 4) * 24) and many.chance > 0.99, "what was seen going carries the cloth's: " .. many.day)
	check(ns.SalesSource(CLOTH) == "scans", "and it is the scans' estimate now")
	-- A ring worth 64s whose merchant pays 6s: to the auction house, though
	-- no scan saw one go.
	mock.itemInfo[RING], mock.cachedItems[RING] = { "Test Ring", 2, 40, 0, 1, 642, 4, 0, 1 }, true
	ns.Touch()
	local v = ns.Guard.Outlet(RING)
	check(v and v.outlet == "auction" and v.sells and v.auction > 4000, "a good item is not sent to the merchant for lack of seen sales: " .. tostring(v and v.outlet))
	local de = ns.Disenchant.Value({ ask = v.ask, sold = v.sold, cut = 500, lost = 0, vendor = 642, r = {} })
	check(de.sells and de.best ~= "merchant" and de.best ~= "none", "nor by the disenchant line")
	-- Its price under the merchant's: the merchant wins, on price.
	mock.itemInfo[RING][6] = 6300
	ns.Touch()
	check(ns.Guard.Outlet(RING).outlet == "merchant", "the merchant wins only on price")
	mock.itemInfo[RING], mock.cachedItems[RING] = nil, nil
	-- At Blackwater, its own column.
	mock.position = { map = 1434, x = 0.27, y = 0.77, name = "Stranglethorn" }
	local n = scanOf(NEUTRAL, mock.now, world())
	AzerothCapitalDB.scans = { [ALLIANCE] = b }
	AzerothCapitalDB.scan = n
	check(H.Sales(RING, NEUTRAL).day == 0.3 and H.Sales(CLOTH, NEUTRAL).day == 80, "Blackwater's own figures")
	mock.position = nil
	-- The columns grow with the auctions, both of them.
	for _, side in ipairs({ "faction", "neutral" }) do
		local t = H.LISTED[side]
		check(#t.day == #H.LISTED.upTo + 1 and #t.chance == #t.day, "a figure for every step: " .. side)
		for k = 2, #t.day do check(t.day[k] > t.day[k - 1] and t.chance[k] >= t.chance[k - 1] and t.chance[k] < 1, "more auctions, more sales: " .. side .. " " .. k) end
	end
	mock.now = was
end

-- ------------------------------------------------ figures out of date
-- A house last scanned over eight days ago says nothing of today: no usual
-- price, no sales a day.
do
	AzerothCapitalDB.history, AzerothCapitalDB.scan, AzerothCapitalDB.scans = nil, nil, nil
	local day = math.floor(mock.now / DAY)
	local function days(first) return string.format("%d:100:90:20:30;%d:110:90:20:30;%d:120:90:20:30", first, first + 1, first + 2) end
	local function record(first)
		AzerothCapitalDB.history = { [ALLIANCE] = { day = first + 2, hours = { [first] = 8, [first + 1] = 8, [first + 2] = 8 }, items = { [2447] = days(first) },
			variants = { [2447] = { bear = days(first) } } } }
	end
	record(day - 8)
	check(H.Usual(2447, ALLIANCE) == 110 and H.Sold(2447, ALLIANCE) ~= nil and near(H.Hours(ALLIANCE), 24), "eight days old: still counted")
	record(day - 9)
	check(H.Usual(2447, ALLIANCE) == nil and near(H.Hours(ALLIANCE), 16), "one of its three days is nine days old: no usual price")
	check(H.VariantUsual(2447, "bear", ALLIANCE) == nil, "nor for a variant")
	check(near(H.Sold(2447, ALLIANCE), (60 + 0.5 * 4 / 24) / (16 + 4) * 24), "the units and the hours of the days left")
	record(day - 20)
	check(H.Sold(2447, ALLIANCE) == nil and H.Hours(ALLIANCE) == 0, "three weeks later: nothing")
	local scan = scanOf(ALLIANCE, mock.now, { [2447] = item({ { 50, 5 }, { 100, 50 } }, 100) })
	check(#H.WorkDeals(ALLIANCE, scan) == 0, "and no bargain from it")
	record(day - 3)
	check(#H.WorkDeals(ALLIANCE, scan) == 0, "gear seen in versions: none, whatever the days")
	AzerothCapitalDB.history[ALLIANCE].variants = nil
	check(#H.WorkDeals(ALLIANCE, scan) == 1, "with days of this week there is one")
	AzerothCapitalDB.history = nil
end

-- ------------------------------------------------- one scan per house
do
	AzerothCapitalDB.history, AzerothCapitalDB.scan, AzerothCapitalDB.scans = nil, nil, nil
	S.requested = nil
	mock.position = nil
	mock.fire("AUCTION_HOUSE_SHOW")
	mock.replicate = { { itemID = 2447, count = 20, buyout = 2000 } }
	check(S.Start(), "scan at home")
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(AzerothCapitalDB.scan.market == ALLIANCE, "the newest scan is the faction's")
	-- To Blackwater: its scan becomes the newest, the faction's is kept.
	mock.now = mock.now + 20 * 60
	mock.position = { map = 1434, x = 0.27, y = 0.77, name = "Stranglethorn" }
	S.requested = nil
	mock.fire("AUCTION_HOUSE_SHOW")
	mock.replicate = { { itemID = 2447, count = 10, buyout = 1500 } }
	check(S.Start(), "scan at Blackwater")
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(AzerothCapitalDB.scan.market == NEUTRAL and AzerothCapitalDB.scans[ALLIANCE] ~= nil, "Blackwater's scan the newest, the faction's kept")
	check(S.ForHouse(ALLIANCE).items[2447][1] == 100 and S.ForHouse(NEUTRAL).items[2447][1] == 150, "each house's own scan")
	check(ns.GetPrice(2447) == 150, "at Blackwater, its prices")
	mock.position = nil
	check(ns.GetPrice(2447) == 100, "back home, the faction's prices")
	check(has(S.AgeText(), "min fa") and not has(S.AgeText(), "Blackwater"), "the age of this house's scan")
	-- Back at the faction's house: its new scan pairs with its old one.
	mock.now = mock.now + 40 * 60
	S.requested = nil
	mock.fire("AUCTION_HOUSE_SHOW")
	mock.replicate = { { itemID = 2447, count = 14, buyout = 1400 } }
	check(S.Start(), "scan at home again")
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(AzerothCapitalDB.scans[ALLIANCE] == nil and AzerothCapitalDB.scans[NEUTRAL] ~= nil, "the faction's scan is the newest again, Blackwater's kept")
	local days = H.Days(2447, ALLIANCE)
	check(#days == 1 and days[1][5] == 6, "six units went at home between its two scans, Blackwater's in between")
	-- A house not scanned for over a week is forgotten.
	mock.now = mock.now + 8 * DAY
	check(S.ForHouse(NEUTRAL) == nil, "a house's scan is kept a week")
end

-- -------------------------------------------------- deposits lost
do
	local G = ns.Guard
	AzerothCapitalDB.depositRate = nil
	check(G.ExpectedDepositLoss(100, 2, 0.5, false) == 105, "a 24 h deposit (60 % of 2 × 1s) lost in 1/2 + 1/4 + 1/8 of the cases")
	check(G.ExpectedDepositLoss(100, 2, 1, false) == 0 and G.ExpectedDepositLoss(100, 2, 0, false) == 360, "sure to sell: nothing lost; never sells: three deposits")
	check(G.ExpectedDepositLoss(100, 2, 0.5, true) == 525, "Blackwater: five times the faction's deposit")
	check(G.ExpectedDepositLoss(nil, 2, 0.5, false) == 0, "an item merchants do not buy has no deposit")
	check(G.SellThrough(nil, 10) == 0.5 and G.SellThrough(0, 1) == 0.05 and G.SellThrough(100) > 0.6 and G.SellThrough(100, 100) < G.SellThrough(100, 10) and G.SellThrough(100, 10) == G.SellThrough(100), "the chance a unit sells in a day: bounded, less with the lot, one unit at the usual lot's (the figures: test_parity.lua)")
	-- The rate the game really asked replaces the schedule's.
	AzerothCapitalDB.depositRate = { neutral = 2.5 }
	check(G.DepositRate(true) == 2.5 and G.DepositRate(false) == 0.60, "the rate seen in game for Blackwater, the schedule's for the faction")
	AzerothCapitalDB.depositRate = nil
end

-- --------------------------------------------------------- the watchdog
do
	S.running, S.acc, S.checkAt, S.progressAt = true, {}, nil, mock.now
	S.Recheck()
	check(S.running and S.checkAt == nil, "a check within the minute leaves a running scan alone")
	-- A read that broke after a first check: the next look at the house
	-- gives it up, so the automatic scan is not blocked.
	mock.now = mock.now + 120
	AzerothCapitalDB.settings.autoScan = true
	S.atAuctionHouse = true
	check(S.AutoScanDue() and not S.running, "a stalled scan is given up before the automatic one")
	-- The window left open: asked again every minute, never in a fight nor
	-- under the player's hand (a purchase page, goods in the sell window).
	local start, starts, combat, frame, ticker = S.Start, 0, ns.InCombat, AuctionHouseFrame, C_Timer.NewTicker
	local every, tick, cancelled
	C_Timer.NewTicker = function(seconds, f) every, tick = seconds, f return { Cancel = function() cancelled = true end } end
	S.Start = function() starts = starts + 1 end
	S.atAuctionHouse, AuctionHouseFrame = false, nil
	AzerothCapitalDB.scan, AzerothCapitalDB.scans = { at = mock.now - 20 * 60, items = {}, market = S.Market() }, nil
	mock.fire("AUCTION_HOUSE_SHOW")
	check(every == S.AGAIN and tick and starts == 0, "opened 20 minutes after a scan: not yet, asked again every minute: " .. tostring(every) .. " " .. starts)
	tick()
	check(starts == 0, "a minute later it is still too soon")
	mock.now = mock.now + 11 * 60
	ns.InCombat = function() return true end
	tick()
	check(starts == 0, "due, but in a fight: no")
	ns.InCombat = combat
	local page = { IsShown = function() return true end }
	AuctionHouseFrame = { CommoditiesBuyFrame = page }
	tick()
	check(starts == 0, "due, but a purchase page is open: no")
	AuctionHouseFrame = { ItemSellFrame = { IsShown = function() return true end, GetItem = function() return {} end } }
	tick()
	check(starts == 0, "due, but an item is in the sell window: no")
	AuctionHouseFrame = { ItemSellFrame = { IsShown = function() return true end, GetItem = function() return nil end } }
	tick()
	check(starts == 1, "due and nothing under way: the house is read again: " .. starts)
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(cancelled and S.again == nil, "the window closed: nothing asked any more")
	tick()
	check(starts == 1, "and a late tick reads nothing")
	S.Start, AuctionHouseFrame, C_Timer.NewTicker = start, frame, ticker
	AzerothCapitalDB.settings.autoScan = false
	S.atAuctionHouse = false
end

-- ------------------------------------------------ bargains and trades
do
	AzerothCapitalDB.history, AzerothCapitalDB.scan, AzerothCapitalDB.scans = nil, nil, nil
	mock.position = nil
	mock.player.money = 1000000
	local start = mock.now - (mock.now % DAY) + 6 * HOUR
	-- Three days at each house: two scans two hours apart, ten units going
	-- between them: 120 a day.
	local last = {}
	local function day(d, market, id, price, units, gone)
		local a = scanOf(market, start + d * DAY, { [id] = item({ { price, units } }) })
		H.Record(a, last[market])
		local b = scanOf(market, start + d * DAY + 2 * HOUR, { [id] = item({ { price, units - gone } }) })
		H.Record(b, a)
		last[market] = b
	end
	for d = 0, 2 do
		day(d, ALLIANCE, 3000, 1000, 50, 10)
		day(d, NEUTRAL, 4000, 10000, 30, 10)
	end
	-- Today at home: three units far under the usual 10s.
	mock.now = start + 3 * DAY
	local home = scanOf(ALLIANCE, mock.now, {
		[3000] = item({ { 650, 3 }, { 1000, 47 } }, 888),
		[4000] = item({ { 6000, 5 } }),
	})
	H.Record(home, last[ALLIANCE])
	AzerothCapitalDB.scans = { [NEUTRAL] = last[NEUTRAL] }
	AzerothCapitalDB.scan = home
	local deals = H.Deals(ALLIANCE)
	local d = deals[1]
	-- 20 % under 8s 88c is 7s 10c, but a unit resold at 8s 70c nets 8s 26c
	-- after the cut: 20 % of what it cost only up to 6s 88c.
	check(#deals == 1 and d.i == 3000 and d.n == 3 and d.max == 688 and d.sell == 870, "a bargain: 20 % under the lower of the usual and today's value, netting 20 %: " .. tostring(d and d.max))
	check(d and d.p == math.floor(3 * 870 * (1 - 0.05)) - 1950, "its profit, net of the cut")
	-- At 7s a unit nets 18 % of its price: not the 20 % a bargain states.
	local dear = scanOf(ALLIANCE, mock.now, { [3000] = item({ { 700, 3 }, { 1000, 47 } }, 888) })
	check(#H.WorkDeals(ALLIANCE, dear) == 0, "under the discount but netting 18 %: no bargain")
	mock.player.money = 1500
	check(H.Deals(ALLIANCE)[1].n == 2, "no more than the gold there is")
	-- An item merchants buy: its deposits, lost while it waits to sell,
	-- come off the profit.
	mock.itemInfo[3000], mock.cachedItems[3000] = { "Test Herb", 1, 5, 0, 20, 10, 7, 9, 0 }, true
	mock.player.money = 999999
	local withDeposit = H.Deals(ALLIANCE)[1]
	local p = ns.Guard.SellThrough(withDeposit.sold)
	local lost = (1 - p) + (1 - p) ^ 2 + (1 - p) ^ 3
	check(withDeposit.deposits == math.floor(10 * 3 * 0.60 * lost + 0.5) and withDeposit.p == d.p - withDeposit.deposits, "the deposits expected to be lost come off a bargain's profit")
	mock.itemInfo[3000], mock.cachedItems[3000] = nil, nil
	mock.player.money = 1000000
	-- What to carry to Blackwater: its usual 1g, its 15 % cut, a margin.
	local carry = H.Carry()
	local c = carry[1]
	check(#carry == 1 and c.i == 4000 and c.at == "alliance" and c.to == "neutral", "a trade to carry from home to Blackwater")
	check(c and c.sell == 9800 and c.max == math.floor(9800 * (1 - 0.15) / 1.1), "sold at Blackwater just under its usual price, its cut counted")
	check(c and c.n == 5 and c.p == math.floor(5 * 9800 * (1 - 0.15)) - 30000 and c.d == 1, "every unit there is (a tenth of three days of sales is more), and the profit")
	-- The list over the auction house's search and the terminal, without
	-- the app.
	local Q = ns.Queue
	local lines = {}
	for _, e in ipairs(Q.BuyList()) do lines[e.kind .. e.i] = e end
	check(lines.deal3000 and lines.deal3000.need == 3 and lines.deal3000.max == 688, "the Buy list has the bargain")
	-- The list over the search asks the same number the bargain's line
	-- says, or says why fewer (the gold less the reserve).
	local asks = Q.DealAsks()
	check(asks[3000] and asks[3000].n == 3 and asks[3000].ask == 3 and not asks[3000].short, "the bargain's units, as the list asks them")
	local A = ns.NativeAuction
	local chip
	for _, e in ipairs(A.Lines()) do if e.kind == "deal" and e.i == 3000 then chip = e end end
	check(chip and chip.need == asks[3000].ask, "the same number on the list over the search")
	check(lines.carry4000 and lines.carry4000.to == "neutral" and lines.carry4000.need == 5, "and the trade to carry to Blackwater")
	local buy
	for _, t in ipairs(ns.Session.Tasks()) do if t.key == "buy" then buy = t end end
	check(buy and has(buy.title, "Compra 2 occasioni alla casa d'aste") and buy.place == "auction", "the Next step guide sends to buy the bargain and the trade to carry: " .. tostring(buy and buy.title))
	local T = ns.Terminal
	check(#T.DealLines() == 1 and #T.CarryLines() == 1, "the terminal's Today lists them too")
	local page = T.Item(3000)
	check(page.week and page.ownWeek and page.soldOwn, "the item's week and sales from the scans")
	-- What was bought since the scan is not asked again, on any page: the
	-- scan's cheapest units are gone, and count in what is worth buying.
	do
		local Home = ns.Home
		local function rows()
			local out = {}
			for _, o in ipairs(Home.Opportunities(60)) do if o.kind == "deal" or o.kind == "carry" then out[o.key] = o end end
			return out
		end
		local function tasks() for _, t in ipairs(ns.Session.Tasks()) do if t.key == "buy" then return t.count end end return 0 end
		local function move() ns.Touch() mock.now = mock.now + 2 end
		move()
		check(rows()["deal:3000"].n == 3 and rows()["carry:4000"].n == 5 and tasks() == 2, "Today lists both, the units the list over the search asks")
		Q.Record(3000, 2, 1300)
		move()
		local left = H.Deals(ALLIANCE)[1]
		check(left and left.n == 1 and left.cost == 650 and rows()["deal:3000"].n == 1, "two of the three bought: one left, on every page: " .. tostring(left and left.n))
		Q.Record(3000, 1, 650)
		Q.Record(4000, 5, 30000)
		move()
		local v = ns.Verdict(3000)
		check(#H.Deals(ALLIANCE) == 0 and #H.Carry() == 0 and #Q.BuyList() == 0 and next(rows()) == nil and tasks() == 0 and not (v and v.kind == "buy"), "all bought: nothing more to buy, on any page")
		-- Many cheap units: a quarter of a day's sales, not that much again
		-- after each purchase.
		AzerothCapitalDB.purchases = nil
		AzerothCapitalDB.scan = scanOf(ALLIANCE, mock.now, { [3000] = item({ { 650, 400 }, { 1000, 47 } }, 888) })
		move()
		local many = H.Deals(ALLIANCE)[1]
		check(many and many.n == math.floor(many.sold * H.DEAL.share) and many.n < 400, "a quarter of a day's sales: " .. tostring(many and many.n))
		mock.now = mock.now + 1
		Q.Record(3000, many.n, many.cost)
		move()
		check(#H.Deals(ALLIANCE) == 0, "bought: the units still on sale under the price are not a bargain again")
		AzerothCapitalDB.purchases = nil
		AzerothCapitalDB.scan = home
		-- The gold less the reserve (a quarter of the session's first gold)
		-- pays one unit, then none: the same count on every page, and why.
		local began = ns.Session.startMoney
		ns.Session.startMoney, mock.player.money = 1000000, 250700
		move()
		v = ns.Verdict(3000)
		-- The list pushed to Auctionator, as { name = quantity }.
		local function pushed()
			local out, was = {}, C_Item.GetItemNameByID
			C_Item.GetItemNameByID = function(id) return "Item " .. id end
			local _, deals = ns.Auctionator.Lists({ ConvertToSearchString = function(_, t) out[t.searchString] = t.quantity return t.searchString end })
			C_Item.GetItemNameByID = was
			return out, #deals
		end
		check(pushed()["Item 3000"] == 1, "and in Auctionator's list: " .. tostring(pushed()["Item 3000"]))
		check(rows()["deal:3000"].n == 1 and Q.DealAsks()[3000].ask == 1 and v and has(v.text, "Compra fino a 1,") and rows()["carry:4000"] == nil and tasks() == 1, "one unit paid: one everywhere: " .. tostring(v and v.text))
		mock.player.money = 200000
		move()
		v = ns.Verdict(3000)
		local _, sets = Q.BuyList()
		check(next(rows()) == nil and tasks() == 0 and not (v and v.kind == "buy") and select(2, pushed()) == 0, "none paid: offered nowhere")
		check(has(sets.dealNote, "Occasioni in attesa: 1. L'oro che hai, tolta la riserva di"), "and the empty list says why: " .. tostring(sets.dealNote))
		T.Show()
		T.ShowTab("production")
		local first = T.panes.production.shop.rows[1]
		check(has(first.left:GetText(), "Occasioni in attesa: 1.") and first.tip[1] == sets.dealNote, "in the terminal too, whole on hover: " .. tostring(first.left:GetText()))
		T.frame:Hide()
		ns.Session.startMoney, mock.player.money = began, 1000000
		move()
	end
	-- Old prices at the other house: no trade.
	AzerothCapitalDB.scans[NEUTRAL].at = mock.now - 2 * DAY
	check(#H.Carry() == 0, "the other house's prices over a day old: nothing to carry")
	-- An old scan here: no bargain.
	mock.now = mock.now + 2 * HOUR
	check(#H.Deals(ALLIANCE) == 0, "a scan over an hour old: no bargain")
end

-- ------------------------------------- a hotfix moved the price level
-- On 17 December 2026 every herb node gave twice the herbs (HotfixData.lua,
-- from data/hotfixes.json). Two days on, Dreamfoil has no usual price: it
-- counts only the days from the 18th, and two are not three; so no bargain
-- is said for it, while a bar with the same prices that no hotfix moved has
-- one. The tooltip says why.
do
	AzerothCapitalDB.history, AzerothCapitalDB.scan, AzerothCapitalDB.scans = nil, nil, nil
	mock.position = nil
	mock.player.money = 1000000
	mock.itemInfo[13463], mock.cachedItems[13463] = { "Dreamfoil", 1, 52, 0, 20, 0, 7, 9, 0 }, true
	mock.itemInfo[12359], mock.cachedItems[12359] = { "Thorium Bar", 1, 50, 0, 20, 0, 7, 7, 0 }, true
	local start = 20800 * DAY + 6 * HOUR -- 14 December 2026
	local last
	for d = 0, 5 do
		local price = d >= 5 and 3800 or 7500
		local a = scanOf(ALLIANCE, start + d * DAY, { [13463] = item({ { price, 50 } }), [12359] = item({ { price, 50 } }) })
		H.Record(a, last)
		local b = scanOf(ALLIANCE, start + d * DAY + 2 * HOUR, { [13463] = item({ { price, 40 } }), [12359] = item({ { price, 40 } }) })
		H.Record(b, a)
		last = b
	end
	mock.now = start + 6 * DAY
	local today = scanOf(ALLIANCE, mock.now, {
		[13463] = item({ { 2800, 3 }, { 3700, 47 } }, 3700),
		[12359] = item({ { 2800, 3 }, { 3700, 47 } }, 3700),
	})
	H.Record(today, last)
	AzerothCapitalDB.scan = today
	check(H.LevelFrom(13463, ALLIANCE) == 20805 and H.LevelFrom(12359, ALLIANCE) == nil, "the herb's level from the day after the hotfix")
	check(H.Usual(13463, ALLIANCE) == nil and H.Usual(12359, ALLIANCE) == 7500, "two days of the new level: no usual price yet; the bar's week")
	local deals = {}
	for _, l in ipairs(H.Deals(ALLIANCE)) do deals[l.i] = l end
	check(deals[13463] == nil, "no bargain said for the herb without its usual price")
	check(deals[12359] ~= nil, "the same prices are one for the bar no hotfix moved")
	local tip = mock.newTooltip()
	ns.TooltipLines(tip, 13463)
	check(has(table.concat(tip.lines, "\n"), "Nuovo livello di prezzo dal 17 dic (aggiornamento del gioco: erbe raddoppiate per nodo)"), "the tooltip says why: " .. table.concat(tip.lines, " / "))
	local bar = mock.newTooltip()
	ns.TooltipLines(bar, 12359)
	check(not has(table.concat(bar.lines, "\n"), "livello di prezzo"), "nothing of it for the bar")
	local page = ns.Terminal.Item(13463)
	check(page.change7 == nil and has(table.concat(page.notes, "\n"), "Nuovo livello di prezzo dal 17 dic"), "the terminal's page: no week's change across the two levels, and why")
	check(ns.Terminal.Item(12359).change7 ~= nil, "the bar's week's change")
	-- A week after the new level started, the line goes.
	mock.now = 20812 * DAY + 6 * HOUR
	check(H.LevelNote(13463, ALLIANCE) == nil and H.LevelFrom(13463, ALLIANCE) == 20805, "a week on: no line, the level still counted from the 18th")
end

io.write(string.format("history tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
