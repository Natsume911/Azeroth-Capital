-- Tests of the personal rates (Learn.lua): the record of what came of each
-- kind of advice, the rates shrunk toward the market's, their reasons, the
-- tie-break, and the hooks in the modules that record the outcomes,
-- against the simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_learn.lua
--
-- The same rules as the engine's (capital-core learn.rs), whose cases
-- these mirror; the shared ones are fixtures/parity.lua's `personal` and
-- `tie_break` (test_parity.lua).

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

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
ns.SetLanguage("en")
local L = ns.Learn
local c = ns.Char()
local NOW = 1797465600
local H = 3600

local function line(kind, key, hoursAgo, e, exp, got, mins, emins, adv)
	local function o(v) return v and tostring(v) or "" end
	return table.concat({ kind, key, NOW - hoursAgo * H, e, o(exp), o(got), o(mins), o(emins), o(adv) }, ":")
end
local function cases(lines)
	local out = {}
	for _, l in ipairs(lines) do out[#out + 1] = assert(L.Decode(l), l) end
	return out
end
local function near(a, b) return a ~= nil and b ~= nil and math.abs(a - b) < 1e-9 end

-- ------------------------------------------------------------ the lines
do
	for _, text in ipairs({
		"craft:12360:1797465600:s:30000:27000:300:720:42",
		"sell:2447:1797465600:e:5000::1440:600:",
		"farm:c1234:1797465600:d::45000:30::",
		"service:13890:1797465600:d:5000:-200:::",
		"deal:8846:1797465600:k:::::",
	}) do
		local x = L.Decode(text)
		check(x ~= nil and L.Encode(x) == text and x.s == text, "read and written back: " .. text)
	end
	for _, bad in ipairs({ "nope:1:1797465600:s:::::", "craft:1:1797465600:z:::::", "craft::1797465600:s:::::", "craft:a-b:1797465600:s:::::",
		"craft:1:1797465600:s:x::::", "craft:1:0:s:::::", "craft:1:1797465600:s::::-5:", "craft:1:1797465600:s:::::0", "craft:1:1797465600:s::::::" }) do
		check(L.Decode(bad) == nil, "an odd line left out: " .. bad)
	end
	local x = L.Decode("craft:12360:1797465600:s:30000:27000:300:720:42")
	check(x.kind == "craft" and x.key == "12360" and x.e == "s" and x.exp == 30000 and x.got == 27000 and x.mins == 300 and x.emins == 720 and x.adv == 42, "each field read")
end

-- ------------------------------------------------------------ the record
do
	local saved = mock.now
	mock.now = NOW
	local who = { guid = "Player-1-0000000A" }
	for k = 1, 510 do
		L.Record(who, { kind = "sell", key = 2447, at = NOW - (600 - k) * 60, e = "s", exp = 100, got = 100, mins = 60 })
	end
	check(#who.learn.o == L.KEEP, "the newest 500 kept: " .. #who.learn.o)
	check(who.learn.o[1]:find(":" .. (NOW - 589 * 60) .. ":", 1, true) ~= nil, "the oldest went first")
	check(who.learn.p == nil and who.learn.a == nil, "only the part written is made")
	local old = { guid = "Player-1-0000000B", learn = { o = { line("sell", 1, 401 * 24, "e") } } }
	L.Record(old, { kind = "sell", key = 1, at = NOW, e = "e" })
	check(#old.learn.o == 1 and old.learn.o[1]:find(":" .. NOW .. ":", 1, true), "a case 400 days old goes")
	check(L.Record(old, { kind = "bank", key = 1, at = NOW, e = "e" }) == nil and L.Record(old, { kind = "sell", key = "a-b", at = NOW, e = "e" }) == nil, "nothing odd is kept")
	local list = L.Cases(who)
	check(list.sorted and #list == 500 and list[1].at >= list[2].at, "read newest first")
	check(L.Cases(who) == list, "read once per change")
	L.Record(who, { kind = "sell", key = 2447, at = NOW, e = "s" })
	check(L.Cases(who) ~= list, "read again after a change")
	mock.now = saved
end

-- ------------------------------------------------------------ the rates
do
	local m = { sale = 0.8, gold = 10000 }
	local p = L.Personal({}, "craft", "12360", m, NOW)
	check(p.reason.code == "none" and p.sale.value == 0.8 and not p.sale.used, "no case: the market's estimate")
	p = L.Personal(cases({ line("craft", 12360, 1, "e"), line("craft", 12360, 2, "e") }), "craft", "12360", m, NOW)
	check(p.reason.code == "few" and p.reason.n == 2 and p.sale.value == 0.8, "two cases: few, the market holds")
	local a, r = L.Adjust(p, m)
	check(a.sale == 0.8 and a.gold == 10000 and not a.moved and r.code == "few", "nothing moved with few cases")

	-- All expired.
	p = L.Personal(cases({ line("sell", 2447, 1, "e"), line("sell", 2447, 2, "e"), line("sell", 2447, 3, "e") }), "sell", 2447, m, NOW)
	check(near(p.sale.value, 4.8 / 9) and p.sale.item and p.reason.code == "expired" and p.reason.n == 3, "three expired: the chance falls, the reason says so")
	check(L.Text(p.reason) == "because your last 3 auctions of this item expired", L.Text(p.reason))
	a = L.Adjust(p, m)
	check(a.moved and a.sale < 0.8 and near(a.expected, 10000 * 4.8 / 9), "the expected gold falls with it")

	-- All sold within a day; then slower.
	local five = {}
	for h = 1, 5 do five[h] = line("craft", 7076, h * 5, "s", nil, nil, 600) end
	p = L.Personal(cases(five), "craft", "7076", { sale = 0.5 }, NOW)
	check(near(p.sale.value, 8 / 11) and p.reason.code == "sold_within_day" and p.reason.n == 5, "five sold within a day")
	ns.SetLanguage("it")
	check(L.Text(p.reason) == "perché le tue ultime 5 aste di questo oggetto sono state vendute entro un giorno", L.Text(p.reason))
	ns.SetLanguage("en")
	local slow = {}
	for h = 1, 4 do slow[h] = line("craft", 7076, h * 30, "s", nil, nil, 2000) end
	check(L.Personal(cases(slow), "craft", "7076", { sale = 0.5 }, NOW).reason.code == "sold", "slower than a day: sold")

	-- Mixed, a cancellation left out.
	local mixed = {}
	for h = 1, 8 do mixed[h] = h % 2 == 0 and line("deal", 8846, h, "s", nil, nil, 100) or line("deal", 8846, h, "e") end
	mixed[9] = line("deal", 8846, 0, "c")
	p = L.Personal(cases(mixed), "deal", "8846", { sale = 0.9 }, NOW)
	check(p.reason.code == "share" and p.reason.n == 8 and p.reason.pct == 50 and p.sale.cases == 8, "mixed: the share, the cancellation left out")
	check(L.Text(p.reason) == "because 50% of your last 8 auctions of this item sold", L.Text(p.reason))

	-- An item with few cases rests on its kind's.
	local kind = {}
	for h = 1, 4 do kind[h] = line("craft", 100, h, "s", nil, nil, 60) end
	kind[5] = line("craft", 200, 1, "e")
	p = L.Personal(cases(kind), "craft", 200, { sale = 0.5 }, NOW)
	check(p.sale.used and not p.sale.item and p.sale.cases == 5 and p.itemCases == 1 and not p.reason.item, "the item's one case: its kind's five")
	ns.SetLanguage("it")
	check(L.Text(p.reason) == "perché l'80% delle tue ultime 5 aste di oggetti creati da te è stato venduto", L.Text(p.reason))
	ns.SetLanguage("en")
end

-- The shrinkage converges to the player's own rate.
do
	local last = math.huge
	for _, n in ipairs({ 3, 10, 30, 100 }) do
		local list, sold = {}, 0
		for i = 0, n - 1 do
			if i % 10 == 9 then list[#list + 1] = line("sell", 1, i + 1, "e") else
				list[#list + 1] = line("sell", 1, i + 1, "s", nil, nil, 30)
				sold = sold + 1
			end
		end
		local p = L.Personal(cases(list), "sell", 1, { sale = 0.5 }, NOW).sale.value
		local own = sold / n
		local gap = math.abs(p - own)
		check(gap < last and gap <= L.SELL_N0 / (L.SELL_N0 + n) * math.abs(own - 0.5) + 1e-12, "the gap narrows at " .. n .. ": " .. gap)
		last = gap
	end
	check(last < 0.03, "near the player's own with 100 cases: " .. last)
	local list = {}
	for i = 0, 299 do list[#list + 1] = i < 100 and line("sell", 1, i + 1, "s", nil, nil, 30) or line("sell", 1, i + 1, "e") end
	check(L.Personal(cases(list), "sell", 1, { sale = 0.5 }, NOW).sale.cases == 100, "the newest 100 only")
end

-- The price reached, gold an hour, the time to sell.
do
	local list = {}
	for h = 1, 10 do list[h] = line("craft", 1, h, "s", 10000, 8000, 30) end
	local p = L.Personal(cases(list), "craft", 1, { sale = 1 }, NOW)
	check(near(p.price.value, 0.9) and p.reason.code == "price_less" and p.reason.pct == 20, "sales at 80 % of the price expected")
	local a = L.Adjust(p, { sale = 1, gold = 2000, revenue = 10000 })
	check(a.gold == 1000, "10 % less on the sale takes 10s off a craft earning 20s: " .. tostring(a.gold))
	local flips = {}
	for h = 1, 10 do flips[h] = line("vendor", 4306, h, "d", 1000, 1300) end
	p = L.Personal(cases(flips), "vendor", nil, {}, NOW)
	check(p.reason.code == "price_more" and p.reason.pct == 30 and p.sale == nil and p.hours == nil, "flips made more; no chance of selling for them")
	check(L.Adjust(p, { gold = 1000, sale = 1 }).gold == 1150, "a flip's gold is its own sale")
	check(L.Text(p.reason) == "because your last 10 vendor flips made 30% more than expected", L.Text(p.reason))
	local farm = {}
	for h = 1, 3 do farm[h] = line("farm", "c1234", h, "d", nil, 60000, 30) end
	local m = { gold = 20000, goldHour = 40000, sale = 1 }
	p = L.Personal(cases(farm), "farm", "c1234", m, NOW)
	check(near(p.goldHour.value, 88000) and p.reason.code == "gold_hour" and p.reason.gold == 120000, "gold an hour weighs hours")
	a = L.Adjust(p, m)
	check(a.goldHour == 88000 and a.gold == 44000, "the farm row's gold with it")
	check(L.Text(p.reason) == "because your last 3 sessions made 12g an hour", L.Text(p.reason))
	check(L.Personal(cases(farm), "farm", nil, {}, NOW).goldHour.value == 120000, "without a market figure, the player's own")
	local quick = {}
	for h = 1, 5 do quick[h] = line("resale", 1, h * 30, "s", nil, nil, 100, 400) end
	p = L.Personal(cases(quick), "resale", 1, { sale = 1 }, NOW)
	check(p.reason.code == "hours_less" and p.reason.pct == 75, "sold in a quarter of the time")
	check(near(L.Adjust(p, { sale = 1, hours = 8 }).hours, 8 * p.hours.value), "the hours with it")
	local held = {}
	for h = 1, 4 do held[h] = line("service", 13890, h, "d", 1000, 1000) end
	held[5] = line("service", 13890, 5, "d", 10, 100000)
	check(near(L.Personal(cases(held), "service", 13890, {}, NOW).price.value, (10 + 4 + L.RATIO_CAP) / 15), "an odd case is held")
end

-- A strategy the market says loses gold is never promoted.
do
	local list = {}
	for h = 1, 5 do list[h] = line("craft", 9, h, "s", 100, 300, 30) end
	local p = L.Personal(cases(list), "craft", 9, { sale = 0.2 }, NOW)
	local a, r = L.Adjust(p, { sale = 0.2, gold = -500, revenue = 1000 })
	check(a.gold == -500 and a.sale == 0.2 and not a.moved and r.code == "loses" and L.Text(r) == "", "a loser left exactly as the market says")
	check(L.Adjust(p, { gold = 0 }).gold == 0, "nor one that earns nothing")
	local rows = {
		{ rate = 1000, gold = 500, sale = 0.9, cases = 50 },
		{ rate = 990, gold = 400, sale = 0.5, cases = 0 },
		{ rate = 985, gold = -10, sale = 0.1, cases = 0 },
		{ rate = 980, gold = 300, sale = 0.2, cases = 0 },
	}
	local order = L.BreakTies(rows)
	check(order[1] == 2 and order[2] == 1 and order[3] == 3 and order[4] == 4, "the loser keeps its place, nothing earning goes under it")
	-- The ranked list: the row moved up says why.
	local list2 = {
		{ kind = "craft", what = "a", rate = 1000, gold = 500, sale = 0.8, learn = { sale = 0.8, cases = 80 } },
		{ kind = "deal", what = "b", rate = 960, gold = 500, sale = 0.8 },
	}
	local out = L.BreakRanked(list2)
	check(out[1].what == "b" and out[1].learnTie == "level with the one above: few results of yours, worth trying" and out[2].learnTie == nil, "the less known first, with its reason")
end

-- Skips are counted apart.
do
	local p = L.Personal(cases({ line("deal", 1, 1, "k"), line("deal", 1, 2, "k") }), "deal", 1, { sale = 0.5 }, NOW)
	check(p.skipped == 2 and p.cases == 0 and p.reason.code == "none", "skips counted apart")
	check(L.StrategyOf("flip") == "deal" and L.StrategyOf("vendor") == "vendor" and L.StrategyOf("restock") == "resale" and L.StrategyOf("path") == nil, "kinds of rows")
end

-- ------------------------------------------------------------ the hooks
-- An auction posted and sold: the case, its kind from where the goods
-- came, what it was expected to fetch and take.
do
	AzerothCapitalAppData = {
		version = 3, generated = mock.now - 600, market = "eu/normal/alliance",
		prices = { [2447] = { 140, 150, 240 }, [3371] = { 30, 40, 100 }, [2318] = { 50, 60, -1 } },
		shopping = {}, deals = {}, carry = {}, crafts = {}, routes = {}, notices = {},
		posts = { { i = 2447, n = 20, min = 120, normal = 145, max = 200, name = "Peacebloom" } },
		sell = { [3371] = { d = 24, p = 8, t = 6 } },
	}
	ns.Touch()
	local function post(itemID, qty, price, duration, auctionID)
		mock.containers[0][1] = { itemID = itemID, stackCount = qty }
		mock.hardware, mock.clickCalls = true, 0
		C_AuctionHouse.PostCommodity({ bag = 0, slot = 1 }, duration, qty, price)
		mock.hardware = false
		if auctionID then mock.fire("AUCTION_HOUSE_AUCTION_CREATED", auctionID) end
	end
	c.learn = nil
	mock.now = mock.now + 60
	post(2447, 20, 150, 3, 7001)
	local posted = mock.now
	local pending = c.learn and c.learn.p and c.learn.p[posted .. ":2447"]
	check(pending == "sell:145:1200", "the post's expectation: from the bags, the app's price, 20 at 24 a day: " .. tostring(pending))
	mock.now = mock.now + 2 * H
	mock.itemNames = { ["Peacebloom"] = 2447 }
	-- The game's notice does not say how many of the stack went: the letter
	-- does, at the time of the sale.
	mock.fire("CHAT_MSG_SYSTEM", "A buyer has been found for your auction of Peacebloom.")
	check(#(c.learn.o or {}) == 0 and c.learn.p[posted .. ":2447"], "the notice alone: how many units is not known yet")
	ns.Auctions.RecordEnd(7001, 2447, 20, "s", "m", mock.now + 1800, 150)
	local o = c.learn.o
	check(#o == 1 and o[1] == "sell:2447:" .. mock.now .. ":s:2900:3000:120:1200:", "sold: the lot at the price expected and at its price, two hours: " .. tostring(o[1]))
	check(c.learn.p[posted .. ":2447"] == nil, "the expectation used")
	-- Another letter of the same auction adds nothing.
	ns.Auctions.RecordEnd(7001, 2447, 20, "s", "m", mock.now + 1860, 150)
	check(#c.learn.o == 1, "one case an auction")
	-- Crafted goods: the craft's kind; the app's hours to sell.
	ns.db.schematics = ns.db.schematics or {}
	ns.db.schematics[90001] = { name = "Test", out = 3371, min = 1, max = 1, r = {} }
	ns.db.produced = { { t = mock.now - 600, at = mock.now - 600, c = c.guid, s = 90001, n = 5 } }
	post(3371, 5, 45, 3, 7002)
	local key = mock.now .. ":3371"
	check(c.learn.p[key] == "craft:40:360", "crafted: the market's value, the app's six hours: " .. tostring(c.learn.p[key]))
	mock.now = mock.now + 25 * H
	ns.Auctions.RecordEnd(7002, 3371, 5, "e", "m", mock.now)
	check(c.learn.o[2] == "craft:3371:" .. mock.now .. ":e:200::1500:360:", "expired: no gold brought: " .. tostring(c.learn.o[2]))
	-- Bought from a merchant: resale; a row acted on says it first.
	ns.db.purchases = ns.db.purchases or {}
	ns.db.purchases.log = { { at = mock.now - 60, c = c.guid, i = 2318, n = 10, s = 400, v = true } }
	check(L.Origin(c, 2318, mock.now) == "resale", "bought from a merchant")
	ns.db.purchases.log[1].v = nil
	check(L.Origin(c, 2318, mock.now) == "deal", "bought at auction")
	ns.db.purchases.log[1].de = true
	check(L.Origin(c, 2318, mock.now) == "sell", "bought to disenchant: not for sale")
	ns.Recap.Acted({ kind = "carry", item = 2318, gold = 900, what = "x" })
	check(L.Origin(c, 2318, mock.now) == "deal" and c.learn.a[1].k == "deal" and c.learn.a[1].g == 900, "a row acted on")
	check(L.Origin(c, 2318, mock.now - 3600) == "sell", "never one acted on later")
	-- An end the game does not place, or of a post kept before, is no case.
	local n = #c.learn.o
	ns.Auctions.RecordEnd(0, 765, 1, "e", "m", mock.now)
	check(#c.learn.o == n, "an end of no post known: no case")
end

-- The ranking's chance of selling (Home.lua's hook).
do
	c.learn = { o = { line("deal", 8846, 1, "e"), line("deal", 8846, 2, "e"), line("deal", 8846, 3, "e") } }
	local saved = mock.now
	mock.now = NOW
	local o = { kind = "deal", item = 8846, gold = 1000, sale = 0.8, minutes = 10 }
	local rate, expected = ns.Home.Rate(o)
	check(near(expected, 1000 * 4.8 / 9) and o.learn and o.learn.text == "because your last 3 auctions of this item expired", "the ranking takes the player's own chance: " .. tostring(expected))
	check(near(rate, expected * 6), "and its rate")
	local loser = { kind = "deal", item = 8846, gold = -100, sale = 0.8, minutes = 10 }
	local _, e2 = ns.Home.Rate(loser)
	check(e2 == -80 and loser.learn == nil, "a row that loses gold: unchanged")
	local other = { kind = "vendor", gold = 1000, sale = 1, minutes = 10 }
	local _, e3 = ns.Home.Rate(other)
	check(e3 == 1000 and other.learn == nil, "a vendor flip's sale is sure: unchanged")
	local fresh = { kind = "craft", item = 1, gold = 1000, sale = 0.6, minutes = 10 }
	local _, e4 = ns.Home.Rate(fresh)
	check(near(e4, 600) and fresh.learn == nil, "a kind without cases: the market's")
	local r = L.Rate("flip", 8846, { sale = 0.8, gold = 1000 })
	check(r and r.personal.strategy == "deal" and r.adjusted.moved and r.text == "because your last 3 auctions of this item expired", "the goal planner's call")
	mock.now = saved
end

-- A vendor flip sold, a session farmed, a service, a disenchant.
do
	c.learn = nil
	local V = ns.Vendor
	V.DB().log = { { e = "b", i = 4306, n = 4, c = 400, p = 200, g = c.guid, at = mock.now - 60 } }
	L.OnFlip({ e = "s", i = 4306, n = 2, r = 300, c = 200, p = 100, g = c.guid, at = mock.now })
	check(c.learn.o[1] == "vendor:4306:" .. mock.now .. ":d:100:100:::", "a flip: what the units were to earn and what they made: " .. tostring(c.learn.o[1]))

	local savedWorld = ns.World
	ns.World = { LootValue = function(items, coins) return 5000 + (coins or 0), 0 end }
	ns.Recap.Acted({ kind = "farm", farm = "c1234", gold = 2000, hour = 4000 })
	L.OnFarm({ m = 1429, at = mock.now - 1800, e = mock.now, s = 1800, c = 100, src = { c1234 = "20;100;2589:3", h2447 = "1;0;2447:2" } })
	check(c.learn.o[2] == "farm:c1234:" .. mock.now .. ":d:2000:5100:30::", "a session: its main source, its loot, what the row said: " .. tostring(c.learn.o[2]))
	L.OnFarm({ m = 1429, at = mock.now - 600, e = mock.now, s = 600, c = 0, src = { h2447 = "3;0;2447:6" } })
	check(c.learn.o[3] == "gather:h2447:" .. mock.now .. ":d::5000:10::", "gathering, no row for it: " .. tostring(c.learn.o[3]))
	-- Today's farm rows are all of kind "farm": a herb's, a vein's or a
	-- fishing spot's says "gather" (Home.lua), and is kept as gathering.
	check(L.RowStrategy({ kind = "farm" }) == "farm" and L.RowStrategy({ kind = "farm", strategy = "gather" }) == "gather" and L.RowStrategy({ kind = "farm", strategy = "nonsense" }) == "farm"
		and L.RowStrategy({ kind = "carry" }) == "deal" and L.RowStrategy({ kind = "path" }) == nil, "a row's strategy: its own when it says one, else its kind's")
	ns.Recap.Acted({ kind = "farm", strategy = "gather", farm = "h2447", gold = 3000, hour = 6000 })
	local acted = c.learn.a[#c.learn.a]
	check(acted.k == "gather" and acted.key == "h2447" and acted.h == 6000, "a gathering row acted on: kept as gathering")
	L.OnFarm({ m = 1429, at = mock.now - 600, e = mock.now, s = 600, c = 0, src = { h2447 = "3;0;2447:6" } })
	check(c.learn.o[4] == "gather:h2447:" .. mock.now .. ":d:1000:5000:10::", "and the session after it answers what the row said an hour makes: " .. tostring(c.learn.o[4]))
	table.remove(c.learn.o, 4)
	ns.World = nil
	L.OnFarm({ m = 1429, at = mock.now - 600, e = mock.now, s = 600, c = 0, src = { h2447 = "3;0;2447:6" } })
	check(#c.learn.o == 3, "no valuation: no case")
	ns.World = savedWorld

	local S = ns.Services
	local savedFee, savedMedian = S.Fee, S.TipMedian
	S.Fee = function(spell) return spell == 13890 and 5000 or nil end
	S.TipMedian = function() return 2000 end
	L.OnService({ at = mock.now, s = 13890, m = 4000, t = 3500 })
	L.OnService({ at = mock.now, s = 7418, m = 1000 })
	L.OnService({ at = mock.now, s = 7418, m = 0, presumed = true })
	check(c.learn.o[4] == "service:13890:" .. mock.now .. ":d:5000:3500:::" and c.learn.o[5] == "service:7418:" .. mock.now .. ":d:2000:1000:::" and #c.learn.o == 5,
		"services: the fee or the median tip, the tip or the money; a presumed one is none")
	S.Fee, S.TipMedian = savedFee, savedMedian

	local D = ns.Disenchant
	local savedUnit, savedAdvice = D.UnitHere, D.Advice
	D.UnitHere = function(id) return ({ [10940] = 100, [10938] = 500 })[id] end
	D.Advice = function() return { value = { de = 600 } } end
	L.OnDisenchant(990101, { [10940] = 3, [10938] = 1 })
	check(c.learn.o[6] == "disenchant:990101:" .. mock.now .. ":d:600:800:::", "a disenchant: expected and got at today's prices: " .. tostring(c.learn.o[6]))
	L.OnDisenchant(990102, { [99999] = 1 })
	check(#c.learn.o == 6, "a result without a price: no case")
	D.UnitHere, D.Advice = savedUnit, savedAdvice
	check(#mock.violations == 0, "nothing done in the player's place")
end

io.write(string.format("learn tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
