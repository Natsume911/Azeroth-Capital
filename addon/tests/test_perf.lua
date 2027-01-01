-- Tests of what the addon measures of itself (Perf.lua, /ac perf) and of
-- the work it puts off to the next frames (ns.Later), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_perf.lua
--
-- The game's profiling clock is the test's: it moves only when a test
-- moves it (by `perLook` each time it is read, by a frame's length between
-- frames), so every figure is known. Checked: the load's measures (the
-- files, the app's data, the saved data, the login); a call measured
-- (count, mean, worst) and a job over frames (its frames, the worst one);
-- the queue of work put off (one frame's share, in order, an error ends
-- its job alone, nothing in combat); the memory and its peak; the CPU only
-- with scriptProfile on, and how to turn it on said otherwise; the report
-- and what is saved for the app (at /ac perf and at logout); the scan's
-- measures; the facts pass and the options page put off; the options'
-- button.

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

-- ------------------------------------------------------------ the clock
local clock = { ms = 1000, perLook = 0 }
function debugprofilestop()
	clock.ms = clock.ms + clock.perLook
	return clock.ms
end

-- Frames of 1/60 s: After(0) runs in the next frame, a delay once that
-- many seconds of frames went by.
local timers, frameTime = {}, 0
C_Timer = {
	After = function(delay, f) timers[#timers + 1] = { at = frameTime + math.max(0, delay or 0), f = f } end,
	NewTicker = function(every, f) return { Cancel = function() end, every = every, f = f } end,
}
local FRAME = 1 / 60
local function frame()
	frameTime = frameTime + FRAME
	clock.ms = clock.ms + FRAME * 1000
	local due, keep = {}, {}
	for _, t in ipairs(timers) do
		if t.at <= frameTime + 1e-9 then due[#due + 1] = t else keep[#keep + 1] = t end
	end
	timers = keep
	for _, t in ipairs(due) do t.f() end
	return #due
end
local function frames(n) for _ = 1, n do frame() end end

-- The memory the client reports, and the CPU while profiling.
local memory, profile, cpu, updates = 2048, "0", 0, 0
function UpdateAddOnMemoryUsage() updates = updates + 1 end
function GetAddOnMemoryUsage(name) return name == "AzerothCapital" and memory or 0 end
function UpdateAddOnCPUUsage() end
function GetAddOnCPUUsage(name) return name == "AzerothCapital" and cpu or 0 end
function GetCVar(name) if name == "scriptProfile" then return profile end return nil end
local combat = false
function InCombatLockdown() return combat end

local ns = mock.loadAddon("../AzerothCapital")
-- (A job that fails, on purpose, below.)
mock.expectErrors("broken job")
local P = ns.Perf

-- ------------------------------------------------------------ the load
do
	check(P and P.stats.files.n == 1 and P.stats.appdata.n == 1, "the files and the app's data are timed as they load")
	check(ns.PerfMark == true and #ns.MissingFiles() == 0, "the file after the app's data loads, and the self-test knows both new files")
	check(P.stats.savedvars.n == 0 and P.stats.loaded.n == 0, "the saved data is not read yet")
	mock.fire("ADDON_LOADED", "SomeOtherAddon")
	check(P.stats.savedvars.n == 0 and P.stats.loaded.n == 0, "another addon's load is not ours")
	mock.fire("ADDON_LOADED", "AzerothCapital")
	check(P.stats.savedvars.n == 1 and P.stats.loaded.n == 1, "our saved data: read and set up, timed")
	mock.fire("PLAYER_LOGIN")
	check(P.stats.login.n == 1 and P.loginAt == mock.now, "the login is timed and starts the session")
	AzerothCapitalDB.settings.autoScan = false
	-- The login's readings wait for the next frames.
	check(P.Busy(), "the login's readings are put off")
	frames(1200)
	check(not P.Busy(), "and done within twenty seconds")
	check(P.stats.capture.n >= 1 and P.stats.later.n >= 1, "the readings at login count as work put off")
	check(P.stats.selftest.n == 1 and P.stats.mapart.n == 1 and AzerothCapitalDB.selftest ~= nil, "the quiet self-test and the maps ran, put off")
	check(updates >= 1 and P.memory == 2048 and P.peak == 2048, "the memory is read once the login's work is done")
end

-- --------------------------------------------- a call and a job, counted
do
	P.Add("tooltip", 2)
	P.Add("tooltip", 4)
	P.Add("tooltip", -50) -- the clock restarted by another addon: dropped
	local s = P.stats.tooltip
	check(s.n == 2 and s.sum == 6 and s.max == 4 and s.last == 4, "a call: count, total, worst, last")
	P.Slice("history", 1)
	P.Slice("history", 3)
	P.Done("history")
	P.Slice("history", 2)
	P.Done("history")
	s = P.stats.history
	check(s.n == 2 and s.sum == 6 and s.max == 4 and s.last == 2 and s.f == 3 and s.fmax == 3, "a job: runs, frames, the worst frame")
	P.Add("no such measure", 5)
	check(P.stats["no such measure"] == nil, "an unknown measure makes nothing")
	-- The tooltip, through the game's hook: each call counted.
	local hooks = mock.tooltipHooks
	local before = P.stats.tooltip.n
	clock.perLook = 0.25
	local tip = mock.newTooltip()
	for _, h in ipairs(hooks) do h(tip, { id = 2589 }) end
	clock.perLook = 0
	check(P.stats.tooltip.n == before + 1 and P.stats.tooltip.last >= 0.25, "an item's tooltip is timed once a call: " .. P.stats.tooltip.n .. " " .. P.stats.tooltip.last)
	P.Reset()
	check(P.stats.tooltip.n == 0 and P.stats.history.n == 0 and P.stats.files.n == 1, "reset: the counts start again, the load's stay")
end

-- --------------------------------------------------- the work put off
do
	local done, framesSeen = {}, {}
	local frameNo = 0
	local function piece(label, cost)
		return function()
			clock.ms = clock.ms + cost
			done[#done + 1] = label
			framesSeen[#framesSeen + 1] = frameNo
		end
	end
	-- Ten pieces of 1 ms: two fit a frame's 2 ms.
	ns.Later("mapart", function(pause)
		for k = 1, 10 do
			piece("a" .. k, 1)()
			if k < 10 then pause() end
		end
	end)
	-- A broken job: its error is recorded, the next job still runs.
	ns.Later("facts", function() error("broken job") end)
	ns.Later("facts", function(pause) piece("b", 0.5)() pause() piece("c", 0.5)() end)
	check(#done == 0, "nothing runs in the frame it is put off")
	local errors = #(AzerothCapitalDB.errors or {})
	for k = 1, 20 do
		frameNo = k
		frame()
	end
	local perFrame = {}
	for _, f in ipairs(framesSeen) do perFrame[f] = (perFrame[f] or 0) + 1 end
	check(#done == 12 and done[1] == "a1" and done[10] == "a10" and done[11] == "b" and done[12] == "c", "every piece, in order: " .. table.concat(done, ","))
	check(perFrame[1] == 2 and perFrame[2] == 2 and perFrame[5] == 2, "a frame does its 2 ms share and waits for the next")
	check(#(AzerothCapitalDB.errors or {}) == errors + 1 and has(AzerothCapitalDB.errors[#AzerothCapitalDB.errors].m, "broken job"), "a job's error is recorded")
	check(P.stats.mapart.n == 1 and P.stats.mapart.f == 5 and P.stats.mapart.fmax >= 2, "the job's time over its frames: " .. P.stats.mapart.f)
	-- The heaviest frame says which piece of the work it was.
	P.Reset()
	ns.Later("usual", function(pause)
		clock.ms = clock.ms + 1
		pause(true, "stock")
		clock.ms = clock.ms + 6
		pause(true, "day")
		clock.ms = clock.ms + 3
	end)
	for _ = 1, 6 do frame() end
	check(P.stats.usual.fmax == 6 and P.stats.usual.piece == "stock" and P.stats.later.piece == "stock", "the heaviest frame and its piece: " .. tostring(P.stats.usual.fmax) .. " " .. tostring(P.stats.usual.piece))
	do
		local saved
		for _, j in ipairs(P.Save().jobs) do if j.k == "usual" then saved = j end end
		check(saved and saved.w == "stock" and saved.fmax == 6, "kept for the app")
	end
	ns.Later("usual", function(pause) pause(true) clock.ms = clock.ms + 9 end)
	for _ = 1, 4 do frame() end
	check(P.stats.usual.fmax == 9 and P.stats.usual.piece == nil, "a job that names no piece: none, not the last one's")
	-- What the player waits for goes before what is under way, with more of
	-- each frame (pause(true) does not give up what is left of it); the
	-- other job goes on from where it was.
	P.Reset()
	done, framesSeen = {}, {}
	ns.Later("usual", function(pause)
		for k = 1, 4 do piece("c" .. k, 1.5)() pause(true) end
	end)
	frameNo = 1
	frame()
	ns.Later("terminal", function(pause)
		for k = 1, 8 do piece("f" .. k, 3)() if k < 8 then pause(true) end end
	end, true)
	for k = 2, 9 do
		frameNo = k
		frame()
	end
	check(table.concat(done, " ") == "c1 f1 f2 f3 f4 f5 f6 f7 f8 c2 c3 c4", "waited for: before the job under way, which then goes on: " .. table.concat(done, " "))
	check(table.concat(framesSeen, " ") == "1 2 2 2 2 3 3 3 3 4 5 6", "twelve milliseconds of a frame for it, two for the others: " .. table.concat(framesSeen, " "))
	check(not P.Busy(), "and both are done")
	-- In combat nothing heavy runs: the queue waits.
	combat = true
	done = {}
	ns.Later("facts", piece("in combat", 0.1))
	frames(120)
	check(#done == 0 and P.Busy(), "in combat the queue waits")
	combat = false
	frames(120)
	check(#done == 1 and not P.Busy(), "and runs out of combat")
end

-- --------------------------------------------------------- the memory
do
	memory = 4096
	check(P.Sample() == 4096 and P.peak == 4096, "the memory now, a new peak")
	memory = 3000
	P.Sample()
	check(P.memory == 3000 and P.peak == 4096, "the peak stays")
	combat = true
	memory = 9999
	check(P.Sample() == nil and P.peak == 4096, "not read in combat")
	combat = false
	local update, get = UpdateAddOnMemoryUsage, GetAddOnMemoryUsage
	UpdateAddOnMemoryUsage, GetAddOnMemoryUsage = nil, nil
	check(P.Memory() == nil, "a client without the functions: nothing")
	UpdateAddOnMemoryUsage, GetAddOnMemoryUsage = update, get
	memory = 3000
end

-- --------------------------------------------- the report, the save
do
	ns.SetLanguage("en")
	mock.fire("BAG_UPDATE_DELAYED")
	P.Add("tooltip", 0.5)
	P.Add("tooltip", 1.5)
	local lines = P.Report()
	local text = table.concat(lines, "\n")
	check(has(lines[1], "Azeroth Capital performance"), "the report's title: " .. lines[1])
	check(has(text, "Memory: 2.9 MB now · peak 4.0 MB"), "the memory, now and its peak: " .. text)
	check(has(text, "CPU: not measured") and has(text, "/console scriptProfile 1") and has(text, "costs FPS"), "without profiling: how to turn it on, and its cost")
	check(has(text, "Item tooltip: 2 calls · mean 1.0 ms · worst 1.5 ms"), "the tooltip: count, mean, worst: " .. text)
	check(has(text, "App data file:") and has(text, "Login (PLAYER_LOGIN):"), "the load's measures")
	check(has(text, "PERFORMANCE.md"), "where to read how to measure FPS")
	profile, cpu = "1", 1234.5
	text = table.concat(P.Report(), "\n")
	check(has(text, "CPU: 1235 ms since login") and has(text, "scriptProfile 0"), "with profiling: the CPU, and how to turn it off: " .. text)
	profile = "0"
	-- /ac perf: the report in the terminal or the chat, saved for the app.
	AzerothCapitalDB.perf = nil
	mock.printed = {}
	ns.Command("perf")
	local saved = AzerothCapitalDB.perf
	check(type(saved) == "table" and saved.v == ns.version and saved.mem == 3000 and saved.peak == 4096, "/ac perf saves the figures for the app")
	local byKey = {}
	for _, j in ipairs(saved.jobs) do byKey[j.k] = j end
	check(byKey.tooltip and byKey.tooltip.n == 2 and byKey.tooltip.sum == 2 and byKey.tooltip.max == 1.5, "each measure that ran, as numbers")
	check(byKey.files and byKey.appdata and byKey.login, "the load's too")
	check(type(saved.events) == "table" and #saved.events >= 1 and #saved.events <= 8, "the costliest events, at most eight")
	check(#mock.printed >= 5, "and says it")
	-- At logout, the latest figures.
	AzerothCapitalDB.perf = nil
	mock.fire("PLAYER_LOGOUT")
	check(type(AzerothCapitalDB.perf) == "table" and AzerothCapitalDB.perf.jobs ~= nil, "saved at logout too")
	-- reset
	mock.printed = {}
	ns.Command("perf reset")
	check(P.stats.tooltip.n == 0 and has(mock.printed[1], "reset"), "/ac perf reset: the counts start again")
end

-- ------------------------------------------------------- a scan, timed
do
	local list = {}
	for k = 1, 400 do
		for _ = 1, 3 do list[#list + 1] = { itemID = 5000 + k, count = 5, buyout = (100 + k) * 5 } end
	end
	mock.replicate = list
	local S = ns.Scan
	S.requested, S.atAuctionHouse = nil, true
	assert(S.Start())
	clock.perLook = 0.05
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	local n = 0
	while S.running and n < 5000 do
		frame()
		n = n + 1
	end
	clock.perLook = 0
	S.atAuctionHouse = false
	local s = P.stats
	check(not S.running and AzerothCapitalDB.scan.listings == #list, "the scan ends")
	check(s.scan.n == 1 and s.scan.f >= 2 and s.scan.sum > 0, "the scan's processing: one run over its frames: " .. s.scan.f)
	check(s.history.n >= 1 and s.usual.n == 1 and s.reset.n == 1, "the record after it, the usual prices worked out ahead, the reset detection")
	check(s.scan.fmax <= ns.Scan.BUDGET + 2, "no frame of it past its share by much: " .. s.scan.fmax)
end

-- ------------------------------- the auction house: the facts put off
do
	local deals = {}
	for k = 1, 40 do deals[k] = { i = 7000 + k, n = 1, max = 100, sell = 200, k = 50, name = "Deal " .. k } end
	AzerothCapitalAppData = { version = 3, generated = mock.now, market = "eu/normal/alliance", prices = {}, deals = deals }
	local noted = {}
	local note = ns.NoteItem
	ns.NoteItem = function(id) noted[#noted + 1] = id clock.ms = clock.ms + 0.3 end
	local before = P.stats.facts.n
	mock.fire("AUCTION_HOUSE_SHOW")
	check(#noted == 0 and P.stats.ahopen.n >= 1, "the auction house's opening asks nothing in its own frame")
	frames(60)
	local all = {}
	for _, id in ipairs(noted) do all[id] = true end
	local every = true
	for k = 1, 40 do every = every and all[7000 + k] == true end
	check(every and P.stats.facts.n == before + 1, "the facts pass runs in the frames after: " .. #noted)
	check(P.stats.facts.f > 1 and P.stats.facts.fmax <= P.BUDGET + 8 * 0.3, "a few items a frame: " .. P.stats.facts.f .. " frames")
	ns.NoteItem = note
	mock.fire("AUCTION_HOUSE_CLOSED")
	AzerothCapitalAppData = nil
end

-- ------------------------------------------ the options page, put off
do
	local O = ns.Options
	check(AzerothCapitalOptions ~= nil and not O.filled and P.stats.options.n == 0, "at login the page is registered, its contents wait")
	O.Refresh()
	check(not O.filled, "a setting changed does not build it")
	AzerothCapitalOptions.OnShow(AzerothCapitalOptions)
	check(O.filled and P.stats.options.n == 1 and O.rows.tooltip ~= nil, "shown: built once, timed")
	AzerothCapitalOptions.OnShow(AzerothCapitalOptions)
	check(P.stats.options.n == 1, "and never again")
	local f = AzerothCapitalOptions
	check(f.perf:GetText() == "Addon performance", "Advanced has the performance button: " .. tostring(f.perf:GetText()))
	AzerothCapitalDB.perf = nil
	f.perf:Click()
	check(type(AzerothCapitalDB.perf) == "table", "its click gives the report and saves it")
	local L = O.Layout()
	check(L.height <= 600, "the page still fits the game's options canvas: " .. L.height)
end

-- --------------------------------------------- five hundred recipes known
-- The list of recipes that pay is asked for by every view that shows it:
-- worked out once while nothing moved, and when the bags or the gold move
-- the prices are not asked again. Counted in work, not in time.
do
	local C, G, db, c = ns.CraftQueue, ns.Guard, AzerothCapitalDB, ns.Char()
	local scan, schematics, recipes, professions, base = db.scan, db.schematics, c.recipes, c.professions, C_TradeSkillUI.GetBaseProfessionInfo
	local items = {}
	for i = 1, 700 do
		local id = 50000 + i
		mock.itemInfo[id] = { "Item " .. i, 1, 5, 0, 20, 5, 7, 9, 0 }
		mock.cachedItems[id] = true
		items[id] = { 100 + i, 200, 5, 100 + i, { 100 + i, 100, 110 + i, 100 } }
	end
	db.scan = { at = mock.now - 60, market = ns.Scan.Market(), listings = 1000, items = items }
	db.schematics, c.recipes = {}, {}
	for i = 1, 500 do
		db.schematics[90000 + i] = { name = "Recipe " .. i, prof = i <= 400 and "Alchemy" or "Cooking", out = 50200 + i, min = 1, max = 1,
			r = { { 50001 + i % 200, 2 }, { 50001 + (i * 7) % 200, 1 }, { 50001 + (i * 13) % 200, 1 } } }
		c.recipes[90000 + i] = true
	end
	local open
	C_TradeSkillUI.GetBaseProfessionInfo = function() return open and { professionName = open, skillLevel = 200, maxSkillLevel = 225 } or nil end
	-- (A price worked out reads it once or twice: ns.GetPrice counted.)
	local reads, get = 0, ns.GetPrice
	ns.GetPrice = function(...) reads = reads + 1 return get(...) end
	local values, value = 0, C.Value
	C.Value = function(...) values = values + 1 return value(...) end
	local function work(f) reads, values = 0, 0 local out = f() return out, reads, values end

	ns.Touch()
	local list, r, v = work(C.Recipes)
	check(#list == 500 and v == 500 and r <= 2 * 700, "500 recipes: each valued once, each item priced once: " .. v .. " values, " .. r .. " prices read")
	for k = 2, #list do if list[k - 1].profit < list[k].profit then check(false, "the most profitable first") break end end
	local again
	again, r, v = work(C.Recipes)
	check(again == list and r == 0 and v == 0, "asked again with nothing moved: the same list, no work")
	for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_MONEY", "UNIT_SPELLCAST_SUCCEEDED", "LOOT_CLOSED" }) do
		mock.fire(event, event == "UNIT_SPELLCAST_SUCCEEDED" and "player" or nil)
		again, r, v = work(C.Recipes)
		check(#again == 500 and v == 0 and r == 0, event .. ": nothing held of any recipe changed, none is worked out again: " .. v .. ", " .. r)
	end
	-- What is kept is what working it out now gives, whatever changed.
	local function same(what)
		local bad, n = nil, 0
		for _, x in ipairs(C.Recipes()) do
			local y = value(x.spell)
			n = n + 1
			for _, k in ipairs({ "profit", "cost", "revenue", "outlet", "auction", "merchant", "disenchant", "craftable", "ask", "sold", "source", "depositLoss", "margin", "onlyToday", "sellReagents" }) do
				if x[k] ~= y[k] then bad = bad or (x.spell .. " " .. k .. ": " .. tostring(x[k]) .. " for " .. tostring(y[k])) end
			end
			for i, a in ipairs(y.reagents) do
				local b = x.reagents[i]
				if not b or b.held ~= a.held or b.total ~= a.total then bad = bad or (x.spell .. " reagent " .. i) end
			end
		end
		check(n == 500 and not bad, what .. ": every recipe kept is as worked out now: " .. tostring(bad))
	end
	same("at first")
	local bag, count = mock.containers[1], C_Item.GetItemCount
	C_Item.GetItemCount = function(id)
		local n = 0
		for _, b in pairs(mock.containers) do
			for _, e in ipairs(b) do if e.itemID == id then n = n + (e.stackCount or 1) end end
		end
		return n
	end
	mock.containers[1] = { { itemID = 50002, stackCount = 7 }, { itemID = 50009, stackCount = 20 }, { itemID = 50015, stackCount = 3 } }
	mock.fire("BAG_UPDATE_DELAYED")
	again, r, v = work(C.Recipes)
	check(v > 0 and v < 60, "three reagents looted: only the recipes that take them are worked out again: " .. v)
	same("reagents looted")
	mock.containers[1][2].stackCount = 1
	mock.fire("BAG_UPDATE_DELAYED")
	same("reagents used")
	items[50009] = { 900, 200, 5, 900, { 900, 200 } }
	mock.fire("BAG_UPDATE_DELAYED")
	mock.now = mock.now + 61
	same("a price changed without a word, a minute after")
	db.scan = { at = mock.now - 30, market = ns.Scan.Market(), listings = 1000, items = items }
	same("a new scan")
	G.Remember(50015, { { unit = 5, qty = 500 } }, true)
	same("a search received")
	G.live[50015] = nil
	db.merchants = db.merchants or {}
	local met = db.merchants
	db.merchants = { m = { name = "Merchant", items = { { i = 50002, p = 3, n = 1 } } } }
	ns.Touch()
	same("a merchant sells one of them")
	db.merchants = met
	c.professions = { { name = "Alchemy", rank = 290, max = 300 }, { name = "Enchanting", rank = 250, max = 300 } }
	same("the professions changed")
	c.professions = professions
	mock.containers[1] = bag
	mock.fire("BAG_UPDATE_DELAYED")
	C_Item.GetItemCount = count
	mock.fire("BAG_UPDATE_DELAYED")
	same("the bags as they were")
	-- Worked out ahead, a few a time: then nothing is left to work out.
	ns.Touch()
	local pauses = 0
	C.Warm(function() pauses = pauses + 1 end)
	again, r, v = work(C.Recipes)
	check(pauses >= 100 and v == 0, "prepared a few recipes a frame, the list finds them ready: " .. pauses .. " pauses, " .. v)
	list = C.Recipes()
	-- What moves a price: the price is asked again, and right.
	local id = list[1].out
	local ask = G.Ask(id)
	items[id] = { 40, 200, 5, 40, { 40, 200 } }
	check(G.Ask(id) == 40 and ask ~= 40, "a line of the scan changed: its price follows at once")
	local other = {}
	for k, line in pairs(items) do other[k] = line end
	other[id] = { 90, 200, 5, 90, { 90, 200 } }
	db.scan = { at = mock.now - 30, market = ns.Scan.Market(), listings = 1000, items = other }
	check(G.Ask(id) == 90, "a new scan")
	G.Remember(id, { { unit = 70, qty = 500 } }, true)
	check(G.Ask(id) == 70, "a search received: " .. tostring(G.Ask(id)))
	G.live[id] = nil
	check(G.Ask(id) == 90, "and gone: the scan's again")
	AzerothCapitalAppData = { version = 3, generated = mock.now, market = ns.Scan.Market(), prices = {}, usual = { [id] = 20 }, deals = {} }
	check(G.Ask(id) == 30, "the app's data: held to one and a half times what it usually sells for: " .. tostring(G.Ask(id)))
	AzerothCapitalAppData = nil
	check(G.Ask(id) == 90, "and without them")
	-- The open profession is part of what the list is kept by.
	open = "Cooking"
	local cooking = C.Recipes()
	open = "Alchemy"
	local alchemy = C.Recipes()
	check(#cooking == 100 and #alchemy == 400, "another profession opened: its own recipes at once: " .. #cooking .. ", " .. #alchemy)

	ns.GetPrice, C.Value, C_TradeSkillUI.GetBaseProfessionInfo = get, value, base
	db.scan, db.schematics, c.recipes, c.professions = scan, schematics, recipes, professions
	ns.Touch()
end

io.write(string.format("perf tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
