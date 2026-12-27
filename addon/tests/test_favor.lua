-- Tests of the crates, the writs and what Favor buys (Favor.lua, its page
-- FavorUI.lua and the data of FavorData.lua): the cheapest filling and the
-- gold a point costs, the writs by cost against pay, those done, what is
-- made instead of bought, what is missing for a recipe, the auction
-- house's list, the map, the purse measured and the tooltip. Every price
-- synthetic. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_favor.lua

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

local held, done, inLog, way = {}, {}, {}, {}
C_Item.GetItemCount = function(id) return held[id] or 0 end
GetItemCount = C_Item.GetItemCount
C_QuestLog = {
	IsQuestFlaggedCompleted = function(q) return done[q] == true end,
	IsOnQuest = function(q) return inLog[q] == true end,
	GetNextWaypoint = function(q) local w = way[q] if w then return w[1], w[2], w[3] end end,
}
local favor, standing = 37, { reaction = 5, at = 4200 }
C_CurrencyInfo = { GetCurrencyInfo = function(id) if id == 3402 then return { name = "Merchant's Favor", quantity = favor } end end }
C_Reputation = { GetFactionDataByID = function(id)
	if id == 2586 then return { name = "The Traders", reaction = standing.reaction, currentStanding = standing.at, currentReactionThreshold = 3000, nextReactionThreshold = 9000 } end
end }
mock.player.level = 60
for r, w in ipairs({ "Hated", "Hostile", "Unfriendly", "Neutral", "Friendly", "Honored", "Revered", "Exalted" }) do _G["FACTION_STANDING_LABEL" .. r] = w end
ITEM_REQ_REPUTATION, ITEM_SPELL_KNOWN, RETRIEVING_ITEM_INFO = "Requires %s - %s", "Already known", "Retrieving item information"

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")
local F, D = ns.Favor, ns.FavorData
UnitFactionGroup = function() return "Alliance" end

-- ------------------------------------------------------------- the data
check(#D.writs == 150 and #D.crates == 30 and #D.goods > 250, "the writs, the crates, the goods")
do
	local bad = 0
	for _, w in ipairs(D.writs) do if not (D.tiers[w[5]] and w[1] > 0 and w[2] > 0 and w[3] > 0 and w[4] > 0) then bad = bad + 1 end end
	for _, c in ipairs(D.crates) do if not (D.sealed[c[3]] and #c[4] >= 2 and #c[4] % 2 == 0) then bad = bad + 1 end end
	for _, g in ipairs(D.goods) do if not (g[2] > 0 and (D.sellers[g[3]] or D.sellers[g[4]])) then bad = bad + 1 end end
	eq(bad, 0, "every row whole")
	for id, s in pairs(D.sealed) do check(ns.CrateFavor.IS_CRATE[id], "a sealed crate the hand-in knows: " .. id .. " " .. s[1]) end
end

-- ------------------------------------------------- prices, only those here
local prices = {}
local function price(id, p, sold) prices[id] = { p, p, sold } end
AzerothCapitalAppData = { version = 3, generated = mock.now, basis = mock.now, priced = mock.now, market = "eu/normal/alliance", lang = "en", prices = prices, usual = {}, sell = {}, shopping = {}, crafts = {}, plan = {}, deals = {}, resales = {}, routes = {}, carry = {}, posts = {}, notices = {}, events = {}, recipes = {}, terminal = {} }
ns.Pack = { Price = function() return nil end, WAIT = 0 }
local function moved() ns.Touch() ns.Moved() end

-- ------------------------------------------------------------- the crates
local A, B = D.crates[1], D.crates[2]
moved()
eq(#F.Crates(), 30, "every crate shows, prices or not")
check(F.Crates()[1].per == nil and F.ForFavor(10) == nil, "no price: no gold a point, nothing promised")
price(A[1], 100)
for k = 1, #A[4], 2 do price(A[4][k], 1000 * k) end
moved()
do
	local x = F.Crate(A[1])
	check(x and x.best and x.cost == 100 + x.best.cost, "the crate and its cheapest filling")
	for _, b in ipairs(x.bundles) do check(b.cost >= x.best.cost, "no filling costs less") end
	eq(x.per, x.cost / x.favor, "the gold a point of Favor")
	eq(x.said, "reported", "the Favor players report, said as such")
	eq(F.Crates()[1].id, A[1], "the one with a price comes first")
	check(not x.ready and #F.Missing("crate", A[1]) == 2, "crate and filling to buy")
	-- What is held is not bought.
	held[A[1]], held[x.best.i] = 1, x.best.n
	moved()
	x = F.Crate(A[1])
	check(x.ready and x.spend == 0 and #F.Missing("crate", A[1]) == 0, "held: ready, nothing to buy")
	held = {}
	-- Its own hand-in corrects what players report.
	ns.db.crateFavor = { { at = mock.now, q = D.sealed[A[3]][1], c = A[3], n = 7, m = 0, v = "x" } }
	moved()
	x = F.Crate(A[1])
	check(x.favor == 7 and x.said == "paid", "this account's own hand-in: " .. tostring(x.favor))
	ns.db.crateFavor = nil
	mock.player.level = A[2] - 1
	moved()
	check(A[2] <= 1 or F.Crate(A[1]).low, "under its level: said")
	mock.player.level = 60
	moved()
end

-- The gold for so many points: the cheapest points first, and for the rest
-- the crate that covers it for the least.
do
	local real = F.Crates
	local function crate(id, per, points) return { id = id, per = per, favor = points, cost = per * points, held = 0, low = false } end
	F.Crates = function() return { crate(1, 10, 20), crate(2, 11, 5), crate(3, 12, 20) } end
	local w = F.ForFavor(5)
	check(w.cost == 55 and w.crates == 1 and w.all, "five points: the small crate, not the big one: " .. w.cost)
	w = F.ForFavor(25)
	check(w.cost == 255 and w.crates == 2 and w.all, "twenty-five: both: " .. w.cost)
	w = F.ForFavor(100)
	check(not w.all and w.favor == 45, "more than there is on sale: said")
	F.Crates = real
end

-- -------------------------------------------------------------- the writs
local W1, W2, W3
for _, w in ipairs(D.writs) do
	if w[5] == 175 and not W1 then W1 = w elseif w[5] == 175 and not W2 and w[3] ~= W1[3] then W2 = w elseif w[5] == 300 and not W3 then W3 = w end
end
price(W1[2], 500) price(W1[3], 2000)
price(W2[2], 500) price(W2[3], 200)
price(W3[2], 500) price(W3[3], 100)
moved()
do
	local x = F.Writ(W1[1])
	eq(x.cost, 500 + 2000 * W1[4], "the writ and the item")
	check(x.most == 10000 and x.rep == 175 and x.how == "buy" and not x.done, "what it gives and pays")
	eq(F.Writs()[1].quest, W3[1], "first the one that costs the least against what it pays")
	local s = F.WritSum()
	check(s.left == 150 and s.n >= 2, "how many are left, how many cost less than half of the most")
	done[W3[1]] = true
	moved()
	check(F.Writ(W3[1]).done and F.Writs()[150].quest == W3[1], "done: last")
	eq(F.WritSum().left, 149, "one fewer")
	mock.player.level = 34
	done = {}
	moved()
	check(F.Writ(W3[1]).low, "an Artisan writ under level 35")
	mock.player.level = 60
	-- A writ in the quest log is not bought again.
	inLog[W1[1]] = true
	moved()
	eq(F.Writ(W1[1]).writ.cost, 0, "accepted: the writ is there")
	inLog = {}
	moved()
	local r = F.ForRep(300)
	check(r and r.all and r.rep >= 300, "the reputation, from the cheapest a point")
	check(F.RepMissing(6) == 4800 and F.RepMissing(5) == 0, "what is missing to a standing: " .. tostring(F.RepMissing(6)))
end

-- Made for less than it is sold for: made.
do
	local spell = 990001
	ns.db.schematics = ns.db.schematics or {}
	ns.db.schematics[spell] = { prof = "Alchemy", out = W1[3], min = 1, max = 1, r = { { 2447, 2 } }, name = "Test" }
	ns.Char().recipes = ns.Char().recipes or {}
	ns.Char().recipes[spell] = true
	price(2447, 50)
	moved()
	local x = F.Writ(W1[1])
	check(x.how == "make" and x.make and x.make <= 200 * W1[4], "known and cheaper to make: " .. tostring(x.how) .. " " .. tostring(x.make))
	local lines = F.Missing("writ", W1[1])
	check(#lines == 1 and lines[1][1] == W1[2], "made: only the writ is to buy")
	price(2447, 5000)
	moved()
	eq(F.Writ(W1[1]).how, "buy", "dearer to make: bought")
	ns.Char().recipes[spell], ns.db.schematics[spell] = nil, nil
	moved()
end

-- ------------------------------------------------- the auction house's list
do
	check(ns.Char().favorBuy == nil and #F.ToBuy() == 0, "nothing asked, nothing saved")
	check(F.Want("writ", W2[1]) == true and F.Wanted("writ", W2[1]), "on the list")
	moved()
	local by = {}
	for _, l in ipairs(F.ToBuy()) do by[l.i] = l end
	check(by[W2[2]] and by[W2[2]].units == 1 and by[W2[3]] and by[W2[3]].units == W2[4], "the writ and its item")
	check(by[W2[3]].max >= 200 and by[W2[3]].max < 400, "at most a little over today's price: " .. tostring(by[W2[3]].max))
	local on
	for _, e in ipairs(ns.Queue.BuyList()) do if e.i == W2[3] and e.kind == "favor" then on = e end end
	check(on and has(on.why, "writ") and ns.NativeAuction.Purpose(on) == "favor" and has(ns.NativeAuction.PurposeTag(on), "crates and writs"), "on the list over the auction house's search")
	held[W2[2]] = 1
	moved()
	eq(#F.ToBuy(), 1, "the one bought leaves the list")
	held = {}
	done[W2[1]] = true
	moved()
	check(#F.ToBuy() == 0 and not F.Wanted("writ", W2[1]), "handed in: off the list")
	done = {}
	moved()
	F.Want("crate", A[1])
	check(F.Want("crate", A[1]) == false and not F.Wanted("crate", A[1]), "again: off")
	F.Want("crate", A[1])
	mock.now = mock.now + 8 * 86400
	moved()
	eq(#F.ToBuy(), 0, "a week later: forgotten")
	mock.now = mock.now - 8 * 86400
	moved()
	check(F.Want("crate", B[1]) == false and not F.Wanted("crate", B[1]), "nothing of it has a price: not put there")
	ns.Char().favorBuy = nil
end

-- ------------------------------------------------------------- the rewards
do
	local good = D.goods[1]
	C_TooltipInfo = C_TooltipInfo or {}
	local text = "Retrieving item information"
	local real = C_TooltipInfo.GetItemByID
	C_TooltipInfo.GetItemByID = function(id)
		if text then return { lines = { { leftText = text } } } end
		return { lines = { { leftText = "Recipe" }, { leftText = "Requires The Traders - Honored" }, { leftText = "Requires Alchemy (215)" }, id == good[1] and { leftText = "Already known" } or nil } }
	end
	F.Forget()
	eq(F.Tip(good[1]), nil, "not loaded yet: nothing said, nothing kept")
	text = nil
	local tip = F.Tip(good[1])
	check(tip and tip.need == 6 and tip.known and tip.skill == 215, "the standing it asks, and that it is known: " .. tostring(tip and tip.need))
	mock.itemInfo[good[1]] = { "Recipe: One", 2, 1, 35, 1, 300, 9, 6, 1 }
	local other = D.goods[2]
	mock.itemInfo[other[1]] = { "Recipe: Two", 2, 1, 35, 1, 300, 9, 6, 1 }
	F.Forget()
	moved()
	local goods = F.Goods("alchemy")
	check(#goods == 2 and goods[2].item == good[1], "the profession's own, the known last: " .. #goods)
	check(goods[1].met == false and goods[1].need == 6, "Friendly: Honored is missing")
	standing = { reaction = 6, at = 9500 }
	check(F.Goods("alchemy")[1].met, "Honored: met")
	standing = { reaction = 5, at = 4200 }
	local list = F.Professions()
	local n = 0
	for _, e in ipairs(list) do n = n + e.n end
	eq(n, #D.goods, "every good in one profession or among the others")
	-- A recipe the character knows by name counts as known in the list of
	-- professions too, though the item's own words are silent.
	do
		local name, read, c = "Recipe: Elixir of Proof", C_Item.GetItemInfo, ns.Char()
		local of
		for _, g in ipairs(D.goods) do if g[1] == good[1] then of = g end end
		local function count() moved() F.Forget() for _, e in ipairs(F.Professions()) do if e.slug == "alchemy" then return e.known end end end
		C_TooltipInfo.GetItemByID = function() return { lines = { { leftText = "Recipe" }, { leftText = "x" } } } end
		local before = count()
		local recipes, record = c.recipes, ns.CraftQueue.Record
		c.recipes = { [990001] = true }
		ns.CraftQueue.Record = function(id) if id == 990001 then return { name = "Elixir of Proof" } end return record(id) end
		C_Item.GetItemInfo = function(id) if id == of[1] then return name end return read(id) end
		eq(count(), (before or 0) + 1, "known by its name")
		c.recipes, ns.CraftQueue.Record, C_Item.GetItemInfo = recipes, record, read
	end
	-- What sells, first.
	local advice = ns.RecipeItems.Advice
	ns.RecipeItems.Advice = function(id) return id == good[1] and { profit = 1000, sold = 20 } or { profit = 4000, sold = 20 } end
	C_TooltipInfo.GetItemByID = function() return { lines = { { leftText = "Recipe" }, { leftText = "x" } } } end
	F.Forget()
	goods = F.Goods("alchemy")
	check(goods[1].item == other[1] and goods[1].day == 4000 * 20 * ns.RecipeItems.SHARE, "the one that earns the most a point first: " .. tostring(goods[1].day))
	ns.RecipeItems.Advice = advice
	check(ns.Leveling.FavorOf(good[1]) and ns.Leveling.FavorOf(good[1]).favor == good[2], "a good no merchant seen sells: its cost from the list")
	C_TooltipInfo.GetItemByID = real
end

-- ------------------------------------------------------------------ places
do
	local camp = F.Camp()
	check(camp and camp.map == D.camps.Alliance[1] and camp.n == D.camps.Alliance[4], "the camp of the side")
	local quiet, known
	for _, w in ipairs(D.writs) do if w[6] then known = known or w else quiet = quiet or w end end
	check(F.Place(F.Writ(quiet[1])) == nil, "nobody says where: nothing said")
	local p = F.Place(F.Writ(known[1]))
	check(p and p.map == known[6], "where players handed it in")
	inLog[quiet[1]], way[quiet[1]] = true, { 1429, 0.42, 0.65 }
	moved()
	p = F.Place(F.Writ(quiet[1]))
	check(p and p.map == 1429 and p.x == 42 and p.y == 65 and p.live, "accepted: the game's own mark")
	inLog, way = {}, {}
	mock.position = { map = 1429, x = 0.41, y = 0.65, name = "Elwynn Forest" }
	local GUID, NAME = UnitGUID, UnitName
	UnitGUID = function(u) if u == "npc" then return "Creature-0-1-2-3-4567-000" end return GUID(u) end
	UnitName = function(u) if u == "npc" then return "Tomas" end return NAME(u) end
	mock.fire("QUEST_TURNED_IN", quiet[1], 0, 0)
	UnitGUID, UnitName = GUID, NAME
	moved()
	p = F.Place(F.Writ(quiet[1]))
	check(p and p.map == 1429 and math.abs(p.x - 41) < 0.2 and p.n == "Tomas", "handed in once: remembered: " .. tostring(p and p.x))
	-- The world map opens on the place, never in a fight.
	local opened, pinged = nil, 0
	C_Map.OpenWorldMap = function(id) opened = id end
	EventRegistry = EventRegistry or {}
	local trigger = EventRegistry.TriggerEvent
	EventRegistry.TriggerEvent = function(_, name) if name == "MapCanvas.PingWaypointLocation" then pinged = pinged + 1 end end
	-- (Our window goes under it, and comes back when the map closes.)
	local heard, strata
	EventRegistry.RegisterCallback = function(_, name, f) heard = name == "WorldMapOnHide" and f or heard end
	ns.Terminal.Show()
	ns.Terminal.frame.SetFrameStrata = function(_, s) strata = s end
	ns.Places.Show(p)
	eq(opened, 1429, "the map opens on the zone")
	eq(strata, "LOW", "our window under the map")
	check(heard, "and waits for it to close")
	local calm = InCombatLockdown
	InCombatLockdown = function() return true end
	if heard then heard() end
	eq(strata, "LOW", "closed in a fight: nothing touched")
	InCombatLockdown = calm
	mock.fire("PLAYER_REGEN_ENABLED")
	eq(strata, "HIGH", "the fight over: back where it was")
	ns.Places.Show(p)
	if heard then heard() end
	eq(strata, "HIGH", "the map closed: the same")
	ns.Terminal.frame:Hide()
	strata = nil
	ns.Places.Show(p)
	eq(strata, nil, "a closed window is left alone")
	opened = nil
	local fight = InCombatLockdown
	InCombatLockdown = function() return true end
	ns.Places.Show(p)
	eq(opened, nil, "in a fight the mark alone")
	InCombatLockdown = fight
	EventRegistry.TriggerEvent = trigger
end

-- --------------------------------------------------------------- the purse
do
	ns.db.writPurse = nil
	local slots, money = {}, 100000
	C_Container = C_Container or {}
	C_Container.GetContainerNumSlots = function(b) return b == 0 and 4 or 0 end
	C_Container.GetContainerItemInfo = function(b, s) return b == 0 and slots[s] or nil end
	GetMoney = function() return money end
	for _, f in ipairs({ MerchantFrame or false, MailFrame or false, TradeFrame or false, AuctionHouseFrame or false }) do if f and f.Hide then f:Hide() end end
	local id = GetQuestID
	GetQuestID = function() return W1[1] end
	mock.fire("QUEST_COMPLETE")
	slots[1] = { itemID = 700001, stackCount = 1, hasLoot = true }
	mock.fire("QUEST_TURNED_IN", W1[1], 0, 0)
	F.Settle()
	eq(ns.db.writPurse and ns.db.writPurse.item[700001], 10000, "what came with the writ is its purse")
	slots[1], money = nil, 106000
	F.Settle()
	local log = ns.db.writPurse.log
	check(#log == 1 and log[1][2] == 10000 and log[1][4] == 6000, "opened: what it held")
	eq(F.Share(), nil, "one purse says nothing yet")
	for _ = 1, 4 do
		slots[1] = { itemID = 700001, stackCount = 1, hasLoot = true }
		F.Settle()
		slots[1], money = nil, money + 4000
		F.Settle()
	end
	local share, n = F.Share()
	check(n == 5 and math.abs(share - 0.44) < 1e-9, "five of them: the average, of the most: " .. tostring(share))
	-- Gold that cannot be the purse's is not counted.
	slots[1] = { itemID = 700001, stackCount = 1, hasLoot = true }
	F.Settle()
	slots[1], money = nil, money + 20000
	F.Settle()
	eq(#log, 5, "more than it can hold: something else")
	GetQuestID = id
	ns.db.writPurse = nil
end

-- ------------------------------------------------------------- the tooltip
do
	moved()
	local t = F.TooltipLine(W1[2])
	check(t and t.good and has(t.text, "Writ to do") and has(t.text, "+175"), "a writ: what it gives: " .. tostring(t and t.text))
	check(has(F.TooltipLine(W1[3]).text, "A writ asks for it"), "the item a writ asks")
	check(has(F.TooltipLine(A[1]).text, "Filled with"), "a crate: its cheapest filling")
	done[W1[1]] = true
	moved()
	check(F.TooltipLine(W1[2]).done and F.TooltipLine(W1[3]) == nil, "done: said on the writ, nothing on the item")
	done = {}
	moved()
	eq(F.TooltipLine(2447), nil, "anything else: nothing")
end

-- ---------------------------------------------------------------- the page
do
	local T, U = ns.Terminal, ns.FavorUI
	ns.db.guide = { done = mock.now }
	check(ns.CommandTitle("crates writs") ~= nil, "a command of its own")
	for _, lang in ipairs({ "it", "en" }) do
		ns.SetLanguage(lang)
		for _, size in ipairs({ { 640, 420 }, { 819, 522 }, { 1400, 888 } }) do
			T.Show()
			T.Resize(size[1], size[2])
			for _, view in ipairs(U.VIEWS) do
				check(U.Open(view) ~= false and T.tab == "favor" and U.mode == view, "opens on " .. view)
				T.Refresh()
				local p = T.panes.favor
				check(p.view and p.view.name ~= "" and #p.view.rows > 0, view .. ": something is chosen by itself")
				check(p.list.rows[1]:IsShown() and p.parts.rows[1]:IsShown(), view .. ": both lists filled")
			end
		end
	end
	ns.Command("crates writs")
	check(U.mode == "writs", "/ac crates writs")
	ns.Command("commesse")
	check(U.mode == "writs" and T.tab == "favor", "/ac commesse")
	-- A click puts what is missing on the list, another takes it off.
	U.Choose(W1[1])
	local p = T.panes.favor
	check(p.view.id == W1[1] and p.buttons[1]:IsShown() and has(p.buttons[1]:GetText(), "Put on the list"), "the button: " .. tostring(p.buttons[1]:GetText()))
	p.buttons[1]:Click()
	check(F.Wanted("writ", W1[1]) and has(p.buttons[1]:GetText(), "Take off the list"), "on it: " .. tostring(p.buttons[1]:GetText()))
	p.buttons[1]:Click()
	check(not F.Wanted("writ", W1[1]), "off it")
	-- A greater essence that costs less joined from three lesser: the crate
	-- says so by the names of both, and the page stands.
	do
		local crate
		for _, c in ipairs(D.crates) do for k = 1, #c[4], 2 do if c[4][k] == 10939 then crate = c end end end
		check(crate ~= nil, "a crate takes Greater Magic Essence")
		price(crate[1], 100)
		price(10939, 3000, 50)
		price(10938, 500, 500)
		moved()
		local b
		for _, x in ipairs(F.Crate(crate[1]).bundles) do if x.i == 10939 then b = x end end
		check(b and b.convert and b.convert.way == "join", "three lesser cost less than the greater")
		local said = ns.Disenchant.HereText(b.convert, b.i)
		check(has(said, F.Name(10938)) and has(said, F.Name(10939)), "by both names: " .. tostring(said))
		check(ns.Disenchant.HereText(nil, 10939) == nil, "bought as it is: nothing to say")
		ns.Command("crates crates")
		U.Choose(crate[1])
		check(p.view.id == crate[1], "the crate's page is drawn")
		local found = false
		for _, r in ipairs(p.view.rows) do for _, t in ipairs(type(r[4]) == "table" and r[4] or {}) do found = found or has(t, F.Name(10938)) end end
		check(found, "the sentence is in the line's words")
		-- On the auction house's list: the essence that costs less, as many
		-- as it takes, and none for what those held make.
		local four = b.n
		local levels = ns.Sets.ConvertOne
		ns.Sets.ConvertOne = function(i, n) if i == 10939 then return { i = 10938, n = n * 3, cost = n * 1500, max = 520, way = "join", wanted = n, direct = n * 3000, greater = true } end end
		local function line(id) moved() for _, l in ipairs(F.ToBuy()) do if l.i == id then return l end end end
		check(F.Want("crate", crate[1]), "on the list")
		local l = line(10938)
		check(l and l.units == four * 3 and l.max == 520 and not line(10939), "the three lesser for each greater: " .. tostring(l and l.units))
		check(l and has(l.why, F.Name(crate[1])) and has(l.why, F.Name(10939)), "and why: " .. tostring(l and l.why))
		held[10938] = 7
		l = line(10938)
		check(l and l.units == (four - 2) * 3, "seven held make two of them: " .. tostring(l and l.units))
		held[10938] = four * 3
		check(not line(10938) and not line(10939), "all held as lesser: nothing to buy")
		held[10938], held[10939] = nil, four
		check(not line(10938) and not line(10939), "all held: nothing to buy")
		held[10939] = nil
		ns.Sets.ConvertOne = levels
		l = line(10939)
		check(l and l.units == four and not has(l.why, F.Name(10938)), "no lesser on sale: the greater as it is")
		F.Want("crate", crate[1])
		prices[crate[1]], prices[10939], prices[10938] = nil, nil, nil
		moved()
		ns.Command("crates writs")
	end
	-- The wheel moves the list, never past its ends.
	U.at.list = 0
	local wheel = p.list.rows[1].OnMouseWheel
	wheel(p.list.rows[1], 1)
	eq(U.at.list, 0, "not before the first")
	for _ = 1, 200 do wheel(p.list.rows[1], -1) end
	eq(U.at.list, 150 - p.list:Capacity(), "nor past the last")
	T.frame:Hide()
end

print(string.format("favor tests: %d passed, %d failed", passed, failures))
os.exit(failures == 0 and 0 or 1)
