-- Azeroth Capital — Waylaid Crates, Craftsman's Writs and what Merchant's
-- Favor buys: what each asks, what it costs today at this auction house and
-- what it gives. No drawing here (FavorUI.lua has the page).
--
--   * Crates: each filled with one bundle of goods, the one that costs the
--     least today (F.Crates), handed in for Merchant's Favor. So each has
--     the gold a point of Favor costs. The Favor is what this account's own
--     hand-ins paid (CrateFavor.lua), else what players report, and it says
--     which.
--   * Writs: the writ and the item it asks, bought or made by this
--     character, whichever costs less (F.Writs): reputation, and up to 1,
--     2.5 or 6 gold. Each is paid once a character: the game itself says
--     which are done.
--   * Rewards: every good sold for Favor (F.Goods), the recipes by their
--     profession with what a craft earns (RecipeItems.lua), so the first to
--     buy is the one that brings the most a day for its Favor. The standing
--     each asks is read from the game's own tooltip.
--
-- What a writ's purse really gives is measured on this account (F.Settle):
-- the game says only the most it can hold.
--
-- Saved: db.writAt = { [quest] = { map, x, y, who, at } } (where this
-- account handed a writ in), db.writPurse = { item = { [purse] = the most
-- it holds }, log = { { at, most, n, copper }, … } }; on the character
-- favorBuy = { { k = "crate" | "writ" | "quest", id, at, items = { { item, units } } }, … }
-- (what the player asked to have on the auction house's list).
--
-- Reading only: the hand-in, every purchase and the way there are the
-- player's.

local _, ns = ...
local F = {}
ns.Favor = F

F.CURRENCY = 3402
F.FACTION = { Alliance = 2586, Horde = 2587 }
F.WANTS, F.WANT_DAYS = 12, 7
F.PURSES, F.PURSE_DAYS = 200, 400
-- Purses opened before their average is said.
F.MEASURED = 5

local floor, ceil = math.floor, math.ceil
local NONE = {}
local function num(v) return tonumber(v) or 0 end
local function call(fn, ...)
	if type(fn) ~= "function" then return nil end
	local ok, a, b, c = pcall(fn, ...)
	if ok then return a, b, c end
	return nil
end

local function data() return ns.FavorData end

-- The character's side; nil before it has one.
function F.Side()
	local side = UnitFactionGroup and UnitFactionGroup("player")
	return F.FACTION[side or ""] and side or nil
end

function F.Name(id) return ns.Items and ns.Items.Name(id) or string.format("#%d", id) end

local function level() return num(call(UnitLevel, "player")) end

-- ------------------------------------------------------- what is held now

-- The Merchant's Favor held (nil: the game does not say) and the standing
-- with the side's traders: { name, reaction, value, max }.
function F.Held()
	local info = C_CurrencyInfo and call(C_CurrencyInfo.GetCurrencyInfo, F.CURRENCY)
	local favor = type(info) == "table" and tonumber(info.quantity) or nil
	local id = F.FACTION[F.Side() or ""]
	local f = id and C_Reputation and call(C_Reputation.GetFactionDataByID, id)
	if type(f) ~= "table" then return favor, nil end
	local low = num(f.currentReactionThreshold)
	return favor, { id = id, name = f.name, reaction = num(f.reaction), value = num(f.currentStanding) - low, max = math.max(0, num(f.nextReactionThreshold) - low), total = num(f.currentStanding) }
end

-- The reputation each standing starts at, from Neutral on (the game's own
-- steps: 3,000, 6,000, 12,000 and 21,000 points).
F.STARTS = { [4] = 0, [5] = 3000, [6] = 9000, [7] = 21000, [8] = 42000 }

-- The reputation missing to a standing: 0 when it is there, nil when the
-- game says neither.
function F.RepMissing(reaction)
	local _, rep = F.Held()
	if not (rep and F.STARTS[reaction or 0]) then return nil end
	if rep.reaction >= reaction then return 0 end
	return math.max(1, F.STARTS[reaction] - rep.total)
end

-- A standing's name, as the game writes it.
function F.Standing(reaction)
	local s = _G["FACTION_STANDING_LABEL" .. tostring(reaction)]
	return type(s) == "string" and s or nil
end

-- ------------------------------------------------------------ what it costs

-- What one of `n` units of an item takes at auction now, one price after
-- the other as they are on sale; nil for no price. Second value: whether
-- it comes from the starting prices.
local function asked(id, n)
	local low = ns.GetPrice(id)
	local pack = ns.PriceSource and ns.PriceSource(id) == "pack" or false
	if low and pack and ns.NobodySells and ns.NobodySells(id) then low = nil end
	if low and n > 0 and ns.Artisans and ns.Artisans.Bought then low = ceil(ns.Artisans.Bought(id, n, low) / n) end
	return low, pack
end

-- What `n` units of an item cost now: { cost, spend, have, unit, vendor,
-- est }. `cost`: all of them, those held at what selling them would bring;
-- `spend`: the gold those missing take; `est`: from the starting prices.
-- `cost` nil: no price.
local function get(id, n, memo)
	memo.held = memo.held or (ns.Sets and ns.Sets.Holdings and ns.Sets.Holdings()) or function() return 0 end
	local have = math.min(n, num(memo.held(id)))
	local missing = n - have
	local ask, pack = asked(id, missing)
	local G = ns.Guard
	local cut = G and G.Cut and floor(G.Cut() * 10000 + 0.5) or 500
	local w = ns.CraftQueue.Worth({ cut = cut, r = { { n = n, ask = ask, buy = ns.VendorBuyPrice and ns.VendorBuyPrice(id) or nil,
		sell = have > 0 and G and G.VendorPrice and G.VendorPrice(id) or nil, held = have, i = id } } })
	-- (An essence by way of the other of its tier, at that one's own price
	-- for the units it takes.)
	ns.CraftQueue.Convert(w, function(other)
		local De = ns.Disenchant
		local _, greater = De.EssencePair(id)
		return (asked(other, De.EssenceUnits(missing, greater)))
	end, cut)
	local r = w.reagents[1]
	local out = { i = id, n = n, have = have, cost = w.cost, vendor = r.vendor or nil, convert = r.convert, est = pack or nil }
	out.unit = r.unit
	out.spend = missing == 0 and 0 or r.convert and r.convert.cost or r.unit and r.unit * missing or nil
	return out
end

F.Get = get

-- How many of an item the last scan saw on sale here; 0 when it says
-- nothing.
local function onSale(id)
	if not (ns.Scan and ns.Scan.Price) then return 0 end
	local _, _, units = ns.Scan.Price(id)
	return num(units)
end

-- ------------------------------------------------------------------ crates

-- The Favor a sealed crate pays: what this account's own hand-ins paid,
-- else what players report. Second value: "paid" or "reported".
function F.Pays(sealed)
	local own = ns.CrateFavor and ns.CrateFavor.Paid(sealed)
	if own then return own.favor, "paid" end
	local s = data() and data().sealed[sealed]
	return s and s[2] or nil, "reported"
end

-- A crate with every bundle that fills it, the one that costs the least
-- first: { id, level, sealed, favor, said, crate (F's `get` of the crate
-- itself), bundles, best, cost, spend, per (copper a point), ready }.
local function crateOf(c, memo)
	local x = { id = c[1], level = c[2], sealed = c[3], bundles = {} }
	x.favor, x.said = F.Pays(x.sealed)
	x.crate = get(x.id, 1, memo)
	for k = 1, #c[4], 2 do x.bundles[#x.bundles + 1] = get(c[4][k], c[4][k + 1], memo) end
	table.sort(x.bundles, function(a, b)
		if (a.cost ~= nil) ~= (b.cost ~= nil) then return a.cost ~= nil end
		if a.cost and a.cost ~= b.cost then return a.cost < b.cost end
		return a.i < b.i
	end)
	x.best = x.bundles[1]
	x.low = level() > 0 and level() < x.level
	x.held = num(memo.held(x.id))
	if x.crate.cost and x.best.cost then
		x.cost = x.crate.cost + x.best.cost
		x.spend = x.crate.spend and x.best.spend and x.crate.spend + x.best.spend or nil
		x.per = x.favor and x.favor > 0 and x.cost / x.favor or nil
	end
	x.est = x.crate.est or x.best.est
	x.ready = x.held > 0 and x.best.have >= x.best.n
	return x
end

-- The crates, the cheapest Favor first; those over the character's level
-- after, those with a price missing last.
function F.Crates()
	return ns.Memo("favor:crates", function()
		local out, memo = {}, {}
		for _, c in ipairs(data() and data().crates or NONE) do out[#out + 1] = crateOf(c, memo) end
		table.sort(out, function(a, b)
			if a.low ~= b.low then return b.low end
			if (a.per ~= nil) ~= (b.per ~= nil) then return a.per ~= nil end
			if a.per and a.per ~= b.per then return a.per < b.per end
			return a.id < b.id
		end)
		return out
	end)
end

function F.Crate(id)
	for _, x in ipairs(F.Crates()) do if x.id == id then return x end end
	return nil
end

-- The crates already filled, in the bags or the bank: { count, favor, sure }.
function F.Sealed()
	local n, favor, sure = 0, 0, true
	local held = ns.Sets and ns.Sets.Holdings and ns.Sets.Holdings() or function() return 0 end
	for id in pairs(data() and data().sealed or NONE) do
		local k = num(held(id))
		if k > 0 then
			local pays, said = F.Pays(id)
			n, favor, sure = n + k, favor + k * num(pays), sure and said == "paid"
		end
	end
	return { count = n, favor = favor, sure = sure }
end

-- The gold `n` points of Favor cost with today's crates: the cheapest
-- points first, each crate as many times as there are on sale (once, when
-- nobody says), and for what is left the crate that covers it for the
-- least gold. { cost, favor, crates, all (whether they are enough) }; nil
-- when no crate has a price.
function F.ForFavor(n)
	local list = {}
	for _, x in ipairs(F.Crates()) do
		if x.per and not x.low then list[#list + 1] = { x = x, k = math.max(1, onSale(x.id) + x.held) } end
	end
	if #list == 0 then return nil end
	local best
	local cost, favor, crates = 0, 0, 0
	for i = 1, #list do
		local left = n - favor
		if left <= 0 then break end
		for e = i, #list do
			local x = list[e].x
			local k = ceil(left / x.favor)
			if k <= list[e].k and (not best or cost + k * x.cost < best.cost) then
				best = { cost = cost + k * x.cost, favor = favor + k * x.favor, crates = crates + k, all = true }
			end
		end
		local x = list[i].x
		local k = math.min(list[i].k, floor(left / x.favor))
		cost, favor, crates = cost + k * x.cost, favor + k * x.favor, crates + k
	end
	if favor >= n and (not best or cost < best.cost) then best = { cost = cost, favor = favor, crates = crates, all = true } end
	return best or { cost = cost, favor = favor, crates = crates, all = false }
end

-- ------------------------------------------------------------------- writs

-- Whether this character already did a writ, by the game's own record.
function F.Done(quest)
	return C_QuestLog ~= nil and call(C_QuestLog.IsQuestFlaggedCompleted, quest) == true
end
function F.InLog(quest)
	return C_QuestLog ~= nil and call(C_QuestLog.IsOnQuest, quest) == true
end

-- The recipes this character knows, by what they make.
local function makes()
	local c = ns.Char and ns.Char()
	local out = {}
	local all = ns.db and ns.db.schematics or NONE
	for spell in pairs(c and type(c.recipes) == "table" and c.recipes or NONE) do
		local s = all[spell]
		if type(s) == "table" and tonumber(s.out) then out[tonumber(s.out)] = spell end
	end
	return out
end
F.Makes = makes

-- The share of the most a purse can hold that this account's purses gave
-- (nil before F.MEASURED of them), and how many.
function F.Share()
	local p = ns.db and type(ns.db.writPurse) == "table" and ns.db.writPurse or nil
	local got, most, n = 0, 0, 0
	for _, e in ipairs(p and type(p.log) == "table" and p.log or NONE) do
		if type(e) == "table" and num(e[2]) > 0 and num(e[3]) > 0 then
			got, most, n = got + num(e[4]), most + num(e[2]) * num(e[3]), n + num(e[3])
		end
	end
	return n >= F.MEASURED and got / most or nil, n
end

-- A writ: { quest, id (the writ), item, n, rep, most (copper), level, done,
-- log, writ, buy (both F's `get`), make (what crafting it costs), spell,
-- how ("have", "buy", "make"), cost, spend, gain (with the purse measured),
-- ready, at }.
local function writOf(w, memo, own)
	local t = data().tiers[w[5]] or NONE
	local x = { quest = w[1], id = w[2], item = w[3], n = w[4], rep = w[5], most = num(t[1]), level = num(t[2]) }
	x.done, x.log = F.Done(x.quest), F.InLog(x.quest)
	x.low = level() > 0 and level() < x.level
	x.writ, x.buy = get(x.id, 1, memo), get(x.item, x.n, memo)
	local spell = own[x.item]
	local cost, spend = x.buy.cost, x.buy.spend
	x.how = x.buy.have >= x.n and "have" or cost and "buy" or nil
	if spell and x.how ~= "have" then
		local s = ns.db.schematics[spell]
		local v = ns.CraftQueue.Value(spell, memo.craft, ceil((x.n - x.buy.have) / math.max(1, num(s.min))))
		if v and v.cost then
			x.spell, x.make = spell, v.cost
			if not cost or v.cost < cost then cost, spend, x.how = v.cost, v.cost, "make" end
		else
			x.spell = spell
		end
	end
	if x.log and x.writ.have == 0 then x.writ.cost, x.writ.spend, x.writ.have = 0, 0, 1 end
	if x.writ.cost and cost then
		x.cost, x.spend = x.writ.cost + cost, x.writ.spend and spend and x.writ.spend + spend or nil
	end
	x.est = x.writ.est or x.how == "buy" and x.buy.est or nil
	x.ready = x.writ.have > 0 and x.how == "have"
	return x
end

-- The writs left first, those that cost the least against what they can
-- pay; then those over the character's level, those with a price missing,
-- and last those done.
function F.Writs()
	return ns.Memo("favor:writs", function()
		local out, memo, own = {}, { craft = {} }, makes()
		local share = F.Share()
		for _, w in ipairs(data() and data().writs or NONE) do
			local x = writOf(w, memo, own)
			if x.cost and share then x.gain = floor(x.most * share + 0.5) - x.cost end
			out[#out + 1] = x
		end
		local function rank(x) return x.done and 4 or x.low and 3 or not x.cost and 2 or x.ready and 0 or 1 end
		table.sort(out, function(a, b)
			local ra, rb = rank(a), rank(b)
			if ra ~= rb then return ra < rb end
			if a.cost and b.cost then
				local ka, kb = a.cost / math.max(1, a.most), b.cost / math.max(1, b.most)
				if ka ~= kb then return ka < kb end
			end
			return a.quest < b.quest
		end)
		return out
	end)
end

function F.Writ(quest)
	for _, x in ipairs(F.Writs()) do if x.quest == quest then return x end end
	return nil
end

-- The writs in a line: how many are left, how many of them cost less than
-- half the most they pay, and what those cost, give and pay at most.
function F.WritSum()
	local s = { left = 0, done = 0, n = 0, cost = 0, rep = 0, most = 0 }
	for _, x in ipairs(F.Writs()) do
		if x.done then s.done = s.done + 1 else
			s.left = s.left + 1
			if x.cost and not x.low and x.cost * 2 <= x.most then
				s.n, s.cost, s.rep, s.most = s.n + 1, s.cost + x.cost, s.rep + x.rep, s.most + x.most
			end
		end
	end
	return s
end

-- What `n` points of reputation cost with the writs left, those that cost
-- the least a point first: { cost, rep, count, most (what their purses pay
-- at most), all }; nil when no writ has a price.
function F.ForRep(n)
	local list = {}
	for _, x in ipairs(F.Writs()) do
		if x.cost and not x.done and not x.low then list[#list + 1] = x end
	end
	if #list == 0 then return nil end
	table.sort(list, function(a, b)
		if a.cost / a.rep ~= b.cost / b.rep then return a.cost / a.rep < b.cost / b.rep end
		return a.quest < b.quest
	end)
	local out = { cost = 0, rep = 0, count = 0, most = 0 }
	for _, x in ipairs(list) do
		if out.rep >= n then break end
		out.cost, out.rep, out.count, out.most = out.cost + x.cost, out.rep + x.rep, out.count + 1, out.most + x.most
	end
	out.all = out.rep >= n
	return out
end

-- ----------------------------------------------------------------- rewards

local tips = {}
function F.Forget() tips = {} end

-- "Requires %s - %s" as a pattern: the standing is its last word.
local function pattern(s)
	if type(s) ~= "string" then return nil end
	s = s:gsub("%%%d?%$?s", "\1"):gsub("[%^%$%(%)%%%.%[%]%*%+%-%?]", "%%%0"):gsub("\1", "(.+)")
	return "^" .. s .. "$"
end

-- What the game's tooltip says of a reward: { need (the standing's
-- number), known, skill }; nil while the client has not loaded it.
function F.Tip(item)
	local kept = tips[item]
	if kept then return kept end
	local d = C_TooltipInfo and call(C_TooltipInfo.GetItemByID, item)
	if type(d) ~= "table" or type(d.lines) ~= "table" then return nil end
	local out, seen = {}, 0
	local req = pattern(_G.ITEM_REQ_REPUTATION)
	for _, line in ipairs(d.lines) do
		local text = type(line) == "table" and line.leftText
		if type(text) == "string" and not ns.Secret(text) and text ~= "" then
			if text == RETRIEVING_ITEM_INFO then
				ns.RequestItem(item)
				return nil
			end
			seen = seen + 1
			text = ns.Plain(text)
			if text == ITEM_SPELL_KNOWN then out.known = true end
			local a, b = nil, nil
			if req then a, b = text:match(req) end
			for r = 1, 8 do
				local name = F.Standing(r)
				if name and (a == name or b == name) then out.need = r end
			end
			local skill = text:match("%((%d+)%)%s*$")
			if skill and num(skill) > 0 and num(skill) <= 300 then out.skill = num(skill) end
		end
	end
	if seen < 2 then return nil end
	tips[item] = out
	return out
end
ns.On("GET_ITEM_INFO_RECEIVED", function(_, id) if id then tips[id] = nil end end)
ns.On("NEW_RECIPE_LEARNED", F.Forget)

-- The merchant of a good for this character's side: { name, map, x, y };
-- else the other side's is not named, and the camp is where to ask.
function F.Seller(g)
	local side = F.Side()
	local s = data() and data().sellers[g[side == "Horde" and 4 or 3]]
	return s and { n = s[1], map = s[3], x = s[4], y = s[5], k = "merchant" } or F.Camp()
end

-- The goods of one profession (a slug), or those of none ("other"), the
-- one to buy first at the top: { item, favor, slug, need, met, known,
-- skill, profit, sold, day (copper a day: the share of its sales one seller
-- can count on), usual, seller }.
function F.Goods(slug)
	local _, rep = F.Held()
	local out, waiting = {}, 0
	for _, g in ipairs(data() and data().goods or NONE) do
		local its = ns.RecipeItems and ns.RecipeItems.Profession(g[1]) or "other"
		if its == slug then
			local tip = F.Tip(g[1])
			if not tip then waiting = waiting + 1 end
			tip = tip or NONE
			local x = { item = g[1], favor = g[2], slug = slug, need = tip.need, skill = tip.skill, known = tip.known, seller = F.Seller(g) }
			if x.need then x.met = rep ~= nil and rep.reaction >= x.need end
			local a = slug ~= "other" and ns.RecipeItems.Advice(g[1]) or nil
			if a then
				x.known = x.known or a.known or nil
				x.profit, x.sold, x.usual, x.teaches = a.profit, a.sold, a.usual, a.product
				if a.profit and a.profit > 0 and a.sold and not a.usual then x.day = a.profit * a.sold * ns.RecipeItems.SHARE end
			end
			out[#out + 1] = x
		end
	end
	local function rank(x) return x.known and 3 or x.day and x.day > 0 and 0 or x.profit and x.profit <= 0 and 2 or 1 end
	table.sort(out, function(a, b)
		local ra, rb = rank(a), rank(b)
		if ra ~= rb then return ra < rb end
		if ra == 0 and a.day / a.favor ~= b.day / b.favor then return a.day / a.favor > b.day / b.favor end
		if a.favor ~= b.favor then return a.favor < b.favor end
		return a.item < b.item
	end)
	return out, waiting
end

-- Whether the character knows what a good teaches: the game's word on the
-- item, else a recipe it knows by that name («Recipe: X»), as F.Goods has it.
local function knows(item)
	local tip = F.Tip(item)
	if tip and tip.known then return true end
	local name = C_Item and C_Item.GetItemInfo and call(C_Item.GetItemInfo, item)
	local taught = type(name) == "string" and name:match("^[^:]+:%s*(.+)$")
	if not taught then return false end
	return ns.Memo("favor:known", function()
		local out, c = {}, ns.Char and ns.Char()
		for spell in pairs(c and type(c.recipes) == "table" and c.recipes or NONE) do
			local s = ns.CraftQueue.Record(spell)
			if type(s) == "table" and type(s.name) == "string" then out[ns.Plain(s.name):lower()] = true end
		end
		return out
	end)[ns.Plain(taught):lower()] or false
end

-- The professions with goods for Favor: { slug, n, mine, known (how many
-- of them, for this character's own) }, its own first.
function F.Professions()
	return ns.Memo("favor:professions", function()
		local by, list, mine = {}, {}, {}
		local c = ns.Char and ns.Char()
		for _, p in ipairs(c and type(c.professions) == "table" and c.professions or NONE) do
			local slug = ns.ProfessionSlug and ns.ProfessionSlug(p.name)
			if slug then mine[slug] = true end
		end
		for _, g in ipairs(data() and data().goods or NONE) do
			local slug = ns.RecipeItems and ns.RecipeItems.Profession(g[1]) or "other"
			local e = by[slug]
			if not e then
				e = { slug = slug, n = 0, mine = mine[slug] or false, known = mine[slug] and 0 or nil }
				by[slug], list[#list + 1] = e, e
			end
			e.n = e.n + 1
			if e.known then
				if knows(g[1]) then e.known = e.known + 1 end
			end
		end
		table.sort(list, function(a, b)
			if a.mine ~= b.mine then return a.mine end
			if (a.slug == "other") ~= (b.slug == "other") then return b.slug == "other" end
			return a.slug < b.slug
		end)
		return list
	end)
end

-- What a good costs in Favor and who sells it, for the tooltip of a recipe
-- no merchant seen explains: { favor, name, zone, text }.
function F.Cost(item)
	for _, g in ipairs(data() and data().goods or NONE) do
		if g[1] == item then
			local s = F.Seller(g)
			local text = s and (ns.Places and ns.Places.Describe(s) or s.n) or ""
			return { favor = g[2], name = s and s.n or "", text = text }
		end
	end
	return nil
end

-- ----------------------------------------------------------------- tooltip

-- The line of an item's tooltip: a writ says first whether this character
-- already did it (the game does not say it at a glance), else what it
-- costs, gives and pays; an item a writ left asks for says so; a crate its
-- cheapest filling. { text, done, good } or nil. Reckoned for that item
-- alone, kept until something moves.
local asks -- [crate, writ or item asked] = its row
function F.TooltipLine(id)
	if not (data() and id) then return nil end
	if not asks then
		asks = {}
		for _, w in ipairs(data().writs) do asks[w[2]], asks[w[3]] = w, w end
		for _, c in ipairs(data().crates) do asks[c[1]] = c end
	end
	local row = asks[id]
	if not row then return nil end
	return ns.Memo("favor:tip:" .. id, function()
		if row[1] == id then
			local x = crateOf(row, {})
			if not x.cost then return nil end
			return { text = string.format(ns.T("Si riempie con %d %s: in tutto %s per %s Favore", "Filled with %d %s: %s in all for %s Favor"),
				x.best.n, F.Name(x.best.i), ns.Coins(x.cost), (x.said == "paid" and "" or "~") .. tostring(x.favor or "?")) }
		end
		if F.Done(row[1]) then
			if row[2] ~= id then return nil end
			return { done = true, text = ns.T("Già consegnata da questo personaggio: non la prende due volte.", "Already handed in by this character: it is taken once only.") }
		end
		local x = writOf(row, { craft = {} }, makes())
		local gives = string.format(ns.T("+%d reputazione e fino a %s", "+%d reputation and up to %s"), x.rep, ns.Coins(x.most))
		if row[2] == id then
			return { good = true, text = x.cost and string.format(ns.T("Commessa da fare: %s, costa %s in tutto", "Writ to do: %s, it costs %s in all"), gives, ns.Coins(x.cost))
				or string.format(ns.T("Commessa da fare: %s", "Writ to do: %s"), gives) }
		end
		return { text = x.writ.cost and string.format(ns.T("Lo chiede una commessa: %s (la commessa: %s)", "A writ asks for it: %s (the writ: %s)"), gives, ns.Coins(x.writ.cost))
			or string.format(ns.T("Lo chiede una commessa: %s", "A writ asks for it: %s"), gives) }
	end) or nil
end

-- ------------------------------------------------------------------ places

local function placed(p)
	if p and not p.z and C_Map then
		local info = call(C_Map.GetMapInfo, p.map)
		p.z = type(info) == "table" and type(info.name) == "string" and info.name or nil
	end
	return p
end

-- Who takes the sealed crates and sells for Favor, on the character's side.
function F.Camp()
	local c = data() and data().camps[F.Side() or ""]
	return c and placed({ map = c[1], x = c[2], y = c[3], n = c[4] }) or nil
end

-- Where a writ is handed in: the game's own mark while it is in the quest
-- log, else where this account handed it in, else where players did; nil
-- when nobody says.
function F.Place(x)
	if not x then return nil end
	if F.InLog(x.quest) and C_QuestLog then
		local map, px, py = call(C_QuestLog.GetNextWaypoint, x.quest)
		if num(map) > 0 and num(px) > 0 and num(py) > 0 then return placed({ map = map, x = px * 100, y = py * 100, n = F.Name(x.item), live = true }) end
	end
	local own = ns.db and type(ns.db.writAt) == "table" and ns.db.writAt[x.quest]
	if type(own) == "table" and num(own[1]) > 0 then return placed({ map = own[1], x = own[2], y = own[3], n = own[4] or F.Name(x.item) }) end
	for _, w in ipairs(data() and data().writs or NONE) do
		if w[1] == x.quest and w[6] then return placed({ map = w[6], x = w[7], y = w[8], n = w[9] }) end
	end
	return nil
end

-- ---------------------------------------------------- the auction house's list

-- (Nothing is saved before the player asks for something.)
local function wants(make)
	local c = ns.Char and ns.Char()
	if type(c) ~= "table" then return nil end
	if type(c.favorBuy) ~= "table" then
		if not make then return nil end
		c.favorBuy = {}
	end
	return c.favorBuy
end

function F.Wanted(kind, id)
	for k, w in ipairs(wants() or NONE) do
		if type(w) == "table" and w.k == kind and w.id == id then return k end
	end
	return nil
end

-- What of a crate or a writ is still to buy at the auction house, of what
-- has a price: { { item, units }, … }.
function F.Missing(kind, id)
	local out = {}
	local function add(g) if g and g.cost and g.have < g.n and not g.vendor then out[#out + 1] = { g.i, g.n } end end
	if kind == "crate" then
		local x = F.Crate(id)
		if x then add(x.crate) add(x.best) end
	elseif kind == "quest" then
		return ns.QuestGoods and ns.QuestGoods.Missing(id) or out
	else
		local x = F.Writ(id)
		if x then
			add(x.writ)
			if x.how == "buy" then add(x.buy) end
		end
	end
	return out
end

-- How many of a quest's numbers are handed in: one more since it was put on
-- the list, and it leaves it.
local function handedIn(id)
	local q = ns.QuestGoods and ns.QuestGoods.Quest(id)
	return q and ns.QuestGoods.HandedIn(q) or 0
end

-- Puts what a crate, a writ or a quest (Quests.lua) lacks on the auction
-- house's list, or takes it off. Returns whether it is on it now.
function F.Want(kind, id)
	local list = wants(true)
	if not list then return false end
	local at = F.Wanted(kind, id)
	if at then
		table.remove(list, at)
	else
		local items = F.Missing(kind, id)
		if #items == 0 then return false end
		list[#list + 1] = { k = kind, id = id, at = ns.Now(), items = items, f = kind == "quest" and handedIn(id) or nil }
		while #list > F.WANTS do table.remove(list, 1) end
	end
	if ns.Moved then ns.Moved() end
	return not at
end

-- The auction house's lines (AuctionQueue.lua): { i, name, units, max, why }.
-- What is held goes once, to the first that asks it. An essence counts what
-- the other of its tier held makes of it, and is bought as the other one
-- when that costs less (Leveling.lua's L.Converted), which the line says.
function F.ToBuy()
	local list = wants()
	if not list or #list == 0 then return {} end
	local held = ns.Sets and ns.Sets.Holdings and ns.Sets.Holdings() or function() return 0 end
	local out, by, used = {}, {}, {}
	for k = #list, 1, -1 do
		local w = list[k]
		if type(w) ~= "table" or type(w.items) ~= "table" or ns.Now() - num(w.at) > F.WANT_DAYS * 86400 or w.k == "writ" and F.Done(w.id) or w.k == "quest" and handedIn(w.id) > num(w.f) then table.remove(list, k) end
	end
	for _, w in ipairs(list) do
		local what
		if w.k == "crate" then
			what = string.format(ns.T("Per la cassa: %s.", "For the crate: %s."), F.Name(w.id))
		elseif w.k == "quest" then
			local q = ns.QuestGoods and ns.QuestGoods.Quest(w.id)
			what = string.format(ns.T("Per la missione: %s.", "For the quest: %s."), q and ns.QuestGoods.Title(q) or "?")
		else
			local item = 0
			for _, row in ipairs(data() and data().writs or NONE) do if row[1] == w.id then item = row[3] end end
			what = string.format(ns.T("Per la commessa: %s.", "For the writ: %s."), F.Name(item))
		end
		for _, e in ipairs(w.items) do
			local id, n = num(e[1]), num(e[2])
			local free = math.max(0, num(held(id)) - num(used[id]))
			local take = math.min(free, n)
			used[id] = num(used[id]) + take
			local need, De = n - take, ns.Disenchant
			local other, greater = De.EssencePair(id)
			if other and need > 0 then
				local units, _, covers = De.EssenceHeld(need, greater, num(held(other)) - num(used[other]))
				if units then used[other], need = num(used[other]) + units, need - covers end
			end
			local low = ns.GetPrice(id)
			if need > 0 and low and ns.Leveling then
				local e2 = ns.Leveling.Converted({ i = id, n = need, max = ns.Leveling.Ceiling(low, id), name = F.Name(id) })
				local why = e2.cv and what .. " " .. De.BuyText(e2.cv, e2.name, e2.cv.name) .. "." or what
				local l = by[e2.i]
				if l then l.units = l.units + e2.n else
					l = { i = e2.i, name = e2.name, units = e2.n, max = e2.max, why = why }
					by[e2.i], out[#out + 1] = l, l
				end
			end
		end
	end
	return out
end

-- ---------------------------------------------------------- what is learned

local function rowOf(quest)
	for _, w in ipairs(data() and data().writs or NONE) do if w[1] == quest then return w end end
	return nil
end

-- A writ handed in: where it was, for the next character that has it.
local waiting -- { at, most }: a purse is on its way to the bags
local function turnedIn(quest)
	local row = rowOf(quest)
	if not row or not ns.db then return end
	local map, x, y = nil, nil, nil
	if ns.PlayerPosition then map, x, y = ns.PlayerPosition() end
	if num(map) > 0 and x and y then
		ns.db.writAt = type(ns.db.writAt) == "table" and ns.db.writAt or {}
		local kind = UnitGUID and tostring(UnitGUID("npc") or ""):match("^(%a+)%-")
		local who = kind == "Creature" and UnitName and UnitName("npc") or nil
		ns.db.writAt[quest] = { map, floor(x * 10 + 0.5) / 10, floor(y * 10 + 0.5) / 10, type(who) == "string" and who:sub(1, 60) or false, ns.Now() }
	end
	waiting = { at = ns.Clock(), most = num((data().tiers[row[5]] or NONE)[1]) }
	F.Settle()
	if ns.Moved then ns.Moved() end
end
F.TurnedIn = turnedIn

-- What the bags hold that opens (a purse, a chest): { [item] = units }.
local function openable()
	local out = {}
	local C = C_Container
	if not (C and C.GetContainerNumSlots and C.GetContainerItemInfo) then return out end
	for bag = 0, 4 do
		for slot = 1, num(call(C.GetContainerNumSlots, bag)) do
			local i = call(C.GetContainerItemInfo, bag, slot)
			if type(i) == "table" and i.hasLoot and tonumber(i.itemID) then out[i.itemID] = num(out[i.itemID]) + num(i.stackCount) end
		end
	end
	return out
end

-- Whether gold can come from elsewhere at this moment.
local function trading()
	for _, f in ipairs({ MerchantFrame or false, MailFrame or false, TradeFrame or false, AuctionHouseFrame or false }) do
		if f and f.IsShown and f:IsShown() then return true end
	end
	return false
end

-- The bags and the gold at rest: a new thing that opens, right after a writ
-- was handed in, is its purse; a purse that went while the gold rose by no
-- more than it can hold gave that gold.
local before
function F.Settle()
	if not ns.db then return end
	local now = { bags = openable(), money = num(call(GetMoney)) }
	local p = type(ns.db.writPurse) == "table" and ns.db.writPurse or { item = {}, log = {} }
	p.item, p.log = type(p.item) == "table" and p.item or {}, type(p.log) == "table" and p.log or {}
	if before then
		if waiting and ns.Clock() - waiting.at <= 10 then
			for id, n in pairs(now.bags) do
				if n > num(before.bags[id]) and waiting.most > 0 then
					p.item[id], waiting = waiting.most, nil
					ns.db.writPurse = p
					break
				end
			end
		end
		local gone, most, opened = 0, 0, 0
		for id, n in pairs(before.bags) do
			local less = n - num(now.bags[id])
			if less > 0 then
				gone = gone + 1
				if num(p.item[id]) > 0 then most, opened = num(p.item[id]), less end
			end
		end
		local got = now.money - before.money
		if gone == 1 and opened > 0 and got > 0 and got <= most * opened and not trading() then
			p.log[#p.log + 1] = { ns.Now(), most, opened, got }
			while p.log[1] and (#p.log > F.PURSES or ns.Now() - num(p.log[1][1]) > F.PURSE_DAYS * 86400) do table.remove(p.log, 1) end
			ns.db.writPurse = p
		end
	end
	before = now
end

-- (The bags as they are before the click that hands it in.)
ns.On("QUEST_COMPLETE", function()
	ns.Safe(function() if rowOf(num(call(GetQuestID))) then F.Settle() end end)
end)
ns.On("QUEST_TURNED_IN", function(_, quest) ns.Safe(turnedIn, quest) end)
for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_MONEY" }) do
	ns.On(event, function()
		-- (Only for who does writs: nothing is read before the first one.)
		if waiting or ns.db and type(ns.db.writPurse) == "table" then ns.Debounce("purse", 1, F.Settle) end
	end)
end
