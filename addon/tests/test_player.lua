-- A player who knows only what is on screen (player_world.lua): the one
-- button pressed, the place it says gone to, from the materials to the sale.
-- Whole evenings told one by one (what each must come to), then evenings
-- drawn at random, calm and troubled: none may stop without saying why, go
-- round in circles, sell what is still needed or break one of the game's
-- rules on clicks. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_player.lua
--   lua5.1 test_player.lua <seed> [calm|wild]   one evening, step by step
--   INVARIANT_SEED=7 PLAYS=60 ONLY=random lua5.1 test_player.lua   others, more

package.path = "./?.lua;" .. package.path
local P, R = dofile("player_world.lua"), dofile("rand.lua")
local has = P.has

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end

-- A world with everything on sale at its price, logged in.
local function world(o, app, sale)
	AzerothCapitalDB, AzerothCapitalAppData = nil, nil
	local W = P.new(o)
	for id, p in pairs(P.PRICE) do
		local n = sale and sale[id]
		if n ~= 0 then W:sell(id, p, n or 500) end
	end
	for id, n in pairs(o.bags or {}) do W:give(id, n) end
	for id, n in pairs(o.stored or {}) do W:give(id, n, W.bank) end
	W.app = app and P.app(app) or nil
	W:login()
	return W, P.player(W)
end
local function follow(W, recipe, n)
	return W.ns.Follow.Craft({ spell = recipe, name = P.RECIPES[recipe].name, crafts = n, from = "box", opts = { vendor = { [P.VIAL] = 20 } } })
end
local function told(list)
	local out = {}
	for _, s in ipairs(list) do out[#out + 1] = tostring(s.title) .. " {" .. tostring(s.press) .. "}" end
	return table.concat(out, " / ")
end
-- None of the evenings may leave these behind.
local function clean(W, what)
	check(#W.mock.recorded == 0, what .. ": an error of the addon: " .. tostring(W.mock.recorded[1]))
	check(#W.mock.violations == 0, what .. ": a click the player did not make: " .. tostring(W.mock.violations[1]))
end
local function posted(W, id)
	local n = 0
	for _, l in ipairs(W.trace) do
		local k, name = l:match("^posted (%d+) (.+) at %d+$")
		if name == P.NAMES[id] then n = n + tonumber(k) end
	end
	return n
end

local one = tonumber(arg and arg[1])
if not one and os.getenv("ONLY") ~= "random" then

-- ------------------------------------------------------- a profession up
do
	local W, me = world({ skill = 62, cap = 75, bags = { [P.PEACE] = 3, [P.SILVER] = 10 } }, { path = true })
	W.ns.Follow.Path("alchemy")
	local list, done = me:play(30, function() return W.skill >= 110 end)
	check(done and W.cap == 150 and W.learned[P.LIONS], "Alchemy from 62 to 110, through the trainer: " .. W.skill .. " of " .. W.cap .. " after " .. #list .. " steps: " .. told(list))
	check(#list <= 18, "in as few presses as there are things to do: " .. #list)
	local idle
	for _, s in ipairs(list) do if not s.moved then idle = idle or s.title end end
	check(idle == nil, "and each press does something: " .. tostring(idle))
	clean(W, "the path")
end

-- ------------------------------------------- a recipe, to the last sale
do
	local W, me = world({ skill = 80, cap = 150, learned = { [P.MINOR] = true, [P.LIONS] = true } }, { posts = { { P.LION, 15, 1500 }, } })
	follow(W, P.LIONS, 15)
	local list, done = me:play(20, function() return posted(W, P.LION) >= 15 end)
	check(done and W.made[P.LIONS] == 15, "fifteen elixirs made and posted: " .. tostring(W.made[P.LIONS]) .. " made, " .. posted(W, P.LION) .. " posted: " .. told(list))
	check(posted(W, P.PEACE) + posted(W, P.ROOT) == 0, "none of its materials sold")
	clean(W, "the recipe")
end

-- Its materials held already, and on the app's list of things to sell too;
-- in the bank; the quantity the guide says is the one in the sell window.
for _, where in ipairs({ "bags", "stored" }) do
	local W, me = world({ skill = 80, cap = 150, learned = { [P.MINOR] = true, [P.LIONS] = true }, [where] = { [P.PEACE] = 16, [P.ROOT] = 20 } }, { posts = { { P.PEACE, 16, 100 }, { P.ROOT, 20, 7 }, } })
	follow(W, P.LIONS, 6)
	local list, done = me:play(20, function() return (W.made[P.LIONS] or 0) >= 6 end)
	check(done, "six elixirs from what is held (" .. where .. "): " .. told(list))
	local sold = {}
	for _, l in ipairs(W.trace) do if has(l, "bought") then sold[#sold + 1] = l end end
	check(#sold == 0, "nothing bought again: " .. table.concat(sold, ", "))
	check(posted(W, P.PEACE) <= 10 and posted(W, P.ROOT) <= 8, "what the recipe takes is not sold meanwhile: " .. posted(W, P.PEACE) .. " and " .. posted(W, P.ROOT))
	clean(W, "the materials held")
end
do
	local W = world({ skill = 80, cap = 150, learned = { [P.MINOR] = true, [P.LIONS] = true }, bags = { [P.PEACE] = 16 } }, { plan = {} })
	W:go("auction")
	local A, sell = W.ns.NativeAuction, W.ah.CommoditiesSellFrame
	check(A.PutToSell(P.PEACE, 15) and sell.location, "put in the game's sell window")
	W:advance(1)
	check(sell.qty == 15, "fifteen of sixteen, as the step said: " .. tostring(sell.qty))
end

-- --------------------------------- something of Today, led to its sale
do
	local W, me = world({ skill = 80, cap = 150, learned = { [P.MINOR] = true, [P.LIONS] = true } }, { plan = { { P.LIONS, 12 }, }, posts = { { P.LION, 12, 1500 }, } })
	local F = W.ns.Follow
	local list, done = me:play(20, function() return posted(W, P.LION) >= 12 end)
	check(done and W.made[P.LIONS] == 12, "a craft of Today, with nothing followed before: to its sale: " .. told(list))
	check(F.Get() == nil or F.Left(P.LIONS) == 0, "and then it is over")
	clean(W, "a craft of Today")
end
do
	local W = world({ skill = 80, cap = 150, learned = { [P.MINOR] = true, [P.LIONS] = true } }, { plan = {} })
	local H, F = W.ns.Home, W.ns.Follow
	W:openCraft()
	W:go("auction")
	W:openCraft()
	check(W.ns.Session.at == "craft" and W.ns.Session.Where() == "auction", "the profession open beside the auction house: the player is still there: " .. tostring(W.ns.Session.Where()))
	check(H.Begin({ kind = "craft", spell = P.LIONS, n = 4 }) and F.Left(P.LIONS) == 4 and W.ns.Basket.Shown(), "a craft taken up there: followed, and its list opens at once")
	check(not H.Begin({ kind = "craft", spell = P.LIONS, n = 9 }) and F.Left(P.LIONS) == 4, "not twice")
	check(not H.Begin({ kind = "farm" }) and not H.Begin(nil), "nothing else is taken up")
	clean(W, "beside the auction house")
end

do
	-- It stopped paying: the list read the prices and left it out, and the
	-- guide sends nobody back for its materials.
	local usual = P.PRICE[P.LION]
	P.PRICE[P.LION] = 90
	local W, me = world({ skill = 80, cap = 150, learned = { [P.MINOR] = true, [P.LIONS] = true } }, { plan = { { P.LIONS, 12 }, } })
	P.PRICE[P.LION] = usual
	local list = me:play(12, function() return false end)
	local went, last = 0, list[#list]
	for _, s in ipairs(list) do if s.press == "Portami lì" and has(s.title, "alla casa d'aste") then went = went + 1 end end
	check(went == 1 and not has(last.title, "alla casa d'aste"), "sent there once for a craft that no longer pays: " .. went .. ": " .. told(list))
	check(next(W.ns.Basket.poor) == P.LIONS, "the list remembers which")
	clean(W, "a craft that stopped paying")
end

-- --------------------------------------- the list, at every visit
do
	local W = world({ skill = 145, cap = 150, learned = { [P.MINOR] = true, [P.LIONS] = true, [P.POWER] = true } }, { plan = {} })
	local B, S = W.ns.Basket, W.ns.Session
	follow(W, P.LIONS, 5)
	for visit = 1, 2 do
		W:go("auction")
		check(B.Shown() and #B.st.lines == 2, "visit " .. visit .. ": the list opens by itself")
		W:leave()
	end
	-- Closed, and a second recipe started at the house.
	W:go("auction")
	B.Close()
	W:advance(1)
	check(not B.Shown(), "closed")
	follow(W, P.POWER, 5)
	W:advance(1)
	local b = S.ButtonFor(W.ns.Follow.Task(S.Tasks()))
	check(b.kind == "action" and b.label == "Apri la tua spesa" and b.run() and B.Shown(), "something more to buy from here: one press opens it again: " .. tostring(b.label))
	local names = {}
	for _, l in ipairs(B.st.lines) do names[#names + 1] = l.name end
	table.sort(names)
	check(table.concat(names, ", ") == "Earthroot, Fire Oil, Kingsblood, Peacebloom", "both recipes on it: " .. table.concat(names, ", "))
	clean(W, "the list")
end

-- ------------------------------------------- a material nobody sells
for _, kind in ipairs({ "app", "path", "none" }) do
	local W, me = world({ skill = 80, cap = 150, learned = { [P.LIONS] = true }, scan = kind == "none" }, kind == "app" and { plan = { { P.LIONS, 9 }, } } or kind == "path" and { path = true } or nil, { [P.ROOT] = 0 })
	follow(W, P.LIONS, 9)
	local list = me:play(14, function() return false end)
	local same, last = 0, list[#list]
	for _, s in ipairs(list) do if s.kind ~= "none" and not s.moved then same = same + 1 end end
	check(same == 0, "nobody sells the roots (" .. kind .. "): no button does nothing: " .. told(list))
	check(W.gold >= 50000 - 20 * 9, "and nothing is bought that goes to no craft: " .. W.gold)
	check(has(last.title, "Earthroot"), "what is missing is said: " .. tostring(last.title) .. " · " .. tostring(last.detail))
	clean(W, "nobody sells it")
end

-- ------------------------------------------------------- the bags full
do
	-- At the mailbox, with things a merchant buys: these first, one press.
	local o = { skill = 80, cap = 150, slots = 3, learned = { [P.MINOR] = true, [P.LIONS] = true }, bags = { [P.JUNK] = 100, [P.PEACE] = 5 } }
	local W, me = world(o, { plan = {} })
	follow(W, P.LIONS, 5)
	W:letter("Auction won", { { itemID = P.ROOT, count = 10 }, })
	W:bagsMoved()
	W:go("mail")
	check(W:free() == 0, "no slot free")
	local list, done = me:play(16, function() return (W.made[P.LIONS] or 0) >= 5 end)
	check(done and W:count(P.JUNK) == 0, "room made at the merchant's, then the letters, then the crafts: " .. told(list))
	clean(W, "full at the mailbox")
end
do
	-- Small bags: never more of a stretch at once than they hold.
	local W, me = world({ skill = 62, cap = 75, slots = 6 }, { path = true })
	W.ns.Follow.Path("alchemy")
	local list, done = me:play(60, function() return W.skill >= 110 end)
	local full
	for _, s in ipairs(list) do if has(s.title .. " " .. tostring(s.detail), "Borse piene") then full = s.title end end
	check(done and not full, "twelve slots from 62 to 110, never full: " .. W.skill .. ", " .. tostring(full) .. ": " .. told(list))
	clean(W, "small bags")
end
do
	-- Nothing in them that can go: said, with what waits for it.
	local W = world({ skill = 80, cap = 150, slots = 1, learned = { [P.MINOR] = true, [P.LIONS] = true }, bags = { [P.PEACE] = 20, [P.ROOT] = 20 } })
	follow(W, P.LIONS, 20)
	W:letter("Auction won", { { itemID = P.ROOT, count = 20 }, })
	W:bagsMoved()
	W:go("mail")
	W:advance(2)
	local h = W.ns.Home.Hero()
	check(h.title == "Borse piene: libera un posto" and has(h.detail, "Poi: Ritira"), "no room, and nothing to sell: " .. tostring(h.title) .. " · " .. tostring(h.detail))
	clean(W, "full with materials")
end
do
	local W = world({ slots = 2, bags = { [P.JUNK] = 30, [P.PEACE] = 12 } })
	local E = W.ns.Errands
	check(not E.Frees({ [P.PEACE] = 5 }) and E.Frees({ [P.PEACE] = 12 }) and E.Frees({ [P.JUNK] = 10 }), "a part of a stack frees no slot")
	check(E.SellHere({ [P.JUNK] = 30 }) == 0 and W:count(P.JUNK) == 30 and E.SellButton({}).kind == "none", "away from a merchant nothing is used")
	W:go("merchant")
	check(E.SellHere({ [P.JUNK] = 30 }) == 2 and W:count(P.JUNK) == 0 and W:count(P.PEACE) == 12, "at his: both stacks with one press, nothing else")
	check(E.SellHere({ [P.PEACE] = 5 }) == 1 and W:count(P.PEACE) == 7, "five of twelve: those alone: " .. W:count(P.PEACE))
	local all = {}
	for b = 0, 1 do W.bags[b] = nil end
	W.slots = 16
	for b = 0, 1 do
		W.bags[b] = {}
		W.mock.containers[b] = W.bags[b]
		for s = 1, 8 do W.bags[b][s], all[P.JUNK] = { itemID = P.JUNK, stackCount = 20, locked = b == 1 and s == 8 }, 320 end
	end
	check(E.SellHere(all) == 12 and W:count(P.JUNK) == 80, "no more at once than he gives back: twelve: " .. W:count(P.JUNK))
	check(E.SellHere(all) == 3 and W:count(P.JUNK) == 20, "one the game holds is left: " .. W:count(P.JUNK))
	clean(W, "selling to a merchant")
end

-- --------------------------------------------------- little gold
do
	-- At the merchant's: what is set aside is not spent vial by vial.
	local W, me = world({ gold = 400, skill = 80, cap = 150, learned = { [P.MINOR] = true, [P.LIONS] = true }, bags = { [P.PEACE] = 20, [P.ROOT] = 40 } }, { path = true })
	W.ns.Follow.Path("alchemy")
	W:go("merchant")
	local low = W.gold
	for _ = 1, 8 do
		me:step()
		low = math.min(low, W.gold)
	end
	check(low >= 100 - 20, "the reserve (a quarter of the purse) stays: " .. low)
	check(#W.ns.Errands.VendorList() == 0 or W.ns.Errands.Buys() or W.place ~= "merchant" or W.ns.Home.Hero().button.label ~= "Compra", "no «Compra» that buys nothing")
	clean(W, "little gold")
end
do
	-- At the trainer's: the rank the path waits for, or why not.
	for _, gold in ipairs({ 5000, 100 }) do
		local W = world({ gold = gold, skill = 75, cap = 75 }, { path = true })
		local T = W.ns.Trainer
		W.ns.Follow.Path("alchemy")
		W:go("trainer")
		local list = T.Lessons()
		if gold == 5000 then
			check(list[1] and list[1].name == "Journeyman Alchemist" and list[2] and list[2].name == "Elixir of Lion's Strength", "the rank first, then the recipe it opens: " .. tostring(list[1] and list[1].name) .. ", " .. tostring(list[2] and list[2].name))
			T.frame.button:Click()
			W:advance(1)
			check(W.cap == 150 and W.learned[P.LIONS] and W.gold == 4250, "one press for both: " .. W.cap .. ", " .. W.gold)
		else
			check(#list == 0 and not (T.frame and T.frame:IsShown()), "gold for neither: no button that does nothing")
		end
		clean(W, "the trainer")
	end
end

-- With no profession followed: a rank is a step only for who can pay it.
for _, gold in ipairs({ 300, 9000 }) do
	local W = world({ skill = 75, cap = 75, gold = gold }, { path = true })
	W:go("trainer")
	W:advance(5)
	W:leave()
	W:advance(5)
	local named
	for _, x in ipairs(W.ns.Session.Tasks()) do if x.key == "rank" then named = x.title end end
	check((named ~= nil) == (gold == 9000), "a rank of 5 silver with " .. gold .. " copper: " .. tostring(named))
end

-- ------------------------------- a recipe and a profession, at the bank
do
	local W, me = world({ skill = 80, cap = 150, learned = { [P.MINOR] = true, [P.LIONS] = true }, stored = { [P.PEACE] = 20, [P.ROOT] = 40, [P.SILVER] = 10 } }, { path = true, plan = { { P.MINOR, 5 }, } })
	W.ns.Follow.Path("alchemy")
	follow(W, P.LIONS, 10)
	W:go("bank")
	local s = me:step()
	check(s.press ~= nil and W:count(P.PEACE) >= 10 and W:count(P.ROOT) >= 20, "both wait for what the bank holds: one press takes it: " .. tostring(s.title) .. " {" .. tostring(s.press) .. "}")
	clean(W, "at the bank")
end

-- ------------------------------------------ more made than was asked
do
	local W = world({ skill = 80, cap = 150, learned = { [P.MINOR] = true, [P.LIONS] = true }, bags = { [P.PEACE] = 20, [P.ROOT] = 40, [P.VIAL] = 20 } })
	local F = W.ns.Follow
	follow(W, P.LIONS, 5)
	W:openCraft()
	W:cast(P.LIONS, 8)
	W:advance(20)
	check(W.made[P.LIONS] == 8 and F.Left(P.LIONS) == 0, "eight made of the five asked: none left: " .. tostring(F.Left(P.LIONS)))
	check(not has(F.BarText(), "8 di 5"), "the bar counts to what was asked: " .. tostring(F.BarText()))
	W:reload()
	check(W.ns.Follow.Left(P.LIONS) == 0 and not has(W.ns.Follow.BarText(), "8 di 5"), "and after a /reload: " .. tostring(W.ns.Follow.BarText()))
	clean(W, "more than asked")
end

end

-- ------------------------------------------------- evenings at random
-- Recipes known, gold, bags, what is held and where, the market, the app's
-- data, places met and what is followed: all drawn. `wild`: now and then
-- something happens that is no step of the guide (the window closed, a
-- /reload, a craft of one's own, goods gone, auctions ended…).
local ALL = { P.MINOR, P.LIONS, P.FIREOIL, P.POWER }
local function evening(seed, wild, verbose)
	local r = R.new(seed * 7919 + 13)
	AzerothCapitalDB, AzerothCapitalAppData = nil, nil
	local learned, known, followed = {}, {}, {}
	for _, id in ipairs(ALL) do if r:chance(0.6) or id == P.MINOR then learned[id] = true end end
	for _, k in ipairs({ "auction", "mail", "bank", "merchant", "trainer" }) do known[k] = r:chance(0.8) end
	local cap = r:pick({ 75, 150, 150, 225 })
	local W = P.new({ verbose = verbose, learned = learned, known = known, cap = cap, skill = math.max(1, cap - r:int(0, 40)), gold = r:pick({ 0, 300, 3000, 20000, 50000, 500000 }),
		slots = r:pick({ 3, 8, 16, 16, 30 }), manual = r:chance(0.3), scan = r:chance(0.5) })
	local goods = {}
	for id in pairs(P.PRICE) do goods[#goods + 1] = id end
	table.sort(goods)
	for _, id in ipairs(goods) do
		local p, n = P.PRICE[id], r:pick({ 0, 5, 40, 500, 500, 500 })
		if n > 0 then
			W:sell(id, math.max(1, math.floor(p * r:pick({ 0.8, 1, 1, 1, 1.5, 4 }))), n)
			if r:chance(0.4) then W:sell(id, p * 3, 50) end
		end
		if r:chance(0.35) then W:give(id, r:int(1, 25)) end
		if r:chance(0.2) then W:give(id, r:int(1, 40), W.bank) end
		if r:chance(0.15) then W:letter("Auction expired: " .. P.NAMES[id], { { itemID = id, count = r:int(1, 20) }, }) end
	end
	if r:chance(0.3) then W:give(P.JUNK, 30) end
	local kind = r:pick({ "none", "plan", "path", "both", "both" })
	local function app()
		if kind == "none" then return nil end
		local plan = {}
		for _, id in ipairs(kind ~= "path" and ALL or {}) do if learned[id] and r:chance(0.5) then plan[#plan + 1] = { id, r:int(1, 30) } end end
		return P.app({ path = kind ~= "plan", plan = plan, age = r:pick({ 600, 600, 90000 }) })
	end
	W.app = app()
	W:login()
	-- (Without the app: most have read the auction house once.)
	if kind == "none" and r:chance(0.8) then
		W.o.scan, AzerothCapitalDB.settings.autoScan = true, true
		W:go("auction")
		W:advance(15)
		W:leave()
	end
	if r:chance(0.5) then
		W:openCraft()
		W:leave()
	end
	if r:chance(0.5) then W.ns.Follow.Path("alchemy") end
	for _, id in ipairs(ALL) do
		if learned[id] and r:chance(0.35) then
			local n = r:int(1, 20)
			follow(W, id, n)
			followed[#followed + 1] = id .. "x" .. n
		end
	end
	W:advance(3)
	local me, still, seen, last = P.player(W), 0, {}, nil
	local name = (wild and "wild" or "calm") .. " evening " .. seed
	-- (What is left of a material, wherever it is, against what the recipes
	-- followed still take.)
	local function short(item)
		local need, have = 0, W:count(item, true)
		for _, id in ipairs(ALL) do
			for _, x in ipairs(P.RECIPES[id].r) do if x[1] == item then need = need + (W.ns.Follow.Left(id) or 0) * x[2] end end
		end
		for _, m in ipairs(W.mail) do for _, e in ipairs(m.items) do if e.itemID == item then have = have + e.count end end end
		return have < need
	end
	local function trouble()
		local what, id = r:int(1, 11), r:pick(ALL)
		if what == 1 then W:leave()
		elseif what == 2 then W:reload()
		elseif what == 3 then W:feed(app())
		elseif what == 4 then
			W:openCraft()
			W:cast(id, r:int(1, 8))
			W:advance(15)
		elseif what == 5 then W:take(P.RECIPES[id].out, r:int(1, 10))
		elseif what == 6 then W:auctionsEnd(r:chance(0.5))
		elseif what == 7 then
			W.learned[id], W.ns.Char().recipes[id] = nil, nil
			W:fire("SKILL_LINES_CHANGED")
		elseif what == 8 then W:go(r:pick({ "auction", "mail", "merchant", "bank", "trainer" }))
		elseif what == 9 then W:take(P.RECIPES[id].r[1][1], r:int(1, 20))
		elseif what == 10 then W.market[P.RECIPES[id].r[1][1]] = {}
		else W:money(-math.floor(W.gold * r:float())) end
		if verbose then io.write("  ~~ ", what, " ", id, "\n") end
		W:bagsMoved()
		W:advance(3)
	end
	for i = 1, 40 do
		if wild and r:chance(0.2) then
			trouble()
			still, seen = 0, {}
		end
		local s = me:step()
		local at = string.format("%s, step %d: %s {%s}", name, i, tostring(s.title), tostring(s.press or s.label))
		if #W.mock.recorded > 0 then return check(false, at .. ": " .. tostring(W.mock.recorded[1])) end
		if #W.mock.violations > 0 then return check(false, at .. ": " .. W.mock.violations[1]) end
		if s.follow and not s.onScreen then return check(false, at .. ": followed and not on screen") end
		if s.posted and s.follow then
			for _, l in ipairs(W.trace) do
				local good = l:match("^posted %d+ (.+) at %d+$")
				for id, n in pairs(P.NAMES) do if n == good and short(id) then return check(false, at .. ": sells " .. good .. ", which a recipe followed still takes") end end
			end
		end
		W.trace = {}
		-- (Walking there and back is no step made.)
		local goods = s.sign:gsub("|%a+|%a+$", "")
		if s.moved and goods == last and s.press == nil then
			still = still + 1
			if still >= 5 then
				check(not s.follow or s.waits ~= nil or s.title == "Borse piene: libera un posto" or s.detail ~= nil, at .. ": stops here without saying why · " .. tostring(s.detail))
				break
			end
		elseif s.moved then
			still = 0
			local key = s.sign .. tostring(s.title)
			seen[key] = (seen[key] or 0) + 1
			if seen[key] == 4 then return check(false, at .. ": round in circles") end
		else
			still = still + 1
			if still == 2 and W.place and not s.waits then
				-- (Perhaps it wants the player elsewhere, and later.)
				W:leave()
				W:advance(300)
			elseif still >= 5 then
				-- Nothing more comes of it: over (Today opens for a goal
				-- to choose), or waiting for something it names, or for
				-- room in the bags.
				-- (This world's trainer stops at Expert; the one of the next
				-- rank is named, with his zone.)
				local said = not s.follow and (s.kind == "none" or s.label == "Mostra Oggi") or s.waits or s.title == "Borse piene: libera un posto"
					or s.title == "Impara Artigiano dall'istruttore" and has(s.detail, "Feralas")
				check(said, at .. ": stops here without saying why · " .. tostring(s.detail))
				break
			end
		end
		last = goods
	end
	for _ = 1, 3 do if W.ns.Follow.Get() then W.ns.Follow.Stop() end end
	check(W.ns.Follow.Get() == nil, name .. ": what was started can always be stopped (" .. table.concat(followed, " ") .. ")")
end

local function told_by(seed, wild, verbose)
	local ok, err = xpcall(function() evening(seed, wild, verbose) end, debug.traceback)
	check(ok, (wild and "wild" or "calm") .. " evening " .. seed .. " stops with an error: " .. tostring(err):sub(1, 900))
end
if one then
	told_by(one, arg[2] == "wild", true)
else
	local first, plays = R.seed(31), tonumber(os.getenv("PLAYS")) or 8
	for k = 0, plays - 1 do
		told_by(first + k, false)
		told_by(first + 1000 + k, true)
	end
end

io.write(string.format("player tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
