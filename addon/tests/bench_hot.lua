-- What each thing the player does costs, on the test harness: a tooltip
-- (the first on an item, drawn again with nothing moved, and after the
-- bags moved), the HUD, the day's list, every tab of the terminal, a
-- change of the bags, a busy chat, the profession's recipes. With a full
-- set of bags, 500 recipes known, 15 000 prices and a week of record,
-- with the app's data and without. Not a test: a measure, printed
-- (docs/PERFORMANCE.md). Lua 5.1, from addon/tests:
--
--   lua5.1 bench_hot.lua [app|alone] [addon folder] [only this gesture]
--
-- Each line: the median and the worst time, the garbage made, the steps.
-- The game's own functions are the harness's: the figures compare two
-- versions of the addon's Lua, they are not a player's milliseconds. With
-- PROF=<profiler file> and a gesture's name, that gesture is profiled.

package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")
function debugprofilestop() return os.clock() * 1000 end
local MODE, DIR, ONLY = arg[1] or "app", arg[2] or "../AzerothCapital", arg[3]
local DAY = 86400
local now = mock.now
local market = "eu/normal/alliance"
local seed = 7
local function rand(n)
	seed = (seed * 1103515245 + 12345) % 2147483648
	return seed % n + 1
end

-- The items: trade goods, recipes' products and gear, all known.
local KINDS = { { 7, 9 }, { 7, 5 }, { 0, 1 }, { 2, 7 }, { 4, 1 }, { 7, 12 } }
for i = 1, 6000 do
	local id, k = 2000 + i * 3, KINDS[i % #KINDS + 1]
	mock.itemInfo[id] = { "Item " .. i, i % 3 + 1, i % 60, 0, 20, k[1], k[2], rand(400), (k[1] == 2 or k[1] == 4) and 5 or 0 }
	mock.cachedItems[id] = true
	mock.commodities[id] = k[1] ~= 2 and k[1] ~= 4 or nil
end
local function item(n) return 2000 + ((n - 1) % 6000 + 1) * 3 end

local prices, usual, deals, posts, shopping, crafts = {}, {}, {}, {}, {}, {}
for i = 1, 15000 do
	local id, p = 2000 + i * 3, 100 + rand(100000)
	prices[id] = { p, p + rand(500), rand(2000) }
	usual[id] = p + rand(300)
end
local schematics, recipes = {}, {}
for i = 1, 500 do
	local r = {}
	for k = 1, 3 + i % 3 do r[k] = { item(i * 7 + k * 131), k } end
	schematics[90000 + i] = { name = "Recipe " .. i, prof = i <= 300 and "Alchemy" or "Cooking", out = item(i * 11), min = 1, max = 1, r = r }
	recipes[90000 + i] = true
end
for i = 1, 60 do deals[i] = { i = item(i * 7), n = rand(20), max = rand(10000), sell = rand(20000), k = rand(80), name = "Item " .. i * 7, de = (i % 3 == 0) or nil } end
for i = 1, 60 do posts[i] = { i = item(i * 11), n = rand(20), min = 100, normal = 200, max = 300, k = 40, name = "Item " .. i * 11 } end
for i = 1, 25 do crafts[i] = { spell = 90000 + i, n = 5 + i % 5, profit = rand(5000), name = "Recipe " .. i } end
for i = 1, 40 do shopping[i] = { i = item(i * 13), n = rand(20), max = rand(10000), name = "Item " .. i * 13, u = { { s = 90000 + i % 25 + 1, n = 5 } } } end

local items, scanItems = {}, {}
local today = math.floor(now / DAY)
for i = 1, 6000 do
	local id, parts = 2000 + i * 3, {}
	for d = today - 6, today do parts[#parts + 1] = string.format("%d:%d:%d:%d:%d", d, 1000 + i, 900 + i, rand(300), rand(20)) end
	items[id] = table.concat(parts, ";")
	scanItems[id] = { 900 + i, rand(300), rand(20), 1000 + i, { 900 + i, 5, 950 + i, 10 } }
end
-- Five bags of sixteen, full.
mock.containers = {}
for bag = 0, 4 do
	mock.containers[bag] = {}
	for slot = 1, 16 do mock.containers[bag][slot] = { itemID = item((bag * 16 + slot) * 11), stackCount = rand(20) } end
end
mock.player.money = 500000
AzerothCapitalDB = { schema = 2, settings = { autoScan = false, stepBar = true }, schematics = schematics,
	characters = { [mock.player.guid] = { guid = mock.player.guid, seen = {}, recipes = recipes,
		professions = { { name = "Alchemy", rank = 200, max = 225 }, { name = "Cooking", rank = 150, max = 225 } } } },
	history = { [market] = { day = today, hours = {}, items = items } },
	scan = { at = now - 1800, market = market, listings = 50000, items = scanItems } }

-- Frames of 1/60 s, and the game's clock with them.
local timers, frameTime = {}, 0
C_Timer = {
	After = function(delay, f) timers[#timers + 1] = { at = frameTime + math.max(1 / 60, delay or 0), f = f } end,
	NewTicker = function() return { Cancel = function() end } end,
	NewTimer = function(delay, f) local t = { at = frameTime + math.max(1 / 60, delay or 0), f = f } timers[#timers + 1] = t return { Cancel = function() t.f = function() end end } end,
}
local base = GetTime and GetTime() or 1000
function GetTime() return base + frameTime end
local function frame()
	frameTime = frameTime + 1 / 60
	local due, keep = {}, {}
	for _, t in ipairs(timers) do
		if t.at <= frameTime + 1e-9 then due[#due + 1] = t else keep[#keep + 1] = t end
	end
	timers = keep
	local t0 = os.clock()
	for _, t in ipairs(due) do
		local ok, err = pcall(t.f)
		if not ok then io.stderr:write("timer: " .. tostring(err) .. "\n") end
	end
	return (os.clock() - t0) * 1000
end
local function settle(seconds) local worst = 0 for _ = 1, math.floor(seconds * 60) do worst = math.max(worst, frame()) end return worst end

local ns = mock.loadAddon(DIR)
if MODE == "app" then
	AzerothCapitalAppData = { version = 3, generated = now - 3600, basis = now - 3600, lang = "it", market = market, prices = prices, usual = usual,
		deals = deals, posts = posts, shopping = shopping, crafts = crafts, resales = {}, carry = {}, hours = { 20 } }
end
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
mock.fire("PLAYER_ENTERING_WORLD")
settle(40)

local prof = os.getenv("PROF") and dofile(os.getenv("PROF"))
-- `prepare` (not timed) then `run` (timed), `n` times: the median, the worst
-- and the garbage made (KB a run).
local function measure(name, n, prepare, run)
	if ONLY and ONLY ~= name then return end
	local ms, kb, heaviest = {}, 0, {}
	if prof then prof.start(1000) end
	for k = 1, n do
		if prepare then prepare(k) end
		collectgarbage() collectgarbage("stop")
		local m0, t0 = collectgarbage("count"), os.clock()
		local w = run(k)
		heaviest[k] = tonumber(w)
		ms[k] = (os.clock() - t0) * 1000
		kb = kb + collectgarbage("count") - m0
		collectgarbage("restart")
	end
	if prof then prof.stop(name, 30) end
	table.sort(ms)
	table.sort(heaviest)
	-- (And its work in thousands of Lua steps, once more: the same on a
	-- busy computer as on an idle one.)
	local steps, create = 0, coroutine.create
	local function hook() steps = steps + 1 end
	if prepare then prepare(1) end
	coroutine.create = function(f) local c = create(f) debug.sethook(c, hook, "", 100) return c end
	debug.sethook(hook, "", 100)
	run(1)
	debug.sethook()
	coroutine.create = create
	io.write(string.format("  %-34s %9.3f ms  worst %9.3f  %8.1f KB  %9.1f k steps%s\n", name, ms[math.ceil(n / 2)], ms[n], kb / n, steps / 10,
		#heaviest == n and string.format("  heaviest frame %.1f ms", heaviest[math.ceil(n / 2)]) or ""))
end
local tips = {}
local function tip(id)
	for _, hook in ipairs(mock.tooltipHooks) do
		local t = mock.newTooltip(mock.link(id))
		tips[1] = t
		hook(t, { id = id, hyperlink = t.link })
	end
end
-- (First what the gesture before put off is done: half done, it would count
-- for this one or not by chance.)
local function moved() settle(2) mock.fire("BAG_UPDATE_DELAYED") settle(0.05) end

io.write(string.format("%s, %s\n", DIR, MODE == "app" and "with the app's data" or "without the app"))
measure("tooltip, first on an item", 40, function() settle(0.05) end, function(k) tip(item(k * 17)) end)
measure("tooltip, nothing moved", 40, function() if tips[1] == nil then tip(item(11)) end end, function() tip(item(11)) end)
measure("tooltip, after the bags moved", 20, moved, function() tip(item(11)) end)
-- The mouse over one item after another, a few seconds apart: what most of a
-- player's tooltips are.
measure("tooltip, another item 3 s later", 40, function() settle(3) end, function(k) tip(item(k * 23)) end)
measure("tooltip, recipe's material", 20, moved, function(k) tip(schematics[90000 + k].r[1][1]) end)
measure("the bags moved: the event", 20, function() settle(2) end, function() mock.fire("BAG_UPDATE_DELAYED") end)
measure("the bags moved: its frames", 10, function() settle(2) end, function() mock.fire("BAG_UPDATE_DELAYED") return settle(1) end)
measure("the gold moved: its frames", 10, function() settle(2) end, function(k) mock.player.money = 500000 + k mock.fire("PLAYER_MONEY") return settle(1) end)
measure("the day's list", 10, moved, function() ns.Session.Today() end)
measure("the HUD drawn", 10, moved, function() ns.Hud.Refresh() end)
-- Farming, the bags almost full, in a fight: all the meter does there.
do
	local F, M, calm = ns.Farming, ns.Meter, InCombatLockdown
	local src = {}
	for k = 1, 20 do src["c" .. (900 + k)] = { n = 10, c = 500, i = { [item(k)] = 5, [item(k + 30)] = 3, [item(k + 60)] = 1 } } end
	F.cur = { m = 1429, at = now - 1800, e = mock.now, s = 1800, n = 200, c = 10000, x = 0, r = 0, src = src }
	local room = F.Room
	F.Room = function() return 2 end
	M.Start({ map = 1429, x = 41, y = 66, n = "Demo", z = "Elwynn Forest" }, "Demo", "c901")
	settle(1)
	InCombatLockdown = function() return true end
	measure("the farming's meter, in a fight", 20, function() F.cur.e = mock.now moved() end, function() M.Update() end)
	InCombatLockdown = calm
	F.Room, F.cur = room, nil
	M.Stop()
	settle(1)
end
measure("recipes that pay", 5, moved, function() ns.CraftQueue.Recipes("Alchemy") end)
local T = ns.Terminal
measure("terminal opened", 5, function() if T.frame then T.frame:Hide() end moved() end, function() T.Show() end)
for _, tab in ipairs(T.TABS or {}) do
	local id = type(tab) == "table" and (tab.id or tab[1]) or tab
	-- (Each from the same page: what the one before it had worked out must
	-- not count for it.)
	measure("terminal: " .. tostring(id), 5, function() T.ShowTab(id == "commands" and "market" or "commands") moved() end, function() T.ShowTab(id) end)
end
-- (Today is drawn in the frames after the click: all it costs, and its
-- heaviest frame.)
measure("terminal: today, its frames", 5, function() T.ShowTab("commands") moved() end, function() T.ShowTab("today") return settle(3) end)
measure("chat: a line of trade talk", 200, nil, function(k) mock.chat("CHAT_MSG_CHANNEL", (k % 4 == 0 and "WTB enchant weapon crusader have mats " or "anyone for Deadmines need healer ") .. k, "Someone" .. k % 30, { channel = 2, index = 2, base = "Trade" }) end)
measure("auction house opened", 5, function() mock.fire("AUCTION_HOUSE_CLOSED") settle(3) end, function() mock.fire("AUCTION_HOUSE_SHOW") end)
measure("auction house: 2 s after", 5, function() mock.fire("AUCTION_HOUSE_CLOSED") settle(3) end, function() mock.fire("AUCTION_HOUSE_SHOW") return settle(2) end)
measure("merchant opened", 5, function() mock.fire("MERCHANT_CLOSED") settle(3) end, function() mock.fire("MERCHANT_SHOW") return settle(0.5) end)
measure("goal's plan", 5, moved, function() if ns.Goal and ns.Goal.Plan then ns.Goal.Plan() end end)
