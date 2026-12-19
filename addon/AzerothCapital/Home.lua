-- Azeroth Capital — the home: what the terminal's Today tab is made of.
--   * the first time (no prices yet): a guide of three steps, each ticked
--     when done: open your profession once, open the auction house, hover
--     an item (Shift for details);
--   * then the opportunities the addon finds, from every source in one
--     list, ranked by the gold each is expected to bring for an hour of the
--     player's time (H.Rate): the plan's crafts, vendor flips, merchant
--     goods to resell at auction, bargains and trades with Blackwater, the
--     next stretch of a profession's path, a merchant's limited goods due
--     back.
-- The Next line over them and the feed beside them are Session.lua's and
-- News.lua's. Nothing here buys, posts or crafts: a row leads to where the
-- player does it.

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
--               source's sales a day; 1 when a merchant buys them (a
--               merchant's price is sure); H.UNKNOWN_SALE (one in two) when
--               the source cannot say: what is not known is no sure sale;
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
-- Rows the home shows.
H.ROWS = 8

local function num(v) return tonumber(v) or 0 end
local function clamp(v, lo, hi) return math.max(lo, math.min(hi, v)) end

-- The chance that `units` sell within `days` (H.HORIZON), from the sales
-- a day: all of them when a day's sales over the horizon cover them, else
-- the share they cover. nil when the sales are unknown (no discount).
function H.SaleChance(sold, units, days)
	sold = tonumber(sold)
	if not sold then return nil end
	units = math.max(1, num(units))
	return clamp(math.max(0, sold) * (tonumber(days) or H.HORIZON) / units, 0, 1)
end

-- Where a map position of the player is known (a place's `map`).
local function currentMap()
	if not ns.PlayerPosition then return nil end
	local ok, map = pcall(ns.PlayerPosition)
	return ok and map or nil
end
H.CurrentMap = currentMap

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
			if tonumber(p.map) == map then return "near" end
		end
	end
	return "far"
end

-- The player's minutes for an opportunity's `legs` (in order: { at =
-- "auction" | "merchant" | "craft" | "bank" | "mail" | "house" | "bags",
-- work = minutes there, spot = a known place, wait = minutes until it can
-- be done }), from the place `here` (Session.lua's S.at), on map `map`.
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

local function showItem(id, label)
	return function()
		if ns.Items and ns.Items.ToAuction and ns.Items.ToAuction(id, label) then return end
		if ns.Terminal then ns.Terminal.ShowItem(id) end
	end
end

local function toTab(tab)
	return function() if ns.Terminal then ns.Terminal.Select(tab) end end
end

-- The plan's crafts still to make (the app's), else the recipes that pay
-- most at this house's prices: the materials bought first when the bags
-- lack them, the products posted (or sold to a merchant) after.
local function crafts(out)
	local C = ns.CraftQueue
	if not (C and ns.db) then return end
	local d = ns.AppData()
	if d then
		for _, line in ipairs(ns.Lists().crafts or {}) do
			local sch = ns.db.schematics and ns.db.schematics[line.spell]
			local total = num(line.n)
			local left = math.max(0, total - num(C.Done and C.Done(line.spell)))
			local profit = num(line.profit)
			if left > 0 and profit > 0 then
				local ready = num(C.Craftable and C.Craftable(line.spell))
				local legs = {}
				if ready < left then legs[#legs + 1] = { at = "auction", work = A.buy } end
				legs[#legs + 1] = { at = "craft", work = A.craft + A.craftEach * left }
				legs[#legs + 1] = line.outlet == "vendor" and { at = "merchant", work = A.merchantSell } or { at = "auction", work = A.post }
				local prof = sch and sch.prof
				out[#out + 1] = {
					kind = "craft", key = "craft:" .. tostring(line.spell),
					what = string.format(ns.T("Crea %d %s", "Craft %d %s"), left, ns.Plain(line.name or (sch and sch.name) or "")),
					where = tostring(prof or ns.T("professione", "profession")) .. (ready < left and (" · " .. ns.T("prima la casa d'aste", "auction house first")) or ""),
					why = ready >= left and ns.T("nel piano dell'app · materiali pronti", "in the app's plan · materials ready")
						or ns.T("nel piano dell'app · materiali da comprare", "in the app's plan · materials to buy"),
					gold = profit * left / math.max(1, total),
					sale = line.outlet == "vendor" and 1 or H.SaleChance(sold(sch and sch.out), left),
					legs = legs, item = sch and sch.out, click = toTab("production"), spell = line.spell, prof = prof,
				}
			end
		end
		return
	end
	-- Without the app: the three recipes that pay most per craft, as many
	-- as a day's sales take.
	local T = ns.Terminal
	for k, v in ipairs(T and T.Recipes and T.Recipes(3) or {}) do
		local s = sold(v.out)
		local n = math.max(1, math.min(10, s and math.floor(s) or 1))
		if num(v.craftable) > 0 then n = math.max(1, math.min(n, v.craftable)) end
		local legs = {}
		if num(v.craftable) < n then legs[#legs + 1] = { at = "auction", work = A.buy } end
		legs[#legs + 1] = { at = "craft", work = A.craft + A.craftEach * n }
		legs[#legs + 1] = { at = "auction", work = A.post }
		local sch = ns.db.schematics and ns.db.schematics[v.spell]
		out[#out + 1] = {
			kind = "craft", key = "recipe:" .. tostring(v.spell or k),
			what = string.format(ns.T("Crea %d %s", "Craft %d %s"), n, ns.Plain(v.name or "")),
			where = tostring(sch and sch.prof or ns.T("professione", "profession")),
			why = string.format(ns.T("+%s a creazione ai prezzi della tua scansione", "+%s a craft at your scan's prices"), ns.Coins(v.profit)),
			gold = num(v.profit) * n, sale = H.SaleChance(s, n), legs = legs, item = v.out, click = toTab("production"),
			spell = v.spell, prof = sch and sch.prof, cost = num(v.cost) * math.max(0, n - num(v.craftable)),
		}
	end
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
		what = string.format(ns.T("Arbitraggio NPC: %d sotto il prezzo del mercante", "Vendor flips: %d under a merchant's price"), n),
		where = ns.T("casa d'aste → mercante", "auction house → merchant"),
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
		local spot = type(o.place) == "table" and o.place or nil
		local why = {}
		if tonumber(o.lim) then why[#why + 1] = string.format(ns.T("il mercante ne ha %d", "the merchant has %d"), o.lim) end
		if num(o.sold) > 0 then why[#why + 1] = string.format(ns.T("se ne vendono circa %s al giorno", "about %s sell a day"), o.sold >= 1 and tostring(math.floor(o.sold + 0.5)) or string.format("%.1f", o.sold)) end
		out[#out + 1] = {
			kind = "resale", key = "resale:" .. tostring(o.i),
			what = string.format(ns.T("%d× %s: dal mercante all'asta", "%d× %s: merchant to auction"), n, ns.Plain(o.name or name(o.i))),
			where = (R.Who and R.Who(o)) or ns.T("un mercante", "a merchant"),
			why = #why > 0 and table.concat(why, " · ") or ns.T("costa meno di quanto rende all'asta", "costs less than it nets at auction"),
			gold = num(o.profit) * n, sale = H.SaleChance(o.sold, n),
			legs = { { at = "merchant", spot = spot, work = A.merchantBuy }, { at = "auction", work = A.post } },
			item = o.i, spot = spot, cost = tonumber(o.buy) and o.buy * n or nil,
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
	for _, l in ipairs(deals) do
		local n, max, sell = num(l.n), num(l.max), num(l.sell)
		if n > 0 then
			local net = (l.vendor or l.de) and sell or math.floor(sell * (1 - cut))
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
				local s = tonumber(l.sold) or sold(l.i)
				sale = H.SaleChance(s, n)
				why = s and string.format(ns.T("sotto il solito · se ne vendono circa %d al giorno", "under the usual · about %d sell a day"), math.floor(s + 0.5))
					or ns.T("sotto il prezzo solito", "under the usual price")
			end
			out[#out + 1] = {
				kind = "deal", key = "deal:" .. tostring(l.i),
				what = string.format(ns.T("%d× %s: occasione", "%d× %s: bargain"), n, ns.Plain(l.name or name(l.i))),
				where = string.format(ns.T("casa d'aste · fino a %s l'uno", "auction house · up to %s each"), ns.Coins(max)),
				why = own and (why .. ns.T(" · dalle tue scansioni", " · from your scans")) or why,
				gold = (net - max) * n, sale = sale, legs = legs, item = l.i, click = showItem(l.i, l.name), cost = max * n,
			}
		end
	end
	-- (Read on its own: `a and f()` would keep only f's first value.)
	local carry, ownCarry
	if T.Carry then carry, ownCarry = T.Carry() end
	for _, l in ipairs(carry or {}) do
		local n, days = num(l.n), tonumber(l.d)
		local conf
		if ownCarry and tonumber(l.age) then conf = clamp(1 - l.age / (2 * 86400), 0.5, 1) end
		out[#out + 1] = {
			kind = "carry", key = "carry:" .. tostring(l.i),
			what = string.format(ns.T("%d× %s: da portare", "%d× %s: to carry"), n, ns.Plain(l.name or name(l.i))),
			where = house(l.at) .. " → " .. house(l.to),
			why = days and string.format(ns.T("si vende in circa %d giorni", "sells in about %d days"), math.max(1, math.floor(days + 0.5))) or ns.T("tra le case d'asta", "between the auction houses"),
			gold = num(l.p), sale = days and clamp(H.HORIZON / math.max(days, 0.01), 0, 1) or nil, conf = conf,
			legs = { { at = "auction", work = A.buy }, { at = "house", work = A.post } },
			item = l.i, click = showItem(l.i, l.name), cost = tonumber(l.max) and l.max * n or nil,
		}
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
		if step and step.spell and step.known and type(row) == "table" and row.kind == "c" and n > 0 then
			local legs = {}
			if num(step.ready) < n then legs[#legs + 1] = { at = "auction", work = A.buy } end
			legs[#legs + 1] = { at = "craft", work = A.craft + A.craftEach * n }
			out[#out + 1] = {
				kind = "path", key = "path:" .. tostring(p.name),
				what = string.format(ns.T("Crea %d %s (verso 300)", "Craft %d %s (to 300)"), n, ns.Plain(step.name or "")),
				where = tostring(p.name),
				why = string.format(ns.T("%s da %d a %d", "%s from %d to %d"), tostring(p.name), num(row.from), num(row.to)),
				gold = -num(row.net), sale = 1, legs = legs, click = toTab("production"), spell = step.spell, prof = p.name,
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
	for key, h in pairs(db.stock) do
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
					gold = v.profit * v.n, sale = H.SaleChance(v.sold, v.n), conf = (num(e.measured) >= 2 or num(e.seen) >= 3) and 0.9 or 0.7,
					legs = { { at = "merchant", spot = type(spot) == "table" and spot or nil, work = A.merchantBuy, wait = wait }, { at = "auction", work = A.post } },
					item = item, click = showItem(item), spot = type(spot) == "table" and spot or nil, cost = tonumber(v.buy) and v.buy * v.n or nil,
				}
			end
		end
	end
end

local SOURCES = { crafts, flips, resales, bargains, paths }

-- Every opportunity, ranked (H.Rank), at most `limit` (H.ROWS). Worked out
-- once per stamp (Core.lua's ns.Memo): the terminal draws Today often.
function H.Opportunities(limit)
	local list = ns.Memo("home.opportunities", function()
		local out, seen = {}, {}
		for _, source in ipairs(SOURCES) do ns.Safe(source, out) end
		for _, o in ipairs(out) do seen[o.key] = true end
		ns.Safe(restocks, out, seen)
		-- One row a thing: the first source that names it. What the player
		-- asked the app never to offer ("Never this item") is left out.
		local d = ns.AppData and ns.AppData()
		local excluded = d and type(d.excluded) == "table" and d.excluded or {}
		local rows, keys = {}, {}
		for _, o in ipairs(out) do
			if o.key and not keys[o.key] and o.gold == o.gold and not (o.item and excluded[o.item]) then
				keys[o.key] = true
				rows[#rows + 1] = o
			end
		end
		return H.Rank(rows, ns.Session and ns.Session.at, currentMap())
	end)
	local out = {}
	for k = 1, math.min(#list, limit or H.ROWS) do out[k] = list[k] end
	return out
end

-- "~12 min", "~1 h 10".
function H.MinutesText(m)
	m = math.max(1, math.floor(num(m) + 0.5))
	if m < 60 then return string.format("~%d min", m) end
	return string.format("~%d h %02d", math.floor(m / 60), m % 60)
end

-- An opportunity's sentences on hover: what, where, why now, and the sum
-- behind its place in the list.
function H.Tip(o)
	local tip = { o.what, o.where }
	if o.why and o.why ~= "" then tip[#tip + 1] = ns.T("Perché ora: ", "Why now: ") .. o.why end
	local hour = o.rate or 0
	tip[#tip + 1] = string.format(ns.T("Circa %s l'ora del tuo tempo: %s in %s.", "About %s an hour of your time: %s in %s."),
		ns.Signed(hour), ns.Signed(o.gold), H.MinutesText(o.minutes))
	if o.sale and o.sale < 1 then
		tip[#tip + 1] = string.format(ns.T("Contata al %d%%: la probabilità di venderlo in %d giorni, dalle vendite al giorno.", "Counted at %d%%: the chance it sells within %d days, from the sales a day."),
			math.floor(o.sale * 100 + 0.5), H.HORIZON)
	end
	if o.conf and o.conf < 1 then
		tip[#tip + 1] = string.format(ns.T("E al %d%% per quanto sono sicuri i dati.", "And at %d%% for how sure the data is."), math.floor(o.conf * 100 + 0.5))
	end
	tip[#tip + 1] = ns.T("Ogni acquisto, vendita e creazione resta un tuo clic sul pulsante del gioco.", "Every purchase, post and craft stays your click on the game's button.")
	return tip
end

-- ----------------------------------------------------- the first-run guide
-- Before there are prices (no app's data, no scan yet), Today shows only
-- three steps, in this order, each ticked when done:
--   1. open your profession once (none to open: ticked);
--   2. open the auction house (its prices are read by themselves);
--   3. hover an item, Shift for details (with prices there to show).
-- Then the guide gives way to the rest, for good.

-- The professions that open a window of recipes.
local CRAFTING = { alchemy = true, blacksmithing = true, cooking = true, enchanting = true, engineering = true, ["first-aid"] = true,
	leatherworking = true, tailoring = true, mining = true }

-- db.guide: { hover = when an item was hovered with prices to show, done
-- = when the three steps were }. Made only when something is written.
local function kept()
	local g = ns.db and ns.db.guide
	return type(g) == "table" and g or nil
end
local function store()
	local db = ns.db
	if not db then return nil end
	if type(db.guide) ~= "table" then db.guide = {} end
	return db.guide
end

local function professionDone()
	local db = ns.db
	if db and type(db.schematics) == "table" and next(db.schematics) ~= nil then return true end
	local c = ns.Char and ns.Char()
	if type(c) == "table" and type(c.seen) == "table" and c.seen.recipes then return true end
	-- No profession with a window to open: nothing to do for this step.
	local profs = type(c) == "table" and c.professions
	if type(profs) == "table" then
		for _, p in ipairs(profs) do
			local slug = ns.ProfessionSlug and ns.ProfessionSlug(p.name)
			if slug and CRAFTING[slug] then return false end
		end
		return true, true
	end
	return false
end

-- The three steps: { { key, text, done, note }, … }, and whether the guide
-- is still to show.
function H.Guide()
	local g = kept() or {}
	local prof, none = professionDone()
	local scan = ns.Scan and ns.Scan.Last()
	local running = ns.Scan and ns.Scan.running
	local steps = {
		{ key = "profession", done = prof, text = ns.T("Apri la tua professione una volta", "Open your profession once"),
			note = none and ns.T("nessuna professione con ricette", "no profession with recipes")
				or ns.T("ogni ricetta mostra quanto rende", "each recipe shows what it earns") },
		{ key = "auction", done = scan ~= nil, text = ns.T("Apri la casa d'aste", "Open the auction house"),
			note = running and ns.T("sto leggendo i prezzi: tieni aperta la finestra", "reading the prices: keep the window open")
				or ns.T("leggo tutti i prezzi in pochi secondi", "I read all its prices in a few seconds") },
		{ key = "hover", done = g.hover ~= nil, text = ns.T("Passa il mouse su un oggetto (Maiusc per i dettagli)", "Hover over an item (Shift for details)"),
			note = ns.T("il tooltip dice cosa farne", "the tooltip says what to do with it") },
	}
	local all = steps[1].done and steps[2].done and steps[3].done
	if all and not g.done and ns.db then
		g = store()
		g.done = ns.Now()
	end
	local active = not ns.AppData() and not g.done
	return steps, active and true or false
end

-- The hover is ticked once prices are there to show (a scan, the app's).
local function hovered()
	if not (ns.AppData() or (ns.Scan and ns.Scan.Last())) then return end
	local g = store()
	if not g or g.hover then return end
	g.hover = ns.Now()
	if ns.News then ns.News.Changed() end
end
local function onItemTooltip()
	local g = ns.db and ns.db.guide
	if g and g.hover then return end
	ns.Safe(hovered)
end

-- Once the saved data is there: a player from before the guide (scans
-- already read) is past it; the hover is listened to, after the item
-- tooltip's own lines (Market.lua attaches them as the addon loads).
local attached = false
ns.On("ADDON_LOADED", function(_, addon)
	local db = ns.db
	if addon ~= ns.name or not db then return end
	if type(db.guide) ~= "table" and type(db.scan) == "table" then db.guide = { done = ns.Now() } end
	if attached then return end
	attached = true
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, onItemTooltip)
	elseif GameTooltip and GameTooltip.HookScript then
		GameTooltip:HookScript("OnTooltipSetItem", onItemTooltip)
	end
end)
-- The steps change the home and the minimap's tooltip.
for _, event in ipairs({ "TRADE_SKILL_SHOW", "AUCTION_HOUSE_SHOW" }) do
	ns.On(event, function() if ns.News then ns.News.Changed() end end)
end
