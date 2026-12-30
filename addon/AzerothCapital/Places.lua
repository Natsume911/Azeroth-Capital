-- Azeroth Capital — places, and the way there.
--
-- Where the trainers, merchants, auctioneers, bankers and mailboxes you
-- used stand: noted when their window opens (you stand beside them), for
-- every character of the account. With the rank trainers the path names
-- (RankGuide.where: their positions from public NPC pages) and the auction
-- houses (P.HOUSES), known before any was ever opened, a click on a
-- place puts a waypoint in TomTom with its arrow, or, without TomTom, the
-- game's own map pin. `/ac go <name, zone or kind>` finds one.

local _, ns = ...
local P = {}
ns.Places = P

local MAX_PLACES = 400
-- The words that ask for a kind of place (Italian and English; German,
-- French and Spanish too, the words the catalogues' messages offer).
local KIND_WORDS = {
	trainer = { "istruttore", "istruttori", "trainer", "trainers", "lehrer", "maître", "maitre", "instructor" },
	merchant = { "mercante", "mercanti", "venditore", "merchant", "merchants", "vendor", "händler", "haendler", "marchand", "marchands", "vendedor",
		"mercader" },
	auction = { "asta", "aste", "casa d'aste", "banditore", "ah", "auction", "auction house", "auctioneer", "auktionshaus", "auktion", "auktionator",
		"hv", "hôtel des ventes", "hotel des ventes", "enchères", "commissaire-priseur", "subasta", "casa de subastas", "subastador" },
	bank = { "banca", "banchiere", "bank", "banker", "bankier", "banque", "banquier", "banco", "banquero" },
	mail = { "posta", "cassetta", "buca", "mail", "mailbox", "post", "briefkasten", "courrier", "boîte aux lettres", "boite aux lettres", "correo",
		"buzón", "buzon" },
}
local KIND_NAMES = {
	trainer = { "istruttore", "trainer" }, merchant = { "mercante", "merchant" }, auction = { "casa d'aste", "auction house" },
	bank = { "banca", "bank" }, mail = { "cassetta della posta", "mailbox" },
}

local function num(v) return tonumber(v) or 0 end
local function round1(v) return math.floor(v * 10 + 0.5) / 10 end

local function store()
	if not ns.db then return nil end
	ns.db.places = type(ns.db.places) == "table" and ns.db.places or {}
	return ns.db.places
end

-- The NPC whose window is open: its creature id and name.
local function npc()
	local guid = UnitGUID and UnitGUID("npc")
	if type(guid) ~= "string" then return nil end
	local kind, _, _, _, _, id = strsplit("-", guid)
	if kind ~= "Creature" then return nil end
	return tonumber(id), UnitName and UnitName("npc")
end

-- Notes where a window of `kind` was opened: the NPC's place, or for a
-- mailbox (no NPC) the spot, a few yards wide.
function P.Note(kind)
	local list = store()
	if not (list and KIND_NAMES[kind] and ns.PlayerPosition) then return nil end
	local map, x, y, zone = ns.PlayerPosition()
	if not map then return nil end
	local id, name = npc()
	local key
	if id then
		key = "npc:" .. id
	elseif kind == "mail" then
		key = string.format("mail:%d:%d:%d", map, math.floor(x), math.floor(y))
	else
		return nil
	end
	local c = ns.Char()
	local place = {
		k = kind, n = type(name) == "string" and name:sub(1, 60) or nil, id = id,
		map = map, x = round1(x), y = round1(y), z = type(zone) == "string" and zone:sub(1, 60) or nil,
		f = c and c.faction or nil, at = ns.Now(),
	}
	if kind == "auction" and ns.CurrentHouse then place.h = ns.CurrentHouse() end
	list[key] = place
	-- The places used last are kept.
	local keys = {}
	for k, p in pairs(list) do keys[#keys + 1] = { k, type(p) == "table" and num(p.at) or 0 } end
	if #keys > MAX_PLACES then
		table.sort(keys, function(a, b) return a[2] < b[2] end)
		for i = 1, #keys - MAX_PLACES do list[keys[i][1]] = nil end
	end
	return place
end

for kind, event in pairs({ trainer = "TRAINER_SHOW", merchant = "MERCHANT_SHOW", auction = "AUCTION_HOUSE_SHOW", bank = "BANKFRAME_OPENED", mail = "MAIL_SHOW" }) do
	ns.On(event, function() P.Note(kind) end)
end

-- A rank trainer of the path, as the guide places it: { n, map, x, y, z,
-- area, id } (no map position when the guide has none).
local function guided(who)
	local g = ns.RankGuide and ns.RankGuide.where
	local w = type(g) == "table" and type(who) == "string" and g[who]
	if type(w) ~= "table" then return nil end
	return { n = who, id = w.id, map = w.map, x = w.x, y = w.y, z = w.zone, area = w.area, k = "trainer", guide = true }
end

-- The auction houses of the six capitals and of the three goblin towns (the
-- neutral one, Blackwater's): an auctioneer of each, where the world
-- catalogue's data has it (the same source and licence, World.lua W.CREDIT;
-- here because the way there is asked for before that catalogue is loaded).
-- { map (uiMapID), x, y in percent, the auctioneer's creature id, faction,
-- the place's name, the town in a zone }.
P.HOUSES = {
	{ 1453, 61.1, 71.2, 8719, "Alliance", "Stormwind City" },
	{ 1455, 24.4, 74.4, 8720, "Alliance", "Ironforge" },
	{ 1457, 56.4, 52.2, 8669, "Alliance", "Darnassus" },
	{ 1454, 55.6, 62.9, 8673, "Horde", "Orgrimmar" },
	{ 1456, 40.5, 52.5, 8674, "Horde", "Thunder Bluff" },
	{ 1458, 64.0, 52.2, 8721, "Horde", "Undercity" },
	{ 1434, 26.6, 76.4, 15681, "neutral", "Stranglethorn Vale", "Booty Bay" },
	{ 1446, 51.9, 29.6, 8661, "neutral", "Tanaris", "Gadgetzan" },
	{ 1452, 61.4, 37.2, 9857, "neutral", "Winterspring", "Everlook" },
}

-- A point of a map as the game places it in the world: the continent, and
-- its yards there; nil when this client does not say.
local function worldPoint(map, x, y)
	local V = CreateVector2D
	if not (V and C_Map and C_Map.GetWorldPosFromMapPos) then return nil end
	local ok, land, at = pcall(function() return C_Map.GetWorldPosFromMapPos(map, V(x / 100, y / 100)) end)
	if not (ok and land and type(at) == "table") then return nil end
	return land, num(at.x), num(at.y)
end

-- The auction houses this character can use, but those of a map in `seen`
-- (one was opened there): its faction's nearest first, the neutral one's
-- last (another market, with a higher cut). Never the other faction's.
local function houses(seen)
	local out = {}
	local mine = (UnitFactionGroup and UnitFactionGroup("player")) or ""
	local land, px, py
	if ns.PlayerPosition then
		local map, x, y = ns.PlayerPosition()
		if map then land, px, py = worldPoint(map, x, y) end
	end
	for i, h in ipairs(P.HOUSES) do
		local neutral = h[5] == "neutral"
		if (neutral or h[5] == mine) and not seen[h[1]] then
			local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(h[1])
			local p = { k = "auction", id = h[4], map = h[1], x = h[2], y = h[3], z = type(info) == "table" and type(info.name) == "string" and info.name or h[6], area = h[7],
				h = neutral and "neutral" or "faction", f = not neutral and h[5] or nil, shipped = true, far = 1e6 + i }
			if land then
				local there, x, y = worldPoint(p.map, p.x, p.y)
				if there == land then p.far = ((x - px) ^ 2 + (y - py) ^ 2) ^ 0.5 end
			end
			if neutral then p.far = p.far + 1e7 end
			out[#out + 1] = p
		end
	end
	return out
end

-- Every place known: the ones noted, then the guide's (a trainer noted
-- by its id replaces the guide's line) and the auction houses not opened
-- yet. `kind`: of that kind alone.
function P.All(kind)
	local out, ids, seen = {}, {}, {}
	for _, p in pairs(store() or {}) do
		if type(p) == "table" and num(p.map) > 0 then
			if not kind or p.k == kind then out[#out + 1] = p end
			if p.id then ids[p.id] = true end
			if p.k == "auction" then seen[p.map] = true end
		end
	end
	if not kind or kind == "auction" then
		for _, p in ipairs(houses(seen)) do out[#out + 1] = p end
	end
	local g = (not kind or kind == "trainer") and ns.RankGuide and ns.RankGuide.where
	for who in pairs(type(g) == "table" and g or {}) do
		local p = guided(who)
		if p and not (p.id and ids[p.id]) then out[#out + 1] = p end
	end
	return out
end

-- The place of an NPC by its name: where it was met, else the guide's.
-- The guide names it in English; met in an Italian client it may carry
-- another name, and its creature id says it is the same NPC.
function P.ByName(who)
	if type(who) ~= "string" or who == "" then return nil end
	local low = who:lower()
	for _, p in pairs(store() or {}) do
		if type(p) == "table" and type(p.n) == "string" and p.n:lower() == low then return p end
	end
	local g = guided(who)
	local met = g and g.id and (store() or {})["npc:" .. g.id]
	if type(met) == "table" and num(met.map) > 0 then
		local p = {}
		for k, v in pairs(met) do p[k] = v end
		p.area = p.area or g.area
		return p
	end
	return g
end

-- Nearer first: on the map you stand on by distance, then the others by
-- when they were last used, then the auction houses never opened (`far`),
-- the neutral one last wherever you stand: what sells there is another
-- market's. What only a character of the other faction (than `mine`) has
-- used comes after all that: a goblin's mailbox serves both, a Horde
-- camp's merchant does not.
local function sortNear(list, mine)
	local map, x, y
	if ns.PlayerPosition then map, x, y = ns.PlayerPosition() end
	local function d(p)
		if map and p.map == map and not (p.shipped and p.h == "neutral") then return ((num(p.x) - x) ^ 2 + (num(p.y) - y) ^ 2) ^ 0.5 end
		return nil
	end
	-- (Each place's own once, not at every comparison.)
	local theirs, away = {}, {}
	for _, p in ipairs(list) do
		theirs[p] = mine ~= "" and p.f ~= nil and p.f ~= mine and p.h ~= "neutral"
		away[p] = d(p)
	end
	table.sort(list, function(a, b)
		local ta, tb = theirs[a], theirs[b]
		if ta ~= tb then return tb end
		local da, db = away[a], away[b]
		if da and db then return da < db end
		if da or db then return da ~= nil end
		if a.far or b.far then return num(a.far) < num(b.far) end
		return num(a.at) > num(b.at)
	end)
	return list
end

-- The nearest of some places to buy at ({ map, x, y }, each usable): on the
-- map the character stands on by distance, else on the auction house's map
-- it goes to anyway, else in a zone near this one, else the first as they
-- come.
function P.Nearest(list)
	local map, x, y
	if ns.PlayerPosition then map, x, y = ns.PlayerPosition() end
	local house = ns.Session and ns.Session.PlaceFor and ns.Session.PlaceFor("auction")
	local near = list[2] and ns.World and ns.World.Near and ns.World.Near() or {}
	local best, least
	for i, p in ipairs(list) do
		local away
		if map and p.map == map then away = ((num(p.x) - num(x)) ^ 2 + (num(p.y) - num(y)) ^ 2) ^ 0.5
		elseif house and p.map == house.map then away = 1000 + ((num(p.x) - num(house.x)) ^ 2 + (num(p.y) - num(house.y)) ^ 2) ^ 0.5
		else away = (near[p.map] and 1500 or 2000) + i end
		if not best or away < least then best, least = p, away end
	end
	return best
end

-- Whether a character of `mine` can use a place: nothing in the other
-- faction's own land (its guards are there), nor its auction house. (The
-- places are the account's: another character noted them.)
local function usable(p, mine)
	if mine == "" then return true end
	if ns.World and ns.World.TheirLand and ns.World.TheirLand(num(p.map), mine) then return false end
	return not (p.k == "auction" and p.f and p.h ~= "neutral" and p.f ~= mine)
end

P.Usable = usable

-- The places of a kind this character can use, nearer first (asked again
-- and again by one list, H.Reach: found once for it; read only).
local function ofKind(kind)
	return ns.Once("places:" .. kind, function()
		local out = {}
		local mine = (UnitFactionGroup and UnitFactionGroup("player")) or ""
		for _, p in ipairs(P.All(kind)) do
			if usable(p, mine) then out[#out + 1] = p end
		end
		return sortNear(out, mine)
	end)
end

-- The places that answer `query`: a kind ("banca", "auction"…), of those
-- this character can use, else a part of a name or zone. Nearer first. Read
-- only.
local KIND_OF = {}
for k, words in pairs(KIND_WORDS) do
	for _, w in ipairs(words) do KIND_OF[w] = k end
end
function P.Find(query)
	query = type(query) == "string" and query:lower():gsub("^%s+", ""):gsub("%s+$", "") or ""
	if query == "" then return {} end
	if KIND_OF[query] then return ofKind(KIND_OF[query]) end
	local out = {}
	local mine = (UnitFactionGroup and UnitFactionGroup("player")) or ""
	for _, p in ipairs(P.All()) do
		local hay = ((p.n or "") .. " " .. (p.z or "") .. " " .. (p.area or "")):lower()
		if hay:find(query, 1, true) then out[#out + 1] = p end
	end
	return sortNear(out, mine)
end

-- What a place is, in words: "Kylanna Windwhisper (Feralas, 30.4, 42.8)".
function P.Describe(p)
	local what = p.n or (KIND_NAMES[p.k] and ns.T(KIND_NAMES[p.k][1], KIND_NAMES[p.k][2])) or "?"
	local where = p.z or ""
	if p.area and p.area ~= "" then where = where ~= "" and (where .. ", " .. p.area) or p.area end
	if num(p.map) > 0 and p.x then
		return string.format("%s (%s%.1f, %.1f)", ns.Plain(what), where ~= "" and (ns.Plain(where) .. ", ") or "", num(p.x), num(p.y))
	end
	return where ~= "" and string.format("%s (%s)", ns.Plain(what), ns.Plain(where)) or ns.Plain(what)
end

-- What a click on a place does, in a line for its tooltip.
function P.Hint(p)
	if num(p.map) <= 0 or not p.x then
		return string.format(ns.T("Dove: %s. La posizione si segna da sola quando ne apri la finestra.", "Where: %s. Its position is noted by itself when you open its window."), P.Describe(p))
	end
	if TomTom and TomTom.AddWaypoint then
		return string.format(ns.T("Clic: TomTom ti porta da %s.", "Click: TomTom takes you to %s."), P.Describe(p))
	end
	return string.format(ns.T("Clic: segna %s sulla mappa (con TomTom anche la freccia).", "Click: pins %s on the map (with TomTom, the arrow too)."), P.Describe(p))
end

local tomtomUID

-- The way to a place: a TomTom waypoint and its arrow (the one sent
-- before goes), else the game's map pin, tracked. Returns how: "tomtom",
-- "pin", or nil when the place has no position.
function P.Go(p)
	if type(p) ~= "table" or num(p.map) <= 0 or not p.x or not p.y then
		if type(p) == "table" then
			ns.Print(string.format(ns.T("%s: posizione non ancora nota. La segno appena ne apri la finestra.", "%s: position not known yet. It is noted as soon as you open its window."), P.Describe(p)))
		end
		return nil
	end
	-- (Asked for something else, a farm not reached yet is put aside.)
	if ns.Meter then ns.Meter.Went(p) end
	local title = ns.Plain(p.n or (KIND_NAMES[p.k] and ns.T(KIND_NAMES[p.k][1], KIND_NAMES[p.k][2])) or "Azeroth Capital")
	if TomTom and TomTom.AddWaypoint then
		if tomtomUID and TomTom.RemoveWaypoint then pcall(TomTom.RemoveWaypoint, TomTom, tomtomUID) end
		local ok, uid = pcall(TomTom.AddWaypoint, TomTom, p.map, num(p.x) / 100, num(p.y) / 100, {
			title = title, persistent = false, minimap = true, world = true, crazy = true, from = "Azeroth Capital",
		})
		if ok and uid then
			tomtomUID = uid
			ns.Print(string.format(ns.T("TomTom ti porta a %s.", "TomTom takes you to %s."), P.Describe(p)))
			return "tomtom"
		end
	end
	if C_Map and C_Map.SetUserWaypoint and UiMapPoint and UiMapPoint.CreateFromCoordinates then
		if C_Map.CanSetUserWaypointOnMap and not C_Map.CanSetUserWaypointOnMap(p.map) then return nil end
		local ok = pcall(C_Map.SetUserWaypoint, UiMapPoint.CreateFromCoordinates(p.map, num(p.x) / 100, num(p.y) / 100))
		if ok then
			if C_SuperTrack and C_SuperTrack.SetSuperTrackedUserWaypoint then pcall(C_SuperTrack.SetSuperTrackedUserWaypoint, true) end
			ns.Print(string.format(ns.T("Segnato sulla mappa: %s. Con TomTom avresti anche la freccia.", "Pinned on the map: %s. With TomTom you would get the arrow too."), P.Describe(p)))
			return "pin"
		end
	end
	return nil
end

-- The same way, with the world map opened on it (C_Map.OpenWorldMap: the
-- game opens its own map, and nothing of it is touched from here). In a
-- fight the way alone: the map covers the screen. Returns what P.Go does.
function P.Show(p)
	local how = P.Go(p)
	if type(p) ~= "table" or num(p.map) <= 0 or (ns.InCombat and ns.InCombat()) then return how end
	if C_Map and type(C_Map.OpenWorldMap) == "function" and pcall(C_Map.OpenWorldMap, p.map) then
		if ns.Terminal and ns.Terminal.UnderMap then ns.Terminal.UnderMap() end
		-- (The game's own mark shines on the map just opened.)
		if how == "pin" and EventRegistry and EventRegistry.TriggerEvent and C_Timer and C_Timer.After then
			C_Timer.After(0.3, function() pcall(EventRegistry.TriggerEvent, EventRegistry, "MapCanvas.PingWaypointLocation") end)
		end
		return how or "map"
	end
	return how
end

-- Of a rank step's places ({ faction, who, zone, area }), the one for this
-- character: its faction's or anyone's, one with a position first.
function P.ForRank(places)
	local mine = ((UnitFactionGroup and UnitFactionGroup("player")) or ""):lower()
	local best
	for _, pl in ipairs(type(places) == "table" and places or {}) do
		local faction = type(pl) == "table" and tostring(pl[1] or "both"):lower() or ""
		if faction == "both" or faction == mine then
			local p = { n = pl[2], z = pl[3], area = pl[4], k = "trainer" }
			for k, v in pairs(P.ByName(pl[2]) or {}) do p[k] = v end
			p.area = p.area or pl[4]
			if num(p.map) > 0 then return p end
			best = best or p
		end
	end
	return best
end

-- /ac go <query>: the nearest place that answers, on its way.
function P.Command(query)
	local found = P.Find(query)
	if #found == 0 then
		ns.Print(string.format(ns.T("Nessun luogo per «%s». Prova un nome, una zona o: banca, posta, asta, mercante, istruttore. I luoghi si segnano da soli quando ne apri la finestra.",
			"No place for “%s”. Try a name, a zone or: bank, mail, auction, merchant, trainer. Places are noted by themselves when you open their window."), ns.Plain(query or "")))
		return nil
	end
	return P.Go(found[1])
end

-- The way to the merchant nearest to the character.
function P.Seller()
	local spot = ns.Home and ns.Home.Merchant()
	if spot then return P.Go(spot) end
	return P.Command(ns.T("mercante", "merchant"))
end

-- The places noted on one map, for the world map's pins.
function P.OnMap(mapID)
	local out = {}
	for _, p in ipairs(P.All()) do
		if num(p.map) == num(mapID) and p.x then out[#out + 1] = p end
	end
	return out
end
