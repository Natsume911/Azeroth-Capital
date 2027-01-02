-- Tests of every recipe of the game (Recipes.lua) and of their page
-- (RecipesUI.lua): the list from the profession window and from the game's
-- own schematics, what one earns in a day, the ways it is learned, the
-- order, the search in every profession, the shopping list, the page at
-- every size. Every price synthetic. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_recipes_page.lua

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

-- What the game's schematics say here: six recipes, one an effect, one with
-- a cooldown (Transmute: Arcanite), one that binds to its maker.
local GREEK, MOON, CLOAK, CRUSADER, ARCANITE, MINOR = 3177, 18560, 18456, 20034, 17187, 2330
local RECIPES = {
	[GREEK] = { name = "Elixir of Tests", out = 90001, r = { { 90010, 2 }, { 90011, 1 } } },
	[17553] = { name = "Superior Test Potion", out = 90002, r = { { 90010, 1 } } },
	[ARCANITE] = { name = "Transmute: Test Bar", out = 90003, r = { { 90012, 1 } } },
	[MOON] = { name = "Test Mooncloth", out = 90004, r = { { 90013, 2 } } },
	[CLOAK] = { name = "Bound Test Robe", out = 90005, r = { { 90013, 4 } } },
	[CRUSADER] = { name = "Enchant Weapon - Test", r = { { 90014, 4 }, { 90010, 1 } } },
	-- (One among the first of each profession: a client that answers for none
	-- of the first sixty is not asked for the rest.)
	[2385] = { name = "Plain Vest", out = 90006, r = { { 90013, 1 } } },
	-- (Two of one name: the game's files keep a copy of the first from
	-- another version of the game, which makes another item.)
	[12048] = { name = "Black Vest", out = 90007, r = { { 90013, 1 } } },
	[439086] = { name = "Black Vest", out = 90008, r = { { 90013, 1 } } },
	[7418] = { name = "Enchant Bracer - Plain", r = { { 90014, 1 } } },
}
local names = { [90001] = "Elixir of Tests", [90002] = "Superior Test Potion", [90003] = "Test Bar", [90004] = "Test Mooncloth", [90005] = "Bound Test Robe", [90006] = "Plain Vest", [90007] = "Black Vest", [90008] = "Black Vest",
	[90010] = "Test Herb", [90011] = "Test Vial", [90012] = "Test Ore", [90013] = "Test Felcloth", [90014] = "Test Orb" }
for id, n in pairs(names) do mock.itemInfo[id] = { n, 2, 50, 0, 20, 1, 7, 5, 0 } mock.cachedItems[id] = true end
-- (class 9, by profession: 2 tailoring, 6 alchemy, 8 enchanting)
mock.itemInfo[90101] = { "Recipe: Superior Test Potion", 2, 55, 0, 1, 1000, 9, 6, 0 }
mock.itemInfo[90102] = { "Pattern: Test Mooncloth", 2, 55, 0, 1, 1000, 9, 2, 0 }
mock.itemInfo[90103] = { "Pattern: Black Vest", 2, 41, 0, 1, 1000, 9, 2, 0 }
mock.cachedItems[90101], mock.cachedItems[90102], mock.cachedItems[90103] = true, true, true

local theirs, answers = C_TradeSkillUI.GetRecipeSchematic, true
C_TradeSkillUI.GetRecipeSchematic = function(id, ...)
	if not answers then return { outputItemID = nil } end
	local rec = RECIPES[id]
	if not rec then return theirs(id, ...) end
	local slots = {}
	for i, x in ipairs(rec.r) do slots[i] = { reagentType = 1, quantityRequired = x[2], reagents = { { itemID = x[1] } } } end
	return { outputItemID = rec.out, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = slots }
end
local info = C_TradeSkillUI.GetRecipeInfo
C_TradeSkillUI.GetRecipeInfo = function(id)
	if RECIPES[id] then return { recipeID = id, name = RECIPES[id].name, learned = false } end
	return info(id)
end
C_Spell.GetSpellName = function(id) return RECIPES[id] and RECIPES[id].name or ({ [MINOR] = "Minor Healing Potion", [3170] = "Elixir of Lion's Strength" })[id] end
local held = {}
C_Item.GetItemCount = function(id) return held[id] or 0 end
GetItemCount = C_Item.GetItemCount
mock.player.level = 60
UnitFactionGroup = function() return "Alliance" end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")
local R = ns.AllRecipes
local prices = {}
local function price(id, p, sold) prices[id] = { p, p, sold } end
local function moved() ns.Touch() ns.Moved() mock.now = mock.now + 10 end
AzerothCapitalAppData = { version = 3, generated = mock.now, basis = mock.now, priced = mock.now, market = "eu/normal/alliance", sales = { from = "observed" }, lang = "en", prices = prices, usual = {}, sell = {}, shopping = {}, crafts = {}, plan = {}, deals = {}, resales = {}, routes = {}, carry = {}, posts = {}, notices = {}, events = {}, recipes = {}, terminal = {} }
ns.Pack = { Price = function() return nil end, WAIT = 0 }
price(90001, 10000, 200) price(90002, 50000, 100) price(90003, 90000, 40) price(90004, 1000, 100)
price(90010, 1000, 500) price(90011, 100, 500) price(90012, 30000, 100) price(90013, 5000, 100) price(90014, 20000, 50)
price(90101, 200000, 1)
local bound = ns.Bound
ns.Bound = function(id) if id == 90005 then return true end return bound(id) end
local c = ns.Char()
c.professions = { { name = "Alchemy", rank = 240, max = 300 }, { name = "Tailoring", rank = 300, max = 300 } }
c.recipes = { [GREEK] = true, [2385] = true }
moved()

-- -------------------------------------------------------------- the list
do
	local list = R.List("alchemy")
	check(#list >= 4, "the game's schematics fill the list, no window opened: " .. #list)
	local e = R.Get(GREEK)
	check(e and e.name == "Elixir of Tests" and e.out == 90001 and #e.r == 2 and e.slug == "alchemy" and e.y == 155, "a recipe whole")
	check(R.Known(e) and not R.Known(R.Get(17553)), "the character's own, and not")
	check(rawequal(list, (R.List("alchemy"))), "kept while nothing new was read")
	local known, all = R.Count("alchemy")
	check(known >= 1 and all == #list, "known of all: " .. tostring(known) .. "/" .. tostring(all))
	eq(R.Count("cooking"), nil, "one never asked for is not read for a count")
	R.List("enchanting")
	local x = R.Get(CRUSADER)
	check(x and x.out == nil and #x.r == 2, "an effect makes no item")
	eq(R.First(), "tailoring", "opens on the highest of the character's")
	-- Every line once.
	local seen, twice = {}, 0
	for _, r in ipairs(list) do if seen[r.id] then twice = twice + 1 end seen[r.id] = true end
	eq(twice, 0, "no recipe twice")
end

-- ------------------------------------------------------- what they earn
do
	R.List("tailoring")
	local list = R.List("alchemy")
	R.Work(list)
	local e, f = R.Get(GREEK), R.Facts(R.Get(GREEK))
	check(f and f.v and f.v.cost == 2100 and f.v.profit > 0, "what one costs and earns: " .. tostring(f and f.v and f.v.cost))
	eq(math.floor(f.day), math.floor(ns.Home.DayRoom(90001, f.v.sold) * f.v.profit), "in a day: the share of its sales one seller counts on")
	local sup = R.Facts(R.Get(17553))
	check(sup.v and sup.v.profit > f.v.profit and sup.day > f.day, "also of one the character lacks")
	local arc = R.Facts(R.Get(ARCANITE))
	check(arc.slow and arc.day == nil and arc.v.profit > 0, "with a cooldown: by the craft, never by the day")
	eq(R.Rank(R.Get(ARCANITE)), 0, "still among what earns every day")
	R.List("enchanting")
	local mats = R.Now(R.Get(CRUSADER))
	check(mats.v == false and mats.mats == 81000, "an enchant: what its materials cost: " .. tostring(mats.mats))
	eq(R.Rank(R.Get(CRUSADER)), 3, "after what earns")
	local moon = R.Now(R.Get(MOON))
	check(moon.v.profit < 0, "one that loses")
	eq(R.Rank(R.Get(MOON)), 4, "after everything else")
	local by = R.Sorted(list, "gain")
	local at = {}
	for k, x in ipairs(by) do at[x.id] = k end
	check(at[17553] < at[GREEK], "the one that earns the most a day first")
	by = R.Sorted(list, "skill")
	for k = 2, #by do
		local a, b = R.Facts(by[k - 1]), R.Facts(by[k])
		check(a.skill >= b.skill, "by skill, the highest first")
	end
	-- Worked out again only when prices moved, and not at once.
	check(R.Work(list) == false, "nothing left to do")
	price(90001, 20000, 200)
	ns.Touch() ns.Moved()
	R.Work({ e })
	check(R.Facts(e).v.profit == f.v.profit, "a moment after, the figures shown stay")
	moved()
	R.Work({ e })
	check(R.Facts(e).v.profit > f.v.profit, "then follow the prices")
	price(90001, 10000, 200)
	moved()
end

-- --------------------------------------------------- where it is learned
do
	local e = R.Get(17553)
	eq(R.Ways(e)[1], nil, "nobody says yet where it is learned")
	-- A merchant seen, at a place; its pattern on sale at auction.
	ns.db.merchants = { ["501"] = { name = "Demo Merchant", faction = "Alliance", items = { { i = 90101, p = 12000, n = 1, a = 1 }, { i = 90103, p = 7000, n = 1 } } } }
	ns.db.places = { ["npc:501"] = { n = "Demo Merchant", z = "Demo Town", map = 1429, x = 42, y = 65 } }
	AzerothCapitalAppData.recipes = { [90102] = { o = 90004, n = "Pattern: Test Mooncloth", f = "tailoring", k = 250 } }
	AzerothCapitalAppData.generated = mock.now
	price(90102, 300000, 1)
	ns.Scan.Last = function() return { at = mock.now, items = { [90102] = { 300000, 1 } } } end
	moved()
	local after = 0
	R.Gather(function() after = after + 1 end)
	eq(after, 1, "the items that teach recipes gathered, the page told once")
	R.Gather(function() after = after + 1 end)
	eq(after, 1, "and not again while nothing changed")
	local ways = R.Ways(e)
	check(ways[1] and ways[1].how == "auction" or ways[1] and ways[1].how == "merchant", "by its name: " .. tostring(ways[1] and ways[1].how))
	eq(ways[1].how, "merchant", "the cheaper of a merchant and the auction house first")
	check(has(ways[1].text, "Demo Merchant") and has(ways[1].text, "Demo Town") and ways[1].place.map == 1429, "who and where: " .. tostring(ways[1].text))
	eq(ways[2] and ways[2].how, "auction", "then the auction house")
	eq(ways[2].price, 200000, "at its price")
	local moon = R.Ways(R.Get(MOON))
	check(moon[1] and moon[1].how == "auction" and moon[1].item == 90102, "the app's word on what an item teaches")
	held[90101] = 1
	eq(R.Ways(e)[1].how, "held", "one already in the bags comes first")
	held = {}
	-- A trainer's window opened by this account.
	local fact = ns.Trainer.Fact
	ns.Trainer.Fact = function(slug, _, name) if slug == "alchemy" and name == "Superior Test Potion" then return 215, 9000 end end
	ways = R.Ways(e)
	check(ways[1].how == "trainer" and ways[1].price == 9000 and ways.skill == 215 and ways.est == false, "a trainer first, with its price and skill")
	ns.Trainer.Fact = fact
	-- Of two recipes of one name, what teaches the name teaches the first.
	local vest, copy = R.Get(12048), R.Get(439086)
	check(vest and copy and R.Ways(vest)[1] and R.Ways(vest)[1].item == 90103 and R.Ways(copy)[1] == nil, "the pattern is the first's: " .. tostring(copy and R.Ways(copy)[1] and R.Ways(copy)[1].how))
	ns.Trainer.Fact = function(slug, _, name) if slug == "tailoring" and name == "Black Vest" then return 205, 5000 end end
	check(R.Ways(vest)[1].how == "trainer" and R.Ways(copy)[1] == nil, "and the trainer's line too")
	ns.Trainer.Fact = fact
	-- What the game itself says, when nothing else does.
	local said = ns.Leveling.SourceText
	ns.Leveling.SourceText = function(id) if id == CLOAK then return "Quest: Demo Quest" end end
	local cloak = R.Ways(R.Get(CLOAK))
	check(cloak[1] and cloak[1].how == "said" and has(cloak[1].text, "Demo Quest"), "the game's own words")
	ns.Leveling.SourceText = said
	eq(R.Ways(R.Get(GREEK))[1].how, "known", "one the character knows")
end

-- ------------------------------------------------------------ the search
do
	local found = R.Find("test")
	check(#found >= 6, "in every profession: " .. #found)
	found = R.Find("MOONCLOTH")
	check(#found == 1 and found[1].id == MOON, "whatever the capitals")
	found = R.Find("felcloth")
	local ids = {}
	for _, e in ipairs(found) do ids[e.id] = true end
	check(ids[MOON] and ids[CLOAK] and not ids[GREEK], "by what it takes too")
	eq(#R.Find("nothing of this name"), 0, "none")
	eq(#R.Find("  "), 0, "an empty text finds nothing")
end

-- ------------------------------------------------------ the shopping list
do
	local e = R.Get(GREEK)
	check(not R.OnList(e), "not on it")
	eq(R.Want(e), "on", "on it")
	check(R.OnList(e), "as the profession window has it")
	eq(R.Want(e), "off", "off it")
	check(not R.OnList(e), "gone")
	local one = R.Get(17553)
	eq((R.Crafts(one)), 1, "one craft of what the character lacks")
	eq(R.Want(one), "on", "also one it does not know yet")
	eq(R.Want(one), "off", "and off")
	held[90010], held[90011] = 5000, 5000
	moved()
	eq(R.Want(e), nil, "nothing to buy: nothing to put")
	held = {}
	moved()
end

-- ---------------------------------------------------------------- the page
do
	local T, U = ns.Terminal, ns.RecipesUI
	ns.db.guide = { done = mock.now }
	for _, lang in ipairs({ "it", "en" }) do
		ns.SetLanguage(lang)
		for _, size in ipairs({ { 640, 420 }, { 819, 522 }, { 1400, 888 } }) do
			T.Show()
			T.Resize(size[1], size[2])
			for _, view in ipairs(U.VIEWS) do
				check(U.Open(view) ~= false and T.tab == "recipes" and U.mode == view, "opens on " .. view)
				T.Refresh()
				local p = T.panes.recipes
				check(p.view and p.view.name ~= "" and #p.view.rows > 0, view .. ": something is chosen by itself")
				check(p.list.rows[1]:IsShown() and p.parts.rows[1]:IsShown(), view .. ": both lists filled")
			end
		end
	end
	local p = T.panes.recipes
	price(90002, 50000, 2000)
	moved()
	ns.Command("recipes alchemy")
	U.View("all")
	check(T.tab == "recipes" and p.view.id == 17553, "on a profession, the one that earns the most first: " .. tostring(p.view and p.view.name))
	check(has(p.first:GetText(), "each"), "what it earns: " .. tostring(p.first:GetText()))
	check(has(p.second:GetText(), "200"), "how many sell: " .. tostring(p.second:GetText()))
	check(has(p.third:GetText(), "Demo Merchant") and has(p.third:GetText(), "270") == false, "where it is learned: " .. tostring(p.third:GetText()))
	eq(p.buttons[1]:GetText(), "Put on the list", "its materials")
	eq(p.buttons[2]:GetText(), "Show on the map", "and the merchant's place")
	p.buttons[1]:Click()
	eq(p.buttons[1]:GetText(), "Take off the list", "on it")
	p.buttons[1]:Click()
	eq(p.buttons[1]:GetText(), "Put on the list", "off it")
	U.Choose(GREEK)
	check(has(p.third:GetText(), "already know"), "one it knows: " .. tostring(p.third:GetText()))
	eq(p.buttons[2]:GetText(), "Open the recipe", "its profession from there")
	-- As many as to make today; one not to be made today (it does not pay)
	-- says no number: it may be the next step of the path to 300.
	do
		local crafts, open, said = R.Crafts, ns.Home.OpenRecipe, nil
		ns.Home.OpenRecipe = function(spell, n) said = tostring(spell) .. " " .. tostring(n) return true end
		for _, case in ipairs({ { 12, true, " 12" }, { 1, false, " nil" }, }) do
			R.Crafts = function() return case[1], case[2] end
			T.Refresh()
			p.buttons[2]:Click()
			eq(said, GREEK .. case[3], "opened for")
		end
		R.Crafts, ns.Home.OpenRecipe = crafts, open
		T.Refresh()
	end
	U.View("known")
	for _, r in ipairs(p.list.rows) do if r:IsShown() then check(has(r.left:GetText(), ns.TICK), "only what it knows: " .. r.left:GetText()) end end
	U.View("learn")
	for _, r in ipairs(p.list.rows) do if r:IsShown() then check(not has(r.left:GetText(), ns.TICK), "only what it lacks") end end
	-- One nobody says how to learn: after the others, however much it earns;
	-- and one that sells every day is never said to be missing from the game.
	do
		local ways = R.Ways
		R.Ways = function(x) return x.id == 17553 and {} or { { how = "trainer", price = 100, rank = 1 } } end
		local function learn()
			for _, x in ipairs((R.List("alchemy"))) do if R.Facts(x) then R.Facts(x).told = nil end end
			U.View("all") U.View("learn")
			local out = {}
			for _, r in ipairs(p.list.rows) do if r:IsShown() then out[#out + 1] = r.left:GetText() end end
			return out
		end
		local list = learn()
		check(#list > 1 and not has(list[1], "Superior Test Potion") and has(list[#list], "Superior Test Potion"), "to learn: those with no known way last: " .. table.concat(list, " | "))
		U.Choose(17553)
		check(has(p.third:GetText(), "somebody already makes it") and not has(p.third:GetText(), "may not be in the game"), "it sells, so somebody makes it: " .. tostring(p.third:GetText()))
		R.Ways = ways
		list = learn()
		check(has(list[1], "Superior Test Potion"), "its way known: the first again: " .. table.concat(list, " | "))
	end
	-- The order's chip.
	U.View("all")
	p.beside:Click()
	check(has(p.beside.label:GetText(), "skill"), "by the skill asked")
	check(tonumber((p.list.rows[1].right:GetText():gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("[|r~]", ""))) ~= nil, "the skill on the line: " .. p.list.rows[1].right:GetText())
	p.beside:Click()
	-- A profession's chip; one nobody of the character's has.
	for _, b in ipairs(p.bars[2]) do
		if b:IsShown() and b.chip and b.chip.key == "enchanting" then b:Click() break end
	end
	check(has(p.first:GetText(), "materials cost"), "an enchant: what its materials cost: " .. tostring(p.first:GetText()))
	-- The search, across professions, by command.
	ns.Command("recipes felcloth")
	check(p.search:GetText() == "felcloth" and p.view and p.view.name ~= "", "/ac recipes felcloth: " .. tostring(p.view and p.view.name))
	U.Choose(CLOAK)
	check(has(p.first:GetText(), "binds"), "one that binds: " .. tostring(p.first:GetText()))
	U.Choose(MOON)
	check(has(p.first:GetText(), "lose"), "one that loses says so: " .. tostring(p.first:GetText()))
	ns.Command("recipes zzz")
	check(p.view == nil or p.view == false or not p.list.rows[1]:IsShown(), "nothing found")
	ns.Command("ricette tutte")
	check(p.search:GetText() == "" and p.view, "/ac ricette tutte: the whole list again")
	eq(ns.CommandTitle("recipes all"), "All recipes", "its button's name")
	eq(ns.CommandTitle("recipes"), "Recipes that pay", "the other one's stays")
	-- A line's sentences.
	local said = {}
	GameTooltip = mock.newTooltip()
	GameTooltip.AddLine = function(_, l) said[#said + 1] = l end
	p.list.rows[1].OnEnter(p.list.rows[1])
	GameTooltip = nil
	check(#said >= 2, "what a line says: " .. table.concat(said, " | "))
	T.frame:Hide()
end

-- ------------------------------------------- a client that answers for none
do
	answers = false
	local U = ns.RecipesUI
	U.Show("cooking")
	local p = ns.Terminal.panes.recipes
	check(not p.view and has(p.list.empty and p.list.empty:GetText() or p.list.rows[1].left:GetText(), "open it once"), "said, with what to do")
	ns.Terminal.frame:Hide()
end

for _, e in ipairs(mock.recorded or {}) do check(false, "an error was recorded: " .. tostring(e)) end
-- The views' small buttons stand inside the window at its least size, in
-- every language, one after the other.
do
	local T = ns.Terminal
	T.Show("recipes")
	local was = { T.size.w, T.size.h }
	T.Resize(640, 420)
	local wide = {}
	for v, b in pairs(T.frame.views) do b.SetSize = function(_, w) wide[v] = w end end
	for _, lang in ipairs({ "it", "en", "de", "fr", "es" }) do
		ns.SetLanguage(lang)
		T.LayoutTabs()
		local n, at = 0, 22
		for _, v in ipairs({ "professions", "production", "recipes", "favor", "quests" }) do
			if T.frame.views[v]:IsShown() then n, at = n + 1, at + wide[v] + 6 end
		end
		check(n == 5 and at - 6 <= 640 - 22, "the buttons fit in " .. lang .. ": " .. n .. " up to " .. tostring(at - 6))
	end
	ns.SetLanguage("en")
	T.Resize(was[1], was[2])
end

io.write(string.format("all recipes tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
