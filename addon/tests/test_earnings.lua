-- «Il mio oro» / "My gold" (Earnings.lua, EarningsUI.lua): each change of
-- the gold to its source (a sale's letter and its deposit, purchases,
-- merchants, repairs, quests, loot, flights, trainers, trades, letters
-- between the player's own characters), by day; the days before the record
-- and those with the addon off; what sold and still pays, back on the
-- shopping list; the page in every view. Every name and price made up. Lua
-- 5.1:
--
--   cd addon/tests && lua5.1 test_earnings.lua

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
local function eq(a, b, msg) check(a == b, msg .. " (" .. tostring(a) .. " / " .. tostring(b) .. ")") end
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

-- What the client gives for repairs, flights and letters sent.
local fixing, sending = false, 0
local asks = 900 -- the deposit of a post, as the client says it
RepairAllItems = function() end
TakeTaxiNode = function() end
InRepairMode = function() return fixing end
SendMail = function() end
GetSendMailMoney = function() return sending end
-- (`slow`: a letter stays as it was until the server answers.)
local GOODS = {} -- what is posted: goods the client knows
local itemAt = C_Item.GetItemID
C_Item.GetItemID = function(where) return where == GOODS and 777001 or itemAt(where) end
local slow, takeAtOnce = false, TakeInboxMoney
TakeInboxMoney = function(i) if not slow then takeAtOnce(i) end end
C_AuctionHouse.CalculateItemDeposit = function() return asks end
C_AuctionHouse.CalculateCommodityDeposit = function() return asks end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
local db = AzerothCapitalDB
local guid = UnitGUID("player")
local DAY = 86400
local function key(t) return ns.Play.LocalDay(t) end

-- Two days before, a point of gold each, by the record of "gold earned
-- today"; then the login with more than was last seen.
mock.now = os.time({ year = 2026, month = 12, day = 20, hour = 15 })
db.characters = db.characters or {}
db.characters[guid] = { name = "Liraen", money = 90000, moneyLog = { { mock.now - 2 * DAY, 50000 }, { mock.now - 2 * DAY + 3600, 80000 }, { mock.now - DAY, 90000 } } }
mock.player.money = 100000
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")
local E, U, T = ns.Earnings, ns.EarningsUI, ns.Terminal
local c = ns.Char()
db.settings.autoMail, db.settings.autoBank, db.settings.autoScan = false, false, false

do
	eq(c.purse[key(mock.now - 2 * DAY)].n, 30000, "the days before, by the points kept")
	eq(c.purse[key(mock.now - DAY)].n, 10000, "a day's net, from the last of the day before")
	eq(c.purse[key(mock.now)].n, 10000, "what changed with the addon off has no source")
	eq(c.purse[key(mock.now)].g, 100000, "the gold now")
end

local function today() return c.purse[key(mock.now)] end
local function money(delta)
	mock.player.money = mock.player.money + delta
	mock.fire("PLAYER_MONEY")
end
local function wait(s) mock.now = mock.now + s end

-- ------------------------------------------------------------ the sources
do
	money(1500)
	eq(today().i.l, 1500, "no window open: loot")
	money(-200)
	eq(today().o.x, 200, "gold that goes with none: other")
	-- A quest, its money said after and before the change.
	wait(60)
	money(2500)
	mock.fire("QUEST_TURNED_IN", 77, 900, 2500)
	eq(today().i.q, 2500, "a quest's money, told after")
	eq(today().i.l, 1500, "not loot")
	wait(60)
	mock.fire("QUEST_TURNED_IN", 78, 900, 700)
	money(700)
	eq(today().i.q, 3200, "told before")
	mock.fire("QUEST_TURNED_IN", 79, 900, 0)
	wait(60)
	money(10)
	eq(today().i.l, 1510, "a quest without money changes nothing")
	-- A merchant.
	wait(60)
	mock.fire("MERCHANT_SHOW")
	money(400)
	money(-90)
	eq(today().i.v, 400, "sold to a merchant")
	eq(today().o.m, 90, "bought from one")
	RepairAllItems()
	money(-1200)
	eq(today().o.r, 1200, "repairs, all at once")
	fixing = true
	money(-30)
	fixing = false
	eq(today().o.r, 1230, "one piece at a time")
	RepairAllItems(true)
	money(-5)
	eq(today().o.m, 95, "the guild's gold paid the repairs: the next is a purchase")
	mock.fire("MERCHANT_CLOSED")
	-- A trainer, a flight.
	wait(60)
	mock.fire("TRAINER_SHOW")
	money(-1000)
	mock.fire("TRAINER_CLOSED")
	eq(today().o.s, 1000, "a trainer")
	wait(60)
	mock.fire("TAXIMAP_OPENED")
	TakeTaxiNode(3)
	mock.fire("TAXIMAP_CLOSED")
	money(-110)
	eq(today().o.f, 110, "a flight, paid as the map closes")
	wait(60)
	money(-7)
	eq(today().o.x, 207, "a minute after, no longer")
	-- A trade: the gold moves as the window closes.
	mock.fire("TRADE_SHOW")
	mock.fire("TRADE_CLOSED")
	money(5000)
	eq(today().i.t, 5000, "a trade")
	wait(60)
end

-- ------------------------------------------------------- the auction house
do
	mock.fire("AUCTION_HOUSE_SHOW")
	money(-6000)
	eq(today().o.b, 6000, "a purchase")
	C_AuctionHouse.PostCommodity(GOODS, 2, 5, 9000)
	money(-900)
	eq(today().o.d, 900, "a deposit")
	mock.fire("AUCTION_HOUSE_CLOSED")
	wait(60)
end

-- ------------------------------------------------------------- the letters
do
	-- (The game's answer comes a moment after the letter is taken.)
	mock.mail = {
		{ money = 43650, daysLeft = 29.5, items = {}, invoice = { "seller", "Elixir of Lion's Strength", "Somebuyer", 45000, 45000, 900, 2250, 0, 0, 0, 5 } },
		{ money = 2000, daysLeft = 20, items = {} },
		{ money = 300, daysLeft = 20, items = {}, player = true, sender = "Varek" },
		{ money = 70000, daysLeft = 20, items = {}, player = true, sender = "Altra" },
	}
	db.characters.alt = { name = "Altra", guid = "Player-1403-0C0C0C0C", money = 250000, seen = { money = mock.now - 3600 }, region = c.region, ruleset = c.ruleset, faction = c.faction, realm = c.realm }
	mock.fire("MAIL_SHOW")
	mock.fire("MAIL_INBOX_UPDATE")
	TakeInboxMoney(1)
	money(43650)
	eq(today().i.a, 42750, "a sale, after the cut")
	eq(today().i.d, 900, "its deposit back")
	mock.fire("MAIL_INBOX_UPDATE")
	TakeInboxMoney(1)
	money(2000)
	eq(today().i.b, 2000, "a bid that lost comes back")
	mock.fire("MAIL_INBOX_UPDATE")
	-- Two at once, one change of the gold for both.
	TakeInboxMoney(1)
	mock.fire("MAIL_INBOX_UPDATE")
	TakeInboxMoney(1)
	money(70300)
	eq(today().i.p, 300, "another player's letter")
	eq(today().i.o, 70000, "from a character of yours")
	sending = 40000
	SendMail("Altra", "gold", "")
	money(-40030)
	eq(today().o.o, 40000, "to a character of yours")
	eq(today().o.p, 30, "the postage")
	sending = 1000
	SendMail("Varek", "gold", "")
	money(-1030)
	eq(today().o.p, 1060, "to someone else: spent")
	mock.fire("MAIL_CLOSED")
	local text = {}
	for _, d in pairs(c.purse) do for _, side in ipairs({ d.i or {}, d.o or {}, }) do for k, v in pairs(side) do text[#text + 1] = tostring(k) .. tostring(v) end end end
	check(not has(table.concat(text), "Varek") and not has(table.concat(text), "Altra"), "no name is kept")
	sending = 0
	wait(60)
end

-- --------------------------------------------------------------- the sums
do
	local t = E.Total({ c }, 1)
	eq(t.into.a, 42750, "the day's sales")
	eq(t.out.d, nil, "the deposit came back: nothing spent")
	eq(t.out.b, 4000, "the bid came back: what was spent for good")
	eq(t.moved, 30000, "moved between your characters: apart")
	local all = 42750 + 1510 + 3200 + 400 + 5000 + 300
	eq(t.earned, all, "earned")
	eq(t.spent, 4000 + 95 + 1230 + 1000 + 110 + 207 + 1060, "spent")
	eq(t.net, t.earned - t.spent + 10000, "the day's net")
	eq(mock.player.money, 100000 + t.net - 10000 + t.moved, "and the gold in the bags agrees to the copper")
	local days = E.Days({ c }, 7)
	eq(#days, 3, "three days")
	eq(days[1].key, key(mock.now), "the latest first")
	eq(days[3].net, 30000, "one with no source")
	-- More deposits back than paid: they were paid before.
	local s = E.Total({ { purse = { [key(mock.now)] = { i = { d = 500 }, o = { d = 200 } } } } }, 1)
	eq(s.spent, 0, "no spending below nothing")
	eq(s.earned, 300, "what came back is not lost either")
	-- Midnight: the next day begins, the old ones go after E.DAYS.
	c.purse["20250101"] = { g = 1, i = { l = 5 }, o = {} }
	wait(DAY)
	money(25)
	eq(today().i.l, 25, "a new day")
	eq(c.purse["20250101"], nil, "the oldest leave")
	eq(ns.Goal.PastDay(mock.now), "Today", "today in words")
	eq(ns.Goal.PastDay(mock.now - DAY), "yesterday", "yesterday")
	eq(ns.Goal.PastDay(mock.now - 2 * DAY), "Saturday 19 December", "a day before them")
end

-- -------------------------------------------------- what sold, made again
-- (The auction house is away.)
local atHouse = false
ns.Items.AuctionOpen = function() return atHouse end
local ELIXIR, HERB, HERB2, DULL, FAR = 2454, 2447, 2449, 118, 3390
local prices = {}
local function setUp()
	for id, p in pairs({ [ELIXIR] = { 9000, 9000, 900 }, [HERB] = { 100, 100, 9000 }, [HERB2] = { 200, 200, 9000 }, [DULL] = { 100, 100, 900 }, [FAR] = { 7000, 7000, 900 } }) do prices[id] = p end
	AzerothCapitalAppData = { version = 3, generated = mock.now, basis = mock.now, priced = mock.now, market = ns.Scan.Market(), sales = { from = "observed" }, lang = "en", prices = prices, usual = {}, sell = {}, shopping = {}, crafts = {}, plan = {}, deals = {}, resales = {}, routes = {}, carry = {}, posts = {}, notices = {}, events = {}, recipes = {}, terminal = {} }
	db.schematics = {
		[1] = { name = "Elixir", prof = "Alchemy", out = ELIXIR, min = 1, max = 1, r = { { HERB, 2 }, { HERB2, 1 } } },
		[2] = { name = "Dull Potion", prof = "Alchemy", out = DULL, min = 1, max = 1, r = { { HERB, 5 } } },
		[3] = { name = "Far Potion", prof = "Alchemy", out = FAR, min = 1, max = 1, r = { { HERB, 4 } } },
	}
	c.recipes = { [1] = { prof = "Alchemy" }, [2] = { prof = "Alchemy" }, [3] = { prof = "Alchemy" } }
	c.professions = { { name = "Alchemy", rank = 200, max = 225 } }
	C_Item.GetItemCount = function() return 0 end
	GetItemCount = C_Item.GetItemCount
	ns.Pack = { Price = function() return nil end, WAIT = 0 }
	c.auctions, c.ends, c.posts, c.shopRecipes, c.follow = {}, {}, {}, nil, nil
	c.invoices = {
		{ kind = "sale", item = "Elixir", itemId = ELIXIR, n = 10, amount = 80000, at = mock.now - DAY },
		{ kind = "sale", item = "Dull Potion", itemId = DULL, n = 10, amount = 900, at = mock.now - DAY },
		{ kind = "sale", item = "Far Potion", itemId = FAR, n = 3, amount = 20000, at = mock.now - 20 * DAY },
		{ kind = "purchase", item = "Peacebloom", itemId = HERB, n = 40, amount = 4000, at = mock.now - 3600 },
	}
	ns.Touch()
	ns.Moved()
end
do
	setUp()
	local all = E.Again()
	eq(#all, 1, "one of the three: one does not pay, one sold too long ago")
	eq(all[1] and all[1].spell, 1, "the elixir")
	check(all[1] and all[1].n >= 1 and all[1].gain > 0, "how many, for what: " .. tostring(all[1] and all[1].n) .. ", " .. tostring(all[1] and all[1].gain))
	eq(all[1] and all[1].n, ns.Home.ToMake(ns.CraftQueue.Valued({ { spell = 1 } })[1], ns.Home.Made()), "as many as Today says")
	-- The gold pays fewer: as many as it pays.
	local rich = mock.player.money
	mock.player.money = 1000
	ns.Touch() ns.Moved()
	local few = E.Again()
	check(#few == 0 or few[1].n < all[1].n, "with little gold, fewer or none")
	mock.player.money = rich
	ns.Touch() ns.Moved()
	eq(E.AgainOf(DULL), nil, "not the one that does not pay")
	-- After the mail, once a day.
	local note = E.Offer()
	check(note and has(note.text, "Elixir sold and still pays") and note.action == "gold", "said once the mail is taken: " .. tostring(note and note.text))
	eq(E.Offer(), nil, "once a day")
	ns.News.Open(note)
	eq(T.tab, "gold", "its click opens the page")
	eq(U.mode, "goods", "on what sold")
	-- The page's button and /ac again: on the list, and followed.
	eq(E.MakeAgain(), 1, "one recipe put on the list")
	eq((ns.NativeCraft.OnList()), 1, "it is there")
	eq(c.shopRecipes[1].s, 1, "that one")
	eq(c.shopRecipes[1].n, all[1].n, "as many")
	eq(ns.Follow.Get(), "craft", "and followed")
	eq(#E.Again(), 0, "no longer offered")
	eq(E.MakeAgain(), nil, "nothing left")
	ns.Follow.Stop()
	c.shopRecipes = nil
	ns.Touch() ns.Moved()
	ns.Command("again")
	eq((ns.NativeCraft.OnList()), 1, "/ac again")
	ns.Follow.Stop()
	c.shopRecipes = nil
	ns.Touch() ns.Moved()
end

-- --------------------------------------------------------------- the page
local function rows(col)
	local out = {}
	for _, b in ipairs(col.rows) do if b:IsShown() then out[#out + 1] = b end end
	return out
end
local function line(b) return tostring(b.left:GetText()) .. " | " .. tostring(b.right:GetText()) end
local function find(col, part) for _, b in ipairs(rows(col)) do if has(line(b), part) then return b end end end

do
	ns.Command("gold")
	eq(T.tab, "gold", "the page opens")
	eq((T.GroupOf("gold")).id, "trade", "in the Trade tab")
	local p = T.panes.gold
	U.Layout(p, 900, 640)
	U.View("sources")
	U.Refresh()
	check(find(p.list, "Auction sales") and has(line(find(p.list, "Auction sales")), "4g 27s"), "the sales of the week")
	check(find(p.list, "Repairs"), "the repairs")
	check(find(p.list, "No source known"), "what has no source, said so")
	-- (The sales whose gold was taken: the letters of 10 elixirs were not.)
	check(find(p.parts, "Yesterday"), "no letter known: day by day")
	c.invoices[1].got = mock.now - DAY
	U.Refresh()
	check(find(p.parts, "10× #2454") and has(line(find(p.parts, "10× #2454")), "8g"), "what was sold, beside it")
	U.Choose("ob")
	check(has(p.name:GetText(), "Auction purchases") and find(p.parts, "40× "), "what was bought")
	check(find(p.parts, "Other") and has(line(find(p.parts, "Other")), "4") or not find(p.parts, "Other"), "and what no letter says")
	U.Choose("or")
	check(find(p.parts, "Yesterday"), "repairs, day by day")
	-- One character or all of them.
	local chips = {}
	for _, row in ipairs(p.bars) do for _, b in ipairs(row) do if b:IsShown() then chips[tostring(b.label:GetText())] = b end end end
	check(chips["Only this one"] and chips["All characters"], "more than one character: which to count")
	db.characters.alt.purse = { [key(mock.now)] = { g = 250000, i = { l = 990000 }, o = {} } }
	chips["All characters"]:Click()
	check(has(line(find(p.list, "Loot")), "99g"), "the other one's too")
	chips["Only this one"]:Click()
	check(not has(line(find(p.list, "Loot")), "99g"), "this one alone")
	chips["All characters"]:Click()
	U.View("days")
	check(has(line(rows(p.list)[1]), "Today"), "the days, the latest first")
	U.View("goods")
	check(find(p.list, "again"), "the goods sold: the one to make again is marked")
	local again
	for _, b in ipairs(p.bars[2]) do if b:IsShown() then again = b end end
	check(again and has(again.label:GetText(), "Make it all again (1)"), "one click for all of them: " .. tostring(again and again.label:GetText()))
	U.Choose(ELIXIR)
	eq(p.buttons[1]:GetText(), "Make it again", "or for one")
	p.buttons[1]:Click()
	eq((ns.NativeCraft.OnList()), 1, "on the list")
	ns.Follow.Stop()
	c.shopRecipes = nil
	ns.Touch() ns.Moved()
	U.View("chars")
	eq(#rows(p.list), 2, "both characters")
	check(has(line(find(p.list, "Altra")), "25g"), "the other's gold")
	check(has(p.cards[1].sub:GetText(), "2 characters"), "all your gold")
	-- The production page has the button too, beside the professions.
	T.Select("production")
	check(T.panes.production.again:IsShown() and has(T.panes.production.again:GetText(), "(1)"), "to craft and buy: the button")
	T.panes.production.again:Click()
	eq((ns.NativeCraft.OnList()), 1, "its click")
	check(not T.panes.production.again:IsShown(), "then it goes")
	-- Today's gold card opens the page.
	T.StatCards()[1].click()
	eq(T.tab, "gold", "from Today's gold")
	-- Every view, every size, every language.
	for _, lang in ipairs({ "it", "en", "de", "fr", "es" }) do
		ns.SetLanguage(lang)
		for _, size in ipairs({ { 640, 420 }, { 900, 620 } }) do
			T.frame:SetSize(size[1], size[2])
			U.Layout(p, size[1] - 20, size[2] - 90)
			for _, v in ipairs(U.VIEWS) do U.View(v) U.Refresh() end
		end
	end
	ns.SetLanguage("en")
end

-- ------------------------------------------------- what an outside read found
do
	wait(DAY)
	local d
	-- Several goods with one click: a deposit each, all of them deposits.
	mock.fire("AUCTION_HOUSE_SHOW")
	asks = 22500
	C_AuctionHouse.PostItem(GOODS, 2, 5, nil, 90000)
	mock.fire("AUCTION_MULTISELL_START", 5)
	for i = 1, 5 do wait(1) money(-4500) mock.fire("AUCTION_MULTISELL_UPDATE", i, 5) end
	d = today()
	eq(d.o.d, 22500, "five swords posted: five deposits")
	eq(d.o.b, nil, "none of them a purchase")
	wait(3)
	money(-700)
	eq(d.o.b, 700, "a purchase right after is one")
	asks = 500
	-- A post refused, or asked about: the next purchase is a purchase; the
	-- deposit of the one confirmed is a deposit however late.
	C_AuctionHouse.PostItem(GOODS, 2, 1, nil, 90000)
	mock.fire("AUCTION_HOUSE_POST_ERROR")
	wait(2)
	money(-300)
	eq(d.o.b, 1000, "a post refused takes no purchase")
	C_AuctionHouse.PostItem(GOODS, 2, 1, nil, 90000)
	mock.fire("AUCTION_HOUSE_POST_WARNING", 1)
	wait(20)
	C_AuctionHouse.ConfirmPostItem(GOODS, 2, 1, nil, 90000)
	money(-500)
	eq(d.o.d, 23000, "one confirmed later has its deposit")
	-- Two waiting and one refused: the other's deposit is still one. Goods
	-- that ask none leave nothing waiting.
	C_AuctionHouse.PostItem(GOODS, 2, 1, nil, 90000)
	C_AuctionHouse.PostItem(GOODS, 2, 1, nil, 90000)
	mock.fire("AUCTION_HOUSE_POST_ERROR")
	money(-500)
	eq(d.o.d, 23500, "one of two refused: the other's deposit")
	asks = 0
	for _ = 1, 3 do C_AuctionHouse.PostItem(GOODS, 2, 1, nil, 90000) end
	money(-400)
	eq(d.o.b, 1400, "goods with no deposit: the purchase after is one")
	local sells = ns.Guard.VendorPrice
	ns.Guard.VendorPrice = function() return 100 end
	C_AuctionHouse.PostItem(GOODS, 2, 1, nil, 90000)
	money(-500)
	eq(d.o.d, 24000, "none said of goods a merchant buys: a deposit all the same")
	ns.Guard.VendorPrice = sells
	-- A purchase while several are posted, and long after the game stopped
	-- posting without a word.
	asks = 2500
	C_AuctionHouse.PostItem(GOODS, 2, 5, nil, 90000)
	mock.fire("AUCTION_MULTISELL_START", 5)
	money(-500)
	mock.fire("AUCTION_MULTISELL_UPDATE", 1, 5)
	money(-250000)
	eq(d.o.d, 24500, "five being posted: one deposit so far")
	eq(d.o.b, 251400, "and the purchase meanwhile is one")
	wait(600)
	money(-600)
	eq(d.o.b, 252000, "nor is what goes ten minutes later a deposit")
	mock.fire("AUCTION_HOUSE_CLOSED")
	-- An own character with a surname, as the mailbox writes it; the game
	-- asking first for ten seconds.
	db.characters.alt.surname = "Stonefield"
	mock.mail = { { money = 7000, daysLeft = 20, items = {}, player = true, sender = "Altra Stonefield" }, { money = 0, cod = 50000, daysLeft = 3, items = { { itemID = 2454, count = 5 } }, player = true, sender = "Varek Stone" } }
	mock.fire("MAIL_SHOW")
	mock.fire("MAIL_INBOX_UPDATE")
	TakeInboxMoney(1)
	money(7000)
	eq(d.i.o, 7000, "from a character of yours, by its full name")
	sending = 4000
	SendMail("altra stonefield", "gold", "")
	wait(10)
	money(-4030)
	eq(d.o.o, 4000, "and to it, though the game asked first")
	sending = 1000
	SendMail("Altra Dusk", "gold", "")
	money(-1030)
	eq(d.o.p, 1060, "another player with the same first name is another player")
	sending = 0
	-- A letter paid on delivery.
	mock.fire("MAIL_INBOX_UPDATE")
	TakeInboxItem(1, 1)
	money(-50000)
	eq(d.o.c, 50000, "a letter paid on delivery is not one sent")
	eq(d.o.p, 1060, "and no postage")
	mock.fire("MAIL_CLOSED")
	-- The guild's bank is no loot; repairs pressed twice.
	wait(60)
	mock.fire("GUILDBANKFRAME_OPENED")
	money(900)
	mock.fire("GUILDBANKFRAME_CLOSED")
	eq(d.i.l, nil, "gold out of the guild's bank is no loot")
	mock.fire("MERCHANT_SHOW")
	RepairAllItems()
	money(-120)
	RepairAllItems()
	wait(4)
	money(-800)
	eq(d.o.r, 120, "repairs pressed twice")
	eq(d.o.m, 800, "what is bought after is bought")
	mock.fire("MERCHANT_CLOSED")
	db.characters.alt.surname = nil
	-- The clock moved back past midnight: the difference counts once.
	local ahead = key(mock.now + DAY)
	c.purse[ahead] = { g = mock.player.money - 5000, i = {}, o = {} }
	E.Start()
	local n = d.n
	eq(n, 5000, "what the day ahead did not know")
	E.Start()
	E.Start()
	eq(d.n, n, "not again at each login")
	c.purse[ahead] = nil
end

-- What is under the figures agrees with them: the sales whose gold was
-- taken, on the day it was; deposits that came back on another day.
do
	local kept = { purse = c.purse, invoices = c.invoices, since = c.purseSince, alt = db.characters.alt }
	db.characters.alt = nil
	c.invoices = { { kind = "sale", item = "Elixir", itemId = 2454, n = 60, amount = 3000000, at = mock.now - 3 * DAY } }
	c.purse = nil
	E.Start()
	mock.fire("AUCTION_HOUSE_SHOW")
	asks = 9000
	C_AuctionHouse.PostCommodity(GOODS, 2, 5, 9000)
	money(-9000)
	money(-2000)
	mock.fire("AUCTION_HOUSE_CLOSED")
	wait(DAY)
	local function sale(name, bid, dep, hours, n) return { money = bid + dep - bid * 0.05, daysLeft = 30 - hours / 24, items = {}, invoice = { "seller", name, "Somebuyer", bid, bid, dep, bid * 0.05, 0, 0, 0, n } } end
	mock.mail = { sale("Item A", 1000000, 3000, 20, 5), sale("Item B", 100000, 2000, 2, 4) }
	mock.fire("MAIL_SHOW")
	mock.fire("MAIL_INBOX_UPDATE")
	ns.CaptureMail()
	TakeInboxMoney(1)
	money(953000)
	mock.fire("MAIL_INBOX_UPDATE")
	-- (One taken before the mailbox's record has it: when the window closes.)
	local late = table.remove(c.invoices)
	TakeInboxMoney(1)
	money(97000)
	c.invoices[#c.invoices + 1] = late
	mock.fire("MAIL_CLOSED")
	check(late.item == "Item B" and late.got == mock.now, "the last letter's day too")
	ns.Command("gold")
	local p = T.panes.gold
	U.Layout(p, 900, 640)
	U.View("sources")
	U.Choose("ia")
	U.Refresh()
	check(has(p.first:GetText(), "104g 50s"), "the sales taken: " .. tostring(p.first:GetText()))
	check(not find(p.parts, "60× "), "none from before the record")
	check(find(p.parts, "5× Item A") and has(line(find(p.parts, "5× Item A")), "95g"), "the letter that came yesterday, taken today")
	check(find(p.parts, "4× Item B") and has(line(find(p.parts, "4× Item B")), "9g 50s"), "and today's")
	check(not find(p.parts, "Other"), "they make it all")
	U.Choose("od")
	check(has(line(find(p.parts, "Yesterday")), "90s") and has(line(find(p.parts, "Today")), "+"), "deposits, day by day: paid, then back")
	U.View("days")
	U.Choose(key(mock.now))
	check(find(p.parts, "Deposits and bids returned"), "what came back that day has its name")
	c.purse, c.invoices, c.purseSince, db.characters.alt = kept.purse, kept.invoices, kept.since, kept.alt
	E.Start()
end

-- The crafts advised are those Today would say, at the gain Today says, once,
-- and never at a loss.
do
	local HOUSE = ns.Scan.Market()
	local held = {}
	local function world(o)
		setUp()
		held = o.held or {}
		C_Item.GetItemCount = function(id) return held[id] or 0 end
		GetItemCount = C_Item.GetItemCount
		mock.player.money = o.money or 1000000
		for k in pairs(prices) do prices[k] = nil end
		for id, p in pairs(o.prices) do prices[id] = p end
		db.schematics, c.recipes, c.invoices, c.cooldowns = {}, {}, {}, {}
		for s, r in pairs(o.recipes) do
			db.schematics[s] = { name = r[1], prof = "Alchemy", out = r[2], min = 1, max = 1, r = r[3] }
			c.recipes[s] = { prof = "Alchemy" }
		end
		for _, id in ipairs(o.sold) do c.invoices[#c.invoices + 1] = { kind = "sale", item = "i" .. id, itemId = id, n = 10, amount = 80000, at = mock.now - DAY } end
		AzerothCapitalAppData.market = HOUSE
		AzerothCapitalAppData.crafts, AzerothCapitalAppData.shopping, AzerothCapitalAppData.plan = o.crafts or {}, o.shopping or {}, o.plan or { gold = o.money or 1000000, reserve = 0 }
		ns.Touch() ns.Moved()
		wait(2)
	end
	local function moved() ns.Touch() ns.Moved() wait(2) end
	local function said(spell) for _, k in ipairs(T.OwnCrafts()) do if k.spell == spell and not k.later then return k end end end
	local A, B2, M = 2454, 3390, 2447
	-- One craft's herbs held: the first pays, ten lose: the one that pays.
	world({ prices = { [A] = { 9400, 9400, 900 }, [M] = { 1000, 1000, 9000 } }, recipes = { [1] = { "Potion", A, { { M, 9 } } } }, sold = { A }, held = { [M] = 9 } })
	check(ns.CraftQueue.Valued({ { spell = 1 } })[1].profit > 0, "one craft pays")
	check(ns.CraftQueue.Value(1, {}, 10).profit < 0, "ten lose")
	eq(said(1) and said(1).n, 1, "Today says that one")
	eq(#E.Again() == 1 and E.Again()[1].n, 1, "so does this")
	-- The gain is the batch's, the one Today says.
	world({ prices = { [A] = { 5000, 5000, 900 }, [M] = { 1000, 1000, 9000 } }, recipes = { [1] = { "Potion", A, { { M, 4 } } } }, sold = { A }, held = { [M] = 4 } })
	local e, k = E.Again()[1], said(1)
	check(e and k and e.n == k.n and e.gain == k.profit and e.gain < e.n * ns.CraftQueue.Valued({ { spell = 1 } })[1].profit, "the batch's own gain: " .. tostring(e and e.gain) .. " / " .. tostring(k and k.profit))
	-- Every herb held: nothing to buy, followed, and not offered again.
	world({ prices = { [A] = { 9000, 9000, 900 }, [M] = { 1000, 1000, 9000 } }, recipes = { [1] = { "Potion", A, { { M, 2 } } } }, sold = { A }, held = { [M] = 100 } })
	eq(E.MakeAgain(), 1, "nothing to buy: followed")
	eq((ns.NativeCraft.OnList()), 0, "nothing on the list")
	moved()
	eq(#E.Again(), 0, "not offered again")
	eq(E.MakeAgain(), nil, "nor started again")
	eq(ns.Follow.Left(1), 10, "ten to make")
	eq(E.Offer(), nil, "nor said again at the mailbox")
	ns.Follow.Stop()
	-- Gold for one of two: the second is not offered with the same gold.
	local two = { prices = { [A] = { 9000, 9000, 900 }, [B2] = { 8000, 8000, 900 }, [M] = { 1000, 1000, 9000 } }, recipes = { [1] = { "Potion", A, { { M, 2 } } }, [2] = { "Tonic", B2, { { M, 2 } } } }, sold = { A, B2 }, money = 23000 }
	world(two)
	eq(#E.Again(), 1, "gold for one of them")
	eq(E.MakeAgain(), 1, "that one")
	moved()
	eq(#E.Again(), 0, "the gold is spoken for")
	eq((ns.NativeCraft.OnList()), 1, "and the list has one")
	ns.Follow.Stop()
	c.shopRecipes = nil
	-- The app's plan has the gold first; what it plans goes at its own count.
	two.sold, two.money = { B2 }, 45000
	two.crafts = { { spell = 1, n = 20, profit = 130000, name = "Potion", outlet = "auction", r = { { i = M, n = 2 } } } }
	two.shopping = { { i = M, n = 40, cost = 40000, max = 1100, vendor = false, u = { { s = 1, n = 40 } }, name = "Herb" } }
	two.plan = { profit = 130000, cash = 40000, gold = 45000, reserve = 0, who = mock.player.guid }
	world(two)
	eq(#E.Again(), 0, "the plan's materials come first")
	two.sold, two.money, two.plan.gold = { A }, 1000000, 1000000
	world(two)
	e = E.Again()[1]
	check(e and e.n == 20 and e.gain == 130000, "what the plan makes: its count and its profit")
	E.MakeAgain()
	eq(ns.NativeCraft.Remembered().crafts, 20, "and that on the list")
	ns.Follow.Stop()
	c.shopRecipes = nil
	two.money, two.plan.gold = 20000, 20000
	world(two)
	e = E.Again()[1]
	check(e and e.n < 20 and e.n > 0, "fewer with little gold: " .. tostring(e and e.n))
	E.MakeAgain()
	eq(ns.NativeCraft.Remembered().crafts, e and e.n, "the list has what the button said")
	ns.Follow.Stop()
	c.shopRecipes = nil
	-- Two recipes of the same herbs, held for one: the list buys the other's.
	local B = 3390
	world({ prices = { [A] = { 9000, 9000, 900 }, [B] = { 8000, 8000, 900 }, [M] = { 1000, 1000, 9000 } }, recipes = { [1] = { "Potion", A, { { M, 2 } } }, [2] = { "Tonic", B, { { M, 2 } } } }, sold = { A, B }, held = { [M] = 20 } })
	eq(#E.Again(), 2, "both pay")
	eq(E.MakeAgain(), 2, "both started")
	moved()
	local function toBuy()
		local set = ns.NativeAuction.RecipeSet(ns.NativeCraft.Remembered())
		return set and set.lines[1] and set.lines[1].need
	end
	eq(toBuy(), 20, "the herbs held go once: the list buys twenty")
	ns.Follow.Stop()
	c.shopRecipes = nil
	moved()
	-- One after the other: the first had all it takes and was not listed.
	eq(E.MakeAgain(1), 1, "the first alone")
	eq((ns.NativeCraft.OnList()), 0, "nothing to buy: not listed")
	moved()
	eq(E.MakeAgain(2), 1, "then the second")
	moved()
	eq(toBuy(), 20, "and the list knows what the first takes")
	ns.Follow.Stop()
	c.shopRecipes = nil
	-- What pays asks more gold than there is to spend: said so.
	world({ prices = { [A] = { 9000, 9000, 900 }, [M] = { 1000, 1000, 9000 } }, recipes = { [1] = { "Potion", A, { { M, 2 } } } }, sold = { A }, money = 1500 })
	do
		local flash, was = nil, ns.Flash
		ns.Flash = function(x) flash = x return was(x) end
		eq(E.MakeAgain(), nil, "too little gold")
		check(has(flash, "your gold does not pay"), "and it says why: " .. tostring(flash))
		ns.Flash = was
	end
	-- Two transmutes, one followed already: the other waits its cooldown.
	world({ prices = { [A] = { 90000, 90000, 900 }, [B] = { 80000, 80000, 900 }, [M] = { 1000, 1000, 9000 } }, recipes = { [17565] = { "One", A, { { M, 2 } } }, [17561] = { "Two", B, { { M, 2 } } } }, sold = { A, B } })
	eq(#E.Again(), 1, "one transmute to make")
	ns.Follow.Craft(ns.Sets.ForRecipe(17561, 1))
	moved()
	eq(#E.Again(), 0, "one followed: not the other")
	check(ns.Home.Turn(17561) and not ns.Home.Turn(17565), "its turn everywhere")
	ns.Follow.Stop()
	c.shopRecipes = nil
	-- Two recipes of one thing, the better one on its cooldown: the other.
	world({ prices = { [A] = { 9000, 9000, 900 }, [M] = { 1000, 1000, 9000 } }, recipes = { [1] = { "Fast", A, { { M, 1 } } }, [2] = { "Slow", A, { { M, 2 } } } }, sold = { A } })
	eq(E.Again()[1] and E.Again()[1].spell, 1, "the one that earns most")
	eq(#E.Again(), 1, "alone")
	c.cooldowns[1] = mock.now + 80000
	moved()
	eq(E.Again()[1] and E.Again()[1].spell, 2, "on its cooldown: the other")
	-- The list full: said so, not that nothing pays.
	local many = { prices = { [M] = { 100, 100, 9000 } }, recipes = {}, sold = {} }
	for n = 1, 10 do many.prices[20000 + n], many.recipes[n], many.sold[n] = { 9000 - 100 * n, 9000 - 100 * n, 900 }, { "Rec" .. n, 20000 + n, { { M, 2 } } }, 20000 + n end
	world(many)
	eq(#E.Again(), 8, "as many as the list holds")
	eq(E.MakeAgain(), 8, "all on it")
	moved()
	local flash, was = nil, ns.Flash
	ns.Flash = function(t) flash = t return was(t) end
	eq(E.MakeAgain(), nil, "no room for more")
	check(has(flash, "8 recipes already"), "and it says why: " .. tostring(flash))
	ns.Flash = was
	ns.Follow.Stop()
	c.shopRecipes = nil
	-- An auction sold since the house was last seen is not still to take in.
	local function post(id) return table.concat({ id, A, 5, 10000, mock.now - 7200, 24, "" }, ":") end
	c.seen = c.seen or {}
	c.seen.auctions, c.auctions = mock.now - 3600, { { i = A, n = 5, a = 71, p = 10000, t = 86400 }, { i = A, n = 5, a = 72, p = 10000, t = 86400 } }
	c.posts, c.ends = { post(71), post(72) }, {}
	moved()
	local _, open = E.Coming(c)
	eq(open, 2, "two on sale")
	ns.Auctions.RecordEnd(71, A, 0, "s", "y", mock.now - 600)
	moved()
	_, open = E.Coming(c)
	eq(open, 1, "one of them sold")
	c.posts, c.ends, c.auctions = {}, {}, {}
	mock.player.money = 1000000
	E.Start()
	setUp()
	c.invoices[1].got = mock.now - DAY
end

-- Letters: one asked for twice comes once; the item's name that comes later;
-- gold refused by the mailbox is not on its way. Two characters with one
-- first name.
do
	wait(DAY)
	local function letters(...) mock.mail = { ... } mock.fire("MAIL_SHOW") mock.fire("MAIL_INBOX_UPDATE") end
	local function sale(name) return { money = 19000, daysLeft = 29, items = {}, invoice = { "seller", name, "Somebuyer", 20000, 20000, 0, 1000, 0, 0, 0, 5 } } end
	local take = TakeInboxMoney
	slow = true
	letters(sale("Item C"), { money = 15000, daysLeft = 20, items = {}, player = true, sender = "Varek Stone" })
	take(1)
	mock.fire("MAIL_INBOX_UPDATE")
	take(1)
	money(19000)
	table.remove(mock.mail, 1)
	mock.fire("MAIL_INBOX_UPDATE")
	take(1)
	money(15000)
	local d = today()
	eq(d.i.a, 19000, "a sale asked for twice counts once")
	eq(d.i.p, 15000, "the player's letter is one")
	mock.fire("MAIL_CLOSED")
	wait(60)
	local late = sale("")
	letters(late)
	late.invoice[2] = "Item D"
	c.invoices = { { kind = "sale", item = "Item D", itemId = 2454, n = 5, amount = 19000, at = mock.now - 60 } }
	take(1)
	money(19000)
	eq(c.invoices[1].got, mock.now, "a name that comes later: its sale is dated")
	slow, mock.mail = false, {}
	mock.fire("MAIL_CLOSED")
	wait(60)
	db.characters.alt = { name = "Altra", surname = "Stonefield", money = 2000000, guid = guid .. "1", realm = c.realm, faction = c.faction }
	db.characters.alt2 = { name = "Altra", surname = "Dusk", money = 1000000, guid = guid .. "2", realm = c.realm, faction = c.faction }
	sending = 400000
	mock.fire("MAIL_SHOW")
	SendMail("Altra", "x", "")
	mock.fire("MAIL_FAILED")
	mock.fire("MAIL_CLOSED")
	wait(40)
	mock.fire("MERCHANT_SHOW")
	money(-3000)
	mock.fire("MERCHANT_CLOSED")
	eq(today().o.o, nil, "a letter refused moves nothing")
	eq(today().o.m, 3000, "the purchase after is one")
	U.View("chars")
	local names = {}
	for _, p in ipairs(E.Characters()) do names[#names + 1] = p.name end
	eq(table.concat(names, ", "), "Liraen, Altra Stonefield, Altra Dusk", "one first name: with the surname")
	U.Choose("alt")
	eq(T.panes.gold.name:GetText(), "Altra Stonefield", "the one chosen")
	U.Choose("alt2")
	eq(T.panes.gold.name:GetText(), "Altra Dusk", "and the other")
	db.characters.alt.name = "\195\137lise"
	check(ns.Rivals.Mine("\195\169lise") and ns.Rivals.Mine("\195\137LISE"), "an accent in either case")
	check(not ns.Rivals.Mine("elise"), "and not without it")
	db.characters.alt, db.characters.alt2 = nil, nil
end

-- A character with nothing yet.
do
	c.purse, c.invoices, c.moneyLog = nil, {}, {}
	db.characters.alt = nil
	E.Start()
	ns.Touch() ns.Moved()
	for _, v in ipairs(U.VIEWS) do
		U.View(v)
		U.Refresh()
	end
	U.View("sources")
	check(has(line(rows(T.panes.gold.list)[1]), "The count starts now"), "says that the count starts now")
end

eq(#(mock.recorded or {}), 0, "no error recorded" .. (mock.recorded and mock.recorded[1] and ": " .. tostring(mock.recorded[1]) or ""))
io.write(string.format("earnings: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
