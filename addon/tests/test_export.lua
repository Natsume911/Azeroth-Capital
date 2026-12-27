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
check(X.Most({ sold = 19, yield = 1 }) == 10 and X.Most({ sold = 400, yield = 1 }) == 100 and X.Most({ sold = 400, yield = 5 }) == 20 and X.Most({ sold = 90000, yield = 1 }) == 200 and X.Most({}) == 10,
	"a big market takes more than a batch, never without an end")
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
check(has(text, "; 6; 2; 17s 85c; 2s 98c; 1; 1h ago"), "an item's sales: units, times, gold, each, those expired, the last")
check(not has(text, "Old Thing"), "nothing older than a month")

local held = text:sub((text:find("--- GOODS HELD ---", 1, true)))
check(has(held, "; 12; 8; 0; 95c; 19s\n") and has(held, "; 0; 0; 3; 58c; 1s 74c\n"), "the goods held, where and what they are worth: " .. held)
check(not has(held, "424243") and select(2, held:gsub("\n", "\n")) == 5, "not what has no price, nor what is bound")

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
