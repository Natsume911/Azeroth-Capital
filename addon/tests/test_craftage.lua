-- Tests of the profession window's prices (NativeCraft.lua): the recipe's
-- pane says how old the prices it rests on are once they are old, and the
-- labels and the pane are drawn again when a scan ends or a search
-- answers for an item the window shows, only while it is open. Against the
-- simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_craftage.lua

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

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
local K, S = ns.NativeCraft, ns.Scan
local AMBER = ns.Native.HEX.amber
C_Item.GetItemCount = function() return 0 end

-- Minor Healing Potion (2330): Peacebloom, Silverleaf, Empty Vial. Elixir
-- of Lion's Strength (3170): two Earthroot.
local function appData(hours)
	AzerothCapitalAppData = {
		version = 3, generated = mock.now - hours * 3600, market = S.Market(),
		prices = { [2447] = { 95, 100, 2500 }, [765] = { 50, 60, 3000 }, [118] = { 900, 950, 400 }, [3371] = { 20, 20, 900 }, [2449] = { 300, 320, 50 }, [2454] = { 1500, 1600, 40 } },
		shopping = {}, deals = {}, carry = {}, posts = {}, crafts = {}, routes = {}, notices = {},
	}
	ns.Touch()
	K.Forget()
end
appData(9)
-- The recipes and their reagents, read when a profession window opens.
mock.fire("TRADE_SKILL_SHOW")
mock.fire("TRADE_SKILL_CLOSE")
check(ns.db.schematics[2330] and ns.db.schematics[3170], "the recipes are recorded")

-- ------------------------------------------------------------- the age
do
	local v = ns.CraftQueue.Value(2330)
	check(v and v.cost and K.OldestPrice(v) == 9 * 3600, "the oldest price of the craft: the app's of 9 hours ago")
	check(has(K.DetailText(2330), " · " .. AMBER .. "prezzi di 9 h fa|r"), "the pane says it, in amber, after the craft's facts: " .. tostring(K.DetailText(2330)))
	appData(1)
	check(not has(K.DetailText(2330), "prezzi di"), "an hour old: nothing said: " .. tostring(K.DetailText(2330)))
	appData(50)
	check(has(K.DetailText(2330), "prezzi di 2 g fa"), "two days old: in days")
	ns.SetLanguage("en")
	check(has(K.DetailText(2330), "prices 2 d old"), "in English: " .. tostring(K.DetailText(2330)))
	ns.SetLanguage("it")
	-- A scan newer than the app's data: its prices, its age.
	appData(9)
	ns.db.scan = { at = mock.now - 600, market = S.Market(), listings = 40, items = {
		[2447] = { 95, 100, 1, 100, { 95, 100 } }, [765] = { 50, 100, 1, 60, { 50, 100 } },
		[118] = { 900, 30, 1, 950, { 900, 30 } }, [3371] = { 20, 500, 1, 20, { 20, 500 } } } }
	ns.Touch()
	K.Forget()
	check(not has(K.DetailText(2330), "prezzi di"), "the scan of 10 minutes ago: nothing said")
	-- A reagent the scan did not see: the app's price, 9 hours old.
	ns.db.scan.items[765] = nil
	ns.Touch()
	K.Forget()
	check(has(K.DetailText(2330), "prezzi di 9 h fa"), "one reagent from the app's data: the oldest says: " .. tostring(K.DetailText(2330)))
	-- The scan itself old.
	ns.db.scan.items[765] = { 50, 100, 1, 60, { 50, 100 } }
	ns.db.scan.at = mock.now - 5 * 3600
	AzerothCapitalAppData.generated = mock.now - 9 * 3600
	ns.Touch()
	K.Forget()
	check(has(K.DetailText(2330), "prezzi di 5 h fa"), "a scan of 5 hours ago: " .. tostring(K.DetailText(2330)))
	check(K.PriceAge(99999) == nil, "an item without a price: no age")
end

-- ------------------------------------------------------- drawn again
local ah, prof = mock.installBlizzardFrames()
do
	prof:Show()
	mock.fire("TRADE_SKILL_SHOW")
	local page = prof.CraftingPage
	page.RecipeList.ScrollBox:SetRows({ mock.recipeNode(2330), mock.recipeNode(3170) })
	page:SelectRecipe({ recipeID = 2330 })
	local line = K.Added(page.SchematicForm).line
	check(line and has(line:GetText(), "prezzi di 5 h fa"), "the pane as drawn: " .. tostring(line and line:GetText()))
	local painted = 0
	local paint = K.PaintList
	K.PaintList = function(...) painted = painted + 1 return paint(...) end
	-- A search's answer for a reagent of a row in sight, the product of the
	-- recipe picked: drawn again.
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2449)
	check(painted == 1, "a search for Earthroot (a row in sight): the labels again")
	mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 118, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 })
	check(painted == 2, "a search for the potion itself: again")
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 12360)
	check(painted == 2, "a search for anything else: nothing")
	-- A scan ending while the window is open: looked at once a second.
	local watch = K.watch
	check(watch ~= nil, "a frame of the window's own watches the scan")
	watch.OnShow(watch)
	watch.OnUpdate(watch, 0.5)
	ns.db.scan.at = mock.now - 60
	ns.Touch()
	check(painted == 2, "not before a second")
	watch.OnUpdate(watch, 0.6)
	check(painted == 3 and not has(K.Added(page.SchematicForm).line:GetText(), "prezzi di"), "the scan ended: the labels and the pane again, no old price now: " .. tostring(K.Added(page.SchematicForm).line:GetText()))
	watch.OnUpdate(watch, 1.1)
	check(painted == 3, "the same scan: once")
	-- The window closed: nothing drawn.
	prof:Hide()
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2449)
	ns.db.scan.at = mock.now - 30
	check(not K.PricesMoved() and painted == 3, "the window closed: nothing drawn")
	K.PaintList = paint
end

check(#(AzerothCapitalDB.errors or {}) == 0, "no error recorded: " .. ((AzerothCapitalDB.errors or {})[1] and AzerothCapitalDB.errors[1].m or ""))

io.write(string.format("craft price age tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
