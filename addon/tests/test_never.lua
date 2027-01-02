-- Tests of "Never this item" (Never.lua): chosen in game or in the app, one
-- list; gone from every list at once; taken back, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_never.lua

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

local ns = mock.loadAddon("../AzerothCapital")
AzerothCapitalAppData = nil
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.basket = false -- the strip, without the list beside the window (test_basket.lua)
ns.SetLanguage("en")
local N, Q, A, H, T = ns.Never, ns.Queue, ns.NativeAuction, ns.Home, ns.Terminal
local db = AzerothCapitalDB
local guid = UnitGUID("player")
local PEACE, SILVER, EARTH, VIAL, MINOR, LION = 2447, 765, 2449, 3371, 118, 2454
for id, name in pairs({ [PEACE] = "Peacebloom", [SILVER] = "Silverleaf", [EARTH] = "Earthroot", [VIAL] = "Empty Vial", [MINOR] = "Minor Healing Potion", [LION] = "Elixir of Lion's Strength" }) do
	mock.itemInfo[id] = { name, 1, 5, 0, 20, 5, 7, 9, 0 }
	mock.cachedItems[id] = true
end
C_Item.GetItemNameByID = function(id) return mock.itemInfo[id] and mock.itemInfo[id][1] end

-- -------------------------------------------------- one list with the app
check(next(N.Items()) == nil and not N.Is(PEACE) and N.Without({ { i = PEACE } })[1].i == PEACE, "nothing left out at first")
local v = N.Stamp()
check(N.Set(PEACE, true) and N.Is(PEACE) and N.Is(tostring(PEACE)) and N.Stamp() > v, "chosen in game")
check(db.never[PEACE] == mock.now, "saved with its time, for the app to read: " .. tostring(db.never[PEACE]))
check(N.Set(PEACE, false) and not N.Is(PEACE) and db.never[PEACE] == -mock.now, "allowed again, saved too")
local function app(excluded, at) AzerothCapitalAppData = { generated = mock.now, market = ns.Scan.Market(), prices = {}, excluded = excluded, excludedAt = at, chars = {} } end
app({ [SILVER] = true })
check(N.Is(SILVER) and not N.Is(PEACE), "the app's list, from an app that sends no times")
N.Set(SILVER, false)
check(not N.Is(SILVER), "taken back in game: the latest choice holds")
app({ [SILVER] = true }, { [SILVER] = mock.now + 50 })
check(N.Is(SILVER), "left out in the app after that: the app's")
N.Set(SILVER, false)
check(not N.Is(SILVER) and db.never[SILVER] == -(mock.now + 51), "a choice made now is later than the app's, whatever its clock says")
N.Set(PEACE, true)
app(nil, { [PEACE] = mock.now + 5 })
check(not N.Is(PEACE), "allowed again in the app after it took the game's choice in")
app({ [PEACE] = true }, { [PEACE] = mock.now + 5 })
check(N.Is(PEACE), "taken in by the app: one list")
check(#N.List() == 1 and N.List()[1].name == "Peacebloom", "listed by name")
-- The list full: said, and what the player chose is never dropped.
do
	local function count() local n, on = 0, 0 for _, when in pairs(db.never) do n = n + 1 if when > 0 then on = on + 1 end end return n, on end
	db.never = {}
	for i = 1, 290 do db.never[100000 + i] = 1000 + i end
	for i = 1, 10 do db.never[200000 + i] = -(500 + i) end
	ns.Touch()
	check(N.Choose(PEACE, true) and select(1, count()) == 300 and select(2, count()) == 291 and db.never[200001] == nil and db.never[200002], "room is made by the oldest choice taken back: " .. count())
	for i = 291, 298 do N.Set(100000 + i, true) end
	mock.printed = {}
	check(N.Choose(EARTH, true) and select(2, count()) == 300 and db.never[100001] == 1001, "300 chosen, the first still there: " .. select(2, count()))
	check(#mock.printed == 2 and has(mock.printed[1], "“Earthroot”: never offered again") and has(mock.printed[2], "With this one the list is full: 300 items."), "the 300th says so: " .. tostring(mock.printed[#mock.printed]))
	mock.printed = {}
	check(N.Choose(VIAL, true) == false and not N.Is(VIAL) and db.never[VIAL] == nil and select(2, count()) == 300 and db.never[100001] == 1001, "one more is not taken, none is dropped for it")
	check(#mock.printed == 1 and has(mock.printed[1], "“Empty Vial”: not added. The list is full (300 items)") and has(mock.printed[1], "/ac never"), "and it says why, and what to do: " .. tostring(mock.printed[1]))
	check(N.Choose(EARTH, true) == true, "one of the 300 chosen again: nothing to refuse")
	check(N.Choose(PEACE, false) and not N.Is(PEACE) and db.never[PEACE] < 0, "one offered again")
	mock.printed = {}
	check(N.Choose(VIAL, true) and N.Is(VIAL) and select(2, count()) == 300, "makes room for another")
end
db.never = nil
AzerothCapitalAppData = nil

-- ---------------------------------------------- out of the app's lists
db.schematics[2330] = { name = "Minor Healing Potion", prof = "Alchemy", out = MINOR, min = 1, max = 1, r = { { PEACE, 1 }, { SILVER, 1 }, { VIAL, 1 } } }
db.schematics[3170] = { name = "Elixir of Lion's Strength", prof = "Alchemy", out = LION, min = 1, max = 1, r = { { EARTH, 2 }, { VIAL, 1 } } }
AzerothCapitalAppData = { generated = mock.now, market = ns.Scan.Market(), prices = { [PEACE] = { 100, 110, 50 }, [EARTH] = { 100, 110, 50 }, [MINOR] = { 500, 520, 50 }, [LION] = { 900, 950, 50 } }, deals = {}, chars = { [guid] = {
	plan = { gold = 100000 },
	shopping = { { i = PEACE, n = 5, max = 120, name = "Peacebloom", u = { { s = 2330, n = 1 } } }, { i = SILVER, n = 5, max = 120, name = "Silverleaf", u = { { s = 2330, n = 1 } } },
		{ i = EARTH, n = 10, max = 120, name = "Earthroot", u = { { s = 3170, n = 2 } } } },
	crafts = { { spell = 2330, n = 5, name = "Minor Healing Potion" }, { spell = 3170, n = 5, name = "Elixir of Lion's Strength" } },
	posts = { { i = LION, n = 3, min = 800, normal = 900, max = 1200, name = "Elixir of Lion's Strength" } },
	deals = { { i = SILVER, n = 5, max = 90, sell = 200, name = "Silverleaf" } }, leveling = {} } } }
local function crafts() local out = {} for _, k in ipairs(ns.Lists().crafts) do out[#out + 1] = k.spell end return table.concat(out, " ") end
local function ids(list) local out = {} for _, l in ipairs(list or {}) do out[#out + 1] = l.i end return table.concat(out, " ") end
check(ns.Lists() == AzerothCapitalAppData.chars[guid], "nothing left out: the app's own table")
check(crafts() == "2330 3170" and #Q.AppDeals() == 1, "both crafts, the bargain")
N.Set(PEACE, true)
check(crafts() == "3170", "a craft that asks for it goes: " .. crafts())
check(ids(ns.Lists().shopping) == "765 2449", "its line goes from the shopping: " .. ids(ns.Lists().shopping))
check(ns.Lists() == ns.Lists(), "worked out once")
local buys = Q.BuyList()
for _, e in ipairs(buys) do check(e.i ~= PEACE and not (e.i == SILVER and e.kind ~= "deal"), "nothing to buy for a craft left out: " .. tostring(e.i)) end
local verdict = ns.Verdict(PEACE)
check(verdict and verdict.kind == "never" and has(verdict.text, "Never this item"), "the tooltip says so, no advice")
N.Set(SILVER, true)
check(#Q.AppDeals() == 0, "a bargain on it goes")
N.Set(LION, true)
check(#ns.Lists().posts == 0 and crafts() == "" and A.Kept(LION), "never sold, never crafted")
N.Set(LION, false)
check(#ns.Lists().posts == 1 and crafts() == "3170" and not A.Kept(LION), "allowed again: back at once")
N.Set(PEACE, false)
N.Set(SILVER, false)
check(ns.Lists() == AzerothCapitalAppData.chars[guid], "all back")
AzerothCapitalAppData = nil

-- ------------------------------ every other list and step that offers
-- With the app: the plan's first step, the stock for the reset, the advice
-- on the stock, a raid's shopping. Each is there before, gone after.
do
	local S, R, W = ns.Session, ns.Raid, ns.World
	local d = { generated = mock.now, market = ns.Scan.Market(), prices = { [PEACE] = { 100, 110, 50 }, [LION] = { 900, 950, 50 } }, deals = {}, usual = { [LION] = 2000 },
		reset = { lines = { { i = MINOR, n = 5, post = 5, make = 5, spell = 2330, name = "Minor Healing Potion", normal = 500, min = 400 }, { i = LION, n = 3, post = 3, name = "Elixir of Lion's Strength", normal = 900, min = 800 } } },
		terminal = { stock = { { i = LION, n = 3, action = "sell", value = 2700, name = "Elixir of Lion's Strength", text = "Sell them." } } },
		chars = { [guid] = { shopping = {}, crafts = {}, posts = {}, leveling = {}, today = { p10 = 1, p50 = 2, p90 = 3, first = { k = "craft", s = 2330, i = MINOR, n = 5, g = 0, v = 900, t = "Craft 5 Minor Healing Potion" } } } } }
	AzerothCapitalAppData = d
	ns.Touch()
	local function flip(id, on) N.Set(id, on) mock.now = mock.now + 2 end
	check(S.PlanStep() and S.PlanStep().s == 2330, "the plan's step: a craft")
	flip(PEACE, true)
	check(S.PlanStep() == nil, "a material never offered: not that craft")
	check(not has(H.Hero().title, "Minor Healing Potion"), "nor in the one next step: " .. tostring(H.Hero().title))
	flip(PEACE, false)
	check(S.PlanStep() ~= nil, "allowed again: back")
	flip(MINOR, true)
	check(S.PlanStep() == nil, "what it makes never offered: not that craft")
	check(ids(N.ResetLines()) == tostring(LION), "nor for the reset: " .. ids(N.ResetLines()))
	flip(MINOR, false)
	check(#N.ResetLines() == 2, "both lots of the reset")
	flip(PEACE, true)
	check(ids(N.ResetLines()) == tostring(LION), "a lot whose recipe asks for it goes")
	flip(PEACE, false)
	check(#T.StockAdvice(5) == 1, "the advice on the stock")
	flip(LION, true)
	check(#T.StockAdvice(5) == 0, "gone")
	flip(LION, false)
	local raid = { { i = LION, name = "Elixir of Lion's Strength", at = "auction", buy = 900, n = 2, held = 0 } }
	local usual = ns.Usual
	ns.Usual = function(id) return id == LION and 2000 or nil end
	check(R.StockUp(raid) and R.StockUp(raid).i == LION, "a raid's elixir under its usual price: buy for more nights")
	flip(LION, true)
	check(R.StockUp(raid) == nil, "never that one")
	flip(LION, false)
	ns.Usual = usual
	AzerothCapitalAppData = nil
	-- What a merchant pays for the bags (the first scan's first step), what
	-- a kill is worth, the other house's bargains.
	local slot = C_Container.GetContainerItemInfo
	local slots = C_Container.GetContainerNumSlots
	C_Container.GetContainerNumSlots = function(bag) return bag == 0 and 1 or 0 end
	C_Container.GetContainerItemInfo = function(bag, i) if bag == 0 and i == 1 then return { itemID = EARTH, stackCount = 10, hyperlink = "|Hitem:2449::::::::|h[Earthroot]|h" } end end
	mock.itemInfo[EARTH][9] = 50
	local price = ns.Guard.VendorPrice
	ns.Guard.VendorPrice = function(id) if id == EARTH then return 50 end return price(id) end
	ns.Touch()
	local before = ns.Welcome.BagsWorth()
	flip(EARTH, true)
	check(before == 500 and ns.Welcome.BagsWorth() == 0, "what the bags fetch: " .. tostring(before) .. " " .. tostring(ns.Welcome.BagsWorth()))
	flip(EARTH, false)
	ns.Guard.VendorPrice = price
	C_Container.GetContainerItemInfo, C_Container.GetContainerNumSlots = slot, slots
	local carry = ns.History.Carry
	ns.History.Carry = function() return { { i = LION, n = 1, max = 100, sell = 200, p = 50, at = "neutral", to = "faction" } } end
	check(#(T.Carry()) == 1, "one to carry to the other house")
	flip(LION, true)
	check(#(T.Carry()) == 0, "never that one either")
	flip(LION, false)
	ns.History.Carry = carry
	db.scan = { at = mock.now - 60, market = ns.Scan.Market(), listings = 1, items = { [LION] = { 950, 500, 5, 950, { 950, 500 } } } }
	ns.Touch()
	local worth = W.LootValue({ [LION] = 4 }, 0)
	flip(LION, true)
	check(worth > 0 and W.LootValue({ [LION] = 4 }, 0) == 0, "loot of it counts nothing: " .. tostring(worth))
	flip(LION, false)
	db.never, db.scan = nil, nil
	ns.Touch()
end

-- ------------------------------------------------------ without the app
db.scan = { at = mock.now - 60, market = ns.Scan.Market(), listings = 10, items = {
	[PEACE] = { 40, 500, 5, 40, { 40, 500 } }, [SILVER] = { 30, 500, 5, 30, { 30, 500 } }, [EARTH] = { 60, 500, 5, 60, { 60, 500 } }, [VIAL] = { 20, 500, 5, 20, { 20, 500 } },
	[MINOR] = { 900, 5, 5, 900, { 900, 5 } }, [LION] = { 950, 5, 5, 950, { 950, 5 } },
} }
local c = ns.Char()
c.recipes = { [2330] = true, [3170] = true }
c.professions = { { name = "Alchemy", rank = 30, max = 75 } }
ns.Planner.Listed()
ns.Touch()
local function known() local out = {} for _, r in ipairs(ns.CraftQueue.Recipes()) do out[r.spell] = true end return out end
check(known()[2330] and known()[3170], "two recipes")
local path = ns.Leveling.Path("Alchemy")
local function uses(p, item) for _, s in ipairs(p.steps) do for _, m in ipairs(s.m or {}) do if m[1] == item then return true end end end return false end
check(uses(path, PEACE), "the path uses Peacebloom")
N.Set(PEACE, true)
check(not known()[2330] and known()[3170], "the recipe that asks for it is offered no more")
path = ns.Leveling.Path("Alchemy")
check(not uses(path, PEACE) and has(table.concat(path.notes, " "), "Recipes left out because they use an item you never want offered: 1."), "nor is it on the path to 300, which says so")
-- The app's path, worked out before the choice was made (or by an app that
-- does not leave such recipes out), gives way to the addon's own.
local kept, lists = AzerothCapitalAppData, ns.Lists
local appPath = { name = "Alchemy", from = 30, to = 60, target = 300, crafts = 30, cost = 3000, recipes = 0, back = 0, net = 3000, at = mock.now, stop = "", notes = {}, steps = {
	{ k = "c", id = 2330, n = "Minor Healing Potion", a = 30, b = 60, y = 55, g = 75, x = 30, c = 3000, r = 0, v = 0, l = "known", p = MINOR, made = 30, m = { { PEACE, 30, 0, 30, 0, 3000, "auction", 0, "Peacebloom" } }, t = {} } }, buy = {} }
ns.Lists = function() return { leveling = { alchemy = appPath } } end
path = ns.Leveling.Path("Alchemy")
check(path and path.own and not uses(path, PEACE), "the app's path that asks for it: the addon's own instead")
N.Set(PEACE, false)
path = ns.Leveling.Path("Alchemy")
check(path and not path.own and uses(path, PEACE), "offered again: the app's path is back")
N.Set(MINOR, true)
path = ns.Leveling.Path("Alchemy")
check(path and path.own, "nor the app's path that makes it")
N.Set(MINOR, false)
N.Set(PEACE, true)
AzerothCapitalAppData, ns.Lists = kept, lists
for _, o in ipairs(H.Opportunities(50)) do check(o.item ~= MINOR and o.item ~= PEACE, "nothing of it on Today: " .. tostring(o.key)) end
local flips = ns.Resale.List()
for _, o in ipairs(flips) do check(o.i ~= PEACE, "nor among what a merchant sells") end

-- ------------------------------------------------- the menu and the list
mock.printed = {}
check(N.Menu(SILVER).page:GetText() == "Its auction page", "at the auction house the menu opens the item's page")
N.CloseMenu()
AuctionHouseFrame:Hide()
local menu = N.Menu(SILVER)
check(menu and menu:IsShown() and menu.title:GetText() == "Silverleaf" and menu.page:GetText() == "Copy the name" and menu.never:GetText() == "Never this item", "the menu of a row")
menu.never:Click()
check(N.Is(SILVER) and not menu:IsShown() and has(mock.printed[#mock.printed], "“Silverleaf”: never offered again"), "a click: never the item, and how back: " .. tostring(mock.printed[#mock.printed]))
menu = N.Menu(SILVER)
check(menu.never:GetText() == "Offer it again", "the menu of an item left out offers it back")
menu.page:Click()
check(ns.Items.Box():IsShown() and AzerothCapitalCopyEdit:GetText() == "Silverleaf", "its name to copy, as before")
ns.Items.Box():Hide()
local f = N.ShowList()
check(f:IsShown() and f.rows[1].name:GetText() == "Peacebloom" and f.rows[2].name:GetText() == "Silverleaf" and not f.rows[3]:IsShown(), "the list, by name")
f.rows[1].back:Click()
check(not N.Is(PEACE) and f.rows[1].name:GetText() == "Silverleaf" and not f.rows[2]:IsShown(), "offered again from the list")
ns.Command("never silverleaf")
check(not N.Is(SILVER) and has(f.note:GetText(), "None. Right-click a row"), "/ac never with its name again: offered back")
ns.Command("never Silverleaf")
check(N.Is(SILVER), "/ac never <item>")
ns.Command("unkeep Silverleaf")
check(not N.Is(SILVER), "/ac unkeep allows it again too")
f:Hide()
ns.Command("never")
check(f:IsShown(), "/ac never alone: the list")
-- The options say how many, and open the list.
N.Set(SILVER, true)
f:Hide()
ns.Options.Open()
check(ns.Options.frame.never:GetText() == "Items never offered: 1", "the options count them: " .. tostring(ns.Options.frame.never:GetText()))
ns.Options.frame.never:Click()
check(f:IsShown(), "and open the list")

-- ------------------------------------------- a right click on the rows
T.Show()
T.Select("today")
local row = T.panes.today.opps.rows[1]
row.o = { item = PEACE, what = "x" }
local ran = 0
row.click = function() ran = ran + 1 end
row.OnClick(row, "RightButton")
check(menu:IsShown() and menu.item == PEACE and ran == 0, "a right click on a row of Today: the item's menu, not the row's action")
menu:Hide()
row.OnClick(row, "LeftButton")
check(ran == 1 and not menu:IsShown(), "a left click does what it did")
-- Its hover: five lines at most, the right click among them while there is
-- room.
do
	local was = GameTooltip
	local o = { item = PEACE, what = "x", where = "y", why = "z", gold = 10000, minutes = 10, rate = 27000, sale = 0.5, conf = 0.9 }
	row.o, row.tip = o, T.OpportunityTip(o)
	GameTooltip = mock.newTooltip()
	row.OnEnter(row)
	check(#GameTooltip.lines == 5 and has(GameTooltip.lines[2], "an hour of your time") and has(GameTooltip.lines[5], "Right-click: never this item"), "the figures first, the right click last: " .. table.concat(GameTooltip.lines, " / "))
	o.learnTie = "level with the one above"
	row.tip = T.OpportunityTip(o)
	GameTooltip = mock.newTooltip()
	row.OnEnter(row)
	check(#GameTooltip.lines == 6 and has(GameTooltip.lines[5], "Level with the one above.") and has(GameTooltip.lines[6], "Right-click: never this item"), "your results before it: " .. table.concat(GameTooltip.lines, " / "))
	row.o, row.tip = { item = PEACE, what = "x", where = "y", why = "z" }, T.OpportunityTip({ what = "x", where = "y", why = "z" })
	GameTooltip = mock.newTooltip()
	row.OnEnter(row)
	check(#GameTooltip.lines == 5, "a row with no figure yet: " .. table.concat(GameTooltip.lines, " / "))
	GameTooltip = was
end
row.o = { what = "x" }
row.OnClick(row, "RightButton")
check(ran == 1 and not menu:IsShown(), "a row of no item: nothing")
local line = T.panes.production.crafts.rows[1]
line.item, line.menu, line.click = EARTH, false, false
line.OnClick(line, "RightButton")
check(menu:IsShown() and menu.item == EARTH, "and on a row of the terminal's lists")
-- And on a chip of the strip over the game's search.
do
	menu:Hide()
	local was = AzerothCapitalAppData
	AzerothCapitalAppData = { version = 3, generated = mock.now, market = ns.Scan.Market(), prices = { [SILVER] = { 95, 110, 50 }, [EARTH] = { 95, 110, 50 } }, deals = {}, chars = { [guid] = {
		plan = { gold = 100000 }, shopping = {}, posts = {}, leveling = {}, crafts = {},
		deals = { { i = SILVER, n = 5, max = 90, sell = 200, name = "Silverleaf" }, { i = EARTH, n = 5, max = 90, sell = 200, name = "Earthroot" } } } } }
	local ah = mock.installBlizzardFrames()
	ah:Show()
	mock.fire("ADDON_LOADED", "Blizzard_AuctionHouseUI")
	mock.fire("AUCTION_HOUSE_SHOW")
	A.BuildStrip()
	N.Set(SILVER, false)
	ns.Touch()
	A.RefreshChips()
	local chip
	for _, b in ipairs(A.bar.chips) do if b.entry and b.entry.i == SILVER and b:IsShown() then chip = b end end
	check(chip ~= nil, "a chip of the list to buy")
	local searched, search = 0, A.Search
	A.Search = function() searched = searched + 1 end
	GameTooltip = mock.newTooltip()
	chip.OnEnter(chip)
	check(has(table.concat(GameTooltip.lines, " / "), "Right-click: its auction page, or never this item"), "its hover says so: " .. table.concat(GameTooltip.lines, " / "))
	GameTooltip = mock.widget()
	chip.OnClick(chip, "RightButton")
	check(menu:IsShown() and menu.item == SILVER and searched == 0, "a right click on a chip: the item's menu, no search")
	menu.never:Click()
	local left = false
	for _, b in ipairs(A.bar.chips) do if b.entry and b.entry.i == SILVER and b:IsShown() then left = true end end
	check(N.Is(SILVER) and not left, "never that item: its chip goes")
	for _, b in ipairs(A.bar.chips) do if b.entry and b:IsShown() then b.OnClick(b, "LeftButton") break end end
	check(searched == 1, "a left click searches, as before")
	A.Search = search
	ah:Hide()
	AzerothCapitalAppData = was
	ns.Touch()
end
-- The app's planned crafts too: the row is its product's.
do
	menu:Hide()
	local was, never = AzerothCapitalAppData, db.never
	db.never = nil
	AzerothCapitalAppData = { version = 3, generated = mock.now, market = ns.Scan.Market(), prices = {}, deals = {}, chars = { [guid] = {
		plan = { gold = 100000 }, shopping = {}, posts = {}, leveling = {}, crafts = { { spell = 2330, n = 5, profit = 300, name = "Minor Healing Potion" } } } } }
	ns.Touch()
	T.Select("production")
	line = T.panes.production.crafts.rows[1]
	check(line.left:GetText() == "5× Minor Healing Potion" and line.item == MINOR, "a planned craft's row has its product: " .. tostring(line.left:GetText()) .. " " .. tostring(line.item))
	line.OnClick(line, "RightButton")
	check(menu:IsShown() and menu.item == MINOR, "a right click on it: the item's menu")
	menu.never:Click()
	T.Refresh()
	check(N.Is(MINOR) and line.left:GetText() ~= "5× Minor Healing Potion", "never: out of the list to craft")
	AzerothCapitalAppData, db.never = was, never
	ns.Touch()
end

-- ------------------------------------------------ at the auction house
-- The strip over the search and the green corners in the bags let go of it
-- at once, not at the next change in the bags.
do
	db.never, c.professions, c.recipes = nil, {}, {}
	menu:Hide()
	T.frame:Hide()
	local ah = mock.installBlizzardFrames()
	mock.commodities[SILVER], mock.commodities[MINOR] = true, true
	mock.containers = { [0] = { { itemID = MINOR, stackCount = 5 }, { itemID = EARTH, stackCount = 5 } } }
	AzerothCapitalAppData = { version = 3, generated = mock.now, market = ns.Scan.Market(), prices = { [SILVER] = { 80, 110, 500 }, [MINOR] = { 900, 950, 50 } }, deals = {}, chars = { [guid] = {
		plan = { gold = 100000 }, shopping = {}, crafts = {}, leveling = {},
		posts = { { i = MINOR, n = 5, min = 800, normal = 900, max = 1200, name = "Minor Healing Potion" } },
		deals = { { i = SILVER, n = 5, max = 90, sell = 200, p = 500, name = "Silverleaf" } } } } }
	ns.Touch()
	ah:Show()
	mock.fire("ADDON_LOADED", "Blizzard_AuctionHouseUI")
	mock.fire("AUCTION_HOUSE_SHOW")
	local chip, slot = A.bar.chips[1], mock.bagFrames[1].buttons[1]
	A.PaintBags()
	local function marked() local k = A.Added(slot).corner return k ~= nil and k:IsShown() end
	check(chip and chip:IsShown() and chip.entry.i == SILVER and marked(), "the strip offers the bargain, a corner marks what to sell")
	N.Set(SILVER, true)
	check(not chip:IsShown() and not chip.entry, "never that one: off the strip at once")
	N.Set(MINOR, true)
	check(not marked(), "never this one: no corner any more")
	N.Set(SILVER, false)
	N.Set(MINOR, false)
	check(chip:IsShown() and marked(), "offered again: both back")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	AzerothCapitalAppData = nil
end

-- ------------------------------------- the game's auction house, open
-- Chosen with the house open: the strip over the search and the green
-- corners in the bags follow by themselves, without another event.
do
	db.never = nil
	mock.containers[0] = { { itemID = LION, stackCount = 3 } }
	mock.installBlizzardFrames():Show()
	AzerothCapitalAppData = { generated = mock.now, market = ns.Scan.Market(), prices = { [PEACE] = { 100, 110, 50 }, [EARTH] = { 100, 110, 50 }, [LION] = { 900, 950, 50 } }, deals = {}, chars = { [guid] = {
		plan = { gold = 100000 }, crafts = {}, deals = {}, leveling = {},
		shopping = { { i = PEACE, n = 5, max = 120, name = "Peacebloom" }, { i = EARTH, n = 10, max = 120, name = "Earthroot" } },
		posts = { { i = LION, n = 3, min = 800, normal = 900, max = 1200, name = "Elixir of Lion's Strength" } } } } }
	ns.Char().money = 100000
	ns.Touch()
	mock.fire("AUCTION_HOUSE_SHOW")
	local function strip()
		local out = {}
		for _, b in ipairs(A.bar.chips) do if b:IsShown() then out[#out + 1] = b.entry.i end end
		return table.concat(out, " ")
	end
	A.PaintBags()
	check(strip() == PEACE .. " " .. EARTH and A.marked == 1, "two materials on the strip, the elixir marked in the bags: " .. strip() .. " / " .. tostring(A.marked))
	N.Set(PEACE, true)
	check(strip() == tostring(EARTH), "never this item: off the strip at once: " .. strip())
	N.Set(LION, true)
	check(A.marked == 0, "and no green corner on it: " .. tostring(A.marked))
	N.Set(PEACE, false)
	N.Set(LION, false)
	check(strip() == PEACE .. " " .. EARTH and A.marked == 1, "allowed again: back at once: " .. strip() .. " / " .. tostring(A.marked))
	AzerothCapitalAppData = nil
end

io.write(string.format("never tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
