-- Tests of the seller's guard (Guard.lua) against the simulated client,
-- with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_guard.lua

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
local G = ns.Guard
AzerothCapitalDB.settings.autoScan = false

-- ------------------------------------------------------------- the book
do
	-- One unit at half price in front of thousands: the bait.
	local levels, total = G.Levels({ { unit = 100, qty = 4200 }, { unit = 50, qty = 1 }, { unit = 101, qty = 3000 }, { unit = 40, qty = 9, own = true } })
	check(#levels == 3 and levels[1][1] == 50 and total == 7201, "levels: other sellers' units by price, cheapest first, own left out")
	local book = G.Book(levels, total, {})
	check(book.real == 100 and book.realQty == 4200 and book.first == 100, "the real price is where a meaningful quantity is on sale")
	check(book.headUnits == 1 and book.headLow == 50 and book.headTop == 50, "the unit far below it is the head")

	-- An ordinary ladder of undercuts has no bait.
	local ladder = G.Book({ { 100, 20 }, { 101, 50 }, { 102, 300 }, { 105, 5000 } }, 5370, {})
	check(ladder.real == 102 and ladder.headUnits == 0 and ladder.first == 100, "an ordinary ladder: no head, the first price is the cheapest")
	check(G.Ahead(ladder, 102) == 70 and G.Ahead(ladder, 100) == 0, "units ahead of a price")

	-- Known sales raise the wall: two hours of them.
	local busy = G.Book({ { 80, 30 }, { 100, 4000 } }, 4030, { sold = 1200 })
	check(busy.wall == 100 and busy.real == 100 and busy.headUnits == 30, "with sales known, less than two hours of them is no wall")
	check(G.Book({ { 80, 30 }, { 100, 4000 } }, 4030, {}).wall == 81, "without them, 2 % of the units on sale")

	-- Only the cheapest levels known (a scan): the market value stands in.
	local partial = G.Book({ { 100, 1 }, { 150, 2 }, { 19000, 5 } }, 100000, { mv = 20000 })
	check(partial.real == 20000 and partial.realQty == nil and partial.headUnits == 3 and partial.first == 19000, "levels short of the wall: the market value is the real price")

	-- One listing alone says nothing.
	local single = G.Book({ { 500, 1 } }, 1, {})
	check(single.real == nil and single.headUnits == 0, "a single unit on sale is no reference")
	check(G.Book({}, 0, {}) == nil, "no levels, no book")

	-- Gear needs a wider gap than materials.
	local gear = G.Book({ { 800, 1 }, { 1000, 1 }, { 1100, 1 } }, 3, { commodity = false })
	check(gear.real == 1000 and gear.headUnits == 0, "gear 20 % cheaper than the next is competition, not bait")
end

-- ----------------------------------------------------------- the advice
do
	local bait = G.Book({ { 50, 1 }, { 100, 4200 }, { 101, 3000 } }, 7201, {})
	local a = G.Assess({ price = 49, qty = 200, book = bait, vendor = 5, cut = 0.05 })
	check(a.level == "bad" and has(a.lines[1].text, "esca") and has(a.lines[1].text, "solo 1 a 50c") and has(a.lines[1].text, "4200 a 100c"), "copying a bait is said in plain words")
	check(has(a.lines[1].text, "51%"), "with what it costs")
	check(a.suggest == 99 and a.net == 46, "the advised price is just under the first real one")
	check(has(a.netLine, "46c") and has(a.netLine, "5%"), "the net after the cut")

	a = G.Assess({ price = 99, qty = 200, book = bait, vendor = 5, cut = 0.05, sold = 250 })
	check(a.level == "ok" and a.suggest == nil and has(a.lines[1].text, "Davanti hai 1 unità"), "a fair price: only what is ahead of you")

	a = G.Assess({ price = 70, qty = 10, mv = 100, cut = 0.05 })
	check(a.level == "warn" and has(a.lines[1].text, "Sembra basso") and has(a.lines[1].text, "30%") and a.suggest == 99, "no book: against today's value")

	a = G.Assess({ price = 5, qty = 20, vendor = 5, cut = 0.05 })
	check(a.level == "bad" and has(a.lines[1].text, "Al mercante rende di più") and has(a.lines[1].text, "4c netti"), "the merchant pays more than the auction nets")

	a = G.Assess({ price = 100, qty = 20, book = bait, cut = 0.05, floor = 120 })
	check(a.level == "warn" and has(a.lines[1].text, "Sotto il tuo minimo di 120c"), "under the floor the app worked out")

	a = G.Assess({ price = 49, qty = 20, book = bait, cut = 0.05, floor = 120 })
	check(a.suggest == 120, "the advised price never goes under the floor")

	local deep = G.Book({ { 100, 5000 }, { 110, 5000 } }, 10000, {})
	a = G.Assess({ price = 110, qty = 20, book = deep, cut = 0.05, sold = 400, hours = 24 })
	check(a.level == "warn" and has(a.lines[1].text, "5000 unità più economiche") and has(a.lines[1].text, "400 al giorno") and has(a.lines[1].text, "24 ore"), "more units ahead than sell in the auction's time")
	a = G.Assess({ price = 140, qty = 20, book = deep, cut = 0.05 })
	check(a.level == "warn" and has(a.lines[1].text, "40% sopra"), "far over the cheapest, without sales data")

	a = G.Assess({ price = 100, qty = 20, book = deep, cut = 0.15, deposit = 600 })
	check(a.net == 85 and a.level == "warn" and has(a.lines[1].text, "Deposito alto: 600c") and has(a.lines[1].text, "35%"), "a deposit that eats the takings (Blackwater)")
	check(has(a.netLine, "15%") and has(a.netLine, "deposito 600c"), "the net line carries the cut and the deposit")

	a = G.Assess({ price = 100, qty = 20, book = deep, cut = 0.05 })
	check(a.level == "ok" and has(a.lines[1].text, "In linea"), "a price in line says so")

	a = G.Assess({ price = 100, qty = 1, cut = 0.05 })
	check(a.level == "none" and #a.lines == 0 and a.net == 95, "nothing to compare with: only the net")
	check(G.Assess({ price = 0 }) == nil, "no price, no advice")
	a = G.Assess({ price = 400, qty = 1, book = G.Book({ { 500, 1 } }, 1, {}), cut = 0.05 })
	check(a.level == "none" and has(a.lines[1].text, "Solo 1 in vendita (da 500c)"), "a lone listing is said to be no reference")

	-- A thin market: a low price on its own is said, not called bait.
	local thin = G.Book({ { 50, 1 }, { 100, 2 }, { 110, 3 } }, 6, {})
	a = G.Assess({ price = 49, qty = 1, book = thin, cut = 0.05 })
	check(a.level == "warn" and has(a.lines[1].text, "Prezzo isolato") and a.suggest == 99, "few units on sale: a price on its own")
end

-- ------------------------------------------- from the client's own data
AzerothCapitalAppData = nil
do
	-- Nothing from the app, no scan: the search the sell window just made.
	mock.commodityResults[2447] = {
		{ unitPrice = 50, quantity = 1, numOwnerItems = 0 },
		{ unitPrice = 100, quantity = 4200, numOwnerItems = 0 },
		{ unitPrice = 101, quantity = 3000, numOwnerItems = 0 },
	}
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	local a = G.Evaluate(2447, 49, 20, { commodity = true, duration = 3 })
	check(a.level == "bad" and a.source == "live" and a.suggest == 99, "without the app: the live book finds the bait")
	check(has(G.SourceText(a.source), "in questo momento"), "and says where the comparison comes from")
	-- The same search answered empty while the client says the answer is
	-- not whole (it had not loaded the item): it tells nothing, the book
	-- stays; empty and whole: nothing on sale now.
	local full = false
	C_AuctionHouse.HasFullCommoditySearchResults = function() return full end
	local results = mock.commodityResults[2447]
	mock.commodityResults[2447] = {}
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	a = G.Evaluate(2447, 49, 20, { commodity = true, duration = 3 })
	check(a.source == "live" and a.suggest == 99 and #G.live[2447].levels == 3, "an empty answer the client says is not whole: the book stays")
	full = true
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	check(#G.live[2447].levels == 0 and G.BookFor(2447) == nil, "an empty answer the client says is whole: nothing on sale now")
	C_AuctionHouse.HasFullCommoditySearchResults = nil
	mock.commodityResults[2447] = results
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	-- An item's search: its book and its variants' stay the same way.
	local sword = { itemID = 15210, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }
	local suffixed = mock.link(15210, { 12743 })
	local v = ns.VariantFromLink(suffixed)
	mock.itemResults[15210] = { { auctionID = 5, buyoutAmount = 900, quantity = 1, itemLink = suffixed } }
	mock.fire("ITEM_SEARCH_RESULTS_UPDATED", sword)
	check(#G.live[15210].levels == 1 and G.liveVariants[15210] and #G.liveVariants[15210][v].levels == 1, "an item's search: its book and its variant's")
	C_AuctionHouse.HasFullItemSearchResults = function() return false end
	mock.itemResults[15210] = {}
	mock.now = mock.now + 5
	mock.fire("ITEM_SEARCH_RESULTS_UPDATED", sword)
	check(#G.live[15210].levels == 1 and #G.liveVariants[15210][v].levels == 1 and G.liveVariants[15210][v].at == mock.now - 5, "empty and not whole: both stay as they were")
	C_AuctionHouse.HasFullItemSearchResults = nil
	G.live[15210], G.liveVariants[15210] = nil, nil
	mock.now = mock.now - 5

	-- The live book goes stale; the last scan of this house takes over.
	mock.now = mock.now + 600
	AzerothCapitalDB.scan = { at = mock.now - 300, market = ns.Scan.Market(), listings = 3, items = {
		[765] = { 30, 5000, 40, 62, { 30, 2, 60, 900, 61, 1200 } },
		[12360] = { 100, 100000, 50, 20000, { 100, 1, 150, 2, 19000, 5, 19500, 5, 19900, 5 } },
	} }
	a = G.Evaluate(765, 30, 7, { commodity = true })
	check(a.level == "bad" and a.source == "scan" and has(a.lines[1].text, "solo 2 a 30c") and a.suggest == 59, "the scan's price levels find it too")
	check(has(G.SourceText("scan"), "scansione di 5 min fa"), "with the scan's age")
	a = G.Evaluate(12360, 100, 2, { commodity = true })
	check(a.level == "bad" and #a.lines == 2 and has(a.lines[1].text .. a.lines[2].text, "Al mercante") and has(a.lines[1].text .. a.lines[2].text, "valore di oggi è 20000c"), "under the merchant's price and far under the value")
	check(a.suggest == 18999, "advised: under the first real level")
	a = G.Evaluate(2447, 49, 20, { commodity = true })
	check(a.source == "none" and a.level == "none", "a search too old is not used")

	-- A scan of another house says nothing here.
	AzerothCapitalDB.scan.market = "eu/normal/horde"
	check(G.Evaluate(765, 30, 7, { commodity = true }).source == "none", "another house's scan is no reference")
	AzerothCapitalDB.scan = nil

	-- Only the merchant's price is known: still worth saying.
	a = G.Evaluate(765, 4, 7, { commodity = true })
	check(a.level == "bad" and has(a.lines[1].text, "Al mercante rende di più: 4c"), "with no price data at all, the merchant's price still guards")

	-- Blackwater takes 15 %.
	mock.position = { map = 1434, x = 0.27, y = 0.77, name = "Stranglethorn Vale" }
	check(G.Cut() == 0.15 and G.Evaluate(765, 100, 7, {}).net == 85, "the neutral house's cut")
	mock.position = nil
	check(G.Cut() == 0.05, "the faction house's cut")

	-- Blackwater is the goblin town, not the whole zone around it: farming
	-- in the middle of Stranglethorn, Tanaris or Winterspring sells at the
	-- faction's house.
	for map, town in pairs({ [1434] = { 0.27, 0.77 }, [1446] = { 0.52, 0.28 }, [1452] = { 0.61, 0.38 } }) do
		mock.position = { map = map, x = town[1], y = town[2], name = "Zone" }
		check(ns.CurrentHouse() == "neutral" and G.Cut() == 0.15, "in the goblin town of map " .. map .. ": Blackwater")
		mock.position = { map = map, x = 0.4, y = 0.45, name = "Zone" }
		check(ns.CurrentHouse() == "faction" and G.Cut() == 0.05, "in the fields of map " .. map .. ": the faction's house")
	end
	-- By the place's name, in any language, where the position says nothing.
	mock.position = { map = 1446, x = 0.1, y = 0.1, name = "Tanaris" }
	C_Map.GetAreaInfo = function(id) return ({ [35] = "Baia del Bottino", [976] = "Meccania", [2255] = "Lungavista" })[id] end
	GetSubZoneText = function() return "Meccania" end
	check(ns.CurrentHouse() == "neutral", "the town by its name")
	GetSubZoneText = function() return "Baia del Bottino" end
	check(ns.CurrentHouse() == "faction", "another zone's town is not here")
	GetSubZoneText, C_Map.GetAreaInfo = nil, nil
	-- An auction house open in one of those zones is Blackwater's.
	mock.fire("AUCTION_HOUSE_SHOW")
	check(ns.CurrentHouse() == "neutral", "its auction house open: Blackwater wherever the position says")
	mock.position = { map = 1453, x = 0.5, y = 0.6, name = "Stormwind City" }
	check(ns.CurrentHouse() == "faction", "a city's auction house open: the faction's")
	mock.fire("AUCTION_HOUSE_CLOSED")
	-- A figure asked for the faction's house, wherever the character is.
	mock.position = { map = 1434, x = 0.27, y = 0.77, name = "Stranglethorn Vale" }
	check(ns.AtHouse("faction", G.Cut) == 0.05 and G.Cut() == 0.15, "asked as at the faction's house, then back")
	check(not pcall(ns.AtHouse, "faction", function() error("x") end) and G.Cut() == 0.15, "an error in it leaves the house as it is")
	mock.position = nil
end

-- With the app's data: its prices when nothing fresher, sales and floor.
AzerothCapitalAppData = {
	version = 2, generated = mock.now - 3 * 3600, market = "eu/normal/alliance", attribution = "Data by Umbral Market",
	prices = { [2447] = { 95, 100, 2500 }, [765] = { 58, 60, 400 } },
	shopping = {}, deals = {}, crafts = {}, routes = {}, notices = {},
	posts = { { i = 765, n = 7, min = 40, normal = 60, max = 90, name = "Silverleaf" } },
}
do
	G.live = {}
	local a = G.Evaluate(2447, 70, 20, { commodity = true })
	check(a.source == "app" and a.level == "warn" and has(a.lines[1].text, "30%"), "the app's prices when there is no search and no scan")
	check(has(G.SourceText("app"), "3 h fa"), "with their age")
	a = G.Evaluate(765, 35, 7, { commodity = true })
	check(has(a.lines[1].text .. (a.lines[2] and a.lines[2].text or ""), "Sotto il tuo minimo di 40c"), "the plan's floor for this item")

	-- A variant ("of the …") is not compared with the others.
	local link = mock.link(15210, { 12743 })
	a = G.Evaluate(15210, 100, 1, { link = link, commodity = false })
	check(a.source == "variant" and a.level == "none" and has(G.SourceText("variant"), "variante"), "an item with a variant gets no comparison")
end

-- ------------------------------------------------- beside the sell window
do
	local state = { loc = { bag = 0, slot = 1 }, price = 49, qty = 20, duration = 3 }
	local sell = mock.widget()
	sell.GetItem = function() return state.loc end
	sell.PriceInput = { GetAmount = function() return state.price end, SetAmount = function(_, v) state.price = v end }
	sell.GetQuantity = function() return state.qty end
	sell.GetDuration = function() return state.duration end
	sell.GetDepositAmount = function() return 15 * state.qty end
	AuctionHouseFrame.CommoditiesSellFrame = sell
	mock.fire("AUCTION_HOUSE_SHOW")
	check(#G.adapters == 1 and G.Status() == "game:commodities", "the guard stands beside the game's sell frame")
	mock.fire("AUCTION_HOUSE_SHOW")
	check(#G.adapters == 1, "once")
	local adapter = G.adapters[1]
	local line = adapter.line
	check(line ~= nil and adapter.box == nil, "in the game's own window the guard is one line, not a box")
	GameTooltip = mock.newTooltip()
	GameTooltip.SetOwner = function() end
	GameTooltip.Hide = function() end

	-- The window searched the item: the bait is there.
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	adapter.ticker.OnUpdate(adapter.ticker, 0.3)
	check(line:IsShown() and has(line.text:GetText(), "Sembra un'esca") and adapter.advice.level == "bad", "the line shows the bait warning")
	check(has(line.text:GetText(), "Clic: usa 99c"), "with the advised price a click away: " .. tostring(line.text:GetText()))
	line.OnEnter(line)
	local reasons = table.concat(GameTooltip.lines, "\n")
	check(has(reasons, "attenzione") and has(reasons, "Netto se vende: 46c") and has(reasons, "in questo momento"), "its reasons, the net and the source on hover: " .. reasons)
	check(AzerothCapitalDB.depositRate and AzerothCapitalDB.depositRate.faction == 3, "the deposit the game asks for 24 hours is kept as this kind of house's rate")

	-- One click puts it in the price field; posting stays the game's button.
	line:Click()
	check(state.price == 99, "the advised price goes in the price field")
	check(has(line.text:GetText(), "Prezzo giusto · rende 18s 80c") and adapter.advice.level ~= "bad", "and the line follows: the price is right, and what 20 bring: " .. tostring(line.text:GetText()))
	check(#mock.calls == 0, "nothing was posted, bought or cancelled by the guard")

	-- Typing another price is read at the next tick.
	state.price = 60
	adapter.ticker.OnUpdate(adapter.ticker, 0.3)
	check(has(line.text:GetText(), "Sembra basso") or has(line.text:GetText(), "esca"), "a new price is read by itself")

	-- An empty slot hides it; so does /ac guard.
	state.loc = nil
	G.Update(adapter)
	check(not line:IsShown(), "no item, no line")
	state.loc, state.price = { bag = 0, slot = 1 }, 49
	G.Update(adapter)
	check(line:IsShown(), "back with the item")
	SlashCmdList.AZEROTHCAPITAL("guard")
	check(AzerothCapitalDB.settings.guard == false and not line:IsShown(), "/ac guard turns it off")
	SlashCmdList.AZEROTHCAPITAL("guard")
	check(AzerothCapitalDB.settings.guard == true and line:IsShown(), "and on again")

	-- A window that changes shape breaks nothing.
	sell.PriceInput.GetAmount = function() error("gone") end
	G.Update(adapter)
	check(not line:IsShown() and #(AzerothCapitalDB.errors or {}) == 0, "a failing read hides the line, without errors")
	sell.PriceInput.GetAmount = function() return state.price end

	-- A post from another window at a bait price: said right after.
	state.loc = nil
	G.Update(adapter)
	mock.onScreen = {}
	local other = mock.widget()
	other.OnClick = function() C_AuctionHouse.PostCommodity({ bag = 0, slot = 1 }, 3, 20, 49) end
	other:Click()
	check(#mock.onScreen == 1 and has(mock.onScreen[1], "Peacebloom") and has(mock.onScreen[1], "esca"), "a bait price posted from another window is said at once")
	-- Not when the box is already showing that item, nor for a fair price.
	state.loc = { bag = 0, slot = 1 }
	G.Update(adapter)
	mock.onScreen = {}
	other:Click()
	check(#mock.onScreen == 0, "no second warning when the line shows it")
	state.loc = nil
	G.Update(adapter)
	other.OnClick = function() C_AuctionHouse.PostCommodity({ bag = 0, slot = 1 }, 3, 20, 99) end
	other:Click()
	check(#mock.onScreen == 0, "a fair price posted elsewhere is left alone")

	-- Auctionator's selling tab, when it is there.
	local aState = { price = 30 }
	AuctionatorSaleItemFrame = mock.widget()
	AuctionatorSaleItemFrame.itemInfo = { itemKey = { itemID = 765 }, location = { bag = 0, slot = 3 } }
	AuctionatorSaleItemFrame.Price = { GetAmount = function() return aState.price end, SetAmount = function(_, v) aState.price = v end }
	AuctionatorSaleItemFrame.Quantity = { GetNumber = function() return 7 end }
	mock.commodityResults[765] = {
		{ unitPrice = 30, quantity = 1, numOwnerItems = 0 },
		{ unitPrice = 60, quantity = 900, numOwnerItems = 0 },
		{ unitPrice = 61, quantity = 1200, numOwnerItems = 0 },
	}
	mock.fire("AUCTION_HOUSE_SHOW")
	check(#G.adapters == 2 and G.Status() == "game:commodities, auctionator", "and beside Auctionator's sale box")
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 765)
	local ab = G.adapters[2]
	G.Update(ab)
	check(ab.box:IsShown() and has(ab.box.text:GetText(), "Sembra un'esca") and has(ab.box.use:GetText(), "Usa 59c"), "the same advice there")
	ab.box.use:Click()
	check(aState.price == 59, "and the same button")
	AuctionatorSaleItemFrame = nil

	-- The self-test says where the guard stands.
	ns.Selftest(true)
	local noted = false
	for _, n in ipairs(AzerothCapitalDB.selftest.notes) do if has(n, "seller's guard: on, beside game:commodities, auctionator") then noted = true end end
	check(noted, "the self-test reports the guard")
end

-- --------------------------- Auctionator's prices, with nothing else
do
	local saved = AzerothCapitalAppData
	AzerothCapitalAppData = nil
	AzerothCapitalDB.scan, AzerothCapitalDB.seen = nil, nil
	G.live = {}
	check(ns.GetPrice(2447) == nil and ns.PriceSource(2447) == nil, "no scan, no search, no app, no Auctionator: no price")
	-- The character's Alchemy has been read (a recipe of it known): its
	-- herbs and vials get the usual advice, not «open Alchemy once».
	local recipes = ns.Char().recipes
	ns.Char().recipes = { [3170] = true }
	local ages = { [2447] = 0, [765] = 5, [3371] = 1 }
	local asked = {}
	Auctionator = { API = { v1 = {
		GetAuctionPriceByItemID = function(caller, id) asked[#asked + 1] = caller return ({ [2447] = 100, [765] = 60, [3371] = 1 })[id] end,
		GetAuctionAgeByItemID = function(_, id) return ages[id] end,
	} } }
	local min, market, sold = ns.GetPrice(2447)
	check(min == 100 and market == 100 and sold == nil and ns.PriceSource(2447) == "auctionator", "Auctionator's price stands in")
	check(asked[1] == "AzerothCapital", "asked under the addon's name")
	check(ns.GetPrice(765) == nil and ns.PriceSource(765) == nil, "a price over two days old is not used")
	check(ns.GetPrice(9999999) == nil, "nor an item it does not know")
	-- A price without an age (Auctionator says none past three weeks, or
	-- for an item never seen): not «today», not used.
	ages[2449] = nil
	local priced = Auctionator.API.v1.GetAuctionPriceByItemID
	Auctionator.API.v1.GetAuctionPriceByItemID = function(caller, id) if id == 2449 then return 80 end return priced(caller, id) end
	check(ns.Auctionator.Price(2449) == nil, "a price with no age is not taken for today's")
	Auctionator.API.v1.GetAuctionPriceByItemID = priced
	local a = G.Evaluate(2447, 70, 20, { commodity = true })
	check(a.source == "auctionator" and a.level == "warn" and has(a.lines[1].text, "30%") and has(G.SourceText(a.source), "Auctionator"), "the guard compares with it, and says so")
	-- At Blackwater it is no price of this house: Auctionator keeps the
	-- neutral house's prices with the faction's.
	-- Nor the minimum an undercut auction is kept above rather than
	-- cancelled (AuctionQueue.lua Q.Hold): three quarters of Auctionator's
	-- price at a faction house, none of it at Blackwater.
	local Q = ns.Queue
	local hold, floor = Q.Hold(2447, 60, 0)
	check(hold == "floor" and floor == 75, "at a faction house: Auctionator's price sets the minimum: " .. tostring(floor))
	mock.position = { map = 1434, x = 0.27, y = 0.77, name = "Stranglethorn Vale" }
	a = G.Evaluate(2447, 70, 20, { commodity = true })
	check(a.source == "none" and G.Ask(2447) == nil and G.SellPrice(2447, 20) == nil, "at Blackwater the guard does not take it for this house's price: " .. tostring(a.source))
	hold, floor = Q.Hold(2447, 60, 0)
	check(hold == nil and floor == nil, "nor the minimum under an undercut auction: " .. tostring(floor))
	mock.position = nil
	check(G.Ask(2447) == 100, "back at a faction house: it stands in again: " .. tostring(G.Ask(2447)))
	-- The tooltip says where the price comes from, and when a merchant pays
	-- more (the references with Shift held).
	local tip = mock.newTooltip()
	mock.tooltipHooks[1](tip, { id = 2447 })
	local text = table.concat(tip.lines, "\n")
	check(not has(text, "Dati: ") and has(text, "Prezzo | 100c"), "prices in the tooltip from Auctionator; today's: where they come from waits for Shift: " .. text)
	IsShiftKeyDown = function() return true end
	tip = mock.newTooltip()
	mock.tooltipHooks[1](tip, { id = 2447 })
	text = table.concat(tip.lines, "\n")
	check(has(tip.lines[#tip.lines], "Dati: Auctionator, oggi"), "with Shift too, last: " .. text)
	check(not has(text, "mercante"), "no merchant line when the auction pays more")
	tip = mock.newTooltip()
	mock.tooltipHooks[1](tip, { id = 3371 })
	text = table.concat(tip.lines, "\n")
	-- (The auction's side by the one valuation: after the cut and the
	-- deposits expected to be lost, as the verdict weighed it.)
	local v = G.Outlet(3371)
	check(tip.lines[1] == "Vendine 65 al mercante | 65c" and v.outlet == "merchant" and has(text, "Rende di più al mercante | 1c") and has(text, "all'asta " .. ns.Money(v.auction) .. " netti") and has(text, "Auctionator, 1 g fa"),
		"a merchant pays more than the auction nets, said first: " .. text)
	IsShiftKeyDown = function() return false end
	-- A version of Auctionator without these functions, or one that fails, breaks nothing.
	Auctionator.API.v1.GetAuctionPriceByItemID = function() error("changed") end
	check(ns.GetPrice(2447) == nil, "a failing call is no price")
	Auctionator.API.v1.GetAuctionPriceByItemID = nil
	check(ns.GetPrice(2447) == nil and #(AzerothCapitalDB.errors or {}) == 0, "a missing function is no price, and no error")
	-- The app's data and the player's scan come first.
	Auctionator.API.v1.GetAuctionPriceByItemID = function() return 999 end
	AzerothCapitalAppData = saved
	check(ns.GetPrice(2447) == 95 and ns.PriceSource(2447) == "app", "the app's price wins over Auctionator's")
	Auctionator = nil
	ns.Char().recipes = recipes
end

-- ---------------------------------------- the deposits the gold pays
-- (Of a line it pays in part, the units it pays.)
do
	local item, gold = 990101, GetMoney
	mock.itemInfo[item], mock.cachedItems[item] = { "Demo Wood", 1, 1, 0, 200, 9, 7, 0, 0 }, true
	local whole = G.Deposit(item, 218, 93)
	check(whole > 100, "218 of them ask a deposit: " .. whole)
	local wrong = {}
	for purse = 0, whole + 40, 7 do
		GetMoney = function() return purse end
		local paid, asks = G.DepositsPaid({ { i = item, need = 218, normal = 93, net = 21800 } })
		local n = paid[1] and paid[1].need or 0
		if n > 0 and G.Deposit(item, n, 93) > purse or n < 218 and G.Deposit(item, n + 1, 93) <= purse or (n == 0) ~= (asks == whole) or n > 0 and paid[1].net ~= n * 100 then
			wrong[#wrong + 1] = purse .. "c: " .. n
		end
	end
	check(#wrong == 0, "as many units as each purse pays the deposit of, not all or nothing: " .. table.concat(wrong, ", "))
	-- The next line gets what the first one leaves.
	GetMoney = function() return whole + G.Deposit(item, 10, 93) end
	local paid = G.DepositsPaid({ { i = item, need = 218, normal = 93 }, { i = item, need = 50, normal = 93 } })
	check(#paid == 2 and paid[1].need == 218 and paid[2].need >= 10 and paid[2].need < 50, "then the next line's: " .. tostring(paid[2] and paid[2].need))
	GetMoney = gold
end

check(#ns.MissingFiles() == 0, "every file loaded, the guard's included")
check(#(AzerothCapitalDB.errors or {}) == 0, "no errors recorded")
check(#mock.violations == 0, "restricted calls only in clicks: " .. table.concat(mock.violations, "; "))

io.write(string.format("seller's guard tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
