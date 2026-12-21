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
-- script on a frame it did not make.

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

io.write(string.format("coexist tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
