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
-- not all in the last one, and one that fails leaves the page drawn; the
-- plan of a goal prepared the same way; the bags read again and found as
-- they were: nothing to work out again; the crafts made and what is kept
-- with an item's price the same as counted now; of materials that just
-- came a tooltip says neither sell nor keep until it is known, and nothing
-- made of an old answer is kept as new.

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

local function has(text, part) return tostring(text):find(part, 1, true) ~= nil end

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
AzerothCapitalAppData.prices[2447] = { 500, 500, 1000 } -- a herb of nobody's plan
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
	check(T.veil and T.veil:IsShown(), "its rows of before cannot be clicked")
	local n = rest()
	check(not T.veil:IsShown(), "drawn: they can")
	check(drawn == 1 and n and n >= 1, "drawn once, " .. tostring(n) .. " frames later")
	local said = page()
	T.Refresh()
	check(said == page() and #said > 200, "what it says is what it would say drawn at once: " .. #said .. " characters")
	frames(20)
end

-- Folded to its bar while the page is on its way, or a page that breaks as
-- it is drawn: nothing is left over what is on screen.
do
	away()
	ns.Touch()
	T.ShowTab("today")
	check(T.veil:IsShown(), "on its way")
	T.SetMini(true)
	rest()
	check(T.IsMini() and not T.veil:IsShown(), "folded: nothing invisible stays over the game")
	T.SetMini(false)
	rest()
	check(not T.veil:IsShown(), "unfolded: nor on the page")
	away()
	ns.Touch()
	mock.expectErrors("breaks here")
	for _, tab in ipairs(T.TABS) do
		if tab.id == "today" then
			local fill = tab.fill
			tab.fill = function(p) fill(p) error("breaks here", 0) end
			T.ShowTab("today")
			rest()
			check(not T.veil:IsShown(), "broken as it was drawn: what is there can be clicked")
			tab.fill = fill
		end
	end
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

-- ------------------------------------------ a piece that cannot be read
do
	mock.expectErrors("broken piece")
	for name, module in pairs({ CraftQueue = ns.CraftQueue, History = ns.History, Leveling = ns.Leveling, Resale = ns.Resale }) do
		local key = name == "History" and "WarmDeals" or "Warm"
		local warm = module[key]
		module[key] = function(pause) pause(true) error("broken piece of " .. name, 0) end
		away()
		ns.Touch()
		ns.lastError = nil
		T.ShowTab("today")
		rest()
		module[key] = warm
		check(drawn == 1 and has(table.concat(mock.recorded, "\n"), "broken piece of " .. name), name .. ": its error recorded, and the page drawn: " .. drawn)
		frames(20)
	end
	ns.lastError = nil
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

-- ------------------------------------- materials that just came
do
	rest()
	frames(120)
	rest()
	local id = 2447
	local held, count, keep = 0, C_Item.GetItemCount, ns.Home.CraftKeep
	C_Item.GetItemCount = function(i, ...) if i == id then return held end return count(i, ...) end
	-- Kept for a craft once the bags hold it, as H.CraftKeep's own list.
	local function crafts() return { had = { [id] = held }, [id] = held > 0 and { n = held, name = "Elixir", gain = 500 } or nil } end
	ns.Home.CraftKeep = function(i)
		local all = ns.Memo("test:keep", crafts, true)
		return all[i], all.had[i]
	end
	local tooltip = mock.newTooltip(mock.link(id))
	local function tip()
		tooltip.lines = {}
		for _, hook in ipairs(mock.tooltipHooks) do hook(tooltip, { id = id, hyperlink = tooltip.link }) end
		return tostring(tooltip.lines[1])
	end
	tip()
	rest()
	frames(30)
	held = 40
	ns.HeldMoved()
	local first = tip()
	check(has(first, "Vendere o tenere: un attimo"), "40 arrived: neither sell nor keep before it is known: " .. first)
	check(ns.Kept("test:keep") == false, "what was told is not good for a page")
	-- What is made of it in that tooltip is no newer.
	ns.Patiently(function() ns.Memo("test:outer", function() return ns.Home.CraftKeep(id) ~= nil end) end)
	check(ns.Kept("test:outer") == false, "nor what was made of it")
	rest()
	check(ns.Kept("test:keep") and ns.Memo("test:outer", function() return ns.Home.CraftKeep(id) ~= nil end) == true and ns.Kept("test:outer"), "worked out again: good")
	local second = tip()
	check(has(second, "Tienili per creare Elixir"), "the same tooltip drawn again, the same second: the answer: " .. second)
	-- Something else moved, as many of it as before: the last word stays.
	ns.Moved()
	check(has(tip(), "Tienili per creare Elixir"), "another thing moved: the word it had, no flicker")
	rest()
	-- In a fight nothing is worked out: said so.
	fighting = true
	held = 60
	ns.HeldMoved()
	check(has(tip(), "Vendere o tenere: dopo il combattimento"), "in a fight: after it")
	fighting = false
	frames(120)
	rest()
	tip()
	rest()
	check(has(tip(), "Tienili per creare Elixir"), "after it: the answer")
	-- Used up, and as many bought again: the last word, of when none was
	-- held, is not theirs.
	held = 0
	ns.HeldMoved()
	ns.Home.CraftKeep(id)
	frames(120)
	rest()
	held = 60
	ns.HeldMoved()
	first = tip()
	check(has(first, "Vendere o tenere: un attimo"), "used up and bought again, as many as before: not sell: " .. first)
	rest()
	check(has(tip(), "Tienili per creare Elixir"), "then the answer")
	C_Item.GetItemCount, ns.Home.CraftKeep = count, keep
	-- What no recipe asks for is never kept: its word at once, the first
	-- time it is looked at too, in a fight too. (A grey item's is said only
	-- with Shift held: every player knows where it goes.)
	local GREY, SHIFT = 901001, IsShiftKeyDown
	mock.itemInfo[GREY] = { "Broken Fang", 0, 1, 0, 5, 15, 0, 25, 0 }
	mock.cachedItems[GREY] = true
	C_Item.GetItemCount = function(i, ...) if i == GREY then return 5 end return count(i, ...) end
	tooltip, id = mock.newTooltip(mock.link(GREY)), GREY
	ns.Home.CraftKeep(GREY)
	rest()
	ns.HeldMoved()
	check(tip() == "nil", "a grey item just looted: nothing to say: " .. tip())
	IsShiftKeyDown = function() return true end
	check(has(tip(), "Vendine 5 al mercante"), "with Shift held, at once: " .. tip())
	fighting = true
	ns.HeldMoved()
	check(has(tip(), "Vendine 5 al mercante"), "and in a fight: " .. tip())
	fighting = false
	IsShiftKeyDown, C_Item.GetItemCount = SHIFT, count
	frames(120)
	rest()
end

-- Materials that have been in the bags all along keep their word through a
-- fight, whatever else moves and whoever asks for the recipes meanwhile.
do
	local C, count = ns.CraftQueue, C_Item.GetItemCount
	local id, db, me = 2447, AzerothCapitalDB, ns.Char()
	db.schematics, me.recipes = db.schematics or {}, me.recipes or {}
	db.schematics[992201], me.recipes[992201] = { name = "Demo Draught", prof = "Alchemy", out = 992202, min = 1, max = 1, r = { { id, 1, }, } }, true
	C_Item.GetItemCount = function(i, ...) if i == id then return 40 end return count(i, ...) end
	ns.HeldMoved()
	frames(200)
	rest()
	local tooltip = mock.newTooltip(mock.link(id))
	local function tip()
		tooltip.lines = {}
		for _, hook in ipairs(mock.tooltipHooks) do hook(tooltip, { id = id, hyperlink = tooltip.link }) end
		return tostring(tooltip.lines[1])
	end
	tip()
	rest()
	frames(60)
	local calm = tip()
	check(calm ~= "nil" and not has(calm, "Vendere o tenere"), "at rest: " .. calm)
	fighting = true
	local other
	for _ = 1, 4 do
		for _ = 1, 13 do
			time, mock.now = time + 5, mock.now + 5
			mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", 8690)
			C.Recipes(true)
			frames(3)
		end
		mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", 8690)
		if tip() ~= calm then other = tip() end
	end
	check(other == nil, "in a fight, a look a minute: the same word: " .. calm .. " / " .. tostring(other))
	fighting = false
	C_Item.GetItemCount = count
	db.schematics[992201], me.recipes[992201] = nil, nil
	ns.HeldMoved()
	ns.Touch()
	frames(120)
	rest()
end

-- Something asked of the server a few at a time, in a hurry too.
do
	local at, n = {}, 0
	ns.Later("farm", function(pause) for k = 1, 4 do at[k] = n pause("next") end end, true)
	while P.Busy() and n < 50 do n = n + 1 frame() end
	check(at[2] > at[1] and at[3] > at[2] and at[4] > at[3], "one piece a frame: " .. table.concat(at, ","))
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
