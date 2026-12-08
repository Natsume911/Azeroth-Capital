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
mock.fire("PLAYER_LOGIN")
local C = ns.CraftQueue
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
check(v.cost == math.floor(100 + 60 + vial + 0.5) and v.profit == 285 - v.cost, "reagents at today's value, the vial at the merchant's price")
check(v.reagents[3].vendor == true and v.reagents[1].vendor == false, "which reagent comes from a merchant")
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
check(has(lines, "Si vende a 300c: netti 285c") and has(lines, "1 × Peacebloom: 100c") and has(lines, "(mercante)"), "what it sells at and what each reagent costs")
check(has(lines, "Profitto per craft: +" .. ns.Money(v.profit)) and has(lines, "creane poche alla volta"), "the profit, and the caution without sales data")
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
check(elixir.net == 142 and elixir.cost == 64 and elixir.profit == 78 and elixir.sold == 12, "profit and sales a day from the app's data")
-- The vial at the plan's merchant price when no merchant was visited.
local potion = recipes[1].spell == 2330 and recipes[1] or recipes[2]
check(potion.reagents[3].vendor == true and potion.reagents[3].unit == 4, "a merchant reagent priced from the app's shopping list")
check(recipes[1].profit >= recipes[2].profit, "the most profitable first")
check(has(cp.rows[1].right:GetText(), ns.T("/g", "/d")), "sales a day beside the profit")
check(has(cp.status:GetText(), "Prezzi dell'app di 1 h fa"), "prices from the app, with their age")
check(has(table.concat(C.Explain(elixir), "\n"), "Se ne vendono circa 12 al giorno"), "the tooltip says how many sell")
cp.tabs.plan:Click()
check(C.view == "plan" and has(cp.rows[1].left:GetText(), "×5"), "back to the plan")
-- The key still crafts the plan's batch, whatever the tab.
cp.tabs.recipes:Click()
mock.crafted = {}
local key = mock.widget()
key.OnClick = function() ns.NextAction() end
key:Click()
check(#mock.crafted == 1 and mock.crafted[1][1] == 2330 and mock.crafted[1][2] == 3, "the Next step key crafts the plan's batch from either tab")
mock.fire("TRADE_SKILL_CLOSE")

-- Turned off, it stays hidden.
ns.Command("craft")
mock.fire("TRADE_SKILL_SHOW")
check(not cp:IsShown(), "/ac craft turns the panel off")
ns.Command("craft")
mock.fire("TRADE_SKILL_CLOSE")

check(#ns.MissingFiles() == 0, "every file loaded")
check(#(AzerothCapitalDB.errors or {}) == 0, "no errors recorded: " .. tostring((AzerothCapitalDB.errors or {})[1] and AzerothCapitalDB.errors[1].e))
check(#mock.violations == 0, "restricted calls only in clicks: " .. table.concat(mock.violations, "; "))

io.write(string.format("crafting tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
