-- A material the character can make itself (Crafting.lua C.Value, Sets.lua
-- S.Takes): the recipe's cost counts it at what making it takes, the
-- shopping buys what it is made of, the steps make it first, and every place
-- that says what a recipe takes says so. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_make.lua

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
AzerothCapitalDB.settings.autoMail, AzerothCapitalDB.settings.autoBank = false, false
local C, S, F, K, E, T = ns.CraftQueue, ns.Sets, ns.Follow, ns.NativeCraft, ns.Errands, ns.Terminal

local BAG, BOLT, CLOTH, THREAD = 10050, 4339, 4338, 4291
local R_BAG, R_BOLT = 12065, 3865
local bags, bank = {}, {}
C_Item.GetItemCount = function(id, withBank) return (bags[id] or 0) + (withBank and bank[id] or 0) end
local gold = 1000000
GetMoney = function() return gold end
ns.Session.startMoney = gold
local guid = UnitGUID("player")
local prices = { [BAG] = { 9000, 9000, 5 }, [BOLT] = { 1000, 1000, 5 }, [CLOTH] = { 160, 160, 5 } }
local names = { [BAG] = "Mageweave Bag", [BOLT] = "Bolt of Mageweave", [CLOTH] = "Mageweave Cloth", [THREAD] = "Silken Thread" }
C_Item.GetItemNameByID = function(id) return names[id] end
C_Item.GetItemInfo = function(id) return names[id] end
AzerothCapitalAppData = { generated = mock.now - 600, market = ns.Scan.Market(), prices = prices, deals = {}, chars = { [guid] = { shopping = {}, posts = {}, crafts = {} } } }
local schematics = {
	[R_BAG] = { name = "Mageweave Bag", prof = "Tailoring", out = BAG, min = 1, max = 1, r = { { BOLT, 4 }, { THREAD, 2 } } },
	[R_BOLT] = { name = "Bolt of Mageweave", prof = "Tailoring", out = BOLT, min = 1, max = 1, r = { { CLOTH, 5 } } },
}
AzerothCapitalDB.schematics = schematics
ns.Char().recipes = { [R_BAG] = { prof = "Tailoring" }, [R_BOLT] = { prof = "Tailoring" } }
C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Tailoring", skillLevel = 225, maxSkillLevel = 300 } end
ns.Char().professions = { { name = "Tailoring", rank = 225, max = 300 } }
AzerothCapitalDB.merchants = { [2] = { name = "Threads", at = mock.now, faction = "Alliance", items = { { i = THREAD, p = 500, n = 1 } } } }

local function bump()
	mock.now = mock.now + 61
	ns.Touch()
	mock.fire("BAG_UPDATE_DELAYED")
	mock.fire("PLAYER_MONEY")
	K.Forget()
end
local function reagent(v, id)
	for _, x in ipairs(v and v.reagents or {}) do if x.i == id then return x end end
	return nil
end
local function line(list, id)
	for _, e in ipairs(list or {}) do if e.i == id then return e end end
	return nil
end
local THREAD_PRICE = ns.VendorBuyPrice(THREAD)
check(THREAD_PRICE ~= nil and THREAD_PRICE > 0, "the thread's merchant price is known")

-- ------------------------------------------------------------- the cost
do
	bump()
	local v = C.Value(R_BAG)
	local x = reagent(v, BOLT)
	check(x.basis == "craft" and x.unit == 800 and x.make and x.make.spell == R_BOLT and x.make.crafts == 4 and x.make.yield == 1, "four bolts, each made of 8s of cloth: " .. tostring(x.basis) .. " " .. tostring(x.unit))
	check(v.cost == 3200 + 2 * THREAD_PRICE, "the bag costs the cloth and the thread: " .. tostring(v.cost))
	check(#x.make.r == 1 and x.make.r[1].i == CLOTH and x.make.r[1].per == 5 and x.make.r[1].unit == 160, "and says what the bolts are made of")
	check(C.MakeText(v) == "4 Bolt of Mageweave", "in words: " .. tostring(C.MakeText(v)))
	check(has(K.MakeText(v), "4 Bolt of Mageweave"), "said under the recipe's figures: " .. tostring(K.MakeText(v)))
	-- The bolt itself is a recipe as any other.
	check(reagent(C.Value(R_BOLT), CLOTH).make == nil, "the bolt's own cloth is bought")
	-- The path to 300 weighs what it makes by itself.
	check(reagent(C.Value(R_BAG, ns.Leveling.PathMemo()), BOLT).make == nil, "not in the path's own valuation")

	prices[CLOTH] = { 191, 191, 5 }
	bump()
	check(reagent(C.Value(R_BAG), BOLT).basis == "auction" and C.MakeText(C.Value(R_BAG)) == nil, "less than 5% saved: bought")
	prices[CLOTH] = { 190, 190, 5 }
	bump()
	check(reagent(C.Value(R_BAG), BOLT).basis == "craft", "5%: made")
	prices[CLOTH] = { 160, 160, 5 }

	-- What it needs to be made: known, no cooldown, no yield left to chance,
	-- nothing the player never wants.
	ns.Char().recipes[R_BOLT] = nil
	bump()
	check(reagent(C.Value(R_BAG), BOLT).basis == "auction", "a recipe not learned makes nothing")
	ns.Char().recipes[R_BOLT] = { prof = "Tailoring" }
	schematics[R_BOLT].max = 2
	bump()
	check(reagent(C.Value(R_BAG), BOLT).basis == "auction", "nor one that gives one or two")
	schematics[R_BOLT].max = 1
	ns.Char().cooldowns = { [R_BOLT] = mock.now - 10 }
	bump()
	check(reagent(C.Value(R_BAG), BOLT).basis == "auction", "nor one with a cooldown")
	ns.Char().cooldowns = nil
	ns.Never.Set(CLOTH, true)
	bump()
	check(reagent(C.Value(R_BAG), BOLT).basis == "auction", "nor one of something never wanted")
	ns.Never.Set(CLOTH, false)

	-- Nobody sells bolts: made.
	prices[BOLT] = nil
	bump()
	check(reagent(C.Value(R_BAG), BOLT).basis == "craft" and C.Value(R_BAG).profit ~= nil, "no bolt on sale: made, and the profit is known")
	prices[BOLT] = { 1000, 1000, 5 }

	-- Held first: two bolts, and cloth for one more at what selling it nets.
	bags[BOLT], bags[CLOTH] = 2, 5
	bump()
	local w = C.Value(R_BAG)
	local y = reagent(w, BOLT)
	check(y.make and y.make.crafts == 2 and y.make.units == 2 and y.held == 2, "two of the four are made: " .. tostring(y.make and y.make.units))
	-- 5 cloth held at 152 (the price less the cut), 5 bought at 160: 1560 for two.
	check(y.unit == 780, "the cloth held counts what selling it would bring: " .. tostring(y.unit))
	check(C.Craftable(R_BAG) == 0 and C.Allows(w, function(i) return bags[i] or 0 end, 5) == 0, "no thread: no bag yet")
	bags[THREAD], bags[CLOTH] = 2, 10
	bump()
	check(C.Craftable(R_BAG) == 0 and C.Allows(C.Value(R_BAG), function(i) return bags[i] or 0 end, 5) == 1, "one bag once the bolts are made")
	check(C.PickFirst(R_BAG, 1) == R_BOLT and C.PickFirst(R_BOLT, 1) == R_BOLT, "the bolt is the recipe to pick")
	bags[BOLT] = 4
	bump()
	check(C.PickFirst(R_BAG, 1) == R_BAG, "the bag, with its bolts in the bags")
	bags = {}
	bump()
end

-- --------------------------------------------------------- the shopping
do
	local r = S.ForRecipe(R_BAG, 3)
	check(r and r.fit == 3 and line(r.lines, CLOTH) and line(r.lines, CLOTH).need == 60 and not line(r.lines, BOLT), "three bags: 60 cloth to buy, no bolt")
	check(line(r.merchant, THREAD) and line(r.merchant, THREAD).need == 6, "and six threads from a merchant")
	local bolt = line(r.reagents, BOLT)
	check(bolt and bolt.make and bolt.make.units == 12 and bolt.make.crafts == 12 and bolt.toMake == 12, "twelve bolts to make")
	bags[BOLT], bags[CLOTH] = 5, 7
	bump()
	r = S.ForRecipe(R_BAG, 3)
	check(line(r.lines, CLOTH).need == 28 and line(r.reagents, BOLT).make.units == 7, "five bolts and seven cloth held: 28 cloth for seven bolts, " .. line(r.lines, CLOTH).need)
	local words = {}
	for _, l in ipairs(K.Overview(r)) do words[#words + 1] = l[1] end
	words = table.concat(words, "\n")
	check(has(words, "Bolt of Mageweave: ne hai 5 · da creare 7") and has(words, "Mageweave Cloth: ne hai 7 · da comprare 28"), "the hover says both: " .. words)
	bags = {}

	-- A bolt that gives three at a time: what the last one leaves over goes
	-- to the next bag.
	schematics[R_BOLT].min, schematics[R_BOLT].max = 3, 3
	schematics[R_BOLT].r = { { CLOTH, 15 } }
	bump()
	r = S.ForRecipe(R_BAG, 3)
	check(line(r.lines, CLOTH).need == 60 and line(r.reagents, BOLT).make.crafts == 4, "twelve bolts, three at a time: four crafts, " .. tostring(line(r.lines, CLOTH).need))
	schematics[R_BOLT].min, schematics[R_BOLT].max, schematics[R_BOLT].r = 1, 1, { { CLOTH, 5 } }
	bump()

	-- The cloth the last scan saw does not do: the bolts it sold are bought.
	local house = ns.Scan.Market()
	local forHouse = ns.Scan.ForHouse
	ns.Scan.ForHouse = function(m) return m == house and { at = mock.now - 60, items = { [CLOTH] = { 160, 10, 1, 160, { 160, 10 } }, [BOLT] = { 1000, 40, 2, 1000, { 1000, 40 } } } } or nil end
	bump()
	r = S.ForRecipe(R_BAG, 1)
	check(r and r.fit == 1 and line(r.lines, BOLT) and line(r.lines, BOLT).need == 4, "not enough cloth on sale: the bolts are bought as they are, fit " .. tostring(r and r.fit))
	ns.Scan.ForHouse = forHouse
	bump()
end

-- ------------------------------------------------------- what is followed
do
	check(F.Craft({ spell = R_BAG, name = "Mageweave Bag", crafts = 2, from = "box" }) == true, "two bags asked for")
	bump()
	local st = F.State()
	check(st.need[CLOTH] == 40 and st.need[BOLT] == nil and st.need[THREAD] == 4, "the bags should hold the cloth and the thread")
	bags[CLOTH], bags[THREAD] = 40, 4
	bump()
	local t = F.Task({})
	check(t and t.spell == R_BOLT and t.n == 8 and has(t.title, "Bolt of Mageweave") and has(t.detail, "Mageweave Bag"), "all in the bags: the bolts first, " .. tostring(t and t.title) .. " · " .. tostring(t and t.detail))
	check(K.Want(R_BOLT) == 8 and K.Piece(R_BOLT) and has(K.Label(R_BOLT), "prima: crea 8"), "the profession window says so too: " .. tostring(K.Label(R_BOLT)))
	bags[CLOTH], bags[BOLT] = 0, 8
	bump()
	t = F.Task({})
	check(t and t.spell == R_BAG and t.n == 2, "then the bags: " .. tostring(t and t.title))
	check(K.Piece(R_BOLT) == nil, "nothing left to make first")
	F.Stop()
	bags = {}
	bump()
end

-- ----------------------------------------------------- the app's own plan
do
	local me = AzerothCapitalAppData.chars[guid]
	me.plan = { gold = 1000000, profit = 20000 }
	me.crafts = { { spell = R_BAG, name = "Mageweave Bag", n = 2, profit = 20000,
		r = { { i = BOLT, n = 4, mk = { s = R_BOLT, y = 1, r = { { i = CLOTH, n = 5 } } } }, { i = THREAD, n = 2, v = true, p = THREAD_PRICE } } } }
	me.shopping = { { i = CLOTH, n = 40, max = 180, u = { { s = R_BAG, n = 40 } } }, { i = THREAD, n = 4, max = THREAD_PRICE, vendor = true, u = { { s = R_BAG, n = 4 } } } }
	AzerothCapitalAppData.generated = mock.now
	bump()
	local r = S.Current()
	local b = r.batches[1]
	check(b and b.fit == 2 and line(r.lines, CLOTH) and line(r.lines, CLOTH).need == 40 and not line(r.lines, BOLT), "the plan's cloth, for two bags")
	local missing, first = T.Missing(R_BAG, 2, {})
	check(line(missing, CLOTH) and line(missing, CLOTH).need == 40 and not line(missing, BOLT), "what it lacks is the cloth")
	check(#first == 1 and first[1].spell == R_BOLT and first[1].n == 8, "and eight bolts are made first")

	-- In the bank: the cloth is what to take.
	bank[CLOTH], bags[THREAD] = 40, 4
	bump()
	local need = E.BankNeeds()
	check(#need == 1 and need[1].i == CLOTH and need[1].n == 40, "the bank's step takes the cloth")
	bank = {}
	bags[CLOTH] = 40
	bump()
	local list = C.Entries()
	check(#list == 2 and list[1].spell == R_BOLT and list[1].n == 8 and list[1].craftable == 8 and list[2].spell == R_BAG, "at the window: the bolts, then the bag")
	local crafts = ns.Session.Crafts()
	check(crafts[1] and crafts[1].spell == R_BOLT and crafts[1].n == 8, "the guide's craft is the bolts")
	bags[CLOTH], bags[BOLT] = 0, 8
	bump()
	check(C.Entries()[1].spell == R_BAG and ns.Session.Crafts()[1].spell == R_BAG, "then the bag")
	-- (An app that says nothing of making: as before.)
	me.crafts[1].r[1].mk = nil
	bags = {}
	bump()
	check(S.Current().batches[1].fit == 0 and #S.Pieces() == 0, "a plan that buys bolts, and none on its list: not made up here")
	me.crafts, me.shopping, me.plan = {}, {}, nil
end

-- -------------------------------- what a second reading of it found (0.28)
do
	-- Bolts held are worth what making them again costs, never what they sell
	-- for: crafting them as told does not turn the bag into a loss.
	local none = C.Value(R_BAG)
	for _, held in ipairs({ 1, 3, 4, 9 }) do
		bags[BOLT] = held
		bump()
		local v = C.Value(R_BAG)
		check(v.cost == none.cost and v.profit == none.profit, held .. " bolts held: the same bag, " .. tostring(v.cost) .. " and " .. tostring(none.cost))
	end
	local x = reagent(C.Value(R_BAG), BOLT)
	check(x.basis == "held" and x.make and x.make.units == 0 and x.make.crafts == 0 and C.MakeText(C.Value(R_BAG)) == nil, "all held: none to make, none said")
	bags = {}
	bump()

	-- Two recipes of the same bolts, one of them in the app's plan with bolts
	-- to buy: one way for both, and what is bought is not asked for again.
	local ROBE, R_ROBE = 10003, 12050
	names[ROBE], prices[ROBE] = "Black Mageweave Robe", { 9000, 9000, 50 }
	schematics[R_ROBE] = { name = "Black Mageweave Robe", prof = "Tailoring", out = ROBE, min = 1, max = 1, r = { { BOLT, 4 } } }
	ns.Char().recipes[R_ROBE] = { prof = "Tailoring" }
	local me = AzerothCapitalAppData.chars[guid]
	me.plan = { gold = 1000000, profit = 5000 }
	me.crafts = { { spell = R_ROBE, n = 5, profit = 5000, name = "Black Mageweave Robe", r = { { i = BOLT, n = 4 } } } }
	me.shopping = { { i = BOLT, n = 20, max = 1100, u = { { s = R_ROBE, n = 20 } } } }
	AzerothCapitalAppData.generated = mock.now
	bump()
	local both = { { spell = R_BAG, crafts = 5 }, { spell = R_ROBE, crafts = 5 } }
	local r = S.ForRecipes(both)
	check(r.fit == 10 and line(r.lines, CLOTH) and line(r.lines, CLOTH).need == 200 and not line(r.lines, BOLT), "forty bolts, all of cloth: " .. tostring(line(r.lines, CLOTH) and line(r.lines, CLOTH).need))
	bags[CLOTH], bags[THREAD] = 200, 10
	bump()
	r = S.ForRecipes(both)
	check(#r.lines == 0 and r.fit == 10, "bought: nothing more")
	F.Craft({ spell = R_BAG, name = "Mageweave Bag", crafts = 5 })
	F.Craft({ spell = R_ROBE, name = "Black Mageweave Robe", crafts = 5 })
	bump()
	local pieces = S.Pieces()
	check(F.State().need[CLOTH] == 200 and not F.State().need[BOLT] and pieces[1] and pieces[1].n == 40 and pieces[1].of[R_BAG] and pieces[1].of[R_ROBE], "followed too: forty bolts first, " .. tostring(pieces[1] and pieces[1].n))
	F.Stop()
	bags = {}

	-- The app's plan with four bolts held: the second batch says nothing of
	-- making, and the bolts held went to the first.
	me.crafts = {
		{ spell = R_ROBE, name = "Black Mageweave Robe", n = 5, profit = 30000, r = { { i = BOLT, n = 4, mk = { s = R_BOLT, y = 1, n = 20, r = { { i = CLOTH, n = 5 } } } } } },
		{ spell = R_BAG, name = "Mageweave Bag", n = 1, profit = 4000, r = { { i = BOLT, n = 4 }, { i = THREAD, n = 2, v = true, p = THREAD_PRICE } } },
	}
	me.shopping = { { i = CLOTH, n = 100, max = 180, u = { { s = R_ROBE, n = 100 } } }, { i = THREAD, n = 2, max = THREAD_PRICE, vendor = true, u = { { s = R_BAG, n = 2 } } } }
	bags[BOLT] = 4
	bump()
	r = S.Current()
	check(r.batches[1].fit == 5 and r.batches[2].fit == 1 and line(r.lines, CLOTH).need == 100, "both fit, with the cloth of the list: " .. r.batches[2].fit .. ", " .. tostring(line(r.lines, CLOTH) and line(r.lines, CLOTH).need))

	-- Bolts for the bags and bolts to sell: those made for the bags are not
	-- the batch to sell.
	me.crafts = {
		{ spell = R_BOLT, name = "Bolt of Mageweave", n = 10, profit = 4500, r = { { i = CLOTH, n = 5 } } },
		{ spell = R_BAG, name = "Mageweave Bag", n = 2, profit = 14000, r = { { i = BOLT, n = 4, mk = { s = R_BOLT, y = 1, n = 8, r = { { i = CLOTH, n = 5 } } } }, { i = THREAD, n = 2, v = true, p = THREAD_PRICE } } },
	}
	me.shopping = { { i = CLOTH, n = 90, max = 180, u = { { s = R_BOLT, n = 50 }, { s = R_BAG, n = 40 } } } }
	local gen = AzerothCapitalAppData.generated
	for i = 1, 8 do mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "bolt" .. i, R_BOLT) end
	bags = { [BOLT] = 8, [CLOTH] = 50, [THREAD] = 4 }
	bump()
	AzerothCapitalAppData.generated = gen
	check(C.Done(R_BOLT) == 0 and S.Current().batches[1].left == 10, "eight made for the bags: ten still to make to sell, " .. tostring(S.Current().batches[1].left))
	for i = 1, 3 do mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "more" .. i, R_BOLT) end
	bump()
	check(C.Done(R_BOLT) == 3 and S.Current().batches[1].left == 7, "three more: of those to sell")
	me.crafts, me.shopping, me.plan = {}, {}, nil
	bags = {}

	-- One, and more than one.
	check(has(C.FirstText({ n = 1, units = 1, name = "Bolt" }), "comprarlo") and has(C.FirstText({ n = 4, units = 4, name = "Bolt" }), "comprarli"), "one costs less than buying it, four than buying them")
end

io.write(string.format("make tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
