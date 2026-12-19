-- What the game says of the items the app offers, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_facts.lua
--
-- Facts.lua: the items of the app's lists (bargains, gear to disenchant,
-- merchant resales, the shopping) asked about once a load of the app's
-- data: how they bind and stack, kept in `items` with the client build
-- (an item the client has not loaded yet asked for, and kept when it
-- arrives); for the gear to disenchant, whether the tooltip says it cannot
-- be (`noDisenchant`, with the client build), after which the auction
-- house's list leaves it out. A later client is asked again: its word
-- that the piece can be disenchanted lets it go; a tooltip that says
-- nothing changes nothing. Nothing is bought, nothing is said in chat.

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

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
local F, D, Q = ns.Facts, ns.Disenchant, ns.Queue
local db = AzerothCapitalDB

-- ---------------------------------------------------------------- items
local WAND, HELM, CHARM, THREAD, LATE = 990701, 990702, 990703, 990704, 990705
-- name, quality, ilvl, min level, stack, what a merchant pays, class, subclass, bind, slot
mock.itemInfo[WAND] = { "Demo Recluse's Wand", 2, 33, 28, 1, 900, 2, 19, 2, "INVTYPE_RANGEDRIGHT" }
mock.itemInfo[HELM] = { "Demo Scaled Helm", 2, 33, 28, 1, 900, 4, 3, 2, "INVTYPE_HEAD" }
mock.itemInfo[CHARM] = { "Demo Bound Charm", 2, 30, 0, 1, 100, 15, 0, 1 }
mock.itemInfo[THREAD] = { "Demo Thread", 1, 5, 0, 20, 5, 7, 5, 0 }
mock.itemInfo[LATE] = { "Demo Late Reagent", 1, 5, 0, 10, 5, 7, 5, 0 }
for _, id in ipairs({ WAND, HELM, CHARM, THREAD }) do mock.cachedItems[id] = true end

-- An enchanter: the gear to disenchant is this character's to buy.
GetProfessions = function() return 1, nil, nil, nil, nil end
GetProfessionInfo = function() return "Incantamento", 1, 300, 300, 0, 0, 333 end

-- The game's words, and what the client's tooltip data says of each item.
ITEM_DISENCHANT_NOT_DISENCHANTABLE = "Cannot be disenchanted"
ITEM_DISENCHANT_ANY_SKILL = "Disenchantable"
ITEM_DISENCHANT_MIN_SKILL = "Disenchanting requires %s (%d)"
local says = { [WAND] = "Cannot be disenchanted", [HELM] = "Disenchantable" }
local asked = {}
C_TooltipInfo = { GetItemByID = function(id)
	asked[#asked + 1] = id
	local name = mock.itemInfo[id] and mock.itemInfo[id][1] or "?"
	return { lines = { { leftText = name }, says[id] and { leftText = says[id] } or nil } }
end }
local build = "71309"
GetBuildInfo = function() return "1.60.1", build, "Dec 5 2026", 16001 end

-- The app's lists for this character: two pieces to buy and disenchant,
-- a bargain, a merchant's good, a reagent to buy.
local guid = UnitGUID("player")
AzerothCapitalAppData = {
	generated = mock.now - 600, market = ns.Scan.Market(), prices = {}, deals = {}, posts = {}, shopping = {}, crafts = {},
	chars = { [guid] = {
		deals = {
			{ i = WAND, n = 2, max = 7000, sell = 9000, de = true, name = "Demo Recluse's Wand" },
			{ i = HELM, n = 1, max = 7000, sell = 9000, de = true, name = "Demo Scaled Helm" },
			{ i = CHARM, n = 1, max = 100, sell = 300, name = "Demo Bound Charm" },
		},
		resales = { { i = THREAD, n = 20, buy = 5, sell = 50, net = 45, npc = 990900, m = "Mercante (demo)", name = "Demo Thread" } },
		shopping = { { i = LATE, n = 10, cost = 100, max = 12, name = "Demo Late Reagent" }, { i = THREAD, n = 5, cost = 25, max = 6, name = "Demo Thread" } },
		posts = {}, crafts = {},
	} },
}

local function appDeal(id)
	for _, l in ipairs(Q.AppDeals()) do
		if l.i == id and l.de then return l end
	end
	return nil
end

-- ------------------------------------------------- the items offered
do
	local o = F.Offered()
	local ids = {}
	for _, e in ipairs(o) do ids[#ids + 1] = e.i .. (e.de and "de" or "") end
	check(table.concat(ids, " ") == "990701de 990702de 990703 990704 990705", "each item once, in the lists' order, the gear to disenchant marked: " .. table.concat(ids, " "))
	F.MAX = 2
	check(#F.Offered() == 2, "at most F.MAX")
	F.MAX = 300
	check(appDeal(WAND) and appDeal(HELM), "before: both pieces to buy and disenchant")
end

-- ------------------------------------------------ what the client says
do
	db.items[CHARM], db.items[THREAD], db.items[LATE] = nil, nil, nil
	asked = {}
	mock.loadRequests = {}
	local n = F.Meet(true)
	check(n == 5, "five items asked about: " .. n)
	local charm, thread = db.items[CHARM], db.items[THREAD]
	check(charm and charm.b == 1 and charm.st == 1 and charm.v == 71309, "the charm binds when picked up, read under build 71309")
	check(thread and thread.b == 0 and thread.st == 20, "the thread is free to trade, by twenty")
	check(db.items[LATE] == nil and mock.loadRequests[1] == LATE, "a reagent not loaded yet: asked for")
	mock.cachedItems[LATE] = true
	mock.fire("GET_ITEM_INFO_RECEIVED", LATE, true)
	check(db.items[LATE] and db.items[LATE].st == 10 and db.items[LATE].v == 71309, "and kept when it arrives")
	-- The gear to disenchant: asked of the client's tooltip data, only it.
	check(#asked == 2 and asked[1] == WAND and asked[2] == HELM, "the tooltip data of the two pieces only")
	check(db.noDisenchant and db.noDisenchant[WAND] == "1.60.1.71309" and db.noDisenchant[HELM] == nil, "the wand cannot be disenchanted: kept with the client build")
	check(appDeal(WAND) == nil and appDeal(HELM) ~= nil, "the wand leaves the auction house's list, the helm stays")
	check(D.Facts(WAND) == nil and D.Facts(HELM) ~= nil, "and no disenchant value for the wand anywhere")
	-- Once a load of the app's data.
	check(F.Meet() == 0, "not asked again under the same data")
	AzerothCapitalAppData.generated = AzerothCapitalAppData.generated + 1
	check(F.Meet() == 5, "asked again for new data")
	-- Known under this build: the wand is not asked about again.
	asked = {}
	check(D.Checked(WAND) and #asked == 0, "known under this build: no question")
	-- Nothing bought, nothing said.
	check(#mock.bought == 0 and #mock.chatSent == 0, "nothing bought, nothing sent")
	-- The auction house opens: asked again (items are likelier loaded).
	asked = {}
	mock.fire("AUCTION_HOUSE_SHOW")
	check(#asked == 1 and asked[1] == HELM, "at the auction house: the piece not settled is asked again")
	mock.fire("AUCTION_HOUSE_CLOSED")
end

-- ----------------------------------------------------- a later client
do
	-- Under a new build the wand is asked again; the client still says it.
	build = "72000"
	asked = {}
	check(D.Checked(WAND) and #asked == 1 and db.noDisenchant[WAND] == "1.60.1.72000", "a later client confirms it: its build kept")
	-- A tooltip that says nothing changes nothing.
	build = "72100"
	says[WAND] = nil
	check(D.Checked(WAND) and db.noDisenchant[WAND] == "1.60.1.72000", "nothing said: it stays as it was")
	-- A save from before builds were kept: asked, and kept when nothing is said.
	db.noDisenchant[HELM] = true
	says[HELM] = nil
	check(D.Never(HELM) and D.Checked(HELM) and db.noDisenchant[HELM] == true, "an older save's word stays until the client says otherwise")
	-- The client says it can be disenchanted: let go, false for the app.
	says[WAND] = "Disenchantable"
	check(not D.Checked(WAND) and db.noDisenchant[WAND] == false and not D.Never(WAND), "a later client's word that it can be disenchanted lets it go")
	check(appDeal(WAND) ~= nil, "and the app's line for it is back")
	says[HELM] = "Disenchanting requires Enchanting (75)"
	check(not D.Checked(HELM) and db.noDisenchant[HELM] == false, "the skill it needs is the game's word that it can be")
	-- The same word on a tooltip the player hovers.
	db.noDisenchant[WAND] = "1.60.1.72000"
	local t = mock.newTooltip(mock.link(WAND))
	mock.tooltipHooks[1](t, { id = WAND, lines = { { leftText = "Demo Recluse's Wand" }, { leftText = "Disenchantable" } } })
	check(db.noDisenchant[WAND] == false, "a hovered tooltip's word lets it go too")
	-- And it says cannot again: kept again, with the build.
	says[WAND] = "Cannot be disenchanted"
	check(D.Checked(WAND) and db.noDisenchant[WAND] == "1.60.1.72100", "said again: kept again")
	-- The word that it can be adds nothing for an item never kept.
	D.Learn(THREAD, true)
	check(db.noDisenchant[THREAD] == nil, "nothing to let go: nothing kept")
	-- The Greater Magic Wand is known in advance: never asked, never kept.
	asked = {}
	check(D.Checked(11288) and #asked == 0 and db.noDisenchant[11288] == nil, "the Greater Magic Wand: known, not asked")
end

io.write(string.format("facts tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
