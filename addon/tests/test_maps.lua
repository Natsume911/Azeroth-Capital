-- Tests of the map art the addon notes for the app (MapArt.lua) and of the
-- points and routes on the game's world map (MapPins.lua), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_maps.lua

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

-- The game's map functions for two zones and the world above them.
local art = {
	[1429] = { layer = { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256 }, files = { 101, 102, 103, 104, 105, 106, 107, 108, 109, 110, 111, 112 } },
	[1411] = { layer = { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256 }, files = { 201, 202 } },
}
local explored = {
	[1429] = { { textureWidth = 300, textureHeight = 200, offsetX = 40, offsetY = 60, fileDataIDs = { 501, 502 } }, { textureWidth = 10, textureHeight = 10, offsetX = 1, offsetY = 1, fileDataIDs = { 599 }, isShownByMouseOver = true } },
}
C_Map.GetMapArtLayers = function(id) return art[id] and { art[id].layer } or {} end
C_Map.GetMapArtLayerTextures = function(id) return art[id] and art[id].files or {} end
C_Map.GetFallbackWorldMapID = function() return 947 end
-- The world (947), one continent (1415) and the zones (3), as the game
-- lists them by kind.
art[947] = { layer = { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256 }, files = { 301, 302 } }
art[1415] = { layer = { layerWidth = 1002, layerHeight = 668, tileWidth = 256, tileHeight = 256 }, files = { 401 } }
C_Map.GetMapChildrenInfo = function(id, kind)
	if id ~= 947 then return {} end
	if kind == 2 then return { { mapID = 1415 } } end
	return { { mapID = 1429 }, { mapID = 1411 }, { mapID = 9999 } }
end
-- What the game says of a zone: its parent and kind, levels, flight points
-- and dungeon entrances (synthetic values).
local infoOf = { [947] = { 0, 1 }, [1415] = { 947, 2 }, [1429] = { 1415, 3 }, [1411] = { 1414, 3 } }
C_Map.GetMapInfo = function(id) local i = infoOf[id] return { mapID = id, name = "Map " .. id, parentMapID = i and i[1] or 0, mapType = i and i[2] or 3 } end
C_Map.GetMapLevels = function(id) if id == 1429 then return 1, 10, 0, 0 end return 0, 0, 0, 0 end
C_TaxiMap = { GetTaxiNodesForMap = function(id)
	if id ~= 1429 then return {} end
	return { { nodeID = 2, name = "Synthetic Flight", position = { GetXY = function() return 0.4123, 0.6544 end }, faction = 2 }, { nodeID = 3, name = "Off map", position = { x = 1.5, y = 0.2 } } }
end }
C_EncounterJournal = { GetDungeonEntrancesForMap = function(id)
	if id ~= 1429 then return {} end
	return { { name = "Synthetic Deeps", position = { x = 0.1, y = 0.2 } } }
end }
C_MapExplorationInfo = { GetExploredMapTextures = function(id) return explored[id] or {} end }

-- The world map: a canvas of 1000 × 668, showing Elwynn Forest.
local shownMap = 1429
local canvasChild = mock.widget()
canvasChild.GetWidth = function() return 1000 end
canvasChild.GetHeight = function() return 668 end
local hooks = {}
WorldMapFrame = mock.widget()
WorldMapFrame.ScrollContainer = { Child = canvasChild }
WorldMapFrame.GetMapID = function() return shownMap end
WorldMapFrame.HookScript = function(self, name, fn) hooks[name] = fn end
WorldMapFrame.OnMapChanged = function() end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
local A, M = ns.MapArt, ns.MapPins
-- The rank trainers' places are pins too (test_places.lua): none here.
ns.RankGuide.where = {}

-- ------------------------------------------------------------- map art
local db = AzerothCapitalDB
check(A.read == 4, "the world, its continent and every zone the game gives art for, once at login: " .. tostring(A.read))
check(db.mapArt[947] and db.mapArt[947].ty == 1 and db.mapArt[1415] and db.mapArt[1415].p == 947 and db.mapArt[1415].ty == 2, "the world and the continent, with their kinds")
local z = db.mapArt[1429]
check(z.p == 1415 and z.ty == 3 and z.n == "Map 1429" and z.lv and z.lv[1] == 1 and z.lv[2] == 10, "a zone's parent, kind, name and levels")
check(z.fp and #z.fp == 1 and z.fp[1][1] == "Synthetic Flight" and z.fp[1][2] == 41.2 and z.fp[1][3] == 65.4 and z.fp[1][4] == 2, "its flight points, in percent; one off the map is not kept")
check(z.de and z.de[1][1] == "Synthetic Deeps" and z.de[1][2] == 10 and z.de[1][3] == 20, "its dungeon entrances")
check(db.mapArt[1411].lv == nil and db.mapArt[1411].fp == nil, "no levels or flights when the game gives none")
local e = db.mapArt[1429]
check(e and e.w == 1002 and e.h == 668 and e.tw == 256 and e.th == 256 and #e.f == 12 and e.f[12] == 112, "a zone's art: its size, tile size and texture files, in order")
check(e.o and e.o[501] and e.o[501].x == 40 and e.o[501].w == 300 and #e.o[501].f == 2, "the areas explored, by their first file")
check(e.o[599] == nil, "a highlight shown only under the mouse is not part of the map")
check(db.mapArt[9999] == nil, "a zone with no art is not noted")
-- Another character explored another area: both are kept.
explored[1429] = { { textureWidth = 50, textureHeight = 50, offsetX = 600, offsetY = 300, fileDataIDs = { 701 } } }
check(A.Read(1429) and db.mapArt[1429].o[501] and db.mapArt[1429].o[701], "areas explored by other characters stay")
check(A.Status():find("4 maps", 1, true) ~= nil, "the self-test line: " .. A.Status())
-- Bad answers from the game are not kept.
art[1500] = { layer = { layerWidth = "x" }, files = { 1 } }
check(A.Read(1500) == false and A.Read(nil) == false, "nonsense is refused")
art[1501] = { layer = art[1429].layer, files = { "nope" } }
check(A.Read(1501) == false and db.mapArt[1501] == nil, "file numbers must be numbers")

-- ----------------------------------------------------- world map pins
-- With no route from the app: the nodes recorded in the zone.
db.points = {
	{ map = 1429, x = 41.2, y = 65.3, name = "Peacebloom", kind = "herb" },
	{ map = 1429, x = 50, y = 50, name = "|cffff0000Copper|r", kind = "ore" },
	{ map = 1411, x = 10, y = 10, name = "Elsewhere", kind = "ore" },
}
local what = M.For(1429)
check(#what.points == 2 and not what.loop, "the zone's own nodes, no loop")
check(what.points[2].name == "||cffff0000Copper||r", "names are plain text")
WorldMapFrame.shown = true
hooks.OnShow()
check(M.shown == 2 and M.pins[1]:IsShown() and M.pins[2]:IsShown(), "drawn when the map opens")
check(math.abs(M.pins[1].px - 412) < 0.01 and math.abs(M.pins[1].py + 436.204) < 0.01, "at the node's place on the canvas: " .. tostring(M.pins[1].px) .. "," .. tostring(M.pins[1].py))
-- The app's route for the zone wins, with its loop.
AzerothCapitalAppData = { generated = mock.now, market = "eu/normal/alliance", prices = {}, routes = {
	{ zone = "Elwynn Forest", map = 1429, points = { { 10, 10, "A" }, { 20, 20, "B" }, { 30, 10, "C" } } },
} }
M.Refresh()
check(M.shown == 3 and M.lines[3] and M.lines[3]:IsShown() and not M.pins[4], "the route: three nodes and the loop between them")
check(M.pins[1].label.text == "1" and M.pins[3].label.text == "3", "numbered in the order to walk them")
-- Another zone on the map: its own nodes, the rest hidden.
shownMap = 1411
M.Refresh()
check(M.shown == 1 and M.pins[1]:IsShown() and not M.pins[2]:IsShown() and not M.lines[1]:IsShown(), "another zone: only its node")
-- Off.
ns.Command("pins")
check(not M.Enabled() and ns.Options.State("pins") == false, "/ac pins turns them off, as the options page shows")
M.Refresh()
ns.Command("pins")
check(M.Enabled(), "and on again")
WorldMapFrame.shown = false
M.Refresh()
check(true, "a closed map draws nothing")
check(#ns.MissingFiles() == 0, "every file loaded")

io.write(string.format("map tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
