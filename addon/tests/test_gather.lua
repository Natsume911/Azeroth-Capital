-- Tests of the gathering routes (Gather.lua): herbalism, mining and
-- skinning by zone from the world catalogue, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_gather.lua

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
ns.SetLanguage("en")
mock.itemInfo[2770] = { "Copper Ore", 1, 10, 0, 20, 5, 7, 7, 0 }
mock.cachedItems[2770] = true
local R, W, T = ns.Gather, ns.World, ns.Terminal

-- ------------------------------------------------------------ the rules
check(R.SkinSkill(5) == 1 and R.SkinSkill(10) == 1 and R.SkinSkill(15) == 50 and R.SkinSkill(20) == 100 and R.SkinSkill(40) == 200 and R.SkinSkill(60) == 300,
	"the skill a creature's level asks")
check(R.Gain(65, 64) == 0 and R.Gain(65, 65) == 1 and R.Gain(65, 90) == 1 and R.Gain(65, 165) == 0 and R.Gain(65, 120) > 0 and R.Gain(65, 120) < 1, "points: sure up to 25 over, none from 100 over")
for name in pairs(W.NODE_SKILL) do check(tonumber(R.ITEM[name]) ~= nil, "what a node gives: " .. name) end
for name in pairs(R.ITEM) do check(W.NODE_SKILL[name] ~= nil, "a node of the table is one the catalogue counts: " .. name) end

-- -------------------------------------------------------- a small world
-- 1429: an Alliance land (levels 1-10) with copper; 1411 the Horde's, with
-- more copper; 1436 next to it (10-20) with tin; 1424 (20-30), next to
-- 1436, iron; 1434 (30-45), next to 1424, mithril; 1428 (50-58) thorium.
local MAPS = { [1429] = { "Demo Forest", 1, 10 }, [1411] = { "Demo Desert", 1, 10 }, [1436] = { "Demo Fields", 10, 20 }, [1424] = { "Demo Hills", 20, 30 }, [1434] = { "Demo Jungle", 30, 45 },
	[1428] = { "Demo Steppes", 50, 58 } }
C_Map.GetMapInfo = function(m) return MAPS[m] and { mapID = m, name = MAPS[m][1], mapType = 3, parentMapID = 0 } or nil end
C_Map.GetMapLevels = function(m) if MAPS[m] then return MAPS[m][2], MAPS[m][3], 0, 0 end return 0, 0, 0, 0 end
C_Map.GetBestMapForUnit = function() return 1429 end
dofile("world_fixture.lua")
local D = AzerothCapitalWorldData
D.N = {
	["Copper Vein"] = { 1411, 100, 100, 900, 1429, 385, 520, 400, 1436, 300, 300, 40 },
	["Tin Vein"] = { 1436, 410, 420, 300, 1424, 500, 500, 100 },
	["Iron Deposit"] = { 1424, 610, 620, 300, 1434, 200, 200, 100 },
	["Mithril Deposit"] = { 1434, 710, 720, 500 },
	["Small Thorium Vein"] = { 1428, 810, 820, 500 },
	["Silverleaf"] = { 1429, 200, 210, 50 },
	["Mageroyal"] = { 1436, 250, 260, 200 },
	["Briarthorn"] = { 1436, 270, 280, 900 },
	["Nameless Vein"] = { 1429, 1, 1, 5000 },
}
D.K = { mining = { 50, 0, 500, 125, 0, 5000, 200, 0, 50000 } }
D.Z = { [1429] = { 1436 }, [1436] = { 1429, 1424 }, [1424] = { 1436, 1434 }, [1434] = { 1424, 1428 }, [1411] = { 1428 }, [1428] = { 1434 } }
D.V[990610] = { "Demo A2", 1429, 1, 1, 1, "1.60.1.71309", {} }
D.V[990611] = { "Demo A3", 1429, 1, 1, 1, "1.60.1.71309", {} }
D.T[990652] = { "Demo Miner", 1429, 440, 330, 1, "mining" }
D.T[990653] = { "Demo Horde Miner", 1429, 440, 330, 2, "mining" }
for i = 1, 5 do D.T[990660 + i] = { "Demo Horde", 1411, 1, 1, 2, "alchemy" } end
D.T[990653] = nil
W.Reset()
local d = W.Ensure()
check(d ~= nil, "the catalogue is read")

local function words(legs)
	local out = {}
	for _, l in ipairs(legs) do out[#out + 1] = string.format("%d-%d %s", l.from, l.to, l.map and MAPS[l.map][1] or "?") end
	return table.concat(out, ", ")
end
local function whole(legs, from)
	local at = from
	for _, l in ipairs(legs) do
		if l.from ~= at or l.to <= l.from then return false end
		at = l.to
	end
	return at == 300
end
local legs = R.Legs(d, "mining", 1, 5, 1, 1429)
check(whole(legs, 1), "from 1 to 300 with no gap: " .. words(legs))
check(legs[1].map == 1429 and not has(words(legs), "Demo Desert"), "an Alliance character starts in its own land, never in the Horde's: " .. words(legs))
check(has(words(legs), "Demo Fields") and has(words(legs), "Demo Jungle") and legs[#legs].map == 1428, "then zone after zone: " .. words(legs))
local horde = R.Legs(d, "mining", 1, 5, 2, 1411)
check(horde[1].map == 1411 and whole(horde, 1), "a Horde one in the Horde's: " .. words(horde))
local later = R.Legs(d, "mining", 190, 40, 1, 1434)
check(later[1].map == 1434 and later[1].from == 190 and whole(later, 190), "from where the character stands: " .. words(later))
-- A skill nothing known is gathered at says so rather than a zone.
local herbs = R.Legs(d, "herbalism", 1, 5, 1, 1429)
check(herbs[1].map == 1429 and herbs[#herbs].map == nil and whole(herbs, 1), "no zone known: none made up: " .. words(herbs))
-- Creatures to skin, by their level.
local skins = R.Legs(d, "skinning", 170, 37, 1, 1429)
check(skins[1].map == nil and skins[2] and skins[2].map == 1429 and skins[2].from == 190, "a creature of 38 from skill 190: " .. words(skins))

-- ------------------------------------------------- the terminal's card
local c = ns.Char()
c.professions = { { name = "Mining", rank = 62, max = 75 }, { name = "Herbalism", rank = 300, max = 300 } }
GetProfessions = nil
AzerothCapitalDB.scan = { at = mock.now - 60, market = ns.Scan.Market(), listings = 10, items = { [2770] = { 500, 500, 5, 500, { 500, 500 } } } }
UnitLevel = function() return 12 end
local route = R.Route("mining", 62, 75)
check(route and route.legs[1].zone and route.legs[1].place and route.legs[1].goods[1], "the route of the character")
check(R.Route("mining", 62, 75) == route, "worked out once while nothing moves")
check(R.Route("mining", 63, 75) ~= route, "and again when the skill does")
check(R.Route("alchemy", 1, 75) == nil and R.Route("fishing", 1, 75) == nil, "no route for what does not gather in these zones")
check(route.rank and route.rank.due and route.rank.cost == 500 and route.rank.place and route.rank.place.n == "Demo Miner", "the rank due, its price, the trainer of this faction")
local cards = T.ProfessionCards()
local card
for _, x in ipairs(cards) do if x.slug == "mining" then card = x end end
check(card and card.route and card.rank and card.button and has(card.button.label, "trainer"), "a rank to learn: the trainer first")
local one, two = T.ProfessionLines(card)
check(has(one, MAPS[route.legs[1].map][1]) and has(one, "to ") and has(one, "Vein"), "the zone, up to where, what to look for: " .. tostring(one))
check(has(two, "Journeyman"), "the rank to learn under it: " .. tostring(two))
check(has(table.concat(card.tip, "\n"), "Demo Steppes") and has(table.concat(card.tip, "\n"), "not how fast"), "the whole route on hover")
c.professions[1].rank, c.professions[1].max = 30, 75
card = nil
for _, x in ipairs(T.ProfessionCards()) do if x.slug == "mining" then card = x end end
one, two = T.ProfessionLines(card)
check(has(one, "Demo Forest (1-10), to ") and has(one, "Copper Vein"), "at 30 the first zone: " .. tostring(one))
check(has(two, "Copper Ore " .. ns.Coins(500)) and has(two, "then Demo Fields"), "what the ore sells for, the zone after: " .. tostring(two))
local went
ns.Places.Go = function(p) went = p return "pin" end
card.button.run()
check(card.button.label == "Take me there" and went and went.map == 1429 and went.x == 38.5 and went.y == 52, "the way there")
-- The leg one is on: what can be gathered now, at its best spot, with the
-- richer one of later and the skill it asks.
do
	route = R.Route("herbalism", 55, 75)
	local leg = route.legs[1]
	check(leg.map == 1436 and leg.goods[1].spot.name == "Mageroyal" and leg.place.n == "Mageroyal" and #leg.goods == 1, "herbalism 55: to the Mageroyal, not to a Briarthorn of 70: " .. tostring(leg.place and leg.place.n))
	check(R.WhatText(leg, "herbalism", 2) == "Mageroyal, Briarthorn from 70", "and the Briarthorn with its skill: " .. tostring(R.WhatText(leg, "herbalism", 2)))
	R.Go(route)
	check(went.x == 25 and went.y == 26, "the way there is the Mageroyal's")
	leg = R.Route("herbalism", 70, 75).legs[1]
	check(leg.goods[1].spot.name == "Briarthorn" and leg.later == nil and R.WhatText(leg, "herbalism", 2) == "Briarthorn, Mageroyal", "at 70 the Briarthorn: " .. tostring(R.WhatText(leg, "herbalism", 2)))
	for skill = 1, 299 do
		for _, slug in ipairs({ "mining", "herbalism" }) do
			local r = R.Route(slug, skill, 300)
			local g = r.legs[1].goods and r.legs[1].goods[1]
			if g and r.legs[1].from <= skill and g.spot.need > skill then check(false, slug .. " " .. skill .. ": sent to a node of " .. g.spot.need) end
		end
	end
end
-- At 300 there is nothing left to say.
for _, x in ipairs(T.ProfessionCards()) do if x.slug == "herbalism" then card = x end end
one, two = T.ProfessionLines(card)
check(card.done and has(two, "You are there"), "at 300: there")

-- ----------------------------------------------- without the catalogue
dofile("world_fixture.lua")
W.Reset()
R.cache = {}
check(W.Ensure() ~= nil and #R.Route("mining", 30, 75).legs >= 1 and R.Route("mining", 30, 75).legs[1].map == nil, "an older catalogue: no zone known, none made up")
AzerothCapitalWorldData = nil
W.Reset()
R.cache = {}
check(R.Route("mining", 30, 75) == nil, "no catalogue: no route")
for _, x in ipairs(T.ProfessionCards()) do if x.slug == "mining" then card = x end end
check(card.gather and not card.route and has((T.ProfessionLines(card)), "rises as you gather"), "the card says what it did before")

io.write(string.format("gather: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
