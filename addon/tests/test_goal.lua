-- Tests of «Obiettivo da zero» / "Goal from nothing" (Goal.lua) against
-- the simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_goal.lua
--
-- The rules as capital-core ladder.rs's tests check them (the shared cases
-- are test_parity.lua's): the ladder from 1 copper at levels 10, 25, 45 and
-- 60 with and without professions and gold, the invariants on random cases
-- (never more than the gold less the reserve, the minutes, the house's
-- demand), the odds (rising with the days and the hours, a goal out of
-- reach saying the date that is), the levers, the next steps (trips sized
-- by the chip, refilled as each is done), the checkpoints (the plan's
-- figures replaced little by little). Then the game: the goal set from
-- presets only, the activities from the world catalogue and the bags, the
-- odds not measurable before a pace, /ac goal in both languages, a session
-- checked at the next login (not at a reload), nothing saved without a
-- goal.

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

-- The world catalogue's pack, loadable on demand (as test_world.lua).
C_AddOns.GetAddOnInfo = function(name)
	if name ~= "AzerothCapital_World" then return nil, nil, nil, false, "MISSING" end
	return name, "Azeroth Capital - World", "", true, "DEMAND_LOADED"
end
C_AddOns.LoadAddOn = function(name)
	if name ~= "AzerothCapital_World" then return false, "MISSING" end
	dofile("world_fixture.lua")
	return true
end
local NAMES = { [1429] = "Elwynn Forest", [1436] = "Westfall" }
C_Map.GetMapInfo = function(id) return { mapID = id, name = NAMES[id] or "?", parentMapID = 0 } end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
mock.fire("PLAYER_ENTERING_WORLD", true, false)
local db = AzerothCapitalDB
db.settings.autoScan = false
AzerothCapitalAppData = nil
local G = ns.Goal
check(G and #ns.MissingFiles() == 0, "Goal.lua loads with the others")

local GOLD = 10000

-- The activities of a character at a level (ladder.rs `at_level`).
local function atLevel(level, professions, measured)
	local rate = (level <= 10 and 0.8) or (level <= 25 and 2.5) or (level <= 45 and 6) or 14
	local f = G.Hourly("farm:c1", "farm", measured and rate * GOLD or nil)
	f.cap, f.after, f.cashDays = 90, rate * 0.4 * GOLD, 1
	local herb = G.Hourly("farm:o1", "gather", rate * 0.8 * GOLD)
	if not professions then herb.needs = "herbalism" end
	local out = { f, herb, G.Batch("resale:1", "resale", "daily", 3 * math.min(rate, 4) * GOLD, 12, 10 * GOLD, 0.5 * GOLD) }
	local craft = G.Batch("craft:2", "craft", "daily", 4 * rate * GOLD, 10, 60 * GOLD, 6 * GOLD)
	craft.cashDays = 2
	if not professions then craft.needs = "tailoring" end
	out[#out + 1] = craft
	local flip = G.Batch("flip:3", "flip", "once", 8 * GOLD, 5, 150 * GOLD, 150 * GOLD)
	flip.cashDays = 2
	out[#out + 1] = flip
	return out
end

-- ------------------------------------------------------------ the rules
do
	check(G.ChipMinutes("usual", {}) == 45, "the usual: 45 minutes until measured")
	local m, own = G.ChipMinutes("short", { 30, 30, 30, 30, 30, 30 })
	check(m == 20 and not own, "six days: still the stated minutes")
	local days = { 60, 120, 90, 30, 180, 0, 150, 240 }
	local s, ms = G.ChipMinutes("short", days)
	local u = G.ChipMinutes("usual", days)
	local l = G.ChipMinutes("long", days)
	check(ms and s < u and u < l and u == 120, "a week measured: the player's own quarter, middle, three quarters")
	check(G.PlayShare(5, 5) == nil and G.PlayShare(10, 7) == 0.7, "the share of days played after a week")
	check(G.NextRound(1) == 100000 and G.NextRound(100000) == 250000 and G.NextRound(370000) == 500000 and G.NextRound(5000000) == 10000000, "the next round amount")
	local r = G.Rng(1)
	check(r.draw() == 48271 and r.draw() == 182605794, "the minimal standard generator")
end

do
	for _, level in ipairs({ 10, 25, 45, 60 }) do
		for _, prof in ipairs({ false, true }) do
			local acts = atLevel(level, prof, true)
			local day = G.PlanDay(acts, 1, 0.25, 150, true, nil, nil)
			check(#day > 0, "level " .. level .. ": something to do with 1 copper")
			local herb, minutes = false, 0
			for _, b in ipairs(day) do
				local a = acts[b.activity]
				check(a.rung == 0 and b.capital <= 0 and a.needs == nil, "level " .. level .. ": only what needs no gold: " .. a.key)
				if b.key == "farm:o1" then herb = true end
				minutes = minutes + b.minutes
			end
			check(minutes <= 150 + 1e-9, "never more minutes than given")
			check(herb == prof, "level " .. level .. ": the gathering with its profession only")
		end
	end
	local acts = atLevel(45, true, true)
	local poor = G.PlanDay(acts, 3 * GOLD, 0.25, 120, true, nil, nil)
	local rich = G.PlanDay(acts, 1000 * GOLD, 0.25, 120, true, nil, nil)
	local function rungs(d)
		local out = {}
		for _, b in ipairs(d) do out[acts[b.activity].rung] = true end
		return out
	end
	check(not rungs(poor)[2] and not rungs(poor)[3], "3 gold: no craft, no trade")
	check(rungs(rich)[2] and rungs(rich)[3], "with capital: crafts and trades")
	for _, d in ipairs({ { 3 * GOLD, poor }, { 1000 * GOLD, rich } }) do
		local spent = 0
		for _, b in ipairs(d[2]) do
			spent = spent + b.capital
			local a = acts[b.activity]
			if a.rep ~= "hourly" then check(b.minutes <= a.cap + 1e-9, "never more than the house buys: " .. a.key) end
		end
		check(spent <= G.Spendable(d[1], 0.25) + 1e-6, "never more than the gold less the reserve")
	end
	local f = acts[1]
	local long = G.PlanDay({ f }, 1, 0, 180, true, nil, nil)
	check(math.abs(long[1].gold - (f.perHour * 1.5 + f.after * 1.5)) < 1e-6, "past the cap at the lower rate")
	local later = false
	for _, b in ipairs(G.PlanDay(acts, 1000 * GOLD, 0, 120, false, nil, nil)) do if b.key == "flip:3" then later = true end end
	check(not later, "a one-off on the first day only")
	local late = false
	for _, b in ipairs(G.PlanDay(acts, 1000 * GOLD, 0, 120, true, nil, 2)) do if acts[b.activity].cashDays >= 2 then late = true end end
	check(not late, "nothing tied up that would not be back by the deadline")
end

-- The invariants on random cases (ladder.rs's).
do
	local r = G.Rng(20261221)
	local kinds = { "farm", "gather", "junk", "resale", "vendor", "craft", "flip", "carry" }
	local bad = 0
	for _ = 1, 400 do
		local n = 1 + r.draw() % 7
		local acts = {}
		for i = 1, n do
			local kind = kinds[r.draw() % #kinds + 1]
			local key = kind .. ":" .. (i - 1)
			local a
			if kind == "farm" or kind == "gather" then
				a = G.Hourly(key, kind, r.unit() < 0.8 and r.unit() * 20 * GOLD or nil)
				if r.unit() < 0.5 then a.cap, a.after = r.unit() * 120, r.unit() * 5 * GOLD end
			else
				local rep = r.unit() < 0.5 and "daily" or "once"
				local capital = kind == "junk" and 0 or r.unit() * 200 * GOLD
				a = G.Batch(key, kind, rep, (r.unit() - 0.1) * 30 * GOLD, 1 + r.unit() * 30, capital, capital * r.unit() * 0.3)
			end
			if r.unit() < 0.2 then a.needs = "herbalism" end
			a.cashDays = (r.draw() % 4) * (a.capHour > 0 and 1 or 0)
			acts[i] = a
		end
		local cash = math.floor(r.unit() * r.unit() * 500 * GOLD)
		local reserve = r.unit() * 0.5
		local minutes = r.unit() * 240
		local first = r.unit() < 0.5
		local left = r.unit() < 0.5 and (1 + r.draw() % 5) or nil
		local day = G.PlanDay(acts, cash, reserve, minutes, first, nil, left)
		local spent, used, seen = 0, 0, {}
		for _, b in ipairs(day) do
			local a = acts[b.activity]
			spent, used = spent + b.capital, used + b.minutes
			if seen[b.activity] or a.needs or not (a.perHour and a.perHour > 0) or (not first and a.rep == "once")
				or a.unit > G.Spendable(cash, reserve) + 1e-6 or (a.rep ~= "hourly" and b.minutes > a.cap + 1e-6)
				or (a.capHour > 0 and a.cashDays > 0 and left and a.cashDays >= left) then
				bad = bad + 1
			end
			seen[b.activity] = true
		end
		if spent > G.Spendable(cash, reserve) + 1e-6 or used > minutes + 1e-6 then bad = bad + 1 end
	end
	check(bad == 0, "the invariants hold on 400 random cases: " .. bad .. " broken")
end

do
	local acts = atLevel(45, true, true)
	local input = G.Input(acts, 1, 500 * GOLD, 30, 120)
	input.reserve = 0.25
	local l = G.Ladder(input)
	check(l.stages[1] and l.stages[1].rung == 0 and l.stages[1].day == 0, "the ladder starts with no gold, today")
	local craft
	for _, s in ipairs(l.stages) do if s.rung == 2 then craft = s end end
	check(craft and craft.day > 0 and craft.cash >= 6 * GOLD, "crafts come in once their first unit is paid for")
	check(l.mean_day ~= nil and l.projection[#l.projection] >= 500 * GOLD, "the mean path arrives")

	local unmeasured = atLevel(25, false, false)
	local i2 = G.Input(unmeasured, 1, 100 * GOLD, 7, 45)
	local l2 = G.Ladder(i2)
	check(l2.measure == 1 and l2.today[1].gold == nil and l2.today[1].minutes == 10, "nothing measured: a block that measures first")
	check(not G.Simulate(i2).measurable, "and no odds before it")
	local steps = G.NextSteps(l2.today, unmeasured, "usual", 0, 3)
	check(steps[1].measure and steps[1].place == "farm", "the first step measures")
end

do
	local acts = atLevel(25, true, true)
	local function at(days, minutes)
		local s = G.Input(acts, 1, 100 * GOLD, days, minutes)
		s.paths = 300
		return G.Simulate(s)
	end
	local week, month, weekLong = at(7, 45), at(30, 45), at(7, 120)
	check(month.p >= week.p and weekLong.p >= week.p, "more days, more hours: higher odds")
	local rising = true
	for i = 2, #week.by_day do if week.by_day[i] < week.by_day[i - 1] then rising = false end end
	check(rising, "the odds by day never fall")
	local d = week.likely_day
	check(d and G.At(week, d) >= 0.8 and (d == 1 or G.At(week, d - 1) < 0.8), "the likely day is where they pass 8 in 10")
	for _, days in ipairs({ 7, 14, 30 }) do
		local prev = -1
		for _, m in ipairs({ 20, 45, 90, 180 }) do
			local o = at(days, m)
			check(o.p >= prev - 0.02, days .. " days, " .. m .. " min: " .. o.p .. " after " .. prev)
			prev = o.p
		end
	end
	local again = at(7, 45)
	check(again.p == week.p and again.likely_day == week.likely_day, "the same goal, the same odds")

	local slow = atLevel(10, false, true)
	local s = G.Input(slow, 1, 100 * GOLD, 7, 20)
	s.paths = 300
	check(G.Simulate(s).tenths == 0, "100 g in a week at level 10 with little time: out of reach")
	local small = G.Input(slow, 1, 10 * GOLD, 30, 90)
	small.paths = 300
	local ok = G.Simulate(small)
	check(ok.p >= 0.8 and ok.likely_day <= 30, "10 g in a month: likely, and the day said")
	s.cash = 100 * GOLD
	check(G.Simulate(s).tenths == 10, "already there")

	local lv = G.Input(atLevel(25, false, true), 1, 100 * GOLD, 14, 45)
	lv.paths, lv.playShare, lv.reserve = 300, 5 / 7, 0.25
	local base = G.Simulate(lv)
	local effects = G.Levers(lv, "long", 90)
	local names = {}
	for _, e in ipairs(effects) do
		names[e.lever] = true
		check(e.odds.p >= base.p - 0.02, e.lever .. ": " .. e.odds.p .. " < " .. base.p)
	end
	check(names.more_time and names.one_more_day and names.profession, "the levers: more time, one more day, a profession")
	for i = 2, #effects do check(effects[i - 1].odds.p >= effects[i].odds.p, "the best first") end
	check(G.BestLever(base, effects) ~= nil, "a lever that helps")
end

do
	local acts = atLevel(45, true, true)
	local withBags = {}
	for i, a in ipairs(acts) do withBags[i] = a end
	local sell = G.Batch("junk", "junk", "once", 2 * GOLD, 3, 0, 0)
	sell.market = 0
	withBags[#withBags + 1] = sell
	local day = G.PlanDay(withBags, 200 * GOLD, 0.25, 120, true, nil, nil)
	local steps = G.NextSteps(day, withBags, "long", 0, 3)
	check(#steps == 3, "three steps")
	local keys = table.concat(steps[1].keys, ",")
	check(steps[1].place == "merchant" and has(keys, "junk") and has(keys, "resale:1"), "the bags sold first, the merchant's purchases on the same trip: " .. keys)
	check(steps[2].place == "auction", "then the auction house")
	local farmOnly = G.PlanDay({ acts[1] }, 1, 0, 90, true, nil, nil)
	local short = G.NextSteps(farmOnly, acts, "short", 0, 3)
	local long = G.NextSteps(farmOnly, acts, "long", 0, 3)
	check(short[1].place == "farm" and short[1].minutes == 20, "little time: farm 20 minutes")
	check(long[1].place == "farm" and long[1].minutes == 45 and long[2].place == "merchant", "plenty: farm 45 minutes, then sell the loot")
	check(G.NextSteps(farmOnly, acts, "long", 10, 3)[1].minutes == 35, "ten minutes farmed: the block's rest")
	check(#G.NextSteps(day, withBags, "long", 0, 1) == 1, "never more than asked")
end

do
	check(G.MakeCheckpoint(0, 4, 100, 1000, 45) == nil, "too short: no checkpoint")
	local c = G.MakeCheckpoint(1000, 60, 5000, 10000, 45)
	check(c.planned == 10000, "the plan's gold for the minutes played")
	local one = G.Realisation({ c })
	check(one.observed == 0.5 and math.abs(one.factor - (0.125 * 0.5 + 0.875)) < 1e-12, "one session at half the plan barely moves it")
	local many = {}
	for i = 0, 39 do many[#many + 1] = G.MakeCheckpoint(i * 3600, 60, 5000, 10000, 45) end
	local r = G.Realisation(many)
	check(r.factor < one.factor and math.abs(r.factor - 0.5) < 0.1 and r.pace_hour == 5000, "forty: close to what is real")
	check(math.abs(r.time_ratio - 60 / 45) < 1e-12, "the time given against the planned")
	local free = G.Realisation({ G.MakeCheckpoint(0, 30, 3000, nil, 45) })
	check(free.factor == 1 and free.observed == nil, "nothing planned: nothing to correct")
	local a = G.SessionsActivity(free, 1)
	check(a and a.perHour == 6000 and a.basis == "sessions", "the real gold an hour as an activity")
	local now = 1000 * 86400
	local old = {}
	for i = 0, 99 do old[#old + 1] = G.MakeCheckpoint(now - i * 10 * 86400, 30, 1, nil, 0) end
	local kept = G.Keep(old, now)
	check(#kept == 40 and kept[1].at < kept[2].at, "kept: 400 days, oldest first")
	local fa = G.FarmActivity("farm:c1", "farm", 120, 912, 16, 815, "measured_here")
	check(fa.perHour == 120 * 912 and fa.cap == 8 and fa.after == 120 * 815 and fa.cashDays == 1, "a farm spot at the player's pace")
	local hour = G.PlanDay({ fa }, 0, 0, 60, true, nil, nil)
	check(G.Round(hour[1].gold) == ns.Farming.PerHour({ { n = 120, seconds = 3600, per_kill = 912, cap_kills = 16, after_cap = 815 } }), "an hour of it is the session's gold an hour")
end

-- -------------------------------------------------------------- the game
local guid = UnitGUID("player")
mock.player.money = 1
mock.player.level = 38
mock.position = { map = 1429, x = 0.4125, y = 0.655, name = "Elwynn Forest" }

do
	local c = db.characters[guid]
	check(c and c.goal == nil, "no goal: nothing saved")
	check(G.Get() == nil and G.Plan() == nil and G.Odds() == nil and #G.Next() == 0, "no goal: no plan, no odds, no steps")
	check(G.Set(123, 7, "usual") == true, "any target in copper: the presets give it")
	G.Clear()
	check(not G.Set(100 * GOLD, 10, "usual"), "only the deadlines offered")
	check(not G.Set(100 * GOLD, 7, "lots"), "only the time chips")
	check(G.Set(100 * GOLD, 7, "usual"), "100 g in a week, the usual time")
	local g = G.Get()
	check(g.target == 100 * GOLD and g.days == 7 and g.daysLeft == 7 and g.minutes == 45 and not g.measured and g.reserve == 0.25, "the goal as set")
	check(type(c.goal.open) == "table" and c.goal.open.g == 1, "a session opened with the gold of now")

	-- The world catalogue: the farm spots of the level, none measured.
	ns.World.Ensure()
	ns.Touch()
	local acts = G.Activities()
	local farms = 0
	for _, a in ipairs(acts) do
		if a.rep == "hourly" then
			farms = farms + 1
			check(a.perHour == nil and a.basis == "unmeasured" and has(a.src, "non ancora misurato"), "no pace: no figure, said so: " .. a.key)
		end
	end
	check(farms >= 3, "the spots of the character's level: " .. farms)
	local o = G.Odds()
	check(o and not o.measurable, "nothing measured: no odds")
	local steps = G.Next()
	check(#steps >= 1 and steps[1].measure and has(steps[1].text, "Misura"), "the first step measures: " .. tostring(steps[1] and steps[1].text))

	-- The pace on spots never farmed: a session of two weeks ago weighs a
	-- quarter (zero.rs `recent_sessions_count_more_in_the_pace_elsewhere`
	-- has the same figures), and under ten real minutes there is none.
	local function session(days, seconds, kills)
		local at = mock.now - days * 86400
		return { m = 1429, at = at - seconds, e = at, s = seconds, c = 0, k = kills, src = { c990701 = kills .. ";0;" } }
	end
	c.farm = { s = { session(14, 1800, 30), session(0, 1800, 60) } }
	check(math.abs((G.Pooled().c or 0) - 108) < 1e-6, "recent sessions count more: " .. tostring(G.Pooled().c))
	c.farm = { s = { session(14, 1800, 30) } }
	ns.Touch()
	check(math.abs((G.Pooled().c or 0) - 60) < 1e-6, "an old session alone is still the pace: " .. tostring(G.Pooled().c))
	c.farm = { s = { session(0, 300, 10) } }
	ns.Touch()
	check(G.Pooled().c == nil, "five minutes are no pace")
	-- A session of another level: one of level 28 weighs a quarter at 38
	-- (half every five levels), one whose level was not kept weighs whole.
	local young = session(0, 1800, 30)
	young.l = 28
	c.farm = { s = { young, session(0, 1800, 60) } }
	ns.Touch()
	check(math.abs((G.Pooled(38).c or 0) - 108) < 1e-6 and math.abs((G.Pooled(28).c or 0) - 90) < 1e-6, "sessions near the character's level count more: " .. tostring(G.Pooled(38).c))

	-- The player's own pace on the wolf.
	c.farm = { s = { { m = 1429, at = mock.now - 4000, e = mock.now - 2600, s = 1392, c = 18745, k = 23, src = { c990701 = "23;18745;" } } },
		t = { c990701 = "23;1392;1;0;" .. mock.now .. ";" } }
	ns.Touch()
	acts = G.Activities()
	local wolf, other
	for _, a in ipairs(acts) do
		if a.key == "farm:c990701" then wolf = a end
		if a.rep == "hourly" and a.key ~= "farm:c990701" and a.kind == "farm" then other = a end
	end
	check(wolf and wolf.basis == "measured_here" and wolf.perHour and wolf.perHour > 0 and has(wolf.src, "il tuo ritmo qui"), "the wolf at the player's pace: " .. tostring(wolf and wolf.src))
	check(other == nil, "a spot never farmed is no part of the plan: " .. tostring(other and other.key))
	-- The ogre in Westfall may pay more: an offer, beside the odds.
	local offer = G.Offer()
	check(offer and offer.key == "c990704" and offer.basis == "yours" and offer.hour * ns.World.SURE.yours > wolf.perHour, "a spot nearby that may pay more: offered: " .. tostring(offer and offer.key))
	check(has(G.OfferText("en"), "Nearby may pay more: Demo Ogre (") and has(table.concat(G.Lines("en"), "\n"), "· try it for 10 minutes"), "in words, in /ac goal: " .. tostring(G.OfferText("en")))
	o = G.Odds()
	check(o and o.measurable and o.tenths >= 0 and o.tenths <= 10 and #o.by_day >= 7, "measured: the odds by day")
	steps = G.Next()
	check(#steps >= 1 and steps[1].place == "farm" and not steps[1].measure and steps[1].minutes <= 30, "the first step farms a block of the usual chip: " .. tostring(steps[1] and steps[1].text))

	-- Twenty-three kills say the pace within a quarter or so, and the
	-- odds count it; and the minutes really farmed of those of a session.
	check(wolf.doubt == G.PaceDoubt(23) and wolf.doubt > 0.2 and wolf.doubt < 0.3, "how sure twenty-three kills make the pace: " .. tostring(wolf.doubt))
	local input = G.State()
	check(input.active == G.ActiveShare(1392, 1400) and input.active > 0.95, "23 minutes without a pause: nearly all farmed: " .. tostring(input.active))
	local wolves = c.farm
	c.farm = { s = { { m = 1429, at = mock.now - 4600, e = mock.now - 2600, s = 1392, c = 18745, k = 23, src = { c990701 = "23;18745;" } } }, t = wolves.t }
	ns.Touch()
	input = G.State()
	check(input.active < 0.85 and input.active > 1392 / 2000, "ten minutes of the thirty-three not farming: " .. tostring(input.active))
	c.farm = wolves
	ns.Touch()
	-- The odds with a pace of twelve kills against five hours of them: less
	-- sure both ways; a pause now and then lowers them.
	do
		local function p(target, counted, active)
			local s = G.Input({ G.FarmActivity("farm:c1", "farm", 72, 800, nil, 0, "measured_here", counted) }, 1, target, 14, 60)
			s.active = active or 1
			return G.Simulate(s).p
		end
		check(p(35 * GOLD, 350) > 0.9 and p(35 * GOLD, 12) < p(35 * GOLD, 350) - 0.03, "a goal within reach: less sure on ten minutes: " .. p(35 * GOLD, 12) .. " " .. p(35 * GOLD, 350))
		check(p(130 * GOLD, 350) < 0.15 and p(130 * GOLD, 12) > p(130 * GOLD, 350) + 0.03, "one out of reach: not ruled out yet: " .. p(130 * GOLD, 12) .. " " .. p(130 * GOLD, 350))
		check(p(75 * GOLD, 350, 0.85) < p(75 * GOLD, 350) - 0.1, "15 minutes in a hundred not farming: " .. p(75 * GOLD, 350, 0.85) .. " " .. p(75 * GOLD, 350))
	end

	-- /ac goal, in Italian and in English.
	ns.SetLanguage("it")
	mock.printed = {}
	ns.Goal.Command("")
	local said = table.concat(mock.printed, "\n")
	check(has(said, "Obiettivo: 100g in 7 giorni") and has(said, "Entro la scadenza:") and has(said, "Prossimi passi:"), "/ac goal in Italian: " .. said)
	local en = table.concat(G.Lines("en"), "\n")
	check(has(en, "Goal: 100g in 7 days") and has(en, "By the deadline:") and has(en, "Next steps:"), "and in English: " .. en)
	-- Presets by word.
	mock.printed = {}
	ns.Goal.Command("250 month long")
	g = G.Get()
	check(g.target == 250 * GOLD and g.days == 30 and g.chip == "long" and g.minutes == 90, "/ac goal 250 month long")
	ns.Goal.Command("next")
	check(G.Get().target == 100000, "/ac goal next: the next round amount above 1 copper (10 g)")
	mock.printed = {}
	ns.Goal.Command("lots of gold")
	check(G.Get().target == 100000, "words it does not know change nothing")
	-- Reached: said, as the card says it; no odds, no steps.
	mock.player.money = 12 * GOLD
	ns.Touch()
	local reached = table.concat(G.Lines("en"), "\n")
	check(has(reached, "Goal reached: 10g") and not has(reached, "Likely") and not has(reached, "within 0 days") and not has(reached, "Next steps"),
		"/ac goal with the gold there: reached, as the card says: " .. reached)
	mock.player.money = 1
	ns.Touch()
end

-- The checkpoint: a session ends at logout and is checked at the next
-- login; a reload goes on with it.
do
	local c = db.characters[guid]
	local open = c.goal.open
	mock.player.money = 1 + 3 * GOLD
	local day = math.floor(mock.now / 86400)
	c.play = c.play or {}
	c.play[day] = string.format("%d:0:0:0:0:0:0:0:0", (open.s or 0) + 1800)
	local live = G.Checkpoint()
	check(live and math.abs(live.minutes - 30) < 1e-9 and live.gold == 3 * GOLD, "the session so far: 30 minutes, +3 g")
	check(open.r and open.r > 0 and live.planned == G.Round(open.r * 30 / 60), "the plan's gold for those minutes, from the first plan of the session: " .. tostring(open.r))
	-- A reload: the same session.
	mock.fire("PLAYER_LOGOUT")
	mock.fire("PLAYER_LOGIN")
	mock.fire("PLAYER_ENTERING_WORLD", false, true)
	check(c.goal.open == open and #G.Checkpoints() == 0, "a reload goes on with the session")
	-- A logout, then a login an hour later.
	mock.fire("PLAYER_LOGOUT")
	mock.now = mock.now + 3600
	mock.fire("PLAYER_LOGIN")
	mock.fire("PLAYER_ENTERING_WORLD", true, false)
	local cps = G.Checkpoints()
	check(#cps == 1 and math.abs(cps[1].minutes - 30) < 1e-9 and cps[1].gold == 3 * GOLD, "a login: the last session checked")
	check(cps[1].planned == live.planned and G.Realised().sessions == 1, "with what the plan expected of it")
	check(c.goal.open.r == nil, "the new session's plan comes with its first plan, not at login")
	check(type(c.goal.cp[1]) == "string" and #c.goal.cp[1] < 40, "kept small: " .. tostring(c.goal.cp[1]))
	check(c.goal.open ~= open and c.goal.open.g == 1 + 3 * GOLD, "and a new one opened")
	local r = G.Realised()
	check(r.pace_hour == 6 * GOLD, "the real gold an hour of play: " .. tostring(r.pace_hour))
	-- Who makes seven tenths of the plan, session after session: the plan's
	-- figures come down to that, not half way (each session was checked
	-- against figures the ones before had already lowered).
	c.goal.cp, c.goal.open = nil, nil
	mock.player.money = 1
	G.OnEnter(true, false)
	ns.Touch()
	local plan = ns.Goal.Plan()
	local whole = plan.today_gold * 60 / plan.today_minutes
	for _ = 1, 30 do
		mock.now = mock.now + 60
		ns.Touch()
		G.Plan()
		day = math.floor(mock.now / 86400)
		c.play[day] = string.format("%d:0:0:0:0:0:0:0:0", (c.goal.open.s or 0) + 1800)
		mock.player.money = 1 + math.floor(0.7 * whole / 2)
		G.OnLogout()
		mock.player.money = 1
		G.OnEnter(true, false)
	end
	r = G.Realised()
	check(r.sessions == 30 and math.abs(r.observed - 0.7) < 0.01 and math.abs(r.factor - (30 * 0.7 + 7) / 37) < 0.01, "thirty sessions at 70% of the plan: " .. tostring(r.observed) .. " " .. tostring(r.factor))
	G.Clear()
	check(c.goal == nil, "cleared: nothing kept")
end

-- What the pages call: the presets' amounts, the deadline kept when only
-- the play time changes, the odds spread over frames with the same draws.
do
	G.Clear()
	mock.player.money = 1
	local function list() local out = {} for i, v in ipairs(G.Amounts()) do out[i] = v / GOLD end return table.concat(out, " ") end
	check(list() == "10 50 100 250 500", "1 copper: the next round amount, then the presets: " .. list())
	mock.player.money = 50 * GOLD
	check(list() == "100 250 500", "50g: only what is above it: " .. list())
	mock.player.money = 2000 * GOLD
	check(list() == "2500 5000 10000", "2,000g: the next round amounts, three of them: " .. list())
	mock.player.money = 1
	local c = db.characters[guid]
	G.Set(100 * GOLD, 7, "usual")
	local at = c.goal.at
	mock.now = mock.now + 86400
	G.Set(100 * GOLD, 7, "long")
	check(c.goal.at == at and G.Get().daysLeft == 6 and G.Get().chip == "long", "another play time: the deadline stays where it was")
	G.Set(100 * GOLD, 14, "long")
	check(c.goal.at == mock.now and G.Get().daysLeft == 14, "another deadline: from now")
	mock.now = mock.now + 15 * 86400
	check(G.Get().daysLeft == 0, "its deadline passed")
	G.Set(100 * GOLD, 14, "long")
	check(c.goal.at == mock.now and G.Get().daysLeft == 14, "the same goal set again after its deadline: from now")
	-- Spread over frames: a pause between paths changes no draw.
	local input = G.Input(atLevel(45, true, true), 1, 100 * GOLD, 14, 45)
	input.reserve, input.seed = 0.25, 7
	local whole = G.Simulate(input)
	local pauses = 0
	input.pause = function() pauses = pauses + 1 end
	local spread = G.Simulate(input)
	local same = #whole.by_day == #spread.by_day and whole.p == spread.p and whole.likely_day == spread.likely_day
	for i, v in ipairs(whole.by_day) do same = same and spread.by_day[i] == v end
	check(same and pauses > 0, "the odds worked out with pauses: the same by every day (" .. pauses .. " pauses)")
	G.Clear()
end

-- A save edited by hand: a field of the goal that is not a number. The
-- goal is then no goal, a session going on that is not one is dropped,
-- the session card's goal line leaves out what it cannot read; never an
-- error, raised or caught.
do
	local c = db.characters[guid]
	mock.player.money = 1
	local day = math.floor(mock.now / 86400)
	local before = ns.ErrorCounts()
	local raised = {}
	local function each(label)
		local calls = {
			Get = function() return G.Get() end, Card = function() return G.Card() end, BarText = function() return G.BarText() end,
			Checkpoint = function() return G.Checkpoint() end, SessionSummary = function() return G.SessionSummary() end,
			Lines = function() return G.Lines() end, Steps = function() return G.Steps() end, Plan = function() return G.Plan() end,
			Command = function() return G.Command("") end, Hud = function() return ns.Hud.GoalLine() end, Recap = function() return ns.Recap.Goal() end,
		}
		for name, f in pairs(calls) do
			local ok, err = pcall(f)
			if not ok then raised[#raised + 1] = label .. " " .. name .. ": " .. tostring(err) end
		end
		-- The logout and the next login (G.OnLogout, R.Fold, G.OnEnter).
		mock.fire("PLAYER_LOGOUT")
		mock.now = mock.now + 60
		mock.fire("PLAYER_LOGIN")
		mock.fire("PLAYER_ENTERING_WORLD", true, false)
	end
	local function set(goal)
		c.goal = goal
		G.Forget()
		ns.Touch()
	end
	for i, goal in ipairs({
		{ t = "1000000", d = 7, at = mock.now }, { t = 1000000, d = "7", at = mock.now }, { t = 1000000, d = 7, at = "x" },
		{ t = 1000000, d = 7 }, { t = {}, d = 7, at = mock.now, open = { g = 1, d = day, s = 0 } },
	}) do
		set(goal)
		check(G.Get() == nil and G.Card().state == "none" and G.BarText() == nil and G.Checkpoint() == nil and G.Steps() == nil, "a goal of the wrong type " .. i .. ": no goal")
		each("goal " .. i)
	end
	for i, open in ipairs({
		{ g = 1, d = "x", s = 0 }, { g = 1, d = day, s = "y" }, { g = "z", d = day, s = 0 }, { g = 1, d = day, s = 0, r = "fast" },
		{ g = 1, d = day, s = 0, seen = "x", g1 = 5, sec = 60 }, { d = day, s = 0 }, "y",
	}) do
		set({ t = 1000000, d = 7, at = mock.now, chip = "usual", open = open, cp = { "garbage", 5, {} } })
		check(G.Get() ~= nil and G.Checkpoint() == nil and c.goal.open == nil, "a session going on of the wrong type " .. i .. ": dropped, the goal kept")
		each("open " .. i)
		check(type(c.goal) == "table" and type(c.goal.open) == "table" and type(c.goal.open.d) == "number", "and a new one opened at the next login " .. i)
	end
	-- The session card's goal line kept at a logout, edited.
	G.Clear()
	c.recap = { d = day, g = 0, pending = true, at = mock.now, goal = { real = "x", planned = "y", deadline = tostring(mock.now + 86400), p = 0.5, target = {}, likely = "z" } }
	local ok, err = pcall(ns.Recap.Pending)
	if not ok then raised[#raised + 1] = "recap: " .. tostring(err) end
	ok, err = pcall(G.SessionText, c.recap.goal or {}, "en")
	if not ok then raised[#raised + 1] = "session text: " .. tostring(err) end
	if ns.Recap.frame then ns.Recap.frame:Hide() end
	c.recap = nil
	check(#raised == 0, "nothing raised: " .. table.concat(raised, " | "))
	check(ns.ErrorCounts() == before, "nothing caught either: " .. (ns.ErrorCounts() - before) .. " errors recorded")
	G.Clear()
end

-- ------------------------------------- today is the player's own day
-- An evening of play in California (UTC-8) runs past midnight UTC: its time
-- is that evening's, and the next morning starts from none.
do
	local clock, now, P = date, mock.now, ns.Play
	date = function(fmt, t) return os.date("!" .. fmt, (t or mock.now) - 8 * 3600) end
	local day = (math.floor(mock.now / 86400) + 3) * 86400 + 8 * 3600 -- a midnight there
	local c = ns.Char()
	local function play(hour, minutes)
		mock.now = day + hour * 3600
		P.last = mock.now
		for _ = 1, minutes / 5 do
			mock.now = mock.now + 300
			P.Tick()
		end
	end
	G.Set(200 * GOLD, 14, "usual")
	play(9, 5)
	check(not select(2, G.Next()), "the morning: time left")
	play(15.5, 25)
	play(16.25, 25)
	check(P.TodaySeconds(c) == 55 * 60 and P.Day(c).seconds < 55 * 60, "across midnight UTC: one day, " .. P.TodaySeconds(c) / 60 .. " min")
	play(19, 10)
	check(select(2, G.Next()), "the evening: today's time is used up")
	day = day + 86400
	play(9, 5)
	check(P.TodaySeconds(c) == 300 and not select(2, G.Next()), "the next morning: today's time starts again: " .. P.TodaySeconds(c) / 60 .. " min")
	-- A record written before this one was kept: the day so far as it says.
	c.playToday = nil
	check(P.TodaySeconds(c) == P.Day(c).seconds, "a save of an older version goes on from its own record")
	G.Clear()
	date, mock.now, P.last = clock, now, nil
end

io.write(string.format("goal tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
