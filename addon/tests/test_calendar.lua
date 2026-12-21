-- The game's calendar, read for the app, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_calendar.lua
--
-- A while after login the addon asks for the calendar and reads this month
-- and the next two from the simulated C_Calendar: the months read and the
-- one the calendar was set to put back; the holidays, the faire, a raid
-- opening and a call to arms saved with their times in UTC; the player's
-- own events, guild events and raid lockouts never kept; the caps; nothing
-- read in combat (read when it ends) or while the game's calendar window
-- is open; nothing printed, no sound; an error leaves the month as it was;
-- and a client without the calendar has it off, said in /ac selftest.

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

-- Timers wait until the test runs them.
local queue = {}
C_Timer.After = function(delay, f) queue[#queue + 1] = { delay, f } end
local function runTimers()
	for _ = 1, 5 do
		if #queue == 0 then return end
		local due = queue
		queue = {}
		for _, t in ipairs(due) do t[2]() end
	end
end
local function delays()
	local out = {}
	for _, t in ipairs(queue) do out[#out + 1] = t[1] end
	return out
end

local ns = mock.loadAddon("../AzerothCapital")
-- (The calendar failing, on purpose, below.)
mock.expectErrors("calendar boom")
local C = ns.Calendar
mock.fire("ADDON_LOADED", "AzerothCapital")
AzerothCapitalDB.settings.autoScan = false
local printed = #mock.printed

-- ---------------------------------------------------------------- login
mock.fire("PLAYER_LOGIN")
check(AzerothCapitalDB.calendar == nil and mock.calendarOpened == 0 and #mock.calendarSets == 0, "nothing at login itself")
local waits = false
for _, d in ipairs(delays()) do if d == 15 then waits = true end end
check(waits, "the request waits a while after login")
runTimers()
check(mock.calendarOpened == 1 and C.asked ~= nil, "the calendar is asked for once")
-- The game's answer.
mock.fire("CALENDAR_UPDATE_EVENT_LIST")
runTimers()
local saved = AzerothCapitalDB.calendar
check(type(saved) == "table" and type(saved.ev) == "table", "the calendar is saved")

-- ------------------------------------------------------------ the months
local sets = mock.calendarSets
check(#sets == 4, "three months set, then the one it was on: " .. #sets)
check(sets[1][1] == 12 and sets[1][2] == 2025 and sets[2][1] == 1 and sets[2][2] == 2026 and sets[3][1] == 2 and sets[3][2] == 2026, "this month and the next two, across the new year")
check(sets[4][1] == 12 and sets[4][2] == 2025 and C_Calendar.GetMonthInfo(0).month == 12, "the calendar is back on the month it was on")
-- 2025-12-01 00:00 and 2026-03-01 00:00 of the server's time, one hour ahead of UTC.
check(saved.from == 1764543600 and saved.to == 1772319600 and saved.tz == 3600, "the span read, in UTC: " .. tostring(saved.from) .. "–" .. tostring(saved.to))
check(saved.region == "eu" and saved.locale == "itIT" and saved.at == mock.now, "the region and language of the client, and when")

-- ------------------------------------------------------------ the events
local byId = {}
for _, e in ipairs(saved.ev) do byId[e.id] = e end
check(#saved.ev == 4, "four public events kept: " .. #saved.ev)
local faire, veil, raid, arms = byId[374], byId[141], byId[9001], byId[9002]
check(faire and faire.k == "faire" and faire.t == "Fiera di Lunacupa", "the Darkmoon Faire, by its name in the client's language")
-- 2025-12-07 00:01 server time is 2025-12-06 23:01 UTC.
check(faire and faire.s == 1765062060 and faire.e == 1765666740, "its start and end in UTC")
check(faire and has(faire.d, "Mulgore"), "with the game's description of the holiday")
check(veil and veil.k == "holiday" and veil.s == 1765861200 and veil.e == 1767330000, "Winter Veil: a holiday, across two months, kept once")
check(raid and raid.k == "raid" and raid.s == 1768341600 and raid.e == nil, "a raid opening: one moment")
check(arms and arms.k == "other", "a call to arms: kept as another event")
check(byId[9003] == nil, "a two-hour contest is left out")
check(byId[777] == nil and byId[778] == nil and byId[779] == nil, "the player's own event, the lockout and the guild's event are not kept")
local serialized = mock.serialize("AzerothCapitalDB", AzerothCapitalDB.calendar)
check(not has(serialized, "Liraen") and not has(serialized, "Someguildmate") and not has(serialized, "Someofficer") and not has(serialized, "gilda"), "no player's name, no guild event in the save")
for i = 2, #saved.ev do check(saved.ev[i - 1].s <= saved.ev[i].s, "soonest first") end

-- ---------------------------------------------------------------- quiet
-- (The other modules say their login line; the calendar says nothing.)
local said = false
for i = printed + 1, #mock.printed do
	local line = mock.printed[i]:lower()
	if line:find("calend", 1, true) or line:find("lunacupa", 1, true) or line:find("onyxia", 1, true) then said = true end
end
check(not said, "nothing printed about the calendar")
check(CalendarFrame == nil, "the game's calendar window is not opened")
printed = #mock.printed
local sounds, frames = mock.sounds, #mock.frames
check(C.Read() == 4, "a reading by itself")
check(#mock.printed == printed and mock.sounds == sounds and #mock.frames == frames, "prints nothing, plays no sound, makes no window")

-- ---------------------------------------------- read again, not too often
local reads = mock.calendarReads
mock.fire("CALENDAR_UPDATE_EVENT_LIST")
runTimers()
check(mock.calendarReads == reads, "an update within six hours reads nothing")
mock.now = mock.now + 7 * 3600
mock.fire("CALENDAR_UPDATE_EVENT_LIST")
runTimers()
check(mock.calendarReads > reads and AzerothCapitalDB.calendar.at == mock.now, "a long session reads again")

-- ---------------------------------------------------------------- combat
do
	local combat = InCombatLockdown
	InCombatLockdown = function() return true end
	local before, setCount, at = mock.calendarReads, #mock.calendarSets, AzerothCapitalDB.calendar.at
	mock.now = mock.now + 7 * 3600
	mock.fire("CALENDAR_UPDATE_EVENT_LIST")
	runTimers()
	local n, why = C.Read()
	check(n == nil and why == "combat", "not in combat")
	check(mock.calendarReads == before and #mock.calendarSets == setCount and AzerothCapitalDB.calendar.at == at, "in combat the calendar is not touched")
	InCombatLockdown = combat
	mock.fire("PLAYER_REGEN_ENABLED")
	runTimers()
	check(mock.calendarReads > before and AzerothCapitalDB.calendar.at == mock.now and not C.pending, "read when the combat ends")
end

-- ------------------------------------ the game's calendar window is open
do
	CalendarFrame = mock.widget()
	CalendarFrame:Show()
	local setCount = #mock.calendarSets
	local n, why = C.Read()
	check(n == nil and has(why, "window"), "not while the player looks at the calendar")
	check(#mock.calendarSets == setCount, "the month the player looks at is not changed")
	local retry = false
	for _, d in ipairs(delays()) do if d == 60 then retry = true end end
	check(retry, "tried again a minute later")
	CalendarFrame:Hide()
	runTimers()
	check(#mock.calendarSets == setCount + 4 and not C.pending, "read once the window is closed")
	CalendarFrame = nil
end

-- ------------------------------------------------------------------ caps
do
	local saved = mock.calendarEvents
	local many = {}
	for i = 1, 100 do
		local day = (i % 28) + 1
		many[#many + 1] = { eventID = 20000 + i, calendarType = "HOLIDAY", title = string.rep("Festa ", 40) .. i, s = mock.cal(2026, 1, day, 6), e = mock.cal(2026, 1, day + 1, 6) }
	end
	-- One day lists thirty: at most twenty are read.
	for i = 1, 30 do
		many[#many + 1] = { eventID = 30000 + i, calendarType = "HOLIDAY", title = "Fiera " .. i, s = mock.cal(2026, 2, 10, 6), e = mock.cal(2026, 2, 11, 5) }
	end
	mock.calendarEvents = many
	check(C.Read() == 60, "sixty events at most")
	local longest, febTen = 0, 0
	for _, e in ipairs(AzerothCapitalDB.calendar.ev) do
		if #e.t > longest then longest = #e.t end
	end
	check(longest <= 80, "titles cut to 80 bytes: " .. longest)
	mock.calendarEvents = {}
	for i = 1, 30 do mock.calendarEvents[i] = many[100 + i] end
	C.Read()
	for _, e in ipairs(AzerothCapitalDB.calendar.ev) do if e.id > 30000 then febTen = febTen + 1 end end
	check(febTen == 20, "twenty entries a day at most: " .. febTen)
	mock.calendarEvents = saved
end

-- ------------------------------------------- values the client keeps secret
do
	issecretvalue = function(v) return v == "Fiera di Lunacupa" end
	C.Read()
	local found = false
	for _, e in ipairs(AzerothCapitalDB.calendar.ev) do if e.id == 374 then found = true end end
	check(not found and #AzerothCapitalDB.calendar.ev == 3, "a secret title is not read")
	-- A secret time is not counted with: the holiday's own times stand in.
	local secret = {}
	issecretvalue = function(v) return v == secret end
	mock.calendarSecret = { 141, secret }
	local n = C.Read()
	local veil
	for _, e in ipairs(AzerothCapitalDB.calendar.ev) do if e.id == 141 then veil = e end end
	check(n == 4 and C.state == "read" and veil and veil.s == 1765861200, "a secret time is not counted with; the holiday's own stands in")
	mock.calendarSecret = nil
	issecretvalue = nil
end

-- ----------------------------------------------------- an error mid-way
do
	local before = AzerothCapitalDB.calendar
	mock.calendarError = "calendar boom"
	local n = C.Read()
	mock.calendarError = nil
	local sets = mock.calendarSets
	check(n == nil and C.state == "error", "an error stops the reading")
	check(sets[#sets][1] == 12 and sets[#sets][2] == 2025, "and the month is put back all the same")
	check(AzerothCapitalDB.calendar == before, "the last reading stays")
	local recorded = false
	for _, e in ipairs(AzerothCapitalDB.errors or {}) do if has(e.m, "calendar boom") then recorded = true end end
	check(recorded, "the error is recorded for the app")
	check(has(C.Status(), "failed"), "and the self-test says so")
	AzerothCapitalDB.errors = nil
	check(C.Read() == 4 and C.state == "read", "the next reading works")
	-- One entry the client fails to give is passed over; the rest is read.
	mock.calendarEntryError = 141
	check(C.Read() == 3 and C.state == "read", "an entry that fails is skipped")
	mock.calendarEntryError = nil
	check(C.Read() == 4, "and read the next time")
end

-- ----------------------------------------------------------------- kinds
do
	local day, week = 86400, 7 * 86400
	check(C.Kind("HOLIDAY", "Darkmoon Faire", 0, week) == "faire", "Darkmoon Faire (English)")
	check(C.Kind("HOLIDAY", "Dunkelmond-Jahrmarkt", 0, week) == "faire", "German")
	check(C.Kind("HOLIDAY", "Foire de Sombrelune", 0, week) == "faire", "French")
	check(C.Kind("HOLIDAY", "Feria de la Luna Negra", 0, week) == "faire", "Spanish")
	check(C.Kind("HOLIDAY", "Ярмарка Новолуния", 0, week) == "faire", "Russian")
	check(C.Kind("HOLIDAY", "Feast of Winter Veil", 0, 2 * week) == "holiday", "a holiday")
	check(C.Kind("HOLIDAY", "Molten Core Raid Unlock", 0, 0) == "raid", "a raid opening, even as one moment")
	check(C.Kind("HOLIDAY", "Call to Arms: Arathi Basin", 0, 4 * day) == "other", "a battleground weekend: another event")
	check(C.Kind("SYSTEM", "Server celebration", 0, 2 * day) == "other", "a system announcement that lasts: another event")
	check(C.Kind("SYSTEM", "Maintenance", 0, 3600) == nil, "a short one: left out")
	check(C.Kind("PLAYER", "Darkmoon Faire trip", 0, day) == nil, "the player's own event: never")
	check(C.Kind("RAID_LOCKOUT", "Onyxia's Lair", 0, 0) == nil, "a lockout: never")
	check(C.Kind("GUILD_EVENT", "Raid night", 0, day) == nil, "a guild event: never")
end

-- ---------------------------------------------------------- times in UTC
do
	check(C.Epoch({ year = 1970, month = 1, monthDay = 1 }, 0) == 0, "the epoch")
	check(C.Epoch({ year = 2026, month = 12, monthDay = 9, hour = 23, minute = 0 }, 0) == 1796857200, "the raids' opening, as the app counts it")
	check(C.Epoch({ year = 2024, month = 2, monthDay = 29, hour = 12 }, 0) == 1709208000, "a leap day")
	check(C.Epoch({ year = 2026, month = 12, monthDay = 10, hour = 0 }, 3600) == 1796857200, "server time one hour ahead")
	check(C.Epoch({ year = 2026, month = 13, monthDay = 1 }, 0) == nil and C.Epoch(nil, 0) == nil, "no date, no time")
	local exact = C_DateAndTime.GetServerTimeLocal
	C_DateAndTime.GetServerTimeLocal = nil
	check(C.Offset() == 3600, "the offset from the calendar's own clock when the client has no other")
	C_DateAndTime.GetServerTimeLocal = function() return mock.now - 5 * 3600 + 7 end
	check(C.Offset() == -5 * 3600, "rounded to the quarter hour")
	C_DateAndTime.GetServerTimeLocal = exact
end

-- --------------------------------------------- /ac selftest, with the API
do
	ns.Selftest(true)
	local row, note
	for _, r in ipairs(AzerothCapitalDB.selftest.r) do if r.n == "Calendario del gioco" then row = r end end
	for _, n in ipairs(AzerothCapitalDB.selftest.notes) do if has(n, "game calendar") then note = n end end
	check(row and row.ok == true, "/ac selftest: the calendar is there")
	check(has(note, "4 events in 3 months") and has(note, "faire 1") and has(note, "raid 1"), "and what it read: " .. tostring(note))
	GetCVarBool = function(name) return name ~= "calendarShowDarkmoon" end
	check(has(C.Status(), "hides the Darkmoon Faire"), "a calendar filter that hides the faire is said, not changed")
	GetCVarBool = nil
end

-- ------------------------------------------- a client without the calendar
do
	local api = C_Calendar
	C_Calendar = nil
	local before = AzerothCapitalDB.calendar
	local n, why = C.Read()
	check(n == nil and why == "C_Calendar.OpenCalendar" and C.state == "off", "no calendar API: off, with what is missing")
	check(AzerothCapitalDB.calendar == before, "nothing changes")
	ns.Selftest(true)
	local row, note
	for _, r in ipairs(AzerothCapitalDB.selftest.r) do if r.n == "Calendario del gioco" then row = r end end
	for _, n2 in ipairs(AzerothCapitalDB.selftest.notes) do if has(n2, "game calendar") then note = n2 end end
	check(row and row.ok == false and has(row.x, "C_Calendar.GetDayEvent"), "/ac selftest lists it off: " .. tostring(row and row.x))
	check(has(note, "off on this client"), "and says why in its notes: " .. tostring(note))
	-- A login on such a client asks for nothing and records no error.
	queue = {}
	mock.fire("PLAYER_LOGIN")
	runTimers()
	C_Calendar = api
	-- Part of it missing is the same.
	local getDay = C_Calendar.GetDayEvent
	C_Calendar.GetDayEvent = nil
	check(C.Missing() == "C_Calendar.GetDayEvent", "a client with part of it: off too")
	C_Calendar.GetDayEvent = getDay
	check(C.Missing() == nil, "back on with it")
end

check(#(AzerothCapitalDB.errors or {}) == 0, "no error recorded")
local quiet = mock.sounds == sounds
for i = printed + 1, #mock.printed do
	local line = mock.printed[i]:lower()
	if line:find("calend", 1, true) or line:find("lunacupa", 1, true) then quiet = false end
end
check(quiet, "still nothing said about the calendar, no sound")

io.write(string.format("calendar tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
