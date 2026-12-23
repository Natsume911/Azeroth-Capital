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
local salesBefore = ns.History.Sales
ns.History.Sales = function(item) return sells[item] end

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
	mock.player.money = 5 * GOLD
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
	check(rows[992104] and has(rows[992104].what, "Craft 1 Demo Crown, when you have 160g"), "it says the gold it asks: " .. tostring(rows[992104] and rows[992104].what))
	check(rows[992104] and H.Action(rows[992104]) == nil, "and offers no button yet")
	check(H.Best() and not H.Best().later and H.Best().cost <= mock.player.money, "the first action is one the gold pays: " .. tostring(H.Best() and H.Best().what))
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
	-- The units on sale already share the buyers.
	look()
	local alone = rows[992102].sale
	items[992012] = { 5 * GOLD, 200, 60, 5 * GOLD, { 5 * GOLD, 200 } }
	look()
	check(rows[992102] and rows[992102].sale < 0.2 and alone > 0.8, "two hundred on sale already: a poor chance: " .. tostring(rows[992102] and rows[992102].sale) .. " " .. tostring(alone))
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

C_Item.GetItemCount = countBefore
C_TradeSkillUI.GetBaseProfessionInfo = professionBefore
ns.History.Sales = salesBefore
check(#mock.recorded == 0, "no error: " .. tostring(mock.recorded[1]))
check(#mock.violations == 0, "nothing bought, posted or crafted by the addon itself")
io.write(string.format("test_firstminute: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
