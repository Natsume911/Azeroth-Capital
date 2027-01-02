-- Azeroth Capital — Vendor Flipping (Arbitraggio NPC): listings at the
-- auction house that cost less than what a merchant pays for the same
-- units. Bought and sold to any merchant, they earn the difference at
-- once: no price history, no sales a day, no forecast. Every number here
-- is whole copper.
--
--   Prices   the merchant's price of each item (C_Item.GetItemInfo's
--            sellPrice, never the merchant's own asking price) read from
--            the game client, kept in the item facts (Merchant.lua's
--            db.items: `s` the price, `t` when, `v` under which client
--            build, `n` the item's name). A price read under another
--            build is read again before it is used; one the client does
--            not know yet is asked for (C_Item.RequestLoadItemDataByID,
--            a few at a time) and stays unknown until the client answers:
--            never zero, never someone else's.
--   Scan     the full scan (Scan.lua) hands every listing here as it
--            reads it: the listings under the merchant's price are kept,
--            those of items whose price is still loading wait for it.
--   Engine   V.Opportunities and V.Optimize: pure functions, the same
--            rules as capital-core's vendor_flip.rs (fixtures/parity.lua's
--            `vendor_flip`). Profit = what the merchant pays − what the
--            listing costs, on the listing's own units: a commodity's
--            units one by one, price level by price level; an item's
--            auction whole. No minimum of anything.
--   Capital  the purchases that earn the most within the character's
--            gold less a reserve (an option), exact when the search ends
--            within its limit, and said otherwise.
--   Check    before any purchase the item is searched again: the units on
--            sale now, their price, the merchant's price as the client
--            says it now. A line that no longer earns is withdrawn. The
--            purchase is the player's click on Buy (and Confirm for a
--            commodity, after the server's final price); the server's
--            price is checked again before Confirm is offered.
--   Record   what was found, withdrawn, bought and sold to a merchant
--            (db.flips), for the desktop app, which keeps the accounts.
--
-- Nothing here buys or sells by itself.

local _, ns = ...
local V = {}
ns.Vendor = V

-- ---------------------------------------------------------------- limits

V.MAX_LOTS = 400      -- purchases the capital search weighs one by one
V.NODES = 20000       -- steps the exact capital search may take
V.LOAD_BATCH = 100    -- item data asked of the client at once
V.LOAD_TICK = 0.5     -- seconds between two batches
V.LOAD_TIMEOUT = 8    -- seconds before an unanswered request is sent again
V.LOAD_TRIES = 2      -- requests per item before it is called missing
V.DEADLINE = 120      -- seconds a scan's prices may take to load
V.MAX_WAITING = 150000 -- listings held while their item's price loads
V.MAX_FOUND = 5000    -- listings under the merchant's price kept per scan
V.SNAPSHOT = 2000     -- of them saved for the desktop app
V.LOG_MAX, V.LOG_DAYS = 500, 30
V.FRESH = 30 * 60     -- older than this, an opportunity asks for a check
V.ALERT_GAP = 30      -- seconds between two alerts
V.ALERT_KEEP = 6 * 3600 -- an opportunity alerted once is not alerted again

-- The choices of the options (no number is typed).
V.RESERVES = { 0, 10, 25, 50 }                  -- % of the gold kept
V.ALERT_PROFITS = { 0, 1000, 5000, 10000, 50000 } -- copper
V.ALERT_ROIS = { 0, 1000, 2500, 5000, 10000 }   -- basis points

-- ------------------------------------------------------------------ engine
-- Pure functions: the same rules, the same order, as vendor_flip.rs.

local function ceilDiv(a, b) return math.floor((a + b - 1) / b) end
V.CeilDiv = ceilDiv

-- Return on the capital, in basis points (10000 = 100 %), rounded down.
function V.Roi(profit, cost)
	if not cost or cost <= 0 then return 0 end
	return math.floor(profit * 10000 / cost)
end

-- The opportunities in `listings` ({ { i = item, k = variant ("" plain),
-- n = units, b = buyout of the whole listing }, … } in the order read).
-- `price(i, k)`: the merchant's price of one unit, nil when unknown (or
-- the item sells to no merchant). `commodity(i, k)`: true when its units
-- are bought one by one. A commodity's units are grouped by unit price
-- (a level); an item's auction is one lot, bought whole. One group per
-- item and variant: { i, k, kind, vs, lots = { { u, n, c, p, a, o } },
-- n, c, r, p, roi, low }, the most profitable first.
function V.Opportunities(listings, price, commodity)
	local groups, byKey = {}, {}
	for o, l in ipairs(listings) do
		local i, k, n, b = l.i, l.k or "", tonumber(l.n), tonumber(l.b)
		local vs = (i and n and b and n > 0 and b > 0) and price(i, k) or nil
		if vs and vs > 0 and vs * n > b then
			local key = i .. "|" .. k
			local g = byKey[key]
			if not g then
				g = { i = i, k = k, vs = vs, kind = commodity(i, k) and "commodity" or "item", lots = {}, at = {} }
				byKey[key] = g
				groups[#groups + 1] = g
			end
			if g.kind == "commodity" then
				-- A commodity's units cost their unit price each: rounded
				-- up if the listing's total is not a whole multiple.
				local unit = ceilDiv(b, n)
				if unit < vs then
					local lot = g.at[unit]
					if not lot then
						lot = { u = unit, n = 0, c = 0, p = 0, a = 0, o = o }
						g.at[unit] = lot
						g.lots[#g.lots + 1] = lot
					end
					lot.n, lot.a = lot.n + n, lot.a + 1
					lot.c, lot.p = lot.n * unit, lot.n * (vs - unit)
				end
			else
				g.lots[#g.lots + 1] = { u = math.floor(b / n), n = n, c = b, p = vs * n - b, a = 1, o = o }
			end
		end
	end
	local out = {}
	for _, g in ipairs(groups) do
		g.at = nil
		if #g.lots > 0 then
			table.sort(g.lots, function(x, y)
				if x.u ~= y.u then return x.u < y.u end
				if x.c ~= y.c then return x.c < y.c end
				return x.o < y.o
			end)
			local n, c, p = 0, 0, 0
			for _, lot in ipairs(g.lots) do n, c, p = n + lot.n, c + lot.c, p + lot.p end
			g.n, g.c, g.p, g.r = n, c, p, c + p
			g.roi, g.low = V.Roi(p, c), g.lots[1].u
			out[#out + 1] = g
		end
	end
	table.sort(out, function(x, y)
		if x.p ~= y.p then return x.p > y.p end
		if x.i ~= y.i then return x.i < y.i end
		return x.k < y.k
	end)
	return out
end

-- Whether lot a earns more per copper than lot b (profit / cost, compared
-- without dividing), then the cheaper, then the first.
local function denser(a, b)
	local l, r = a.p * b.c, b.p * a.c
	if l ~= r then return l > r end
	if a.c ~= b.c then return a.c < b.c end
	return a.x < b.x
end

-- The purchases among `groups` (V.Opportunities) that earn the most
-- within `budget` copper. A commodity's units can be bought in any number
-- (the cheapest first, as the server sells them); an item's auction is
-- bought whole. When everything fits, everything. Otherwise an exact
-- search (branch and bound over the lots, a commodity level split in
-- 1, 2, 4… units) that stops after V.NODES steps: `optimal` says whether
-- it finished. `slots`: the free bag slots, when the purchases must fit
-- in the bags (nil: no limit; auction purchases arrive by mail), `stack(i)`
-- an item's stack size. Returns { picks = { [group index] = { n, c, p,
-- units = { [lot index] = units } } }, n, c, p, optimal, all, budget,
-- slots }. `limit`: the search's steps (V.NODES when nil).
function V.Optimize(groups, budget, slots, stack, limit)
	budget = math.max(0, math.floor(tonumber(budget) or 0))
	limit = limit or V.NODES
	local lots = {}
	for gi, g in ipairs(groups) do
		for li, lot in ipairs(g.lots) do
			if g.kind == "commodity" then
				local left, size = lot.n, 1
				while left > 0 do
					local s = math.min(size, left)
					lots[#lots + 1] = { g = gi, l = li, n = s, c = s * lot.u, p = s * (g.vs - lot.u) }
					left, size = left - s, size * 2
				end
			else
				lots[#lots + 1] = { g = gi, l = li, n = lot.n, c = lot.c, p = lot.p }
			end
		end
	end
	local total = 0
	for x, lot in ipairs(lots) do
		lot.x = x
		total = total + lot.c
	end
	local chosen, optimal, all = {}, true, false
	if total <= budget then
		all = true
		for x = 1, #lots do chosen[x] = true end
	elseif budget > 0 and #lots > 0 then
		-- The lots weighed one by one: the most profitable V.MAX_LOTS.
		local pool, rest = lots, {}
		if #lots > V.MAX_LOTS then
			optimal = false
			local order = {}
			for x, lot in ipairs(lots) do order[x] = lot end
			table.sort(order, function(a, b)
				if a.p ~= b.p then return a.p > b.p end
				if a.c ~= b.c then return a.c < b.c end
				return a.x < b.x
			end)
			local keep = {}
			for j = 1, V.MAX_LOTS do keep[order[j].x] = true end
			pool = {}
			for _, lot in ipairs(lots) do
				if keep[lot.x] then pool[#pool + 1] = lot else rest[#rest + 1] = lot end
			end
		end
		local s = {}
		for j, lot in ipairs(pool) do s[j] = lot end
		table.sort(s, denser)
		local n = #s
		local C, P = { [0] = 0 }, { [0] = 0 }
		for j = 1, n do C[j], P[j] = C[j - 1] + s[j].c, P[j - 1] + s[j].p end
		-- The most the lots j.. can add within `cap`: whole lots in order,
		-- then a share of the next one (the bound of the search).
		local function bound(j, cap)
			local lo, hi = j - 1, n
			while lo < hi do
				local mid = math.floor((lo + hi + 1) / 2)
				if C[mid] - C[j - 1] <= cap then lo = mid else hi = mid - 1 end
			end
			local b = P[lo] - P[j - 1]
			if lo < n then
				local left = cap - (C[lo] - C[j - 1])
				b = b + s[lo + 1].p * left / s[lo + 1].c
			end
			return b
		end
		-- First answer: the densest lots that fit. An answer is the
		-- positions taken, in order (`best`, its first `bestN`): a better
		-- one found by the search is copied over it from the search's
		-- path, in place, rather than into a new table each time (the
		-- search can improve hundreds of times).
		local bestP, best, bestN, cost = 0, {}, 0, 0
		for j = 1, n do
			if cost + s[j].c <= budget then
				cost, bestP = cost + s[j].c, bestP + s[j].p
				bestN = bestN + 1
				best[bestN] = j
			end
		end
		local path, depth, nodes, stopped = {}, 0, 0, false
		local function search(j, c, p)
			nodes = nodes + 1
			if nodes > limit then
				stopped = true
				return
			end
			if p > bestP then
				bestP, bestN = p, depth
				for x = 1, depth do best[x] = path[x] end
			end
			if j > n then return end
			if p + bound(j, budget - c) < bestP + 0.5 then return end
			if c + s[j].c <= budget then
				depth = depth + 1
				path[depth] = j
				search(j + 1, c + s[j].c, p + s[j].p)
				depth = depth - 1
				if stopped then return end
			end
			search(j + 1, c, p)
		end
		search(1, 0, 0)
		if stopped then optimal = false end
		cost = 0
		for x = 1, bestN do
			local lot = s[best[x]]
			chosen[lot.x] = true
			cost = cost + lot.c
		end
		-- The lots left out of the search, the most profitable first,
		-- where the gold left pays for them.
		table.sort(rest, function(a, b)
			if a.p ~= b.p then return a.p > b.p end
			if a.c ~= b.c then return a.c < b.c end
			return a.x < b.x
		end)
		for _, lot in ipairs(rest) do
			if cost + lot.c <= budget then
				chosen[lot.x], cost = true, cost + lot.c
			end
		end
	end
	-- Per group: an item's auctions as chosen; a commodity's units taken
	-- the cheapest first (never dearer than what was chosen).
	local picks = {}
	for _, lot in ipairs(lots) do
		if chosen[lot.x] then
			local pk = picks[lot.g]
			if not pk then pk = { n = 0, units = {} } picks[lot.g] = pk end
			pk.n = pk.n + lot.n
			pk.units[lot.l] = (pk.units[lot.l] or 0) + lot.n
		end
	end
	local function settle(gi, pk)
		local g = groups[gi]
		if g.kind == "commodity" then
			local left, units = pk.n, {}
			pk.c, pk.p = 0, 0
			for li, lot in ipairs(g.lots) do
				if left <= 0 then break end
				local take = math.min(left, lot.n)
				units[li] = take
				pk.c, pk.p, left = pk.c + take * lot.u, pk.p + take * (g.vs - lot.u), left - take
			end
			pk.units = units
		else
			pk.c, pk.p = 0, 0
			for li in pairs(pk.units) do
				pk.c, pk.p = pk.c + g.lots[li].c, pk.p + g.lots[li].p
			end
		end
	end
	for gi, pk in pairs(picks) do settle(gi, pk) end
	-- The bags: what does not fit goes, the least profit per slot first.
	if slots then
		local function slotsOf(gi, units)
			return ceilDiv(units, math.max(1, tonumber(stack(groups[gi].i)) or 1))
		end
		local used, drops = 0, {}
		for gi = 1, #groups do
			local pk = picks[gi]
			if pk then
				if groups[gi].kind == "commodity" then
					local sl = slotsOf(gi, pk.n)
					used = used + sl
					drops[#drops + 1] = { g = gi, sl = sl, p = pk.p, l = 0 }
				else
					local lis = {}
					for li in pairs(pk.units) do lis[#lis + 1] = li end
					table.sort(lis)
					for _, li in ipairs(lis) do
						local sl = slotsOf(gi, groups[gi].lots[li].n)
						used = used + sl
						drops[#drops + 1] = { g = gi, sl = sl, p = groups[gi].lots[li].p, l = li }
					end
				end
			end
		end
		if used > slots then
			optimal, all = false, false
			table.sort(drops, function(a, b)
				local l, r = a.p * b.sl, b.p * a.sl
				if l ~= r then return l < r end
				if a.g ~= b.g then return a.g < b.g end
				return a.l < b.l
			end)
			for _, d in ipairs(drops) do
				if used <= slots then break end
				local pk = picks[d.g]
				if d.l == 0 then
					picks[d.g] = nil
				else
					pk.units[d.l] = nil
					pk.n = pk.n - groups[d.g].lots[d.l].n
					if pk.n <= 0 then picks[d.g] = nil else settle(d.g, pk) end
				end
				used = used - d.sl
			end
		end
	end
	local out = { picks = picks, n = 0, c = 0, p = 0, optimal = optimal, all = all, budget = budget, slots = slots }
	for _, pk in pairs(picks) do out.n, out.c, out.p = out.n + pk.n, out.c + pk.c, out.p + pk.p end
	return out
end

-- -------------------------------------------------------------- settings

local function settings() return ns.db and ns.db.settings or {} end

function V.AlertsOn() return settings().flipAlerts ~= false end
function V.SoundOn() return settings().flipSound == true end
function V.BagsOn() return settings().flipBags == true end
function V.ReservePct()
	local v = tonumber(settings().flipReserve) or 0
	for _, r in ipairs(V.RESERVES) do if r == v then return v end end
	return 0
end
function V.AlertProfit()
	local v = tonumber(settings().flipAlertProfit)
	for _, r in ipairs(V.ALERT_PROFITS) do if r == v then return v end end
	return 1000
end
function V.AlertRoi()
	local v = tonumber(settings().flipAlertRoi)
	for _, r in ipairs(V.ALERT_ROIS) do if r == v then return v end end
	return 1000
end

-- The next choice of a list (the options' buttons cycle through them).
local function cycle(list, now)
	for i, v in ipairs(list) do
		if v == now then return list[i % #list + 1] end
	end
	return list[1]
end
function V.CycleReserve() ns.db.settings.flipReserve = cycle(V.RESERVES, V.ReservePct()) V.Stale() return V.ReservePct() end
function V.CycleAlertProfit() ns.db.settings.flipAlertProfit = cycle(V.ALERT_PROFITS, V.AlertProfit()) return V.AlertProfit() end
function V.CycleAlertRoi() ns.db.settings.flipAlertRoi = cycle(V.ALERT_ROIS, V.AlertRoi()) return V.AlertRoi() end
function V.ToggleAlerts()
	if V.AlertsOn() then ns.db.settings.flipAlerts = false else ns.db.settings.flipAlerts = nil end
	return V.AlertsOn()
end
function V.ToggleSound() ns.db.settings.flipSound = not V.SoundOn() or nil return V.SoundOn() end
function V.ToggleBags() ns.db.settings.flipBags = not V.BagsOn() or nil V.Stale() return V.BagsOn() end

-- ------------------------------------------------------- merchant prices

-- The client's build number (71309): a price read under another one is
-- read again.
function V.Build()
	if not GetBuildInfo then return 0 end
	local _, number = GetBuildInfo()
	return tonumber(number) or 0
end

local live = {}        -- item -> the price read from the client this session
local variantLive = {} -- "item|variant" -> the variant's price, this session
V.live = live

local function itemInfo(x)
	local f = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	if not f then return nil end
	return f(x)
end

V.diag = { listings = 0, items = 0, priced = 0, unsellable = 0, missing = 0, pending = 0, errors = 0, changed = 0, found = 0, withdrawn = 0, seconds = 0 }

-- The merchant's price of one unit of an item as the client says it now
-- ("live"), or as the client said it under this build ("cache"), with
-- what it is: "live", "cache", "none" (sells to no merchant: price 0),
-- "unknown" (not loaded yet, or read under another build). The price is
-- nil unless the state is live or cache.
function V.PriceOf(itemID)
	if not itemID then return nil, "unknown" end
	local name, _, _, _, _, _, _, _, _, _, sell = itemInfo(itemID)
	if name and type(sell) == "number" then
		if live[itemID] == nil then
			live[itemID] = sell
			local known = ns.db and ns.db.items and ns.db.items[itemID]
			-- Blizzard changed it since it was read (a patch or a hotfix).
			if known and tonumber(known.s) and known.s ~= sell then V.diag.changed = V.diag.changed + 1 end
			if not known or known.s ~= sell or known.v ~= V.Build() then
				if ns.NoteItem then ns.NoteItem(itemID, true) end
			end
		elseif live[itemID] ~= sell then
			V.diag.changed = V.diag.changed + 1
			live[itemID] = sell
			if ns.NoteItem then ns.NoteItem(itemID, true) end
		end
		if sell <= 0 then return nil, "none" end
		return sell, "live"
	end
	local known = ns.db and ns.db.items and ns.db.items[itemID]
	if known and tonumber(known.s) and known.v == V.Build() then
		if known.s <= 0 then return nil, "none" end
		return known.s, "cache"
	end
	return nil, "unknown"
end

-- A variant's price ("of the Bear"…: a bonus or suffix in its link): the
-- client's own for that link, nil while it is not loaded.
function V.VariantPrice(itemID, variant, link)
	if not variant or variant == "" then return V.PriceOf(itemID) end
	local key = itemID .. "|" .. variant
	if variantLive[key] then return variantLive[key] > 0 and variantLive[key] or nil, variantLive[key] > 0 and "live" or "none" end
	if type(link) ~= "string" then return nil, "unknown" end
	local name, _, _, _, _, _, _, _, _, _, sell = itemInfo(link)
	if name and type(sell) == "number" then
		variantLive[key] = sell
		if sell <= 0 then return nil, "none" end
		return sell, "live"
	end
	return nil, "unknown"
end

-- What a cached price is to the player: for the table's last column.
function V.StateText(state)
	if state == "live" then return ns.T("verificato", "verified") end
	if state == "cache" then return ns.T("in memoria", "remembered") end
	if state == "checked" then return ns.T("controllato ora", "checked now") end
	return ns.T("da verificare", "to check")
end

-- ------------------------------------------------------------- the loader
-- Item data the client has not loaded: asked for a few at a time, each at
-- most V.LOAD_TRIES times, answered by GET_ITEM_INFO_RECEIVED or
-- ITEM_DATA_LOAD_RESULT. An item the client cannot load is missing.

-- The queue runs from queue[head] to queue[tail]: taking the first is a
-- step of `head`, not a shift of the whole list (a scan can queue tens of
-- thousands of items, a batch takes a hundred of them).
local queue, queued, inflight, tries, failed = {}, {}, {}, {}, {}
local head, tail = 1, 0
local pumping = false
V.loader = { queue = queue, inflight = inflight, failed = failed }

local function queueSize() return tail - head + 1 end
local function push(id)
	tail = tail + 1
	queue[tail] = id
end
local function pushFirst(id)
	head = head - 1
	queue[head] = id
end
local function shift()
	local id = queue[head]
	queue[head] = nil
	head = head + 1
	if head > tail then head, tail = 1, 0 end
	return id
end

local function inflightCount()
	local n = 0
	for _ in pairs(inflight) do n = n + 1 end
	return n
end
V.Pending = function() return queueSize() + inflightCount() end

local pump
local function schedule()
	if pumping then return end
	pumping = true
	if C_Timer and C_Timer.After then C_Timer.After(V.LOAD_TICK, function() pumping = false ns.Safe(pump) end) else pumping = false end
end

pump = function()
	local now = ns.Now()
	-- Unanswered for too long: asked again, or given up.
	for id, at in pairs(inflight) do
		if now - at >= V.LOAD_TIMEOUT then
			inflight[id] = nil
			if (tries[id] or 0) >= V.LOAD_TRIES then
				failed[id] = true
				V.Resolved(id, false)
			else
				push(id)
			end
		end
	end
	local room = V.LOAD_BATCH - inflightCount()
	while room > 0 and queueSize() > 0 do
		local id = shift()
		queued[id] = nil
		if itemInfo(id) then
			-- Loaded meanwhile: read now.
			V.PriceOf(id)
			V.Resolved(id, true)
		elseif C_Item and C_Item.RequestLoadItemDataByID then
			tries[id] = (tries[id] or 0) + 1
			inflight[id] = now
			local ok = pcall(C_Item.RequestLoadItemDataByID, id)
			if not ok then
				inflight[id] = nil
				failed[id] = true
				V.diag.errors = V.diag.errors + 1
				V.Resolved(id, false)
			end
			room = room - 1
		else
			failed[id] = true
			V.Resolved(id, false)
		end
	end
	if queueSize() > 0 or next(inflight) then schedule() end
	V.CheckDone()
end

-- Asks the client for an item's data (once: a second ask while one waits
-- adds nothing). `first`: ahead of the others.
function V.Want(itemID, first)
	if not itemID or queued[itemID] or inflight[itemID] or failed[itemID] then return end
	queued[itemID] = true
	if first then pushFirst(itemID) else push(itemID) end
	schedule()
end

local function loaded(itemID, success)
	if not inflight[itemID] then return end
	inflight[itemID] = nil
	if success == false then
		if (tries[itemID] or 0) >= V.LOAD_TRIES then
			failed[itemID] = true
			V.Resolved(itemID, false)
		else
			V.Want(itemID)
		end
		return
	end
	local _, state = V.PriceOf(itemID)
	V.Resolved(itemID, state == "live" or state == "none")
end
ns.On("GET_ITEM_INFO_RECEIVED", function(_, itemID, success) loaded(itemID, success) end)
ns.On("ITEM_DATA_LOAD_RESULT", function(_, itemID, success) loaded(itemID, success) end)

-- ------------------------------------------------------- the scan's part

-- The scan being read (Scan.lua calls these), and the last one done.
local scan
V.state = nil

-- How many make a stack; nil while the game has not said it.
function V.StackKnown(itemID)
	local _, _, _, _, _, _, _, stack = itemInfo(itemID)
	if type(stack) == "number" and stack > 0 then return stack end
	local known = ns.db and ns.db.items and ns.db.items[itemID]
	return known and tonumber(known.st) or nil
end
local function stackOf(itemID) return V.StackKnown(itemID) or 1 end
V.StackOf = stackOf

-- A commodity: units bought one by one. What a search of the item told
-- (V.kind), else stackable items (plain: a variant is an item).
V.kind = {}
local function isCommodity(itemID, variant)
	if variant ~= nil and variant ~= "" then return false end
	local known = V.kind[itemID]
	if known ~= nil then return known end
	return stackOf(itemID) > 1
end
V.IsCommodity = isCommodity

function V.BeginScan(market)
	local player = UnitName and UnitName("player")
	scan = {
		market = market, started = ns.Now(), build = V.Build(),
		memo = {}, found = {}, waiting = {}, upgrade = {}, held = 0, items = 0, listings = 0,
		me = (type(player) == "string" and not (ns.Secret and ns.Secret(player))) and player or nil,
		valid = true,
	}
	V.diag.withdrawn, V.diag.errors, V.diag.changed = 0, 0, 0
	-- An item the client could not load is asked again at the next scan.
	for id in pairs(failed) do failed[id], tries[id] = nil, nil end
end

-- One listing read: kept when it costs less than the merchant pays, held
-- while its item's price loads. `index` is the listing's place in the
-- client's list (its link is read from it for the variants).
function V.Collect(index, itemID, count, buyout, owner)
	local s = scan
	if not s or not itemID then return end
	s.listings = s.listings + 1
	-- One's own listings are not for sale to oneself (compared on the spot,
	-- never kept).
	if s.me and owner == s.me then return end
	-- The item's merchant price: a price, 0 (sells to no merchant), -1
	-- (the client cannot tell it) or false (loading).
	local vs = s.memo[itemID]
	if vs == nil then
		s.items = s.items + 1
		local price, state = V.PriceOf(itemID)
		if price then vs = price elseif state == "none" then vs = 0 elseif failed[itemID] then vs = -1 else vs = false end
		s.memo[itemID] = vs
		if vs == false then V.Want(itemID) end
	end
	if vs == 0 or vs == -1 then return end
	if vs == false then
		if s.held < V.MAX_WAITING then
			local w = s.waiting[itemID]
			if not w then w = {} s.waiting[itemID] = w end
			w[#w + 1], w[#w + 2], w[#w + 3] = index, count, buyout
			s.held = s.held + 1
		else
			s.dropped = (s.dropped or 0) + 1
		end
		return
	end
	if vs * count > buyout then V.Keep(index, itemID, count, buyout, vs) end
end

-- A listing under the merchant's price: its variant from its link (the
-- variant's own price when the client has it).
function V.Keep(index, itemID, count, buyout, vs)
	local s = scan
	if not s or #s.found >= V.MAX_FOUND then return end
	local variant, state = "", nil
	local link = s.valid and C_AuctionHouse and C_AuctionHouse.GetReplicateItemLink and C_AuctionHouse.GetReplicateItemLink(index)
	if link then
		variant = ns.VariantFromLink and ns.VariantFromLink(link) or ""
	elseif not s.valid and C_Item and C_Item.GetItemInfoInstant then
		-- The window closed before the link could be read: weapons and
		-- armour can be variants with prices of their own, so they are left.
		local _, _, _, _, _, classID = C_Item.GetItemInfoInstant(itemID)
		if classID == 2 or classID == 4 then
			s.variantsUnknown = (s.variantsUnknown or 0) + 1
			return
		end
	end
	if variant ~= "" then
		local price, st = V.VariantPrice(itemID, variant, link)
		if not price then
			-- The variant's own price is not known: it waits for none
			-- (it is not counted as an opportunity).
			if st ~= "none" then s.variantsUnknown = (s.variantsUnknown or 0) + 1 end
			return
		end
		vs, state = price, st
		if vs * count <= buyout then return end
	end
	s.found[#s.found + 1] = { i = itemID, k = variant, n = count, b = buyout, vs = vs, st = state }
end

-- An item's price came (or will never come): its waiting listings are
-- sorted out.
function V.Resolved(itemID, ok)
	local s = scan
	if not s then return end
	if s.upgrade[itemID] then
		s.upgrade[itemID] = nil
		s.changed = true
	end
	local w = s.waiting[itemID]
	if w then
		s.waiting[itemID] = nil
		s.held = s.held - #w / 3
		local price, state = V.PriceOf(itemID)
		if not ok or (not price and state ~= "none") then
			s.memo[itemID] = -1
		else
			s.memo[itemID] = price or 0
			if price then
				for j = 1, #w, 3 do
					if price * w[j + 1] > w[j + 2] then V.Keep(w[j], itemID, w[j + 1], w[j + 2], price) end
				end
			end
		end
		s.changed = true
	end
	if s.ending and s.changed then
		-- What is known so far, shown every few seconds while the rest loads.
		ns.Debounce("vendorpartial", 2, function() if scan == s then V.Publish(false) end end)
	end
end

-- The listing is read: what is still loading is waited for (until
-- V.DEADLINE), then the opportunities are worked out.
function V.EndScan(at)
	local s = scan
	if not s then return end
	s.read, s.at = ns.Now(), at or ns.Now()
	s.ending = true
	-- The prices of the items found under a remembered price are read
	-- again from the client, first: the list waits for them too.
	for _, f in ipairs(s.found) do
		if not live[f.i] and not failed[f.i] then
			s.upgrade[f.i] = true
			V.Want(f.i, true)
		end
	end
	if C_Timer and C_Timer.After then
		C_Timer.After(V.DEADLINE, function() if scan == s then ns.Safe(V.Finish, true) end end)
	end
	if next(s.waiting) or next(s.upgrade) then V.Publish(false) end
	V.CheckDone()
end

function V.CheckDone()
	local s = scan
	if s and s.ending and not next(s.waiting) and not next(s.upgrade) then V.Finish(false) end
end

-- The auction window closed: the listings' links can no longer be read
-- (what waits for its price is still sorted out with the base item's).
function V.OnClosed()
	if scan then scan.valid = false end
	V.CancelPending()
end

-- The scan's opportunities, from what was found: `final` once every
-- price came (or the deadline passed), else what is known so far.
function V.Publish(final, late)
	local s = scan
	if not s then return end
	s.changed = false
	local missing, waiting = 0, 0
	local priced, unsellable = 0, 0
	for _, vs in pairs(s.memo) do
		if vs == 0 then unsellable = unsellable + 1 elseif vs == -1 then missing = missing + 1 elseif vs then priced = priced + 1 else waiting = waiting + 1 end
	end
	local d = V.diag
	d.listings, d.items, d.priced, d.unsellable = s.listings, s.items, priced, unsellable
	d.missing = missing + (final and waiting or 0)
	d.pending, d.late, d.partial = V.Pending(), late or nil, not final or nil
	d.seconds = math.max(0, ns.Now() - s.started)
	d.dropped, d.variants = s.dropped, s.variantsUnknown
	-- Each found listing at the merchant's price known now: the variant's
	-- own, else the item's as the client says it (or said it under this
	-- build); a listing whose item lost its price, or that no longer
	-- earns, is left.
	local listings, prices, states = {}, {}, {}
	for _, f in ipairs(s.found) do
		local key = f.i .. "|" .. f.k
		local vs, state = f.vs, f.st
		if f.k == "" then vs, state = V.PriceOf(f.i) end
		if vs and vs * f.n > f.b then
			listings[#listings + 1] = f
			prices[key], states[key] = vs, state
		end
	end
	-- Items whose price is not known, and whether the scan saw all it
	-- read: an opportunity of an item not priced this time, or of a scan
	-- cut short, is not called gone.
	local unsure = {}
	for id, vs in pairs(s.memo) do
		if vs == -1 or vs == false then unsure[id] = true end
	end
	local incomplete = (s.dropped or 0) > 0 or #s.found >= V.MAX_FOUND or late or not s.valid and next(s.waiting) ~= nil
	V.state = {
		at = s.at, market = s.market, build = s.build, listings = listings,
		prices = prices, states = states, partial = not final or nil,
		unsure = unsure, incomplete = incomplete or nil, missing = missing + (final and waiting or 0),
	}
	V.Rebuild(final and "final" or "partial")
end

function V.Finish(late)
	local s = scan
	if not s then return end
	V.Publish(true, late)
	scan = nil
end

-- The opportunities and the plan from V.state, again (a new scan, a check
-- that withdrew a line, gold spent, a setting changed).
-- `mode`: "final" (a scan's list: recorded, saved for the app, alerted),
-- "partial" (alerted), nil (worked out again only).
V.checked = {}
function V.Rebuild(mode)
	local st = V.state
	if not st then return end
	local prices = st.prices
	st.groups = V.Opportunities(ns.Never and ns.Never.Without(st.listings) or st.listings, function(i, k) return prices[i .. "|" .. k] end, isCommodity)
	local now = ns.Now()
	for _, g in ipairs(st.groups) do
		g.state = st.states[g.i .. "|" .. g.k] or "cache"
		g.key = V.Key(g)
		local at = V.checked[g.i]
		if at and now - at <= 300 then g.state, g.checked = "checked", at end
	end
	V.diag.found = #st.groups
	-- A scan's final list is planned at once, and saved with the gold it
	-- was planned with; the lists shown while prices load, and those a
	-- check or a reload change, are planned when something reads the plan.
	if mode == "final" then
		V.Replan()
		V.Track(st)
		V.Snapshot()
	else
		V.Stale()
	end
	if mode then V.AlertNew(st) end
	V.Changed()
end

-- The gold to spend: what the character has less the reserve.
function V.Budget()
	local gold = GetMoney and GetMoney() or 0
	local reserve = math.floor(gold * V.ReservePct() / 100)
	return math.max(0, gold - reserve), gold, reserve
end

-- Free slots of the general bags (profession bags take only their kind).
function V.FreeSlots()
	if not (C_Container and C_Container.GetContainerNumFreeSlots) then return nil end
	local free = 0
	for bag = 0, 4 do
		local n, kind = C_Container.GetContainerNumFreeSlots(bag)
		if (kind == nil or kind == 0) and type(n) == "number" then free = free + n end
	end
	return free
end

-- The capital search costs up to tens of milliseconds, and gold changes
-- anywhere in the world (loot, repairs, the mail): a change only marks the
-- plan stale (V.Stale), and the plan is worked out when something reads
-- `V.state.plan` (the Vendor tab and its summary). What it is worked out
-- from (the gold less the reserve, the free bag slots) is read when it
-- goes stale, as a plan worked out at that moment would read it: the plan
-- read later is that one.

-- Reads the budget and the bags into `st`; returns the budget.
local function planInputs(st)
	local budget, gold, reserve = V.Budget()
	st.gold, st.reserve, st.slots = gold, reserve, V.BagsOn() and V.FreeSlots() or nil
	return budget
end

-- `st.plan`, when it is stale, is worked out on the first read.
local STATE = {
	__index = function(st, key)
		if key ~= "plan" then return nil end
		local budget, groups = rawget(st, "due"), rawget(st, "groups")
		if not (budget and groups) then return nil end
		local plan = V.Optimize(groups, budget, rawget(st, "slots"), stackOf)
		st.due, st.plan = nil, plan
		return plan
	end,
}

-- Works the plan out now.
function V.Replan()
	local st = V.state
	if not (st and st.groups) then return end
	local budget = planInputs(st)
	st.due, st.plan = nil, V.Optimize(st.groups, budget, st.slots, stackOf)
end

-- The plan is out of date: its budget and bags are read now, the search
-- waits for the first read of `V.state.plan` (V.Plan).
function V.Stale()
	local st = V.state
	if not (st and st.groups) then return end
	if getmetatable(st) ~= STATE then setmetatable(st, STATE) end
	st.due, st.plan = planInputs(st), nil
end

-- The plan of the opportunities shown (nil without any).
function V.Plan()
	local st = V.state
	return st and st.plan or nil
end

-- -------------------------------------------------------------- reading

function V.Here()
	return ns.Scan and ns.Scan.Market and ns.Scan.Market() or nil
end

-- The opportunities of the house the player is at (or of the last house
-- scanned), and whether they are of this house.
function V.Groups()
	local st = V.state
	if not (st and st.groups) then return {}, false end
	return st.groups, st.market == V.Here()
end

function V.Age()
	local st = V.state
	return st and (ns.Now() - (tonumber(st.at) or ns.Now())) or nil
end

-- Fresh opportunities of this house: how many, what they earn and what they
-- cost, as much of all of them together as the purse buys.
function V.FreshCount()
	local groups, here = V.Groups()
	if not here or (V.Age() or math.huge) > V.FRESH then return 0, 0, 0 end
	local left = (V.Budget())
	local count, profit, cost = 0, 0, 0
	for _, g in ipairs(groups) do
		local n, c, p = V.Within(g, left)
		if n > 0 then count, profit, cost, left = count + 1, profit + p, cost + c, left - c end
	end
	return count, profit, cost
end

local listeners = {}
function V.OnChange(fn) listeners[#listeners + 1] = fn end
function V.Changed()
	for _, fn in ipairs(listeners) do ns.Safe(fn) end
end

-- ----------------------------------------------------------------- record
-- db.flips: `open` the opportunities seen and not yet bought or gone (by
-- key), `log` what happened ({ at, g = the character, e = d found | x
-- withdrawn or gone | b bought | s sold to a merchant, i, k, n units,
-- c cost, p profit, r money received (a sale), d = when found, m the
-- house, why }), `hold` the units bought to sell to a merchant and not sold yet
-- ({ [item] = { n, c } }), `last` the last scan's listings under the
-- merchant's price with the prices they were kept at (the desktop app
-- works the opportunities out again from them), `seen` alerts given.

function V.DB()
	local db = ns.db
	if type(db.flips) ~= "table" then db.flips = {} end
	local v = db.flips
	if type(v.open) ~= "table" then v.open = {} end
	if type(v.log) ~= "table" then v.log = {} end
	if type(v.hold) ~= "table" then v.hold = {} end
	if type(v.seen) ~= "table" then v.seen = {} end
	return v
end

-- The units a character bought for a merchant and has not sold yet
-- ({ [item] = { n, c, at } }): each character's own, as its bags are.
function V.Hold(guid)
	local v = V.DB()
	if not guid then
		local c = ns.Char and ns.Char()
		guid = c and c.guid
	end
	if not guid then return {} end
	if type(v.hold[guid]) ~= "table" then v.hold[guid] = {} end
	return v.hold[guid]
end

-- Units bought for a merchant and never sold within the record's days are
-- no longer followed.
function V.PruneHold()
	local v = V.DB()
	local oldest = ns.Now() - V.LOG_DAYS * 86400
	for guid, items in pairs(v.hold) do
		if type(guid) ~= "string" or type(items) ~= "table" then
			v.hold[guid] = nil
		else
			for id, h in pairs(items) do
				if type(h) ~= "table" or (tonumber(h.at) or 0) < oldest or (tonumber(h.n) or 0) <= 0 then items[id] = nil end
			end
			if not next(items) then v.hold[guid] = nil end
		end
	end
end

-- The same listing at the next scan is the same opportunity.
function V.Key(g)
	return string.format("%d|%s|%d|%d", g.i, g.k, g.low, g.n)
end

local function prune(log)
	local oldest = ns.Now() - V.LOG_DAYS * 86400
	local keep = {}
	for _, e in ipairs(log) do
		if type(e) == "table" and (tonumber(e.at) or 0) >= oldest then keep[#keep + 1] = e end
	end
	-- Too many: the listings that came and went leave first, the oldest
	-- before; what was bought and sold stays as long as there is room.
	local over = #keep - V.LOG_MAX
	if over > 0 then
		local out = {}
		for _, e in ipairs(keep) do
			if over > 0 and (e.e == "d" or e.e == "x") then over = over - 1 else out[#out + 1] = e end
		end
		keep = out
	end
	while #keep > V.LOG_MAX do table.remove(keep, 1) end
	return keep
end

function V.Log(entry)
	local v = V.DB()
	entry.at = entry.at or ns.Now()
	-- `g`: the character (its GUID); `c` is the cost.
	local c = ns.Char and ns.Char()
	entry.g = entry.g or (c and c.guid)
	v.log[#v.log + 1] = entry
	if #v.log > V.LOG_MAX then v.log = prune(v.log) end
end

-- A new scan: what is new is found, what is gone (not bought) is gone.
function V.Track(st)
	local v = V.DB()
	local now = ns.Now()
	local present = {}
	for _, g in ipairs(st.groups) do
		local key = g.key
		present[key] = true
		local o = v.open[key]
		if o then
			g.found = o.d
		else
			v.open[key] = { d = st.at, i = g.i, k = g.k, n = g.n, c = g.c, p = g.p, m = st.market }
			g.found = st.at
			V.Log({ at = now, e = "d", i = g.i, k = g.k ~= "" and g.k or nil, n = g.n, c = g.c, p = g.p, m = st.market })
		end
	end
	for key, o in pairs(v.open) do
		local sure = not st.incomplete and not (st.unsure and st.unsure[o.i])
		if not present[key] and ((o.m == st.market and sure) or now - (tonumber(o.d) or 0) > V.LOG_DAYS * 86400) then
			v.open[key] = nil
			V.Log({ at = now, e = "x", i = o.i, k = o.k ~= "" and o.k or nil, n = o.n, c = o.c, p = o.p, d = o.d, m = o.m, why = "gone" })
		end
	end
end

-- The last scan's listings under the merchant's price, for the app.
function V.Snapshot()
	local st = V.state
	if not st then return end
	local v = V.DB()
	local list, prices, states, stacks, kinds = {}, {}, {}, {}, {}
	for j, f in ipairs(st.listings) do
		if j > V.SNAPSHOT then break end
		list[#list + 1] = { f.i, f.k ~= "" and f.k or nil, f.n, f.b }
		local key = f.i .. "|" .. f.k
		prices[key], states[key] = st.prices[key], st.states[key]
		stacks[f.i] = stackOf(f.i)
		kinds[f.i] = isCommodity(f.i, "") and 1 or 0
	end
	local d = V.diag
	v.last = {
		at = st.at, m = st.market, b = st.build, gold = st.gold, reserve = st.reserve, pct = V.ReservePct(), slots = st.slots,
		l = list, p = prices, s = states, st = stacks, cm = kinds,
		diag = { listings = d.listings, items = d.items, priced = d.priced, unsellable = d.unsellable, missing = d.missing,
			pending = d.pending, errors = d.errors, changed = d.changed, found = d.found, withdrawn = d.withdrawn, seconds = d.seconds },
	}
end

-- -------------------------------------------------------------- alerts

local lastAlert, waitingAlerts = 0, {}

-- What of an opportunity the purse buys now, the cheapest first: units,
-- cost, profit. (`g.lots`: its listings; without them, all or nothing.)
function V.Within(g, budget)
	budget = budget or V.Budget()
	if g.c <= budget then return g.n, g.c, g.p end
	local n, c, p = 0, 0, 0
	for _, lot in ipairs(g.lots or {}) do
		if c + lot.c <= budget then
			n, c, p = n + lot.n, c + lot.c, p + lot.p
		elseif g.kind == "commodity" then
			-- (Part of a listing: only of what is sold by the unit.)
			local take = math.min(lot.n, math.floor((budget - c) / lot.u))
			if take > 0 then n, c, p = n + take, c + take * lot.u, p + math.floor(lot.p * take / lot.n) end
			break
		end
	end
	return n, c, p
end

-- What an alert tells of it, nil when it is worth none: as much as the
-- purse buys now. Nobody is called to the auction house for gold they do
-- not have.
local function alertOf(g)
	local n, c, p = V.Within(g)
	local roi = n == g.n and g.roi or V.Roi(p, c)
	if n <= 0 or p < V.AlertProfit() or roi < V.AlertRoi() then return nil end
	return { i = g.i, n = n, c = c, p = p }
end

function V.AlertNew(st)
	if not V.AlertsOn() or st.market ~= V.Here() then return end
	local v = V.DB()
	local now = ns.Now()
	for key, at in pairs(v.seen) do
		if now - (tonumber(at) or 0) > V.ALERT_KEEP then v.seen[key] = nil end
	end
	-- (`v.part`: of an offer told for the part the purse bought, what that
	-- earned. Told again when the purse buys all of it, or twice as much.)
	local part = type(v.part) == "table" and v.part or {}
	for key in pairs(part) do if not v.seen[key] then part[key] = nil end end
	local fresh = {}
	for _, g in ipairs(st.groups) do
		local told = g.key and tonumber(part[g.key])
		local a = g.key and (told or not v.seen[g.key]) and alertOf(g)
		if a and (not told or a.n >= g.n or a.p >= 2 * told) then
			v.seen[g.key] = now
			part[g.key] = a.n < g.n and a.p or nil
			fresh[#fresh + 1] = a
		end
	end
	v.part = next(part) ~= nil and part or nil
	if #fresh == 0 then return end
	for _, g in ipairs(fresh) do waitingAlerts[#waitingAlerts + 1] = g end
	V.FlushAlerts()
end

-- The alerts waiting: one item of the news feed for the best of them, at
-- most every V.ALERT_GAP seconds, never in combat (News.lua: the minimap
-- button's badge counts it). A flip of V.URGENT or more also shows one
-- line in the middle of the screen, unless the player follows something:
-- the screen is that one's then. The sound as the option says.
V.URGENT = 10000 -- copper: a gold of profit
function V.FlushAlerts()
	if #waitingAlerts == 0 or ns.InCombat() then return end
	local now = ns.Now()
	if now - lastAlert < V.ALERT_GAP then
		if C_Timer and C_Timer.After and not V.alertTimer then
			V.alertTimer = true
			C_Timer.After(V.ALERT_GAP - (now - lastAlert) + 0.5, function() V.alertTimer = nil ns.Safe(V.FlushAlerts) end)
		end
		return
	end
	table.sort(waitingAlerts, function(a, b)
		if a.p ~= b.p then return a.p > b.p end
		return a.i < b.i
	end)
	local best, more = waitingAlerts[1], 0
	-- (The others the gold pays for too, once the first is bought.)
	local left = (V.Budget()) - best.c
	for j = 2, #waitingAlerts do
		if waitingAlerts[j].c <= left then more, left = more + 1, left - waitingAlerts[j].c end
	end
	waitingAlerts = {}
	lastAlert = now
	local name = V.Name(best.i)
	local text = string.format(ns.T("Sotto il prezzo del mercante: %s ×%d, investi %s, guadagni %s", "Under merchant price: %s ×%d, invest %s, earn %s"),
		name, best.n, ns.Coins(best.c), ns.Coins(best.p))
	if more > 0 then text = text .. string.format(ns.T(" (e altre %d)", " (and %d more)"), more) end
	local following = ns.Follow and ns.Follow.Get() ~= nil
	ns.Notify("vendor", text, { action = "vendor:" .. tostring(best.i), urgent = best.p >= V.URGENT and not following or nil, sound = V.SoundOn() })
	V.lastAlert = { text = text, i = best.i, at = now }
end
ns.On("PLAYER_REGEN_ENABLED", function() ns.Safe(V.FlushAlerts) end)

-- ------------------------------------------------------------------ names

function V.Name(itemID)
	local name = ns.Items and ns.Items.Name and ns.Items.Name(itemID)
	if not name then
		local known = ns.db and ns.db.items and ns.db.items[itemID]
		name = known and known.n
	end
	return ns.Plain(name or ("#" .. tostring(itemID)))
end

-- The Vendor tab on an item (the news feed, /ac vendor, the auction button).
function V.Open(itemID)
	V.selected = itemID
	if ns.Terminal and ns.Terminal.ShowTab then ns.Terminal.ShowTab("vendor") end
	if itemID and ns.Items and ns.Items.AuctionOpen and ns.Items.AuctionOpen() then V.Verify(itemID) end
end

-- ----------------------------------------------------- check and purchase
-- The line chosen is searched again; the answer says what can be bought
-- now under the merchant's price. Buying is the player's click.

V.check = nil   -- { i, k, at, rows, vs, units, cost, profit, commodity, status }
V.pending = nil -- a purchase sent, waiting for the server
V.lost = nil    -- the last purchase given up waiting: { i, vs, auctionID, row, at }
V.WAIT = 15     -- seconds a purchase sent waits for the server's answer
V.LATE = 300    -- seconds a purchase given up is still known for a late answer
V.QUOTE = 30    -- seconds a final price stands when the client does not say

local function say(text)
	V.status = text
	V.Changed()
end
V.Say = say

-- A purchase no longer waited for (no answer in time, or the window
-- closed before it came): kept as V.lost, so that a late answer is still
-- known for ours (V.TagPurchase; the ledger records the purchase by
-- itself, AuctionQueue.lua).
local function giveUp(p)
	if V.pending == p then V.pending = nil end
	V.lost = { i = p.i, vs = p.vs, auctionID = p.auctionID, row = p.row, at = ns.Now() }
end

-- Whether a purchase waits for the server. One it has not answered in
-- V.WAIT seconds is taken as gone (a request the server's limit dropped
-- gets no answer), and said: Check and Buy are free again. A commodity's
-- final price waits for the player's Confirm as long as the server holds
-- it (V.OnPrice), then goes, as the game's own window closes.
function V.Busy()
	local p = V.pending
	if p and p.awaiting and p.expires and ns.Now() >= p.expires then
		V.pending = nil
		say(ns.T("Il prezzo finale è scaduto: controlla di nuovo la riga.", "The final price has expired: check the line again."))
		return false
	end
	if p and not p.awaiting and ns.Now() - (tonumber(p.sent or p.started) or 0) >= V.WAIT then
		if not p.auctionID and not p.confirmed and C_AuctionHouse and C_AuctionHouse.CancelCommoditiesPurchase then C_AuctionHouse.CancelCommoditiesPurchase() end
		giveUp(p)
		say(ns.T("Il server non ha risposto all'acquisto: controlla di nuovo la riga.", "The server did not answer the purchase: check the line again."))
		return false
	end
	return p ~= nil
end

-- Asks again once the wait is over (a second past it: the clock counts
-- whole seconds), so the buttons come back by themselves.
local function waitAnswer(p)
	if C_Timer and C_Timer.After then
		C_Timer.After(V.WAIT + 1, function() if V.pending == p then ns.Safe(V.Busy) end end)
	end
end

function V.GroupOf(itemID, variant)
	for _, g in ipairs((V.state and V.state.groups) or {}) do
		if g.i == itemID and (variant == nil or g.k == variant) then return g end
	end
	return nil
end

-- Searches an item again (a search needs no click). False when it cannot
-- be searched now.
function V.Verify(itemID)
	if not itemID then return false end
	if not (ns.Items and ns.Items.AuctionOpen and ns.Items.AuctionOpen()) then
		say(ns.T("Apri la casa d'aste per controllare e comprare.", "Open the auction house to check and buy."))
		return false
	end
	if V.Busy() then return false end
	local g = V.GroupOf(itemID)
	local st = V.state
	if st and st.market ~= V.Here() then
		say(ns.T("Queste opportunità sono di un'altra casa d'aste: scansiona questa.", "These opportunities are of another auction house: scan this one."))
		return false
	end
	if C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() then
		say(ns.T("La casa d'aste è occupata: riprova tra un attimo.", "The auction house is busy: try again in a moment."))
		return false
	end
	V.check = { i = itemID, k = g and g.k or "", at = ns.Now(), searching = true }
	ns.Items.AskAuctions(itemID)
	say(string.format(ns.T("Controllo %s alla casa d'aste…", "Checking %s at the auction house…"), V.Name(itemID)))
	return true
end

-- The search's answer: what earns now. `rows` as AuctionQueue reads
-- them ({ unit, qty, own, auctionID, buyout, link }).
function V.OnResults(itemID, rows, commodity)
	local c = V.check
	if not (c and c.i == itemID and c.searching) then return end
	c.searching, c.commodity, c.at = false, commodity, ns.Now()
	local vs, state = V.PriceOf(itemID)
	if not vs then
		if state == "unknown" then
			V.Want(itemID, true)
			c.status = "price"
			say(ns.T("Il client non ha ancora il prezzo del mercante: riprova tra un attimo.", "The client does not have the merchant's price yet: try again in a moment."))
		else
			V.Withdraw(itemID, "none")
		end
		return
	end
	c.vs = vs
	local good, units, cost, profit = {}, 0, 0, 0
	-- The variants the search shows (the plain item always): only their
	-- lines can be confirmed or withdrawn by it.
	local covered = { [""] = true }
	-- A piece of gear searched by its number alone, and not one auction in
	-- the answer: that says nothing of it (the game's own window searches it
	-- with its level). Its line stays, to be opened from the game's list.
	local unseen = not commodity and #(rows or {}) == 0
	if unseen then covered = {} end
	V.kind[itemID] = commodity and true or false
	for _, r in ipairs(rows or {}) do
		if not r.own and not r.alt and r.qty and r.qty > 0 then
			local price, variant = vs, ""
			if not commodity and r.link then
				variant = ns.VariantFromLink and ns.VariantFromLink(r.link) or ""
				-- A variant whose own price the client does not give is left.
				if variant ~= "" then price = V.VariantPrice(itemID, variant, r.link) end
			end
			covered[variant] = true
			if commodity then
				if r.unit < vs then
					good[#good + 1] = { unit = r.unit, qty = r.qty, k = "" }
					units, cost, profit = units + r.qty, cost + r.unit * r.qty, profit + (vs - r.unit) * r.qty
				end
			elseif r.each and price and r.buyout and price > r.buyout and r.auctionID then
				-- Copies of an item that does not stack, at `buyout` each: one
				-- purchase buys one (AuctionQueue.lua Q.ItemRows).
				good[#good + 1] = { unit = r.buyout, qty = r.qty, each = true, auctionID = r.auctionID, buyout = r.buyout, vs = price, k = variant, p = price - r.buyout }
				units, cost, profit = units + r.qty, cost + r.buyout * r.qty, profit + (price - r.buyout) * r.qty
			elseif not r.each and price and r.buyout and price * r.qty > r.buyout and r.auctionID then
				good[#good + 1] = { unit = r.unit, qty = r.qty, auctionID = r.auctionID, buyout = r.buyout, vs = price, k = variant, p = price * r.qty - r.buyout }
				units, cost, profit = units + r.qty, cost + r.buyout, profit + price * r.qty - r.buyout
			end
		end
	end
	c.rows, c.units, c.cost, c.profit = good, units, cost, profit
	-- The lines of the variants searched, as they stand now: those that no
	-- longer earn go, the rest are replaced by what was found. A variant
	-- the search did not show keeps its line (the search was for the base
	-- item: open it from the game's list to check it).
	local st = V.state
	local here = st and st.market == V.Here()
	if here then
		local still = {}
		for _, r in ipairs(good) do still[r.k or ""] = true end
		local gone = {}
		for _, g in ipairs(st.groups or {}) do
			if g.i == itemID and covered[g.k] and not still[g.k] then gone[#gone + 1] = g end
		end
		for _, g in ipairs(gone) do V.LogWithdrawn(g, "changed") end
		for j = #st.listings, 1, -1 do
			local f = st.listings[j]
			if f.i == itemID and covered[f.k or ""] then table.remove(st.listings, j) end
		end
		for _, r in ipairs(good) do
			local f = { i = itemID, k = r.k or "", n = r.qty, b = r.buyout or r.unit * r.qty, vs = r.vs or vs, st = "checked" }
			st.listings[#st.listings + 1] = f
			st.prices[itemID .. "|" .. f.k], st.states[itemID .. "|" .. f.k] = f.vs, "checked"
		end
		V.checked[itemID] = c.at
		V.Rebuild(nil)
		if #gone > 0 then V.Snapshot() end
	end
	if units == 0 then
		c.status = "gone"
		if not here then return end
		if unseen then
			say(string.format(ns.T("%s: la ricerca non ne mostra nessuno. Aprilo dalla lista della casa d'aste (clic destro sulla riga).", "%s: the search shows none of it. Open it from the auction house's list (right-click the row)."), V.Name(itemID)))
			return
		end
		if c.k ~= "" and not covered[c.k] then
			say(string.format(ns.T("%s: la ricerca non mostra questa variante. Aprila dalla lista della casa d'aste (clic destro sulla riga).", "%s: the search does not show this variant. Open it from the auction house's list (right-click the row)."), V.Name(itemID)))
		else
			say(string.format(ns.T("%s: non è più sotto il prezzo del mercante. Tolto dalla lista.", "%s: no longer under the merchant's price. Taken off the list."), V.Name(itemID)))
		end
		return
	end
	c.status = "ok"
	say(string.format(ns.T("%s: %d sotto il prezzo del mercante (%s l'uno). Investi %s, guadagni %s. Clic su Compra.", "%s: %d under the merchant's price (%s each). Invest %s, earn %s. Click Buy."),
		V.Name(itemID), units, ns.Coins(vs), ns.Coins(cost), ns.Coins(profit)))
end

-- An opportunity withdrawn: out of `open`, into the record with why.
function V.LogWithdrawn(g, why)
	local st = V.state
	local v = V.DB()
	local key = g.key or V.Key(g)
	local o = v.open[key]
	v.open[key] = nil
	V.Log({ e = "x", i = g.i, k = g.k ~= "" and g.k or nil, n = g.n, c = g.c, p = g.p, d = o and o.d or (st and st.at), m = st and st.market, why = why })
	V.diag.withdrawn = (V.diag.withdrawn or 0) + 1
end

-- Every line of an item goes, at once, and the record says why (no
-- merchant buys it: `none`; it no longer earns: `changed`).
function V.Withdraw(itemID, why)
	local st = V.state
	if st and st.groups then
		for _, g in ipairs(st.groups) do
			if g.i == itemID then V.LogWithdrawn(g, why) end
		end
		for j = #st.listings, 1, -1 do
			if st.listings[j].i == itemID then table.remove(st.listings, j) end
		end
		V.Rebuild(nil)
		V.Snapshot()
	end
	if V.check and V.check.i == itemID then V.check.status = "gone" end
	say(why == "none"
		and string.format(ns.T("%s: nessun mercante lo compra. Tolto dalla lista.", "%s: no merchant buys it. Taken off the list."), V.Name(itemID))
		or string.format(ns.T("%s: non è più sotto il prezzo del mercante. Tolto dalla lista.", "%s: no longer under the merchant's price. Taken off the list."), V.Name(itemID)))
end

-- What the Buy button would buy now: a commodity's units (the most the
-- gold less the reserve pays for, cheapest first), or an item's most
-- profitable auction that the gold pays for. nil when nothing.
function V.NextBuy()
	local c = V.check
	if not (c and c.status == "ok" and c.rows and #c.rows > 0) then return nil end
	if ns.Now() - (c.at or 0) > 60 then return nil end
	local budget = V.Budget()
	if c.commodity then
		local qty, cost = 0, 0
		for _, r in ipairs(c.rows) do
			local afford = math.floor((budget - cost) / r.unit)
			local take = math.min(r.qty, math.max(0, afford))
			qty, cost = qty + take, cost + take * r.unit
			if take < r.qty then break end
		end
		if qty <= 0 then return nil, "gold" end
		return { commodity = true, qty = qty, cost = cost, profit = qty * c.vs - cost }
	end
	local best
	for _, r in ipairs(c.rows) do
		if not r.bought and r.buyout <= budget and (not best or r.p > best.p or (r.p == best.p and r.buyout < best.buyout)) then best = r end
	end
	if not best then return nil, "gold" end
	return { auctionID = best.auctionID, qty = best.each and 1 or best.qty, cost = best.buyout, profit = best.p, row = best }
end

-- The Buy button's click: one game action.
function V.Buy()
	local c = V.check
	if V.Busy() then return false end
	local b, why = V.NextBuy()
	if not b then
		say(why == "gold" and ns.T("Non hai abbastanza oro (al netto della riserva).", "Not enough gold (after the reserve).")
			or ns.T("Controlla di nuovo la riga prima di comprare.", "Check the line again before buying."))
		return false
	end
	-- The merchant's price as the client says it this very moment.
	local vs = V.PriceOf(c.i)
	if not vs or vs ~= c.vs then
		say(ns.T("Il prezzo del mercante è cambiato: controllo di nuovo.", "The merchant's price changed: checking again."))
		V.Verify(c.i)
		return false
	end
	if b.commodity then
		V.pending = { i = c.i, qty = b.qty, expected = b.cost, vs = vs, started = ns.Now() }
		C_AuctionHouse.StartCommoditiesPurchase(c.i, b.qty)
		say(string.format(ns.T("Chiedo il prezzo finale di %d…", "Asking the final price of %d…"), b.qty))
	else
		V.pending = { i = c.i, qty = b.qty, auctionID = b.auctionID, total = b.cost, vs = b.row.vs, row = b.row, started = ns.Now() }
		C_AuctionHouse.PlaceBid(b.auctionID, b.cost)
		say(string.format(ns.T("Compro %s ×%d a %s…", "Buying %s ×%d at %s…"), V.Name(c.i), b.qty, ns.Coins(b.cost)))
	end
	waitAnswer(V.pending)
	V.Changed()
	return true
end

-- The server's final price of a commodity purchase: Confirm is offered
-- only while the merchant pays more than it costs.
function V.OnPrice(_, totalPrice)
	local p = V.pending
	if not p or p.auctionID then return end
	if type(totalPrice) ~= "number" or totalPrice >= p.vs * p.qty then
		if C_AuctionHouse.CancelCommoditiesPurchase then C_AuctionHouse.CancelCommoditiesPurchase() end
		V.pending = nil
		V.Withdraw(p.i, "changed")
		say(string.format(ns.T("Il prezzo finale (%s) non lascia guadagno: acquisto annullato.", "The final price (%s) leaves no profit: purchase cancelled."), ns.Coins(totalPrice or 0)))
		return
	end
	p.total, p.awaiting = totalPrice, true
	-- How long the server holds this price: Blizzard's own dialog closes
	-- when it runs out.
	local left = C_AuctionHouse.GetQuoteDurationRemaining and tonumber((C_AuctionHouse.GetQuoteDurationRemaining()))
	if not left or left <= 0 then left = V.QUOTE end
	p.expires = ns.Now() + math.ceil(left)
	if C_Timer and C_Timer.After then
		C_Timer.After(math.ceil(left) + 1, function() if V.pending == p then ns.Safe(V.Busy) end end)
	end
	local profit = p.vs * p.qty - totalPrice
	local moved = totalPrice > p.expected and string.format(ns.T(" (salito di %s)", " (up %s)"), ns.Coins(totalPrice - p.expected)) or ""
	say(string.format(ns.T("Prezzo finale %s%s per %d: guadagni %s dal mercante. Clic su Conferma.", "Final price %s%s for %d: you earn %s at a merchant. Click Confirm."),
		ns.Coins(totalPrice), moved, p.qty, ns.Coins(profit)))
end

-- The player does not want it at the final price (the Cancel button, or
-- another line chosen): nothing is bought.
function V.Decline()
	local p = V.pending
	if not (p and p.awaiting) then return false end
	V.pending = nil
	if C_AuctionHouse.CancelCommoditiesPurchase then C_AuctionHouse.CancelCommoditiesPurchase() end
	say(string.format(ns.T("%s: acquisto lasciato, non hai speso niente.", "%s: purchase dropped, nothing was spent."), V.Name(p.i)))
	return true
end

-- A commodity's purchase asked of the server, by any window. Only one can
-- wait at a time: another one (the game's own buy page) takes the place of
-- ours, whose price the next answer is not.
function V.OnStarted(itemID, quantity)
	local p = V.pending
	if not p or p.auctionID or p.confirmed or (p.i == itemID and p.qty == quantity) then return end
	V.pending = nil
	V.status = nil
	V.Changed()
end
if hooksecurefunc and C_AuctionHouse and type(C_AuctionHouse.StartCommoditiesPurchase) == "function" then
	ns.HookGame(C_AuctionHouse, "StartCommoditiesPurchase", function(...) ns.Safe(V.OnStarted, ...) end)
end

-- The Confirm button's click (a commodity's second click).
function V.Confirm()
	local p = V.pending
	if not (p and p.awaiting) then return false end
	if not V.Busy() then return false end
	p.awaiting = false
	-- Once more, at the last click: the merchant's price as the client
	-- says it now, and the gold less the reserve.
	local vs = V.PriceOf(p.i)
	local budget = V.Budget()
	if not vs or p.total >= vs * p.qty or p.total > budget then
		if C_AuctionHouse.CancelCommoditiesPurchase then C_AuctionHouse.CancelCommoditiesPurchase() end
		V.pending = nil
		if not vs or p.total >= vs * p.qty then
			V.Withdraw(p.i, vs and "changed" or "none")
		else
			say(string.format(ns.T("Non hai più oro a sufficienza (al netto della riserva) per %s: acquisto annullato.", "No longer enough gold (after the reserve) for %s: purchase cancelled."), ns.Coins(p.total)))
		end
		V.Changed()
		return false
	end
	C_AuctionHouse.ConfirmCommoditiesPurchase(p.i, p.qty)
	p.confirmed, p.sent = true, ns.Now()
	say(ns.T("Confermato: attendo il server…", "Confirmed: waiting for the server…"))
	waitAnswer(p)
	return true
end

-- The server's answer to our purchase. The late answer to an auction's
-- purchase given up waiting: its row is bought (the ledger recorded it).
function V.OnPurchased(ok, auctionID)
	local p = V.pending
	if not p then
		local l = V.lost
		if ok and l and l.auctionID and l.auctionID == auctionID and ns.Now() - l.at <= V.LATE then
			V.lost = nil
			if l.row then l.row.bought = true end
			say(string.format(ns.T("Comprati %d. Arrivano per posta: vendili a un mercante qualsiasi.", "Bought %d. They arrive by mail: sell them to any merchant."), l.row and l.row.qty or 1))
			V.Stale()
		end
		return
	end
	-- (Another purchase's answer; goods that stack have no auction's id.)
	if auctionID and auctionID ~= p.auctionID then return end
	V.pending = nil
	if ok then
		if p.row then p.row.bought = true end
		say(string.format(ns.T("Comprati %d. Arrivano per posta: vendili a un mercante qualsiasi.", "Bought %d. They arrive by mail: sell them to any merchant."), p.qty))
		-- What is left of the line, searched again.
		if V.check and V.check.i == p.i then V.Verify(p.i) end
	else
		say(ns.T("Acquisto non riuscito: qualcuno è stato più veloce. Controllo di nuovo.", "Purchase failed: someone was faster. Checking again."))
		if V.check and V.check.i == p.i then V.Verify(p.i) end
	end
	V.Stale()
	V.Changed()
end

-- A purchase recorded by the ledger (AuctionQueue.lua's Q.Record, from
-- any window): true when it is a vendor flip (ours, or an opportunity
-- bought under the merchant's price elsewhere). It moves to `hold`, the
-- units waiting to be sold to a merchant.
function V.TagPurchase(itemID, quantity, copper)
	if not (itemID and quantity and quantity > 0) then return false end
	local p = V.pending
	local ours = p and p.i == itemID
	local g = V.GroupOf(itemID)
	-- A purchase given up waiting, answered late: its merchant's price.
	local l = V.lost
	local late = l and l.i == itemID and ns.Now() - (tonumber(l.at) or 0) <= V.LATE
	local vs = (p and p.i == itemID and p.vs) or (g and g.vs) or (late and l.vs) or nil
	if not ours and not (vs and copper and copper > 0 and copper < vs * quantity) then return false end
	vs = vs or V.PriceOf(itemID)
	if not vs then return false end
	local v = V.DB()
	local hold = V.Hold()
	local h = hold[itemID] or { n = 0, c = 0 }
	h.n, h.c, h.at = h.n + quantity, h.c + (copper or 0), ns.Now()
	hold[itemID] = h
	-- The opportunity bought: when it was found, what it was to earn.
	local found
	for key, o in pairs(v.open) do
		if o.i == itemID and (not found or (tonumber(o.d) or 0) < (tonumber(found.d) or 0)) then found = o found.key = key end
	end
	if found then v.open[found.key] = nil found.key = nil end
	V.Log({ e = "b", i = itemID, n = quantity, c = copper or 0, p = vs * quantity - (copper or 0), d = found and found.d or nil, m = V.Here() })
	return true
end

-- The answer to any purchase may concern ours: one about goods that
-- stack, only while we wait for goods that stack.
ns.On("COMMODITY_PRICE_UPDATED", function(_, unit, total) ns.Safe(V.OnPrice, unit, total) end)
for event, ok in pairs({ COMMODITY_PURCHASE_SUCCEEDED = true, COMMODITY_PURCHASE_FAILED = false, COMMODITY_PRICE_UNAVAILABLE = false }) do
	ns.On(event, function()
		-- (The answer to a purchase another window made: AuctionQueue.lua.)
		local heard = event ~= "COMMODITY_PRICE_UNAVAILABLE" and ns.Queue.heard
		if V.pending and not V.pending.auctionID and not (heard and heard.i ~= V.pending.i) then ns.Safe(V.OnPurchased, ok) end
	end)
end
ns.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(_, auctionID) ns.Safe(V.OnPurchased, true, auctionID) end)
ns.On("AUCTION_HOUSE_SHOW_ERROR", function(_, code)
	if V.pending and ns.Auctions.ErrorFits(code, "buy") then ns.Safe(V.OnPurchased, false) end
end)
ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, itemID)
	if ns.Queue and V.check and V.check.i == itemID then V.OnResults(itemID, ns.Queue.CommodityRows(itemID), true) end
end)
ns.On("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey)
	if ns.Queue and type(itemKey) == "table" and V.check and V.check.i == itemKey.itemID then V.OnResults(itemKey.itemID, ns.Queue.ItemRows(itemKey), false) end
end)

-- Closing the auction house drops a commodity purchase not confirmed (the
-- game does too) and the check: its rows go with the window. A purchase
-- still waiting for the server is no longer waited for (V.lost: a late
-- answer is still known).
function V.CancelPending()
	local p = V.pending
	if p then
		if not p.auctionID and C_AuctionHouse and C_AuctionHouse.CancelCommoditiesPurchase then C_AuctionHouse.CancelCommoditiesPurchase() end
		giveUp(p)
	end
	if V.check then V.check = nil end
	V.status = nil
end
ns.On("AUCTION_HOUSE_CLOSED", function() ns.Safe(V.OnClosed) V.Changed() end)
-- Gold changes anywhere (loot, repairs, the mail): the plan goes stale,
-- worked out again only when the Vendor tab reads it.
ns.On("PLAYER_MONEY", function() if V.state then ns.Debounce("vendorplan", 0.5, function() V.Stale() V.Changed() end) end end)

-- ------------------------------------------------------ sold to a merchant
-- With a merchant open, units of `hold` that leave the bags while the
-- gold grows by at least what the merchant pays were sold: the record
-- notes the money (the merchant's price now) and their cost. A buyback
-- in the same visit takes it back.

local visit

local function heldCounts(ids)
	local out = {}
	for id in pairs(ids) do
		out[id] = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(id, false)) or 0
	end
	return out
end

function V.OnMerchantShow()
	local hold = V.Hold()
	if not next(hold) then visit = nil return end
	-- The items followed during the visit: those this character held when
	-- it began (a sold one stays followed, for a buyback).
	local ids = {}
	for id in pairs(hold) do ids[id] = true end
	visit = { ids = ids, counts = heldCounts(ids), money = GetMoney and GetMoney() or 0, sold = {} }
end

function V.OnMerchantBags()
	if not visit then return end
	local hold = V.Hold()
	local now = heldCounts(visit.ids)
	local money = GetMoney and GetMoney() or 0
	local gained = money - visit.money
	for id, before in pairs(visit.counts) do
		local after = now[id] or 0
		local h = hold[id]
		if h and after < before then
			local sold = math.min(before - after, h.n)
			local vs = V.PriceOf(id)
			if sold > 0 and vs and gained >= sold * vs then
				local basis = h.n > 0 and math.floor(h.c * sold / h.n + 0.5) or 0
				local entry = { e = "s", i = id, n = sold, r = sold * vs, c = basis, p = sold * vs - basis }
				V.Log(entry)
				if ns.Learn then ns.Safe(ns.Learn.OnFlip, entry) end
				h.n, h.c = h.n - sold, h.c - basis
				gained = gained - sold * vs
				visit.sold[id] = entry
				if h.n <= 0 then hold[id] = nil end
			end
		elseif after > before and visit.sold[id] then
			-- Bought back: the sale is taken back, as far as it goes.
			local e = visit.sold[id]
			local back = math.min(after - before, e.n)
			-- Back at what they were sold for and what they cost, each.
			local refund = e.n > 0 and math.floor(e.r * back / e.n + 0.5) or 0
			local cost = e.n > 0 and math.floor(e.c * back / e.n + 0.5) or 0
			local hh = hold[id] or { n = 0, c = 0 }
			hh.n, hh.c, hh.at = hh.n + back, hh.c + cost, hh.at or ns.Now()
			hold[id] = hh
			e.n, e.r, e.c = e.n - back, e.r - refund, e.c - cost
			e.p = e.r - e.c
		end
	end
	visit.counts, visit.money = now, money
end

function V.OnMerchantClosed()
	if visit then
		-- A sale fully bought back leaves no line.
		local v = V.DB()
		for j = #v.log, 1, -1 do
			local e = v.log[j]
			if e.e == "s" and (tonumber(e.n) or 0) <= 0 then table.remove(v.log, j) end
		end
	end
	visit = nil
end

ns.On("MERCHANT_SHOW", function() ns.Safe(V.OnMerchantShow) end)
ns.On("MERCHANT_CLOSED", function() ns.Safe(V.OnMerchantClosed) end)
ns.On("BAG_UPDATE_DELAYED", function() if visit then ns.Debounce("vendorsold", 0.3, V.OnMerchantBags) end end)

-- ------------------------------------------------------------ at login
-- The last scan's opportunities come back after a reload, as old as they
-- are, from what was saved.

function V.Restore()
	local last = ns.db and ns.db.flips and ns.db.flips.last
	if type(last) ~= "table" or type(last.l) ~= "table" then return end
	local listings, prices, states = {}, {}, {}
	for _, l in ipairs(last.l) do
		if type(l) == "table" and tonumber(l[1]) and tonumber(l[3]) and tonumber(l[4]) then
			listings[#listings + 1] = { i = l[1], k = l[2] or "", n = l[3], b = l[4] }
		end
	end
	for k, p in pairs(type(last.p) == "table" and last.p or {}) do prices[k] = tonumber(p) end
	for i, c in pairs(type(last.cm) == "table" and last.cm or {}) do
		if tonumber(i) and V.kind[tonumber(i)] == nil then V.kind[tonumber(i)] = c == 1 end
	end
	for k, s in pairs(type(last.s) == "table" and last.s or {}) do
		-- A price read under another build is to be read again.
		states[k] = (tonumber(last.b) == V.Build()) and (s == "live" and "cache" or s) or "unknown"
	end
	if tonumber(last.b) ~= V.Build() then prices = {} end
	V.state = { at = tonumber(last.at) or 0, market = last.m, build = last.b, listings = listings, prices = prices, states = states }
	V.Rebuild(nil)
end

-- /ac vendor diag: the numbers of the last scan.
function V.DiagLines()
	local d = V.diag
	local covered = d.items > 0 and math.floor((d.priced + d.unsellable) * 1000 / d.items + 0.5) / 10 or 0
	return {
		string.format(ns.T("Inserzioni lette %d · oggetti %d · prezzi del mercante %d (+%d invendibili) · mancanti %d · copertura %.1f%%",
			"Listings read %d · items %d · merchant prices %d (+%d unsellable) · missing %d · coverage %.1f%%"), d.listings, d.items, d.priced, d.unsellable, d.missing, covered),
		string.format(ns.T("Richieste in corso %d · errori %d · prezzi cambiati da Blizzard %d · durata %d s · opportunità %d · ritirate %d",
			"Requests pending %d · errors %d · prices changed by Blizzard %d · took %d s · opportunities %d · withdrawn %d"), V.Pending(), d.errors, d.changed, d.seconds, d.found, d.withdrawn or 0),
	}
end

ns.On("PLAYER_LOGIN", function()
	ns.Safe(V.Restore)
	if ns.db and ns.db.flips then ns.Safe(V.PruneHold) end
end)
