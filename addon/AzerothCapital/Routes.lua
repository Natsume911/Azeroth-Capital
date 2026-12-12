-- Azeroth Capital — map points and farming routes.
--
-- `/ac mark NAME [kind]` records the current position for the desktop app.
-- Routes planned by the app (Data/AppData.lua) are shown with TomTom when
-- it is installed (all points at once), otherwise one point at a time with
-- the game's own map pin (C_Map user waypoint), advanced by `/ac route next`.

local _, ns = ...

local MAX_POINTS = 2000
local tomtomUIDs = {}
local active = nil -- { route = <route>, index = n }

local function playerPosition()
	if not (C_Map and C_Map.GetBestMapForUnit and C_Map.GetPlayerMapPosition) then return nil end
	local mapID = C_Map.GetBestMapForUnit("player")
	if not mapID then return nil end
	local pos = C_Map.GetPlayerMapPosition(mapID, "player")
	if not pos then return nil end -- not available inside instances
	local x, y = pos:GetXY()
	if not x or not y then return nil end
	local info = C_Map.GetMapInfo and C_Map.GetMapInfo(mapID)
	return mapID, x * 100, y * 100, info and info.name or "?"
end
ns.PlayerPosition = playerPosition

-- `quiet`: recorded by the addon itself (a node just gathered), no chat
-- line; a node already recorded within a few yards is not recorded again.
function ns.Mark(name, kind, quiet)
	name = (name or ""):gsub("^%s+", ""):gsub("%s+$", "")
	if name == "" or #name > 60 then
		if not quiet then ns.Print(ns.T("Uso: /ac mark NOME [tipo]", "Usage: /ac mark NAME [kind]")) end
		return false
	end
	local mapID, x, y, zone = playerPosition()
	if not mapID then
		if not quiet then ns.Print(ns.T("Posizione non disponibile qui.", "Position is not available here.")) end
		return false
	end
	local c = ns.Char()
	local points = ns.db.points
	if quiet then
		for _, p in ipairs(points) do
			if p.map == mapID and p.name == name and math.abs(p.x - x) < 0.6 and math.abs(p.y - y) < 0.6 then return false end
		end
	end
	if #points >= MAX_POINTS then table.remove(points, 1) end
	local at = ns.Now()
	points[#points + 1] = {
		id = (c and c.guid or "?") .. ":" .. at .. ":" .. (#points + 1),
		zone = zone,
		map = mapID,
		x = math.floor(x * 100 + 0.5) / 100,
		y = math.floor(y * 100 + 0.5) / 100,
		name = name,
		kind = kind or "manual",
		at = at,
		by = c and c.guid or nil,
	}
	if not quiet then
		ns.Print(string.format(ns.T("Segnato %s a %.1f, %.1f (%s).", "Marked %s at %.1f, %.1f (%s)."), name, x, y, zone))
	end
	return true
end

-- Gathering nodes recorded by themselves: when the loot window opens on a
-- game object (an herb, a vein, a fishing pool), what it gave says what
-- it was. Trade goods: 7/9 herbs, 7/7 metal and stone, 7/8 meat and fish.
local NODE_KIND = { [9] = "herb", [7] = "ore", [8] = "fish" }

function ns.RecordGathering()
	if not (GetNumLootItems and GetLootSlotLink and C_Item and C_Item.GetItemInfoInstant) then return false end
	if ns.db and ns.db.settings.autoNodes == false then return false end
	for slot = 1, GetNumLootItems() do
		local source = GetLootSourceInfo and GetLootSourceInfo(slot)
		local fromObject = type(source) == "string" and source:find("^GameObject") ~= nil
		local fishing = IsFishingLoot and IsFishingLoot()
		local link = GetLootSlotLink(slot)
		if link and (fromObject or fishing) then
			local _, _, _, _, _, classID, subclassID = C_Item.GetItemInfoInstant(link)
			local kind = classID == 7 and NODE_KIND[subclassID]
			if kind then
				local name = (C_Item.GetItemInfo and C_Item.GetItemInfo(link)) or link:match("%[(.-)%]")
				return ns.Mark(name, fishing and "fish" or kind, true)
			end
		end
	end
	return false
end

ns.On("LOOT_OPENED", function() ns.Safe(ns.RecordGathering) end)

local function routes()
	local d = ns.AppData()
	return d and type(d.routes) == "table" and d.routes or {}
end

local function findRoute(zone)
	local list = routes()
	if zone and zone ~= "" then
		local z = zone:lower()
		for _, r in ipairs(list) do
			if type(r.zone) == "string" and r.zone:lower():find(z, 1, true) then return r end
		end
		return nil
	end
	-- Default: the route of the zone the player is in.
	local mapID, _, _, current = playerPosition()
	for _, r in ipairs(list) do
		if (mapID and r.map == mapID) or r.zone == current then return r end
	end
	return list[1]
end

function ns.ClearRoute()
	if TomTom and TomTom.RemoveWaypoint then
		for _, uid in ipairs(tomtomUIDs) do pcall(TomTom.RemoveWaypoint, TomTom, uid) end
	end
	tomtomUIDs = {}
	if C_Map and C_Map.ClearUserWaypoint then pcall(C_Map.ClearUserWaypoint) end
	active = nil
end

local function pinPoint(route, index)
	local p = route.points[index]
	if not p or not route.map then return false end
	if C_Map and C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates then
		local point = UiMapPoint.CreateFromCoordinates(route.map, p[1] / 100, p[2] / 100)
		pcall(C_Map.SetUserWaypoint, point)
		if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then
			pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true)
		end
		ns.Print(string.format(ns.T("Punto %d/%d: %s (%.1f, %.1f)", "Point %d/%d: %s (%.1f, %.1f)"), index, #route.points, ns.Plain(p[3]), p[1], p[2]))
		return true
	end
	return false
end

-- Shows a route: every point in TomTom, or the first point as a map pin.
function ns.ShowRoute(zone)
	local route = findRoute(zone)
	if not route or type(route.points) ~= "table" or #route.points == 0 then
		if not ns.AppData() then
			ns.Print(ns.NeedsApp({ "I percorsi di raccolta", "Gathering routes" }, { "/ac mark segna un punto sulla mappa dove sei.", "/ac mark marks a point on the map where you stand." }))
		else
			ns.Print(ns.T("Nessun percorso: crealo nell'app (Mappe) ed esportalo, poi Sincronizza nel terminale.", "No route: plan one in the app (Maps), export it, then Sync in the terminal."))
		end
		return false
	end
	ns.ClearRoute()
	active = { route = route, index = 1 }
	if TomTom and TomTom.AddWaypoint and route.map then
		for i, p in ipairs(route.points) do
			local ok, uid = pcall(TomTom.AddWaypoint, TomTom, route.map, p[1] / 100, p[2] / 100, {
				title = string.format("%d. %s", i, ns.Plain(p[3])),
				persistent = false,
				minimap = true,
				world = true,
				from = "Azeroth Capital",
			})
			if ok and uid then tomtomUIDs[#tomtomUIDs + 1] = uid end
		end
		ns.Print(string.format(ns.T("%d punti aggiunti a TomTom (%s).", "%d points added to TomTom (%s)."), #tomtomUIDs, ns.Plain(tostring(route.zone))))
		return true
	end
	return pinPoint(route, 1)
end

function ns.NextPoint()
	if not active then
		return ns.ShowRoute(nil)
	end
	active.index = active.index % #active.route.points + 1
	if #tomtomUIDs > 0 and TomTom and TomTom.SetClosestWaypoint then
		pcall(TomTom.SetClosestWaypoint, TomTom)
		return true
	end
	return pinPoint(active.route, active.index)
end

function ns.ListRoutes()
	local list = routes()
	if #list == 0 then
		ns.Print(ns.AppData() and ns.T("Nessun percorso esportato dall'app.", "No routes exported by the app.") or ns.NeedsApp({ "I percorsi di raccolta", "Gathering routes" }, { "/ac mark segna un punto sulla mappa dove sei.", "/ac mark marks a point on the map where you stand." }))
		return
	end
	for _, r in ipairs(list) do
		ns.Print(string.format("%s — %d %s", ns.Plain(tostring(r.zone)), #(r.points or {}), ns.T("punti", "points")))
	end
end
