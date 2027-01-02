-- Tests of vendor flipping (Vendor.lua, VendorUI.lua): the merchant's
-- prices from the client, the full scan's listings under them, prices
-- that load late or never, variants, the record, the check before buying,
-- a price that moves during the purchase, the sale to a merchant, alerts,
-- and the saved variables. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_vendor.lua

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

-- Timers that wait: run only when the clock reaches them.
local timers = {}
C_Timer = { After = function(delay, f) timers[#timers + 1] = { at = mock.now + math.ceil(delay or 0), f = f } end }
-- (Whole seconds, as the game's server time.)
local function run(seconds)
	local stop = mock.now + math.ceil(seconds or 0)
	for _ = 1, 10000 do
		local best
		for j, t in ipairs(timers) do
			if t.at <= stop and (not best or t.at < timers[best].at) then best = j end
		end
		if not best then break end
		local t = table.remove(timers, best)
		if t.at > mock.now then mock.now = t.at end
		t.f()
	end
	if stop > mock.now then mock.now = stop end
end

-- Items of these tests: name, quality, ilvl, minLevel, stack, sellPrice,
-- classID, subclassID, bindType (the mock's order).
mock.itemInfo[90001] = { "Thorium Test Bar", 1, 50, 0, 20, 300, 7, 7, 0 }
mock.itemInfo[90002] = { "Unloadable Thing", 1, 1, 0, 20, 50, 7, 7, 0 }
mock.itemInfo[90003] = { "Quest Relic", 1, 1, 0, 1, 0, 12, 0, 0 }
mock.itemInfo[90004] = { "Patched Gem", 2, 30, 0, 20, 120, 7, 4, 0 }
mock.cachedItems[15210] = true
mock.cachedItems[90003] = true

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
run(0)
AzerothCapitalDB.settings.autoScan = false
AzerothCapitalAppData = nil
local V, S, U = ns.Vendor, ns.Scan, ns.VendorUI
check(V and U and ns.MissingFiles and #ns.MissingFiles() == 0, "the files load")

-- Before any scan: the tab says what to do.
do
	check(ns.Terminal.ShowTab("vendor"), "the tab opens")
	local pane = ns.Terminal.panes.vendor
	check(pane and has(pane.title.text, "Nessuna scansione"), "before any scan it says how to get one: " .. tostring(pane and pane.title.text))
	check(not pane.buy.enabled and not pane.confirm.enabled, "nothing to buy")
	ns.Terminal.frame:Hide()
end

-- ------------------------------------------------------------ the engine
do
	local g = V.Opportunities({ { i = 1, n = 10, b = 900 }, { i = 1, n = 5, b = 500 }, { i = 1, n = 3, b = 330 }, { i = 2, n = 1, b = 999 }, { i = 2, n = 1, b = 1000 }, { i = 2, n = 1, b = 1001 } },
		function(i) return ({ [1] = 100, [2] = 1000 })[i] end, function(i) return i == 1 end)
	check(#g == 2 and g[1].i == 1 and g[1].n == 10 and g[1].p == 100 and g[2].n == 1 and g[2].p == 1, "under the price: in; at it and over it: out")
	check(#V.Opportunities({ { i = 3, n = 1, b = 1 } }, function() return nil end, function() return false end) == 0, "an unknown price is never an opportunity")
	check(#V.Opportunities({ { i = 3, n = 1, b = 1 } }, function() return 0 end, function() return false end) == 0, "a price of 0: no merchant buys it")
	check(V.Roi(1, 3) == 3333 and V.Roi(5, 0) == 0, "return in basis points, rounded down")
	local plan = V.Optimize(g, 0, nil, function() return 1 end)
	check(plan.n == 0 and plan.c == 0, "no gold, nothing bought")
end

-- --------------------------------------------- merchant prices from the client
local BUILD = 71309
check(V.Build() == BUILD, "the client's build number")
do
	-- Peacebloom: the client says 5; the item facts had 3 under this build
	-- (Blizzard changed it since).
	AzerothCapitalDB.items[2447] = { s = 3, v = BUILD, t = mock.now - 100 }
	local price, state = V.PriceOf(2447)
	check(price == 5 and state == "live", "the client's own price, now")
	check(AzerothCapitalDB.items[2447].s == 5 and AzerothCapitalDB.items[2447].v == BUILD and AzerothCapitalDB.items[2447].n == "Peacebloom", "the item facts follow it, with the build and the name")
	check(V.diag.changed >= 1, "a price Blizzard changed is counted")
	-- Not loaded, remembered under this build: the remembered price.
	AzerothCapitalDB.items[90004] = { s = 120, v = BUILD, t = mock.now }
	price, state = V.PriceOf(90004)
	check(price == 120 and state == "cache", "remembered under this build")
	-- Remembered under another build: unknown until the client says it.
	AzerothCapitalDB.items[90004].v = 70000
	price, state = V.PriceOf(90004)
	check(price == nil and state == "unknown", "read under another build: to read again")
	AzerothCapitalDB.items[90004] = nil
	check(select(2, V.PriceOf(90003)) == "none", "sells to no merchant")
	check(select(2, V.PriceOf(90001)) == "unknown", "not loaded yet: unknown, never 0")
end

-- ------------------------------------------------------------------ a scan
local function listing(itemID, count, buyout, extra)
	local r = { itemID = itemID, count = count, buyout = buyout }
	for k, v in pairs(extra or {}) do r[k] = v end
	return r
end
mock.replicate = {
	listing(2447, 20, 80),    -- 4c each, the merchant pays 5: +20
	listing(2447, 10, 50),    -- at the price: no
	listing(2447, 5, 100),    -- over it: no
	listing(765, 4, 16),      -- Silverleaf at its price (4): no
	listing(4368, 1, 900),    -- goggles, the merchant pays 1012: +112
	listing(4368, 1, 1100),   -- no
	listing(90001, 10, 2000), -- not loaded: 200c each for 300 → +1000 once it loads
	listing(90002, 5, 10),    -- never loads: never counted
	listing(90003, 1, 1),     -- sells to no merchant
	listing(2447, 20, 20, { owner = "Liraen" }), -- one's own: not for sale to oneself
	listing(15210, 1, 800, { bonus = { 12743 } }), -- a variant, the merchant pays 900: +100
}
S.atAuctionHouse = true
AuctionHouseFrame:Show()
mock.loadRequests = {}
check(S.Start(), "the scan starts")
mock.fire("REPLICATE_ITEM_LIST_UPDATE")
run(1)
check(V.state and V.state.partial, "while prices load, what is known is shown")
local function groupOf(i, k)
	for _, g in ipairs(V.Groups()) do if g.i == i and (not k or g.k == k) then return g end end
end
check(groupOf(2447) and groupOf(2447).n == 20 and groupOf(2447).p == 20 and groupOf(2447).kind == "commodity", "a commodity's level under the price; one's own listing left out")
check(groupOf(4368) and groupOf(4368).p == 112 and groupOf(4368).kind == "item", "an auction bought whole")
check(groupOf(15210, "b:12743") and groupOf(15210).p == 100, "a variant with its own key and price")
check(not groupOf(90001) and not groupOf(90003) and not groupOf(765), "nothing for an item still loading, unsellable, or at the price")
local asked = {}
for _, id in ipairs(mock.loadRequests) do asked[id] = (asked[id] or 0) + 1 end
check(asked[90001] == 1 and asked[90002] == 1, "the client asked once for each item it lacks")
-- 90001 loads; 90002 fails twice.
mock.cachedItems[90001] = true
mock.fire("GET_ITEM_INFO_RECEIVED", 90001, true)
mock.fire("ITEM_DATA_LOAD_RESULT", 90001, true)
mock.fire("GET_ITEM_INFO_RECEIVED", 90002, false)
run(1)
check(#mock.loadRequests == 3, "a failed request is sent once more")
mock.fire("GET_ITEM_INFO_RECEIVED", 90002, false)
run(3)
check(groupOf(90001) and groupOf(90001).p == 1000 and groupOf(90001).n == 10, "a price that loads later finds its listing")
check(not groupOf(90002), "a price that never loads: no opportunity")
check(not V.state.partial, "every price in: the list is final")
local d = V.diag
check(d.listings == 11 and d.missing == 1 and d.unsellable == 1 and d.priced >= 5, "the scan's numbers: " .. d.listings .. " " .. d.missing .. " " .. d.unsellable .. " " .. d.priced)
check(#V.DiagLines() == 2 and has(V.DiagLines()[1], "copertura"), "/ac vendor diag")
local first = V.Groups()[1]
check(first.i == 90001, "the most profitable first")
check(V.state.plan and V.state.plan.all and V.state.plan.p == 1000 + 112 + 100 + 20, "the gold pays for all of them")

-- The record: four found; saved for the app.
local db = AzerothCapitalDB.flips
local found = 0
for _, e in ipairs(db.log) do if e.e == "d" then found = found + 1 end end
check(found == 4, "four found in the record: " .. found)
check(db.last and #db.last.l == 4 and db.last.p["2447|"] == 5 and db.last.cm[2447] == 1 and db.last.cm[4368] == 0 and db.last.b == BUILD and db.last.gold == mock.player.money, "the last scan saved for the app")
local saved = mock.serialize("AzerothCapitalDB", AzerothCapitalDB)
check(not has(saved, "Seller"), "no seller's name saved")

-- Alerts: once, and never twice for the same.
check(V.lastAlert and has(V.lastAlert.text, "Thorium Test Bar"), "an alert for the best new one")
-- The notice is an item of the news feed now (the minimap button's badge
-- counts it; a click opens its line), no longer a toast on screen.
local flip = ns.News.Items(1)[1]
check(flip and flip.kind == "vendor" and has(flip.text, "Thorium Test Bar") and flip.action == "vendor:90001" and V.toast == nil, "a notice in the news feed: " .. tostring(flip and flip.text))
check(not flip.urgent, "under a gold of profit: not in the middle of the screen")
local sounds = mock.sounds
check(not V.SoundOn(), "the sound is off by default")

-- ------------------------------------------------------- the terminal's tab
ns.Terminal.ShowTab("vendor")
local pane = ns.Terminal.panes.vendor
check(pane and pane.rows[1].shown and pane.rows[1].g.i == 90001, "the tab lists them, the best first")
check(has(pane.title.text, "4 opportunità"), "the totals: " .. tostring(pane.title.text))
U.Sort("c")
check(pane.rows[1].g.i == 90001, "sorted by investment")
U.Sort("c")
check(pane.rows[1].g.i == 2447, "and the other way: the smallest first")
U.CycleFilter("p")
U.CycleFilter("p")
check(U.filter.p == 5000 and not pane.rows[3].shown, "a filter on the profit (min 50s): " .. tostring(U.filter.p))
-- The headers say their filter and sort in what the game's fonts draw:
-- «min 50s», «max 5 min», «v» the biggest first, «^» the smallest first.
local head = pane.heads.p.label:GetText()
check(U.FilterText("p") == "min " .. ns.Coins(5000) and has(head, "min " .. ns.Coins(5000)) and not has(head, "≥"), "the profit's header: " .. tostring(head))
U.filter.age, U.filter.c = 1, -1
check(U.FilterText("age") == "max 5 min" and U.FilterText("c") == "entro il tuo oro", "the age's and the gold's: " .. tostring(U.FilterText("c")))
U.Sort("c")
local sorted = pane.heads.c.label:GetText()
check(sorted:find(" v", 1, true) ~= nil and not has(sorted, "▼"), "the sort's mark, the biggest first: " .. tostring(sorted))
U.Sort("c")
check(pane.heads.c.label:GetText():find(" ^", 1, true) ~= nil, "and the smallest first: " .. tostring(pane.heads.c.label:GetText()))
U.filter = {}
U.Sort("p")
U.Refresh()

-- ---------------------------------------------------- check before buying
mock.calls, mock.violations, mock.searches = {}, {}, {}
U.Select(2447)
check(mock.searches[#mock.searches] == 2447 and V.check and V.check.searching, "a click searches the line again")
-- (3 more are another character's of the player: not to buy.)
mock.commodityResults[2447] = { { unitPrice = 3, quantity = 3, numOwnerItems = 0, totalNumberOfOwners = 1, owners = {}, containsOwnerItem = false, containsAccountItem = true },
	{ unitPrice = 4, quantity = 20, numOwnerItems = 0 }, { unitPrice = 6, quantity = 30, numOwnerItems = 0 } }
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
run(0.5)
check(V.check.status == "ok" and V.check.units == 20 and V.check.cost == 80 and V.check.profit == 20, "the units under the price now")
check(groupOf(2447).state == "checked", "the line says it was checked")
ns.Terminal.Refresh()
check(pane.buy.enabled and has(pane.buy.text, "20"), "Buy offered: " .. tostring(pane.buy.text))
pane.buy:Click()
check(mock.calls[1] and mock.calls[1][1] == "StartCommoditiesPurchase" and mock.calls[1][2] == 2447 and mock.calls[1][3] == 20, "one game action: the purchase starts")
-- The server's price is up but still under the merchant's.
mock.fire("COMMODITY_PRICE_UPDATED", 4, 90)
ns.Terminal.Refresh()
check(V.pending and V.pending.awaiting and has(V.status, "salito"), "a higher final price is said: " .. tostring(V.status))
-- The answers to something else: an auction bought meanwhile in the game's
-- window, an error about a post of yours.
mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 555)
mock.fire("AUCTION_HOUSE_SHOW_ERROR", Enum.AuctionHouseError.BoundItem)
check(V.pending and V.pending.awaiting and has(V.status, "salito"), "another purchase's answer, or a post's error, is not ours: " .. tostring(V.status))
check(pane.confirm.enabled, "Confirm offered")
pane.confirm:Click()
check(mock.calls[2] and mock.calls[2][1] == "ConfirmCommoditiesPurchase", "the second click confirms")
local before = #AzerothCapitalDB.purchases.log
mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
run(0.5)
local log = AzerothCapitalDB.purchases.log
check(#log == before + 1 and log[#log].i == 2447 and log[#log].s == 90 and log[#log].vf == true, "one purchase in the ledger, marked as a vendor flip")
local function held() return db.hold[mock.player.guid] or {} end
check(held()[2447] and held()[2447].n == 20 and held()[2447].c == 90, "20 units to sell to a merchant, this character's, at their cost")
local bought
for _, e in ipairs(db.log) do if e.e == "b" and e.i == 2447 then bought = e end end
check(bought and bought.d and bought.p == 10, "the record: bought, when it was found, the profit expected")
check(#mock.violations == 0, "no game action outside a click: " .. table.concat(mock.violations, "; "))

-- The price moves under the merchant's during the purchase: cancelled.
mock.calls = {}
mock.commodityResults[2447] = { { unitPrice = 4, quantity = 10, numOwnerItems = 0 } }
V.Verify(2447)
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
run(0.5)
ns.Terminal.Refresh()
pane.buy:Click()
mock.fire("COMMODITY_PRICE_UPDATED", 5, 50)
check(mock.calls[2] and mock.calls[2][1] == "CancelCommoditiesPurchase" and not V.pending, "a final price with no profit: cancelled")
check(not groupOf(2447), "and the line withdrawn")
local withdrawn
for _, e in ipairs(db.log) do if e.e == "x" and e.i == 2447 and e.why == "changed" then withdrawn = e end end
check(withdrawn, "the record says why")

-- The last click checks again: the merchant's price changed between the
-- server's price and Confirm (a hotfix), or the gold went meanwhile.
do
	local st = V.state
	st.listings[#st.listings + 1] = { i = 765, k = "", n = 4, b = 8, vs = 4 }
	st.prices["765|"], st.states["765|"] = 4, "live"
	V.Rebuild(nil)
	mock.calls = {}
	mock.commodityResults[765] = { { unitPrice = 2, quantity = 4, numOwnerItems = 0 } }
	V.Verify(765)
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 765)
	run(1)
	ns.Terminal.Refresh()
	pane.buy:Click()
	mock.fire("COMMODITY_PRICE_UPDATED", 2, 8)
	mock.itemInfo[765][6] = 2 -- the merchant now pays 2c: 8c for 4 earns nothing
	V.live[765] = nil
	ns.Terminal.Refresh()
	pane.confirm:Click()
	check(mock.calls[2] and mock.calls[2][1] == "CancelCommoditiesPurchase" and not V.pending and not groupOf(765), "a merchant price that fell before Confirm: cancelled, withdrawn")
	mock.itemInfo[765][6] = 4
	V.live[765] = nil
	-- The gold spent elsewhere before Confirm.
	st.listings[#st.listings + 1] = { i = 765, k = "", n = 4, b = 8, vs = 4 }
	V.Rebuild(nil)
	mock.calls = {}
	V.Verify(765)
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 765)
	run(1)
	ns.Terminal.Refresh()
	pane.buy:Click()
	mock.fire("COMMODITY_PRICE_UPDATED", 2, 8)
	local money = mock.player.money
	mock.player.money = 5
	ns.Terminal.Refresh()
	pane.confirm:Click()
	check(mock.calls[2] and mock.calls[2][1] == "CancelCommoditiesPurchase" and not V.pending and has(V.status, "oro"), "not enough gold at Confirm: cancelled, said: " .. tostring(V.status))
	mock.player.money = money
	for j = #st.listings, 1, -1 do if st.listings[j].i == 765 then table.remove(st.listings, j) end end
	V.Rebuild(nil)
end

-- An item's auction: the search's row, its link, one bid.
mock.calls = {}
mock.itemResults[4368] = { { auctionID = 77, buyoutAmount = 900, quantity = 1, itemLink = mock.link(4368) }, { auctionID = 78, buyoutAmount = 1500, quantity = 1, itemLink = mock.link(4368) } }
V.Verify(4368)
mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 4368 })
run(0.5)
check(V.check.status == "ok" and V.check.units == 1 and V.check.profit == 112, "only the auction under the price")
ns.Terminal.Refresh()
pane.buy:Click()
check(mock.calls[1] and mock.calls[1][1] == "PlaceBid" and mock.calls[1][2] == 77 and mock.calls[1][3] == 900, "the bid on that auction, for its buyout")
before = #AzerothCapitalDB.purchases.log
mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
check(V.pending and V.pending.auctionID == 77, "goods that stack bought elsewhere: our bid still waits")
mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 77)
mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 77)
run(0.5)
check(#AzerothCapitalDB.purchases.log == before + 1 and AzerothCapitalDB.purchases.log[before + 1].vf, "bought once, even if the server says it twice")

-- A bid the server never answers (a request its limit dropped): after
-- V.WAIT seconds it is taken as gone, said, and Check and Buy come back;
-- a bid still waiting when the window closes is forgotten too. A late
-- answer is still recorded, as a flip.
do
	local function bid(id)
		mock.calls = {}
		mock.itemResults[4368] = { { auctionID = id, buyoutAmount = 900, quantity = 1, itemLink = mock.link(4368) } }
		V.Verify(4368)
		mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 4368 })
		run(0.5)
		ns.Terminal.Refresh()
		pane.buy:Click()
		return mock.calls[1] and mock.calls[1][1] == "PlaceBid" and mock.calls[1][2] == id and V.pending ~= nil
	end
	check(bid(81), "a bid sent")
	ns.Terminal.Refresh()
	check(not pane.check.enabled and not pane.buy.enabled and V.Verify(4368) == false, "while it waits: no Check, no Buy")
	run(5)
	check(V.pending ~= nil and V.Busy(), "five seconds on: still waiting")
	run(V.WAIT)
	ns.Terminal.Refresh()
	check(V.pending == nil and not V.Busy() and has(V.status, "Il server non ha risposto all'acquisto") and pane.check.enabled, "no answer: given up, said, Check back: " .. tostring(V.status))
	before = #AzerothCapitalDB.purchases.log
	mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 81)
	run(0.5)
	local e = AzerothCapitalDB.purchases.log[before + 1]
	check(#AzerothCapitalDB.purchases.log == before + 1 and e.i == 4368 and e.vf and has(V.status, "Comprati 1"), "its late answer: recorded as a flip, said: " .. tostring(V.status))
	-- The window closes while a bid waits.
	check(bid(82), "another bid sent")
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(V.pending == nil and not V.Busy(), "the window closed: no longer waited for")
	mock.fire("AUCTION_HOUSE_SHOW")
	before = #AzerothCapitalDB.purchases.log
	mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 82)
	run(0.5)
	e = AzerothCapitalDB.purchases.log[before + 1]
	check(#AzerothCapitalDB.purchases.log == before + 1 and e.i == 4368 and e.vf, "its answer after the window closed: recorded as a flip")
	check(#mock.violations == 0, "every bid the player's click")
end

-- Gone by the time it is checked: withdrawn, nothing bought.
mock.calls = {}
mock.itemResults[15210] = { { auctionID = 90, buyoutAmount = 950, quantity = 1, itemLink = mock.link(15210, { 12743 }) } }
V.Verify(15210)
mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 15210 })
run(0.5)
check(not groupOf(15210) and #mock.calls == 0, "an opportunity gone: off the list, no purchase")
ns.Terminal.Refresh()
check(not pane.buy.enabled, "Buy is not offered")

-- A variant the base item's search does not show keeps its line: the
-- search cannot say it is gone.
do
	local st = V.state
	st.listings[#st.listings + 1] = { i = 15211, k = "b:999", n = 1, b = 100, vs = 700 }
	st.prices["15211|b:999"], st.states["15211|b:999"] = 700, "live"
	V.Rebuild(nil)
	mock.itemResults[15211] = { { auctionID = 91, buyoutAmount = 5000, quantity = 1, itemLink = mock.link(15211) } }
	mock.cachedItems[15211] = true
	check(V.Verify(15211), "the variant's item searched")
	mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 15211 })
	run(1)
	check(groupOf(15211, "b:999") ~= nil and has(V.status, "variante"), "not shown by the search: kept, and said: " .. tostring(V.status))
	for j = #st.listings, 1, -1 do if st.listings[j].i == 15211 then table.remove(st.listings, j) end end
	V.Rebuild(nil)
end

-- Not enough gold (with the reserve): nothing to buy.
mock.itemResults[90001] = nil
mock.commodityResults[90001] = { { unitPrice = 200, quantity = 10, numOwnerItems = 0 } }
local money = mock.player.money
mock.player.money = 150
V.Verify(90001)
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 90001)
run(0.5)
check(V.NextBuy() == nil and select(2, V.NextBuy()) == "gold", "too little gold: nothing offered")
mock.player.money = 1000
AzerothCapitalDB.settings.flipReserve = 50
local b = V.NextBuy()
check(b and b.qty == 2 and b.cost == 400, "the reserve keeps half the gold: 2 units")
AzerothCapitalDB.settings.flipReserve = nil
mock.player.money = money
V.CancelPending()

-- ---------------------------------------------------- sold to a merchant
local counts = { [2447] = 20, [4368] = 1 }
C_Item.GetItemCount = function(id) return counts[id] or 0 end
mock.fire("MERCHANT_SHOW")
counts[2447] = 0
mock.player.money = mock.player.money + 100 + 37 -- the units, and junk
mock.fire("BAG_UPDATE_DELAYED")
run(1)
local sale
for _, e in ipairs(db.log) do if e.e == "s" and e.i == 2447 then sale = e end end
check(sale and sale.n == 20 and sale.r == 100 and sale.c == 90 and sale.p == 10, "20 sold for 1s: 10c earned on their cost")
check(not held()[2447], "nothing left to sell of them")
-- Bought back in the same visit: the sale shrinks.
counts[2447] = 5
mock.player.money = mock.player.money - 25
mock.fire("BAG_UPDATE_DELAYED")
run(1)
check(sale.n == 15 and sale.r == 75 and held()[2447] and held()[2447].n == 5, "a buyback takes the sale back")
-- Gone from the bags without the gold: not a sale.
counts[4368] = 0
mock.fire("BAG_UPDATE_DELAYED")
run(1)
local goggles
for _, e in ipairs(db.log) do if e.e == "s" and e.i == 4368 then goggles = e end end
check(not goggles and held()[4368], "no gold, no sale")
mock.fire("MERCHANT_CLOSED")
-- Another character selling the same item: not this one's units.
do
	local guid = mock.player.guid
	mock.player.guid = "Player-1403-0B0B0B0B"
	counts[4368] = 1
	mock.fire("MERCHANT_SHOW")
	counts[4368] = 0
	mock.player.money = mock.player.money + 1012
	mock.fire("BAG_UPDATE_DELAYED")
	run(1)
	mock.fire("MERCHANT_CLOSED")
	local sold
	for _, e in ipairs(db.log) do if e.e == "s" and e.i == 4368 then sold = e end end
	check(not sold, "another character's sale is not this one's flip")
	mock.player.guid = guid
end

-- ---------------------------------------------------------- the next scan
-- 15 minutes later: the goggles are gone, a new listing came; the old
-- ones are not found twice.
mock.now = mock.now + 16 * 60
mock.replicate = {
	listing(90001, 10, 2000),
	listing(765, 4, 8),        -- new: Silverleaf at 2c each
}
local alerted = V.lastAlert
AzerothCapitalDB.settings.flipAlertProfit = 0
check(S.Start(), "the next scan")
mock.fire("REPLICATE_ITEM_LIST_UPDATE")
run(5)
local finds, gone = 0, 0
for _, e in ipairs(db.log) do
	if e.e == "d" and e.i == 90001 then finds = finds + 1 end
	if e.e == "x" and e.i == 4368 and e.why == "gone" then gone = gone + 1 end
end
check(finds == 1, "the same listing is the same opportunity: found once")
check(gone == 0, "the goggles were bought, not gone")
check(groupOf(765) and groupOf(765).p == 8, "the new one")
check(V.lastAlert ~= alerted and has(V.lastAlert.text, "Silverleaf") or false, "alerted for the new one only")

-- A scan where an item's price does not load: its opportunity is not
-- called gone (it was not checked), and the list says it is incomplete.
do
	mock.now = mock.now + 16 * 60
	local opened
	for key, o in pairs(db.open) do if o.i == 90001 then opened = key end end
	check(opened ~= nil, "the bar is an open opportunity")
	mock.cachedItems[90001] = nil
	V.live[90001] = nil
	AzerothCapitalDB.items[90001].v = 1 -- read under another build: unknown now
	mock.replicate = { listing(90001, 10, 2000) }
	S.Start()
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	run(1)
	mock.fire("GET_ITEM_INFO_RECEIVED", 90001, false)
	run(1)
	mock.fire("GET_ITEM_INFO_RECEIVED", 90001, false)
	run(5)
	check(db.open[opened] ~= nil, "not priced this time: still open, not gone")
	local gone = false
	for _, e in ipairs(db.log) do if e.e == "x" and e.i == 90001 then gone = true end end
	check(not gone, "and not recorded as gone")
	check(V.state.missing == 1 and has(U.Summary(), "senza prezzo"), "the list says some were not checked: " .. tostring(U.Summary()))
	mock.cachedItems[90001] = true
	AzerothCapitalDB.items[90001].v = 71309
end

-- An alert threshold over it: no alert.
AzerothCapitalDB.settings.flipAlertProfit = 50000
local last = V.lastAlert
mock.now = mock.now + 16 * 60
mock.replicate = { listing(765, 4, 4) }
S.Start()
mock.fire("REPLICATE_ITEM_LIST_UPDATE")
run(5)
check(V.lastAlert == last, "under the alert threshold: no alert")
AzerothCapitalDB.settings.flipAlertProfit = nil

-- -------------------------------------- the window closes during a scan
mock.now = mock.now + 16 * 60
mock.cachedItems[90004] = nil
mock.replicate = { listing(90004, 1, 10), listing(4368, 1, 100) }
mock.itemInfo[90005] = { "Late Blade", 2, 30, 20, 1, 500, 2, 7, 2, "INVTYPE_WEAPON" }
mock.replicate[#mock.replicate + 1] = listing(90005, 1, 100)
S.Start()
mock.fire("REPLICATE_ITEM_LIST_UPDATE")
run(0)
mock.fire("AUCTION_HOUSE_CLOSED")
AuctionHouseFrame:Hide()
mock.cachedItems[90004] = true
mock.cachedItems[90005] = true
mock.fire("GET_ITEM_INFO_RECEIVED", 90004, true)
mock.fire("GET_ITEM_INFO_RECEIVED", 90005, true)
run(5)
check(groupOf(90004) and groupOf(90004).p == 110, "a price after the window closed still counts (a plain trade good)")
check(not groupOf(90005), "a weapon whose link can no longer be read is left (it could be a variant)")
check(V.Verify(90004) == false and has(V.status, "casa d'aste"), "away from the auction house: no check, it says why")

-- ------------------------------------------- another house's opportunities
do
	AuctionHouseFrame:Show()
	local market = V.state.market
	V.state.market = "eu/normal/horde"
	check(V.FreshCount() == 0, "another house's: no count on the minimap")
	check(V.Verify(90004) == false and has(V.status, "altra casa"), "another house's: not checked here, it says why: " .. tostring(V.status))
	local first = U.Summary()
	check(type(first) == "string", "the summary still reads")
	V.state.market = market
	AuctionHouseFrame:Hide()
end

-- ------------------------------------------------- after a reload
local snapshot = AzerothCapitalDB.flips.last
V.state = nil
V.Restore()
check(V.state and #V.Groups() == #V.Opportunities(V.state.listings, function(i, k) return V.state.prices[i .. "|" .. k] end, V.IsCommodity), "the last scan comes back after a reload")
for _, g in ipairs(V.Groups()) do check(g.state ~= "live", "after a reload a price is remembered, not live") end
-- Under another build: nothing until the client says the prices again.
snapshot.b = 1
V.state = nil
V.Restore()
check(#V.Groups() == 0, "another build: no remembered price is used")
snapshot.b = BUILD

-- What the desktop app reads (crates/capital-savedvars' tests read the
-- copy in fixtures/vendor_harness_output.lua; scripts/test-all.sh checks
-- the two are the same).
-- (The install's random number, fixed: the copy is the same at each run.)
AzerothCapitalDB.share.id, AzerothCapitalDB.share.key = "Demo0000000000000Card0", "DemoSecret00000000000000000000000000Harness"
local out = io.open("out/Vendor.lua", "w")
if out then
	out:write(mock.serialize("AzerothCapitalDB", AzerothCapitalDB))
	out:close()
end

-- The purse's gold, once for all of them: how many it buys, what those earn
-- and cost, and the alert's "and N more".
do
	local saved, money = V.state, mock.player.money
	local function offer(i, n, unit, worth)
		return { i = i, k = "", key = "fresh:" .. i, kind = "commodity", n = n, c = n * unit, p = n * (worth - unit), low = unit, roi = (worth - unit) / unit,
			lots = { { n = n, c = n * unit, p = n * (worth - unit), u = unit } } }
	end
	V.state = { market = V.Here(), at = ns.Now(), groups = { offer(3371, 30, 100, 300), offer(765, 10, 200, 500) }, listings = {}, slots = 10 }
	mock.player.money = 0
	local function counted()
		local n, p, c = V.FreshCount()
		return n .. " " .. p .. " " .. c
	end
	check(counted() == "0 0 0", "an empty purse: none of them: " .. counted())
	mock.player.money = 1000
	check(counted() == "1 2000 1000", "ten silver: ten of the first, and none of the second: " .. counted())
	mock.player.money = 3400
	check(counted() == "2 6600 3400", "the second with what the first leaves: " .. counted())
	mock.player.money = 50000
	check(counted() == "2 9000 5000", "all of them: " .. counted())
	local db2 = V.DB()
	db2.seen, db2.part = {}, nil
	AzerothCapitalDB.settings.flipAlertProfit, AzerothCapitalDB.settings.flipAlertRoi = 100, 0
	mock.player.money = 1000
	mock.now = mock.now + 3600
	V.state.at = ns.Now()
	V.AlertNew(V.state)
	check(V.lastAlert and has(V.lastAlert.text, "×10, investi 10s, guadagni 20s") and not has(V.lastAlert.text, "e altre"), "told for the part the purse buys, and no other with it: " .. tostring(V.lastAlert and V.lastAlert.text))
	-- The rest of it, once the gold is there; never the same twice.
	local told = V.lastAlert
	mock.now = mock.now + 1200
	V.AlertNew(V.state)
	check(V.lastAlert == told, "the same purse: not told again")
	mock.player.money = 1100
	V.AlertNew(V.state)
	check(V.lastAlert == told, "nor for one more")
	mock.player.money = 50000
	mock.now = mock.now + 1200
	V.AlertNew(V.state)
	check(V.lastAlert ~= told and has(V.lastAlert.text, "×30, investi 30s, guadagni 60s"), "the purse buys all of it now: told: " .. tostring(V.lastAlert and V.lastAlert.text))
	told = V.lastAlert
	mock.now = mock.now + 1200
	V.AlertNew(V.state)
	check(V.lastAlert == told and db2.part == nil, "and once")
	AzerothCapitalDB.settings.flipAlertProfit, AzerothCapitalDB.settings.flipAlertRoi = nil, nil
	V.state, mock.player.money = saved, money
end

-- A row of the game's item search groups copies of an item that does not
-- stack, at one price each: ten at 900 are one row of 10 at 900, and a
-- purchase buys one of them (seen in game: ten copies of a formula at the
-- merchant's price read as a tenth of it, a flip that was none).
do
	AuctionHouseFrame:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	check(V.Verify(4368), "the auction house open again: a check starts: " .. tostring(V.status))
	mock.calls = {}
	mock.itemResults[4368] = { { auctionID = 79, buyoutAmount = 900, quantity = 10, itemLink = mock.link(4368) } }
	V.Verify(4368)
	mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 4368 })
	run(0.5)
	check(V.check.status == "ok" and V.check.units == 10 and V.check.cost == 9000 and V.check.profit == 1120,
		"ten copies at 900 each: 9000 to spend, 112 earned on each: " .. tostring(V.check.units) .. " " .. tostring(V.check.cost) .. " " .. tostring(V.check.profit))
	ns.Terminal.Refresh()
	pane.buy:Click()
	check(mock.calls[1] and mock.calls[1][1] == "PlaceBid" and mock.calls[1][2] == 79 and mock.calls[1][3] == 900 and V.pending and V.pending.qty == 1,
		"one copy bought, at its own price")
	local was = #AzerothCapitalDB.purchases.log
	mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 79)
	run(0.5)
	local e = AzerothCapitalDB.purchases.log[was + 1]
	check(e and e.i == 4368 and e.n == 1 and e.s == 900, "the ledger: one copy for 900: " .. tostring(e and e.n) .. " " .. tostring(e and e.s))
	-- Ten copies at the merchant's price: nothing to earn, no line.
	mock.itemResults[4368] = { { auctionID = 84, buyoutAmount = 1012, quantity = 10, itemLink = mock.link(4368) } }
	V.Verify(4368)
	mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 4368 })
	run(0.5)
	check(V.check.status ~= "ok" and (V.check.units or 0) == 0, "copies at the merchant's price: no flip: " .. tostring(V.check.status))
	-- An item that stacks keeps the old reading: the row's units for its price.
	local Q = ns.Queue
	local stack = C_Item.GetItemMaxStackSizeByID
	C_Item.GetItemMaxStackSizeByID = function(id) return id == 4368 and 20 or 1 end
	mock.itemResults[4368] = { { auctionID = 85, buyoutAmount = 900, quantity = 10, itemLink = mock.link(4368) } }
	local rows = Q.ItemRows({ itemID = 4368 })
	check(rows[1].unit == 90 and not rows[1].each, "a stack of 10 for 900: 90 each")
	C_Item.GetItemMaxStackSizeByID = stack
	rows = Q.ItemRows({ itemID = 4368 })
	check(rows[1].unit == 900 and rows[1].each, "copies of an item that does not stack: 900 each")
	V.Rebuild(nil)
	mock.fire("AUCTION_HOUSE_CLOSED")
	AuctionHouseFrame:Hide()
end

-- Older saved variables: no `flips`, item facts without build or name.
AzerothCapitalDB.flips = nil
AzerothCapitalDB.items[2447] = { s = 5, t = mock.now }
check(V.DB().open and V.DB().log, "a save without the record starts one")
mock.cachedItems[2447] = nil
check(select(2, V.PriceOf(2447)) == "live" or select(2, V.PriceOf(2447)) == "unknown", "item facts of before: read again")
mock.cachedItems[2447] = true

check(#mock.violations == 0, "never a game action outside a click: " .. table.concat(mock.violations, "; "))
check(mock.sounds == sounds, "no sound while it is off")

io.write(string.format("vendor tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
