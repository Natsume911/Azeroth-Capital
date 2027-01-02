-- Tests of the sell side at the auction house (NativeAuction.lua), against
-- the simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_sellside.lua
--
--   the quantity    the sell list's quantity goes in the game's sell
--                   window when the slot's stack is larger, never more,
--                   and a number changed after stays; a plan in several
--                   stacks is posted stack after stack;
--   a refused item  one the game does not take is said, never counted;
--   Auctionator     on its Selling or Cancelling tab the key switches
--                   nothing: it says the next thing to sell;
--   keep            «Non proporlo più» and /ac keep: never offered again;
--   the held price  off for one item, from the line that says why;
--   your posts      your last posts of the item and how they ended, on
--                   the price check line's hover.
--
-- The mock fails any restricted call (buy, post, cancel) made outside a
-- click: the addon never posts, the game's Post button does.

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
local function joined(t) return table.concat(t or {}, " / ") end
local function lastFlash() return mock.onScreen[#mock.onScreen] or "" end
-- A click of the player's on a button of the game's own window.
local function click(f)
	local b = mock.widget()
	b.OnClick = f
	b:Click()
end

-- Potions, and a mana potion the auction house will not take.
local MINOR, LESSER, HEALING, MANA = 118, 858, 929, 3385
mock.itemInfo[MINOR] = { "Minor Healing Potion", 1, 5, 0, 1, 5, 0, 1, 0 }
mock.itemInfo[LESSER] = { "Lesser Healing Potion", 1, 15, 0, 3, 25, 0, 1, 0 }
mock.itemInfo[HEALING] = { "Healing Potion", 1, 25, 0, 12, 100, 0, 1, 0 }
mock.itemInfo[MANA] = { "Lesser Mana Potion", 1, 15, 0, 3, 30, 0, 1, 0 }
for _, id in ipairs({ MINOR, LESSER, HEALING, MANA }) do
	mock.cachedItems[id] = true
	mock.commodities[id] = true
end
local NAMES = { [MINOR] = "Minor Healing Potion", [LESSER] = "Lesser Healing Potion", [HEALING] = "Healing Potion", [MANA] = "Lesser Mana Potion", [2447] = "Peacebloom" }
C_Item.GetItemNameByID = function(id) return NAMES[id] end

-- The bags: the plan's 10 Minor from a stack of 20, its 60 Healing in
-- three stacks of 20.
local function fillBags()
	mock.containers = {
		[0] = { { itemID = MINOR, stackCount = 20 }, { itemID = HEALING, stackCount = 20 }, { itemID = HEALING, stackCount = 20 },
			{ itemID = HEALING, stackCount = 20 }, { itemID = LESSER, stackCount = 8 } },
		[1] = { { itemID = MANA, stackCount = 5 } },
	}
end
fillBags()

AzerothCapitalDB = nil
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
local A, S, G = ns.NativeAuction, ns.Scan, ns.Guard

local ah = mock.installBlizzardFrames()
ah:Show()
mock.fire("ADDON_LOADED", "Blizzard_AuctionHouseUI")
mock.fire("AUCTION_HOUSE_SHOW")

AzerothCapitalAppData = {
	version = 3, generated = mock.now - 600, market = S.Market(),
	prices = { [MINOR] = { 400, 420, 300 }, [LESSER] = { 900, 950, 300 }, [HEALING] = { 3000, 3100, 300 }, [MANA] = { 2000, 2100, 300 } },
	shopping = {}, deals = {}, carry = {}, crafts = {}, routes = {}, notices = {},
	posts = {
		{ i = MINOR, n = 10, min = 300, normal = 400, max = 600, name = "Minor Healing Potion" },
		{ i = LESSER, n = 8, min = 700, normal = 900, max = 1300, name = "Lesser Healing Potion" },
		{ i = HEALING, n = 60, min = 2500, normal = 3000, max = 4500, name = "Healing Potion" },
		{ i = MANA, n = 5, min = 1500, normal = 2000, max = 3000, name = "Lesser Mana Potion" },
	},
}
ns.Touch()

-- The price check lines' hover is watched after their own (HookScript):
-- what the hooks put on them is kept here.
local hooks = {}
for _, a in ipairs(G.adapters) do
	if a.line then rawset(a.line, "HookScript", function(self, name, fn) hooks[self] = hooks[self] or {} hooks[self][name] = fn end) end
end

local function sellFrame()
	for _, f in ipairs({ ah.CommoditiesSellFrame, ah.ItemSellFrame }) do
		if rawget(f, "location") then return f end
	end
	return nil
end
local function inWindow()
	local f = sellFrame()
	local loc = f and f.location
	local info = loc and C_Container.GetContainerItemInfo(loc.bag, loc.slot)
	return info and info.itemID, f
end
-- The player's Post click: the game posts the window's units, takes them
-- from the bags and empties its sell window.
local function post()
	local id, f = inWindow()
	click(function() C_AuctionHouse.PostCommodity(f.location, 3, f.qty, f.PriceInput.amount) end)
	-- (From the slot put in first, then from the other stacks.)
	local left = f.qty
	local function take(bag, slot)
		local e = mock.containers[bag][slot]
		local n = math.min(left, e.stackCount)
		e.stackCount, left = e.stackCount - n, left - n
		if e.stackCount <= 0 then table.remove(mock.containers[bag], slot) end
	end
	take(f.location.bag, f.location.slot)
	for _, bag in ipairs({ 0, 1 }) do
		for slot = #mock.containers[bag], 1, -1 do
			if left > 0 and mock.containers[bag][slot].itemID == id then take(bag, slot) end
		end
	end
	f.location = nil
	return id
end
-- A new visit, the bags full again, the sell window empty, on the game's
-- sell view. `keep`: the record of your posts kept; else emptied, so each
-- case starts from the whole plan (what was posted since the plan counts
-- at every visit: AuctionQueue.lua Q.PostList).
local function newVisit(keep)
	if not keep then
		local c = ns.Char()
		c.posts, c.ends = {}, {}
		ns.Auctions.sent = {}
	end
	fillBags()
	mock.fire("AUCTION_HOUSE_CLOSED")
	mock.fire("AUCTION_HOUSE_SHOW")
	ah.CommoditiesSellFrame.location, ah.ItemSellFrame.location = nil, nil
	ah.CommoditiesSellFrame.shown, ah.ItemSellFrame.shown = false, false
	ah.displayMode = "CommoditiesSell"
	A.lastSell = nil
	mock.onScreen, mock.calls, mock.violations = {}, {}, {}
end

-- ------------------------------------------------------------ the quantity
-- The game puts the slot's whole stack in its sell window: the plan's
-- number goes in its place, fewer than the stack or, from every stack of
-- the bags, more; one the player changed after stays.
do
	newVisit()
	check(A.PlanQuantity(MINOR) == 10 and A.PlanQuantity(HEALING) == 60, "the sell list's quantities: 10 and 60")
	-- (The step's button, before and after: with it there already only the
	-- game's own is left, and the step says its name instead of asking again.)
	ah.CommoditiesSellFrame.PostButton.GetText = function() return "Crea asta" end
	local b = A.SellButton(MINOR)
	check(b.enabled and b.kind == "action" and b.label == "Mettilo nella finestra di vendita", "not in the window yet: " .. tostring(b.label))
	check(A.SellButton().kind == "key" and A.SellButton().enabled, "the list's own step: what comes next goes in")
	check(A.PutToSell(MINOR) == true, "the Minor potions go in the sell window")
	b = A.SellButton(MINOR)
	check(b.enabled == false and b.label == "Ora premi «Crea asta»", "in it: the game's own button is named: " .. tostring(b.label))
	check(A.SellButton(HEALING).enabled, "another good: its turn, when the player says so")
	check(A.SellButton().enabled == false, "the list's own step: one of it is there")
	local text = ah.CommoditiesSellFrame.PostButton.GetText
	ah.CommoditiesSellFrame.PostButton.GetText = nil
	check(A.SellButton(MINOR).label == "Ora premi «Crea asta»", "a client that does not say its button's name")
	ah.CommoditiesSellFrame.PostButton.GetText = text
	local id, f = inWindow()
	check(id == MINOR and f.qty == 10, "the plan's 10, not the slot's 20: " .. tostring(f and f.qty))
	check(f.PriceInput.amount > 0 and A.Added(f).written and A.Added(f).written.price == f.PriceInput.amount, "with the price written")
	-- The player makes it 15; the game's search answers: the price may
	-- follow it, the quantity stays the player's.
	f.qty = 15
	mock.commodityResults[MINOR] = { { itemID = MINOR, unitPrice = 380, quantity = 40, numOwnerItems = 0 } }
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", MINOR)
	check(f.qty == 15, "a number changed after stays: " .. tostring(f.qty))
	mock.commodityResults[MINOR] = nil
	f.location = nil
	-- 60 to post in three stacks of 20: one post for all of them.
	check(A.PutToSell(HEALING) == true and inWindow() == HEALING and ah.CommoditiesSellFrame.qty == 60, "a plan of three stacks: the 60 in one post: " .. tostring(ah.CommoditiesSellFrame.qty))
	ah.CommoditiesSellFrame.location = nil
	-- One stack mailed away: the 40 there are, not the plan's 60.
	mock.containers[0][4].stackCount = 5
	ns.HeldMoved()
	A.PutToSell(HEALING)
	check(ah.CommoditiesSellFrame.qty == 45, "never more than the bags hold: " .. tostring(ah.CommoditiesSellFrame.qty))
	mock.containers[0][4].stackCount = 20
	ns.HeldMoved()
	ah.CommoditiesSellFrame.location = nil
	-- What is not on the sell list: the game's own number, never raised.
	local kept = A.PlanQuantity
	A.PlanQuantity = function() return nil end
	A.PutToSell(HEALING)
	check(ah.CommoditiesSellFrame.qty == 20, "not on the sell list: the game's 20 stays: " .. tostring(ah.CommoditiesSellFrame.qty))
	A.PlanQuantity = kept
	ah.CommoditiesSellFrame.location = nil
	-- A client that does not say its most: the stack, as before.
	local most = ah.CommoditiesSellFrame.GetMaxQuantity
	ah.CommoditiesSellFrame.GetMaxQuantity = function() return nil end
	A.PutToSell(HEALING)
	check(ah.CommoditiesSellFrame.qty == 20, "the most not said: the stack put in: " .. tostring(ah.CommoditiesSellFrame.qty))
	ah.CommoditiesSellFrame.GetMaxQuantity = most
	ah.CommoditiesSellFrame.location = nil
	-- The gold pays the deposit of 7 of the 60: 7 are written, not a post
	-- the game would refuse.
	local gold, whole = GetMoney, ns.Guard.Deposit
	function ns.Guard.Deposit(_, n) return n * 10 end
	GetMoney = function() return 79 end
	A.PutToSell(HEALING)
	check(ah.CommoditiesSellFrame.qty == 7, "as many as the gold pays the deposit of: " .. tostring(ah.CommoditiesSellFrame.qty))
	GetMoney, ns.Guard.Deposit = gold, whole
	ah.CommoditiesSellFrame.location = nil
	-- The guard off: nothing written, the quantity either.
	AzerothCapitalDB.settings.guard = false
	A.PutToSell(MINOR)
	check(ah.CommoditiesSellFrame.qty == 20, "the price check off: the game's quantity as it is")
	AzerothCapitalDB.settings.guard = nil
	ah.CommoditiesSellFrame.location = nil
	check(#mock.violations == 0 and #mock.calls == 0, "nothing posted by the addon")
end

-- ---------------------------------------------------- 60 in three stacks
-- One click posts the 60. The player who posts a stack at a time finds the
-- rest in the window after each, until the 60 are up; then the next item.
do
	newVisit()
	A.Next()
	post()
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9099)
	check(#mock.calls == 1 and mock.calls[1][4] == 60 and A.posted[HEALING] and A.PlanQuantity(HEALING) == nil and inWindow() ~= HEALING, "one click: the 60 up, on to the next item: " .. tostring(mock.calls[1][4]))
	newVisit()
	local posts = A.Posts()
	check(posts[1].i == HEALING, "the Healing potions first: the most gold")
	check(A.Next() == "sell" and inWindow() == HEALING, "the key puts them in")
	ah.CommoditiesSellFrame.qty = 20
	post()
	check(#mock.calls == 1 and mock.calls[1][1] == "PostCommodity" and mock.calls[1][4] == 20 and #mock.violations == 0, "the player's click posted a stack of 20")
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9101)
	check(not A.posted[HEALING] and A.PlanQuantity(HEALING) == 40 and inWindow() == HEALING, "20 of 60 up: not done, the next stack goes in: " .. tostring(A.PlanQuantity(HEALING)))
	check(ah.CommoditiesSellFrame.qty == 40, "the 40 left, in one post: " .. tostring(ah.CommoditiesSellFrame.qty))
	ah.CommoditiesSellFrame.qty = 20
	post()
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9102)
	check(A.PlanQuantity(HEALING) == 20 and inWindow() == HEALING and ah.CommoditiesSellFrame.qty == 20, "40 up: the last 20 go in")
	post()
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9103)
	local id = inWindow()
	check(A.posted[HEALING] and id ~= nil and id ~= HEALING, "the 60 up: on to the next item: " .. tostring(id))
	check(#mock.calls == 3 and #mock.violations == 0, "three posts, each the player's click")
	-- The next visit: the 60 posted since the plan stay up, never offered
	-- again.
	newVisit(true)
	check(A.PlanQuantity(HEALING) == nil and A.SellNow()[HEALING] == nil, "the next visit: the 60 posted, not offered again")
	-- The same post confirmed twice (the game's multisell): counted once.
	newVisit()
	A.PutToSell(HEALING)
	ah.CommoditiesSellFrame.qty = 20
	post()
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9111)
	ah.CommoditiesSellFrame.location = nil
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9112)
	check(A.PlanQuantity(HEALING) == 40 and not A.posted[HEALING], "one post confirmed twice is counted once: " .. tostring(A.PlanQuantity(HEALING)))
	-- Posted, not confirmed yet: the sell list counts it already (the plan's
	-- 10 of a stack of 20: the other 10 stay in the bags); refused, it is
	-- back on the list.
	newVisit()
	A.PutToSell(MINOR)
	post()
	check(A.PlanQuantity(MINOR) == nil and #ns.Auctions.sent == 1, "sent, waiting for the game: nothing left of the 10: " .. tostring(A.PlanQuantity(MINOR)))
	mock.fire("AUCTION_HOUSE_SHOW_ERROR")
	check(A.PlanQuantity(MINOR) == 10 and #ns.Auctions.sent == 0, "refused: the 10 to post again: " .. tostring(A.PlanQuantity(MINOR)))
	-- The player posts fewer than the plan's from a single stack: the rest
	-- stays on the list.
	newVisit()
	A.PutToSell(MINOR)
	ah.CommoditiesSellFrame.qty = 4
	post()
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9121)
	check(not A.posted[MINOR] and A.PlanQuantity(MINOR) == 6, "4 of the plan's 10 posted: 6 left")
end

-- ------------------------------------------------------ an item refused
-- The game does not take an item (IsSellItemValid, asked without its own
-- error): said in one line, the window left empty, the step not counted;
-- the next press moves on.
do
	newVisit()
	local asked = {}
	local refused = { [MANA] = true }
	local function itemAt(loc)
		local bag = mock.containers[loc.bag]
		return bag and bag[loc.slot] and bag[loc.slot].itemID
	end
	C_AuctionHouse.IsSellItemValid = function(loc, displayError)
		asked[#asked + 1] = displayError
		return not refused[itemAt(loc)]
	end
	-- The game's own SetPostItem refuses it as well.
	local set = ah.SetPostItem
	ah.SetPostItem = function(self, loc) if C_AuctionHouse.IsSellItemValid(loc, true) then return set(self, loc) end end
	local ok, why = A.PutToSell(MANA)
	check(ok == false and inWindow() == nil and asked[1] == false, "refused: false, the window empty, the game's own error not asked for")
	check(has(why, "La casa d'aste non accetta «Lesser Mana Potion»") and lastFlash() == why, "and why, in one line: " .. tostring(why))
	-- Today's «Vendi» counts nothing.
	local act = ns.Home.Action({ kind = "sell", item = MANA })
	check(act and act.run() == false, "Today's sell button: not done")
	-- The key: the refused one said, not counted; the next press goes on.
	local posts = A.Posts()
	local before
	for k, e in ipairs(posts) do if e.i == MANA then before = posts[k - 1] end end
	A.lastSell = before and before.i or nil
	mock.onScreen = {}
	check(A.Next() == "said" and inWindow() == nil and has(lastFlash(), "Lesser Mana Potion"), "the key on a refused item: said, not «sell»: " .. lastFlash())
	local did = A.Next()
	check(did == "sell" and inWindow() ~= nil and inWindow() ~= MANA, "the next press: the one after it goes in")
	ah.CommoditiesSellFrame.location = nil
	-- An item whose data the client has not loaded yet.
	refused[MANA] = nil
	local status = C_AuctionHouse.GetItemCommodityStatus
	C_AuctionHouse.GetItemCommodityStatus = function(loc) if itemAt(loc) == MANA then return 0 end return status(loc) end
	ok, why = A.PutToSell(MANA)
	check(ok == false and has(why, "non ha ancora caricato «Lesser Mana Potion»") and inWindow() == nil, "not loaded yet: said: " .. tostring(why))
	C_AuctionHouse.GetItemCommodityStatus = status
	-- A sale of several still under way.
	AuctionHouseMultisellProgressFrame = mock.widget()
	ok, why = A.PutToSell(MANA)
	check(ok == false and has(why, "aspetta che finisca"), "the game still posting several: wait: " .. tostring(why))
	AuctionHouseMultisellProgressFrame = nil
	-- Taken by the check, left empty by the game all the same.
	ah.SetPostItem = function() end
	ok, why = A.PutToSell(MANA)
	check(ok == false and has(why, "non ha messo «Lesser Mana Potion» nella finestra di vendita"), "the window left empty: said: " .. tostring(why))
	ah.SetPostItem = set
	C_AuctionHouse.IsSellItemValid = nil
	check(A.PutToSell(MANA) == true and inWindow() == MANA, "a client without the check: as before")
	ns.SetLanguage("en")
	ah.CommoditiesSellFrame.location = nil
	C_AuctionHouse.IsSellItemValid = function() return false end
	ok, why = A.PutToSell(MANA)
	check(why == "The auction house does not take “Lesser Mana Potion”: it stays in your bags.", "in English: " .. tostring(why))
	ns.SetLanguage("it")
	C_AuctionHouse.IsSellItemValid = nil
	check(#mock.violations == 0, "never a restricted call outside a click")
end

-- ------------------------------------------- on Auctionator's tabs
-- On Auctionator's Selling or Cancelling tab the key switches no tab and
-- puts nothing in the game's window: it says the next item to sell, how
-- many, at what price, and how it goes in Auctionator's sale box.
do
	newVisit()
	local asked = {}
	Auctionator = { API = { v1 = {
		ConvertToSearchString = function(_, t) return '"' .. t.searchString .. '"' end,
		CreateShoppingList = function() end,
		MultiSearchAdvanced = function(_, terms) asked[#asked + 1] = terms end,
	} } }
	mock.addons.Auctionator = true
	local function tab(on)
		local f = mock.widget()
		f.on = on
		f.IsVisible = function(self) return self.on end
		return f
	end
	AuctionatorSellingFrame, AuctionatorCancellingFrame, AuctionatorShoppingFrame = tab(true), tab(false), tab(false)
	-- Its tabs leave the game's window without a display mode.
	ah.displayMode = nil
	check(A.AuctionatorTab() == "selling" and A.Side() == "buy", "Auctionator's Selling tab: the game's side reads «buy»")
	local n = A.PlanQuantity(HEALING)
	local price = G.SellPrice(HEALING, n).price
	mock.printed = {}
	check(A.Next() == "said" and rawget(ah, "displayMode") == nil and inWindow() == nil and #asked == 0, "the key stays on Auctionator's tab: no tab switched, no search, the game's window empty")
	local said = joined(mock.printed) .. " " .. lastFlash()
	check(has(said, "Prossimo: 60 × Healing Potion a " .. ns.Coins(price) .. " l'uno. Alt+clic nella borsa (angolo verde 1) e lo metti in vendita con Auctionator."),
		"it says the next item, how many, our price and how: " .. said)
	-- Pressed again: the one after it.
	A.Next()
	check(has(lastFlash(), "Lesser Mana Potion"), "pressed again: the next one: " .. lastFlash())
	-- What Auctionator's sale box holds: the one after it.
	AuctionatorSellingFrame.SaleItemFrame = { itemInfo = { itemKey = { itemID = HEALING } } }
	A.lastSaid = nil
	A.Next()
	check(has(lastFlash(), "Lesser Mana Potion"), "the box holds the Healing potions: the one after them: " .. lastFlash())
	AuctionatorSellingFrame.SaleItemFrame = nil
	-- A post made in Auctionator's tab (the game's post function, called
	-- inside the player's click) is never offered again.
	click(function() C_AuctionHouse.PostCommodity({ bag = 0, slot = 2 }, 3, 60, price) end)
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9201)
	A.lastSaid = nil
	A.Next()
	check(A.posted[HEALING] and not has(lastFlash(), "Healing Potion a") and rawget(ah, "displayMode") == nil, "posted there: the next one is said, the window left alone: " .. lastFlash())
	-- The Cancelling tab: the same.
	AuctionatorSellingFrame.on, AuctionatorCancellingFrame.on = false, true
	check(A.AuctionatorTab() == "cancelling" and A.Next() == "said" and rawget(ah, "displayMode") == nil and inWindow() == nil, "Auctionator's Cancelling tab: said, nothing switched")
	-- In English.
	ns.SetLanguage("en")
	A.lastSaid = nil
	mock.printed = {}
	A.Next()
	said = joined(mock.printed) .. " " .. lastFlash()
	check(has(said, "Next: 5 × Lesser Mana Potion at ") and has(said, " each. Alt+click it in your bags (green corner ") and has(said, ") and post it with Auctionator."), "in English: " .. said)
	ns.SetLanguage("it")
	-- Its Shopping tab: the buy side, as before.
	AuctionatorCancellingFrame.on, AuctionatorShoppingFrame.on = false, true
	check(A.AuctionatorTab() == "shopping" and A.Next() ~= "said", "Auctionator's Shopping tab: the key as before")
	-- A release whose frames answer otherwise, or none: as before.
	AuctionatorShoppingFrame.on = false
	AuctionatorSellingFrame.IsVisible = function() error("not a frame") end
	local errors = #(AzerothCapitalDB.errors or {})
	check(A.AuctionatorTab() == nil and #(AzerothCapitalDB.errors or {}) == errors, "a frame that errs: no tab, no error")
	AuctionatorSellingFrame, AuctionatorCancellingFrame, AuctionatorShoppingFrame = nil, nil, nil
	check(A.AuctionatorTab() == nil, "no Auctionator frames: none")
	Auctionator, mock.addons.Auctionator = nil, nil
	check(#mock.violations == 0, "never a restricted call outside a click")
end

-- ------------------------------------------------------------------- keep
-- «Non proporlo più» under the price check line, for an item of the sell
-- list; a click keeps it: the sell list, the corners, the key never offer
-- it again, until /ac unkeep.
do
	newVisit()
	A.PutToSell(MINOR)
	local f = ah.CommoditiesSellFrame
	local link = A.KeepLink(f)
	check(link and link:IsShown() and link.text:GetText() == "Non proporlo più", "an item of the sell list: «Non proporlo più» under the line")
	GameTooltip = mock.newTooltip()
	link.OnEnter(link)
	check(has(joined(GameTooltip.lines), "/ac unkeep lo ripropone"), "its hover says what it does and how back: " .. joined(GameTooltip.lines))
	link:Click()
	local c = ns.Char()
	check(A.Kept(MINOR) and c.keep and c.keep[MINOR] == true and not link:IsShown(), "a click: kept, for this character, the link gone")
	check(has(lastFlash(), "«Minor Healing Potion» resta nelle borse: non te lo propongo più. /ac unkeep lo ripropone."), "and said: " .. lastFlash())
	for _, e in ipairs(A.Posts()) do check(e.i ~= MINOR, "never on the sell list again") end
	for _, e in ipairs(ns.Queue.PostList()) do check(e.i ~= MINOR, "nor on the queue's own sell list (AuctionQueue.lua Q.PostList)") end
	check(A.SellNow()[MINOR] == nil and A.PlanQuantity(MINOR) == nil, "no green corner, no quantity of the list")
	A.PaintBags()
	for _, fr in ipairs(mock.bagFrames) do
		for _, b in ipairs(fr.buttons) do
			local info = C_Container.GetContainerItemInfo(b.bag, b.slot)
			local added = A.Added(b)
			if info and info.itemID == MINOR then check(not (added.corner and added.corner:IsShown()), "its slot loses its corner") end
		end
	end
	-- The key never puts it in.
	f.location = nil
	local seen = {}
	for _ = 1, 6 do
		A.Next()
		local id = inWindow()
		if id then seen[id] = true end
		f.location = nil
	end
	check(not seen[MINOR] and seen[HEALING], "the key goes round the others, never it")
	-- Put in by the player: their choice, no link, the game's quantity.
	ah:SetPostItem({ bag = 0, slot = 1 })
	check(inWindow() == MINOR and not link:IsShown() and f.qty == 20, "put in by hand: no link, nothing lowered")
	f.location = nil
	-- /ac keep lists it, /ac unkeep offers it again.
	mock.printed = {}
	ns.Command("keep")
	check(has(joined(mock.printed), "Tieni, mai proposti per la vendita: Minor Healing Potion."), "/ac keep lists what you keep: " .. joined(mock.printed))
	mock.printed = {}
	ns.Command("unkeep Minor Healing Potion")
	check(not A.Kept(MINOR) and c.keep == nil and has(joined(mock.printed), "«Minor Healing Potion»: di nuovo proposto per la vendita"), "/ac unkeep offers it again: " .. joined(mock.printed))
	check(A.SellNow()[MINOR] ~= nil, "back on the sell list")
	mock.printed = {}
	ns.Command("unkeep Minor Healing Potion")
	check(has(joined(mock.printed), "non è tra quelli che tieni"), "not kept: said")
	mock.printed = {}
	ns.Command("keep")
	check(has(joined(mock.printed), "Non tieni niente"), "nothing kept: said")
	-- By link, and the Italian word.
	mock.printed = {}
	ns.Command("tieni " .. mock.link(LESSER))
	check(A.Kept(LESSER) and has(joined(mock.printed), "«Lesser Healing Potion»: lo tieni"), "/ac tieni <link>: kept: " .. joined(mock.printed))
	mock.printed = {}
	ns.Command("keep Nothing Such")
	check(has(joined(mock.printed), "Non trovo «Nothing Such»"), "a name not found: said")
	mock.printed = {}
	ns.Command("unkeep")
	check(has(joined(mock.printed), "/ac unkeep <oggetto"), "/ac unkeep alone: its usage")
	-- The Commands tab's button.
	check(ns.CommandTitle("keep") == "Tieni, non vendere" and ns.CommandTitle("tieni") == "Tieni, non vendere", "a button in the Commands tab")
	-- Without the app: the terminal's stock (the sell list then) leaves it out.
	local saved = AzerothCapitalAppData
	AzerothCapitalAppData = nil
	ns.db.scan = { at = mock.now - 600, market = S.Market(), listings = 10, items = {
		[LESSER] = { 900, 50, 1, 900, { 900, 50 } }, [HEALING] = { 3000, 50, 1, 3000, { 3000, 50 } } } }
	ns.Touch()
	local stock = {}
	for _, l in ipairs(ns.Terminal.LocalStock()) do stock[l.i] = true end
	check(stock[HEALING] and not stock[LESSER], "the terminal's stock: never what you keep")
	A.Keep(LESSER, false)
	stock = {}
	for _, l in ipairs(ns.Terminal.LocalStock()) do stock[l.i] = true end
	check(stock[LESSER], "offered again: back in the stock")
	AzerothCapitalAppData = saved
	ns.db.scan = nil
	ns.Touch()
end

-- ------------------------------------------------- your last posts, on hover
-- The price check line's hover ends with your last posts of the item at
-- this house and how they ended, from the record of your auctions.
do
	newVisit()
	local c = ns.Char()
	local now = mock.now
	c.posts = {
		"201:" .. LESSER .. ":8:900:" .. (now - 3 * 86400) .. ":24:120:0:::f",
		"202:" .. LESSER .. ":8:950:" .. (now - 2 * 86400) .. ":24:120:0:::f",
		"204:" .. LESSER .. ":8:1000:" .. (now - 7200) .. ":24:120:0:::n",
		"205:" .. LESSER .. ":8:960:" .. (now - 86400 * 1.5) .. ":8:120:0:::f",
		"203:" .. LESSER .. ":8:990:" .. (now - 3600) .. ":24:120:0:::f",
	}
	c.ends = {
		"201:" .. LESSER .. ":8:s:" .. (now - 3 * 86400 + 600) .. ":l",
		"202:" .. LESSER .. ":3:s:" .. (now - 2 * 86400 + 600) .. ":m",
		"202:" .. LESSER .. ":5:e:" .. (now - 86400) .. ":m",
		"205:" .. LESSER .. ":8:c:" .. (now - 86400) .. ":l",
	}
	local past = A.PastPosts(LESSER)
	check(#past == 3 and past[1].outcome == "open" and past[2].outcome == "cancelled" and past[3].outcome == "expired" and past[3].sold == 3,
		"the newest three at this house: on sale, cancelled, expired after 3 sold")
	local lines = A.PastPostLines(LESSER)
	check(lines[1] == "Le tue ultime aste di questo oggetto:" and lines[2] == "8 a " .. ns.Coins(990) .. ", 1 h fa: in vendita"
		and lines[3] == "8 a " .. ns.Coins(960) .. ", 36 h fa: annullato" and lines[4] == "8 a " .. ns.Coins(950) .. ", 2 g fa: scaduto (venduti 3)",
		"in words: " .. joined(lines))
	check(A.PastPosts(LESSER, 5)[4].outcome == "sold", "and before them, one sold")
	check(#A.PastPostLines(MANA) == 0, "an item never posted: nothing")
	-- On the line's hover, under the guard's own.
	A.PutToSell(LESSER)
	local f = ah.CommoditiesSellFrame
	local line = G.AdapterFor(f).line
	check(hooks[line] and hooks[line].OnEnter, "the price check line's hover is watched")
	check(A.HookGuardLine(f) == false, "once")
	GameTooltip = mock.newTooltip()
	GameTooltip:SetOwner(line)
	GameTooltip:AddLine("Prezzo giusto · in linea")
	hooks[line].OnEnter(line)
	local tip = joined(GameTooltip.lines)
	check(has(tip, "Prezzo giusto") and has(tip, "Le tue ultime aste di questo oggetto:") and has(tip, "2 g fa: scaduto (venduti 3)"), "the hover: the guard's lines, then your posts: " .. tip)
	-- Another tooltip shown meanwhile: left alone.
	GameTooltip = mock.newTooltip()
	GameTooltip:SetOwner(mock.widget())
	hooks[line].OnEnter(line)
	check(#GameTooltip.lines == 0, "a tooltip that is not the line's: nothing added")
	ns.SetLanguage("en")
	check(A.PastPostLines(LESSER)[4] == "8 at " .. ns.Coins(950) .. ", 2 d ago: expired (3 sold)", "in English: " .. tostring(A.PastPostLines(LESSER)[4]))
	ns.SetLanguage("it")
	f.location = nil
end

-- ------------------------- the held price, off for one item from its line
do
	AzerothCapitalAppData = nil
	fillBags()
	local day = math.floor(mock.now / 86400)
	local days = {}
	for k, p in ipairs({ 1000, 1010, 990, 1000, 1005, 1000 }) do days[k] = string.format("%d:%d:%d:100:20", day - 7 + k, p, p) end
	AzerothCapitalDB.history = { [S.Market()] = { items = { [LESSER] = table.concat(days, ";") }, scans = {} } }
	c = ns.Char()
	c.posts, c.ends = {}, {}
	mock.commodityResults[LESSER] = { { unitPrice = 500, quantity = 400, numOwnerItems = 0 }, { unitPrice = 520, quantity = 300, numOwnerItems = 0 } }
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", LESSER)
	mock.now = mock.now + 2
	ns.Touch()
	A.PutToSell(LESSER)
	local f = ah.CommoditiesSellFrame
	local adapter = G.AdapterFor(f)
	local line, link = adapter.line, adapter.line.follow
	check(f.PriceInput.amount == 900 and has(line.text:GetText(), "C'è chi svende") and not link:IsShown(), "the held price is written, and why: " .. tostring(line.text:GetText()))
	line:Click()
	check(f.PriceInput.amount == 499 and link:IsShown() and link.text:GetText() == "Per questo oggetto segui il mercato finché è così basso",
		"a click writes the market's price, and offers to remember it: " .. tostring(link.text:GetText()))
	GameTooltip = mock.newTooltip()
	link.OnEnter(link)
	check(has(joined(GameTooltip.lines), "finché non risale"), "its hover says for how long: " .. joined(GameTooltip.lines))
	check(not G.Following(LESSER), "nothing remembered without a click")
	link:Click()
	check(G.Following(LESSER) and f.PriceInput.amount == 499 and not has(line.text:GetText(), "C'è chi svende") and has(link.text:GetText(), "tieni di nuovo il prezzo"),
		"remembered: the line no longer argues, and the way back is there: " .. tostring(line.text:GetText()))
	-- Put in again later: the market's price at once.
	f.location, f.PriceInput.amount = nil, 0
	mock.now = mock.now + 2
	ns.Touch()
	A.PutToSell(LESSER)
	check(f.PriceInput.amount == 499 and link:IsShown(), "the next time it is written at once: " .. tostring(f.PriceInput.amount))
	link:Click()
	check(not G.Following(LESSER) and f.PriceInput.amount == 900 and has(line.text:GetText(), "C'è chi svende") and not link:IsShown(), "held again, with one click")
	check(#mock.violations == 0, "nothing posted")
	f.location = nil
end

check(#(AzerothCapitalDB.errors or {}) == 0, "no error recorded: " .. ((AzerothCapitalDB.errors or {})[1] and AzerothCapitalDB.errors[1].m or ""))

io.write(string.format("sell side tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
