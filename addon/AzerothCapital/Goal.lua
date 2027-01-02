-- Azeroth Capital — «Obiettivo da zero» / "Goal from nothing": a gold
-- goal for a character that may have 1 copper («100 g in una settimana»),
-- how likely it is before starting and by which day it is likely, then
-- the next steps all the way. For such a player the limit is time and
-- level, not capital: the plan gives out play time as well as gold, up a
-- capital ladder (zero-gold activities first, then merchants, crafts, the
-- auction house). docs/GOAL.md says how, and what it cannot see.
--
-- The rules are the engine's (capital-core ladder.rs), the same numbers
-- and the same draws, checked on fixtures/parity.lua's `goal_*` cases:
-- the addon alone gives the same odds as the app. It works without the
-- app (the addon's own prices: scans, searches, history) and with it (the
-- app's prices and plan, read through the same sources as Today).
--
-- What the odds rest on does not change with where the character stands:
-- the spots it farmed (Sessions.lua, wherever they are, at its faction's
-- prices), or what its sessions with a goal really made. Nothing farmed
-- yet: no odds, a place to farm for ten minutes. A spot nearby that may
-- pay more is an offer beside them (G.Offer), counted once it is farmed.
--
-- What the rest of the addon calls (nothing here draws a window):
--
--   G.Set(target, days, chip)   the goal: `target` copper (G.TARGETS or
--                               G.NextRound), `days` one of G.DEADLINES,
--                               `chip` "short" | "usual" | "long" (Today's
--                               time chips). Presets only: never a typed
--                               number. Returns true when set.
--   G.Clear()                   no goal (the checkpoints stay).
--   G.FromApp()                 the goal set or cleared in the app
--                               (AppData.lua), when newer than the one
--                               kept here: at each login and /reload.
--   G.Get()                     { target, days, chip, at, deadline,
--                               daysLeft, minutes, measured (the chip's
--                               minutes are the player's own), share (of
--                               days played), reserve } or nil.
--   G.Activities()              what the character can do now, each an
--                               activity of ladder.rs with `what`, `where`,
--                               `src` (where its numbers come from, in
--                               words) and what Today's row has.
--   G.Plan()                    the ladder: { today (blocks: key, minutes,
--                               gold or nil when it measures, capital,
--                               activity), today_gold, today_minutes,
--                               stages ({ rung, day, cash, key, per_hour }),
--                               projection, mean_day, measure } or nil.
--   G.Odds(force)               { p, tenths, by_day, likely_day,
--                               median_day, measurable } or nil: the Monte
--                               Carlo of G.PATHS paths, kept until the goal,
--                               the day or the checkpoints change (at most
--                               every G.ODDS_EVERY seconds for the gold).
--   G.Lever(force)              { levers (each { lever, profession, chip,
--                               minutes, odds }, the best first), best (the
--                               one that helps, or nil) }: on demand.
--   G.Next(n)                   the next `n` (G.STEPS) steps now, each one
--                               trip { place, keys, minutes, gold, capital,
--                               measure, text }: worked out again after
--                               every action (gold, bags, minutes played),
--                               so they refill as each is done. `over`
--                               (second value): the day's time is used.
--   G.Checkpoint()              the session so far: { minutes, gold,
--                               planned, rate } (nil without a goal).
--   G.Checkpoints()             the sessions checked, oldest first, and
--                               G.Realised(): what they say (realisation).
--   G.Shown()                   what a page shows of the odds and the
--                               lever without working anything out, and
--                               G.Work(): the work asked for, spread over
--                               the next frames out of combat (a page
--                               drawn never calls G.Odds or G.Lever).
--   G.Steps()                   the next steps for the pages, once per
--                               change: { steps, over, acts }; nil without
--                               a goal under way.
--   G.Card(lang)                the goal as Today's card, the bar and the
--                               welcome show it: its state, its line, the
--                               lever's line, how far it is, the steps.
--   G.Presets(lang), G.Amounts()  the chips a goal is chosen from.
--   G.BarText(lang)             the bar's goal line and how far it is.
--   G.Offer()                   a spot nearby that may make more than the
--                               player's best (a row of W.FarmSpots), nil
--                               without: never part of the odds.
--   G.SessionSummary(kept), G.SessionText(s, lang)
--                               the session against the plan and the
--                               goal's odds now, for its summary card.
--   G.WhenText(t, lang), G.PercentText(p, lang)
--                               a day and a chance as the pages say them.
--   G.Lines(lang)               the goal in a few lines of text (/ac goal).
--   G.Command(rest)             /ac goal [50|100|250|500|next]
--                               [week|2weeks|month] [short|usual|long],
--                               /ac goal clear.
--
-- Saved on the character (`goal`): t (target), d (days), chip, at (when
-- set), cp (the checkpoints: "at:minutes×10:gold:planned:planned minutes",
-- the last G.KEEP within G.KEEP_DAYS), open (the session going on: its
-- start, gold, the day and seconds played then, the plan's rate). Nothing
-- is saved without a goal, but when it was last cleared (`goalOff`).
--
-- Nothing here buys, posts, crafts or moves the character: each step says
-- what and where, and every purchase, post and craft stays the player's
-- click on the game's own button.

local _, ns = ...
local G = {}
ns.Goal = G

local floor, huge = math.floor, math.huge
local function num(v) return tonumber(v) or 0 end
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
local function finite(v) return type(v) == "number" and v == v and v ~= huge and v ~= -huge end

-- ------------------------------------------------------------ constants
-- The same as ladder.rs (see its docs for each).
G.TARGETS = { 50, 100, 250, 500 } -- gold
G.DEADLINES = { 7, 14, 30 }        -- days
G.STEPS, G.PATHS, G.HORIZON, G.LIKELY = 3, 500, 120, 0.8
G.SHRINK, G.MIN_SESSION, G.MIN_PACE = 7, 5, 10
G.KEEP, G.KEEP_DAYS, G.MIN_PLAY_DAYS = 60, 400, 7
G.DAY_SD, G.MEASURE = 0.22, 10
G.DOUBT, G.DOUBT_LEAST, G.ELSEWHERE = 1.5, 0.1, 10
G.ACTIVE, G.ACTIVE_WEIGHT = 0.92, 1800
G.M = 2147483647
-- The time chips: the stated minutes a day until a week of play is
-- measured (20, 45, 90), the quantile of the player's own minutes
-- a day then, a farming step's longest block, the next chip up.
G.CHIPS = {
	short = { minutes = 20, q = 0.25, step = 20, up = "usual" },
	usual = { minutes = 45, q = 0.5, step = 30, up = "long" },
	long = { minutes = 90, q = 0.75, step = 45 },
}
G.RUNGS = { zero = 0, merchant = 1, craft = 2, trade = 3 }
G.RUNG_NAMES = { [0] = "zero", "merchant", "craft", "trade" }
G.PLACES = { farm = 0, merchant = 1, auction = 2, craft = 3, bank = 4 }

-- ------------------------------------------------------------ the rules

-- The quantile `q` of a list (linear between the two nearest), as
-- calibration.rs `quantile`.
function G.Quantile(list, q)
	local v = {}
	for _, x in ipairs(list) do v[#v + 1] = x end
	table.sort(v)
	local n = #v
	if n == 0 then return 0 end
	if n == 1 then return v[1] end
	local x = clamp(q, 0, 1) * (n - 1)
	local i = floor(x)
	local j = math.min(i + 1, n - 1)
	return v[i + 1] + (v[j + 1] - v[i + 1]) * (x - i)
end

-- The minutes a day a chip gives, and whether they are the player's own:
-- with G.MIN_PLAY_DAYS days played (`days`: the minutes of each), the
-- chip's quantile of them; else its stated minutes.
function G.ChipMinutes(chip, days)
	local c = G.CHIPS[chip] or G.CHIPS.usual
	local played = {}
	for _, m in ipairs(days or {}) do
		if finite(m) and m > 0 then played[#played + 1] = m end
	end
	if #played < G.MIN_PLAY_DAYS then return c.minutes, false end
	return G.Quantile(played, c.q), true
end

-- The share of days played, nil before G.MIN_PLAY_DAYS days are known.
function G.PlayShare(known, played)
	known, played = num(known), num(played)
	if known < G.MIN_PLAY_DAYS then return nil end
	return clamp(math.min(played, known) / known, 0, 1)
end

-- The next round amount strictly above `gold` (copper): 10, 25, 50, 100,
-- 250, 500, 1 000 g and on.
function G.NextRound(gold)
	gold = num(gold)
	local base = 10
	while true do
		for _, m in ipairs({ 10, 25, 50 }) do
			local v = base / 10 * m * 10000
			if v > gold then return v end
		end
		if base > 1000000000 then return gold + 1 end
		base = base * 10
	end
end

function G.RungOf(kind)
	if kind == "resale" or kind == "vendor" or kind == "restock" then return 1 end
	if kind == "craft" or kind == "cooldown" then return 2 end
	if kind == "flip" or kind == "carry" or kind == "disenchant" or kind == "deal" then return 3 end
	return 0
end

function G.LegsOf(kind)
	if kind == "farm" or kind == "gather" or kind == "fish" then return { "farm", "merchant" } end
	if kind == "junk" or kind == "vendor_sell" then return { "merchant" } end
	if kind == "sell" then return { "auction" } end
	if kind == "resale" or kind == "restock" then return { "merchant", "auction" } end
	if kind == "vendor" then return { "auction", "merchant" } end
	if kind == "craft" or kind == "cooldown" or kind == "disenchant" then return { "auction", "craft", "auction" } end
	if kind == "bank" then return { "bank" } end
	return { "auction", "auction" }
end

-- How far a farm's gold an hour may be from what it will be (the spread of
-- its logarithm), after `counted` kills, nodes or casts: a dozen of them,
-- ten minutes, say it within a third; a few hundred within a tenth
-- (ladder.rs `pace_doubt`). 0 when nothing says how many.
function G.PaceDoubt(counted)
	counted = num(counted)
	if not (finite(counted) and counted > 0) then return 0 end
	return math.sqrt(G.DOUBT / counted + G.DOUBT_LEAST * G.DOUBT_LEAST)
end

-- The share of the minutes of play really farmed (a pace is an active
-- hour's): the sessions' active seconds over those from their first event
-- to their last, weighed with half an hour of G.ACTIVE (ladder.rs
-- `active_share`).
function G.ActiveShare(active, span)
	active = math.max(num(active), 0)
	span = math.max(num(span), active)
	return (active + G.ACTIVE * G.ACTIVE_WEIGHT) / (span + G.ACTIVE_WEIGHT)
end

-- An activity that goes on as long as there is time (farming).
function G.Hourly(key, kind, perHour)
	return { key = key, kind = kind, rung = G.RungOf(kind), rep = "hourly", basis = perHour and "measured_here" or "unmeasured",
		perHour = perHour, after = 0, min = G.MEASURE, capHour = 0, unit = 0, cashDays = 0, market = 1,
		legs = { "farm", "merchant" }, evidence = 0, doubt = 0 }
end

-- A batch: `gold` of profit in `minutes`, tying up `capital` until its
-- gold is back (the next day), `unit` to start; any part of it the gold
-- pays for can be done.
function G.Batch(key, kind, rep, gold, minutes, capital, unit)
	minutes = math.max(num(minutes), 1)
	capital = math.max(num(capital), 0)
	local legs = G.LegsOf(kind)
	-- A craft of materials already held: no purchase first.
	if capital <= 0 and (kind == "craft" or kind == "cooldown" or kind == "disenchant") then table.remove(legs, 1) end
	return { key = key, kind = kind, rung = G.RungOf(kind), rep = rep, basis = "prices", perHour = num(gold) * 60 / minutes,
		cap = minutes, after = 0, min = 0, capHour = capital * 60 / minutes, unit = math.max(num(unit), 0),
		cashDays = capital > 0 and 1 or 0, market = 1, legs = legs, evidence = 0, doubt = 0 }
end

-- A farm spot at a pace (nil: not measured) that `counted` kills say, as
-- ladder.rs `farm_activity`.
function G.FarmActivity(key, kind, pace, perKill, capKills, afterCap, basis, counted)
	local a = G.Hourly(key, kind, nil)
	perKill, afterCap = math.max(num(perKill), 0), math.max(num(afterCap), 0)
	if capKills and perKill > 0 then a.market = clamp((perKill - afterCap) / perKill, 0, 1) else a.market = 1 end
	a.cashDays = a.market > 0 and 1 or 0
	if finite(pace) and pace > 0 then
		a.basis = basis
		a.doubt = G.PaceDoubt(counted)
		a.perHour = pace * perKill
		if capKills then
			a.cap = capKills / pace * 60
			a.after = pace * afterCap
		end
	end
	return a
end

-- What lots put on sale really fetched over what was expected, and when:
-- ladder.rs `LOTS` (7,296 lots of two European houses through the hours
-- that followed). { the share of the lots up to and with this row,
-- fetched, back on the day expected, on the day after }, the worst first.
G.LOTS = {
	{ 0.02, 0.40, 0.16, 0.29 },
	{ 0.05, 0.68, 0.32, 0.48 },
	{ 0.10, 0.81, 0.41, 0.46 },
	{ 0.20, 0.90, 0.62, 0.32 },
	{ 0.35, 0.96, 0.82, 0.16 },
	{ 0.50, 0.99, 0.92, 0.08 },
	{ 1.00, 1.00, 1.00, 0.00 },
}
G.LOT_MEAN = 0.9514 -- what a lot fetches on average
G.TIME_VALUES = { 0, 0.15 } -- ladder.rs `TIME_VALUES`
G.SOON_DAYS = 3 -- ladder.rs `SOON_DAYS`

-- The lot at `u` (0 to 1).
function G.Lot(u)
	local L = G.LOTS
	for i = 1, #L do if u < L[i][1] then return L[i] end end
	return L[#L]
end

-- Whether its gold (all or part) waits for a buyer at auction.
function G.Auctioned(a) return a.cashDays > 0 and num(a.market) > 0 end

-- The days its purchases' gold is tied up (1 without any).
local function daysTied(a)
	return a.capHour > 0 and math.max(a.cashDays, 1) or 1
end

-- Gold an hour at `rate` once its lots fetch what lots do on average.
local function worthOf(a, rate)
	if not G.Auctioned(a) then return rate end
	local m = clamp(a.market, 0, 1)
	return (a.capHour + rate * m) * G.LOT_MEAN + rate * (1 - m) - a.capHour
end

-- The segments of the activities worth something, in the orders a day is
-- planned in (ladder.rs `segments`): by gold an hour, and the purchases
-- first by their return a day on the gold they tie up: whole, and what is
-- left once their time is paid at each of G.TIME_VALUES.
function G.Orders(acts, with)
	local out, any = {}, false
	for i, a in ipairs(acts) do
		local skip = a.needs ~= nil and with ~= a.needs
		local rate = a.perHour
		if not skip and finite(rate) then
			local cap = (finite(a.cap) and a.cap >= 0) and a.cap or nil
			local worth = worthOf(a, rate)
			if rate > 0 then
				any = true
				if worth > 0 then out[#out + 1] = { act = i, rate = rate, worth = worth, minutes = cap or huge, seg = 0, key = a.key, tied = daysTied(a) } end
			end
			if cap and a.rep == "hourly" and finite(a.after) and a.after > 0 then
				-- Past the cap the loot goes to a merchant.
				any = true
				out[#out + 1] = { act = i, rate = a.after, worth = a.after, minutes = huge, seg = 1, key = a.key, tied = daysTied(a) }
			end
		end
	end
	local function tie(x, y)
		if x.key ~= y.key then return x.key < y.key end
		return x.seg < y.seg
	end
	table.sort(out, function(x, y)
		if x.worth ~= y.worth then return x.worth > y.worth end
		return tie(x, y)
	end)
	local rets, free, farm = {}, {}, 0
	for _, s in ipairs(out) do
		if acts[s.act].capHour <= 0 then
			free[#free + 1] = s
			if s.minutes == huge then farm = math.max(farm, s.worth) end
		end
	end
	if #free < #out then
		local top = out[1].worth
		for k = 0, #G.TIME_VALUES do
			local hour = k == 0 and 0 or farm + (top - farm) * G.TIME_VALUES[k]
			local list, ret = {}, {}
			for _, s in ipairs(out) do
				local cap = acts[s.act].capHour
				if cap > 0 and s.worth > hour then
					list[#list + 1] = s
					ret[s] = (s.worth - hour) / cap / s.tied
				end
			end
			table.sort(list, function(x, y)
				if ret[x] ~= ret[y] then return ret[x] > ret[y] end
				return tie(x, y)
			end)
			for _, s in ipairs(free) do list[#list + 1] = s end
			rets[#rets + 1] = list
		end
	end
	return { rate = out, rets = rets, any = any }
end

function G.Spendable(cash, reserve)
	return floor(math.max(num(cash), 0) * (1 - clamp(num(reserve), 0, 0.95)))
end

function G.Round(x) return floor(x + 0.5) end

-- The blocks of one order into `buf` ({ n, act, min, gold, cap, pos };
-- `worth`: a purchase's for each day its gold is tied up; `short`: the gold
-- ran out before the purchases), reused: no table is made inside the
-- Monte Carlo. ladder.rs `plan_order`.
local function planOrder(segs, acts, cash, reserve, minutes, first, daysLeft, buf)
	for i = 1, buf.n do buf.pos[buf.act[i]] = nil end
	buf.n, buf.short = 0, false
	local worth = 0
	local spend = G.Spendable(cash, reserve)
	local left = math.max(minutes, 0)
	for _, s in ipairs(segs) do
		if left <= 1e-9 then break end
		local a = acts[s.act]
		local skip = (a.rep == "once" and not first)
			or (a.cashDays > 0 and a.capHour > 0 and daysLeft ~= nil and a.cashDays >= daysLeft)
		local at = buf.pos[s.act]
		if not skip and not at and a.unit > 0 and a.unit > spend then skip, buf.short = true, true end
		if not skip then
			local m = math.min(s.minutes, left)
			if a.capHour > 0 and spend / a.capHour * 60 < m then
				m = spend / a.capHour * 60
				buf.short = true
			end
			if m > 1e-9 and (at or not (m < a.min and m < s.minutes)) then
				local gold = s.rate * m / 60
				local capital = a.capHour * m / 60
				spend = math.max(spend - capital, 0)
				left = left - m
				worth = worth + s.worth * m / 60 / s.tied
				if at then
					buf.min[at] = buf.min[at] + m
					buf.gold[at] = buf.gold[at] + gold
					buf.cap[at] = buf.cap[at] + capital
				else
					local k = buf.n + 1
					buf.n = k
					buf.act[k], buf.min[k], buf.gold[k], buf.cap[k] = s.act, m, gold, capital
					buf.pos[s.act] = k
				end
			end
		end
	end
	buf.worth = worth
	return buf
end

local function newBuf() return { n = 0, act = {}, min = {}, gold = {}, cap = {}, pos = {}, worth = 0, short = false } end

-- The day's blocks in each order; those worth the most (the first on a
-- tie), by gold an hour alone with gold for everything: ladder.rs
-- `plan_segs`. `a` and `b` take turns.
local function planSegs(orders, acts, cash, reserve, minutes, first, daysLeft, a, b)
	planOrder(orders.rate, acts, cash, reserve, minutes, first, daysLeft, a)
	if not a.short then return a end
	local rets = orders.rets
	for i = 1, #rets do
		planOrder(rets[i], acts, cash, reserve, minutes, first, daysLeft, b)
		if b.worth > a.worth then a, b = b, a end
	end
	return a
end

local function blocks(buf, acts)
	local out = {}
	for i = 1, buf.n do
		local a = acts[buf.act[i]]
		out[i] = { activity = buf.act[i], key = a.key, minutes = buf.min[i], gold = buf.gold[i], capital = buf.cap[i] }
	end
	return out
end

-- A day's plan (ladder.rs `plan_day`): blocks { activity, key, minutes,
-- gold, capital }.
function G.PlanDay(acts, cash, reserve, minutes, first, with, daysLeft)
	return blocks(planSegs(G.Orders(acts, with), acts, cash, reserve, minutes, first, daysLeft, newBuf(), newBuf()), acts)
end

-- Whether what goes on as long as there is time has a figure: a spot
-- farmed, or the player's sessions (ladder.rs `measured`). Without one
-- there are no odds: a plan of what can be done once says nothing of the
-- days ahead.
function G.Measured(acts)
	for _, a in ipairs(acts) do
		if a.rep == "hourly" and a.perHour ~= nil and a.needs == nil then return true end
	end
	return false
end

-- The activity a block measures, when nothing to farm is measured.
function G.ToMeasure(acts)
	if G.Measured(acts) then return nil end
	-- (Of those not measured, the one farmed for longest already; else the
	-- first.)
	local spots = ns.Farming and ns.Farming.Spots and ns.Farming.Spots() or {}
	local best, most
	for i, a in ipairs(acts) do
		if a.rep == "hourly" and a.perHour == nil and a.needs == nil then
			local spot = spots[tostring(a.key):match("^farm:(.+)$") or ""]
			local done = spot and num(spot.t) or 0
			if not best or done > most then best, most = i, done end
		end
	end
	return best
end

local function leftOn(deadline, day)
	if day < deadline then return deadline - day end
	return nil
end

-- The gold back in the G.SOON_DAYS days after `day` (ladder.rs `soon`).
local function soon(pending, day, ring)
	local g = 0
	for d = 1, G.SOON_DAYS do g = g + pending[(day + d) % ring] end
	return g
end

-- Once the gold and what the goods on sale bring soon make the target,
-- nothing more is bought, as on the last day (ladder.rs `left_for`).
local function leftFor(cash, coming, target, left)
	if cash + coming >= target then return 1 end
	return left
end

local function copy(t)
	local o = {}
	for k, v in pairs(t) do o[k] = v end
	return o
end

-- The activities with the realisation applied (not to the sessions'), and
-- to the farm spots the share of the minutes really farmed.
local function realised(input)
	local f = finite(input.realised) and clamp(input.realised, 0, 3) or 1
	local share = finite(input.active) and clamp(input.active, 0.1, 1) or 1
	local out = {}
	for i, a in ipairs(input.activities) do
		local b = copy(a)
		if b.basis ~= "sessions" then
			if b.perHour ~= nil then b.perHour = b.perHour * f end
			b.after = num(b.after) * f
			if b.rep == "hourly" then
				if b.perHour ~= nil then b.perHour = b.perHour * share end
				b.after = b.after * share
				if b.cap then b.cap = b.cap / share end
			end
		end
		out[i] = b
	end
	return out
end

-- The seed of a goal's draws (ladder.rs `seed_of`).
function G.SeedOf(target, days, salt)
	local t = floor(math.max(num(target), 0) / 100) % 1000000000
	return (12345 + t * 31 + num(days) * 7 + num(salt)) % 2147483646 + 1
end

-- A goal's input (ladder.rs `LadderInput::new`). `played`: the minutes
-- already played today. `onSale`: what the goods on sale now are expected
-- to bring.
function G.Input(acts, cash, target, days, minutes)
	return { activities = acts, cash = cash, target = target, days = days, minutes = minutes, played = 0, onSale = 0, playShare = 1, reserve = 0,
		realised = 1, active = 1, daySd = G.DAY_SD, paths = G.PATHS, seed = G.SeedOf(target, days, 0) }
end

-- The minutes of play on day `day` (0: today, the rest of it: ladder.rs
-- `LadderInput::minutes_on`).
function G.MinutesOn(input, day)
	if day == 0 then return math.max(num(input.minutes) - math.max(num(input.played), 0), 0) end
	return input.minutes
end

local function maxLag(acts)
	local m = 0
	for _, a in ipairs(acts) do m = math.max(m, num(a.cashDays)) end
	return m
end

-- The mean path and today's plan (ladder.rs `ladder`).
function G.Ladder(input)
	local acts = realised(input)
	local orders = G.Orders(acts, input.with)
	local A, B = newBuf(), newBuf()
	local deadline = math.max(num(input.days), 1)
	local onSale = G.Round(math.max(num(input.onSale), 0))
	local left = leftFor(input.cash, onSale, input.target, leftOn(deadline, 0))
	local today = blocks(planSegs(orders, acts, input.cash, input.reserve, input.minutes, true, left, A, B), acts)
	local measure = G.ToMeasure(acts)
	if measure then
		local rest = blocks(planSegs(orders, acts, input.cash, input.reserve, math.max(input.minutes - G.MEASURE, 0), true, left, A, B), acts)
		today = { { activity = measure, key = acts[measure].key, minutes = math.min(G.MEASURE, math.max(input.minutes, 0)), capital = 0 } }
		for _, b in ipairs(rest) do today[#today + 1] = b end
	end
	local todayGold, todayMinutes = 0, 0
	for _, b in ipairs(today) do
		if b.gold then todayGold = todayGold + b.gold end
		todayMinutes = todayMinutes + b.minutes
	end
	local share = clamp(num(input.playShare), 0, 1)
	local cash = math.max(num(input.cash), 0)
	local ring = math.max(maxLag(acts), G.SOON_DAYS) + 1
	local pending = {}
	for i = 0, ring - 1 do pending[i] = 0 end
	-- What is on sale comes back tomorrow.
	pending[1] = onSale
	local stages, have, projection, meanDay = {}, {}, {}, nil
	if cash >= input.target then meanDay = 0 end
	local follow = math.max(num(input.days), 1)
	-- The one-offs on the first day with minutes to play.
	local first = true
	for day = 0, G.HORIZON - 1 do
		-- (Spread over frames where the caller can wait: Want.lua.)
		if type(input.pause) == "function" and day % 8 == 7 then input.pause() end
		local slot = day % ring
		cash = cash + pending[slot]
		pending[slot] = 0
		local minutes = G.MinutesOn(input, day)
		local buf = planSegs(orders, acts, cash, input.reserve, minutes, first, leftFor(cash, soon(pending, day, ring), input.target, leftOn(deadline, day)), A, B)
		first = first and minutes <= 0
		for i = 1, buf.n do
			local a = acts[buf.act[i]]
			if not have[a.rung] then
				have[a.rung] = true
				stages[#stages + 1] = { rung = a.rung, day = day, cash = cash, key = a.key, per_hour = a.perHour or 0 }
			end
			local value = G.Round(buf.gold[i] * share)
			local capital = G.Round(buf.cap[i] * share)
			if a.cashDays == 0 then
				cash = cash + value
			else
				cash = cash - capital
				local s = (day + a.cashDays) % ring
				local back = capital + value
				if G.Auctioned(a) then
					local m = clamp(a.market, 0, 1)
					back = G.Round((capital + value * m) * G.LOT_MEAN + value * (1 - m))
				end
				pending[s] = pending[s] + back
			end
		end
		projection[#projection + 1] = cash
		if meanDay == nil and cash >= input.target then meanDay = day + 1 end
		local idle = buf.n == 0
		if idle then
			for i = 0, ring - 1 do if pending[i] ~= 0 then idle = false end end
		end
		if day + 1 >= follow and (meanDay ~= nil or idle) then break end
	end
	table.sort(stages, function(x, y) return x.rung < y.rung end)
	return { today = today, today_gold = todayGold, today_minutes = todayMinutes, stages = stages, projection = projection,
		mean_day = meanDay, measure = measure }
end

-- The minimal standard generator (ladder.rs `Rng31`): exact in Lua's
-- numbers (the products stay under 2^53).
function G.Rng(seed)
	local s = num(seed) % G.M
	if s == 0 then s = 1 end
	local r = {}
	function r.draw()
		s = (s * 48271) % G.M
		return s
	end
	function r.unit() return r.draw() / G.M end
	function r.normal() return G.InverseNormal(r.unit()) end
	return r
end

-- The inverse of the standard normal (outcome.rs `inverse_normal`).
local IA = { -3.969683028665376e1, 2.209460984245205e2, -2.759285104469687e2, 1.38357751867269e2, -3.066479806614716e1, 2.506628277459239 }
local IB = { -5.447609879822406e1, 1.615858368580409e2, -1.556989798598866e2, 6.680131188771972e1, -1.328068155288572e1 }
local IC = { -7.784894002430293e-3, -3.223964580411365e-1, -2.400758277161838, -2.549732539343734, 4.374664141464968, 2.938163982698783 }
local ID = { 7.784695709041462e-3, 3.224671290700398e-1, 2.445134137142996, 3.754408661907416 }
function G.InverseNormal(p)
	if not finite(p) then p = 0.5 end
	p = clamp(p, 1e-12, 1 - 1e-12)
	local low = 0.02425
	if p < low then
		local q = math.sqrt(-2 * math.log(p))
		return (((((IC[1] * q + IC[2]) * q + IC[3]) * q + IC[4]) * q + IC[5]) * q + IC[6]) / ((((ID[1] * q + ID[2]) * q + ID[3]) * q + ID[4]) * q + 1)
	elseif p <= 1 - low then
		local q = p - 0.5
		local r = q * q
		return (((((IA[1] * r + IA[2]) * r + IA[3]) * r + IA[4]) * r + IA[5]) * r + IA[6]) * q / (((((IB[1] * r + IB[2]) * r + IB[3]) * r + IB[4]) * r + IB[5]) * r + 1)
	end
	local q = math.sqrt(-2 * math.log(1 - p))
	return -(((((IC[1] * q + IC[2]) * q + IC[3]) * q + IC[4]) * q + IC[5]) * q + IC[6]) / ((((ID[1] * q + ID[2]) * q + ID[3]) * q + ID[4]) * q + 1)
end

-- The spread of the market's regime over `k` days (goal.rs `regime_sd`).
local REGIME = { { 0, 0 }, { 1, 0.22 }, { 3, 0.33 }, { 7, 0.59 }, { 14, 0.62 } }
function G.RegimeSD(k)
	if k >= REGIME[5][1] then return REGIME[5][2] end
	for i = 1, 4 do
		local a, b = REGIME[i], REGIME[i + 1]
		if k <= b[1] then
			local t = (k - a[1]) / (b[1] - a[1])
			return a[2] + t * (b[2] - a[2])
		end
	end
	return REGIME[5][2]
end

-- The regime's steps, day 1 first (ladder.rs `regime_steps`).
function G.RegimeSteps(days)
	local out = {}
	for d = 1, days do
		local a, b = G.RegimeSD(d), G.RegimeSD(d - 1)
		out[d] = math.sqrt(math.max(a * a - b * b, 0))
	end
	return out
end

local function tenths(p) return clamp(floor(p * 10 + 0.5), 0, 10) end
G.Tenths = tenths

-- The Monte Carlo (ladder.rs `odds`): all paths walk the days together; a
-- path that has arrived draws no more; each day, in path order, whether
-- it is played, the day's spread and its regime's step; each block sold
-- at auction draws its lot (G.LOTS) from draws of their own (G.LotsSeed).
-- What a farm really makes an hour is not known either after few minutes
-- (G.PaceDoubt): each path draws once how far it is from the figure, for
-- all its days, from draws of their own too (G.PaceSeed).
function G.LotsSeed(seed) return (num(seed) % G.M * 16807 + 1) % G.M end
function G.PaceSeed(seed) return (num(seed) % G.M * 16807 + 2) % G.M end

function G.Simulate(input)
	local acts = realised(input)
	local orders = G.Orders(acts, input.with)
	local paths = math.max(num(input.paths), 1)
	local cash0 = floor(math.max(num(input.cash), 0))
	if not orders.any or not G.Measured(acts) then return { paths = paths, measurable = false, p = 0, tenths = 0, by_day = {} } end
	local deadline = math.max(num(input.days), 1)
	local horizon = math.max(G.HORIZON, deadline)
	if cash0 >= input.target then
		return { p = 1, tenths = 10, by_day = { 1 }, likely_day = 0, median_day = 0, paths = paths, measurable = true }
	end
	local sdD = finite(input.daySd) and clamp(input.daySd, 0, 2) or G.DAY_SD
	local steps = G.RegimeSteps(horizon)
	local share = clamp(num(input.playShare), 0, 1)
	local ring = math.max(maxLag(acts), 1) + G.SOON_DAYS
	local need = math.ceil(G.LIKELY * paths)
	local A, B = newBuf(), newBuf()
	local onSale = G.Round(math.max(num(input.onSale), 0))
	if onSale <= 0 and planSegs(orders, acts, cash0, input.reserve, input.minutes, true, leftOn(deadline, 0), A, B).n == 0 then
		local zeros = {}
		for d = 1, deadline do zeros[d] = 0 end
		return { p = 0, tenths = 0, by_day = zeros, paths = paths, measurable = true }
	end
	local rng = G.Rng(input.seed)
	local lots = G.Rng(G.LotsSeed(input.seed))
	local paces = G.Rng(G.PaceSeed(input.seed))
	local cash, regime, pending, first, arrived, off, really = {}, {}, {}, {}, {}, {}, {}
	for k = 1, paths do
		cash[k], regime[k], first[k], arrived[k] = cash0, 0, true, false
		off[k], really[k] = paces.normal(), {}
		local p = {}
		for i = 0, ring - 1 do p[i] = 0 end
		if onSale > 0 then
			local l = G.Lot(lots.unit())
			local paid = G.Round(onSale * l[2])
			local one = G.Round(paid * l[3])
			local two = math.min(G.Round(paid * l[4]), paid - one)
			p[1], p[2], p[3] = one, two, paid - one - two
		end
		pending[k] = p
	end
	local count, byDay = 0, {}
	-- Spread over frames (G.Work): `pause` waits for the next frame once
	-- this one's share is used; the draws and the result are the same.
	local pause = type(input.pause) == "function" and input.pause or nil
	for day = 0, horizon - 1 do
		local daysLeft = leftOn(deadline, day)
		local minutes = G.MinutesOn(input, day)
		local slot = day % ring
		for k = 1, paths do
			if pause and k % 16 == 0 then pause() end
			if not arrived[k] then
				local pk = pending[k]
				local c = cash[k] + pk[slot]
				pk[slot] = 0
				local played = rng.unit() < share
				local z = rng.normal()
				local zr = rng.normal()
				if day > 0 then regime[k] = regime[k] + steps[day] * zr end
				if played then
					local f = math.exp(sdD * z - sdD * sdD / 2)
					local r = math.exp(regime[k])
					local buf = planSegs(orders, acts, c, input.reserve, minutes, first[k], leftFor(c, soon(pk, day, ring), input.target, daysLeft), A, B)
					for i = 1, buf.n do
						local a = acts[buf.act[i]]
						local m = clamp(a.market, 0, 1)
						local gold = buf.gold[i] * f
						local doubt = num(a.doubt)
						if doubt > 0 then
							local t = really[k][buf.act[i]]
							if not t then
								t = math.exp(doubt * off[k])
								really[k][buf.act[i]] = t
							end
							gold = gold * t
						end
						local capital = G.Round(buf.cap[i])
						if a.cashDays == 0 then
							c = c + G.Round(gold * (1 - m + m * r))
						elseif m <= 0 then
							c = c - capital
							local s = (day + a.cashDays) % ring
							pk[s] = pk[s] + capital + G.Round(gold * (1 - m + m * r))
						else
							c = c - capital
							local l = G.Lot(lots.unit())
							local paid = G.Round((capital + gold * m * r) * l[2])
							local one = G.Round(paid * l[3])
							local two = math.min(G.Round(paid * l[4]), paid - one)
							local back = day + a.cashDays
							local s1, s2, s3 = back % ring, (back + 1) % ring, (back + 2) % ring
							pk[s1] = pk[s1] + G.Round(gold * (1 - m)) + one
							pk[s2] = pk[s2] + two
							pk[s3] = pk[s3] + paid - one - two
						end
					end
					first[k] = first[k] and minutes <= 0
				end
				cash[k] = c
				if c >= input.target then
					arrived[k] = true
					count = count + 1
				end
			end
		end
		byDay[#byDay + 1] = count / paths
		if day + 1 >= deadline and count >= need then break end
	end
	local p = byDay[deadline] or 0
	local function firstAt(q)
		for i, x in ipairs(byDay) do if x >= q then return i end end
		return nil
	end
	return { p = p, tenths = tenths(p), by_day = byDay, likely_day = firstAt(G.LIKELY), median_day = firstAt(0.5), paths = paths, measurable = true }
end

-- The chance by day `d` (1: the end of today).
function G.At(odds, d)
	local b = odds and odds.by_day or {}
	if d == 0 or #b == 0 then return 0 end
	return b[d] or b[#b]
end

-- One change at a time (ladder.rs `levers`), the best first.
function G.Levers(input, nextChip, nextMinutes)
	local out = {}
	if nextChip and finite(nextMinutes) and nextMinutes > input.minutes then
		local s = copy(input)
		s.minutes = nextMinutes
		out[#out + 1] = { lever = "more_time", chip = nextChip, minutes = nextMinutes, odds = G.Simulate(s) }
	end
	if input.playShare < 1 then
		local s = copy(input)
		s.playShare = math.min(input.playShare + 1 / 7, 1)
		out[#out + 1] = { lever = "one_more_day", odds = G.Simulate(s) }
	end
	local needs, seen = {}, {}
	for _, a in ipairs(input.activities) do
		if a.perHour ~= nil and a.needs and not seen[a.needs] then
			seen[a.needs] = true
			needs[#needs + 1] = a.needs
		end
	end
	table.sort(needs)
	for _, p in ipairs(needs) do
		local s = copy(input)
		s.with = p
		out[#out + 1] = { lever = "profession", profession = p, odds = G.Simulate(s) }
	end
	if input.reserve > 0 then
		local s = copy(input)
		s.reserve = 0
		out[#out + 1] = { lever = "no_reserve", odds = G.Simulate(s) }
	end
	table.sort(out, function(x, y)
		if x.odds.p ~= y.odds.p then return x.odds.p > y.odds.p end
		local lx, ly = x.odds.likely_day or huge, y.odds.likely_day or huge
		if lx ~= ly then return lx < ly end
		if x.lever ~= y.lever then return x.lever < y.lever end
		return tostring(x.profession or "") < tostring(y.profession or "")
	end)
	return out
end

-- The lever that helps most, when it helps (ladder.rs `best_lever`).
function G.BestLever(base, effects)
	for _, e in ipairs(effects or {}) do
		local l, b = e.odds.likely_day, base.likely_day
		if e.odds.tenths > base.tenths or (l and b and l < b) or (l and not b) then return e end
	end
	return nil
end

-- The amounts a smaller goal is looked for among (ladder.rs
-- `smaller_amounts`): the presets and the round amounts above `cash`,
-- over `cash` and under `target`, the largest first.
function G.SmallerAmounts(cash, target)
	cash = math.max(num(cash), 0)
	local list = {}
	for _, t in ipairs(G.TARGETS) do list[#list + 1] = t * 10000 end
	local r = G.NextRound(floor(cash))
	for _ = 1, 64 do
		if r >= target then break end
		list[#list + 1] = r
		r = G.NextRound(r)
	end
	table.sort(list, function(a, b) return a > b end)
	local out = {}
	for _, a in ipairs(list) do
		if a > cash and a < target and a ~= out[#out] then out[#out + 1] = a end
	end
	return out
end

-- When the goal is not likely by its deadline (the chance by it under
-- G.LIKELY: the card's «likely by» day later, or none), the goal that is
-- (ladder.rs `longer`): the next longer deadline of the presets than
-- `presetDays` that makes it likely, the same amount; else the largest
-- smaller amount likely within the longest deadline. Each worked out as
-- the goal would be once switched to (set today: its seed with `salt`).
-- { days, target, odds } or nil.
function G.Longer(input, base, presetDays, salt)
	if not (base and base.measurable) or base.p >= G.LIKELY or num(input.cash) >= input.target then return nil end
	local function at(target, days)
		local s = copy(input)
		s.target, s.days, s.seed = target, days, G.SeedOf(target, days, salt)
		return G.Simulate(s)
	end
	for _, days in ipairs(G.DEADLINES) do
		if days > num(presetDays) then
			local o = at(input.target, days)
			if o.p >= G.LIKELY then return { days = days, target = input.target, odds = o } end
		end
	end
	local month = G.DEADLINES[#G.DEADLINES]
	for _, target in ipairs(G.SmallerAmounts(input.cash, input.target)) do
		local o = at(target, month)
		if o.p >= G.LIKELY then return { days = month, target = target, odds = o } end
	end
	return nil
end

-- The next steps (ladder.rs `next_steps`): `blocks` today's plan, `progress`
-- the minutes of the first farm block done, at most `n`. `here`: the
-- places at hand where the character stands ({ auction = true, … }): what
-- it holds and can turn into gold there comes first, before anything is
-- measured.
function G.NextSteps(blist, acts, chip, progress, n, here)
	local trips = {}
	local function push(place, key, minutes, gold, capital, measure)
		trips[#trips + 1] = { place = place, keys = { key }, minutes = minutes, gold = gold, capital = capital, measure = measure }
	end
	local order = {}
	for i, b in ipairs(blist) do
		local a = acts[b.activity]
		local phase, place = 3, 0
		if b.gold == nil then
			phase = 0
		elseif a.rep == "once" and a.capHour <= 0 and a.rung == 0 then
			phase = here and here[(a.legs or {})[1] or "auction"] and -1 or 1
		elseif a.rep ~= "hourly" then
			phase, place = 2, G.PLACES[(a.legs or {})[1] or "auction"] or G.PLACES.auction
		end
		order[#order + 1] = { b = b, phase = phase, place = place, i = i }
	end
	table.sort(order, function(x, y)
		if x.phase ~= y.phase then return x.phase < y.phase end
		if x.place ~= y.place then return x.place < y.place end
		return x.i < y.i
	end)
	local chunk = (G.CHIPS[chip] or G.CHIPS.usual).step
	progress = math.max(num(progress), 0)
	for _, o in ipairs(order) do
		local b = o.b
		local a = acts[b.activity]
		if b.gold == nil then
			push("farm", b.key, b.minutes, nil, 0, true)
		elseif a.rep ~= "hourly" then
			local legs = (a.legs and #a.legs > 0) and a.legs or { "auction" }
			local k = #legs
			for i, p in ipairs(legs) do
				push(p, b.key, b.minutes / k, i == k and b.gold or 0, i == 1 and b.capital or 0, false)
			end
		else
			local left = b.minutes
			local firstChunk = true
			local rate = b.gold / math.max(b.minutes, 1e-9)
			local rest = {}
			for _, p in ipairs(a.legs or {}) do
				if p ~= "farm" and rest[#rest] ~= p then rest[#rest + 1] = p end
			end
			while left > 1e-9 do
				local r = chunk - progress
				local size = (firstChunk and r > 1e-9) and r or chunk
				firstChunk = false
				local m = math.min(size, left)
				left = left - m
				push("farm", b.key, m, rate * m, 0, false)
				for _, p in ipairs(rest) do push(p, b.key, 0, 0, 0, false) end
				if #trips > n * 4 then break end
			end
		end
	end
	local out = {}
	for _, t in ipairs(trips) do
		local last = out[#out]
		if last and last.place == t.place and t.place ~= "farm" and not last.measure and not t.measure then
			for _, k in ipairs(t.keys) do
				local dup = false
				for _, x in ipairs(last.keys) do if x == k then dup = true end end
				if not dup then last.keys[#last.keys + 1] = k end
			end
			last.minutes = last.minutes + t.minutes
			if last.gold ~= nil and t.gold ~= nil then last.gold = last.gold + t.gold else last.gold = nil end
			last.capital = last.capital + t.capital
		else
			out[#out + 1] = t
		end
	end
	for k = #out, n + 1, -1 do out[k] = nil end
	return out
end

-- A session's checkpoint (ladder.rs `checkpoint`): nil under G.MIN_SESSION
-- minutes.
function G.MakeCheckpoint(at, minutes, gold, rate, plannedMinutes)
	if not (finite(minutes) and minutes >= G.MIN_SESSION) then return nil end
	local planned
	if finite(rate) and rate > 0 then planned = G.Round(rate * minutes / 60) end
	return { at = at, minutes = minutes, gold = gold, planned = planned, planned_minutes = math.max(num(plannedMinutes), 0) }
end

-- The checkpoints kept: the newest G.KEEP within G.KEEP_DAYS, oldest first.
function G.Keep(cps, now)
	local v = {}
	for i, c in ipairs(cps or {}) do
		if c.at > now - G.KEEP_DAYS * 86400 and c.at <= now + 86400 then v[#v + 1] = { c = c, i = i } end
	end
	table.sort(v, function(x, y)
		if x.c.at ~= y.c.at then return x.c.at < y.c.at end
		return x.i < y.i
	end)
	local out = {}
	for i = math.max(1, #v - G.KEEP + 1), #v do out[#out + 1] = v[i].c end
	return out
end

-- What the checkpoints say (ladder.rs `realisation`).
function G.Realisation(cps)
	local n, real, planned = 0, 0, 0
	local minutes, gold, plannedMinutes, all = 0, 0, 0, 0
	local rates = {}
	for _, c in ipairs(cps or {}) do
		if c.minutes >= G.MIN_SESSION then
			all = all + 1
			minutes, gold = minutes + c.minutes, gold + c.gold
			plannedMinutes = plannedMinutes + num(c.planned_minutes)
			if c.planned and c.planned > 0 then
				n, real, planned = n + 1, real + c.gold, planned + c.planned
			end
			if c.minutes >= G.MIN_PACE then rates[#rates + 1] = c.gold * 60 / c.minutes end
		end
	end
	local observed
	if planned > 0 then observed = clamp(real / planned, 0, 3) end
	local weight = n / (n + G.SHRINK)
	local factor = observed and (weight * observed + (1 - weight)) or 1
	local pace
	if minutes >= G.MIN_PACE then pace = math.max(gold * 60 / minutes, 0) end
	local spread = G.DAY_SD
	if #rates >= 3 then
		local m = 0
		for _, r in ipairs(rates) do m = m + r end
		m = m / #rates
		local s = 0
		for _, r in ipairs(rates) do s = s + (r - m) * (r - m) end
		local sd = math.sqrt(s / (#rates - 1))
		local cv = m > 0 and math.min(sd / m, 2) or G.DAY_SD
		local w = #rates / (#rates + G.SHRINK)
		spread = w * cv + (1 - w) * G.DAY_SD
	end
	local timeRatio
	if plannedMinutes > 0 and all > 0 then timeRatio = minutes / plannedMinutes end
	return { factor = factor, observed = observed, sessions = n, weight = weight, pace_hour = pace, minutes = minutes, spread = spread, time_ratio = timeRatio }
end

-- The activity the sessions make when nothing else has a figure.
function G.SessionsActivity(r, n)
	if not (r and r.pace_hour and r.pace_hour > 0) then return nil end
	local a = G.Hourly("sessions", "sessions", r.pace_hour)
	a.basis, a.min, a.legs, a.evidence = "sessions", 0, { "farm" }, n or 0
	-- (A minute of play says about as much as a kill.)
	a.doubt = G.PaceDoubt(r.minutes)
	return a
end

-- ------------------------------------------------------------ the game

local function T(it, en) return ns.T(it, en) end
local function TL(lang, it, en)
	if lang == "it" then return it end
	if lang == "en" then return en end
	return ns.T(it, en)
end

local function today() return floor(ns.Now() / 86400) end

-- The character's goal; one whose target, days or start is not a number
-- (a save edited by hand) is no goal.
local function record()
	local c = ns.Char and ns.Char()
	local g = c and type(c.goal) == "table" and c.goal or nil
	if g and not (finite(g.t) and finite(g.d) and finite(g.at)) then g = nil end
	return g, c
end

-- The session going on (G.Open); one with a field that is not a number is
-- dropped.
local OPEN_FIELDS = { g = true, d = true, s = true, at = false, r = false, seen = false, g1 = false, sec = false }
local function openOf(g)
	local o = type(g) == "table" and g.open or nil
	if o == nil then return nil end
	local ok = type(o) == "table"
	for k, needed in pairs(OPEN_FIELDS) do
		if ok and (needed or o[k] ~= nil) and not finite(o[k]) then ok = false end
	end
	if not ok then
		g.open = nil
		return nil
	end
	return o
end

-- The days the character played (minutes each) and how many days are
-- known, from the play record (Session.lua ns.Play, 35 days).
local function playDays(c)
	local P = ns.Play
	local list, first, played = {}, nil, 0
	if not (P and P.Day and c and type(c.play) == "table") then return list, 0, 0 end
	for day in pairs(c.play) do
		if type(day) == "number" and (not first or day < first) then first = day end
	end
	if not first then return list, 0, 0 end
	local now = today()
	for day = first, now do
		local s = P.Day(c, day).seconds
		if s > 0 then
			list[#list + 1] = s / 60
			played = played + 1
		end
	end
	return list, now - first + 1, played
end

-- The reserve: the app's plan's share when it is this character's, else
-- the addon's (Sets.lua S.RESERVE).
local function reserveShare()
	local S = ns.Sets
	local plan = ns.AppLists and type(ns.AppLists().plan) == "table" and ns.AppLists().plan or {}
	local share = tonumber(plan.reserve)
	if share and share >= 0 and share < 1 then return share end
	return (S and S.RESERVE) or 0.25
end

-- What a goal keeps of its start (Want.lua): its gold, day, seconds and
-- items then, the first chance said and its likely day, the item's first
-- price.
G.START = { "g0", "d0", "s0", "had", "p0", "l0", "t0" }

-- Where a goal starts: the character's gold, the day and the seconds
-- played then, how many of the wanted item it has. One set over a day ago
-- (by the app, by a version before this one): its start is not known, and
-- is not made up.
function G.Begin(c, g)
	local P, d = ns.Play, today()
	if ns.Now() - num(g.at) > 86400 then
		g.g0, g.d0, g.s0, g.p0 = false, false, false, false
		return
	end
	g.g0, g.d0, g.s0 = (GetMoney and GetMoney()) or 0, d, floor(P and P.Day and P.Day(c, d).seconds or 0)
	g.had = g.i and ns.Want and ns.Want.Held(g.i) or nil
end

-- Sets the goal: an amount and a deadline of the presets, or the price of
-- an item wanted (`item`, its id: Want.lua).
function G.Set(target, days, chip, item)
	target, days = tonumber(target), tonumber(days)
	local okDays = false
	for _, d in ipairs(G.DEADLINES) do if d == days then okDays = true end end
	if not (target and target > 0 and okDays and G.CHIPS[chip or "usual"]) then return false end
	local c = ns.Char and ns.Char()
	if not c then return false end
	local old = type(c.goal) == "table" and c.goal or {}
	-- The same target and deadline with another time a day: the deadline
	-- stays where it was (one that passed starts again).
	item = finite(tonumber(item)) and tonumber(item) or nil
	local same = tonumber(old.t) == floor(target) and tonumber(old.d) == days and old.i == item and not old.kept and tonumber(old.at)
	if same and same + days * 86400 <= ns.Now() then same = nil end
	local goal = { t = floor(target), d = days, chip = chip or "usual", at = same or ns.Now(), cp = old.cp, open = openOf(old), i = item }
	if same then
		for _, k in ipairs(G.START) do goal[k] = old[k] end
	else
		if ns.Want then ns.Want.Dropped(c) end
		G.Begin(c, goal)
	end
	c.goal = goal
	if not c.goal.open then G.Open(c) end
	if ns.Touch then ns.Touch() end
	return true
end

function G.Clear()
	local g, c = record()
	if not g then return false end
	if ns.Want then ns.Want.Dropped(c) end
	c.goal = nil
	-- When: a goal the app set before then is not taken back (G.FromApp).
	c.goalOff = ns.Now()
	if ns.Touch then ns.Touch() end
	return true
end

-- The goal set in the app (AppData.lua, the character's `goal`: { t, d,
-- chip, at }, or { off } when it was cleared there), taken when it is newer
-- than the one kept here and than the last clear here: the newest wins, as
-- the app does at the import. Presets only. Returns "set", "cleared" or
-- nil (nothing changed).
function G.FromApp()
	local c = ns.Char and ns.Char()
	local lists = c and ns.AppLists and ns.AppLists()
	local a = type(lists) == "table" and type(lists.goal) == "table" and lists.goal or nil
	if not a then return nil end
	local own = type(c.goal) == "table" and c.goal or nil
	local off = tonumber(a.off)
	if off then
		if not (own and off > num(own.at)) then return nil end
		if ns.Want then ns.Want.Dropped(c) end
		c.goal, c.goalOff = nil, off
		if ns.Touch then ns.Touch() end
		return "cleared"
	end
	local t, d, at = tonumber(a.t), tonumber(a.d), tonumber(a.at)
	local okDays = false
	for _, x in ipairs(G.DEADLINES) do if x == d then okDays = true end end
	if not (t and t > 0 and okDays and at and G.CHIPS[a.chip]) then return nil end
	if at <= math.max(num(own and own.at), num(c.goalOff)) then return nil end
	if ns.Want then ns.Want.Dropped(c) end
	c.goal = { t = floor(t), d = d, chip = a.chip, at = at, cp = own and own.cp, open = openOf(own), i = finite(tonumber(a.i)) and tonumber(a.i) or nil }
	G.Begin(c, c.goal)
	if ns.Touch then ns.Touch() end
	return "set"
end

function G.Get()
	local g, c = record()
	if not (g and tonumber(g.t) and tonumber(g.d)) then return nil end
	local chip = G.CHIPS[g.chip] and g.chip or "usual"
	local days, known, played = playDays(c)
	local minutes, measured = G.ChipMinutes(chip, days)
	local deadline = num(g.at) + g.d * 86400
	return {
		target = g.t, days = g.d, chip = chip, at = num(g.at), deadline = deadline,
		daysLeft = math.max(0, math.ceil((deadline - ns.Now()) / 86400)),
		minutes = minutes, measured = measured, share = G.PlayShare(known, played), reserve = reserveShare(),
		item = finite(g.i) and g.i or nil, was = finite(g.t0) and g.t0 or nil, done = finite(g.done) and g.done or nil, had = finite(g.had) and g.had or nil,
	}
end

-- The goal in words: «100g», or the item wanted with its price, «Flying
-- Tiger Goggles (45g)».
function G.Name(g)
	local name = g.item and ns.Items and ns.Items.Name(g.item)
	if not name then return ns.Coins(g.target) end
	return string.format("%s (%s)", ns.Plain(name), ns.Coins(g.target))
end

-- ---------------------------------------------------------- activities

-- What a session of `days` days ago weighs in the pace on spots never
-- farmed: half after PACE_HALF days (the character has other gear since).
-- By whole days, so the figure holds within one (capital-core session.rs
-- `recency`).
G.PACE_HALF = 7
function G.Recency(at, now)
	return 0.5 ^ (math.max(0, floor(now / 86400) - floor(num(at) / 86400)) / G.PACE_HALF)
end

-- What a session of a character of level `was` weighs in it at `level`:
-- half every PACE_LEVELS levels between them, whole when its level was not
-- kept (session.rs `nearness`).
G.PACE_LEVELS = 5
function G.Nearness(was, level)
	was, level = tonumber(was), tonumber(level)
	if not (was and level) then return 1 end
	return 0.5 ^ (math.abs(level - was) / G.PACE_LEVELS)
end

-- The pace of each kind (kills, gatherings, casts an active hour) over the
-- farming sessions, the recent ones and those near the character's level
-- first (G.Recency, G.Nearness): kills this character's, gathering and
-- fishing every character's of the account (a node's pace depends less on
-- the class).
local function pooled(level)
	local F = ns.Farming
	if not (F and F.Counts and F.Pace) then return {} end
	level = tonumber(level) or (UnitLevel and UnitLevel("player")) or 1
	local n, t = { kill = 0, gathering = 0, fishing = 0 }, { kill = 0, gathering = 0, fishing = 0 }
	local real, now = { kill = 0, gathering = 0, fishing = 0 }, ns.Now()
	local function add(rec, own)
		local counts, w = F.Counts(rec), G.Recency(rec.e or now, now)
		local near = own and G.Nearness(rec.l, level) or 1
		for kind in pairs(n) do
			if counts[kind] > 0 and (kind ~= "kill" or own) then
				local x = kind == "kill" and w * near or w
				n[kind], t[kind], real[kind] = n[kind] + counts[kind] * x, t[kind] + num(rec.s) * x, real[kind] + num(rec.s)
			end
		end
	end
	local mine = F.Saved and F.Saved()
	for _, ch in pairs(ns.db and type(ns.db.characters) == "table" and ns.db.characters or {}) do
		local f = type(ch) == "table" and type(ch.farm) == "table" and ch.farm or nil
		for _, rec in ipairs(f and type(f.s) == "table" and f.s or {}) do
			add(rec, f == mine)
		end
	end
	-- The session going on counts too: a new player's first pace is there
	-- while still farming.
	local live = F.Live and F.Live()
	if live then add(live, true) end
	-- (Measured or not is what the real minutes say, not the weighed ones.)
	local function pace(kind)
		return t[kind] > 0 and F.Pace(1, real[kind]) and n[kind] * 3600 / t[kind] or nil
	end
	return { c = pace("kill"), o = pace("gathering"), f = pace("fishing") }
end
function G.Pooled(level)
	return ns.Memo("goal.pooled:" .. tostring(level), function() return pooled(level) end)
end

-- The share of its minutes this character really farms (G.ActiveShare),
-- over its farming sessions and the one going on: a pace is an active
-- hour's, the plan's minutes are minutes of play.
local function activeShare()
	local F = ns.Farming
	local active, span = 0, 0
	local function add(rec)
		local s = num(rec.s)
		active, span = active + s, span + math.max(num(rec.e) - (tonumber(rec.at) or num(rec.e)), s)
	end
	local f = F and F.Saved and F.Saved()
	for _, rec in ipairs(f and type(f.s) == "table" and f.s or {}) do add(rec) end
	local live = F and F.Live and F.Live()
	if live then add(live) end
	return G.ActiveShare(active, span)
end

-- «il tuo ritmo qui (3 sessioni)» and the others: where an activity's
-- figure comes from.
function G.SourceText(a, lang)
	if a.basis == "measured_here" then
		local own = num(a.evidence) == 1 and TL(lang, "il tuo ritmo qui (1 sessione)", "your pace here (1 session)")
			or string.format(TL(lang, "il tuo ritmo qui (%d sessioni)", "your pace here (%d sessions)"), num(a.evidence))
		-- (Beside the meter's own figure, why this one is lower.)
		if not a.made then return own end
		return own .. " · " .. string.format(a.rarer and TL(lang, "hai fatto %s, ma in media lì si raccoglie meno", "you made %s, but loot there is less on average")
			or TL(lang, "hai fatto %s, ma l'asta ne compra meno al giorno", "you made %s, but the auction house buys less a day"), ns.Home and ns.Home.RateText and ns.Home.RateText(a.made) or ns.Coins(a.made))
	elseif a.basis == "measured_elsewhere" then
		return TL(lang, "il tuo ritmo in altri posti", "your pace on other spots")
	elseif a.basis == "sessions" then
		return string.format(TL(lang, "le tue sessioni: %s l'ora", "your sessions: %s an hour"), ns.Coins(a.perHour or 0))
	elseif a.kind == "junk" then
		return TL(lang, "i prezzi dei mercanti", "the merchants' prices")
	elseif a.basis == "prices" then
		return TL(lang, "i prezzi della casa d'aste", "the auction house's prices")
	end
	return TL(lang, "non ancora misurato", "not measured yet")
end

-- A ranked row's gold expected with the player's own results for its
-- kind and item (sell-through, the price reached), where they moved it;
-- else the ranking's own figure.
local function personalGold(o, gold)
	local L = ns.Learn
	if not (L and L.Rate) then return gold end
	local r = L.Rate(o.strategy or o.kind, o.item or (type(o.row) == "table" and o.row.spell) or nil, { gold = tonumber(o.gold), sale = tonumber(o.sale) })
	if not (r and r.adjusted.moved and tonumber(r.adjusted.expected)) then return gold end
	return r.adjusted.expected * clamp(tonumber(o.conf) or 1, 0, 1), r.text
end

-- What farming a source is, by its key's first letter.
local ACT = { c = "farm", x = "farm", o = "gather", h = "gather", m = "gather", s = "gather", f = "fish" }

-- An activity's words from its spot: `label` its name, `zone`, x, y.
local function named(a, kind, label, zone, x, y)
	if kind == "fish" then
		a.what = string.format(T("Pesca a %s", "Fish in %s"), zone or label)
	elseif kind == "gather" then
		a.what = string.format(T("Raccogli %s", "Gather %s"), label)
	else
		a.what = string.format(T("Farma %s", "Farm %s"), label)
	end
	a.where = zone and (x and string.format("%s %.1f, %.1f", zone, num(x) / 10, num(y) / 10) or zone) or ""
	a.name = kind == "fish" and (zone or label) or label
	return a
end

-- The spots this character farmed (World.lua W.Farmed: ten active minutes
-- or more), wherever they are, by what its own sessions there made; no
-- other spot ever counts in the odds. Nothing farmed yet: the spots to
-- measure, the best first. And the herbs and veins of the professions it
-- lacks, for the lever, at the account's gathering pace.
local function farmActivities(out, level)
	local W = ns.World
	if not (W and W.Farmed) then return end
	if not W.Loaded() and (W.state == nil or W.state == "combat") then
		-- The catalogue is loaded once, put off out of combat (Home.lua
		-- H.WantWorld; Today's list asks too, but the welcome and the bar
		-- may come first): the pages are drawn again with its spots.
		if ns.Home and ns.Home.WantWorld then ns.Home.WantWorld() end
		return
	end
	local farmed, keys = W.Farmed(), {}
	for key, own in pairs(farmed) do if own.hour then keys[#keys + 1] = key end end
	table.sort(keys)
	for _, key in ipairs(keys) do
		local own, kind = farmed[key], ACT[key:sub(1, 1)] or "farm"
		local a = G.FarmActivity("farm:" .. key, kind, own.pace, own.per_kill, own.cap_kills, own.after_cap, "measured_here", own.n)
		local x, y = W.SpotAt(key, own.m)
		a.evidence, a.farm, a.spot = own.k, key, W.SpotPlace(key, own.m)
		-- What its sessions made an hour, where the figure is clearly less.
		if own.made and own.hour < own.made * 0.9 then a.made, a.rarer = own.made, own.per_kill < own.own * 0.95 end
		named(a, kind, W.SpotName(key, own.m), W.ZoneName(own.m), x, y)
		out.pending = out.pending or own.pending
		out[#out + 1] = a
	end
	if #keys == 0 then
		for _, spot in ipairs(W.FarmSpots(level) or {}) do
			local kind = ACT[spot.key:sub(1, 1)] or "farm"
			local a = G.FarmActivity("farm:" .. spot.key, kind, nil, spot.v.per_kill, spot.v.cap_kills, spot.v.after_cap, "unmeasured")
			a.farm, a.spot = spot.key, spot.place
			out[#out + 1] = named(a, kind, W.SourceText(spot.key, true) or "?", spot.zone, spot.x, spot.y)
		end
		-- Without the catalogue (or while it is read, or with no creature
		-- near a low level): any spot will do; a low level's, its quests'.
		if #out == 0 then
			out[1] = named(G.FarmActivity("farm:any", "farm", nil, 0), "farm",
				num(level) < W.YOUNG and T("le creature delle tue missioni", "the creatures of your quests") or T("creature del tuo livello", "creatures of your level"))
		end
	end
	local pace
	for _, spot in ipairs(W.Loaded() and W.NewSkillSpots(level) or {}) do
		if not farmed[spot.key] or not farmed[spot.key].hour then
			pace = pace or G.Pooled(level)
			local a = G.FarmActivity("farm:" .. spot.key, "gather", pace.o, spot.v.per_kill, spot.v.cap_kills, spot.v.after_cap, "measured_elsewhere", G.ELSEWHERE)
			a.needs, a.farm, a.spot = spot.needs, spot.key, spot.place
			out[#out + 1] = named(a, "gather", W.SourceText(spot.key, true) or "?", spot.zone, spot.x, spot.y)
		end
	end
end

-- A spot nearby that may make more an hour than the best the character
-- measured (each by how sure it is, World.lua W.SURE), worth ten minutes:
-- a row of W.FarmSpots; nil without, or with nothing measured yet.
function G.Offer()
	local W = ns.World
	local best = W and W.Loaded and W.Loaded() and W.BestHour and W.BestHour()
	if not best then return nil end
	for _, x in ipairs(W.FarmSpots() or {}) do
		if x.travel == 0 and x.basis ~= "here" and x.hour * W.SURE[x.basis] > best then return x end
	end
	return nil
end

-- «Qui vicino forse rende di più: …», for the card and /ac goal.
function G.OfferText(lang)
	local W, x = ns.World, G.Offer()
	if not x then return nil end
	return string.format(TL(lang, "Qui vicino forse rende di più: %s · provalo 10 minuti", "Nearby may pay more: %s · try it for 10 minutes"),
		(W.SourceText(x.key, true) or "?") .. (x.zone and string.format(" · %s %.1f, %.1f", x.zone, num(x.x) / 10, num(x.y) / 10) or ""))
end

-- The minutes of a trip in the goal's plan: the same wherever the
-- character stands (a place known elsewhere, as the engine counts it).
local function trip(legs)
	local H = ns.Home
	if not (H and H.Minutes) then return 6 end
	local out = {}
	for i, leg in ipairs(type(legs) == "table" and legs or {}) do out[i] = { at = leg.at, work = leg.work, wait = leg.wait, spot = leg.spot } end
	return H.Minutes(out, nil, nil, function() return "far" end)
end

-- What the bags hold: what a merchant pays more for (one trip), and what
-- the auction house takes (a day's sales at most: AuctionQueue.lua).
local function bagActivities(out)
	local T2, Q, H = ns.Terminal, ns.Queue, ns.Home
	local A = H and H.ACTION or { merchantSell = 0.5, post = 1 }
	local reach = function(kind) return trip({ { at = kind, work = 0 } }) end
	-- (On old prices the grey items alone: a merchant's price is fixed, that
	-- he pays more than the auction house is not.)
	local junk = T2 and T2.Junk and T2.Junk(ns.Session and ns.Session.OldPrices and ns.Session.OldPrices() ~= nil)
	if junk then
		local a = G.Batch("junk", "junk", "once", junk.value, reach("merchant") + A.merchantSell, 0, 0)
		a.market, a.what = 0, T2.JunkWords(junk)
		a.where = T("un mercante", "a merchant")
		out[#out + 1] = a
	end
	local G2 = ns.Guard
	local cut = G2 and G2.Cut and G2.Cut() or 0.05
	-- The posts whose deposits the gold in hand pays (Guard.lua): made
	-- before anything is bought with it, so the plan never has them wait
	-- for a purchase (as the app, zero.rs: no gold tied up); it pays for
	-- none: they wait for the smallest. Without the app, the very list
	-- Today's row counts, at what it nets.
	local N2, sell, lines, first = ns.NativeAuction, 0, 0, nil
	local posts = not ns.AppData() and N2 and N2.Posts and N2.Posts() or Q and Q.OwnPosts and Q.OwnPosts() or {}
	local paid, asks = posts, nil
	if G2 and G2.DepositsPaid then paid, asks = G2.DepositsPaid(posts) end
	for _, l in ipairs(asks and posts or paid) do
		-- (A price to check, H.Doubt, counts for ten times a merchant's at
		-- most, as a resale's: Resale.lua R.MARKUP.)
		local ask, units = num(l.market or l.normal), math.max(1, num(l.need or l.n))
		local each, vendor = floor((G2 and G2.Counted and G2.Counted(l.i, ask) or ask) * (1 - cut)), num(G2 and G2.VendorPrice and G2.VendorPrice(l.i))
		local net = tonumber(l.net) or each * units
		if H and H.Doubt and H.Doubt(l.i, each, vendor, ask, nil, true) then net = math.min(net, vendor * H.MARKUP * units) end
		sell, lines = sell + net, lines + 1
		first = first or l.i
	end
	if sell > 0 then
		local a = G.Batch("sell", "sell", "once", sell, reach("auction") + A.post * lines, 0, asks or 0)
		a.cashDays, a.item = 1, first
		a.what = lines == 1 and T("Metti all'asta 1 oggetto delle borse", "Post 1 item from your bags") or string.format(T("Metti all'asta %d oggetti delle borse", "Post %d items from your bags"), lines)
		a.where = T("casa d'aste", "auction house")
		out[#out + 1] = a
	end
end

-- Today's rows (Home.lua) that need gold or make it once: crafts, vendor
-- flips, merchant resales, bargains, carries, restocks, requests.
local ROW_REPEAT = { craft = "daily", resale = "daily", vendor = "once", deal = "once", carry = "once", restock = "once", service = "once" }
local function rowActivities(out)
	local H = ns.Home
	if not (H and H.Ranking) then return end
	local V = ns.Vendor
	for _, o in ipairs(H.Ranking("all", 40) or {}) do
		-- (Never a price nobody is known to have paid: `doubt`.)
		local rep = not o.doubt and ROW_REPEAT[o.kind] or nil
		local gold, minutes = tonumber(o.expected), type(o.legs) == "table" and trip(o.legs) or tonumber(o.minutes)
		local learn
		if rep and gold and gold > 0 then gold, learn = personalGold(o, gold) end
		if rep and gold and gold > 0 and minutes and minutes > 0 then
			local cost, unit = tonumber(o.cost), nil
			if o.kind == "vendor" and V and V.Groups then
				-- (The row says what today's gold pays for; the plan has its own.)
				local all
				cost, all, unit = 0, 0, nil
				for _, g in ipairs(V.Groups()) do
					cost, all = cost + num(g.c), all + num(g.p)
					if g.low and (not unit or g.low < unit) then unit = g.low end
				end
				if num(o.gold) > 0 and all > o.gold then gold = gold * all / o.gold end
			elseif o.kind == "service" then
				cost = 0
			elseif o.kind == "resale" and cost and num(o.n) > 0 then
				-- (The row says as many as today's gold pays for.)
				local f = math.max(1, num(o.most) / o.n)
				gold, cost, unit = gold * f, cost * f, tonumber(o.lot)
			elseif o.kind == "craft" and not cost then
				-- The app's line: its materials ready (nothing to buy) or
				-- their cost not known here (left out).
				local legs = type(o.legs) == "table" and o.legs or {}
				local buys = #legs > 2 and type(legs[1]) == "table" and legs[1].at == "auction"
				cost = (not buys) and 0 or nil
			end
			if cost then
				local n = math.max(1, num(o.n), o.kind == "resale" and num(o.most) or 1)
				unit = unit or (cost > 0 and cost / n or 0)
				-- A craft of reagents the bags hold: once (the next one's
				-- reagents are to buy), its gold when the products sell.
				local held = o.kind == "craft" and cost <= 0
				-- Made every day without the app (its plan's batches are
				-- the planner's): at most the share of its product's sales
				-- a day (History.lua H.DEAL, the resales' share).
				local deal = ns.History and ns.History.DEAL
				local sold = not held and o.kind == "craft" and tostring(o.key):sub(1, 7) == "recipe:" and o.item and select(3, ns.GetPrice(o.item))
				local most = tonumber(sold) and math.max(1, floor(sold * (deal and deal.share or 0.25)))
				local what = o.what
				if most and most < n then
					local f = most / n
					gold, minutes, cost = gold * f, minutes * f, cost * f
					-- «Crea 2 …»: the count is the first number in every language.
					what = tostring(o.what):gsub("%d+", tostring(most), 1)
				end
				local a = G.Batch(o.key, o.kind, held and "once" or rep, gold, minutes, cost, unit)
				local last = type(o.legs) == "table" and o.legs[#o.legs]
				if held and type(last) == "table" and last.at == "auction" then a.cashDays = 1 end
				if o.kind == "vendor" or o.kind == "service" then a.market, a.cashDays = 0, 0 end
				a.what, a.where, a.item, a.row, a.learn = what, o.where, o.item, o, learn
				out[#out + 1] = a
			end
		end
	end
end

-- Every activity of the character now (memo: once per change).
function G.Activities()
	return ns.Memo("goal.activities", function()
		local out = {}
		local level = (UnitLevel and UnitLevel("player")) or 1
		ns.Safe(farmActivities, out, level)
		ns.Safe(bagActivities, out)
		ns.Safe(rowActivities, out)
		-- The sessions' real gold an hour, when nothing to farm is measured.
		if not G.Measured(out) then
			local r = G.Realised()
			local s = G.SessionsActivity(r, r.sessions)
			if s then
				s.what, s.where = T("Gioca come nelle tue sessioni", "Play as in your sessions"), ""
				local keep = { pending = out.pending }
				for _, a in ipairs(out) do if not (a.rep == "hourly" and a.perHour == nil) then keep[#keep + 1] = a end end
				keep[#keep + 1] = s
				out = keep
			end
		end
		for _, a in ipairs(out) do a.src = G.SourceText(a) end
		return out
	end)
end

-- Minutes played today, the player's own day (Session.lua).
local function playedToday(c)
	return c and ns.Play and ns.Play.TodaySeconds(c) / 60 or 0
end

-- The goal's input now: the character's gold and what its goods on sale
-- should bring, the goal, its chip's
-- minutes and those played today, the days played, the reserve, what the
-- sessions say.
function G.State()
	local g = G.Get()
	if not g then return nil end
	local input, r = G.InputOf(g)
	input.seed = G.SeedOf(g.target, g.days, floor(g.at / 86400))
	return input, g, r
end

-- The input of a goal `g` (target, daysLeft, minutes, share, reserve).
function G.InputOf(g)
	local r = G.Realised()
	local input = G.Input(G.Activities(), (GetMoney and GetMoney()) or 0, g.target, math.max(g.daysLeft, 1), g.minutes)
	input.played = playedToday(ns.Char())
	input.onSale = ns.Auctions and ns.Auctions.Coming and ns.Auctions.Coming() or 0
	input.playShare = g.share or 1
	input.reserve = g.reserve
	input.realised = r.factor
	input.active = activeShare()
	input.daySd = r.spread
	return input, r
end

-- The input of any amount, at the goal's play time (the usual one without
-- a goal), as far as the ladder looks (Want.lua W.Reach).
function G.InputTo(target)
	local c = ns.Char and ns.Char()
	if not c then return nil end
	local g = G.Get()
	if not g then
		local days, known, played = playDays(c)
		g = { minutes = (G.ChipMinutes("usual", days)), share = G.PlayShare(known, played), reserve = reserveShare() }
	end
	return (G.InputOf({ target = target, daysLeft = G.HORIZON, minutes = g.minutes, share = g.share, reserve = g.reserve }))
end

-- The plan's gold an hour today (its blocks with a figure), nil without.
local function rateOf(p)
	local minutes = 0
	for _, b in ipairs(p and p.today or {}) do if b.gold then minutes = minutes + b.minutes end end
	if minutes <= 0 then return nil end
	return p.today_gold * 60 / minutes
end

function G.Plan()
	return ns.Memo("goal.plan", function()
		local input = G.State()
		if not input then return nil end
		local p = G.Ladder(input)
		-- The session's planned gold an hour: the first plan worked out in
		-- it (nothing is worked out at login).
		local o = openOf((record()))
		if o and o.r == nil then
			local rate = rateOf(p)
			o.r = rate and floor(rate + 0.5) or nil
			o.f = o.r and input.realised or nil
		end
		return p
	end)
end

-- The odds are a Monte Carlo of G.PATHS paths (a tenth of a second or
-- more in the game): worked out again when the goal, the day or the
-- checkpoints change, else at most every G.ODDS_EVERY seconds when the gold
-- (that of the goods on sale with it, in hundredths of the target) or the activities' figures did; never in
-- combat while there are odds to show.
G.ODDS_EVERY = 300
local cache = {}

local function signatures(input, g)
	local coarse = table.concat({ g.target, g.days, g.chip, floor(g.minutes + 0.5), tostring(g.share), tostring(g.reserve),
		#G.Checkpoints(), today(), G.Measured(input.activities) and "measured" or "measure", input.activities.pending and "pending" or "ready" }, "|")
	local parts = { floor((input.cash + num(input.onSale)) / math.max(10000, input.target / 100)), floor(input.realised * 1000 + 0.5), floor(num(input.active) * 100 + 0.5), floor(num(input.played) / 5) }
	for _, a in ipairs(input.activities) do parts[#parts + 1] = a.key .. "=" .. floor(num(a.perHour) + 0.5) .. ":" .. tostring(a.needs) end
	return coarse, table.concat(parts, "|")
end

-- The goal a result was worked out for.
local function goalId(g) return table.concat({ g.target, g.days, g.at }, ":") end

-- The last odds worked out for the goal now, nil without.
function G.KeptOdds()
	local g, c = G.Get(), cache.odds
	return g and c and c.id == goalId(g) and c.value or nil
end

-- Whether a result kept still holds for these signatures.
local function holds(c, coarse, fine)
	if not (c and c.coarse == coarse) then return false end
	return c.fine == fine or ns.Now() - c.at < G.ODDS_EVERY or (ns.InCombat and ns.InCombat()) or false
end

local function keep(name, input, g, value)
	local coarse, fine = signatures(input, g)
	cache[name] = { coarse = coarse, fine = fine, at = ns.Now(), value = value, id = goalId(g) }
	if name == "odds" and ns.Want then ns.Want.Said(value) end
	return value
end

local function cached(name, force, work)
	local input, g = G.State()
	if not input then return nil end
	local coarse, fine = signatures(input, g)
	local c = cache[name]
	if c and not force and holds(c, coarse, fine) then return c.value end
	return keep(name, input, g, work(input, g))
end

-- What each lever does from `input` (`base`: its odds).
local function leversOf(input, g, base)
	if not (base and base.measurable) then return { levers = {} } end
	local up = G.CHIPS[g.chip].up
	local upMinutes = up and G.ChipMinutes(up, (playDays(ns.Char())))
	local levers = G.Levers(input, up, upMinutes)
	return { levers = levers, best = G.BestLever(base, levers) }
end

-- The goal that is likely when this one is not (G.Longer: `base` its
-- odds), as it would be once switched to: set today.
local function longerOf(input, g, base)
	return { alt = G.Longer(input, base, g.days, today()) }
end

-- The odds by day of the goal now (`force`: worked out again now). Worked
-- out in the call when they are due: for a command or a session's end,
-- never for a page drawn (G.Shown).
function G.Odds(force)
	return cached("odds", force, function(input) return G.Simulate(input) end)
end

-- What each lever does, the best first, and the best when it helps:
-- worked out on demand (four simulations more).
function G.Lever(force)
	return cached("lever", force, function(input, g) return leversOf(input, g, G.Odds()) end)
end

-- The goal that is likely when this one is not ({ alt = { days, target,
-- odds } or nil }): worked out on demand (a few simulations more).
function G.LongerNow(force)
	return cached("longer", force, function(input, g) return longerOf(input, g, G.Odds()) end)
end

-- That goal set (its deadline, or its smaller amount within a month; the
-- time chip kept): the card's chip, the /ac goal line's link. False
-- without one worked out for this goal.
function G.Switch()
	local g = G.Get()
	local c = cache.longer
	local alt = g and c and c.id == goalId(g) and c.value and c.value.alt
	if not alt then return false end
	return G.Set(alt.target, alt.days, g.chip, alt.target == g.target and g.item or nil)
end

-- ------------------------------------------------------- for the pages
-- A page drawn never works the odds out: it shows what is kept (G.Shown)
-- and, when that is due again (the goal, the day or the checkpoints
-- changed; the gold moved and five minutes passed), asks for the work
-- (G.Work), which runs out of combat a few milliseconds a frame (Perf.lua
-- ns.Later), then has the pages drawn again.

local working, drawing

-- The pages that show the goal, drawn again (not from inside a draw).
function G.Changed()
	if drawing then return end
	local function draw()
		local Te, U = ns.Terminal, ns.Hud
		if Te and Te.Refresh then (Te.Redraw or Te.Refresh)() end
		if U and U.Refresh then (U.Redraw or U.Refresh)() end
		if ns.Welcome and ns.Welcome.RefreshSoon then ns.Welcome.RefreshSoon() end
	end
	if ns.Debounce then ns.Debounce("goal.pages", 0.1, draw) else ns.Safe(draw) end
end

-- What the plan rests on (the crafts, the stock, the rows of Today), worked
-- out a piece a frame: at the start of a job put off.
function G.Ready(pause)
	local H = ns.Home
	if H and H.Ready and ns.Holding then ns.Holding(H.Ready(pause), G.Activities) end
	pause(true, "goal")
end

-- The odds, then the levers and the session's planned gold an hour,
-- worked out over the next frames. False when already under way, or in
-- combat (asked again by the next draw after it).
function G.Work()
	if working and ns.Clock() - working < 30 then return false end
	if ns.InCombat and ns.InCombat() then return false end
	working = ns.Clock()
	local function job(pause)
		if pause then G.Ready(pause) end
		local input, g = G.State()
		-- (What the spots are worth is still being worked out: World.lua has
		-- the pages drawn again when it is there, and they ask again.)
		if input and input.activities.pending then
			working = nil
			return
		end
		-- (Asked again while one was still under way, through long fights or
		-- at few frames a second: what that one found holds.)
		if input then
			local coarse, fine = signatures(input, g)
			if holds(cache.odds, coarse, fine) and holds(cache.lever, coarse, fine) and holds(cache.longer, coarse, fine) then input = nil end
		end
		if input then
			input.pause = pause
			local odds = keep("odds", input, g, G.Simulate(input))
			keep("lever", input, g, leversOf(input, g, odds))
			keep("longer", input, g, longerOf(input, g, odds))
			G.Plan()
		end
		working = nil
		G.Changed()
	end
	if ns.Later then ns.Later("goal", job) else job() end
	return true
end

-- What the pages show now, without working anything out: { odds, lever
-- (nil until worked out for this goal), at (when the odds were), pending
-- (new ones are on their way) }; nil without a goal.
function G.Shown()
	local input, g = G.State()
	if not input then return nil end
	local coarse, fine = signatures(input, g)
	local function kept() return holds(cache.odds, coarse, fine) and holds(cache.lever, coarse, fine) and holds(cache.longer, coarse, fine) end
	local due = not kept()
	if due then
		local was = drawing
		drawing = true
		G.Work()
		drawing = was
		due = not kept()
	end
	-- While new ones are on their way, the goal's last ones stay on show;
	-- not a «farm first» the player has answered since.
	local id = goalId(g)
	local o, l, x = cache.odds, cache.lever, cache.longer
	if o and (o.id ~= id or (due and not o.value.measurable)) then o = nil end
	if l and (l.id ~= id or not o) then l = nil end
	if x and (x.id ~= id or not o) then x = nil end
	return { odds = o and o.value or nil, lever = l and l.value or nil, longer = x and x.value or nil, longerAt = x and x.at or nil,
		at = o and o.at or nil, pending = due }
end

-- Nothing kept (the tests; a character changed).
function G.Forget()
	cache, working = {}, nil
end

-- ------------------------------------------------------------ the steps

local PLACE_WORDS = {
	farm = { "Farma", "Farm" }, merchant = { "Mercante", "Merchant" }, auction = { "Casa d'aste", "Auction house" },
	craft = { "Professione", "Profession" }, bank = { "Banca", "Bank" },
}

-- A step in words: «Farma 30 min: Farma Lupo grigio (~2g 10s)»,
-- «Mercante: Vendi al mercante 12 oggetti; …». `bare`: without the gold
-- (a page that shows it apart); "bar": in the bar's fewer words too, no
-- levels and no map coordinates (they are on Today and on the hover).
function G.StepText(step, acts, lang, bare)
	local byKey = {}
	for _, a in ipairs(acts or {}) do byKey[a.key] = a end
	local what, loot = {}, false
	for _, k in ipairs(step.keys) do
		local a = byKey[k]
		if a and a.rep == "hourly" and step.place ~= "farm" then
			-- The trip after a farm block: its loot sold.
			if not loot then what[#what + 1] = TL(lang, "vendi il bottino", "sell the loot") end
			loot = true
		elseif a and step.place == "farm" and a.name then
			local where = a.where or ""
			local who = ns.Plain(a.name)
			if bare == "bar" then where, who = where:gsub(" %-?[%d%.]+, %-?[%d%.]+$", ""), who:gsub(" %([^()]*%d[^()]*%)$", "") end
			what[#what + 1] = who .. (where ~= "" and (" · " .. where) or "")
		else
			what[#what + 1] = ns.Plain(a and a.what or k)
		end
	end
	local list = table.concat(what, "; ")
	if step.measure and bare == "bar" then
		return string.format(TL(lang, "Misura %d min: %s", "Measure %d min: %s"), floor(step.minutes + 0.5), list)
	elseif step.measure then
		return string.format(TL(lang, "Misura: %s per %d min, poi ti dico quanto rende", "Measure: %s for %d min, then I'll tell you what it pays"), list, floor(step.minutes + 0.5))
	end
	local words = PLACE_WORDS[step.place] or PLACE_WORDS.auction
	local head = TL(lang, words[1], words[2])
	local gold = (not bare) and step.gold and step.gold > 0 and (" (~" .. ns.Coins(step.gold) .. ")") or ""
	if step.place == "farm" then
		return string.format("%s %d min: %s%s", head, floor(step.minutes + 0.5), list, gold)
	end
	-- (Its own words say where.)
	if #step.keys == 1 and step.keys[1] == "junk" then return list .. gold end
	return string.format("%s: %s%s", head, list, gold)
end

-- The minutes of farming still to do before the odds: G.MEASURE less those
-- of the session going on (Sessions.lua).
function G.MeasureLeft()
	local F = ns.Farming
	return F and F.MinutesToPace and math.min(F.MinutesToPace(), G.MEASURE) or G.MEASURE
end

-- The places at hand where the character stands: the window open, or one
-- of its kind known on this map (Home.lua H.Reach).
local function atHand()
	local H, out = ns.Home, {}
	if not (H and H.Reach) then return out end
	local at, map = ns.Session and ns.Session.at, H.CurrentMap and H.CurrentMap()
	for _, kind in ipairs({ "auction", "merchant" }) do
		if H.Reach(kind, at, nil, map) ~= "far" then out[kind] = true end
	end
	return out
end

function G.Next(n)
	n = n or G.STEPS
	local input, g = G.State()
	if not input then return {}, false end
	local c = ns.Char()
	local left = g.minutes - playedToday(c)
	local over = left <= 0
	local chip = G.CHIPS[g.chip]
	if left < chip.step then left = chip.step end
	local acts = realised(input)
	local measure = G.ToMeasure(acts)
	local day = G.PlanDay(acts, input.cash, input.reserve, measure and math.max(left - G.MEASURE, 0) or left, true, nil, math.max(g.daysLeft, 1))
	if measure then
		table.insert(day, 1, { activity = measure, key = acts[measure].key, minutes = G.MeasureLeft(), capital = 0 })
	end
	local F = ns.Farming
	local progress = (F and F.cur and num(F.cur.s) / 60) or 0
	local steps = G.NextSteps(day, acts, g.chip, progress, n, atHand())
	for _, s in ipairs(steps) do s.text = G.StepText(s, acts) end
	return steps, over
end

-- The next steps for the pages, once per change (Core.lua ns.Memo: the
-- gold, the bags, a window opened): { steps, over, acts }; nil without a
-- goal under way (none, reached, its deadline passed).
function G.Steps()
	local v = ns.Memo("goal.steps", function()
		local g = G.Get()
		if not g or g.done or g.daysLeft <= 0 or ((GetMoney and GetMoney()) or 0) >= g.target then return false end
		local steps, over = G.Next()
		return { steps = steps, over = over, acts = G.Activities() }
	end)
	return v or nil
end

-- ------------------------------------------------------- the checkpoints

-- The seconds the character played from (`day`, `seconds` then) to now.
local function playedSince(c, day, seconds)
	local P = ns.Play
	if not (P and P.Day and day) then return 0 end
	local total = 0
	for d = day, today() do
		total = total + P.Day(c, d).seconds - (d == day and num(seconds) or 0)
	end
	return math.max(total, 0)
end

-- The minutes played since the goal `g` of character `c` was set, nil when
-- its start was not kept.
function G.MinutesSince(c, g)
	if not (finite(g.d0) and finite(g.s0)) then return nil end
	return playedSince(c, g.d0, g.s0) / 60
end

local function encode(cp)
	return string.format("%d:%d:%d:%s:%d", cp.at, floor(cp.minutes * 10 + 0.5), cp.gold, cp.planned and tostring(cp.planned) or "-", floor(cp.planned_minutes + 0.5))
end

local function decode(s)
	local at, m, gold, planned, pm = tostring(s):match("^(%-?%d+):(%d+):(%-?%d+):([%-%d]+):(%d+)$")
	if not at then return nil end
	return { at = tonumber(at), minutes = tonumber(m) / 10, gold = tonumber(gold), planned = tonumber(planned), planned_minutes = tonumber(pm) }
end

function G.Checkpoints()
	local g = record()
	local out = {}
	for _, s in ipairs(g and type(g.cp) == "table" and g.cp or {}) do
		local cp = decode(s)
		if cp then out[#out + 1] = cp end
	end
	return out
end

function G.Realised() return G.Realisation(G.Checkpoints()) end

-- A session starts: its gold, the day and the seconds played then (the
-- plan's gold an hour comes with the first plan worked out: G.Plan).
function G.Open(c)
	local g = c and type(c.goal) == "table" and c.goal
	if not g then return end
	local P = ns.Play
	local d = today()
	g.open = { at = ns.Now(), g = (GetMoney and GetMoney()) or 0, d = d, s = P and P.Day and P.Day(c, d).seconds or 0 }
end

-- The session so far as a checkpoint (not saved).
function G.Checkpoint()
	local g, c = record()
	local o = openOf(g)
	if not o then return nil end
	local minutes = playedSince(c, o.d, o.s) / 60
	local gold = ((GetMoney and GetMoney()) or 0) - num(o.g)
	local info = G.Get()
	local cp = G.MakeCheckpoint(ns.Now(), minutes, gold, tonumber(o.r), info and info.minutes or 0)
	return cp or { minutes = minutes, gold = gold, rate = tonumber(o.r) }
end

-- The session that ended (its last save at logout) kept as a checkpoint.
local function close(_, g)
	local o = openOf(g)
	g.open = nil
	if not (o and o.seen and o.g1) then return nil end
	local info = G.Get()
	-- (Against the plan's own figure, before what the sessions already took
	-- from it: against the corrected one, a player who makes 70% of the plan
	-- would never have the figures come down to 70%.)
	local rate, f = tonumber(o.r), tonumber(o.f)
	if rate and f and finite(f) and f > 0 then rate = rate / f end
	local cp = G.MakeCheckpoint(num(o.seen), num(o.sec) / 60, num(o.g1) - num(o.g), rate, info and info.minutes or 0)
	if not cp then return nil end
	local list = G.Checkpoints()
	list[#list + 1] = cp
	local kept = G.Keep(list, ns.Now())
	g.cp = {}
	for i, x in ipairs(kept) do g.cp[i] = encode(x) end
	return cp
end
G.Close = close

-- Logout: the session's figures saved for the next login.
function G.OnLogout()
	local g, c = record()
	local o = openOf(g)
	if not o then return end
	o.seen, o.g1, o.sec = ns.Now(), (GetMoney and GetMoney()) or 0, playedSince(c, o.d, o.s)
end

-- The world entered after a login: a reload goes on with the session
-- (Recap.lua's rule), a login closes the last one and opens a new one.
function G.OnEnter(initial, reload)
	local g, c = record()
	if not g then return end
	local o = openOf(g)
	local again = reload == true or (reload == nil and initial == nil and o and o.seen and ns.Now() - num(o.seen) < 30)
	if again and o then
		o.seen, o.g1, o.sec = nil, nil, nil
		return "reload"
	end
	close(c, g)
	G.Open(c)
	return "login"
end

G.entered = false
ns.On("PLAYER_LOGIN", function() G.entered = false end)
ns.On("PLAYER_ENTERING_WORLD", function(_, initial, reload)
	if G.entered then return end
	G.entered = true
	ns.Safe(G.FromApp)
	ns.Safe(G.OnEnter, initial, reload)
	if ns.Want then ns.Safe(ns.Want.Check) end
end)
ns.On("PLAYER_LOGOUT", function() ns.Safe(G.OnLogout) end)

-- --------------------------------------------------------------- words

local LEVER_WORDS = {
	more_time = { "più tempo al giorno (%d min)", "more time a day (%d min)" },
	one_more_day = { "un giorno in più a settimana", "one more day a week" },
	profession = { "prendere %s", "taking up %s" },
	no_reserve = { "non tenere la riserva", "not keeping the reserve" },
}
local RUNG_WORDS = {
	[0] = { "senza oro", "no gold" }, { "mercanti", "merchants" }, { "creazioni", "crafts" }, { "casa d'aste", "auction house" },
}

function G.LeverText(e, lang)
	local w = LEVER_WORDS[e.lever]
	if not w then return e.lever end
	local text = TL(lang, w[1], w[2])
	if e.lever == "more_time" then return string.format(text, floor(num(e.minutes) + 0.5)) end
	if e.lever == "profession" then
		local name = ns.ProfessionLabel and ns.ProfessionLabel(e.profession) or e.profession
		return string.format(text, ns.Plain(name or "?"))
	end
	return text
end

-- A day as a sentence says it after «entro» / "by": «oggi», «domani»,
-- «domenica» within a week, else «il 2 gennaio» (or «l'8 gennaio») /
-- "2 January", by the player's own calendar. `now`: the day it is said
-- on.
local WEEKDAYS = {
	{ "domenica", "Sunday" }, { "lunedì", "Monday" }, { "martedì", "Tuesday" }, { "mercoledì", "Wednesday" },
	{ "giovedì", "Thursday" }, { "venerdì", "Friday" }, { "sabato", "Saturday" },
}
local MONTHS = {
	{ "gennaio", "January" }, { "febbraio", "February" }, { "marzo", "March" }, { "aprile", "April" }, { "maggio", "May" },
	{ "giugno", "June" }, { "luglio", "July" }, { "agosto", "August" }, { "settembre", "September" }, { "ottobre", "October" },
	{ "novembre", "November" }, { "dicembre", "December" },
}
function G.WhenText(t, lang, now)
	local fmt, clock = date or (os and os.date), time or (os and os.time)
	now = now or ns.Now()
	local ok, a, b = pcall(function() return fmt("*t", t), fmt("*t", now) end)
	if not (ok and type(a) == "table" and type(b) == "table" and clock) then
		return string.format(TL(lang, "%d giorni", "%d days"), math.max(0, math.ceil((t - now) / 86400)))
	end
	local function noon(d) return clock({ year = d.year, month = d.month, day = d.day, hour = 12 }) end
	local days = floor((noon(a) - noon(b)) / 86400 + 0.5)
	if days == 0 then return TL(lang, "oggi", "today") end
	if days == 1 then return TL(lang, "domani", "tomorrow") end
	if days > 1 and days < 7 and WEEKDAYS[a.wday] then return TL(lang, WEEKDAYS[a.wday][1], WEEKDAYS[a.wday][2]) end
	local m = MONTHS[a.month] or MONTHS[1]
	-- (The article elided before 8 and 11, «l'8 gennaio», as the app says
	-- it: goal.rs `day_with_article`.)
	local article = (a.day == 8 or a.day == 11) and TL(lang, "l'%d %s", "%d %s") or TL(lang, "il %d %s", "%d %s")
	return string.format(article, a.day, TL(lang, m[1], m[2]))
end

-- A day gone by: «Oggi», «ieri», «martedì 30 dicembre» / "Tuesday 30
-- December", by the player's own calendar. (Not the "today" of a day to
-- come, above: French says «ce soir» there.)
function G.PastDay(t, lang)
	local fmt = date or (os and os.date)
	local ok, a = pcall(fmt, "*t", t)
	if not (ok and type(a) == "table") then return "?" end
	local day = ns.Play and ns.Play.LocalDay
	if day and day(t) == day(ns.Now()) then return TL(lang, "Oggi", "Today") end
	if day and day(t + 86400) == day(ns.Now()) then return TL(lang, "ieri", "yesterday") end
	local w, m = WEEKDAYS[a.wday] or WEEKDAYS[1], MONTHS[a.month] or MONTHS[1]
	return string.format(TL(lang, "%s %d %s", "%s %d %s"), TL(lang, w[1], w[2]), a.day, TL(lang, m[1], m[2]))
end

-- A chance as the pages say it: to the nearest 5 % (500 paths tell no
-- more), «meno del 5%» and «più del 95%» at the ends.
function G.PercentText(p, lang)
	local pct = floor(clamp(num(p), 0, 1) * 20 + 0.5) * 5
	if pct < 5 then return TL(lang, "meno del 5%", "under 5%") end
	if pct > 95 then return TL(lang, "più del 95%", "over 95%") end
	return pct .. "%"
end

-- «probabile entro il 2 gennaio» for odds worked out at `at`; nil when
-- no day within G.HORIZON is likely.
function G.LikelyText(odds, at, lang)
	if not (odds and odds.likely_day) then return nil end
	local day = num(at) + math.max(odds.likely_day - 1, 0) * 86400
	return string.format(TL(lang, "probabile entro %s", "likely by %s"), G.WhenText(day, lang))
end

-- The presets a goal is chosen from (never a typed number): the amounts
-- above the character's gold (G.TARGETS and the next round amount, three
-- at least, five at most), the deadlines and the time chips, each with
-- its words.
local SPAN_WORDS = { [7] = { "1 settimana", "1 week" }, [14] = { "2 settimane", "2 weeks" }, [30] = { "1 mese", "1 month" } }
local CHIP_WORDS = { short = { "Poco tempo", "Little time" }, usual = { "Il solito", "The usual" }, long = { "Tanto tempo", "Plenty of time" } }
local CHIP_ORDER = { "short", "usual", "long" }

-- The goal that is likely when this one is not, worked out at `at`, in a
-- line: «Con più tempo: 100g entro il 20 dicembre: 85% · probabile entro
-- venerdì», «Un obiettivo più piccolo: 50g entro …».
function G.LongerText(alt, g, at, lang)
	at = num(at)
	local line = string.format(TL(lang, "%s entro %s", "%s by %s"), ns.Coins(alt.target), G.WhenText(at + alt.days * 86400, lang)) .. ": " .. G.PercentText(alt.odds.p, lang)
	local when = G.LikelyText(alt.odds, at, lang)
	if when then line = line .. " · " .. when end
	if alt.target == g.target then return string.format(TL(lang, "Con più tempo: %s", "With more time: %s"), line) end
	return string.format(TL(lang, "Un obiettivo più piccolo: %s", "A smaller goal: %s"), line)
end

-- Its chip: «Passa a 2 settimane», «Passa a 50g in 1 mese».
function G.SwitchText(alt, g, lang)
	local w = SPAN_WORDS[alt.days]
	local span = w and TL(lang, w[1], w[2]) or string.format(TL(lang, "%d giorni", "%d days"), alt.days)
	if alt.target == g.target then return string.format(TL(lang, "Passa a %s", "Switch to %s"), span) end
	return string.format(TL(lang, "Passa a %s in %s", "Switch to %s in %s"), ns.Coins(alt.target), span)
end

G.RIDING, G.RIDING_LEVEL = 100 * 10000, 40

function G.Amounts()
	local cash = (GetMoney and GetMoney()) or 0
	local list, seen, out = { G.NextRound(cash) }, {}, {}
	for _, t in ipairs(G.TARGETS) do list[#list + 1] = t * 10000 end
	table.sort(list)
	for _, v in ipairs(list) do
		if v > cash and not seen[v] and #out < 5 then
			seen[v] = true
			out[#out + 1] = v
		end
	end
	while #out < 3 do out[#out + 1] = G.NextRound(out[#out]) end
	return out
end

function G.Presets(lang)
	local c = ns.Char and ns.Char()
	local days = c and (playDays(c)) or {}
	local out = { amounts = {}, spans = {}, chips = {} }
	-- The item wanted, while it is the goal; then the amounts. The first
	-- riding training is what most new characters save for: about 100 gold
	-- at level 40, the riding trainer says exactly.
	local g = G.Get()
	if g and g.item and not g.done then
		out.amounts[1] = { value = g.target, label = string.format(TL(lang, "questo oggetto (%s)", "this item (%s)"), ns.Coins(g.target)), tip = G.Name(g) }
	end
	local young = ((UnitLevel and UnitLevel("player")) or 60) < G.RIDING_LEVEL
	for _, v in ipairs(G.Amounts()) do
		if #out.amounts < 5 and not (out.amounts[1] and out.amounts[1].value == v) then
			local riding = young and v == G.RIDING
			out.amounts[#out.amounts + 1] = { value = v, label = riding and string.format(TL(lang, "%s mount", "%s mount"), ns.Coins(v)) or ns.Coins(v),
				tip = riding and TL(lang, "Circa quanto costa il primo addestramento per cavalcare, al livello 40: il prezzo esatto lo dice l'istruttore.", "About what the first riding training costs, at level 40: the riding trainer says the exact price.") or nil }
		end
	end
	for _, d in ipairs(G.DEADLINES) do
		local w = SPAN_WORDS[d]
		out.spans[#out.spans + 1] = { value = d, label = w and TL(lang, w[1], w[2]) or string.format(TL(lang, "%d giorni", "%d days"), d) }
	end
	for _, id in ipairs(CHIP_ORDER) do
		local w = CHIP_WORDS[id]
		local minutes, own = G.ChipMinutes(id, days)
		out.chips[#out.chips + 1] = { value = id, label = TL(lang, w[1], w[2]), minutes = floor(minutes + 0.5),
			tip = string.format(own and TL(lang, "%d minuti al giorno, dai tuoi giorni di gioco", "%d minutes a day, from your own days of play")
				or TL(lang, "%d minuti al giorno", "%d minutes a day"), floor(minutes + 0.5)) }
	end
	return out
end

function G.ChipLabel(chip, lang)
	local w = CHIP_WORDS[chip] or CHIP_WORDS.usual
	return TL(lang, w[1], w[2])
end

-- Not likely within G.HORIZON days: said of a plan with a spot farmed.
-- The sessions alone say how the player played, not what farming makes.
function G.HardText(lang)
	for _, a in ipairs(G.Activities()) do
		if a.farm and a.basis == "measured_here" then
			return string.format(TL(lang, "Con questo piano non è probabile nemmeno in %d giorni.", "With this plan it is not likely even in %d days."), G.HORIZON)
		end
	end
	return string.format(TL(lang, "Farma %d minuti e rifaccio il conto col tuo ritmo.", "Farm for %d minutes and I'll work it out again at your pace."), G.MEASURE)
end

-- The goal as Today's card shows it (Terminal.lua), the bar (Hud.lua) and
-- the welcome: { state, title, line, note, offer (a spot nearby that may
-- pay more, in words), lever, progress (0 to 1), have (in words), steps,
-- over, goal }.
--   none      no goal: the invitation (G.Presets)
--   working   the odds are being worked out for the first time
--   measure   nothing to farm is measured yet: the odds wait for it
--   set       the odds by the deadline and the likely day
--   hard      not likely within G.HORIZON days with this plan (`note`)
--   achieved  the gold is there
--   expired   the deadline passed
-- Reads only what is kept: nothing is worked out here (G.Shown).
function G.Card(lang)
	local g = G.Get()
	if not g then
		return { state = "none", title = TL(lang, "Obiettivo:", "Goal:") }
	end
	local cash = (GetMoney and GetMoney()) or 0
	local card = { goal = g, gold = cash, progress = clamp(cash / math.max(g.target, 1), 0, 1) }
	card.have = string.format(TL(lang, "%s di %s", "%s of %s"), ns.Coins(cash), ns.Coins(g.target))
	card.name = G.Name(g)
	local W = ns.Want
	-- Its gold was there: reached, though the gold is spent since.
	if g.done or cash >= g.target then
		card.state, card.progress = "achieved", 1
		if g.item and W and W.Bought(g) then
			card.title = string.format(TL(lang, "È tuo: %s", "It's yours: %s"), card.name)
		elseif g.item and cash >= g.target then
			card.buy = g.item
			card.title = string.format(TL(lang, "Hai l'oro per %s: ora compralo.", "You have the gold for %s: now buy it."), card.name)
		else
			card.title = string.format(TL(lang, "Obiettivo raggiunto: %s", "Goal reached: %s"), card.name)
		end
		card.line = TL(lang, "Scegli il prossimo:", "Choose the next one:")
		card.record, card.share = W and W.RecordText(lang) or nil, W and W.ShareText(W.LastReached(), lang) or nil
		return card
	end
	if g.daysLeft <= 0 then
		card.state = "expired"
		card.title = string.format(TL(lang, "Tempo scaduto: sei a %s di %s", "Time is up: you are at %s of %s"), ns.Coins(cash), ns.Coins(g.target))
		if g.item then card.title = card.title .. " · " .. card.name end
		card.line = TL(lang, "Scegli il prossimo:", "Choose the next one:")
		card.record = W and W.RecordText(lang) or nil
		return card
	end
	local head = string.format(TL(lang, "%s entro %s", "%s by %s"), card.name, G.WhenText(g.deadline, lang))
	card.head = head
	if g.was and g.was ~= g.target then
		card.moved = string.format(TL(lang, "Il prezzo è cambiato: %s, era %s quando l'hai scelto.", "Its price moved: %s, it was %s when you chose it."), ns.Coins(g.target), ns.Coins(g.was))
	end
	local shown = G.Shown() or {}
	local o = shown.odds
	card.odds, card.pending = o, shown.pending
	if not o then
		card.state = "working"
		card.title = head .. ": " .. TL(lang, "calcolo le probabilità…", "working out the odds…")
	elseif not o.measurable then
		card.state = "measure"
		local left = G.MeasureLeft()
		if left < G.MEASURE then
			card.title = head .. ": " .. string.format(TL(lang, "ancora %d min di farm e ti dico le probabilità", "%d more min of farming and I'll tell you the odds"), left)
		else
			card.title = head .. ": " .. string.format(TL(lang, "farma %d minuti e ti dico le probabilità", "farm %d minutes and I'll tell you the odds"), G.MEASURE)
		end
	else
		local likely = G.LikelyText(o, shown.at, lang)
		card.state = likely and "set" or "hard"
		card.chance = G.PercentText(o.p, lang)
		card.title = head .. ": " .. card.chance .. (likely and (" · " .. likely) or "")
		-- Not likely on any day the odds look at: said under it, of a plan
		-- with a spot farmed; else what would tell more. Likely: the spot
		-- nearby that may make more, if any.
		card.offer = G.OfferText(lang)
		card.note = likely and card.offer or not likely and G.HardText(lang) or nil
		local best = shown.lever and shown.lever.best
		if best then
			local effect = G.PercentText(best.odds.p, lang)
			local when = G.LikelyText(best.odds, cache.lever and cache.lever.at or shown.at, lang)
			if when then effect = effect .. ", " .. when end
			card.lever = string.format(TL(lang, "Aiuta di più: %s (%s)", "Helps most: %s (%s)"), G.LeverText(best, lang), effect)
		end
		-- Not likely by the deadline: the goal that is, with its chip.
		local alt = shown.longer and shown.longer.alt
		if alt then
			card.alt, card.longer, card.switch = alt, G.LongerText(alt, g, shown.longerAt or shown.at, lang), G.SwitchText(alt, g, lang)
		end
	end
	local s = G.Steps()
	card.steps, card.over, card.acts = s and s.steps or {}, s and s.over or false, s and s.acts or {}
	return card
end

-- The goal in one line for the bar (Hud.lua): how far, and the odds by
-- the deadline; second value the progress (0 to 1). nil without a goal.
function G.BarText(lang)
	local card = G.Card(lang)
	if card.state == "none" then return nil end
	if card.state == "achieved" or card.state == "expired" then return card.title, card.progress end
	local text = string.format(TL(lang, "Obiettivo: %s", "Goal: %s"), card.have)
	if card.chance then
		text = text .. " · " .. string.format(TL(lang, "%s entro %s", "%s by %s"), card.chance, G.WhenText(card.goal.deadline, lang))
	end
	return text, card.progress
end

-- The session so far against the plan, for its summary (Recap.lua):
-- { planned (nil: nothing was measured to plan with), real, minutes,
-- target, deadline, p (the odds by the deadline, nil while not
-- measurable), likely (the likely day, a time), reached }; nil without a
-- goal or under G.MIN_SESSION minutes. The odds are worked out here when
-- they are due (a session's end is a checkpoint), never in combat;
-- `kept`: only what is kept (the logout itself, a reload).
function G.SessionSummary(kept)
	local g = G.Get()
	-- (A goal reached in a session before this one has been told.)
	local o = openOf((record()))
	if g and g.done and o and finite(o.at) and g.done < o.at then return nil end
	local cp = g and G.Checkpoint()
	if not (cp and cp.minutes >= G.MIN_SESSION) then return nil end
	local out = { planned = cp.planned, real = cp.gold, minutes = cp.minutes, target = g.target, deadline = g.deadline, name = G.Name(g) }
	if g.done or ((GetMoney and GetMoney()) or 0) >= g.target then
		out.reached = true
		return out
	end
	if g.daysLeft <= 0 then return out end
	local at
	o = nil
	if kept or (ns.InCombat and ns.InCombat()) then
		local c = cache.odds
		if c and c.id == goalId(g) then o, at = c.value, c.at end
	else
		o = G.Odds()
		at = cache.odds and cache.odds.at
	end
	if o and o.measurable then
		out.p = o.p
		if o.likely_day then out.likely = num(at) + math.max(o.likely_day - 1, 0) * 86400 end
	end
	return out
end

-- The summary's line: «Sessione: previsto +2g, reale +1g 20s · 100g
-- entro domenica: 35% · probabile entro il 2 gennaio». `s`: G.SessionSummary
-- or what Recap.lua kept of it.
function G.SessionText(s, lang)
	if type(s) ~= "table" then return nil end
	local real = ns.Signed(num(s.real))
	local parts = {}
	-- (Only numbers are read: what is not one is left out.)
	if finite(s.planned) then
		parts[1] = string.format(TL(lang, "Sessione: previsto %s, reale %s", "This session: planned %s, real %s"), ns.Signed(s.planned), real)
	else
		parts[1] = string.format(TL(lang, "Sessione: reale %s, ancora nessuna previsione", "This session: real %s, no forecast yet"), real)
	end
	if s.reached then
		parts[2] = string.format(TL(lang, "Obiettivo raggiunto: %s", "Goal reached: %s"), s.name or ns.Coins(num(s.target)))
	elseif finite(s.p) and finite(s.deadline) and s.deadline > ns.Now() then
		parts[2] = string.format(TL(lang, "%s entro %s", "%s by %s"), s.name or ns.Coins(num(s.target)), G.WhenText(s.deadline, lang)) .. ": " .. G.PercentText(s.p, lang)
		if finite(s.likely) then parts[3] = string.format(TL(lang, "probabile entro %s", "likely by %s"), G.WhenText(s.likely, lang)) end
	end
	return table.concat(parts, " · ")
end

-- The link of /ac goal's line (a click in the chat, where the client
-- passes addon links on): the goal that is likely set (G.Switch).
local linksOn = false
local function goalLinks()
	if linksOn or not (EventRegistry and EventRegistry.RegisterCallback) then return linksOn end
	local ok = pcall(EventRegistry.RegisterCallback, EventRegistry, "SetItemRef", function(_, link)
		if link == "addon:AzerothCapital:goal:switch" then
			ns.Safe(function()
				if G.Switch() then
					G.Changed()
					G.Command("")
				end
			end)
		end
	end, G)
	linksOn = ok
	return linksOn
end

-- The goal in a few lines (/ac goal).
function G.Lines(lang)
	local g = G.Get()
	if not g then
		return { TL(lang, "Nessun obiettivo: sceglilo in Oggi con due clic, o scrivi per esempio /ac goal 100 week usual", "No goal: choose one in Today in two clicks, or type for example /ac goal 100 week usual") }
	end
	local out = {}
	out[#out + 1] = string.format(TL(lang, "Obiettivo: %s in %d giorni (ne restano %d), %d min al giorno", "Goal: %s in %d days (%d left), %d min a day"),
		G.Name(g), g.days, g.daysLeft, floor(g.minutes + 0.5))
	-- Reached: said as the card says it (no odds, no steps of a goal done).
	if g.done or ((GetMoney and GetMoney()) or 0) >= g.target then
		out[#out + 1] = G.Card(lang).title
		return out
	end
	if g.daysLeft <= 0 then
		out[#out + 1] = TL(lang, "La scadenza è passata: scegli un nuovo obiettivo.", "The deadline has passed: choose a new goal.")
		return out
	end
	-- Never worked out in combat: what is kept for this goal (G.Shown).
	local fight = ns.InCombat and ns.InCombat()
	local shown = fight and G.Shown() or nil
	local o
	if fight then o = shown and shown.odds else o = G.Odds() end
	if o and not o.measurable then
		out[#out + 1] = TL(lang, "Probabilità non ancora misurabili: farma 10 minuti e te le dico.", "Odds not measurable yet: farm 10 minutes and I'll tell you.")
	elseif o then
		out[#out + 1] = string.format(TL(lang, "Entro la scadenza: %d su 10.", "By the deadline: %d in 10."), o.tenths)
		if o.likely_day then
			if o.tenths < 8 then
				out[#out + 1] = string.format(TL(lang, "Entro la scadenza non è probabile; è probabile (8 su 10) entro %d giorni.", "Not likely by the deadline; likely (8 in 10) within %d days."), o.likely_day)
			else
				out[#out + 1] = string.format(TL(lang, "Probabile (8 su 10) entro %d giorni.", "Likely (8 in 10) within %d days."), o.likely_day)
			end
		else
			out[#out + 1] = G.HardText(lang)
		end
		local lever
		if fight then lever = shown and shown.lever else lever = G.Lever() end
		if lever and lever.best then
			local b = lever.best.odds
			out[#out + 1] = string.format(TL(lang, "Cosa la cambia: %s (%d su 10%s).", "What changes it: %s (%d in 10%s)."), G.LeverText(lever.best, lang), b.tenths,
				b.likely_day and string.format(TL(lang, ", probabile entro %d giorni", ", likely within %d days"), b.likely_day) or "")
		end
		-- Not likely by the deadline: the goal that is, and its link.
		local longer
		if fight then longer = shown and shown.longer else longer = G.LongerNow() end
		if longer and longer.alt then
			local line = G.LongerText(longer.alt, g, cache.longer and cache.longer.at, lang)
			if goalLinks() then line = line .. " |cff4fa3ff|Haddon:AzerothCapital:goal:switch|h[" .. G.SwitchText(longer.alt, g, lang) .. "]|h|r" end
			out[#out + 1] = line
		end
	end
	local offer = not fight and o and o.measurable and G.OfferText(lang)
	if offer then out[#out + 1] = offer end
	local p = G.Plan()
	if p and #p.stages > 0 then
		local parts = {}
		for _, s in ipairs(p.stages) do
			local w = RUNG_WORDS[s.rung]
			parts[#parts + 1] = string.format(TL(lang, "%s dal giorno %d", "%s from day %d"), TL(lang, w[1], w[2]), s.day + 1)
		end
		out[#out + 1] = string.format(TL(lang, "Gradini: %s.", "Rungs: %s."), table.concat(parts, ", "))
	end
	local steps, over = G.Next()
	if #steps > 0 then
		out[#out + 1] = over and TL(lang, "Prossimi passi (oltre il tempo di oggi):", "Next steps (past today's time):") or TL(lang, "Prossimi passi:", "Next steps:")
		local acts = G.Activities()
		for i, s in ipairs(steps) do out[#out + 1] = string.format("  %d. %s", i, G.StepText(s, acts, lang)) end
	end
	local r = G.Realised()
	if r.sessions > 0 then
		out[#out + 1] = string.format(TL(lang, "Sessioni controllate: %d · fai il %d%% del piano", "Sessions checked: %d · you make %d%% of the plan"), r.sessions, floor((r.observed or 1) * 100 + 0.5))
	end
	return out
end

local AMOUNTS = { ["50"] = 50, ["100"] = 100, ["250"] = 250, ["500"] = 500 }

local SPANS = { week = 7, settimana = 7, ["2weeks"] = 14, ["2settimane"] = 14, month = 30, mese = 30 }

-- /ac goal [amount] [span] [chip], /ac goal clear: presets only.
function G.Command(rest)
	local words = {}
	for w in tostring(rest or ""):lower():gmatch("%S+") do words[#words + 1] = w end
	-- The invitation put away on Today (Terminal.lua) comes back.
	local settings = ns.db and ns.db.settings
	if settings and settings.goalInvite == false then settings.goalInvite = nil end
	-- An item's link: that item is the goal (Want.lua).
	local item = tostring(rest or ""):match("item:(%d+)")
	if item and ns.Want then
		local done, why = ns.Want.Set(item)
		if not done then
			ns.Print(why or T("Non posso farne un obiettivo.", "It cannot be a goal."))
			return
		end
		words = {}
	elseif (words[1] == "storia" or words[1] == "history") and ns.Want then
		local lines = ns.Want.Lines()
		ns.Print(lines[1])
		for i = 2, #lines do print(lines[i]) end
		return
	end
	if words[1] == "clear" or words[1] == "togli" then
		G.Clear()
		ns.Print(T("Obiettivo tolto.", "Goal cleared."))
		return
	end
	if #words > 0 then
		local current = G.Get()
		local target = current and current.target or nil
		local days = current and current.days or 7
		local chip = current and current.chip or "usual"
		for _, w in ipairs(words) do
			if AMOUNTS[w] then
				target = AMOUNTS[w] * 10000
			elseif w == "next" or w == "prossimo" then
				target = G.NextRound((GetMoney and GetMoney()) or 0)
			elseif SPANS[w] then
				days = SPANS[w]
			elseif G.CHIPS[w] then
				chip = w
			end
		end
		if not (target and G.Set(target, days, chip, current and current.target == target and not current.done and current.item or nil)) then
			ns.Print(T("Obiettivo: /ac goal 50|100|250|500|next week|2weeks|month short|usual|long, o /ac goal e il link di un oggetto (Maiusc+clic)", "Goal: /ac goal 50|100|250|500|next week|2weeks|month short|usual|long, or /ac goal and an item's link (Shift-click)"))
			return
		end
	end
	local lines = G.Lines()
	ns.Print(lines[1])
	for i = 2, #lines do print(lines[i]) end
	-- No goal: Today, where one is chosen in two clicks.
	if not G.Get() and #words == 0 and ns.Terminal and ns.Terminal.ShowTab and not (ns.InCombat and ns.InCombat()) then
		ns.Terminal.ShowTab("today")
	end
	G.Changed()
end
