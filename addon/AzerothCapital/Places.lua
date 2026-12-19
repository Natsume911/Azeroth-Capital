-- Azeroth Capital — places, and the way there.
--
-- Where the trainers, merchants, auctioneers, bankers and mailboxes you
-- used stand: noted when their window opens (you stand beside them), for
-- every character of the account. With the rank trainers the path names
-- (RankGuide.where: their positions from public NPC pages), a click on a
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

-- Every place known: the ones noted, then the guide's (a trainer noted
-- by its id replaces the guide's line).
function P.All()
	local out, ids = {}, {}
	for _, p in pairs(store() or {}) do
		if type(p) == "table" and num(p.map) > 0 then
			out[#out + 1] = p
			if p.id then ids[p.id] = true end
		end
	end
	local g = ns.RankGuide and ns.RankGuide.where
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
-- when they were last used.
local function sortNear(list)
	local map, x, y
	if ns.PlayerPosition then map, x, y = ns.PlayerPosition() end
	local function d(p)
		if map and p.map == map then return ((num(p.x) - x) ^ 2 + (num(p.y) - y) ^ 2) ^ 0.5 end
		return nil
	end
	table.sort(list, function(a, b)
		local da, db = d(a), d(b)
		if da and db then return da < db end
		if da or db then return da ~= nil end
		return num(a.at) > num(b.at)
	end)
	return list
end

-- The places that answer `query`: a kind ("banca", "auction"…), else a
-- part of a name or zone. Nearer first.
function P.Find(query)
	query = type(query) == "string" and query:lower():gsub("^%s+", ""):gsub("%s+$", "") or ""
	if query == "" then return {} end
	local kind
	for k, words in pairs(KIND_WORDS) do
		for _, w in ipairs(words) do if w == query then kind = k end end
	end
	local out = {}
	for _, p in ipairs(P.All()) do
		if kind then
			if p.k == kind then out[#out + 1] = p end
		else
			local hay = ((p.n or "") .. " " .. (p.z or "") .. " " .. (p.area or "")):lower()
			if hay:find(query, 1, true) then out[#out + 1] = p end
		end
	end
	return sortNear(out)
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

-- The places noted on one map, for the world map's pins.
function P.OnMap(mapID)
	local out = {}
	for _, p in ipairs(P.All()) do
		if num(p.map) == num(mapID) and p.x then out[#out + 1] = p end
	end
	return out
end
