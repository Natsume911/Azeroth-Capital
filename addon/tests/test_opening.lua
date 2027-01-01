-- Tests of Today opened without stopping the game (Terminal.lua, Home.lua
-- H.Ready and H.Soon): the window at once, its page as it was last drawn,
-- and the page drawn again once what it rests on was worked out, a piece a
-- frame, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_opening.lua
--
-- Checked: not ready, the page is drawn in later frames and says what it
-- would say drawn at once; ready, or in a fight, or folded, at once; asked
-- twice, drawn once; what the player waits for before what nobody looks
-- at; something that moves on the way worked out again a piece a frame,
-- not all in the last one; the plan of a goal prepared the same way; the
-- bags read again and found as they were: nothing to work out again; the
-- crafts made and what is kept with an item's price the same as counted
-- now.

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
local timers, time, spent = {}, 5000, 0
C_Timer = { After = function(delay, f) timers[#timers + 1] = { at = time + math.max(0, delay or 0), f = f } end }
function GetTime() return time end
function debugprofilestop() spent = spent + 0.1 return spent end
local second = 0
local function frame()
	time, spent = time + 1 / 60, spent + 16
	second = second + 1
	if second == 60 then second, mock.now = 0, mock.now + 1 end
	local due, keep = {}, {}
	for _, t in ipairs(timers) do
		if t.at <= time + 1e-9 then due[#due + 1] = t else keep[#keep + 1] = t end
	end
	timers = keep
	for _, t in ipairs(due) do t.f() end
end
local function frames(n) for _ = 1, n do frame() end end

local fighting = false
InCombatLockdown = function() return fighting end
mock.installBlizzardFrames()
AuctionHouseFrame:Hide()
local ns = mock.loadAddon("../AzerothCapital")
AzerothCapitalAppData = W.data(mock)
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
mock.fire("PLAYER_ENTERING_WORLD", true, false)
AzerothCapitalDB.settings.autoScan = false
W.scan(ns, mock)
W.state(mock, ns, {})
frames(600)

local T, H, P = ns.Terminal, ns.Home, ns.Perf
T.Show()
frames(120)
check(T.frame:IsShown() and not ns.Welcome.TodayFirst() and not P.Busy(), "the terminal open, a player with prices, nothing waiting")

-- How many times Today was drawn, and the pieces worked out before it.
local drawn = 0
for _, tab in ipairs(T.TABS) do
	if tab.id == "today" then
		local fill = tab.fill
		tab.fill = function(p) drawn = drawn + 1 return fill(p) end
	end
end
local slices = {}
local slice = P.Slice
P.Slice = function(key, ms, piece) if key ~= "later" then slices[#slices + 1] = key .. ":" .. tostring(piece) end return slice(key, ms, piece) end
local function reset() drawn, slices = 0, {} end
-- Until nothing waits: in how many frames.
local function rest() for n = 0, 600 do if not P.Busy() then return n end frame() end return nil end
-- All the texts of the page now.
local function words(f, out)
	out = out or {}
	for _, r in ipairs({ f:GetRegions() }) do
		local text = r:IsShown() and r:GetText()
		if type(text) == "string" and text ~= "" then out[#out + 1] = text end
	end
	for _, c in ipairs({ f:GetChildren() }) do if c:IsShown() then words(c, out) end end
	return out
end
local function page() return table.concat(words(T.panes.today), "\n") end
local function away() T.ShowTab("market") frames(180) rest() reset() end

-- ------------------------------------------------------ opened, not ready
do
	away()
	ns.Touch()
	check(not H.IsReady(), "something moved: Today is not ready")
	T.ShowTab("today")
	check(T.tab == "today" and T.panes.today:IsShown() and not T.panes.market:IsShown(), "the click: the page is on screen")
	check(drawn == 0 and P.Busy(), "not drawn in the click: on its way")
	local n = rest()
	check(drawn == 1 and n and n >= 1, "drawn once, " .. tostring(n) .. " frames later")
	local said = page()
	T.Refresh()
	check(said == page() and #said > 200, "what it says is what it would say drawn at once: " .. #said .. " characters")
	frames(20)
end

-- Ready: at once.
do
	away()
	H.Opportunities()
	check(H.IsReady(), "just worked out: ready")
	T.ShowTab("today")
	check(drawn == 1, "drawn in the click")
	rest()
	frames(20)
end

-- In a fight nothing is put off.
do
	away()
	ns.Touch()
	fighting = true
	T.ShowTab("today")
	check(drawn == 1, "in a fight: drawn in the click")
	fighting = false
	frames(120)
	rest()
end

-- Clicked away and back, twice: one drawing for the page on screen.
do
	away()
	ns.Touch()
	T.ShowTab("today")
	T.ShowTab("market")
	T.ShowTab("today")
	T.ShowTab("today")
	rest()
	check(drawn == 1, "four clicks: drawn once, " .. drawn)
	away()
	ns.Touch()
	T.ShowTab("today")
	T.ShowTab("market")
	rest()
	check(drawn == 0 and T.panes.market:IsShown() and not T.panes.today:IsShown(), "gone to another page before it was ready: that one stays")
end

-- Asked for by a change first, calmly, and then by a click: in a hurry, once.
do
	away()
	T.ShowTab("today")
	rest()
	frames(120)
	rest()
	reset()
	ns.Touch()
	H.Soon("terminal", T.Refresh)
	H.Soon("terminal", T.Refresh, true)
	H.Soon("terminal", T.Refresh, true)
	H.Soon("terminal", T.Refresh)
	local n = rest()
	check(drawn == 1, "one drawing for the four: " .. drawn)
	local calm = 0
	frames(120)
	rest()
	ns.Touch()
	H.Soon("terminal", T.Refresh)
	calm = rest()
	check(calm > n, "in a hurry it takes fewer frames: " .. n .. " against " .. calm)
end

-- ------------------------------------------------- moved on the way
do
	frames(120)
	rest()
	reset()
	ns.Touch()
	local left, stock = 1, T.LocalStock
	T.LocalStock = function(...)
		if left > 0 then left = left - 1 ns.Touch() end
		return stock(...)
	end
	local gathered
	H.Soon("terminal", function() gathered = H.IsReady() end)
	rest()
	T.LocalStock = stock
	local times = 0
	for _, s in ipairs(slices) do if s == "terminal:needed" then times = times + 1 end end
	check(gathered == true, "drawn with all of it ready")
	check(times == 2, "worked out again a piece a frame: " .. times)
	-- What never stands still does not hold the page for ever.
	reset()
	T.LocalStock = function(...) ns.Touch() return stock(...) end
	local done = 0
	H.Soon("terminal", function() done = done + 1 end)
	rest()
	T.LocalStock = stock
	times = 0
	for _, s in ipairs(slices) do if s == "terminal:needed" then times = times + 1 end end
	check(done == 1 and times == 3, "moving all the time: three rounds, then drawn: " .. times)
end

-- ------------------------------------------------- the plan of a goal
do
	frames(120)
	rest()
	ns.Touch()
	reset()
	check(ns.Goal.Set(2000000, 7, "usual"), "a goal")
	ns.Goal.Work()
	rest()
	local pieces, ready = {}, false
	for _, s in ipairs(slices) do if s:find("^goal:") then pieces[s] = true end end
	check(pieces["goal:stock"] and pieces["goal:own crafts"] and pieces["goal:goal"], "what the plan rests on, a piece a frame")
	check(ns.lastError == nil, "no error on the way: " .. tostring(ns.lastError))
end

-- --------------------------------------------- the bags as they were
do
	local c = ns.Char()
	local item = { itemID = W.FIREBLOOM, stackCount = 5 }
	local slotsOf, info = C_Container.GetContainerNumSlots, C_Container.GetContainerItemInfo
	C_Container.GetContainerNumSlots = function(bag) return bag == 0 and 4 or 0 end
	C_Container.GetContainerItemInfo = function(bag, slot) return bag == 0 and slot <= 2 and item or nil end
	ns.CaptureBags()
	local was, stamp = c.bags, ns.Stamp()
	check(#was == 2 and was[1].i == W.FIREBLOOM and was[1].n == 5, "the bags read")
	ns.CaptureBags()
	check(c.bags == was and ns.Stamp() == stamp, "read again and the same: the same list, nothing to work out again")
	item.stackCount = 6
	ns.CaptureBags()
	check(c.bags ~= was and c.bags[1].n == 6 and ns.Stamp() > stamp, "one unit more: a new list, and all that rests on it")
	was = c.bags
	item.isBound = true
	ns.CaptureBags()
	check(c.bags ~= was and c.bags[1].b == true, "now bound: new")
	was = c.bags
	C_Container.GetContainerItemInfo = function(bag, slot) return bag == 0 and slot <= 1 and item or nil end
	ns.CaptureBags()
	check(#c.bags == 1 and c.bags ~= was, "a stack gone: new")
	C_Container.GetContainerNumSlots, C_Container.GetContainerItemInfo = slotsOf, info
end

-- ------------------------------------- what is counted once, kept right
do
	local C, G, db = ns.CraftQueue, ns.Guard, AzerothCapitalDB
	local guid, now = UnitGUID("player"), mock.now
	C.Log()
	local log = {}
	db.crafted = log
	-- The crafts made since the app's plan, as they are written one by one:
	-- of a recipe, by this character, after the plan, less those the plan
	-- makes first for other recipes.
	AzerothCapitalAppData.crafts[2].r[1].mk = { s = W.ELIXIR, n = 2 }
	local function count(spell)
		local n = 0
		for _, e in ipairs(log) do if e.s == spell and e.at > ns.AppBasis(ns.AppData()) and (not e.c or e.c == guid) then n = n + e.n end end
		if n > 0 and spell == W.ELIXIR then n = math.max(0, n - 2) end
		return n
	end
	local wrong, seen = nil, 0
	local entries = { { s = W.ELIXIR, n = 1 }, { s = W.ELIXIR, n = 4 }, { s = W.BRUTE, n = 2 }, { s = W.ELIXIR, n = 3, c = "Player-Other" }, { s = W.BRUTE, n = 1, c = guid },
		{ s = W.ELIXIR, n = 5, at = now - 90000 }, { s = W.ELIXIR, n = 1 } }
	for _, e in ipairs(entries) do
		e.at = e.at or now
		log[#log + 1] = e
		for _, spell in ipairs({ W.ELIXIR, W.BRUTE }) do
			if C.Done(spell) ~= count(spell) then wrong = wrong or #log .. ": " .. spell .. " " .. C.Done(spell) .. " for " .. count(spell) end
			seen = seen + C.Done(spell)
		end
	end
	check(wrong == nil and seen > 0, "the crafts made, each time one is written: " .. tostring(wrong))
	log[#log].n = 6
	check(C.Done(W.ELIXIR) == count(W.ELIXIR) and C.Done(W.ELIXIR) == 9, "the last line grown in place: counted, " .. C.Done(W.ELIXIR))
	AzerothCapitalAppData.crafts[2].r[1].mk = nil
	db.crafted = {}
	check(C.Done(W.ELIXIR) == 0, "another log: counted again")
	-- What is kept with an item's price goes with it, and with the sales of
	-- the player's own.
	local a = G.Kept(W.FIREBLOOM)
	a.mark = true
	check(G.Kept(W.FIREBLOOM).mark, "kept beside the item's price")
	ns.OwnSalesChanged()
	check(not G.Kept(W.FIREBLOOM).mark, "a sale of one's own: gone")
	G.Kept(W.FIREBLOOM).mark = true
	ns.Touch()
	check(not G.Kept(W.FIREBLOOM).mark, "the prices moved: gone")
	G.Kept(W.FIREBLOOM).mark = true
	mock.now = mock.now + 10
	check(not G.Kept(W.FIREBLOOM).mark, "ten seconds: gone")
end

io.write(string.format("opening tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
