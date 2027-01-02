-- What a player started, followed step by step by its one button in a world
-- of several professions (crafts_world.lua); with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_flows.lua
--
--   enchantments     they make no item: their materials are fetched, bought,
--                    split and not sold, like any recipe's;
--   a recipe bought  once, wherever it waits: the mail or the bank;
--   the last slot    left to what is made;
--   the plan's crafts  one that loses gold at the prices just read is asked for
--                    nowhere; of one whose materials are not all to be had
--                    only whole crafts are bought; the path's own recipe is
--                    bought for once, whoever else proposes it;
--   no dead end      a step that needs the game's window closed says so; a
--                    craft the bags have no room for gives way to what makes
--                    room; one that loses gold, to the next thing to do.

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

local DUST, LESSER, GREATER, WOOD, AGILITY, VIAL = 10940, 10938, 10939, 4470, 3396, 3371
local CHEST, BRACER, WAND, POTION = 7420, 7443, 14293, 2330

-- A world with the auction house read, and the profession's window seen once.
local function world(o)
	AzerothCapitalDB, AzerothCapitalCharDB, AzerothCapitalAppData = nil, nil, nil
	local P = dofile("crafts_world.lua")
	o.gold, o.slots, o.scan = o.gold or 200000, o.slots or 30, true
	if o.edit then o.edit(P) end
	local W = P.new(o)
	for id, p in pairs(P.PRICE) do W:sell(id, p, P.SINGLE[id] and 5 or 500) end
	if o.before then o.before(W, P) end
	W:login()
	W:go("auction")
	W:advance(15)
	W:leave()
	W:go("bank")
	W:advance(3)
	W:leave()
	for name in pairs(W.profs) do
		W:openCraft(name)
		W:leave()
	end
	return W, P
end
-- The player presses the one button, `n` times at most, until `stop(s)`.
local function play(W, P, n, stop)
	local me, steps = P.player(W), {}
	for i = 1, n do
		local s = me:step()
		steps[i] = s
		if stop and stop(s, i) then break end
	end
	check(#W.mock.violations == 0, "all in clicks: " .. tostring(W.mock.violations[1]))
	check(#W.mock.recorded == 0, "no error: " .. tostring(W.mock.recorded[1]))
	return steps
end
local function bought(W, name)
	local n = 0
	for _, l in ipairs(W.trace) do
		local k = l:match("^bought (%d+) " .. name) or l:match("^buys (%d+) " .. name) or l:match("^bought one " .. name) and 1
		n = n + (tonumber(k) or 0)
	end
	return n
end
local ENCHANTER = { Enchanting = { 167, 225 } }
-- The player picks a recipe in its window and moves the number beside «Buy
-- the materials» with its two buttons, to `n`: held down while it is far,
-- then one a press. Returns it, and the presses.
local function choose(W, P, spell, n)
	local K, presses = W.ns.NativeCraft, 0
	local function now() return K.buy.state.set.crafts end
	W:openCraft(P.RECIPES[spell].prof)
	C_TradeSkillUI.OpenRecipe(spell)
	W:advance(1)
	while now() ~= n and presses < 60 do
		local way = now() < n and 1 or -1
		local a = way > 0 and K.buy.more or K.buy.less
		rawget(a, "OnMouseDown")(a, "LeftButton")
		for _ = 1, 400 do
			if (n - K.Stride(now(), way)) * way < 0 then break end
			W:advance(0.05)
			if rawget(a, "OnUpdate") then rawget(a, "OnUpdate")(a, 0.05) end
		end
		rawget(a, "OnMouseUp")(a, "LeftButton")
		presses = presses + 1
	end
	return now(), presses
end

-- ------------------------------------------------------------ enchantments
for _, how in ipairs({ "bank", "essence", "mail" }) do
	local spell, n = how == "essence" and BRACER or CHEST, how == "essence" and 9 or 13
	local W, P = world({ profs = ENCHANTER, learned = { [spell] = true }, before = function(W)
		if how == "bank" then W:give(DUST, 13, W.bank)
		elseif how == "essence" then W:give(GREATER, 3)
		else W:letter("Auction expired: Strange Dust", { { itemID = DUST, count = 13 } }) end
	end })
	if how == "mail" then
		W:go("mail")
		W:leave()
	end
	W.ns.Follow.Craft({ spell = spell, name = P.RECIPES[spell].name, crafts = n, from = "box", opts = {} })
	W:advance(3)
	W.trace = {}
	play(W, P, 14, function() return (W.made[spell] or 0) >= n end)
	check(W.made[spell] == n, "an enchantment followed, its materials in the " .. how .. ": " .. tostring(W.made[spell]) .. " of " .. n)
	check(bought(W, "Strange Dust") + bought(W, "Lesser Magic Essence") == 0, "nothing of what is there is bought again (" .. how .. ")")
end

-- The profession window's own button, five of thirteen in the bank: eight bought.
do
	local W, P = world({ profs = ENCHANTER, learned = { [CHEST] = true }, before = function(W) W:give(DUST, 5, W.bank) end })
	check(choose(W, P, CHEST, 13) == 13, "thirteen, with the buttons beside the button")
	W.trace = {}
	W.ns.NativeCraft.buy.button:Click()
	W:leave()
	W:advance(3)
	play(W, P, 16, function() return (W.made[CHEST] or 0) >= 13 end)
	check(W.made[CHEST] == 13 and bought(W, "Strange Dust") == 8, "13 enchantments, 5 dust in the bank: " .. tostring(W.made[CHEST]) .. " made, " .. bought(W, "Strange Dust") .. " bought")
end

-- What they take is not for sale; the greater essences that become theirs are not either.
do
	local W, P = world({ profs = ENCHANTER, learned = { [CHEST] = true }, before = function(W) W:give(DUST, 16) end })
	W.ns.Follow.Craft({ spell = CHEST, name = P.RECIPES[CHEST].name, crafts = 13, from = "box", opts = {} })
	W:advance(3)
	check(W.ns.Follow.Keeps(DUST) == 13, "13 of 16 dust are the enchantment's: " .. tostring(W.ns.Follow.Keeps(DUST)))

	W, P = world({ profs = ENCHANTER, learned = { [WAND] = true }, edit = function(P) P.PRICE[GREATER] = 480 end, before = function(W) W:give(GREATER, 5) end })
	W.ns.Follow.Craft({ spell = WAND, name = P.RECIPES[WAND].name, crafts = 12, from = "box", opts = { vendor = { [WOOD] = P.ASKS[WOOD] } } })
	W:advance(3)
	check(W.ns.Follow.Keeps(GREATER) == 4, "4 of 5 greater essences become the 12 lesser ones: " .. tostring(W.ns.Follow.Keeps(GREATER)))
	W:go("auction")
	W:advance(3)
	local steps = play(W, P, 4)
	local sold = 0
	for _, a in ipairs(W.owned) do if a.itemKey.itemID == GREATER then sold = sold + a.quantity end end
	check(sold <= 1 and W:count(GREATER) + W:count(LESSER) / 3 >= 4, "only the fifth is for sale: " .. sold .. " · " .. tostring(steps[1].title))

	-- At a merchant's an essence is not split by a click: said, with what to do.
	W:go("merchant", 21)
	W:advance(2)
	steps = play(W, P, 6, function(s) return has(s.title, "Dividi") end)
	local last = steps[#steps]
	check(has(last.title, "Dividi") and last.kind == "none" and has(last.detail, "Chiudi questa finestra"), "the essences to split, a window open: " .. tostring(last.title) .. " · " .. tostring(last.detail))
	W:leave()
	W:advance(3)
	last = W.ns.Home.Hero()
	check(has(last.title, "Dividi") and last.button.kind == "open", "closed: one click: " .. tostring(last.title) .. " " .. tostring(last.button.kind))
end

-- ------------------------------------------- the next recipe is an item
for _, where in ipairs({ "auction", "bank" }) do
	local W, P = world({ slots = 16, profs = { Alchemy = { 165, 225 } }, learned = { [POTION] = true, [7837] = true },
		edit = function(P) P.PRICE[AGILITY], P.PRICE[3390] = 1500, 800 end,
		before = function(W) if where == "bank" then W:give(AGILITY, 1, W.bank) end end })
	W.ns.Follow.Path("alchemy")
	W:advance(3)
	W.trace = {}
	local steps = play(W, P, 16, function(s) return has(s.title, "Usa Recipe") end)
	local last = steps[#steps]
	check(bought(W, "Recipe: Elixir of Lesser Agility") == (where == "auction" and 1 or 0), "the recipe bought once, or not at all when the bank has it (" .. where .. "): " .. bought(W, "Recipe: Elixir of Lesser Agility"))
	check(has(last.title, "Usa Recipe") and W:count(AGILITY) == 1, "then in the bags, to be used (" .. where .. "): " .. tostring(last.title))
	check(last.kind == "none" and has(last.detail, "Chiudi questa finestra"), "not by a click while a window is open: said (" .. where .. "): " .. tostring(last.detail))
	W:leave()
	W:advance(2)
	play(W, P, 1)
	check(W.learned[2333], "closed: one press learns it (" .. where .. ")")
	W:advance(3)
	check(W.ns.db.schematics[2333] ~= nil and not (W.ns.db.unlearned or {})[2333], "and its materials are a learned recipe's, its window not opened since (" .. where .. ")")
end

-- --------------------------------------------- the last free slot
-- (Filled by the merchant's vials, or by the herbs of the letters.)
for _, vials in ipairs({ 0, 40 }) do
	local W, P = world({ gold = 2000000, slots = 15, profs = { Alchemy = { 100, 150 } }, learned = { [POTION] = true },
		edit = function(P) P.NAMES[6948], P.PAYS[6948] = "Bound thing", 0 end, before = function(W)
			W:give(6948, 100)
			W:give(VIAL, vials)
		end })
	W.ns.Follow.Craft({ spell = POTION, name = "Minor Healing Potion", crafts = 200, from = "box", opts = { vendor = { [VIAL] = 20 } } })
	W:advance(3)
	local full
	play(W, P, 40, function(s)
		full = full or W:free() == 0 and W:craftable(POTION) > 0 and s.title or nil
		return (W.made[POTION] or 0) >= 200
	end)
	check(not full, "never every slot full with potions to make (" .. vials .. " vials held): " .. tostring(full))
	check((W.made[POTION] or 0) >= 200, "200 potions, five slots taken (" .. vials .. " vials held): " .. tostring(W.made[POTION]))
end

-- Few slots free: the path buys what they hold, one of them left, and goes
-- on; what it buys for is the same before the letters are collected and after.
-- (Three are what the three materials of one craft take: asked for a fourth.)
for _, free in ipairs({ 3, 4, 5, 7 }) do
	AzerothCapitalDB, AzerothCapitalCharDB, AzerothCapitalAppData = nil, nil, nil
	local P = dofile("player_world.lua")
	P.NAMES[6948], P.PAYS[6948] = "Bound thing", 0
	local W = P.new({ skill = 62, cap = 75, gold = 200000 })
	for id, p in pairs(P.PRICE) do W:sell(id, p, 500) end
	W:give(6948, 20 * (32 - free))
	W.app = P.app({ path = true })
	W:login()
	check(W:free() == free, "slots free: " .. W:free())
	W.ns.Follow.Path("alchemy")
	local asked, before, after
	play(W, P, 60, function(s)
		local st = W.ns.Follow.PathState()
		if W.skill == 62 and st and not before and has(s.press, "Silverleaf") then before = st.fit end
		if W.skill == 62 and st and before and not after and #W.mail == 0 then after = st.fit end
		asked = asked or has(s.title, "libera un posto") and s.title or nil
		return W.skill >= 75
	end)
	check(W.skill >= 75 or free == 3, string.format("%d slots free: from 62 to 75, at %d", free, W.skill))
	check((asked ~= nil) == (free == 3), free .. " slots free, asked to free one: " .. tostring(asked))
	check(before and before == after, string.format("%d slots free: the same crafts before the letters and after: %s %s", free, tostring(before), tostring(after)))
end

-- ------------------------------------- a craft the bags have no room for
do
	local W, P = world({ slots = 4, profs = { Alchemy = { 100, 150 } }, learned = { [POTION] = true }, before = function(W)
		W:give(2447, 20) W:give(765, 20) W:give(VIAL, 20)
		W:give(6373, 20) W:give(6359, 20) W:give(7100, 60)
	end })
	W.ns.Follow.Craft({ spell = POTION, name = "Minor Healing Potion", crafts = 20, from = "box", opts = { vendor = { [VIAL] = 20 } } })
	W:advance(3)
	check(W:free() == 0 and W:craftable(POTION) == 20, "no free slot, materials for twenty")
	local S = W.ns.Session
	local t = S.Next()
	check(type(t) == "table" and has(t.title, "Vendi al mercante") and has(t.detail, "Borse piene"), "what makes room first: " .. tostring(t and t.title))
	W:take(7100, 20)
	W:bagsMoved()
	W:advance(3)
	t = S.Next()
	check(type(t) == "table" and has(t.title, "Crea 20 Minor Healing Potion"), "one slot free: the craft: " .. tostring(t and t.title))
	-- (Its product has a stack open there: no slot needed.)
	W:give(7100, 20)
	W:take(6373, 20)
	W:give(118, 5)
	W:bagsMoved()
	W:advance(3)
	t = S.Next()
	check(W:free() == 0 and has(t.title, "Crea 20 Minor Healing Potion"), "no slot, but a stack of it is open: the craft: " .. tostring(t and t.title))
end

-- ------------------------------- the trainer's lessons leave the recipe's gold
do
	local W = world({ gold = 3000, profs = { Alchemy = { 140, 225 } }, learned = { [POTION] = true } })
	W:go("trainer", 1)
	W:advance(2)
	W:leave()
	W.ns.Follow.Path("alchemy")
	W.ns.Follow.Craft({ spell = POTION, name = "Minor Healing Potion", crafts = 10, from = "box", opts = { vendor = { [VIAL] = 20 } } })
	W:advance(3)
	local fit = W.ns.Follow.State().fit
	W:go("trainer", 1)
	W:advance(2)
	W.ns.Trainer.LearnAll()
	W:advance(3)
	check(fit == 10 and W.ns.Follow.State().fit == 10, "ten potions before the lessons and after: " .. tostring(fit) .. " " .. tostring(W.ns.Follow.State().fit))
end

-- ------------------------------------------------- the crafts of the plan
-- An alchemist with the app's data (player_world.lua P.app).
local function alchemist(o, app, tweak)
	AzerothCapitalDB, AzerothCapitalCharDB, AzerothCapitalAppData = nil, nil, nil
	local P = dofile("player_world.lua")
	o.learned = o.learned or { [P.MINOR] = true, [P.LIONS] = true }
	local W = P.new(o)
	for id, p in pairs(P.PRICE) do W:sell(id, p, 500) end
	local base = P.app(app)
	W.app = tweak and function(w) local d = base(w) tweak(d, P) return d end or base
	W:login()
	return W, P
end
local function names(list)
	local t = {}
	for _, l in ipairs(list or {}) do t[#t + 1] = tostring(l.name or l.i) end
	return table.concat(t, ", ")
end

-- One that paid at home and loses gold at the house: started from Today, or
-- the app's first step of the day. Nothing is bought for it and the player is
-- not sent back to it: the next thing worth doing takes its place.
for _, how in ipairs({ "started from Today", "the day's first step" }) do
	local W, P = alchemist({ skill = 80, cap = 150, scan = true }, { plan = { { 3170, 12 } } }, how ~= "started from Today" and function(d, P)
		for _, c in pairs(d.chars) do c.today = { first = { k = "craft", i = P.LION, s = P.LIONS, n = 12, g = 1500, v = 15000, t = "Craft 12× Elixir of Lion's Strength" } } end
	end or nil)
	local ns = W.ns
	check((ns.CraftQueue.Value(P.LIONS, nil, 12) or {}).profit > 0, "at home it pays (" .. how .. ")")
	if how == "started from Today" then ns.Home.Begin({ kind = "craft", spell = P.LIONS, n = 12 }) end
	W.market[P.LION] = { { unitPrice = 90, quantity = 500 } }
	W:go("auction")
	W:advance(40)
	check(ns.Caution.Loss(ns.CraftQueue.Value(P.LIONS, nil, 12)) ~= nil, "at the house it loses (" .. how .. ")")
	check(ns.Basket.Poor(P.LIONS) and not ns.Basket.st.by[P.ROOT], "left out of the list (" .. how .. ")")
	check(ns.Follow.Left(P.LIONS) == nil, "and no longer followed (" .. how .. ")")
	check(not has(names((ns.NativeAuction.Lines())), "Earthroot"), "the strip over the game's search does not ask for its root (" .. how .. "): " .. names((ns.NativeAuction.Lines())))
	W:go("merchant")
	W:advance(3)
	local vials = 0
	for _, e in ipairs(ns.Errands.VendorList()) do vials = vials + e.need end
	check(vials == 0, "nor the merchant for its vials (" .. how .. "): " .. vials)
	W:leave()
	W:advance(20)
	W.trace = {}
	local steps = play(W, P, 14, function() return (W.made[P.MINOR] or 0) > 0 end)
	check((W.made[P.MINOR] or 0) > 0, "the next thing that pays is done instead (" .. how .. "): " .. tostring(steps[#steps].title))
	check(bought(W, "Earthroot") == 0 and W:count(P.VIAL, true) + (W.made[P.MINOR] or 0) <= 50, "nothing was bought for the elixir (" .. how .. ")")
end

-- The herb gone dear between the reading and the press: nothing of the rest;
-- a few left: as many whole crafts.
for _, left in ipairs({ 0, 5 }) do
	local W, P = alchemist({ skill = 80, cap = 150 }, { plan = { { 3170, 20 } } })
	W:go("auction")
	W:advance(5)
	local first = W.ns.Basket.st.lines[1]
	check(first.i == P.PEACE and first.n == 20, "the herb first: " .. tostring(first.name))
	W.market[P.PEACE] = { { unitPrice = P.PRICE[P.PEACE] * 5, quantity = 500 } }
	if left > 0 then table.insert(W.market[P.PEACE], 1, { unitPrice = P.PRICE[P.PEACE], quantity = left }) end
	W.trace = {}
	for _ = 1, 8 do
		local st = W.ns.Basket.st
		if not st or st.phase == "done" then break end
		W.ns.Basket.frame.button:Click()
		W:advance(4)
	end
	check(bought(W, "Peacebloom") == left and bought(W, "Earthroot") == 2 * left, string.format("%d herbs left at a fair price: %d bought, and %d roots", left, bought(W, "Peacebloom"), bought(W, "Earthroot")))
end
-- The other material gone once the first is bought: the rest of that craft is
-- not bought, and nobody is sent back for it.
do
	local W, P = alchemist({ skill = 80, cap = 150 }, { plan = { { 3170, 20 } } })
	W:go("auction")
	W:advance(5)
	W.trace = {}
	W.ns.Basket.frame.button:Click()
	W:advance(4)
	check(bought(W, "Peacebloom") == 20, "the herbs bought")
	W.market[P.ROOT] = { { unitPrice = P.PRICE[P.ROOT] * 5, quantity = 500 } }
	for _ = 1, 6 do
		local st = W.ns.Basket.st
		if not st or st.phase == "done" then break end
		W.ns.Basket.frame.button:Click()
		W:advance(4)
	end
	check(bought(W, "Earthroot") == 0 and W.ns.Basket.st.phase == "done" and W.ns.Basket.Tried(P.ROOT), "the roots gone: not at that price, and the list ends")
	check(not W.ns.Basket.Tried(P.PEACE), "the herb was there: nothing to say of it")
	local task
	for _, t in ipairs(W.ns.Session.Tasks()) do if t.key == "buy" then task = t end end
	check(not task, "not sent back for them: " .. tostring(task and task.title))
end

-- The path's recipe, in the day's plan too, or chosen by the player at that
-- number: bought for once. (What the player chose comes first: with fewer of
-- it than the path's, the path's others when the list is looked at again.)
local alone
for k, plan in ipairs({ 0, 15, 26, 40, 15, 40 }) do
	local hand = k > 4
	local W, P = alchemist({ skill = 62, cap = 75, learned = { [2330] = true } }, { path = true, plan = not hand and plan > 0 and { { 2330, plan } } or nil })
	W.ns.Follow.Path("alchemy")
	if hand then
		check(choose(W, P, 2330, plan) == plan, "so many of it, by hand: " .. plan)
		W.ns.NativeCraft.buy.button:Click()
		W:leave()
		check(W.ns.Follow.Left(2330) == plan, "and followed for as many: " .. tostring(W.ns.Follow.Left(2330)))
	end
	W:go("auction")
	W:advance(6)
	local herbs = 0
	for _ = 1, hand and 2 or 1 do
		local by = W.ns.Basket.st and W.ns.Basket.st.by[P.PEACE]
		herbs = herbs + (by and by.need or 0)
		for _ = 1, 8 do
			local st = W.ns.Basket.st
			if not st or st.phase == "done" then break end
			W.ns.Basket.frame.button:Click()
			W:advance(4)
		end
		if hand then
			W:leave()
			W:go("auction")
			W:advance(6)
		end
	end
	W:go("mail")
	W:advance(3)
	W:go("merchant")
	W:advance(3)
	local vials = 0
	for _, e in ipairs(W.ns.Errands.VendorList()) do vials = vials + e.need end
	alone = alone or herbs
	local who = hand and "the player" or "the plan"
	check(herbs == math.max(alone, plan), string.format("the path takes %d, %s %d: %d herbs", alone, who, plan, herbs))
	check(vials == herbs, string.format("and as many vials (%s %d): %d for %d", who, plan, vials, herbs))
	if hand then check(W.ns.Follow.Left(2330) == plan, "what was asked stays asked: " .. tostring(W.ns.Follow.Left(2330))) end
end

-- ------------------------------------------ a recipe the player picks: fifty
--
-- Not in the plan, no profession followed, the number of the player's own:
-- everything for fifty bought, made and put on sale by the one button, and
-- not a unit more.
do
	local W, P = world({ gold = 300000, profs = { Alchemy = { 100, 150 } }, learned = { [3170] = true } })
	W:go("mail")
	W:leave()
	W:go("merchant")
	W:leave()
	local n, presses = choose(W, P, 3170, 50)
	check(n == 50 and presses == 1, "fifty, with one press of the + held down: " .. presses)
	W.trace = {}
	W.ns.NativeCraft.buy.button:Click()
	W:leave()
	local sold = 0
	local steps = play(W, P, 30, function()
		sold = 0
		for _, l in ipairs(W.trace) do sold = sold + (tonumber(l:match("^posted (%d+) Elixir of Lion's Strength")) or 0) end
		return sold >= 50
	end)
	check(W.made[3170] == 50 and sold == 50, string.format("fifty made, and on sale: %s and %d in %d steps", tostring(W.made[3170]), sold, #steps))
	local want = {}
	for _, x in ipairs(P.RECIPES[3170].r) do want[x[1]] = x[2] * 50 end
	for id, units in pairs(want) do
		local name = W.ns.Items.Name(id)
		check(bought(W, name) == units, name .. ": " .. bought(W, name) .. " bought for " .. units)
	end
end

-- ------------------------------------------- the materials in a letter
--
-- Sent by another character of the player's (known by the whole name): what
-- the recipe followed waits for is taken from it, and nothing else. Anybody
-- else's letter is the player's to open, and the guide says so instead of
-- sending them where they already are; what is to pay on delivery is not the
-- player's yet.
for _, who in ipairs({ "mine", "a first name", "a friend", "to pay", "nothing followed" }) do
	local W, P = world({ gold = 300000, profs = { Alchemy = { 100, 150 } }, learned = { [3170] = true }, before = function(W)
		W:give(2447, 5)
		W:give(VIAL, 5)
	end })
	local ns = W.ns
	ns.db.characters["Player-1403-000000AA"] = { name = "Altra", surname = "Stonefield", guid = "Player-1403-000000AA", class = "MAGE", level = 40 }
	W.mail[#W.mail + 1] = { sender = who == "a friend" and "Varek Stone" or who == "a first name" and "Altra" or "Altra Stonefield", subject = "herbs", money = who == "to pay" and 0 or 700, cod = who == "to pay" and 500 or 0, daysLeft = 20, player = true,
		items = { { itemID = 765, count = 7 }, { itemID = 2449, count = 10 } } }
	W:go("mail")
	W:leave()
	check(W:count(2449) == 0 and W:count(765) == 0, who .. ": a letter nobody waits for is left alone")
	W.trace = {}
	if who ~= "nothing followed" then ns.Follow.Craft({ spell = 3170, name = P.RECIPES[3170].name, crafts = 5, from = "chosen", opts = {} }) end
	W:go("mail")
	W:advance(5)
	local mine = who == "mine"
	check(W:count(2449) == (mine and 10 or 0), who .. ": its roots: " .. W:count(2449))
	check(W:count(765) == 0 and #W.mail == 1 and #W.mail[1].items == (mine and 1 or 2) and W.mail[1].money == (who == "to pay" and 0 or 700), who .. ": the rest of it, gold too, stays there")
	local h = ns.Home.Hero()
	if mine then
		check(has(h.title, "Crea 5"), "its materials there: " .. tostring(h.title))
	elseif who == "to pay" then
		check(has(h.title, "Compra all'asta 10 Earthroot"), "not theirs until paid: " .. tostring(h.title))
	elseif who ~= "nothing followed" then
		check(h.title == "Apri tu la lettera: dentro c'è quello che serve" and h.button.kind == "none", who .. ": the player opens it: " .. tostring(h.title) .. " " .. tostring(h.button.kind))
		TakeInboxItem(1, 2)
		W:advance(2)
		h = ns.Home.Hero()
		check(has(h.title, "Crea 5"), who .. ": taken by hand, the guide goes on: " .. tostring(h.title))
	end
	check(#W.mock.recorded == 0, "no error: " .. tostring(W.mock.recorded[1]))
end

io.write(string.format("flows: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
