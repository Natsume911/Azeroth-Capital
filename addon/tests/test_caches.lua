-- Tests of what the addon keeps rather than works out again, and of the
-- events it no longer reads, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_caches.lua
--
-- The windows' checks: no script on the frame while no panel that follows
-- a game window is open; started by a panel placed or shown, stopped when
-- the last one closes (Windows.lua). The vendor plan: a gold change, a
-- check, a reload and the lists shown while prices load only mark it
-- stale; it is worked out when read, and it is the plan an eager search
-- made at that moment gives (budget and bags read when it went stale);
-- a scan's final list planned at once; the capital search's answer the
-- same; the loader's queue in its order, a batch at a time (Vendor.lua).
-- The tooltip: the same tooltip drawing the same item again gets the same
-- lines without working anything out; after every event that moves the
-- stamp, a purchase recorded, the app's data loaded again, a scan, the
-- gold, the language, the bags, a search's answer and the mail it shows
-- what a fresh computation shows, and after a few seconds whatever
-- happened (ns.PATIENCE; the windows after one);
-- the plan, the buy list and what a purchase cost, kept, the same as
-- worked out now (Core.lua, Market.lua, Native.lua, Sets.lua,
-- AuctionQueue.lua). The enchants known and the enchanter flag kept, and
-- dropped by a spell's text, a profession window, a skill line, a recipe
-- list changed, and again once the profession window's capture wrote
-- (Services.lua). The casts: registered for the player alone, another
-- unit's never reaching a handler, also on a client without
-- RegisterUnitEvent (Core.lua).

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
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

-- Two values alike, tables field by field (shared and cyclic ones too).
local function same(a, b, seen)
	if type(a) ~= type(b) then return false end
	if type(a) ~= "table" then return a == b end
	seen = seen or {}
	if seen[a] then return seen[a] == b end
	seen[a] = b
	for k, v in pairs(a) do
		if not same(v, b[k], seen) then return false end
	end
	for k in pairs(b) do
		if a[k] == nil then return false end
	end
	return true
end

-- Timers that wait (as test_vendor.lua): run only when the clock reaches
-- them (whole seconds, as the game's server time).
local timers = {}
C_Timer = { After = function(delay, f) timers[#timers + 1] = { at = mock.now + math.ceil(delay or 0), f = f } end }
local function run(seconds)
	local stop = mock.now + math.ceil(seconds or 0)
	for _ = 1, 100000 do
		local best
		for j, t in ipairs(timers) do
			if t.at <= stop and (not best or t.at < timers[best].at) then best = j end
		end
		if not best then break end
		local t = table.remove(timers, best)
		if t.at > mock.now then mock.now = t.at end
		t.f()
	end
	if stop > mock.now then mock.now = stop end
end

-- The game's clock (seconds, with fractions), moved by hand.
local clock = 5000
function GetTime() return clock end

-- The game's own mail window, closed.
MailFrame = mock.widget()
MailFrame:Hide()

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
run(1)
AzerothCapitalDB.settings.autoScan = false
AzerothCapitalAppData = nil

-- ------------------------------------------------------ the windows' checks

do
	local Wi = ns.Windows
	local ticker = Wi.ticker
	check(ticker ~= nil and rawget(ticker, "OnUpdate") == nil, "after login, no panel open: no script runs every frame")
	-- The mail panel, as test_windows.lua opens it.
	AzerothCapitalDB.settings.autoMail = false
	MailFrame:Show()
	mock.fire("MAIL_SHOW")
	run(1)
	local mail = AzerothCapitalMailPanel
	local tick = rawget(ticker, "OnUpdate")
	check(mail ~= nil and mail:IsShown() and type(tick) == "function", "the mail panel opens beside the mailbox: the checks start")
	tick(ticker, 0.1)
	tick(ticker, 0.15)
	check(mail:IsShown() and rawget(ticker, "OnUpdate") == tick, "while the mailbox is open: the panel stays, the checks go on")
	MailFrame:Hide()
	tick(ticker, 0.25)
	check(not mail:IsShown() and rawget(ticker, "OnUpdate") == nil, "the game's mail window gone: the panel closes and the checks stop")
	-- Open again: they start again; the closing event closes the panel and
	-- the next check stops them.
	MailFrame:Show()
	mock.fire("MAIL_SHOW")
	run(1)
	tick = rawget(ticker, "OnUpdate")
	check(mail:IsShown() and type(tick) == "function", "open again: the checks start again")
	mock.fire("MAIL_CLOSED")
	MailFrame:Hide()
	check(not mail:IsShown() and rawget(ticker, "OnUpdate") ~= nil, "MAIL_CLOSED closes the panel; the checks run once more")
	tick(ticker, 0.25)
	check(rawget(ticker, "OnUpdate") == nil, "and stop: nothing left to watch")
	-- A panel shown some other way: its OnShow starts them.
	local onShow
	local f = CreateFrame("Frame")
	f.HookScript = function(_, script, fn) if script == "OnShow" then onShow = fn end end
	Wi.Attach(f, "cachesTest", "mail")
	f:Hide()
	check(type(onShow) == "function", "a panel that follows a game window is watched for its showing")
	f:Show()
	onShow(f)
	tick = rawget(ticker, "OnUpdate")
	check(type(tick) == "function", "shown without being placed: the checks start")
	f:Hide()
	tick(ticker, 0.25)
	check(rawget(ticker, "OnUpdate") == nil, "hidden: they stop")
	-- A panel of no game window is never checked: it starts nothing.
	local g = CreateFrame("Frame")
	Wi.Attach(g, "cachesFree", nil)
	Wi.Place("cachesFree")
	g:Show()
	check(rawget(ticker, "OnUpdate") == nil, "a panel that follows no game window starts no checks")
	g:Hide()
	Wi.all.cachesTest, Wi.all.cachesFree = nil, nil
end

-- ---------------------------------------------------------- the vendor plan

local V = ns.Vendor
do
	-- A commodity and a piece of gear, both priced by the client.
	mock.itemInfo[91001] = { "Cache Test Ore", 1, 10, 0, 20, 400, 7, 7, 0 }
	mock.itemInfo[91002] = { "Cache Test Blade", 2, 20, 0, 1, 3000, 2, 7, 0 }
	mock.cachedItems[91001], mock.cachedItems[91002] = true, true
	local snap = { at = mock.now - 600, m = ns.Scan.Market(), b = V.Build(), l = {}, cm = { [91001] = 1, [91002] = 0 },
		p = { ["91001|"] = 400, ["91002|"] = 3000 }, s = { ["91001|"] = "live", ["91002|"] = "live" } }
	for k = 1, 30 do
		snap.l[#snap.l + 1] = { 91001, nil, 10 + k, (10 + k) * (200 + k * 5) }
		snap.l[#snap.l + 1] = { 91002, nil, 1, 1500 + k * 40 }
	end
	AzerothCapitalDB.flips = { last = snap, open = {}, log = {}, hold = {}, seen = {} }
	-- Each capital search counted.
	local optimize, searches = V.Optimize, 0
	V.Optimize = function(...)
		searches = searches + 1
		return optimize(...)
	end
	-- The plan a search made now gives (what the addon did at each change).
	local function eager()
		return optimize(V.state.groups, (V.Budget()), V.BagsOn() and V.FreeSlots() or nil, V.StackOf)
	end

	mock.player.money = 40000
	V.Restore()
	check(V.state and #V.state.groups == 2 and searches == 0 and rawget(V.state, "plan") == nil, "the saved opportunities back at login, without a capital search")
	local plan = V.state.plan
	check(searches == 1 and plan ~= nil and same(plan, eager()), "read, the plan is worked out once: the plan of an eager search")
	check(V.state.plan == plan and V.Plan() == plan and searches == 1, "read again: the same plan, no search")

	-- Gold changes anywhere: stale, no search.
	mock.player.money = 25000
	mock.fire("PLAYER_MONEY")
	mock.player.money = 26000
	mock.fire("PLAYER_MONEY")
	run(1)
	check(searches == 1 and rawget(V.state, "plan") == nil and V.state.gold == 26000, "two gold changes: the plan stale, its gold read, no search")
	local want = eager()
	-- Gold that moves without its event was never seen by the debounced
	-- re-plan either: the plan read is the one of the gold read then.
	mock.player.money = 9999999
	plan = V.state.plan
	check(searches == 2 and same(plan, want) and not plan.all, "read: one search, the plan an eager re-plan gave for that gold")
	mock.player.money = 26000
	-- The snapshot for the app says the gold the plan is for.
	V.Snapshot()
	check(AzerothCapitalDB.flips.last.gold == 26000 and AzerothCapitalDB.flips.last.reserve == 0, "the saved snapshot: the gold and the reserve the plan is for")

	-- The options: stale, then the plan of the new choice.
	mock.freeSlots = 1
	V.ToggleBags()
	check(searches == 2 and rawget(V.state, "plan") == nil and V.state.slots == V.FreeSlots(), "bags on: stale, the free slots read")
	check(same(V.state.plan, eager()) and V.state.plan.slots == V.FreeSlots() and searches == 3, "the plan within the free slots, as an eager one")
	V.ToggleBags()
	mock.freeSlots = nil
	V.CycleReserve()
	check(V.ReservePct() == 10 and V.state.reserve == 2600 and same(V.state.plan, eager()), "a reserve of 10%: the same as an eager one")
	for _ = 1, 3 do V.CycleReserve() end
	check(V.ReservePct() == 0, "the reserve back to none")

	-- A check that withdraws a line, and a reload: stale too.
	local before = searches
	V.Rebuild(nil)
	check(searches == before and rawget(V.state, "plan") == nil and same(V.state.plan, eager()) and searches == before + 1, "a rebuild without a scan: stale, then the same plan")

	-- A scan: what is known while prices load is shown without a search;
	-- the scan's final list is planned at once.
	mock.itemInfo[91003] = { "Cache Test Late", 1, 10, 0, 20, 500, 7, 7, 0 }
	mock.loadRequests = {}
	V.BeginScan(ns.Scan.Market())
	V.Collect(1, 91001, 20, 20 * 300)
	V.Collect(2, 91002, 1, 1200)
	V.Collect(3, 91003, 10, 10 * 200)
	V.EndScan(mock.now)
	before = searches
	check(V.state.partial and #V.state.groups == 2 and rawget(V.state, "plan") == nil and searches == before, "a list while prices load: shown, no capital search")
	local partial = V.state.plan
	check(partial ~= nil and searches == before + 1 and same(partial, eager()), "read meanwhile (the Vendor tab open): worked out then, the same plan")
	run(1)
	mock.cachedItems[91003] = true
	mock.fire("GET_ITEM_INFO_RECEIVED", 91003, true)
	run(1)
	check(not V.state.partial and #V.state.groups == 3, "the last price in: the final list")
	check(searches == before + 2 and rawget(V.state, "plan") ~= nil and same(V.state.plan, eager()), "the final list planned at once: one search, the eager plan")
	check(AzerothCapitalDB.flips.last.gold == mock.player.money, "and saved with the gold it was planned with")
	run(5)
	V.Optimize = optimize

	-- The capital search's own answer is the same however it is kept: many
	-- budgets and limits, against the answer of every subset where it is
	-- small enough to try them all.
	local groups = V.Opportunities({
		{ i = 1, n = 7, b = 7 * 60 }, { i = 1, n = 5, b = 5 * 70 }, { i = 2, n = 1, b = 900 }, { i = 2, n = 1, b = 950 },
		{ i = 3, n = 1, b = 400 }, { i = 4, n = 3, b = 3 * 30 }, { i = 5, n = 1, b = 2500 },
	}, function(i) return ({ 100, 1300, 700, 55, 3100 })[i] end, function(i) return i == 1 or i == 4 end)
	local best = {}
	for budget = 0, 4000, 250 do
		local p = V.Optimize(groups, budget, nil, function() return 20 end)
		best[#best + 1] = p.optimal and p.c <= budget and p.p >= 0
	end
	local ok = true
	for _, b in ipairs(best) do ok = ok and b end
	check(ok, "the capital search within every budget: an answer inside it, exact")
	-- Exhaustive check on the lots one by one: the best profit within a budget.
	local lots = {}
	for gi, gg in ipairs(groups) do
		for _, lot in ipairs(gg.lots) do
			if gg.kind == "commodity" then
				for _ = 1, lot.n do lots[#lots + 1] = { c = lot.u, p = gg.vs - lot.u } end
			else
				lots[#lots + 1] = { c = lot.c, p = lot.p, g = gi }
			end
		end
	end
	local exact = true
	for _, budget in ipairs({ 500, 1000, 1777, 2600, 3333 }) do
		-- Units of a commodity level are interchangeable: the best is the
		-- densest that fit, searched over the items' auctions.
		local items, units = {}, {}
		for _, l in ipairs(lots) do if l.g then items[#items + 1] = l else units[#units + 1] = l end end
		table.sort(units, function(a, b) return a.p * b.c > b.p * a.c end)
		local top = 0
		for mask = 0, 2 ^ #items - 1 do
			local c, p, m = 0, 0, mask
			for _, l in ipairs(items) do
				if m % 2 == 1 then c, p = c + l.c, p + l.p end
				m = math.floor(m / 2)
			end
			if c <= budget then
				for _, u in ipairs(units) do
					if c + u.c <= budget then c, p = c + u.c, p + u.p end
				end
				if p > top then top = p end
			end
		end
		local p = V.Optimize(groups, budget, nil, function() return 20 end)
		exact = exact and p.p == top
	end
	check(exact, "the capital search finds the best profit an exhaustive search finds")
	-- Stopped by its step limit: the best found so far, still within the budget.
	local cut = V.Optimize(groups, 1777, nil, function() return 20 end, 3)
	check(cut.optimal == false and cut.c <= 1777 and cut.p > 0, "a search cut short keeps the best it found: " .. cut.p)

	-- The loader's queue: first asked first, `first` ahead of the rest, a
	-- batch at a time.
	mock.loadRequests = {}
	for k = 1, 250 do V.Want(92000 + k) end
	V.Want(93000, true)
	V.Want(92001)
	check(V.Pending() == 251, "251 items asked for, once each: " .. V.Pending())
	run(1)
	check(#mock.loadRequests == V.LOAD_BATCH and mock.loadRequests[1] == 93000 and mock.loadRequests[2] == 92001
		and mock.loadRequests[V.LOAD_BATCH] == 92000 + V.LOAD_BATCH - 1, "one batch, in the order asked, the first ahead: " .. tostring(mock.loadRequests[1]) .. " " .. tostring(mock.loadRequests[2]))
	check(V.Pending() == 251, "the rest still queued: " .. V.Pending())
	-- The answers come: the next batch goes, in order.
	for _, id in ipairs(mock.loadRequests) do mock.fire("GET_ITEM_INFO_RECEIVED", id, false) end
	mock.loadRequests = {}
	run(1)
	check(mock.loadRequests[1] == 92000 + V.LOAD_BATCH, "the next batch from where the first stopped: " .. tostring(mock.loadRequests[1]))
	-- Let them all fail out (two tries each).
	for _ = 1, 20 do
		for _, id in ipairs(mock.loadRequests) do mock.fire("GET_ITEM_INFO_RECEIVED", id, false) end
		mock.loadRequests = {}
		run(1)
	end
	check(V.Pending() == 0, "the queue empties: " .. V.Pending())
end

-- -------------------------------------------------------------- the tooltip

do
	local bags = {}
	W.state(mock, ns, { bags = bags })
	run(1)
	local FB = W.FIREBLOOM
	-- Each block worked out counted (a verdict is asked once a block).
	local verdict, verdicts = ns.Verdict, 0
	ns.Verdict = function(...)
		verdicts = verdicts + 1
		return verdict(...)
	end
	local hook = mock.tooltipHooks[1]
	-- The game's tooltip: one frame, cleared and drawn again.
	local tt = mock.newTooltip()
	local function draw(id, t)
		t = t or tt
		t.lines = {}
		hook(t, { id = id })
		return table.concat(t.lines, "\n")
	end
	-- Worked out from nothing kept: the stamp moved, another tooltip.
	local function fresh(id)
		ns.Touch()
		return draw(id, mock.newTooltip())
	end

	local first = draw(FB)
	check(has(first, "Compra 80"), "the plan's reagent: what to buy: " .. first)
	local n = verdicts
	check(draw(FB) == first and draw(FB) == first and verdicts == n, "drawn again: the same lines, nothing worked out")
	-- What changes without an event or anything the stamp looks at is not
	-- seen within the second: what the events are for.
	bags[FB] = 30
	check(draw(FB) == first and verdicts == n, "the bags changed, no event yet: the lines kept")
	mock.fire("BAG_UPDATE_DELAYED")
	local after = draw(FB)
	check(verdicts == n + 1 and after ~= first and after == fresh(FB), "BAG_UPDATE_DELAYED: worked out again at once, as a fresh computation: " .. after)
	run(1)

	-- Another tooltip, another item: each keeps its own. (Drawn once more
	-- first: the fresh computation above moved the stamp.)
	local other = mock.newTooltip()
	after = draw(FB)
	local oil = draw(W.FIRE_OIL, other)
	n = verdicts
	check(draw(FB) == after and draw(W.FIRE_OIL, other) == oil and verdicts == n, "two tooltips, each drawn again: both kept")
	check(draw(W.FIRE_OIL) == oil and verdicts == n + 1 and draw(FB) == after and verdicts == n + 2, "one tooltip, another item: worked out (one block a tooltip)")

	-- Shift: a block of its own.
	IsShiftKeyDown = function() return true end
	n = verdicts
	local shifted = draw(FB)
	check(verdicts == n + 1 and shifted ~= after and has(shifted, "Oro ") and shifted == fresh(FB), "Shift pressed: the long block, as a fresh one")
	draw(FB)
	n = verdicts
	check(draw(FB) == shifted and verdicts == n, "and kept while Shift is held")

	-- The auction house's answer to a search: what is on sale now.
	mock.commodityResults[FB] = { { unitPrice = 50, quantity = 1000, numOwnerItems = 0 } }
	check(draw(FB) == shifted, "a search's answer not announced yet: kept")
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", FB)
	after = draw(FB)
	check(after ~= shifted and after == fresh(FB), "COMMODITY_SEARCH_RESULTS_UPDATED: the cost at the search's prices, as a fresh computation")
	run(1)
	mock.commodityResults[FB] = nil
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", FB)
	run(1)

	-- A purchase recorded (from any window).
	local before = draw(FB)
	ns.Queue.Record(FB, 20, 2000)
	after = draw(FB)
	check(after ~= before and after == fresh(FB), "a purchase recorded: as a fresh computation")

	-- The gold.
	before = draw(FB)
	mock.player.money = W.KEPT + 5000
	mock.fire("PLAYER_MONEY")
	run(1)
	after = draw(FB)
	check(after ~= before and after == fresh(FB), "gold spent (PLAYER_MONEY): as a fresh computation")
	mock.player.money = W.PLAN_GOLD
	mock.fire("PLAYER_MONEY")
	run(1)

	-- The mailbox: what waits in it.
	before = draw(FB)
	local inbox = mock.mail
	mock.mail = { { money = 0, daysLeft = 20, items = { { itemID = FB, count = 15 } } } }
	mock.fire("MAIL_SHOW")
	mock.fire("MAIL_INBOX_UPDATE")
	run(1)
	after = draw(FB)
	check(after ~= before and after == fresh(FB), "the mailbox read (MAIL_INBOX_UPDATE): as a fresh computation")
	mock.fire("MAIL_CLOSED")
	mock.mail = inbox

	-- A scan finished: the prices.
	before = draw(FB)
	local scan = AzerothCapitalDB.scan
	AzerothCapitalDB.scan = { at = mock.now - 30, market = scan.market, listings = 9, items = { [FB] = { 90, 900, 3, 90, { 90, 900 } } } }
	after = draw(FB)
	check(after ~= before and after == fresh(FB), "a new scan: its prices, as a fresh computation")
	AzerothCapitalDB.scan = scan

	-- The app's data loaded again (/reload after a sync), and changed in place.
	before = draw(FB)
	AzerothCapitalAppData = W.data(mock, { only = true })
	after = draw(FB)
	check(after ~= before and after == fresh(FB), "the app's data loaded again: as a fresh computation")
	before = after
	table.remove(AzerothCapitalAppData.shopping, 1)
	after = draw(FB)
	check(after ~= before and after == fresh(FB), "a list of the app's data changed: as a fresh computation")
	AzerothCapitalAppData = W.data(mock)

	-- The language.
	before = draw(FB)
	ns.SetLanguage("en")
	after = draw(FB)
	check(has(after, "Buy") and after == fresh(FB), "the language: as a fresh computation")
	ns.SetLanguage("it")
	check(draw(FB) == before, "and back")

	-- A few seconds at most, whatever happened: the lines are written again
	-- after one, from the plan and the lists as last kept; those too are
	-- worked out again after ns.PATIENCE.
	before = draw(FB)
	n = verdicts
	bags[FB] = 70
	clock = clock + 0.5
	check(draw(FB) == before and verdicts == n, "half a second later, nothing announced: kept")
	clock = clock + 0.6
	draw(FB)
	check(verdicts == n + 1, "over a second: the lines written again")
	clock = clock + ns.PATIENCE
	after = draw(FB)
	check(after:match("^[^\n]+") == before:match("^[^\n]+") and ns.stale["queue:buy"] ~= nil, "a few seconds later: the last answer, while it is worked out again")
	run(1)
	clock = clock + 1.1
	after = draw(FB)
	check(after ~= before and after == fresh(FB), "and in the next frames' drawing: as a fresh computation, whatever happened")
	check(next(ns.stale) == nil, "nothing left to work out again")
	-- An answer that takes long is told once more while the next one is on
	-- its way: with "still", only when nothing moved since; with true, also
	-- when something did, for a minute at most; for a window never.
	do
		local made = { still = 0, slow = 0 }
		local function work(k) return function() made[k] = made[k] + 1 return made[k] end end
		local still, slow = work("still"), work("slow")
		local function ask() return ns.Patiently(ns.Memo, "test:still", still, "still"), ns.Patiently(ns.Memo, "test:slow", slow, true) end
		local a, b = ask()
		check(a == 1 and b == 1, "nothing kept yet: worked out")
		clock = clock + ns.PATIENCE + 1
		a, b = ask()
		check(a == 1 and b == 1 and made.still == 1 and made.slow == 1, "old, nothing moved: the last answer, at once")
		run(1)
		check(made.still == 2 and made.slow == 2, "worked out again in the next frames")
		a, b = ask()
		check(a == 2 and b == 2, "and told at the next drawing")
		ns.Touch()
		a, b = ask()
		check(a == 3 and b == 2, "something moved: a quantity is worked out at once, the rest told as it was: " .. a .. " " .. b)
		run(1)
		a, b = ask()
		check(b == 3, "and right at the next drawing")
		clock = clock + ns.LATE + 1
		ns.Touch()
		a, b = ask()
		check(b == 4, "over a minute old and something moved: worked out at once")
		clock = clock + 2
		check(ns.Memo("test:slow", slow, true) == 5, "a window never gets an old one")
		-- In a fight nothing is worked out in the next frames.
		local calm = InCombatLockdown
		InCombatLockdown = function() return true end
		clock = clock + ns.PATIENCE + 1
		a, b = ask()
		run(2)
		check(b == 5 and made.slow == 5, "in a fight: the last answer, and no work")
		InCombatLockdown = calm
		ask()
		run(1)
		check(made.slow == 6, "the fight over: worked out again")
	end
	-- A job longer than a second keeps what it prepared, while nothing moves.
	do
		local made = 0
		local function work() made = made + 1 return made end
		local from = ns.Clock()
		ns.Memo("test:held", work)
		clock = clock + 5
		local got
		ns.Holding(from, function() got = ns.Memo("test:held", work) end)
		check(got == 1, "prepared five seconds ago by the same job: good")
		check(not ns.Kept("test:held") and ns.Memo("test:held", work) == 2 and ns.Kept("test:held"), "for the others it is old: worked out again, and good as it is")
		ns.Touch()
		check(not ns.Kept("test:held"), "something moved: not good any more")
		ns.Holding(from, function() got = ns.Memo("test:held", work) end)
		check(got == 3, "nor for the job")
		local errors = #(AzerothCapitalDB.errors or {})
		mock.expectErrors("broken piece")
		ns.Holding(from, function() error("broken piece") end)
		clock = clock + 2
		check(#AzerothCapitalDB.errors == errors + 1 and ns.Memo("test:held", work) == 4, "a piece that fails: recorded, and nothing held after it")
	end
	-- What was worked out for a tooltip from older parts is not for a window.
	do
		local made = 0
		local function work() made = made + 1 return made end
		check(ns.Memo("test:one", work) == 1 and ns.Memo("test:one", work) == 1, "kept while nothing moved")
		clock = clock + 2
		check(ns.Patiently(ns.Memo, "test:one", work) == 1, "a tooltip two seconds later: still good")
		check(ns.Memo("test:one", work) == 2, "a window: worked out again")
		clock = clock + 2
		local inner = ns.Patiently(ns.Memo, "test:two", function() return ns.Memo("test:one", work) end)
		check(inner == 2 and ns.Memo("test:two", function() return ns.Memo("test:one", work) end) == 3, "made for a tooltip from older parts: made again for a window")
		mock.fire("BAG_UPDATE_DELAYED")
		run(1)
		check(ns.Patiently(ns.Memo, "test:one", work) == 4, "the bags moved: made again for a tooltip too")
		-- One made of one made of another: as old as the oldest.
		local truth = 1
		local function inner() return ns.Memo("test:inner", function() return { truth } end)[1] end
		local function mid() return ns.Memo("test:mid", function() return { inner() } end)[1] end
		local function outer() return ns.Memo("test:outer", function() return { mid() } end)[1] end
		ns.Patiently(inner)
		truth = 2 -- (nothing says so)
		clock = clock + ns.PATIENCE - 1
		check(ns.Patiently(mid) == 1, "within the patience: as it was")
		clock = clock + ns.PATIENCE - 1
		check(ns.Patiently(outer) == 2, "past it, however many it went through: as it is")
		local ok, err = pcall(ns.Patiently, function() error("boom", 0) end)
		clock = clock + 2
		check(not ok and err == "boom" and ns.Memo("test:one", work) == 5, "an error inside passes, and the patience ends with it")
	end
	bags[FB] = 30
	mock.fire("BAG_UPDATE_DELAYED")
	run(1)

	-- Every event that moves the stamp: the next drawing is worked out, and
	-- is what a fresh computation shows.
	local ARGS = {
		UNIT_SPELLCAST_SUCCEEDED = { "player", "Cast-3-0-0-0", 0 },
		COMMODITY_SEARCH_RESULTS_UPDATED = { FB }, ITEM_SEARCH_RESULTS_UPDATED = { { itemID = FB } }, ITEM_SEARCH_RESULTS_ADDED = { { itemID = FB } },
		GET_ITEM_INFO_RECEIVED = { FB, true }, ITEM_DATA_LOAD_RESULT = { FB, true }, PLAYER_EQUIPMENT_CHANGED = { 1 },
		AUCTION_HOUSE_PURCHASE_COMPLETED = { 1 }, PLAYER_LEVEL_UP = { mock.player.level },
	}
	local all = true
	for _, event in ipairs(ns.STAMP_EVENTS) do
		draw(FB)
		n = verdicts
		draw(FB)
		local kept = verdicts == n
		mock.fire(event, unpack(ARGS[event] or {}))
		local again = draw(FB)
		local ok = kept and verdicts == n + 1 and again == fresh(FB)
		check(ok, event .. ": the next drawing worked out at once, as a fresh computation")
		all = all and ok
		run(1)
	end
	check(all and #ns.STAMP_EVENTS >= 30, "every event of the stamp checked: " .. #ns.STAMP_EVENTS)
	IsShiftKeyDown = function() return false end
	ns.Verdict = verdict

	-- Of those, the ones that say only what is held move no other stamp.
	for _, event in ipairs(ns.STAMP_EVENTS) do
		local held, wide = ns.Stamp(), ns.WideStamp()
		mock.fire(event, unpack(ARGS[event] or {}))
		check(ns.Stamp() > held and (ns.WideStamp() > wide) == not ns.HELD_EVENTS[event], event .. ": " .. (ns.HELD_EVENTS[event] and "only what is held moved" or "more than what is held may have moved"))
	end

	-- A piece of work (ns.Steady): the state is looked at once, a list asked
	-- twice worked out once, apart for the house asked for, and again when
	-- the addon says something moved; nothing of it is left after, also when
	-- it fails.
	do
		local built = 0
		local function list() built = built + 1 return { built } end
		check(ns.Once("t", list)[1] == 1 and ns.Once("t", list)[1] == 2, "outside a piece of work: worked out each time")
		local a, b, c, d, e = ns.Steady(function(x)
			local one, two = ns.Once("t", list)[1], ns.Once("t", list)[1]
			local there = ns.AtHouse("neutral", ns.Once, "t", list)[1]
			local inner = ns.Steady(ns.Once, "t", list)[1]
			ns.Touch()
			return x, one == two and one, there, inner, ns.Once("t", list)[1]
		end, "given")
		check(a == "given" and b == 3 and c == 4 and d == 3 and e == 5, "inside: once, once for the other house, the same deeper in, again after ns.Touch: " .. table.concat({ tostring(a), tostring(b), tostring(c), tostring(d), tostring(e) }, " "))
		check(ns.Pass() == nil, "nothing left after it")
		local ok, err = pcall(ns.Steady, function() ns.Steady(error, "inside", 0) end)
		check(not ok and err == "inside" and ns.Pass() == nil, "an error comes out as it was, and nothing is left: " .. tostring(err))
		-- (The gold looked at again after it, though no event said so.)
		local s = ns.Stamp()
		mock.player.money = mock.player.money + 1
		check(ns.Steady(ns.Stamp) == s + 1, "a change nobody announced is seen at the start of the next")
		mock.player.money = mock.player.money - 1
		-- The character, the house and the prices' stamp, inside and out.
		local G = ns.Guard
		local m, p, ch = ns.Scan.Market(), ns.PriceStamp(), ns.Char()
		ns.Steady(function()
			check(ns.Scan.Market() == m and ns.Scan.Market() == m and ns.PriceStamp() == p and ns.PriceStamp() == p and ns.Char() == ch and ns.Char() == ch, "the same character, house and prices inside")
			local other = ns.AtHouse("neutral", ns.Scan.Market)
			check(other ~= m and other:match("neutral$") ~= nil and ns.Scan.Market() == m, "the other house asked for inside, and back: " .. tostring(other))
			local there = ns.AtHouse("neutral", ns.PriceStamp)
			check(there ~= p and ns.PriceStamp() ~= there, "each house its own stamp of the prices")
			local before = ns.PriceStamp()
			G.Remember(FB, { { unit = 5, qty = 500 } }, true)
			check(ns.PriceStamp() ~= before, "a search received inside moves it")
			G.live[FB] = nil
		end)
	end

	-- The plan, the buy list and the ledger kept are the ones worked out now.
	local S, Q = ns.Sets, ns.Queue
	local r = S.Current()
	check(S.Current() == r and same(r, S.Compute()), "the plan kept: the plan worked out now")
	check(same(Q.KeptBuyList(), (Q.BuyList())) and same(Q.KeptLedger(), Q.Ledger()), "the buy list and the ledger kept: the ones worked out now")
	mock.fire("PLAYER_MONEY")
	check(S.Current() ~= r and same(S.Current(), S.Compute()), "PLAYER_MONEY: a new one, the same as worked out now")
	r = S.Current()
	clock = clock + 2
	check(S.Current() ~= r, "two seconds later: worked out again")
	-- What waits in the mailbox: the mail as last read and what was bought since.
	local c = ns.Char()
	c.seen.mail = mock.now - 60
	c.mail = { { i = FB, n = 4 } }
	check(S.Holdings()(FB) == 30 + 4 + 20, "held: the bags, the mail, the purchase since: " .. S.Holdings()(FB))
	c.mail = nil
	check(S.Holdings()(FB) == 30 + 20 and S.Holdings(true)(FB) == 30 + 20, "the mail gone: " .. S.Holdings()(FB))

	-- What a purchase cost (ns.Paid): the same as reading the whole record.
	local function paid(itemID, held)
		local d = ns.AppData()
		local basis = d and (tonumber(d.basis) or tonumber(d.generated)) or 0
		local units, cost = 0, 0
		local log = Q.Log().log
		for k = #log, 1, -1 do
			if units >= held then break end
			local e = log[k]
			local m, spent = tonumber(e.n) or 0, tonumber(e.s) or 0
			if m > 0 and spent > 0 and e.i == itemID and (tonumber(e.at) or 0) > basis and (not e.c or e.c == mock.player.guid) then
				local take = math.min(m, held - units)
				units, cost = units + take, cost + take * spent / m
			end
		end
		if units <= 0 then return nil end
		return { units = units, unit = math.floor(cost / units + 0.5), total = math.floor(cost + 0.5), held = held, made = 0 }
	end
	local log = Q.Log().log
	for k = 1, 40 do
		log[#log + 1] = { at = mock.now - 3000 + k * 10, c = (k % 7 == 0) and "Player-1-OTHER" or mock.player.guid, i = 70000 + k % 4, n = 1 + k % 5, s = 100 * k }
	end
	local alike = true
	for item = 70000, 70003 do
		for _, held in ipairs({ 1, 3, 7, 15, 60 }) do
			alike = alike and same(ns.Paid(item, held), paid(item, held))
		end
	end
	check(alike and ns.Paid(70001, 3) ~= nil, "what the units held cost, read by item: the same as from the whole record")
end

-- ------------------------------------------------------- the enchants known

do
	local S = ns.Services
	local D = ns.Disenchant
	-- An enchanter (the game's skill line 333).
	local professions = function() return 1 end
	GetProfessions = professions
	function GetProfessionInfo(i)
		if i == 1 then return "Incantamento", 1, 250, 300, 0, 0, 333 end
	end
	local c = ns.Char()
	AzerothCapitalDB.effects = {
		[7867] = { name = "Enchant Boots - Minor Agility", prof = "Enchanting", r = { { 10940, 6 } } },
		[13637] = { name = "Enchant Boots - Lesser Agility", prof = "Enchanting", r = { { 11083, 2 } } },
		[13501] = { name = "Enchant Bracer - Lesser Stamina", prof = "Enchanting", r = { { 11083, 2 } } },
		[2330] = { name = "Elixir of Minor Health", prof = "Alchemy", r = {} },
	}
	mock.spellText[7867] = "Permanently enchant boots to increase Agility by 1."
	mock.spellText[13637] = "Permanently enchant boots to increase Agility by 3."
	mock.spellText[13501] = nil
	c.recipes = { [7867] = true, [13637] = true, [13501] = true, [2330] = true }
	local function spells(list)
		local out = {}
		for _, r in ipairs(list) do out[#out + 1] = r.spell end
		return table.concat(out, ",")
	end
	-- Worked out from nothing kept.
	local function fresh()
		S.ForgetKnown()
		return S.Known()
	end
	local function recipe(list, spell)
		for _, r in ipairs(list) do if r.spell == spell then return r end end
	end

	local k1 = S.Known()
	check(spells(k1) == "7867,13501,13637" and S.Known() == k1 and S.Enchanter(), "the enchants known, kept: asked again, the same list")
	check(recipe(k1, 13501).desc == false and recipe(k1, 13501).bonus == nil, "a recipe whose text the client has not given: read without it")
	check(S.Recipe(13501) == recipe(k1, 13501), "and kept too")
	-- Its text comes: SPELL_TEXT_UPDATE (for any spell: the client loads several at once).
	mock.spellText[13501] = "Permanently enchant bracers to increase Stamina by 3."
	check(S.Known() == k1 and S.Recipe(13501).desc == false, "the text there, not announced yet: kept")
	mock.fire("SPELL_TEXT_UPDATE", 7867)
	local k2 = S.Known()
	check(k2 ~= k1 and recipe(k2, 13501).desc == true and recipe(k2, 13501).bonus == 3 and same(k2, fresh()), "SPELL_TEXT_UPDATE: read again, as a fresh computation")

	-- A recipe gone from the list (whatever took it off): seen at once.
	k2 = S.Known()
	c.recipes[13637] = nil
	local k3 = S.Known()
	check(k3 ~= k2 and spells(k3) == "7867,13501" and same(k3, fresh()), "a recipe less: seen at once, as a fresh computation")
	c.recipes[13637] = true
	check(spells(S.Known()) == "7867,13501,13637", "and back")

	-- The catalogue learns what a known recipe is (the profession window
	-- read it): the list does not change size, the events say it.
	c.recipes[20023] = true
	k3 = S.Known()
	check(spells(k3) == "7867,13501,13637", "a recipe known, not in the catalogue yet: not an enchant known")
	AzerothCapitalDB.effects[20023] = { name = "Enchant Boots - Greater Agility", prof = "Enchanting", r = { { 11176, 8 } } }
	mock.spellText[20023] = "Permanently enchant boots to increase Agility by 7."
	check(S.Known() == k3, "written in the catalogue, nothing announced: kept")
	mock.fire("TRADE_SKILL_CLOSE")
	local k4 = S.Known()
	check(spells(k4) == "7867,13501,13637,20023" and same(k4, fresh()), "TRADE_SKILL_CLOSE: read again, as a fresh computation")
	-- The window's capture writes a moment after its event: read again then too.
	c.recipes[20020] = true
	mock.fire("LEARNED_SPELL_IN_TAB")
	local k5 = S.Known()
	AzerothCapitalDB.effects[20020] = { name = "Enchant Boots - Greater Stamina", prof = "Enchanting", r = { { 11176, 10 } } }
	mock.spellText[20020] = "Permanently enchant boots to increase Stamina by 7."
	check(S.Known() == k5 and not recipe(k5, 20020), "written after the event: kept for the moment")
	run(3)
	local k6 = S.Known()
	check(k6 ~= k5 and recipe(k6, 20020) ~= nil and same(k6, fresh()), "once the capture's wait is over: read again, as a fresh computation")

	-- The enchanter flag: kept with the list.
	c.recipes = { [2330] = true }
	check(#S.Known() == 0 and S.Enchanter() and D.Rank() == 250, "no enchant known, the profession: an enchanter")
	GetProfessions = function() return nil end
	check(S.Enchanter(), "the profession left, not announced yet: kept")
	mock.fire("SKILL_LINES_CHANGED")
	check(not S.Enchanter(), "SKILL_LINES_CHANGED: no longer an enchanter")
	S.ForgetKnown()
	check(not S.Enchanter(), "as a fresh computation")
	-- The chat: a message that cannot be an advert, for a character without
	-- Enchanting, reads nothing.
	local read = S.Read
	local reads = 0
	S.Read = function(...)
		reads = reads + 1
		return read(...)
	end
	function IsResting() return true end
	mock.chat("CHAT_MSG_CHANNEL", "LFM BRD need tank", "Someone-Realm", { channel = 2, index = 2, base = "Trade" })
	check(reads == 0, "not an enchanter, no advert: the message is not read")
	mock.chat("CHAT_MSG_CHANNEL", "WTS enchants, your mats", "Seller-Realm", { channel = 2, index = 2, base = "Trade" })
	check(reads == 1, "an advert is read (for the buyer's tab)")
	GetProfessions = professions
	c.recipes = { [7867] = true, [13637] = true, [13501] = true, [20023] = true, [20020] = true }
	mock.fire("SKILL_LINES_CHANGED")
	run(3)
	mock.chat("CHAT_MSG_CHANNEL", "LF enchanter +7 agi boots", "Buyer-Realm", { channel = 2, index = 2, base = "Trade" })
	check(reads == 2 and S.Enchanter() and #S.Known() == 5, "an enchanter again: a request is read")
	S.Read = read
	IsResting = nil
end

-- ------------------------------------------------------------------ the casts

do
	local f = ns.frame
	local units = rawget(f, "units")
	local alone = true
	for event in pairs(ns.PLAYER_ONLY) do
		local only = units and units[event]
		local n = 0
		for _ in pairs(only or {}) do n = n + 1 end
		alone = alone and f.registered[event] == true and only ~= nil and only.player == true and n == 1
	end
	check(alone, "the casts registered for the player alone")
	local seen = {}
	ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit) seen[#seen + 1] = unit end)
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "nameplate7", "Cast-1", 133)
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "raid12", "Cast-2", 133)
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-3", 133)
	check(#seen == 1 and seen[1] == "player", "another unit's cast never comes; the player's does")
	-- A client that hands every unit's cast over: they stop before any handler.
	local script = rawget(f, "OnEvent")
	script(f, "UNIT_SPELLCAST_SUCCEEDED", "target", "Cast-4", 133)
	script(f, "UNIT_SPELLCAST_START", "party1", "Cast-5", 133)
	check(#seen == 1, "handed over anyway: no handler runs")
	-- A unit the client keeps secret goes on: the handlers leave it alone.
	local SECRET = {}
	issecretvalue = function(v) return v == SECRET end
	script(f, "UNIT_SPELLCAST_SUCCEEDED", SECRET, "Cast-6", 133)
	check(#seen == 2 and seen[2] == SECRET, "a secret unit reaches the handlers")
	issecretvalue = nil
	-- The player's craft still counts (Crafting.lua), another's does not.
	AzerothCapitalDB.schematics[555001] = { out = 555002, n = 1, r = {}, prof = "Alchemy", name = "Test Craft" }
	AzerothCapitalDB.produced = {}
	script(f, "UNIT_SPELLCAST_SUCCEEDED", "target", "Cast-7", 555001)
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "Cast-8", 555001)
	local produced = AzerothCapitalDB.produced
	check(#produced == 1 and produced[1].s == 555001 and produced[1].n == 1, "the player's craft counted once")

	-- What is read a moment after its event (the profession's recipes, the
	-- auctions, the gear) moves the stamp again when it says something new.
	mock.fire("TRADE_SKILL_SHOW")
	run(2)
	local s = ns.Stamp()
	ns.CaptureRecipes()
	check(ns.Stamp() == s, "the same recipes read again: nothing moves")
	local c = ns.Char()
	c.recipes[3170] = nil
	s = ns.Stamp()
	ns.CaptureRecipes()
	check(c.recipes[3170] and ns.Stamp() ~= s, "a recipe read after the window's event: the stamp moves")
	c.cooldowns = nil
	s = ns.Stamp()
	ns.CaptureRecipes()
	check(c.cooldowns and c.cooldowns[3170] and ns.Stamp() ~= s, "a cooldown that starts: it moves")
	s = ns.Stamp()
	ns.CaptureEquipment()
	check(ns.Stamp() ~= s, "the gear: it moves")

	-- A client without RegisterUnitEvent: registered for every unit, the
	-- others' dropped before the handlers. (A second copy of the events,
	-- with no saved data of its own.)
	local create = CreateFrame
	CreateFrame = function(...)
		local frame = create(...)
		frame.RegisterUnitEvent = false
		return frame
	end
	local ns2 = {}
	assert(loadfile("../AzerothCapital/Core.lua"))("AzerothCapital", ns2)
	CreateFrame = create
	local got = {}
	ns2.On("UNIT_SPELLCAST_FAILED", function(_, unit) got[#got + 1] = unit end)
	local units2 = rawget(ns2.frame, "units")
	check(ns2.frame.registered.UNIT_SPELLCAST_FAILED == true and not (units2 and units2.UNIT_SPELLCAST_FAILED), "without RegisterUnitEvent: registered for every unit")
	mock.fire("UNIT_SPELLCAST_FAILED", "nameplate3", "Cast-9", 133)
	mock.fire("UNIT_SPELLCAST_FAILED", "player", "Cast-10", 133)
	check(#got == 1 and got[1] == "player", "and another unit's cast still reaches no handler")
end

io.write(string.format("cache tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
