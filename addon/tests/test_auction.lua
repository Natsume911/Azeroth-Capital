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
check(AzerothCapitalDB.settings.auctionPanel == nil and UI.Enabled() and AzerothCapitalDB.settings.alertSound == true, "panel (no Auctionator) and sound on by default")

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
check(#mock.onScreen == 1 and mock.onScreen[1]:find("1 aste superate") ~= nil, "undercut alert on screen at login")
check(mock.sounds == 1, "alert sound")
local printedNotice = false
for _, l in ipairs(mock.printed) do if l:find("superata da 40s", 1, true) then printedNotice = true end end
check(printedNotice, "app notice printed in chat")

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
mock.fire("AUCTION_HOUSE_SHOW")
local f = AzerothCapitalAuctionPanel
check(f ~= nil and f:IsShown(), "panel shown with the auction house")
check(Q.mode == "cancel", "opens on the undercut tab when the app reported one")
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
	local later
	C_Timer.After = function(_, fn) later = fn end
	mock.throttled = true
	local before = #mock.searches
	check(f.checkAll:Click() and Q.waiting and #mock.searches == before, "busy: waiting, nothing sent")
	check(Q.status:find("riprendo da solo", 1, true) ~= nil, "says it will resume")
	mock.throttled = false
	mock.fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
	check(not Q.waiting and #mock.searches == before + 1, "resumed when the client was ready")
	C_Timer.After = timer
	if later then later() end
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
f.tabs.buy:Click()
check(Q.mode == "buy" and #Q.entries == 2, "shopping line (vendor item skipped) and bargain")
check(Q.budget == 30 * 110 + 1000, "session budget from the ceilings")
local before = #mock.calls
check(f.primary:GetText() == "Cerca", "search first")
f.primary:Click()
check(mock.searches[#mock.searches] == 2447 and #mock.calls == before, "search is not a restricted call")
mock.commodityResults[2447] = {
	{ itemID = 2447, unitPrice = 100, quantity = 20, numOwnerItems = 0 },
	{ itemID = 2447, unitPrice = 105, quantity = 50, numOwnerItems = 0 },
	{ itemID = 2447, unitPrice = 150, quantity = 100, numOwnerItems = 0 },
}
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
check(Q.Current().available == 70, "units within the price ceiling")
check(f.primary:GetText() == "Compra 30", "buy label")
f.primary:Click()
check(mock.lastCall()[1] == "StartCommoditiesPurchase" and mock.lastCall()[2] == 2447 and mock.lastCall()[3] == 30, "purchase started")
check(not f.primary:IsEnabled(), "button waits for the final price")

mock.fire("COMMODITY_PRICE_UPDATED", 120, 3600)
check(mock.lastCall()[1] == "CancelCommoditiesPurchase" and Q.pending == nil, "price above the ceiling: purchase dropped")
check(Q.Current().results == nil and f.primary:GetText() == "Cerca", "a new search is needed")

f.primary:Click()
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
f.primary:Click()
mock.fire("COMMODITY_PRICE_UPDATED", 102, 3060)
check(f.primary:GetText() == "Conferma acquisto", "confirm label")
f.primary:Click()
check(mock.lastCall()[1] == "ConfirmCommoditiesPurchase" and mock.lastCall()[3] == 30, "confirmed with a second click")
mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
check(Q.spent == 3060 and Q.index == 2, "spending recorded, next line")

check(mock.searches[#mock.searches] == 4368, "the next line is searched by itself after the purchase")
mock.itemResults[4368] = {
	{ auctionID = 77, buyoutAmount = 800, quantity = 1, containsOwnerItem = false },
	{ auctionID = 78, buyoutAmount = 2000, quantity = 1, containsOwnerItem = false },
}
mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 4368 })
check(Q.NextStep() == "buy" and f.primary:GetText():find("800") ~= nil, "listing under the ceiling offered")
f.primary:Click()
local call = mock.lastCall()
check(call[1] == "PlaceBid" and call[2] == 77 and call[3] == 800, "bought the listing under the ceiling")
mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 77)
check(Q.spent == 3860 and Q.Current() == nil, "list completed")
check(f.primary:GetText() == "Fine" and not f.primary:IsEnabled(), "done")

-- Switching tabs or coming back never buys the same list twice.
f.tabs.post:Click()
f.tabs.buy:Click()
check(#Q.entries == 0 and Q.spent == 3860, "purchases remembered across tabs: nothing left to buy")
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
f.primary:Click()
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
before = #mock.calls
f.primary:Click()
check(#mock.calls == before and Q.status:find("Limite di spesa") ~= nil, "session spending limit enforced")

-- The final total must match what the search showed.
UI.SetMode("buy")
f.primary:Click()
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
f.primary:Click()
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

-- Merchant: the plan's merchant reagents, one purchase per click.
local spentBefore = Q.Ledger().spent
mock.fire("MERCHANT_SHOW")
local mp = AzerothCapitalMerchantPanel
check(mp ~= nil and mp:IsShown(), "merchant panel for the plan's reagents")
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

-- Mail: the auction house letters, never a player's letter.
mock.mail[#mock.mail + 1] = { money = 1000, daysLeft = 10, items = {}, player = true }
mock.fire("MAIL_SHOW")
local mailp = AzerothCapitalMailPanel
check(mailp ~= nil and mailp:IsShown() and E.MailCount() == 3, "three auction house letters to collect")
mailp.button:Click()
check(E.MailCount() == 0 and #mock.mail == 1 and mock.mail[1].player, "collected all but the player's letter")
local vc = AzerothCapitalDB.characters[mock.player.guid]
check(vc.invoices and #vc.invoices >= 2, "invoices read before the letters went")
mock.fire("MAIL_CLOSED")
check(not mailp:IsShown() and not E.mailRunning, "hidden and stopped with the mailbox")

-- Bank: the plan's reagents that are only in the bank.
mock.containers[8] = { { itemID = 2449, stackCount = 10 } }
mock.fire("BANKFRAME_OPENED")
local bp = AzerothCapitalBankPanel
check(bp ~= nil and bp:IsShown(), "bank panel for the plan's reagents")
check(bp.button:IsEnabled(), "a reagent of the plan is in the bank")
bp.button:Click()
check(mock.used and mock.used[1] and mock.used[1][1] == 8 and mock.used[1][2] == 1, "moved the stack to the bags")
check(not E.bankRunning and not bp.button:IsEnabled(), "nothing more in the bank")
mock.fire("BANKFRAME_CLOSED")
check(not bp:IsShown(), "hidden with the bank")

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
	check(ns.Auctionator.Present() and not UI.Enabled(), "with Auctionator the panel stays closed")
	mock.fire("AUCTION_HOUSE_SHOW")
	check(not (UI.frame and UI.frame:IsShown()), "not shown at the auction house")
	check(next(lists) == nil, "no list while the auction house is open (Auctionator would search it)")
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
	check(AzerothCapitalDB.settings.auctionPanel == true and UI.Enabled(), "/ac ah opens the panel next to Auctionator")
	Auctionator, mock.addons.Auctionator = nil, nil
end

-- ------------------------------------------------------ next step panel
do
	local S = ns.Session
	local saved, count = AzerothCapitalAppData, C_Item.GetItemCount
	local bags = { [765] = 7, [2447] = 4 }
	C_Item.GetItemCount = function(id) return bags[id] or 0 end
	ns.db.schematics[2330] = { name = "Minor Healing Potion", r = { { 2447, 1 }, { 765, 1 } } }
	AzerothCapitalDB.crafted = {} -- crafted in an earlier test
	AzerothCapitalAppData = {
		version = 2, generated = mock.now - 60, basis = mock.now + 1, market = "eu/normal/alliance", prices = {},
		shopping = {
			{ i = 2447, n = 30, cost = 3000, max = 110, vendor = false, name = "Peacebloom" },
			{ i = 3371, n = 20, cost = 400, max = 21, vendor = true, name = "Empty Vial" },
		},
		crafts = { { spell = 2330, n = 5, profit = 300, name = "Minor Healing Potion" } },
		posts = { { i = 765, n = 7, min = 40, normal = 60, max = 90, name = "Silverleaf" } },
		deals = {}, routes = {}, notices = {},
	}
	HasNewMail = function() return true end
	local steps = table.concat(S.Steps(), "\n")
	check(steps:find("Compra:|r 1 materiale,", 1, true) ~= nil, "buy step: the auction lines still to buy")
	check(steps:find("Mercante:|r 1 reagente ", 1, true) ~= nil, "merchant reagents apart")
	check(steps:find("Posta:", 1, true) ~= nil, "mail waiting")
	check(steps:find("4× Minor Healing Potion", 1, true) ~= nil, "craft step: as many as the bags allow (4 of 5): " .. steps)
	check(steps:find("Vendi:|r 1 oggetto ", 1, true) ~= nil, "sell step: queued items in the bags")
	do
		local me = ns.Char()
		local saved = me.cooldowns
		me.cooldowns = { [2330] = mock.now - 10, [3170] = mock.now + 3600 }
		local text = table.concat(S.Steps(), "\n")
		check(text:find("pronti Minor Healing Potion.", 1, true) ~= nil and text:find("Lion", 1, true) == nil, "cooldowns ready again, not those still running")
		me.cooldowns = saved
	end
	local order = { steps:find("Compra", 1, true), steps:find("Posta", 1, true), steps:find("Crea", 1, true), steps:find("Vendi", 1, true) }
	check(order[1] < order[2] and order[2] < order[3] and order[3] < order[4], "steps in the order of the cycle")

	-- Everything bought and crafted: only selling is left.
	HasNewMail = function() return false end
	AzerothCapitalAppData.shopping, AzerothCapitalAppData.crafts = {}, {}
	steps = S.Steps()
	check(#steps == 2 and steps[1]:find("Vendi", 1, true) ~= nil, "only what is left to do")
	check(steps[2]:find("Opzioni → Tasti", 1, true) ~= nil, "how to set the one key")
	GetBindingKey = function(action) return action == "AZEROTHCAPITAL_NEXT" and "F" or nil end
	check(S.Steps()[2]:find("Tasto F", 1, true) ~= nil, "the key once set")
	GetBindingKey = nil
	AzerothCapitalAppData.posts = {}
	check(S.Steps()[1]:find("Fatto", 1, true) ~= nil, "nothing to do says so")

	-- Another market's lists, or none at all.
	AzerothCapitalAppData.market = "us/normal/alliance"
	check(S.Steps()[1]:find("Altro mercato", 1, true) ~= nil, "lists of another market are not followed")
	AzerothCapitalAppData = nil
	-- Without the app: its own cycle, starting from the prices.
	local alone = table.concat(S.Steps(), "\n")
	check(alone:find("Prezzi", 1, true) ~= nil or alone:find("Fatto", 1, true) ~= nil, "without the app: the addon's own steps")
	check(alone:find("Inizia", 1, true) == nil, "without the app no step asks for it")
	AzerothCapitalAppData = saved

	-- The session's gold, and the panel shown, hidden and remembered.
	S.Start()
	mock.player.money = mock.player.money + 12345
	check((S.SessionGold() or ""):sub(1, 1) == "+", "session gold up")
	mock.player.money = mock.player.money - 12345
	check(S.SessionGold() == nil, "no change, no figure")
	S.Show()
	check(AzerothCapitalNextStep:IsShown() and AzerothCapitalNextStep.title:GetText():find("Prossimo passo", 1, true) ~= nil, "panel shown with its title")
	ns.Command("hud")
	check(not AzerothCapitalNextStep:IsShown() and AzerothCapitalDB.settings.hud == false, "/ac hud hides it, remembered")
	ns.Command("hud")
	check(AzerothCapitalNextStep:IsShown() and AzerothCapitalDB.settings.hud == true, "/ac hud shows it again")
	check(#ns.MissingFiles() == 0, "every file loaded, the panel's included")

	-- One key: each press is one action where the player stands.
	local function press()
		mock.hardware, mock.clickCalls = true, 0
		local r = ns.NextAction()
		mock.hardware = false
		return r
	end
	AzerothCapitalAppData = {
		version = 2, generated = mock.now - 60, basis = mock.now + 1, market = "eu/normal/alliance", prices = {},
		shopping = { { i = 2447, n = 30, cost = 3000, max = 110, vendor = false, name = "Peacebloom" } },
		crafts = { { spell = 2330, n = 5, profit = 300, name = "Minor Healing Potion" } },
		posts = {}, deals = {}, routes = {}, notices = {},
	}
	-- Windows earlier tests left open are closed first.
	for _, e in ipairs({ "TRADE_SKILL_CLOSE", "MAIL_CLOSED", "MERCHANT_CLOSED", "BANKFRAME_CLOSED", "AUCTION_HOUSE_CLOSED" }) do mock.fire(e) end
	local position = mock.position
	mock.position = nil -- back in a faction city
	mock.fire("AUCTION_HOUSE_SHOW")
	UI.frame:Hide() -- as next to Auctionator
	check(press() == "opened" and UI.frame:IsShown() and Q.mode == "buy", "key at the auction house: the panel opens on the shopping list")
	local calls = #mock.calls
	check(press() == "auction" and mock.searches[#mock.searches] == 2447 and #mock.calls == calls, "next press searches the line")
	mock.commodityResults[2447] = { { itemID = 2447, unitPrice = 100, quantity = 50, numOwnerItems = 0 } }
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	press()
	check(mock.lastCall()[1] == "StartCommoditiesPurchase" and mock.lastCall()[3] == 30, "next press buys the whole line")
	mock.fire("COMMODITY_PRICE_UPDATED", 100, 3000)
	press()
	check(mock.lastCall()[1] == "ConfirmCommoditiesPurchase", "next press confirms")
	mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
	check(Q.Current() == nil and press() == "idle", "list bought: the key has nothing left to do there")
	-- A list of two: the first press searches them all, as Auctionator does.
	AzerothCapitalAppData.generated = mock.now - 30
	AzerothCapitalAppData.shopping = {
		{ i = 765, n = 10, cost = 100, max = 10, vendor = false, name = "Silverleaf" },
		{ i = 2447, n = 20, cost = 2000, max = 110, vendor = false, name = "Peacebloom" },
	}
	mock.now = mock.now + 5
	UI.SetMode("buy")
	mock.commodityResults[765] = { { itemID = 765, unitPrice = 50, quantity = 80, numOwnerItems = 0 } }
	mock.commodityResults[2447] = { { itemID = 2447, unitPrice = 100, quantity = 50, numOwnerItems = 0 } }
	local searched = #mock.searches
	check(press() == "scan" and mock.searches[searched + 1] == 765, "first press: the whole list is searched")
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 765)
	check(mock.searches[searched + 2] == 2447 and Q.NextStep() == "wait", "on to the next line by itself")
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	check(Q.Current().i == 2447 and Q.entries[2].i == 765, "what can be bought first, nothing under the ceiling at the end")
	check(Q.status:find("1 righe da comprare", 1, true) ~= nil, "says how the list stands: " .. tostring(Q.status))
	press()
	check(mock.lastCall()[1] == "StartCommoditiesPurchase" and mock.lastCall()[2] == 2447 and mock.lastCall()[3] == 20, "next press buys the line that can be bought")
	mock.fire("COMMODITY_PRICE_UPDATED", 100, 2000)
	press()
	mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
	check(Q.Current().i == 765 and Q.NextStep() == "next", "the line with nothing under its ceiling is skipped, not bought")

	mock.fire("AUCTION_HOUSE_CLOSED")
	check(S.at == nil, "left the auction house")

	mock.now = mock.now + 10 -- after the export's basis
	mock.fire("TRADE_SKILL_SHOW")
	mock.crafted = {}
	check(press() == "craft" and mock.crafted[1][1] == 2330 and mock.crafted[1][2] == 4, "key at the profession: the whole batch the bags allow")
	check(press() == "busy" and #mock.crafted == 1, "no second cast while crafting")
	mock.fire("UNIT_SPELLCAST_FAILED", "player", "cast-1", 458)
	check(ns.CraftQueue.pending ~= nil, "another spell failing does not end the batch")
	mock.fire("AUCTION_HOUSE_SHOW")
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(S.at == "craft", "closing the auction house leaves the profession window in charge")
	for _ = 1, 4 do mock.fire("TRADE_SKILL_ITEM_CRAFTED_RESULT") end
	check(ns.CraftQueue.pending == nil and ns.CraftQueue.Done(2330) == 4, "batch done")
	mock.fire("TRADE_SKILL_CLOSE")

	mock.fire("MAIL_SHOW")
	check(press() == "mail", "key at the mailbox: collect")
	mock.fire("MAIL_CLOSED")
	check(press() == "idle" and AzerothCapitalNextStep:IsShown(), "anywhere else: the Next step panel")
	InCombatLockdown = function() return true end
	check(press() == "combat", "nothing in combat")
	InCombatLockdown = nil

	-- Prices of yesterday: the first press at the auction house warns.
	AzerothCapitalAppData.generated = mock.now - 20 * 3600
	mock.fire("AUCTION_HOUSE_SHOW")
	mock.onScreen = {}
	check(press() == "stale" and #mock.onScreen == 1 and mock.onScreen[1]:find("20 ore", 1, true) ~= nil, "old data: the first press warns")
	check(press() ~= "stale", "the next press goes on")
	mock.fire("AUCTION_HOUSE_CLOSED")
	mock.fire("AUCTION_HOUSE_SHOW")
	check(press() == "stale", "and again at the next visit")
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(table.concat(S.Steps(), " "):find("20 ore fa", 1, true) ~= nil, "the Next step panel says so too")
	AzerothCapitalAppData.generated = mock.now - 60
	check(type(AzerothCapital_Next) == "function" and AzerothCapitalNextButton ~= nil and BINDING_NAME_AZEROTHCAPITAL_NEXT ~= nil, "key binding and macro button (/click AzerothCapitalNextButton)")
	AzerothCapitalAppData, mock.position = saved, position

	HasNewMail, C_Item.GetItemCount = nil, count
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
	check(ns.PriceFromScan(2447) and S.AgeText():find("min fa", 1, true) ~= nil, "the tooltip says the prices are the player's scan")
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
	mock.fire("AUCTION_HOUSE_SHOW")
	check(mock.replicateRequests == asked + 1 and S.running, "opening the auction house started a scan")
	mock.fire("AUCTION_HOUSE_CLOSED")
	mock.fire("AUCTION_HOUSE_SHOW")
	check(mock.replicateRequests == asked + 1, "not again within 15 minutes")
	mock.fire("AUCTION_HOUSE_CLOSED")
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
	AzerothCapitalAppData = { version = 2, generated = mock.now - 3600, market = "eu/normal/alliance", prices = {} }
	local reloads = mock.reloads
	ns.Command("sync")
	check(mock.reloads == reloads + 1 and AzerothCapitalDB.sync and AzerothCapitalDB.sync.at == mock.now, "sync: saves and reloads")
	-- After the reload the app's data is still the old one: a moment later
	-- the addon says the new one is worth loading.
	mock.printed = {}
	mock.fire("PLAYER_LOGIN")
	check(ns.Session.syncReady == true and table.concat(mock.printed, " "):find("dati nuovi", 1, true) ~= nil, "then says when the app's new data is ready to load")
	check(table.concat(ns.Session.Steps(), " "):find("/ac sync", 1, true) ~= nil, "the Next step panel says it too")
	-- The second reload loaded data newer than the save: done.
	AzerothCapitalAppData.generated = mock.now + 20
	mock.printed = {}
	mock.fire("PLAYER_LOGIN")
	check(AzerothCapitalDB.sync == nil and ns.Session.syncReady == nil and table.concat(mock.printed, " "):find("aggiornati", 1, true) ~= nil, "new data loaded: the sync is over")
	AzerothCapitalAppData = saved
end

-- ------------------------------------------------------------ minimap
do
	local button = AzerothCapitalMinimapButton
	check(button ~= nil and button:IsShown(), "the logo on the minimap's edge")
	button.OnClick(button, "LeftButton")
	check(AzerothCapitalTerminal and AzerothCapitalTerminal:IsShown(), "a click opens the terminal")
	button.OnClick(button, "LeftButton")
	check(not AzerothCapitalTerminal:IsShown(), "another closes it")
	local panel = AzerothCapitalNextStep and AzerothCapitalNextStep:IsShown()
	button.OnClick(button, "RightButton")
	check((AzerothCapitalNextStep and AzerothCapitalNextStep:IsShown()) ~= panel, "a right click shows or hides the Next step panel")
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
		local buy = line(lines, "Compra 1 materiali")
		check(buy and tip(buy):find("30× Peacebloom  ≤ " .. ns.Money(110), 1, true) ~= nil, "what is still to buy, with its ceiling: " .. tip(buy))
		local craft = line(lines, "5× Minor Healing Potion")
		check(craft and craft[2]:find("mancano 1 materiali", 1, true) ~= nil, "a craft the bags cannot make says how many materials are short: " .. tostring(craft and craft[2]))
		check(tip(craft):find("Peacebloom: ne servono 5, nelle borse 0 (nella lista d'acquisto, ≤ " .. ns.Money(110) .. ")", 1, true) ~= nil, "and which, and where it comes from: " .. tip(craft))
		check(tip(craft):find("Silverleaf", 1, true) == nil, "what the bags hold is not listed as missing")
		T.Select("today")
		craft[5]()
		check(T.tab == "production", "a click on a craft leads to Production")
		local row = T.panes.production.crafts.rows[1]
		check(row.left:GetText() == "5× Minor Healing Potion" and row.right:GetText():find("mancano 1 materiali", 1, true) ~= nil and row.right:GetText():find("+" .. ns.Money(300), 1, true) ~= nil,
			"Production says the same of the craft, beside its profit: " .. tostring(row.right:GetText()))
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
		local sell = line(lines, "Vendi: 1 oggetti")
		check(sell and tip(sell):find("7× Silverleaf a " .. ns.Money(60) .. " (mai sotto " .. ns.Money(40) .. ")", 1, true) ~= nil, "what to post and at what price: " .. tip(sell))
		sell[5]()
		check(T.tab == "sell", "a click on Sell leads to the Sell tab")
		-- The bank counts: what is there is said to be there.
		local bags = C_Item.GetItemCount
		C_Item.GetItemCount = function(id, bank) if id == 2447 then return bank and 40 or 0 end return bags(id, bank) end
		local missing = T.Missing(2330, 5)
		check(#missing == 1 and missing[1].i == 2447 and missing[1].need == 5 and missing[1].have == 0 and missing[1].bank == 40 and missing[1].buy == 110, "what a craft lacks: needed, held, in the bank, on the list")
		check(tip(line(T.CycleLines(), "5× Minor Healing Potion")):find("(in banca (40))", 1, true) ~= nil, "materials in the bank are said to be in the bank")
		C_Item.GetItemCount = function(id) return 50 end
		local ready = line(T.CycleLines(), "5× Minor Healing Potion")
		check(#T.Missing(2330, 5) == 0 and ready[2]:find("pronti", 1, true) ~= nil, "with the materials in the bags the craft is ready")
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
		-- On the tab: after the plan's rows, the trades between houses below.
		local pane = T.panes.today
		local cycleRows = #T.CycleLines()
		local top, rows, carryTop, carryRows = T.TodayLayout(cycleRows, 3)
		check(pane.reset.title:IsShown() and pane.reset.y == top and pane.reset.max == rows and pane.carry.y == carryTop and pane.carry.max == carryRows, "the block sits after the plan's rows: " .. tostring(pane.reset.y) .. " " .. tostring(top))
		check(strip(pane.reset.title:GetText()) == "SCORTE PER IL RESET · MER 16 DIC, 04:00 UTC" and pane.reset.rows[2].left:GetText() == "40× Minor Healing Potion" and pane.reset.rows[2].tip and pane.reset.rows[2].item == 118,
			"the tab shows it, titled with the reset: " .. tostring(pane.reset.title:GetText()))
		check(top == -8 - 20 - cycleRows * 20 - 8 and top - 20 - rows * 20 - 8 == carryTop, "one block after the other")
		local a, b, c, d = T.TodayLayout(8, 3)
		check(a == -196 and b == 3 and c == -284 and d == 4, "eight rows of plan: the stock's three rows and four of trades fit")
		a, b, c, d = T.TodayLayout(11, 9)
		check(a == -256 and b == 2 and c == -324 and d == 2, "a full plan: two of each, within the pane")
		a, b, c, d = T.TodayLayout(5, 0)
		check(a == nil and b == 0 and c == -262 and d == 4, "no stock: the trades where they always were")
		-- Folded, the bar is as before: today's number only.
		T.SetMini(true)
		check(not tostring(T.frame.miniText:GetText()):find("reset", 1, true) and not pane:IsShown(), "the folded terminal is unchanged")
		T.SetMini(false)
		-- Nothing to prepare: no block, the trades back in their place.
		AzerothCapitalAppData.reset = { head = "Per il reset: niente da preparare", lines = {} }
		check(#T.ResetLines() == 0, "nothing to prepare: no rows")
		AzerothCapitalAppData.reset = nil
		T.Select("today")
		check(not pane.reset.title:IsShown() and not pane.reset.rows[1]:IsShown() and pane.carry.y == -262 and pane.carry.max == 4 and pane.carry.title:IsShown(), "hidden when there is nothing")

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
		check(#paths == 1 and paths[1][1]:find("Alchimia 62 · Minor Healing Potion", 1, true) ~= nil and paths[1][2]:find("×", 1, true) ~= nil, "a profession with a path: where it stands and the next recipe: " .. tostring(paths[1] and paths[1][1]))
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
		T.Select("today")
		local pane = T.panes.today
		check(pane.carry.rows[1].item == 8831 and pane.carry.rows[1].tip ~= nil and pane.paths.rows[1].click ~= nil and pane.cycle.rows[1].tip ~= nil, "the Today tab shows them, with their tooltips and clicks")
		pane.paths.rows[1]:Click()
		check(T.tab == "production", "a click on a path leads to Production")
		AzerothCapitalAppData.carry, AzerothCapitalAppData.leveling, char.professions = nil, nil, professions
		T.Select("today")
		check(not pane.carry.rows[1].item and not pane.carry.rows[1].tip and not pane.carry.rows[1].click, "an empty block says so and does nothing")
	end
	AzerothCapitalAppData = nil
	T.Select("today")
	check(T.panes.today.carry.rows[1].left:GetText():find("Blackwater", 1, true) ~= nil, "without the app Today says how its own trades between houses come")
	check(T.Footer():find("Nessun dato", 1, true) ~= nil or T.Footer():find("Senza app: prezzi dalla tua scansione", 1, true) ~= nil, "without the app: how to get data, or where the prices come from")
	AzerothCapitalAppData = saved
	check(not T.Toggle() and not AzerothCapitalTerminal:IsShown(), "toggled closed")
	check(#ns.MissingFiles() == 0, "every file loaded, the terminal's included")
	C_Item.GetItemCount = count
end

check(#mock.violations == 0, "restricted calls only in clicks, one per click: " .. table.concat(mock.violations, "; "))

io.write(string.format("auction panel tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
