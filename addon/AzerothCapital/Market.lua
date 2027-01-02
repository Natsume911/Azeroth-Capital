-- Azeroth Capital — market data handed over by the desktop app
-- (Data/AppData.lua): what to do with an item and its price in item
-- tooltips, and a small read-only API.

local _, ns = ...

-- The app's file as it is, whatever its age: for what does not age with
-- its prices (the goal, the settings, the routes, the recipes known, what
-- the player paid, …). Advice on the market never reads it: ns.AppData.
local function appFile()
	local d = AzerothCapitalAppData
	if type(d) == "table" and type(d.prices) == "table" then return d end
	return nil
end
ns.AppFile = appFile

-- When the app's prices were read at the house: how old they are, and what
-- is newer than them. (Its file is written again at each /reload, with
-- the prices it has: an app older than 0.21 says only that.)
function ns.AppPriced(d)
	return d and (tonumber(d.priced) or tonumber(d.generated)) or nil
end

-- Whether the app's advice stands aside: its prices are over ns.APP_HOURS
-- hours old and the player's own scan of that same house is newer. The
-- market then speaks through the scan, as without the app: what to buy at
-- the prices of three days ago is no advice beside today's. (A scan is
-- written whole at its end, so nothing flickers while one runs; new data
-- from the app undoes it. Looked at once in a piece of work.)
ns.APP_HOURS = 24
local function isAside(d)
	local at = ns.AppPriced(d)
	if not at or ns.Now() - at <= ns.APP_HOURS * 3600 then return false end
	local scan = ns.db and type(d.market) == "string" and ns.Scan and ns.Scan.ForHouse and ns.Scan.ForHouse(d.market)
	return scan and (tonumber(scan.at) or 0) > at or false
end

-- The app's data, for whatever rests on its prices: nil without the app,
-- and when its advice stands aside.
local function appData()
	local d, pass = AzerothCapitalAppData, ns.Pass()
	if pass and d ~= nil and pass.appFile == d then return pass.appData end
	d = appFile()
	local now = d and not isAside(d) and d or nil
	if pass and d then pass.appFile, pass.appData = d, now end
	return now
end
function ns.AppAside() return appData() == nil and appFile() ~= nil end
ns.AppData = appData

-- The moment up to which the app knows what this character did (its last
-- save read): what it bought, crafted and posted since is not in the
-- app's lists. nil without the app.
function ns.AppBasis(d)
	if not d then return nil end
	local guid = type(d.saves) == "table" and UnitGUID and UnitGUID("player")
	return guid and tonumber(d.saves[guid]) or tonumber(d.basis) or tonumber(d.generated)
end

local function appSold(p)
	local sold = type(p) == "table" and p[3]
	if type(sold) ~= "number" or sold < 0 then return nil end
	return sold / 10
end

-- The house the figures are for: the scan's the prices come from, else
-- the app's, else the one the player is at.
local function pricedMarket()
	local s = ns.Scan and ns.Scan.Current and ns.Scan.Current()
	if s then return s.market end
	local d = appData()
	if d and type(d.market) == "string" then return d.market end
	return ns.Scan and ns.Scan.Market and ns.Scan.Market() or nil
end
ns.PricedMarket = pricedMarket

-- Sales a day of the addon's own (History.lua H.Sales): what its scans of
-- that house saw going, against the starting prices' or what an item with
-- as many auctions on sale usually sells. An estimate, never 0.
local function ownSold(itemID)
	if not (ns.History and itemID) then return nil end
	return ns.History.Sold(itemID, pricedMarket())
end

-- ---------------------------------------------------- observed first
-- Sales a day come first from what was observed (the app's figure measured
-- at the house by auctionhouse.tk.gg; this account's own sale invoices),
-- then from what was inferred from two scans of the house (the app's own
-- scans, the addon's), then from the region's estimate. The engine's rule
-- (capital-core velocity.rs `own_floor`; fixtures/parity.lua `own_floor`):
-- the units this account sold of an item at the house over the last week
-- are sales the house had, so a figure under them is raised to them.
ns.OWN_SALES_DAYS = 7

local function valid(v) return type(v) == "number" and v == v and v >= 0 and v < math.huge end

-- `sold` (any source, nil when unknown) against `units` sold by this
-- account in the week: the figure, and true when it was raised to them.
function ns.OwnFloor(sold, units)
	units = tonumber(units) or 0
	local own = units / ns.OWN_SALES_DAYS
	if valid(sold) and sold >= own then return sold, false end
	if units > 0 then return own, true end
	if valid(sold) then return sold, false end
	return nil, false
end

-- How many of an item the player sells on a day it sells any: the middle
-- one of its selling days over the last two weeks (`days`: { today's units
-- so far, yesterday's… }), three such days at least (nil under them);
-- today, not over yet, never makes it lower. And the units it can
-- count on selling in a day, of the `sold` the house sells: the share it
-- plans for, or its own pace when that is more; never more than the house
-- sells. The app's rules (velocity.rs `own_pace`, `day_room`;
-- fixtures/parity.lua).
ns.OWN_PACE_DAYS, ns.OWN_PACE_ACTIVE = 14, 3
local function middle(days, from)
	local list = {}
	for ago, n in pairs(days) do if n > 0 and ago >= from then list[#list + 1] = n end end
	if #list < ns.OWN_PACE_ACTIVE then return nil end
	table.sort(list)
	local mid = math.floor(#list / 2)
	return #list % 2 == 1 and list[mid + 1] or (list[mid] + list[mid + 1]) / 2
end
function ns.PaceOf(days)
	local all, before = middle(days, 1), middle(days, 2)
	return all and before and math.max(all, before) or all or before
end

-- The hour (UTC) at which a player's day of selling ends and the next one
-- starts: the small hours of the region, so an evening past midnight stays
-- one day, whenever it is asked (counted back from now, one evening's sales
-- would fall in two days). The app's `Region::day_edge` (market.rs). And
-- the pace of `sales`, { { at, n } }, at `now` (velocity.rs `own_pace_at`).
ns.DAY_EDGE = { eu = 4, us = 11, kr = 20, tw = 20 }
local function sellingDay(at, region)
	return math.floor((at - (ns.DAY_EDGE[region] or ns.DAY_EDGE.eu) * 3600) / 86400)
end
function ns.PaceAt(sales, now, region)
	local days, today = {}, sellingDay(now, region)
	for _, s in ipairs(sales) do
		local ago = math.max(0, today - sellingDay(s.at, region)) + 1
		if ago <= ns.OWN_PACE_DAYS then days[ago] = (days[ago] or 0) + s.n end
	end
	return ns.PaceOf(days)
end
function ns.DayRoom(sold, share, pace)
	sold = valid(sold) and sold or 0
	return math.max(sold * math.max(0, math.min(1, share)), math.min(valid(pace) and pace or 0, sold))
end

-- This account's units sold at auction, by house and item: { week = {
-- [market] = { [itemID] = units of the last week } }, pace = { [market] = {
-- [itemID] = ns.PaceAt's } } }, from every character's sale
-- invoices (Capture.lua). A character's sales count at its faction's
-- house: the invoice does not say which house sold. Its region is its own,
-- else the one the save's client plays in (a character saved before its
-- region was kept, as the app reads it); with neither, its sales count
-- nowhere. Kept under the stamp.
local function ownSalesIndex()
	local out, sales, regions = { week = {}, pace = {} }, {}, {}
	local now = ns.Now()
	local since, from = now - ns.OWN_SALES_DAYS * 86400, now - ns.OWN_PACE_DAYS * 86400
	local client = ns.db and type(ns.db.client) == "table" and ns.db.client.region
	for _, c in pairs(ns.db and type(ns.db.characters) == "table" and ns.db.characters or {}) do
		local faction = type(c) == "table" and type(c.faction) == "string" and c.faction:lower()
		local region = type(c) == "table" and (c.region or client)
		if (faction == "alliance" or faction == "horde") and type(region) == "string" and region ~= "" and type(c.invoices) == "table" then
			local ruleset = (c.ruleset ~= "auto" and c.ruleset) or "normal"
			local market = string.format("%s/%s/%s", region:lower(), ruleset, faction)
			for _, e in ipairs(c.invoices) do
				local id, n, at = type(e) == "table" and tonumber(e.itemId), type(e) == "table" and tonumber(e.n), type(e) == "table" and tonumber(e.at)
				if e.kind == "sale" and id and n and n > 0 and at and at >= from then
					if at >= since then
						local m = out.week[market] or {}
						out.week[market] = m
						m[id] = (m[id] or 0) + n
					end
					local s = sales[market] or {}
					sales[market], regions[market] = s, region:lower()
					s[id] = s[id] or {}
					s[id][#s[id] + 1] = { at = at, n = n }
				end
			end
		end
	end
	for market, items in pairs(sales) do
		out.pace[market] = {}
		for id, s in pairs(items) do out.pace[market][id] = ns.PaceAt(s, now, regions[market]) end
	end
	return out
end

-- The index, kept: every price asks (a recipe list asks hundreds of
-- times), the invoices change only when the mailbox is read (Capture.lua
-- calls ns.OwnSalesChanged) and a sale leaves the week only once a day.
local ownIndex, ownAt = nil, nil
local OWN_KEEP = 600
-- (`ns.ownSales`: moves with them, for what else is kept of them: Guard.lua G.Ask.)
function ns.OwnSalesChanged() ownIndex, ns.ownSales = nil, (ns.ownSales or 0) + 1 end

local function ownOf(what, itemID, market)
	if not itemID then return nil end
	local t = ns.Clock()
	if not ownIndex or t < ownAt or t - ownAt >= OWN_KEEP then ownIndex, ownAt = ownSalesIndex(), t end
	if next(ownIndex[what]) == nil then return nil end
	local m = ownIndex[what][market or pricedMarket() or ""]
	return m and m[itemID]
end

-- Units of an item this account sold at the house of `market` (the priced
-- one by default) over the last week.
function ns.OwnSales(itemID, market) return ownOf("week", itemID, market) or 0 end

-- How many of it this account sells there on a day it sells any (ns.PaceOf);
-- nil when too few days say it.
function ns.OwnPace(itemID, market) return ownOf("pace", itemID, market) end

-- minBuyout, marketValue, soldPerDay (nil when unknown) in copper. A full
-- scan of this house newer than the app's data gives the prices, and a
-- search newer than both the lowest price (Scan.lua S.Price: the market
-- value stays the scan's, else the app's, never under that lowest price);
-- sales a day are the app's,
-- else the estimate from the addon's own scans, never under this
-- account's own sales here (ns.OwnFloor). Without a scan, the app nor
-- Auctionator: the starting price shipped with the addon (Pack.lua), a
-- week's usual price up to thirty days old (ns.PriceSource says "pack").
function ns.GetPrice(itemID)
	local d = appData()
	local p = d and itemID and d.prices[itemID]
	if type(p) ~= "table" then p = nil end
	local sold = appSold(p)
	if sold == nil then sold = ownSold(itemID) end
	-- Observed first: this account's own sales here are a floor.
	sold = ns.OwnFloor(sold, ns.OwnSales(itemID))
	if ns.Scan then
		local min, market, _, from = ns.Scan.Price(itemID)
		if min then
			if from == "search" and p and tonumber(p[2]) and not (ns.Scan.Current and ns.Scan.Current()) then market = math.max(tonumber(p[2]), min) end
			return min, market, sold
		end
	end
	if not p then
		-- Neither a scan nor the app: what Auctionator knows, if it is there.
		local price = ns.Auctionator and ns.Auctionator.Price and ns.Auctionator.Price(itemID)
		if not price then price = ns.Pack and ns.Pack.Price and ns.Pack.Price(itemID, pricedMarket()) end
		if price then return price, price, sold end
		return nil
	end
	return p[1], p[2], sold
end

-- Whether the scan the prices come from, a day old at most, saw nobody
-- selling the item: a starting price then says what it is worth, not what
-- buying it costs.
function ns.NobodySells(itemID)
	local s = ns.Scan and ns.Scan.Current and ns.Scan.Current()
	if not (s and itemID) or ns.Now() - (tonumber(s.at) or 0) > 86400 then return false end
	return s.items[itemID] == nil
end

-- Where an item's sales a day come from, observed first: "own" with the
-- units this account sold here in the week when they are the figure (a
-- floor above the rest), "app", or the addon's own estimate with the hours
-- of its scans: "scans" (what they saw going), "listed" (how many auctions
-- are on sale) or "pack" (the starting prices); nil when nothing tells.
function ns.SalesSource(itemID)
	local d = appData()
	local units = ns.OwnSales(itemID)
	local sold = appSold(d and itemID and d.prices[itemID])
	local hours, from
	if sold == nil and ns.History and itemID then sold, hours, from = ns.History.Sold(itemID, pricedMarket()) end
	local _, raised = ns.OwnFloor(sold, units)
	if raised then return "own", units end
	if appSold(d and itemID and d.prices[itemID]) then return "app" end
	if sold then return from or "scans", hours end
	return nil
end

-- What an item usually sold for this past week: the app's figure for its
-- house ("app"), else the addon's own week of scans of the house the
-- player is at ("scans"); nil when neither knows (never the starting
-- price: up to thirty days old, it is no ceiling for a price to sell at).
-- No sale is expected
-- above USUAL_CEILING times it: a lone auction far above it is one
-- seller's asking price, not what the item sells for.
ns.USUAL_CEILING = 1.5
function ns.Usual(itemID)
	local d = appData()
	local u = d and itemID and type(d.usual) == "table" and d.usual[itemID]
	if type(u) == "number" and u > 0 then return u, "app" end
	local own, from = nil, nil
	if ns.History and itemID then own, from = ns.History.Usual(itemID) end
	if own and from ~= "pack" then return own, "scans" end
	return nil
end

-- Where the prices of an item come from: "scan" (the player's own),
-- "app", "auctionator", "pack" (the starting prices shipped with the
-- addon), or nil when there are none.
function ns.PriceSource(itemID)
	if ns.Scan and ns.Scan.Price(itemID) then return "scan" end
	local d = appData()
	if d and itemID and type(d.prices[itemID]) == "table" then return "app" end
	if ns.Auctionator and ns.Auctionator.Price and ns.Auctionator.Price(itemID) then return "auctionator" end
	if ns.Pack and ns.Pack.Price and ns.Pack.Price(itemID, pricedMarket()) then return "pack" end
	return nil
end

-- Where an item's sales a day come from, in a few words: this account's
-- own sales here when they are the figure, the addon's own estimate, or
-- the app's figure measured at this very auction house, or inferred there
-- from two scans, or the source's estimate for the whole region (which can
-- be several times what one house sells). nil when nothing says.
function ns.SalesNote(itemID)
	local source, n = ns.SalesSource(itemID)
	if source == "own" then return string.format(ns.T("almeno le tue vendite qui: %d in 7 giorni", "at least your own sales here: %d in 7 days"), n) end
	if source == "scans" then return ns.T("stima dalle tue scansioni", "estimate from your scans") end
	if source == "listed" then return ns.T("stima da quante aste ci sono", "estimate from how many auctions there are") end
	if source == "pack" then return ns.Pack.WeekText() end
	local d = appFile()
	local s = d and type(d.sales) == "table" and d.sales
	-- "house" is what an app before 0.18 wrote for either of the next two.
	if s and (s.from == "observed" or s.from == "house") then return ns.T("misurate qui", "measured here") end
	if s and s.from == "inferred" then return ns.T("dedotte qui da due scansioni", "inferred here from two scans") end
	if s and s.from == "regional" then return ns.T("stima regionale", "regional estimate") end
	return nil
end

-- A count as a player reads it: to the unit under 100, to ten under a
-- thousand, to fifty above; thousands grouped as the language writes them
-- («3.150», «3,150»). Also the number it rounded to.
function ns.Count(v)
	local n
	if v < 100 then
		n = math.floor(v + 0.5)
	elseif v < 1000 then
		n = math.floor(v / 10 + 0.5) * 10
	else
		n = math.floor(v / 50 + 0.5) * 50
	end
	local sep = ns.NumberSeparators()
	local text = tostring(n):reverse():gsub("(%d%d%d)", "%1" .. sep):reverse()
	if text:sub(1, 1) == sep then text = text:sub(2) end
	return text, n
end

-- The sales a day in one line, with where they come from: «Se ne vendono
-- circa 3.150 al giorno (misurate qui)»; under one a day, «Se ne vende
-- meno di uno al giorno». nil when unknown.
function ns.SalesLine(itemID, sold)
	if type(sold) ~= "number" or sold ~= sold or sold < 0 then return nil end
	local note = ns.SalesNote(itemID)
	local tail = note and (" (" .. note .. ")") or ""
	if sold < 0.5 then return ns.T("Se ne vende meno di uno al giorno", "Fewer than one sells a day") .. tail end
	local text, n = ns.Count(sold)
	if n == 1 then return ns.T("Se ne vende circa uno al giorno", "About one sells a day") .. tail end
	return string.format(ns.T("Se ne vendono circa %s al giorno", "About %s sell a day"), text) .. tail
end

-- What the units of an item this character holds were bought for, the
-- newest first (the oldest went first, as the app's FIFO has it): the
-- addon's own purchases since the app's export, then the app's figure (its
-- ledger's lots still open, `paid`). { units, unit, total, held } or nil
-- when no price paid is known.
local function positiveNumber(v) return type(v) == "number" and v == v and v > 0 and v < 1e15 end

-- The purchase record's lines by item ({ [item] = { line numbers, oldest
-- first } }): what an item was bought for is read from its own lines, not
-- from a walk of the whole record (up to 500 lines) at each tooltip. Kept
-- under the stamp (ns.Memo: the record is among what moves it).
local function linesByItem()
	local log = ns.Queue and ns.Queue.Log and ns.db and ns.Queue.Log().log or {}
	local out = {}
	for k = 1, #log do
		local e = log[k]
		local i = type(e) == "table" and e.i
		if i ~= nil then
			local list = out[i]
			if not list then list = {} out[i] = list end
			list[#list + 1] = k
		end
	end
	return { log = log, lines = out }
end
local NO_LINES = {}

-- What this character crafted, by the item made: each batch of the record
-- of crafts (Crafting.lua C.Produced) whose reagents' cost was known when
-- it was made ({ at, units, cost, c, full = every reagent's cost is in it
-- }). Kept under the stamp as the purchases are.
local function madeByItem()
	local out = {}
	local log = ns.db and type(ns.db.produced) == "table" and ns.db.produced or {}
	local schematics = ns.db and type(ns.db.schematics) == "table" and ns.db.schematics or {}
	for _, e in ipairs(log) do
		local s = type(e) == "table" and schematics[e.s]
		local out_ = type(s) == "table" and tonumber(s.out)
		local x, n = type(e) == "table" and tonumber(e.x) or 0, type(e) == "table" and tonumber(e.n) or 0
		if out_ and x > 0 and n > 0 then
			local per = tonumber(e.y) or ((math.max(1, tonumber(s.min) or 1) + math.max(1, tonumber(s.max) or tonumber(s.min) or 1)) / 2)
			local list = out[out_]
			if not list then list = {} out[out_] = list end
			list[#list + 1] = { at = tonumber(e.at) or 0, units = math.max(1, math.floor(n * per + 0.5)), cost = x, c = e.c, full = tonumber(e.f) == n }
		end
	end
	return out
end

-- What this character is known to have spent on an item since `basis`, the
-- newest first: { at, n, cost, made (crafted, not bought), full (the cost
-- of a craft with every reagent's in it) }.
local function lotsOf(itemID, basis)
	local index = ns.Memo and ns.Memo("market:paid", linesByItem) or linesByItem()
	local log, lines = index.log, index.lines[itemID] or NO_LINES
	local guid = UnitGUID and UnitGUID("player")
	local lots = {}
	for x = #lines, 1, -1 do
		local e = log[lines[x]]
		local n, spent = type(e) == "table" and tonumber(e.n) or 0, type(e) == "table" and tonumber(e.s) or 0
		if n > 0 and spent > 0 and e.i == itemID and (tonumber(e.at) or 0) > basis and (not e.c or not guid or e.c == guid) then
			lots[#lots + 1] = { at = tonumber(e.at) or 0, n = n, cost = spent, full = true, k = #lots }
		end
	end
	local madeIndex = ns.Memo and ns.Memo("market:made", madeByItem) or madeByItem()
	for _, m in ipairs(madeIndex[itemID] or NO_LINES) do
		if m.at > basis and (not m.c or not guid or m.c == guid) then
			lots[#lots + 1] = { at = m.at, n = m.units, cost = m.cost, made = true, full = m.full, k = #lots }
		end
	end
	-- Newest first (a purchase and a craft at the same moment: the record's order).
	table.sort(lots, function(a, b) if a.at ~= b.at then return a.at > b.at end return a.k < b.k end)
	return lots
end
ns.PaidLots = lotsOf

local function heldOf(itemID)
	return (ns.Sets and ns.Sets.Holdings()(itemID)) or ((C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID, true)) or 0)
end

-- What the units held cost this character: what it paid at auction (and
-- what the addon bought from a merchant), and what the reagents of what it
-- crafted cost it when it made them (a reagent it crafted itself carries
-- its own cost on: ore to bars to the piece). The newest lots first, up to
-- the units held; then the app's figure; then, of an essence, what was
-- paid for the other one of its tier it was converted from (a greater
-- bought and split gives three lesser at a third of its price each), past
-- those of it still held. { units, unit, total, held, made (units of them
-- crafted) } or nil.
function ns.Paid(itemID, held)
	if not itemID then return nil end
	held = held or heldOf(itemID)
	if held <= 0 then return nil end
	-- (What was paid does not age.)
	local d = appFile()
	local basis = ns.AppBasis(d) or 0
	local units, cost, made = 0, 0, 0
	for _, l in ipairs(lotsOf(itemID, basis)) do
		if units >= held then break end
		local take = math.min(l.n, held - units)
		units, cost = units + take, cost + take * l.cost / l.n
		if l.made then made = made + take end
	end
	local p = d and type(d.paid) == "table" and d.paid[itemID]
	if units < held and type(p) == "table" and positiveNumber(tonumber(p.c)) and positiveNumber(tonumber(p.n)) then
		local take = math.min(p.n, held - units)
		units, cost = units + take, cost + take * p.c
	end
	local other, greater
	if units < held and ns.Disenchant and ns.Disenchant.EssencePair then other, greater = ns.Disenchant.EssencePair(itemID) end
	if other then
		-- Units of this one a unit of the other gives.
		local gives, whole = greater and 1 / 3 or 3, heldOf(other)
		for _, l in ipairs(lotsOf(other, basis)) do
			if units >= held then break end
			local left = math.max(0, l.n - whole)
			whole = math.max(0, whole - l.n)
			local take = math.min(left * gives, held - units)
			units, cost = units + take, cost + take * l.cost / l.n / gives
		end
		units = math.floor(units + 0.001)
	end
	if units <= 0 then return nil end
	return { units = units, unit = math.floor(cost / units + 0.5), total = math.floor(cost + 0.5), held = held, made = made }
end

-- The least price a unit can be sold at auction for without a loss: what
-- it cost (ns.Paid) once the house's cut is taken from the sale (5 %, 15 %
-- at Blackwater); the deposit, lost only when it does not sell, apart.
-- What it cost stays what it cost: a market that rose since does not move
-- it. nil when the cost is not known. Also ns.Paid's answer. The engine's
-- `break_even` (capital-core dip.rs), the same cases in fixtures/parity.lua.
function ns.EvenPrice(cost, cut) return math.ceil(cost / (1 - cut)) end
function ns.BreakEven(itemID, held)
	local p = ns.Paid(itemID, held)
	if not p then return nil end
	local cut = (ns.Guard and ns.Guard.Cut and ns.Guard.Cut()) or 0.05
	return ns.EvenPrice(p.unit, cut), p
end

-- What the units held were bought for beside what one nets today, by the
-- one valuation (Guard.lua G.Outlet: at auction after the cut and the
-- deposits expected to be lost, or a merchant's price when that is more),
-- in one short line: «Pagate 14s l'una · oggi ne ricavi 13s: −1g in
-- tutto». nil when the price paid is unknown. It informs only: what was
-- paid is sunk, what to do weighs today's options alone.
function ns.PaidLine(itemID, held)
	local p = ns.Paid(itemID, held)
	if not p then return nil end
	local G = ns.Guard
	local v = G and G.Outlet and G.Outlet(itemID)
	local net = v and v.outlet ~= "unknown" and v.revenue or nil
	if net and net <= 0 and not positiveNumber(v.merchant) then net = nil end
	local part = p.units < p.held and string.format(ns.T(" (%d di %d)", " (%d of %d)"), p.units, p.held) or ""
	local text = (p.made or 0) >= p.units
		and string.format(ns.T("Costate %s l'una in materiali%s", "Cost %s each in materials%s"), ns.Coins(p.unit), part)
		or string.format(ns.T("Pagate %s l'una%s", "Paid %s each%s"), ns.Coins(p.unit), part)
	-- The least price that covers it, after the house's cut.
	local even = ns.BreakEven(itemID, held)
	if even and even > 0 then text = text .. string.format(ns.T(" · pareggio %s", " · break-even %s"), ns.Coins(even)) end
	if not net then return text end
	local diff = (net - p.unit) * p.units
	local signed = (diff > 0 and "+" or (diff < 0 and "-" or "")) .. ns.Coins(diff)
	return text .. string.format(ns.T(" · oggi ne ricavi %s: %s in tutto", " · today they net %s: %s in all"), ns.Coins(net), signed)
end

-- What a craft's product fetches, a unit, at auction (after the cut and
-- the deposits expected to be lost) and from a merchant, the better one
-- first: «2s 5c dal mercante · 1s 75c all'asta». nil for an item no recipe
-- the addon knows makes, or with no price either way.
function ns.WorthLine(itemID)
	local C = ns.CraftQueue
	local w = C and C.ProductWorth and C.ProductWorth(itemID)
	if not w then return nil end
	local auction = w.auction and w.auction > 0 and string.format(ns.T("%s all'asta", "%s at auction"), ns.Coins(w.auction)) or nil
	local merchant = w.merchant and string.format(ns.T("%s dal mercante", "%s from a merchant"), ns.Coins(w.merchant)) or nil
	if auction and merchant then
		if w.outlet == "merchant" then return merchant .. " · " .. auction end
		return auction .. " · " .. merchant
	end
	return auction or merchant
end

-- Whether the prices shown come from the player's own scan.
function ns.PriceFromScan(itemID)
	return ns.Scan ~= nil and ns.Scan.Price(itemID) ~= nil
end

local function money(copper)
	if GetCoinTextureString then return GetCoinTextureString(copper) end
	copper = math.floor(copper + 0.5)
	local g = math.floor(copper / 10000)
	local s = math.floor(copper / 100) % 100
	local c = copper % 100
	-- No leading zero units ("90s 87c", not "0g 90s 87c") and no trailing
	-- ones ("5g 76s", not "5g 76s 00c").
	local G, S, C = ns.Symbol("coin.gold"), ns.Symbol("coin.silver"), ns.Symbol("coin.copper")
	if g > 0 then
		if c > 0 then return string.format("%d%s %02d%s %02d%s", g, G, s, S, c, C) end
		if s > 0 then return string.format("%d%s %02d%s", g, G, s, S) end
		return string.format("%d%s", g, G)
	end
	if s > 0 then return c > 0 and string.format("%d%s %02d%s", s, S, c, C) or string.format("%d%s", s, S) end
	return string.format("%d%s", c, C)
end
ns.Money = money

-- Where the prices of an item come from and how old they are, in one
-- line: «Dati: la tua scansione di 6 h fa», «Dati: Auctionator, oggi»,
-- or the app's source as it asks to be credited and when the app sent
-- the figures («Data by Umbral Market · dall'app, 6 h fa»).
local function sourceLine(itemID, source, d, variant)
	-- A variant's own price: its scan's, or a search of it.
	if variant then
		if variant.from == "search" then return ns.T("Dati: ", "Data: ") .. ns.Scan.SeenText(variant.at) end
		local s = ns.Scan.Current() or ns.Scan.ForHouse(ns.Scan.Market())
		local age = s and ns.Scan.AgeText(s)
		return age and string.format(ns.T("Dati: la tua %s", "Data: your %s"), age) or ns.T("Dati: la tua scansione in gioco", "Data: your in-game scan")
	end
	-- The lowest price from a search newer than the scan.
	local seen = source == "scan" and ns.Scan.SeenAt and ns.Scan.SeenAt(itemID)
	if seen then return ns.T("Dati: ", "Data: ") .. ns.Scan.SeenText(seen) end
	if source == "scan" then
		local age = ns.Scan.AgeText()
		return age and string.format(ns.T("Dati: la tua %s", "Data: your %s"), age) or ns.T("Dati: la tua scansione in gioco", "Data: your in-game scan")
	elseif source == "auctionator" then
		return ns.T("Dati: ", "Data: ") .. ns.Auctionator.AgeText(select(2, ns.Auctionator.Price(itemID)))
	elseif source == "pack" then
		return ns.T("Dati: ", "Data: ") .. ns.Pack.SourceText()
	end
	local credit = (d.attribution and d.attribution ~= "") and ns.Plain(tostring(d.attribution)) or nil
	local generated = ns.AppPriced(d)
	if not generated then return credit or ns.T("Dati: dall'app", "Data: from the app") end
	local hours = math.floor((ns.Now() - generated) / 3600)
	local age = hours < 1 and ns.T("dall'app, adesso", "from the app, just now") or string.format(ns.T("dall'app, %s", "from the app, %s"), ns.AgoText(hours * 3600))
	return credit and (credit .. " · " .. age) or (ns.T("Dati: ", "Data: ") .. age)
end

-- How old the prices of an item are, in seconds (nil when unknown): the
-- scan's, the app's export, Auctionator's (by the day: today counts as
-- fresh). Past STALE the tooltip says where they come from without Shift,
-- in amber: an old price is worth a look before acting on it.
local STALE = 2 * 3600
local function priceAge(itemID, source, d, variant)
	if variant then return variant.at and math.max(0, ns.Now() - variant.at) or nil end
	local seen = source == "scan" and ns.Scan.SeenAt and ns.Scan.SeenAt(itemID)
	if seen then return math.max(0, ns.Now() - seen) end
	if source == "scan" then
		local s = ns.Scan.Current and ns.Scan.Current()
		local at = s and tonumber(s.at)
		return at and math.max(0, ns.Now() - at) or nil
	elseif source == "auctionator" then
		local days = select(2, ns.Auctionator.Price(itemID))
		return days and days >= 1 and math.floor(days) * 86400 or 0
	elseif source == "pack" then
		return ns.Pack.Age()
	end
	local generated = ns.AppPriced(d)
	return generated and math.max(0, ns.Now() - generated) or nil
end

local STAT_NAMES = {
	STRENGTH = { "Forza", "Strength" }, AGILITY = { "Agilità", "Agility" }, STAMINA = { "Tempra", "Stamina" },
	INTELLECT = { "Intelletto", "Intellect" }, SPIRIT = { "Spirito", "Spirit" }, ARMOR = { "Armatura", "Armor" },
	ATTACK_POWER = { "Potenza d'attacco", "Attack power" }, RANGED_ATTACK_POWER = { "Potenza a distanza", "Ranged attack power" },
	DAMAGE_PER_SECOND = { "DPS dell'arma", "Weapon DPS" }, CRIT_RATING = { "Critico", "Crit" }, HIT_RATING = { "Colpire", "Hit" },
	SPELL_POWER = { "Potere magico", "Spell power" }, SPELL_DAMAGE_DONE = { "Danni magici", "Spell damage" },
	SPELL_HEALING_DONE = { "Cure", "Healing" }, MANA_REGENERATION = { "Mana ogni 5 s", "Mana per 5 s" },
	DEFENSE_SKILL_RATING = { "Difesa", "Defense" }, DODGE_RATING = { "Schivata", "Dodge" },
}
local ROLE_NAMES = {
	strength = { "fisico, Forza", "physical, Strength" }, agility = { "fisico, Agilità", "physical, Agility" },
	ranged = { "a distanza", "ranged" }, tank = { "tank", "tank" }, caster = { "incantatore", "caster" }, healer = { "guaritore", "healer" },
}
local function statName(k)
	local n = STAT_NAMES[k]
	if n then return ns.T(n[1], n[2]) end
	return (k:lower():gsub("_", " "))
end
local function number(v)
	if math.abs(v - math.floor(v + 0.5)) < 0.05 then return string.format("%+d", math.floor(v + 0.5)) end
	return string.format("%+.1f", v)
end

-- The piece against the one worn in its slot, in the app's points for this
-- character's role: what to buy (or keep) at a glance.
local function fitLines(tooltip, gain, changes, role, effects)
	local r = ROLE_NAMES[role or ""]
	local label = r and string.format(ns.T("Per te (%s)", "For you (%s)"), ns.T(r[1], r[2])) or ns.T("Per te", "For you")
	if math.abs(gain) < 0.5 then
		tooltip:AddDoubleLine(label, ns.T("come quello che indossi", "same as what you wear"), 1, 1, 1, 0.6, 0.6, 0.6)
	else
		local green = gain > 0
		tooltip:AddDoubleLine(label, string.format(ns.T("%s punti", "%s points"), number(gain)), 1, 1, 1, green and 0.3 or 1, green and 1 or 0.35, green and 0.3 or 0.35)
	end
	local parts = {}
	for i = 1, math.min(3, #changes) do
		parts[#parts + 1] = statName(changes[i].k) .. " " .. number(changes[i].d)
	end
	if #parts > 0 then tooltip:AddLine("|cffaaaaaa" .. table.concat(parts, " · ") .. "|r") end
	-- A proc or a use is worth something the points do not know.
	if effects then tooltip:AddLine("|cff888888" .. ns.T("Effetti speciali (proc, usi) non contati nei punti.", "Special effects (procs, uses) are not counted in the points.") .. "|r") end
end

-- The plan, where it matters: how many are still to buy (and the most to
-- pay), with every craft it is for, the rest of each set and the gold
-- behind it; or the price to sell at and the floor.
local function planLines(tooltip, itemID, posted)
	local lists = ns.Lists and ns.Lists()
	if type(lists) ~= "table" then return false end
	-- (The price to sell at and the floor already said by the first lines.)
	for _, l in ipairs(posted and {} or lists.posts or {}) do
		if l.i == itemID and tonumber(l.normal) and tonumber(l.min) then
			tooltip:AddDoubleLine(ns.T("Vendi a", "Sell at"), ns.Coined(money(l.normal) .. "  |cff888888" .. ns.T("non sotto ", "not below ") .. money(l.min) .. "|r"), 1, 0.82, 0, 1, 1, 1)
			return true
		end
	end
	-- A trade between houses: where to buy it, up to which price, and
	-- where to sell it.
	for _, l in ipairs(type(lists.carry) == "table" and lists.carry or {}) do
		if l.i == itemID and tonumber(l.max) and tonumber(l.sell) and ns.Queue and ns.Queue.HouseName then
			tooltip:AddDoubleLine(string.format("%s -> %s", ns.Queue.HouseName(l.at), ns.Queue.HouseName(l.to)),
				ns.Coined(string.format("%s %s  |cff888888%s %s|r", ns.T("compra fino a", "buy up to"), money(tonumber(l.max)), ns.T("rivendi a", "sell at"), money(tonumber(l.sell)))), 1, 0.82, 0, 1, 1, 1)
			return true
		end
	end
	local sets = ns.Sets and appData() and ns.Sets.Current()
	local e = sets and ns.Sets.LineFor(sets, itemID)
	if e and not e.vendor then
		tooltip:AddDoubleLine(ns.T("Da comprare", "To buy"), ns.Coined(string.format("%d  |cff888888%s %s|r", e.need, ns.T("al massimo", "at most"), money(tonumber(e.max) or 0))), 1, 0.82, 0, 1, 1, 1)
		if e.set then
			tooltip:AddLine("|cffaaaaaa" .. ns.Sets.BuyText(e, true) .. "|r", 1, 1, 1, true)
			tooltip:AddLine("|cff888888" .. ns.Sets.GoldText(sets) .. "|r", 1, 1, 1, true)
		end
		return true
	end
	-- A reagent of the plan held, or held back with its set: every reagent.
	local text = sets and ns.Sets.ReagentText(sets, itemID, true)
	if text then
		tooltip:AddLine("|cffaaaaaa" .. text .. "|r", 1, 1, 1, true)
		if #sets.why > 0 then tooltip:AddLine("|cff888888" .. ns.Sets.GoldText(sets) .. "|r", 1, 1, 1, true) end
		return true
	end
	for _, l in ipairs(lists.shopping or {}) do
		if l.i == itemID and not l.vendor and tonumber(l.n) then
			tooltip:AddDoubleLine(ns.T("Da comprare", "To buy"), ns.T("fatto", "done"), 1, 0.82, 0, 0.3, 1, 0.3)
			return true
		end
	end
	return false
end

-- The addon's block in an item tooltip reads the same for every item:
--
--   1. the verdict: what to do with it, on the left in the colour code of
--      the game's windows (green earns, amber is a caution, red loses, grey
--      is information, gold your path's own), and on the right its one
--      number (green a gain, red a loss, gold a net or a price): «Vendine
--      5 a 54c | 2s 56c», «Crea 5 | +60s», «Disincantalo | ~1g 2s». No
--      verdict: the price («Prezzo | 95c»).
--   2. at most one short line of context: why, or what to mind first (a
--      market reset or a new price level comes before the verdict's own:
--      «Si vende in giornata · non sotto 50c»).
--   3. «Maiusc: dettagli» in grey, until the player knows it (HINT_USES);
--      on its right, in amber, how old the prices are once they are over
--      two hours old.
--
-- A grey item that only a merchant takes says nothing: every player knows.
--
-- Everything else only while Shift is held, after the same head: the
-- context lines the head had no room for, the whole sentence of the plan
-- (every craft and every reagent), what was paid, the raid night, a
-- crate's hand-ins, the options side by side (a merchant, the auction
-- house, disenchanting), the price and the sales a day, who sells it,
-- your last sales, what a product fetches, the gear's points, a
-- disenchant's results, a recipe's figures, a coming event, where to find
-- it, a merchant paying more, and where the prices come from, last.
local INFO = { 0.82, 0.82, 0.82 }

-- The hint about Shift goes once the player has held it on this many
-- tooltips, each at least a minute after the one before (`db.hints.shift`).
local HINT_USES, HINT_APART = 3, 60
local function hintUses() return tonumber(type(ns.db.hints) == "table" and ns.db.hints.shift) or 0 end
local hintAt
local function noteShift()
	local n, now = hintUses(), ns.Clock()
	if n >= HINT_USES or (hintAt and now - hintAt < HINT_APART) then return end
	hintAt = now
	if type(ns.db.hints) ~= "table" then ns.db.hints = {} end
	ns.db.hints.shift = n + 1
end

-- «prezzi di 6 h fa»: how old prices over STALE are, for the hint's right.
local function staleText(age)
	if age >= 2 * 86400 then return string.format(ns.T("prezzi di %d g fa", "prices %d d old"), math.floor(age / 86400)) end
	return string.format(ns.T("prezzi di %d h fa", "prices %d h old"), math.floor(age / 3600))
end

local function build(tooltip, itemID, link, data, state, shift, where)
	local min, market, sold = ns.GetPrice(itemID)
	-- A piece of gear with a random suffix: its own variant's price (the
	-- scan's or a search's); the item's, every variant's, only when the
	-- variant has none, and the Shift details say so.
	local variantKey = link and ns.VariantFromLink(link) or ""
	local variant, anyVariant
	if variantKey ~= "" and ns.Scan and ns.Scan.VariantPrice then
		local vmin, vmv, _, _, from, at = ns.Scan.VariantPrice(itemID, variantKey)
		if vmin then
			min, market, variant = vmin, vmv, { from = from, at = at }
		elseif min then
			anyVariant = true
		end
	end
	if link and ns.LearnStats then ns.LearnStats(link) end
	local gain, changes, role, effects
	if link and ns.Fit then gain, changes, role, effects = ns.Fit(link) end
	local teaches = ns.RecipeItems and ns.RecipeItems.Entry(itemID) ~= nil
	local event, dir
	if ns.EventText then event, dir = ns.EventText(itemID) end
	-- A piece of gear: disenchant it, or sell it to a merchant or at
	-- auction (Disenchant.lua); an essence worth converting first.
	-- Where this copy is (`state`): worn (no advice to sell it), bound (no
	-- auction).
	local De = ns.Disenchant
	local de = De and De.Advice(itemID, link, data, state) or nil
	local essence = De and De.Essence and De.Essence(itemID) or nil
	local verdict = ns.Verdict and ns.Verdict(itemID, link, { gain = gain, de = de or false, state = state })
	-- Nothing about converting to sell what is kept for a path to 300, or
	-- never to be offered.
	if verdict and (verdict.path or verdict.kind == "never") then essence = nil end
	-- An item of a merchant's page that pays to resell at auction
	-- (Resale.lua): `where`, its index there.
	local R = ns.Resale
	local resale = where and R and R.At and R.At(where) or nil
	local plain = not link or ns.VariantFromLink(link) == ""
	-- What the units held were bought for, beside what they net today.
	local paid = plain and ns.PaidLine and ns.PaidLine(itemID) or nil
	-- A craft's product: what it fetches at auction and from a merchant.
	local worth = plain and ns.WorthLine and ns.WorthLine(itemID) or nil
	-- Where to find it (World.lua): the world catalogue, loaded the first
	-- time Shift asks for it.
	local W = ns.World
	local world = W and ((shift and W.ItemLines(itemID)) or (not shift and W.Has(itemID))) or nil
	-- A consumable of your raid nights (Raid.lua): how many a night uses,
	-- what crafting and buying one cost.
	local raid = plain and ns.Raid and ns.Raid.TooltipLine(itemID) or nil
	-- A sealed crate (CrateFavor.lua): the Merchant's Favor your last
	-- hand-ins of it paid.
	local crate = ns.CrateFavor and ns.CrateFavor.TooltipLine(itemID) or nil
	-- A crate to fill, a writ or what a writ asks (Favor.lua).
	local favor = ns.Favor and ns.Favor.TooltipLine(itemID) or nil
	-- Who asks for it: the quests, the character's own first (Quests.lua).
	local quest = plain and ns.QuestGoods and ns.QuestGoods.Line(itemID) or nil
	if not favor and not quest and not min and not gain and not teaches and not event and not verdict and not paid and not worth and not de and not essence and not world and not raid and not crate and not resale then return end
	-- A grey item whose one use is a merchant's price: as every player knows.
	if not shift and verdict and verdict.kind == "vendor" and not (favor or quest or teaches or event or paid or worth or de or essence or raid or crate or resale)
		and ns.Guard and ns.Guard.Poor(itemID) then return end
	local d = appData() or {}
	local source = ns.PriceSource(itemID)
	local N = ns.Native
	local COLORS = N and N.COLORS or {}
	-- A profession never read may need it: nothing about selling it.
	local unread = verdict ~= nil and verdict.kind == "unread"

	-- The value beside the cheapest listing: the scan's market value, or,
	-- when the one valuation skipped a lone cheap listing of this scan as
	-- bait (Guard.lua G.Ask), the price it reads past it, so that «Prezzo
	-- 6s» never stands alone beside a verdict that counted 80s.
	local value = market
	if min and source == "scan" and not variant and not anyVariant and ns.Guard and ns.Guard.Ask then
		local ask = ns.Guard.Ask(itemID)
		if ask and ask > min and ask > (market or 0) then value = ask end
	end
	local function priceRight()
		return money(min) .. ((value and value ~= min) and ("  |cff888888" .. ns.T("valore ", "value ") .. money(value) .. "|r") or "")
	end
	-- The sales a day, with where they come from.
	local sales = min and sold and ns.SalesLine(itemID, sold) or nil

	-- ------------------------------------------------------------ the head
	local head, from
	local gearLine
	if resale then
		head, from = R.Head(resale), "resale"
	elseif verdict and verdict.kind == "gear" and de and (verdict.gain or 0) < 0.5 then
		-- Gear that is no better for you: what to do with it is the
		-- disenchant line's; the points are its context.
		gearLine = verdict
	elseif verdict then
		head, from = verdict, "verdict"
	end
	local deHead
	if de then
		local text, color, figure, fig = De.Head(de)
		deHead = { text = text, color = color, figure = figure, fig = fig }
	end
	if not head and deHead then
		head, from = deHead, "de"
		if gearLine then
			head.context = gearLine.figureText and (gearLine.text .. ": " .. gearLine.figureText) or gearLine.text
		end
	end
	if not head and essence then
		head, from = { text = essence.text, color = COLORS.green, figure = essence.gain, fig = "gain", context = essence.why }, "essence"
	end
	if not head and raid then
		head, from = { text = ns.T("Tienilo per la serata di raid", "Keep it for your raid night"), color = COLORS.grey, kind = "keep", context = raid }, "raid"
	end
	if not head and min then
		head, from = { text = ns.T("Prezzo", "Price"), color = INFO, figureText = shift and priceRight() or money(min), figureColor = COLORS.gold }, "price"
	end
	if not head and crate then head, from = { text = crate, color = COLORS.grey }, "crate" end
	if not head and favor then head, from = { text = favor.text, color = favor.done and COLORS.amber or COLORS.grey }, "favor" end
	if not head and quest then head, from = { text = quest.text, color = quest.mine and COLORS.green or COLORS.grey }, "quest" end
	if not head and paid then head, from = { text = paid, color = COLORS.grey }, "paid" end

	-- ------------------------------------------------- the context, one line
	-- What to mind first, then the head's own why, then the rest; the first
	-- one there is shows without Shift, the others under it.
	local contexts = {}
	local function add(key, text, color)
		if text and text ~= "" then contexts[#contexts + 1] = { key = key, text = N.Capital(text), color = color or INFO } end
	end
	local reset = (min or verdict or de) and plain and ns.Anomaly and ns.Anomaly.TooltipLine(itemID) or nil
	-- (A writ this character already did comes before all: it is to sell.)
	if favor and from ~= "favor" then add("favor", favor.text, favor.done and COLORS.amber or favor.good and COLORS.green or nil) end
	-- (What the character's own quests take is not to sell.)
	if quest and quest.mine and from ~= "quest" then add("quest", quest.text, COLORS.green) end
	add("reset", reset, COLORS.amber)
	-- A hotfix moved its price level this week: its usual price counts only
	-- the days since (History.lua H.LevelNote).
	local level = (min or verdict or de) and ns.History and ns.History.LevelNote and ns.History.LevelNote(itemID) or nil
	add("level", level, COLORS.amber)
	if head then
		add("head", head.context, head.contextColor)
		add("crowd", head.crowd)
		add("proof", head.proof)
	end
	-- A better piece for you that could also be disenchanted: the other way.
	if from == "verdict" and verdict.kind == "gear" and deHead then
		local f = N.Figure(deHead.figure, deHead.fig)
		add("de", f and (deHead.text .. ": " .. f) or deHead.text)
	end
	if essence and from ~= "essence" then add("essence", essence.text .. string.format(ns.T(": +%s a conversione", ": +%s a conversion"), ns.Coins(essence.gain))) end
	if raid and from ~= "raid" then add("raid", raid) end
	if paid and from ~= "paid" then add("paid", paid) end
	if crate and from ~= "crate" then add("crate", crate) end
	-- A price far from the usual one, and whether it lasts (Why.lua): beside
	-- a price alone its first line; the rest, and with advice all of it,
	-- under Shift.
	local move = min and plain and not anyVariant and (shift or from == "price") and ns.Why and ns.Why.Lines(itemID) or {}
	if from == "price" then add("move", table.remove(move, 1)) end
	if sales and from == "price" then add("sales", sales) end
	-- (Who else asks for it: under Shift where there is advice.)
	if quest and not quest.mine and from ~= "quest" and (shift or from == "price") then add("quest", quest.text) end
	local context = contexts[1]

	-- ------------------------------------------------------------- written
	if head then
		local right, rc = nil, nil
		if head.figureText then
			right, rc = head.figureText, head.figureColor or COLORS.gold
		elseif head.figure then
			right, rc = N.Figure(head.figure, head.fig)
		end
		-- Advice with no number of its own: the price and what you hold is
		-- worth (a bound copy sells nowhere; what to buy says its price; a
		-- suffix with no price has none).
		if not right and min and not state and not anyVariant and head.kind ~= "buy" then right, rc = N.PriceText(itemID, min), COLORS.gold end
		local c = head.color or COLORS.gold or { 0.85, 0.72, 0.4 }
		if right then
			rc = rc or { 1, 1, 1 }
			tooltip:AddDoubleLine(head.text, ns.Coined(right), c[1], c[2], c[3], rc[1], rc[2], rc[3])
		else
			-- No number: the verdict alone, wrapped to the tooltip's width.
			tooltip:AddLine(head.text, c[1], c[2], c[3], true)
		end
	end
	if context then
		local c = context.color
		tooltip:AddLine(context.text, c[1], c[2], c[3], true)
	end
	-- Dearer than the gold now: when it can be bought (Want.lua).
	local when = min and plain and ns.Want and ns.Want.Tip and ns.Want.Tip(itemID) or nil
	if when then tooltip:AddLine(when, INFO[1], INFO[2], INFO[3], true) end

	-- How old the prices are: under Shift, or in amber once they are old.
	local age = min and priceAge(itemID, source, d, variant) or nil
	local stale = age ~= nil and age > STALE

	if not shift then
		local more = min ~= nil or gain ~= nil or teaches or event ~= nil or worth ~= nil or de ~= nil or world ~= nil or #contexts > 1
			or (head and head.detail ~= nil) or (verdict ~= nil and from ~= "verdict")
			or (verdict ~= nil and (verdict.kind == "buy" or verdict.kind == "keep" or verdict.kind == "wait"))
		local hint = hintUses() < HINT_USES and "|cff666666" .. ns.T("Maiusc: dettagli", "Shift: details") .. "|r" or nil
		if stale and hint then
			tooltip:AddDoubleLine(hint, staleText(age), 1, 1, 1, 1, 0.76, 0.3)
		elseif stale then
			tooltip:AddLine(N.Capital(staleText(age)), 1, 0.76, 0.3)
		elseif hint and (more or not head) then
			tooltip:AddLine(hint)
		end
		return
	end

	-- ---------------------------------------------------- with Shift: all
	for k = 2, #contexts do
		local c = contexts[k].color
		tooltip:AddLine(contexts[k].text, c[1], c[2], c[3], true)
	end
	-- A verdict that was not the head (beside a merchant's offer, or gear
	-- no better for you: its points).
	if verdict and from ~= "verdict" and not gearLine then
		local c = verdict.color or COLORS.gold
		local right, rc = nil, nil
		if verdict.figureText then right, rc = verdict.figureText, verdict.figureColor elseif verdict.figure then right, rc = N.Figure(verdict.figure, verdict.fig) end
		if right then
			rc = rc or { 1, 1, 1 }
			tooltip:AddDoubleLine(verdict.text, ns.Coined(right), c[1], c[2], c[3], rc[1], rc[2], rc[3])
		else
			tooltip:AddLine(verdict.text, c[1], c[2], c[3], true)
		end
		if verdict.context then tooltip:AddLine(verdict.context, INFO[1], INFO[2], INFO[3], true) end
	end
	if head and head.detail then tooltip:AddLine(head.detail, INFO[1], INFO[2], INFO[3], true) end
	-- The options side by side: the disenchant line (its head already said
	-- what to do, the options are the rest of it).
	if de then
		if from == "de" then
			tooltip:AddLine(select(2, De.Line(de)), 0.75, 0.75, 0.75, true)
		else
			De.Tooltip(tooltip, de)
		end
	end
	if essence and from ~= "essence" then tooltip:AddLine(De.EssenceLine(itemID), 0.85, 0.72, 0.4, true) end
	if min and from ~= "price" then tooltip:AddDoubleLine(ns.T("Prezzo", "Price"), ns.Coined(priceRight()), 1, 1, 1, 1, 1, 1) end
	for _, l in ipairs(move) do tooltip:AddLine(l, INFO[1], INFO[2], INFO[3], true) end
	if anyVariant then tooltip:AddLine(ns.T("Nessun prezzo per questa variante: è il prezzo dell'oggetto, di ogni variante.", "No price for this variant: this is the item's price, any variant."), 1, 0.76, 0.3, true) end
	if sales and from ~= "price" then tooltip:AddLine(sales, INFO[1], INFO[2], INFO[3]) end
	-- Who sells it, from the scan of this house: how many, and the one
	-- holding at least half the units (the scan is part of the stamp, so a
	-- new one redraws it).
	local sellers = ns.Scan and ns.Scan.SellersText and ns.Scan.SellersText(itemID)
	if sellers then tooltip:AddLine(sellers, INFO[1], INFO[2], INFO[3]) end
	-- Your own last sales of it, from the sale invoices: what a unit
	-- brought after the cut, and when.
	local mine = ns.Auctions and ns.Auctions.LastSalesText and ns.Auctions.LastSalesText(itemID)
	if mine then tooltip:AddLine(mine, INFO[1], INFO[2], INFO[3], true) end
	if worth then tooltip:AddDoubleLine(ns.T("Ricavo", "Fetches"), ns.Coined(worth), 1, 1, 1, 1, 1, 1) end
	if gain then fitLines(tooltip, gain, changes or {}, role, effects) end
	-- Each result of a disenchant, its chance and value; the skill.
	if de then De.TooltipDetails(tooltip, de) end
	-- An item that teaches a recipe: whether the recipe is worth buying.
	if teaches then ns.RecipeItems.Tooltip(tooltip, itemID) end
	planLines(tooltip, itemID, verdict ~= nil and (verdict.kind == "sell" or unread))
	-- The player's other characters who hold it (Alts.lua).
	local others = ns.Alts and ns.Alts.Line(itemID)
	if others then tooltip:AddLine(others, INFO[1], INFO[2], INFO[3], true) end
	-- The crafters seen in chat who can make it.
	local crafters = ns.Artisans and ns.Artisans.ItemLine(itemID)
	if crafters then tooltip:AddLine(crafters, INFO[1], INFO[2], INFO[3], true) end
	-- A coming event that moves this item.
	if event then tooltip:AddLine(event, dir > 0 and 0.3 or 1, dir > 0 and 1 or 0.35, dir > 0 and 0.3 or 0.35, true) end
	-- The cheapest merchant and the best drop (at most 3 lines).
	if type(world) == "table" then
		for _, line in ipairs(world) do tooltip:AddLine(line, INFO[1], INFO[2], INFO[3], true) end
	end
	-- A merchant pays at once what the auction house would net at best (the
	-- same figures the verdict weighed). The gear's disenchant line already
	-- weighs both.
	if min and not de and not unread and plain and ns.Guard and ns.Guard.Outlet then
		local v = verdict and verdict.value or ns.Guard.Outlet(itemID, { bound = state == "bound" })
		if v and v.outlet == "merchant" and v.merchant and v.auction then
			tooltip:AddDoubleLine(ns.T("Rende di più al mercante", "A merchant pays more"), ns.Coined(money(v.merchant) .. "  |cff888888" .. ns.T("all'asta ", "at auction ") .. money(v.auction) .. ns.T(" netti", " net") .. "|r"), 1, 0.76, 0.3, 1, 1, 1)
		end
	end
	-- Where the prices come from and how old they are, last (in amber once
	-- they are old).
	if min then tooltip:AddLine((stale and "|cffffc24d" or "|cff666666") .. sourceLine(itemID, source, d, variant) .. "|r") end
end

-- While the mouse rests on an item the game draws its tooltip again
-- several times a second: the same tooltip, the same item. The block each
-- tooltip got last is kept with what it was for (the item, its link,
-- Shift, the copy: worn, bound, not to disenchant) and given again to that
-- tooltip drawing that item, until the stamp moves (ns.Stamp: the bags,
-- the gold, the mail, a search, a scan, a purchase, …) and at most
-- ns.MEMO_TTL seconds. Another item, or another tooltip, is worked out,
-- from the plan, the lists and the recipes as last kept (ns.Patiently).
--
-- The block only adds lines: the game lays the tooltip out and shows it
-- itself right after (TooltipDataHandlerMixin:InternalProcessInfo), and a
-- Show of the addon's in between would lay it out twice at every redraw.
local said = setmetatable({}, { __mode = "k" })
local REPEATABLE = { AddLine = true, AddDoubleLine = true }

-- Whether two blocks read the same.
local function sameCalls(a, b)
	if #a ~= #b then return false end
	for k, x in ipairs(a) do
		local y = b[k]
		if x[2] ~= y[2] then return false end
		for i = 1, x[2] + 2 do
			if x[i] ~= y[i] then return false end
		end
	end
	return true
end

-- How the tooltips behaved, for /ac perf: how many times one was drawn
-- again with the mouse still on the same item, and how many of those its
-- block had changed (what the eye sees as a flicker), with the last one
-- that did.
local still = { n = 0, changed = 0 }
ns.tooltipStill = still

-- The game's own comparison with what you wear (ShoppingTooltip1 and 2,
-- the only ones with a header over them): it says what changes if you
-- swap, nothing of the addon's belongs between its lines.
local function comparison(tooltip)
	return type(tooltip.CompareHeader) == "table"
end

-- A stand-in for the tooltip: every call goes on to it, and the lines are
-- noted in `calls` ({ method, count, arguments… }). A call that cannot
-- simply be made again (anything but adding a line) marks the block as one
-- not to keep.
local function recorder(tooltip, calls)
	return setmetatable({}, { __index = function(_, method)
		local v = tooltip[method]
		if type(v) ~= "function" then return v end
		return function(_, ...)
			if REPEATABLE[method] then
				calls[#calls + 1] = { method, select("#", ...), ... }
			else
				calls.other = true
			end
			return v(tooltip, ...)
		end
	end })
end

local function addLines(tooltip, itemID, link, data)
	if not (ns.db and ns.db.settings.tooltip) or not itemID or comparison(tooltip) then return end
	local state = ns.ItemState and ns.ItemState(data) or nil
	local shift = IsShiftKeyDown and IsShiftKeyDown() and true or false
	if shift then noteShift() end
	-- An item of a merchant's page (the tooltip's owner is its button): its
	-- index there, for the offer to resell it at auction.
	local owner
	if type(tooltip.GetOwner) == "function" then
		local ok, o = pcall(tooltip.GetOwner, tooltip)
		owner = ok and o or nil
	end
	local where = owner and ns.Resale and ns.Resale.TooltipIndex and ns.Resale.TooltipIndex(owner, itemID) or nil
	if not ns.Stamp then return build(tooltip, itemID, link, data, state, shift, where) end
	local De = ns.Disenchant
	local flagged = De and De.Flagged and De.Flagged(data) or false
	local key = string.format("%s|%s|%s|%s|%s|%s", tostring(itemID), link or "", shift and "1" or "0", state or "", flagged and "1" or "0", tostring(where or ""))
	local e = said[tooltip]
	local same = e ~= nil and e.key == key
	if same then still.n = still.n + 1 end
	if same and ns.Fresh(e.stamp, e.at) then
		-- (The stats of a piece seen are noted as on any showing.)
		if link and ns.LearnStats then ns.LearnStats(link) end
		for _, c in ipairs(e.calls) do tooltip[c[1]](tooltip, unpack(c, 3, c[2] + 2)) end
		return
	end
	said[tooltip] = nil
	local s, t, told = ns.Stamp(), ns.Clock(), ns.told
	local calls = {}
	ns.Patiently(build, recorder(tooltip, calls), itemID, link, data, state, shift, where)
	-- (Told as it was before something moved: not kept, its next drawing has
	-- the new one. In a fight that comes after it.)
	if not calls.other and (ns.told == told or ns.InCombat()) then said[tooltip] = { key = key, stamp = s, at = t, calls = calls } end
	if same and not sameCalls(e.calls, calls) then
		still.changed, still.item = still.changed + 1, itemID
	end
end
ns.TooltipLines = addLines

local function tooltipLink(tooltip)
	if not (tooltip and tooltip.GetItem) then return nil end
	local ok, _, link = pcall(tooltip.GetItem, tooltip)
	if ok and type(link) == "string" then return link end
	return nil
end

-- Each call's time counts for /ac perf (Perf.lua): how often, the mean,
-- the worst; two looks at the clock and three numbers added, nothing made.
local P = ns.Perf
local clock = P and P.Clock

function ns.OnLoad()
	local N = ns.Native
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
			if not (data and data.id) then return end
			local t = clock and clock()
			ns.Safe(ns.Steady, addLines, tooltip, data.id, tooltipLink(tooltip), data)
			if t then P.Add("tooltip", clock() - t) end
		end)
		if N then N.Set("tooltip", "attached") end
	elseif GameTooltip and GameTooltip.HookScript then
		ns.HookScript(GameTooltip, "OnTooltipSetItem", function(tooltip)
			local t = clock and clock()
			local _, link = tooltip:GetItem()
			local id = link and tonumber(link:match("item:(%d+)"))
			ns.Safe(ns.Steady, addLines, tooltip, id, link)
			-- (An older client's tooltip: nothing shows it again after this.)
			tooltip:Show()
			if t then P.Add("tooltip", clock() - t) end
		end)
		if N then N.Set("tooltip", "attached") end
	elseif N then
		N.Set("tooltip", "off", ns.T("manca TooltipDataProcessor e GameTooltip", "missing TooltipDataProcessor and GameTooltip"))
	end
end

-- Read-only API for other addons: AzerothCapitalAPI.GetPrice(itemID)
-- returns minBuyout, marketValue, soldPerDay (copper; nil when unknown).
-- (A starting price is no price seen on sale: nil.)
AzerothCapitalAPI = {
	version = ns.version,
	GetPrice = function(itemID)
		itemID = tonumber(itemID)
		if ns.PriceSource(itemID) == "pack" then return nil end
		return ns.GetPrice(itemID)
	end,
}
