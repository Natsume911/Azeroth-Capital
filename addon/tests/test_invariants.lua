-- Invariants of the addon's own decisions, on thousands of generated cases
-- (rand.lua: seeded, the same cases on every run), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_invariants.lua
--   INVARIANT_SEED=7 lua5.1 test_invariants.lua   (other cases)
--
-- The rules, whatever the prices, the bags and the gold:
--   * never a unit bought above its line's ceiling (Sets.lua, Auctionator.lua,
--     Vendor.lua, Disenchant.lua), never more gold than the gold less the
--     plan's reserve (Sets.lua), never half a recipe (what is held and
--     bought covers every craft that fits, essences 3 lesser = 1 greater);
--   * never a price written under what a merchant pays once the house's cut
--     is taken, nor outside the plan's band (Guard.lua);
--   * a craft's profit is its best outlet less its reagents (Crafting.lua);
--   * an essence bought the other way only when it costs less (Disenchant.lua).

package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")
local R = dofile("rand.lua")

local failures, passed, cases = 0, 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end
-- A property over `n` cases from `seed`: one check, the first broken case
-- said.
local function property(name, seed, n, f)
	local err = R.check(name, seed, n, f)
	cases = cases + n
	check(err == nil, err or name)
end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
local C, D, G, S, V, A, Q = ns.CraftQueue, ns.Disenchant, ns.Guard, ns.Sets, ns.Vendor, ns.Auctionator, ns.Queue

local function netOf(price, cut) return math.floor(price * (1 - cut)) end
local function pos(r, lo, hi, p) return r:maybe(p or 0.8, function() return r:int(lo, hi) end) end

-- ------------------------------------------------------------ a craft

property("a craft's worth is its best outlet less its reagents", 101, 4000, function(r)
	local o = {
		ask = pos(r, 1, 500000), sold = r:pick({ false, 0, 0.4, 3, 250 }) or nil, cut = r:pick({ 500, 1500, r:int(0, 5000) }),
		lost = r:int(0, 3000), vendor = pos(r, 1, 80000, 0.5), yield = r:pick({ 1, 1, 2, 1.5, 3 }), de = pos(r, 1, 400000, 0.3), r = {},
	}
	for k = 1, r:int(0, 4) do
		o.r[k] = { n = r:int(1, 20), ask = pos(r, 1, 50000), buy = pos(r, 1, 50000, 0.3), sell = pos(r, 1, 20000, 0.5), held = r:int(0, 25), i = 1000 + k }
	end
	local w = C.Worth(o)
	local sells = not (o.sold and o.sold <= 0)
	if (w.auction ~= nil) ~= (o.ask ~= nil and sells) then return "an auction price without a sale, or none with one" end
	if w.auction and w.auction ~= math.floor(C.NetOfCut(o.ask, o.cut) * o.yield + 0.5) - o.lost then return "the auction's worth is not the price after the cut, less the deposits" end
	local best = w.auction
	local outlet = best and "auction"
	if w.merchant and (not best or w.merchant >= best) then best, outlet = w.merchant, "merchant" end
	if not best and not sells then best, outlet = 0, "none" end
	if w.disenchant and (w.auction or not sells) and (best == nil or w.disenchant > best) then best, outlet = w.disenchant, "disenchant" end
	if w.revenue ~= best or w.outlet ~= outlet then return string.format("revenue %s by %s, the best is %s by %s", tostring(w.revenue), tostring(w.outlet), tostring(best), tostring(outlet)) end
	local cost = 0
	for k, x in ipairs(w.reagents) do
		local g = o.r[k]
		if x.heldUnit and x.unit and x.heldUnit > x.unit then return "a held reagent counted over buying it back" end
		if x.held > g.n or x.held < 0 then return "more held than the craft takes" end
		cost = (cost and x.total) and cost + x.total or nil
	end
	if w.cost ~= cost then return "the cost is not the reagents' sum" end
	if w.cost and w.cost < 0 then return "a cost below zero" end
	if (w.profit ~= nil) ~= (w.revenue ~= nil and w.cost ~= nil) or (w.profit and w.profit ~= w.revenue - w.cost) then return "the profit is not the revenue less the cost" end
	return nil
end)

-- ---------------------------------------------- buying to sell to a merchant

property("purchases to sell to a merchant: under its price, within the gold and the bags", 202, 1500, function(r)
	local prices, commodity, stacks, listings = {}, {}, {}, {}
	for i = 1, 6 do
		prices[i] = pos(r, 1, 2000, 0.8)
		commodity[i] = r:chance(0.6)
		stacks[i] = r:int(1, 40)
	end
	for o = 1, r:int(0, 40) do listings[o] = { i = r:int(1, 6), k = "", n = r:int(1, 40), b = r:int(1, 20000) } end
	local groups = V.Opportunities(listings, function(i) return prices[i] end, function(i) return commodity[i] end)
	for _, g in ipairs(groups) do
		for _, lot in ipairs(g.lots) do
			if lot.n < 1 or lot.p <= 0 or lot.c >= g.vs * lot.n then return string.format("a lot of %d for %d at the merchant's %d", lot.n, lot.c, g.vs) end
		end
	end
	local budget = r:pick({ 0, r:int(0, 200000), r:int(0, 5000000) })
	local slots = r:maybe(0.5, function() return r:int(0, 30) end)
	local plan = V.Optimize(groups, budget, slots, function(i) return stacks[i] end, 2000)
	if plan.c < 0 or plan.c > budget then return string.format("spends %d of %d", plan.c, budget) end
	local used = 0
	for gi, pk in pairs(plan.picks) do
		local g = groups[gi]
		local n = 0
		for li, u in pairs(pk.units) do
			local lot = g.lots[li]
			if u > lot.n then return "more units than a lot has" end
			if g.kind == "item" then
				if u ~= lot.n then return "part of an auction" end
				used = used + math.ceil(lot.n / stacks[g.i])
			end
			n = n + u
		end
		if n ~= pk.n or n <= 0 then return "a pick's units do not add up" end
		if g.kind == "commodity" then used = used + math.ceil(pk.n / stacks[g.i]) end
	end
	if slots and used > slots then return string.format("%d slots of %d", used, slots) end
	return nil
end)

-- ---------------------------------------------------------- disenchanting

property("an item to disenchant is never worth paying up to what it gives", 303, 4000, function(r)
	local expected = r:int(-100, 500000)
	local minProfit, discount = r:int(1, 3000), r:range(0, 0.9)
	local c = D.Ceiling(expected, minProfit, discount)
	if c and (c < 1 or c > expected - minProfit or c > math.floor(expected * (1 - discount))) then return string.format("ceiling %d for %d", c, expected) end
	if not c and math.min(expected - minProfit, math.floor(expected * (1 - discount))) >= 1 then return "no ceiling where one is worth paying" end
	return nil
end)

property("essences bought the other way: only when that costs less, 3 lesser = 1 greater", 404, 4000, function(r)
	local n, greater = r:int(1, 60), r:chance(0.5)
	local own = pos(r, 1, 3000000, 0.7)
	local other = pos(r, 1, 3000000, 0.9)
	local spare = pos(r, 1, 50000, 0.6)
	local units, extra, worth = D.EssenceBuy(n, greater, own, other, spare)
	if not units then
		if other and other > 0 and own then
			local u, x = D.EssenceUnits(n, greater)
			local each = math.floor(other / math.max(1, u * 3))
			local w = math.max(0, other - (spare and math.min(spare, each) or 0) * x)
			if w < own then return "a cheaper way left out" end
		end
		return nil
	end
	if own and worth >= own then return string.format("counted %d, as it is %d", worth, own) end
	if worth < 0 or worth > other then return "the purchase counted outside its gold" end
	if greater and (units ~= n * 3 or extra ~= 0) then return "a greater is not three lesser" end
	if not greater and (units ~= math.ceil(n / 3) or extra ~= units * 3 - n) then return "a lesser is not a third of a greater" end
	return nil
end)

property("disenchants that make the same dust share its sales", 505, 1500, function(r)
	local deals, share = {}, r:range(0, 1)
	local sold = { [1] = pos(r, 1, 300), [2] = pos(r, 1, 300), [3] = pos(r, 1, 300) }
	for k = 1, r:int(0, 6) do
		local n = r:int(1, 30)
		local res = {}
		for item = 1, 3 do
			if r:chance(0.6) then res[#res + 1] = { item = item, units = n * r:range(0.1, 3), sold = sold[item] } end
		end
		deals[k] = { n = n, cost = r:int(1, 200000), expected = r:int(1, 20000), r = res }
	end
	local used = { [1] = r:maybe(0.3, function() return r:range(0, 10) end) }
	local before = {}
	for k, d in ipairs(deals) do before[d] = { n = d.n, cost = d.cost } end
	local kept = D.ShareResults(deals, used, share)
	local made = {}
	for _, d in ipairs(kept) do
		local b = before[d]
		if d.n < 1 or d.n > b.n then return "a deal grew" end
		if d.cost < b.cost * d.n / b.n - 1e-6 then return "the cost of the pieces kept understated" end
		if d.p <= 0 then return "a deal kept at a loss" end
		for _, x in ipairs(d.r) do made[x.item] = (made[x.item] or 0) + x.units * d.n / b.n end
	end
	for item, units in pairs(made) do
		local s = sold[item]
		local cap = (s and s > 0) and math.max(1, math.floor(s * share)) or 0
		if units > cap - (used[item] or 0) + 1e-6 then return string.format("item %d: %.2f made, %d sold a day at the share", item, units, cap) end
	end
	return nil
end)

property("an essence is worth at least its own price", 606, 3000, function(r)
	local own, other = pos(r, 1, 100000, 0.8), pos(r, 1, 100000, 0.8)
	local v = D.EssenceValue(own, other, r:chance(0.5))
	if (v == nil) ~= (own == nil) then return "a value made up, or one lost" end
	if v and v < own then return "less than its own price" end
	return nil
end)

property("a profession's path buys an essence the other way in the game's 3:1", 1212, 3000, function(r)
	local P = ns.Planner
	local books = {}
	for _, id in ipairs({ 16202, 16203 }) do
		if r:chance(0.9) then
			local levels, price = {}, r:int(1, 5000)
			for k = 1, r:int(1, 4) do
				levels[k] = { price, r:int(1, 100) }
				price = price + r:int(0, 2000)
			end
			books[id] = { levels = levels, listed = r:chance(0.5) and r:int(0, 400) or nil }
		end
	end
	local env = { book = function(id) return books[id] end, spare = function() return r:maybe(0.5, function() return r:int(1, 3000) end) end }
	local item, n = r:pick({ 16202, 16203 }), r:int(1, 40)
	local total = r:maybe(0.8, function() return r:int(1, 400000) end)
	local cv = P.Convert(env, item, n, total, r:pick({ 0, 0, 3 }))
	if not cv then return nil end
	if cv.wanted ~= n then return "converted for another quantity" end
	if item == 16203 and (cv.way ~= "join" or cv.i ~= 16202 or cv.n ~= 3 * n) then return string.format("%d greater from %d lesser (%s)", n, cv.n, cv.way) end
	if item == 16202 and (cv.way ~= "split" or cv.i ~= 16203 or cv.n ~= math.ceil(n / 3)) then return string.format("%d lesser from %d greater (%s)", n, cv.n, cv.way) end
	return nil
end)

-- ----------------------------------------------------------------- the guard

property("the guard's advice never says to post where a merchant pays more", 707, 4000, function(r)
	local rows = {}
	for k = 1, r:int(0, 8) do rows[k] = { unit = r:int(1, 20000), qty = r:int(1, 500), own = r:chance(0.1) } end
	local levels, total = G.Levels(rows)
	local book = G.Book(levels, total, { sold = pos(r, 1, 2000, 0.5), commodity = r:chance(0.7) })
	local cut = r:pick({ 0.05, 0.15 })
	local price, vendor, floor = r:int(1, 30000), pos(r, 1, 20000, 0.6), pos(r, 1, 25000, 0.3)
	local a = G.Assess({ price = price, qty = r:int(1, 200), book = book, mv = pos(r, 1, 30000, 0.5), vendor = vendor,
		cut = cut, floor = floor, sold = pos(r, 1, 500, 0.5) })
	if not a then return "no advice for a price" end
	if vendor and netOf(price, cut) <= vendor and a.level ~= "bad" then return "posting where a merchant pays as much is not called bad" end
	if a.suggest then
		if a.suggest <= price then return "a suggestion no higher than the price" end
		if vendor and netOf(a.suggest, cut) <= vendor then return string.format("suggests %d, nets %d, a merchant pays %d", a.suggest, netOf(a.suggest, cut), vendor) end
		if floor and a.suggest < floor then return "a suggestion under the floor" end
	end
	return nil
end)

property("a price held to the usual ceiling", 808, 4000, function(r)
	local ask, usual = r:int(1, 1000000), r:int(1, 1000000)
	local v = G.CeilToUsual(ask, usual)
	if v < 1 or v > ask or v > math.max(1, math.floor(usual * 1.5 + 0.5)) then return string.format("%d held to %d: %d", ask, usual, v) end
	return nil
end)

-- --------------------------------------------------------- Auctionator

property("Auctionator's terms keep each line's ceiling and quantity", 909, 2000, function(r)
	local saved = A.ClientName
	A.ClientName = function(id) return "Item " .. id end
	local lines = {}
	for k = 1, r:int(0, 8) do lines[k] = { i = r:int(1, 6), need = r:range(-2, 50), max = r:maybe(0.8, function() return r:range(-5, 100000) end) } end
	local terms = A.Terms(lines)
	A.ClientName = saved
	local first = {}
	for _, l in ipairs(lines) do
		if not first[l.i] and math.floor(l.need) > 0 then first[l.i] = l end
	end
	for _, t in ipairs(terms) do
		local id = tonumber(t.searchString:match("%d+"))
		local l = first[id]
		if not l then return "a term for nothing to buy" end
		if t.quantity ~= math.floor(l.need) then return "the quantity changed" end
		if t.maxPrice and (not l.max or t.maxPrice > l.max or t.maxPrice < 0) then return string.format("pays up to %s for a ceiling of %s", tostring(t.maxPrice), tostring(l.max)) end
	end
	return nil
end)

-- ------------------------------------------------- the price written

-- The app's data for one house, with nothing in it but `o`.
local function appData(o)
	local d = { version = 3, generated = mock.now - 3600, basis = mock.now - 3600, market = "eu/normal/alliance", attribution = "Data by Umbral Market",
		prices = {}, usual = {}, posts = {}, shopping = {}, crafts = {}, deals = {}, routes = {}, notices = {}, carry = {} }
	for k, v in pairs(o or {}) do d[k] = v end
	return d
end

-- An item the client has loaded, sold to a merchant for `vendor`.
local function item(id, vendor)
	mock.itemInfo[id] = { "Good " .. id, 1, 10, 1, 20, vendor or 0 }
	mock.cachedItems[id] = true
end

-- The last scan of this house: price levels { unit, units, … } by item.
local function scanOf(levels)
	local items = {}
	for id, flat in pairs(levels) do
		local units = 0
		for k = 2, #flat, 2 do units = units + flat[k] end
		if #flat >= 2 then items[id] = { flat[1], units, 1, flat[1], flat } end
	end
	ns.db.scan = { at = mock.now - 600, market = ns.Scan.Market(), listings = 50, items = items }
	ns.db.scans = {}
end

local GOOD = 990101
property("the price written is never under what a merchant pays after the cut, nor outside the plan's band", 1010, 2500, function(r)
	local vendor = pos(r, 1, 30000, 0.6)
	item(GOOD, vendor)
	local min = r:int(1, 60000)
	local mv = math.max(1, math.floor(min * r:range(0.5, 2)))
	local d = appData({ prices = { [GOOD] = { min, mv, r:int(0, 3000) } } })
	if r:chance(0.6) then d.usual[GOOD] = math.max(1, math.floor(min * r:range(0.3, 3))) end
	if r:chance(0.5) then
		local lo = math.max(1, math.floor(mv * r:range(0.5, 1)))
		local hi = math.floor(mv * r:range(1, 2)) + 1
		d.posts = { { i = GOOD, n = r:int(1, 40), min = lo, normal = math.max(lo, math.min(hi, mv)), max = hi, name = "Good" } }
	end
	AzerothCapitalAppData = d
	if r:chance(0.4) then
		local flat, price = {}, r:int(1, 60000)
		for _ = 1, r:int(1, 4) do
			flat[#flat + 1], flat[#flat + 2] = price, r:int(1, 300)
			price = price + r:int(1, 5000)
		end
		scanOf({ [GOOD] = flat })
	else
		ns.db.scan, ns.db.scans = nil, {}
	end
	local s = G.SellPrice(GOOD, r:int(1, 20))
	if not s then return nil end
	local cut = G.Cut()
	if s.price < 1 then return "a price under a copper" end
	if vendor and netOf(s.price, cut) <= vendor then return string.format("writes %d, nets %d, a merchant pays %d", s.price, netOf(s.price, cut), vendor) end
	local band = Q.BandFor(GOOD)
	if band and not s.reset then
		if s.price < band.min then return string.format("writes %d under the band's floor %d", s.price, band.min) end
		local floor = vendor and G.MerchantFloor and G.MerchantFloor(vendor, cut) or 0
		if s.price > math.max(band.max, floor) then return string.format("writes %d over the band's top %d", s.price, band.max) end
	end
	-- What the guard says of the price it wrote: never that a merchant pays more.
	local a = G.Assess({ price = s.price, qty = 1, vendor = vendor, cut = cut, mv = mv })
	if a and vendor and a.lines[1] and a.lines[1].level == "bad" and a.lines[1].text:find(ns.T("Al mercante", "The merchant"), 1, true) then return "the guard calls its own price worse than the merchant" end
	return nil
end)

-- ---------------------------------------------------------------- the sets

-- A plan of one to three crafts over four materials and the essences of
-- one tier, their ceilings, what the last scan saw, the bags and the gold.
local MATS = { 990201, 990202, 990203, 990204 }
local LESSER, GREATER = 16202, 16203
local function setsWorld(r)
	local ids = { MATS[1], MATS[2], MATS[3], MATS[4], LESSER, GREATER }
	local ceiling, vendorPrice = {}, {}
	for _, id in ipairs(ids) do
		item(id, r:int(0, 50))
		mock.commodities[id] = true
		ceiling[id] = r:int(1, 3000)
	end
	-- Each essence's ceiling near three times or a third of the other's.
	if r:chance(0.7) then ceiling[GREATER] = math.max(1, math.floor(ceiling[LESSER] * r:range(2, 4))) end
	vendorPrice[MATS[4]] = r:int(1, 500)
	local crafts, shopping, uses = {}, {}, {}
	for c = 1, r:int(1, 3) do
		local spell = 991000 + c
		local n = r:int(1, 20)
		local rs, seen = {}, {}
		for _ = 1, r:int(1, 3) do
			local id = r:pick(ids)
			if not seen[id] then
				seen[id] = true
				local g = { i = id, n = r:int(1, 4) }
				if id == MATS[4] then g.v, g.p = true, vendorPrice[id] end
				rs[#rs + 1] = g
				uses[id] = uses[id] or {}
				uses[id][#uses[id] + 1] = { s = spell, n = g.n * n }
			end
		end
		crafts[c] = { spell = spell, n = n, profit = r:int(1, 100000), name = "Craft " .. c, r = rs }
	end
	for _, id in ipairs(ids) do
		if uses[id] then
			local need = 0
			for _, u in ipairs(uses[id]) do need = need + u.n end
			local vendor = id == MATS[4]
			shopping[#shopping + 1] = { i = id, n = need, cost = need * (vendor and vendorPrice[id] or ceiling[id]), max = vendor and vendorPrice[id] or ceiling[id], vendor = vendor, u = uses[id], name = "Good " .. id }
		end
	end
	local gold = r:pick({ 0, r:int(1, 50000), r:int(50000, 3000000) })
	local reserve = r:pick({ 0.25, 0.25, r:range(0, 0.9), 0 })
	AzerothCapitalAppData = appData({ shopping = shopping, crafts = crafts, plan = { profit = 1, cash = 1, gold = gold, reserve = reserve, who = mock.player.guid } })
	mock.player.money = r:pick({ gold, r:int(0, 3000000), 0 })
	local bags = {}
	for _, id in ipairs(ids) do bags[id] = r:pick({ 0, 0, r:int(0, 30), r:int(0, 3) }) end
	C_Item.GetItemCount = function(id) return bags[id] or 0 end
	local levels = {}
	for _, id in ipairs(ids) do
		if id ~= MATS[4] and r:chance(0.85) then
			local flat, price = {}, math.max(1, math.floor(ceiling[id] * r:range(0.3, 1.3)))
			for _ = 1, r:int(0, 4) do
				flat[#flat + 1], flat[#flat + 2] = price, r:int(1, 80)
				price = price + r:int(0, 400)
			end
			levels[id] = flat
		end
	end
	mock.commodityResults = {}
	if r:chance(0.8) then scanOf(levels) else ns.db.scan, ns.db.scans = nil, {} end
	ns.db.purchases = { log = {}, generated = AzerothCapitalAppData.generated, since = mock.now - 3600 }
	local c = ns.Char()
	c.mail, c.seen.mail = nil, nil
	ns.db.merchants = {}
	return { bags = bags, ceiling = ceiling, vendorPrice = vendorPrice, crafts = crafts, gold = gold, reserve = reserve }
end

property("the sets: within the gold less the reserve and the ceilings, never half a recipe", 1111, 2500, function(r)
	local w = setsWorld(r)
	local out = S.Compute()
	if out.spent < 0 or out.spent > out.spendable then return string.format("spends %d of %d", out.spent, out.spendable) end
	if out.left < 0 then return "less than nothing left" end
	local money = mock.player.money
	local base = w.gold > 0 and w.gold or (ns.Session and tonumber(ns.Session.startMoney)) or money
	-- (Never under the share of what the purse holds now.)
	local reserve = S.Reserve(math.max(base, money), w.reserve)
	if out.spendable ~= math.max(0, money - reserve) then return string.format("%d to spend of %d gold, %d kept", out.spendable, money, reserve) end
	local bought, cost = {}, 0
	for _, e in ipairs(out.lines) do
		if e.need <= 0 then return "a line of nothing" end
		bought[e.i] = (bought[e.i] or 0) + e.need
		cost = cost + e.cost
		if e.vendor then
			if e.cost ~= e.need * w.vendorPrice[e.i] then return "a merchant's reagent not at the merchant's price" end
		else
			-- (A line that buys an essence both as it is and for the other
			-- one of its tier says the lower of the two ceilings, Sets.lua
			-- S.AddConverted: each part was counted up to its own.)
			local top = e.max
			if e.cv then
				local conv = e.cv.way == "join" and math.floor(w.ceiling[e.cv.i] / 3) or w.ceiling[e.cv.i] * 3
				top = math.max(e.max, w.ceiling[e.i], conv)
			end
			if e.cost > e.need * top then return string.format("item %d: %d for %d units at most %d each", e.i, e.cost, e.need, e.max) end
			-- The ceiling of an essence bought the other way: three lesser
			-- for a greater's, a third of a greater for a lesser's.
			local own = w.ceiling[e.i]
			local cv = e.cv
			if cv and cv.way == "join" and e.max * 3 > w.ceiling[cv.i] then return string.format("lesser essences bought at up to %d for a greater's ceiling of %d", e.max, w.ceiling[cv.i]) end
			if cv and cv.way == "split" and e.max > w.ceiling[cv.i] * 3 then return string.format("greater essences bought at up to %d for a lesser's ceiling of %d", e.max, w.ceiling[cv.i]) end
			if not cv and e.max > own then return string.format("item %d bought at up to %d over its ceiling %d", e.i, e.max, own) end
		end
	end
	if cost ~= out.spent then return string.format("the lines cost %d, the sets %d", cost, out.spent) end
	-- What the crafts that fit take, against what is held and bought.
	local demand = {}
	for _, b in ipairs(out.batches) do
		if b.fit > b.left then return "more crafts than the plan's" end
		for _, g in ipairs(b.reagents) do demand[g.i] = (demand[g.i] or 0) + g.per * b.fit end
	end
	for _, id in ipairs(MATS) do
		local have = w.bags[id] + (bought[id] or 0)
		if (demand[id] or 0) > have then return string.format("item %d: crafts take %d, held and bought %d", id, demand[id], have) end
	end
	local ls, gs = w.bags[LESSER] + (bought[LESSER] or 0), w.bags[GREATER] + (bought[GREATER] or 0)
	local dl, dg = demand[LESSER] or 0, demand[GREATER] or 0
	if ls + 3 * gs < dl + 3 * dg then
		return string.format("essences: crafts take %d lesser and %d greater, held and bought %d lesser and %d greater", dl, dg, ls, gs)
	end
	return nil
end)

-- --------------------------------------------------- the cases they found

-- A greater essence the plan needs: three lesser held make one, never
-- three (`a and f()` kept only the first of EssencePair's answers, and
-- every essence passed for a lesser one).
do
	local r = R.new(1)
	setsWorld(r)
	AzerothCapitalAppData.crafts = { { spell = 991001, n = 2, profit = 1000, name = "Craft", r = { { i = GREATER, n = 3 } } } }
	AzerothCapitalAppData.shopping = { { i = GREATER, n = 6, cost = 6000, max = 1000, vendor = false, u = { { s = 991001, n = 6 } }, name = "Greater" } }
	AzerothCapitalAppData.plan = { profit = 1, cash = 1, gold = 1000000, reserve = 0.25, who = mock.player.guid }
	mock.player.money = 1000000
	C_Item.GetItemCount = function(id) return id == LESSER and 9 or 0 end
	scanOf({ [GREATER] = { 900, 50 }, [LESSER] = { 400, 50 } })
	local out = S.Compute()
	local b = out.batches[1]
	local bought = 0
	for _, e in ipairs(out.lines) do if e.i == GREATER then bought = bought + e.need end end
	check(b.fit == 2 and bought == 3, "two crafts of three greater: the nine lesser held make three, three more bought: " .. tostring(b.fit) .. " fit, " .. bought .. " bought")
	local cv = S.ConvertOne(GREATER, 2, 1000, { items = { [LESSER] = { 300, 50, 1, 300, { 300, 50 } }, [GREATER] = { 1000, 50, 1, 1000, { 1000, 50 } } } })
	check(cv and cv.way == "join" and cv.n == 6 and cv.max == 333, "two greater bought as lesser: six of them, at no more than a third of the greater's ceiling: " .. tostring(cv and cv.n))
end

-- The lowest price worth posting: the net after the cut above what a
-- merchant pays (17 345c at Blackwater: 20 407c netted only 17 345c).
do
	check(G.MerchantFloor(17345, 0.15) == 20408 and math.floor(20408 * 0.85) == 17346, "the floor nets a copper more than the merchant: " .. tostring(G.MerchantFloor(17345, 0.15)))
	check(G.MerchantFloor(5, 0.05) == 7 and G.MerchantFloor(nil, 0.05) == nil and G.MerchantFloor(0, 0.05) == nil, "the guard's old floor where it held")
	for v = 1, 3000 do
		local f = G.MerchantFloor(v, 0.05)
		if math.floor(f * 0.95) <= v or math.floor((f - 1) * 0.95) > v then check(false, "the floor of " .. v .. " is " .. f) break end
	end
	-- An item whose market sank under what a merchant pays: the price
	-- written is the merchant's floor, not the market's.
	item(GOOD, 1000)
	AzerothCapitalAppData = appData({ prices = { [GOOD] = { 800, 800, 500 } } })
	ns.db.scan, ns.db.scans = nil, {}
	local s = G.SellPrice(GOOD, 5)
	check(s and s.price == G.MerchantFloor(1000, 0.05), "under the merchant's floor, the floor is written: " .. tostring(s and s.price))
end

-- Gear to disenchant from the addon's own deals says the player's own
-- disenchants it rests on (the count is D.Observed's second answer, lost
-- to `a and f()` before).
do
	local facts, observed = D.Facts, D.Observed
	D.Facts = function() return { band = "green:armor:20" } end
	D.Observed = function() return 9400, 34 end
	local text, n = D.AverageText({ i = 4368, sell = 9400 })
	D.Facts, D.Observed = facts, observed
	check(n == 34 and text:find("34", 1, true) ~= nil, "observed over 34 of the player's own: " .. tostring(text))
end

check(#ns.MissingFiles() == 0, "every file loaded")
check(#(AzerothCapitalDB.errors or {}) == 0, "no errors recorded: " .. tostring(AzerothCapitalDB.errors and AzerothCapitalDB.errors[1] and AzerothCapitalDB.errors[1].m))

io.write(string.format("invariant tests: %d passed, %d failed (%d cases)\n", passed, failures, cases))
if failures > 0 then os.exit(1) end
