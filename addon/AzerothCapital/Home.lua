-- Azeroth Capital — the home: what the terminal's Today tab is made of.
--   * the first time (no price from anywhere): the welcome's steps
--     (Welcome.lua), each ticked when done, and the goal's chips;
--   * then the opportunities the addon finds, from every source in one
--     list, ranked by the gold each is expected to bring for an hour of the
--     player's time (H.Rate): the plan's crafts, vendor flips, merchant
--     goods to resell at auction, bargains and trades with Blackwater, the
--     farm spots of the character's level, what the bags hold to post, the
--     enchanting requests it can fulfil, the orders it accepted
--     (Orders.lua), the next stretch of a profession's path, a merchant's
--     limited goods due back (H.Ranking, with the chips' filter: H.FILTERS);
--   * over them, the one action now (H.Hero), with the button that does its
--     first step (H.Action). It is the one source of what to do now: Today,
--     the next-step bar (Hud.lua), the minimap's tooltip, the Next step key
--     and the welcome all read it, and say the same sentence.
-- The feed is News.lua's. Nothing here buys, posts or crafts: a row leads
-- to where the player does it, and every purchase, post and craft stays
-- the player's click on the game's own button.

local _, ns = ...
local H = {}
ns.Home = H

-- ------------------------------------------------------------ the ranking
-- An opportunity is ranked by the gold it is expected to bring for each
-- hour of the player's own time:
--
--   rate = gold × sale × confidence × 60 / minutes
--
--   gold        the net profit in copper as its source works it out (after
--               the auction house's cut, the deposits and what is paid);
--               negative for what costs gold (a stretch of a path);
--   sale        the chance the goods sell in time: H.SaleChance from the
--               sales a day and the units a buyer takes first; 1 when a
--               merchant buys them (a merchant's price is sure);
--               H.UNKNOWN_SALE (one in two) when nothing says it: what is
--               not known is no sure sale;
--   confidence  how far the data is trusted, where the source says (an
--               old scan of the other house, a restock seen once or twice);
--               1 otherwise;
--   minutes     the player's minutes: H.Minutes, a fixed time for each
--               action (H.ACTION) plus the way to each place (H.TRAVEL),
--               never less than H.MIN_MINUTES.
--
-- One unit, copper an hour, for every source: no weights to tune.

-- Minutes an action takes, once there (coarse, measured by hand in game).
H.ACTION = {
	buy = 1.5,        -- a search and a purchase at the auction house
	buyEach = 0.25,   -- each further line bought in the same visit
	post = 1,         -- a line posted at the auction house
	merchantBuy = 1,  -- goods bought at a merchant
	merchantSell = 0.5, -- the bags sold to a merchant
	craft = 0.5,      -- the profession window, the recipe picked
	craftEach = 0.05, -- each craft's cast (about three seconds)
	disenchantEach = 0.05,
	-- An enchanting request answered: the reply, meeting the customer, the
	-- trade and the cast (coarse, as the others).
	service = 3,
}
-- Minutes on the way to a place.
H.TRAVEL = {
	here = 0,     -- its window is open
	near = 1.5,   -- one of its kind is known on the map you stand on
	far = 6,      -- known elsewhere only, or never seen: a flight, a hearth
	between = 1,  -- the next place of the same trip, in the same city
	house = 8,    -- the other auction house (Blackwater and back)
}
H.MIN_MINUTES = 1
-- Days a sale is looked at: the goods are expected to sell within them.
H.HORIZON = 2
-- The chance of selling counted when nothing says it (the engine's
-- UNKNOWN_SALE, the same figure).
H.UNKNOWN_SALE = 0.5
-- What of a day's sales reaches the units posted while others undercut them
-- (H.REACH), and those at a price held over a dump (H.REACH_HELD, Guard.lua
-- G.Hold: they wait until the cheaper ones are gone); how far the sales that
-- come can be from that (H.SPREAD, in natural logarithms), and how much
-- further when the sales a day are the addon's own estimate and no unit was
-- seen going yet (H.UNSEEN; less with every unit seen). The engine's
-- (capital-core liquidity.rs `SALE_REACH` and the rest: fixtures/parity.lua
-- `sale_chance`). Fitted on about 15,000 posts of seven simulated markets
-- (as usual, a price war, calm, moving, thin, full, with bait), then
-- checked on others: of what is said very likely, eight to nine in ten sold
-- whole.
H.REACH, H.REACH_HELD = 0.4, 0.15
H.SPREAD, H.UNSEEN = 2.5, 5
-- The most counted for a bargain sold again: a price far enough under the
-- usual one to be a bargain is often one that falls (three in four of 536
-- simulated ones sold whole in time, whatever their sales a day said).
H.BARGAIN = 0.75
-- Two scans see what is missing between them, not what was sold and listed
-- again: of goods that sell `full` a day or more, `times` as many sell as
-- the scans say; up to `from` a day, as many.
H.HIDDEN = { times = 3, from = 2, full = 20 }
-- Rows the home shows.
H.ROWS = 8
-- Up to this many hours old, the app's data leads the one action (its
-- plan's order), as the guide's (Session.lua STALE_HOURS).
H.FRESH_HOURS = 12
-- The minutes of farming a farm spot's row proposes: its gold is what the
-- player's own pace makes in them.
H.FARM_MINUTES = 30
-- An opportunity that brings less than this (copper) is never the one
-- action (H.Best; the welcome's first opportunity too); for who has less
-- than ten silver, a tenth of the gold in hand is enough (ten copper at
-- least).
H.MIN_GOLD = 100
function H.LeastGold(money)
	return math.min(H.MIN_GOLD, math.max(10, (tonumber(money) or H.MIN_GOLD * 10) / 10))
end
-- The chips over the list: which kinds each shows (All: every kind).
H.FILTERS = {
	farm = { farm = true },
	craft = { craft = true, path = true, service = true, order = true },
	trade = { vendor = true, resale = true, deal = true, carry = true, restock = true, junk = true },
}

local function num(v) return tonumber(v) or 0 end
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end
-- The style's text colours (Theme.lua), read when drawn.
local function Th() return ns.Theme and ns.Theme.X or { gain = "|cff3cc48f" } end

-- An amount to have or to spend, rounded up as it is said: whole gold from
-- ten up, whole silver under it.
local function roundUp(copper)
	local step = copper >= 100000 and 10000 or 100
	return math.ceil(copper / step) * step
end

-- A profession's stretch as what it costs, one title wherever it is said:
-- «Incantamento da 285 a 300: circa 52g».
function H.PathTitle(prof, from, to, cost)
	return string.format(ns.T("%s da %d a %d: circa %s", "%s %d to %d: about %s"), ns.Plain(prof), num(from), num(to), ns.Coins(roundUp(math.max(0, num(cost)))))
end

-- The share of a normal curve under `z` (Abramowitz and Stegun 7.1.26, as
-- the engine's `normal_cdf`).
function H.Under(z)
	local x = math.abs(z)
	local t = 1 / (1 + 0.3275911 * x / math.sqrt(2))
	local y = 1 - ((((1.061405429 * t - 1.453152027) * t + 1.421413741) * t - 0.284496736) * t + 0.254829592) * t * math.exp(-x * x / 2)
	return z >= 0 and 0.5 * (1 + y) or 0.5 * (1 - y)
end

-- The chance that the sales expected, `times` what must sell first, are
-- enough: they come out more or fewer by `spread` (H.SPREAD).
function H.Enough(times, spread)
	if times ~= times or times <= 0 then return 0 end
	return H.Under(math.log(times) / (spread or H.SPREAD))
end

-- The chance that `units` all sell within two days (H.HORIZON) at `sold` a
-- day. `o`: ahead (the units a buyer takes first: H.Ahead), held (posted at
-- a price held over a dump), seen (the units seen going behind `sold` when
-- it is the addon's own estimate). nil when the sales are unknown.
function H.SaleChance(sold, units, o)
	sold = tonumber(sold)
	if not sold then return nil end
	o = o or {}
	local first = math.max(1, num(units)) + math.max(0, num(o.ahead))
	local seen = tonumber(o.seen)
	local spread = seen and math.sqrt(H.SPREAD ^ 2 + H.UNSEEN ^ 2 / (1 + math.max(0, seen))) or H.SPREAD
	return H.Enough(sold * H.HORIZON * (o.held and H.REACH_HELD or H.REACH) / first, spread)
end

-- Where a map position of the player is known (a place's `map`).
local function currentMap()
	if not ns.PlayerPosition then return nil end
	local ok, map = pcall(ns.PlayerPosition)
	return ok and map or nil
end
H.CurrentMap = currentMap

-- Where to sell what any merchant buys: the nearest of this map that the
-- player met, else the catalogue's; else the last one met.
local function anyMerchant()
	local S, W, map = ns.Session, ns.World, currentMap()
	local met = S and S.PlaceFor and S.PlaceFor("merchant")
	if met and map and tonumber(met.map) == map then return met end
	return W and W.MerchantHere and W.MerchantHere() or met
end
H.Merchant = anyMerchant

-- The way to a place of a kind: "here" with its window open, "near" when
-- one is known on this map (or the given spot is on it), "far" otherwise.
function H.Reach(kind, here, spot, map)
	if kind == "craft" or kind == "bags" then return "here" end
	if kind == "house" then return "house" end
	if kind == here then return "here" end
	if type(spot) == "table" and tonumber(spot.map) then
		return (map and tonumber(spot.map) == map) and "near" or "far"
	end
	if map and ns.Places and ns.Places.Find then
		for _, p in ipairs(ns.Places.Find(kind)) do
			if tonumber(p.map) == map and not (kind == "auction" and ns.Session and ns.Session.SameHouse and not ns.Session.SameHouse(p)) then return "near" end
		end
	end
	return "far"
end

-- The player's minutes for an opportunity's `legs` (in order: { at =
-- "auction" | "merchant" | "craft" | "bank" | "mail" | "house" | "bags",
-- work = minutes there, spot = a known place, wait = minutes until it can
-- be done, travel = the minutes on the way when its source knows them, 0
-- when near }), from the place `here` (Session.lua's S.at), on map `map`.
-- The first place's way from where the player stands; the next ones'
-- within the same trip. A profession window opens anywhere and the bags are
-- always there: no way, and the player stays where they were. A wait
-- counts where the way there does not cover it. `reach(kind, spot)`: how a
-- place is reached (H.Reach by default).
function H.Minutes(legs, here, map, reach)
	reach = reach or function(kind, spot) return H.Reach(kind, here, spot, map) end
	local total, prev = 0, nil
	for _, leg in ipairs(type(legs) == "table" and legs or {}) do
		local anywhere = leg.at == "craft" or leg.at == "bags"
		local way
		if anywhere then
			way = 0
		elseif prev == nil and tonumber(leg.travel) then
			way = leg.travel > 0 and leg.travel or H.TRAVEL.near
		elseif prev == nil then
			way = H.TRAVEL[reach(leg.at, leg.spot)] or H.TRAVEL.far
		elseif leg.at == prev then
			way = 0
		elseif leg.at == "house" then
			way = H.TRAVEL.house
		elseif type(leg.spot) == "table" and tonumber(leg.spot.map) and map and tonumber(leg.spot.map) ~= map then
			way = H.TRAVEL.far
		else
			way = H.TRAVEL.between
		end
		total = total + way + math.max(0, num(leg.wait) - way) + math.max(0, num(leg.work))
		if not anywhere then prev = leg.at == "house" and "auction" or leg.at end
	end
	return math.max(H.MIN_MINUTES, total)
end

-- The formula (see the top of this section): copper an hour, the gold
-- expected (gold × sale × confidence) and the minutes. `o`: { gold, sale,
-- conf, minutes }.
function H.Rate(o)
	local minutes = math.max(H.MIN_MINUTES, num(o.minutes))
	local sale = clamp(tonumber(o.sale) or H.UNKNOWN_SALE, 0, 1)
	if ns.Learn then sale = ns.Learn.Sale(o, sale) end
	local conf = clamp(tonumber(o.conf) or 1, 0, 1)
	local expected = num(o.gold) * sale * conf
	return expected * 60 / minutes, expected, minutes
end

-- The opportunities ranked: the best rate first; then the most gold
-- expected, then the name (the order never changes from one draw to the
-- next). Each gets `rate`, `expected` and `minutes`; `here`/`map` as for
-- H.Minutes.
function H.Rank(list, here, map, reach)
	for _, o in ipairs(list) do
		if o.legs then o.minutes = H.Minutes(o.legs, here, map, reach) end
		o.rate, o.expected, o.minutes = H.Rate(o)
	end
	table.sort(list, function(a, b)
		if a.rate ~= b.rate then return a.rate > b.rate end
		if a.expected ~= b.expected then return a.expected > b.expected end
		return tostring(a.what) < tostring(b.what)
	end)
	return list
end

-- ------------------------------------------------------------ the sources
-- Each adds { kind, key, what, where, why, gold, sale, conf, legs, item,
-- click } to `out`, and where it knows them what the welcome's first
-- opportunity acts on (Welcome.lua): `spell` and `prof` (a craft), `spot`
-- (a merchant's place), `cost` (the gold it spends first, in copper). A
-- source that fails leaves the others alone.

local A = H.ACTION

local function name(id)
	if ns.Terminal and ns.Terminal.Name then return ns.Plain(ns.Terminal.Name(id)) end
	return "#" .. tostring(id)
end

local function sold(id)
	if not (id and ns.GetPrice) then return nil end
	local _, _, s = ns.GetPrice(id)
	return s
end

-- Units of an item that sell here in a day: the source's own figure
-- (`day`), else the one its price comes with (observed first), else
-- History.lua H.Sales'.
-- (Asked for every recipe of the character each time the bags change: kept
-- with the item's price, Guard.lua G.Kept.)
local function dayNow(item)
	local day = sold(item)
	if day then return day end
	local s = ns.History and ns.History.Sales and ns.History.Sales(item)
	return type(s) == "table" and tonumber(s.day) or nil
end
local function salesOf(item, day)
	day = tonumber(day)
	if day then return day end
	local kept = ns.Guard and ns.Guard.Kept and ns.Guard.Kept(item)
	if not kept then return dayNow(item) end
	if kept.day == nil then kept.day = dayNow(item) or false end
	return kept.day or nil
end

-- The units of others a buyer takes before ours of an item: at `price`, else
-- at the one the guard writes (a copper under the first real price: what is
-- cheaper is bait). 0 where no list of what is on sale says it.
function H.Ahead(item, price)
	local G = ns.Guard
	if not (item and G and G.Ask and G.BookFor) then return 0 end
	local ask, _, day, source = G.Ask(item)
	if source ~= "live" and source ~= "search" and source ~= "scan" then return 0 end
	local book = G.BookFor(item, day)
	return book and G.Front(book, tonumber(price) or ask - 1) or 0
end

-- The chance that `units` of an item sell in time, for every source, then
-- its sales a day. `o`: day (the source's own figure), price (H.Ahead's),
-- mine (units among those cheaper that are bought first), have (the
-- player's own units to sell before these), held.
local function saleNow(item, units, o)
	local day = salesOf(item, o.day)
	if not day then return nil end
	local from, hours
	if ns.SalesSource then from, hours = ns.SalesSource(item) end
	local sells, seen = day, nil
	if from == "scans" or from == "listed" then seen = day * num(hours) / 24 end
	if from == "scans" and day > H.HIDDEN.from then
		local h = H.HIDDEN
		sells = day * h.times ^ clamp(math.log(day / h.from) / math.log(h.full / h.from), 0, 1)
	end
	return H.SaleChance(sells, units, { ahead = H.Ahead(item, o.price) - num(o.mine) + num(o.have), held = o.held, seen = seen }), day
end

-- (A recipe's count asks it with what is held alone: kept as its sales are.)
local function saleOf(item, units, o)
	o = o or {}
	local G = ns.Guard
	local kept = not (o.day or o.price or o.mine or o.held) and G and G.Kept and G.Kept(item)
	if not kept then return saleNow(item, units, o) end
	local key = num(o.have) * 1048576 + units
	if not kept.sale then kept.sale = {} end
	local chance = kept.sale[key]
	if chance == nil then
		chance = saleNow(item, units, o) or false
		kept.sale[key] = chance
	end
	if not chance then return nil end
	return chance, (salesOf(item))
end

local function showItem(id, label)
	return function()
		if ns.Items and ns.Items.ToAuction and ns.Items.ToAuction(id, label) then return end
		if ns.Terminal then ns.Terminal.ShowItem(id) end
	end
end

local function toTab(tab)
	return function() if ns.Terminal then ns.Terminal.Select(tab) end end
end

-- A craft's own click: its profession's window on its recipe, for `n`
-- crafts (NativeCraft.lua K.Open); where that cannot be, the page that
-- holds the professions' buttons. True when the recipe opens.
function H.OpenRecipe(spell, n)
	local K = ns.NativeCraft
	if K and K.Open and K.Open(spell, n) then return true end
	H.ByItsButton(spell)
	return false
end
-- The page with the secure buttons that open the professions, and what
-- they are for: `spell` is picked by itself when it waits for that (H.pick)
-- and may be; else which one it is.
function H.ByItsButton(spell)
	local K = ns.NativeCraft
	if ns.Terminal then ns.Safe(ns.Terminal.ShowTab, "production") end
	local rec = ns.CraftQueue.Record(spell)
	ns.Flash(H.pick and H.pick.spell == spell and K.MayPick() and ns.T("Apri la professione col suo pulsante qui sotto: la ricetta si sceglie da sola.", "Open the profession with its button below: the recipe is picked by itself.")
		or string.format(ns.T("Apri la professione col suo pulsante qui sotto, poi scegli: %s.", "Open the profession with its button below, then pick: %s."), rec and ns.Plain(rec.name or "") or "#" .. tostring(spell)))
end
local function toRecipe(spell, n)
	return function() return H.OpenRecipe(spell, n) end
end
-- What its click does, for the row's hover.
function H.RecipeHint()
	return ns.T("Clic: apre la professione su questa ricetta.", "Click: opens the profession on this recipe.")
end

-- A profession's name in the addon's language, as the Professions tab's
-- cards say it («Cucina», not the game's «Cooking»).
local function professionLabel(name)
	local slug = ns.ProfessionSlug and ns.ProfessionSlug(name)
	return ns.Plain((slug and ns.ProfessionLabel and ns.ProfessionLabel(slug)) or name)
end

-- The crafts of the app's plan: { [spell] = how many are still to make, 0
-- when done or when it earns nothing }; nil without the app. One on a
-- cooldown leaves the plan once made: when it is ready again, what to make
-- is weighed anew, not after the app's next sync.
function H.PlanLeft()
	if not (ns.AppData and ns.AppData()) then return nil end
	local plan = {}
	for _, line in ipairs(ns.Lists().crafts or {}) do
		local left = num(line.profit) > 0 and ns.Session.CraftLeft(line.spell, line.n) or 0
		if left > 0 or num(line.profit) <= 0 or not H.Cooldown(line.spell) then plan[line.spell] = left end
	end
	return plan
end

-- What `n` crafts of the app's plan still take: the figure of the plan's
-- shopping when it buys them all (Sets.lua), else what they lack at this
-- house's prices. nil when a price is missing.
local toBuy -- below, with the crafts worked out here
local function planCost(spell, n)
	local sets = ns.Sets and ns.Sets.Current and ns.Sets.Current()
	for _, b in ipairs(sets and sets.batches or {}) do if b.spell == spell and b.fit >= n then return b.cost end end
	local C = ns.CraftQueue
	local v = C.Valued and C.Valued({ { spell = spell } })[spell]
	return v and ns.Sets and ns.Sets.Holdings and toBuy(v, n, ns.Sets.Holdings()) or nil
end

-- The plan's crafts still to make (the app's), else the recipes that pay
-- most at this house's prices: the materials bought first when the bags
-- lack them, the products posted (or sold to a merchant) after.
local function crafts(out)
	local C = ns.CraftQueue
	if not (C and ns.db) then return end
	if ns.AppData() then
		for _, line in ipairs(ns.Lists().crafts or {}) do
			local sch = ns.db.schematics and ns.db.schematics[line.spell]
			local total = num(line.n)
			-- (As many as the gold and what is on sale make now: Session.lua's
			-- one answer; none of one the gold does not pay.)
			local left = ns.Session.StillToDo({ k = "craft", s = line.spell, n = total, g = 1 }) or 0
			local profit = num(line.profit)
			if left > 0 and profit > 0 then
				local ready = num(C.Craftable and C.Craftable(line.spell))
				local legs = {}
				if ready < left then legs[#legs + 1] = { at = "auction", work = A.buy } end
				legs[#legs + 1] = { at = "craft", work = A.craft + A.craftEach * left }
				legs[#legs + 1] = line.outlet == "vendor" and { at = "merchant", work = A.merchantSell } or { at = "auction", work = A.post }
				local prof = sch and sch.prof
				local cost = ready < left and planCost(line.spell, left) or nil
				out[#out + 1] = {
					kind = "craft", key = "craft:" .. tostring(line.spell),
					what = string.format(ns.T("Crea %d %s", "Craft %d %s"), left, ns.Plain(line.name or (sch and sch.name) or "")),
					where = prof and professionLabel(prof) or ns.T("professione", "profession"),
					why = line.usual and ns.Guard.OnlyToday(line.usual)
						or (ready >= left or cost == 0) and ns.T("nel piano dell'app · materiali pronti", "in the app's plan · materials ready")
						or cost and string.format(ns.T("nel piano dell'app · materiali da comprare: %s", "in the app's plan · materials to buy: %s"), ns.Coins(math.max(100, math.ceil(cost / 100) * 100)))
						or ns.T("nel piano dell'app · materiali da comprare", "in the app's plan · materials to buy"),
					gold = profit * left / math.max(1, total),
					sale = line.outlet == "vendor" and 1 or (saleOf(sch and sch.out, left)),
					legs = legs, item = sch and sch.out, click = toRecipe(line.spell, left), spell = line.spell, prof = prof, left = left,
				}
			end
		end
		-- The plan was made with the gold and the prices of the app's last
		-- sync: beside it, what the character can make with those of now.
		if ns.Guard.ForeignHouse and ns.Guard.ForeignHouse() then return end
	end
	for _, o in ipairs(H.OwnNow()) do out[#out + 1] = o end
end

-- ------------------------------------------------- the crafts worked out here
-- What this character can make now and gains most by, without the app or
-- beside its plan: as many as sell in about half a day, ten at most or, when
-- more, those it can count on selling in a day (H.Most), never more than the
-- gold pays the materials still to
-- buy (those held are paid already), a recipe on a cooldown once when it is
-- ready and not at all until then (one of those that share a cooldown, the
-- best). Ranked by the gold the whole batch is
-- expected to bring. H.CRAFTS rows, and one more at most that the gold does
-- not pay yet: the cheapest of those that would bring more than any of
-- them, marked with the gold it asks.
H.CRAFTS, H.CRAFT_MOST, H.CRAFT_DAY, H.CRAFT_CAP = 3, 10, 0.5, 50

-- Whether a recipe has a cooldown, and whether it is running: the game's
-- own (Capture.lua keeps when each is ready again) or one known to have it.
-- Third value: when it was or will be ready again, once seen running. Of
-- recipes that share one (Planner.lua P.SHARED), the last seen of them all:
-- one just learned waits for it too.
function H.Cooldown(spell)
	local c = ns.Char and ns.Char()
	local seen = type(c) == "table" and type(c.cooldowns) == "table" and c.cooldowns or {}
	local at = tonumber(seen[spell])
	local shared = ns.Planner and type(ns.Planner.SHARED) == "table" and ns.Planner.SHARED or {}
	if shared[spell] then
		for other, group in pairs(shared) do
			local t = group == shared[spell] and tonumber(seen[other])
			if t and (not at or t > at) then at = t end
		end
	end
	local lengths = ns.db and type(ns.db.cdlen) == "table" and ns.db.cdlen or {}
	local slow = at ~= nil or num(lengths[spell]) > 0 or (ns.Planner and type(ns.Planner.COOLDOWN) == "table" and ns.Planner.COOLDOWN[spell]) or false
	return slow and true or false, at ~= nil and at > ns.Now(), at
end

-- The days one craft of a recipe takes its cooldown for, one at least (the
-- app's rule, planner.rs): what recipes with a cooldown are weighed by. The
-- known length before the one seen: a cooldown several recipes share is seen
-- as long as that of the one made.
function H.CooldownDays(spell)
	local known = ns.Planner and type(ns.Planner.COOLDOWN) == "table" and num(ns.Planner.COOLDOWN[spell]) or 0
	local seen = ns.db and type(ns.db.cdlen) == "table" and num(ns.db.cdlen[spell]) or 0
	return math.max(1, (known > 0 and known or seen) / 86400)
end

-- The gold still to spend for `n` crafts of a valued recipe (Crafting.lua
-- C.Value): what they take (C.Takes) and is not held. nil when something
-- has no price. Second value: the same with an essence bought as the other
-- one of its tier.
function toBuy(v, n, held)
	local plain, other = 0, 0
	if not v.looks then
		-- (It makes nothing itself: its reagents, as they are.)
		for _, x in ipairs(v.reagents or {}) do
			local rest = num(x.n) / math.max(1, num(v.crafts)) * n - num(held(x.i))
			if rest > 0 then
				if not tonumber(x.unit) then return nil end
				plain = plain + rest * x.unit
				other = other + (x.convert and num(x.convert.cost) or rest * x.unit)
			end
		end
		return math.floor(plain + 0.5), math.floor(other + 0.5)
	end
	local used, whole = {}, true
	ns.CraftQueue.Takes(v, n, held, function(i, need, x)
		local have = math.min(need, math.max(0, num(held(i)) - num(used[i])))
		used[i] = num(used[i]) + have
		local rest = need - have
		if rest > 0 then
			if not tonumber(x.unit) then whole = false return end
			plain = plain + rest * x.unit
			other = other + (x.convert and num(x.convert.cost) or rest * x.unit)
		end
	end)
	if not whole then return nil end
	return math.floor(plain + 0.5), math.floor(other + 0.5)
end

-- Whether one craft of a valued recipe waits for something nobody sells: a
-- material not held, seen a moment ago with too few on sale (Sets.lua
-- S.Supply) within a tenth over the price it is counted at (the most the
-- shopping list pays: Leveling.lua L.Ceiling), and no merchant's. Such a
-- craft is no advice: it stops at its first step.
local function nobodySells(v, held)
	local Su, L = ns.Sets and ns.Sets.Supply, ns.Leveling
	if not (Su and ns.CraftQueue.Takes and (v.looks or v.reagents)) then return false end
	local out = false
	ns.CraftQueue.Takes(v, 1, held, function(i, need, x)
		local rest = need - math.max(0, num(held(i)))
		if out or rest <= 0 or x.convert or ns.VendorBuyPrice and ns.VendorBuyPrice(i) then return end
		out = (Su(i, L and tonumber(x.unit) and L.Ceiling(x.unit, i) or math.huge) or math.huge) < rest
	end)
	return out
end

-- The gold `n` crafts ask: what is to buy for them and, with it, the deposit
-- that puts what they make up for sale (the longest auction's, the largest),
-- so the gold is not all in materials. (With the materials held, crafting asks
-- for none.) nil when something has no price.
local function asksFor(v, n, held)
	local cost, G = toBuy(v, n, held), ns.Guard
	if not cost or cost <= 0 or v.outlet ~= "auction" or not (v.out and G) then return cost end
	local function rate() return G.DepositRates(G.Cut() > 0.05)[3] end
	return cost + math.floor(num(G.VendorPrice(v.out)) * (v.yield or 1) * n * (ns.Once and ns.Once("home:deposit", rate) or rate()))
end

-- How many of `n` crafts the gold pays for (asksFor), one at least. (More
-- crafts never cost less: looked for by halves.)
local function paid(v, n, held, money)
	if n <= 1 or (asksFor(v, n, held) or math.huge) <= money then return n end
	local low, high = 1, n
	while high - low > 1 do
		local mid = math.floor((low + high) / 2)
		if (asksFor(v, mid, held) or math.huge) <= money then low = mid else high = mid end
	end
	return low
end

-- What a batch of a valued craft brings, beside what `held(item)` says there
-- is: a function of how many, at the prices the craft was valued at. What is
-- held goes into the first crafts and the next ones buy; and the more are
-- posted together, the more deposits are lost (Guard.lua G.SellThrough).
local function gains(v, held)
	local C, G = ns.CraftQueue, ns.Guard
	local yield, auction = num(v.yield), v.outlet == "auction"
	local vendor, neutral = num(G.VendorPrice(v.out)), G.Cut() > 0.05
	local each = (tonumber(v.revenue) or num(v.profit) + num(v.cost)) + (auction and num(v.depositLoss) or 0)
	local stock = {}
	local function have(i)
		if not stock[i] then stock[i] = num(held(i)) end
		return stock[i]
	end
	-- (With no material to make first, what C.Takes would say of each count
	-- is its share of a craft times the count: fifty are tried for each
	-- recipe.)
	local plain = {}
	for _, x in ipairs(v.reagents or {}) do
		if x.make then plain = nil break end
		plain[#plain + 1] = { per = num(x.n) / math.max(1, tonumber(v.crafts) or 1), have = have(x.i), held = num(x.heldUnit or x.unit), unit = num(x.unit) }
	end
	return function(n)
		local gain = each * n
		if auction then
			local units = math.max(1, math.floor(yield * n + 0.5))
			gain = math.max(gain - G.ExpectedDepositLoss(vendor, units, G.SellThrough(v.sold, units), neutral), vendor * yield * n)
		end
		for _, x in ipairs(plain or {}) do
			local need = x.per * n
			local own = x.have < need and x.have or need
			gain = gain - own * x.held - (need - own) * x.unit
		end
		if not plain then C.Takes(v, n, have, function(i, need, x)
			local own = math.min(have(i), need)
			gain = gain - own * num(x.heldUnit or x.unit) - (need - own) * num(x.unit)
		end) end
		return gain
	end
end

-- Of `n` crafts at once, the count that brings the most gold (`held`: as
-- above, all there is by default): one at least; of two that bring the same,
-- the smaller. (Each count is tried: with a product that comes one or two at
-- a time, or whose deposits weigh, the gain goes up and down and up again.)
function H.Pays(v, n, held)
	if n <= 1 or num(v.profit) <= 0 or not (ns.CraftQueue and ns.CraftQueue.Takes and ns.Guard) then return n end
	local gain = gains(v, held or ns.Sets and ns.Sets.Holdings and ns.Sets.Holdings() or function() return 0 end)
	local best, most = 1, gain(1)
	for k = 2, n do
		local g = gain(k)
		if g > most + 0.5 then best, most = k, g end
	end
	return best, most
end

-- The units of a product the character can count on selling in a day: a
-- tenth of what the house sells, or what it sells itself on a day it sells
-- any, when more (the app's rule, ns.DayRoom). Second value: true when it is
-- its own pace. nil when nothing says the sales.
function H.DayRoom(item, day)
	day = day or salesOf(item)
	if not day then return nil end
	local share = ns.RecipeItems and ns.RecipeItems.SHARE or 0.10
	local pace = ns.OwnPace and ns.OwnPace(item)
	local room = ns.DayRoom(day, share, pace)
	return room, room > day * share
end

-- The most crafts of a valued recipe to propose at once: H.CRAFT_MOST, or as
-- many as fill the day's room above beside the `have` units already made.
function H.Most(v, have)
	local room = H.DayRoom(v.out) or 0
	return math.min(H.CRAFT_CAP, math.max(H.CRAFT_MOST, math.floor((room - num(have)) / math.max(1, num(v.yield)))))
end

-- How many crafts of a valued recipe to make now (0: none), at most `most`,
-- the chance the product sells in time (nil: nothing says it) and the sales
-- a day. `mine(item)`: the units of it already made, on sale or in the bags.
-- `ready`: counted as if its cooldown were over.
local function countNow(v, have, most, slow)
	most = slow and 1 or most or H.Most(v, have)
	local yield = math.max(1, num(v.yield))
	if v.outlet == "merchant" then return most, 1 end
	if v.outlet == "disenchant" and v.offer then
		local n = math.max(1, math.min(most, math.floor(num(v.offer.cap) / yield)))
		return n, H.SaleChance(v.offer.day, n * yield)
	end
	local day = salesOf(v.out)
	local want = (day and math.max(day * H.CRAFT_DAY, (H.DayRoom(v.out, day))) or 1) - have
	if have > 0 and want < 1 then return 0 end
	local n = math.max(1, math.min(most, math.floor(want / yield + 0.5)))
	return n, (saleOf(v.out, n * yield, { have = have })), day
end
-- (For a product sold at auction the answer rests on its sales and on what
-- is made already: kept with the item's price, Guard.lua G.Kept, for each
-- recipe asks it three times over at each change of the bags.)
function H.CraftCount(v, mine, most, ready)
	local slow, running = H.Cooldown(v.spell)
	if running and not ready then return 0 end
	if v.outlet == "merchant" or v.outlet == "disenchant" then return countNow(v, 0, most, slow) end
	local have = mine and num(mine(v.out)) or 0
	local kept = not most and ns.Guard and ns.Guard.Kept and ns.Guard.Kept(v.out)
	if not kept then return countNow(v, have, most, slow) end
	local by, yield = kept.count, num(v.yield)
	if not by then
		by = {}
		kept.count = by
	end
	local e = by[yield]
	if not (e and e.have == have and e.slow == slow) then
		e = { have = have, slow = slow }
		e.n, e.sale, e.day = countNow(v, have, nil, slow)
		by[yield] = e
	end
	return e.n, e.sale, e.day
end

-- What the bags hold that a recipe of the character turns into more gold
-- than selling it as it is: kept for it, as many crafts as sell in
-- H.KEEP_DAYS (never more than the materials held make). Only recipes that
-- add at least H.KEEP_GAIN of what they cost, at a price that can be trusted.
-- (What the app's plan crafts keeps its materials by itself: its list of
-- what to sell leaves them out.)
-- { [itemID] = { n = units, name, out = the product, gain = a craft's } },
-- the recipe that gains most when several want it (Native.lua N.Spare). One
-- on a cooldown that is over within those days keeps the materials of one.
-- What Today or the guide says to make now keeps its own whatever it gains
-- and whoever buys it: never the craft on one page, its cloth for sale on
-- the other.
H.KEEP_DAYS, H.KEEP_GAIN = 2, 0.05
local function craftKeep()
	local out = {}
	local T = ns.Terminal
	local mine = H.Made()
	local plan = {}
	for _, l in ipairs(ns.AppData() and ns.Lists().crafts or {}) do plan[l.spell] = true end
	local said = {}
	for _, k in ipairs(T and T.OwnCrafts and T.OwnCrafts() or {}) do
		if not k.later and not k.doubt then said[k.spell] = num(k.n) end
	end
	for _, k in ipairs(ns.Session and ns.Session.Crafts and ns.Session.Crafts() or {}) do
		if k.kind == "profit" then said[k.spell] = math.max(said[k.spell] or 0, num(k.n)) end
	end
	local C, held = ns.CraftQueue, {}
	local function bags(id)
		if not held[id] then held[id] = num(C_Item and C_Item.GetItemCount and C_Item.GetItemCount(id, false)) end
		return held[id]
	end
	-- (How many of each material the recipes were weighed with, told a little
	-- late or not, ns.Memo's `slow`: what this list is good for, Native.lua
	-- N.Verdict.)
	out.had = C and C.Counted and C.Recipes and C.Counted(C.Recipes(true)) or {}
	for _, v in ipairs(T and T.Recipes and T.Recipes(nil, true) or {}) do
		local can, cost, gain = num(v.craftable), num(v.cost), num(v.profit)
		-- (With the materials it makes itself made of what the bags hold.)
		if v.looks and not plan[v.spell] then can = math.max(can, ns.CraftQueue.Allows(v, bags, H.CRAFT_CAP)) end
		if can > 0 and not plan[v.spell] and (said[v.spell] or v.outlet == "auction" and cost > 0 and gain >= cost * H.KEEP_GAIN and H.Sure(v) and H.Turn(v.spell)) then
			local slow, running, at = H.Cooldown(v.spell)
			local have = num(mine(v.out))
			local n = H.CraftCount(v, mine, nil, running and at - ns.Now() <= H.KEEP_DAYS * 86400)
			if not slow then n = math.max(n, math.floor(((H.DayRoom(v.out) or 0) * H.KEEP_DAYS - have) / math.max(1, num(v.yield)))) end
			n = math.min(math.max(n, said[v.spell] or 0), can)
			if n > 0 then
				ns.CraftQueue.Takes(v, n, bags, function(i, units)
					local e = out[i]
					if not e then
						e = { n = 0, name = ns.Plain(v.name or ""), out = v.out, gain = gain, all = 0 }
						out[i] = e
					end
					-- (`all`: what all those crafts make more than selling it.)
					e.n, e.all = e.n + math.ceil(units - 1e-9), e.all + gain * n
				end)
			end
		end
	end
	return out
end
-- Second value, for a material of the recipes known: how many the bags held
-- when that was worked out.
function H.CraftKeep(itemID)
	local all = ns.Memo and ns.Memo("home:keep", craftKeep, true) or craftKeep()
	return all[itemID], all.had[itemID]
end

-- The units of a product already made: the character's auctions of it and
-- what its bags hold.
function H.Made()
	local onSale = ns.Auctions and ns.Auctions.OnSale and ns.Auctions.OnSale() or {}
	return function(item)
		return num(onSale[item]) + num(C_Item and C_Item.GetItemCount and C_Item.GetItemCount(item, false))
	end
end

-- Where the prices a figure rests on come from, in a few words.
local function atPrices(item)
	local source = ns.PriceSource and ns.PriceSource(item)
	if source == "auctionator" then return ns.T("+%s a creazione ai prezzi di Auctionator", "+%s a craft at Auctionator's prices") end
	if source == "pack" then return ns.T("+%s a creazione ai prezzi soliti, non di oggi", "+%s a craft at the usual prices, not today's") end
	return ns.T("+%s a creazione ai prezzi della tua scansione", "+%s a craft at your scan's prices")
end

-- Whether a gain rests on what one seller asks, for one that would bring
-- more than it costs (a craft's cost; what a merchant pays, for goods held):
-- "dear", then the usual price, when `ask`, the price it is counted at, is
-- over H.SPIKE times what the item sold for in the starting prices (too old
-- after a week to count the gain at them: Guard.lua G.LevelPrice); "unpaid"
-- when nobody is known to have bought it at this house (History.lua
-- H.Bought), with too few on sale to say it sells (under the bargains'
-- least sales a day), or, for a craft, for H.MARKUP times its cost however
-- many are (one player can list ten; goods held, `held`, cost nothing: a
-- herb fetches a hundred times what a merchant pays). The app never makes a line that earns more than its
-- cost, or one at twice the usual price, the next move (doubt.rs `RETURN`,
-- `SPIKE`).
H.MARKUP, H.SPIKE = 10, 2
function H.Doubt(item, gain, cost, ask, day, held)
	local N3 = ns.History
	if not (N3 and N3.Bought and N3.Usual) or gain <= cost then return nil end
	local usual, from = N3.Usual(item)
	if from == "pack" and num(ask) > usual * H.SPIKE then return "dear", usual end
	if N3.Bought(item) then return nil end
	day = day or salesOf(item)
	return (num(day) < (N3.DEAL and N3.DEAL.sold or 5) or not held and gain > cost * H.MARKUP) and "unpaid" or nil
end

-- Why a price is to be checked (`usually`: what it sold for).
function H.DoubtText(usually)
	if usually then return string.format(ns.T("prezzo da controllare: di solito si vendeva a %s", "a price to check: it usually sold at %s"), ns.Coins(usually)) end
	return ns.T("prezzo da controllare: non risulta che qualcuno lo compri", "a price to check: nobody is known to have bought it")
end

-- Whether a valued recipe earns something to count on: not at today's price
-- only, nor at one to check (H.Doubt; the second value, with what it usually
-- sold for).
function H.Sure(v)
	if num(v.profit) <= 0 then return false end
	local doubt, usually
	if v.outlet == "auction" then doubt, usually = H.Doubt(v.out, v.profit, num(v.cost), v.counted or v.usual or v.ask, v.sold) end
	return not v.onlyToday and not doubt, doubt, usually
end

-- The gold and the materials (`held(item)`) left beside the crafts of the
-- app's plan still to make, { [spell] = how many }. The gold is what there
-- is to spend, the reserve left out, as for the shopping list (Sets.lua
-- S.Budget): one proposed that the list then does not pay goes nowhere.
local function beside(plan)
	local C = ns.CraftQueue
	local money = ns.Sets and ns.Sets.Budget and ns.Sets.Budget() or (GetMoney and GetMoney()) or 0
	local held = ns.Sets and ns.Sets.Holdings and ns.Sets.Holdings() or function(id) return C_Item and C_Item.GetItemCount and C_Item.GetItemCount(id, true) or 0 end
	if not plan then return money, held end
	local taken, list = {}, {}
	for spell in pairs(plan) do list[#list + 1] = { spell = spell } end
	local values = C.Valued and C.Valued(list) or {}
	for spell, left in pairs(plan) do
		local v = values[spell]
		if v and left > 0 then
			money = money - (asksFor(v, left, held) or 0)
			C.Takes(v, left, held, function(i, units) taken[i] = (taken[i] or 0) + units end)
		end
	end
	return math.max(0, money), function(id) return math.max(0, num(held(id)) - (taken[id] or 0)) end
end

-- Of the recipes that share one cooldown (Planner.lua P.SHARED), the one to
-- make, as making one leaves the others for later: the app's plan's, else
-- the one that earns the most for each day the cooldown takes (the app's
-- rule, planner.rs), of those the gold pays, at a price to count on, that
-- are not made or on sale already; one already followed on screen stays the
-- one. { [group] = spell }.
local function pickShared(plan, money, held)
	local shared, T = ns.Planner and ns.Planner.SHARED or {}, ns.Terminal
	local out, best, mine = {}, {}, H.Made()
	local fixed, F = {}, ns.Follow
	local kind, f = nil, nil
	if F and F.Get then kind, f = F.Get() end
	for _, x in ipairs(kind == "craft" and type(f.r) == "table" and f.r or {}) do
		local g = shared[x.s]
		if g and num(F.Left(x.s)) > 0 then out[g], fixed[g] = x.s, true end
	end
	for spell in pairs(plan or {}) do if shared[spell] then out[shared[spell]], fixed[shared[spell]] = spell, true end end
	for _, v in ipairs(T and T.Recipes and T.Recipes(nil, true) or {}) do
		local g = shared[v.spell]
		if g and not fixed[g] then
			local n, sale = H.CraftCount(v, mine, nil, true)
			local one = n > 0 and asksFor(v, 1, held)
			if one then
				local class = (H.Sure(v) and 0 or 2) + (one > money and 1 or 0)
				local worth = num(v.profit) * (sale or H.UNKNOWN_SALE) / H.CooldownDays(v.spell)
				local b = best[g]
				if not b or class < b.class or class == b.class and (worth > b.worth or worth == b.worth and v.spell < out[g]) then
					best[g], out[g] = { class = class, worth = worth }, v.spell
				end
			end
		end
	end
	return out
end

-- Whether a recipe's cooldown is its own, or it is the one to make of those
-- that share it. Second value: the one to make instead.
function H.Turn(spell)
	local g = ns.Planner and ns.Planner.SHARED and ns.Planner.SHARED[spell]
	if not g then return true end
	local function work()
		local plan = H.PlanLeft()
		return pickShared(plan, beside(plan))
	end
	local pick = (ns.Memo and ns.Memo("home:shared", work) or work())[g]
	if pick == nil or pick == spell then return true end
	return false, pick
end

-- How many of a valued recipe to make now, the same number wherever it is
-- said (Today, All recipes, the sheet to copy): the app's plan's when it has
-- some, else H.CraftCount's as far as the gold goes for the materials still
-- to buy, and of those the count that brings the most (H.Pays), one at least
-- when it says any.
function H.ToMake(v, mine)
	local function work()
		local plan = H.PlanLeft()
		local money, held = beside(plan)
		return { plan = plan or {}, money = money, held = held }
	end
	local b = ns.Memo and ns.Memo("home:beside", work) or work()
	if b.plan[v.spell] then return b.plan[v.spell] end
	return (H.Pays(v, paid(v, (H.CraftCount(v, mine)), b.held, b.money), b.held))
end

-- `plan`: the crafts of the app's plan still to make (H.PlanLeft): listed
-- already, the materials and the gold they take are theirs.
function H.OwnCrafts(out, plan)
	local C, T = ns.CraftQueue, ns.Terminal
	local money, held = beside(plan)
	local mine = H.Made()
	local now, dear = {}, {}
	local shared = ns.Planner and ns.Planner.SHARED or {}
	local pick = pickShared(plan, money, held)
	for _, v in ipairs(T and T.Recipes and T.Recipes(nil, true) or {}) do
		local n, sale, day = 0, nil, nil
		-- (Of those that share a cooldown, the one to make alone.)
		local g = shared[v.spell]
		if not (plan and plan[v.spell]) and (not g or pick[g] == v.spell) then n, sale, day = H.CraftCount(v, mine) end
		local one = n > 0 and asksFor(v, 1, held)
		if one and not nobodySells(v, held) then
			local most = n
			if one > money then n = 1 end
			-- (Nor those one of whose reagents runs out and has no price:
			-- what is held may cover one craft and not the next.)
			local pay, batch = H.Pays(v, paid(v, n, held, money), held)
			n = pay
			if n < most then n, sale, day = H.CraftCount(v, mine, n) end
			local gain = n > 1 and batch or num(v.profit)
			-- A price nobody is known to have paid: gold to check, not to
			-- count on.
			local doubt, usually
			if v.outlet == "auction" then doubt, usually = H.Doubt(v.out, gain, num(v.cost) * n, v.counted or v.usual or v.ask, day) end
			local e = { v = v, n = n, sale = sale, day = day, worth = gain * (sale or H.UNKNOWN_SALE), doubt = doubt, usually = usually }
			if one > money then
				e.asks, e.later = one, roundUp(ns.Sets and ns.Sets.Asks and ns.Sets.Asks(one) or one)
				dear[#dear + 1] = e
			elseif gain > 0 then
				now[#now + 1] = e
			end
		end
	end
	table.sort(now, function(a, b)
		-- (Those that pay at today's price only, or at one to check, come
		-- last.)
		local x, y = (a.v.onlyToday or a.doubt) and true or false, (b.v.onlyToday or b.doubt) and true or false
		if x ~= y then return y end
		if a.worth ~= b.worth then return a.worth > b.worth end
		return tostring(a.v.name) < tostring(b.v.name)
	end)
	while #now > H.CRAFTS do table.remove(now) end
	local aim
	local floor = now[1] and not now[1].doubt and now[1].worth or H.MIN_GOLD
	for _, e in ipairs(dear) do
		if e.worth > floor and not e.v.onlyToday and not e.doubt and (not aim or e.asks < aim.asks or (e.asks == aim.asks and e.worth > aim.worth)) then aim = e end
	end
	now[#now + 1] = aim
	local memo = { held = held }
	for _, e in ipairs(now) do
		local v, n = e.v, e.n
		-- The batch by the one valuation of a craft.
		local w = n > 1 and C.Value and C.Value(v.spell, memo, n) or v
		if not (w and tonumber(w.profit)) then w = v end
		-- (Said to pay: weighed again when a search moves a price of it.)
		if ns.Caution and not e.later then ns.Caution.Say(v.spell, v, nil, n) end
		local gold = w == v and num(v.profit) * n or w.profit
		local plain, other = toBuy(v, n, held)
		local cost = (other and other <= money) and other or plain
		local sch = ns.db.schematics and ns.db.schematics[v.spell]
		local legs = {}
		if cost > 0 then legs[1] = { at = "auction", work = A.buy } end
		legs[#legs + 1] = { at = "craft", work = A.craft + A.craftEach * n }
		legs[#legs + 1] = v.outlet == "merchant" and { at = "merchant", work = A.merchantSell } or { at = "auction", work = A.post }
		local name = ns.Plain(v.name or "")
		-- (One that pays at today's price only says so in place of the gain.)
		local why = { w.onlyToday and ns.Guard.OnlyToday(w.usual) or e.doubt and H.DoubtText(e.usually) or string.format(atPrices(v.out), ns.Coins(math.floor(gold / n + 0.5))) }
		why[#why + 1] = cost > 0 and string.format(ns.T("materiali da comprare: %s", "materials to buy: %s"), ns.Coins(cost)) or ns.T("materiali pronti", "materials ready")
		if e.day and e.day >= 0.5 and v.outlet ~= "merchant" and not e.doubt then
			why[#why + 1] = string.format(ns.T("se ne vendono circa %s al giorno", "about %s sell a day"), ns.Count and (ns.Count(e.day)) or tostring(math.floor(e.day + 0.5)))
			local pace = ns.OwnPace and ns.OwnPace(v.out)
			if pace and pace >= 1 then why[#why + 1] = string.format(ns.T("tu di solito %s", "you usually %s"), (ns.Count(math.min(pace, e.day)))) end
			-- (Who buys it: Quests.lua.)
			why[#why + 1] = ns.QuestGoods and ns.QuestGoods.Why(v.out) or nil
		end
		out[#out + 1] = {
			kind = "craft", key = "recipe:" .. tostring(v.spell or name),
			what = e.later and string.format(ns.T("Crea %d %s, quando avrai %s", "Craft %d %s, when you have %s"), n, name, ns.Coins(e.later))
				or string.format(ns.T("Crea %d %s", "Craft %d %s"), n, name),
			where = sch and sch.prof and professionLabel(sch.prof) or ns.T("professione", "profession"),
			why = table.concat(why, " · "),
			gold = gold, sale = e.sale, legs = legs, item = v.out, click = toRecipe(v.spell, n),
			spell = v.spell, prof = sch and sch.prof, cost = cost, n = n, later = e.later, doubt = e.doubt,
			change = v.outlet == "auction" and ns.Why and ns.Why.Change(nil, ns.Why.Even(w.ask or v.ask, gold, (v.yield or 1) * n, ns.Guard.Cut())) or nil,
		}
	end
end

-- Those rows now, beside what is left of the app's plan, kept (ns.Memo):
-- the list of opportunities, Today and what the bags keep for a craft read
-- the same. Shared: who changes a row changes a copy (gather, below).
local function ownNow()
	local out = {}
	H.OwnCrafts(out, H.PlanLeft())
	return out
end
function H.OwnNow()
	return ns.Memo and ns.Memo("home:own", ownNow) or ownNow()
end

-- The vendor flips a fresh scan of this house found: one row for them all,
-- the merchant's price being sure.
local function flips(out)
	local V = ns.Vendor
	if not (V and V.FreshCount) then return end
	local n, profit = V.FreshCount()
	if n <= 0 or profit <= 0 then return end
	local age = V.Age and V.Age() or 0
	out[#out + 1] = {
		kind = "vendor", key = "vendor",
		what = string.format(ns.T("Sotto il prezzo del mercante: %d da comprare", "Under merchant price: %d to buy"), n),
		where = ns.T("dalla casa d'aste al mercante", "from the auction house to a merchant"),
		why = age < 60 and ns.T("dalla scansione appena fatta", "from the scan just done")
			or string.format(ns.T("dalla scansione di %s fa", "from the scan %s ago"), ns.News.Age(ns.Now() - age)),
		gold = profit, sale = 1,
		legs = { { at = "auction", work = A.buy + A.buyEach * (n - 1) }, { at = "merchant", work = A.merchantSell } },
		click = function() V.Open(nil) end,
	}
end

-- What a merchant sells for less than the auction house nets (Resale.lua).
local function resales(out)
	local R = ns.Resale
	for _, o in ipairs(R and R.List and R.List(5) or {}) do
		local n = math.max(1, num(o.n))
		-- As many as the gold pays for (R.List); none yet: last in the list,
		-- with the gold it asks.
		local later = o.short and roundUp(o.asks) or nil
		local spot = type(o.place) == "table" and o.place or nil
		local why = {}
		if tonumber(o.lim) then why[#why + 1] = string.format(ns.T("il mercante ne ha %d", "the merchant has %d"), o.lim) end
		if num(o.sold) > 0 then why[#why + 1] = string.format(ns.T("se ne vendono circa %s al giorno", "about %s sell a day"), o.sold >= 1 and tostring(math.floor(o.sold + 0.5)) or string.format("%.1f", o.sold)) end
		out[#out + 1] = {
			kind = "resale", key = "resale:" .. tostring(o.i),
			what = later and string.format(ns.T("%d× %s: dal mercante all'asta, quando avrai %s", "%d× %s: merchant to auction, when you have %s"), n, ns.Plain(o.name or name(o.i)), ns.Coins(later))
				or string.format(ns.T("%d× %s: dal mercante all'asta", "%d× %s: merchant to auction"), n, ns.Plain(o.name or name(o.i))),
			where = (R.Who and R.Who(o)) or ns.T("un mercante", "a merchant"),
			why = #why > 0 and table.concat(why, " · ") or ns.T("costa meno di quanto rende all'asta", "costs less than it nets at auction"),
			gold = num(o.profit) * n, sale = (saleOf(o.i, n, { day = o.sold, price = o.sell })),
			legs = { { at = "merchant", spot = spot, work = A.merchantBuy, travel = num(o.way) > 0 and o.way or nil }, { at = "auction", work = A.post } },
			item = o.i, spot = spot, cost = tonumber(o.buy) and o.buy * n or nil, later = later, n = n,
			-- (For the goal's days ahead, with more gold: how many the house
			-- takes a day, and what the merchant asks for one purchase.)
			most = math.max(1, num(o.most or o.n)), lot = tonumber(o.lot),
			click = function()
				if spot and ns.Places and ns.Places.Go then ns.Places.Go(spot) elseif ns.Terminal then ns.Terminal.ShowItem(o.i) end
			end,
		}
	end
end

-- The bargains (the app's, or the addon's own from its scans) and the
-- trades between this house and the other one.
local HOUSES = { alliance = { "Alleanza", "Alliance" }, horde = { "Orda", "Horde" }, neutral = { "Blackwater", "Blackwater" } }
local function house(h)
	local n = HOUSES[h]
	return n and ns.T(n[1], n[2]) or tostring(h)
end

local function bargains(out)
	local T = ns.Terminal
	if not (T and T.Deals) then return end
	local deals, cut, own = T.Deals()
	-- As many of each as the list over the auction house's search asks (the
	-- gold less the reserve, less what was bought); none it does not ask.
	local asks, carried = {}, {}
	if ns.Queue and ns.Queue.DealAsks then asks, carried = ns.Queue.DealAsks() end
	for _, l in ipairs(deals) do
		local n, max = asks[l.i] and num(asks[l.i].ask) or num(l.n), num(l.max)
		if n > 0 then
			local legs = { { at = "auction", work = A.buy } }
			local why, sale
			if l.de then
				legs[2] = { at = "bags", work = A.disenchantEach * n }
				why = ns.T("da disincantare: in media rende di più", "to disenchant: it gives more on average")
			elseif l.vendor then
				legs[2] = { at = "merchant", work = A.merchantSell }
				why, sale = ns.T("un mercante lo paga di più", "a merchant pays more"), 1
			else
				legs[2] = { at = "auction", work = A.post }
				local s
				sale, s = saleOf(l.i, n, { day = l.sold, price = l.sell, mine = n })
				sale = sale and math.min(sale, H.BARGAIN)
				why = s and string.format(ns.T("sotto il solito · se ne vendono circa %d al giorno", "under the usual · about %d sell a day"), math.floor(s + 0.5))
					or ns.T("sotto il prezzo solito", "under the usual price")
			end
			-- (Bargains go: one seen hours ago counts for the chance it is
			-- still there. Spots.lua.)
			local there, seen
			if ns.Spots then there, seen = ns.Spots.Chance(l), ns.Spots.ChanceText(l) end
			if seen then why = why .. " · " .. seen:gsub("%.$", "") end
			local crowd, few
			if ns.Why then crowd, few = ns.Why.Risk(l) end
			if few then why = why .. " · " .. few end
			out[#out + 1] = {
				kind = "deal", key = "deal:" .. tostring(l.i),
				what = string.format(ns.T("%d× %s: occasione", "%d× %s: bargain"), n, ns.Plain(l.name or name(l.i))),
				where = string.format(ns.T("casa d'aste · fino a %s l'uno", "auction house · up to %s each"), ns.Coins(max)),
				why = own and (why .. ns.T(" · dalle tue scansioni", " · from your scans")) or why,
				gold = ns.Queue.DealProfit(l, n, cut), sale = sale, conf = there, legs = legs, item = l.i, click = showItem(l.i, l.name), cost = max * n, de = l.de or nil,
				n = n, max = max, crowd = crowd, proof = ns.Proof and ns.Proof.Text(l) or nil,
				-- (Bought at the most it is worth, resold where it breaks even.)
				change = ns.Why and not l.de and not l.vendor and max > 0 and ns.Why.Change(max, ns.EvenPrice(max, ns.Guard.Cut())) or nil,
			}
		end
	end
	-- (Read on its own: `a and f()` would keep only f's first value.)
	local carry, ownCarry
	if T.Carry then carry, ownCarry = T.Carry() end
	local at = ns.Scan and ns.Scan.Market and tostring(ns.Scan.Market()):match("(%a+)$")
	for _, l in ipairs(carry or {}) do
		local all, days = num(l.n), tonumber(l.d)
		-- (Bought at the house the player is at: as many as the list there asks.)
		local n = l.at == at and math.min(all, carried[l.i] or 0) or all
		if n > 0 then
			local conf
			if ownCarry and tonumber(l.age) then conf = clamp(1 - l.age / (2 * 86400), 0.5, 1) end
			out[#out + 1] = {
				kind = "carry", key = "carry:" .. tostring(l.i),
				what = string.format(ns.T("%d× %s: da portare", "%d× %s: to carry"), n, ns.Plain(l.name or name(l.i))),
				where = string.format(ns.T("%s, poi %s", "%s, then %s"), house(l.at), house(l.to)),
				why = days and string.format(ns.T("si vende in circa %d giorni", "sells in about %d days"), math.max(1, math.floor(days + 0.5))) or ns.T("tra le case d'asta", "between the auction houses"),
				gold = num(l.p) * n / all, conf = conf,
				-- (The app's days are at the player's share of the sales.)
				sale = ownCarry and tonumber(l.sold) and H.SaleChance(l.sold, n, { ahead = l.ahead }) or days and H.Enough(H.HORIZON / math.max(days, 0.01)) or nil,
				legs = { { at = "auction", work = A.buy }, { at = "house", work = A.post } },
				item = l.i, click = showItem(l.i, l.name), cost = tonumber(l.max) and l.max * n or nil,
				n = n, max = tonumber(l.max),
			}
		end
	end
end

-- The next stretch of each profession's path the bags (or a purchase) can
-- make: what it costs or earns, for the skill it gives.
local function paths(out)
	local C = ns.CraftQueue
	local c = ns.Char and ns.Char()
	if not (C and C.PathStep and type(c) == "table") then return end
	for _, p in ipairs(type(c.professions) == "table" and c.professions or {}) do
		local step = C.PathStep(p.name, num(p.rank), num(p.max))
		local row = step and step.row
		local n = step and (step.crafts or step.n) or 0
		-- (A row that makes the same thing, as many or more, levels too: one
		-- row for both, as the guide has one step.)
		local twin
		for _, o in ipairs(step and step.spell and n > 0 and out or {}) do
			if o.kind == "craft" and o.spell == step.spell and not o.later and not o.doubt and num(o.n or o.left) >= n then twin = o end
		end
		if twin and step.known and type(row) == "table" and row.kind == "c" then
			if num(row.to) > num(row.from) then
				twin.why = string.format(ns.T("%s · fa salire da %d a %d", "%s · also levels you %d to %d"), twin.why, num(row.from), num(row.to))
			end
		elseif step and step.spell and step.known and type(row) == "table" and row.kind == "c" and n > 0 then
			local legs = {}
			if num(step.ready) < n then legs[#legs + 1] = { at = "auction", work = A.buy } end
			legs[#legs + 1] = { at = "craft", work = A.craft + A.craftEach * n }
			local make = string.format(ns.T("Crea %d %s (per salire)", "Craft %d %s (to level)"), n, ns.Plain(step.name or ""))
			local from, to, net = num(row.from), num(row.to), num(row.net)
			local what, where, why = make, professionLabel(p.name), string.format(ns.T("da %d a %d", "%d to %d"), from, to)
			-- What costs gold says how much in all, and what for; a price it
			-- lacks is said by name in place of a cost that would leave it out.
			local lacks = row.np and ns.Leveling.LacksText({ row }) or nil
			if net > 0 and not lacks then what, where, why = H.PathTitle(where, from, to, net), make, nil end
			if to > from then
				why = (why and (why .. " · ") or "") .. (lacks or net <= 0 and ns.T("si ripaga", "it pays for itself")
					or string.format(ns.T("circa %s a punto", "about %s a point"), ns.Coins(math.floor(net / (to - from) + 0.5))))
			end
			-- Not one of them in the bags, and the gold does not pay one: said,
			-- and after what can be done now.
			local cap = num(step.ready) < 1 and ns.Leveling.Capital(row, step.path) or nil
			local short = cap and cap.short and num(cap.missing) > 0 and cap.missing or nil
			if short then why = string.format(ns.T("ti mancano %s per iniziare", "%s short to start"), ns.Coins(short)) .. ((why and why ~= "") and (" · " .. why) or "") end
			out[#out + 1] = {
				kind = "path", key = "path:" .. tostring(p.name), what = what, where = where, why = why or "",
				gold = -num(row.net), sale = 1, legs = legs, click = toRecipe(step.spell), spell = step.spell, prof = p.name, later = short and num(cap.to_have) or nil,
			}
		end
	end
end

-- A merchant's goods in limited supply due back within the hour (their
-- restocks seen on the player's visits: Merchant.lua), worth reselling.
local function restocks(out, seen)
	local db = ns.db
	local R = ns.Resale
	if not (db and type(db.stock) == "table" and ns.StockEstimate and R and R.Value) then return end
	local now = ns.Now()
	for key in pairs(db.stock) do
		local npc, item = tostring(key):match("^(.-):(%d+)$")
		item = tonumber(item)
		local e = npc and item and ns.StockEstimate(npc, item)
		if e and e.next and e.next - now <= 3600 and not seen["resale:" .. item] then
			local m = type(db.merchants) == "table" and db.merchants[tonumber(npc) or npc]
			local entry
			for _, it in ipairs(type(m) == "table" and type(m.items) == "table" and m.items or {}) do
				if it.i == item and tonumber(it.p) then entry = it end
			end
			-- The most the merchant was seen holding: what comes back.
			local most = math.max(1, num(e.most))
			local v = entry and R.Value(item, entry.p, entry.n, most)
			if v and num(v.profit) > 0 then
				local spot = type(db.places) == "table" and db.places["npc:" .. tostring(npc)] or nil
				local wait = math.max(0, (e.next - now) / 60)
				out[#out + 1] = {
					kind = "restock", key = "restock:" .. tostring(key),
					what = string.format(ns.T("%d× %s: torna dal mercante", "%d× %s: back at the merchant"), v.n, name(item)),
					where = ns.Plain(type(m) == "table" and m.name or ns.T("un mercante", "a merchant")),
					why = wait >= 1 and string.format(ns.T("di nuovo tra circa %d min", "back in about %d min"), math.floor(wait + 0.5))
						or ns.T("dovrebbe essere di nuovo disponibile", "should be back now"),
					gold = v.profit * v.n, sale = (saleOf(item, v.n, { day = v.sold, price = v.sell })), conf = (num(e.measured) >= 2 or num(e.seen) >= 3) and 0.9 or 0.7,
					legs = { { at = "merchant", spot = type(spot) == "table" and spot or nil, work = A.merchantBuy, wait = wait }, { at = "auction", work = A.post } },
					item = item, click = showItem(item), spot = type(spot) == "table" and spot or nil, cost = tonumber(v.buy) and v.buy * v.n or nil,
				}
			end
		end
	end
end

-- What the bags hold to post (NativeAuction.lua A.Posts, without the app:
-- its plan's sales are the guide's): one row, the gold it nets, counted by
-- the chance each sells in time.
H.POST_LEGS = function(lines, bank)
	local legs = { { at = "auction", work = A.post + A.buyEach * math.max(0, num(lines) - 1) } }
	if bank then table.insert(legs, 1, { at = "bank", work = 0 }) end
	return legs
end
local function posts(out)
	local N2 = ns.NativeAuction
	if ns.AppData() or not (N2 and N2.Posts) then return end
	-- (What the gold pays the deposits of; none yet: last in the list, with
	-- the gold the first asks.)
	local all = N2.Posts()
	local list, short = N2.PostsPaid()
	if short then list = all end
	local gold, sure = 0, 0
	for _, e in ipairs(list) do
		local sale = saleOf(e.i, e.need, { price = e.market and e.normal, held = e.market }) or H.UNKNOWN_SALE
		gold, sure = gold + num(e.net), sure + num(e.net) * sale
	end
	if gold <= 0 then return end
	local why
	if #list == 1 then
		local day = salesOf(list[1].i)
		why = string.format(ns.T("dalle tue borse, a %s l'uno", "from your bags, at %s each"), ns.Coins(list[1].normal)) .. " · "
			.. (day and day > 0 and string.format(ns.T("se ne vendono circa %s al giorno", "about %s sell a day"), day >= 1 and tostring(math.floor(day + 0.5)) or string.format("%.1f", day))
			or ns.T("vendite al giorno non note", "sales a day unknown"))
	else
		local names = {}
		for k = 1, math.min(3, #list) do names[k] = ns.Plain(list[k].name or name(list[k].i)) end
		why = table.concat(names, ", ") .. (#list > 3 and "…" or "")
	end
	out[#out + 1] = {
		kind = "sell", key = "sell:bags", what = ns.Session.PostWords(#list, list[1], short), where = ns.T("casa d'aste", "auction house"),
		why = short and ns.Session.DepositWords() or why, later = short and roundUp(short) or nil,
		gold = gold, sale = sure / gold, legs = H.POST_LEGS(#list), first = list[1].i, item = #list == 1 and list[1].i or nil, click = toTab("sell"),
	}
end

-- What the bags hold for a merchant (Terminal.lua T.Junk): the first gold
-- of a new character. One row for all of it; on old prices the grey items
-- alone, whose price no scan says.
local function junk(out)
	local T2, S = ns.Terminal, ns.Session
	local j = T2 and T2.Junk and T2.Junk(S and S.OldPrices and S.OldPrices() ~= nil)
	if not j then return end
	local here = S and S.at == "merchant"
	local spot = not here and anyMerchant() or nil
	out[#out + 1] = {
		kind = "junk", key = "junk", what = T2.JunkWords(j), spot = spot, where = spot and spot.n and ns.Places and ns.Places.Describe and ns.Places.Describe(spot) or ns.T("un mercante", "a merchant"),
		why = table.concat(j.names, ", ", 1, math.min(3, j.kinds)) .. (j.kinds > 3 and "…" or ""),
		gold = j.value, sale = 1, legs = { { at = "merchant", work = A.merchantSell, spot = spot } }, click = toTab("sell"),
	}
end

-- A farm spot's words: what a kill (an opening, a cast) is worth, the
-- player's pace an hour (the same words as /ac farm, World.lua).
local EACH = { c = { "a uccisione", "a kill" }, o = { "a raccolta", "a node" }, f = { "a lancio", "a cast" } }
local AN_HOUR = { c = { "%d uccisioni l'ora", "%d kills an hour" }, o = { "%d raccolte l'ora", "%d nodes an hour" }, f = { "%d lanci l'ora", "%d casts an hour" } }
local ONE_AN_HOUR = { c = { "1 uccisione l'ora", "1 kill an hour" }, o = { "1 raccolta l'ora", "1 node an hour" }, f = { "1 lancio l'ora", "1 cast an hour" } }

-- The farm spots of the character's level, this zone's and the nearby
-- ones' (World.lua W.FarmSpots: what a kill, an opening or a cast is worth
-- at this house's prices), where the player's own pace was measured
-- (Sessions.lua): the gold H.FARM_MINUTES of farming there make at that
-- pace (W.SpotHour), sure as a merchant's price is (a kill's worth counts
-- only what the market takes a day: past that, what a merchant pays). A
-- spot without a measured pace has no figure: it goes to `extra`, after
-- the ranked rows, saying so; no kill rate is ever guessed here. Where the
-- spot says its own gold an hour (`hour`), it ranks with that: measured
-- there, measured by the player elsewhere, or a typical pace, trusted less
-- each and said in words, with the minutes to get there. Without the world
-- catalogue loaded (H.WantWorld), no farm row.
H.FARM_TRUST = { here = 1, yours = 0.8, typical = 0.5 }

-- What to do at a farm spot, in words: «Farma Mosshide Gnoll», «Raccogli
-- Peacebloom», «Pesca a Westfall».
function H.FarmWords(key, zone)
	local W, kind = ns.World, tostring(key):sub(1, 1)
	local label = W and W.SourceText and W.SourceText(key, true) or "?"
	if kind == "f" then return string.format(ns.T("Pesca a %s", "Fish in %s"), zone or label) end
	if kind == "o" then return string.format(ns.T("Raccogli %s", "Gather %s"), label) end
	return string.format(ns.T("Farma %s", "Farm %s"), label)
end

local function farms(out, extra)
	local W = ns.World
	if not (W and W.Loaded and W.Loaded() and W.FarmSpots) then return end
	local level = (UnitLevel and UnitLevel("player")) or 1
	for _, spot in ipairs(W.FarmSpots(level) or {}) do
		local kind = spot.key:sub(1, 1)
		local own = W.OwnPace and W.OwnPace(spot.key)
		local hour = tonumber(spot.hour) or (W.SpotHour and W.SpotHour(own, spot.v)) or nil
		local basis = tonumber(spot.hour) and spot.basis or nil
		local place = spot.place
		local zone = spot.zone or (W.ZoneName and W.ZoneName(spot.map))
		local what = H.FarmWords(spot.key, zone)
		local each = EACH[kind] or EACH.c
		local worth = string.format(ns.T("circa %s %s", "about %s %s"), ns.Coins(spot.v.per_kill), ns.T(each[1], each[2]))
		-- (For the player's own results, Learn.lua: a herb, a vein or a
		-- fishing spot is gathering, a creature farming.)
		local o = {
			kind = "farm", strategy = kind == "c" and "farm" or "gather", key = "farm:" .. spot.key, spot = place, farm = spot.key,
			perKill = spot.v.per_kill, sessions = own and (basis == nil or basis == "here") and own.k or nil,
			what = what, where = zone and string.format("%s %.1f, %.1f", zone, num(spot.x) / 10, num(spot.y) / 10) or "",
			click = function() if place then H.GoFarm(place, what, spot.key) end end,
		}
		if hour and hour > 0 then
			if own and own.pace and (basis == nil or basis == "here") then
				local pace = math.floor(own.pace + 0.5)
				local words = (pace == 1 and ONE_AN_HOUR or AN_HOUR)[kind] or AN_HOUR.c
				o.why = string.format(ns.T("il tuo ritmo: %s · %s", "your pace: %s · %s"), string.format(ns.T(words[1], words[2]), pace), worth)
			elseif basis == "typical" then
				-- (Its gold an hour is said as the range it is, H.RateWords:
				-- whole. H.FARM_TRUST's half only ranks it in the list, so
				-- the words speak of the pace, never of a half.)
				local low, high = tonumber(spot.low), tonumber(spot.high)
				if low and high and high > low then o.low, o.high = low, high end
				o.why = string.format(ns.T("%s · ritmo tipico, finché non lo provi", "%s · typical pace, until you try it"), worth)
			else
				o.why = string.format(ns.T("al tuo ritmo in altri posti · %s", "at your pace on other spots · %s"), worth)
			end
			o.gold, o.sale, o.hour, o.conf = hour * H.FARM_MINUTES / 60, 1, hour, H.FARM_TRUST[basis or "here"]
			o.legs = { { at = "farm", spot = place, work = H.FARM_MINUTES, travel = tonumber(spot.travel) } }
			out[#out + 1] = o
		else
			o.why = string.format(ns.T("%s · farma qui 10 minuti e ti dico quanto rende", "%s · farm here 10 minutes and I'll tell you what it pays"), worth)
			extra[#extra + 1] = o
		end
	end
end

-- The enchanting requests this character can fulfil now (Services.lua),
-- for an enchanter: what one brings is the player's own fee for that
-- enchant, else the median of their own tips (from three services);
-- whether the customer takes it nothing says: one in two. A request with
-- neither has no figure and goes to `extra`, saying so.
local function services(out, extra)
	local S = ns.Services
	if not (S and S.Enchanter and S.Enchanter() and S.ToFulfil) then return end
	local median = S.TipMedian and S.TipMedian()
	if median and median <= 0 then median = nil end
	for _, r in ipairs(S.ToFulfil()) do
		local text = S.AlertText and S.AlertText(r)
		if text then
			local fee = S.Fee and S.Fee(r.spell)
			local o = {
				kind = "service", key = "service:" .. tostring(r.who) .. ":" .. tostring(r.spell), what = text, row = r,
				where = ns.T("richiesta di incantamento", "enchanting request"),
				click = function() if ns.Terminal then ns.Terminal.ShowTab("services") end end,
			}
			if fee or median then
				o.gold = fee or median
				o.legs = { { at = "bags", work = A.service } }
				o.why = fee and string.format(ns.T("la tua tariffa: %s", "your fee: %s"), ns.Coins(fee))
					or string.format(ns.T("la tua mancia mediana: %s", "your median tip: %s"), ns.Coins(median))
				out[#out + 1] = o
			else
				o.why = ns.T("nessuna cifra: imposta la tua tariffa, o dopo 3 servizi la mancia mediana", "no figure: set your fee, or after 3 services the median tip")
				extra[#extra + 1] = o
			end
		end
	end
end

-- The orders this character accepted and has to make (Orders.lua).
local function orders(out, extra)
	for _, o in ipairs(ns.Orders and ns.Orders.Rows and ns.Orders.Rows(A) or {}) do
		-- (No rate for one that waits for the buyer's materials.)
		local list = o.gold and not o.waits and out or extra
		list[#list + 1] = o
	end
end

-- (Not the paths: they read the crafts' rows, and say on one that it levels
-- too. gather calls them.)
local SOURCES = { crafts, flips, resales, bargains, posts, junk, farms, services, orders }
-- (Each in a word, for the measures: Perf.lua.)
local WORDS = { "crafts", "flips", "resales", "bargains", "posts", "grey items", "farms", "services", "orders", }
-- The rows of one source, kept apart (ns.Memo), so that they are worked out
-- one source a frame (H.Ready): { rows, rows with no figure yet }.
local function rowsOf(k)
	return ns.Memo("home:source:" .. k, function()
		local out, extra = {}, {}
		ns.Safe(SOURCES[k], out, extra)
		return { out, extra }
	end)
end
local function copied(rows, to)
	for _, o in ipairs(rows) do
		local copy = {}
		for key, v in pairs(o) do copy[key] = v end
		to[#to + 1] = copy
	end
end
-- What does not rest on the auction house's prices of today.
local FRESH = { farm = true, service = true, path = true, junk = true, order = true }

-- The requests changed (Services.lua): the list is worked out again when
-- their number did (the memo's stamp does not follow the chat).
local requests = 0
if ns.Services and ns.Services.OnChange then
	ns.Services.OnChange(function()
		local S = ns.Services
		local n = (S.Enchanter and S.Enchanter() and S.ToFulfil) and #S.ToFulfil() or 0
		if n ~= requests then
			requests = n
			ns.Touch()
		end
	end)
end

-- Every source's rows, once per stamp (Core.lua's ns.Memo: the terminal
-- and the bar draw often): { ranked (H.Rank), extra (no figure yet) }.
local function gather()
	return ns.Memo("home.opportunities", function()
		local out, extra, seen = {}, {}, {}
		-- (Copies: some are changed below.)
		for k = 1, #SOURCES do
			local rows = rowsOf(k)
			copied(rows[1], out)
			copied(rows[2], extra)
		end
		ns.Safe(paths, out)
		for _, o in ipairs(out) do seen[o.key] = true end
		ns.Safe(restocks, out, seen)
		-- One row a thing: the first source that names it. What the player
		-- asked never to be offered (Never.lua) is left out.
		local excluded = ns.Never and ns.Never.Items() or {}
		local rows, keys = {}, {}
		for _, o in ipairs(out) do
			if o.key and not keys[o.key] and o.gold == o.gold and not (o.item and excluded[o.item]) then
				keys[o.key] = true
				rows[#rows + 1] = o
			end
		end
		local more = {}
		for _, o in ipairs(extra) do
			if o.key and not keys[o.key] then
				keys[o.key] = true
				more[#more + 1] = o
			end
		end
		-- Rows that earn within a hair of each other: the one the player
		-- has fewer results of goes first (Learn.lua L.BreakRanked), and
		-- says why.
		-- After them, in this order: what rests on old prices, dated; what
		-- rests on a price nobody is known to have paid; what costs gold;
		-- what the gold does not pay yet.
		local S = ns.Session
		local age = S and S.OldPrices and S.OldPrices()
		local after = { {}, {}, {}, {} }
		for k = #rows, 1, -1 do
			local o = rows[k]
			local group
			if o.later then
				group = 4
			elseif o.gold <= 0 then
				group = 3
			elseif o.doubt then
				group = 2
			elseif age and not FRESH[o.kind] then
				group = 1
			end
			if age and not FRESH[o.kind] then
				o.old = age
				o.why = age .. ((o.why and o.why ~= "") and (" · " .. o.why) or "")
			end
			if group then table.insert(after[group], 1, table.remove(rows, k)) end
		end
		local at, map = ns.Session and ns.Session.at, currentMap()
		local ranked = H.Rank(rows, at, map)
		local L = ns.Learn
		if L and L.BreakRanked then
			local ok, broken = pcall(L.BreakRanked, ranked)
			if ok and type(broken) == "table" and #broken == #ranked then ranked = broken elseif not ok then ns.RecordError(broken) end
		end
		for _, list in ipairs(after) do
			for _, o in ipairs(H.Rank(list, at, map)) do ranked[#ranked + 1] = o end
		end
		return { ranked = ranked, extra = more }
	end)
end

local COUNTS = 12
-- What the lists above rest on, worked out a piece a frame (`pause(true)`:
-- the next one's) and kept (ns.Memo): the draw that follows finds it ready
-- instead of doing all of it in one frame.
-- `brief`: what a tooltip reads alone.
function H.Ready(pause, brief)
	local N, T, C, Q, S = ns.Native, ns.Terminal, ns.CraftQueue, ns.Queue, ns.Session
	-- (Each piece has its word, for the measure of the heaviest frame.)
	local from, stamp
	local function piece(word, fn, ...)
		if not fn then return end
		pause(true, word)
		ns.Holding(from, fn, ...)
	end
	-- (How many of each to make, COUNTS recipes a time: kept with the prices.)
	local list, mine
	local function counts(first)
		for k = first, math.min(#list, first + COUNTS - 1) do H.CraftCount(list[k], mine) end
	end
	-- (The prices of what the bags hold, the same way.)
	local function asks(ids, first)
		for k = first, math.min(#ids, first + COUNTS - 1) do ns.Guard.Ask(ids[k]) end
	end
	local function round()
		-- (Each on its own: one that fails is recorded, and the page is drawn.)
		if C and C.Warm then ns.Apart(C.Warm, pause) end
		-- (Without the app: the week of every item of the house for its
		-- bargains, and below every merchant's goods to resell.)
		pause(nil, "bargains")
		if ns.History and ns.History.WarmDeals then ns.Apart(ns.History.WarmDeals, pause) end
		pause(nil, "paths")
		if ns.Leveling and ns.Leveling.Warm then ns.Apart(ns.Leveling.Warm, pause) end
		from = from or ns.Clock()
		piece("needed", N and N.NeededNow)
		piece("recipes", C and C.Recipes)
		piece("recipes, all", C and C.Recipes, true)
		list, mine = {}, H.Made()
		piece("how many", T and T.Recipes and ns.db and function() list = T.Recipes(nil, true) end)
		for k = 1, #list, COUNTS do
			ns.Holding(from, ns.Steady, counts, k)
			pause()
		end
		if C then
			piece("own crafts", H.OwnNow)
			piece("own crafts", T and T.OwnCrafts)
			piece("crafts", S and S.Crafts)
			piece("kept for crafts", H.CraftKeep, 0)
		end
		piece("buy list", Q and Q.KeptBuyList)
		if brief then return end
		local ids, c = {}, ns.Guard and ns.Guard.Ask and ns.Char()
		for _, x in ipairs(c and c.bags or {}) do ids[#ids + 1] = x.i end
		pause(true, "prices of the bags")
		for k = 1, #ids, COUNTS do
			ns.Holding(from, ns.Steady, asks, ids, k)
			pause()
		end
		piece("stock", T and T.LocalStock)
		pause(true, "merchants' goods")
		if ns.Resale and ns.Resale.Warm then ns.Apart(ns.Resale.Warm, pause) end
		for k = 1, #SOURCES do piece(WORDS[k], rowsOf, k) end
	end
	-- (The world's data first, for whoever has prices to weigh it with: the
	-- paths and the merchants' goods worked out before it came were worked
	-- out again after.)
	local W = ns.World
	if not brief and W and W.Ensure and not W.Loaded() and (ns.AppData() or ns.Scan and ns.Scan.Current and ns.Scan.Current()) then
		pause(true, "world data")
		ns.Safe(W.Ensure)
	end
	-- (What they rest on moved in the meantime: again, or the last piece
	-- would do it all in one frame. A third time is the last.)
	for _ = 1, 3 do
		stamp = ns.Stamp()
		round()
		if ns.Stamp() == stamp then break end
	end
	if brief then return from end
	piece("opportunities", gather)
	pause(true, "drawn")
	return from
end
-- Whether a page that rests on them can be drawn at once.
function H.IsReady() return ns.Kept("home.opportunities") end

-- `draw()` in the frames after this one, once what it rests on is ready
-- (H.Ready); a second call while one waits is the same one. In combat, where
-- nothing is put off (Perf.lua), and without timers: at once. `first`: the
-- player waits for it (ns.Later's).
local drawing = {}
function H.Soon(key, draw, first)
	if not ns.Later or ns.InCombat() then return ns.Safe(draw) end
	local was = drawing[key]
	if was and (was.first or not first) then return end
	local this = { first = first }
	drawing[key] = this
	ns.Later(key, function(pause)
		-- (Asked for again in a hurry since: that one draws.)
		if drawing[key] ~= this then return end
		drawing[key] = nil
		ns.Holding(H.Ready(pause), draw)
	end, first)
end

-- What a tooltip did not wait for (ns.Memo's `slow`), worked out again in
-- the next frames; in a fight, by the first one after it. False when it
-- cannot be put off.
local asked -- since when it waits
function ns.Renew()
	if ns.InCombat() then return true end
	if not ns.Later then return false end
	-- (A job that never came back is asked for again after a minute.)
	if asked and ns.Clock() - asked < 60 then return true end
	asked = ns.Clock()
	ns.Later("keep", function(pause)
		local from = H.Ready(pause, true)
		while next(ns.stale) do
			local key, fn = next(ns.stale)
			ns.stale[key] = nil
			pause(true, key)
			ns.Holding(from, ns.Memo, key, fn)
		end
		asked = nil
	end)
	return true
end

-- Every opportunity with a figure, ranked (H.Rank), at most `limit`
-- (H.ROWS).
function H.Opportunities(limit)
	local list = gather().ranked
	local out = {}
	for k = 1, math.min(#list, limit or H.ROWS) do out[k] = list[k] end
	return out
end

-- Rows that bring almost nothing beside the others (a vendor flip at 5s
-- an hour under rows at 2g): a row whose gold an hour is under
-- H.PENNY_SHARE of the best row's and under H.PENNIES (copper an hour).
-- Today leaves them out until asked («Mostra tutto» / «Show all»), unless
-- fewer than H.MIN_ROWS rows would be left: the best of them stay then. A
-- stretch of a path (spent to level, not to earn) and a row with no figure
-- yet are never one of them.
H.PENNIES, H.PENNY_SHARE, H.MIN_ROWS = 2000, 0.1, 3

-- Today's list for a chip (`filter`: "all", "farm", "craft", "trade"):
-- the ranked rows of its kinds, then the rows with no figure yet (a farm
-- spot whose pace is not measured, a request with no fee: at most two of
-- them under All), at most `limit`. `trim`: the rows that bring almost
-- nothing left out (above). Second value: how many of those left out
-- showing every row would bring into the `limit` rows (a row past them
-- would not show either way: no reason to ask for it).
function H.Ranking(filter, limit, trim)
	local g = gather()
	local want = H.FILTERS[filter or "all"]
	limit = limit or H.ROWS
	local ranked, extra = {}, {}
	for _, o in ipairs(g.ranked) do
		if not want or want[o.kind] then ranked[#ranked + 1] = o end
	end
	for _, o in ipairs(g.extra) do
		if o.kind ~= "order" and (not want or want[o.kind]) and (want or #extra < 2) then extra[#extra + 1] = o end
	end
	local hidden = 0
	if trim then
		local best = 0
		for _, o in ipairs(ranked) do
			if o.kind ~= "path" and not o.later and num(o.rate) > best then best = num(o.rate) end
		end
		local function small(o)
			local rate = num(o.rate)
			return o.kind ~= "path" and o.kind ~= "order" and not o.later and rate < best * H.PENNY_SHARE and rate < H.PENNIES
		end
		local smalls = 0
		for _, o in ipairs(ranked) do if small(o) then smalls = smalls + 1 end end
		-- As many of them kept as the list needs to have H.MIN_ROWS rows.
		local room = math.max(0, H.MIN_ROWS - (#ranked - smalls) - #extra)
		local kept = {}
		for i, o in ipairs(ranked) do
			if not small(o) then
				kept[#kept + 1] = o
			elseif room > 0 then
				kept[#kept + 1] = o
				room = room - 1
			elseif i <= limit then
				hidden = hidden + 1
			end
		end
		ranked = kept
	end
	-- An order accepted is a promise: in sight whatever it brings, from the
	-- third row at the latest.
	local at = 3
	for i = at + 1, #ranked do
		if ranked[i].kind == "order" then
			table.insert(ranked, at, table.remove(ranked, i))
			at = at + 1
		end
	end
	for _, o in ipairs(g.extra) do
		if o.kind == "order" and (not want or want.order) then table.insert(ranked, math.min(at, #ranked + 1), o) end
	end
	local out = {}
	for _, o in ipairs(ranked) do
		if #out >= limit then break end
		out[#out + 1] = o
	end
	for _, o in ipairs(extra) do
		if #out >= limit then break end
		out[#out + 1] = o
	end
	return out, hidden
end

-- Whether the player put a thing to do off for now (NotNow.lua).
local function putOff(key) return ns.NotNow ~= nil and ns.NotNow.Is(key) end

-- The one opportunity worth doing now: the first of the list not put off
-- («Non adesso») that brings
-- at least H.LeastGold, spends no more gold than the character has, is no
-- stretch of a path (it costs gold) and rests neither on old prices nor on
-- one nobody is known to have paid; nor is a craft started already that waits
-- for something (the guide says what: Follow.lua F.Waiting). An order accepted (Orders.lua) only when
-- nothing else does, and there is something to do for it. nil when none
-- qualifies.
function H.Best()
	local money = (GetMoney and GetMoney()) or 0
	local least = H.LeastGold(money)
	local F = ns.Follow
	local waits = F and F.Get and F.Get() and F.Waits() or nil
	for _, o in ipairs(H.Opportunities(20)) do
		if not (waits and o.kind == "craft" and num(F.Left(o.spell)) > 0) and o.kind ~= "path" and o.kind ~= "order" and not o.later and not o.old and not o.doubt and not putOff(o.key) and num(o.gold) >= least and num(o.expected) > 0 and not (tonumber(o.cost) and o.cost > money) then
			return o
		end
	end
	local g = gather()
	for _, list in ipairs({ g.ranked, g.extra }) do
		for _, o in ipairs(list) do
			if o.kind == "order" and not o.waits and not putOff(o.key) then return o end
		end
	end
	return nil
end

-- ------------------------------------------------------------ its action
-- An opportunity's first step, where the player stands, through what the
-- addon already has: the profession opened (a secure button) and its
-- recipe picked, the item searched at the auction house or put in the
-- game's sell window, the way to the auction house, a merchant or a farm
-- spot (TomTom or the game's map pin), the vendor flips' tab, the reply to
-- a request written in the chat box. { kind = "action", label, run } or
-- { kind = "open", label, prof, spell }; nil when there is nothing to do
-- from here (at a merchant, its goods' labels say what to buy).

-- Whether the profession window open is this profession's.
function H.Crafting(name)
	local info = ns.OpenProfession()
	local open = info and info.professionName
	if not (open and name) then return false end
	local a, b = ns.ProfessionSlug(open), ns.ProfessionSlug(name)
	return open == name or (a ~= nil and a == b)
end
-- And it is on screen (beside the auction house too), its recipes showing:
-- the window may be on the game's own page of professions instead, with this
-- one still open behind it.
function H.WindowOn(name)
	local S, K = ns.Session, ns.NativeCraft
	local on = K and K.Showing()
	if not on and not (K and K.OnScreen()) then on = S and S.at == "craft" end
	return on and H.Crafting(name) or false
end

-- A secure button that opens a profession (only those may), from any of
-- its names: nil when the character has none such, or its window is open.
-- `spell`: the recipe to pick once it opens, `n`: how many of it.
function H.OpenButton(name, spell, n)
	local S = ns.Session
	local game = S and S.ProfessionName and S.ProfessionName(name)
	if not game or H.WindowOn(name) then return nil end
	return { kind = "open", prof = game, spell = spell, n = n, label = string.format(ns.T("Apri %s", "Open %s"), professionLabel(name)), short = ns.T("Apri", "Open") }
end

-- The way to the auction house, when one is known.
local function toAuction()
	local S = ns.Session
	local place = S and S.PlaceFor and S.PlaceFor("auction")
	if not (place and num(place.map) > 0) then return nil end
	return { kind = "action", label = ns.T("Portami lì", "Take me there"), short = ns.T("Vai", "Go"), run = function() return ns.Places.Go(place) end }
end

-- The way to a farm spot (`what`: the row's words; `key`: the spot's, as
-- «c1234»). It stays on screen from here to the end of the farming
-- (Meter.lua).
function H.GoFarm(place, what, key)
	if ns.Meter then ns.Meter.Start(place, what, key) end
	return ns.Places and ns.Places.Go(place)
end

-- A craft of the list taken up: followed from its materials to its sale
-- (Follow.lua), so that each press leads to the next step. At the auction
-- house its shopping list opens at once.
function H.Begin(o)
	local F, S, B = ns.Follow, ns.Sets, ns.Basket
	local n = type(o) == "table" and o.kind == "craft" and math.floor(num(o.left or o.n)) or 0
	if n <= 0 or not (F and S) or num(F.Left(o.spell)) > 0 then return false end
	local r = S.ForRecipe(o.spell, n)
	if not r then return false end
	r.from = ns.NativeCraft.Info(o.spell).plan == n and "plan" or "box"
	if not F.Craft(r) then return false end
	if B and B.On() and not B.Shown() and ns.Items.AuctionOpen() then B.Open() end
	return true
end

function H.Action(o)
	if type(o) ~= "table" or o.later then return nil end
	local S, I = ns.Session, ns.Items
	local atAuction = I and I.AuctionOpen and I.AuctionOpen()
	local function market()
		if not (o.item and ns.Terminal) then return nil end
		return { kind = "action", label = ns.T("Vedilo in Mercato", "See it in Market"), short = ns.T("Mercato", "Market"), run = function() ns.Terminal.ShowItem(o.item) return true end }
	end
	local function go(spot)
		if type(spot) == "table" and num(spot.map) > 0 then
			return { kind = "action", label = ns.T("Portami lì", "Take me there"), short = ns.T("Vai", "Go"), run = function() return ns.Places.Go(spot) end }
		end
		return nil
	end
	if o.kind == "sell" then
		if atAuction then
			return { kind = "action", label = ns.T("Mettilo nella finestra di vendita", "Put it in the sell window"), short = ns.T("Vendi", "Sell"), run = function() return ns.NativeAuction.PutToSell(o.item or o.first) end }
		end
		return toAuction()
	elseif o.kind == "craft" or o.kind == "path" then
		if o.spell and H.WindowOn(o.prof) then
			return { kind = "action", label = ns.T("Scegli la ricetta", "Pick the recipe"), short = ns.T("Scegli", "Pick"), run = function()
				if o.kind ~= "craft" then return ns.NativeCraft.Pick(o.spell) end
				local picked = ns.NativeCraft.PickFor(o.spell, o.left or o.n)
				return H.Begin(o) or picked
			end }
		end
		local b = o.prof and H.OpenButton(o.prof, o.spell, o.kind == "craft" and (o.left or o.n) or nil) or nil
		if b and o.kind == "craft" then b.start = o end
		return b
	elseif o.kind == "deal" or o.kind == "carry" then
		-- With Auctionator: its Shopping tab, with the quantity and the most
		-- to pay; its buttons buy.
		local Au = ns.Auctionator
		if atAuction and o.item and Au and Au.CanShop() then
			return { kind = "action", label = ns.T("Cercalo con Auctionator", "Search it with Auctionator"), short = ns.T("Cerca", "Search"), run = function()
				local r = Au.Shop({ { i = o.item, need = num(o.n) > 0 and o.n or 1, max = o.max, name = name(o.item) } })
				return r and r.ok or false
			end }
		end
		if atAuction then
			return { kind = "action", label = ns.T("Cercalo alla casa d'aste", "Search it at the auction house"), short = ns.T("Cerca", "Search"), run = function() return I.ToAuction(o.item) end }
		end
		return toAuction() or market()
	elseif o.kind == "vendor" then
		return { kind = "action", label = ns.T("Mostra le inserzioni", "Show the listings"), short = ns.T("Mostra", "Show"), run = function() o.click() return true end }
	elseif o.kind == "resale" or o.kind == "restock" then
		-- At a merchant already: the labels on its goods say what to buy.
		if S and S.Where() == "merchant" then return nil end
		return go(o.spot) or market()
	elseif o.kind == "junk" then
		if S and S.Where() == "merchant" then
			local j = ns.Terminal and ns.Terminal.Junk(S.OldPrices and S.OldPrices() ~= nil)
			local b = j and ns.Errands.SellButton(j.want)
			return b and b.kind ~= "none" and b or nil
		end
		return go(o.spot)
	elseif o.kind == "farm" then
		local b = go(o.spot)
		if b then b.run = function() return H.GoFarm(o.spot, o.what, o.farm) end end
		return b
	elseif o.kind == "service" then
		local Sv = ns.Services
		if not (Sv and Sv.Reply and o.row) then return nil end
		return { kind = "action", label = ns.T("Rispondi", "Reply"), run = function() return Sv.Reply(o.row) end }
	elseif o.kind == "order" then
		return { kind = "action", label = ns.T("Apri l'ordine", "Open the order"), short = ns.T("Apri", "Open"), run = function() o.click() return true end }
	end
	return nil
end

-- A step of the goal (Goal.lua G.Steps: one trip, `acts` the activities
-- it names) as something to press: the first of what it names that has a
-- first step from here (H.Action: the way to the spot, the merchant or
-- the auction house, the item put in the sell window, the profession
-- opened, its recipe picked). Second value: the row to act on (what the
-- session's summary and Learn.lua are told). nil when the step is the
-- player's alone from here.
function H.StepAction(step, acts)
	if type(step) ~= "table" then return nil end
	local byKey = {}
	for _, a in ipairs(acts or {}) do byKey[a.key] = a end
	local S = ns.Session
	local function way(kind)
		if S and S.Where() == kind then return nil end
		local place = kind == "merchant" and anyMerchant() or S and S.PlaceFor and S.PlaceFor(kind)
		if not (place and num(place.map) > 0) then return nil end
		return { kind = "action", label = ns.T("Portami lì", "Take me there"), short = ns.T("Vai", "Go"), run = function() return ns.Places.Go(place) end }
	end
	for _, key in ipairs(type(step.keys) == "table" and step.keys or {}) do
		local a = byKey[key]
		if a then
			local o, action
			if a.rep == "hourly" then
				o = { kind = "farm", strategy = a.kind == "farm" and "farm" or "gather", farm = a.farm, spot = a.spot, hour = a.perHour, gold = step.gold, what = a.what }
				-- The farming itself; then the trip that sells its loot.
				if step.place == "farm" then action = H.Action(o) else action = way(step.place) end
			elseif a.row then
				o, action = a.row, H.Action(a.row)
			elseif a.kind == "sell" then
				o = { kind = "sell", item = a.item, gold = step.gold, what = a.what }
				action = a.item and H.Action(o) or way("auction")
			else
				o = { kind = a.kind, gold = step.gold, what = a.what }
				action = way(step.place) or a.kind == "junk" and H.Action(o) or nil
			end
			if action then return action, o end
		end
	end
	return nil
end

-- A recipe to pick once its profession's window opens: the secure button
-- that opens it was clicked (its PostClick asks), within H.PICK_SECONDS.
-- The game's list fills a moment after the window shows: asked then, and
-- again when the list says it is ready. Picking crafts nothing: the
-- window's Create stays the player's.
H.PICK_SECONDS = 10
function H.PickOnOpen(spell, n)
	H.pick = tonumber(spell) and { spell = tonumber(spell), n = tonumber(n), at = ns.Now() } or nil
	if H.pick and ns.NativeCraft and ns.NativeCraft.Choose then ns.NativeCraft.Choose(spell, n) end
end
function H.PickNow()
	local p = H.pick
	if not p then return false end
	if ns.Now() - p.at > H.PICK_SECONDS then
		H.pick = nil
		return false
	end
	local K = ns.NativeCraft
	if K and K.PickFor and K.PickFor(p.spell, p.n) then
		H.pick = nil
		if ns.Terminal and ns.Terminal.UnderCraft then ns.Terminal.UnderCraft() end
		return true
	end
	return false
end
ns.On("TRADE_SKILL_SHOW", function()
	if not H.pick then return end
	if C_Timer and C_Timer.After then
		C_Timer.After(0.3, function() ns.Safe(H.PickNow) end)
	else
		ns.Safe(H.PickNow)
	end
end)
ns.On("TRADE_SKILL_LIST_UPDATE", function() if H.pick then ns.Safe(H.PickNow) end end)

-- ------------------------------------------------------------- the one action

-- How sure, in a word: from the chance it sells in time times how far the
-- data is trusted, H.SURE or more «very likely», over H.LIKELY «likely»,
-- else «uncertain» (a sale nothing says counts one in two: uncertain). A farm
-- spot: how many of the player's own sessions its pace comes from.
H.SURE, H.LIKELY = 0.8, 0.5
function H.SureText(o)
	if o.kind == "farm" and tonumber(o.sessions) then
		if o.sessions == 1 then return ns.T("ritmo da 1 sessione", "pace from 1 session") end
		return string.format(ns.T("ritmo da %d sessioni", "pace from %d sessions"), o.sessions)
	end
	local sale = tonumber(o.sale) or H.UNKNOWN_SALE
	local p = clamp(sale, 0, 1) * clamp(tonumber(o.conf) or 1, 0, 1)
	if p >= H.SURE then return ns.T("molto probabile", "very likely") end
	if p > H.LIKELY then return ns.T("probabile", "likely") end
	return ns.T("incerto", "uncertain")
end

-- «Circa +7s 20c in ~3 min · probabile». `unsure`: no word on how sure
-- (the app's plan: its figure is already what it expects).
function H.FiguresText(o, unsure)
	local gold = Th().gain .. ns.Signed(o.gold) .. "|r"
	if unsure then return string.format(ns.T("Circa %s in %s", "About %s in %s"), gold, H.MinutesText(o.minutes)) end
	return string.format(ns.T("Circa %s in %s · %s", "About %s in %s · %s"), gold, H.MinutesText(o.minutes), H.SureText(o))
end

-- The work of the app's plan's step (Session.lua S.PlanTask), as the list
-- counts the same work (the sources above): its minutes are the list's
-- for a row of that kind (H.Minutes), never a figure the app did not give
-- turned into one. nil for a kind the list has no row like.
function H.PlanLegs(task)
	if type(task) ~= "table" then return nil end
	local n = math.max(1, num(task.n))
	local k = task.kind
	if k == "craft" or k == "cooldown" then
		local legs = {}
		-- Its materials bought first, when the plan ties gold in them.
		if task.place == "auction" then legs[#legs + 1] = { at = "auction", work = A.buy } end
		legs[#legs + 1] = { at = "craft", work = A.craft + A.craftEach * n }
		legs[#legs + 1] = { at = "auction", work = A.post }
		return legs
	elseif k == "flip" then
		return { { at = "auction", work = A.buy }, { at = "merchant", work = A.merchantSell } }
	elseif k == "disenchant" then
		return { { at = "auction", work = A.buy }, { at = "bags", work = A.disenchantEach * n } }
	elseif k == "carry" then
		return { { at = "auction", work = A.buy }, { at = "house", work = A.post } }
	elseif k == "resale" then
		return { { at = "merchant", work = A.merchantBuy }, { at = "auction", work = A.post } }
	elseif k == "sell" then
		if task.bank then return { { at = "bank", work = 0 }, { at = "auction", work = A.post } } end
		return { { at = "auction", work = A.post } }
	end
	return nil
end

-- Gold an hour at a glance, every row alike: «12g/ora» (whole gold from
-- ten up), «1g 80s/ora», «99s/ora» (no coppers from a silver up).
local function anHour(rate)
	rate = math.floor(num(rate) + 0.5)
	local sign, a = rate < 0 and -1 or 1, math.abs(rate)
	if a >= 100000 then
		a = math.floor(a / 10000) * 10000
	elseif a >= 100 then
		a = math.floor(a / 100 + 0.5) * 100
	end
	return ns.Coins(sign * a)
end
function H.RateText(rate) return string.format(ns.T("%s/ora", "%s/h"), anHour(rate)) end
-- A row's: its range when that is all there is (`low`, `high`: a typical
-- pace, «16s–35s/ora»), else its one figure.
function H.RateWords(o) return string.format(ns.T("%s/ora", "%s/h"), H.RateFigure(o)) end
-- The same without «an hour», for a place that says it beside. (A range's
-- ends in whole gold from one up: «8g–10g», which its column holds.)
local function rangeEnd(rate)
	rate = num(rate)
	return anHour(rate >= 10000 and math.floor(rate / 10000 + 0.5) * 10000 or rate)
end
function H.RateFigure(o)
	if not (tonumber(o.low) and tonumber(o.high)) then return anHour(o.rate) end
	local low, high = rangeEnd(o.low), rangeEnd(o.high)
	return low == high and low or (low .. "–" .. high)
end

-- ------------------------------------------------------ the first useful step
-- What to do when nothing that earns is known: never «all done» to a
-- player who was offered nothing.

-- The professions never opened, as a step of the guide: opened once, their
-- recipes show what they earn. nil when each was.
function H.OpenStep()
	local W = ns.Welcome
	local step = not putOff("professions") and W and W.OpenStep and W.OpenStep()
	return step and step.button and { key = "professions", title = step.title, detail = step.note, button = step.button } or nil
end

-- The first unfinished useful step: a profession to open once, a goal to
-- choose (unless the player put its card away), a farm spot of the
-- character's level with its gold an hour, or what a kill there is worth.
-- With none of them, said as it is.
function H.Useful()
	local open = H.OpenStep()
	if open then return open end
	local G, T = ns.Goal, ns.Terminal
	if G and G.Get and not G.Get() and T and T.ShowTab and not (T.GoalHidden and T.GoalHidden()) then
		return { key = "goal", title = ns.T("Scegli un obiettivo", "Choose a goal"),
			detail = ns.T("quanto oro, entro quando: ti dico quanto è probabile e i passi per arrivarci", "how much gold, by when: I tell you how likely it is and the steps to get there"),
			button = { kind = "action", label = ns.T("Mostra Oggi", "Show Today"), run = function() T.ShowTab("today") return true end } }
	end
	local g = gather()
	for _, list in ipairs({ g.ranked, g.extra }) do
		for _, o in ipairs(list) do
			if o.kind == "farm" and not putOff(o.key) then
				local where = (o.where and o.where ~= "") and (o.where .. " · ") or ""
				return { key = "farm", later = o.key, title = o.hour and string.format(ns.T("%s: circa %s", "%s: about %s"), o.what, H.RateWords({ rate = o.hour, low = o.low, high = o.high })) or o.what, detail = where .. tostring(o.why or ""),
					button = H.Action(o) or { kind = "none" } }
			end
		end
	end
	return { key = "nothing", title = ns.T("Niente che valga il tuo tempo ai prezzi di adesso", "Nothing worth your time at today's prices"),
		detail = ns.T("la prossima visita alla casa d'aste li rilegge", "the next visit to the auction house reads them again"), button = { kind = "none" } }
end

-- The farming under way (Sessions.lua F.Now) as what to do now: the gold
-- made, the minutes, the gold an hour, and whether it beats the best the
-- player measured elsewhere. nil when none, or at a place with a window of
-- its own.
function H.FarmHero(n)
	local F, S = ns.Farming, ns.Session
	local f = F and F.Now and not (S and S.at) and F.Now()
	if type(f) ~= "table" or num(f.minutes) <= 0 then return nil end
	local hour, best = num(f.hour), tonumber(f.best)
	local zone = ns.Plain(f.zone or "")
	local hero = { source = "farming", kind = "farm", next = n, button = { kind = "none" }, gold = math.max(0, num(f.gold)), minutes = f.minutes, rate = hour,
		title = zone ~= "" and string.format(ns.T("Stai farmando: %s", "Farming: %s"), zone) or ns.T("Stai farmando", "Farming") }
	hero.figures = string.format(ns.T("%s in %s", "%s in %s"), Th().gain .. ns.Signed(hero.gold) .. "|r", H.MinutesText(f.minutes))
	if best and best > 0 then
		hero.compare = hour >= best and string.format(ns.T("più del tuo meglio altrove (%s)", "more than your best elsewhere (%s)"), H.RateText(best))
			or string.format(ns.T("meno del tuo meglio altrove (%s)", "less than your best elsewhere (%s)"), H.RateText(best))
	end
	hero.detail = hero.compare or ns.T("nessun altro posto misurato: ancora niente con cui confrontare", "no other spot measured yet: nothing to compare with")
	hero.tip = { hero.title, string.format(ns.T("%s, circa %s", "%s, about %s"), hero.figures, H.RateText(hour)), hero.detail }
	-- The bags about to end: said before anything else, with what the greys
	-- in them bring and the way to a merchant.
	local free = F.Room()
	if free then
		local greys = F.Greys()
		hero.room = free
		hero.detail = F.RoomText(free) .. (greys > 0 and (" · " .. string.format(ns.T("%s di oggetti grigi", "%s of grey items"), ns.Coins(greys))) or "")
		hero.note = Th().warn .. hero.detail .. "|r"
		hero.tip[#hero.tip + 1] = hero.detail
		local spot = anyMerchant()
		if spot and num(spot.map) > 0 then
			hero.button = { kind = "action", label = ns.T("Portami da un mercante", "Take me to a merchant"), short = ns.T("Al mercante", "To a merchant"), run = function() return ns.Places.Go(spot) end }
			hero.tip[#hero.tip + 1] = ns.Places.Describe(spot)
		end
	end
	return hero
end

-- An opportunity of the list as the one action, with its figures and the
-- button that does its first step.
local function ofRow(o, n)
	local why = (o.why and o.why ~= "") and o.why or nil
	-- (An order whose materials' worth is not known has no figures.)
	local known = tonumber(o.rate) ~= nil
	return {
		source = "opportunity", o = o, kind = o.kind, item = o.item, title = o.what, gold = o.gold, minutes = o.minutes, rate = o.rate, low = o.low, high = o.high, figures = known and H.FiguresText(o) or nil,
		detail = tostring(o.where or "") .. (why and ((o.where and o.where ~= "") and " · " or "") .. why or ""),
		tip = known and H.Tip(o) or { o.what, o.where }, button = H.Action(o) or { kind = "none" }, next = n,
	}
end

-- The one action of a low level (under World.lua W.YOUNG) with no creature
-- of its level near in the catalogue: never a spot 40 minutes away. What
-- the list has (the grey items to a merchant, something to post), else the
-- gathering professions, with none taken and gold for the first rank and
-- its tool (H.LEARN_GOLD), else its quests, with what its bags hold that
-- sells. nil for everybody else, or while the catalogue is read.
H.LEARN_GOLD = 200
local GATHERING = { herbalism = true, mining = true, skinning = true }
local function toTakeUp(anyGold)
	local taken, R = 0, ns.Gather
	if not (R and R.First and GetProfessions and GetProfessionInfo) or not anyGold and num(GetMoney and GetMoney()) < H.LEARN_GOLD then return nil end
	for k = 1, 2 do
		local index = select(k, GetProfessions())
		if index then
			taken = taken + 1
			if GATHERING[ns.ProfessionSlug(GetProfessionInfo(index)) or ""] then return nil end
		end
	end
	local list = R.First()
	for k = #list, 3 - taken, -1 do list[k] = nil end
	return list[1] and list or nil
end

-- For the Professions page of who has none: which to take up, in a
-- sentence, and the nearest trainer (nil: not known).
function H.TakeUp()
	local list = toTakeUp(true)
	if not list then return nil end
	local names, place = {}, nil
	for k, x in ipairs(list) do
		names[k] = professionLabel(x.slug)
		place = place or x.place
	end
	local both = table.concat(names, ns.T(" e ", " and "))
	if list[1].price then return string.format(ns.T("Nessuna professione ancora. Qui rende di più: %s.", "No profession yet. What pays most here: %s."), both), place end
	return ns.T("Nessuna professione ancora.", "No profession yet.") .. " " .. (names[2]
		and string.format(ns.T("Impara %s e %s: rendono dal primo punto", "Take up %s and %s: they pay from the first point"), names[1], names[2])
		or string.format(ns.T("Impara %s: rende dal primo punto", "Take up %s: it pays from the first point"), names[1])) .. ".", place
end
function H.YoungHero(n)
	local W, T2 = ns.World, ns.Terminal
	local level = (UnitLevel and tonumber((UnitLevel("player")))) or 1
	if not (W and W.Loaded and W.Loaded() and W.YOUNG and level < W.YOUNG) then return nil end
	local spots, _, _, pending = W.FarmSpots(level)
	if pending or not spots or spots[1] then return nil end
	local o = H.Best()
	if o then return ofRow(o, n) end
	local hero = { source = "young", button = { kind = "none" }, next = n }
	local learn = not putOff("takeup") and toTakeUp()
	if learn then
		hero.later = "takeup"
		local names, goods, tools, place = {}, {}, {}, nil
		for k, x in ipairs(learn) do
			names[k] = professionLabel(x.slug)
			if x.price then goods[#goods + 1] = name(x.item) .. " " .. ns.Coins(x.price) end
			if x.tool then tools[#tools + 1] = string.format(ns.T("%s: serve %s, da un mercante", "%s: it takes a %s, from a merchant"), names[k], name(x.tool)) end
			place = place or x.place
		end
		hero.title = names[2] and string.format(ns.T("Impara %s e %s: rendono dal primo punto", "Take up %s and %s: they pay from the first point"), names[1], names[2])
			or string.format(ns.T("Impara %s: rende dal primo punto", "Take up %s: it pays from the first point"), names[1])
		local detail = {}
		if #goods > 0 then detail[1] = table.concat(goods, ", ") end
		if place then
			detail[#detail + 1] = string.format(ns.T("maestro: %s", "trainer: %s"), ns.Places.Describe(place))
			hero.button = { kind = "action", label = ns.T("Portami lì", "Take me there"), short = ns.T("Vai", "Go"), run = function() return ns.Places.Go(place) end }
		end
		hero.detail = table.concat(detail, " · ")
		hero.tip = { hero.title, hero.detail }
		for _, line in ipairs(tools) do hero.tip[#hero.tip + 1] = line end
		return hero
	end
	local held, sells, yours = {}, T2 and T2.LocalStock and T2.LocalStock() or {}, nil
	if T2 and T2.LocalStock then yours = select(2, T2.LocalStock()) end
	for _, list in ipairs({ sells, yours or {} }) do
		for _, l in ipairs(list) do if l.action ~= "vendor" then held[#held + 1] = l end end
	end
	table.sort(held, function(a, b) return a.value > b.value end)
	local words = {}
	for k = 1, math.min(3, #held) do words[k] = string.format("%d× %s %s", held[k].n, ns.Plain(held[k].name), ns.Coins(held[k].value)) end
	hero.title = ns.T("Continua con le missioni", "Keep questing")
	hero.detail = ns.T("qui vicino nessuna creatura del tuo livello rende di più", "no creature of your level near here pays better") .. " · "
		.. (#words > 0 and string.format(ns.T("tieni da vendere: %s", "keep to sell: %s"), table.concat(words, ", "))
		or ns.T("tieni stoffa, cuoio, minerali ed erbe: all'asta si vendono", "keep cloth, leather, ore and herbs: they sell at the auction house"))
	hero.tip = { hero.title, hero.detail }
	return hero
end

-- A hover's lines, those there are.
local function tipOf(...)
	local out = {}
	for k = 1, select("#", ...) do out[#out + 1] = (select(k, ...)) or nil end
	return out
end

-- The one action now, for every place that says it:
--   0. new data from the app to load;
--   1. the farming under way (H.FarmHero), or the farm the player has just
--      set off to (Meter.lua M.Hero);
--   2. what waits at the mailbox, gold already made;
--   3. with prices over a day old and an auction house of the character's
--      market on this map, to open it (Session.lua S.PricesFirst): a few
--      seconds, and what follows is worked out on today's;
--      then a goal under way (Goal.lua): its first step (H.GoalHero); with
--      old prices, the first that does not rest on them;
--   4. a step where the player stands (the profession window, the mailbox,
--      the bank, a merchant, the auction house): the guide's step there
--      (Session.lua S.Next), whose button the Next step key presses too;
--   5. the app's plan while its data is fresh: its first step (the line
--      the app ranks first), the lists for another market, else the
--      guide's next step of the plan (buy, craft, sell, in its order);
--   6. the best opportunity of the list (H.Best), with its figures and
--      the button that does its first step (H.Action); for a low level
--      with nothing near, its own step (H.YoungHero);
--   7. the guide's step otherwise: the auction house to open (with old
--      prices, what they said is best, dated), a profession to open once,
--      what costs gold (its title says how much and what for), a goal to
--      choose (H.Useful);
--   8. all done, when something was there to do and is done.
-- What the player put off with a right click (NotNow.lua) is passed over,
-- but for 0 to 2; with nothing else left, that is said, with the way back.
-- A step that costs gold never comes before one that earns.
-- { source = "goal" | "guide" | "follow" | "opportunity" | "farming" |
-- "young" | "prices" | "done", title, short (the title in the bar's fewer words),
-- figures, detail, item, kind, gold, minutes, rate, tip, o, next, first (a
-- welcome's step, with `count`), button = { kind = "guide" (the guide's
-- own: `key` at the auction house) | "action" | "open" | "none", label,
-- enabled, run, prof, spell } }. Every one action with a figure says it
-- alike: about how much, in how long, the gold an hour. Reads only.
H.Hero = ns.Steadily(function()
	local S = ns.Session
	local n = (S and S.Next and S.Next()) or {}
	local b = n.button or { kind = "none" }
	local task = type(n.task) == "table" and n.task or nil
	local function guide(source)
		-- (In the bar's words, the auction house to open.)
		local short = task and task.key == "prices" and not (S and S.at) and ns.T("Apri la casa d'aste", "Open the auction house") or task and task.short
		local hero = { source = source or "guide", title = n.title, short = short, detail = n.detail, next = n, first = n.first, count = n.count, item = task and task.item, kind = task and task.key }
		-- The app's plan's step with what the app expects it to add: that
		-- figure, the list's minutes for the same work and so the gold an
		-- hour, as an opportunity's (its sale already counted by the app's
		-- figure). With no figure from the app, none. What the bags hold to
		-- post with the app, the same; without it, as sure as the list's
		-- row of that work (`sure`: the gold counted by its chance).
		local plan = task and task.key == "plan" and tonumber(task.gain)
		local sale = task and task.key == "sell" and num(task.gain) > 0
		local legs = (plan and H.PlanLegs(task)) or (sale and H.POST_LEGS(task.count, num(task.bank) > 0)) or nil
		-- The bargains to buy: the sum of the list's rows of them.
		local gain, spent, sure = plan or (sale and task.gain) or 0, 0, nil
		local function chanceOf(o) return clamp(tonumber(o.sale) or H.UNKNOWN_SALE, 0, 1) * clamp(tonumber(o.conf) or 1, 0, 1) end
		if sale then
			for _, o in ipairs(gather().ranked) do
				if o.key == "sell:bags" then sure = gain * chanceOf(o) end
			end
		end
		if task and ((task.key == "buy" and task.what == "bargains") or task.key == "debuy") then
			for _, o in ipairs(gather().ranked) do
				if (o.kind == "deal" or o.kind == "carry") and num(o.gold) > 0 and (task.key == "buy" or o.de) then
					gain, spent, sure = gain + o.gold, spent + num(o.minutes), num(sure) + o.gold * chanceOf(o)
				end
			end
		end
		if legs or spent > 0 then
			-- (At another auction house than the plan's: not there yet.)
			local minutes = legs and H.Minutes(legs, S and not task.house and S.at or nil, currentMap()) or spent
			hero.gold, hero.minutes = gain, minutes
			hero.sale = sure and sure / gain or 1
			hero.rate = H.Rate({ gold = gain, sale = hero.sale, minutes = minutes })
			hero.figures = H.FiguresText(hero, sure == nil)
			-- The figure said once: the line under it keeps where it comes from.
			if n.brief then hero.detail = n.brief end
			hero.tip = tipOf(n.title, task.brief or task.detail, string.format(ns.T("Circa %s l'ora del tuo tempo: %s in %s.", "About %s an hour of your time: %s in %s."),
				ns.Signed(hero.rate), ns.Signed(hero.gold), H.MinutesText(minutes)))
		end
		-- What a purchase costs and what for, on the bar too; why the plan's
		-- other crafts wait, on hover.
		if task and task.spend then
			hero.where = task.spend
			hero.tip = hero.tip or tipOf(n.title, task.detail)
			hero.tip[#hero.tip + 1] = task.tip
			if n.after then hero.tip[#hero.tip + 1] = ns.T("Poi: ", "Then: ") .. n.after end
		end
		if b.kind == "open" then
			hero.button = { kind = "open", label = b.label, short = b.short, prof = b.prof, item = b.item, spell = task and task.spell, n = task and task.key == "craft" and task.n or nil }
		elseif b.kind == "none" or not b.kind then
			hero.button = { kind = "none" }
		else
			hero.button = { kind = "guide", label = b.label, short = b.short, enabled = b.enabled, key = b.kind == "key" or nil }
		end
		return hero
	end
	if b.kind == "reload" then return guide() end
	local live = ns.Meter and ns.Meter.Hero(n)
	if live then return live end
	-- What the player follows (Follow.lua) stays the one action until it is
	-- finished: only the farming under way goes before it.
	if task and task.follow and ns.Follow then
		local hero = guide("follow")
		local far = ns.Follow.BarText()
		hero.where = task.detail
		if task.tip then hero.tip = tipOf(n.title, task.detail, task.tip) end
		hero.detail = far and (far .. (task.detail and (" · " .. task.detail) or "")) or task.detail
		return hero
	end
	if task and task.key == "mailgo" and not task.late and not (S and S.at) then return guide() end
	-- At a merchant with grey items in the bags: sold while the player is there.
	if task and task.key == "junk" then return guide() end
	-- Prices of more than a day ago and the auction house at hand: read
	-- first, with a goal or without.
	local old = not n.first and not putOff("prices") and S and S.PricesFirst and S.PricesFirst()
	if old then
		if task and task.key == "prices" and S.at == "auction" then return guide() end
		if not S.at then
			local hero = { source = "prices", later = "prices", next = n, title = ns.T("Apri la casa d'aste", "Open the auction house"), button = toAuction() or { kind = "none" },
				detail = string.format(ns.T("%s: leggo quelli di oggi in pochi secondi, poi scelgo il passo migliore", "%s: I read today's in a few seconds, then pick the best step"), old) }
			hero.tip = { hero.title, hero.detail }
			return hero
		end
	end
	-- A goal under way (Goal.lua): its first step is the one action, so
	-- there is one guide. Where the player stands at that step's place, the
	-- guide's own button there (the key's action at the auction house, the
	-- errand at a merchant).
	local goal = H.GoalHero(n)
	if goal then return goal end
	local costs = task and task.costs
	if (b.kind == "action" or b.kind == "key") and not costs and not (task and task.button) then return guide() end
	if task and (task.key == "plan" or task.key == "other" or task.key == "sync") then return guide() end
	-- The app's plan, fresh: its order.
	local age = S and S.DataAgeHours and S.DataAgeHours()
	if age and age <= H.FRESH_HOURS and n.title and not n.done and not n.first and not costs and not (task and task.button) then return guide() end
	local o = (not n.first) and H.Best() or nil
	if o then return ofRow(o, n) end
	local young = (not n.first) and H.YoungHero(n) or nil
	if young then return young end
	if n.done then return guide("done") end
	local hero = guide()
	-- The auction house first, then what its old prices said is best.
	if task and task.key == "prices" and not n.first then
		for _, r in ipairs(gather().ranked) do
			if r.old and not r.later and num(r.gold) >= H.MIN_GOLD then
				hero.detail = string.format(ns.T("Poi: %s (%s)", "Then: %s (%s)"), r.what, r.old)
				break
			end
		end
	end
	return hero
end)

-- The goal's first step as the one action (H.Hero), nil without a goal
-- under way or with nothing to do. `n`: the guide's step (Session.lua
-- S.Next).
function H.GoalHero(n)
	local G = ns.Goal
	-- The gold for the item wanted is there: to buy it, before anything
	-- that would spend it.
	local g = G and G.Get and G.Get()
	if g and g.item and num(GetMoney and GetMoney()) >= num(g.target) and ns.Want and not ns.Want.Bought(g) and not putOff("want") then
		local name = G.Name(g)
		local hero = { source = "goal", later = "want", title = string.format(ns.T("Compra %s", "Buy %s"), name), next = n, kind = "want", item = g.item,
			detail = string.format(ns.T("Hai l'oro: %s", "You have the gold: %s"), ns.Coins(g.target)) }
		hero.button = (ns.Session and ns.Session.Where() == "auction")
			and { kind = "action", label = ns.T("Cercalo in casa d'aste", "Search it at the auction house"), short = ns.T("Cerca", "Search"), run = function() return ns.Want.Buy() end }
			or toAuction() or { kind = "none" }
		hero.tip = { hero.title, hero.detail }
		return hero
	end
	local s = G and G.Steps and G.Steps()
	local byKey = {}
	for _, a in ipairs(s and s.acts or {}) do byKey[a.key] = a end
	-- (Its first step not put off.)
	local step
	for _, x in ipairs(s and s.steps or {}) do
		if not step and not (ns.NotNow and ns.NotNow.Step(x)) then step = x end
	end
	-- Old prices: the first step that does not rest on them and earns (the
	-- farming, what a merchant buys); none, the guide's (the auction house
	-- to open, which reads them again).
	local S = ns.Session
	if step and S and S.OldPrices and S.OldPrices() then
		step = nil
		for _, x in ipairs(s.steps) do
			local a = byKey[x.keys[1]]
			if a and not step and not (ns.NotNow and ns.NotNow.Step(x)) and num(x.gold) > 0 and (a.rep == "hourly" or a.kind == "junk" or a.kind == "service") then step = x end
		end
	end
	if not step then return nil end
	-- (Ten minutes of any creature, for a low level with none near.)
	local young = step.measure and step.keys[1] == "farm:any" and H.YoungHero(n)
	if young then return young end
	local action, o = H.StepAction(step, s.acts)
	local a = byKey[step.keys[1]]
	local hero = { source = "goal", step = step, title = G.StepText(step, s.acts, nil, true), short = G.StepText(step, s.acts, nil, "bar"), next = n, o = o, kind = o and o.kind, item = o and o.item }
	if tonumber(step.gold) and step.gold > 0 and num(step.minutes) > 0 then
		hero.gold, hero.minutes = step.gold, math.max(H.MIN_MINUTES, step.minutes)
		hero.rate = hero.gold * 60 / hero.minutes
		-- (The posts and the grey items are a row of this page too: its figures, with the
		-- minutes from where the character stands, not a trip's.)
		local row
		local own = a and #step.keys == 1 and (a.key == "sell" and "sell:bags" or a.key == "junk" and "junk") or nil
		for _, r in ipairs(own and gather().ranked or {}) do
			if r.key == own and num(r.gold) > 0 and num(r.minutes) > 0 then row = r end
		end
		if row then hero.gold, hero.minutes, hero.rate, hero.sale, hero.conf = row.gold, row.minutes, row.rate, row.sale, row.conf end
		hero.figures = H.FiguresText(hero, not row)
	end
	-- Where its figure comes from, and what the player's own results
	-- changed.
	local detail = {}
	if a and a.src and a.src ~= "" then detail[#detail + 1] = a.src end
	if a and a.learn and a.learn ~= "" then detail[#detail + 1] = a.learn end
	if s.over then detail[#detail + 1] = ns.T("il tempo di oggi è finito", "today's time is used up") end
	hero.detail = table.concat(detail, " · ")
	hero.tip = { hero.title, step.text }
	if hero.detail ~= "" then hero.tip[#hero.tip + 1] = hero.detail end
	hero.tip[#hero.tip + 1] = ns.T("Ogni acquisto, vendita e creazione resta un tuo clic sul pulsante del gioco.", "Every purchase, post and craft stays your click on the game's button.")
	local b = n and n.button or { kind = "none" }
	local here = S and S.Where() == step.place
	if here and (b.kind == "key" or b.kind == "action") then
		hero.button = { kind = "guide", label = b.label, enabled = b.enabled, key = b.kind == "key" or nil }
	else
		hero.button = action or { kind = "none" }
	end
	return hero
end

-- A secure button made ready for the one action's (`b`, of kind "open"):
-- the player's click on it opens a profession (`b.prof`) or uses an item of
-- the bags (`b.item`). Out of combat only.
function H.Arm(button, b)
	button:SetAttribute("type", b.item and "item" or "spell")
	button:SetAttribute("item", b.item and ("item:" .. b.item) or nil)
	button:SetAttribute("spell", b.prof)
end

-- The one action's button pressed (Today's, the bar's): the guide's own
-- step (the key's action at the auction house, else the Next line's), or
-- the opportunity's first step. A profession opens only by the secure
-- button beside it. True when something was done.
function H.Press(hero)
	local b = hero and hero.button
	if not b or ns.InCombat() then return false end
	if b.kind == "guide" then
		if b.key then
			if AzerothCapital_Next then AzerothCapital_Next() end
		elseif ns.Session and ns.Session.Press then
			ns.Session.Press()
		end
		-- A step taken on the addon's advice (the session's summary).
		if ns.Recap and hero.kind ~= "later" then ns.Recap.Acted(hero.o or hero) end
		return true
	elseif b.kind == "action" and type(b.run) == "function" then
		local ok, did = pcall(b.run)
		if not ok then ns.RecordError(did) end
		local done = ok and did ~= false and did ~= nil
		-- (Shown the way again to where one farms already, or to a merchant
		-- with the bags full: no new step.)
		if done and ns.Recap and hero.source ~= "trip" and hero.source ~= "farming" then ns.Recap.Acted(hero.o or hero) end
		return done
	end
	return false
end

-- The world catalogue, loaded once when the list first asks for it (out
-- of combat, put off to the next frames; nothing when it is not
-- installed): the farm spots come with it.
function H.WantWorld()
	local W = ns.World
	if H.worldAsked or not (W and W.Ensure and W.Loaded) or W.Loaded() or ns.InCombat() then return end
	H.worldAsked = true
	local load = function()
		-- (Not installed: said too, what waited for its spots goes on
		-- without them.)
		if W.Ensure() or W.state ~= "combat" then
			ns.Touch()
			if ns.Debounce then
				ns.Debounce("home.world", 0.2, function()
					if ns.Terminal and ns.Terminal.Redraw then ns.Terminal.Redraw() end
					if ns.Hud and ns.Hud.Redraw then ns.Hud.Redraw() end
				end)
			end
		end
	end
	if ns.Later then ns.Later("world", load) else ns.Safe(load) end
end
-- A load put off by combat is asked again after it.
ns.On("PLAYER_REGEN_ENABLED", function()
	local W = ns.World
	if H.worldAsked and W and W.Loaded and not W.Loaded() and W.state == "combat" then H.worldAsked = nil end
end)

-- "~12 min", "~1 h 10".
function H.MinutesText(m)
	m = math.max(1, math.floor(num(m) + 0.5))
	if m < 60 then return string.format("~%d min", m) end
	return string.format("~%d h %02d", math.floor(m / 60), m % 60)
end

-- What the player's own results say of a row, as a sentence: the reason
-- its chance of selling moved (Learn.lua L.Sale), then why it went up
-- past a row level with it (L.BreakRanked). nil when they say nothing.
function H.LearnText(o)
	local parts = {}
	local l = type(o.learn) == "table" and o.learn.text
	if type(l) == "string" and l ~= "" then parts[#parts + 1] = l end
	if type(o.learnTie) == "string" and o.learnTie ~= "" then parts[#parts + 1] = o.learnTie end
	if #parts == 0 then return nil end
	local text = table.concat(parts, "; ")
	return text:sub(1, 1):upper() .. text:sub(2) .. "."
end

-- An opportunity's sentences on hover, H.TIP lines at most: what, then the
-- figures (the sum behind its place in the list, and what it was counted
-- at), then where and why now, then what would change it and what the
-- player's own results changed.
H.TIP = 6
function H.Tip(o)
	-- (A spot never tried: its range, which says how sure it is.)
	local tip = { o.what, o.low and string.format(ns.T("Circa %s in %s a un ritmo tipico: tra %s e %s l'ora.", "About %s in %s at a typical pace: between %s and %s an hour."), ns.Signed(o.gold), H.MinutesText(o.minutes), anHour(o.low), anHour(o.high))
		or string.format(ns.T("Circa %s l'ora del tuo tempo: %s in %s.", "About %s an hour of your time: %s in %s."), ns.Signed(o.rate or 0), ns.Signed(o.gold), H.MinutesText(o.minutes)) }
	local function percent(v) return math.floor(v * 100 + 0.5) end
	-- (The chance the rate was counted with: the player's own when his
	-- results moved it.)
	local sale = tonumber(type(o.learn) == "table" and o.learn.sale) or tonumber(o.sale)
	local conf = not o.low and o.conf and o.conf < 1 and o.conf or nil
	if sale and sale >= 1 then sale = nil end
	if sale and conf then
		tip[#tip + 1] = string.format(ns.T("Contata al %d%%: venderlo in %d giorni (%d%%) e quanto sono sicuri i dati (%d%%).", "Counted at %d%%: selling it within %d days (%d%%) and how sure the data is (%d%%)."),
			percent(sale * conf), H.HORIZON, percent(sale), percent(conf))
	elseif sale then
		tip[#tip + 1] = string.format(ns.T("Contata al %d%%: la probabilità di venderlo in %d giorni, dalle vendite al giorno.", "Counted at %d%%: the chance it sells within %d days, from the sales a day."),
			percent(sale), H.HORIZON)
	elseif conf then
		tip[#tip + 1] = string.format(ns.T("Contata al %d%% per quanto sono sicuri i dati.", "Counted at %d%% for how sure the data is."), percent(conf))
	end
	local where = o.where and o.where ~= "" and o.where or nil
	local why = o.why and o.why ~= "" and ns.T("Perché ora: ", "Why now: ") .. o.why or nil
	if where or why then tip[#tip + 1] = (where or "") .. (where and why and ". " or "") .. (why or "") end
	if o.spell and (o.kind == "craft" or o.kind == "path") then tip[#tip + 1] = H.RecipeHint() end
	-- The prices past which it is no longer good advice (Why.lua).
	tip[#tip + 1] = o.change
	-- What the player's own results changed, in their words (Learn.lua);
	-- where there is room, that much more is on sale than usual and how the
	-- bargains like it turned out.
	tip[#tip + 1] = H.LearnText(o)
	if #tip < H.TIP then tip[#tip + 1] = o.crowd end
	if #tip < H.TIP then tip[#tip + 1] = o.proof end
	return tip
end
