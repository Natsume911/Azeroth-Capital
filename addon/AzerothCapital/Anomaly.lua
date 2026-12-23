-- Azeroth Capital — market resets: an item whose whole offer at the house
-- was bought out and listed again far above its usual price. On 19
-- December 2026 Fire Oil, 29c all week, stood at 18s 11c to 20s, the whole
-- book of 385 units; the seller's guard, which holds a price to half again
-- the usual one, would have written about 44c without a word why.
--
-- The rule is the engine's (capital-core anomaly.rs), checked against the
-- same cases (fixtures/parity.lua `reset`). An item is reset at a house
-- when, on the latest scan of it:
--   1. its usual price is known (History.lua H.Usual: the median of its
--      days, three at least) and no hotfix moved its level lately;
--   2. its cheapest price, bait skipped as the guard skips it (Guard.lua
--      G.Book), is at least A.RESET_RATIO times the usual price and at
--      least A.MIN_GAP above it;
--   3. the whole offer moved: no unit under A.MOVED_RATIO times the usual
--      price, at least A.MIN_UNITS units at A.RESET_RATIO times it or more;
--   4. it is new: a scan within A.NEW_HOURS still had its market value
--      under A.WAS_RATIO times the usual price (the scan before, or
--      yesterday's record of the house). The time the wall was first seen
--      is kept; a wall older than A.OLD_DAYS is the new normal.
-- It is *asked only* until units are seen going from the wall's levels
-- between two scans close together (History.lua's pairs: bought, or taken
-- down and not posted again, which no scan can tell apart); then it is
-- *selling*, with the units gone a day and the hours they were seen over.
--
-- What it changes: one line in the item's tooltip, and the seller's guard:
-- while asked only it keeps the usual-price ceiling and says why; while
-- selling it writes the price just under the wall, for no more units than
-- a quarter of a day's sales at it. No message is sent to anyone.
--
--   db.resets[market][itemID] = { since, sold, secs, at }
--     since  when the wall was first seen; sold, secs: units gone from the
--     wall's levels and the seconds of scan pairs it was seen through; at:
--     the last scan that saw it.

local _, ns = ...
local A = {}
ns.Anomaly = A

local DAY = 86400
A.RESET_RATIO = 3
A.MOVED_RATIO = 2
A.WAS_RATIO = 1.5
A.MIN_GAP = 50
A.MIN_UNITS = 20
A.NEW_HOURS = 48
A.OLD_DAYS = 7
A.SHARE = 0.25
-- A scan of the house older than this says nothing of the market now.
A.RECENT = DAY

local function T(it, en) return ns.T(it, en) end
local function coins(c) return ns.Coins(c) end

-- The most to pay for a unit of a material, from its usual price:
-- A.RESET_RATIO times it. Units asked above it are a reset, bait or a
-- mistake: no list of what to buy counts them as on sale, nor counts the
-- units nobody lists above it. The engine's `pricing::dearest`
-- (fixtures/parity.lua `dearest`). nil without a usual price.
function A.Dearest(usual)
	usual = tonumber(usual)
	return usual and usual > 0 and math.floor(A.RESET_RATIO * usual + 1e-6) or nil
end

-- A.Dearest of an item at this house, and its usual price: the week's
-- (ns.Usual), else the starting price's (History.lua H.Usual: old, but a
-- cap all the same).
function A.MostToPay(itemID)
	local usual = ns.Usual and ns.Usual(itemID) or nil
	if not usual and ns.History and ns.History.Usual then usual = ns.History.Usual(itemID) end
	return A.Dearest(usual), usual
end

-- ------------------------------------------------------------------ rule

-- The new level of a book: its cheapest price once the bait is skipped
-- (Guard.lua G.Book, the engine's `first_real`) and the units at
-- A.RESET_RATIO times the usual price or more; nil when the whole offer
-- did not move. `levels`: { { price, units }, … } cheapest first (perhaps
-- only some: `total` counts every unit); `commodity`: false for goods sold
-- one by one, nil when not known.
function A.Wall(usual, levels, total, commodity)
	usual = tonumber(usual)
	if not usual or usual <= 0 or type(levels) ~= "table" or #levels == 0 then return nil end
	local G = ns.Guard
	local book = G and G.Book(levels, total, { commodity = commodity })
	if not book then return nil end
	local first = book.first or levels[1][1]
	if first < A.RESET_RATIO * usual or first < usual + A.MIN_GAP then return nil end
	local known, under = 0, 0
	for _, l in ipairs(levels) do
		if l[2] > 0 and l[1] < A.MOVED_RATIO * usual then return nil end
		known = known + l[2]
		if l[1] < A.RESET_RATIO * usual then under = under + l[2] end
	end
	local units = math.max(tonumber(total) or 0, known) - under
	if units < A.MIN_UNITS then return nil end
	return { price = first, units = units }
end

-- Whether a scan's market value still had the old market.
function A.WasNormal(mv, usual)
	mv, usual = tonumber(mv), tonumber(usual)
	return mv ~= nil and usual ~= nil and mv > 0 and usual > 0 and mv < A.WAS_RATIO * usual
end

-- The rule (the engine's `anomaly::reset`). c: { usual, moved, levels,
-- total, commodity, now, normal (the last scan with the old market), since
-- (when the wall was first seen, if kept), sold, secs }. Returns { state
-- ("asked" or "selling"), wall, usual, units, since, sold, secs, perDay,
-- cap } or nil.
function A.Rule(c)
	if c.moved then return nil end
	local usual = tonumber(c.usual)
	if not usual or usual <= 0 then return nil end
	local w = A.Wall(usual, c.levels, c.total, c.commodity)
	if not w then return nil end
	local now, since = tonumber(c.now) or ns.Now(), tonumber(c.since)
	if since then
		if now - since > A.OLD_DAYS * DAY then return nil end
	else
		local normal = tonumber(c.normal)
		if not normal or now - normal > A.NEW_HOURS * 3600 then return nil end
		since = now
	end
	local sold, secs = math.max(0, math.floor(tonumber(c.sold) or 0)), math.max(0, tonumber(c.secs) or 0)
	local perDay = sold * DAY / math.max(secs, DAY)
	return { state = sold > 0 and "selling" or "asked", wall = w.price, usual = usual, units = w.units, since = since,
		sold = sold, secs = secs, perDay = perDay, cap = math.max(1, math.floor(perDay * A.SHARE)) }
end

-- The hours the sales were seen over: «6 h», «3 giorni» / «3 days».
function A.Span(secs)
	local hours = math.max(1, math.floor((tonumber(secs) or 0) / 3600 + 0.5))
	if hours < 48 then return string.format("%d h", hours) end
	return string.format(T("%d giorni", "%d days"), math.floor(secs / DAY + 0.5))
end

-- The reset in one line (the engine's `anomaly::text`).
function A.Text(r)
	local head = string.format(T("Mercato ripreso: tutta l'offerta da %s, di solito %s.", "Market reset: the whole offer from %s, usually %s."), coins(r.wall), coins(r.usual))
	if r.state == "selling" then
		return head .. " " .. string.format(T("Venduti %d al nuovo prezzo in %s.", "%d sold at the new price in %s."), r.sold, A.Span(r.secs))
	end
	return head .. " " .. T("Nessuna vendita vista al nuovo prezzo.", "No sale seen at the new price.")
end

-- What the player's own sales realised (the engine's `own_sales_text`).
function A.OwnSalesText(units, net)
	return string.format(T("Le tue vendite: %d a %s nette l'una.", "Your own sales: %d at %s net each."), units, coins(net))
end

-- ------------------------------------------------------------ the record

local function records(market, create)
	local db = ns.db
	if not db or type(market) ~= "string" then return nil end
	if type(db.resets) ~= "table" then
		if not create then return nil end
		db.resets = {}
	end
	local r = db.resets[market]
	if type(r) ~= "table" then
		if not create then return nil end
		r = {}
		db.resets[market] = r
	end
	return r
end

-- An item's usual price at a house and whether a hotfix moved its level
-- lately (History.lua): the addon's own week of the house, else the app's
-- figure when the app's prices are for that house (it applies the same
-- hotfix rule).
function A.Usual(itemID, market)
	local H = ns.History
	if H and H.LevelFrom and H.LevelFrom(itemID, market) then return nil, true end
	local usual, from = nil, nil
	if H then usual, from = H.Usual(itemID, market) end
	-- (Never the starting price: up to thirty days old, it tells no reset.)
	if usual and from ~= "pack" then return usual, false end
	local d = ns.AppData and ns.AppData()
	local u = d and d.market == market and type(d.usual) == "table" and tonumber(d.usual[itemID])
	if u and u > 0 then return u, false end
	return nil, false
end

-- A scanned item's levels ({ { price, units }, … }) and units on sale.
local function levelsOf(p)
	local out, flat = {}, type(p) == "table" and type(p[5]) == "table" and p[5] or {}
	for k = 1, #flat - 1, 2 do
		if tonumber(flat[k]) and tonumber(flat[k + 1]) then out[#out + 1] = { flat[k], flat[k + 1] } end
	end
	if #out == 0 and type(p) == "table" and tonumber(p[1]) then out[1] = { p[1], tonumber(p[2]) or 1 } end
	return out, type(p) == "table" and tonumber(p[2]) or 0
end
A.LevelsOf = levelsOf

-- Whether an item is sold in stacks (the game's stack size), nil when the
-- client does not know it yet.
local function commodity(itemID)
	local info = C_Item and C_Item.GetItemInfo or GetItemInfo
	if not info then return nil end
	local ok, name, _, _, _, _, _, _, stack = pcall(info, itemID)
	stack = ok and name and tonumber(stack)
	if not stack then return nil end
	return stack > 1
end
A.Commodity = commodity

-- Units gone from the wall's levels (A.RESET_RATIO times the usual price
-- or more) between two scans of an item: what was there up to the price
-- both scans still see, less what is there now (History.lua's H.Gone, at
-- the wall's levels).
function A.GoneAtWall(before, after, usual)
	local floor = A.RESET_RATIO * usual
	local function top(p)
		local levels, total = levelsOf(p)
		local kept = 0
		for _, l in ipairs(levels) do kept = kept + l[2] end
		if #levels == 0 then return 0 end
		if kept >= total then return math.huge end
		return levels[#levels][1]
	end
	local function units(p, limit)
		local n = 0
		for _, l in ipairs((levelsOf(p))) do
			if l[1] >= floor and l[1] <= limit then n = n + l[2] end
		end
		return n
	end
	if type(before) ~= "table" then return 0 end
	local limit = math.min(top(before), after and top(after) or math.huge)
	if limit <= 0 then return 0 end
	return math.max(0, units(before, limit) - (after and units(after, limit) or 0))
end

-- The last time a scan of the house had the item's old market, within the
-- last A.NEW_HOURS: the scan before (`previous`), else yesterday's record
-- of the house (any time of yesterday is within 48 hours of now: its
-- start is said).
local function normalAt(itemID, market, usual, previous, now)
	local p = previous and previous.market == market and type(previous.items) == "table" and previous.items[itemID]
	if type(p) == "table" and A.WasNormal(p[4] or p[1], usual) and now - (tonumber(previous.at) or 0) <= A.NEW_HOURS * 3600 then
		return tonumber(previous.at)
	end
	local yesterday = math.floor(now / DAY) - 1
	for _, e in ipairs(ns.History and ns.History.Days(itemID, market) or {}) do
		if e[1] == yesterday and A.WasNormal(e[2], usual) then return yesterday * DAY end
	end
	return nil
end

-- A finished scan (Scan.lua, once its record is written; `pause` may wait
-- for the next frame): the walls of the house found, followed or dropped.
-- `previous`: the house's scan before it, if any.
function A.OnScan(scan, previous, pause)
	local market = type(scan) == "table" and scan.market
	if not (ns.db and type(market) == "string" and type(scan.items) == "table") then return end
	local now = tonumber(scan.at) or ns.Now()
	local kept = records(market) or {}
	local gap = previous and previous.market == market and now - (tonumber(previous.at) or 0)
	local pair = gap and gap > 0 and gap <= ((ns.History and ns.History.PAIR_HOURS) or 6) * 3600
	local out, n = {}, 0
	local function check(id, p)
		local usual, moved = A.Usual(id, market)
		local r = kept[id]
		if type(r) ~= "table" then r = nil end
		-- No unit may stand under twice the usual price: most items stop here,
		-- before the game is asked how they stack.
		if not usual or moved or (tonumber(p[1]) or 0) < A.MOVED_RATIO * usual then return end
		local levels, total = levelsOf(p)
		local c = { usual = usual, levels = levels, total = total, commodity = commodity(id), now = now }
		if r then
			local sold, secs = tonumber(r.sold) or 0, tonumber(r.secs) or 0
			if pair and previous.items then
				sold = sold + A.GoneAtWall(previous.items[id], p, usual)
				secs = secs + gap
			end
			c.since, c.sold, c.secs = tonumber(r.since), sold, secs
		else
			c.normal = normalAt(id, market, usual, previous, now)
		end
		local res = A.Rule(c)
		if res then out[id] = { since = res.since, sold = res.sold, secs = res.secs, at = now } end
	end
	for id, p in pairs(scan.items) do
		if type(p) == "table" and ((tonumber(p[2]) or 0) >= A.MIN_UNITS or kept[id]) then ns.Safe(check, id, p) end
		n = n + 1
		if pause and n % 16 == 0 then pause() end
	end
	-- Written in one go: walls gone, or older than a week, are dropped
	-- (and a house without any, and the table without a house).
	local db = records(market, next(out) ~= nil)
	if db then
		for id in pairs(db) do db[id] = nil end
		for id, r in pairs(out) do db[id] = r end
	end
	local all = ns.db.resets
	for m, r in pairs(type(all) == "table" and all or {}) do
		local newest = 0
		for _, e in pairs(type(r) == "table" and r or {}) do newest = math.max(newest, type(e) == "table" and tonumber(e.at) or 0) end
		if (m ~= market and now - newest > A.OLD_DAYS * DAY) or next(type(r) == "table" and r or {}) == nil then all[m] = nil end
	end
	if type(all) == "table" and next(all) == nil then ns.db.resets = nil end
end

-- ------------------------------------------------------------ the answer

-- The reset of an item at a house (the one the player is at by default),
-- on its latest scan of the last day, or on the search the sell window
-- just made (`book`: { levels, total }, the player's own units left out);
-- nil when there is none.
function A.At(itemID, market, book)
	market = market or (ns.Scan and ns.Scan.Market and ns.Scan.Market())
	local r = itemID and records(market)
	r = r and r[itemID]
	if type(r) ~= "table" then return nil end
	local levels, total
	if type(book) == "table" and type(book.levels) == "table" and #book.levels > 0 then
		levels, total = book.levels, book.total
	else
		local s = ns.Scan and ns.Scan.ForHouse(market)
		local p = s and s.items[itemID]
		if type(p) ~= "table" or ns.Now() - (tonumber(s.at) or 0) > A.RECENT then return nil end
		levels, total = levelsOf(p)
	end
	local usual, moved = A.Usual(itemID, market)
	return A.Rule({ usual = usual, moved = moved, levels = levels, total = total, commodity = commodity(itemID), now = ns.Now(),
		since = r.since, sold = r.sold, secs = r.secs })
end

-- What the player's own auctions of the item realised, from the auction
-- house's invoices every character kept (Capture.lua): units and net
-- copper a unit, after the cut. nil when there are none.
function A.OwnSales(itemID)
	local units, net = 0, 0
	local name = GetItemInfo and GetItemInfo(itemID)
	for _, c in pairs(ns.db and type(ns.db.characters) == "table" and ns.db.characters or {}) do
		for _, e in ipairs(type(c) == "table" and type(c.invoices) == "table" and c.invoices or {}) do
			if type(e) == "table" and e.kind == "sale" and (e.itemId == itemID or (not e.itemId and name and e.item == name)) then
				local n, amount = tonumber(e.n) or 0, tonumber(e.amount) or 0
				if n > 0 and amount > 0 then units, net = units + n, net + amount end
			end
		end
	end
	if units == 0 then return nil end
	return units, math.floor(net / units + 0.5)
end

-- The tooltip's line for an item at the house the player is at, with the
-- player's own realised price when known; nil without a reset.
function A.TooltipLine(itemID)
	local r = A.At(itemID)
	if not r then return nil end
	local text = A.Text(r)
	local units, net = A.OwnSales(itemID)
	if units then text = text .. " " .. A.OwnSalesText(units, net) end
	return text, r
end

-- The seller's guard's words on a reset ("asked" or "selling"): the price
-- it writes (`held`, the usual price's ceiling, while asked only), the
-- units in the window (`qty`). Returns the line and its level.
function A.GuardLine(r, held, qty)
	if r.state ~= "selling" then
		return string.format(T("Il muro è a %s ma nessuno ha ancora comprato a quel prezzo: a %s le compra chi ha ripreso il mercato.",
			"The wall is at %s but nobody has bought at that price yet: at %s they go to whoever reset the market."), coins(r.wall), coins(held or r.usual)), "warn"
	end
	qty = tonumber(qty) or 1
	if qty > r.cap then
		return string.format(T("Mercato ripreso: venduti %d al nuovo prezzo in %s e ne metti %d: al massimo %d alla volta.",
			"Market reset: %d sold at the new price in %s and you post %d: at most %d at a time."), r.sold, A.Span(r.secs), qty, r.cap), "warn"
	end
	return string.format(T("Mercato ripreso, e al nuovo prezzo si vende: %d in %s. Al massimo %d alla volta.",
		"Market reset, and the new price sells: %d in %s. At most %d at a time."), r.sold, A.Span(r.secs), r.cap), "ok"
end
