-- Tests of the shopping list beside the auction house (Basket.lua), against
-- the simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_basket.lua
--
--   one list              what is followed, remembered, the plan's, an item
--                         once; the total and the gold that stays;
--   one button            each press buys one material whole, and its
--                         confirmation follows by itself; how many are
--                         bought;
--   what comes next       bought, the same button is the next step, until
--                         what was bought for is crafted and sold;
--   the price moved       said at once, in red, with how much; a little
--                         over: it asks, and a hurried press is no yes;
--                         over the most: not bought, searched again;
--   the reserve           never touched, whatever the list says;
--   refused, late, closed the second press, no second purchase, nothing
--                         left waiting.
--
-- The mock fails any restricted call (a purchase started) made outside a
-- click, and a second one in the same click.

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

local HERB, ROOT, BLOOM, SWORD = 2447, 765, 785, 4368
mock.itemInfo[HERB] = { "Peacebloom", 1, 1, 0, 20, 10, 7, 9, 0 }
mock.itemInfo[ROOT] = { "Silverleaf", 1, 1, 0, 20, 10, 7, 9, 0 }
mock.itemInfo[BLOOM] = { "Mageroyal", 1, 1, 0, 20, 10, 7, 9, 0 }
mock.itemInfo[SWORD] = { "Flying Tiger Goggles", 2, 1, 0, 1, 10, 4, 1, 0 }
for _, id in ipairs({ HERB, ROOT, BLOOM, SWORD }) do mock.cachedItems[id] = true end
for _, id in ipairs({ HERB, ROOT, BLOOM }) do mock.commodities[id] = true end
mock.containers = { [0] = {}, [1] = {} }
-- The clock of the game's seconds, and the list's own ticker, by hand.
local clock, tick = 1000, nil
GetTime = function() return clock end
C_Timer.NewTicker = function(_, fn) tick = fn return { Cancel = function() tick = nil end } end

AzerothCapitalDB = nil
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")
AzerothCapitalDB.settings.autoScan = false
local A, B, S = ns.NativeAuction, ns.Basket, ns.Sets
local ah = mock.installBlizzardFrames()
ns.Leveling.AutoSend = function() end

local POTION, TONIC = 2330, 2331
local function calls(name)
	local out = {}
	for _, c in ipairs(mock.calls) do if c[1] == name then out[#out + 1] = c end end
	return out
end
local function line(id) return B.st and B.st.by[id] end
local function press() B.frame.button:Click() end
local function label() return B.frame.button:GetText() end
-- The moment the button waits when what it does has changed.
local function wait()
	clock = clock + B.HOLD + 0.1
	B.Draw()
end
local function shown(fs) local t = fs:GetText() return type(t) == "string" and t or "" end
-- The answer of the server to each search the list sent.
local function answer(id)
	if mock.commodities[id] then
		mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", id)
	else
		mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = id, itemLevel = 0, itemSuffix = 0 })
	end
end
local function prices()
	for _ = 1, 30 do
		local a = B.st and B.st.asked
		if not a then break end
		answer(a.l.i)
	end
end

-- A visit: a plan of two crafts that share a herb, `supply` on sale.
local function visit(supply, money, t)
	t = t or {}
	clock = clock + 600
	mock.now = mock.now + 600
	mock.calls, mock.searches, mock.violations = {}, {}, {}
	AzerothCapitalAppData = {
		version = 3, generated = mock.now - 600, market = ns.Scan.Market(),
		prices = { [HERB] = { 100, 100, 500 }, [ROOT] = { 100, 100, 500 }, [BLOOM] = { 100, 100, 500 } },
		plan = { gold = money or 100000, reserve = 0.25 },
		crafts = t.crafts or {
			{ spell = POTION, n = 20, profit = 9000, name = "Healing Potion", r = { { i = HERB, n = 1 }, { i = ROOT, n = 1 } } },
			{ spell = TONIC, n = 10, profit = 5000, name = "Mana Tonic", r = { { i = HERB, n = 1 }, { i = BLOOM, n = 1 } } },
		},
		shopping = {
			{ i = HERB, n = 30, cost = 3000, max = 110, vendor = false, name = "Peacebloom", u = { { s = POTION, n = 20 }, { s = TONIC, n = 10 } } },
			{ i = ROOT, n = 20, cost = 2000, max = 110, vendor = false, name = "Silverleaf", u = { { s = POTION, n = 20 } } },
			{ i = BLOOM, n = 10, cost = 1000, max = 110, vendor = false, name = "Mageroyal", u = { { s = TONIC, n = 10 } } },
		},
		deals = {}, carry = {}, routes = {}, notices = {}, posts = {},
	}
	AzerothCapitalDB.purchases.log = {}
	AzerothCapitalDB.crafted = {}
	mock.player.money = money or 100000
	ns.Session.startMoney = mock.player.money
	mock.commodityResults = {}
	for id, n in pairs(supply or { [HERB] = 200, [ROOT] = 200, [BLOOM] = 200 }) do
		mock.commodityResults[id] = { { unitPrice = 100, quantity = n, numOwnerItems = 0 }, { unitPrice = 300, quantity = 50, numOwnerItems = 0 } }
	end
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	ns.Touch()
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
end
-- The server's side of a purchase: the final price, then the sale.
local function quote(total) mock.fire("COMMODITY_PRICE_UPDATED", 0, total) end
local function sold(cost)
	mock.player.money = mock.player.money - cost
	mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
end

-- ------------------------------------------------- one list, one button
do
	visit()
	check(B.Shown(), "it opens by itself beside the auction house")
	check(B.st.phase == "check" and has(label(), "Checking the prices"), "the prices first: " .. tostring(label()))
	press()
	check(#calls("StartCommoditiesPurchase") == 0, "no purchase before they are read")
	check(#mock.searches == 1, "one search at a time: " .. #mock.searches)
	prices()
	check(B.st.phase == "ready" and #B.st.lines == 3, "then the list: " .. #B.st.lines)
	check(line(HERB).need == 30 and line(HERB).n == 30 and line(HERB).cost == 3000, "the herb two recipes ask for: one line, for both")
	check(has(table.concat(B.st.what, " · "), "20 × Healing Potion") and has(table.concat(B.st.what, " · "), "10 × Mana Tonic"), "what it is for: " .. table.concat(B.st.what, " · "))
	check(label() == "Start buying", "one button: " .. tostring(label()))
	check(has(B.frame.total:GetText(), "Total 60") and has(B.frame.total:GetText(), "you keep"), "the total over it, and the gold that stays: " .. tostring(B.frame.total:GetText()))
	check(shown(B.frame.step) == "" and not has(shown(B.frame.note), "went up"), "nothing said of a start not made, nor of a price that stands")
	local chips = 0
	for _, b in ipairs(A.bar.chips) do if b:IsShown() then chips = chips + 1 end end
	check(chips == 0, "the strip does not say it twice: " .. chips)

	press()
	local first = B.pending
	check(first and #calls("StartCommoditiesPurchase") == 1 and #calls("ConfirmCommoditiesPurchase") == 0, "a press: one purchase asked for")
	check(shown(B.frame.step) == "0 of 3 materials bought", "how far it is: " .. shown(B.frame.step))
	press()
	check(#calls("StartCommoditiesPurchase") == 1, "a press while the server answers does nothing")
	quote(first.cost)
	local c = calls("ConfirmCommoditiesPurchase")
	check(#c == 1 and c[1][2] == first.i and c[1][3] == first.n, "the price of the list: confirmed by itself, whole")
	sold(first.cost)
	check(first.l.done and not B.pending and #AzerothCapitalDB.purchases.log == 1, "bought, and recorded once: " .. #AzerothCapitalDB.purchases.log)
	check(shown(B.frame.step) == "1 of 3 materials bought", "one bought: " .. shown(B.frame.step))
	check(has(label(), "Buy ") and has(label(), "×"), "the same button names the next one: " .. tostring(label()))
	for _ = 1, 2 do
		press()
		local p = B.pending
		quote(p.cost)
		sold(p.cost)
	end
	check(B.st.phase == "done" and #calls("StartCommoditiesPurchase") == 3 and #calls("ConfirmCommoditiesPurchase") == 3, "three materials, three presses")
	check(mock.player.money == 100000 - 6000 and has(B.frame.total:GetText(), "Spent"), "what it cost: " .. tostring(B.frame.total:GetText()))
	check(#mock.violations == 0, "never a purchase outside a click, never two in one: " .. tostring(mock.violations[1]))
	check(has(shown(B.frame.step), "Now: ") and has(shown(B.frame.step), "mailbox"), "and what to do now: " .. shown(B.frame.step))
	check(ns.Follow.Get() == "craft" and ns.Follow.Left(POTION) == 20 and ns.Follow.Left(TONIC) == 10, "what it was bought for is followed from here to its sale")
	check(ns.Hud.Wanted(), "on the bar too")
	wait()
	press()
	check(not B.Shown() and B.st == nil, "closed")
	A.RefreshChips()
	check(not B.Shown(), "and it does not come back in this visit")
end

-- -------------------------------------------------------- the price moved
do
	visit()
	prices()
	press()
	local p = B.pending
	quote(p.cost + math.floor(p.cost * 0.05))
	check(#calls("ConfirmCommoditiesPurchase") == 0 and B.pending.awaiting and has(label(), "Now "), "5 % over the list: it asks: " .. tostring(label()))
	check(has(shown(B.frame.note), p.l.name .. " went up: from "), "says what it was and what it is: " .. shown(B.frame.note))
	local row
	for _, r in ipairs(B.frame.list) do if r.line == p.l then row = r end end
	check(row and has(shown(row.cost), "+5%"), "and by how much, on its line: " .. shown(row.cost))
	check(B.Press() == "hold" and #calls("ConfirmCommoditiesPurchase") == 0, "a press that was on its way is no yes")
	wait()
	press()
	check(#calls("ConfirmCommoditiesPurchase") == 1, "the press after says yes")
	sold(p.total)
	-- Over the most the line may cost: not bought, searched again.
	press()
	p = B.pending
	local asked = #mock.searches
	quote(p.l.max * p.n + 1)
	check(#calls("ConfirmCommoditiesPurchase") == 1 and #calls("CancelCommoditiesPurchase") == 1, "over the most: given up")
	check(not p.l.done and B.st.phase == "check" and #mock.searches == asked + 1, "and its price read again")
	mock.commodityResults[p.i] = { { unitPrice = 300, quantity = 50, numOwnerItems = 0 } }
	prices()
	check(line(p.i).n == 0 and has(label(), "Buy "), "dear now: left out, on to the next: " .. tostring(label()))
	-- Waiting for a yes that does not come: the server lets the price go.
	press()
	p = B.pending
	quote(p.cost + math.floor(p.cost * 0.08))
	check(B.pending.awaiting, "waiting for a yes")
	clock = clock + B.QUOTE + 1
	B.Tick()
	check(not B.pending and B.st.phase == "check", "too late: the price is read again")
	prices()
	check(#mock.violations == 0, "all in clicks")
	B.Close()
end

-- --------------------------------- dearer than it was counted on, and a no
do
	-- Before the first press: what Today counted was 100 each.
	visit()
	for _, l in ipairs(AzerothCapitalAppData.shopping) do l.max = 200 end
	for _, r in pairs(mock.commodityResults) do r[1].unitPrice = 130 end
	B.Close()
	ns.Touch()
	check(B.Open(), "opened on dearer prices")
	prices()
	check(has(shown(B.frame.note), " prices went up: ") and has(shown(B.frame.note), "s more than expected"), "said before anything is bought, with how much more: " .. shown(B.frame.note))
	check(has(shown(B.frame.list[1].cost), "+30%"), "each on its line: " .. shown(B.frame.list[1].cost))
	check(label() == "Start buying", "and the choice is the player's: " .. tostring(label()))
	-- He starts: that is the price now, and it is not said again.
	press()
	local p = B.pending
	quote(p.cost)
	sold(p.cost)
	check(not has(shown(B.frame.note), "went up") and has(label(), "Buy "), "agreed to: not said twice: " .. shown(B.frame.note) .. " " .. tostring(label()))
	-- Between two presses a search reads the next one dearer.
	local nxt
	for _, l in ipairs(B.st.lines) do if not l.done then nxt = nxt or l end end
	mock.commodityResults[nxt.i][1].unitPrice = 150
	answer(nxt.i)
	check(has(label(), "Now ") and has(label(), "buy it?") and B.Press() == "hold", "it asks, and waits a moment: " .. tostring(label()))
	wait()
	press()
	check(B.pending and B.pending.l == nxt, "then a press buys it")
	-- The server asks more still: left out, it is a no.
	quote(math.floor(B.pending.cost * 1.05))
	check(B.pending.awaiting, "dearer again: asked")
	local given = #calls("CancelCommoditiesPurchase")
	B.Toggle(nxt)
	check(not B.pending and nxt.off and #calls("CancelCommoditiesPurchase") == given + 1, "its tick taken off: not bought")
	check(shown(B.frame.step) == "1 of 2 materials bought", "and out of the count: " .. shown(B.frame.step))
	-- The last one left out too: the shopping is over, and what now is said.
	for _, l in ipairs(B.st.lines) do if not l.done and not l.off then B.Toggle(l) end end
	check(B.st.phase == "done" and has(shown(B.frame.step), "Now: "), "nothing left to buy: the next step: " .. shown(B.frame.step))
	ns.Follow.Stop()
	B.Close()
	-- A recipe he left a material of out is not what he buys for.
	visit()
	prices()
	B.Toggle(line(BLOOM))
	press()
	check(ns.Follow.Left(POTION) == 20 and ns.Follow.Left(TONIC) == nil, "only what can be made is followed")
	B.Close()
	ns.Follow.Stop()
end

-- ------------------------------------------------------------- the reserve
do
	-- 1g: a quarter stays, so 75 silver at most, for whole crafts.
	visit(nil, 4000)
	prices()
	local _, cost = B.Left()
	check(cost > 0 and cost <= 3000, "40 silver: what it asks leaves a quarter: " .. cost)
	check(has(B.st.notes[1], "stay set aside"), "and says so: " .. tostring(B.st.notes[1]))
	-- The gold went elsewhere meanwhile.
	mock.player.money = 1200
	press()
	check(#calls("StartCommoditiesPurchase") == 0 and B.st.phase == "done" and has(B.st.note, "Stopping here"), "the rest is the reserve: nothing is bought: " .. tostring(B.st.note))
	B.Close()
	-- A plan made when there was little: the share is of what the purse holds.
	visit(nil, 4000)
	B.Close()
	AzerothCapitalAppData.plan.gold = 100
	ns.Session.startMoney = 100
	ns.Touch()
	local spendable, reserve = S.Budget()
	check(reserve == 1000 and spendable == 3000, "a plan made with 1 silver, 40 in the purse now: a quarter of the 40 stays: " .. reserve)
end

-- -------------------------------- the client wants the confirmation pressed
do
	visit()
	prices()
	press()
	local p = B.pending
	quote(p.cost)
	check(#calls("ConfirmCommoditiesPurchase") == 1, "confirmed by itself")
	mock.expectErrors("blocked: C_AuctionHouse.ConfirmCommoditiesPurchase()")
	mock.fire("ADDON_ACTION_BLOCKED", "AzerothCapital", "C_AuctionHouse.ConfirmCommoditiesPurchase()")
	check(B.pending == p and p.awaiting and has(label(), "Confirm"), "refused by the client: the press is asked for: " .. tostring(label()))
	check(ns.db.settings.writeBoxes ~= false, "and nothing else is turned off for it")
	press()
	check(#calls("ConfirmCommoditiesPurchase") == 2, "the press confirms")
	sold(p.cost)
	press()
	p = B.pending
	quote(p.cost)
	check(#calls("ConfirmCommoditiesPurchase") == 2 and p.awaiting, "from now on each waits for its press")
	press()
	sold(p.cost)
	check(#calls("ConfirmCommoditiesPurchase") == 3 and p.l.done, "and goes on")
	ns.db.settings.confirmByHand = nil
	B.Close()
end

-- ------------------------------------------- no answer, and the house closed
do
	visit()
	prices()
	press()
	local p = B.pending
	quote(p.cost)
	clock = clock + B.WAIT + 1
	B.Tick()
	check(not B.pending and p.l.skip and has(B.st.note, "did not answer"), "confirmed and no answer: said, and never bought twice: " .. tostring(B.st.note))
	check(B.Left() == 2, "the others go on")
	-- Closed with a price waiting.
	press()
	p = B.pending
	quote(p.cost * 1.05)
	local before = #calls("CancelCommoditiesPurchase")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(not B.pending and not B.Shown() and #calls("CancelCommoditiesPurchase") == before + 1, "the house closed: nothing stays waiting")
	check(tick == nil, "and nothing keeps running")
	mock.fire("COMMODITY_PRICE_UPDATED", 0, 100)
	check(#calls("ConfirmCommoditiesPurchase") == 1, "a late price buys nothing")
	-- A search with no answer: once more, then the line says so.
	visit()
	local l = B.st.asked.l
	for _ = 1, 2 do clock = clock + B.ANSWER + 1 B.Tick() end
	check(l.mute and line(l.i).n == 0, "a search with no answer: once more, then left out")
	check(l.i == HERB, "(the herb both recipes take)")
	prices()
	check(B.st.phase == "done" and B.Left() == 0 and #calls("StartCommoditiesPurchase") == 0, "nothing is bought for crafts that cannot be made: " .. B.st.phase)
	check(has(shown(B.frame.note), "Peacebloom: the auction house did not answer") and label() == "Try again", "said, with the way on: " .. shown(B.frame.note) .. " / " .. tostring(label()))
	check(not B.Tried(HERB), "no answer is not a no")
	press()
	prices()
	check(B.st.phase == "ready" and B.Left() == 3, "asked again: the whole list")
	B.Close()
end

-- ------------------------------------------------------ the player's choices
do
	visit()
	prices()
	local _, all = B.Left()
	B.Toggle(line(BLOOM))
	local n, cost = B.Left()
	check(n == 2 and cost == all - line(BLOOM).cost, "a line left out: its gold off the total")
	B.Toggle(line(BLOOM))
	check(B.Left() == 3, "and back")
	-- The Next step key: nothing bought before the list was read.
	check(A.Next("buy") == "basket" and #calls("StartCommoditiesPurchase") == 0, "the key buys nothing before the button")
	press()
	local p = B.pending
	quote(p.cost)
	sold(p.cost)
	local b = mock.widget()
	b.OnClick = function() A.Next("buy") end
	b:Click()
	check(#calls("StartCommoditiesPurchase") == 2, "after it, each press of the key buys the next")
	-- Another window asks for another price: the answer is not ours.
	local w = mock.widget()
	w.OnClick = function() C_AuctionHouse.StartCommoditiesPurchase(SWORD, 1) end
	w:Click()
	quote(50)
	check(not B.pending and #calls("ConfirmCommoditiesPurchase") == 1, "another purchase started elsewhere: never confirmed for ours")
	B.Close()
	-- Off in the options: it does not open, the strip is as before.
	ns.db.settings.basket = false
	visit()
	check(not B.Shown() and A.bar.chips[1] and A.bar.chips[1]:IsShown(), "off: the strip alone")
	ns.db.settings.basket = nil
end

-- --------------------------------------- goods sold an auction at a time
do
	visit(nil, 1000000, { crafts = { { spell = POTION, n = 2, profit = 90000, name = "Goggles Kit", r = { { i = SWORD, n = 1 } } } } })
	B.Close()
	AzerothCapitalAppData.shopping = { { i = SWORD, n = 2, cost = 20000, max = 11000, vendor = false, name = "Flying Tiger Goggles", u = { { s = POTION, n = 2 } } } }
	AzerothCapitalAppData.prices[SWORD] = { 10000, 10000, 100 }
	mock.itemResults = mock.itemResults or {}
	mock.itemResults[SWORD] = { { auctionID = 71, buyoutAmount = 9000, quantity = 1, owners = { "x" } }, { auctionID = 72, buyoutAmount = 10000, quantity = 1, owners = { "x" } },
		{ auctionID = 73, buyoutAmount = 50000, quantity = 1, owners = { "x" } } }
	ns.Touch()
	check(B.Open(), "opened again on them")
	prices()
	check(line(SWORD) and line(SWORD).n == 2 and line(SWORD).cost == 19000, "the two cheapest: " .. tostring(line(SWORD) and line(SWORD).cost))
	press()
	local bids = calls("PlaceBid")
	check(#bids == 1 and bids[1][2] == 71 and bids[1][3] == 9000, "a press buys one of them at its buyout")
	mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 999)
	check(B.pending ~= nil, "another auction's end is not ours")
	mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 71)
	check(not B.pending and not line(SWORD).done, "one bought, one to go")
	press()
	mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 72)
	check(line(SWORD).done and B.st.phase == "done", "then the other")
	check(#mock.violations == 0, "all in clicks: " .. tostring(mock.violations[1]))
	B.Close()
end

-- (The refusal above is recorded, as every refusal is.)
check(#(AzerothCapitalDB.errors or {}) == 1, "no other error: " .. tostring(AzerothCapitalDB.errors and AzerothCapitalDB.errors[2] and AzerothCapitalDB.errors[2].m))
io.write(string.format("the shopping list: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
