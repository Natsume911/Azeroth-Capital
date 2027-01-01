-- Tests of the newest price winning over the older one (Guard.lua G.Newest)
-- and of the word said when a craft stops paying (Caution.lua), on the case
-- that showed the need: a flask whose Black Lotus was bought out between the
-- scan and the player's search, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_caution.lua
--
-- The scan of 15:05 had the lotus at 2g 34s: 2g 67s gained a flask. Ten
-- minutes later a search showed it at 6g 16s: 1g 51s lost. Three minutes
-- after that the addon went back to the scan, and said 2g 82s gained again.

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
ns.SetLanguage("en")
local DB = AzerothCapitalDB
DB.settings.autoScan, DB.settings.autoMail, DB.settings.autoBank = false, false, false
local G, S, C, K, H, Q = ns.Guard, ns.Scan, ns.CraftQueue, ns.NativeCraft, ns.Home, ns.Caution

local LOTUS, DREAMFOIL, SAGE, VIAL, FLASK = 13468, 13463, 13465, 8925, 13512
local SUPREME = 17637
local names = { [LOTUS] = "Black Lotus", [DREAMFOIL] = "Dreamfoil", [SAGE] = "Mountain Silversage", [VIAL] = "Crystal Vial", [FLASK] = "Flask of Supreme Power" }
C_Item.GetItemNameByID = function(id) return names[id] end
C_Item.GetItemInfo = function(id) return names[id] end
local bags = {}
C_Item.GetItemCount = function(id) return bags[id] or 0 end
GetMoney = function() return 2000000 end
ns.Session.startMoney = 2000000
for id in pairs(names) do mock.commodities[id] = true end
DB.schematics = { [SUPREME] = { name = names[FLASK], prof = "Alchemy", out = FLASK, min = 1, max = 1, r = { { DREAMFOIL, 20 }, { SAGE, 6 }, { LOTUS, 1 }, { VIAL, 1 } } } }
ns.Char().recipes = { [SUPREME] = { prof = "Alchemy" } }
ns.Char().professions = { { name = "Alchemy", rank = 300, max = 300 } }
C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alchemy", skillLevel = 300, maxSkillLevel = 300 } end
C_TradeSkillUI.GetRecipeInfo = function(id) return { recipeID = id, name = names[FLASK], learned = true } end

local market = S.Market()
local function line(levels, mv)
	local flat, units = {}, 0
	for _, l in ipairs(levels) do
		flat[#flat + 1], flat[#flat + 2] = l[1], l[2]
		units = units + l[2]
	end
	return { levels[1][1], units, #levels, mv or levels[1][1], flat }
end
local function scan()
	DB.scans, DB.seen, G.live = {}, nil, {}
	Q.said = {}
	DB.scan = { at = mock.now, market = market, listings = 9000, names = {}, items = {
		[LOTUS] = line({ { 23400, 160 }, { 24500, 15 } }), [DREAMFOIL] = line({ { 2373, 900 } }), [SAGE] = line({ { 500, 400 } }),
		[VIAL] = line({ { 495, 300 } }), [FLASK] = line({ { 108400, 30 }, { 110000, 40 } }) } }
	ns.Touch()
	K.Forget()
end
local function units(price, n, mine) return { unitPrice = price, quantity = n, numOwnerItems = mine or 0 } end
local function search(id, rows)
	mock.commodityResults[id] = rows
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", id)
end
-- A browse (the game's search bar, Auctionator's Shopping tab): the lowest
-- price and the units of each line, nothing else.
local function browse(list)
	local out = {}
	for _, x in ipairs(list) do out[#out + 1] = { itemKey = { itemID = x[1], itemLevel = 0, itemSuffix = 0 }, minPrice = x[2], totalQuantity = x[3] } end
	mock.fire("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", out)
end
local function later(seconds)
	mock.now = mock.now + seconds
	ns.Touch()
	K.Forget()
end
local function profit() return C.Value(SUPREME).profit end
local function today()
	for _, o in ipairs(H.Opportunities(40)) do if o.kind == "craft" and o.spell == SUPREME then return o end end
	return nil
end
-- The news of a craft that stopped paying (one a recipe).
local function stops()
	local out = {}
	for _, e in ipairs(DB.news or {}) do if tostring(e.key):sub(1, 5) == "stop:" then out[#out + 1] = e end end
	return out
end
local function fresh()
	DB.news, ns.News.session, mock.onScreen, mock.sounds = {}, {}, {}, 0
end

S.atAuctionHouse = true
AuctionHouseFrame:Show()

-- ------------------------------------- the case: the lotus, by a browse
do
	scan()
	fresh()
	local before = profit()
	check(before > 20000, "at the scan's prices the flask pays: " .. tostring(before))
	check(today() ~= nil and today().gold > 0, "and Today says so")
	check(has(K.DetailText(SUPREME), "+"), "and the profession window: " .. tostring(K.DetailText(SUPREME)))
	check(#stops() == 0, "nothing to stop yet")

	later(600)
	browse({ { LOTUS, 61600, 156 }, { DREAMFOIL, 2595, 900 } })
	local at = profit()
	check(at < -10000, "searched: it loses: " .. tostring(at))
	check(#stops() == 1, "said at once, once: " .. #stops())
	local e = stops()[1]
	check(e and e.urgent and mock.sounds == 1 and #mock.onScreen == 1, "in the middle of the screen, with the sound")
	check(e and has(e.text, "Stop: Black Lotus costs 6g 16s now (it was 2g 34s)") and has(e.text, "Flask of Supreme Power loses") and has(e.text, "do not buy"), "what moved, and what it does: " .. tostring(e and e.text))
	check(e and has(e.text, "comes back within a day or two"), "a jump that comes back")
	check(has(mock.onScreen[1], "Black Lotus costs 6g 16s now"), "the short line: " .. tostring(mock.onScreen[1]))

	-- Three minutes, ten, an hour later: the same answer everywhere, until
	-- something newer is seen.
	for _, wait in ipairs({ 181, 420, 3600 }) do
		later(wait)
		check(profit() == at, "after " .. wait .. " s more: the newest price stands: " .. tostring(profit()))
		check(today() == nil, "and Today offers it no more")
		check(has(K.DetailText(SUPREME), "-"), "nor does the profession window: " .. tostring(K.DetailText(SUPREME)))
	end
	check(#stops() == 1, "not said again")
	local r = ns.Sets.ForRecipe(SUPREME, 10)
	local l
	for _, x in ipairs(r.lines) do if x.i == LOTUS then l = x end end
	check(l and l.need == 10 and l.cost == 616000, "the materials' list counts what they cost now: " .. tostring(l and l.cost))
	check(has(Q.LossText({ spell = SUPREME, crafts = 10 }), "At today's prices you lose") and Q.LossText({ spell = SUPREME, from = "path" }) == nil and Q.LossText({ follow = "path", spell = SUPREME }) == nil,
		"said over the list of its materials, not on the path's")

	-- A scan that finds it back down: it pays again.
	mock.now = mock.now + 60
	local old = DB.scan
	DB.scan = { at = mock.now, market = market, listings = 9000, names = {}, items = old.items }
	S.PruneSeen(market, mock.now)
	later(1)
	check(profit() > 20000, "a newer scan wins over the older search: " .. tostring(profit()))
end

-- ----------------------------------- the same with the item's own search
do
	scan()
	fresh()
	K.DetailText(SUPREME)
	later(600)
	search(LOTUS, { units(61598, 3), units(61599, 133), units(61600, 20) })
	local at = profit()
	check(at < -9000 and #stops() == 1, "its own search: it loses, said: " .. tostring(at) .. " " .. #stops())
	local b, from = G.BookFor(LOTUS)
	check(from == "live" and b.lowest == 61598 and #b.levels == 3, "the search just made")
	later(181)
	b, from = G.BookFor(LOTUS)
	check(from == "search" and b.lowest == 61598 and #b.levels == 3 and profit() == at, "three minutes later: still that search, not the older scan: " .. tostring(from) .. " " .. tostring(profit()))
	later(2 * 3600)
	check(select(2, G.BookFor(LOTUS)) == nil, "two hours later no book is at hand")
	check(profit() < 0, "and the lowest price seen still stands: " .. tostring(profit()))
end

-- ---------------------------------------- the levels put right by a browse
do
	scan()
	later(300)
	local b, from = G.Newest(LOTUS)
	check(from == "scan" and #b.levels == 2 and b.total == 175, "nothing searched: the scan's levels")
	browse({ { LOTUS, 24500, 15 } })
	b, from = G.Newest(LOTUS)
	check(from == "search" and #b.levels == 1 and b.levels[1][1] == 24500 and b.levels[1][2] == 15 and b.total == 15, "the cheapest level gone: the next one stands")
	later(60)
	browse({ { LOTUS, 20000, 65 } })
	b = G.Newest(LOTUS)
	check(b.levels[1][1] == 20000 and b.levels[1][2] == 1 and b.levels[2][1] == 23400, "a cheaper one: added, one unit at least known: " .. tostring(b.levels[1][2]))
	later(60)
	browse({ { LOTUS, 20000, 225 } })
	b = G.Newest(LOTUS)
	check(b.levels[1][2] == 50, "fifty more than the levels account for: at it: " .. tostring(b.levels[1][2]))
	check(G.Ask(LOTUS) == 20000, "what it can be sold at now: " .. tostring((G.Ask(LOTUS))))
	-- One the scan did not see at all.
	DB.scan.items[LOTUS] = nil
	later(60)
	browse({ { LOTUS, 30000, 4 } })
	b, from = G.Newest(LOTUS)
	check(from == "search" and b.levels[1][1] == 30000 and b.levels[1][2] == 4, "listed since the scan: on sale")
	-- The player's own price: no competition, never a price to go under.
	scan()
	later(60)
	local open = ns.Auctions.Open
	ns.Auctions.Open = function() return { { item = LOTUS, price = 20000, house = "f", qty = 1, left = 1, id = 9 } } end
	browse({ { LOTUS, 20000, 176 } })
	b = G.Newest(LOTUS)
	check(b.levels[1][1] == 23400, "the lowest is the player's own: the others' stand: " .. tostring(b.levels[1][1]))
	ns.Auctions.Open = open
	ns.Touch()
	-- Another house's search is no word on this one.
	scan()
	later(60)
	G.live[LOTUS] = { at = mock.now, levels = { { 99999, 5 } }, total = 5, commodity = true, market = "eu/normal/neutral" }
	later(200)
	b, from = G.Newest(LOTUS)
	check(from == "scan" and b.levels[1][1] == 23400, "a search of the other house, minutes ago: not this one's")
end

-- ------------------------------------------------------ when nothing is said
do
	-- A small rise: it pays less, and still pays.
	scan()
	fresh()
	K.DetailText(SUPREME)
	later(60)
	browse({ { LOTUS, 30000, 100 } })
	check(profit() > 0 and #stops() == 0, "it still pays: nothing said")
	-- Then out of pocket, by a second rise: the price before is the last one
	-- said.
	K.DetailText(SUPREME)
	later(60)
	browse({ { LOTUS, 55000, 100 } })
	check(#stops() == 1 and has(stops()[1].text, "it was 3g"), "then it does not: " .. tostring(stops()[1] and stops()[1].text))
	check(stops()[1] and not has(stops()[1].text, "within a day or two"), "less than twice: no word on coming back")

	-- All the materials at hand: nothing to stop; selling them is said.
	scan()
	fresh()
	bags = { [DREAMFOIL] = 20, [SAGE] = 6, [LOTUS] = 1, [VIAL] = 1 }
	later(60)
	K.DetailText(SUPREME)
	browse({ { LOTUS, 61600, 156 } })
	check(#stops() == 0, "the materials at hand: nothing to buy, nothing to stop")
	later(1)
	check(has(K.DetailText(SUPREME), "You have the materials: selling them as they are brings"), "what they would bring: " .. tostring(K.DetailText(SUPREME)))
	bags = {}
	later(1)
	check(not has(K.DetailText(SUPREME), "selling them as they are"), "none at hand: not said")

	-- The materials used up since: no price moved.
	local function at(unit, left, gain) return { profit = gain, cost = 1000, revenue = 900, units = { [LOTUS] = { n = 1, left = left, unit = unit } } } end
	check(Q.Cause(at(800, 1, 30), at(800, 1, -60)) == nil, "no price moved: no cause")
	check(Q.Cause(at(800, 1, 10), at(805, 1, -5)) == nil, "a few copper: no word")
	check(Q.Cause(at(800, 0, 30), at(1400, 0, -600)) == nil, "nothing to buy: no cause")
	check(Q.Cause(at(800, 1, 30), at(1400, 1, -570)).i == LOTUS, "a price that moved: that one")

	-- Away from the auction house a page drawn again says nothing.
	scan()
	fresh()
	K.DetailText(SUPREME)
	later(60)
	S.atAuctionHouse = false
	DB.scan.items[LOTUS] = line({ { 61600, 156 } })
	later(1)
	K.DetailText(SUPREME)
	check(#stops() == 0, "away from the auction house: nothing")
	S.atAuctionHouse = true
end

-- ------------------------------------------- the product that came down
do
	scan()
	fresh()
	K.DetailText(SUPREME)
	later(120)
	browse({ { FLASK, 70000, 300 } })
	local e = stops()[1]
	check(e and has(e.text, "Flask of Supreme Power sells at 7g now (it was 10g 84s)") and has(e.text, "do not buy them"), "the product's price: " .. tostring(e and e.text))
end

-- ------------------------------ what the player chose, before any search
do
	scan()
	fresh()
	check(K.Remember({ spell = SUPREME, crafts = 10, from = "box", name = names[FLASK] }), "on the shopping list")
	Q.said = {}
	mock.fire("AUCTION_HOUSE_SHOW")
	check(Q.said[SUPREME] and Q.said[SUPREME].mine and Q.said[SUPREME].profit > 0, "read as the house opens")
	-- The scan of this visit finds the lotus bought out.
	later(30)
	DB.scan = { at = mock.now, market = market, listings = 9000, names = {}, items = DB.scan.items }
	DB.scan.items[LOTUS] = line({ { 61600, 156 } })
	later(1)
	Q.Moved()
	check(#stops() == 1, "a scan that turns it: said too")
	-- One never chosen: a scan alone says nothing (a search does).
	K.ForgetRemembered()
	scan()
	fresh()
	K.DetailText(SUPREME)
	DB.scan.items[LOTUS] = line({ { 61600, 156 } })
	later(1)
	Q.Moved()
	check(#stops() == 0, "not chosen: not said after a scan")
end

-- ---------------------------- as many as are still to make, not one alone
do
	-- Ten on the list, the bags cover one: the nine to buy for lose.
	scan()
	fresh()
	bags = { [DREAMFOIL] = 20, [SAGE] = 6, [LOTUS] = 1, [VIAL] = 1 }
	later(1)
	K.Remember({ spell = SUPREME, crafts = 10, from = "box", name = names[FLASK] })
	Q.said = {}
	mock.fire("AUCTION_HOUSE_SHOW")
	check(Q.said[SUPREME].n == 10, "read for the ten of the list")
	later(60)
	browse({ { LOTUS, 61600, 156 } })
	local all = C.Value(SUPREME, {}, 10).profit
	check(#stops() == 1 and all < -80000, "the nine to buy for lose: said: " .. #stops())
	check(has(Q.LossText(K.Remembered()), "you lose " .. ns.Coins(math.floor(-all / 10 + 0.5)) .. " a craft"), "the same loss over the list: " .. tostring(Q.LossText(K.Remembered())))
	K.ForgetRemembered()

	-- The cheap ones just bought, all he needs: the dearer ones left on sale
	-- are no word to him; what they would bring sold is said as such.
	bags = {}
	scan()
	fresh()
	K.DetailText(SUPREME)
	K.Remember({ spell = SUPREME, crafts = 10, from = "box", name = names[FLASK] })
	later(30)
	search(LOTUS, { units(23400, 10), units(61600, 20) })
	bags = { [LOTUS] = 10 }
	later(5)
	search(LOTUS, { units(61600, 20) })
	check(profit() < 0 and #stops() == 0, "the player's own purchase: nothing to stop: " .. tostring(stops()[1] and stops()[1].text))
	check(has(Q.LossText(K.Remembered()), "Selling the materials you hold brings"), "what they would bring: " .. tostring(Q.LossText(K.Remembered())))
	K.ForgetRemembered()
	bags = {}

	-- Out of pocket in two steps, the first too small for a word.
	scan()
	fresh()
	K.DetailText(SUPREME)
	local gain = profit()
	later(60)
	browse({ { LOTUS, 23400 + gain - 500, 156 } })
	check(profit() > 0 and #stops() == 0, "it still pays, just")
	later(60)
	browse({ { LOTUS, 23400 + gain + 900, 156 } })
	check(profit() < 0 and #stops() == 0, "a few copper under: no word")
	later(60)
	browse({ { LOTUS, 95000, 156 } })
	check(#stops() == 1 and has(stops()[1].text, "Black Lotus costs 9g 50s now"), "then for good: said: " .. tostring(stops()[1] and stops()[1].text))
	later(700)
	browse({ { LOTUS, 95000, 156 } })
	check(#stops() == 1 and Q.said[SUPREME].paid == nil, "once")
end

-- A browse with an item the profession's window shows: its figures again.
do
	scan()
	fresh()
	mock.installBlizzardFrames()
	ProfessionsFrame:Show()
	local shown, drawn = K.ShowsAny, 0
	local moved = K.PricesMoved
	K.ShowsAny = function(ids) return ids[LOTUS] ~= nil end
	K.PricesMoved = function() drawn = drawn + 1 return moved() end
	later(60)
	browse({ { SAGE, 700, 20 } })
	check(drawn == 0, "another item: not drawn again")
	browse({ { LOTUS, 30000, 20 } })
	check(drawn == 1, "one it shows: drawn again")
	K.ShowsAny, K.PricesMoved = shown, moved
	ProfessionsFrame:Hide()
end

-- The item's page dates what was searched.
do
	scan()
	later(60)
	browse({ { LOTUS, 61600, 156 } })
	local function notes() return table.concat(ns.Terminal.Item(LOTUS).notes, "\n") end
	later(3 * 86400)
	check(has(notes(), "On sale (your search 3 days ago)"), "three days later it says so: " .. notes())
end

-- In Italian, and every file with them.
ns.SetLanguage("it")
do
	local _, short = Q.Text({ name = "Flask of Supreme Power", out = FLASK, profit = -15100 }, { i = LOTUS, from = 23400, to = 61600 })
	check(has(short, "Fermati: Black Lotus ora costa 6g 16s") and #short <= ns.News.SHORT, "the short line fits: " .. #short .. " " .. short)
	_, short = Q.Text({ name = "Flask of Supreme Power", out = FLASK, profit = -15100 }, { i = FLASK, from = 133000, to = 105400, sale = true })
	check(has(short, "ora si vende a 10g 54s, perdi 1g 51s a creazione") and #short <= ns.News.SHORT, "and that of a fallen sale price says it: " .. #short .. " " .. short)
end
check(#ns.MissingFiles() == 0, "every file loads")
check(#(mock.recorded or {}) == 0, "no error recorded: " .. tostring((mock.recorded or {})[1]))

io.write(string.format("caution tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
