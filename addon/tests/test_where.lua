-- Where to go: the trainer who teaches that very recipe or rank and the
-- nearest of them, the merchant to go to, what drops in a dungeon and its
-- door, and the buttons that take the player there (World.lua W.Trainer,
-- W.Merchant, W.Dungeon, W.SourcePlace; Leveling.lua L.LearnPlace and
-- L.RankPlace; Recipes.lua, Session.lua, Follow.lua, NativeCraft.lua). Lua
-- 5.1:
--
--   cd addon/tests && lua5.1 test_where.lua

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
local function eq(a, b, msg) check(a == b, msg .. " (" .. tostring(a) .. " / " .. tostring(b) .. ")") end
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

UnitFactionGroup = function() return "Alliance" end
mock.player.level = 40
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
ns.SetLanguage("en")
local W, P, L, S, F, R, K = ns.World, ns.Places, ns.Leveling, ns.Session, ns.Follow, ns.AllRecipes, ns.NativeCraft

-- 1429 and 1436 next to each other, 1453 a town, 1434 and 1421 far, 2482 on
-- its own; 1411 the Horde's.
local MAPS = { [1429] = "Demo Forest", [1436] = "Demo Fields", [1453] = "Demo Town", [1421] = "Silverpine Forest", [1434] = "Demo Jungle", [2482] = "Demo Mount", [1411] = "Demo Desert", [1420] = "Tirisfal Glades" }
C_Map.GetMapInfo = function(m) return MAPS[m] and { mapID = m, name = MAPS[m], mapType = 3, parentMapID = 0 } or nil end
C_Map.GetMapLevels = function() return 0, 0, 0, 0 end
local at = { 1429, 40, 60 }
C_Map.GetBestMapForUnit = function() return at[1] end
ns.PlayerPosition = function() return at[1], at[2], at[3] end

local PLAIN, RARE, FAR, NOBODY = 7001, 7002, 7003, 7004
dofile("world_fixture.lua")
local D = AzerothCapitalWorldData
D.Z = { [1429] = { 1436 }, [1436] = { 1429 }, [1453] = { 1429 }, [1421] = { 1420 }, [1420] = { 1421 } }
D.R = { alchemy = { PLAIN, 50, 100, RARE, 150, 200, FAR, 210, 0 } }
D.G = { alchemy = { 15, 10, 12 } }
D.K = { alchemy = { 50, 10, 500, 125, 20, 5000 } }
-- (bits: 1 the plain one alone, 2 the plain and the rare, 4 the plain and
-- the far, 8 all three)
D.T = {
	[1] = { "Forest Teacher", 1429, 420, 660, 1, "alchemy", 1, 50 },
	[2] = { "Forest Teacher Two", 1429, 900, 900, 1, "alchemy", 1, 0 },
	[3] = { "Fields Teacher", 1436, 300, 300, 0, "alchemy", 2, 50 },
	[4] = { "Town Teacher", 1453, 500, 500, 1, "alchemy", 2, 125 },
	[5] = { "Desert Teacher", 1411, 500, 500, 2, "alchemy", 8, 125 },
	[6] = { "Mount Hermit", 2482, 600, 610, 0, "alchemy", 4, 0 },
	[7] = { "Desert Hermit", 1411, 600, 610, 0, "alchemy", 4, 0 },
}
for i = 1, 25 do D.T[100 + i] = { "Town Smith", 1453, 510, 500, 1, "blacksmithing", 0, 50 } end
D.V = {
	[11] = { "Far Seller", 1434, 100, 100, 0, "1.60.1.71309", { 990601, 500, 1, 1 } },
	[12] = { "Fields Seller", 1436, 200, 200, 0, "1.60.1.71309", { 990601, 500, 1, 1 } },
	[13] = { "Forest Seller", 1429, 200, 200, 0, "1.60.1.71309", { 990601, 900, 1, 1 } },
	[14] = { "Desert Seller", 1411, 200, 200, 0, "1.60.1.71309", { 990601, 500, 1, 1 } },
}
D.W.c1 = { "Keep Ghost", 0, 0, 0, 20, 22, 30, 0, 0, 30, 0, 0, 0, 1, 0, 33 }
D.W.c2 = { "Lost Ghost", 0, 0, 0, 20, 22, 30, 0, 0, 30, 0, 0, 0, 1, 0, 9999 }
D.S[990610] = { "c1", 3, 30, 3, 0 }
D.S[990611] = { "c2", 3, 30, 3, 0 }
D.S[990612] = { "c990701", 3, 40, 3, 0 }
W.Reset()
check(W.Ensure() ~= nil, "the catalogue is read")

-- ------------------------------------------------------------ trainers
do
	eq(W.Trainer("alchemy", { spell = PLAIN }).n, "Forest Teacher", "on this map, the nearest")
	at = { 1429, 88, 88 }
	eq(W.Trainer("alchemy", { spell = PLAIN }).n, "Forest Teacher Two", "from the other end, the other")
	at = { 1429, 40, 60 }
	eq(W.Trainer("alchemy", { spell = RARE }).n, "Fields Teacher", "one who teaches it, in the next zone; never those here who do not")
	at = { 1421, 40, 60 }
	eq(W.Trainer("alchemy", { spell = RARE }).n, "Town Teacher", "from afar, the town with the most trainers")
	eq(W.Trainer("alchemy", { spell = FAR }).n, "Mount Hermit", "taught by one alone, off every road: that one")
	eq(W.Trainer("alchemy", { spell = NOBODY }), nil, "nobody seen teaching it: nobody named")
	eq(W.Trainer("alchemy", { rank = 125 }).n, "Town Teacher", "a rank: who teaches it")
	at = { 1429, 40, 60 }
	eq(W.Trainer("alchemy", { rank = 50 }).n, "Forest Teacher", "or more than it, the nearest")
	eq(W.Trainer("alchemy", { rank = 200 }), nil, "no one teaches that rank")
	eq(W.Trainer("cooking"), nil, "nor that profession")
	local p = W.Trainer("alchemy", { spell = PLAIN })
	check(p.map == 1429 and p.x == 42 and p.y == 66 and p.z == "Demo Forest" and p.k == "trainer", "a place whole")
	UnitFactionGroup = function() return "Horde" end
	eq(W.Trainer("alchemy", { spell = RARE }).n, "Desert Teacher", "the Horde's own, for the Horde")
	UnitFactionGroup = function() return "Alliance" end
	-- A catalogue of before, that does not say who teaches what.
	local g = D.G
	D.G = nil
	W.Reset()
	W.Ensure()
	eq(W.Trainer("alchemy", { spell = PLAIN }), nil, "an older catalogue: nothing made up")
	eq(W.Trainer("alchemy").n, "Forest Teacher", "still a trainer of the profession")
	D.G = g
	W.Reset()
	W.Ensure()
end

-- ----------------------------------------------------------- merchants
do
	eq(W.Merchants(990601)[1].name, "Far Seller", "three ask the same")
	eq(W.Merchant(990601).name, "Fields Seller", "the nearest of those: not a dearer one here, nor one in the other faction's land")
	at = { 1434, 40, 60 }
	eq(W.Merchant(990601).name, "Far Seller", "from there, the other")
	at = { 1429, 40, 60 }
	eq(W.Merchant(123456), nil, "nobody sells it")
	check(has(table.concat(W.ItemLines(990601), " / "), "Fields Seller (Demo Fields)"), "the item's tooltip names the same")
end

-- ------------------------------------------------------------ dungeons
do
	for map, d in pairs(W.DOORS) do
		check(type(map) == "number" and map > 1 and d[1] > 0 and d[2] > 0 and d[2] < 1000 and d[3] > 0 and d[3] < 1000 and #d[4] > 3, "a door whole: " .. tostring(map))
	end
	local real, instance = GetRealZoneText, GetInstanceInfo
	GetRealZoneText = function(id) return id == 33 and "Burg Schattenfang" or "Demo Forest" end
	eq(W.Dungeon(33), "Burg Schattenfang", "the game's own name")
	GetRealZoneText = function() return "Demo Forest" end
	eq(W.Dungeon(33), "Shadowfang Keep", "a client that takes no number says where the character stands: not taken for it")
	GetRealZoneText = function() return "Burg Schattenfang" end
	GetInstanceInfo = function() return "Burg Schattenfang", "party", 1, "", 5, 0, false, 33 end
	eq(W.Dungeon(33), "Burg Schattenfang", "inside it, its name")
	GetRealZoneText, GetInstanceInfo = nil, instance
	eq(W.Dungeon(33), "Shadowfang Keep", "with no such function")
	eq(W.Dungeon(9999), nil, "one nobody knows")
	eq(W.Dungeon(0), nil, "no dungeon")
	eq(W.SourceText("c1"), "Keep Ghost (Shadowfang Keep, lv 20–22)", "what drops there says the dungeon")
	eq(W.SourceText("c2"), "Lost Ghost (lv 20–22)", "one nobody knows: not said")
	local p = W.SourcePlace("c1")
	check(p.n == "Shadowfang Keep" and p.z == "Silverpine Forest" and p.map == 1421 and p.x > 40 and p.y > 60, "its door on the zone's map")
	eq(W.SourcePlace("c2"), nil, "no place made up")
	p = W.SourcePlace("c990701")
	check(p.n == "Demo Wolf" and p.map == 1429 and p.x == 40 and p.y == 60, "in the open: where it was seen the most")
	eq(W.SourcePlace("c0"), nil, "an unknown source")
	eq(W.SourcePlace(nil), nil, "none")
	GetRealZoneText = real
end

-- ------------------------------------------------- the ways of a recipe
do
	local teachers = R.Teachers
	local by = { [RARE] = {}, [8001] = { 990610 }, [8002] = { 990611 }, [8003] = { 990612 }, [8004] = { 990601 } }
	R.Teachers = function(e) return by[e.id] or {}, false end
	local function way(id) return R.Ways({ slug = "alchemy", id = id, name = "Test", y = 100, r = {} })[1] end
	local w = way(RARE)
	check(w.how == "trainer" and w.place.n == "Fields Teacher" and has(w.text, "Fields Teacher (Demo Fields"), "from who teaches that very one: " .. tostring(w.text))
	w = way(8001)
	check(w.how == "drop" and has(w.text, "Shadowfang Keep") and w.place.map == 1421, "a drop of a dungeon: its door")
	w = way(8002)
	check(w.how == "drop" and w.place == nil, "a drop from who knows where: no button")
	w = way(8003)
	check(w.how == "drop" and w.place.map == 1429, "a drop in the open: the spot")
	w = way(8004)
	check(w.how == "merchant" and w.place.n == "Fields Seller" and has(w.text, "Fields Seller"), "a merchant: the nearest of the cheapest")
	R.Teachers = teachers
end

-- ----------------------------------------------- the path and its steps
local function learnRow(spell, learn) return { kind = "c", from = 60, to = 75, crafts = 10, known = false, step = { k = "c", id = spell, n = "Test Potion", a = 60, b = 75, y = 70 }, learn = learn } end
do
	local spot, sure = L.LearnPlace(learnRow(RARE, { how = "trainer" }), "alchemy")
	check(spot.n == "Fields Teacher" and sure == true, "a recipe to learn: who teaches it")
	spot, sure = L.LearnPlace(learnRow(NOBODY, { how = "trainer_estimated" }), "alchemy")
	check(spot ~= nil and spot.k == "trainer" and sure == false, "nobody seen teaching it: a trainer of the profession, not said to teach it")
	eq(L.LearnPlace(learnRow(RARE, { how = "auction", item = 5 }), "alchemy"), nil, "at auction: no trainer")
	eq(L.LearnPlace(learnRow(RARE, { how = "vendor", item = 5, have = 1 }), "alchemy"), nil, "in the bags already")
	spot = L.LearnPlace(learnRow(8004, L.Learn({ l = "vendor", li = 990601 })), "alchemy")
	eq(spot and spot.n, "Fields Seller", "from a merchant never met: the catalogue's")
	local rank = { k = "r", n = "Expert", how = "trainer", fs = 125, places = { { "alliance", "Guide Teacher", "Nowhere", "" } } }
	eq(L.RankPlace("alchemy", rank).n, "Town Teacher", "a rank: who teaches it")
	rank.fs = 200
	eq(L.RankPlace("alchemy", rank).n, "Guide Teacher", "nobody in the catalogue: the guide's")
	rank.fs, rank.how = 125, "book"
	eq(L.RankPlace("alchemy", rank).n, "Guide Teacher", "a book: its merchant, never a trainer")
	eq(L.RankTitle(rank), "Learn Expert from a book", "and the words say so")
	rank.how = "quest"
	eq(L.RankTitle(rank), "Learn Expert with a quest", "a quest too")
	rank.how = nil
	eq(L.RankTitle(rank), "Learn Expert at the trainer", "else a trainer")
	eq(L.RankPlace("alchemy", nil), nil, "no rank")
end

-- ----------------------------------------------------- the step's button
do
	local b = S.ButtonFor({ key = "learn", place = "trainer", spot = W.Trainer("alchemy", { spell = RARE }) })
	check(b.kind == "go" and b.place.n == "Fields Teacher", "the next step takes the player to who teaches it")
	eq(S.ButtonFor({ key = "learn", place = "trainer" }).kind, "none", "with nobody known: no button")
	b = S.ButtonFor({ key = "learn", place = "merchant", item = 990601, spot = W.Merchant(990601).place })
	check(b.kind == "go" and b.place.n == "Fields Seller", "to the merchant of a recipe")
	D.V[13][7][4] = 0
	W.Reset()
	W.Ensure()
	b = S.ButtonFor({ key = "merchant", place = "merchant", item = 990601 })
	check(b.kind == "go" and b.place.n == "Forest Seller", "goods no merchant met sells: the catalogue's, one with no limit")
end

-- ------------------------------------------- the lines of the path's bar
do
	local went
	local go = P.Go
	P.Go = function(p) went = p return "pin" end
	K.progress = { slug = "alchemy", skill = 125 }
	local row = { kind = "r", due = true, step = { k = "r", n = "Expert", a = 150, b = 225, fs = 125, how = "trainer", places = {}, t = { "Expert", "From the trainer: X." } } }
	eq(K.PickLine({ kind = "rank", row = row }), "rank", "a click on a rank says where")
	eq(went and went.n, "Town Teacher", "and shows the way")
	check(has(K.RankText(row, "alchemy"), "Town Teacher, Demo Town"), "its words name the same: " .. tostring(K.RankText(row, "alchemy")))
	went = nil
	K.PickLine({ kind = "learn", row = learnRow(RARE, { how = "trainer" }), spell = RARE })
	eq(went and went.n, "Fields Teacher", "a recipe to learn: the same")
	went = nil
	K.PickLine({ kind = "craft", row = learnRow(RARE), spell = RARE })
	eq(went, nil, "a craft: nobody to go to")
	P.Go = go
end

io.write(string.format("where tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
