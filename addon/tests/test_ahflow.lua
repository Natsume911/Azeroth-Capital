-- Tests of the auction house's flow learned from Auctionator (0.17),
-- against the simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_ahflow.lua
--
--   after a post   the next item of the sell order goes in the game's
--                  sell window, priced; the green corners say that order;
--   your auctions  the quiet check searches each item once, and once more
--                  when the answer came back empty and incomplete;
--   an item's page waits for the item's key instead of a search by name;
--   searches       the game's own results leave their lowest price, never
--                  over a newer full scan;
--   variants       gear with a random suffix priced as itself;
--   lists          Auctionator's lists no larger than what is on sale;
--   sales          your last sales in the tooltip.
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
-- A click of the player's on a button of the game's own window: the game's
-- post functions run inside it (a hardware event).
local function click(f)
	local b = mock.widget()
	b.OnClick = f
	b:Click()
end

-- An item's tooltip as the game draws it (Shift held or not).
local function tooltip(id, shift, link)
	local before = IsShiftKeyDown
	IsShiftKeyDown = function() return shift == true end
	local t = mock.newTooltip(link or mock.link(id))
	mock.tooltipHooks[1](t, { id = id })
	IsShiftKeyDown = before
	return t
end
local function lineWith(t, part)
	for _, l in ipairs(t.lines) do if has(l, part) then return l end end
	return nil
end

-- Potions and a sword: nothing a profession not read yet may need.
mock.itemInfo[118] = { "Minor Healing Potion", 1, 5, 0, 1, 5, 0, 1, 0 }
mock.itemInfo[858] = { "Lesser Healing Potion", 1, 15, 0, 3, 25, 0, 1, 0 }
mock.itemInfo[929] = { "Healing Potion", 1, 25, 0, 12, 100, 0, 1, 0 }
for _, id in ipairs({ 118, 858, 929, 15210 }) do mock.cachedItems[id] = true end
mock.commodities[858], mock.commodities[929] = true, true
mock.containers = {
	[0] = { { itemID = 118, stackCount = 10 }, { itemID = 858, stackCount = 8 }, { itemID = 929, stackCount = 5 } },
	[1] = { { itemID = 15210, stackCount = 1, bonus = { 1019 }, suffix = "of the Monkey" } },
}

AzerothCapitalDB = nil
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")
local A, Q, S, G = ns.NativeAuction, ns.Queue, ns.Scan, ns.Guard

local ah = mock.installBlizzardFrames()
ah:Show()
mock.fire("ADDON_LOADED", "Blizzard_AuctionHouseUI")
mock.fire("AUCTION_HOUSE_SHOW")

AzerothCapitalAppData = {
	version = 3, generated = mock.now - 600, market = S.Market(),
	prices = { [118] = { 400, 420, 300 }, [858] = { 900, 950, 300 }, [929] = { 3000, 3100, 300 } },
	shopping = {}, deals = {}, carry = {}, crafts = {}, routes = {}, notices = {},
	posts = {
		{ i = 118, n = 10, min = 300, normal = 400, max = 600, name = "Minor Healing Potion" },
		{ i = 858, n = 8, min = 700, normal = 900, max = 1300, name = "Lesser Healing Potion" },
		{ i = 929, n = 5, min = 2500, normal = 3000, max = 4500, name = "Healing Potion" },
	},
}
ns.Touch()
local saved0 = AzerothCapitalAppData

-- ------------------------------------------------- the green corners, numbered
do
	local posts = A.Posts()
	check(#posts == 3, "three posts: " .. #posts)
	local order = {}
	for k, e in ipairs(posts) do order[e.i] = k end
	A.PaintBags()
	local seen = 0
	for _, f in ipairs(mock.bagFrames) do
		for _, b in ipairs(f.buttons) do
			local added = A.Added(b)
			local info = C_Container.GetContainerItemInfo(b.bag, b.slot)
			if info and order[info.itemID] then
				seen = seen + 1
				check(added.corner and added.corner:IsShown() and added.number and added.number:GetText() == tostring(order[info.itemID]),
					"the corner of " .. info.itemID .. " says its place in the order: " .. tostring(added.number and added.number:GetText()))
			elseif added.corner then
				check(not added.corner:IsShown() and not added.number:IsShown(), "no corner, no number elsewhere")
			end
		end
	end
	check(seen == 3, "three corners numbered")
	check(A.SellNow()[posts[1].i] == 1 and A.SellNow()[posts[3].i] == 3, "the order the key posts them")
	-- The house closes: the corners and their numbers go.
	ah:Hide()
	A.PaintBags()
	for _, f in ipairs(mock.bagFrames) do
		for _, b in ipairs(f.buttons) do
			local added = A.Added(b)
			if added.corner then check(not added.corner:IsShown() and not added.number:IsShown(), "the house closed: no corner, no number") end
		end
	end
	ah:Show()
end

-- ---------------------------------------------------------- after a post
-- The game confirms a post (AUCTION_HOUSE_AUCTION_CREATED): the next item
-- of the order goes in the sell window, priced; posting stays the game's
-- button, inside the player's click.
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
-- The player's Post click: the game posts, then empties its sell window.
local function post()
	local id, f = inWindow()
	click(function() C_AuctionHouse.PostCommodity(f.location, 3, f.qty, f.PriceInput.amount) end)
	f.location = nil
	return id
end
do
	local posts = A.Posts()
	mock.calls, mock.violations, mock.onScreen = {}, {}, {}
	ah.ItemSellFrame.location, ah.CommoditiesSellFrame.location = nil, nil
	ah.displayMode = "CommoditiesSell"
	A.lastSell = nil
	check(A.Next() == "sell" and inWindow() == posts[1].i, "the key puts the first one in")
	local first = post()
	check(#mock.calls == 1 and mock.calls[1][1] == "PostCommodity" and #mock.violations == 0, "the player's click posted it")
	check(inWindow() == nil, "the game emptied its sell window")
	-- Before the game says the auction exists, nothing moves.
	check(inWindow() == nil and not A.posted[first], "nothing until the game confirms")
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9001)
	local id, f = inWindow()
	check(A.posted[first] and id == posts[2].i, "confirmed: the next of the order is in the sell window: " .. tostring(id))
	local s = f and G.SellPrice(posts[2].i, f.qty)
	check(s and f.PriceInput.amount == s.price and A.Added(f).written and A.Added(f).written.price == s.price, "with its price written: " .. tostring(f.PriceInput.amount))
	check(#mock.calls == 1 and #mock.violations == 0, "and nothing posted by the addon")
	post()
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9002)
	check(inWindow() == posts[3].i, "then the third")
	post()
	mock.onScreen = {}
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9003)
	check(inWindow() == nil, "nothing left: the window stays empty")
	check(has(mock.onScreen[#mock.onScreen], "Everything to sell today is up for sale"), "and it says so: " .. joined(mock.onScreen))
	check(#mock.calls == 3 and #mock.violations == 0, "three posts, all three the player's clicks")
end

-- What was posted is not offered again, this visit or the next: the
-- record of your posts (Auctions.lua) says it is on sale.
do
	check(#A.Posts() == 0 and next(A.SellNow()) == nil, "all three posted: nothing left to offer, no corner")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	ah.displayMode = "CommoditiesSell"
	check(#A.Posts() == 0 and A.Next() ~= "sell", "nor at the next visit: the key puts none of them in again")
	ns.Char().posts = {}
end

-- When it stays still: no confirmation, a confirmation with no post of the
-- player's, another view, a window that holds an item, writing off.
do
	local posts = A.Posts()
	A.posted, A.lastPost, A.served = {}, nil, nil
	ah.ItemSellFrame.location, ah.CommoditiesSellFrame.location = nil, nil
	ah.displayMode = "CommoditiesSell"
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9010)
	check(inWindow() == nil, "an auction created with no post of the player's (another addon's own): nothing moves")
	A.lastPost = { i = posts[1].i, at = mock.now - 60 }
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9011)
	check(inWindow() == nil, "a post a minute old: nothing moves")
	A.lastPost = { i = posts[1].i, at = mock.now }
	ah.displayMode = "Buy"
	ah.CommoditiesSellFrame.shown, ah.ItemSellFrame.shown = false, false
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9012)
	check(inWindow() == nil and select(2, A.AfterPost()) == "side", "the player went to the buy side: nothing moves")
	ah.displayMode = "CommoditiesSell"
	A.PutToSell(posts[3].i)
	local r, why = A.AfterPost()
	check(r == nil and why == "held" and inWindow() == posts[3].i, "the window holds an item: left as it is")
	ah.CommoditiesSellFrame.location = nil
	AzerothCapitalDB.settings.writeBoxes = false
	r, why = A.AfterPost()
	check(r == nil and why == "off" and inWindow() == nil, "writing in the game's windows off: nothing put in")
	AzerothCapitalDB.settings.writeBoxes = nil
	-- A multisell under way (the player posts the five as several): once
	-- the last one is created, the five are in the record and the next
	-- goes in.
	click(function() C_AuctionHouse.PostItem({ bag = 0, slot = 3 }, 3, 5, nil, 15000) end)
	AuctionHouseMultisellProgressFrame = mock.widget()
	r, why = A.AfterPost()
	check(r == nil and why == "busy", "the game still posts several: wait")
	AuctionHouseMultisellProgressFrame:Hide()
	mock.fire("AUCTION_MULTISELL_UPDATE", 3, 3)
	check(inWindow() == posts[2].i, "the last one of several created: the next goes in")
	AuctionHouseMultisellProgressFrame = nil
	check(#mock.violations == 0, "never a restricted call outside a click")
	-- A new visit: nothing posted yet.
	mock.fire("AUCTION_HOUSE_CLOSED")
	mock.fire("AUCTION_HOUSE_SHOW")
	check(next(A.posted) == nil and A.lastPost == nil, "a new visit starts the order again")
end

-- ----------------------------------- the plan's posts, less what is on sale
-- Each line of the plan's posts is what it says less the units posted of
-- it since the plan was made, at this house, on sale or sold (an auction
-- that expired or was cancelled gave its units back): the list, the key
-- and the corners. Without the app: a day's sales less what is on sale.
do
	local c = ns.Char()
	c.posts, c.ends = {}, {}
	local function need(id)
		for _, e in ipairs(Q.PostList()) do if e.i == id then return e.need end end
		return 0
	end
	check(need(118) == 10, "the plan: 10 Minor Healing Potions")
	mock.now = mock.now + 10
	ah.ItemSellFrame.location, ah.CommoditiesSellFrame.location = nil, nil
	click(function() C_AuctionHouse.PostCommodity({ bag = 0, slot = 1 }, 3, 4, 400) end)
	check(need(118) == 10, "a post the game has not confirmed yet: not counted")
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9201)
	ah.ItemSellFrame.location, ah.CommoditiesSellFrame.location = nil, nil
	check(need(118) == 6, "four posted: six left to offer: " .. need(118))
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	check(need(118) == 6, "the next visit too")
	c.posts[#c.posts + 1] = "9200:118:3:400:" .. (AzerothCapitalAppData.generated - 60) .. ":24:0::::f"
	check(need(118) == 6, "a post from before the plan: the plan knew it")
	c.posts[#c.posts + 1] = "9202:118:2:400:" .. mock.now .. ":24:0::::n"
	check(need(118) == 6, "a post at Blackwater: not this house's")
	c.ends = { "9201:118:4:e:" .. mock.now .. ":m" }
	check(need(118) == 10, "the auction expired: its units to post again")
	c.ends = { "9201:118:4:s:" .. mock.now .. ":l" }
	check(need(118) == 6, "sold: they count")
	c.posts[#c.posts + 1] = "9203:118:6:400:" .. mock.now .. ":24:0::::f"
	check(need(118) == 0 and A.SellNow()[118] == nil, "all ten posted: off the list and the corners")
	local generated = AzerothCapitalAppData.generated
	AzerothCapitalAppData.generated = mock.now + 1
	mock.now = mock.now + 10
	check(need(118) == 10, "a plan made after them: its own count")
	AzerothCapitalAppData.generated = generated
	-- Without the app: no more than a day's sales on sale.
	AzerothCapitalAppData = nil
	ns.Touch()
	local ask = G.Ask
	G.Ask = function(id, ctx) if id == 858 then return 900, 900, 5, "scan" end return ask(id, ctx) end
	c.posts, c.ends = {}, {}
	local own = need(858)
	c.posts = { "9301:858:3:900:" .. mock.now .. ":24:0::::f" }
	check(own == 5 and need(858) == 2, "without the app: five a day, three on sale, two to post: " .. own .. " " .. need(858))
	c.ends = { "9301:858:3:s:" .. mock.now .. ":l" }
	check(need(858) == 5, "sold: a day's sales again")
	G.Ask = ask
	AzerothCapitalAppData = saved0
	c.posts, c.ends = {}, {}
	ns.Touch()
end

-- ----------------------------------------- the quiet check of your auctions
-- One search an item, however many auctions of it: six auctions of three
-- items, three searches. An answer that came back empty while the client
-- says it is not whole is asked once more, never twice.
do
	mock.owned = {
		{ auctionID = 11, itemKey = { itemID = 118 }, quantity = 5, buyoutAmount = 450, status = 0 },
		{ auctionID = 12, itemKey = { itemID = 118 }, quantity = 5, buyoutAmount = 460, status = 0 },
		{ auctionID = 13, itemKey = { itemID = 118 }, quantity = 5, buyoutAmount = 470, status = 0 },
		{ auctionID = 14, itemKey = { itemID = 858 }, quantity = 4, buyoutAmount = 950, status = 0 },
		{ auctionID = 15, itemKey = { itemID = 15210, itemLevel = 20 }, quantity = 1, buyoutAmount = 9000, status = 0 },
		{ auctionID = 16, itemKey = { itemID = 15210, itemLevel = 20 }, quantity = 1, buyoutAmount = 9500, status = 0 },
	}
	local partial = {}
	C_AuctionHouse.HasFullCommoditySearchResults = function(id) return not partial[id] end
	C_AuctionHouse.HasFullItemSearchResults = function(key) return not partial[key.itemID] end
	mock.searches = {}
	check(A.CheckOwned() and #Q.entries == 6 and #mock.searches == 1 and mock.searches[1] == 118, "the check starts with the first item")
	mock.commodityResults[118] = {
		{ itemID = 118, unitPrice = 400, quantity = 10, numOwnerItems = 0 },
		{ itemID = 118, unitPrice = 450, quantity = 15, numOwnerItems = 15 },
	}
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 118)
	check(Q.entries[1].results and Q.entries[2].results and Q.entries[3].results, "one answer serves the three auctions of the item")
	check(Q.entries[2].undercut and Q.entries[3].undercut and Q.entries[3].competitor == 400, "each judged on it: undercut at 4s")
	check(#mock.searches == 2 and mock.searches[2] == 858, "the next search is the next item, not the same one again: " .. table.concat(mock.searches, ","))
	-- Empty and not whole: once more.
	partial[858] = true
	mock.commodityResults[858] = {}
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 858)
	check(#mock.searches == 3 and mock.searches[3] == 858 and Q.entries[4].results == nil and Q.Searching(), "an empty answer the client says is not whole: asked once more")
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 858)
	check(Q.entries[4].results ~= nil and #mock.searches == 4 and mock.searches[4] == 15210, "empty again: taken as it is, never a third time; on to the next item")
	partial[858] = nil
	mock.itemResults[15210] = {
		{ auctionID = 15, buyoutAmount = 9000, quantity = 1, containsOwnerItem = true },
		{ auctionID = 16, buyoutAmount = 9500, quantity = 1, containsOwnerItem = true },
		{ auctionID = 99, buyoutAmount = 8000, quantity = 1, containsOwnerItem = false },
	}
	mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 15210, itemLevel = 20, itemSuffix = 0, battlePetSpeciesID = 0 })
	check(#mock.searches == 4 and not Q.Searching() and Q.checkedAt == mock.now, "six auctions, three items, four searches with the one asked again: the check is over")
	local swords = 0
	for _, e in ipairs(Q.entries) do if e.i == 15210 and e.undercut and e.competitor == 8000 then swords = swords + 1 end end
	check(swords == 2, "both swords judged on the one answer: " .. swords)
	-- A whole answer that is empty is not asked again: nothing on sale.
	Q.BuildCancel()
	mock.owned = { { auctionID = 21, itemKey = { itemID = 929 }, quantity = 2, buyoutAmount = 3000, status = 0 } }
	mock.searches = {}
	A.CheckOwned()
	mock.commodityResults[929] = {}
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 929)
	check(#mock.searches == 1 and not Q.Searching(), "an empty answer the client says is whole: nothing asked again")
	-- A client that does not say whether an answer is whole: as before.
	C_AuctionHouse.HasFullCommoditySearchResults, C_AuctionHouse.HasFullItemSearchResults = nil, nil
	mock.searches = {}
	Q.BuildCancel()
	A.CheckOwned()
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 929)
	check(#mock.searches == 1 and not Q.Searching(), "no word on it from the client: no second search")
	mock.owned = {}
	Q.BuildCancel()
end

-- ------------------------------------------------ a check that always ends
-- Never a search forced while the client says it is busy: the check waits
-- for it to be ready, asks again every two seconds and gives up after
-- ten, said incomplete. A query dropped is ours only while our search is
-- out: sent again once, then that auction is left. An answer that never
-- comes: asked once more, then left; the check goes on and ends. The
-- window closing stops all of it. After a check, the list built again
-- (a post, a sale, a cancel) keeps what it found and checks nothing again.
do
	local timers = {}
	local timer = C_Timer.After
	C_Timer.After = function(delay, f) timers[#timers + 1] = { at = mock.now + math.ceil(delay or 0), f = f } end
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
	local idle = 0
	local onIdle = S.OnQueueIdle
	S.OnQueueIdle = function() idle = idle + 1 end
	local errors = #(AzerothCapitalDB.errors or {})
	local mine = {
		{ auctionID = 41, itemKey = { itemID = 118 }, quantity = 5, buyoutAmount = 450, status = 0 },
		{ auctionID = 42, itemKey = { itemID = 858 }, quantity = 4, buyoutAmount = 950, status = 0 },
		{ auctionID = 43, itemKey = { itemID = 929 }, quantity = 2, buyoutAmount = 3000, status = 0 },
	}
	local function answer(id, others)
		mock.commodityResults[id] = { { itemID = id, unitPrice = others, quantity = 10, numOwnerItems = 0 } }
		mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", id)
		run(0.25)
	end
	local function start()
		mock.owned = { mine[1], mine[2], mine[3] }
		mock.searches, idle = {}, 0
		Q.checkedAt = nil
		return A.CheckOwned()
	end

	-- Busy: nothing sent, however long, until the client says it is ready.
	mock.throttled = true
	check(start() and #mock.searches == 0 and Q.waiting and Q.Searching(), "busy: the check waits, nothing sent")
	run(5)
	check(#mock.searches == 0 and Q.Searching(), "five seconds on: still nothing forced")
	mock.throttled = false
	mock.fire("AUCTION_HOUSE_THROTTLED_SYSTEM_READY")
	check(#mock.searches == 1 and mock.searches[1] == 118 and not Q.waiting, "the client ready: sent")
	-- Busy for good: given up after ten seconds, said incomplete, never forced.
	mock.throttled = true
	answer(118, 500)
	check(#mock.searches == 1 and Q.waiting, "the next one waits for the client")
	run(9)
	check(Q.Searching() and idle == 0, "nine seconds: still waiting")
	run(2)
	check(not Q.Searching() and Q.incomplete and Q.checkedAt == nil and #mock.searches == 1 and idle == 1, "ten seconds busy: the check ends, incomplete, nothing forced; a scan waiting for it may start")
	run(1)
	check(ns.Cancel.line and ns.Cancel.line:IsShown() and ns.Cancel.line:GetText() == "Check incomplete: the server was busy or did not answer. Open the Auctions tab again to check again.",
		"and the Auctions tab says so, in one line: " .. tostring(ns.Cancel.line and ns.Cancel.line:GetText()))
	mock.throttled = false
	run(30)
	check(#mock.searches == 1, "and nothing sent later")

	-- A query dropped while none of ours is out: none of the check's.
	mock.fire("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
	check(not Q.waiting and not Q.Searching(), "another addon's query dropped after the check: nothing waits")
	check(start() and #mock.searches == 1, "a new check: the first search out")
	check(not ns.Cancel.line:IsShown(), "the tab opened again after an incomplete check: checked again, the line gone while it runs")
	-- Ours dropped: sent again once.
	mock.fire("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
	check(#mock.searches == 2 and mock.searches[2] == 118, "our search dropped: sent again")
	mock.fire("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED")
	run(0.25)
	check(#mock.searches == 3 and mock.searches[3] == 858 and Q.entries[1].unanswered, "dropped again: that auction is left, on to the next")
	-- No answer at all: asked once more after ten seconds, then left.
	run(11)
	check(#mock.searches == 4 and mock.searches[4] == 858, "no answer in ten seconds: asked once more")
	run(11.25)
	check(#mock.searches == 5 and mock.searches[5] == 929, "still none: left, on to the next")
	answer(929, 3500)
	run(1)
	check(not Q.Searching() and Q.incomplete and Q.checkedAt == nil and idle == 1 and ns.Cancel.line:IsShown(), "the check always ends: incomplete, said so")

	-- The window closes while the check waits for the client: nothing of
	-- it is still searching at the next visit.
	mock.throttled = true
	check(start() and Q.waiting, "busy: waiting")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(not Q.waiting and not Q.Searching(), "the window closed: no longer waiting")
	mock.throttled = false
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	run(12)
	check(not Q.Searching() and #mock.searches == 0, "the next visit: no search of the old check")

	-- A check that finds nothing undercut: the list built again after a
	-- post, a sale or a cancel keeps what it found and checks nothing again.
	check(start(), "a check")
	answer(118, 500)
	answer(858, 1000)
	answer(929, 3500)
	check(not Q.Searching() and #Q.entries == 0 and Q.CheckedThisVisit() and Q.checkedAt ~= nil and not Q.incomplete, "nothing undercut: the check is over, complete")
	local sent = #mock.searches
	mock.fire("OWNED_AUCTIONS_UPDATED")
	run(1)
	check(#mock.searches == sent and not Q.Searching() and #Q.entries == 0, "your auctions listed again: nothing checked again")
	mock.owned[4] = { auctionID = 44, itemKey = { itemID = 118 }, quantity = 5, buyoutAmount = 460, status = 0 }
	mock.fire("OWNED_AUCTIONS_UPDATED")
	run(1)
	check(#mock.searches == sent and #Q.entries == 0, "a new auction posted: not undercut, nothing checked")
	-- The Auctions tab opened again within five minutes of a whole check:
	-- its result stands, nothing searched again; no line.
	run(200)
	mock.searches = {}
	check(not A.CheckOwned() and #mock.searches == 0 and not Q.Searching() and Q.CheckedThisVisit() and ns.Cancel.line:GetText():find("Nobody sells under your", 1, true) == 1, "the tab again, three minutes on: no search, the check stands: " .. tostring(ns.Cancel.line:GetText()))
	-- Five minutes on: the tab opened again checks again.
	run(Q.FRESH)
	-- One undercut: it stays through the rebuilds, judged as it was.
	check(start(), "another check")
	answer(118, 400)
	answer(858, 1000)
	answer(929, 3500)
	check(#Q.entries == 1 and Q.entries[1].auctionID == 41 and Q.entries[1].competitor == 400, "one undercut")
	-- Its label stands with the check: four minutes on (its search over
	-- three minutes old), still labelled; once the check is five minutes
	-- old, it no longer stands (the tab checks again when opened).
	run(240)
	check(A.Undercut(mine[1]) == 400, "four minutes on: the check's label stands: " .. tostring(A.Undercut(mine[1])))
	run(Q.FRESH - 240 + 1)
	check(A.Undercut(mine[1]) == nil, "five minutes on: no longer: " .. tostring(A.Undercut(mine[1])))
	sent = #mock.searches
	mock.owned[4] = { auctionID = 45, itemKey = { itemID = 929 }, quantity = 1, buyoutAmount = 3100, status = 0 }
	mock.fire("OWNED_AUCTIONS_UPDATED")
	run(1)
	local e = Q.entries[1]
	check(#mock.searches == sent and #Q.entries == 1 and e.auctionID == 41 and e.undercut and e.competitor == 400 and e.results, "listed again: the undercut one kept with what was found, nothing searched")
	-- A new visit: checked again when the tab opens.
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	check(not Q.CheckedThisVisit(), "a new visit: no check of it yet")
	check(#(AzerothCapitalDB.errors or {}) == errors and #mock.violations == 0, "no error, nothing restricted")
	run(60)
	C_Timer.After = timer
	S.OnQueueIdle = onIdle
	mock.owned = {}
	Q.BuildCancel()
	A.checking = nil
end

-- ------------------------------------------------- an item's page, by its key
-- The page opens on the item's key; a key the client has not loaded yet is
-- asked for and the page opens when it comes, never a search by name
-- meanwhile (it matches any name holding it, in the client's language),
-- and never once the player moved on; a key that does not come: the
-- item's exact name searched once.
do
	local I = ns.Items
	local loaded = {}
	local real = C_AuctionHouse.GetItemKeyInfo
	C_AuctionHouse.GetItemKeyInfo = function(key) if loaded[key.itemID] then return real(key) end return nil end
	local later = {}
	local timer = C_Timer.After
	C_Timer.After = function(_, fn) later[#later + 1] = fn end
	local function wait() local fns = later later = {} for _, fn in ipairs(fns) do fn() end end
	ah.CommoditiesSellFrame.shown, ah.ItemSellFrame.shown = false, false
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	ah.browsed, ah.selected = {}, nil
	check(I.ToAuction(929, "Healing Potion") == "wait" and #ah.browsed == 0 and rawget(ah, "selected") == nil, "the key not loaded yet: no search by name, the page waits")
	loaded[929] = true
	mock.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 858)
	check(rawget(ah, "selected") == nil and I.waiting ~= nil, "another item's key: still waiting")
	mock.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 929)
	check(rawget(ah, "selected") == 929 and #ah.browsed == 0 and I.waiting == nil, "the key came: the item's own page opens")
	check(I.ToAuction(929) == "page" and rawget(ah, "selected") == 929, "a key loaded: the page at once")
	wait()
	-- The player moved on (the sell window) before the key came: the buy
	-- page never pulls them back.
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	ah.selected, mock.onScreen = nil, {}
	check(I.ToAuction(858, "Lesser Healing Potion") == "wait", "a page waits for its key")
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.ItemSell)
	loaded[858] = true
	mock.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 858)
	check(rawget(ah, "selected") == nil and ah.displayMode == "ItemSell" and I.waiting == nil, "moved on to sell: no page, the sell window stays")
	wait()
	check(#ah.browsed == 0 and #mock.onScreen == 0, "and nothing searched or said after the wait")
	-- Another item's page picked meanwhile (the game's list): the same.
	loaded[858] = nil
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	check(I.ToAuction(858, "Lesser Healing Potion") == "wait", "waits again")
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.CommoditiesBuy)
	loaded[858] = true
	mock.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 858)
	check(rawget(ah, "selected") == nil and ah.displayMode == "CommoditiesBuy", "another item's page open: left as it is")
	wait()
	-- A key that never comes: the item's exact name searched once, the
	-- game's exact-match filter beside the player's own.
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	ah.selected, mock.onScreen, ah.browsed = nil, {}, {}
	local queries = {}
	ah.SendBrowseQuery = function(self, text, minLevel, maxLevel, filters) queries[#queries + 1] = { text = text, min = minLevel, max = maxLevel, filters = filters } end
	ah.SearchBar.FilterButton = { CalculateFiltersArray = function() return { 8 } end, GetLevelRange = function() return 10, 30 end }
	Enum.AuctionHouseFilter = { ExactMatch = 5 }
	check(I.ToAuction(118) == "wait", "another item waits")
	wait()
	local q = queries[1]
	check(I.waiting == nil and #queries == 1 and q.text == "Minor Healing Potion" and ah.searchText == "Minor Healing Potion" and q.min == 10 and q.max == 30
		and q.filters[1] == 8 and q.filters[2] == 5 and #mock.onScreen == 0, "the wait over: its exact name in the search bar, searched once with the exact-match filter: " .. tostring(q and q.text))
	loaded[118] = true
	mock.fire("ITEM_KEY_ITEM_INFO_RECEIVED", 118)
	check(rawget(ah, "selected") == nil and #queries == 1, "a key that comes after the wait opens nothing")
	-- A client without the filter: the search bar's own search, once.
	ah.SendBrowseQuery, ah.SearchBar.FilterButton, Enum.AuctionHouseFilter = nil, nil, nil
	loaded[118] = nil
	check(I.ToAuction(118) == "wait", "waits")
	wait()
	check(#ah.browsed == 1 and ah.browsed[1] == "Minor Healing Potion", "without the filter: the name in the search bar, searched")
	C_Timer.After = timer
	C_AuctionHouse.GetItemKeyInfo = real
end

-- ---------------------------------------------------- prices seen in searches
-- The game's own searches leave the lowest price and the units of what
-- they show, beside the scans of the same house, with the time; a full
-- scan newer than a search wins over it.
local saved = AzerothCapitalAppData
do
	AzerothCapitalAppData = nil
	AzerothCapitalDB.seen, AzerothCapitalDB.scan, AzerothCapitalDB.scans = nil, nil, nil
	ns.Touch()
	local market = S.Market()
	check(ns.GetPrice(929) == nil, "no scan, no search: no price")
	-- A browse (the game's search bar, or another addon's): each item's
	-- lowest and its units, the keys of one item together.
	mock.fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", {
		{ itemKey = { itemID = 929 }, minPrice = 2900, totalQuantity = 40 },
		{ itemKey = { itemID = 15210, itemSuffix = 1019 }, minPrice = 9000, totalQuantity = 2 },
		{ itemKey = { itemID = 15210, itemSuffix = 1020 }, minPrice = 7000, totalQuantity = 3 },
		{ itemKey = { itemID = 858 }, minPrice = 0, totalQuantity = 0 },
	})
	local min, mv, qty, from = S.Price(929)
	check(min == 2900 and mv == 2900 and qty == 40 and from == "search", "a browse: the lowest price and the units, as seen in a search: " .. tostring(min) .. " " .. tostring(qty))
	local smin, _, sq = S.Price(15210)
	check(smin == 7000 and sq == 5, "a sword's suffixes together: the lowest, every unit: " .. tostring(smin) .. " " .. tostring(sq))
	check(S.Price(858) == nil, "nothing on sale: nothing noted")
	local seen = AzerothCapitalDB.seen[market]
	check(seen and seen.at[929] == mock.now and seen.min[929] == 2900 and seen.qty[929] == 40, "kept for the house the scan names, with the time")
	-- The tooltip says where the price comes from.
	local t = tooltip(929, true)
	check(lineWith(t, "Data: your search just now"), "the tooltip: a search, just now: " .. joined(t.lines))
	-- A browse's whole list again (the client says it changed): read when
	-- it is one page, left when it was read page by page.
	local list = {}
	C_AuctionHouse.GetBrowseResults = function() return list end
	list[1] = { itemKey = { itemID = 929 }, minPrice = 2800, totalQuantity = 41 }
	mock.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
	check(S.Price(929) == 2800, "the browse's list changed: its new lowest")
	for k = 2, S.BROWSE_BATCH + 1 do list[k] = { itemKey = { itemID = 100000 + k }, minPrice = 50, totalQuantity = 1 } end
	list[1].minPrice = 2700
	mock.fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
	check(S.Price(929) == 2800 and S.Price(100002) == nil, "a list longer than a page is not read again (its pages were)")
	C_AuctionHouse.GetBrowseResults = nil
	-- A commodity's search: the lowest unit price and every unit on sale,
	-- the client's count when its answer holds only the first ones.
	mock.commodityResults[858] = {
		{ itemID = 858, unitPrice = 880, quantity = 6, numOwnerItems = 0 },
		{ itemID = 858, unitPrice = 900, quantity = 10, numOwnerItems = 4 },
	}
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 858)
	min, _, qty = S.Price(858)
	check(min == 880 and qty == 16, "a commodity's search: lowest 8s 80c, 16 units: " .. tostring(min) .. " " .. tostring(qty))
	C_AuctionHouse.GetCommoditySearchResultsQuantity = function() return 250 end
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 858)
	check(select(3, S.Price(858)) == 250, "the client's count of all the units on sale")
	C_AuctionHouse.GetCommoditySearchResultsQuantity = nil
	-- A scan older than the searches: their lowest prices, its market value.
	AzerothCapitalDB.scan = { at = mock.now - 3600, market = market, listings = 3, items = {
		[929] = { 3000, 30, 3, 3100, { 3000, 30 } }, [118] = { 400, 50, 5, 420, { 400, 50 } } } }
	ns.Touch()
	min, mv, qty, from = S.Price(929)
	check(min == 2800 and mv == 3100 and qty == 41 and from == "search", "a search newer than the scan: its lowest, the scan's value: " .. tostring(min) .. " " .. tostring(mv))
	check(S.Price(118) == 400 and select(4, S.Price(118)) == nil, "an item no search saw: the scan's")
	t = tooltip(929, true)
	check(lineWith(t, "Data: your search just now"), "the tooltip says the search, not the scan: " .. joined(t.lines))
	-- Away from the auction house nothing is noted.
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	mock.fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", { { itemKey = { itemID = 118 }, minPrice = 1, totalQuantity = 1 } })
	check(S.Price(118) == 400, "a search's answer with the house closed: nothing noted")
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	-- A full scan newer than the searches wins, and forgets them.
	mock.now = mock.now + 120
	S.requested, S.running, S.job, S.acc = nil, false, nil, nil
	AzerothCapitalDB.scan = nil
	mock.replicate = { { itemID = 929, count = 10, buyout = 31000 }, { itemID = 858, count = 5, buyout = 4750 } }
	check(S.Start(), "a scan starts")
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	check(not S.running and AzerothCapitalDB.scan and AzerothCapitalDB.scan.at == mock.now, "and ends")
	min, _, _, from = S.Price(929)
	check(min == 3100 and from == nil, "the newer scan's price, not the older search's: " .. tostring(min))
	check(AzerothCapitalDB.seen == nil or AzerothCapitalDB.seen[market] == nil or AzerothCapitalDB.seen[market].at[929] == nil, "the searches it outdates are forgotten")
	-- A search a minute after the scan: its lowest again.
	mock.now = mock.now + 60
	mock.fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", { { itemKey = { itemID = 929 }, minPrice = 2950, totalQuantity = 12 } })
	check(S.Price(929) == 2950 and select(2, S.Price(929)) == 3100, "a search after the scan: its lowest, the scan's value")
	-- A week later it is forgotten at login.
	mock.now = mock.now + 8 * 86400
	S.PruneSeen()
	check(AzerothCapitalDB.seen == nil or AzerothCapitalDB.seen[market] == nil, "a search over a week old: forgotten")
	mock.now = mock.now - 8 * 86400
	mock.replicate = {}
end

-- With the app's data newer than every scan: a search newer still gives
-- the lowest price, the app's market value stays.
do
	AzerothCapitalAppData = saved
	AzerothCapitalAppData.generated = mock.now - 60
	ns.Touch()
	check(ns.GetPrice(929) == 3000 and select(2, ns.GetPrice(929)) == 3100, "the app's prices, newer than the scan")
	mock.fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", { { itemKey = { itemID = 929 }, minPrice = 2600, totalQuantity = 9 } })
	local min, mv = ns.GetPrice(929)
	check(min == 2600 and mv == 3100, "a search newer than the app's data: its lowest, the app's value: " .. tostring(min) .. " " .. tostring(mv))
	AzerothCapitalAppData.generated = mock.now + 1
	ns.Touch()
	check(ns.GetPrice(929) == 3000, "app data newer than the search: the app's")
	AzerothCapitalAppData.generated = mock.now - 600
	AzerothCapitalDB.seen = nil
	ns.Touch()
end

-- --------------------------------------------------------- prices per variant
-- "of the Monkey" and "of the Eagle" share an item and little else: the
-- scan and the record keep each variant's own price, and the tooltip, the
-- price written and the guard use the variant's; the item's (every
-- variant's) only in the tooltip, said under Shift, when the variant has
-- none.
do
	local H = ns.History
	-- The scan's reading of a link: the same variant as ns.VariantFromLink.
	local links = {
		mock.link(15210), mock.link(15210, { 1019 }), mock.link(15210, { 30, 10 }), mock.link(15210, { 300, 20, 1 }),
		"|Hitem:15210::::::1019::38::::::|h", "|Hitem:15210::::::-50::38::::::|h", "|Hitem:15210::::::::38:::2:7:|h",
		"|Hitem:15210::::::::38:::3:5::9:|h", "garbage", "|Hitem:15210|h", "|Hitem:15210::::::12:::::::1:44:2:5:6|h",
	}
	local same = 0
	for _, l in ipairs(links) do if S.VariantOf(l) == ns.VariantFromLink(l) then same = same + 1 end end
	check(same == #links, "the scan reads a link's variant as the rest of the addon: " .. same .. " of " .. #links)

	AzerothCapitalAppData = nil
	AzerothCapitalDB.seen, AzerothCapitalDB.scan, AzerothCapitalDB.scans, AzerothCapitalDB.history = nil, nil, nil, nil
	G.live, G.liveVariants = {}, {}
	S.requested, S.running, S.job, S.acc = nil, false, nil, nil
	local market = S.Market()
	local MONKEY, EAGLE, BEAR = { 1019 }, { 1020 }, { 1021 }
	mock.replicate = {
		{ itemID = 15210, count = 1, buyout = 9000, bonus = MONKEY, suffix = "of the Monkey" },
		{ itemID = 15210, count = 1, buyout = 9500, bonus = MONKEY, suffix = "of the Monkey" },
		{ itemID = 15210, count = 1, buyout = 3000, bonus = EAGLE, suffix = "of the Eagle" },
		{ itemID = 15210, count = 1, buyout = 5000 },
		{ itemID = 929, count = 5, buyout = 15000 },
	}
	check(S.Start(), "a scan starts")
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	local scan = AzerothCapitalDB.scan
	check(scan and not S.running and S.vacc == nil, "the scan ends, its working tables gone")
	local item = scan.items[15210]
	check(item and item[1] == 3000 and item[2] == 4, "the item's row stays every copy's: " .. tostring(item and item[1]))
	local v = scan.variants and scan.variants[15210]
	check(v and v["b:1019"] == "9000 2 2 9000 9000 1 9500 1" and v["b:1020"] == "3000 1 1 3000 3000 1", "each variant summed up apart: " .. tostring(v and v["b:1019"]))
	check(scan.variants[929] == nil, "a potion has no variants")
	local min, mv, qty, flat, from = S.VariantPrice(15210, "b:1019")
	check(min == 9000 and mv == 9000 and qty == 2 and flat and flat[3] == 9500 and from == "scan", "the Monkey's own price: 90s, not the Eagle's 30s")
	check(S.VariantPrice(15210, "b:1021") == nil, "a variant nobody sells: no price, never another's")
	-- The record keeps each variant's days.
	local hv = AzerothCapitalDB.history[market].variants
	local day = math.floor(mock.now / 86400)
	check(hv and hv[15210] and hv[15210]["b:1019"] == string.format("%d:9000:9000:2:0", day), "the record: the Monkey's day: " .. tostring(hv and hv[15210] and hv[15210]["b:1019"]))
	check(H.VariantUsual(15210, "b:1019") == nil, "one day: no usual price yet")
	hv[15210]["b:1019"] = string.format("%d:5000:5000:2:0;%d:5200:5100:2:0;%d:9000:9000:2:0", day - 2, day - 1, day)
	check(H.VariantUsual(15210, "b:1019") == 5200, "three days: the Monkey's usual price, its own median")
	-- The price written for the Monkey: under its own first price, held to
	-- its usual price; for a Bear, none.
	local monkey = mock.link(15210, MONKEY, "of the Monkey")
	local s = G.SellPrice(15210, 1, monkey)
	check(s and s.price == math.floor(5200 * 1.5 + 0.5) - 1 and s.variant == "b:1019", "the Monkey's price: its book's 90s held to 1.5 times its usual 52s, a copper under: " .. tostring(s and s.price))
	hv[15210]["b:1019"] = string.format("%d:9000:9000:2:0", day)
	s = G.SellPrice(15210, 1, monkey)
	check(s and s.price == 8999, "no usual price: one copper under its first price: " .. tostring(s and s.price))
	check(G.SellPrice(15210, 1, mock.link(15210, BEAR, "of the Bear")) == nil, "a Bear: nothing written (never another variant's price)")
	check(G.SellPrice(15210, 1, mock.link(15210)) ~= nil, "a plain copy: the item's price as before")
	-- The guard compares a variant with its own book.
	local a = G.Evaluate(15210, 8999, 1, { link = monkey, commodity = false })
	check(a and a.source == "scan", "the guard: the Monkey against its own levels in the scan: " .. tostring(a and a.source))
	a = G.Evaluate(15210, 8999, 1, { link = mock.link(15210, BEAR, "of the Bear"), commodity = false })
	check(a and a.source == "variant", "a Bear: no reference, said so: " .. tostring(a and a.source))
	-- The search the sell window makes, a moment after the scan: the
	-- variant's own listings, the player's own left out.
	mock.now = mock.now + 30
	mock.itemResults[15210] = {
		{ auctionID = 31, buyoutAmount = 8000, quantity = 1, itemLink = monkey },
		{ auctionID = 32, buyoutAmount = 8200, quantity = 1, itemLink = monkey },
		{ auctionID = 33, buyoutAmount = 2500, quantity = 1, itemLink = mock.link(15210, EAGLE, "of the Eagle") },
		{ auctionID = 34, buyoutAmount = 7000, quantity = 1, itemLink = monkey, containsOwnerItem = true },
	}
	mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 15210 })
	s = G.SellPrice(15210, 1, monkey)
	check(s and s.price == 7999, "the search just made: under the Monkeys others sell, not the Eagle, not your own: " .. tostring(s and s.price))
	a = G.Evaluate(15210, 7999, 1, { link = monkey, commodity = false })
	check(a and a.source == "live", "the guard: the search right now")
	local smin, _, sq, _, sfrom = S.VariantPrice(15210, "b:1019")
	check(smin == 8000 and sq == 2 and sfrom == "search", "the search's lowest of the Monkey kept too, your own left out as the scan leaves it out: " .. tostring(smin))
	-- In the sell window: the Monkey goes in, its price is written.
	ah.displayMode = "ItemSell"
	ah:SetPostItem({ bag = 1, slot = 1 })
	local f = ah.ItemSellFrame
	check(f.location and f.PriceInput.amount == 7999, "the sell window: the Monkey's own price written: " .. tostring(f.PriceInput.amount))
	f.location = nil
	-- Ten minutes on, the search is no longer the window's book of right
	-- now, and it is newer than the scan: it still counts, as the scan's
	-- levels would (up to two hours), for the price written, the guard and
	-- the disenchant line, never the older scan's.
	mock.now = mock.now + 600
	check(G.VariantAsk(15210, "b:1019") == 8000 and select(2, G.VariantAsk(15210, "b:1019")) == "search", "a variant's search ten minutes old: its price still counts")
	s = G.SellPrice(15210, 1, monkey)
	check(s and s.price == 7999, "the price written: under the search's 80s, not the older scan's 90s: " .. tostring(s and s.price))
	a = G.Evaluate(15210, 7999, 1, { link = monkey, commodity = false })
	check(a and a.source == "search" and has(G.SourceText(a.source), "your last search of this variant"), "the guard: against that search, said so: " .. tostring(a and a.source))
	local t = tooltip(15210, true, monkey)
	check(lineWith(t, "Price | 8000c") and has(t.lines[1], "Sell it at auction"), "the tooltip and its disenchant line agree on it: " .. joined(t.lines))
	-- After a reload (the search's own levels gone), its lowest price and
	-- units as one level.
	G.liveVariants = {}
	check(G.VariantAsk(15210, "b:1019") == 8000 and G.SellPrice(15210, 1, monkey).price == 7999, "its lowest price alone, after a reload")
	-- Two hours after the search: nothing, as for a scan.
	mock.now = mock.now + 2 * 3600
	check(G.VariantAsk(15210, "b:1019") == nil and G.SellPrice(15210, 1, monkey) == nil, "over two hours old: no price written")
	mock.now = mock.now - 2 * 3600 - 600
	-- The tooltip: the variant's price; the item's only when the variant
	-- has none, said under Shift.
	G.live, G.liveVariants, AzerothCapitalDB.seen = {}, {}, nil
	ns.Touch()
	local t = tooltip(15210, true, monkey)
	check(lineWith(t, "Price | 9000c") and not lineWith(t, "No price for this variant"), "the Monkey's tooltip: its own 90s: " .. joined(t.lines))
	check(not lineWith(t, "3000c"), "not the Eagle's 30s")
	check(has(t.lines[1], "Sell it at auction"), "its disenchant line weighs the Monkey's own price at auction: " .. tostring(t.lines[1]))
	t = tooltip(15210, true, mock.link(15210, BEAR, "of the Bear"))
	check(lineWith(t, "No price for this variant") and lineWith(t, "Price | 3000c"), "a Bear: the item's price, said under Shift: " .. joined(t.lines))
	check(has(t.lines[1], "Auction price unknown"), "and its disenchant line knows no price at auction for it: " .. tostring(t.lines[1]))
	t = tooltip(15210, false, mock.link(15210, BEAR, "of the Bear"))
	check(not lineWith(t, "No price for this variant"), "not without Shift")
	-- One link the client does not give yet (an item it has not loaded),
	-- the house open: that listing is left out of its variant, the other
	-- variants stay.
	local linkOf = C_AuctionHouse.GetReplicateItemLink
	C_AuctionHouse.GetReplicateItemLink = function(i) if i == 1 then return nil end return linkOf(i) end
	mock.now = mock.now + 60
	S.requested, S.running, S.job, S.acc = nil, false, nil, nil
	AzerothCapitalDB.scan = nil
	S.Start()
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	v = AzerothCapitalDB.scan and AzerothCapitalDB.scan.variants and AzerothCapitalDB.scan.variants[15210]
	check(v and v["b:1019"] == "9000 1 1 9000 9000 1" and v["b:1020"] == "3000 1 1 3000 3000 1" and S.vlost == nil,
		"one link not given, the house open: only that listing left out, every variant kept: " .. tostring(v and v["b:1019"]))
	-- The window closed half-way (the links go with it): the scan keeps no
	-- variants rather than half of them.
	C_AuctionHouse.GetReplicateItemLink = function(i)
		if i >= 1 then
			S.atAuctionHouse = false
			return nil
		end
		return linkOf(i)
	end
	mock.now = mock.now + 60
	S.requested, S.running, S.job, S.acc = nil, false, nil, nil
	AzerothCapitalDB.scan = nil
	S.Start()
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	S.atAuctionHouse = true
	check(AzerothCapitalDB.scan and AzerothCapitalDB.scan.items[15210] and AzerothCapitalDB.scan.variants == nil and S.vlost == nil, "the house closed half-way: the item's row, no variants")
	C_AuctionHouse.GetReplicateItemLink = linkOf
	-- Your own characters' listings of a variant are no competition: the
	-- scan's variant price leaves them out, so the sell window never writes
	-- a copper under your own auction (a second copy of a suffix only you
	-- sell gets no price: nobody else's to follow).
	mock.replicate = {
		{ itemID = 15210, count = 1, buyout = 8000, bonus = MONKEY, suffix = "of the Monkey", owner = mock.player.name },
		{ itemID = 15210, count = 1, buyout = 9000, bonus = MONKEY, suffix = "of the Monkey", owner = "Varek" },
		{ itemID = 15210, count = 1, buyout = 7000, bonus = BEAR, suffix = "of the Bear", owner = mock.player.name },
	}
	G.live, G.liveVariants, AzerothCapitalDB.seen = {}, {}, nil
	mock.now = mock.now + 60
	S.requested, S.running, S.job, S.acc = nil, false, nil, nil
	AzerothCapitalDB.scan, AzerothCapitalDB.history = nil, nil
	S.Start()
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	v = AzerothCapitalDB.scan and AzerothCapitalDB.scan.variants and AzerothCapitalDB.scan.variants[15210]
	check(v and v["b:1019"] == "9000 1 1 9000 9000 1" and v["b:1021"] == nil, "your own listings left out of the variants' prices: " .. tostring(v and v["b:1019"]))
	s = G.SellPrice(15210, 1, monkey)
	check(s and s.price == 8999, "the Monkey written under Varek's 90s, not under your own 80s: " .. tostring(s and s.price))
	check(G.SellPrice(15210, 1, mock.link(15210, BEAR, "of the Bear")) == nil, "a Bear only you sell: nothing written, never a copper under yourself")
	mock.replicate = {}
end

-- ------------------------------------------------- Auctionator's lists, honest
-- Auctionator hides an item only when its cheapest listing is over the
-- ceiling; the quantity it is given may go up the book past it. No line of
-- its lists asks for more than the last scan of this house saw on sale
-- within the ceiling: the sets worked out on that scan (whole, however
-- old), each bargain cut to it.
do
	local W = dofile("sets_world.lua")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	W.state(mock, ns, {})
	G.live, G.liveVariants = {}, {}
	-- Two days old: the strip's sets do not read it (a day at most), the
	-- lists do; it saw 30 Fire Oil and one pair of goggles within the
	-- ceilings.
	ns.db.scan.at = mock.now - 2 * 86400
	ns.db.scan.items[W.FIRE_OIL] = { 250, 30, 1, 250, { 250, 30 } }
	ns.db.scan.items[W.GOGGLES] = { 900, 6, 2, 900, { 900, 1, 1200, 5 } }
	ns.Touch()
	local lists = {}
	Auctionator = { API = { v1 = {
		ConvertToSearchString = function(_, t)
			return table.concat({ '"' .. t.searchString .. '"', tostring(t.maxPrice or ""), tostring(t.quantity or "") }, ";")
		end,
		CreateShoppingList = function(_, name, terms) lists[name] = terms end,
	} } }
	mock.addons.Auctionator = true
	check(ns.Auctionator.Push(), "the lists pushed")
	local function qty(list, name)
		for _, t in ipairs(list or {}) do
			local n, q = t:match('^"(.-)";[^;]*;(%d*)$')
			if n == name then return tonumber(q) end
		end
		return nil
	end
	local shop, deals = lists["Azeroth Capital · Shopping"], lists["Azeroth Capital · Bargains"]
	check(qty(shop, "Fire Oil") == 30 and qty(shop, "Firebloom") == 50 and qty(shop, "Gromsblood") == 20,
		"the sets on the 30 Fire Oil the scan saw: 10 elixirs whole, not 20 (Fire Oil 30, Firebloom 30 + 20, Gromsblood 20): " .. table.concat(shop or {}, " | "))
	check(qty(deals, "Flying Tiger Goggles") == 1, "the bargain cut to the one pair on sale within its most to pay: " .. table.concat(deals or {}, " | "))
	local strip = 0
	for _, e in ipairs(ns.Sets.Compute().lines) do if e.i == W.FIRE_OIL then strip = e.need end end
	check(strip == 60, "the strip over the game's search, which sees what is on sale live, is not cut by an old scan: " .. strip)
	-- The pieces: units within the ceiling, only those of the scan's five
	-- levels (past them the price is unknown: never counted), none for an
	-- item it did not see, nil without a scan.
	local A2 = ns.Auctionator
	local scan = { items = { [1] = { 10, 100, 9, 12, { 10, 5, 11, 5, 12, 5, 13, 5, 14, 5 } }, [2] = { 50, 4, 1, 50, { 50, 4 } } } }
	check(A2.UnderCeiling(scan, 1, 12) == 15 and A2.UnderCeiling(scan, 1, 20) == 25 and A2.UnderCeiling(scan, 2, 40) == 0
		and A2.UnderCeiling(scan, 3, 99) == 0 and A2.UnderCeiling(nil, 1, 12) == nil, "units within a ceiling, as the scan tells them")
	Auctionator, mock.addons.Auctionator = nil, nil
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
end

-- ------------------------------------------------------- your last sales
-- With Shift, an item's tooltip says your last three sales of it from the
-- sale invoices every character kept: what a unit brought after the cut,
-- and when. No other player's name is in them.
do
	AzerothCapitalAppData = nil
	AzerothCapitalDB.scan = { at = mock.now - 600, market = S.Market(), listings = 1, items = { [929] = { 3000, 30, 3, 3100, { 3000, 30 } } } }
	local c = ns.Char()
	c.invoices = {
		{ kind = "sale", item = "Healing Potion", itemId = 929, n = 5, amount = 14250, cut = 750, at = mock.now - 9 * 86400, id = "a" },
		{ kind = "sale", item = "Healing Potion", itemId = 929, n = 2, amount = 5700, cut = 300, at = mock.now - 3 * 86400, id = "b" },
		{ kind = "purchase", item = "Healing Potion", itemId = 929, n = 20, amount = 50000, at = mock.now - 3600, id = "c" },
		{ kind = "sale", item = "Healing Potion", n = 1, amount = 2900, cut = 150, at = mock.now - 5 * 3600, id = "d" },
		{ kind = "sale", item = "Lesser Healing Potion", itemId = 858, n = 4, amount = 3600, cut = 200, at = mock.now - 600, id = "e" },
		{ kind = "sale", item = "Healing Potion", itemId = 929, n = 10, amount = 27000, cut = 1500, at = mock.now - 86400 * 2 - 7200, id = "f" },
	}
	-- Another character's sale counts too.
	AzerothCapitalDB.characters["Player-1403-0B0B0B0B"] = { name = "Alt", invoices = {
		{ kind = "sale", item = "Healing Potion", itemId = 929, n = 3, amount = 8400, cut = 450, at = mock.now - 20 * 86400, id = "g" },
	} }
	ns.Touch()
	local sales = ns.Auctions.LastSales(929)
	check(#sales == 3 and sales[1].n == 1 and sales[1].unit == 2900 and sales[2].n == 10 and sales[2].unit == 2700 and sales[3].n == 2 and sales[3].unit == 2850,
		"the last three sales, newest first, a unit's net (the one with only a name too); never a purchase")
	local t = tooltip(929, true)
	local line = lineWith(t, "Your last sales: ")
	check(line == "Your last sales: 1 at 29s net, 5 h ago · 10 at 27s net, 2 d ago · 2 at 28s 50c net, 3 d ago", "under Shift: " .. tostring(line))
	check(not lineWith(tooltip(929), "Your last sales"), "not without Shift")
	check(not lineWith(tooltip(118, true), "Your last sales"), "an item never sold: no line")
	AzerothCapitalDB.characters["Player-1403-0B0B0B0B"] = nil
	c.invoices = {}
	AzerothCapitalAppData = saved
	ns.Touch()
end

check(#mock.violations == 0, "restricted calls only in clicks: " .. table.concat(mock.violations, "; "))

io.write(string.format("auction flow tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
