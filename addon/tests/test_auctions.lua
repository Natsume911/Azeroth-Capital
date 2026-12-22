-- Tests of the record of your own auctions (Auctions.lua), the time played
-- (Session.lua) and the length rule beside the sell window (Guard.lua),
-- against the simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_auctions.lua
--
-- Ends with a simulated month of auctions whose outcomes reach the addon
-- by every way the game tells them (the list of your auctions, invoices,
-- letters returning the goods, the game's messages): how many posts get
-- an outcome.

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

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
local A, G, P = ns.Auctions, ns.Guard, ns.Play
local c = ns.Char()

-- A post made inside a click (the game allows it only there).
local function post(itemID, qty, price, duration, auctionID)
	mock.containers[0][1] = { itemID = itemID, stackCount = qty }
	mock.hardware, mock.clickCalls = true, 0
	C_AuctionHouse.PostCommodity({ bag = 0, slot = 1 }, duration, qty, price)
	mock.hardware = false
	if auctionID then mock.fire("AUCTION_HOUSE_AUCTION_CREATED", auctionID) end
end

-- --------------------------------------------------------- the old names
do
	-- A save written before names were dropped: two sales alike to two
	-- buyers (copy 1 of their keys each), one alike as copy 2.
	local db = { characters = { x = { invoices = {
		{ kind = "sale", item = "Elixir", n = 5, amount = 100, who = "Abc", at = 3600 * 7, id = "sale|Elixir|5|100|Abc|7#1" },
		{ kind = "sale", item = "Elixir", n = 5, amount = 100, who = "Xyz", at = 3600 * 7, id = "sale|Elixir|5|100|Xyz|7#1" },
		{ kind = "sale", item = "Elixir", n = 5, amount = 100, who = "Abc", at = 3600 * 7, id = "sale|Elixir|5|100|Abc|7#2" },
		{ kind = "purchase", item = "Herb", n = 2, amount = 9, at = 3600 * 8 },
	} } } }
	ns.ForgetNames(db)
	local inv = db.characters.x.invoices
	check(inv[1].who == nil and inv[2].who == nil and inv[3].who == nil, "names removed from the invoices")
	check(inv[1].id == "sale|Elixir|5|100||7#1" and inv[2].id == "sale|Elixir|5|100||7#2" and inv[3].id == "sale|Elixir|5|100||7#3", "ids without names, copies numbered again: " .. inv[2].id)
	check(inv[4].id == nil, "an invoice saved before ids keeps none")
	check(db.noNames == true, "done once")
end

-- ------------------------------------------------------------ a post
do
	mock.now = mock.now + 60
	post(2447, 20, 150, 3, 9001)
	local p = A.Posts(c)
	check(#p == 1 and p[1].id == 9001 and p[1].item == 2447 and p[1].qty == 20 and p[1].price == 150 and p[1].hours == 24, "a post recorded with the game's id: " .. tostring(c.posts[1]))
	check(p[1].deposit == 15 * 20 and p[1].house == "f", "with its deposit and house")
	check(#mock.violations == 0, "no restricted call outside a click")
	check(#A.Open(c, 2447) == 1, "open until an outcome")
	-- A refused post goes.
	post(2447, 5, 140, 2)
	mock.fire("AUCTION_HOUSE_SHOW_ERROR")
	check(#A.Posts(c) == 1, "a refused post is not kept")
	-- The game's message: sold (the count comes with the invoice).
	mock.itemNames = { ["Peacebloom"] = 2447 }
	mock.fire("CHAT_MSG_SYSTEM", "A buyer has been found for your auction of Peacebloom.")
	local e = A.Ends(c)
	check(#e == 1 and e[1].id == 9001 and e[1].outcome == "s" and e[1].qty == 0 and e[1].source == "y", "the game's message names the auction: " .. tostring(c.ends[1]))
	mock.fire("CHAT_MSG_SYSTEM", "A buyer has been found for your auction of Peacebloom.")
	check(#A.Ends(c) == 1, "the same message twice is one outcome")
	check(A.MessageKind("Your auction of Peacebloom has expired.") == "e", "an expiry message")
	check(A.ReturnKind("Auction expired: Peacebloom") == "e" and A.ReturnKind("Auction cancelled: Peacebloom") == "c" and A.ReturnKind("Hello") == nil, "letters returning goods, by subject")
	check(P.Day(c).posts >= 1, "posts counted in the day's play")
end

-- ------------------------------------- a post the game never confirms
-- Only a post the game says it created goes in the record: one the server
-- never answered is no open auction (it would take a later sale). The
-- server answers posts in turn; a post waiting for the player's
-- confirmation waits for it; several posted at once are kept when the
-- last is created.
do
	local before = #A.Posts(c)
	mock.now = mock.now + 60
	post(765, 5, 140, 2)
	check(#A.Posts(c) == before, "a post not confirmed yet: not in the record")
	mock.now = mock.now + 40
	post(765, 7, 130, 2, 9100)
	local p = A.Posts(c)
	check(#p == before + 1 and p[#p].id == 9100 and p[#p].qty == 7 and p[#p].price == 130, "the server never answered the first: the next answer is the next post's own: " .. tostring(c.posts[#c.posts]))
	local open = A.Open(c, 765)
	check(#open == 1 and open[1].id == 9100, "only the auction that exists is open")
	check(A.Resolve(c, 765, 5, "s", mock.now + 600, 140) == 9100, "a sale goes to the auction that exists, never to a post that is none")
	-- Two posts before either answer: each answer in turn.
	post(765, 3, 120, 3)
	post(765, 4, 125, 3)
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9101)
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9102)
	p = A.Posts(c)
	check(p[#p - 1].id == 9101 and p[#p - 1].qty == 3 and p[#p].id == 9102 and p[#p].qty == 4, "two posts, two answers, in turn")
	-- The game asks the player to confirm: the post waits for it.
	post(765, 2, 110, 3)
	mock.fire("AUCTION_HOUSE_POST_WARNING")
	mock.now = mock.now + 45
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9103)
	p = A.Posts(c)
	check(p[#p].id == 9103 and p[#p].qty == 2, "confirmed by the player 45 s later: kept")
	post(765, 2, 110, 3)
	mock.fire("AUCTION_HOUSE_POST_WARNING")
	mock.fire("AUCTION_HOUSE_CLOSED")
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9104)
	p = A.Posts(c)
	check(p[#p].id == 9103, "the window closed before the player confirmed: never an auction")
	-- Several at once (the game's multisell): kept when the last is created.
	local n = #p
	post(765, 3, 100, 3)
	mock.fire("AUCTION_MULTISELL_START", 3)
	mock.fire("AUCTION_MULTISELL_UPDATE", 1, 3)
	check(#A.Posts(c) == n, "the game still posts them: not yet")
	mock.now = mock.now + 40
	mock.fire("AUCTION_MULTISELL_UPDATE", 3, 3)
	p = A.Posts(c)
	check(#p == n + 1 and p[#p].qty == 3 and p[#p].price == 100, "the last created: kept")
	post(765, 4, 100, 3)
	mock.fire("AUCTION_MULTISELL_START", 4)
	mock.fire("AUCTION_MULTISELL_UPDATE", 2, 4)
	mock.fire("AUCTION_MULTISELL_FAILURE")
	p = A.Posts(c)
	check(#p == n + 2 and p[#p].qty == 2, "stopped half-way: the two created")
	check(#A.sent == 0 and #mock.violations == 0, "nothing left waiting; every post the player's click")
end

-- ------------------------------------------------- the length of a post
do
	-- 10 s a unit on sale, 40 a day sold, a merchant price of 5 s.
	ns.GetPrice = function(id) if id == 118 then return 1000, 1000, 40 end return nil end
	local d = G.Duration(118, 4, 1000)
	check(d and (d.best == 24 or d.best == 8 or d.best == 2) and #d.per == 3, "the length rule answers with the app's prices")
	local a = G.Assess({ price = 1000, qty = 4, cut = 0.05, hours = 8, duration = d })
	local line
	for _, l in ipairs(a.lines) do if has(l.text, "Metti ") then line = l end end
	check(line and has(line.text, "Metti " .. d.best .. " h") and has(line.text, "vende in circa"), "the guard's line: the length, the hours: " .. tostring(line and line.text))
	check(line and line.level == (d.best == 8 and "ok" or "warn"), "a warning when the window's length is another")
	local Q = ns.Queue
	AzerothCapitalAppData = { market = "eu/normal/alliance", prices = {}, sell = { [118] = { d = 8, p = 7, t = 5, q = 4 } } }
	check(Q.AdvisedDuration(118, 4, 1000) == 2, "the app's sell table first (8 h is id 2)")
	AzerothCapitalAppData = nil
end

-- ------------------------------------------------------- time played
do
	local before = P.Day(c).seconds
	mock.now = mock.now + 120
	mock.fire("AUCTION_HOUSE_SHOW")
	mock.now = mock.now + 300
	mock.fire("AUCTION_HOUSE_CLOSED")
	local d = P.Day(c)
	check(d.auction == 300 and d.seconds >= before + 300, "time with the auction house and in game: " .. d.auction .. " " .. d.seconds)
	check(d.hours > 0, "the hours present")
	mock.now = mock.now + 2 * 3600
	P.Tick()
	check(P.Day(c).seconds <= d.seconds + P.GAP, "a long pause is not play")
	check(P.SessionsPerDay(c) == nil, "a day is too few to say how often the player comes")
end

-- ------------------------------------------------ deposit rates, undercuts
do
	ns.db.depositRates = { faction = { 0.05, 0.2, nil } }
	local r = G.DepositRates(false)
	check(r[1] == 0.05 and r[2] == 0.2 and r[3] == 0.60, "deposit rates seen, else the schedule")
	c.auctions = { { i = 4000, n = 1 } }
	ns.History.CountUndercuts("eu/normal/alliance", { [4000] = { 100 }, [5000] = { 9 } }, { [4000] = { 99 }, [5000] = { 8 } })
	ns.History.CountUndercuts("eu/normal/alliance", { [4000] = { 99 } }, { [4000] = { 99 } })
	check(ns.db.under["eu/normal/alliance"][4000] == "2:1" and ns.db.under["eu/normal/alliance"][5000] == nil, "undercuts counted for the items you sell")
end

-- ------------------------------------- what the goods on sale should bring
do
	local posts, ends, getPrice = c.posts, c.ends, ns.GetPrice
	ns.GetPrice = function(id) if id == 2447 then return 90, 100, 5 end end
	local at = ns.Now()
	local function rec(id, item, qty, price, when, house) return table.concat({ id, item, qty, price, when, 24, 0, "", "", "", house }, ":") end
	c.ends = {}
	c.posts = { rec(1, 2447, 10, 100, at, "f") }
	check(A.Coming() == 950, "ten at 100, the house's 5% taken: " .. tostring(A.Coming()))
	c.posts = { rec(1, 2447, 10, 100, at, "n") }
	check(A.Coming() == 850, "at Blackwater 15% is")
	c.posts = { rec(1, 2447, 10, 125, at, "f"), rec(2, 2447, 10, 126, at, "f"), rec(3, 9999, 10, 100, at, "f") }
	check(A.Coming() == math.floor(1250 * 0.95), "a price past 1.25 times the usual one, and an item with no price known, count for nothing: " .. tostring(A.Coming()))
	c.posts = { rec(1, 2447, 10, 100, at - 25 * 3600, "f") }
	check(A.Coming() == 0, "its time is over")
	c.posts, c.ends = { rec(1, 2447, 10, 100, at, "f") }, { table.concat({ 1, 2447, 10, "s", at, "m" }, ":") }
	check(A.Coming() == 0, "sold: no more on its way")
	c.posts, c.ends, ns.GetPrice = posts, ends, getPrice
end

-- -------------------------------------- a simulated month of auctions
-- 300 auctions of 20 items over a month; each outcome reaches the addon one
-- way: the list of your auctions (sold, or gone after its time), an
-- invoice, a letter returning the goods (expired, or cancelled with the
-- game's own button), the game's message; a few never (the player did
-- not come back).
do
	local seed = 12345
	local function rand()
		seed = (seed * 1103515245 + 12345) % 2147483648
		return seed / 2147483648
	end
	c.posts, c.ends, c.mailEnds = {}, {}, {}
	mock.itemNames = {}
	for k = 1, 20 do mock.itemNames["Good " .. k] = 60000 + k end
	local n, ways = 300, {}
	for i = 1, n do
		mock.now = mock.now + 2000
		local item = 60000 + (i % 20) + 1
		local name = "Good " .. (i % 20 + 1)
		local id = 100000 + i
		post(item, 5, 1000, 3, id)
		local r = rand()
		local way
		if r < 0.40 then
			way = "list"
			mock.fire("AUCTION_HOUSE_SHOW")
			mock.owned = { { auctionID = id, itemKey = { itemID = item }, quantity = 5, buyoutAmount = 1000, status = 1 } }
			mock.fire("OWNED_AUCTIONS_UPDATED")
			mock.fire("AUCTION_HOUSE_CLOSED")
		elseif r < 0.62 then
			way = "invoice"
			mock.now = mock.now + 3600
			mock.mail = { { money = 4750, daysLeft = 30, items = {}, invoice = { "seller", name, "Somebody", 5000, 5000, 0, 250, 0, 0, 0, 5 } } }
			mock.fire("MAIL_SHOW")
			mock.fire("MAIL_INBOX_UPDATE")
			mock.fire("MAIL_CLOSED")
		elseif r < 0.82 then
			way = "letter"
			mock.now = mock.now + 25 * 3600
			mock.mail = { { money = 0, daysLeft = 30, subject = "Auction expired: " .. name, items = { { itemID = item, count = 5 } } } }
			mock.fire("MAIL_SHOW")
			mock.fire("MAIL_INBOX_UPDATE")
			mock.fire("MAIL_CLOSED")
			mock.now = mock.now - 25 * 3600
		elseif r < 0.87 then
			way = "gone"
			mock.fire("AUCTION_HOUSE_SHOW")
			mock.owned = { { auctionID = id, itemKey = { itemID = item }, quantity = 5, buyoutAmount = 1000, status = 0, timeLeftSeconds = 3600 } }
			mock.fire("OWNED_AUCTIONS_UPDATED")
			mock.fire("AUCTION_HOUSE_CLOSED")
			mock.now = mock.now + 2 * 3600
			mock.fire("AUCTION_HOUSE_SHOW")
			mock.owned = {}
			mock.fire("OWNED_AUCTIONS_UPDATED")
			mock.fire("AUCTION_HOUSE_CLOSED")
			mock.now = mock.now - 2 * 3600
		elseif r < 0.92 then
			way = "cancel"
			-- Cancelled with the game's own button: the goods come back by
			-- mail an hour later, the letter says so.
			mock.now = mock.now + 3600
			mock.mail = { { money = 0, daysLeft = 30, subject = "Auction cancelled: " .. name, items = { { itemID = item, count = 5 } } } }
			mock.fire("MAIL_SHOW")
			mock.fire("MAIL_INBOX_UPDATE")
			mock.fire("MAIL_CLOSED")
			mock.now = mock.now - 3600
		elseif r < 0.97 then
			way = "message"
			mock.fire("CHAT_MSG_SYSTEM", "A buyer has been found for your auction of " .. name .. ".")
		else
			way = "never"
		end
		ways[way] = (ways[way] or 0) + 1
	end
	mock.now = mock.now + 2 * 86400
	local known, due = A.Coverage(c)
	local share = due > 0 and known / due or 0
	io.write(string.format("simulated month: %d auctions due, %d with an outcome (%.1f %%); by way: list %d, invoice %d, letter %d, gone %d, cancel %d, message %d, never %d\n",
		due, known, share * 100, ways.list or 0, ways.invoice or 0, ways.letter or 0, ways.gone or 0, ways.cancel or 0, ways.message or 0, ways.never or 0))
	check(due >= 290, "the month's auctions kept: " .. due)
	check(share >= 0.95, string.format("at least 95 %% of the posts get an outcome: %.3f", share))
	check(#mock.violations == 0, "no restricted call outside a click: " .. table.concat(mock.violations, ", "))
	-- No other player's name anywhere in what is saved.
	local text = mock.serialize("AzerothCapitalDB", AzerothCapitalDB)
	check(not text:find("Somebody", 1, true), "no other player's name in the saved file")
end

io.write(string.format("auction record tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
