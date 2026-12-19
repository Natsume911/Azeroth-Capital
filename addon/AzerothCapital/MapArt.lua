-- Azeroth Capital — what each map is made of, for the desktop app's Maps
-- and Atlas pages: the world, the two continents and every zone. The
-- game's own map functions name the texture files of a map's art and of
-- the areas this character has explored; the app reads those files from
-- the game installed on the computer and draws the real map. With them,
-- what the game says of each zone: its parent map, its levels, its flight
-- points and its dungeon entrances (name and place on the map). Only
-- numbers and the game's own names are kept here.

local _, ns = ...
local A = {}
ns.MapArt = A

local MAX_MAPS, MAX_FILES, MAX_OVERLAYS = 300, 64, 150
local MAX_FLIGHTS, MAX_ENTRANCES, MAX_NAME = 40, 20, 60

local function store()
	ns.db.mapArt = type(ns.db.mapArt) == "table" and ns.db.mapArt or {}
	return ns.db.mapArt
end

local function count(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

local function numbers(list)
	local out = {}
	for i = 1, math.min(#list, MAX_FILES) do
		local v = tonumber(list[i])
		if not v then return nil end
		out[i] = v
	end
	return out
end

local function name(v)
	return type(v) == "string" and v ~= "" and v:sub(1, MAX_NAME) or nil
end

-- A position the game gives as a vector (0–1), in percent.
local function percent(pos)
	if type(pos) ~= "table" then return nil end
	local x, y = pos.x, pos.y
	if pos.GetXY then x, y = pos:GetXY() end
	x, y = tonumber(x), tonumber(y)
	if not (x and y) or x < 0 or x > 1 or y < 0 or y > 1 then return nil end
	return math.floor(x * 1000 + 0.5) / 10, math.floor(y * 1000 + 0.5) / 10
end

-- What the game says of a map besides its art: its parent and kind, the
-- levels it is for, its flight points and its dungeon entrances.
function A.Facts(mapID, e)
	local info = C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
	if type(info) == "table" then
		e.n = name(info.name) or e.n
		e.p = tonumber(info.parentMapID)
		e.ty = tonumber(info.mapType)
	end
	if C_Map.GetMapLevels then
		local lo, hi = C_Map.GetMapLevels(mapID)
		lo, hi = tonumber(lo), tonumber(hi)
		e.lv = (lo and hi and lo > 0 and hi >= lo) and { lo, hi } or nil
	end
	if C_TaxiMap and C_TaxiMap.GetTaxiNodesForMap then
		local fp = {}
		for _, node in ipairs(C_TaxiMap.GetTaxiNodesForMap(mapID) or {}) do
			local x, y = percent(type(node) == "table" and node.position)
			if x and name(node.name) and #fp < MAX_FLIGHTS then
				fp[#fp + 1] = { name(node.name), x, y, tonumber(node.faction) }
			end
		end
		e.fp = #fp > 0 and fp or nil
	end
	if C_EncounterJournal and C_EncounterJournal.GetDungeonEntrancesForMap then
		local de = {}
		for _, d in ipairs(C_EncounterJournal.GetDungeonEntrancesForMap(mapID) or {}) do
			local x, y = percent(type(d) == "table" and d.position)
			if x and name(d.name) and #de < MAX_ENTRANCES then de[#de + 1] = { name(d.name), x, y } end
		end
		e.de = #de > 0 and de or nil
	end
end

-- Reads a map: its art (the first layer) and the areas explored, added to
-- those other characters explored before. False when the game gives none.
function A.Read(mapID)
	mapID = tonumber(mapID)
	if not (mapID and C_Map and C_Map.GetMapArtLayers and C_Map.GetMapArtLayerTextures) then return false end
	local layers = C_Map.GetMapArtLayers(mapID)
	local l = type(layers) == "table" and layers[1]
	if type(l) ~= "table" or not tonumber(l.layerWidth) or not tonumber(l.tileWidth) then return false end
	local files = C_Map.GetMapArtLayerTextures(mapID, 1)
	local f = type(files) == "table" and #files > 0 and numbers(files)
	if not f then return false end
	local all = store()
	local e = all[mapID]
	if not e then
		if count(all) >= MAX_MAPS then return false end
		e = {}
		all[mapID] = e
	end
	ns.Safe(A.Facts, mapID, e)
	e.w, e.h, e.tw, e.th, e.f = tonumber(l.layerWidth), tonumber(l.layerHeight), tonumber(l.tileWidth), tonumber(l.tileHeight), f
	if C_MapExplorationInfo and C_MapExplorationInfo.GetExploredMapTextures then
		local explored = C_MapExplorationInfo.GetExploredMapTextures(mapID)
		e.o = type(e.o) == "table" and e.o or {}
		local n = count(e.o)
		for _, x in ipairs(type(explored) == "table" and explored or {}) do
			local ids = type(x) == "table" and type(x.fileDataIDs) == "table" and numbers(x.fileDataIDs)
			local key = ids and ids[1]
			-- Highlights shown only under the mouse are not part of the map.
			if key and not x.isShownByMouseOver and (e.o[key] or n < MAX_OVERLAYS) then
				if not e.o[key] then n = n + 1 end
				e.o[key] = { w = tonumber(x.textureWidth), h = tonumber(x.textureHeight), x = tonumber(x.offsetX), y = tonumber(x.offsetY), f = ids }
			end
		end
	end
	e.t = ns.Now()
	return true
end

-- The world, its continents and every zone, once a session: a few calls
-- each. `pause`, when given, is called after each map: at login the work
-- is spread over frames (ns.Later).
function A.ReadAll(pause)
	if not (C_Map and C_Map.GetMapChildrenInfo) then return 0 end
	local world = (C_Map.GetFallbackWorldMapID and C_Map.GetFallbackWorldMapID()) or 947
	local types = Enum and Enum.UIMapType or {}
	local n = 0
	if A.Read(world) then n = n + 1 end
	for _, m in ipairs(C_Map.GetMapChildrenInfo(world, types.Continent or 2, false) or {}) do
		if type(m) == "table" and A.Read(m.mapID) then n = n + 1 end
		if pause then pause() end
	end
	for _, m in ipairs(C_Map.GetMapChildrenInfo(world, types.Zone or 3, true) or {}) do
		if type(m) == "table" and A.Read(m.mapID) then n = n + 1 end
		if pause then pause() end
	end
	A.read = n
	return n
end

-- For /ac selftest.
function A.Status()
	local all = ns.db and ns.db.mapArt
	local n, overlays = 0, 0
	for _, e in pairs(type(all) == "table" and all or {}) do
		n = n + 1
		overlays = overlays + count(type(e.o) == "table" and e.o or {})
	end
	return string.format("map art of %d maps, %d explored areas; API %s", n, overlays, (C_Map and C_Map.GetMapArtLayerTextures) and "present" or "missing")
end

ns.On("PLAYER_LOGIN", function()
	if C_Timer and C_Timer.After and ns.Later then
		C_Timer.After(8, function() ns.Later("mapart", A.ReadAll) end)
	else
		ns.Safe(A.ReadAll)
	end
end)

-- A new area explored, or a new zone: the zone is read again.
local function current()
	local id = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	if id then A.Read(id) end
end
ns.On("MAP_EXPLORATION_UPDATED", function() ns.Debounce("mapart", 2, current) end)
ns.On("ZONE_CHANGED_NEW_AREA", function() ns.Debounce("mapart", 2, current) end)
