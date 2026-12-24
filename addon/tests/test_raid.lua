-- Tests of the raid night (Raid.lua): what the bags use up inside a raid
-- instance and what is a move, the nights and their median, the cost of a
-- typical night with craft or buy, the line that says when to stock up,
-- the item's tooltip and the terminal's block. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_raid.lua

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

-- The raid's consumables (game items; every figure here is synthetic):
-- name, quality, item level, level, stack, merchant pays, class, subclass,
-- binding, slot.
local FLASK, POTION, SOUP, SAPPER, TRINKET = 13512, 13444, 13931, 10646, 11815
mock.itemInfo[FLASK] = { "Flask of Supreme Power", 1, 60, 50, 1, 1000, 0, 3, 0 }
mock.itemInfo[POTION] = { "Major Mana Potion", 1, 59, 49, 5, 1000, 0, 1, 0 }
mock.itemInfo[SOUP] = { "Nightfin Soup", 1, 55, 45, 20, 150, 0, 5, 0 }
-- An explosive: trade goods, no gear, a use the game names.
mock.itemInfo[SAPPER] = { "Goblin Sapper Charge", 1, 50, 0, 10, 375, 7, 2, 0 }
-- Gear with a use: never a consumable.
mock.itemInfo[TRINKET] = { "Hand of Justice", 3, 58, 0, 1, 10000, 4, 0, 1, "INVTYPE_TRINKET" }
for _, id in ipairs({ FLASK, POTION, SOUP, SAPPER, TRINKET, 13463, 13467, 8925 }) do mock.cachedItems[id] = true end
mock.itemInfo[13463] = { "Dreamfoil", 1, 57, 0, 20, 30, 7, 9, 0 }
mock.itemInfo[13467] = { "Icecap", 1, 58, 0, 20, 30, 7, 9, 0 }
mock.itemInfo[8925] = { "Crystal Vial", 1, 50, 0, 20, 5, 7, 11, 0 }
mock.itemSpells = { [SAPPER] = 13241, [TRINKET] = 23271, [FLASK] = 17628, [POTION] = 17531 }

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
-- (An account past its first login: Today does not open by itself.)
AzerothCapitalDB.guide = { done = 1 }
mock.fire("PLAYER_LOGIN")
local R = ns.Raid
local c = AzerothCapitalDB.characters[mock.player.guid]

-- The raid's bag: its stacks by item, changed by the tests.
mock.containers[1] = {}
local bag = mock.containers[1]
local function set(id, n)
	for k = #bag, 1, -1 do
		if bag[k].itemID == id then table.remove(bag, k) end
	end
	if n > 0 then bag[#bag + 1] = { itemID = id, stackCount = n } end
	mock.fire("BAG_UPDATE_DELAYED")
end
local function enter(name, id)
	mock.instance = { name, "raid", id }
	mock.fire("PLAYER_ENTERING_WORLD")
end
local function leave()
	mock.instance = nil
	mock.fire("PLAYER_ENTERING_WORLD")
end

-- ------------------------------------------------------------ consumables
check(R.IsConsumable(FLASK) and R.IsConsumable(POTION) and R.IsConsumable(SOUP), "the Consumable class")
check(R.IsConsumable(SAPPER), "an item that is no gear with a use the game names")
check(not R.IsConsumable(TRINKET) and not R.IsConsumable(2447) and not R.IsConsumable(6948), "gear, a herb, the Hearthstone: not consumables (the Hearthstone is never used up anyway)")

-- ----------------------------------------------------------- measuring
set(FLASK, 6) set(POTION, 10) set(SOUP, 5) set(SAPPER, 3)
set(POTION, 8)
check(c.raid == nil, "outside a raid nothing is recorded")
mock.instance = { "Ragefire Chasm", "party", 389 }
mock.fire("PLAYER_ENTERING_WORLD")
set(POTION, 7)
check(c.raid == nil and not R.Inside(), "a dungeon is no raid")
leave()

local night1 = mock.now
enter("Molten Core", 409)
check(R.Inside() and type(c.raid) == "table" and #c.raid == 1 and c.raid[1].r[409] == "Molten Core", "inside a raid: a night begins")
set(FLASK, 5) set(POTION, 4) set(SAPPER, 2)
check(c.raid[1].u[FLASK] == 1 and c.raid[1].u[POTION] == 3 and c.raid[1].u[SAPPER] == 1, "drops inside a raid are uses")
set(POTION, 9)
check(c.raid[1].u[POTION] == 3, "loot or a trade adds: nothing counted")
-- A trade: what leaves while the window is open, and just after, is a move.
mock.fire("TRADE_SHOW")
set(FLASK, 3)
mock.fire("TRADE_CLOSED")
set(SOUP, 4)
check(c.raid[1].u[FLASK] == 1 and c.raid[1].u[SOUP] == nil, "a trade's units and the drop just after it are moves")
mock.now = mock.now + 10
set(SOUP, 3)
check(c.raid[1].u[SOUP] == 1, "a few seconds later a drop is a use again")
-- Mail, bank, a merchant (a sale): moves.
for _, w in ipairs({ { "MAIL_SHOW", "MAIL_CLOSED" }, { "BANKFRAME_OPENED", "BANKFRAME_CLOSED" }, { "MERCHANT_SHOW", "MERCHANT_CLOSED" } }) do
	mock.fire(w[1])
	set(SOUP, 2)
	mock.fire(w[2])
	mock.now = mock.now + 10
	set(SOUP, 3)
end
check(c.raid[1].u[SOUP] == 1, "what goes by mail, to the bank or to a merchant is no use")
-- A destroy: the item on the cursor, then gone.
mock.cursor = SAPPER
mock.fire("CURSOR_CHANGED")
set(SAPPER, 1)
DeleteCursorItem()
mock.fire("CURSOR_CHANGED")
check(c.raid[1].u[SAPPER] == 1, "an item destroyed from the cursor is no use")
mock.now = mock.now + 10
set(POTION, 8)
check(c.raid[1].u[POTION] == 4, "afterwards a potion drunk counts again")
-- Out and in again within the evening (a repair, Onyxia after): one night.
mock.now = mock.now + 3600
leave()
check(not R.Inside(), "out of the raid")
set(POTION, 6)
check(c.raid[1].u[POTION] == 4, "outside, nothing is counted")
mock.now = mock.now + 1800
enter("Onyxia's Lair", 249)
set(POTION, 5)
check(#c.raid == 1 and c.raid[1].u[POTION] == 5 and c.raid[1].r[249] == "Onyxia's Lair" and c.raid[1].at == night1, "back within six hours: the same night, both raids")
-- A /reload inside: the night goes on from the bags as they are.
mock.fire("PLAYER_ENTERING_WORLD")
set(POTION, 4)
check(#c.raid == 1 and c.raid[1].u[POTION] == 6, "a reload inside goes on with the same night")
check(#R.Nights(c) == 0, "while inside, the night going on is not a typical night yet")
leave()
check(#R.Nights(c) == 1, "once out, it counts")

-- A raid passed through: a night that used nothing goes when the next begins.
mock.now = mock.now + 7 * 3600
enter("Molten Core", 409)
check(#c.raid == 2, "seven hours later: a new night")
leave()
mock.now = mock.now + 7 * 3600
enter("Molten Core", 409)
check(#c.raid == 2 and next(c.raid[2].u) == nil, "the night that used nothing made way for the next")
set(FLASK, 2) set(POTION, 1)
leave()
check(#R.Nights(c) == 2, "two nights recorded")

-- Eight nights at most.
for k = 1, 9 do
	mock.now = mock.now + 24 * 3600
	set(POTION, 10)
	enter("Molten Core", 409)
	set(POTION, 10 - k % 3 - 1)
	leave()
end
check(#c.raid == R.KEEP and #R.Nights(c) == R.KEEP, "the last 8 nights are kept: " .. #c.raid)

-- ------------------------------------------------------------- medians
local function nightOf(u) return { at = 1, u = u } end
local per = R.PerNight({ nightOf({ [FLASK] = 3, [POTION] = 1 }), nightOf({ [FLASK] = 2 }), nightOf({ [FLASK] = 3, [SOUP] = 4 }) })
check(per[FLASK] == 3 and per[POTION] == nil and per[SOUP] == nil, "the median of the nights: once in three nights is no part of a typical night")
per = R.PerNight({ nightOf({ [FLASK] = 3 }), nightOf({ [FLASK] = 2 }), nightOf({ [FLASK] = 1, [POTION] = 2 }), nightOf({ [POTION] = 2 }) })
check(per[FLASK] == 1.5 and per[POTION] == 1, "an even count: the two middle nights halved")
check(R.Units(1.5) == "1,5" and R.Units(3) == "3", "units as Italian writes them")

-- ------------------------------------------------- the night's cost
-- Three known nights; prices from a scan of this house.
c.raid = {
	{ at = mock.now - 9 * 86400, e = mock.now - 9 * 86400 + 10800, r = { [409] = "Molten Core" }, u = { [FLASK] = 3, [POTION] = 5 } },
	{ at = mock.now - 5 * 86400, e = mock.now - 5 * 86400 + 10800, r = { [409] = "Molten Core" }, u = { [FLASK] = 3, [POTION] = 4 } },
	{ at = mock.now - 2 * 86400, e = mock.now - 2 * 86400 + 10800, r = { [409] = "Molten Core" }, u = { [FLASK] = 2, [POTION] = 6, [SOUP] = 1 } },
}
for k = #bag, 1, -1 do table.remove(bag, k) end
AzerothCapitalDB.scan = { at = mock.now - 300, market = ns.Scan.Market(), listings = 9, items = {
	[FLASK] = { 6500, 100, 10, 6500, { 6500, 100 } },
	[POTION] = { 5000, 100, 10, 5000, { 5000, 100 } },
	[13463] = { 1000, 500, 10, 1000, { 1000, 500 } },
	[13467] = { 500, 500, 10, 500, { 500, 500 } },
	[8925] = { 100, 500, 10, 100, { 100, 500 } },
} }
-- The potion's recipe, known by this character.
AzerothCapitalDB.schematics[17580] = { name = "Major Mana Potion", prof = "Alchemy", out = POTION, min = 1, max = 1, r = { { 13463, 3 }, { 13467, 2 }, { 8925, 1 } } }
c.recipes = c.recipes or {}
c.recipes[17580] = true
local usual = { [FLASK] = 10000, [POTION] = 5000 }
ns.Usual = function(id) return usual[id], usual[id] and "scans" or nil end
ns.SetLanguage("en")
mock.fire("BAG_UPDATE_DELAYED")
local v = R.View()
check(v.nights == 3 and #v.lines == 2, "three nights, two items in a typical night: " .. tostring(v.nights) .. "/" .. #v.lines)
local potion, flask = v.lines[1], v.lines[2]
check(potion.i == POTION and potion.n == 5 and potion.buy == 5000 and potion.craft == 4100 and potion.cheaper == "craft" and potion.saving == 900,
	"the potion: 5 a night, buy 50s, craft 41s (materials at today's prices): crafting is cheaper by 9s")
check(potion.night == 20500 and potion.who ~= nil, "a night of potions the cheaper way, and who knows the recipe")
check(flask.i == FLASK and flask.n == 3 and flask.buy == 6500 and flask.craft == nil and flask.night == 19500, "the flask: 3 a night, bought at 65s")
check(v.total == 44500 and v.best == 40000 and v.unpriced == 0, "a night: 4g 45s bought, 4g crafting the potions")
-- Stock up: the flasks are 35 % under their usual price, none held.
local s = v.stock
check(s and s.i == FLASK and s.pct == 35 and s.units == 6, "the flasks: 35 % under, two nights' worth to buy")
check(s and s.text == "Flask of Supreme Power is 35 % under its usual price: buy for 2 nights (6)", "in one line: " .. tostring(s and s.text))
-- On the shopping list too, after what earns, within the gold: at 20 %
-- under the usual price at most, with the reason.
do
	local function line()
		for _, e in ipairs(ns.Queue.BuyList()) do if e.kind == "raid" then return e end end
	end
	local gold = mock.player.money
	mock.player.money = 10000000
	ns.Session.startMoney = nil
	mock.now = mock.now + 1
	mock.fire("PLAYER_MONEY")
	local e = line()
	check(e and e.i == FLASK and e.need == 6 and e.max == 8000, "six flasks on the list, at 80s at most: " .. tostring(e and e.need) .. " " .. tostring(e and e.max))
	check(e and e.why == "For your next 2 raid nights: they use 6, and it is 35 % under its usual price.", "why: " .. tostring(e and e.why))
	check(e and has(ns.NativeAuction.PurposeTag(e), "for your raids") and has(ns.NativeAuction.ChipText(e), "Flask of Supreme Power ×6 max 80s"), "its tag on the chip: " .. tostring(e and ns.NativeAuction.ChipText(e)))
	local verdict = ns.Native.Verdict(FLASK)
	check(verdict and verdict.kind == "buy" and has(verdict.text, "Buy up to 6, max 80s") and has(verdict.detail, "raid nights"), "and the flask's tooltip says so: " .. tostring(verdict and verdict.text))
	-- Bought and still in the mailbox: it counts as held at once.
	ns.Queue.Record(FLASK, 4, 26000)
	e = line()
	check(e and e.need == 2, "four bought, two to go: " .. tostring(e and e.need))
	table.remove(ns.Queue.Log().log)
	ns.Touch()
	mock.player.money = 26000
	mock.now = mock.now + 1
	mock.fire("PLAYER_MONEY")
	e = line()
	check(e and e.need >= 1 and e.need < 6 and e.need * e.max <= 26000, "no more than the gold pays: " .. tostring(e and e.need))
	mock.player.money = 0
	mock.now = mock.now + 1
	mock.fire("PLAYER_MONEY")
	check(line() == nil, "without gold, nothing")
	mock.player.money = 10000000
	mock.now = mock.now + 21 * 86400
	mock.fire("PLAYER_MONEY")
	check(line() == nil, "three weeks without a raid: nothing")
	mock.now = mock.now - 21 * 86400
	mock.player.money = gold
	mock.fire("PLAYER_MONEY")
end
-- Flasks held for the two nights: nothing to say.
local count = C_Item.GetItemCount
C_Item.GetItemCount = function(id) if id == FLASK then return 6 end return count(id) end
mock.now = mock.now + 2
mock.fire("BAG_UPDATE_DELAYED")
check(R.View().stock == nil, "enough held for two nights: no line")
C_Item.GetItemCount = count
-- No usual price (a new normal after a supply change): nothing to say.
usual[FLASK] = nil
mock.now = mock.now + 2
mock.fire("BAG_UPDATE_DELAYED")
check(R.View().stock == nil, "no usual price: no line")
usual[FLASK] = 7000
mock.now = mock.now + 2
mock.fire("BAG_UPDATE_DELAYED")
check(R.View().stock == nil, "7 % under its usual price is not clearly under: no line")
usual[FLASK] = 10000
mock.now = mock.now + 2
mock.fire("BAG_UPDATE_DELAYED")

-- ------------------------------------------------------------- the tooltip
local tip = mock.newTooltip()
mock.tooltipHooks[1](tip, { id = POTION })
check(has(table.concat(tip.lines, "\n"), "Your raid night uses 5 · craft 41s / buy 50s"), "the potion's tooltip: " .. table.concat(tip.lines, " / "))
tip = mock.newTooltip()
mock.tooltipHooks[1](tip, { id = FLASK })
check(has(table.concat(tip.lines, "\n"), "Your raid night uses 3 · buy 65s"), "the flask's: " .. table.concat(tip.lines, " / "))
tip = mock.newTooltip()
mock.tooltipHooks[1](tip, { id = SOUP })
check(not has(table.concat(tip.lines, "\n"), "raid night"), "the soup of one night: no line")

-- ------------------------------------------------- kept from sale
-- What the next two nights use is never offered for sale (R.Keep): six
-- flasks and ten potions; the soup of one night is free.
do
	check(R.Keep(FLASK) == 6 and R.Keep(POTION) == 10 and R.Keep(SOUP) == 0, "kept: " .. R.Keep(FLASK) .. "/" .. R.Keep(POTION) .. "/" .. R.Keep(SOUP))
	local N, Q, T = ns.Native, ns.Queue, ns.Terminal
	local held = C_Item.GetItemCount
	C_Item.GetItemCount = function(id)
		local n = 0
		for _, s in ipairs(bag) do if s.itemID == id then n = n + s.stackCount end end
		return n
	end
	bag[#bag + 1] = { itemID = POTION, stackCount = 14, hyperlink = "|Hitem:" .. POTION .. "|h" }
	bag[#bag + 1] = { itemID = FLASK, stackCount = 4, hyperlink = "|Hitem:" .. FLASK .. "|h" }
	mock.now = mock.now + 2
	mock.fire("BAG_UPDATE_DELAYED")
	check(N.Spare(POTION, 14) == 4 and N.Spare(FLASK, 4) == 0 and N.Spare(SOUP, 3) == 3, "free to sell: four potions, no flask")
	local stock = {}
	for _, l in ipairs(T.LocalStock()) do stock[l.i] = l end
	check(stock[POTION] and stock[POTION].n == 4 and not stock[FLASK], "the bags' list: four potions, no flask")
	for _, e in ipairs(Q.PostList()) do check(e.i ~= FLASK and (e.i ~= POTION or e.need <= 4), "the auction house's list too: " .. e.i .. " x" .. e.need) end
	local v = N.Verdict(FLASK)
	check(not v or v.kind ~= "sell", "no word to sell the flask: " .. tostring(v and v.text))
	-- Its last night three weeks ago: it no longer raids.
	mock.now = mock.now + 21 * 86400
	mock.fire("BAG_UPDATE_DELAYED")
	check(R.Keep(FLASK) == 0 and N.Spare(FLASK, 4) == 4, "three weeks without a raid: nothing is kept")
	mock.now = mock.now - 21 * 86400
	for k = #bag, 1, -1 do table.remove(bag, k) end
	C_Item.GetItemCount = held
	mock.now = mock.now + 2
	mock.fire("BAG_UPDATE_DELAYED")
end

-- ------------------------------------------------------------ the terminal
local rows = R.TerminalLines(10)
check(#rows == 4 and has(rows[1][1], "Raid night: about 4g 45s") and has(rows[1][2], "3 nights"), "the head row: a night's cost: " .. tostring(rows[1] and rows[1][1]))
check(has(rows[2][1], "Flask of Supreme Power is 35 % under its usual price") and rows[2][3] == FLASK, "then the line to stock up")
check(rows[3][1] == "5× Major Mana Potion" and rows[3][2] == "craft 41s" and rows[4][1] == "3× Flask of Supreme Power" and rows[4][2] == "65s", "then the items, the costliest night first, the cheaper way beside")
check(#R.TerminalLines(2) == 2 and #R.TerminalLines(0) == 0, "no more rows than the room")
ns.Terminal.Toggle()
ns.Terminal.Select("production")
local found = false
for _, b in ipairs(ns.Terminal.panes.production.crafts.rows) do
	if b:IsShown() and has(b.left:GetText(), "Raid night") then found = true end
end
check(found, "the block in the Production tab")
-- Before any night: nothing to show, so nothing shown.
c.raid = nil
mock.now = mock.now + 2
mock.fire("BAG_UPDATE_DELAYED")
rows = R.TerminalLines(10)
check(#rows == 0, "before any night: no row")
tip = mock.newTooltip()
mock.tooltipHooks[1](tip, { id = POTION })
check(not has(table.concat(tip.lines, "\n"), "raid night"), "and no tooltip line")
check(#ns.MissingFiles() == 0, "Raid.lua loaded")

io.write(string.format("raid tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
