-- Tests of the goal set in the app reaching the game (Goal.lua's
-- G.FromApp), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_goal_app.lua
--
-- The app writes the character's goal in its data (AppData.lua, the
-- character's `goal`: { t, d, chip, at } as the engine's addon_data.rs
-- renders it, or { off } when it was cleared there). At each login and
-- /reload the addon takes it when it is newer than its own and than its
-- own last clear: the newest wins, as the app does at the import. Presets
-- only; another character's goal is never taken; the sessions checked
-- stay with the character.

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

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
mock.fire("PLAYER_ENTERING_WORLD", true, false)
local db = AzerothCapitalDB
db.settings.autoScan = false
AzerothCapitalAppData = nil
local G = ns.Goal
check(G and type(G.FromApp) == "function", "Goal.lua reads the app's goal")

local GOLD = 10000
local guid = UnitGUID("player")
local c = db.characters[guid]
mock.player.money = 1

-- The app's data with this character's goal (as the engine writes it).
local function app(goal, who)
	AzerothCapitalAppData = { version = 3, generated = mock.now, market = "eu-normal-alliance", prices = {}, chars = { [who or guid] = { goal = goal } } }
end
-- A logout, then a login a minute later.
local function login()
	mock.fire("PLAYER_LOGOUT")
	mock.now = mock.now + 60
	mock.fire("PLAYER_LOGIN")
	mock.fire("PLAYER_ENTERING_WORLD", true, false)
end

-- No data from the app, or none for this character: nothing.
check(G.FromApp() == nil and c.goal == nil, "no app data: nothing")
app({ t = 100 * GOLD, d = 14, chip = "long", at = mock.now - 30 }, "Player-1-00000OTHER")
check(G.FromApp() == nil and c.goal == nil, "another character's goal is not taken")

-- The app's goal, none here: taken at the next login, a session opened.
local set = mock.now - 30
app({ t = 100 * GOLD, d = 14, chip = "long", at = set })
login()
local g = G.Get()
check(g and g.target == 100 * GOLD and g.days == 14 and g.chip == "long" and g.at == set, "the app's goal taken at login")
check(type(c.goal.open) == "table", "a session opened for it")
check(G.FromApp() == nil, "the same goal again: nothing changes")

-- The play time changed here: the deadline stays (the same `at`), and the
-- app's copy with the old play time does not take it back (the app takes
-- the game's at the import: zero.rs keep_addon_goal).
check(G.Set(100 * GOLD, 14, "short") and c.goal.at == set, "the play time changed here, the deadline kept")
login()
check(G.Get().chip == "short" and G.Get().at == set, "the app's copy with the old play time does not undo it")
check(G.Set(100 * GOLD, 14, "long") and c.goal.at == set, "the app's play time again")

-- A goal set here later wins over the app's older one.
mock.now = mock.now + 60
check(G.Set(50 * GOLD, 7, "short"), "set here")
login()
check(G.Get().target == 50 * GOLD and G.Get().chip == "short", "the newer goal set here stays")

-- The app sets a newer one: taken, the sessions checked kept.
c.goal.cp = { "1796380000:300:25000:20000:90" }
app({ t = 250 * GOLD, d = 30, chip = "usual", at = mock.now + 10 })
mock.now = mock.now + 20
check(G.FromApp() == "set", "the app's newer goal taken")
check(G.Get().target == 250 * GOLD and G.Get().days == 30 and c.goal.cp[1] == "1796380000:300:25000:20000:90", "with the sessions checked kept")

-- Presets only: a deadline, a chip or a target the game does not offer is refused.
for _, bad in ipairs({
	{ t = 100 * GOLD, d = 10, chip = "usual", at = mock.now + 100 },
	{ t = 100 * GOLD, d = 7, chip = "lots", at = mock.now + 100 },
	{ t = -5, d = 7, chip = "usual", at = mock.now + 100 },
	{ t = 100 * GOLD, d = 7, chip = "usual" },
	"goal",
}) do
	app(bad)
	check(G.FromApp() == nil and G.Get().target == 250 * GOLD, "refused: " .. tostring(type(bad) == "table" and (bad.d or "") .. ":" .. tostring(bad.chip) or bad))
end

-- Cleared in the app before the goal here: it stays; after it: cleared here, when said.
app({ off = c.goal.at - 5 })
check(G.FromApp() == nil and G.Get().target == 250 * GOLD, "an older clear in the app: the goal stays")
local off = mock.now + 30
app({ off = off })
mock.now = mock.now + 40
check(G.FromApp() == "cleared" and c.goal == nil and c.goalOff == off, "cleared in the app later: cleared here")
check(G.FromApp() == nil, "cleared once")

-- Cleared here: a goal the app set before then does not come back; one set after does.
check(G.Set(100 * GOLD, 7, "usual"), "set here again")
mock.now = mock.now + 10
G.Clear()
check(c.goal == nil and c.goalOff == mock.now, "a clear here is kept as when")
app({ t = 500 * GOLD, d = 30, chip = "long", at = mock.now - 5 })
login()
check(c.goal == nil and G.Get() == nil, "the app's goal set before the clear here does not come back")
app({ t = 500 * GOLD, d = 30, chip = "long", at = mock.now + 1 })
mock.now = mock.now + 2
check(G.FromApp() == "set" and G.Get().target == 500 * GOLD, "one set after it does")

-- What the save keeps is small, and only the presets.
check(c.goal.t == 500 * GOLD and c.goal.d == 30 and c.goal.chip == "long" and c.goal.at == mock.now - 1, "kept as the game keeps its own")

AzerothCapitalAppData = nil
io.write(string.format("goal from the app tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
