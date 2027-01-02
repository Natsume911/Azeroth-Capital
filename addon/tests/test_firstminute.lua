-- What the addon tells a player to do now, against the simulated client:
--
--   cd addon/tests && lua5.1 test_firstminute.lua
--
-- The crafts of Today (what the gold pays, cooldowns, half a day's sales),
-- one sentence on every surface, what comes first, the first useful step
-- when there is nothing to sell, and what waits at the mailbox.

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

AzerothCapitalDB, AzerothCapitalAppData = nil, nil
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
mock.fire("PLAYER_ENTERING_WORLD", true, false)
AzerothCapitalAppData = nil
ns.SetLanguage("en")
local H, S, T = ns.Home, ns.Session, ns.Terminal
local db = AzerothCapitalDB
db.settings.autoScan = false
local me = db.characters[UnitGUID("player")]

-- What the character holds, by item.
local bags = {}
local countBefore = C_Item.GetItemCount
C_Item.GetItemCount = function(id) return bags[id] or 0 end

-- No profession window open.
local professionBefore = C_TradeSkillUI.GetBaseProfessionInfo
C_TradeSkillUI.GetBaseProfessionInfo = function() return nil end

-- What sells here in a day, by item (History.lua's H.Sales).
local sells = {}
local salesBefore, soldBefore = ns.History.Sales, ns.History.Sold
ns.History.Sales = function(item) return sells[item] end
ns.History.Sold = function(item) return sells[item] and sells[item].day end

-- ------------------------------------------- how likely a sale is, one rule
do
	local T, R = ns.Terminal, ns.Resale
	local deals, carry, list = T.Deals, T.Carry, R.List
	local FAST, SLOW, GOODS = 991901, 991902, 991903
	sells[FAST], sells[SLOW], sells[GOODS] = { day = 10, chance = 0.7, basis = "about" }, { day = 1, chance = 0.5, basis = "seen" }, { day = 6, chance = 0.4, basis = "about" }
	T.Deals = function()
		return { { i = FAST, name = "Demo Fast", n = 1, max = 100000, sell = 300000, sold = 10 }, { i = SLOW, name = "Demo Slow", n = 1, max = 100000, sell = 300000, sold = 3 } }, 0.05, true
	end
	T.Carry = function() return {}, true end
	R.List = function() return { { i = GOODS, name = "Demo Goods", n = 1, profit = 90000, sold = 6, buy = 100 } } end
	ns.Touch()
	local by = {}
	for _, o in ipairs(H.Opportunities(50)) do by[o.key] = o end
	local fast, slow, goods = by["deal:" .. FAST], by["deal:" .. SLOW], by["resale:" .. GOODS]
	check(fast and fast.sale > 0.5 and fast.sale < 0.8 and H.SureText(fast) == "likely", "a bargain: the chance it sells in two days: " .. tostring(fast and fast.sale))
	-- Three a day by the bargain's own figure, one by the scans.
	check(slow and slow.sale > H.SaleChance(1, 1, { seen = 0 }) and slow.sale < fast.sale, "from the bargain's own figure: " .. tostring(slow and slow.sale))
	check(goods and goods.sale > slow.sale and goods.sale < fast.sale, "a merchant's goods to resell: the same rule: " .. tostring(goods and goods.sale))
	T.Deals, T.Carry, R.List = deals, carry, list
	sells[FAST], sells[SLOW], sells[GOODS] = nil, nil, nil
	ns.Touch()
end

-- ---------------------------------------------------- the crafts of Today
do
	local COPPER, SILVER = 1, 100
	local GOLD = 100 * SILVER * COPPER
	-- Three reagents and five products (synthetic names, numbers and ids).
	local THREAD, HIDE, CORE = 992001, 992002, 992003
	local prices = {
		[THREAD] = 10 * SILVER, [HIDE] = 1 * GOLD, [CORE] = 80 * GOLD,
		[992011] = 2 * GOLD, [992012] = 5 * GOLD, [992013] = 4 * GOLD, [992014] = 250 * GOLD, [992015] = 9 * GOLD,
	}
	local up = { [992011] = 5, [992012] = 2, [992013] = 1, [992014] = 1, [992015] = 3 }
	local items = {}
	for id, p in pairs(prices) do
		local n = up[id] or 500
		items[id] = { p, n, 3, p, { p, n } }
	end
	db.scan = { at = mock.now - 60, market = ns.Scan.Market(), listings = 50, items = items }
	db.schematics = {
		-- Vest: 5 threads (50s) for 2g; belt: 2 hides (2g) for 5g; gloves: 1
		-- hide (1g) for 4g; crown: 2 cores (160g) for 250g; cloth: 1 thread
		-- (10s) for 9g, on a cooldown.
		[992101] = { name = "Demo Vest", prof = "Tailoring", out = 992011, min = 1, max = 1, r = { { THREAD, 5 } } },
		[992102] = { name = "Demo Belt", prof = "Tailoring", out = 992012, min = 1, max = 1, r = { { HIDE, 2 } } },
		[992103] = { name = "Demo Gloves", prof = "Tailoring", out = 992013, min = 1, max = 1, r = { { HIDE, 1 } } },
		[992104] = { name = "Demo Crown", prof = "Tailoring", out = 992014, min = 1, max = 1, r = { { CORE, 2 } } },
	}
	me.recipes = { [992101] = true, [992102] = true, [992103] = true, [992104] = true, [992105] = true }
	me.cooldowns = nil
	sells = {
		[992011] = { day = 40, chance = 0.9, basis = "seen", hours = 24 },
		[992012] = { day = 12, chance = 0.9, basis = "about", hours = 0 },
		[992013] = { day = 2, chance = 0.7, basis = "about", hours = 0 },
		[992014] = { day = 1, chance = 0.5, basis = "about", hours = 0 },
		[992015] = { day = 8, chance = 0.9, basis = "about", hours = 0 },
	}
	-- (5g to spend, a quarter of the purse kept aside.)
	mock.player.money = 66667
	ns.Touch()
	local rows = {}
	local function look()
		ns.Touch()
		rows = {}
		local list = {}
		for _, o in ipairs((H.Ranking("craft", 20))) do
			if o.kind == "craft" then
				list[#list + 1] = o
				rows[o.spell] = o
			end
		end
		return list
	end
	local list = look()
	local later, over = 0, 0
	for _, o in ipairs(list) do
		if o.later then later = later + 1 elseif o.cost > mock.player.money then over = over + 1 end
	end
	check(over == 0, "no row but the marked one asks more gold than there is: " .. over)
	check(later == 1 and rows[992104] and rows[992104].later and list[#list] == rows[992104], "one dearer craft at most, the last, marked")
	check(rows[992104] and has(rows[992104].what, "Craft 1 Demo Crown, when you have 214g"), "it says the gold it asks: " .. tostring(rows[992104] and rows[992104].what))
	check(rows[992104] and H.Action(rows[992104]) == nil, "and offers no button yet")
	check(H.Best() and not H.Best().later and H.Best().cost <= mock.player.money * 0.75, "the first action is one the gold pays: " .. tostring(H.Best() and H.Best().what))
	-- Half a day's sales, cut to what the gold pays: 12 belts sell a day, 6
	-- would be half of them, 5g pays two.
	check(rows[992102] and rows[992102].n == 2 and rows[992102].cost == 4 * GOLD, "the batch the gold pays: " .. tostring(rows[992102] and rows[992102].n))
	check(rows[992103] and rows[992103].n == 1, "2 sell a day: one now: " .. tostring(rows[992103] and rows[992103].n))
	check(rows[992101] and rows[992101].n == 10, "never more than ten crafts at once: " .. tostring(rows[992101] and rows[992101].n))
	check(rows[992102] and has(rows[992102].why, "materials to buy: 4g") and has(rows[992102].why, "about 12 sell a day"), "the row says the materials and the sales: " .. tostring(rows[992102] and rows[992102].why))
	-- What is held is not to buy again.
	bags = { [HIDE] = 11 }
	look()
	check(rows[992102] and rows[992102].n == 6 and rows[992102].cost == 1 * GOLD, "the materials held are not gold to spend: " .. tostring(rows[992102] and rows[992102].cost))
	bags = { [CORE] = 2 }
	look()
	check(rows[992104] and not rows[992104].later and rows[992104].cost == 0 and has(rows[992104].why, "materials ready"), "everything held: a craft for now")
	bags = {}
	-- The path's next stretch makes the same thing: one row, which says it
	-- levels too; not when the stretch takes more of them.
	do
		local C, step, profs = ns.CraftQueue, ns.CraftQueue.PathStep, me.professions
		me.professions = { { name = "Leatherworking", rank = 95, max = 150 } }
		local n = 4
		C.PathStep = function() return { spell = 992101, known = true, n = n, crafts = n, ready = 0, name = "Demo", row = { kind = "c", from = 95, to = 99, net = 400, crafts = n, step = { id = 992101 } } } end
		local function both()
			look()
			local paths = 0
			for _, o in ipairs((H.Ranking("craft", 20))) do if o.kind == "path" then paths = paths + 1 end end
			return paths, rows[992101] and rows[992101].why or ""
		end
		local paths, why = both()
		check(paths == 0 and has(why, "also levels you 95 to 99"), "the same craft once, and that it levels: " .. paths .. " " .. why)
		n = 40
		paths, why = both()
		check(paths == 1 and not has(why, "levels"), "a stretch that takes more: its own row: " .. paths .. " " .. why)
		C.PathStep, me.professions = step, profs
	end
	-- The units on sale at its price or over it do not come first: it is
	-- posted a copper under them. Those cheaper do.
	look()
	local alone = rows[992102].sale
	items[992012] = { 5 * GOLD, 200, 60, 5 * GOLD, { 5 * GOLD, 200 } }
	look()
	check(rows[992102] and rows[992102].sale == alone, "two hundred on sale at its price: posted under them: " .. tostring(rows[992102] and rows[992102].sale) .. " " .. tostring(alone))
	check(H.Ahead(992012) == 0 and H.Ahead(992012, 5 * GOLD) == 100 and H.Ahead(992012, 6 * GOLD) == 200, "the units a buyer takes first: those cheaper, half of those alike")
	items[992012] = { 5 * GOLD, 2, 2, 5 * GOLD, { 5 * GOLD, 2 } }
	-- Those made already are not made again.
	bags = { [992012] = 6 }
	look()
	check(rows[992102] == nil, "half a day's sales in the bags already: sell those first")
	bags = {}

	-- A recipe on a cooldown: none while it runs, one when it is ready.
	db.schematics[992105] = { name = "Demo Moon Bolt", prof = "Tailoring", out = 992015, min = 1, max = 1, r = { { THREAD, 1 } } }
	me.cooldowns = { [992105] = mock.now + 86400 }
	look()
	check(rows[992105] == nil, "its cooldown runs: no row")
	me.cooldowns = { [992105] = mock.now - 60 }
	look()
	check(rows[992105] and rows[992105].n == 1, "ready: one, whatever sells: " .. tostring(rows[992105] and rows[992105].n))
	me.cooldowns = nil
	look()
	check(rows[992105] and rows[992105].n == 4, "a recipe with no cooldown: half a day's sales")
	db.schematics[17187] = db.schematics[992105]
	db.schematics[992105] = nil
	me.recipes[17187] = true
	look()
	check(rows[17187] and rows[17187].n == 1, "a recipe known to have a cooldown, never seen on it: one")
	db.schematics[17187] = nil

	-- Nothing says how much sells: one.
	sells = {}
	look()
	check(rows[992102] and rows[992102].n == 1 and not has(rows[992102].why, "sell a day"), "sales not known: one, and no figure of sales")
	-- No gold at all: nothing to make now, one to aim for (the cheapest).
	mock.player.money = 0
	list = look()
	check(#list == 1 and list[1].later and H.Best() == nil, "no gold: one craft to aim for, none for now: " .. #list)
	mock.player.money = 5 * GOLD
	db.scan, db.schematics, me.recipes = nil, {}, {}
	ns.Touch()
end

-- What each surface says now: Today's title, the bar's, the minimap's line.
local B, U, A, Wc, G = ns.MinimapButton, ns.Hud, ns.NativeAuction, ns.Welcome, ns.Goal
local function strip(t) return ((tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", "")):gsub("|r", "")) end
local function surfaces()
	ns.Touch()
	mock.now = mock.now + 2
	T.ShowTab("today")
	local tt = mock.newTooltip()
	B.Tooltip(tt)
	local line = strip(tt.lines[2]):gsub("^Next: ", ""):gsub("^To start %(%d+ of %d+%): ", "")
	return strip(T.panes.today.guideTitle:GetText()), strip((U.Lines(H.Hero()))), line, H.Hero()
end
local function same(what)
	local today, bar, minimap, hero = surfaces()
	-- (The bar has little room: the same step in its fewer words, if any.)
	check(today == hero.title and bar == (hero.short or hero.title) and minimap == hero.title, what .. ": one sentence on Today, the bar and the minimap: " .. table.concat({ today, bar, minimap, hero.title }, " | "))
	return hero
end

-- ----------------------------------------- one sentence on every surface
do
	local opps, posts, place, unread, named = H.Opportunities, A.Posts, S.PlaceFor, ns.Native.UnreadProfessions, C_Item.GetItemNameByID
	ns.Native.UnreadProfessions = function() return {} end
	S.PlaceFor = function() return nil end
	db.guide = { done = mock.now }
	local COAT = 992021
	mock.itemInfo = mock.itemInfo or {}
	mock.itemInfo[COAT] = { "Demo Coat", 2, 20, 15, 1, 900, 4, 0, 2, "INVTYPE_CHEST" }
	C_Item.GetItemNameByID = function(id) return id == COAT and "Demo Coat" or nil end
	mock.containers = { [0] = { { itemID = COAT, stackCount = 1 } } }
	bags = { [COAT] = 1 }
	local function scanned(hours)
		db.scan = { at = mock.now - hours * 3600, market = ns.Scan.Market(), listings = 50, items = { [COAT] = { 20000, 3, 2, 20000 } } }
		ns.Touch()
	end
	-- Fresh prices, no goal: the coat to post, with what it brings.
	scanned(1)
	local hero = same("fresh prices, no goal")
	check(hero.title == "Post 1× Demo Coat" and hero.gold and hero.gold > 15000 and has(hero.figures, "About "), "the coat in the bags, with its gold: " .. hero.title .. " " .. strip(hero.figures))
	-- Two things to post: how many, still with the gold.
	local one = A.Posts()[1]
	A.Posts = function() return { one, one } end
	hero = same("two to post")
	check(hero.title == "Post 2 items" and hero.gold == 2 * one.net, "«Post 2 items» says its gold: " .. tostring(hero.gold))
	A.Posts = posts
	-- Old prices: the auction house first; what they said is best is
	-- named after it, dated, and never the one action.
	scanned(20)
	hero = same("old prices, no goal")
	check(has(hero.title, "Open the auction house") and hero.gold == nil and hero.detail == "Then: Post 1× Demo Coat (prices from 20 hours ago)", "old prices: read them again, then what they said: " .. hero.title .. " / " .. tostring(hero.detail))
	local row = H.Opportunities()[1]
	check(row and row.kind == "sell" and row.old == "prices from 20 hours ago" and row.why:find("prices from 20 hours ago", 1, true) == 1 and H.Best() == nil, "its row says how old its prices are: " .. tostring(row and row.why))
	-- What does not rest on them is still offered, undated.
	local farmSpots, loaded = ns.World.FarmSpots, ns.World.Loaded
	ns.World.Loaded = function() return true end
	ns.World.FarmSpots = function()
		return { { key = "c:9901", v = { per_kill = 300 }, place = { map = 1429, x = 400, y = 500 }, map = 1429, x = 400, y = 500, hour = 90000, low = 50000, high = 140000, basis = "typical", travel = 6, zone = "Demo Vale" } }
	end
	hero = same("old prices, a farm spot")
	check(hero.kind == "farm" and hero.source == "opportunity" and not has(hero.detail, "hours ago"), "the farming does not rest on them: " .. hero.title)
	local farm = hero.o
	check(farm.hour == 90000 and has(farm.where, "Demo Vale 40.0, 50.0") and has(farm.why, "about 3s a kill · typical pace, until you try it") and not has(farm.why, "half"),
		"its gold an hour whole, and that its pace is a typical one: " .. tostring(farm.why))
	-- One figure for it wherever it is said: the range, never its half.
	local _, bar = ns.Hud.Lines(hero)
	local _, _, _, column = ns.Terminal.OpportunityText(farm)
	local tip = table.concat(H.Tip(farm), "|")
	check(H.RateWords(hero) == "5g–14g/h" and has(bar, "5g–14g/h") and has(column, "5g–14g/h") and has(tip, "at a typical pace: between 5g and 14g an hour"), "the bar, the row and its hover say the range: " .. tostring(bar) .. " | " .. tostring(column))
	check(not has(tip, "how sure the data is") and not has(tip, H.RateText(farm.rate)) and not has(bar, H.RateText(farm.rate)), "and nobody the half it is ranked with: " .. tip)
	check(farm.minutes == H.FARM_MINUTES + 6, "and the minutes to get there: " .. tostring(farm.minutes))
	ns.World.FarmSpots, ns.World.Loaded = farmSpots, loaded
	-- A goal: its own step, the same on every surface, fresh or old.
	local goalSteps, get = G.Steps, G.Get
	local acts = { { key = "a", kind = "sell", place = "auction", gold = 9000, minutes = 2 }, { key = "b", kind = "farm", rep = "hourly", gold = 5000, minutes = 30 } }
	local text = G.StepText
	G.StepText = function(step) return step.key == "b" and "Farm Demo Wolf for 30 min" or "Post 1× Demo Coat" end
	G.Steps = function() return { acts = acts, steps = { { key = "a", keys = { "a" }, gold = 9000, minutes = 2, place = "auction", text = "x" }, { key = "b", keys = { "b" }, gold = 5000, minutes = 30, text = "y" } } } end
	scanned(1)
	hero = same("fresh prices, a goal")
	check(hero.source == "goal" and hero.title == "Post 1× Demo Coat", "the goal's first step: " .. hero.title)
	scanned(20)
	hero = same("old prices, a goal")
	check(hero.source == "goal" and hero.title == "Farm Demo Wolf for 30 min", "old prices: the goal's first step that does not rest on them: " .. hero.title)
	table.remove(acts, 2)
	G.Steps = function() return { acts = acts, steps = { { key = "a", keys = { "a" }, gold = 9000, minutes = 2, place = "auction", text = "x" } } } end
	hero = same("old prices, a goal with nothing else")
	check(has(hero.title, "Open the auction house"), "none: the auction house, which reads them again: " .. hero.title)
	G.Steps, G.Get, G.StepText = goalSteps, get, text

	-- At the auction house, a cost never comes before a gain. The path's
	-- materials (synthetic): 75 of one and 10 of another.
	scanned(1)
	local L = ns.Leveling
	local left, words = L.ShoppingLeft, S.PathWords
	L.ShoppingLeft = function() return 2 end
	S.PathWords = function() return H.PathTitle("Enchanting", 285, 300, 519800), 519800 end
	for _, at in ipairs({ "auction", "nowhere" }) do
		S.at = at == "auction" and "auction" or nil
		hero = same("materials to level, " .. at)
		check(hero.title == "Post 1× Demo Coat" and hero.gold > 0, at .. ": what earns first, not the materials: " .. hero.title)
	end
	local last = S.Tasks()
	check(last[#last].key == "path" and last[#last].title == "Enchanting 285 to 300: about 52g", "the materials last, with their total and what for: " .. tostring(last[#last].title))
	S.at = nil
	-- With nothing that earns, the cost is said for what it is.
	A.Posts = function() return {} end
	hero = same("only a cost")
	check(hero.title == "Enchanting 285 to 300: about 52g" and hero.gold == nil, "only a cost: its total and purpose: " .. hero.title)
	-- No list row that costs is above one that earns.
	H.Opportunities = opps
	A.Posts = posts
	L.ShoppingLeft, S.PathWords = left, words
	local lost
	for _, o in ipairs(H.Opportunities(20)) do
		if (o.gold or 0) <= 0 then lost = true elseif lost then lost = "above" end
	end
	check(lost ~= "above", "in the list too")

	-- -------------------------------------- nothing on offer, nothing done
	-- «All done» is said only when something was there to do.
	mock.containers, bags = {}, {}
	scanned(1)
	local function useful(what)
		local h = same(what)
		check(not has(h.title, "All done") and h.source ~= "done", what .. ": never «All done»: " .. h.title)
		return h
	end
	ns.Native.UnreadProfessions = unread
	local open = H.OpenStep
	H.OpenStep = function() return { key = "professions", title = "Open Tailoring once", detail = "each recipe then shows what it earns", button = { kind = "open", label = "Open Tailoring", prof = "Tailoring" } } end
	hero = useful("a profession never opened")
	check(hero.title == "Open Tailoring once" and hero.button.kind == "open" and hero.button.prof == "Tailoring", "first: it, with its secure button: " .. hero.title)
	H.OpenStep = function() return nil end
	hero = useful("no goal")
	check(hero.title == "Choose a goal" and hero.button.kind == "guide" and hero.button.label == "Show Today", "then a goal to choose: " .. hero.title)
	T.frame:Hide()
	check(H.Press(hero) and T.frame:IsShown(), "its button opens Today")
	check(not S.DidToday(), "a click that only leads somewhere is not a thing done")
	-- The goal's card put away: a farm spot, with its gold an hour.
	local hidden = T.GoalHidden
	T.GoalHidden = function() return true end
	ns.World.Loaded = function() return true end
	ns.World.FarmSpots = function() return { { key = "c:9901", v = { per_kill = 300 }, place = { map = 1429, x = 400, y = 500 }, map = 1429, x = 400, y = 500, zone = "Demo Vale" } } end
	hero = useful("the goal put away")
	check(has(hero.detail, "Demo Vale 40.0, 50.0") and has(hero.detail, "about 3s a kill") and has(hero.detail, "10 minutes"), "then a farm spot, its worth and how to measure it: " .. hero.title .. " / " .. tostring(hero.detail))
	ns.World.FarmSpots, ns.World.Loaded = farmSpots, loaded
	hero = useful("nothing at all")
	check(hero.title == "Nothing worth your time at today's prices" and hero.button.kind == "none", "nothing: said as it is: " .. hero.title)
	-- Something was done this session: then it is all done.
	local did = S.DidToday
	S.DidToday = function() return true end
	hero = same("a step done")
	check(hero.title == "All done for today" and hero.source == "done", "a step done and none left: all done: " .. hero.title)
	S.DidToday, T.GoalHidden, H.OpenStep = did, hidden, open
	A.Posts, S.PlaceFor, ns.Native.UnreadProfessions, C_Item.GetItemNameByID = posts, place, unread, named
end

-- ------------------------------------------------ a reason to come back
do
	local Au = ns.Auctions
	local waiting, ended, mail = Au.Waiting, Au.EndedAway, HasNewMail
	Au.Waiting, Au.EndedAway, HasNewMail = nil, nil, nil
	local function login()
		mock.printed = {}
		S.mailSeen = nil
		mock.fire("PLAYER_LOGIN")
		local said = {}
		for _, l in ipairs(mock.printed) do if has(l, "mailbox") then said[#said + 1] = strip(l) end end
		return said
	end
	check(S.WaitingText() == nil and #login() == 0, "nothing known to wait: no line")
	Au.EndedAway = function() return { n = 0, upTo = 0 } end
	Au.Waiting = function() return { n = 0, gold = 0 } end
	HasNewMail = function() return false end
	check(S.WaitingText() == nil and #login() == 0, "none out, no mail: no line")
	-- Their time is over: never «sold».
	Au.EndedAway = function() return { n = 3, upTo = 11400 } end
	local said = login()
	check(#said == 1 and has(said[1], "3 of your auctions have ended, up to 1g 14s: collect at the mailbox") and not has(said[1], "sold"), "ended while away: one line, how much at most: " .. table.concat(said, " / "))
	local hero = same("auctions ended")
	check(hero.title == "3 of your auctions have ended, up to 1g 14s: collect at the mailbox", "and the first thing to do everywhere: " .. hero.title)
	Au.EndedAway = function() return { n = 1, upTo = 11400 } end
	check(S.WaitingText() == "1 of your auctions has ended, up to 1g 14s: collect at the mailbox", "one: " .. tostring(S.WaitingText()))
	-- Known sold: said, with the gold; the others beside it.
	Au.Waiting = function() return { n = 2, gold = 500 } end
	check(S.WaitingText() == "2 of your auctions have sold, 5s; 1 has ended, up to 1g 14s: collect at the mailbox", "known sold, and ended: " .. tostring(S.WaitingText()))
	-- Of a stack nobody knows how much of sold: at most, never as if sure.
	Au.Waiting, Au.EndedAway = function() return { n = 1, gold = 500, upTo = 11400 } end, function() return { n = 0, upTo = 0 } end
	check(S.WaitingText() == "1 of your auctions has sold, up to 1g 14s: collect at the mailbox", "a stack sold in part: up to: " .. tostring(S.WaitingText()))
	Au.Waiting = function() return { n = 1, gold = 500, upTo = 500 } end
	check(S.WaitingText() == "1 of your auctions has sold, 5s: collect at the mailbox", "all of it sure: the gold: " .. tostring(S.WaitingText()))
	-- A post whose price the record does not have: no figure, never «0c».
	Au.Waiting, Au.EndedAway = function() return { n = 1, gold = 0 } end, function() return { n = 2, upTo = 0 } end
	check(S.WaitingText() == "1 of your auctions has sold; 2 have ended: collect at the mailbox", "no price known: no figure: " .. tostring(S.WaitingText()))
	-- Only mail, of whoever it is.
	Au.Waiting, Au.EndedAway = function() return { n = 0, gold = 0 } end, function() return { n = 0, upTo = 0 } end
	HasNewMail = function() return true end
	said = login()
	check(#said == 1 and has(said[1], "You have mail to collect at a mailbox"), "mail waiting: one line: " .. table.concat(said, " / "))
	-- Seen at the mailbox: not the first thing any more.
	mock.fire("MAIL_SHOW")
	mock.fire("MAIL_CLOSED")
	local posts = A.Posts
	A.Posts = function() return { { i = 992021, name = "Demo Coat", need = 1, net = 9000, normal = 9500 }, { i = 992022, name = "Demo Hood", need = 1, net = 4000, normal = 4200 } } end
	ns.Touch()
	check(H.Hero().title == "Post 2 items", "after a visit to it, no longer first: " .. H.Hero().title)
	A.Posts = posts
	Au.Waiting, Au.EndedAway, HasNewMail = waiting, ended, mail
	S.mailSeen = nil
	ns.Touch()
end

-- ------------------------------------------------------- words that fit
do
	-- Ages: hours up to two days, then days.
	AzerothCapitalAppData = { version = 3, generated = mock.now - 30 * 3600, market = ns.Scan.Market(), prices = {}, crafts = {}, shopping = {}, posts = {}, deals = {}, notices = {} }
	ns.Touch()
	check(has(S.Card().note, "The app's data is 30 hours old"), "thirty hours: in hours: " .. tostring(S.Card().note))
	AzerothCapitalAppData.generated = mock.now - 10 * 86400
	ns.Touch()
	check(has(S.Card().note, "The app's data is 10 days old"), "ten days: in days: " .. tostring(S.Card().note))
	AzerothCapitalAppData = nil
	ns.Touch()
	-- The news name the terminal's tabs and views as they are written on it.
	local names = {}
	for _, list in ipairs({ T.GROUPS, T.TABS or {} }) do
		for _, g in ipairs(list) do for _, l in ipairs(g.label) do names[l] = true end end
	end
	for _, lang in ipairs({ "it", "en" }) do
		ns.SetLanguage(lang)
		for _, action in ipairs({ "sell", "production" }) do
			local text, n = ns.News.ActionText(action), 0
			for name in tostring(text):match(": (.+)%.$"):gmatch("[^,]+") do
				name, n = name:gsub("^%s+", ""), n + 1
				check(names[name], lang .. ", " .. action .. ": a tab with that name: " .. name)
			end
			check(n == 2, lang .. ", " .. action .. ": the tab and the view in it")
		end
	end
	ns.SetLanguage("en")
end

C_Item.GetItemCount = countBefore
C_TradeSkillUI.GetBaseProfessionInfo = professionBefore
ns.History.Sales, ns.History.Sold = salesBefore, soldBefore
check(#mock.recorded == 0, "no error: " .. tostring(mock.recorded[1]))
check(#mock.violations == 0, "nothing bought, posted or crafted by the addon itself")
io.write(string.format("test_firstminute: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
