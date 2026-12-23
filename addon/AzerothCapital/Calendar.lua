-- Azeroth Capital — the game's own calendar, read for the app.
--
-- A while after login, and never in combat, the addon reads the in-game
-- calendar (C_Calendar) for this month and the next two: the holidays, the
-- Darkmoon Faire and the other world events the client lists, with when
-- each starts and ends. They are saved with the rest of the addon's data;
-- the app puts them in its calendar (a date from the game wins over the
-- calendar file's) and its export brings them back to the terminal and the
-- tooltips. It is never part of the shared results.
--
-- Quiet: no window opens, nothing is printed, no sound plays. The month the
-- calendar is set to is put back as it was, and nothing is read while the
-- game's calendar window is open. Only public entries are kept: the
-- player's own events and invitations, guild and community events and raid
-- lockouts are passed over by their type. A client without the calendar
-- leaves this off, and /ac selftest says so.

local _, ns = ...
local C = { state = "waiting" }
ns.Calendar = C

-- This month and the next two.
local MONTHS = 3
local MAX_EVENTS = 60
local MAX_PER_DAY = 20
-- A long session reads again after this.
local REREAD = 6 * 3600
-- Shorter entries (a two-hour fishing contest) move no market from one day
-- to the next: left out, unless they open a raid.
local SHORTEST = 12 * 3600
-- Tries when the reading has to wait (the game's calendar window is open).
local RETRIES = 10

-- What the reading needs; /ac selftest lists the same.
C.NEEDS = {
	"C_Calendar.OpenCalendar", "C_Calendar.SetAbsMonth", "C_Calendar.GetMonthInfo", "C_Calendar.GetNumDayEvents",
	"C_Calendar.GetDayEvent", "C_DateAndTime.GetCurrentCalendarTime",
}

-- The entries read: the game's holidays (the Darkmoon Faire is one) and
-- its system announcements. The others are the player's own.
local PUBLIC = { HOLIDAY = true, SYSTEM = true }

-- How a title says what an event is, in the client's languages: plain text
-- searched in the title and in its lower case.
local FAIRE = { "darkmoon", "lunacupa", "dunkelmond", "sombrelune", "luna negra", "negraluna", "Новолуни", "다크문", "暗月" }
local RAID = { "raid", "incursion", "schlachtzug", "banda", "Рейд", "рейд" }
local OTHER = { "call to arms", "chiamata alle armi", "ruf zu den waffen", "appel aux armes", "llamada a las armas" }

local function lookup(path)
	local t = _G
	for part in path:gmatch("[^%.]+") do
		if type(t) ~= "table" then return nil end
		t = t[part]
	end
	return t
end

-- The first function the reading needs that this client lacks, or nil.
function C.Missing()
	for _, path in ipairs(C.NEEDS) do
		if type(lookup(path)) ~= "function" then return path end
	end
	return nil
end

local function has(text, words)
	for _, w in ipairs(words) do
		if text:find(w, 1, true) then return true end
	end
	return false
end

-- The app's kind for an entry of the calendar: "faire", "raid", "other",
-- "holiday", or nil to leave it out.
function C.Kind(calendarType, title, starts, ends)
	if not PUBLIC[calendarType] or type(title) ~= "string" then return nil end
	local lower = title:lower()
	if has(lower, FAIRE) or has(title, FAIRE) then return "faire" end
	if has(lower, RAID) or has(title, RAID) then return "raid" end
	if (ends or starts) - starts < SHORTEST then return nil end
	if calendarType == "SYSTEM" or has(lower, OTHER) then return "other" end
	return "holiday"
end

-- Days from 1970-01-01 to a date of the (proleptic Gregorian) calendar.
local function days(y, m, d)
	if m <= 2 then y = y - 1 end
	local era = math.floor(y / 400)
	local yoe = y - era * 400
	local mp = (m > 2) and (m - 3) or (m + 9)
	local doy = math.floor((153 * mp + 2) / 5) + d - 1
	return era * 146097 + yoe * 365 + math.floor(yoe / 4) - math.floor(yoe / 100) + doy - 719468
end

-- Seconds since the epoch (UTC) of a time of the game's calendar, which
-- counts in the server's time: `offset` is how far that is ahead of UTC.
function C.Epoch(t, offset)
	if type(t) ~= "table" then return nil end
	-- A value the client keeps secret cannot be counted with.
	for _, k in ipairs({ "year", "month", "monthDay", "hour", "minute" }) do
		if ns.Secret(t[k]) then return nil end
	end
	local y, m, d = tonumber(t.year), tonumber(t.month), tonumber(t.monthDay)
	if not (y and m and d) or m < 1 or m > 12 or d < 1 or d > 31 then return nil end
	return days(y, m, d) * 86400 + (tonumber(t.hour) or 0) * 3600 + (tonumber(t.minute) or 0) * 60 - (offset or 0)
end

-- How far the game's calendar time is ahead of UTC, to the quarter hour.
function C.Offset()
	local utc = GetServerTime and GetServerTime()
	if not tonumber(utc) then return 0 end
	local here
	if C_DateAndTime and C_DateAndTime.GetServerTimeLocal then here = C_DateAndTime.GetServerTimeLocal() end
	if not tonumber(here) and C_DateAndTime and C_DateAndTime.GetCurrentCalendarTime then
		here = C.Epoch(C_DateAndTime.GetCurrentCalendarTime(), 0)
	end
	if not tonumber(here) then return 0 end
	return math.floor((here - utc) / 900 + 0.5) * 900
end

-- A title or a description as plain text: the game's escape sequences and
-- control characters out, at most `max` bytes (a character cut in two is
-- dropped).
local function clean(v, max)
	if type(v) ~= "string" or ns.Secret(v) then return nil end
	v = v:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|", ""):gsub("%c", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")
	if #v > max then v = v:sub(1, max):gsub("[\192-\255][\128-\191]*$", "") end
	if v == "" then return nil end
	return v
end

-- A stable number for an entry whose id is not one (from its title).
local function hash(s)
	local h = 5381
	for i = 1, #s do h = (h * 33 + s:byte(i)) % 2147483647 end
	return h
end

local function idOf(v, title)
	if ns.Secret(v) then return nil end
	local n = tonumber(v)
	if n and n > 0 and n < 2147483647 and n == math.floor(n) then return n end
	return hash(title)
end

-- One entry of the day as saved, or nil when it is not kept.
local function entryOf(e, day, index, offset)
	if type(e) ~= "table" or ns.Secret(e.calendarType) or not PUBLIC[e.calendarType] then return nil end
	local title = clean(e.title, 80)
	if not title then return nil end
	local id = idOf(e.eventID, title)
	if not id then return nil end
	local s, f = C.Epoch(e.startTime, offset), C.Epoch(e.endTime, offset)
	local detail
	if e.calendarType == "HOLIDAY" and C_Calendar.GetHolidayInfo then
		local ok, h = pcall(C_Calendar.GetHolidayInfo, 0, day, index)
		if ok and type(h) == "table" then
			detail = clean(h.description, 300)
			s = s or C.Epoch(h.startTime, offset)
			f = f or C.Epoch(h.endTime, offset)
		end
	end
	if not s then return nil end
	if not f or f < s then f = s end
	local kind = C.Kind(e.calendarType, title, s, f)
	if not kind then return nil end
	return { id = id, k = kind, t = title, d = detail, s = s, e = (f > s) and f or nil }
end

-- Reads the months, from the one of today; returns the entries, the span
-- read (UTC) and the offset of the game's time.
local function readMonths()
	local offset = C.Offset()
	local today = C_DateAndTime.GetCurrentCalendarTime()
	local month, year = tonumber(today.month), tonumber(today.year)
	local from, to = C.Epoch({ year = year, month = month, monthDay = 1 }, offset), nil
	local out, seen = {}, {}
	for i = 0, MONTHS - 1 do
		local m, y = month + i, year
		while m > 12 do m, y = m - 12, y + 1 end
		C_Calendar.SetAbsMonth(m, y)
		local info = C_Calendar.GetMonthInfo(0)
		local numDays = math.min(tonumber(type(info) == "table" and info.numDays) or 0, 31)
		for day = 1, numDays do
			local okCount, count = pcall(C_Calendar.GetNumDayEvents, 0, day)
			if not okCount then error(count, 0) end
			local n = ns.Secret(count) and 0 or math.min(tonumber(count) or 0, MAX_PER_DAY)
			for index = 1, n do
				local okEvent, e = pcall(C_Calendar.GetDayEvent, 0, day, index)
				local entry = okEvent and entryOf(e, day, index, offset)
				-- A holiday is listed on each of its days: kept once.
				local key = entry and (entry.id .. ":" .. entry.s)
				if key and not seen[key] then
					seen[key] = true
					out[#out + 1] = entry
				end
			end
		end
		local nm, ny = m + 1, y
		if nm > 12 then nm, ny = 1, y + 1 end
		to = C.Epoch({ year = ny, month = nm, monthDay = 1 }, offset)
	end
	table.sort(out, function(a, b)
		if a.s ~= b.s then return a.s < b.s end
		return a.id < b.id
	end)
	while #out > MAX_EVENTS do table.remove(out) end
	return out, from, to, offset
end

local reading = false

local function calendarWindowOpen()
	local f = CalendarFrame
	return type(f) == "table" and type(f.IsShown) == "function" and f:IsShown() == true
end

-- Tries again in a minute (the game's calendar window was open).
local function later()
	if C.retry or (C.tries or 0) >= RETRIES or not (C_Timer and C_Timer.After) then return end
	C.retry, C.tries = true, (C.tries or 0) + 1
	C_Timer.After(60, function()
		C.retry = nil
		ns.Safe(C.Read)
	end)
end

-- Reads the calendar and saves what it lists. Returns the entries saved,
-- or nil and why it did not read.
function C.Read()
	local db = ns.db
	if not db then return nil, "no saved data yet" end
	local missing = C.Missing()
	if missing then
		C.state, C.why = "off", missing
		return nil, missing
	end
	-- Never in combat: read when it ends.
	if ns.InCombat() then
		C.pending = true
		return nil, "combat"
	end
	-- The month the player looks at stays theirs.
	if calendarWindowOpen() then
		C.pending = true
		later()
		return nil, "the game's calendar window is open"
	end
	if reading then return nil, "reading" end
	reading = true
	local okBase, base = pcall(C_Calendar.GetMonthInfo, 0)
	local ok, events, from, to, offset = pcall(readMonths)
	-- The month the calendar was set to, as it was.
	if okBase and type(base) == "table" and tonumber(base.month) and tonumber(base.year) then
		pcall(C_Calendar.SetAbsMonth, base.month, base.year)
	end
	reading = false
	if not ok then
		ns.RecordError(events)
		C.state, C.why = "error", tostring(events):sub(1, 160)
		return nil, C.why
	end
	C.pending = nil
	local now = ns.Now()
	local client = db.client or {}
	db.calendar = { at = now, region = client.region, locale = client.locale, tz = offset, from = from, to = to, ev = events }
	C.state, C.why, C.readAt = "read", nil, now
	return #events
end

-- One line for /ac selftest's notes.
function C.Status()
	local missing = C.Missing()
	if missing then return "game calendar: off on this client, missing " .. missing end
	local saved = ns.db and ns.db.calendar
	local filter = ""
	local show = C_CVar and C_CVar.GetCVarBool or GetCVarBool
	if type(show) == "function" then
		local ok, faire = pcall(show, "calendarShowDarkmoon")
		local okH, holidays = pcall(show, "calendarShowHolidays")
		if (ok and faire == false) or (okH and holidays == false) then
			filter = "; the game's calendar filter hides " .. ((okH and holidays == false) and "the holidays" or "the Darkmoon Faire") .. " (the addon does not change it)"
		end
	end
	if C.state == "error" then return "game calendar: the last reading failed (" .. tostring(C.why) .. ")" .. filter end
	if type(saved) ~= "table" or type(saved.ev) ~= "table" then
		return "game calendar: not read yet (a while after login, out of combat)" .. filter
	end
	local counts, kinds = {}, {}
	for _, e in ipairs(saved.ev) do
		if not counts[e.k] then kinds[#kinds + 1] = e.k end
		counts[e.k] = (counts[e.k] or 0) + 1
	end
	table.sort(kinds)
	local parts = {}
	for _, k in ipairs(kinds) do parts[#parts + 1] = k .. " " .. counts[k] end
	return string.format("game calendar: %d events in %d months%s, read %d min ago%s", #saved.ev, MONTHS,
		#parts > 0 and (" (" .. table.concat(parts, ", ") .. ")") or "", math.floor((ns.Now() - (tonumber(saved.at) or 0)) / 60), filter)
end

-- A while after login: ask the server for the calendar (its answer comes
-- as CALENDAR_UPDATE_EVENT_LIST), then read. The holidays are the client's
-- own data, so they are read even if no answer comes.
local function ask()
	if ns.InCombat() then
		C.pending = true
		return
	end
	if not pcall(C_Calendar.OpenCalendar) then return end
	C.asked = ns.Now()
	if C_Timer and C_Timer.After then
		C_Timer.After(20, function()
			if not C.readAt then ns.Safe(C.Read) end
		end)
	else
		ns.Safe(C.Read)
	end
end

ns.On("PLAYER_LOGIN", function()
	local missing = C.Missing()
	if missing then
		C.state, C.why = "off", missing
		return
	end
	if C_Timer and C_Timer.After then
		C_Timer.After(15, function() ns.Safe(ask) end)
	else
		ask()
	end
end)

ns.On("CALENDAR_UPDATE_EVENT_LIST", function()
	if reading or not C.asked then return end
	if C.readAt and not C.pending and ns.Now() - C.readAt < REREAD then return end
	ns.Debounce("calendar", 2, C.Read)
end)

ns.On("PLAYER_REGEN_ENABLED", function()
	if not C.pending then return end
	if not C.asked then
		ns.Safe(ask)
	else
		ns.Debounce("calendar", 5, C.Read)
	end
end)
