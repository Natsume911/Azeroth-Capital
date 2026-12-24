-- What the addon keeps against the same worked out again, through hours of
-- play drawn at random (rand.lua: the same on every run), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_kept.lua
--   INVARIANT_SEED=7 lua5.1 test_kept.lua   (other hours)
--
-- The player loots, sells, buys, crafts, learns, gains a point, travels to
-- the neutral house and back, searches, scans, gets the app's data anew,
-- sets a step aside, changes a setting, opens every page, fights, types a
-- command; the clock moves by a second or by hours. After each thing, all
-- that is drawn (the day, the card, the next step, the home page's rows,
-- the buy list, the recipes, the tooltip, the plan) must be what it would
-- be with nothing kept: read, then read again after ns.Touch, which drops
-- everything. And no error on the way.
-- (What only the clock changes, as a scan that turns two hours old, may be
-- ten seconds late: Crafting.lua KEEP. A seed that falls on that very
-- second shows a difference that is meant.)

package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")
local R = dofile("rand.lua")
local failures, passed = 0, 0
local MODE = arg[1]
if not MODE then
	-- Each way in a game of its own.
	local ok = true
	for _, mode in ipairs({ "app", "alone" }) do ok = os.execute("lua5.1 test_kept.lua " .. mode) == 0 and ok end
	os.exit(ok and 0 or 1)
end

local DAY = 86400
local market, neutral = "eu/normal/alliance", "eu/normal/neutral"
local r = R.new(R.seed(MODE == "app" and 411 or 412))

-- ------------------------------------------------------------- the world
local KINDS = { { 7, 9 }, { 7, 5 }, { 0, 1 }, { 2, 7 }, { 4, 1 }, { 7, 12 } }
local N = 240
local function item(n) return 2000 + ((n - 1) % N + 1) * 3 end
for i = 1, N do
	local id, k = item(i), KINDS[i % #KINDS + 1]
	mock.itemInfo[id] = { "Item " .. i, i % 3 + 1, i % 60, 0, 20, k[1], k[2], r:int(1, 400), (k[1] == 2 or k[1] == 4) and 5 or 0 }
	mock.cachedItems[id] = true
	mock.commodities[id] = k[1] ~= 2 and k[1] ~= 4 or nil
end
local schematics, recipes = {}, {}
for i = 1, 40 do
	local list = {}
	for k = 1, 2 + i % 3 do list[k] = { item(i * 7 + k * 31), k } end
	schematics[90000 + i] = { name = "Recipe " .. i, prof = i <= 25 and "Alchemy" or "Cooking", out = item(i * 11), min = 1, max = 1, r = list }
	recipes[90000 + i] = i % 5 ~= 0 or nil
end
local function price(i) return 100 + (i * 7919) % 20000 end
local function scanOf(at, where)
	local items, n = {}, 0
	for i = 1, N do
		if r:chance(0.9) then
			local p = math.max(1, math.floor(price(i) * r:range(0.4, 2.2)))
			n = n + 1
			items[item(i)] = { p, r:int(1, 300), r:int(1, 20), math.floor(p * r:range(1, 1.4)), { p, r:int(1, 10), p + r:int(1, 80), r:int(1, 30) } }
		end
	end
	return { at = at, market = where, listings = n * 8, items = items }
end
local function appData()
	local prices, usual, deals, posts, shopping, crafts = {}, {}, {}, {}, {}, {}
	for i = 1, N do
		local p = math.floor(price(i) * r:range(0.6, 1.7))
		prices[item(i)] = { p, p + r:int(0, 400), r:int(1, 2000) }
		usual[item(i)] = p + r:int(0, 300)
	end
	for i = 1, r:int(0, 12) do deals[i] = { i = item(r:int(1, N)), n = r:int(1, 20), max = r:int(1, 9000), sell = r:int(1, 20000), k = r:int(1, 80), de = r:chance(0.3) or nil } end
	for i = 1, r:int(0, 12) do posts[i] = { i = item(r:int(1, N)), n = r:int(1, 20), min = 100, normal = 200, max = 300, k = 40 } end
	for i = 1, r:int(0, 8) do crafts[i] = { spell = 90000 + r:int(1, 40), n = r:int(1, 8), profit = r:int(1, 5000), name = "Recipe" } end
	for i = 1, r:int(0, 10) do shopping[i] = { i = item(r:int(1, N)), n = r:int(1, 20), max = r:int(1, 9000), u = { { s = 90000 + r:int(1, 40), n = 5 } } } end
	return { version = 3, generated = mock.now - r:int(0, 7000), basis = mock.now - 7100, lang = "it", market = market, prices = prices, usual = usual,
		deals = deals, posts = posts, shopping = shopping, crafts = crafts, resales = {}, carry = {}, hours = { 20 } }
end

mock.containers = {}
for bag = 0, 4 do
	mock.containers[bag] = {}
	for slot = 1, 16 do
		if r:chance(0.7) then mock.containers[bag][slot] = { itemID = item(r:int(1, N)), stackCount = r:int(1, 20) } end
	end
end
local bank = {}
C_Item.GetItemCount = function(id, withBank)
	local n = withBank and bank[id] or 0
	for bag = 0, 4 do for _, s in pairs(mock.containers[bag]) do if s.itemID == id then n = n + s.stackCount end end end
	return n
end
mock.player.money = 90000
AzerothCapitalDB = { schema = 2, settings = { autoScan = false }, schematics = schematics,
	characters = { [mock.player.guid] = { guid = mock.player.guid, seen = {}, recipes = recipes,
		professions = { { name = "Alchemy", rank = 200, max = 225 }, { name = "Cooking", rank = 150, max = 225 } } } },
	scan = scanOf(mock.now - 1800, market) }

-- The frames, and the game's clock with them.
local timers, elapsed = {}, 0
C_Timer = {
	After = function(delay, f) timers[#timers + 1] = { at = elapsed + math.max(1 / 60, delay or 0), f = f } end,
	NewTicker = function() return { Cancel = function() end } end,
	NewTimer = function(delay, f) local t = { at = elapsed + math.max(1 / 60, delay or 0), f = f } timers[#timers + 1] = t return { Cancel = function() t.f = function() end end } end,
}
function GetTime() return 1000 + elapsed end
local broken
local start = mock.now
local function pass(seconds, step)
	local stop = elapsed + seconds
	repeat
		elapsed = math.min(stop, elapsed + (step or 1 / 20))
		mock.now = start + math.floor(elapsed)
		local due, wait = {}, {}
		for _, t in ipairs(timers) do if t.at <= elapsed + 1e-9 then due[#due + 1] = t else wait[#wait + 1] = t end end
		timers = wait
		for _, t in ipairs(due) do
			local ok, err = pcall(t.f)
			if not ok then broken = broken or "timer: " .. tostring(err) end
		end
	until elapsed >= stop
end

C_AddOns = C_AddOns or {}
C_AddOns.LoadAddOn = function(name)
	if name ~= "AzerothCapital_World" then return false, "MISSING" end
	dofile("world_fixture.lua")
	return true
end
AzerothCapitalDB.settings.stepBar = true
local ns = mock.loadAddon("../AzerothCapital")
-- (The harness's auction house has no search bar.)
mock.expectErrors("SearchBar")
AzerothCapitalAppData = MODE == "app" and appData() or nil
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
mock.fire("PLAYER_ENTERING_WORLD")
pass(20)

-- ------------------------------------------------------- what is compared
-- A value as text: tables field by field in an order that is always the
-- same, functions as such, what is met again by its place.
local function text(v, seen, depth)
	local t = type(v)
	if t == "function" or t == "userdata" or t == "thread" then return t end
	if t ~= "table" then return tostring(v) end
	if seen[v] then return "again" end
	if depth > 9 then return "deep" end
	seen[v] = true
	local out = {}
	for k, x in pairs(v) do out[#out + 1] = (type(k) == "table" and "table" or tostring(k)) .. "=" .. text(x, seen, depth + 1) end
	seen[v] = nil
	table.sort(out)
	return "{" .. table.concat(out, ",") .. "}"
end
local shown = item(11)
local READ = {
	{ "the day", function() return ns.Session.Today() end },
	{ "the card", function() return ns.Session.Card() end },
	{ "the next step", function() return ns.Session.Next() end },
	{ "the home page's rows", function() return ns.Home.Opportunities(30) end },
	{ "the home page's step", function() return ns.Home.Hero() end },
	{ "the buy list", function() return ns.Queue.KeptBuyList() end },
	{ "the recipes", function() return ns.CraftQueue.Recipes() end },
	{ "the plan", function() return ns.Sets.Current() end },
	{ "what to post", function() return ns.NativeAuction.Posts() end },
	{ "the goal's steps", function() return ns.Goal.Steps() or {} end },
	{ "a tooltip", function()
		local t
		for _, hook in ipairs(mock.tooltipHooks) do
			t = t or mock.newTooltip(mock.link(shown))
			hook(t, { id = shown, hyperlink = t.link })
		end
		return t and t.lines or {}
	end },
}
local function read()
	local out = {}
	for i, e in ipairs(READ) do
		local ok, v = pcall(e[2])
		out[i] = ok and text(v, {}, 0) or "error: " .. tostring(v)
	end
	return out
end

-- --------------------------------------------------------- what is played
local function anySlot()
	local bag = r:int(0, 4)
	return bag, r:int(1, 16)
end
local merchantOpen, auctionOpen = false, false
local PLAY = {
	{ 6, "loots", function()
		local bag, slot = anySlot()
		mock.containers[bag][slot] = { itemID = item(r:int(1, N)), stackCount = r:int(1, 20) }
		mock.fire("LOOT_CLOSED")
		mock.fire("BAG_UPDATE_DELAYED")
	end },
	{ 4, "uses something up", function()
		local bag, slot = anySlot()
		mock.containers[bag][slot] = nil
		mock.fire("BAG_UPDATE_DELAYED")
	end },
	{ 3, "gold moves", function()
		mock.player.money = math.max(0, mock.player.money + r:int(-60000, 80000))
		mock.fire("PLAYER_MONEY")
	end },
	{ 2, "puts in the bank", function()
		mock.fire("BANKFRAME_OPENED")
		local bag, slot = anySlot()
		local s = mock.containers[bag][slot]
		if s then bank[s.itemID] = (bank[s.itemID] or 0) + s.stackCount end
		mock.containers[bag][slot] = nil
		mock.fire("BAG_UPDATE_DELAYED")
		mock.fire("BANKFRAME_CLOSED")
	end },
	{ 3, "crafts", function()
		local s = schematics[90000 + r:int(1, 40)]
		local bag, slot = anySlot()
		mock.containers[bag][slot] = { itemID = s.out, stackCount = 1 }
		mock.fire("TRADE_SKILL_ITEM_CRAFTED_RESULT", { itemID = s.out, quantity = 1 })
		mock.fire("BAG_UPDATE_DELAYED")
	end },
	{ 1, "learns a recipe", function()
		local spell = 90000 + r:int(1, 8) * 5
		recipes[spell] = true
		mock.fire("NEW_RECIPE_LEARNED", spell)
	end },
	{ 2, "gains a point", function()
		local p = ns.db.characters[mock.player.guid].professions
		if p and p[1] then p[1].rank = math.min(p[1].max or 225, (p[1].rank or 0) + 1) end
		mock.fire("SKILL_LINES_CHANGED")
	end },
	{ 5, "searches", function()
		local id = r:chance(0.4) and shown or item(r:int(1, N))
		if not mock.commodities[id] then return end
		local rows, p = {}, r:int(1, 15000)
		for i = 1, r:int(0, 5) do
			rows[i] = { itemID = id, quantity = r:int(1, 40), unitPrice = p, owners = { "Someone" }, containsOwnerItem = false, numOwnerItems = 0 }
			p = p + r:int(0, 900)
		end
		mock.commodityResults[id] = rows
		mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", id)
	end },
	{ 3, "opens or leaves the auction house", function()
		auctionOpen = not auctionOpen
		mock.fire(auctionOpen and "AUCTION_HOUSE_SHOW" or "AUCTION_HOUSE_CLOSED")
	end },
	{ 2, "opens or leaves a merchant", function()
		merchantOpen = not merchantOpen
		mock.fire(merchantOpen and "MERCHANT_SHOW" or "MERCHANT_CLOSED")
	end },
	{ 2, "travels", function()
		mock.position = r:chance(0.5) and { map = 1446, x = 0.51, y = 0.27 } or { map = 1453, x = 0.6, y = 0.7 }
		mock.fire("ZONE_CHANGED_NEW_AREA")
	end },
	{ 2, "scans the house", function()
		local previous = ns.db.scan
		ns.db.scan = scanOf(mock.now, r:chance(0.2) and neutral or market)
		ns.Safe(ns.History.Record, ns.db.scan, previous)
	end },
	{ 3, "buys", function()
		local id = item(r:int(1, N))
		local bag, slot = anySlot()
		mock.containers[bag][slot] = { itemID = id, stackCount = 5 }
		mock.player.money = math.max(0, mock.player.money - 500)
		ns.Queue.Record(id, 5, 500, r:chance(0.3))
		mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
		mock.fire("BAG_UPDATE_DELAYED")
		mock.fire("PLAYER_MONEY")
	end },
	{ 1, "gets the app's data anew", function()
		if MODE == "app" then AzerothCapitalAppData = appData() end
	end },
	{ 1, "wants an item no more", function() ns.Never.Set(r:chance(0.3) and shown or item(r:int(1, N)), r:chance(0.6)) end },
	{ 1, "sets the step aside", function()
		local hero = ns.Home.Hero()
		if hero then ns.NotNow.Put(hero) end
	end },
	{ 4, "opens a page", function()
		local T = ns.Terminal
		if r:chance(0.2) and T.frame then T.frame:Hide() return end
		T.Show()
		local tab = r:pick(T.TABS)
		T.ShowTab(type(tab) == "table" and (tab.id or tab[1]) or tab)
	end },
	{ 2, "opens a profession", function() mock.fire("TRADE_SKILL_SHOW") mock.fire("TRADE_SKILL_LIST_UPDATE") end },
	{ 1, "presses the bar", function() ns.Hud.Press() end },
	{ 1, "fights", function()
		local locked = InCombatLockdown
		InCombatLockdown = function() return true end
		mock.fire("PLAYER_REGEN_DISABLED")
		pass(r:range(0.1, 3))
		InCombatLockdown = locked
		mock.fire("PLAYER_REGEN_ENABLED")
	end },
	{ 1, "goes through a door", function() mock.fire("PLAYER_LEAVING_WORLD") mock.fire("PLAYER_ENTERING_WORLD") end },
	{ 1, "types a command", function() ns.Command(r:pick({ "goal 100", "goal 50 7", "perf", "share", "windows", "note", "sell", "pack", "help", "test", "scan", "today", "never" })) end },
	{ 1, "sets a goal", function() ns.Goal.Set(r:pick({ 100000, 1000000, 5000000 }), r:pick(ns.Goal.DEADLINES), "usual") end },
	{ 1, "changes the language", function() ns.SetLanguage(r:pick({ "it", "en", "de" })) end },
	{ 1, "gains a level", function()
		mock.player.level = math.min(60, (mock.player.level or 20) + 1)
		mock.fire("PLAYER_LEVEL_UP", mock.player.level)
	end },
	{ 4, "waits a moment", function() pass(r:range(0.05, 3)) end },
	{ 1, "comes back later", function() pass(r:int(600, 20000), 600) end },
}
local total = 0
for _, p in ipairs(PLAY) do total = total + p[1] end
local function next_()
	local k = r:int(1, total)
	for _, p in ipairs(PLAY) do
		k = k - p[1]
		if k <= 0 then return p end
	end
end

local STEPS = tonumber(os.getenv("KEPT_STEPS")) or 120
local last, wrong = {}, {}
for n = 1, STEPS do
	local did = {}
	for _ = 1, r:int(1, 3) do
		local p = next_()
		did[#did + 1] = p[2]
		local ok, err = pcall(p[3])
		if not ok then broken = broken or p[2] .. ": " .. tostring(err) end
		-- (Some of what follows is read between two events, as the frames do.)
		if r:chance(0.3) then read() end
	end
	if r:chance(0.5) then pass(0.1) end
	local kept = read()
	ns.Touch()
	local fresh = read()
	for i, e in ipairs(READ) do
		if kept[i] ~= fresh[i] and not wrong[e[1]] then
			local a, b, at = kept[i], fresh[i], 1
			while a:sub(at, at) == b:sub(at, at) do at = at + 1 end
			wrong[e[1]] = string.format("step %d (%s): kept …%s… now …%s…", n, table.concat(did, ", "), a:sub(math.max(1, at - 90), at + 60), b:sub(math.max(1, at - 90), at + 60))
		end
		last[i] = (last[i] or 0) + #fresh[i]
	end
end
for i, e in ipairs(READ) do
	if wrong[e[1]] then
		failures = failures + 1
		io.stderr:write("FAIL: " .. MODE .. ", " .. e[1] .. ", " .. wrong[e[1]] .. "\n")
	else
		passed = passed + 1
	end
	if os.getenv("KEPT_SHOW") then io.write(string.format("  %-22s %d characters\n", e[1], last[i] / STEPS)) end
end
if broken then
	failures = failures + 1
	io.stderr:write("FAIL: " .. MODE .. ", an error: " .. broken .. "\n")
end
io.write(string.format("what is kept (%s): %d passed, %d failed\n", MODE, passed, failures))
os.exit(failures == 0 and 0 or 1)
