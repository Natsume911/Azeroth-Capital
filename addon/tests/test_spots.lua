-- The bargains there are now (Spots.lua), against the simulated client with
-- Lua 5.1:
--
--   cd addon/tests && lua5.1 test_spots.lua
--
-- The items bargains come back on, from the app's data or from the starting
-- prices' list; a bargain of the app that a newer scan or search saw go up
-- leaves the list, an item seen under its ceiling enters it, the player's
-- own auctions never; the one click that asks for them all: ninety a
-- search, each after the answer of the one before, the game's own list left
-- on the ones found; an answer that is another search's, one that never
-- comes, a client without the search.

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
local function has(s, part) return type(s) == "string" and s:find(part, 1, true) ~= nil end

local LOTUS, HERB, SWORD, ORE = 8831, 2447, 7000, 2770
mock.itemInfo[SWORD] = { "Plain Sword", 2, 27, 20, 1, 1500, 2, 7, 2 }
C_Item.GetItemInfoInstant = function(id) return id, "", "", "", 1, id == SWORD and 2 or 7, 9 end

-- The timers wait for the test (`tick`: those due after `s` seconds).
local timers = {}
C_Timer.After = function(s, f) timers[#timers + 1] = { at = mock.now + s, f = f } end
local function tick(s)
	mock.now = mock.now + s
	local due = {}
	for k = #timers, 1, -1 do if timers[k].at <= mock.now then table.insert(due, 1, table.remove(timers, k)) end end
	for _, t in ipairs(due) do t.f() end
end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
local P, Q, S, A = ns.Spots, ns.Queue, ns.Scan, ns.NativeAuction
local ah = mock.installBlizzardFrames()
mock.player.money = 10000000
local HOUSE = "eu/normal/alliance"

local function spot(i, k, max, sell, net, n, name)
	return { i = i, k = k, n = n or 10, max = max, sell = sell, net = net, sold = 40, name = name or ("Item " .. i) }
end
local function app(spots, deals)
	AzerothCapitalAppData = {
		version = 2, generated = mock.now - 3000, priced = mock.now - 3600, basis = mock.now - 3000, market = HOUSE,
		prices = { [LOTUS] = { 1000, 1000, 40 }, [HERB] = { 100, 100, 400 } },
		shopping = {}, posts = {}, crafts = {}, notices = {}, characters = {},
		deals = deals or {}, spots = spots,
	}
	ns.Touch()
end
local function deal(id, list)
	for _, l in ipairs(list or Q.AppDeals()) do if l.i == id then return l end end
	return nil
end
local function flash() return mock.onScreen[#mock.onScreen] or "" end
-- What the auction house answers: { item, lowest, units, level }.
local function answer(...)
	mock.browse = {}
	for _, r in ipairs({ ... }) do
		mock.browse[#mock.browse + 1] = { itemKey = { itemID = r[1], itemLevel = r[4] or 0, itemSuffix = 0, battlePetSpeciesID = 0 }, minPrice = r[2], totalQuantity = r[3] or 1 }
	end
	mock.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
end

-- =====================================================================
-- 1. The list kept true, with the app
-- =====================================================================
app({ spot(LOTUS, 6, 780, 980, 931, 10, "Purple Lotus"), spot(HERB, 5, 78, 98, 93, 100, "Peacebloom"), spot(SWORD, 2, 5000, 7000, 6650, 1, "Plain Sword") },
	{ { i = ORE, n = 20, max = 200, sell = 250, p = 900, u = 20, name = "Copper Ore" }, { i = HERB, n = 50, max = 78, sell = 98, p = 100, u = 5, name = "Peacebloom" } })
do
	check(#P.List() == 3 and P.List()[1].i == LOTUS, "the app's list for this house, in its order")
	check(#P.Live() == 0 and #Q.AppDeals() == 2, "nothing newer seen: the app's bargains as they are")
	check(deal(ORE).at == mock.now - 3600 and AzerothCapitalAppData.deals[1].at == nil, "each says when its price was read; the app's own lines untouched")

	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	-- A search of the player's: the ore went up, the herb is still there,
	-- the lotus fell under its ceiling.
	mock.now = mock.now + 60
	answer({ ORE, 260, 500 }, { HERB, 60, 900 }, { LOTUS, 700, 30 })
	local list = Q.AppDeals()
	check(deal(ORE, list) == nil, "a bargain a newer search saw over its ceiling leaves the list")
	check(deal(HERB, list) and deal(HERB, list).p == 100 and deal(HERB, list).at == mock.now, "one still there stays as the app wrote it, seen now")
	local lotus = deal(LOTUS, list)
	check(lotus and lotus.max == 780 and lotus.sell == 980 and lotus.n == 10 and lotus.live and lotus.at == mock.now, "an item of the list seen under its ceiling enters it")
	check(lotus and lotus.p == 231 and lotus.u == 1, "the search tells one price: the profit of the one unit known at it: " .. tostring(lotus and lotus.p))
	-- It is in the list to buy and in the terminal's bargains.
	local line
	for _, e in ipairs((Q.BuyList())) do if e.i == LOTUS then line = e end end
	check(line and line.kind == "deal" and line.need == 10 and line.max == 780, "and is asked in the list over the search")
	check(deal(LOTUS, (ns.Terminal.Deals())) ~= nil, "and is among the terminal's bargains")

	-- The player's own auction is no bargain.
	local open = ns.Auctions.Open
	ns.Auctions.Open = function() return { { item = LOTUS, price = 700, qty = 5, at = mock.now - 60, hours = 24, house = "f" } } end
	ns.Touch()
	check(deal(LOTUS) == nil, "the lowest price is this character's own auction: no bargain")
	ns.Auctions.Open = open
	ns.Touch()

	-- An hour later the price seen makes no bargain any more.
	mock.now = mock.now + 3601
	ns.Touch()
	check(#P.Live() == 0 and deal(LOTUS) == nil, "a price seen an hour ago makes no bargain of its own")
	-- A scan says how many there are under the ceiling, and what is not on
	-- sale any more.
	ns.db.scan = { at = mock.now, market = HOUSE, listings = 5000, items = { [LOTUS] = { 600, 40, 5, 1000, { 600, 4, 700, 3, 900, 33 } }, [ORE] = { 190, 5, 1, 250, { 190, 5 } } } }
	ns.Touch()
	lotus = deal(LOTUS)
	check(lotus and lotus.u == 7 and lotus.p == 7 * 931 - 4 * 600 - 3 * 700, "a scan counts the units under the ceiling: " .. tostring(lotus and lotus.p))
	check(deal(HERB) == nil and deal(ORE) ~= nil, "a bargain with nothing on sale at a newer scan leaves the list")
	ns.db.scan = nil
	-- Another house's data: its list is not for here.
	AzerothCapitalAppData.market = "eu/normal/horde"
	ns.Touch()
	check(#P.List() == 0 and not P.Can(), "the app's list is for its own house alone")
end

-- =====================================================================
-- 2. One click asks for all of them
-- =====================================================================
do
	local many = {}
	for k = 1, 200 do many[k] = spot(k == 1 and LOTUS or k == 2 and SWORD or 100000 + k, 5, 780, 980, 931, 10) end
	many[2].max, many[2].sell, many[2].net, many[2].n = 5000, 7000, 6650, 1
	app(many)
	A.RefreshChips()
	local b = A.special.find
	check(b and b:IsShown() and has(b.text:GetText(), "Cerca gli affari"), "the button is on the strip over the search")
	mock.keySearches, mock.onScreen = {}, {}
	mock.throttled = true
	check(P.Check() == "started" and #mock.keySearches == 0, "the client busy: the check waits")
	mock.throttled = false
	mock.fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
	check(#mock.keySearches == 1 and #mock.keySearches[1] == 90, "ninety items in the first search")
	check(P.Check() == "running" and #mock.keySearches == 1, "a second click while it runs asks nothing more")
	check(has(b.text:GetText(), "Cerco") and has(b.text:GetText(), "0 di 200"), "the button says how far it is: " .. tostring(b.text:GetText()))
	-- Another search's answer (the player's) is not ours.
	answer({ HERB, 50, 10 })
	check(#mock.keySearches == 1 and P.run ~= nil, "an answer with other items is another search's: still waiting")
	-- The game's list just emptied is no answer: nothing is "not on sale".
	answer()
	check(#mock.keySearches == 1 and P.run ~= nil and P.run.asked == 0, "an empty list for ninety things that sell: still waiting")
	mock.now = mock.now + 1
	answer({ LOTUS, 700, 30 }, { 100003, 900, 5 })
	check(#mock.keySearches == 2 and #mock.keySearches[2] == 90, "the answer came: the next ninety")
	answer({ 100120, 500, 1 })
	check(#mock.keySearches == 3 and #mock.keySearches[3] == 20, "then the rest")
	answer()
	check(#mock.keySearches == 4 and #mock.keySearches[4] == 2, "at the end the game's own list is left on the bargains found")
	check(P.run == nil and P.last.n == 200 and P.last.found == 2, "done: what was asked and found is kept")
	check(has(flash(), "2 affari adesso, su 200 oggetti controllati"), "and said: " .. flash())
	check(deal(LOTUS) and deal(100120) and not deal(100003), "the ones under their ceiling are bargains now")
	tick(1)
	local shown = false
	for _, c in ipairs(A.bar.chips) do if c.entry and c.entry.i == LOTUS then shown = true end end
	check(shown and has(b.text:GetText(), "Cerca gli affari"), "and are on the strip, the button ready again")
	-- The next check says it is gone.
	mock.now = mock.now + 30
	check(P.Check() == "started", "again")
	answer({ 100003, 900, 5 })
	answer({ 100120, 500, 1 })
	answer()
	check(deal(LOTUS) == nil and has(flash(), "Un affare adesso"), "an item asked for and not in the answer is not on sale: " .. flash())
	-- Gear has a key for each item level: no answer is no proof.
	mock.keySearches = {}
	P.Check()
	local key
	for _, k in ipairs(mock.keySearches[1]) do if k.itemID == SWORD then key = k end end
	check(key ~= nil, "a piece of gear is asked for too")
	-- The tooltip.
	local lines = {}
	P.Tooltip({ AddLine = function(_, t) lines[#lines + 1] = t end })
	check(has(table.concat(lines, "\n"), "200 oggetti") and has(table.concat(lines, "\n"), "in 5 degli ultimi 7 giorni"), "the button's hover says what it asks for")
	-- An answer that never comes ends it.
	tick(P.ANSWER)
	check(P.run == nil and has(flash(), "non ha risposto"), "no answer: said, and over: " .. flash())
	-- The house closed in the middle.
	P.Check()
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(P.run == nil and P.Check() == nil, "the auction house closed: the check goes with it")
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
end

-- =====================================================================
-- 3. The key, once there is nothing else to do
-- =====================================================================
do
	P.Reset()
	app({ spot(LOTUS, 6, 780, 980, 931, 10, "Purple Lotus") })
	mock.keySearches, mock.containers = {}, { [0] = {}, [1] = {} }
	AzerothCapitalDB.seen = nil
	ns.Touch()
	check(A.Next() == "bargains" and #mock.keySearches == 1, "nothing to buy or sell: the key looks for bargains")
	answer()
	check(has(flash(), "Nessun affare adesso: 1 oggetti") or has(flash(), "Nessun affare adesso"), "none: said")
	check(A.Next() == "idle", "just checked: not again at the next press")
	mock.now = mock.now + P.AGAIN + 1
	check(P.Due(), "ten minutes later it may")
	-- A client without the search: no button, nothing asked.
	local f = C_AuctionHouse.SearchForItemKeys
	C_AuctionHouse.SearchForItemKeys = nil
	A.RefreshChips()
	check(not P.Can() and P.Check() == nil and not A.special.find:IsShown(), "a client without that search: no button")
	C_AuctionHouse.SearchForItemKeys = f
end

-- =====================================================================
-- 4. Without the app: the starting prices' list at the addon's ceilings
-- =====================================================================
do
	AzerothCapitalAppData = nil
	P.Reset()
	ns.Pack.Reset()
	AzerothCapitalDB.seen = nil
	local day = math.floor(mock.now / 86400) - 1
	-- Lotus 10s and 40 a day, the herb 1s and 400 a day.
	AzerothCapitalWorldPrices = { format = 1, day = day, date = "x", houses = { [HOUSE] = "1vzA2s6o" .. "4xcB2s3w" }, spots = { [HOUSE] = "F6tb" .. "B1vz", ["us/normal/alliance"] = "A1" } }
	ns.Pack.Load()
	local list = ns.Pack.Spots(HOUSE)
	check(list and #list == 2 and list[1][1] == LOTUS and list[1][2] == 6 and list[2][1] == 2447 and list[2][2] == 2, "the pack's list reads: item and days")
	check(ns.Pack.Spots("us/normal/alliance") == nil, "of this region alone")
	check(#P.List() == 0, "no scan of this house: no ceiling, nothing to ask")
	ns.db.scan = { at = mock.now - 1200, market = HOUSE, listings = 5000, items = { [LOTUS] = { 990, 40, 5, 1000, { 990, 40 } }, [HERB] = { 40, 50, 5, 100, { 40, 50 } } } }
	ns.Touch()
	local ceilings = {}
	for _, l in ipairs(P.List()) do ceilings[l.i] = l end
	local own
	for _, l in ipairs(ns.History.Deals()) do if l.i == HERB then own = l end end
	check(ceilings[HERB] and own and ceilings[HERB].max == own.max and ceilings[HERB].sell == own.sell, "the ceiling is the one of the addon's own bargains: " .. tostring(ceilings[HERB] and ceilings[HERB].max) .. " " .. tostring(own and own.max))
	check(ceilings[LOTUS] and P.List()[1].i == LOTUS and ceilings[LOTUS].max > 0 and ceilings[LOTUS].max <= 800, "an item with nothing cheap now has one too")
	check(deal(LOTUS, Q.OwnDeals()) == nil, "not a bargain at the scan's price")
	answer({ LOTUS, 500, 12 }, { HERB, 95, 50 })
	local after = Q.OwnDeals()
	check(deal(LOTUS, after) and deal(LOTUS, after).live, "a search since saw it under its ceiling: a bargain")
	check(deal(HERB, after) == nil, "and the scan's bargain gone up is out of the list")
end

print(string.format("test_spots.lua: %d passed, %d failed", passed, failures))
os.exit(failures == 0 and 0 or 1)
