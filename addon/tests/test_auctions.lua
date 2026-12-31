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
	-- An older client's message in the chat: sold (the count comes with
	-- the invoice).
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

-- ----------------------------- the answers of the game, each to its post
-- The game will not have a post, asks about it (after the call or inside
-- it), says an error about something else, or makes several auctions of
-- one post: every auction stays with the post it is of.
do
	local E = Enum.AuctionHouseError
	-- The records made since the last look, as "id item x units".
	local seen = #A.Posts(c)
	local function made()
		mock.now = mock.now + 60
		local out, p = {}, A.Posts(c)
		for k = seen + 1, #p do out[#out + 1] = p[k].id .. " " .. p[k].item .. "x" .. p[k].qty end
		seen = #p
		return table.concat(out, ", ")
	end
	made()
	-- Refused with its reason in the game's window: no auction.
	post(118, 5, 100, 3)
	mock.fire("AUCTION_HOUSE_POST_ERROR")
	mock.now = mock.now + 5
	post(765, 20, 50, 3, 9201)
	mock.now = mock.now + 5
	post(2447, 10, 70, 3, 9202)
	local got = made()
	check(got == "9201 765x20, 9202 2447x10", "a post the game will not have is no auction, and takes no other's: " .. got)
	-- The same, said inside the call, a post before it still waiting.
	post(118, 5, 100, 3)
	mock.now = mock.now + 2
	mock.postSays = { "AUCTION_HOUSE_POST_ERROR" }
	post(765, 20, 50, 3)
	mock.now = mock.now + 1
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9203)
	post(2447, 10, 70, 3, 9204)
	got = made()
	check(got == "9203 118x5, 9204 2447x10", "refused inside the call: that post, not the one before: " .. got)
	-- The question inside the call: the post before is not the one that waits
	-- for the player.
	post(118, 5, 100, 3)
	mock.now = mock.now + 2
	mock.postSays = { "AUCTION_HOUSE_POST_WARNING" }
	post(765, 20, 50, 3)
	mock.now = mock.now + 1
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9205)
	mock.now = mock.now + 45
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9206)
	got = made()
	check(got == "9205 118x5, 9206 765x20", "asked inside the call: both kept, each with its own: " .. got)
	mock.postSays = { "AUCTION_HOUSE_POST_WARNING" }
	post(118, 5, 100, 3)
	mock.now = mock.now + 5
	post(765, 20, 50, 3, 9207)
	got = made()
	check(got == "9207 765x20", "turned down by the player: never an auction, and the next has its own: " .. got)
	-- Errors about something else leave the post waiting.
	post(118, 5, 100, 3)
	mock.fire("AUCTION_HOUSE_SHOW_ERROR", E.HigherBid)
	check(#A.sent == 1 and A.Sending()[118] == 5, "somebody bid more on another auction: the post still waits")
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9208)
	post(118, 5, 100, 3)
	mock.fire("AUCTION_HOUSE_SHOW_ERROR", E.BoundItem)
	check(#A.sent == 0, "an error about the post: gone")
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9209)
	-- One that can be about anything: not counted as sent, but its auction is
	-- still known should it come.
	post(118, 5, 100, 3)
	mock.fire("AUCTION_HOUSE_SHOW_ERROR", E.IsBusy)
	check(#A.sent == 0, "an error that can be about the post: not counted as sent")
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9210)
	got = made()
	check(got == "9208 118x5, 9210 118x5", "it was about something else: its auction is kept: " .. got)
	-- Several of one post: once, all of them, whatever the game says first.
	for _, countFirst in ipairs({ false, true }) do
		mock.postSays = { "AUCTION_MULTISELL_START", 3 }
		post(11980, 3, 200000, 3)
		mock.makeSeveral({ 9211, 9212, 9213 }, countFirst)
		mock.now = mock.now + 2
		post(765, 20, 50, 3, 9214)
		got = made()
		check(got == "0 11980x3, 9214 765x20", "several of one post: one record of the three, under no id, and the next has its own: " .. got)
	end
	-- Several, stopped by an error: those made.
	post(11980, 3, 200000, 3)
	mock.fire("AUCTION_MULTISELL_START", 3)
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", 9215)
	mock.fire("AUCTION_MULTISELL_UPDATE", 1, 3)
	mock.fire("AUCTION_HOUSE_SHOW_ERROR", E.NotEnoughMoney)
	mock.fire("AUCTION_MULTISELL_FAILURE")
	got = made()
	check(got == "0 11980x1", "stopped by an error: the one made: " .. got)

	-- The client knows the auction it says was created: the post of its item.
	local owned = mock.owned
	mock.owned = { { auctionID = 9220, itemKey = { itemID = 2447 }, quantity = 10, buyoutAmount = 70, status = 0, timeLeftSeconds = 86400 } }
	post(765, 20, 50, 3) -- (the server never says what came of it)
	mock.now = mock.now + 2
	post(2447, 10, 70, 3, 9220)
	got = made()
	check(got == "9220 2447x10" and #A.sent == 0, "the auction's own item, not the oldest post: " .. got)
	-- It did not yet: put right when the house lists your auctions.
	mock.owned = {}
	post(765, 20, 50, 3)
	mock.now = mock.now + 2
	post(2447, 10, 70, 3, 9221)
	mock.now = mock.now + 2
	post(118, 5, 100, 3, 9222)
	got = made()
	check(got == "9221 765x20, 9222 2447x10", "nobody can tell yet: " .. got)
	c.ties = c.ties or {}
	c.ties[9222] = { 7, mock.now }
	local list = { { i = 2447, n = 10, a = 9221, p = 70 }, { i = 118, n = 5, a = 9222, p = 100 } }
	C_AuctionHouse.HasFullOwnedAuctionResults = function() return false end
	A.FromOwnedList({}, list, mock.now)
	check(#A.Posts(c) == seen, "half a list says nothing of the rest")
	C_AuctionHouse.HasFullOwnedAuctionResults = nil
	A.FromOwnedList({}, list, mock.now)
	local p = A.Posts(c)
	check(#p == seen - 1 and p[#p].id == 9221 and p[#p].item == 2447, "the list of your auctions puts it right: the post that never was goes, the other has its own id")
	check(c.ties[9221] and c.ties[9221][1] == 7 and c.ties[9222] == nil, "with what was noted of it")
	mock.owned = owned
	mock.now = mock.now + 60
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
	-- Half of the times within: hours for two days, then days.
	local slow = G.Assess({ price = 1000, qty = 100, cut = 0.05, hours = 8, duration = G.Duration(118, 100, 1000) })
	local days
	for _, l in ipairs(slow.lines) do days = days or l.text:match("vende in circa (%d+) giorni") end
	check(tonumber(days) == math.floor(G.Duration(118, 100, 1000).hours / 24 + 0.5) and tonumber(days) > 2, "more than two days' sales at once: said in days, " .. tostring(days))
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

-- ------------------------------------------------------------ «it sold»
-- The client tells a sale by a notice of its own, wherever the player is:
-- the exact auction closes, one line says the item, the gold after the
-- cut and what waits at the mailbox, and the letter that follows is about
-- the same auction.
do
	local posts, ends, seen = c.posts, c.ends, c.seen.mail
	c.posts, c.ends, c.mailSales, c.seen.mail = {}, {}, nil, 0
	A.fresh, ns.News.session, AzerothCapitalDB.news = {}, {}, {}
	-- Timers held: the sales that arrive together are said once.
	local after, held = C_Timer.After, {}
	C_Timer.After = function(s, f) if s == A.TOGETHER then held[#held + 1] = f else after(s, f) end end
	local function later() local list = held held = {} for _, f in ipairs(list) do f() end end
	local function lines() local out = {} for _, x in ipairs(ns.News.Items()) do if x.key == "sale" then out[#out + 1] = x.text end end return out end
	mock.itemNames = { ["Test Sword"] = 1728, ["Peacebloom"] = 2447, ["Test Ring"] = 11980 }
	post(1728, 1, 450000, 3, 7001)
	mock.now = mock.now + 10
	post(1728, 1, 450000, 3, 7002)
	mock.now = mock.now + 10
	post(2447, 20, 100, 3, 7003)
	mock.now = mock.now + 10
	post(11980, 1, 200000, 3, 7004)
	check(A.Waiting().n == 0 and A.Waiting().gold == 0, "nothing sold yet")
	-- The second sword, not the first.
	mock.now = mock.now + 600
	mock.onScreen = {}
	mock.auctionNotice("AuctionSold", "Test Sword", 7002)
	local e = A.Ends(c)
	check(#e == 1 and e[1].id == 7002 and e[1].outcome == "s" and e[1].qty == 1 and e[1].source == "y", "the exact auction, by its id: " .. tostring(c.ends[1]))
	local open = A.Open(c, 1728)
	check(#open == 1 and open[1].id == 7001, "the other sword is still on sale")
	check(#lines() == 0, "said once those that come together have come")
	later()
	check(#lines() == 1 and lines()[1] == "Venduto: Test Sword, 42g 75s · in arrivo alla cassetta", "the item and its gold after the cut: " .. tostring(lines()[1]))
	check(has(table.concat(mock.onScreen, "\n"), "Venduto: Test Sword"), "on screen too")
	local w = A.Waiting()
	check(w.n == 1 and w.gold == 427500 and w.upTo == 427500, "one sale waits: " .. w.n .. " " .. w.gold)
	-- The chat's message would be the same sale again: left alone.
	mock.fire("CHAT_MSG_SYSTEM", "A buyer has been found for your auction of Test Sword.")
	check(#A.Ends(c) == 1, "a chat message after the notice: the same sale, not another")
	-- Two together: a ring and part of a stack (how much, nobody says).
	mock.now = mock.now + 60
	mock.auctionNotice("AuctionSold", "Test Ring", 7004)
	mock.auctionNotice("AuctionSold", "Peacebloom", 7003)
	later()
	check(#lines() == 1 and lines()[1] == "Vendute 2 aste: fino a 19g 19s · in tutto fino a 61g 94s alla cassetta (3 vendite)", "two in one line, and all that waits: " .. tostring(lines()[1]))
	w = A.Waiting()
	check(w.n == 3 and w.gold == 427500 + 190000 + 95 and w.upTo == 427500 + 190000 + 1900, "a stack: one unit is sure, all of it at most: " .. w.gold .. " " .. w.upTo)
	check(#A.Open(c, 2447) == 1, "and what is left of it is still on sale")
	mock.auctionNotice("AuctionSold", "Peacebloom", 7003)
	check(#A.Ends(c) == 3, "the same stack again before its letter: one record")
	held, A.fresh = {}, {}
	-- An expiry, and a notice with nothing to go by.
	mock.now = mock.now + 24 * 3600
	mock.auctionNotice("AuctionExpired", "Test Sword", 7001)
	mock.auctionNotice("AuctionRemoved")
	mock.auctionNotice("AuctionOutbid", "Test Sword", 7001)
	e = A.Ends(c)
	check(#e == 4 and e[4].id == 7001 and e[4].outcome == "e", "expired: that auction: " .. tostring(c.ends[4]))
	later()
	check(#lines() == 1 and has(lines()[1], "Vendute 2 aste"), "only a sale is said")
	-- The mailbox, opened with nothing collected by itself: the letters are
	-- about the same auctions, never others.
	AzerothCapitalDB.settings.autoMail = false
	post(1728, 1, 450000, 3, 7005)
	mock.now = mock.now + 60
	mock.mail = {
		{ money = 427500, daysLeft = 29, items = {}, invoice = { "seller", "Test Sword", "Somebody", 450000, 450000, 0, 22500, 0, 0, 0, 1 } },
		{ money = 190000, daysLeft = 29, items = {}, invoice = { "seller", "Test Ring", "Somebody", 200000, 200000, 0, 10000, 0, 0, 0, 1 } },
		{ money = 475, daysLeft = 29, items = {}, invoice = { "seller", "Peacebloom", "Somebody", 500, 500, 0, 25, 0, 0, 0, 5 } },
		{ money = 0, daysLeft = 30, subject = "Auction expired: Test Sword", items = { { itemID = 1728, count = 1 } } },
	}
	mock.fire("MAIL_SHOW")
	mock.fire("MAIL_INBOX_UPDATE")
	local letters = {}
	for _, x in ipairs(A.Ends(c)) do if x.source == "m" then letters[#letters + 1] = x.id .. x.outcome end end
	table.sort(letters)
	check(table.concat(letters, " ") == "7001e 7002s 7003s 7004s", "each letter on the auction the game told of: " .. table.concat(letters, " "))
	check(#A.Open(c, 1728) == 1 and A.Open(c, 1728)[1].id == 7005, "the sword posted since is still on sale")
	w = A.Waiting()
	check(w.n == 3 and w.gold == 427500 + 190000 + 475 and w.upTo == w.gold, "in the mailbox and not taken: the letters' own gold: " .. w.n .. " " .. w.gold)
	table.remove(mock.mail, 1)
	mock.fire("MAIL_INBOX_UPDATE")
	check(A.Waiting().n == 2 and A.Waiting().gold == 190475, "one taken: the rest")
	mock.mail = {}
	mock.fire("MAIL_INBOX_UPDATE")
	mock.fire("MAIL_CLOSED")
	check(A.Waiting().n == 0 and c.mailSales == nil, "all taken: nothing waits")
	-- More of the stack sells: another sale, another letter.
	mock.now = mock.now + 60
	c.posts[3] = c.posts[3]:gsub(":24:", ":48:")
	mock.auctionNotice("AuctionSold", "Peacebloom", 7003)
	check(A.Waiting().n == 1 and A.Waiting().upTo == 1900, "the same stack after its letter: sold again")
	later()
	mock.mail = { { money = 1425, daysLeft = 30, items = {}, invoice = { "seller", "Peacebloom", "Somebody", 1500, 1500, 0, 75, 0, 0, 0, 15 } } }
	mock.fire("MAIL_SHOW")
	mock.fire("MAIL_INBOX_UPDATE")
	mock.mail = {}
	mock.fire("MAIL_INBOX_UPDATE")
	mock.fire("MAIL_CLOSED")
	check(#A.Open(c, 2447) == 0, "5 and 15 of its 20: over")
	-- In a fight it waits for the end; off, nothing is said and all is kept.
	local free, fighting = InCombatLockdown, true
	InCombatLockdown = function() return fighting end
	ns.News.session, AzerothCapitalDB.news = {}, {}
	mock.auctionNotice("AuctionSold", "Test Sword", 7005)
	later()
	check(#lines() == 0, "in a fight: not yet")
	fighting = false
	mock.fire("PLAYER_REGEN_ENABLED")
	check(#lines() == 1, "said when it ends")
	InCombatLockdown = free
	local item
	for _, it in ipairs(ns.Options.ITEMS) do if it.key == "saleLine" then item = it end end
	check(item and item.state() == true, "the option is on by default")
	item.set(false)
	ns.News.session, AzerothCapitalDB.news = {}, {}
	post(11980, 1, 200000, 3, 7006)
	mock.auctionNotice("AuctionSold", "Test Ring", 7006)
	later()
	check(#lines() == 0 and A.Waiting().n == 2, "off: nothing said, the sale is kept")
	item.set(true)
	check(AzerothCapitalDB.settings.saleLine == nil, "on again")
	-- Several posted at once have no id in the record: each sale is one.
	c.posts, c.ends = {}, {}
	post(11980, 3, 200000, 3)
	mock.fire("AUCTION_MULTISELL_START", 3)
	mock.fire("AUCTION_MULTISELL_UPDATE", 3, 3)
	mock.auctionNotice("AuctionSold", "Test Ring", 8001)
	mock.auctionNotice("AuctionSold", "Test Ring", 8002)
	w = A.Waiting()
	check(w.n == 2 and w.gold == 380000 and w.upTo == 380000, "two of three alike sold: " .. w.n .. " " .. w.gold)
	ns.SetLanguage("en")
	check(A.SaleText({ { id = 1, name = "Test Ring", gold = 190000, sure = true } }, w) == "Sold: Test Ring, 19g · 38g in all at the mailbox (2 sales)", "in English: " .. A.SaleText({ { id = 1, name = "Test Ring", gold = 190000, sure = true } }, w))
	check(A.SaleText({ { id = 0, name = "Test Ring" } }) == "Sold: Test Ring · on its way to the mailbox", "a price nobody knows is not made up")
	ns.SetLanguage("it")
	held, A.fresh = {}, {}
	C_Timer.After = after
	mock.mail = {}
	AzerothCapitalDB.settings.autoMail = nil
	c.posts, c.ends, c.mailSales, c.seen.mail = posts, ends, nil, seen
end

-- ---------------------------------------------- over while nobody looked
do
	local posts, ends, read = c.posts, c.ends, c.seen.mail
	local at = ns.Now()
	local function rec(id, item, qty, price, when, hours, house) return table.concat({ id, item, qty, price, when, hours, 0, "", "", "", house or "f" }, ":") end
	local H = 3600
	c.seen.mail = at - 40 * H
	c.posts = { rec(1, 2447, 10, 100, at - 30 * H, 24), rec(2, 1728, 1, 10000, at - 9 * H, 8, "n"), rec(3, 1728, 1, 10000, at - 5 * H, 24), rec(4, 11980, 1, 500, at - 30 * H, 24), rec(5, 11980, 1, 500, at - 30 * H, 24) }
	c.ends = { table.concat({ 4, 11980, 1, "e", at - 6 * H, "y" }, ":"), table.concat({ 5, 11980, 1, "s", at - 6 * H, "y" }, ":") }
	local a = A.EndedAway()
	check(a.n == 2 and a.upTo == 950 + 8500, "two are over and nobody told how: at most: " .. a.n .. " " .. a.upTo)
	check(A.Waiting().n == 1 and A.Waiting().gold == 475, "the one known sold waits")
	-- The mailbox read an hour after the first was over: it had its word.
	c.seen.mail = at - 4 * H
	a = A.EndedAway()
	check(a.n == 1 and a.upTo == 8500, "a mailbox read since: only the later one: " .. a.n)
	c.seen.mail = at
	check(A.EndedAway().n == 0 and A.Waiting().n == 0, "read just now: nothing is left to say")
	-- Part of a stack known sold, the rest not known.
	c.seen.mail = at - 40 * H
	c.posts, c.ends = { rec(1, 2447, 10, 100, at - 30 * H, 24) }, { table.concat({ 1, 2447, 4, "s", at - 28 * H, "m" }, ":") }
	check(A.EndedAway().upTo == 570, "four of ten sold: the other six at most: " .. A.EndedAway().upTo)
	-- Three posted at once (no id), two known.
	c.posts, c.ends = { rec(0, 1728, 2, 10000, at - 30 * H, 24) }, { table.concat({ 0, 1728, 1, "s", at - 28 * H, "m" }, ":"), table.concat({ 8009, 1728, 1, "e", at - 6 * H, "y" }, ":") }
	check(A.EndedAway().n == 0, "both ends known by the item")
	-- What is sold and not collected still comes to the player.
	c.posts, c.ends = { rec(1, 1728, 1, 10000, at - H, 24) }, { table.concat({ 1, 1728, 1, "s", at - 60, "y" }, ":") }
	c.seen.mail = at - 40 * H
	check(A.Coming() == 9500, "sold, not collected: still on its way: " .. A.Coming())
	c.posts, c.ends, c.seen.mail = posts, ends, read
end

-- --------------------------------- what waits on the other characters
do
	local S, chars = ns.Session, AzerothCapitalDB.characters
	local at, H, D = ns.Now(), 3600, 86400
	local function rec(id, item, qty, price, when) return table.concat({ id, item, qty, price, when, 24, 0, "", "", "", "f" }, ":") end
	local before = S.OtherLines()
	check(#before == 0, "alone: nothing to say: " .. table.concat(before, " / "))
	local names = C_Spell and C_Spell.GetSpellName
	C_Spell = C_Spell or {}
	C_Spell.GetSpellName = function(id) return id == 11479 and "Transmute: Iron to Gold" or nil end
	-- Two letters read and left there, an auction over since.
	chars["Player-1-AA"] = { name = "Bramtest", seen = { mail = at - 3 * D }, mailSales = { n = 2, gold = 120000 }, posts = { rec(1, 1728, 1, 30000, at - 2 * D) } }
	-- A transmute ready again, another still running.
	chars["Player-1-BB"] = { name = "Dorntest", seen = {}, cooldowns = { [11479] = at - H, [11480] = at + H } }
	-- Seen forty days ago: its letters are gone, and maybe the character.
	chars["Player-1-CC"] = { name = "Oldtest", seen = { mail = at - 60 * D }, mailSales = { n = 1, gold = 5000 }, posts = { rec(1, 1728, 1, 10000, at - 40 * D) }, cooldowns = { [11479] = at - 40 * D } }
	-- Its mailbox read since: nothing.
	chars["Player-1-DD"] = { name = "Seentest", seen = { mail = at }, posts = { rec(1, 1728, 1, 10000, at - 2 * D) } }
	local lines = S.OtherLines()
	check(#lines == 2 and lines[1] == "Bramtest: 2 aste vendute, 12g · 1 asta finita, fino a 2g 85s", "the most gold first: " .. tostring(lines[1]))
	check(lines[2] == "Dorntest: di nuovo pronto: Transmute: Iron to Gold", "a cooldown over: " .. tostring(lines[2]))
	-- One news at login, on hover of Today's first line; nothing in chat.
	mock.printed = {}
	S.LoginNews()
	local said
	for _, e in ipairs(ns.News.Items(20)) do if e.key == "others" then said = e.text end end
	check(said == "Altri personaggi - " .. lines[1] .. "; " .. lines[2] and #mock.printed == 0, "the login's news: " .. tostring(said))
	local tip = ns.Terminal.HeaderTip()
	check(tip[#tip] == lines[2] and tip[#tip - 1] == lines[1] and tip[#tip - 2] == "Altri personaggi:", "the hover: " .. tostring(tip[#tip]))
	ns.SetLanguage("en")
	check(S.OtherLines()[1] == "Bramtest: 2 auctions sold, 12g · 1 auction ended, up to 2g 85s", "in English: " .. S.OtherLines()[1])
	ns.SetLanguage("it")
	-- Collected with that character: the news goes.
	chars["Player-1-AA"], chars["Player-1-BB"], chars["Player-1-CC"], chars["Player-1-DD"] = nil, nil, nil, nil
	S.LoginNews()
	said = nil
	for _, e in ipairs(ns.News.Items(20)) do if e.key == "others" then said = e.text end end
	check(said == nil, "nothing waits any more: no news")
	C_Spell.GetSpellName = names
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
			mock.auctionNotice("AuctionSold", name, id)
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

-- ------------------------------------------------- a busy seller's tries
-- The guard holds a price for an item's first two auctions that expire.
-- With 210 posts a day the record (400 posts) has lost the first of them by
-- the time the second runs out: the count is kept apart.
do
	c.posts, c.ends, c.unsold = {}, {}, nil
	A.sent = {}
	local id = 700000
	local function up(item)
		id = id + 1
		A.sent[#A.sent + 1] = { c = c, at = mock.now, f = { 0, item, 5, 500, mock.now, 24, 100, "", "", "", "f" } }
		A.OnCreated(id)
		return id
	end
	local function tries(item) mock.now = mock.now + 2 ns.Touch() return G.Expired(item) end
	local function day()
		local x = up(2447)
		up(2447) -- (two up at the same time: one try)
		for _ = 1, 210 do up(765) end
		mock.now = mock.now + 86400 + 60
		mock.auctionNotice("AuctionExpired", "Peacebloom", x)
		A.RecordEnd(x + 1, 2447, 5, "e", "m", mock.now)
		mock.now = mock.now + 1800
		A.RecordEnd(x, 2447, 5, "e", "m", mock.now)
	end
	day()
	check(tries(2447) == 1, "one try, however often it is told: " .. tries(2447))
	day()
	check(#A.Posts(c) == A.MAX and tries(2447) == 2, "two auctions expired: two tries, with the first out of the record: " .. tries(2447))
	day()
	check(tries(2447) == 2 and c.unsold["2447:f"]:match("^%d+:%d+$") ~= nil, "the last two are kept: " .. tostring(c.unsold["2447:f"]))
	-- An old sale read late changes nothing; a sale now starts again.
	A.RecordEnd(0, 2447, 5, "s", "m", mock.now - 4 * 86400)
	check(tries(2447) == 2, "a sale from before them: still two")
	A.RecordEnd(up(2447), 2447, 5, "s", "y", mock.now)
	check(tries(2447) == 0, "sold since: none: " .. tries(2447))
	day()
	mock.now = mock.now + 9 * 86400
	check(tries(2447) == 0, "over eight days ago: none")
end

-- ------------------------- letters of goods the client no longer names
-- The client answers by name only for goods it has at hand: those just
-- sold are gone from the bags. The number then comes from the character's
-- own posts, and an auction its letter says sold is on sale no more.
do
	c.posts, c.ends, c.invoices, c.mailEnds, c.auctions, c.owned, c.mailSales = {}, {}, {}, {}, {}, nil, nil
	A.sent, A.fresh, mock.itemNames, mock.owned = {}, {}, {}, {}
	local LEATHER = 12810
	mock.itemInfo[LEATHER] = { "Enchanted Leather", 2, 60, 0, 20, nil, 0, 7, 6 }
	mock.cachedItems[LEATHER] = false
	local function mail(qty, unit)
		local gross = qty * unit
		return { money = math.floor(gross * 0.95), daysLeft = 30, items = {}, invoice = { "seller", "Enchanted Leather", "Somebody", gross, gross, 0, math.ceil(gross * 0.05), 0, 0, 0, qty } }
	end
	local function read(...)
		mock.mail = { ... }
		mock.fire("MAIL_SHOW")
		mock.fire("MAIL_INBOX_UPDATE")
		mock.mail = {}
		mock.fire("MAIL_INBOX_UPDATE")
		mock.fire("MAIL_CLOSED")
	end
	AzerothCapitalDB.settings.autoMail = false
	mock.now = mock.now + 60
	post(LEATHER, 20, 19000, 2, 8001)
	mock.now = mock.now + 60
	post(LEATHER, 20, 19000, 2, 8002)
	check(A.OnSale()[LEATHER] == 40, "two lots on sale: " .. tostring(A.OnSale()[LEATHER]))
	-- Nobody can say what it is: kept, without its number.
	mock.now = mock.now + 1200
	local get = C_Item.GetItemNameByID
	C_Item.GetItemNameByID = function() return nil end
	local asked = #mock.loadRequests
	read(mail(20, 19000))
	check(#c.invoices == 1 and c.invoices[1].itemId == nil and A.OnSale()[LEATHER] == 40, "a letter nobody can put a number on is kept all the same")
	check(#mock.loadRequests > asked, "and the client is asked the names of what was posted")
	-- The next read of the mailbox: the client knows the name of the posts.
	C_Item.GetItemNameByID = function(id) return id == LEATHER and "Enchanted Leather" or get and get(id) or nil end
	mock.now = mock.now + 60
	read()
	check(c.invoices[1].itemId == LEATHER, "its number comes later, from the character's own posts: " .. tostring(c.invoices[1].itemId))
	check(A.OnSale()[LEATHER] == 20, "and its auction is on sale no more: " .. tostring(A.OnSale()[LEATHER]))
	check(ns.OwnSales(LEATHER, ns.MarketKey and ns.MarketKey() or nil) >= 0 and #A.LastSales(LEATHER) == 1, "its sale counts with the item's others")
	read()
	check(#c.ends == 1, "said once: " .. #c.ends)
	-- A letter read with the name known: at once.
	mock.now = mock.now + 60
	read(mail(5, 19000))
	check(#c.invoices == 2 and c.invoices[2].itemId == LEATHER, "the next letter has it at once")
	local open = A.Open(c, LEATHER)
	check(#open == 1 and open[1].left == 15 and A.OnSale()[LEATHER] == 15, "five of the second lot sold: fifteen left: " .. tostring(A.OnSale()[LEATHER]))
	-- An old letter gets its number and touches no auction made since.
	c.invoices[#c.invoices + 1] = { kind = "sale", item = "Enchanted Leather", n = 15, amount = 1, at = mock.now - 3 * 86400, id = "old#1" }
	read()
	check(c.invoices[3].itemId == LEATHER and A.OnSale()[LEATHER] == 15, "a letter of three days ago: its number, no auction closed")
	-- Two items of one name: no guess.
	mock.itemInfo[99001] = { "Enchanted Leather", 2, 60, 0, 20, nil, 0, 7, 6 }
	post(99001, 1, 100, 2, 8003)
	C_Item.GetItemNameByID = function(id) return (id == LEATHER or id == 99001) and "Enchanted Leather" or nil end
	c.invoices[#c.invoices + 1] = { kind = "sale", item = "Enchanted Leather", n = 1, amount = 1, at = mock.now, id = "two#1" }
	read()
	check(c.invoices[4].itemId == nil, "two items of that name: none is picked")
	table.remove(c.invoices)
	C_Item.GetItemNameByID = get

	-- The house's own list, read whole: what is not in it is not on sale,
	-- and of what is, the units left.
	mock.now = mock.now + 60
	post(LEATHER, 20, 19000, 2, 8004)
	mock.now = mock.now + 60
	mock.owned = {
		{ auctionID = 8004, itemKey = { itemID = LEATHER }, quantity = 12, buyoutAmount = 19000, status = 0, timeLeftSeconds = 3600 },
		{ auctionID = 8005, itemKey = { itemID = LEATHER }, quantity = 10, buyoutAmount = 195020, status = 1 },
		{ auctionID = 8006, itemKey = { itemID = LEATHER }, quantity = 21, buyoutAmount = 18999, status = 1 },
	}
	local full = false
	C_AuctionHouse.HasFullOwnedAuctionResults = function() return full end
	c.posts[#c.posts + 1] = "8005:12810:10:19502:" .. (mock.now - 3600) .. ":12:0::::f"
	c.posts[#c.posts + 1] = "8006:12810:21:18999:" .. (mock.now - 3600) .. ":12:0::::f"
	mock.fire("AUCTION_HOUSE_SHOW")
	ns.CaptureOwnedAuctions()
	check(A.OnSale()[LEATHER] == 35, "a list read in part takes nothing away: " .. tostring(A.OnSale()[LEATHER]))
	full = true
	ns.CaptureOwnedAuctions()
	check(A.OnSale()[LEATHER] == 12, "read whole: the units still in it: " .. tostring(A.OnSale()[LEATHER]))
	local by = {}
	for _, a in ipairs(c.auctions) do by[a.a] = a.p end
	check(by[8005] == 19502 and by[8006] == 18999 and by[8004] == 19000, "a lot sold for its whole price reads by the unit: " .. tostring(by[8005]) .. " " .. tostring(by[8006]))
	-- Posted since that reading: on sale.
	mock.now = mock.now + 60
	post(LEATHER, 5, 19000, 2, 8007)
	check(A.OnSale()[LEATHER] == 17, "what was posted since counts: " .. tostring(A.OnSale()[LEATHER]))
	C_AuctionHouse.HasFullOwnedAuctionResults = nil
	mock.fire("AUCTION_HOUSE_CLOSED")
end

io.write(string.format("auction record tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
