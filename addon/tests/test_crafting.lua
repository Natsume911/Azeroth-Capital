-- Tests of the Recipes-and-profit list beside the profession window
-- (Crafting.lua), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_crafting.lua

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
-- This file tests the optional Profession panel: the panels are turned on (they are off by default).
AzerothCapitalDB.settings.panels = true
mock.fire("PLAYER_LOGIN")
local C = ns.CraftQueue
-- The addon's own path to 300 has its tests in test_planner.lua: here the
-- Level up tab is the list of right now, as when the game has listed no
-- recipe the addon has thresholds for.
ns.Planner.For = function() return nil end
AzerothCapitalDB.settings.autoScan = false
local counts = { [2447] = 3, [765] = 10, [3371] = 65, [2449] = 1 }
C_Item.GetItemCount = function(id) return counts[id] or 0 end

-- -------------------------------------------- without the desktop app
AzerothCapitalAppData = nil
check(ns.VendorBuyPrice(3371) == nil, "no merchant visited yet: no merchant price")

-- A visit to a merchant teaches what vials cost.
mock.npc = { guid = "Creature-0-1403-0-1-256389-0000ABCDEF", name = "Trade Supplier" }
mock.fire("MERCHANT_SHOW")
check(ns.VendorBuyPrice(3371) == 20, "the merchant's price of a vial is learned at the merchant")
check(ns.VendorBuyPrice(4368) == nil, "goods in limited supply are no merchant price")
local vial = ns.VendorBuyPrice(3371)
mock.fire("MERCHANT_CLOSED")

-- A scan of this house: the potion and its herbs, the elixir but not its herb.
AzerothCapitalDB.scan = { at = mock.now - 300, market = ns.Scan.Market(), listings = 9, items = {
	[118] = { 300, 2000, 40, 310, { 300, 500, 305, 700, 310, 800 } },
	[2447] = { 95, 9000, 90, 100, { 95, 2000, 100, 3000, 101, 4000 } },
	[765] = { 58, 7000, 70, 60, { 58, 3000, 60, 2000, 61, 2000 } },
	[2454] = { 150, 500, 20, 160, { 150, 200, 160, 300 } },
} }

mock.fire("TRADE_SKILL_SHOW")
local cp = AzerothCapitalCraftPanel
check(cp ~= nil and cp:IsShown(), "the panel opens beside the profession window without the app")
check(C.view == "recipes" and not cp.tabs.recipes:IsEnabled() and cp.tabs.plan:IsEnabled(), "on the recipes, with no plan")

local recipes = C.Recipes()
check(#recipes == 2 and recipes[1].spell == 2330 and recipes[2].spell == 3170, "every known recipe with a schematic; the one with no price last")
local v = recipes[1]
-- Minor Healing Potion: asks 300, nets 285; Peacebloom 100 + Silverleaf 60 + a vial from the merchant.
check(v.ask == 300 and v.net == 285, "the product at the first real price of its book, net of the 5 % cut")
-- The bags hold every reagent: each counted at what selling it would net
-- (Peacebloom 100 less the 5 % cut, Silverleaf 60 less 3, the vial at the
-- 1c a merchant pays for it).
check(v.cost == 95 + 57 + 1 and v.profit == 285 - v.cost, "held reagents at what selling them would net: " .. tostring(v.cost))
check(v.reagents[1].basis == "held" and v.reagents[3].basis == "held" and v.reagents[3].heldUnit == 1, "and the tooltip can say so")
do
	-- Nothing held: today's value at auction, the vial at the merchant's price.
	local saved = counts
	counts = {}
	local bought = C.Value(2330)
	counts = saved
	check(bought.cost == math.floor(100 + 60 + vial + 0.5) and bought.profit == 285 - bought.cost, "reagents at today's value, the vial at the merchant's price")
	check(bought.reagents[3].vendor == true and bought.reagents[1].vendor == false and bought.reagents[1].basis == "auction", "which reagent comes from a merchant")
	check(bought.revenue == 285 and bought.outlet == "auction" and bought.profit == bought.revenue - bought.cost, "cost, what it fetches and the profit agree")
end
check(v.craftable == 3 and v.sold == nil, "how many the bags allow; no sales data without the app")
check(v.sellReagents == false, "crafting pays more than selling the herbs")
check(recipes[2].profit == nil and has(table.concat(recipes[2].missing, ","), "#2449"), "a reagent with no price: the profit is unknown, and it says which")

-- The rows.
check(cp.rows[1].left:GetText() == "Minor Healing Potion" and has(cp.rows[1].right:GetText(), "+" .. ns.Money(v.profit)), "name and profit per craft")
check(has(cp.rows[2].right:GetText(), "manca un prezzo") and not cp.rows[3]:IsShown(), "the unknown one says so; no more rows")
check(has(cp.status:GetText(), "Prezzi: la tua scansione di 5 min fa"), "where the prices come from")
check(cp.craft:GetText() == "Scegli una ricetta" and not cp.craft:IsEnabled(), "nothing crafts until a recipe is picked")

-- The breakdown, for the row's tooltip.
local lines = table.concat(C.Explain(v), "\n")
check(has(lines, "Si vende a 300c: netti 285c") and has(lines, "1 × Peacebloom: 95c (ce l'hai: quanto renderebbe venderlo)"), "what it sells at and what each reagent counts, held ones said so: " .. lines)
do
	local saved = counts
	counts = {}
	local bought = table.concat(C.Explain(C.Value(2330)), "\n")
	counts = saved
	check(has(bought, "1 × Peacebloom: 100c") and has(bought, "1 × Empty Vial: 20c (mercante)"), "bought: today's value, or a merchant's price: " .. bought)
end
check(has(lines, "Profitto a creazione: +" .. ns.Money(v.profit)) and has(lines, "creane poche alla volta"), "the profit, and the caution without sales data")
check(has(table.concat(C.Explain(recipes[2]), "\n"), "Manca il prezzo di: #2449"), "what is missing")

-- Pick a recipe: one craft per click.
mock.crafted = {}
cp.rows[1]:Click()
check(C.recipe == 2330 and cp.craft:GetText() == "Crea 1 (3 pronti)" and cp.craft:IsEnabled(), "a picked recipe is ready to craft")
cp.craft:Click()
check(#mock.crafted == 1 and mock.crafted[1][1] == 2330 and mock.crafted[1][2] == 1 and mock.crafted[1][3] == true, "one craft, from the click")
check(not cp.craft:IsEnabled(), "waits while crafting")
mock.fire("TRADE_SKILL_ITEM_CRAFTED_RESULT")
check(C.pending == nil and C.Done(2330) == 1, "the craft is counted")
cp.rows[2]:Click()
check(C.recipe == 3170 and cp.craft:GetText() == "Mancano reagenti" and not cp.craft:IsEnabled(), "no reagents, no craft")

-- A bait on the product does not flatter nor ruin the profit: the first
-- real price is used.
AzerothCapitalDB.scan.items[118] = { 150, 2001, 41, 310, { 150, 1, 300, 500, 305, 700, 310, 800 } }
check(C.Value(2330).ask == 300, "a bait listing on the product is skipped")
-- Herbs that cost more than the potion brings: selling them pays more.
AzerothCapitalDB.scan.items[2447] = { 400, 9000, 90, 410, { 400, 2000, 410, 3000, 420, 4000 } }
v = C.Value(2330)
check(v.profit < 0 and v.sellReagents == true, "a craft at a loss whose reagents sell for more")
C.Refresh()
check(has(cp.rows[1].right:GetText(), "-" .. ns.Money(-v.profit)), "a loss is shown as one")
check(has(table.concat(C.Explain(v), "\n"), "Rende di più vendere i reagenti"), "and the tooltip says to sell the reagents")

-- The list scrolls.
C.offset = 5
C.Refresh()
check(C.offset == 0, "nothing to scroll with two recipes")
cp.OnMouseWheel(cp, -1)
check(C.offset == 0, "the wheel stays within the list")

-- No prices at all: says how to get them.
AzerothCapitalDB.scan = nil
C.status = ""
C.Refresh()
check(has(cp.status:GetText(), "Nessun prezzo") and has(cp.rows[1].right:GetText(), "manca un prezzo"), "without prices it says how to get them")
mock.fire("TRADE_SKILL_CLOSE")
check(not cp:IsShown(), "hidden with the profession window")

-- ------------------------------------------------- with the app's plan
AzerothCapitalAppData = {
	version = 2, generated = mock.now - 3600, basis = mock.now - 60, market = "eu/normal/alliance", attribution = "Data by Umbral Market",
	prices = { [118] = { 300, 310, 4000 }, [2447] = { 95, 100, 2500 }, [765] = { 58, 60, 400 }, [2454] = { 150, 160, 120 }, [2449] = { 30, 32, 900 } },
	shopping = { { i = 3371, n = 5, cost = 20, max = 4, vendor = true, name = "Empty Vial" } },
	deals = {}, posts = {}, routes = {}, notices = {},
	crafts = { { spell = 2330, n = 5, profit = 300, name = "Minor Healing Potion" } },
}
AzerothCapitalDB.crafted, AzerothCapitalDB.merchants = {}, {}
mock.fire("TRADE_SKILL_SHOW")
check(cp:IsShown() and C.view == "plan" and not cp.tabs.plan:IsEnabled(), "with a plan for this profession, the panel opens on it")
check(has(cp.rows[1].left:GetText(), "Minor Healing Potion ×5") and cp.craft:GetText() == "Crea 3", "the plan's batch as before")
cp.tabs.recipes:Click()
check(C.view == "recipes" and cp.rows[1].value ~= nil, "the Recipes tab")
recipes = C.Recipes()
check(#recipes == 2 and recipes[1].profit ~= nil and recipes[2].profit ~= nil, "the app's prices fill every recipe")
-- The elixir: asks 150, nets 142; two herbs at 32.
local elixir = recipes[1].spell == 3170 and recipes[1] or recipes[2]
-- The elixir: asks 150, nets 143 (the cut of 7c 50 rounded down, as the
-- engine takes it); two herbs at 32, one of them held (31 sold).
check(elixir.net == 143 and elixir.cost == 63 and elixir.profit == 80 and elixir.sold == 12, "profit and sales a day from the app's data: " .. tostring(elixir.net) .. " " .. tostring(elixir.cost) .. " " .. tostring(elixir.profit))
-- One seller's lone auction far above what the elixir sold for all week
-- is no sale price: held to 1.5 times the usual price the app sends.
AzerothCapitalAppData.usual = { [2454] = 60 }
local held = C.Value(3170)
check(held.ask == 90 and held.net == 86 and held.profit == 23, "the sale price held to 1.5 times the usual price")
AzerothCapitalAppData.usual = { [2454] = 200 }
check(C.Value(3170).ask == 150, "a price within the usual range stands")
AzerothCapitalAppData.usual = nil
-- The vial at the plan's merchant price when no merchant was visited.
local potion = recipes[1].spell == 2330 and recipes[1] or recipes[2]
check(potion.reagents[3].vendor == true and potion.reagents[3].unit == 4, "a merchant reagent priced from the app's shopping list")
check(recipes[1].profit >= recipes[2].profit, "the most profitable first")
check(has(cp.rows[1].right:GetText(), ns.T("/g", "/d")), "sales a day beside the profit")
check(has(cp.status:GetText(), "Prezzi dell'app di 1 h fa"), "prices from the app, with their age")
check(has(table.concat(C.Explain(elixir), "\n"), "Se ne vendono circa 12 al giorno"), "the tooltip says how many sell")
cp.tabs.plan:Click()
check(C.view == "plan" and has(cp.rows[1].left:GetText(), "×5"), "back to the plan")
-- A planned craft that would lose money at the prices of now is marked.
do
	local price = AzerothCapitalAppData.prices[118]
	AzerothCapitalAppData.prices[118] = { 150, 155, 4000 }
	C.Refresh()
	check(has(cp.rows[1].right:GetText(), "ora in perdita"), "the plan's row warns when the craft no longer pays")
	AzerothCapitalAppData.prices[118] = price
	C.Refresh()
	check(not has(cp.rows[1].right:GetText(), "ora in perdita"), "and not when it does")
end
-- The key still crafts the plan's batch, whatever the tab.
cp.tabs.recipes:Click()
mock.crafted = {}
local key = mock.widget()
key.OnClick = function() ns.NextAction() end
key:Click()
check(#mock.crafted == 1 and mock.crafted[1][1] == 2330 and mock.crafted[1][2] == 3, "the Next step key crafts the plan's batch from either tab")
for _ = 1, 3 do mock.fire("TRADE_SKILL_ITEM_CRAFTED_RESULT") end

-- --------------------------------------- what a skill point costs
do
	local info, base = C_TradeSkillUI.GetRecipeInfo, C_TradeSkillUI.GetBaseProfessionInfo
	check(#C.Leveling() == 0 and C.Difficulty(2330) == nil, "a client that does not tell the recipes' colour: no leveling list")
	Enum.TradeskillRelativeDifficulty = { Optimal = 0, Medium = 1, Easy = 2, Trivial = 3 }
	local colour = { [2330] = { 1, 1 }, [3170] = { 0, 1 } } -- the potion yellow, the elixir orange
	C_TradeSkillUI.GetRecipeInfo = function(id)
		local r, c = info(id), colour[id]
		if r and c then r.relativeDifficulty, r.numSkillUps = c[1], c[2] end
		return r
	end
	C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alchemy", skillLevel = 135, maxSkillLevel = 150 } end
	-- The elixir does not sell (the app says so): only the merchant counts for it.
	AzerothCapitalAppData.prices[2454] = { 150, 160, 0 }

	check(C.Difficulty(2330) == 1 and C.Difficulty(3170) == 0, "the recipe's colour as the game tells it")
	local level = C.Leveling()
	check(#level == 2 and level[1].spell == 2330 and level[2].spell == 3170, "the cheapest point first")
	local potion, elixir = level[1], level[2]
	-- Potion: reagents 164, nets 285 at auction, yellow (3 points in 4 crafts).
	check(potion.cost == 95 + 57 + 1 and potion.net == 285, "the potion: what it fetches and its reagents, held ones at what they would net")
	check(potion.point.chance == 0.75 and potion.point.sells and math.abs(potion.point.sold - (potion.cost - 285) / 0.75) < 1e-9 and potion.point.best < 0, "a product that sells pays for the point")
	check(math.abs(potion.point.sure - potion.cost / 0.75) < 1e-9, "and what it costs for sure, the product to a merchant")
	-- Elixir: two herbs at 32, orange (a point a craft), no sales.
	check(elixir.cost == 63 and elixir.outlet == "none" and elixir.revenue == 0, "a product the house sells none of and no merchant buys: worth nothing")
	check(elixir.point.chance == 1 and not elixir.point.sells and elixir.point.best == 63 and elixir.point.sold == 63 - 143, "without sales the sure figure counts")

	cp.tabs.level:Click()
	check(C.view == "level" and not cp.tabs.level:IsEnabled(), "the Level up tab")
	check(has(cp.rows[1].left:GetText(), "Minor Healing Potion") and has(cp.rows[1].left:GetText(), "|cffffff00"), "a yellow recipe in yellow")
	check(has(cp.rows[1].right:GetText(), "in guadagno"), "leveling at a profit says so")
	check(has(cp.rows[2].left:GetText(), "|cffff8040") and has(cp.rows[2].right:GetText(), "63c/punto"), "an orange recipe and the cost of its point: " .. tostring(cp.rows[2].right:GetText()))
	check(has(cp.status:GetText(), "Abilità 135 di 150. Il punto più economico adesso: Minor Healing Potion."), "the skill and the cheapest point: " .. tostring(cp.status:GetText()))
	local lines = table.concat(C.ExplainPoint(elixir), "\n")
	check(has(lines, "arancione: un punto a ogni creazione") and has(lines, "Reagenti per una creazione: 63c") and has(lines, "al mercante: 63c a punto"), "the sum behind the point: " .. lines)
	check(has(lines, "sale in guadagno") and has(lines, "non so se si vende"), "the auction figure, and that it is not counted without sales data")
	check(has(table.concat(C.ExplainPoint(potion), "\n"), "gialla: circa 3 punti ogni 4 creazioni (stima)"), "a yellow recipe's chance is said to be an estimate")
	-- Pick and craft one, as in the Profit tab.
	counts[2449] = 2
	mock.crafted = {}
	cp.rows[2]:Click()
	check(C.recipe == 3170 and cp.craft:GetText() == "Crea 1 (1 pronti)", "a recipe picked to level with")
	cp.craft:Click()
	check(#mock.crafted == 1 and mock.crafted[1][1] == 3170 and mock.crafted[1][2] == 1, "one craft per click")
	mock.fire("TRADE_SKILL_ITEM_CRAFTED_RESULT")

	-- Grey recipes and those that give no point are left out.
	colour[2330] = { 3, 0 }
	level = C.Leveling()
	check(#level == 1 and level[1].spell == 3170, "a grey recipe gives nothing")
	colour[3170] = { 2, 0 }
	check(#C.Leveling() == 0, "nor one the game says gives no point")
	C.status = ""
	C.Refresh()
	check(has(cp.status:GetText(), "Nessuna ricetta che dia punti"), "nothing left to level with: it says what to do")
	-- At the cap.
	colour[3170] = { 0, 1 }
	C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alchemy", skillLevel = 150, maxSkillLevel = 150 } end
	C.Refresh()
	check(has(cp.status:GetText(), "Abilità 150 di 150: sei al massimo"), "at the cap it sends you to the trainer")
	C_TradeSkillUI.GetRecipeInfo, C_TradeSkillUI.GetBaseProfessionInfo = info, base
	AzerothCapitalAppData.prices[2454] = { 150, 160, 120 }
	cp.tabs.recipes:Click()
end
mock.fire("TRADE_SKILL_CLOSE")

-- Turned off, it stays hidden.
ns.Command("craft")
mock.fire("TRADE_SKILL_SHOW")
check(not cp:IsShown(), "/ac craft turns the panel off")
ns.Command("craft")
mock.fire("TRADE_SKILL_CLOSE")

-- ------------------------------------- live margins at the auction house
do
	local Q, UI, G = ns.Queue, ns.AuctionUI, ns.Guard
	local function plan(crafts, shopping, deals)
		AzerothCapitalAppData.crafts, AzerothCapitalAppData.shopping, AzerothCapitalAppData.deals = crafts, shopping, deals or {}
		AzerothCapitalAppData.generated = mock.now - 3600
		AzerothCapitalAppData.basis = mock.now - 60
		AzerothCapitalDB.crafted, AzerothCapitalDB.purchases = {}, nil
		G.live = {}
	end
	local function book(id, levels)
		local rows = {}
		for i = 1, #levels, 2 do rows[#rows + 1] = { unitPrice = levels[i], quantity = levels[i + 1], numOwnerItems = 0 } end
		mock.commodityResults[id] = rows
	end
	-- Answers the searches the queue sends, one by one, until it stops asking.
	local function answer(skip)
		local done = 0
		while done < #mock.searches do
			done = done + 1
			local id = mock.searches[done]
			if not (skip and skip[id]) then mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", id) end
		end
	end
	local potion = { spell = 2330, n = 5, profit = 300, name = "Minor Healing Potion" }
	local herbs = {
		{ i = 2447, n = 4, cost = 400, max = 110, vendor = false, name = "Peacebloom" },
		{ i = 765, n = 5, cost = 300, max = 70, vendor = false, name = "Silverleaf" },
		{ i = 3371, n = 5, cost = 20, max = 4, vendor = true, name = "Empty Vial" },
	}

	-- The plan still pays at the prices of this minute.
	plan({ potion }, herbs)
	book(2447, { 100, 5000 }) book(765, { 60, 4000 }) book(118, { 300, 500, 305, 700 })
	mock.fire("AUCTION_HOUSE_SHOW")
	UI.SetMode("buy")
	check(#Q.entries == 2 and #Q.Products() == 1 and Q.Products()[1].i == 118, "two materials to buy, one product to check")
	mock.searches, mock.onScreen = {}, {}
	check(Q.CheckAll() == true, "one press searches the list")
	answer()
	check(#mock.searches == 3 and mock.searches[3] == 118, "the materials, then the product of the planned craft")
	check(not Q.scanAll and Q.probing == nil, "the check ends by itself")
	local m = Q.margins.list[1]
	-- 300 less 5 % = 285; the herbs and vials held, at what selling them
	-- would net on the books just read (95 + 57) and at a merchant's 1c.
	check(m.spell == 2330 and m.now == 132 and m.plan == 60 and m.n == 5, "the craft priced again on the books just read: " .. tostring(m.now))
	check(has(Q.status, "Margini controllati adesso: 1 creazione del piano in guadagno"), "the panel says the plan still pays")
	check(Q.NextStep() == "buy" and #mock.onScreen == 0, "and buying goes on")

	-- The product fell since the app planned: its materials are left.
	plan({ potion }, herbs)
	book(118, { 150, 2000 })
	UI.SetMode("buy")
	mock.searches, mock.onScreen = {}, {}
	Q.CheckAll()
	answer()
	check(Q.margins.list[1].now == -10, "a craft that loses money at today's prices: " .. tostring(Q.margins.list[1].now))
	check(has(Q.status, "In perdita adesso: Minor Healing Potion (-10c)") and has(Q.status, "I 2 materiali solo per loro non si comprano"), "said in the panel: " .. tostring(Q.status))
	check(#mock.onScreen == 0, "not in the middle of the screen: that is for undercut auctions only")
	check(Q.entries[1].loss ~= nil and Q.entries[2].loss ~= nil and Q.NextStep() == "next", "their materials are not offered to buy")
	local calls = #mock.calls
	local press = mock.widget()
	press.OnClick = function() Q.Primary() Q.Primary() Q.Primary() end
	press:Click()
	check(#mock.calls == calls and Q.NextStep() == "done", "pressing on only skips them: nothing is bought")
	UI.Refresh()
	check(has(AzerothCapitalAuctionPanel.rows[1].right:GetText() or "", "non conviene") or Q.index > #Q.entries, "the rows say why")

	-- A material shared with a craft that still pays stays on the list.
	AzerothCapitalDB.schematics[5555] = { name = "Test Tonic", prof = "Alchemy", out = 2454, min = 1, max = 1, r = { { 2447, 1 } } }
	plan({ potion, { spell = 5555, n = 3, profit = 600, name = "Test Tonic" } }, herbs)
	book(2454, { 500, 900 })
	UI.SetMode("buy")
	mock.searches, mock.onScreen = {}, {}
	Q.CheckAll()
	answer()
	check(#mock.searches == 4, "both products checked")
	local shared, own
	for _, e in ipairs(Q.entries) do if e.i == 2447 then shared = e else own = e end end
	check(shared.loss == nil and own.loss ~= nil and Q.entries[#Q.entries] == own, "the shared herb is still to buy; the other waits at the end")
	check(Q.NextStep() == "buy" and Q.Current() == shared, "buying starts from what pays")
	AzerothCapitalDB.schematics[5555] = nil

	-- A product whose search gets no answer: the next press goes on, with
	-- the prices already known.
	plan({ potion }, herbs)
	book(118, { 300, 500 })
	UI.SetMode("buy")
	mock.searches = {}
	Q.CheckAll()
	answer({ [118] = true })
	check(Q.probing ~= nil and Q.NextStep() == "wait", "waiting for the product's search")
	mock.now = mock.now + 5
	check(Q.NextStep() == "probe" and select(1, Q.PrimaryLabel()) == "Continua", "after a few seconds the button goes on")
	Q.Primary()
	check(Q.probing == nil and Q.margins.list[1].now ~= nil and Q.NextStep() == "buy", "the margins are worked out from what is known")

	-- A bargain that is none any more: the next listing up nets no more
	-- than the ceiling.
	plan({}, {}, { { i = 4368, n = 1, max = 1000, sell = 1800, name = "Flying Tiger Goggles" } })
	UI.SetMode("buy")
	mock.itemResults[4368] = { { buyoutAmount = 900, quantity = 1, auctionID = 71 }, { buyoutAmount = 1020, quantity = 1, auctionID = 72 } }
	Q.SearchCurrent()
	mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 4368 })
	check(Q.Current().loss ~= nil and has(Q.status, "ora si vende a 1020c") and Q.NextStep() == "next", "a bargain whose resale fell is skipped")
	mock.itemResults[4368] = { { buyoutAmount = 900, quantity = 1, auctionID = 71 }, { buyoutAmount = 1800, quantity = 1, auctionID = 72 } }
	Q.Current().results = nil
	Q.SearchCurrent()
	mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 4368 })
	check(Q.Current().loss == nil and Q.NextStep() == "buy", "one that still resells higher is bought")
	mock.fire("AUCTION_HOUSE_CLOSED")
end

-- ------------------------------------- the terminal without the app
do
	local T = ns.Terminal
	local saved = AzerothCapitalAppData
	AzerothCapitalAppData = nil
	AzerothCapitalDB.merchants = {}
	AzerothCapitalDB.scan = { at = mock.now - 300, market = ns.Scan.Market(), listings = 9, items = {
		[118] = { 300, 2000, 40, 310, { 300, 500, 305, 700, 310, 800 } },
		[2447] = { 95, 9000, 90, 100, { 95, 2000, 100, 3000, 101, 4000 } },
		[765] = { 58, 7000, 70, 60, { 58, 3000, 60, 2000, 61, 2000 } },
		[3371] = { 1, 900, 9, 1, { 1, 900 } },
	} }
	ns.Guard.live = {}

	-- The bags, at the addon's own prices: the most valuable first, and
	-- where each pays more, by the tooltip's one valuation (Guard.lua
	-- G.Outlet: 95c less the 5 % cut is 90c, less the deposits expected to
	-- be lost 88c).
	local stock = T.LocalStock()
	local herb = ns.Guard.Outlet(2447)
	check(#stock == 3 and stock[1].i == 2447 and stock[1].n == 40 and stock[1].action == "sell" and stock[1].unit == 95 and herb.auction == 88 and stock[1].value == 40 * herb.auction,
		"herbs to the auction house, net of the cut and the deposits: " .. tostring(stock[1] and stock[1].value))
	check(stock[2].i == 765 and stock[2].action == "sell", "the next most valuable")
	check(stock[3].i == 3371 and stock[3].action == "vendor" and stock[3].unit == 1, "what a merchant pays more for goes to the merchant")
	check(#T.LocalStock(2) == 2, "as many lines as asked")
	-- Bound items, variants and items with no price here are left out.
	for _, l in ipairs(stock) do check(l.i ~= 6948 and l.i ~= 7909, "no bound item nor variant: " .. l.i) end

	-- The recipes that pay.
	local pay = T.Recipes()
	check(#pay == 1 and pay[1].spell == 2330 and pay[1].profit > 0, "only recipes with a profit, those with a missing price left out")

	-- (The first-run guide that Today shows before it is test_home.lua's.)
	AzerothCapitalDB.guide = { done = mock.now }
	T.Show()
	T.Select("today")
	local today = T.panes.today
	-- Today starts with the Next step guide's step and its button: the best
	-- recipe the bags allow, and the secure button that opens Alchemy.
	check(has(today.guideTitle:GetText(), "Crea 3 Minor Healing Potion") and today.guideOpen:IsShown() and today.guideOpen:GetText() == "Apri Alchimia" and not today.guideButton:IsShown(),
		"Today starts with the guide's step and its button: " .. tostring(today.guideTitle:GetText()))
	check(has(today.guideLines[1]:GetText(), "Metti all'asta"), "and what comes after: " .. tostring(today.guideLines[1]:GetText()))
	-- Then, ranked by gold an hour, the opportunities: the recipe that pays
	-- at the scan's prices among them (what to sell is the Sell tab's).
	local recipe
	for _, b in ipairs(today.opps.rows) do
		if b:IsShown() and has(b.left:GetText(), "Minor Healing Potion") and b.o.kind == "craft" then recipe = b end
	end
	check(today.opps.title:IsShown() and recipe and has(recipe.right:GetText(), "+") and has(recipe.sub:GetText(), "ai prezzi della tua scansione"), "what is worth crafting, among the opportunities")
	check(has(T.Footer(), "Senza app: prezzi dalla tua scansione di 5 min fa"), "the footer says where the prices come from")

	-- The search finds what the bags hold; the item says what is on sale.
	check(T.Find("peace") == 2447 and T.Find("Silverleaf") == 765, "search by name without the app")
	local item = T.Item(2447)
	check(item.min == 95 and item.market == 100, "prices from the scan")
	check(has(item.notes[1], "In vendita (scansione di 5 min fa): 2000 a 95c · 3000 a 100c · 4000 a 101c. In tutto 9000."), "the cheapest levels on sale: " .. tostring(item.notes[1]))

	T.Select("production")
	local prod = T.panes.production
	check(has(prod.crafts.title:GetText(), "RICETTE CHE RENDONO") and prod.crafts.rows[1].left:GetText() == "Minor Healing Potion", "Production lists the recipes that pay")
	-- Without the app the shopping column falls back to the auction
	-- house's own list (the path, the bargains), silently.
	check(has(prod.shop.rows[1].left:GetText(), "Niente da comprare adesso") and not has(prod.shop.rows[1].left:GetText(), "app"), "and says, without naming the app, that there is nothing to buy: " .. tostring(prod.shop.rows[1].left:GetText()))
	-- Only a profession the game reports for this character gets a button
	-- (the name becomes the spell it casts).
	check(#T.Professions() == 0, "no button for a profession the game does not report")
	local professionInfo = GetProfessionInfo
	GetProfessionInfo = function(i) if i == 1 then return "Alchemy", 1, 165, 225 end return professionInfo(i) end
	local profs = T.Professions()
	check(#profs == 1 and profs[1].name == "Alchemy" and profs[1].crafts == 2, "the professions of the recipes known, to open from the terminal")
	GetProfessionInfo = professionInfo
	T.Select("sell")
	check(has(T.panes.sell.posts.title:GetText(), "DALLE BORSE") and T.panes.sell.posts.rows[1].left:GetText() == "40× Peacebloom" and has(T.panes.sell.posts.rows[1].right:GetText(), "all'asta · 95c"),
		"Sell lists the bags at today's prices")
	check(has(T.panes.sell.posts.rows[3].right:GetText(), "al mercante · 1c"), "and where")

	-- No scan either: it says how to get prices.
	AzerothCapitalDB.scan = nil
	T.Select("today")
	check(has(today.guideTitle:GetText(), "Per cominciare") and has(today.guideLines[1]:GetText(), "Apri la casa d'aste"), "with no prices it says what to do")
	check(has(T.Footer(), "Ancora nessun prezzo: apri la casa d'aste") and has(T.Footer(), "App gratuita (facoltativa): github.com/Natsume911/Azeroth-Capital"), "and so does the footer, with the free app's link: " .. T.Footer())

	-- With the app back, the lists are the plan's again.
	AzerothCapitalAppData = saved
	T.Select("today")
	check(not has(today.guideTitle:GetText(), "Per cominciare") and has(T.Footer(), "Dati dall'app"), "with the app, Today is the plan again: " .. tostring(today.guideTitle:GetText()))
	T.Toggle()
end

-- ------------------------------------------------ a budget for the lists
-- A character with 300 recipes and 60 merchants visited: the recipe list
-- is worked out at every bag change while the panel is open, so it must
-- stay far below a frame's worth of time.
do
	local saved, schematics, merchants = AzerothCapitalAppData, AzerothCapitalDB.schematics, AzerothCapitalDB.merchants
	local recipes = ns.Char().recipes
	local savedRecipes = {}
	for k, v in pairs(recipes) do savedRecipes[k] = v end
	local prices, big, shops = {}, {}, {}
	for i = 1, 2000 do prices[500000 + i] = { 100 + i % 50, 110 + i % 50, 300 } end
	for r = 1, 300 do
		local reagents = {}
		for k = 1, 5 do reagents[k] = { 500000 + ((r * 7 + k * 131) % 2000) + 1, k } end
		big[600000 + r] = { name = "Recipe " .. r, prof = "Alchemy", out = 500000 + r, min = 1, max = 1, r = reagents }
		recipes[600000 + r] = true
	end
	for m = 1, 60 do
		local items = {}
		for k = 1, 30 do items[k] = { i = 500000 + ((m * 13 + k * 17) % 2000) + 1, n = 1, p = 5 + k } end
		shops[m] = { name = "Merchant " .. m, at = mock.now, items = items }
	end
	AzerothCapitalAppData = { version = 2, generated = mock.now - 60, market = "eu/normal/alliance", prices = prices, shopping = {}, deals = {}, crafts = {}, posts = {}, routes = {}, notices = {} }
	AzerothCapitalDB.schematics, AzerothCapitalDB.merchants = big, shops
	-- The fastest of five runs: the machine's other work only slows a run.
	local list, each = nil, math.huge
	for _ = 1, 5 do
		local started = os.clock()
		list = C.Recipes()
		each = math.min(each, os.clock() - started)
	end
	local started = os.clock()
	check(#list == 300 and list[1].profit ~= nil, "300 recipes valued")
	-- About 20 to 28 ms on a quiet machine: the budget leaves room for a
	-- busy one and still fails a list twice as slow.
	check(each < 0.045, string.format("the recipe list within its budget: %.1f ms for 300 recipes (budget 45 ms)", each * 1000))
	started = os.clock()
	for _ = 1, 5 do C.Leveling() end
	check((os.clock() - started) / 5 < 0.05, "and the leveling list")
	for k in pairs(recipes) do if not savedRecipes[k] then recipes[k] = nil end end
	AzerothCapitalAppData, AzerothCapitalDB.schematics, AzerothCapitalDB.merchants = saved, schematics, merchants
end

-- ------------------------------------------------- crafts for the books
do
	AzerothCapitalDB.produced = nil
	AzerothCapitalDB.schematics[5556] = { name = "Book Tonic", prof = "Alchemy", out = 2455, min = 1, max = 1, r = { { 2447, 2 } } }
	local start = mock.now
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-1", 5556)
	mock.now = mock.now + 3
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-2", 5556)
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-3", 999999) -- a mount, a buff: no recipe
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "party1", "cast-4", 5556) -- someone else
	local log = AzerothCapitalDB.produced or {}
	check(#log == 1 and log[1].n == 2 and log[1].s == 5556, "two crafts of one recipe a moment apart are one batch")
	check(log[1].t == start and log[1].at == start + 3, "the batch keeps when it began")
	mock.now = mock.now + 300
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-5", 5556)
	check(#AzerothCapitalDB.produced == 2, "a craft minutes later is a new batch")
	-- Made in the game's own profession window, not this one: still done,
	-- so the plan's line shrinks before the app has seen the products.
	check(C.Done(5556) == 3, "crafts from any window count as done for the plan: " .. tostring(C.Done(5556)))
	AzerothCapitalDB.schematics[5556], AzerothCapitalDB.produced = nil, nil
end

check(#ns.MissingFiles() == 0, "every file loaded")
-- A profession left (leatherworking for herbalism): its recipes are no
-- longer known; those of the professions held stay. Not while the game has
-- not named every profession yet.
do
	local c = ns.Char()
	AzerothCapitalDB.schematics[7001] = { name = "Old Kit", prof = "Leatherworking", out = 4265, min = 1, max = 1, r = { { 2318, 2 } } }
	AzerothCapitalDB.schematics[7002] = { name = "Kept Tonic", prof = "Alchemy", out = 2454, min = 1, max = 1, r = { { 2447, 1 } } }
	c.recipes[7001], c.recipes[7002] = true, true
	c.cooldowns = c.cooldowns or {}
	c.cooldowns[7001] = 1
	local info = GetProfessionInfo
	GetProfessionInfo = function(i) if i == 2 then return nil end return info(i) end
	ns.CaptureProfessionLevels()
	check(c.recipes[7001] and c.recipes[7002], "a profession the game has not named yet: nothing taken out")
	GetProfessionInfo = info
	ns.CaptureProfessionLevels()
	check(c.recipes[7001] == nil and c.cooldowns[7001] == nil and c.recipes[7002] and c.recipes[2330], "leatherworking left: its recipes go, alchemy's stay")
	-- A recipe learned with the window closed: the event names it, and the
	-- game's list of known spells adds those of a profession held.
	mock.fire("NEW_RECIPE_LEARNED", 7003)
	check(c.recipes[7003] == true, "a recipe learned at a trainer is known at once")
	AzerothCapitalDB.schematics[7004] = { name = "Trainer Tonic", prof = "Alchemy", out = 2455, min = 1, max = 1, r = { { 2447, 1 } } }
	AzerothCapitalDB.schematics[7005] = { name = "Old Kit 2", prof = "Leatherworking", out = 4265, min = 1, max = 1, r = { { 2318, 2 } } }
	local isPlayerSpell = IsPlayerSpell
	IsPlayerSpell = function(id) return id == 7004 or id == 7005 end
	ns.CaptureProfessionLevels()
	check(c.recipes[7004] == true and c.recipes[7005] == nil, "known spells of a profession held are added; of one left, not")
	IsPlayerSpell = isPlayerSpell
	AzerothCapitalDB.schematics[7001], AzerothCapitalDB.schematics[7002], AzerothCapitalDB.schematics[7004], AzerothCapitalDB.schematics[7005] = nil, nil, nil, nil
	c.recipes[7002], c.recipes[7003], c.recipes[7004] = nil, nil, nil
end

check(#(AzerothCapitalDB.errors or {}) == 0, "no errors recorded: " .. tostring((AzerothCapitalDB.errors or {})[1] and AzerothCapitalDB.errors[1].e))
check(#mock.violations == 0, "restricted calls only in clicks: " .. table.concat(mock.violations, "; "))

io.write(string.format("crafting tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
