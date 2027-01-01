-- Azeroth Capital — the world catalogue, without the app: where an item is
-- sold or drops, what a kill is worth at this house's prices, where to farm
-- at the character's level.
--
-- The catalogue is a second addon, AzerothCapital_World (LoadOnDemand,
-- shipped in the same zip): what players' games recorded on Forever, from
-- the EG Link output data set of Efficient Games (CC BY 4.0), selected and
-- merged across the game's builds by scripts/build-world-pack.py. It loads
-- the first time something here needs it, out of combat, and never again
-- after a failure until the next /reload.
--
--   Item tooltip  with Shift: «Dove trovarlo», the cheapest merchant of the
--                 character's side and the best place it drops (its chance
--                 by the shared rule, or the counts when they are few).
--   Unit tooltip  a creature in the open world: «Vale circa 12s a
--                 uccisione (su 140 uccisioni)», at this house's prices,
--                 and «(tu: 12 uccisioni)» when the player has its own.
--   /ac farm      the best spots for the character's level in this zone
--                 and the nearby ones (when they have few: in the rest of
--                 the world within its reach, this continent first), with
--                 the way there (ns.Places) and the gold an hour each
--                 makes: from the player's own sessions on it («il tuo
--                 ritmo qui: 46 uccisioni l'ora, su 2 sessioni: circa 6g
--                 38s l'ora»), else at its pace on other spots, else
--                 arithmetic said as such («a 60 uccisioni l'ora: circa 1g
--                 20s»).
--   Resale.lua    the catalogue's merchants join the merchants seen,
--                 marked «non ancora incontrato».
--
-- The rules are the engine's (capital-core world.rs `drop_chance`,
-- `farm_value`, `shrunk_worth` and `order_spots`, session.rs
-- `gold_per_hour` and `loot_value`), checked on the shared cases of
-- fixtures/parity.lua (`world_chance`, `farm_value`, `farm_worth`,
-- `farm_order`, `farm_hour`). What a player's own sessions did not measure
-- is never said as if it were: a row says where its gold an hour comes
-- from (`basis`), and the goal's odds count only what was measured.
--
-- What a spot is worth is always said at the house of the character's own
-- faction, where its loot is sold, wherever it stands.

local _, ns = ...
local W = {}
ns.World = W
local N = ns.Native

W.ADDON = "AzerothCapital_World"
W.FORMAT = 1
-- The 90 % interval's z (world_chance).
W.Z = 1.645
-- Corpses looked at solo that the share with loot needs (world_chance).
W.MIN_LOOKED = 10
-- Loot windows a source needs before its tooltip says what a kill is
-- worth, and before it is a spot to farm (world.rs MIN_FARM_WINDOWS, the
-- pack's and the site's).
W.MIN_TOOLTIP, W.MIN_FARM = 10, 10
-- Loot windows of its level's average that a creature's own worth is
-- weighed with (world.rs PRIOR_WINDOWS): the best of many spots seen a few
-- times is mostly the luckiest, and would pay about half of what it says.
W.PRIOR = 30
-- The creatures to farm: the highest level at most 2 over the character's
-- and at most 15 under it (a lower one is listed when it pays more);
-- elites and rares are left out. With fewer than W.TOP spots nearby of
-- W.OWN levels under it or more, the rest of the world is looked at.
W.BELOW, W.ABOVE, W.OWN = 15, 2, 5
W.TOP = 5
-- The minutes to a zone that is not near: on this continent (a flight),
-- on the other one (a boat, then a flight); counted in a spot's order
-- over a stretch of farming of W.BLOCK minutes.
W.WAY = { same = 10, other = 20 }
W.BLOCK = 30
-- The kills, gatherings and casts an hour of the arithmetic said as such
-- where nobody measured any («a 60 uccisioni l'ora»), and its range: from
-- two thirds to one and a half times (kills: 40 to 90). Conventions, not
-- measures; the paces the players who share their results measured
-- (AzerothCapitalWorldPace, beside the starting prices) win.
W.TYPICAL = { c = 60, o = 30, f = 90 }
W.TYPICAL_LOW, W.TYPICAL_HIGH = 2 / 3, 1.5
-- How much of an hour's gold counts in the order, by where it comes from,
-- and how near two spots' figures are to be of like value (then the lower
-- creatures come first).
W.SURE = { here = 1, yours = 0.8, typical = 2 / 3 }
W.LIKE = 0.1
W.CREDIT = { "Dati del mondo: Efficient Games (CC BY 4.0), selezionati e uniti tra le build del gioco",
	"World data: Efficient Games (CC BY 4.0), selected and merged across game builds" }

local function T(it, en) return ns.T(it, en) end
-- A text in the language asked ("it", "en"), else the addon's.
local function TL(lang, it, en)
	if lang == "it" then return it end
	if lang == "en" then return en end
	return ns.T(it, en)
end
local function num(v) return tonumber(v) or 0 end
local floor = math.floor
local GOLD, GREY, BLUE = "|cffd9b866", "|cff888888", "|cff66bbff"
local SIDES = { [1] = "Alliance", [2] = "Horde" }

-- ------------------------------------------------------------ the rules

-- The share of corpses with loot: (looked − empty) / looked over the
-- corpses looked at solo, with at least MIN_LOOKED of them; else 1.
function W.Looted(looked, empty)
	looked = num(looked)
	if looked >= W.MIN_LOOKED then return math.max(0, looked - num(empty)) / looked end
	return 1
end

-- The chance a kill (or an opening) gives the item, and whether it is
-- sure enough to show as a percentage: the Wilson 90 % interval of
-- min(drops, windows) / windows narrower than half of it.
function W.Chance(drops, windows, looked, empty)
	drops, windows = num(drops), num(windows)
	if windows <= 0 or drops < 0 then return nil, false end
	local chance = W.Looted(looked, empty) * drops / windows
	local p = math.min(drops, windows) / windows
	local z2 = W.Z * W.Z
	local half = W.Z * math.sqrt(p * (1 - p) / windows + z2 / (4 * windows * windows)) / (1 + z2 / windows)
	return chance, 4 * half < p
end

-- «48%», «<1%», or «visto cadere 2 volte su 5» / «seen dropping 2 times
-- in 5» (`lang`: "it", "en", else the addon's).
function W.ChanceText(drops, windows, looked, empty, lang)
	local chance, shown = W.Chance(drops, windows, looked, empty)
	if not chance then return nil end
	if shown then
		local pct = math.min(100, floor(chance * 100 + 0.5))
		if pct == 0 then return "<1%" end
		return pct .. "%"
	end
	drops, windows = num(drops), num(windows)
	if drops == 1 then return string.format(TL(lang, "visto cadere 1 volta su %d", "seen dropping once in %d"), windows) end
	return string.format(TL(lang, "visto cadere %d volte su %d", "seen dropping %d times in %d"), drops, windows)
end

-- What a kill (or an opening) of a source is worth, the engine's
-- `farm_value`: `s` = { cut (basis points), max_share, windows, looked,
-- empty, copper (a window, on average), items = { { q, ask, sold, vendor,
-- lost, bound, quest } } }. Each item comes looted × q / windows units a
-- kill at the better of the auction house (its price less the cut, less
-- the deposits expected to be lost; not when the house sells none, nor
-- for a bound item) and a merchant (a merchant on a tie), never under 0;
-- a quest item 0; no price at all: not counted. An item sold at auction
-- with known sales takes max(1, ⌊sold × max_share⌋) units a day: past
-- `cap_kills` kills a day it is worth its merchant's price (`after_cap`).
-- Returns { values, per_kill, cap_kills, after_cap, unpriced }.
function W.FarmValue(s)
	local windows = num(s.windows)
	local looted = W.Looted(s.looked, s.empty)
	local cut, share = num(s.cut), num(s.max_share)
	local out = { values = {}, unpriced = 0 }
	if windows <= 0 then
		out.per_kill = 0
		return out
	end
	local total, after, capped, least = 0, 0, false, nil
	for _, it in ipairs(s.items or {}) do
		local units = looted * num(it.q) / windows
		local ask, vendor, sold = tonumber(it.ask), tonumber(it.vendor), tonumber(it.sold)
		if it.quest then
			out.values[#out.values + 1] = 0
		elseif ask == nil and vendor == nil then
			out.unpriced = out.unpriced + 1
		else
			local auction
			if ask and not it.bound and sold ~= 0 then auction = ask - floor(ask * cut / 10000) - num(it.lost) end
			local value, atAuction = vendor, false
			if auction and auction > (vendor or -math.huge) then value, atAuction = auction, true end
			value = math.max(0, value or 0)
			out.values[#out.values + 1] = value
			total = total + units * value
			if atAuction and sold ~= nil and units > 0 then
				capped = true
				local kills = math.max(1, floor(sold * share)) / units
				if not least or kills < least then least = kills end
				after = after + units * math.max(0, vendor or 0)
			else
				after = after + units * value
			end
		end
	end
	local coins = looted * num(s.copper)
	out.per_kill = floor(total + coins + 0.5)
	if capped then
		out.cap_kills = floor(least + 1e-9)
		out.after_cap = floor(after + coins + 0.5)
	end
	return out
end

-- What a session's loot is worth (capital-core session.rs `loot_value`):
-- `s` = { cut, max_share, coins, loot = { { units, ask, sold, vendor,
-- lost, bound, quest } } }. Each item's units at the one valuation of
-- W.FarmValue; of an item valued at auction whose sales a day are known,
-- the units past max(1, ⌊sold × max_share⌋) at its merchant's price (or
-- nothing); plus the coins, rounded once. Returns the value and the items
-- with no price (not counted).
function W.SessionLoot(s)
	local cut, share = num(s.cut), num(s.max_share)
	local total, unpriced = 0, 0
	for _, it in ipairs(s.loot or {}) do
		local units = num(it.units)
		local ask, vendor, sold = tonumber(it.ask), tonumber(it.vendor), tonumber(it.sold)
		-- A quest item is worth nothing.
		if not it.quest and ask == nil and vendor == nil then
			unpriced = unpriced + 1
		elseif not it.quest then
			local auction
			if ask and not it.bound and sold ~= 0 then auction = ask - floor(ask * cut / 10000) - num(it.lost) end
			local value, atAuction = vendor, false
			if auction and auction > (vendor or -math.huge) then value, atAuction = auction, true end
			value = math.max(0, value or 0)
			if atAuction and sold ~= nil and sold > 0 and units > 0 then
				local over = math.max(0, units - math.max(1, floor(sold * share)))
				total = total + (units - over) * value + over * math.max(0, vendor or 0)
			else
				total = total + units * value
			end
		end
	end
	return floor(total + math.max(0, num(s.coins)) + 0.5), unpriced
end

-- A creature's band of levels, by its highest: 38 is 35 (35 to 39).
function W.Band(level) return floor(num(level) / 5) * 5 end

-- What a kill is shown as worth (world.rs `shrunk_worth`): its own worth
-- `own` over `windows` loot windows, weighed with W.PRIOR windows of the
-- `average` of its level (W.LevelAverage); its own where there is none.
function W.Shrink(own, windows, average)
	own, windows = num(own), math.max(0, num(windows))
	if not average then return own end
	return floor((windows * own + W.PRIOR * average) / (windows + W.PRIOR) + 0.5)
end

-- The average worth of a kill over `list` ({ own, windows }), each by its
-- windows (world.rs `level_average`); nil without any.
function W.LevelAverage(list)
	local sum, n = 0, 0
	for _, e in ipairs(list or {}) do sum, n = sum + num(e[1]) * num(e[2]), n + num(e[2]) end
	if n <= 0 then return nil end
	return sum / n
end

-- The order of spots (world.rs `order_spots`): `rows` = { { rate, level
-- (nil: a node, a fishing spot), key } }. The best rate first; among
-- those within W.LIKE of the best of them the lower level first, a row
-- without one as of the character's `level`. Returns the indices.
function W.Order(rows, level)
	local by = {}
	for i = 1, #rows do by[i] = i end
	table.sort(by, function(a, b)
		if rows[a].rate ~= rows[b].rate then return rows[a].rate > rows[b].rate end
		return tostring(rows[a].key) < tostring(rows[b].key)
	end)
	local place, out, i = {}, {}, 1
	for k, r in ipairs(by) do place[r] = k end
	while i <= #by do
		local least, run = rows[by[i]].rate * (1 - W.LIKE), {}
		while i <= #by and (#run == 0 or rows[by[i]].rate >= least) do
			run[#run + 1] = by[i]
			i = i + 1
		end
		table.sort(run, function(a, b)
			local la, lb = tonumber(rows[a].level) or num(level), tonumber(rows[b].level) or num(level)
			if la ~= lb then return la < lb end
			return place[a] < place[b]
		end)
		for _, r in ipairs(run) do out[#out + 1] = r end
	end
	return out
end

-- ---------------------------------------------------------- the pack

local data, index
W.state = nil -- nil (not asked yet), "loaded" or why it is not

-- Whether `d` has the pack's shape.
function W.Valid(d)
	if type(d) ~= "table" or d.format ~= W.FORMAT then return false end
	for _, k in ipairs({ "V", "T", "W", "S", "F", "D", "Z" }) do
		if type(d[k]) ~= "table" then return false end
	end
	return true
end

-- The pack's addon in the game's own list: { name, index, loadable,
-- reason, by } (asked by its name, else found going through the list by
-- index, as a client may answer only that way), nil when the list does
-- not hold it. The name is compared without case.
function W.Lookup()
	local A = C_AddOns
	local get = (A and A.GetAddOnInfo) or GetAddOnInfo
	if type(get) ~= "function" then return nil end
	local ok, name, _, _, loadable, reason = pcall(get, W.ADDON)
	if ok and type(name) == "string" and reason ~= "MISSING" then
		return { name = name, loadable = loadable, reason = reason, by = "name" }
	end
	local num = (A and A.GetNumAddOns) or GetNumAddOns
	local okn, n = false, 0
	if type(num) == "function" then okn, n = pcall(num) end
	local want = string.lower(W.ADDON)
	for i = 1, math.min(okn and tonumber(n) or 0, 2000) do
		local oki, nm, _, _, ld, rs = pcall(get, i)
		if oki and type(nm) == "string" and string.lower(nm) == want then
			return { name = nm, index = i, loadable = ld, reason = rs, by = "index" }
		end
	end
	return nil
end

-- Whether the pack's addon is installed and enabled: "installed",
-- "absent", "disabled" or "unreadable" (this client cannot load one).
function W.Installed()
	local A = C_AddOns
	local load = (A and A.LoadAddOn) or LoadAddOn
	if type(load) ~= "function" then return "unreadable" end
	local get = (A and A.GetAddOnInfo) or GetAddOnInfo
	if type(get) ~= "function" then return "installed" end
	local found = W.Lookup()
	if not found then return "absent" end
	if found.reason == "DISABLED" then return "disabled" end
	return "installed"
end

-- What the game answered about the pack, for the self-test's notes: the
-- answer by name, the addons of the list whose name holds "azeroth", and
-- the last load.
function W.Probe()
	local A = C_AddOns
	local get = (A and A.GetAddOnInfo) or GetAddOnInfo
	local num = (A and A.GetNumAddOns) or GetNumAddOns
	local parts = {}
	if type(get) == "function" then
		local ok, name, _, _, loadable, reason = pcall(get, W.ADDON)
		parts[#parts + 1] = string.format("by name: %s", ok and string.format("%s, loadable %s, reason %s", tostring(name), tostring(loadable), tostring(reason)) or "error")
	end
	if type(get) == "function" and type(num) == "function" then
		local okn, n = pcall(num)
		local names = {}
		for i = 1, math.min(okn and tonumber(n) or 0, 2000) do
			local oki, nm, _, _, _, rs = pcall(get, i)
			if oki and type(nm) == "string" and string.find(string.lower(nm), "azeroth", 1, true) then
				names[#names + 1] = string.format("%d %s%s", i, nm, rs and (" (" .. tostring(rs) .. ")") or "")
			end
		end
		parts[#parts + 1] = string.format("list: %s addons, %s", okn and tostring(n) or "?", #names > 0 and table.concat(names, ", ") or "none named azeroth")
	end
	local last = W.lastLoad
	if last then
		parts[#parts + 1] = string.format("last load: %s %s %s", tostring(last.ok), tostring(last.loaded), tostring(last.reason))
	end
	return table.concat(parts, "; ")
end

-- The item a source gives most of (D's list: item, drops, units).
local function mainItem(list)
	local best, most
	for k = 1, #(list or {}) - 2, 3 do
		if not most or num(list[k + 2]) > most then best, most = list[k], num(list[k + 2]) end
	end
	return best
end

-- A gathering node's key by the item it gives most of (`h2447`, `m2770`,
-- Sessions.lua's where the client does not name the node); nil for
-- another source.
local function nodeKey(d, key, s)
	local prefix = key:sub(1, 1) == "o" and ((num(s[15]) == 1 and "h") or (num(s[15]) == 2 and "m")) or nil
	local main = prefix and mainItem(d.D[key])
	return main and (prefix .. main) or nil
end

local function indexOf(d)
	local byItem, bands, nodes, land = {}, {}, {}, {}
	for npc, m in pairs(d.V) do
		local goods = type(m) == "table" and m[7]
		if type(goods) == "table" then
			for k = 1, #goods - 3, 4 do
				local item = goods[k]
				byItem[item] = byItem[item] or {}
				table.insert(byItem[item], { npc, k })
			end
		end
	end
	-- The creatures of each band of levels (elites and rares left out), and
	-- the nodes by what they give most of, the ones seen most first.
	for key, s in pairs(d.W) do
		if type(s) == "table" and num(s[7]) >= W.MIN_FARM then
			if key:sub(1, 1) == "c" and num(s[14]) == 0 and num(s[6]) > 0 then
				local b = W.Band(s[6])
				bands[b] = bands[b] or {}
				table.insert(bands[b], key)
			end
			local node = nodeKey(d, key, s)
			local was = node and nodes[node]
			if node and (not was or num(s[7]) > num(d.W[was][7]) or (num(s[7]) == num(d.W[was][7]) and key < was)) then nodes[node] = key end
		end
	end
	for _, list in pairs(bands) do table.sort(list) end
	-- The zones joined by their nearest ones: a continent each, where the
	-- client does not say.
	local function join(m, id)
		if land[m] then return end
		land[m] = id
		for _, near in ipairs(d.Z[m] or {}) do join(near, id) end
		for from, list in pairs(d.Z) do
			for _, near in ipairs(list) do if near == m then join(from, id) end end
		end
	end
	for m in pairs(d.Z) do join(m, m) end
	return { byItem = byItem, bands = bands, nodes = nodes, land = land }
end

-- The pack, loaded now if needed (never in combat); nil when it cannot be.
function W.Ensure()
	if data then return data end
	if W.state and W.state ~= "combat" then return nil end
	if ns.InCombat() then
		W.state = "combat"
		return nil
	end
	local d = AzerothCapitalWorldData
	if d == nil then
		local state = W.Installed()
		if state ~= "installed" then
			W.state = state
			return nil
		end
		local load = (C_AddOns and C_AddOns.LoadAddOn) or LoadAddOn
		local ok, loaded, reason = pcall(load, W.ADDON)
		if not (ok and loaded) then
			-- Found in the list by its index: loaded by it.
			local found = W.Lookup()
			if found and found.index then ok, loaded, reason = pcall(load, found.index) end
		end
		W.lastLoad = { ok = ok, loaded = loaded, reason = reason }
		if not (ok and loaded) then
			W.state = ok and string.lower(tostring(reason or "absent")) or "error"
			return nil
		end
		d = AzerothCapitalWorldData
	end
	if not W.Valid(d) then
		W.state = "invalid"
		return nil
	end
	-- (Darnassus is reached from Teldrassil alone: a pack that knows no zone
	-- beside it, and so nothing to do near it, is told.)
	if d.Z[1438] and not d.Z[1457] then d.Z[1457] = { 1438 } end
	data, index = d, indexOf(d)
	W.state = "loaded"
	-- (The welcome, when it is on screen: its goal's first step has a place
	-- now. Home.lua draws the other pages again.)
	if ns.Welcome and ns.Welcome.RefreshSoon then ns.Welcome.RefreshSoon() end
	return data
end

function W.Loaded() return data ~= nil end

-- For the tests: forget the pack (the next use loads it again).
function W.Reset()
	data, index, W.state, W.lastLoad = nil, nil, nil, nil
	W.cache, W.lists = {}, {}
end

-- Why the catalogue is not there, in a sentence (`s`: the state, else the
-- last load's).
function W.Why(s)
	s = s or W.state
	if s == "combat" then return T("Il catalogo del mondo si carica fuori dal combattimento.", "The world catalogue loads out of combat.") end
	if s == "disabled" then return T("Il catalogo del mondo (Azeroth Capital - World) è disattivato nell'elenco degli addon: attivalo e ricarica.", "The world catalogue (Azeroth Capital - World) is disabled in the addon list: enable it and reload.") end
	-- The game lists the addon folders only when it starts: a folder added
	-- while it runs reads as missing until then.
	if s == "absent" or s == "missing" then return T("Manca il catalogo del mondo (la cartella AzerothCapital_World). Se l'addon è appena stato installato o aggiornato, chiudi e riapri WoW: il gioco vede le cartelle nuove solo all'avvio, /reload non basta. Se manca ancora, reinstalla l'addon con la cartella AzerothCapital_World.", "The world catalogue is missing (the AzerothCapital_World folder). If the addon was just installed or updated, quit and restart WoW: the game sees new folders only when it starts, /reload is not enough. If it is still missing, reinstall the addon with the AzerothCapital_World folder.") end
	if s == "invalid" then return T("Il catalogo del mondo non si legge: reinstalla l'addon.", "The world catalogue cannot be read: reinstall the addon.") end
	return T("Il catalogo del mondo non si è caricato su questo client.", "The world catalogue did not load on this client.")
end

-- --------------------------------------------------------- the places

local function zoneName(map)
	local info = map and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(map)
	return type(info) == "table" and type(info.name) == "string" and info.name or nil
end
W.ZoneName = zoneName

-- A place for ns.Places from a catalogue row (x, y: 0–1000).
local function place(name, map, x, y, kind)
	if num(map) <= 0 then return nil end
	return { n = (type(name) == "string" and name ~= "") and ns.Plain(name) or nil, map = map, x = num(x) / 10, y = num(y) / 10, z = zoneName(map), k = kind }
end
W.Place = place

-- Where one goes into each dungeon and raid, by its own map's number:
-- { zone's map, x, y (0–1000), its name in English }. The catalogue says
-- in which one a creature lives, not where its door is: these are the
-- points that public maps of the game agree on (two of them within a few
-- steps, the door in the open where they tell it from the portal inside;
-- the way into the Barrow Deeps from Winterspring, by one alone).
W.DOORS = {
	[33] = { 1421, 446, 678, "Shadowfang Keep" }, [34] = { 1453, 503, 660, "The Stockade" }, [36] = { 1436, 428, 713, "The Deadmines" },
	[43] = { 1413, 464, 356, "Wailing Caverns" }, [47] = { 1413, 423, 898, "Razorfen Kraul" }, [48] = { 1440, 144, 142, "Blackfathom Deeps" },
	[70] = { 1418, 442, 122, "Uldaman" }, [90] = { 1426, 240, 400, "Gnomeregan" }, [109] = { 1435, 700, 527, "Sunken Temple" },
	[129] = { 1413, 509, 929, "Razorfen Downs" }, [189] = { 1420, 848, 312, "Scarlet Monastery" }, [209] = { 1446, 387, 197, "Zul'Farrak" },
	[229] = { 1428, 331, 251, "Blackrock Spire" }, [230] = { 1427, 274, 725, "Blackrock Depths" }, [249] = { 1445, 523, 761, "Onyxia's Lair" },
	[289] = { 1422, 695, 733, "Scholomance" }, [329] = { 1423, 265, 104, "Stratholme" }, [349] = { 1443, 291, 627, "Maraudon" },
	[389] = { 1454, 531, 488, "Ragefire Chasm" }, [409] = { 1428, 262, 247, "Molten Core" }, [429] = { 1444, 649, 294, "Dire Maul" },
	[2959] = { 1416, 84, 604, "City of Dalaran" }, [2970] = { 1434, 215, 278, "The Drowned City" }, [2974] = { 1447, 389, 333, "Blackmaw Hold" },
	[2981] = { 2482, 870, 325, "Hyjal Summit" }, [2994] = { 1445, 752, 143, "Alcaz Prison" }, [2998] = { 1437, 478, 563, "Excavation Site" },
	[2999] = { 1420, 640, 688, "Ruins of Lordaeron" }, [3001] = { 1449, 505, 65, "The Shaper's Terrace" }, [3039] = { 2548, 382, 382, "Krol'dok Stronghold" },
	[3052] = { 1452, 497, 472, "The Barrow Deeps" }, [3065] = { 1455, 428, 535, "The Hall of Thanes" },
}

-- A dungeon's or raid's name: the game's own, in its language. A client
-- that does not take the number answers with the zone the character stands
-- in: the name in English then. nil for a number nobody knows.
function W.Dungeon(map)
	map = num(map)
	if map <= 0 then return nil end
	local d = W.DOORS[map]
	if type(GetRealZoneText) == "function" then
		local ok, name = pcall(GetRealZoneText, map)
		if ok and type(name) == "string" and name ~= "" then
			local inside = type(GetInstanceInfo) == "function" and select(8, GetInstanceInfo()) == map
			if inside or name ~= GetRealZoneText() then return ns.Plain(name) end
		end
	end
	return d and d[4] or nil
end

-- The way into it, as a place for ns.Places. nil when its door is not known.
function W.Door(map)
	local d = W.DOORS[num(map)]
	return d and place(W.Dungeon(map), d[1], d[2], d[3], "door") or nil
end

local function mySide()
	return UnitFactionGroup and UnitFactionGroup("player") or nil
end

local function usable(side, mine)
	local s = SIDES[num(side)]
	return s == nil or mine == nil or s == mine
end

-- ------------------------------------------------------------ merchants

local function clientBuild() return ns.ClientBuild and ns.ClientBuild() or nil end
local function holds(b, newest)
	return not (ns.Resale and ns.Resale.Holds) or ns.Resale.Holds(b, newest)
end
-- Seen under an earlier build than the newest known (it may still hold:
-- the same game version), said beside the price.
local function older(b, newest)
	local R = ns.Resale
	if not (R and R.CompareBuilds) or type(b) ~= "string" or type(newest) ~= "string" or b == "" or newest == "" then return false end
	return R.CompareBuilds(b, newest) < 0
end

-- The merchants that sell an item, the cheapest a unit first: the ones
-- this account saw (their prices win), and the catalogue's others, of
-- the character's side or either. Each { npc, name, cost, stack, limit,
-- unit, holds, place, seen }; an offer of an older build than the newest
-- known no longer `holds` (prices change with hotfixes), and comes after.
function W.Merchants(itemID)
	local out, mine = {}, mySide()
	local seen = ns.db and type(ns.db.merchants) == "table" and ns.db.merchants or {}
	local newest = clientBuild()
	for npc, m in pairs(seen) do
		if type(m) == "table" and usable(m.faction == "Alliance" and 1 or (m.faction == "Horde" and 2 or 0), mine) then
			for _, e in ipairs(type(m.items) == "table" and m.items or {}) do
				if type(e) == "table" and e.i == itemID and tonumber(e.p) and not e.f then
					local p = ns.db.places and ns.db.places["npc:" .. tostring(npc)]
					local stack = math.max(1, num(e.n))
					out[#out + 1] = { npc = tonumber(npc), name = ns.Plain(m.name or "?"), cost = num(e.p), stack = stack, limit = tonumber(e.a),
						unit = num(e.p) / stack, holds = holds(m.b, newest), older = older(m.b, newest), place = type(p) == "table" and p or nil, seen = true }
				end
			end
		end
	end
	local d = data
	for _, ref in ipairs(d and index.byItem[itemID] or {}) do
		local npc, k = ref[1], ref[2]
		local m = d.V[npc]
		if not seen[npc] and usable(m[5], mine) then
			local goods = m[7]
			local stack = math.max(1, num(goods[k + 2]))
			out[#out + 1] = { npc = npc, name = ns.Plain(m[1] ~= "" and m[1] or ("#" .. npc)), cost = num(goods[k + 1]), stack = stack,
				limit = num(goods[k + 3]) > 0 and num(goods[k + 3]) or nil, unit = num(goods[k + 1]) / stack, holds = holds(m[6], newest), older = older(m[6], newest),
				place = place(m[1], m[2], m[3], m[4], "merchant"), b = m[6] }
		end
	end
	table.sort(out, function(a, b)
		if a.holds ~= b.holds then return a.holds end
		if a.unit ~= b.unit then return a.unit < b.unit end
		return a.npc < b.npc
	end)
	return out
end

-- The merchant to go to for an item, a row of W.Merchants: of those that
-- ask the lowest price, the nearest (Places.lua P.Nearest), never in the
-- other faction's land where another will do.
function W.Merchant(itemID)
	local list, P = W.Merchants(itemID), ns.Places
	local first = list[1]
	if not (list[2] and P and P.Nearest) then return first end
	local mine, at, of = mySide() or "", {}, {}
	for _, m in ipairs(list) do
		if m.holds ~= first.holds or m.unit ~= first.unit then break end
		if type(m.place) == "table" and num(m.place.map) > 0 and P.Usable(m.place, mine) then
			at[#at + 1] = m.place
			of[m.place] = m
		end
	end
	local best = P.Nearest(at)
	return best and of[best] or first
end

-- The trainer to go to for a profession, as a place for ns.Places: of the
-- character's side or either; one who teaches the recipe `want.spell`, or
-- the rank that asks the skill `want.rank`. The nearest: on this map, then
-- in a zone near it, then the town with the most trainers. nil when the
-- catalogue has none (or an older one, that does not say who teaches what).
function W.Trainer(slug, want)
	local d = data
	if not (d and slug) then return nil end
	want = want or {}
	local mask
	if want.spell then
		index.teach = index.teach or {}
		local by = index.teach[slug]
		if not by then
			by = {}
			index.teach[slug] = by
			local recipes, masks = d.R and d.R[slug] or {}, d.G and d.G[slug] or {}
			for k = 1, #recipes - 2, 3 do by[recipes[k]] = masks[(k + 2) / 3] end
		end
		mask = by[want.spell]
		if not mask then return nil end
	end
	local town = index.town
	if not town then
		town = {}
		index.town = town
		for _, t in pairs(d.T) do town[num(t[2])] = (town[num(t[2])] or 0) + 1 end
	end
	local map, x, y
	if ns.PlayerPosition then map, x, y = ns.PlayerPosition() end
	local here, near = W.Here(), W.Near()
	local mine, P = mySide(), ns.Places
	local best, most, id
	for npc, t in pairs(d.T) do
		local m, bit = num(t[2]), num(t[7])
		if t[6] == slug and m > 0 and usable(t[5], mine) and (not mask or bit > 0 and math.floor(mask / bit) % 2 == 1)
			and (not want.rank or num(t[8]) >= want.rank) and (not P or P.Usable({ map = m }, mine or "")) then
			local score = town[m] + (near[m] and 2000 or 0)
			if m == here then
				score = 4000
				if m == map then score = score - ((num(t[3]) / 10 - num(x)) ^ 2 + (num(t[4]) / 10 - num(y)) ^ 2) ^ 0.5 end
			elseif not (d.Z[m] or town[m] >= 20) then
				-- (No way there is known: only where nobody else teaches it.)
				score = score - 1000
			end
			if not best or score > most or (score == most and npc < id) then best, most, id = t, score, npc end
		end
	end
	return best and place(best[1], best[2], best[3], best[4], "trainer") or nil
end

-- The catalogue's merchant nearest to the character on the map it stands
-- on, of its side or either: any buys what the bags hold. nil without one.
function W.MerchantHere()
	local d = data
	if not (d and ns.PlayerPosition) then return nil end
	local map, x, y = ns.PlayerPosition()
	local mine, best, least = mySide(), nil, nil
	for npc, m in pairs(map and d.V or {}) do
		if type(m) == "table" and num(m[2]) == map and usable(m[5], mine) then
			local way = (num(m[3]) / 10 - num(x)) ^ 2 + (num(m[4]) / 10 - num(y)) ^ 2
			if not best or way < least or (way == least and npc < best) then best, least = npc, way end
		end
	end
	local m = best and d.V[best]
	return m and place(m[1], m[2], m[3], m[4], "merchant") or nil
end

-- The catalogue's offers for Resale.lua, as its rows: { npc, i, p, n, a,
-- b, f, m, cat, place }; merchants this account saw are left out (their
-- own prices win).
function W.Offers(pause)
	local d = data
	if not d then return {} end
	local seen = ns.db and type(ns.db.merchants) == "table" and ns.db.merchants or {}
	local rows = {}
	for npc, m in pairs(d.V) do
		if pause then pause() end
		if seen[npc] == nil and type(m) == "table" and type(m[7]) == "table" then
			local goods = m[7]
			local name = ns.Plain(m[1] ~= "" and m[1] or ("#" .. npc))
			local where = place(m[1], m[2], m[3], m[4], "merchant")
			for k = 1, #goods - 3, 4 do
				rows[#rows + 1] = { npc = npc, i = goods[k], p = goods[k + 1], n = goods[k + 2], a = num(goods[k + 3]) > 0 and goods[k + 3] or nil,
					at = 0, b = m[6], f = SIDES[num(m[5])], m = name, cat = true, place = where }
			end
		end
	end
	return rows
end

-- -------------------------------------------------------------- sources

local KIND_LINE = {
	c = { "Cade da: %s", "Drops from: %s" }, s = { "Scuoiando: %s", "Skinning: %s" }, o = { "Da: %s", "From: %s" },
	g = { "Raccolta: %s", "Gathered from: %s" }, f = { "Pescando: %s", "Fishing: %s" }, i = { "Dentro: %s", "Inside: %s" },
}

local function itemName(id)
	return ns.Items and ns.Items.Name and ns.Items.Name(id) or nil
end

-- A source's name and where: «Mosshide Gnoll (Loch Modan, liv. 20–21)»;
-- `here`: the zone is said elsewhere («Mosshide Gnoll (liv. 20–21)»).
function W.SourceText(key, here)
	local d = data
	local s = d and d.W[key]
	if type(s) ~= "table" then return nil end
	local kind, id = key:sub(1, 1), tonumber(key:sub(2))
	-- (No zone's map for what lives in a dungeon: the dungeon's name.)
	local zone = not here and (num(s[2]) > 0 and zoneName(s[2]) or W.Dungeon(s[16])) or nil
	local name
	if kind == "f" then
		name = here and T("Pesca", "Fishing") or (zoneName(s[2]) or ("#" .. tostring(id)))
		zone = nil
	elseif kind == "i" then
		-- (Its name not here yet: asked for; never a bare number.)
		name = itemName(id)
		if not name then
			if C_Item and C_Item.RequestLoadItemDataByID then pcall(C_Item.RequestLoadItemDataByID, id) end
			name = T("un oggetto che si apre", "an item you open")
		end
	else
		-- (The first zones of the night elves have creatures the catalogue has
		-- no name for: a number said nothing.)
		name = s[1] ~= "" and ns.Plain(s[1])
			or (kind ~= "o" and T("Creatura senza nome nei dati", "Creature with no name in the data"))
			or ("#" .. tostring(id))
	end
	local parts = {}
	if zone then parts[#parts + 1] = zone end
	if (kind == "c" or kind == "s") and num(s[5]) > 0 then
		parts[#parts + 1] = num(s[5]) == num(s[6]) and string.format(T("liv. %d", "lv %d"), s[5]) or string.format(T("liv. %d–%d", "lv %d–%d"), s[5], s[6])
	end
	if #parts > 0 then name = name .. " (" .. table.concat(parts, ", ") .. ")" end
	return name
end

-- The way to a source, as a place for ns.Places: where it was seen the
-- most, or the door of the dungeon it lives in. nil when neither is known.
function W.SourcePlace(key)
	local s = data and type(key) == "string" and data.W[key]
	if type(s) ~= "table" then return nil end
	if num(s[2]) <= 0 then return W.Door(s[16]) end
	return place(s[1] ~= "" and s[1] or W.SourceText(key, true), s[2], s[3], s[4], "source")
end

-- The best place an item drops: { key, drops, windows, qty, quest } or nil.
function W.BestSource(itemID)
	local d = data
	local rows = d and d.S[itemID]
	if type(rows) ~= "table" or #rows < 5 then return nil end
	return { key = rows[1], drops = rows[2], windows = rows[3], qty = rows[4], quest = rows[5] == 1 }
end

-- What the item tooltip says under Shift: at most 3 lines, «Dove
-- trovarlo», the cheapest merchant, the best drop. nil when the catalogue
-- knows neither.
function W.ItemLines(itemID)
	if not W.Ensure() or not itemID then return nil end
	local lines = {}
	local m = W.Merchant(itemID)
	if m then
		local where = m.place and m.place.z
		local price = ns.Coins(m.cost) .. (m.stack > 1 and string.format(T(" per %d", " for %d"), m.stack) or "")
		local text = string.format(T("Mercante: %s", "Merchant: %s"), m.name) .. (where and (" (" .. where .. ")") or "") .. " · " .. price
		if m.limit then text = text .. T(" · limitato", " · limited") end
		if not m.holds or m.older then text = text .. T(" · prezzo di una build precedente", " · price from an earlier build") end
		lines[#lines + 1] = text
	end
	-- When a limited good comes back, from this player's own visits.
	local restock = ns.RestockLine and ns.RestockLine(itemID)
	if restock then lines[#lines + 1] = restock end
	local s = W.BestSource(itemID)
	if s then
		local src = data.W[s.key]
		local kind = s.key:sub(1, 1)
		local fmt = KIND_LINE[(kind == "o" and num(src[15]) > 0) and "g" or kind] or KIND_LINE.c
		local chance = W.ChanceText(s.drops, s.windows, kind == "c" and src[8] or 0, kind == "c" and src[9] or 0)
		local text = string.format(T(fmt[1], fmt[2]), W.SourceText(s.key) or "?") .. (chance and (" · " .. chance) or "")
		if s.quest then text = text .. T(" · solo con la missione", " · only on its quest") end
		lines[#lines + 1] = text
	end
	if #lines == 0 then return nil end
	table.insert(lines, 1, GOLD .. T("Dove trovarlo", "Where to find it") .. "|r")
	return lines
end

-- Whether the catalogue (when loaded) has something on an item.
function W.Has(itemID)
	if not data or not itemID then return false end
	return data.S[itemID] ~= nil or index.byItem[itemID] ~= nil
end

-- -------------------------------------------- a kill, valued at home
-- Worked out once for the prices known (a stamp) and kept W.KEEP seconds:
-- the items, each source's own worth, each band of levels' average. A
-- whole band is some fifty creatures of a dozen items each: asked for by
-- the lists, it is worked out over the next frames (ns.Later), and the
-- pages are drawn again.

W.cache = {}
W.KEEP = 900
-- While the client still loads some of its items: looked at again after
-- this long, this many times.
local LOADING, LOOKS = 5, 6
-- Items asked of the client's server in a frame at most.
local ASKED = 5

-- `fn(...)` at the house of the character's own faction. Standing at
-- Blackwater's, its searches of the last minutes are not that house's.
local function atHome(fn, ...)
	if not ns.AtHouse or (ns.CurrentHouse and ns.CurrentHouse() ~= "neutral") then return fn(...) end
	local G = ns.Guard
	local live = G and G.live
	if G then G.live = {} end
	local ok, a, b = pcall(ns.AtHouse, "faction", fn, ...)
	if G then G.live = live end
	if not ok then error(a, 0) end
	return a, b
end

-- What a stamp of the prices changes with: the scan, the app's data, what
-- is never to be offered, the starting prices once they are in (a value
-- worked out just before them would stand for W.KEEP).
local function priceStamp()
	local s = ns.Scan and ns.Scan.Current and ns.Scan.Current()
	local d = ns.AppData and ns.AppData()
	return tostring(s and s.at) .. "|" .. tostring(d and d.generated) .. "|" .. tostring(ns.Never and ns.Never.Stamp()) .. "|" .. tostring(ns.Pack and ns.Pack.Stamp and ns.Pack.Stamp())
end

-- What is kept for the prices known now (in combat: whatever was there).
local function kept()
	local c = W.cache
	local stamp = atHome(priceStamp)
	if c.items and (c.stamp == stamp or ns.InCombat()) then return c end
	c = { stamp = stamp, items = {}, own = {}, bands = {} }
	W.cache = c
	return c
end

local function fresh(e) return e ~= nil and ns.Now() - e.at < (e.loading and LOADING or W.KEEP) end

-- One item's figures at this house: the one valuation (Guard.lua G.Ask:
-- the app's price, else the scan of this house, with its sales a day),
-- what a merchant pays, the deposits expected to be lost on a unit, and
-- whether it is bound or a quest item. Second value: the client does not
-- know the item yet.
local function itemInputs(itemID, ctx)
	-- (What the player never wants to sell brings no gold: Never.lua.)
	if ns.Never and ns.Never.Is(itemID) then return { quest = true } end
	local G = ns.Guard
	local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	local name, sell, classID, bind
	if info then
		local r = { info(itemID) }
		name, sell, classID, bind = r[1], r[11], r[12], r[14]
	end
	if name == nil then
		-- Not in the client's cache yet: asked for, and the value is worked
		-- out again soon.
		if ns.RequestItem(itemID) then W.asked = (W.asked or 0) + 1 end
		local known = ns.db and type(ns.db.items) == "table" and ns.db.items[itemID]
		if type(known) == "table" then sell, classID, bind = known.s, known.c, known.b end
	end
	if classID == 12 then return { quest = true }, name == nil end
	local vendor = (tonumber(sell) or 0) > 0 and tonumber(sell) or nil
	local ask, sold, lost
	if G and G.Ask then
		local a, _, s = G.Ask(itemID, ctx)
		ask, sold = tonumber(a), tonumber(s)
		if ask then
			lost = G.ExpectedDepositLoss(vendor, 1, G.SellThrough(sold), ctx.neutral)
		end
	end
	return { ask = ask, sold = sold, vendor = vendor, lost = lost, bound = bind == 1 }, name == nil
end

-- An item's figures, kept: a copy with its `field` (`q` or `units`).
local function itemOf(c, itemID, ctx, field, value)
	local e = c.items[itemID]
	if not fresh(e) then
		local it, missing = itemInputs(itemID, ctx)
		local looks = (e and e.looks or 0) + 1
		e = { at = ns.Now(), it = it, loading = missing and looks < LOOKS, looks = looks }
		c.items[itemID] = e
	end
	ctx.pending = ctx.pending or e.loading
	local out = {}
	for k, v in pairs(e.it) do out[k] = v end
	out[field] = value
	return out
end

local function houseOf()
	local G = ns.Guard
	local cut = G and G.Cut and G.Cut() or 0.05
	local deal = ns.History and ns.History.DEAL
	return floor(cut * 10000 + 0.5), deal and deal.share or 0.25, { neutral = cut > 0.05 }
end

-- A source's own worth, from its loot alone: W.FarmValue's answer kept
-- with when it was worked out; nil for a source without its list.
local function ownWorth(c, key)
	local d = data
	local s = d and d.W[key]
	local drops = d and d.D[key]
	if type(s) ~= "table" or type(drops) ~= "table" then return nil end
	local e = c.own[key]
	if fresh(e) or (e and ns.InCombat()) then return e end
	if ns.InCombat() then return nil end
	return atHome(function()
		local cut, share, ctx = houseOf()
		local items = {}
		for k = 1, #drops - 2, 3 do items[#items + 1] = itemOf(c, drops[k], ctx, "q", drops[k + 2]) end
		local windows = num(s[7])
		local copper = 0
		if windows > 0 and num(s[13]) > 0 then copper = num(s[11]) / windows * num(s[12]) / num(s[13]) end
		local corpse = key:sub(1, 1) == "c"
		local v = W.FarmValue({ cut = cut, max_share = share, windows = windows, looked = corpse and s[8] or 0, empty = corpse and s[9] or 0, copper = copper, items = items })
		v.kills, v.windows, v.own = math.max(num(s[10]), windows), windows, v.per_kill
		c.own[key] = { at = ns.Now(), v = v, loading = ctx.pending }
		return c.own[key]
	end)
end

-- The band of levels whose average a source is weighed with: a creature's
-- that is no elite nor rare (a node gives nearly the same each time, and
-- an elite is not of its level's kind). nil for the others.
local function bandOf(key)
	local s = data and data.W[key]
	if key:sub(1, 1) ~= "c" or type(s) ~= "table" or num(s[14]) > 0 or num(s[6]) <= 0 then return nil end
	return W.Band(s[6])
end

-- What was asked for and is worked out over the next frames: the sources,
-- the bands of levels; then those waiting for it are told.
local want = { keys = {}, bands = {} }
local waiting, queued = {}, nil

-- (No pause inside a protected call: a coroutine cannot wait across one.)
local function workOn(pause)
	local function step(key)
		local c = kept()
		ns.Safe(ownWorth, c, key)
		-- (One that cannot be worked out is worth nothing: never asked again
		-- and again.)
		if not c.own[key] then c.own[key] = { at = ns.Now(), v = { per_kill = 0, own = 0, kills = 0, windows = 0, unpriced = 0, values = {} } } end
		if (W.asked or 0) >= ASKED then
			W.asked = 0
			-- (The server's answers are waited for, whoever looks.)
			pause("next")
		else
			pause()
		end
	end
	while next(want.keys) or next(want.bands) do
		local key = next(want.keys)
		if key then
			want.keys[key] = nil
			step(key)
		else
			local band = next(want.bands)
			want.bands[band] = nil
			local c, list, loading = kept(), {}, false
			for _, k in ipairs(index and index.bands[band] or {}) do step(k) end
			-- (The prices changed meanwhile: from the beginning.)
			if kept() ~= c then
				want.bands[band] = true
			else
				for _, k in ipairs(index and index.bands[band] or {}) do
					local e = c.own[k]
					if e then
						list[#list + 1] = { e.v.own, e.v.windows }
						loading = loading or e.loading
					end
				end
				c.bands[band] = { at = ns.Now(), average = W.LevelAverage(list), loading = loading }
			end
		end
	end
end

-- The pages that show farm spots, drawn again (Today and the bar once what
-- they rest on is ready, a piece a frame).
local function redraw()
	ns.Touch()
	local function draw()
		if ns.Terminal and ns.Terminal.Redraw then ns.Terminal.Redraw() end
		if ns.Hud and ns.Hud.Redraw then ns.Hud.Redraw() end
		if ns.Welcome and ns.Welcome.RefreshSoon then ns.Welcome.RefreshSoon() end
	end
	if ns.Debounce then ns.Debounce("world.pages", 0.2, draw) else ns.Safe(draw) end
end

-- Has `keys` and `bands` ({ [key] = true }) worked out over the next
-- frames; `done()` when they are.
local function ask(keys, bands, done)
	for k in pairs(keys) do want.keys[k] = true end
	for b in pairs(bands) do want.bands[b] = true end
	if done then waiting[#waiting + 1] = done end
	-- (A job that never came back is asked for again after a minute.)
	if queued and ns.Clock() - queued < 60 then return end
	queued = ns.Clock()
	-- (Before the rest, with the terminal open: it waits for them.)
	local T = ns.Terminal
	ns.Later("farm", function(pause)
		workOn(pause)
		queued = nil
		W.done = (W.done or 0) + 1
		local told = waiting
		waiting = {}
		redraw()
		for _, fn in ipairs(told) do ns.Safe(fn) end
	end, T and T.frame and T.frame:IsShown())
end

-- What a kill (or an opening) of source `key` is worth: its own worth,
-- weighed with its level's average (W.Shrink) before anything is sorted by
-- it. W.FarmValue's answer, with `own` (its own worth), `kills` (the
-- sample) and `windows`; `pending` while its level's average is still
-- being worked out; nil without the catalogue or for a source without its
-- list. Never worked out in combat.
function W.KillValue(key)
	if not data then return nil end
	local c = kept()
	local e = ownWorth(c, key)
	if not e then return nil end
	local band = bandOf(key)
	if not band then return e.v end
	local a = c.bands[band]
	if not fresh(a) and not ns.InCombat() then
		ask({}, { [band] = true })
		a = kept().bands[band] or a
	end
	local average = a and a.average
	if e.shown and e.average == average then return e.shown end
	local v = {}
	for k, x in pairs(e.v) do v[k] = x end
	v.per_kill = W.Shrink(v.own, v.windows, average)
	-- Past the market's share the same part of it is lost.
	if v.after_cap and v.own > 0 then v.after_cap = floor(v.after_cap * v.per_kill / v.own + 0.5) end
	v.pending = a == nil or nil
	e.shown, e.average = v, average
	return v
end

-- What a session's loot (`items`: { [itemID] = units }) and `coins` are
-- worth: W.SessionLoot at the one valuation, as a kill's worth. Returns
-- the value and the items with no price.
function W.LootValue(items, coins)
	local ids = {}
	for id in pairs(items or {}) do ids[#ids + 1] = id end
	table.sort(ids)
	local c = kept()
	return atHome(function()
		local cut, share, ctx = houseOf()
		local loot = {}
		for _, id in ipairs(ids) do loot[#loot + 1] = itemOf(c, id, ctx, "units", items[id]) end
		return W.SessionLoot({ cut = cut, max_share = share, coins = coins, loot = loot })
	end)
end

-- ------------------------------------------------ the player's own spots

-- A source of the player's sessions by the catalogue's key: a herb or a
-- vein counted by what it gave is the node that gives most of it.
local function nodeOf(key)
	return index and index.nodes[key] or key
end

-- What the player's sessions at a spot measured (`spot`: F.Spots'), its
-- worth by the same rules as the catalogue's: all the loot over all the
-- minutes. A loot window of it (`per_kill`) is weighed with W.PRIOR
-- windows of what the catalogue says of the same kills, so a lucky drop in
-- ten minutes does not make an hour. { n, t, k, m, pace, per_kill,
-- cap_kills, after_cap, hour }; no pace nor hour under F.MIN_PACE seconds.
local function measure(key, spot)
	local F = ns.Farming
	local out = { key = key, n = spot.n, t = spot.t, k = spot.k, m = spot.m, e = spot.e, pace = F.Pace(spot.n, spot.t) }
	if not out.pace then return out end
	local c = kept()
	local own = atHome(function()
		local cut, share, ctx = houseOf()
		local items = {}
		for id, units in pairs(spot.i) do items[#items + 1] = itemOf(c, id, ctx, "q", units) end
		out.loading = ctx.pending
		return W.FarmValue({ cut = cut, max_share = share, windows = spot.n, copper = spot.c / spot.n, items = items })
	end)
	local kind, said, seen = F.KindOf(key), 0, 0
	for src, n in pairs(spot.src) do
		local v = W.KillValue(nodeOf(src))
		if v then
			said = said + n * v.per_kill
			if F.KindOf(src) == kind then seen = seen + n end
			out.pending = out.pending or v.pending
		end
	end
	out.own = own.per_kill
	-- (An hour as its loot was, before the two rules below: only said.)
	out.made = floor(out.pace * own.per_kill + 0.5)
	out.per_kill = W.Shrink(own.per_kill, spot.n, seen > 0 and said / seen or nil)
	if own.cap_kills and own.per_kill > 0 then
		out.cap_kills, out.after_cap = own.cap_kills, floor(own.after_cap * out.per_kill / own.per_kill + 0.5)
	end
	out.hour = floor(F.HourWorth(out.pace, out.per_kill, out.cap_kills, out.after_cap) + 0.5)
	return out
end

-- Every spot the character farmed, by the catalogue's key ({ [key] =
-- measure()'s }), wherever it is. Kept until a session, the prices or the
-- catalogue change.
local farmed = {}
function W.Farmed()
	local F = ns.Farming
	if not (F and F.Spots) then return {} end
	local spots, id = F.Spots()
	local sign = table.concat({ id, tostring(kept().stamp), tostring(W.done), tostring(data ~= nil) }, "|")
	if farmed.sign == sign and fresh(farmed) then return farmed.by end
	-- Sessions that named the node and those that did not: the same spot.
	local by, joined = {}, {}
	for key, spot in pairs(spots) do
		local k = nodeOf(key)
		if not by[k] then
			by[k] = spot
		else
			if not joined[k] then
				local copy = {}
				for f, v in pairs(by[k]) do copy[f] = v end
				copy.i, copy.src = {}, {}
				for f, v in pairs(by[k].i) do copy.i[f] = v end
				for f, v in pairs(by[k].src) do copy.src[f] = v end
				by[k], joined[k] = copy, true
			end
			local to = by[k]
			to.n, to.t, to.k, to.c = to.n + spot.n, to.t + spot.t, to.k + spot.k, to.c + spot.c
			if spot.e > to.e then to.m, to.e = spot.m, spot.e end
			for f, v in pairs(spot.i) do to.i[f] = (to.i[f] or 0) + v end
			for f, v in pairs(spot.src) do to.src[f] = (to.src[f] or 0) + v end
		end
	end
	local out, loading = {}, false
	for key, spot in pairs(by) do
		out[key] = measure(key, spot)
		loading = loading or out[key].loading
	end
	farmed = { sign = sign, at = ns.Now(), by = out, loading = loading }
	return out
end

-- The player's own measure of the spot of a source: { n (kills,
-- gatherings or casts), t (active seconds), k (sessions), pace, hour, … };
-- nil when no session was mostly at it.
function W.OwnPace(key) return W.Farmed()[key] end

-- Gold an hour of a spot measured (W.OwnPace's), nil without a pace.
function W.SpotHour(own) return own and own.hour or nil end

-- The player's best measured gold an hour, the spot of source `key` left
-- out; nil without any.
function W.BestHour(key)
	local best
	key = key and nodeOf(key)
	for k, own in pairs(W.Farmed()) do
		if k ~= key and own.hour and (not best or own.hour > best) then best = own.hour end
	end
	return best
end

-- A farmed spot's name: the catalogue's, a herb's or a vein's item, else
-- the zone's (`m`: the zone of its sessions).
function W.SpotName(key, m)
	local name = W.SourceText(key, true)
	if name then return name end
	local item = key:match("^[hm](%d+)$")
	return item and itemName(tonumber(item)) or zoneName(m) or "?"
end

-- Where it is on the map of its sessions, in thousandths, by the
-- catalogue; nil where it does not say.
function W.SpotAt(key, m)
	local rows = data and data.F[m] or {}
	for k = 1, #rows - 2, 3 do
		if rows[k] == key then return rows[k + 1], rows[k + 2] end
	end
	local s = data and data.W[key]
	if type(s) == "table" and s[2] == m then return s[3], s[4] end
	return nil
end

-- The way to it (ns.Places), nil without a position.
function W.SpotPlace(key, m)
	local x, y = W.SpotAt(key, m)
	if not x then return nil end
	return place(W.SpotName(key, m), m, x, y)
end

-- The pace of the arithmetic for a kind ("c", "o", "f") at the character's
-- level: the players' measured one when there is, else W.TYPICAL.
-- Returns the pace, its range and whether players measured it.
function W.TypicalPace(kind, level)
	local P = type(AzerothCapitalWorldPace) == "table" and AzerothCapitalWorldPace or nil
	local e = P and P[kind]
	if kind == "c" and type(e) == "table" then e = e[W.Band(level)] end
	if type(e) == "table" and num(e[1]) > 0 then
		return num(e[1]), num(e[2]) > 0 and num(e[2]) or num(e[1]), math.max(num(e[3]), num(e[1])), true
	end
	local p = W.TYPICAL[kind] or W.TYPICAL.c
	return p, p * W.TYPICAL_LOW, p * W.TYPICAL_HIGH, false
end

-- ---------------------------------------------------------- unit tooltip

-- Whether the game keeps the world from addons now: inside an instance,
-- or while one of its addon restrictions is on (C_RestrictedActions).
local function restricted()
	if IsInInstance then
		local ok, inside = pcall(IsInInstance)
		if ok and inside then return true end
	end
	local R = C_RestrictedActions
	if R and type(R.IsAddOnRestrictionActive) == "function" and Enum and type(Enum.AddOnRestrictionType) == "table" then
		for _, kind in pairs(Enum.AddOnRestrictionType) do
			local ok, on = pcall(R.IsAddOnRestrictionActive, kind)
			if not ok or ns.Secret(on) or on then return true end
		end
	end
	return false
end
W.Restricted = restricted

-- The creature id of a unit's GUID ("Creature-0-…-<id>-…"); nil for
-- anything else or a GUID the game keeps secret.
function W.CreatureID(guid)
	if type(guid) ~= "string" or ns.Secret(guid) then return nil end
	local kind, _, _, _, _, id = strsplit("-", guid)
	if kind ~= "Creature" then return nil end
	return tonumber(id)
end

local function unitGUID(tooltip, d)
	local guid = type(d) == "table" and d.guid or nil
	if guid == nil and tooltip and tooltip.GetUnit then
		local ok, _, unit = pcall(tooltip.GetUnit, tooltip)
		if ok and unit and not ns.Secret(unit) and UnitGUID then guid = UnitGUID(unit) end
	end
	return guid
end

-- «Vale circa 12s a uccisione (su 140 uccisioni)», for a creature whose
-- loot was seen at least MIN_TOOLTIP times; nil otherwise.
function W.UnitLine(npcID)
	local d = W.Ensure()
	local key = npcID and ("c" .. npcID)
	local s = d and d.W[key]
	if type(s) ~= "table" or num(s[7]) < W.MIN_TOOLTIP then return nil end
	local v = W.KillValue(key)
	if not v or v.per_kill <= 0 then return nil end
	local line = string.format(T("Vale circa %s a uccisione (su %d uccisioni)", "Worth about %s a kill (from %d kills)"), ns.Coins(v.per_kill), v.kills)
	-- The player's own kills of it (Sessions.lua).
	local own = ns.Farming and ns.Farming.Own and ns.Farming.Own(key) or 0
	if own > 0 then
		line = line .. " " .. (own == 1 and T("(tu: 1 uccisione)", "(you: 1 kill)") or string.format(T("(tu: %d uccisioni)", "(you: %d kills)"), own))
	end
	return line
end

function W.OnUnit(tooltip, d)
	if not (ns.db and ns.db.settings.tooltip) or not tooltip then return end
	if restricted() then return end
	local id = W.CreatureID(unitGUID(tooltip, d))
	if not id then return end
	local line = W.UnitLine(id)
	if not line then return end
	tooltip:AddLine(line, 0.85, 0.72, 0.4)
end

-- -------------------------------------------------------------- /ac farm

-- The professions the character has, by the addon's key: their skill.
local function professions()
	local out = {}
	if not (GetProfessions and GetProfessionInfo) then return out end
	for _, i in pairs({ GetProfessions() }) do
		local name, _, rank
		if i then name, _, rank = GetProfessionInfo(i) end
		local slug = name and ns.ProfessionSlug and ns.ProfessionSlug(name)
		if slug then out[slug] = tonumber(rank) or 0 end
	end
	return out
end

-- The skill a herb or a vein needs, by its English name (the game's
-- requirements; world.rs `node_skill`, the same table): nil for a node it
-- does not know.
W.NODE_SKILL = {
	["peacebloom"] = 1, ["silverleaf"] = 1, ["earthroot"] = 15, ["mageroyal"] = 50, ["briarthorn"] = 70,
	["stranglekelp"] = 85, ["bruiseweed"] = 100, ["wild steelbloom"] = 115, ["grave moss"] = 120, ["kingsblood"] = 125,
	["liferoot"] = 150, ["fadeleaf"] = 160, ["goldthorn"] = 170, ["khadgar's whisker"] = 185, ["wintersbite"] = 195,
	["firebloom"] = 205, ["purple lotus"] = 210, ["arthas' tears"] = 220, ["sungrass"] = 230, ["blindweed"] = 235,
	["ghost mushroom"] = 245, ["gromsblood"] = 250, ["golden sansam"] = 260, ["dreamfoil"] = 270, ["mountain silversage"] = 280,
	["plaguebloom"] = 285, ["icecap"] = 290, ["black lotus"] = 300,
	["copper vein"] = 1, ["tin vein"] = 65, ["incendicite mineral vein"] = 65, ["silver vein"] = 75, ["ooze covered silver vein"] = 75,
	["lesser bloodstone deposit"] = 75, ["iron deposit"] = 125, ["indurium mineral vein"] = 150, ["gold vein"] = 155,
	["ooze covered gold vein"] = 155, ["mithril deposit"] = 175, ["ooze covered mithril deposit"] = 175, ["truesilver deposit"] = 230,
	["ooze covered truesilver deposit"] = 230, ["dark iron deposit"] = 230, ["small thorium vein"] = 245,
	["ooze covered thorium vein"] = 245, ["rich thorium vein"] = 275, ["ooze covered rich thorium vein"] = 275,
}
-- The skill a gathering profession starts with: the nodes the lever
-- «taking up herbalism» counts (world.rs NEW_GATHERER_SKILL).
W.NEW_SKILL = 1
function W.NodeSkill(name)
	if type(name) ~= "string" then return nil end
	return W.NODE_SKILL[name:lower():match("^%s*(.-)%s*$")]
end

-- The lowest level a zone is for (world.rs `zone_floor`): the game's own
-- (`game` = { lo, hi }, C_Map.GetMapLevels) when it gives one, else the
-- lowest of `mins`, its creatures' in the catalogue; nil: neither.
function W.ZoneFloor(game, mins)
	local lo = type(game) == "table" and tonumber(game[1])
	if lo and lo > 0 then return lo end
	local floor_
	for _, m in ipairs(mins or {}) do
		m = tonumber(m)
		if m and m > 0 and (not floor_ or m < floor_) then floor_ = m end
	end
	return floor_
end

-- Whether a zone is within reach of a character of `level` (world.rs
-- `zone_in_reach`): its lowest level at most W.ABOVE over it, as for its
-- creatures.
function W.InReach(level, floor_)
	return floor_ == nil or floor_ <= num(level) + W.ABOVE
end

-- Under this level a spot more than a few minutes away is never listed
-- (W.FarmSpots): what the first creatures drop does not pay the road.
W.YOUNG = 10

-- The zones that are one faction's own land: where the other has no town
-- and no flight master, and guards on the roads (world.rs `their_land`,
-- the same list). The first lands and the capitals of each; Redridge,
-- Duskwood and the Wetlands are the Alliance's too, though their quests
-- start higher. Every other zone is for both.
local LANDS = { alliance = {}, horde = {} }
for _, m in ipairs({ 1426, 1429, 1431, 1432, 1433, 1436, 1437, 1438, 1439, 1453, 1455, 1457 }) do LANDS.horde[m] = true end
for _, m in ipairs({ 1411, 1412, 1413, 1420, 1421, 1454, 1456, 1458 }) do LANDS.alliance[m] = true end

-- Whether zone `m` is the other faction's land for a character of
-- `faction` (its own by default): nobody is sent there. Not known: no.
function W.TheirLand(m, faction)
	faction = faction or (UnitFactionGroup and UnitFactionGroup("player"))
	local theirs = type(faction) == "string" and LANDS[faction:lower()]
	return (theirs and theirs[m]) or false
end

-- A zone's lowest level here: the game's levels of the map, else its
-- creatures' in the catalogue (elites left out).
local function zoneFloor(d, m)
	local game
	if C_Map and C_Map.GetMapLevels then
		local ok, lo, hi = pcall(C_Map.GetMapLevels, m)
		if ok and tonumber(lo) then game = { tonumber(lo), tonumber(hi) } end
	end
	local mins, rows = {}, d.F[m] or {}
	for k = 1, #rows - 2, 3 do
		local s = d.W[rows[k]]
		if rows[k]:sub(1, 1) == "c" and type(s) == "table" and num(s[14]) == 0 then mins[#mins + 1] = num(s[5]) end
	end
	return W.ZoneFloor(game, mins)
end

-- The zones of Blackwater's three auction houses (Booty Bay, Gadgetzan,
-- Everlook), as world.rs `BLACKWATER_LANDS`.
local BLACKWATER = { 1434, 1446, 1452 }

-- Whether a character of `level` can go to one of them, by the lowest
-- levels known of their zones (`floors`): the lowest is within its reach
-- (W.InReach); none known: it can (world.rs `blackwater_in_reach`).
function W.BlackwaterFor(level, floors)
	local lowest
	for _, f in pairs(floors) do if not lowest or f < lowest then lowest = f end end
	return W.InReach(level, lowest)
end

-- The same for the character here, true also while it stands in one of the
-- zones, whatever its level.
function W.BlackwaterInReach()
	local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	local floors = {}
	for _, m in ipairs(BLACKWATER) do
		if m == map then return true end
		floors[#floors + 1] = zoneFloor(data or { F = {}, W = {} }, m)
	end
	return W.BlackwaterFor((UnitLevel and UnitLevel("player")) or 1, floors)
end

-- The map the player is on, walked up to one the catalogue knows.
local function hereMap(d)
	local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	local guard = 0
	while map and guard < 5 do
		if d.F[map] or d.Z[map] then return map end
		local info = C_Map.GetMapInfo and C_Map.GetMapInfo(map)
		map = type(info) == "table" and num(info.parentMapID) > 0 and info.parentMapID or nil
		guard = guard + 1
	end
	return nil
end

-- The continent of a zone: the game's (its map walked up to one of that
-- kind), else the zones the catalogue joins to it.
local continents = {}
local function continent(m)
	if continents[m] then return continents[m] end
	local get = C_Map and C_Map.GetMapInfo
	local at = m
	for _ = 1, 6 do
		local info = type(get) == "function" and at and get(at) or nil
		if type(info) ~= "table" then break end
		if num(info.mapType) == 2 then
			continents[m] = "c" .. at
			return continents[m]
		end
		if num(info.parentMapID) <= 0 or info.parentMapID == at then break end
		at = info.parentMapID
	end
	return index and index.land[m] and ("z" .. index.land[m]) or nil
end

-- The minutes to zone `m` from zone `here` (nil: not known): none on it
-- and the ones next to it.
function W.Travel(here, m)
	if here == m then return 0 end
	for _, near in ipairs(here and data and data.Z[here] or {}) do
		if near == m then return 0 end
	end
	local a, b = here and continent(here), continent(m)
	if a and b and a ~= b then return W.WAY.other end
	return W.WAY.same
end

-- The zone the character is in, as the catalogue knows it (nil: none).
function W.Here() return data and hereMap(data) or nil end

-- The zones near it, as a set (empty without the catalogue).
function W.Near()
	local here, out = W.Here(), {}
	for _, m in ipairs(here and data.Z[here] or {}) do out[m] = true end
	return out
end

-- The minutes to zone `m` from where the character stands (W.Travel; nil
-- without the catalogue).
function W.WayTo(m)
	if not (data and m) then return nil end
	return W.Travel(hereMap(data), m)
end

-- Whether a character of this faction goes to zone `m` from zone `here`:
-- not to the other faction's own land (W.TheirLand, as the gathering
-- routes), nor to a land joined to no other (a new race's first one),
-- unless it stands there.
local function open(d, m, here)
	if m == here then return true end
	if not (d.Z[m] and #d.Z[m] > 0) and d.F[m] then return false end
	return not W.TheirLand(m)
end

-- The zone the character stands in when it is one nobody of its faction is
-- sent to (open()), nil elsewhere: what W.Reachable answers changes there.
function W.Abroad()
	local here = data and hereMap(data)
	return here and not open(data, here, nil) and here or nil
end

-- Whether zone `m` is within reach of the character's level (W.InReach)
-- and its faction's to go to; true for a zone that says no level (a city).
function W.Reachable(m)
	if not (data and m) then return true end
	return W.InReach((UnitLevel and UnitLevel("player")) or 1, zoneFloor(data, m)) and open(data, m, hereMap(data))
end

-- The sources of `maps` the character can farm: { key, map, x, y, needs,
-- level (a creature's highest) }, those of `seen` left out. `left` counts
-- what is left out and why. `here`: the zone the character stands in, open
-- to it whoever's it is; `mine`: the spots the player farmed (W.Farmed).
local function candidates(d, maps, level, have, lacking, seen, left, here, mine)
	local out = {}
	for _, m in ipairs(maps) do
		local rows, closed = d.F[m] or {}, not open(d, m, here)
		local reach = W.InReach(level, zoneFloor(d, m))
		for k = 1, #rows - 2, 3 do
			local key = rows[k]
			local s = d.W[key]
			local kind = key:sub(1, 1)
			-- (What the player farmed there is a place of theirs all the same.)
			local ok = type(s) == "table" and num(s[7]) >= W.MIN_FARM and not seen[key] and (not closed or (mine and mine[key]) ~= nil)
			-- (A source of two zones: listed where it is within reach.)
			if ok and not reach then
				left.zone, ok = left.zone + 1, false
			elseif ok then
				seen[key] = true
			end
			local top
			if ok and kind == "c" then
				top = num(s[6])
				if num(s[14]) > 0 then
					left.elite, ok = left.elite + 1, false
				elseif top < level - W.BELOW or top > level + W.ABOVE then
					left.level, ok = left.level + 1, false
				end
			end
			local needs
			if ok and kind == "o" then
				local need = num(s[15]) == 1 and "herbalism" or (num(s[15]) == 2 and "mining" or nil)
				local skill = W.NodeSkill(s[1])
				if need and not have[need] and lacking and skill and skill <= W.NEW_SKILL then
					needs = need
				elseif not (need and have[need]) or (skill and skill > have[need]) then
					left.skill, ok = left.skill + 1, false
				elseif not skill then
					left.nodes = left.nodes + 1
				end
			elseif ok and kind == "f" then
				if not have.fishing then left.skill, ok = left.skill + 1, false end
			end
			if ok then out[#out + 1] = { key = key, map = m, x = rows[k + 1], y = rows[k + 2], needs = needs, level = top } end
		end
	end
	return out
end

-- Whether every candidate's worth is worked out; what is missing is added
-- to `keys` and `bands`.
local function known(c, list, keys, bands)
	local all = true
	for _, x in ipairs(list) do
		if not fresh(c.own[x.key]) then keys[x.key], all = true, false end
		local band = bandOf(x.key)
		if band and not fresh(c.bands[band]) then bands[band], all = true, false end
	end
	return all
end

-- The gold an hour of a spot and where it comes from: the player's own
-- sessions on it ("here"), its pace on other spots ("yours"), else the
-- arithmetic at a typical pace ("typical", a range); the pace it is said
-- at, and whether players measured it.
local function hourOf(row, own, paces, level)
	local F, v = ns.Farming, row.v
	if own and own.hour then
		row.basis, row.hour, row.low, row.high, row.pace = "here", own.hour, own.hour, own.hour, own.pace
		return
	end
	local kind = row.key:sub(1, 1)
	local function worth(pace) return floor(F.HourWorth(pace, v.per_kill, v.cap_kills, v.after_cap) + 0.5) end
	if paces[kind] then
		row.basis, row.pace, row.hour = "yours", paces[kind], worth(paces[kind])
		row.low, row.high = row.hour, row.hour
		return
	end
	local pace, low, high, learnt = W.TypicalPace(kind, level)
	row.basis, row.pace, row.hour, row.low, row.high, row.learnt = "typical", pace, worth(pace), worth(low), worth(high), learnt
	row.pace_low, row.pace_high = low, high
end

W.lists = {}

-- The best spots to farm for the character's level, by the gold an hour
-- each makes (W.Order), at most W.TOP: this zone's and the nearby ones';
-- with fewer than W.TOP of the character's own level there, those of
-- every zone within its reach too, the way there counted. A herb or a
-- vein only when the character's skill gathers it (W.NodeSkill); nothing
-- in a zone out of reach of its level (W.InReach). Returns the list
-- ({ key, map, x, y, level, v, place, zone, travel (minutes, 0 near),
-- hour, low, high, basis, pace, learnt }), what was left out ({ elite,
-- level, skill, zone }) and the map it is around; a fourth value while
-- some worth is still being worked out (the list is then the last one, or
-- empty, and the pages are drawn again). `lacking`: the herbs and veins of
-- a skill the character does not have that a new gatherer gathers
-- (W.NEW_SKILL) are listed too, each with `needs` (the profession's key);
-- a fishing spot's skill is not known: none.
function W.FarmSpots(level, map, lacking)
	local d = W.Ensure()
	if not d then return nil end
	level = tonumber(level) or (UnitLevel and UnitLevel("player")) or 1
	map = map or hereMap(d)
	local have = professions()
	local ranks = {}
	for slug, rank in pairs(have) do ranks[#ranks + 1] = slug .. rank end
	table.sort(ranks)
	local mine = W.Farmed()
	local id = table.concat({ level, tostring(map), tostring(lacking and true or false) }, "|")
	local was = W.lists[id]
	local c = kept()
	local sign = table.concat(ranks, ",") .. "|" .. tostring(farmed.sign)
	if was and was.c == c and was.sign == sign and ns.Now() - was.at < 60 and not was.again then return was.rows, was.left, map end

	local left = { elite = 0, level = 0, skill = 0, nodes = 0, zone = 0 }
	local seen, near = {}, { map }
	for _, m in ipairs(map and d.Z[map] or {}) do near[#near + 1] = m end
	local list = candidates(d, near, level, have, lacking, seen, left, map, mine)
	-- The worth of a list, once worked out (tests without timers and small
	-- lists: at once).
	local function ready(l)
		local keys, bands = {}, {}
		if known(c, l, keys, bands) then return true end
		if ns.InCombat() then return false end
		ask(keys, bands)
		c = kept()
		return known(c, l, {}, {})
	end
	local function enough()
		local n = 0
		for _, x in ipairs(list) do
			local e = c.own[x.key]
			if not x.needs and (not x.level or x.level >= level - W.OWN) and e and e.v.own > 0 then n = n + 1 end
		end
		return n >= W.TOP
	end
	local pending = not ready(list)
	if not pending and not enough() then
		local far, skip = {}, {}
		for _, m in ipairs(near) do skip[m] = true end
		for m in pairs(d.F) do if not skip[m] then far[#far + 1] = m end end
		table.sort(far)
		local aside = { elite = 0, level = 0, skill = 0, nodes = 0, zone = 0 }
		for _, x in ipairs(candidates(d, far, level, have, lacking, seen, aside, map, mine)) do
			if level >= W.YOUNG or mine[x.key] then list[#list + 1] = x end
		end
		pending = not ready(list)
	end
	if pending then return was and was.rows or {}, was and was.left or left, map, true end

	local paces = ns.Goal and ns.Goal.Pooled and ns.Goal.Pooled(level) or {}
	local rows, order, again = {}, {}, false
	for _, x in ipairs(list) do
		local v = W.KillValue(x.key)
		if v and v.own > 0 then
			local s = d.W[x.key]
			x.v, x.travel, x.zone = v, W.Travel(map, x.map), zoneName(x.map)
			x.place = place(x.key:sub(1, 1) == "f" and (x.zone or "") or s[1], x.map, x.x, x.y)
			hourOf(x, mine[x.key], paces, level)
			again = again or v.pending
			rows[#rows + 1] = x
			order[#order + 1] = { rate = x.hour * W.SURE[x.basis] * W.BLOCK / (W.BLOCK + x.travel), level = x.level, key = x.key }
		end
	end
	-- The best W.TOP the character can farm (and as many of a skill it
	-- lacks, when asked).
	local out, own, other = {}, 0, 0
	for _, i in ipairs(W.Order(order, level)) do
		local x = rows[i]
		if x.needs then
			if other < W.TOP then out[#out + 1], other = x, other + 1 end
		elseif own < W.TOP then
			out[#out + 1], own = x, own + 1
		end
	end
	W.lists[id] = { rows = out, left = left, sign = sign, c = c, at = ns.Now(), again = again }
	return out, left, map
end

-- The herbs and veins a new gatherer would gather in the professions the
-- character lacks (W.NEW_SKILL), wherever they are within its reach: what
-- the goal's «taking up herbalism» counts. The best of each first by what
-- one is worth; { key, map, x, y, needs, v, place }. Kept as W.FarmSpots'
-- list is: nothing in it changes with a kill.
local newSkill = {}
function W.NewSkillSpots(level)
	local d = W.Ensure()
	if not d then return {} end
	level = tonumber(level) or (UnitLevel and UnitLevel("player")) or 1
	local have, maps, out = professions(), {}, {}
	local ranks = {}
	for slug, rank in pairs(have) do ranks[#ranks + 1] = slug .. rank end
	table.sort(ranks)
	local c, sign, was = kept(), level .. "|" .. table.concat(ranks, ","), newSkill
	if was.c == c and was.sign == sign and ns.Now() - was.at < 60 and not was.again then return was.rows end
	for m in pairs(d.F) do maps[#maps + 1] = m end
	table.sort(maps)
	local aside = { elite = 0, level = 0, skill = 0, nodes = 0, zone = 0 }
	local again = false
	for _, x in ipairs(candidates(d, maps, level, have, true, {}, aside)) do
		if x.needs then
			local v = W.KillValue(x.key)
			again = again or v == nil or v.pending
			if v and v.own > 0 then
				x.v, x.zone = v, zoneName(x.map)
				x.place = place(d.W[x.key][1], x.map, x.x, x.y)
				out[#out + 1] = x
			end
		end
	end
	table.sort(out, function(a, b)
		if a.v.per_kill ~= b.v.per_kill then return a.v.per_kill > b.v.per_kill end
		return a.key < b.key
	end)
	for k = #out, W.TOP + 1, -1 do out[k] = nil end
	newSkill = { rows = out, c = kept(), sign = sign, at = ns.Now(), again = again }
	return out
end

local UNIT = { c = { "a uccisione", "a kill" }, o = { "a raccolta", "a node" }, f = { "a lancio", "a cast" } }
local AN_HOUR = { c = { "%d uccisioni l'ora", "%d kills an hour" }, o = { "%d raccolte l'ora", "%d nodes an hour" }, f = { "%d lanci l'ora", "%d casts an hour" } }
local ONE_AN_HOUR = { c = { "1 uccisione l'ora", "1 kill an hour" }, o = { "1 raccolta l'ora", "1 node an hour" }, f = { "1 lancio l'ora", "1 cast an hour" } }

-- «46 uccisioni l'ora», in a kind's words.
function W.PaceWords(kind, pace)
	pace = floor(num(pace) + 0.5)
	local each = (pace == 1 and ONE_AN_HOUR or AN_HOUR)[kind] or (pace == 1 and ONE_AN_HOUR or AN_HOUR).c
	return string.format(T(each[1], each[2]), pace)
end

-- What to do for the player's own figure, in the words of Today's rows
-- («farma qui 10 minuti e ti dico quanto rende»; a node or a fishing
-- spot: gather, fish).
local MEASURE = {
	c = { "farma qui 10 minuti e ti dico quanto rende", "farm here 10 minutes and I'll tell you what it pays" },
	o = { "raccogli qui 10 minuti e ti dico quanto rende", "gather here 10 minutes and I'll tell you what it pays" },
	f = { "pesca qui 10 minuti e ti dico quanto rende", "fish here 10 minutes and I'll tell you what it pays" },
}

-- A spot's gold an hour in words, and where it comes from: «il tuo ritmo
-- qui: 46 uccisioni l'ora, su 2 sessioni: circa 6g 38s l'ora», «al tuo
-- ritmo in altri posti (46 uccisioni l'ora): circa 6g l'ora», «a 60
-- uccisioni l'ora: circa 1g 20s (da 80s a 1g 80s)». Second value: whether
-- it is measured on that spot.
function W.HourText(spot)
	local kind = spot.key:sub(1, 1)
	local pace = W.PaceWords(kind, spot.pace)
	if spot.basis == "here" then
		local own = W.OwnPace(spot.key)
		local k = own and own.k or 1
		local sessions = k == 1 and T("1 sessione", "1 session") or string.format(T("%d sessioni", "%d sessions"), k)
		return string.format(T("il tuo ritmo qui: %s, su %s: circa %s l'ora", "your pace here: %s, from %s: about %s an hour"), pace, sessions, ns.Coins(spot.hour)), true
	elseif spot.basis == "yours" then
		return string.format(T("al tuo ritmo in altri posti (%s): circa %s l'ora", "at your pace on other spots (%s): about %s an hour"), pace, ns.Coins(spot.hour)), false
	end
	local fmt = spot.learnt and T("al ritmo di altri giocatori (%s): circa %s (da %s a %s)", "at other players' pace (%s): about %s (%s to %s)")
		or T("a %s: circa %s (da %s a %s)", "at %s: about %s (%s to %s)")
	return string.format(fmt, pace, ns.Coins(spot.hour), ns.Coins(spot.low), ns.Coins(spot.high)), false
end

function W.PaceText(spot)
	local text, mine = W.HourText(spot)
	if mine then return text, true end
	-- (Farming it now: the minutes left.)
	local F = ns.Farming
	local left = F and F.MinutesToPace and F.MinutesToPace(spot.key) or 10
	if left < 10 then return text .. " · " .. string.format(T("ancora %d min qui e ti dico quanto rende", "%d more min here and I'll tell you what it pays"), left), false end
	local words = MEASURE[spot.key:sub(1, 1)] or MEASURE.c
	return text .. " · " .. T(words[1], words[2]), false
end
local SAMPLE = { c = { "su %d uccisioni", "from %d kills" }, o = { "su %d raccolte", "from %d gatherings" }, f = { "su %d lanci", "from %d casts" } }
local PAST = { c = { " · oltre %d uccisioni al giorno: circa %s", " · past %d kills a day: about %s" },
	o = { " · oltre %d raccolte al giorno: circa %s", " · past %d gatherings a day: about %s" }, f = { " · oltre %d lanci al giorno: circa %s", " · past %d casts a day: about %s" } }

-- The way to a farm spot: a click on the chat link (where the client
-- passes addon links on) or /ac farm <n>.
W.last = {}
local linksOn = false
local function attachLinks()
	if linksOn or not (EventRegistry and EventRegistry.RegisterCallback) then return linksOn end
	local ok = pcall(EventRegistry.RegisterCallback, EventRegistry, "SetItemRef", function(_, link)
		local n = type(link) == "string" and link:match("^addon:AzerothCapital:farm:(%d+)$")
		if n then ns.Safe(W.Go, tonumber(n)) end
	end, W)
	linksOn = ok
	return linksOn
end

function W.Go(n)
	local spot = W.last[tonumber(n) or 0]
	if not spot then
		ns.Print(T("Prima scrivi /ac farm: poi /ac farm 1 ti porta al primo posto.", "Type /ac farm first: then /ac farm 1 takes you to the first spot."))
		return nil
	end
	return ns.Home.GoFarm(spot.place, ns.Home.FarmWords(spot.key, W.ZoneName(spot.map)), spot.key)
end

-- /ac farm, or /ac farm <n> for the way to the n-th spot.
function W.Farm(arg, tries)
	local n = tonumber(arg)
	if n then return W.Go(n) end
	if not W.Ensure() then
		ns.Print(W.Why())
		return nil
	end
	local level = (UnitLevel and UnitLevel("player")) or 1
	local spots, left, map, pending = W.FarmSpots(level)
	if pending and #spots == 0 then
		-- The worth of the spots takes a second: the list when it is there
		-- (first those nearby, then the farther ones: asked again).
		if W.asking and not tries then return nil end
		if not tries then
			ns.Print(ns.InCombat() and T("Lo calcolo appena finisce il combattimento.", "I'll work it out once the fight is over.")
				or T("Calcolo quanto rendono i posti del tuo livello…", "Working out what the spots of your level pay…"))
		end
		tries = (tries or 0) + 1
		W.asking = tries <= 4
		if W.asking then ask({}, {}, function() W.Farm(nil, tries) end) end
		return nil
	end
	W.asking = nil
	W.last = spots or {}
	local where = map and zoneName(map)
	local far = false
	for _, x in ipairs(W.last) do far = far or x.travel > 0 end
	ns.Print(string.format(T("Dove farmare al livello %d%s, ai prezzi della casa d'aste della tua fazione:", "Where to farm at level %d%s, at your faction's auction house prices:"),
		level, where and string.format(far and T(" (%s e oltre)", " (%s and beyond)") or T(" (%s e dintorni)", " (%s and nearby)"), where) or ""))
	local priced = ns.Welcome.Prices()
	if priced == "pack" then
		print("  " .. GREY .. ns.Pack.SourceText():gsub("^%l", string.upper) .. ".|r")
	elseif not priced then
		print("  " .. GREY .. T("Nessun prezzo di questa casa d'aste: contano solo le monete e i mercanti. Apri la casa d'aste per la scansione.", "No prices of this auction house: only coins and merchants count. Open the auction house to scan it.") .. "|r")
	end
	if #W.last == 0 then
		print("  " .. T("Il catalogo non ha ancora un posto con abbastanza dati per il tuo livello.", "The catalogue has no spot with enough data for your level yet."))
	end
	local links = attachLinks()
	local measured = false
	for k, spot in ipairs(W.last) do
		local kind = spot.key:sub(1, 1)
		local u, sample = UNIT[kind] or UNIT.c, SAMPLE[kind] or SAMPLE.c
		local line = string.format("%d. %s · %s %.1f, %.1f · " .. T("circa %s %s", "about %s %s") .. " (" .. T(sample[1], sample[2]) .. ")",
			k, W.SourceText(spot.key, true) or "?", zoneName(spot.map) or "?", spot.x / 10, spot.y / 10, ns.Coins(spot.v.per_kill), T(u[1], u[2]), spot.v.kills)
		if spot.v.cap_kills then
			local past = PAST[kind] or PAST.c
			line = line .. GREY .. string.format(T(past[1], past[2]), spot.v.cap_kills, ns.Coins(spot.v.after_cap or 0)) .. "|r"
		end
		if spot.travel > 0 then line = line .. " · " .. string.format(T("~%d min di strada", "~%d min away"), spot.travel) end
		local pace, mine = W.PaceText(spot)
		measured = measured or mine
		line = line .. (mine and GOLD or GREY) .. " · " .. pace .. "|r"
		local go = T("Portami lì", "Take me there")
		if links then
			line = line .. " " .. BLUE .. "|Haddon:AzerothCapital:farm:" .. k .. "|h[" .. go .. "]|h|r"
		else
			line = line .. " " .. GREY .. string.format("(/ac farm %d: %s)", k, go:lower()) .. "|r"
		end
		print("  " .. line)
	end
	local notes = {}
	if left and left.elite > 0 then notes[#notes + 1] = string.format(T("élite e rari esclusi (%d)", "elites and rares left out (%d)"), left.elite) end
	if left and left.nodes > 0 then notes[#notes + 1] = T("nodi: l'abilità richiesta non è nota", "nodes: the skill needed is not known") end
	if measured then
		notes[#notes + 1] = T("l'oro all'ora viene dal tuo ritmo, misurato da solo nelle tue sessioni (almeno 10 minuti attivi)", "gold an hour comes from your own pace, measured by itself in your sessions (10 active minutes at least)")
	else
		notes[#notes + 1] = T("l'oro all'ora è un conto, non una misura: uccidi, raccogli o pesca almeno 10 minuti e la sessione si registra da sola, poi vale il tuo ritmo", "gold an hour is arithmetic, not a measure: kill, gather or fish for 10 minutes at least and the session records itself, then your own pace counts")
	end
	print("  " .. GREY .. table.concat(notes, "; ") .. ".|r")
	print("  " .. GREY .. W.CreditLine() .. "|r")
	return W.last
end

-- ---------------------------------------------------------------- credit

function W.CreditLine()
	return T(W.CREDIT[1], W.CREDIT[2])
end

local function count(t)
	local n = 0
	for _ in pairs(t) do n = n + 1 end
	return n
end

-- What the self-test's notes say of the catalogue: its builds and date
-- when loaded.
function W.Status()
	if data then
		return string.format("world pack: loaded, build %s (%s builds from %s), collected up to %s; %d merchants, %d items with sources, %d zones to farm",
			tostring(data.build), tostring(data.builds), tostring(data.oldest), tostring(data.collected), count(data.V), count(data.S), count(data.F))
	end
	local state = W.state or W.Installed()
	if state == "installed" then return "world pack: installed, loads at first use" end
	local probe = state ~= "unreadable" and W.Probe() or ""
	return "world pack: " .. state .. (probe ~= "" and ("; " .. probe) or "")
end

-- The app's world catalogue (AppData's `world`: { v = build, at = day })
-- when it is newer than the pack loaded: its build and day, else nil.
function W.AppNewer()
	local d = ns.AppFile and ns.AppFile()
	local w = d and type(d.world) == "table" and d.world
	if not (data and w and type(w.v) == "string" and type(w.at) == "string") then return nil end
	local newer = ns.Resale and ns.Resale.CompareBuilds(w.v, data.build) > 0
	if newer or w.at > tostring(data.collected) then return w.v, w.at end
	return nil
end

-- «, l'app ne ha uno più recente (fino al 2026-12-12)», or "".
local function appNewerText()
	local _, at = W.AppNewer()
	if not at then return "" end
	return string.format(T("; l'app ne ha uno più recente (dati fino al %s): aggiorna l'addon", "; the app holds a newer one (data up to %s): update the addon"), ns.Plain(at))
end

-- The self-test's row: { n, ok, x }.
function W.SelftestRow()
	local label = T("Catalogo del mondo (Efficient Games)", "World catalogue (Efficient Games)")
	if data then
		return { n = label, ok = true, x = string.format(T("caricato: build %s, dati fino al %s", "loaded: build %s, data up to %s"), tostring(data.build), tostring(data.collected)) .. appNewerText() }
	end
	local state = W.state or W.Installed()
	if state == "installed" or state == "combat" then
		return { n = label, ok = true, x = T("installato, si carica al primo uso", "installed, loads at first use") }
	end
	if state == "unreadable" then
		return { n = label, ok = false, x = T("spento: manca C_AddOns.LoadAddOn", "off: missing C_AddOns.LoadAddOn") }
	end
	return { n = label, ok = false, x = W.Why(state) }
end

-- /ac about: what the addon is and where its data comes from.
function W.About()
	ns.Print(string.format("Azeroth Capital %s · %s", tostring(ns.version), ns.APP_URL))
	print("  " .. T("Prezzi: la tua scansione della casa d'aste, l'app desktop (facoltativa) o Auctionator.", "Prices: your scan of the auction house, the desktop app (optional) or Auctionator."))
	local pack = ns.Pack and ns.Pack.CreditLine()
	if pack then print("  " .. pack .. ".") end
	print("  " .. W.CreditLine() .. ".")
	print("  " .. GREY .. "Data from Efficient Games (https://efficient.games), licensed under CC BY 4.0. "
		.. T("I contenuti del gioco appartengono a Blizzard Entertainment.", "Game content belongs to Blizzard Entertainment.") .. "|r")
	if data then
		print("  " .. GREY .. string.format(T("Catalogo: build %s, dati fino al %s", "Catalogue: build %s, data up to %s"), tostring(data.build), tostring(data.collected)) .. appNewerText() .. ".|r")
	end
end

-- ---------------------------------------------------------------- attach

if N then
	N.Define("world:unit", { "Tooltip delle creature: quanto vale un'uccisione", "Creature tooltip: what a kill is worth" },
		{ "si aggancia all'accesso", "attaches at login" })
end

function W.Attach()
	if not N then return end
	N.Try("world:unit", function()
		if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType and Enum.TooltipDataType.Unit then
			-- (The game lays the tooltip out and shows it right after.)
			TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Unit, function(tooltip, d) ns.Safe(W.OnUnit, tooltip, d) end)
			return true
		end
		if GameTooltip and GameTooltip.HookScript then
			ns.HookScript(GameTooltip, "OnTooltipSetUnit", function(tooltip)
				ns.Safe(W.OnUnit, tooltip)
				tooltip:Show()
			end)
			return true
		end
		return false, "TooltipDataProcessor (Unit), GameTooltip"
	end)
end

ns.On("PLAYER_LOGIN", function() W.Attach() end)
-- A load put off by combat is tried again after it.
ns.On("PLAYER_REGEN_ENABLED", function()
	if W.state == "combat" then W.state = nil end
end)
