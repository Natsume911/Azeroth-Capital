-- Azeroth Capital — a profession's path to 300 worked out in the game, for
-- players without the desktop app (when the app sent a path, that one is
-- shown: it also knows how many of each product sell a day).
--
-- Everything it rests on is read from the game:
--
--   recipes     the profession window lists every recipe, learned or not,
--               with what each takes and makes (Capture.lua keeps them);
--               before it was ever opened, the game's own schematic of
--               each recipe (P.Unopened);
--   thresholds  the skill at which a recipe turns yellow and the skill at
--               which it turns grey (SkillData.lua: the game's own table);
--   learning    a recipe you do not know is counted only when the addon can
--               say how to get it: a line of a trainer's window you opened
--               (Trainer.lua: the skill it asks and its price), a line
--               of a trainer's window in the world catalogue (World.lua),
--               or an item that teaches it seen at a merchant or in your
--               scan. No guesses: a recipe with none is left out and
--               counted in a note. An item that does not say the skill it
--               asks is counted from where the recipe turns yellow, the
--               latest it can be learned (P.LearnAt, the app's rule too);
--   ranks       what the trainer asks for a rank, when its window was read,
--               else in the world catalogue;
--   prices      your scan of the auction house, bought up its cheapest
--               price levels; a merchant's price for what merchants sell;
--               without them the prices that come with the addon. A recipe
--               one of whose materials has no price at all is used only
--               where no priced one goes on, and says which price it lacks;
--   products    handed to a merchant (never for more than the materials
--               cost); sold at the auction house only when the sales a day
--               are known, which takes the desktop app.
--
-- The path is found as the app finds it: a pass over the skill points for
-- the cheapest stretches (a recipe that has to be bought is used only where
-- it saves more than it costs), then a pass with real quantities that takes
-- what you have, makes what is cheaper to make, and buys the rest.
--
-- Nothing here buys, crafts or learns anything.

local _, ns = ...
local P = {}
ns.Planner = P

local MAX_SKILL = 300
-- Numbers of crafts at which a recipe's materials are priced for the first
-- pass (buying more walks up the price levels).
local GRID = { 1, 2, 5, 10, 20, 40, 80, 160, 320, 640 }
-- What a craft's time and a change of recipe count for, in copper: without
-- them the path would take a hundred green crafts to save a few coppers,
-- or hop between recipes for two crafts each.
local CRAFT_EFFORT, STEP_EFFORT = 50, 1000
-- A recipe one of whose materials has no price: what a point on it weighs,
-- so high that any priced recipe comes first, and a craft of it, so that
-- among them the fewest crafts win. Never shown, never in a cost.
local NO_PRICE_POINT, NO_PRICE_CRAFT = 1e9, 500
-- Reagents made on the way: a bolt from cloth, not further down.
local MAKE_DEPTH = 2
-- The share of a product's sales counted as yours, over how many days, and
-- the sales a day below which a product goes to the merchant.
local SHARE, SALE_DAYS, MIN_SOLD = 0.10, 7, 2
-- What a product's price at the auction house counts for when the recipes are
-- chosen: the materials are paid today, it sells later, at a price that may
-- have moved. The engine's leveling.rs `RESALE_SURE`.
local RESALE_SURE = 0.75

-- Recipes with a cooldown (transmutes, Mooncloth), and its seconds (the
-- app's `spell_cooldown`, recipe.rs): one craft every day or more is no way
-- to level.
local COOLDOWN = {
	[11479] = 3600, [11480] = 3600, [17187] = 169200, [17559] = 82800, [17560] = 82800, [17561] = 82800, [17562] = 82800,
	[17563] = 82800, [17564] = 82800, [17565] = 82800, [17566] = 82800, [1317279] = 169200, [18560] = 342000, [25146] = 600,
}
P.COOLDOWN = COOLDOWN

-- The transmutes that share one cooldown (making one of them starts it for
-- all; seen in game: Arcanite, the elemental ones and Legionite all ready
-- at the same minute, Iron to Gold and Mithril to Truesilver apart): one of
-- them at a time is all a character can make.
P.SHARED = {
	[17187] = "transmute", [17559] = "transmute", [17560] = "transmute", [17561] = "transmute", [17562] = "transmute",
	[17563] = "transmute", [17564] = "transmute", [17565] = "transmute", [17566] = "transmute", [1317279] = "transmute",
}

-- What merchants of trade goods sell without limit: threads, dyes, vials,
-- flux, coal, spices, salt, stock. Until you have seen one at a merchant
-- (then the price is the merchant's own), it is counted at four times what
-- a merchant pays for it, which is the game's usual ratio.
local MERCHANT_GOODS = {
	[2320] = true, [2321] = true, [4291] = true, [8343] = true, [14341] = true,                -- threads
	[2324] = true, [2604] = true, [2605] = true, [6260] = true, [4340] = true, [4341] = true,   -- bleach and dyes
	[4342] = true, [6261] = true, [10290] = true, [2325] = true,
	[4289] = true,                                                                              -- salt
	[2880] = true, [3466] = true, [3857] = true,                                                -- flux, coal
	[3371] = true, [3372] = true, [8925] = true, [18256] = true,                                -- vials
	[2678] = true, [2692] = true, [3713] = true, [159] = true, [1179] = true,                   -- spices, water, milk
	[4470] = true, [11291] = true, [4399] = true, [4400] = true, [6217] = true,                 -- wood, stock, copper rod
	[10647] = true, [10648] = true, [18567] = true,                                             -- ink, parchment, elemental flux
}

local function num(v) return tonumber(v) or 0 end
local function T(it, en) return ns.T(it, en) end

-- What a merchant asks for an item: as seen at one, else about four times
-- what a merchant pays for it, for the goods above. Second value: true for
-- that estimate. Nil, true: the game has not sent the item's facts yet.
function P.MerchantPrice(item)
	local seen = ns.VendorBuyPrice and ns.VendorBuyPrice(item)
	if seen then return seen end
	if not MERCHANT_GOODS[item] then return nil end
	local sell = ns.Guard and ns.Guard.VendorPrice(item)
	return sell and sell * 4 or nil, true
end
local function money(c) return ns.Money(math.floor(num(c) + 0.5)) end

-- The skill from which a recipe you do not know is counted on, and whether
-- that is an estimate: what a trainer's window said, else the skill its
-- item asks; without either where it turns yellow, the latest it can be
-- learned, so no stretch starts before it can. The app's rule too
-- (leveling.rs `learn_at`; the shared cases: fixtures/parity.lua).
function P.LearnAt(yellow, itemSkill, trainerSkill)
	if trainerSkill then return math.max(1, num(trainerSkill)), false end
	if num(itemSkill) > 0 then return num(itemSkill), false end
	return math.max(1, num(yellow)), true
end

-- ------------------------------------------------------------ game data

-- A profession's thresholds: { [spell] = { yellow, grey } }.
local parsed = {}
function P.Thresholds(slug)
	if parsed[slug] then return parsed[slug] end
	local t = {}
	local data = ns.SkillData and type(ns.SkillData.lines) == "table" and ns.SkillData.lines[slug]
	if type(data) == "string" then
		for spell, y, g in data:gmatch("(%d+):(%d+):(%d+)") do t[tonumber(spell)] = { tonumber(y), tonumber(g) } end
	end
	parsed[slug] = t
	return t
end

-- Two recipes of a profession can share one name: the game's files keep
-- copies from another version of the game, which make another item and turn
-- yellow later. Who teaches the first teaches the name: a pattern or a
-- trainer's line found by its name is never the copy's (`copy`), which the
-- path would wait for when the first is learned already.
function P.MarkCopies(list)
	local first = {}
	for _, r in ipairs(list) do
		local f = first[r.name:lower()]
		if not f or r.y < f.y or r.y == f.y and r.id < f.id then first[r.name:lower()] = r end
	end
	for _, r in ipairs(list) do r.copy = r.name ~= "" and first[r.name:lower()] ~= r or nil end
	return list
end

-- The recipes of a profession the game has listed (learned or not), each
-- with its thresholds: { id, name, out, yield, r = { { item, qty } }, y, g,
-- copy }.
function P.Recipes(slug)
	local th, out, seen = P.Thresholds(slug), {}, {}
	local db = ns.db or {}
	for _, set in ipairs({ db.schematics or {}, db.unlearned or {}, db.effects or {} }) do
		for spell, s in pairs(set) do
			local t = th[spell]
			if t and not seen[spell] and type(s) == "table" and type(s.r) == "table" and #s.r > 0 then
				seen[spell] = true
				local min = math.max(1, num(s.min))
				out[#out + 1] = {
					id = spell, name = ns.Plain(tostring(s.name or "")), out = num(s.out),
					yield = (min + math.max(min, num(s.max))) / 2, r = s.r, y = t[1], g = t[2],
				}
			end
		end
	end
	table.sort(out, function(a, b) return a.id < b.id end)
	return P.MarkCopies(out)
end

-- The recipes of a profession whose window was never opened, from the
-- game's own schematics (it answers for any recipe), in P.Recipes' shape,
-- `known` when the game says the character has learned them. Read once a
-- session, a few a frame; empty until read, and on a client that answers
-- only for the open window. Second value: whether they are being read.
local unopened = {}
function P.Unopened(slug)
	local e = unopened[slug]
	if e then return e.list, e.reading end
	e = { list = {}, reading = true }
	unopened[slug] = e
	local T = C_TradeSkillUI
	if not (T and T.GetRecipeSchematic and ns.SchematicOf) then
		e.reading = false
		return e.list, false
	end
	local ids, found = {}, {}
	for spell in pairs(P.Thresholds(slug)) do ids[#ids + 1] = spell end
	table.sort(ids)
	local function read(pause)
		for n, spell in ipairs(ids) do
			local ok, info = pcall(function() return T.GetRecipeInfo and T.GetRecipeInfo(spell) end)
			info = ok and type(info) == "table" and info or {}
			local name = info.name
			if type(name) ~= "string" then
				local get = (C_Spell and C_Spell.GetSpellName) or GetSpellInfo
				name = get and get(spell)
			end
			local okS, made, effect = pcall(ns.SchematicOf, T, spell, name)
			local rec = okS and (made or effect) or nil
			if rec and type(name) == "string" and name ~= "" then
				local t, min = P.Thresholds(slug)[spell], math.max(1, num(rec.min))
				found[#found + 1] = { id = spell, name = ns.Plain(name), out = num(rec.out), yield = (min + math.max(min, num(rec.max))) / 2, r = rec.r,
					y = t[1], g = t[2], known = info.learned == true or nil }
			end
			if n == 60 and #found == 0 then break end -- this client answers for none
			if n % 20 == 0 then pause() end
		end
		e.list, e.reading = P.MarkCopies(found), false
		if #found > 0 then
			P.Listed()
			ns.Moved()
		end
	end
	if ns.Later then ns.Later("later", read) else read(function() end) end
	return e.list, e.reading
end

-- ----------------------------------------------------------- the world

-- What trainers teach and what their ranks cost, as the world catalogue
-- has it (its tables R and K: lines of trainers' windows other players
-- opened): { [spell] = { skill, price or nil } } and { [skill the rank asks]
-- = { character level, price or nil } }. Empty without the catalogue, and
-- until it is loaded (Home.lua H.WantWorld, which Today, the professions
-- and a profession's window ask; never from here: a tooltip asks for a path
-- too); the path is then worked out again.
local lessons, lessonsOf = {}, nil
local function worldLoaded() return ns.World and ns.World.Loaded and ns.World.Loaded() or false end
function P.Lessons(slug)
	local d = worldLoaded() and ns.World.Ensure() or nil
	if d ~= lessonsOf then lessons, lessonsOf = {}, d end
	local e = lessons[slug]
	if e then return e.recipes, e.ranks end
	e = { recipes = {}, ranks = {} }
	lessons[slug] = e
	local rows = d and type(d.R) == "table" and d.R[slug] or {}
	for i = 1, #rows - 2, 3 do e.recipes[rows[i]] = { rows[i + 1], rows[i + 2] > 0 and rows[i + 2] or nil } end
	rows = d and type(d.K) == "table" and d.K[slug] or {}
	for i = 1, #rows - 2, 3 do e.ranks[rows[i]] = { rows[i + 1], rows[i + 2] > 0 and rows[i + 2] or nil } end
	return e.recipes, e.ranks
end

-- Items that teach a recipe, by the recipe's name in lower case: those
-- merchants you visited sell, then those in your scan. An item named
-- "Recipe: X" teaches X in every language of the game, to the profession
-- its own subclass names: Alchemy's Major Healing Potion is not First
-- Aid's.
-- The game sends an item's name a moment after it is first asked for: the
-- list is built again a few seconds later while names are still missing.
-- `pause`: as P.Plan's; the list is put in place whole, at its end.
local RETRY, MAX_TRIES = 5, 6
local itemIndex, itemStamp, itemsPending, itemsAt, itemsTries = nil, nil, false, 0, 0
local function recipeItems(pause)
	local scan = ns.Scan and ns.Scan.Last()
	local stamp = tostring(scan and scan.at or 0) .. ":" .. tostring(ns.MerchantStamp and ns.MerchantStamp() or 0) .. ":" .. tostring(ns.Scan and ns.Scan.Market and ns.Scan.Market() or "")
	if itemIndex and itemStamp == stamp then
		if not (itemsPending and itemsTries < MAX_TRIES and ns.Now() - itemsAt >= RETRY) then return itemIndex, itemsPending end
		itemsTries = itemsTries + 1
	else
		itemsTries = 0
	end
	local index, waiting = {}, false
	local function done()
		itemIndex, itemStamp, itemsPending, itemsAt = index, stamp, waiting, ns.Now()
		return itemIndex, itemsPending
	end
	if not (C_Item and C_Item.GetItemInfoInstant and C_Item.GetItemInfo) then return done() end
	local function add(id, price, vendor)
		local _, _, _, _, _, class = C_Item.GetItemInfoInstant(id)
		if class ~= 9 or not (price and price > 0) then return end
		local name = C_Item.GetItemInfo(id)
		if not name then
			waiting = true
			ns.RequestItem(id)
			return
		end
		local taught = type(name) == "string" and name:match("^[^:]+:%s*(.+)$")
		if not taught then return end
		if not vendor and ns.Anomaly and price > (ns.Anomaly.MostToPay(id) or price) then return end
		taught = (ns.RecipeItems.Profession(id) or "") .. ":" .. ns.Plain(taught):lower()
		local e = index[taught]
		-- A merchant's price is the same tomorrow: it comes first.
		if not e or (vendor and not e.vendor) or (vendor == e.vendor and price < e.price) then
			index[taught] = { item = id, price = price, vendor = vendor }
		end
	end
	-- Merchants of this character's faction whose visit still holds (the
	-- client build it was seen under: Leveling.lua `L.MerchantHolds`), for
	-- gold, a few at a time included (a recipe is bought once), not sold
	-- out when seen: the engine's rule too (leveling.rs `sellers`).
	local L = ns.Leveling
	local side = UnitFactionGroup and UnitFactionGroup("player")
	for _, m in pairs(ns.db and ns.db.merchants or {}) do
		local faction = type(m) == "table" and m.faction
		local mine = type(faction) ~= "string" or not side or faction:lower() == side:lower()
		if type(m) == "table" and mine and (not (L and L.MerchantHolds) or L.MerchantHolds(m.b)) then
			for _, e in ipairs(type(m.items) == "table" and m.items or {}) do
				if e.i and tonumber(e.p) and not e.f and not (tonumber(e.a) and num(e.a) <= 0) then add(e.i, e.p / math.max(1, num(e.n)), true) end
			end
		end
	end
	-- (A scan of another house says nothing of what is on sale here.)
	local here = scan and ns.Scan.Market and scan.market == ns.Scan.Market()
	-- (Nor is one asked over three times its usual price on sale.)
	local n = 0
	for id, p in pairs(here and scan.items or {}) do
		n = n + 1
		if pause and n % 128 == 0 then pause() end
		if type(p) == "table" and ns.Scan.Price(id) then add(id, num(p[1]), false) end
	end
	return done()
end

-- The item that teaches a recipe as a merchant of the world catalogue sells
-- it, one never visited too: { item, price, vendor = true }; nil when none
-- does, and until the names of those items have come (`env.pending`: the
-- path is worked out again then).
function P.SoldRecipe(slug, r, env)
	local W, B = ns.World, ns.AllRecipes
	if not (worldLoaded() and W.Merchants and B and B.Gather and B.Teachers) then return nil end
	B.Gather(function() ns.Moved() end)
	local items, waiting = B.Teachers({ slug = slug, id = r.id, name = r.name, out = r.out > 0 and r.out or nil })
	if waiting then env.pending = true end
	local best
	for _, id in ipairs(items) do
		local m = W.Merchants(id)[1]
		if m and m.holds and num(m.unit) > 0 and (not best or m.unit < best.price) then best = { item = id, price = m.unit, vendor = true } end
	end
	return best
end

-- The skill an item asks to be used, from its tooltip ("Requires Cooking
-- (175)"): nil when the game does not say.
local function requiredSkill(itemID)
	if not (C_TooltipInfo and C_TooltipInfo.GetItemByID) then return nil end
	local ok, data = pcall(C_TooltipInfo.GetItemByID, itemID)
	if not ok or type(data) ~= "table" then return nil end
	for _, line in ipairs(type(data.lines) == "table" and data.lines or {}) do
		local text = type(line) == "table" and line.leftText
		local n = type(text) == "string" and text:match("%((%d+)%)%s*$")
		if n and num(n) > 0 and num(n) <= MAX_SKILL then return num(n) end
	end
	return nil
end

-- The units held of an item, as a function: bags and bank, the mailbox as
-- last seen, and what was bought at the auction house since (it waits in
-- the mailbox). The mailbox is read once, at the first item asked.
function P.Have()
	local c = ns.Char and ns.Char() or {}
	local mail
	return function(item)
		if not mail then
			mail = {}
			for _, h in ipairs(type(c.mail) == "table" and c.mail or {}) do
				if type(h) == "table" and tonumber(h.i) then mail[h.i] = (mail[h.i] or 0) + (tonumber(h.n) or 0) end
			end
			local seen = type(c.seen) == "table" and tonumber(c.seen.mail) or 0
			local since = ns.Queue and ns.Queue.BoughtSince and ns.Queue.BoughtSince(seen) or {}
			for id, n in pairs(since) do mail[id] = (mail[id] or 0) + n end
		end
		return ((C_Item and C_Item.GetItemCount and C_Item.GetItemCount(item, true)) or 0) + (mail[item] or 0)
	end
end

-- What the planner asks the game through. Tests give their own. `gone`: the
-- items nobody sells, by item: they have no price, or the one they go for now
-- (`price`; Leveling.lua L.Path).
function P.Env(slug, gone)
	local G = ns.Guard
	local c = ns.Char and ns.Char() or {}
	local guide = ns.RankGuide and ns.RankGuide.professions and ns.RankGuide.professions[slug]
	local starter = guide and guide.starter or {}
	local memo, books = {}, {}
	local market = ns.Scan and ns.Scan.Market and ns.Scan.Market() or nil
	local scan = market and ns.Scan.ForHouse(market)
	local env = { at = scan and num(scan.at) or 0, source = "none", market = market }
	gone = gone or {}
	-- What the house's last search showed of an item, when it is newer than
	-- its prices.
	local function shown(item)
		if not (G and G.Newest) then return nil end
		local b, from = G.Newest(item, math.huge)
		return b and from ~= "scan" and #b.levels > 0 and b or nil
	end
	local d = ns.AppData and ns.AppData()
	if scan then
		env.source = "scan"
	elseif d then
		env.source, env.at, env.market = "app", num(ns.AppPriced(d)), type(d.market) == "string" and d.market or env.market
	elseif Auctionator and ns.Auctionator and ns.Auctionator.Price then
		env.source = "auctionator"
	end

	function env.known(spell)
		return (type(c.recipes) == "table" and c.recipes[spell] ~= nil) or starter[spell] == true
	end
	-- The skill and the price: what a trainer's window you opened said,
	-- else what the world catalogue has of the trainers' (third value).
	function env.trainer(r)
		local at, cost
		if ns.Trainer then at, cost = ns.Trainer.Fact(slug, r.out > 0 and r.out or nil, not r.copy and r.name or nil) end
		if at then return at, cost, false end
		local t = P.Lessons(slug)[r.id]
		if t then return t[1], t[2], true end
		return nil
	end
	function env.rank(rank)
		local t = select(2, P.Lessons(slug))[rank.from]
		return t and t[2] or nil
	end
	-- The level a rank asks, as the trainers' windows the catalogue comes
	-- from said it: none for First Aid's and Cooking's (0), where the
	-- guide's own is the crafting professions'.
	function env.rankLevel(rank)
		local t = select(2, P.Lessons(slug))[rank.from]
		return t and tonumber(t[1]) or nil
	end
	-- An item the game has not sent the facts of yet: asked for, and the
	-- path is worked out again once they are there.
	local function wait(item)
		if C_Item and C_Item.GetItemInfo and not C_Item.GetItemInfo(item) then
			env.pending = true
			ns.RequestItem(item)
		end
	end
	function env.recipeItem(r)
		if r.copy then return nil end
		local index, pending = recipeItems()
		if pending then env.pending = true end
		local e = index[slug .. ":" .. r.name:lower()] or index[":" .. r.name:lower()]
		if not (e and e.vendor) then e = P.SoldRecipe(slug, r, env) or e end
		if not e then return nil end
		if gone[e.item] and not e.vendor then
			local now = gone[e.item].price and shown(e.item)
			if not now then return nil end
			e = { item = e.item, price = now.levels[1][1], skill = e.skill }
		end
		if e.skill == nil then e.skill = requiredSkill(e.item) or false end
		return { item = e.item, price = e.price, vendor = e.vendor, skill = e.skill or nil }
	end
	-- What buying an item costs: a merchant's price, the house's price
	-- levels and the units it lists, or one price for any quantity.
	function env.book(item)
		local b = books[item]
		if b ~= nil then return b or nil end
		b = {}
		local asks, about = P.MerchantPrice(item)
		if asks then b.vendor, b.about = asks, about elseif about then wait(item) end
		if gone[item] then
			local now = gone[item].price and shown(item)
			if now then b.levels, b.listed, b.price = now.levels, num(now.total), num(now.levels[1][1]) end
			if not (b.vendor or b.price) then b = false end
			books[item] = b
			return b or nil
		end
		-- The scan's price levels, when the scan is of this house and newer
		-- than the app's data; those a search saw since in their place
		-- (Guard.lua G.Newest).
		local p = env.source == "scan" and ns.Scan.Price(item) and scan.items[item]
		local seen, from = nil, nil
		if p and G and G.Newest and scan.market == ns.Scan.Market() then seen, from = G.Newest(item, math.huge) end
		if seen and from ~= "scan" and #seen.levels > 0 then
			b.levels, b.listed = seen.levels, num(seen.total)
			b.price = num(select(2, G.Ask(item, memo)))
		elseif type(p) == "table" then
			b.levels, b.listed, b.price = {}, num(p[2]), num(p[4]) > 0 and num(p[4]) or num(p[1])
			local flat = ns.Scan.ToBuy(scan, item)
			for i = 1, #flat - 1, 2 do b.levels[#b.levels + 1] = { num(flat[i]), num(flat[i + 1]) } end
		elseif G then
			local _, value = G.Ask(item, memo)
			if value and value > 0 then b.price = value end
		end
		-- No price of this house: the ones that come with the addon.
		if not b.price and not b.levels and ns.Pack and ns.Pack.Price then
			local packed = ns.Pack.Price(item, env.market)
			if packed and packed > 0 then b.price, env.packed = packed, true end
		elseif b.price and ns.PriceSource and ns.PriceSource(item) == "pack" then
			env.packed = true
		end
		if not (b.vendor or b.price) then b = false end
		if b and b.price and ns.Anomaly then b.usual = select(2, ns.Anomaly.MostToPay(item)) end
		books[item] = b
		return b or nil
	end
	-- What a lesser essence left over by a split nets sold here.
	function env.spare(item)
		return ns.Disenchant and ns.Disenchant.UnitAsIs and ns.Disenchant.UnitAsIs(item) or nil
	end
	function env.vendorSell(item)
		local sell = G and G.VendorPrice(item)
		if not sell then wait(item) end
		return sell
	end
	-- What a unit nets at the auction house and how many the house takes
	-- in a week: only when the sales a day are known.
	-- (By the one valuation, G.Outlet: the deposits expected to be lost
	-- taken off, and only where it pays more than a merchant.)
	function env.resale(item)
		if not (G and G.Outlet) then return nil end
		local o = G.Outlet(item, { ctx = memo })
		if not (o and o.outlet == "auction" and o.auction and o.sold and o.sold >= MIN_SOLD) then return nil end
		return math.floor(o.auction), math.max(1, math.floor(o.sold * SHARE * SALE_DAYS))
	end
	-- What a unit would net at the auction house at today's price, were it
	-- to sell: shown where nothing says how many do, never counted on.
	function env.ask(item)
		if not G then return nil end
		local ask, _, sold = G.Ask(item, memo)
		return ask and not sold and math.floor(ask * (1 - G.Cut())) or nil
	end
	env.have = P.Have()
	-- Those and the ones on sale at this house.
	local listed
	function env.mine(item)
		listed = listed or ns.Auctions and ns.Auctions.OnSale and ns.Auctions.OnSale() or {}
		return env.have(item) + num(listed[item])
	end
	function env.name(item)
		local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(item)
		if not name and C_Item and C_Item.GetItemInfo then name = C_Item.GetItemInfo(item) end
		if not name then wait(item) end
		return ns.Plain(name or ("#" .. tostring(item)))
	end
	function env.trainerRead()
		local t = ns.db and type(ns.db.trainers) == "table" and ns.db.trainers[slug]
		return type(t) == "table" and type(t.lines) == "table" and next(t.lines) ~= nil
	end
	-- Whether the world catalogue has the trainers' lines.
	function env.lessons() return next((P.Lessons(slug))) ~= nil end
	function env.faction()
		return ((UnitFactionGroup and UnitFactionGroup("player")) or ""):lower()
	end
	return env
end

-- ------------------------------------------------------------- pricing

-- What `n` units cost, whether a merchant sells them, and how many the
-- house does not list right now (counted at the dearest price seen, or at
-- the usual price when that is more: they will not cost less). Units asked
-- over three times the usual price (Anomaly.lua A.Dearest) are not on
-- sale: none is paid, and one unit asked 100g moves neither the cost nor
-- the most to pay. nil when the item has no price at all.
local function directTotal(env, item, n)
	if n <= 0 then return 0, false, 0 end
	local b = env.book(item)
	if not b then return nil end
	local auction, short
	if b.levels or b.price then
		local most = ns.Anomaly and ns.Anomaly.Dearest(b.usual)
		local total, left, last, listed, under = 0, n, num(b.usual), b.listed, 0
		for _, l in ipairs(b.levels or {}) do
			if most and l[1] > most then listed = under break end
			local take = math.min(left, l[2])
			total, left, last, under = total + take * l[1], left - take, math.max(last, l[1]), under + l[2]
			if left <= 0 then break end
		end
		if left > 0 then
			if not (most and num(b.price) > most) then
				last = math.max(last, num(b.price))
			elseif not b.levels then
				listed = 0
			end
			if last > 0 then total, left = total + left * last, 0 end
		end
		if left <= 0 then auction, short = total, listed and math.max(0, n - listed) or 0 end
	end
	-- (The house short of them: a merchant has them all, at a price known,
	-- where the units not on sale are only an estimate.)
	local vendor = b.vendor and b.vendor * n
	if vendor and (not auction or short > 0 or vendor <= auction) then
		if b.about then env.about = true end
		return vendor, true, 0
	end
	if auction then return auction, false, short end
	return nil
end

-- Buying `n` units of an essence by way of the other essence of its tier
-- (Disenchant.lua D.EssenceBuy), when that counts for less than buying
-- them as they are (`total`, `short`: directTotal's; the house not
-- listing them all, whenever the other one is there): the other one only
-- at the scan's price levels, all of them on sale, never at a price
-- without units; a lesser left over at what it nets sold (`env.spare`).
-- { way, i, n, cost, wanted, direct }, or nil. The engine's leveling.rs
-- `Pricer::convert`.
function P.Convert(env, item, n, total, short)
	local D = ns.Disenchant
	-- (Called apart: `a and f()` keeps only the first of f's answers.)
	local other, greater
	if D and D.EssencePair then other, greater = D.EssencePair(item) end
	if not other or n <= 0 or not env.book(item) then return nil end
	local b = env.book(other)
	if not (b and b.levels and not b.vendor) then return nil end
	local units = D.EssenceUnits(n, greater)
	local cost, vendor, missing = directTotal(env, other, units)
	if not cost or vendor or missing > 0 then return nil end
	local own = (total and short == 0) and total or nil
	local spare = env.spare and env.spare(greater and other or item) or nil
	local u = D.EssenceBuy(n, greater, own, cost, spare)
	if not u then return nil end
	return { way = greater and "join" or "split", i = other, n = u, cost = cost, wanted = n, direct = own }
end

-- directTotal, an essence bought as the other one of its tier when that
-- costs less (P.Convert): its gold.
local function buyTotal(env, item, n)
	local total, vendor, short = directTotal(env, item, n)
	local cv = P.Convert(env, item, n, total, short)
	if cv then return cv.cost, false, 0 end
	return total, vendor, short
end

local function buyUnit(env, item, batch)
	batch = math.max(1, batch)
	local total = buyTotal(env, item, batch)
	return total and total / batch or nil
end

-- ------------------------------------------------------------ the rule

local function chance(y, g, s)
	if s >= g then return 0 end
	if s < y then return 1 end
	return (g - s) / (g - y)
end

local function expectedCrafts(y, g, from, to)
	local n = 0
	for s = from, to - 1 do
		local p = chance(y, g, s)
		if p <= 0 then return math.huge end
		n = n + 1 / p
	end
	return n
end

-- Where a recipe still to learn is learned, as a path's step has it: `l`
-- "trainer" (from skill `avail`, for `cost`), or "vendor" or "auction" for
-- the item that teaches it (`li`, `fixed` its price); nil when nothing the
-- addon knows says.
local function sourceOf(env, r)
	local skill, cost, world = env.trainer(r)
	if skill then
		local at = P.LearnAt(r.y, nil, skill)
		return { avail = at, l = "trainer", ls = at, fixed = num(cost), cost = cost, world = world or nil }
	end
	local it = env.recipeItem(r)
	if not it then return nil end
	-- Without the skill the item asks, the recipe is counted from where it
	-- turns yellow: never earlier than it can be.
	local at, about = P.LearnAt(r.y, it.skill, nil)
	return { avail = at, l = it.vendor and "vendor" or "auction", ls = it.skill or 0, li = it.item, fixed = it.price, about = about, where = it.where }
end

-- The recipe of a profession that makes an item, while the character knows
-- none that does: the first that can be learned, as a path's step names it
-- ({ id, n, p, y, g, l, ls, li, r }); nil when one is known, and when none
-- says where it is learned. (A path makes some of its materials on the
-- way, a bolt or a cured hide: that recipe comes first too.)
function P.ToMake(slug, item)
	return ns.Memo("make:" .. slug .. ":" .. item, function()
		local env = P.Env(slug)
		local best, src
		for _, r in ipairs(P.Recipes(slug)) do
			if r.out == item and not COOLDOWN[r.id] then
				if env.known(r.id) then return nil end
				local s = sourceOf(env, r)
				if s and (not src or s.avail < src.avail) then best, src = r, s end
			end
		end
		return best and { k = "c", id = best.id, n = best.name, p = best.out, y = best.y, g = best.g, l = src.l, ls = src.ls, li = src.li, r = num(src.fixed) } or nil
	end)
end

-- ------------------------------------------------------------ the path

-- input: slug, name, skill, cap, level, recipes (P.Recipes), target.
-- Returns the path in the shape the app sends (Leveling.lua reads both).
-- `pause`: called between two pieces of the work, to spread it over frames.
function P.Plan(input, env, pause)
	pause = pause or function() end
	local target = math.min(num(input.target) > 0 and num(input.target) or MAX_SKILL, MAX_SKILL)
	local from = math.min(math.max(num(input.skill), 1), target)
	local guide = ns.RankGuide or { ranks = {}, professions = {}, notes = {} }
	local how = guide.professions and guide.professions[input.slug] or {}

	-- ---------------------------------------------------------- ranks
	local ranks = {}
	for _, r in ipairs(guide.ranks or {}) do
		local o = how[r.key]
		local rank = { key = r.key, cap = r.cap, level = (o and o.level) or r.level, from = (o and o.from) or r.from }
		rank.level = env.rankLevel and env.rankLevel(rank) or rank.level
		ranks[#ranks + 1] = rank
	end
	table.sort(ranks, function(a, b) return a.cap < b.cap end)
	local cap = num(input.cap)
	local reach = #ranks == 0 and target or cap
	local toLearn, stop = {}, ""
	for _, r in ipairs(ranks) do
		if r.cap > cap then
			if reach >= target then break end
			if num(input.level) < r.level then
				stop = P.RankStop(r, num(input.level), reach)
				break
			end
			toLearn[#toLearn + 1] = { rank = r, before = reach }
			reach = r.cap
		end
	end
	local goal = math.min(target, math.max(reach, from))

	-- -------------------------------------------------------- recipes
	-- Where each recipe comes from and the first skill it can be used at.
	-- Recipes that would give points and the path cannot use: why, and the
	-- first skill they would be used at.
	local sources, unknown, unusable = {}, 0, {}
	for n, r in ipairs(input.recipes) do
		if n % 16 == 0 then pause() end
		if r.known or env.known(r.id) then
			sources[r.id] = { avail = 0, l = "known", fixed = 0 }
		else
			sources[r.id] = sourceOf(env, r)
			if not sources[r.id] and r.g > from then
				unknown = unknown + 1
				unusable[#unusable + 1] = { r = r, why = "unknown", at = r.y }
			end
		end
	end
	local makers = {}
	for _, r in ipairs(input.recipes) do
		if r.out > 0 then
			makers[r.out] = makers[r.out] or {}
			table.insert(makers[r.out], r)
		end
	end
	local function usable(r) return not COOLDOWN[r.id] and #r.r > 0 end

	local unit
	-- The recipe to make `item` with at skill `at` and the cost per unit.
	local function makeUnit(item, at, batch, depth, user)
		if depth == 0 then return nil end
		local best, with
		for _, q in ipairs(makers[item] or {}) do
			local src = sources[q.id]
			if q.id ~= user and usable(q) and src and src.avail <= at then
				local crafts = math.max(1, math.ceil(batch / q.yield))
				local total, ok = 0, true
				for _, g in ipairs(q.r) do
					local u = unit(g[1], at, crafts * num(g[2]), depth - 1, q.id)
					if not u then ok = false break end
					total = total + u * num(g[2])
				end
				if ok and (not best or total / q.yield < best) then best, with = total / q.yield, q end
			end
		end
		return best, with
	end
	-- The cheapest way to have a unit: its cost, and the recipe when that
	-- way is making it.
	function unit(item, at, batch, depth, user)
		local buy = buyUnit(env, item, batch)
		local make, with = makeUnit(item, at, batch, depth, user)
		if buy and make and make < buy then return make, with end
		if buy then return buy, nil end
		if make then return make, with end
		return nil
	end
	-- What a unit of a product brings at a merchant and at the house, and
	-- how many the house takes: less those the character has to sell already
	-- (held, or on sale), which take their place. A path worked out again
	-- with the bags full of a product counts on no more of it than before.
	local mine = env.mine or env.have
	local function outlets(item)
		if item <= 0 then return 0, 0, 0 end
		local vendor = math.max(0, num(env.vendorSell(item)))
		local net, takes = env.resale(item)
		if not net or net <= vendor then return vendor, 0, 0 end
		takes = math.max(0, takes - math.max(0, math.floor(num(mine(item)))))
		if takes == 0 then return vendor, 0, 0 end
		return vendor, net, takes
	end

	local options, missing = {}, 0
	for _, r in ipairs(input.recipes) do
		pause()
		local src = sources[r.id]
		if src and src.avail < goal and r.g > math.max(from, src.avail) and #r.r > 0 and COOLDOWN[r.id] then
			unusable[#unusable + 1] = { r = r, why = "cooldown", at = math.max(src.avail, from) }
		elseif src and usable(r) and src.avail < goal and r.g > math.max(from, src.avail) then
			local at = math.max(src.avail, from)
			local curve, lacks = {}, {}
			for i, n in ipairs(GRID) do
				local cost = 0
				for _, g in ipairs(r.r) do
					local units = n * num(g[2])
					local u = unit(g[1], at, units, MAKE_DEPTH, r.id)
					if u then
						cost = cost + u * units
					elseif i == 1 then
						lacks[#lacks + 1] = g[1]
					end
				end
				curve[#curve + 1] = cost
			end
			local vendor, auction, takes = outlets(r.out)
			local o = { r = r, src = src, avail = at, fixed = src.fixed, curve = curve, vendor = vendor, auction = auction, cap = takes, per = r.yield }
			if #lacks > 0 then
				-- A material has no price: this recipe goes on only where no
				-- priced one does, its products counted for nothing.
				o.np, o.vendor, o.auction, o.cap = lacks, 0, 0, 0
				missing = missing + 1
				unusable[#unusable + 1] = { r = r, why = "price", item = lacks[1], at = at }
			end
			options[#options + 1] = o
		end
	end
	-- What the first `n` crafts cost net of what their products bring: the
	-- house takes `cap` units at its price, a merchant the others (never
	-- for more than the materials cost). Each craft also counts its time.
	local function net(o, n)
		local materials
		if n <= GRID[1] then
			materials = o.curve[1] * n
		elseif n >= GRID[#GRID] then
			materials = o.curve[#GRID] * n / GRID[#GRID]
		else
			for i = 2, #GRID do
				if GRID[i] >= n then
					local lo, hi = GRID[i - 1], GRID[i]
					materials = o.curve[i - 1] + (o.curve[i] - o.curve[i - 1]) * (n - lo) / (hi - lo)
					break
				end
			end
		end
		local units = o.per * n
		return math.max(0, materials - units * o.vendor) - math.max(0, o.auction * RESALE_SURE - o.vendor) * math.min(o.cap, units) + (CRAFT_EFFORT + (o.np and NO_PRICE_CRAFT or 0)) * n
	end
	-- What the stretch from a to b costs on a recipe as the first pass
	-- prices it (crafts counted from the first skill it can be used at):
	-- with the time of the crafts, in gold alone, and its crafts. nil when
	-- it cannot take the whole stretch.
	local function stretchOn(o, a, b)
		if o.avail > a or o.r.g < b then return nil end
		local before, n = expectedCrafts(o.r.y, o.r.g, o.avail, a), expectedCrafts(o.r.y, o.r.g, a, b)
		if before == math.huge or n == math.huge then return nil end
		local withTime = net(o, before + n) - net(o, before)
		return withTime, withTime - CRAFT_EFFORT * n, n
	end

	-- ------------------------------------- first pass: the stretches
	local span = goal - from
	local best, via = { [0] = 0 }, {}
	for i = 1, span do best[i] = math.huge end
	local runs = {}
	-- (`cost`: what the crafts of the run so far cost, net.)
	for k = 1, #options do runs[k] = { start = math.huge, startAt = 0, crafts = 0, points = 0, cost = 0 } end
	for i = 0, span - 1 do
		local s = from + i
		if i % 6 == 0 then pause() end
		for k, o in ipairs(options) do
			if o.avail <= s and o.r.g > s then
				local run = runs[k]
				local weight = o.np and NO_PRICE_POINT or 0
				local soFar = run.cost + weight * run.points
				if best[i] < math.huge and best[i] - soFar < run.start then
					run.start, run.startAt = best[i] - soFar, i
				end
				run.crafts, run.points = run.crafts + 1 / chance(o.r.y, o.r.g, s), run.points + 1
				run.cost = net(o, run.crafts)
				local total = run.start + run.cost + weight * run.points + o.fixed + STEP_EFFORT
				if total < best[i + 1] then
					best[i + 1] = total
					via[i + 1] = { k, run.startAt }
				end
			end
		end
	end
	local last = span
	while last > 0 and best[last] == math.huge do last = last - 1 end
	local stretches, i = {}, last
	while i > 0 do
		local v = via[i]
		if not v then break end
		local top = stretches[#stretches]
		-- Two stretches in a row on one recipe are one.
		if top and top[1] == v[1] and top[2] == from + i then
			top[2] = from + v[2]
		else
			stretches[#stretches + 1] = { v[1], from + v[2], from + i }
		end
		i = v[2]
	end
	local ordered, onPath = {}, {}
	for k = #stretches, 1, -1 do
		ordered[#ordered + 1] = stretches[k]
		onPath[options[stretches[k][1]].r.id] = true
	end
	local reached = from + last

	-- The best other recipes for a stretch (those that can take all of it,
	-- by what they would cost more, the time of the crafts counted; at most
	-- three), and the recipes that give points there and could not be used.
	local function alternatives(k, a, b, first, crafts)
		local chosen = options[k]
		if chosen.np then return {} end -- nothing priced goes here
		local ownTime, ownGold = stretchOn(chosen, a, b)
		if not ownTime then return {} end
		local ownFixed = first and chosen.fixed or 0
		local found = {}
		for _, o in ipairs(options) do
			if o.r.id ~= chosen.r.id and not o.np then
				local time, gold, n = stretchOn(o, a, b)
				if time then
					local fixed = onPath[o.r.id] and 0 or o.fixed
					n = math.max(1, math.ceil(n - 1e-9))
					found[#found + 1] = { by = (time + fixed) - (ownTime + ownFixed), id = o.r.id, name = o.r.name,
						extra = math.floor((gold + fixed) - (ownGold + ownFixed) + 0.5), crafts = n, more = n - crafts, recipe = math.floor(fixed + 0.5) }
				end
			end
		end
		table.sort(found, function(x, y) if x.by ~= y.by then return x.by < y.by end return x.name < y.name end)
		local out = {}
		for i = 1, math.min(3, #found) do out[i] = found[i] end
		return out
	end
	local function excluded(a, b, chosen)
		local found, seen = {}, { [chosen] = true }
		for _, u in ipairs(unusable) do
			if u.at < b and u.r.g > a and not seen[u.r.id] then
				seen[u.r.id] = true
				local top = math.min(u.r.g, b)
				found[#found + 1] = { cover = top - math.min(math.max(u.at, a), top), id = u.r.id, name = u.r.name, why = u.why, item = u.item }
			end
		end
		table.sort(found, function(x, y) if x.cover ~= y.cover then return x.cover > y.cover end return x.name < y.name end)
		local out = {}
		for i = 1, math.min(5, #found) do out[i] = found[i] end
		return out
	end

	-- ----------------------------------- second pass: real quantities
	local have, bought, order, madeBy, learned, steps = {}, {}, {}, {}, {}, {}
	local function stock(item)
		if have[item] == nil then have[item] = math.max(0, num(env.have(item))) end
		return have[item]
	end
	local obtain
	-- Gets `quantity` of an item for a step: from what is there, then by
	-- making it when that is cheaper, then by buying it.
	function obtain(step, item, quantity, perCraft, forItem, at, depth, user)
		local line = { item, quantity, 0, 0, 0, 0, "auction", forItem or 0, env.name(item), per = perCraft }
		local there = math.min(stock(item), quantity)
		if there > 0 then
			have[item] = have[item] - there
			line[3] = there
			local owed = there
			for _, index in ipairs(madeBy[item] or {}) do
				local c = steps[index]
				local free = math.min(c.made - c.kept, owed)
				c.kept, owed = c.kept + free, owed - free
			end
		end
		local need = quantity - there
		if need == 0 then
			step.m[#step.m + 1] = line
			return
		end
		local buy = buyUnit(env, item, need)
		local make, with = makeUnit(item, at, need, depth, user)
		if make and (not buy or make < buy) then
			-- Made on the way: the line has no cost of its own, its
			-- materials, listed after it, do.
			line[7], line.with = "craft", with.name
			step.m[#step.m + 1] = line
			local crafts = math.max(1, math.ceil(need / with.yield))
			for _, g in ipairs(with.r) do obtain(step, g[1], crafts * num(g[2]), 0, item, at, depth - 1, with.id) end
			local made = math.floor(crafts * with.yield)
			if made > need then have[item] = stock(item) + made - need end
			return
		end
		-- Bought: the units after those the path already took of the item.
		local e = bought[item]
		if not e then
			e = { n = 0, short = 0, total = 0, vendor = false }
			bought[item] = e
			order[#order + 1] = item
		end
		local before, _, beforeShort = buyTotal(env, item, e.n)
		local after, vendor, afterShort = buyTotal(env, item, e.n + need)
		before, beforeShort = before or 0, beforeShort or 0
		if after == nil then line.np, e.np = true, true end
		after, afterShort = after or before, afterShort or (beforeShort + need)
		-- (An essence's gold moves by whole units of the other one of its
		-- tier: never less for more units. Bought the other way before and
		-- as it is now, the units the house does not list are counted on
		-- the whole quantity: never more of them than this line buys; the
		-- engine's leveling.rs `obtain`.)
		local cost, short = math.max(0, after - before), math.min(need, math.max(0, afterShort - beforeShort))
		e.n, e.short, e.total, e.vendor = e.n + need, e.short + short, e.total + cost, vendor and true or false
		line[4], line[5], line[6], line[7] = need, short, math.floor(cost + 0.5), vendor and "vendor" or "auction"
		step.m[#step.m + 1] = line
	end

	for _, st in ipairs(ordered) do
		pause()
		local o = options[st[1]]
		-- A stretch that crosses the cap of a rank is cut there.
		local cuts = { st[2] }
		for _, t in ipairs(toLearn) do
			if t.before > st[2] and t.before < st[3] then cuts[#cuts + 1] = t.before end
		end
		cuts[#cuts + 1] = st[3]
		for w = 1, #cuts - 1 do
			local a, b = cuts[w], cuts[w + 1]
			if a < b then
				local expected = expectedCrafts(o.r.y, o.r.g, a, b)
				local crafts = math.max(1, math.ceil(expected - 1e-9))
				local step = {
					k = "c", id = o.r.id, n = o.r.name, a = a, b = b, y = o.r.y, g = o.r.g, x = crafts, c = 0, r = 0, v = 0,
					l = o.src.l, ls = o.src.ls or 0, li = o.src.li or 0, p = o.r.out, made = 0, kept = 0, ah = 0, ve = 0, m = {}, t = {},
					src = o.src, np = o.np,
				}
				local first = not learned[o.r.id]
				if first then
					learned[o.r.id] = true
					step.r = math.floor(o.fixed + 0.5)
				elseif o.src.l ~= "known" then
					step.l, step.src = "known", { l = "known" }
				end
				step.alts, step.unused = alternatives(st[1], a, b, first, crafts), excluded(a, b, o.r.id)
				for _, g in ipairs(o.r.r) do obtain(step, g[1], crafts * num(g[2]), num(g[2]), nil, a, MAKE_DEPTH, o.r.id) end
				for _, m in ipairs(step.m) do step.c = step.c + m[6] end
				if o.r.out > 0 then
					step.made = math.floor(crafts * o.r.yield)
					have[o.r.out] = stock(o.r.out) + step.made
					madeBy[o.r.out] = madeBy[o.r.out] or {}
					table.insert(madeBy[o.r.out], #steps + 1)
				end
				steps[#steps + 1] = step
			end
		end
	end

	-- The essences held that give, converted, the other one of their tier
	-- the path would buy: their gold comes off its cost, from the first
	-- lines that buy it, and what is left is bought from the cheapest
	-- again. (The lines keep what they lack: the list to buy takes those
	-- off as the bags are then, Leveling.lua L.FromHeld.) The engine's
	-- leveling.rs `from_held`.
	local D = ns.Disenchant
	for _, item in ipairs(order) do
		local e = bought[item]
		local other, greater
		if D and D.EssencePair and D.EssenceHeld and e.n > 0 and not (e.np or e.vendor) then other, greater = D.EssencePair(item) end
		if other then
			local spare = math.max(0, num(env.have(other)))
			for _, c in ipairs(steps) do
				for _, m in ipairs(c.m) do if m[1] == other then spare = spare - m[2] end end
			end
			local own, left = env.book(item), env.spare and env.spare(item)
			local _, _, covers = D.EssenceHeld(e.n, greater, spare, env.spare and env.spare(other), own and own.price, left, function()
				local total, _, short = directTotal(env, item, e.n)
				return P.Convert(env, item, e.n, total, short) ~= nil
			end)
			local given, at = covers or 0, 0
			for _, c in ipairs(covers and steps or {}) do
				for _, m in ipairs(c.m) do
					if m[1] == item and m[4] > 0 then
						local take = math.min(given, m[4])
						given = given - take
						local n = m[4] - take
						local cost = n > 0 and math.max(0, num((buyTotal(env, item, at + n))) - num((buyTotal(env, item, at)))) or 0
						at = at + n
						c.c = c.c - m[6]
						m[6] = math.floor(cost + 0.5)
						c.c = c.c + m[6]
					end
				end
			end
		end
	end

	-- What the steps made and no later step used is sold.
	local taken = {}
	for _, c in ipairs(steps) do
		if c.p > 0 then
			local free = c.made - c.kept
			local vendor, auction, takes = outlets(c.p)
			local used = taken[c.p] or 0
			c.ah = math.min(free, math.max(0, takes - used))
			taken[c.p] = used + c.ah
			c.ve = vendor > 0 and (free - c.ah) or 0
			c.v = c.ah * auction + c.ve * vendor
			-- What they would bring at the house's price of today, if they
			-- all sold: said beside the sure figure, not counted.
			local ask = env.ask and env.ask(c.p)
			if ask and free > 0 and free * ask > c.v then c.all = free * ask end
		end
	end

	-- --------------------------------------------------- the result
	local path = {
		own = true, name = input.name, from = from, to = reached, target = target, crafts = 0, cost = 0, recipes = 0, back = 0, net = 0, fees = 0, unread = 0,
		at = num(env.at), source = env.source, market = env.market, stop = stop, notes = {}, steps = {}, buy = {}, unknown = unknown, missing = missing,
	}
	for _, c in ipairs(steps) do
		path.crafts, path.cost, path.recipes, path.back = path.crafts + c.x, path.cost + c.c, path.recipes + c.r, path.back + c.v
		path.all = (path.all or 0) + (c.all or c.v)
		for _, id in ipairs(c.np or {}) do
			path.np = path.np or {}
			if not path.np[id] then
				path.np[id] = true
				path.np[#path.np + 1] = id
			end
		end
		c.alt = (not c.np or #c.unused > 0) and P.AltLine(c.alts, c.unused, env) or nil
		c.t = P.CraftLines(c, env)
		c.t[#c.t + 1] = c.alt
		c.src = nil
	end
	path.net = path.cost + path.recipes - path.back
	-- Each rank right before the first craft that needs it, with what its
	-- trainer asks when the window was read.
	local ranksDue = {}
	for k, t in ipairs(toLearn) do
		-- (The next rank even where the path stops before it: when it can be
		-- learned and where is known all the same.)
		if k == 1 or reached > t.before or (reached == t.before and reached < target) then
			local r = P.RankStep(input.slug, t.rank, math.max(t.before, from), env, t.before)
			ranksDue[#ranksDue + 1] = r
			if r.fk then path.fees = path.fees + num(r.fee) else path.unread = path.unread + 1 end
		end
	end
	local ri = 1
	for _, c in ipairs(steps) do
		while ranksDue[ri] and ranksDue[ri].a <= c.a do
			path.steps[#path.steps + 1] = ranksDue[ri]
			ri = ri + 1
		end
		path.steps[#path.steps + 1] = c
	end
	while ranksDue[ri] do
		path.steps[#path.steps + 1] = ranksDue[ri]
		ri = ri + 1
	end
	table.sort(order, function(a, b) return a < b end)
	for _, item in ipairs(order) do
		local e = bought[item]
		if e.n > 0 and not e.np then
			-- (An essence bought as the other one of its tier: its gold, and how.)
			local total, _, short = directTotal(env, item, e.n)
			local cv = P.Convert(env, item, e.n, total, short)
			if cv then
				path.buy[#path.buy + 1] = { item, e.n, 0, cv.cost, false, env.name(item), cv }
			else
				path.buy[#path.buy + 1] = { item, e.n, e.short, math.floor(e.total + 0.5), e.vendor, env.name(item) }
			end
		end
	end

	-- Why the path ends where it does, and what would take it further
	-- (`visit`: the trainer's list, never read).
	local read = env.trainerRead() or (env.lessons and env.lessons())
	path.visit = not read or nil
	if input.closed and #steps == 0 then
		path.stop = T("Apri la professione una volta: leggo le sue ricette e calcolo il percorso.", "Open the profession once: I read its recipes and work out the path.")
	elseif reached < goal and stop == "" then
		path.stop = string.format(read and T("Da %d nessuna ricetta che conosco dà punti.", "From %d no recipe I know of gives points.")
			or T("Da %d nessuna ricetta che conosco dà punti: apri il tuo istruttore, leggo cosa insegna.", "From %d no recipe I know of gives points: open your trainer, I read what they teach."), reached)
	end
	path.notes = P.Notes(path, env)
	return path
end

-- ------------------------------------------------------------ the words

local RANK_NAMES = {
	apprentice = { "Apprendista", "Apprentice" }, journeyman = { "Lavorante", "Journeyman" },
	expert = { "Esperto", "Expert" }, artisan = { "Artigiano", "Artisan" },
}
function P.RankName(key)
	local n = RANK_NAMES[key]
	return n and T(n[1], n[2]) or tostring(key)
end

-- «Il rango Esperto chiede il livello 20 (sei al 19): il percorso si ferma
-- a 150.»
function P.RankStop(rank, level, reach)
	return string.format(T("Il rango %s chiede il livello %d (sei al %d): il percorso si ferma a %d.", "The %s rank asks for level %d (you are %d): the path stops at %d."),
		P.RankName(rank.key), rank.level, level, reach)
end

-- The rank a path stops before at `reach`, for the character's level does
-- not open it yet: { key, cap, level }, and that level; nil without one.
function P.StopRank(slug, reach)
	local guide = ns.RankGuide or {}
	local how = guide.professions and guide.professions[slug] or {}
	local level = UnitLevel and tonumber((UnitLevel("player"))) or 0
	local env = P.Env(slug)
	for _, r in ipairs(guide.ranks or {}) do
		local o = how[r.key]
		if r.cap > reach and level > 0 then
			local rank = { key = r.key, cap = r.cap, level = (o and o.level) or r.level, from = (o and o.from) or r.from }
			rank.level = env.rankLevel(rank) or rank.level
			if level < rank.level then return rank, level end
			break
		end
	end
	return nil
end

-- Why a path of the app stops at `reach`, from what the addon knows: a rank
-- the character's level does not open yet, else no recipe it knows of.
function P.StopText(slug, reach)
	local rank, level = P.StopRank(slug, reach)
	if rank then return P.RankStop(rank, level, reach) end
	return string.format(T("Da %d nessuna ricetta che conosco dà punti.", "From %d no recipe I know of gives points."), reach)
end

-- The sentences of a step of the app's path, written here from its figures
-- (the app's own are in another language: Leveling.lua L.Spoken).
function P.Sentences(s, slug)
	local env = P.Env(slug)
	if s.k == "r" then return P.RankStep(slug, { key = s.rank, cap = num(s.b), level = num(s.lv), from = num(s.fs) }, num(s.a), env, num(s.a)).t end
	if s.k ~= "c" then return {} end
	local m = {}
	for i, x in ipairs(type(s.m) == "table" and s.m or {}) do
		m[i] = { num(x[1]), num(x[2]), num(x[3]), num(x[4]), num(x[5]), num(x[6]), x[7], x[8], x[9], with = x[9] }
	end
	return P.CraftLines({ a = num(s.a), b = num(s.b), y = num(s.y), g = num(s.g), x = num(s.x), m = m, c = num(s.c), r = num(s.r), v = num(s.v),
		p = num(s.p), made = num(s.made), kept = num(s.kept), ah = num(s.ah), ve = num(s.ve),
		src = { l = s.l, ls = num(s.ls), cost = num(s.r) > 0 and num(s.r) or nil, fixed = num(s.r), li = num(s.li) } }, env)
end

-- A rank step in the shape the app sends (`before`: the cap it lifts,
-- to find its line in the trainer's window). `fee`, `fk`: what the trainer
-- asks for it and whether that is known (a book's or a quest's rank asks
-- nothing of the trainer).
function P.RankStep(slug, rank, at, env, before)
	local guide = ns.RankGuide or {}
	local how = guide.professions and guide.professions[slug] and guide.professions[slug][rank.key]
	local faction = env.faction and env.faction() or ""
	local places, listed = {}, {}
	for _, p in ipairs(how and how.places or {}) do
		if p[1] == "both" or p[1] == faction or faction == "" then
			places[#places + 1] = p
			listed[#listed + 1] = p[4] ~= "" and string.format("%s, %s (%s)", p[2], p[3], p[4]) or string.format("%s, %s", p[2], p[3])
		end
	end
	local name = P.RankName(rank.key)
	local lines = {
		rank.level > 1 and string.format(T("%s (fino a %d): dal livello %d, da abilità %d.", "%s (up to %d): from level %d, from skill %d."), name, rank.cap, rank.level, rank.from)
			or string.format(T("%s (fino a %d).", "%s (up to %d)."), name, rank.cap),
	}
	local where = table.concat(listed, "; ")
	if how and how.how == "book" then
		lines[#lines + 1] = string.format(T("Si impara da un libro venduto da un mercante, «%s»: %s.", "Learned from a book sold by a merchant, “%s”: %s."), tostring(how.what), where)
	elseif how and how.how == "quest" then
		lines[#lines + 1] = string.format(T("Si impara con la missione «%s»: %s.", "Learned with the quest “%s”: %s."), tostring(how.what), where)
		if type(how.needs) == "table" and #how.needs > 0 then
			local needs = {}
			for _, n in ipairs(how.needs) do needs[#needs + 1] = string.format("%d × %s", n[2], n[1]) end
			lines[#lines + 1] = string.format(T("La missione chiede: %s.", "The quest asks for: %s."), table.concat(needs, ", "))
		end
	elseif where ~= "" then
		lines[#lines + 1] = string.format(T("Dall'istruttore: %s.", "From the trainer: %s."), where)
	else
		lines[#lines + 1] = T("Da un istruttore della professione.", "From a trainer of the profession.")
	end
	local fee, known = 0, true
	if not how or how.how == "trainer" then
		fee = ns.Trainer and ns.Trainer.RankFee and ns.Trainer.RankFee(slug, rank, before) or nil
		local world = fee == nil and env.rank and env.rank(rank) or nil
		fee = fee or world
		known = fee ~= nil
		lines[#lines + 1] = world and string.format(T("All'istruttore costa %s (dal catalogo del mondo).", "At the trainer it costs %s (from the world catalogue)."), money(fee))
			or known and string.format(T("All'istruttore costa %s (letto nella sua finestra).", "At the trainer it costs %s (read in the trainer's window)."), money(fee))
			or T("Il prezzo dell'istruttore non è ancora noto: aprilo e lo leggo.", "The trainer's price is not known yet: open the trainer and it is read.")
	end
	local note = guide.notes and guide.notes[rank.key]
	if note then lines[#lines + 1] = T(note[1], note[2]) end
	return { k = "r", rank = rank.key, n = name, a = at, b = rank.cap, lv = rank.level, fs = rank.from, how = how and how.how or "trainer", basis = "guides", places = places, t = lines,
		fee = fee or 0, fk = known }
end

-- The alternatives a stretch weighed and the recipes it could not use, in
-- one sentence, in the app's words: «Alternative considerate: B +5s; C
-- +10s, 3 creazioni in più. Non usabili qui: S (manca il prezzo di Sale).»
local function signed(c)
	c = math.floor(num(c) + 0.5)
	return (c < 0 and "-" or "+") .. ns.Money(math.abs(c))
end
function P.AltLine(alts, out, env)
	local text
	if #(alts or {}) == 0 then
		text = T("Alternative considerate: nessun'altra ricetta nota fa tutto questo tratto.", "Alternatives considered: no other known recipe takes all of this stretch.")
	else
		local parts = {}
		for _, a in ipairs(alts) do
			local p = tostring(a.name) .. " " .. (a.extra == 0 and T("stesso costo", "same cost") or signed(a.extra))
			if a.more > 0 then
				p = p .. ", " .. string.format(a.more == 1 and T("%d creazione in più", "%d more craft") or T("%d creazioni in più", "%d more crafts"), a.more)
			elseif a.more < 0 then
				p = p .. ", " .. string.format(a.more == -1 and T("%d creazione in meno", "%d fewer craft") or T("%d creazioni in meno", "%d fewer crafts"), -a.more)
			end
			if num(a.recipe) > 0 then p = p .. " " .. string.format(T("(ricetta %s compresa)", "(recipe %s included)"), money(a.recipe)) end
			parts[#parts + 1] = p
		end
		text = T("Alternative considerate: ", "Alternatives considered: ") .. table.concat(parts, "; ") .. "."
	end
	if #(out or {}) > 0 then
		local parts = {}
		for _, x in ipairs(out) do
			local why
			if x.why == "price" then
				why = string.format(T("manca il prezzo di %s", "no price for %s"), x.item and env and env.name and env.name(x.item) or "?")
			elseif x.why == "cooldown" then
				why = T("tempo di ricarica lungo", "long cooldown")
			else
				why = T("non so dove si impara", "where it is learned is not known")
			end
			parts[#parts + 1] = string.format("%s (%s)", tostring(x.name), why)
		end
		text = text .. " " .. T("Non usabili qui: ", "Not usable here: ") .. table.concat(parts, ", ") .. "."
	end
	return text
end

local COLOURS = { [0] = { "arancione", "orange" }, [1] = { "gialla", "yellow" }, [2] = { "verde", "green" }, [3] = { "grigia", "grey" } }
local function colourOf(y, g, s)
	if s >= g then return 3 end
	if s < y then return 0 end
	if s < y + math.floor((g - y) / 2) then return 1 end
	return 2
end

-- «manca il prezzo di Goldthorn», «mancano i prezzi di Goldthorn, Liferoot
-- e altri 2»: the materials no price is known of (item numbers).
function P.LacksText(items, name)
	local shown = {}
	for i = 1, math.min(2, #items) do shown[i] = tostring(name(items[i])) end
	local more = #items - #shown
	if #items == 1 then return string.format(T("manca il prezzo di %s", "no price for %s"), shown[1]) end
	return string.format(more == 0 and T("mancano i prezzi di %s", "no prices for %s") or T("mancano i prezzi di %s e altri %d", "no prices for %s and %d more"), table.concat(shown, ", "), more)
end

-- «98 non in vendita ora, di solito a 1s 02c l'uno»: the units of a
-- material the house does not list, with its usual price where it is known;
-- those listed only over three times it (A.Dearest) are said as such.
function P.ShortText(item, n, env)
	local b = env.book(item)
	local usual = b and tonumber(b.usual)
	if not usual then return string.format(T("%d non in vendita ora", "%d not on sale now"), n) end
	local most, dear = ns.Anomaly and ns.Anomaly.Dearest(usual), not b.levels and num(b.price) or 0
	for _, l in ipairs(b.levels or {}) do dear = l[1] end
	if most and dear > most then
		return string.format(T("%d solo a più di tre volte il prezzo solito di %s", "%d only at over three times the usual price of %s"), n, money(usual))
	end
	return string.format(T("%d non in vendita ora, di solito a %s l'uno", "%d not on sale now, usually %s each"), n, money(usual))
end

-- A craft step's sentences, as the app writes them.
function P.CraftLines(c, env)
	local lines, points = {}, c.b - c.a
	lines[#lines + 1] = ns.Words(T("Da %d a %d: circa %d creazioni (%d %s).", "From %d to %d: about %d crafts (%d %s)."), c.a, c.b, c.x, points,
		points == 1 and T("punto", "point") or T("punti", "points"))
	local first, last = colourOf(c.y, c.g, c.a), colourOf(c.y, c.g, c.b - 1)
	local endChance = math.floor(chance(c.y, c.g, c.b - 1) * 100 + 0.5)
	if last == 0 then
		lines[#lines + 1] = T("Arancione per tutto il tratto: ogni creazione dà un punto.", "Orange all the way: every craft gives a point.")
	elseif first == 0 then
		lines[#lines + 1] = string.format(T("Arancione fino a %d, poi %s: la probabilità di un punto scende fino al %d%% a %d.", "Orange up to %d, then %s: the chance of a point falls to %d%% at %d."),
			c.y, T(COLOURS[last][1], COLOURS[last][2]), endChance, c.b - 1)
	else
		lines[#lines + 1] = string.format(T("Non più arancione: la probabilità di un punto va dal %d%% al %d%%.", "No longer orange: the chance of a point goes from %d%% to %d%%."),
			math.floor(chance(c.y, c.g, c.a) * 100 + 0.5), endChance)
	end
	local src = c.src or {}
	if src.l == "trainer" and src.world then
		lines[#lines + 1] = src.cost and string.format(T("La ricetta: dall'istruttore da abilità %d (%s), dal catalogo del mondo.", "The recipe: from the trainer from skill %d (%s), from the world catalogue."), src.ls, money(src.cost))
			or string.format(T("La ricetta: dall'istruttore da abilità %d, dal catalogo del mondo.", "The recipe: from the trainer from skill %d, from the world catalogue."), src.ls)
	elseif src.l == "trainer" then
		lines[#lines + 1] = src.cost and string.format(T("La ricetta: dall'istruttore da abilità %d (%s), letto nella sua finestra.", "The recipe: from the trainer from skill %d (%s), read in the trainer's window."), src.ls, money(src.cost))
			or string.format(T("La ricetta: dall'istruttore da abilità %d, letto nella sua finestra.", "The recipe: from the trainer from skill %d, read in the trainer's window."), src.ls)
	elseif src.l == "vendor" or src.l == "auction" then
		-- A merchant the addon saw: who, and where it noted them.
		local m = src.l == "vendor" and ns.Leveling and ns.Leveling.MerchantOf and ns.Leveling.MerchantOf(src.li) or nil
		lines[#lines + 1] = string.format(T("La ricetta: dall'oggetto «%s», %s %s.", "The recipe: from the item “%s”, %s %s."), env.name(src.li), money(src.fixed),
			m and string.format(T("da %s", "from %s"), m.text) or (src.l == "vendor" and T("da un mercante", "from a merchant") or T("all'asta", "at the auction house")))
		if src.about then
			lines[#lines + 1] = string.format(T("Il gioco non mi dice che abilità chiede: la conto da %d, dove diventa gialla (di solito si impara prima).", "The game does not tell me the skill it asks: I count it from %d, where it turns yellow (it is usually learned earlier)."), c.y)
		end
	end
	local parts = {}
	for _, m in ipairs(c.m) do
		local part, detail = string.format("%d × %s", m[2], tostring(m[9])), {}
		if m[3] > 0 then detail[#detail + 1] = string.format(T("%d li hai", "%d you have"), m[3]) end
		if m[7] == "craft" then
			detail[#detail + 1] = string.format(T("%d li fai con «%s»", "%d made with “%s”"), m[2] - m[3], tostring(m.with))
		elseif m.np then
			detail[#detail + 1] = string.format(T("%d da comprare, prezzo sconosciuto", "%d to buy, price unknown"), m[4])
		elseif m[4] > 0 then
			detail[#detail + 1] = string.format("%d %s %s", m[4], m[7] == "vendor" and T("dal mercante,", "from a merchant,") or T("all'asta,", "at auction,"), money(m[6]))
		end
		if m[5] > 0 and not m.np then detail[#detail + 1] = P.ShortText(m[1], m[5], env) end
		if #detail > 0 then part = part .. " (" .. table.concat(detail, "; ") .. ")" end
		parts[#parts + 1] = part
	end
	lines[#lines + 1] = string.format(T("Materiali: %s. Da comprare: %s.", "Materials: %s. To buy: %s."), table.concat(parts, ", "), money(c.c))
	if c.p > 0 and c.made > 0 then
		local fate = {}
		if c.kept > 0 then fate[#fate + 1] = string.format(T("%d servono a un passo successivo", "%d go into a later step"), c.kept) end
		if c.ah > 0 then fate[#fate + 1] = string.format(T("%d all'asta", "%d to the auction house"), c.ah) end
		if c.ve > 0 then fate[#fate + 1] = string.format(T("%d al mercante", "%d to a merchant"), c.ve) end
		local unsold = c.made - c.kept - c.ah - c.ve
		if unsold > 0 then fate[#fate + 1] = string.format(T("%d senza valore noto", "%d of no known value"), unsold) end
		lines[#lines + 1] = string.format(T("Ne escono %d × %s: %s. Ne ricavi %s.", "It makes %d × %s: %s. You get back %s."), c.made, env.name(c.p), table.concat(fate, ", "), money(c.v))
		if c.all then
			lines[#lines + 1] = string.format(T("All'asta, ai prezzi di oggi, varrebbero %s dopo il taglio: non ci conto, perché quante se ne vendono al giorno lo sa solo l'app.",
				"At the auction house, at today's prices, they would be worth %s after the cut: I do not count on it, because how many sell a day only the app knows."), money(c.all))
		end
	end
	if c.np then
		lines[#lines + 1] = string.format(T("Costo non noto: %s.", "Cost unknown: %s."), P.LacksText(c.np, env.name))
		return lines
	end
	local net = c.c + c.r - c.v
	lines[#lines + 1] = net > 0 and string.format(T("Costo netto %s: %s a punto.", "Net cost %s: %s a point."), money(net), money(net / math.max(1, points)))
		or string.format(T("Si ripaga: ne esci con %s.", "It pays for itself: you come out with %s."), money(-net))
	return lines
end

-- What the whole path rests on, in a few lines (the tooltip of its title).
function P.Notes(path, env)
	local notes = { T("Percorso calcolato in gioco dall'addon, senza l'app.", "Path worked out in the game by the addon, without the app.") }
	if env.source == "scan" then
		notes[#notes + 1] = string.format(T("Prezzi: la tua %s.", "Prices: your %s."), ns.Scan and ns.Scan.AgeText and ns.Scan.AgeText() or "scan")
	elseif env.source == "auctionator" then
		notes[#notes + 1] = T("Prezzi: quelli di Auctionator. Una scansione all'asta li aggiorna e conta quante unità sono in vendita.", "Prices: Auctionator's. A scan at the auction house refreshes them and counts the units on sale.")
	elseif env.source == "app" then
		notes[#notes + 1] = T("Prezzi: quelli dell'app.", "Prices: the app's.")
	elseif env.packed then
		notes[#notes + 1] = T("Prezzi: quelli inclusi nell'addon. Apri la casa d'aste e diventano quelli di oggi.", "Prices: the ones that come with the addon. Open the auction house and they become today's.")
	else
		notes[#notes + 1] = T("Nessun prezzo d'asta: apri la casa d'aste, la scansione parte da sola.", "No auction prices: open the auction house, the scan starts by itself.")
	end
	notes[#notes + 1] = T("I prodotti sono contati al prezzo del mercante: quante se ne vendono al giorno lo sa solo l'app.", "Products are counted at a merchant's price: how many sell a day only the app knows.")
	if num(path.all) > num(path.back) then
		notes[#notes + 1] = string.format(T("Venduti tutti all'asta ai prezzi di oggi varrebbero %s invece di %s: il percorso non ci conta.", "All sold at the auction house at today's prices they would be worth %s instead of %s: the path does not count on it."),
			money(path.all), money(path.back))
	end
	if env.about then
		notes[#notes + 1] = T("Alcuni prezzi dei mercanti sono stimati da quanto il mercante paga l'oggetto: apri un mercante di forniture e diventano i suoi.",
			"Some merchant prices are estimated from what a merchant pays for the item: open a trade supplies merchant and they become the merchant's own.")
	end
	if env.source ~= "none" and env.packed then
		notes[#notes + 1] = T("Dove mancava un prezzo di questa casa d'aste: quelli inclusi nell'addon.", "Where this auction house had no price: the ones that come with the addon.")
	end
	if env.lessons and env.lessons() then
		notes[#notes + 1] = T("Cosa insegnano gli istruttori e a che prezzo: dal catalogo del mondo, finché non apri il tuo.", "What trainers teach and at what price: from the world catalogue, until you open yours.")
	elseif env.trainerRead and not env.trainerRead() then
		notes[#notes + 1] = T("Apri il tuo istruttore: leggo cosa insegna, a che abilità e a che prezzo, e il percorso lo userà.", "Open your trainer: I read what they teach, at which skill and price, and the path will use it.")
	end
	if num(path.unknown) > 0 then
		notes[#notes + 1] = string.format(T("Altre %d ricette non sono contate: si imparano da un oggetto che non ho visto in vendita, o da un istruttore che non hai ancora aperto.",
			"%d more recipes are not counted: they are learned from an item I have not seen on sale, or from a trainer you have not opened yet."), path.unknown)
	end
	if num(path.missing) > 0 then
		notes[#notes + 1] = string.format(T("%d ricette hanno un materiale senza prezzo: le uso solo dove nessun'altra dà punti.", "%d recipes have a material with no price: I use them only where no other gives points."), path.missing)
	end
	if num(path.fees) > 0 then
		notes[#notes + 1] = string.format(T("I ranghi sul percorso costano %s all'istruttore.", "The ranks on the way cost %s at the trainer."), money(path.fees))
	end
	if num(path.unread) > 0 then
		notes[#notes + 1] = string.format(num(path.unread) == 1 and T("Il prezzo dell'istruttore per %d rango non è ancora noto: aprilo e lo leggo.", "The trainer's price of %d rank is not known yet: open the trainer and it is read.")
			or T("Il prezzo dell'istruttore per %d ranghi non è ancora noto: aprilo e lo leggo.", "The trainer's price of %d ranks is not known yet: open the trainer and it is read."), path.unread)
	end
	return notes
end

-- ------------------------------------------------------------ in the game

-- The items a path goes without, as part of what it was worked out from.
local function goneKey(gone)
	local out = {}
	for i, e in pairs(gone or {}) do out[#out + 1] = i .. "=" .. num(e.price) end
	table.sort(out)
	return table.concat(out, ",")
end

-- The path of a profession from what the addon knows now. One whose window
-- was never opened (`closed`) goes by the game's schematics and the
-- trainers' lines, for the game's list of what the character knows is not
-- read yet; without those it still has its ranks. nil for a profession
-- with no recipes, or that the character does not have. Worked out again
-- only when something it rests on changes (skill, scan, recipes known,
-- trainer lines).
-- `pause`: as P.Plan's.
local cache = {}
function P.For(slug, name, pause, gone)
	if not (slug and ns.db and ns.SkillData) then return nil end
	local c = ns.Char and ns.Char()
	if type(c) ~= "table" then return nil end
	local skill, cap
	for _, p in ipairs(type(c.professions) == "table" and c.professions or {}) do
		if ns.ProfessionSlug(p.name) == slug then skill, cap, name = num(p.rank), num(p.max), name or p.name end
	end
	-- The open window knows the skill of this very moment.
	local open = ns.CraftQueue and ns.CraftQueue.open and ns.OpenProfession()
	if open and ns.ProfessionSlug(open.professionName) == slug and tonumber(open.skillLevel) then
		skill, cap = num(open.skillLevel), num(open.maxSkillLevel)
	end
	if not skill or skill <= 0 then return nil end
	local known = 0
	for _ in pairs(type(c.recipes) == "table" and c.recipes or {}) do known = known + 1 end
	local scan = ns.Scan and ns.Scan.Last()
	local trainer = ns.db.trainers and ns.db.trainers[slug]
	local d = ns.AppData and ns.AppData()
	local world = worldLoaded()
	local key = table.concat({ skill, cap, num(c.level), known, scan and num(scan.at) or 0, trainer and num(trainer.at) or 0, d and num(d.generated) or 0,
		ns.MerchantStamp and ns.MerchantStamp() or 0, P.listed or 0, ns.Language and ns.Language() or "", ns.Scan and ns.Scan.Market and ns.Scan.Market() or "",
		-- What was bought and what the mailbox holds change what is to buy.
		ns.Queue and ns.Queue.LogKey and ns.Queue.LogKey() or 0, type(c.seen) == "table" and num(c.seen.mail) or 0, world and 1 or 0, ns.Never and ns.Never.Stamp() or 0, goneKey(gone) }, ":")
	-- (The one that goes without something, kept beside the usual one.)
	local slot = gone and slug .. ":around" or slug
	local hit = cache[slot]
	-- Same facts, same path; but one worked out while the game had not yet
	-- sent an item's name or price is worked out again a little later.
	local again = hit and hit.key == key and hit.pending and hit.tries < MAX_TRIES and ns.Now() - hit.at >= RETRY
	if again and not pause and ns.Later and not ns.InCombat() then
		-- (In the next frames: whoever asks has what is known so far. Asked
		-- once a try.)
		if hit.asked ~= hit.tries then
			hit.asked = hit.tries
			ns.Later("later", function(wait) P.For(slug, name, wait, gone) end)
		end
		return cache[slot].path
	end
	if hit and hit.key == key and not again then return hit.path end
	local recipes = P.Recipes(slug)
	local closed = #recipes == 0
	if closed then
		-- (Mining's recipes are its smelts: until its window is opened, it
		-- goes by its route, Gather.lua.)
		if not (type(ns.SkillData.lines) == "table" and ns.SkillData.lines[slug]) or slug == "mining" then return nil end
		recipes = P.Unopened(slug)
	end
	-- What the player never wants offered is neither made nor bought.
	local never = 0
	if ns.Never and next(ns.Never.Items()) ~= nil then
		local allowed = {}
		for _, r in ipairs(recipes) do
			if ns.Never.InRecipe(r) then never = never + 1 else allowed[#allowed + 1] = r end
		end
		recipes = allowed
	end
	-- (The items that teach a recipe are looked for in the whole scan.)
	if pause then
		recipeItems(pause)
		pause()
	end
	local env = P.Env(slug, gone)
	local path = P.Plan({ slug = slug, name = name or slug, skill = skill, cap = cap, level = num(c.level), recipes = recipes, closed = closed }, env, pause)
	path.closed = closed or nil
	local names = {}
	for i, e in pairs(gone or {}) do if not e.price then names[#names + 1] = env.name(i) end end
	table.sort(names)
	if names[1] then
		path.around = table.concat(names, ", ")
		path.notes[#path.notes + 1] = string.format(T("Nessuno vende %s a un prezzo giusto: il percorso passa a un'altra ricetta.", "Nobody sells %s at a fair price: the path takes another recipe."), path.around)
	end
	if never > 0 then
		path.notes[#path.notes + 1] = string.format(T("Ricette lasciate fuori perché usano un oggetto che non vuoi più vedere: %d.", "Recipes left out because they use an item you never want offered: %d."), never)
	end
	if closed then
		table.insert(path.notes, 2, T("Non so ancora quali ricette conosci: apri la professione una volta e il percorso parte da quelle.", "I do not know yet which recipes you know: open the profession once and the path starts from them."))
	end
	cache[slot] = { key = key, path = path, pending = env.pending == true, at = ns.Now(), tries = again and hit.tries + 1 or 0 }
	return path
end

-- The recipes the window lists have changed (a profession was opened).
function P.Listed()
	P.listed = (P.listed or 0) + 1
end

-- ------------------------------------------- where recipes come from

-- What the game client says of where a recipe comes from
-- (C_TradeSkillUI.GetRecipeSourceText: "Vendor: …", "Drop: …"), for the
-- recipes the open profession window lists and the character has not
-- learned: kept as the client says it (colours, icons and line breaks
-- aside), each recipe read once, at most P.MAX_SOURCES of them. Shown as
-- it is on the recipe item's tooltip (RecipeItems.lua) and on a step of
-- the path still to learn (Leveling.lua); the desktop app decodes them
-- (`sources`) for its Recipes to buy.
-- No analysis: the text is the game's.
P.MAX_SOURCES = 600

-- The client's text, plain: colours, icons and links' brackets out, its
-- lines joined by "; " (ns.Plain cuts it at 200 characters).
function P.SourceText(text)
	if type(text) ~= "string" or (ns.Secret and ns.Secret(text)) then return nil end
	local s = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|n", "\n")
	local parts = {}
	for line in s:gmatch("[^\r\n]+") do
		line = line:gsub("^%s+", ""):gsub("%s+$", "")
		if line ~= "" then parts[#parts + 1] = line end
	end
	if #parts == 0 then return nil end
	return ns.Plain(table.concat(parts, "; "))
end

-- Reads the texts of the open window's recipes not learned yet; returns
-- how many were new.
function P.ReadSources()
	local T = C_TradeSkillUI
	if not (ns.db and T and T.GetAllRecipeIDs and T.GetRecipeInfo and T.GetRecipeSourceText) then return 0 end
	if ns.OthersProfession() then return 0 end
	local kept = type(ns.db.sources) == "table" and ns.db.sources or {}
	local count, n = 0, 0
	for _ in pairs(kept) do count = count + 1 end
	for _, id in ipairs(T.GetAllRecipeIDs() or {}) do
		if count >= P.MAX_SOURCES then break end
		local info = kept[id] == nil and T.GetRecipeInfo(id)
		if type(info) == "table" and not info.learned then
			local ok, text = pcall(T.GetRecipeSourceText, id)
			text = ok and P.SourceText(text) or nil
			if text then
				kept[id], count, n = text, count + 1, n + 1
			end
		end
	end
	if n > 0 then ns.db.sources = kept end
	return n
end

ns.On("TRADE_SKILL_SHOW", function()
	if ns.Home and ns.Home.WantWorld then ns.Home.WantWorld() end
	ns.Debounce("sources", 1, P.ReadSources)
end)
ns.On("TRADE_SKILL_LIST_UPDATE", function() ns.Debounce("sources", 1, P.ReadSources) end)

-- For /ac selftest: what the planner has to work with.
function P.Status()
	local parts = {}
	for slug in pairs(ns.SkillData and ns.SkillData.lines or {}) do
		local n = #P.Recipes(slug)
		if n > 0 then parts[#parts + 1] = string.format("%s %d", slug, n) end
	end
	table.sort(parts)
	return string.format("thresholds of %d recipes (client %s); listed by the game: %s", num(ns.SkillData and ns.SkillData.recipes), tostring(ns.SkillData and ns.SkillData.build or "?"),
		#parts > 0 and table.concat(parts, ", ") or "none yet (open a profession)")
end
