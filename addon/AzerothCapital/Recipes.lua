-- Azeroth Capital — every recipe of the game, profession by profession,
-- also of those the character does not have: what one craft takes and earns
-- at this auction house, the skill it asks, where it is learned. No drawing
-- here (RecipesUI.lua has the page).
--
--   * The list: the recipes the profession window listed (Capture.lua) and,
--     for the others, the game's own schematics (Planner.lua P.Unopened).
--     A client that answers for none shows a profession once its window was
--     opened.
--   * What it earns: Crafting.lua's C.Value, the one of the profession
--     window, and in a day the part of its sales one seller can count on
--     (Home.lua H.DayRoom). A recipe with a cooldown, or handed to a
--     merchant, is told by the craft. Worked out a few a frame.
--   * Where it is learned: a trainer (the lines of the windows this account
--     opened, or the world catalogue's); an item that teaches it: at a
--     merchant, at auction, for Merchant's Favor, dropped; else what the
--     game itself said. An item is matched by its name («Recipe: X»), or by
--     the app's word. Where nothing says it, the page says so: some recipes
--     in the game's data may not be learnable yet.
--
-- Nothing here buys, learns or crafts anything.

local _, ns = ...
local R = {}
ns.AllRecipes = R

R.SLUGS = { "alchemy", "blacksmithing", "cooking", "enchanting", "engineering", "first-aid", "leatherworking", "mining", "tailoring" }
-- Recipes worked out in one piece of work; seconds a result stands when the
-- prices moved; recipe items whose names are asked for at once; seconds
-- without a new name after which no more are waited for.
R.STEP, R.AGAIN, R.ASK, R.WAIT = 4, 5, 30, 15

local NONE = {}
local function num(v) return tonumber(v) or 0 end
local function fold(s) return ns.Services and ns.Services.Fold and ns.Services.Fold(s) or tostring(s):lower() end
local function char() return ns.Char and ns.Char() or NONE end
-- A name as an item's title and the recipe itself both have it: no capitals,
-- no accents, no signs («Recipe: Transmute Arcanite», "Transmute: Arcanite").
local function key(name) return (fold(name):gsub("%p", " "):gsub("%s+", " "):gsub("^ ", ""):gsub(" $", "")) end

-- The character's professions: { [slug] = its skill }.
function R.Own()
	local out = {}
	local list = char().professions
	for _, p in ipairs(type(list) == "table" and list or NONE) do
		local slug = ns.ProfessionSlug(p.name)
		if slug then out[slug] = num(p.rank) end
	end
	return out
end

-- The profession the page opens on: the character's own with the highest
-- skill, else the first.
function R.First()
	local own, best = R.Own(), nil
	for _, slug in ipairs(R.SLUGS) do
		if own[slug] and (not best or own[slug] > own[best]) then best = slug end
	end
	return best or R.SLUGS[1]
end

-- -------------------------------------------------------------- the list

local lists = {}

local function entry(slug, r, rec)
	return { id = r.id, slug = slug, name = r.name ~= "" and r.name or "#" .. r.id, low = fold(r.name), out = num(r.out) > 0 and r.out or nil,
		yield = math.max(1, num(r.yield)), r = r.r, y = r.y, g = r.g, rec = rec, learned = r.known }
end

-- The recipes of a profession: { id, slug, name, low (folded), out (nil: it
-- makes no item), yield, r = { { item, units } }, y, g (yellow, grey), rec }.
-- Second value: whether the game's schematics are still being read.
function R.List(slug)
	local P, C = ns.Planner, ns.CraftQueue
	local found, reading = P.Unopened(slug)
	local e = lists[slug]
	if e and e.listed == P.listed and e.found == found and e.db == ns.db then return e.list, reading end
	local list, seen = {}, {}
	for _, r in ipairs(P.Recipes(slug)) do
		seen[r.id] = true
		list[#list + 1] = entry(slug, r, C.Record(r.id))
	end
	for _, r in ipairs(found) do
		if not seen[r.id] then
			list[#list + 1] = entry(slug, r, { name = r.name, out = num(r.out) > 0 and r.out or nil, min = r.yield, max = r.yield, r = r.r })
		end
	end
	P.MarkCopies(list)
	lists[slug] = { listed = P.listed, found = found, db = ns.db, list = list }
	return list, reading
end

function R.Known(e)
	local known = char().recipes
	return type(known) == "table" and known[e.id] and true or e.learned or false
end

-- How many of a profession's recipes the character knows and how many
-- there are; nil while they were never read (they are not, for this).
function R.Count(slug)
	local e = lists[slug]
	if not e then return nil end
	local n = 0
	for _, x in ipairs(e.list) do if R.Known(x) then n = n + 1 end end
	return n, #e.list
end

function R.Get(id)
	for _, e in pairs(lists) do
		for _, x in ipairs(e.list) do if x.id == id then return x end end
	end
	return nil
end

-- The names of what a recipe takes, to search in: kept once the client has
-- told them all (each item's once, many recipes take it), looked at again
-- every few seconds until then.
local items = {}
local function uses(e)
	local now = ns.Clock()
	if e.uses and (e.whole or now - e.usesAt < R.AGAIN) then return e.uses end
	local out, whole = {}, true
	for k, x in ipairs(e.r) do
		local low = items[x[1]]
		if not low then
			local name = ns.Items and ns.Items.Name(x[1])
			low = name and fold(name)
			items[x[1]] = low
		end
		whole = whole and low ~= nil
		out[k] = low or ""
	end
	e.uses, e.whole, e.usesAt = table.concat(out, "\n"), whole, now
	return e.uses
end

-- The recipes of every profession whose name has the text, then those that
-- take something of that name. Second value: whether some profession is
-- still being read; third: { [recipe] = 0 its very name, 1 in its name, 2
-- what it takes }.
function R.Find(text)
	local low, reading = fold(text):gsub("^%s+", ""):gsub("%s+$", ""), false
	local out, group = {}, {}
	if low == "" then return out, false, group end
	for _, slug in ipairs(R.SLUGS) do
		local list, busy = R.List(slug)
		reading = reading or busy or false
		for _, e in ipairs(list) do
			local g = e.low == low and 0 or e.low:find(low, 1, true) and 1 or uses(e):find(low, 1, true) and 2
			if g then out[#out + 1], group[e] = e, g end
		end
	end
	table.sort(out, function(a, b)
		if group[a] ~= group[b] then return group[a] < group[b] end
		if a.low ~= b.low then return a.low < b.low end
		return a.id < b.id
	end)
	return out, reading, group
end

-- --------------------------------------------- the items that teach them

-- By profession: { left = { [item] = true } (its name not known yet),
-- names = { [recipe's key] = { item, … } }, makes = { [product] = { item, … } } }.
local books = {}
local function book(slug)
	books[slug] = books[slug] or { left = {}, names = {}, makes = {} }
	return books[slug]
end
local seen, gathered, gathering = {}, nil, false

local function note(id)
	id = tonumber(id)
	if not id or seen[id] then return end
	seen[id] = true
	local slug = ns.RecipeItems and ns.RecipeItems.Profession(id)
	if not slug then return end
	local b = book(slug)
	b.left[id], b.frame, b.at = true, nil, ns.Clock()
end

-- What there is to look at now: what changes it.
local function sources()
	local scan, d = ns.Scan and ns.Scan.Last and ns.Scan.Last(), ns.AppFile and ns.AppFile()
	return table.concat({ ns.World and ns.World.Loaded and ns.World.Loaded() and 1 or 0, scan and num(scan.at) or 0,
		ns.MerchantStamp and ns.MerchantStamp() or 0, d and num(d.generated) or 0 }, ":")
end

local function gather(pause)
	local n = 0
	local function some(id)
		note(id)
		n = n + 1
		if n % 200 == 0 then pause() end
	end
	for _, g in ipairs(ns.FavorData and ns.FavorData.goods or NONE) do some(g[1]) end
	for _, m in pairs(ns.db and type(ns.db.merchants) == "table" and ns.db.merchants or NONE) do
		for _, x in ipairs(type(m) == "table" and type(m.items) == "table" and m.items or NONE) do some(x.i) end
	end
	local scan = ns.Scan and ns.Scan.Last and ns.Scan.Last()
	for id in pairs(scan and type(scan.items) == "table" and scan.items or NONE) do some(id) end
	-- (The world catalogue is loaded by the page, never from here.)
	local d = ns.World and ns.World.Loaded and ns.World.Loaded() and ns.World.Ensure()
	for _, m in pairs(d and d.V or NONE) do
		local goods = type(m) == "table" and type(m[7]) == "table" and m[7] or NONE
		for k = 1, #goods, 4 do some(goods[k]) end
	end
	for id in pairs(d and d.S or NONE) do some(id) end
	-- The app's prices are what is on sale; it says itself what some teach.
	local app = ns.AppFile and ns.AppFile()
	for id in pairs(app and type(app.prices) == "table" and app.prices or NONE) do some(id) end
	for id, r in pairs(app and type(app.recipes) == "table" and app.recipes or NONE) do
		if type(r) == "table" and r.f and tonumber(r.o) then
			local by = book(r.f).makes
			by[r.o] = by[r.o] or {}
			table.insert(by[r.o], tonumber(id))
		end
		some(id)
	end
end

-- Has the items that teach recipes gathered, when there is something new to
-- look at; the page is drawn again after.
function R.Gather(after)
	local now = sources()
	if gathering or gathered == now then return end
	gathering, gathered = true, now
	for _, b in pairs(books) do b.makes = {} end
	ns.Later("later", function(pause)
		gather(pause)
		gathering = false
		if after then after() end
	end)
end

-- The names of a profession's items that have come since, once a frame
-- (every recipe of a list asks), and a few more asked for.
local function named(b)
	local now = ns.Clock()
	if b.frame == now then return end
	b.frame = now
	local asked = 0
	for id in pairs(b.left) do
		local name = C_Item and C_Item.GetItemInfo and C_Item.GetItemInfo(id)
		if type(name) == "string" then
			b.left[id], b.at = nil, now
			local taught = name:match("^[^:]+:%s*(.+)$")
			if taught then
				local k = key(ns.Plain(taught))
				b.names[k] = b.names[k] or {}
				table.insert(b.names[k], id)
			end
		elseif asked < R.ASK and ns.RequestItem(id) then
			asked = asked + 1
		end
	end
end

-- The items that teach a recipe: of two with one name, those named after it
-- are the first's (Planner.lua P.MarkCopies). Second value: whether the
-- names of some are still to come (R.WAIT seconds after the last that came,
-- the client has no more to say).
function R.Teachers(e)
	local b = books[e.slug]
	if not b then return NONE, gathering end
	named(b)
	-- (Some are named after what they make: «Recipe: Elixir of Giants».)
	local product = e.out and ns.Items and ns.Items.Name(e.out)
	local found = not e.copy and (b.names[key(e.name)] or product and b.names[key(product)]) or e.out and b.makes[e.out] or NONE
	return found, gathering or next(b.left) ~= nil and ns.Clock() - num(b.at) < R.WAIT
end

-- --------------------------------------------------- where it is learned

-- What a trainer's window said of a recipe: its skill and its price.
local function lesson(e)
	local skill, price
	if ns.Trainer and ns.Trainer.Fact then skill, price = ns.Trainer.Fact(e.slug, e.out, not e.copy and e.name or nil) end
	if skill then return skill, price end
	local known = ns.Planner.Lessons(e.slug)[e.id]
	if known then return known[1], known[2] end
	return nil
end

-- The skill a recipe asks, and whether that is an estimate (where it turns
-- yellow, the latest it can be learned: Planner.lua P.LearnAt).
function R.Skill(e, items)
	local skill = lesson(e)
	if skill then return skill, false end
	for _, id in ipairs(items or NONE) do
		local tip = ns.Favor and ns.Favor.Tip and ns.Favor.Tip(id)
		if tip and tip.skill then return tip.skill, false end
	end
	return ns.Planner.LearnAt(e.y)
end

-- A trainer who teaches a recipe, for the character's side: the nearest
-- the world catalogue saw teaching that very one (World.lua W.Trainer),
-- else one of its skill (RankGuide.lua: an Expert's trainer up to 225, an
-- Artisan's after).
local function trainer(e, skill)
	local spot = ns.World and ns.World.Trainer and ns.World.Trainer(e.slug, { spell = e.id })
	if spot then return spot end
	local guide = ns.RankGuide and ns.RankGuide.professions and ns.RankGuide.professions[e.slug]
	local rank = guide and (num(skill) > 225 and guide.artisan or guide.expert or guide.artisan)
	if not (rank and rank.how == "trainer" and ns.Places) then return nil end
	return ns.Places.ForRank(rank.places)
end

local function bags(id) return C_Item and C_Item.GetItemCount and num(C_Item.GetItemCount(id, true)) or 0 end

-- The ways a recipe is learned, the one to take first: { how, item, price
-- (copper), favor, skill, est, text (who or where), place, waiting }:
--   known, trainer; an item: held, merchant, auction (seen on sale there),
--   favor, drop, usual (what it usually costs at auction, no scan of the
--   player's having looked); said (the game's words); nil: nobody says.
function R.Ways(e)
	local out = {}
	local items, waiting = R.Teachers(e)
	out.waiting = waiting
	out.skill, out.est = R.Skill(e, items)
	local function add(rank, w)
		w.rank = rank
		out[#out + 1] = w
	end
	if R.Known(e) then add(0, { how = "known" }) end
	local skill, price = lesson(e)
	if skill then
		local who = trainer(e, skill)
		add(1, { how = "trainer", price = price, place = who, text = who and ns.Places.Describe(who) or nil })
	end
	for _, id in ipairs(items) do
		local W, F = ns.World, ns.Favor
		if bags(id) > 0 then add(2, { how = "held", item = id }) end
		local m = W and W.Merchant and W.Merchant(id)
		if m then
			local zone = type(m.place) == "table" and m.place.z or nil
			add(3, { how = "merchant", item = id, price = m.unit, place = m.place, text = m.name .. (zone and " (" .. zone .. ")" or ""), left = m.limit })
		end
		local gold, from = ns.RecipeItems.Price(id)
		if gold and from == "auction" then
			-- (A starting price says what it usually costs, not that one is
			-- there.)
			if not (ns.PriceSource and ns.PriceSource(id) == "pack") then add(3, { how = "auction", item = id, price = gold })
			elseif not (ns.NobodySells and ns.NobodySells(id)) then add(6, { how = "usual", item = id, price = gold }) end
		end
		local cost = F and F.Cost and F.Cost(id)
		if cost then
			local place
			for _, g in ipairs(ns.FavorData and ns.FavorData.goods or NONE) do if g[1] == id then place = F.Seller(g) end end
			add(4, { how = "favor", item = id, favor = cost.favor, text = cost.text, place = place })
		end
		local s = W and W.Loaded and W.Loaded() and W.BestSource(id)
		if s then add(5, { how = "drop", item = id, text = W.SourceText(s.key) or "?", quest = s.quest, place = W.SourcePlace(s.key) }) end
	end
	local said = ns.Leveling and ns.Leveling.SourceText and ns.Leveling.SourceText(e.id)
	if said then add(7, { how = "said", text = said }) end
	table.sort(out, function(a, b)
		if a.rank ~= b.rank then return a.rank < b.rank end
		if num(a.price) ~= num(b.price) then return num(a.price) < num(b.price) end
		return num(a.item) < num(b.item)
	end)
	return out
end

-- ------------------------------------------------------- what they earn

-- [spell] = { v (Crafting.lua C.Value) or false, day (copper a day), slow
-- (a cooldown), sure (a gain to count on), doubt, usually (a price to check:
-- Home.lua H.Sure), mats (what one craft's materials cost), skill, est, key,
-- at }.
local facts = {}

local function work(list)
	local C, H, S = ns.CraftQueue, ns.Home, ns.Services
	local ask = {}
	for k, e in ipairs(list) do ask[k] = { spell = e.id, rec = e.rec } end
	local by, key, now, memo = C.Valued(ask), ns.PriceStamp(), ns.Now(), {}
	for _, e in ipairs(list) do
		local v = by[e.id] or false
		local f = { v = v, key = key, at = now }
		f.slow = H and H.Cooldown and H.Cooldown(e.id) or false
		f.skill, f.est = R.Skill(e, (R.Teachers(e)))
		if v then
			f.mats = v.cost
			if H and H.Sure then f.sure, f.doubt, f.usually = H.Sure(v) end
			if f.sure and v.outlet == "auction" and not f.slow and v.sold then
				f.day = (H.DayRoom(e.out, v.sold) or 0) / math.max(1, num(v.yield)) * v.profit
			end
		elseif S and S.Materials then
			f.mats = (S.Materials(e.id, memo, e.r) or NONE).cost
		end
		facts[e.id] = f
		R.Told(e)
	end
end

function R.Facts(e) return facts[e.id] end

-- Whether somebody says how a recipe is learned (R.Ways has one). Kept with
-- what it earns, as a list asks it for hundreds: looked at again once the
-- names still to come are there, a trainer's window has said it or more
-- merchants were seen. While it is not known yet: true.
function R.Told(e)
	local f = facts[e.id]
	if not f then return true end
	if f.told == nil or f.told == false and (f.asked ~= gathered or lesson(e)) then
		if not select(2, R.Teachers(e)) then f.told, f.asked = R.Ways(e)[1] ~= nil, gathered end
	end
	return f.told ~= false
end

-- One recipe worked out now (the one chosen): what is held counts too.
function R.Now(e)
	ns.Steady(work, { e })
	return facts[e.id]
end

-- How many the bags already make.
function R.Ready(e)
	local least
	for _, x in ipairs(e.r) do
		local n = math.floor(num(C_Item and C_Item.GetItemCount and C_Item.GetItemCount(x[1])) / math.max(1, num(x[2])))
		least = least and math.min(least, n) or n
		if least == 0 then return 0 end
	end
	return least or 0
end

local function stale(e, key, now)
	local f = facts[e.id]
	return not f or f.key ~= key and (now - f.at >= R.AGAIN or now < f.at)
end

-- Has those of a list never worked out, or at prices that moved, worked
-- out over the next frames; `after` when done. Returns whether some are
-- still to come.
local working
function R.Work(list, after)
	local key, now, left = ns.PriceStamp(), ns.Now(), {}
	for _, e in ipairs(list) do if stale(e, key, now) then left[#left + 1] = e end end
	if #left == 0 then return false end
	-- (One at a time; one that broke is not waited for.)
	if working and ns.Clock() - working < 20 and ns.Clock() >= working then return true end
	working = ns.Clock()
	ns.Later("later", function(pause)
		for k = 1, #left, R.STEP do
			local part = {}
			for i = k, math.min(#left, k + R.STEP - 1) do part[#part + 1] = left[i] end
			ns.Steady(work, part)
			working = ns.Clock()
			pause()
		end
		working = nil
		if after then after() end
	end)
	for _, e in ipairs(left) do if not facts[e.id] then return true end end
	return false
end

-- Where a recipe stands among those by gain: what earns every day first,
-- then what earns with its sales unknown, what pays at today's price only
-- or at one to check, what has no price or is not sold, what loses. Second value: by what.
function R.Rank(e)
	local f = facts[e.id]
	if not f then return 6, -num(e.y) end
	local v = f.v
	local profit = v and v.profit
	if not profit then return 3, -num(f.skill) end
	if profit <= 0 then return 4, -profit end
	if not f.sure then return 2, -profit end
	if f.day then return 0, -f.day end
	if f.slow then return 0, -profit / ns.Home.CooldownDays(e.id) end
	return 1, -profit
end

-- A copy of a list in order: "gain" (R.Rank) or "skill", the highest
-- first; `group` (R.Find's), when there is one, before either.
function R.Sorted(list, how, group)
	local out, a1, a2 = {}, {}, {}
	for k, e in ipairs(list) do
		out[k] = e
		if how == "skill" then
			local f = facts[e.id]
			a1[e], a2[e] = 0, -num(f and f.skill or e.y)
		else
			a1[e], a2[e] = R.Rank(e)
		end
	end
	table.sort(out, function(a, b)
		if group and group[a] ~= group[b] then return group[a] < group[b] end
		if a1[a] ~= a1[b] then return a1[a] < a1[b] end
		if a2[a] ~= a2[b] then return a2[a] < a2[b] end
		if a.low ~= b.low then return a.low < b.low end
		return a.id < b.id
	end)
	return out
end

-- ------------------------------------------------- the shopping list

-- How many of it to make: what sells (Home.lua H.ToMake) for one the
-- character knows, else one. Second value: whether it is to be made today
-- (not one whose price is to check, nor one that shares a cooldown with a
-- better one: the third value).
function R.Crafts(e)
	local f, H = facts[e.id], ns.Home
	if not (R.Known(e) and f and f.v and num(f.v.profit) > 0 and H and H.ToMake) then return 1, false end
	if not f.sure then return 1, false end
	local turn, first = H.Turn(e.id)
	if not turn then return 1, false, first end
	local n = H.ToMake(f.v, H.Made and H.Made() or nil)
	return math.max(1, num(n)), num(n) > 0
end

function R.OnList(e)
	local K = ns.NativeCraft
	return K and K.OnList and select(2, K.OnList(e.id)) ~= nil or false
end

-- What it lacks to be bought at auction for `n` crafts: Sets.lua
-- S.ForRecipe's table; nil when there is nothing to buy there.
function R.Lacks(e, n)
	local r = ns.Sets and ns.Sets.ForRecipe and ns.Sets.ForRecipe(e.id, n)
	return r and #r.lines > 0 and r or nil
end

-- Its materials on the profession window's shopping list (NativeCraft.lua),
-- which the auction house offers; again, off it. "on", "off", "full" (the
-- list is), nil (nothing to buy).
function R.Want(e)
	local K = ns.NativeCraft
	if not (K and K.Remember) then return nil end
	local out
	if R.OnList(e) then
		K.TakeOff(e.id)
		out = "off"
	else
		local r = R.Lacks(e, (R.Crafts(e)))
		if not r then return nil end
		r.from, r.name = "chosen", e.name
		out = K.Remember(r) and "on" or "full"
	end
	if ns.Moved then ns.Moved() end
	local A = ns.NativeAuction
	if A and A.RefreshChips then ns.Safe(A.RefreshChips) end
	return out
end
