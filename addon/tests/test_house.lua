-- The auction house, case by case: a purchase that is not wanted, the
-- player alone on an item, another house than the app's, his own auctions
-- among the bargains, a check that began on half a list. Each case loads
-- the addon anew. Run from this directory: lua5.1 test_house.lua

package.path = "./?.lua;" .. package.path

local print = print -- (the simulated client has its own)
local passed, failed = 0, 0
local function check(cond, what)
	if cond then passed = passed + 1 else failed = failed + 1 print("FAIL: " .. what) end
end
local function has(text, piece) return tostring(text):find(piece, 1, true) ~= nil end

local mock, ns, timers
local function run(seconds)
	local stop = mock.now + math.ceil(seconds or 0)
	for _ = 1, 100000 do
		local best
		for j, t in ipairs(timers) do if t.at <= stop and (not best or t.at < timers[best].at) then best = j end end
		if not best then break end
		local t = table.remove(timers, best)
		if t.at > mock.now then mock.now = t.at end
		t.f()
	end
	if stop > mock.now then mock.now = stop end
end
local function fresh(app)
	mock = dofile("wow_mock.lua")
	timers = {}
	C_Timer = { After = function(delay, f) timers[#timers + 1] = { at = mock.now + math.ceil(delay or 0), f = f } end }
	AzerothCapitalDB = nil
	AzerothCapitalAppData = app and app() or nil
	ns = mock.loadAddon("../AzerothCapital")
	mock.fire("ADDON_LOADED", "AzerothCapital")
	mock.fire("PLAYER_LOGIN")
	run(0)
	AzerothCapitalDB.settings.autoScan = false
end
local function open()
	ns.Scan.atAuctionHouse = true
	AuctionHouseFrame:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	run(0)
end
local function listing(itemID, count, buyout, owner) return { itemID = itemID, count = count, buyout = buyout, owner = owner or "Other" } end
local function scan(rows)
	mock.replicate = rows
	ns.Scan.Start()
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	run(3)
end
local function search(id, rows)
	mock.commodityResults[id] = rows
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", id)
	run(1)
end
local function units(price, n, mine) return { unitPrice = price, quantity = n, numOwnerItems = mine or 0 } end
-- The game's own buttons.
local function game(name, ...)
	mock.hardware, mock.clickCalls = true, 0
	C_AuctionHouse[name](...)
	mock.hardware = false
end
local function called(name)
	local n = 0
	for _, c in ipairs(mock.calls) do if c[1] == name then n = n + 1 end end
	return n
end
local SILVERLEAF, PEACEBLOOM, BAR = 765, 2447, 12360

-- ---------------------------------------- a final price nobody has to take

local pane
local function asking()
	fresh()
	open()
	scan({ listing(PEACEBLOOM, 20, 80) })
	mock.commodityResults[PEACEBLOOM] = { units(4, 20) }
	ns.Vendor.Verify(PEACEBLOOM)
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", PEACEBLOOM)
	run(1)
	ns.Terminal.ShowTab("vendor")
	pane = ns.Terminal.panes.vendor
	ns.Terminal.Refresh()
	mock.calls = {}
	pane.buy:Click()
	run(0)
	mock.fire("COMMODITY_PRICE_UPDATED", 4.95, 99)
	run(1)
	ns.Terminal.Refresh()
end
asking()
local V = ns.Vendor
check(V.pending and V.pending.awaiting and pane.check:IsEnabled() and pane.check:GetText() == "Annulla", "a final price waits for Confirm, or for a no: " .. tostring(pane.check:GetText()))
pane.check:Click()
check(V.pending == nil and called("CancelCommoditiesPurchase") == 1 and called("ConfirmCommoditiesPurchase") == 0 and has(V.status, "non hai speso niente"), "a no: dropped, nothing bought: " .. tostring(V.status))
check(#V.Groups() == 1 and pane.check:GetText() == "Controlla", "its line stays")

asking()
V = ns.Vendor
mock.calls = {}
game("StartCommoditiesPurchase", BAR, 30)
mock.fire("COMMODITY_PRICE_UPDATED", 900, 27000)
check(V.pending == nil and called("CancelCommoditiesPurchase") == 0 and #V.Groups() == 1, "a purchase in the game's own window is left alone, and the line with it: " .. tostring(V.status))

asking()
V = ns.Vendor
run(V.QUOTE + 2)
check(V.pending == nil and has(V.status, "scaduto") and called("ConfirmCommoditiesPurchase") == 0, "a final price the server no longer holds goes: " .. tostring(V.status))
asking()
ns.VendorUI = ns.VendorUI or ns.Vendor.UI
V = ns.Vendor
check(V.Confirm() and called("ConfirmCommoditiesPurchase") == 1, "in time: Confirm buys as before")

-- Gear searched by its number, and not one auction in the answer.
fresh()
open()
V = ns.Vendor
do
	mock.itemInfo[4368] = mock.itemInfo[4368] or { "Flying Tiger Goggles", 2, 20, 0, 1, 900, 4, 1, 0 }
	V.check = { i = 4368, k = "", at = mock.now, searching = true }
	V.state = { at = mock.now, market = V.Here(), listings = { { i = 4368, k = "", n = 1, b = 100, vs = 900, st = "new" } }, prices = { ["4368|"] = 900 }, states = {} }
	V.Rebuild(nil)
	local before = #V.Groups()
	V.OnResults(4368, {}, false)
	check(before == 1 and #V.Groups() == 1, "a piece of gear the search does not show keeps its line: " .. before .. " " .. #V.Groups() .. " " .. tostring(V.status))
end

-- ------------------------------------------------- the only seller

fresh()
open()
scan({ listing(SILVERLEAF, 20, 2000), listing(SILVERLEAF, 20, 2000), listing(PEACEBLOOM, 20, 400) })
search(SILVERLEAF, { units(100, 20) })
local G = ns.Guard
local first = G.SellPrice(SILVERLEAF, 5).price
check(first == 99, "somebody sells at 1s: a copper under: " .. first)
search(SILVERLEAF, { units(99, 5, 5) })
check(G.SellPrice(SILVERLEAF, 5).price == 99, "only his own on sale: the same price, never under himself: " .. G.SellPrice(SILVERLEAF, 5).price)
search(SILVERLEAF, { units(97, 5, 5), units(99, 5, 5) })
check(G.SellPrice(SILVERLEAF, 5).price == 97, "his own at two prices: the lowest")
mock.now = mock.now + 1200
scan({ listing(SILVERLEAF, 20, 99 * 20, UnitName("player")), listing(PEACEBLOOM, 20, 400) })
check(G.SellPrice(SILVERLEAF, 5).price == 99, "a scan that sees only his: the same: " .. G.SellPrice(SILVERLEAF, 5).price)
search(SILVERLEAF, { units(90, 20), units(99, 5, 5) })
check(G.SellPrice(SILVERLEAF, 5).price == 89, "somebody else back: a copper under them")

-- ------------------------- the app's prices, and a search made after them

local function app(prices, extra)
	local d = { version = 1, market = "eu/normal/alliance", generated = mock.now - 600, basis = mock.now - 600, prices = prices, shopping = {}, posts = {} }
	for k, v in pairs(extra or {}) do d[k] = v end
	return d
end
fresh()
AzerothCapitalAppData = app({ [SILVERLEAF] = { 1000, 1000, 300 } }, { usual = { [SILVERLEAF] = 1000 } })
ns.Touch()
open()
G = ns.Guard
search(SILVERLEAF, { units(980, 40) })
check(G.SellPrice(SILVERLEAF, 20).price == 979, "searched just now: a copper under")
run(240)
ns.Touch()
check(G.Ask(SILVERLEAF) ~= nil and G.SellPrice(SILVERLEAF, 20) ~= nil, "four minutes later it still has a price: " .. tostring((G.Ask(SILVERLEAF))))

-- -------------------------------------------------- Blackwater

fresh()
mock.itemInfo[SILVERLEAF] = { "Silverleaf", 1, 5, 0, 20, 400, 7, 9, 0 }
AzerothCapitalAppData = app({ [SILVERLEAF] = { 600, 640, 3000 } }, { sell = { [SILVERLEAF] = { d = 24, s = "within_day" } } })
C_Map.GetBestMapForUnit = function() return 1434 end
C_Map.GetMapInfo = function(id) return { mapID = id, name = "Booty Bay", parentMapID = 0 } end
open()
mock.owned = { { auctionID = 71, itemKey = { itemID = SILVERLEAF }, quantity = 40, buyoutAmount = 700, status = 0, timeLeftSeconds = 80000 } }
scan({ listing(SILVERLEAF, 20, 20 * 600), listing(SILVERLEAF, 20, 20 * 600), listing(SILVERLEAF, 20, 20 * 620), listing(SILVERLEAF, 40, 40 * 700, UnitName("player")) })
search(SILVERLEAF, { units(600, 40), units(620, 20), units(700, 40, 40) })
G = ns.Guard
check(not ns.Queue.HouseMatches() and G.ForeignHouse(), "at Blackwater, with the faction's prices in the app")
local v = ns.NativeAuction.Verdict(mock.owned[1])
check(v and v.hold ~= "soon" and (tonumber(v.sold) or 0) < 100, "the faction's 3,000 sales a day do not say it sells soon here: " .. tostring(v and v.hold) .. " " .. tostring(v and v.sold))
local a = G.Duration(SILVERLEAF, 40, 599, G.BookFor(SILVERLEAF))
check(not a or a.reason ~= "app", "nor the app's length: " .. tostring(a and a.reason))
AzerothCapitalAppData.chars = { [mock.player.guid] = { posts = { { i = SILVERLEAF, n = 40, min = 900, normal = 1000, max = 1200, k = 1 } } } }
ns.Touch()
v = ns.NativeAuction.Verdict(mock.owned[1])
check(v and v.hold ~= "floor" or (v and v.floor ~= 900), "nor its plan's floor: " .. tostring(v and v.floor))
local said = {}
for _, l in ipairs(G.Evaluate(SILVERLEAF, 599, 40, { commodity = true, duration = 3 }).lines) do said[#said + 1] = l.text end
check(not has(table.concat(said, " / "), "900") and not has(table.concat(said, " / "), "9s"), "nor in the sell window: " .. table.concat(said, " / "))

-- ------------------------------------- a purchase answered after closing

fresh()
open()
local function log() local p = AzerothCapitalDB.purchases return p and p.log and #p.log or 0 end
local function buy(id, qty, total)
	game("StartCommoditiesPurchase", id, qty)
	mock.fire("COMMODITY_PRICE_UPDATED", total / qty, total)
	game("ConfirmCommoditiesPurchase", id, qty)
end
buy(PEACEBLOOM, 40, 4000)
mock.fire("AUCTION_HOUSE_CLOSED")
mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
check(log() == 1, "confirmed, the window closed, then the answer: recorded: " .. log())
game("StartCommoditiesPurchase", PEACEBLOOM, 40)
mock.fire("AUCTION_HOUSE_CLOSED")
mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
check(log() == 1, "never confirmed: not recorded")
buy(PEACEBLOOM, 40, 4000)
mock.fire("AUCTION_HOUSE_CLOSED")
run(ns.Queue.LATE + 5)
mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
check(log() == 1, "an answer long after is another's")

-- ------------------------------------------- his own among the bargains

fresh()
mock.player.money = 1000000
open()
for _ = 1, 3 do
	scan({ listing(PEACEBLOOM, 100, 100 * 1000), listing(SILVERLEAF, 20, 2000) })
	mock.now = mock.now + 7200
	scan({ listing(PEACEBLOOM, 60, 60 * 1000), listing(SILVERLEAF, 20, 2000) })
	mock.now = mock.now + 79200
end
scan({ listing(PEACEBLOOM, 10, 10 * 600, UnitName("player")), listing(PEACEBLOOM, 190, 190 * 1000), listing(SILVERLEAF, 20, 2000) })
check(#ns.Queue.Deals() == 0, "his own ten under the price are no bargain")
check(ns.Sets.OnSale(PEACEBLOOM, 700, ns.Scan.Last())[1] == nil and ns.Auctionator.UnderCeiling(ns.Scan.Last(), PEACEBLOOM, 700) == 0, "nor units to buy for a craft")
mock.now = mock.now + 1200
scan({ listing(PEACEBLOOM, 10, 10 * 600), listing(PEACEBLOOM, 190, 190 * 1000), listing(SILVERLEAF, 20, 2000) })
check(#ns.Queue.Deals() == 1, "another's are")

-- ------------------------------------- a check that began on half a list

fresh()
local function own(id, item, price) return { auctionID = id, itemKey = { itemID = item }, quantity = 20, buyoutAmount = price, status = 0, timeLeftSeconds = 80000 } end
mock.owned = { own(1, SILVERLEAF, 1000) }
mock.commodityResults[SILVERLEAF] = { units(1000, 20, 20) }
for _, id in ipairs({ PEACEBLOOM, 785 }) do mock.commodityResults[id] = { units(700, 5), units(1000, 20, 20) } end
open()
ns.Queue.BuildCancel()
ns.Queue.CheckAll()
mock.owned = { own(1, SILVERLEAF, 1000), own(2, PEACEBLOOM, 1000), own(3, 785, 1000) }
mock.fire("OWNED_AUCTIONS_UPDATED")
for _, id in ipairs({ SILVERLEAF, PEACEBLOOM, 785 }) do
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", id)
	run(2)
end
check(ns.Queue.CheckedThisVisit() and ns.Queue.judged[2] and ns.Queue.judged[3], "the two that came during the check are checked too")
check(not has(ns.Cancel.Words(ns.Cancel.State(), true, false), "Nessuno vende"), "and said: " .. tostring((ns.Cancel.Words(ns.Cancel.State(), true, false))))

-- --------------------------------------------------- the most to pay

fresh()
AzerothCapitalAppData = app({ [PEACEBLOOM] = { 50, 90, 100 } }, { shopping = { { i = PEACEBLOOM, n = 150, max = 100, name = "Peacebloom" } }, budget = 10000000 })
ns.Touch()
mock.commodityResults[PEACEBLOOM] = { units(50, 100), units(120, 50) }
do
	local line, qty
	local d = CreateFrame("Frame")
	d.UnitPrice = CreateFrame("Frame")
	d.UnitPrice.GetAmount = function() return 73 end
	d.QuantityInput = { GetQuantity = function() return qty end }
	d.CreateFontString = function()
		line = { SetPoint = function() end, SetWidth = function() end, SetJustifyH = function() end, SetJustifyV = function() end, SetWordWrap = function() end,
			SetText = function(s, t) s.text = t end, SetTextColor = function(s, r) s.red = r end, Show = function() end, Hide = function(s) s.text = nil end }
		return line
	end
	AuctionHouseFrame.CommoditiesBuyFrame = { IsShown = function() return true end, GetItemID = function() return PEACEBLOOM end, BuyDisplay = d }
	qty = 100
	ns.NativeAuction.UpdateCeiling(50)
	check(has(line.text, "Prezzo massimo 1s"), "the hundred within it: " .. tostring(line.text))
	local green = line.red
	qty = 150
	ns.NativeAuction.UpdateCeiling(73)
	check(has(line.text, "Oltre 100 unità superi il tuo prezzo massimo di 1s: comprane 100.") and line.red ~= green, "fifty more cost 1s 20c each, whatever the average: " .. tostring(line.text))
end

-- ------------------------------------------- the merchants' tab record

fresh()
V = ns.Vendor
V.Log({ e = "b", i = 765, n = 20, c = 100, p = 300, m = "eu/normal/alliance" })
V.Log({ e = "s", i = 765, n = 20, c = 100, p = 300 })
for s = 1, 12 do
	mock.now = mock.now + 1800
	local st = { at = mock.now, market = "eu/normal/alliance", groups = {} }
	for i = 1, 40 do
		local g = { i = 10000 + i, k = "", n = 5 + s, low = 100, c = 100, p = 40 }
		g.key = V.Key(g)
		st.groups[i] = g
	end
	V.Track(st)
end
local kinds = {}
for _, e in ipairs(V.DB().log) do kinds[e.e] = (kinds[e.e] or 0) + 1 end
check(#V.DB().log <= V.LOG_MAX and kinds.b == 1 and kinds.s == 1, "listings that come and go never push out what was bought and sold: " .. #V.DB().log .. " " .. tostring(kinds.b))

-- ------------------------------ how old the app's prices are, whatever the
-- file's own time: a /reload writes the same prices again

do
	local now
	local function file(extra)
		local d = { version = 3, market = "eu/normal/alliance", attribution = "Test data", prices = { [PEACEBLOOM] = { 120, 130, 500 } }, usual = {}, shopping = {}, deals = {},
			posts = {}, crafts = {}, routes = {}, notices = {}, chars = {}, generated = now - 60, basis = now - 65 }
		for k, v in pairs(extra or {}) do d[k] = v end
		return d
	end
	fresh()
	now = mock.now
	AzerothCapitalAppData = file({ priced = now - 30 * 3600 })
	local function lowest() ns.Touch() return (ns.GetPrice(PEACEBLOOM)), ns.PriceSource(PEACEBLOOM) end
	local function footer() return ns.Terminal.PricesText() end
	check(lowest() == 120, "the app's price")
	check(has(footer(), "|cff") and has(footer(), "30 h fa"), "thirty hours old, in red, though the file is of a minute ago: " .. footer())
	check(ns.Session.DataAgeHours() == 30, "and so for the day's plan")
	-- What was searched after those prices were read is newer, though the
	-- file was written after the search.
	ns.Scan.atAuctionHouse = true
	mock.now = now - 300
	ns.Scan.Saw(PEACEBLOOM, 45, 800)
	mock.now = now
	local min, source = lowest()
	check(min == 45 and source == "scan", "a search of five minutes ago wins over prices of thirty hours: " .. tostring(min) .. " " .. tostring(source))
	-- Why they are old, when the app cannot reach their source.
	check(not has(footer(), "non riesce"), "not said when it can")
	AzerothCapitalAppData = file({ priced = now - 30 * 3600, cutOff = true })
	ns.Touch()
	check(has(footer(), "l'app non riesce a scaricarne di nuovi"), "the app cannot download: " .. footer())
	AzerothCapitalAppData = file({ priced = now - 600, cutOff = true })
	ns.Touch()
	check(not has(footer(), "non riesce"), "prices of ten minutes ago: nothing to say")
	-- An app older than 0.21 gives the file's time only.
	AzerothCapitalAppData = file()
	ns.Touch()
	check(ns.AppPriced(ns.AppData()) == now - 60, "without the prices' time: the file's")
end

-- --------------- two accounts of the game: each character's own last save

do
	local now
	fresh()
	now = mock.now
	AzerothCapitalAppData = { version = 3, market = "eu/normal/alliance", generated = now - 10, basis = now - 20, saves = { [mock.player.guid] = now - 900, ["Player-1-02"] = now - 20 },
			prices = { [PEACEBLOOM] = { 120, 130, 500 } }, usual = {}, shopping = {}, deals = {}, posts = {}, crafts = {}, routes = {}, notices = {}, chars = {} }
	-- Bought ten minutes ago by this character: its save the app read is of
	-- a quarter of an hour ago, the other account's of a moment ago.
	local log = ns.Queue.Log().log
	log[#log + 1] = { i = PEACEBLOOM, n = 20, s = 2400, at = now - 600, c = mock.player.guid }
	ns.Touch()
	check(ns.Queue.Ledger().bought[PEACEBLOOM] == 20, "bought since its own save: not asked for again")
	log[#log].at = now - 1000
	ns.Touch()
	check(ns.Queue.Ledger().bought[PEACEBLOOM] == nil, "before it: the app's lists know")
	ns.AppData().saves = nil
	log[#log].at = now - 600
	ns.Touch()
	check(ns.Queue.Ledger().bought[PEACEBLOOM] == nil, "an older app's file: the newest save of all, as before")
end

print(string.format("house tests: %d passed, %d failed", passed, failed))
os.exit(failed == 0 and 0 or 1)
