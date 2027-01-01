-- Azeroth Capital — what the addon costs, measured: /ac perf.
--
-- The first file the game loads (before the app's data), so it can time
-- the rest. Measured, never estimated:
--   * the addon's memory (UpdateAddOnMemoryUsage, GetAddOnMemoryUsage),
--     now and its peak since login, sampled after the login's work, after
--     each scan, every ten minutes out of combat and when asked;
--   * the time of its heavy work on the game's profiling clock
--     (debugprofilestop): the files and the app's data at load, the login,
--     the scan's processing, the record of prices after it, the reset
--     detection, the facts pass, the item tooltip (count, mean, worst),
--     the auction house's opening, Today and the next-step bar drawn,
--     and the work put off at login;
--   * the processor time the game counts for it (GetAddOnCPUUsage), only
--     while the scriptProfile setting is on: it costs frames per second,
--     so the report says how to turn it on and off and the addon never
--     does.
--
-- Cheap by design: each measure is a fixed record of counters (count,
-- total, worst, last, frames, worst frame) made once when the file loads;
-- a call adds numbers to it, never a table nor a string. The report is
-- built only when asked (/ac perf, the options' button) and saved in
-- `db.perf` (also at logout) for the app's diagnostics.
--
-- It also holds the queue of work put off (ns.Later): jobs run one after
-- the other a few milliseconds a frame, so the login and the auction
-- house's opening do not do it all in their own frame.

local _, ns = ...
local P = {}
ns.Perf = P

-- The game's profiling clock in milliseconds; the processor's elsewhere
-- (the tests).
local function clock()
	if debugprofilestop then return debugprofilestop() end
	return os.clock() * 1000
end
P.Clock = clock

-- The first file's first line: the files' load is timed from here.
P.filesStart = clock()

-- ------------------------------------------------------------ records

-- What each measure is, in the report's order: { key, it, en, kind }.
-- kind: "load" (one at load), "job" (runs, each over one or more frames),
-- "call" (a call each time: count, mean, worst).
P.KEYS = {
	{ "files", "File dell'addon", "Addon files", "load" },
	{ "appdata", "File dei dati dell'app", "App data file", "load" },
	{ "savedvars", "File dei dati salvati", "Saved data file", "load" },
	{ "loaded", "Dati salvati preparati (ADDON_LOADED)", "Saved data set up (ADDON_LOADED)", "load" },
	{ "login", "Accesso (PLAYER_LOGIN)", "Login (PLAYER_LOGIN)", "load" },
	{ "later", "Lavoro rimandato ai frame seguenti", "Work put off to the next frames", "job" },
	{ "capture", "Borse, equipaggiamento e valute all'accesso", "Bags, gear and currencies at login", "job" },
	{ "selftest", "Autodiagnosi silenziosa", "Quiet self-test", "job" },
	{ "check", "Controllo completo", "Full check", "job" },
	{ "mapart", "Mappe delle zone", "Zone maps", "job" },
	{ "pack", "Prezzi di partenza letti", "Starting prices read", "job" },
	{ "facts", "Cosa dice il gioco degli oggetti dell'app", "What the game says of the app's items", "job" },
	{ "options", "Pagina delle opzioni (al primo uso)", "Options page (on first use)", "job" },
	{ "ahopen", "Apertura della casa d'aste", "Auction house opening", "call" },
	{ "scan", "Elaborazione della scansione", "Scan processing", "job" },
	{ "history", "Storico e prezzi abituali dopo una scansione", "History and usual prices after a scan", "job" },
	{ "usual", "Prezzi abituali e affari calcolati in anticipo", "Usual prices and bargains worked out ahead", "job" },
	{ "reset", "Rilevamento del reset del mercato", "Market reset detection", "job" },
	{ "tooltip", "Tooltip degli oggetti", "Item tooltip", "call" },
	{ "today", "Oggi e la barra del prossimo passo, disegnati", "Today and the next-step bar, drawn", "call" },
	{ "goal", "Probabilità dell'obiettivo", "The goal's odds", "job" },
}

local stats = {}
P.stats = stats
local function record()
	return { n = 0, sum = 0, max = 0, last = 0, f = 0, fmax = 0, cur = 0 }
end
for _, k in ipairs(P.KEYS) do stats[k[1]] = record() end

-- The game read the app's data file (PerfMark.lua, the file after it).
function P.AppDataLoaded()
	if P.appdataStart then P.Add("appdata", clock() - P.appdataStart) end
end

-- The last file of the addon is loaded (Commands.lua): the files' time,
-- less the app's data; the game reads the saved data next, before
-- ADDON_LOADED (Core.lua's dispatcher times it from here).
function P.FilesLoaded()
	local t = clock()
	P.filesEnd = t
	local app = stats.appdata.n > 0 and stats.appdata.last or 0
	P.Add("files", t - P.filesStart - app)
end

-- The time the handlers of each event took, by event (Core.lua's
-- dispatcher): made once per event registered.
local events = {}
P.events = events
function P.EventRecord(event)
	local r = events[event]
	if not r then
		r = record()
		events[event] = r
	end
	return r
end

-- One measure done in one go (`ms`): a run of one frame. A negative time
-- (another addon restarted the clock) is dropped.
function P.Add(key, ms)
	local s = stats[key]
	if not s or type(ms) ~= "number" or ms < 0 then return end
	s.n, s.sum, s.last, s.f = s.n + 1, s.sum + ms, ms, s.f + 1
	if ms > s.max then s.max = ms end
	if ms > s.fmax then s.fmax = ms end
end

-- A frame's share of a run spread over frames, then the run's end.
function P.Slice(key, ms, piece)
	local s = stats[key]
	if not s or type(ms) ~= "number" or ms < 0 then return end
	s.cur, s.f = s.cur + ms, s.f + 1
	if ms > s.fmax then s.fmax, s.piece = ms, piece end
end
function P.Done(key)
	local s = stats[key]
	if not s then return end
	local ms = s.cur
	s.n, s.sum, s.last, s.cur = s.n + 1, s.sum + ms, ms, 0
	if ms > s.max then s.max = ms end
end

-- Every counter back to zero (/ac perf reset): what comes next is
-- measured alone. The load's figures stay: they happen once.
function P.Reset()
	for _, k in ipairs(P.KEYS) do
		if k[4] ~= "load" then
			local s = stats[k[1]]
			s.n, s.sum, s.max, s.last, s.f, s.fmax, s.cur, s.piece = 0, 0, 0, 0, 0, 0, 0, nil
		end
	end
	for _, r in pairs(events) do r.n, r.sum, r.max, r.last, r.f, r.fmax, r.cur = 0, 0, 0, 0, 0, 0, 0 end
	local still = ns.tooltipStill
	if still then still.n, still.changed, still.item = 0, 0, nil end
	ns.itemRequests = 0
	P.peak = P.memory
	P.resetAt = ns.Now and ns.Now() or nil
end

-- ------------------------------------------------------------- memory

-- The addon's memory in KB, read now (nil where the client has no such
-- function). The client walks every addon's memory to update it: it is
-- read only at the moments listed above, never on a timer in combat.
function P.Memory()
	local update = UpdateAddOnMemoryUsage or (C_AddOns and C_AddOns.UpdateAddOnMemoryUsage)
	local get = GetAddOnMemoryUsage or (C_AddOns and C_AddOns.GetAddOnMemoryUsage)
	if type(update) ~= "function" or type(get) ~= "function" then return nil end
	if not pcall(update) then return nil end
	local ok, kb = pcall(get, ns.name or "AzerothCapital")
	kb = ok and tonumber(kb) or nil
	if not kb then return nil end
	P.memory = kb
	if not P.peak or kb > P.peak then P.peak = kb end
	P.samples = (P.samples or 0) + 1
	return kb
end

-- A sample at one of those moments, out of combat only.
function P.Sample()
	if ns.InCombat and ns.InCombat() then return nil end
	return P.Memory()
end

-- -------------------------------------------------------------- CPU

-- Whether the game counts each addon's processor time (the scriptProfile
-- setting, read at the last /reload: on, it costs frames per second).
function P.Profiling()
	local get = (C_CVar and C_CVar.GetCVar) or GetCVar
	if type(get) ~= "function" then return false end
	local ok, v = pcall(get, "scriptProfile")
	return ok and (v == "1" or v == 1 or v == true) or false
end

-- The addon's processor time since login in ms, while profiling.
function P.CPU()
	if not P.Profiling() then return nil end
	local update = UpdateAddOnCPUUsage or (C_AddOns and C_AddOns.UpdateAddOnCPUUsage)
	local get = GetAddOnCPUUsage or (C_AddOns and C_AddOns.GetAddOnCPUUsage)
	if type(update) ~= "function" or type(get) ~= "function" then return nil end
	if not pcall(update) then return nil end
	local ok, ms = pcall(get, ns.name or "AzerothCapital")
	return ok and tonumber(ms) or nil
end

-- ------------------------------------------------------- work put off

-- Milliseconds of a frame the work put off may use: a frame at 60 fps
-- lasts about 16, and the game and the other addons need the rest. And what
-- the player waits for looking at it (a page just opened) may use.
P.BUDGET, P.RUSH = 2, 12

-- Two queues, each with its keys and jobs side by side from `head` to
-- `tail` and the job under way (`job`, `key`; `piece`: what it is at, in a
-- word). What the player waits for goes first: the other queue's job waits
-- where it is until that is done.
local function queue() return { keys = {}, runs = {}, head = 1, tail = 0 } end
local calm, rush = queue(), queue()
local now -- the queue whose job runs in this frame
local began, deadline = 0, 0
local peak, peakOf -- the heaviest frame since it was last asked (P.Peak)
local ticking, again, inTick = false, false, false

-- Inside a job: waits for the next frame once this frame's share is used
-- (or at once, `fresh`; what the player waits for uses its whole share
-- first, unless the server is waited for too: "next"). Another addon may restart the clock: a clock gone back counts as
-- the share used. `piece`: a word for the work that comes next, kept with
-- the heaviest frame (which piece it was).
local function pause(fresh, piece)
	local q = now
	if not (q and q.job) then return end
	local t = clock()
	if fresh == "next" or (fresh and q == calm) or t >= deadline or t < began then coroutine.yield() end
	if piece then q.piece = piece end
end
P.Pause = pause

local function waits(q) return q.job ~= nil or q.head <= q.tail end
local function pending() return waits(rush) or waits(calm) end

local tick
local function schedule(delay)
	if ticking then return end
	ticking = true
	if C_Timer and C_Timer.After then
		C_Timer.After(delay or 0, function() ticking = false tick() end)
	else
		ticking = false
		tick()
	end
end

-- One frame of the queue: jobs resumed until the frame's share is used.
-- A job's error is recorded and ends that job alone. With timers that run
-- at once (the tests) the frames follow each other in a loop, not nested.
function tick()
	if inTick then
		again = true
		return
	end
	if ns.InCombat and ns.InCombat() then
		-- Nothing heavy in combat: looked at again in a second.
		schedule(1)
		return
	end
	inTick = true
	repeat
		again = false
		local q = waits(rush) and rush or calm
		now = q
		began = clock()
		deadline = began + (q == rush and P.RUSH or P.BUDGET)
		while true do
			if not q.job then
				if q.head > q.tail then break end
				q.key, q.job = q.keys[q.head], coroutine.create(q.runs[q.head])
				q.keys[q.head], q.runs[q.head] = nil, nil
				q.head = q.head + 1
			end
			local t = clock()
			local ok, err = coroutine.resume(q.job, pause)
			local ms = clock() - t
			P.Slice(q.key, ms, q.piece)
			P.Slice("later", ms, q.piece or q.key)
			if ms > (peak or 0) then peak, peakOf = ms, q.piece or q.key end
			if not ok or coroutine.status(q.job) == "dead" then
				if not ok and ns.RecordError then ns.RecordError(err) end
				P.Done(q.key)
				q.job, q.key, q.piece = nil, nil, nil
				if q.head > q.tail then
					q.head, q.tail = 1, 0
					if not pending() then
						P.Done("later")
						-- The login's work done: a memory sample.
						P.Sample()
					end
				end
			end
			local t2 = clock()
			if q.job or t2 >= deadline or t2 < began then break end
		end
		now = nil
		if pending() then schedule(0) end
	until not again
	inTick = false
end

-- Puts `run(pause)` off to the next frames: it runs after the jobs before
-- it, a few milliseconds a frame (P.BUDGET), and may call pause() between
-- two pieces of its work to wait for the next frame. `key`: the measure
-- it counts under (P.KEYS). `first`: the player waits for it looking at
-- where it goes: before all others, and more of each frame (P.RUSH).
-- Without timers it runs at once.
function ns.Later(key, run, first)
	local q = first and rush or calm
	q.tail = q.tail + 1
	q.keys[q.tail], q.runs[q.tail] = key, run
	schedule(0)
end

-- A part of a job that may fail without ending it: `fn(pause)` on a
-- coroutine of its own (Lua 5.1 lets no job wait inside a protected call),
-- its error recorded. Whether it came to its end.
function ns.Apart(fn, wait)
	local part = coroutine.create(fn)
	local ok, err = coroutine.resume(part, wait)
	while ok and coroutine.status(part) ~= "dead" do
		coroutine.yield()
		ok, err = coroutine.resume(part)
	end
	if not ok and ns.RecordError then ns.RecordError(err) end
	return ok
end

-- Whether work put off is still waiting.
function P.Busy() return pending() end

-- The heaviest frame of the work put off since it was last asked, and what
-- it was at; nil when there was none.
function P.Peak()
	local ms, piece = peak, peakOf
	peak, peakOf = nil, nil
	return ms, piece
end

-- ------------------------------------------------------------ report

local function round(v) return math.floor((tonumber(v) or 0) * 100 + 0.5) / 100 end

local function ms(v)
	v = tonumber(v) or 0
	if v >= 100 then return string.format("%d ms", math.floor(v + 0.5)) end
	if v >= 1 then return string.format("%.1f ms", v) end
	return string.format("%.2f ms", v)
end

local function mb(kb)
	return string.format("%.1f MB", (tonumber(kb) or 0) / 1024)
end

local function T(it, en) return ns.T and ns.T(it, en) or en end

local function label(k) return T(k[2], k[3]) end

-- One measure in words, nil when it never ran.
local function said(k)
	local s = stats[k[1]]
	if not s or s.n == 0 then return nil end
	if k[4] == "load" then return ms(s.last) end
	if k[4] == "call" then
		return string.format(T("%d volte · media %s · peggiore %s", "%d calls · mean %s · worst %s"), s.n, ms(s.sum / s.n), ms(s.max))
	end
	local text = s.n == 1 and ms(s.sum) or string.format(T("%d volte · %s in tutto · l'ultima %s", "%d runs · %s in all · last %s"), s.n, ms(s.sum), ms(s.last))
	if s.f > s.n then
		text = text .. string.format(T(" · in %d frame, il peggiore %s", " · over %d frames, worst frame %s"), s.f, ms(s.fmax)) .. (s.piece and (" (" .. s.piece .. ")") or "")
	end
	return text
end

-- The events whose handlers took the most time, most first (at most `n`).
local function topEvents(n)
	local list = {}
	for name, r in pairs(events) do
		if r.n > 0 then list[#list + 1] = name end
	end
	table.sort(list, function(a, b)
		if events[a].sum ~= events[b].sum then return events[a].sum > events[b].sum end
		return a < b
	end)
	for i = #list, n + 1, -1 do list[i] = nil end
	return list
end

-- The minutes since login (or since the counters were reset).
local function minutes()
	local from = P.resetAt or P.loginAt
	if not (from and ns.Now) then return nil end
	return math.max(0, math.floor((ns.Now() - from) / 60))
end

-- The report as lines, for the chat or the terminal (one heading line,
-- then «name: figures» lines).
function P.Report()
	P.Sample()
	local out = {}
	local m = minutes()
	out[#out + 1] = string.format(T("Prestazioni di Azeroth Capital %s%s", "Azeroth Capital performance %s%s"), tostring(ns.version or ""),
		m and string.format(T(" · %d min dall'%s", " · %d min since %s"), m, P.resetAt and T("azzeramento", "reset") or T("accesso", "login")) or "")
	if P.memory then
		out[#out + 1] = string.format(T("Memoria: %s ora · picco %s (letta dopo l'accesso, dopo ogni scansione, ogni 10 minuti fuori dal combattimento e adesso)",
			"Memory: %s now · peak %s (read after login, after each scan, every 10 minutes out of combat and now)"), mb(P.memory), mb(P.peak))
	else
		out[#out + 1] = T("Memoria: questo client non la dice.", "Memory: this client does not tell it.")
	end
	local cpu = P.CPU()
	if cpu then
		out[#out + 1] = string.format(T("Processore: %s dall'accesso (scriptProfile acceso: costa FPS; spegnilo con /console scriptProfile 0 e /reload)",
			"CPU: %s since login (scriptProfile is on: it costs FPS; turn it off with /console scriptProfile 0 and /reload)"), ms(cpu))
	else
		out[#out + 1] = T("Processore: non misurato. Per misurarlo: /console scriptProfile 1 e /reload; mentre è acceso costa FPS, poi /console scriptProfile 0 e /reload.",
			"CPU: not measured. To measure it: /console scriptProfile 1 and /reload; while on it costs FPS, then /console scriptProfile 0 and /reload.")
	end
	local any = false
	for _, k in ipairs(P.KEYS) do
		local text = said(k)
		if text then
			if not any then
				out[#out + 1] = T("Tempi misurati (orologio di profilazione del gioco)", "Times measured (the game's profiling clock)")
				any = true
			end
			out[#out + 1] = "  " .. label(k) .. ": " .. text
			-- With the mouse still on an item: how many times the game drew
			-- its tooltip again, and how many of those the text had changed.
			local still = k[1] == "tooltip" and ns.tooltipStill
			if still and still.n > 0 then
				out[#out + 1] = "    " .. string.format(T("mouse fermo: ridisegnato %d volte, testo cambiato %d", "mouse still: drawn again %d times, text changed %d"), still.n, still.changed)
					.. (still.item and string.format(T(" (l'ultimo: oggetto %d)", " (last: item %d)"), still.item) or "")
					.. string.format(T(" · dati chiesti al server %d", " · data asked of the server %d"), ns.itemRequests or 0)
			end
		end
	end
	local top = topEvents(5)
	if #top > 0 then
		out[#out + 1] = T("Eventi che costano di più", "Events that cost the most")
		for _, name in ipairs(top) do
			local r = events[name]
			out[#out + 1] = string.format("  %s: %s", name, string.format(T("%d volte · %s in tutto · peggiore %s", "%d times · %s in all · worst %s"), r.n, ms(r.sum), ms(r.max)))
		end
	end
	out[#out + 1] = T("FPS con e senza l'addon: come misurarli in docs/PERFORMANCE.md (GitHub).", "FPS with and without the addon: how to measure it in docs/PERFORMANCE.md (GitHub).")
	return out
end

-- The figures as the app reads them from the save (`db.perf`): numbers
-- only, rounded to a hundredth of a millisecond.
function P.Save()
	local db = ns.db
	if not db then return nil end
	local jobs = {}
	for _, k in ipairs(P.KEYS) do
		local s = stats[k[1]]
		if s.n > 0 then
			jobs[#jobs + 1] = { k = k[1], n = s.n, sum = round(s.sum), max = round(s.max), last = round(s.last), f = s.f, fmax = round(s.fmax), w = s.piece }
		end
	end
	local evs = {}
	for _, name in ipairs(topEvents(8)) do
		local r = events[name]
		evs[#evs + 1] = { k = name, n = r.n, sum = round(r.sum), max = round(r.max) }
	end
	db.perf = {
		at = ns.Now and ns.Now() or nil,
		v = ns.version,
		since = P.resetAt or P.loginAt,
		mem = P.memory and math.floor(P.memory + 0.5) or nil,
		peak = P.peak and math.floor(P.peak + 0.5) or nil,
		cpu = (function() local c = P.CPU() return c and round(c) or nil end)(),
		profiling = P.Profiling() or nil,
		jobs = jobs,
		events = evs,
	}
	return db.perf
end

-- /ac perf: the report in the chat (or the terminal's Commands tab), and
-- saved for the app.
function P.Show()
	local lines = P.Report()
	P.Save()
	if ns.Print then ns.Print(lines[1]) end
	for i = 2, #lines do print(lines[i]) end
	return lines
end

-- The last line of this file: the app's data file loads next.
P.appdataStart = clock()
