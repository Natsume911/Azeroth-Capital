-- Azeroth Capital — what profession trainers teach, and at which skill.
--
-- The game's files do not say at which skill a trainer teaches a recipe:
-- the trainer's window does. Each time you open a profession trainer the
-- addon notes every line the window lists (its name, the skill it asks,
-- its price, the item it makes; the rank it offers with its price). The
-- path to 300 then uses the real skill and price instead of an estimate:
-- the addon's own path at once, the profession window's lines too, the
-- desktop app's at its next export.
--
-- While a profession is followed to 300 (Follow.lua), a small panel beside
-- the trainer's window names the recipes of its path that can be learned
-- now, with what they cost together, and one button learns them all; the
-- profession's next rank too, when the path waits for it. (To take up a new
-- profession stays with the game's own button and its question.)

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
-- change: each time it is read, with nothing said (the path uses it).
-- ---------------------------------------------------------------- learn

-- Whether the trainer's window is on screen.
function T.Here() return T.open == true end

-- What the open window teaches of the path followed, now: { { index, name,
-- cost } }, and what it costs; only what the gold over the reserve pays, and
-- after the first none that takes the gold of the materials its step still
-- asks. With none within it, the first alone, which the next step waits for,
-- out of the reserve: the third value is then the gold left, said before the
-- click.
function T.Lessons()
	local F, L = ns.Follow, ns.Leveling
	local slug = T.open and F and F.IsPath() and F.Slug and F.Slug() or nil
	if not (slug and L and L.Lessons and GetNumTrainerServices and GetTrainerServiceInfo and type(BuyTrainerService) == "function") then return {}, 0 end
	if IsTradeskillTrainer and not IsTradeskillTrainer() then return {}, 0 end
	local rank = GetTrainerServiceStepIndex and tonumber((GetTrainerServiceStepIndex())) or nil
	local byItem, byName, up = {}, {}, nil
	local path = F.PathState and F.PathState()
	if rank and path and path.rank then
		local name, kind = GetTrainerServiceInfo(rank)
		local cost, new = 0, false
		if GetTrainerServiceCost then cost, new = GetTrainerServiceCost(rank) end
		local skillName = GetTrainerServiceSkillReq and GetTrainerServiceSkillReq(rank)
		if kind == "available" and type(name) == "string" and not new and ns.ProfessionSlug(skillName) == slug then
			up = { index = rank, name = name, cost = math.max(0, tonumber(cost) or 0) }
		end
	end
	for i = 1, math.min(tonumber(GetNumTrainerServices()) or 0, MAX_LINES) do
		local name, kind = GetTrainerServiceInfo(i)
		if i ~= rank and kind == "available" and type(name) == "string" then
			local link = GetTrainerServiceItemLink and GetTrainerServiceItemLink(i)
			local item = type(link) == "string" and tonumber(link:match("item:(%d+)")) or nil
			local line = { index = i, name = name, cost = math.max(0, GetTrainerServiceCost and tonumber((GetTrainerServiceCost(i))) or 0) }
			byName[name] = line
			-- (Two recipes of one product: told apart by the name.)
			if item then byItem[item] = byItem[item] == nil and line or false end
		end
	end
	local out, total, used, first = {}, 0, {}, nil
	local money = GetMoney and GetMoney() or 0
	local spend = ns.Sets and ns.Sets.Budget() or 0
	local st = F.State()
	local asks = st and tonumber(st.asks or st.set and st.set.cost) or 0
	-- (The rank first: the path goes no further without it.)
	if up and up.cost > money then return {}, 0 end
	if up and up.cost > spend then return { up }, up.cost, money - up.cost end
	if up then out[1], total, used[up.index] = up, up.cost, true end
	for _, x in ipairs(L.Lessons(slug)) do
		local line = byName[x.client] or byName[x.name] or x.item and byItem[x.item] or nil
		first = first or line
		if line and not used[line.index] and total + line.cost <= spend - (#out > 0 and asks or 0) then
			used[line.index] = true
			out[#out + 1], total = line, total + line.cost
		end
	end
	if #out == 0 and first and first.cost <= money then return { first }, first.cost, money - first.cost end
	return out, total
end

-- Learns them, from the player's click. Returns how many were asked.
function T.LearnAll()
	local list = T.Lessons()
	-- (From the last of the window: one learned moves none still to ask.)
	table.sort(list, function(a, b) return a.index > b.index end)
	for _, x in ipairs(list) do BuyTrainerService(x.index) end
	if #list > 0 then ns.Trail.Add(string.format("learns %d recipes of the path", #list)) end
	return #list
end

function T.Refresh()
	local E = ns.Errands
	local list, total, over = T.Lessons()
	if #list == 0 then
		if T.frame then E.ShowPanel(T.frame, "trainer", false) end
		return
	end
	T.frame = T.frame or E.Panel("AzerothCapitalTrainerPanel", ns.T("Ricette del percorso", "The path's recipes"), T.LearnAll, "trainer")
	E.ShowPanel(T.frame, "trainer", true)
	local lines = {}
	for k, x in ipairs(list) do if k <= 6 then lines[k] = string.format("%s · %s", ns.Plain(x.name), ns.Coins(x.cost)) end end
	if #list > 6 then lines[6] = string.format(ns.T("altre %d ricette", "%d more recipes"), #list - 5) end
	E.SetLines(T.frame, lines)
	T.frame.status:SetText(over and E.FromReserve(over) or "")
	T.frame.button:SetText(#list == 1 and string.format(ns.T("Impara (%s)", "Learn (%s)"), ns.Money(total)) or string.format(ns.T("Impara tutte e %d (%s)", "Learn all %d (%s)"), #list, ns.Money(total)))
end

local function opened()
	T.Read()
	T.Refresh()
end
-- The step followed has its button here alone: the bar says it at once.
local function moved(here)
	T.open = here
	ns.HeldMoved()
	local U = ns.Hud
	if U and U.Both and ns.Follow and ns.Follow.Get() and ns.Debounce then ns.Debounce("hud", 0.1, U.Both) end
end
ns.On("TRAINER_SHOW", function()
	moved(true)
	ns.Safe(opened)
end)
ns.On("TRAINER_UPDATE", function() ns.Safe(opened) end)
ns.On("TRAINER_CLOSED", function()
	moved(false)
	if T.frame then T.frame:Hide() end
end)
