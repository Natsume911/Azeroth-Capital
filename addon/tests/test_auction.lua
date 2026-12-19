-- Tests of the auction house panel (AuctionQueue.lua + AuctionUI.lua)
-- against the simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_auction.lua
--
-- The mock fails any restricted call (buy, post, cancel) made outside a
-- click, or a second one within the same click.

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
local Q, UI = ns.Queue, ns.AuctionUI
check(not UI.Enabled() and AzerothCapitalDB.settings.panels == nil and AzerothCapitalDB.settings.alertSound == true, "the panels are off by default (the game's own window carries the work), the sound on")
-- This file tests the optional Auction panel: the panels are turned on.
AzerothCapitalDB.settings.panels = true
check(AzerothCapitalDB.settings.auctionPanel == nil and UI.Enabled(), "with the panels on, the Auction panel is on (no Auctionator)")

AzerothCapitalAppData = {
	version = 2, generated = mock.now - 3600, market = "eu/normal/alliance", attribution = "Data by Umbral Market",
	prices = { [2447] = { 95, 100, 2500 } },
	shopping = {
		{ i = 2447, n = 30, cost = 3000, max = 110, vendor = false, name = "Peacebloom" },
		{ i = 3371, n = 20, cost = 400, max = 21, vendor = true, name = "Empty Vial" },
	},
	deals = { { i = 4368, n = 1, max = 1000, sell = 1800, name = "Flying Tiger Goggles" } },
	posts = { { i = 765, n = 7, min = 40, normal = 60, max = 90, name = "Silverleaf" } },
	crafts = {},
	routes = {},
	notices = { { kind = "undercut", i = 118, text = "Minor Healing Potion: superata da 40s" } },
}

-- -------------------------------------------------------- login notices
mock.printed, mock.onScreen, mock.sounds = {}, {}, 0
mock.fire("PLAYER_LOGIN")
check(#mock.onScreen == 1 and mock.onScreen[1]:find("1 tua asta ha qualcuno sotto di te", 1, true) ~= nil, "undercut alert on screen at login")
-- The undercut sentence is in the news feed now, pointing to the game's
-- Auctions tab; the chat gets the one short line that there is news.
local undercutNews
for _, e in ipairs(ns.News.Items()) do if e.kind == "undercut" then undercutNews = e end end
check(undercutNews and undercutNews.text:find("1 tua asta ha qualcuno sotto di te, secondo l'app", 1, true) ~= nil and not undercutNews.text:find("superat", 1, true)
	and undercutNews.text:find("scheda Aste", 1, true) ~= nil, "in the news, pointing to the game's Auctions tab: " .. tostring(undercutNews and undercutNews.text))
check(mock.sounds == 1, "alert sound")
check(#mock.printed == 1 and mock.printed[1]:find("novità — clic sul pulsante della minimappa", 1, true) ~= nil, "one short chat line at login, no more: " .. table.concat(mock.printed, " / "))

-- What probably sold while away comes first, in green; undercuts in orange.
do
	local notices = AzerothCapitalAppData.notices
	AzerothCapitalAppData.notices = {
		{ kind = "sold", i = 118, text = "Mentre eri via: 2 aste probabilmente vendute, circa 54g netti da ritirare alla posta." },
		notices[1],
	}
	mock.printed = {}
	check(ns.ShowNotices(3) == 2, "both notices shown")
	local sold, undercut
	for _, l in ipairs(mock.printed) do
		if l:find("probabilmente vendute", 1, true) then sold = l end
		if l:find("superata da 40s", 1, true) then undercut = l end
	end
	check(sold and sold:find("|cff66db80•|r", 1, true) ~= nil, "what probably sold is printed in green")
	check(undercut and undercut:find("|cffff9030•|r", 1, true) ~= nil, "an undercut auction in orange")
	AzerothCapitalAppData.notices = notices
end

-- ------------------------------------------------------ undercut tab
mock.searches = {}
mock.fire("AUCTION_HOUSE_SHOW")
local f = AzerothCapitalAuctionPanel
check(f ~= nil and f:IsShown(), "panel shown with the auction house")
check(Q.mode == "buy" and Q.scanAll and mock.searches[1] == 2447 and #mock.calls == 0,
	"opens on Buy, the first tab with something to do (Buy, Sell, Undercut), and searches it by itself: " .. tostring(Q.mode))
f.tabs.cancel:Click()
check(Q.mode == "cancel" and Q.scanAll and mock.searches[#mock.searches] == 118, "a tab clicked is searched at once too")
check(not f.tabs.cancel:IsEnabled() and f.tabs.buy:IsEnabled(), "active tab marked")
check(#Q.entries == 1 and Q.entries[1].mine == 4500 and Q.entries[1].auctionID == 1, "active own auction listed, sold one skipped")

-- Our auctions arriving after the tab opened fill it (before, only another
-- addon's scan did).
do
	local owned, asked = mock.owned, mock.ownedQueried
	mock.owned = {}
	UI.SetMode("cancel")
	check(#Q.entries == 0 and mock.ownedQueried > asked, "tab asks the server for our auctions")
	mock.owned = owned
	mock.fire("OWNED_AUCTIONS_UPDATED")
	check(#Q.entries == 1 and Q.entries[1].auctionID == 1, "the list follows when they arrive")
end

-- A busy auction house (another addon scanning): the check waits and
-- goes on by itself instead of giving up.
do
	local timer = C_Timer.After
	local later = {}
	C_Timer.After = function(_, fn) later[#later + 1] = fn end
	mock.throttled = true
	local before = #mock.searches
	check(f.checkAll:Click() and Q.waiting and #mock.searches == before, "busy: waiting, nothing sent")
	check(Q.status:find("riprendo da solo", 1, true) ~= nil, "says it will resume")
	mock.throttled = false
	mock.fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
	check(not Q.waiting and #mock.searches == before + 1, "resumed when the client was ready")
	C_Timer.After = timer
	for _, fn in ipairs(later) do fn() end
	check(#mock.searches == before + 1, "the fallback timer does not search twice")
end
check(f.checkAll:Click(), "check all")
check(mock.searches[#mock.searches] == 118 and #mock.calls == 0, "checking only searches")
mock.commodityResults[118] = {
	{ itemID = 118, unitPrice = 4000, quantity = 3, numOwnerItems = 0 },
	{ itemID = 118, unitPrice = 4500, quantity = 5, numOwnerItems = 5 },
}
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 118)
check(#Q.entries == 1 and Q.entries[1].undercut and Q.entries[1].competitor == 4000, "undercut detected")
check(f.primary:GetText() == "Annulla asta" and f.primary:IsEnabled(), "cancel button")
f.primary:Click()
check(mock.lastCall()[1] == "CancelAuction" and mock.lastCall()[2] == 1, "auction cancelled with one click")
check(f.primary:GetText() == "Fine", "nothing left")

check(AzerothCapitalDB.ownPricePerUnit == true, "confirmed: this client reports owned stacks per unit")

-- A client that reports an owned stack's price for the whole stack:
-- learned from the search, so the undercut is still found.
do
	local saved = mock.owned[1].buyoutAmount
	mock.owned[1].buyoutAmount = 22500
	UI.SetMode("cancel")
	check(Q.entries[1].mine == 22500, "before learning: the per-unit reading")
	f.checkAll:Click()
	mock.commodityResults[118] = {
		{ itemID = 118, unitPrice = 4000, quantity = 3, numOwnerItems = 0 },
		{ itemID = 118, unitPrice = 4500, quantity = 5, numOwnerItems = 5 },
	}
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 118)
	check(Q.entries[1].mine == 4500 and Q.entries[1].undercut, "whole-stack price learned from the search, undercut found")
	check(AzerothCapitalDB.ownPricePerUnit == false and ns.OwnUnitPrice(22500, 5) == 4500, "remembered for the next reads")
	mock.owned[1].buyoutAmount = saved
	AzerothCapitalDB.ownPricePerUnit = nil
end

UI.SetMode("cancel")
f.checkAll:Click()
mock.commodityResults[118] = {
	{ itemID = 118, unitPrice = 4500, quantity = 5, numOwnerItems = 5 },
	{ itemID = 118, unitPrice = 4800, quantity = 10, numOwnerItems = 0 },
}
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 118)
check(#Q.entries == 0 and Q.status:find("più economiche") ~= nil, "still the cheapest: nothing to cancel")

-- Undercut, but cancelling would not pay: the deposit is kept.
do
	AzerothCapitalAppData.prices[118] = { 5000, 4500, 200 } -- market 50s, 20 sold a day
	UI.SetMode("cancel")
	f.checkAll:Click()
	mock.commodityResults[118] = {
		{ itemID = 118, unitPrice = 3000, quantity = 40, numOwnerItems = 0 },
		{ itemID = 118, unitPrice = 4500, quantity = 5, numOwnerItems = 5 },
	}
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 118)
	check(#Q.entries == 0 and Q.status:find("conviene lasciarle", 1, true) ~= nil, "a repost under the floor (37s) is not worth a cancel: " .. tostring(Q.status))
	UI.SetMode("cancel")
	f.checkAll:Click()
	mock.commodityResults[118] = {
		{ itemID = 118, unitPrice = 4400, quantity = 3, numOwnerItems = 0 },
		{ itemID = 118, unitPrice = 4500, quantity = 5, numOwnerItems = 5 },
	}
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 118)
	check(#Q.entries == 0, "three cheaper units when twenty sell a day: they go first anyway")
	UI.SetMode("cancel")
	f.checkAll:Click()
	mock.commodityResults[118] = {
		{ itemID = 118, unitPrice = 4400, quantity = 30, numOwnerItems = 0 },
		{ itemID = 118, unitPrice = 4500, quantity = 5, numOwnerItems = 5 },
	}
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 118)
	check(#Q.entries == 1 and Q.NextStep() == "cancel", "thirty cheaper units above the floor: cancel and repost")
	AzerothCapitalAppData.prices[118] = nil
end

-- --------------------------------------------------------------- buy tab
local before = #mock.calls
f.tabs.buy:Click()
check(Q.mode == "buy" and #Q.entries == 2, "shopping line (vendor item skipped) and bargain")
check(Q.budget == 30 * 110 + 1000, "session budget from the ceilings")
check(Q.scanAll and mock.searches[#mock.searches] == 2447 and #mock.calls == before, "the tab searches its lines by itself: searching is not a restricted call")
check(f.primary:GetText() == "Attendi…" and not f.primary:IsEnabled(), "the button waits while the lines are searched")
mock.commodityResults[2447] = {
	{ itemID = 2447, unitPrice = 100, quantity = 20, numOwnerItems = 0 },
	{ itemID = 2447, unitPrice = 105, quantity = 50, numOwnerItems = 0 },
	{ itemID = 2447, unitPrice = 150, quantity = 100, numOwnerItems = 0 },
}
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
check(mock.searches[#mock.searches] == 4368, "then the next line, by itself")
mock.itemResults[4368] = {
	{ auctionID = 77, buyoutAmount = 800, quantity = 1, containsOwnerItem = false },
	{ auctionID = 78, buyoutAmount = 2000, quantity = 1, containsOwnerItem = false },
}
mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 4368 })
check(not Q.scanAll and Q.Current().i == 2447 and Q.Current().available == 70, "units within the price ceiling, what can be bought first")
check(f.primary:GetText() == "Compra 30", "buy label")
f.primary:Click()
check(mock.lastCall()[1] == "StartCommoditiesPurchase" and mock.lastCall()[2] == 2447 and mock.lastCall()[3] == 30, "purchase started")
check(not f.primary:IsEnabled(), "button waits for the final price")

mock.fire("COMMODITY_PRICE_UPDATED", 120, 3600)
check(mock.lastCall()[1] == "CancelCommoditiesPurchase" and Q.pending == nil, "price above the ceiling: purchase dropped")
check(Q.Current().results == nil and f.primary:GetText() == "Cerca", "a new search is needed: " .. tostring(f.primary:GetText()))

f.primary:Click()
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
f.primary:Click()
mock.fire("COMMODITY_PRICE_UPDATED", 102, 3060)
check(f.primary:GetText() == "Conferma acquisto", "confirm label")
f.primary:Click()
check(mock.lastCall()[1] == "ConfirmCommoditiesPurchase" and mock.lastCall()[3] == 30, "confirmed with a second click")
mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
check(Q.spent == 3060 and Q.index == 2 and Q.mode == "buy", "spending recorded, next line")
check(Q.Current().i == 4368 and Q.NextStep() == "buy" and f.primary:GetText():find("800") ~= nil, "the next line, searched already: the listing under the ceiling offered")
f.primary:Click()
local call = mock.lastCall()
check(call[1] == "PlaceBid" and call[2] == 77 and call[3] == 800, "bought the listing under the ceiling")
mock.searches = {}
mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 77)
check(Q.spent == 3860, "list completed")
-- Buy done: the panel moves on to Sell by itself and searches it.
check(Q.mode == "post" and Q.scanAll and mock.searches[1] == 765 and (UI.note or ""):find("Compra: fatto", 1, true) ~= nil, "buying done: on to Sell, searched at once, saying how Buy ended")

-- Switching tabs or coming back never buys the same list twice.
f.tabs.buy:Click()
check(#Q.entries == 0 and Q.spent == 3860, "purchases remembered across tabs: nothing left to buy")
check(Q.mode == "buy" and f.primary:GetText() == "Avanti: Vendi" and f.primary:IsEnabled(), "a tab with nothing left: the big button goes on to the next with work")
local log = AzerothCapitalDB.purchases.log
check(#log == 2 and log[1].i == 2447 and log[1].n == 30 and log[1].s == 3060 and log[1].c == "Player-1403-0A1B2C3D" and log[2].i == 4368, "purchase log saved with time and character")

-- A new export that has not seen the purchases yet (the game was not
-- saved since): they stay subtracted, nothing is bought twice.
mock.now = mock.now + 120
AzerothCapitalAppData.generated = mock.now
AzerothCapitalAppData.basis = mock.now - 3600
UI.SetMode("buy")
check(#Q.entries == 0 and Q.spent == 3860, "export older than the purchases: still nothing to buy")

-- Once the app imported a save made after them, its list includes them.
AzerothCapitalAppData.generated = mock.now + 60
AzerothCapitalAppData.basis = mock.now
UI.SetMode("buy")
check(#Q.entries == 2 and Q.spent == 0, "new list from the app")
check(Q.entries[1].need == 30, "the app's quantity is not reduced again by the bags")
Q.budget = 50
check(f.primary:GetText() == "Cerca tutte", "nothing searched yet: the button searches the whole list")
Q.SearchCurrent()
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
before = #mock.calls
f.primary:Click()
check(#mock.calls == before and Q.status:find("Limite di spesa") ~= nil, "session spending limit enforced")

-- The final total must match what the search showed.
UI.SetMode("buy")
Q.SearchCurrent()
mock.commodityResults[2447] = {
	{ itemID = 2447, unitPrice = 10, quantity = 28, numOwnerItems = 0 },
	{ itemID = 2447, unitPrice = 105, quantity = 2, numOwnerItems = 0 },
}
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
f.primary:Click()
check(mock.lastCall()[1] == "StartCommoditiesPurchase", "purchase started")
check(not f.skip:IsEnabled() and not f.tabs.post:IsEnabled(), "skip and tabs locked while a purchase is in flight")
f.skip:Click()
check(Q.pending ~= nil, "a purchase in flight is never dropped")
-- The cheap units went to someone else: the average (100) is under the
-- ceiling, but the total is far above what the search showed.
mock.fire("COMMODITY_PRICE_UPDATED", 100, 3000)
check(mock.lastCall()[1] == "CancelCommoditiesPurchase" and Q.pending == nil, "total above the expected cost refused")
mock.fire("COMMODITY_PRICE_UPDATED", nil, nil)
check(Q.pending == nil, "no purchase without a final price")
check(f.skip:IsEnabled(), "unlocked again")

-- Listings bigger than what is still needed are left alone.
UI.SetMode("buy")
Q.Next()
check(Q.Current().kind == "deal", "on the bargain")
Q.SearchCurrent()
mock.itemResults[4368] = { { auctionID = 90, buyoutAmount = 700, quantity = 5, containsOwnerItem = false } }
mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 4368 })
check(Q.NextStep() == "next", "a stack of 5 is not bought for a need of 1")

-- Names from data files cannot carry the game's escape codes.
check(ns.Plain("|cffff0000[Blizzard]|r whispers\n|T:400|t") == "||cffff0000[Blizzard]||r whispers ||T:400||t", "escape codes neutralised")

-- -------------------------------------------------------------- sell tab
f.tabs.post:Click()
check(Q.mode == "post" and #Q.entries == 1 and Q.Current().need == 7, "post line limited to what the bags hold")
f.primary:Click()
mock.commodityResults[765] = { { itemID = 765, unitPrice = 55, quantity = 10, numOwnerItems = 0 } }
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 765)
check(Q.Current().price == 54, "one copper under the cheapest competitor")
check(Q.status:find("Deposito") ~= nil, "deposit shown")
f.primary:Click()
call = mock.lastCall()
check(call[1] == "PostCommodity" and call[3] == 3 and call[4] == 7 and call[5] == 54, "posted 7 at 54 for the long duration")
check(call[2].bag == 0 and call[2].slot == 3, "from the right bag slot")
mock.fire("AUCTION_HOUSE_POST_WARNING")
check(f.primary:GetText() == "Conferma pubblicazione", "the game asks to confirm")
f.primary:Click()
check(mock.lastCall()[1] == "ConfirmPostCommodity" and mock.lastCall()[4] == 7, "post confirmed with another click")
mock.fire("AUCTION_HOUSE_SHOW_ERROR")
check(Q.Current() and Q.Current().i == 765 and Q.Current().need == 7 and Q.status:find("non riuscita", 1, true) ~= nil, "a post the server refuses goes back in the queue")
mock.fire("AUCTION_HOUSE_AUCTION_CREATED")

UI.SetMode("post")
f.primary:Click()
mock.commodityResults[765] = { { itemID = 765, unitPrice = 30, quantity = 10, numOwnerItems = 0 } }
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 765)
check(Q.Current().price == nil and Q.NextStep() == "next", "never below the minimum")

UI.SetMode("post")
f.primary:Click()
mock.commodityResults[765] = { { itemID = 765, unitPrice = 500, quantity = 10, numOwnerItems = 0 } }
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 765)
check(Q.Current().price == 90, "never above the maximum")

UI.SetMode("post")
f.primary:Click()
mock.commodityResults[765] = {}
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 765)
check(Q.Current().price == 60, "market value without competition")
f.duration:Click()
check(Q.duration == 1 and f.duration:GetText() == "Durata 2 h", "duration cycles")

-- ---------------------------------------------------------- house check
AzerothCapitalAppData.market = "eu/normal/horde"
UI.SetMode("buy")
check(#Q.entries == 0 and Q.status:find("Orda") ~= nil, "prices of another house refused")
AzerothCapitalAppData.market = "eu/pvp/alliance"
UI.SetMode("buy")
check(#Q.entries == 0 and Q.status:find("questo personaggio è su eu/normal", 1, true) ~= nil, "prices of another ruleset refused, saying which: " .. tostring(Q.status))
AzerothCapitalAppData.market = "eu/normal/neutral"
AzerothCapitalAppData.generated = AzerothCapitalAppData.generated + 60
mock.position = { map = 1434, x = 0.5, y = 0.5, name = "Stranglethorn Vale" }
UI.SetMode("buy")
check(#Q.entries == 2, "Blackwater prices accepted in a goblin town")

-- ------------------------------- another house: what to buy there and carry
do
	local market, generated, position = AzerothCapitalAppData.market, AzerothCapitalAppData.generated, mock.position
	AzerothCapitalAppData.market = "eu/normal/alliance"
	AzerothCapitalAppData.generated = generated + 60
	UI.SetMode("buy")
	check(#Q.entries == 0 and Q.status:find("Blackwater", 1, true) ~= nil, "at Blackwater with the Alliance's lists and nothing to carry: refused as before")
	AzerothCapitalAppData.carry = {
		{ i = 8831, n = 4, max = 450, sell = 900, at = "neutral", to = "alliance", p = 1500, d = 1.5, name = "Purple Lotus" },
		{ i = 8836, n = 2, max = 300, sell = 600, at = "alliance", to = "neutral", p = 400, d = 2, name = "Arthas' Tears" },
		{ i = 8838, n = 0, max = 300, sell = 600, at = "neutral", to = "alliance", p = 400, d = 2, name = "Nothing to buy" },
	}
	UI.SetMode("buy")
	local e = Q.entries[1]
	check(#Q.entries == 1 and e.kind == "carry" and e.i == 8831 and e.need == 4 and e.max == 450 and e.to == "alliance" and e.profit == 1500,
		"at Blackwater: what to buy there for home, and none of the home lists")
	check(Q.status:find("1 oggetti da comprare qui e rivendere alla casa Alleanza", 1, true) ~= nil and Q.status:find(ns.Money(1500), 1, true) ~= nil,
		"the status says where it goes and what it should bring: " .. tostring(Q.status))
	check(#Q.CarryLines("neutral") == 1 and #Q.CarryLines("alliance") == 1 and #Q.CarryLines("horde") == 0, "lines by the house to buy at")
	-- Searched: the units within the ceiling count, and no bargain check
	-- of the house it is bought at (it is cheap here on purpose).
	local before = #mock.searches
	check(f.checkAll:Click() and mock.searches[#mock.searches] == 8831 and #mock.searches == before + 1, "the line is searched like any other")
	mock.commodityResults[8831] = {
		{ itemID = 8831, unitPrice = 400, quantity = 3, numOwnerItems = 0 },
		{ itemID = 8831, unitPrice = 440, quantity = 30, numOwnerItems = 0 },
		{ itemID = 8831, unitPrice = 470, quantity = 9, numOwnerItems = 0 },
	}
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 8831)
	e = Q.entries[1]
	check(e.kind == "carry" and e.available == 33 and e.loss == nil, "33 units within the ceiling, though the whole house sells at that price: " .. tostring(e.available) .. " " .. tostring(e.loss))
	check(Q.status:find("Margini", 1, true) == nil and Q.status:find("craft", 1, true) == nil, "no margins of the plan's crafts away from the plan's house: " .. tostring(Q.status))
	-- At home: the home lists, and what to buy at home for Blackwater.
	mock.position = { map = 1429, x = 0.4125, y = 0.655, name = "Elwynn Forest" }
	AzerothCapitalAppData.generated = generated + 120
	UI.SetMode("buy")
	local kinds = {}
	for _, x in ipairs(Q.entries) do kinds[x.kind] = (kinds[x.kind] or 0) + 1 end
	check(kinds.carry == 1 and (kinds.shop or 0) >= 1 and (kinds.deal or 0) >= 1, "at home: the plan's lines, the bargains and the goods for Blackwater")
	for _, x in ipairs(Q.entries) do
		if x.kind == "carry" then check(x.i == 8836 and x.to == "neutral", "the one bought at home") end
	end
	-- Another economy: nothing is carried between rulesets.
	AzerothCapitalAppData.market = "eu/pvp/alliance"
	UI.SetMode("buy")
	check(#Q.entries == 0, "lists of another ruleset stay refused, carry lines included")
	AzerothCapitalAppData.carry = nil
	AzerothCapitalAppData.market, AzerothCapitalAppData.generated, mock.position = market, generated + 180, position
	UI.SetMode("buy")
end

-- ---------------------------------------------------------------- toggles
ns.Command("ah")
check(AzerothCapitalDB.settings.auctionPanel == false and not f:IsShown(), "panel turned off")
ns.Command("ah")
check(AzerothCapitalDB.settings.auctionPanel == true and f:IsShown(), "panel turned on")
mock.fire("AUCTION_HOUSE_CLOSED")
check(not f:IsShown() and Q.pending == nil, "hidden with the auction house")
ns.Command("sound")
check(AzerothCapitalDB.settings.alertSound == false, "sound toggled")

-- Language: the app's export wins over the client's locale, /ac lang over both.
check(ns.T("it", "en") == "it", "Italian client")
AzerothCapitalAppData.lang = "en"
ns.SetLanguage(nil)
check(ns.T("it", "en") == "en", "the app's language wins over the client's")
ns.Command("lang it")
check(AzerothCapitalDB.settings.lang == "it" and ns.T("it", "en") == "it", "/ac lang it")
ns.Command("lang auto")
check(AzerothCapitalDB.settings.lang == nil and ns.T("it", "en") == "en", "/ac lang auto follows the app again")
AzerothCapitalAppData.lang = nil
ns.SetLanguage(nil)
check(ns.T("it", "en") == "it", "back to the client's locale")

-- ------------------------------------------------------------ craft queue
local counts = { [2447] = 3, [765] = 10, [3371] = 65, [2449] = 1 }
local originalCount = C_Item.GetItemCount
C_Item.GetItemCount = function(id) return counts[id] or 0 end
AzerothCapitalAppData.crafts = {
	{ spell = 2330, n = 5, profit = 300, name = "Minor Healing Potion" },
	{ spell = 3170, n = 2, profit = 900, name = "Elixir of Lion's Strength" },
	{ spell = 777, n = 1, profit = 50, name = "Recipe the addon never saw" },
}
AzerothCapitalAppData.basis = mock.now - 60 -- the app counted the stock a minute ago
mock.fire("TRADE_SKILL_SHOW")
local cp = AzerothCapitalCraftPanel
check(cp ~= nil and cp:IsShown(), "craft panel beside the profession window")
local CQ = ns.CraftQueue
local entries = CQ.Entries()
check(#entries == 2 and entries[1].spell == 3170, "planned crafts of this profession, most profitable first, unknown schematics skipped")
check(entries[1].craftable == 0 and entries[2].craftable == 3, "craftable counts from the bags")
check(CQ.selected == 2 and cp.craft:GetText() == "Crea 3", "the first craft the bags allow is selected, not the blocked one")
cp.rows[1]:Click()
check(CQ.selected == 1 and not cp.craft:IsEnabled() and cp.craft:GetText() == "Mancano reagenti", "a row picked stays picked: nothing to craft without reagents")
cp.rows[2]:Click()
check(CQ.selected == 2 and cp.craft:GetText() == "Crea 3" and cp.craft:IsEnabled(), "row selected, button ready")
cp.craft:Click()
local last = mock.crafted[#mock.crafted]
check(last and last[1] == 2330 and last[2] == 3 and last[3] == true, "one batch started by the click")
check(not cp.craft:IsEnabled(), "waits while crafting")
for _ = 1, 3 do mock.fire("TRADE_SKILL_ITEM_CRAFTED_RESULT") end
check(CQ.Done(2330) == 3 and CQ.pending == nil, "crafted units counted")
do
	local saved = AzerothCapitalDB.crafted
	check(#saved == 1 and saved[1].s == 2330 and saved[1].n == 3 and saved[1].c == mock.player.guid, "the batch is in the saved variables: a /reload keeps it")
	AzerothCapitalAppData.basis = mock.now + 60
	check(CQ.Done(2330) == 0, "a new export from the app (it counted the products) starts again")
	AzerothCapitalAppData.basis = mock.now - 60
end
check(CQ.Entries()[2].n == 2, "two crafts left in the plan")
for _, c in ipairs(mock.crafted) do check(c[3], "crafting only from a click") end
mock.fire("TRADE_SKILL_CLOSE")
check(not cp:IsShown(), "hidden with the profession window")
ns.Command("craft")
check(AzerothCapitalDB.settings.craftPanel == false, "craft queue toggled off")
mock.fire("TRADE_SKILL_SHOW")
check(not cp:IsShown(), "stays hidden when turned off")
ns.Command("craft")
C_Item.GetItemCount = originalCount

-- ------------------------------------------------- lists per character
do
	local guid = mock.player.guid
	AzerothCapitalAppData.chars = {
		[guid] = { shopping = { { i = 2447, n = 4, cost = 400, max = 110, vendor = false, name = "Peacebloom" } }, posts = {}, crafts = {} },
		["Player-1-OTHER"] = { shopping = { { i = 765, n = 9, cost = 90, max = 11, vendor = false, name = "Silverleaf" } }, posts = {}, crafts = {} },
	}
	AzerothCapitalAppData.generated = AzerothCapitalAppData.generated + 5
	mock.position = { map = 1434, x = 0.5, y = 0.5, name = "Stranglethorn Vale" }
	UI.SetMode("buy")
	local shops = {}
	for _, e in ipairs(Q.entries) do if e.kind == "shop" then shops[#shops + 1] = e end end
	check(#shops == 1 and shops[1].i == 2447 and shops[1].need == 4, "the lists of the character played")
	AzerothCapitalAppData.chars[guid] = nil
	UI.SetMode("buy")
	shops = {}
	for _, e in ipairs(Q.entries) do if e.kind == "shop" then shops[#shops + 1] = e end end
	check(#shops == 0, "no lists for this character: none, not someone else's")
	AzerothCapitalAppData.chars = nil
end

-- ------------------------------------------------------------- errands
local E = ns.Errands
mock.now = mock.now + 30

-- Merchant: never by itself (every purchase is the player's click); the
-- panel's button buys the plan's merchant reagents, one click each.
local spentBefore = Q.Ledger().spent
check(AzerothCapitalDB.settings.autoMerchant == nil and not E.AutoOn("merchant") and E.AutoOn("mail") and E.AutoOn("bank"), "mail and bank by themselves by default, the merchant not")
mock.fire("MERCHANT_SHOW")
local mp = AzerothCapitalMerchantPanel
check(mp ~= nil and mp:IsShown(), "merchant panel for the plan's reagents")
check(#mock.bought == 0, "nothing bought on open with the option off")
local vl = E.VendorList()
check(#vl == 1 and vl[1].i == 3371 and vl[1].need == 20, "Empty Vial ×20 to buy here")
check(mp.button:GetText():find("Compra 20", 1, true) ~= nil, "buy label: " .. tostring(mp.button:GetText()))
mp.button:Click()
check(mock.bought[1] and mock.bought[1][1] == 3371 and mock.bought[1][2] == 20, "20 vials bought with one click")
check(#E.VendorList() == 0 and not mp.button:IsEnabled(), "nothing left to buy here")
local logged = AzerothCapitalDB.purchases.log[#AzerothCapitalDB.purchases.log]
check(logged.v == true and logged.i == 3371 and logged.n == 20 and logged.s == 400, "merchant purchase logged as such")
check(Q.Ledger().spent == spentBefore, "not counted against the auction budget")
mock.fire("MERCHANT_CLOSED")
check(not mp:IsShown(), "hidden with the merchant")
-- A setting an older version saved to buy on open is ignored: nothing is
-- bought without a click, and the option is gone.
do
	local line = AzerothCapitalAppData.shopping[2]
	line.n = 40
	AzerothCapitalDB.settings.autoMerchant = true
	check(not E.AutoOn("merchant"), "the merchant never buys by itself")
	local before = #mock.bought
	mock.fire("MERCHANT_SHOW")
	check(#mock.bought == before and #E.VendorList() == 1, "nothing bought on open, even with the old setting")
	mock.fire("MERCHANT_CLOSED")
	AzerothCapitalDB.settings.autoMerchant = nil
	line.n = 20
end

-- Mail: the auction house's mail is collected as the mailbox opens; a
-- player's letter is left, and counted.
mock.mail[#mock.mail + 1] = { money = 1000, daysLeft = 10, items = {}, player = true }
local money = mock.player.money
mock.fire("MAIL_SHOW")
local mailp = AzerothCapitalMailPanel
check(E.MailCount() == 0 and #mock.mail == 1 and mock.mail[1].player, "collected by itself: all but the player's letter")
check(mailp ~= nil and not mailp:IsShown(), "nothing left: the mail panel does not stay")
check(E.PlayerLetters() == 1 and E.mailResult and E.mailResult.taken >= 3 and E.mailResult.players == 1, "what it took, and the player's letter counted")
local vc = AzerothCapitalDB.characters[mock.player.guid]
check(vc.invoices and #vc.invoices >= 2, "invoices read before the letters went")
check(AzerothCapitalDB.auto.mail and AzerothCapitalDB.auto.mail.first.ok, "recorded as working on this client")
mock.fire("MAIL_CLOSED")
check(not E.mailRunning and not E.atMail, "stopped with the mailbox")
-- Bags full: what is left stays, and the panel says so with its button.
mock.mail[#mock.mail + 1] = { money = 0, daysLeft = 10, items = { { itemID = 2447, count = 5 } } }
mock.freeSlots = 0
mock.fire("MAIL_SHOW")
check(E.MailCount() == 1 and mailp:IsShown() and tostring(mailp.status:GetText()):find("Borse piene", 1, true) ~= nil and mailp.button:IsEnabled(), "bags full: the panel shows what is left, and why")
check(AzerothCapitalDB.auto.mail.last.ok and not AzerothCapitalDB.auto.mail.off, "full bags are no fault of the client's")
mock.freeSlots = nil
mailp.button:Click()
check(E.MailCount() == 0, "room made: one click collects the rest")
mock.fire("MAIL_CLOSED")
-- Turned off: the panel waits for the click.
mock.mail[#mock.mail + 1] = { money = 700, daysLeft = 10, items = {} }
ns.Options.Toggle("autoMail")
check(AzerothCapitalDB.settings.autoMail == false, "the option turns it off")
mock.fire("MAIL_SHOW")
check(E.MailCount() == 1 and mailp:IsShown() and mailp.button:GetText() == "Ritira tutto", "off: the panel and its button")
mailp.button:Click()
check(E.MailCount() == 0, "collected on the click")
mock.fire("MAIL_CLOSED")
ns.Options.Toggle("autoMail")
check(AzerothCapitalDB.settings.autoMail == nil, "on again")
mock.player.money = money

-- Bank: what the plan still needs, counted from the crafts left (2 of the
-- potion's 5, 2 of the elixir's), and what is to be sold now.
do
	local count = C_Item.GetItemCount
	-- The game's counts follow the bags (0-5) and, asked, the bank (6-8).
	C_Item.GetItemCount = function(id, bank)
		local n = 0
		for bag, list in pairs(mock.containers) do
			if bag >= 0 and (bag <= 5 or bank) then
				for _, e in pairs(list) do if e.itemID == id then n = n + e.stackCount end end
			end
		end
		return n
	end
	local use = C_Container.UseContainerItem
	C_Container.UseContainerItem = function(bag, slot)
		local e = mock.containers[bag] and mock.containers[bag][slot]
		use(bag, slot)
		if e then table.insert(mock.containers[4] or {}, e) mock.containers[4] = mock.containers[4] or { e } end
	end
	mock.containers[8] = { { itemID = 2449, stackCount = 10 }, { itemID = 765, stackCount = 3 } }
	local need = {}
	for _, e in ipairs(E.BankNeeds()) do need[e.i] = e end
	check(need[2449] and need[2449].n == 4, "the elixir's herb: two crafts left, two each (not the plan's whole quantity): " .. tostring(need[2449] and need[2449].n))
	check(need[765] and need[765].sell and need[765].n == 7 + 2 - 7, "the Silverleaf to post, beyond what the bags hold, and the potion's: " .. tostring(need[765] and need[765].n))
	local inBank = {}
	for _, e in ipairs(E.InBank()) do inBank[e.i] = e.n end
	check(inBank[2449] == 4 and inBank[765] == 2, "of which the bank holds them")
	local bankTask
	for _, t in ipairs(ns.Session.Tasks()) do if t.key == "bank" then bankTask = t end end
	check(bankTask and bankTask.title == "Prendi 6 oggetti dalla banca" and bankTask.place == "bank", "the guide sends to the bank for them: " .. tostring(bankTask and bankTask.title))
	mock.used = {}
	mock.fire("BANKFRAME_OPENED")
	local bp = AzerothCapitalBankPanel
	check(mock.used[1] and mock.used[1][1] == 8 and #mock.used == 2, "taken by itself as the bank opened: " .. #mock.used)
	check(bp ~= nil and not bp:IsShown() and not E.bankRunning, "nothing left: the bank panel does not stay")
	check(AzerothCapitalDB.auto.bank and AzerothCapitalDB.auto.bank.first.ok and E.bankResult.moved == 13, "recorded as working, with what it moved: " .. tostring(E.bankResult and E.bankResult.moved))
	mock.fire("BANKFRAME_CLOSED")
	-- A move that does nothing: the automatic run stops, the button stays.
	mock.containers[4] = nil
	C_Container.UseContainerItem = function() end
	mock.containers[8] = { { itemID = 2449, stackCount = 10 } }
	mock.fire("BANKFRAME_OPENED")
	check(AzerothCapitalDB.auto.bank.last.ok == false and AzerothCapitalDB.auto.bank.off, "a move that did nothing turns the automatic run off")
	check(bp:IsShown() and bp.button:IsEnabled() and bp.button:GetText() == "Prendi dalla banca", "and the panel offers the button")
	mock.fire("BANKFRAME_CLOSED")
	mock.fire("BANKFRAME_OPENED")
	check(bp:IsShown() and #mock.used == 2, "next visit: the button, not the automatic run")
	mock.fire("BANKFRAME_CLOSED")
	check(not bp:IsShown(), "hidden with the bank")
	-- The bags show a move late (the game updates them a moment after):
	-- looked at again, the run goes on, and nothing is turned off.
	local bankRecord = AzerothCapitalDB.auto.bank
	AzerothCapitalDB.auto.bank = { first = bankRecord.first }
	mock.containers[8] = { { itemID = 2449, stackCount = 10 } }
	local reads, usedAt = 0, nil
	local info = C_Container.GetContainerItemInfo
	C_Container.UseContainerItem = function(bag, slot) usedAt = { bag, slot } reads = 0 end
	C_Container.GetContainerItemInfo = function(bag, slot)
		if usedAt and bag == usedAt[1] and slot == usedAt[2] then
			reads = reads + 1
			if reads >= 3 then
				local e = table.remove(mock.containers[bag], slot)
				mock.containers[4] = mock.containers[4] or {}
				table.insert(mock.containers[4], e)
				usedAt = nil
			end
		end
		return info(bag, slot)
	end
	mock.fire("BANKFRAME_OPENED")
	C_Container.GetContainerItemInfo = info
	check(not (AzerothCapitalDB.auto.bank and AzerothCapitalDB.auto.bank.off), "a late update is no failure: the errand stays on")
	check(#mock.containers[8] == 0, "and the stack moved")
	mock.fire("BANKFRAME_CLOSED")
	AzerothCapitalDB.auto.bank = bankRecord
	-- Never an item that does something when used (only the game's own
	-- interface may cast one: a Hearthstone), never with the bank closed.
	local used = {}
	C_Container.UseContainerItem = function(bag, slot) used[#used + 1] = { bag, slot } end
	mock.itemSpells = { [2449] = 8690 }
	check(E.Usable(2449) and not E.Usable(765), "an item that casts something when used is told apart")
	mock.fire("BANKFRAME_OPENED")
	E.StartBank(false)
	check(#used == 0 and not E.bankRunning, "the bank holds only an item that casts when used: nothing is used: " .. #used)
	mock.fire("BANKFRAME_CLOSED")
	mock.itemSpells = nil
	E.StartBank(false)
	check(#used == 0, "the bank closed: nothing is used, even when asked: " .. #used)
	E.bankRunning = false
	-- The self-test says what happened the first time and since.
	ns.Selftest(true)
	local notes = table.concat(AzerothCapitalDB.selftest.notes, "\n")
	check(notes:find("mail on open: worked the first time", 1, true) ~= nil and notes:find("bank on open: worked the first time", 1, true) ~= nil
		and notes:find("now by its button only", 1, true) ~= nil, "the self-test says whether each worked on this client: " .. notes)
	ns.Options.Toggle("autoBank")
	ns.Options.Toggle("autoBank")
	check(AzerothCapitalDB.settings.autoBank == nil and not AzerothCapitalDB.auto.bank.off, "turning the option off and on tries again")
	mock.containers[8], mock.containers[4] = nil, nil
	C_Container.UseContainerItem, C_Item.GetItemCount = use, count
end

-- ------------------------------------------- purchases from another window
-- Auctionator's buy windows call the same game functions: each purchase
-- goes into the ledger, once.
do
	local click = function(f)
		local b = mock.widget()
		b.OnClick = f
		b:Click()
	end
	mock.fire("AUCTION_HOUSE_SHOW")
	local before = #AzerothCapitalDB.purchases.log
	-- A commodity: start, price, confirm, success.
	click(function() C_AuctionHouse.StartCommoditiesPurchase(2449, 12) end)
	mock.fire("COMMODITY_PRICE_UPDATED", 50, 600)
	click(function() C_AuctionHouse.ConfirmCommoditiesPurchase(2449, 12) end)
	mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
	local log = AzerothCapitalDB.purchases.log
	local e = log[#log]
	check(#log == before + 1 and e.i == 2449 and e.n == 12 and e.s == 600 and not e.v, "commodity bought in another window logged")
	-- Started but never confirmed: nothing bought.
	click(function() C_AuctionHouse.StartCommoditiesPurchase(2449, 5) end)
	mock.fire("COMMODITY_PRICE_UPDATED", 50, 250)
	mock.fire("COMMODITY_PURCHASE_FAILED")
	check(#log == before + 1, "a failed purchase is not logged")
	-- An item: the auction comes from a search result, bought at its buyout.
	local key = C_AuctionHouse.MakeItemKey(4368)
	mock.itemResults[4368] = { { auctionID = 9001, quantity = 1, buyoutAmount = 900, itemKey = key } }
	mock.fire("ITEM_SEARCH_RESULTS_UPDATED", key)
	click(function() C_AuctionHouse.PlaceBid(9001, 900) end)
	mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 9001)
	e = log[#log]
	check(#log == before + 2 and e.i == 4368 and e.n == 1 and e.s == 900, "item bought in another window logged")
	-- A bid under the buyout is not a purchase.
	mock.itemResults[4368] = { { auctionID = 9002, quantity = 1, buyoutAmount = 900, itemKey = key } }
	mock.fire("ITEM_SEARCH_RESULTS_UPDATED", key)
	click(function() C_AuctionHouse.PlaceBid(9002, 300) end)
	mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 9002)
	check(#log == before + 2, "a bid is not logged as a purchase")
	mock.fire("AUCTION_HOUSE_CLOSED")
end

-- ------------------------------------------------------------ Auctionator
do
	-- Auctionator.API.v1 as release 358 has it (ShoppingLists.lua).
	local lists, callers = {}, {}
	Auctionator = { API = { v1 = {
		ConvertToSearchString = function(_, t)
			local q = t.isExact and ('"' .. t.searchString .. '"') or t.searchString
			return table.concat({ q, "", "", "", "", "", "", "", "",
				t.maxPrice and tostring(t.maxPrice / 10000) or "", "", "#", "", t.quantity and tostring(t.quantity) or "" }, ";")
		end,
		CreateShoppingList = function(caller, name, terms)
			callers[#callers + 1] = caller
			lists[name] = terms
		end,
	} } }
	mock.addons.Auctionator = true
	AzerothCapitalDB.settings.auctionPanel = nil
	check(ns.Auctionator.Present() and UI.Enabled() and not UI.BuyWithAuctionator(), "with Auctionator the panel is on all the same")
	mock.fire("AUCTION_HOUSE_SHOW")
	check(UI.frame and UI.frame:IsShown(), "shown beside Auctionator at the auction house")
	check(next(lists) == nil, "no list while the auction house is open (Auctionator would search it)")
	-- Buying with Auctionator's list, when the player chose it: the plan's
	-- lines leave the panel, which keeps selling and undercuts.
	local shopLines = 0
	for _, e in ipairs(Q.BuyList()) do if e.kind == "shop" then shopLines = shopLines + 1 end end
	ns.Options.Toggle("auctionatorBuy")
	local after = 0
	for _, e in ipairs(Q.BuyList()) do if e.kind == "shop" then after = after + 1 end end
	check(UI.BuyWithAuctionator() and shopLines > 0 and after == 0, "Auctionator's list chosen: the plan is not on the Buy tab")
	local buy
	for _, t in ipairs(ns.Session.Tasks()) do if t.key == "buy" then buy = t end end
	check(buy and buy.title:find("lista di Auctionator", 1, true) ~= nil, "and the guide says where to buy it: " .. tostring(buy and buy.title))
	ns.Options.Toggle("auctionatorBuy")
	check(not UI.BuyWithAuctionator(), "the panel's Buy tab again")
	mock.fire("AUCTION_HOUSE_CLOSED")
	mock.now = mock.now + 60
	AzerothCapitalAppData.chars = nil
	AzerothCapitalAppData.market = "eu/normal/alliance"
	AzerothCapitalAppData.generated, AzerothCapitalAppData.basis = mock.now, mock.now
	AzerothCapitalAppData.shopping = {
		{ i = 2447, n = 30, cost = 3000, max = 110, vendor = false, name = "Peacebloom" },
		{ i = 3371, n = 20, cost = 400, max = 21, vendor = true, name = "Empty Vial" },
		{ i = 765, n = 4, cost = 40, max = 12, vendor = false, name = "Silverleaf" },
	}
	AzerothCapitalAppData.deals = { { i = 4368, n = 1, max = 1000, sell = 1800, name = "Flying Tiger Goggles" } }
	mock.now = mock.now + 1
	Q.Record(765, 4, 48)
	mock.fire("AUCTION_HOUSE_CLOSED")
	local shop, deals = lists["Azeroth Capital · Spesa"], lists["Azeroth Capital · Occasioni"]
	check(shop and #shop == 1 and shop[1] == '"Peacebloom";;;;;;;;;0.011;;#;;30', "shopping list with ceiling and quantity: " .. tostring(shop and shop[1]))
	check(deals and #deals == 1 and deals[1] == '"Flying Tiger Goggles";;;;;;;;;0.1;;#;;1', "bargains list: " .. tostring(deals and deals[1]))
	check(callers[1] == "AzerothCapital", "calls Auctionator as AzerothCapital")
	local r = AzerothCapitalDB.auctionator
	check(r and r.shop == 1 and r.deals == 1 and r.err == nil, "push recorded for the self-test")
	-- Everything bought: the lists are emptied, not left stale.
	Q.Record(2447, 30, 3000)
	Q.Record(4368, 1, 900)
	ns.Auctionator.Push()
	check(#lists["Azeroth Capital · Spesa"] == 0 and #lists["Azeroth Capital · Occasioni"] == 0, "bought lines leave the lists")
	-- Prices of another ruleset: no lists rather than wrong ones.
	AzerothCapitalAppData.shopping[1].n = 99
	AzerothCapitalAppData.market = "eu/pvp/alliance"
	ns.Auctionator.Push()
	check(#lists["Azeroth Capital · Spesa"] == 0, "no lists from another ruleset's prices")
	AzerothCapitalAppData.market = "eu/normal/alliance"
	-- An Auctionator that fails: recorded, the game goes on.
	Auctionator.API.v1.CreateShoppingList = function() error("boom") end
	local ok = ns.Auctionator.Push()
	check(not ok and AzerothCapitalDB.auctionator.err:find("boom", 1, true) ~= nil, "a failing Auctionator is recorded, not raised")
	ns.Command("ah")
	check(AzerothCapitalDB.settings.auctionPanel == false and not UI.Enabled(), "/ac ah (or the options) turns the panel off")
	ns.Command("ah")
	check(AzerothCapitalDB.settings.auctionPanel == true and UI.Enabled(), "and on again")
	Auctionator, mock.addons.Auctionator = nil, nil
end

-- --------------------------------------------------- the Next step guide
do
	local S = ns.Session
	local saved, count = AzerothCapitalAppData, C_Item.GetItemCount
	local planner = ns.Planner.For
	ns.Planner.For = function() return nil end -- the path to 300 has its own tests
	local bags = { [765] = 7, [2447] = 4 }
	C_Item.GetItemCount = function(id) return bags[id] or 0 end
	ns.db.schematics[2330] = { name = "Minor Healing Potion", prof = "Alchemy", out = 118, r = { { 2447, 1 }, { 765, 1 } } }
	AzerothCapitalDB.crafted, AzerothCapitalDB.produced = {}, {}
	for _, e in ipairs({ "TRADE_SKILL_CLOSE", "MAIL_CLOSED", "MERCHANT_CLOSED", "BANKFRAME_CLOSED", "AUCTION_HOUSE_CLOSED" }) do mock.fire(e) end
	local position = mock.position
	mock.position = nil -- in a faction city
	Q.checkedAt = nil
	AzerothCapitalAppData = {
		version = 2, generated = mock.now - 60, basis = mock.now + 1, market = "eu/normal/alliance", prices = {},
		shopping = {
			{ i = 2447, n = 30, cost = 3000, max = 110, vendor = false, name = "Peacebloom" },
			{ i = 3371, n = 20, cost = 400, max = 21, vendor = true, name = "Empty Vial" },
		},
		crafts = { { spell = 2330, n = 5, profit = 300, name = "Minor Healing Potion" } },
		posts = { { i = 765, n = 7, min = 40, normal = 60, max = 90, name = "Silverleaf" } },
		deals = {}, routes = {}, notices = { { kind = "undercut", i = 118, text = "Minor Healing Potion: superata da 40s" } },
	}
	HasNewMail = function() return true end
	local function keys()
		local out = {}
		for _, t in ipairs(S.Tasks()) do out[#out + 1] = t.key end
		return table.concat(out, " ")
	end
	check(keys() == "buy merchant mailgo craft sell undercut", "the guide's order: buy, merchant, mail, craft, sell, undercuts: " .. keys())

	-- Away from everything: the first step in plain words, three lines of
	-- what comes after, and the way there.
	AzerothCapitalDB.places = { ["npc:9001"] = { k = "auction", n = "Auctioneer Test", map = 1429, x = 50, y = 60, at = mock.now } }
	local card = S.Card()
	check(card.title == "Compra 1 materiale alla casa d'aste" and #card.after == 3 and card.after[1] == "Compra 1 reagente da un mercante", "the step, then what comes after: " .. tostring(card.title))
	check(card.button.kind == "go" and card.button.label == "Portami lì", "elsewhere, the button takes you there")
	S.Show()
	local f = AzerothCapitalNextStep
	check(f:IsShown() and f.step:GetText() == card.title and f.button:IsShown() and f.button:GetText() == "Portami lì", "the card shows the step and its button")
	check(f.lines[1]:GetText():find("Compra 1 reagente da un mercante", 1, true) ~= nil and not f.lines[4]:IsShown(), "at most three lines after it")
	mock.userWaypoint = nil
	f.button:Click()
	check(mock.userWaypoint and mock.userWaypoint.map == 1429 and math.abs(mock.userWaypoint.x - 0.5) < 1e-9, "the button pins the auction house on the map")

	local function press()
		mock.hardware, mock.clickCalls = true, 0
		local r = ns.NextAction()
		mock.hardware = false
		return r
	end
	-- The key does what the button does; with the card closed, it shows it.
	f:Hide()
	AzerothCapitalDB.settings.hud = false
	check(press() == "shown" and f:IsShown() and AzerothCapitalDB.settings.hud == nil, "closed: the key brings the card back, remembered")
	mock.userWaypoint = nil
	check(press() == "go" and mock.userWaypoint ~= nil, "then does the same as its button")

	-- At the auction house: the panel's next action, across Buy, Sell and
	-- Undercut, one press each.
	mock.searches, mock.calls = {}, {}
	mock.commodityResults[2447] = { { itemID = 2447, unitPrice = 100, quantity = 50, numOwnerItems = 0 } }
	mock.commodityResults[118] = { { itemID = 118, unitPrice = 300, quantity = 50, numOwnerItems = 0 } }
	mock.commodityResults[765] = { { itemID = 765, unitPrice = 55, quantity = 10, numOwnerItems = 0 } }
	mock.fire("AUCTION_HOUSE_SHOW")
	card = S.Card()
	check(Q.mode == "buy" and card.title == "Cerco i prezzi alla casa d'aste…" and card.button.label == "Attendi…" and card.button.enabled == false, "at the auction house: the panel searches, the card says so")
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 118)
	card = S.Card()
	check(card.title == "Compra 1 materiale alla casa d'aste" and card.button.label == "Compra 30" and card.button.kind == "action", "then the purchase itself: " .. tostring(card.button.label))
	check(press() == "auction" and mock.lastCall()[1] == "StartCommoditiesPurchase" and mock.lastCall()[3] == 30, "one press buys the whole line")
	mock.fire("COMMODITY_PRICE_UPDATED", 100, 3000)
	check(S.Card().button.label == "Conferma acquisto", "the card shows the confirmation")
	press()
	check(mock.lastCall()[1] == "ConfirmCommoditiesPurchase", "the next press confirms")
	mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
	-- Buy done: Sell, searched by itself.
	check(Q.mode == "post" and mock.searches[#mock.searches] == 765, "bought: on to Sell by itself, searched")
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 765)
	card = S.Card()
	check(card.title == "Metti all'asta 1 oggetto" and card.button.label == "Metti all'asta a " .. ns.Money(54), "the card: post, and at what price: " .. tostring(card.button.label))
	check(press() == "auction" and mock.lastCall()[1] == "PostCommodity" and mock.lastCall()[4] == 7, "one press posts")
	-- The post created: Undercut, checked by itself.
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED")
	check(Q.mode == "cancel" and mock.searches[#mock.searches] == 118, "posted: on to Undercut, checked by itself")
	mock.commodityResults[118] = {
		{ itemID = 118, unitPrice = 4000, quantity = 30, numOwnerItems = 0 },
		{ itemID = 118, unitPrice = 4500, quantity = 5, numOwnerItems = 5 },
	}
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 118)
	card = S.Card()
	check(card.title == "Annulla 1 asta con qualcuno sotto di te" and card.button.label == "Annulla asta", "the card: cancel the undercut one: " .. tostring(card.title))
	check(press() == "auction" and mock.lastCall()[1] == "CancelAuction", "one press cancels")
	check(not ns.AuctionUI.nothing and Q.NextStep() == "done", "everything done here")
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(S.at == nil, "left the auction house")
	check(not keys():find("undercut", 1, true), "the undercuts checked this session leave the guide")

	-- At the profession window: the plan's batch; away from it, a secure
	-- button opens the profession (only a secure button may).
	HasNewMail = function() return false end
	AzerothCapitalAppData.shopping = {}
	mock.now = mock.now + 10
	card = S.Card()
	check(card.title == "Crea 4 Minor Healing Potion" and card.button.kind == "open" and card.button.label == "Apri Alchimia" and card.button.prof == "Alchimia", "a craft elsewhere: open the profession: " .. tostring(card.button.label))
	S.Refresh()
	local open = AzerothCapitalGuideOpen
	local attrs = {}
	open.SetAttribute = function(_, k, v) attrs[k] = v end
	S.Refresh()
	check(open:IsShown() and open:GetText() == "Apri Alchimia" and attrs.spell == "Alchimia" and not f.button:IsShown(), "the secure button casts the profession")
	check(press() == "open" and f:IsShown(), "the key cannot open a profession: it shows the card, whose button can")
	-- Combat: the secure button leaves the card before the lockdown.
	mock.fire("PLAYER_REGEN_DISABLED")
	check(not open:IsShown(), "combat: the secure button goes")
	InCombatLockdown = function() return true end
	S.Refresh()
	check(not open:IsShown() and f.button:IsShown() and not f.button:IsEnabled(), "in combat the step waits")
	check(press() == "combat", "nothing in combat")
	InCombatLockdown = nil
	mock.fire("PLAYER_REGEN_ENABLED")
	check(open:IsShown(), "and comes back after it")
	mock.fire("TRADE_SKILL_SHOW")
	mock.crafted = {}
	card = S.Card()
	check(card.title == "Crea 4 Minor Healing Potion" and card.button.label == "Crea 4" and not open:IsShown(), "at the profession: the batch itself")
	check(press() == "craft" and mock.crafted[1][1] == 2330 and mock.crafted[1][2] == 4 and mock.crafted[1][3], "one press crafts the batch the bags allow")
	check(press() == "busy" and #mock.crafted == 1, "no second cast while crafting")
	for _ = 1, 4 do mock.fire("TRADE_SKILL_ITEM_CRAFTED_RESULT") end
	mock.fire("TRADE_SKILL_CLOSE")

	-- The mailbox: collected as it opened; the card says what it did.
	mock.mail = { { money = 900, daysLeft = 10, items = {} }, { money = 50, daysLeft = 9, items = {}, player = true } }
	mock.fire("MAIL_SHOW")
	card = S.Card()
	check(card.note and card.note:find("Posta delle aste ritirata", 1, true) ~= nil and card.note:find("1 lettera di giocatori", 1, true) ~= nil, "at the mailbox: what was collected, and the player's letter left: " .. tostring(card.note))
	mock.fire("MAIL_CLOSED")

	-- At the merchant: the reagents, one press.
	AzerothCapitalAppData.shopping = { { i = 3371, n = 40, cost = 400, max = 21, vendor = true, name = "Empty Vial" } }
	mock.fire("MERCHANT_SHOW")
	card = S.Card()
	check(card.title == "Compra 1 reagente da un mercante" and card.button.label == "Compra", "at the merchant: buy the reagents: " .. tostring(card.title))
	local bought = #mock.bought
	check(press() == "merchant" and #mock.bought == bought + 1, "one press buys")
	mock.fire("MERCHANT_CLOSED")

	-- Nothing left: all done, and the session's gold.
	AzerothCapitalAppData.shopping, AzerothCapitalAppData.crafts, AzerothCapitalAppData.posts, AzerothCapitalAppData.notices = {}, {}, {}, {}
	S.Start()
	mock.player.money = mock.player.money + 12345
	card = S.Card()
	check(card.done and card.title == "Tutto fatto per oggi" and card.after[1]:find("Oro in questa sessione: +", 1, true) ~= nil and card.button.kind == "none", "all done for today, with the session's gold")
	check(S.SessionGold():sub(1, 1) == "+", "session gold up")
	mock.player.money = mock.player.money - 12345
	check(S.SessionGold() == nil, "no change, no figure")

	-- Old data: a line on the card; the key no longer spends a press on it.
	AzerothCapitalAppData.generated = mock.now - 20 * 3600
	check(S.Card().note:find("20 ore fa", 1, true) ~= nil, "the card says the app's data is old")
	AzerothCapitalAppData.generated = mock.now - 60

	-- Another market's lists are not followed.
	AzerothCapitalAppData.market = "us/normal/alliance"
	check(S.Card().title:find("Le liste dell'app sono per", 1, true) ~= nil, "lists of another market are not followed")
	AzerothCapitalAppData.market = "eu/normal/alliance"

	-- The first time: no prices, no app. The welcome's four steps with
	-- ticks; the free app is no step.
	local scan, scans = AzerothCapitalDB.scan, AzerothCapitalDB.scans
	AzerothCapitalAppData, AzerothCapitalDB.scan, AzerothCapitalDB.scans = nil, nil, nil
	card = S.Card()
	check(card.first and card.title == "Per cominciare" and #card.after == 4 and card.after[1]:find(ns.TICK .. " 1. Personaggio riconosciuto", 1, true) == 1
		and card.after[3]:find("3. Apri la casa d'aste", 1, true) ~= nil and card.after[3]:find(ns.TICK, 1, true) == nil
		and card.after[4]:find("4. La tua prima opportunità", 1, true) ~= nil and not card.link, "the first card: the four steps, no app's link: " .. table.concat(card.after, " / "))
	check(S.Next().detail:find("3. Apri la casa d'aste · per analizzare il tuo mercato", 1, true) ~= nil, "Today's Next line: the first step not done: " .. tostring(S.Next().detail))
	check(card.button.kind == "go", "and the way to the auction house when one is known")

	-- Choose a key: the card waits for the next key and binds it.
	local bindings, savedSet = { F = "INTERACTTARGET" }, nil
	SetBinding = function(key, action) bindings[key] = action return true end
	SaveBindings = function(set) savedSet = set end
	GetBindingKey = function(action) for k, a in pairs(bindings) do if a == action then return k end end end
	GetBindingAction = function(key) return bindings[key] or "" end
	GetCurrentBindingSet = function() return 2 end
	BINDING_NAME_INTERACTTARGET = "Interagisci"
	S.Refresh()
	check(f.key:IsShown() and f.key:GetText() == "Scegli un tasto", "no key yet: a small button to choose one")
	f.key:Click()
	check(S.capturing and f.key:GetText():find("Premi un tasto", 1, true) ~= nil and type(rawget(f, "OnKeyDown")) == "function", "it waits for a key")
	f.OnKeyDown(f, "LSHIFT")
	check(S.capturing, "a modifier alone keeps waiting")
	f.OnKeyDown(f, "ESCAPE")
	check(not S.capturing and rawget(f, "OnKeyDown") == nil and bindings.F == "INTERACTTARGET" and savedSet == nil, "Escape cancels, nothing bound, the keyboard back to the game")
	f.key:Click()
	f.OnKeyDown(f, "F")
	check(bindings.F == "AZEROTHCAPITAL_NEXT" and savedSet == 2 and not S.capturing, "the key bound and saved")
	check(S.keyNote and S.keyNote:find("Interagisci", 1, true) ~= nil and f.key:GetText():find("Tasto F", 1, true) ~= nil, "the card says the key, and what it did before: " .. tostring(f.key:GetText()))
	check(S.Card().after[2]:find(ns.TICK, 1, true) == 1, "the first card ticks the key (the ready check's icon: the font has no ✓)")
	f.key:Click()
	f.OnKeyDown(f, "G")
	check(bindings.G == "AZEROTHCAPITAL_NEXT" and bindings.F == nil, "one key: choosing another frees the first")
	InCombatLockdown = function() return true end
	check(not S.ChooseKey(), "never in combat")
	InCombatLockdown = nil
	SetBinding, SaveBindings, GetBindingKey, GetBindingAction, GetCurrentBindingSet = nil, nil, nil, nil, nil
	AzerothCapitalDB.scan, AzerothCapitalDB.scans = scan, scans

	-- The minimap's right click and /ac hud show and hide it, remembered.
	ns.Command("hud")
	check(not AzerothCapitalNextStep:IsShown() and AzerothCapitalDB.settings.hud == false, "/ac hud hides it, remembered")
	ns.Command("hud")
	check(AzerothCapitalNextStep:IsShown() and AzerothCapitalDB.settings.hud == true, "/ac hud shows it again")
	check(type(AzerothCapital_Next) == "function" and AzerothCapitalNextButton ~= nil and BINDING_NAME_AZEROTHCAPITAL_NEXT ~= nil, "key binding and macro button (/click AzerothCapitalNextButton)")
	check(#ns.MissingFiles() == 0, "every file loaded, the guide's included")
	AzerothCapitalAppData, mock.position, ns.Planner.For = saved, position, planner
	HasNewMail, C_Item.GetItemCount = nil, count
end

-- ------------------------------------------- the stock for the reset's lot
-- Today's lot goes on the Sell tab and in the guide; one a day.
do
	local saved, count = AzerothCapitalAppData, C_Item.GetItemCount
	C_Item.GetItemCount = function(id) return id == 765 and 7 or 0 end
	for _, e in ipairs({ "TRADE_SKILL_CLOSE", "MAIL_CLOSED", "MERCHANT_CLOSED", "BANKFRAME_CLOSED", "AUCTION_HOUSE_CLOSED" }) do mock.fire(e) end
	AzerothCapitalAppData = {
		version = 2, generated = mock.now - 60, basis = mock.now + 1, market = "eu/normal/alliance", prices = { [765] = { 50, 60, 120 } },
		shopping = {}, crafts = {}, posts = {}, deals = {}, routes = {}, notices = {},
		reset = { when = "mer 16 dic", head = "Per il reset: circa 1 g", lines = { { i = 765, spell = 0, n = 0, h = 7, lots = 2, name = "Silverleaf" } } },
	}
	ns.Char().resetLots = nil
	local position = mock.position
	mock.position = nil -- at the faction's house
	local lots = Q.ResetLots()
	check(#lots == 1 and lots[1].i == 765 and lots[1].n == 4 and lots[1].min <= lots[1].normal and lots[1].normal <= lots[1].max, "a lot of the stock for the reset: its share of what is held (7 in 2 lots), within the guard's band")
	local sell
	for _, t in ipairs(ns.Session.Tasks()) do if t.key == "sell" then sell = t end end
	check(sell and sell.title == "Metti all'asta 1 oggetto", "the guide says to post it")
	mock.fire("AUCTION_HOUSE_SHOW")
	check(Q.mode == "post" and #Q.entries == 1 and Q.entries[1].reset and Q.entries[1].need == 4 and Q.entries[1].name:find("lotto del reset", 1, true), "today's lot on the Sell tab, named as such")
	mock.commodityResults[765] = {}
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 765)
	local f = AzerothCapitalAuctionPanel
	check(Q.NextStep() == "post", "priced")
	f.primary:Click()
	check(mock.lastCall()[1] == "PostCommodity" and mock.lastCall()[4] == 4, "the lot posted, one click")
	check(#Q.ResetLots() == 0 and ns.Char().resetLots[765] == math.floor(mock.now / 86400), "one lot a day: the next one tomorrow")
	mock.fire("AUCTION_HOUSE_CLOSED")
	mock.now = mock.now + 86400
	check(#Q.ResetLots() == 1, "tomorrow, the next lot")
	ns.Char().resetLots = nil
	AzerothCapitalAppData, C_Item.GetItemCount, mock.position = saved, count, position
end

-- --------------------------------------------- undercuts before they arrive
-- The Undercut tab opened before the game sent our auctions: they are
-- checked as soon as they arrive.
do
	local owned = mock.owned
	mock.fire("AUCTION_HOUSE_SHOW")
	mock.owned = {}
	ns.AuctionUI.Open("cancel")
	check(Q.mode == "cancel" and #Q.entries == 0 and not Q.Searching(), "no auctions yet: nothing to check")
	mock.owned = owned
	mock.searches = {}
	mock.fire("OWNED_AUCTIONS_UPDATED")
	check(#Q.entries == 1 and Q.Searching() and mock.searches[1] == 118, "they arrive: checked at once")
	mock.fire("AUCTION_HOUSE_CLOSED")
end

-- ------------------------------------------------------------- full scan
do
	local S = ns.Scan
	local saved = AzerothCapitalAppData
	for _, e in ipairs({ "AUCTION_HOUSE_CLOSED", "MAIL_CLOSED", "TRADE_SKILL_CLOSE" }) do mock.fire(e) end
	mock.position = nil
	ns.db.scan = nil
	S.requested = nil
	check(not S.Start() and S.status:find("Apri la casa d'aste", 1, true) ~= nil, "a scan needs the auction house open")
	ns.db.settings.autoScan = false -- started by hand here; the automatic one below
	mock.fire("AUCTION_HOUSE_SHOW")
	mock.replicate = {
		{ itemID = 2447, count = 20, buyout = 2000 },
		{ itemID = 2447, count = 10, buyout = 1500 },
		{ itemID = 765, count = 5, buyout = 400 },
		{ itemID = 2447, count = 1, buyout = 50000 }, -- an absurd listing
	}
	local before = mock.replicateRequests
	check(S.Start() and mock.replicateRequests == before + 1, "one request to the server")
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	local scan = ns.db.scan
	check(scan and scan.listings == 4 and scan.market == "eu/normal/alliance", "every listing read, for this house")
	local p = scan and scan.items[2447]
	check(p and p[1] == 100 and p[2] == 31 and p[3] == 3 and p[4] == 100, "lowest 1s, 31 units in 3 auctions, market value from the cheapest units")
	check(p and p[5][1] == 100 and p[5][2] == 20 and p[5][5] == 50000, "price levels kept, cheapest first")
	-- The scan is newer than the app's data for this house: tooltips use it.
	AzerothCapitalAppData = { version = 2, generated = mock.now - 3600, market = "eu/normal/alliance", prices = { [2447] = { 95, 120, 2500 } } }
	local min, market, sold = ns.GetPrice(2447)
	check(min == 100 and market == 100 and sold == 250, "scan prices, the app's sales a day")
	check(ns.PriceFromScan(2447) and S.AgeText() == "scansione di adesso", "the tooltip says the prices are the player's scan, of just now: " .. tostring(S.AgeText()))
	AzerothCapitalAppData.market = "eu/normal/horde"
	check(ns.GetPrice(2447) == 95, "a scan of another house is not used for this one")
	AzerothCapitalAppData.market, AzerothCapitalAppData.generated = "eu/normal/alliance", mock.now + 60
	check(ns.GetPrice(2447) == 95, "newer app data wins")
	check(not S.Start() and S.status:find("15 minuti", 1, true) ~= nil, "one scan every 15 minutes")
	-- Another addon's scan, once ours would be allowed again: read too.
	mock.now = mock.now + 16 * 60
	S.requested = nil
	mock.replicate = { { itemID = 765, count = 2, buyout = 180 } }
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	check(ns.db.scan.listings == 1 and ns.db.scan.items[765][1] == 90, "another addon's scan is read as well")
	ns.Command("scan")
	mock.fire("AUCTION_HOUSE_CLOSED")
	-- Opening the auction house scans by itself when the last scan is over
	-- half an hour old, and not again soon after.
	ns.Command("autoscan")
	check(ns.db.settings.autoScan == true, "/ac autoscan turns it back on")
	mock.now = mock.now + 31 * 60
	local asked = mock.replicateRequests
	-- The panel's own searches go first (here: checking our auction); the
	-- scan waits for them and says so on the panel, not in chat.
	local function answerAll()
		for _ = 1, 50 do
			if not Q.Searching() then return end
			mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", mock.searches[#mock.searches])
		end
	end
	mock.printed = {}
	mock.fire("AUCTION_HOUSE_SHOW")
	check(Q.mode == "cancel" and Q.Searching() and S.waitQueue and not S.running and mock.replicateRequests == asked, "opening the auction house: the panel searches first, the scan waits")
	check(tostring(AzerothCapitalAuctionPanel.info:GetText()):find("dopo le ricerche", 1, true) ~= nil, "the panel's status line says so: " .. tostring(AzerothCapitalAuctionPanel.info:GetText()))
	answerAll()
	check(mock.replicateRequests == asked + 1 and S.running, "the searches done, the scan starts by itself")
	check(tostring(AzerothCapitalAuctionPanel.info:GetText()):find("Scansione", 1, true) ~= nil and #mock.printed == 0, "its progress on the panel, nothing in chat")
	mock.fire("AUCTION_HOUSE_CLOSED")
	mock.fire("AUCTION_HOUSE_SHOW")
	answerAll()
	check(mock.replicateRequests == asked + 1, "not again within 15 minutes")
	mock.fire("AUCTION_HOUSE_CLOSED")
	-- Nothing for the panel to do: the scan starts at once.
	do
		local owned = mock.owned
		mock.owned = {}
		mock.now = mock.now + 31 * 60
		S.running = false
		mock.fire("AUCTION_HOUSE_SHOW")
		check(ns.AuctionUI.nothing and mock.replicateRequests == asked + 2, "a panel with nothing to do: the scan at once")
		check(tostring(Q.status):find("Niente da fare qui", 1, true) ~= nil and AzerothCapitalAuctionPanel.primary:GetText() == "Niente da fare qui" and not AzerothCapitalAuctionPanel.primary:IsEnabled(), "and the panel says there is nothing to do here, never an empty Undercut tab")
		mock.fire("AUCTION_HOUSE_CLOSED")
		mock.owned = owned
	end
	-- A server that never answers: the scan is given up after a minute.
	S.running, S.acc, S.progressAt = true, nil, mock.now
	check(not S.Watchdog() and S.running, "within a minute it waits")
	mock.now = mock.now + 61
	check(S.Watchdog() and not S.running and S.status:find("fermata", 1, true) ~= nil, "a scan with no answer for a minute is given up")
	-- A read that broke half-way is given up too: the next answer is read.
	S.running, S.acc, S.progressAt = true, {}, mock.now - 120
	S.Watchdog()
	check(S.acc == nil and not S.running, "a broken read does not block the next scan")
	AzerothCapitalAppData = saved
end

-- --------------------------------------------------------------- sync
do
	local saved = AzerothCapitalAppData
	local S = ns.Session
	AzerothCapitalAppData = { version = 2, generated = mock.now - 3600, market = "eu/normal/alliance", prices = {} }
	local reloads = mock.reloads
	local first = mock.now
	ns.Terminal.Show()
	ns.Command("sync")
	check(mock.reloads == reloads + 1 and AzerothCapitalDB.sync and AzerothCapitalDB.sync.at == first and AzerothCapitalDB.sync.terminal == "today", "sync: saves and reloads, remembering the open terminal")
	-- After the reload the app's data is still the old one: a moment later
	-- the guide offers to load the new one, with one button.
	ns.Terminal.frame:Hide()
	mock.printed = {}
	mock.now = mock.now + 5
	mock.fire("PLAYER_LOGIN")
	check(AzerothCapitalTerminal:IsShown() and ns.Terminal.tab == "today", "the terminal open before the reload opens again")
	check(S.syncReady == true and not table.concat(mock.printed, " "):find("sync", 1, true) and not table.concat(mock.printed, " "):find("Sincronizza", 1, true), "the new data ready: the guide says it, no command in chat")
	local card = S.Card()
	check(card.title == "Dati nuovi dall'app" and card.button.kind == "reload" and card.button.label == "Carica", "the guide's step: load it, with one button")
	check(AzerothCapitalNextStep:IsShown() and AzerothCapitalNextStep.button:GetText() == "Carica", "the card shows it")
	-- The app wrote its data a few seconds after the first press; the
	-- second press (the guide's button) loads it. The first press's time
	-- stands, so that data counts as new: the second press used to move the
	-- time on, so the data looked old and the addon asked again for ever.
	AzerothCapitalAppData.generated = first + 8
	mock.now = mock.now + 20
	AzerothCapitalNextStep.button:Click()
	check(mock.reloads == reloads + 2 and AzerothCapitalDB.sync.at == first and AzerothCapitalDB.sync.loads == 1, "the second press reloads and keeps the first press's time")
	mock.printed = {}
	mock.fire("PLAYER_LOGIN")
	check(AzerothCapitalDB.sync == nil and S.syncReady == nil and S.Card().note:find("aggiornati", 1, true) ~= nil and not table.concat(mock.printed, " "):find("aggiornat", 1, true),
		"loaded: the sync is over, no loop; the card says so, not the chat")
	check(S.Card().title ~= "Dati nuovi dall'app", "and the guide moves on")
	-- An app that writes nothing: after two loads the guide stops asking,
	-- and says why.
	AzerothCapitalAppData.generated = mock.now - 3600
	ns.Sync()
	for _ = 1, 2 do
		mock.fire("PLAYER_LOGIN")
		check(S.syncReady == true, "offered to load")
		ns.Sync()
	end
	mock.fire("PLAYER_LOGIN")
	check(AzerothCapitalDB.sync == nil and not S.syncReady and S.syncNothing and S.Card().note:find("non ha scritto dati nuovi", 1, true) ~= nil, "nothing new after two loads: no more asking, and the reason")
	ns.Terminal.frame:Hide()
	AzerothCapitalAppData = saved
end

-- ------------------------------------------------------------ minimap
do
	local button = AzerothCapitalMinimapButton
	check(button ~= nil and button:IsShown(), "the logo on the minimap's edge")
	button.OnClick(button, "RightButton")
	check(AzerothCapitalTerminal and AzerothCapitalTerminal:IsShown(), "a right click opens the terminal")
	button.OnClick(button, "RightButton")
	check(not AzerothCapitalTerminal:IsShown(), "another closes it")
	-- A click: the home, the terminal on Today (the card stays /ac hud's).
	ns.Terminal.tab = "sell"
	local panel = AzerothCapitalNextStep and AzerothCapitalNextStep:IsShown()
	button.OnClick(button, "LeftButton")
	check(AzerothCapitalTerminal:IsShown() and ns.Terminal.tab == "today" and (AzerothCapitalNextStep and AzerothCapitalNextStep:IsShown()) == panel, "a click opens the terminal on Today")
	button.OnClick(button, "LeftButton")
	check(not AzerothCapitalTerminal:IsShown(), "another closes it")
	ns.Command("minimap")
	check(not button:IsShown() and ns.db.settings.minimap == false, "/ac minimap hides it, remembered")
	ns.Command("minimap")
	check(button:IsShown(), "and brings it back")
	-- Combat closes the terminal, and it does not open in combat.
	ns.Terminal.Show()
	mock.fire("PLAYER_REGEN_DISABLED")
	check(not AzerothCapitalTerminal:IsShown(), "combat closes the terminal")
	InCombatLockdown = function() return true end
	ns.Terminal.Show()
	check(not AzerothCapitalTerminal:IsShown(), "and it does not open in combat")
	InCombatLockdown = nil
end

-- ------------------------------------------------------------- terminal
do
	local T = ns.Terminal
	local saved, count = AzerothCapitalAppData, C_Item.GetItemCount
	C_Item.GetItemCount = function(id) return ({ [765] = 7 })[id] or 0 end
	AzerothCapitalAppData = {
		version = 2, generated = mock.now - 2 * 3600, basis = mock.now + 1, market = "eu/normal/alliance", attribution = "Data by Umbral Market",
		prices = { [2447] = { 95, 100, 2500 }, [765] = { 50, 60, 120 } },
		shopping = { { i = 2447, n = 30, cost = 3000, max = 110, vendor = false, name = "Peacebloom" } },
		crafts = { { spell = 2330, n = 5, profit = 300, name = "Minor Healing Potion" } },
		posts = { { i = 765, n = 7, min = 40, normal = 60, max = 90, name = "Silverleaf" } },
		deals = { { i = 4368, n = 1, max = 1000, sell = 1800, name = "Flying Tiger Goggles" } },
		notices = { { kind = "undercut", i = 118, text = "Minor Healing Potion: superata da 40s" } },
		plan = { profit = 4321, cash = 3300 },
		routes = {},
		terminal = {
			trend = { up = 3, down = 2, flat = 9, index = -1.5 },
			movers = { { i = 2447, name = "Peacebloom", pct = 12.5, mv = 100 } },
			best = { { i = 765, name = "Silverleaf", day = 7200 } },
			history = { [2447] = { 80, 90, 100 } },
			stock = { { i = 765, n = 7, action = "sell", value = 380, name = "Silverleaf", text = "Vendila all'asta: se ne va in 1 giorni." } },
		},
	}
	ns.Command("")
	check(AzerothCapitalTerminal and AzerothCapitalTerminal:IsShown() and T.tab == "today", "/ac opens the terminal on Today")
	local c = T.Cycle()
	check(c.buy == 1 and c.cost == 3300 and c.profit == 4321 and c.cash == 3300 and c.posts == 1 and #c.crafts == 1, "the cycle: one line to buy, the plan's totals, one item to post, one craft")
	check(T.Find("2447") == 2447 and T.Find("Peacebloom") == 2447 and T.Find("peace") == 2447 and T.Find("silver") == 765, "search by ID, whole name or part of it")
	check(T.Find("nothing like it") == nil and T.Find("") == nil, "nothing found says nothing")
	local item = T.Item(2447)
	check(item.market == 100 and item.change24 == 12.5 and math.abs(item.change7 - 25) < 1e-9, "item: prices, 24 h and 7-day change")
	check(item.notes[1] and item.notes[1]:find("compra 30", 1, true) ~= nil, "item: what the plan says about it")
	check(T.Item(765).notes[1]:find("Da vendere", 1, true) ~= nil, "item: the price to sell it at")
	local bars = T.Bars({ 100, 110, 120 })
	check(math.abs(bars[1] - 0.12) < 1e-9 and math.abs(bars[3] - 1) < 1e-9, "chart bars from the lowest to the highest price")
	T.ShowItem(2447)
	check(T.tab == "market" and T.panes.market.name:GetText() == T.Name(2447), "clicking an item opens it in the Market tab")
	ns.db.schematics[2330] = ns.db.schematics[2330] or { name = "Minor Healing Potion", r = {} }
	ns.db.schematics[2330].prof = "Alchimia"
	AzerothCapitalDB.crafted = {}
	local profs = T.Professions()
	check(#profs == 1 and profs[1].name == "Alchimia" and profs[1].crafts == 5, "the plan's professions, to open from the terminal")
	for _, tab in ipairs({ "production", "sell", "today", "market" }) do T.Select(tab) end
	check(T.Footer():find("2 h fa", 1, true) ~= nil and T.Footer():find("Umbral", 1, true) ~= nil, "the footer says how old the app's data is, and its source")

	-- Today: every row says why on hover and leads to where it is done.
	do
		local function line(lines, part)
			for _, l in ipairs(lines) do if tostring(l[1]):find(part, 1, true) then return l end end
		end
		local function tip(l) return table.concat(l and l[4] or {}, "\n") end
		local lines = T.CycleLines()
		local profit = line(lines, "Guadagno atteso")
		check(profit and tip(profit):find("Solo ricette che questo personaggio conosce", 1, true) ~= nil and type(profit[5]) == "function", "the plan's profit says what it is made of")
		check(line(lines, "Compra") == nil and line(lines, "Crea") == nil and line(lines, "Vendi") == nil, "no second list of steps: buy, craft and sell are the guide's")
		-- Today starts with the guide's step and its button: the same card.
		T.Select("today")
		local today = T.panes.today
		local card = ns.Session.Card()
		check(today.guideTitle:GetText():find(card.title, 1, true) ~= nil and card.title == "Compra 1 materiale alla casa d'aste", "Today opens with the guide's step: " .. tostring(today.guideTitle:GetText()))
		check(today.guideButton:IsShown() and today.guideButton:GetText() == card.button.label, "and the same button")
		-- One line under it: the card's note when it has one (here: the app
		-- wrote nothing new), else what comes after.
		check(today.guideLines[1]:GetText():find(card.note or card.after[1], 1, true) ~= nil, "and the line under it: " .. tostring(today.guideLines[1]:GetText()))
		-- A planned craft the bags cannot make: what is short and where it is
		-- (the Production tab's rows, on hover).
		local k = T.Cycle().crafts[1]
		local right, craftTip = T.CraftState(k, {})
		local craft = { "5× Minor Healing Potion", right, nil, craftTip }
		check(right:find("mancano 1 materiali", 1, true) ~= nil, "a craft the bags cannot make says how many materials are short: " .. tostring(right))
		check(tip(craft):find("Peacebloom: ne servono 5, nelle borse 0 (nella lista d'acquisto, max " .. ns.Money(110) .. ")", 1, true) ~= nil, "and which, and where it comes from: " .. tip(craft))
		check(tip(craft):find("Silverleaf", 1, true) == nil, "what the bags hold is not listed as missing")
		T.Select("production")
		local row = T.panes.production.crafts.rows[1]
		check(row.left:GetText() == "5× Minor Healing Potion" and row.right:GetText():find("mancano 1 materiali", 1, true) ~= nil and row.right:GetText():find("+" .. ns.Money(300), 1, true) ~= nil,
			"Production says it beside its profit: " .. tostring(row.right:GetText()))
		check(type(row.tip) == "table" and table.concat(row.tip, "\n"):find("Peacebloom: ne servono 5", 1, true) ~= nil and table.concat(row.tip, "\n"):find("Profitto atteso del piano: +" .. ns.Money(300), 1, true) ~= nil, "with the same sentences on hover")
		-- A material on the shopping list: a click searches it at the open
		-- auction house, else opens its page in the Market tab.
		local shopRow = T.panes.production.shop.rows[1]
		check(shopRow.item and type(shopRow.click) == "function", "a material row acts on a plain click")
		local savedAH = AuctionHouseFrame
		AuctionHouseFrame = nil
		shopRow.click()
		check(T.tab == "market", "with the house closed: its page in the Market tab, now " .. tostring(T.tab))
		local searched
		AuctionHouseFrame = { IsShown = function() return true end, SetSearchText = function(_, text) searched = text return true end, SearchBar = { StartSearch = function() end } }
		T.Select("production")
		shopRow.click()
		check(searched ~= nil and searched ~= "" and T.tab == "production", "with the house open: searched there (" .. tostring(searched) .. ")")
		AuctionHouseFrame = savedAH
		-- Folded to a bar: today's number beside the name, the tabs and panes
		-- hidden, remembered; open again, the chosen tab comes back.
		T.SetMini(true)
		check(AzerothCapitalDB.settings.terminalMini == true and not T.panes.production:IsShown() and not T.frame.footer:IsShown() and T.frame.miniText:IsShown(), "the terminal folds to a bar")
		check(T.frame.mini:GetText() == "+", "and its button opens it again")
		T.SetMini(false)
		check(AzerothCapitalDB.settings.terminalMini == nil and T.panes.production:IsShown() and T.frame.footer:IsShown() and not T.frame.miniText:IsShown(), "open again on the same tab")
		-- The bank counts: what is there is said to be there.
		local bags = C_Item.GetItemCount
		C_Item.GetItemCount = function(id, bank) if id == 2447 then return bank and 40 or 0 end return bags(id, bank) end
		local missing = T.Missing(2330, 5)
		check(#missing == 1 and missing[1].i == 2447 and missing[1].need == 5 and missing[1].have == 0 and missing[1].bank == 40 and missing[1].buy == 110, "what a craft lacks: needed, held, in the bank, on the list")
		check(table.concat(select(2, T.CraftState(T.Cycle().crafts[1], {})), "\n"):find("(in banca (40))", 1, true) ~= nil, "materials in the bank are said to be in the bank")
		C_Item.GetItemCount = function(id) return 50 end
		check(#T.Missing(2330, 5) == 0 and T.CraftState(T.Cycle().crafts[1], {}):find("pronti", 1, true) ~= nil, "with the materials in the bags the craft is ready")
		C_Item.GetItemCount = bags

		-- Today's plan as one number, first: the median and its band in
		-- whole gold; before the app's tables have their cases, the mean,
		-- said to have no range; "nothing to do" for an empty plan.
		AzerothCapitalAppData.today = { mean = 380000, ev = "market", n = 412, p10 = 205000, p50 = 375000, p90 = 524999, loss = 0 }
		local head = T.CycleLines()[1]
		check(head[1]:find("Oggi circa 38 g (tra 21 e 52)", 1, true) ~= nil and head[2]:find("stima iniziale", 1, true) ~= nil, "the head line: " .. tostring(head[1]))
		check(tip(head):find("412 lotti passati", 1, true) ~= nil and tip(head):find("meno di una volta su 10", 1, true) ~= nil, "it says what it rests on: " .. tip(head))
		check(line(T.CycleLines(), "Guadagno atteso") == nil, "it replaces the plan's expected profit")
		AzerothCapitalAppData.today = { mean = 120000, ev = "first_estimate", n = 0 }
		head = T.CycleLines()[1]
		local plain = (head[1]:gsub("|c%x%x%x%x%x%x%x%x", "")):gsub("|r", "")
		check(plain == "Oggi circa 12 g (senza fascia)" and head[2] == "", "no range before the tables have their cases: " .. tostring(head[1]))
		check(tip(head):find("Senza fascia", 1, true) ~= nil and tip(head):find("media del piano", 1, true) ~= nil, "and says why")
		AzerothCapitalAppData.today = { mean = 0, ev = "first_estimate", n = 0, lines = 0 }
		head = T.CycleLines()[1]
		plain = (head[1]:gsub("|c%x%x%x%x%x%x%x%x", "")):gsub("|r", "")
		check(plain == "Oggi: niente da fare" and tip(head):find("sincronizza", 1, true) ~= nil, "an empty plan: nothing to do, and what to try: " .. tostring(head[1]))
		AzerothCapitalAppData.today = nil

		-- The stock for the next reset, after the plan's rows: a head row with
		-- what it should bring, then a row per product, the reason on hover;
		-- a craft leads to Production, a product to sell is searched at the
		-- auction house; hidden when there is nothing.
		local function strip(t) return ((tostring(t):gsub("|c%x%x%x%x%x%x%x%x", "")):gsub("|r", "")) end
		AzerothCapitalAppData.reset = {
			when = "mer 16 dic, 04:00 UTC",
			head = "Per il reset di mercoledì 16 dicembre (04:00 UTC): circa 120 g (tra 80 e 160)",
			note = "Non si somma al numero di oggi: è la scorta per la settimana del reset.",
			risk = "Se i prezzi tornano a quelli di prima della rincorsa ai raid (25 novembre), questa scorta renderebbe circa 9 g in meno.",
			lines = {
				{ i = 118, spell = 2330, n = 40, h = 15, lots = 7, name = "Minor Healing Potion", why = "Obiettivo della settimana: 55. Ne hai 15, di cui 15 all'asta. Da fare 40, di cui 5 nel piano di oggi. In 7 lotti da circa 8, uno al giorno.",
					risk = "Se i prezzi tornano a quelli di prima della rincorsa ai raid (25 novembre), questa scorta renderebbe circa 8 g in meno." },
				{ i = 765, spell = 0, n = 0, h = 7, lots = 1, name = "Silverleaf", why = "Obiettivo della settimana: 6. Ne hai 7. Basta vendere quelle. In un lotto da circa 7.", risk = "Base di prima dei raid non più nello storico." },
			},
		}
		local reset = T.ResetLines()
		check(#reset == 3 and strip(reset[1][1]) == "Circa 120 g (tra 80 e 160)" and reset[1][2] == "", "the stock's head row: what it should bring: " .. strip(reset[1] and reset[1][1]))
		check(tip(reset[1]):find("Per il reset di mercoledì 16 dicembre (04:00 UTC)", 1, true) ~= nil and tip(reset[1]):find("Non si somma al numero di oggi", 1, true) ~= nil
			and tip(reset[1]):find("circa 9 g in meno", 1, true) ~= nil, "with the whole line, that it is not today's number and the risk: " .. tip(reset[1]))
		check(reset[2][1] == "40× Minor Healing Potion" and reset[2][2] == "hai 15 · 7 lotti" and reset[2][3] == 118, "a craft: to make, held, lots: " .. tostring(reset[2][1]) .. " | " .. tostring(reset[2][2]))
		check(tip(reset[2]):find("di cui 5 nel piano di oggi", 1, true) ~= nil and tip(reset[2]):find("circa 8 g in meno", 1, true) ~= nil, "its reason and risk on hover: " .. tip(reset[2]))
		check(reset[3][1] == "Silverleaf" and reset[3][2] == "hai 7 · 1 lotto" and tip(reset[3]):find("Base di prima dei raid non più nello storico.", 1, true) ~= nil, "a product only to sell: " .. tostring(reset[3][2]))
		T.Select("today")
		reset[2][5]()
		check(T.tab == "production", "a craft of the stock leads to Production")
		local savedHouse = AuctionHouseFrame
		AuctionHouseFrame = nil
		reset[3][5]()
		check(T.tab == "market" and T.item == 765, "a product to sell, the house closed: its page in the Market tab")
		local searchedFor
		AuctionHouseFrame = { IsShown = function() return true end, SetSearchText = function(_, text) searchedFor = text return true end, SearchBar = { StartSearch = function() end } }
		T.Select("today")
		reset[3][5]()
		check(searchedFor ~= nil and T.tab == "today", "the house open: searched there (" .. tostring(searchedFor) .. ")")
		AuctionHouseFrame = savedHouse
		-- On the Production tab, after the plan's crafts: Today is the home
		-- now (the Next line, the news, the opportunities).
		local pane = T.panes.today
		local function resetRows()
			T.Select("production")
			local head, row
			for _, b in ipairs(T.panes.production.crafts.rows) do
				if b:IsShown() and strip(b.left:GetText()) == "Circa 120 g (tra 80 e 160)" then head = b end
				if b:IsShown() and b.left:GetText() == "40× Minor Healing Potion" and b.item == 118 then row = b end
			end
			return head, row
		end
		local head, row = resetRows()
		check(head and strip(head.right:GetText()) == "scorte per il reset · mer 16 dic, 04:00 UTC" and row and row.tip, "Production shows it after the plan's crafts, titled with the reset: " .. tostring(head and head.right:GetText()))
		-- Folded, the bar is as before: today's number only.
		T.SetMini(true)
		check(not tostring(T.frame.miniText:GetText()):find("reset", 1, true) and not pane:IsShown(), "the folded terminal is unchanged")
		T.SetMini(false)
		-- Nothing to prepare: no rows.
		AzerothCapitalAppData.reset = { head = "Per il reset: niente da preparare", lines = {} }
		check(#T.ResetLines() == 0, "nothing to prepare: no rows")
		AzerothCapitalAppData.reset = nil
		check(resetRows() == nil, "hidden when there is nothing")
		T.Select("today")

		-- Bargains say what they earn: 1 × at most 10s, sold again at 18s
		-- less the 5 % cut.
		local deals = T.DealLines(5)
		check(#deals == 1 and deals[1][3] == 4368 and deals[1][2]:find("+" .. ns.Money(710), 1, true) ~= nil, "a bargain's profit after the cut: " .. tostring(deals[1] and deals[1][2]))
		check(tip(deals[1]):find("dopo il taglio del 5% restano " .. ns.Money(1710), 1, true) ~= nil, "and the sum behind it: " .. tip(deals[1]))
		AzerothCapitalAppData.deals[1].vendor = true
		deals = T.DealLines(5)
		check(deals[1][2]:find("+" .. ns.Money(800), 1, true) ~= nil and tip(deals[1]):find("mercante", 1, true) ~= nil, "sold to a merchant: no cut")
		AzerothCapitalAppData.deals[1].vendor = nil
		AzerothCapitalAppData.market = "eu/normal/neutral"
		check(T.DealLines(5)[1][2]:find("+" .. ns.Money(530), 1, true) ~= nil, "Blackwater keeps 15 %")
		AzerothCapitalAppData.market = "eu/normal/alliance"

		-- The stock advice carries the app's sentence.
		local stock = T.StockAdvice(5)
		check(#stock == 1 and stock[1][3] == 765 and tip(stock[1]):find("Vendila all'asta: se ne va in 1 giorni.", 1, true) ~= nil, "the advice on the stock says why")

		-- Between auction houses.
		check(#T.CarryLines(4) == 0, "nothing to carry, no line")
		AzerothCapitalAppData.carry = { { i = 8831, n = 4, max = 450, sell = 900, at = "neutral", to = "alliance", p = 1500, d = 1.6, name = "Purple Lotus" } }
		local carry = T.CarryLines(4)
		check(#carry == 1 and carry[1][3] == 8831 and carry[1][2]:find("Blackwater", 1, true) ~= nil and carry[1][2]:find("+" .. ns.Money(1500), 1, true) ~= nil, "where to buy and what it should bring: " .. tostring(carry[1] and carry[1][2]))
		check(tip(carry[1]):find("Compra a Blackwater fino a 4, a non più di " .. ns.Money(450), 1, true) ~= nil and tip(carry[1]):find("Vendi alla casa Alleanza a " .. ns.Money(900), 1, true) ~= nil
			and tip(carry[1]):find("in circa 2 giorni", 1, true) ~= nil, "and the whole trade in sentences: " .. tip(carry[1]))

		-- The professions' paths.
		-- Without the app the addon's own path fills the line (test_planner.lua
		-- has its tests); with neither there is none.
		local planner = ns.Planner.For
		ns.Planner.For = function() return nil end
		check(#T.PathLines(3) == 0, "no path at all, no line")
		ns.Planner.For = function(slug) return slug == "alchemy" and { own = true, name = "Alchemy", from = 1, to = 40, target = 300, stop = "Da 40 nessuna ricetta.", notes = { "Percorso calcolato in gioco.", "Apri il tuo istruttore." }, steps = {}, buy = {} } or nil end
		local stuck = T.PathLines(3)
		check(#stuck == 1 and stuck[1][2]:find("fermo", 1, true) ~= nil and tip(stuck[1]):find("Apri il tuo istruttore", 1, true) ~= nil, "the addon's own path that cannot go on says what it lacks: " .. tostring(stuck[1] and stuck[1][2]))
		ns.Planner.For = function() return nil end
		local char = ns.Char()
		local professions = char.professions
		char.professions = { { name = "Alchimia", rank = 62, max = 75 }, { name = "Erbalismo", rank = 100, max = 150 } }
		AzerothCapitalAppData.leveling = { alchemy = {
			name = "Alchemy", from = 60, to = 150, target = 300, crafts = 22, cost = 2200, recipes = 0, back = 400, net = 1800, at = mock.now, stop = "", notes = {}, buy = {},
			steps = {
				{ k = "c", id = 2330, n = "Minor Healing Potion", a = 60, b = 75, y = 55, g = 95, x = 22, c = 2200, r = 0, v = 400, l = "known", ls = 0, li = 0, p = 118, m = {}, t = { "Da 60 a 75: circa 22 creazioni (15 punti)." } },
				{ k = "r", rank = "journeyman", n = "Lavorante", a = 75, b = 150, lv = 10, fs = 50, how = "trainer", basis = "guides", places = {}, t = { "Lavorante (fino a 150): dal livello 10, da abilità 50." } },
			},
		} }
		local paths = T.PathLines(3)
		check(#paths == 1 and paths[1][1]:find("Alchimia 62 · Minor Healing Potion", 1, true) ~= nil and paths[1][2]:find("fino a ", 1, true) ~= nil and not paths[1][2]:find("300", 1, true), "a profession with a path: where it stands and the next recipe, its next stretch: " .. tostring(paths[1] and paths[1][1]) .. " | " .. tostring(paths[1] and paths[1][2]))
		local tipped = false
		for _, line in ipairs(paths[1][4] or {}) do if tostring(line):find("Fino a 300: ", 1, true) then tipped = true end end
		check(tipped, "the rest of the path to 300 on hover")
		check(tip(paths[1]):find("Alchimia 62 → 150", 1, true) ~= nil and tip(paths[1]):find("Abilità 62 di 75", 1, true) ~= nil and type(paths[1][5]) == "function", "with the path's status in its tooltip: " .. tip(paths[1]))
		char.professions[1].rank = 75
		check(T.PathLines(3)[1][1]:find("impara Lavorante", 1, true) ~= nil, "at the cap the rank to learn comes first: " .. tostring(T.PathLines(3)[1][1]))
		-- A profession with a path and nothing planned still gets its button.
		char.professions[1].name = "Alchemy"
		check(#T.Professions() == 1, "a profession the game does not report for this character gets no button")
		local professionInfo = GetProfessionInfo
		GetProfessionInfo = function(i) if i == 2 then return "Alchemy", 1, 165, 225 end return professionInfo(i) end
		local buttons = T.Professions()
		check(#buttons == 2 and buttons[2].name == "Alchemy" and buttons[2].path == true and buttons[2].crafts == 0, "a profession with a path can be opened from Production too: " .. #buttons .. " " .. tostring(buttons[1] and buttons[1].name))
		GetProfessionInfo = professionInfo
		char.professions[1].name = "Alchimia"
		-- Today, the home, has the trade among its opportunities, with the
		-- sum behind it on hover and a click.
		T.Select("today")
		local pane = T.panes.today
		local function carryRow()
			for _, b in ipairs(pane.opps.rows) do
				if b:IsShown() and b.o and b.o.kind == "carry" then return b end
			end
		end
		local carryOn = carryRow()
		check(carryOn and carryOn.o.item == 8831 and type(carryOn.tip) == "table" and carryOn.click and pane.cycle.rows[1].tip ~= nil, "Today's opportunities: the trade, with its tooltip and click")
		paths[1][5]()
		check(T.tab == "production", "a click on a path leads to Production")
		AzerothCapitalAppData.carry, AzerothCapitalAppData.leveling, char.professions = nil, nil, professions
		T.Select("today")
		ns.Touch()
		T.Refresh()
		check(carryRow() == nil, "no trade: no row")
	end
	AzerothCapitalAppData = nil
	T.Select("today")
	check(T.Footer():find("Nessun dato", 1, true) ~= nil or T.Footer():find("Senza app: prezzi dalla tua scansione", 1, true) ~= nil, "without the app: how to get data, or where the prices come from")
	AzerothCapitalAppData = saved
	check(not T.Toggle() and not AzerothCapitalTerminal:IsShown(), "toggled closed")
	check(#ns.MissingFiles() == 0, "every file loaded, the terminal's included")
	C_Item.GetItemCount = count
end

check(#mock.violations == 0, "restricted calls only in clicks, one per click: " .. table.concat(mock.violations, "; "))

io.write(string.format("auction panel tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
