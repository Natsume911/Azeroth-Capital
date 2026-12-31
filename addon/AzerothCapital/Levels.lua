-- Azeroth Capital — the level of who buys. Nobody publishes how many
-- players there are at each level, but the auction house tells where they
-- are: an item usable from level 24 sells to characters around level 24.
-- Every item with a level weighed by its sales a day gives the levels of
-- the house's buyers; how that moves over a week says which levels will
-- buy more in two.
--
-- The rule is the app's (crates/capital-core/src/demand.rs; the cases in
-- fixtures/parity.lua are tested on both sides). With the app's data, its
-- figures; without, the addon's own: a scan says the level each item asks
-- (Scan.lua), the house's record what sells (History.lua).
--
-- Saved: db.levels[market][day] = "units of each range, …, median, share of
-- the units whose sales were seen between two scans" (V.KEEP days).

local _, ns = ...
local V = {}
ns.Levels = V

-- 1–9, 10–19, …, 50–59 and 60.
V.RANGES = 7
V.KEEP, V.WINDOW, V.AHEAD, V.MOST = 30, 7, 14, 2
-- Two days are compared only when most of what sold on both was seen
-- selling, not guessed.
V.SEEN = 0.5
-- The days between two records that can be compared, at least: a day's
-- difference carried on for V.AHEAD days would be mostly chance (the app's
-- `MIN_DAYS`, demand.rs).
V.APART = 5

local floor = math.floor
local function num(v) return tonumber(v) or 0 end

function V.Range(level)
	level = num(level)
	if level <= 1 then return nil end
	return level >= 60 and V.RANGES or floor(level / 10) + 1
end

function V.Label(range)
	if range >= V.RANGES then return "60" end
	return string.format("%d–%d", math.max(1, (range - 1) * 10), range * 10 - 1)
end

-- { units of each range, total, median } of { { level, units }, … }.
function V.Profile(list)
	local out = { total = 0 }
	for r = 1, V.RANGES do out[r] = 0 end
	local kept = {}
	for _, e in ipairs(list) do
		local r = V.Range(e[1])
		if r and num(e[2]) > 0 then
			out[r], out.total = out[r] + e[2], out.total + e[2]
			kept[#kept + 1] = e
		end
	end
	table.sort(kept, function(a, b) return a[1] < b[1] end)
	local half, sum = out.total / 2, 0
	for _, e in ipairs(kept) do
		sum = sum + e[2]
		if sum >= half then
			out.median = e[1]
			break
		end
	end
	return out
end

local function clamp(x, lo, hi) return math.max(lo, math.min(hi, x)) end

-- Where the ranges go: `now` and `before` (V.Profile, `days` apart; before
-- nil: nothing to compare), `ahead` days on: each range's share carried on
-- as it moved, twice at most, and all the sales the same way. { share = {},
-- was = {} or nil, later = {}, total, median, before, ahead }.
function V.Forecast(now, before, days, ahead)
	local out = { share = {}, later = {}, total = 1, median = now.median }
	if before and (num(days) < 1 or num(before.total) <= 0) then before = nil end
	local all = 0
	for r = 1, V.RANGES do
		out.share[r] = now.total > 0 and now[r] / now.total or 0
		out.later[r] = out.share[r]
		if before then
			out.was = out.was or {}
			out.was[r] = before[r] / before.total
			if out.was[r] > 0 and out.share[r] > 0 then
				out.later[r] = out.share[r] * clamp((out.share[r] / out.was[r]) ^ (ahead / days), 1 / V.MOST, V.MOST)
			end
		end
		all = all + out.later[r]
	end
	if all > 0 then for r = 1, V.RANGES do out.later[r] = out.later[r] / all end end
	if before then
		if now.total > 0 then out.total = clamp((now.total / before.total) ^ (ahead / days), 1 / V.MOST, V.MOST) end
		out.before = before.median
		if now.median and before.median then out.ahead = clamp(now.median + (now.median - before.median) / days * ahead, 1, 60) end
	end
	return out
end

-- What the buyers of a level's range will take in V.AHEAD days against now
-- (1.12: 12 % more), all the sales counted; a level in the last two of a
-- range looks at the next one too. nil: nothing to compare.
function V.Growth(view, level)
	if not (view and view.was) then return nil end
	local r = V.Range(math.max(2, num(level)))
	local now, later = view.share[r], view.later[r]
	if num(level) % 10 >= 8 and r < V.RANGES then now, later = now + view.share[r + 1], later + view.later[r + 1] end
	if now <= 0 then return nil end
	return later / now * view.total
end

-- ----------------------------------------------------------- the own record

local function record(market, create)
	local db = ns.db
	if not db or type(market) ~= "string" then return nil end
	if type(db.levels) ~= "table" then
		if not create then return nil end
		db.levels = {}
	end
	if type(db.levels[market]) ~= "table" then
		if not create then return nil end
		db.levels[market] = {}
	end
	return db.levels[market]
end

local function read(s)
	local v = {}
	for x in tostring(s):gmatch("[^,]+") do v[#v + 1] = num(x) end
	if #v < V.RANGES + 2 then return nil end
	local out = { total = 0, median = v[V.RANGES + 1], seen = v[V.RANGES + 2] }
	for r = 1, V.RANGES do out[r], out.total = v[r], out.total + v[r] end
	return out.total > 0 and out or nil
end

-- After a scan: `asks`: { [itemID] = the level it asks }, of what is worn,
-- drunk and used (materials and recipes tell nothing of a level).
function V.OnScan(scan, asks, pause)
	local H = ns.History
	if not (H and H.Sales and asks) then return end
	local list, seen, all, n = {}, 0, 0, 0
	for id, level in pairs(asks) do
		local s = H.Sales(id, scan.market)
		local day = s and num(s.day) or 0
		if day > 0 then
			list[#list + 1] = { level, day }
			all = all + day
			if s.from == "scans" then seen = seen + day end
		end
		n = n + 1
		if pause and n % 32 == 0 then pause() end
	end
	local p = V.Profile(list)
	if p.total <= 0 then return end
	local h, day = record(scan.market, true), floor(num(scan.at) / 86400)
	if not h then return end
	for d in pairs(h) do if num(d) < day - V.KEEP then h[d] = nil end end
	local text = {}
	for r = 1, V.RANGES do text[r] = string.format("%.1f", p[r]) end
	text[#text + 1], text[#text + 2] = tostring(p.median), string.format("%.2f", seen / all)
	h[day] = table.concat(text, ",")
end

-- The house's buyers now and in V.AHEAD days: V.Forecast's figures, and
-- `from`: "app" or "scans", `days` between the two compared. nil: nothing
-- known yet.
-- (Who buys hardly moves in some days: while the app's advice stands aside
-- its levels are still said where the addon's own scans have none.)
function V.View(market)
	local d = ns.AppFile and ns.AppFile()
	local app = d and type(d.levels) == "table" and d.levels or nil
	local own = app and ns.AppAside() and record(market or d.market)
	if app and type(app.now) == "table" and #app.now == V.RANGES and not (own and next(own)) then
		local out = { share = app.now, later = type(app.later) == "table" and app.later or app.now, was = type(app.was) == "table" and app.was or nil,
			total = tonumber(app.total) or 1, median = tonumber(app.median), before = tonumber(app.before), ahead = tonumber(app.ahead), days = tonumber(app.days), from = "app" }
		return out
	end
	market = market or (d and type(d.market) == "string" and d.market) or (ns.Scan and ns.Scan.Market and ns.Scan.Market())
	return ns.Memo("levels:" .. tostring(market), function()
		local h = record(market)
		local newest
		for day in pairs(h or {}) do if not newest or day > newest then newest = day end end
		local now = newest and read(h[newest])
		if not now then return nil end
		local best, days
		if now.seen >= V.SEEN then
			for day, s in pairs(h) do
				local p = day < newest and read(s) or nil
				if p and p.seen >= V.SEEN and newest - day >= V.APART and (not days or math.abs(newest - day - V.WINDOW) < math.abs(days - V.WINDOW)) then best, days = p, newest - day end
			end
		end
		local out = V.Forecast(now, best, days, V.AHEAD)
		out.from, out.days = "scans", days
		return out
	end)
end
