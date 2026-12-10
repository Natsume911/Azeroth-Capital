-- The path of a profession to 300 at the prices of your auction house,
-- shown beside the profession window: the steps still ahead of your skill,
-- the crafts each is expected to take from where you stand, the ranks to
-- learn and where, and the materials still to buy (which one click sends to
-- the auction panel's Buy tab).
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

-- The app's key of a profession from its name in the game (either language).
function ns.ProfessionSlug(name)
	if type(name) ~= "string" then return nil end
	local n = name:lower()
	for slug, names in pairs(PROFESSIONS) do
		if n == slug or n == names[1]:lower() or n == names[2]:lower() then return slug end
	end
	return nil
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

-- The path of a profession (by its name in the game) and its key: the
-- app's when it sent one, else the addon's own (`path.own`).
function L.Path(professionName)
	local slug = ns.ProfessionSlug(professionName)
	local lists = ns.Lists and ns.Lists()
	local all = type(lists) == "table" and lists.leveling
	local path = slug and type(all) == "table" and all[slug]
	if type(path) ~= "table" or type(path.steps) ~= "table" then
		local own = slug and ns.Planner and ns.Planner.For and ns.Planner.For(slug, professionName)
		return own or nil, slug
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
	return path, slug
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
	if not name and C_Item and C_Item.RequestLoadItemDataByID then C_Item.RequestLoadItemDataByID(id) end
	return type(name) == "string" and ns.Plain(name) or nil
end

-- How a step's recipe, not known yet, is learned: `how` ("auction",
-- "vendor", "trainer", "trainer_estimated"), the item that teaches it with
-- its name and how many of it the bags hold, the skill it asks, its price.
function L.Learn(step)
	local how = tostring(step.l or "")
	if how == "" or how == "known" then how = "trainer_estimated" end
	local item = num(step.li) > 0 and num(step.li) or nil
	local out = { how = how, item = item, skill = num(step.ls) > 0 and num(step.ls) or nil, cost = num(step.r) > 0 and num(step.r) or nil }
	if item then
		out.name = itemName(item)
		out.have = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(item, false)) or 0
	end
	return out
end

-- What to do about a recipe to learn, in one sentence (`short`: for the
-- status line, which has little room and the recipe's name in a row above).
function L.LearnText(step, learn, slug, short)
	local recipe = L.Name(step)
	local what = learn.name and ("«" .. learn.name .. "»") or ns.T("l'oggetto che insegna " .. recipe, "the item that teaches " .. recipe)
	local price = learn.cost and ns.Money(learn.cost) or nil
	local teaches = short and "." or string.format(ns.T(": insegna %s.", ": it teaches %s."), recipe)
	if learn.item and num(learn.have) > 0 then
		return string.format(ns.T("Hai %s nelle borse: usalo", "%s is in your bags: use it"), what) .. teaches
	elseif learn.how == "auction" then
		return string.format(ns.T("Prima compra %s all'asta%s e usalo", "First buy %s at the auction house%s and use it"), what,
			price and string.format(ns.T(" (circa %s)", " (about %s)"), price) or "") .. teaches
	elseif learn.how == "vendor" then
		return string.format(ns.T("Prima compra %s da un mercante%s e usalo", "First buy %s from a merchant%s and use it"), what,
			price and (" (" .. price .. ")") or "") .. teaches
	elseif learn.how == "trainer" then
		return string.format(ns.T("Prima impara %s dall'istruttore%s%s.", "First learn %s from the trainer%s%s."), recipe,
			learn.skill and string.format(ns.T(", da abilità %d", ", from skill %d"), learn.skill) or "", price and (" (" .. price .. ")") or "")
	end
	-- A guess: say so, and what the trainer's window said when one was read.
	local text = string.format(ns.T("Prima impara %s: dovrebbe insegnarla l'istruttore%s (stima).", "First learn %s: the trainer should teach it%s (an estimate)."), recipe,
		learn.skill and string.format(ns.T(" intorno ad abilità %d", " around skill %d"), learn.skill) or "")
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

-- The steps still ahead of `skill`: a craft step from where you stand
-- (with the crafts it is expected to take from there and its share of the
-- whole step), a rank whose cap is above the one you have.
function L.Rows(path, skill, max)
	local rows = {}
	skill, max = num(skill), num(max)
	for _, s in ipairs(path.steps) do
		if s.k == "r" then
			if num(s.b) > max then
				rows[#rows + 1] = { kind = "r", step = s, due = skill >= num(s.a) }
			end
		elseif num(s.b) > skill then
			local from = math.max(num(s.a), skill)
			local whole = L.Crafts(s.y, s.g, num(s.a), num(s.b))
			local left = L.Crafts(s.y, s.g, from, num(s.b))
			local share = (whole > 0 and whole < math.huge) and math.min(1, left / whole) or 1
			local known = knows(s.id) or s.l == "known"
			rows[#rows + 1] = {
				kind = "c", step = s, from = from, to = num(s.b), share = share, known = known, learn = (not known) and L.Learn(s) or nil,
				crafts = left < math.huge and math.ceil(left - 1e-9) or nil,
				-- What is left of the step's cost, the recipe included while it is to learn.
				net = (num(s.c) - num(s.v)) * share + (known and 0 or num(s.r)),
				current = num(s.a) <= skill,
			}
		end
	end
	return rows
end

-- Crafts and net cost of what is left of the path.
function L.Remaining(rows)
	local crafts, net, steps = 0, 0, 0
	for _, r in ipairs(rows) do
		if r.kind == "c" then
			crafts, net, steps = crafts + (r.crafts or 0), net + r.net, steps + 1
		end
	end
	return crafts, net, steps
end

-- ------------------------------------------------------------ materials

-- What the rest of the path still has to buy, by item: at the auction
-- house (with the most to pay for a unit: a tenth over the app's price) and
-- from merchants. With `sure` (0.95), the materials of the crafts that make
-- each stretch enough that often are added to the average ones. Third
-- value: those crafts over the average.
function L.Shopping(path, rows, sure)
	local need, spare = {}, 0
	for _, r in ipairs(rows) do
		if r.kind == "c" then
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
		end
	end
	local unit = {}
	for _, b in ipairs(type(path.buy) == "table" and path.buy or {}) do
		if num(b[2]) > 0 then unit[b[1]] = num(b[4]) / num(b[2]) end
	end
	local auction, vendor = {}, {}
	for id, e in pairs(need) do
		if e.vendor then
			vendor[#vendor + 1] = e
		elseif unit[id] and unit[id] > 0 then
			e.max = math.ceil(unit[id] * 1.10 - 1e-6) + 1
			auction[#auction + 1] = e
		end
	end
	local byName = function(a, b) return tostring(a.name) < tostring(b.name) end
	table.sort(auction, byName)
	table.sort(vendor, byName)
	-- The items that teach the recipes still to learn come first: without
	-- them the materials are of no use. One each, unless it is in the bags.
	local recipes, seen = 0, {}
	for _, r in ipairs(rows) do
		local l = r.kind == "c" and r.learn
		if l and l.item and not seen[l.item] and num(l.have) == 0 and (l.how == "auction" or l.how == "vendor") then
			seen[l.item] = true
			local e = { i = l.item, n = 1, name = l.name or L.Name(r.step), recipe = true, vendor = l.how == "vendor" }
			if l.how == "vendor" then
				table.insert(vendor, 1, e)
			elseif l.cost then
				recipes = recipes + 1
				e.max = math.ceil(l.cost * 1.10 - 1e-6) + 1
				table.insert(auction, recipes, e)
			end
		end
	end
	return auction, vendor, spare, recipes
end

-- The materials sent to the auction panel (kept per character).
local function sent()
	local c = ns.Char and ns.Char()
	if type(c) ~= "table" then return nil end
	return c.levelBuy
end

-- Sends what the rest of the open profession's path buys at the auction
-- house to the Buy tab, in the quantities that are enough as often as
-- `L.Sure()` says. Returns how many items went, the merchant ones, the
-- crafts counted over the average, and how many of the items are recipes.
function L.SendToBuy(path, slug, rows)
	local c = ns.Char and ns.Char()
	if type(c) ~= "table" then return 0, {}, 0, 0 end
	local auction, vendor, spare, recipes = L.Shopping(path, rows, L.Sure())
	local items = {}
	for _, e in ipairs(auction) do items[e.i] = { n = e.n, max = e.max, name = e.name, recipe = e.recipe or nil } end
	-- What was bought since the quantities were counted is not asked for
	-- again: the app's path counts the stock as of its export's basis (a
	-- purchase since is in no list of the app), the addon's own counts bags,
	-- bank and mail right now (purchases on their way are added there).
	local since = ns.Now()
	local d = ns.AppData and ns.AppData()
	if not path.own and d then since = tonumber(d.basis) or tonumber(d.generated) or since end
	-- An own path's prices are those of one house: its lines are for there.
	c.levelBuy = #auction > 0 and { at = since, prof = slug, items = items, own = path.own or nil, market = path.own and path.market or nil } or nil
	return #auction, vendor, spare, recipes
end

function L.ClearBuy()
	local c = ns.Char and ns.Char()
	if type(c) == "table" then c.levelBuy = nil end
end

-- The profession whose materials are on the Buy tab now, if any.
function L.Sent()
	local s = sent()
	return type(s) == "table" and s.prof or nil
end

-- For the auction panel: the lines to buy, less what was bought since they
-- were sent (`bought`: units by item since a time, from the purchase log).
-- `matches`: whether the app's lists are for the house the player is at;
-- the lines of the app's path are for that house, those of the addon's own
-- path for the house whose prices it was worked out at.
function L.BuyLines(boughtSince, matches)
	local s = sent()
	if type(s) ~= "table" or type(s.items) ~= "table" then return {} end
	if s.own then
		local here = ns.Scan and ns.Scan.Market and ns.Scan.Market()
		if s.market and here and s.market ~= here then return {} end
	elseif matches == false then
		return {}
	end
	local bought = boughtSince and boughtSince(num(s.at)) or {}
	local out = {}
	for id, e in pairs(s.items) do
		local need = num(e.n) - num(bought[id])
		if need > 0 and num(e.max) > 0 then
			out[#out + 1] = { i = id, n = need, max = num(e.max), name = e.name, recipe = e.recipe or nil }
		end
	end
	-- The recipes first: without them the materials are of no use.
	table.sort(out, function(a, b)
		if (a.recipe == true) ~= (b.recipe == true) then return a.recipe == true end
		return tostring(a.name) < tostring(b.name)
	end)
	return out
end

-- Whether the path's shopping goes on the Buy list by itself (per
-- character): on, unless the player took it back by hand.
function L.SetAuto(on)
	local c = ns.Char and ns.Char()
	if type(c) ~= "table" then return end
	if on == false then c.levelAuto = false else c.levelAuto = nil end
end

-- The plan has nothing left to buy or craft, or there is no plan: the path
-- is what is left to do.
function L.PlanDone()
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

-- The first profession of this character whose path still has something
-- to buy at the auction house (the skill as the game last reported it).
function L.NextShopping()
	local c = ns.Char and ns.Char()
	if not (type(c) == "table" and type(c.professions) == "table") then return nil end
	for _, p in ipairs(c.professions) do
		local path, slug = L.Path(p.name)
		if path and slug and type(path.steps) == "table" then
			local rows = L.Rows(path, num(p.rank), num(p.max))
			local auction = L.Shopping(path, rows, L.Sure())
			if #auction > 0 then return { path = path, slug = slug, rows = rows, n = #auction, prof = p.name } end
		end
	end
	return nil
end

-- Lines of a path left to buy: those sent to the Buy list, else (when the
-- path is what is left and the player did not take it back) those it
-- would send. Reads only.
function L.ShoppingLeft()
	if L.Sent() then
		local lines = L.BuyLines(ns.Queue and ns.Queue.BoughtSince, nil)
		if #lines > 0 then return #lines end
	end
	local c = ns.Char and ns.Char()
	if type(c) ~= "table" or c.levelAuto == false or not L.PlanDone() then return 0 end
	local s = L.NextShopping()
	return s and s.n or 0
end

-- At the auction house, when the path is what is left to do: its shopping
-- goes on the Buy list by itself, as the profession panel's Shopping button
-- sends it.
function L.AutoSend()
	local c = ns.Char and ns.Char()
	if type(c) ~= "table" or c.levelAuto == false or not L.PlanDone() then return false end
	if L.Sent() and #L.BuyLines(ns.Queue and ns.Queue.BoughtSince, nil) > 0 then return false end
	local s = L.NextShopping()
	if not s then return false end
	L.SendToBuy(s.path, s.slug, s.rows)
	return true
end

-- ------------------------------------------------------------- the words

local COLOUR = { [0] = "|cffff8040", [1] = "|cffffff00", [2] = "|cff40bf40", [3] = "|cff808080" }

-- A row's two texts.
function L.RowText(row, skill)
	local s = row.step
	if row.kind == "r" then
		-- Where this character learns it: its faction's place, or anyone's.
		local place = ns.Places and ns.Places.ForRank(s.places)
		local where = place and ns.Plain(place.z or "") or ns.T("istruttore", "trainer")
		return string.format("|cffd9b866%s %s|r", row.due and ns.T("Ora:", "Now:") or "▲", tostring(s.n)), where
	end
	local left = string.format("%s%d–%d %s|r", COLOUR[L.Colour(s.y, s.g, math.max(num(skill), row.from))] or "", row.from, row.to, L.Name(s))
	local cost = row.net <= 0 and ("|cff66db80" .. ns.T("si ripaga", "pays for itself") .. "|r") or ns.Money(math.floor(row.net + 0.5))
	local right = string.format("×%s · %s", row.crafts and tostring(row.crafts) or "?", cost)
	-- A recipe you do not know says so before anything else.
	if row.learn then right = "|cffd9b866" .. ns.T("impara", "learn") .. "|r · " .. right end
	return left, right
end

-- A row's tooltip: the app's sentences, then what the game knows now
-- (`path`: the profession's key, to look its trainers' lines up).
function L.Explain(row, skill, path)
	local s, lines = row.step, {}
	if row.kind == "c" and row.learn then lines[#lines + 1] = L.LearnText(s, row.learn, path) end
	if row.kind == "c" and row.current and row.from > num(s.a) then
		lines[#lines + 1] = string.format(ns.T("Da dove sei (%d): circa %d creazioni fino a %d.", "From where you are (%d): about %d crafts to %d."), row.from, row.crafts or 0, row.to)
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
			if ready then lines[#lines + 1] = string.format(ns.T("Con i materiali nelle borse: %d creazioni.", "With the materials in your bags: %d crafts."), ready) end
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
	local crafts, net, steps = L.Remaining(rows)
	local head = string.format(ns.T("Abilità %d di %d. ", "Skill %d of %d. "), skill, max)
	local first = rows[1]
	if not first then
		if skill >= num(path.target) then return head .. ns.T("Sei arrivato.", "You are there.") end
		if path.stop and path.stop ~= "" then return head .. ns.Plain(tostring(path.stop)) end
		if path.own then return head .. ns.T("Il percorso finisce qui: passa il mouse sul titolo per sapere cosa gli manca.", "The path ends here: hover its title to see what it lacks.") end
		return head .. ns.T("Il percorso dell'app finisce qui: sincronizza per averne uno nuovo.", "The app's path ends here: sync for a new one.")
	end
	if first.kind == "r" and first.due then
		return head .. ns.T("Sei al massimo del rango: ", "At the rank's cap: ") .. tostring(first.step.t and first.step.t[2] or first.step.n)
	end
	local cost = net <= 0 and ns.T("si ripaga", "it pays for itself") or (ns.T("netto ", "net ") .. ns.Money(math.floor(net + 0.5)))
	-- The step you stand on needs a recipe you do not know: that comes first.
	local learning = first.kind == "c" and first.learn and first.current
	if learning then head = head .. L.LearnText(first.step, first.learn, slug, true) .. " " end
	local text = head .. string.format(learning and ns.T("Poi fino a %d: %d %s, circa %d creazioni, %s.", "Then to %d: %d %s, about %d crafts, %s.")
		or ns.T("Fino a %d: %d %s, circa %d creazioni, %s.", "To %d: %d %s, about %d crafts, %s."), num(path.to), steps,
		steps == 1 and ns.T("passo", "step") or ns.T("passi", "steps"), crafts, cost)
	if path.stop and path.stop ~= "" then text = text .. " " .. ns.Plain(tostring(path.stop)) end
	return text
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
	local T = C_TradeSkillUI
	local info = T and T.GetBaseProfessionInfo and T.GetBaseProfessionInfo()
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
