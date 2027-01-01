-- Where to farm and what it says of the goal (World.lua, Goal.lua,
-- Sessions.lua), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_farm.lua
--
-- On a small world of its own (synthetic names and numbers) with timers
-- that wait for the next frame and a clock that uses up each frame's
-- share: the list is worked out over frames, never in the draw; it is
-- never empty, from any capital at any level; every row has gold an hour,
-- where it comes from and the way there; few windows promise little; a
-- lucky row does not come first; between spots of like value the lower
-- level does. The goal's odds are the same in 18 places for the same
-- character; nothing farmed yet: no odds and a place to farm, never «not
-- likely even in 120 days»; at the auction house, what the bags hold is
-- sold before anything is measured.

package.path = "./?.lua;" .. package.path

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

local mock = dofile("wow_mock.lua")

-- ------------------------------------------------------------- the world

-- Two continents: zones by the levels of their creatures, each with the
-- nearest ones; capitals with no creature of their own, one of them with
-- no neighbour the catalogue knows.
local ZONES = {
	{ 1429, 1, 12, { 1436, 1453 } }, { 1436, 10, 20, { 1429, 1434 } }, { 1424, 20, 30, { 1417, 1416 } }, { 1416, 30, 40, { 1424, 1417 } },
	{ 1417, 30, 40, { 1424, 1416, 1455 } }, { 1434, 30, 45, { 1436 } }, { 1418, 35, 45, { 1417 } }, { 1435, 35, 45, { 1434 } },
	{ 1411, 1, 12, { 1413 } }, { 1413, 10, 25, { 1411, 1441 } }, { 1441, 25, 35, { 1413, 1446 } }, { 1443, 30, 40, { 1441 } },
	{ 1445, 35, 45, { 1413 } }, { 1446, 40, 50, { 1441 } }, { 1452, 53, 60, { 1450 } }, { 1450, 45, 55, { 1452 } },
}
local CAPITALS = { 1453, 1455, 1457, 1454, 1456, 1458 }
local world = {
	format = 1, build = "1.60.1.71309", oldest = "1.60.1.70000", builds = 2, collected = "2026-12-10",
	credit = { it = "Dati di prova", en = "Test data" }, attribution = "Test data.",
	V = {}, T = {}, S = {}, W = {}, F = {}, D = {}, Z = { [1453] = { 1429, 1436 }, [1455] = { 1417 }, [1454] = { 1411, 1413 }, [1456] = { 1413 }, [1458] = { 1424 } },
}
local FANG = 990502
for n, z in ipairs(ZONES) do
	local rows = {}
	for level = z[2], z[3] do
		-- Every level two creatures, worth its level: 10 copper a level in
		-- coins and a fang; one looted often, one in a few windows less.
		for k = 1, 2 do
			local key = string.format("c%d", 990000 + n * 200 + level * 2 + k)
			local windows = k == 1 and 60 or 20
			world.W[key] = { string.format("Demo Beast %d-%d-%d", n, level, k), z[1], 300 + level, 400 + k, math.max(level - 1, 1), level, windows, windows, 0, windows, windows, level * 10 * windows, windows, 0, 0 }
			world.D[key] = { FANG, windows, windows }
			for _, v in ipairs({ key, 300 + level, 400 + k }) do rows[#rows + 1] = v end
		end
	end
	world.F[z[1]], world.Z[z[1]] = rows, z[4]
end
-- A creature seen nine times, all of them with a fortune: not in the list.
-- One seen eleven times with a fortune: its level's average keeps it down.
local function creature(key, name, map, level, windows, copper)
	world.W[key] = { name, map, 500, 500, level, level, windows, windows, 0, windows, windows, copper * windows, windows, 0, 0 }
	world.D[key] = { FANG, windows, windows }
	for _, v in ipairs({ key, 500, 500 }) do world.F[map][#world.F[map] + 1] = v end
end
creature("c999001", "Demo Mirage", 1436, 15, 9, 500000)
creature("c999002", "Demo Windfall", 1436, 15, 11, 5000)
AzerothCapitalWorldData = world

C_Map.GetMapInfo = function(id) return { mapID = id, name = "Zone " .. id, parentMapID = 0 } end
function GetProfessions() end
mock.itemInfo[FANG] = { "Demo Fang", 0, 5, 0, 20, 25, 15, 0, 0 }
mock.cachedItems[FANG] = true

-- Timers that wait for the next frame, and a clock that moves by a tenth
-- of a millisecond each time it is read.
local later, spent = {}, 0
C_Timer = { After = function(_, f) later[#later + 1] = f end }
debugprofilestop = function() spent = spent + 0.1 return spent end
local function frames(max)
	for n = 1, max or 3000 do
		if #later == 0 then return n - 1 end
		local now = later
		later = {}
		for _, f in ipairs(now) do f() end
	end
	return max or 3000
end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
mock.fire("PLAYER_ENTERING_WORLD", true, false)
frames()
AzerothCapitalAppData = nil
local db = AzerothCapitalDB
db.settings.autoScan = false
ns.SetLanguage("en")
local W, F, G = ns.World, ns.Farming, ns.Goal
local GOLD = 10000
local c = db.characters[UnitGUID("player")]
check(W.Ensure() ~= nil, "the test's world loads")
local function at(map, x, y) mock.position = { map = map, x = x or 0.5, y = y or 0.5, name = "Zone " .. map } ns.Touch() end
-- The list, once worked out.
local function spots(level, map)
	for _ = 1, 6 do
		local rows, _, _, pending = W.FarmSpots(level, map)
		if not pending then return rows end
		frames()
		ns.Touch()
	end
	return {}
end
-- A session of `minutes` on `key`, a kill a minute, `coins` each.
local function session(key, map, minutes, coins, days, level)
	local e = mock.now - 3600 - (days or 0) * 86400
	return { m = map, at = e - minutes * 60, e = e, s = minutes * 60, c = coins * minutes, x = 0, r = 0, k = minutes, l = level, src = { [key] = minutes .. ";" .. coins * minutes .. ";" .. FANG .. ":" .. minutes } }
end

-- ------------------------------------------------------- over the frames

do
	at(1429)
	mock.player.level = 12
	local rows, _, _, pending = W.FarmSpots(12)
	check(pending and #rows == 0, "the first time: nothing worked out in the draw, the list on its way")
	check(ns.Terminal.frame:IsShown(), "(the terminal is open: the player waits for it)")
	local n = frames()
	ns.Touch()
	rows, _, _, pending = W.FarmSpots(12)
	check(n > 1 and n < 10 and not pending and #rows == W.TOP, string.format("worked out over %d frames, then there: %d rows", n, #rows))
	-- With the terminal closed nobody waits: less of each frame.
	ns.Terminal.frame:Hide()
	W.cache, W.lists = {}, {}
	ns.Touch()
	W.FarmSpots(12)
	local slow = frames()
	ns.Touch()
	rows, _, _, pending = W.FarmSpots(12)
	check(slow > n and not pending and #rows == W.TOP, string.format("the terminal closed: over %d frames", slow))
	ns.Terminal.frame:Show()
	check(ns.lastError == nil, "no error on the way: " .. tostring(ns.lastError))
	-- /ac farm the first time: says it is on it, then the list, once.
	W.cache, W.lists = {}, {}
	mock.printed = {}
	ns.Command("farm")
	check(#mock.printed == 1 and has(mock.printed[1], "Working out what the spots of your level pay"), "/ac farm: on its way, said: " .. tostring(mock.printed[1]))
	ns.Command("farm")
	check(#mock.printed == 1, "asked twice: said once")
	frames()
	local text = table.concat(mock.printed, "\n")
	local _, lists = text:gsub("Where to farm at level", "")
	check(lists == 1 and has(text, "Where to farm at level 12 (Zone 1429 and nearby), at your faction's auction house prices:"), "then the list, once: " .. text:sub(1, 400))
	-- The other side's home zones are no place to send anybody (Durotar and
	-- the Barrens, for an Alliance character), unless it stands there.
	local function homes(map)
		at(map)
		local n = 0
		for _, x in ipairs(spots(12)) do if W.TheirLand(x.map) then n = n + 1 end end
		return n, #spots(12)
	end
	local n1, all1 = homes(1443)
	check(n1 == 0 and all1 == W.TOP, string.format("from Desolace: %d of %d spots in the Horde's home zones", n1, all1))
	local n2 = homes(1411)
	check(n2 > 0, "standing in Durotar: its spots, " .. n2)
	-- A creature the catalogue has no name for: said so, not by a number.
	local named = spots(12)[1]
	local was = AzerothCapitalWorldData.W[named.key][1]
	AzerothCapitalWorldData.W[named.key][1] = ""
	check(has(W.SourceText(named.key, true), "Creature with no name in the data"), "no name in the catalogue: " .. tostring(W.SourceText(named.key, true)))
	AzerothCapitalWorldData.W[named.key][1] = was
	at(1429)
	-- In combat nothing is worked out.
	W.cache, W.lists = {}, {}
	InCombatLockdown = function() return true end
	mock.printed = {}
	ns.Command("farm")
	check(#mock.printed == 1 and has(mock.printed[1], "once the fight is over"), "in combat: after it, said: " .. tostring(mock.printed[1]))
	InCombatLockdown = function() return false end
	frames()
	check(has(table.concat(mock.printed, "\n"), "Where to farm at level 12"), "after the fight: the list")
end

-- ------------------------------------------------------ what is promised

do
	-- Shown: (windows × own + 30 × the level's average) / (windows + 30).
	check(W.Shrink(500, 10, 100) == 200 and W.Shrink(500, 10, nil) == 500 and W.Shrink(100, 300, 1000) == 182, "weighed with 30 windows of the level's average")
	check(W.LevelAverage({ { 100, 10 }, { 200, 30 } }) == 175 and W.LevelAverage({}) == nil, "the average, by windows")
	at(1436)
	local v = W.KillValue("c999002")
	frames()
	ns.Touch()
	v = W.KillValue("c999002")
	check(v.own == 5025 and v.per_kill < 1700 and v.windows == 11, "eleven windows of a fortune: a third of it promised: " .. v.per_kill)
	for _, x in ipairs(spots(15, 1436)) do check(x.key ~= "c999001", "nine windows: never in the list") end
	-- Between spots of like value (within a tenth) the lower level first.
	local rows = { { rate = 1000, level = 39, key = "a" }, { rate = 950, level = 36, key = "b" }, { rate = 890, level = 30, key = "c" }, { rate = 940, key = "d" } }
	check(table.concat(W.Order(rows, 38), ",") == "2,4,1,3", "of like value: the lower level first, a node at the character's: " .. table.concat(W.Order(rows, 38), ","))
end

-- ------------------------------------------------- never an empty list

do
	local empty, far, rowsSeen = {}, {}, 0
	for _, map in ipairs(CAPITALS) do
		at(map)
		for _, level in ipairs({ 1, 5, 10, 20, 30, 40, 50, 60 }) do
			mock.player.level = level
			local rows = spots(level)
			if #rows == 0 and level >= W.YOUNG then empty[#empty + 1] = map .. " at " .. level end
			local last
			for _, x in ipairs(rows) do
				rowsSeen = rowsSeen + 1
				local top = world.W[x.key][6]
				if not (x.hour > 0 and x.low <= x.hour and x.hour <= x.high and x.basis == "typical" and x.zone == "Zone " .. x.map and x.travel >= 0 and top <= level + W.ABOVE and top >= level - W.BELOW) then
					check(false, string.format("a row at level %d from %d: %s %s %s %s %s %s", level, map, x.key, tostring(x.hour), tostring(x.basis), tostring(x.zone), tostring(x.travel), top))
				end
				if level < W.YOUNG and x.travel > 0 then far[#far + 1] = x.key .. " from " .. map .. " at " .. level end
				local rate = x.hour * W.BLOCK / (W.BLOCK + x.travel)
				check(last == nil or rate <= last * 1.12, "the best first, the way counted")
				last = rate
			end
		end
	end
	check(#empty == 0 and rowsSeen >= 6 * 6 * W.TOP, "no empty list from any capital from level 10 up: " .. table.concat(empty, ", ") .. " (" .. rowsSeen .. " rows)")
	check(#far == 0, "under it, no spot more than a few minutes away: " .. table.concat(far, ", "))
	-- The way: none in this zone and the nearby ones, more in another land.
	check(W.Travel(1429, 1429) == 0 and W.Travel(1429, 1436) == 0 and W.Travel(1429, 1434) == 10 and W.Travel(1429, 1446) == 20 and W.Travel(1457, 1446) == 10, "the way there")
	-- Of the same worth, the one of this land first.
	at(1457)
	mock.player.level = 60
	at(1453)
	local text = W.HourText(spots(60)[1])
	check(has(text, "at 60 kills an hour: about ") and has(text, " to "), "said as arithmetic, with a range: " .. text)
	mock.printed = {}
	W.Farm()
	check(has(table.concat(mock.printed, "\n"), "(Zone 1453 and beyond)") and has(table.concat(mock.printed, "\n"), "~20 min away"), "/ac farm says the way: " .. table.concat(mock.printed, "\n"):sub(1, 500))
	-- A pack that knows the players' own pace: said as theirs.
	AzerothCapitalWorldPace = { c = { [60] = { 80, 50, 110 } }, o = { 40, 20, 60 } }
	W.lists = {}
	local x = spots(60)[1]
	check(x.pace == 80 and x.learnt and x.low == math.floor(x.v.per_kill * 50 + 0.5) and x.high == math.floor(x.v.per_kill * 110 + 0.5), "the pace other players measured at that level: " .. tostring(x.pace))
	check(has(W.HourText(x), "at other players' pace (80 kills an hour): about "), "said as theirs: " .. W.HourText(x))
	check(select(4, W.TypicalPace("c", 20)) == false and W.TypicalPace("c", 20) == 60 and W.TypicalPace("o", 20) == 40, "no measure of that level: the arithmetic")
	AzerothCapitalWorldPace = nil
	W.lists = {}
end

-- ------------------------------------------- here, yours, the others'

do
	at(1436)
	mock.player.level = 15
	c.farm = nil
	ns.Touch()
	local list = spots(15)
	local first, second = list[1], list[2]
	check(first.basis == "typical" and first.hour == math.floor(first.v.per_kill * 60 + 0.5), "nothing measured: arithmetic")
	-- Forty minutes on the second: its own loot, over its minutes.
	c.farm = { s = { session(second.key, 1436, 40, 2000) } }
	ns.Touch()
	list = spots(15)
	local here, other
	for _, x in ipairs(list) do
		if x.key == second.key then here = x else other = other or x end
	end
	local own = W.OwnPace(second.key)
	check(here and here.basis == "here" and here == list[1], "the spot farmed: measured, and first")
	check(own.own == 2025 and own.per_kill == math.floor((40 * 2025 + 30 * second.v.per_kill) / 70 + 0.5) and here.hour == own.per_kill * 60, "all its loot over its minutes, weighed with the catalogue: " .. here.hour)
	check(other and other.basis == "yours" and other.hour == math.floor(other.v.per_kill * 60 + 0.5) and other.low == other.hour, "the others at the player's own pace")
	check(W.BestHour() == here.hour and W.BestHour(second.key) == nil, "the best measured, and none elsewhere")
	-- What drops there, never to be offered: only the coins count, in the
	-- list, in what was measured and so in what the farming is compared with.
	ns.Never.Set(FANG, true)
	check(W.OwnPace(second.key).own == 2000 and W.LootValue({ [FANG] = 10 }, 0) == 0, "an item never to be offered brings no gold: " .. W.OwnPace(second.key).own)
	check(W.BestHour() == W.OwnPace(second.key).hour and W.BestHour() < here.hour, "the best measured follows")
	ns.Never.Set(FANG, false)
	check(W.OwnPace(second.key).own == 2025, "offered again: counted again")
	-- A session of many sources is the main one's: its minutes count once.
	local mixed = session(second.key, 1436, 40, 2000)
	mixed.src[first.key] = "10;1000;"
	c.farm = { s = { mixed } }
	ns.Touch()
	check(W.OwnPace(first.key) == nil and W.OwnPace(second.key).t == 2400, "minutes are the session's, not each creature's")
	-- Under ten minutes: no figure of it.
	c.farm = { s = { session(second.key, 1436, 9, 400) } }
	ns.Touch()
	check(W.OwnPace(second.key).hour == nil and W.BestHour() == nil, "nine minutes: not measured")
	c.farm = nil
	ns.Touch()
end

-- ------------------------------------------- the other faction's land

-- Nobody is sent to the other faction's land, whatever its people (this
-- world has none); what the player farmed there stays in the list.
do
	local mine = UnitFactionGroup("player")
	at(1441)
	mock.player.level = 24
	c.farm = nil
	ns.Touch()
	local function inBarrens()
		for _, x in ipairs(spots(24)) do if x.map == 1413 then return x end end
	end
	mock.player.faction = "Horde"
	W.lists = {}
	ns.Touch()
	local there = inBarrens()
	mock.player.faction = "Alliance"
	W.lists = {}
	ns.Touch()
	check(there and not inBarrens(), "the Barrens: a Horde character's place, not an Alliance one's: " .. tostring(there and there.key) .. " " .. tostring(inBarrens() and inBarrens().key))
	c.farm = { s = { session(there and there.key or "c1", 1413, 40, 2000) } }
	ns.Touch()
	local own = inBarrens()
	check(own and there and own.key == there.key and own.basis == "here", "farmed there forty minutes: that place stays, alone")
	mock.player.faction, c.farm = mine, nil
	W.lists = {}
	ns.Touch()
end

-- --------------------------------------- the goal, wherever you stand

local PLACES = { 1424, 1416, 1417, 1434, 1418, 1435, 1445, 1443, 1441, 1446, 1453, 1455, 1457, 1454, 1456, 1458, 1429, 1436 }
local function odds()
	for _ = 1, 8 do
		local s = G.Shown()
		if s and s.odds and not s.pending then return s.odds end
		frames()
		ns.Touch()
	end
	return nil
end

do
	mock.player.level, mock.player.money = 38, 6 * GOLD
	at(1424)
	c.farm = nil
	G.Set(100 * GOLD, 14, "usual")
	-- Nothing farmed yet: no odds anywhere, a place to farm; never a
	-- verdict on a plan without farming.
	for _, map in ipairs(PLACES) do
		at(map)
		local o = odds()
		local card = G.Card("en")
		local text = table.concat(G.Lines("en"), "\n")
		check(o and not o.measurable and card.state == "measure" and has(card.title, "farm 10 minutes and I'll tell you the odds"), "nothing farmed, in " .. map .. ": " .. tostring(card.title))
		check(card.steps[1] and card.steps[1].measure and has(card.steps[1].text, "Demo Beast") and has(card.steps[1].text, "Zone "), "with a place to farm, in " .. map .. ": " .. tostring(card.steps[1] and card.steps[1].text))
		check(not has(card.note, "not likely even") and not has(text, "not likely even"), "and no verdict, in " .. map)
	end
	-- Forty minutes in Alterac: the same odds in every place.
	c.farm = { s = { session(string.format("c%d", 990000 + 4 * 200 + 36 * 2 + 1), 1416, 40, 200) } }
	local seen, first, offers = {}, nil, 0
	for _, map in ipairs(PLACES) do
		at(map)
		local o = odds()
		local card = G.Card("en")
		local steps = G.Next(1)
		local said = string.format("%s %s %s", tostring(o and o.p), tostring(o and o.likely_day), tostring(steps[1] and steps[1].text))
		first = first or said
		if said ~= first then seen[#seen + 1] = map .. ": " .. said end
		check(o and o.measurable, "measured, in " .. map)
		if card.offer then offers = offers + (has(card.offer, "Nearby may pay more:") and 1 or 0) end
	end
	check(#seen == 0, "the same odds, day and step in the 18 places: " .. tostring(first) .. " but " .. table.concat(seen, "; "))
	check(offers > 0 and offers < #PLACES, "a better spot nearby is an offer, where there is one: " .. offers)
	-- Standing at Blackwater's town, the prices are still the faction's.
	at(1434, 0.27, 0.77)
	check(ns.CurrentHouse() == "neutral", "in Booty Bay")
	local o = odds()
	check(string.format("%s", o.p) == first:match("^%S+"), "the same odds there too: " .. o.p)
	G.Clear()
end

-- ---------------------------- ten minutes to measure, in two sessions
-- A /reload closes the session: the minutes farmed stay done.
do
	at(1424)
	local was = c.farm
	c.farm = nil
	G.Clear()
	G.Set(100 * GOLD, 14, "usual")
	ns.Touch()
	odds()
	local spot = string.format("c%d", 990000 + 4 * 200 + 36 * 2 + 1)
	local function step()
		ns.Touch()
		odds()
		local card = G.Card("en")
		return card.state, tostring(card.title), tostring(card.steps[1] and card.steps[1].text)
	end
	local _, title = step()
	check(has(title, "farm 10 minutes"), "nothing farmed: ten minutes: " .. title)
	c.farm = { s = { session(spot, 1416, 9, 200) } }
	local state, title9, text = step()
	check(state == "measure" and has(title9, "1 more min") and has(text, "for 1 min") and has(text, "Zone 1416"), "nine done before a /reload: one more, at the same creature: " .. title9 .. " | " .. text)
	c.farm = { s = { session(spot, 1416, 9, 200), session(spot, 1416, 1, 200) } }
	state = step()
	check(state ~= "measure", "and then the odds: " .. tostring(state))
	c.farm = was
	G.Clear()
	ns.Touch()
end

-- ---------------------------------------- the sessions, without a spot

do
	-- Checkpoints of play that made little, nothing farmed: their pace is
	-- the plan, and what would tell more is said; no verdict.
	at(1424)
	c.farm = nil
	G.Set(500 * GOLD, 7, "short")
	c.goal.cp = { string.format("%d:300:%d:0:0", mock.now - 7200, 100) }
	ns.Touch()
	local o = odds()
	local card = G.Card("en")
	check(o and o.measurable and not o.likely_day and card.note == "Farm for 10 minutes and I'll work it out again at your pace.", "only sessions: farm to know more: " .. tostring(card.note))
	-- A spot farmed: then the plan can say it.
	c.farm = { s = { session(string.format("c%d", 990000 + 4 * 200 + 36 * 2 + 1), 1416, 40, 1) } }
	ns.Touch()
	odds()
	card = G.Card("en")
	check(has(card.note, "With this plan it is not likely even in 120 days."), "a spot farmed: said as it is: " .. tostring(card.note))
	G.Clear()
	c.farm = nil
end

-- --------------------------------------------- first what is certain

do
	mock.player.level, mock.player.money = 38, 6 * GOLD
	local SILK = 990520
	mock.itemInfo[SILK] = { "Demo Silk", 1, 30, 0, 20, 150, 7, 5, 0 }
	mock.cachedItems[SILK] = true
	mock.containers = { [0] = { { itemID = SILK, stackCount = 17 } } }
	at(1424)
	db.scan = { at = mock.now - 300, market = ns.Scan.Market(), listings = 40, items = { [SILK] = { 900, 40, 20, 950 } } }
	G.Set(100 * GOLD, 14, "usual")
	ns.Touch()
	local steps = G.Next(3)
	check(steps[1] and steps[1].measure, "in the field: ten minutes of farming first: " .. tostring(steps[1] and steps[1].text))
	ns.Session.at = "auction"
	ns.Touch()
	steps = G.Next(3)
	check(steps[1] and steps[1].place == "auction" and not steps[1].measure and steps[2] and steps[2].measure, "at the auction house: what the bags hold first, then the measure: " .. tostring(steps[1] and steps[1].text))
	ns.Session.at = nil
	G.Clear()
end

-- ------------------------------------------- the trades it lacks, kept

do
	-- Herbs a character without herbalism would gather: a kill changes
	-- nothing in what they are worth, so the bar's draw at each one does not
	-- work them all out again.
	mock.player.level = 20
	world.W.o990901 = { "Peacebloom", 1429, 500, 500, 0, 0, 40, 0, 0, 40, 40, 0, 0, 0, 1 }
	world.D.o990901 = { FANG, 40, 40 }
	for _, v in ipairs({ "o990901", 500, 500 }) do world.F[1429][#world.F[1429] + 1] = v end
	at(1429)
	db.scan = { at = mock.now - 200, market = ns.Scan.Market(), listings = 40, items = { [FANG] = { 100, 40, 20, 100 } } }
	W.cache = {}
	ns.Touch()
	W.NewSkillSpots(20)
	frames()
	local rows = W.NewSkillSpots(20)
	check(#rows == 1 and rows[1].key == "o990901" and rows[1].needs == "herbalism", "the herb a new herbalist would gather: " .. #rows)
	local asked, value = 0, W.KillValue
	W.KillValue = function(...) asked = asked + 1 return value(...) end
	mock.now = mock.now + 5
	mock.fire("LOOT_CLOSED")
	check(W.NewSkillSpots(20) == rows and asked == 0, "after a kill: the same list, nothing worked out again: " .. asked)
	-- Its price, the skill or the minute changes: worked out again.
	local worth = rows[1].v.per_kill
	db.scan = { at = mock.now, market = ns.Scan.Market(), listings = 40, items = { [FANG] = { 900, 40, 20, 900 } } }
	ns.Touch()
	W.NewSkillSpots(20)
	frames()
	rows = W.NewSkillSpots(20)
	check(rows[1] and rows[1].v.per_kill > worth * 2, "a new scan: at the new price")
	local profs, info = GetProfessions, GetProfessionInfo
	GetProfessions = function() return 1 end
	GetProfessionInfo = function() return "Herbalism", 0, 1, 75 end
	check(#W.NewSkillSpots(20) == 0, "herbalism taken up: no longer one it lacks")
	GetProfessions, GetProfessionInfo, W.KillValue = profs, info, value
end

check(ns.lastError == nil, "no error recorded: " .. tostring(ns.lastError))
io.write(string.format("farm tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
