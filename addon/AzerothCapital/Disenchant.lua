-- Azeroth Capital — disenchanting. For an item that can be disenchanted,
-- one line in its tooltip says whether to disenchant it, sell it to a
-- merchant or put it up for auction, the three numbers beside it, the
-- better first (each result with its chance and value under Shift); at
-- the auction house, whether buying a listing to disenchant it earns or
-- loses; on an essence, whether three lesser fetch more than one greater
-- (or the reverse); for an enchanter, the gear on sale below what
-- disenchanting it gives, among the bargains (D.Deals; what was bought for
-- it is never offered for sale, D.Held). The player's own disenchants are
-- recorded on this computer (AzerothCapitalDB.disenchants) and added from
-- the first to the estimate of their band (D.Counted). Their weekly counts
-- are shared only after the player's yes (Share.lua).
--
-- The rules are game facts used as an estimate: the classic-era game's
-- disenchanting (WoW Forever runs classic-era content), by quality, item
-- level band and armor or weapon, each possible result with its chance
-- and quantities, and the Enchanting skill an item of a level needs.
-- They were written as game facts after checking two public sources
-- against each other (the Wowpedia wiki's "Disenchanting tables" page and
-- foreverdb.net's disenchanting page, its classic data). Forever may
-- differ: a report on the game's bug tracker says green weapons of item
-- level 21-30 give no essence there. What the player's own disenchants
-- give is measured for that reason.
--
-- The engine has the same rules and the same valuation (capital-core
-- disenchant.rs); the shared cases are fixtures/parity.lua's
-- `disenchant_rules`, `disenchant`, `essence`, `essence_value`,
-- `essence_buy` and `de_deal`. An essence is worth the better of selling it
-- as it is and converted (D.EssenceValue); one is bought as the other one
-- of its tier when that costs less (D.EssenceBuy: Crafting.lua, Sets.lua,
-- Planner.lua and Leveling.lua use it). Buying and
-- disenchanting stay the player's own click and cast: nothing here does
-- either.

local _, ns = ...
local D = {}
ns.Disenchant = D
local N = ns.Native

local function T(it, en) return ns.T(it, en) end

-- ------------------------------------------------------------- the rules

-- The materials, as the client numbers them.
local STRANGE, SOUL, VISION, DREAM, ILLUSION = 10940, 11083, 11137, 11176, 16204
local LESSER_MAGIC, GREATER_MAGIC, LESSER_ASTRAL, GREATER_ASTRAL = 10938, 10939, 10998, 11082
local LESSER_MYSTIC, GREATER_MYSTIC, LESSER_NETHER, GREATER_NETHER = 11134, 11135, 11174, 11175
local LESSER_ETERNAL, GREATER_ETERNAL = 16202, 16203
local SMALL_GLIMMERING, LARGE_GLIMMERING, SMALL_GLOWING, LARGE_GLOWING = 10978, 11084, 11138, 11139
local SMALL_RADIANT, LARGE_RADIANT, SMALL_BRILLIANT, LARGE_BRILLIANT = 11177, 11178, 14343, 14344
local NEXUS = 20725

-- Each tier's lesser and greater essence: three lesser make one greater,
-- one greater splits into three lesser (a right-click in the bags).
D.ESSENCES = {
	{ LESSER_MAGIC, GREATER_MAGIC }, { LESSER_ASTRAL, GREATER_ASTRAL }, { LESSER_MYSTIC, GREATER_MYSTIC },
	{ LESSER_NETHER, GREATER_NETHER }, { LESSER_ETERNAL, GREATER_ETERNAL },
}

-- The rules, in the order they are looked up: { quality (2 green, 3 blue,
-- 4 epic), "armor" or "weapon" (nil: both), the band's highest item level
-- (nil: no limit), its results { item, chance, least, most } }. Green
-- armor gives mostly dust, a green weapon mostly essence (the two chances
-- swapped); a blue item a shard, an epic shards or a Nexus Crystal.
D.RULES = {
	{ 2, "armor", 15, { { STRANGE, 0.80, 1, 2 }, { LESSER_MAGIC, 0.20, 1, 2 } } },
	{ 2, "armor", 20, { { STRANGE, 0.75, 2, 3 }, { GREATER_MAGIC, 0.20, 1, 2 }, { SMALL_GLIMMERING, 0.05, 1, 1 } } },
	{ 2, "armor", 25, { { STRANGE, 0.75, 4, 6 }, { LESSER_ASTRAL, 0.15, 1, 2 }, { SMALL_GLIMMERING, 0.10, 1, 1 } } },
	{ 2, "armor", 30, { { SOUL, 0.75, 1, 2 }, { GREATER_ASTRAL, 0.20, 1, 2 }, { LARGE_GLIMMERING, 0.05, 1, 1 } } },
	{ 2, "armor", 35, { { SOUL, 0.75, 2, 5 }, { LESSER_MYSTIC, 0.20, 1, 2 }, { SMALL_GLOWING, 0.05, 1, 1 } } },
	{ 2, "armor", 40, { { VISION, 0.75, 1, 2 }, { GREATER_MYSTIC, 0.20, 1, 2 }, { LARGE_GLOWING, 0.05, 1, 1 } } },
	{ 2, "armor", 45, { { VISION, 0.75, 2, 5 }, { LESSER_NETHER, 0.20, 1, 2 }, { SMALL_RADIANT, 0.05, 1, 1 } } },
	{ 2, "armor", 50, { { DREAM, 0.75, 1, 2 }, { GREATER_NETHER, 0.20, 1, 2 }, { LARGE_RADIANT, 0.05, 1, 1 } } },
	{ 2, "armor", 55, { { DREAM, 0.75, 2, 5 }, { LESSER_ETERNAL, 0.20, 1, 2 }, { SMALL_BRILLIANT, 0.05, 1, 1 } } },
	{ 2, "armor", 60, { { ILLUSION, 0.75, 1, 2 }, { GREATER_ETERNAL, 0.20, 1, 2 }, { LARGE_BRILLIANT, 0.05, 1, 1 } } },
	{ 2, "armor", nil, { { ILLUSION, 0.75, 2, 5 }, { GREATER_ETERNAL, 0.20, 2, 3 }, { LARGE_BRILLIANT, 0.05, 1, 1 } } },
	{ 2, "weapon", 15, { { STRANGE, 0.20, 1, 2 }, { LESSER_MAGIC, 0.80, 1, 2 } } },
	{ 2, "weapon", 20, { { STRANGE, 0.20, 2, 3 }, { GREATER_MAGIC, 0.75, 1, 2 }, { SMALL_GLIMMERING, 0.05, 1, 1 } } },
	{ 2, "weapon", 25, { { STRANGE, 0.15, 4, 6 }, { LESSER_ASTRAL, 0.75, 1, 2 }, { SMALL_GLIMMERING, 0.10, 1, 1 } } },
	{ 2, "weapon", 30, { { SOUL, 0.20, 1, 2 }, { GREATER_ASTRAL, 0.75, 1, 2 }, { LARGE_GLIMMERING, 0.05, 1, 1 } } },
	{ 2, "weapon", 35, { { SOUL, 0.20, 2, 5 }, { LESSER_MYSTIC, 0.75, 1, 2 }, { SMALL_GLOWING, 0.05, 1, 1 } } },
	{ 2, "weapon", 40, { { VISION, 0.20, 1, 2 }, { GREATER_MYSTIC, 0.75, 1, 2 }, { LARGE_GLOWING, 0.05, 1, 1 } } },
	{ 2, "weapon", 45, { { VISION, 0.20, 2, 5 }, { LESSER_NETHER, 0.75, 1, 2 }, { SMALL_RADIANT, 0.05, 1, 1 } } },
	{ 2, "weapon", 50, { { DREAM, 0.20, 1, 2 }, { GREATER_NETHER, 0.75, 1, 2 }, { LARGE_RADIANT, 0.05, 1, 1 } } },
	{ 2, "weapon", 55, { { DREAM, 0.20, 2, 5 }, { LESSER_ETERNAL, 0.75, 1, 2 }, { SMALL_BRILLIANT, 0.05, 1, 1 } } },
	{ 2, "weapon", 60, { { ILLUSION, 0.20, 1, 2 }, { GREATER_ETERNAL, 0.75, 1, 2 }, { LARGE_BRILLIANT, 0.05, 1, 1 } } },
	{ 2, "weapon", nil, { { ILLUSION, 0.20, 2, 5 }, { GREATER_ETERNAL, 0.75, 2, 3 }, { LARGE_BRILLIANT, 0.05, 1, 1 } } },
	{ 3, nil, 25, { { SMALL_GLIMMERING, 1.0, 1, 1 } } },
	{ 3, nil, 30, { { LARGE_GLIMMERING, 1.0, 1, 1 } } },
	{ 3, nil, 35, { { SMALL_GLOWING, 1.0, 1, 1 } } },
	{ 3, nil, 40, { { LARGE_GLOWING, 1.0, 1, 1 } } },
	{ 3, nil, 45, { { SMALL_RADIANT, 1.0, 1, 1 } } },
	{ 3, nil, 50, { { LARGE_RADIANT, 1.0, 1, 1 } } },
	{ 3, nil, 55, { { SMALL_BRILLIANT, 1.0, 1, 1 } } },
	{ 3, nil, nil, { { LARGE_BRILLIANT, 0.995, 1, 1 }, { NEXUS, 0.005, 1, 1 } } },
	{ 4, nil, 45, { { SMALL_RADIANT, 1.0, 2, 4 } } },
	{ 4, nil, 50, { { LARGE_RADIANT, 1.0, 2, 4 } } },
	{ 4, nil, 55, { { SMALL_BRILLIANT, 1.0, 2, 4 } } },
	{ 4, nil, 60, { { NEXUS, 1.0, 1, 1 } } },
	{ 4, nil, 75, { { NEXUS, 1.0, 1, 2 } } },
	{ 4, "weapon", 80, { { NEXUS, 0.33, 1, 1 }, { NEXUS, 0.67, 2, 2 } } },
	{ 4, nil, nil, { { NEXUS, 1.0, 1, 2 } } },
}

-- Every material the rules know.
local MATERIALS = {}
for _, r in ipairs(D.RULES) do
	for _, y in ipairs(r[4]) do MATERIALS[y[1]] = true end
end

-- The band of the rules an item falls in: its results and its row (nil
-- for an item that gives nothing).
local function rule(quality, gear, level)
	level = tonumber(level)
	if not level or level <= 0 then return nil end
	for _, r in ipairs(D.RULES) do
		if r[1] == quality and (r[2] == nil or r[2] == gear) and (r[3] == nil or level <= r[3]) then return r end
	end
	return nil
end

-- What disenchanting an item of `quality`, `gear` ("armor", "weapon") and
-- item `level` gives: { { item, chance, least, most } }, or nil.
function D.Yields(quality, gear, level)
	local r = rule(quality, gear, level)
	return r and r[4] or nil
end

-- The Enchanting skill needed to disenchant an item of item `level`.
local SKILL = { { 20, 1 }, { 25, 25 }, { 30, 50 }, { 35, 75 }, { 40, 100 }, { 45, 125 }, { 50, 150 }, { 55, 175 }, { 60, 200 } }
function D.Skill(level)
	level = tonumber(level) or 0
	for _, s in ipairs(SKILL) do
		if level <= s[1] then return s[2] end
	end
	return 225
end

-- Where the client wears an item that is no gear to disenchant: a shirt,
-- a tabard, a bag, ammunition, nothing at all.
local NOT_GEAR = { [""] = true, INVTYPE_BODY = true, INVTYPE_TABARD = true, INVTYPE_BAG = true, INVTYPE_QUIVER = true, INVTYPE_AMMO = true, INVTYPE_NON_EQUIP_IGNORE = true }

-- Gear of a disenchantable quality that the game never lets be
-- disenchanted: its tooltip says so («Impossibile disincantare»). Known
-- ones (the engine's NEVER_DISENCHANT, the same list): the enchanters' own
-- wands, made of essences (Lesser and Greater Magic Wand, Lesser and
-- Greater Mystic Wand). The rest is learned from the client's own
-- tooltip data (D.Never, D.Checked), kept in db.noDisenchant with the
-- client build that said it (`true` in a save before builds were kept);
-- the app reads them too, over its own list. A later client is asked
-- again: when its tooltip says the piece can be disenchanted, the entry
-- becomes `false` (the app lets it go too).
D.NEVER = { [11287] = true, [11288] = true, [11289] = true, [11290] = true }
local NEVER_KEPT = 500

local function kept(itemID)
	local list = ns.db and ns.db.noDisenchant
	if type(list) ~= "table" then return nil end
	return list[itemID]
end

function D.Never(itemID)
	itemID = tonumber(itemID)
	if not itemID then return false end
	if D.NEVER[itemID] then return true end
	local v = kept(itemID)
	return v == true or type(v) == "string"
end

-- Keeps the game's word that an item cannot be disenchanted, with the
-- client build that said it; `can`: a later client's tooltip says it can
-- be, and the entry kept becomes false (nothing is added for it).
function D.Learn(itemID, can)
	itemID = tonumber(itemID)
	if not (itemID and ns.db) or D.NEVER[itemID] then return end
	if type(ns.db.noDisenchant) ~= "table" then ns.db.noDisenchant = {} end
	local list = ns.db.noDisenchant
	local value = false
	if not can then value = (ns.ClientBuild and ns.ClientBuild()) or true end
	if list[itemID] == value or (can and list[itemID] == nil) then return end
	if list[itemID] == nil then
		local n = 0
		for _ in pairs(list) do n = n + 1 end
		if n >= NEVER_KEPT then return end
	end
	list[itemID] = value
	if ns.Touch then ns.Touch() end
end

-- Whether the game says an item cannot be disenchanted, from its tooltip
-- data (C_TooltipInfo; asked of the few items a scan or the app's lists
-- would offer). A yes is kept with the client build; under another build
-- the client is asked again, and its word that the piece can be
-- disenchanted (D.Said) lets it go.
function D.Checked(itemID)
	itemID = tonumber(itemID)
	if not itemID then return false end
	if D.NEVER[itemID] then return true end
	local never = D.Never(itemID)
	local client = ns.ClientBuild and ns.ClientBuild()
	if never and (not client or kept(itemID) == client) then return true end
	local said
	if C_TooltipInfo and type(C_TooltipInfo.GetItemByID) == "function" then
		local ok, data = pcall(C_TooltipInfo.GetItemByID, itemID)
		if ok then said = D.Said(data) end
	end
	if said == "never" then
		D.Learn(itemID)
		return true
	end
	if said == "can" and never then
		D.Learn(itemID, true)
		return false
	end
	return never
end

-- An item that can be disenchanted, from what the client says of it:
-- { quality, gear, level, yields, skill, band } (band: the key its
-- observed results are kept under), or nil (white or grey, no armor or
-- weapon, worn nowhere, one the game never lets be disenchanted, not
-- loaded yet).
function D.Facts(itemID, link)
	local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	if not (info and (link or itemID)) then return nil end
	local id = tonumber(itemID) or (type(link) == "string" and tonumber(link:match("item:(%d+)")))
	if id and D.Never(id) then return nil end
	local _, _, quality, level, _, _, _, _, equipLoc, _, _, classID = info(link or itemID)
	local gear = (classID == 2 and "weapon") or (classID == 4 and "armor") or nil
	if not gear or NOT_GEAR[equipLoc or ""] then return nil end
	quality = tonumber(quality)
	local r = rule(quality, gear, level)
	if not r then return nil end
	return { quality = quality, gear = gear, level = tonumber(level), yields = r[4], skill = D.Skill(level), band = quality .. ":" .. (r[2] or "any") .. ":" .. tostring(r[3] or "top") }
end

-- What the game's tooltip data says of disenchanting an item, when the
-- client writes it (not every client does): "never" (*Cannot be
-- disenchanted*, ITEM_DISENCHANT_NOT_DISENCHANTABLE), "can"
-- (*Disenchantable*, ITEM_DISENCHANT_ANY_SKILL, or the skill it needs,
-- ITEM_DISENCHANT_MIN_SKILL), nil when it says nothing of it.
function D.Said(data)
	if type(data) ~= "table" or type(data.lines) ~= "table" then return nil end
	local never, any = ITEM_DISENCHANT_NOT_DISENCHANTABLE, ITEM_DISENCHANT_ANY_SKILL
	local min = type(ITEM_DISENCHANT_MIN_SKILL) == "string" and ITEM_DISENCHANT_MIN_SKILL:match("^([^%%]+)%%") or nil
	local said
	for _, line in ipairs(data.lines) do
		local text = type(line) == "table" and line.leftText
		if type(text) == "string" then
			if type(never) == "string" and text == never then return "never" end
			if (type(any) == "string" and text == any) or (min and #min > 3 and text:sub(1, #min) == min) then said = "can" end
		end
	end
	return said
end

-- The game's word that an item cannot be disenchanted.
function D.Flagged(data)
	return D.Said(data) == "never"
end

-- ---------------------------------------------------------- the valuation

local function positive(v)
	v = tonumber(v)
	return (v and v > 0 and v < 1e15) and v or nil
end

-- What one unit of a result is worth: what it nets at auction after the
-- cut (rounded down, as the engine takes it), or what a merchant pays when
-- that is more. nil when neither is known.
function D.Unit(ask, vendor, bps)
	ask, vendor = positive(ask), positive(vendor)
	local net = ask and ns.CraftQueue.NetOfCut(ask, bps or 500)
	if net and vendor then return math.max(net, vendor) end
	return net or vendor
end

-- The best of the three options: "disenchant", "merchant", "auction";
-- "tie" when two are worth the same, "unknown" when a price it needs is
-- missing (the item's at a house that may sell it, or a result's).
local function best(de, merchant, auction, sells)
	if de == nil or (auction == nil and sells) then return "unknown" end
	local top = de
	if merchant and merchant > top then top = merchant end
	if auction and auction > top then top = auction end
	local n, pick = 0, nil
	for _, o in ipairs({ { "disenchant", de }, { "merchant", merchant }, { "auction", auction } }) do
		if o[2] == top then n, pick = n + 1, o[1] end
	end
	return n == 1 and pick or "tie"
end

-- What a unit of an essence is worth counting what converting it before
-- selling fetches, from what a unit of each essence of the tier is worth
-- (D.Unit): a lesser the better of its own value and a third of a
-- greater's (rounded down), a greater the better of its own and three
-- lesser's. Its own value without the other's; nil without its own (never
-- guessed). The engine's disenchant.rs `essence_value`.
function D.EssenceValue(own, other, greater)
	if not own then return nil end
	if not other then return own end
	local converted = greater and other * 3 or math.floor(other / 3)
	return math.max(own, converted)
end

-- The one valuation of disenchanting, the engine's `disenchant_value`:
--   o: { ask, sold, cut (basis points), lost, vendor (what a merchant pays
--        for the item), r = { { p, min, max, ask, vendor, i, oa, ov } }
--        (its results; for an essence `i`, the other essence of its tier's
--        price `oa` and what a merchant pays for it `ov`) }
-- The item at auction and from a merchant as a craft's product is valued
-- (Crafting.lua's C.Worth, a yield of one); disenchanting it at Σ chance ×
-- quantity × unit value of each result, rounded once, an essence at the
-- better of selling it as it is and converted (D.EssenceValue). Returns {
-- de, auction, merchant, best, units = { each result's unit value }, sells
-- (false: the house is known to sell none) }; a value is nil when a price
-- it needs is unknown.
function D.Value(o)
	local bps = tonumber(o.cut) or 500
	local w = ns.CraftQueue.Worth({ ask = o.ask, sold = o.sold, cut = bps, lost = o.lost, vendor = o.vendor, yield = 1 })
	local sum, known, units = 0, #(o.r or {}) > 0, {}
	for k, r in ipairs(o.r or {}) do
		local unit = D.Unit(r.ask, r.vendor, bps)
		local other, greater = D.EssencePair(tonumber(r.i))
		if other then unit = D.EssenceValue(unit, D.Unit(r.oa, r.ov, bps), greater) end
		units[k] = unit
		if unit then sum = sum + r.p * ((r.min + r.max) / 2) * unit else known = false end
	end
	local de = known and math.floor(sum + 0.5) or nil
	local sold = tonumber(o.sold)
	local sells = not (sold and sold <= 0)
	return { de = de, auction = w.auction, merchant = w.merchant, units = units, sells = sells, best = best(de, w.merchant, w.auction, sells) }
end

-- Buying an item at `price` to disenchant it: what is left after the
-- price, and that over the price (nil when the value is unknown).
function D.Purchase(expected, price)
	price = tonumber(price)
	if not (expected and price and price > 0) then return nil end
	local profit = expected - price
	return profit, profit / price
end

-- Which way converting essences pays ("split": one greater into three
-- lesser, "join": three lesser into one greater) and by how much, from
-- what a unit of each is worth; nil when they are worth the same or a
-- price is missing.
function D.Conversion(lesser, greater)
	if not (lesser and greater) then return nil end
	local three = lesser * 3
	if three > greater then return "split", three - greater end
	if greater > three then return "join", greater - three end
	return nil
end

-- The other essence of a tier, and whether `itemID` is the greater one.
function D.EssencePair(itemID)
	for _, e in ipairs(D.ESSENCES) do
		if e[1] == itemID then return e[2], false end
		if e[2] == itemID then return e[1], true end
	end
	return nil
end

-- The units of the other essence of the tier that give `n` of this one,
-- and the lesser ones left over: n greater from 3n lesser (none left
-- over); n lesser from ⌈n/3⌉ greater split, 3⌈n/3⌉ − n left over.
function D.EssenceUnits(n, greater)
	if greater then return n * 3, 0 end
	local g = math.ceil(n / 3)
	return g, g * 3 - n
end

-- Whether buying `n` units of an essence by way of the other one of its
-- tier (D.EssenceUnits) costs less than buying them as they are: `own`
-- what the n cost as they are (nil: fewer are on sale, though it has a
-- price), `other` what the other essence's units cost (nil: not so many on
-- sale; then nothing is converted), `spare` what a lesser left over by a
-- split nets sold (nil: nothing). The ones left over are the player's
-- stock, not thrown away: each counts at what selling it nets, never above
-- what it cost through the split (the gold over three per greater, rounded
-- down). Returns the units of the other essence, those left over and what
-- the purchase counts for (the gold less the ones left over), when that is
-- less than `own` or `own` cannot be bought; nil otherwise. The engine's
-- disenchant.rs `essence_buy` (fixtures/parity.lua's `essence_buy`).
function D.EssenceBuy(n, greater, own, other, spare)
	n = math.floor(tonumber(n) or 0)
	other = tonumber(other)
	if n <= 0 or not (other and other > 0) then return nil end
	local units, extra = D.EssenceUnits(n, greater)
	local each = math.floor(other / math.max(1, units * 3))
	spare = tonumber(spare)
	local s = (spare and spare > 0) and math.min(spare, each) or 0
	local worth = math.max(0, other - s * extra)
	own = tonumber(own)
	if own and worth >= own then return nil end
	return units, extra, worth
end

-- What `held` spare units of the other essence of the tier give of the `n`
-- needed (`greater`: the greater one is needed): three lesser a greater, a
-- greater three lesser. Returns the units to convert, what they make and
-- how many of those are needed; nil when they are worth clearly more sold
-- (`sells`, what one of them nets) than what they would replace costs
-- (`costs` a unit needed, `left` what a lesser left over by a split nets),
-- over a tenth more; a price not known holds nothing back. `buys` (a
-- function): whether the need would be bought by way of this same other
-- essence; the ones held are then used first, whatever they fetch, for
-- another one costs more than one sold brings (and none of those bought
-- would ever be used). The engine's disenchant.rs `essence_held`
-- (fixtures/parity.lua's `essence_held`).
D.HELD_WORTH_SELLING = 11 -- (tenths)
function D.EssenceHeld(n, greater, held, sells, costs, left, buys)
	n, held = math.floor(tonumber(n) or 0), math.floor(tonumber(held) or 0)
	if n <= 0 or held <= 0 then return nil end
	local units = greater and math.min(n, math.floor(held / 3)) * 3 or math.min(held, math.ceil(n / 3))
	if units <= 0 then return nil end
	local made = greater and units / 3 or units * 3
	local covers = math.min(made, n)
	sells, costs = tonumber(sells), tonumber(costs)
	if sells and costs and sells * units * 10 > (costs * covers + (tonumber(left) or 0) * (made - covers)) * D.HELD_WORTH_SELLING and not (buys and buys()) then return nil end
	return units, made, covers
end

-- A purchase by way of the other essence ({ way = "split" | "join", n (the
-- other one's units), cost (their gold), wanted (the units needed),
-- direct (what those cost as they are, nil: fewer on sale) }): what a
-- unit comes to that way (the gold over the units it gives: three lesser
-- a greater split, one greater three lesser combined) and as it is, each
-- rounded up. The engine's disenchant.rs `essence_each`.
function D.EssenceEach(b)
	local made = b.way == "split" and b.n * 3 or math.floor(b.n / 3)
	made = math.max(1, made)
	local direct = tonumber(b.direct)
	return math.ceil(b.cost / made), direct and math.ceil(direct / math.max(1, b.wanted)) or nil
end

-- What to do, in a sentence: «Compra 2 Greater Eternal Essence da dividere
-- (clic destro): 6 Lesser Eternal Essence a 1g 20s l'una invece di 1g
-- 50s» (`b` as D.EssenceEach's, `name` the essence bought and `wanted` the
-- one needed); without «invece di» when fewer are on sale as they are.
-- The app says the same (capital-engine analysis.rs `essence_words`).
function D.BuyText(b, name, wanted)
	local each, direct = D.EssenceEach(b)
	local made = b.way == "split" and b.n * 3 or math.floor(b.n / 3)
	if b.way == "split" then
		if direct then
			return string.format(T("Compra %d %s da dividere (clic destro): %d %s a %s l'una invece di %s", "Buy %d %s to split (right-click): %d %s at %s each instead of %s"), b.n, name, made, wanted, ns.Coins(each), ns.Coins(direct))
		end
		return string.format(T("Compra %d %s da dividere (clic destro): %d %s a %s l'una", "Buy %d %s to split (right-click): %d %s at %s each"), b.n, name, made, wanted, ns.Coins(each))
	end
	if direct then
		return string.format(T("Compra %d %s da unire (clic destro): %d %s a %s l'una invece di %s", "Buy %d %s to combine (right-click): %d %s at %s each instead of %s"), b.n, name, made, wanted, ns.Coins(each), ns.Coins(direct))
	end
	return string.format(T("Compra %d %s da unire (clic destro): %d %s a %s l'una", "Buy %d %s to combine (right-click): %d %s at %s each"), b.n, name, made, wanted, ns.Coins(each))
end

-- --------------------------------------------------- today, at this house

local function cutBps()
	local G = ns.Guard
	return math.floor((G and G.Cut() or 0.05) * 10000 + 0.5)
end

-- What one unit of an item is worth as a result (today's price here), as
-- it is.
local function unitHere(itemID, bps)
	local G = ns.Guard
	if not G then return nil end
	return D.Unit((G.Ask(itemID)), G.VendorPrice(itemID), bps)
end

-- The same, for the callers outside (`bps`: the house's cut by default).
function D.UnitAsIs(itemID, bps)
	return unitHere(itemID, bps or cutBps())
end

-- The same, an essence counting what converting it before selling fetches
-- (D.EssenceValue): what a disenchant's result, or one held, is worth.
-- The engine's disenchant.rs `unit_here`.
function D.UnitHere(itemID, bps)
	bps = bps or cutBps()
	local own = unitHere(itemID, bps)
	local other, greater = D.EssencePair(itemID)
	if other then return D.EssenceValue(own, unitHere(other, bps), greater) end
	return own
end

-- Buying `n` units of an essence at today's prices here (`unit`: what
-- one costs as it is; `price(id)`: what one of an item costs, as the
-- caller prices its reagents), by way of the other essence of its tier
-- when that costs less (D.EssenceBuy; a lesser left over at what it nets
-- sold here): { way = "split" | "join", i (the essence bought), n (its
-- units), cost (their gold), wanted, direct (the n as they are), extra
-- (lesser left over), worth (what the purchase counts for) }. nil for an
-- item that is no essence, without a price for either, or when buying it
-- as it is costs no more.
function D.BuyHere(itemID, n, unit, price, bps)
	local other, greater = D.EssencePair(itemID)
	n = math.floor(tonumber(n) or 0)
	unit = tonumber(unit)
	if not (other and unit and unit > 0 and n > 0) then return nil end
	local each = tonumber(price(other))
	if not (each and each > 0) then return nil end
	local units = D.EssenceUnits(n, greater)
	local lesser = greater and other or itemID
	local u, extra, worth = D.EssenceBuy(n, greater, unit * n, each * units, unitHere(lesser, bps or cutBps()))
	if not u then return nil end
	return { way = greater and "join" or "split", i = other, n = u, cost = each * units, wanted = n, direct = unit * n, extra = extra, worth = worth }
end

-- The same in a sentence for the item wanted (D.BuyText), each essence by
-- its name; nil for no such purchase.
function D.HereText(b, itemID)
	if type(b) ~= "table" then return nil end
	local function named(id) return ns.Items and ns.Items.Name(id) or string.format("#%d", id) end
	return D.BuyText(b, named(b.i), named(itemID))
end

-- A result's prices for D.Value (`priceOf(id)`: today's price here and
-- what a merchant pays), with the other essence of its tier's for an
-- essence: `r` filled and returned.
local function resultPrices(r, id, priceOf)
	r.i = id
	r.ask, r.vendor = priceOf(id)
	local other = D.EssencePair(id)
	if other then r.oa, r.ov = priceOf(other) end
	return r
end
D.ResultPrices = resultPrices

-- The character's Enchanting skill, nil without the profession.
local ENCHANTING = 333
function D.Rank()
	if GetProfessions and GetProfessionInfo then
		for _, index in pairs({ GetProfessions() }) do
			local name, _, rank, _, _, _, line = GetProfessionInfo(index)
			if line == ENCHANTING or (ns.ProfessionSlug and ns.ProfessionSlug(name) == "enchanting") then return tonumber(rank) or 0 end
		end
		return nil
	end
	local guid = UnitGUID and UnitGUID("player")
	local c = guid and ns.db and type(ns.db.characters) == "table" and ns.db.characters[guid]
	for _, p in ipairs(type(c) == "table" and type(c.professions) == "table" and c.professions or {}) do
		if ns.ProfessionSlug and ns.ProfessionSlug(p.name) == "enchanting" then return tonumber(p.rank) or 0 end
	end
	return nil
end

-- What one of a band's disenchants gave on average (`seen` = { n, r = {
-- [item] = units } }): Σ units ⁄ n × a unit's value (`unit(item)`), rounded
-- once, and how many there were; nil (and the count) with none or when a
-- result has no price. The engine's disenchant.rs `observed_value`.
function D.ObservedValue(seen, unit)
	local n = type(seen) == "table" and tonumber(seen.n) or 0
	if n <= 0 then return nil, 0 end
	local sum = 0
	for id, units in pairs(type(seen.r) == "table" and seen.r or {}) do
		local u = unit(id)
		if not u then return nil, n end
		sum = sum + (tonumber(units) or 0) / n * u
	end
	return math.floor(sum + 0.5), n
end

-- The disenchants the rules count as beside the player's own, the chance
-- under which his results contradict them, and how many of his stand alone
-- (without the rules, or where they are contradicted).
D.TABLE, D.DOUBT, D.OBSERVED = 60, 0.01, 20

-- Whether the player's own disenchants of a band (`seen`, D.ObservedValue's)
-- contradict the rules (`yields`): they gave a material the rules do not
-- list there, or the commonest result so seldom that the rules give it a
-- chance under D.DOUBT. Only units are kept, so the disenchants that gave
-- it are counted at the most they can be. The engine's disenchant.rs
-- `contradicted`. A band's answer is kept until its next disenchant: a scan
-- asks it for every piece of gear.
local answers = setmetatable({}, { __mode = "k" })
local contradicted
function D.Contradicted(yields, seen)
	if type(seen) ~= "table" then return false end
	local known = answers[seen]
	if known and known.n == seen.n and known.yields == yields then return known.is end
	local is = contradicted(yields, seen)
	answers[seen] = { n = seen.n, yields = yields, is = is }
	return is
end
contradicted = function(yields, seen)
	local n = type(seen) == "table" and tonumber(seen.n) or 0
	if n <= 0 or type(yields) ~= "table" or not yields[1] then return false end
	local by, top = {}, nil
	for _, y in ipairs(yields) do
		local e = by[y[1]]
		if e then
			e.p, e.min, e.max = e.p + y[2], math.min(e.min, y[3]), math.max(e.max, y[4])
		else
			e = { i = y[1], p = y[2], min = y[3], max = y[4] }
			by[y[1]] = e
		end
		if not top or e.p > top.p then top = e end
	end
	local most = n
	for id, units in pairs(type(seen.r) == "table" and seen.r or {}) do
		units = tonumber(units) or 0
		if units > 0 and MATERIALS[id] then
			if not by[id] then return true end
			if id ~= top.i then most = most - math.ceil(units / by[id].max) end
		end
	end
	local k = math.max(0, math.min(most, math.floor((tonumber(type(seen.r) == "table" and seen.r[top.i]) or 0) / top.min)))
	if k >= n * top.p then return false end -- (as often as the rules say, or more)
	if top.p >= 1 then return true end
	-- The chance of the commonest result k times or fewer in n.
	local log, sum = n * math.log(1 - top.p), 0
	for i = 0, k do
		sum = sum + math.exp(log)
		log = log + math.log((n - i) / (i + 1)) + math.log(top.p / (1 - top.p))
	end
	return sum < D.DOUBT
end

local function seenOf(facts)
	local s = ns.db and type(ns.db.disenchants) == "table" and type(ns.db.disenchants.bands) == "table" and ns.db.disenchants.bands[facts.band]
	return type(s) == "table" and s or nil
end

-- What the player's own disenchants of an item's band gave: the average
-- value of one at today's prices, how many there were (nil and the count
-- when a price is missing or there are none), and whether they contradict
-- the rules (D.Contradicted).
function D.Observed(facts, bps)
	local seen = seenOf(facts)
	local own, n = D.ObservedValue(seen, function(id) return D.UnitHere(id, bps) end)
	return own, n, D.Contradicted(facts.yields, seen)
end

-- The value a disenchant counts and the player's own disenchants in it
-- (nil: none). The rules' estimate counts as D.TABLE disenchants and his
-- are added from the first. Where his contradict the rules, or the
-- estimate lacks a price, his average alone once there are D.OBSERVED;
-- before that the lower of the two (never a purchase on one lucky shard),
-- and nil without both. The same in the gear to buy and disenchant, a
-- craft's disenchant outlet and the tooltip; the engine's disenchant.rs
-- `expected_with_observed`.
function D.Counted(estimate, observed, n, contradicted)
	n = tonumber(n) or 0
	if n > 0 and (contradicted or not estimate) then
		if observed and n >= D.OBSERVED then return observed, n end
		if contradicted and observed and estimate then return math.min(observed, estimate), n end
		return nil, nil
	end
	if n > 0 and observed then return math.floor((D.TABLE * estimate + n * observed) / (D.TABLE + n) + 0.5), n end
	return estimate, nil
end

-- What an item's disenchants give, for what the house can take of it: the
-- rules' results, or where the player's own contradict them, the units of
-- each he got a disenchant ({ item, units, 1, 1 }).
function D.Results(facts)
	local seen = seenOf(facts)
	if not D.Contradicted(facts.yields, seen) then return facts.yields end
	local out = {}
	for id, units in pairs(seen.r) do
		if (tonumber(units) or 0) > 0 then out[#out + 1] = { id, units / seen.n, 1, 1 } end
	end
	table.sort(out, function(a, b) return a[1] < b[1] end)
	return out
end

-- An item's advice at this house: its facts, the valuation, the skill it
-- needs against the character's, the player's own disenchants counted in
-- it (`n` recorded, `counted` of them in the value, `dropped` when they
-- contradict the rules). nil for an item that cannot be disenchanted.
-- `data`: the tooltip's data, when known. `state`: where the copy under the
-- mouse is (ns.ItemState): a worn one gets no advice; a bound one cannot go
-- to the auction house.
function D.Advice(itemID, link, data, state)
	if state == "equipped" then return nil end
	-- The tooltip says it cannot be: learned, never offered again (and a
	-- later client's word that it can be lets it go).
	local said = itemID and D.Said(data)
	if said == "never" then
		D.Learn(itemID)
		return nil
	end
	if said == "can" then D.Learn(itemID, true) end
	local facts = itemID and D.Facts(itemID, link)
	if not facts then return nil end
	local G = ns.Guard
	if not (G and ns.CraftQueue) then return nil end
	local bps = cutBps()
	-- The item at auction: today's price here, never another suffix's (a
	-- variant's own, when known: Guard.lua G.VariantAsk).
	local ask, sold
	local variant = link and ns.VariantFromLink(link) or ""
	if state == "bound" then
		sold = 0
	elseif variant == "" then
		ask, _, sold = G.Ask(itemID)
	elseif G.VariantAsk then
		ask = G.VariantAsk(itemID, variant)
	end
	local vendor = G.VendorPrice(itemID)
	local lost = 0
	if ask then
		lost = G.ExpectedDepositLoss(vendor, 1, G.SellThrough(sold), bps > 500)
	end
	local r = {}
	local function priceOf(id) return (G.Ask(id)), G.VendorPrice(id) end
	for k, y in ipairs(facts.yields) do
		r[k] = resultPrices({ p = y[2], min = y[3], max = y[4] }, y[1], priceOf)
	end
	local v = D.Value({ ask = ask, sold = sold, cut = bps, lost = lost, vendor = vendor, r = r })
	local rank = D.Rank()
	-- The player's own disenchants count in it, as in the lines to buy.
	local observed, n, dropped = D.Observed(facts, bps)
	local de, counted = D.Counted(v.de, observed, n, dropped)
	if de ~= v.de then v.de, v.best = de, best(de, v.merchant, v.auction, v.sells) end
	return { facts = facts, value = v, results = r, skill = facts.skill, rank = rank, can = rank ~= nil and rank >= facts.skill,
		n = n, counted = counted, dropped = dropped or nil, bound = state == "bound" or nil }
end

-- Whether this character gets more out of it by disenchanting it than by
-- selling it, as the tooltip says («Disincantalo»): such a piece is on no
-- list of things to sell. Second value: what one is worth, disenchanted.
function D.Rather(itemID)
	local a = itemID and D.Rank() and D.Advice(itemID)
	local v = a and a.can and a.value
	if not (v and v.best == "disenchant") then return false end
	return true, tonumber(v.de)
end

-- ---------------------------------------------------------- the words

-- The colour code of the game's windows (Native.lua): green earns, amber
-- is a caution, red loses, grey is information.
local PALETTE = ns.Native and ns.Native.COLORS or {}
local GREEN, ORANGE, RED, GREY = PALETTE.green or { 0.4, 0.86, 0.5 }, PALETTE.amber or { 1, 0.76, 0.3 }, PALETTE.red or { 1, 0.36, 0.33 }, PALETTE.grey or { 0.62, 0.62, 0.62 }

local function coins(c) return ns.Coins(c) end

local function needs(skill)
	if skill <= 1 then return T("Serve Incantamento", "Needs Enchanting") end
	return string.format(T("Serve Incantamento %d", "Needs Enchanting %d"), skill)
end

-- What selling the item is worth, the better of a merchant and the
-- auction house: "merchant", "auction", "tie", "unknown" (the auction
-- house may sell it and its price is not known), or "none" (bound, or the
-- house sells none, and no merchant price either).
local function sale(v, bound)
	local merchant, auction = v.merchant, (not bound) and v.auction or nil
	if auction == nil and v.sells and not bound then return "unknown" end
	if merchant and auction then
		if auction > merchant then return "auction" end
		if merchant > auction then return "merchant" end
		return "tie"
	end
	if auction then return "auction" end
	if merchant then return "merchant" end
	return "none"
end
D.Sale = sale

-- The tooltip's line: the verdict and the options, the better first, by
-- one valuation (D.Value). A character who can disenchant the item weighs
-- disenchanting too; for anyone else the verdict is the better of a
-- merchant and the auction house, and what an enchanter would get is said
-- only under Shift (D.Details). Returns left, right, color.
function D.Line(a)
	local v = a.value
	local options = {}
	if a.can then
		local de
		if v.de then
			de = string.format(T("disincanto ~%s", "disenchant ~%s"), coins(v.de))
			if a.counted and a.dropped and a.n >= D.OBSERVED then
				de = de .. string.format(T(" (la media dei tuoi %d)", " (the average of your %d)"), a.n)
			elseif a.counted then
				de = de .. string.format(T(" (stima; contati i tuoi: %d)", " (estimate; yours counted: %d)"), a.n)
			else
				de = de .. T(" (stima)", " (estimate)")
			end
		else
			de = T("disincanto: manca un prezzo", "disenchant: a price is missing")
		end
		options[#options + 1] = { v.de, de }
	end
	if v.merchant then options[#options + 1] = { v.merchant, string.format(T("mercante %s", "merchant %s"), coins(v.merchant)) } end
	if a.bound then
		options[#options + 1] = { nil, T("asta: è vincolato", "auction: it is bound") }
	elseif v.auction then
		options[#options + 1] = { v.auction, string.format(T("asta ~%s netti", "auction ~%s net"), coins(v.auction)) }
	elseif v.sells then
		options[#options + 1] = { nil, T("asta: nessun prezzo", "auction: no price") }
	else
		options[#options + 1] = { nil, T("asta: non si vende", "auction: does not sell") }
	end
	-- The better first; those without a number last, in their order.
	for k, o in ipairs(options) do o[3] = k end
	table.sort(options, function(x, y)
		if x[1] and y[1] then
			if x[1] ~= y[1] then return x[1] > y[1] end
		elseif x[1] or y[1] then
			return x[1] ~= nil
		end
		return x[3] < y[3]
	end)
	local parts = {}
	for k, o in ipairs(options) do parts[k] = o[2] end
	local right = table.concat(parts, " · ")
	right = right:sub(1, 1):upper() .. right:sub(2)
	local left, color = D.Head(a)
	return left, right, color
end

-- What to do with the piece, in the tooltip's head: the verb («Disincantalo»,
-- «Vendilo al mercante», «Vendilo all'asta»), its colour, and what the
-- better option gives (one unit: disenchanting it, an estimate; a
-- merchant's price; what the auction house nets) with how to say it
-- ("approx" or "net"). The options side by side wait for Shift (D.Line).
function D.Head(a)
	local v = a.value
	local best = a.can and v.best or sale(v, a.bound)
	if best == "disenchant" then
		return T("Disincantalo", "Disenchant it"), GREEN, v.de, "approx"
	elseif best == "merchant" then
		return T("Vendilo al mercante", "Sell it to a merchant"), GREEN, v.merchant, "net"
	elseif best == "auction" then
		return T("Vendilo all'asta", "Sell it at auction"), GREEN, v.auction, "approx"
	elseif best == "tie" then
		return T("Si equivalgono", "They are even"), GREY, v.merchant or v.auction or v.de, "net"
	elseif best == "none" then
		return T("Nessun prezzo noto", "No known price"), GREY
	end
	-- This house was read within the hour and nobody was selling one: opening
	-- it again would say no more.
	local scan = ns.Scan and ns.Scan.Current and ns.Scan.Current()
	if scan and ns.Now() - (tonumber(scan.at) or 0) < 3600 then
		return T("Prezzo all'asta sconosciuto: nessuno in vendita nell'ultima scansione", "Auction price unknown: none on sale in your last scan"), ORANGE
	end
	return T("Prezzo all'asta sconosciuto: apri la casa d'aste", "Auction price unknown: open the auction house"), ORANGE
end

local function itemName(id)
	local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
	if not name and C_Item and C_Item.GetItemInfo then name = C_Item.GetItemInfo(id) end
	return ns.Plain(name or ("#" .. tostring(id)))
end

local function percent(p)
	local x = p * 100
	if math.abs(x - math.floor(x + 0.5)) < 1e-9 then return string.format("%d%%", math.floor(x + 0.5)) end
	return string.format("%.1f%%", x)
end

-- Under Shift: each result with its chance, quantity and value, the skill
-- needed against the character's, the player's own count for the band.
function D.Details(a)
	local out = {}
	-- Not an enchanter (or not enough of one): what disenchanting it would
	-- give, said here only.
	if not a.can and a.value.de then
		out[#out + 1] = { string.format(T("Un incantatore ne ricaverebbe ~%s", "An enchanter would get ~%s from it"), coins(a.value.de)) }
	end
	for k, r in ipairs(a.results) do
		local qty = r.min == r.max and tostring(r.min) or (r.min .. "-" .. r.max)
		local unit = a.value.units[k]
		out[#out + 1] = { string.format("%s  %s × %s", percent(r.p), qty, itemName(r.i)), unit and string.format(T("%s l'uno", "%s each"), coins(unit)) or T("nessun prezzo", "no price") }
	end
	local skill = string.format(T("Richiede Incantamento %d", "Requires Enchanting %d"), a.skill)
	if a.rank then skill = skill .. string.format(T(" (tu %d)", " (you %d)"), a.rank) else skill = skill .. T(" (non ce l'hai)", " (you have none)") end
	out[#out + 1] = { skill }
	if a.n > 0 then
		local text = string.format(T("I tuoi disincanti di questa fascia: %d", "Your disenchants of this band: %d"), a.n)
		if a.dropped and not a.counted then
			text = text .. T(" (non tornano con le regole)", " (they do not fit the rules)")
		elseif a.dropped then
			text = text .. (a.n >= D.OBSERVED and T(" (non tornano con le regole: contano solo loro)", " (they do not fit the rules: only they count)")
				or T(" (non tornano con le regole: conta il valore più basso)", " (they do not fit the rules: the lower value counts)"))
		elseif a.counted then
			text = text .. string.format(T(" (le regole contano come %d)", " (the rules count as %d)"), D.TABLE)
		end
		out[#out + 1] = { text }
	end
	out[#out + 1] = { T("Stima dalle regole del gioco.", "An estimate from the game's rules.") }
	return out
end

-- The tooltip's one line for an item (Market.lua's block).
function D.Tooltip(tooltip, a)
	local left, right, c = D.Line(a)
	tooltip:AddDoubleLine(left, ns.Coined(right), c[1], c[2], c[3], 1, 1, 1)
end

-- The details, while Shift is held.
function D.TooltipDetails(tooltip, a)
	for _, l in ipairs(D.Details(a)) do
		if l[2] then tooltip:AddDoubleLine("|cffaaaaaa" .. l[1] .. "|r", ns.Coined(l[2]), 1, 1, 1, 0.75, 0.75, 0.75) else tooltip:AddLine("|cff888888" .. l[1] .. "|r", 1, 1, 1, true) end
	end
end

-- The line of a listing at the auction house: buying it at `price` to
-- disenchant it earns or loses, and how much over the price. nil for an
-- item that cannot be disenchanted.
function D.BuyLine(itemID, link, price)
	local a = D.Advice(itemID, link)
	if not a then return nil end
	local profit, roi = D.Purchase(a.value.de, price)
	local text, color
	if not profit then
		text, color = T("Comprarlo per disincantare: manca un prezzo", "Buying it to disenchant: a price is missing"), GREY
	else
		local pct = math.floor(math.abs(roi) * 100 + 0.5)
		if profit < 0 then
			text, color = string.format(T("Comprarlo per disincantare: perde %s (-%d%%)", "Buying it to disenchant: loses %s (-%d%%)"), coins(-profit), pct), RED
		else
			text, color = string.format(T("Comprarlo per disincantare: rende +%s (+%d%%)", "Buying it to disenchant: earns +%s (+%d%%)"), coins(profit), pct), GREEN
		end
	end
	if not a.can then text = text .. " · " .. needs(a.skill):gsub("^%u", string.lower) end
	return text, color
end

-- On an essence: one line when converting it before selling fetches more
-- than selling it as it is (each at what it nets after the cut, or a
-- merchant's price). nil otherwise.
function D.EssenceLine(itemID)
	local e = D.Essence(itemID)
	if not e then return nil end
	if e.greater then
		return string.format(T("3 Inferiori valgono più di 1 Superiore: convertila prima di vendere (+%s a conversione)", "3 Lesser are worth more than 1 Greater: convert it before selling (+%s a conversion)"), coins(e.gain))
	end
	return string.format(T("1 Superiore vale più di 3 Inferiori: convertile prima di vendere (+%s a conversione)", "1 Greater is worth more than 3 Lesser: convert them before selling (+%s a conversion)"), coins(e.gain))
end

-- The same, in parts for the tooltip's head: { greater (the item is the
-- greater essence), gain (a conversion), text (what to do), why }; nil
-- when converting fetches nothing more.
function D.Essence(itemID)
	local other, greater = D.EssencePair(itemID)
	if not other then return nil end
	local bps = cutBps()
	local lesser, big
	if greater then lesser, big = unitHere(other, bps), unitHere(itemID, bps) else lesser, big = unitHere(itemID, bps), unitHere(other, bps) end
	local way, gain = D.Conversion(lesser, big)
	if greater and way == "split" then
		return { greater = true, gain = gain, text = T("Convertila prima di vendere", "Convert it before selling"), why = T("3 Inferiori valgono più di 1 Superiore", "3 Lesser are worth more than 1 Greater") }
	elseif not greater and way == "join" then
		return { greater = false, gain = gain, text = T("Convertile prima di vendere", "Convert them before selling"), why = T("1 Superiore vale più di 3 Inferiori", "1 Greater is worth more than 3 Lesser") }
	end
	return nil
end

-- --------------------------------------------- the player's own results

D.LOG = 100 -- disenchants kept one by one (the bands keep every count)
D.KINDS = 8 -- different results kept a band

local function store()
	local db = ns.db
	if not db then return nil end
	if type(db.disenchants) ~= "table" then db.disenchants = {} end
	local s = db.disenchants
	if type(s.bands) ~= "table" then s.bands = {} end
	if type(s.log) ~= "table" then s.log = {} end
	return s
end

-- Records one disenchant: the item and what came out ({ [item] = units }).
-- The bands keep the counts the average is made of; the log keeps the
-- last ones, capped.
function D.Record(itemID, facts, got)
	local s = store()
	if not (s and facts and type(got) == "table") then return false end
	local band = s.bands[facts.band]
	if type(band) ~= "table" then
		band = { n = 0, r = {} }
		s.bands[facts.band] = band
	end
	band.n = (tonumber(band.n) or 0) + 1
	local kinds = 0
	for _ in pairs(band.r) do kinds = kinds + 1 end
	local copy = {}
	for id, units in pairs(got) do
		if band.r[id] or kinds < D.KINDS then
			if not band.r[id] then kinds = kinds + 1 end
			band.r[id] = (tonumber(band.r[id]) or 0) + units
		end
		copy[id] = units
	end
	s.log[#s.log + 1] = { at = ns.Now(), i = itemID, q = facts.quality, l = facts.level, b = facts.band, r = copy }
	while #s.log > D.LOG do table.remove(s.log, 1) end
	if ns.Learn then ns.Safe(ns.Learn.OnDisenchant, itemID, copy) end
	return true
end

-- The cast, as the client tells it: Disenchant's spell (13262 in the
-- classic-era game; another number with the same name counts too), the
-- item locked in the bags while it is cast, then the loot window's slots.
D.SPELL = 13262
function D.IsDisenchant(spellID)
	if spellID == nil or ns.Secret(spellID) then return false end
	if spellID == D.SPELL then return true end
	local name = C_Spell and C_Spell.GetSpellName
	if type(name) ~= "function" then return false end
	local ok1, a = pcall(name, spellID)
	local ok2, b = pcall(name, D.SPELL)
	return ok1 and ok2 and a ~= nil and a == b
end

local function slotInfo(bag, slot)
	local get = C_Container and C_Container.GetContainerItemInfo
	if not get then return nil end
	local ok, info = pcall(get, bag, slot)
	return ok and type(info) == "table" and info or nil
end

-- The item being disenchanted: the one the client just locked, else a
-- locked item in the bags that can be disenchanted.
local function lockedItem()
	local l = D.locked
	if l then
		local info = slotInfo(l.bag, l.slot)
		if info and info.isLocked and info.itemID == l.id then return info end
	end
	local bags = ns.BagIDs and ns.BagIDs() or { 0, 1, 2, 3, 4 }
	for _, bag in ipairs(bags) do
		local n = C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerNumSlots(bag) or 0
		for slot = 1, n do
			local info = slotInfo(bag, slot)
			if info and info.isLocked and D.Facts(info.itemID, info.hyperlink) then return info end
		end
	end
	return nil
end

local function begin()
	local info = lockedItem()
	local facts = info and D.Facts(info.itemID, info.hyperlink)
	D.pending = facts and { id = info.itemID, facts = facts, at = ns.Now() } or nil
	return D.pending
end

-- The loot window after a disenchant: what came out, recorded. A slot from
-- a creature or an object is someone else's loot.
local OTHER = { "^Creature", "^GameObject", "^Vehicle", "^Pet" }
function D.ReadLoot()
	local p = D.pending
	if not (p and p.done and ns.Now() - p.done <= 5) then return false end
	if not (GetNumLootItems and GetLootSlotLink) then return false end
	local got, any = {}, false
	for slot = 1, (GetNumLootItems() or 0) do
		local source = GetLootSourceInfo and GetLootSourceInfo(slot)
		local foreign = false
		for _, pattern in ipairs(OTHER) do
			if type(source) == "string" and source:find(pattern) then foreign = true end
		end
		local link = not foreign and GetLootSlotLink(slot)
		local id = type(link) == "string" and tonumber(link:match("item:(%d+)"))
		if id then
			local qty = GetLootSlotInfo and select(3, GetLootSlotInfo(slot))
			qty = math.max(1, math.floor(tonumber(qty) or 1))
			got[id], any = (got[id] or 0) + qty, true
		end
	end
	if not any then return false end
	D.pending = nil
	return D.Record(p.id, p.facts, got)
end

-- Off when this client lacks what the record reads (said in /ac selftest).
N.Define("disenchant", { "Disincanto: i tuoi risultati", "Disenchant: your results" }, { "si aggancia al login", "attaches at login" })
N.Define("auction:disenchant", { "Asta: comprarlo per disincantare", "Auction: buying to disenchant" }, { "si aggancia quando apri la casa d'aste", "attaches when the auction house opens" })

function D.Attach()
	N.Try("disenchant", function()
		local missing = N.Missing({ { "GetNumLootItems", "function" }, { "GetLootSlotLink", "function" }, { "GetLootSlotInfo", "function" },
			{ "C_Container.GetContainerItemInfo", "function" }, { "C_Container.GetContainerNumSlots", "function" } })
		if missing then return false, missing end
		local valid = C_EventUtils and C_EventUtils.IsEventValid
		for _, event in ipairs({ "UNIT_SPELLCAST_SUCCEEDED", "ITEM_LOCK_CHANGED", "LOOT_OPENED" }) do
			if valid and not valid(event) then return false, event end
		end
		return true
	end)
	return N.by.disenchant.state == "attached"
end

local function recording() return N.by.disenchant.state == "attached" end

ns.On("PLAYER_LOGIN", function() D.Attach() end)
ns.On("ITEM_LOCK_CHANGED", function(_, bag, slot)
	if not (recording() and slot) then return end
	local info = slotInfo(bag, slot)
	if info and info.isLocked then D.locked = { bag = bag, slot = slot, id = info.itemID } end
end)
-- The player's own Disenchant (a cast the client keeps secret is none).
local function mine(unit, spellID)
	return not ns.Secret(unit) and unit == "player" and D.IsDisenchant(spellID)
end
ns.On("UNIT_SPELLCAST_START", function(_, unit, _, spellID)
	if recording() and mine(unit, spellID) then begin() end
end)
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
	if not (recording() and mine(unit, spellID)) then return end
	local p = D.pending or begin()
	if p then p.done = ns.Now() end
end)
local function failed(_, unit, _, spellID)
	if mine(unit, spellID) then D.pending = nil end
end
ns.On("UNIT_SPELLCAST_FAILED", failed)
ns.On("UNIT_SPELLCAST_INTERRUPTED", failed)
ns.On("LOOT_READY", function() if recording() then ns.Safe(D.ReadLoot) end end)
-- The window that opens after the cast is the disenchant's: when it held
-- none of it (someone else's loot), the cast is not waited for any more.
ns.On("LOOT_OPENED", function()
	if not recording() then return end
	local ok, read = pcall(D.ReadLoot)
	if not ok then ns.RecordError(read) end
	if not (ok and read) and D.pending and D.pending.done then D.pending = nil end
end)
ns.On("LOOT_CLOSED", function() D.pending = nil end)

-- ------------------------------------- gear to buy and disenchant
--
-- An enchanter can buy gear on sale below what disenchanting it gives:
-- from the app (its `deals` marked `de`), or without it from the last full
-- scan of this house. The rules are the engine's (disenchant.rs
-- `deal_ceiling`, `results_cap`; fixtures/parity.lua's `de_deal`).

-- Whether this character can disenchant an item (nil when the client
-- cannot describe the item yet).
function D.Can(itemID, link)
	local facts = itemID and D.Facts(itemID, link)
	if not facts then return nil end
	local rank = D.Rank()
	return rank ~= nil and rank >= facts.skill
end

-- The most worth paying for an item whose disenchant gives `expected`
-- (net, on average): it keeps the bargains' least profit a unit and their
-- discount under the value. nil under a copper or with no value.
function D.Ceiling(expected, minProfit, discount)
	expected = tonumber(expected)
	if not expected then return nil end
	local max = math.min(expected - (tonumber(minProfit) or 1), math.floor(expected * (1 - (tonumber(discount) or 0))))
	if max < 1 then return nil end
	return max
end

-- How many items the results' sales allow: each result ({ item, p, min,
-- max, sold }; the same item twice adds up) comes out at Σ p × (min +
-- max) / 2 units an item, and the player's `share` of its sales a day sells
-- at least one unit, as a bargain's. The least over the results; nil when
-- a result's sales a day are unknown or none. Second value: the items a
-- whole day's sales of the results take.
function D.Cap(results, share)
	local per, sold, order = {}, {}, {}
	for _, r in ipairs(results or {}) do
		local id = r.item
		if per[id] == nil then
			order[#order + 1] = id
			per[id] = 0
		end
		per[id] = per[id] + r.p * (r.min + r.max) / 2
		if sold[id] == nil then sold[id] = tonumber(r.sold) end
	end
	local units, day
	for _, id in ipairs(order) do
		local s = sold[id]
		if not s or s <= 0 then return nil end
		if per[id] > 0 then
			local sells = math.max(1, math.floor(s * share))
			local n = math.floor(sells / per[id] + 1e-9)
			if not units or n < units then units = n end
			day = math.min(day or math.huge, s / per[id])
		end
	end
	return units, day
end

-- Deals that make the same dust, essence or shard share what the player
-- can sell of it (the engine's disenchant.rs `share_results`): each
-- result's room is the same as D.Cap's (max(1, ⌊sold × share⌋) units)
-- less `used` ({ [item] = units } already planned), deals served best
-- first, each keeping the pieces whose results still fit; the cost of the
-- pieces kept pro rata (rounded up), never understated. A deal: { n, cost,
-- expected (or sell), r = { { item, units (all the deal's), sold } } }.
function D.ShareResults(deals, used, share)
	local room, kept = {}, {}
	share = math.max(0, math.min(1, tonumber(share) or 0))
	for _, d in ipairs(deals or {}) do
		local n = tonumber(d.n) or 0
		local keep = n
		for _, r in ipairs(n > 0 and d.r or {}) do
			local per = (tonumber(r.units) or 0) / n
			if per > 0 then
				if room[r.item] == nil then
					local sold = tonumber(r.sold)
					local cap = (sold and sold > 0) and math.max(1, math.floor(sold * share)) or 0
					room[r.item] = math.max(0, cap - (used and tonumber(used[r.item]) or 0))
				end
				keep = math.min(keep, math.floor(room[r.item] / per + 1e-9))
			end
		end
		local value = tonumber(d.expected or d.sell) or 0
		if keep > 0 then
			local cost = tonumber(d.cost) or 0
			if keep < n then cost = math.ceil(cost * keep / n) end
			local profit = value * keep - cost
			if profit > 0 then
				for _, r in ipairs(d.r or {}) do
					local units = (tonumber(r.units) or 0) * keep / n
					if room[r.item] then room[r.item] = math.max(0, room[r.item] - units) end
				end
				d.n, d.cost, d.p = keep, cost, profit
				kept[#kept + 1] = d
			end
		end
	end
	return kept
end

local function dealRules()
	local deal = ns.History and ns.History.DEAL or {}
	return tonumber(deal.profit) or 1, tonumber(deal.discount) or 0.20, tonumber(deal.share) or 0.25
end

-- The client can describe the item without asking the server: a scan
-- holds thousands of items, none of them is loaded for this.
local function described(id)
	local cachedByID = C_Item and C_Item.IsItemDataCachedByID
	if type(cachedByID) == "function" then
		local ok, yes = pcall(cachedByID, id)
		if ok and yes == false then return false end
	end
	return true
end

local function dealName(id)
	local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
	if not name and C_Item and C_Item.GetItemInfo then name = C_Item.GetItemInfo(id) end
	return name or ("#" .. tostring(id))
end

-- The scan's gear worth disenchanting, worked out once a scan: { i, max,
-- sell (what one gives, net, on average), cap (the items the results'
-- sales allow), flat (the scan's cheapest levels), units, auctions, skill,
-- observed (the player's own disenchants counted in it) }.
function D.WorkCandidates(market, scan, rank)
	local G, H = ns.Guard, ns.History
	if not (G and H and type(scan) == "table" and type(scan.items) == "table") then return {} end
	local minProfit, discount, share = dealRules()
	local bps = math.floor(H.Cut(market) * 10000 + 0.5)
	local instant = C_Item and C_Item.GetItemInfoInstant
	-- Each result priced once for the whole scan.
	local units, sales, ctx = {}, {}, {}
	local function result(id)
		if units[id] == nil then
			local ask = G.Ask(id, ctx)
			units[id] = { ask = ask, vendor = G.VendorPrice(id) }
			sales[id] = select(3, ns.GetPrice(id))
		end
		return units[id]
	end
	local out = {}
	for id, p in pairs(scan.items) do
		local price = type(p) == "table" and tonumber(p[1])
		local gear = true
		if instant then
			local _, _, _, loc, _, class = instant(id)
			gear = (class == 2 or class == 4) and not NOT_GEAR[loc or ""]
		end
		if price and price > 0 and gear and described(id) then
			local facts = D.Facts(id)
			if facts and facts.skill <= rank then
				local r, yields = {}, {}
				for k, y in ipairs(facts.yields) do
					r[k] = resultPrices({ p = y[2], min = y[3], max = y[4] }, y[1], function(id)
						local u = result(id)
						return u.ask, u.vendor
					end)
				end
				for k, y in ipairs(D.Results(facts)) do
					result(y[1])
					yields[k] = { item = y[1], p = y[2], min = y[3], max = y[4], sold = sales[y[1]] }
				end
				local expected, n = D.Counted(D.Value({ cut = bps, r = r }).de, D.Observed(facts, bps))
				local max = D.Ceiling(expected, minProfit, discount)
				-- Before it is offered: the game's own word that it can be
				-- disenchanted at all (asked only of the few that pay).
				-- (The player's own auctions are none to buy.)
				local flat, own = {}, 0
				if max and price <= max then flat, own = ns.Scan.ToBuy(scan, id) end
				if own > 0 then price = tonumber(flat[1]) or math.huge end
				if max and price <= max and not D.Checked(id) then
					local cap = D.Cap(yields, share)
					if cap and cap > 0 then
						out[#out + 1] = { i = id, max = max, sell = expected, cap = cap, flat = type(p[5]) == "table" and flat or {},
							units = math.max(1, (tonumber(p[2]) or 1) - own), auctions = tonumber(p[3]) or 1, low = price, skill = facts.skill, observed = n, yields = yields }
					end
				end
			end
		end
	end
	return out
end

-- ------------------------------------------- gear crafted to disenchant
--
-- A craft's third outlet (Crafting.lua's C.Value, the engine's
-- crafting.rs `craft_value_with`): a piece of gear this character can
-- disenchant goes to be disenchanted when that gives more than selling it.

-- Whether a recipe the addon knows uses the item as a material (the path
-- to 300 or a plan may need it: it is never disenchanted). Gathered again
-- when the recipes listed change.
local materials, materialsKey
function D.IsMaterial(itemID)
	local db = ns.db
	if not db then return false end
	local key = tostring(db.schematics) .. ":" .. tostring(db.unlearned) .. ":" .. tostring(db.effects) .. ":" .. tostring(ns.Planner and ns.Planner.listed or 0)
	if materialsKey ~= key then
		materials, materialsKey = {}, key
		for _, set in ipairs({ db.schematics or {}, db.unlearned or {}, type(db.effects) == "table" and db.effects or {} }) do
			for _, s in pairs(set) do
				for _, r in ipairs(type(s) == "table" and type(s.r) == "table" and s.r or {}) do
					if type(r) == "table" and tonumber(r[1]) then materials[tonumber(r[1])] = true end
				end
			end
		end
	end
	return materials[itemID] == true
end

-- Whether the character wears the item.
local function worn(itemID)
	local equipped = (C_Item and C_Item.IsEquippedItem) or IsEquippedItem
	if type(equipped) ~= "function" then return false end
	local ok, yes = pcall(equipped, itemID)
	return ok and yes == true
end

-- Disenchanting a crafted unit of `itemID` for this character: { unit
-- (what one gives on average as it counts, D.Counted), cap (the items the
-- results' sales allow a day, D.Cap at the bargains' share), day (those a
-- whole day's sales take), observed (the
-- disenchants it rests on, or nil), skill }; nil when the character's
-- Enchanting does not reach it (or it has none), it is a profession tool,
-- the character wears one, a recipe uses it as a material, a result has
-- no price or no known sales, or it gives nothing. `memo`: what a pass
-- over many recipes already asked. The engine's disenchant.rs `offer`.
function D.CraftOffer(itemID, memo)
	memo = memo or {}
	if memo.deRank == nil then memo.deRank = D.Rank() or false end
	local rank = memo.deRank
	local C = ns.CraftQueue
	if not (rank and itemID and ns.Guard) or (C and C.IsTool and C.IsTool(itemID)) then return nil end
	local facts = D.Facts(itemID)
	if not facts or facts.skill > rank or D.IsMaterial(itemID) or worn(itemID) then return nil end
	local G, bps = ns.Guard, cutBps()
	local r, yields = {}, {}
	local function priceOf(id) return (G.Ask(id)), G.VendorPrice(id) end
	for k, y in ipairs(facts.yields) do
		r[k] = resultPrices({ p = y[2], min = y[3], max = y[4] }, y[1], priceOf)
	end
	for k, y in ipairs(D.Results(facts)) do
		yields[k] = { item = y[1], p = y[2], min = y[3], max = y[4], sold = ns.GetPrice and select(3, ns.GetPrice(y[1])) or nil }
	end
	local unit, n = D.Counted(D.Value({ cut = bps, r = r }).de, D.Observed(facts, bps))
	if not (unit and unit > 0) then return nil end
	local _, _, share = dealRules()
	local cap, day = D.Cap(yields, share)
	if not (cap and cap > 0) then return nil end
	return { unit = unit, cap = cap, day = day, observed = n, skill = facts.skill }
end

-- Gear to buy at this house and disenchant, from its last scan (an hour
-- old at most), for a character who can: each within its ceiling, up to
-- what the results' sales allow less what was bought since the scan,
-- within the gold there is, the best first. The lines a bargain has
-- ({ i, n, max, sell, p, cost, name }) and `de`, `skill`, `observed`.
local candidates = {}
function D.Deals(limit)
	local rank = D.Rank()
	local S, H = ns.Scan, ns.History
	if not (rank and S and S.ForHouse and H) then return {} end
	local market = S.Market()
	local scan = S.ForHouse(market)
	if not scan or ns.Now() - (tonumber(scan.at) or 0) > 3600 then return {} end
	local seen = ns.db and type(ns.db.disenchants) == "table" and type(ns.db.disenchants.log) == "table" and #ns.db.disenchants.log or 0
	local key = table.concat({ tostring(market), tostring(scan.at), tostring(rank), tostring(H.Hours(market)), tostring(seen),
		tostring(ns.AppData() and ns.AppData().generated) }, "|")
	if candidates.key ~= key then candidates.key, candidates.list = key, D.WorkCandidates(market, scan, rank) end
	local budget = (GetMoney and GetMoney()) or 0
	local bought = ns.Queue and ns.Queue.BoughtSince and ns.Queue.BoughtSince(tonumber(scan.at) or 0) or {}
	local out = {}
	for _, c in ipairs(candidates.list) do
		-- What was bought since the scan were its cheapest listings.
		local skip = bought[c.i] or 0
		local want = c.cap - skip
		local n, cost = 0, 0
		local flat = c.flat
		if #flat < 2 then flat = { c.low, math.max(1, math.floor(c.units / math.max(1, c.auctions))) } end
		for k = 1, #flat - 1, 2 do
			local units = flat[k + 1]
			local gone = math.min(skip, units)
			skip, units = skip - gone, units - gone
			if flat[k] <= c.max and n < want and units > 0 then
				local take = math.min(want - n, units)
				if cost + take * flat[k] > budget then take = math.floor((budget - cost) / flat[k]) end
				if take <= 0 then break end
				n, cost = n + take, cost + take * flat[k]
			end
		end
		local profit = c.sell * n - cost
		if n > 0 and profit > 0 then
			-- Each result's units for the pieces taken, to share its sales.
			local per, r = {}, {}
			for _, y in ipairs(c.yields or {}) do
				if per[y.item] == nil then
					per[y.item] = 0
					r[#r + 1] = { item = y.item, sold = y.sold }
				end
				per[y.item] = per[y.item] + y.p * (y.min + y.max) / 2
			end
			for _, x in ipairs(r) do x.units = per[x.item] * n end
			out[#out + 1] = { i = c.i, n = n, max = c.max, sell = c.sell, p = profit, cost = cost, name = dealName(c.i), de = true, skill = c.skill, observed = c.observed, r = r }
		end
	end
	table.sort(out, function(a, b) if a.p ~= b.p then return a.p > b.p end return a.i < b.i end)
	-- Two deals that make the same dust share its sales.
	out = D.ShareResults(out, nil, select(3, dealRules()))
	while limit and #out > limit do table.remove(out) end
	return out
end

-- What the bags hold that was bought to disenchant (a purchase at the
-- auction house of a line to disenchant, in the last 30 days), for a
-- character who can: { [item] = units }. Never offered for sale.
function D.Held()
	local out = {}
	local p = ns.db and ns.db.purchases
	local log = type(p) == "table" and type(p.log) == "table" and p.log or {}
	local guid = UnitGUID and UnitGUID("player")
	local bought = {}
	for _, e in ipairs(log) do
		if type(e) == "table" and e.de and not e.v and e.i and (not e.c or not guid or e.c == guid) then
			bought[e.i] = (bought[e.i] or 0) + (tonumber(e.n) or 0)
		end
	end
	for id, n in pairs(bought) do
		local inBags = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(id, false)) or 0
		local units = math.min(n, inBags)
		if units > 0 and D.Can(id) ~= false then out[id] = units end
	end
	return out
end

-- What one gives, said as an average: «in media 94s l'uno» (and «contati i
-- tuoi disincanti: 34» when the player's own of its band are in it, their
-- count the second value).
function D.AverageText(l)
	local text = string.format(T("in media %s l'uno", "on average %s each"), coins(tonumber(l.sell) or 0))
	local n = tonumber(l.observed)
	if not n then
		local facts = l.i and D.Facts(l.i)
		-- (Called apart: `a and f()` keeps only the first of f's answers.)
		local own, seen
		if facts then own, seen = D.Observed(facts, cutBps()) end
		if own and seen > 0 then n = seen end
	end
	if n then text = text .. string.format(T(", contati i tuoi disincanti: %d", ", your disenchants counted: %d"), n) end
	return text, n
end

-- --------------------------------------------- a listing at the house

-- The game's tooltip of a listing (Blizzard_AuctionHouseUI's
-- AuctionHouseUtil.SetAuctionHouseTooltip): one more line with what
-- buying it to disenchant earns or loses, at the listing's price.
function D.OnListingTooltip(_, rowData)
	if type(rowData) ~= "table" or type(GameTooltip) ~= "table" then return end
	local key = rowData.itemKey
	local id = type(key) == "table" and tonumber(key.itemID)
	local qty = math.max(1, tonumber(rowData.quantity) or 1)
	local price = tonumber(rowData.buyoutAmount)
	price = price and ns.ItemRowUnit(id, price, qty) or tonumber(rowData.minPrice)
	if not (id and price and price > 0) then return end
	local text, c = D.BuyLine(id, type(rowData.itemLink) == "string" and rowData.itemLink or nil, price)
	if not text then return end
	GameTooltip:AddLine(text, c[1], c[2], c[3])
	GameTooltip:Show()
end

function D.AttachAuction()
	N.Try("auction:disenchant", function()
		if type(AuctionHouseFrame) ~= "table" then
			return "wait", T("la casa d'aste non è ancora caricata (il gioco la carica alla prima apertura)", "the auction house is not loaded yet (the game loads it when first opened)")
		end
		local missing = N.Missing({ { "AuctionHouseUtil.SetAuctionHouseTooltip", "function" } })
		if missing then return false, missing end
		return N.Hook(AuctionHouseUtil, "SetAuctionHouseTooltip", D.OnListingTooltip)
	end)
end

ns.On("ADDON_LOADED", function(_, name)
	if name == "Blizzard_AuctionHouseUI" then D.AttachAuction() end
end)
ns.On("AUCTION_HOUSE_SHOW", function() D.AttachAuction() end)
