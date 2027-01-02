-- The shopping a profession's path asks for (Leveling.lua: L.StepLines,
-- L.WithinGold, L.MerchantLines), and whose skill and recipes it counts,
-- against the simulated client with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_pathshop.lua
--
-- An alchemist at 62 of 150 without the desktop app: with little gold, as
-- many whole crafts as it pays, never one material alone; what was gathered
-- since comes off the list; the most to pay follows the market after a new
-- scan; what is held covers the margin of 19 crafts in 20; a merchant's
-- vials have their own task and errand; two professions in one visit; a
-- recipe item of another profession, somebody else's profession window, a
-- rank that asks no level.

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

-- ------------------------------------------------------------ the world
local PEACE, SILVER, VIAL, EARTH, MAGE, BRIAR, SWIFT, LINEN = 2447, 765, 3371, 2449, 785, 2450, 2452, 2589
local MANA, HEAL, LION, REJUV, SPEED, BANDAGE = 2455, 118, 2454, 2456, 2459, 1251
local MAJOR, MAJOR_RECIPE, RUNE = 13446, 13480, 14047
-- { name, quality, item level, required level, stack, merchant price, class, subclass, bind }
local ITEMS = {
	[PEACE] = { "Peacebloom", 1, 5, 0, 20, 5, 7, 9, 0 }, [SILVER] = { "Silverleaf", 1, 5, 0, 20, 4, 7, 9, 0 }, [VIAL] = { "Empty Vial", 1, 1, 0, 20, 1, 7, 11, 0 },
	[EARTH] = { "Earthroot", 1, 15, 0, 20, 6, 7, 9, 0 }, [MAGE] = { "Mageroyal", 1, 10, 0, 20, 5, 7, 9, 0 }, [BRIAR] = { "Briarthorn", 1, 15, 0, 20, 6, 7, 9, 0 },
	[SWIFT] = { "Swiftthistle", 1, 15, 0, 20, 4, 7, 9, 0 }, [LINEN] = { "Linen Cloth", 1, 5, 0, 20, 13, 7, 5, 0 },
	[MANA] = { "Minor Mana Potion", 1, 10, 5, 5, 8, 0, 1, 0 }, [HEAL] = { "Minor Healing Potion", 1, 5, 1, 5, 5, 0, 1, 0 }, [LION] = { "Elixir of Lion's Strength", 1, 5, 1, 5, 6, 0, 2, 0 },
	[REJUV] = { "Minor Rejuvenation Potion", 1, 10, 5, 5, 10, 0, 1, 0 }, [SPEED] = { "Swiftness Potion", 1, 15, 5, 5, 20, 0, 1, 0 }, [BANDAGE] = { "Linen Bandage", 1, 5, 1, 20, 10, 0, 7, 0 },
	[2555] = { "Recipe: Swiftness Potion", 2, 15, 0, 1, 50, 9, 6, 0 }, [2556] = { "Recipe: Minor Rejuvenation Potion", 2, 10, 0, 1, 25, 9, 6, 0 },
	[MAJOR] = { "Major Healing Potion", 1, 45, 1, 5, 250, 0, 1, 0 }, [MAJOR_RECIPE] = { "Recipe: Major Healing Potion", 1, 275, 1, 1, 3000, 9, 6, 0 }, [RUNE] = { "Runecloth", 1, 50, 1, 20, 400, 7, 5, 0 },
}
for id, d in pairs(ITEMS) do mock.itemInfo[id], mock.cachedItems[id] = d, true end
for _, id in ipairs({ PEACE, SILVER, EARTH, MAGE, BRIAR, SWIFT, LINEN, RUNE }) do mock.commodities[id] = true end
C_Item.GetItemNameByID = function(id) return ITEMS[id] and ITEMS[id][1] end
local held = {}
C_Item.GetItemCount = function(id) return held[id] or 0 end
mock.containers = { [0] = {}, [1] = {} }

local second = nil -- (a second profession: its name, skill and cap)
GetProfessions = function() return 1, second and 2 or nil end
function GetProfessionInfo(i)
	if i == 1 then return "Alchemy", 1, 62, 150 end
	if i == 2 and second then return second[1], 2, second[2], second[3] end
end
local RECIPES = {
	[2330] = { "Minor Healing Potion", true, HEAL, { { PEACE, 1 }, { SILVER, 1 }, { VIAL, 1 } } },
	[2329] = { "Elixir of Lion's Strength", true, LION, { { EARTH, 1 }, { SILVER, 1 }, { VIAL, 1 } } },
	[2331] = { "Minor Mana Potion", true, MANA, { { MAGE, 1 }, { SILVER, 1 }, { VIAL, 1 } } },
	[2332] = { "Minor Rejuvenation Potion", false, REJUV, { { MAGE, 2 }, { PEACE, 1 }, { VIAL, 1 } } },
	[2335] = { "Swiftness Potion", false, SPEED, { { SWIFT, 1 }, { BRIAR, 1 }, { VIAL, 1 } } },
}
local open = { professionName = "Alchemy", skillLevel = 62, maxSkillLevel = 150 }
C_TradeSkillUI.GetAllRecipeIDs = function() local t = {} for id in pairs(RECIPES) do t[#t + 1] = id end table.sort(t) return t end
C_TradeSkillUI.GetRecipeInfo = function(id) local r = RECIPES[id] return r and { recipeID = id, name = r[1], learned = r[2] } end
C_TradeSkillUI.GetRecipeSchematic = function(id)
	local r = RECIPES[id]
	if not r then return { outputItemID = nil } end
	local slots = {}
	for _, x in ipairs(r[4]) do slots[#slots + 1] = { reagentType = 1, quantityRequired = x[2], reagents = { { itemID = x[1] } } } end
	return { outputItemID = r[3], quantityMin = 1, quantityMax = 1, reagentSlotSchematics = slots }
end
C_TradeSkillUI.GetBaseProfessionInfo = function() return open end
C_TradeSkillUI.GetRecipeCooldown = function() return 0 end

-- The house: { itemID, units each, unit price, how many }.
local MARKET = {
	{ PEACE, 20, 18, 12 }, { SILVER, 20, 15, 10 }, { MAGE, 20, 40, 6 }, { BRIAR, 20, 35, 6 }, { EARTH, 20, 30, 6 }, { SWIFT, 10, 45, 4 },
	{ HEAL, 5, 25, 8 }, { MANA, 5, 90, 6 }, { LION, 5, 70, 4 }, { REJUV, 5, 12, 3 }, { SPEED, 5, 250, 4 }, { LINEN, 20, 20, 10 }, { 2555, 1, 40000, 1 }, { 2556, 1, 3000, 2 },
}
local factor = {}
local function stock()
	mock.replicate = {}
	for _, m in ipairs(MARKET) do
		local unit = math.floor(m[3] * (factor[m[1]] or 1) + 0.5)
		for _ = 1, m[4] do mock.replicate[#mock.replicate + 1] = { itemID = m[1], count = m[2], buyout = m[2] * unit } end
	end
end
stock()
mock.owned, mock.mail = {}, {}
mock.player.money = 10000000

AzerothCapitalDB = nil
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")
local L, Q, A, E, P = ns.Leveling, ns.Queue, ns.NativeAuction, ns.Errands, ns.Planner

local ah, prof = mock.installBlizzardFrames()
local function openHouse()
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
end
local function scan()
	mock.now = mock.now + 7200
	mock.time = mock.now
	openHouse()
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
end
local function closeHouse()
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
end
-- What the Buy list asks of each item for the path, and its most to pay.
local function asks()
	local out, sets = Q.BuyList()
	local need, max, n = {}, {}, 0
	for _, e in ipairs(out) do need[e.i], max[e.i], n = e.need, e.max, n + 1 end
	return need, max, n, sets
end
local function hold(t)
	held = t
	ns.Moved()
end

mock.fire("ADDON_LOADED", "Blizzard_AuctionHouseUI")
scan()
closeHouse()
prof:Show()
mock.fire("ADDON_LOADED", "Blizzard_Professions")
mock.fire("TRADE_SKILL_SHOW")
prof:Hide()
mock.fire("TRADE_SKILL_CLOSE")

-- ------------------------------------------------- the step, and the gold

do
	ns.Session.startMoney = mock.player.money
	openHouse()
	local need, max, n, sets = asks()
	check(need[MAGE] and need[MAGE] == need[SILVER] and n == 2 and not sets.pathNote:find("Your gold", 1, true), "rich: the step's two herbs, as many of one as of the other: " .. tostring(need[MAGE]) .. " " .. tostring(need[SILVER]))
	local crafts = need[MAGE]
	check(crafts > 30 and not need[VIAL], "for the crafts at 19 in 20, the vials left to a merchant: " .. tostring(crafts))
	-- 23 silver: what it pays, of both.
	closeHouse()
	mock.player.money = 2300
	ns.Session.startMoney = 2300
	openHouse()
	need, max, n, sets = asks()
	check(need[MAGE] and need[MAGE] == need[SILVER] and need[MAGE] < crafts and need[MAGE] >= 20, "23 silver: fewer crafts, both herbs for each of them: " .. tostring(need[MAGE]) .. " " .. tostring(need[SILVER]))
	check(need[MAGE] * max[MAGE] + need[SILVER] * max[SILVER] <= 2300, "within the gold, at the most each may cost: " .. need[MAGE] * max[MAGE] + need[SILVER] * max[SILVER])
	check(has(sets.pathNote, "Your gold pays the materials of " .. need[MAGE] .. " of the " .. crafts .. " crafts"), "and it says so: " .. tostring(sets.pathNote))
	-- Bought those: nothing more is asked for the same gold spent.
	hold({ [MAGE] = need[MAGE], [SILVER] = need[SILVER] })
	mock.player.money = 0
	need, _, n = asks()
	check(n == 0, "no gold left: nothing asked: " .. n)
	mock.player.money = 10000000
	ns.Session.startMoney = mock.player.money
	need = asks()
	check(need[MAGE] and need[MAGE] == crafts - held[MAGE], "gold again: the rest only: " .. tostring(need[MAGE]))
	closeHouse()
end

-- --------------------------------- what was gathered, and what is held

do
	hold({})
	openHouse()
	local need = asks()
	local crafts = need[MAGE]
	closeHouse()
	-- Between two visits: all the Silverleaf and some Mageroyal picked.
	hold({ [SILVER] = crafts, [MAGE] = 10 })
	mock.now = mock.now + 600
	openHouse()
	need = asks()
	check(not need[SILVER] and need[MAGE] == crafts - 10, "gathered since: off the list: " .. tostring(need[SILVER]) .. " " .. tostring(need[MAGE]))
	hold({ [SILVER] = crafts - 9, [MAGE] = crafts - 9 })
	need = asks()
	check(need[MAGE] == 9 and need[SILVER] == 9, "held for all but the margin: the margin of both: " .. tostring(need[MAGE]) .. " " .. tostring(need[SILVER]))
	hold({ [SILVER] = crafts, [MAGE] = crafts })
	local _, _, n = asks()
	check(n == 0, "held for the margin too: nothing at auction: " .. n)
	closeHouse()
end

-- ---------------------------------------------------- the most to pay

do
	hold({})
	openHouse()
	local need, before = asks()
	closeHouse()
	factor = { [MAGE] = 1.5, [SILVER] = 1.5 }
	stock()
	scan()
	local again, after = asks()
	check(again[MAGE] and after[MAGE] > before[MAGE] and after[SILVER] > before[SILVER], string.format("the herbs cost half more: the most to pay follows the new scan: %s to %s, %s to %s",
		tostring(before[MAGE]), tostring(after[MAGE]), tostring(before[SILVER]), tostring(after[SILVER])))
	closeHouse()
	factor = {}
	stock()
	scan()
	need, after = asks()
	check(need[MAGE] and after[MAGE] == before[MAGE], "and comes back down with it")
	closeHouse()
end

-- ----------------------------------------------- the merchant's materials

do
	local function merchantTask()
		for _, t in ipairs(ns.Session.Tasks()) do if t.key == "merchant" then return t end end
		return nil
	end
	hold({})
	check(merchantTask() == nil, "herbs still to buy: the vials wait")
	hold({ [MAGE] = 50, [SILVER] = 50 })
	mock.merchant = { { itemID = VIAL, name = "Empty Vial", price = 20, stackCount = 5, numAvailable = -1 } }
	mock.fire("MERCHANT_SHOW")
	-- (Nobody asked for them yet: a profession not followed buys nothing.)
	check(merchantTask() == nil and #E.VendorList() == 0, "no profession followed: no vials, neither in the guide nor at the merchant")
	check(ns.Follow.Path("alchemy"), "followed")
	local t = merchantTask()
	check(t and has(t.title, "Empty Vial") and t.costs == true, "only the vials are missing: a task says so: " .. tostring(t and t.title))
	local n = t and tonumber(t.title:match("(%d+)"))
	local line
	for _, l in ipairs(E.VendorList()) do if l.i == VIAL then line = l end end
	check(line and line.need == n, "and at the merchant the errand has as many: " .. tostring(line and line.need) .. " of " .. tostring(n))
	-- Sold five at a time: the whole line with one click, in bundles, four
	-- of them (the merchant's 20) a purchase; its price is a bundle's.
	mock.bought = {}
	local gold, log = mock.player.money, ns.Queue.Log().log
	local logged, bundles = #log, math.ceil(n / 5)
	check(E.BuyNext() == true, "the click buys")
	local units, odd = 0, false
	for _, b in ipairs(mock.bought) do units, odd = units + b[2], odd or b[2] % 5 ~= 0 or b[2] > 20 end
	check(units == bundles * 5 and not odd and #mock.bought == math.ceil(bundles / 4), "whole bundles, a stack a purchase: " .. units .. " in " .. #mock.bought)
	check(gold - mock.player.money == bundles * 20 and #log == logged + 1 and log[#log].n == units and log[#log].s == bundles * 20, "paid and logged at the bundle's price: " .. tostring(log[#log].s))
	-- The bags do not show them yet: a second click right after buys nothing.
	check(#E.VendorList() == 0 and E.BuyNext() == false and #mock.bought == math.ceil(bundles / 4), "on their way: not asked for twice")
	-- Ten came, the rest did not: the log keeps what came, the line comes back.
	-- (The gold says it too: only two bundles were paid.)
	hold({ [MAGE] = 50, [SILVER] = 50, [VIAL] = 10 })
	mock.player.money = gold - 40
	mock.now = mock.now + E.ARRIVES + 1
	E.Settle()
	local rest = E.VendorList()[1]
	check(#log == logged + 1 and log[#log].n == 10 and log[#log].s == 40, "what did not come is not a cost: " .. tostring(log[#log].n))
	check(rest and rest.i == VIAL and rest.need == n - 10, "and is asked for again: " .. tostring(rest and rest.need))
	-- All paid, and the bags do not show them (used at once, a slow
	-- connection): bought.
	E.BuyNext()
	mock.now = mock.now + E.ARRIVES + 1
	E.Settle()
	check(#log == logged + 2, "paid in full: bought, whatever the bags say")
	table.remove(log)
	-- None came: no purchase at all.
	local before = mock.player.money
	E.BuyNext()
	mock.player.money = before
	mock.now = mock.now + E.ARRIVES + 1
	E.Settle()
	check(#ns.Queue.Log().log == logged + 1, "nothing came: nothing logged")
	-- Four bags' slots, or the merchant's last ones: no more than they allow.
	local slots = C_Container.GetContainerNumFreeSlots
	C_Container.GetContainerNumFreeSlots = function(bag) return bag == 0 and 1 or 0 end
	hold({ [MAGE] = 50, [SILVER] = 50 })
	mock.bought = {}
	E.BuyNext()
	check(#mock.bought == 1 and mock.bought[1][2] == math.min(20, bundles * 5), "one free slot: one stack")
	C_Container.GetContainerNumFreeSlots = slots
	mock.now = mock.now + E.ARRIVES + 1
	E.Settle()
	mock.merchant[1].numAvailable = 2
	mock.bought = {}
	E.BuyNext()
	check(#mock.bought == 1 and mock.bought[1][2] == 10, "two left at the merchant: two bundles")
	mock.now = mock.now + E.ARRIVES + 1
	E.Settle()
	-- Clicks faster than the goods: each adds to those on their way, and no
	-- more is bought than the line takes.
	mock.merchant[1].numAvailable = -1
	C_Container.GetContainerNumFreeSlots = function(bag) return bag == 0 and 1 or 0 end
	hold({ [MAGE] = 50, [SILVER] = 50 })
	mock.bought = {}
	logged = #ns.Queue.Log().log
	gold = mock.player.money
	local clicks = 0
	while E.BuyNext() and clicks < 20 do clicks = clicks + 1 end
	units = 0
	for _, b in ipairs(mock.bought) do units = units + b[2] end
	check(clicks == math.ceil(n / 20) and units == bundles * 5, "one stack a click, the bags still behind: " .. units .. " of " .. n .. " in " .. clicks)
	-- Of them only 25 came: the log's lines say so, the last ones first.
	hold({ [MAGE] = 50, [SILVER] = 50, [VIAL] = 25 })
	mock.player.money = gold - 100
	mock.now = mock.now + E.ARRIVES + 1
	E.Settle()
	local came, paid = 0, 0
	for k = logged + 1, #ns.Queue.Log().log do came, paid = came + ns.Queue.Log().log[k].n, paid + ns.Queue.Log().log[k].s end
	check(came == 25 and paid == 100, "what did not come is no cost: " .. came .. " for " .. paid)
	C_Container.GetContainerNumFreeSlots = slots
	hold({ [MAGE] = 50, [SILVER] = 50, [VIAL] = 60 })
	check(merchantTask() == nil and #E.VendorList() == 0, "bought: neither the task nor the errand")
	mock.fire("MERCHANT_CLOSED")
	mock.merchant = {}
	ns.Follow.Stop()
end

-- ---------------------------------------------------- the lines the gold pays

do
	local function lines(recipe)
		local l = { crafts = 40 }
		if recipe then l[#l + 1] = { i = MAJOR_RECIPE, name = "Recipe: X", n = 1, max = recipe, price = recipe, recipe = true } end
		l[#l + 1] = { i = MAGE, name = "Mageroyal", n = 40, max = 45, price = 40, per = 1, held = 0 }
		l[#l + 1] = { i = SILVER, name = "Silverleaf", n = 80, max = 18, price = 15, per = 2, held = 0 }
		return l
	end
	local out = L.WithinGold(lines(), 100000)
	check(#out == 2 and out[1].n == 40 and out[2].n == 80, "gold for all: all")
	local note
	out, note = L.WithinGold(lines(), 810)
	check(#out == 2 and out[1].n == 10 and out[2].n == 20 and note, "ten crafts' worth: ten of one and twenty of the other: " .. tostring(out[1] and out[1].n) .. " " .. tostring(out[2] and out[2].n))
	out, note = L.WithinGold(lines(5000), 4000)
	check(#out == 0 and has(note, "The recipe first"), "the recipe is not paid for: nothing without it, and why: " .. tostring(note))
	out = L.WithinGold(lines(5000), 5810)
	check(#out == 3 and out[1].recipe and out[2].n == 10 and out[3].n == 20, "the recipe, then what is left pays ten crafts")
	out = L.WithinGold(lines(), 10)
	check(#out == 0, "not one craft paid: no line")
end

-- ------------------------------------------ somebody else's window; levels

do
	prof:Show()
	mock.fire("TRADE_SKILL_SHOW")
	open = { professionName = "Alchemy", skillLevel = 285, maxSkillLevel = 300 }
	local _, _, skill = L.Current("alchemy")
	check(skill == 285, "one's own window: its skill, of this moment: " .. tostring(skill))
	C_TradeSkillUI.IsTradeSkillLinked = function() return true end
	_, _, skill = L.Current("alchemy")
	check(skill == 62 and ns.OpenProfession() == nil and ns.CraftQueue.Skill() == nil and not ns.Home.Crafting("Alchemy"), "another player's, from a link: the character's own: " .. tostring(skill))
	check(ns.NativeCraft.Progress() == nil, "and no bar of the path on it")
	C_TradeSkillUI.IsTradeSkillLinked = nil
	open = { professionName = "Alchemy", skillLevel = 62, maxSkillLevel = 150 }
	prof:Hide()
	mock.fire("TRADE_SKILL_CLOSE")
end

do
	-- The world catalogue's ranks: First Aid's asks no level, Alchemy's 10.
	local W = { R = {}, K = { ["first-aid"] = { 50, 0, 500 }, alchemy = { 50, 10, 500 } }, F = {}, W = {}, S = {} }
	local loaded, ensure = ns.World.Loaded, ns.World.Ensure
	ns.World.Loaded, ns.World.Ensure = function() return true end, function() return W end
	local rank = { key = "journeyman", from = 50 }
	check(P.Env("first-aid").rankLevel(rank) == 0 and P.Env("alchemy").rankLevel(rank) == 10 and P.Env("cooking").rankLevel(rank) == nil, "the level a rank asks: the trainers' own")
	local function stops(slug, level)
		local input = { slug = slug, from = 60, cap = 75, level = level, recipes = {} }
		local ok, path = pcall(P.Plan, input, P.Env(slug))
		return ok and type(path) == "table" and path.stop or (ok and "" or tostring(path))
	end
	check(not has(stops("first-aid", 8), "stops at 75"), "First Aid at level 8 goes past 75: " .. tostring(stops("first-aid", 8)))
	check(has(stops("alchemy", 8), "stops at 75"), "Alchemy does not: " .. tostring(stops("alchemy", 8)))
	ns.World.Loaded, ns.World.Ensure = loaded, ensure
end

do
	-- Two professions with a recipe of one name: its item is Alchemy's.
	check(ns.RecipeItems.Profession(MAJOR_RECIPE) == "alchemy" and ns.RecipeItems.Profession(MAGE) == nil, "the profession a recipe item is for")
	MARKET[#MARKET + 1] = { MAJOR_RECIPE, 1, 50000, 1 }
	stock()
	scan()
	closeHouse()
	local r = { id = 1, name = "Major Healing Potion", y = 275, g = 295 }
	check(P.Env("alchemy").recipeItem(r) ~= nil and P.Env("alchemy").recipeItem(r).item == MAJOR_RECIPE, "on sale: Alchemy may buy it")
	check(P.Env("first-aid").recipeItem(r) == nil, "First Aid, with a recipe of the same name, may not")
end

-- ------------------------------------------- two professions, one visit

do
	second = { "First Aid", 40, 75 }
	ns.db.schematics[3275] = { prof = "First Aid", name = "Linen Bandage", out = BANDAGE, min = 1, max = 1, r = { { LINEN, 1 } } }
	ns.Char().recipes[3275] = true
	mock.fire("SKILL_LINES_CHANGED")
	mock.fire("PLAYER_ENTERING_WORLD")
	hold({ [VIAL] = 80 })
	openHouse()
	local need = asks()
	check(need[MAGE] and not need[LINEN], "Alchemy's step first")
	hold({ [VIAL] = 80, [MAGE] = need[MAGE], [SILVER] = need[SILVER] })
	mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 1)
	need = asks()
	check(need[LINEN] and not need[MAGE], "its last herb bought: First Aid's cloth, the window still open: " .. tostring(need[LINEN]))
	closeHouse()
	second = nil
end

check(#mock.violations == 0, "nothing bought by the addon itself")
io.write(string.format("path's shopping tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
