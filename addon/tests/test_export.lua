-- Tests of the character's sheet (Export.lua): /ac export shows one text to
-- copy with the professions, every recipe known and its figures, the
-- cooldowns, the auctions, the sales and the goods held; the figures are the
-- profession window's; nothing in it says who the player is. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_export.lua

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
local X, C = ns.Export, ns.CraftQueue
ns.Planner.For = function() return nil end
AzerothCapitalDB.settings.autoScan = false
AzerothCapitalAppData = nil

-- ------------------------------------------------------------ the money
for v, want in pairs({ [0] = "0c", [5] = "5c", [100] = "1s", [10000] = "1g", [123456] = "12g 34s 56c", [10005] = "1g 5c", [-250] = "-2s 50c" }) do
	check(X.Coins(v) == want, "coins of " .. v .. ": " .. X.Coins(v))
end
check(X.Coins(nil) == "?" and X.Coins(0 / 0) == "?" and X.Coins(1 / 0) == "?", "no figure: a question mark")

-- ------------------------------------------------- nothing read yet
local empty, first = X.Text()
check(has(empty, "--- PROFESSIONS ---\nAlchimia: 165/225"), "the professions with their skill: " .. empty)
check(has(empty, "recipes not read yet") and first.unread[1] == "Alchimia" and #first.unread == 1, "a profession never opened says so; a gathering one does not")
check(has(empty, "None read yet"), "no recipe: it says what to do")
check(has(empty, "--- AUCTIONS ---\nNot read yet") and has(empty, "None read from the mailbox."), "no auction, no sale read")
check(empty:sub(-#"--- END ---") == "--- END ---", "the last line says it is whole")

-- ------------------------------------------------------- a full record
local counts = {}
C_Item.GetItemCount = function(id) return counts[id] or 0 end
mock.npc = { guid = "Creature-0-1403-0-1-256389-0000ABCDEF", name = "Trade Supplier" }
mock.fire("MERCHANT_SHOW")
mock.fire("MERCHANT_CLOSED")
AzerothCapitalDB.scan = { at = mock.now - 300, market = ns.Scan.Market(), listings = 9, items = {
	[118] = { 300, 2000, 40, 310, { 300, 500, 305, 700, 310, 800 } },
	[2447] = { 95, 9000, 90, 100, { 95, 2000, 100, 3000, 101, 4000 } },
	[765] = { 58, 7000, 70, 60, { 58, 3000, 60, 2000, 61, 2000 } },
	[2454] = { 150, 500, 20, 160, { 150, 200, 160, 300 } },
} }
mock.fire("TRADE_SKILL_SHOW")
local c = ns.Char()
c.name, c.surname, c.realm = "Liraen", "Ashwood", "Demo Realm"
AzerothCapitalDB.effects = { [7418] = { name = "Enchant Bracer; |cffff0000Minor|r Health", prof = "Enchanting", r = { { 2447, 2 } } } }
c.recipes[7418], c.recipes[424242] = true, true
c.professions[#c.professions + 1] = { name = "Enchanting", rank = 300, max = 300 }
c.fees = { [7418] = 5000 }
c.cooldowns = { [3170] = mock.now + 3 * 3600 + 120 }
AzerothCapitalDB.cdlen = { [3170] = 72000 }
c.seen.auctions = mock.now - 600
c.auctions = {
	{ i = 118, n = 5, a = 11, p = 320, t = 7200 }, { i = 2447, n = 20, a = 12, p = 99, t = 300 },
	{ i = 765, n = 10, a = 13, p = 60, s = 1 }, { i = 118, n = 3, a = 14, p = 310, t = 9000, h = "neutral" },
}
c.ends = { "14:118:3:c:" .. (mock.now - 60) .. ":l", "0:118:2:e:" .. (mock.now - 86400) .. ":m" }
c.invoices = {
	{ kind = "sale", item = "Minor Healing Potion", itemId = 118, n = 5, amount = 1500, at = mock.now - 86400 },
	{ kind = "sale", item = "Minor Healing Potion", itemId = 118, n = 1, amount = 285, at = mock.now - 3600 },
	{ kind = "sale", item = "Old Thing", n = 1, amount = 99999, at = mock.now - 40 * 86400 },
	{ kind = "purchase", item = "Peacebloom", itemId = 2447, n = 20, amount = 2000, at = mock.now - 60 },
}
c.bags = { { i = 2447, n = 12 }, { i = 118, n = 2, b = true }, { i = 424243, n = 1 } }
c.bank = { { i = 2447, n = 8 } }
c.mail = { { i = 765, n = 3 } }

local text, info = X.Text()
local lines = {}
for l in (text .. "\n"):gmatch("([^\n]*)\n") do lines[#lines + 1] = l end
local function line(start)
	for _, l in ipairs(lines) do if l:sub(1, #start) == start then return l end end
	return ""
end
local function fields(l)
	local out = {}
	for f in (l .. "; "):gmatch("(.-); ") do out[#out + 1] = f end
	return out
end

check(info.recipes == 5, "every recipe known counted: " .. info.recipes)
check(has(text, "Enchanting: 300/300") and has(text, "--- KNOWN RECIPES: ALCHIMIA (3) ---") and has(text, "--- KNOWN RECIPES: ENCHANTING (1) ---"), "a list for each profession: " .. text)
check(has(text, "--- KNOWN RECIPES: OTHER (1) ---") and has(text, "materials not read"), "a recipe nothing is known of is still there")

-- The potion's line, against the profession window's own figures.
local head, potion = fields(line("Recipe;")), fields(line("Minor Healing Potion; 1 "))
check(#head == 12 and #potion == 12, "a field for each heading: " .. #head .. ", " .. #potion)
local v = C.Value(2330)
check(potion[3] == X.Coins(v.cost) and potion[4] == X.Coins(v.ask) and potion[5] == X.Coins(v.revenue) and potion[6] == "+" .. X.Coins(v.profit), "cost, price, net and profit are the profession window's: " .. table.concat(potion, "|"))
check(potion[7] == string.format("%+d%%", math.floor(v.profit / v.cost * 100 + 0.5)), "the return: " .. potion[7])
check(potion[8] == tostring(math.floor(v.sold + 0.5)), "the sales a day: " .. potion[8])
check(potion[9] == "10", "what the market takes today, half of what sells: " .. potion[9])
check(has(potion[12], "Peacebloom") and has(potion[12], "at a merchant"), "its materials, each with its price and where: " .. potion[12])
-- One with no price for a reagent: said, never a figure made up.
local elixir = fields(line("Elixir of Lion's Strength;"))
check(elixir[3] == "?" and elixir[6] == "?" and elixir[9] == "?" and has(elixir[11], "no price for"), "a missing price is said: " .. table.concat(elixir, "|"))
check(has(elixir[11], "on cooldown"), "and its cooldown")

-- The enchant: its materials, the player's fee; a name cannot break a line.
local ench = fields(line("Enchant Bracer"))
check(#ench == 6 and ench[1] == "Enchant Bracer, Minor Health", "a separator or a colour in a name breaks nothing: " .. table.concat(ench, "|"))
check(ench[2] == "2s" and ench[3] == "50s", "its materials and the fee: " .. table.concat(ench, "|"))

check(has(text, "Elixir of Lion's Strength: ready in 3h 2m (every 20h)"), "a cooldown running, and its length")
c.cooldowns[3170] = mock.now - 5
check(has((X.Text()), "Elixir of Lion's Strength: Ready (every 20h)"), "and once over")

-- The auctions: what the list said, moved on by what is known since.
local from = text:find("--- AUCTIONS ---", 1, true)
local part = text:sub(from, text:find("--- SALES", 1, true) - 1)
check(has(part, "Read 10m ago."), "when the list was read")
check(has(part, "; 5; 3s 20c; 3s; on sale; 1h 50m; faction"), "one on sale: its price, the lowest now, the time left since: " .. part)
check(has(part, "; 20; 99c; 95c; ended; -; faction") and has(part, "; 10; 60c; 58c; sold; -; faction"), "one whose time ran out, one sold")
check(has(part, "; 3; 3s 10c; 3s; cancelled; -; Blackwater"), "one cancelled since, at Blackwater")

check(has(text, "2 sales, 17s 85c after the auction house's cut."), "a month of sales, the older ones out")
-- What each unit cost: here what its materials cost today (nothing says
-- what was paid for them).
local each = v.cost / v.yield
local profit = 1785 - each * 6
check(has(text, "; 6; 2; 17s 85c; 2s 98c; " .. X.Coins(each) .. "; today; " .. (profit > 0 and "+" or "") .. X.Coins(profit) .. "; 1; 2; 1h ago"),
	"an item's sales: units, times, gold, each, cost and where from, profit, auctions expired and their units, the last: " .. line("Minor Healing Potion; 6"))
check(has(text, "Goods counted at what their materials cost today: 17s 85c (100%), cost about " .. X.Coins(each * 6)) and not has(text, "Goods whose cost is"), "and the sum says it is an estimate")
check(not has(text, "Old Thing"), "nothing older than a month")

-- Gold and goods: four parts, after the cut, that do not overlap.
local w = X.Wealth(c, X.Auctions(c), X.Stock(c))
check(w.gold == GetMoney() and w.auctions == 1 and math.abs(w.sale - 5 * 320 * 0.95) < 0.01 and math.abs(w.held - (1900 + 174) * 0.95) < 0.01 and math.abs(w.all - (w.gold + w.sale + w.mail + w.held)) < 0.01,
	"the gold, what is on sale, what the mailbox holds, the goods held: " .. w.auctions .. " " .. w.sale .. " " .. w.held)
check(has(text, "--- GOLD AND GOODS ---\nGold: " .. X.Coins(GetMoney()) .. "\nOn sale: " .. X.Coins(w.sale) .. " if all of it sells (1 auctions)") and has(text, "In all: " .. X.Coins(w.all) .. "."), "and the sheet says so")

local held = text:sub((text:find("--- GOODS HELD ---", 1, true)))
check(has(held, "; 12; 8; 0; 95c; 19s\n") and has(held, "; 0; 0; 3; 58c; 1s 74c\n"), "the goods held, where and what they are worth: " .. held)
check(not has(held, "424243") and select(2, held:gsub("\n", "\n")) == 5, "not what has no price, nor what is bound")

-- ----------------------------------------- what the goods sold cost
do
	local log, produced, invoices, ends, posts = AzerothCapitalDB.purchases, AzerothCapitalDB.produced, c.invoices, c.ends, c.posts
	local function sales()
		ns.HeldMoved()
		ns.Touch()
		local out, _, gold, sums = X.Sales(c)
		local by = {}
		for _, r in ipairs(out) do by[r.id or r.name] = r end
		return by, gold, sums, #out
	end
	c.invoices = {
		{ kind = "sale", item = "Minor Healing Potion", itemId = 118, n = 10, amount = 3000, at = mock.now - 86400 },
		-- (Kept without its number: the same item.)
		{ kind = "sale", item = "Minor Healing Potion", n = 5, amount = 1500, at = mock.now - 7200 },
		{ kind = "sale", item = "Peacebloom", itemId = 2447, n = 20, amount = 1900, at = mock.now - 7200 },
		{ kind = "sale", item = "Silverleaf", itemId = 765, n = 10, amount = 500, at = mock.now - 7200 },
		{ kind = "purchase", item = "Peacebloom", itemId = 2447, n = 20, amount = 1000, at = mock.now - 9000 },
	}
	c.ends = {}
	AzerothCapitalDB.purchases = { log = {} }
	-- Two batches with every material's price: 12c a potion. One that lacks
	-- a price is not believed: it would make the potion look almost free.
	AzerothCapitalDB.produced = {
		{ t = mock.now - 90000, at = mock.now - 90000, c = UnitGUID("player"), s = 2330, n = 10, x = 1000, f = 10 },
		{ t = mock.now - 80000, at = mock.now - 80000, c = UnitGUID("player"), s = 2330, n = 10, x = 1400, f = 10 },
		{ t = mock.now - 70000, at = mock.now - 70000, c = UnitGUID("player"), s = 2330, n = 50, x = 50 },
	}
	local by, gold, sums, n = sales()
	local potion = by[118]
	check(n == 3 and potion.n == 15 and potion.times == 2 and potion.gold == 4500, "one row an item, its letters without a number with the others: " .. n)
	check(potion.how == "made" and potion.each == 120 and potion.profit == 4500 - 15 * 120, "made: what the materials cost on average: " .. tostring(potion.how) .. " " .. tostring(potion.each))
	check(by[2447].how == "bought" and by[2447].each == 50 and by[2447].profit == 900, "bought: what was paid, from the letters when the record has none")
	check(by[765].each == nil and by[765].profit == nil and sums.none == 500, "gathered: no cost is made up")
	check(gold == 6900 and sums.known.gold == 6400 and sums.known.cost == 2800 and sums.today.gold == 0, "the sums")
	local sheet = X.Text()
	check(has(sheet, "Goods whose cost is known: 64s of it (93%), cost 28s, profit +36s.") and has(sheet, "Goods whose cost is not known: 5s (7%)."), "said in the sheet, with their share of the sales")
	-- What the addon saw bought counts before the letters.
	AzerothCapitalDB.purchases = { log = { { at = mock.now - 9000, c = UnitGUID("player"), i = 2447, n = 20, s = 1200, h = "f" } } }
	by = sales()
	check(by[2447].each == 60 and by[2447].how == "bought", "the purchases seen, once")
	-- A lot sold in part: still on sale, for the units left.
	c.posts = { "11:118:5:320:" .. (mock.now - 3600) .. ":12:0" }
	c.ends = { "11:118:2:s:" .. (mock.now - 60) .. ":m" }
	local a
	for _, x in ipairs(X.Auctions(c)) do if x.item == 118 and x.price == 320 then a = x end end
	check(a and a.status == "on sale" and a.n == 3, "a lot sold in part is still on sale, for the rest: " .. tostring(a and a.status) .. " " .. tostring(a and a.n))
	AzerothCapitalDB.purchases, AzerothCapitalDB.produced, c.invoices, c.ends, c.posts = log, produced, invoices, ends, posts
	ns.HeldMoved()
	ns.Touch()
end

-- Transmutes that share one cooldown: one line, one craft.
do
	local cooldowns, recipes = c.cooldowns, {}
	for k, v2 in pairs(c.recipes) do recipes[k] = v2 end
	c.recipes[17187], c.recipes[17561], c.recipes[11479] = true, true, true
	local made = AzerothCapitalDB.schematics
	made[17187], made[17561], made[11479] = { name = "Transmute: Arcanite", out = 12360, r = {} }, { name = "Transmute: Earth to Water", out = 7080, r = {} }, { name = "Transmute: Iron to Gold", out = 3577, r = {} }
	c.cooldowns = { [17187] = mock.now + 7200, [17561] = mock.now + 7200, [11479] = mock.now - 5 }
	local sheet = X.Text()
	check(has(sheet, "\nTransmute: Arcanite / Transmute: Earth to Water: ready in 2h - one cooldown for all of these, one craft each time\n"), "the transmutes of one cooldown in one line")
	check(has(sheet, "\nTransmute: Iron to Gold: Ready\n"), "one apart keeps its own")
	made[17187], made[17561], made[11479] = nil, nil, nil
	c.cooldowns, c.recipes = cooldowns, recipes
	ns.Touch()
end

-- Nobody in it.
for _, who in ipairs({ "Liraen", "Ashwood", "Demo Realm", tostring(UnitGUID("player")) }) do
	check(not has(text, who), "no name in the sheet: " .. who)
end
check(not has(text, "|"), "no colour code nor bar")

-- The same layout in every language.
local it = X.Text()
ns.SetLanguage(ns.Language() == "it" and "en" or "it")
check(X.Text() == it, "the text does not change with the addon's language")
ns.SetLanguage("it")

-- ------------------------------------------------------------ the command
for _, cmd in ipairs({ "export", "esporta", "dump" }) do
	local box = ns.Items.Box()
	if box then box:Hide() end
	mock.printed = {}
	ns.Command(cmd)
	box = ns.Items.Box()
	check(box and box:IsShown() and has(box.text, "--- END ---") and has(box.title:GetText(), "5"), "/ac " .. cmd .. " shows the sheet to copy")
	check(#mock.printed == 0, "and says nothing in the chat")
end
ns.Items.Box():Hide()
-- The button under the professions.
ns.Terminal.ShowTab("professions")
local sheet = ns.Terminal.panes.professions.sheet
check(sheet:IsShown(), "a button under the professions")
sheet.OnClick(sheet)
check(ns.Items.Box():IsShown() and has(ns.Items.Box().text, "--- END ---"), "and it shows the same sheet")
ns.Items.Box():Hide()

-- ---------------------------------------- names the client has not loaded
do
	local after, name, waiting = C_Timer.After, ns.Items.Name, true
	local later
	C_Timer.After = function(_, fn) later = fn end
	ns.Items.Name = function(id, other) if waiting and id == 2447 then return nil end return name(id, other) or "Name " .. id end
	ns.Command("export")
	local box = ns.Items.Box()
	check(has(box.text, "#2447") and has(box.hint:GetText(), "aspetta un momento prima di copiare") and later, "names still loading: the box says to wait: " .. tostring(box.hint:GetText()))
	waiting = false
	later()
	check(not has(box.text, "#2447") and has(box.text, "Peacebloom") and has(box.hint:GetText(), "Ctrl+C"), "then the sheet with its names, ready to copy: " .. tostring(box.hint:GetText()))
	-- One that never comes: no longer waited for after the last try.
	waiting = true
	ns.Command("export")
	for _ = 1, X.AGAIN do later() end
	check(has(box.text, "#2447") and has(box.hint:GetText(), "Ctrl+C"), "a name that never comes is not waited for without an end: " .. tostring(box.hint:GetText()))
	-- A box closed meanwhile stays closed.
	waiting, later = true, nil
	ns.Command("export")
	box:Hide()
	waiting = false
	later()
	check(not box:IsShown(), "closed meanwhile, it does not come back")
	C_Timer.After, ns.Items.Name = after, name
end

-- --------------------------- worth more to a merchant, and on a cooldown
do
	local valued, cooldown = C.Valued, ns.Home.Cooldown
	C.Valued = function(list)
		local out = valued(list)
		local v = out[2330]
		if v then
			local w = {}
			for k, x in pairs(v) do w[k] = x end
			w.outlet = "merchant"
			out = { [2330] = w }
		end
		return out
	end
	local function make(slow, running)
		ns.Home.Cooldown = function(spell) if spell == 2330 then return slow, running end return cooldown(spell) end
		for l in X.Text():gmatch("[^\n]+") do if l:sub(1, 24) == "Minor Healing Potion; 1 " then return fields(l)[9] end end
	end
	check(make(false, false) == "any" and make(true, false) == "1" and make(true, true) == "0", "a merchant buys them all, a cooldown makes one, none while it runs")
	C.Valued, ns.Home.Cooldown = valued, cooldown
end

-- ------------------------------------------- five hundred recipes, quickly
for id = 600000, 600499 do
	AzerothCapitalDB.schematics[id] = { name = "Recipe " .. id, prof = "Alchemy", out = 118, min = 1, max = 1, r = { { 2447, 1 }, { 765, 2 } } }
	c.recipes[id] = true
end
local began = os.clock()
local long, many = X.Text()
local took = os.clock() - began
check(many.recipes == 505 and select(2, long:gsub("Recipe 600", "")) == 500, "five hundred recipes are all there")
check(took < 0.5, string.format("and quickly: %.3f s", took))

check(#mock.recorded == 0, "no error recorded: " .. tostring(mock.recorded[1]))
io.write(string.format("export tests: %d passed, %d failed (%.0f ms for 505 recipes)\n", passed, failures, took * 1000))
os.exit(failures == 0 and 0 or 1)
