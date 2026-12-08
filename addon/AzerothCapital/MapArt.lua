-- Azeroth Capital — what each zone's map is made of, for the desktop app's
-- Maps page. The game's own map functions name the texture files of a
-- zone's art and of the areas this character has explored; the app reads
-- those files from the game installed on the computer and draws the real
-- map behind the points and the routes. Only numbers are kept here: sizes,
-- offsets and file numbers.

local _, ns = ...
local A = {}
ns.MapArt = A

local MAX_MAPS, MAX_FILES, MAX_OVERLAYS = 300, 64, 150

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
	local info = C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
	if type(info) == "table" and type(info.name) == "string" then e.n = info.name end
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

-- Every zone of the world, once a session: a few calls each.
function A.ReadAll()
	if not (C_Map and C_Map.GetMapChildrenInfo) then return 0 end
	local world = (C_Map.GetFallbackWorldMapID and C_Map.GetFallbackWorldMapID()) or 947
	local zone = (Enum and Enum.UIMapType and Enum.UIMapType.Zone) or 3
	local n = 0
	for _, m in ipairs(C_Map.GetMapChildrenInfo(world, zone, true) or {}) do
		if type(m) == "table" and A.Read(m.mapID) then n = n + 1 end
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
	return string.format("map art of %d zones, %d explored areas; API %s", n, overlays, (C_Map and C_Map.GetMapArtLayerTextures) and "present" or "missing")
end

ns.On("PLAYER_LOGIN", function()
	if C_Timer and C_Timer.After then
		C_Timer.After(8, function() ns.Safe(A.ReadAll) end)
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
