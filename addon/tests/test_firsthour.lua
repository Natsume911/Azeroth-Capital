-- The first hour of a brand-new character (level 1, no gold, no prices, no
-- desktop app), minute by minute, against the simulated client:
--
--   cd addon/tests && lua5.1 test_firsthour.lua
--
-- A goal set at login, then an hour of farming without a break: the first
-- step is there within a minute and costs nothing, the minutes left count
-- down while farming, the odds come at ten active minutes (the session
-- still going on) and stay, and once the session is over the pace is the
-- same: nothing is counted twice. With FIRST_HOUR_PRINT set, what the
-- addon says is printed each time it changes.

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
local PRINT = os.getenv("FIRST_HOUR_PRINT") ~= nil

-- A world of its own (synthetic names and numbers).
AzerothCapitalWorldData = {
	format = 1, build = "1.60.1.71309", oldest = "1.60.1.70000", builds = 2, collected = "2026-12-10",
	credit = { it = "Dati di prova", en = "Test data" }, attribution = "Test data.",
	V = {}, T = {}, S = {}, Z = {},
	W = {
		c991001 = { "Scenario Boar", 1429, 400, 600, 1, 3, 40, 40, 0, 40, 40, 400, 40, 0, 0 },
		c991002 = { "Scenario Kobold", 1429, 450, 620, 2, 4, 40, 40, 0, 40, 40, 700, 40, 0, 0 },
	},
	F = { [1429] = { "c991001", 400, 600, "c991002", 450, 620 } },
	D = { c991001 = { 990502, 40, 30 }, c991002 = {} },
}
C_Map.GetMapInfo = function(id) return { mapID = id, name = id == 1429 and "Elwynn Forest" or "?", parentMapID = 0 } end
function GetProfessions() end
-- Forever has no GetLootSourceInfo: the corpse is the one under the mouse.
GetLootSourceInfo = nil
local FANG = 990502
mock.itemInfo[FANG] = { "Demo Fang", 0, 5, 0, 20, 5, 15, 0, 0 }
mock.cachedItems[FANG] = true
mock.player.level, mock.player.money = 1, 0
mock.position = { map = 1429, x = 0.4125, y = 0.655, name = "Elwynn Forest" }

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
mock.fire("PLAYER_ENTERING_WORLD", true, false)
AzerothCapitalAppData = nil
AzerothCapitalDB.settings.autoScan = false
ns.SetLanguage("en")
local G, F, W = ns.Goal, ns.Farming, ns.World
W.Ensure()
ns.Touch()

local T0, ME, kills = mock.now, mock.player.guid, 0
-- One kill, looted: ten copper, a fang every third.
local function kill()
	kills = kills + 1
	local guid = string.format("Creature-0-1-0-1-991001-%04X", kills)
	mock.fire("PARTY_KILL", ME, guid)
	mock.units = { mouseover = { guid = guid, dead = true } }
	mock.loot = { { money = true } }
	if kills % 3 == 0 then mock.loot[2] = { link = mock.link(FANG), quantity = 1 } end
	mock.fire("LOOT_OPENED", false, false)
	mock.player.money = mock.player.money + 10
	mock.fire("PLAYER_MONEY")
	for i = 1, #mock.loot do mock.fire("LOOT_SLOT_CLEARED", i) end
	mock.fire("LOOT_CLOSED")
	mock.loot = {}
end
local last
-- What the addon says now: the goal's card and its first step.
local function look()
	G.Shown()
	local card, s = G.Card("en"), G.Steps()
	local step = s and s.steps[1]
	if PRINT then
		local text = tostring(card.title) .. " | " .. tostring(step and step.text)
		if text ~= last then io.write(string.format("%5.1f min  %s\n", (mock.now - T0) / 60, text)) end
		last = text
	end
	return card, step
end

G.Set(100 * 10000, 7, "usual")
local card, step = look()
check(card.state == "measure" and has(card.title, "farm 10 minutes and I'll tell you the odds"), "at the start: ten minutes to farm: " .. tostring(card.title))
check(step and step.measure and step.minutes == 10 and has(step.text, "Elwynn Forest") and (step.capital or 0) == 0, "the first step at once, free, with its place: " .. tostring(step and step.text))

local first, before, down, free = nil, 10, true, true
for sec = 5, 3600, 5 do
	mock.now = T0 + sec
	if sec % 45 == 0 then kill() end
	if sec % 60 == 0 then
		card, step = look()
		if card.state == "measure" then
			local left = G.MeasureLeft()
			down = down and left <= before and step.measure and step.minutes == left
			before = left
			check(not first, "once said, the odds stay: minute " .. sec / 60)
		elseif not first then
			first = sec / 60
		end
		free = free and step ~= nil and (step.capital or 0) <= mock.player.money
	end
end
check(first and first <= 11, "the odds are said while still farming, at ten active minutes: minute " .. tostring(first))
check(down and before <= 2, "until then the minutes left count down, on the card and on the step: " .. before)
check(free, "a step at every minute, never one the gold does not cover")
check(F.cur ~= nil and #((AzerothCapitalDB.characters[ME].farm or {}).s or {}) == 0, "all of it with the session still going on")
check(card.odds and card.odds.measurable and card.chance == "under 5%", "100g in a week at 8s an hour: said as it is: " .. tostring(card.chance))

-- The pace: a kill every 45 s; the same once the session is over.
local live = W.OwnPace("c991001")
check(live and live.n == 80 and live.k == 1 and math.abs(live.pace - 80) < 1, "80 kills an hour, live: " .. tostring(live and live.pace))
check(math.abs(G.Pooled().c - live.pace) < 0.5, "the pace elsewhere has it too")
F.Close("zone")
ns.Touch()
local kept = W.OwnPace("c991001")
check(kept and kept.n == live.n and kept.t == live.t and kept.k == 1, "once over, the same figures, counted once")
check(G.Card("en").state ~= "measure", "and the odds stay")

-- A session of under a minute, or idle for long, is no pace.
mock.now = mock.now + 1000
kill()
check(F.Live() == nil and W.OwnPace("c991001").n == live.n, "one kill is no session yet")
check(F.MinutesToPace() == 10, "ten minutes to do")

-- /ac farm's words: what is left on the spot being farmed.
AzerothCapitalDB.characters[ME].farm = nil
F.cur = nil
for i = 1, 8 do
	mock.now = mock.now + 45
	kill()
end
ns.Touch()
local spot
for _, s in ipairs(W.FarmSpots(1) or {}) do if s.key == "c991001" then spot = s end end
check(spot and has(W.PaceText(spot), "at 60 kills an hour: about 9s (6s to 13s 50c) · 5 more min here and I'll tell you what it pays"), "the spot's words: the minutes left there: " .. tostring(spot and W.PaceText(spot)))

io.write(string.format("first hour tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
