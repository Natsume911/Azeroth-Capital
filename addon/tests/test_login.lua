-- Tests of the first drawing of the next-step bar after the login (Hud.lua,
-- Home.lua H.Ready, Resale.lua, Planner.lua), for a player without the
-- app, whose addon works everything out by itself, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_login.lua
--
-- Checked: nothing is drawn in the login's own frame; what the bar rests
-- on is worked out a piece a frame before it, every merchant's goods a few
-- at a time; the bar says what it would say drawn at once; the heaviest
-- frame is told, once (Perf.lua P.Peak); the items that teach a recipe,
-- looked for over several frames, are never half a list for whoever asks
-- in between; the path moves with a purchase even when the record of
-- purchases is full, and not when its oldest lines go.

package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")
local W = dofile("sets_world.lua")

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end

-- Timers by frame, the game's clocks with them; the profiling clock moves
-- by a tenth of a millisecond each time it is read.
local timers, time, spent, number = {}, 5000, 0, 0
C_Timer = { After = function(delay, f) timers[#timers + 1] = { at = time + math.max(0, delay or 0), f = f } end }
function GetTime() return time end
function debugprofilestop() spent = spent + 0.1 return spent end
local function frame()
	time, spent, number = time + 1 / 60, spent + 16, number + 1
	if number % 60 == 0 then mock.now = mock.now + 1 end
	local due, keep = {}, {}
	for _, t in ipairs(timers) do
		if t.at <= time + 1e-9 then due[#due + 1] = t else keep[#keep + 1] = t end
	end
	timers = keep
	for _, t in ipairs(due) do t.f() end
end
InCombatLockdown = function() return false end
mock.installBlizzardFrames()
AuctionHouseFrame:Hide()

-- A house with many goods on sale, and merchants that sell them all.
local GOODS, NPC = 600, 990100
local scan = { at = mock.now - 600, market = "eu/normal/alliance", listings = 4000, items = {} }
for k = 1, GOODS do
	local id = 700000 + k
	mock.itemInfo[id], mock.cachedItems[id] = { "Thing " .. k, 2, 20, 0, 20, 10, 7, 0, 0 }, true
	scan.items[id] = { 1000 + k, 50, 5, 1100 + k, { 1000 + k, 50 } }
end
for id, flat in pairs(W.levels()) do scan.items[id] = { flat[1], flat[2], 1, flat[1], flat } end
local version, build = GetBuildInfo()
local BUILD = version .. "." .. tostring(build)
local merchants = {}
for n = 0, 5 do
	local items = {}
	for k = 1, GOODS / 6 do items[k] = { i = 700000 + n * 100 + k, p = 100, n = 1 } end
	merchants[NPC + n] = { name = "Merchant (demo) " .. n, at = mock.now - 3600, faction = "Alliance", b = BUILD, items = items }
end
AzerothCapitalDB = { schema = 2, merchants = merchants, scans = {}, scan = scan, settings = { autoScan = false, stepBar = true } }

local ns = mock.loadAddon("../AzerothCapital")
AzerothCapitalAppData = nil
local P, U, R, H = ns.Perf, ns.Hud, ns.Resale, ns.Home

-- The frames the bar is drawn in, those its pieces are worked out in, and
-- how many goods are weighed in each.
local drawn, pieces, weighed, inside = {}, {}, {}, false
local update, value, slice = U.Update, R.Value, P.Slice
U.Update = function(...)
	drawn[#drawn + 1] = number
	inside = true
	local r = update(...)
	inside = false
	return r
end
R.Value = function(...)
	local key = inside and "drawing" or number
	weighed[key] = (weighed[key] or 0) + 1
	return value(...)
end
P.Slice = function(key, ms, piece)
	if key == "hud" then pieces[#pieces + 1] = tostring(piece) end
	return slice(key, ms, piece)
end
local function words(f, out)
	out = out or {}
	for _, r in ipairs({ f:GetRegions() }) do
		local text = r:IsShown() and r:GetText()
		if type(text) == "string" and text ~= "" then out[#out + 1] = text end
	end
	for _, c in ipairs({ f:GetChildren() }) do if c:IsShown() then words(c, out) end end
	return out
end

-- ------------------------------------------------------------ the login
do
	mock.fire("ADDON_LOADED", "AzerothCapital")
	check(ns.AppData() == nil, "without the app")
	P.Peak()
	mock.fire("PLAYER_LOGIN")
	mock.fire("PLAYER_ENTERING_WORLD", true, false)
	check(#drawn == 0 and next(weighed) == nil, "nothing drawn nor weighed in the login's frame")
	check(U.Wanted() and P.Busy(), "the bar is on its way")
	local n = 0
	repeat frame() n = n + 1 until #drawn > 0 or n > 2000
	check(#drawn == 1 and n > 5, "drawn in a later frame: " .. n)
	local list = table.concat(pieces, "|")
	for _, word in ipairs({ "bargains", "paths", "merchants' goods", "opportunities" }) do
		check(list:find(word, 1, true), "worked out before it: " .. word)
	end
	local most, over, all = 0, 0, 0
	for key, c in pairs(weighed) do
		if key ~= "drawing" then most, over, all = math.max(most, c), over + 1, all + c end
	end
	check(all >= GOODS and over >= 3 and most <= GOODS / 2, string.format("%d goods weighed in %d frames, %d at most in one", all, over, most))
	check(not weighed.drawing, "none left for the drawing: " .. tostring(weighed.drawing))
	local ms, piece = P.Peak()
	check(ms and ms > 0 and type(piece) == "string", "the heaviest frame told: " .. tostring(ms) .. " " .. tostring(piece))
	check(P.Peak() == nil, "once")
	local said = table.concat(words(U.frame), "\n")
	update()
	check(said ~= "" and said == table.concat(words(U.frame), "\n"), "what it says is what it would say drawn at once: " .. said)
end

-- -------------------------------- the items that teach, a few at a time
do
	local L, c = ns.Planner, ns.Char()
	c.professions = { { name = "Alchemy", rank = 62, max = 150 } }
	c.recipes = { [2330] = true }
	local db = AzerothCapitalDB
	db.schematics = { [2330] = { name = "Minor Healing Potion", prof = "Alchemy", out = 118, min = 1, max = 1, r = { { W.FIREBLOOM, 1 } } } }
	db.unlearned = { [2335] = { name = "Swiftness Potion", prof = "Alchemy", out = 2459, min = 1, max = 1, r = { { W.FIREBLOOM, 1 } } } }
	mock.itemInfo[2555], mock.cachedItems[2555] = { "Recipe: Swiftness Potion", 2, 15, 0, 1, 50, 9, 6, 0 }, true
	local function teaches() local e = L.Env("alchemy").recipeItem({ id = 2335, name = "Swiftness Potion", out = 2459 }) return e and e.item end
	check(teaches() == nil, "nothing on sale teaches it")
	scan.items[2555] = { 5000, 2, 2, 5000, { 5000, 2 } }
	scan.at = mock.now
	ns.Touch()
	local asked, half, path = 0, 0, nil
	local job = coroutine.create(function() path = L.For("alchemy", nil, coroutine.yield) end)
	repeat
		local ok, err = coroutine.resume(job)
		if not ok then check(false, tostring(err)) break end
		asked = asked + 1
		if teaches() ~= 2555 then half = half + 1 end
	until coroutine.status(job) == "dead"
	check(asked > 6 and half == 0, string.format("asked %d times on the way: found each time, %d missing", asked, half))
	check(path and L.For("alchemy") == path, "the path worked out a piece at a time is the one kept")
	-- Worked out at once, the same.
	scan.at = mock.now + 1
	local whole = L.For("alchemy")
	local function steps(x) local out = {} for _, s in ipairs(x.steps) do out[#out + 1] = tostring(s.id) .. ":" .. tostring(s.n) .. ":" .. tostring(s.l) .. ":" .. tostring(s.r) end return table.concat(out, "|") end
	check(whole ~= path and #whole.steps > 0 and steps(whole) == steps(path), "and says what it says at once: " .. steps(whole) .. " / " .. steps(path))
end

-- ------------------------------------------- the record of purchases full
do
	local Q = ns.Queue
	local log = Q.Log().log
	for k = 1, 500 do log[k] = { at = mock.now - 40 * 86400 + k, c = UnitGUID("player"), i = W.FIREBLOOM, n = 1, s = 100 } end
	for k = 251, 500 do log[k].at = mock.now - 86400 + k end
	local was = Q.LogKey()
	check(Q.LogKey() == was, "the same record, the same key")
	Q.Record(W.FIREBLOOM, 5, 500)
	check(#Q.Log().log == 251, "over the cap: the lines over thirty days old go, " .. #Q.Log().log)
	check(Q.LogKey() ~= was, "a purchase moves it")
	log = Q.Log().log
	for k = #log + 1, 500 do log[k] = { at = mock.now, c = UnitGUID("player"), i = W.FIREBLOOM, n = 1, s = 100 } end
	was = Q.LogKey()
	Q.Record(W.FIREBLOOM, 1, 100)
	check(#Q.Log().log == 500 and Q.LogKey() ~= was, "as many lines as before, full: the purchase moves it all the same")
	was = Q.LogKey()
	table.remove(Q.Log().log, 1)
	check(Q.LogKey() == was, "the oldest line gone: nothing bought, nothing moved")
	Q.Log().log = {}
	check(type(Q.LogKey()) == "string", "an empty record has a key")
end

io.write(string.format("login tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
