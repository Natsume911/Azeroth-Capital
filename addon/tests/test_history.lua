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
	check(H.Sold(2447, ALLIANCE) == nil, "two hours of scans: too little to say sales a day")
	local c = rec(t0 + 4 * HOUR, { 200, 5 }, 4, b)
	local sold, hours = H.Sold(2447, ALLIANCE)
	-- 06:00 to 10:00 hold 3.023 hours of an average day's sales (the
	-- hours' rhythm): 16 units in them are 127 a day (96 in proportion).
	check(near(H.RhythmHours(t0, t0 + 4 * HOUR), 3.023), "the morning's hours weighed by the rhythm")
	check(near(sold, 16 / 3.023 * 24) and near(hours, 4), "16 units in the 4 morning hours: 127 a day, on 4 hours")
	check(H.Sold(765, ALLIANCE) == 0, "an item seen with nothing gone: none a day")
	check(H.Sold(999, ALLIANCE) == nil, "an item never seen: unknown")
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
	check(near(sold, (30 + 6 + 6) / (10 + 2 + w) * 24) and near(hours, 14), "the old day by its hours, today by its weights")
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
	check(G.SellThrough(nil, 10) == 0.5 and G.SellThrough(30, 10) == 0.75 and G.SellThrough(1000, 0) == 0.95, "the chance a listing sells, bounded")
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
	local p = ns.Guard.SellThrough(withDeposit.sold, 50)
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
	-- The auction panel's Buy tab and the terminal, without the app.
	local Q = ns.Queue
	Q.BuildBuy()
	local lines = {}
	for _, e in ipairs(Q.entries or {}) do lines[e.kind .. e.i] = e end
	check(lines.deal3000 and lines.deal3000.need == 3 and lines.deal3000.max == 688, "the Buy tab lists the bargain")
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
	check(has(table.concat(tip.lines, "\n"), "Nuovo livello di prezzo dal 17 dic (hotfix: erbe raddoppiate per nodo)"), "the tooltip says why: " .. table.concat(tip.lines, " / "))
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
