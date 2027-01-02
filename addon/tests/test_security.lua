-- Regression tests of the addon's security review (December 2026): each
-- case is a way the addon could spend gold or items the player did not mean
-- to, or show text another player wrote as if it were the game's. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_security.lua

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
-- (The game blocking an action, on purpose, below: recorded as such.)
mock.expectErrors("blocked: ")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
local Q, L = ns.Queue, ns.Leveling
AzerothCapitalDB.settings.autoScan = false

AzerothCapitalAppData = {
	version = 2, generated = mock.now - 3600, market = "eu/normal/alliance",
	prices = { [2447] = { 95, 100, 2500 } },
	shopping = { { i = 2447, n = 30, cost = 3000, max = 110, vendor = false, name = "Peacebloom" } },
	deals = {}, crafts = {}, notices = {},
	posts = { { i = 765, n = 7, min = 40, normal = 60, max = 90, name = "Silverleaf" } },
	routes = { { zone = "|cffff2020|Hitem:19019|h[Thunderfury]|h|r |TInterface\\Icons\\INV_Misc_QuestionMark:400|t", map = 1429, points = { { 41, 65, "Peacebloom" } } } },
}

-- ---------------------------------------- route names into chat are plain text
mock.printed = {}
ns.Command("route list")
local shown = table.concat(mock.printed, "\n")
local live = shown:gsub("^|cff%x+Azeroth Capital|r: ", ""):gsub("||", "")
check(not live:find("|H", 1, true) and not live:find("|T", 1, true) and not live:find("|cff", 1, true) or false, "a route's zone shows no link, texture or colour (an escaped || shows a plain bar): " .. shown)

-- -------------------------------------------- one key press is one step
AzerothCapitalAppData.generated = mock.now - 20 * 3600
mock.merchant[1].stackCount = 1
AzerothCapitalAppData.shopping[2] = { i = 3371, n = 200, cost = 4000, max = 21, vendor = true, name = "Empty Vial" }
mock.bought = {}
-- (At a merchant, the auction house is closed.)
AuctionHouseFrame:Hide()
mock.fire("MERCHANT_SHOW")
local btn = AzerothCapitalNextButton
btn.OnClick(btn, "LeftButton", true)
btn.OnClick(btn, "LeftButton", false)
do
	-- (200 vials: ten purchases of a stack in the one click, E.CALLS at most.)
	local n = 0
	for _, b in ipairs(mock.bought) do n = n + b[2] end
	check(#mock.bought == 10 and n == 200, "key down and key up of one press do one step: " .. #mock.bought .. " purchases, " .. n .. " units")
end
mock.fire("MERCHANT_CLOSED")

-- A click of the player's on a button of the game's own window: the
-- game's buy functions run inside it (a hardware event).
local function click(f)
	local b = mock.widget()
	b.OnClick = f
	b:Click()
end

-- -------------------- a bid answered late is counted once, never bought twice
AzerothCapitalAppData = {
	version = 2, generated = mock.now - 3600, basis = mock.now - 3700, market = "eu/normal/alliance", prices = {},
	shopping = { { i = 4368, n = 2, cost = 2000, max = 1000, vendor = false, name = "Flying Tiger Goggles" } },
	deals = {}, crafts = {}, notices = {}, posts = {}, routes = {},
}
mock.calls = {}
mock.fire("AUCTION_HOUSE_SHOW")
mock.itemResults[4368] = {
	{ auctionID = 1, buyoutAmount = 900, quantity = 1 }, { auctionID = 2, buyoutAmount = 950, quantity = 1 }, { auctionID = 3, buyoutAmount = 990, quantity = 1 },
}
mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 4368 })
click(function() C_AuctionHouse.PlaceBid(1, 900) end)   -- bid on auction 1
mock.fire("AUCTION_HOUSE_SHOW_ERROR")                    -- an error that is not that bid's
click(function() C_AuctionHouse.PlaceBid(2, 950) end)   -- bid on auction 2
mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 1)         -- auction 1 went through after all
mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 2)
mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 2)         -- the same answer again
check(Q.BoughtSince(0)[4368] == 2, "both counted, once each: " .. tostring(Q.BoughtSince(0)[4368]))
local left
for _, e in ipairs(Q.BuyList()) do if e.i == 4368 then left = e end end
check(left == nil, "and the list over the search asks for none more")
mock.fire("AUCTION_HOUSE_CLOSED")

-- ------------------- the path's shopping sent again does not buy the same twice
mock.now = mock.now + 1000 -- the purchases above are older than this export
local counts = { [2447] = 3, [765] = 10, [3371] = 65 }
C_Item.GetItemCount = function(id) return counts[id] or 0 end
local guid = UnitGUID("player")
local path = {
	name = "Alchemy", from = 60, to = 110, target = 300, at = mock.now - 3600, stop = "", notes = {},
	steps = {
		{ k = "c", id = 2330, n = "Minor Healing Potion", a = 60, b = 75, y = 55, g = 95, x = 22, c = 2200, r = 0, v = 400, l = "known", ls = 0, li = 0, p = 118,
			m = { { 2447, 22, 3, 19, 0, 1900, "auction", 0, "Peacebloom" } }, t = {} },
	},
	buy = { { 2447, 19, 0, 1900, false, "Peacebloom" } },
}
AzerothCapitalAppData = { generated = mock.now - 600, basis = mock.now - 700, market = ns.Scan.Market(), prices = {}, deals = {},
	chars = { [guid] = { shopping = {}, posts = {}, crafts = {}, leveling = { alchemy = path } } } }
ns.db.settings.levelSure = 0
C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alchemy", skillLevel = 60, maxSkillLevel = 75 } end
mock.fire("TRADE_SKILL_SHOW")
local p = L.Path("Alchemy")
L.SendToBuy(p, "alchemy", L.Rows(p, 60, 75))
mock.fire("AUCTION_HOUSE_SHOW")
local function entry(id) for _, e in ipairs(Q.BuyList()) do if e.i == id then return e end end end
local e = entry(2447)
check(e and e.need == 19, "the path's materials on the Buy list")
-- Bought in the game's own window.
click(function() C_AuctionHouse.StartCommoditiesPurchase(2447, e.need) end)
mock.fire("COMMODITY_PRICE_UPDATED", 100, e.need * 100)
click(function() C_AuctionHouse.ConfirmCommoditiesPurchase(2447, e.need) end)
mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
mock.fire("AUCTION_HOUSE_CLOSED")
mock.now = mock.now + 120
L.ClearBuy()
L.SendToBuy(p, "alchemy", L.Rows(p, 60, 75)) -- sent again
mock.fire("AUCTION_HOUSE_SHOW")
local resent = entry(2447)
check(not resent or resent.need == 0, "sent again after buying them, the materials are not asked for again: " .. tostring(resent and resent.need))
mock.fire("AUCTION_HOUSE_CLOSED")
mock.fire("TRADE_SKILL_CLOSE")

-- An action the game kept for its own interface and refused to the addon
-- (a Hearthstone used from the bags, say): recorded with what was open,
-- said once in the news, so that a report names what to fix.
do
	AzerothCapitalDB.errors = {}
	mock.fire("ADDON_ACTION_BLOCKED", "SomeOtherAddon", "UseContainerItem()")
	check(#AzerothCapitalDB.errors == 0, "another addon's blocked action: not ours")
	mock.fire("ADDON_ACTION_FORBIDDEN", "AzerothCapital", "UseContainerItem()")
	local e = AzerothCapitalDB.errors[1]
	check(e and e.m:find("blocked: UseContainerItem()", 1, true) ~= nil, "ours: kept with the errors: " .. tostring(e and e.m))
	local item = ns.News and ns.News.Items(1)[1]
	check(item and item.kind == "alert" and item.text:find("UseContainerItem", 1, true) ~= nil and item.text:find("/ac feedback", 1, true) ~= nil,
		"and said in the news, with how to tell us: " .. tostring(item and item.text))
	-- It fails closed: with the auction house open, the addon stops writing
	-- in the game's windows; an errand at work stops and runs by itself no
	-- more; both said, with where to turn them back on.
	AzerothCapitalDB.settings.writeBoxes = nil
	check(ns.WriteBoxes(), "writing in the game's windows: on by default")
	ns.Errands.bankRunning = true
	ns.Blocked("AzerothCapital", "SetAmount()", { "auction", "bank errand" })
	check(not ns.WriteBoxes() and AzerothCapitalDB.settings.writeBoxes == false, "blocked with the auction house open: writing off")
	check(not ns.Errands.bankRunning and AzerothCapitalDB.auto.bank and AzerothCapitalDB.auto.bank.off, "the bank errand stopped and off by itself")
	local said = ns.News.Items(1)[1]
	check(said and said.text:find("Opzioni › Avanzate", 1, true) and said.text:find("scrittura nelle finestre del gioco", 1, true) and said.text:find("prelievo dalla banca", 1, true),
		"the news says what it turned off and where: " .. tostring(said and said.text))
	local off
	for _, e in ipairs(ns.News.Items(5)) do if e.key == "errand-off:bank" then off = e end end
	check(off ~= nil, "the errand's own turning off is said too, once")
	-- /ac feedback after a block: how to get the game's own record of it.
	check(ns.WasBlocked(), "a block of this version is known")
	ns.ShowFeedback()
	local hint = AzerothCapitalCopyBox and AzerothCapitalCopyBox.hint and AzerothCapitalCopyBox.hint:GetText() or ""
	check(hint:find("taintLog 2", 1, true) ~= nil and hint:find("taint.log", 1, true) ~= nil, "the feedback box says how to record the cause: " .. hint)
	AzerothCapitalDB.settings.writeBoxes = nil
	AzerothCapitalDB.auto.bank = nil
	AzerothCapitalDB.errors = {}
end

-- ------------------------------- a player's letter is not the auction house's
-- Anyone can send a letter with the subject of an expired or cancelled
-- auction, or goods against payment: neither says how your auctions ended,
-- and goods not paid for are not yours.
do
	local c = ns.Char()
	local inbox, posts, ends, mailEnds = mock.mail, c.posts, c.ends, c.mailEnds
	c.posts, c.ends, c.mailEnds = { "77:2447:5:100:" .. (mock.now - 3600) .. ":24:0::::f" }, {}, {}
	check(#ns.Auctions.Open(c, 2447) == 1, "an auction of yours is on sale")
	mock.mail = {
		{ money = 0, daysLeft = 30, sender = "Prank", player = true, subject = "Auction cancelled: Peacebloom", items = { { itemID = 2447, count = 1 } } },
		{ money = 0, daysLeft = 30, sender = "Prank", player = true, subject = "Auction expired: Peacebloom", items = { { itemID = 2447, count = 1 } } },
		{ money = 0, daysLeft = 3, sender = "Prank", cod = 500000, subject = "For you", items = { { itemID = 765, count = 20 } } },
	}
	mock.fire("MAIL_SHOW")
	ns.CaptureMail()
	check(#c.ends == 0 and #ns.Auctions.Open(c, 2447) == 1, "a player's letter ends no auction of yours: " .. table.concat(c.ends, " "))
	local held = {}
	for _, h in ipairs(c.mail) do held[h.i] = (held[h.i] or 0) + h.n end
	check(held[2447] == 2, "what a player sent you is yours")
	check(held[765] == nil, "goods to pay for are not held: " .. tostring(held[765]))
	mock.mail = { { money = 0, daysLeft = 30, subject = "Auction cancelled: Peacebloom", items = { { itemID = 2447, count = 5 } } } }
	ns.CaptureMail()
	check(#c.ends == 1, "the auction house's own letter still says it")
	mock.fire("MAIL_CLOSED")
	mock.mail, c.posts, c.ends, c.mailEnds = inbox, posts, ends, mailEnds
end

check(#mock.violations == 0, "restricted calls only in clicks, one per click: " .. table.concat(mock.violations, "; "))
io.write(string.format("security tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
