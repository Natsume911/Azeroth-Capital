-- Tests that what to craft now is the same on every page: Today, All
-- recipes, the sheet to copy and To craft and buy count the same crafts;
-- one cooldown shared by several recipes runs for all of them and frees the
-- plan once it is over; a craft's materials stay however full the bank is;
-- a merchant's price is said to be one. Every price synthetic. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_tomake.lua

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
local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

local held, bank = {}, {}
C_Item.GetItemCount = function(id, all) return (held[id] or 0) + (all and bank[id] or 0) end
GetItemCount = C_Item.GetItemCount
C_QuestLog = { IsQuestFlaggedCompleted = function() return false end, IsOnQuest = function() return false end, GetTitleForQuestID = function() end, RequestLoadQuestByID = function() end }
C_TradeSkillUI.GetBaseProfessionInfo = function() return nil end
mock.player.level = 60
UnitFactionGroup = function() return "Alliance" end
AzerothCapitalDB = nil
AzerothCapitalAppData = nil
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")
ns.db.settings.autoScan = false
ns.Pack = { Price = function() return nil end, WAIT = 0 }
ns.Planner.For = function() return nil end
local H, N, R, T, C = ns.Home, ns.Native, ns.AllRecipes, ns.Terminal, ns.CraftQueue
local c, market = ns.Char(), ns.Scan.Market()

local ROBE, BAG, SILK, LEATHER, ENCHANTED, ESSENCE = 90001, 90002, 90010, 8170, 12810, 16202
local ARCANITE, THORIUM, CRYSTAL, WATER, EARTH, FIRE, AIR = 12360, 12359, 12363, 7080, 7076, 7078, 7082
for id, name in pairs({ [ROBE] = "Bait Robe", [BAG] = "Silk Bag", [SILK] = "Silk Cloth", [LEATHER] = "Rugged Leather", [ENCHANTED] = "Enchanted Leather", [ESSENCE] = "Lesser Eternal Essence",
	[ARCANITE] = "Arcanite Bar", [THORIUM] = "Thorium Bar", [CRYSTAL] = "Arcane Crystal", [WATER] = "Essence of Water", [EARTH] = "Essence of Earth", [FIRE] = "Essence of Fire", [AIR] = "Essence of Air" }) do
	mock.itemInfo[id] = { name, 2, 20, 0, 20, 10, 7, 0, 0 }
	mock.cachedItems[id] = true
end
local function moved() ns.HeldMoved() ns.Moved() end
local function scan(items)
	ns.db.scan = { at = mock.now - 60, market = market, listings = 100, items = items }
	mock.now = mock.now + 30
	ns.Touch()
	moved()
end
local function recipe(out, name, prof, r) return { out = out, name = name, prof = prof, min = 1, max = 1, r = r } end
local function own() local l = {} H.OwnCrafts(l, H.PlanLeft()) return l end
local function page(slug, spell)
	R.Work((R.List(slug)))
	ns.RecipesUI.Show(slug)
	ns.RecipesUI.Choose(spell)
	return T.panes.recipes
end
local function sheet(name) for line in ns.Export.Text():gmatch("[^\n]+") do if line:find("^%-? ?" .. name .. ";") then return line end end return "" end
-- The rows of To craft and buy: { left, right }.
local function production()
	T.ShowTab("production")
	T.Refresh()
	local rows = {}
	for _, r in ipairs(T.panes.production.crafts.rows) do if r:IsShown() and plain(r.left:GetText()) ~= "" then rows[#rows + 1] = plain(r.left:GetText()) end end
	return rows, plain(T.panes.production.crafts.title:GetText())
end
local function app(crafts)
	AzerothCapitalAppData = { version = 2, generated = mock.now - 600, basis = mock.now - 600, market = market, prices = {}, crafts = crafts or {}, shopping = {}, posts = {}, notices = {} }
	ns.Touch()
	moved()
end

-- --------------------------------------- To craft and buy, with what Today says
ns.db.schematics = { [8465] = recipe(ROBE, "Bait Robe", "Tailoring", { { SILK, 5 } }), [6695] = recipe(BAG, "Silk Bag", "Tailoring", { { SILK, 3 } }),
	[17181] = recipe(ENCHANTED, "Enchanted Leather", "Enchanting", { { LEATHER, 1 }, { ESSENCE, 1 } }) }
c.professions = { { name = "Tailoring", rank = 300, max = 300 }, { name = "Enchanting", rank = 300, max = 300 } }
c.recipes = { [8465] = true, [6695] = true, [17181] = true }
mock.player.money = 1000000
scan({ [ROBE] = { 3000000, 1, 1, 3000000 }, [BAG] = { 8000, 400, 200, 8200 }, [SILK] = { 500, 4000, 100, 500 }, [ENCHANTED] = { 19000, 800, 90, 19000 }, [LEATHER] = { 1500, 5000, 200, 1500 }, [ESSENCE] = { 6000, 900, 90, 6000 } })
do
	local today = own()
	check(#today == 3 and today[1].spell == 6695 and today[3].doubt, "Today: two to make, then one at a price to check")
	local rows, title = production()
	eq(title, "To craft", "without the app the page opens on what Today says to craft")
	eq(rows[1], today[1].n .. "× Silk Bag", "its first craft, as many as Today says")
	eq(rows[2], "Silk Cloth", "with its materials under it")
	local text = table.concat(rows, " / ")
	check(has(text, today[2].n .. "× Enchanted Leather / Rugged Leather / Lesser Eternal Essence"), "the second with its own: " .. text)
	check(has(text, "Recipes that pay (per craft · ready) / ") and rows[#rows] == "Bait Robe", "then the recipes that pay, the price to check last: " .. text)
	local open = ns.OpenProfession
	ns.OpenProfession = function() return { professionName = "Cooking" } end
	moved()
	text = table.concat((production()), " / ")
	check(has(text, "× Silk Bag") and not has(text, "Recipes that pay"), "no title over an empty list with another profession's window open: " .. text)
	ns.OpenProfession = open
	moved()
	eq(T.LacksText(T.Missing(6695, 50, nil, nil, true)[1]), "Silk Cloth: 150 needed, 0 in your bags (to buy at auction)", "a material of ours is not said to be missing from the app's list")
	app()
	rows, title = production()
	text = table.concat(rows, " / ")
	eq(title, "To craft", "with the app and its plan done")
	check(rows[1] == today[1].n .. "× Silk Bag" and has(text, today[2].n .. "× Enchanted Leather") and not has(text, "the plan is done"), "Today's own crafts are there too: " .. text)
	GetProfessionInfo = function(i) return ({ "Tailoring", "Enchanting" })[i], 1, 300, 300 end
	local profs = {}
	for _, p in ipairs(T.Professions()) do profs[p.name] = p.crafts end
	check(profs.Tailoring == today[1].n + today[3].n and profs.Enchanting == today[2].n, "and the buttons that open their professions")
	AzerothCapitalAppData = nil
	ns.Touch()
	moved()
end

-- ------------------------------------- with little gold, one count everywhere
do
	c.recipes = { [6695] = true }
	mock.player.money = 10000
	moved()
	local n = own()[1].n
	check(n > 1 and n < 50, "with a gold piece, as many as it buys the cloth for: " .. n)
	page("tailoring", 6695)
	eq((R.Crafts(R.Get(6695))), n, "the page puts as many on the list")
	check(has(sheet("Silk Bag"), "; 1100; " .. n .. "; "), "and the sheet says as many: " .. sheet("Silk Bag"))
	eq(production()[1], n .. "× Silk Bag", "and so does To craft and buy")
	-- The cloth never takes the deposit that puts the bags up for sale.
	local bag, wrong = mock.itemInfo[BAG], {}
	mock.itemInfo[BAG] = { "Silk Bag", 2, 20, 0, 20, 900, 7, 0, 0 }
	for _, purse in ipairs({ 3000, 5000, 10000, 20000, 40000 }) do
		mock.player.money = purse
		moved()
		local o = own()[1]
		local left = purse - o.cost
		if o.later or left < ns.Guard.Deposit(BAG, o.n, 8000) + purse / 4 then wrong[#wrong + 1] = purse .. "c: " .. o.n .. ", " .. left .. "c left" end
	end
	check(#wrong == 0, "every purse keeps the deposit of what it makes, and a quarter of itself: " .. table.concat(wrong, "; "))
	-- One the quarter kept aside does not pay: when there is the gold for it.
	mock.player.money = 2500
	moved()
	local o = own()[1]
	local most = ns.Sets.Budget()
	check(o.later and most == 1875 and ns.Sets.Asks(1900) == 2534 and ns.Sets.Asks(0) == 625, "a bag the purse would pay only with its reserve waits: " .. tostring(o.what))
	-- With the cloth in the bags, making them asks for no gold.
	held[SILK], mock.player.money = 30, 0
	moved()
	check(own()[1] and own()[1].n == 10 and not own()[1].later, "with the cloth held, no gold is asked: " .. tostring(own()[1] and own()[1].what))
	held[SILK], mock.itemInfo[BAG] = nil, bag
	mock.player.money = 1000000
	moved()
end

-- ------------------------------ a craft's materials stay, however full the bank
do
	held[SILK] = 21
	moved()
	eq(N.Spare(SILK, 21), 0, "the cloth of seven bags, all for them")
	bank[SILK] = 100
	moved()
	eq(N.Spare(SILK, 21), 0, "more of it in the bank frees none of what is about to be used")
	check(has(plain(N.Verdict(SILK).text), "Silk Bag"), "and the tooltip says what it is for: " .. plain(N.Verdict(SILK).text))
	held, bank = {}, {}
end

-- ------------------------------------------------------ one cooldown for several
ns.db.schematics = { [17187] = recipe(ARCANITE, "Transmute: Arcanite", "Alchemy", { { THORIUM, 1 }, { CRYSTAL, 1 } }), [17561] = recipe(WATER, "Transmute: Earth to Water", "Alchemy", { { EARTH, 1 } }),
	[17559] = recipe(FIRE, "Transmute: Air to Fire", "Alchemy", { { AIR, 1 } }) }
c.professions = { { name = "Alchemy", rank = 300, max = 300 } }
c.recipes = { [17187] = true, [17561] = true }
mock.player.money = 1150000
local bought = ns.History.Bought
ns.History.Bought = function() return true end
local PRICES = { [ARCANITE] = { 250000, 600, 300, 250000 }, [THORIUM] = { 5000, 4000, 100, 5000 }, [CRYSTAL] = { 150000, 900, 90, 150000 }, [WATER] = { 40000, 800, 80, 40000 }, [EARTH] = { 5000, 900, 90, 5000 },
	[FIRE] = { 90000, 800, 80, 90000 }, [AIR] = { 30000, 800, 80, 30000 } }
scan(PRICES)
do
	eq(#own(), 1, "one transmute to make")
	c.cooldowns = { [17187] = mock.now + 80000, [17561] = mock.now + 80000 }
	moved()
	eq(#own(), 0, "none while the cooldown runs")
	mock.fire("NEW_RECIPE_LEARNED", 17559)
	moved()
	check(c.recipes[17559] and select(2, H.Cooldown(17559)), "one learned meanwhile waits for it too")
	eq(#own(), 0, "so it is not said to be made now")
	page("alchemy", 17559)
	eq(select(2, R.Crafts(R.Get(17559))), false, "nor on its page")
	c.cooldowns = nil
	-- The page's cards: the one of them to make, not the first by a day's gold.
	local first = own()[1].spell
	eq(first, 17559, "Today's transmute")
	held = { [THORIUM] = 1, [CRYSTAL] = 1 }
	moved()
	first = own()[1].spell
	local p = page("alchemy", 17187)
	eq(plain(p.cards[2].sub:GetText()), ns.db.schematics[first].name, "the card names the one to make")
	eq(plain(p.cards[4].figure:GetText()), "0", "one whose turn is not come is not ready to craft")
	held = {}
end

-- --------------------- a transmute of the app's plan, made, is not over for good
do
	app({ { spell = 17187, n = 1, name = "Transmute: Arcanite", profit = 80000 } })
	eq(H.PlanLeft()[17187], 1, "the plan's transmute, to make")
	ns.db.produced = { { s = 17187, n = 1, at = mock.now, c = UnitGUID("player") } }
	c.cooldowns = { [17187] = mock.now + 82800, [17561] = mock.now + 82800, [17559] = mock.now + 82800 }
	moved()
	eq(#own(), 0, "made: none while its cooldown runs")
	mock.now = mock.now + 86400
	scan(PRICES)
	eq(#own(), 1, "ready again before the app's next sync: one to make")
	ns.db.produced = nil
	c.cooldowns = nil
	AzerothCapitalAppData = nil
	ns.Touch()
	moved()
end
ns.History.Bought = bought

-- ------------------------------------------ a merchant's price is said to be one
do
	ns.db.schematics = { [8465] = recipe(ROBE, "Bait Robe", "Tailoring", { { SILK, 10 } }) }
	c.professions = { { name = "Tailoring", rank = 300, max = 300 } }
	c.recipes = { [8465] = true }
	local usual = ns.Guard.LevelPrice
	ns.Guard.LevelPrice = function(id) if id == ROBE then return 4000 end return usual(id) end
	mock.itemInfo[ROBE] = { "Bait Robe", 2, 20, 0, 20, 14500, 7, 0, 0 }
	scan({ [ROBE] = { 24000, 900, 200, 24000 }, [SILK] = { 1200, 4000, 100, 1200 } })
	local v = C.Value(8465)
	check(v.today and v.revenue == v.merchant, "halfway to the usual price a merchant pays more than the auction house")
	eq(plain(ns.RecipesUI.Sells(v)), "You make it for 1g 20s and a merchant pays 1g 45s: +25s each.", "and the page says whose price the gain counts")
	ns.Guard.LevelPrice = usual
end

for _, e in ipairs(mock.recorded or {}) do check(false, "an error was recorded: " .. tostring(e)) end
-- ------------------------------ what it says to make keeps its materials
do
	-- The bag gains 2 % on its silk: under what keeps a material by itself,
	-- and the only craft there is.
	AzerothCapitalAppData = nil
	ns.db.schematics = { [6695] = recipe(BAG, "Silk Bag", "Tailoring", { { SILK, 3 } }) }
	c.professions, c.recipes = { { name = "Tailoring", rank = 300, max = 300 } }, { [6695] = true }
	held, bank = { [SILK] = 9 }, {}
	scan({ [BAG] = { 8000, 400, 200, 8000 }, [SILK] = { 2600, 4000, 100, 2600 } })
	local v = C.Value(6695)
	check(v.profit > 0 and v.profit < v.cost * H.KEEP_GAIN, "a thin gain: " .. tostring(v.profit) .. " on " .. tostring(v.cost))
	local guide = ns.Session.Crafts()[1]
	check(guide and guide.kind == "profit" and guide.spell == 6695 and guide.n == 3, "the guide says to make three: " .. tostring(guide and guide.n))
	eq(N.Spare(SILK, 9), 0, "and none of its silk is for sale")
	held[SILK] = 12
	moved()
	local n = ns.Session.Crafts()[1].n
	eq(N.Spare(SILK, 12), 12 - 3 * n, "beyond what it says to make, the rest is")
end

io.write(string.format("what to craft: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
