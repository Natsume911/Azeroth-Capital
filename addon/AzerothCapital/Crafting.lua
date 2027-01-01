-- Azeroth Capital — crafting, worked out in game: the crafts made (from
-- any window: the game's own profession window too), what the bags allow,
-- the profession tools, the one valuation of a craft (its product at
-- auction, from a merchant, disenchanted; its reagents bought or held),
-- every known recipe's profit at today's prices, the path's next stretch.
-- The game's own profession window shows them (NativeCraft.lua): the
-- profit on each recipe, the plan's marks and count, the path's step. It
-- needs no desktop app.
--
-- Nothing here crafts by itself: the game's Create button crafts; the one
-- other way is the Next line's button on Today at the profession window
-- (Session.lua), one cast per click.

local _, ns = ...
local C = {}
ns.CraftQueue = C

-- Crafts made since the app last counted the character's stock (its
-- export's basis), kept in the saved variables: a /reload or a disconnect
-- does not forget them, so a batch is never made twice. The app's next
-- export counts the products themselves.
local LOG_MAX, LOG_DAYS = 300, 7
function C.Log()
	local db = ns.db
	if type(db.crafted) ~= "table" then db.crafted = {} end
	return db.crafted
end

-- (Today and the tooltips ask it for each line of the plan, many times over:
-- the log is gone through once for every recipe, and again once it, the
-- app's export or the character is another.)
local made = {}
function C.Done(spell)
	-- Every craft made since, whatever window started it (the game's own
	-- profession window too); the older log of the addon's own batches only
	-- where that record is still empty (a save from before it existed).
	local produced = type(ns.db.produced) == "table" and ns.db.produced or nil
	local log = (produced and #produced > 0) and produced or C.Log()
	if #log == 0 then return 0 end
	local d = ns.AppData()
	local basis = ns.AppBasis(d) or 0
	local guid = UnitGUID and UnitGUID("player")
	local crafts, count = d and ns.Lists().crafts or nil, #log
	local last = type(log[count]) == "table" and log[count] or nil
	local m, n, at = made, last and last.n, last and last.at
	if not (m.by and m.log == log and m.count == count and m.last == last and m.n == n and m.at == at and m.basis == basis and m.guid == guid and m.crafts == crafts) then
		local by = {}
		for _, e in ipairs(log) do
			if type(e) == "table" and e.s and (tonumber(e.at) or 0) > basis and (not e.c or e.c == guid) then
				by[e.s] = (by[e.s] or 0) + (tonumber(e.n) or 0)
			end
		end
		-- Those the plan makes first for other batches are not of the recipe's
		-- own batch (bolts for the bags, and bolts to sell).
		for _, line in ipairs(next(by) and crafts or {}) do
			for _, r in ipairs(type(line.r) == "table" and line.r or {}) do
				local mk = type(r) == "table" and type(r.mk) == "table" and r.mk or nil
				local s = mk and tonumber(mk.s)
				if s and by[s] then by[s] = by[s] - math.max(0, tonumber(mk.n) or 0) end
			end
		end
		m = { by = by, log = log, count = count, last = last, n = n, at = at, basis = basis, guid = guid, crafts = crafts }
		made = m
	end
	return math.max(0, m.by[spell] or 0)
end

local function record(spell)
	local log = C.Log()
	local oldest = ns.Now() - LOG_DAYS * 86400
	local guid = UnitGUID and UnitGUID("player")
	local last = log[#log]
	-- One entry per batch: units of the same recipe a moment apart add up.
	if type(last) == "table" and last.s == spell and last.c == guid and ns.Now() - (tonumber(last.at) or 0) < 120 then
		last.n, last.at = (tonumber(last.n) or 0) + 1, ns.Now()
		return
	end
	log[#log + 1] = { at = ns.Now(), c = guid, s = spell, n = 1 }
	if #log > LOG_MAX or (tonumber(log[1].at) or 0) < oldest then
		local keep = {}
		for _, e in ipairs(log) do
			if type(e) == "table" and (tonumber(e.at) or 0) >= oldest then keep[#keep + 1] = e end
		end
		while #keep > LOG_MAX do table.remove(keep, 1) end
		ns.db.crafted = keep
	end
end

-- Every craft made, whatever window started it, for the app's accounting:
-- the reagents a craft used carry their cost over to what it made, so a
-- potion sold is counted against the herbs bought for it. One entry per
-- batch (`t` = when it began, never changed, so the app updates the same
-- entry as the batch grows); kept three weeks.
local PRODUCED_MAX, PRODUCED_DAYS = 1000, 21

-- What one craft of `spell` cost the player in reagents: each reagent at
-- what was paid for it (ns.Paid on the units used: bought at auction, or
-- crafted by the player at its own cost), else at a merchant's price; one
-- of no known price (gathered, looted) counts as nothing. 0 when nothing
-- is known. Second value: whether every reagent's cost is in it.
function C.CraftCostPaid(spell)
	local s = ns.db and type(ns.db.schematics) == "table" and ns.db.schematics[spell]
	if not (type(s) == "table" and type(s.r) == "table") then return 0, false end
	local total, full = 0, #s.r > 0
	for _, r in ipairs(s.r) do
		local item, n = r[1], math.max(1, tonumber(r[2]) or 1)
		local p = ns.Paid and ns.Paid(item, n)
		local unit = (p and p.units >= n and p.unit) or (ns.VendorBuyPrice and ns.VendorBuyPrice(item))
		if tonumber(unit) then total = total + unit * n else full = false end
	end
	return math.floor(total + 0.5), full
end

function C.Produced(spell)
	local db = ns.db
	if not (db and spell and type(db.schematics) == "table" and db.schematics[spell]) then return end
	if type(db.produced) ~= "table" then db.produced = {} end
	local log, now = db.produced, ns.Now()
	local guid = UnitGUID and UnitGUID("player")
	local last = log[#log]
	-- What the craft cost in reagents (`x`, the batch's total), so that what
	-- it made has a price to break even at (Market.lua ns.BreakEven), and
	-- the crafts of the batch with every reagent's cost in it (`f`: what a
	-- sale of it earned can be told, Export.lua).
	local cost, full = C.CraftCostPaid(spell)
	if type(last) == "table" and last.s == spell and last.c == guid and now - (tonumber(last.at) or 0) < 120 then
		last.n, last.at = (tonumber(last.n) or 0) + 1, now
		if cost > 0 then last.x = (tonumber(last.x) or 0) + cost end
		if full then last.f = (tonumber(last.f) or 0) + 1 end
		if ns.HeldMoved then ns.HeldMoved() end
		if ns.Play then ns.Play.Count("crafts") end
		return
	end
	-- The number of the app's advice, when the recipe is on its list.
	local k
	for _, l in ipairs((ns.Lists and ns.Lists().crafts) or {}) do
		if l.spell == spell and tonumber(l.k) then k = tonumber(l.k) end
	end
	log[#log + 1] = { t = now, at = now, c = guid, s = spell, n = 1, k = k, x = cost > 0 and cost or nil, f = full and 1 or nil }
	if ns.HeldMoved then ns.HeldMoved() end
	if ns.Play then ns.Play.Count("crafts") end
	local oldest = now - PRODUCED_DAYS * 86400
	if #log > PRODUCED_MAX or (tonumber(log[1].at) or 0) < oldest then
		local keep = {}
		for _, e in ipairs(log) do
			if type(e) == "table" and (tonumber(e.at) or 0) >= oldest then keep[#keep + 1] = e end
		end
		while #keep > PRODUCED_MAX do table.remove(keep, 1) end
		db.produced = keep
	end
end

-- Reagents in the bags for one craft of `spell`, from the schematic the
-- addon recorded: how many crafts they allow.
function C.Craftable(spell)
	local s = ns.db and ((ns.db.schematics and ns.db.schematics[spell]) or (type(ns.db.effects) == "table" and ns.db.effects[spell]))
	if not s or not s.r or #s.r == 0 then return nil end
	local n = math.huge
	for _, r in ipairs(s.r) do
		local have = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(r[1], false)) or 0
		n = math.min(n, math.floor(have / math.max(1, r[2])))
	end
	if n == math.huge then return 0 end
	return n
end

local function currentProfession()
	local info = ns.OpenProfession()
	return info and info.professionName or nil
end

-- Where a planned batch goes when it is not the auction house, as the
-- plan's lines say it after the name (the app's `outlet`, and `by` when
-- another character of the account disenchants it): « (da disincantare)»,
-- « (da disincantare: lo fa Liraen)». "" for a batch that is listed.
function C.OutletText(line)
	if type(line) ~= "table" or line.outlet ~= "disenchant" then return "" end
	local by = type(line.by) == "string" and ns.Plain(line.by) or ""
	if by ~= "" then return string.format(ns.T(" (da disincantare: lo fa %s)", " (to disenchant: %s does it)"), by) end
	return ns.T(" (da disincantare)", " (to disenchant)")
end

-- What the plan's crafts have made first (Sets.lua S.Pieces), each before the
-- first craft of `list` it is for (`list`: { spell, profit, outlet }, in
-- order; `entry(piece, craft)`: what stands for it, nil for none).
function C.WithPieces(list, entry)
	local out, said = {}, {}
	local pieces = ns.Sets and ns.Sets.Pieces and ns.Sets.Pieces() or {}
	for _, e in ipairs(list) do
		for _, p in ipairs(pieces) do
			if p.of[e.spell] and not said[p.spell] then
				said[p.spell] = true
				out[#out + 1] = entry(p, e)
			end
		end
		out[#out + 1] = e
	end
	return out
end

-- The plan's crafts that belong to the open profession, a material they have
-- made first before them (`first`: the craft it is for).
function C.Entries()
	local d = ns.AppData()
	local prof = currentProfession()
	local out = {}
	for _, line in ipairs(d and ns.Lists().crafts or {}) do
		local s = ns.db.schematics[line.spell]
		if s then
			local left = ns.Session.CraftLeft(line.spell, line.n)
			if left > 0 then
				-- `now`: one craft at the prices known this minute (nil when one is missing).
				local v = C.Value and C.Value(line.spell)
				out[#out + 1] = { spell = line.spell, name = ns.Plain(line.name or s.name), n = left, profit = tonumber(line.profit) or 0, craftable = C.Craftable(line.spell) or 0, now = v and v.profit or nil,
					outlet = line.outlet, by = line.by, prof = s.prof }
			end
		end
	end
	table.sort(out, function(a, b) return a.profit > b.profit end)
	local here = {}
	for _, e in ipairs(C.WithPieces(out, function(p, e)
		return { spell = p.spell, name = p.name, n = p.n, profit = 0, craftable = p.craftable, prof = p.prof, first = e.spell }
	end)) do
		if not prof or not e.prof or e.prof == prof then here[#here + 1] = e end
	end
	return here
end

-- ------------------------------------------------------------- recipes

local function itemName(id)
	local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
	if not name and C_Item and C_Item.GetItemInfo then name = C_Item.GetItemInfo(id) end
	return ns.Plain(name or ("#" .. tostring(id)))
end

-- ------------------------------------------------------------- tools

-- The profession tools of the game (game facts): made or bought once, kept
-- in the bags, never used up, and asked for by later recipes. Item → the
-- recipe that makes it, when a profession does, and its English name (the
-- client's own name, in its language, comes first).
C.TOOLS = {
	[6218] = { spell = 7421, en = "Runed Copper Rod" },
	[6339] = { spell = 7795, en = "Runed Silver Rod" },
	[11130] = { spell = 13628, en = "Runed Golden Rod" },
	[11145] = { spell = 13702, en = "Runed Truesilver Rod" },
	[16207] = { spell = 20051, en = "Runed Arcanite Rod" },
	[6219] = { spell = 7430, en = "Arclight Spanner" },
	[10498] = { spell = 12590, en = "Gyromatic Micro-Adjustor" },
	[9149] = { spell = 11459, en = "Philosopher's Stone" },
	[5956] = { en = "Blacksmith Hammer" },
	[2901] = { en = "Mining Pick" },
	[7005] = { en = "Skinning Knife" },
}

function C.IsTool(itemID)
	return itemID ~= nil and C.TOOLS[tonumber(itemID) or 0] ~= nil
end

function C.ToolName(itemID)
	local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID)
	if not name and C_Item and C_Item.GetItemInfo then name = C_Item.GetItemInfo(itemID) end
	local t = C.TOOLS[itemID]
	return ns.Plain(type(name) == "string" and name or (t and t.en) or ("#" .. tostring(itemID)))
end

-- Whether the character holds the tool (bags or bank).
function C.HasTool(itemID)
	return ((C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID, true)) or 0) > 0
end

-- A recipe as recorded (learned, not learned, or making no item).
local function recordOf(spell)
	local db = ns.db or {}
	return (db.schematics and db.schematics[spell]) or (db.unlearned and db.unlearned[spell]) or (type(db.effects) == "table" and db.effects[spell]) or nil
end
C.Record = recordOf

-- The tools a recipe asks for, as the profession window said (items of
-- C.TOOLS).
function C.ToolsOf(spell)
	local s = spell and recordOf(spell)
	local out = {}
	for _, id in ipairs(type(s) == "table" and type(s.tools) == "table" and s.tools or {}) do
		if C.IsTool(id) then out[#out + 1] = id end
	end
	return out
end

-- The first tool a recipe asks for that the character does not hold.
function C.MissingTool(spell)
	for _, id in ipairs(C.ToolsOf(spell)) do
		if not C.HasTool(id) then return id end
	end
	return nil
end

-- The recipes recorded that ask for a tool: their names.
function C.ToolUses(itemID)
	local names, seen = {}, {}
	local db = ns.db or {}
	for _, set in ipairs({ db.schematics or {}, db.unlearned or {}, type(db.effects) == "table" and db.effects or {} }) do
		for spell, s in pairs(set) do
			if type(s) == "table" and type(s.tools) == "table" and not seen[spell] then
				for _, id in ipairs(s.tools) do
					if id == itemID then
						seen[spell] = true
						names[#names + 1] = ns.Plain(tostring(s.name or ("#" .. tostring(spell))))
					end
				end
			end
		end
	end
	table.sort(names)
	return names
end

-- The recipe that makes a tool: one recorded (learned or not), else the
-- game's.
function C.ToolMaker(itemID)
	local db = ns.db or {}
	for _, set in ipairs({ db.schematics or {}, db.unlearned or {} }) do
		for spell, s in pairs(set) do
			if type(s) == "table" and s.out == itemID then return spell end
		end
	end
	local t = C.TOOLS[itemID]
	return t and t.spell or nil
end

-- What having the tool costs once: its recipe's reagents (held ones at
-- what they would net), else buying it (a merchant's price, else today's
-- value at auction). cost, how ("make" or "buy"), the recipe.
function C.ToolCost(itemID, memo)
	local maker = C.ToolMaker(itemID)
	local v = maker and C.Value(maker, memo)
	if v and v.cost then return v.cost, "make", maker end
	local vendor = ns.VendorBuyPrice and ns.VendorBuyPrice(itemID)
	if vendor then return vendor, "buy", maker end
	local value
	if ns.Guard then value = select(2, ns.Guard.Ask(itemID, memo)) end
	if value then return value, "buy", maker end
	return nil, nil, maker
end

-- What the profession window says a recipe asks for besides its reagents
-- (C_TradeSkillUI.GetRecipeRequirements, where the client has it): the
-- tools among them, by name in the client's language.
function C.ReadTools(spell)
	local T = C_TradeSkillUI
	if not (T and T.GetRecipeRequirements) then return nil end
	local ok, reqs = pcall(T.GetRecipeRequirements, spell)
	if not ok or type(reqs) ~= "table" then return nil end
	local byName = {}
	for id, t in pairs(C.TOOLS) do
		byName[C.ToolName(id):lower()] = id
		byName[t.en:lower()] = id
	end
	local out = {}
	for _, r in ipairs(reqs) do
		local id = type(r) == "table" and type(r.name) == "string" and byName[ns.Plain(r.name):lower()]
		if id then out[#out + 1] = id end
	end
	return out
end

-- ------------------------------------------------------ the one valuation

local function round(x) return math.floor(x + 0.5) end
local function positive(v)
	v = tonumber(v)
	return (v and v > 0) and v or nil
end

-- What `gross` nets after a cut of `bps` basis points: the cut rounded
-- down, as the engine takes it.
local floor = math.floor
local function netOfCut(gross, bps)
	if gross <= 0 then return gross end
	return gross - floor(gross * bps / 10000)
end
C.NetOfCut = netOfCut

-- One craft valued, the engine's `craft_value` (crafting.rs), checked
-- against the same cases (fixtures/parity.lua, `craft`): a unit of the
-- product at the better of what it nets at auction (its price less the
-- cut, times the yield, less the deposits expected to be lost; not when
-- the house is known to sell none) and what a merchant pays (a merchant on
-- a tie: it pays at once); each reagent's held units at what selling one
-- would net (never above buying it back), the rest at the cheaper of its
-- auction price and a merchant's. A piece of gear the character can
-- disenchant has a third outlet (`de`: what one unit gives disenchanted,
-- net, on average; crafting.rs `craft_value_with`, the cases of
-- fixtures/parity.lua's `craft_de`): the output disenchanted is worth that
-- times the yield, and goes there only when it gives strictly more than
-- selling (a tie sells) and the sale is known (an auction price, or a
-- house known to sell none). One outlet: the revenue counts it alone.
--   o: { ask, sold, cut (basis points), lost, vendor, yield, de,
--        r = { { n, ask, buy (a merchant sells at), sell (a merchant pays), held, i } } }
--   (or, for a list of hundreds of recipes valued at once, `count` and
--   `get(k)` → n, ask, buy, sell, held, i, make: no table a reagent)
-- A reagent the player can make (`make`: what making one costs) counts at
-- that when it is less than buying one by a C.MAKE part of it at least
-- (crafting.rs `make_pays`), or when nobody sells it: each unit saved asks
-- for a craft more.
-- Returns { auction, merchant, disenchant, revenue, outlet ("auction",
-- "merchant", "none", "disenchant"), cost, profit, reagents = { { i, n, unit, vendor (bought from a
-- merchant), held, heldUnit, total, basis ("auction", "merchant",
-- "craft", "held") } } }; nil where a price it needs is unknown.
local function fromList(list)
	return function(k)
		local r = list[k]
		return r.n or 1, r.ask, r.buy, r.sell, r.held, r.i, r.make
	end
end
C.MAKE = 5 -- percent
local function makePays(make, buy)
	return make and make > 0 and (not buy or make * 100 <= buy * (100 - C.MAKE)) or false
end
C.MakePays = makePays

local function worth(ask, sold, bps, lost, vendor, y, count, get, out, de)
	if not (y and y > 0) then y = 1 end
	bps = bps or 500
	local sells = not (sold and sold <= 0)
	local reagents = {}
	out = out or {}
	out.reagents = reagents
	ask = positive(ask)
	if ask and sells then
		lost = lost or 0
		out.auction = round(netOfCut(ask, bps) * y) - (lost > 0 and lost or 0)
	end
	vendor = positive(vendor)
	if vendor then out.merchant = round(vendor * y) end
	if out.auction and out.merchant and out.merchant >= out.auction then
		out.revenue, out.outlet = out.merchant, "merchant"
	elseif out.auction then
		out.revenue, out.outlet = out.auction, "auction"
	elseif out.merchant then
		out.revenue, out.outlet = out.merchant, "merchant"
	elseif not sells then
		out.revenue, out.outlet = 0, "none"
	end
	de = positive(de)
	if de then
		out.disenchant = round(de * y)
		if (out.auction or not sells) and (out.revenue == nil or out.disenchant > out.revenue) then
			out.revenue, out.outlet = out.disenchant, "disenchant"
		end
	end
	local cost = 0
	for k = 1, count do
		local n, rAsk, buy, sell, held, id, make = get(k)
		if rAsk and rAsk <= 0 then rAsk = nil end
		if buy and buy <= 0 then buy = nil end
		local unit, at
		if rAsk and buy and buy <= rAsk then
			unit, at = buy, "merchant"
		elseif rAsk then
			unit, at = rAsk, "auction"
		elseif buy then
			unit, at = buy, "merchant"
		end
		if makePays(make, unit) then unit, at = make, "craft" end
		held = held or 0
		if held < 0 then held = 0 elseif held > n then held = n end
		local rest = n - held
		local heldUnit, total
		if held > 0 then
			local net = rAsk and netOfCut(rAsk, bps)
			if sell and sell <= 0 then sell = nil end
			local resale = (net and sell) and (net > sell and net or sell) or (net or sell)
			heldUnit = (resale and unit) and (resale < unit and resale or unit) or (resale or unit)
		end
		if held == 0 then
			total = rest == 0 and 0 or (unit and unit * rest)
		elseif rest == 0 then
			total = heldUnit and heldUnit * held
		elseif heldUnit and unit then
			total = heldUnit * held + unit * rest
		end
		cost = (cost and total) and (cost + total) or nil
		reagents[k] = { i = id, n = n, unit = unit, vendor = at == "merchant", held = held, heldUnit = heldUnit, total = total, basis = (held > 0 and rest == 0) and "held" or at }
	end
	out.cost = cost
	if out.revenue and cost then out.profit = out.revenue - cost end
	return out
end
C.WorthOf = worth

-- The reagents of a valuation (`w`, as `worth` returns it) that are
-- essences bought by way of the other essence of their tier when that
-- costs less (Disenchant.lua's D.BuyHere at `price(id)`, the unit price
-- the reagents were valued at): the units to buy of each count what that
-- purchase does (the gold, less the lesser left over at what they net
-- sold), the cost and the profit with them, and the reagent carries the
-- purchase (`convert`). Held units stay as they were.
function C.Convert(w, price, bps)
	local D = ns.Disenchant
	if not (D and D.BuyHere and w) then return w end
	for _, x in ipairs(w.reagents or {}) do
		local rest = (x.n or 0) - (x.held or 0)
		if x.total and x.unit and not x.vendor and x.basis ~= "craft" and rest > 0 then
			local b = D.BuyHere(x.i, rest, x.unit, price, bps)
			if b then
				local total = (x.heldUnit or 0) * (x.held or 0) + b.worth
				local delta = total - x.total
				x.total, x.convert = total, b
				if w.cost then w.cost = w.cost + delta end
				if w.profit then w.profit = w.profit - delta end
			end
		end
	end
	return w
end

function C.Worth(o)
	local count, get = o.count, o.get
	if not get then
		local list = o.r or {}
		count, get = #list, fromList(list)
	end
	return worth(tonumber(o.ask), tonumber(o.sold), tonumber(o.cut), tonumber(o.lost), tonumber(o.vendor), tonumber(o.yield), count, get, nil, tonumber(o.de))
end

-- The recipes of this character that make each item, of those that can be
-- made as many times as it takes, each giving as many units: no cooldown,
-- no yield left to chance, nothing the player never wants. { [itemID] = {
-- { spell, s (the record), yield }, … } }.
local function makers()
	local by, c, H = {}, ns.Char and ns.Char(), ns.Home
	for spell in pairs(type(c) == "table" and type(c.recipes) == "table" and c.recipes or {}) do
		local s = ns.db and ns.db.schematics and ns.db.schematics[spell]
		local out = type(s) == "table" and type(s.r) == "table" and #s.r > 0 and tonumber(s.out)
		local least = out and math.max(1, tonumber(s.min) or 1)
		if out and out > 0 and (tonumber(s.max) or least) <= least and not C.IsTool(out) and not (ns.Never and ns.Never.InRecipe(s))
			and not (H and H.Cooldown and (H.Cooldown(spell))) then
			by[out] = by[out] or {}
			table.insert(by[out], { spell = spell, s = s, yield = least })
		end
	end
	return by
end
-- (Kept while the recipes known stay the same, not at each price read: a
-- minute at most.)
local own = { at = 0 }
function C.Makers()
	local c, wide, now = ns.Char and ns.Char(), ns.WideStamp and ns.WideStamp(), ns.Now()
	if own.c ~= c or own.wide ~= wide or now < own.at or now - own.at >= 60 then own.c, own.wide, own.at, own.by = c, wide, now, makers() end
	return own.by
end

-- What `n` crafts of a valued recipe (C.Value) take, item by item, beside
-- what `held(item)` says there is: calls f(item, units, reagent). A
-- material it makes itself (`make`) is its units held and, for the others,
-- what making them takes.
function C.Takes(v, n, held, f)
	for _, x in ipairs(v.reagents or {}) do
		local need, m = (tonumber(x.n) or 0) / math.max(1, tonumber(v.crafts) or 1) * n, x.make
		if m then
			local have = math.min(need, tonumber(held(x.i)) or 0)
			if have > 0 then f(x.i, have, x) end
			local crafts = math.ceil((need - have) / m.yield - 1e-9)
			for _, r in ipairs(crafts > 0 and m.r or {}) do f(r.i, crafts * r.per, r) end
		else
			f(x.i, need, x)
		end
	end
end

-- How many crafts of a valued recipe what is held allows, up to `most`,
-- the materials it makes itself made of what is held too.
function C.Allows(v, held, most)
	for n = 1, most do
		local used, short = {}, #(v.reagents or {}) == 0
		C.Takes(v, n, held, function(i, need)
			used[i] = (used[i] or 0) + need
			if used[i] > (tonumber(held(i)) or 0) + 1e-9 then short = true end
		end)
		if short then return n - 1 end
	end
	return most
end

-- A material to make first (Sets.lua S.Takes), in a sentence.
function C.FirstText(p)
	local one = p.n == 1 and (tonumber(p.units) or 1) <= 1
	return string.format(one and ns.T("Crea prima %d %s: ti costa meno che comprarlo.", "Craft %d %s first: it costs you less than buying it.")
		or ns.T("Crea prima %d %s: ti costa meno che comprarli.", "Craft %d %s first: it costs you less than buying them."), p.n, p.name)
end

-- What a valued recipe has made first, in a few words: «5 Bolt of
-- Mageweave»; nil when it makes no material itself.
function C.MakeText(v)
	local parts = {}
	for _, x in ipairs(v and v.reagents or {}) do
		if x.make and x.make.units > 0 then parts[#parts + 1] = string.format("%d %s", x.make.units, itemName(x.i)) end
	end
	return #parts > 0 and table.concat(parts, ", ") or nil
end

-- The recipe to pick for a craft: itself, or what it has made first when the
-- bags allow that and none of it yet; second value, how many of that.
function C.PickFirst(spell, n)
	if (C.Craftable(spell) or 0) > 0 or not (ns.Sets and ns.Sets.Takes) then return spell end
	for _, p in ipairs((select(2, ns.Sets.Takes(spell, math.max(1, tonumber(n) or 1))))) do
		if p.craftable > 0 then return p.spell, p.n end
	end
	return spell
end

-- One craft of a recipe at today's prices, by the one valuation above:
-- what the product fetches at auction (after the house's cut and the
-- deposits expected to be lost) and from a merchant, the better one, what
-- the reagents cost (the cheaper of a merchant's price and today's value
-- at the auction house; those held at what selling them would net) and
-- the profit. `missing` lists what has no price; the profit is then
-- unknown. A reagent the character makes for less than it costs (C.Makers,
-- one step down) counts at what making it takes, and carries how (`make`:
-- { spell, name, crafts, yield, units, r = { { i, per, unit, heldUnit,
-- vendor } } }): the shopping list buys that, the steps make it first.
-- `memo`: prices already asked in this pass (a list of recipes
-- shares its reagents), so each item is priced once. `crafts`: as many
-- crafts at once (1 by default; what is held covers the first ones).
-- `rec`: the recipe's record, for one the catalogue has not (Recipes.lua).
function C.Value(spell, memo, crafts, rec)
	local s = rec or ns.db and ((ns.db.schematics and ns.db.schematics[spell]) or (ns.db.unlearned and ns.db.unlearned[spell]))
	local G = ns.Guard
	if not (s and s.out and type(s.r) == "table" and G) then return nil end
	crafts = math.max(1, math.floor(tonumber(crafts) or 1))
	memo = memo or {}
	local function priceOf(id)
		local m = memo[id]
		if not m then
			m = { G.Ask(id, memo) }
			m.vendor = ns.VendorBuyPrice and ns.VendorBuyPrice(id) or false
			memo[id] = m
		end
		return m[1], m[2], m[3], m[4], m.vendor or nil
	end
	-- What a merchant pays for an item: asked only for a product and for
	-- the reagents held.
	local function sellOf(id)
		local m = memo[id]
		if m.sell == nil then m.sell = G.VendorPrice(id) or false end
		return m.sell or nil
	end
	-- What the character holds (bags, bank, the mailbox, purchases on
	-- their way), read once a pass.
	local held = memo.held
	if not held then
		held = (ns.Sets and ns.Sets.Holdings and ns.Sets.Holdings(true)) or function(id) return (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(id, true)) or 0 end
		memo.held = held
	end
	local yield = ((tonumber(s.min) or 1) + (tonumber(s.max) or tonumber(s.min) or 1)) / 2
	local units = yield * crafts
	local cut = G.Cut()
	local bps = math.floor(cut * 10000 + 0.5)
	local ask, _, sold, source = priceOf(s.out)
	local merchant = sellOf(s.out)
	local v = { spell = spell, name = ns.Plain(s.name or ""), out = s.out, yield = yield, crafts = crafts, ask = ask, sold = sold, source = source, missing = {} }
	v.depositLoss = 0
	if ask then
		v.depositLoss = G.ExpectedDepositLoss(merchant, math.max(1, round(units)), G.SellThrough(sold, round(units)), cut > 0.05)
		-- What it nets at auction, whatever the sales.
		v.net = round(netOfCut(ask, bps) * units) - v.depositLoss
	end
	local resale = 0
	-- What making `n` units of a reagent costs: what its recipe takes, the
	-- units held first (at what selling them would net, those the craft
	-- itself takes left to it), the rest at the cheaper of a merchant's
	-- price and the auction house's. The cheapest of the recipes known.
	-- (Not on the path to 300, which weighs what it makes by itself.)
	local own, spoken, made = not memo.noDisenchant and (memo.makers or C.Makers()) or {}, nil, nil
	memo.makers = own
	local function making(id, n)
		local best
		for _, q in ipairs(own[id] or {}) do
			local total, r = 0, {}
			local k = math.ceil(n / q.yield)
			for _, g in ipairs(q.spell ~= spell and q.s.r or {}) do
				local i, per = g[1], tonumber(g[2]) or 1
				if not spoken then
					spoken, v.looks = {}, {}
					for _, x in ipairs(s.r) do spoken[x[1]] = (spoken[x[1]] or 0) + (tonumber(x[2]) or 1) * crafts end
				end
				local _, value, _, from, vendor = priceOf(i)
				if from == "pack" and ns.NobodySells(i) then value = nil end
				local unit = (value and vendor) and math.min(value, vendor) or value or vendor
				v.looks[#v.looks + 1] = i
				local need, have = k * per, tonumber(held(i)) or 0
				have = math.min(need, math.max(0, have - (spoken[i] or 0)))
				local net = value and netOfCut(value, bps)
				local sell = have > 0 and sellOf(i) or nil
				local worth = (net and sell) and math.max(net, sell) or net or sell
				worth = (worth and unit) and math.min(worth, unit) or worth or unit
				if i == s.out or i == id or not unit and need > have or have > 0 and not worth then total = nil break end
				total = total + have * (worth or 0) + (need - have) * (unit or 0)
				r[#r + 1] = { i = i, per = per, unit = unit, heldUnit = worth, vendor = (vendor and unit == vendor) or nil }
			end
			if total and #r > 0 and (not best or total / (k * q.yield) < best.total / (best.crafts * best.yield)) then
				best = { spell = q.spell, name = ns.Plain(q.s.name or ""), prof = q.s.prof, crafts = k, yield = q.yield, units = n, total = total, r = r }
			end
		end
		if best then best.unit = math.ceil(best.total / (best.crafts * best.yield)) end
		return best
	end
	local function get(k)
		local r = s.r[k]
		local id = r[1]
		local qty = (tonumber(r[2]) or 1) * crafts
		local _, value, _, from, vendor = priceOf(id)
		-- A starting price for what nobody sells now: it cannot be bought.
		if from == "pack" and ns.NobodySells(id) then value = nil end
		local have = tonumber(held(id)) or 0
		-- (All held: none to make, but one more would cost what making it
		-- does, and those held are worth no more than that.)
		local m = own[id] and making(id, have < qty and qty - have or qty) or nil
		if m and have >= qty then m.units, m.crafts = 0, 0 end
		if m and makePays(m.unit, (value and vendor) and math.min(value, vendor) or value or vendor) then
			made = made or {}
			made[k] = m
			for _, g in ipairs(m.r) do spoken[g.i] = (spoken[g.i] or 0) + m.crafts * g.per end
		else
			m = nil
		end
		-- What the reagents would bring sold as they are (those bought from
		-- a merchant bring nothing back).
		if not vendor and value then resale = resale + netOfCut(value, bps) * qty end
		return qty, value, vendor, have > 0 and sellOf(id) or nil, have, id, m and m.unit
	end
	-- A piece of gear this character can disenchant: a third outlet, for as
	-- many units as the results' sales allow a day (more would flood them).
	local D = ns.Disenchant
	-- (The path to 300 values its crafts without it, as the app's does:
	-- `memo.noDisenchant`.)
	local offer = not memo.noDisenchant and D and D.CraftOffer and D.CraftOffer(s.out, memo) or nil
	if offer and units > offer.cap then offer = nil end
	v.offer = offer
	-- (The answer goes into `v` itself: auction, merchant, disenchant,
	-- revenue, outlet, cost, profit, reagents.)
	local w = worth(ask, sold, bps, v.depositLoss, merchant, units, #s.r, get, v, offer and offer.unit)
	for k, m in pairs(made or {}) do w.reagents[k].make = m end
	-- An essence: the other one of its tier split or combined, when that
	-- costs less.
	C.Convert(w, function(id) return (select(2, priceOf(id))) end, bps)
	if not w.revenue then v.missing[#v.missing + 1] = itemName(s.out) end
	for _, x in ipairs(w.reagents) do
		if x.total == nil then v.missing[#v.missing + 1] = itemName(x.i) end
	end
	if w.profit then
		v.margin = (w.cost and w.cost > 0) and w.profit / w.cost or nil
		-- Selling the reagents as they are would bring more than the product.
		v.sellReagents, v.resale = resale > w.revenue, resale
		-- The figure shown counts the product halfway to its usual price when
		-- that is lower (Guard.lua G.Shown); the path to 300 stays at today's, as the
		-- app's does.
		if not memo.noDisenchant then
			G.Shown(w, { ask = ask, sold = sold, cut = bps, lost = v.depositLoss, vendor = merchant, yield = units, de = offer and offer.unit }, ask and G.LevelPrice(s.out))
		end
	end
	v.craftable = C.Craftable(spell) or 0
	return v
end

-- What a craft's product fetches, for its tooltip: at auction (after the
-- cut and the deposits) and from a merchant, a unit each, the better one
-- first. nil when the item is no product of a recipe the addon knows.
local products, productsKey
local function isProduct(itemID)
	local db = ns.db
	local key = tostring(db.schematics) .. ":" .. tostring(db.unlearned) .. ":" .. tostring(ns.Planner and ns.Planner.listed or 0)
	if productsKey ~= key then
		-- (The items recipes make, gathered again when the recipes listed change.)
		products, productsKey = {}, key
		for _, set in ipairs({ db.schematics or {}, db.unlearned or {} }) do
			for _, s in pairs(set) do
				if type(s) == "table" and tonumber(s.out) then products[tonumber(s.out)] = true end
			end
		end
	end
	return products[itemID] == true
end

function C.ProductWorth(itemID)
	local G = ns.Guard
	if not (itemID and G and ns.db) or not isProduct(itemID) then return nil end
	local ask, _, sold = G.Ask(itemID)
	local cut = G.Cut()
	local merchant = G.VendorPrice(itemID)
	local lost = 0
	if ask then
		lost = G.ExpectedDepositLoss(merchant, 1, G.SellThrough(sold), cut > 0.05)
	end
	-- Gear this character can disenchant: what one gives, beside the sale.
	local D = ns.Disenchant
	local offer = D and D.CraftOffer and D.CraftOffer(itemID)
	local w = C.Worth({ ask = ask, sold = sold, cut = math.floor(cut * 10000 + 0.5), lost = lost, vendor = merchant, yield = 1, de = offer and offer.unit })
	if not w.revenue then return nil end
	w.offer = offer
	return w
end

-- The open profession's skill: level, most it can reach now.
function C.Skill()
	local info = ns.OpenProfession()
	if not info or not tonumber(info.skillLevel) then return nil end
	return tonumber(info.skillLevel), tonumber(info.maxSkillLevel)
end

-- One craft of each recipe known, kept while what it rests on stands: the
-- prices, the professions, the gear, the merchants met (the key), and how
-- many of its own reagents are held. A character with five hundred recipes
-- had every one of them worked out again at each loot. What nothing tells
-- (a search that gets old) is caught by looking again: past KEEP seconds a
-- few recipes a time (FEW), past OLD always.
local KEEP, OLD, FEW = 10, 60, 40
-- (`full`: those of a whole list are in it, not a page's alone.)
local values = { key = nil, by = {}, full = false }
local function valuesKey()
	local D = ns.Disenchant
	return string.format("%s:%s:%s:%s", tostring(ns.PriceStamp()), tostring(ns.WideStamp()), tostring(ns.MerchantStamp and ns.MerchantStamp() or 0), tostring(D and D.Rank and D.Rank() or 0))
end
local function sameHeld(e, r, held)
	for k = 1, #r do
		if e[k] ~= (tonumber(held(r[k][1])) or 0) then return false end
	end
	-- (What a material it can make itself is made of.)
	if e.more then
		for i, n in pairs(e.more) do
			if n ~= (tonumber(held(i)) or 0) then return false end
		end
	end
	return #e == #r
end
local function keptValue(spell, s, memo)
	local held, r = memo.held, s.r
	if type(r) ~= "table" then return C.Value(spell, memo, nil, s) end
	local e, now = values.by[spell], ns.Now()
	local age = e and now - e.at
	if not (e and e.s == s and age >= 0 and age < OLD and sameHeld(e, r, held)) or (age >= KEEP and memo.again < FEW) then
		if age and age >= KEEP then memo.again = memo.again + 1 end
		e = { s = s, at = now, v = C.Value(spell, memo, nil, s) or false }
		for k = 1, #r do e[k] = tonumber(held(r[k][1])) or 0 end
		for _, i in ipairs(e.v and e.v.looks or {}) do
			e.more = e.more or {}
			e.more[i] = tonumber(held(i)) or 0
		end
		values.by[spell] = e
		return e.v or nil
	end
	-- (How many the bags allow is counted each time: the bank's do not make
	-- a craft. The value is shared: changed on a copy.)
	local v = e.v
	if v then
		local n = C.Craftable(spell) or 0
		if n ~= v.craftable then
			local copy = {}
			for k, x in pairs(v) do copy[k] = x end
			copy.craftable = n
			e.v = copy
		end
	end
	return e.v or nil
end
local function valuesMemo()
	local key = valuesKey()
	if values.key ~= key then values.key, values.by, values.full = key, {}, false end
	return { again = 0, held = (ns.Sets and ns.Sets.Holdings and ns.Sets.Holdings(true)) or function(id) return (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(id, true)) or 0 end }
end

-- Every recipe of the open profession this character knows, the most
-- profitable first; those with no price last. Kept while nothing it reads
-- changed (ns.Memo), for each profession opened: the list is shared, read
-- only.
local function mine(s, spell, known, prof)
	return type(s) == "table" and known[spell] and (not prof or not s.prof or s.prof == prof) and not (ns.Never and ns.Never.InRecipe(s))
end
-- (What pays at today's price only after what pays halfway to the usual one
-- too; what has no price last.)
local function class(v) return (v.profit == nil and 4 or 0) + (v.onlyToday and 1 or (v.profit or 0) <= 0 and 2 or 0) end
local function before(a, b)
	local x, y = class(a), class(b)
	if x ~= y then return x < y end
	if a.profit and b.profit and a.profit ~= b.profit then return a.profit > b.profit end
	return a.name < b.name
end
-- `list` in that order. Hundreds of recipes at each change of the bags:
-- sorted by one number each, those with the same number by the whole rule.
local function ranked(list)
	local keys, by, out = {}, {}, {}
	for _, v in ipairs(list) do
		local key = class(v) * 1e12 - (v.profit or 0)
		local same = by[key]
		if same then
			same[#same + 1] = v
		else
			keys[#keys + 1], by[key] = key, { v, }
		end
	end
	table.sort(keys)
	for _, key in ipairs(keys) do
		local same = by[key]
		if #same > 1 then table.sort(same, before) end
		for _, v in ipairs(same) do out[#out + 1] = v end
	end
	return out
end
-- How many of each material the bags held when such a list was worked out:
-- of every recipe, those that do not pay too (with what just came held, one
-- may). C.Counted(C.Recipes(true)): { [itemID] = n }, read only.
local counted = setmetatable({}, { __mode = "k" })
function C.Counted(list) return counted[list] or {} end
local function count(list)
	local had, ask = {}, C_Item and C_Item.GetItemCount
	local function note(i) if i and not had[i] then had[i] = ask and tonumber(ask(i, false)) or 0 end end
	for _, v in ipairs(list) do
		for _, x in ipairs(v.reagents or {}) do note(x.i) end
		for _, i in ipairs(v.looks or {}) do note(i) end
	end
	counted[list] = had
	return list
end
local function recipesOf(prof)
	local c = ns.Char()
	local known = c and c.recipes or {}
	local out, memo = {}, valuesMemo()
	for spell, s in pairs(ns.db and ns.db.schematics or {}) do
		if mine(s, spell, known, prof) then out[#out + 1] = keptValue(spell, s, memo) end
	end
	values.full = values.full or #out > 0
	out = ranked(out)
	return prof and out or count(out)
end
-- One craft of each of these recipes ({ spell } each, with its record as
-- `rec` where the account's catalogue has none), by spell, whatever their
-- profession, from what is kept (the character's sheet, Export.lua; every
-- recipe, Recipes.lua).
function C.Valued(list)
	local out, memo = {}, valuesMemo()
	for _, e in ipairs(list) do
		local s = e.rec or ns.db and ns.db.schematics and ns.db.schematics[e.spell]
		if type(s) == "table" then out[e.spell] = keptValue(e.spell, s, memo) end
	end
	return out
end
-- `all`: those of every profession, also with one's window open (Today, the
-- guide and what is kept to craft look at the character, not at a window).
function C.Recipes(all)
	local prof = not all and currentProfession() or nil
	return ns.Memo("crafts:" .. tostring(prof or ""), function() return recipesOf(prof) end, true)
end

-- The recipes' values worked out ahead, WARM a time, after a login, a scan
-- and whatever has all of them worked out again: the first list that asks
-- for them finds them ready. While what they rest on stands, those to look
-- at again alone (KEEP).
local WARM = 4
function C.Warm(pause)
	local all = not (values.key == valuesKey() and values.full)
	local c, now = ns.Char(), ns.Now()
	local known, spells = c and c.recipes or {}, {}
	for spell, s in pairs(ns.db and ns.db.schematics or {}) do
		local e = not all and values.by[spell]
		if (all or #spells < FEW and e and now - e.at >= KEEP) and mine(s, spell, known) then spells[#spells + 1] = spell end
	end
	for k = 1, #spells, WARM do
		ns.Steady(function()
			local memo = valuesMemo()
			for i = k, math.min(#spells, k + WARM - 1) do
				local s = ns.db.schematics[spells[i]]
				if type(s) == "table" then keptValue(spells[i], s, memo) end
			end
		end)
		pause()
	end
	values.full = values.key == valuesKey()
end

-- The planned craft the Next line's button crafted last (Session.lua), and
-- the batch being cast from it.
C.selected = 1
C.pending = nil

-- `count` crafts of a recipe in one cast: the game's CraftRecipe takes how
-- many to make as its second argument (as the plan's batches have always
-- used it). Only from a click on the Next line's button.
function C.CraftSpell(spell, count)
	if not (C_TradeSkillUI and C_TradeSkillUI.CraftRecipe) or not spell or (count or 0) <= 0 then return false end
	C.pending = { spell = spell, count = count }
	C_TradeSkillUI.CraftRecipe(spell, count)
	return true
end

-- The current stretch of a profession's path to 300 at `skill` (of `max`):
-- its recipe, the crafts left in it and how many the bags allow; or the rank
-- to learn first. nil when the profession has no path or nothing is left.
function C.PathStep(professionName, skill, max)
	local L = ns.Leveling
	if not (L and professionName and skill) then return nil end
	local path, slug = L.Path(professionName)
	if not path then return nil end
	local rows = L.Rows(path, skill, max or 0, slug)
	for _, r in ipairs(rows) do
		if r.kind == "r" and r.due then return { rank = r, slug = slug, prof = professionName } end
		-- (Never opened: which recipes the character knows is not read yet.)
		if path.closed and r.kind ~= "r" then return nil end
		if r.kind == "t" then
			-- A tool the next steps ask for: made once (or bought).
			local ready = (r.spell and r.known) and (C.Craftable(r.spell) or 0) or 0
			return { spell = r.spell, name = r.name, crafts = 1, ready = ready, n = math.min(1, ready), known = r.known, tool = r.tool,
				enchant = false, slug = slug, prof = professionName, row = r, path = path, rows = rows, skill = skill }
		end
		if r.kind == "c" then
			local ready = r.known and (C.Craftable(r.step.id) or 0) or 0
			local n = r.crafts and math.min(r.crafts, ready) or ready
			return { spell = r.step.id, name = L.Name(r.step), crafts = r.crafts, ready = ready, n = n, known = r.known,
				enchant = (tonumber(r.step.p) or 0) == 0, learn = r.learn, part = r.part, slug = slug, prof = professionName, row = r, path = path, rows = rows, skill = skill }
		end
	end
	return nil
end

-- One batch of the selected planned craft, as many as the bags allow.
function C.CraftSelected()
	local e = C.Entries()[C.selected]
	if not e then return false end
	local count = math.min(e.n, e.craftable)
	if count <= 0 then return false end
	return C.CraftSpell(e.spell, count)
end

function C.OnCrafted()
	local p = C.pending
	if not p then return end
	record(p.spell)
	p.count = p.count - 1
	if p.count <= 0 then C.pending = nil end
end

-- ------------------------------------------------------------------ events

ns.On("TRADE_SKILL_SHOW", function() C.open = true end)
ns.On("TRADE_SKILL_ITEM_CRAFTED_RESULT", function() C.OnCrafted() end)
-- Only the batch's own spell ends it: a failed cast of anything else (a
-- mount, a buff) leaves the count alone.
local function castEnded(_, unit, _, spellID)
	if unit == "player" and C.pending and (spellID == nil or spellID == C.pending.spell) then C.pending = nil end
end
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
	if unit == "player" then C.Produced(spellID) end
end)
ns.On("UNIT_SPELLCAST_INTERRUPTED", castEnded)
ns.On("UNIT_SPELLCAST_FAILED", castEnded)
ns.On("TRADE_SKILL_CLOSE", function() C.pending, C.open = nil, false end)
