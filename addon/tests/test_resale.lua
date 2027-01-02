-- Two trades beside the bargains, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_resale.lua
--
-- From a merchant to the auction house (Resale.lua): the labels on the
-- game's merchant window and the line in an item's tooltip, by the one
-- valuation (a scan of this house, its sales a day), limited supply,
-- unknown sales a day (nothing), the buyback tab and the pages, the app's
-- `resales`, the guide's task and its place, never the merchant errand's
-- purchase, the terminal's rows; the self-test when the client lacks what
-- it reads. Buying gear to disenchant it (Disenchant.lua): from the scan
-- for an enchanter (skill high or low), the chip's purpose and dot, the
-- guide's two tasks, the app's `de` deals, never posted afterwards.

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
local function joined(lines) return table.concat(lines or {}, " / ") end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
mock.installBlizzardFrames()
local R, D, N, Q, S, A, T = ns.Resale, ns.Disenchant, ns.Native, ns.Queue, ns.Session, ns.NativeAuction, ns.Terminal
local MARKET = ns.Scan.Market()
local DAY = 86400
local today = math.floor(mock.now / DAY)

-- ---------------------------------------------------------------- items
local RECIPE, THREAD, FLUX, SPICE, FAR = 990201, 990202, 990203, 990204, 990211
local HELM, SOUL, LESSER_MYSTIC, SMALL_GLOWING = 990101, 11083, 11134, 11138
-- name, quality, ilvl, min level, stack, what a merchant pays, class, subclass, bind, slot
mock.itemInfo[RECIPE] = { "Formula: Demo Enchant", 2, 30, 0, 1, 1000, 9, 8, 0 }
mock.itemInfo[THREAD] = { "Demo Thread", 1, 5, 0, 20, 5, 7, 5, 0 }
mock.itemInfo[FLUX] = { "Demo Flux", 1, 5, 0, 20, 100, 7, 11, 0 }
mock.itemInfo[SPICE] = { "Demo Spice", 1, 5, 0, 20, 2, 7, 8, 0 }
mock.itemInfo[FAR] = { "Demo Far Reagent", 1, 5, 0, 20, 2, 7, 5, 0 }
mock.itemInfo[HELM] = { "Demo Scaled Helm", 2, 33, 28, 1, 900, 4, 3, 2, "INVTYPE_HEAD" }
mock.itemInfo[SOUL] = { "Soul Dust", 1, 30, 0, 20, 0, 7, 12, 0 }
mock.itemInfo[LESSER_MYSTIC] = { "Lesser Mystic Essence", 2, 35, 0, 10, 0, 7, 12, 0 }
mock.itemInfo[SMALL_GLOWING] = { "Small Glowing Shard", 2, 35, 0, 20, 0, 7, 12, 0 }
for _, id in ipairs({ RECIPE, THREAD, FLUX, SPICE, FAR, HELM, SOUL, LESSER_MYSTIC, SMALL_GLOWING }) do mock.cachedItems[id] = true end
local names = { [RECIPE] = "Formula: Demo Enchant", [THREAD] = "Demo Thread", [HELM] = "Demo Scaled Helm", [FAR] = "Demo Far Reagent" }
C_Item.GetItemNameByID = function(id) return names[id] end
local counts = {}
C_Item.GetItemCount = function(id) return counts[id] or 0 end

-- A merchant of this faction: a recipe in limited supply, thread by five,
-- flux the house sells for less, spice nobody is known to buy, a Favor
-- reward, and on its second page a far reagent.
local NPC = 990300
mock.npc = { guid = "Creature-0-1-0-1-" .. NPC .. "-0000", name = "Mercante (demo)" }
mock.merchant = {
	{ itemID = RECIPE, price = 4000, stackCount = 1, numAvailable = 3 },
	{ itemID = THREAD, price = 100, stackCount = 5, numAvailable = -1 },
	{ itemID = FLUX, price = 5000, stackCount = 1, numAvailable = -1 },
	{ itemID = SPICE, price = 10, stackCount = 1, numAvailable = -1 },
	{ itemID = 271621, price = 0, stackCount = 1, numAvailable = -1, hasExtendedCost = true, cost = { { 1000, "|cffffffff|Hcurrency:3402:0|h[Merchant's Favor]|h|r" } } },
}
for k = 6, 10 do mock.merchant[k] = { itemID = 3371, price = 20, stackCount = 1, numAvailable = -1 } end
mock.merchant[11] = { itemID = FAR, price = 10, stackCount = 1, numAvailable = -1 }

-- The house's last scan, and a week of sales between scans: the recipe
-- sells 8 a day at 90s, the thread 40 at 1s, the flux at 40s; the spice is
-- on sale and nobody is known to buy it (not in the record).
local function scan(items)
	AzerothCapitalDB.scan = { at = mock.now - 60, market = MARKET, listings = 10, items = items }
end
local function sales(list)
	-- 188 hours watched: with the four of the starting figure (History.lua),
	-- eight days, so that eight times s[3] units make s[3] a day.
	local h = { day = today, hours = { [today] = 20 }, items = {} }
	for d = today - 7, today - 1 do h.hours[d] = 24 end
	for id, s in pairs(list) do h.items[id] = string.format("%d:%d:%d:%d:%d", today, s[1], s[1], s[2], s[3] * 8) end
	AzerothCapitalDB.history = { [MARKET] = h }
end
local ITEMS = {
	[RECIPE] = { 9000, 4, 4, 9000, { 9000, 4 } },
	[THREAD] = { 100, 60, 10, 100, { 100, 60 } },
	[FLUX] = { 4000, 30, 6, 4000, { 4000, 30 } },
	[SPICE] = { 900, 40, 4, 900, { 900, 40 } },
	[FAR] = { 300, 100, 5, 300, { 300, 100 } },
	[HELM] = { 5000, 4, 4, 5000, { 5000, 1, 6000, 2, 8000, 1 } },
	[SOUL] = { 2105, 900, 30, 2105, { 2105, 900 } },
	[LESSER_MYSTIC] = { 11052, 300, 20, 11052, { 11052, 300 } },
	[SMALL_GLOWING] = { 21052, 50, 10, 21052, { 21052, 50 } },
}
scan(ITEMS)
sales({ [RECIPE] = { 9000, 4, 8 }, [THREAD] = { 100, 60, 40 }, [FLUX] = { 4000, 30, 10 }, [FAR] = { 300, 100, 20 }, [HELM] = { 5000, 4, 1 },
	[SOUL] = { 2105, 900, 120 }, [LESSER_MYSTIC] = { 11052, 300, 30 }, [SMALL_GLOWING] = { 21052, 50, 4 } })

-- ------------------------------------------------------ the merchant
do
	check(N.by["merchant:labels"].state == "waiting" or N.by["merchant:labels"].state == "off", "before a merchant: not attached yet")
	mock.openMerchant()
	check(N.by["merchant:labels"].state == "attached" and N.by["merchant:tooltip"].state == "attached", "the merchant's hooks attach: " .. tostring(N.by["merchant:labels"].why))
	check(AzerothCapitalDB.merchants[NPC] and AzerothCapitalDB.merchants[NPC].name == "Mercante (demo)", "the merchant's goods are recorded as before")

	-- The recipe: 90s at auction, less the 5 % cut (4s 50c) and the
	-- deposits expected to be lost (60 % of 10s a listing, sold 8 a day, one
	-- listing in two expiring: 5s 25c), less 40s: +40s 25c a unit.
	local o = R.At(1)
	check(o and o.buy == 4000 and o.net == 8025 and o.profit == 4025 and math.floor(o.sold) == 8 and o.lim == 3 and o.n == 2, "the recipe by the one valuation: " .. (o and string.format("%s %s %s %s %s %s", o.buy, o.net, o.profit, o.sold, tostring(o.lim), o.n) or "nil"))
	local label = R.Added(MerchantItem1ItemButton)
	check(label and label:IsShown() and label:GetText() == "|cff66db80+40s 25c all'asta|r", "its button's label: " .. tostring(label and label:GetText()))
	-- Thread by five at 1s: 20c a unit, 1s at auction: 95c less the
	-- deposits, still more than 20c.
	local thread = R.At(2)
	check(thread and thread.buy == 20 and thread.profit > 0 and R.Added(MerchantItem2ItemButton):IsShown(), "a stack of five: the price of a unit, rounded up: " .. tostring(thread and thread.buy))
	-- The flux costs more than the house nets; the spice's sales are
	-- unknown; the Favor reward is no gold price: no label, nothing guessed.
	check(R.At(3) == nil and not (R.Added(MerchantItem3ItemButton) and R.Added(MerchantItem3ItemButton):IsShown()), "a loss: no label")
	check(R.At(4) == nil and not (R.Added(MerchantItem4ItemButton) and R.Added(MerchantItem4ItemButton):IsShown()), "unknown sales a day: no label")
	check(R.At(5) == nil and R.Added(MerchantItem5ItemButton) == nil, "a Favor reward: no label")
	check(R.shown == 2, "two labels on the first page: " .. tostring(R.shown))

	-- The tooltip: its head says it (what to do, the profit of a unit, its
	-- sales and what is left), the whole line under Shift.
	GameTooltip:SetMerchantItem(1)
	local L = GameTooltip.lines
	check(L[1] == "Compra 2, rivendili all'asta | +40s 25c l'uno" and L[2] == "Se ne vendono circa 8 al giorno, ne ha ancora 3" and L[3] == "|cff666666Maiusc: dettagli|r" and #L == 3,
		"the recipe's tooltip, the same structure as any item's: " .. joined(L))
	check(GameTooltip.colors[1].left[2] == 0.86 and GameTooltip.colors[1].right[2] == 0.86, "green: it earns")
	IsShiftKeyDown = function() return true end
	GameTooltip:SetMerchantItem(1)
	IsShiftKeyDown = function() return false end
	check(has(joined(GameTooltip.lines), "Rivendilo all'asta: +40s 25c netti l'uno, se ne vendono circa 8 al giorno, ne ha ancora 3 · compra 2"), "the whole line under Shift: " .. joined(GameTooltip.lines))
	GameTooltip:SetMerchantItem(4)
	check(not has(joined(GameTooltip.lines), "Rivendilo") and not has(joined(GameTooltip.lines), "rivendili"), "none on the spice: " .. joined(GameTooltip.lines))
	-- The same item in the bags, the merchant still open: no offer (its
	-- owner is no button of the merchant's page).
	local bagTip = mock.newTooltip(mock.link(RECIPE))
	mock.tooltipHooks[1](bagTip, { id = RECIPE })
	check(not has(joined(bagTip.lines), "rivendili"), "in the bags: no word to buy it from the merchant: " .. joined(bagTip.lines))
	-- The block off: the merchant's one line, as before.
	ns.db.settings.tooltip = false
	GameTooltip:SetMerchantItem(1)
	check(GameTooltip.lines[#GameTooltip.lines] == "Rivendilo all'asta: +40s 25c netti l'uno, se ne vendono circa 8 al giorno, ne ha ancora 3 · compra 2", "the item tooltips off: the line alone: " .. joined(GameTooltip.lines))
	ns.db.settings.tooltip = true
	ns.SetLanguage("en")
	GameTooltip:SetMerchantItem(1)
	check(GameTooltip.lines[1] == "Buy 2, resell them at auction | +40s 25c each" and GameTooltip.lines[2] == "About 8 sell a day, 3 left", "in English: " .. joined(GameTooltip.lines))
	mock.merchantPage(1)
	check(R.Added(MerchantItem1ItemButton):GetText() == "|cff66db80+40s 25c at auction|r", "the label in English")
	ns.SetLanguage("it")

	-- The second page: its own items get the labels.
	mock.merchantPage(2)
	check(MerchantItem1ItemButton:GetID() == 11 and R.Added(MerchantItem1ItemButton):IsShown() and has(R.Added(MerchantItem1ItemButton):GetText(), "all'asta"), "page two: the far reagent's label on the first button")
	check(not R.Added(MerchantItem2ItemButton):IsShown(), "the recipe's label does not stay on the second button")
	mock.merchantPage(1)
	check(R.Added(MerchantItem1ItemButton):IsShown() and R.Added(MerchantItem2ItemButton):IsShown(), "back to page one")
	-- The buyback tab: nothing.
	mock.merchantTab(2)
	check(not R.Added(MerchantItem1ItemButton):IsShown() and not R.Added(MerchantItem2ItemButton):IsShown() and R.shown == 0, "the buyback tab: no labels")
	mock.merchantTab(1)
	check(R.shown == 2, "the merchant's tab again: the labels")
	-- The last one sold: no label.
	mock.merchant[1].numAvailable = 0
	mock.merchantPage(1)
	check(not R.Added(MerchantItem1ItemButton):IsShown(), "none left: no label")
	mock.merchant[1].numAvailable = 3
	mock.merchantPage(1)
	mock.closeMerchant()
	check(not R.Added(MerchantItem1ItemButton):IsShown() and not R.Added(MerchantItem2ItemButton):IsShown(), "the window closed: the labels go")
	check(#mock.bought == 0, "nothing bought: the click is the player's")
end

-- ------------------------------ without the app: the merchants seen
do
	local list = R.List()
	check(#list == 3 and list[1].i == RECIPE and list[1].m == "Mercante (demo)" and list[1].npc == NPC, "the merchants seen give the list, the recipe first: " .. #list .. " " .. tostring(list[1] and list[1].i))
	-- The guide: one task, at the merchant, the way there.
	local task
	for _, t in ipairs(S.Tasks()) do if t.key == "resale" then task = t end end
	check(task and task.title == "Compra 2 Formula: Demo Enchant da Mercante (demo) e rivendili all'asta" and task.place == "merchant" and task.item == RECIPE, "the guide's task: " .. tostring(task and task.title))
	local place = S.PlaceFor("merchant", RECIPE)
	check(place and place.id == NPC, "the merchant who sells it is the place")
	local b = S.ButtonFor(task)
	check(b.kind == "go" and b.place and b.place.id == NPC, "Take me there finds the merchant: " .. tostring(b.kind))
	-- The terminal's Today.
	local rows = T.DealLines(5)
	local row
	for _, r in ipairs(rows) do if r[3] == RECIPE then row = r end end
	-- (The terminal's coins are the game's own textures: the mock writes «4025c».)
	check(row and has(row[1], "Dal mercante all'asta") and has(row[1], "2× Formula: Demo Enchant") and has(row[2], "Mercante (demo)") and has(row[2], "+4025c"), "a Merchant to auction row: " .. tostring(row and (row[1] .. " | " .. row[2])))
	check(row and has(joined(row[4]), "compra 2 da Mercante (demo) a 4000c l'uno") and has(joined(row[4]), "restano 8025c l'uno, 4025c in più") and has(joined(row[4]), "Se ne vendono circa 8 al giorno"), "its tooltip: " .. tostring(row and joined(row[4])))
	-- Another faction's merchant: not for this character.
	AzerothCapitalDB.merchants[NPC].faction = "Horde"
	mock.now = mock.now + 1
	scan(ITEMS) -- (a newer scan: the list is worked out again)
	check(#R.OwnLines() == 0, "a Horde merchant: nothing for an Alliance character")
	AzerothCapitalDB.merchants[NPC].faction = "Alliance"
	mock.now = mock.now + 1
	scan(ITEMS)
	-- In English.
	ns.SetLanguage("en")
	check(R.TaskText(R.List()[1]) == "Buy 2 Formula: Demo Enchant from Mercante (demo) and resell them at auction", "the task in English")
	ns.SetLanguage("it")
end

-- ------------- the build an offer was seen under, and a character's price
-- Prices change with the client's builds (on 9 December six reagents went
-- from 10g to 2g): what was seen under an older build, or before builds
-- were kept, is not used until the merchant is seen again. A character
-- keeps the price it saw itself (reputation discounts); another one the
-- latest seen.
do
	local m = AzerothCapitalDB.merchants[NPC]
	local me = UnitGUID("player")
	check(m.b == "1.60.1.71309" and m.c == me, "the visit keeps the client's version and build and who saw it: " .. tostring(m.b) .. " " .. tostring(m.c))
	check(R.CompareBuilds("1.60.1.71309", "1.60.1.71400") == -1 and R.CompareBuilds("1.60.10", "1.60.9") == 1 and R.CompareBuilds("1.60.1", "1.60.1.71309") == -1, "builds compare number by number")
	local function recipe()
		for _, o in ipairs(R.OwnLines()) do if o.i == RECIPE then return o end end
		return nil
	end
	local function again() mock.now = mock.now + 1 scan(ITEMS) end
	check(recipe() and recipe().buy == 4000, "seen under this build: in use")
	-- A hotfix build of the same game version: the prices seen before it
	-- still hold (hotfixes come every day or two).
	local build = GetBuildInfo
	GetBuildInfo = function() return "1.60.1", "71400", "Dec 9 2026", 16001 end
	again()
	check(recipe() and recipe().buy == 4000, "a hotfix build of the same version: still in use")
	-- A new game version: the prices seen before it are not used.
	GetBuildInfo = function() return "1.60.2", "71500", "Jan 9 2027", 16001 end
	again()
	check(#R.OwnLines() == 0, "a new game version: nothing until the merchant is seen again")
	-- Seen again under it: back.
	mock.openMerchant()
	mock.closeMerchant()
	again()
	check(recipe() and AzerothCapitalDB.merchants[NPC].b == "1.60.2.71500", "seen again under the new version: in use")
	GetBuildInfo = build
	mock.openMerchant()
	mock.closeMerchant()
	again()
	-- Seen before builds were kept: the same.
	m = AzerothCapitalDB.merchants[NPC]
	m.b = nil
	again()
	check(#R.OwnLines() == 0, "a merchant seen before builds were kept: read again at the next visit")
	m.b = "1.60.1.71309"
	-- Another character comes (no discount: 50s), after this one saw it at
	-- 40s: its price moves to `own`, and this character keeps it.
	mock.merchant[1].price = 5000
	mock.player.guid = "Player-1-0000A1B2"
	mock.openMerchant()
	mock.closeMerchant()
	m = AzerothCapitalDB.merchants[NPC]
	check(m.c == "Player-1-0000A1B2" and m.items[1].p == 5000 and m.own and m.own[me] and m.own[me].p[RECIPE] == 4000 and m.own[me].b == "1.60.1.71309", "the previous visitor's own prices are kept")
	again()
	check(recipe() and recipe().buy == 5000, "for the other character: the price it saw (50s)")
	mock.player.guid = me
	again()
	check(recipe() and recipe().buy == 4000, "for this one: its own (40s)")
	-- Its own price from an older build is not used: the latest seen.
	m.own[me].b = "1.60.0.70000"
	again()
	check(recipe() and recipe().buy == 5000, "its own price of an older build: the latest seen instead")
	-- This character comes back: its visit is the latest, no copy of it in `own`.
	mock.merchant[1].price = 4000
	mock.openMerchant()
	mock.closeMerchant()
	m = AzerothCapitalDB.merchants[NPC]
	check(m.c == me and m.own and m.own[me] == nil and m.own["Player-1-0000A1B2"] and m.own["Player-1-0000A1B2"].p[RECIPE] == 5000, "back again: the other character's price kept, never this one's twice")
	m.own = nil
	again()
end

-- ----------------------------------------------- the app's resales
local guid = UnitGUID("player")
local function appData(extra)
	local d = {
		generated = mock.now - 600, market = MARKET, prices = { [RECIPE] = { 9000, 9000, 80 } }, deals = {}, posts = {}, shopping = {}, crafts = {},
		chars = { [guid] = { shopping = {}, posts = {}, crafts = {}, resales = {
			{ i = RECIPE, name = "Formula: Demo Enchant", n = 3, buy = 4000, sell = 9000, net = 8300, npc = NPC, m = "Mercante (demo)", lim = 3 },
		} } },
	}
	for k, v in pairs(extra or {}) do d[k] = v end
	AzerothCapitalAppData = d
end
do
	appData({ shopping = { { i = 3371, n = 10, cost = 200, max = 21, vendor = true, name = "Empty Vial" } } })
	AzerothCapitalAppData.chars[guid].shopping = AzerothCapitalAppData.shopping
	mock.openMerchant()
	-- The app's numbers for the recipe at this merchant: 83s net, +43s.
	local label = R.Added(MerchantItem1ItemButton)
	check(label:IsShown() and label:GetText() == "|cff66db80+43s all'asta|r", "the app's figures on the label: " .. tostring(label:GetText()))
	GameTooltip:SetMerchantItem(1)
	check(GameTooltip.lines[1] == "Compra 3, rivendili all'asta | +43s l'uno" and GameTooltip.lines[2] == "Se ne vendono circa 8 al giorno, ne ha ancora 3", "the app's line: " .. joined(GameTooltip.lines))
	-- The guide: its task, the merchant's place.
	local task
	for _, t in ipairs(S.Tasks()) do if t.key == "resale" then task = t end end
	check(task and task.title == "Compra 3 Formula: Demo Enchant da Mercante (demo) e rivendili all'asta" and task.place == "merchant" and task.item == RECIPE, "the app's resale in the guide: " .. tostring(task and task.title))
	-- Never the merchant errand's purchase: it buys the plan's reagents.
	local E = ns.Errands
	local vl = E.VendorList()
	check(#vl == 1 and vl[1].i == 3371, "the merchant errand: the plan's reagents only")
	local card = S.Card()
	check(card.task and card.task.key == "merchant" and card.button.kind == "action", "at the merchant the card's action is the reagents': " .. tostring(card.task and card.task.key))
	ns.NextAction(true)
	check(#mock.bought == 1 and mock.bought[1][1] == 3371, "one press buys the vials, never the recipe")
	-- With the reagents bought, the resale is said, and nothing is bought.
	AzerothCapitalAppData.chars[guid].shopping = {}
	AzerothCapitalAppData.shopping = {}
	card = S.Card()
	check(card.task and card.task.key == "resale" and card.button.kind == "none", "at the merchant the resale's step has no button: " .. tostring(card.task and card.task.key) .. " " .. tostring(card.button.kind))
	local before = #mock.bought
	ns.NextAction(true)
	check(#mock.bought == before, "and the key buys nothing")
	mock.closeMerchant()
	-- Not in any auction house list.
	for _, e in ipairs(Q.BuyList()) do check(e.i ~= RECIPE, "the resale is not on the auction house's list") end
	-- Bought: the tooltip says to sell it at auction, never to a merchant.
	counts[RECIPE] = 3
	local v = ns.Verdict(RECIPE, mock.link(RECIPE))
	check(not (v and v.kind == "vendor"), "a recipe bought to resell: never «Al mercante»: " .. tostring(v and v.text))
	counts[RECIPE] = nil
	AzerothCapitalAppData = nil
end

-- The app's line says where the merchant is, what one purchase costs and
-- whether the player has met it: the same rules as the addon's own list.
do
	local W, gold = ns.World, GetMoney
	local reachable = W.Reachable
	local open = { [1429] = true, [1452] = false }
	W.Reachable = function(map) return open[map] ~= false end
	appData()
	local list = AzerothCapitalAppData.chars[guid].resales
	local function line(npc, map, extra)
		local l = { i = 3371, name = "Demo Goods", n = 100, buy = 10, sell = 60, net = 55, npc = npc, m = "Demo Vendor", cat = true, map = map, x = 43.5, y = 65.9, lot = 50, per = 5 }
		for k, v in pairs(extra or {}) do l[k] = v end
		return l
	end
	list[1] = line(990901, 1452)
	check(#R.List() == 0, "a merchant in a zone out of reach is not listed")
	list[1] = line(990902, 1429)
	GetMoney = function() return 230 end
	local o = R.List()[1]
	check(o and o.n == 20 and o.most == 100, "as many whole purchases as the gold pays: " .. tostring(o and o.n))
	check(o and o.cat and o.place and o.place.map == 1429 and o.place.x == 43.5 and R.Who(o):find("non ancora incontrato", 1, true) ~= nil, "its place, and that you have not met it: " .. tostring(o and R.Who(o)))
	local task
	for _, t in ipairs(S.Tasks()) do if t.key == "resale" then task = t end end
	check(task and task.title:find("^Compra 20 Demo Goods da Demo Vendor") ~= nil and task.spot and task.spot.map == 1429, "the guide: what the gold pays, with the way there: " .. tostring(task and task.title))
	-- What puts them up for sale is left in the purse.
	local known = mock.itemInfo[3371]
	mock.itemInfo[3371] = { "Demo Goods", 1, 1, 0, 20, 9, 7, 0, 0 }
	local wrong = {}
	for _, purse in ipairs({ 60, 100, 230, 400, 700, 1000, 1400, 2000, 20000 }) do
		GetMoney = function() return purse end
		o = R.List()[1]
		local left = purse - math.ceil(o.n / 5) * 50
		if o.short and purse >= 100 or not o.short and left < ns.Guard.Deposit(3371, o.n, o.sell) then wrong[#wrong + 1] = purse .. "c: " .. o.n .. ", " .. left .. "c left" end
	end
	check(#wrong == 0, "every purse keeps the deposit of what it buys: " .. table.concat(wrong, "; "))
	-- Those bought already wait for theirs: the gold left does not go into
	-- one purchase more, and then one more.
	local count = C_Item.GetItemCount
	C_Item.GetItemCount = function(id, ...) if id == 3371 then return 60 end return count(id, ...) end
	GetMoney = function() return 390 end
	o = R.List()[1]
	check(o and o.short and o.asks == 1864, "with 60 in the bags, 3s 90c are their deposit: " .. tostring(o and (o.short and "short" or o.n)))
	C_Item.GetItemCount = count
	mock.itemInfo[3371] = known
	GetMoney = function() return 40 end
	o = R.List()[1]
	check(o and o.short and o.n == 100, "no purchase paid for yet: the whole, said to be for later")
	task = nil
	for _, t in ipairs(S.Tasks()) do if t.key == "resale" then task = t end end
	check(task == nil, "and never the guide's step")
	-- One the player has met counts wherever it stands, by its name alone.
	list[1] = line(990903, 1452)
	ns.db.merchants[990903] = { items = {} }
	o = R.List()[1]
	check(o and not o.cat and R.Who(o) == "Demo Vendor", "met: listed, by its name: " .. tostring(o and R.Who(o)))
	ns.db.merchants[990903] = nil
	W.Reachable, GetMoney = reachable, gold
	AzerothCapitalAppData = nil
end

-- -------------------------------------------- gear to disenchant
-- The character's Enchanting: none, too low, enough.
local enchanting
GetProfessions = function() return 1, nil, nil, nil, nil end
GetProfessionInfo = function()
	if enchanting then return "Incantamento", 1, enchanting, 300, 0, 0, 333 end
	return "Alchimia", 1, 165, 225, 0, 0, 171
end
local function deLines()
	local out = {}
	for _, l in ipairs(Q.Deals()) do if l.de then out[#out + 1] = l end end
	return out
end
do
	check(#deLines() == 0, "no Enchanting: no gear to disenchant")
	enchanting = 60
	check(#deLines() == 0, "Enchanting 60, the helm needs 75: none")
	enchanting = 120
	-- The helm disenchants on average into 94s at today's prices; at most
	-- 75s 20c (the bargains' fifth under it); three are on sale within it
	-- (50s, 60s, 60s); the dust's sales allow eleven a day.
	local l = deLines()[1]
	check(l and l.i == HELM and l.max == 7520 and l.sell == 9400 and l.n == 3 and l.cost == 17000 and l.p == 11200 and l.skill == 75, "the helm to disenchant: " .. (l and string.format("%s %s %s %s %s", l.max, l.sell, l.n, l.cost, l.p) or "none"))
	-- Not described by the client yet: skipped, not asked for.
	local cachedByID = C_Item.IsItemDataCachedByID
	C_Item.IsItemDataCachedByID = function(id) return id ~= HELM end
	mock.now = mock.now + 1
	scan(ITEMS)
	check(#deLines() == 0, "an item the client has not loaded is skipped")
	C_Item.IsItemDataCachedByID = cachedByID
	-- The game says it cannot be disenchanted (an enchanter's own wand):
	-- never offered, and learned for the tooltips too.
	ITEM_DISENCHANT_NOT_DISENCHANTABLE = "Cannot be disenchanted"
	local tooltipInfo = C_TooltipInfo
	C_TooltipInfo = { GetItemByID = function(id) return { lines = { { leftText = "Demo" }, id == HELM and { leftText = "Cannot be disenchanted" } or { leftText = "Disenchantable" } } } end }
	mock.now = mock.now + 1
	scan(ITEMS)
	check(#deLines() == 0, "the game's word that it cannot be disenchanted: not offered")
	check(ns.Disenchant.Never(HELM) and ns.Disenchant.Facts(HELM) == nil, "and remembered: no disenchant value for it anywhere")
	C_TooltipInfo, ITEM_DISENCHANT_NOT_DISENCHANTABLE = tooltipInfo, nil
	AzerothCapitalDB.noDisenchant = nil
	check(ns.Disenchant.Facts(11288) == nil, "the Greater Magic Wand: never, known in advance")
	mock.now = mock.now + 1
	scan(ITEMS)
	-- The result neither on sale nor seen going: not listed.
	local h = AzerothCapitalDB.history[MARKET]
	local essence = h.items[LESSER_MYSTIC]
	h.items[LESSER_MYSTIC] = nil
	mock.now = mock.now + 1
	local few = {}
	for id, v in pairs(ITEMS) do few[id] = v end
	few[LESSER_MYSTIC] = nil
	scan(few)
	check(#deLines() == 0, "a result nothing says the sales of: not listed")
	h.items[LESSER_MYSTIC] = essence
	mock.now = mock.now + 1
	scan(ITEMS)
	check(#deLines() == 1, "back with its sales")

	-- With 34 disenchants of its band recorded, 1g 1s 47c each at today's
	-- prices, beside the rules' 60 at 94s: 96s 70c, a ceiling of 77s 36c,
	-- three within it.
	AzerothCapitalDB.disenchants = { bands = { ["2:armor:35"] = { n = 34, r = { [SOUL] = 100, [LESSER_MYSTIC] = 10, [SMALL_GLOWING] = 2 } } }, log = {} }
	mock.now = mock.now + 1
	scan(ITEMS)
	local seen = deLines()[1]
	check(seen and seen.sell == 9670 and seen.observed == 34 and seen.max == 7736 and seen.n == 3, "the player's own in the figure: " .. (seen and string.format("%s %s %s %s", seen.sell, tostring(seen.observed), seen.max, seen.n) or "none"))
	check(seen and D.AverageText(seen) == "in media 96s 70c l'uno, contati i tuoi disincanti: 34", "said so: " .. tostring(seen and D.AverageText(seen)))
	ns.SetLanguage("en")
	check(seen and D.AverageText(seen) == "on average 96s 70c each, your disenchants counted: 34", "in English: " .. tostring(seen and D.AverageText(seen)))
	ns.SetLanguage("it")
	AzerothCapitalDB.disenchants = nil
	mock.now = mock.now + 1
	scan(ITEMS)

	-- The auction house's strip: a chip with its own purpose and dot.
	local lines = A.Lines()
	local chip
	for _, e in ipairs(lines) do if e.i == HELM then chip = e end end
	check(chip and chip.de and A.Purpose(chip) == "disenchant" and chip.need == 3 and chip.max == 7520, "the strip's line: to disenchant: " .. tostring(chip and A.Purpose(chip)))
	check(chip and A.ChipLabel(chip) == "|cff4fd6c8•|r Demo Scaled Helm ×3 max 75s 20c" and A.PurposeTag(chip) == "|cff4fd6c8disincanto|r", "its dot, and its word: " .. tostring(chip and A.ChipLabel(chip)))
	-- On the game's window: a chip, and its tooltip with the word and what
	-- one gives, on average.
	AuctionHouseFrame:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	local button
	for _, b in ipairs(A.bar and A.bar.chips or {}) do if b.entry and b.entry.i == HELM then button = b end end
	check(button and button.text:GetText() == "|cff4fd6c8•|r Demo Scaled Helm ×3 max 75s 20c", "the helm's chip on the strip: " .. tostring(button and button.text:GetText()))
	if button then
		GameTooltip.lines = {}
		button.OnEnter(button)
		check(has(joined(GameTooltip.lines), "|cff4fd6c8disincanto|r") and has(joined(GameTooltip.lines), "Da disincantare: in media 94s l'uno."), "the chip's tooltip: " .. joined(GameTooltip.lines))
	end
	AuctionHouseFrame:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	-- The terminal's Today.
	local row
	for _, r in ipairs(T.DealLines(5)) do if r[3] == HELM then row = r end end
	check(row and has(row[1], "Da disincantare") and has(row[1], "3× Demo Scaled Helm") and has(row[2], "max 7520c") and has(row[2], "in media +11200c"), "the Today row: " .. tostring(row and (row[1] .. " | " .. row[2])))
	check(row and has(joined(row[4]), "Disincantato rende in media 94s l'uno.") and has(joined(row[4]), "Stima dalle regole del gioco"), "said as an average: " .. tostring(row and joined(row[4])))
	-- The guide: buy them at the auction house.
	local task
	for _, t in ipairs(S.Tasks()) do if t.key == "debuy" then task = t end end
	check(task and task.title == "Compra 3 oggetti da disincantare all'asta" and task.place == "auction", "the guide's purchase: " .. tostring(task and task.title))
	-- The tooltip's word on the helm, away from the house: buy it to disenchant.
	local v = ns.Verdict(HELM, mock.link(HELM))
	check(v and v.text == "Compra fino a 3, max 75s 20c" and v.context == "Da disincantare: in media 94s l'uno" and v.figure == 11200, "the verdict: buy it, the same expected profit, why: " .. tostring(v and v.text) .. " " .. tostring(v and v.context) .. " " .. tostring(v and v.figure))

	-- In the bags, before it was bought to disenchant: a helm to sell, but
	-- to who gets more out of it by disenchanting it (its tooltip says so).
	mock.containers[2] = { { itemID = HELM, stackCount = 1 }, { itemID = HELM, stackCount = 1 }, { itemID = HELM, stackCount = 1 } }
	counts[HELM] = 3
	mock.fire("BAG_UPDATE_DELAYED")
	local function posted()
		for _, e in ipairs(Q.PostList()) do if e.i == HELM then return true end end
		return false
	end
	check(not posted(), "a helm found in the bags: worth more disenchanted, not offered for sale")
	enchanting = 60
	ns.Touch()
	check(posted(), "to a character who cannot disenchant it: offered")
	enchanting = 120
	ns.Touch()
	-- Bought at the auction house as a line to disenchant: marked, then
	-- never offered for sale; the guide says to disenchant them.
	Q.Record(HELM, 3, 17000)
	local log = AzerothCapitalDB.purchases.log
	check(log[#log].de == true, "the purchase is marked as one to disenchant")
	check(not posted(), "never posted")
	check(#deLines() == 0, "bought since the scan: nothing more to buy")
	local keys = {}
	for _, t in ipairs(S.Tasks()) do keys[t.key] = t end
	check(not keys.debuy and keys.disenchant and keys.disenchant.title == "Disincanta 3 oggetti" and keys.disenchant.place == nil, "the guide: disenchant them, no place: " .. tostring(keys.disenchant and keys.disenchant.title))
	check(S.ButtonFor(keys.disenchant).kind == "none", "the player casts it: no button")
	check(not keys.sell, "nothing to post")
	ns.SetLanguage("en")
	keys = {}
	for _, t in ipairs(S.Tasks()) do keys[t.key] = t end
	check(keys.disenchant.title == "Disenchant 3 items", "in English: " .. tostring(keys.disenchant.title))
	ns.SetLanguage("it")
	-- Its tooltip: no «Vendi a», the disenchant line.
	local t = mock.newTooltip(mock.link(HELM))
	mock.tooltipHooks[1](t, { id = HELM })
	check(not has(t.lines[1], "Vendi a") and has(joined(t.lines), "Disincantalo"), "the tooltip: disenchant it: " .. joined(t.lines))
	-- Even when the app says to post it.
	appData({ posts = { { i = HELM, n = 3, min = 4000, normal = 5000, max = 7000, name = "Demo Scaled Helm" } } })
	AzerothCapitalAppData.chars = nil
	v = ns.Verdict(HELM, mock.link(HELM))
	check(not (v and v.kind == "sell"), "the app's post: not for gear bought to disenchant: " .. tostring(v and v.text))
	check(not posted(), "and not on the Sell list")
	keys = {}
	for _, task in ipairs(S.Tasks()) do keys[task.key] = task end
	check(not keys.sell and keys.disenchant, "the guide: disenchant them, nothing to post")
	counts[HELM], mock.containers[2] = nil, nil
end

-- ---------------------------------------- the app's gear to disenchant
do
	AzerothCapitalDB.purchases = nil
	appData({ deals = {
		{ i = HELM, n = 2, max = 7000, sell = 9400, de = true, name = "Demo Scaled Helm" },
		{ i = THREAD, n = 5, max = 60, sell = 100, name = "Demo Thread" },
	} })
	AzerothCapitalAppData.chars = nil
	-- (Newer than the scan, which has the thread at 1s: Spots.lua.)
	AzerothCapitalAppData.generated, AzerothCapitalAppData.priced = mock.now, mock.now
	local l = deLines()[1]
	check(l and l.i == HELM and #Q.Deals() == 2, "the app's deal to disenchant, for an enchanter")
	enchanting = 60
	check(#deLines() == 0 and #Q.Deals() == 1, "not for a character who cannot disenchant it")
	enchanting = 120
	local lines = A.Lines()
	local chip
	for _, e in ipairs(lines) do if e.i == HELM then chip = e end end
	check(chip and A.Purpose(chip) == "disenchant", "the app's line on the strip: to disenchant")
	-- What it gives disenchanted is already net: no cut taken off again.
	local row
	for _, r in ipairs(T.DealLines(5)) do if r[3] == HELM then row = r end end
	check(row and has(row[2], "max 7000c") and has(row[2], "in media +4800c"), "the app's Today row: " .. tostring(row and row[2]))
	ns.SetLanguage("en")
	for _, r in ipairs(T.DealLines(5)) do if r[3] == HELM then row = r end end
	check(has(row[1], "To disenchant") and has(row[2], "avg +4800c"), "in English: " .. tostring(row[1] .. " | " .. row[2]))
	ns.SetLanguage("it")
	local task
	for _, t in ipairs(S.Tasks()) do if t.key == "debuy" then task = t end end
	check(task and task.title == "Compra 2 oggetti da disincantare all'asta", "the guide, with the app: " .. tostring(task and task.title))
	AzerothCapitalAppData = nil
end

-- ---------------------------------- a client without what it reads
do
	local id = GetMerchantItemID
	GetMerchantItemID = nil
	N.Set("merchant:labels", "waiting")
	N.Set("merchant:tooltip", "waiting")
	R.Attach()
	check(N.by["merchant:labels"].state == "off" and has(N.by["merchant:labels"].why, "GetMerchantItemID"), "no GetMerchantItemID: the labels are off, and why")
	check(N.by["merchant:tooltip"].state == "off", "and the tooltip line")
	ns.Selftest(true)
	local row, api
	for _, r in ipairs(AzerothCapitalDB.selftest.r) do
		if r.n == "Nel gioco: Mercante: guadagno all'asta sulla merce" then row = r end
		if r.n == "Mercante: cosa rivendere all'asta" then api = r end
	end
	check(row and row.ok == false and has(row.x, "spento: manca GetMerchantItemID"), "/ac selftest says so: " .. tostring(row and row.x))
	check(api and api.ok == false and has(api.x, "GetMerchantItemID"), "and the API's row: " .. tostring(api and api.x))
	GetMerchantItemID = id
	ns.Selftest(true)
	for _, r in ipairs(AzerothCapitalDB.selftest.r) do
		if r.n == "Mercante: cosa rivendere all'asta" then api = r end
	end
	check(api.ok == true, "the API back")
	check(#(AzerothCapitalDB.errors or {}) == 0, "no error recorded: " .. joined((function() local t = {} for _, e in ipairs(AzerothCapitalDB.errors or {}) do t[#t + 1] = e.m end return t end)()))
end

-- Restocks of a limited good, from this player's own visits: the count
-- going back up marks a restock; how long after a purchase from a full
-- stock it came back says when the next is due; two restocks seen in
-- narrow windows give the timer when no purchase was seen; the counts of
-- two layers are never compared.
do
	local t0 = mock.now
	AzerothCapitalDB.stock = nil
	AzerothCapitalDB.merchants = AzerothCapitalDB.merchants or {}
	AzerothCapitalDB.merchants[7775] = { name = "Nergal", at = t0, items = {} }
	ns.NoteStock(7775, 15741, 1, t0)
	ns.NoteStock(7775, 15741, 0, t0 + 60, nil, true)     -- bought by the player
	ns.NoteStock(7775, 15741, 0, t0 + 100)               -- the same, too soon: not noted
	local y = AzerothCapitalDB.stock["7775:15741"].L["?"]
	check(y.t == t0 + 60 and y.n == 0 and y.s == t0 + 60, "an unchanged count is not noted again within 5 minutes; the purchase is when the timer may start")
	ns.NoteStock(7775, 15741, 0, t0 + 7000)
	ns.NoteStock(7775, 15741, 1, t0 + 7600)              -- back: between 7000 and 7600
	local e = ns.StockEstimate(7775, 15741)
	check(e.period == nil and e.delay and math.abs(e.delay - 7240) <= 1 and e.measured == 1, "one restock after a purchase: the delay, not yet a timer: " .. tostring(e.delay))
	local line = ns.RestockLine(15741)
	check(line and line:find("Nergal", 1, true) and (line:find("after a purchase, measured once", 1, true) or line:find("dopo un acquisto, misurato 1 volta", 1, true)), "the tooltip says the delay measured once: " .. tostring(line))
	ns.NoteStock(7775, 15741, 0, t0 + 7700, nil, true)   -- bought again
	ns.NoteStock(7775, 15741, 0, t0 + 14800)
	ns.NoteStock(7775, 15741, 1, t0 + 15100)             -- back: between 14800 and 15100
	e = ns.StockEstimate(7775, 15741)
	check(e.seen == 2 and e.period and math.abs(e.period - 7650) <= 1, "two restocks: the timer is their distance: " .. tostring(e.period))
	check(e.measured == 2 and math.abs(e.delay - 7250) <= 1, "two delays: narrowed to what both say: " .. tostring(e.delay))
	ns.NoteStock(7775, 15741, 0, t0 + 15200, nil, true)
	mock.now = t0 + 15300
	e = ns.StockEstimate(7775, 15741)
	check(e.next == t0 + 15200 + 7250, "sold out now: due the delay after the purchase: " .. tostring(e.next and e.next - t0))
	line = ns.RestockLine(15741)
	check(line and (line:find("back in about", 1, true) or line:find("di nuovo tra circa", 1, true)), "the tooltip line: " .. tostring(line))
	mock.now = e.next + 60
	line = ns.RestockLine(15741)
	check(line and (line:find("should be back", 1, true) or line:find("dovrebbe essere", 1, true)), "past the time: it should be back: " .. tostring(line))
	-- Seen still sold out well past it: the delay is not trusted this time.
	ns.NoteStock(7775, 15741, 0, t0 + 15200 + 7250 + 1200)
	e = ns.StockEstimate(7775, 15741)
	check(e.next ~= t0 + 15200 + 7250, "still none long after: not due then any more")
	-- Another layer: its own stock, never compared with this one's.
	AzerothCapitalDB.stock = nil
	ns.NoteStock(5, 6, 0, t0, "1-10")
	ns.NoteStock(5, 6, 1, t0 + 600, "1-20")
	check(ns.StockEstimate(5, 6).seen == 0, "a count on another layer is no restock")
	ns.NoteStock(5, 6, 1, t0 + 900, "1-10")
	e = ns.StockEstimate(5, 6, "1-10")
	check(e.seen == 1 and e.layer == "1-10", "back on the first layer: a restock there")
	check(ns.LayerOf("Creature-0-4372-0-21-7775-000012AB34") == "4372-21", "the layer from the merchant's GUID")
	check(ns.LayerOf("Player-1-0000A1B2") == nil, "no layer from a player")
	-- A restock seen in a wide window does not make a timer.
	AzerothCapitalDB.stock = nil
	ns.NoteStock(1, 2, 0, t0)
	ns.NoteStock(1, 2, 1, t0 + 5 * 3600)
	ns.NoteStock(1, 2, 0, t0 + 5 * 3600 + 10)
	ns.NoteStock(1, 2, 1, t0 + 10 * 3600)
	check(ns.StockEstimate(1, 2).period == nil, "restocks seen hours apart from the visit before: no timer")
	AzerothCapitalDB.stock = nil
	mock.now = t0
end

-- Bound when picked up: never resold, whatever a price says; and the news
-- of a good worth reselling due back at a merchant of this zone.
do
	local t0 = mock.now
	check(R.Value(RECIPE, 4000, 1, 1) ~= nil, "the recipe is worth reselling")
	mock.itemInfo[RECIPE][9] = 1
	check(R.Value(RECIPE, 4000, 1, 1) == nil, "bound when picked up: not worth anything at the auction house")
	mock.itemInfo[RECIPE][9] = 0
	AzerothCapitalDB.merchants[7776] = { name = "Nergal", at = t0, items = { { i = RECIPE, p = 4000, n = 1, a = 0 } } }
	AzerothCapitalDB.places = AzerothCapitalDB.places or {}
	AzerothCapitalDB.places["npc:7776"] = { k = "merchant", id = 7776, n = "Nergal", map = 9999, x = 50, y = 50, at = t0 }
	ns.NoteStock(7776, RECIPE, 1, t0)
	ns.NoteStock(7776, RECIPE, 0, t0 + 60, nil, true)
	ns.NoteStock(7776, RECIPE, 0, t0 + 3000)
	ns.NoteStock(7776, RECIPE, 1, t0 + 3600)
	ns.NoteStock(7776, RECIPE, 0, t0 + 3700, nil, true)  -- due at 3700 + 3240
	local before = #ns.News.Items()
	check(ns.RestockNews(t0 + 6000) == 0, "due in a quarter of an hour: not yet")
	check(ns.RestockNews(t0 + 6500) == 0, "due soon, but the merchant is in another zone")
	AzerothCapitalDB.places["npc:7776"].map = mock.position.map
	mock.itemInfo[RECIPE][9] = 1
	check(ns.RestockNews(t0 + 6500) == 0, "bound: no news")
	mock.itemInfo[RECIPE][9] = 0
	local purse = mock.player.money
	mock.player.money = 3999
	check(ns.RestockNews(t0 + 6500) == 0, "nobody is sent there for gold they do not have")
	-- Nor for what buys it but not the deposit that puts it up for sale.
	local vendor = mock.itemInfo[RECIPE][6]
	mock.itemInfo[RECIPE][6] = 1000
	ns.Touch()
	local deposit = 1000 * ns.Guard.DepositRates(false)[3]
	mock.player.money = 4000 + deposit - 1
	check(deposit > 0 and ns.RestockNews(t0 + 6500) == 0, "nor the gold for it without its deposit")
	check(R.Pays(RECIPE, 4000, 1, 4000 + deposit) == 1 and R.Pays(RECIPE, 4000, 1, 4000 + deposit - 1) == 0, "one purchase with its deposit")
	mock.itemInfo[RECIPE][6] = vendor
	ns.Touch()
	mock.player.money = purse
	ns.Never.Set(RECIPE, true)
	check(ns.RestockNews(t0 + 6500) == 0, "nor an item the player set aside for good")
	ns.Never.Set(RECIPE, false)
	-- Ten copper are not worth a word, and under what is worth stopping for
	-- it is one of the news, not in the middle of the screen.
	local worthOf = R.Value
	R.Value = function() return { i = RECIPE, n = 1, profit = 10, buy = 20 } end
	check(ns.RestockNews(t0 + 6500) == 0, "ten copper: nothing said")
	R.Value = function() return { i = RECIPE, n = 1, profit = 500, buy = 20 } end
	local middle = #mock.onScreen
	check(ns.Moments.Worth() > 500 and ns.RestockNews(t0 + 6500) == 1 and #mock.onScreen == middle, "five silver: among the news, not in the middle of the screen")
	R.Value = worthOf
	AzerothCapitalDB.stock["7776:" .. RECIPE].told = nil
	-- While something is followed, its line on the screen stays the only one.
	local get, screen = ns.Follow.Get, #mock.onScreen
	ns.Follow.Get = function() return "path", { p = "alchemy" } end
	check(ns.RestockNews(t0 + 6500) == 1, "due in a few minutes, here, worth reselling: in the news")
	check(#mock.onScreen == screen, "not in the middle of the screen while something is followed: " .. tostring(mock.onScreen[#mock.onScreen]))
	ns.Follow.Get = get
	local item = ns.News.Items(1)[1]
	check(#ns.News.Items() == before + 1 and item.kind == "restock" and item.text:find("Nergal", 1, true) and item.text:find("Formula: Demo Enchant", 1, true)
		and (item.text:find("in about 7 min", 1, true) or item.text:find("tra circa 7 min", 1, true)), "the news: " .. tostring(item and item.text))
	check(ns.RestockNews(t0 + 6600) == 0, "told once")
	AzerothCapitalDB.stock, AzerothCapitalDB.places["npc:7776"], AzerothCapitalDB.merchants[7776] = nil, nil, nil
	mock.now = t0
end

-- One trip to the merchant: however many a day's sales would take, a line
-- never asks for more than one bag carries (16 slots at the item's stack).
do
	local saved = AzerothCapitalDB.history
	sales({ [THREAD] = { 100, 200, 100000 } })
	local o = R.Value(THREAD, 100, 5)
	check(o and o.n == 320, "a quarter of 100,000 a day is 25,000; one bag of 20s carries 320: " .. tostring(o and o.n))
	mock.itemInfo[THREAD][5] = 200
	o = R.Value(THREAD, 100, 5)
	check(o and o.n == 3200, "stacks of 200: 3,200: " .. tostring(o and o.n))
	mock.itemInfo[THREAD][5] = 20
	AzerothCapitalDB.history = saved
	o = R.Value(THREAD, 100, 5)
	check(o and o.n == 10, "a quarter of 40 a day: the bag does not bind: " .. tostring(o and o.n))
end

-- A book that already holds more than three days of sales at the price:
-- no room for more of a good anyone can buy from the merchant.
do
	local items = {}
	for id, v in pairs(ITEMS) do items[id] = v end
	items[THREAD] = { 100, 200, 10, 100, { 100, 200 } }
	scan(items)
	check(R.Value(THREAD, 100, 5) == nil, "200 on sale at 40 a day: five days ahead, none offered")
	items[THREAD] = { 100, 100, 10, 100, { 100, 100 } }
	scan(items)
	local o = R.Value(THREAD, 100, 5)
	check(o and o.n == 10, "100 ahead: room for 20, a quarter of 40 a day binds: " .. tostring(o and o.n))
	check(R.WithinWait(40, 100) == 20 and R.WithinWait(40, 130) == 0, "three days of sales less what stands ahead")
	scan(ITEMS)
end

-- Thin sales, plain gear and dear listings: a loaf an innkeeper sells at
-- 5c listed at 2g, a white harness, a reagent sold 4 a day.
do
	local LOAF, HARNESS = 990221, 990222
	mock.itemInfo[LOAF] = { "Demo Loaf", 1, 5, 0, 20, 1, 0, 5, 0 }
	mock.itemInfo[HARNESS] = { "Demo Harness", 1, 5, 1, 1, 75, 4, 2, 0, "INVTYPE_CHEST" }
	mock.cachedItems[LOAF], mock.cachedItems[HARNESS] = true, true
	local saved = AzerothCapitalDB.history
	local items = {}
	for id, v in pairs(ITEMS) do items[id] = v end
	items[LOAF] = { 20000, 9, 3, 20000, { 20000, 9 } }
	items[HARNESS] = { 60000, 5, 5, 60000, { 60000, 5 } }
	scan(items)
	sales({ [LOAF] = { 20000, 9, 20 }, [HARNESS] = { 60000, 5, 20 }, [THREAD] = { 100, 200, 4 } })
	local o = R.Value(LOAF, 25, 5)
	check(o and o.sell == 50, "the loaf counts on 10 times its 5c, not on 2g: " .. tostring(o and o.sell))
	check(R.PlainGear(HARNESS) and not R.PlainGear(LOAF) and not R.PlainGear(HELM), "white armor is plain gear; a loaf or a green helm is not")
	check(R.Value(HARNESS, 340, 1) == nil, "white gear any merchant sells is never resold")
	check(R.Value(THREAD, 100, 5) == nil, "4 sold a day: under the bargains' 5")
	check(R.Ceiling(900, 20) == 200 and R.Ceiling(150, 20) == 150, "ten times the merchant's price at most")
	scan(ITEMS)
	AzerothCapitalDB.history = saved
end

-- ---------------------------- thousands of goods, never in one frame
-- What merchants sell for less than the auction house nets is worked out a
-- little a frame at login and after a scan; Today then finds it ready. The
-- same list as worked out at once, and kept for each house.
do
	local db = AzerothCapitalDB
	AzerothCapitalAppData = nil
	local goods = {}
	for k = 1, 600 do goods[k] = { i = 995000 + k, p = 1000, n = 1 } end
	db.merchants = { [990301] = { name = "Demo Quartermaster", faction = "Alliance", at = mock.now, b = ns.ClientBuild(), items = goods } }
	db.scan = { at = mock.now, market = ns.Scan.Market(), listings = 600, items = {} }
	for k = 1, 600 do db.scan.items[995000 + k] = { 5000 + k, 60, 60, 5000 + k, { 5000 + k, 60 } } end
	db.scans, db.history = {}, nil
	ns.Touch()
	local value, asked, most, since = R.Value, 0, 0, 0
	R.Value = function(...)
		asked, since = asked + 1, since + 1
		most = math.max(most, since)
		return value(...)
	end
	local pauses = 0
	R.Warm(function() pauses, since = pauses + 1, 0 end)
	check(asked >= 600 and pauses >= 50 and most <= 20, string.format("weighed a few at a time: %d in %d pieces, %d at most", asked, pauses, most))
	asked = 0
	local ahead = R.List(20)
	check(asked == 0 and #ahead == 20, "then ready when asked: " .. asked .. " weighed again, " .. #ahead)
	-- Changed while the work waited: not kept.
	mock.now = mock.now + 60
	db.scan.at = mock.now
	local changed
	R.Warm(function() if not changed then changed = true db.scan.at = mock.now + 1 end end)
	asked = 0
	local direct = R.List(20)
	check(asked >= 600, "a scan that came meanwhile: worked out again")
	local same = #direct == #ahead
	for k, o in ipairs(direct) do if not (ahead[k] and ahead[k].i == o.i and ahead[k].profit == o.profit and ahead[k].n == o.n) then same = false end end
	check(same, "the same list, a frame at a time or at once")
	R.Value = value
	-- At login: asked first by the work put off, not by the news.
	local later, weighed = ns.Later, nil
	local warm = R.Warm
	R.Warm = function(pause) weighed = pause ~= nil return warm(pause) end
	mock.fire("PLAYER_LOGIN")
	check(weighed == true, "the login's news waits for it")
	R.Warm, ns.Later = warm, later
end

-- -------------------------------- what was bought is not asked for again
-- (R.List, Errands.lua E.BoughtHere.)
do
	local db, E = AzerothCapitalDB, ns.Errands
	AzerothCapitalAppData = nil
	mock.player.money = 10000000
	mock.now = mock.now + 100
	db.scans, db.purchases, counts = {}, { log = {} }, {}
	ITEMS[THREAD] = { 200, 60, 10, 200, { 200, 60 } }
	scan(ITEMS)
	sales({ [THREAD] = { 200, 60, 400 } })
	mock.merchant = { { itemID = THREAD, price = 100, stackCount = 5, numAvailable = -1 }, { itemID = SPICE, price = 10, stackCount = 1, numAvailable = -1 } }
	db.merchants = {}
	mock.openMerchant()
	local function moved() mock.now = mock.now + 10 ns.HeldMoved() end
	local function line()
		for _, o in ipairs(R.List()) do if o.i == THREAD then return o end end
	end
	local function task()
		for _, t in ipairs(S.Tasks()) do if t.key == "resale" then return t.title end end
		return nil
	end
	local whole = line()
	check(whole and whole.n >= 40, "a day's share of the thread: " .. tostring(whole and whole.n))
	-- Part of it in the bags, then all; some of them up for sale.
	counts = { [THREAD] = 30 }
	moved()
	check(line() and line().n == whole.n - 30, "thirty bought: only the rest is asked for: " .. tostring(line() and line().n))
	counts = { [THREAD] = whole.n }
	moved()
	check(line() == nil and task() == nil, "all of it bought: nothing left to buy, no step: " .. tostring(task()))
	counts = {}
	local onSale = ns.Auctions.OnSale
	ns.Auctions.OnSale = function() return { [THREAD] = whole.n } end
	moved()
	check(line() == nil, "up for sale: the same")
	ns.Auctions.OnSale = onSale
	moved()
	check(line() and line().n == whole.n, "sold: a day's share again")

	-- Bought in the merchant's own window: recorded with what it cost.
	local log = ns.Queue.Log().log
	BuyMerchantItem(1, 20)
	BuyMerchantItem(1)
	check(#log == 1 and log[1].i == THREAD and log[1].n == 25 and log[1].s == 500 and log[1].v == true, "goods to resell bought by hand: one line, at the bundle's price: " .. #log .. " " .. tostring(log[1] and log[1].s))
	BuyMerchantItem(2, 5)
	check(#log == 1, "what nobody asked for is not recorded")
	counts = { [THREAD] = 25 }
	mock.now = mock.now + E.ARRIVES + 1
	E.Settle()
	moved()
	check(log[1].n == 25 and (ns.Paid(THREAD, 25) or {}).unit == 20, "the sale knows what they cost: " .. tostring((ns.Paid(THREAD, 25) or {}).unit))
	-- A purchase the merchant did not make (bags full): no cost.
	local gold = mock.player.money
	BuyMerchantItem(1, 20)
	mock.player.money = gold
	mock.now = mock.now + E.ARRIVES + 1
	E.Settle()
	check(#ns.Queue.Log().log == 1, "one that did not go through leaves nothing")
	-- The app's line: less what was bought of it since its data.
	appData({ generated = mock.now - 600 })
	AzerothCapitalAppData.chars[guid].resales = { { i = THREAD, name = "Demo Thread", n = 60, buy = 20, sell = 200, net = 185, npc = NPC, m = "Mercante (demo)" } }
	ns.Touch()
	check(line() and line().n == 35, "twenty-five of the app's sixty bought: thirty-five left: " .. tostring(line() and line().n))
	BuyMerchantItem(1, 35)
	ns.Touch()
	check(line() == nil and task() == nil, "all sixty: the step is done")
	AzerothCapitalAppData.generated = mock.now + 1
	ns.Touch()
	check(line() and line().n == 60, "new data from the app starts anew")
	-- A purchase while the app's data are in use: the one good looked at,
	-- never every merchant's (they are not worked out ahead then).
	local own, asked, before = R.OwnLines, 0, #ns.Queue.Log().log
	R.OwnLines = function() asked = asked + 1 return own() end
	BuyMerchantItem(2, 5)
	check(asked == 0 and #ns.Queue.Log().log == before, "food bought: the game does not stop: " .. asked)
	AzerothCapitalAppData.chars[guid].resales = {}
	AzerothCapitalAppData.prices[THREAD] = { 200, 200, 4000 }
	mock.now = mock.now + 10
	ns.Touch()
	BuyMerchantItem(1, 20)
	local last = ns.Queue.Log().log[#ns.Queue.Log().log]
	check(asked == 0 and last.i == THREAD and last.n == 20 and last.at == mock.now, "goods worth reselling the app does not list: recorded: " .. asked .. ", " .. last.n)
	R.OwnLines = own
	AzerothCapitalAppData = nil
	mock.fire("MERCHANT_CLOSED")
end

io.write(string.format("resale tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
