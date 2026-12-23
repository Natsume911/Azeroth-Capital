-- A new player's first days, on the simulated client: what the screens say
-- must be true for this character, possible now and said once.
--
--   cd addon/tests && lua5.1 test_newplayer.lua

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
local function plain(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- A login: the simulated client from the start, `before` run before the
-- addon loads. Timers that wait are kept in `mock.timers` with `hold`.
local function login(o)
	o = o or {}
	for _, g in ipairs({ "AzerothCapitalDB", "AzerothCapitalAppData", "AzerothCapitalWorldData", "AzerothCapitalWorldPrices", "Auctionator", "TomTom" }) do _G[g] = nil end
	local mock = dofile("wow_mock.lua")
	mock.player = { guid = "Player-0000-DEMO0001", name = "Demo", surname = "", faction = "Alliance", race = "Human", class = "WARRIOR", level = 60, money = 100000 }
	for k, v in pairs(o.player or {}) do mock.player[k] = v end
	mock.containers = { [0] = o.bags or {} }
	mock.owned, mock.mail, mock.merchant = {}, {}, {}
	if o.now then mock.now = o.now end
	GetLocale = function() return o.locale or "enUS" end
	-- (No profession unless given: { { name, rank, max }, … }.)
	GetProfessions = function() local p = o.profs or {} return p[1] and 1, p[2] and 2 end
	GetProfessionInfo = function(i) local p = (o.profs or {})[i] if p then return p[1], 0, p[2], p[3], 0, 0, 100 + i end end
	C_Item.GetItemCount = function(id)
		local n = 0
		for bag = 0, 5 do for _, e in pairs(mock.containers[bag] or {}) do if e.itemID == id then n = n + (e.stackCount or 1) end end end
		return n
	end
	if o.before then o.before(mock) end
	AzerothCapitalDB = nil
	local ns = mock.loadAddon("../AzerothCapital")
	if o.save then
		AzerothCapitalDB = o.save
		o.save.schema = ns.SCHEMA
		for _, k in ipairs({ "characters", "schematics", "points", "settings" }) do o.save[k] = o.save[k] or {} end
	end
	mock.fire("ADDON_LOADED", "AzerothCapital")
	mock.fire("PLAYER_LOGIN")
	mock.fire("PLAYER_ENTERING_WORLD", true, false)
	return ns, mock
end

-- What the addon adds to an item's tooltip, its lines joined.
local function tooltip(mock, id)
	local tt = mock.newTooltip(mock.link(id))
	for _, hook in ipairs(mock.tooltipHooks) do hook(tt, { id = id, type = 0 }) end
	for i, l in ipairs(tt.lines) do tt.lines[i] = plain(l) end
	return table.concat(tt.lines, "\n")
end

-- ------------------------------------- a visit to Blackwater's auction house
-- The newest scan is of another house (Blackwater's, or the other faction's
-- by a second character): this character's own house keeps its scan and its
-- advice.
do
	local now = 1784894400
	local function scan(market, at, price) return { market = market, at = at, listings = 9, items = { [12360] = { price, 40, 300, price, { price, 40 }, 40 }, [765] = { price, 40, 300, price, { price, 40 }, 40 } } } end
	local ns, mock = login({ now = now, bags = { { itemID = 12360, stackCount = 5 } }, save = { scan = scan("eu/normal/neutral", now - 600, 30000), scans = { ["eu/normal/alliance"] = scan("eu/normal/alliance", now - 3600, 20000) }, settings = { autoScan = false } } })
	check(ns.Scan.Market() == "eu/normal/alliance" and ns.Scan.Last().market == "eu/normal/neutral", "away from the goblins, the newest scan is Blackwater's")
	check(ns.GetPrice(12360) == 20000, "the price is the faction house's")
	check(ns.Guard.Ask(12360) == 20000, "what a post can ask, from the same scan: " .. tostring((ns.Guard.Ask(12360))))
	check(ns.Guard.BookFor(12360) ~= nil, "the listings of the faction house's scan too")
	check(has(tooltip(mock, 12360), "Sell 5 at"), "the tooltip still says what to do with it: " .. tooltip(mock, 12360))
	check(#ns.NativeAuction.Posts() == 1, "and it is still among what to post")
	check(ns.Planner.Env("alchemy").source == "scan", "the path's prices are the faction house's scan")
	-- The auction house opened: its own scan is an hour old, whatever was
	-- read at the goblins' ten minutes ago.
	ns.db.settings.autoScan = true
	mock.now = now + 600
	check(ns.Scan.AutoScanDue(), "its prices are read again when it opens")
end

-- ------------------------------------------- the merchant a player is sent to
-- The same goods at the same price from three merchants of the catalogue:
-- the nearest one, never one in a zone far over the character's level, and
-- only as many as the gold pays for.
do
	local now = 1784894400
	local GOODS = 990504
	local function merchants(level, money, map)
		return login({ now = now, player = { level = level, money = money }, before = function(mock)
			mock.itemInfo[GOODS] = { "Demo Goods", 1, 5, 0, 20, 25, 7, 11, 0 }
			mock.cachedItems[GOODS] = true
			mock.position = { map = map or 1429, x = 0.5, y = 0.5, name = "Elwynn Forest" }
			local levels = { [1429] = { 1, 10 }, [1436] = { 6, 20 }, [1437] = { 20, 30 }, [1452] = { 53, 60 } }
			C_Map.GetMapInfo = function(id) return { mapID = id, name = ({ [1429] = "Elwynn Forest", [1436] = "Westfall", [1437] = "Wetlands", [1452] = "Winterspring" })[id], parentMapID = id == 1452 and 1414 or (id > 1415 and 1415 or 0), mapType = id > 1415 and 3 or 2 } end
			C_Map.GetMapLevels = function(id) local l = levels[id] or { 0, 0 } return l[1], l[2], 0, 0 end
			dofile("world_fixture.lua")
			local b, goods = "1.60.1.71309", { GOODS, 500, 5, 0 }
			AzerothCapitalWorldData.V = { [10] = { "Demo Far", 1437, 1, 1, 1, b, goods }, [20] = { "Demo Snow", 1452, 1, 1, 0, b, goods }, [30] = { "Demo Near", 1429, 1, 1, 1, b, goods }, [40] = { "Demo Next", 1436, 1, 1, 1, b, goods } }
			AzerothCapitalWorldData.Z = { [1429] = { 1436 }, [1436] = { 1429 } }
			AzerothCapitalWorldData.F[1437], AzerothCapitalWorldData.F[1452] = {}, {}
		end, save = { settings = { autoScan = false }, client = { build = "1.60.1.71309" }, scan = { market = "eu/normal/alliance", at = now - 60, listings = 9, items = { [GOODS] = { 900, 60, 90, 900, { 900, 60 }, 60 } } },
			history = { ["eu/normal/alliance"] = { day = math.floor(now / 86400), items = {} } } } })
	end
	local function row(ns)
		for _, o in ipairs(ns.Home.Opportunities(20)) do if o.kind == "resale" then return o end end
	end
	local was = nil
	local function only(ns, sold)
		was = ns.Guard.Ask
		ns.Guard.Ask = function(id) if id == GOODS then return 900, 900, sold, "scan" end return was(id) end
	end
	local ns, mock = merchants(5, 100000)
	only(ns, 40)
	local o = ns.Resale.OwnLines()[1]
	check(o and o.m == "Demo Near" and o.place.map == 1429, "the merchant beside the player, not the first of the catalogue: " .. tostring(o and o.m))
	local r = row(ns)
	check(r and r.where == "Demo Near (Elwynn Forest, from the catalogue)", "and where he is, in the row: " .. tostring(r and r.where))
	check(r and r.minutes < 5, "minutes of a merchant on this map: " .. tostring(r and r.minutes))
	-- The next zone: his neighbour there, from the same list.
	mock.position = { map = 1436, x = 0.5, y = 0.5, name = "Westfall" }
	check(ns.Resale.OwnLines()[1].m == "Demo Next", "in the next zone, the one there")
	-- None near: a zone the level cannot reach is not proposed, and one
	-- across the continent counts its way.
	ns, mock = merchants(5, 100000)
	AzerothCapitalWorldData = nil
	only(ns, 40)
	local offers = ns.World.Offers
	ns.World.Offers = function() local out = {} for _, x in ipairs(offers()) do if x.npc <= 20 then out[#out + 1] = x end end return out end
	check(#ns.Resale.OwnLines() == 0, "level 5: neither the Wetlands' innkeeper nor Winterspring's")
	mock.player.level = 23
	o = ns.Resale.OwnLines()[1]
	check(o and o.m == "Demo Far", "level 23: the Wetlands' one, not Winterspring's")
	ns.Touch()
	r = row(ns)
	check(r and r.minutes > 10, "with the way there counted: " .. tostring(r and r.minutes))
	-- As many as the gold pays for, whole purchases of the merchant's five.
	ns = merchants(5, 1100)
	only(ns, 60)
	r = row(ns)
	check(r and r.what == "10× Demo Goods: merchant to auction" and r.cost == 1000, "11 silver: ten of them, not fifteen: " .. tostring(r and r.what))
	-- One copper: nothing the player cannot buy as a thing to do.
	ns, mock = merchants(5, 1)
	only(ns, 60)
	r = row(ns)
	check(r and r.later and has(r.what, "when you have") and ns.Home.Action(r) == nil, "a copper: last in the list, with the gold it asks: " .. tostring(r and r.what))
	for _, t in ipairs(ns.Session.Tasks()) do check(t.key ~= "resale", "and never the guide's next step: " .. tostring(t.title)) end
	-- The goal counts the same trip wherever the character stands.
	check(ns.Goal ~= nil, "the goal is there")
end

print(string.format("test_newplayer: %d checks, %d failures", passed, failures))
os.exit(failures == 0 and 0 or 1)
