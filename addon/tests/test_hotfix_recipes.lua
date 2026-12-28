-- Tests that a recipe's materials follow the game's: a hotfix changes them
-- with no new client, and what was kept is read again once a session, with
-- the profession window closed or, where the game answers only for the
-- open one, when it opens. Every recipe synthetic. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_hotfix_recipes.lua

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

local FLASK, ENCHANT, DUST, ODD, HALF, SAME = 990101, 990102, 990103, 990104, 990105, 990106
local HERB, OIL, SHARD = 91001, 91002, 91003
-- What the game answers now: { item made, least, most, { item, units }, … }.
local game = {
	[FLASK] = { 91100, 1, 1, { HERB, 20 }, { OIL, 6 } },
	[ENCHANT] = { nil, 1, 1, { SHARD, 2 } },
	[DUST] = { 91103, 2, 3, { HERB, 1 } },
	[HALF] = { nil, 1, 1, { HERB, 1 } }, -- the client leaves out the item made
	[SAME] = { 91106, 1, 1, { HERB, 4 } },
}
local window, open, asked = {}, false, {}
local closed = true -- the game answers with the window closed
C_TradeSkillUI.GetRecipeSchematic = function(id)
	asked[id] = (asked[id] or 0) + 1
	local g = game[id]
	if not g or not (closed or open) then return nil end
	local slots = {}
	for i = 4, #g do slots[#slots + 1] = { reagentType = 1, quantityRequired = g[i][2], reagents = { { itemID = g[i][1] } } } end
	-- (`#` of a list that begins with nil is not sure: counted by hand.)
	if not g[1] and #slots == 0 then slots[1] = { reagentType = 1, quantityRequired = g[4][2], reagents = { { itemID = g[4][1] } } } end
	return { outputItemID = g[1], quantityMin = g[2], quantityMax = g[3], reagentSlotSchematics = slots }
end
C_TradeSkillUI.GetAllRecipeIDs = function() return window end
C_TradeSkillUI.GetRecipeInfo = function(id) return { recipeID = id, name = "Recipe " .. id, learned = true } end
C_TradeSkillUI.GetRecipeCooldown = function() return 0 end

local function rec(name, out, min, max, ...) return { name = name, prof = "Alchemy", out = out, min = min, max = max, r = { ... } } end
AzerothCapitalAppData = nil
AzerothCapitalDB = { schema = 2, characters = {}, points = {}, settings = {},
	schematics = {
		[FLASK] = rec("Flask", 91100, 1, 1, { HERB, 30 }, { OIL, 10 }),
		[ODD] = rec("Odd", 91104, 1, 1, { HERB, 7 }),
		[HALF] = rec("Half", 91105, 1, 1, { HERB, 9 }),
		[SAME] = rec("Same", 91106, 1, 1, { HERB, 4 }),
	},
	effects = { [ENCHANT] = { name = "Enchant", prof = "Enchanting", r = { { SHARD, 5 } } } },
	unlearned = { [DUST] = rec("Dust", 91103, 1, 1, { HERB, 3 }) },
}
AzerothCapitalDB.schematics[FLASK].tools = { "Philosopher's Stone" }
local kept = AzerothCapitalDB.schematics[SAME].r

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
local listed = ns.Planner.listed or 0
mock.fire("PLAYER_LOGIN")
if mock.runTimers then for _ = 1, 20 do mock.runTimers() end end
local db = ns.db

-- ---------------------------------------------------- with no window open
local f = db.schematics[FLASK]
eq(f.r[1][2], 20, "the flask takes the herbs it takes now")
eq(f.r[2][2], 6, "and the oil")
eq(f.name, "Flask", "its name stays")
eq(f.tools and f.tools[1], "Philosopher's Stone", "and its tools")
eq(db.effects[ENCHANT].r[1][2], 2, "an enchantment too")
eq(db.effects[ENCHANT].out, nil, "which still makes no item")
local d = db.unlearned[DUST]
eq(d.r[1][2], 1, "a recipe not learned too")
eq(d.min .. "-" .. d.max, "2-3", "with the units it makes now")
eq(db.schematics[ODD].r[1][2], 7, "a recipe the game says nothing of stays as it was")
eq(db.schematics[HALF].r[1][2], 9, "one told in part stays as it was")
eq(db.schematics[HALF].out, 91105, "with the item it makes")
check(db.schematics[SAME].r == kept, "one that did not change is not touched")
check((ns.Planner.listed or 0) > listed, "the path and the lists are worked out again")

-- -------------------------------------------------- once in a session only
local before = asked[FLASK]
local again = ns.Planner.listed
ns.ReadRecipesAgain()
eq(asked[FLASK], before, "a recipe already read is not asked again")
eq(ns.Planner.listed, again, "and nothing is worked out again")

-- ------------------------------ a game that answers for the open window only
game[ODD] = { 91104, 1, 1, { HERB, 5 } }
closed = false
ns.ReadRecipesAgain()
eq(db.schematics[ODD].r[1][2], 7, "closed, the game says nothing")
open, window = true, { ODD, FLASK, HALF }
ns.CaptureRecipes()
eq(db.schematics[ODD].r[1][2], 5, "read when its window opens")
eq(asked[FLASK], before, "the ones read at the login are not asked again")
local odd, half = asked[ODD], asked[HALF]
ns.CaptureRecipes()
eq(asked[ODD], odd, "nor is this one, the next time the window lists it")
eq(asked[HALF], half, "nor one told in part")

-- ------------------------------------- a recipe learned now is read once
local NEW = 990107
game[NEW] = { 91107, 1, 1, { HERB, 2 } }
window = { NEW }
ns.CaptureRecipes()
eq(db.schematics[NEW].r[1][2], 2, "a new recipe is recorded")
eq(asked[NEW], 1, "and asked once")

io.write(string.format("%d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
