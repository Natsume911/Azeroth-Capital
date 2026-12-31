-- The rules written in both the addon (Lua) and the engine (Rust) answer the
-- shared cases of fixtures/parity.lua alike (the engine's side:
-- crates/capital-engine/src/tests.rs).
package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")

local passed, failures = 0, 0
local function check(ok, what)
	if ok then
		passed = passed + 1
	else
		failures = failures + 1
		io.write("FAIL: " .. what .. "\n")
	end
end

dofile("../../fixtures/parity.lua")

for i, c in ipairs(Parity.ceiling) do
	local held = ns.Guard.CeilToUsual(c.ask, c.usual)
	check(held == c.held, string.format("ceiling %d: %d, not %d", i, held, c.held))
end
check(#Parity.ceiling >= 5, "ceiling cases")

-- What the next raid nights take (Raid.lua R.NightsNeed).
for i, c in ipairs(Parity.raid_nights) do
	check(ns.Raid.NightsNeed(c.per) == c.need, string.format("raid_nights %d: %s, not %s", i, tostring(ns.Raid.NightsNeed(c.per)), tostring(c.need)))
end
check(#Parity.raid_nights >= 4, "raid night cases")

-- Never following a dump down (Guard.lua G.Hold).
for i, c in ipairs(Parity.dip) do
	local hold = ns.Guard.HoldPrice(c.first, c.usual, c.expired)
	check(hold == c.hold, string.format("dip %d: %s, not %s", i, tostring(hold), tostring(c.hold)))
end
check(#Parity.dip >= 10, "dip cases")
-- How long a bargain stays (Spots.lua P.StillThere).
for i, c in ipairs(Parity.still_there) do
	local there = math.floor(ns.Spots.StillThere(c.hours, c.days) * 1000 + 0.5)
	check(there == c.there, string.format("still_there %d: %s, not %s", i, tostring(there), tostring(c.there)))
end
check(#Parity.still_there >= 8, "still there cases")
for i, c in ipairs(Parity.in_three_days) do
	local p = ns.History.InThreeDays(c.today, c.usual)
	check(p == c.price, string.format("in_three_days %d: %s, not %d", i, tostring(p), c.price))
end
check(#Parity.in_three_days >= 10, "price in three days cases")
for i, c in ipairs(Parity.purse_worth) do
	local w = math.floor(ns.History.PurseWorth(c.gain, c.cost, c.purse) * 10000 + 0.5)
	check(w == c.worth, string.format("purse_worth %d: %s, not %d", i, tostring(w), c.worth))
end
check(#Parity.purse_worth >= 7, "purse worth cases")
for i, c in ipairs(Parity.break_even) do
	local even = ns.EvenPrice(c.cost, c.cut)
	check(even == c.even, string.format("break_even %d: %s, not %d", i, tostring(even), c.even))
end
check(#Parity.break_even >= 5, "break_even cases")
for i, c in ipairs(Parity.hold) do
	local hold, by = ns.Guard.HoldRule(c.first, c.usual, c.even, c.expired)
	check(hold == c.hold and by == c.by, string.format("hold %d: %s %s, not %s %s", i, tostring(hold), tostring(by), tostring(c.hold), tostring(c.by)))
end
check(#Parity.hold >= 12, "hold cases")
for i, c in ipairs(Parity.dip_level) do
	check(ns.Guard.Settled(c.days, c.usual) == c.level, string.format("dip_level %d: not %s", i, tostring(c.level)))
end
check(#Parity.dip_level >= 7, "dip_level cases")
for i, c in ipairs(Parity.dip_tries) do
	local now, spans = 1797465600, {}
	for k, s in ipairs(c.spans) do spans[k] = { now - s[1] * 3600, now - s[2] * 3600 } end
	local n = ns.Guard.Tries(spans, c.sold and now - c.sold * 3600 or nil, now)
	check(n == c.n, string.format("dip_tries %d: %s, not %s", i, tostring(n), tostring(c.n)))
end
check(#Parity.dip_tries >= 10, "dip_tries cases")

-- The first real price of a book (its market value where the book known does
-- not say it).
for i, c in ipairs(Parity.first_price) do
	local prices, units = {}, {}
	for k, l in ipairs(c.levels) do prices[k], units[l[1]] = l[1], l[2] end
	local book = ns.Guard.Book(c.levels, c.total, { sold = c.sold, mv = ns.Scan.MarketValue(prices, units, c.total) })
	local first = book and book.first or c.levels[1][1]
	check(first == c.first, string.format("first_price %d: %s, not %s", i, tostring(first), tostring(c.first)))
end
check(#Parity.first_price >= 10, "first_price cases")

local function near(a, b)
	if a == nil or b == nil then return a == b end
	return math.abs(a - b) < 1e-9
end

for i, c in ipairs(Parity.own_floor) do
	local out, raised = ns.OwnFloor(c.sold, c.units)
	check(near(out, c.out) and raised == c.raised, string.format("own_floor %d: %s %s, not %s %s", i, tostring(out), tostring(raised), tostring(c.out), tostring(c.raised)))
end
check(#Parity.own_floor >= 6, "own_floor cases")
for i, c in ipairs(Parity.own_pace) do
	check(near(ns.PaceOf(c.days), c.out), string.format("own_pace %d: %s, not %s", i, tostring(ns.PaceOf(c.days)), tostring(c.out)))
end
for i, c in ipairs(Parity.pace_at) do
	local now, sales = 1797465600 + c.now * 3600, {}
	for _, s in ipairs(c.sales) do sales[#sales + 1] = { at = now - s[1] * 3600, n = s[2] } end
	check(near(ns.PaceAt(sales, now, c.region), c.out), string.format("pace_at %d: %s, not %s", i, tostring(ns.PaceAt(sales, now, c.region)), tostring(c.out)))
end
check(#Parity.pace_at >= 9, "pace_at cases")
for i, c in ipairs(Parity.day_room) do
	check(near(ns.DayRoom(c.sold, c.share, c.pace), c.out), string.format("day_room %d: %s, not %s", i, tostring(ns.DayRoom(c.sold, c.share, c.pace)), tostring(c.out)))
end
check(#Parity.own_pace >= 5 and #Parity.day_room >= 5, "own_pace and day_room cases")

for i, c in ipairs(Parity.rhythm_hours) do
	local hours = ns.History.RhythmHours(c.from, c.to)
	check(near(hours, c.hours), string.format("rhythm hours %d: %s, not %s", i, tostring(hours), tostring(c.hours)))
end
check(#Parity.rhythm_hours >= 5, "rhythm hours cases")

do
	local V = ns.Levels
	for i, c in ipairs(Parity.level_profile) do
		local p = V.Profile(c.sales)
		check(p.median == c.median, string.format("level profile %d: median %s, not %s", i, tostring(p.median), tostring(c.median)))
		for r = 1, V.RANGES do check(near(p[r], c.units[r]), string.format("level profile %d: range %d has %s, not %s", i, r, tostring(p[r]), tostring(c.units[r]))) end
	end
	local function whole(units, median)
		if not units then return nil end
		local p = { total = 0, median = median }
		for r = 1, V.RANGES do p[r], p.total = units[r], p.total + units[r] end
		return p
	end
	for i, c in ipairs(Parity.level_forecast) do
		local f = V.Forecast(whole(c.now, c.median), whole(c.before, c.was), c.days, c.ahead)
		for r = 1, V.RANGES do check(math.abs(f.later[r] * 10000 - c.later[r]) < 1, string.format("level forecast %d: range %d %.1f, not %d", i, r, f.later[r] * 10000, c.later[r])) end
		check(math.abs(f.total * 10000 - c.total) < 1, string.format("level forecast %d: all %.1f, not %d", i, f.total * 10000, c.total))
		check(c.to == nil and f.ahead == nil or c.to and math.abs(f.ahead * 100 - c.to) < 0.6, string.format("level forecast %d: the median goes to %s, not %s", i, tostring(f.ahead), tostring(c.to)))
		for _, g in ipairs(c.grow or {}) do
			local x = V.Growth(f, g[1])
			check(g[2] == nil and x == nil or g[2] and x and math.abs((x - 1) * 10000 - g[2]) < 1, string.format("level forecast %d: level %d %s, not %s", i, g[1], tostring(x), tostring(g[2])))
		end
	end
	check(#Parity.level_profile >= 3 and #Parity.level_forecast >= 4, "level cases")
end
for i, c in ipairs(Parity.payback) do
	local crafts, days, level = ns.RecipeItems.Payback(c.price, c.profit, c.sold, c.cd)
	check(crafts == c.crafts, string.format("payback %d: crafts %s, not %s", i, tostring(crafts), tostring(c.crafts)))
	check(near(days, c.days), string.format("payback %d: days %s, not %s", i, tostring(days), tostring(c.days)))
	check(level == c.level, string.format("payback %d: %s, not %s", i, tostring(level), tostring(c.level)))
end
check(#Parity.payback >= 10, "payback cases")

local G = ns.Guard
for i, c in ipairs(Parity.duration) do
	local a = G.PickDuration({ margin = c.margin, vendor = c.vendor, rates = c.neutral and G.RATES.neutral or G.RATES.faction, qty = c.qty, ahead = c.ahead, above = c.above,
		sold = c.sold, sessions = G.SessionHours(c.sessions), hour = c.hour, correction = c.correction })
	check(a.best == c.best and a.reason == c.reason, string.format("duration %d: %s h (%s), not %s h (%s)", i, tostring(a.best), tostring(a.reason), c.best, c.reason))
	for k = 1, 3 do
		check(math.abs(a.per[k].p_first - c.p[k]) < 1e-6, string.format("duration %d: p %d = %.9f, not %.9f", i, k, a.per[k].p_first, c.p[k]))
		check(math.abs(a.per[k].net - c.net[k]) < 1e-3, string.format("duration %d: net %d = %.6f, not %.6f", i, k, a.per[k].net, c.net[k]))
	end
end
check(#Parity.duration >= 8, "duration cases")
for i, c in ipairs(Parity.lot_sells) do
	local p = G.SellThrough(c.sold, c.units)
	check(math.abs(p - c.p) < 1e-4, string.format("a lot's chance %d: %.5f, not %.5f", i, p, c.p))
end
for i, c in ipairs(Parity.hours_to_sell) do
	local h = G.HoursToSell(c.units, c.ahead, c.above, c.per_hour, c.d, c.p)
	check(c.hours and h and math.abs(h - c.hours) < 0.01 or not c.hours and not h, string.format("hours to sell %d: %s, not %s", i, tostring(h), tostring(c.hours)))
end
check(#Parity.lot_sells >= 8 and #Parity.hours_to_sell >= 5, "a lot's chance and hours")

local function same(a, b)
	if a == nil or b == nil then return a == b end
	if #a ~= #b then return false end
	for k = 1, #a do if a[k] ~= b[k] then return false end end
	return true
end
local function show(t) return t and ("{" .. table.concat(t, ",") .. "}") or "nil" end
for i, c in ipairs(Parity.hours) do
	if c.regional then
		local got = G.RegionalHours(c.region, c.n)
		check(same(got, c.regional), string.format("hours %d: regional %s, not %s", i, show(got), show(c.regional)))
	end
	if c.days then
		local got = G.MeasuredHours(c.days, c.n)
		check(same(got, c.hours), string.format("hours %d: measured %s, not %s", i, show(got), show(c.hours)))
	end
end
check(#Parity.hours >= 8, "hours cases")

for i, c in ipairs(Parity.headline) do
	for _, lang in ipairs({ "it", "en" }) do
		local got = ns.Terminal.Headline(c, lang)
		check(got == c[lang], string.format("headline %d (%s): %q, not %q", i, lang, got, c[lang]))
	end
end
check(#Parity.headline >= 4, "headline cases")

-- One craft valued: the one valuation every place shows.
for i, c in ipairs(Parity.craft) do
	local w = ns.CraftQueue.Worth(c)
	for _, k in ipairs({ "auction", "merchant", "revenue", "outlet", "cost", "profit" }) do
		check(w[k] == c[k], string.format("craft %d: %s %s, not %s", i, k, tostring(w[k]), tostring(c[k])))
	end
	local basis, held = {}, {}
	for k, r in ipairs(w.reagents) do basis[k], held[k] = r.basis, r.held end
	check(same(basis, c.basis), string.format("craft %d: bases %s, not %s", i, show(basis), show(c.basis)))
	if c.held then check(same(held, c.held), string.format("craft %d: held %s, not %s", i, show(held), show(c.held))) end
end
check(#Parity.craft >= 8, "craft cases")

-- The profit shown: the product at the lower of today's price and the usual.
for i, c in ipairs(Parity.craft_shown) do
	local w = ns.CraftQueue.Worth(c)
	check(w.profit == c.today, string.format("craft_shown %d: today's profit %s, not %s", i, tostring(w.profit), tostring(c.today)))
	ns.Guard.Shown(w, c, c.usual)
	check(w.profit == c.profit, string.format("craft_shown %d: profit %s, not %s", i, tostring(w.profit), tostring(c.profit)))
	check((w.onlyToday or false) == (c.only or false), string.format("craft_shown %d: only today %s, not %s", i, tostring(w.onlyToday), tostring(c.only)))
	check((w.usual ~= nil) == (c.only or c.profit ~= c.today), string.format("craft_shown %d: usual %s", i, tostring(w.usual)))
end
check(#Parity.craft_shown >= 9, "craft_shown cases")

-- Disenchanting: the rules, the one valuation, the essences.
local De = ns.Disenchant
for i, c in ipairs(Parity.disenchant_rules) do
	local got = De.Yields(c.q, c.gear, c.ilvl)
	check(De.Skill(c.ilvl) == c.skill, string.format("disenchant rule %d: skill %s, not %s", i, tostring(De.Skill(c.ilvl)), tostring(c.skill)))
	check(#(got or {}) == #(c.r or {}), string.format("disenchant rule %d: %d results, not %d", i, #(got or {}), #(c.r or {})))
	for k, want in ipairs(c.r or {}) do
		local y = got and got[k]
		check(y and y[1] == want[1] and math.abs(y[2] - want[2]) < 1e-12 and y[3] == want[3] and y[4] == want[4],
			string.format("disenchant rule %d, result %d: %s", i, k, y and string.format("{%d, %s, %d, %d}", y[1], tostring(y[2]), y[3], y[4]) or "none"))
	end
end
check(#Parity.disenchant_rules >= 37, "disenchant rule cases")
for i, c in ipairs(Parity.disenchant) do
	local v = De.Value(c)
	for _, k in ipairs({ "de", "auction", "merchant", "best" }) do
		check(v[k] == c[k], string.format("disenchant %d: %s %s, not %s", i, k, tostring(v[k]), tostring(c[k])))
	end
	for k = 1, #c.r do
		check(v.units[k] == c.units[k], string.format("disenchant %d: unit %d %s, not %s", i, k, tostring(v.units[k]), tostring(c.units[k])))
	end
	local profit, roi = De.Purchase(v.de, c.price)
	check(profit == c.profit and near(roi and math.floor(roi * 1e12 + 0.5) / 1e12, c.roi), string.format("disenchant %d: bought %s %s, not %s %s", i, tostring(profit), tostring(roi), tostring(c.profit), tostring(c.roi)))
end
check(#Parity.disenchant >= 10, "disenchant cases")
for i, c in ipairs(Parity.essence) do
	local way, gain = De.Conversion(De.Unit(c.la, c.lv, c.cut), De.Unit(c.ga, c.gv, c.cut))
	check(way == c.way and gain == c.gain, string.format("essence %d: %s %s, not %s %s", i, tostring(way), tostring(gain), tostring(c.way), tostring(c.gain)))
end
check(#Parity.essence >= 5, "essence cases")
for i, c in ipairs(Parity.essence_value or {}) do
	local got = De.EssenceValue(De.Unit(c.a, c.v, c.cut), De.Unit(c.oa, c.ov, c.cut), c.greater)
	check(got == c.value, string.format("essence value %d: %s, not %s", i, tostring(got), tostring(c.value)))
end
check(#(Parity.essence_value or {}) >= 8, "essence value cases")
for i, c in ipairs(Parity.essence_buy or {}) do
	local units, extra, worth = De.EssenceBuy(c.n, c.greater, c.own, c.other, c.spare)
	check(units == c.units and extra == c.extra and worth == c.worth,
		string.format("essence purchase %d: %s %s %s, not %s %s %s", i, tostring(units), tostring(extra), tostring(worth), tostring(c.units), tostring(c.extra), tostring(c.worth)))
end
check(#(Parity.essence_buy or {}) >= 10, "essence purchase cases")
for i, c in ipairs(Parity.essence_held or {}) do
	local units, made, covers = De.EssenceHeld(c.n, c.greater, c.held, c.sells, c.costs, c.left, function() return c.buys == true end)
	check(units == c.units and made == c.made and covers == c.covers,
		string.format("essences held %d: %s %s %s, not %s %s %s", i, tostring(units), tostring(made), tostring(covers), tostring(c.units), tostring(c.made), tostring(c.covers)))
end
check(#(Parity.essence_held or {}) >= 8, "essences held cases")
for i, c in ipairs(Parity.essence_each or {}) do
	local each, own = De.EssenceEach({ way = c.way, n = c.n, cost = c.cost, wanted = c.wanted, direct = c.direct })
	check(each == c.each and own == c.own, string.format("essence each %d: %s %s, not %s %s", i, tostring(each), tostring(own), tostring(c.each), tostring(c.own)))
end
check(#(Parity.essence_each or {}) >= 5, "essence each cases")

-- From a merchant to the auction house: a unit's cost, net and profit.
local Rs = ns.Resale
for i, c in ipairs(Parity.resale or {}) do
	local buy, net, profit = Rs.Figures(c.price, c.stack, c.sell_unit, c.cut_bps, c.deposit_loss)
	local e = c.expect
	check(buy == e.buy_unit and net == e.net_unit and profit == e.profit_unit,
		string.format("resale %d: %s %s %s, not %s %s %s", i, tostring(buy), tostring(net), tostring(profit), tostring(e.buy_unit), tostring(e.net_unit), tostring(e.profit_unit)))
end
check(#(Parity.resale or {}) >= 5, "resale cases")
-- The minutes of an action and the chance of an unknown sale: the engine's.
do
	local A, Hm = Parity.action_minutes or {}, ns.Home
	for _, k in ipairs({ "buy", "buyEach", "post", "merchantBuy", "merchantSell", "craft", "craftEach", "disenchantEach" }) do
		check(Hm.ACTION[k] == A[k], "action minutes " .. k .. ": " .. tostring(Hm.ACTION[k]) .. ", not " .. tostring(A[k]))
	end
	check(Hm.TRAVEL.far == A.far and Hm.TRAVEL.house == A.house, "travel minutes")
	check(Hm.UNKNOWN_SALE == A.unknown_sale and Hm.HORIZON == A.horizon, "unknown sale and horizon")
end
-- The chance the units posted sell in time, and the units a buyer takes first.
do
	local S, Hm = Parity.sale_chance or {}, ns.Home
	check(Hm.REACH == S.reach and Hm.REACH_HELD == S.reach_held and Hm.SPREAD == S.spread and Hm.UNSEEN == S.unseen and Hm.BARGAIN == S.bargain, "a sale chance's figures")
	check(Hm.SURE == S.sure and Hm.LIKELY == S.likely, "from where it is very likely, and likely")
	for i, c in ipairs(S) do
		local p = Hm.SaleChance(c.sold, c.units, { ahead = c.ahead, held = c.held, seen = c.seen })
		check(math.abs(p - c.p) < 1e-4, string.format("sale chance %d: %s, not %s", i, tostring(p), tostring(c.p)))
	end
	check(#S >= 11, "sale chance cases")
	for i, c in ipairs(Parity.front or {}) do
		local n = ns.Guard.Front({ levels = c.levels, total = c.total }, c.price)
		check(n == c.expect, string.format("front %d: %s, not %s", i, tostring(n), tostring(c.expect)))
	end
	check(#(Parity.front or {}) >= 5, "front cases")
end
for i, c in ipairs(Parity.resale_trip or {}) do
	local got = Rs.TripUnits(c.stack)
	check(got == c.expect, string.format("resale trip %d: %s, not %s", i, tostring(got), tostring(c.expect)))
end
check(#(Parity.resale_trip or {}) >= 5, "resale trip cases")
for i, c in ipairs(Parity.resale_wait or {}) do
	local got = Rs.WithinWait(c.sold, c.ahead)
	check(got == c.expect, string.format("resale wait %d: %s, not %s", i, tostring(got), tostring(c.expect)))
end
check(#(Parity.resale_wait or {}) >= 5, "resale wait cases")
for i, c in ipairs(Parity.resale_markup or {}) do
	local got = Rs.Ceiling(c.sell, c.buy_unit)
	check(got == c.expect, string.format("resale markup %d: %s, not %s", i, tostring(got), tostring(c.expect)))
end
check(#(Parity.resale_markup or {}) >= 5, "resale markup cases")

-- Gear bought at auction to disenchant: the ceiling, the results' cap.
local deDeal = Parity.de_deal or {}
for i, c in ipairs(deDeal.ceiling or {}) do
	local max = De.Ceiling(c.expected, c.min_profit, c.min_discount)
	check(max == c.expect.max_unit, string.format("de_deal ceiling %d: %s, not %s", i, tostring(max), tostring(c.expect.max_unit)))
end
check(#(deDeal.ceiling or {}) >= 5, "de_deal ceiling cases")
for i, c in ipairs(deDeal.cap or {}) do
	local units = De.Cap(c.r, c.share)
	check(units == c.expect.units, string.format("de_deal cap %d: %s, not %s", i, tostring(units), tostring(c.expect.units)))
end
check(#(deDeal.cap or {}) >= 5, "de_deal cap cases")
for i, c in ipairs(deDeal.share or {}) do
	local deals, used = {}, nil
	for k, d in ipairs(c.deals) do
		local r = {}
		for j, x in ipairs(d.r) do r[j] = { item = x.item, units = x.units, sold = x.sold } end
		deals[k] = { n = d.n, cost = d.cost, expected = d.expected, r = r }
	end
	for _, u in ipairs(c.used or {}) do used = used or {}; used[u.item] = u.units end
	local kept = De.ShareResults(deals, used, c.share)
	local n, cost = {}, {}
	for k, d in ipairs(kept) do n[k], cost[k] = d.n, d.cost end
	check(table.concat(n, ",") == table.concat(c.expect.n, ",") and table.concat(cost, ",") == table.concat(c.expect.cost, ","),
		string.format("de_deal share %d: %s / %s, not %s / %s", i, table.concat(n, ","), table.concat(cost, ","), table.concat(c.expect.n, ","), table.concat(c.expect.cost, ",")))
end
check(#(deDeal.share or {}) >= 5, "de_deal share cases")

-- A bargain: the units its sales leave beside what is held, the most worth
-- paying for a unit, and whether a line earns enough to be offered.
local bargain = Parity.bargain or {}
local H = ns.History
for i, c in ipairs(Parity.share_left or {}) do
	local n = H.ShareLeft(c.cap, c.waiting)
	check(n == c.n, string.format("share_left %d: %s, not %s", i, tostring(n), tostring(c.n)))
end
check(#(Parity.share_left or {}) >= 6, "share_left cases")
for i, c in ipairs(bargain.ceiling or {}) do
	local max = H.Ceiling(c.net, c.threshold, c.share)
	check(max == c.max, string.format("bargain ceiling %d: %s, not %s", i, tostring(max), tostring(c.max)))
end
check(#(bargain.ceiling or {}) >= 6, "bargain ceiling cases")
for i, c in ipairs(bargain.worth or {}) do
	local ok = H.Worth(c.profit, c.cost, c.share)
	check(ok == c.ok, string.format("bargain worth %d: %s, not %s", i, tostring(ok), tostring(c.ok)))
end
check(#(bargain.worth or {}) >= 6, "bargain worth cases")

-- Crafting to disenchant: the third outlet, and the player's own
-- disenchants in place of the estimate from 20 of them.
local craftDe = Parity.craft_de or {}
for i, c in ipairs(craftDe.outlet or {}) do
	local w = ns.CraftQueue.Worth(c)
	for _, k in ipairs({ "auction", "merchant", "disenchant", "revenue", "outlet", "cost", "profit" }) do
		check(w[k] == c[k], string.format("craft_de outlet %d: %s %s, not %s", i, k, tostring(w[k]), tostring(c[k])))
	end
end
check(#(craftDe.outlet or {}) >= 8, "craft_de outlet cases")
for i, c in ipairs(craftDe.observed or {}) do
	local seen, units = { n = c.n, r = {} }, {}
	for _, r in ipairs(c.r) do
		seen.r[r.item] = r.units
		units[r.item] = De.Unit(r.ask, r.vendor, c.cut)
	end
	local own, n = De.ObservedValue(seen, function(id) return units[id] end)
	check(own == c.own, string.format("craft_de observed %d: average %s, not %s", i, tostring(own), tostring(c.own)))
	local dropped = De.Contradicted(De.Yields(c.q, c.gear, c.ilvl), seen)
	check(dropped == (c.dropped or false), string.format("craft_de observed %d: the rules contradicted %s, not %s", i, tostring(dropped), tostring(c.dropped or false)))
	local value, observed = De.Counted(c.estimate, own, n, dropped)
	check(value == c.value and observed == c.observed, string.format("craft_de observed %d: %s over %s, not %s over %s", i, tostring(value), tostring(observed), tostring(c.value), tostring(c.observed)))
end
check(#(craftDe.observed or {}) >= 16, "craft_de observed cases")

-- A merchant's offer: the newest build's, the character's own price.
local Re = ns.Resale
for i, c in ipairs(Parity.offers.builds) do
	local cmp = Re.CompareBuilds(c.a, c.b)
	check(cmp == c.cmp, string.format("offers build %d: %s vs %s is %d, not %d", i, c.a, c.b, cmp, c.cmp))
end
check(#Parity.offers.builds >= 5, "offers build cases")
for i, c in ipairs(Parity.offers.pick) do
	local got = {}
	for key, r in pairs(Re.Current(c.rows, c.client, c.me)) do got[key] = r.p end
	local ok = true
	for key, p in pairs(c.expect) do ok = ok and got[key] == p end
	for key in pairs(got) do ok = ok and c.expect[key] ~= nil end
	local seen = {}
	for key, p in pairs(got) do seen[#seen + 1] = key .. "=" .. p end
	table.sort(seen)
	check(ok, string.format("offers pick %d: %s", i, table.concat(seen, ", ")))
end
check(#Parity.offers.pick >= 5, "offers pick cases")

-- A drop chance from the world catalogue: the percentage, or the counts.
local Wo = ns.World
for i, c in ipairs(Parity.world_chance or {}) do
	local chance = Wo.Chance(c.drops, c.windows, c.looked, c.empty)
	check(near(chance, c.chance), string.format("world_chance %d: %s, not %s", i, tostring(chance), tostring(c.chance)))
	for _, lang in ipairs({ "it", "en" }) do
		local got = Wo.ChanceText(c.drops, c.windows, c.looked, c.empty, lang)
		check(got == c[lang], string.format("world_chance %d (%s): %q, not %q", i, lang, tostring(got), c[lang]))
	end
end
check(#(Parity.world_chance or {}) >= 10, "world_chance cases")

-- What a kill (or an opening) of a source is worth at this house.
for i, c in ipairs(Parity.farm_value or {}) do
	local v = Wo.FarmValue(c)
	local e = c.expect
	check(same(v.values, e.values), string.format("farm_value %d: values %s, not %s", i, show(v.values), show(e.values)))
	for _, k in ipairs({ "per_kill", "cap_kills", "after_cap", "unpriced" }) do
		check(v[k] == e[k], string.format("farm_value %d: %s %s, not %s", i, k, tostring(v[k]), tostring(e[k])))
	end
end
check(#(Parity.farm_value or {}) >= 6, "farm_value cases")

-- The skill a node needs.
for i, c in ipairs(Parity.node_skill or {}) do
	check(Wo.NodeSkill(c.name) == c.skill, string.format("node_skill %d: %s, not %s", i, tostring(Wo.NodeSkill(c.name)), tostring(c.skill)))
end
check(#(Parity.node_skill or {}) >= 10, "node_skill cases")

-- A zone within a character's reach.
for i, c in ipairs(Parity.zone_reach or {}) do
	local f = Wo.ZoneFloor(c.game, c.mins)
	check(f == c.floor and Wo.InReach(c.level, f) == c.reach, string.format("zone_reach %d: %s %s", i, tostring(f), tostring(Wo.InReach(c.level, f))))
end
check(#(Parity.zone_reach or {}) >= 8, "zone_reach cases")

-- The other faction's land.
for i, c in ipairs(Parity.blackwater or {}) do
	check(Wo.BlackwaterFor(c.level, c.floors) == c.reach, string.format("blackwater %d: level %d", i, c.level))
end
check(#(Parity.blackwater or {}) >= 6, "blackwater cases")
for i, c in ipairs(Parity.zone_land or {}) do
	check(Wo.TheirLand(c.map, c.faction) == c.theirs, string.format("zone_land %d: %d for %s", i, c.map, c.faction))
end
check(#(Parity.zone_land or {}) >= 20, "zone_land cases")

-- What a kill is shown as worth, and the order of spots.
for i, c in ipairs(Parity.farm_worth or {}) do
	if c.list then
		local got = Wo.LevelAverage(c.list)
		check((got == nil and c.average == nil) or (got and c.average and math.abs(got - c.average) < 1e-9), string.format("farm_worth %d: average %s, not %s", i, tostring(got), tostring(c.average)))
	else
		check(Wo.Shrink(c.own, c.windows, c.average) == c.worth, string.format("farm_worth %d: %s, not %s", i, tostring(Wo.Shrink(c.own, c.windows, c.average)), tostring(c.worth)))
	end
end
check(#(Parity.farm_worth or {}) >= 8, "farm_worth cases")
for i, c in ipairs(Parity.farm_order or {}) do
	local rows, keys = {}, {}
	for k, r in ipairs(c.rows) do rows[k] = { rate = r[1], level = r[2] or nil, key = r[3] } end
	for _, k in ipairs(Wo.Order(rows, c.level)) do keys[#keys + 1] = rows[k].key end
	check(table.concat(keys, ",") == c.order, string.format("farm_order %d: %s, not %s", i, table.concat(keys, ","), c.order))
end
check(#(Parity.farm_order or {}) >= 4, "farm_order cases")
for i, c in ipairs(Parity.farm_nearness or {}) do
	check(math.abs(ns.Goal.Nearness(c.was, c.level) - c.weight) < 1e-9, string.format("farm_nearness %d: %s, not %s", i, tostring(ns.Goal.Nearness(c.was, c.level)), tostring(c.weight)))
end
check(#(Parity.farm_nearness or {}) >= 4, "farm_nearness cases")

-- Gold an hour: a measured pace, and a session's loot.
local Fa = ns.Farming
for i, c in ipairs(Parity.farm_hour or {}) do
	if c.sources then
		for j, src in ipairs(c.sources) do
			local p = Fa.Pace(src.n, src.seconds)
			check(near(p, src.pace) or (p and src.pace and math.abs(p - src.pace) < 1e-9), string.format("farm_hour %d.%d: pace %s, not %s", i, j, tostring(p), tostring(src.pace)))
		end
		local got = Fa.PerHour(c.sources)
		check(got == c.per_hour, string.format("farm_hour %d: per_hour %s, not %s", i, tostring(got), tostring(c.per_hour)))
	else
		local value, unpriced = Wo.SessionLoot(c)
		check(value == c.value and unpriced == c.unpriced, string.format("farm_hour %d: value %s (%s unpriced), not %s (%s)", i, tostring(value), tostring(unpriced), tostring(c.value), tostring(c.unpriced)))
		local hour = math.floor(value * 3600 / c.seconds + 0.5)
		check(hour == c.per_hour, string.format("farm_hour %d: per_hour %s, not %s", i, tostring(hour), tostring(c.per_hour)))
	end
end
check(#(Parity.farm_hour or {}) >= 10, "farm_hour cases")

-- Vendor flipping: the opportunities and the purchases the gold pays for.
local Vf = ns.Vendor
for i, c in ipairs(Parity.vendor_flip or {}) do
	local listings = {}
	for _, l in ipairs(c.listings) do listings[#listings + 1] = { i = l[1], k = l[2] or "", n = l[3], b = l[4] } end
	local groups = Vf.Opportunities(listings, function(item, k) return c.prices[item .. "|" .. k] end, function(item, k) return k == "" and c.commodity[item] == true end)
	local e = c.expect
	check(#groups == #e.groups, string.format("vendor_flip %d: %d groups, not %d", i, #groups, #e.groups))
	for j, g in ipairs(groups) do
		local x = e.groups[j] or {}
		local same = g.i == x[1] and g.k == (x[2] or "") and g.kind == x[3] and g.n == x[4] and g.c == x[5] and g.p == x[6] and g.roi == x[7] and g.low == x[8]
		check(same, string.format("vendor_flip %d group %d: %s %s %s %s %s %s %s %s", i, j, g.i, g.k, g.kind, g.n, g.c, g.p, g.roi, g.low))
	end
	local plan = Vf.Optimize(groups, c.budget, c.slots, function(item) return c.stack[item] or 1 end, c.nodes)
	local ep = e.plan
	check(plan.n == ep.n and plan.c == ep.c and plan.p == ep.p and plan.optimal == ep.optimal and plan.all == ep.all,
		string.format("vendor_flip %d plan: %d %d %d %s %s, not %d %d %d %s %s", i, plan.n, plan.c, plan.p, tostring(plan.optimal), tostring(plan.all), ep.n, ep.c, ep.p, tostring(ep.optimal), tostring(ep.all)))
	local picks = {}
	for gi, g in ipairs(groups) do
		local pk = plan.picks[gi]
		if pk then picks[#picks + 1] = { g.i, g.k, pk.n, pk.c, pk.p } end
	end
	check(#picks == #ep.picks, string.format("vendor_flip %d: %d purchases, not %d", i, #picks, #ep.picks))
	for j, pk in ipairs(picks) do
		local x = ep.picks[j] or {}
		check(pk[1] == x[1] and pk[2] == (x[2] or "") and pk[3] == x[3] and pk[4] == x[4] and pk[5] == x[5], string.format("vendor_flip %d purchase %d: %s %s %s %s %s", i, j, pk[1], pk[2], pk[3], pk[4], pk[5]))
	end
	-- Never more than the gold, never a loss.
	check(plan.c <= math.max(0, c.budget) and plan.p >= 0, "vendor_flip " .. i .. ": within the gold")
end
check(#(Parity.vendor_flip or {}) >= 8, "vendor_flip cases")

-- The price level after a hotfix: History.lua's rule on the calendar the
-- addon ships (HotfixData.lua, from data/hotfixes.json).
do
	local H = ns.History
	local savedNow, savedHistory, savedLang = mock.now, ns.db.history, ns.Language()
	-- The classes first: the rule keeps an item's class once it is known.
	for _, c in ipairs(Parity.regime) do
		if c.class then mock.itemInfo[c.item] = { "Item " .. c.item, 1, 1, 0, 20, 0, c.class, c.subclass, 0 } end
	end
	for i, c in ipairs(Parity.regime) do
		local market = c.region and (c.region .. "/normal/alliance") or "nowhere"
		local parts = {}
		for _, d in ipairs(c.days) do parts[#parts + 1] = string.format("%d:%d:%d:5:0", d[1], d[2], d[2]) end
		ns.db.history = { [market] = { day = 0, hours = {}, items = { [c.item] = table.concat(parts, ";") } } }
		mock.now = c.today * 86400 + 12 * 3600
		local from = H.LevelFrom(c.item, market)
		check(from == c.from, string.format("regime %d: from %s, not %s", i, tostring(from), tostring(c.from)))
		local usual = H.Usual(c.item, market)
		check(usual == c.usual, string.format("regime %d: usual %s, not %s", i, tostring(usual), tostring(c.usual)))
		for _, lang in ipairs({ "it", "en" }) do
			ns.SetLanguage(lang)
			local note = H.LevelNote(c.item, market)
			check(note == c[lang], string.format("regime %d (%s): %q, not %q", i, lang, tostring(note), tostring(c[lang])))
		end
	end
	check(#Parity.regime >= 10, "regime cases")
	mock.now, ns.db.history = savedNow, savedHistory
	ns.SetLanguage(savedLang)
end

-- Where a price stands and whether it lasts, and the price a line breaks
-- even at (Why.lua, the engine's moves.rs and today.rs).
do
	local W = ns.Why
	for i, c in ipairs(Parity.moved) do
		local m, want = W.Moved(c.value, c.usual, c.on_sale, c.before, c.sold), c.expect
		if not want then
			check(m == nil, string.format("moved %d: something, not nothing", i))
		else
			check(m and m.away == want.away and m.usually == want.usually and m.offer == want.offer and m.back == want.back,
				string.format("moved %d: %s %s %s %s", i, tostring(m and m.away), tostring(m and m.usually), tostring(m and m.offer), tostring(m and m.back)))
		end
	end
	check(#Parity.moved >= 20, "moved cases")
	check(W.CROWDED[1] == Parity.crowded_fail[1] and W.CROWDED[2] == Parity.crowded_fail[2], "crowded_fail")
	check(W.AHEAD[1] == Parity.ahead_paid[1] and W.AHEAD[2] == Parity.ahead_paid[2], "ahead_paid")
	for i, c in ipairs(Parity.line_even) do
		local even = W.Even(c.price, c.gain, c.units, c.cut / 100)
		check(even == c.even, string.format("line_even %d: %s, not %s", i, tostring(even), tostring(c.even)))
	end
	check(#Parity.line_even >= 7, "line_even cases")
end

-- A market reset: the rule and its line (Anomaly.lua, the engine's
-- anomaly.rs).
do
	local A = ns.Anomaly
	local savedLang = ns.Language()
	for i, c in ipairs(Parity.reset) do
		local r = A.Rule(c)
		if not c.state then
			check(r == nil, string.format("reset %d: %s, not nothing", i, r and r.state or "nil"))
		else
			check(r ~= nil, string.format("reset %d: nothing, not %s", i, c.state))
			if r then
				check(r.state == c.state and r.wall == c.wall and r.units == c.units and r.since == c.from and r.cap == c.cap and near(r.perDay, c.per_day),
					string.format("reset %d: %s %s %s %s %s %s", i, r.state, r.wall, r.units, r.since, r.cap, r.perDay))
				for _, lang in ipairs({ "it", "en" }) do
					ns.SetLanguage(lang)
					local text = A.Text(r)
					check(text == c[lang], string.format("reset %d (%s): %q, not %q", i, lang, text, c[lang]))
				end
			end
		end
	end
	check(#Parity.reset >= 20, "reset cases")
	for i, c in ipairs(Parity.reset_own) do
		for _, lang in ipairs({ "it", "en" }) do
			ns.SetLanguage(lang)
			local text = A.OwnSalesText(c.units, c.net)
			check(text == c[lang], string.format("reset_own %d (%s): %q, not %q", i, lang, text, c[lang]))
		end
	end
	ns.SetLanguage(savedLang)
end

-- Personal rates and the tie-break (Learn.lua, the engine's learn.rs).
do
	local L = ns.Learn
	local savedLang = ns.Language()
	local NOW = 1797465600
	local function close(a, b, eps)
		if a == nil or b == nil then return a == b end
		return math.abs(a - b) < (eps or 1e-9)
	end
	for i, c in ipairs(Parity.personal) do
		local lines = {}
		for _, text in ipairs(c.cases) do
			local x = L.Decode(text)
			check(x ~= nil, string.format("personal %d: %s read", i, text))
			lines[#lines + 1] = x
			check(x and L.Encode(x) == text, string.format("personal %d: %s written back", i, text))
		end
		local market = { sale = c.sale, gold = c.gold, revenue = c.revenue, hours = c.hours, goldHour = c.gold_hour }
		local p = L.Personal(lines, c.strategy, c.key, market, NOW)
		for _, m in ipairs({ { "sale", p.sale }, { "price", p.price }, { "hours", p.hours }, { "gold_hour", p.goldHour } }) do
			local got = m[2] and m[2].value
			check(close(got, c["p_" .. m[1]]), string.format("personal %d: p_%s %s, not %s", i, m[1], tostring(got), tostring(c["p_" .. m[1]])))
			check((m[2] and m[2].used) == c["u_" .. m[1]], string.format("personal %d: u_%s", i, m[1]))
		end
		local a, r = L.Adjust(p, market)
		check(r.code == c.code and r.n == c.n and r.pct == c.pct and r.gold == c.rgold and r.item == c.item,
			string.format("personal %d: %s %s %s %s %s", i, r.code, r.n, r.pct, r.gold, tostring(r.item)))
		check(p.cases == c.kind_cases and p.skipped == c.skipped, string.format("personal %d: %d cases, %d skipped", i, p.cases, p.skipped))
		check(a.gold == c.a_gold and a.goldHour == c.a_gold_hour and a.moved == c.moved, string.format("personal %d: gold %s, an hour %s, moved %s", i, tostring(a.gold), tostring(a.goldHour), tostring(a.moved)))
		check(close(a.sale, c.a_sale) and close(a.hours, c.a_hours) and close(a.expected, c.a_expected),
			string.format("personal %d: sale %s, hours %s, expected %s", i, tostring(a.sale), tostring(a.hours), tostring(a.expected)))
		for _, lang in ipairs({ "it", "en" }) do
			ns.SetLanguage(lang)
			local text = L.Text(r)
			check(text == c[lang], string.format("personal %d (%s): %q, not %q", i, lang, text, c[lang]))
		end
	end
	check(#Parity.personal >= 20, "personal cases")
	for i, t in ipairs(Parity.tie_break) do
		for k, row in ipairs(t.rows) do
			check(close(L.UpperRate(row), t.upper[k], 1e-6), string.format("tie_break %d: upper %d = %s, not %s", i, k, L.UpperRate(row), t.upper[k]))
		end
		local order = L.BreakTies(t.rows)
		check(same(order, t.order), string.format("tie_break %d: %s, not %s", i, show(order), show(t.order)))
	end
	check(#Parity.tie_break >= 5, "tie_break cases")
	for i, l in ipairs(Parity.learn_lines) do
		local x = L.Decode(l.line)
		check((x ~= nil) == l.ok, string.format("learn_lines %d: %s", i, l.line))
		check(x == nil or L.Encode(x) == l.line, string.format("learn_lines %d: written back", i))
	end
	for i, k in ipairs(Parity.learn_kinds) do
		check(L.StrategyOf(k.kind) == k.strategy, string.format("learn_kinds %d: %s", i, k.kind))
	end
	ns.SetLanguage(savedLang)
end

-- «Obiettivo da zero»: Goal.lua answers the goal_* cases as capital-core
-- ladder.rs does (crates/capital-engine/src/tests.rs).
do
	local Gl = ns.Goal
	local function close(a, b)
		if a == nil or b == nil then return a == b end
		return math.abs(a - b) <= 1e-6 * math.max(math.abs(a), math.abs(b), 1)
	end
	local function acts(name)
		local out = {}
		for _, a in ipairs(Parity.goal_sets[name]) do
			local x
			if a.hourly then
				x = Gl.Hourly(a.key, a.kind, a.per)
				if a.cap then x.cap = a.cap end
				if a.after then x.after = a.after end
			else
				x = Gl.Batch(a.key, a.kind, a.rep, a.gold, a.minutes, a.capital or 0, a.unit or 0)
			end
			if a.days then x.cashDays = a.days end
			if a.market then x.market = a.market end
			x.needs = a.needs
			if a.counted then x.doubt = Gl.PaceDoubt(a.counted) end
			out[#out + 1] = x
		end
		return out
	end
	for i, c in ipairs(Parity.goal_day) do
		local day = Gl.PlanDay(acts(c.set), c.cash, c.reserve or 0, c.minutes, c.first == true, c.with, c.left)
		check(#day == #c.expect, string.format("goal_day %d: %d blocks, not %d", i, #day, #c.expect))
		for k, w in ipairs(c.expect) do
			local b = day[k]
			check(b and b.key == w[1] and close(b.minutes, w[2]) and close(b.gold, w[3]) and close(b.capital, w[4]),
				string.format("goal_day %d, block %d: %s %s %s %s", i, k, tostring(b and b.key), tostring(b and b.minutes), tostring(b and b.gold), tostring(b and b.capital)))
		end
	end
	check(#Parity.goal_day >= 8, "goal_day cases")
	local function input(c)
		local s = Gl.Input(acts(c.set), c.cash, c.target, c.days, c.minutes)
		s.paths = c.paths or Gl.PATHS
		s.playShare = c.share or 1
		s.reserve = c.reserve or 0
		s.realised = c.realised or 1
		s.active = c.active or 1
		s.daySd = c.sd or Gl.DAY_SD
		s.played = c.played or 0
		s.onSale = c.on_sale or 0
		return s
	end
	for i, c in ipairs(Parity.goal_odds) do
		local s = input(c)
		local o, l = Gl.Simulate(s), Gl.Ladder(s)
		local w = c.expect
		check(o.measurable == w.measurable and close(o.p, w.p) and o.tenths == w.tenths, string.format("goal_odds %d: %s %s %s", i, tostring(o.measurable), tostring(o.p), tostring(o.tenths)))
		check(o.likely_day == w.likely and o.median_day == w.median and #o.by_day == w.n, string.format("goal_odds %d: likely %s median %s days %d", i, tostring(o.likely_day), tostring(o.median_day), #o.by_day))
		check(l.mean_day == w.mean_day and close(l.today_gold, w.today), string.format("goal_odds %d: mean day %s, today %s", i, tostring(l.mean_day), tostring(l.today_gold)))
		local stages = {}
		for _, x in ipairs(l.stages) do stages[#stages + 1] = x.rung .. ":" .. x.day end
		local want = {}
		for _, x in ipairs(w.stages) do want[#want + 1] = x[1] .. ":" .. x[2] end
		check(table.concat(stages, ",") == table.concat(want, ","), string.format("goal_odds %d: stages %s, not %s", i, table.concat(stages, ","), table.concat(want, ",")))
		if c.up then
			local e = Gl.Levers(s, c.up, c.up_minutes)
			local got, exp = {}, {}
			for _, x in ipairs(e) do got[#got + 1] = table.concat({ x.lever, x.profession or "", x.odds.tenths, x.odds.likely_day or -1 }, "/") end
			for _, x in ipairs(w.levers) do exp[#exp + 1] = table.concat({ x[1], x[2], x[3], x[4] }, "/") end
			check(table.concat(got, ",") == table.concat(exp, ","), string.format("goal_odds %d: levers %s, not %s", i, table.concat(got, ","), table.concat(exp, ",")))
			local best = Gl.BestLever(o, e)
			check((best and best.lever) == w.best, string.format("goal_odds %d: best %s", i, tostring(best and best.lever)))
		end
	end
	check(#Parity.goal_odds >= 6, "goal_odds cases")
	for i, c in ipairs(Parity.goal_longer) do
		local s = input(c)
		local alt = Gl.Longer(s, Gl.Simulate(s), c.preset, c.salt or 0)
		local w = c.expect
		local amounts = Gl.SmallerAmounts(c.cash, c.target)
		check(table.concat(amounts, ",") == table.concat(w.amounts, ","), string.format("goal_longer %d: amounts %s", i, table.concat(amounts, ",")))
		if w.none then
			check(alt == nil, string.format("goal_longer %d: none, not %s", i, tostring(alt and alt.days)))
		else
			check(alt and alt.days == w.days and alt.target == w.target and close(alt.odds.p, w.p) and alt.odds.likely_day == w.likely,
				string.format("goal_longer %d: %s %s %s %s", i, tostring(alt and alt.days), tostring(alt and alt.target), tostring(alt and alt.odds.p), tostring(alt and alt.odds.likely_day)))
		end
	end
	check(#Parity.goal_longer >= 8, "goal_longer cases")
	for i, c in ipairs(Parity.goal_steps) do
		local a = acts(c.set)
		local blocks = c.ladder and Gl.Ladder(input(c)).today or Gl.PlanDay(a, c.cash, c.reserve or 0, c.minutes, true, nil, nil)
		local steps = Gl.NextSteps(blocks, a, c.chip, c.progress or 0, c.n, c.here and { [c.here] = true } or nil)
		check(#steps == #c.expect, string.format("goal_steps %d: %d steps, not %d", i, #steps, #c.expect))
		for k, w in ipairs(c.expect) do
			local st = steps[k]
			check(st and st.place == w.place and table.concat(st.keys, ",") == w.keys and (st.measure == true) == (w.measure == true)
				and close(st.minutes, w.minutes) and close(st.gold, w.gold) and close(st.capital, w.capital),
				string.format("goal_steps %d, step %d: %s %s %s %s", i, k, tostring(st and st.place), tostring(st and table.concat(st.keys, ",")), tostring(st and st.minutes), tostring(st and st.gold)))
		end
	end
	check(#Parity.goal_steps >= 4, "goal_steps cases")
	for i, c in ipairs(Parity.goal_realised) do
		local cps = {}
		for _, x in ipairs(c.cps) do cps[#cps + 1] = { at = x.at, minutes = x.minutes, gold = x.gold, planned = x.planned, planned_minutes = x.pm or 0 } end
		local r, w = Gl.Realisation(cps), c.expect
		check(close(r.factor, w.factor) and close(r.observed, w.observed) and r.sessions == w.sessions and close(r.pace_hour, w.pace)
			and close(r.spread, w.spread) and close(r.time_ratio, w.time_ratio) and close(r.minutes, w.minutes),
			string.format("goal_realised %d: %s %s %s %s", i, tostring(r.factor), tostring(r.observed), tostring(r.pace_hour), tostring(r.spread)))
	end
	check(#Parity.goal_realised >= 4, "goal_realised cases")
	for i, c in ipairs(Parity.goal_farm) do
		local a, w = Gl.FarmActivity("farm:x", "farm", c.pace, c.per_kill, c.cap_kills, c.after_cap, "measured_here", c.counted), c.expect
		check(close(a.doubt, w.doubt or 0) and close(a.perHour, w.per) and close(a.cap, w.cap) and close(a.after, w.after) and close(a.market, w.market) and a.cashDays == w.days and a.basis == w.basis,
			string.format("goal_farm %d: %s %s %s %s", i, tostring(a.perHour), tostring(a.cap), tostring(a.market), a.basis))
	end
	check(#Parity.goal_farm >= 4, "goal_farm cases")
	for i, c in ipairs(Parity.goal_active) do
		check(close(Gl.ActiveShare(c.active, c.span), c.expect), string.format("goal_active %d: %s", i, tostring(Gl.ActiveShare(c.active, c.span))))
	end
	check(#Parity.goal_active >= 4, "goal_active cases")
	for i, c in ipairs(Parity.goal_chip) do
		local w = c.expect
		if c.chip then
			local m, own = Gl.ChipMinutes(c.chip, c.days)
			check(close(m, w.minutes) and own == (w.own == true), string.format("goal_chip %d: %s %s", i, tostring(m), tostring(own)))
		elseif c.known then
			check(close(Gl.PlayShare(c.known, c.played), w.share), string.format("goal_chip %d: share %s", i, tostring(Gl.PlayShare(c.known, c.played))))
		else
			check(Gl.NextRound(c.gold) == w.round, string.format("goal_chip %d: %s", i, tostring(Gl.NextRound(c.gold))))
		end
	end
	check(#Parity.goal_chip >= 10, "goal_chip cases")
end

-- The gold waiting at the mailbox.
for i, c in ipairs(Parity.waiting) do
	local was = mock.now
	mock.now = 1007200
	local w = ns.Auctions.Waiting({ seen = { mail = 1000000 }, posts = Parity.waiting_posts, ends = c.ends or {}, mailSales = c.letters })
	mock.now = was
	check(w.n == c.expect[1] and w.gold == c.expect[2] and w.upTo == c.expect[3], string.format("waiting %d: %s %s %s", i, tostring(w.n), tostring(w.gold), tostring(w.upTo)))
end
check(#Parity.waiting >= 7, "waiting cases")

io.write(string.format("parity tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
