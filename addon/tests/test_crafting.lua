-- Tests of the recipes and their profit worked out in game (Crafting.lua),
-- as the profession window, the terminal and the Next step read them, with
-- Lua 5.1:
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
-- The addon's own path to 300 has its tests in test_planner.lua.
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
check(AzerothCapitalCraftPanel == nil and C.open, "the profession window open: no panel of the addon's beside it")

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
check(v.craftable == 3 and v.sold == 19, "how many the bags allow; the sales a day of an item with forty auctions")
check(v.sellReagents == false, "crafting pays more than selling the herbs")
check(recipes[2].profit == nil and has(table.concat(recipes[2].missing, ","), "#2449"), "a reagent with no price: the profit is unknown, and it says which")

-- A bait on the product does not flatter nor ruin the profit: the first
-- real price is used.
AzerothCapitalDB.scan.items[118] = { 150, 2001, 41, 310, { 150, 1, 300, 500, 305, 700, 310, 800 } }
check(C.Value(2330).ask == 300, "a bait listing on the product is skipped")
-- Herbs that cost more than the potion brings: selling them pays more.
AzerothCapitalDB.scan.items[2447] = { 400, 9000, 90, 410, { 400, 2000, 410, 3000, 420, 4000 } }
v = C.Value(2330)
check(v.profit < 0 and v.sellReagents == true, "a craft at a loss whose reagents sell for more")

-- No prices at all: no profit.
AzerothCapitalDB.scan = nil
check(C.Value(2330).profit == nil, "without prices the profit is unknown")
mock.fire("TRADE_SKILL_CLOSE")
check(not C.open, "the profession window closed")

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
local entries = C.Entries()
check(#entries == 1 and entries[1].spell == 2330 and entries[1].n == 5 and entries[1].craftable == 3, "the plan's batch of this profession: 5, 3 of them in the bags")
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
-- A planned craft that would lose money at the prices of now says so.
do
	local price = AzerothCapitalAppData.prices[118]
	AzerothCapitalAppData.prices[118] = { 150, 155, 4000 }
	check(C.Entries()[1].now < 0, "the plan's craft at a loss at today's prices")
	AzerothCapitalAppData.prices[118] = price
	check(C.Entries()[1].now > 0, "and not when it pays")
end
-- At the profession window the Next line's button on Today crafts the
-- plan's batch (one cast, from the click); the key only says the step.
mock.crafted = {}
local button = mock.widget()
button.OnClick = function() ns.NextAction(true) end
button:Click()
check(#mock.crafted == 1 and mock.crafted[1][1] == 2330 and mock.crafted[1][2] == 3 and mock.crafted[1][3], "the Next line's button crafts the plan's batch, from the click")
check(ns.NextAction(true) == "busy" and #mock.crafted == 1, "no second cast while crafting")
for _ = 1, 3 do mock.fire("TRADE_SKILL_ITEM_CRAFTED_RESULT") end
check(C.pending == nil and C.Done(2330) == 3 and AzerothCapitalDB.crafted[1].n == 3, "the batch counted, and kept for a /reload")
local key = mock.widget()
key.OnClick = function() ns.NextAction() end
key:Click()
check(#mock.crafted == 1, "the key never crafts: the game's Create button does")

mock.fire("TRADE_SKILL_CLOSE")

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
	-- be lost, with thousands on sale before it, 83c).
	local stock = T.LocalStock()
	local herb = ns.Guard.Outlet(2447)
	-- (Three herbs of each stay for the three potions the bags allow: they
	-- are worth more in them, Home.lua H.CraftKeep.)
	local keep = ns.Home.CraftKeep(2447)
	check(keep and keep.n == 3 and keep.out == 118 and keep.gain > 0 and ns.Native.Spare(2447, 40) == 37, "what a paying recipe takes is kept for it: " .. tostring(keep and keep.n))
	check(#stock == 3 and stock[1].i == 2447 and stock[1].n == 37 and stock[1].action == "sell" and stock[1].unit == 95 and herb.auction == 83 and stock[1].value == 37 * herb.auction,
		"herbs to the auction house, net of the cut and the deposits: " .. tostring(stock[1] and stock[1].value))
	check(stock[2].i == 765 and stock[2].action == "sell", "the next most valuable")
	check(stock[3].i == 3371 and stock[3].action == "vendor" and stock[3].unit == 1, "what a merchant pays more for goes to the merchant")
	check(#T.LocalStock(2) == 2, "as many lines as asked")
	-- Four parts of one draw ask for it: worked out once, and again when the
	-- bags change; a shorter list cuts nothing from the whole one.
	local outlets, outlet = 0, ns.Guard.Outlet
	ns.Guard.Outlet = function(...) outlets = outlets + 1 return outlet(...) end
	ns.Touch()
	local all = #T.LocalStock()
	local once = outlets
	check(#T.LocalStock(1) == 1 and #T.LocalStock() == all and all == 3 and outlets == once and once > 0, "the bags' goods weighed once a draw: " .. outlets .. " against " .. once)
	local bag = mock.containers[0]
	mock.containers[0] = {}
	mock.fire("BAG_UPDATE_DELAYED")
	check(#T.LocalStock() < all, "sold or posted: gone from the list")
	mock.containers[0] = bag
	mock.fire("BAG_UPDATE_DELAYED")
	check(#T.LocalStock() == all, "and back")
	ns.Guard.Outlet = outlet
	-- Bound items, variants and items with no price here are left out.
	for _, l in ipairs(stock) do check(l.i ~= 6948 and l.i ~= 15210, "no bound item nor variant: " .. l.i) end

	-- The recipes that pay.
	local pay = T.Recipes()
	check(#pay == 1 and pay[1].spell == 2330 and pay[1].profit > 0, "only recipes with a profit, those with a missing price left out")

	-- (The first-run guide that Today shows before it is test_home.lua's.)
	AzerothCapitalDB.guide = { done = mock.now }
	T.Show()
	T.Select("today")
	local today = T.panes.today
	-- Without the app Today starts with the one action, the best of the
	-- list: what the bags hold to post, with its gold.
	check(has(today.guideTitle:GetText(), "Metti all'asta 2 oggetti") and has(today.heroFigures:GetText(), "Circa ") and has(today.guideLines[1]:GetText(), "Peacebloom"),
		"Today starts with what the bags hold to post, and its gold: " .. tostring(today.guideTitle:GetText()))
	-- With nothing to post: the recipe that pays (as many as half a day
	-- sells, about 19 a day with 40 auctions on sale), and the secure button
	-- that opens Alchemy on it.
	local posts = ns.NativeAuction.Posts
	ns.NativeAuction.Posts = function() return {} end
	ns.Touch()
	T.Refresh()
	check(has(today.guideTitle:GetText(), "Crea 10 Minor Healing Potion") and today.guideOpen:IsShown() and today.guideOpen:GetText() == "Apri Alchimia" and not today.guideButton:IsShown()
		and today.guideOpen.spell == 2330, "Today starts with the one action and its button: " .. tostring(today.guideTitle:GetText()))
	check(has(today.heroFigures:GetText(), "Circa ") and has(today.heroFigures:GetText(), "probabile") and has(today.heroFigures:GetText(), "/ora"), "what it brings, how long, how sure, the gold an hour: " .. tostring(today.heroFigures:GetText()))
	check(has(today.guideLines[1]:GetText(), "ai prezzi della tua scansione"), "and where and why: " .. tostring(today.guideLines[1]:GetText()))
	ns.NativeAuction.Posts = posts
	ns.Touch()
	T.Refresh()
	-- Then, ranked by gold an hour, the opportunities: the recipe that pays
	-- at the scan's prices among them (what to sell is the Sell tab's).
	local recipe
	for _, b in ipairs(today.opps.rows) do
		if b:IsShown() and has(b.left:GetText(), "Minor Healing Potion") and b.o.kind == "craft" then recipe = b end
	end
	check(today.opps.title:IsShown() and recipe and has(recipe.right:GetText(), "+") and has(recipe.sub:GetText(), "ai prezzi della tua scansione"), "what is worth crafting, among the opportunities")
	-- The profession in the addon's language, as the Professions tab's
	-- cards say it, not the game's English name.
	check(recipe and AzerothCapitalDB.schematics[2330].prof == "Alchemy" and recipe.o.where == "Alchimia" and has(recipe.sub:GetText(), "Alchimia") and not has(recipe.sub:GetText(), "Alchemy"),
		"the row's profession in Italian: " .. tostring(recipe and recipe.sub:GetText()))
	check(has(T.Footer(), "Prezzi dalla tua scansione di 5 min fa"), "the footer says where the prices come from: " .. T.Footer())
	-- Without the app: its offer once, a quiet chip where the sync button
	-- goes, no link in the footer; no market of the app's in the header.
	check(T.frame.app:IsShown() and not T.frame.sync:IsShown() and T.frame.app.label:GetText() == "Piano del giorno: app gratuita",
		"the free app offered once, in a chip: " .. tostring(T.frame.app.label:GetText()))
	check(not has(T.Footer(), "github") and not has(T.Footer(), "http") and T.frame.market:GetText() == "", "no link in the footer, no market of the app's: " .. T.Footer())

	-- The search finds what the bags hold; the item says what is on sale.
	check(T.Find("peace") == 2447 and T.Find("Silverleaf") == 765, "search by name without the app")
	local item = T.Item(2447)
	check(item.min == 95 and item.market == 100, "prices from the scan")
	check(has(item.notes[1], "In vendita (scansione di 5 min fa): 2000 a 95c · 3000 a 100c · 4000 a 101c. In tutto 9000."), "the cheapest levels on sale: " .. tostring(item.notes[1]))

	T.Select("production")
	local prod = T.panes.production
	local listed = {}
	for k, r in ipairs(prod.crafts.rows) do if r:IsShown() then listed[k] = tostring(r.left:GetText()) end end
	local text = table.concat(listed, " / ")
	local own = {}
	ns.Home.OwnCrafts(own)
	check(prod.crafts.title:GetText() == "Da creare" and #own > 0 and has(listed[1], own[1].n .. "× Minor Healing Potion"), "Production opens on what Today says to craft: " .. text)
	check(text:find("Ricette che rendono (a creazione · pronte)|r / Minor Healing Potion", 1, true) ~= nil, "then the recipes that pay: " .. text)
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
	check(has(T.panes.sell.posts.title:GetText(), "Dalle borse") and T.panes.sell.posts.rows[1].left:GetText() == "37× Peacebloom" and has(T.panes.sell.posts.rows[1].right:GetText(), "all'asta · 95c"),
		"Sell lists the bags at today's prices")
	check(has(T.panes.sell.posts.rows[3].right:GetText(), "al mercante · 1c"), "and where")
	-- Nothing to sell after a scan: said so, not that a scan is needed.
	local bags = mock.containers
	mock.containers = { [0] = {} }
	mock.fire("BAG_UPDATE_DELAYED")
	T.Refresh()
	local empty = T.panes.sell.posts.rows[1].left:GetText()
	check(has(empty, "Niente da mettere all'asta nelle borse."), "empty bags with prices: " .. tostring(empty))
	mock.containers = bags
	mock.fire("BAG_UPDATE_DELAYED")
	T.Refresh()

	-- No scan either: it says how to get prices.
	AzerothCapitalDB.scan = nil
	T.Select("today")
	check(has(today.guideTitle:GetText(), "Apri la casa d'aste") and has(today.guideLines[1]:GetText(), "leggo tutti i prezzi"), "with no prices it says what to do: " .. tostring(today.guideTitle:GetText()))
	check(T.Footer() == "Ancora nessun prezzo: apri la casa d'aste" and T.frame.app:IsShown(), "and so does the footer, the free app's offer beside it: " .. T.Footer())

	-- With the app back, the lists are the plan's again.
	AzerothCapitalAppData = saved
	T.Select("today")
	check(not has(today.guideTitle:GetText(), "Per cominciare") and has(T.Footer(), "Prezzi dall'app, 1 h fa"), "with the app, Today is the plan again: " .. tostring(today.guideTitle:GetText()))
	-- The app's market in the player's words, in the header only; the
	-- prices' age once, in the footer, not in Today's line.
	check(T.frame.market:GetText() == "EU · Normale · Alleanza", "the market in words: " .. tostring(T.frame.market:GetText()))
	mock.printed = {}
	ns.Command("status")
	local status = table.concat(mock.printed, "\n")
	check(has(status, "Dati dall'app: ") and has(status, "EU · Normale · Alleanza") and not has(status, "eu/normal"), "and in /ac status: " .. status)
	check(not has(T.Footer(), "eu/") and not has(T.Footer(), "Normale") and has(T.Footer(), "Data by Umbral Market"), "the footer: the age and the source, no market: " .. T.Footer())
	check(not has(today.header.text:GetText(), "prezzi") and not has(today.header.text:GetText(), "fa"), "Today's line leaves the age to the footer: " .. tostring(today.header.text:GetText()))
	check(T.frame.sync:IsShown() and not T.frame.app:IsShown() and T.frame.sync:GetText() == "Sincronizza con l'app", "with the app, the sync button and no offer")
	local planned
	for _, o in ipairs(ns.Home.Opportunities(20)) do if o.key == "craft:2330" then planned = o end end
	check(planned and has(planned.where, "Alchimia") and not has(planned.where, "Alchemy"), "the plan's craft on Today: its profession in Italian: " .. tostring(planned and planned.where))
	T.Toggle()
end

-- ------------------------------------------------ a budget for the lists
-- A character with 300 recipes and 60 merchants visited: the recipe list
-- (the terminal's recipes that pay, the first opportunity) must stay far
-- below a frame's worth of time.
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
	-- Beside each, a fixed piece of the same kind of work (tables, strings,
	-- numbers) says how fast the machine is just then.
	local function yardstick()
		local t, sum = {}, 0
		for i = 1, 60000 do t[i % 512 + 1] = { i, i * 1.5 } sum = sum + #tostring(i) + t[i % 512 + 1][2] end
		return sum
	end
	local list, each, yard = nil, math.huge, math.huge
	for _ = 1, 8 do
		local started = os.clock()
		yardstick()
		yard = math.min(yard, os.clock() - started)
		started = os.clock()
		list = C.Recipes()
		each = math.min(each, os.clock() - started)
	end
	check(#list == 300 and list[1].profit ~= nil, "300 recipes valued")
	-- About as long as the yardstick (0.8 to 1.05 of it, on an idle machine
	-- and on a busy one): a list twice as slow fails on any machine.
	check(each < yard * 1.6, string.format("the recipe list within its budget: %.1f ms for 300 recipes (budget %.1f ms, 1.6 yardsticks)", each * 1000, yard * 1600))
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
	-- Made in the game's own profession window: still done,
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

-- An essence among the reagents: bought as the other one of its tier when
-- that costs less (Disenchant.lua D.BuyHere), the cost with it.
do
	local LESSER, GREATER, ROD = 16202, 16203, 990900
	local saved, scan = AzerothCapitalAppData, AzerothCapitalDB.scan
	AzerothCapitalDB.scan = nil
	AzerothCapitalAppData = { generated = mock.now - 600, market = ns.Scan.Market(), deals = {}, chars = {},
		prices = { [LESSER] = { 15000, 15000, 30 }, [GREATER] = { 36000, 36000, 10 }, [ROD] = { 90000, 90000, 5 } } }
	AzerothCapitalDB.schematics[7010] = { name = "Eternal Rod", prof = "Enchanting", out = ROD, min = 1, max = 1, r = { { LESSER, 3 } } }
	-- Three Lesser at 1g 50s (4g 50s), or one Greater at 3g 60s split.
	local v = C.Value(7010)
	local b = v and v.reagents[1].convert
	check(v and v.cost == 36000 and b and b.way == "split" and b.i == GREATER and b.n == 1 and b.cost == 36000 and b.direct == 45000, "the Greater split costs less: " .. tostring(v and v.cost))
	check(v.profit == v.revenue - 36000, "and the profit counts it")
	-- Two crafts: six Lesser from two Greater.
	v = C.Value(7010, nil, 2)
	check(v.cost == 72000 and v.reagents[1].convert.n == 2, "two crafts, two Greater: " .. tostring(v.cost))
	-- The Greater at 5g: the Lesser as they are.
	AzerothCapitalAppData.prices[GREATER] = { 50000, 50000, 10 }
	v = C.Value(7010)
	check(v.cost == 45000 and v.reagents[1].convert == nil, "the Greater dearer: as they are")
	-- No price for the Greater: as today.
	AzerothCapitalAppData.prices[GREATER] = nil
	v = C.Value(7010)
	check(v.cost == 45000 and v.reagents[1].convert == nil, "no price for the Greater: as they are")
	AzerothCapitalDB.schematics[7010] = nil
	AzerothCapitalAppData, AzerothCapitalDB.scan = saved, scan
end

-- The list of recipes that pay, empty, says which of its reasons it is.
do
	local T, W = ns.Terminal, ns.Welcome
	local recipes, prices = C.Recipes, W.Prices
	C.Recipes = function() return {} end
	check(T.NoRecipesText():find("Apri una professione una volta", 1, true), "no recipe read yet: " .. T.NoRecipesText())
	C.Recipes = function() return { { name = "A", profit = -5 } } end
	W.Prices = function() return nil end
	check(T.NoRecipesText():find("Servono i prezzi", 1, true), "recipes, no price: " .. T.NoRecipesText())
	W.Prices = function() return "scan" end
	check(T.NoRecipesText():find("Nessuna delle tue ricette", 1, true), "both, and nothing pays: " .. T.NoRecipesText())
	C.Recipes, W.Prices = recipes, prices
end

check(#(AzerothCapitalDB.errors or {}) == 0, "no errors recorded: " .. tostring((AzerothCapitalDB.errors or {})[1] and AzerothCapitalDB.errors[1].e))
check(#mock.violations == 0, "restricted calls only in clicks: " .. table.concat(mock.violations, "; "))

io.write(string.format("crafting tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
