-- A made-up player who does what the addon says first (Home.lua H.Hero),
-- day after day: opens the auction house, buys, crafts, posts, buys from a
-- merchant, farms. A step done to the end must not come back as it was; no
-- step may ask for more gold than there is; a day must come to its end.
-- With the app (a new file every one to three days) and without it. Every
-- item, price and recipe is made up; a seed draws the same life on every
-- machine (rand.lua). Lua 5.1:
--
--   cd addon/tests && lua5.1 test_life.lua [seed]

package.path = "./?.lua;" .. package.path
local Rand = dofile("rand.lua")

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end
local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- { name, usual price, sales a day, a merchant's price for one, class }.
local ITEMS = {
	[91001] = { "Bait Bloom", 60, 9000, 4, 7 }, [91002] = { "Bait Root", 240, 5000, 10, 7 }, [91003] = { "Bait Thistle", 900, 3000, 25, 7 }, [91004] = { "Bait Lotus", 9000, 400, 250, 7 },
	[91010] = { "Bait Cloth", 150, 9000, 12, 7 }, [91011] = { "Bait Silk", 500, 4000, 60, 7 }, [91020] = { "Bait Vial", 60, 100, 1, 7 },
	[92001] = { "Weak Bait Potion", 500, 900, 30, 0 }, [92002] = { "Bait Potion", 1900, 700, 90, 0 }, [92003] = { "Strong Bait Potion", 7000, 300, 300, 0 }, [92004] = { "Bait Flask", 60000, 40, 2500, 0 },
	[92010] = { "Bait Bandage", 700, 1500, 50, 0 }, [92011] = { "Bait Bag", 3500, 250, 800, 1 }, [92020] = { "Bait Bar", 26000, 200, 600, 7 },
	[93001] = { "Bait Thread", 600, 1100, 40, 7 }, [93002] = { "Bait Dye", 2200, 60, 125, 7 },
}
local MERCHANT = { { i = 91020, p = 4, n = 1 }, { i = 93001, p = 200, n = 1 }, { i = 93002, p = 2500, n = 5 } }
-- { name, profession, what it makes, its reagents }.
local RECIPES = {
	[82001] = { "Weak Bait Potion", "Alchemy", 92001, { { 91001, 2 }, { 91020, 1 } } }, [82002] = { "Bait Potion", "Alchemy", 92002, { { 91002, 3 }, { 91020, 1 } } },
	[82003] = { "Strong Bait Potion", "Alchemy", 92003, { { 91003, 4 }, { 91001, 2 }, { 91020, 1 } } }, [82004] = { "Bait Flask", "Alchemy", 92004, { { 91004, 5 }, { 91003, 3 } } },
	[82010] = { "Bait Bandage", "Tailoring", 92010, { { 91010, 3 } } }, [82011] = { "Bait Bag", "Tailoring", 92011, { { 91011, 4 }, { 93001, 1 } } },
	-- (One a day: a cooldown.)
	[82020] = { "Transmute: Bait", "Alchemy", 92020, { { 91004, 2 } }, true },
}

local function live(o)
	local r = Rand.new(Rand.seed(o.seed))
	local mock = dofile("wow_mock.lua")
	GetLocale = function() return "enUS" end
	AzerothCapitalDB, AzerothCapitalAppData = nil, nil
	local P, bags, bank = mock.player, {}, {}
	P.level, P.money = o.level, o.gold
	UnitLevel = function() return o.level end
	UnitFactionGroup = function() return "Alliance" end
	for id, x in pairs(ITEMS) do mock.itemInfo[id], mock.cachedItems[id], mock.commodities[id] = { x[1], 1, 20, 0, 200, x[4], x[5], 0, 0 }, true, true end
	C_Item.GetItemNameByID = function(id) return ITEMS[id] and ITEMS[id][1] end
	C_Item.GetItemCount = function(id, all) return (bags[id] or 0) + (all and bank[id] or 0) end
	GetItemCount = C_Item.GetItemCount
	local ORDER = {}
	for id in pairs(ITEMS) do ORDER[#ORDER + 1] = id end
	table.sort(ORDER)
	C_Container.GetContainerNumSlots = function(bag) return bag == 0 and #ORDER or 0 end
	C_Container.GetContainerItemInfo = function(bag, slot)
		local id = bag == 0 and ORDER[slot]
		if id and (bags[id] or 0) > 0 then return { itemID = id, stackCount = bags[id], hyperlink = "|Hitem:" .. id .. "|h[" .. ITEMS[id][1] .. "]|h", isBound = false } end
	end
	C_Spell = C_Spell or {}
	C_Spell.GetSpellName = function(id) return RECIPES[id] and RECIPES[id][1] end
	C_TradeSkillUI.GetBaseProfessionInfo = function() return nil end
	-- (The world catalogue, for a spot to farm.)
	C_AddOns.GetAddOnInfo = function(name)
		if name ~= "AzerothCapital_World" then return nil, nil, nil, false, "MISSING" end
		return name, "World", "", true, "DEMAND_LOADED"
	end
	C_AddOns.LoadAddOn = function(name)
		if name ~= "AzerothCapital_World" then return false, "MISSING" end
		dofile("world_fixture.lua")
		return true
	end
	local ns = mock.loadAddon("../AzerothCapital")
	mock.fire("ADDON_LOADED", "AzerothCapital")
	mock.fire("PLAYER_LOGIN")
	ns.db.settings.autoScan = false
	local me, guid, Q = ns.Char(), UnitGUID("player"), ns.Queue
	me.professions, me.recipes = {}, {}
	for k, name in ipairs(o.professions) do me.professions[k] = { name = name, rank = 300, max = 300 } end
	GetProfessions = function() return me.professions[1] and 1 or nil, me.professions[2] and 2 or nil end
	GetProfessionInfo = function(k) local p = me.professions[k] if p then return p.name, nil, p.rank, p.max end end
	for spell, x in pairs(RECIPES) do
		for _, p in ipairs(me.professions) do
			if p.name == x[2] then
				me.recipes[spell] = { prof = x[2] }
				ns.db.schematics[spell] = { name = x[1], prof = x[2], out = x[3], min = 1, max = 1, n = 1, r = x[4] }
				if x[5] then ns.Planner.COOLDOWN[spell] = 86400 end
			end
		end
	end
	ns.db.merchants = { [990001] = { name = "Demo Merchant", at = mock.now, b = ns.ClientBuild and ns.ClientBuild(), c = guid, faction = "Alliance", items = MERCHANT } }
	ns.db.produced = {}
	-- The merchant's window, while the player buys there.
	local window = false
	GetMerchantNumItems = function() return window and #MERCHANT or 0 end
	GetMerchantItemID = function(k) return window and MERCHANT[k] and MERCHANT[k].i end
	C_MerchantFrame = { GetItemInfo = function(k) local x = window and MERCHANT[k] return x and { name = ITEMS[x.i][1], price = x.p, stackCount = x.n, numAvailable = -1, hasExtendedCost = false } end }

	-- ------------------------------------------------------- the world
	local price, posts, number, farmed, made = {}, {}, 9000, 0, {}
	local function newPrices()
		for _, id in ipairs(ORDER) do
			local usual = ITEMS[id][2]
			price[id] = math.max(1, math.floor(usual * (r:chance(0.15) and 0.55 or 0.85 + 0.3 * r:float()) + 0.5))
		end
	end
	local function moved() ns.HeldMoved() ns.Moved() end
	local scanned = false
	local function read()
		local items = {}
		scanned = true
		for _, id in ipairs(ORDER) do
			local n = math.max(5, math.floor(ITEMS[id][3] * 0.7))
			items[id] = { price[id], n, math.max(1, math.floor(n / 5)), price[id], { price[id], n } }
		end
		ns.db.scan = { at = mock.now, market = ns.Scan.Market(), listings = 6000, n = 6000, items = items }
		pcall(ns.History.Record, ns.db.scan)
		ns.Touch()
	end
	local function give(id, n) bags[id] = (bags[id] or 0) + n end
	local problem
	local function wrong(what) problem = problem or what end
	local function pay(gold, what)
		if gold > P.money then wrong("asked for " .. gold .. "c of " .. P.money .. "c: " .. what) return false end
		P.money = P.money - gold
		return true
	end
	-- At the auction house, at today's price, never over the most to pay.
	local function buy(id, n, max)
		if n <= 0 or max and price[id] > max then return false end
		if not pay(price[id] * n, "buy " .. n .. " " .. ITEMS[id][1]) then return false end
		give(id, n)
		Q.Record(id, n, price[id] * n)
		-- (The mail is opened at once: nothing on its way.)
		mock.now = mock.now + 1
		me.mail, me.seen = {}, me.seen or {}
		me.seen.mail = mock.now
		return true
	end
	-- From the merchant, whole purchases, by the game's own call.
	local function fromMerchant(id, n)
		for _, x in ipairs(MERCHANT) do
			if x.i == id then
				local times = math.ceil(n / x.n)
				if not pay(times * x.p, "a merchant's " .. ITEMS[id][1]) then return false end
				give(id, times * x.n)
				Q.Record(id, times * x.n, times * x.p, true)
				local log = Q.Log().log
				log[#log].rs = ns.Resale.Asks(id) or nil
				return true
			end
		end
		return false
	end
	local function make(spell, n)
		local x, done = RECIPES[spell], 0
		for _ = 1, n do
			local ok = not (x[5] and me.cooldowns and (me.cooldowns[spell] or 0) > mock.now)
			for _, g in ipairs(x[4]) do ok = ok and (bags[g[1]] or 0) >= g[2] end
			if not ok then break end
			for _, g in ipairs(x[4]) do give(g[1], -g[2]) end
			give(x[3], 1)
			done = done + 1
			if x[5] then me.cooldowns = { [spell] = mock.now + 86400 } end
		end
		made[x[3]] = (made[x[3]] or 0) + done
		if made[x[3]] > ITEMS[x[3]][3] then wrong(made[x[3]] .. " made in a day, more than all who sell it sell") end
		if done > 0 then table.insert(ns.db.produced, { at = mock.now, c = guid, s = spell, n = done }) end
		return done > 0
	end
	local function record()
		me.posts = {}
		for k, p in ipairs(posts) do me.posts[k] = string.format("%d:%d:%d:%d:%d:24:0::::f", p.id, p.i, p.n, p.price, p.at) end
	end
	local function post(id, n, each)
		local deposit = ns.Guard.Deposit(id, n, each) or 0
		if n <= 0 or (bags[id] or 0) < n then wrong("post what is not held: " .. n .. " " .. ITEMS[id][1]) return false end
		if not pay(deposit, "the deposit of " .. n .. " " .. ITEMS[id][1]) then return false end
		give(id, -n)
		number = number + 1
		posts[#posts + 1] = { id = number, i = id, n = n, price = each, at = mock.now, deposit = deposit }
		record()
		return true
	end
	local function postAll()
		local did = false
		for _, e in ipairs((ns.NativeAuction.PostsPaid())) do did = post(e.i, e.need, math.floor(e.normal)) or did end
		-- («When you have 8s»: true, and not of one the gold pays already.)
		for _, e in ipairs(not did and ns.NativeAuction.Posts() or {}) do
			if P.money >= (ns.Guard.Deposit(e.i, 1, e.normal) or 0) then return false end
			did = nil
		end
		return did
	end
	-- The app's file: its best crafts with their materials, what is under its
	-- usual price, what the bags hold to sell, a merchant's goods; one of
	-- them first.
	local asked -- what its lists ask to buy at the auction house, by item
	local function sync()
		asked = {}
		local lines = {}
		local l = { crafts = {}, shopping = {}, deals = {}, posts = {}, resales = {}, carry = {}, plan = { gold = P.money, reserve = 0.25, who = guid } }
		local shop, spells = {}, {}
		for spell in pairs(me.recipes) do spells[#spells + 1] = spell end
		table.sort(spells)
		for _, spell in ipairs(spells) do
			local x = RECIPES[spell]
			local cost, reagents = 0, {}
			for k, g in ipairs(x[4]) do
				local vendor = g[1] == 91020
				cost, reagents[k] = cost + g[2] * (vendor and 4 or price[g[1]]), { i = g[1], n = g[2], v = vendor or nil }
			end
			local gain = math.floor(price[x[3]] * 0.95) - cost
			local n = x[5] and 1 or math.min(20, math.floor(ITEMS[x[3]][3] * 0.02) + 1, math.floor(P.money * 0.7 / math.max(1, cost)))
			if gain > 0 and n > 0 and r:chance(0.7) and not (x[5] and me.cooldowns and (me.cooldowns[spell] or 0) > mock.now) then
				l.crafts[#l.crafts + 1] = { spell = spell, n = n, profit = gain * n, name = x[1], r = reagents }
				for _, g in ipairs(x[4]) do
					local e = shop[g[1]]
					if not e then
						e = { i = g[1], n = 0, max = math.ceil(price[g[1]] * 1.2), vendor = g[1] == 91020 or nil, name = ITEMS[g[1]][1], u = {} }
						shop[g[1]], l.shopping[#l.shopping + 1] = e, e
					end
					e.n, e.u[#e.u + 1] = e.n + g[2] * n, { s = spell, n = g[2] * n }
				end
				lines[#lines + 1] = { k = x[5] and "cooldown" or "craft", s = spell, i = x[3], n = n, g = cost * n, v = gain * n, t = "Craft " .. n .. "× " .. x[1] }
			end
		end
		for _, id in ipairs(ORDER) do
			local x = ITEMS[id]
			if price[id] < x[2] * 0.7 and id < 93000 and id ~= 91020 then
				local n = math.min(40, math.floor(x[3] * 0.02) + 1)
				l.deals[#l.deals + 1] = { i = id, n = n, max = math.floor(x[2] * 0.7), sell = x[2], p = math.floor(x[2] * 0.2 * n), u = n, sold = x[3], name = x[1] }
				lines[#lines + 1] = { k = "flip", i = id, s = 0, n = n, g = price[id] * n, v = math.floor(x[2] * 0.2 * n), t = "Buy " .. n .. "× " .. x[1] .. " and post them again" }
			end
			local held = (bags[id] or 0) + (bank[id] or 0)
			if held > 0 and id >= 92000 then
				l.posts[#l.posts + 1] = { i = id, n = held, min = math.floor(math.min(price[id], x[2] * 0.6)), normal = price[id], max = x[2] * 2, name = x[1] }
				lines[#lines + 1] = { k = "sell", i = id, s = 0, n = held, g = 0, v = 100 * held, t = "Sell " .. held .. "× " .. x[1] }
			end
		end
		if r:chance(0.5) then
			l.resales[1] = { i = 93001, n = 30, buy = 200, net = 500, sell = 550, sold = 1100, lot = 200, per = 1, m = "Demo Merchant", name = "Bait Thread" }
			lines[#lines + 1] = { k = "resale", i = 93001, s = 0, n = 30, g = 6000, v = 9000, t = "Buy 30× Bait Thread from the merchant and sell them at auction" }
		end
		for _, list in ipairs({ l.shopping, l.deals }) do
			for _, e in ipairs(list) do asked[e.i] = (asked[e.i] or 0) + e.n end
		end
		l.today = { lines = #lines, mean = 1000, first = lines[1] and r:pick(lines) or nil }
		local prices, usual = {}, {}
		for _, id in ipairs(ORDER) do usual[id], prices[id] = ITEMS[id][2], { price[id], price[id], ITEMS[id][3] } end
		AzerothCapitalAppData = { version = 3, generated = mock.now, basis = mock.now, priced = mock.now, market = ns.Scan.Market(), sales = { from = "observed" }, prices = prices, usual = usual, notices = {}, events = {},
			chars = { [guid] = l } }
		mock.now = mock.now + 1
		ns.Touch()
	end
	local nextSync = 0
	local function morning(day)
		farmed, scanned, made = 0, false, {}
		mock.now = mock.now + (day > 1 and 20 * 3600 or 0)
		for _, p in ipairs(posts) do
			if p.price <= ITEMS[p.i][2] * 1.3 and r:chance(0.7) then P.money = P.money + math.floor(p.price * p.n * 0.95) + p.deposit else give(p.i, p.n) end
		end
		posts = {}
		record()
		newPrices()
		-- (What some of it was put away for: the bank.)
		if r:chance(0.3) then
			local id = r:pick(ORDER)
			bank[id], bags[id] = (bank[id] or 0) + (bags[id] or 0), nil
		end
		if o.app and day >= nextSync then
			sync()
			nextSync = day + r:int(1, 3)
		end
		moved()
	end

	-- ------------------------------------------------ what the step asks
	-- true when it was done, nil for one this player cannot do. Second value:
	-- what it was about, beyond its title.
	local function act(h)
		local t = h.next and h.next.task or {}
		if h.source == "prices" or t.key == "prices" then
			read()
			return true, tostring(mock.now)
		end
		local kind, row = nil, h.o
		if h.source == "guide" then kind = t.key == "plan" and t.kind or t.key elseif row then kind = row.kind end
		if h.source == "guide" and t.key == "plan" and t.place == "bank" then kind = "bank" end
		if kind == "buy" or kind == "flip" or kind == "deal" or kind == "carry" or kind == "craft" and t.place == "auction" and h.source == "guide" or kind == "cooldown" and t.place == "auction" then
			local did, what = false, {}
			for _, e in ipairs((Q.BuyList())) do
				if not row or e.i == row.item then
					what[#what + 1] = e.i .. ":" .. e.need
					local ok = buy(e.i, e.need, e.max)
					if ok and asked then
						asked[e.i] = (asked[e.i] or 0) - e.need
						if asked[e.i] < 0 then wrong("more " .. ITEMS[e.i][1] .. " bought than the plan asks for") end
					end
					did = ok or did
				end
			end
			-- (All dearer than the app knew: the house read says it, and the
			-- step goes away.)
			if not did and not scanned and P.money > 0 then
				read()
				return true, "read"
			end
			if not did then wrong("nothing of its list could be bought: " .. table.concat(what, " ")) end
			-- (Bought under the most to pay, some gold is left for more of it.)
			return did, table.concat(what, " ") .. " " .. P.money
		elseif kind == "merchant" or (kind == "craft" or kind == "cooldown") and t.place == "merchant" and h.source == "guide" then
			local did = false
			window = true
			moved()
			for _, e in ipairs(ns.Errands.VendorList()) do did = fromMerchant(e.i, e.need) or did end
			window = false
			return did
		elseif kind == "resale" then
			local item, n = row and row.item or t.item, row and row.n or t.n
			for _, x in ipairs(not n and ns.Resale.List() or {}) do if x.i == item then n = x.n end end
			return fromMerchant(item, n)
		elseif kind == "bank" then
			local did = false
			for _, e in ipairs(ns.Errands.InBank()) do
				bank[e.i], did = bank[e.i] - e.n, true
				give(e.i, e.n)
			end
			return did
		elseif kind == "sell" then
			if t.key == "plan" and h.source == "guide" then
				for _, e in ipairs(ns.NativeAuction.Posts()) do if e.i == t.item then return post(e.i, math.min(t.n, e.need), math.floor(e.normal)) end end
				wrong("the list to sell has none of it")
				return false
			end
			return postAll()
		elseif kind == "craft" or kind == "cooldown" then
			local spell, n = row and row.spell or t.spell, row and row.n or t.n or 1
			for _, g in ipairs(row and RECIPES[spell][4] or {}) do
				local lack = g[2] * n - (bags[g[1]] or 0)
				local stored = math.min(lack, bank[g[1]] or 0)
				if stored > 0 then
					bank[g[1]] = bank[g[1]] - stored
					give(g[1], stored)
					lack = lack - stored
				end
				-- (Dearer today than the app knew: read, and asked again.)
				if lack > 0 and g[1] ~= 91020 and P.money < price[g[1]] * lack and not scanned then
					read()
					return true, "read"
				end
				if lack > 0 and not (g[1] == 91020 and fromMerchant(g[1], lack) or g[1] ~= 91020 and buy(g[1], lack)) then return false end
			end
			-- (More of what sells well comes in more batches: the plan's do not.)
			return make(spell, n), row and tostring(made[RECIPES[spell][3]])
		elseif kind == "farm" then
			P.money = P.money + r:int(20, 60) * o.level
			give(91010, r:int(1, 6))
			mock.now, farmed = mock.now + 1800, farmed + 1
			return farmed < 3 or nil, tostring(mock.now) -- three spots make a day
		end
		return nil
	end

	-- ------------------------------------------------------------ the days
	local total, kinds = 0, {}
	for day = 1, o.days do
		morning(day)
		local last, steps
		for step = 1, 150 do
			steps = step
			mock.now = mock.now + 60
			moved()
			local h = ns.Home.Hero()
			local title = plain(h.title)
			for _, w in ipairs({ "nan", "inf", "nil" }) do
				if (" " .. title .. " " .. plain(h.figures) .. " "):lower():find("%f[%a]" .. w .. "%f[%A]") then wrong("its words: " .. title .. " " .. plain(h.figures)) end
			end
			local did, what = act(h)
			local t = h.next and h.next.task or {}
			local kind = h.source .. ":" .. tostring(h.kind) .. (t.key == "plan" and h.source == "guide" and ":" .. tostring(t.kind) or "")
			kinds[kind] = (kinds[kind] or 0) + 1
			if os.getenv("LIFE") then io.write(string.format("%d.%d %dc %s | %s | %s | %s\n", day, step, P.money, kind, title, tostring(did), tostring(what))) end
			total = total + 1
			local key = title .. "|" .. tostring(what)
			if did and key == last then wrong("done, and said again") end
			if did == false then wrong("could not be done") end
			if problem then return string.format("day %d, step %d: %s: «%s» (%s)", day, step, problem, title, kind), total, kinds end
			last = did and key or nil
			if not did then break end
		end
		if steps >= 150 then return string.format("day %d has no end", day), total, kinds end
	end
	for _, e in ipairs(ns.db.errors or {}) do return "an error: " .. tostring(type(e) == "table" and (e.m or e.text or e[1]) or e), total, kinds end
	return nil, total, kinds
end

local LIVES = {
	{ seed = 1, level = 60, gold = 5000000, professions = { "Alchemy", "Tailoring" }, days = 3 },
	{ seed = 2, level = 60, gold = 30000, professions = { "Alchemy" }, days = 8 },
	{ seed = 3, level = 20, gold = 800, professions = { "Tailoring" }, days = 8 },
	{ seed = 4, level = 60, gold = 5000000, professions = { "Alchemy", "Tailoring" }, days = 8, app = true },
	{ seed = 5, level = 60, gold = 60000, professions = { "Alchemy" }, days = 8, app = true },
	{ seed = 6, level = 40, gold = 6000, professions = { "Tailoring" }, days = 8, app = true },
}
local all = {}
for _, o in ipairs(LIVES) do
	if not arg or not arg[1] or tonumber(arg[1]) == o.seed then
		local why, steps, kinds = live(o)
		check(why == nil, string.format("life %d (level %d, %dc, %s%s): %s", o.seed, o.level, o.gold, table.concat(o.professions, " and "), o.app and ", with the app" or "", tostring(why)))
		check(steps >= o.days, "life " .. o.seed .. ": something to do each day: " .. steps)
		for k, n in pairs(kinds) do all[k] = (all[k] or 0) + n end
	end
end
if os.getenv("LIFE") then for k, n in pairs(all) do io.write(k, " ", n, "\n") end end

io.write(string.format("a made-up life: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
