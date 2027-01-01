-- Azeroth Capital — the seller's guard. The game's sell window fills in the
-- lowest price on sale by itself: one unit listed at half price is enough
-- to make the next seller post a whole stack at that price, and whoever
-- listed it buys the stack back. The guard reads the price you are about to
-- post against what is really on sale (the search the window just made, or
-- your last scan), the merchant's price and the house's cut, and says so
-- in the auction window before you post.
--
-- In the game's own sell window it is one line under the Post button
-- ("prezzo giusto · rende 3g 20s", the bait warning, "attento: sotto il
-- tuo costo"), its reasons on hover; NativeAuction.lua writes the price it
-- works out (G.SellPrice) when an item goes in; under a market reset
-- (Anomaly.lua) the usual price's ceiling and why, or, once the new level
-- sells, just under it for a capped quantity; while someone sells far
-- under the usual price, a price near the usual one for the first two
-- auctions that expire (G.Hold). Beside Auctionator's sale
-- box it is a small box. It never posts, buys or cancels anything: the
-- post button stays the game's own. It needs nothing from the desktop app;
-- with the app's data it also knows the sales per day and your floor.
-- /ac guard turns it (and the written price) off and on.

local _, ns = ...
local G = {}
ns.Guard = G

local LIVE = 180              -- seconds a book read from a search counts as current
local SCAN_MAX_AGE = 2 * 3600 -- a scan's price levels, or a search's past LIVE, are used up to this age
local WALL_SHARE, WALL_MIN = 0.02, 2
local GAP_COMMODITY, GAP_ITEM = 0.10, 0.25
local LOW = 0.20              -- this far under today's value looks low
local HIGH = 0.25             -- this far over the cheapest is far from selling
local DEPOSIT_HEAVY = 0.20    -- a deposit over this share of the takings
local THIN = 20               -- fewer units than this on sale: a thin market
local RANK = { none = 0, ok = 1, warn = 2, bad = 3 }

G.live = {} -- [itemID] = { at, levels, total, commodity, mine, full, market }
-- A piece of gear's variants in the same searches, each its own book:
-- [itemID] = { [variant] = { at, levels, total } }.
G.liveVariants = {}

local function T(it, en) return ns.T(it, en) end
local function money(c) return ns.Money(c) end

-- A call into a window this addon does not own (the game's sell frame,
-- another addon's): nil when it fails or does not exist.
local function try(f, ...)
	if type(f) ~= "function" then return nil end
	local ok, a, b = pcall(f, ...)
	if ok then return a, b end
	return nil
end

-- ------------------------------------------------------------------ book

-- Other sellers' units by price, cheapest first, from normalised search
-- rows ({ unit, qty, own, alt, seller }): { unit, qty, seller's name or
-- nil }. The player's other characters' units (`alt`) are no competition,
-- as the player's own: never under them.
function G.Levels(rows)
	local byPrice, sellers, total = {}, {}, 0
	for _, r in ipairs(rows or {}) do
		if not r.own and not r.alt and type(r.unit) == "number" and r.unit > 0 and (tonumber(r.qty) or 0) > 0 then
			byPrice[r.unit] = (byPrice[r.unit] or 0) + r.qty
			if r.seller and not sellers[r.unit] then sellers[r.unit] = r.seller end
			total = total + r.qty
		end
	end
	local levels = {}
	for unit, qty in pairs(byPrice) do levels[#levels + 1] = { unit, qty, sellers[unit] } end
	table.sort(levels, function(a, b) return a[1] < b[1] end)
	return levels, total
end

-- The lowest price of the player's own units (his other characters' too) in
-- a search's rows; nil when none is his.
function G.Mine(rows)
	local low
	for _, r in ipairs(rows or {}) do
		if (r.own or r.alt) and type(r.unit) == "number" and r.unit > 0 and (tonumber(r.qty) or 0) > 0 and not (low and low <= r.unit) then low = r.unit end
	end
	return low
end

-- The player's own lowest price for an item nobody else sells at this
-- house: the last search of it, else a day's scan newer than that. nil when
-- somebody else sells it, or nothing tells.
function G.OnlyOurs(itemID)
	local S = ns.Scan
	local s = S and S.ForHouse(S.Market())
	local at = s and tonumber(s.at) or 0
	local live = G.live[itemID]
	if live and live.at >= at and ns.Now() - live.at <= SCAN_MAX_AGE and (live.market == nil or live.market == S.Market()) then
		return #live.levels == 0 and live.mine or nil
	end
	local p = s and s.items[itemID]
	if type(p) ~= "table" or ns.Now() - at > SCAN_MAX_AGE then return nil end
	local who = S.Sellers and S.Sellers(s, itemID)
	-- (Every seller's units among the levels the scan kept.)
	if not who or #who.levels == 0 or type(p[5]) ~= "table" then return nil end
	local units = 0
	for k, owner in ipairs(who.levels) do
		if owner ~= false then return nil end
		units = units + (tonumber(p[5][2 * k]) or 0)
	end
	if units < (tonumber(p[2]) or 0) then return nil end
	return tonumber(p[1])
end

-- Reads a book: `real` is the price at which a meaningful quantity is on
-- sale (2 % of the units, at least two; two hours of sales when known),
-- `first` the cheapest price that is not far below it, and the "head" the
-- few units far below it — the bait. `levels` may be only the cheapest
-- ones (a scan keeps five): `total` then counts every unit and `mv`, the
-- market value, stands in when the levels known do not reach the wall.
function G.Book(levels, total, opts)
	opts = opts or {}
	if type(levels) ~= "table" or #levels == 0 then return nil end
	local known = 0
	for _, l in ipairs(levels) do known = known + l[2] end
	total = math.max(tonumber(total) or 0, known)
	local wall = math.max(WALL_MIN, math.ceil(total * WALL_SHARE))
	if opts.sold and opts.sold > 0 then wall = math.max(wall, math.ceil(opts.sold / 12)) end
	wall = math.min(wall, math.max(WALL_MIN, math.ceil(total / 2)))
	local cum, real, realQty = 0, nil, nil
	for _, l in ipairs(levels) do
		cum = cum + l[2]
		if cum >= wall then real, realQty = l[1], l[2] break end
	end
	if not real and known < total then real = tonumber(opts.mv) end
	local gap = opts.commodity == false and GAP_ITEM or GAP_COMMODITY
	local book = { levels = levels, total = total, wall = wall, real = real, realQty = realQty, gap = gap, lowest = levels[1][1], headUnits = 0 }
	if real then
		for _, l in ipairs(levels) do
			if l[1] < real * (1 - gap) then
				book.headUnits = book.headUnits + l[2]
				book.headLow = book.headLow or l[1]
				book.headTop = l[1]
			else
				book.first = l[1]
				break
			end
		end
		book.first = book.first or real
	end
	return book
end

-- Units of other sellers cheaper than `price`.
function G.Ahead(book, price)
	local n = 0
	for _, l in ipairs(book.levels) do
		if l[1] < price then n = n + l[2] else break end
	end
	return n
end

-- Units listed at `price` itself.
function G.Tied(book, price)
	for _, l in ipairs(book.levels) do
		if l[1] == price then return l[2] end
	end
	return 0
end

-- The units a buyer takes before ours at `price`: those cheaper, half of
-- those at the same price, and half of those past the levels known when
-- the price is over them all.
function G.Front(book, price)
	local n, known = 0, 0
	for _, l in ipairs(book.levels) do
		known = known + l[2]
		if l[1] < price then n = n + l[2] elseif l[1] == price then n = n + l[2] / 2 end
	end
	local last = book.levels[#book.levels]
	if last and last[1] < price then n = n + math.max(0, (tonumber(book.total) or known) - known) / 2 end
	return n
end

-- ---------------------------------------------------------------- advice

-- What to say about posting `a.qty` units at `a.price` each.
--   a.book     the book read by G.Book (nil when there is none)
--   a.mv       today's market value, used when there is no book
--   a.vendor   what a merchant pays for one
--   a.cut      the house's cut on a sale (0.05, or 0.15 at Blackwater)
--   a.deposit  the deposit for the whole post, lost if it does not sell
--   a.hours    the auction's length
--   a.sold     units sold a day, when known
--   a.floor    the lowest price that still covers your cost
--   a.duration the length rule's answer (G.Duration), when known
--   a.reset    the item's market reset (Anomaly.lua), when there is one,
--              and a.held the price the guard writes for it
--   a.hold     the price held while someone sells low (G.SellPrice's hold)
--   a.stacks   the item stacks: any unit of it is as good as another
-- Returns { level = "bad" | "warn" | "ok" | "none", lines, suggest, net }.
function G.Assess(a)
	local price = tonumber(a.price)
	if not price or price <= 0 then return nil end
	local out = { level = "none", lines = {}, price = price }
	local function add(level, text)
		out.lines[#out.lines + 1] = { level = level, text = text }
		if RANK[level] > RANK[out.level] then out.level = level end
	end
	local cut = tonumber(a.cut) or 0.05
	local net = math.floor(price * (1 - cut))
	out.net = net
	local book = a.book
	local real = (book and book.real) or tonumber(a.mv)
	local first = (book and book.first) or real
	local gap = book and book.gap or LOW
	local floor, vendor = tonumber(a.floor), tonumber(a.vendor)

	-- The merchant pays as much, at once, with no deposit and no wait.
	if vendor and vendor > 0 and net <= vendor then
		add("bad", string.format(T("Al mercante rende di più: %s l'uno subito, contro %s netti qui.", "The merchant pays more: %s each at once, against %s net here."), money(vendor), money(net)))
	end

	local low = real ~= nil and price < real * (1 - gap)
	-- A market reset (Anomaly.lua): while nobody buys at the new level, a
	-- price far under the wall is the point, not a mistake; the line says
	-- why. While it sells, how much and how many at a time.
	local reset = a.reset
	if reset then
		local text, level = ns.Anomaly.GuardLine(reset, a.held, a.qty)
		add(level, text)
		if reset.state ~= "selling" then
			low = false
			if a.held and price > a.held then out.suggest = a.held end
		end
	end
	if low then
		local loss = math.floor((1 - price / real) * 100 + 0.5)
		if book and book.headUnits > 0 then
			if book.total < THIN then
				add("warn", string.format(T("Prezzo isolato: %d a %s, le altre da %s (poche unità in vendita).", "A price on its own: %d at %s, the rest from %s (few units on sale)."), book.headUnits, money(book.headLow), money(first)))
			elseif book.realQty then
				add("bad", string.format(T("Sembra un'esca: solo %d a %s, poi %d a %s. Copiare quel prezzo ti costa il %d%%.", "This looks like bait: only %d at %s, then %d at %s. Copying that price costs you %d%%."), book.headUnits, money(book.headLow), book.realQty, money(real), loss))
			else
				add("bad", string.format(T("Sembra un'esca: solo %d a %s, mentre il valore di oggi è %s. Copiare quel prezzo ti costa il %d%%.", "This looks like bait: only %d at %s, while today's value is %s. Copying that price costs you %d%%."), book.headUnits, money(book.headLow), money(real), loss))
			end
		else
			add("warn", string.format(T("Sembra basso: il %d%% sotto il prezzo di oggi (%s).", "This looks low: %d%% under today's price (%s)."), loss, money(real)))
		end
		local suggest = math.max(first - 1, floor or 0, G.MerchantFloor(vendor, cut) or 0)
		if suggest > price then out.suggest = suggest end
	end

	-- Someone is selling low: why the price is held, and the market's one
	-- click away; at the market's price, the held one offered back.
	local hold = not reset and a.hold or nil
	local held = hold and price == hold.price
	if held then
		add("ok", G.HoldText(hold, true))
		out.suggest = hold.market
	elseif hold and price < hold.price then
		if hold.kind == "dip" then add("warn", G.HoldText(hold)) end
		out.suggest = hold.price
	end
	out.hold = hold

	if floor and price < floor then
		add("warn", string.format(T("Sotto il tuo minimo di %s: a meno vendi in perdita.", "Under your floor of %s: below it you sell at a loss."), money(floor)))
	end

	-- At the lowest price of goods that stack: the last one listed sells
	-- first, so going a copper under it adds nothing.
	if book and a.stacks and not low and not held and price == book.lowest then
		local tied = G.Tied(book, price)
		if tied > 0 then
			add("ok", string.format(T("Allo stesso prezzo vende prima chi mette per ultimo: la tua passa davanti alle %d già in vendita.", "At the same price the last one listed sells first: yours goes before the %d already on sale."), tied))
		end
	end

	-- How long the cheaper units take to sell before yours.
	if book and not low and not held then
		local ahead = G.Ahead(book, price)
		local hours = tonumber(a.hours) or 24
		if a.sold and a.sold > 0 and ahead > 0 then
			if ahead / a.sold * 24 > hours then
				add("warn", string.format(T("Davanti hai %d unità più economiche e se ne vendono circa %d al giorno: difficile che venda in %d ore.", "%d cheaper units are ahead of you and about %d sell a day: unlikely to sell in %d hours."), ahead, math.floor(a.sold + 0.5), hours))
			else
				add("ok", string.format(T("Davanti hai %d unità più economiche; se ne vendono circa %d al giorno.", "%d cheaper units are ahead of you; about %d sell a day."), ahead, math.floor(a.sold + 0.5)))
			end
		elseif first and price > first * (1 + HIGH) then
			add("warn", string.format(T("Il %d%% sopra il più economico (%s): davanti hai %d unità.", "%d%% over the cheapest (%s): %d units are ahead of you."), math.floor((price / first - 1) * 100 + 0.5), money(first), ahead))
		end
	end

	-- The length of the auction, worked out (G.Duration): the one that
	-- nets most, how soon it sells, and what the other would do. Where none
	-- brings more than a merchant pays on average, the deposits lost counted,
	-- that is said instead (once: not beside a net under his price).
	local d = a.duration
	if type(d) == "table" and d.reason == "not_worth" and vendor and vendor > 0 and net > vendor and not held then
		local best = G.Outcome(d, d.best)
		add("warn", string.format(T("Il mercante rende di più in media: %s l'uno subito, contro circa %s qui, contando le volte che scade.", "A merchant gives more on average: %s each at once, against about %s here, counting the times it expires."), money(vendor), money(math.max(0, math.floor(vendor + best.net + 0.5)))))
	elseif type(d) == "table" and d.best and d.reason ~= "not_worth" and not held then
		local best = G.Outcome(d, d.best)
		local alt = G.Outcome(d, d.best == 24 and 8 or 24)
		local q = tonumber(a.qty) or 1
		local text = string.format(T("Metti %d h", "Post for %d h"), d.best)
		if d.hours and d.hours > 48 then
			text = text .. string.format(T(": vende in circa %d giorni", ": sells in about %d days"), math.floor(d.hours / 24 + 0.5))
		elseif d.hours then
			text = text .. string.format(T(": vende in circa %d h", ": sells in about %d h"), math.max(1, math.floor(d.hours + 0.5)))
		end
		if alt and best then
			local miss = math.floor((1 - alt.p_first) * 10 + 0.5)
			local diff = math.floor((alt.net - best.net) * q + 0.5)
			text = text .. string.format(T("; a %d h scade %d volte su 10, %s%s.", "; at %d h it expires %d times in 10, %s%s."), alt.hours, miss, diff < 0 and "-" or "+", money(math.abs(diff)))
		else
			text = text .. "."
		end
		local chosen = tonumber(a.hours)
		add(chosen and chosen ~= d.best and "warn" or "ok", text)
	end

	out.floor = floor
	local deposit, qty = tonumber(a.deposit), tonumber(a.qty)
	if deposit and deposit > 0 and qty and qty > 0 and deposit >= DEPOSIT_HEAVY * net * qty then
		add("warn", string.format(T("Deposito alto: %s, persi se non vende (il %d%% dell'incasso).", "A heavy deposit: %s, lost if it does not sell (%d%% of the takings)."), money(deposit), math.floor(deposit / (net * qty) * 100 + 0.5)))
	end

	if out.level == "none" and real then
		add("ok", string.format(T("In linea con quello che è in vendita (da %s).", "In line with what is on sale (from %s)."), money(first)))
	elseif book and not real then
		add("none", string.format(T("Solo %d in vendita (da %s): troppo poche per fare da riferimento.", "Only %d on sale (from %s): too few to be a reference."), book.total, money(book.lowest)))
	end
	table.sort(out.lines, function(x, y)
		if RANK[x.level] ~= RANK[y.level] then return RANK[x.level] > RANK[y.level] end
		return false
	end)
	out.netLine = string.format(T("Netto se vende: %s l'uno (taglio %d%%)", "Net if it sells: %s each (%d%% cut)"), money(net), math.floor(cut * 100 + 0.5))
	if deposit and deposit > 0 then
		out.netLine = out.netLine .. string.format(T(" · deposito %s", " · deposit %s"), money(deposit))
	end
	return out
end

-- ------------------------------------------------------------------ data

-- The book of a variant of a piece of gear (ns.VariantFromLink's): the
-- search the client just received, its listings of that variant; else
-- what Scan.lua S.VariantPrice has of it at this house, up to two hours
-- old: the variant's levels in the last scan, or the last search that saw
-- the variant when it is newer ("search": that search's own levels while
-- they are still at hand, else its lowest price and units as one level).
-- Other variants are no reference: nil when none saw it.
function G.VariantBook(itemID, variant, sold)
	local live = G.liveVariants[itemID] and G.liveVariants[itemID][variant]
	if live and ns.Now() - live.at <= LIVE then
		return G.Book(live.levels, live.total, { commodity = false, sold = sold }), "live"
	end
	local S = ns.Scan
	if not (S and S.VariantPrice) then return nil, nil end
	local min, mv, qty, flat, from, at = S.VariantPrice(itemID, variant)
	at = tonumber(at)
	if not (min and at and ns.Now() - at <= SCAN_MAX_AGE) then return nil, nil end
	-- (The scan S.VariantPrice reads, and the searches of its house: this
	-- house's only.)
	local s = S.Current() or S.ForHouse(S.Market())
	if ((s and s.market) or S.Market()) ~= S.Market() then return nil, nil end
	if from == "search" then
		if live and live.at >= at and #live.levels > 0 then
			return G.Book(live.levels, live.total, { commodity = false, sold = sold }), "search"
		end
		qty = math.max(1, math.floor(tonumber(qty) or 1))
		return G.Book({ { min, qty } }, qty, { commodity = false, sold = sold }), "search"
	end
	if from ~= "scan" or not s then return nil, nil end
	local levels = {}
	for i = 1, #(flat or {}) - 1, 2 do levels[#levels + 1] = { flat[i], flat[i + 1] } end
	if #levels == 0 then levels[1] = { min, 1 } end
	return G.Book(levels, qty, { commodity = false, sold = sold, mv = mv }), "scan"
end

-- The price levels of a scan's line that others sell at, { { unit, units },
-- … }, and the units listed in all. A level only the player's own characters
-- sell at (the scan says who sells at its levels) is left out, as a search's
-- own rows are.
local function scanLevels(s, itemID)
	local p = s.items[itemID]
	local who = ns.Scan.Sellers and ns.Scan.Sellers(s, itemID)
	local levels, flat, total = {}, type(p[5]) == "table" and p[5] or {}, tonumber(p[2]) or 0
	for i = 1, #flat - 1, 2 do
		if tonumber(flat[i]) and tonumber(flat[i + 1]) then
			if who and who.levels[(i + 1) / 2] == false then
				total = total - flat[i + 1]
			else
				levels[#levels + 1] = { flat[i], flat[i + 1] }
			end
		end
	end
	if #levels == 0 and tonumber(p[1]) and not who then levels[1] = { p[1], 1 } end
	return levels, total
end

-- Whether `unit` is what one of the player's characters asks for the item at
-- this house: the lowest price a browse tells does not say whose it is.
local function asked()
	local out, A = {}, ns.Auctions
	local house = ns.CurrentHouse and ns.CurrentHouse() == "neutral" and "n" or "f"
	for _, c in pairs(A and A.Open and ns.db and type(ns.db.characters) == "table" and ns.db.characters or {}) do
		for _, p in ipairs(type(c) == "table" and A.Open(c) or {}) do
			if p.item and p.price and (p.house == "n" and "n" or "f") == house then out[p.item .. ":" .. p.price] = true end
		end
	end
	return out
end
local function asksIt(itemID, unit)
	local all = ns.Memo and ns.Memo("guard:asked", asked) or asked()
	return all[itemID .. ":" .. unit] == true
end

-- What others sell of an item at the house the player is at, as last seen:
-- the newest word wins. { levels ({ { unit, units }, … }, cheapest first),
-- total, commodity, mv (the scan's market value), whole (the levels are a
-- search's own, all of them) }, where it comes from and when:
--   "live"    the search the client received in the last LIVE seconds;
--   "search"  a search older than that, and newer than the last scan: of its
--             own levels while they are at hand, else the scan's put right
--             by the lowest price it saw (those under it are gone, one
--             cheaper than them all is added);
--   "scan"    the last scan of this house, `age` seconds old at most
--             (SCAN_MAX_AGE), when nothing searched since.
-- (A search used to count for LIVE seconds and the older scan came back
-- after them: a flask that lost 1g 50s a craft was said to bring 2g 82s
-- three minutes later.)
function G.Newest(itemID, age)
	local S, now, live = ns.Scan, ns.Now(), G.live[itemID]
	if not (S and S.Market) then
		if live and now - live.at <= LIVE then return { levels = live.levels, total = live.total, commodity = live.commodity, whole = true }, "live", live.at end
		return nil
	end
	local market = S.Market()
	-- (This house's: the newest scan may be another's, Blackwater's or the
	-- other faction's.)
	local s = S.ForHouse(market)
	local at = s and tonumber(s.at) or 0
	local min, qty, seen = S.Seen(itemID, market, 0)
	local b, from
	-- (An answer with nothing in it says that nobody sells it only when the
	-- client said it was whole, or showed the player's own.)
	if live and #live.levels == 0 and not (live.full or live.mine) then live = nil end
	if live and now - live.at <= LIVE then
		b, from, at = { levels = live.levels, total = live.total, commodity = live.commodity, whole = true }, "live", live.at
	elseif live and live.at > at and live.market == market and now - live.at <= SCAN_MAX_AGE and (live.commodity or seen == live.at) then
		-- (Of goods sold one by one, only a search that showed them all: one
		-- of a suffix says nothing of the plain copies, Scan.lua
		-- S.OnItemSearch.)
		b, from, at = { levels = live.levels, total = live.total, commodity = live.commodity, whole = true }, "search", live.at
	elseif s and now - at <= (age or SCAN_MAX_AGE) then
		if type(s.items[itemID]) == "table" then
			local levels, total = scanLevels(s, itemID)
			b, from = { levels = levels, total = total, mv = tonumber(s.items[itemID][4]) }, "scan"
		elseif min and seen > at then
			-- (None on sale at the scan: listed since.)
			b, from = { levels = {}, total = 0 }, "scan"
		end
	end
	if not b then return nil end
	if not (min and seen > at) then return b, from, at end
	local levels, gone = {}, 0
	for _, l in ipairs(b.levels) do
		if l[1] >= min then levels[#levels + 1] = l else gone = gone + l[2] end
	end
	local total, kept = math.max(0, tonumber(qty) or 0), math.max(0, (tonumber(b.total) or 0) - gone)
	if not (levels[1] and levels[1][1] == min) and not asksIt(itemID, min) then
		-- (How many are at it, the browse does not say: those on sale now
		-- that the levels do not account for, one at least.)
		table.insert(levels, 1, { min, math.max(1, total - kept) })
	end
	return { levels = levels, total = total > 0 and total or kept, commodity = b.commodity, mv = math.max(b.mv or 0, min) }, "search", seen
end

-- The book of an item, read from what was last seen of it (G.Newest).
-- Second value: where it comes from; third: when.
function G.BookFor(itemID, sold, commodity)
	local b, from, at = G.Newest(itemID)
	if not b then return nil, nil end
	if b.commodity ~= nil then commodity = b.commodity end
	local book = G.Book(b.levels, b.total, { commodity = commodity, sold = sold, mv = b.mv })
	if book then book.whole = b.whole end
	return book, from, at
end

function G.VendorPrice(itemID)
	local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	if not info then return nil end
	local sell = select(11, info(itemID))
	return type(sell) == "number" and sell > 0 and sell or nil
end

function G.Cut()
	return ns.CurrentHouse and ns.CurrentHouse() == "neutral" and 0.15 or 0.05
end

-- The lowest price that nets more than a merchant pays (`vendor`) once the
-- house's `cut` is taken (the net rounded down, as G.Assess counts it):
-- under it the merchant pays as much at once, with no deposit and no wait.
-- nil without a merchant's price.
function G.MerchantFloor(vendor, cut)
	vendor, cut = tonumber(vendor), tonumber(cut) or G.Cut()
	if not (vendor and vendor > 0 and cut >= 0 and cut < 1) then return nil end
	local keep = 1 - cut
	local p = math.ceil((vendor + 1) / keep)
	-- (Each way by a copper where the division is not exact.)
	while p > 1 and math.floor((p - 1) * keep) > vendor do p = p - 1 end
	while math.floor(p * keep) <= vendor do p = p + 1 end
	return p
end

-- The deposit of a 24-hour auction as a share of what a merchant pays for
-- the units listed: the rate the game asked the last time the player
-- posted for 24 hours at that kind of house (recorded then), else the
-- engine's schedule (60 % at a faction house, 300 % at Blackwater, the
-- latter not yet confirmed in game). The deposit comes back on a sale.
G.DEPOSIT_LONG = { faction = 0.60, neutral = 3.00 }
function G.DepositRate(neutral)
	local seen = ns.db and type(ns.db.depositRate) == "table" and ns.db.depositRate[neutral and "neutral" or "faction"]
	if type(seen) == "number" and seen > 0 and seen < 20 then return seen end
	return neutral and G.DEPOSIT_LONG.neutral or G.DEPOSIT_LONG.faction
end

-- The chance that a unit of a lot of `units` put at the first price for a
-- day sells before the listing expires, from the item's sales a day: the
-- mean over the lot of what real auctions did (G.SellsOut), each unit
-- waiting for those before it. A lot counts as the usual one at least (a
-- tenth of a day's sales), so that one unit and a stack are worth the same a
-- unit. An even chance when the sales are unknown. The engine's `lot_sells`
-- (capital-core liquidity.rs), checked against fixtures/parity.lua.
G.USUAL_LOT = 0.10
function G.SellThrough(sold, units)
	if type(sold) ~= "number" or sold < 0 or sold ~= sold then return 0.5 end
	if sold == 0 then return 0.05 end
	local q = math.max(1, sold * G.USUAL_LOT, tonumber(units) or 1)
	local c = G.ODDS * math.max(0.5, sold) ^ -G.ODDS_PACE
	-- The integral of 1 / (1 + c√x) from 0 to x.
	local function upto(x)
		local z = c * math.sqrt(x)
		return 2 / (c * c) * (z - math.log(1 + z))
	end
	return math.max(0.05, math.min(0.95, (upto((q + 0.5) / sold) - upto(0.5 / sold)) * sold / q))
end

-- Deposits expected to be lost before `qty` units sell: a listing that
-- expires keeps its deposit and the units are listed again, at most
-- RELISTS times (after that a player sells to a merchant or stops).
-- deposit × Σ (1 − p)^k for k = 1…RELISTS: the engine's rule.
G.RELISTS = 3
function G.ExpectedDepositLoss(vendor, qty, p, neutral)
	vendor, qty = tonumber(vendor), tonumber(qty) or 1
	if not vendor or vendor <= 0 or qty <= 0 then return 0 end
	p = math.max(0, math.min(1, tonumber(p) or 0.5))
	local deposit = vendor * qty * G.DepositRate(neutral)
	local lost, miss = 0, 1
	for _ = 1, G.RELISTS do
		miss = miss * (1 - p)
		lost = lost + miss
	end
	return math.floor(deposit * lost + 0.5)
end

local HOURS = { 2, 8, 24 }

-- ------------------------------------------------------- the length rule
-- The engine's `pick_duration` (capital-core duration.rs), checked against
-- the same cases (fixtures/parity.lua). Per unit, for each length:
-- E = margin × F − rate × merchant price × X, F the chance the lot sells
-- within three listings, X the listings expected to expire; each listing
-- posted at a session of the player (the first now), with the chance real
-- auctions had against the sales of its hours of the day (G.SellsOut). The
-- longest wins within 2 % of the margin.

-- How sales spread over the hours of the day (UTC): the engine's RHYTHM.
G.RHYTHM = { [0] = 1.161, 1.096, 1.032, 0.968, 0.904, 0.839, 0.775, 0.711, 0.749, 0.788, 0.826, 0.865, 0.904, 0.942, 0.981, 1.019, 1.058, 1.096, 1.135, 1.174, 1.212, 1.251, 1.289, 1.225 }
G.TIE = 0.02
G.RATES = { faction = { 0.05, 0.20, 0.60 }, neutral = { 0.25, 1.00, 3.00 } }

function G.SessionHours(n)
	n = tonumber(n) or 1
	if n <= 1 then return { 21 } end
	if n == 2 then return { 13, 21 } end
	return { 8, 13, 21 }
end

-- The hours (UTC) players of a region list at until a week of their own is
-- measured: their local evening, lunch and morning. Conventions, not
-- measures (Europe's evening about 20 UTC, the Americas' about 02 UTC). The
-- engine's `regional_session_hours` (duration.rs), checked against
-- fixtures/parity.lua.
G.REGION_HOURS = { eu = { 20, 12, 7 }, us = { 2, 18, 13 }, kr = { 12, 4, 23 }, tw = { 13, 5, 0 } }
function G.RegionalHours(region, n)
	local r = G.REGION_HOURS[region or ""]
	if not r then return G.SessionHours(n) end
	n = tonumber(n) or 1
	local out = { r[1] }
	if n >= 2 then out[#out + 1] = r[2] end
	if n >= 3 then out[#out + 1] = r[3] end
	table.sort(out)
	return out
end

-- The hours (UTC) a player starts his sessions at, from his days at the
-- auction house (`days`: the hours in game of each, one bit an hour): the
-- first hour of each run (a run across midnight starts the evening before),
-- the n most frequent starts at least three hours apart (the earlier hour
-- on a tie), in order; nil under seven days. The engine's
-- `measured_session_hours`, checked against fixtures/parity.lua.
local function bit(mask, h) return math.floor(mask / 2 ^ h) % 2 == 1 end
function G.MeasuredHours(days, n)
	local masks = {}
	for _, d in ipairs(days or {}) do
		d = (tonumber(d) or 0) % 2 ^ 24
		if d > 0 then masks[#masks + 1] = d end
	end
	if #masks < 7 then return nil end
	local counts = {}
	for h = 0, 23 do counts[h] = 0 end
	for _, d in ipairs(masks) do
		for h = 0, 23 do
			if bit(d, h) and not bit(d, (h + 23) % 24) then counts[h] = counts[h] + 1 end
		end
	end
	local order = {}
	for h = 0, 23 do if counts[h] > 0 then order[#order + 1] = h end end
	table.sort(order, function(a, b)
		if counts[a] ~= counts[b] then return counts[a] > counts[b] end
		return a < b
	end)
	n = math.max(1, math.min(3, tonumber(n) or 1))
	local picked = {}
	for _, h in ipairs(order) do
		if #picked >= n then break end
		local ok = true
		for _, p in ipairs(picked) do
			local d = math.abs(p - h)
			if math.min(d, 24 - d) < 3 then ok = false end
		end
		if ok then picked[#picked + 1] = h end
	end
	if #picked == 0 then return nil end
	table.sort(picked)
	return picked
end

-- The hours the player lists at: the app's (measured or by region), else
-- the addon's own week of days at the auction house, else the region's.
function G.ListHours()
	local d = ns.AppFile()
	if d and type(d.hours) == "table" and #d.hours > 0 then return d.hours end
	return ns.Once("hours", function()
		local n = G.Sessions()
		local c = ns.Char()
		local masks = ns.Play and ns.Play.DayMasks and ns.Play.DayMasks(c)
		return G.MeasuredHours(masks, n) or G.RegionalHours(c and c.region, n)
	end)
end

-- (The rhythm of a stretch of hours: 24 starts for three lengths, asked
-- for each lot; kept, as the table they rest on never changes.)
local stretches, stretchesOf = {}, nil
local function rhythmOver(start, hours)
	if hours <= 0 then return 1 end
	if stretchesOf ~= G.RHYTHM then stretches, stretchesOf = {}, G.RHYTHM end
	local kept = stretches[hours]
	if not kept then
		kept = {}
		stretches[hours] = kept
	end
	if kept[start] then return kept[start] end
	local sum = 0
	for i = 0, hours - 1 do sum = sum + G.RHYTHM[(start + i) % 24] end
	kept[start] = sum / hours
	return kept[start]
end

-- The chance a listing sells whole before its time is up: `ahead` and `own`
-- the units before it and its own, each over the sales of its hours, `sold`
-- the item's sales a day. The engine's `sells_out`
-- (capital-core liquidity.rs), measured on 284,000 real auctions put at the
-- lowest price at the 36 houses and followed to their end: an item that
-- sells 300 a day goes 86 times in 100 with a hundredth of those sales to
-- wait for, 66 with a tenth, 38 with all of them. `above`: its price over
-- the first real one (nil: at it); others go on listing under a dearer one,
-- so the more there is before it the less it goes.
G.ODDS, G.ODDS_PACE = 4, 0.155
local function over(above) return above and above > 1 and math.log(above) or 0 end
function G.SellsOut(ahead, own, sold, above)
	if ahead ~= ahead or own ~= own or sold ~= sold then return 0 end
	ahead = math.max(0, ahead)
	return 1 / (1 + G.ODDS * math.sqrt(ahead + math.max(0, own)) * math.max(0.5, sold) ^ -G.ODDS_PACE * (1 + over(above) * ahead))
end

-- The load that sells out half of the times: its root solves c·y³ + y = m,
-- `c` the price's weight times the part of the load ahead (Newton, from the
-- right of it).
local function evenLoad(sold, c)
	local m = math.max(0.5, sold) ^ G.ODDS_PACE / G.ODDS
	local y = m
	if c > 0 then for _ = 1, 30 do y = y - (c * y * y * y + y - m) / (3 * c * y * y + 1) end end
	return y * y
end

-- The hours within which a lot is sold half of the times, listed for `d`
-- hours at a time, when one listing sells it `p` of the times: those by
-- which the units before and the lot go, or, when one listing is not enough,
-- the listings it takes. nil when it never sells. The engine's
-- `hours_to_sell`.
function G.HoursToSell(q, ahead, above, perHour, d, p)
	if q <= 0 then return 0 end
	if not (p > 0 and perHour > 0 and d > 0) then return nil end
	if p < 0.5 then return d * math.log(0.5) / math.log(1 - p) end
	ahead = math.max(0, ahead)
	return math.min(d, (ahead + q) / (perHour * evenLoad(perHour * 24, over(above) * ahead / (ahead + q))))
end

-- The chance one listing of `d` hours sells the lot (the engine's
-- `sell_odds(…).p_first`).
function G.SellOut(q, ahead, perHour, d, correction, above)
	local rate = math.max(0, perHour) * ((tonumber(correction) and correction > 0) and correction or 1)
	if q <= 0 then return 1 end
	if rate * d <= 0 then return 0 end
	return G.SellsOut(math.max(0, ahead) / (rate * d), q / (rate * d), rate * 24, above)
end

-- The first hour from `at` on that is one of the sessions' (hours of the
-- day, 0 to 23); `at` without any.
local function nextSession(at, sessions)
	local wait
	for k = 1, #sessions do
		local w = (sessions[k] - at) % 24
		if not wait or w < wait then wait = w end
	end
	return at + (wait or 0)
end

-- lot = { margin, vendor, rates = { r2, r8, r24 }, qty, ahead, above, sold,
-- sessions = { hours }, hour, correction }. Returns { best, per = { { hours,
-- p_first, sold, lost, net } × 3 }, reason = "best" | "tie_longer" |
-- "not_worth" (a merchant nets more on average: the length that loses least) }.
function G.PickDuration(lot)
	local perHour = math.max(0, tonumber(lot.sold) or 0) / 24
	local per = {}
	for k, d in ipairs(HOURS) do
		local at = (tonumber(lot.hour) or 21) % 24
		local unsold, sold, lost, first = 1, 0, 0, 0
		for listing = 1, 3 do
			local p = G.SellOut(tonumber(lot.qty) or 1, tonumber(lot.ahead) or 0, perHour * rhythmOver(at % 24, d), d, lot.correction, lot.above)
			if listing == 1 then first = p end
			sold = sold + unsold * p
			unsold = unsold * (1 - p)
			lost = lost + unsold
			at = nextSession(at + d, lot.sessions or { 21 })
		end
		local net = lot.margin * sold - lot.rates[k] * math.max(0, lot.vendor or 0) * lost
		per[k] = { hours = d, p_first = first, sold = sold, lost = lost, net = net }
	end
	local top = -math.huge
	for _, o in ipairs(per) do if o.net > top then top = o.net end end
	local argmax
	for k, o in ipairs(per) do if not argmax and o.net == top then argmax = k end end
	local tie = G.TIE * math.max(0, lot.margin)
	local chosen = argmax
	for k = 3, 1, -1 do
		if per[k].net >= top - tie - 1e-9 then chosen = k break end
	end
	return { best = per[chosen].hours, per = per, reason = top <= 0 and "not_worth" or chosen == argmax and "best" or "tie_longer" }
end

function G.Outcome(d, hours)
	for _, o in ipairs(d.per or {}) do if o.hours == hours then return o end end
	return nil
end

-- The deposit rates of this kind of house: those the game asked here
-- (recorded at each post), else the engine's schedule.
function G.DepositRates(neutral)
	local kind = neutral and "neutral" or "faction"
	local seen = ns.db and type(ns.db.depositRates) == "table" and ns.db.depositRates[kind]
	local out = {}
	for k = 1, 3 do
		local r = type(seen) == "table" and tonumber(seen[k])
		out[k] = (r and r > 0 and r < 20) and r or G.RATES[kind][k]
	end
	return out
end

-- The deposit the game asks to post `n` of an item at `normal`, at the
-- length the seller's guard advises (the longest, the largest deposit,
-- when it cannot say).
local SLOT = { [2] = 1, [8] = 2, [24] = 3 }
function G.Deposit(itemID, n, normal, rates)
	rates = rates or G.DepositRates(G.Cut() > 0.05)
	local d = G.Duration(itemID, n, normal)
	return math.floor((G.VendorPrice(itemID) or 0) * n * (rates[SLOT[d and d.best] or 3] or rates[#rates]))
end

-- The lines of what to post (`list`: i, need or n, normal) the character's
-- gold pays the deposits of, in their order; of a line it pays in part, as
-- many units (`need`, with their share of `net`). When it pays for none,
-- second value the smallest deposit asked (copper).
function G.DepositsPaid(list)
	local gold = (GetMoney and GetMoney()) or 0
	local rates = G.DepositRates(G.Cut() > 0.05)
	local out, least = {}, nil
	for _, l in ipairs(list) do
		local n = tonumber(l.need) or tonumber(l.n) or 1
		local asks = G.Deposit(l.i, n, l.normal, rates)
		if asks <= gold then
			gold = gold - asks
			out[#out + 1] = l
		else
			if not least or asks < least then least = asks end
			-- (Fewer units never ask more; as many as this deposit's share.)
			local k = math.floor(gold / (asks / n))
			while k > 0 and G.Deposit(l.i, k, l.normal, rates) > gold do k = k - 1 end
			if k > 0 then
				local part = {}
				for key, v in pairs(l) do part[key] = v end
				part.need, part.net = k, tonumber(l.net) and math.floor(l.net * k / n + 0.5) or nil
				gold = gold - G.Deposit(l.i, k, l.normal, rates)
				out[#out + 1] = part
			end
		end
	end
	return out, #out == 0 and least or nil
end

-- Times a day the player lists: what the app measured or was told, else
-- what the addon saw of its own days, else once.
function G.Sessions()
	local d = ns.AppFile()
	if d and tonumber(d.sessions) then return math.max(1, math.min(3, d.sessions)) end
	local n = ns.Play and ns.Play.SessionsPerDay and ns.Play.SessionsPerDay()
	return n or 1
end

-- What the app worked out for selling an item (its `sell` table: d the
-- hours, s how soon), when it is of this house and speaks of `price`: a
-- listing at the first real price on sale (`first`, nil when not known), or
-- at the one it was worked out for above that (`a`: held while someone sells
-- low). Any dearer one waits for others the app did not count.
function G.AppSell(itemID, price, first)
	local d = not G.ForeignHouse() and ns.AppData()
	local line = d and type(d.sell) == "table" and d.sell[itemID]
	if type(line) ~= "table" then return nil end
	price, first = tonumber(price), tonumber(first)
	if price and first and price > first and not (tonumber(line.a) and price <= line.a) then return nil end
	return line
end

-- The length to post `qty` of an item at `price`: the rule above on what is
-- known now, the hours it takes. nil without sales a day. `book`: what is on
-- sale (G.BookFor's; looked for when nil).
function G.Duration(itemID, qty, price, book)
	local sold = G.SoldHere(itemID)
	if not (tonumber(sold) and sold > 0 and tonumber(price)) then return nil end
	qty = math.max(1, tonumber(qty) or 1)
	book = book or G.BookFor(itemID, sold)
	local neutral = G.Cut() > 0.05
	local vendor = G.VendorPrice(itemID) or 0
	local net = math.floor(price * (1 - G.Cut()))
	-- (At a price others ask too, the last one listed goes first.)
	local ahead = book and G.Front(book, price) - G.Tied(book, price) / 2 or 0
	local first = book and (book.first or book.lowest)
	local above = first and first > 0 and price / first or 1
	local hour = math.floor(ns.Now() / 3600) % 24
	local a = G.PickDuration({ margin = net - vendor, vendor = vendor, rates = G.DepositRates(neutral), qty = qty, ahead = ahead, above = above,
		sold = sold, sessions = G.ListHours(), hour = hour })
	-- The app knows more (the player's hours, what came of his own
	-- auctions): its answer stands (the outcomes above still say what the
	-- other length does).
	local line = G.AppSell(itemID, price, first)
	local appHours = line and tonumber(line.d)
	if appHours and a.reason ~= "not_worth" and G.Outcome(a, appHours) then a.best, a.reason = appHours, "app" end
	a.first = first
	a.hours = G.HoursToSell(qty, ahead, above, sold / 24, a.best, G.Outcome(a, a.best).p_first)
	return a
end

-- Whether the app's data is of another house than the one the player stands
-- at (Blackwater, with the faction's in the app): its sales a day, its
-- plan's floors and its lengths say nothing here. `ctx`: valueHere's.
local function foreignHouse(ctx)
	if ctx and ctx.foreign ~= nil then return ctx.foreign end
	local Q = ns.Queue
	local foreign = ns.AppData() ~= nil and Q ~= nil and Q.HouseMatches ~= nil and not Q.HouseMatches()
	if ctx then ctx.foreign = foreign end
	return foreign
end
G.ForeignHouse = foreignHouse

-- An item's sales a day at the house the player stands at.
function G.SoldHere(itemID)
	if foreignHouse() then return ns.History and (ns.History.Sold(itemID, ns.Scan.Market())) or nil end
	return (select(3, ns.GetPrice(itemID)))
end

-- Today's value of an item at the house the player stands at, and the
-- sales a day: from an older scan of this house, else from the app when
-- its prices are for this house, else from Auctionator at a faction house
-- (its prices mix Blackwater's with the faction's: no word on Blackwater
-- alone). Prices of another house are no reference.
-- `ctx`: a table kept by a caller that asks for many items at once, so the
-- house is checked once for all of them.
local function valueHere(itemID, ctx)
	local min, market, sold = ns.GetPrice(itemID)
	-- (The app's sales a day are its house's: not Blackwater's.)
	if foreignHouse(ctx) then sold = ns.History and (ns.History.Sold(itemID, ns.Scan.Market())) or nil end
	local source = ns.PriceSource and ns.PriceSource(itemID)
	if source == "scan" then
		-- (The scan the price is from, not the newest of any house: that is
		-- Blackwater's after a visit there. With no scan newer than the
		-- app's data, a search made since: of the app's house.)
		local s = ns.Scan.Current()
		local from
		if s then from = s.market else from = ns.PricedMarket() end
		if from == ns.Scan.Market() then return market or min, sold, "scan" end
		return nil, sold, nil
	end
	if source == "auctionator" then
		if ns.CurrentHouse and ns.CurrentHouse() == "neutral" then return nil, sold, nil end
		return market or min, sold, "auctionator"
	end
	-- A starting price (Pack.lua): only this house's.
	if source == "pack" then
		if ns.PricedMarket() ~= ns.Scan.Market() then return nil, sold, nil end
		return market or min, sold, "pack"
	end
	if (market or min) and ns.Queue and ns.Queue.HouseMatches then
		local here = ctx and ctx.house
		if here == nil then
			here = ns.Queue.HouseMatches() and true or false
			if ctx then ctx.house = here end
		end
		if not here then return nil, sold, nil end
	end
	return market or min, sold, (market or min) and "app" or nil
end

-- What a new post of the item can ask today at this house: the first real
-- price of its book (bait skipped) when one is known, else the cheapest
-- listing unless it sits far under today's value. Then today's value (what
-- buying a batch costs), the sales a day and where the prices come from.
-- A sale price no higher than what the item usually sold for at this
-- house, times the ceiling: the only Elixir of Fire Power listed at 1g 11s,
-- when it sells for 72c, says what one seller asks, not what a craft
-- brings. The app's usual prices count only at the house they are for.
local function heldToUsual(itemID, ask, ctx)
	local usual, source = nil, nil
	if ask and ns.Usual then usual, source = ns.Usual(itemID) end
	if not usual then return ask end
	if source == "app" then
		local here = ctx and ctx.house
		if here == nil then
			here = not (ns.Queue and ns.Queue.HouseMatches) or ns.Queue.HouseMatches() and true or false
			if ctx then ctx.house = here end
		end
		-- At another house: the addon's own week of this one, if any.
		if not here then
			local own, from = nil, nil
			if ns.History then own, from = ns.History.Usual(itemID) end
			usual = from ~= "pack" and own or nil
		end
		if not usual then return ask end
	end
	return G.CeilToUsual(ask, usual)
end
G.HeldToUsual = heldToUsual

-- A price held to USUAL_CEILING times the usual one: the engine's
-- `held_to_usual`, checked against the same cases (fixtures/parity.lua).
function G.CeilToUsual(ask, usual)
	return math.max(1, math.min(ask, math.floor(usual * ns.USUAL_CEILING + 0.5)))
end

local function askNow(itemID, ctx)
	local value, sold, source = valueHere(itemID, ctx)
	local book, bookSource = G.BookFor(itemID, sold)
	-- A search's own book says what buying costs better than any value
	-- worked out earlier; only its lowest price known, the value is never
	-- under it (Scan.lua S.Price).
	if book and book.first then return heldToUsual(itemID, book.first, ctx), (book.whole and book.real) or value or book.real, sold, bookSource end
	if not value then return nil, nil, sold, nil end
	local min = ns.GetPrice(itemID)
	if min and min >= value * (1 - GAP_COMMODITY) then return heldToUsual(itemID, math.min(min, value), ctx), value, sold, source end
	return heldToUsual(itemID, value, ctx), value, sold, source
end

-- Each item's answer is kept until a price moves (ns.PriceStamp) or what
-- the item's own rests on does (the app's price and usual price, the scan's
-- line, the last search of it), at most ASK_TTL seconds for what nothing
-- tells (a search that gets old, Auctionator's prices): the lists worked
-- out again as the bags or the gold change ask hundreds of items the same
-- thing.
local ASK_TTL = 10
local asks = { stamp = nil, at = 0, items = {} }
local function keptAsk(itemID, ctx)
	local stamp, now = ns.PriceStamp(), ns.Now()
	if asks.stamp ~= stamp or asks.own ~= ns.ownSales or now < asks.at or now - asks.at >= ASK_TTL then
		asks.stamp, asks.own, asks.at, asks.items = stamp, ns.ownSales, now, {}
	end
	local d, scan = AzerothCapitalAppData, ns.db.scan
	local p = type(d) == "table" and type(d.prices) == "table" and d.prices[itemID]
	local usual = type(d) == "table" and type(d.usual) == "table" and d.usual[itemID]
	local line = type(scan) == "table" and type(scan.items) == "table" and scan.items[itemID]
	local least, value, sold = nil, nil, nil
	if type(p) == "table" then least, value, sold = p[1], p[2], p[3] end
	local low = type(line) == "table" and line[1] or nil
	local a = asks.items[itemID]
	if not (a and a.p == p and a.least == least and a.value == value and a.sold == sold and a.usual == usual and a.line == line and a.low == low and a.live == G.live[itemID]) then
		a = { p = p, least = least, value = value, sold = sold, usual = usual, line = line, low = low, live = G.live[itemID] }
		a[1], a[2], a[3], a[4] = askNow(itemID, ctx)
		asks.items[itemID] = a
	end
	return a
end
function G.Ask(itemID, ctx)
	if itemID == nil or not (ns.PriceStamp and ns.db) then return askNow(itemID, ctx) end
	local a = keptAsk(itemID, ctx)
	return a[1], a[2], a[3], a[4]
end
-- A table of its own for an item, as good as its answer above: what else
-- is worked out of the item's price and sales alone is kept in it (its
-- sales a day, the chance that so many sell: Home.lua). nil where nothing
-- is kept.
function G.Kept(itemID)
	if itemID == nil or not (ns.PriceStamp and ns.db) then return nil end
	local a = keptAsk(itemID)
	if not a.more then a.more = {} end
	return a.more
end

-- Where selling an item pays at this house, by the one valuation: G.Ask's
-- price after the cut and the deposits expected to be lost, against what a
-- merchant pays (a merchant on a tie: it pays at once); no auction for a
-- bound copy, nor where the house is known to sell none. The same sum as
-- the disenchant line's and a craft's product (Crafting.lua C.Worth), so
-- that a tooltip's verdict, its Shift details and the lists of things to
-- sell never weigh one item two ways: a lone cheap listing moves none of
-- them, since G.Ask skips the bait. `o`: { qty (units, 1 by default),
-- ask (a price already chosen, e.g. the plan's), bound, ctx }.
-- { ask, sold, auction, merchant, outlet, sells } for the whole `qty`;
-- outlet "auction", "merchant", "none" (nothing pays), or "unknown" when
-- the house may sell it and its price here is not known (a merchant's
-- price alone says nothing then, as the disenchant line has it). A grey
-- item with no price here is a merchant's: nobody looks for one at the
-- auction house, and his price is no guess (as the app's junk, zero.rs).
-- nil without Crafting.lua.
function G.Poor(itemID)
	local ok, quality = pcall(function() return (select(3, C_Item.GetItemInfo(itemID))) end)
	return ok and tonumber(quality) == 0
end
function G.Outlet(itemID, o)
	o = o or {}
	local C = ns.CraftQueue
	if not (itemID and C and C.Worth) then return nil end
	local qty = math.max(1, math.floor(tonumber(o.qty) or 1))
	local ask, sold
	if o.bound then
		sold = 0
	else
		local a, _, s = G.Ask(itemID, o.ctx)
		ask, sold = tonumber(o.ask) or a, s
	end
	local vendor = G.VendorPrice(itemID)
	local cut = G.Cut()
	local lost = 0
	if ask then
		lost = G.ExpectedDepositLoss(vendor, qty, G.SellThrough(sold, qty), cut > 0.05)
	end
	local w = C.Worth({ ask = ask, sold = sold, cut = math.floor(cut * 10000 + 0.5), lost = lost, vendor = vendor, yield = qty })
	local sells = not (tonumber(sold) and tonumber(sold) <= 0)
	local outlet = w.outlet
	if not ask and sells then outlet = tonumber(vendor) and vendor > 0 and G.Poor(itemID) and "merchant" or "unknown" end
	return { ask = ask, sold = sold, auction = w.auction, merchant = w.merchant, outlet = outlet or "none", revenue = w.revenue, sells = sells }
end

-- The price a unit posted at `ask` is counted at in the gold a sale is
-- said to bring: no more than its starting price (Pack.lua) while the
-- player has no days of prices of their own. One look at the house cannot
-- tell a good day from a dear one, and most of what stands over the usual
-- price comes down before it sells. The price written stays the market's.
function G.Counted(itemID, ask)
	ask = tonumber(ask)
	local H = ns.History
	local usual, from
	if H and H.Usual then usual, from = H.Usual(itemID) end
	usual = tonumber(usual)
	if ask and from == "pack" and usual and usual > 0 and usual < ask then return usual end
	return ask
end

-- ------------------------------------------------- never follow a dump down
-- One seller in a hurry lists far under the usual price, the next writes a
-- copper less, and in an evening everybody sells at half of what the item
-- fetched all week. Most of those prices come back within a day. So, while
-- the first real price is under HOLD_UNDER of the usual one, the price
-- written is HOLD_AT of the usual one, for the item's first HOLD_TRIES
-- auctions that expire; then the market's price, as anywhere else. On a
-- month of hourly prices it brought more a sale than going down with them,
-- even counting only the sales sure to have come; between HOLD_UNDER and
-- the usual price waiting was worth nothing. The engine's `dip.rs`, checked
-- against the same cases (fixtures/parity.lua `dip`, `dip_level`,
-- `dip_tries`).
G.HOLD_UNDER, G.HOLD_AT, G.HOLD_TRIES, G.HOLD_DAYS = 0.80, 0.90, 2, 8

-- The price to hold to while the first real price is `first`, the usual one
-- `usual` and `expired` auctions of the item ran out unsold; nil to follow
-- the market.
function G.HoldPrice(first, usual, expired)
	first, usual = tonumber(first), tonumber(usual)
	if not (first and usual and first > 0 and usual > 0) then return nil end
	if first >= usual * G.HOLD_UNDER or (tonumber(expired) or 0) >= G.HOLD_TRIES then return nil end
	return math.max(1, math.floor(usual * G.HOLD_AT + 0.5))
end

-- Whether a week's usual price is a level a fall can be measured from: no
-- day before today (`values`, a day's price each) at a third of it or less.
-- After a market reset the week's middle price is the reset's own, and the
-- price coming back to where it was is no dump.
function G.Settled(values, usual)
	usual = tonumber(usual)
	if not (usual and usual > 0) then return false end
	for _, v in ipairs(values or {}) do
		if v > 0 and v * 3 <= usual then return false end
	end
	return true
end

-- How many auctions of an item ran out unsold one after the other: `spans`
-- = { { posted, over }, ... } of those that expired, in the last HOLD_DAYS
-- days and since its last sale (`sold`, a time or nil). Several that were
-- up at the same time are one try.
function G.Tries(spans, sold, now)
	local list = {}
	for _, s in ipairs(spans or {}) do
		if s[2] <= now and s[2] > now - G.HOLD_DAYS * 86400 and not (sold and s[2] <= sold) then list[#list + 1] = s end
	end
	table.sort(list, function(a, b) if a[2] ~= b[2] then return a[2] < b[2] end return a[1] < b[1] end)
	local n, over = 0, nil
	for _, s in ipairs(list) do
		if not over or s[1] >= over then n, over = n + 1, s[2] end
	end
	return n
end

-- G.Tries of every item this character posted at the house he is at, from
-- the record of his auctions (Auctions.lua, only read). An auction the game
-- gave no number for (several posted in one go) is over when an expiry of
-- the item came once its time was up.
local function triesByItem()
	local A, c = ns.Auctions, ns.Char and ns.Char()
	local out = {}
	if not (A and A.Posts and A.Ends and type(c) == "table" and type(c.posts) == "table" and type(c.ends) == "table") then return out end
	local neutral = G.Cut() > 0.05
	local gone, loose, sold, spans = {}, {}, {}, {}
	for _, e in ipairs(A.Ends(c)) do
		if e.item and e.outcome == "s" then
			sold[e.item] = math.max(sold[e.item] or 0, e.at)
		elseif e.item and e.outcome == "e" then
			if e.id ~= 0 then gone[e.id] = true else loose[e.item] = math.max(loose[e.item] or 0, e.at) end
		end
	end
	for _, p in ipairs(A.Posts(c)) do
		local over = p.at + p.hours * 3600
		local unsold
		if p.id ~= 0 then unsold = gone[p.id] else unsold = loose[p.item] and loose[p.item] >= over - 3600 end
		if p.item and unsold and (p.house == "n") == neutral then
			spans[p.item] = spans[p.item] or {}
			spans[p.item][#spans[p.item] + 1] = { p.at, over }
		end
	end
	for id, list in pairs(spans) do out[id] = G.Tries(list, sold[id], ns.Now()) end
	-- Those the record no longer has the posts of (a busy seller's two days
	-- fill it): the last ends kept apart (Auctions.lua `unsold`).
	for key, v in pairs(type(c.unsold) == "table" and c.unsold or {}) do
		local id, house = tostring(key):match("^(%d+):(%a)$")
		id = tonumber(id)
		if id and (house == "n") == neutral then
			local n = 0
			for _, over in ipairs(A.Fields(v)) do
				over = tonumber(over)
				if over and over > ns.Now() - G.HOLD_DAYS * 86400 and not (sold[id] and over <= sold[id]) then n = n + 1 end
			end
			if n > (out[id] or 0) then out[id] = n end
		end
	end
	return out
end
function G.Expired(itemID)
	local t = ns.Memo and ns.Memo("guard:tries:" .. (G.Cut() > 0.05 and "n" or "f"), triesByItem) or triesByItem()
	return t[itemID] or 0
end

local function dayOf(at)
	at = tonumber(at)
	if not at then return nil end
	return at > 1e6 and math.floor(at / 86400) or at
end

-- The usual price of an item at this house when it can tell a dump from a
-- new level: this house's own week (H.Usual), no reset in it; else the
-- app's, for the house it is for, when the app says it is that house's own
-- (`unsettled`: the usual prices it has from elsewhere, or from a week a
-- reset moved) and at most HOLD_DAYS days old; else the starting prices'.
-- Never one from before a hotfix that moved the item: until three days
-- exist since, no usual price is known. nil when nothing can tell.
local function levelPrice(itemID)
	local H = ns.History
	local own, basis = H.Usual(itemID)
	local from = H.LevelFrom and H.LevelFrom(itemID)
	local today = math.floor(ns.Now() / 86400)
	if own and basis ~= "pack" then
		local before, last = {}, nil
		for _, e in ipairs(H.Days(itemID)) do
			last = e[1]
			if e[1] < today and (not from or e[1] >= from) then before[#before + 1] = e[2] end
		end
		return last and today - last <= G.HOLD_DAYS and G.Settled(before, own) and own or nil
	end
	local function since(day) return day and today - day <= G.HOLD_DAYS and (not from or day >= from + H.MIN_DAYS - 1) end
	local d = ns.AppData()
	local app = d and type(d.usual) == "table" and type(d.unsettled) == "table" and not d.unsettled[itemID] and tonumber(d.usual[itemID])
	if app and app > 0 and since(dayOf(ns.AppPriced(d))) and ns.Queue and ns.Queue.HouseMatches and ns.Queue.HouseMatches() then return app end
	if own then
		local at = ns.Pack and ns.Pack.Price and ns.Scan and select(3, ns.Pack.Price(itemID, ns.Scan.Market())) or nil
		if since(dayOf(at)) then return own end
	end
	return nil
end

-- (A list of recipes asks for hundreds: each item once until a price
-- moves, ASK_TTL seconds at most, as G.Ask's; the bags and the gold, which
-- move with every fight, change none of it. The stamp says the house too:
-- Blackwater's prices are never the faction's.)
local levels = { stamp = nil, at = 0, items = {} }
function G.LevelPrice(itemID)
	if not (itemID and ns.History and ns.History.Usual) then return nil end
	local stamp, now = ns.PriceStamp(), ns.Now()
	if levels.stamp ~= stamp or now < levels.at or now - levels.at >= ASK_TTL then
		levels.stamp, levels.at, levels.items = stamp, now, {}
	end
	local v = levels.items[itemID]
	if v == nil then
		v = levelPrice(itemID) or false
		levels.items[itemID] = v
	end
	return v or nil
end

-- The market followed for one item («Per questo oggetto segui il mercato»,
-- under the sell window's line at the market's price): its price is not
-- held at this house for as long as what holds it lasts. Kept for the
-- account, `follow` = { [market] = { [itemID] = { at, even } } }, `even` the
-- break-even when it was that one held. Over by itself once a search or a
-- scan made since sees the first real price back (HOLD_UNDER of the usual
-- one, or the break-even), a day's price since was, or a month went by.
-- Gear with a random suffix is asked each time: each version has its own
-- price.
G.FOLLOW_DAYS = 30
local function follows(create)
	local db, m = ns.db, ns.Scan and ns.Scan.Market and ns.Scan.Market()
	if type(db) ~= "table" or not m then return nil end
	if type(db.follow) ~= "table" then
		if not create then return nil end
		db.follow = {}
	end
	if type(db.follow[m]) ~= "table" then
		if not create then return nil end
		db.follow[m] = {}
	end
	return db.follow[m]
end
function G.Following(itemID)
	local t = follows()
	local f = t and t[itemID]
	if type(f) ~= "table" then return false end
	local at, even = tonumber(f.at) or 0, tonumber(f.even)
	local usual = G.LevelPrice(itemID)
	local back = usual and usual * G.HOLD_UNDER or nil
	if even then back = math.min(even, usual or even) end
	local over = ns.Now() - at > G.FOLLOW_DAYS * 86400
	if back and not over then
		local book, _, seen = G.BookFor(itemID)
		seen = tonumber(seen) or 0
		local first = book and (book.first or book.lowest)
		over = seen > at and first ~= nil and first >= back
		for _, d in ipairs(ns.History and ns.History.Days and ns.History.Days(itemID) or {}) do
			if d[1] > math.floor(at / 86400) and d[2] >= back then over = true end
		end
	end
	if over then t[itemID] = nil end
	return not over
end

-- Follow the market for the item from now (`hold`: what holds its price,
-- G.Hold's), or hold its price again (nil).
function G.Follow(itemID, hold)
	local t = follows(hold ~= nil)
	if not (t and itemID) then return false end
	t[itemID] = hold and { at = ns.Now(), even = hold.kind == "cost" and hold.price or nil } or nil
	G.stamp = (G.stamp or 0) + 1
	if ns.Touch then ns.Touch() end
	return true
end

-- The rule of a held price alone: the price instead of `first` and what
-- holds it ("dip" or "cost"), the higher of the two; nil to follow the
-- market. `usual`, `even` (the units' break-even, nil when unknown) and
-- `expired`: as G.Hold finds them. The engine's `hold` (capital-core
-- dip.rs: the app's undercut notices), the same cases in
-- fixtures/parity.lua.
function G.HoldRule(first, usual, even, expired)
	if first >= usual or expired >= G.HOLD_TRIES then return nil end
	if even and not (first <= even and even <= usual) then even = nil end
	local price = G.HoldPrice(first, usual, expired)
	if even and even > (price or 0) then return even, "cost" end
	return price, price and "dip" or nil
end

-- Whether to hold an item's price instead of following `first`, the first
-- real price here: { price, usual, expired, kind }, `kind` "dip" (someone
-- is selling low: HOLD_AT of the usual price) or "cost" (today's price is
-- under what the units cost the player, and the item usually sells for
-- more: his break-even, Market.lua ns.BreakEven), both for the first
-- HOLD_TRIES auctions that expire. nil to follow the market, as when the
-- usual price is not known, or when the player said so (G.Following). `usual`: a variant's own, else G.LevelPrice.
-- `held`: the units whose cost counts, when not those the player holds now
-- (units still in an auction: AuctionQueue.lua Q.Hold).
function G.Hold(itemID, first, usual, variant, held)
	first = tonumber(first)
	if not (itemID and first and first > 0) then return nil end
	local following = not variant and G.Following(itemID)
	usual = usual or not variant and G.LevelPrice(itemID) or nil
	if not usual or first >= usual then return nil end
	local even = not variant and ns.BreakEven and ns.BreakEven(itemID, held) or nil
	if following or first >= usual * G.HOLD_UNDER and not even then return nil end
	local expired = G.Expired(itemID)
	local price, kind = G.HoldRule(first, usual, even, expired)
	return price and { price = price, usual = usual, expired = expired, kind = kind } or nil
end

-- Where a first real price is this house's own, so that a dump can be told.
G.HOLD_SOURCES = { live = true, scan = true, search = true, app = true }

-- G.Hold at what a new post of the item can ask here now (G.Ask).
function G.HoldNow(itemID, ctx)
	local ask, _, _, source = G.Ask(itemID, ctx)
	return ask and G.HOLD_SOURCES[source or ""] and G.Hold(itemID, ask) or nil
end

-- Why the price is held, in one line; `written`: the price asked is it.
function G.HoldText(hold, written)
	if not written then
		return string.format(T("C'è chi svende: di solito si vende a %s. Puoi chiedere %s e seguire il mercato dopo due aste scadute.", "Someone is selling low: the usual price is %s. You can ask %s and follow the market after two auctions that expire."),
			ns.Coins(hold.usual), ns.Coins(hold.price))
	end
	local head = hold.kind == "cost" and string.format(T("Oggi si vende sotto il tuo costo. Messo a %s, il tuo pareggio;", "Today's price is under your cost. Priced at %s, your break-even;"), ns.Coins(hold.price))
		or string.format(T("C'è chi svende: di solito %s. Messo a %s;", "Someone is selling low: usual price %s. Priced at %s;"), ns.Coins(hold.usual), ns.Coins(hold.price))
	return head .. " " .. ((hold.expired or 0) > 0 and T("se scade anche questa seguo il mercato.", "if this one expires too I follow the market.")
		or T("dopo due aste scadute seguo il mercato.", "after two auctions that expire I follow the market."))
end

-- ------------------------------------------------- a craft's profit, shown
-- The price a product is counted at when today's is over its usual one:
-- halfway, where it is found on the next one to three days (measured on 36
-- houses: `counted_unit` in the engine's crafting.rs tells the figures).
function G.Halfway(today, usual)
	return usual > 0 and usual < today and usual + math.floor((today - usual) / 2) or today
end

-- What a craft's profit is shown as: the product halfway between today's
-- price and the usual one (`usual`) when that is lower. `w`: the craft
-- valued at today's price (Crafting.lua C.Worth of `o`), whose revenue,
-- profit and margin become those; `w.usual` is then the usual price,
-- `w.counted` the one counted and `w.today` today's profit. Only the figure
-- and the order read it: a craft that would not pay halfway keeps today's
-- profit, with `w.onlyToday`. The engine's `shown_profit` (crafting.rs), the
-- same cases in fixtures/parity.lua (`craft_shown`).
function G.Shown(w, o, usual)
	usual = tonumber(usual)
	local ask = tonumber(o.ask)
	if not (w and w.profit and usual and usual > 0 and ask and usual < ask) then return w end
	local counted = G.Halfway(ask, usual)
	local low = ns.CraftQueue.Worth({ ask = counted, sold = o.sold, cut = o.cut, lost = o.lost, vendor = o.vendor, yield = o.yield, de = o.de, r = {} }).revenue
	if not low or low >= w.revenue then return w end
	local profit = w.profit - (w.revenue - low)
	if profit > 0 then
		w.today, w.usual, w.counted, w.revenue, w.profit = w.profit, usual, counted, low, profit
		if w.margin then w.margin = profit / w.cost end
	elseif w.profit > 0 then
		w.usual, w.onlyToday = usual, true
	end
	return w
end

-- Beside a craft that pays at today's price only (`usual`: what its product
-- usually sells for).
function G.OnlyToday(usual)
	return string.format(T("Rende solo al prezzo di oggi: di solito si vende a %s.", "It pays only at today's price: it usually sells at %s."), ns.Coins(usual))
end

-- A price as the client takes it: whole silver where it takes no copper.
local function asClientTakes(price, least)
	if C_AuctionHouse and type(C_AuctionHouse.SupportsCopperValues) == "function" then
		local ok, copper = pcall(C_AuctionHouse.SupportsCopperValues)
		if ok and copper == false then
			price = math.max(100, math.floor(price / 100) * 100)
			if least and price < least then price = math.ceil(least / 100) * 100 end
		end
	end
	return price
end

-- What a new post of one variant of a piece of gear can ask at this house:
-- the first real price of that variant on sale (bait skipped; with too
-- few copies to tell bait, the cheapest), held to what that variant
-- usually sells for here. Second value: where the book comes from. nil
-- when nothing of that variant is known: other variants are no reference.
function G.VariantAsk(itemID, variant)
	if not (itemID and type(variant) == "string" and variant ~= "") then return nil end
	local book, source = G.VariantBook(itemID, variant)
	local ask = book and (book.first or book.lowest)
	if not ask then return nil end
	local usual = ns.History and ns.History.VariantUsual and ns.History.VariantUsual(itemID, variant)
	if usual then ask = G.CeilToUsual(ask, usual) end
	return ask, source
end

-- The price to write for `qty` of one variant of a piece of gear: one
-- copper under G.VariantAsk, or held near what that variant usually sells
-- for while someone sells it low (G.Hold), never under what a merchant pays
-- once the house's cut is taken. nil when nothing of that variant is known:
-- another variant's price is never written. `hold` and `market`: as
-- G.SellPrice's.
function G.VariantSellPrice(itemID, qty, variant)
	local ask, source = G.VariantAsk(itemID, variant)
	if not ask then return nil end
	local least = G.MerchantFloor(G.VendorPrice(itemID), G.Cut()) or 1
	local function take(p) return asClientTakes(math.max(p, least), least) end
	local price = take(ask - 1)
	local usual = G.HOLD_SOURCES[source or ""] and ns.History and ns.History.VariantUsual and ns.History.VariantUsual(itemID, variant)
	local hold = usual and G.Hold(itemID, ask, usual, true) or nil
	local market
	if hold and take(hold.price) > price then
		market, price = price, take(hold.price)
		hold.price, hold.market, hold.variant = price, market, true
	else
		hold = nil
	end
	local Q = ns.Queue
	local duration = hold and 3 or Q and Q.AdvisedDuration and Q.AdvisedDuration(itemID, qty, price)
	return { price = price, duration = duration, variant = variant, hold = hold, market = market }
end

-- The price to write in the game's sell window for `qty` of an item: the
-- guard's price (the first real price on sale, bait skipped, held to what
-- the item usually sells for) one copper under it, inside the plan's band
-- when the item has one (never above its maximum; at its floor when the
-- competition is under it: `under`), never under what a merchant pays
-- once the house's cut is taken (G.MerchantFloor), whole silver where the
-- client takes no copper, and the length the duration advice picks (an id of
-- Queue.DURATIONS, or nil). nil when nothing tells a price. An item with
-- a random suffix: its own variant's price (G.VariantSellPrice); other
-- suffixes are no reference. While someone sells low, or under what the
-- units cost, the price is held (G.Hold: `hold`, with `market`, the price
-- it would have been, one click away) and goes for the longest length.
function G.SellPrice(itemID, qty, link)
	if not itemID then return nil end
	local variant = link and ns.VariantFromLink and ns.VariantFromLink(link) or ""
	if variant ~= "" then return G.VariantSellPrice(itemID, qty, variant) end
	local Q = ns.Queue
	local band = Q and Q.BandFor and Q.BandFor(itemID)
	local ask, _, _, source = G.Ask(itemID)
	-- (A starting price is up to thirty days old: never written to sell at.)
	if source == "pack" then ask = nil end
	local price = ask
	-- Nobody else sells it: at the player's own lowest price, never under
	-- himself.
	local ours = G.OnlyOurs(itemID)
	if ours then
		price = ours
	elseif ask and (source == "live" or source == "search" or source == "scan") then
		price = ask - 1
	end
	if not price and band then price = band.normal end
	-- A market reset (Anomaly.lua) that sells at its new level: just under
	-- the wall, for no more units than a quarter of a day's sales at it.
	-- Asked only, the usual price's ceiling stays (the line says why).
	local reset = G.ResetHere(itemID)
	local selling = reset and reset.state == "selling"
	if selling then price = reset.wall - 1 end
	if not price or price <= 0 then return nil end
	local least = math.max(band and band.min or 0, G.MerchantFloor(G.VendorPrice(itemID), G.Cut()) or 0)
	-- Within the band, over the merchant's, as the client takes it.
	local function take(p)
		if band and p > band.max and not selling then p = band.max end
		return asClientTakes(math.max(p, least), least > 0 and least or nil)
	end
	local under = band and math.min(price, band.max) < band.min or nil
	local hold = not reset and ask and G.HOLD_SOURCES[source or ""] and G.Hold(itemID, ours or ask) or nil
	-- (Nobody else sells low: only what the units cost can hold it.)
	if hold and ours and hold.kind == "dip" then hold = nil end
	price = take(price)
	if hold and take(hold.price) > price then
		hold.market, price, under = price, take(hold.price), nil
		hold.price = price
	else
		hold = nil
	end
	local duration = hold and 3 or Q and Q.AdvisedDuration and Q.AdvisedDuration(itemID, qty, price)
	return { price = price, duration = duration, under = under, floor = band and band.min or nil, plan = band and band.plan or nil,
		reset = reset or nil, qty = selling and reset.cap or nil, hold = hold, market = hold and hold.market or nil }
end

-- The market reset of an item at the house the player is at
-- (Anomaly.lua), on the last search of it when it is newer than the scan
-- (the player's own units left out), else on the last scan.
function G.ResetHere(itemID)
	local A = ns.Anomaly
	if not (A and A.At and itemID) then return nil end
	local b, from = G.Newest(itemID)
	return A.At(itemID, nil, from ~= "scan" and b or nil)
end

-- The advice for posting `qty` of an item at `price` each, from everything
-- known now. `o`: link, commodity, deposit, duration (1, 2, 3).
function G.Evaluate(itemID, price, qty, o)
	o = o or {}
	local value, sold, valueSource = valueHere(itemID)
	local variantKey = o.link and ns.VariantFromLink and ns.VariantFromLink(o.link) or ""
	local variant = variantKey ~= ""
	local book, source, floor
	if variant then
		-- "of the Bear" and "of the Eagle" share an item and little else:
		-- the variant's own book (the search just made, its listings of
		-- that variant; else its levels in this house's scan), else none.
		-- (The item's sales a day are every variant's: not its wall.)
		book, source = G.VariantBook(itemID, variantKey)
		source = source or "variant"
	else
		book, source = G.BookFor(itemID, sold, o.commodity)
		if not book then source = valueSource end
		for _, l in ipairs((ns.Lists and not foreignHouse() and ns.Lists().posts) or {}) do
			if l.i == itemID and tonumber(l.min) then floor = tonumber(l.min) end
		end
	end
	-- Without the plan's floor: what the units cost the player, after the
	-- house's cut (Market.lua ns.BreakEven), however the market moved since.
	local even
	if not floor and not variant and ns.BreakEven then
		even = ns.BreakEven(itemID)
		floor = even
	end
	-- A market reset: the price the guard writes for it (the usual price's
	-- ceiling while asked only).
	local reset = not variant and G.ResetHere(itemID) or nil
	local written = G.SellPrice(itemID, qty, o.link)
	local a = G.Assess({
		price = price, qty = qty, book = book, mv = not variant and not book and value or nil,
		vendor = G.VendorPrice(itemID), cut = G.Cut(), deposit = o.deposit, hours = HOURS[tonumber(o.duration) or 3],
		sold = sold, floor = floor, duration = not variant and G.Duration(itemID, qty, price, book) or nil,
		reset = reset, held = reset and written and written.price or nil, hold = written and written.hold or nil, stacks = o.commodity == true and not variant,
	})
	if a then
		a.source, a.item = source or "none", itemID
		if even and a.price >= even then
			a.lines[#a.lines + 1] = { level = "none", text = string.format(T("Pareggio: %s, quanto ti è costato più la parte della casa.", "Break-even: %s, what it cost you plus the house's cut."), ns.Coins(even)) }
		end
	end
	return a
end

function G.SourceText(source)
	if source == "live" then return T("confronto con l'asta in questo momento", "compared with the auction house right now") end
	if source == "scan" then return string.format(T("confronto con la tua %s", "compared with your %s"), ns.Scan.AgeText() or "scan") end
	if source == "app" then
		local age = ns.Session and ns.Session.DataAgeHours and ns.Session.DataAgeHours()
		if age and age >= 1 then return string.format(T("confronto con i prezzi dell'app di %s", "compared with the app's prices of %s"), ns.AgoText(age * 3600)) end
		return T("confronto con i prezzi dell'app", "compared with the app's prices")
	end
	if source == "auctionator" then return T("confronto con i prezzi di Auctionator", "compared with Auctionator's prices") end
	if source == "pack" then return string.format(T("confronto con i prezzi di partenza (%s)", "compared with the starting prices (%s)"), ns.Pack.WeekText()) end
	if source == "search" then return T("confronto con la tua ultima ricerca", "compared with your last search") end
	if source == "variant" then return T("oggetto con variante: le altre varianti non fanno testo", "an item with a variant: other variants are no reference") end
	return T("nessun prezzo di confronto: cerca l'oggetto (all'apertura della casa d'aste la scansione parte da sola)", "no price to compare with: search the item (opening the auction house scans it by itself)")
end

-- Every search result the client receives, whoever asked: the book of the
-- item being posted is usually the one the sell window just fetched. An
-- answer that came back empty while the client says it is not whole
-- (`full` false: it had not loaded the item yet) tells nothing: the books
-- of the item and its variants stay as they were (the check of your
-- auctions asks it again, AuctionQueue.lua; Scan.lua leaves it too).
function G.Remember(itemID, rows, commodity, full)
	if not itemID then return end
	if full == false and #(rows or {}) == 0 then return end
	local levels, total = G.Levels(rows)
	G.live[itemID] = { at = ns.Now(), levels = levels, total = total, commodity = commodity, mine = G.Mine(rows), full = full == true or nil, market = ns.Scan and ns.Scan.Market and ns.Scan.Market() or nil }
	-- A piece of gear's variants, each its own book (the rows carry links).
	local byVariant
	if not commodity then
		for _, r in ipairs(rows or {}) do
			local v = type(r.link) == "string" and ns.VariantFromLink(r.link) or ""
			if v ~= "" then
				byVariant = byVariant or {}
				local list = byVariant[v]
				if not list then
					list = {}
					byVariant[v] = list
				end
				list[#list + 1] = r
			end
		end
	end
	-- (A search of one key of the item leaves the others' books as they
	-- were: each lasts as long as a search does.)
	if byVariant then
		local out = G.liveVariants[itemID] or {}
		for v, list in pairs(byVariant) do
			local vl, vt = G.Levels(list)
			out[v] = { at = ns.Now(), levels = vl, total = vt }
		end
		G.liveVariants[itemID] = out
	end
	G.stamp = (G.stamp or 0) + 1
	-- (The event that brought it moved the stamp before it was read here:
	-- what was worked out in between rests on the old prices.)
	if ns.Moved then ns.Moved() end
	-- Who came under a post of yours, and how fast (Rivals.lua).
	if ns.Rivals then ns.Safe(ns.Rivals.OnBook, itemID, levels) end
end

-- ---------------------------------------------------------------- window

local COLOR = {
	bad = { 1, 0.36, 0.33 }, warn = { 1, 0.76, 0.3 }, ok = { 0.4, 0.86, 0.5 }, none = { 0.62, 0.62, 0.62 },
}
-- The colour code of the game's windows (Native.lua): red loses, amber is a
-- caution, green earns, grey is information; the box's lines as the line
-- under the Post button has them.
local HEX = { bad = "ffff5c54", warn = "ffffc24d", ok = "ff66db80", none = "ff9e9e9e" }

function G.Enabled()
	return ns.db ~= nil and ns.db.settings.guard ~= false
end

local function title(level)
	if level == "bad" then return T("Prezzo giusto · attenzione", "Price check · mind the price") end
	if level == "warn" then return T("Prezzo giusto · controlla", "Price check · check this") end
	if level == "ok" then return T("Prezzo giusto · in linea", "Price check · in line") end
	return T("Prezzo giusto quando vendi", "Price check when you sell")
end

local function place(box)
	local anchor = AuctionHouseFrame or UIParent
	local pos = ns.db and ns.db.settings.guardPos
	box:ClearAllPoints()
	if type(pos) == "table" and tonumber(pos[1]) and tonumber(pos[2]) then
		box:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", pos[1], pos[2])
	else
		box:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", -30, 34)
	end
end

local function build(adapter)
	local box = CreateFrame("Frame", nil, adapter.frame, BackdropTemplateMixin and "BackdropTemplate" or nil)
	box:SetSize(372, 104)
	box:SetFrameStrata("HIGH")
	if box.SetBackdrop then
		box:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
		box:SetBackdropColor(0.055, 0.047, 0.039, 0.97)
		box:SetBackdropBorderColor(0.85, 0.72, 0.4, 0.45)
	end
	place(box)
	-- Drag it anywhere: the place is kept, relative to the auction window.
	box:EnableMouse(true)
	box:SetMovable(true)
	if box.SetClampedToScreen then box:SetClampedToScreen(true) end
	box:RegisterForDrag("LeftButton")
	box:SetScript("OnDragStart", function(self) self:StartMoving() end)
	box:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local anchor = AuctionHouseFrame or UIParent
		local right, bottom = self:GetRight(), self:GetBottom()
		local aRight, aBottom = anchor.GetRight and anchor:GetRight(), anchor.GetBottom and anchor:GetBottom()
		if tonumber(right) and tonumber(bottom) and tonumber(aRight) and tonumber(aBottom) then
			ns.db.settings.guardPos = { right - aRight, bottom - aBottom }
		end
		place(self)
	end)

	box.bar = box:CreateTexture(nil, "ARTWORK")
	box.bar:SetPoint("TOPLEFT", box, "TOPLEFT", 1, -1)
	box.bar:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 1, 1)
	box.bar:SetWidth(3)
	box.title = box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	box.title:SetPoint("TOPLEFT", box, "TOPLEFT", 12, -8)
	box.text = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	box.text:SetPoint("TOPLEFT", box.title, "BOTTOMLEFT", 0, -4)
	box.text:SetWidth(350)
	box.text:SetJustifyH("LEFT")
	box.text:SetJustifyV("TOP")
	if box.text.SetWordWrap then box.text:SetWordWrap(true) end
	if box.text.SetSpacing then box.text:SetSpacing(2) end
	box.source = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	box.source:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 12, 8)
	box.source:SetWidth(204)
	box.source:SetJustifyH("LEFT")
	if box.source.SetWordWrap then box.source:SetWordWrap(false) end
	-- Puts the advised price in the price field; posting stays your click
	-- on the game's own button.
	box.use = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
	box.use:SetSize(144, 20)
	box.use:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -8, 6)
	box.use:SetScript("OnClick", function()
		local a = adapter.advice
		if a and a.suggest then
			try(adapter.set, a.suggest)
			adapter.key = nil
			ns.Safe(G.Update, adapter)
		end
	end)
	box:Hide()
	return box
end

local function render(adapter, a)
	local box = adapter.box
	local c = COLOR[a.level] or COLOR.none
	box.bar:SetColorTexture(c[1], c[2], c[3], 1)
	box.title:SetText(title(a.level))
	box.title:SetTextColor(c[1], c[2], c[3])
	local lines = {}
	for i = 1, math.min(2, #a.lines) do
		lines[#lines + 1] = "|c" .. HEX[a.lines[i].level] .. a.lines[i].text .. "|r"
	end
	lines[#lines + 1] = "|cff9e9e9e" .. a.netLine .. "|r"
	box.text:SetText(table.concat(lines, "\n"))
	-- As tall as the advice: it grows upwards from its corner.
	local h = tonumber(box.text.GetStringHeight and box.text:GetStringHeight()) or 62
	box:SetHeight(math.max(84, 26 + h + 32))
	box.source:SetText(G.SourceText(a.source))
	if a.suggest then
		box.use:SetText(string.format(T("Usa %s", "Use %s"), money(a.suggest)))
		box.use:Show()
	else
		box.use:Hide()
	end
	box:Show()
end

-- The one line under the game's Post button: what is wrong with the price
-- (the bait, a merchant paying more, under your cost), else that it is
-- right and what it brings; while someone sells low, why the price is held
-- and the market's one click away. `written`: the price NativeAuction.lua wrote
-- for this item ({ price, under }). Returns the text and its level.
function G.LineText(a, qty, written)
	local first = a.lines[1]
	local use = a.suggest and ("  |cffd9b866" .. string.format(T("Clic: usa %s", "Click: use %s"), money(a.suggest)) .. "|r") or ""
	if first and first.level == "bad" then return first.text .. use, "bad" end
	local hold = a.hold
	if a.floor and a.price < a.floor then
		return string.format(T("Attento: sotto il tuo costo (%s).", "Careful: under your cost (%s)."), ns.Coins(a.floor)) .. (hold and use or ""), "warn"
	end
	if hold and a.price == hold.price then return G.HoldText(hold, true) .. use, "ok" end
	if hold and a.price < hold.price then
		return (hold.kind == "cost" and string.format(T("Attento: sotto il tuo costo (%s).", "Careful: under your cost (%s)."), ns.Coins(hold.price)) or G.HoldText(hold)) .. use, "warn"
	end
	if written and written.under and written.price == a.price then
		return T("Attento: la concorrenza vende sotto il tuo costo; a questo prezzo meglio aspettare.", "Careful: the competition sells under your cost; at this price better wait."), "warn"
	end
	if first and first.level == "warn" then return first.text .. use, "warn" end
	-- Nothing to compare with (an item with a random suffix, too few on
	-- sale, no prices yet): said, never called right.
	if not first or first.level == "none" then return first and first.text or G.SourceText(a.source), "none" end
	local net = (tonumber(a.net) or 0) * math.max(1, tonumber(qty) or 1)
	return string.format(T("Prezzo giusto · rende %s", "Right price · earns %s"), ns.Coins(net)), "ok"
end

local function renderLine(adapter, a, qty)
	local line = adapter.line
	local text, level = G.LineText(a, qty, adapter.written)
	local c = COLOR[level] or COLOR.none
	line.text:SetText(text)
	line.text:SetTextColor(c[1], c[2], c[3])
	line.level = level
	-- At the market's price: followed for this item from now on, or, once it
	-- is, held again.
	local hold, f = a.hold, line.follow
	local on = a.item and G.Following(a.item) or false
	f.on, f.hold = on, not on and hold and not hold.variant and a.price == hold.market and hold or false
	if on or f.hold then
		f.text:SetText(on and T("Segui il mercato · tieni di nuovo il prezzo", "Following the market · hold the price again")
			or T("Per questo oggetto segui il mercato finché è così basso", "Follow the market for this item while it is this low"))
		f:Show()
	else
		f:Hide()
	end
	line:Show()
end

-- The link under the line: its hover and its click (G.Follow). Held again,
-- the held price goes back in the field.
local function followTooltip(self)
	if not GameTooltip then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:AddLine(self.on and T("Segui il mercato", "Following the market") or T("Segui il mercato", "Follow the market"), 0.85, 0.72, 0.4)
	GameTooltip:AddLine(self.on and T("Il prezzo di questo oggetto non è tenuto alto finché il mercato non risale. Un clic lo tiene di nuovo.", "This item's price is not held up until the market comes back. A click holds it again.")
		or T("Ricordalo per questo oggetto, in questa casa d'aste: prezzo, lista di vendita e controllo delle tue aste seguono il mercato finché non risale. Poi torna tutto come prima.",
			"Remember it for this item, at this auction house: the price, the sell list and the check of your auctions follow the market until it comes back. Then all is as before."), 1, 1, 1, true)
	GameTooltip:Show()
end
local function followClick(adapter)
	local a, f = adapter.advice, adapter.line.follow
	local id = a and a.item
	if not id then return end
	if f.on then
		G.Follow(id, nil)
		local s = G.SellPrice(id, tonumber(try(adapter.qty)) or 1)
		if s and s.hold then try(adapter.set, s.price) end
	elseif f.hold then
		G.Follow(id, f.hold)
	end
	adapter.key = nil
	ns.Safe(G.Update, adapter)
end

-- Its reasons, on hover: every line of the advice, the net and the source.
local function lineTooltip(adapter, owner)
	local a = adapter.advice
	if not (a and GameTooltip) then return end
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	local c = COLOR[a.level] or COLOR.none
	GameTooltip:AddLine(title(a.level), c[1], c[2], c[3])
	for _, l in ipairs(a.lines) do
		local lc = COLOR[l.level] or COLOR.none
		GameTooltip:AddLine(l.text, lc[1], lc[2], lc[3], true)
	end
	GameTooltip:AddLine(a.netLine, 0.62, 0.62, 0.62, true)
	GameTooltip:AddLine(G.SourceText(a.source), 0.5, 0.5, 0.5, true)
	GameTooltip:Show()
end

-- The line's frame, in the free room under the game's Post button.
local function buildLine(adapter)
	local f = adapter.frame
	local line = CreateFrame("Button", nil, f)
	-- (The sell window lays its rows out by itself and leaves out what has no
	-- place in them. Nothing is written on the line for it to read: Native.lua
	-- N.Layout.)
	line:SetSize(330, 46)
	line:SetPoint("TOPLEFT", f, "BOTTOMLEFT", 14, 108)
	line.text = line:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	line.text:SetPoint("TOPLEFT", line, "TOPLEFT", 0, 0)
	line.text:SetWidth(330)
	line.text:SetJustifyH("LEFT")
	line.text:SetJustifyV("TOP")
	if line.text.SetWordWrap then line.text:SetWordWrap(true) end
	-- The advised price goes in the price field with a click; posting stays
	-- the game's button.
	line:SetScript("OnClick", function()
		local a = adapter.advice
		if a and a.suggest then
			try(adapter.set, a.suggest)
			adapter.key = nil
			ns.Safe(G.Update, adapter)
		end
	end)
	line:SetScript("OnEnter", function(self) ns.Safe(lineTooltip, adapter, self) end)
	line:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	-- Under it, and under «Non proporlo più» (NativeAuction.lua A.ShowKeep).
	local link = CreateFrame("Button", nil, line)
	link:SetSize(330, 14)
	link:SetPoint("TOPLEFT", line, "BOTTOMLEFT", 0, -18)
	link.text = link:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	link.text:SetPoint("LEFT", link, "LEFT", 0, 0)
	link.text:SetTextColor(0.62, 0.62, 0.62)
	link:SetScript("OnClick", function() ns.Safe(followClick, adapter) end)
	link:SetScript("OnEnter", function(self) ns.Safe(followTooltip, self) end)
	link:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	link:Hide()
	line.follow = link
	line:Hide()
	return line
end

-- Reads the window the adapter stands for and shows the advice; works
-- again only when something changed.
function G.Update(adapter)
	local box, line = adapter.box, adapter.line
	if not (box or line) then return end
	local function hide()
		if box then box:Hide() end
		if line then line:Hide() end
	end
	if not G.Enabled() then hide() adapter.key = nil return end
	local itemID, location = try(adapter.item)
	local price = tonumber(try(adapter.price)) or 0
	if not itemID or price <= 0 then
		hide()
		adapter.key, adapter.advice, adapter.shown = nil, nil, nil
		return
	end
	local qty = tonumber(try(adapter.qty)) or 1
	local duration = tonumber(try(adapter.duration))
	local deposit = tonumber(try(adapter.deposit))
	local key = table.concat({ itemID, price, qty, duration or 0, deposit or 0, G.stamp or 0, ns.Scan and ns.Scan.Last() and ns.Scan.Last().at or 0,
		adapter.written and adapter.written.price or 0 }, ":")
	if key == adapter.key then return end
	adapter.key = key
	local link = location and C_Item and try(C_Item.GetItemLink, location) or nil
	-- What the game asks for a 24-hour post: the real deposit rate of this
	-- kind of house, kept for the figures worked out away from the window.
	local vendor = G.VendorPrice(itemID)
	if deposit and deposit > 0 and vendor and qty > 0 and ns.db and HOURS[duration] then
		local kind = G.Cut() > 0.05 and "neutral" or "faction"
		local rate = math.floor(deposit / (vendor * qty) * 1000 + 0.5) / 1000
		if duration == 3 then
			if type(ns.db.depositRate) ~= "table" then ns.db.depositRate = {} end
			ns.db.depositRate[kind] = rate
		end
		-- The three lengths, for the length rule and the app.
		if type(ns.db.depositRates) ~= "table" then ns.db.depositRates = {} end
		if type(ns.db.depositRates[kind]) ~= "table" then ns.db.depositRates[kind] = {} end
		ns.db.depositRates[kind][duration] = rate
	end
	local a = G.Evaluate(itemID, price, qty, { link = link, commodity = adapter.commodity, deposit = deposit, duration = duration })
	adapter.advice, adapter.shown = a, a and itemID or nil
	if not a then hide() elseif line then renderLine(adapter, a, qty) else render(adapter, a) end
end

-- The game's own sell frames (Blizzard_AuctionHouseUI): the item in the
-- slot, the price and quantity fields, the duration and the deposit.
local function gameAdapter(frame, commodity)
	if type(frame) ~= "table" or type(frame.PriceInput) ~= "table" or type(frame.GetItem) ~= "function" then return nil end
	return {
		name = commodity and "game:commodities" or "game:items", frame = frame, commodity = commodity, inline = true,
		item = function()
			local loc = frame:GetItem()
			local id = ns.ItemAt(loc)
			if not id then return nil end
			return id, loc
		end,
		price = function() return frame.PriceInput:GetAmount() end,
		qty = function() return frame:GetQuantity() end,
		duration = function() return frame:GetDuration() end,
		deposit = function() return frame:GetDepositAmount() end,
		set = function(v) if ns.WriteBoxes() then frame.PriceInput:SetAmount(v) end end,
	}
end

-- Auctionator's selling tab: its sale item box holds the item and the
-- price and quantity fields.
local function auctionatorAdapter()
	local f = (type(AuctionatorSellingFrame) == "table" and AuctionatorSellingFrame.SaleItemFrame) or AuctionatorSaleItemFrame
	if type(f) ~= "table" or type(f.Price) ~= "table" then return nil end
	return {
		name = "auctionator", frame = f,
		item = function()
			local i = f.itemInfo
			if type(i) ~= "table" then return nil end
			local id = (type(i.itemKey) == "table" and i.itemKey.itemID) or (type(i.itemLink) == "string" and tonumber(i.itemLink:match("item:(%d+)")))
			return id, i.location
		end,
		price = function() return f.Price:GetAmount() end,
		qty = function() return type(f.Quantity) == "table" and f.Quantity:GetNumber() or 1 end,
		set = function(v) if ns.WriteBoxes() then f.Price:SetAmount(v) end end,
	}
end

G.adapters = {}

local function attach(adapter)
	if not adapter then return end
	for _, a in ipairs(G.adapters) do
		if a.frame == adapter.frame then return end
	end
	-- In the game's own window, one line; beside another addon's, a box.
	if adapter.inline then adapter.line = buildLine(adapter) else adapter.box = build(adapter) end
	-- A child of the window, so it runs only while the window is shown.
	adapter.ticker = CreateFrame("Frame", nil, adapter.frame)
	local wait = 0
	adapter.ticker:SetScript("OnUpdate", function(_, elapsed)
		wait = wait + (tonumber(elapsed) or 0)
		if wait >= 0.2 then
			wait = 0
			ns.SafeLoop(adapter, G.Update, adapter)
		end
	end)
	G.adapters[#G.adapters + 1] = adapter
end

-- Looks for the sell windows present (they exist once the auction house
-- has been opened) and stands beside each.
function G.Attach()
	local ah = AuctionHouseFrame
	if type(ah) == "table" then
		attach(gameAdapter(ah.CommoditiesSellFrame, true))
		attach(gameAdapter(ah.ItemSellFrame, false))
	end
	attach(auctionatorAdapter())
	return #G.adapters
end

-- The guard beside a sell window (nil when it is not there).
function G.AdapterFor(frame)
	for _, a in ipairs(G.adapters) do
		if a.frame == frame then return a end
	end
	return nil
end

-- For /ac selftest: which sell windows the guard stands beside.
function G.Status()
	local names = {}
	for _, a in ipairs(G.adapters) do names[#names + 1] = a.name end
	return table.concat(names, ", ")
end

-- /ac guard
function G.Toggle()
	local on = ns.db.settings.guard == false
	ns.db.settings.guard = on
	for _, a in ipairs(G.adapters) do
		a.key = nil
		ns.Safe(G.Update, a)
	end
	return on
end

-- Whether a guard box or line is showing this item right now.
local function showing(itemID)
	for _, a in ipairs(G.adapters) do
		local shown = (a.box and a.box:IsShown()) or (a.line and a.line:IsShown())
		if a.shown == itemID and shown then return true end
	end
	return false
end

-- A post made from a window the guard does not stand beside (another
-- addon's): the same check right after, since before was not possible.
function G.OnPosted(location, duration, qty, price, commodity)
	if not G.Enabled() or not location or not tonumber(price) then return end
	local itemID = ns.ItemAt(location)
	if not itemID or showing(itemID) then return end
	local a = G.Evaluate(itemID, price, qty or 1, { link = try(C_Item.GetItemLink, location), commodity = commodity, duration = duration })
	if a and a.level == "bad" and a.lines[1] then
		local name = (C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID)) or ("#" .. itemID)
		ns.Alert(ns.Plain(name) .. ": " .. a.lines[1].text)
	end
end

if hooksecurefunc and C_AuctionHouse then
	if type(C_AuctionHouse.PostCommodity) == "function" then
		ns.HookGame(C_AuctionHouse, "PostCommodity", function(location, duration, qty, unit)
			ns.Safe(G.OnPosted, location, duration, qty, unit, true)
		end)
	end
	if type(C_AuctionHouse.PostItem) == "function" then
		ns.HookGame(C_AuctionHouse, "PostItem", function(location, duration, qty, bid, buyout)
			ns.Safe(G.OnPosted, location, duration, qty, buyout or bid, false)
		end)
	end
end

ns.On("AUCTION_HOUSE_SHOW", function()
	G.Attach()
	-- Other addons build their tabs when the window opens.
	if C_Timer and C_Timer.After then C_Timer.After(1, function() ns.Safe(G.Attach) end) end
end)
ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, itemID)
	local Q = ns.Queue
	if Q and Q.CommodityRows then G.Remember(itemID, Q.CommodityRows(itemID), true, Q.Says and Q.Says("HasFullCommoditySearchResults", itemID)) end
end)
ns.On("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey)
	local Q = ns.Queue
	if type(itemKey) == "table" and Q and Q.ItemRows then G.Remember(itemKey.itemID, Q.ItemRows(itemKey), false, Q.Says and Q.Says("HasFullItemSearchResults", itemKey)) end
end)
