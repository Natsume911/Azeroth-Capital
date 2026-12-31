-- The starting prices shipped with the addon (Pack.lua), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_pack.lua [Prices.lua or WorldData.lua]
--
-- With a file given, only its shape is checked (the pack
-- scripts/build-price-pack.py writes; scripts/test-all.sh passes one made
-- from synthetic data, the release the real one). Otherwise, on a small
-- pack written here: loaded a few seconds after the login, out of combat,
-- only without the app's data; this region's houses alone kept; what it
-- says of an item, with its date; nothing from the 31st day, nor for an
-- item a hotfix moved since; under the app, the player's scan and
-- Auctionator; a cap for the bargains, never the reason; never a price to
-- write in the sell window.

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
local function near(a, b) return type(a) == "number" and math.abs(a - b) < 1e-6 end
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end
local DAY, HOUR = 86400, 3600

local mock = dofile("wow_mock.lua")
local given = ...

if given then
	local ns_spots = 270
	assert(loadfile(given))()
	local d = AzerothCapitalWorldPrices
	check(type(d) == "table" and d.format == 1 and type(d.day) == "number" and type(d.date) == "string" and type(d.houses) == "table", "the file defines the pack")
	local houses, lines = 0, 0
	for market, text in pairs(d.houses) do
		houses = houses + 1
		check(market:match("^%l+/[%l%-]+/%l+$") ~= nil, "a house under the addon's name: " .. market)
		-- Read whole: every character belongs to an entry.
		local rest = text:gsub("[%l%d]+%u[%l%d][%l%d][%l%d][%l%d]", function() lines = lines + 1 return "" end)
		check(rest == "", market .. " reads to its end: " .. rest:sub(1, 20))
	end
	check(houses > 0 and lines > 0, "houses and prices in it")
	-- How the bargains turned out, when it says it.
	for market, p in pairs(d.proof and d.proof.houses or {}) do
		check(d.houses[market] ~= nil, "a proof for a house with prices: " .. market)
		for group, l in pairs(p) do
			check((group == "steady" or group == "fast") and l[1] >= 0 and l[1] <= 100 and l[2] >= 20 and type(l[3]) == "boolean", market .. ": a share of a hundred, of twenty at least")
		end
	end
	-- Where the bargains come back (Spots.lua), when it says it.
	for market, text in pairs(d.spots or {}) do
		check(d.houses[market] ~= nil, "a list for a house with prices: " .. market)
		local rest, n = text:gsub("[A-G][%l%d]+", "")
		check(rest == "" and n > 0 and n <= ns_spots, market .. ": its list reads to its end: " .. rest:sub(1, 20))
	end
	-- Read by the addon, on the pack's own day.
	mock.now = d.day * DAY + 12 * HOUR
	local ns = mock.loadAddon("../AzerothCapital")
	mock.fire("ADDON_LOADED", "AzerothCapital")
	local count = 0
	mock.fire("PLAYER_LOGIN")
	check(ns.Pack.state == "loaded" and AzerothCapitalWorldPrices == nil, "taken at the login, the file's table let go: " .. tostring(ns.Pack.state))
	for id = 1, 400000 do
		local price, sold = ns.Pack.Price(id, "eu/normal/alliance")
		if price then
			count = count + 1
			if price < 1 or price ~= math.floor(price) or not sold or sold <= 0 then check(false, "a price of whole copper and sales above none: " .. id) end
		end
	end
	check(count > 0, "the player's house has prices")
	io.write(string.format("price pack shape: %d houses, %d prices, %d of them this house's; %d passed, %d failed\n", houses, lines, count, passed, failures))
	os.exit(failures > 0 and 1 or 0)
end

-- An entry as the script writes it.
local DIGITS = "0123456789abcdefghijklmnopqrstuvwxyz"
local function base36(n, width)
	local out = ""
	repeat
		local r = n % 36
		out, n = DIGITS:sub(r + 1, r + 1) .. out, (n - r) / 36
	until n == 0
	return ("0"):rep((width or 1) - #out) .. out
end
local function house(items)
	local out, before = {}, 0
	for _, e in ipairs(items) do
		out[#out + 1] = base36(e[1] - before) .. e[2] .. base36(e[3], 2) .. base36(e[4], 2)
		before = e[1]
	end
	return table.concat(out)
end

local TODAY = 20810 -- 23 December 2026
for id, name in pairs({ [2447] = "Peacebloom", [13463] = "Dreamfoil" }) do mock.itemInfo[id], mock.cachedItems[id] = { name, 1, 5, 0, 20, 0, 7, 9, 10 }, true end
mock.now = TODAY * DAY + 18 * HOUR
local HERB, SWORD, GONE, DREAMFOIL, CLOTH = 2447, 1728, 4000, 13463, 2589
local function pack(day)
	return {
		format = 1, day = day or TODAY - 1, date = "2026-12-22",
		houses = {
			-- The sword: 123 with four zeros (123g), 0.4 a day; the herb 1s, 42 a day.
			["eu/normal/alliance"] = house({ { SWORD, "E", 123, 4 }, { HERB, "A", 100, 42 + 100 }, { CLOTH, "A", 208, 100 + 99 }, { GONE, "B", 500, 30 }, { DREAMFOIL, "B", 380, 200 + 12 } }),
			["eu/normal/neutral"] = house({ { HERB, "A", 150, 20 } }),
			["us/normal/alliance"] = house({ { HERB, "A", 700, 20 } }),
		},
	}
end

-- The folder is installed and loads on demand.
local loads = 0
C_AddOns.GetAddOnInfo = function(name) if name == "AzerothCapital_World" then return name, "World", "", true, nil end return nil, nil, nil, false, "MISSING" end
C_AddOns.LoadAddOn = function(name)
	if name ~= "AzerothCapital_World" then return false, "MISSING" end
	loads = loads + 1
	AzerothCapitalWorldPrices = pack()
	mock.fire("ADDON_LOADED", "AzerothCapital_World")
	return true
end
local waits = {}
C_Timer.After = function(s, f) if s >= 1 then waits[#waits + 1] = { s, f } else f() end end
local function wait() local w = waits waits = {} for _, x in ipairs(w) do x[2]() end end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
AzerothCapitalAppData = nil
AzerothCapitalDB.settings.autoScan = false
mock.fire("PLAYER_LOGIN")
local P, H, S, G = ns.Pack, ns.History, ns.Scan, ns.Guard
local ALLIANCE, NEUTRAL = "eu/normal/alliance", "eu/normal/neutral"

-- ------------------------------------------------------------ loading
do
	check(loads == 0 and ns.GetPrice(HERB) == nil, "nothing loaded at the login itself")
	local free = InCombatLockdown
	InCombatLockdown = function() return true end
	wait()
	check(loads == 0 and P.state == nil, "never in combat: " .. tostring(P.state))
	InCombatLockdown = free
	wait()
	check(loads == 1 and P.state == "loaded", "loaded when the fight ends: " .. tostring(P.state))
	check(AzerothCapitalWorldPrices == nil, "the file's table is let go")
	check(P.Price(HERB, "us/normal/alliance") == nil, "another region's houses are not kept")
	check(P.Load() and loads == 1, "loaded once")
end

-- ---------------------------------------------------- what it says
do
	local price, sold, at = P.Price(SWORD, ALLIANCE)
	check(price == 1230000 and near(sold, 0.4) and at == (TODAY - 1) * DAY, "a price, the units a day, the date")
	price, sold = P.Price(HERB, ALLIANCE)
	check(price == 100 and near(sold, 42), "a small price as it is")
	check(near(select(2, P.Price(CLOTH, ALLIANCE)), 99) and P.Price(HERB, NEUTRAL) == 150, "Blackwater has its own")
	check(P.Price(999, ALLIANCE) == nil and P.Price(nil, ALLIANCE) == nil and P.Price(HERB, nil) == nil, "nothing for what it does not have")
	-- The first login, nothing scanned: prices all the same, and their source.
	local min, market, day = ns.GetPrice(HERB)
	check(min == 100 and market == 100 and near(day, 42), "a price before the first scan: " .. tostring(min))
	check(ns.PriceSource(HERB) == "pack" and ns.SalesSource(HERB) == "pack", "and it says where it comes from")
	check(AzerothCapitalAPI.GetPrice(HERB) == nil, "other addons are not told it is a price on sale")
	local s = H.Sales(HERB, ALLIANCE)
	check(s and s.basis == "about" and near(s.day, 42) and s.hours == 0 and s.chance > 0.95, "sales a day: about, no hour watched")
	check(H.Sales(SWORD).chance > 0.4 and H.Sales(SWORD).chance < 0.5, "one that sells every two or three days: under one chance in two within two")
	local usual, from = H.Usual(HERB, ALLIANCE)
	check(usual == 100 and from == "pack", "a usual price that says it is the pack's")
	check(ns.Usual(HERB) == nil, "never the week's usual price the prices to sell at are held to")
	local tip = mock.newTooltip()
	IsShiftKeyDown = function() return true end
	ns.TooltipLines(tip, CLOTH)
	IsShiftKeyDown = nil
	local text = table.concat(tip.lines, "\n")
	check(has(text, "Se ne vendono circa 99 al giorno (settimana fino al 22 dic)"), "the tooltip's sales a day: " .. text)
	check(has(text, "Dati: prezzi di partenza del 22 dic (API di Blizzard)"), "and where the prices come from: " .. text)
	ns.SetLanguage("en")
	check(P.SourceText() == "starting prices of 22 Dec (Blizzard's API)" and P.WeekText() == "week to 22 Dec", "in English")
	ns.SetLanguage("it")
	-- With prices beside every item, nothing says that there are none.
	check(ns.Terminal.Footer():find("Prezzi di partenza del 22 dic (API di Blizzard)", 1, true) == 1, "the terminal's foot says which prices: " .. ns.Terminal.Footer())
	local W, now = ns.World, mock.now
	local rec = { m = 1429, at = now - 1800, e = now, s = 1800, k = 10, c = 0, src = { c117 = "10;0;" .. HERB .. ":10" } }
	check(has(ns.Farming.LineText(rec, "en"), "at the usual prices (~") and not has(ns.Farming.LineText(rec, "en"), "at merchants' prices"), "a session's loot, at the usual prices: " .. ns.Farming.LineText(rec, "en"))
	local ensure, spots = W.Ensure, W.FarmSpots
	W.Ensure, W.FarmSpots = function() return {} end, function() return {}, nil, 1429 end
	mock.printed = {}
	W.Farm()
	text = table.concat(mock.printed, "\n")
	check(has(text, "Prezzi di partenza del 22 dic (API di Blizzard).") and not has(text, "contano solo le monete e i mercanti"), "/ac farm: the prices it counted: " .. text)
	W.Ensure, W.FarmSpots = ensure, spots
	mock.printed = {}
	ns.Command("price " .. HERB)
	check(has(table.concat(mock.printed, "\n"), "di solito") and not has(table.concat(mock.printed, "\n"), "minimo"), "/ac price: what it usually sold for, no lowest price: " .. table.concat(mock.printed, " / "))
	mock.printed = {}
	ns.Command("about")
	check(has(table.concat(mock.printed, "\n"), "Prezzi di partenza: API ufficiale di Blizzard"), "/ac about credits the source")
end

-- ------------------------------------------- what is sold, never written
do
	local v = G.Outlet(HERB)
	check(v and v.outlet == "auction" and v.ask == 100, "before the first scan the item is worth its starting price, not a merchant's")
	local ask, _, _, source = G.Ask(HERB)
	check(ask == 100 and source == "pack", "the one valuation says so")
	check(G.SellPrice(HERB, 5) == nil, "no price to sell at is written from it")
	check(G.SourceText("pack") == "confronto con i prezzi di partenza (settimana fino al 22 dic)", "the guard says what it compares with")
	-- At Blackwater: that house's own.
	mock.position = { map = 1434, x = 0.27, y = 0.77, name = "Stranglethorn" }
	check(select(1, ns.GetPrice(HERB)) == 150, "at Blackwater, Blackwater's: " .. tostring(ns.GetPrice(HERB)))
	mock.position = nil
end

-- --------------------------------------------------------- fresher first
local function item(levels, mv)
	local flat, units = {}, 0
	for _, l in ipairs(levels) do
		flat[#flat + 1], flat[#flat + 2] = l[1], l[2]
		units = units + l[2]
	end
	return { levels[1][1], units, #levels, mv or levels[1][1], flat }
end
do
	-- Auctionator's prices of today win over it.
	Auctionator = { API = { v1 = { CreateShoppingList = function() end, GetAuctionPriceByItemID = function(_, id) return id == HERB and 130 or nil end, GetAuctionAgeByItemID = function() return 0 end } } }
	check(ns.GetPrice(HERB) == 130 and ns.PriceSource(HERB) == "auctionator", "Auctionator's price of today before it")
	Auctionator = nil
	-- The player's own scan wins; what nobody sells now keeps the starting
	-- price, and buying it is not offered at it.
	AzerothCapitalDB.scan = { at = mock.now - 600, market = ALLIANCE, listings = 1, items = { [HERB] = item({ { 90, 10 }, { 95, 5 } }, 92) } }
	ns.Touch()
	check(ns.GetPrice(HERB) == 90 and ns.PriceSource(HERB) == "scan", "the player's own scan before it")
	check(ns.GetPrice(GONE) == 5000 and ns.PriceSource(GONE) == "pack" and ns.NobodySells(GONE) and not ns.NobodySells(HERB), "an item nobody sells now: what it is worth, known not to be on sale")
	AzerothCapitalDB.schematics = { [1] = { out = SWORD, name = "Sword", min = 1, max = 1, r = { { GONE, 1 } } }, [2] = { out = SWORD, name = "Sword", min = 1, max = 1, r = { { HERB, 1 } } } }
	check(ns.CraftQueue.Value(1).profit == nil and ns.CraftQueue.Value(2).profit ~= nil, "a craft that needs what nobody sells has no profit said")
	AzerothCapitalDB.schematics, AzerothCapitalDB.scan = {}, nil
	-- The app's data: its prices, and the pack is not even loaded.
	AzerothCapitalAppData = { version = 3, generated = mock.now, market = ALLIANCE, prices = { [HERB] = { 80, 85, 300 } } }
	ns.Touch()
	check(ns.GetPrice(HERB) == 80 and ns.PriceSource(HERB) == "app", "the app's prices before it")
	P.Reset()
	check(P.Load() == false and P.state == "app" and loads == 1, "with the app's data it is not loaded")
	AzerothCapitalWorldPrices = pack()
	mock.fire("ADDON_LOADED", "AzerothCapital_World")
	check(AzerothCapitalWorldPrices == nil and P.Price(HERB, ALLIANCE) == nil, "loaded for its places all the same: the prices are let go")
	-- The app's prices are already days old: the pack waits, and is taken
	-- when they stand aside for a scan of the player's own (Scan.lua).
	P.Reset()
	AzerothCapitalAppData.generated = mock.now - 3 * DAY
	AzerothCapitalWorldPrices = pack()
	mock.fire("ADDON_LOADED", "AzerothCapital_World")
	check(P.state == "app" and P.Price(HERB, ALLIANCE) == nil and ns.PriceSource(HERB) == "app", "days old: still the app's prices alone")
	mock.replicate = { { itemID = HERB, count = 5, buyout = 450 } }
	ns.Scan.atAuctionHouse = true
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	ns.Scan.atAuctionHouse = false
	mock.replicate = {}
	check(ns.AppAside() and P.state == "loaded" and P.Price(HERB, ALLIANCE) == 100, "a scan of this house: the starting prices are there, as without the app: " .. tostring(P.state))
	check(ns.GetPrice(HERB) == 90 and ns.PriceSource(GONE) == "pack", "the scan's price, and the pack's for what nobody sells")
	AzerothCapitalDB.scan, AzerothCapitalDB.history, AzerothCapitalDB.levels = nil, nil, nil
	AzerothCapitalAppData = nil
	P.Reset()
	AzerothCapitalWorldPrices = pack()
	check(P.Load() and P.Price(HERB, ALLIANCE) == 100, "without it, taken")
	ns.Touch()
end

-- ------------------------------------------------- a cap for bargains
do
	AzerothCapitalDB.history, AzerothCapitalDB.scans = nil, nil
	mock.player.money = 10000000
	-- The very first scan. The herb: 70 under today's market value of 100 and
	-- the starting price: a bargain. The cloth: 150, under today's market
	-- value of 300 but not under the starting price of 208 less 20 %: none.
	local scan = { at = mock.now - 60, market = ALLIANCE, listings = 1, items = {
		[HERB] = item({ { 70, 5 }, { 100, 50 } }, 100),
		[CLOTH] = item({ { 170, 5 }, { 300, 50 } }, 300),
		-- Dear today: 20 % under the starting price, not under today's value.
		[GONE] = item({ { 3900, 5 }, { 4000, 50 } }, 4000),
		-- Not in the pack, no usual price of its own yet.
		[765] = item({ { 10, 5 }, { 100, 50 } }, 100),
	} }
	H.Record(scan)
	AzerothCapitalDB.scan = scan
	ns.Touch()
	local deals = {}
	for _, l in ipairs(H.Deals(ALLIANCE)) do deals[l.i] = l end
	check(deals[HERB] and deals[HERB].sell == 98 and deals[HERB].n == 5, "a bargain on the first scan, under both prices")
	check(deals[CLOTH] == nil, "the starting price caps what today's market says")
	check(deals[GONE] == nil, "under the starting price alone: no reason to buy")
	check(deals[765] == nil, "no usual price of any kind: nothing said")
	-- To carry to Blackwater: only what its own scan saw on sale.
	AzerothCapitalDB.scans = { [NEUTRAL] = { at = mock.now - HOUR, market = NEUTRAL, listings = 1, items = {} } }
	check(#H.WorkCarry(ALLIANCE, NEUTRAL, scan, AzerothCapitalDB.scans[NEUTRAL]) == 0, "a trade never rests on the starting price alone")
	AzerothCapitalDB.scans, AzerothCapitalDB.scan = nil, nil
end

-- ------------------------------------------------- a hotfix, and old age
do
	check(P.Price(DREAMFOIL, ALLIANCE) == 3800, "a herb whose level moved before the pack: its price is the new level's")
	P.Reset()
	AzerothCapitalWorldPrices = pack(20803) -- 16 December, the day before the herbs doubled
	P.Load()
	check(P.Price(DREAMFOIL, ALLIANCE) == nil and P.Price(SWORD, ALLIANCE) == 1230000, "moved after it: no starting price for that herb")
	P.Reset()
	AzerothCapitalWorldPrices = pack(TODAY - 30)
	P.Load()
	check(P.Price(SWORD, ALLIANCE) == 1230000, "thirty days after its date it still answers")
	mock.now = mock.now + DAY
	check(P.Price(SWORD, ALLIANCE) == nil and ns.GetPrice(SWORD) == nil and P.Stamp() == 0 and P.CreditLine() == nil, "from the 31st day it does not")
	mock.now = mock.now - DAY
	-- A file of another shape.
	P.Reset()
	AzerothCapitalWorldPrices = { format = 9 }
	check(P.Load() == false and P.state == "invalid" and P.Price(HERB, ALLIANCE) == nil, "a file it cannot read: nothing")
end

-- ------------------------------------------ how the bargains turned out
do
	local E = ns.Proof
	P.Reset()
	AzerothCapitalAppData = nil
	mock.now = TODAY * DAY + 10 * HOUR
	local file = pack()
	file.proof = { since = (TODAY - 6) * DAY + 100, houses = { [ALLIANCE] = { steady = { 89, 581, false }, fast = { 93, 120, true } }, ["us/normal/alliance"] = { fast = { 50, 50, true } } } }
	AzerothCapitalWorldPrices = file
	check(P.Load() and P.Proof("us/normal/alliance") == nil, "this region's alone")
	local day, upTo = H.DayText(TODAY - 6), H.DayText(file.day)
	check(E.Text({ i = SWORD, sold = 60 }) == "Occasioni come questa in questa casa d'aste dal " .. day .. ": 93 su 100 sono tornate al prezzo di rivendita entro 3 giorni (120 seguite fino al " .. upTo .. ").", "the record's start and the day it is of: " .. tostring(E.Text({ i = SWORD, sold = 60 })))
	check(E.Short({ i = SWORD, sold = 6 }) == "89 su 100 riuscite", "by its sales a day: " .. tostring(E.Short({ i = SWORD, sold = 6 })))
	mock.now = (TODAY + 31) * DAY
	check(E.Text({ i = SWORD, sold = 60 }) == nil, "gone with the prices, after thirty days")
	mock.now = TODAY * DAY + 10 * HOUR
	-- With the app's data, the app's numbers; old ones say nothing.
	AzerothCapitalAppData = { version = 3, generated = mock.now, market = ALLIANCE, prices = { [SWORD] = { 1, 1, 70 }, [HERB] = { 1, 1, 9000 } }, deals = {}, proof = { at = mock.now - DAY, steady = { 88, 581, false }, fast = { 91, 120, true } } }
	ns.Touch()
	check(E.Short({ i = SWORD }) == "88 su 100 riuscite" and E.Short({ i = HERB }) == "91 su 100 riuscite", "the item's sales a day, when the line has none")
	check(E.Of(nil).p == 88, "sales not known: the lower of the two")
	check(E.Text({ i = HERB }) == "Occasioni come questa in questa casa d'aste negli ultimi 7 giorni: 91 su 100 sono tornate al prezzo di rivendita entro 3 giorni (120 seguite).", tostring(E.Text({ i = HERB })))
	check(has(E.Text({ i = SWORD }), "in tutte le case d'asta"), "too few at this house: every house's")
	check(E.Text({ i = HERB, vendor = true }) == nil and E.Text({ i = HERB, de = true }) == nil, "not for a merchant's price, nor for what is disenchanted")
	AzerothCapitalAppData.proof.fast[2] = 19
	check(E.Text({ i = HERB }) == nil, "too few followed: nothing")
	AzerothCapitalAppData.proof = { at = mock.now - 15 * DAY, fast = { 91, 120, true } }
	check(E.Text({ i = HERB }) == nil, "two weeks old: nothing")
	AzerothCapitalAppData.proof = { fast = "x" }
	check(E.Text({ i = HERB }) == nil, "a shape it does not know: nothing")
	AzerothCapitalAppData.proof = nil
	check(E.Text({ i = HERB }) == nil and E.Short({ i = HERB }) == nil, "an older app: nothing")
	AzerothCapitalAppData = nil
end

io.write(string.format("pack tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
