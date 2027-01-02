-- Tests of whose each answer of the server is, and of what the shopping list
-- (Basket.lua) buys when it is late, another window's, or a no; with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_basket_answers.lua
--
--   never twice      bought and not answered yet, with the list closed and
--                    opened again; bought in the game's own page; answered
--                    after the list gave up;
--   never for nothing  a material nobody sells, or left out by the player:
--                    nothing else is bought for that craft;
--   auction by auction  what is bought counts, several copies in one row;
--   the reason       what was not bought is said, and is not asked for
--                    again at once;
--   the rules        the quarter of the gold that stays, how long «nobody
--                    sells it» holds, gear under its level's key.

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
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

local HERB, ROOT, BLOOM, SWORD, VIAL = 2447, 765, 785, 4368, 3371
for id, name in pairs({ [HERB] = "Peacebloom", [ROOT] = "Silverleaf", [BLOOM] = "Mageroyal", [VIAL] = "Empty Vial" }) do
	mock.itemInfo[id] = { name, 1, 1, 0, 20, 1, 7, 9, 0 }
	mock.cachedItems[id], mock.commodities[id] = true, true
end
mock.itemInfo[SWORD] = { "Flying Tiger Goggles", 2, 1, 0, 1, 10, 4, 1, 0 }
mock.cachedItems[SWORD] = true
mock.containers = { [0] = {}, [1] = {} }
local clock, tick = 1000, nil
GetTime = function() return clock end
C_Timer.NewTicker = function(_, fn) tick = fn return { Cancel = function() tick = nil end } end
C_AuctionHouse.HasFullCommoditySearchResults = function() return true end

AzerothCapitalDB = nil
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")
AzerothCapitalDB.settings.autoScan = false
local A, B, F = ns.NativeAuction, ns.Basket, ns.Follow
local ah = mock.installBlizzardFrames()
ns.Leveling.AutoSend = function() end

local POTION, TONIC = 2330, 2331
local real = {} -- the units really bought, as the server would count them
local function calls(name)
	local out = {}
	for _, c in ipairs(mock.calls) do if c[1] == name then out[#out + 1] = c end end
	return out
end
local function line(id) return B.st and B.st.by[id] end
local function press() B.frame.button:Click() end
local function label() return tostring(B.frame.button:GetText()) end
local function shown(fs) local t = fs:GetText() return type(t) == "string" and t or "" end
local function click(fn) local w = mock.widget() w.OnClick = fn w:Click() end
local function wait(s) clock, mock.now = clock + (s or B.HOLD + 0.1), mock.now + (s or 1) B.Draw() end
local function prices()
	for _ = 1, 30 do
		local a = B.st and B.st.asked
		if not a then break end
		if mock.commodities[a.l.i] then mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", a.l.i)
		else mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = a.l.i, itemLevel = 0, itemSuffix = 0 }) end
	end
end
local function close() ah:Hide() mock.fire("AUCTION_HOUSE_CLOSED") end
local function open() ah:Show() mock.fire("AUCTION_HOUSE_SHOW") end
local function quote(total) mock.fire("COMMODITY_PRICE_UPDATED", 0, total) end
local function sold(cost, item, n)
	mock.player.money = mock.player.money - cost
	real[item] = (real[item] or 0) + n
	mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
end
-- The line of now, bought.
local function buy()
	press()
	local p = B.pending
	if not p then return nil end
	quote(p.cost)
	sold(p.cost, p.i, p.n)
	return p
end
local function buyAll() for _ = 1, 8 do if not B.st or B.st.phase == "done" or not buy() then break end end end
local POTIONS = { spell = POTION, n = 20, profit = 9000, name = "Healing Potion", r = { { i = HERB, n = 1 }, { i = ROOT, n = 1 } } }
local TONICS = { spell = TONIC, n = 10, profit = 5000, name = "Mana Tonic", r = { { i = HERB, n = 1 }, { i = BLOOM, n = 1 } } }
local function visit(t)
	t = t or {}
	F.Stop() F.Stop()
	close()
	clock, mock.now = clock + 4000, mock.now + 4000
	mock.calls, mock.searches, real, B.gone = {}, {}, {}, {}
	mock.player.money = t.money or 100000
	AzerothCapitalAppData = {
		version = 3, generated = mock.now - 600, market = ns.Scan.Market(),
		prices = { [HERB] = { 100, 100, 500 }, [ROOT] = { 100, 100, 500 }, [BLOOM] = { 100, 100, 500 }, [SWORD] = { 10000, 10000, 100 } },
		plan = { gold = mock.player.money, reserve = 0.25 },
		crafts = t.crafts or { POTIONS, TONICS },
		shopping = t.shopping or {
			{ i = HERB, n = 30, cost = 3000, max = 110, vendor = false, name = "Peacebloom", u = { { s = POTION, n = 20 }, { s = TONIC, n = 10 } } },
			{ i = ROOT, n = 20, cost = 2000, max = 110, vendor = false, name = "Silverleaf", u = { { s = POTION, n = 20 } } },
			{ i = BLOOM, n = 10, cost = 1000, max = 110, vendor = false, name = "Mageroyal", u = { { s = TONIC, n = 10 } } },
		},
		deals = {}, carry = {}, routes = {}, notices = {}, posts = {},
	}
	AzerothCapitalDB.purchases.log, AzerothCapitalDB.crafted = {}, {}
	ns.Char().most = nil
	ns.Session.startMoney = mock.player.money
	mock.commodityResults = {}
	for _, id in ipairs({ HERB, ROOT, BLOOM }) do
		mock.commodityResults[id] = { { unitPrice = 100, quantity = 200, numOwnerItems = 0 }, { unitPrice = 300, quantity = 50, numOwnerItems = 0 } }
	end
	for id, rows in pairs(t.sale or {}) do mock.commodityResults[id] = rows end
	ns.Touch()
	open()
	prices()
end

-- ------------------------------------------ bought, and not answered yet
for _, how in ipairs({ "closed by its ×", "the house closed" }) do
	visit()
	press()
	local p = B.pending
	quote(p.cost)
	check(p.confirmed and p.i == HERB and p.n == 30, how .. ": thirty asked for")
	local before = ns.Sets.Budget()
	check(before == 75000 - 3000, "their gold is spent already: " .. before)
	wait(4)
	if how == "closed by its ×" then B.frame.close:Click() B.Reopen() else close() open() end
	prices()
	check(B.Shown() and not line(HERB) and line(ROOT) and line(ROOT).n == 20, how .. ": opened again, they are not asked for twice")
	sold(p.cost, p.i, p.n)
	buyAll()
	check(real[HERB] == 30 and real[ROOT] == 20 and real[BLOOM] == 10, string.format("%s: each bought once: %s %s %s", how, tostring(real[HERB]), tostring(real[ROOT]), tostring(real[BLOOM])))
end
do -- And refused after all: asked for again.
	visit()
	press()
	local p = B.pending
	quote(p.cost)
	wait(2)
	close()
	open()
	prices()
	check(not line(HERB), "on its way")
	mock.fire("COMMODITY_PURCHASE_FAILED")
	prices()
	check(line(HERB) and line(HERB).n == 30, "nothing came of it: back on the list")
end

-- ------------------------------------------------ bought from another window
do
	visit()
	click(function() C_AuctionHouse.StartCommoditiesPurchase(HERB, 30) end)
	quote(3000)
	click(function() C_AuctionHouse.ConfirmCommoditiesPurchase(HERB, 30) end)
	-- (Between the two: the list's own button waits for it.)
	check(B.Press() == "busy" and #calls("StartCommoditiesPurchase") == 1, "the same goods on their way: not bought meanwhile")
	sold(3000, HERB, 30)
	check(line(HERB).done and line(HERB).got == 30 and line(HERB).paid == 3000, "bought in the game's own page: done here too")
	buyAll()
	check(real[HERB] == 30, "never twice: " .. real[HERB])
	-- A part of it: the rest.
	visit()
	click(function() C_AuctionHouse.StartCommoditiesPurchase(HERB, 12) end)
	quote(1200)
	click(function() C_AuctionHouse.ConfirmCommoditiesPurchase(HERB, 12) end)
	sold(1200, HERB, 12)
	check(not line(HERB).done and line(HERB).n == 18, "a part of it: the rest, " .. tostring(line(HERB).n))
	buyAll()
	check(real[HERB] == 30, "thirty in all: " .. real[HERB])
	-- Something else: its answer is not ours.
	visit()
	click(function() C_AuctionHouse.StartCommoditiesPurchase(VIAL, 5) end)
	quote(500)
	click(function() C_AuctionHouse.ConfirmCommoditiesPurchase(VIAL, 5) end)
	press()
	local p = B.pending
	check(p and p.i == HERB, "ours asked for")
	sold(500, VIAL, 5)
	check(B.pending == p and not p.l.done and not p.l.got, "the other's answer buys nothing of ours")
	quote(p.cost)
	check(p.confirmed, "ours goes on")
	sold(p.cost, p.i, p.n)
	check(p.l.done and p.l.paid == 3000, "and is ours")
	local log = AzerothCapitalDB.purchases.log
	check(#log == 2 and log[1].i == VIAL and log[1].n == 5 and log[2].i == HERB and log[2].n == 30, "each recorded as what it was")
end

-- --------------------------------------------- answered after it gave up
do
	visit()
	press()
	local first = B.pending
	quote(first.cost)
	wait(B.WAIT + 1)
	B.Tick()
	check(not B.pending and first.l.skip, "no answer: on with the next")
	press()
	local p = B.pending
	check(p.i == ROOT, "the next one")
	sold(first.cost, first.i, first.n)
	check(first.l.done and first.l.got == 30 and not p.l.done, "late, and still the first's")
	quote(p.cost)
	check(p.confirmed, "the next one is not taken for bought")
	sold(p.cost, p.i, p.n)
	buyAll()
	check(real[HERB] == 30 and real[ROOT] == 20 and real[BLOOM] == 10 and B.st.bought == 3, "all three once, and counted: " .. tostring(B.st.bought))
	-- Late, and a no: asked for again.
	visit()
	press()
	first = B.pending
	quote(first.cost)
	wait(B.WAIT + 1)
	B.Tick()
	mock.fire("COMMODITY_PURCHASE_FAILED")
	prices()
	check(not first.l.skip and B.st.phase ~= "done" and first.l.n == 30, "late, and a no: still to buy")
end

-- ------------------------------ asked for elsewhere, and never answered
do
	visit()
	click(function() C_AuctionHouse.StartCommoditiesPurchase(HERB, 30) end)
	quote(3000)
	click(function() C_AuctionHouse.ConfirmCommoditiesPurchase(HERB, 30) end)
	check(B.Press() == "busy" and not line(HERB).skip, "its answer first")
	wait(B.WAIT + 1)
	press()
	check(line(HERB).skip and #calls("StartCommoditiesPurchase") == 1 and has(shown(B.frame.note), "Peacebloom: the server did not answer"), "none comes: perhaps bought, so not bought again from here, and said: " .. shown(B.frame.note))
	wait()
	local p = buy()
	check(p and p.i == ROOT, "the next material: " .. tostring(p and p.i))
end

-- ------------------------------------- a scan's prices, the list on screen
do
	AzerothCapitalDB.scan = nil
	visit()
	check(B.st.phase == "ready" and line(HERB).n == 30 and line(BLOOM), "two crafts, read")
	B.Toggle(line(ROOT))
	local searches = #mock.searches
	-- (The tonic sells for less than its herbs, says the scan.)
	local value = ns.CraftQueue.Value
	ns.CraftQueue.Value = function(spell, ...) if spell == TONIC then return { profit = -500, cost = 2000, name = "Mana Tonic" } end return value(spell, ...) end
	local loss = ns.Caution.Loss
	ns.Caution.Loss = function(v) return v and (v.profit or 0) < 0 and 500 or nil end
	B.OnScan()
	check(not line(BLOOM) and has(shown(B.frame.note), "Mana Tonic"), "the one that now loses gold is off the list before a press: " .. shown(B.frame.note))
	check(line(ROOT).off and #mock.searches == searches, "what the player left out stays out, and nothing is searched again")
	-- Once he buys, the list is his: a scan changes nothing of it.
	ns.CraftQueue.Value, ns.Caution.Loss = value, loss
	B.poor = {}
	visit()
	buy()
	local st = B.st
	ns.CraftQueue.Value = function(spell, ...) if spell == TONIC then return { profit = -500, cost = 2000, name = "Mana Tonic" } end return value(spell, ...) end
	B.OnScan()
	check(B.st == st and line(BLOOM) ~= nil, "bought from: it stays as he read it")
	ns.CraftQueue.Value = value
	B.poor = {}
end

-- ---------------------------------- a craft is bought whole, or not at all
for _, hours in ipairs({ 0, 2, 30 }) do
	local said = hours == 0 and "no scan" or "a scan " .. hours .. " hours old"
	AzerothCapitalDB.scan = hours > 0 and { at = mock.now + 4000 - hours * 3600, market = ns.Scan.Market(),
		items = { [HERB] = { 100, 200, 0, 100, { 100, 200 } }, [ROOT] = { 100, 200, 0, 100, { 100, 200 } }, [BLOOM] = { 100, 200, 0, 100, { 100, 200 } } } } or nil
	visit({ crafts = { TONICS }, shopping = {
		{ i = HERB, n = 10, cost = 1000, max = 110, vendor = false, name = "Peacebloom", u = { { s = TONIC, n = 10 } } },
		{ i = BLOOM, n = 10, cost = 1000, max = 110, vendor = false, name = "Mageroyal", u = { { s = TONIC, n = 10 } } },
	}, sale = { [HERB] = {} } })
	buyAll()
	check(not real[BLOOM] and #calls("StartCommoditiesPurchase") == 0, said .. ": nobody sells one material, the other is not bought")
	visit({ crafts = { TONICS }, shopping = {
		{ i = HERB, n = 10, cost = 1000, max = 110, vendor = false, name = "Peacebloom", u = { { s = TONIC, n = 10 } } },
		{ i = BLOOM, n = 10, cost = 1000, max = 110, vendor = false, name = "Mageroyal", u = { { s = TONIC, n = 10 } } },
	}, sale = { [HERB] = { { unitPrice = 100, quantity = 3, numOwnerItems = 0 } } } })
	buyAll()
	check(real[HERB] == 3 and real[BLOOM] == 3, string.format("%s: three on sale, three of each: %s %s", said, tostring(real[HERB]), tostring(real[BLOOM])))
end
AzerothCapitalDB.scan = nil

-- ------------------------------------------------- left out by the player
do
	visit()
	check(line(HERB).need == 30, "the herb for both")
	B.Toggle(line(BLOOM))
	check(line(HERB).n == 20 and not has(shown(B.frame.what), "Mana Tonic"), "a craft of the plan goes with its material: " .. line(HERB).n .. ", " .. shown(B.frame.what))
	buy()
	check(F.Left(POTION) == 20 and F.Left(TONIC) == nil and real[HERB] == 20, "the other one alone is bought for, and followed")
	B.Toggle(line(BLOOM))
	prices()
	check(line(HERB).n == 10 and not line(HERB).done and F.Left(TONIC) == nil, "put back: the rest of the herb")
	buyAll()
	check(real[HERB] == 30 and real[ROOT] == 20 and real[BLOOM] == 10 and F.Left(TONIC) == 10, "and both are followed")
	-- Left out to the end: said, and nobody is sent back for it.
	visit()
	B.Toggle(line(BLOOM))
	buyAll()
	check(B.st.phase == "done" and B.Tried(BLOOM) and has(B.Why(BLOOM), "you left it out") and not real[BLOOM], "left out to the end: " .. tostring(B.Why(BLOOM)))
	local sent
	for _, t in ipairs(ns.Session.Tasks()) do if t.key == "buy" then sent = t end end
	check(not sent and not has(shown(B.frame.step), "auction house"), "nobody is sent back for it: " .. shown(B.frame.step))
	-- One the player chose himself stays.
	visit()
	close()
	F.Craft({ spell = TONIC, crafts = 10, name = "Mana Tonic" })
	ns.Touch()
	B.gone = {}
	open()
	prices()
	B.Toggle(line(BLOOM))
	check(line(HERB).n == 30, "a recipe the player chose: the material is his to find")
	buyAll()
	check(real[HERB] == 30 and F.Left(TONIC) == 10, "and it is still followed")
	close()
	F.Stop()
end

-- --------------------------------------------------- an auction at a time
do
	local kit = { { spell = POTION, n = 3, profit = 90000, name = "Goggles Kit", r = { { i = SWORD, n = 1 } } } }
	local shop = { { i = SWORD, n = 3, cost = 30000, max = 11000, vendor = false, name = "Flying Tiger Goggles", u = { { s = POTION, n = 3 } } } }
	local function rows(...) mock.itemResults = { [SWORD] = {} } for k, r in ipairs({ ... }) do mock.itemResults[SWORD][k] = { auctionID = r[1], buyoutAmount = 9000, quantity = r[2], owners = { "x" } } end end
	rows({ 71, 1 }, { 72, 1 }, { 73, 1 }, { 74, 1 }, { 75, 1 })
	visit({ money = 1000000, crafts = kit, shopping = shop })
	press()
	check(B.pending and B.pending.auctionID == 71, "the first")
	rows({ 72, 1 }, { 73, 1 }, { 74, 1 }, { 75, 1 })
	mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 71)
	mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = SWORD, itemLevel = 0, itemSuffix = 0 })
	check(line(SWORD).n == 2 and line(SWORD).got == 1, "the results again after one is bought: two to go, " .. line(SWORD).n)
	for _ = 1, 6 do
		if B.st.phase == "done" then break end
		wait()
		press()
		if B.pending then mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", B.pending.auctionID) end
	end
	check(#calls("PlaceBid") == 3 and line(SWORD).got == 3, "three in all: " .. #calls("PlaceBid"))
	-- Three copies in one row: the client names the first auction alone.
	rows({ 81, 3 })
	visit({ money = 1000000, crafts = kit, shopping = shop })
	check(line(SWORD).n == 3, "three in one row: " .. line(SWORD).n)
	for k = 1, 3 do
		press()
		check(B.pending and B.pending.auctionID == 80 + k, "the copy " .. k .. " by its own auction: " .. tostring(B.pending and B.pending.auctionID))
		rows({ 81 + k, 3 - k })
		mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 80 + k)
		prices()
		wait()
	end
	check(B.st.phase == "done" and line(SWORD).got == 3, "all three")
	mock.itemResults = {}
end

-- ------------------------------------------------ the gold that stays put
do
	visit({ money = 10000 })
	local p = buy()
	check(p ~= nil, "bought")
	local _, reserve = ns.Sets.Budget()
	check(reserve == 2500, "the reserve is of what there was: " .. reserve)
	mock.player.money = 2600
	wait()
	press()
	check(B.st.phase == "done" and has(shown(B.frame.note), "stay set aside"), "spent elsewhere meanwhile: it stops")
	local still = B.st.lines[2]
	check(B.Tried(still.i) and has(B.Why(still.i), "less the reserve"), "and says why: " .. tostring(B.Why(still.i)))
	mock.player.money = 60000
	check(not B.Tried(still.i), "with the gold again it is to buy")
end

-- ------------------------------------------- the quarter, and a big expense
do
	visit({ money = 100000 })
	B.Close()
	AzerothCapitalAppData.plan = nil
	ns.Char().most = { g = 1000000, at = mock.now - 600 }
	ns.Session.startMoney = 1000000
	ns.Touch()
	local most, kept = ns.Sets.Budget()
	check(kept == 25000 and most == 75000, "nine tenths gone for a mount: a quarter of what is left stays, not of what there was: " .. kept)
	check(ns.Sets.Asks(0) == 25000 and ns.Sets.Asks(75000) == 100000 and ns.Sets.Asks(90000) == 120000, "the purse a craft asks for, its quarter included: " .. ns.Sets.Asks(90000))
	-- Spent on goods, instead: the quarter is of what there was.
	AzerothCapitalDB.purchases.log = { { i = HERB, n = 1, s = 900000, at = mock.now - 60 } }
	ns.Touch()
	local _, was = ns.Sets.Budget()
	check(was == 250000, "spent on goods: a quarter of the gold there was: " .. was)
	AzerothCapitalDB.purchases.log = {}
	ns.Char().most = nil
end

-- ------------------------------------- nobody sells it: for how long it holds
do
	local S = ns.Sets
	visit()
	B.Close()
	ns.db.scan = { at = mock.now - 3600, market = ns.Scan.Market(), listings = 50, items = { [HERB] = { 100, 40, 3, 100, { 100, 40 } } } }
	local scan = ns.db.scan
	local function empty() ns.Guard.live[HERB] = { at = mock.now, levels = {}, total = 0, commodity = true, full = true } ns.Touch() end
	mock.commodityResults[HERB] = {}
	empty()
	local sale = S.OnSale(HERB, 110, scan)
	check(sale and #sale == 0 and S.Supply(HERB, 110) == 0, "a search that found nobody: not on sale")
	mock.now, clock = mock.now + S.LOOK + 60, clock + S.LOOK + 60
	ns.Touch()
	sale = S.OnSale(HERB, 110, scan)
	check(sale and #sale == 1 and sale[1][2] == 40, "half an hour later: what was known before, and it is looked for again")
	check(S.Supply(HERB, 110) == nil, "how many are on sale now: not known")
	scan.at = mock.now - 60
	ns.Guard.live[HERB] = nil
	ns.Touch()
	check(S.Supply(HERB, 110) == 40 and S.Supply(HERB, 90) == 0, "a scan of a minute ago counts them, within the price: " .. tostring(S.Supply(HERB, 110)))
	scan.items[HERB][2] = 400
	check(S.Supply(HERB, 110) == nil, "the dearer ones a scan left out: not known")
	ns.db.scan = nil
	ns.Touch()
end

-- ------------------------------------ gear is on sale under its level's key
do
	local sent = {}
	C_AuctionHouse.SendSellSearchQuery = function(key) sent[#sent + 1] = key.itemID end
	check(ns.Items.Gear(SWORD) and not ns.Items.Gear(HERB), "gear, and goods")
	mock.searches = {}
	ns.Items.AskAuctions(SWORD)
	ns.Items.AskAuctions(HERB)
	check(#sent == 1 and sent[1] == SWORD and #mock.searches == 1 and mock.searches[1] == HERB, "gear the way the sell window asks, the rest by its own search: " .. #sent .. " " .. #mock.searches)
	C_AuctionHouse.SendSellSearchQuery = nil
	ns.Items.AskAuctions(SWORD)
	check(#mock.searches == 2, "a client without it: the plain search")
	-- The button names what a press buys.
	local kit = { { spell = POTION, n = 2, profit = 90000, name = "Goggles Kit", r = { { i = SWORD, n = 1 } } } }
	mock.itemResults = { [SWORD] = { { auctionID = 91, buyoutAmount = 9000, quantity = 1, owners = { "x" } }, { auctionID = 92, buyoutAmount = 9000, quantity = 1, owners = { "x" } } } }
	visit({ money = 1000000, crafts = kit, shopping = { { i = SWORD, n = 2, cost = 20000, max = 11000, vendor = false, name = "Flying Tiger Goggles", u = { { s = POTION, n = 2 } } } } })
	press()
	check(B.pending and B.pending.auctionID == 91, "the first of two auctions")
	mock.itemResults[SWORD] = { { auctionID = 92, buyoutAmount = 9000, quantity = 1, owners = { "x" } } }
	mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 91)
	prices()
	wait()
	check(has(label(), "×1"), "one press, one auction, and the button says one: " .. label())
	mock.itemResults = {}
end

-- --------------------------------------------------- the game's own words
do
	local A2 = ns.Auctions
	AuctionHouseUtil = { GetErrorText = function(code) return code == 7 and "The auction house is busy." or nil end }
	check(A2.ErrorText(7) == "The auction house is busy." and A2.ErrorText(99) == nil, "a reason the game gives, and none")
	AuctionHouseUtil = nil
	check(A2.ErrorText(7) == nil, "a client without them: no reason, and no error")
end

-- ------------------------------------- looked for again, from the guide
do
	visit({ sale = { [BLOOM] = {} }, crafts = { TONICS }, shopping = {
		{ i = HERB, n = 10, cost = 1000, max = 110, vendor = false, name = "Peacebloom", u = { { s = TONIC, n = 10 } } },
		{ i = BLOOM, n = 10, cost = 1000, max = 110, vendor = false, name = "Mageroyal", u = { { s = TONIC, n = 10 } } } } })
	check(B.Left() == 0, "nobody sells the Mageroyal: nothing to buy for the tonics")
	B.Close()
	mock.commodityResults[BLOOM] = { { unitPrice = 100, quantity = 200, numOwnerItems = 0 } }
	B.LookAgain()
	prices()
	check(B.Shown() and line(BLOOM) and line(BLOOM).n == 10 and B.Left() == 2, "asked again, it is there: the whole list")
	local l = line(BLOOM)
	B.Again(l)
	check(B.st.phase == "check" and B.st.asked and B.st.asked.l == l, "(one line alone is another thing: that line is searched)")
	prices()
end

-- -------------------------- the interface hidden and shown again (Alt+Z)
do
	visit()
	buy()
	local st = B.st
	B.Hidden()
	check(B.st == st and B.Shown(), "still there")
	check(buy() ~= nil, "and its button works")
	B.Close()
	check(B.st == nil, "closed for good is closed")
end

check(#mock.violations == 0, "all in clicks: " .. tostring(mock.violations[1]))
check(#(AzerothCapitalDB.errors or {}) == 0, "no error: " .. tostring(AzerothCapitalDB.errors and AzerothCapitalDB.errors[1] and AzerothCapitalDB.errors[1].m))
io.write(string.format("the shopping list's answers: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
