-- Azeroth Capital — the profession panel («Pannello professione»), beside
-- the profession window: three lists and one "Craft" button.
--
--   Plan     the crafts of the app's production plan for the open
--            profession and how many the bags allow; a click starts a batch.
--   Profit   every recipe you know of this profession with its profit per
--            craft at today's prices (your scan's or the app's), worked out
--            in game: it needs no desktop app. A click crafts one.
--   Level up the path to 300 (a click crafts the current stretch, as many
--            as the bags allow), or the recipes that still give skill now,
--            by what one skill point costs at today's prices.
--
-- Each click starts one cast (a batch is one cast of the game's); nothing
-- runs on its own. It is one of the optional panels, off by default: the
-- game's own recipe list carries the profit, the plan's marks and count
-- (NativeCraft.lua).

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

function C.Done(spell)
	local d = ns.AppData()
	local basis = d and (tonumber(d.basis) or tonumber(d.generated)) or 0
	local guid = UnitGUID and UnitGUID("player")
	local n = 0
	-- Every craft made since, whatever window started it (the game's own
	-- profession window too); the older log of this window's batches only
	-- where that record is still empty (a save from before it existed).
	local produced = type(ns.db.produced) == "table" and ns.db.produced or nil
	local log = (produced and #produced > 0) and produced or C.Log()
	for _, e in ipairs(log) do
		if type(e) == "table" and e.s == spell and (tonumber(e.at) or 0) > basis and (not e.c or e.c == guid) then
			n = n + (tonumber(e.n) or 0)
		end
	end
	return n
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
-- is known.
function C.CraftCostPaid(spell)
	local s = ns.db and type(ns.db.schematics) == "table" and ns.db.schematics[spell]
	if not (type(s) == "table" and type(s.r) == "table") then return 0 end
	local total = 0
	for _, r in ipairs(s.r) do
		local item, n = r[1], math.max(1, tonumber(r[2]) or 1)
		local p = ns.Paid and ns.Paid(item, n)
		local unit = (p and p.units >= n and p.unit) or (ns.VendorBuyPrice and ns.VendorBuyPrice(item))
		if tonumber(unit) then total = total + unit * n end
	end
	return math.floor(total + 0.5)
end

function C.Produced(spell)
	local db = ns.db
	if not (db and spell and type(db.schematics) == "table" and db.schematics[spell]) then return end
	if type(db.produced) ~= "table" then db.produced = {} end
	local log, now = db.produced, ns.Now()
	local guid = UnitGUID and UnitGUID("player")
	local last = log[#log]
	-- What the craft cost in reagents (`x`, the batch's total), so that what
	-- it made has a price to break even at (Market.lua ns.BreakEven).
	local cost = C.CraftCostPaid(spell)
	if type(last) == "table" and last.s == spell and last.c == guid and now - (tonumber(last.at) or 0) < 120 then
		last.n, last.at = (tonumber(last.n) or 0) + 1, now
		if cost > 0 then last.x = (tonumber(last.x) or 0) + cost end
		if ns.Touch then ns.Touch() end
		if ns.Play then ns.Play.Count("crafts") end
		return
	end
	-- The number of the app's advice, when the recipe is on its list.
	local k
	for _, l in ipairs((ns.Lists and ns.Lists().crafts) or {}) do
		if l.spell == spell and tonumber(l.k) then k = tonumber(l.k) end
	end
	log[#log + 1] = { t = now, at = now, c = guid, s = spell, n = 1, k = k, x = cost > 0 and cost or nil }
	if ns.Touch then ns.Touch() end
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

local ROWS = 8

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
	local T = C_TradeSkillUI
	if T and T.GetBaseProfessionInfo then
		local info = T.GetBaseProfessionInfo()
		return info and info.professionName
	end
	return nil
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

-- The plan's crafts that belong to the open profession.
function C.Entries()
	local d = ns.AppData()
	local prof = currentProfession()
	local out = {}
	for _, line in ipairs(d and ns.Lists().crafts or {}) do
		local s = ns.db.schematics[line.spell]
		if s and (not prof or not s.prof or s.prof == prof) then
			local left = math.max(0, (line.n or 0) - C.Done(line.spell))
			if left > 0 then
				-- `now`: one craft at the prices known this minute (nil when one is missing).
				local v = C.Value and C.Value(line.spell)
				out[#out + 1] = { spell = line.spell, name = ns.Plain(line.name or s.name), n = left, profit = tonumber(line.profit) or 0, craftable = C.Craftable(line.spell) or 0, now = v and v.profit or nil,
					outlet = line.outlet, by = line.by }
			end
		end
	end
	table.sort(out, function(a, b) return a.profit > b.profit end)
	return out
end

-- ------------------------------------------------------------- recipes

local function itemName(id)
	local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
	if not name and C_Item and C_Item.GetItemInfo then name = C_Item.GetItemInfo(id) end
	return ns.Plain(name or ("#" .. tostring(id)))
end

-- How likely a craft is to give a skill point, by the recipe's colour in
-- the game's list: orange always does; yellow and green are the middle of
-- their ranges (the game does not say where in the range a recipe stands).
local CHANCE = { [0] = 1, [1] = 0.75, [2] = 0.25 }

-- The recipe's colour as a rank (0 orange, 1 yellow, 2 green, 3 grey) and
-- the skill points one craft can give, when the game tells.
function C.Difficulty(spell)
	local T = C_TradeSkillUI
	local info = T and T.GetRecipeInfo and T.GetRecipeInfo(spell)
	if type(info) ~= "table" or info.relativeDifficulty == nil then return nil end
	local d, E = info.relativeDifficulty, Enum and Enum.TradeskillRelativeDifficulty
	local rank = tonumber(d)
	if E then
		if d == E.Optimal then rank = 0 elseif d == E.Medium then rank = 1 elseif d == E.Easy then rank = 2 elseif d == E.Trivial then rank = 3 end
	end
	return rank, tonumber(info.numSkillUps)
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
--   `get(k)` → n, ask, buy, sell, held, i: no table a reagent)
-- Returns { auction, merchant, disenchant, revenue, outlet ("auction",
-- "merchant", "none", "disenchant"), cost, profit, reagents = { { i, n, unit, vendor (bought from a
-- merchant), held, heldUnit, total, basis ("auction", "merchant",
-- "held") } } }; nil where a price it needs is unknown.
local function fromList(list)
	return function(k)
		local r = list[k]
		return r.n or 1, r.ask, r.buy, r.sell, r.held, r.i
	end
end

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
		local n, rAsk, buy, sell, held, id = get(k)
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

function C.Worth(o)
	local count, get = o.count, o.get
	if not get then
		local list = o.r or {}
		count, get = #list, fromList(list)
	end
	return worth(tonumber(o.ask), tonumber(o.sold), tonumber(o.cut), tonumber(o.lost), tonumber(o.vendor), tonumber(o.yield), count, get, nil, tonumber(o.de))
end

-- One craft of a recipe at today's prices, by the one valuation above:
-- what the product fetches at auction (after the house's cut and the
-- deposits expected to be lost) and from a merchant, the better one, what
-- the reagents cost (the cheaper of a merchant's price and today's value
-- at the auction house; those held at what selling them would net) and
-- the profit. `missing` lists what has no price; the profit is then
-- unknown. `memo`: prices already asked in this pass (a list of recipes
-- shares its reagents), so each item is priced once. `crafts`: as many
-- crafts at once (1 by default; what is held covers the first ones).
function C.Value(spell, memo, crafts)
	local s = ns.db and ((ns.db.schematics and ns.db.schematics[spell]) or (ns.db.unlearned and ns.db.unlearned[spell]))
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
		local onSale = ns.Scan and ns.Scan.Price and select(3, ns.Scan.Price(s.out))
		v.depositLoss = G.ExpectedDepositLoss(merchant, math.max(1, round(units)), G.SellThrough(sold, onSale), cut > 0.05)
		-- What it nets at auction, whatever the sales.
		v.net = round(netOfCut(ask, bps) * units) - v.depositLoss
	end
	local resale = 0
	local function get(k)
		local r = s.r[k]
		local id = r[1]
		local qty = (tonumber(r[2]) or 1) * crafts
		local _, value, _, _, vendor = priceOf(id)
		local have = tonumber(held(id)) or 0
		-- What the reagents would bring sold as they are (those bought from
		-- a merchant bring nothing back).
		if not vendor and value then resale = resale + netOfCut(value, bps) * qty end
		return qty, value, vendor, have > 0 and sellOf(id) or nil, have, id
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
	if not w.revenue then v.missing[#v.missing + 1] = itemName(s.out) end
	for _, x in ipairs(w.reagents) do
		if x.total == nil then v.missing[#v.missing + 1] = itemName(x.i) end
	end
	if w.profit then
		v.margin = (w.cost and w.cost > 0) and w.profit / w.cost or nil
		-- Selling the reagents as they are would bring more than the product.
		v.sellReagents = resale > w.revenue
	end
	v.craftable = C.Craftable(spell) or 0
	-- What one skill point costs with this recipe: the reagents, less what
	-- the product fetches, over the points a craft is expected to give.
	local rank, ups = C.Difficulty(spell)
	v.rank = rank
	local chance = rank and CHANCE[rank]
	if chance and v.cost and (ups == nil or ups > 0) then
		local points = chance * math.max(1, ups or 1) * crafts
		v.point = {
			chance = chance, ups = math.max(1, ups or 1), sells = sold ~= nil and sold >= 1,
			-- The product handed to a merchant: what the point costs for sure.
			sure = (v.cost - (w.merchant or 0)) / points,
			-- The product sold at auction at today's price.
			sold = v.net and (v.cost - v.net) / points or nil,
		}
		-- Where the product fetches the most (the one valuation).
		v.point.best = w.revenue and (v.cost - w.revenue) / points or v.point.sure
	end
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
		local onSale = ns.Scan and ns.Scan.Price and select(3, ns.Scan.Price(itemID))
		lost = G.ExpectedDepositLoss(merchant, 1, G.SellThrough(sold, onSale), cut > 0.05)
	end
	-- Gear this character can disenchant: what one gives, beside the sale.
	local D = ns.Disenchant
	local offer = D and D.CraftOffer and D.CraftOffer(itemID)
	local w = C.Worth({ ask = ask, sold = sold, cut = math.floor(cut * 10000 + 0.5), lost = lost, vendor = merchant, yield = 1, de = offer and offer.unit })
	if not w.revenue then return nil end
	w.offer = offer
	return w
end

-- The recipes of the open profession that still give skill, by the cost
-- of one point, the cheapest first.
function C.Leveling()
	local out = {}
	for _, v in ipairs(C.Recipes()) do
		if v.point then out[#out + 1] = v end
	end
	table.sort(out, function(a, b)
		if a.point.best ~= b.point.best then return a.point.best < b.point.best end
		return a.name < b.name
	end)
	return out
end

-- The open profession's skill: level, most it can reach now.
function C.Skill()
	local T = C_TradeSkillUI
	local info = T and T.GetBaseProfessionInfo and T.GetBaseProfessionInfo()
	if type(info) ~= "table" or not tonumber(info.skillLevel) then return nil end
	return tonumber(info.skillLevel), tonumber(info.maxSkillLevel)
end

-- Every recipe of the open profession this character knows, the most
-- profitable first; those with no price last.
function C.Recipes()
	local prof = currentProfession()
	local c = ns.Char()
	local known = c and c.recipes or {}
	local out, memo = {}, {}
	for spell, s in pairs(ns.db and ns.db.schematics or {}) do
		if type(s) == "table" and known[spell] and (not prof or not s.prof or s.prof == prof) then
			local v = C.Value(spell, memo)
			if v then out[#out + 1] = v end
		end
	end
	table.sort(out, function(a, b)
		if (a.profit ~= nil) ~= (b.profit ~= nil) then return a.profit ~= nil end
		if a.profit and b.profit and a.profit ~= b.profit then return a.profit > b.profit end
		return a.name < b.name
	end)
	return out
end

-- Where the prices of the recipes come from, in words.
function C.PriceSource()
	local scan = ns.Scan and ns.Scan.Last()
	local d = ns.AppData()
	if scan and (not d or (tonumber(scan.at) or 0) > (tonumber(d.generated) or 0)) then
		return string.format(ns.T("Prezzi: la tua %s.", "Prices: your %s."), ns.Scan.AgeText() or "scan")
	end
	if d then
		local age = ns.Session and ns.Session.DataAgeHours and ns.Session.DataAgeHours()
		if age and age >= 1 then return string.format(ns.T("Prezzi dell'app di %d h fa.", "The app's prices of %d h ago."), math.floor(age)) end
		return ns.T("Prezzi dell'app.", "The app's prices.")
	end
	if Auctionator and ns.Auctionator and ns.Auctionator.Price and type(Auctionator.API) == "table" then
		return ns.T("Prezzi: quelli di Auctionator. Una scansione all'asta li aggiorna tutti.", "Prices: Auctionator's. A scan at the auction house refreshes them all.")
	end
	return ns.T("Nessun prezzo: apri la casa d'aste, li leggo in pochi secondi.", "No prices: open the auction house, I read them in a few seconds.")
end

C.view = "plan"    -- "plan", "recipes" or "level"
C.offset = 0       -- first recipe shown (the list scrolls)
C.recipe = nil     -- recipe picked in the Recipes list
C.selected = 1
C.status = ""
C.pending = nil

-- Called from the button of the Recipes list: one craft of the recipe
-- picked.
function C.CraftRecipe()
	local spell = C.recipe
	local s = spell and ns.db.schematics[spell]
	if not s then return false end
	if (C.Craftable(spell) or 0) <= 0 then
		C.status = string.format(ns.T("Mancano i reagenti per %s.", "Reagents missing for %s."), ns.Plain(s.name or ""))
		return false
	end
	if not (C_TradeSkillUI and C_TradeSkillUI.CraftRecipe) then return false end
	C.pending = { spell = spell, count = 1, free = true }
	C_TradeSkillUI.CraftRecipe(spell, 1)
	C.status = string.format(ns.T("Creo 1 × %s…", "Crafting 1 × %s…"), ns.Plain(s.name or ""))
	return true
end

-- `count` crafts of a recipe in one cast: the game's CraftRecipe takes how
-- many to make as its second argument (as the plan's batches have always
-- used it). Only from a click or key press.
function C.CraftSpell(spell, count, name)
	if not (C_TradeSkillUI and C_TradeSkillUI.CraftRecipe) or not spell or (count or 0) <= 0 then return false end
	C.pending = { spell = spell, count = count }
	C_TradeSkillUI.CraftRecipe(spell, count)
	C.status = string.format(ns.T("Creo %d × %s…", "Crafting %d × %s…"), count, ns.Plain(name or ""))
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
	local rows = L.Rows(path, skill, max or 0)
	for _, r in ipairs(rows) do
		if r.kind == "r" and r.due then return { rank = r, slug = slug, prof = professionName } end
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
				enchant = (tonumber(r.step.p) or 0) == 0, learn = r.learn, slug = slug, prof = professionName, row = r, path = path, rows = rows, skill = skill }
		end
	end
	return nil
end

-- The path's current stretch, crafted from the panel's button or the key:
-- as many as the stretch takes and the bags allow, in one click.
function C.CraftPath()
	local cur = C.pathCurrent
	if not (cur and cur.known) then return false end
	local spell = cur.step.id
	local ready = C.Craftable(spell) or 0
	local n = cur.crafts and math.min(cur.crafts, ready) or ready
	if n <= 0 then
		C.status = string.format(ns.T("Mancano i reagenti per %s.", "Reagents missing for %s."), ns.Leveling.Name(cur.step))
		return false
	end
	return C.CraftSpell(spell, n, ns.Leveling.Name(cur.step))
end

-- Called from the button: one batch of the selected craft.
function C.CraftSelected()
	local e = C.Entries()[C.selected]
	if not e then return false end
	local count = math.min(e.n, e.craftable)
	if count <= 0 then
		C.status = string.format(ns.T("Mancano i reagenti per %s: guarda la lista della spesa.", "Reagents missing for %s: check the shopping list."), e.name)
		return false
	end
	if not (C_TradeSkillUI and C_TradeSkillUI.CraftRecipe) then return false end
	C.pending = { spell = e.spell, count = count }
	C_TradeSkillUI.CraftRecipe(e.spell, count)
	C.status = string.format(ns.T("Creo %d × %s…", "Crafting %d × %s…"), count, e.name)
	return true
end

function C.OnCrafted()
	local p = C.pending
	if not p then return end
	record(p.spell)
	p.count = p.count - 1
	if p.count <= 0 then C.pending = nil end
end

-- ------------------------------------------------------------------- panel

local function profitText(v)
	if not v.profit then return "|cff9e9e9e" .. ns.T("manca un prezzo", "a price is missing") .. "|r" end
	local even = math.floor(math.abs(v.profit) + 0.5) == 0
	local color = even and "|cff9e9e9e" or (v.profit > 0 and "|cff66db80" or "|cffff5c54")
	local text = color .. (even and ns.T("pari", "even") or ((v.profit < 0 and "-" or "+") .. ns.Money(math.abs(v.profit)))) .. "|r"
	if v.outlet == "merchant" then text = text .. " |cff9e9e9e" .. ns.T("(mercante)", "(merchant)") .. "|r" end
	if v.outlet == "disenchant" then text = text .. " |cff9e9e9e" .. string.format(ns.T("(disincanto ~%s)", "(disenchant ~%s)"), ns.Coins(v.disenchant)) .. "|r" end
	if v.sold then text = text .. string.format(" |cff9e9e9e· %d%s|r", math.floor(v.sold + 0.5), ns.T("/g", "/d")) end
	return text
end

-- The breakdown of a recipe, for the tooltip of its row: what the product
-- fetches at auction and from a merchant and which one counts, what each
-- reagent costs and how it is counted (bought at auction, from a merchant,
-- or held: what selling it would net), the profit; a tool's recipe and a
-- tool the recipe lacks.
function C.Explain(v)
	local lines = {}
	if v.out and C.IsTool(v.out) then
		lines[#lines + 1] = string.format(ns.T("Strumento: si crea una volta e resta nelle borse (%s).", "A tool: made once, it stays in your bags (%s)."),
			C.HasTool(v.out) and ns.T("ce l'hai già", "you have it already") or (v.cost and string.format(ns.T("costa %s", "costs %s"), ns.Money(v.cost)) or ns.T("costo sconosciuto", "cost unknown")))
	end
	if v.ask then
		lines[#lines + 1] = string.format(ns.T("Si vende a %s: netti %s dopo il taglio e i depositi%s.", "Sells at %s: %s net after the cut and the deposits%s."), ns.Money(v.ask), ns.Money(v.net or 0),
			v.yield ~= 1 and string.format(ns.T(" (ne escono %.1f)", " (makes %.1f)"), v.yield) or "")
	end
	if v.merchant then lines[#lines + 1] = string.format(ns.T("Un mercante paga %s.", "A merchant pays %s."), ns.Money(v.merchant)) end
	if v.outlet == "merchant" and v.auction then
		lines[#lines + 1] = ns.T("Conta il mercante: paga più dell'asta.", "The merchant counts: it pays more than the auction house.")
	elseif v.outlet == "merchant" then
		lines[#lines + 1] = ns.T("Conta il mercante.", "The merchant counts.")
	elseif v.outlet == "none" then
		lines[#lines + 1] = ns.T("Non si vende e i mercanti non lo comprano: non vale niente.", "It does not sell and merchants do not buy it: it is worth nothing.")
	end
	-- Gear this character can disenchant: what it gives, and whether that counts.
	if v.disenchant and v.offer then
		local basis = v.offer.observed and string.format(ns.T("in media, osservato su %d", "on average, observed over %d"), v.offer.observed) or ns.T("in media, stima", "on average, estimate")
		lines[#lines + 1] = string.format(ns.T("Disincantato rende ~%s (%s).", "Disenchanted it gives ~%s (%s)."), ns.Money(v.disenchant), basis)
		if v.outlet == "disenchant" then
			lines[#lines + 1] = ns.T("Conta il disincanto: rende più che venderlo. Da disincantare.", "Disenchanting counts: it gives more than selling it. To disenchant.")
		end
	end
	for _, r in ipairs(v.reagents) do
		local how = ""
		if r.basis == "held" then
			how = ns.T(" (ce l'hai: quanto renderebbe venderlo)", " (held: what selling it would net)")
		elseif (r.held or 0) > 0 then
			how = string.format(ns.T(" (%d li hai: quanto renderebbe venderli; il resto %s)", " (%d held: what selling them would net; the rest %s)"), r.held,
				r.vendor and ns.T("dal mercante", "from a merchant") or ns.T("all'asta", "at auction"))
		elseif r.vendor then
			how = ns.T(" (mercante)", " (merchant)")
		end
		lines[#lines + 1] = string.format("%d × %s: %s", r.n, itemName(r.i), r.total and (ns.Money(math.floor(r.total + 0.5)) .. how) or ns.T("prezzo sconosciuto", "price unknown"))
	end
	local tool = C.MissingTool(v.spell)
	if tool then lines[#lines + 1] = string.format(ns.T("Serve %s: non ce l'hai.", "Needs %s: you do not have it."), C.ToolName(tool)) end
	if v.profit then
		lines[#lines + 1] = string.format(ns.T("Profitto a creazione: %s%s", "Profit per craft: %s%s"), (v.profit < 0 and "-" or "+") .. ns.Money(math.abs(v.profit)), v.margin and string.format(" (%d%%)", math.floor(v.margin * 100 + 0.5)) or "")
		if v.sellReagents then lines[#lines + 1] = ns.T("Rende di più vendere i reagenti così come sono.", "Selling the reagents as they are pays more.") end
	else
		lines[#lines + 1] = string.format(ns.T("Manca il prezzo di: %s.", "No price for: %s."), table.concat(v.missing, ", "))
	end
	lines[#lines + 1] = v.sold and string.format(ns.T("Se ne vendono circa %d al giorno.", "About %d sell a day."), math.floor(v.sold + 0.5))
		or ns.T("Vendite al giorno sconosciute: creane poche alla volta.", "Sales a day unknown: craft a few at a time.")
	return lines
end

local RANK_COLOR = { [0] = "|cffff8040", [1] = "|cffffff00", [2] = "|cff40bf40" }

local function pointText(v)
	local cost = v.point.best
	local text = cost <= 0 and ("|cff66db80" .. ns.T("in guadagno", "at a profit") .. "|r") or (ns.Money(math.floor(cost + 0.5)) .. ns.T("/punto", "/point"))
	if v.craftable > 0 then text = text .. string.format(" |cff9e9e9e· %d|r", v.craftable) end
	return text
end

-- The sum behind the cost of a point, for the tooltip of its row.
function C.ExplainPoint(v)
	local p, lines = v.point, {}
	local colour = ({ [0] = ns.T("arancione: un punto a ogni creazione", "orange: a point at every craft"), [1] = ns.T("gialla: circa 3 punti ogni 4 creazioni (stima)", "yellow: about 3 points in 4 crafts (estimate)"), [2] = ns.T("verde: circa 1 punto ogni 4 creazioni (stima)", "green: about 1 point in 4 crafts (estimate)") })[v.rank]
	lines[#lines + 1] = ns.T("Ricetta ", "Recipe ") .. colour .. (p.ups > 1 and string.format(ns.T(", fino a %d punti", ", up to %d points"), p.ups) or "") .. "."
	lines[#lines + 1] = string.format(ns.T("Reagenti per una creazione: %s.", "Reagents for one craft: %s."), ns.Money(v.cost))
	lines[#lines + 1] = string.format(ns.T("Col prodotto dato al mercante: %s a punto.", "With the product given to a merchant: %s a point."), ns.Money(math.max(0, math.floor(p.sure + 0.5))))
	if p.sold then
		local at = p.sold <= 0 and ns.T("sale in guadagno", "levels at a profit") or (ns.Money(math.floor(p.sold + 0.5)) .. ns.T(" a punto", " a point"))
		lines[#lines + 1] = string.format(ns.T("Col prodotto venduto all'asta a %s: %s%s", "With the product sold at auction at %s: %s%s"), ns.Money(v.ask), at,
			p.sells and "." or (v.outlet == "auction" and ns.T(" (vendite al giorno sconosciute).", " (sales a day unknown).") or ns.T(" (non so se si vende: conta il mercante).", " (no sales data: the merchant figure counts).")))
	end
	-- What counts: where the product fetches the most.
	if p.best then
		local at = p.best <= 0 and ns.T("in guadagno", "at a profit") or (ns.Money(math.floor(p.best + 0.5)) .. ns.T(" a punto", " a point"))
		lines[#lines + 1] = string.format(ns.T("Conta: %s (%s).", "Counted: %s (%s)."), at,
			v.outlet == "merchant" and ns.T("al mercante", "to a merchant") or (v.outlet == "auction" and ns.T("all'asta", "at auction") or ns.T("il prodotto non vale niente", "the product is worth nothing")))
	end
	return lines
end

-- The path of the open profession: the app's, or the addon's own.
local function openPath()
	local T = C_TradeSkillUI
	local info = T and T.GetBaseProfessionInfo and T.GetBaseProfessionInfo()
	if not (ns.Leveling and type(info) == "table") then return nil end
	return ns.Leveling.Path(info.professionName)
end

-- The craft button beside the materials button (the path), or alone.
local function layoutButtons(f, withShop)
	f.craft:ClearAllPoints()
	if withShop then
		f.craft:SetSize(200, 28)
		f.craft:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 14)
		f.shop:Show()
	else
		f.craft:SetSize(312, 28)
		f.craft:SetPoint("BOTTOM", f, "BOTTOM", 0, 14)
		f.shop:Hide()
	end
end

-- The Level up tab with the app's path: the steps still ahead of the
-- skill, the first row switching to the recipes of right now.
local function refreshPath(f, path, slug, skill, max)
	local L = ns.Leveling
	local rows = L.Rows(path, skill, max)
	local list = { { toggle = "now" } }
	for _, r in ipairs(rows) do list[#list + 1] = r end
	C.shown, C.path = list, { path = path, slug = slug, rows = rows, skill = skill }
	C.offset = math.max(0, math.min(C.offset, math.max(0, #list - ROWS)))
	-- The recipe the button crafts: the one picked, else the current step's.
	local current
	-- (A tool to make once comes first, as its own step.)
	local function craftable(r) return r.kind == "c" or (r.kind == "t" and r.spell ~= nil) end
	for _, r in ipairs(rows) do
		if craftable(r) then
			if r.step.id == C.recipe then current = r break end
			current = current or r
		end
	end
	if current and current.step.id ~= C.recipe then
		local picked = false
		for _, r in ipairs(rows) do if craftable(r) and r.step.id == C.recipe then picked = true end end
		if not picked then C.recipe = current.step.id end
	end
	for r = 1, ROWS do
		local row, v = f.rows[r], list[C.offset + r]
		row.value = v or false
		if v and v.toggle then
			row.left:SetText("|cffd9b866" .. string.format(ns.T("Percorso fino a %d", "Path to %d"), tonumber(path.target) or 300) .. "|r")
			row.right:SetText(ns.T("clic: ricette di adesso", "click: recipes right now"))
			row.left:SetTextColor(0.85, 0.72, 0.4)
			row:Show()
		elseif v then
			local left, right = L.RowText(v, skill)
			row.left:SetText(left)
			row.right:SetText(right)
			if (v.kind == "c" or v.kind == "t") and v.step.id == C.recipe then row.left:SetTextColor(0.85, 0.72, 0.4) else row.left:SetTextColor(0.85, 0.85, 0.85) end
			row:Show()
		else
			row:Hide()
		end
	end
	layoutButtons(f, true)
	-- (The next step's shopping, sent by itself, is not the whole path: the
	-- button still offers that.)
	f.shop:SetText((L.Sent() == slug and not L.SentStep()) and ns.T("Togli spesa", "Clear list") or ns.T("Spesa all'asta", "Shopping"))
	local ready = current and current.known and C.Craftable(current.step.id) or nil
	C.pathCurrent = current
	if current and not current.known then
		f.craft:SetText(ns.T("Ricetta da imparare", "Recipe to learn"))
		f.craft:Disable()
	elseif current and (tonumber(current.step.p) or 0) == 0 then
		-- An enchantment needs the item it goes on: the game's window casts it.
		f.craft:SetText((ready or 0) > 0 and string.format(ns.T("Dalla finestra del gioco (%d pronti)", "From the game's window (%d ready)"), ready) or ns.T("Mancano reagenti", "Missing reagents"))
		f.craft:Disable()
	elseif current then
		-- The whole stretch in one click, as far as the bags allow.
		local n = current.crafts and math.min(current.crafts, ready or 0) or (ready or 0)
		local label = ns.T("Mancano reagenti", "Missing reagents")
		-- The gold less the reserve does not pay what one craft lacks: no
		-- count, the status says what to sell first.
		local cap = n == 0 and L.Capital(current, path)
		if cap and cap.short then label = ns.T("Capitale insufficiente", "Not enough capital") end
		if n > 0 and current.crafts and n >= current.crafts then
			label = string.format(ns.T("Crea tutti (%d)", "Craft all (%d)"), n)
		elseif n > 0 then
			label = string.format(ns.T("Crea %d di %d", "Craft %d of %d"), n, current.crafts or n)
		end
		f.craft:SetText(label)
		if n > 0 and not C.pending then f.craft:Enable() else f.craft:Disable() end
	else
		f.craft:SetText(ns.T("Niente da creare", "Nothing to craft"))
		f.craft:Disable()
	end
	f.status:SetText(C.status ~= "" and C.status or L.Status(path, rows, skill, max, slug))
end

local function refreshLevel(f)
	local path, slug = openPath()
	local skillNow, maxNow = C.Skill()
	if path and skillNow and C.levelMode ~= "now" then return refreshPath(f, path, slug, skillNow, maxNow or 0) end
	C.path, C.pathCurrent = nil, nil
	layoutButtons(f, false)
	local recipes = C.Leveling()
	-- With a path from the app, the first row leads back to it.
	if path and skillNow then
		local list = { { toggle = "path" } }
		for _, v in ipairs(recipes) do list[#list + 1] = v end
		recipes = list
	end
	C.shown = recipes
	C.offset = math.max(0, math.min(C.offset, math.max(0, #recipes - ROWS)))
	local picked
	for r = 1, ROWS do
		local row, v = f.rows[r], recipes[C.offset + r]
		row.value = v or false
		if v and v.toggle then
			row.left:SetText("|cffd9b866" .. ns.T("Ricette di adesso", "Recipes right now") .. "|r")
			row.right:SetText(ns.T("clic: percorso fino a 300", "click: the path to 300"))
			row.left:SetTextColor(0.85, 0.72, 0.4)
			row:Show()
		elseif v then
			row.left:SetText((RANK_COLOR[v.rank] or "") .. v.name .. "|r")
			row.right:SetText(pointText(v))
			row.left:SetTextColor(0.85, 0.85, 0.85)
			if v.spell == C.recipe then picked = v end
			row:Show()
		else
			row:Hide()
		end
	end
	if not picked then
		for _, v in ipairs(recipes) do if v.spell == C.recipe then picked = v end end
	end
	if picked then
		f.craft:SetText(picked.craftable > 0 and string.format(ns.T("Crea 1 (%d pronti)", "Craft 1 (%d ready)"), picked.craftable) or ns.T("Mancano reagenti", "Missing reagents"))
		if picked.craftable > 0 and not C.pending then f.craft:Enable() else f.craft:Disable() end
	else
		f.craft:SetText(ns.T("Scegli una ricetta", "Pick a recipe"))
		f.craft:Disable()
	end
	local skill, max = C.Skill()
	local status
	if C.status ~= "" then
		status = C.status
	elseif skill and max and skill >= max then
		status = string.format(ns.T("Abilità %d di %d: sei al massimo, passa dall'istruttore.", "Skill %d of %d: at the cap, visit the trainer."), skill, max)
	elseif #C.Leveling() == 0 then
		status = ns.T("Nessuna ricetta che dia punti con un prezzo noto: impara ricette nuove dall'istruttore, o fai una scansione all'asta.", "No recipe that gives skill with a known price: learn new recipes at the trainer, or scan the auction house.")
	else
		local best = C.Leveling()[1]
		status = (skill and max and string.format(ns.T("Abilità %d di %d. ", "Skill %d of %d. "), skill, max) or "")
			.. string.format(ns.T("Il punto più economico adesso: %s.", "The cheapest point right now: %s."), best.name)
	end
	f.status:SetText(status)
end

local function refreshRecipes(f)
	local recipes = C.Recipes()
	C.shown = recipes
	C.offset = math.max(0, math.min(C.offset, math.max(0, #recipes - ROWS)))
	local picked
	for r = 1, ROWS do
		local row, v = f.rows[r], recipes[C.offset + r]
		row.value = v or false
		if v then
			row.left:SetText(v.name)
			row.right:SetText(profitText(v))
			if v.spell == C.recipe then picked = v row.left:SetTextColor(0.85, 0.72, 0.4) else row.left:SetTextColor(0.85, 0.85, 0.85) end
			row:Show()
		else
			row:Hide()
		end
	end
	if not picked then
		for _, v in ipairs(recipes) do if v.spell == C.recipe then picked = v end end
	end
	if picked then
		f.craft:SetText(picked.craftable > 0 and string.format(ns.T("Crea 1 (%d pronti)", "Craft 1 (%d ready)"), picked.craftable) or ns.T("Mancano reagenti", "Missing reagents"))
		if picked.craftable > 0 and not C.pending then f.craft:Enable() else f.craft:Disable() end
	else
		f.craft:SetText(ns.T("Scegli una ricetta", "Pick a recipe"))
		f.craft:Disable()
	end
	local status
	if #recipes == 0 then
		status = ns.T("Nessuna ricetta registrata per questa professione: scorri l'elenco del gioco una volta.", "No recipe recorded for this profession: scroll the game's list once.")
	elseif C.status ~= "" then
		status = C.status
	else
		status = C.PriceSource()
		if #recipes > ROWS then status = status .. string.format(ns.T(" %d–%d di %d: scorri con la rotella.", " %d–%d of %d: scroll with the wheel."), C.offset + 1, math.min(#recipes, C.offset + ROWS), #recipes) end
	end
	f.status:SetText(status)
end

local function refresh()
	local f = C.frame
	if not f or not f:IsShown() then return end
	for view, tab in pairs(f.tabs) do
		if view == C.view then tab:Disable() else tab:Enable() end
	end
	if C.view == "level" then return refreshLevel(f) end
	layoutButtons(f, false)
	if C.view == "recipes" then return refreshRecipes(f) end
	local entries = C.Entries()
	if C.selected > #entries then C.selected = math.max(1, #entries) end
	-- Until a row is picked, the selection moves to the first craft the bags
	-- allow when the chosen one has no reagents yet, so the button does not
	-- wait on a blocked row.
	local chosen = entries[C.selected]
	if not C.picked and chosen and math.min(chosen.n, chosen.craftable) <= 0 then
		for idx, e in ipairs(entries) do
			if math.min(e.n, e.craftable) > 0 then C.selected = idx break end
		end
	end
	for r = 1, ROWS do
		local row, e = f.rows[r], entries[r]
		row.value = false
		if e then
			row.left:SetText(string.format("%s ×%d%s", e.name, e.n, C.OutletText(e)))
			-- A planned craft that would lose money at the prices of now says so.
			local profit = (e.now and e.now < 0) and ("|cffff5c54" .. ns.T("ora in perdita", "at a loss now") .. "|r") or ns.Money(e.profit)
			row.right:SetText(string.format("%s · %d %s", profit, e.craftable, ns.T("pronti", "ready")))
			if r == C.selected then row.left:SetTextColor(0.85, 0.72, 0.4) else row.left:SetTextColor(0.85, 0.85, 0.85) end
			row:Show()
		else
			row:Hide()
		end
	end
	local e = entries[C.selected]
	if e then
		local count = math.min(e.n, e.craftable)
		f.craft:SetText(count > 0 and string.format(ns.T("Crea %d", "Craft %d"), count) or ns.T("Mancano reagenti", "Missing reagents"))
		if count > 0 and not C.pending then f.craft:Enable() else f.craft:Disable() end
	else
		f.craft:SetText(ns.T("Niente da creare", "Nothing to craft"))
		f.craft:Disable()
	end
	f.status:SetText(#entries == 0 and ns.T("Nessuna creazione del piano per questa professione: guarda Profitto.", "No planned craft for this profession: see Profit.") or C.status)
end
C.Refresh = refresh

function C.Build()
	if C.frame then return C.frame end
	local parent = ProfessionsFrame or TradeSkillFrame or UIParent
	local f = CreateFrame("Frame", "AzerothCapitalCraftPanel", parent, "BasicFrameTemplateWithInset")
	ns.Windows.Escape("AzerothCapitalCraftPanel")
	-- (Room under the eight rows for three lines of status.)
	f:SetSize(340, 344)
	-- Beside the profession window, clear of the tabs the game draws along
	-- its right edge (and that must stay clickable); on the screen when
	-- that window is another addon's. Dragged, it stays where it is put.
	ns.Windows.Attach(f, "craft", "craft", function(frame, host)
		if host then frame:SetPoint("TOPLEFT", host, "TOPRIGHT", 48, 0) else frame:SetPoint("RIGHT", UIParent, "RIGHT", -40, 0) end
	end)
	ns.Windows.Place("craft")
	f:Hide()
	local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	title:SetPoint("TOP", f, "TOP", 0, -6)
	title:SetText(ns.T("Pannello professione", "Profession panel"))
	f.tabs = {}
	local labels = { plan = ns.T("Piano", "Plan"), recipes = ns.T("Profitto", "Profit"), level = ns.T("Per salire", "Level up") }
	for i, view in ipairs({ "plan", "recipes", "level" }) do
		local tab = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		tab:SetSize(102, 20)
		tab:SetPoint("TOPLEFT", f, "TOPLEFT", 14 + (i - 1) * 105, -30)
		tab:SetText(labels[view])
		tab:SetScript("OnClick", function() C.SetView(view) end)
		f.tabs[view] = tab
	end
	-- The Recipes list scrolls with the mouse wheel.
	if f.EnableMouseWheel then f:EnableMouseWheel(true) end
	f:SetScript("OnMouseWheel", function(_, delta)
		if C.view == "plan" then return end
		C.offset = math.max(0, C.offset - (tonumber(delta) or 0) * 3)
		C.Refresh()
	end)
	f.rows = {}
	for r = 1, ROWS do
		local row = CreateFrame("Button", nil, f)
		row:SetSize(312, 22)
		row:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -58 - (r - 1) * 24)
		-- Name and figures in their own columns: a long recipe name is cut
		-- short instead of running under the profit.
		row.left = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.left:SetPoint("LEFT", row, "LEFT", 0, 0)
		row.left:SetWidth(186)
		row.left:SetJustifyH("LEFT")
		row.left:SetWordWrap(false)
		row.right = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		row.right:SetPoint("RIGHT", row, "RIGHT", 0, 0)
		row.right:SetWidth(122)
		row.right:SetJustifyH("RIGHT")
		row.right:SetWordWrap(false)
		row:SetScript("OnClick", function()
			if C.view ~= "plan" then
				local v = row.value
				if v and v.toggle then
					-- The first row of Level up: the app's path, or the recipes of now.
					C.levelMode, C.status, C.offset = v.toggle, "", 0
				elseif v and v.kind == "r" then
					-- The rank's trainer (or where its book or quest is): on
					-- its way, with TomTom or the map's pin.
					C.status = ""
					local place = ns.Places and ns.Places.ForRank(v.step.places)
					if place then ns.Places.Go(place) end
				elseif v then
					local spell = v.kind == "c" and v.step.id or v.spell
					C.recipe, C.status = spell, ""
					-- The game's own window shows the recipe too.
					if C_TradeSkillUI and C_TradeSkillUI.OpenRecipe then pcall(C_TradeSkillUI.OpenRecipe, spell) end
				end
			else
				C.selected, C.picked = r, true
			end
			refresh()
		end)
		row:SetScript("OnEnter", function(self)
			local v = self.value
			if not (v and GameTooltip) then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			if v.toggle then
				GameTooltip:AddLine(ns.T("Per salire", "Level up"), 0.85, 0.72, 0.4)
				local path = (C.path and C.path.path) or openPath()
				GameTooltip:AddLine((path and path.own)
					and ns.T("Il percorso fino a 300 è calcolato qui in gioco, ai prezzi della tua asta; «ricette di adesso» guarda solo quelle che conosci, ai prezzi di questo momento.", "The path to 300 is worked out here in the game, at your auction house's prices; “recipes right now” looks only at the ones you know, at this moment's prices.")
					or ns.T("Il percorso fino a 300 lo calcola l'app ai prezzi della tua asta; «ricette di adesso» guarda solo quelle che conosci, ai prezzi di questo momento.", "The path to 300 is worked out by the app at your auction house's prices; “recipes right now” looks only at the ones you know, at this moment's prices."), 1, 1, 1, true)
				for _, line in ipairs((path and type(path.notes) == "table") and path.notes or {}) do GameTooltip:AddLine(tostring(line), 0.75, 0.75, 0.75, true) end
			elseif v.kind then
				GameTooltip:AddLine(v.kind == "c" and ns.Leveling.Name(v.step) or tostring(v.step.n), 0.85, 0.72, 0.4)
				for _, line in ipairs(ns.Leveling.Explain(v, C.path and C.path.skill or 0, C.path and C.path.slug)) do GameTooltip:AddLine(line, 1, 1, 1, true) end
				local place = v.kind == "r" and ns.Places and ns.Places.ForRank(v.step.places)
				if place then GameTooltip:AddLine(ns.Places.Hint(place), 0.6, 0.9, 0.6, true) end
			else
				GameTooltip:AddLine(v.name, 0.85, 0.72, 0.4)
				for _, line in ipairs((C.view == "level" and v.point) and C.ExplainPoint(v) or C.Explain(v)) do GameTooltip:AddLine(line, 1, 1, 1, true) end
			end
			GameTooltip:Show()
		end)
		row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		f.rows[r] = row
	end
	f.status = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.status:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 50)
	f.status:SetWidth(312)
	f.status:SetJustifyH("LEFT")
	f.craft = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.craft:SetSize(312, 28)
	f.craft:SetPoint("BOTTOM", f, "BOTTOM", 0, 14)
	f.craft:SetScript("OnClick", function()
		if C.view == "plan" then
			ns.Safe(C.CraftSelected)
		elseif C.view == "level" and C.path then
			ns.Safe(C.CraftPath)
		else
			ns.Safe(C.CraftRecipe)
		end
		refresh()
	end)
	-- With the path: what is left of it to buy goes to the auction panel's
	-- Buy tab (a second click takes it back). Nothing is bought here.
	f.shop = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.shop:SetSize(108, 28)
	f.shop:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 14)
	f.shop:SetScript("OnClick", function() ns.Safe(C.ToggleShopping) refresh() end)
	f.shop:Hide()
	C.frame = f
	return f
end

-- Sends what the rest of the path buys at the auction house to the Buy
-- tab, or takes it back.
function C.ToggleShopping()
	local L, p = ns.Leveling, C.path
	if not (L and p) then return end
	-- What the auction house put there by itself is the next step alone:
	-- the button sends the whole path in its place.
	if L.Sent() == p.slug and not L.SentStep() then
		L.ClearBuy()
		-- Taken back by hand: not sent again by itself.
		L.SetAuto(false)
		C.status = ns.T("Materiali del percorso tolti dalla scheda Compra.", "The path's materials are off the Buy tab.")
		return
	end
	L.SetAuto(true)
	local n, vendor, spare, recipes = L.SendToBuy(p.path, p.slug, p.rows)
	if n == 0 and #vendor == 0 then
		C.status = ns.T("Niente da comprare per il resto del percorso.", "Nothing to buy for the rest of the path.")
		return
	end
	local text = string.format(ns.T("%d materiali nella scheda Compra dell'asta.", "%d materials on the auction panel's Buy tab."), n - (recipes or 0))
	-- The recipes to learn are bought with the materials, and listed first.
	if (recipes or 0) > 0 then
		text = string.format(ns.T("Nella scheda Compra dell'asta: %d %s da imparare (in cima) e %d materiali.", "On the auction panel's Buy tab: %d %s to learn (at the top) and %d materials."), recipes,
			recipes == 1 and ns.T("ricetta", "recipe") or ns.T("ricette", "recipes"), n - recipes)
	end
	-- The crafts shown are averages: the list buys what makes each stretch
	-- sure, and says so.
	if (spare or 0) > 0 then
		text = text .. " " .. string.format(ns.T("Bastano %d volte su 100 (%d creazioni oltre la media; l'avanzo si rivende).",
			"Enough %d times in 100 (%d crafts over the average; what is left over sells again)."), math.floor(L.Sure() * 100 + 0.5), spare)
	end
	if #vendor > 0 then
		local names = {}
		for k = 1, math.min(3, #vendor) do names[k] = string.format("%d × %s", vendor[k].n, tostring(vendor[k].name)) end
		text = text .. " " .. ns.T("Dal mercante: ", "From a merchant: ") .. table.concat(names, ", ") .. (#vendor > 3 and "…" or ".")
	end
	C.status = text
end

function C.SetView(view)
	C.view, C.status, C.offset = (view == "recipes" or view == "level") and view or "plan", "", 0
	refresh()
end

-- The panel opens with the profession window: on the plan when it has
-- crafts for this profession, else on the recipes and their profit.
local function show()
	-- One of the optional panels: off by default, the game's window shows the
	-- profit, the plan's marks and quantity by itself (NativeCraft.lua).
	if not (ns.PanelsOn() and ns.db.settings.craftPanel ~= false) then return end
	local planned = ns.AppData() and #C.Entries() > 0
	local recipes = #C.Recipes()
	-- An enchanter knows no recipe that makes an item: the path is the panel.
	if not planned and recipes == 0 and not openPath() then return end
	local f = C.Build()
	if not f:IsShown() then
		C.view, C.offset = planned and "plan" or (recipes > 0 and "recipes" or "level"), 0
		ns.Windows.Place("craft")
		f:Show()
	end
	refresh()
end
C.Show = show

ns.On("TRADE_SKILL_SHOW", function()
	C.picked, C.open = false, true
	ns.Debounce("craftpanel", 0.6, show)
end)
ns.On("TRADE_SKILL_LIST_UPDATE", function()
	ns.Debounce("craftrefresh", 0.4, function()
		if C.frame and C.frame:IsShown() then refresh() elseif C.open then show() end
	end)
end)
ns.On("BAG_UPDATE_DELAYED", function() refresh() end)
ns.On("TRADE_SKILL_ITEM_CRAFTED_RESULT", function() C.OnCrafted() refresh() end)
-- Only the batch's own spell ends it: a failed cast of anything else (a
-- mount, a buff) leaves the count alone.
local function castEnded(_, unit, _, spellID)
	if unit == "player" and C.pending and (spellID == nil or spellID == C.pending.spell) then
		C.pending = nil
		refresh()
	end
end
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
	if unit == "player" then C.Produced(spellID) end
end)
ns.On("UNIT_SPELLCAST_INTERRUPTED", castEnded)
ns.On("UNIT_SPELLCAST_FAILED", castEnded)
ns.On("TRADE_SKILL_CLOSE", function() C.pending, C.open = nil, false if C.frame then C.frame:Hide() end end)
