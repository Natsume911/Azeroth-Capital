-- Tests of the crafts the player's own sales speak for: how many it sells
-- of an item on a selling day (Market.lua ns.OwnPace), the crafts of Today
-- beside the app's plan and the materials kept for them (Home.lua), against
-- the simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_pace.lua
--
-- The case it comes from: a leather the player sells by the hundred, whose
-- recipe pays, that neither the app's plan (made with little gold, for a
-- tenth of the house's sales) nor Today ever offered, while its materials
-- were put among the goods to sell.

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
local function has(s, part) return type(s) == "string" and s:find(part, 1, true) ~= nil end

AzerothCapitalDB = nil
AzerothCapitalAppData = nil
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
local H, N, S = ns.Home, ns.Native, ns.Session
AzerothCapitalDB.settings.autoScan = false
ns.Planner.For = function() return nil end

local LEATHER, RUGGED, ESSENCE, SPELL = 12810, 8170, 16202, 17181
local ARCANITE, THORIUM, CRYSTAL, WATER = 12360, 12359, 12363, 7080
for id, name in pairs({ [LEATHER] = "Enchanted Leather", [RUGGED] = "Rugged Leather", [ESSENCE] = "Lesser Eternal Essence", [ARCANITE] = "Arcanite Bar",
	[THORIUM] = "Thorium Bar", [CRYSTAL] = "Arcane Crystal", [WATER] = "Essence of Water" }) do
	mock.itemInfo[id] = { name, 1, 60, 0, 20, nil, 100, 7, 6 }
	mock.cachedItems[id] = true
end
local c = ns.Char()
mock.player.money = 1150000
local bags = {}
C_Item.GetItemCount = function(id) return bags[id] or 0 end
AzerothCapitalDB.schematics = {
	[SPELL] = { out = LEATHER, name = "Enchanted Leather", prof = "Enchanting", min = 1, max = 1, r = { { RUGGED, 1 }, { ESSENCE, 1 } } },
	[17187] = { out = ARCANITE, name = "Transmute: Arcanite", prof = "Alchemy", min = 1, max = 1, r = { { THORIUM, 1 }, { CRYSTAL, 1 } } },
	[17561] = { out = WATER, name = "Transmute: Earth to Water", prof = "Alchemy", min = 1, max = 1, r = { { THORIUM, 1 } } },
}
c.recipes = { [SPELL] = true }
-- (Alchemy's window open: Today looks at every profession all the same.)
check(ns.OpenProfession() ~= nil and #ns.CraftQueue.Recipes() == 0 and #ns.CraftQueue.Recipes(true) == 1, "an open profession holds the list to itself, unless all are asked for")
local market = ns.Scan.Market()
local function app(crafts, posts)
	AzerothCapitalAppData = { version = 2, generated = mock.now - 600, market = market, crafts = crafts or {}, shopping = {}, posts = posts or {}, prices = {
		-- (The app's sales a day are in tenths.)
		[LEATHER] = { 19100, 19000, 3050 }, [RUGGED] = { 900, 900, 9000 }, [ESSENCE] = { 14500, 14500, 2000 },
		[ARCANITE] = { 250000, 250000, 600 }, [THORIUM] = { 5000, 5000, 4000 }, [CRYSTAL] = { 150000, 150000, 900 }, [WATER] = { 40000, 40000, 800 },
	}, usual = {} }
	ns.OwnSalesChanged()
	ns.Touch()
end
local function own(o)
	local list = {}
	local ranking = H.Ranking("craft", 50)
	for _, r in ipairs(ranking) do if r.kind == "craft" then list[r.spell or 0] = r end end
	return list, #ranking
end

-- ---------------------------------------------- the pace of a selling day
app()
check(ns.OwnPace(LEATHER) == nil and ns.OwnSales(LEATHER) == 0, "nothing sold: no pace")
local function sale(daysAgo, n, id)
	c.invoices = c.invoices or {}
	c.invoices[#c.invoices + 1] = { kind = "sale", item = "Enchanted Leather", itemId = id or LEATHER, n = n, amount = n * 18000, at = mock.now - daysAgo * 86400 - 60 }
	ns.OwnSalesChanged()
end
sale(1, 40)
sale(1, 20)
sale(4, 50)
check(ns.OwnPace(LEATHER) == nil and ns.OwnSales(LEATHER) == 110, "two selling days are no pace")
sale(9, 90)
sale(20, 900)
check(ns.OwnPace(LEATHER) == 60 and ns.OwnSales(LEATHER) == 110, "the middle one of three selling days, two weeks back at most: " .. tostring(ns.OwnPace(LEATHER)))
check(ns.OwnPace(LEATHER, "eu/normal/horde") == nil, "at the other house: none")

-- ------------------------------------------------- crafts beside the plan
bags = { [RUGGED] = 40, [ESSENCE] = 40 }
app()
local v = ns.CraftQueue.Value(SPELL)
check(v and v.profit > 0 and v.craftable == 40, "the leather pays, forty can be made: " .. tostring(v and v.profit) .. " " .. tostring(v and v.craftable))
local room, mine = H.DayRoom(LEATHER)
check(room == 60 and mine == true, "the room of a day: the player's own pace, more than a tenth of 305")
local r = own()[SPELL]
check(r and r.n == 50 and has(r.what, "Crea 50 Enchanted Leather"), "Today offers it beside an empty plan, as many as a day takes (fifty at most): " .. tostring(r and r.what))
check(r and has(r.why, "tu di solito 60"), "and says how many the player usually sells: " .. tostring(r and r.why))
check(r and r.cost > 0 and r.cost < 200000, "ten short of the materials held: " .. tostring(r and r.cost))
-- Some made already: they come first.
bags[LEATHER] = 51
app()
r = own()[SPELL]
check(r and r.n == 10, "fifty-one to sell already: ten more: " .. tostring(r and r.n))
bags[LEATHER] = 160
app()
check(own()[SPELL] == nil, "over half of what the house sells in a day: none until they sell")
bags[LEATHER] = nil
-- Without sales of its own: a tenth of the house's day.
local invoices = c.invoices
c.invoices = {}
app()
check(own()[SPELL].n == 30 and not has(own()[SPELL].why, "tu di solito"), "no sales of its own: a tenth of the house's day: " .. own()[SPELL].n)
c.invoices = invoices
-- In the plan: the app's own line, once, with the plan's count.
app({ { spell = SPELL, n = 12, name = "Enchanted Leather", profit = 30000 } })
local list, rows = own()
check(rows == 1 and has(list[SPELL].what, "Crea 12 Enchanted Leather"), "in the plan: the plan's line alone: " .. rows .. " " .. tostring(list[SPELL] and list[SPELL].what))
-- The guide: the plan's crafts first; with none left, this one.
app()
local crafts = S.Crafts()
check(crafts[1] and crafts[1].spell == SPELL and crafts[1].n == 40, "the guide: as many as the bags allow: " .. tostring(crafts[1] and crafts[1].n))

-- ------------------------------------------- the materials kept for them
app({}, { { i = ESSENCE, n = 40, min = 13000, normal = 14500, max = 16000, name = "Lesser Eternal Essence" } })
local keep, had = H.CraftKeep(ESSENCE)
check(had == bags[ESSENCE] and select(2, H.CraftKeep(RUGGED)) == bags[RUGGED] and select(2, H.CraftKeep(5)) == nil, "with how many of each material the bags held; of what no recipe takes, nothing: " .. tostring(had))
check(keep and keep.n == 40 and keep.out == LEATHER and N.Spare(ESSENCE, 40) == 0, "the essences stay for the leather: " .. tostring(keep and keep.n))
mock.containers[0][1] = { itemID = ESSENCE, stackCount = 40 }
ns.Touch()
check(#ns.Queue.PostList() == 0, "and are not among the goods to sell")
local verdict = N.Verdict(ESSENCE)
check(verdict and verdict.kind == "keep" and has(verdict.text, "Tienili per creare Enchanted Leather") and has(verdict.context, "Usandoli guadagni circa "), "their tooltip says why: " .. tostring(verdict and verdict.text))
-- The recipe barely pays: as long as Today says to make it, its essences
-- are not for sale (the craft on one page and its essence sold on the other).
AzerothCapitalAppData.prices[LEATHER] = { 16100, 16000, 3050 }
ns.Touch()
local thin = ns.Terminal.OwnCrafts()[1]
check(thin and thin.spell and H.CraftKeep(ESSENCE) and H.CraftKeep(ESSENCE).n >= math.min(40, thin.n) and N.Spare(ESSENCE, 40) <= 40 - math.min(40, thin.n),
	"a thin gain: what Today says to make keeps its essences: " .. tostring(thin and thin.n) .. " " .. tostring(H.CraftKeep(ESSENCE) and H.CraftKeep(ESSENCE).n))
-- It pays no more: nothing says to make it, and they are for sale.
AzerothCapitalAppData.prices[LEATHER] = { 15000, 15000, 3050 }
ns.Touch()
check(#ns.Terminal.OwnCrafts() == 0 and H.CraftKeep(ESSENCE) == nil and #ns.Queue.PostList() == 1, "a recipe that does not pay keeps nothing")
-- (More of its materials held may make it pay: how many were counted is
-- known, so that those that just came are not told to sell before it is.)
check(select(2, H.CraftKeep(ESSENCE)) == bags[ESSENCE], "its materials are counted all the same: " .. tostring((select(2, H.CraftKeep(ESSENCE)))))
-- From recipes told as they were before something moved: the count is that
-- of then. (Of those at rest it is the same, and their word stays.)
do
	local C = ns.CraftQueue
	local recipes, before, was = C.Recipes, C.Recipes(true), bags[ESSENCE]
	C.Recipes = function() ns.told = (ns.told or 0) + 1 return before end
	bags[ESSENCE] = was + 20
	ns.HeldMoved()
	check(select(2, H.CraftKeep(ESSENCE)) == was and select(2, H.CraftKeep(RUGGED)) == bags[RUGGED], "told late: as many as then: " .. tostring((select(2, H.CraftKeep(ESSENCE)))))
	C.Recipes = recipes
	ns.Touch()
	check(select(2, H.CraftKeep(ESSENCE)) == was + 20, "worked out again: as many as now")
	bags[ESSENCE] = was
	ns.HeldMoved()
end

-- ------------------------------------------------------ one cooldown
bags = { [THORIUM] = 5, [CRYSTAL] = 2 }
c.recipes = { [17187] = true, [17561] = true }
app()
local both = own()
check(both[17187] and not both[17561], "of the transmutes that share a cooldown, the best alone")
app({ { spell = 17561, n = 1, name = "Transmute: Earth to Water", profit = 30000 } })
both = own()
check(both[17561] and not both[17187], "one of them in the plan: no other beside it")

-- ------------------------------------- essences bought as the other one
-- A greater essence bought and split: its three lesser cost a third each,
-- not nothing; one still held whole is not split yet.
local GREATER = 16203
mock.itemInfo[GREATER] = { "Greater Eternal Essence", 2, 60, 0, 10, nil, 100, 7, 12 }
AzerothCapitalAppData = nil
AzerothCapitalDB.merchants = {}
bags = { [ESSENCE] = 6, [RUGGED] = 2 }
AzerothCapitalDB.purchases = { log = {
	{ at = mock.now - 7200, c = c.guid, i = GREATER, n = 2, s = 60000, h = "f" },
	{ at = mock.now - 3600, c = c.guid, i = RUGGED, n = 2, s = 3000, h = "f" },
} }
AzerothCapitalDB.produced = {}
c.seen = c.seen or {}
c.seen.mail = mock.now - 60 -- (what was bought is out of the mailbox)
ns.HeldMoved()
ns.Touch()
local paid = ns.Paid(ESSENCE)
check(paid and paid.units == 6 and paid.unit == 10000 and paid.total == 60000, "six lesser from two greater: a third of the price each: " .. tostring(paid and paid.unit))
bags[GREATER] = 1
ns.HeldMoved()
ns.Touch()
paid = ns.Paid(ESSENCE)
check(paid and paid.units == 3 and paid.unit == 10000, "one greater still whole: three of them known: " .. tostring(paid and paid.units))
bags[GREATER] = nil
ns.HeldMoved()
ns.Touch()
local cost, full = ns.CraftQueue.CraftCostPaid(SPELL)
check(cost == 11500 and full == true, "a leather's cost: a third of a greater and the hide: " .. tostring(cost))
ns.CraftQueue.Produced(SPELL)
local batch = AzerothCapitalDB.produced[1]
check(batch.x == 11500 and batch.f == 1, "kept with the batch, every reagent in it")
AzerothCapitalDB.purchases.log[2] = nil
ns.HeldMoved()
ns.Touch()
cost, full = ns.CraftQueue.CraftCostPaid(SPELL)
check(cost == 10000 and full == false, "a hide nobody was paid for: said")
ns.CraftQueue.Produced(SPELL)
check(batch.n == 2 and batch.f == 1, "and the batch knows one of its two crafts is not whole")

io.write(string.format("own pace tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
