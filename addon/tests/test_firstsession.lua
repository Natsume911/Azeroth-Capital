-- The first session of a fresh install with no desktop app, against the
-- simulated client with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_firstsession.lua
--
-- A character with Alchemy 62 (never opened) and Herbalism 110 opens the
-- auction house first. Until Alchemy has been read, nothing says to sell
-- what it may need (its herbs, vials and recipes): no verdict, gold corner
-- or key; once read, the real advice. Then: one valuation per item (the
-- verdict, its Shift details and the lists), gold corners on five items at
-- most, the leveling path's next step alone, the mail errand out of sight
-- while it works, and tooltips of one to three lines.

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
local function joined(t) return table.concat(t or {}, "\n") end

-- ------------------------------------------------------------ the world
local NAMES = {
	[2447] = "Peacebloom", [765] = "Silverleaf", [3371] = "Empty Vial", [2449] = "Earthroot", [785] = "Mageroyal",
	[2450] = "Briarthorn", [2452] = "Swiftthistle", [118] = "Minor Healing Potion", [2454] = "Elixir of Lion's Strength",
	[2455] = "Minor Mana Potion", [2456] = "Minor Rejuvenation Potion", [2459] = "Swiftness Potion",
	[15210] = "Raider Shortsword", [2555] = "Recipe: Swiftness Potion", [2556] = "Recipe: Minor Rejuvenation Potion",
	[10940] = "Strange Dust", [10939] = "Greater Magic Essence", [10978] = "Small Glimmering Shard", [4368] = "Flying Tiger Goggles",
	[2589] = "Linen Cloth",
}
-- { name, quality, item level, required level, stack, merchant price, class, subclass, bind }
mock.itemInfo[2447] = { "Peacebloom", 1, 5, 0, 20, 5, 7, 9, 0 }
mock.itemInfo[765] = { "Silverleaf", 1, 5, 0, 20, 4, 7, 9, 0 }
mock.itemInfo[3371] = { "Empty Vial", 1, 1, 0, 20, 1, 7, 11, 0 }
mock.itemInfo[2449] = { "Earthroot", 1, 15, 0, 20, 6, 7, 9, 0 }
mock.itemInfo[785] = { "Mageroyal", 1, 10, 0, 20, 5, 7, 9, 0 }
mock.itemInfo[2450] = { "Briarthorn", 1, 15, 0, 20, 6, 7, 9, 0 }
mock.itemInfo[2452] = { "Swiftthistle", 1, 15, 0, 20, 4, 7, 9, 0 }
mock.itemInfo[118] = { "Minor Healing Potion", 1, 5, 1, 5, 5, 0, 1, 0 }
mock.itemInfo[2454] = { "Elixir of Lion's Strength", 1, 5, 1, 5, 6, 0, 2, 0 }
mock.itemInfo[2455] = { "Minor Mana Potion", 1, 10, 5, 5, 8, 0, 1, 0 }
mock.itemInfo[2456] = { "Minor Rejuvenation Potion", 1, 10, 5, 5, 10, 0, 1, 0 }
mock.itemInfo[2459] = { "Swiftness Potion", 1, 15, 5, 5, 20, 0, 1, 0 }
mock.itemInfo[15210] = { "Raider Shortsword", 2, 20, 15, 1, 900, 2, 7, 2, "INVTYPE_WEAPON" }
mock.itemInfo[2555] = { "Recipe: Swiftness Potion", 2, 15, 0, 1, 50, 9, 6, 0 }
mock.itemInfo[2556] = { "Recipe: Minor Rejuvenation Potion", 2, 10, 0, 1, 25, 9, 6, 0 }
mock.itemInfo[10940] = { "Strange Dust", 1, 25, 0, 20, 0, 7, 12, 0 }
mock.itemInfo[10939] = { "Greater Magic Essence", 2, 25, 0, 10, 0, 7, 12, 0 }
mock.itemInfo[10978] = { "Small Glimmering Shard", 3, 25, 0, 20, 0, 7, 12, 0 }
-- Linen: a cloth no profession of this character uses, worth less at
-- auction (once the cut and the deposits are counted) than a merchant pays.
mock.itemInfo[2589] = { "Linen Cloth", 1, 5, 0, 20, 100, 7, 5, 0 }
for id in pairs(NAMES) do mock.cachedItems[id] = true end
for _, id in ipairs({ 2449, 785, 2450, 2452, 2589 }) do mock.commodities[id] = true end
C_Item.GetItemNameByID = function(id) return NAMES[id] end

-- Little gold: 8g 50s. Alchemy 62/150 (never opened), Herbalism 110/150.
mock.player.money = 85000
function GetProfessionInfo(i)
	if i == 1 then return "Alchemy", 1, 62, 150 end
	if i == 2 then return "Herbalism", 2, 110, 150 end
end
-- Bags: herbs gathered, a green sword, two recipes, vials, some linen.
mock.containers = {
	[0] = { { itemID = 2447, stackCount = 20 }, { itemID = 2447, stackCount = 20 }, { itemID = 765, stackCount = 14 }, { itemID = 785, stackCount = 12 }, { itemID = 2450, stackCount = 9 }, { itemID = 2589, stackCount = 20 } },
	[1] = { { itemID = 6948, stackCount = 1, isBound = true }, { itemID = 15210, stackCount = 1 }, { itemID = 2555, stackCount = 1 }, { itemID = 3371, stackCount = 10 }, { itemID = 2556, stackCount = 1 }, { itemID = 118, stackCount = 5 } },
}
local counts = { [2447] = 40, [765] = 14, [785] = 12, [2450] = 9, [15210] = 1, [2555] = 1, [3371] = 10, [2556] = 1, [2589] = 20, [118] = 5 }
C_Item.GetItemCount = function(id) return counts[id] or 0 end

-- The alchemy window: what an alchemist at 62 sees (learned or not).
local RECIPES = {
	[2330] = { "Minor Healing Potion", true, 118, { { 2447, 1 }, { 765, 1 }, { 3371, 1 } } },
	[2329] = { "Elixir of Lion's Strength", true, 2454, { { 2449, 1 }, { 765, 1 }, { 3371, 1 } } },
	[2331] = { "Minor Mana Potion", true, 2455, { { 785, 1 }, { 765, 1 }, { 3371, 1 } } },
	[2332] = { "Minor Rejuvenation Potion", false, 2456, { { 785, 2 }, { 2447, 1 }, { 3371, 1 } } },
	[2335] = { "Swiftness Potion", false, 2459, { { 2452, 1 }, { 2450, 1 }, { 3371, 1 } } },
}
C_TradeSkillUI.GetAllRecipeIDs = function() local t = {} for id in pairs(RECIPES) do t[#t + 1] = id end table.sort(t) return t end
C_TradeSkillUI.GetRecipeInfo = function(id) local r = RECIPES[id] return r and { recipeID = id, name = r[1], learned = r[2] } end
C_TradeSkillUI.GetRecipeSchematic = function(id)
	local r = RECIPES[id]
	if not r then return { outputItemID = nil } end
	local slots = {}
	for _, x in ipairs(r[4]) do slots[#slots + 1] = { reagentType = 1, quantityRequired = x[2], reagents = { { itemID = x[1] } } } end
	return { outputItemID = r[3], quantityMin = 1, quantityMax = 1, reagentSlotSchematics = slots }
end
C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alchemy", skillLevel = 62, maxSkillLevel = 150 } end
C_TradeSkillUI.GetRecipeCooldown = function() return 0 end

-- The house's listings: { itemID, units each, unit price, how many }. One
-- Raider Shortsword sits at 6s, under what a merchant pays (9s): a lone
-- cheap listing, as a vendor flipper leaves; the next is at 80s.
local MARKET = {
	{ 2447, 20, 18, 12 }, { 2447, 20, 22, 6 }, { 765, 20, 15, 10 }, { 785, 20, 40, 6 }, { 2450, 20, 35, 6 }, { 2449, 20, 30, 6 },
	{ 2452, 10, 45, 4 }, { 3371, 20, 6, 3 }, { 118, 5, 25, 8 }, { 2455, 5, 90, 6 }, { 2454, 5, 70, 4 }, { 2456, 5, 12, 3 }, { 2459, 5, 250, 4 },
	{ 15210, 1, 8000, 1 }, { 15210, 1, 600, 1 }, { 2555, 1, 40000, 1 }, { 2556, 1, 3000, 2 }, { 10940, 10, 800, 6 }, { 10939, 1, 4000, 4 },
	{ 10978, 1, 5000, 3 }, { 2589, 20, 120, 10 },
}
mock.replicate = {}
for _, m in ipairs(MARKET) do
	for _ = 1, m[4] do mock.replicate[#mock.replicate + 1] = { itemID = m[1], count = m[2], buyout = m[2] * m[3] } end
end
mock.owned = {}
mock.mail = {}

local function tooltip(id, shift)
	local before = IsShiftKeyDown
	if shift then IsShiftKeyDown = function() return true end end
	local t = mock.newTooltip(mock.link(id))
	mock.tooltipHooks[1](t, { id = id })
	IsShiftKeyDown = before
	return t
end
local function lineWith(t, part)
	for _, l in ipairs(t.lines) do if has(l, part) then return l end end
	return nil
end

-- ------------------------------------------------------------ fresh install
AzerothCapitalDB = nil
local ns = mock.loadAddon("../AzerothCapital")
check(AzerothCapitalAppData == nil, "no data from the app")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")
local N, A, K, T, Q, G, L, E = ns.Native, ns.NativeAuction, ns.NativeCraft, ns.Terminal, ns.Queue, ns.Guard, ns.Leveling, ns.Errands

-- The auction house first: its prices read.
local ah, prof = mock.installBlizzardFrames()
ah:Show()
mock.fire("ADDON_LOADED", "Blizzard_AuctionHouseUI")
mock.fire("AUCTION_HOUSE_SHOW")
mock.fire("REPLICATE_ITEM_LIST_UPDATE")
check(ns.PriceSource(785) == "scan", "the scan read the house's prices")

-- --------------------------------------- before Alchemy has ever been read
do
	local unread = N.UnreadProfessions()
	check(unread.alchemy == "Alchemy" and unread.herbalism == nil, "Alchemy has not been read; Herbalism has no recipes to read")
	-- The materials and the recipes Alchemy may need: one honest line.
	for _, id in ipairs({ 785, 2447, 3371, 2555, 2556 }) do
		local t = tooltip(id)
		check(t.lines[1] and t.lines[1]:find("Open Alchemy once: you may need it", 1, true) == 1, NAMES[id] .. ": open Alchemy once: " .. joined(t.lines))
		check(not lineWith(t, "Sell at") and not lineWith(t, "To a merchant") and not lineWith(t, "Learn it"), NAMES[id] .. ": no word to sell it, nor a guess at what you know: " .. joined(t.lines))
		local s = tooltip(id, true)
		check(not lineWith(s, "A merchant pays more"), NAMES[id] .. ": nor under Shift: " .. joined(s.lines))
	end
	-- A herb not held: the same line, nothing to sell anyway.
	check(has(tooltip(2452).lines[1], "Open Alchemy once"), "a herb not held says it too")
	-- Gear, a potion, and a material Alchemy has no use for: as before.
	check(has(tooltip(15210).lines[1], "Sell it at auction"), "the sword: its usual verdict: " .. joined(tooltip(15210).lines))
	check(not lineWith(tooltip(118), "Open Alchemy"), "a potion: no profession uses it: " .. joined(tooltip(118).lines))
	check(not lineWith(tooltip(10940), "Open Alchemy"), "Strange Dust, an enchanting material: Alchemy has no use for it: " .. joined(tooltip(10940).lines))
	check(tooltip(2589).lines[1] == "Sell 20 to a merchant | 20s", "linen, a cloth Alchemy has no use for: its usual verdict: " .. joined(tooltip(2589).lines))
	-- The lists of things to sell leave them out: the terminal, the posts.
	local stock = {}
	for _, l in ipairs(T.LocalStock()) do stock[l.i] = l end
	check(not stock[785] and not stock[2447] and not stock[765] and not stock[3371] and not stock[2555] and not stock[2556] and not stock[2450], "the terminal's list to sell: none of them")
	check(stock[15210] and stock[15210].action == "sell", "the sword is still there, at auction")
	-- Nothing with a price here is without it: the advice keeps its price
	-- and what the bags hold of it is worth beside it.
	local priced = 0
	for bag = 0, 5 do
		for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID and not info.isBound and ns.GetPrice(info.itemID) then
				local line = tostring(tooltip(info.itemID).lines[1])
				check(line:find("%d+[gsc]$") ~= nil, tostring(NAMES[info.itemID]) .. ": a number on its first line: " .. line)
				priced = priced + 1
			end
		end
	end
	check(priced >= 6, "the bags' priced items looked at: " .. priced)
	check(tooltip(785).lines[1] == "Open Alchemy once: you may need it | 12× 40c = 4s 80c", "a material: one unit, and the twelve in the bags: " .. tooltip(785).lines[1])
	-- A bound copy sells nowhere: no price beside the advice.
	local itemState = ns.ItemState
	ns.ItemState = function() return "bound" end
	check(tooltip(785).lines[1] == "Open Alchemy once: you may need it", "a bound copy: the advice, no price: " .. tooltip(785).lines[1])
	ns.ItemState = itemState
	-- Sell: those items apart, with their prices, never in the list to sell.
	local _, yours = T.LocalStock()
	local apart, total = {}, 0
	for _, l in ipairs(yours) do apart[l.i], total = l, total + l.value end
	check(apart[785] and apart[785].n == 12 and apart[785].value == 12 * apart[785].unit and apart[2555] and not apart[15210], "the materials and recipes, apart, with their prices")
	local lines, title = T.SellLines(12), nil
	for k, l in ipairs(lines) do if has(l[1], "Your professions may use these") then title = k end end
	check(title and title > 1 and lines[title][2] == ns.Money(total) and #lines <= 12, "Sell: their own group after what to sell, with its total: " .. tostring(title and lines[title][2]))
	local short = T.SellLines(4)
	check(#short == 4 and not has(short[1][1], "professions") and has(short[2][1], "professions"), "a short list keeps room for both")
	local posts = A.Posts()
	check(#posts > 0, "something to post all the same")
	for _, e in ipairs(posts) do
		check(not N.UnreadFor(e.i), "no post of a material or recipe Alchemy may need: " .. tostring(NAMES[e.i]))
	end
	-- The gold corners: not on them.
	A.PaintBags()
	local marked = {}
	for _, f in ipairs(mock.bagFrames) do
		for _, b in ipairs(f.buttons) do
			local c = A.Added(b).corner
			local info = C_Container.GetContainerItemInfo(b.bag, b.slot)
			if c and c:IsShown() and info then marked[info.itemID] = true end
		end
	end
	check(marked[15210] and not marked[785] and not marked[2447] and not marked[2555] and not marked[2556] and not marked[3371], "gold corners: the sword, never Alchemy's materials or recipes")
	-- The Next step key puts the sword in the sell window, never the recipe.
	check(A.Next() == "sell", "the key: something to sell")
	local loc = rawget(ah.ItemSellFrame, "location") or rawget(ah.CommoditiesSellFrame, "location")
	local info = loc and C_Container.GetContainerItemInfo(loc.bag, loc.slot)
	check(info and info.itemID == 15210, "the sword, not Recipe: Swiftness Potion: " .. tostring(info and NAMES[info.itemID]))
	-- In Italian.
	ns.SetLanguage("it")
	check(tooltip(785).lines[1]:find("Apri Alchemy una volta: potrebbe servirti", 1, true) == 1, "in Italian: " .. tooltip(785).lines[1])
	check(N.UnreadText({ "Alchimia", "Incantamento" }) == "Apri Alchimia o Incantamento una volta: potrebbe servirti", "two professions: either")
	ns.SetLanguage("en")
	check(N.UnreadText({ "Alchemy", "Enchanting" }) == "Open Alchemy or Enchanting once: you may need it", "in English")
end
ah:Hide()
mock.fire("AUCTION_HOUSE_CLOSED")

-- -------------------------------------------------- Alchemy opened once
prof:Show()
mock.fire("ADDON_LOADED", "Blizzard_Professions")
mock.fire("TRADE_SKILL_SHOW")
do
	check(next(N.UnreadProfessions()) == nil, "read: no profession left unread")
	local need = N.Needed()
	check(need[785] and need[785].kind == "path", "Mageroyal goes into the path")
	check(tooltip(785).lines[1] == "Keep it for your Alchemy path | 12× 40c = 4s 80c" and tooltip(785).lines[2] == string.format("The steps ahead use %d", need[785].n), "Mageroyal: keep it, the path uses it: " .. joined(tooltip(785).lines))
	check(tooltip(785).colors[1].left[1] == 0.85, "in the path's gold")
	check(tooltip(2555).lines[1] == "Learn it for your Alchemy path | 4g" and tooltip(2555).lines[2] == "The path uses it from skill 90", "the recipe: learn it, from 90: " .. joined(tooltip(2555).lines))
	check(not lineWith(tooltip(2447), "Open Alchemy"), "Peacebloom: the real advice now: " .. joined(tooltip(2447).lines))
end

-- ------------------------------------------- the leveling path: next step
do
	local page = prof.CraftingPage
	page.RecipeList.ScrollBox:SetRows({ mock.recipeNode(2330), mock.recipeNode(2331) })
	local pane = K.DetailText(2331)
	check(has(pane, "Next: 42 × Minor Mana Potion, 62 to 90"), "the pane: the next step alone: " .. tostring(pane))
	check(not has(pane, "130") and not has(pane, "To 300") and not has(pane, "To level: 42 crafts"), "no rank and no path to 300 by default: " .. tostring(pane))
	IsShiftKeyDown = function() return true end
	local deeper = K.DetailText(2331)
	IsShiftKeyDown = function() return false end
	check(has(deeper, "62 to 130 needs about") and has(deeper, "To 130: 214 crafts.|r"), "with Shift, the rank's cost and the crafts to where the path ends, no second cost for the same stretch: " .. tostring(deeper))
	check(L.NextText(L.NextRow(select(2, L.Current("alchemy")))) == "Next: 42 × Minor Mana Potion, 62 to 90", "the same words for the next step everywhere")
end
prof:Hide()
mock.fire("TRADE_SKILL_CLOSE")

-- The auction house again: the strip buys for the next step only.
ah:Show()
mock.fire("AUCTION_HOUSE_SHOW")
do
	check(L.Sent() == "alchemy" and L.SentStep() == 90, "the path's next step went on the list by itself, up to 90")
	A.RefreshChips()
	local shown = {}
	for _, e in ipairs(A.shown or {}) do shown[e.i] = e end
	check(shown[785] and shown[765], "the next step's Mageroyal and Silverleaf")
	check(not shown[2450] and not shown[2452] and not shown[2555], "not the later steps' Briarthorn, Swiftthistle or recipe")
	-- As many as the next step takes: Minor Mana Potion's 42 crafts (and
	-- the spare ones that make it sure 19 times in 20), less what is held.
	local _, rows = L.Current("alchemy")
	local step = L.StepRows(rows)
	local auction = L.Shopping(select(1, L.Current("alchemy")), step, L.Sure())
	local want = {}
	for _, e in ipairs(auction) do want[e.i] = e.n end
	check(shown[785].need == want[785] and shown[785].need < 100, "the chip's quantity is the next step's: " .. tostring(shown[785].need))
	-- The line over the strip: the next step; the rank and 300 on its hover.
	check(A.why == "Next: 42 × Minor Mana Potion, 62 to 90" and A.bar.why:GetText() == A.why, "the strip's line: " .. tostring(A.why))
	check(A.horizon and has(A.horizon[1], "62 to 130 needs about") and A.horizon[2] == "To 130: 214 crafts.", "the hover: the rank and the rest of the path: " .. joined(A.horizon))
	check(A.bar.whyHover:IsShown(), "the line can be hovered")
	GameTooltip = mock.newTooltip()
	A.bar.whyHover.OnEnter(A.bar.whyHover)
	check(GameTooltip.lines[1] == A.why and has(GameTooltip.lines[2], "62 to 130") and has(GameTooltip.lines[3], "To 130: "), "its tooltip: " .. joined(GameTooltip.lines))
	-- Chosen explicitly (the profession panel's button), the whole path.
	local path, all = L.Current("alchemy")
	L.SendToBuy(path, "alchemy", all)
	local lines = {}
	for _, l in ipairs(L.BuyLines(Q.BoughtSince)) do lines[l.i] = l end
	check(L.SentStep() == nil and lines[2450] and lines[2452], "the whole path when the player sends it: Briarthorn and Swiftthistle too")
	L.ClearBuy()
end

-- ------------------------------------------------- one valuation per item
-- (The deposit rate at the engine's schedule: the simulated sell window's
-- deposit, recorded by the key above, is no real one.)
AzerothCapitalDB.depositRate = nil
do
	-- The sword: one listing at 6s (under a merchant's 9s), the next at
	-- 80s. The one valuation reads past the bait: 80s less the cut and the
	-- deposits expected to be lost.
	local v = G.Outlet(15210)
	local de = ns.Disenchant.Advice(15210, mock.link(15210))
	check(v.ask == 8000 and v.outlet == "auction" and v.auction == de.value.auction and v.merchant == 900, "the sword's valuation is the disenchant line's: " .. tostring(v.auction) .. " " .. tostring(de.value.auction))
	local t = tooltip(15210)
	check(t.lines[1] == "Sell it at auction | ~" .. ns.Coins(v.auction), "the verdict line: " .. joined(t.lines))
	local s = tooltip(15210, true)
	check(lineWith(s, "Auction ~" .. ns.Coins(v.auction) .. " net · merchant 9s"), "the options under Shift: " .. joined(s.lines))
	check(not lineWith(s, "A merchant pays more") and not lineWith(s, "To a merchant"), "the Shift details say the same: " .. joined(s.lines))
	check(lineWith(s, "Price | 600c  |cff888888value 8000c|r"), "the cheapest listing beside the value read past it: " .. joined(s.lines))
	local stock
	for _, l in ipairs(T.LocalStock()) do if l.i == 15210 then stock = l end end
	check(stock and stock.action == "sell", "and the list to sell: at auction")
	-- Linen: 1s 20c at auction, a merchant's 1s. After the cut and the
	-- deposits expected to be lost the house nets less: to a merchant, in
	-- the verdict, under Shift (the same figures), and no corner or key.
	local lin = G.Outlet(2589)
	check(lin.outlet == "merchant" and lin.auction < lin.merchant, "linen: the merchant pays more by the one valuation")
	check(tooltip(2589).lines[1] == "Sell 20 to a merchant | 20s", "its verdict: " .. joined(tooltip(2589).lines))
	check(lineWith(tooltip(2589, true), "A merchant pays more | 100c  |cff888888at auction " .. lin.auction .. "c net|r"), "its Shift line, the same figures: " .. joined(tooltip(2589, true).lines))
	local posts = A.Posts()
	check(#posts > 0 and posts[1].i == 15210, "the posts: the sword first: " .. tostring(posts[1] and NAMES[posts[1].i]))
	for _, e in ipairs(posts) do check(e.i ~= 2589, "no post of linen: a merchant pays more") end
	check(not A.SellNow()[2589], "no gold corner on linen")
	-- The price paid beside what it nets today: the same valuation.
	check(ns.Paid(2589) == nil or has(ns.PaidLine(2589), ns.Coins(lin.revenue)), "what it nets today is the valuation's")
end

-- -------------------------------------------------- gold corners: five
do
	-- The app's plan says to sell seven items of the bags: the corners go
	-- on the five that bring the most gold.
	AzerothCapitalAppData = {
		version = 3, generated = mock.now - 600, market = ns.Scan.Market(),
		prices = {}, shopping = {}, deals = {}, carry = {}, crafts = {}, routes = {}, notices = {},
		posts = {
			{ i = 2447, n = 40, min = 15, normal = 18, max = 30, name = "Peacebloom" },
			{ i = 765, n = 14, min = 12, normal = 15, max = 30, name = "Silverleaf" },
			{ i = 785, n = 12, min = 30, normal = 40, max = 60, name = "Mageroyal" },
			{ i = 2450, n = 9, min = 30, normal = 35, max = 60, name = "Briarthorn" },
			{ i = 15210, n = 1, min = 6000, normal = 8000, max = 9000, name = "Raider Shortsword" },
			{ i = 3371, n = 10, min = 1, normal = 6, max = 9, name = "Empty Vial" },
			{ i = 2556, n = 1, min = 2000, normal = 3000, max = 4000, name = "Recipe: Minor Rejuvenation Potion" },
		},
	}
	ns.Touch()
	-- What this character's Alchemy path uses is not posted, whatever the
	-- plan says: it would be bought again.
	local needed = ns.Native.NeededNow()
	check(needed[785] and needed[785].kind == "path", "the path uses Mageroyal")
	for _, e in ipairs(A.Posts()) do check(not needed[e.i], "kept for the path, not posted: " .. tostring(NAMES[e.i])) end
	-- With no profession that uses them, all seven.
	local professions = ns.Char().professions
	ns.Char().professions = {}
	ns.Touch()
	mock.now = mock.now + 2
	local posts = A.Posts()
	check(#posts == 7, "seven posts: " .. #posts)
	for k = 2, #posts do check(posts[k - 1].net >= posts[k].net, "the most gold first") end
	A.PaintBags()
	local marked, slots = {}, 0
	for _, f in ipairs(mock.bagFrames) do
		for _, b in ipairs(f.buttons) do
			local c = A.Added(b).corner
			local info = C_Container.GetContainerItemInfo(b.bag, b.slot)
			if c and c:IsShown() and info then marked[info.itemID] = true slots = slots + 1 end
		end
	end
	local n = 0
	for _ in pairs(marked) do n = n + 1 end
	check(n == 5, "five items marked: " .. n)
	for k, e in ipairs(posts) do
		if k <= 5 then check(marked[e.i], "one of the five worth most: " .. tostring(NAMES[e.i])) else check(not marked[e.i], "not the rest: " .. tostring(NAMES[e.i])) end
	end
	check(A.marked == slots and slots <= 6, "the slots of those five only (Peacebloom fills two): " .. slots)
	-- The key posts the one worth most first.
	ah.ItemSellFrame.location, ah.CommoditiesSellFrame.location = nil, nil
	A.lastSell = nil
	check(A.Next() == "sell", "the key: a post")
	local loc = rawget(ah.ItemSellFrame, "location") or rawget(ah.CommoditiesSellFrame, "location")
	local info = loc and C_Container.GetContainerItemInfo(loc.bag, loc.slot)
	check(info and info.itemID == posts[1].i, "the one worth most first: " .. tostring(info and NAMES[info.itemID]))
	-- Writing in the game's windows off (by hand, or after a blocked
	-- action): the key says the step in the middle of the screen, and puts
	-- nothing in the game's sell window.
	ah.ItemSellFrame.location, ah.CommoditiesSellFrame.location = nil, nil
	AzerothCapitalDB.settings.writeBoxes = false
	mock.onScreen = {}
	check(A.Next() == "off", "writing off: the key does nothing in the game's window")
	check(rawget(ah.ItemSellFrame, "location") == nil and rawget(ah.CommoditiesSellFrame, "location") == nil, "nothing put in the sell window")
	check(has(table.concat(mock.onScreen, " "), "Prossimo: metti in vendita") or has(table.concat(mock.onScreen, " "), "Next: sell"), "the step said instead: " .. table.concat(mock.onScreen, " "))
	AzerothCapitalDB.settings.writeBoxes = nil
	AzerothCapitalAppData = nil
	ns.Touch()
	ns.Char().professions = professions
	ns.Touch()
end
ah:Hide()
mock.fire("AUCTION_HOUSE_CLOSED")

-- ------------------------------------------------------------ tooltip lines
do
	-- No verdict: no title line, the price and the hint.
	local t = tooltip(10940)
	check(#t.lines == 3 and t.lines[1] == "Price | 800c" and t.lines[2] == "About 3 sell a day (estimate from how many auctions there are)" and t.lines[3] == "|cff666666Shift: details|r" and not lineWith(t, "Azeroth Capital"), "nothing to do with it: the price, how many sell and how that is known, no title line, the hint: " .. joined(t.lines))
	-- Prices of just now: where they come from only with Shift.
	check(not lineWith(t, "Data: "), "a scan of just now: no source line without Shift")
	local s = tooltip(10940, true)
	check(s.lines[#s.lines] == "|cff666666Data: your scan just now|r", "with Shift, last: " .. joined(s.lines))
	-- Every tooltip of the bags: one to three lines without Shift.
	for id in pairs(counts) do
		local x = tooltip(id)
		check(#x.lines >= 1 and #x.lines <= 3, NAMES[id] .. ": one to three lines: " .. joined(x.lines))
	end
	-- Prices over two hours old: the source said without Shift, in amber.
	mock.now = mock.now + 3 * 3600
	ns.Touch()
	t = tooltip(10940)
	check(t.lines[#t.lines] == "|cff666666Shift: details|r | prices 3 h old", "old prices: how old, in amber beside the hint, without Shift: " .. joined(t.lines))
	mock.now = mock.now - 3 * 3600
	ns.Touch()
	-- (The key above put a post in the simulated sell window: its deposit
	-- is no real one.)
	AzerothCapitalDB.depositRate = nil
	-- A bargain and where it sells again: one line. Goggles bought at 8s
	-- 43c at most; a merchant pays 10s 12c, more than the house nets.
	AzerothCapitalAppData = {
		version = 3, generated = mock.now - 600, market = ns.Scan.Market(),
		prices = { [4368] = { 570, 572, 1000 } }, shopping = {}, posts = {}, carry = {}, crafts = {}, routes = {}, notices = {},
		deals = { { i = 4368, n = 1, max = 843, sell = 1012, name = "Flying Tiger Goggles" } },
	}
	ns.Touch()
	t = tooltip(4368)
	check(t.lines[1] == "Buy up to 1, max 8s 43c | +1s 18c" and t.lines[2] == "A bargain: sell it again at 10s 12c" and #t.lines == 3, "the bargain: what it earns at its most, then where it sells again: " .. joined(t.lines))
	check(not lineWith(t, "Sell it to a merchant") and not lineWith(t, "Merchant"), "no second line for the merchant: " .. joined(t.lines))
	s = tooltip(4368, true)
	check(lineWith(s, "Sell it to a merchant | Merchant 10s 12c · auction ~") and not lineWith(s, "A merchant pays more"), "under Shift the options, once: " .. joined(s.lines))
	-- Without gear's disenchant line: a bargain whose resale a merchant
	-- pays more for says so on the same line.
	AzerothCapitalAppData.deals = { { i = 2589, n = 5, max = 90, sell = 100, name = "Linen Cloth" } }
	ns.Touch()
	check(#ns.Queue.AppDeals() == 0, "a newer scan saw it over the most to pay: no bargain")
	local linen = ns.db.scan.items[2589]
	ns.db.scan.items[2589] = { 80, 5, 1, linen[4], { 80, 5 } }
	ns.Touch()
	t = tooltip(2589)
	check(t.lines[1] == "Buy up to 5, max 90c | +25c" and t.lines[2] == "A bargain: sell it again at 1s", "a bargain to sell to a merchant: " .. joined(t.lines))
	s = tooltip(2589, true)
	check(lineWith(s, "A merchant pays more | 100c"), "the merchant against the auction house under Shift: " .. joined(s.lines))
	ns.db.scan.items[2589] = linen
	AzerothCapitalAppData = nil
	ns.Touch()
end

-- ------------------------------------------------- the mail, out of sight
do
	-- Two auction letters and one from a player: collected by itself, the
	-- panel never shows.
	mock.mail = {
		{ money = 4275, daysLeft = 29.5, items = {}, invoice = { "seller", "Peacebloom", "Somebuyer", 4500, 4500, 90, 225, 0, 0, 0, 20 } },
		{ money = 0, daysLeft = 20, items = { { itemID = 785, count = 10 } }, invoice = { "buyer", "Mageroyal", "Someseller", 400, 400, 0, 0, 0, 0, 0, 10 } },
		{ money = 0, daysLeft = 10, items = {}, sender = "Friend", subject = "hi", player = true },
	}
	-- (The panel exists from an earlier visit: every Show is counted.)
	mock.fire("MAIL_SHOW")
	mock.fire("MAIL_CLOSED")
	local panel = AzerothCapitalMailPanel
	local shows = 0
	local show = panel.Show
	panel.Show = function(self) shows = shows + 1 return show(self) end
	mock.mail = {
		{ money = 4275, daysLeft = 29.5, items = {}, invoice = { "seller", "Peacebloom", "Somebuyer", 4500, 4500, 90, 225, 0, 0, 0, 20 } },
		{ money = 0, daysLeft = 20, items = { { itemID = 785, count = 10 } }, invoice = { "buyer", "Mageroyal", "Someseller", 400, 400, 0, 0, 0, 0, 0, 10 } },
		{ money = 0, daysLeft = 10, items = {}, sender = "Friend", subject = "hi", player = true },
	}
	mock.fire("MAIL_SHOW")
	mock.fire("MAIL_INBOX_UPDATE")
	check(E.MailCount() == 0 and #mock.mail == 1 and mock.mail[1].player, "collected by itself, the player's letter left")
	check(shows == 0 and not panel:IsShown(), "all went well: the panel never showed: " .. shows)
	mock.fire("MAIL_CLOSED")
	-- Bags full: something is left, the panel says so.
	mock.mail[#mock.mail + 1] = { money = 0, daysLeft = 10, items = { { itemID = 2447, count = 5 } } }
	mock.freeSlots = 0
	mock.fire("MAIL_SHOW")
	check(E.MailCount() == 1 and panel:IsShown() and has(panel.status:GetText(), "Bags full") and panel.button:GetText() == "Collect all", "something left: the panel, why, and its button: " .. tostring(panel.status:GetText()))
	mock.freeSlots = nil
	panel.button:Click()
	check(E.MailCount() == 0, "the button collects the rest")
	mock.fire("MAIL_CLOSED")
	-- A run that goes wrong shows it too.
	mock.mail[#mock.mail + 1] = { money = 300, daysLeft = 10, items = {} }
	local take = TakeInboxMoney
	TakeInboxMoney = function() error("broken") end
	shows = 0
	mock.fire("MAIL_SHOW")
	check(shows > 0 and panel:IsShown() and has(panel.status:GetText(), "press Collect all"), "something went wrong: the panel says so: " .. tostring(panel.status:GetText()))
	TakeInboxMoney = take
	mock.fire("MAIL_CLOSED")
	mock.mail = {}
	AzerothCapitalDB.errors = nil
end

-- ------------------------------------------- the first ten minutes: a goal
-- With the prices read and a goal chosen, still at the auction house, the
-- first step is one that earns within ten minutes from what the character
-- already has: its bags posted there. Then the ten minutes of farming the
-- odds need, and the merchant. It is the one action of Today, and its
-- button puts the first item in the game's sell window (posting stays the
-- player's click).
do
	local G, H = ns.Goal, ns.Home
	local violations = #mock.violations
	AuctionHouseFrame:Show()
	local was = ns.Session.at
	ns.Session.at = "auction"
	ns.Touch()
	check(G.Set(100 * 10000, 7, "usual"), "a goal: 100g in a week")
	ns.Touch()
	local card = G.Card()
	local first = card.steps[1]
	check(first and first.place == "auction" and has(first.text, "Auction house: Post ") and has(first.text, "from your bags (~") and first.gold > 0 and first.minutes <= 10,
		"the first step earns within ten minutes: " .. tostring(first and first.text) .. " in " .. tostring(first and first.minutes) .. " min")
	check(card.steps[2] and card.steps[2].measure and has(card.steps[2].text, "Measure: "), "then the ten minutes that give the odds: " .. tostring(card.steps[2] and card.steps[2].text))
	check(card.steps[3] and card.steps[3].place == "merchant" and has(card.steps[3].text, "Sell 20 items to a merchant (~"), "then what a merchant pays more for: " .. tostring(card.steps[3] and card.steps[3].text))
	local hero = H.Hero()
	check(hero.source == "goal" and hero.step == first and has(hero.title, "Auction house: Post ") and has(hero.figures, "About") and has(hero.detail, "the auction house's prices"),
		"it is the one action of Today, with where its figure comes from: " .. tostring(hero.title) .. " · " .. tostring(hero.detail))
	local action, o = H.StepAction(first, card.acts)
	check(action and action.kind == "action" and action.label == "Put it in the sell window" and o.kind == "sell" and o.item ~= nil,
		"at the auction house: its button puts the first item in the sell window: " .. tostring(action and action.label))
	check(#mock.violations == violations, "choosing a goal and drawing its steps buys, posts and crafts nothing")
	G.Clear()
	ns.Touch()
	check(H.Hero().source ~= "goal", "no goal: the one action is the guide's or the list's again")
	ns.Session.at = was
end

check(#mock.violations == 0, "nothing bought, posted or cancelled by the addon itself")
io.write(string.format("first session tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
