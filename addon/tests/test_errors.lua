-- Tests of the errors the addon catches (Core.lua ns.Safe, ns.SafeLoop,
-- ns.RecordError): what is kept of them (nothing of the player's), their
-- count by place, where they are said, and that a frame loop's handler
-- that errors stops at once, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_errors.lua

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

local ns = mock.loadAddon("../AzerothCapital")
-- (Every error here is raised on purpose and checked where it is.)
mock.expectErrors("")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
local function reset() AzerothCapitalDB.errors, AzerothCapitalDB.errorCount, ns.saidErrors, ns.loopsOff = {}, nil, {}, {} end
local function chat()
	local out = mock.printed
	mock.printed = {}
	return out
end

-- ---------------------------------------------- nothing of the player's
do
	check(ns.CleanError("Interface\\AddOns\\AzerothCapital\\Guard.lua:12: attempt to index a nil value") == "Guard.lua:12: attempt to index a nil value", "the client's path: the file and the line")
	check(ns.CleanError("C:\\Users\\Mario Rossi\\Games\\WoW\\_forever_\\Interface\\AddOns\\AzerothCapital\\Core.lua:5: boom") == "Core.lua:5: boom", "a Windows path, a space in the user's folder: gone")
	check(ns.CleanError("/Users/mario/Applications/WoW/Interface/AddOns/AzerothCapital/Core.lua:5: in Interface/AddOns/AzerothCapital/Vendor.lua:7") == "Core.lua:5: in Vendor.lua:7", "a Mac path: gone, every one")
	local m = ns.CleanError("Guard.lua:9: no price for Liraen (Ashwood) on Player-1403-0A1B2C3D")
	check(m == "Guard.lua:9: no price for <name> (<name>) on Player-?", "the character's name, surname and GUID: gone: " .. m)
	check(ns.CleanError("Sets.lua:3: 'Liraen' is no Liraen, Liraen-Thorn nor Liraen's") == "Sets.lua:3: '<name>' is no <name>, <name>-Thorn nor <name>'s", "the name wherever it stands")
	check(ns.CleanError("Sets.lua:3: field 'LiraenAshwood'") == "Sets.lua:3: field '<name>'", "both names in one")
	check(ns.CleanError("Sets.lua:3: 'Liraenda' is another") == "Sets.lua:3: 'Liraenda' is another", "not a word that only begins as it does")
end

-- ------------------------------------------------------ count by place
do
	reset()
	for _ = 1, 3 do ns.RecordError("Interface\\AddOns\\AzerothCapital\\Guard.lua:12: boom") end
	ns.RecordError("Interface\\AddOns\\AzerothCapital\\Sets.lua:40: other")
	ns.RecordError("no place in it", "craft:watch")
	ns.RecordError("no place at all")
	local total, places = ns.ErrorCounts()
	check(total == 6, "every error counted: " .. total)
	check(places[1][1] == "Guard.lua:12" and places[1][2] == 3, "the place most often first")
	local at = AzerothCapitalDB.errorCount.at
	check(at["Sets.lua:40"] == 1 and at["craft:watch"] == 1 and at["?"] == 1 and AzerothCapitalDB.errorCount.v == ns.version, "by file and line, else where it was caught, else unknown")
	check(#AzerothCapitalDB.errors == 4 and AzerothCapitalDB.errors[1].n == 3 and AzerothCapitalDB.errors[1].m == "Guard.lua:12: boom", "the messages kept, cleaned, the same one counted on its line")
	-- At most thirty places; the rest under "?".
	reset()
	for i = 1, 40 do ns.RecordError("X.lua:" .. i .. ": e") end
	local n = 0
	for _ in pairs(AzerothCapitalDB.errorCount.at) do n = n + 1 end
	check(n == 31 and AzerothCapitalDB.errorCount.at["?"] == 10 and ns.ErrorCounts() == 40, "thirty places, the rest together: " .. n)
	-- Another version's counts start over.
	AzerothCapitalDB.errorCount.v = "0.0.1"
	check(ns.ErrorCounts() == 0, "an older version's counts are not this one's")
	ns.RecordError("Core.lua:1: x")
	check(ns.ErrorCounts() == 1 and AzerothCapitalDB.errorCount.v == ns.version, "and start over at the first error")
end

-- ------------------------------------------------- never a flooded chat
do
	reset()
	chat()
	ns.debug = true
	for _ = 1, 50 do ns.RecordError("Core.lua:9: every frame") end
	ns.RecordError("Core.lua:10: another")
	local said = chat()
	check(#said == 2 and has(said[1], "every frame") and has(said[2], "another"), "with /ac debug each error is said once a session: " .. #said)
	ns.debug = false

	-- A frame loop's handler that errors stops at once.
	reset()
	local calls = 0
	local function broken() calls = calls + 1 error("Interface/AddOns/AzerothCapital/Guard.lua:77: broken") end
	for _ = 1, 100 do ns.SafeLoop("test:loop", broken) end
	check(calls == 1 and ns.ErrorCounts() == 1 and ns.loopsOff["test:loop"], "one error, then the loop is off: " .. calls .. " calls")
	check(ns.SafeLoop("test:other", function() end) == true, "another loop runs")

	-- The windows' checks, a few times a second: one that errors is
	-- counted once, however long the panel stays open.
	reset()
	local W = ns.Windows
	local check0 = W.Check
	W.Check = function() error("Interface/AddOns/AzerothCapital/Windows.lua:1: x") end
	local f = CreateFrame("Frame")
	W.Attach(f, "TestPanel", "auction")
	f:Show()
	W.Wake()
	local panels = 0
	for _ in pairs(W.all) do panels = panels + 1 end
	for _ = 1, 40 do
		local tick = W.ticker.OnUpdate
		if tick then tick(W.ticker, 0.25) end
	end
	W.Check = check0
	check(panels >= 1 and ns.ErrorCounts() == panels, "the windows' check errors once a panel, not forty times: " .. ns.ErrorCounts() .. " for " .. panels)
end

-- ------------------------------------------------------- where it is said
do
	reset()
	chat()
	ns.Command("errors")
	local l = chat()
	check(#l == 1 and has(l[1], "Nessun errore registrato da questa versione."), "/ac errors with none: one line: " .. tostring(l[1]))
	for _ = 1, 4 do ns.RecordError("Interface/AddOns/AzerothCapital/Guard.lua:12: boom") end
	ns.RecordError("Interface/AddOns/AzerothCapital/Sets.lua:40: other")
	ns.Command("errori")
	l = chat()
	check(has(l[1], "Errori registrati da questa versione: 5") and l[2] == "  Guard.lua:12 ×4" and l[3] == "  Sets.lua:40 ×1" and has(l[4], "/ac selftest"), "/ac errors: the count, the places, where the list is: " .. table.concat(l, " | "))
	ns.SetLanguage("en")
	ns.Command("errors")
	l = chat()
	check(has(l[1], "Errors recorded by this version: 5") and has(l[4], "The list to copy: /ac selftest"), "in English: " .. tostring(l[1]))
	-- The feedback page's window says it.
	local copy, hint = ns.Items.Copy, nil
	ns.Items.Copy = function(_, _, more) hint = more and more.hint return true end
	ns.ShowFeedback()
	check(has(hint, "Errors recorded by this version: 5 (/ac errors says where"), "/ac feedback says how many errors: " .. tostring(hint))
	ns.SetLanguage("it")
	reset()
	ns.ShowFeedback()
	check(not has(hint, "Errori registrati") and not has(hint, "Errors recorded"), "and nothing of them when there are none")
	ns.Items.Copy = copy
	-- The self-test's report, the one to copy.
	for _ = 1, 2 do ns.RecordError("Interface/AddOns/AzerothCapital/Guard.lua:12: boom") end
	ns.Selftest(true)
	local report = table.concat(ns.SelftestReport(), "\n")
	check(has(report, "In tutto 2, per punto: Guard.lua:12 ×2"), "the report says the count by place: " .. report)
end

check(#ns.MissingFiles() == 0, "every file loaded")

io.write(string.format("error tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
