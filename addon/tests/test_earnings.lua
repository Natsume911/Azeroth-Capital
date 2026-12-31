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
RepairAllItems = function() end
TakeTaxiNode = function() end
InRepairMode = function() return fixing end
SendMail = function() end
GetSendMailMoney = function() return sending end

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
	C_AuctionHouse.PostCommodity({}, 2, 5, 9000)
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
	eq(ns.Goal.PastDay(mock.now), "today", "today in words")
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
	check(find(p.parts, "10× #2454") and has(line(find(p.parts, "10× #2454")), "8g"), "what was sold, beside it")
	U.Choose("ob")
	check(has(p.name:GetText(), "Auction purchases") and find(p.parts, "40× "), "what was bought")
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
