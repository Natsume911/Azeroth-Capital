-- Tests of what is put first and how much of it, without the app: a price
-- one seller asks and nobody is known to have paid never leads a page or the
-- guide; of the recipes that share a cooldown one alone is to be made, the
-- same everywhere, and its materials stay while it is nearly over; what is
-- kept is not said to be for sale; a recipe's usual price does not say one is
-- on sale. Every price synthetic. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_sure.lua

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

local held, inLog = {}, {}
C_Item.GetItemCount = function(id) return held[id] or 0 end
GetItemCount = C_Item.GetItemCount
C_QuestLog = { IsQuestFlaggedCompleted = function() return false end, IsOnQuest = function(q) return inLog[q] == true end, GetTitleForQuestID = function() end, RequestLoadQuestByID = function() end }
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
local H, N, R, G = ns.Home, ns.Native, ns.AllRecipes, ns.QuestGoods

local ROBE, BAG, SILK, BOOTS, LEATHER = 90001, 90002, 90010, 2309, 12810
local ARCANITE, THORIUM, CRYSTAL, WATER, EARTH, FIRE, AIR = 12360, 12359, 12363, 7080, 7076, 7078, 7082
for id, name in pairs({ [ROBE] = "Bait Robe", [BAG] = "Silk Bag", [SILK] = "Silk Cloth", [BOOTS] = "Embossed Leather Boots", [LEATHER] = "Enchanted Leather",
	[ARCANITE] = "Arcanite Bar", [THORIUM] = "Thorium Bar", [CRYSTAL] = "Arcane Crystal", [WATER] = "Essence of Water", [EARTH] = "Essence of Earth", [FIRE] = "Essence of Fire", [AIR] = "Essence of Air" }) do
	mock.itemInfo[id] = { name, 2, 20, 0, 20, nil, 100, 7, 0 }
	mock.cachedItems[id] = true
end
local c, market = ns.Char(), ns.Scan.Market()
mock.player.money = 1150000
local function scan(items, ago)
	ns.db.scan = { at = mock.now - (ago or 60), market = market, listings = 100, items = items }
	mock.now = mock.now + 30
	ns.Touch()
	ns.Moved()
end
local function recipe(out, name, prof, r) return { out = out, name = name, prof = prof, min = 1, max = 1, r = r } end
local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- ------------------------------------------- a price nobody is known to pay
local BAIT, SEWN, SHOE = 8465, 6695, 2161
do
	ns.db.schematics = { [BAIT] = recipe(ROBE, "Bait Robe", "Tailoring", { { SILK, 5 } }), [SEWN] = recipe(BAG, "Silk Bag", "Tailoring", { { SILK, 3 } }),
		[SHOE] = recipe(BOOTS, "Embossed Leather Boots", "Leatherworking", { { SILK, 5 } }) }
	ns.db.unlearned = {}
	c.professions = { { name = "Tailoring", rank = 300, max = 300 }, { name = "Leatherworking", rank = 300, max = 300 } }
	c.recipes = { [BAIT] = true, [SEWN] = true, [SHOE] = true }
	scan({ [ROBE] = { 3000000, 1, 1, 3000000 }, [BOOTS] = { 5000000, 1, 1, 5000000 }, [BAG] = { 8000, 40, 20, 8200 }, [SILK] = { 500, 4000, 100, 500 } })
	local list = R.List("tailoring")
	R.Work(list)
	local robe, bag = R.Facts(R.Get(BAIT)), R.Facts(R.Get(SEWN))
	check(robe.v.profit > 2000000 and robe.doubt == "unpaid" and not robe.sure and robe.day == nil, "a robe one asks 300 gold for: a price to check, no gold a day")
	check(bag.sure and bag.day and bag.day > 0, "a bag forty are on sale of: gold to count on")
	check(R.Rank(R.Get(BAIT)) == 2 and R.Rank(R.Get(SEWN)) == 0, "the robe after what earns")
	eq(R.Sorted(list, "gain")[1].id, SEWN, "All recipes: the bag first")
	eq(select(2, R.Crafts(R.Get(BAIT))), false, "and none of the robe to make today")
	ns.RecipesUI.Show("tailoring")
	local p = ns.Terminal.panes.recipes
	eq(p.cards[2].sub:GetText() and plain(p.cards[2].sub:GetText()), "Silk Bag", "the card of what earns the most")
	ns.RecipesUI.Choose(BAIT)
	check(has(p.second:GetText(), "A price to check: nobody is known to have bought it."), "the robe's own card says so: " .. tostring(p.second:GetText()))
	c.recipes[BAIT] = nil
	ns.Moved()
	ns.RecipesUI.Again()
	check(not has(p.cards[3].sub:GetText(), "Bait"), "nor is it the one to learn: " .. tostring(p.cards[3].sub:GetText()))
	c.recipes[BAIT] = true
	-- The goods quests ask for.
	ns.Moved()
	for _, e in ipairs(G.Goods()) do if e.item == BOOTS then eq(e.value, nil, "Quests and goods: boots at 500 gold are not said to pay") end end
	-- The guide's next craft, the materials in the bags.
	held[SILK] = 200
	ns.HeldMoved()
	ns.Moved()
	local next
	for _, k in ipairs(ns.Session.Crafts()) do if k.kind == "profit" then next = next or k end end
	check(next and next.spell == SEWN, "the guide's next craft: the bag: " .. tostring(next and next.name))
	held = {}
	-- A profession of another character's: nothing of it to learn now.
	c.professions = { { name = "Leatherworking", rank = 300, max = 300 } }
	c.recipes = { [SHOE] = true }
	ns.Moved()
	ns.RecipesUI.Show("tailoring")
	eq(plain(p.cards[3].figure:GetText()), "?", "a profession the character lacks: nothing to learn now")
	ns.Terminal.frame:Hide()
end

-- ------------------------------------------------------ one cooldown
do
	ns.db.schematics = { [17187] = recipe(ARCANITE, "Transmute: Arcanite", "Alchemy", { { THORIUM, 1 }, { CRYSTAL, 1 } }), [17561] = recipe(WATER, "Transmute: Earth to Water", "Alchemy", { { EARTH, 1 } }),
		[17559] = recipe(FIRE, "Transmute: Air to Fire", "Alchemy", { { AIR, 1 } }) }
	c.professions = { { name = "Alchemy", rank = 300, max = 300 } }
	c.recipes = { [17187] = true, [17561] = true, [17559] = true }
	-- (Asked for by many, so that no price is one to check.)
	scan({ [ARCANITE] = { 250000, 600, 300, 250000 }, [THORIUM] = { 5000, 4000, 100, 5000 }, [CRYSTAL] = { 150000, 900, 90, 150000 }, [WATER] = { 40000, 800, 80, 40000 }, [EARTH] = { 5000, 900, 90, 5000 },
		[FIRE] = { 90000, 800, 80, 90000 }, [AIR] = { 30000, 800, 80, 30000 } })
	local bought = ns.History.Bought
	ns.History.Bought = function() return true end
	ns.Moved()
	local function choice()
		local today, page, sheet = {}, {}, {}
		for _, r in ipairs(H.Ranking("craft", 50)) do if r.kind == "craft" and r.spell then today[#today + 1] = r.spell end end
		local list = R.List("alchemy")
		R.Work(list)
		for _, spell in ipairs({ 17187, 17561, 17559 }) do if select(2, R.Crafts(R.Now(R.Get(spell)) and R.Get(spell))) then page[#page + 1] = spell end end
		for line in ns.Export.Text():gmatch("[^\n]+") do
			local name, make = line:match("^(Transmute: [^;]+); [^;]+; [^;]+; [^;]+; [^;]+; [^;]+; [^;]+; [^;]+; (%d+);")
			if name and tonumber(make) > 0 then sheet[#sheet + 1] = name end
		end
		return table.concat(today, ","), table.concat(page, ","), table.concat(sheet, ",")
	end
	-- Arcanite earns more a craft, over two days; fire more a day.
	local today, page, sheet = choice()
	eq(today, "17559", "Today: the one that earns the most a day")
	eq(page, "17559", "All recipes: the same alone")
	eq(sheet, "Transmute: Air to Fire", "the sheet: the same alone")
	check(has(ns.Export.Text(), "shares its cooldown with Transmute: Air to Fire, which comes first"), "the sheet says why the others wait")
	-- A length read as long as the one made does not change it.
	ns.db.cdlen = { [17559] = 169200, [17561] = 169200 }
	ns.Moved()
	eq((choice()), "17559", "a shared cooldown's length seen from another's craft counts for nothing")
	-- The gold pays only the water: that one.
	mock.player.money = 10000
	ns.Moved()
	today, page, sheet = choice()
	check(today:find("17561", 1, true) and not today:find("17559", 1, true) and page == "17561" and sheet == "Transmute: Earth to Water", "little gold: the one it pays, everywhere: " .. today .. " / " .. page .. " / " .. sheet)
	mock.player.money = 1150000

	-- Its materials, while the cooldown runs.
	held = { [AIR] = 2, [THORIUM] = 5, [CRYSTAL] = 2 }
	local function at(seconds)
		c.cooldowns = seconds and { [17187] = mock.now + seconds, [17561] = mock.now + seconds, [17559] = mock.now + seconds } or nil
		ns.HeldMoved()
		ns.Moved()
		return N.Spare(AIR, 2), N.Spare(CRYSTAL, 2)
	end
	local air, crystal = at(nil)
	check(air == 1 and crystal == 2, "ready: one air stays for it, the crystals are free: " .. air .. ", " .. crystal)
	eq((at(5 * 3600)), 1, "ready again in five hours: it stays all the same")
	eq((at(3 * 86400)), 2, "in three days: for sale")
	eq(choice(), "", "and none is to be made while it runs")
	c.cooldowns = nil
	held = {}
	ns.History.Bought = bought
end

-- ----------------------------------------- what is kept is not for sale
do
	inLog[8947] = true
	held = { [LEATHER] = 25 }
	ns.db.schematics, c.recipes = {}, {}
	scan({ [LEATHER] = { 19000, 400, 60, 19000 } })
	ns.HeldMoved()
	local _, q = G.Keep(LEATHER)
	local keep = G.Keep(LEATHER)
	check(q and keep > 0 and keep < 25, "a quest in the log takes some of it: " .. tostring(keep))
	local v = N.Verdict(LEATHER)
	check(v and v.kind == "sell" and has(v.text, tostring(25 - keep)), "the tooltip offers the rest alone: " .. tostring(v and v.text))
	-- To a merchant too.
	local outlet = ns.Guard.Outlet
	ns.Guard.Outlet = function() return { outlet = "merchant", merchant = 100 } end
	ns.Moved()
	v = N.Verdict(LEATHER)
	check(v and v.kind == "vendor" and has(v.text, tostring(25 - keep)), "nor is it all for a merchant: " .. tostring(v and v.text))
	ns.Guard.Outlet = outlet
	inLog, held = {}, {}
end

-- ----------------------------------- a usual price is not one on sale now
do
	local e = { id = 1, name = "x", y = 1, low = 1, slug = "tailoring", r = {} }
	local teachers, price, source, nobody = R.Teachers, ns.RecipeItems.Price, ns.PriceSource, ns.NobodySells
	R.Teachers = function() return { 90101 } end
	ns.RecipeItems.Price = function() return 12000, "auction" end
	local from, none = "pack", false
	ns.PriceSource = function() return from end
	ns.NobodySells = function() return none end
	local function way(how) for _, w in ipairs(R.Ways(e)) do if w.how == how then return w end end end
	check(way("usual") and not way("auction"), "a starting price: what it usually costs, not that one is there")
	none = true
	check(not way("usual") and not way("auction"), "and nothing once a scan found none")
	from, none = "scan", false
	check(way("auction") and not way("usual"), "one a scan saw is on sale")
	R.Teachers, ns.RecipeItems.Price, ns.PriceSource, ns.NobodySells = teachers, price, source, nobody
end

for _, e in ipairs(mock.recorded or {}) do check(false, "an error was recorded: " .. tostring(e)) end
io.write(string.format("what is put first: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
