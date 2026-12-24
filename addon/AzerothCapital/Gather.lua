-- Azeroth Capital — herbalism, mining and skinning from 1 to 300, by zone:
-- where to gather at each skill, the way there, and what the goods sell
-- for at this house.
--
-- Everything comes from the world catalogue (World.lua) and the game:
--
--   where      the zones each herb and vein was seen in, and how often (the
--              catalogue's table N); for skinning the creatures players
--              skinned, with their levels and where they stand;
--   the skill  each node needs (World.lua W.NODE_SKILL), and each
--              creature's level: ten a level from 10 to 20, then five times
--              the level (the original game's rule);
--   points     a node gives one for sure up to 25 over the skill it needs,
--              none from 100 over it (the original game's rule);
--   levels     each zone's, as the game says them, else its creatures'.
--
-- Of the zones that give points at a skill the route takes the ones where
-- the most was seen, near each other rather than across the world, in reach
-- of the character's level when there is one, and never the other faction's
-- own land. Nothing is measured here: the route says where, not how fast.

local _, ns = ...
local R = { cache = {} }
ns.Gather = R

local MAX_SKILL = 300
-- The route is worked out five points at a time.
local STEP = 5
-- What a change of zone weighs against the points: to a zone next door, and
-- anywhere else.
local NEAR, FAR = 0.4, 0.8
-- A zone over the character's level counts for this much of itself; further
-- along the route the character is taken to have grown a level every
-- LEVEL_EVERY points (300 points over 60 levels).
local OVER, LEVEL_EVERY = 0.25, 5

local function num(v) return tonumber(v) or 0 end
local function T(it, en) return ns.T(it, en) end

R.SLUGS = { herbalism = true, mining = true, skinning = true }

-- What each node gives: the herb, the ore (item numbers).
R.ITEM = {
	["peacebloom"] = 2447, ["silverleaf"] = 765, ["earthroot"] = 2449, ["mageroyal"] = 785, ["briarthorn"] = 2450,
	["stranglekelp"] = 3820, ["bruiseweed"] = 2453, ["wild steelbloom"] = 3355, ["grave moss"] = 3369, ["kingsblood"] = 3356,
	["liferoot"] = 3357, ["fadeleaf"] = 3818, ["goldthorn"] = 3821, ["khadgar's whisker"] = 3358, ["wintersbite"] = 3819,
	["firebloom"] = 4625, ["purple lotus"] = 8831, ["arthas' tears"] = 8836, ["sungrass"] = 8838, ["blindweed"] = 8839,
	["ghost mushroom"] = 8845, ["gromsblood"] = 8846, ["golden sansam"] = 13464, ["dreamfoil"] = 13463,
	["mountain silversage"] = 13465, ["plaguebloom"] = 13466, ["icecap"] = 13467, ["black lotus"] = 13468,
	["copper vein"] = 2770, ["tin vein"] = 2771, ["incendicite mineral vein"] = 3340, ["silver vein"] = 2775,
	["ooze covered silver vein"] = 2775, ["lesser bloodstone deposit"] = 4278, ["iron deposit"] = 2772,
	["indurium mineral vein"] = 5833, ["gold vein"] = 2776, ["ooze covered gold vein"] = 2776, ["mithril deposit"] = 3858,
	["ooze covered mithril deposit"] = 3858, ["truesilver deposit"] = 7911, ["ooze covered truesilver deposit"] = 7911,
	["dark iron deposit"] = 11370, ["small thorium vein"] = 10620, ["ooze covered thorium vein"] = 10620,
	["rich thorium vein"] = 10620, ["ooze covered rich thorium vein"] = 10620,
}
local VEIN = { vein = true, deposit = true }

-- The skill that skins a creature of `level`.
function R.SkinSkill(level)
	level = num(level)
	if level <= 10 then return 1 end
	if level <= 20 then return (level - 10) * 10 end
	return level * 5
end

-- The chance of a point at `skill` from what needs `need` (0: it cannot be
-- gathered yet, or it is grey).
function R.Gain(need, skill)
	if skill < need then return 0 end
	return ns.Leveling.Chance(need + 25, need + 100, skill)
end

-- ----------------------------------------------------------- the zones

-- The levels of the catalogue's zones, once a catalogue: { [map] = { lo,
-- hi } }.
local zones, zonesOf = nil, nil
local function zoneFacts(d)
	if zonesOf == d then return zones end
	zones, zonesOf = {}, d
	local function facts(map)
		local z = {}
		zones[map] = z
		local lows, highs, rows = {}, {}, d.F[map] or {}
		for k = 1, #rows - 2, 3 do
			local w = d.W[rows[k]]
			if rows[k]:sub(1, 1) == "c" and type(w) == "table" and num(w[14]) == 0 and num(w[5]) > 0 then
				lows[#lows + 1], highs[#highs + 1] = num(w[5]), num(w[6])
			end
		end
		-- (Its creatures but the lowest and the highest tenth: a rat and a
		-- guard say nothing of a zone.)
		if #lows >= 3 then
			table.sort(lows)
			table.sort(highs)
			z.lo, z.hi = lows[1 + math.floor(#lows * 0.1)], highs[#highs - math.floor(#highs * 0.1)]
		end
		return z
	end
	setmetatable(zones, { __index = function(_, map) return facts(map) end })
	return zones
end

-- A zone's levels: the game's own, else the catalogue's; nil: not known.
local function levelsOf(d, map)
	if C_Map and C_Map.GetMapLevels then
		local ok, lo, hi = pcall(C_Map.GetMapLevels, map)
		if ok and num(lo) > 0 then return num(lo), math.max(num(lo), num(hi)) end
	end
	local z = zoneFacts(d)[map]
	return z.lo, z.hi
end

-- What can be gathered, by zone: { [map] = { { need, item, w (how much of it
-- was seen: the square root, so that ten times the players do not count ten
-- times), x, y, seen, name, lo, hi } } }.
local spotsOf = {}
local function spots(d, slug)
	local e = spotsOf[slug]
	if e and e.d == d then return e.maps end
	local maps = {}
	local function add(map, spot)
		maps[map] = maps[map] or {}
		table.insert(maps[map], spot)
	end
	if slug == "skinning" then
		-- What each creature's skin gives: the item most often had from it.
		local gives = {}
		for item, rows in pairs(d.S) do
			for k = 1, #rows - 4, 5 do
				local key = rows[k]
				if key:sub(1, 1) == "s" and (not gives[key] or rows[k + 1] > gives[key].n) then gives[key] = { i = item, n = rows[k + 1] } end
			end
		end
		for key, s in pairs(d.W) do
			if key:sub(1, 1) == "s" and num(s[2]) > 0 and num(s[14]) == 0 and num(s[6]) > 0 and gives[key] then
				add(num(s[2]), { need = R.SkinSkill(s[6]), item = gives[key].i, w = math.sqrt(math.min(num(s[7]), 60)), x = num(s[3]), y = num(s[4]), seen = num(s[7]),
					name = s[1], lo = num(s[5]), hi = num(s[6]) })
			end
		end
	else
		for name, rows in pairs(type(d.N) == "table" and d.N or {}) do
			local key = name:lower()
			local need = ns.World.NodeSkill(name)
			local vein = VEIN[key:match("(%a+)$")] == true
			if need and R.ITEM[key] and vein == (slug == "mining") then
				for k = 1, #rows - 3, 4 do
					add(rows[k], { need = need, item = R.ITEM[key], w = math.sqrt(rows[k + 3]), x = rows[k + 1], y = rows[k + 2], seen = rows[k + 3], name = name })
				end
			end
		end
	end
	spotsOf[slug] = { d = d, maps = maps }
	return maps
end

-- ----------------------------------------------------------- the route

-- How well a zone does at a skill: what was seen there of all it gives, by
-- the chance of a point.
local function rate(list, skill)
	local r = 0
	for _, s in ipairs(list) do
		if s.need <= skill then r = r + s.w * R.Gain(s.need, skill) end
	end
	return r
end

-- Whether a map is a zone to gather in: not a continent (the catalogue
-- files there what it could not place).
local function isZone(map)
	local info = C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(map)
	local kind = type(info) == "table" and tonumber(info.mapType)
	return map ~= 1414 and map ~= 1415 and (not kind or kind >= 3)
end

local SIDE = { "Alliance", "Horde", [0] = "" }
-- The legs from `skill` to 300 for a character of `level` and `side` (1
-- Alliance, 2 Horde, 0 not known) who stands on `here`: { { from, to, map
-- (nil: no zone is known for it) } }.
function R.Legs(d, slug, skill, level, side, here)
	local maps = spots(d, slug)
	local near = {}
	for m, list in pairs(d.Z) do
		near[m] = near[m] or {}
		for _, o in ipairs(list) do
			near[m][o] = true
			near[o] = near[o] or {}
			near[o][m] = true
		end
	end
	local list, floors = {}, {}
	for map in pairs(maps) do
		local lo = levelsOf(d, map)
		-- (A zone with none near it is a land of its own, a new race's first
		-- one: only for who stands there.)
		if isZone(map) and not ns.World.TheirLand(map, SIDE[side]) and (near[map] or map == here) then
			list[#list + 1], floors[map] = map, lo
		end
	end
	table.sort(list)
	-- The cheapest way to each zone at each step: what is left to do there
	-- (more where less was seen), and the changes of zone.
	local start = math.min(math.max(1, math.floor(num(skill))), MAX_SKILL)
	local function move(a, b)
		if a == nil or a == b then return 0 end
		return near[a] and near[a][b] and NEAR or FAR
	end
	local at, back = {}, {}
	for _, m in ipairs(list) do at[m] = move(here, m) end
	at[0] = 0 -- (no zone known)
	local steps = {}
	local s = start
	while s < MAX_SKILL do
		local to = math.min(MAX_SKILL, (math.floor(s / STEP) + 1) * STEP)
		steps[#steps + 1] = { s, to }
		local best, bestMap = math.huge, 0
		for m, c in pairs(at) do if c < best or (c == best and m < bestMap) then best, bestMap = c, m end end
		local now, from = {}, {}
		local function reach(m, r)
			local c, f = at[m] or math.huge, m
			if best + FAR < c then c, f = best + FAR, bestMap end
			for o in pairs(near[m] or {}) do
				local v = at[o] and at[o] + NEAR
				if v and (v < c or (v == c and o < f)) then c, f = v, o end
			end
			now[m], from[m] = c + (to - s) / r, f
		end
		local then_ = level + (s - start) / LEVEL_EVERY
		for _, m in ipairs(list) do
			local r = rate(maps[m], s) * (ns.World.InReach(then_, floors[m]) and 1 or OVER)
			if r > 0 then reach(m, r) end
		end
		reach(0, 0.02)
		at, back[#steps] = now, from
		s = to
	end
	local last, lastCost = 0, math.huge
	for m, c in pairs(at) do if c < lastCost or (c == lastCost and m < last) then last, lastCost = m, c end end
	local legs = {}
	for k = #steps, 1, -1 do
		local top = legs[1]
		if top and top.map == last then
			top.from = steps[k][1]
		else
			table.insert(legs, 1, { from = steps[k][1], to = steps[k][2], map = last })
		end
		last = back[k][last]
	end
	for _, l in ipairs(legs) do if l.map == 0 then l.map = nil end end
	return legs
end

-- What a leg gathers: { { i, w, spot } }, the most of it first (each item
-- once, at its best spot): weighed at the middle of the leg, or at `skill`,
-- what can be gathered there now.
local function goods(maps, leg, skill)
	local by, out = {}, {}
	local mid = (leg.from + leg.to) / 2
	for _, s in ipairs(maps[leg.map] or {}) do
		if s.need < leg.to then
			local w = s.w * math.max(R.Gain(s.need, skill or math.max(mid, s.need)), 0)
			if w > 0 then
				local e = by[s.item]
				if not e then
					e = { i = s.item, w = 0, best = 0 }
					by[s.item] = e
					out[#out + 1] = e
				end
				e.w = e.w + w
				if w > e.best then e.best, e.spot = w, s end
			end
		end
	end
	table.sort(out, function(a, b)
		if a.w ~= b.w then return a.w > b.w end
		return a.i < b.i
	end)
	return out
end

-- ------------------------------------------- the route of this character

-- The map the character stands on, walked up to a zone of the route.
local function hereMap(maps)
	local map = C_Map and C_Map.GetBestMapForUnit and C_Map.GetBestMapForUnit("player")
	local guard = 0
	while map and guard < 5 do
		if maps[map] then return map end
		local info = C_Map.GetMapInfo and C_Map.GetMapInfo(map)
		map = type(info) == "table" and num(info.parentMapID) > 0 and info.parentMapID or nil
		guard = guard + 1
	end
	return nil
end

-- The nearest trainer of the profession the catalogue has, for this
-- faction: on this map, then in a zone near it, then the character's own
-- capital's (a city holds the most trainers), as a place for ns.Places.
local function trainerPlace(d, slug, side, here)
	local near = {}
	for _, m in ipairs(here and d.Z[here] or {}) do near[m] = true end
	local inTown = {}
	for _, e in pairs(d.T) do inTown[num(e[2])] = (inTown[num(e[2])] or 0) + 1 end
	local best, bestScore, bestID
	for id, e in pairs(d.T) do
		local map = num(e[2])
		if e[6] == slug and map > 0 and (num(e[5]) == 0 or side == 0 or num(e[5]) == side) and (d.Z[map] or inTown[map] >= 20) then
			local score = (map == here and 4000 or 0) + (near[map] and 2000 or 0) + inTown[map]
			if not best or score > bestScore or (score == bestScore and id < bestID) then best, bestScore, bestID = e, score, id end
		end
	end
	return best and ns.World.Place(best[1], best[2], best[3], best[4], "trainer") or nil
end

-- The professions that pay from the first point, by what their first
-- goods bring at this house (Guard.lua G.Ask), the dearest first: { slug,
-- item, price (nil: not known), tool (what gathering takes), place (its
-- nearest trainer, nil: not known) }. Copper Ore, Peacebloom and Light
-- Leather; the Mining Pick and the Skinning Knife are any trade merchant's.
R.FIRST = { { "mining", 2770, 2901 }, { "herbalism", 2447 }, { "skinning", 2318, 7005 } }
function R.First()
	local W, out = ns.World, {}
	local d = W and W.Loaded and W.Loaded() and W.Ensure() or nil
	local mine = UnitFactionGroup and UnitFactionGroup("player")
	local side = mine == "Alliance" and 1 or mine == "Horde" and 2 or 0
	for k, f in ipairs(R.FIRST) do
		local ask = ns.Guard and ns.Guard.Ask and ns.Guard.Ask(f[2])
		out[k] = { slug = f[1], item = f[2], tool = f[3], price = tonumber(ask), k = k, place = d and trainerPlace(d, f[1], side, W.Here()) or nil }
	end
	table.sort(out, function(a, b)
		if num(a.price) ~= num(b.price) then return num(a.price) > num(b.price) end
		return a.k < b.k
	end)
	return out
end

-- The route of a gathering profession at `skill` of `max`, from the
-- catalogue when it is loaded (else nil; second value: whether it can still
-- be loaded). { slug, skill, max, legs = { { from, to, map, zone, lo, hi
-- (the zone's levels), goods = { { i, spot } }, place (its best spot) } },
-- rank = { key, name, at, cap, cost, due, place } (the next to learn) }.
function R.Route(slug, skill, max)
	if not R.SLUGS[slug] then return nil, false end
	local W = ns.World
	if not (W and W.Loaded and W.Loaded()) then return nil, W ~= nil and W.Installed ~= nil and W.Installed() == "installed" end
	local d = W.Ensure()
	if not d then return nil, false end
	skill, max = num(skill), num(max)
	local level = (UnitLevel and tonumber((UnitLevel("player")))) or 1
	local faction = ((UnitFactionGroup and UnitFactionGroup("player")) or ""):lower()
	local side = faction == "alliance" and 1 or faction == "horde" and 2 or 0
	local maps = spots(d, slug)
	local here = hereMap(maps)
	local key = table.concat({ tostring(d), skill, max, level, side, here or 0 }, ":")
	local e = R.cache[slug]
	if e and e.key == key then return e.route, false end
	local route = { slug = slug, skill = skill, max = max, legs = {} }
	if skill < MAX_SKILL then
		for _, leg in ipairs(R.Legs(d, slug, skill, level, side, here)) do
			if leg.map then
				leg.zone = W.ZoneName(leg.map)
				leg.lo, leg.hi = levelsOf(d, leg.map)
				leg.goods = goods(maps, leg)
				-- The leg the character is on: what it can gather now, and the
				-- best of what comes later there, with the skill it asks.
				if leg.from <= skill then
					local now = goods(maps, leg, skill)
					local first = leg.goods[1]
					if #now > 0 then
						leg.goods = now
						if first and first.spot and first.spot.need > skill then leg.later = first end
					end
				end
				local s = leg.goods[1] and leg.goods[1].spot
				leg.place = s and W.Place(s.name, leg.map, s.x, s.y, "farm") or nil
			end
			route.legs[#route.legs + 1] = leg
		end
	end
	local fees = select(2, ns.Planner.Lessons(slug))
	for _, rank in ipairs(ns.RankGuide and ns.RankGuide.ranks or {}) do
		if rank.cap > max and rank.from > 1 then
			local own = ns.Trainer and ns.Trainer.RankFee and ns.Trainer.RankFee(slug, rank, max) or nil
			route.rank = { key = rank.key, name = ns.Planner.RankName(rank.key), at = rank.from, cap = rank.cap, cost = own or (fees[rank.from] and fees[rank.from][2]), due = skill >= rank.from,
				place = trainerPlace(d, slug, side, here) }
			break
		end
	end
	R.cache[slug] = { key = key, route = route }
	return route, false
end

-- ------------------------------------------------------------- the words

local function itemName(id)
	local get = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	local name = get and get(id)
	if type(name) == "string" and name ~= "" then return ns.Plain(name) end
	if ns.NoteItem then ns.NoteItem(id) end -- (asked of the game: next time)
	return nil
end

-- What a leg's goods sell for here: "Copper Ore 1s 20c, Tin Ore 3s"; an
-- item with no price, or never to be offered, says its name alone; one the
-- game has not named yet is left out.
function R.GoodsText(leg, limit)
	local out = {}
	for i, g in ipairs(leg.goods or {}) do
		if i > (limit or 2) then break end
		local ask = not (ns.Never and ns.Never.Is(g.i)) and ns.Guard and ns.Guard.Ask and ns.Guard.Ask(g.i) or nil
		local name = itemName(g.i)
		if name then out[#out + 1] = ask and string.format("%s %s", name, ns.Coins(ask)) or name end
	end
	return #out > 0 and table.concat(out, ", ") or nil
end

-- A leg in a line: "Westfall (10-20), to 80"; the skill it starts at when
-- it is not the one now.
function R.LegText(leg, skill)
	if not leg.map then
		return string.format(T("da %d a %d: nessuna zona nota nel catalogo", "%d to %d: no zone known in the catalogue"), leg.from, leg.to)
	end
	local zone = ns.Plain(leg.zone or "?")
	if leg.lo then zone = string.format("%s (%s)", zone, leg.lo == leg.hi and tostring(leg.lo) or string.format("%d-%d", leg.lo, leg.hi or leg.lo)) end
	if leg.from <= num(skill) then return string.format(T("%s, fino a %d", "%s, to %d"), zone, leg.to) end
	return string.format(T("%s, da %d a %d", "%s, %d to %d"), zone, leg.from, leg.to)
end

-- What a leg asks to gather, by the names the game shows on the map: the
-- nodes, or the creatures to skin with their levels.
function R.WhatText(leg, slug, limit)
	local out = {}
	local later = leg.later and leg.later.spot
	limit = limit or 3
	for i, g in ipairs(leg.goods or {}) do
		if i > (later and math.max(1, limit - 1) or limit) then break end
		local s = g.spot
		if s then
			out[#out + 1] = slug == "skinning" and string.format("%s (%s)", ns.Plain(s.name or "?"), s.lo == s.hi and tostring(s.hi) or string.format("%d-%d", s.lo, s.hi)) or ns.Plain(s.name or "?")
		end
	end
	if later then out[#out + 1] = string.format(T("%s da %d", "%s from %d"), ns.Plain(later.name or "?"), later.need) end
	return #out > 0 and table.concat(out, ", ") or nil
end

-- The rank to learn, in a line; nil when none is left.
function R.RankText(rank)
	if not rank then return nil end
	local cost = rank.cost and (" (" .. ns.Coins(rank.cost) .. ")") or ""
	if rank.due then return string.format(T("Impara %s dall'istruttore%s", "Learn %s at the trainer%s"), rank.name, cost) end
	return string.format(T("Prossimo rango: %s, da abilità %d%s", "Next rank: %s, from skill %d%s"), rank.name, rank.at, cost)
end

-- The whole route, for a card's tooltip.
function R.Lines(route)
	local out = {}
	for _, leg in ipairs(route.legs) do
		local line = R.LegText(leg, route.skill)
		local what = R.WhatText(leg, route.slug, 2)
		out[#out + 1] = line .. (what and (": " .. what) or "")
		local sells = R.GoodsText(leg, 3)
		if sells then out[#out + 1] = "   " .. sells end
	end
	if route.rank then
		out[#out + 1] = R.RankText(route.rank) .. (route.rank.place and (": " .. ns.Places.Describe(route.rank.place)) or "")
	end
	out[#out + 1] = T("Le zone vengono da ciò che i giocatori hanno raccolto (catalogo del mondo): dicono dove, non quanto in fretta.",
		"The zones come from what players gathered (world catalogue): they say where, not how fast.")
	return out
end

-- The way to the first leg's best spot.
function R.Go(route)
	local leg = route and route.legs[1]
	return leg and leg.place and ns.Places.Go(leg.place) or nil
end
