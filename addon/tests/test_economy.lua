-- Economic accuracy and capital while levelling, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_economy.lua
--
-- The one valuation on a real case (a Greater Magic Wand that loses at
-- auction and less at a merchant): the profession row, the recipe's pane
-- and the tooltip say the same three numbers; the path's cost a skill
-- point; the path with gold for less than one set (no quantity, «sell
-- first»); the profession tools (made once, a step of the path, the
-- reserve); and the line that says a new version of the app is out.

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
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
local C, K, L, Q, S = ns.CraftQueue, ns.NativeCraft, ns.Leveling, ns.Queue, ns.Session
local counts = {}
C_Item.GetItemCount = function(id) return counts[id] or 0 end

-- ---------------------------------------------------------------- items
local WAND, WOOD, ESSENCE, ROD, SILVER_ROD, DUST = 11288, 4470, 10939, 6339, 6338, 10940
local WAND_SPELL, ROD_SPELL, BRACER, BRACER2 = 14807, 7795, 990001, 990002
-- name, quality, ilvl, min level, stack, what a merchant pays, class, subclass, bind
mock.itemInfo[WAND] = { "Greater Magic Wand", 2, 13, 0, 1, 205, 2, 19, 0 }
mock.itemInfo[WOOD] = { "Simple Wood", 1, 5, 0, 20, 9, 7, 5, 0 }
mock.itemInfo[ESSENCE] = { "Greater Magic Essence", 2, 15, 0, 10, 0, 7, 12, 0 }
mock.itemInfo[ROD] = { "Verga Runica d'Argento", 1, 15, 0, 1, 500, 15, 0, 0 }
mock.itemInfo[SILVER_ROD] = { "Silver Rod", 1, 15, 0, 1, 50, 7, 7, 0 }
mock.itemInfo[DUST] = { "Strange Dust", 1, 15, 0, 20, 30, 7, 12, 0 }
for _, id in ipairs({ WAND, WOOD, ESSENCE, ROD, SILVER_ROD, DUST }) do mock.cachedItems[id] = true end

local guid = UnitGUID("player")
local char = ns.Char()
char.recipes = char.recipes or {}
char.recipes[WAND_SPELL], char.recipes[ROD_SPELL], char.recipes[BRACER], char.recipes[BRACER2] = true, true, true, true
char.professions = { { name = "Enchanting", rank = 90, max = 150 } }
AzerothCapitalDB.schematics[WAND_SPELL] = { name = "Greater Magic Wand", prof = "Enchanting", out = WAND, min = 1, max = 1, r = { { WOOD, 1 }, { ESSENCE, 1 } } }
AzerothCapitalDB.schematics[ROD_SPELL] = { name = "Runed Silver Rod", prof = "Enchanting", out = ROD, min = 1, max = 1, r = { { SILVER_ROD, 1 }, { DUST, 6 } } }
-- Enchantments make no item; these two ask for the rod (as the profession
-- window says: C_TradeSkillUI.GetRecipeRequirements, read below).
AzerothCapitalDB.effects = {
	[BRACER] = { name = "Enchant Bracer - Lesser Strength", prof = "Enchanting", r = { { DUST, 2 } } },
	[BRACER2] = { name = "Enchant Bracer - Lesser Stamina", prof = "Enchanting", r = { { DUST, 2 } } },
}
-- A merchant sells Simple Wood at 41c (and the house at 60c).
AzerothCapitalDB.merchants = { ["Creature-0-1-0-1-1-1"] = { name = "Trade Supplies", at = mock.now, items = { { i = WOOD, n = 1, p = 41 } } } }

local skill, cap = 90, 150
C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Enchanting", skillLevel = skill, maxSkillLevel = cap } end
C_TradeSkillUI.GetRecipeInfo = function(id) return { recipeID = id, name = (AzerothCapitalDB.schematics[id] or AzerothCapitalDB.effects[id] or {}).name, learned = true } end

-- The app's path: the wand from 90 to 100 (orange all the way: a point a
-- craft), then the two bracer enchantments to 150, then the Expert rank.
local function path()
	return {
		name = "Enchanting", from = 90, to = 150, target = 300, at = mock.now - 600, stop = "", notes = {},
		steps = {
			{ k = "c", id = WAND_SPELL, n = "Greater Magic Wand", a = 90, b = 100, y = 100, g = 120, x = 10, c = 3210, r = 0, v = 2050, l = "known", ls = 0, li = 0, p = WAND, made = 10, kept = 0, ah = 0, ve = 10,
				m = { { ESSENCE, 10, 0, 10, 0, 2800, "auction", 0, "Greater Magic Essence" }, { WOOD, 10, 0, 10, 0, 410, "vendor", 0, "Simple Wood" } }, t = {} },
			{ k = "c", id = BRACER, n = "Enchant Bracer - Lesser Strength", a = 100, b = 125, y = 130, g = 150, x = 25, c = 7500, r = 0, v = 0, l = "known", ls = 0, li = 0, p = 0, made = 0, kept = 0, ah = 0, ve = 0,
				m = { { DUST, 50, 0, 50, 0, 7500, "auction", 0, "Strange Dust" } }, t = {} },
			{ k = "c", id = BRACER2, n = "Enchant Bracer - Lesser Stamina", a = 125, b = 150, y = 155, g = 175, x = 25, c = 7500, r = 0, v = 0, l = "known", ls = 0, li = 0, p = 0, made = 0, kept = 0, ah = 0, ve = 0,
				m = { { DUST, 50, 0, 50, 0, 7500, "auction", 0, "Strange Dust" } }, t = {} },
			{ k = "r", rank = "expert", n = "Esperto", a = 150, b = 225, lv = 20, fs = 125, how = "trainer", basis = "guides", places = {}, t = {} },
		},
		buy = { { ESSENCE, 10, 0, 2800, false, "Greater Magic Essence" }, { DUST, 100, 0, 15000, false, "Strange Dust" }, { WOOD, 10, 0, 410, true, "Simple Wood" } },
	}
end
AzerothCapitalAppData = {
	generated = mock.now - 600, market = ns.Scan.Market(), deals = {},
	-- [item] = { lowest price, market value, sales a day × 10 }
	prices = { [WAND] = { 190, 190, 30 }, [ESSENCE] = { 280, 280, 500 }, [WOOD] = { 60, 60, 100 }, [SILVER_ROD] = { 1990, 1990, 50 }, [DUST] = { 150, 150, 900 } },
	chars = { [guid] = { shopping = {}, posts = {}, crafts = {}, leveling = { enchanting = path() } } },
}
C.open = true

-- ------------------------------------------------- one valuation: the wand
do
	local v = C.Value(WAND_SPELL)
	-- At auction: 1s 90c less the 9c cut and 1s 68c of deposits expected
	-- to be lost (60 % of the merchant's 2s 5c a listing; at three sold a
	-- day two listings in three expire): 13c. A merchant pays 2s 5c.
	check(v.auction == 13 and v.merchant == 205 and v.revenue == 205 and v.outlet == "merchant", "the wand: 13c at auction, 2s 5c from a merchant, the merchant counts")
	-- Simple Wood at the merchant's 41c (cheaper than the house's 60c), the
	-- essence at the house's 2s 80c.
	check(v.reagents[1].basis == "merchant" and v.reagents[1].total == 41 and v.reagents[2].basis == "auction" and v.reagents[2].total == 280, "each reagent at the cheaper of the auction's and a merchant's price")
	check(v.cost == 321 and v.profit == -116, "costs 3s 21c, loses 1s 16c: " .. tostring(v.cost) .. " " .. tostring(v.profit))
	-- The three numbers agree with one another.
	check(v.revenue - v.cost == v.profit, "cost, what it fetches and the profit agree")
	-- It loses less at a merchant than at auction.
	check(v.auction - v.cost < v.profit, "it loses less sold to a merchant than at auction")
	-- The row says the loss in grey, and where it sells (with another
	-- profession open, the wand is no path's recipe).
	local info = C_TradeSkillUI.GetBaseProfessionInfo
	C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Tailoring", skillLevel = 90, maxSkillLevel = 150 } end
	local label = K.Label(WAND_SPELL)
	C_TradeSkillUI.GetBaseProfessionInfo = info
	check(has(label, "|cffff5c54-1s 16c|r") and has(label, "(mercante)") and not has(label, "per salire"), "the row: the loss in red, and that a merchant pays more: " .. tostring(label))
	-- The pane: the three facts in one line.
	local pane = K.DetailText(WAND_SPELL)
	check(has(pane, "Costo 3s 21c · ricavo 2s 5c (mercante) · -1s 16c a creazione"), "the pane's three facts: " .. tostring(pane))
	-- The tooltip of the wand: what it fetches, the better one first.
	check(ns.WorthLine(WAND) == "2s 5c dal mercante · 13c all'asta", "the product's tooltip, the merchant first: " .. tostring(ns.WorthLine(WAND)))
	local tt = mock.newTooltip()
	ns.TooltipLines(tt, WAND)
	check(not has(table.concat(tt.lines, "\n"), "Ricavo"), "beside the verdict, the figures wait for Shift: " .. table.concat(tt.lines, " / "))
	local shift = IsShiftKeyDown
	IsShiftKeyDown = function() return true end
	tt = mock.newTooltip()
	ns.TooltipLines(tt, WAND)
	IsShiftKeyDown = shift
	check(has(table.concat(tt.lines, "\n"), "Ricavo | 2s 5c dal mercante · 13c all'asta"), "and with Shift the tooltip shows it: " .. table.concat(tt.lines, " / "))
	check(ns.WorthLine(ESSENCE) == nil, "an item no known recipe makes: no such line")
	-- Held, the essence counts at what selling it would net (2s 80c less
	-- 14c of cut), and the tooltip says so.
	counts[ESSENCE] = 1
	local held = C.Value(WAND_SPELL)
	check(held.reagents[2].basis == "held" and held.reagents[2].total == 266 and held.profit == 205 - 41 - 266, "a reagent held: what selling it would net")
	counts[ESSENCE] = nil
end

-- --------------------------------------------- the path's cost a point
do
	-- The wand is the path's next recipe at 90: 10 crafts to 100, one point
	-- each. Ten wands: 10 × 41 + 10 × 280 = 32s 10c of reagents; a merchant
	-- pays 10 × 2s 5c = 20s 50c: 11s 60c in all, 1s 16c a point.
	K.Forget()
	local label = K.Label(WAND_SPELL)
	check(has(label, "per salire · 1s 16c a punto") and not has(label, "-"), "the path's row: the net cost of a skill point, never a bare negative number: " .. tostring(label))
	local pane = K.DetailText(WAND_SPELL)
	check(has(pane, "Costo 3s 21c · ricavo 2s 5c (mercante) · -1s 16c a creazione"), "the pane keeps one craft's three facts: " .. tostring(pane))
	check(has(pane, "Prossimo: 10 × Greater Magic Wand, da 90 a 100 · circa 1s 16c a punto, 11s 60c in tutto"), "and the next step alone, its cost a point and in all: " .. tostring(pane))
	-- The rest of the rank before the first purchase (the wand's 11s 60c
	-- and the bracers' 75s each: the path's own figures, no prices for an
	-- enchantment's product) against the gold, and the rest of the path:
	-- one horizon at a time, the longer ones with Shift.
	check(not has(pane, "servono circa") and not has(pane, "Fino a 300"), "without Shift, neither the rank's cost nor the path to 300: " .. tostring(pane))
	IsShiftKeyDown = function() return true end
	local deeper = K.DetailText(WAND_SPELL)
	IsShiftKeyDown = function() return false end
	check(has(deeper, "Da 90 a 150 servono circa 1g 61s; hai 31g 20s.") and has(deeper, "Fino a 150: 60 creazioni.|r"), "with Shift, the cost to the rank's cap and the gold, and the crafts to where the path ends: " .. tostring(deeper))
	-- The cost a point agrees with one craft's loss (orange: a point a craft).
	local step = K.Info(WAND_SPELL).step
	local c = K.PathCost(step)
	check(c.live and c.crafts == 10 and c.points == 10 and c.total == 1160 and c.point == 116, "per point = what the crafts lose over the points they give")
	check(c.point == -C.Value(WAND_SPELL).profit, "an orange recipe: the cost a point is one craft's loss")
	-- A stretch the addon cannot price now: the path's own figures.
	local rows = L.Rows(AzerothCapitalAppData.chars[guid].leveling.enchanting, 90, 150)
	local bracer = L.RowCost(rows[2])
	check(not bracer.live and bracer.total == 7500 and bracer.point == 300, "an enchantment's stretch: the path's net cost, 3s a point")
	-- With Shift, the pane adds what else the path weighed for the stretch,
	-- in two lines at most.
	local enchanting = AzerothCapitalAppData.chars[guid].leveling.enchanting
	enchanting.steps[1].t = { "Da 90 a 100: circa 10 creazioni (10 punti).", "Alternative considerate: Enchant Bracer - Lesser Strength +3s. Non usabili qui: Runed Copper Rod (tempo di ricarica lungo)." }
	check(not has(K.DetailText(WAND_SPELL), "Alternative considerate"), "not without Shift")
	IsShiftKeyDown = function() return true end
	local shifted = K.DetailText(WAND_SPELL)
	check(has(shifted, "Alternative considerate: Enchant Bracer - Lesser Strength +3s.|r\n") and has(shifted, "Non usabili qui: Runed Copper Rod (tempo di ricarica lungo).|r"), "with Shift, two lines: " .. tostring(shifted))
	IsShiftKeyDown = function() return false end
	enchanting.steps[1].t = {}
	-- In English.
	ns.SetLanguage("en")
	local pane = K.DetailText(WAND_SPELL)
	IsShiftKeyDown = function() return true end
	local deeper = K.DetailText(WAND_SPELL)
	IsShiftKeyDown = function() return false end
	check(has(pane, "Next: 10 × Greater Magic Wand, 90 to 100 · about 1s 16c a point, 11s 60c in all") and has(deeper, "90 to 150 needs about 1g 61s; you have 31g 20s."), "the pane in English: " .. tostring(pane))
	ns.SetLanguage("it")
end

-- ------------------------------- the path's next recipe is still to learn
do
	-- After the trainer the next step is an enchantment not known yet, which
	-- the trainer should teach (no window read): the row, the pane and the
	-- key say to learn it first.
	local BOOTS = 990003
	AzerothCapitalDB.effects[BOOTS] = { name = "Enchant Boots - Minor Agility", prof = "Enchanting", r = { { DUST, 2 } } }
	local p = path()
	p.steps[1] = { k = "c", id = BOOTS, n = "Enchant Boots - Minor Agility", a = 90, b = 100, y = 100, g = 120, x = 10, c = 3000, r = 0, v = 0, l = "trainer_estimated", ls = 100, li = 0, p = 0,
		made = 0, kept = 0, ah = 0, ve = 0, m = { { DUST, 20, 0, 20, 0, 3000, "auction", 0, "Strange Dust" } }, t = {} }
	AzerothCapitalAppData.chars[guid].leveling.enchanting = p
	K.Forget()
	check(has(K.Label(BOOTS), "per salire · impara"), "the recipe's row: to level, learn it: " .. tostring(K.Label(BOOTS)))
	local first = "Per salire: prima impara Enchant Boots - Minor Agility dall'istruttore (da abilità 100, stima), poi 10 creazioni fino a 100."
	check(has(K.DetailText(BOOTS), first), "its pane: " .. tostring(K.DetailText(BOOTS)))
	check(has(K.DetailText(WAND_SPELL), first) and not has(K.DetailText(WAND_SPELL), "Da 90 a 150 servono circa"), "and any recipe's pane, the rank's cost waiting for Shift: " .. tostring(K.DetailText(WAND_SPELL)))
	IsShiftKeyDown = function() return true end
	check(has(K.DetailText(WAND_SPELL), "Da 90 a 150 servono circa"), "with Shift, the rest of the rank: " .. tostring(K.DetailText(WAND_SPELL)))
	IsShiftKeyDown = function() return false end
	check(K.Want(BOOTS) == nil, "no count is written for a recipe still to learn")
	-- The Next step key at the profession window says it; nothing is picked,
	-- the game's list shows only the recipes learned.
	local picked
	ProfessionsFrame = { IsShown = function() return true end, CraftingPage = { SelectRecipe = function(_, info) picked = info.recipeID end } }
	mock.printed = {}
	check(K.Next() == "learn" and picked == nil, "the key: to learn, nothing picked in the list")
	check(has(mock.printed[#mock.printed], first), "and said in the chat: " .. tostring(mock.printed[#mock.printed]))
	ns.SetLanguage("en")
	check(has(K.DetailText(BOOTS), "To level: first learn Enchant Boots - Minor Agility at the trainer (from skill 100, estimate), then 10 crafts to 100.") and has(K.Label(BOOTS), "to level · learn"),
		"in English: " .. tostring(K.DetailText(BOOTS)))
	ns.SetLanguage("it")
	ProfessionsFrame = nil
	AzerothCapitalAppData.chars[guid].leveling.enchanting = path()
	AzerothCapitalDB.effects[BOOTS] = nil
	K.Forget()
end

-- ------------------------------------------- gold for less than one set
do
	-- 1s 71c, and the session started with them: a quarter is kept back
	-- (43c), 1s 28c can be spent; one wand lacks 3s 21c of reagents.
	mock.player.money = 171
	S.startMoney = 171
	counts[WAND] = 7
	K.Forget()
	local sets = ns.Sets.Compute()
	check(sets.reserve == 43 and sets.left == 128, "the reserve: a quarter of the gold the session started with")
	local pane = K.DetailText(WAND_SPELL)
	-- Seven wands held: a merchant pays 14s 35c for them; at three sold a
	-- day the house would ask more in deposits than it brings: not named.
	check(has(pane, "Capitale insufficiente: una creazione chiede 3s 21c, puoi spenderne 1s 28c (43c restano da parte): ne mancano 1s 93c. Vendi prima 7 Greater Magic Wand (circa 14s 35c dal mercante)."),
		"the pane says what is missing, then what to sell first, and where it pays more: " .. tostring(pane))
	-- A hundred sold a day: 12s 67c less 3s 58c of deposits, 9s 9c.
	local wand = AzerothCapitalAppData.prices[WAND]
	wand[3] = 1000
	ns.Touch()
	K.Forget()
	check(has(K.DetailText(WAND_SPELL), "(circa 14s 35c dal mercante, 9s 9c all'asta)"), "both, the better first: " .. tostring(K.DetailText(WAND_SPELL)))
	wand[3] = 30
	ns.Touch()
	K.Forget()
	-- The plan's purchases take gold too: the line says how much.
	local held = L.Capital(K.Info(WAND_SPELL).step.row, K.Info(WAND_SPELL).step.path, nil, { money = 171, base = 171, share = 0.25, spendable = 128, left = 28 })
	check(held and held.spent == 100 and has(held.text, "puoi spenderne 28c (43c di riserva, 1s per la spesa del piano): ne mancano 2s 93c. Vendi prima 7 Greater Magic Wand"),
		"the reserve and the plan's shopping, each said: " .. tostring(held and held.text))
	-- Something in the bags fetches more than the wands: it comes first,
	-- and alone, since it covers what is missing.
	local SHARD = 11178
	mock.itemInfo[SHARD] = { "Large Radiant Shard", 2, 45, 0, 20, 1000, 7, 12, 0 }
	mock.cachedItems[SHARD] = true
	AzerothCapitalAppData.prices[SHARD] = { 18950, 18950, 30 }
	table.insert(mock.containers[0], { itemID = SHARD, stackCount = 2 })
	counts[SHARD] = 2
	mock.fire("BAG_UPDATE_DELAYED")
	local shard = L.Capital(K.Info(WAND_SPELL).step.row, K.Info(WAND_SPELL).step.path)
	check(shard and shard.sell and #shard.sell.lines == 1 and shard.sell.lines[1].i == SHARD and shard.sell.covers and has(shard.text, "ne mancano 1s 93c. Vendi prima 2 Large Radiant Shard (circa "),
		"what the bags hold that fetches the most, first: " .. tostring(shard and shard.text))
	table.remove(mock.containers[0])
	counts[SHARD], AzerothCapitalAppData.prices[SHARD] = nil, nil
	-- One wand, and less gold: selling it does not pay the craft, and the
	-- line says so. (Kept aside: a quarter of the gold there is now, not of
	-- what the session began with.)
	counts[WAND], mock.player.money = 1, 50
	local few = L.Capital(K.Info(WAND_SPELL).step.row, K.Info(WAND_SPELL).step.path)
	check(few and few.verdict == "short" and few.sell and not few.sell.covers and has(few.text, "puoi spenderne 37c (13c restano da parte): ne mancano 2s 84c. Vendere 1 Greater Magic Wand (circa 2s 5c dal mercante") and has(few.text, ") non basta"),
		"a sale that does not cover what is missing: " .. tostring(few and few.text))
	counts[WAND], mock.player.money = 7, 171
	-- No quantity: the bags hold no reagents, nothing is offered to buy.
	mock.craftable = mock.craftable or {}
	local cap = L.Capital(K.Info(WAND_SPELL).step.row, K.Info(WAND_SPELL).step.path)
	check(cap.short and cap.need == 321 and cap.spendable == 128 and cap.money == 171, "one craft's missing set against the gold less the reserve")
	-- The path's materials on the Buy list: none offered, the line instead.
	L.SendToBuy(AzerothCapitalAppData.chars[guid].leveling.enchanting, "enchanting", L.Rows(AzerothCapitalAppData.chars[guid].leveling.enchanting, 90, 150))
	check(#L.BuyLines(Q.BoughtSince) > 0, "the path's lines were sent")
	local list, built = Q.BuyList()
	local essence = false
	for _, e in ipairs(list) do if e.i == ESSENCE or e.i == DUST then essence = true end end
	check(not essence and has(built.pathNote, "ne mancano 1s 93c. Vendi prima 7 Greater Magic Wand"), "no path purchase below the reserve, and the chips' strip says why: " .. tostring(built.pathNote))
	check(#ns.NativeAuction.Lines() == 0, "no chip to click")
	-- The Next step: no materials to buy, the line instead.
	local n, text = L.ShoppingLeft()
	check(n == 0 and has(text, "Capitale insufficiente"), "the Next step counts no path purchase")
	local capital
	for _, t in ipairs(S.Tasks()) do if t.key == "capital" then capital = t end end
	check(capital and has(capital.title, "Vendi prima 7 Greater Magic Wand") and S.ButtonFor(capital).kind == "none", "the Next step says it, with no button that buys")
	-- Nothing held to sell: the amounts instead.
	counts[WAND] = nil
	cap = L.Capital(K.Info(WAND_SPELL).step.row, K.Info(WAND_SPELL).step.path)
	check(cap.short and cap.text == "Capitale insufficiente: una creazione chiede 3s 21c, puoi spenderne 1s 28c (43c restano da parte): ne mancano 1s 93c", "nothing to sell: what one craft asks, what can be spent and what is missing: " .. tostring(cap.text))
	check(cap.missing == 193 and cap.verdict == "short" and cap.to_have == 428, "the capital rule's figures: " .. tostring(cap.missing) .. " " .. tostring(cap.to_have))
	-- Without the app (the addon alone): the same, from the character's
	-- gold and the addon's own rule.
	local saved = AzerothCapitalAppData
	AzerothCapitalAppData = nil
	-- (Prices from a scan of this house.)
	AzerothCapitalDB.scan = { at = mock.now - 60, market = ns.Scan.Market(), listings = 2, items = { [ESSENCE] = { 280, 50, 5, 280, { 280, 50 } }, [WAND] = { 190, 10, 2, 190, { 190, 10 } } } }
	local own = path()
	local alone = L.Capital(L.Rows(own, 90, 150)[1], own)
	check(alone and alone.short and alone.need == 321 and alone.reserve == 43 and alone.money == 171 and has(alone.text, "Capitale insufficiente"), "addon alone: the character's gold, a quarter of the session's start kept back")
	AzerothCapitalAppData, AzerothCapitalDB.scan = saved, nil
	-- Gold enough: the path's purchases come, the rank's cost first said.
	mock.player.money, S.startMoney = 312045, 312045
	K.Forget()
	list, built = Q.BuyList()
	essence = false
	for _, e in ipairs(list) do if e.i == ESSENCE then essence = true end end
	check(essence and has(built.pathNote, "Per salire da 90 a 150 servono circa 1g 61s; hai 31g 20s"), "with the gold: the purchases, and the rank's cost before the first: " .. tostring(built.pathNote))
	L.ClearBuy()
end

-- ------------------------- the path's next craft, an essence it splits
do
	-- A Lesser Magic Wand: Simple Wood and one Lesser Magic Essence (1s
	-- 50c). A Greater (2s 80c) split counts for less (two Lesser left
	-- over), but is more gold at once: with 2s 25c to spend, the Lesser as
	-- it is pays the craft, and the path says nothing is short.
	local LWAND, LWAND_SPELL, LESSER = 11287, 990003, 10938
	mock.itemInfo[LESSER] = { "Lesser Magic Essence", 2, 10, 0, 10, 0, 7, 12, 0 }
	mock.itemInfo[LWAND] = { "Lesser Magic Wand", 2, 8, 0, 1, 100, 2, 19, 0 }
	mock.cachedItems[LESSER], mock.cachedItems[LWAND] = true, true
	AzerothCapitalDB.schematics[LWAND_SPELL] = { name = "Lesser Magic Wand", prof = "Enchanting", out = LWAND, min = 1, max = 1, r = { { WOOD, 1 }, { LESSER, 1 } } }
	AzerothCapitalAppData.prices[LESSER], AzerothCapitalAppData.prices[LWAND] = { 150, 150, 500 }, { 300, 300, 30 }
	K.Forget()
	local v = C.Value(LWAND_SPELL)
	check(v and v.reagents[2].convert and v.reagents[2].convert.cost == 280, "the craft's Lesser counts as a Greater split")
	local row = { kind = "c", step = { id = LWAND_SPELL }, name = "Lesser Magic Wand" }
	local cap = L.Capital(row, { steps = {} }, nil, { money = 300, base = 300, share = 0.25, spendable = 225, left = 225 })
	check(cap and not cap.short and cap.need == 191, "2s 25c to spend: the Lesser as it is, 1s 91c with the wood, nothing short: " .. tostring(cap and cap.need) .. " " .. tostring(cap and cap.text))
	-- Gold for the Greater: its gold, as before.
	cap = L.Capital(row, { steps = {} }, nil, { money = 1000, base = 1000, share = 0.25, spendable = 750, left = 750 })
	check(cap and not cap.short and cap.need == 321, "gold enough: the Greater split: " .. tostring(cap and cap.need))
	AzerothCapitalDB.schematics[LWAND_SPELL], AzerothCapitalAppData.prices[LESSER], AzerothCapitalAppData.prices[LWAND] = nil, nil, nil
	K.Forget()
end

-- ----------------------------------------------------------------- tools
do
	-- What the profession window tells: the bracers ask for the rod.
	C_TradeSkillUI.GetRecipeRequirements = function(id)
		if id == BRACER or id == BRACER2 then return { { name = "Verga Runica d'Argento", met = false, type = 2 }, { name = "Anvil", met = true, type = 1 } } end
		return {}
	end
	local tools = C.ReadTools(BRACER)
	check(#tools == 1 and tools[1] == ROD, "a tool the window names is read: " .. tostring(tools[1]))
	AzerothCapitalDB.effects[BRACER].tools = tools
	AzerothCapitalDB.effects[BRACER2].tools = C.ReadTools(BRACER2)
	check(C.IsTool(ROD) and C.IsTool(6218) and C.IsTool(9149) and not C.IsTool(WAND), "the profession tools are known")

	-- The rod's recipe: no profit, made once; its cost is the reagents.
	K.Forget()
	local label = K.Label(ROD_SPELL)
	check(label == "|cffd9b866Strumento|r", "the rod's row: a tool, no profit, a short word so the rod's name shows: " .. tostring(label))
	local pane = K.DetailText(ROD_SPELL)
	check(has(pane, "Strumento: resta nelle borse, serve per 2 ricette (Enchant Bracer - Lesser Stamina, Enchant Bracer - Lesser Strength). Costo 28s 90c"), "the rod's pane: what it serves and what it costs: " .. tostring(pane))
	-- A recipe that asks for the rod says so.
	check(has(K.Label(BRACER), "serve Verga Runica d'Argento"), "a recipe that needs the rod says so on its row: " .. tostring(K.Label(BRACER)))

	-- The path needs the rod after the wand: one step, once, apart from
	-- the cost a point.
	local p = AzerothCapitalAppData.chars[guid].leveling.enchanting
	local rows = L.Rows(p, 90, 150)
	local kinds = {}
	for _, r in ipairs(rows) do kinds[#kinds + 1] = r.kind end
	check(table.concat(kinds, ",") == "c,t,c,c,r", "the rod comes once, before the first step that needs it: " .. table.concat(kinds, ","))
	local rod = rows[2]
	check(rod.tool == ROD and rod.spell == ROD_SPELL and rod.cost == 2890 and rod.how == "make", "made with its recipe: 28s 90c")
	check(L.RowCost(rows[3]).point == 300 and L.RowCost(rows[4]).point == 300, "the cost a point of the steps that need it leaves the rod out")
	local total = L.ToNext(rows, 90)
	check(total.total == 1160 + 7500 + 7500 + 2890 and #total.tools == 1, "the rank's cost counts the rod once")
	check(has(L.ToNextText(rows, 90), "(con Verga Runica d'Argento 28s 90c una tantum)"), "and says it: " .. L.ToNextText(rows, 90))
	-- The rod's reagents go on the path's shopping list, once.
	local auction = L.Shopping(p, L.Rows(p, 100, 150), 0)
	local silver
	for _, e in ipairs(auction) do if e.i == SILVER_ROD then silver = e end end
	check(silver and silver.n == 1, "the rod's reagents on the path's list")

	-- At 100, the rod is the next step: the reserve case. 30s, the session
	-- started with them: 7s 50c kept back, 22s 50c to spend; the rod's set
	-- costs 28s 90c. Said, with what would be left, not hidden.
	skill = 100
	char.professions[1].rank = 100
	mock.player.money, S.startMoney = 3000, 3000
	K.Forget()
	local step = K.Info(ROD_SPELL).step
	check(step and step.tool == ROD and K.Want(ROD_SPELL) == 1, "the rod's recipe is the path's next step: one craft")
	pane = K.DetailText(ROD_SPELL)
	check(has(pane, "Per salire: prima Verga Runica d'Argento, una volta sola."), "the pane says the step: " .. tostring(pane))
	check(has(pane, "Verga Runica d'Argento costa 28s 90c, sotto la riserva: con 30s ti restano 1s 10c"), "under the reserve: what is left, the player decides: " .. tostring(pane))
	counts[WAND] = 7
	K.Forget()
	pane = K.DetailText(ROD_SPELL)
	check(has(pane, "Oppure vendi prima 7 Greater Magic Wand"), "and what could be sold first: " .. tostring(pane))
	counts[WAND] = nil

	-- The rod held (bags or bank): no step, the recipe says so.
	counts[ROD] = 1
	K.Forget()
	kinds = {}
	for _, r in ipairs(L.Rows(p, 90, 150)) do kinds[#kinds + 1] = r.kind end
	check(table.concat(kinds, ",") == "c,c,c,r", "a tool held is no step: " .. table.concat(kinds, ","))
	check(has(K.DetailText(ROD_SPELL), "Ce l'hai già: resta nelle borse, serve per 2 ricette"), "the rod's pane says it is held: " .. tostring(K.DetailText(ROD_SPELL)))
	check(not has(K.Label(BRACER), "serve"), "a recipe whose tool is held says nothing of it")
	counts[ROD] = nil
	skill, char.professions[1].rank = 90, 90
	mock.player.money, S.startMoney = 312045, 312045
	C_TradeSkillUI.GetRecipeRequirements = nil
end

-- ----------------------------------------------- a new version of the app
do
	check(S.UpdateLine() == nil, "no update known: no line")
	local function feed()
		local out = {}
		for _, e in ipairs(ns.News.Items()) do out[#out + 1] = e.text end
		return table.concat(out, "\n")
	end
	mock.printed = {}
	mock.fire("PLAYER_LOGIN")
	local said = table.concat(mock.printed, "\n")
	check(not has(said, "È uscita") and not has(feed(), "È uscita"), "nothing at login when there is no update")
	local tt = mock.newTooltip()
	ns.MinimapButton.Tooltip(tt)
	check(not has(table.concat(tt.lines, "\n"), "È uscita"), "nor in the minimap button's tooltip")

	AzerothCapitalAppData.update = { v = "0.9.2", cur = "0.9.1" }
	check(S.UpdateLine() == "È uscita Azeroth Capital 0.9.2 (hai la 0.9.1): aggiornala dall'app.", "the line: " .. tostring(S.UpdateLine()))
	mock.printed = {}
	mock.fire("PLAYER_LOGIN")
	said = table.concat(mock.printed, "\n")
	-- In the news feed now; the chat says only that there is news.
	check(has(feed(), "È uscita Azeroth Capital 0.9.2 (hai la 0.9.1): aggiornala dall'app.") and not has(said, "È uscita") and #mock.printed == 1, "one more item in the news at login: " .. said)
	tt = mock.newTooltip()
	ns.MinimapButton.Tooltip(tt)
	check(has(table.concat(tt.lines, "\n"), "È uscita Azeroth Capital 0.9.2 (hai la 0.9.1): aggiornala dall'app."), "the same line in the minimap button's tooltip")
	ns.SetLanguage("en")
	check(S.UpdateLine() == "Azeroth Capital 0.9.2 is out (you have 0.9.1): update it from the app.", "in English: " .. tostring(S.UpdateLine()))
	ns.SetLanguage("it")
	AzerothCapitalAppData.update = { v = "<b>", cur = "0.9.1" }
	check(S.UpdateLine() == nil, "only version numbers are said")
	AzerothCapitalAppData.update = nil
end

-- ------------------------------------- a row with no overlap, a pane at the foot
do
	-- The game's row: 400 wide, its name 300, the craftable count " [16] "
	-- 30 after it, the skill-up arrow 16 before it.
	local row = mock.widget()
	function row:GetWidth() return 400 end
	row.Label = mock.widget()
	row.Label.w = 300
	function row.Label:GetWidth() return self.w end
	function row.Label:SetWidth(w) self.w = w end
	row.Count = mock.widget()
	function row.Count:GetStringWidth() return 30 end
	row.SkillUps = mock.widget()
	function row.SkillUps:GetWidth() return 16 end
	K.PaintRow(row, mock.recipeNode(WAND_SPELL))
	local label = K.Added(row).label
	function label:GetStringWidth() return 150 end
	K.PaintRow(row, mock.recipeNode(WAND_SPELL))
	check(row.Label.w == 400 - 150 - 30 - 16 - 22, "the name is cut so that it, the game's count and the label fit: " .. row.Label.w)
	-- A shorter label on the same row: the name grows back, never over what
	-- the game gave it.
	function label:GetStringWidth() return 80 end
	K.PaintRow(row, mock.recipeNode(WAND_SPELL))
	check(row.Label.w == 400 - 80 - 30 - 16 - 22, "a shorter label gives the name its room back: " .. row.Label.w)
	function label:GetStringWidth() return 10 end
	K.PaintRow(row, mock.recipeNode(WAND_SPELL))
	check(row.Label.w == 300, "at most the game's own width: " .. row.Label.w)
	function label:GetStringWidth() return 150 end
	K.PaintRow(row, mock.recipeNode(WAND_SPELL))
	K.PaintRow(row, { recipeInfo = {} })
	check(row.Label.w == 300, "no label any more: the name whole again: " .. row.Label.w)
	-- The game set the row up again for a shorter name: that one counts.
	K.PaintRow(row, mock.recipeNode(WAND_SPELL))
	row.Label.w = 90
	K.PaintRow(row, mock.recipeNode(WAND_SPELL))
	check(row.Label.w == 90, "a shorter name is left as it is: " .. row.Label.w)
	-- A locked recipe: the label stands left of the game's lock.
	row.Label.w = 300
	row.LockedIcon = mock.widget()
	function row.LockedIcon:GetWidth() return 20 end
	K.PaintRow(row, mock.recipeNode(WAND_SPELL))
	check(row.Label.w == 400 - 150 - 30 - 16 - 20 - 22, "and the lock's room too: " .. row.Label.w)
	-- The recipe's pane: its lines at the foot, above the game's track box.
	local form = mock.widget()
	local anchors = {}
	form.CreateFontString = function()
		local f = mock.widget()
		function f:SetPoint(a, _, b, x, y) anchors[#anchors + 1] = table.concat({ a, b, x, y }, " ") end
		return f
	end
	K.Detail({ SchematicForm = form }, WAND_SPELL)
	check(anchors[1] == "BOTTOMLEFT BOTTOMLEFT 22 46" and anchors[2] == "BOTTOMRIGHT BOTTOMRIGHT -22 46", "the pane's lines stand at its foot, not over the recipe's name: " .. table.concat(anchors, " / "))
end

-- ------------------------------ the path's purchases reach the strip by default
do
	-- Opening the auction house puts the path's materials on the buy list,
	-- so the strip over the search shows them.
	-- (The login above read the simulated client's professions again.)
	local professions = ns.Char().professions
	ns.Char().professions = { { name = "Enchanting", rank = 90, max = 150 } }
	L.ClearBuy()
	check(L.Sent() == nil, "nothing sent yet")
	local ah = mock.installBlizzardFrames()
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	check(L.Sent() == "enchanting", "opening the auction house sends the path's purchases: " .. tostring(L.Sent()))
	local lines = ns.NativeAuction.Lines()
	local dust, essence
	for _, e in ipairs(lines) do
		if e.i == DUST then dust = e end
		if e.i == ESSENCE then essence = e end
	end
	-- The next step alone (the wand, 90 to 100): its essences, ten; the
	-- later bracers' Strange Dust waits for its own step.
	check(essence ~= nil and essence.need == 10 and dust == nil, "and the strip lists the next step's Greater Magic Essence, not the later steps' Strange Dust")
	check(ns.NativeAuction.why == "Prossimo: 10 × Greater Magic Wand, da 90 a 100", "the strip's line: the next step alone: " .. tostring(ns.NativeAuction.why))
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	L.ClearBuy()
	ns.Char().professions = professions
end

-- ------------------------------------------------ the trainer's window
do
	-- A trainer lists the wand (it makes an item), a bracer enchantment
	-- (no item: matched by name), one already known and a line of no
	-- recipe the profession window listed.
	local services = {
		{ "Greater Magic Wand", "available", 90, 2250, "|cffffffff|Hitem:" .. WAND .. "::::|h[Greater Magic Wand]|h|r" },
		{ "Enchant Bracer - Lesser Strength", "available", 100, 2250, nil },
		{ "Runed Silver Rod", "used", 85, 0, "|cffffffff|Hitem:" .. ROD .. "::::|h[Runed Silver Rod]|h|r" },
		{ "Enchant Boots - Unknown", "unavailable", 160, 4000, nil },
		-- The rank the window offers, on a line of its own.
		{ "Incantatore Esperto", "unavailable", 125, 5000, nil },
	}
	GetTrainerServiceStepIndex = function() return 5 end
	GetNumTrainerServices = function() return #services end
	GetTrainerServiceInfo = function(i) return services[i][1], services[i][2], nil, 0 end
	GetTrainerServiceSkillReq = function(i) return "Enchanting", services[i][3], true end
	GetTrainerServiceCost = function(i) return services[i][4], true end
	GetTrainerServiceItemLink = function(i) return services[i][5] end
	IsTradeskillTrainer = function() return true end
	-- (The login above read the simulated client's professions again.)
	local saved = ns.Char().professions
	ns.Char().professions = { { name = "Enchanting", rank = 90, max = 150 } }
	mock.fire("TRAINER_SHOW")
	check(K.TrainerSpell(1) == WAND_SPELL and K.TrainerSpell(2) == BRACER, "a line is the recipe that makes its item, else the one of its name")
	check(K.TrainerSpell(3) == nil and K.TrainerSpell(4) == nil, "nothing for a recipe known already, nor for one the profession window never listed")
	-- The rank line, noted with the cap it lifts: what the rank costs.
	local rankLine = AzerothCapitalDB.trainers.enchanting.lines["Incantatore Esperto"]
	check(rankLine and rankLine.rk == 150 and rankLine.c == 5000, "the window's rank, noted with the cap it lifts")
	check(ns.Trainer.RankFee("enchanting", { key = "expert", cap = 225, level = 20, from = 125 }, 150) == 5000, "what the Expert rank costs at the trainer")
	GetTrainerServiceStepIndex = nil
	-- The wand: the path's first stretch, and what one craft loses.
	local wand = K.TrainerLabel(1)
	check(has(wand, "nel percorso") and has(wand, "-1s 16c") and has(wand, "(mercante)"), "the wand's row: on the path, the loss and where it sells: " .. tostring(wand))
	local lines = table.concat(K.TrainerLines(1), "\n")
	check(has(lines, "Costo 3s 21c · ricavo 2s 5c (mercante) · -1s 16c a creazione"), "its tooltip: one craft's three facts: " .. lines)
	check(has(lines, "1 Simple Wood 41c") and has(lines, "1 Greater Magic Essence 2s 80c"), "and each material with what it costs: " .. lines)
	check(has(lines, "Nel tuo percorso: 10 creazioni da 90 a 100 · circa 1s 16c a punto"), "and where the path uses it: " .. lines)
	-- The enchantment makes no item: what its materials cost.
	local bracer = K.TrainerLabel(2)
	check(has(bracer, "nel percorso") and has(bracer, "materiali 3s"), "an enchantment's row: on the path, what its materials cost: " .. tostring(bracer))
	lines = table.concat(K.TrainerLines(2), "\n")
	check(has(lines, "Materiali: 3s a creazione") and has(lines, "2 Strange Dust 3s") and has(lines, "Nel tuo percorso: 25 creazioni da 100 a 125"), "its tooltip: the materials and the path's stretch: " .. lines)
	-- A recipe that earns, off the path: how many crafts pay for learning it.
	AzerothCapitalAppData.prices[WAND] = { 900, 900, 30 }
	K.Forget()
	-- (No path at all: without the app's, the addon would plan its own.)
	local pathOf = L.Path
	L.Path = function() return nil end
	mock.fire("TRAINER_SHOW")
	lines = table.concat(K.TrainerLines(1), "\n")
	check(not has(K.TrainerLabel(1), "nel percorso") and has(lines, "Impararla costa 22s 50c: si ripaga in"), "off the path, a recipe that earns says when learning it pays back: " .. lines)
	AzerothCapitalAppData.prices[WAND] = { 190, 190, 30 }
	L.Path = pathOf
	mock.fire("TRAINER_SHOW")
	-- The game's row gets the label; the tooltip gets the lines.
	local row = mock.widget()
	check(K.PaintTrainerRow(row, { data = { skillIndex = 2 } }) and K.Added(row).label:GetText() == K.TrainerLabel(2), "the label is written on the game's row")
	check(K.PaintTrainerRow(row, { skillIndex = 3 }) == nil and not K.Added(row).label:IsShown(), "a reused row of a known recipe loses it")
	local tt = mock.newTooltip()
	check(K.TrainerTooltip(tt, 2) and has(table.concat(tt.lines, "\n"), "2 Strange Dust 3s"), "the tooltip gets the lines")
	-- A class trainer: nothing.
	IsTradeskillTrainer = function() return false end
	check(K.TrainerLabel(1) == nil and K.TrainerLines(1) == nil, "a class trainer's window gets nothing")
	IsTradeskillTrainer = nil
	ns.Char().professions = saved
end

-- ------------------------------------------- as many as each still pays
do
	-- One herb each, five held: those pay (what is held counts at what it
	-- would net on sale), the next ones are bought for at a loss.
	local HERB, FLASK, SPELL = 990101, 990102, 990103
	local H, app = ns.Home, AzerothCapitalAppData
	AzerothCapitalAppData = nil
	mock.itemInfo[HERB] = { "Plain Herb", 1, 10, 0, 20, 0, 7, 9, 0 }
	mock.itemInfo[FLASK] = { "Plain Flask", 1, 10, 0, 20, 0, 7, 8, 0 }
	mock.cachedItems[HERB], mock.cachedItems[FLASK] = true, true
	AzerothCapitalDB.schematics[SPELL] = { name = "Plain Flask", prof = "Enchanting", out = FLASK, min = 1, max = 1, r = { { HERB, 1 } } }
	ns.Char().recipes[SPELL] = true
	local function market(herb, held)
		AzerothCapitalDB.scan = { at = mock.now - 60, market = ns.Scan.Market(), listings = 10, items = { [HERB] = { herb, 4000, 100, herb }, [FLASK] = { 100000, 900, 300, 100000 } } }
		counts = { [HERB] = held }
		mock.now = mock.now + 30
		ns.Touch()
		ns.Moved()
		ns.HeldMoved()
		return C.Value(SPELL)
	end
	local function gain(n) return C.Value(SPELL, {}, n).profit end
	local v = market(97000, 5)
	check(v and v.profit > 0 and gain(5) > gain(4) and gain(6) < gain(5), "five pay, the sixth does not: " .. tostring(v and v.profit) .. " " .. tostring(gain(5)) .. " " .. tostring(gain(6)))
	check(H.Pays(v, 20) == 5 and H.Pays(v, 6) == 5, "of twenty, the five that pay: " .. H.Pays(v, 20))
	check(H.Pays(v, 5) == 5 and H.Pays(v, 3) == 3 and H.Pays(v, 1) == 1, "never more than asked")
	v = market(50000, 5)
	check(H.Pays(v, 20) == 20, "bought for, they pay too: all of them")
	v = market(97000, 0)
	check(v.profit < 0 and H.Pays(v, 20) == 20, "one that pays nothing is not its business")
	-- Whatever it makes at a time, holds, sells a day and a merchant pays:
	-- no other count brings more (the deposits lost level off: the gain can
	-- go up, down and up again).
	local ask, tried, off, moved = ns.Guard.Ask, 0, {}, 0
	for _, yield in ipairs({ { 1, 1 }, { 1, 2 }, { 2, 3 } }) do
		for _, merchant in ipairs({ 0, 20000, 55000 }) do
			for _, sold in ipairs({ 6, 60, 400 }) do
				for _, held in ipairs({ 0, 5, 13 }) do
					for _, herb in ipairs({ 50000, 88000, 130000 }) do
						ns.Guard.Ask = function(id, ctx) local x, y, d, from = ask(id, ctx) return x, y, id == FLASK and sold or d, from end
						mock.itemInfo[FLASK][6] = merchant
						local sch = AzerothCapitalDB.schematics[SPELL]
						sch.min, sch.max = yield[1], yield[2]
						v = market(herb, held)
						local n = v.profit > 0 and v.outlet == "auction" and H.Pays(v, 20)
						if n then
							tried = tried + 1
							if n < 20 then moved = moved + 1 end
							local mine, best, at = gain(n), 0, 0
							for k = 1, 20 do if gain(k) > best then best, at = gain(k), k end end
							if best > mine * 1.01 + 5 then off[#off + 1] = string.format("%d-%d, merchant %d, %d a day, %d held, herb %d: %d brings %d, %d brings %d", yield[1], yield[2], merchant, sold, held, herb, n, mine, at, best) end
						end
					end
				end
			end
		end
	end
	check(tried > 60 and moved > 10 and #off == 0, "the best count of each: " .. tried .. " tried, " .. moved .. " short of all, wrong: " .. table.concat(off, "; "))
	ns.Guard.Ask, mock.itemInfo[FLASK][6] = ask, 0
	AzerothCapitalDB.scan, AzerothCapitalAppData = nil, app
	AzerothCapitalDB.schematics[SPELL], ns.Char().recipes[SPELL] = nil, nil
end

io.write(string.format("economy tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
