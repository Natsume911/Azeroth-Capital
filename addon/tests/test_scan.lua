-- The full scan cut short (Scan.lua), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_scan.lua
--
-- A house read a frame at a time, its window closed half-way, a client
-- that then gives nothing for the listings still to read: no new prices,
-- no record, no units counted as sold, and the player told when the next
-- scan is. Auctions with a bid only are no missing rows, the last few
-- rows missing are not worth a scan, and a client that keeps giving the
-- listings after the window closed loses nothing.

package.path = "./?.lua;" .. package.path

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

local mock = dofile("wow_mock.lua")
-- Frames, one at a time; a clock that moves a millisecond each time it is
-- asked, so that every frame reads a few dozen listings.
local frames, ms = {}, 0
debugprofilestop = function() ms = ms + 1 return ms end
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalAppData = nil
AzerothCapitalDB.settings.autoScan = false
AzerothCapitalDB.guide = { done = mock.now }
C_Timer.After = function(s, f) if s == 0 then frames[#frames + 1] = f end end
local S, H, N = ns.Scan, ns.History, ns.News
local MARKET = "eu/normal/alliance"
local function frame()
	local list = frames
	frames = {}
	for _, f in ipairs(list) do f() end
	return #list > 0
end
local function finish() while frame() do end end

-- 2 000 listings of 200 items, one in twenty with a bid only.
local LISTINGS, ITEMS = 2000, 200
for k = 1, LISTINGS do
	local bid = k % 20 == 0
	mock.replicate[k] = { itemID = 50000 + k % ITEMS, count = 5, buyout = bid and 0 or 5 * (100 + k % 7) }
end
local info = C_AuctionHouse.GetReplicateItemInfo
local gone = false -- whether the client gives nothing more
C_AuctionHouse.GetReplicateItemInfo = function(i)
	if gone and not S.atAuctionHouse then return nil end
	return info(i)
end

-- A scan from the window's opening; `closeAt`: the share of the listings
-- read when the window closes.
local function scan(closeAt)
	mock.now = mock.now + 3600
	mock.fire("AUCTION_HOUSE_SHOW")
	check(S.Start(), "a scan starts: " .. tostring(S.status))
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	if closeAt then
		while S.running and S.index < LISTINGS * closeAt do frame() end
		check(S.running and S.index < LISTINGS, "still reading when the window closes, at " .. tostring(S.index))
		mock.fire("AUCTION_HOUSE_CLOSED")
	end
	finish()
	mock.fire("AUCTION_HOUSE_CLOSED")
end
-- The units the record says were sold.
local function counted()
	local units = 0
	for id in pairs(AzerothCapitalDB.history[MARKET].items) do
		for _, d in ipairs(H.Days(id, MARKET)) do units = units + d[5] end
	end
	return units
end

-- ---------------------------------------------- the very first, cut short
do
	gone = true
	mock.onScreen = {}
	scan(0.4)
	check(not S.running and S.acc == nil and S.Last() == nil and AzerothCapitalDB.history == nil, "the first scan cut short: no prices, no record")
	check(S.status == "Scansione interrotta, i prezzi non sono aggiornati: la prossima tra 15 min.", "and it says so: " .. tostring(S.status))
	local item = N.Items(1)[1]
	check(item and item.text == S.status and has(table.concat(mock.onScreen, "\n"), "Scansione interrotta"), "where the player looks: " .. tostring(item and item.text))
	mock.fire("AUCTION_HOUSE_SHOW")
	mock.now = mock.now + 300
	check(not S.Start() and has(S.status, "tra 10 min"), "the server's fifteen minutes run from it: " .. tostring(S.status))
	mock.fire("AUCTION_HOUSE_CLOSED")
end

-- ------------------------------------------------------- a whole scan
do
	scan()
	local s = S.Last()
	check(s and s.listings == LISTINGS * 0.95, "a whole scan with its bid-only auctions: saved, the others counted")
	check(N.Items(1)[1] and has(N.Items(1)[1].text, "Prezzi letti"), "and it is the first now: " .. tostring(N.Items(1)[1] and N.Items(1)[1].text))
	-- The next one cut at 40 %: nothing of it stays.
	local before, hours = counted(), H.Hours(MARKET)
	scan(0.4)
	check(S.Last() == s, "cut at 40%: the prices stay the last whole scan's")
	check(counted() == before and H.Hours(MARKET) == hours, "no unit counted as sold, no hour watched")
	check(not S.running and has(S.status, "interrotta"), "said: " .. tostring(S.status))
	-- And the one after it: nothing sold in between.
	scan()
	check(S.Last() ~= s and S.Last().listings == LISTINGS * 0.95 and counted() == before, "the next whole scan compares with the last whole one: nothing sold")
end

-- ----------------------------------------- closed, and nothing is lost
do
	-- The client keeps giving the listings: the scan is whole, though five
	-- in a hundred have a bid only.
	gone = false
	local s = S.Last()
	scan(0.4)
	check(S.Last() ~= s and S.Last().listings == LISTINGS * 0.95, "the window closed and every listing read all the same: saved")
	-- Rows missing with the window open (the client has not loaded them).
	s = S.Last()
	C_AuctionHouse.GetReplicateItemInfo = function(i) if i % 50 == 1 then return nil end return info(i) end
	scan()
	check(S.Last() ~= s, "a few rows missing, the window open to the end: saved")
	-- Closed with the last few listings to read: under one in a hundred.
	s = S.Last()
	C_AuctionHouse.GetReplicateItemInfo = function(i) if i >= LISTINGS - 15 then return nil end return info(i) end
	scan(0.4)
	check(S.Last() ~= s, "fifteen of two thousand missing: saved")
	s = S.Last()
	C_AuctionHouse.GetReplicateItemInfo = function(i) if i >= LISTINGS - 30 then return nil end return info(i) end
	scan(0.4)
	check(S.Last() == s, "thirty missing: dropped")
	C_AuctionHouse.GetReplicateItemInfo = info
end

-- ------------------------------------- closed before the server answers
do
	local s = S.Last()
	mock.now = mock.now + 3600
	mock.fire("AUCTION_HOUSE_SHOW")
	S.Start()
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(not S.running and has(S.status, "interrotta") and S.Last() == s, "closed before the answer: said too")
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	check(not S.running and S.Last() == s, "an answer that comes later is left")
end

-- ------------------------------------------------ how old a scan is
do
	local s = S.Last()
	mock.now = s.at + 47 * 3600
	check(S.AgeText(s) == "scansione di 47 h fa", "in hours up to two days: " .. S.AgeText(s))
	mock.now = s.at + 3 * 86400 + 3600
	check(S.AgeText(s) == "scansione di 3 g fa", "then in days: " .. S.AgeText(s))
end

check(#(AzerothCapitalDB.errors or {}) == 0, "no errors recorded: " .. tostring((AzerothCapitalDB.errors or {})[1] and AzerothCapitalDB.errors[1].e))
-- An item searched while the scan's listings are still being read: what was
-- seen then is newer than they are, and stands after the scan.
do
	scan()
	mock.now = mock.now + 3600
	mock.fire("AUCTION_HOUSE_SHOW")
	check(S.Start(), "a second scan starts")
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	local came = mock.now
	for _ = 1, 5 do frame() end
	mock.now = mock.now + 5
	local commodity, kept = mock.commodities[50010], mock.commodityResults[50010]
	mock.commodities[50010] = true
	mock.commodityResults[50010] = { { unitPrice = 9000, quantity = 20, numOwnerItems = 0 } }
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 50010)
	mock.now = mock.now + 5
	finish()
	check(AzerothCapitalDB.scan.at == came, "the scan is as old as its listings")
	mock.now = mock.now + 200
	local b, from = ns.Guard.Newest(50010)
	check(from == "search" and b.levels[1][1] == 9000, "the price searched meanwhile stands: " .. tostring(from) .. " " .. tostring(b and b.levels[1][1]))
	mock.commodities[50010], mock.commodityResults[50010] = commodity, kept
	AzerothCapitalDB.seen = nil
	ns.Guard.live[50010] = nil
end

io.write(string.format("scan tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
