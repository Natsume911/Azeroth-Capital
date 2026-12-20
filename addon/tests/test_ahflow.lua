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
	-- A multisell under way: once the last one is created.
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

check(#mock.violations == 0, "restricted calls only in clicks: " .. table.concat(mock.violations, "; "))

io.write(string.format("auction flow tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
