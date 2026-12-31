-- The promise of «Obiettivo da zero» / "Goal from nothing" (Goal.lua),
-- scenario by scenario, against the simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_goal_scenarios.lua
--
-- A character with 1 copper who sets «100 g in una settimana» either gets
-- there by following the steps, or is told early and honestly that it
-- takes longer. For characters at levels 1, 10, 20, 40 and 60, with no
-- profession, a gathering one, a crafting one, with 1 copper, 1 gold or
-- 20 gold, for every chip and every preset goal: each step is one the
-- character can take (a creature of its level, a node its skill gathers,
-- the gold for any purchase or deposit), the lever counts only what a new
-- gatherer could gather, a craft of what the bags hold is not counted
-- again every day for free, nor a craft at more than the share of its
-- sales a day, and the odds count only the minutes still to play today.
-- With GOAL_SCENARIOS_PRINT set, each scenario's odds, likely day and
-- first steps are printed.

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
local PRINT = os.getenv("GOAL_SCENARIOS_PRINT") ~= nil
local function say(...) if PRINT then io.write(string.format(...), "\n") end end

-- A world of its own (synthetic names and numbers): a creature for each
-- level, three herb nodes of three skills (Peacebloom 1, Kingsblood 125,
-- Dreamfoil 270), in two neighbouring zones.
AzerothCapitalWorldData = {
	format = 1, build = "1.60.1.71309", oldest = "1.60.1.70000", builds = 2, collected = "2026-12-10",
	credit = { it = "Dati di prova", en = "Test data" }, attribution = "Test data.",
	V = {}, T = {}, S = {},
	W = {
		c991001 = { "Scenario Boar", 1429, 400, 600, 1, 3, 40, 40, 0, 40, 40, 4000, 40, 0, 0 },
		c991010 = { "Scenario Gnoll", 1429, 450, 600, 9, 11, 40, 40, 0, 40, 40, 20000, 40, 0, 0 },
		c991020 = { "Scenario Bandit", 1436, 300, 300, 19, 21, 40, 40, 0, 40, 40, 60000, 40, 0, 0 },
		c991040 = { "Scenario Ogre", 1436, 550, 450, 39, 41, 40, 40, 0, 40, 40, 120000, 40, 0, 0 },
		c991060 = { "Scenario Giant", 1436, 600, 600, 58, 60, 40, 40, 0, 40, 40, 200000, 40, 0, 0 },
		o991101 = { "Peacebloom", 1429, 500, 500, 0, 0, 40, 0, 0, 40, 0, 0, 0, 0, 1 },
		o991102 = { "Kingsblood", 1436, 520, 520, 0, 0, 40, 0, 0, 40, 0, 0, 0, 0, 1 },
		o991103 = { "Dreamfoil", 1436, 540, 540, 0, 0, 40, 0, 0, 40, 0, 0, 0, 0, 1 },
	},
	F = {
		[1429] = { "c991001", 400, 600, "c991010", 450, 600, "o991101", 500, 500 },
		[1436] = { "c991020", 300, 300, "c991040", 550, 450, "c991060", 600, 600, "o991102", 520, 520, "o991103", 540, 540 },
	},
	D = {
		c991001 = {}, c991010 = {}, c991020 = {}, c991040 = {}, c991060 = {},
		o991101 = { 2447, 40, 80 }, o991102 = { 765, 40, 60 }, o991103 = { 12360, 40, 40 },
	},
	Z = { [1429] = { 1436 }, [1436] = { 1429 } },
}
local NAMES = { [1429] = "Elwynn Forest", [1436] = "Westfall" }
C_Map.GetMapInfo = function(id) return { mapID = id, name = NAMES[id] or "?", parentMapID = 0 } end

-- The professions the character has: { { name, rank }, … } (the game's
-- names, in Italian as the mock's client speaks).
local profs = {}
function GetProfessions()
	return profs[1] and 1 or nil, profs[2] and 2 or nil, nil, nil, nil
end
function GetProfessionInfo(i)
	local p = profs[i]
	if p then return p[1], i, p[2], 300 end
end
local counts = {}
C_Item.GetItemCount = function(id) return counts[id] or 0 end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
mock.fire("PLAYER_ENTERING_WORLD", true, false)
local db = AzerothCapitalDB
db.settings.autoScan = false
AzerothCapitalAppData = nil
local G, W = ns.Goal, ns.World
ns.SetLanguage("en")
check(G and W and #ns.MissingFiles() == 0, "the files load")
check(W.Ensure() ~= nil, "the scenario's world loads")

local GOLD = 10000
local guid = UnitGUID("player")
local c = db.characters[guid]
mock.position = { map = 1429, x = 0.4125, y = 0.655, name = "Elwynn Forest" }
-- This house's prices: the herbs, the bar, the potion and its vial.
db.scan = { at = mock.now - 300, market = ns.Scan.Market(), listings = 40, items = {
	[2447] = { 900, 400, 20, 950 }, [765] = { 4000, 200, 10, 4100 }, [12360] = { 90000, 30, 5, 95000 },
	[118] = { 12000, 200, 30, 12500 },
} }
-- The bags: nothing but what a scenario puts there.
local function bags(list)
	for k in pairs(mock.containers) do mock.containers[k] = nil end
	mock.containers[0] = list or {}
end
local LEVEL_SPOT = { [1] = "c991001", [10] = "c991010", [20] = "c991020", [40] = "c991040", [60] = "c991060" }
local NODE_SKILL = { o991101 = 1, o991102 = 125, o991103 = 270 }
-- Where each source is, and each zone's lowest creature.
local ZONE_OF = { c991001 = 1429, c991010 = 1429, o991101 = 1429, c991020 = 1436, c991040 = 1436, c991060 = 1436, o991102 = 1436, o991103 = 1436 }
local ZONE_FLOOR = { [1429] = 1, [1436] = 19 }
local CREATURE = { c991001 = { 1, 3 }, c991010 = { 9, 11 }, c991020 = { 19, 21 }, c991040 = { 39, 41 }, c991060 = { 58, 60 } }

-- The character of a scenario: its level, gold, professions, the minutes
-- played today, its own pace on the spot of its level (a kill every 50
-- seconds over 23 minutes, each with the coins the catalogue expects),
-- and an alt's gathering on Peacebloom (the account's gathering pace).
local function character(o)
	mock.player.level = o.level
	mock.player.money = o.money
	profs = o.profs or {}
	bags(o.bags)
	counts = o.counts or {}
	c.goal, c.goalOff, c.play, c.playToday = nil, nil, nil, nil
	local day = math.floor(mock.now / 86400)
	if o.played then c.play = { [day] = string.format("%d:0:0:0:0:0:0:0:0", o.played * 60) } end
	local spot = LEVEL_SPOT[o.level]
	if o.measured ~= false and spot then
		local coins = 28 * AzerothCapitalWorldData.W[spot][12] / AzerothCapitalWorldData.W[spot][13]
		c.farm = { s = { { m = ZONE_OF[spot], at = mock.now - 4000, e = mock.now - 2600, s = 1380, c = coins, k = 28, src = { [spot] = "28;" .. coins .. ";" } } },
			t = { [spot] = "28;1380;1;" .. coins .. ";" .. mock.now .. ";" } }
	else
		c.farm = nil
	end
	db.characters["Player-1403-0ALT0001"] = o.altGathers ~= false and { farm = { s = { { m = 1429, at = mock.now - 9000, e = mock.now - 7000, s = 1800, c = 0, k = 0, src = { o991101 = "30;0;" } } } } } or nil
	G.Forget()
	ns.Touch()
end

local function goal(target, days, chip)
	c.goal = nil
	check(G.Set(target, days, chip), "the goal set: " .. target .. " " .. days .. " " .. chip)
	G.Forget()
	ns.Touch()
	return G.Get()
end

local function byKey(acts)
	local out = {}
	for _, a in ipairs(acts) do out[a.key] = a end
	return out
end
-- The farm list's rows, by the activity's key.
local function spots()
	local out = {}
	for _, x in ipairs(W.FarmSpots(mock.player.level) or {}) do out["farm:" .. x.key] = x end
	return out
end

-- ------------------------------------------- the minutes left today
-- The odds and the mean path count today only the minutes still to play:
-- a day played to its end adds nothing more today.
do
	character({ level = 20, money = 1 })
	goal(100 * GOLD, 7, "usual")
	local fresh = G.Plan()
	local freshOdds = G.Odds(true)
	character({ level = 20, money = 1, played = 45 })
	goal(100 * GOLD, 7, "usual")
	local done = G.Plan()
	local doneOdds = G.Odds(true)
	check(fresh.mean_day and done.mean_day and done.mean_day == fresh.mean_day + 1,
		"today's 45 minutes played: the mean path arrives a day later (" .. tostring(fresh.mean_day) .. " then " .. tostring(done.mean_day) .. ")")
	check(doneOdds.p <= freshOdds.p and (doneOdds.likely_day or 999) >= (freshOdds.likely_day or 999),
		"and the odds are no better than with the day still to play: " .. freshOdds.p .. " then " .. doneOdds.p)
	-- Half the day played: between the two.
	character({ level = 20, money = 1, played = 20 })
	goal(100 * GOLD, 7, "usual")
	local half = G.Ladder(G.State())
	check(half.projection[2] < fresh.projection[2] and half.projection[2] > done.projection[2] - 1,
		"20 of 45 minutes played: the rest of today counts, no more")
	-- The one-offs (the bags sold) still come in on the next day played.
	-- (Sixty auctions of the herb: a day takes the whole stack.)
	db.scan.items[2447][3] = 60
	ns.Touch()
	character({ level = 20, money = 1 * GOLD, played = 45 })
	goal(100 * GOLD, 7, "usual")
	local without = G.Plan()
	character({ level = 20, money = 1 * GOLD, played = 45, bags = { { itemID = 2447, stackCount = 20 } } })
	goal(100 * GOLD, 7, "usual")
	local input = G.State()
	local sell
	for i, a in ipairs(input.activities) do if a.key == "sell" then sell = i end end
	local l = G.Ladder(input)
	check(sell and l.projection[1] == without.projection[1] and l.projection[3] > without.projection[3], "the bags' sale, past today's time: made tomorrow, its gold the day after")
	db.scan.items[2447][3] = 20
	ns.Touch()
end

-- Goods on sale still count: gold spent on them is not gold lost.
do
	character({ level = 20, money = 60 * GOLD })
	goal(100 * GOLD, 7, "usual")
	local before = G.Simulate(G.State()).p
	local getPrice = ns.GetPrice
	character({ level = 20, money = 10 * GOLD })
	goal(100 * GOLD, 7, "usual")
	local poorer = G.Simulate(G.State()).p
	ns.GetPrice = function(id) if id == 2447 then return 5000, 5000, 5 end return getPrice(id) end
	ns.Char().posts = { table.concat({ 1, 2447, 100, 5500, ns.Now(), 24, 0, "", "", "", "f" }, ":") }
	local input = G.State()
	local onSale = G.Simulate(input).p
	ns.GetPrice = getPrice
	ns.Char().posts = nil
	check(input.onSale == 522500 and onSale > poorer and onSale >= before - 0.15, string.format("50 gold spent on goods now on sale: %.2f before, %.2f with them forgotten, %.2f", before, poorer, onSale))
end

-- ------------------------------------------- the nodes a skill gathers
-- A herbalist is sent only to nodes its skill gathers; the lever «taking
-- up herbalism» counts only what a new herbalist gathers.
do
	character({ level = 20, money = 1, profs = { { "Erbalismo", 60 } } })
	goal(100 * GOLD, 7, "usual")
	local a = spots()
	check(a["farm:o991101"] ~= nil, "herbalism 60: Peacebloom (1)")
	check(a["farm:o991102"] == nil and a["farm:o991103"] == nil, "herbalism 60: not Kingsblood (125) nor Dreamfoil (270)")
	for _, s in ipairs(G.Next(6)) do
		for _, k in ipairs(s.keys) do
			local node = k:match("^farm:(o%d+)$")
			check(not node or NODE_SKILL[node] <= 60, "a step the skill can take: " .. s.text)
		end
	end
	character({ level = 40, money = 1, profs = { { "Erbalismo", 280 } } })
	goal(100 * GOLD, 7, "usual")
	a = spots()
	check(a["farm:o991103"] ~= nil and a["farm:o991103"].needs == nil, "herbalism 280: Dreamfoil too")
	check(byKey(G.Activities())["farm:o991103"] == nil, "a node never gathered is no part of the goal's plan")
	-- No herbalism: the lever counts Peacebloom only.
	character({ level = 40, money = 1 })
	goal(100 * GOLD, 7, "usual")
	a = byKey(G.Activities())
	check(a["farm:o991101"] and a["farm:o991101"].needs == "herbalism", "no herbalism: Peacebloom for the lever")
	check(a["farm:o991102"] == nil and a["farm:o991103"] == nil, "and nothing a new herbalist cannot gather")
	-- The node's skill, by its name (world.rs `node_skill`).
	check(W.NodeSkill("Peacebloom") == 1 and W.NodeSkill("kingsblood") == 125 and W.NodeSkill("Mithril Deposit") == 175 and W.NodeSkill("Heavy Thorium Vein") == nil,
		"the skill a node needs, by its name")
end

-- ------------------------------------------- a zone within reach
-- Never a creature or a node in a zone well above the character: a zone
-- whose lowest level is more than W.ABOVE over the character's, the
-- game's levels of the zone (C_Map.GetMapLevels) where it gives them,
-- else the lowest of its creatures in the catalogue.
do
	-- Without the game's levels: Westfall's creatures start at 19.
	character({ level = 1, money = 1, profs = { { "Erbalismo", 150 } } })
	goal(100 * GOLD, 7, "usual")
	local a = spots()
	check(a["farm:o991102"] == nil, "a level-1 herbalist is not sent to Westfall's Kingsblood (its creatures from level 19)")
	check(a["farm:o991101"] ~= nil, "Elwynn's Peacebloom (its creatures from level 1) stays")
	character({ level = 17, money = 1, profs = { { "Erbalismo", 150 } } })
	goal(100 * GOLD, 7, "usual")
	check(spots()["farm:o991102"] ~= nil, "level 17: Westfall is within reach (19 is two levels over)")
	-- The game's levels of the zone, where it gives them.
	local levels = C_Map.GetMapLevels
	C_Map.GetMapLevels = function(map) if map == 1436 then return 10, 20, 0, 0 end end
	character({ level = 7, money = 1, profs = { { "Erbalismo", 150 } } })
	goal(100 * GOLD, 7, "usual")
	check(spots()["farm:o991102"] == nil, "level 7, Westfall for levels 10 to 20: not sent there")
	character({ level = 8, money = 1, profs = { { "Erbalismo", 150 } } })
	goal(100 * GOLD, 7, "usual")
	check(spots()["farm:o991102"] ~= nil, "level 8: within reach of a zone from level 10")
	C_Map.GetMapLevels = function() return nil end
	character({ level = 1, money = 1, profs = { { "Erbalismo", 150 } } })
	goal(100 * GOLD, 7, "usual")
	check(spots()["farm:o991102"] == nil, "the game says nothing of the zone: its creatures bound it")
	C_Map.GetMapLevels = levels
	check(W.ZoneFloor(nil, { 19, 39, 58 }) == 19 and W.ZoneFloor({ 10, 20 }, { 19 }) == 10 and W.ZoneFloor({ 0, 0 }, { 19 }) == 19 and W.ZoneFloor(nil, {}) == nil,
		"a zone's lowest level: the game's, else its creatures'")
	check(W.InReach(17, 19) and not W.InReach(16, 19) and W.InReach(1, nil), "within reach: at most two levels under it")
end

-- ------------------------------------------- the deposit of a post
-- With 1 copper the bags' goods cannot be posted (the deposit): the first
-- step is one the character can take.
do
	character({ level = 20, money = 1, bags = { { itemID = 12360, stackCount = 2 } } })
	goal(100 * GOLD, 7, "usual")
	local a = byKey(G.Activities())
	check(a.sell and a.sell.unit > 0, "posting the bags' goods needs their deposit")
	local steps = G.Next(3)
	check(steps[1] and steps[1].place ~= "auction", "1 copper: the first step is no post (" .. tostring(steps[1] and steps[1].text) .. ")")
	-- What the guard cannot time (no sales a day known) is posted for the
	-- longest, the largest deposit: 2 Arcanite Bars at 20s each, 24 s.
	character({ level = 20, money = 1000, bags = { { itemID = 12360, stackCount = 2 } } })
	goal(100 * GOLD, 7, "usual")
	a = byKey(G.Activities())
	check(a.sell and a.sell.unit == math.floor(2000 * 2 * ns.Guard.DepositRates(false)[3]), "the deposit of the length the guard advises (the longest when it cannot say): " .. tostring(a.sell and a.sell.unit))
	steps = G.Next(3)
	check(not (steps[1] and steps[1].place == "auction"), "10 silver pays no 24 s deposit: no post first (" .. tostring(steps[1] and steps[1].text) .. ")")
	-- With the gold for it, the post comes first.
	character({ level = 20, money = 1 * GOLD, bags = { { itemID = 12360, stackCount = 2 } } })
	goal(100 * GOLD, 7, "usual")
	steps = G.Next(3)
	check(steps[1] and steps[1].place == "auction" and steps[1].capital <= G.Spendable(1 * GOLD, G.Get().reserve), "1 gold: the post, its deposit within the gold")
end

-- ------------------------------------------- crafts of what the bags hold
-- A craft of reagents already in the bags is done once: tomorrow's needs
-- buying; its products sell at the auction house the next day.
do
	character({ level = 20, money = 1, profs = { { "Alchimia", 60 } }, bags = { { itemID = 2447, stackCount = 40 }, { itemID = 765, stackCount = 7 }, { itemID = 3371, stackCount = 65 } },
		counts = { [2447] = 40, [765] = 7, [3371] = 65 } })
	c.recipes = { [2330] = true }
	mock.fire("TRADE_SKILL_SHOW")
	mock.fire("TRADE_SKILL_CLOSE")
	ns.Touch()
	goal(100 * GOLD, 7, "usual")
	local craft
	for _, a in ipairs(G.Activities()) do if a.kind == "craft" then craft = a end end
	check(craft ~= nil, "a recipe that pays, its reagents in the bags")
	if craft then
		check(craft.rep == "once", "its reagents held: once, not every day for free (" .. tostring(craft.rep) .. ")")
		check(craft.cashDays >= 1, "its gold when the products sell, the next day")
		check(#G.PlanDay({ craft }, 1, 0.25, 45, true, nil, 7) == 1 and #G.PlanDay({ craft }, 1, 0.25, 45, false, nil, 6) == 0,
			"made today; with 1 copper, none on the days after: nothing to make it from")
	end
	c.recipes = nil
	db.schematics = {}
end

-- ------------------------------------------- a craft's daily batch
-- Without the app, a recipe whose reagents are to buy is made every day:
-- at most the share of its product's sales a day (History.lua H.DEAL's
-- share, the one the resales and the farm spots' loot take), not the
-- whole day's sales every day.
do
	character({ level = 20, money = 20 * GOLD, profs = { { "Alchimia", 60 } }, bags = { { itemID = 3371, stackCount = 65 } }, counts = { [3371] = 65 } })
	c.recipes = { [2330] = true }
	mock.fire("TRADE_SKILL_SHOW")
	mock.fire("TRADE_SKILL_CLOSE")
	local Sold = ns.History.Sold
	ns.History.Sold = function(id, ...) if id == 118 then return 8 end return Sold(id, ...) end
	ns.Touch()
	goal(100 * GOLD, 30, "usual")
	local craft
	for _, a in ipairs(G.Activities()) do if a.kind == "craft" then craft = a end end
	local v = ns.CraftQueue.Value(2330)
	check(craft and craft.rep == "daily" and v and v.profit and v.profit > 0, "a recipe that pays, its reagents to buy: every day")
	if craft and v and v.profit then
		local most = math.max(1, math.floor(8 * ns.History.DEAL.share))
		local day = craft.perHour * craft.cap / 60
		check(day <= most * v.profit + 1, string.format("8 potions sell a day: %d made a day at most, %s counted (%s each)", most, ns.Coins(day), ns.Coins(v.profit)))
		check(craft.capHour * craft.cap / 60 <= most * math.max(v.cost, 1) + 1, "and only their reagents bought")
		check(craft.what == string.format("Craft %d Minor Healing Potion", most), "the step says as many: " .. tostring(craft.what))
	end
	ns.History.Sold = Sold
	c.recipes = nil
	db.schematics = {}
end

-- ------------------------------------------- the longer deadline
-- A goal not likely by its deadline (the chance by it under 8 in 10: the
-- card's «likely by» day later) offers the next longer preset that makes
-- it likely, with its odds as the goal shows them once switched to (the
-- same draws), and a chip that switches in one click, the amount and the
-- time chip kept; when no deadline does, the largest smaller amount
-- likely within a month; when it is likely already, nothing.
do
	character({ level = 20, money = 1 })
	goal(100 * GOLD, 7, "usual")
	local base = G.Odds(true)
	check(base.measurable and base.p < G.LIKELY, "100g in a week at level 20: not likely (" .. base.p .. ")")
	local card = G.Card("en")
	check(card.alt and card.alt.target == 100 * GOLD and (card.alt.days == 14 or card.alt.days == 30) and card.alt.odds.p >= G.LIKELY,
		"the card offers a longer deadline that makes it likely: " .. tostring(card.longer))
	check(card.longer and card.longer:find("^With more time: 100g by ") and card.longer:find(" · likely by ", 1, true), "in one line: " .. tostring(card.longer))
	check(card.switch == (card.alt and card.alt.days == 14 and "Switch to 2 weeks" or "Switch to 1 month"), "its chip: " .. tostring(card.switch))
	local en = table.concat(G.Lines("en"), "\n")
	check(en:find("With more time: 100g by ", 1, true) ~= nil, "/ac goal says it too: " .. en)
	-- One click: the deadline switched, the amount and the time chip kept,
	-- and the odds then shown are the ones offered.
	local alt = card.alt
	check(ns.Terminal.PickGoal("longer", nil), "the chip switches the goal")
	local g = G.Get()
	check(g.target == 100 * GOLD and g.days == alt.days and g.chip == "usual" and g.daysLeft == alt.days, "to " .. g.days .. " days, the same 100g and the usual time")
	local now = G.Odds(true)
	check(now.p == alt.odds.p and now.likely_day == alt.odds.likely_day, "the odds offered are the odds shown after: " .. now.p .. " and " .. alt.odds.p)
	check(G.Card("en").longer == nil, "likely now: nothing more offered")
	-- No deadline makes it likely: the largest smaller amount within a month.
	character({ level = 10, money = 1 })
	goal(250 * GOLD, 7, "short")
	card = G.Card("en")
	check(card.alt and card.alt.days == 30 and card.alt.target < 250 * GOLD and card.alt.odds.p >= G.LIKELY and card.longer:find("^A smaller goal: ") ~= nil,
		"250g at level 10 with little time: a smaller goal within a month: " .. tostring(card.longer))
	if card.alt then
		check(card.switch == string.format("Switch to %s in 1 month", ns.Coins(card.alt.target)), "its chip: " .. tostring(card.switch))
		local target = card.alt.target
		check(G.Switch() and G.Get().target == target and G.Get().days == 30 and G.Get().chip == "short", "switched: the smaller amount in a month, the time chip kept")
	end
	-- Likely already: nothing offered.
	character({ level = 60, money = 1 })
	goal(100 * GOLD, 7, "usual")
	check(G.Odds(true).p >= G.LIKELY and G.Card("en").longer == nil and not G.Switch(), "likely by the deadline: nothing offered")
	-- In combat the card works nothing out.
	character({ level = 20, money = 1 })
	goal(100 * GOLD, 14, "short")
	local sims = 0
	local simulate = G.Simulate
	G.Simulate = function(input) sims = sims + 1 return simulate(input) end
	local fighting = InCombatLockdown
	InCombatLockdown = function() return true end
	G.Card("en")
	G.Lines("en")
	InCombatLockdown = fighting
	G.Simulate = simulate
	check(sims == 0, "in combat: no simulation for the card nor /ac goal (" .. sims .. ")")
end

-- ------------------------------------------- the sweep
-- Every scenario: the steps are ones the character can take, and the odds
-- and the likely day are said.
local CHIPS = { "short", "usual", "long" }
local GOALS = { { 50, 7 }, { 100, 7 }, { 250, 7 }, { 50, 14 }, { 100, 14 }, { 250, 14 }, { 50, 30 }, { 100, 30 }, { 250, 30 } }
local PROFS = {
	none = {},
	gathering = { { "Erbalismo", 1 } },
	gathering150 = { { "Erbalismo", 150 } },
	crafting = { { "Alchimia", 50 } },
}
local scenarios, bad = 0, 0
for _, level in ipairs({ 1, 10, 20, 40, 60 }) do
	for _, pname in ipairs({ "none", "gathering", "gathering150", "crafting" }) do
		for _, money in ipairs({ 1, 1 * GOLD, 20 * GOLD }) do
			for _, measured in ipairs({ true, false }) do
				for _, chip in ipairs(CHIPS) do
					for _, gl in ipairs(GOALS) do
						-- (Every chip for one goal, every goal for the usual chip.)
						if gl[1] == 100 and gl[2] == 7 or chip == "usual" then
							character({ level = level, money = money, profs = PROFS[pname], measured = measured, bags = { { itemID = 765, stackCount = 4 } } })
							goal(gl[1] * GOLD, gl[2], chip)
							scenarios = scenarios + 1
							local acts = G.Activities()
							local keyed = byKey(acts)
							local o = G.Odds(true)
							local steps = G.Next(3)
							local spend = G.Spendable(money, G.Get().reserve)
							local problems = {}
							for i, s in ipairs(steps) do
								if s.capital > spend + 1e-6 and i == 1 then problems[#problems + 1] = "spends " .. s.capital .. " of " .. spend end
								for _, k in ipairs(s.keys) do
									local a = keyed[k]
									local src = k:match("^farm:(.+)$")
									if a and a.needs then problems[#problems + 1] = "a profession it lacks: " .. k end
									if src and CREATURE[src] then
										local lo, hi = CREATURE[src][1], CREATURE[src][2]
										if hi < level - W.BELOW or hi > level + W.ABOVE then problems[#problems + 1] = "a creature not of its level: " .. k end
									elseif src and NODE_SKILL[src] then
										local rank = PROFS[pname][1] and PROFS[pname][1][1] == "Erbalismo" and PROFS[pname][1][2] or -1
										if NODE_SKILL[src] > rank then problems[#problems + 1] = "a node its skill cannot gather: " .. k end
									end
									if src and ZONE_OF[src] and ZONE_FLOOR[ZONE_OF[src]] > level + 2 then problems[#problems + 1] = "a zone well above its level: " .. k end
								end
							end
							-- The first step brings gold within the chip's block,
							-- or measures (and then the odds wait for it).
							local first = steps[1]
							if first and not first.measure and first.place ~= "farm" and first.place ~= "merchant" and not (first.gold and first.gold > 0) and first.capital <= 0 then
								problems[#problems + 1] = "a first step that brings nothing: " .. first.text
							end
							if o.measurable and steps[1] and steps[1].measure then problems[#problems + 1] = "odds before a pace is measured" end
							if not o.measurable and not (steps[1] and steps[1].measure) and #acts > 0 then
								local any = false
								for _, a in ipairs(acts) do if a.perHour and a.perHour > 0 and not a.needs then any = true end end
								if any then problems[#problems + 1] = "no odds, nothing to measure" end
							end
							if #problems > 0 then
								bad = bad + 1
								check(false, string.format("level %d %s %s %s, %dg in %d days, %s: %s", level, pname, ns.Coins(money), measured and "measured" or "unmeasured", gl[1], gl[2], chip, table.concat(problems, "; ")))
							end
							local card = PRINT and G.Card("en") or {}
							say("L%-2d %-12s %-8s %-10s %3dg/%2dd %-5s | %-60s | %s", level, pname, ns.Coins(money), measured and "measured" or "unmeasured", gl[1], gl[2], chip,
								tostring(card.title):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""), first and first.text or "-")
						end
					end
				end
			end
		end
	end
end
check(scenarios >= 400 and bad == 0, string.format("%d scenarios, %d with a step the character cannot take", scenarios, bad))

io.write(string.format("goal scenario tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
