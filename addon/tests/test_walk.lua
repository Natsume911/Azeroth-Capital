-- «Portami a 300» walked to the end (Follow.lua, Planner.lua, Leveling.lua):
-- a made-up player who does only what the one step on screen says, in a
-- small world of the game's own recipes at invented prices. Buys what it
-- says to buy, learns, splits, crafts, sells what it says to sell; the
-- skill goes up by the game's rule. It must get as far as its level lets
-- it, never be asked for a craft its bags do not hold, never be sent round
-- the same step, and never be left without a step and without a reason.
-- Lua 5.1:
--
--   cd addon/tests && lua5.1 test_walk.lua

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

-- Items: name, what a merchant pays, its price at auction (nil: none on
-- sale), sales a day, a merchant's price.
local ITEMS = {
	[2589] = { "Linen Cloth", 13, 60, 900 }, [2592] = { "Wool Cloth", 33, 120, 900 }, [2996] = { "Bolt of Linen Cloth", 40, 260, 60 },
	[2997] = { "Bolt of Woolen Cloth", 100, 900, 60 }, [2318] = { "Light Leather", 15, 70, 700 }, [2320] = { "Coarse Thread", 2, nil, 0, 10 },
	[2321] = { "Fine Thread", 25, nil, 0, 100 }, [2604] = { "Red Dye", 12, nil, 0, 50 }, [2605] = { "Green Dye", 25, nil, 0, 100 },
	[4307] = { "Heavy Linen Gloves", 72 }, [4308] = { "Green Linen Bracers", 108 }, [4309] = { "Handstitched Linen Britches", 262 },
	[4310] = { "Heavy Woolen Gloves", 263 }, [4343] = { "Brown Linen Pants", 47 }, [2583] = { "Woolen Boots", 266 }, [5762] = { "Red Linen Bag", 250, 700, 4 },
	[4306] = { "Silk Cloth", 150, 220, 900 }, [4305] = { "Bolt of Silk Cloth", 600, 1100, 60 }, [7046] = { "Azure Silk Pants", 1900 }, [7050] = { "Silk Headband", 1200 },
	[6260] = { "Blue Dye", 12, nil, 0, 50 },
	[5763] = { "Red Woolen Bag", 700, 1500, 3 }, [6275] = { "Pattern: Greater Adept's Robe", 75 }, [6217] = { "Copper Rod", 24, nil, 0, 124 }, [6218] = { "Runed Copper Rod", 24 },
	[4470] = { "Simple Wood", 9, nil, 0, 38 }, [10940] = { "Strange Dust", 0, 90, 900 }, [10938] = { "Lesser Magic Essence", 0, 900, 90 },
	[10939] = { "Greater Magic Essence", 0, 1200, 90 }, [247786] = { "Lesser Vision Dust", 0, 60, 300 }, [279976] = { "Enchanted Lute", 60 },
	[11287] = { "Lesser Magic Wand", 487, 1500, 6 }, [11288] = { "Greater Magic Wand", 1000, 2600, 6 }, [247789] = { "Novice's Practice Wand", 30 },
}
-- Recipes: name, product, reagents, the skill the trainer teaches it at and
-- the cost; none: known from the start.
local RECIPES = {
	tailoring = {
		name = "Tailoring",
		[2963] = { "Bolt of Linen Cloth", 2996, { { 2589, 2 } } },
		[3914] = { "Brown Linen Pants", 4343, { { 2996, 2 }, { 2320, 1 } }, 30, 100 },
		[3840] = { "Heavy Linen Gloves", 4307, { { 2996, 2 }, { 2320, 1 } }, 35, 100 },
		[3841] = { "Green Linen Bracers", 4308, { { 2996, 3 }, { 2320, 2 }, { 2605, 1 } }, 60, 200 },
		[3842] = { "Handstitched Linen Britches", 4309, { { 2996, 4 }, { 2321, 2 } }, 70, 200 },
		[2964] = { "Bolt of Woolen Cloth", 2997, { { 2592, 3 } }, 75, 100 },
		[3843] = { "Heavy Woolen Gloves", 4310, { { 2997, 3 }, { 2321, 1 } }, 85, 250 },
		[2401] = { "Woolen Boots", 2583, { { 2997, 4 }, { 2321, 2 }, { 2318, 2 } }, 95, 250 },
		[6686] = { "Red Linen Bag", 5762, { { 2996, 4 }, { 2321, 1 }, { 2604, 1 } }, 70, 200 },
		[3839] = { "Bolt of Silk Cloth", 4305, { { 4306, 4 } }, 125, 500 },
		[8762] = { "Silk Headband", 7050, { { 4305, 3 }, { 2321, 2 } }, 120, 500 },
		[8758] = { "Azure Silk Pants", 7046, { { 4305, 4 }, { 6260, 2 }, { 2321, 3 } }, 135, 600 },
		[6688] = { "Red Woolen Bag", 5763, { { 2997, 5 }, { 2604, 1 }, { 2321, 1 } }, 115, 500 },
	},
	enchanting = {
		name = "Enchanting",
		[7421] = { "Runed Copper Rod", 6218, { { 6217, 1 }, { 247786, 1 } } },
		[1245321] = { "Novice's Practice Wand", 247789, { { 4470, 1 }, { 247786, 1 } } },
		[1230643] = { "Enchanted Lute", 279976, { { 4470, 1 }, { 10940, 1 } }, 20, 100 },
		[14293] = { "Lesser Magic Wand", 11287, { { 4470, 1 }, { 10938, 1 } }, 10, 90 },
		[14807] = { "Greater Magic Wand", 11288, { { 4470, 1 }, { 10938, 2 } }, 70, 200 },
		[7863] = { "Enchant Boots - Minor Stamina", 0, { { 10940, 4 } }, 125, 400 },
	},
}

-- One walk: { skill, max, kinds (steps of each kind), rounds (the most in
-- a row of each), steps, crafts, gold,
-- trouble (what went wrong), waits, bar, said }.
local function walk(slug, gold, level, seed)
	local mock = dofile("wow_mock.lua")
	local ns = mock.loadAddon("../AzerothCapital")
	mock.fire("ADDON_LOADED", "AzerothCapital")
	mock.fire("PLAYER_LOGIN")
	AzerothCapitalDB.settings.autoScan, AzerothCapitalDB.settings.autoMail, AzerothCapitalDB.settings.autoBank = false, false, false
	local list = RECIPES[slug]
	for id, x in pairs(ITEMS) do
		mock.itemInfo[id] = { x[1], 1, 5, 1, 20, x[2], 7, 0, 0 }
		mock.cachedItems[id] = true
	end
	C_Item.GetItemNameByID = function(id) return ITEMS[id] and ITEMS[id][1] end
	mock.player.level = level
	UnitLevel = function() return level end
	mock.position = { map = 1453, x = 0.61, y = 0.70, name = "Stormwind City" }
	-- The house as a scan read it, the merchants' goods, the trainer's list.
	local scan, goods = {}, {}
	for id, x in pairs(ITEMS) do
		if x[3] then scan[id] = { x[3], 2000, 40, x[3], { x[3], 2000 } } end
		if x[5] then goods[#goods + 1] = { i = id, p = x[5], n = 1 } end
	end
	AzerothCapitalDB.scan = { at = mock.now - 600, market = ns.Scan.Market(), items = scan, n = 2000 }
	AzerothCapitalDB.merchants = { [2] = { name = "Supplier", at = mock.now, faction = "Alliance", items = goods } }
	local lines, known = {}, {}
	AzerothCapitalDB.schematics, AzerothCapitalDB.unlearned, AzerothCapitalDB.effects = {}, {}, {}
	local function record(id)
		local r = list[id]
		return { name = r[1], prof = list.name, out = r[2], min = 1, max = 1, r = r[3] }
	end
	local function learn(id)
		known[id] = { prof = list.name }
		AzerothCapitalDB.unlearned[id] = nil
		if list[id][2] > 0 then AzerothCapitalDB.schematics[id] = record(id) else AzerothCapitalDB.effects[id] = record(id) end
	end
	for id, r in pairs(list) do
		if type(id) == "number" then
			if r[4] then
				lines[r[1]] = { s = r[4], c = r[5], i = r[2] > 0 and r[2] or nil, t = mock.now }
				if r[2] > 0 then AzerothCapitalDB.unlearned[id] = record(id) else AzerothCapitalDB.effects[id] = record(id) end
			else
				learn(id)
			end
		end
	end
	AzerothCapitalDB.trainers = { [slug] = { at = mock.now, lines = lines } }
	local bags, skill, max, open = {}, 1, 75, false
	C_Item.GetItemCount = function(id) return bags[id] or 0 end
	local prof = { name = list.name, rank = skill, max = max }
	ns.Char().professions, ns.Char().recipes = { prof }, known
	GetMoney = function() return gold end
	ns.Session.startMoney = gold
	C_TradeSkillUI.GetBaseProfessionInfo = function() return open and { professionName = list.name, skillLevel = skill, maxSkillLevel = max } or nil end
	C_TradeSkillUI.GetRecipeInfo = function(id) return list[id] and { recipeID = id, name = list[id][1], learned = known[id] ~= nil } or nil end
	local F, H = ns.Follow, ns.Home
	local at = ns.Planner.Thresholds(slug)
	local out = { kinds = {}, rounds = {}, steps = 0, crafts = 0, titles = {} }
	-- (A sequence of its own: the same walk on every machine.)
	local function dice()
		seed = (seed * 1103515245 + 12345) % 2147483648
		return seed / 2147483648
	end
	local function trouble(text) out.trouble = out.trouble or string.format("%d/%d %s", skill, max, text) end
	F.Path(slug)
	local last, same, kind, row = nil, 0, nil, 0
	while out.steps < 700 and not out.trouble do
		mock.now = mock.now + 30
		prof.rank, prof.max = skill, max
		ns.Touch()
		ns.Moved()
		ns.HeldMoved()
		mock.fire("BAG_UPDATE_DELAYED")
		local h, st, t = H.Hero(), F.State(), ns.Session.Card().task
		if not (t and t.follow) then break end
		if h.source ~= "follow" then trouble("Today does not say it: " .. tostring(h.title)) break end
		out.steps, out.kinds[t.key] = out.steps + 1, (out.kinds[t.key] or 0) + 1
		out.titles[#out.titles + 1] = h.title
		row = kind == t.key and row + 1 or 1
		kind = t.key
		out.rounds[kind] = math.max(out.rounds[kind] or 0, row)
		local now = string.format("%s %d %d", tostring(t.title), skill, gold)
		same, last = now == last and same + 1 or 0, now
		if same > 4 then trouble("the same step again and again: " .. tostring(t.title)) end
		if t.key == "followed" then break end
		if t.key == "buy" or t.key == "merchant" then
			local buy = t.key == "buy" and st.lines or st.vendor
			if #buy == 0 then trouble("nothing to buy: " .. tostring(t.title)) end
			for _, e in ipairs(buy) do
				local x = ITEMS[e.i]
				local price = t.key == "buy" and x[3] or x[5]
				if not price then trouble("nobody sells it: " .. x[1]) break end
				gold = gold - e.n * price
				bags[e.i] = (bags[e.i] or 0) + e.n
			end
			if gold < 0 then trouble("more than the gold there is") end
		elseif t.key == "rank" then
			max = max + 75
		elseif t.key == "learn" then
			local id = st.row and st.row.step.id
			if not (list[id] and list[id][4]) or known[id] then trouble("a recipe to learn that is not: " .. tostring(t.title)) break end
			if skill < list[id][4] then trouble("too early for " .. list[id][1]) end
			gold = gold - list[id][5]
			learn(id)
		elseif t.key == "split" then
			local e = st.split
			if (bags[e.i] or 0) < e.n then trouble("splits what is not held") end
			bags[e.i] = (bags[e.i] or 0) - e.n
			bags[e.item] = (bags[e.item] or 0) + e.made
		elseif t.key == "sell" then
			local n = math.min(t.count or 1, bags[t.item] or 0)
			if n <= 0 then trouble("sells what is not held") end
			bags[t.item] = (bags[t.item] or 0) - n
			gold = gold + math.floor(n * math.max((ITEMS[t.item][3] or 0) * 0.95, ITEMS[t.item][2]))
		elseif t.key == "craft" and t.place == "craft" and not open then
			open = true
			mock.fire("TRADE_SKILL_SHOW")
		elseif t.key == "craft" then
			for _ = 1, t.n do
				for _, x in ipairs(list[t.spell][3]) do
					bags[x[1]] = (bags[x[1]] or 0) - x[2]
					if bags[x[1]] < 0 then trouble("crafts without " .. ITEMS[x[1]][1]) end
				end
				local made = list[t.spell][2]
				if made > 0 then bags[made] = (bags[made] or 0) + 1 end
				out.crafts = out.crafts + 1
				local b = at[t.spell]
				if skill < max and dice() < ns.Leveling.Chance(b[1], b[2], skill) then skill = skill + 1 end
			end
			open = false
			mock.fire("TRADE_SKILL_CLOSE")
		else
			trouble("a step nobody can take: " .. tostring(t.key))
		end
	end
	out.skill, out.max, out.gold, out.waits, out.bar, out.bags = skill, max, gold, F.Waits(), F.BarText(), bags
	for _, e in ipairs(ns.db.errors or {}) do trouble("an error kept: " .. tostring(type(e) == "table" and (e.m or e.msg or e.text or e[1]) or e)) end
	return out
end

local function well(w, what)
	check(w.trouble == nil, what .. ": " .. tostring(w.trouble))
	check(w.waits ~= nil and has(w.bar, w.waits), what .. ": where it stops, the bar says why: " .. tostring(w.bar))
end
local function said(w, part)
	for _, t in ipairs(w.titles) do if has(t, part) then return true end end
	return false
end

-- How many times in a row the same kind of step came back at the same skill.
local function rounds(w, kind)
	return w.rounds and w.rounds[kind] or 0
end

-- A new character at level 12: two ranks, up to 150, then the level.
for seed = 1, 3 do
	local w = walk("tailoring", 300000, 12, seed)
	well(w, "Tailoring, 30 gold, " .. seed)
	check(w.skill == 150 and w.max == 150 and has(w.waits, "livello 20"), "Tailoring, 30 gold: to 150: " .. w.skill .. " " .. tostring(w.waits))
	check((w.kinds.rank or 0) == 1 and (w.kinds.learn or 0) >= 3 and (w.kinds.merchant or 0) >= 1, "through the trainer and the merchant")
	check(w.steps < 120, "in a reasonable number of steps: " .. w.steps)
	if said(w, "Heavy Woolen Gloves") or said(w, "Woolen Boots") then check(said(w, "Bolt of Woolen Cloth"), "the bolt's own recipe is learned before what it makes") end
end

-- Enchanting: the essences bought as the greater ones, dearer than one
-- lesser and cheaper than three, and split before the craft.
for seed = 1, 3 do
	local w = walk("enchanting", 300000, 12, seed)
	well(w, "Enchanting, 30 gold, " .. seed)
	check(w.skill == 150, "Enchanting, 30 gold: to 150: " .. w.skill .. " " .. tostring(w.waits))
	check((w.kinds.split or 0) >= 1 and said(w, "Dividi") and said(w, "Greater Magic Essence"), "the greater essences bought are split, and it says so: " .. tostring(w.kinds.split))
	check(rounds(w, "buy") <= 2, "no more than two rounds of shopping in a row: " .. rounds(w, "buy"))
end

-- With little gold it goes as far as that takes it, selling first what it
-- made, and says what it waits for.
for _, gold in ipairs({ 0, 300, 3000, 12000, 100000 }) do
	for _, slug in ipairs({ "tailoring", "enchanting" }) do
		local w = walk(slug, gold, 12, 4)
		well(w, slug .. ", " .. gold .. " copper")
		if gold == 100000 then
			check(w.skill > 110, slug .. ", 10 gold: well on its way: " .. w.skill)
			check(rounds(w, "buy") <= 2, slug .. ", 10 gold: never a round of shopping for the last coins: " .. rounds(w, "buy"))
			if slug == "tailoring" then
				check((w.kinds.sell or 0) >= 1 and said(w, "Vendi prima"), "what it made pays the next stretch")
				for _, t in ipairs(w.titles) do check(not has(t, "(circa )"), "a good to sell first says what it fetches: " .. t) end
			end
		end
	end
end

io.write(string.format("walk: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
