-- Tests of the prices asked and shown, against the simulated client, with
-- Lua 5.1:
--
--   cd addon/tests && lua5.1 test_prices.lua
--
--   someone selling low   a price held near the usual one until two
--                         auctions of the item expired, then the market's;
--                         the market's one click away meanwhile; the same
--                         price in the sell window, the bags' list and the
--                         undercut labels;
--   a craft's profit      its product counted at the lower of today's price
--                         and the usual one; one that pays at today's price
--                         only stays, last, and says so;
--   what changes a price  a new scan, a search just made, an auction of the
--                         player's that ended, the app's new file: at once.
--
-- The mock fails any restricted call (buy, post, cancel) made outside a
-- click: the addon never posts, the game's Post button does.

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
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
AzerothCapitalAppData = nil
local G, H, Q, S, A = ns.Guard, ns.History, ns.Queue, ns.Scan, ns.NativeAuction
local DAY, HOUR = 86400, 3600
local POTION, MOVED, GEAR = 929, 13463, 15210
local ALLIANCE = S.Market()
mock.itemInfo[POTION], mock.cachedItems[POTION], mock.commodities[POTION] = { "Healing Potion", 1, 25, 0, 12, 100, 0, 1, 0 }, true, true
mock.now = mock.now - mock.now % DAY + 12 * HOUR
local today = math.floor(mock.now / DAY)

-- A week of the addon's own scans of an item: a price each day, the last
-- one yesterday's.
local function week(id, prices)
	AzerothCapitalDB.history = AzerothCapitalDB.history or {}
	local h = AzerothCapitalDB.history[ALLIANCE] or { items = {}, scans = {} }
	AzerothCapitalDB.history[ALLIANCE] = h
	local days = {}
	for k, p in ipairs(prices) do days[k] = string.format("%d:%d:%d:%d:%d", today - #prices + k - 1, p, p, 100, 20) end
	h.items[id] = table.concat(days, ";")
end
-- What the sell window's own search just saw on sale.
local function onSale(id, levels)
	local rows = {}
	for k, l in ipairs(levels) do rows[k] = { unitPrice = l[1], quantity = l[2], numOwnerItems = 0 } end
	mock.commodityResults[id] = rows
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", id)
	ns.Touch()
end
-- The record of this character's auctions (Auctions.lua).
local c = ns.Char()
local function record(posts, ends)
	c.posts, c.ends = posts or {}, ends or {}
	ns.Touch()
	mock.now = mock.now + 2 -- (past what ns.Memo keeps)
end
local function post(id, item, at, hours) return string.format("%d:%d:20:1000:%d:%d:0:::0:f", id, item, at, hours or 24) end
local function ended(id, item, at, how) return string.format("%d:%d:20:%s:%d:m", id, item, how or "e", at) end

-- ------------------------------------------------- the price written
week(POTION, { 1000, 1010, 990, 1000, 1005, 1000 })
onSale(POTION, { { 500, 400 }, { 520, 300 } })
record()
do
	check(H.Usual(POTION) == 1000 and G.LevelPrice(POTION) == 1000, "the week's usual price is known: " .. tostring(G.LevelPrice(POTION)))
	local w = G.SellPrice(POTION, 20)
	check(w and w.price == 900 and w.market == 499 and w.hold and w.hold.kind == "dip", "half the usual price on sale: priced at nine tenths of the usual, not a copper under the dump: " .. tostring(w and w.price))
	check(w.duration == 3, "for the longest length")
	local a = G.Evaluate(POTION, w.price, 20, { commodity = true, duration = 3 })
	local text, level = G.LineText(a, 20, w)
	check(level == "ok" and has(text, "C'è chi svende: di solito 10s. Messo a 9s; dopo due aste scadute seguo il mercato."), "the line under the price says why: " .. tostring(text))
	check(a.suggest == 499 and has(text, "Clic: usa 499c"), "the market's price is one click away: " .. tostring(a.suggest))
	a = G.Evaluate(POTION, 499, 20, { commodity = true, duration = 3 })
	text, level = G.LineText(a, 20, w)
	check(level == "warn" and a.suggest == 900 and has(text, "C'è chi svende: di solito si vende a 10s. Puoi chiedere 9s"), "at the market's price: what it usually fetches, and the way back: " .. tostring(text))
end

-- A dip of less than a fifth is no dump; nor is one lone cheap auction.
onSale(POTION, { { 800, 400 }, { 820, 300 } })
check(G.SellPrice(POTION, 20).price == 799 and G.SellPrice(POTION, 20).hold == nil, "a fifth under the usual price: the market's price, as ever")
onSale(POTION, { { 500, 1 }, { 1000, 4000 }, { 1010, 3000 } })
check(G.SellPrice(POTION, 20).price == 999, "one unit far under the rest is a bait, not a dump")
onSale(POTION, { { 500, 400 }, { 520, 300 } })

-- ------------------------------------------- two auctions that expire
do
	local t = mock.now
	record({ post(1, POTION, t - 26 * HOUR) }, { ended(1, POTION, t - 2 * HOUR) })
	local w = G.SellPrice(POTION, 20)
	check(G.Expired(POTION) == 1 and w.price == 900, "one expired: held once more")
	check(has(G.HoldText(w.hold, true), "se scade anche questa seguo il mercato."), "and says what comes next: " .. G.HoldText(w.hold, true))
	record({ post(1, POTION, t - 26 * HOUR), post(2, POTION, t - 26 * HOUR + 60) }, { ended(1, POTION, t - 2 * HOUR), ended(2, POTION, t - 2 * HOUR) })
	check(G.Expired(POTION) == 1 and G.SellPrice(POTION, 20).price == 900, "two up together are one try")
	record({ post(1, POTION, t - 50 * HOUR), post(2, POTION, t - 25 * HOUR) }, { ended(1, POTION, t - 26 * HOUR), ended(2, POTION, t - HOUR) })
	w = G.SellPrice(POTION, 20)
	check(G.Expired(POTION) == 2 and w.price == 499 and w.hold == nil, "two expired one after the other: the market is followed: " .. tostring(w.price))
	record({ post(1, POTION, t - 50 * HOUR), post(2, POTION, t - 25 * HOUR), post(3, POTION, t - 20 * HOUR) },
		{ ended(1, POTION, t - 26 * HOUR), ended(2, POTION, t - HOUR), ended(3, POTION, t - 60, "s") })
	check(G.Expired(POTION) == 0 and G.SellPrice(POTION, 20).price == 900, "sold since: counted from the start")
	record({ post(1, POTION, t - 50 * HOUR), post(2, POTION, t - 25 * HOUR) }, { ended(1, POTION, t - 26 * HOUR, "c"), ended(2, POTION, t - HOUR, "c") })
	check(G.Expired(POTION) == 0, "one the player took down did not expire")
	record()
end

-- ------------------------- the market followed for one item, while it lasts
do
	week(POTION, { 1000, 1010, 990, 1000, 1005, 1000 })
	onSale(POTION, { { 500, 400 }, { 520, 300 } })
	mock.containers = { [0] = { { itemID = POTION, stackCount = 20 } } }
	S.atAuctionHouse = true
	local w = G.SellPrice(POTION, 20)
	check(w.price == 900 and not G.Following(POTION) and Q.OwnPosts()[1].normal == 900 and Q.Hold(POTION, 500, 400) == "dip", "held everywhere")
	check(G.Follow(POTION, w.hold) and G.Following(POTION), "the player follows the market for it")
	mock.now = mock.now + 5
	ns.Touch()
	w = G.SellPrice(POTION, 20)
	check(w.price == 499 and w.hold == nil, "the market's price is written: " .. tostring(w.price))
	local own = Q.OwnPosts()
	check(#own == 1 and own[1].normal == 500 and own[1].market == nil, "the bags' list asks it too: " .. tostring(own[1] and own[1].normal))
	check(Q.Hold(POTION, 500, 400) ~= "dip", "and an auction of it that is undercut is not told to wait for the dip")
	-- Still low hours later, with another search or none at hand: followed.
	mock.now = mock.now + 6 * HOUR
	ns.Touch()
	check(G.Following(POTION), "no price seen since: still followed")
	onSale(POTION, { { 480, 100 }, { 500, 400 } })
	check(G.SellPrice(POTION, 20).hold == nil and G.Following(POTION), "still sold low: still followed")
	-- Back over four fifths of the usual price: over, and forgotten.
	mock.now = mock.now + 60
	onSale(POTION, { { 950, 400 }, { 960, 300 } })
	check(G.SellPrice(POTION, 20).price == 949 and not G.Following(POTION), "the price is back: over by itself")
	mock.now = mock.now + 60
	onSale(POTION, { { 500, 400 }, { 520, 300 } })
	w = G.SellPrice(POTION, 20)
	check(w.price == 900 and w.hold ~= nil, "the next dip is held again: " .. tostring(w.price))
	-- A day's price back, seen by a scan while nobody asked: over too.
	G.Follow(POTION, w.hold)
	mock.now = mock.now + 2 * DAY
	today = today + 2
	week(POTION, { 1000, 1010, 990, 1000, 1005, 1000 })
	onSale(POTION, { { 500, 400 }, { 520, 300 } })
	check(not G.Following(POTION) and G.SellPrice(POTION, 20).price == 900, "back a day and low again: another dip, held")
	-- At the break-even: over once the market pays it.
	local breakEven = ns.BreakEven
	ns.BreakEven = function(id) if id == POTION then return 950 end end
	mock.now = mock.now + 60
	onSale(POTION, { { 850, 400 }, { 860, 300 } })
	w = G.SellPrice(POTION, 20)
	G.Follow(POTION, w.hold)
	mock.now = mock.now + 60
	onSale(POTION, { { 860, 400 }, { 870, 300 } })
	check(w.hold.kind == "cost" and G.SellPrice(POTION, 20).price == 859 and G.Following(POTION), "under the cost: followed while it stays under it")
	mock.now = mock.now + 60
	onSale(POTION, { { 960, 400 }, { 970, 300 } })
	check(not G.Following(POTION), "over the cost again: over")
	ns.BreakEven = breakEven
	-- Taken back; and another house's price stays held.
	mock.now = mock.now + 60
	onSale(POTION, { { 500, 400 }, { 520, 300 } })
	G.Follow(POTION, G.SellPrice(POTION, 20).hold)
	local market = S.Market
	S.Market = function() return "eu-normal-neutral" end
	check(not G.Following(POTION), "at this house only")
	S.Market = market
	check(G.Following(POTION) and G.Follow(POTION, nil) and G.SellPrice(POTION, 20).price == 900, "taken back: held again")
	mock.containers, S.atAuctionHouse = {}, nil
	record()
end

-- ------------------------------------------------- what is no dump
do
	-- A reset of the market that ended: the week's middle price is its own.
	week(POTION, { 100, 105, 1000, 1010, 1000, 990 })
	check(G.LevelPrice(POTION) == nil and G.SellPrice(POTION, 20).price == 499, "a week a market reset moved tells no dump: " .. tostring(G.SellPrice(POTION, 20).price))
	week(POTION, { 1000, 1010 })
	check(G.SellPrice(POTION, 20).price == 499, "two days are no usual price: the market's price")
	week(POTION, { 1000, 1010, 990, 1000, 1005, 1000 })
	-- The herbs a hotfix moved: the days before it are another level.
	mock.itemInfo[MOVED], mock.cachedItems[MOVED] = { "Dreamfoil", 1, 52, 0, 20, 0, 7, 9, 0 }, true
	local day0 = mock.now
	mock.now = 20806 * DAY + 12 * HOUR
	today = math.floor(mock.now / DAY)
	week(MOVED, { 4000, 4010, 3990, 4000, 4005, 2000 })
	onSale(MOVED, { { 2000, 400 }, { 2020, 300 } })
	check(H.LevelFrom(MOVED) == 20805 and G.LevelPrice(MOVED) == nil and G.SellPrice(MOVED, 20).price == 1999, "half the price since a hotfix is the new price, not a dump: " .. tostring(G.SellPrice(MOVED, 20).price))
	mock.now = day0
	today = math.floor(mock.now / DAY)
	ns.Touch()
end

-- ------------------------------------------------ the app's usual prices
do
	AzerothCapitalDB.history = nil
	local function app(unsettled)
		AzerothCapitalAppData = {
			version = 3, generated = mock.now - 600, market = ALLIANCE, prices = { [POTION] = { 500, 505, 300 } }, usual = { [POTION] = 1000 }, unsettled = unsettled,
			shopping = {}, deals = {}, carry = {}, crafts = {}, routes = {}, notices = {},
			posts = { { i = POTION, n = 20, min = 375, normal = 900, max = 1350, market = 505, name = "Healing Potion" } },
		}
		ns.Touch()
		mock.now = mock.now + 2
	end
	app({})
	onSale(POTION, { { 500, 400 }, { 520, 300 } })
	check(G.LevelPrice(POTION) == 1000 and G.SellPrice(POTION, 20).price == 900, "the app's usual price of this house: held")
	app({ [POTION] = true })
	check(G.LevelPrice(POTION) == nil and G.SellPrice(POTION, 20).hold == nil, "the region's price is no reason to hold")
	app(nil)
	check(G.LevelPrice(POTION) == nil, "an older app does not say which: not held")
	app({})
	AzerothCapitalAppData.generated = mock.now - 9 * DAY
	ns.Touch()
	check(G.LevelPrice(POTION) == nil, "nine days old: too old to tell")
	AzerothCapitalAppData = nil
	ns.Touch()
	-- The starting prices, when nothing else speaks (their day is a date).
	local usual, pack = H.Usual, ns.Pack
	local asked
	H.Usual = function(id) if id == POTION then return 1000, "pack" end end
	ns.Pack = { Price = function(id, market) asked = market if id == POTION and market then return 1000, 30, (today - 1) * DAY end end }
	ns.Touch()
	check(G.LevelPrice(POTION) == 1000 and asked == ALLIANCE, "the starting prices of yesterday, for this house: " .. tostring(asked))
	ns.Pack.Price = function() return 1000, 30, (today - 9) * DAY end
	ns.Touch()
	check(G.LevelPrice(POTION) == nil, "nine days old: too old")
	H.Usual, ns.Pack = usual, pack
	ns.Touch()
end

-- --------------------------------------------- one variant of a piece
do
	local EAGLE, BEAR = mock.link(GEAR, { 1020 }, "of the Eagle"), mock.link(GEAR, { 1021 }, "of the Bear")
	local variant = ns.VariantFromLink(EAGLE)
	week(GEAR, { 9000, 9000, 9000, 9000 })
	local days = {}
	for k = 1, 4 do days[k] = string.format("%d:10000:10000:3:1", today - 5 + k) end
	AzerothCapitalDB.history[ALLIANCE].variants = { [GEAR] = { [variant] = table.concat(days, ";") } }
	G.live, G.liveVariants = {}, {}
	G.Remember(GEAR, { { unit = 4000, qty = 2, seller = "Varek", link = EAGLE }, { unit = 3000, qty = 1, seller = "Mira", link = BEAR } }, false)
	ns.Touch()
	local w = G.SellPrice(GEAR, 1, EAGLE)
	check(w and w.price == 9000 and w.market == 3999, "its own version sold low: held near that version's usual price: " .. tostring(w and w.price))
	check(G.SellPrice(GEAR, 1, BEAR).price == 2999, "another version, with no week of its own: the market's price")
	-- An auction of it undercut: judged on that version's prices too, never
	-- on the item's, which count every version together (here usually 90s).
	local function auction(link, price) return { auctionID = 9, itemKey = { itemID = GEAR }, itemLink = link, quantity = 1, buyoutAmount = price, status = 0 } end
	local v = A.Verdict(auction(EAGLE, 10000))
	check(v and v.hold == "dip" and v.floor == 10000, "its version sold low: wait, it usually sells at 1g: " .. tostring(v and v.hold) .. " " .. tostring(v and v.floor))
	G.live, G.liveVariants = {}, {}
	G.Remember(GEAR, { { unit = 9600, qty = 2, seller = "Varek", link = EAGLE }, { unit = 3000, qty = 9, seller = "Mira", link = BEAR } }, false)
	ns.Touch()
	v = A.Verdict(auction(EAGLE, 10000))
	check(v and v.cheapest == 9600 and v.hold == nil, "another version sold low is no reason to wait: " .. tostring(v and v.hold))
	G.live, G.liveVariants = {}, {}
end

-- ---------------------------------- the bags' list and the undercut labels
do
	AzerothCapitalDB.history = nil
	week(POTION, { 1000, 1010, 990, 1000, 1005, 1000 })
	mock.containers = { [0] = { { itemID = POTION, stackCount = 20 } } }
	S.atAuctionHouse = true
	onSale(POTION, { { 500, 400 }, { 520, 300 } })
	record()
	local own = Q.OwnPosts()
	check(#own == 1 and own[1].normal == 900 and own[1].market == 500 and own[1].min == 800, "the bags' list asks the held price, and knows today's: " .. tostring(own[1] and own[1].normal))
	local t = mock.now
	record({ post(1, POTION, t - 50 * HOUR), post(2, POTION, t - 25 * HOUR) }, { ended(1, POTION, t - 26 * HOUR), ended(2, POTION, t - HOUR) })
	own = Q.OwnPosts()
	check(#own == 1 and own[1].normal == 500 and own[1].min == 400 and own[1].market == nil, "after two expired it is offered at the market's price, not left out: " .. tostring(own[1] and own[1].normal))
	record()
	-- What the first step says of it: a price held over cheaper units is
	-- never «very likely» to sell within two days.
	do
		local function row()
			ns.Touch()
			mock.now = mock.now + 2
			for _, o in ipairs(ns.Home.Opportunities(40)) do if o.key == "sell:bags" then return o end end
		end
		local h, sales, recipes = AzerothCapitalDB.history, H.Sales, c.recipes
		H.Sales = function() return { day = 5000, chance = 0.99, basis = "seen", hours = 24, from = "scans" } end
		local price = ns.GetPrice
		ns.GetPrice = function(id) local a, b = price(id) return a, b, 5000 end
		local held = row()
		onSale(POTION, { { 1000, 400 }, { 1010, 300 } })
		local free = row()
		check(free and ns.Home.SureText(free) == "molto probabile", "posted at the market's price, thousands sold a day: very likely: " .. tostring(free and free.sale))
		check(held and held.sale < free.sale and ns.Home.SureText(held) == "probabile", "at a price held over a dump: likely: " .. tostring(held and held.sale))
		H.Sales, ns.GetPrice, AzerothCapitalDB.history = sales, price, h
		onSale(POTION, { { 500, 400 }, { 520, 300 } })
	end
	-- The first days, with only a starting price for the usual one: what a
	-- post is said to bring counts no more than that; the price written in
	-- the sell window stays the market's.
	do
		local usual, history = H.Usual, AzerothCapitalDB.history
		AzerothCapitalDB.history = nil
		onSale(POTION, { { 1500, 400 }, { 1520, 300 } })
		local function said(price, from)
			H.Usual = function(id, m) if id == POTION then return price, from end return usual(id, m) end
			ns.Touch()
			mock.now = mock.now + 2
			local goal
			for _, a in ipairs(ns.Goal.Activities()) do if a.key == "sell" then goal = a.perHour * a.cap / 60 end end
			return A.Posts()[1] and A.Posts()[1].net, goal, G.SellPrice(POTION, 20).price
		end
		local market, marketGoal, box = said(1500, "own")
		local net, goal, boxed = said(1000, "pack")
		check(market and net and net < 20 * 1000 and net > 0.6 * market and market > 20 * 1300, "twenty at 15s, usually 10s by the starting prices: said to bring what 10s do: " .. tostring(net) .. ", not " .. tostring(market))
		check(goal == net and marketGoal > goal, "the goal counts the same: " .. tostring(goal) .. " " .. tostring(marketGoal))
		check(box == boxed and box == 1499, "the price written is the market's: " .. tostring(boxed))
		check(said(2000, "pack") == market, "a market under the starting price: the market's")
		H.Usual, AzerothCapitalDB.history = usual, history
		onSale(POTION, { { 500, 400 }, { 520, 300 } })
		ns.Touch()
		mock.now = mock.now + 2
	end
	-- A market reset that ended: the week's middle price is the reset's, and
	-- the sell window follows the market; so does the list.
	week(POTION, { 500, 505, 1600, 1610, 1600, 1590 })
	ns.Touch()
	mock.now = mock.now + 2
	own = Q.OwnPosts()
	check(H.Usual(POTION) >= 1500 and G.SellPrice(POTION, 20).price == 499, "back from a reset, the sell window follows the market: " .. tostring(H.Usual(POTION)) .. " " .. tostring(G.SellPrice(POTION, 20).price))
	check(#own == 1 and own[1].normal == 500 and own[1].min == 400, "and the bags' list still offers it: " .. tostring(own[1] and own[1].normal))
	week(POTION, { 1000, 1010, 990, 1000, 1005, 1000 })
	ns.Touch()
	mock.now = mock.now + 2

	local hold, usual = Q.Hold(POTION, 500, 400)
	check(hold == "dip" and usual == 1000, "undercut by a dump: wait, not post again: " .. tostring(hold))
	local lines = A.VerdictLines({ cheapest = 500, seller = "Varek", ahead = 400, mine = 990, hold = "dip", floor = 1000, sold = 20 })
	check(has(lines[1][1], "Aspetta: c'è chi svende") and has(lines[3][1], "Di solito si vende a 10s"), "the hover says why: " .. tostring(lines[1][1]))
	-- Not under three quarters of today's value: the value, not the lowest price.
	AzerothCapitalDB.history = nil
	local price = ns.GetPrice
	ns.GetPrice = function() return 600, 1000, 300 end
	G.live = {}
	ns.Touch()
	local why, floor = Q.Hold(POTION, 700, 400)
	check(why == "floor" and floor == 750, "the floor is three quarters of the market value: " .. tostring(floor))
	ns.GetPrice = price
end

-- ------------------------------------------ under what the units cost
do
	week(POTION, { 1000, 1010, 990, 1000, 1005, 1000 })
	onSale(POTION, { { 850, 400 }, { 860, 300 } })
	local breakEven = ns.BreakEven
	ns.BreakEven = function(id) if id == POTION then return 950 end end
	local w = G.SellPrice(POTION, 20)
	check(w.price == 950 and w.market == 849 and w.hold.kind == "cost", "under its cost while it usually sells above: held at the cost: " .. tostring(w.price))
	local a = G.Evaluate(POTION, 950, 20, { commodity = true, duration = 3 })
	check(has(G.LineText(a, 20, w), "Oggi si vende sotto il tuo costo. Messo a 9s 50c, il tuo pareggio;"), "and says so: " .. tostring((G.LineText(a, 20, w))))
	a = G.Evaluate(POTION, 849, 20, { commodity = true, duration = 3 })
	check(has(G.LineText(a, 20, w), "Attento: sotto il tuo costo (9s 50c).") and a.suggest == 950, "at the market's price: under the cost")
	-- Undercut there: a cancel and a new post would ask the break-even again,
	-- behind the same units, for one more deposit. The units are in the
	-- auction, not in the bags: their cost is asked for them.
	local asked
	ns.BreakEven = function(id, units) if id == POTION then asked = units return 950 end end
	mock.containers = {}
	local info = { auctionID = 9, itemKey = { itemID = POTION }, quantity = 20, buyoutAmount = 990, status = 0 }
	local v = A.Verdict(info)
	check(v and v.hold == "cost" and v.floor == 950 and asked == 20, "under the cost of the auction's own units: wait: " .. tostring(v and v.hold) .. " " .. tostring(asked))
	local lines = A.VerdictLines(v)
	check(has(lines[1][1], "Aspetta") and has(lines[3][1], "rimessa andrebbe a 9s 50c, il tuo pareggio"), "and why: " .. tostring(lines[3][1]))
	ns.BreakEven = function() return nil end
	check(A.Verdict(info).hold == nil, "no cost known: cancel it and post again, as before")
	ns.BreakEven = function() return 1200 end
	check(G.SellPrice(POTION, 20).price == 849, "a cost over the usual price will not come back: the market's price")
	ns.BreakEven = breakEven
end

-- ------------------------------- at the same price, the last one sells first
-- (Two real hours of 36 houses, auction by auction: beside an auction sold
-- in part, 15,350 newer ones at its price were gone and 3 were not.)
do
	local record, c = ns.Auctions, ns.Char()
	local soldHere = ns.GetPrice
	local market = function(sold) ns.GetPrice = function(id) if id == POTION then return 850, 850, sold end return soldHere(id) end end
	local function search(levels) G.live[POTION] = { at = mock.now, commodity = true, total = 500, levels = levels } ns.Touch() end
	local function post(id, price)
		record.sent = {}
		C_Item.GetItemID = C_Item.GetItemID or function() end
		local get = C_Item.GetItemID
		C_Item.GetItemID = function() return POTION end
		record.RecordPost({}, 3, 20, price, true)
		C_Item.GetItemID = get
		record.OnCreated(id)
	end
	search({ { 850, 100 }, { 900, 40 } })
	-- The guard, before posting.
	local a = G.Evaluate(POTION, 850, 20, { commodity = true, duration = 3 })
	local said = false
	for _, l in ipairs(a.lines) do said = said or has(l.text, "la tua passa davanti alle 100 già in vendita") end
	check(said, "at the lowest price: no need to go under it")
	a = G.Evaluate(POTION, 850, 1, { duration = 3 })
	for _, l in ipairs(a.lines) do check(not has(l.text, "la tua passa davanti"), "a thing that does not stack: the buyer picks") end
	-- Posted at it, then others list at it too.
	post(501, 850)
	check(record.TiedAtPost(501) == 100 and record.TiedAtPost(502) == nil, "how many were there: " .. tostring(record.TiedAtPost(501)))
	local info = { auctionID = 501, itemKey = { itemID = POTION }, quantity = 20, buyoutAmount = 850, status = 0 }
	market(240)
	check(A.Behind(info) == nil, "nobody after it: first")
	search({ { 850, 80 } })
	check(A.Behind(info) == nil, "some taken off")
	search({ { 850, 160 }, { 900, 40 } })
	local b = A.Behind(info)
	check(b and b.behind == 60 and A.Verdict(info) == nil, "sixty after it, and it is not undercut: " .. tostring(b and b.behind))
	local lines = A.BehindLines(b)
	check(has(lines[1][1], "vende prima chi mette per ultimo") and has(lines[2][1], "Almeno 60 unità") and lines[3][1] == "Circa 6 ore di vendite, poi tocca alla tua.", "why, and how long: " .. tostring(lines[3][1]))
	market(40)
	lines = A.BehindLines(A.Behind(info))
	check(has(lines[3][1], "Più di quante se ne vendono in un giorno (40)") and has(lines[3][1], "torna davanti"), "more than a day's sales: " .. tostring(lines[3][1]))
	market(nil)
	check(#A.BehindLines(A.Behind(info)) == 2, "sales not known: how many only")
	-- In the Auctions tab: beside it, and not among those undercut.
	local row = mock.widget()
	row.rowData = info
	check(A.PaintRow(row) == false and A.Added(row).label:GetText() == "a pari prezzo, 60 prima" and not A.Undercut(info), "its label: " .. tostring(A.Added(row) and A.Added(row).label:GetText()))
	search({ { 840, 10 }, { 850, 160 } })
	check(A.Behind(info) == nil and A.Verdict(info) ~= nil, "undercut: that is what it says")
	-- From before this version, or posted without a search: nothing said.
	search({ { 850, 160 } })
	info.auctionID = 77
	check(A.Behind(info) == nil, "not known how many were there")
	G.live[POTION] = nil
	post(503, 850)
	check(record.TiedAtPost(503) == nil, "no search a moment before")
	-- Forgotten two days on.
	mock.now = mock.now + 2 * 86400 + 60
	search({ { 850, 10 } })
	post(504, 850)
	check(record.TiedAtPost(501) == nil and record.TiedAtPost(504) == 10, "auctions over long ago leave nothing behind")
	ns.GetPrice, G.live[POTION], c.ties = soldHere, nil, nil
	record.sent = {}
end

-- ----------------------------------------------- a craft's profit shown
do
	local C, T, K, R = ns.CraftQueue, ns.Terminal, ns.NativeCraft, ns.RecipeItems
	local REAGENT, DEAR, STEADY, ONLY = 2447, 118, 858, 2454
	AzerothCapitalDB.history = nil
	mock.containers = {}
	for id, name in pairs({ [REAGENT] = "Peacebloom", [DEAR] = "Minor Healing Potion", [STEADY] = "Lesser Healing Potion", [ONLY] = "Elixir of Lion's Strength" }) do
		mock.itemInfo[id] = { name, 1, 5, 0, 20, 0, 0, 1, 0 }
		mock.cachedItems[id], mock.commodities[id] = true, true
		onSale(id, { { id == REAGENT and 100 or 1000, 400 }, { id == REAGENT and 110 or 1010, 300 } })
	end
	week(DEAR, { 700, 700, 700, 700 }) -- (usually less: 700)
	week(ONLY, { 84, 84, 84, 84 }) -- (its reagent costs 100)
	local function recipe(out, name) return { out = out, name = name, min = 1, max = 1, r = { { REAGENT, 1 } } } end
	AzerothCapitalDB.schematics = { [1] = recipe(DEAR, "Dear today"), [2] = recipe(STEADY, "Steady"), [3] = recipe(ONLY, "Only today") }
	c.recipes = { [1] = true, [2] = true, [3] = true }
	ns.Touch()
	mock.now = mock.now + 2
	local v = C.Value(1)
	check(v.profit == 708 and v.today == 850 and v.usual == 700 and v.counted == 850 and v.revenue == 808, "a product dearer today than usual: the profit counts it halfway to the usual price: " .. tostring(v.profit))
	check(has(K.Facts(v), "ne ricaverai circa 8s 8c") and has(K.Facts(v), "+7s 8c a creazione (+8s 50c al prezzo di adesso)"), "and its line says both: " .. tostring(K.Facts(v)))
	check(has(ns.RecipesUI.Sells(v), "la venderai a circa 8s 50c, tra il prezzo di oggi e il solito: +7s 8c l'una"), "All recipes and Quests and goods name the price the gain counts: " .. tostring(ns.RecipesUI.Sells(v)))
	v = C.Value(2)
	check(v.profit == 850 and v.today == nil and v.usual == nil, "no usual price: today's: " .. tostring(v.profit))
	v = C.Value(3)
	-- (Its asked price is held to half as much again as the usual one.)
	check(v.profit == 20 and v.today == nil and v.onlyToday and v.usual == 84, "it pays at today's price only: today's profit, and it says so: " .. tostring(v.profit))
	check(has(K.Facts(v), "Rende solo al prezzo di oggi: di solito si vende a 84c.") and has(K.ProfitText(v), "(solo oggi)"), "the recipe's line and row say it: " .. tostring(K.Facts(v)))
	local order = {}
	for k, r in ipairs(T.Recipes()) do order[k] = r.spell end
	check(table.concat(order, " ") == "2 1 3", "the list by what comes, never leaving one out: " .. table.concat(order, " "))
	-- One that earns less, but at a price that holds, still comes before it:
	-- in the list of the recipes and in Today's.
	local SMALL = 3388
	mock.itemInfo[SMALL] = { "Small and steady", 1, 5, 0, 20, 0, 0, 1, 0 }
	mock.cachedItems[SMALL], mock.commodities[SMALL] = true, true
	onSale(SMALL, { { 115, 400 }, { 116, 300 } })
	AzerothCapitalDB.schematics[4], c.recipes[4] = recipe(SMALL, "Small and steady"), true
	AzerothCapitalDB.schematics[1], AzerothCapitalDB.schematics[2] = nil, nil
	mock.player.money = 100000000
	ns.Touch()
	mock.now = mock.now + 2
	check(C.Value(4).profit > 0 and C.Value(4).profit < C.Value(3).profit and not C.Value(4).onlyToday, "it earns less: " .. tostring(C.Value(4).profit))
	order = {}
	for k, r in ipairs(T.Recipes()) do order[k] = r.spell end
	check(table.concat(order, " ") == "4 3", "what pays at today's price only comes last: " .. table.concat(order, " "))
	local crafts = {}
	ns.Home.OwnCrafts(crafts)
	order = {}
	for k, o in ipairs(crafts) do order[k] = tostring(o.item) end
	check(table.concat(order, " ") == SMALL .. " " .. ONLY, "in Today's crafts too: " .. table.concat(order, " "))
	AzerothCapitalDB.schematics = { [1] = recipe(DEAR, "Dear today"), [2] = recipe(STEADY, "Steady"), [3] = recipe(ONLY, "Only today") }
	c.recipes[4] = nil
	ns.Touch()
	mock.now = mock.now + 2
	-- The path to 300 counts its products at today's price, as the app's.
	check(C.Value(1, { noDisenchant = true }).profit == 850, "the path's own sum is not moved")
	-- A recipe on sale that pays at today's price only is no purchase.
	AzerothCapitalAppData = { version = 3, generated = mock.now - 600, market = ALLIANCE, prices = {}, usual = {}, unsettled = {}, posts = {}, crafts = {},
		recipes = { [4597] = { o = 3383, n = "Only today", f = "alchemy", k = 1, p = 850, u = 100, d = 30, c = 1000 } } }
	ns.Touch()
	local a = R.Advice(4597)
	check(a.level == "slow" and a.crafts == nil and has(a.verdict, "Rende solo al prezzo di oggi"), "its recipe: never «it pays for itself in»: " .. tostring(a.verdict))
	AzerothCapitalAppData = nil
	ns.Touch()
end

-- ----------------------------------- the bargains, and gear in versions
do
	local T, H, N, R, Q = ns.Terminal, ns.History, ns.Native, ns.Resale, ns.Queue
	-- The order is the profit expected at the prices found, not what would
	-- be left paying the most each is worth.
	local CHEAP, MANY, DUST = 990, 991, 992
	AzerothCapitalAppData = { version = 3, generated = mock.now - 600, market = ALLIANCE, prices = {}, usual = {}, unsettled = {}, posts = {}, crafts = {}, deals = {
		{ i = MANY, n = 10, max = 1000, sell = 1300, p = 2000, u = 4, name = "Many" }, -- (10 at the most: 2350)
		{ i = CHEAP, n = 1, max = 8000, sell = 10000, p = 7000, name = "Cheap" }, -- (at the most: 1500)
		{ i = DUST, n = 2, max = 500, sell = 800, name = "Older app" }, -- (no profit sent: at the most, 520)
	} }
	ns.Touch()
	mock.player.money = 100000000
	local order = {}
	for k, r in ipairs(T.DealLines(5)) do order[k] = r[3] end
	check(table.concat(order, " ") == "990 991 992", "the bargains by their expected profit: " .. table.concat(order, " "))
	local d = AzerothCapitalAppData.deals
	check(Q.DealProfit(d[1]) == 2000 and Q.DealProfit(d[1], 2) == 1000 and Q.DealProfit(d[2]) == 7000 and Q.DealProfit(d[3], 2, 0.05) == 520, "fewer units: their share")
	local row = T.DealLines(5)[1]
	check(has(row[2], ns.Money(7000)) and has(table.concat(row[4], "\n"), "Agli ultimi prezzi letti rende circa"), "the row and its tooltip say the same figure: " .. tostring(row[2]))
	-- Over a copy "of the Bear", the plain item's bargain is not advised.
	mock.itemInfo[CHEAP] = { "Demo Tunic", 2, 25, 20, 1, 100, 4, 1, 0 }
	local plain = N.Verdict(CHEAP, "|Hitem:990::::::::25:::::::|h[Demo Tunic]|h")
	local bear = N.Verdict(CHEAP, "|Hitem:990::::::1187:12:25:::::::|h[Demo Tunic of the Bear]|h")
	check(plain and plain.kind == "buy" and plain.figure == 7000, "the plain copy: the bargain, its one figure: " .. tostring(plain and plain.text) .. " " .. tostring(plain and plain.figure))
	check(not (bear and bear.kind == "buy"), "a version is no copy of it: " .. tostring(bear and bear.text))
	AzerothCapitalAppData = nil
	-- From the addon's own scans: gear seen in versions is no bargain, since
	-- the cheap one and the usual price are different versions.
	AzerothCapitalDB.history = nil
	local GEAR, HERB = 4035, 2453
	local function days(id)
		local h = AzerothCapitalDB.history[ALLIANCE]
		h.items[id] = string.format("%d:1000:1000:50:40;%d:1000:1000:50:40;%d:1000:1000:50:40", today - 3, today - 2, today - 1)
	end
	AzerothCapitalDB.history = { [ALLIANCE] = { items = {}, scans = {}, hours = { [today - 3] = 24, [today - 2] = 24, [today - 1] = 24 }, day = today } }
	days(GEAR) days(HERB)
	local parsed = { [GEAR] = { 500, 50, 10, 1000, { 500, 3, 1000, 47 } }, [HERB] = { 500, 50, 10, 1000, { 500, 3, 1000, 47 } } }
	local function found(variants)
		local out = {}
		for _, l in ipairs(H.WorkDeals(ALLIANCE, { at = mock.now, market = ALLIANCE, items = parsed, variants = variants })) do out[#out + 1] = l.i end
		table.sort(out)
		return table.concat(out, " ")
	end
	local all = found(nil)
	check(all == HERB .. " " .. GEAR, "two items at half their usual price: " .. all)
	check(found({ [GEAR] = { ["s:5"] = "500:3:3:500:500,3" } }) == tostring(HERB), "one sold in versions: no bargain: " .. found({ [GEAR] = { ["s:5"] = "500:3:3:500:500,3" } }))
	AzerothCapitalDB.history[ALLIANCE].variants = { [GEAR] = { ["s:9"] = string.format("%d:900:900:5:0", today - 1) } }
	check(found(nil) == tostring(HERB) and H.Versions(GEAR, ALLIANCE) and not H.Versions(HERB, ALLIANCE), "nor when this scan could not read its links but the week did")
	AzerothCapitalDB.history = nil
	ns.Touch()
end

-- ------------------------------------ what changes the price, at once
-- No clock moves and nothing but the game's own events is said: a price kept
-- a moment for the lists must not outlive what it rests on.
do
	AzerothCapitalAppData, G.live = nil, {}
	week(POTION, { 1000, 1010, 990, 1000, 1005, 1000 })
	local function scan(at, price) AzerothCapitalDB.scan = { at = at, market = ALLIANCE, items = { [POTION] = { price, 700, 12, price, { price, 400, price + 20, 300 } } } } end
	record()
	scan(mock.now - 60, 500)
	local ask, _, _, source = G.Ask(POTION)
	check(ask == 500 and source == "scan" and G.HoldNow(POTION) ~= nil, "the last scan's price, held in a dump: " .. tostring(ask))
	scan(mock.now, 960)
	check(G.Ask(POTION) == 960 and G.HoldNow(POTION) == nil, "a new scan: its price: " .. tostring((G.Ask(POTION))))
	local function search(price)
		mock.commodityResults[POTION] = { { unitPrice = price, quantity = 400, numOwnerItems = 0 }, { unitPrice = price + 20, quantity = 300, numOwnerItems = 0 } }
		mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", POTION)
	end
	search(510)
	ask, _, _, source = G.Ask(POTION)
	check(ask == 510 and source == "live" and (G.HoldNow(POTION) or {}).price == 900, "a search just made: what it found: " .. tostring(ask))
	search(530)
	check(G.Ask(POTION) == 530, "and the next one in the same second: " .. tostring((G.Ask(POTION))))
	-- The player's own auctions: two that expired end the hold.
	local t = mock.now
	check(G.SellPrice(POTION, 20).price == 900, "held before they expire")
	c.posts, c.ends = { post(1, POTION, t - 50 * HOUR), post(2, POTION, t - 25 * HOUR) }, { ended(1, POTION, t - 26 * HOUR), ended(2, POTION, t - HOUR) }
	mock.fire("OWNED_AUCTIONS_UPDATED")
	check(G.HoldNow(POTION) == nil and G.SellPrice(POTION, 20).price == 529, "the second one expired: the market's price: " .. tostring(G.SellPrice(POTION, 20).price))
	record()
	-- The app's file read again.
	AzerothCapitalDB.history, AzerothCapitalDB.scan, AzerothCapitalDB.seen, G.live = nil, nil, nil, {}
	local function app(generated, price)
		AzerothCapitalAppData = { version = 3, generated = generated, market = ALLIANCE, prices = { [POTION] = { price, price, 300 } }, usual = { [POTION] = 1000 }, unsettled = {},
			shopping = {}, deals = {}, carry = {}, crafts = {}, routes = {}, notices = {}, posts = {} }
	end
	app(mock.now - 600, 505)
	check(G.Ask(POTION) == 505 and G.HoldNow(POTION) ~= nil, "the app's price, held: " .. tostring((G.Ask(POTION))))
	app(mock.now - 60, 980)
	check(G.Ask(POTION) == 980 and G.HoldNow(POTION) == nil, "its new file: its new price: " .. tostring((G.Ask(POTION))))
	AzerothCapitalAppData = nil
	ns.Touch()
end

check(#mock.violations == 0, "nothing restricted was called")
io.write(string.format("prices tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
