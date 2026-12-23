-- Azeroth Capital — shared results: the weekly card a player may send to
-- the project's site, so that the figures of the farming places, of the
-- advice and of a goal's odds are learned from real results.
--
-- An addon cannot send anything, and this one never tries: /ac share shows
-- the card's text to copy, and azerothcapital.com/share sends it, on the
-- player's click, or deletes it. With the app, the app sends the same card
-- once a day, only after the player said yes there.
--
-- One card a week: the ISO week, the client build, the addon's version,
-- the region, the kind of house, the level in bands of five, and totals
-- only (what was farmed where and in how many minutes, what the advice
-- said and what came, how auctions ended, goals reached or not, what the
-- disenchants gave, the Favor of the crates). Never a name, a realm, the
-- gold owned, a time finer than the week. The app builds the same card by
-- the same rules (crates/capital-core/src/share.rs, which says each one):
-- fixtures/share_save.lua is the save both read, fixtures/share_body.json
-- the text both must write.
--
--   db.share = { id = the install's random number, key = the secret that
--     lets it alone replace or delete its cards,
--     w = { ["2026-W52"] = { v = addon version, b = client build } } }

local _, ns = ...
local S = {}
ns.Share = S

S.VERSION = 1
S.ID_LEN, S.KEY_LEN = 22, 43
-- The bounds of a card (share.rs, the same names).
S.MIN_SECS, S.MIN_COUNT, S.MIN_UNITS = 600, 5, 3
S.MAX_FARM, S.MAX_SOURCES, S.MAX_LOOT = 40, 8, 24
S.MAX_BANDS, S.MAX_RESULTS, S.MAX_CRATES = 40, 8, 24
S.MAX_A_MINUTE, S.MAX_UNITS_A_MINUTE, S.MAX_COINS_A_MINUTE = 30, 100, 100000
S.WEEK_MINUTES = 7 * 1440
S.MAX_CASE, S.MAX_GOLD, S.MAX_COUNT = 1e9, 1e11, 5000
S.MAX_RESULT_UNITS, S.MAX_FAVOR = 20, 1000
S.AHEAD = { 0, 20, 200 }
-- Weeks whose version is kept in the save.
S.WEEKS = 3

local KINDS = { "sell", "craft", "deal", "resale", "vendor", "farm", "gather", "service", "disenchant" }
local REGIONS = { us = true, eu = true, kr = true, tw = true, cn = true }
local HOUSES = { normal = true, pvp = true, rp = true, ["rp-pvp"] = true, hardcore = true }
-- A source's letter (Sessions.lua) and the least its number can be.
local SOURCE = { c = 0, s = 0, o = 1, h = 1, m = 1, f = 1, x = 0 }
-- What a source counts for in a place's totals: kills, nodes (herbs and
-- veins), casts of the fishing line. A skinning and a chest count for none.
local TOTAL = { c = "kills", o = "nodes", h = "nodes", m = "nodes", f = "casts" }
local DAY = 86400
local floor, format, sort = math.floor, string.format, table.sort

-- ------------------------------------------------------------- the weeks

-- The week of a time: whole weeks (from Monday, UTC) since the one of
-- 1 January 1970.
function S.WeekIndex(at) return floor((floor(at / DAY) + 3) / 7) end

-- The week's ISO name: "2026-W52". A week belongs to the year of its
-- Thursday.
function S.WeekName(index)
	local thursday, year, first = index * 7, 1970, 0
	while true do
		local days = ((year % 4 == 0 and year % 100 ~= 0) or year % 400 == 0) and 366 or 365
		if thursday < first + days then return format("%04d-W%02d", year, floor((thursday - first) / 7) + 1) end
		first, year = first + days, year + 1
	end
end

-- -------------------------------------------------- reading the save

local function tab(t, key)
	local v = type(t) == "table" and t[key]
	return type(v) == "table" and v or {}
end

-- A whole number between two bounds, or nil.
local function whole(v, lo, hi)
	v = tonumber(v)
	if not v or v ~= floor(v) or v < lo or v > hi then return nil end
	return v
end

-- The fields of "a:b:c"; one that is no whole number is nil in `num`.
local function fields(text)
	local raw, num, n = {}, {}, 0
	for part in (text .. ":"):gmatch("([^:]*):") do
		n = n + 1
		raw[n] = part
		num[n] = part:match("^%-?%d+$") and tonumber(part) or nil
	end
	return raw, num
end

local function band(level)
	level = whole(level, 1, 100)
	return level and floor(level / 5) * 5 or nil
end

function S.ValidBand(key)
	if type(key) ~= "string" then return false end
	local q, gear, top = key:match("^([234]):(%a+):(%w+)$")
	if not q or not (gear == "armor" or gear == "weapon" or gear == "any") then return false end
	return top == "top" or (#top <= 3 and top:match("^[1-9]%d*$") ~= nil)
end

local function validSource(key)
	if type(key) ~= "string" or #key > 10 then return false end
	local letter, id = key:match("^(%a)(%d+)$")
	return letter ~= nil and SOURCE[letter] ~= nil and tonumber(id) >= SOURCE[letter]
end

local function validVersion(text)
	if type(text) ~= "string" then return false end
	local a, b, c = text:match("^(%d+)%.(%d+)%.(%d+)$")
	return a ~= nil and #a <= 4 and #b <= 4 and #c <= 4
end

-- The number of a client build ("1.60.1.71309" or "71309").
local function buildNumber(build)
	local text = tostring(build or "")
	return whole(text:match("^%d+$") or text:match("^[^.]*%.[^.]*%..*%.(%d+)$"), 1, 99999999) or 0
end

local function add(t, key, n) t[key] = (t[key] or 0) + n end

-- { [key] = n } as a list { key, n }, the most first, at least `least` of
-- each and `most` rows.
local function ranked(counts, least, most)
	local list = {}
	for key, n in pairs(counts) do
		if n >= least then list[#list + 1] = { key, n } end
	end
	sort(list, function(a, b)
		if a[2] ~= b[2] then return a[2] > b[2] end
		return a[1] < b[1]
	end)
	for k = #list, most + 1, -1 do list[k] = nil end
	return list
end

-- A character's sessions of the week, added to the places farmed.
local function readSessions(c, inside, places)
	local n = 0
	for _, s in ipairs(tab(tab(c, "farm"), "s")) do
		local zone, began = whole(type(s) == "table" and s.m, 1, 999999), whole(type(s) == "table" and s.at, 1, 1e15)
		local ended = began and (whole(s.e, began, 1e15) or began)
		local secs = began and whole(s.s, 1, math.min(2 * DAY, ended - began + 600))
		if zone and secs and inside(ended) then
			n = n + 1
			local level = band(s.l)
			-- A session kept before the level was written down does not say
			-- whether there was a group either.
			local group = nil
			if level then group = s.g ~= nil and s.g ~= false and s.g ~= 0 end
			local sources, loot, top, most = {}, {}, nil, 0
			for key, text in pairs(tab(s, "src")) do
				local count, items = nil, nil
				if validSource(key) and type(text) == "string" then
					count = whole(text:match("^(%d+)"), 0, 100000)
					items = text:match("^%d+;[^;]*;([^;]*)")
				end
				if count then
					sources[key] = count
					if count > most or (count == most and count > 0 and key < top) then top, most = key, count end
					for item, units in (items or ""):gmatch("(%d+):(%d+)") do
						item, units = whole(item, 1, 9999999), whole(units, 1, 1000000)
						if item and units then add(loot, item, units) end
					end
				end
			end
			if top then
				local id = zone .. "|" .. top .. "|" .. tostring(level) .. "|" .. tostring(group)
				local p = places[id]
				if not p then
					p = { zone = zone, top = top, level = level, group = group, sessions = 0, secs = 0, coins = 0, sources = {}, loot = {} }
					places[id] = p
				end
				p.sessions, p.secs = p.sessions + 1, p.secs + secs
				p.coins = p.coins + (whole(s.c, 0, 999999999) or 0)
				for key, count in pairs(sources) do add(p.sources, key, count) end
				for item, units in pairs(loot) do add(p.loot, item, units) end
			end
		end
	end
	return n
end

local GROUP = { ["nil"] = 0, ["false"] = 1, ["true"] = 2 }

local function farmRows(places)
	local rows = {}
	for _, p in pairs(places) do
		local minutes = floor((p.secs + 30) / 60)
		local times, fits = 0, true
		-- All of them, those too few to be named too: the minutes are all.
		p.kills, p.nodes, p.casts = 0, 0, 0
		for key, n in pairs(p.sources) do
			times = times + n
			local total = TOTAL[key:sub(1, 1)]
			if total then p[total] = p[total] + n end
		end
		for _, n in pairs(p.loot) do fits = fits and n <= S.MAX_UNITS_A_MINUTE * minutes end
		-- What no player could farm in that time is no record of play.
		if fits and p.secs >= S.MIN_SECS and minutes <= S.WEEK_MINUTES and times <= S.MAX_A_MINUTE * minutes and p.coins <= S.MAX_COINS_A_MINUTE * minutes then
			p.minutes = minutes
			p.sources = ranked(p.sources, S.MIN_COUNT, S.MAX_SOURCES)
			p.loot = ranked(p.loot, S.MIN_UNITS, S.MAX_LOOT)
			if #p.sources > 0 then rows[#rows + 1] = p end
		end
	end
	sort(rows, function(a, b)
		if a.minutes ~= b.minutes then return a.minutes > b.minutes end
		if a.zone ~= b.zone then return a.zone < b.zone end
		if a.top ~= b.top then return a.top < b.top end
		if a.level ~= b.level then return (a.level or -1) < (b.level or -1) end
		return GROUP[tostring(a.group)] < GROUP[tostring(b.group)]
	end)
	for k = #rows, S.MAX_FARM + 1, -1 do rows[k] = nil end
	return rows
end

-- The auctions of the week by the units listed cheaper at the post and by
-- length: sold when any news of one says so, else cancelled, else expired.
local RANK = { s = 2, c = 1, e = 0 }
local function readLots(c, inside, lots)
	local ends, n = {}, 0
	for _, text in ipairs(tab(c, "ends")) do
		if type(text) == "string" and #text <= 200 then
			local raw, num = fields(text)
			local id, how, at = num[1], raw[4], num[5]
			if id and id > 0 and RANK[how] and at and at > 0 then
				local known = ends[id]
				if not known or RANK[how] > RANK[known.how] or (how == known.how and at < known.at) then ends[id] = { how = how, at = at } end
			end
		end
	end
	for _, text in ipairs(tab(c, "posts")) do
		if type(text) == "string" and #text <= 200 then
			local _, num = fields(text)
			local id, hours, ahead = num[1], num[6], num[8]
			local e = id and ends[id]
			if e then
				ends[id] = nil
				if ahead and ahead >= 0 and hours and hours >= 0 and inside(e.at) then
					n = n + 1
					local b = #S.AHEAD
					for k = #S.AHEAD, 1, -1 do
						if ahead <= S.AHEAD[k] then b = k - 1 end
					end
					if hours == 2 or hours == 8 or hours == 24 then
						local key = b * 100 + hours
						local r = lots[key] or { ahead = b, hours = hours, s = 0, e = 0, c = 0 }
						r[e.how] = math.min(r[e.how] + 1, S.MAX_COUNT)
						lots[key] = r
					end
				end
			end
		end
	end
	return n
end

local function readCases(c, inside, advice)
	local n, limit = 0, 60 * 1440
	for _, text in ipairs(tab(tab(c, "learn"), "o")) do
		local x = ns.Learn and ns.Learn.Decode(text)
		if x and (x.e == "s" or x.e == "d") and inside(x.at) then
			n = n + 1
			local r = advice[x.kind] or { kind = x.kind, n = 0, said = 0, come = 0, timed = 0, minutes_said = 0, minutes = 0 }
			advice[x.kind] = r
			if x.exp and x.got and x.exp >= 1 and x.exp <= S.MAX_CASE and math.abs(x.got) <= S.MAX_CASE and r.n < S.MAX_COUNT then
				r.n, r.said, r.come = r.n + 1, r.said + x.exp, r.come + x.got
			end
			if x.emins and x.mins and x.emins >= 1 and x.emins <= limit and x.mins <= limit and r.timed < S.MAX_COUNT then
				r.timed, r.minutes_said, r.minutes = r.timed + 1, r.minutes_said + x.emins, r.minutes + x.mins
			end
		end
	end
	return n
end

-- The goals that ended reached, or past their deadline (Want.lua): by the
-- chance said, in tenths.
local function readGoals(c, inside, goals)
	local n = 0
	for _, text in ipairs(tab(c, "goals")) do
		if type(text) == "string" and #text <= 200 then
			local raw, num = fields(text)
			local at, how, chance = num[2], raw[3], num[7]
			if (how == "r" or how == "m") and at and at > 0 and chance and chance >= 0 and chance <= 100 and inside(at) then
				n = n + 1
				local tenth = math.min(floor(chance / 10), 9)
				local r = goals[tenth] or { r = 0, m = 0 }
				r[how] = math.min(r[how] + 1, S.MAX_COUNT)
				goals[tenth] = r
			end
		end
	end
	return n
end

local function disenchantRows(db, inside)
	local bands, keys = {}, {}
	for _, e in ipairs(tab(tab(db, "disenchants"), "log")) do
		local at = type(e) == "table" and whole(e.at, 1, 1e15)
		if at and inside(at) and S.ValidBand(e.b) then
			local units, good, any = {}, true, false
			for item, n in pairs(tab(e, "r")) do
				n = whole(n, 0, 1e9)
				if type(item) == "number" and whole(item, 1, 9999999) and n then
					units[item], any = n, true
					good = good and n >= 1 and n <= S.MAX_RESULT_UNITS
				end
			end
			if good and any then
				local b = bands[e.b]
				if not b then
					b = { band = e.b, n = 0, units = {} }
					bands[e.b], keys[#keys + 1] = b, e.b
				end
				if b.n < S.MAX_COUNT then
					b.n = b.n + 1
					for item, n in pairs(units) do add(b.units, item, n) end
				end
			end
		end
	end
	sort(keys)
	local rows = {}
	for k = 1, math.min(#keys, S.MAX_BANDS) do
		local b = bands[keys[k]]
		b.units = ranked(b.units, 1, S.MAX_RESULTS)
		rows[k] = b
	end
	return rows
end

local function crateRows(db, inside)
	local seen, rows = {}, {}
	for _, e in ipairs(tab(db, "crateFavor")) do
		local at = type(e) == "table" and whole(e.at, 1, 1e15)
		local item, favor = at and whole(e.c, 1, 9999999), at and whole(e.n, 1, S.MAX_FAVOR)
		if at and inside(at) and item and favor then
			local key = item * 10000 + favor
			local r = seen[key]
			if not r then
				r = { item = item, favor = favor, n = 0 }
				seen[key], rows[#rows + 1] = r, r
			end
			r.n = math.min(r.n + 1, S.MAX_COUNT)
		end
	end
	sort(rows, function(a, b)
		if a.item ~= b.item then return a.item < b.item end
		return a.favor < b.favor
	end)
	for k = #rows, S.MAX_CRATES + 1, -1 do rows[k] = nil end
	return rows
end

-- The rows of a table keyed by what they are sorted by.
local function byKey(t)
	local keys, out = {}, {}
	for key in pairs(t) do keys[#keys + 1] = key end
	sort(keys)
	for k, key in ipairs(keys) do out[k] = { key = key, row = t[key] } end
	return out
end

-- The card of one week (S.WeekIndex) of a save; nil when nothing happened.
function S.Card(db, week)
	local function inside(at) return S.WeekIndex(at) == week end
	local name = S.WeekName(week)
	local client = tab(db, "client")
	local noted = tab(tab(tab(db, "share"), "w"), name)
	local version, build = db.addon, buildNumber(client.build)
	if validVersion(noted.v) then version, build = noted.v, whole(noted.b, 1, 99999999) or 0 end

	local guids = {}
	for guid, c in pairs(tab(db, "characters")) do
		if type(guid) == "string" and type(c) == "table" then guids[#guids + 1] = guid end
	end
	sort(guids)
	local places, lots, advice, goals = {}, {}, {}, {}
	local speaker, most, highest = nil, -1, -1
	for _, guid in ipairs(guids) do
		local c = db.characters[guid]
		local n = readSessions(c, inside, places) + readLots(c, inside, lots) + readCases(c, inside, advice) + readGoals(c, inside, goals)
		local level = whole(c.level, 1, 100) or 0
		-- The character with the most to say speaks for the week.
		if n > most or (n == most and level > highest) then speaker, most, highest = c, n, level end
	end
	local region = tostring(speaker and speaker.region or client.region or ""):lower()
	local house = tostring(speaker and speaker.ruleset or tab(db, "settings").ruleset or ""):lower()
	local card = {
		week = name, build = build, version = validVersion(version) and version or "0.0.0",
		region = REGIONS[region] and region or "unknown", house = HOUSES[house] and house or "unknown",
		level = speaker and band(speaker.level) or nil,
		farm = farmRows(places), advice = {}, lots = {}, goals = {},
		disenchants = disenchantRows(db, inside), crates = crateRows(db, inside),
	}
	for _, kind in ipairs(KINDS) do
		local r = advice[kind]
		if r and (r.n > 0 or r.timed > 0) and r.said <= S.MAX_GOLD and math.abs(r.come) <= S.MAX_GOLD then card.advice[#card.advice + 1] = r end
	end
	for k, e in ipairs(byKey(lots)) do card.lots[k] = e.row end
	for k, e in ipairs(byKey(goals)) do card.goals[k] = { chance = e.key, r = e.row.r, m = e.row.m } end
	local total = 0
	for _, r in ipairs(card.farm) do total = total + r.minutes end
	if total > 2 * S.WEEK_MINUTES then return nil end
	if #card.farm + #card.advice + #card.lots + #card.goals + #card.disenchants + #card.crates == 0 then return nil end
	return card
end

-- The cards of the weeks still open: the last one and this one.
function S.Cards(db, now)
	local out, this = {}, S.WeekIndex(now)
	for week = this - 1, this do out[#out + 1] = S.Card(db, week) end
	return out
end

-- -------------------------------------------------------------- the text

local function num(v) return v == nil and "null" or format("%.0f", v) end

local function map(list)
	local out = {}
	for k, e in ipairs(list) do out[k] = format('"%s": %s', tostring(e[1]), num(e[2])) end
	return "{" .. table.concat(out, ", ") .. "}"
end

local function rows(name, list, write, last)
	local close = last and "" or ","
	if #list == 0 then return format('      "%s": []%s\n', name, close) end
	local out = {}
	for k, r in ipairs(list) do out[k] = write(r) end
	return format('      "%s": [\n        %s\n      ]%s\n', name, table.concat(out, ",\n        "), close)
end

local WRITE = {
	farm = function(r)
		return format('{"zone": %s, "level": %s, "group": %s, "sessions": %s, "minutes": %s, "coins": %s, "kills": %s, "nodes": %s, "casts": %s, "sources": %s, "loot": %s}', num(r.zone), num(r.level),
			r.group == nil and "null" or tostring(r.group), num(r.sessions), num(r.minutes), num(r.coins), num(r.kills), num(r.nodes), num(r.casts), map(r.sources), map(r.loot))
	end,
	advice = function(r)
		return format('{"kind": "%s", "n": %s, "said": %s, "come": %s, "timed": %s, "minutes_said": %s, "minutes": %s}', r.kind, num(r.n), num(r.said), num(r.come), num(r.timed), num(r.minutes_said), num(r.minutes))
	end,
	lots = function(r) return format('{"ahead": %s, "hours": %s, "sold": %s, "expired": %s, "cancelled": %s}', num(r.ahead), num(r.hours), num(r.s), num(r.e), num(r.c)) end,
	goals = function(r) return format('{"chance": %s, "reached": %s, "missed": %s}', num(r.chance), num(r.r), num(r.m)) end,
	disenchants = function(r) return format('{"band": "%s", "n": %s, "units": %s}', r.band, num(r.n), map(r.units)) end,
	crates = function(r) return format('{"crate": %s, "favor": %s, "n": %s}', num(r.item), num(r.favor), num(r.n)) end,
}

-- The text of the cards (share.rs `body`, to the letter). With `key`, the
-- secret goes in it too: the page takes it out before it sends the cards,
-- to tell the site whose they are.
function S.Body(id, cards, key)
	local out = { format('{\n  "v": %d,\n  "id": "%s",\n', S.VERSION, id) }
	if key then out[#out + 1] = format('  "key": "%s",\n', key) end
	out[#out + 1] = '  "cards": ['
	for k, c in ipairs(cards) do
		out[#out + 1] = k == 1 and "\n    {\n" or ",\n    {\n"
		out[#out + 1] = format('      "week": "%s",\n      "build": %s,\n      "version": "%s",\n      "region": "%s",\n      "house": "%s",\n      "level": %s,\n', c.week, num(c.build), c.version, c.region, c.house, num(c.level))
		for _, name in ipairs({ "farm", "advice", "lots", "goals", "disenchants", "crates" }) do
			out[#out + 1] = rows(name, c[name], WRITE[name], name == "crates")
		end
		out[#out + 1] = "    }"
	end
	out[#out + 1] = #cards == 0 and "]\n}\n" or "\n  ]\n}\n"
	return table.concat(out)
end

-- ----------------------------------------------------------- the install

local LETTERS = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789"

local function valid(text, len) return type(text) == "string" and #text == len and not text:find("%W") end

-- The game's random numbers, moved by what no one else has: where a new
-- table sits in this client's memory, and how long it has run.
local function token(len)
	local out, salt = {}, tostring({}) .. tostring(GetTime and GetTime() or 0)
	for k = 1, len do
		local n = (math.random(#LETTERS) + salt:byte((k - 1) % #salt + 1)) % #LETTERS + 1
		out[k] = LETTERS:sub(n, n)
	end
	return table.concat(out)
end

-- The install's random number and secret, made once and kept in the save
-- (nothing of the player is in them), so that the app and a second
-- computer on the same save are the same install.
function S.Identity(db)
	if type(db.share) ~= "table" then db.share = {} end
	local s = db.share
	if not (valid(s.id, S.ID_LEN) and valid(s.key, S.KEY_LEN)) then s.key, s.id = token(S.KEY_LEN), token(S.ID_LEN) end
	return s.id, s.key
end

-- The version and the client build this week is played with: the card of a
-- week says those its advice came from, also after an update.
function S.Note(db, now)
	S.Identity(db)
	if not validVersion(ns.version) then return end
	local s, this = db.share, S.WeekIndex(now)
	if type(s.w) ~= "table" then s.w = {} end
	local build = buildNumber(tab(db, "client").build)
	if build == 0 then build = buildNumber(ns.ClientBuild and ns.ClientBuild()) end
	s.w[S.WeekName(this)] = { v = ns.version, b = build > 0 and build or nil }
	local keep = {}
	for k = 0, S.WEEKS - 1 do keep[S.WeekName(this - k)] = true end
	for week in pairs(s.w) do
		if not keep[week] then s.w[week] = nil end
	end
end

local function note()
	if ns.db then S.Note(ns.db, ns.Now()) end
end
ns.On("PLAYER_LOGIN", function() ns.Safe(note) end)
ns.On("PLAYER_LOGOUT", function() ns.Safe(note) end)

-- ------------------------------------------------------------- /ac share

S.URL, S.URL_IT = "azerothcapital.com/share", "azerothcapital.com/it/share"

-- The card's text to copy, and where to paste it. Nothing leaves the game.
function S.Command()
	if not (ns.db and ns.Items and ns.Items.Copy) then return false end
	S.Note(ns.db, ns.Now())
	local cards = S.Cards(ns.db, ns.Now())
	if #cards == 0 then
		ns.Print(ns.T("Ancora niente da condividere: la scheda conta i risultati di questa settimana e della scorsa (farm, aste, consigli seguiti, obiettivi).", "Nothing to share yet: the card counts the results of this week and the last (farming, auctions, advice followed, goals)."))
		return false
	end
	local id, key = S.Identity(ns.db)
	local url = ns.T(S.URL_IT, S.URL)
	ns.Print(format(ns.T("La scheda dei tuoi risultati: niente parte da qui. Copiala e incollala su %s: la pagina dice cosa contiene, la invia con un tuo clic e la cancella quando vuoi.", "The card of your results: nothing is sent from here. Copy it and paste it on %s: the page says what is in it, sends it on your click and deletes it whenever you want."), url))
	return ns.Items.Copy(S.Body(id, cards, key), format(ns.T("I tuoi risultati, senza nomi: copia e incolla su %s", "Your results, with no names: copy and paste on %s"), url))
end
