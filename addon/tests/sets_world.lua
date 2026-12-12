-- The world of the tests of complete sets (test_sets.lua and
-- test_never_half_recipe.lua): a plan of two crafts that share a reagent,
-- a merchant's reagent, a bargain, the last scan of the house, and the
-- states the player can be in (gold, bags, what is on sale).
--
--   Elixir of Greater Firepower ×20: 3 Firebloom, 1 Crystal Vial (merchant), 3 Fire Oil
--   Elixir of Brute Force ×10:       2 Firebloom, 2 Gromsblood, 1 Crystal Vial (merchant)
--
-- At the scan's prices one craft of the first costs 10s 70c (3 × 1s,
-- 20c, 3 × 2s 50c), one of the second 9s 20c; the whole plan 3g 6s. The
-- plan was made with 100g, a quarter kept back: 25g never to be touched.

local W = {}
W.FIREBLOOM, W.FIRE_OIL, W.VIAL, W.GROMSBLOOD, W.GOGGLES = 4625, 6371, 8925, 8846, 4368
W.ELIXIR, W.BRUTE = 26277, 17557
W.PLAN_GOLD, W.RESERVE = 1000000, 0.25
W.KEPT = 250000
W.VIAL_PRICE = 20
W.CEILING = { [4625] = 110, [6371] = 300, [8846] = 400, [4368] = 1000 }

-- The app's data. `o.only`: the first craft alone (its own lines).
function W.data(mock, o)
	o = o or {}
	local d = {
		version = 3, generated = mock.now - 3600, basis = mock.now - 3600, market = "eu/normal/alliance", attribution = "Data by Umbral Market",
		prices = { [4625] = { 100, 100, 5000 }, [6371] = { 250, 250, 3000 }, [8846] = { 350, 350, 2000 }, [4368] = { 1000, 1500, 300 } },
		-- Not in the crafts' order, on purpose: the chips follow the crafts.
		shopping = {
			{ i = W.GROMSBLOOD, n = 20, cost = 7000, max = 400, vendor = false, u = { { s = W.BRUTE, n = 20 } }, name = "Gromsblood" },
			{ i = W.FIRE_OIL, n = 60, cost = 15000, max = 300, vendor = false, u = { { s = W.ELIXIR, n = 60 } }, name = "Fire Oil" },
			{ i = W.FIREBLOOM, n = 80, cost = 8000, max = 110, vendor = false, u = { { s = W.ELIXIR, n = 60 }, { s = W.BRUTE, n = 20 } }, name = "Firebloom" },
			{ i = W.VIAL, n = 30, cost = 600, max = 20, vendor = true, u = { { s = W.ELIXIR, n = 20 }, { s = W.BRUTE, n = 10 } }, name = "Crystal Vial" },
		},
		crafts = {
			{ spell = W.ELIXIR, n = 20, profit = 60000, name = "Elixir of Greater Firepower",
				r = { { i = W.FIREBLOOM, n = 3 }, { i = W.VIAL, n = 1, v = true, p = W.VIAL_PRICE }, { i = W.FIRE_OIL, n = 3 } } },
			{ spell = W.BRUTE, n = 10, profit = 20000, name = "Elixir of Brute Force",
				r = { { i = W.FIREBLOOM, n = 2 }, { i = W.GROMSBLOOD, n = 2 }, { i = W.VIAL, n = 1, v = true, p = W.VIAL_PRICE } } },
		},
		plan = { profit = 80000, cash = 30600, gold = W.PLAN_GOLD, reserve = W.RESERVE, who = mock.player.guid },
		deals = { { i = W.GOGGLES, n = 2, max = 1000, sell = 1800, name = "Flying Tiger Goggles" } },
		posts = {}, routes = {}, notices = {}, carry = {},
	}
	if o.only then
		d.crafts = { d.crafts[1] }
		d.shopping = {
			{ i = W.FIREBLOOM, n = 60, cost = 6000, max = 110, vendor = false, u = { { s = W.ELIXIR, n = 60 } }, name = "Firebloom" },
			{ i = W.VIAL, n = 20, cost = 400, max = 20, vendor = true, u = { { s = W.ELIXIR, n = 20 } }, name = "Crystal Vial" },
			{ i = W.FIRE_OIL, n = 60, cost = 15000, max = 300, vendor = false, u = { { s = W.ELIXIR, n = 60 } }, name = "Fire Oil" },
		}
		d.deals = {}
	end
	return d
end

-- The last scan of the house: price levels { unit, units, … }. `o.gone`:
-- items not on sale at it.
function W.levels(o)
	local levels = {
		[4625] = { 100, 200, 105, 300 },
		[6371] = { 250, 300 },
		[8846] = { 350, 100 },
		[4368] = { 900, 3 },
	}
	for _, id in ipairs(o and o.gone or {}) do levels[id] = nil end
	return levels
end

function W.scan(ns, mock, o)
	local items = {}
	for id, flat in pairs(W.levels(o)) do
		local units = 0
		for k = 2, #flat, 2 do units = units + flat[k] end
		items[id] = { flat[1], units, 1, flat[1], flat }
	end
	ns.db.scan = { at = mock.now - 600, market = ns.Scan.Market(), listings = 50, items = items }
	ns.db.scans = {}
end

-- A state of the world: the gold, what the bags hold, what the scan saw.
--   o.money   copper the player has (default: the plan's 100g)
--   o.bags    { [item] = units held }
--   o.gone    items absent from the scan
--   o.only    the first craft alone
--   o.who     the character the plan is for (default: this one)
function W.state(mock, ns, o)
	o = o or {}
	AzerothCapitalAppData = W.data(mock, o)
	if o.who then AzerothCapitalAppData.plan.who = o.who end
	mock.player.money = o.money or W.PLAN_GOLD
	local bags = o.bags or {}
	C_Item.GetItemCount = function(id) return bags[id] or 0 end
	for _, id in ipairs({ W.FIREBLOOM, W.FIRE_OIL, W.VIAL, W.GROMSBLOOD }) do mock.commodities[id] = true end
	mock.commodityResults = {}
	W.scan(ns, mock, o)
	-- No purchase of this plan yet, no mailbox seen.
	ns.db.purchases = { log = {}, generated = AzerothCapitalAppData.generated, since = mock.now - 3600 }
	local c = ns.Char()
	c.mail, c.seen.mail = nil, nil
	ns.db.merchants = {}
end

-- What a quantity of an item costs at what the house shows within its
-- ceiling (the game's search when there is one, else the scan), at the
-- ceiling when nothing tells; a merchant's reagent at its price.
function W.cost(mock, o, item, n)
	if item == W.VIAL then return n * W.VIAL_PRICE end
	local max = W.CEILING[item]
	local levels = {}
	local live = mock.commodityResults[item]
	if live and #live > 0 then
		for _, r in ipairs(live) do
			if r.unitPrice <= max then levels[#levels + 1] = { r.unitPrice, r.quantity - (r.numOwnerItems or 0) } end
		end
		table.sort(levels, function(a, b) return a[1] < b[1] end)
	else
		local flat = W.levels(o)[item]
		if not flat then return n * max, 0 end
		for k = 1, #flat - 1, 2 do if flat[k] <= max then levels[#levels + 1] = { flat[k], flat[k + 1] } end end
	end
	local cost, left, onSale = 0, n, 0
	for _, l in ipairs(levels) do
		onSale = onSale + l[2]
		local take = math.min(left, l[2])
		cost, left = cost + take * l[1], left - take
	end
	-- Beyond what is on sale: at the ceiling (and flagged by the caller).
	return cost + left * max, onSale
end

return W
