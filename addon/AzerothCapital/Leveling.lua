-- The path of a profession to 300 at the prices of your auction house,
-- shown in the game's profession window (NativeCraft.lua) and the
-- terminal: the steps still ahead of your skill, the crafts each is
-- expected to take from where you stand, the ranks to learn and where, and
-- the materials still to buy (the next step's go on the list over the
-- auction house's search by themselves).
--
-- The desktop app works the path out and sends it; without the app the
-- addon works it out itself from what the game tells it (Planner.lua).
-- Both come in one shape, read here: nothing in this file buys, crafts or
-- learns. It also counts your own crafts of the path's recipes, so the rule
-- the crafts are estimated with (the original game's, never measured on
-- Forever) can be checked against what really happens.

local _, ns = ...
local L = {}
ns.Leveling = L

local PROFESSIONS = {
	alchemy = { "Alchimia", "Alchemy" }, blacksmithing = { "Forgiatura", "Blacksmithing" }, cooking = { "Cucina", "Cooking" },
	enchanting = { "Incantamento", "Enchanting" }, engineering = { "Ingegneria", "Engineering" }, ["first-aid"] = { "Primo soccorso", "First Aid" },
	leatherworking = { "Conciatura", "Leatherworking" }, tailoring = { "Sartoria", "Tailoring" }, mining = { "Estrazione", "Mining" },
	fishing = { "Pesca", "Fishing" }, herbalism = { "Erbalismo", "Herbalism" }, skinning = { "Scuoiatura", "Skinning" },
}

-- The professions as a German, French or Spanish client names them: the
-- game's own words, so that a character on those clients is read as on an
-- Italian or English one.
local CLIENT_NAMES = {
	de = {
		alchemy = "Alchemie", blacksmithing = "Schmiedekunst", cooking = "Kochkunst", enchanting = "Verzauberkunst", engineering = "Ingenieurskunst",
		["first-aid"] = "Erste Hilfe", leatherworking = "Lederverarbeitung", tailoring = "Schneiderei", mining = "Bergbau", fishing = "Angeln",
		herbalism = "Kräuterkunde", skinning = "Kürschnerei",
	},
	fr = {
		alchemy = "Alchimie", blacksmithing = "Forge", cooking = "Cuisine", enchanting = "Enchantement", engineering = "Ingénierie",
		["first-aid"] = "Secourisme", leatherworking = "Travail du cuir", tailoring = "Couture", mining = "Minage", fishing = "Pêche",
		herbalism = "Herboristerie", skinning = "Dépeçage",
	},
	es = {
		alchemy = "Alquimia", blacksmithing = "Herrería", cooking = "Cocina", enchanting = "Encantamiento", engineering = "Ingeniería",
		["first-aid"] = "Primeros auxilios", leatherworking = "Peletería", tailoring = "Sastrería", mining = "Minería", fishing = "Pesca",
		herbalism = "Herboristería", skinning = "Desuello",
	},
}
-- The game's skill line of each profession (C_TradeSkillUI asks by it).
local SKILL_LINE = {
	alchemy = 171, blacksmithing = 164, cooking = 185, enchanting = 333, engineering = 202, ["first-aid"] = 129, leatherworking = 165,
	tailoring = 197, mining = 186, fishing = 356, herbalism = 182, skinning = 393,
}
L.SKILL_LINE = SKILL_LINE
local BY_NAME = {}
for slug, names in pairs(PROFESSIONS) do
	BY_NAME[slug] = slug
	BY_NAME[names[1]:lower()] = slug
	BY_NAME[names[2]:lower()] = slug
end
for _, names in pairs(CLIENT_NAMES) do
	for slug, name in pairs(names) do BY_NAME[name:lower()] = slug end
end

-- The app's key of a profession from its name in the game (Italian,
-- English, German, French or Spanish).
function ns.ProfessionSlug(name)
	if type(name) ~= "string" then return nil end
	return BY_NAME[name:lower()]
end

-- A profession's name to show: in Italian and English the addon's own;
-- in another language the client's own name when the client speaks it
-- (C_TradeSkillUI, else the game's word above), else the catalogue's.
function ns.ProfessionLabel(slug)
	local p = PROFESSIONS[slug or ""]
	if not p then return slug and slug ~= "" and slug or nil end
	local lang = ns.Language and ns.Language() or "en"
	if lang ~= "it" and lang ~= "en" and ns.ClientLanguage and lang == ns.ClientLanguage() then
		local T = C_TradeSkillUI
		if T and type(T.GetTradeSkillDisplayName) == "function" then
			local ok, name = pcall(T.GetTradeSkillDisplayName, SKILL_LINE[slug])
			if ok and type(name) == "string" and name ~= "" and not (ns.Secret and ns.Secret(name)) then return name end
		end
		local own = CLIENT_NAMES[lang] and CLIENT_NAMES[lang][slug]
		if own then return own end
	end
	return ns.T(p[1], p[2])
end

local function num(v) return tonumber(v) or 0 end

-- ------------------------------------------------------- the game's rule

-- The chance that a craft gives a point: sure below yellow, none from grey,
-- a straight line in between (the original game's rule).
function L.Chance(yellow, grey, skill)
	yellow, grey = num(yellow), num(grey)
	if skill >= grey then return 0 end
	if skill < yellow then return 1 end
	return (grey - skill) / (grey - yellow)
end

-- Crafts expected to go from `from` to `to` (huge when the recipe turns
-- grey on the way).
function L.Crafts(yellow, grey, from, to)
	local n = 0
	for s = from, to - 1 do
		local p = L.Chance(yellow, grey, s)
		if p <= 0 then return math.huge end
		n = n + 1 / p
	end
	return n
end

-- The fewest crafts that are enough `sure` of the times (0.95: nineteen in
-- twenty) to go from `from` to `to`: the expected number is an average,
-- short about half the times. nil when the recipe turns grey on the way.
local sureCache = {}
function L.SureCrafts(yellow, grey, from, to, sure)
	yellow, grey, from, to, sure = num(yellow), num(grey), num(from), num(to), num(sure)
	local points = to - from
	if points <= 0 then return 0 end
	if sure <= 0 or sure >= 1 then return nil end
	local key = yellow .. ":" .. grey .. ":" .. from .. ":" .. to .. ":" .. sure
	if sureCache[key] ~= nil then return sureCache[key] or nil end
	local p = {}
	for s = from, to - 1 do
		p[#p + 1] = L.Chance(yellow, grey, s)
		if p[#p] <= 0 then
			sureCache[key] = false
			return nil
		end
	end
	-- at[j]: the chance of standing j points up after the crafts so far.
	local at = { [0] = 1 }
	for j = 1, points do at[j] = 0 end
	local n = 0
	while at[points] < sure and n < 20000 do
		for j = points - 1, 0, -1 do
			local moved = at[j] * p[j + 1]
			at[j + 1] = at[j + 1] + moved
			at[j] = at[j] - moved
		end
		n = n + 1
	end
	sureCache[key] = n
	return n
end

-- How sure the shopping list is to be enough for each stretch: 0.95 by
-- default (0: the average number of crafts and no more).
function L.Sure()
	local s = ns.db and ns.db.settings and ns.db.settings.levelSure
	if s == nil then return 0.95 end
	s = tonumber(s) or 0
	return (s > 0 and s < 1) and s or 0
end

-- 0 orange, 1 yellow, 2 green, 3 grey: as the game colours the recipe.
function L.Colour(yellow, grey, skill)
	yellow, grey = num(yellow), num(grey)
	if skill >= grey then return 3 end
	if skill < yellow then return 0 end
	if skill < yellow + math.floor((grey - yellow) / 2) then return 1 end
	return 2
end

-- ---------------------------------------------------------------- the path

-- The profession a recipe belongs to, as the game says it: the
-- profession window that listed it (Capture.lua keeps that with the
-- recipe), else the skill line whose thresholds hold it (SkillData.lua,
-- the game's own table). nil when neither says.
function L.RecipeProfession(spell)
	spell = num(spell)
	if spell <= 0 then return nil end
	local db = ns.db or {}
	for _, set in ipairs({ db.schematics, db.unlearned, db.effects }) do
		local s = type(set) == "table" and set[spell]
		local slug = type(s) == "table" and ns.ProfessionSlug(s.prof)
		if slug then return slug end
	end
	local P = ns.Planner
	for slug in pairs(ns.SkillData and type(ns.SkillData.lines) == "table" and ns.SkillData.lines or {}) do
		if P and P.Thresholds and P.Thresholds(slug)[spell] then return slug end
	end
	return nil
end

-- A path keeps only its own profession's recipes: a step whose recipe the
-- game lists under another profession is refused (a path to 300 of First
-- Aid never asks for an Alchemy recipe). On Forever the healing potions
-- are First Aid's own recipes (another spell than Alchemy's). The path
-- itself is never changed; a copy without those steps is, once.
local checked = setmetatable({}, { __mode = "k" })
function L.OwnSteps(path, slug)
	if type(path) ~= "table" or type(path.steps) ~= "table" or not slug then return path end
	if checked[path] then return checked[path] end
	local steps, refused = {}, 0
	for _, s in ipairs(path.steps) do
		local of = s.k ~= "r" and L.RecipeProfession(s.id) or nil
		if of and of ~= slug then refused = refused + 1 else steps[#steps + 1] = s end
	end
	local out = path
	if refused > 0 then
		out = {}
		for k, v in pairs(path) do out[k] = v end
		out.steps, out.refused = steps, refused
	end
	checked[path] = out
	return out
end

-- The app's path in the language spoken here: when the app wrote it in
-- another (ns.AppSpeaks), a copy whose sentences and rank names the addon
-- writes from its figures (Planner.lua P.Sentences); the app's notes, which
-- have no figures, are left out. The path itself is never changed.
local spoken = setmetatable({}, { __mode = "k" })
function L.Spoken(path, slug)
	if ns.AppSpeaks() or not (ns.Planner and ns.Planner.Sentences) then return path end
	local lang, kept = ns.Language(), spoken[path]
	if kept and kept.lang == lang then return kept.path end
	local out = {}
	for k, v in pairs(path) do out[k] = v end
	out.notes, out.steps = {}, {}
	for i, s in ipairs(path.steps) do
		local c = {}
		for k, v in pairs(s) do c[k] = v end
		c.alt, c.t = nil, ns.Planner.Sentences(s, slug)
		if s.k == "r" and s.rank then c.n = ns.Planner.RankName(s.rank) end
		out.steps[i] = c
	end
	if type(path.stop) == "string" and path.stop ~= "" then out.stop = ns.Planner.StopText(slug, num(path.to)) end
	spoken[path] = { lang = lang, path = out }
	return out
end

-- ------------------------------------------------ not levelling this one

-- A profession the player does not raise («Non la salgo», on its card):
-- kept for the character by the profession's key (`levelOff`), and on its
-- line of the saved professions (`off`), where the app reads it. It has no
-- path (L.Path): no step, no materials to buy or to keep out of what is
-- sold, no bar. What it can already make is still offered: that is no
-- business of the path's.
function L.Off(slug)
	local c = ns.Char and ns.Char()
	return slug ~= nil and type(c) == "table" and type(c.levelOff) == "table" and c.levelOff[slug] == true
end

-- The character's professions not raised, in its own order: their keys.
function L.OffList()
	local c, out = ns.Char and ns.Char(), {}
	for _, p in ipairs(type(c) == "table" and type(c.professions) == "table" and c.professions or {}) do
		local slug = ns.ProfessionSlug(p.name)
		if L.Off(slug) then out[#out + 1] = slug end
	end
	return out
end

-- Not raised (`on`), or raised again. Every list follows at once.
function L.SetOff(slug, on)
	local c = ns.Char and ns.Char()
	if not (slug and type(c) == "table") then return false end
	local off = type(c.levelOff) == "table" and c.levelOff or {}
	off[slug] = on and true or nil
	c.levelOff = next(off) ~= nil and off or nil
	for _, p in ipairs(type(c.professions) == "table" and c.professions or {}) do
		if ns.ProfessionSlug(p.name) == slug then p.off = on and true or nil end
	end
	-- (Its materials leave the list over the auction house's search, and its
	-- steps the bar on screen.)
	if on and L.Sent() == slug then L.ClearBuy() end
	if on and ns.Follow and ns.Follow.IsPath(slug) then ns.Follow.Toggle(slug) end
	ns.Touch()
	if ns.Terminal and ns.Terminal.Refresh then ns.Safe(ns.Terminal.Refresh) end
	if ns.Hud and ns.Hud.Refresh then ns.Safe(ns.Hud.Refresh) end
	if ns.NativeAuction and ns.NativeAuction.Refresh then ns.Safe(ns.NativeAuction.Refresh) end
	if ns.NativeCraft and ns.NativeCraft.RefreshBar then ns.Safe(ns.NativeCraft.RefreshBar) end
	if ns.Options and ns.Options.Refresh then ns.Safe(ns.Options.Refresh) end
	local name = ns.ProfessionLabel(slug)
	ns.Print(string.format(on and ns.T("%s: non la sali. Nessun passo del percorso, niente da comprare o tenere da parte per salire; quello che sa già creare te lo propongo ancora. Per cambiare idea: la sua scheda in Professioni, o Opzioni, Avanzate.",
		"%s: not levelling it. No step of the path, nothing to buy or keep aside to level; what it can already make is still offered. To change your mind: its card under Professions, or Options, Advanced.")
		or ns.T("%s: la sali di nuovo.", "%s: levelling it again."), name))
	return true
end

-- Whether a step of the path makes, or asks for, an item never to be
-- offered (Never.lua).
function L.AsksNever(path)
	local set = ns.Never and ns.Never.Items() or {}
	if next(set) == nil then return false end
	for _, s in ipairs(path.steps) do
		if set[num(s.p)] then return true end
		for _, m in ipairs(type(s.m) == "table" and s.m or {}) do
			if set[num(m[1])] then return true end
		end
	end
	return false
end

-- The next step of a path the character has still to do; second value: the
-- skill.
local function upNext(path, slug)
	local c, skill = ns.Char and ns.Char(), 0
	for _, p in ipairs(type(c) == "table" and type(c.professions) == "table" and c.professions or {}) do if ns.ProfessionSlug(p.name) == slug then skill = num(p.rank) end end
	for _, s in ipairs(type(path.steps) == "table" and path.steps or {}) do if s.k == "c" and num(s.b) > skill then return s, skill end end
	return nil, skill
end

-- What the next step of a path waits for and nobody sells: an item it buys at
-- the auction house, seen a moment ago (Sets.lua S.Supply) with too few on
-- sale for one craft within the most to pay, or `gone` (below): { i, one
-- (units a craft takes), max, price (what it goes for, when it is only
-- dearer) }.
local function missing(path, slug, gone)
	local S, P, G, step = ns.Sets, ns.Planner, ns.Guard, upNext(path, slug)
	if not step or num(step.x) <= 0 then return nil end
	local have, unit, pair = P.Have(), {}, ns.Disenchant and ns.Disenchant.EssencePair
	for _, b in ipairs(type(path.buy) == "table" and path.buy or {}) do if num(b[2]) > 0 then unit[b[1]] = num(b[4]) / num(b[2]) end end
	local function lacks(id, one, price)
		local held = have(id)
		if held >= one then return nil end
		if num(price) <= 0 then price = G and G.Ask and select(2, G.Ask(id)) end
		if num(price) <= 0 then return nil end
		local max = L.Ceiling(price, id)
		local n = S.Supply(id, max)
		if n and held + n < one then
			local levels = held + num(S.Supply(id, ns.Anomaly and ns.Anomaly.MostToPay(id) or math.huge)) >= one and S.OnSale(id, math.huge)
			return { i = id, one = one, max = max, price = levels and levels[1] and levels[1][1] or nil }
		end
		return not n and gone[id] or nil
	end
	local recipes = ns.Char().recipes
	if step.l == "auction" and num(step.li) > 0 and not (type(recipes) == "table" and recipes[step.id]) then
		local e = lacks(step.li, 1, step.r)
		if e then return e end
	end
	for _, m in ipairs(type(step.m) == "table" and step.m or {}) do
		if m[7] == "auction" and num(m[2]) > 0 and not (pair and pair(m[1])) then
			local e = lacks(m[1], math.ceil(num(m[2]) / num(step.x) - 1e-9), unit[m[1]])
			if e then return e end
		end
	end
	return nil
end

-- A path whose next step waits for an item nobody sells would stop the
-- player: the addon's own goes another way meanwhile, as if the item had no
-- price, or at what it goes for now when it is only dearer (Planner.lua
-- P.For). Kept for L.AROUND seconds, until the item is seen on sale again: a
-- way begun is finished. Not at any price: its next stretch costs no more than
-- half as much again as the one of the path for the same points, or than
-- L.DETOUR of the gold over it. Else the path stays as it is and says what it
-- waits for.
L.AROUND, L.DETOUR = 12 * 3600, 0.02
local away = {} -- { [profession] = { [item] = missing(), with `at` } }
local function fair(path, other, slug)
	local a, skill = upNext(path, slug)
	local b = upNext(other, slug)
	if not b or b.np then return false end
	local function cost(s) return num(s.c) + num(s.r) end
	local usual = cost(a) / math.max(1, num(a.b) - math.max(num(a.a), skill)) * (num(b.b) - math.max(num(b.a), skill))
	return cost(b) - usual <= math.max(usual / 2, (GetMoney and num(GetMoney()) or 0) * L.DETOUR)
end
local function detour(path, slug, name, pause)
	local P, now = ns.Planner, ns.Now()
	local gone = away[slug] or {}
	away[slug] = gone
	for i, e in pairs(gone) do
		local n, at = ns.Sets.Supply(i, e.max)
		if now - e.at > L.AROUND or n and num(at) > e.at and n >= e.one then gone[i] = nil end
	end
	local lack = missing(path, slug, gone)
	for _ = 1, lack and 4 or 0 do
		-- (Dearer, and no one sells it at that price either.)
		local was = gone[lack.i]
		if was ~= lack then
			lack.at = now
			if was and was.price and lack.price == was.price then lack.price = nil end
			gone[lack.i] = lack
		end
		local other = P.For(slug, name, pause, gone)
		if not other or not fair(path, other, slug) then break end
		lack = missing(other, slug, {})
		if not lack then return other end
	end
	return path
end
local function around(path, slug, name, pause)
	if not (ns.Planner and ns.Planner.For and ns.Sets and ns.Sets.Supply) or type(path.steps) ~= "table" then return path end
	if pause then return detour(path, slug, name, pause) end
	local seen = ns.Memo("level:around:" .. slug, function() return {} end)
	seen[path] = seen[path] or detour(path, slug, name)
	return seen[path]
end

-- The path as the app sent it, else the addon's own.
local function pathOf(slug, professionName, pause)
	local lists = ns.Lists and ns.Lists()
	local all = type(lists) == "table" and lists.leveling
	local path = slug and type(all) == "table" and all[slug]
	if type(path) ~= "table" or type(path.steps) ~= "table" then
		local own = slug and ns.Planner and ns.Planner.For and ns.Planner.For(slug, professionName, pause)
		return own or nil
	end
	path = L.Spoken(L.OwnSteps(path, slug), slug)
	-- One that makes or asks for an item the player never wants offered
	-- (chosen since the app worked it out): the addon's own, without it.
	if L.AsksNever(path) then
		local own = ns.Planner and ns.Planner.For and ns.Planner.For(slug, professionName, pause)
		if own then return own end
	end
	-- Once a session: ask the game for the facts of the path's items (what
	-- a merchant pays for each), which the app has no other source for.
	L.noted = L.noted or {}
	if not L.noted[slug] and ns.NoteItem then
		L.noted[slug] = true
		for _, s in ipairs(path.steps) do
			if num(s.p) > 0 then ns.NoteItem(s.p) end
			for _, m in ipairs(type(s.m) == "table" and s.m or {}) do
				if num(m[1]) > 0 then ns.NoteItem(m[1]) end
			end
		end
	end
	return path
end
-- The path of a profession (by its name in the game) and its key: the
-- app's when it sent one, else the addon's own (`path.own`); only the
-- steps of its own profession's recipes (L.OwnSteps). None for a
-- profession the player does not raise (L.Off).
-- `pause`: called between two pieces of a path worked out here (L.Warm).
function L.Path(professionName, pause)
	local slug = ns.ProfessionSlug(professionName)
	if L.Off(slug) then return nil, slug end
	local path = pathOf(slug, professionName, pause)
	return path and around(path, slug, professionName, pause) or nil, slug
end

-- The paths of the character's professions worked out ahead, a piece a frame
-- (one is the longest single sum there is): whoever asks for them next
-- finds them ready. (Each in a job of its own: nothing waits for the next
-- frame inside a protected call.)
function L.Warm(pause)
	local c = ns.Char and ns.Char()
	for _, p in ipairs(type(c) == "table" and type(c.professions) == "table" and c.professions or {}) do
		local job = coroutine.create(function() L.Path(p.name, coroutine.yield) end)
		repeat
			local ok, err = coroutine.resume(job)
			if not ok then ns.RecordError(err) end
			pause()
		until coroutine.status(job) == "dead"
	end
end

local function knows(spell)
	local c = ns.Char and ns.Char()
	return type(c) == "table" and type(c.recipes) == "table" and c.recipes[spell] ~= nil
end

-- A step's recipe as the game names it in the profession window (in the
-- client's language), else as the path names it.
function L.Name(step)
	local id = num(step.id)
	local name
	-- (A recipe the app knows only from the public catalogue has a number
	-- of its own, above any spell's.)
	if id > 0 and id < 2147483648 then
		local get = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo
		if get then
			local ok, found = pcall(get, id)
			name = ok and found or nil
		end
	end
	return ns.Plain((type(name) == "string" and name ~= "") and name or tostring(step.n or ""))
end

local function itemName(id)
	local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
	if not name and C_Item and C_Item.GetItemInfo then name = C_Item.GetItemInfo(id) end
	if not name then ns.RequestItem(id) end
	return type(name) == "string" and ns.Plain(name) or nil
end

-- The newest client build among the game's own and the merchants seen
-- (Resale.lua's rule; nil when none is known).
local function newestBuild()
	local R = ns.Resale
	if not (R and R.Newer) then return nil end
	local newest = ns.ClientBuild and ns.ClientBuild() or nil
	for _, m in pairs(ns.db and type(ns.db.merchants) == "table" and ns.db.merchants or {}) do
		if type(m) == "table" then newest = R.Newer(newest, m.b) end
	end
	return newest
end

-- Whether what a merchant's visit said (`b`: the client build it was seen
-- under) still holds: not seen under an older build than the newest one
-- seen, since Blizzard changes merchants' prices with hotfixes (Resale.lua
-- `R.Holds`; the engine's rule, merchant.rs). `newest`: worked out once
-- by the caller, else here.
function L.MerchantHolds(b, newest)
	local R = ns.Resale
	if not (R and R.Holds) then return true end
	if newest == nil then newest = newestBuild() end
	return R.Holds(b, newest)
end

-- The merchants this character's faction can buy from that the addon saw
-- selling an item, their visit still holding: for gold (`p`, a unit, this
-- character's own price where it saw the merchant itself; limited supply
-- included, `left`) and for Merchant's Favor (`f`). Each { id, m, e, price
-- or favor, left }.
local function offersOf(item)
	local out = {}
	if not ns.db then return out end
	local newest = newestBuild()
	local me = UnitGUID and UnitGUID("player")
	local side = UnitFactionGroup and UnitFactionGroup("player")
	for id, m in pairs(type(ns.db.merchants) == "table" and ns.db.merchants or {}) do
		local faction = type(m) == "table" and m.faction
		if type(m) == "table" and type(m.items) == "table" and (type(faction) ~= "string" or not side or faction:lower() == side:lower()) then
			for _, e in ipairs(m.items) do
				if type(e) == "table" and e.i == item and not (tonumber(e.a) and num(e.a) <= 0) then
					local mine = type(me) == "string" and type(m.own) == "table" and type(m.own[me]) == "table" and m.own[me] or nil
					local own = mine and type(mine.p) == "table" and tonumber(mine.p[item]) and L.MerchantHolds(mine.b, newest) and tonumber(mine.p[item]) or nil
					if tonumber(e.f) and num(e.f) > 0 then
						if L.MerchantHolds(m.b, newest) then out[#out + 1] = { id = id, m = m, e = e, favor = num(e.f), left = tonumber(e.a) } end
					elseif own or (tonumber(e.p) and L.MerchantHolds(m.b, newest)) then
						out[#out + 1] = { id = id, m = m, e = e, price = (own or num(e.p)) / math.max(1, num(e.n)), left = tonumber(e.a) }
					end
				end
			end
		end
	end
	return out
end

-- Who a merchant is, where the addon noted it standing: { name, zone,
-- map, text = "Name (Zone)", and, when the zone is for higher levels than
-- the character's, "Name (Zone: zona per i livelli 45–55, sei al 30)" }.
local function whoIs(id, m)
	local place = type(ns.db.places) == "table" and ns.db.places["npc:" .. tostring(id)] or nil
	local best = { place = place, name = ns.Plain(tostring(m.name or "?")), zone = type(place) == "table" and type(place.z) == "string" and place.z or nil,
		map = type(place) == "table" and tonumber(place.map) or nil }
	local lo, hi
	if best.map and C_Map and C_Map.GetMapLevels then lo, hi = C_Map.GetMapLevels(best.map) end
	local level = UnitLevel and tonumber(UnitLevel("player")) or 0
	local high = tonumber(lo) and tonumber(hi) and tonumber(lo) > level and level > 0
	if best.zone then
		best.text = high and string.format(ns.T("%s (%s: zona per i livelli %d–%d, sei al %d)", "%s (%s: a zone for levels %d–%d, you are %d)"), best.name, best.zone, lo, hi, level)
			or string.format("%s (%s)", best.name, best.zone)
	else
		best.text = best.name
	end
	return best
end

-- The merchant the addon saw selling an item for gold, the cheapest a
-- unit (its visit still holding, of this character's faction, a few at a
-- time included), else the world catalogue's: { name, zone, price, left (how many it had, nil: no
-- limit), text = "Name (Zone)" (whoIs), place (for ns.Places, nil: not
-- known) }. nil when none is known.
function L.MerchantOf(item)
	item = num(item)
	if item <= 0 or not ns.db then return nil end
	local best
	for _, o in ipairs(offersOf(item)) do
		if o.price and (not best or o.price < best.price) then best = o end
	end
	if not best then
		-- (None visited: the world catalogue's.)
		local W = ns.World
		local m = W and W.Loaded and W.Loaded() and W.Merchant and W.Merchant(item)
		if not (m and m.holds and num(m.unit) > 0) then return nil end
		local zone = type(m.place) == "table" and m.place.z or nil
		return { place = m.place, name = m.name, zone = zone, text = m.name .. (zone and " (" .. zone .. ")" or ""), price = m.unit, left = m.limit }
	end
	local who = whoIs(best.id, best.m)
	who.price, who.left = best.price, best.left
	return who
end

-- The merchant the addon saw asking Merchant's Favor for an item, the
-- cheapest: { name, zone, text, favor }; never a gold value. nil when none.
function L.FavorOf(item)
	item = num(item)
	if item <= 0 or not ns.db then return nil end
	local best
	for _, o in ipairs(offersOf(item)) do
		if o.favor and (not best or o.favor < best.favor) then best = o end
	end
	-- (None seen yet: what the addon's own list of the goods for Favor says.)
	if not best then return ns.Favor and ns.Favor.Cost and ns.Favor.Cost(item) or nil end
	local who = whoIs(best.id, best.m)
	who.favor = best.favor
	return who
end

-- What the game client said of where a recipe comes from (Planner.lua
-- `P.ReadSources`), as it said it; nil when it was not read.
function L.SourceText(spell)
	local t = ns.db and type(ns.db.sources) == "table" and ns.db.sources[num(spell)]
	return type(t) == "string" and t ~= "" and t or nil
end

-- How a step's recipe, not known yet, is learned: `how` ("auction",
-- "vendor", "trainer", "trainer_estimated"), the item that teaches it with
-- its name and how many of it the bags hold, the merchant who sells it,
-- the skill it asks, its price.
function L.Learn(step)
	local how = tostring(step.l or "")
	if how == "" or how == "known" then how = "trainer_estimated" end
	local item = num(step.li) > 0 and num(step.li) or nil
	local out = { how = how, item = item, skill = num(step.ls) > 0 and num(step.ls) or nil, cost = num(step.r) > 0 and num(step.r) or nil }
	if item then
		out.name = itemName(item)
		out.have = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(item, false)) or 0
		if how == "vendor" then out.merchant = L.MerchantOf(item) end
	end
	-- An estimated recipe: from where it turns yellow, the latest it can be
	-- learned (the path's own rule), never earlier.
	if how == "trainer_estimated" and not out.skill and num(step.y) > 0 then out.skill = num(step.y) end
	return out
end

-- What to do about a recipe to learn, in one sentence (`short`: for the
-- status line, which has little room and the recipe's name in a row above).
function L.LearnText(step, learn, slug, short)
	local recipe = L.Name(step)
	local what = learn.name and ("«" .. learn.name .. "»") or string.format(ns.T("l'oggetto che insegna %s", "the item that teaches %s"), recipe)
	local price = learn.cost and ns.Money(learn.cost) or nil
	local teaches = short and "." or string.format(ns.T(": insegna %s.", ": it teaches %s."), recipe)
	if learn.item and num(learn.have) > 0 then
		return string.format(ns.T("Hai %s nelle borse: usalo", "%s is in your bags: use it"), what) .. teaches
	elseif learn.how == "auction" then
		return string.format(ns.T("Prima compra %s all'asta%s e usalo", "First buy %s at the auction house%s and use it"), what,
			price and string.format(ns.T(" (circa %s)", " (about %s)"), price) or "") .. teaches
	elseif learn.how == "vendor" then
		local m = learn.merchant
		return string.format(ns.T("Prima compra %s da %s%s e usalo", "First buy %s from %s%s and use it"), what,
			m and m.text or ns.T("un mercante", "a merchant"), price and (" (" .. price .. ")") or "") .. teaches
	elseif learn.how == "trainer" then
		return string.format(ns.T("Prima impara %s dall'istruttore%s%s.", "First learn %s from the trainer%s%s."), recipe,
			learn.skill and string.format(ns.T(", da abilità %d", ", from skill %d"), learn.skill) or "", price and (" (" .. price .. ")") or "")
	end
	-- A guess: from where it turns yellow, the latest it can be; say so,
	-- and what the trainer's window said when one was read.
	local text = string.format(ns.T("Prima impara %s dall'istruttore%s (una stima: l'istruttore te lo dice quando gli parli).", "First learn %s from the trainer%s (an estimate: the trainer tells you when you talk to them)."), recipe,
		learn.skill and string.format(ns.T(", al più tardi da abilità %d", ", at the latest from skill %d"), learn.skill) or "")
	if slug and ns.Trainer and ns.Trainer.Fact and ns.Trainer.Seen then
		local at, cost = ns.Trainer.Fact(slug, num(step.p), step.n)
		if at then
			text = string.format(ns.T("Prima impara %s dall'istruttore, da abilità %d%s (letto nella sua finestra).", "First learn %s from the trainer, from skill %d%s (read in the trainer's window)."), recipe, at,
				cost and (", " .. ns.Money(cost)) or "")
		elseif not short and ns.Trainer.Seen(slug, num(step.y)) then
			text = text .. " " .. ns.T("Nella finestra dell'istruttore che hai aperto non c'era: la insegna un altro, o viene da un oggetto.", "It was not in the trainer's window you opened: another one teaches it, or it comes from an item.")
		end
	end
	return text
end

-- A tool the next steps ask for and the character lacks: made (or bought)
-- once, a step of its own before the first craft that needs it. Its cost
-- is an investment, not a cost per skill point.
local function toolRow(item)
	local C = ns.CraftQueue
	local cost, how, maker = C.ToolCost(item)
	local known = maker and knows(maker) or false
	local name = C.ToolName(item)
	return { kind = "t", tool = item, spell = maker, how = how, cost = cost, known = known, name = name, crafts = 1,
		step = { n = name, id = maker or 0, p = item } }
end

-- A material the step (`row`) makes on the way, a bolt or a cured hide,
-- whose own recipe the character has not learned: that recipe as a row to
-- learn first ({ step, learn, … }: what L.LearnTitle and L.LearnFirst
-- read); nil when none is lacking.
local function partRow(row, slug)
	local P = ns.Planner
	local s = row.step
	local have = P and P.ToMake and P.Have and P.Have()
	if not (have and num(s.x) > 0 and type(s.m) == "table") then return nil end
	local share = {}
	for _, m in ipairs(s.m) do
		if m[7] == "craft" then
			local n = math.ceil(num(m[2]) / num(s.x) * math.max(1, num(row.crafts)) * (share[num(m[8])] or 1) - 1e-9)
			local lack = math.max(0, n - have(m[1]))
			share[m[1]] = n > 0 and lack / n or 0
			local step = lack > 0 and P.ToMake(slug, m[1])
			if step then return { kind = "c", step = step, learn = L.Learn(step), crafts = row.crafts, from = row.from, to = row.to, part = m[1] } end
		end
	end
	return nil
end

-- The steps still ahead of `skill`: a craft step from where you stand
-- (with the crafts it is expected to take from there and its share of the
-- whole step), a rank whose cap is above the one you have, and a tool to
-- make once before the first step that needs it, when you lack it. With
-- the profession's key (`slug`), the first craft step has `part`: the
-- recipe of a material it makes on the way that is still to learn.
function L.Rows(path, skill, max, slug)
	local rows = {}
	skill, max = num(skill), num(max)
	local C = ns.CraftQueue
	local tooled = {}
	for _, s in ipairs(path.steps) do
		if s.k == "r" then
			if num(s.b) > max then
				rows[#rows + 1] = { kind = "r", step = s, due = skill >= num(s.a) }
			end
		elseif num(s.b) > skill then
			local tool = C and C.MissingTool and C.MissingTool(num(s.id))
			if tool and not tooled[tool] then
				tooled[tool] = true
				local t = toolRow(tool)
				t.at, t.forStep = math.max(num(s.a), skill), s
				rows[#rows + 1] = t
			end
			local from = math.max(num(s.a), skill)
			local whole = L.Crafts(s.y, s.g, num(s.a), num(s.b))
			local left = L.Crafts(s.y, s.g, from, num(s.b))
			local share = (whole > 0 and whole < math.huge) and math.min(1, left / whole) or 1
			local known = knows(s.id) or s.l == "known"
			-- (`closed`: the window was never opened, so whether the character
			-- knows the recipe is not read yet: nothing says to learn it.)
			rows[#rows + 1] = {
				kind = "c", step = s, from = from, to = num(s.b), share = share, known = known, learn = (not known and not path.closed) and L.Learn(s) or nil,
				-- The materials no price is known of (item numbers), on the
				-- addon's own path: the cost is then not known either.
				np = type(s.np) == "table" and #s.np > 0 and s.np or nil,
				crafts = left < math.huge and math.ceil(left - 1e-9) or nil,
				-- What is left of the step's cost, the recipe included while it is to learn.
				net = (num(s.c) - num(s.v)) * share + (known and 0 or num(s.r)),
				current = num(s.a) <= skill,
			}
			if slug and not path.closed then
				rows[#rows].part = partRow(rows[#rows], slug)
				slug = nil -- (the first alone: the later ones wait)
			end
		end
	end
	return rows
end

-- What a stretch costs from where you stand: by the one valuation when
-- its recipe's prices are known now (the reagents, those held at what they
-- would net, less what the products fetch, the better of the auction house
-- and a merchant), else by the path's own figures. { crafts, points, total
-- (≤ 0: it levels at a profit), point (a skill point), live }. A tool's
-- The path's crafts are valued as the app's path values them: sold, never
-- disenchanted (Crafting.lua's third outlet is for the plan and the
-- profession window's labels).
-- A child of the caller's price memo: it reads the prices already found
-- and never marks the caller's own table (the profession window's labels
-- share it and keep their third outlet).
local pathMemos = setmetatable({}, { __mode = "k" })
function L.PathMemo(memo)
	if memo == nil then return { noDisenchant = true } end
	local child = pathMemos[memo]
	if not child then
		child = setmetatable({ noDisenchant = true }, { __index = memo })
		pathMemos[memo] = child
	end
	return child
end

-- step: { total = its cost once, tool = true }. nil when a material has no
-- price (`row.np`).
function L.RowCost(row, memo)
	if row.kind == "t" then
		return row.cost and { total = row.cost, tool = true, crafts = 1, points = 0 } or nil
	end
	if row.kind ~= "c" then return nil end
	local points = num(row.to) - num(row.from)
	if points <= 0 then return nil end
	local crafts = row.crafts
	local C = ns.CraftQueue
	local v = crafts and crafts > 0 and C and C.Value and C.Value(num(row.step.id), L.PathMemo(memo), crafts)
	local total, live
	if v and v.profit then
		total, live = -v.profit, true
	elseif row.np then
		return nil
	else
		total = (num(row.step.c) - num(row.step.v)) * num(row.share)
	end
	return { crafts = crafts, points = points, total = total, point = total / points, live = live, value = v }
end

-- «manca il prezzo di Goldthorn»: the materials of the rows that no price
-- is known of; nil when every price is there.
function L.LacksText(rows)
	local items, seen = {}, {}
	for _, r in ipairs(rows) do
		for _, id in ipairs(r.np or {}) do
			if not seen[id] then
				seen[id] = true
				items[#items + 1] = id
			end
		end
	end
	if #items == 0 or not ns.Planner then return nil end
	return ns.Planner.LacksText(items, function(id) return itemName(id) or ("#" .. tostring(id)) end)
end

-- What the path costs from where you stand to the next rank's cap (or its
-- end): the stretches' net cost and the tools made once. { from, to,
-- total, tools = { { name, cost } }, lacks (the stretches whose cost is not
-- known, left out of it) }; nil when nothing is left.
function L.ToNext(rows, skill, memo)
	local to, total, tools, any, lacks = num(skill), 0, {}, false, {}
	for _, r in ipairs(rows) do
		if r.kind == "r" then break end
		local c = L.RowCost(r, memo)
		if r.kind == "t" then
			if c then
				total = total + c.total
				tools[#tools + 1] = { name = r.name, cost = c.total }
			end
		elseif r.kind == "c" then
			any = true
			if r.np and not c then
				lacks[#lacks + 1] = r
			else
				total = total + (c and c.total or num(r.net)) + ((r.known or not r.learn) and 0 or num(r.step.r))
			end
			to = math.max(to, num(r.to))
		end
	end
	if not any and #tools == 0 then return nil end
	return { from = num(skill), to = to, total = total, tools = tools, lacks = #lacks > 0 and lacks or nil }
end

-- «da 90 a 150 servono circa 1g 61s; hai 1s 71c»: the cost of the rest of
-- the rank before the first purchase, against the gold of the character
-- (lower case, no full stop: it follows «Per salire» on the auction list,
-- and the profession window writes it as a sentence).
function L.ToNextText(rows, skill, memo)
	local t = L.ToNext(rows, skill, memo)
	if not t then return nil end
	local money = (GetMoney and GetMoney()) or 0
	-- A price is missing: which one, and what the rest costs at least.
	if t.lacks then
		local lacks = L.LacksText(t.lacks)
		if t.total > 0 then
			return string.format(ns.T("da %d a %d servono almeno %s (%s); hai %s", "%d to %d needs at least %s (%s); you have %s"), t.from, t.to, ns.Coins(t.total), lacks, ns.Coins(money))
		end
		return string.format(ns.T("da %d a %d il costo non è noto: %s", "%d to %d the cost is not known: %s"), t.from, t.to, lacks)
	end
	local tools = ""
	if #t.tools > 0 then
		local parts = {}
		for _, x in ipairs(t.tools) do parts[#parts + 1] = string.format("%s %s", x.name, ns.Coins(x.cost)) end
		tools = string.format(ns.T(" (con %s una tantum)", " (with %s once)"), table.concat(parts, ", "))
	end
	if t.total > 0 then
		return string.format(ns.T("da %d a %d servono circa %s%s; hai %s", "%d to %d needs about %s%s; you have %s"), t.from, t.to, ns.Coins(t.total), tools, ns.Coins(money))
	end
	return string.format(ns.T("da %d a %d si ripaga%s; hai %s", "%d to %d pays for itself%s; you have %s"), t.from, t.to, tools, ns.Coins(money))
end

-- What to do first about a recipe still to learn, as a clause: «prima
-- compra «Formula: Wizard Oil» all'asta (circa 5g 76s)», «prima impara
-- Enchanted Thorium Bar dall'istruttore (da abilità 250, stima)». nil for
-- a recipe known.
local function learnClause(row, slug)
	if not (row and row.kind == "c" and row.learn) then return nil end
	local s, learn = row.step, row.learn
	local recipe = L.Name(s)
	local first
	if learn.item and num(learn.have) > 0 then
		first = string.format(ns.T("prima usa «%s» che hai nelle borse", "first use “%s” from your bags"), learn.name or recipe)
	elseif learn.how == "vendor" or learn.how == "auction" then
		local what = learn.name and ("«" .. learn.name .. "»") or string.format(ns.T("l'oggetto che insegna %s", "the item that teaches %s"), recipe)
		local where = learn.how == "vendor" and (learn.merchant and learn.merchant.text or ns.T("un mercante", "a merchant")) or nil
		first = where and string.format(ns.T("prima compra %s da %s%s", "first buy %s from %s%s"), what, where, learn.cost and (" (" .. ns.Money(learn.cost) .. ")") or "")
			or string.format(ns.T("prima compra %s all'asta%s", "first buy %s at the auction house%s"), what, learn.cost and string.format(ns.T(" (circa %s)", " (about %s)"), ns.Money(learn.cost)) or "")
	else
		-- The trainer: what its window said, else the path's estimate.
		local at, cost, sure = learn.skill, learn.cost, learn.how == "trainer"
		if not sure and slug and ns.Trainer and ns.Trainer.Fact then
			local seen, price = ns.Trainer.Fact(slug, num(s.p), s.n)
			if seen then at, cost, sure = seen, price, true end
		end
		local detail = {}
		if at then detail[#detail + 1] = string.format(ns.T("da abilità %d", "from skill %d"), at) end
		if cost then detail[#detail + 1] = ns.Money(cost) end
		-- The path's estimate until a trainer's window says: called one.
		if not sure then detail[#detail + 1] = ns.T("stima", "estimate") end
		first = string.format(ns.T("prima impara %s dall'istruttore%s", "first learn %s at the trainer%s"), recipe, #detail > 0 and (" (" .. table.concat(detail, ", ") .. ")") or "")
	end
	return first
end

-- «Per salire: prima impara Enchanted Thorium Bar dall'istruttore (da
-- abilità 250, stima), poi 10 creazioni fino a 260.»: the step a recipe
-- still to learn stands in front of, in one sentence (the profession
-- window's pane and its key, a card's hover). nil for a recipe known.
function L.LearnFirst(row, slug)
	local first = learnClause(row, slug)
	if not first then return nil end
	local crafts = row.crafts and ns.Words(ns.T(", poi %d creazioni fino a %d", ", then %d crafts to %d"), row.crafts, num(row.to)) or ""
	return ns.T("Per salire: ", "To level: ") .. first .. crafts .. "."
end

-- The same first step alone, short enough for a line that has the
-- stretch above it (a profession's card): «Prima compra «Formula: Wizard
-- Oil» all'asta (circa 5g 76s)». nil for a recipe known.
function L.LearnStep(row, slug)
	local first = learnClause(row, slug)
	if not first then return nil end
	return first:sub(1, 1):upper() .. first:sub(2)
end

-- What the next task asks when the path's next recipe is still to learn
-- (for the Next step): «Impara %s dall'istruttore», or the item to
-- buy or use. nil when nothing is to learn first.
function L.LearnTitle(row)
	if not (row and row.kind == "c" and row.learn) then return nil end
	local learn, recipe = row.learn, L.Name(row.step)
	if learn.item and num(learn.have) > 0 then return string.format(ns.T("Usa %s", "Use %s"), learn.name or recipe) end
	if learn.how == "vendor" then return string.format(ns.T("Compra %s da un mercante", "Buy %s from a merchant"), learn.name or recipe) end
	if learn.how == "auction" then return string.format(ns.T("Compra %s all'asta", "Buy %s at the auction house"), learn.name or recipe) end
	return string.format(ns.T("Impara %s dall'istruttore", "Learn %s at the trainer"), recipe)
end

-- What to do about a rank, by how it is learned: at a trainer, from a book
-- a merchant sells, with a quest.
function L.RankTitle(step)
	local name, how = tostring(step and step.n), step and step.how
	if how == "book" then return string.format(ns.T("Impara %s da un libro", "Learn %s from a book"), name) end
	if how == "quest" then return string.format(ns.T("Impara %s con una missione", "Learn %s with a quest"), name) end
	return string.format(ns.T("Impara %s dall'istruttore", "Learn %s at the trainer"), name)
end

-- Where a rank is learned, as a place for ns.Places: at a trainer, the
-- nearest who teaches it by the world catalogue (World.lua W.Trainer),
-- else the one the guide names; a book's merchant and a quest's giver are
-- the guide's (RankGuide.lua).
function L.RankPlace(slug, step)
	if type(step) ~= "table" then return nil end
	local W, P = ns.World, ns.Places
	local from = num(step.fs)
	local spot = (step.how == nil or step.how == "trainer") and from > 0 and W and W.Trainer and W.Trainer(slug, { rank = from }) or nil
	return spot or P and P.ForRank and P.ForRank(step.places) or nil
end

-- A trainer of a profession to go to: the nearest who teaches `spell` by
-- the world catalogue; else, of those the guide has for its ranks, the
-- first this character can go to; else any the catalogue has. Second
-- value: whether it was seen teaching it.
function L.TrainerPlace(slug, spell)
	local W, P = ns.World, ns.Places
	local spot = spell and W and W.Trainer and W.Trainer(slug, { spell = spell })
	if spot then return spot, true end
	local g = ns.RankGuide and type(ns.RankGuide.professions) == "table" and ns.RankGuide.professions[slug]
	local places = {}
	for _, key in ipairs({ "journeyman", "expert", "artisan" }) do
		local rank = type(g) == "table" and g[key]
		for _, p in ipairs(type(rank) == "table" and rank.how == "trainer" and type(rank.places) == "table" and rank.places or {}) do places[#places + 1] = p end
	end
	return P and P.ForRank and P.ForRank(places) or W and W.Trainer and W.Trainer(slug) or nil, false
end

-- Where to go for the recipe of a row to learn: its trainer, or the
-- merchant that sells it. nil when it is in the bags or at auction, or
-- nobody is known. Second value: whether that one is known to teach it or
-- to sell it.
function L.LearnPlace(row, slug)
	local learn = row and row.kind == "c" and row.learn
	if not learn or learn.how == "auction" or learn.item and num(learn.have) > 0 then return nil end
	if learn.how == "vendor" then return learn.merchant and learn.merchant.place or nil, true end
	return L.TrainerPlace(slug, tonumber(row.step.id))
end

-- The alternatives the path weighed for a step and the recipes it could
-- not use: its sentence (the app's last line of the step, or the addon's
-- own), cut in two at «Non usabili qui» for a pane that has little room.
local ALT = { "Alternative considerate", "Alternatives considered" }
local OUT = { " Non usabili qui:", " Not usable here:" }
function L.AltLines(step)
	if type(step) ~= "table" then return nil end
	local line = type(step.alt) == "string" and step.alt or nil
	if not line then
		local t = type(step.t) == "table" and step.t or {}
		local last = t[#t]
		if type(last) == "string" and (last:find(ALT[1], 1, true) == 1 or last:find(ALT[2], 1, true) == 1) then line = last end
	end
	if not line then return nil end
	line = ns.Plain(line)
	for _, cut in ipairs(OUT) do
		local at = line:find(cut, 1, true)
		if at then return { line:sub(1, at - 1), line:sub(at + 1) } end
	end
	return { line }
end

-- The capital rule while levelling: what can be spent is the gold less
-- the reserve (Sets.lua `S.Reserve`: a share of the gold the plan was made
-- with, `base`, else the gold of now) less what the plan's purchases take
-- (`spent`); a purchase of `need` it does not pay is short by `missing`,
-- and asks the gold to reach `to_have` for a plan made then to pay it.
-- `verdict`: "ok", "below_reserve" (a `tool` the gold pays under the
-- reserve), "sell_first" (something to `sell`), "short". nil when nothing
-- is to buy. The engine's rule too (leveling.rs `capital`; the shared
-- cases are fixtures/parity.lua's `capital`).
function L.CapitalRule(t)
	local need = num(t.need)
	if need <= 0 then return nil end
	local S = ns.Sets
	local money, spent = math.max(0, num(t.money)), math.max(0, num(t.spent))
	local share = tonumber(t.share)
	if not (share and share == share and share >= 0 and share < 1) then share = S.RESERVE end
	local base = num(t.base) > 0 and num(t.base) or money
	local reserve = S.Reserve(base, share)
	local spendable = math.max(0, math.max(0, money - reserve) - spent)
	local short = need > spendable
	local below = short and need <= money
	-- The least gold G with G − reserve(G) − spent ≥ need: from the share
	-- straight, then a copper at a time for the rounding.
	local function pays(g) return g - S.Reserve(g, share) - spent >= need end
	local toHave = math.ceil((need + spent) / (1 - share))
	for _ = 1, 4 do
		if pays(toHave) then break end
		toHave = toHave + 1
	end
	for _ = 1, 4 do
		if toHave > 0 and pays(toHave - 1) then toHave = toHave - 1 else break end
	end
	local verdict = "short"
	if not short then
		verdict = "ok"
	elseif t.tool and below then
		verdict = "below_reserve"
	elseif t.sell then
		verdict = "sell_first"
	end
	return { need = need, money = money, reserve = reserve, spendable = spendable, short = short, below = below,
		missing = math.max(0, need - spendable), to_have = toHave, verdict = verdict }
end

-- What the next step of the path asks of the gold: one craft of its recipe
-- (what the bags, bank and mail lack, priced at the cheaper of the
-- auction's and a merchant's price), or the tool to have once, against
-- what can be spent now (L.CapitalRule): the gold less the plan's reserve,
-- after the plan's complete sets (Sets.lua); without the app's plan, the
-- addon's own rule: a quarter of the gold the session started with is
-- kept back. The rule's fields, and `row`, `sell` (what to sell first)
-- and `text`; nil when nothing is to buy.
function L.Capital(row, path, memo, sets)
	if not row then return nil end
	local C = ns.CraftQueue
	memo = memo or {}
	-- (`direct`: the same with every essence bought as it is.)
	local need, direct
	if row.kind == "t" then
		local maker = row.spell
		local v = maker and C.Value(maker, L.PathMemo(memo))
		if v and v.cost then
			need, direct = 0, 0
			-- (An essence bought as the other one of its tier: that gold.)
			for _, x in ipairs(v.reagents) do
				local own = math.max(0, x.n - (x.held or 0)) * (x.unit or 0)
				need, direct = need + (x.convert and x.convert.cost or own), direct + own
			end
		else
			need = row.cost
		end
	elseif row.kind == "c" then
		local v = C.Value(num(row.step.id), L.PathMemo(memo), 1)
		if not v then return nil end
		need, direct = 0, 0
		for _, x in ipairs(v.reagents) do
			local missing = math.max(0, x.n - (x.held or 0))
			if missing > 0 then
				if not x.unit then return nil end
				need, direct = need + (x.convert and x.convert.cost or missing * x.unit), direct + missing * x.unit
			end
		end
	end
	if not need or need <= 0 then return nil end
	sets = sets or (ns.Sets and ns.Sets.Current()) or nil
	local input = { need = need, tool = row.kind == "t" }
	if sets then
		input.money, input.base, input.share = sets.money, sets.base, sets.share
		-- (A profession the player follows does not wait for the plan's shopping.)
		input.spent = (ns.Follow and ns.Follow.IsPath()) and 0 or math.max(0, num(sets.spendable) - num(sets.left))
	else
		input.money = (GetMoney and GetMoney()) or 0
		input.share = 0
	end
	local out = L.CapitalRule(input)
	if not out then return nil end
	-- An essence bought the other way can ask more gold at once than as it
	-- is (the lesser left over aside): as it is, when only that way the
	-- gold pays it.
	if out.short and direct and direct > 0 and direct < need then
		input.need = direct
		local plain = L.CapitalRule(input)
		if plain and not plain.short then out, need = plain, direct end
	end
	out.row = row
	if not out.short then return out end
	-- What holds the gold back: the reserve, and the plan's purchases.
	out.spent = math.max(0, num(input.spent))
	local hold
	if out.spent > 0 then
		hold = string.format(ns.T("%s di riserva, %s per la spesa del piano", "%s in reserve, %s for the plan's shopping"), ns.Coins(out.reserve), ns.Coins(out.spent))
	else
		hold = string.format(ns.T("%s restano da parte", "%s stay aside"), ns.Coins(out.reserve))
	end
	local asks = row.kind == "t" and ns.T("lo strumento chiede", "the tool asks") or ns.T("una creazione chiede", "one craft asks")
	local why = string.format(ns.T("%s %s, puoi spenderne %s (%s): ne mancano %s", "%s %s, you can spend %s (%s): %s short"),
		asks, ns.Coins(need), ns.Coins(out.spendable), hold, ns.Coins(out.missing))
	out.sell = L.SellFirst(path, memo, out.missing)
	local sell = out.sell and L.SellText(out.sell)
	if out.sell and out.sell.covers and out.verdict == "short" then out.verdict = "sell_first" end
	if out.verdict == "below_reserve" then
		-- A tool: the player decides; what is left is said.
		out.text = string.format(ns.T("%s costa %s, sotto la riserva: con %s ti restano %s", "%s costs %s, below the reserve: with %s you keep %s"), row.name, ns.Coins(need), ns.Coins(out.money), ns.Coins(out.money - need))
			.. ((sell and out.sell.covers) and (". " .. string.format(ns.T("Oppure vendi prima %s", "Or sell first %s"), sell)) or "")
	elseif sell and out.sell.covers then
		out.text = ns.T("Capitale insufficiente: ", "Not enough capital: ") .. why .. ". " .. string.format(ns.T("Vendi prima %s", "Sell first %s"), sell)
	elseif sell then
		out.text = ns.T("Capitale insufficiente: ", "Not enough capital: ") .. why .. ". " .. string.format(ns.T("Vendere %s non basta", "Selling %s is not enough"), sell)
	else
		out.text = ns.T("Capitale insufficiente: ", "Not enough capital: ") .. why
	end
	return out
end

-- What the character can sell to pay a purchase short by `gap`: what the
-- bags hold that sells (Terminal.lua T.LocalStock), what the path made and
-- what the profession makes; never a tool, a material or recipe the
-- professions still need (Native.lua N.Needs), nor what the player keeps
-- (/ac keep) or bought to
-- disenchant. Each at what it fetches at auction and from a merchant (the
-- better one counts); the most first, as many as cover the gap, three at
-- most. { lines = { { i, name, n, auction, merchant, best } }, total,
-- covers }; nil when nothing held sells. `own`: only what the path makes.
L.SELL_LINES = 3
function L.SellFirst(path, memo, gap, own)
	local C, G = ns.CraftQueue, ns.Guard
	if not (C and G) then return nil end
	local N = ns.Native
	local needed = N and N.Needed and N.Needed() or {}
	local bought = ns.Disenchant and ns.Disenchant.Held and ns.Disenchant.Held() or {}
	local A = ns.NativeAuction
	local items, seen = {}, {}
	local function add(id)
		id = num(id)
		if id > 0 and not seen[id] then
			seen[id] = true
			if not C.IsTool(id) and not bought[id] and not (A and A.Kept and A.Kept(id)) and not (N and N.Needs and N.Needs(id, needed)) then
				items[#items + 1] = id
			end
		end
	end
	for _, s in ipairs(type(path) == "table" and type(path.steps) == "table" and path.steps or {}) do
		if s.k == "c" then add(s.p) end
	end
	local c = ns.Char and ns.Char()
	local slug = own and type(path) == "table" and path.name and ns.ProfessionSlug and ns.ProfessionSlug(path.name)
	for spell in pairs(type(c) == "table" and type(c.recipes) == "table" and c.recipes or {}) do
		local sch = ns.db and ns.db.schematics and ns.db.schematics[spell]
		if type(sch) == "table" and (not own or slug and ns.ProfessionSlug(ns.Plain(sch.prof or "")) == slug) then add(sch.out) end
	end
	local T = ns.Terminal
	for _, l in ipairs(not own and T and T.LocalStock and T.LocalStock() or {}) do add(l.i) end
	local found = {}
	local cut = G.Cut()
	for _, id in ipairs(items) do
		local n = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(id, false)) or 0
		-- (Less what the recipes followed, the raids and the quests still take.)
		if n > 0 and N and N.Spare then n = N.Spare(id, n) end
		if n > 0 then
			local ask, _, sold = G.Ask(id, memo)
			local merchant = G.VendorPrice(id)
			local lost = ask and G.ExpectedDepositLoss(merchant, n, G.SellThrough(sold, n), cut > 0.05) or 0
			local w = C.Worth({ ask = ask, sold = sold, cut = math.floor(cut * 10000 + 0.5), lost = lost, vendor = merchant, yield = n })
			if w.revenue and w.revenue > 0 then
				found[#found + 1] = { i = id, name = C.ToolName(id), n = n, auction = w.auction, merchant = w.merchant, best = w.revenue }
			end
		end
	end
	if #found == 0 then return nil end
	table.sort(found, function(a, b)
		if a.best ~= b.best then return a.best > b.best end
		return a.i < b.i
	end)
	gap = math.max(0, num(gap))
	local out = { lines = {}, total = 0 }
	for _, x in ipairs(found) do
		if #out.lines >= L.SELL_LINES or (#out.lines > 0 and out.total >= gap) then break end
		out.lines[#out.lines + 1] = x
		out.total = out.total + x.best
	end
	out.covers = out.total >= gap
	return out
end

-- «7 Greater Magic Wand (circa 14s 35c dal mercante, 12s 22c all'asta)»: where
-- it pays more first. One line of L.SellFirst.
function L.SellLineText(x)
	local shown = {}
	if x.auction and x.auction > 0 then shown[1] = string.format(ns.T("%s all'asta", "%s at auction"), ns.Coins(x.auction)) end
	if x.merchant then
		table.insert(shown, x.merchant >= (x.auction or 0) and 1 or #shown + 1, string.format(ns.T("%s dal mercante", "%s from a merchant"), ns.Coins(x.merchant)))
	end
	return string.format("%d %s (%s%s)", x.n, x.name, ns.T("circa ", "about "), table.concat(shown, ", "))
end

-- The lines of L.SellFirst, said one after the other.
function L.SellText(sell)
	local shown = {}
	for _, x in ipairs(type(sell) == "table" and type(sell.lines) == "table" and sell.lines or {}) do shown[#shown + 1] = L.SellLineText(x) end
	if #shown == 0 then return nil end
	if #shown == 1 then return shown[1] end
	return table.concat(shown, ", ", 1, #shown - 1) .. ns.T(" e ", " and ") .. shown[#shown]
end

-- The first step of a path still ahead (a tool to make, or a craft).
function L.NextRow(rows)
	for _, r in ipairs(rows) do
		if r.kind == "t" or r.kind == "c" then return r end
		if r.kind == "r" and r.due then return nil end
	end
	return nil
end

-- The rows of the next step alone: a tool it asks for made first, and the
-- craft stretch. None when a rank is due before it (the trainer first).
-- What is bought by itself covers these: never the whole path to 300 at
-- once.
function L.StepRows(rows)
	local out = {}
	for _, r in ipairs(type(rows) == "table" and rows or {}) do
		if r.kind == "r" and r.due then break end
		if r.kind == "t" then out[#out + 1] = r end
		if r.kind == "c" then
			out[#out + 1] = r
			break
		end
	end
	return out
end

-- «Prossimo: 42 × Pozione di Mana Minore, da 62 a 90»: the path's next
-- step, the one horizon said by default (the rank's cost and the rest of
-- the path to 300 wait for Shift or a hover: L.HorizonLines). A tool:
-- «Prossimo: Verga Runica di Rame, una volta sola». nil without a step.
function L.NextText(row)
	if not row then return nil end
	if row.kind == "t" then
		return string.format(ns.T("Prossimo: %s, una volta sola", "Next: %s, once"), tostring(row.name))
	end
	if row.kind ~= "c" then return nil end
	local name = L.Name(row.step) .. (row.learn and ns.T(" (da imparare)", " (to learn)") or "")
	local span = string.format(ns.T("da %d a %d", "%d to %d"), num(row.from), num(row.to))
	if row.crafts then return string.format(ns.T("Prossimo: %d × %s, %s", "Next: %d × %s, %s"), row.crafts, name, span) end
	return string.format(ns.T("Prossimo: %s, %s", "Next: %s, %s"), name, span)
end

-- The longer horizons, for Shift or a hover: the rest of the rank against
-- the gold («Da 62 a 130 servono circa 2g 26s; hai 8g 50s.») and the rest
-- of the path («Fino a 300: 214 creazioni · circa 5g 21s.»). `memo`: the
-- caller's prices.
function L.HorizonLines(rows, skill, memo)
	local out = {}
	local rank = L.ToNextText(rows, skill, memo)
	if rank then out[#out + 1] = (rank:gsub("^%l", string.upper)) .. "." end
	local crafts, net, steps, lacks = L.Remaining(rows)
	if steps > 0 then
		-- (Where the path gets to: a rank the level does not open yet ends it.)
		local to = 0
		for _, r in ipairs(rows) do if r.kind == "c" then to = math.max(to, num(r.to)) end end
		-- (The rank's line said what it takes to get there: one cost, once.)
		local ahead = rank and L.ToNext(rows, skill, memo)
		out[#out + 1] = ahead and ahead.to >= to and ns.Words(ns.T("Fino a %d: %d creazioni.", "To %d: %d crafts."), to, crafts)
			or ns.Words(ns.T("Fino a %d: %d creazioni · %s.", "To %d: %d crafts · %s."), to, crafts, lacks or net <= 0 and ns.T("si ripaga", "it pays for itself") or string.format(ns.T("circa %s", "about %s"), ns.Coins(math.floor(net + 0.5))))
	end
	return out
end

-- The path of one of the character's professions by its key, where it
-- stands now (the open window's skill when it is that profession).
function L.Current(slug)
	local c = ns.Char and ns.Char()
	if type(c) ~= "table" then return nil end
	for _, p in ipairs(type(c.professions) == "table" and c.professions or {}) do
		if ns.ProfessionSlug(p.name) == slug then
			local skill, max = num(p.rank), num(p.max)
			local open = ns.CraftQueue and ns.CraftQueue.open and ns.OpenProfession()
			if open and ns.ProfessionSlug(open.professionName) == slug and tonumber(open.skillLevel) then
				skill, max = num(open.skillLevel), num(open.maxSkillLevel)
			end
			local path = L.Path(p.name)
			if not path then return nil end
			return path, L.Rows(path, skill, max, slug), skill, max, p.name
		end
	end
	return nil
end

-- Crafts and net cost of what is left of the path, its stretches, and
-- which prices are missing, in words (that cost is then not whole).
function L.Remaining(rows)
	local crafts, net, steps = 0, 0, 0
	for _, r in ipairs(rows) do
		if r.kind == "c" then
			crafts, net, steps = crafts + (r.crafts or 0), net + r.net, steps + 1
		end
	end
	return crafts, net, steps, L.LacksText(rows)
end

-- ------------------------------------------------------------ materials

-- The most to pay for a unit bought for the path: a tenth over its price
-- (and a copper), so a small move of the market does not stop it. Never
-- over three times the usual price of the `item` (Anomaly.lua
-- A.MostToPay).
function L.Ceiling(price, item)
	local max = math.ceil(num(price) * 1.10 - 1e-6) + 1
	local most = item and ns.Anomaly and ns.Anomaly.MostToPay(item)
	return most and math.min(max, most) or max
end

-- Whether an item is bought from a merchant rather than at auction: one
-- sells it (visited, or a trade good they all have: the path's own rule,
-- Planner.lua), for no more than its price at this house (or it has none
-- there). Second value: that price (the one valuation).
function L.FromMerchant(item)
	local G = ns.Guard
	local merchant = ns.Planner and ns.Planner.MerchantPrice and ns.Planner.MerchantPrice(item)
	local value
	if G and G.Ask then value = select(2, G.Ask(item)) end
	return merchant ~= nil and (not value or merchant <= value), value
end

-- What the character holds of an item now, for a path: the app's counts
-- purchases since its export on its own (L.BuyLines), so not those.
local function heldNow(path)
	local P = ns.Planner
	local have = P and P.Have and P.Have()
	local d = have and not path.own and ns.AppData and ns.AppData() or nil
	if not (d and ns.Queue and ns.Queue.BoughtSince) then return have end
	local since = ns.Queue.BoughtSince(ns.AppBasis(d) or ns.Now())
	return function(item) return math.max(0, have(item) - num(since[item])) end
end

-- Units of an essence the path is short of come since it was worked out:
-- the other one of its tier converted, as it says to, or disenchanted. (A
-- path still short of it took all there was: the rest is new.)
function L.Gained(path, id, have)
	have = have or heldNow(path)
	if not have then return 0 end
	local counted = 0
	for _, s in ipairs(type(path.steps) == "table" and path.steps or {}) do
		for _, m in ipairs(type(s.m) == "table" and s.m or {}) do
			if m[1] == id then counted = counted + num(m[3]) end
		end
	end
	return math.max(0, have(id) - counted)
end

-- The other essence of a tier held, for the one a path is short of: three
-- lesser combine into a greater, a greater splits into three lesser (a
-- right click). `need`: { [itemID] = units short }. Those the path uses as
-- they are stay whole, and so do those worth clearly more sold than what
-- they would replace costs, unless the line would buy more of the same to
-- convert (D.EssenceHeld, the app's rule too).
-- { [itemID short] = { i (the essence held), n (its units to convert),
-- made (the units it gives), short (those it covers) } }. `net`: `need` is
-- already less all that is held (the next step's, stepNeed below).
function L.FromHeld(path, need, net)
	local D, G = ns.Disenchant, ns.Guard
	local out = {}
	if not (D and D.EssencePair) then return out end
	local have
	for id, n in pairs(need) do
		local other, greater = D.EssencePair(id)
		have = have or (other and (net and ns.Planner and ns.Planner.Have and ns.Planner.Have() or heldNow(path)))
		n = other and have and num(n) - (net and 0 or L.Gained(path, id, have)) or 0
		if n > 0 then
			local spare = have(other)
			for _, s in ipairs(spare > 0 and type(path.steps) == "table" and path.steps or {}) do
				for _, m in ipairs(type(s.m) == "table" and s.m or {}) do
					if m[1] == other then spare = spare - num(m[2]) end
				end
			end
			if spare > 0 then
				-- (The units left over by a split are sold as they are.)
				local units, made, covers = D.EssenceHeld(n, greater, spare, D.UnitAsIs(other), G and G.Ask and select(2, G.Ask(id)) or nil, D.UnitAsIs(id), function()
					local S, price = ns.Sets, G and G.Ask and G.Ask(id)
					return S and S.ConvertOne and price and S.ConvertOne(id, n, L.Ceiling(price, id)) ~= nil
				end)
				if units then out[id] = { i = other, n = units, made = made, short = covers } end
			end
		end
	end
	return out
end

-- «Dividi 2 Greater Eternal Essence che hai (clic destro): 6 Lesser Eternal
-- Essence»: what L.FromHeld found for one essence, in words.
function L.HeldText(id, h)
	return string.format(h.made > h.n and ns.T("Dividi %d %s che hai (clic destro): %d %s da non comprare.", "Split %d %s you hold (right-click): %d %s you need not buy.")
		or ns.T("Unisci %d %s che hai (clic destro): %d %s da non comprare.", "Combine %d %s you hold (right-click): %d %s you need not buy."),
		h.n, itemName(h.i) or ("#" .. h.i), h.short, itemName(id) or ("#" .. id))
end

-- What the next step's stretch (`row`) lacks right now, into `need`: the
-- materials of the crafts that make it enough as often as `sure` says, less
-- all that is held at this moment. The path's own counts are those of when
-- it was worked out, and share what was held then among all its steps: what
-- was gathered or used since is not in them, and what the next step lacks
-- is bought before what a later one may want. Returns those crafts. Each
-- line keeps `per` (units a craft) and `held` (what the held units of a
-- material made of it stand for among them), for L.WithinGold. `pool`: what
-- the stretches before this one take of what is held ({ [item] = units })
-- and make (`made`), when several are counted in a row (L.GoFurther).
local function stepNeed(row, sure, need, pool)
	local s, have = row.step, ns.Planner and ns.Planner.Have and ns.Planner.Have()
	local planned = num(s.x)
	if not (have and planned > 0 and row.crafts) then return nil end
	local crafts = math.max(row.crafts, num(sure) > 0 and L.SureCrafts(s.y, s.g, row.from, row.to, sure) or 0)
	local scale, whole, used = { [0] = crafts / planned }, { [0] = crafts / planned }, pool.used
	for _, m in ipairs(type(s.m) == "table" and s.m or {}) do
		local id, n = m[1], num(m[2]) * (scale[num(m[8])] or scale[0])
		-- (As if nothing made on the way were held.)
		local full = num(m[2]) * (whole[num(m[8])] or whole[0])
		local left = math.max(0, have(id) + num(pool.made[id]) - num(used[id]))
		local lack = math.max(0, math.ceil(n - 1e-9) - left)
		used[id] = num(used[id]) + math.ceil(n - 1e-9) - lack
		if m[7] == "craft" then
			-- Made on the way: its materials, listed after it, for those to make.
			local made = num(m[2]) - num(m[3])
			scale[id], whole[id] = made > 0 and lack / made or 0, made > 0 and full / made or 0
		elseif n > 0 then
			local e = need[id]
			if not e then
				-- (All held when the path was worked out: where it is bought
				-- was not said then.)
				local vendor, value = m[7] == "vendor", nil
				if num(m[4]) <= 0 or not vendor then
					local merchant, worth = L.FromMerchant(id)
					value = worth
					if num(m[4]) <= 0 then vendor = merchant end
				end
				e = { i = id, n = 0, name = m[9], vendor = vendor, value = value, per = 0, held = have(id) }
				need[id] = e
			end
			e.n, e.per, e.held = e.n + lack, e.per + full / crafts, e.held + full - n
		end
	end
	local out = ns.CraftQueue and ns.CraftQueue.Record and ns.CraftQueue.Record(s.id)
	if type(out) == "table" and num(out.out) > 0 then pool.made[out.out] = num(pool.made[out.out]) + row.crafts * math.max(1, num(out.min)) end
	return crafts
end

-- What the rest of the path still has to buy, by item: at the auction
-- house (with the most to pay for a unit: a tenth over the app's price) and
-- from merchants. An essence is bought only for what the other one of its
-- tier, held, does not give converted (L.FromHeld). With `sure` (0.95), the materials of the crafts that make
-- each stretch enough that often are added to the average ones. Third
-- value: those crafts over the average. `step`: the rows are the next
-- step's alone (L.StepRows): counted from what is held right now
-- (stepNeed); fifth value: its crafts. A number: so many of the rows are, and
-- those after them, of the stretches ahead (L.GoFurther), ask the average.
function L.Shopping(path, rows, sure, step)
	local need, spare, crafts = {}, 0, nil
	local pool = { used = {}, made = {} }
	for k, r in ipairs(rows) do
		local live = step and r.kind == "c" and stepNeed(r, (step == true or k <= step) and sure, need, pool) or nil
		if live then
			crafts, spare = live, spare + live - r.crafts
		elseif r.kind == "c" then
			local extra = 0
			if num(sure) > 0 and r.crafts then
				local n = L.SureCrafts(r.step.y, r.step.g, r.from, r.to, sure)
				if n and n > r.crafts then extra = n - r.crafts end
			end
			spare = spare + extra
			for _, m in ipairs(type(r.step.m) == "table" and r.step.m or {}) do
				local buy = num(m[4])
				-- Every craft over the average takes its full materials.
				local per = num(r.step.x) > 0 and num(m[2]) / num(r.step.x) or 0
				local n = math.ceil(buy * r.share - 1e-9) + math.ceil(extra * per - 1e-9)
				if n > 0 and m[7] ~= "craft" then
					local e = need[m[1]] or { i = m[1], n = 0, name = m[9], vendor = m[7] == "vendor" }
					e.n = e.n + n
					need[m[1]] = e
				end
			end
		elseif r.kind == "t" then
			-- A tool made once: what one craft of its recipe lacks (the
			-- recipe's set, whole); a tool no recipe makes, bought.
			local C = ns.CraftQueue
			local v = r.spell and C and C.Value(r.spell, L.PathMemo())
			local list = v and v.reagents or { { i = r.tool, n = 1, held = 0 } }
			for _, x in ipairs(list) do
				local n = math.max(0, num(x.n) - num(x.held))
				if n > 0 then
					local vendor, value = L.FromMerchant(x.i)
					local e = need[x.i] or { i = x.i, n = 0, name = C.ToolName(x.i), vendor = vendor }
					e.n, e.value = e.n + n, value
					need[x.i] = e
				end
			end
		end
	end
	local short = {}
	for id, e in pairs(need) do
		if not e.vendor then short[id] = e.n end
	end
	local given = L.FromHeld(path, short, crafts ~= nil)
	for id in pairs(short) do
		if ns.Disenchant and ns.Disenchant.EssencePair and ns.Disenchant.EssencePair(id) then
			local e, covers = need[id], given[id] and given[id].short or 0
			e.n = e.n - (crafts and 0 or L.Gained(path, id)) - covers
			if e.held then e.held = e.held + covers end
		end
	end
	-- (What a craft takes of each, held or not: what room it asks in the bags.)
	local uses = {}
	for id, e in pairs(need) do
		if e.per then uses[#uses + 1] = { i = id, per = e.per, held = e.held } end
		if e.n <= 0 then need[id] = nil end
	end
	local unit = {}
	for _, b in ipairs(type(path.buy) == "table" and path.buy or {}) do
		if num(b[2]) > 0 then unit[b[1]] = num(b[4]) / num(b[2]) end
	end
	local auction, vendor = { uses = uses }, {}
	local D, G = ns.Disenchant, ns.Guard
	for id, e in pairs(need) do
		if ns.Never and ns.Never.Is(id) then e.vendor, unit[id], e.value = false, 0, 0 end -- (never bought)
		local price = (unit[id] and unit[id] > 0) and unit[id] or num(e.value)
		-- An essence the path priced as the other one of its tier split or
		-- combined: never under its own price here, for the line stays
		-- this essence where nothing at the house says the other one is
		-- on sale (L.Converted).
		-- (Nor without one, where the app's path counted it given by the
		-- other one held, since sold.)
		if not (ns.Never and ns.Never.Is(id)) and D and D.EssencePair and D.EssencePair(id) and G and G.Ask then
			price = math.max(price, num(select(2, G.Ask(id))))
		end
		if e.vendor then
			vendor[#vendor + 1] = e
		elseif price > 0 then
			e.price, e.max = price, L.Ceiling(price, id)
			auction[#auction + 1] = e
		else
			auction.unknown = true -- (no price known of it)
		end
	end
	local byName = function(a, b) return tostring(a.name) < tostring(b.name) end
	table.sort(auction, byName)
	table.sort(vendor, byName)
	-- The items that teach the recipes still to learn come first: without
	-- them the materials are of no use. One each, unless it is in the bags.
	local recipes, seen = 0, {}
	local learn = {}
	for _, r in ipairs(rows) do
		if r.kind == "c" and r.learn then learn[#learn + 1] = r end
		if r.part then learn[#learn + 1] = r.part end
	end
	-- (Nor one in the bank or in the mail: what was just bought is there.)
	local have = #learn > 0 and ns.Planner and ns.Planner.Have and ns.Planner.Have()
	for _, r in ipairs(learn) do
		local l = r.learn
		if l.item and not seen[l.item] and num(l.have) == 0 and not (have and num(have(l.item)) > 0) and (l.how == "auction" or l.how == "vendor") then
			seen[l.item] = true
			local e = { i = l.item, n = 1, name = l.name or L.Name(r.step), recipe = true, vendor = l.how == "vendor" }
			if l.how == "vendor" then
				table.insert(vendor, 1, e)
			elseif l.cost then
				recipes = recipes + 1
				e.max = L.Ceiling(l.cost, l.item)
				table.insert(auction, recipes, e)
			end
		end
	end
	return auction, vendor, spare, recipes, crafts
end

-- A line of the path to buy at the auction house (`e`: { i, n, max, name
-- }), as it is or, for an essence, as the other essence of its tier when
-- that costs less and is on sale within its own ceiling (Sets.lua
-- S.ConvertOne): { i, n, max, name, recipe, cv = { i (the essence
-- needed), name, way, n, cost, wanted, direct } }. As it is when `left`,
-- the gold there is to spend, pays one unit of it and none of the other.
function L.Converted(e, left)
	local S = ns.Sets
	local cv = not e.recipe and S and S.ConvertOne and S.ConvertOne(e.i, e.n, e.max)
	if not cv then return e end
	left = tonumber(left)
	if left and left < num(cv.max) and left >= num(e.max) then return e end
	local f = num(e.n) > 0 and num(cv.n) / num(e.n) or 0
	return { i = cv.i, n = cv.n, max = cv.max, price = num(cv.cost) / math.max(1, num(cv.n)), name = S.Name(cv.i), per = e.per and e.per * f or nil, held = e.held and e.held * f or nil,
		cv = { i = e.i, name = e.name, way = cv.way, n = cv.n, cost = cv.cost, wanted = cv.wanted, direct = cv.direct } }
end

-- What of a line's purchase by way of the other essence of its tier
-- (`cv`, as L.Converted's) is left in `n` units of the essence bought: a
-- line can buy that essence as it is too (one line for both), and the
-- units already bought or not offered count against those first; the
-- purchase's gold, units wanted and their price as they are pro rata. nil
-- when none of it is left.
function L.ConvertPart(cv, n)
	if not (type(cv) == "table" and num(cv.n) > 0) then return nil end
	local part = math.min(num(cv.n), math.max(0, math.floor(num(n))))
	if part <= 0 then return nil end
	if part == num(cv.n) then return cv end
	local f = part / num(cv.n)
	return { i = cv.i, name = cv.name, way = cv.way, n = part, cost = math.floor(num(cv.cost) * f + 0.5), wanted = math.max(1, math.floor(num(cv.wanted) * f + 0.5)),
		direct = tonumber(cv.direct) and math.floor(cv.direct * f + 0.5) or nil }
end

-- The materials sent to the list over the auction house's search (kept
-- per character).
local function sent()
	local c = ns.Char and ns.Char()
	if type(c) ~= "table" then return nil end
	return c.levelBuy
end

-- Lines of L.Shopping as the list over the search has them, by item: an
-- essence bought as the other one of its tier where that costs less, two
-- lines for one item as one.
local function asLines(auction, left)
	local items = {}
	for _, line in ipairs(auction) do
		local e = L.Converted(line, left)
		local same = items[e.i]
		if same then
			same.n, same.max = same.n + e.n, math.min(same.max, e.max)
			same.per, same.held = same.per and e.per and same.per + e.per, same.held and e.held and same.held + e.held
			same.cv = same.cv or e.cv
		else
			items[e.i] = { n = e.n, max = e.max, name = e.name, recipe = e.recipe or nil, cv = e.cv, per = e.per, held = e.held, price = e.price }
		end
	end
	return items
end

-- Puts what the path's `rows` buy at the auction house on the Buy list
-- (the list over the auction house's search), in the quantities that are
-- enough as often as `L.Sure()` says. Returns how many items went, the merchant ones, the
-- crafts counted over the average, and how many of the items are recipes.
-- `step`: the rows are the next step's alone (L.StepRows), sent by itself:
-- only the profession is kept, and its lines are worked out at each look
-- (L.BuyLines), so they follow the bags, the skill and the market.
function L.SendToBuy(path, slug, rows, step)
	local c = ns.Char and ns.Char()
	if type(c) ~= "table" then return 0, {}, 0, 0 end
	local auction, vendor, spare, recipes = L.Shopping(path, rows, L.Sure(), step)
	if step then
		local last = rows[#rows]
		c.levelBuy = #auction > 0 and { at = ns.Now(), prof = slug, step = last and num(last.to) or 0 } or nil
		return #auction, vendor, spare, recipes
	end
	local sets = ns.Sets and ns.Sets.Compute and ns.Sets.Compute()
	-- What was bought since the quantities were counted is not asked for
	-- again: the app's path counts the stock as of its export's basis (a
	-- purchase since is in no list of the app), the addon's own counts bags,
	-- bank and mail right now (purchases on their way are added there).
	local since = ns.Now()
	local d = ns.AppData and ns.AppData()
	if not path.own and d then since = ns.AppBasis(d) or since end
	-- An own path's prices are those of one house: its lines are for there.
	c.levelBuy = #auction > 0 and { at = since, prof = slug, items = asLines(auction, sets and sets.left), own = path.own or nil, market = path.own and path.market or nil } or nil
	return #auction, vendor, spare, recipes
end

-- Whether what is on the Buy list is the next step's alone, sent by itself
-- (the skill it ended at then), rather than a whole path sent before
-- (0.15.0, from the profession panel).
function L.SentStep()
	local s = sent()
	return type(s) == "table" and tonumber(s.step) or nil
end

function L.ClearBuy()
	local c = ns.Char and ns.Char()
	if type(c) == "table" then c.levelBuy = nil end
end

-- The profession whose materials are on the Buy list now, if any.
function L.Sent()
	local s = sent()
	return type(s) == "table" and s.prof or nil
end

-- The next step of a profession's path as the character stands: { path,
-- slug, rows (all of them), step (L.StepRows), prof }; nil without one.
-- (A path worked out before the profession was opened may name a recipe
-- already known: nothing is bought for it by itself.)
local function stepOf(p)
	local path, slug = L.Path(p.name)
	if not (path and slug and type(path.steps) == "table" and not path.closed) then return nil end
	local rows = L.Rows(path, num(p.rank), num(p.max), slug)
	return { path = path, slug = slug, rows = rows, step = L.StepRows(rows), prof = p.name }
end

-- The recipes of a profession's path still to learn from a trainer that
-- the character has the skill for, in the order the path uses them, each
-- once: { item (what it makes), name, client (its name in this client's
-- language) }.
function L.Lessons(slug)
	local c = ns.Char and ns.Char()
	local out, seen = {}, {}
	for _, p in ipairs(type(c) == "table" and type(c.professions) == "table" and c.professions or {}) do
		local s = ns.ProfessionSlug(p.name) == slug and stepOf(p) or nil
		local function add(r)
			local l, x = r.learn, r.step
			if not (l and x and (l.how == "trainer" or l.how == "trainer_estimated")) or l.item or seen[num(x.id)] then return end
			seen[num(x.id)] = true
			out[#out + 1] = { item = num(x.p) > 0 and num(x.p) or nil, name = tostring(x.n or ""), client = L.Name(x) }
		end
		for _, r in ipairs(s and s.rows or {}) do
			if r.part then add(r.part) end
			if r.kind == "c" then add(r) end
		end
	end
	return out
end

-- The character's professions; while one is followed (Follow.lua), that one
-- alone: what is bought to level is bought for it.
local function professions()
	local c = ns.Char and ns.Char()
	local list = type(c) == "table" and type(c.professions) == "table" and c.professions or {}
	local F = ns.Follow
	if not (F and F.IsPath()) then return list end
	local out = {}
	for _, p in ipairs(list) do if F.IsPath(ns.ProfessionSlug(p.name)) then out[#out + 1] = p end end
	return out
end
-- The gold a path's step may spend: what the plan's shopping leaves; all
-- there is, less the reserve, for a profession the player follows.
local function pathGold(sets)
	if not sets then return GetMoney and num(GetMoney()) or 0 end
	return num(ns.Follow and ns.Follow.IsPath() and sets.spendable or sets.left)
end

-- The recipes first: without them the materials are of no use.
local function inOrder(out)
	table.sort(out, function(a, b)
		if (a.recipe == true) ~= (b.recipe == true) then return a.recipe == true end
		return tostring(a.name) < tostring(b.name)
	end)
	return out
end

-- A step's lines (`s`: stepOf's), as the list over the search has them,
-- counted now; with `crafts` (those they are for), `vendor` (what is
-- bought from a merchant) and `unpriced` (what no price is known of: left
-- out of the lines).
function L.StepLines(s)
	local auction, vendor, _, _, crafts = L.Shopping(s.path, s.step, L.Sure(), true)
	local out = {}
	local sets = #auction > 0 and ns.Sets and ns.Sets.Current and ns.Sets.Current() or nil
	out.unpriced = {}
	for id, e in pairs(asLines(auction, sets and pathGold(sets))) do
		e.i = id
		local list = num(e.max) > 0 and out or out.unpriced
		list[#list + 1] = e
	end
	out.crafts, out.vendor, out.uses = crafts, vendor, auction.uses
	return inOrder(out)
end

-- For the Buy list: the lines to buy. The next step's are worked out now
-- (L.StepLines); a whole path's are those sent, less what was bought since
-- (`bought`: units by item since a time, from the purchase log).
-- `matches`: whether the app's lists are for the house the player is at;
-- the lines of the app's path are for that house, those of the addon's own
-- path for the house whose prices it was worked out at.
function L.BuyLines(boughtSince, matches)
	local s = sent()
	if type(s) ~= "table" then return {} end
	local here = ns.Scan and ns.Scan.Market and ns.Scan.Market()
	if tonumber(s.step) then
		for _, p in ipairs(professions()) do
			local st = ns.ProfessionSlug(p.name) == s.prof and stepOf(p)
			if st then
				if st.path.own then
					if st.path.market and here and st.path.market ~= here then return {} end
				elseif matches == false then
					return {}
				end
				return L.StepLines(st)
			end
		end
		return {}
	end
	if type(s.items) ~= "table" then return {} end
	if s.own then
		if s.market and here and s.market ~= here then return {} end
	elseif matches == false then
		return {}
	end
	local bought = boughtSince and boughtSince(num(s.at)) or {}
	local out = {}
	for id, e in pairs(s.items) do
		local need = num(e.n) - num(bought[id])
		if need > 0 and num(e.max) > 0 then
			-- An essence bought as the other one of its tier: what is left
			-- of it (L.ConvertPart).
			out[#out + 1] = { i = id, n = need, max = num(e.max), name = e.name, recipe = e.recipe or nil, cv = L.ConvertPart(e.cv, need) }
		end
	end
	return inOrder(out)
end

-- What `k` crafts of a step lack of one of its lines.
local function unitsFor(e, k)
	return math.max(0, math.ceil(num(e.per) * k - num(e.held) - 1e-9))
end

-- What the materials `k` crafts of a step lack cost at the most to pay for
-- each, a merchant's too.
local function costOf(lines, k)
	local sum = 0
	for _, e in ipairs(lines) do if e.per then sum = sum + unitsFor(e, k) * num(e.max) end end
	for _, e in ipairs(lines.vendor or {}) do
		if e.per then sum = sum + unitsFor(e, k) * num(ns.Planner and ns.Planner.MerchantPrice and ns.Planner.MerchantPrice(e.i) or e.value) end
	end
	return sum
end

-- How many of a step's crafts (`lines`: L.StepLines) the gold `left` pays,
-- those the bags already allow among them: the materials of all of them
-- together, a merchant's too, never one of them for all and none of the
-- rest.
local function paidCrafts(lines, left)
	local function cost(k) return costOf(lines, k) end
	local low, high = 0, num(lines.crafts)
	if cost(high) <= left then return high end
	while high - low > 1 do
		local mid = math.floor((low + high) / 2)
		if cost(mid) <= left then low = mid else high = mid end
	end
	return low, cost
end

-- The same lines, for gold that does not pay them all at their most: an
-- essence bought as the other one of its tier may cost up to what that one
-- would, often far over its price, and counted at that the gold seems to
-- pay half of what it does (the rest would be another trip). Its most comes
-- down to what every other material's is, a tenth over the price. nil
-- without one.
local function nearPrice(lines)
	local out
	for k, e in ipairs(lines) do
		local most = e.cv and num(e.price) > 0 and L.Ceiling(e.price, e.i) or nil
		if most and most < num(e.max) then
			if not out then
				out = { crafts = lines.crafts, vendor = lines.vendor }
				for j, x in ipairs(lines) do out[j] = x end
			end
			local copy = {}
			for key, v in pairs(e) do copy[key] = v end
			copy.max, out[k] = most, copy
		end
	end
	return out
end

-- A step's lines within the gold there is to spend (`left`): the recipe
-- and the tool first, then as many whole crafts as the rest pays. Second
-- value: what to say when that is fewer than the step takes; third, the
-- gold missing for its recipe. A list with no count of crafts (a whole
-- path's) comes back as it is.
function L.WithinGold(lines, left)
	if not lines.crafts then return lines end
	local out = { crafts = lines.crafts, vendor = lines.vendor }
	for _, e in ipairs(lines) do
		if not e.per then
			local n = math.min(num(e.n), math.floor(math.max(0, left) / math.max(1, num(e.max))))
			-- Without its recipe the step's materials are of no use.
			if e.recipe and n < num(e.n) then
				return { crafts = 0, vendor = {} }, string.format(ns.T("Prima la ricetta: %s costa fino a %s, puoi spenderne %s.", "The recipe first: %s costs up to %s, you can spend %s."), ns.Plain(e.name or ""), ns.Coins(num(e.max)), ns.Coins(math.max(0, left))),
					num(e.max) - math.max(0, left)
			end
			if n > 0 then
				left = left - n * num(e.max)
				out[#out + 1] = e
			end
		end
	end
	local k, cost = paidCrafts(lines, left)
	if k >= lines.crafts then return lines end
	local near = nearPrice(lines)
	if near then
		lines = near
		k, cost = paidCrafts(lines, left)
		if k >= lines.crafts then return lines end
	end
	out.crafts = k
	if k == 0 then
		-- One craft is paid at today's prices but not at the most to pay
		-- for each: that most comes down to what there is.
		local one = cost(1)
		local f = one > 0 and left / one or 0
		for _, e in ipairs(lines) do
			if e.per and unitsFor(e, 1) > 0 and math.floor(num(e.max) * f) < num(e.price) then return out end
		end
		for _, e in ipairs(lines) do
			local n = e.per and unitsFor(e, 1) or 0
			if n > 0 then out[#out + 1] = { i = e.i, n = n, max = math.floor(e.max * f), name = e.name, cv = L.ConvertPart(e.cv, n), per = e.per, held = e.held } end
		end
		out.crafts = #out > 0 and 1 or 0
	else
		for _, e in ipairs(lines) do
			local n = e.per and math.min(num(e.n), unitsFor(e, k)) or 0
			if n > 0 then out[#out + 1] = { i = e.i, n = n, max = e.max, name = e.name, cv = L.ConvertPart(e.cv, n), per = e.per, held = e.held } end
		end
	end
	return inOrder(out), out.crafts > 0 and ns.Words(ns.T("Il tuo oro paga i materiali di %d creazioni su %d: compra questi, il resto dopo.", "Your gold pays the materials of %d of the %d crafts: buy these, the rest later."), out.crafts, lines.crafts) or nil
end

-- How many of a step's crafts what is held makes of what the auction house
-- sells (`lines`: the step's): 0 with a recipe or a tool still to buy, or
-- with nothing to buy there.
L.TOP_UP = 0.25
local function heldCrafts(lines)
	local k
	for _, e in ipairs(lines) do
		if not e.per then return 0 end
		if e.per > 0 then k = math.min(k or math.huge, math.floor(num(e.held) / e.per + 1e-9)) end
	end
	return k or 0
end

-- A trip to the auction house while a profession is followed (Follow.lua):
-- once the stretch of now is paid whole, the ones after it too, so that one
-- trip serves several. Never the player's gold: what is bought ahead stops
-- at half of what there was when the auction house opened (L.AHEAD; past
-- it, at a tenth of what there is: a few silver more are not worth a trip;
-- the stretch of now may go down to the reserve), fees and lessons on the
-- way counted, at what the free slots of the bags hold (what the longest of
-- them makes has its own, L.ROOM at least), and at what is not known yet (a price, a recipe no trainer
-- was seen to teach, a rank the character's level does not allow). Whole
-- stretches only, and no further than L.SPAN points past the one of now:
-- prices move, the path goes another way, and what was bought for the old one
-- is left over (on prices moved by a tenth every 25 points, half the trips of
-- buying a stretch at a time; all that the gold and the bags allow saves a
-- few more trips and costs a tenth more).
L.AHEAD, L.AHEAD_LITTLE, L.SPAN, L.ROOM = 0.5, 0.1, 25, 4
-- The visit to the auction house under way: the gold it began with, and
-- the skill its list goes to (`to`: a list bought in full does not go to
-- further stretches with the gold it saved; the stretch of now, when the gold
-- paid only a part of it, may be completed).
L.visit = nil
ns.On("AUCTION_HOUSE_SHOW", function() L.visit = { money = GetMoney and num(GetMoney()) or 0 } end)
ns.On("AUCTION_HOUSE_CLOSED", function() L.visit = nil end)

-- The gold there is for the stretches after the one of now, which takes
-- `now`; second value: what is left to spend once it is paid.
local function aheadGold(now)
	local spendable, _, money, base = ns.Sets.Budget()
	local began = math.max(num(base), money, num(L.visit and L.visit.money))
	-- (That tenth, of what there was: it does not shrink as the list is bought.)
	return math.min(spendable - now, math.max(money - math.ceil(began * L.AHEAD) - now, math.floor(math.max(money, num(L.visit and L.visit.money)) * L.AHEAD_LITTLE))), spendable - now
end

-- The stretches after the step's, in order: { rows (the tool to make first
-- among them), to (the skill each ends at), fee (what ranks and lessons up
-- to there cost) }.
local function stretches(s)
	local out, rows, past, fee = {}, {}, false, 0
	local last = s.step[#s.step]
	if not (last and last.kind == "c") then return out end
	local cap = ns.Trainer and ns.Trainer.Cap and ns.Trainer.Cap(s.slug) or 0
	for _, r in ipairs(s.rows) do
		if past then
			if r.kind == "r" then
				if ns.Planner.StopRank(s.slug, cap) then break end
				cap, fee = num(r.step.b), fee + num(r.step.fee)
			elseif r.kind == "t" then
				rows[#rows + 1] = r
			elseif r.kind == "c" then
				local l = r.learn
				if r.np or not r.crafts or num(r.step.x) <= 0 then break end
				if l and num(l.have) == 0 then
					if not l.cost or not (l.how == "trainer" or l.how == "vendor" or l.how == "auction") then break end
					if l.how ~= "auction" then fee = fee + l.cost end
				end
				rows[#rows + 1] = r
				out[#out + 1] = { rows = rows, to = r.to, fee = fee }
				rows = {}
			end
		elseif r == last then
			past = true
		end
	end
	return out
end

-- How many units of a line are to be had at the auction house, as far as it
-- is known (Sets.lua S.Supply). An essence bought as the other one of its tier
-- was counted on what is on sale of that one.
local function onSale(item, e)
	return not e.cv and ns.Sets and ns.Sets.Supply and ns.Sets.Supply(item, num(e.max)) or math.huge
end

local function slotsOf(lines)
	local V, n = ns.Vendor, 0
	for _, e in ipairs(lines) do n = n + math.ceil(num(e.n) / math.max(1, V and V.StackOf and num(V.StackOf(e.i)) or 1)) end
	return n
end

-- The slots what these rows make needs, the one that takes the most: a bag or a
-- cloak takes one each.
local function productSlots(rows)
	local V, C, most = ns.Vendor, ns.CraftQueue, 0
	for _, r in ipairs(rows) do
		local out = r.kind == "c" and C and C.Record and C.Record(r.step.id)
		if type(out) == "table" and num(out.out) > 0 then
			most = math.max(most, math.ceil(num(r.crafts) * math.max(1, num(out.min)) / math.max(1, V and V.StackOf and num(V.StackOf(out.out)) or 1)))
		end
	end
	return most
end

-- How many of a step's crafts (`uses`: what one takes of each material) the
-- bags have room for, in the free slots and in those these materials take
-- already (the same answer before the mail is collected and after): the
-- materials, or what they make once used, whichever takes more, beside
-- L.ROOM slots. With few free, up to ten of them (L.LEAST), all but one: what
-- is made goes there. At least one craft: with the bags full something else
-- is to go first (Session.lua S.MakeRoom). `most` when all of them fit.
-- (What the game has not said the stack of: twenty for a material, and
-- nothing counted for what is made.)
L.LEAST = 10
local function roomFor(uses, rows, most)
	local V, have, C = ns.Vendor, ns.Planner and ns.Planner.Have and ns.Planner.Have(), ns.CraftQueue
	local free = V and V.FreeSlots and V.FreeSlots()
	if not (free and have and uses and most > 0) then return most end
	local count = C_Item and C_Item.GetItemCount
	local function stacks(id, n) return math.ceil(n / (V.StackKnown(id) or 20) - 1e-9) end
	local inBags, mine = {}, 0
	for _, e in ipairs(uses) do
		inBags[e] = count and num(count(e.i, false)) or 0
		mine = mine + stacks(e.i, inBags[e])
	end
	free = math.max(mine, math.min(L.LEAST, mine + free - 1), mine + free - L.ROOM)
	local row = rows[#rows]
	local out = row and row.kind == "c" and C and C.Record and C.Record(row.step.id)
	out = type(out) == "table" and num(out.out) > 0 and V.StackKnown(out.out) and out or nil
	local function slots(k)
		local before, after = 0, out and stacks(out.out, k * math.max(1, num(out.min))) or 0
		for _, e in ipairs(uses) do
			-- (What is held made of it already asks none of it.)
			local n = math.max(0, num(e.per) * k - math.max(0, num(e.held) - have(e.i)))
			before = before + stacks(e.i, math.max(n, inBags[e]))
			after = after + stacks(e.i, math.max(0, inBags[e] - n))
		end
		return math.max(before, after)
	end
	-- (From the top: fewer crafts leave more of what the bags hold, and may
	-- take more slots.)
	for k = most, 2, -1 do if slots(k) <= free then return k end end
	return 1
end

-- The stretches after the one `buys` pays whole, added to it: its lines and
-- what comes from a merchant are then those of all of them together; `now`
-- how many lines the first asks, `to` the skill they go to, `ahead` how many
-- more stretches.
function L.GoFurther(s, buys)
	local list = ns.Sets and ns.Sets.Budget and ns.Planner and ns.Planner.StopRank and stretches(s) or {}
	-- (A visit for something else, with nothing to buy for the stretch of now,
	-- starts no shopping of its own: what was bought last time is enough.)
	if L.visit and not L.visit.to and #buys.lines == 0 then L.visit.to = s.step[#s.step].to end
	local top = num(s.step[#s.step] and s.step[#s.step].to) + L.SPAN
	if L.visit and L.visit.to then top = math.min(top, L.visit.to) end
	while #list > 0 and list[#list].to > top do list[#list] = nil end
	if #list == 0 then return buys end
	local free = ns.Vendor and ns.Vendor.FreeSlots and ns.Vendor.FreeSlots()
	local function cost(lines, vendor)
		local sum, goods = 0, 0
		for _, e in ipairs(lines) do sum = sum + num(e.n) * num(e.max) end
		for _, e in ipairs(vendor) do goods = goods + num(e.n) * num(ns.Planner.MerchantPrice and ns.Planner.MerchantPrice(e.i) or e.value) end
		return sum, goods
	end
	local now, goods = cost(buys.lines, buys.vendor)
	local room, left = aheadGold(now + goods)
	-- `k` more stretches: what they ask with the first, nil when it is too
	-- much (the gold, the bags, something with no price).
	local function try(k)
		local rows = {}
		for _, r in ipairs(s.step) do rows[#rows + 1] = r end
		for j = 1, k do for _, r in ipairs(list[j].rows) do rows[#rows + 1] = r end end
		local auction, vendor = L.Shopping(s.path, rows, L.Sure(), #s.step)
		if auction.unknown then return nil end
		local lines = {}
		for id, e in pairs(asLines(auction, room)) do
			if num(e.max) <= 0 or onSale(id, e) < num(e.n) then return nil end
			lines[#lines + 1] = { i = id, n = e.n, max = e.max, name = e.name, recipe = e.recipe, cv = e.cv }
		end
		-- (A recipe a merchant sells is learned at its own step.)
		local bought = {}
		for _, e in ipairs(vendor) do if not e.recipe then bought[#bought + 1] = { i = e.i, n = e.n, name = e.name, value = e.value, max = ns.VendorBuyPrice and ns.VendorBuyPrice(e.i) or nil } end end
		local sum, more = cost(lines, bought)
		-- What is ahead is what they ask over the stretch of now, which has
		-- its own gold (L.WithinGold). With nothing of them to buy here, a
		-- merchant's goods need only what there is to spend.
		if sum - now + more - goods + list[k].fee > (sum > now and room or left) then return nil end
		if free and slotsOf(lines) + slotsOf(bought) + math.max(L.ROOM, productSlots(rows)) > free then return nil end
		return { lines = inOrder(lines), vendor = bought }
	end
	-- (What they ask only grows with how many they are.)
	local low, high, best = 0, #list, nil
	while low < high do
		local mid = math.ceil((low + high) / 2)
		local got = try(mid)
		if got then low, best = mid, got else high = mid - 1 end
	end
	if L.visit and not L.visit.to then L.visit.to = low > 0 and list[low].to or s.step[#s.step].to end
	if not best then return buys end
	buys.now, buys.ahead, buys.to = #buys.lines, low, list[low].to
	-- (The stretch's own recipe, sold by a merchant.)
	for k = #buys.vendor, 1, -1 do if buys.vendor[k].recipe then table.insert(best.vendor, 1, buys.vendor[k]) end end
	buys.lines, buys.vendor = best.lines, best.vendor
	return buys
end

-- A step (`s`: stepOf's) as it can be bought with `gold`: { lines (at the
-- auction house), vendor ({ i, n, name, max }), crafts (those they make,
-- what is held among them), wanted (the step's), note (why fewer), missing
-- (the gold its recipe asks over what there is), unpriced
-- (what no price is known of), asks (what those crafts cost that the house
-- and the bags allow: `asked` of them) }: no craft without its price, so nothing is
-- bought for one that cannot be made. `further`: with the stretches after it
-- (L.GoFurther).
function L.StepBuys(s, gold, further)
	local lines = L.StepLines(s)
	local wanted = num(lines.crafts)
	for _, e in ipairs(lines.unpriced) do
		lines.crafts = math.min(num(lines.crafts), num(e.per) > 0 and math.floor(num(e.held) / e.per + 1e-9) or 0)
	end
	-- (Nor more crafts than those the material least on sale makes; none
	-- without the recipe.)
	local lack
	for _, e in ipairs(lines) do
		local there = num(e.n) > 0 and onSale(e.i, e) or math.huge
		if there < num(e.n) and lines.crafts then
			local k = num(e.per) > 0 and math.floor((num(e.held) + there) / e.per + 1e-9) or 0
			if k < lines.crafts then lines.crafts, lack = k, { name = ns.Plain(e.name or ""), n = there } end
		end
	end
	-- (Nor more than the bags have room for: the rest at the next visit.)
	local tight = #lines > 0 and num(lines.crafts) > 0 and roomFor(lines.uses, s.step, lines.crafts) or nil
	if tight and tight < lines.crafts then lines.crafts, lack = tight, nil else tight = nil end
	local out = { lines = {}, vendor = {}, crafts = 0, wanted = wanted, unpriced = lines.unpriced }
	if wanted > 0 and lines.crafts < wanted then
		local kept = { crafts = lines.crafts, vendor = lines.vendor }
		for _, e in ipairs(lines) do
			if e.per then e.n = math.min(num(e.n), unitsFor(e, lines.crafts)) elseif lack and lines.crafts == 0 then e.n = 0 end
			if num(e.n) > 0 then kept[#kept + 1] = e end
		end
		lines = kept
	end
	local paid
	out.asks, out.asked = costOf(lines, num(lines.crafts)), num(lines.crafts)
	paid, out.note, out.missing = L.WithinGold(lines, num(gold))
	out.lines, out.crafts = paid, num(paid.crafts)
	if lack and not out.note then
		out.note = string.format(lack.n > 0 and ns.T("%s: a un prezzo giusto ne vendono solo %d.", "%s: only %d on sale at a fair price.") or ns.T("%s: adesso nessuno lo vende a un prezzo giusto.", "%s: nobody sells it at a fair price right now."), lack.name, lack.n)
	end
	if tight and not out.note then
		out.note = ns.Words(ns.T("Nelle borse stanno i materiali di %d creazioni su %d: compra questi, il resto dopo.", "Your bags have room for the materials of %d of the %d crafts: buy these, the rest later."), tight, wanted)
	end
	-- With the goods of some crafts in the bags already, a few more units
	-- the last coins pay are not one more round of shopping: these crafts
	-- first, when the gold pays what a merchant sells for them. (Nor is the
	-- room they leave as they are made, away from the auction house.)
	local held = out.crafts < wanted and heldCrafts(lines) or 0
	if held > 0 and out.crafts >= held and (out.crafts - held < math.max(1, held * L.TOP_UP) or tight and not L.visit) then
		out.lines, out.crafts, out.note = {}, held, nil
	end
	for _, e in ipairs(lines.vendor or {}) do
		local n = e.per and math.min(num(e.n), unitsFor(e, out.crafts)) or e.recipe and num(e.n) or 0
		if n > 0 then out.vendor[#out.vendor + 1] = { i = e.i, n = n, name = e.name, recipe = e.recipe, max = ns.VendorBuyPrice and ns.VendorBuyPrice(e.i) or nil } end
	end
	if further and wanted > 0 and out.crafts >= wanted and not out.missing then return L.GoFurther(s, out) end
	return out
end

-- What the next steps of the profession followed buy from a merchant (vials,
-- thread, dye), for as many crafts as the gold pays: { i, n, name, prof, max
-- (its price, when known), ready (nothing of the step is left to buy at the
-- auction house) }. With none followed, nothing: nobody asked for it.
function L.MerchantLines()
	local out = {}
	if not (ns.Follow and ns.Follow.IsPath()) then return out end
	local sets
	for _, p in ipairs(professions()) do
		local s = stepOf(p)
		if s and #s.step > 0 then
			sets = sets or ns.Sets and ns.Sets.Current and ns.Sets.Current() or nil
			local buys = L.StepBuys(s, pathGold(sets), ns.Follow and ns.Follow.IsPath() and true or nil)
			for _, e in ipairs(buys.vendor) do
				if not e.recipe then out[#out + 1] = { i = e.i, n = e.n, name = e.name, prof = p.name, max = e.max, ready = (buys.now or #buys.lines) == 0 } end
			end
		end
	end
	return out
end

-- The plan has nothing left to buy or craft, or there is no plan: the path
-- is what is left to do. (So is a profession the player follows.)
function L.PlanDone()
	if ns.Follow and ns.Follow.IsPath() then return true end
	local lists = ns.Lists and ns.Lists() or {}
	local bought = ns.Queue and ns.Queue.Ledger and ns.Queue.Ledger().bought or {}
	for _, l in ipairs(type(lists.shopping) == "table" and lists.shopping or {}) do
		if num(l.n) - num(bought[l.i]) > 0 then return false end
	end
	for _, line in ipairs(type(lists.crafts) == "table" and lists.crafts or {}) do
		if num(line.n) - (ns.CraftQueue and ns.CraftQueue.Done(line.spell) or 0) > 0 then return false end
	end
	return true
end

-- The first profession of this character whose path's next step still has
-- something to buy at the auction house (the skill as the game last
-- reported it): { path, slug, rows (all of them), step (the next step's:
-- L.StepRows), n (lines to buy for it), prof }. The next step only: the
-- shopping made by itself never buys the whole path to 300 at once.
function L.NextShopping()
	for _, p in ipairs(professions()) do
		local s = stepOf(p)
		local auction = s and L.Shopping(s.path, s.step, L.Sure(), true) or {}
		if #auction > 0 then
			s.n = #auction
			return s
		end
	end
	return nil
end

-- The gold against a profession's path (by its key): its next step's
-- capital (L.Capital) and the rest of the rank's cost in words. `sets`:
-- Sets.Compute()'s, when already worked out.
function L.PathCapital(slug, sets)
	if not slug then return nil end
	local path, rows, skill = L.Current(slug)
	if not path then return nil end
	return L.Capital(L.NextRow(rows), path, nil, sets), L.ToNextText(rows, skill)
end

-- Lines of a path left to buy: those sent to the Buy list, else (when the
-- path is what is left) those it would send; none when the gold less the reserve does not pay the next
-- step (second value: what to say instead). Reads only.
function L.ShoppingLeft()
	local lines, slug = {}, nil
	if L.Sent() then lines, slug = L.BuyLines(ns.Queue and ns.Queue.BoughtSince, nil), L.Sent() end
	if #lines == 0 then
		if not L.PlanDone() then return 0 end
		local s = L.NextShopping()
		if not s then return 0 end
		lines, slug = L.StepLines(s), s.slug
	end
	local sets = ns.Sets and ns.Sets.Current and ns.Sets.Current() or nil
	local cap = L.PathCapital(slug, sets)
	if cap and cap.short then return 0, cap.text end
	if not sets then return #lines end
	-- (Nothing to buy here for the crafts the gold pays: a merchant's goods
	-- or the craft itself come next, said by their own steps.)
	local paid, note = L.WithinGold(lines, pathGold(sets))
	return #paid, #paid == 0 and num(paid.crafts) == 0 and note or nil
end

-- At the auction house, when the path is what is left to do: the next
-- step's shopping goes on the Buy list by itself, that of the profession
-- already there while it has something to buy, else of the first that has.
function L.AutoSend()
	local c = ns.Char and ns.Char()
	if type(c) ~= "table" or not L.PlanDone() then return false end
	if L.Sent() and #L.BuyLines(ns.Queue and ns.Queue.BoughtSince, nil) > 0 then
		-- (A whole path the player sent stays as it is.)
		if not L.SentStep() then return false end
		for _, p in ipairs(professions()) do
			local s = ns.ProfessionSlug(p.name) == L.Sent() and stepOf(p)
			if s then return L.SendToBuy(s.path, s.slug, s.step, true) > 0 end
		end
	end
	local s = L.NextShopping()
	if not s then
		if L.SentStep() then L.ClearBuy() end
		return false
	end
	L.SendToBuy(s.path, s.slug, s.step, true)
	return true
end

-- ------------------------------------------------------------- the words

-- A row's tooltip: the app's sentences, then what the game knows now
-- (`path`: the profession's key, to look its trainers' lines up; `whole`:
-- the path the row is of).
function L.Explain(row, _, path, whole)
	local s, lines = row.step, {}
	if row.kind == "t" then
		return L.ToolLines(row)
	end
	if row.kind == "c" and row.learn then
		lines[#lines + 1] = L.LearnText(s, row.learn, path)
		local said = L.SourceText(s.id)
		if said then lines[#lines + 1] = string.format(ns.T("Il gioco dice: %s", "The game says: %s"), said) end
	end
	if row.kind == "c" and row.current and row.from > num(s.a) then
		lines[#lines + 1] = ns.Words(ns.T("Da dove sei (%d): circa %d creazioni fino a %d.", "From where you are (%d): about %d crafts to %d."), row.from, row.crafts or 0, row.to)
		-- The average from here, and what makes it sure.
		local sure = row.crafts and L.SureCrafts(s.y, s.g, row.from, row.to, 0.95)
		if sure and sure > row.crafts then
			lines[#lines + 1] = string.format(ns.T("È una media: per starci 19 volte su 20 contane %d.", "That is an average: to be sure 19 times in 20 count %d."), sure)
		end
	end
	for _, line in ipairs(type(s.t) == "table" and s.t or {}) do lines[#lines + 1] = ns.Plain(tostring(line)) end
	if row.kind == "c" then
		if row.known then
			local ready = ns.CraftQueue and ns.CraftQueue.Craftable and ns.CraftQueue.Craftable(s.id)
			if ready then lines[#lines + 1] = ns.Words(ns.T("Con i materiali nelle borse: %d creazioni.", "With the materials in your bags: %d crafts."), ready) end
		end
		-- An essence it is short of, given by the other one held.
		if type(whole) == "table" then
			local short = {}
			for _, x in ipairs(type(s.m) == "table" and s.m or {}) do
				if num(x[4]) > 0 and x[7] ~= "craft" and x[7] ~= "vendor" then short[x[1]] = (short[x[1]] or 0) + math.ceil(num(x[4]) * num(row.share) - 1e-9) end
			end
			for id, h in pairs(L.FromHeld(whole, short)) do lines[#lines + 1] = L.HeldText(id, h) end
		end
		local m = L.Measured()
		if m then lines[#lines + 1] = m end
	end
	return lines
end

-- The line under the list (`slug`: the profession's key, to look its
-- trainers' lines up).
function L.Status(path, rows, skill, max, slug)
	skill, max = num(skill), num(max)
	local crafts, net, steps, lacks = L.Remaining(rows)
	local head = string.format(ns.T("Abilità %d di %d. ", "Skill %d of %d. "), skill, max)
	local first = rows[1]
	-- No stretch left (at most the next rank, not due yet): why.
	if not first or (steps == 0 and first.kind == "r" and not first.due) then
		if skill >= num(path.target) then return head .. ns.T("Sei arrivato.", "You are there.") end
		if path.stop and path.stop ~= "" then return head .. ns.Plain(tostring(path.stop)) end
		if path.own then return head .. ns.T("Il percorso finisce qui: passa il mouse sul titolo per sapere cosa gli manca.", "The path ends here: hover its title to see what it lacks.") end
		return head .. ns.T("Il percorso dell'app finisce qui: sincronizza per averne uno nuovo.", "The app's path ends here: sync for a new one.")
	end
	if first.kind == "r" and first.due then
		return head .. ns.T("Sei al massimo del rango: ", "At the rank's cap: ") .. tostring(first.step.t and first.step.t[2] or first.step.n)
	end
	local cost = lacks or net <= 0 and ns.T("si ripaga", "it pays for itself") or (ns.T("netto ", "net ") .. ns.Money(math.floor(net + 0.5)))
	-- The step you stand on needs a recipe you do not know: that comes first.
	local learning = first.kind == "c" and first.learn and first.current
	if learning then head = head .. L.LearnText(first.step, first.learn, slug, true) .. " " end
	local text = head .. ns.Words(learning and ns.T("Poi fino a %d: %d %s, circa %d creazioni, %s.", "Then to %d: %d %s, about %d crafts, %s.")
		or ns.T("Fino a %d: %d %s, circa %d creazioni, %s.", "To %d: %d %s, about %d crafts, %s."), num(path.to), steps,
		steps == 1 and ns.T("passo", "step") or ns.T("passi", "steps"), crafts, cost)
	if path.closed then text = text .. " " .. ns.T("Apri la professione una volta: leggo le ricette che conosci e il percorso parte da quelle.", "Open the profession once: I read the recipes you know and the path starts from them.") end
	if path.stop and path.stop ~= "" then text = text .. " " .. ns.Plain(tostring(path.stop)) end
	-- A step the gold cannot pay says so.
	local cap = L.Capital(L.NextRow(rows), path)
	if cap and cap.text then text = text .. " " .. cap.text .. "." end
	return text
end

-- A tool's step, in a few lines: what it is, what it serves, what it costs
-- once.
function L.ToolLines(row)
	local C = ns.CraftQueue
	local lines = { string.format(ns.T("Investimento una tantum: %s, %s.", "A one-time investment: %s, %s."), row.name, row.cost and ns.Coins(row.cost) or ns.T("prezzo sconosciuto", "price unknown")) }
	local uses = C.ToolUses(row.tool)
	if #uses == 1 then
		lines[#lines + 1] = string.format(ns.T("Resta nelle borse e serve per %s.", "It stays in your bags and serves %s."), uses[1])
	elseif #uses > 1 then
		lines[#lines + 1] = string.format(ns.T("Resta nelle borse e serve per %d ricette (%s).", "It stays in your bags and serves %d recipes (%s)."), #uses, table.concat(uses, ", ", 1, math.min(3, #uses)) .. (#uses > 3 and "…" or ""))
	end
	if row.how == "buy" then
		lines[#lines + 1] = ns.T("Nessuna ricetta che conosci lo crea: si compra.", "No recipe you know makes it: it is bought.")
	elseif row.spell and not row.known then
		lines[#lines + 1] = ns.T("La ricetta che lo crea va imparata prima.", "The recipe that makes it is to learn first.")
	end
	lines[#lines + 1] = ns.T("Contato nel costo fino al rango, non nel costo a punto.", "Counted in the cost to the rank, not in the cost a point.")
	return lines
end

-- -------------------------------------------------- your crafts, counted

-- Crafts of the path's recipes that were neither sure nor hopeless: how
-- many gave a point against how many the rule expected. Kept per account.
local function tally()
	if not ns.db then return nil end
	ns.db.skillups = ns.db.skillups or { n = 0, up = 0, exp = 0 }
	return ns.db.skillups
end

-- A craft of `spell` at `before` that left the skill at `after`.
function L.Count(path, spell, before, after)
	local t = tally()
	if not (t and path) then return end
	for _, s in ipairs(path.steps) do
		if s.k == "c" and s.id == spell then
			local p = L.Chance(s.y, s.g, before)
			if p > 0 and p < 1 then
				t.n, t.exp = num(t.n) + 1, num(t.exp) + p
				if after > before then t.up = num(t.up) + 1 end
			end
			return
		end
	end
end

-- What the count says, once there is enough of it.
function L.Measured()
	local t = ns.db and ns.db.skillups
	if type(t) ~= "table" or num(t.n) < 20 then return nil end
	return string.format(ns.T("Le tue creazioni gialle e verdi finora: %d punti su %d; la regola ne prevedeva %.0f.", "Your yellow and green crafts so far: %d points in %d; the rule expected %.0f."), num(t.up), num(t.n), num(t.exp))
end

-- A craft of the open profession ended: a moment later the skill tells
-- whether it gave a point.
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
	if unit ~= "player" or not (ns.CraftQueue and ns.CraftQueue.open and ns.CraftQueue.Skill) then return end
	local info = ns.OpenProfession()
	local path = info and L.Path(info.professionName)
	if not path then return end
	local before = ns.CraftQueue.Skill()
	if not before then return end
	local check = function()
		local after = ns.CraftQueue.Skill()
		if after then L.Count(path, spellID, before, after) end
	end
	if C_Timer and C_Timer.After then C_Timer.After(1, check) else check() end
end)
