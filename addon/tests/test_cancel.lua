-- Tests of the undercut auctions cancelled one click each (Cancel.lua),
-- against the simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_cancel.lua
--
--   the line      what the check found, beside the game's Cancel button;
--   the button    names the next auction, the most gold first; one click
--                 cancels that one; the next is named once the game has
--                 answered; a refusal, no answer and an old check are said;
--   the way back  the mailbox, then the sell list, read as one flow.
--
-- The mock fails any restricted call (buy, post, cancel) made outside a
-- click, and a second one inside the same click.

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

mock.itemInfo[118] = { "Minor Healing Potion", 1, 5, 0, 1, 5, 0, 1, 0 }
mock.itemInfo[858] = { "Lesser Healing Potion", 1, 15, 0, 3, 25, 0, 1, 0 }
mock.itemInfo[929] = { "Healing Potion", 1, 25, 0, 12, 100, 0, 1, 0 }
for _, id in ipairs({ 118, 858, 929, 15210 }) do mock.cachedItems[id] = true end
mock.commodities[858], mock.commodities[929] = true, true
mock.containers = { [0] = {}, [1] = {} }

AzerothCapitalDB = nil
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")
AzerothCapitalDB.ownPricePerUnit = true
AzerothCapitalDB.settings.autoScan = false
local A, Q, S, C = ns.NativeAuction, ns.Queue, ns.Scan, ns.Cancel

-- The clock: timers run when their time comes.
local timers = {}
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

local ah = mock.installBlizzardFrames()
ah:Show()
mock.fire("ADDON_LOADED", "Blizzard_AuctionHouseUI")
AzerothCapitalAppData = {
	version = 3, generated = mock.now - 600, market = S.Market(),
	prices = { [118] = { 400, 420, 3000 }, [858] = { 900, 950, 3000 }, [929] = { 3000, 3100, 3000 } },
	shopping = {}, deals = {}, carry = {}, crafts = {}, routes = {}, notices = {},
	posts = {
		{ i = 118, n = 10, min = 300, normal = 400, max = 600, name = "Minor Healing Potion" },
		{ i = 858, n = 8, min = 700, normal = 900, max = 1300, name = "Lesser Healing Potion" },
		{ i = 929, n = 5, min = 2500, normal = 3000, max = 4500, name = "Healing Potion" },
	},
}
ns.Touch()

-- Six auctions: two worth a cancel, one that can wait (the units under it
-- sell within hours), one someone bids on, one not undercut, one sold.
local cost, refuses = {}, {}
C_AuctionHouse.GetCancelCost = function(id) return cost[id] or 0 end
C_AuctionHouse.CanCancelAuction = function(id) return not refuses[id] end
local function mine()
	mock.owned = {
		{ auctionID = 51, itemKey = { itemID = 858 }, quantity = 4, buyoutAmount = 950, status = 0 },
		{ auctionID = 52, itemKey = { itemID = 929 }, quantity = 5, buyoutAmount = 3100, status = 0 },
		{ auctionID = 53, itemKey = { itemID = 118 }, quantity = 10, buyoutAmount = 450, status = 0 },
		{ auctionID = 54, itemKey = { itemID = 15210 }, quantity = 1, buyoutAmount = 9000, status = 0, bidder = "Somebody", bidAmount = 4000 },
		{ auctionID = 55, itemKey = { itemID = 858 }, quantity = 2, buyoutAmount = 880, status = 0 },
		{ auctionID = 56, itemKey = { itemID = 929 }, quantity = 1, buyoutAmount = 3200, status = 1 },
	}
	cost = { [54] = 200 }
end
local others = { [858] = { 900, 100 }, [929] = { 2950, 100 }, [118] = { 440, 10 } }
local function answer(id)
	if others[id] then
		mock.commodityResults[id] = { { itemID = id, unitPrice = others[id][1], quantity = others[id][2], numOwnerItems = 0 } }
		mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", id)
	else
		mock.itemResults[id] = { { auctionID = 990, buyoutAmount = 8000, quantity = 1, containsOwnerItem = false }, { auctionID = 54, buyoutAmount = 9000, quantity = 1, containsOwnerItem = true } }
		mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 })
	end
	run(1)
end
local function open()
	mock.fire("AUCTION_HOUSE_SHOW")
	mock.fire("OWNED_AUCTIONS_UPDATED")
	run(1)
	mock.searches, mock.calls, mock.onScreen = {}, {}, {}
	A.CheckOwned()
	check(Q.Searching() and not (C.button and C.button:IsShown()), "no button while the check runs")
	for k = 1, 10 do
		if mock.searches[k] then answer(mock.searches[k]) end
	end
end
-- The game's side of a cancel: the event, the auction gone from the list,
-- the list sent again.
local function cancelled(id, silent)
	if not silent then mock.fire("AUCTION_CANCELED", id) end
	for k, a in ipairs(mock.owned) do if a.auctionID == id then table.remove(mock.owned, k) break end end
	mock.fire("OWNED_AUCTIONS_UPDATED")
	run(1)
end
local function line() return C.line:IsShown() and C.line:GetText() or nil end
local function button() return C.button:IsShown() and C.button:GetText() or nil end
local function sent()
	local out = {}
	for _, c in ipairs(mock.calls) do out[#out + 1] = c[1] .. " " .. tostring(c[2]) end
	return table.concat(out, ", ")
end

-- ---------------------------------------------------------- one at a time
do
	mine()
	open()
	check(not Q.Searching() and Q.CheckFresh(), "the check is over, every answer in")
	check(line() == "4 of your 5 are undercut: 2 to cancel, 1 can wait, 1 with a bid", "what the check found: " .. tostring(line()))
	check(button() == "Cancel next: 5× Healing Potion · 1g 55s", "the most gold first: " .. tostring(button()))
	check(C.button.createdIn == ah.AuctionsFrame.CancelAuctionButton, "a child of the game's Cancel button: gone with it on the Bids tab and on another addon's")
	-- The row and the button say the same.
	check(has(A.VerdictLines(A.Verdict(mock.owned[2]))[4][1], "the button below that names it"), "the row's hover tells of the button")
	check(has(A.VerdictLines(A.Verdict(mock.owned[3]))[4][1], "the game's Cancel button"), "one that waits: the game's button only")
	-- Its hover: what, why, what stays.
	GameTooltip = mock.newTooltip()
	C.button.OnEnter(C.button)
	local tip = GameTooltip.lines
	check(#tip == 5 and tip[1] == "Cancel this auction: 5× Healing Potion, 1g 55s" and has(tip[2], "100 on sale under your price of 31s") and has(tip[3], "stays above your minimum of 25s")
		and tip[5] == "1 has a bid: it stays (cancelling would cost 2s).", "five lines: " .. table.concat(tip, " / "))

	check(#mock.calls == 0, "nothing cancelled before a click")
	C.button:Click()
	check(sent() == "CancelAuction 52", "a click: that auction, one call: " .. sent())
	check(button() == "Cancelling: 5× Healing Potion · 1g 55s" and not C.button:IsEnabled(), "until the game answers, no other: " .. tostring(button()))
	C.button:Click()
	C.Click()
	check(sent() == "CancelAuction 52", "a second click meanwhile does nothing")
	cancelled(52)
	check(button() == "Cancel next: 4× Lesser Healing Potion · 38s" and C.button:IsEnabled(), "the answer in: the next one named: " .. tostring(button()))
	check(line() == "3 of your 4 are undercut: 1 to cancel, 1 can wait, 1 with a bid", "and the line follows: " .. tostring(line()))
	check(#mock.onScreen == 0 and #mock.calls == 1, "nothing cancelled by itself")
	run(60)
	check(#mock.calls == 1 and line() ~= nil, "nor a minute on")
	C.button:Click()
	cancelled(51)
	check(sent() == "CancelAuction 52, CancelAuction 51", "the second click: the second auction")
	check(button() == nil, "none left worth it: the button goes")
	check(line() == "2 cancelled: collect them at the mailbox, then post again · 1 can wait", "the line says what comes next: " .. tostring(line()))
	check(#mock.onScreen == 1 and mock.onScreen[1] == "2 cancelled: collect them at the mailbox, then post again.", "and once in the middle of the screen: " .. table.concat(mock.onScreen, " / "))
	check(not has(sent(), "54") and not has(sent(), "53"), "never the one with a bid, never the one that waits")
end

-- --------------------------------------------------------- the way back
do
	check(ns.Auctions.Cancelled() == 2, "two cancelled auctions wait at the mailbox: " .. ns.Auctions.Cancelled())
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	run(5)
	check(C.done == 0 and not C.button:IsShown() and not C.line:IsShown(), "the window closed: nothing left of the visit")
	local said, sure = ns.Session.WaitingText()
	check(said == "1 of your auctions has sold, 30s 40c; 2 cancelled auctions: collect at the mailbox" and sure == 3, "beside a sale, with the price it was listed at: " .. tostring(said))
	local waiting = ns.Auctions.Waiting
	ns.Auctions.Waiting = function() return { n = 0, gold = 0, upTo = 0 } end
	said, sure = ns.Session.WaitingText()
	check(said == "2 cancelled auctions: collect at the mailbox, then post again" and sure == 2, "the next step: " .. tostring(said))
	ns.Session.mailSeen = true
	local tasks = ns.Session.Tasks()
	check(tasks[1] and tasks[1].key == "mailgo" and tasks[1].title == said, "first, a mailbox visited earlier or not: " .. tostring(tasks[1] and tasks[1].title))
	ns.Auctions.Waiting = waiting
	-- The letters: each about the auction the game told of, none twice.
	mock.mail = {
		{ money = 0, daysLeft = 30, subject = "Auction cancelled: Healing Potion", items = { { itemID = 929, count = 5 } } },
		{ money = 0, daysLeft = 30, subject = "Auction cancelled: Lesser Healing Potion", items = { { itemID = 858, count = 4 } } },
	}
	AzerothCapitalDB.settings.autoMail = false
	mock.fire("MAIL_SHOW")
	mock.fire("MAIL_INBOX_UPDATE")
	run(2)
	local c, n = ns.Char(), {}
	for _, e in ipairs(ns.Auctions.Ends(c)) do if e.source == "m" then n[#n + 1] = e.id .. e.outcome end end
	table.sort(n)
	check(table.concat(n, " ") == "51c 52c" and ns.Auctions.Cancelled() == 0, "their letters read: nothing waits any more: " .. table.concat(n, " "))
	mock.mail = {}
	mock.containers[0] = { { itemID = 929, stackCount = 5 }, { itemID = 858, stackCount = 4 } }
	mock.fire("BAG_UPDATE_DELAYED")
	mock.fire("MAIL_INBOX_UPDATE")
	mock.fire("MAIL_CLOSED")
	run(3)
	-- Collected: the sell list has them back, at a price under the others.
	local posts = {}
	for _, e in ipairs(A.Posts()) do posts[#posts + 1] = e.i .. "x" .. e.need end
	check(posts[1] == "929x5" and posts[2] == "858x4", "to post again, the most gold first: " .. table.concat(posts, " "))
	local price = ns.Guard.SellPrice(929).price
	check(price == 2949, "one copper under the others: " .. tostring(price))
end

-- ------------------------------------------- refused, no answer, too old
do
	mock.containers[0] = {}
	mine()
	ah:Show()
	open()
	check(has(button(), "Healing Potion · 1g 55s"), "another visit: the first again")
	AuctionHouseUtil = AuctionHouseUtil or {}
	local text = AuctionHouseUtil.GetErrorText
	AuctionHouseUtil.GetErrorText = function(code) return code == 9 and "The auction house is busy" or "" end
	C.button:Click()
	mock.fire("AUCTION_HOUSE_SHOW_ERROR", 9)
	run(1)
	check(line() == "Healing Potion: not cancelled (The auction house is busy)", "a refusal, in one line: " .. tostring(line()))
	check(button() == "Cancel next: 4× Lesser Healing Potion · 38s" and C.button:IsEnabled(), "the next one named, the refused one after it: " .. tostring(button()))
	C.button:Click()
	check(line() == "4 of your 5 are undercut: 2 to cancel, 1 can wait, 1 with a bid", "the next click: what the check found again: " .. tostring(line()))
	cancelled(51)
	check(has(button(), "5× Healing Potion"), "then the refused one, once more")
	C.button:Click()
	-- An error about a bid or a post of yours is no refusal of the cancel.
	mock.fire("AUCTION_HOUSE_SHOW_ERROR", Enum.AuctionHouseError.HigherBid)
	mock.fire("AUCTION_HOUSE_SHOW_ERROR", Enum.AuctionHouseError.NotEnoughItems)
	check(C.sent ~= nil and C.refused[52] == 1, "somebody bid more, or a post refused: the cancel still waits for its answer")
	mock.fire("AUCTION_HOUSE_SHOW_ERROR", Enum.AuctionHouseError.DatabaseError)
	run(1)
	check(button() == nil and line() == "Healing Potion: the game did not cancel it", "refused twice: left alone: " .. tostring(line()))
	mock.fire("AUCTION_HOUSE_SHOW_ERROR", Enum.AuctionHouseError.DatabaseError)
	AuctionHouseUtil.GetErrorText = text
	check(line() == "Healing Potion: the game did not cancel it", "an error that is not about a cancel: nothing")

	-- No answer: said, and the same auction can be tried again.
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	mine()
	ah:Show()
	open()
	C.button:Click()
	run(C.ANSWER + 1)
	check(has(button(), "Cancel next: 5× Healing Potion") and has(line(), "The game did not answer"), "no answer in time: said, the button back: " .. tostring(line()))
	-- Gone without a word of the game: gone all the same.
	C.button:Click()
	cancelled(52, true)
	run(C.ANSWER + 1)
	check(has(button(), "4× Lesser Healing Potion") and C.done == 1, "no event but the auction is gone: the next one")
	-- The client that sends no id with the event.
	C.button:Click()
	mock.owned[1] = table.remove(mock.owned)
	mock.fire("AUCTION_CANCELED", 0)
	run(1)
	check(C.done == 2 and C.sent == nil, "an event without the id, while ours waits: ours")

	-- The game's own Cancel button: counted, the next one stays named.
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	mine()
	ah:Show()
	open()
	cancelled(51)
	check(has(button(), "5× Healing Potion") and has(line(), "3 of your 4 are undercut: 1 to cancel"), "one cancelled with the game's button: " .. tostring(line()))
	-- Sold meanwhile, or the client no longer lets it be cancelled: a click
	-- on its name cancels nothing.
	local calls = #mock.calls
	refuses[52] = true
	C.button:Click()
	check(#mock.calls == calls and button() == nil, "it can no longer be cancelled: nothing sent, the button goes")
	refuses[52] = nil

	-- The check over five minutes old: a click searches again instead.
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	mine()
	ah:Show()
	open()
	run(Q.FRESH + 1)
	mock.searches, calls = {}, #mock.calls
	C.button:Click()
	check(#mock.calls == calls and #mock.searches > 0 and Q.Searching() and button() == nil, "an old check: searched again, nothing cancelled on it")
	for k = 1, 10 do if mock.searches[k] then answer(mock.searches[k]) end end
	check(button() == "Cancel next: 5× Healing Potion · 1g 55s", "and the button is back with what it finds: " .. tostring(button()))
end

-- ------------------------------------------------------- the other states
do
	-- Nobody under any: said, so the check's end shows.
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	mock.owned = { { auctionID = 61, itemKey = { itemID = 858 }, quantity = 2, buyoutAmount = 880, status = 0 }, { auctionID = 62, itemKey = { itemID = 929 }, quantity = 2, buyoutAmount = 2900, status = 0 } }
	ah:Show()
	open()
	check(line() == "Nobody sells under your 2 auctions" and button() == nil, "none undercut: " .. tostring(line()))
	-- Minutes later that is no longer known.
	run(Q.FRESH + 1)
	mock.fire("OWNED_AUCTIONS_UPDATED")
	run(1)
	check(line() == nil, "an old check claims nothing: " .. tostring(line()))
	-- One that never answered: only what was judged, and the line says so.
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	mine()
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	mock.searches = {}
	A.CheckOwned()
	answer(mock.searches[1])
	run(200)
	check(Q.CheckIncomplete() and line() ~= nil and has(line(), "Check incomplete"), "a search never answered: " .. tostring(line()))
	-- A long name is cut, the price never.
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	mine()
	mock.owned[2].itemLink = "|cffffffff|Hitem:929::::::::38::::::|h[Großer Trank der unerschütterlichen Selbstverständlichkeit]|h|r"
	ah:Show()
	open()
	C.button.GetFontString = function(b) return { GetStringWidth = function() return 6 * select(2, (b:GetText() or ""):gsub("[^\128-\191]", "")) end } end
	C.Show()
	local text = button()
	check(has(text, "Cancel next: 5× Großer") and has(text, "… · 1g 55s") and select(2, text:gsub("[^\128-\191]", "")) * 6 <= 222, "a long name cut short, the price whole: " .. tostring(text))
	C.button.GetFontString = nil
	-- No Cancel button in the game's window (another client): nothing, no error.
	local cancel = ah.AuctionsFrame.CancelAuctionButton
	ah.AuctionsFrame.CancelAuctionButton = nil
	local b, l = C.button, C.line
	C.button, C.line = nil, nil
	check(C.Show() == false and C.button == nil, "a window without that button: nothing made")
	C.button, C.line, ah.AuctionsFrame.CancelAuctionButton = b, l, cancel
end

check(#mock.violations == 0, "restricted calls only in clicks, one a click: " .. table.concat(mock.violations, "; "))
for _, c in ipairs(mock.calls) do check(c[1] == "CancelAuction", "nothing but cancels: " .. tostring(c[1])) end

io.write(string.format("cancel tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
