-- Tests of living with other addons (Coexist.lua), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_coexist.lua
--
-- Checked: the well-known addons loaded are noted at login (for the
-- self-test and the app's diagnostics), none when none is; with
-- Auctionator's own autoscan on, the full scan at the auction house is
-- left to it, and with it off (or an Auctionator that does not say) ours
-- runs as set; every hook the addon puts on the game's functions runs
-- after the original, which another addon's hook keeps (hooksecurefunc
-- and the tooltip's post calls add, never replace); the addon sets no
-- script on a frame it did not make; the gathered nodes are not drawn
-- twice on the map beside GatherMate2, and TomTom's arrow may be left out;
-- a profession opened with the game's own window nowhere on screen is
-- said once, and never with that window's switch off.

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

-- Frames the addon did not make: a script set on one would replace the
-- game's or another addon's.
local foreign = {}
local function blizzard(name)
	local f = mock.widget()
	foreign[f] = name
	local set = f.SetScript
	rawset(f, "SetScript", function(self, script, fn)
		foreign.replaced = (foreign.replaced or "") .. name .. ":" .. script .. " "
		return set(self, script, fn)
	end)
	return f
end
WorldMapFrame = blizzard("WorldMapFrame")
-- (The map's canvas, as the game has it: the pins go on it.)
rawset(WorldMapFrame, "ScrollContainer", { Child = mock.widget() })
GameTooltip = blizzard("GameTooltip")

-- Another addon hooked these before us: its hook must still run.
local theirs = 0
local post = C_AuctionHouse and C_AuctionHouse.PostItem
hooksecurefunc(C_AuctionHouse, "PostItem", function() theirs = theirs + 1 end)

local ns = mock.loadAddon("../AzerothCapital")
mock.addons.Auctionator, mock.addons.ElvUI, mock.addons.Bagnon = true, true, true
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = nil
local C = ns.Coexist

-- ------------------------------------------------------- noted at login
do
	local seen = AzerothCapitalDB.coexist and AzerothCapitalDB.coexist.seen or {}
	check(table.concat(seen, ",") == "Auctionator,ElvUI,Bagnon", "the known addons loaded are noted: " .. table.concat(seen, ","))
	check(has(C.Status(), "Auctionator (") and has(C.Status(), "ElvUI (") and has(C.Status(), "green corner"), "the self-test's line says what living beside them means: " .. C.Status())
	ns.Selftest(true)
	local found = false
	for _, n in ipairs(AzerothCapitalDB.selftest.notes) do if has(n, "other addons: Auctionator") then found = true end end
	check(found, "and the self-test keeps it for the app")
	mock.addons.Auctionator, mock.addons.ElvUI, mock.addons.Bagnon = nil, nil, nil
	C.Check()
	check(#AzerothCapitalDB.coexist.seen == 0 and has(C.Status(), "none of the known ones"), "none loaded: none noted")
end

-- ----------------------------------------------- the scan, left or run
do
	local S = ns.Scan
	AzerothCapitalDB.scan, AzerothCapitalDB.scans = nil, nil
	check(S.AutoScanDue(), "without Auctionator our scan runs as set")
	mock.addons.Auctionator = true
	local auto, replicate = true, false
	Auctionator = { Config = { Options = { AUTOSCAN = "autoscan", REPLICATE_SCAN = "replicate_scan_3" },
		Get = function(key) if key == "autoscan" then return auto end if key == "replicate_scan_3" then return replicate end end } }
	C.Check()
	check(C.ScanLeftTo() == nil and S.AutoScanDue(), "Auctionator's autoscan on, its default scan (pages of searches): nothing ours can read, ours runs")
	replicate = true
	C.Check()
	check(C.ScanLeftTo() == "Auctionator" and not S.AutoScanDue(), "Auctionator's autoscan on and reading the whole house: the full scan is left to it")
	check(AzerothCapitalDB.coexist.adapted and has(AzerothCapitalDB.coexist.adapted[1], "Auctionator's autoscan"), "and the adaptation is kept for the app")
	auto = false
	check(C.ScanLeftTo() == nil and S.AutoScanDue(), "its autoscan off: ours runs")
	Auctionator = { Config = { Get = function() error("changed") end } }
	check(C.ScanLeftTo() == nil and S.AutoScanDue(), "an Auctionator that does not say: ours runs")
	Auctionator = nil
	mock.addons.Auctionator = nil
	C.Check()
end

-- ------------------------------------------- hooks that add, not replace
do
	local before = theirs
	C_AuctionHouse.PostItem({}, 3, 1, nil, 100)
	check(theirs == before + 1, "another addon's hook on posting still runs with ours")
	check(type(post) == "function", "the game's function was there")
	check(#mock.tooltipHooks >= 2, "the item tooltip: post calls, added beside any other")
	check(foreign.replaced == nil, "no script set on a frame the addon did not make: " .. tostring(foreign.replaced))
end

-- ------------------------------- the nodes on the map, the way to a place
do
	local s = AzerothCapitalDB.settings
	AzerothCapitalDB.points = { { map = 1429, x = 40, y = 60, name = "Peacebloom", kind = "herb" } }
	check(not C.Loaded("GatherMate2") and C.OwnNodes() and #ns.MapPins.For(1429).points == 1, "alone: the nodes noted are on the map")
	mock.addons.GatherMate2 = true
	C.Check()
	check(C.Loaded("GatherMate2") and has(C.Status(), "GatherMate2 (") and #ns.MapPins.For(1429).points == 0, "beside an addon made for them: not twice")
	s.ownNodes = true
	check(#ns.MapPins.For(1429).points == 1, "unless the player wants both")
	s.ownNodes = nil
	AzerothCapitalDB.points[2] = { map = 1429, x = 41, y = 65, name = "Rare vendor", kind = "manual" }
	check(#ns.MapPins.For(1429).points == 1 and ns.MapPins.For(1429).points[1].name == "Rare vendor", "a mark of the player's own (/ac mark) stays: that addon does not know it")
	mock.addons.GatherMate2, AzerothCapitalDB.points = nil, nil
	check(not C.Loaded("nobody"), "an addon it does not know of: no")
	-- A route's points: TomTom's, or the map's own pin.
	local sent, pins = 0, 0
	TomTom = { AddWaypoint = function() sent = sent + 1 return {} end, RemoveWaypoint = function() end }
	local map, point, track, data = C_Map, UiMapPoint, C_SuperTrack, AzerothCapitalAppData
	C_Map = setmetatable({ SetUserWaypoint = function() pins = pins + 1 end, ClearUserWaypoint = function() end }, { __index = map })
	UiMapPoint = { CreateFromCoordinates = function() return {} end }
	AzerothCapitalAppData = { version = 3, generated = mock.now - 600, prices = { [2447] = { 95, 100, 25 } }, crafts = {}, shopping = {}, posts = {}, deals = {}, routes = { { zone = "Elwynn Forest", map = 1429, points = { { 40, 60, "Peacebloom" }, { 42, 61, "Peacebloom" } } } } }
	ns.ShowRoute(nil)
	check(sent == 2 and pins == 0, "with TomTom, every point: " .. sent)
	s.tomtom = false
	ns.ShowRoute(nil)
	check(sent == 2 and pins == 1, "the player's choice: the map's own pin")
	s.tomtom, TomTom, C_Map, UiMapPoint, C_SuperTrack, AzerothCapitalAppData = nil, nil, map, point, track, data
end

-- ------------------------ another addon in place of the profession window
do
	local later = {}
	local after = C_Timer.After
	C_Timer.After = function(_, fn) later[#later + 1] = fn end
	local function opens()
		later, mock.printed = {}, {}
		mock.fire("TRADE_SKILL_SHOW")
		for _, fn in ipairs(later) do fn() end
		local said = 0
		for _, line in ipairs(mock.printed) do if has(line, "finestra delle professioni del gioco non si vede") then said = said + 1 end end
		mock.fire("TRADE_SKILL_CLOSE")
		return said
	end
	local game = ProfessionsFrame
	-- The game's window where it belongs (16, 116; 782 by 520).
	local o = { shown = true, alpha = 1, rect = { 16, 116, 782, 520 } }
	ProfessionsFrame = { IsShown = function() return o.shown end, IsVisible = function() return o.shown end, GetEffectiveAlpha = function() return o.alpha end,
		GetEffectiveScale = function() return 1 end, GetRect = function() return o.rect[1], o.rect[2], o.rect[3], o.rect[4] end }
	AzerothCapitalDB.coexist = nil
	check(ns.Windows.Seen(ProfessionsFrame) and opens() == 0, "the game's window on screen: nothing to say")
	for _, hidden in ipairs({ { "not shown", function() o.shown = false end, function() o.shown = true end },
		{ "see-through", function() o.alpha = 0 end, function() o.alpha = 1 end },
		{ "off the screen", function() o.rect[1] = -5000 end, function() o.rect[1] = 16 end },
		{ "under it", function() o.rect[2] = -900 end, function() o.rect[2] = 116 end } }) do
		AzerothCapitalDB.coexist = nil
		hidden[2]()
		check(not ns.Windows.Seen(ProfessionsFrame) and opens() == 1, hidden[1] .. ": said, where the recipes' profit is")
		check(AzerothCapitalDB.coexist.craft == true and opens() == 0, hidden[1] .. ": and only once")
		hidden[3]()
	end
	C.Check()
	check(AzerothCapitalDB.coexist.craft == true and has(C.Status(), "profession window was not on screen"), "kept at the next look around, and in the self-test: " .. C.Status())
	o.shown = false
	check(opens() == 0, "once for good")
	-- Back on screen, it is forgotten; and the whole interface hidden
	-- (Alt+Z) says nothing of that window.
	o.shown = true
	check(opens() == 0 and not AzerothCapitalDB.coexist.craft and not has(C.Status(), "profession window was not on screen"), "the game's window is back: no longer said")
	o.shown = false
	local seen = rawget(UIParent, "IsVisible")
	UIParent.IsVisible = function() return false end
	check(opens() == 0 and not AzerothCapitalDB.coexist.craft, "the interface hidden for a picture: nothing said of it")
	UIParent.IsVisible = seen
	check(opens() == 1, "and said when it is really missing")
	AzerothCapitalDB.coexist = nil
	ns.Windows.SetOn("craft", false)
	check(opens() == 0 and not (AzerothCapitalDB.coexist or {}).craft, "with nothing of ours in that window: nothing to say")
	ns.Windows.SetOn("craft", true)
	-- Closed again before the look: nothing was missing.
	later, mock.printed = {}, {}
	mock.fire("TRADE_SKILL_SHOW")
	mock.fire("TRADE_SKILL_CLOSE")
	for _, fn in ipairs(later) do fn() end
	check(#mock.printed == 0, "closed at once: nothing said: " .. tostring(mock.printed[1]))
	ProfessionsFrame, C_Timer.After = game, after
end

io.write(string.format("coexist tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
