-- How heavy the start is, on the test harness: the login's frame, the
-- frames of the first 30 seconds, the auction house's opening frame and
-- the two seconds after it, with a large app export (15 000 prices, 300
-- items offered) and a long record (6 000 items, a week). Not a test: a
-- measure, printed (docs/PERFORMANCE.md). Lua 5.1, from addon/tests:
--
--   lua5.1 bench_start.lua [runs] [addon folder]
--
-- Each run is a process of its own (the harness keeps its frames). The
-- game's own functions are the harness's, far cheaper than the client's:
-- the figures compare two versions of the addon's Lua, they are not the
-- milliseconds a player's computer spends.

local ONCE = arg[1] == "--once"
if not ONCE then
	local runs, dir = tonumber(arg[1]) or 9, arg[2] or "../AzerothCapital"
	local all = {}
	for _ = 1, runs do
		local p = assert(io.popen("lua5.1 bench_start.lua --once " .. string.format("%q", dir)))
		for line in p:lines() do
			local k, v = line:match("^(.-)=([%d%.%-]+)$")
			if k then
				all[k] = all[k] or {}
				table.insert(all[k], tonumber(v))
			end
		end
		p:close()
	end
	local order = { "login frame ms", "frames 0-30s with work", "first 30s total ms", "first 30s worst frame ms",
		"auction house frame ms", "next 2s total ms", "next 2s worst frame ms" }
	io.write(string.format("%s, %d runs: median (min-max)\n", dir, runs))
	for _, k in ipairs(order) do
		local v = all[k] or {}
		table.sort(v)
		io.write(string.format("  %-28s %8.2f  (%.2f-%.2f)\n", k, v[math.ceil(#v / 2)] or -1, v[1] or -1, v[#v] or -1))
	end
	return
end

package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")
-- The processor's clock: the addon's frame budgets work as in the game.
function debugprofilestop() return os.clock() * 1000 end
local DIR = arg[2] or "../AzerothCapital"
local DAY = 86400
local now = mock.now
local market = "eu/normal/alliance"

local seed = 7
local function rand(n)
	seed = (seed * 1103515245 + 12345) % 2147483648
	return seed % n + 1
end

-- The app's export.
local prices, usual, deals, posts, shopping = {}, {}, {}, {}, {}
for i = 1, 15000 do
	local id = 2000 + i * 3
	local p = 100 + rand(100000)
	prices[id] = { p, p + rand(500), rand(2000) }
	usual[id] = p + rand(300)
end
for i = 1, 300 do deals[#deals + 1] = { i = 2000 + i * 7, n = rand(20), max = rand(10000), sell = rand(20000), k = rand(80), name = "Item " .. i, de = (i % 3 == 0) or nil } end
for i = 1, 120 do posts[#posts + 1] = { i = 2000 + i * 11, n = rand(20), min = 100, normal = 200, max = 300, k = 40, name = "Post " .. i } end
for i = 1, 60 do shopping[#shopping + 1] = { i = 2000 + i * 13, n = rand(20), max = rand(10000), name = "Shop " .. i } end
local appdata = { version = 3, generated = now - 3600, lang = "it", market = market, prices = prices, usual = usual,
	deals = deals, posts = posts, shopping = shopping, resales = {}, carry = {}, hours = { 20 } }

-- The record of the house and its last scan.
local items, scanItems = {}, {}
local today = math.floor(now / DAY)
for i = 1, 6000 do
	local id = 2000 + i * 3
	local parts = {}
	for d = today - 6, today do parts[#parts + 1] = string.format("%d:%d:%d:%d:%d", d, 1000 + i, 900 + i, rand(300), rand(20)) end
	items[id] = table.concat(parts, ";")
	scanItems[id] = { 900 + i, rand(300), rand(20), 1000 + i, { 900 + i, 5, 950 + i, 10 } }
end
AzerothCapitalDB = { schema = 2, characters = {}, settings = { autoScan = false },
	history = { [market] = { day = today, hours = {}, items = items } },
	scan = { at = now - 1800, market = market, listings = 50000, items = scanItems } }

-- Frames of 1/60 s; a timer runs in the first frame at or after its time.
local timers, frameTime = {}, 0
C_Timer = {
	After = function(delay, f) timers[#timers + 1] = { at = frameTime + math.max(1 / 60, delay or 0), f = f } end,
	NewTicker = function() return { Cancel = function() end } end,
}
local function frame()
	frameTime = frameTime + 1 / 60
	local due, keep = {}, {}
	for _, t in ipairs(timers) do
		if t.at <= frameTime + 1e-9 then due[#due + 1] = t else keep[#keep + 1] = t end
	end
	timers = keep
	local t0 = os.clock()
	for _, t in ipairs(due) do pcall(t.f) end
	return (os.clock() - t0) * 1000, #due
end
local function frames(seconds)
	local total, worst, busy = 0, 0, 0
	for _ = 1, math.floor(seconds * 60) do
		local ms, n = frame()
		total = total + ms
		if ms > worst then worst = ms end
		if n > 0 then busy = busy + 1 end
	end
	return total, worst, busy
end

mock.loadAddon(DIR)
AzerothCapitalAppData = appdata
local t0 = os.clock()
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
mock.fire("PLAYER_ENTERING_WORLD")
print("login frame ms=" .. (os.clock() - t0) * 1000)
local total, worst, busy = frames(30)
print("frames 0-30s with work=" .. busy)
print("first 30s total ms=" .. total)
print("first 30s worst frame ms=" .. worst)
t0 = os.clock()
mock.fire("AUCTION_HOUSE_SHOW")
print("auction house frame ms=" .. (os.clock() - t0) * 1000)
total, worst = frames(2)
print("next 2s total ms=" .. total)
print("next 2s worst frame ms=" .. worst)
io.stdout:write(table.concat(mock.printed, "\n"), "\n")
