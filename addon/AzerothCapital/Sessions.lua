-- Azeroth Capital — farming sessions, measured by themselves: the
-- player's own pace (kills, openings and casts an active hour) and what a
-- session's loot made at this house's prices. No button: nothing to start
-- or stop.
--
-- A session begins with the first kill, loot or gathering in the open
-- world and ends after 10 minutes without any, on a change of zone or at
-- logout. Its active time counts the gaps between its farming events of 3
-- minutes or less (a gap the player spent away from the keyboard does not
-- count), plus the first event's share (the mean of those gaps). Nothing
-- is recorded inside an instance or while one of the game's addon
-- restrictions other than combat's is on; in combat, a value the game
-- keeps secret is left out.
--
--   Kills      a corpse looted (its GUID from the loot window when the
--              client gives it, else the dead creature under the mouse or
--              targeted, else the last kill not looted yet), or a
--              PARTY_KILL by the player or its pet whose GUID the game lets
--              read; the same GUID never counts twice.
--   Gathering  the loot window after the player's Herb Gathering, Mining
--              or Skinning: a node by its object when the client names it,
--              else by the item it gave most of (`h2447`, `m2770`);
--              fishing (IsFishingLoot) by zone.
--   Loot       the items taken (LOOT_SLOT_CLEARED; every slot on a client
--              without it) and the coins (GetMoney rising while a loot
--              window is open or has just closed). What is later sold to a
--              merchant is not income of the session: it is its loot.
--   Also       the XP gained (UnitXP), the repair paid during the session
--              or at the next merchant after it (GetRepairAllCost falling),
--              the character's level when it began and whether it was ever
--              in a group during it.
--
-- The minutes are the session's, not one creature's: in a camp of two
-- kinds each has half the kills over all the minutes. So what is measured
-- is the spot: a session belongs to the source it had most of (F.Main),
-- and all its loot counts over all its minutes (F.Spots).
--
-- Kept per character (`characters[guid].farm`, see docs/ADDON.md): the
-- last 200 sessions, each aggregated by source (never an event log), and
-- each source's running totals (300 at most). Only the zone, never a
-- position, never another player's name. A session of 5 active minutes or
-- more says one line in chat when it ends («Sessione a Elwynn Forest: 38
-- min, 51 uccisioni, bottino ~4g 20s ai prezzi di oggi (~6g 38s l'ora)»),
-- off with the options page's «Riepilogo delle sessioni di farming».
-- World.lua shows the pace in /ac farm and the creature's tooltip. A pace
-- and gold an hour are the engine's rules (capital-core session.rs),
-- checked on fixtures/parity.lua's `farm_hour`.

local _, ns = ...
local F = {}
ns.Farming = F

-- Seconds without a farming event that end a session.
F.END = 600
-- The longest gap between two events counted as active.
F.GAP = 180
-- Active seconds a session needs to be kept; to say its line in chat; a
-- pace needs to be said.
F.MIN_ACTIVE, F.MIN_LINE, F.MIN_PACE = 60, 300, 600
-- Sessions kept, sources' totals kept, kinds of item kept a source.
F.KEEP, F.SOURCES, F.ITEMS = 200, 300, 24
-- A gathering cast's loot window opens within this many seconds; the
-- coins of a loot window may arrive this long after it closed; a repair
-- this long after a session is still the session's.
F.CAST, F.MONEY, F.REPAIR = 5, 2, 7200

local function T(it, en) return ns.T(it, en) end
local function TL(lang, it, en)
	if lang == "it" then return it end
	if lang == "en" then return en end
	return ns.T(it, en)
end
local function num(v) return tonumber(v) or 0 end
local floor = math.floor

-- In memory: the session going on, the GUIDs it counted, the loot window
-- open and the one that just closed.
F.cur = nil
F.seen, F.skinned, F.opened, F.unlooted = {}, {}, {}, {}
-- Diagnostics for the self-test's notes.
F.skipped, F.secret, F.sources = 0, 0, nil

-- ------------------------------------------------------------ the rules

-- Kills (openings, casts) an active hour: `n` over `seconds`, only with
-- F.MIN_PACE active seconds or more (session.rs `pace`).
function F.Pace(n, seconds)
	n, seconds = num(n), num(seconds)
	if seconds < F.MIN_PACE or n <= 0 then return nil end
	return n * 3600 / seconds
end

-- What `pace` kills an hour make, a kill worth `perKill` while the market
-- takes every unit and `after` past `cap` kills a day (W.FarmValue), the
-- hour being the day's only farming there (session.rs `hour_worth`).
function F.HourWorth(pace, perKill, cap, after)
	pace, perKill = num(pace), num(perKill)
	if cap and after and pace > cap then return cap * perKill + (pace - cap) * after end
	return pace * perKill
end

-- Gold an hour from the sources measured ({ n, seconds, per_kill,
-- cap_kills, after_cap }): their HourWorth summed and rounded once; a
-- source without a pace left out; none: nil (session.rs `gold_per_hour`).
function F.PerHour(sources)
	local sum, any = 0, false
	for _, s in ipairs(sources or {}) do
		local p = F.Pace(s.n, s.seconds)
		if p then
			any = true
			sum = sum + F.HourWorth(p, s.per_kill, tonumber(s.cap_kills), tonumber(s.after_cap))
		end
	end
	if not any then return nil end
	return floor(sum + 0.5)
end

-- ---------------------------------------------------- what the game says

-- The gathering spells' ids (every rank), and the first rank whose name
-- tells a rank this table lacks.
F.SPELLS = {
	[2366] = "herb", [2368] = "herb", [3570] = "herb", [11993] = "herb",
	[2575] = "ore", [2576] = "ore", [3564] = "ore", [10248] = "ore",
	[8613] = "skin", [8617] = "skin", [8618] = "skin", [10768] = "skin",
	[3365] = "open",
}
local FIRST = { herb = 2366, ore = 2575, skin = 8613, open = 3365 }
local kinds = {}

-- "herb", "ore", "skin", "open" (a chest) or nil for a spell the player
-- cast.
function F.SpellKind(spellID)
	if spellID == nil or ns.Secret(spellID) then return nil end
	if F.SPELLS[spellID] then return F.SPELLS[spellID] end
	if kinds[spellID] ~= nil then return kinds[spellID] or nil end
	local name = C_Spell and C_Spell.GetSpellName
	local found = false
	if type(name) == "function" then
		local ok, a = pcall(name, spellID)
		if ok and type(a) == "string" and not ns.Secret(a) then
			for kind, id in pairs(FIRST) do
				local ok2, b = pcall(name, id)
				if ok2 and b == a then found = kind end
			end
		end
	end
	kinds[spellID] = found
	return found or nil
end

-- Why nothing is recorded here now: "instance", or the name of a
-- restriction of the game's other than combat's; nil when recording.
function F.Restricted()
	if IsInInstance then
		local ok, inside = pcall(IsInInstance)
		if ok and not ns.Secret(inside) and inside then return "instance" end
	end
	local R = C_RestrictedActions
	local types = Enum and Enum.AddOnRestrictionType
	if R and type(R.IsAddOnRestrictionActive) == "function" and type(types) == "table" then
		for name, kind in pairs(types) do
			if name ~= "Combat" then
				local ok, on = pcall(R.IsAddOnRestrictionActive, kind)
				if not ok or ns.Secret(on) or on then return tostring(name) end
			end
		end
	end
	return nil
end

-- The zone the player is in: the game's uiMap, a cave's or a building's
-- map walked up to its zone (Enum.UIMapType: 3 a zone); nil where the
-- client does not say.
function F.Zone()
	local get = C_Map and C_Map.GetBestMapForUnit
	if type(get) ~= "function" then return nil end
	local ok, map = pcall(get, "player")
	if not ok or ns.Secret(map) or type(map) ~= "number" then return nil end
	local info = C_Map.GetMapInfo
	for _ = 1, 4 do
		local i = type(info) == "function" and info(map) or nil
		if type(i) ~= "table" or not (num(i.mapType) > 3 and num(i.parentMapID) > 0) then break end
		map = i.parentMapID
	end
	return map
end

-- The id in a GUID of `kind` ("Creature", "GameObject"); nil for another
-- kind or a GUID the game keeps secret.
function F.GuidID(guid, kind)
	if type(guid) ~= "string" or ns.Secret(guid) then return nil end
	local k, _, _, _, _, id = strsplit("-", guid)
	if k ~= kind then return nil end
	return tonumber(id)
end

local function pack(...) return { n = select("#", ...), ... } end

-- The GUIDs the client gives as a loot slot's sources (GetLootSourceInfo,
-- where this client has it); nil without it.
local function slotSources(slot)
	if type(GetLootSourceInfo) ~= "function" then return nil end
	local r = pack(pcall(GetLootSourceInfo, slot))
	if not r[1] then return nil end
	local out = {}
	for k = 2, r.n, 2 do
		local guid = r[k]
		if type(guid) == "string" and not ns.Secret(guid) then out[#out + 1] = guid end
	end
	F.sources = true
	return out
end

-- The dead creature being looted when the loot window does not say: the
-- one under the mouse, else the one targeted.
local function deadCreature()
	if type(UnitIsDead) ~= "function" or type(UnitGUID) ~= "function" then return nil end
	for _, unit in ipairs({ "mouseover", "target" }) do
		local ok, dead = pcall(UnitIsDead, unit)
		if ok and not ns.Secret(dead) and dead then
			local ok2, guid = pcall(UnitGUID, unit)
			if ok2 and F.GuidID(guid, "Creature") then return guid end
		end
	end
	return nil
end

local function money()
	if type(GetMoney) ~= "function" then return nil end
	local ok, m = pcall(GetMoney)
	if not ok or ns.Secret(m) then return nil end
	return tonumber(m)
end

local function xp()
	if type(UnitXP) ~= "function" then return nil end
	local ok, now, most = pcall(function() return UnitXP("player"), UnitXPMax and UnitXPMax("player") end)
	if not ok or ns.Secret(now) or ns.Secret(most) then return nil end
	return tonumber(now), tonumber(most)
end

local function repairCost()
	if type(GetRepairAllCost) ~= "function" then return nil end
	local ok, cost = pcall(GetRepairAllCost)
	if not ok or ns.Secret(cost) then return nil end
	return tonumber(cost)
end

-- ----------------------------------------------------------- the record

-- The character's saved sessions, without creating anything.
local function saved()
	local db = ns.db
	local guid = UnitGUID and UnitGUID("player")
	local c = db and guid and type(db.characters) == "table" and db.characters[guid]
	return type(c) == "table" and type(c.farm) == "table" and c.farm or nil
end
F.Saved = saved

local function store()
	local c = ns.Char and ns.Char()
	if not c then return nil end
	if type(c.farm) ~= "table" then c.farm = {} end
	local f = c.farm
	if type(f.s) ~= "table" then f.s = {} end
	if type(f.t) ~= "table" then f.t = {} end
	return f
end

-- "item:units,item:units" ↔ { [item] = units } (the most units first
-- kept, F.ITEMS kinds at most).
local function encodeItems(items)
	local list = {}
	for id, units in pairs(items or {}) do
		if num(id) > 0 and num(units) > 0 then list[#list + 1] = { id, floor(units) } end
	end
	table.sort(list, function(a, b)
		if a[2] ~= b[2] then return a[2] > b[2] end
		return a[1] < b[1]
	end)
	for k = #list, F.ITEMS + 1, -1 do list[k] = nil end
	table.sort(list, function(a, b) return a[1] < b[1] end)
	local out = {}
	for _, e in ipairs(list) do out[#out + 1] = e[1] .. ":" .. e[2] end
	return table.concat(out, ",")
end

local function decodeItems(text)
	local out = {}
	for id, units in tostring(text or ""):gmatch("(%d+):(%d+)") do
		out[tonumber(id)] = (out[tonumber(id)] or 0) + tonumber(units)
	end
	return out
end

local function fields(text)
	local out = {}
	for part in (tostring(text or "") .. ";"):gmatch("([^;]*);") do out[#out + 1] = part end
	return out
end

-- A session's source: "count;coins;items".
function F.DecodeSource(text)
	local f = fields(text)
	return { n = num(f[1]), c = num(f[2]), i = decodeItems(f[3]) }
end

-- A source's totals: "count;active seconds;sessions;coins;last seen;items".
function F.DecodeTotal(text)
	if type(text) ~= "string" then return nil end
	local f = fields(text)
	return { n = num(f[1]), t = num(f[2]), k = num(f[3]), c = num(f[4]), at = num(f[5]), i = decodeItems(f[6]) }
end

local function encodeTotal(t)
	return string.format("%d;%d;%d;%d;%d;%s", t.n, t.t, t.k, t.c, t.at, encodeItems(t.i))
end

-- A source's totals over the kept sessions: { n, t, k, c, at, i }, nil
-- when the player has none.
function F.Totals(key)
	local f = saved()
	return f and type(f.t) == "table" and F.DecodeTotal(f.t[key]) or nil
end

-- The active seconds of a session: its events' gaps and the first event's
-- share.
local function activeOf(cur)
	local active = cur.s
	if cur.n >= 2 then active = active + active / (cur.n - 1) end
	return floor(active + 0.5)
end

-- The session going on, as F.Close would keep it now (`src` by source, not
-- encoded), nil without one of F.MIN_ACTIVE active seconds. The paces
-- count it: ten minutes of farming are a pace while the farming goes on,
-- not only once it is over.
function F.Live()
	local cur = F.cur
	if not cur or ns.Now() - cur.e > F.END then return nil end
	local active = activeOf(cur)
	if active < F.MIN_ACTIVE then return nil end
	return { m = cur.m, at = cur.at, e = cur.e, s = active, c = cur.c, l = cur.l, g = cur.g, src = cur.src }
end

-- A source's count and active time over the kept sessions and the one
-- going on: { n, t, k }, nil without any.
function F.Paced(key)
	local t, live = F.Totals(key), F.Live()
	local s = live and live.src[key]
	if not s or s.n <= 0 then return t end
	return { n = (t and t.n or 0) + s.n, t = (t and t.t or 0) + live.s, k = (t and t.k or 0) + 1 }
end

-- The source a session had most of (the first by name on a tie): the
-- spot it was farmed at. nil for a session without any.
function F.Main(rec)
	local main, most
	for key, text in pairs(type(rec) == "table" and type(rec.src) == "table" and rec.src or {}) do
		local n = type(text) == "table" and num(text.n) or F.DecodeSource(text).n
		if n > 0 and (not most or n > most or (n == most and tostring(key) < tostring(main))) then main, most = key, n end
	end
	return main
end

-- A session added to the spot it belongs to (`by`: { [main source] = {
-- n (its kills, gatherings or casts: those of its main source's kind), t
-- (active seconds), k (sessions), c (coins), i (every item looted), src
-- (each source's count), m, e (the newest session's zone and end) } }).
function F.AddSpot(by, rec, main)
	main = main or F.Main(rec)
	if not main then return nil end
	local spot = by[main]
	if not spot then
		spot = { n = 0, t = 0, k = 0, c = 0, i = {}, src = {}, m = rec.m, e = 0 }
		by[main] = spot
	end
	spot.n, spot.t, spot.k, spot.c = spot.n + num(F.Counts(rec)[F.KindOf(main)]), spot.t + num(rec.s), spot.k + 1, spot.c + num(rec.c)
	if num(rec.e) >= spot.e then spot.m, spot.e = rec.m, num(rec.e) end
	for key, text in pairs(rec.src) do
		local s = type(text) == "table" and text or F.DecodeSource(text)
		spot.src[key] = (spot.src[key] or 0) + num(s.n)
		for id, units in pairs(s.i or {}) do spot.i[id] = (spot.i[id] or 0) + units end
	end
	return spot
end

-- The character's sessions by spot, the kept ones and the one going on
-- (F.AddSpot's), read again only when a session is added or while one goes
-- on. Second value: what changes with them (a caller's own cache).
local spots = {}
function F.Spots()
	local f = saved()
	local list = f and type(f.s) == "table" and f.s or {}
	local last = list[#list]
	if not (spots.by and spots.list == list and spots.n == #list and spots.last == last) then
		local by = {}
		for _, rec in ipairs(list) do
			if type(rec) == "table" then F.AddSpot(by, rec) end
		end
		spots = { by = by, list = list, n = #list, last = last, id = (spots.id or 0) + 1 }
	end
	local live = F.Live()
	if not live then return spots.by, tostring(spots.id) end
	-- The spot being farmed, with the session going on: a copy, the kept
	-- ones stay as they are.
	local main = F.Main(live)
	local by = {}
	for key, spot in pairs(spots.by) do by[key] = spot end
	if main and by[main] then
		local copy = {}
		for k, v in pairs(by[main]) do copy[k] = v end
		copy.i, copy.src = {}, {}
		for k, v in pairs(by[main].i) do copy.i[k] = v end
		for k, v in pairs(by[main].src) do copy.src[k] = v end
		by[main] = copy
	end
	F.AddSpot(by, live, main)
	return by, spots.id .. ":" .. live.e .. ":" .. num(F.cur and F.cur.n) .. ":" .. num(live.c)
end

-- The minutes of farming still to do for a first pace: F.MIN_PACE's,
-- whole, less those at the spot already, in the sessions kept (a /reload
-- closes one) and in the one going on. `key`: at that source's spot; else
-- at the one nearest to a pace, of those without one.
function F.MinutesToPace(key)
	local live = F.Live()
	local done = live and (not key or live.src[key]) and live.s or 0
	for main, spot in pairs(F.Spots()) do
		if main == key or (not key and num(spot.t) < F.MIN_PACE) then done = math.max(done, num(spot.t)) end
	end
	return math.max(math.ceil((F.MIN_PACE - done) / 60), 1)
end

-- The player's own count of a source: its totals and the session going
-- on.
function F.Own(key)
	local t = F.Totals(key)
	local n = t and t.n or 0
	local s = F.cur and F.cur.src[key]
	if s then n = n + s.n end
	return n
end

-- ----------------------------------------------------------- a session

-- The character's level now; nil where the client does not say.
local function level()
	local l = type(UnitLevel) == "function" and UnitLevel("player") or nil
	l = not ns.Secret(l) and tonumber(l) or nil
	return l and l > 0 and l or nil
end

-- Whether the character is in a group now.
local function grouped()
	if type(IsInGroup) ~= "function" then return false end
	local ok, inside = pcall(IsInGroup)
	return ok and not ns.Secret(inside) and inside and true or false
end

local function newSession(now, map)
	F.seen, F.skinned, F.opened, F.unlooted = {}, {}, {}, {}
	F.xp, F.xpMax = xp()
	F.cur = { m = map, at = now, e = now, s = 0, n = 0, c = 0, x = 0, l = level(), src = {} }
	return F.cur
end

-- A farming event now: the session it belongs to (a new one after
-- F.END seconds without any, or in another zone), its active time moved
-- on. nil where the client gives no zone.
function F.Touch(now)
	local map = F.Zone()
	if not map then return nil end
	local cur = F.cur
	if cur and (now - cur.e > F.END or cur.m ~= map) then
		F.Close(cur.m ~= map and "zone" or "idle")
		cur = nil
	end
	if not cur then
		cur = newSession(now, map)
	else
		local gap = now - cur.e
		if gap > 0 and gap <= F.GAP and not cur.afk then cur.s = cur.s + gap end
		cur.afk = nil
		cur.e = math.max(cur.e, now)
	end
	cur.n = cur.n + 1
	if not cur.g and grouped() then cur.g = 1 end
	-- Ten active minutes: a pace, and what waits for it (the goal's odds)
	-- can be said now.
	if not cur.paced and activeOf(cur) >= F.MIN_PACE then
		cur.paced = true
		ns.Touch()
		if ns.Goal and ns.Goal.Changed then ns.Goal.Changed() end
	end
	return cur
end

local function source(cur, key)
	local s = cur.src[key]
	if not s then
		s = { n = 0, c = 0, i = {} }
		cur.src[key] = s
	end
	return s
end

local function count(cur, key)
	local s = source(cur, key)
	s.n = s.n + 1
end

local function addItem(cur, key, item, units)
	local s = source(cur, key)
	s.i[item] = (s.i[item] or 0) + units
end

local KIND = { c = "kill", s = "gathering", o = "gathering", h = "gathering", m = "gathering", f = "fishing", x = "other" }
function F.KindOf(key) return KIND[tostring(key):sub(1, 1)] end

-- A record's counts by kind: kills, gatherings (nodes and skinning),
-- fishing casts.
function F.Counts(rec)
	local out = { kill = 0, gathering = 0, fishing = 0, other = 0 }
	for key, text in pairs(rec.src or {}) do
		local kind = F.KindOf(key)
		local n = type(text) == "table" and num(text.n) or F.DecodeSource(text).n
		if kind then out[kind] = out[kind] + n end
	end
	return out
end

-- Everything a record looted, by item, and its coins.
function F.Loot(rec)
	local items = {}
	for _, text in pairs(rec.src or {}) do
		local s = type(text) == "table" and text or F.DecodeSource(text)
		for id, units in pairs(s.i or {}) do items[id] = (items[id] or 0) + units end
	end
	return items, num(rec.c)
end

local function addTotal(t, key, s, active, at)
	local old = F.DecodeTotal(t[key]) or { n = 0, t = 0, k = 0, c = 0, at = 0, i = {} }
	old.n, old.t, old.k, old.c, old.at = old.n + s.n, old.t + active, old.k + 1, old.c + s.c, at
	for id, units in pairs(s.i) do old.i[id] = (old.i[id] or 0) + units end
	t[key] = encodeTotal(old)
end

-- At most F.SOURCES totals: the ones seen longest ago leave first.
local function trimTotals(t)
	local keys = {}
	for key, text in pairs(t) do keys[#keys + 1] = { key, (F.DecodeTotal(text) or {}).at or 0 } end
	if #keys <= F.SOURCES then return end
	table.sort(keys, function(a, b)
		if a[2] ~= b[2] then return a[2] < b[2] end
		return a[1] < b[1]
	end)
	for k = 1, #keys - F.SOURCES do t[keys[k][1]] = nil end
end

-- Ends the session going on (`why`: "idle", "zone", "logout"): kept when
-- it had F.MIN_ACTIVE active seconds or more, its sources added to their
-- totals, and its line put in the news feed (not at logout). Returns the
-- record.
function F.Close(why)
	local cur = F.cur
	F.cur = nil
	F.seen, F.skinned, F.opened, F.unlooted, F.window, F.closed = {}, {}, {}, {}, nil, nil
	if not cur then return nil end
	local active = activeOf(cur)
	if active < F.MIN_ACTIVE then return nil end
	local f = store()
	if not f then return nil end
	local rec = { m = cur.m, at = cur.at, e = cur.e, s = active, c = cur.c, x = cur.x > 0 and cur.x or nil, r = cur.r, l = cur.l, g = cur.g, src = {} }
	local kills = 0
	for key, s in pairs(cur.src) do
		rec.src[key] = string.format("%d;%d;%s", s.n, s.c, encodeItems(s.i))
		if F.KindOf(key) == "kill" then kills = kills + s.n end
		addTotal(f.t, key, s, active, cur.e)
	end
	rec.k = kills
	f.s[#f.s + 1] = rec
	if ns.Learn then ns.Safe(ns.Learn.OnFarm, rec) end
	while #f.s > F.KEEP do table.remove(f.s, 1) end
	trimTotals(f.t)
	if why ~= "logout" and ns.db.settings.farmLine ~= false and active >= F.MIN_LINE then
		ns.Safe(function() ns.Notify("farm", F.LineText(rec)) end)
	end
	return rec
end

-- The farming under way for a live meter: { zone, minutes (active), gold
-- (its loot at the prices the farm list uses), hour (that an active hour),
-- best (the player's best measured gold an hour on another spot, nil
-- without one), kills }; nil while none goes on or before its first active
-- minute.
function F.Now()
	local live, W = F.Live(), ns.World
	if not (live and W and W.LootValue) then return nil end
	local items, coins = F.Loot(live)
	local gold = W.LootValue(items, coins)
	return {
		zone = (W.ZoneName and W.ZoneName(live.m)) or ("#" .. tostring(live.m)), minutes = floor(live.s / 60 + 0.5), gold = gold,
		hour = floor(gold * 3600 / live.s + 0.5), best = W.BestHour and W.BestHour(F.Main(live)) or nil, kills = F.Counts(live).kill,
	}
end

-- After F.END seconds without an event the session is over (a ticker
-- asks; an event would close it too).
function F.Tick()
	local cur = F.cur
	if not (cur and ns.Now() - cur.e > F.END) then return nil end
	local rec = F.Close("idle")
	-- The step was the farming itself: Today and the bar say the next one.
	if ns.Terminal and ns.Terminal.RefreshToday then ns.Safe(ns.Terminal.RefreshToday) end
	if ns.Hud and ns.Hud.Soon then ns.Safe(ns.Hud.Soon) end
	if ns.Meter and ns.Meter.Shown() then ns.Safe(ns.Meter.Soon) end
	return rec
end

-- The free slots of the general bags when they are about to end (F.ROOM or
-- fewer), else nil.
F.ROOM = 3
function F.Room()
	local free = ns.Vendor and ns.Vendor.FreeSlots and ns.Vendor.FreeSlots()
	return free and free <= F.ROOM and free or nil
end

-- What a merchant pays for the grey items in the bags. (Read as they are,
-- in a fight too: nothing here weighs the rest of what they hold.)
function F.Greys()
	local C, G, sum = C_Container, ns.Guard, 0
	if not (C and C.GetContainerNumSlots and C.GetContainerItemInfo and G and G.VendorPrice) then return 0 end
	for bag = 0, 4 do
		for slot = 1, num(C.GetContainerNumSlots(bag)) do
			local info = C.GetContainerItemInfo(bag, slot)
			if type(info) == "table" and info.itemID and G.Poor(info.itemID) then sum = sum + num(G.VendorPrice(info.itemID)) * num(info.stackCount or 1) end
		end
	end
	return sum
end

-- That, in words.
function F.RoomText(free)
	if free <= 0 then return T("Borse piene: quello che cade resta a terra", "Bags full: what drops stays on the ground") end
	if free == 1 then return T("Borse quasi piene: 1 posto", "Bags almost full: 1 slot") end
	return string.format(T("Borse quasi piene: %d posti", "Bags almost full: %d slots"), free)
end

-- Said once a session, to who farms with nothing on screen that says it
-- (the meter does, Meter.lua).
function F.OnBags()
	local cur = F.cur
	if not cur or cur.told or ns.db.settings.farmLine == false or activeOf(cur) < F.MIN_LINE then return nil end
	local free = F.Room()
	if not free or ns.Meter and ns.Meter.Shown() then return nil end
	cur.told = true
	return ns.Notify("farm", F.RoomText(free) .. ". " .. T("Un mercante compra tutto quello che non vendi all'asta.", "A merchant buys whatever you do not sell at auction."),
		{ key = "bags", action = "seller", urgent = true, short = F.RoomText(free) })
end

-- The line at the end of a session: «Sessione a Elwynn Forest: 38 min,
-- 51 uccisioni, bottino ~4g 20s ai prezzi di oggi (~6g 38s l'ora)».
function F.LineText(rec, lang)
	local W = ns.World
	local zone = (W and W.ZoneName and W.ZoneName(rec.m)) or ("#" .. tostring(rec.m))
	local n = F.Counts(rec)
	local parts = { string.format("%d min", math.max(1, floor(num(rec.s) / 60 + 0.5))) }
	if n.kill > 0 then parts[#parts + 1] = n.kill == 1 and TL(lang, "1 uccisione", "1 kill") or string.format(TL(lang, "%d uccisioni", "%d kills"), n.kill) end
	if n.gathering > 0 then parts[#parts + 1] = n.gathering == 1 and TL(lang, "1 raccolta", "1 gathering") or string.format(TL(lang, "%d raccolte", "%d gatherings"), n.gathering) end
	if n.fishing > 0 then parts[#parts + 1] = n.fishing == 1 and TL(lang, "1 lancio", "1 cast") or string.format(TL(lang, "%d lanci", "%d casts"), n.fishing) end
	local text = string.format(TL(lang, "Sessione a %s: ", "Session in %s: "), zone) .. table.concat(parts, ", ")
	if W and W.LootValue then
		local items, coins = F.Loot(rec)
		local value, unpriced = W.LootValue(items, coins)
		local priced = ns.Welcome.Prices()
		local hour = floor(value * 3600 / math.max(1, num(rec.s)) + 0.5)
		text = text .. string.format(priced == "pack" and TL(lang, ", bottino ~%s ai prezzi soliti (~%s l'ora)", ", loot ~%s at the usual prices (~%s an hour)")
			or priced and TL(lang, ", bottino ~%s ai prezzi di oggi (~%s l'ora)", ", loot ~%s at today's prices (~%s an hour)")
			or TL(lang, ", bottino ~%s ai prezzi dei mercanti (~%s l'ora)", ", loot ~%s at merchants' prices (~%s an hour)"), ns.Coins(value), ns.Coins(hour))
		if unpriced > 0 then
			text = text .. string.format(TL(lang, "; %d oggetti senza prezzo non contati", "; %d items without a price not counted"), unpriced)
		end
	end
	return text
end

-- ------------------------------------------------------------- the loot

-- The item it gave most of (the lowest id on a tie).
local function mainItem(slots)
	local best, most
	for _, s in pairs(slots) do
		if s.item and (not most or s.units > most or (s.units == most and s.item < best)) then best, most = s.item, s.units end
	end
	return best
end

-- The GUIDs of `kind` among the slots' sources, in slot order, once each.
local function sourceGuids(slots, kind)
	local out, seen = {}, {}
	for slot = 1, #slots do
		for _, guid in ipairs(slots[slot].src or {}) do
			if not seen[guid] and F.GuidID(guid, kind) then
				seen[guid] = true
				out[#out + 1] = guid
			end
		end
	end
	return out
end

local function signature(slots, left)
	local list = {}
	for slot = 1, #slots do
		local s = slots[slot]
		if s.item and not (left and s.done) then list[#list + 1] = s.item .. "x" .. s.units end
	end
	table.sort(list)
	return table.concat(list, ",")
end

-- The window opened: who it is from, counted, and its slots kept to add
-- each item when it is taken.
function F.OnLoot(fromItem)
	F.window = nil
	if not F.on or type(GetNumLootItems) ~= "function" or type(GetLootSlotLink) ~= "function" or type(GetLootSlotInfo) ~= "function" then return nil end
	-- A container opened from the bags: the container was loot already.
	if fromItem then return nil end
	local D = ns.Disenchant
	if D and D.pending and D.pending.done then return nil end
	local why = F.Restricted()
	if why then
		F.skipped, F.skipWhy = F.skipped + 1, why
		return nil
	end
	local now = ns.Now()
	local slots = {}
	local moneyType = Enum and Enum.LootSlotType and Enum.LootSlotType.Money
	for slot = 1, num(GetNumLootItems()) do
		local s = { src = slotSources(slot) }
		local link = GetLootSlotLink(slot)
		local item = type(link) == "string" and not ns.Secret(link) and tonumber(link:match("item:(%d+)")) or nil
		local isMoney = moneyType and GetLootSlotType and GetLootSlotType(slot) == moneyType
		if item and not isMoney then
			local qty = select(3, GetLootSlotInfo(slot))
			s.item, s.units = item, math.max(1, floor(ns.Secret(qty) and 1 or num(qty)))
		end
		slots[slot] = s
	end
	if #slots == 0 then return nil end
	local cast = F.cast
	F.cast = nil
	if cast and now - cast.at > F.CAST then cast = nil end
	local fishing = IsFishingLoot and IsFishingLoot()
	if ns.Secret(fishing) then fishing = false end
	local cur = F.Touch(now)
	if not cur then return nil end
	local key
	if fishing then
		key = "f" .. cur.m
		count(cur, key)
	elseif cast and (cast.kind == "herb" or cast.kind == "ore") then
		local guid = sourceGuids(slots, "GameObject")[1]
		local object = guid and F.GuidID(guid, "GameObject")
		local main = mainItem(slots)
		key = object and ("o" .. object) or (main and ((cast.kind == "herb" and "h" or "m") .. main)) or "x0"
		if not (guid and F.opened[guid]) then count(cur, key) end
		if guid then F.opened[guid] = true end
	elseif cast and cast.kind == "skin" then
		local guid = sourceGuids(slots, "Creature")[1] or deadCreature()
		key = "s" .. tostring(guid and F.GuidID(guid, "Creature") or 0)
		if not (guid and F.skinned[guid]) then count(cur, key) end
		if guid then F.skinned[guid] = true end
	elseif cast or #sourceGuids(slots, "GameObject") > 0 then
		-- A chest, or another thing opened.
		key = "x0"
		count(cur, key)
	else
		-- A corpse, or several with area loot.
		local guids = sourceGuids(slots, "Creature")
		if #guids == 0 then guids = { deadCreature() } end
		if #guids == 0 then
			-- The last kill not looted yet, else a creature not told.
			local last = F.unlooted[#F.unlooted]
			if last and now - last.at <= 120 then guids = { last.guid } end
		end
		for _, guid in ipairs(guids) do
			local npc = F.GuidID(guid, "Creature")
			local k = "c" .. npc
			key = key or k
			if not F.seen[guid] then
				F.seen[guid] = true
				count(cur, k)
			end
			for i = #F.unlooted, 1, -1 do
				if F.unlooted[i].guid == guid then table.remove(F.unlooted, i) end
			end
		end
		if not key then
			key = "c0"
			-- The same corpse opened again with what was left in it.
			local left = F.left
			if not (left and now - left.at <= 30 and left.sig == signature(slots)) then count(cur, key) end
		end
		-- Each slot to its own creature when the client says.
		for slot = 1, #slots do
			for _, guid in ipairs(slots[slot].src or {}) do
				local npc = F.GuidID(guid, "Creature")
				if npc and not slots[slot].key then slots[slot].key = "c" .. npc end
			end
		end
	end
	local w = { key = key, slots = slots, unknown = key == "c0", at = now }
	for slot = 1, #slots do slots[slot].key = slots[slot].key or key end
	F.window = w
	F.money = money()
	-- A client that does not say which slots are taken: every slot counts.
	if not F.cleared then
		for slot = 1, #slots do F.Taken(slot) end
	end
	return w
end

-- A slot taken: its item counts in the session.
function F.Taken(slot)
	local w, cur = F.window, F.cur
	local s = w and w.slots[tonumber(slot) or 0]
	if not (s and cur and s.item) or s.done then return end
	s.done = true
	addItem(cur, s.key, s.item, s.units)
end

function F.OnLootClosed()
	local w = F.window
	F.window = nil
	if not w then return end
	F.closed = { at = ns.Now(), w = w }
	F.left = w.unknown and { at = ns.Now(), sig = signature(w.slots, true) } or nil
end

-- Coins arriving while a loot window is open or has just closed are the
-- session's.
function F.OnMoney()
	local now = money()
	if not now then return end
	local before = F.money
	F.money = now
	local w = F.window or (F.closed and ns.Now() - F.closed.at <= F.MONEY and F.closed.w) or nil
	local cur = F.cur
	if not (before and w and cur and now > before) then return end
	local delta = now - before
	cur.c = cur.c + delta
	local s = source(cur, w.key)
	s.c = s.c + delta
end

-- A creature the player (or its pet) killed, when the game lets the GUIDs
-- be read.
function F.OnKill(attacker, target)
	if not F.on or F.Restricted() then return nil end
	if ns.Secret(attacker) or ns.Secret(target) then
		F.secret = F.secret + 1
		return nil
	end
	local me = UnitGUID and UnitGUID("player")
	local pet = UnitGUID and UnitGUID("pet")
	if attacker ~= me and not (pet and attacker == pet and pet ~= me) then return nil end
	local npc = F.GuidID(target, "Creature")
	if not npc or F.seen[target] then return nil end
	local now = ns.Now()
	local cur = F.Touch(now)
	if not cur then return nil end
	F.seen[target] = true
	count(cur, "c" .. npc)
	F.unlooted[#F.unlooted + 1] = { guid = target, at = now }
	while #F.unlooted > 20 do table.remove(F.unlooted, 1) end
	return true
end

function F.OnCast(unit, spellID)
	if ns.Secret(unit) or unit ~= "player" then return end
	local kind = F.SpellKind(spellID)
	if kind then F.cast = { kind = kind, at = ns.Now() } end
end

function F.OnXP()
	local now, most = xp()
	if not now then return end
	local cur = F.cur
	if cur and F.xp then
		local delta = now - F.xp
		-- A level gained: the rest of the old level, then the new one's.
		if delta < 0 then delta = math.max(0, num(F.xpMax) - F.xp) + now end
		cur.x = cur.x + delta
	end
	F.xp, F.xpMax = now, most
end

function F.OnFlags(unit)
	if ns.Secret(unit) or unit ~= "player" or not F.cur or type(UnitIsAFK) ~= "function" then return end
	local ok, afk = pcall(UnitIsAFK, "player")
	if ok and not ns.Secret(afk) and afk then F.cur.afk = true end
end

-- A merchant's window: what a repair costs now; when it falls, the
-- difference was paid, by the session going on, else by the last one
-- when this is the first merchant within F.REPAIR seconds after it.
function F.OnMerchant()
	F.repair = repairCost()
	F.repairTo = nil
	if F.cur then
		F.repairTo = F.cur
	else
		local f = saved()
		local last = f and f.s and f.s[#f.s]
		if type(last) == "table" and last.r == nil and ns.Now() - num(last.e) <= F.REPAIR then F.repairTo = last end
	end
end

function F.OnRepair()
	local before = F.repair
	local now = repairCost()
	if not (before and now) then return end
	F.repair = now
	local to = F.repairTo
	if now < before and to then to.r = num(to.r) + (before - now) end
end

function F.OnZone()
	local cur = F.cur
	if cur and F.Zone() ~= cur.m then F.Close("zone") end
end

-- --------------------------------------------------------------- attach

F.NEEDS = { { "GetNumLootItems", "function" }, { "GetLootSlotLink", "function" }, { "GetLootSlotInfo", "function" }, { "GetMoney", "function" }, { "C_Map.GetBestMapForUnit", "function" } }

-- On when this client has what a session reads; off, and why, otherwise.
function F.Attach()
	local N = ns.Native
	local missing = N and N.Missing(F.NEEDS)
	local valid = C_EventUtils and C_EventUtils.IsEventValid
	if not missing and valid then
		for _, event in ipairs({ "LOOT_OPENED", "LOOT_CLOSED", "PLAYER_MONEY" }) do
			if not valid(event) then missing = event end
		end
	end
	F.on, F.why = missing == nil, missing
	F.cleared = not valid or valid("LOOT_SLOT_CLEARED") ~= false
	if F.on and not F.ticker and C_Timer and C_Timer.NewTicker then
		F.ticker = C_Timer.NewTicker(30, function() ns.Safe(F.Tick) end)
	end
	return F.on
end

-- The self-test's row: { n, ok, x }.
function F.SelftestRow()
	local label = T("Sessioni di farming: il tuo ritmo", "Farming sessions: your pace")
	if not F.on then
		return { n = label, ok = false, x = T("spento: manca ", "off: missing ") .. tostring(F.why or "?") }
	end
	local why = F.Restricted()
	if why then
		return { n = label, ok = true, x = string.format(T("in pausa qui: il gioco limita gli addon (%s), niente viene registrato", "paused here: the game restricts addons (%s), nothing is recorded"), why) }
	end
	local f = saved()
	local kept, paced = f and #(f.s or {}) or 0, 0
	for key in pairs(f and f.t or {}) do
		local t = F.Totals(key)
		if t and F.Pace(t.n, t.t) then paced = paced + 1 end
	end
	if kept == 0 then
		return { n = label, ok = true, x = T("registra da sé: nessuna sessione ancora (uccidi, raccogli o pesca nel mondo aperto)", "records by itself: no session yet (kill, gather or fish in the open world)") }
	end
	return { n = label, ok = true, x = string.format(T("registra da sé: %d sessioni tenute, ritmo misurato su %d fonti", "records by itself: %d sessions kept, pace measured on %d sources"), kept, paced) }
end

-- The self-test's technical note.
function F.Status()
	local f = saved()
	local n = 0
	for _ in pairs(f and f.t or {}) do n = n + 1 end
	return string.format("farm sessions: %s; %d kept, %d sources; now %s; loot source GUIDs %s; slot taken event %s; kills with secret GUIDs %d; loot windows under restrictions %d%s",
		F.on and "on" or ("off (" .. tostring(F.why) .. ")"), f and #(f.s or {}) or 0, n, F.cur and string.format("open, %ds active", F.cur.s) or "none",
		type(GetLootSourceInfo) ~= "function" and "absent" or (F.sources and "read" or "not read yet"), F.cleared and "present" or "absent", F.secret, F.skipped,
		F.skipWhy and (" (" .. tostring(F.skipWhy) .. ")") or "")
end

ns.On("PLAYER_LOGIN", function() F.Attach() end)
ns.On("LOOT_OPENED", function(_, _, fromItem) F.OnLoot(fromItem) end)
ns.On("LOOT_SLOT_CLEARED", function(_, slot) F.Taken(slot) end)
ns.On("LOOT_CLOSED", function() F.OnLootClosed() end)
ns.On("PLAYER_MONEY", function() F.OnMoney() end)
ns.On("PARTY_KILL", function(_, attacker, target) F.OnKill(attacker, target) end)
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID) F.OnCast(unit, spellID) end)
ns.On("PLAYER_XP_UPDATE", function() F.OnXP() end)
ns.On("BAG_UPDATE_DELAYED", function() if F.cur then F.OnBags() end end)
ns.On("PLAYER_FLAGS_CHANGED", function(_, unit) F.OnFlags(unit) end)
ns.On("MERCHANT_SHOW", function() F.OnMerchant() end)
for _, event in ipairs({ "MERCHANT_UPDATE", "UPDATE_INVENTORY_DURABILITY", "MERCHANT_CLOSED" }) do
	ns.On(event, function() F.OnRepair() end)
end
ns.On("ZONE_CHANGED_NEW_AREA", function() F.OnZone() end)
ns.On("PLAYER_LOGOUT", function() F.Close("logout") end)
