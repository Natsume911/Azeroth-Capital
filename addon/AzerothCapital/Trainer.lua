-- Azeroth Capital — what profession trainers teach, and at which skill.
--
-- The game's files do not say at which skill a trainer teaches a recipe:
-- the trainer's window does. Each time you open a profession trainer the
-- addon notes every line the window lists (its name, the skill it asks,
-- its price, the item it makes; the rank it offers with its price). The
-- path to 300 then uses the real skill and price instead of an estimate:
-- the addon's own path at once, the profession window's lines too, the
-- desktop app's at its next export. Read-only: nothing is learned or
-- bought here.

local _, ns = ...
local T = {}
ns.Trainer = T

local MAX_LINES = 600

local function store(slug)
	if not ns.db then return nil end
	ns.db.trainers = type(ns.db.trainers) == "table" and ns.db.trainers or {}
	local t = ns.db.trainers[slug]
	if type(t) ~= "table" or type(t.lines) ~= "table" then
		t = { at = 0, lines = {} }
		ns.db.trainers[slug] = t
	end
	return t
end

local function count(lines)
	local n = 0
	for _ in pairs(lines) do n = n + 1 end
	return n
end

-- Reads the open trainer's window. Returns the lines read and how many of
-- them are new or changed, by profession: { [slug] = { read, changed } }.
function T.Read()
	local out = {}
	if not (ns.db and GetNumTrainerServices and GetTrainerServiceInfo and GetTrainerServiceSkillReq and ns.ProfessionSlug) then return out end
	if IsTradeskillTrainer and not IsTradeskillTrainer() then return out end
	local now = ns.Now()
	-- The rank the window offers (the profession's next one) has a line of
	-- its own: noted with the cap it lifts, the character's cap now.
	local stepIndex = GetTrainerServiceStepIndex and tonumber((GetTrainerServiceStepIndex())) or nil
	for i = 1, math.min(tonumber(GetNumTrainerServices()) or 0, MAX_LINES) do
		local name, kind, _, level = GetTrainerServiceInfo(i)
		local skillName, rank = GetTrainerServiceSkillReq(i)
		local slug = type(skillName) == "string" and ns.ProfessionSlug(skillName) or nil
		if type(name) == "string" and name ~= "" and kind ~= "header" and slug then
			local t = store(slug)
			local link = GetTrainerServiceItemLink and GetTrainerServiceItemLink(i)
			local item = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
			local cost = GetTrainerServiceCost and tonumber((GetTrainerServiceCost(i))) or nil
			local line = {
				s = math.max(0, math.floor(tonumber(rank) or 0)),
				c = (cost and cost >= 0) and math.floor(cost) or nil,
				i = item,
				lv = (tonumber(level) or 0) > 0 and math.floor(tonumber(level)) or nil,
				t = now,
			}
			if i == stepIndex and not item then line.rk = T.Cap(slug) end
			local old = t.lines[name]
			local o = out[slug] or { read = 0, changed = 0, name = skillName }
			out[slug] = o
			o.read = o.read + 1
			if item and line.s > (o.reach or 0) then o.reach = line.s end
			if not old or old.s ~= line.s or old.c ~= line.c or old.i ~= line.i then o.changed = o.changed + 1 end
			if old or count(t.lines) < MAX_LINES then
				t.lines[name] = line
				t.at = now
			end
		end
	end
	-- How far the windows this character opened go, by profession: the
	-- highest skill asked by a line that names its item. A window lists what
	-- the character does not know yet, so it speaks for this character only.
	local c = ns.Char and ns.Char()
	if type(c) == "table" then
		for slug, o in pairs(out) do
			if o.reach then
				c.trainers = type(c.trainers) == "table" and c.trainers or {}
				local prev = type(c.trainers[slug]) == "table" and tonumber(c.trainers[slug].r) or 0
				c.trainers[slug] = { r = math.max(prev, o.reach), t = now }
			end
		end
	end
	return out
end

-- What a trainer's window said about a recipe: by the item it makes, else
-- by its name. Returns the skill asked and the price, or nil.
function T.Fact(slug, itemID, name)
	local t = ns.db and type(ns.db.trainers) == "table" and ns.db.trainers[slug]
	if type(t) ~= "table" or type(t.lines) ~= "table" then return nil end
	if itemID and itemID > 0 then
		local found, twice
		for _, l in pairs(t.lines) do
			if l.i == itemID then
				if found then twice = true end
				found = l
			end
		end
		if found and not twice then return tonumber(found.s), tonumber(found.c) end
	end
	local l = name and t.lines[name]
	if type(l) == "table" then return tonumber(l.s), tonumber(l.c) end
	return nil
end

-- The character's cap in a profession now (0 when it has none).
function T.Cap(slug)
	local c = ns.Char and ns.Char()
	for _, p in ipairs(type(c) == "table" and type(c.professions) == "table" and c.professions or {}) do
		if type(p) == "table" and ns.ProfessionSlug(p.name) == slug then return tonumber(p.max) or 0 end
	end
	return 0
end

-- What a trainer's window asked for a rank ({ key, cap, level, from }; its
-- line names no item): the line the window offered as its rank when the
-- character's cap was `before`, else a line that asks the rank's
-- character level (from level 10: the first rank asks little), or its
-- skill when no recipe the profession window listed has that name. nil
-- when no window said.
function T.RankFee(slug, rank, before)
	local t = ns.db and type(ns.db.trainers) == "table" and ns.db.trainers[slug]
	if type(t) ~= "table" or type(t.lines) ~= "table" or type(rank) ~= "table" then return nil end
	local names = {}
	for _, set in ipairs({ ns.db.schematics or {}, ns.db.unlearned or {}, type(ns.db.effects) == "table" and ns.db.effects or {} }) do
		for _, rec in pairs(set) do
			if type(rec) == "table" and type(rec.name) == "string" then names[rec.name] = true end
		end
	end
	local best, bestAt, how
	for name, l in pairs(t.lines) do
		if type(l) == "table" and not l.i and tonumber(l.c) then
			local fits
			if before and tonumber(l.rk) and tonumber(l.rk) == tonumber(before) then
				fits = 3
			elseif tonumber(rank.level) and tonumber(rank.level) >= 10 and tonumber(l.lv) == tonumber(rank.level) then
				fits = 2
			elseif tonumber(l.s) == tonumber(rank.from) and not names[name] then
				fits = 1
			end
			if fits and (not how or fits > how or (fits == how and (tonumber(l.t) or 0) > bestAt)) then
				best, bestAt, how = tonumber(l.c), tonumber(l.t) or 0, fits
			end
		end
	end
	return best
end

-- For the self-test: lines known by profession.
-- Whether this character opened a trainer's window of the profession that
-- lists what is taught around `skill` (a line asking at most fifteen
-- points less): a recipe of that level it does not list is not that
-- trainer's to teach.
function T.Seen(slug, skill)
	local c = ns.Char and ns.Char()
	local mine = type(c) == "table" and type(c.trainers) == "table" and c.trainers[slug]
	return type(mine) == "table" and (tonumber(mine.r) or 0) >= (tonumber(skill) or 0) - 15
end

function T.Status()
	local parts = {}
	for slug, t in pairs(ns.db and type(ns.db.trainers) == "table" and ns.db.trainers or {}) do
		if type(t) == "table" and type(t.lines) == "table" then parts[#parts + 1] = string.format("%s %d", slug, count(t.lines)) end
	end
	table.sort(parts)
	return #parts > 0 and table.concat(parts, ", ") or "none read yet"
end

-- The window fills a moment after it opens, and again when its filters
-- change: each time it is read; the player is told once a visit, and only
-- when something new was learned (in the news feed: the trainer's window
-- is what the player looks at).
local told = false
local function read()
	local total, changed, names = 0, 0, {}
	for _, o in pairs(T.Read()) do
		total, changed = total + o.read, changed + o.changed
		-- The profession as the game names it, in the client's language.
		names[#names + 1] = ns.Plain(tostring(o.name))
	end
	if changed > 0 and not told then
		told = true
		table.sort(names)
		ns.Notify("trainer", string.format(ns.T("Istruttore di %s letto: %d righe. Il percorso verso 300 ne tiene già conto.", "%s trainer read: %d lines. The path to 300 already uses them."),
			table.concat(names, ", "), total), { action = "production" })
	end
end

ns.On("TRAINER_SHOW", function() told = false ns.Safe(read) end)
ns.On("TRAINER_UPDATE", function() ns.Safe(read) end)
