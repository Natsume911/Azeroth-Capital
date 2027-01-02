-- Tests of buying a list with the game's two clicks a line (0.28),
-- against the simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_goon.lua
--
--   a line bought whole    the next one's page opens by itself, its
--                          quantity written, each once a visit;
--   nothing left within    the rest waits, and the list goes on;
--   the ceiling
--   the player elsewhere   nothing opens;
--   the last line          the list says it is all bought.
--
-- The mock fails any restricted call (buy, confirm) made outside a click:
-- the addon opens pages, the game's Buy buttons buy.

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
local function click(f)
	local b = mock.widget()
	b.OnClick = f
	b:Click()
end

local HERB, ROOT, BLOOM, SWORD = 2447, 765, 785, 4368
mock.itemInfo[HERB] = { "Peacebloom", 1, 1, 0, 20, 10, 7, 9, 0 }
mock.itemInfo[ROOT] = { "Silverleaf", 1, 1, 0, 20, 10, 7, 9, 0 }
mock.itemInfo[BLOOM] = { "Mageroyal", 1, 1, 0, 20, 10, 7, 9, 0 }
for _, id in ipairs({ HERB, ROOT, BLOOM }) do mock.cachedItems[id] = true mock.commodities[id] = true end
mock.commodities[SWORD] = nil
mock.containers = { [0] = {}, [1] = {} }

AzerothCapitalDB = nil
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.basket = false -- the strip, without the list beside the window (test_basket.lua)
ns.SetLanguage("en")
AzerothCapitalDB.settings.autoScan = false
local A = ns.NativeAuction
local ah = mock.installBlizzardFrames()
local page = ah.CommoditiesBuyFrame
local box = page.BuyDisplay.QuantityInput
ns.Leveling.AutoSend = function() end

local said = {}
local flash = ns.Flash
ns.Flash = function(text) said[#said + 1] = text return flash(text) end
local function last() return said[#said] end

-- A visit with the three herbs to buy, each with some on sale.
local function visit(supply)
	AzerothCapitalAppData = {
		version = 3, generated = mock.now - 600, market = ns.Scan.Market(),
		prices = { [HERB] = { 100, 100, 500 }, [ROOT] = { 100, 100, 500 }, [BLOOM] = { 100, 100, 500 } },
		shopping = {
			{ i = HERB, n = 30, cost = 3000, max = 110, vendor = false, name = "Peacebloom" },
			{ i = ROOT, n = 20, cost = 2000, max = 110, vendor = false, name = "Silverleaf" },
			{ i = BLOOM, n = 10, cost = 1000, max = 110, vendor = false, name = "Mageroyal" },
		},
		deals = {}, carry = {}, crafts = {}, routes = {}, notices = {}, posts = {},
	}
	AzerothCapitalDB.purchases.log = {}
	mock.player.money = 1000000
	ns.Touch()
	mock.commodityResults = {}
	for id, n in pairs(supply or {}) do mock.commodityResults[id] = { { unitPrice = 100, quantity = n, numOwnerItems = 0 }, { unitPrice = 300, quantity = 50, numOwnerItems = 0 } } end
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	page.shown, page.itemID = false, nil
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	said = {}
end
-- The game's own two clicks for `n` units, and what is left on sale after.
local function buy(id, n, left)
	click(function() C_AuctionHouse.StartCommoditiesPurchase(id, n) end)
	mock.fire("COMMODITY_PRICE_UPDATED", 100, 100 * n)
	click(function() C_AuctionHouse.ConfirmCommoditiesPurchase(id, n) end)
	box.value = 1
	if left then mock.commodityResults[id][1].quantity = left end
	mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
end

-- ---------------------------------------------------- the whole list, bought
do
	visit({ [HERB] = 200, [ROOT] = 200, [BLOOM] = 200 })
	local lines = A.Lines()
	check(#lines == 3, "three lines to buy: " .. #lines)
	local first, second, third = lines[1].i, lines[2].i, lines[3].i
	A.Search(lines[1])
	check(page.shown and page.itemID == first and box.value == lines[1].need, "the player opens the first")
	buy(first, lines[1].need)
	check(page.itemID == second and box.value == lines[2].need, "bought: the second's page opens by itself, its quantity written: " .. tostring(page.itemID) .. " " .. tostring(box.value))
	check(ah.asked[#ah.asked] == second, "and the game is asked for its auctions: a page left on screen asks for nothing: " .. tostring(ah.asked[#ah.asked]))
	-- The key pressed out of habit right then is the one that opened.
	check(A.Next("buy") == "search" and page.itemID == second, "a press right after stays on it")
	-- Part of it: the rest goes back in the box, the page stays.
	buy(second, 5)
	check(page.itemID == second and box.value == lines[2].need - 5, "bought in part: the rest in the box, same page: " .. tostring(box.value))
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", second)
	check(page.itemID == second, "with more within the ceiling on sale, the page stays")
	buy(second, lines[2].need - 5)
	check(page.itemID == third and ah.asked[#ah.asked] == third and page.shown, "then the third")
	check(#said == 0, "nothing said on the way: " .. tostring(last()))
	buy(third, lines[3].need)
	check(#A.Lines() == 0 and last() == "Everything on the list is bought.", "the last one: it says so: " .. tostring(last()))
	check(#mock.violations == 0, "nothing bought outside a click")
end

-- ----------------------------------------- the habit's press has its moment
do
	visit({ [HERB] = 200, [ROOT] = 200, [BLOOM] = 200 })
	local lines = A.Lines()
	A.Search(lines[1])
	buy(lines[1].i, lines[1].need)
	mock.now = mock.now + A.HABIT + 1
	A.Next("buy")
	check(page.itemID == lines[3].i, "later, a press goes on to the next line: " .. tostring(page.itemID))
	A.Next("buy")
	check(page.itemID == lines[2].i, "and round to the one skipped")
end

-- -------------------------------------------- nothing left within the ceiling
do
	visit({ [HERB] = 12, [ROOT] = 200, [BLOOM] = 0 })
	local lines = A.Lines()
	local herb
	for _, e in ipairs(lines) do if e.i == HERB then herb = e end end
	A.Search(herb)
	buy(HERB, 12, 0)
	check(page.itemID == HERB, "12 of 30 bought: the page waits for the new search")
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", HERB)
	check(page.itemID == ROOT, "none left within the ceiling: on to a line that has some: " .. tostring(page.itemID))
	-- Bloom has none within the ceiling, herb was opened already.
	buy(ROOT, 20)
	check(page.itemID == ROOT and #said == 0, "no other line to open: it stays, and nothing is called bought: " .. tostring(last()))
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", ROOT)
	check(page.itemID == ROOT, "and a new search changes nothing")
end

-- ------------------------------------------------------- the player elsewhere
do
	-- A page the player opened on their own: nothing opens after it.
	visit({ [HERB] = 200, [ROOT] = 200, [BLOOM] = 200 })
	ah:SelectBrowseResult({ itemKey = C_AuctionHouse.MakeItemKey(HERB), minPrice = 100 })
	buy(HERB, 30)
	check(page.itemID == HERB, "a page of the player's own: left alone")
	-- Bought from the strip, and the player gone back to the search results.
	visit({ [HERB] = 200, [ROOT] = 200, [BLOOM] = 200 })
	local e = A.Lines()[1]
	A.Search(e)
	page.shown = false
	buy(e.i, e.need)
	check(ah.selected == e.i and not page.shown, "the page closed meanwhile: nothing opens")
	-- Writing in the game's windows turned off.
	visit({ [HERB] = 200, [ROOT] = 200, [BLOOM] = 200 })
	e = A.Lines()[1]
	A.Search(e)
	local boxes = ns.WriteBoxes
	ns.WriteBoxes = function() return false end
	buy(e.i, e.need)
	check(page.itemID == e.i, "writing in the windows off: nothing opens")
	ns.WriteBoxes = boxes
	-- The house closed right after the last click: nothing opens at the next.
	visit({ [HERB] = 200, [ROOT] = 200, [BLOOM] = 200 })
	check(not page.shown and ah.selected == e.i, "a new visit opens nothing by itself")
end

-- ------------------------------------------------ one recipe's materials only
do
	visit({ [HERB] = 200, [ROOT] = 200, [BLOOM] = 200 })
	local lines = A.Lines()
	local set = { lines = { { i = lines[1].i, need = 5, max = 110, name = "a", purpose = "plan" } }, fit = 1, batch = { fit = 1, left = 1 }, merchant = {} }
	local bought = false
	local real, what = A.RecipeSet, ns.Sets.What
	A.RecipeSet = function() return bought and { lines = {}, fit = 1, batch = { fit = 1, left = 1 }, merchant = {} } or set end
	ns.Sets.What = function() return "5 Potions" end
	A.recipe = { spell = 2330, n = 5 }
	A.Search(A.Lines()[1])
	bought = true
	buy(lines[1].i, 5)
	check(page.itemID == lines[1].i, "its materials bought: the rest of the list does not open by itself: " .. tostring(page.itemID))
	check(last() == "You have the materials: 5 Potions.", "and it says the materials are there: " .. tostring(last()))
	A.RecipeSet, ns.Sets.What, A.recipe = real, what, nil
end

check(#(AzerothCapitalDB.errors or {}) == 0, "no errors: " .. tostring(AzerothCapitalDB.errors and AzerothCapitalDB.errors[1] and AzerothCapitalDB.errors[1].m))
io.write(string.format("list bought in two clicks a line: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
