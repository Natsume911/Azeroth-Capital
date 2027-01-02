-- Azeroth Capital — from a merchant to the auction house. Some goods a
-- merchant sells (a recipe in limited supply, a reagent) sell at the
-- auction house for more than they cost, after the house's cut and the
-- deposits expected to be lost. Inside the game's own merchant window
-- (Blizzard_UIPanels_Game's MerchantFrame, read from the client's own UI
-- source):
--
--   Labels   each item of the merchant's page worth reselling gets a short
--            label on its button, «+12s all'asta» (the profit of a unit);
--            the labels follow the pages and hide on the buyback tab.
--   Tooltip  the item's tooltip gets one line: «Rivendilo all'asta: +12s
--            netti l'uno, se ne vendono circa 8 al giorno» (and how many
--            the merchant has left, how many to buy).
--
-- The figures: the app's `resales` (per character) for the items it names
-- at that merchant; any other item by the addon's one valuation (Guard.lua
-- G.Ask: the app's price, else the last scan of this house, with its sales
-- a day). An item whose sales a day are unknown gets nothing: nothing is
-- guessed; nor does one bound when picked up (it can never be listed). Without the app, the merchants already seen (Merchant.lua,
-- ns.db.merchants) give the same list for the terminal's Today and the
-- guide's task: only what was seen under the newest client build (prices
-- change with hotfixes; a merchant seen before builds were kept is read
-- again at the next visit), at the price this character saw itself where
-- it saw that merchant (reputation discounts), else the latest seen. The
-- rules are the engine's (merchant.rs `resale_unit`, `compare_builds`,
-- `current_offers`; fixtures/parity.lua's `resale` and `offers`). The
-- world catalogue's merchants (World.lua) join them under the same build
-- rule, marked «non ancora incontrato», with the way there. Buying stays the
-- player's click.

local _, ns = ...
local R = {}
ns.Resale = R
local N = ns.Native

local function T(it, en) return ns.T(it, en) end
local function coins(c) return ns.Coins(c) end

-- What a unit costs and nets: a purchase of `stack` units at `price` costs
-- ⌈price / stack⌉ a unit; sold at `sell` it nets the price less the cut
-- (`bps`, rounded down) less the deposits expected to be lost on it
-- (`lost`). Returns buy, net, profit (net − buy).
function R.Figures(price, stack, sell, bps, lost)
	local buy = math.ceil(price / math.max(1, tonumber(stack) or 1))
	local net = ns.CraftQueue.NetOfCut(sell, bps) - (tonumber(lost) or 0)
	return buy, net, net - buy
end

-- The least a unit must earn: the bargains' (History.lua H.DEAL.profit).
local function least()
	local deal = ns.History and ns.History.DEAL
	return deal and tonumber(deal.profit) or 1
end

local function share()
	local deal = ns.History and ns.History.DEAL
	return deal and tonumber(deal.share) or 0.25
end

-- The least sold a day: the bargains' (History.lua H.DEAL.sold).
local function leastSold()
	local deal = ns.History and ns.History.DEAL
	return deal and tonumber(deal.sold) or 5
end

-- The most a merchant good is counted on to fetch at auction: ten times
-- what the merchant asks a unit (anyone can buy it there; the engine's
-- RESALE_MARKUP and `resale_ceiling`, the same rule).
R.MARKUP = 10

function R.Ceiling(sell, buy)
	buy = math.max(1, tonumber(buy) or 1)
	return math.min(tonumber(sell) or 0, buy * R.MARKUP)
end

-- The units a resale may add behind those already on sale at or under its
-- price: three days of sales less what stands ahead (the engine's
-- `within_wait`, the crafts' own wait).
R.WAIT_DAYS = 3

function R.WithinWait(sold, ahead)
	sold, ahead = tonumber(sold), tonumber(ahead) or 0
	if not sold or sold <= 0 then return 0 end
	return math.max(0, math.floor(R.WAIT_DAYS * sold) - math.max(0, ahead))
end

-- The units on sale at or under `price` (and within 5 % over it: the next
-- undercut puts them under), from the house's last scan; all its units
-- when the scan keeps no price levels for it.
local function aheadOf(itemID, price)
	local scan = ns.Scan and ns.Scan.Current and ns.Scan.Current()
	local p = scan and scan.items and scan.items[itemID]
	if type(p) ~= "table" then return 0 end
	local flat, band = p[5], price * 1.05
	if type(flat) ~= "table" or #flat < 2 then return tonumber(p[2]) or 0 end
	local n = 0
	for k = 1, #flat - 1, 2 do
		if flat[k] <= band then n = n + (tonumber(flat[k + 1]) or 0) end
	end
	return n
end

-- White or grey armor and weapons: what every merchant of its kind sells,
-- never resold (the engine's `plain_gear`).
function R.PlainGear(itemID)
	local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	if not info then return false end
	local ok, quality, classID = pcall(function()
		local q = select(3, info(itemID))
		return q, select(12, info(itemID))
	end)
	return ok and tonumber(quality) ~= nil and tonumber(quality) <= 1 and (classID == 2 or classID == 4) or false
end

local function itemName(id)
	local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
	if not name and C_Item and C_Item.GetItemInfo then name = C_Item.GetItemInfo(id) end
	return name or ("#" .. tostring(id))
end

-- A resale line is one trip to the merchant: what it buys fits in one bag,
-- 16 slots at the item's stack size (20 when the client has not said). The
-- engine's TRIP_SLOTS and `trip_units`, the same rule.
R.TRIP_SLOTS = 16

function R.TripUnits(maxStack)
	maxStack = tonumber(maxStack)
	if not maxStack or maxStack <= 0 then maxStack = 20 end
	return R.TRIP_SLOTS * math.floor(maxStack)
end

local function maxStack(itemID)
	local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	if not info then return nil end
	local ok, stack = pcall(function() return select(8, info(itemID)) end)
	return ok and tonumber(stack) or nil
end

-- The units of an item still worth buying to sell at `sold` a day: the
-- player's share, less what the character already has to sell (History.lua
-- H.ShareLeft, H.WaitingUnits).
function R.ShareLeft(itemID, sold)
	local cap, H = math.floor(sold * share()), ns.History
	if not (H and H.ShareLeft) then return math.max(1, cap) end
	return H.ShareLeft(cap, H.WaitingUnits()(itemID))
end

-- An item bought at `price` for `stack` units (`available` left, nil when
-- unlimited), by the one valuation at this house: { i, buy, sell, net,
-- profit, sold, n, lim }, sold at the bargains' price never above R.MARKUP
-- times the merchant's (R.Ceiling). n: the player's share of a day's
-- sales, as a bargain's, less what waits to be sold (R.ShareLeft), no more
-- than one trip carries (R.TripUnits), sells within three days behind the units on sale at its price
-- (R.WithinWait) nor the merchant has. nil when the price, or the sales a
-- day, are unknown, under the bargains' least sold a day, for white or
-- grey gear (R.PlainGear) or gear sold in versions (H.Versions), or when
-- none would sell in time.
function R.Value(itemID, price, stack, available)
	local G = ns.Guard
	price, available = tonumber(price), tonumber(available)
	if not (G and ns.CraftQueue and itemID and price and price > 0) or available == 0 then return nil end
	-- Bound when picked up: it can never be listed, whatever a price says.
	if ns.Bound and ns.Bound(itemID) then return nil end
	if R.PlainGear(itemID) then return nil end
	-- Gear the house sells in versions ("of the …"): the merchant's plain
	-- copy has no price of its own there.
	if ns.History and ns.History.Versions and ns.History.Versions(itemID) then return nil end
	if available and available < 0 then available = nil end
	local ask, _, sold = G.Ask(itemID)
	sold = tonumber(sold)
	if not (ask and ask > 0 and sold and sold > 0 and sold >= leastSold()) then return nil end
	ask = R.Ceiling(ask, math.ceil(price / math.max(1, tonumber(stack) or 1)))
	local cut = G.Cut()
	local bps = math.floor(cut * 10000 + 0.5)
	-- (Read on its own: `a and f()` would keep only f's first value.)
	local lost = G.ExpectedDepositLoss(G.VendorPrice(itemID), 1, G.SellThrough(sold), cut > 0.05)
	local buy, net, profit = R.Figures(price, stack, ask, bps, lost)
	local n = R.ShareLeft(itemID, sold)
	n = math.min(n, R.TripUnits(maxStack(itemID)), R.WithinWait(sold, aheadOf(itemID, ask)))
	if n <= 0 then return nil end
	if available then n = math.min(n, available) end
	return { i = itemID, buy = buy, sell = ask, net = net, profit = profit, sold = sold, n = n, lim = available }
end

-- ---------------------------------------------------- the app's list

local function positive(v)
	v = tonumber(v)
	return v ~= nil and v > 0 and v < 1e15
end

-- Where a merchant stands: the catalogue's place, or where the player
-- opened its window.
local function placeOf(r)
	if r.place then return r.place end
	local places = ns.db and ns.db.places
	return type(places) == "table" and places["npc:" .. tostring(r.npc)] or nil
end

local function fromApp(l)
	local buy, net = tonumber(l.buy), tonumber(l.net)
	local o = { i = l.i, name = ns.Plain(l.name or itemName(l.i)), buy = buy, sell = tonumber(l.sell), net = net, profit = net - buy,
		n = tonumber(l.n), lim = tonumber(l.lim), npc = tonumber(l.npc), m = type(l.m) == "string" and ns.Plain(l.m) or nil,
		sold = select(3, ns.GetPrice(l.i)), lot = positive(l.lot) and tonumber(l.lot) or nil, per = math.max(1, tonumber(l.per) or 1), app = true }
	-- (One the player has met is said by its name alone.)
	local met = o.npc and ns.db and type(ns.db.merchants) == "table" and ns.db.merchants[o.npc] ~= nil
	o.cat = l.cat == true and not met or nil
	o.place = placeOf(o)
	if not o.place and ns.World and ns.World.Place and tonumber(l.x) and tonumber(l.y) then o.place = ns.World.Place(o.m, l.map, l.x * 10, l.y * 10, "merchant") end
	return o
end

-- The units of each item this character bought from a merchant to resell
-- since the app's lists were made (Errands.lua E.BoughtHere): what is left
-- of a line is less them.
local function boughtSince()
	local out, basis, guid = {}, ns.AppBasis(ns.AppData()) or 0, UnitGUID and UnitGUID("player")
	for _, e in ipairs(ns.Queue and ns.Queue.Log().log or {}) do
		if type(e) == "table" and e.rs and (tonumber(e.at) or 0) > basis and (not e.c or not guid or e.c == guid) then out[e.i] = (out[e.i] or 0) + (tonumber(e.n) or 0) end
	end
	return out
end

-- The app's resales for this character: { i, name, n, buy, sell, net, npc,
-- m, cat, place, lim, lot, per } (never in an auction house list).
function R.AppLines()
	local out = {}
	if not ns.AppData() then return out end
	local list = ns.Lists().resales
	local got = ns.Memo("resale:bought", boughtSince)
	for _, l in ipairs(type(list) == "table" and list or {}) do
		if type(l) == "table" and tonumber(l.i) and positive(l.buy) and tonumber(l.net) and positive(l.n) and not ns.Bound(tonumber(l.i)) then
			local o = fromApp(l)
			o.n = o.n - (got[o.i] or 0)
			if o.n > 0 then out[#out + 1] = o end
		end
	end
	return out
end

-- The app's line for an item at merchant `npc` (any merchant when the
-- line or the merchant does not say).
function R.AppLine(itemID, npc)
	for _, o in ipairs(R.AppLines()) do
		if o.i == itemID and (not npc or not o.npc or o.npc == npc) then return o end
	end
	return nil
end

-- ------------------------------------------- the merchants already seen

-- The order of two client builds ("1.60.1.71309"): -1, 0 or 1, number by
-- number; a build that goes on past the other's numbers is the newer
-- ("1.60.1.71309" after the version "1.60.1"); a part that is not a
-- number counts 0 (merchant.rs `compare_builds`).
function R.CompareBuilds(a, b)
	local function parts(v)
		local out = {}
		v = tostring(v or ""):match("^%s*(.-)%s*$")
		for part in (v .. "."):gmatch("([^.]*)%.") do
			local n = tonumber(part:match("^%s*(%d+)%s*$"))
			out[#out + 1] = n or 0
		end
		return out
	end
	local x, y = parts(a), parts(b)
	for k = 1, math.min(#x, #y) do
		if x[k] ~= y[k] then return x[k] < y[k] and -1 or 1 end
	end
	if #x == #y then return 0 end
	return #x < #y and -1 or 1
end

local function known(b)
	return type(b) == "string" and b:match("%S") ~= nil
end

-- The newer of two builds (either may be nil).
function R.Newer(a, b)
	if not known(a) then return known(b) and b or nil end
	if not known(b) then return a end
	return R.CompareBuilds(a, b) >= 0 and a or b
end

-- Whether an offer seen under `b` holds when `newest` is the newest build
-- seen: not an older one; an unknown build is older than any known one.
-- The game's version of a build: its first three numbers ("1.60.1" of
-- "1.60.1.71309"); hotfix builds change only the last one.
local function version(b)
	local parts = {}
	for part in (tostring(b) .. "."):gmatch("([^.]*)%.") do
		if #parts == 3 then break end
		parts[#parts + 1] = tonumber(part:match("^%s*(%d+)%s*$")) or 0
	end
	return table.concat(parts, ".")
end

-- An offer holds when seen under the newest build or under the same game
-- version (hotfixes come every day or two and rarely touch a merchant; a
-- newer sighting of the same merchant's item replaces it in R.Current).
function R.Holds(b, newest)
	if not known(newest) then return true end
	if not known(b) then return false end
	return R.CompareBuilds(b, newest) >= 0 or version(b) == version(newest)
end

-- The offers in use among `rows` ({ npc, i, p, at, b, by }): those seen
-- under the newest build (`client`'s and the rows' own), one for each
-- merchant and item, for the character `me` the price it saw itself,
-- else the latest seen (merchant.rs `current_offers`). Keyed "npc:item".
-- `pause`, when given, is called now and then (R.Warm).
function R.Current(rows, client, me, pause)
	local newest = known(client) and client or nil
	for _, r in ipairs(rows) do newest = R.Newer(newest, r.b) end
	local best = {}
	local function mine(r) return me ~= nil and r.by == me end
	-- A newer build's sighting first (a hotfix may have changed the price);
	-- within one build, the character's own, then the latest.
	local function newer(x, y)
		if known(x.b) and known(y.b) then return R.CompareBuilds(x.b, y.b) end
		if known(x.b) then return 1 end
		if known(y.b) then return -1 end
		return 0
	end
	for k, r in ipairs(rows) do
		if pause and k % 64 == 0 then pause() end
		if R.Holds(r.b, newest) then
			local key = tostring(r.npc) .. ":" .. tostring(r.i)
			local b = best[key]
			local cmp = b and newer(r, b) or 1
			if cmp > 0 or (cmp == 0 and ((mine(r) and not mine(b)) or (mine(r) == mine(b) and (tonumber(r.at) or 0) > (tonumber(b.at) or 0)))) then best[key] = r end
		end
	end
	return best
end

-- Every gold price the merchants seen hold, as rows: the latest visit's
-- (with its stack, supply left and faction) and the other characters'
-- own prices at that merchant.
local function offerRows(merchants)
	local rows = {}
	for npc, m in pairs(merchants) do
		if type(m) == "table" and type(m.items) == "table" then
			local name = type(m.name) == "string" and ns.Plain(m.name) or nil
			local entries = {}
			for _, e in ipairs(m.items) do
				if type(e) == "table" and e.i and tonumber(e.p) and not e.f then
					entries[e.i] = e
					rows[#rows + 1] = { npc = tonumber(npc), i = e.i, p = tonumber(e.p), n = e.n, a = e.a, at = m.at, b = m.b, by = m.c, f = m.faction, m = name }
				end
			end
			for g, o in pairs(type(m.own) == "table" and m.own or {}) do
				if type(o) == "table" and type(o.p) == "table" then
					for i, p in pairs(o.p) do
						local e = entries[i]
						if e and tonumber(p) then
							rows[#rows + 1] = { npc = tonumber(npc), i = i, p = tonumber(p), n = e.n, a = e.a, at = o.at, b = o.b, by = g, f = o.f or m.faction, m = name }
						end
					end
				end
			end
		end
	end
	return rows
end

local function sameFaction(faction)
	local mine = UnitFactionGroup and UnitFactionGroup("player")
	return type(faction) ~= "string" or not mine or faction == mine
end

-- The offers of the world catalogue's merchants (World.lua), loaded for
-- it when there are prices to weigh them with: only those seen under the
-- newest build this character knows (its client's, its own visits'),
-- never one of a merchant it saw itself (its own prices win).
local function catalogueOffers(rows, client, scan, d, pause)
	local W = ns.World
	if not (W and W.Offers) or not (scan or d) then return {} end
	if not W.Loaded() and not W.Ensure() then return {} end
	local newest = known(client) and client or nil
	for _, r in ipairs(rows) do newest = R.Newer(newest, r.b) end
	local out = {}
	for k, r in ipairs(W.Offers(pause)) do
		if pause and k % 64 == 0 then pause() end
		if R.Holds(r.b, newest) then out[#out + 1] = r end
	end
	return out
end

-- The goods of the merchants this character's faction has seen, worth
-- reselling here, and those of the world catalogue's merchants of its
-- side (marked `cat`, «non ancora incontrato»): the best merchant for each item,
-- the most profit first. Thousands of goods weighed: worked out ahead over
-- the frames (R.Warm, `pause`), kept for each house until the merchants or
-- its scan change. The same goods cost the same at dozens of
-- merchants: the nearest of them (nearest()), never one of the catalogue
-- in a zone out of reach of the character's level (World.lua W.Reachable).
local own = {}

-- Each line's merchant (npc, m, cat, place, way: the minutes there, nil
-- when not known) from those that sell it at its price (`from`): the one on
-- the map the player is on, then the fewest minutes away, then one the
-- player has seen.
local function nearest(kept)
	local W = ns.World
	local here = W and W.Here and W.Here() or nil
	if kept.here == tostring(here) then return kept.list end
	kept.here = tostring(here)
	local ways = {}
	local function wayTo(place)
		local map = type(place) == "table" and tonumber(place.map)
		if not map then return nil end
		if ways[map] == nil then ways[map] = map == here and -1 or W and W.WayTo and W.WayTo(map) or false end
		return ways[map] or nil
	end
	for _, o in ipairs(kept.list) do
		local best, way, place
		for _, r in ipairs(o.from) do
			local p = placeOf(r)
			local w = wayTo(p)
			local a, b = w or 60, way or 60
			if not best or a < b or (a == b and ((best.cat and not r.cat) or ((best.cat and true or false) == (r.cat and true or false) and (r.npc or 0) < (best.npc or 0)))) then best, way, place = r, w, p end
		end
		o.npc, o.m, o.cat, o.place, o.way = best.npc, best.m, best.cat, place, way and math.max(0, way)
		-- (`lot`: what this merchant asks for one purchase of it, of `per`.)
		o.lot, o.per = tonumber(best.p), math.max(1, tonumber(best.n) or 1)
	end
	return kept.list
end

local function ownKey(merchants, scan, d, me)
	return table.concat({ tostring(merchants), tostring(ns.MerchantStamp and ns.MerchantStamp()), tostring(scan and scan.at), tostring(ns.Scan and ns.Scan.Market()),
		tostring(ns.History and ns.History.Hours()), tostring(d and d.generated), tostring(UnitFactionGroup and UnitFactionGroup("player")), tostring(me),
		tostring(ns.World and ns.World.Loaded()), tostring(UnitLevel and UnitLevel("player")),
		-- (A merchant of the other faction's land counts while standing there.)
		tostring(ns.World and ns.World.Abroad and ns.World.Abroad()) }, "|")
end
function R.OwnLines(pause)
	local merchants = ns.db and ns.db.merchants
	if type(merchants) ~= "table" then return {} end
	local scan = ns.Scan and ns.Scan.Current and ns.Scan.Current()
	local d = ns.AppData()
	local me = UnitGUID and UnitGUID("player")
	-- (The catalogue, loaded when there are prices to weigh its goods with,
	-- is part of the key: loaded before it, or all is worked out twice.)
	if (scan or d) and ns.World and ns.World.Ensure then ns.World.Ensure() end
	local key = ownKey(merchants, scan, d, me)
	local house = tostring(ns.Scan and ns.Scan.Market())
	local kept = own[house]
	if kept and kept.key == key then return nearest(kept) end
	local best, reach = {}, {}
	-- (A merchant the player has seen is within reach: they were there.)
	local function reachable(r)
		local map = r.cat and type(r.place) == "table" and r.place.map
		if not map then return true end
		if reach[map] == nil then reach[map] = not (ns.World and ns.World.Reachable) or ns.World.Reachable(map) end
		return reach[map]
	end
	local client = ns.ClientBuild and ns.ClientBuild()
	local rows = offerRows(merchants)
	local offers = R.Current(rows, client, me, pause)
	for n, r in ipairs(catalogueOffers(rows, client, scan, d, pause)) do
		if pause and n % 64 == 0 then pause() end
		local k = "cat:" .. tostring(r.npc) .. ":" .. tostring(r.i)
		if not offers[k] then offers[k] = r end
	end
	-- (Seconds of frames: what the crafts and the path keep of the bags,
	-- asked for each of the goods, is not worked out again at every one.)
	local seen, from = 0, ns.Clock()
	local worth
	local function weigh(r) worth = R.Value(r.i, r.p, r.n, r.a) end
	for _, r in pairs(offers) do
		seen = seen + 1
		if pause and seen % 8 == 0 then pause() end
		if sameFaction(r.f) and reachable(r) then
			worth = nil
			if pause then ns.Holding(from, weigh, r) else weigh(r) end
			local o, b = worth, best[r.i]
			if o and o.profit >= least() then
				if not b or o.profit > b.profit or (o.profit == b.profit and o.n > b.n) then
					o.from = { r }
					best[r.i] = o
				elseif o.profit == b.profit and o.n == b.n then
					b.from[#b.from + 1] = r
				end
			end
		end
	end
	local list = {}
	for _, o in pairs(best) do
		o.name = ns.Plain(itemName(o.i))
		list[#list + 1] = o
	end
	table.sort(list, function(a, b)
		local x, y = a.profit * a.n, b.profit * b.n
		if x ~= y then return x > y end
		return a.i < b.i
	end)
	local done = { key = key, list = list }
	-- (What changed while the work waited is worked out again when asked.)
	if not pause or key == ownKey(merchants, scan, d, me) then own[house] = done end
	nearest(done)
	return list
end

-- The goods worth reselling worked out before anyone asks: at login and
-- after a scan, a little a frame (Session.lua, Scan.lua).
function R.Warm(pause)
	if not ns.AppData() then R.OwnLines(pause) end
end

-- The app's lines whose merchant is in a zone this character is sent to
-- (its level, its faction: World.lua W.Reachable; the list may be of
-- another character's, or of a few levels ago), with the minutes there.
-- One the player has met is.
local function inReach(lines)
	local W = ns.World
	if not (W and W.Reachable) then return lines end
	if #lines > 0 and W.Ensure then W.Ensure() end
	local out, zones = {}, {}
	for _, o in ipairs(lines) do
		local map = type(o.place) == "table" and tonumber(o.place.map)
		local z = map and zones[map]
		if map and not z then
			z = { open = W.Reachable(map), way = W.WayTo and W.WayTo(map) or nil }
			zones[map] = z
		end
		if not z or z.open or not o.cat then
			o.way = z and z.way or nil
			out[#out + 1] = o
		end
	end
	return out
end

-- The deposit a unit of these goods asks: the longest auction's, the largest.
local function depositOf(item)
	local G = ns.Guard
	return (G.VendorPrice(item) or 0) * G.DepositRates(G.Cut() > 0.05)[3]
end

-- How many purchases of `per` units at `lot` copper the gold pays for, with
-- the deposits that put them up for sale.
function R.Pays(item, lot, per, money)
	return math.max(0, math.floor((tonumber(money) or 0) / (lot + math.max(1, tonumber(per) or 1) * depositOf(item))))
end

-- Goods a merchant has again in a while, `most` of them, `per` at a time for
-- `lot`: their value (R.Value), how many the gold in the bags pays for and
-- what those earn. Nil when that is nothing, too little to say
-- (Home.lua H.LeastGold), or an item the player wants to hear no more of.
function R.Back(item, lot, per, most)
	if ns.Never and ns.Never.Is(item) then return nil end
	local v = R.Value(item, lot, per, most)
	if not v then return nil end
	local money = GetMoney and tonumber((GetMoney())) or 0
	local waits = C_Item and C_Item.GetItemCount and tonumber((C_Item.GetItemCount(item))) or 0
	per = math.max(1, tonumber(per) or 1)
	local n = math.min(v.n, R.Pays(item, lot, per, money - waits * depositOf(item)) * per)
	local gain = n * (tonumber(v.profit) or 0)
	if n <= 0 or gain < ns.Home.LeastGold(money) then return nil end
	return v, n, gain
end

-- The line with as many units as this character's gold pays for, by whole
-- purchases (`most`: as many as the house takes), with the deposit that puts
-- them up for sale; as it is when the gold pays for all of them, or for none
-- yet (`short`, with what all of them ask, `asks`), or when the merchant's
-- price for a purchase is not known. `aside`: the gold kept for the deposits
-- of those bought already.
local function paidBy(o, money, aside)
	local lot, n = tonumber(o.lot), math.max(1, tonumber(o.n) or 1)
	if not (lot and lot > 0) then return o end
	local per, deposit = math.max(1, tonumber(o.per) or 1), depositOf(o.i)
	local all = math.ceil(n / per)
	local pays = R.Pays(o.i, lot, per, money - aside)
	if pays >= all then return o end
	local cut = {}
	for k, v in pairs(o) do cut[k] = v end
	cut.most, cut.short, cut.asks = n, pays <= 0 or nil, math.ceil(all * lot + n * deposit + aside)
	if pays > 0 then cut.n = math.min(n, pays * per) end
	return cut
end

-- A line with `n` units instead of its own.
local function withUnits(o, n)
	local cut = {}
	for k, v in pairs(o) do cut[k] = v end
	cut.n = n
	return cut
end

-- What to buy from a merchant and resell at auction: the app's list, or
-- without it the addon's own; at most `limit` (20), the best first, as many
-- of each as the gold in the bags pays for. The addon's own are worked out
-- once a scan: what the character has of them to sell by now (bought since,
-- in the bags or up for sale) is taken off its share here (R.ShareLeft).
function R.List(limit)
	local app, H = ns.AppData() ~= nil, ns.History
	local list = app and inReach(R.AppLines()) or R.OwnLines()
	list = ns.Never and ns.Never.Without(list) or list
	local out, money = {}, (GetMoney and tonumber(GetMoney())) or 0
	local waiting = not app and #list > 0 and H and H.WaitingUnits and H.WaitingUnits() or nil
	-- (Those in the bags wait to be put up for sale: their deposits first.)
	local aside = 0
	for _, o in ipairs(list) do aside = aside + (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(o.i) or 0) * depositOf(o.i) end
	for _, o in ipairs(list) do
		if #out >= (limit or 20) then break end
		local left = waiting and tonumber(o.sold) and math.min(o.n, H.ShareLeft(math.floor(o.sold * share()), waiting(o.i))) or o.n
		if left and left < o.n then o = left > 0 and withUnits(o, left) or nil end
		if o then out[#out + 1] = paidBy(o, money, aside) end
	end
	return out
end

-- Whether an item is one of the goods worth buying from a merchant to
-- resell, however many are left to buy. `index`: its place at the open
-- merchant.
function R.Asks(itemID, index)
	if ns.AppData() then
		local list = ns.Lists().resales
		for _, l in ipairs(type(list) == "table" and list or {}) do
			if type(l) == "table" and tonumber(l.i) == itemID then return true end
		end
		-- (With the app every merchant's goods are not worked out ahead,
		-- R.Warm: this one alone, not all of them at a purchase.)
		return R.At(index) ~= nil
	end
	for _, o in ipairs(R.OwnLines()) do if o.i == itemID then return true end end
	return false
end

-- ------------------------------------------------ the merchant window

local function npcID()
	local guid = UnitGUID and UnitGUID("npc")
	if type(guid) ~= "string" or ns.Secret(guid) then return nil end
	local kind, _, _, _, _, id = strsplit("-", guid)
	if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
	return tonumber(id)
end

-- The item at `index` of the open merchant, when reselling it at auction
-- earns at least the bargains' least: the app's figures for it at this
-- merchant, else the one valuation. Gold prices only; nil otherwise.
function R.At(index)
	if not (index and GetMerchantItemID and C_MerchantFrame and C_MerchantFrame.GetItemInfo) then return nil end
	local id = GetMerchantItemID(index)
	local info = C_MerchantFrame.GetItemInfo(index)
	if not (id and type(info) == "table") then return nil end
	-- (Never this one, the player's choice: no label, nor a word of it.)
	if ns.Never and ns.Never.Is(id) then return nil end
	local price = tonumber(info.price) or 0
	if price <= 0 or info.hasExtendedCost then return nil end
	local avail = tonumber(info.numAvailable)
	if avail == 0 then return nil end
	if avail and avail < 0 then avail = nil end
	local o = R.AppLine(id, npcID())
	if o then
		-- What the merchant has left, as the window says it now.
		if avail then o.lim, o.n = avail, math.min(o.n or avail, avail) end
	else
		o = R.Value(id, price, info.stackCount, avail)
	end
	if not (o and o.profit and o.profit >= least()) then return nil end
	return o
end

local GREEN = N.HEX and N.HEX.green or "|cff66db80"

local function onMerchantTab()
	local f = MerchantFrame
	if type(f) ~= "table" or not (f.IsShown and f:IsShown()) then return false end
	return f.selectedTab == nil or f.selectedTab == 1
end

-- «+12s all'asta».
function R.Label(o)
	return GREEN .. string.format(T("+%s all'asta", "+%s at auction"), coins(o.profit)) .. "|r"
end

local function soldText(sold)
	if sold >= 1 then return tostring(math.floor(sold + 0.5)) end
	return string.format("%.1f", sold)
end

-- «Rivendilo all'asta: +12s netti l'uno, se ne vendono circa 8 al giorno,
-- ne ha ancora 3 · compra 3».
function R.Line(o)
	local text = string.format(T("Rivendilo all'asta: +%s netti l'uno", "Resell it at auction: +%s net each"), coins(o.profit))
	local sold = tonumber(o.sold)
	if sold and sold > 0 then text = text .. string.format(T(", se ne vendono circa %s al giorno", ", about %s sell a day"), soldText(sold)) end
	if tonumber(o.lim) then text = text .. string.format(T(", ne ha ancora %d", ", %d left"), o.lim) end
	if positive(o.n) then text = text .. string.format(T(" · compra %d", " · buy %d"), o.n) end
	return text
end

-- The same offer in the item's tooltip head (Market.lua): what to do
-- («Compra 2, rivendili all'asta»), the profit of a unit, and its sales
-- with what the merchant has left in a few words; the whole line (R.Line)
-- under Shift.
function R.Head(o)
	local n = positive(o.n) and math.floor(o.n) or nil
	local text = (n and n > 1) and string.format(T("Compra %d, rivendili all'asta", "Buy %d, resell them at auction"), n)
		or (n and T("Compra 1, rivendilo all'asta", "Buy 1, resell it at auction")) or T("Compralo e rivendilo all'asta", "Buy it and resell it at auction")
	local parts = {}
	local sold = tonumber(o.sold)
	if sold and sold > 0 then parts[#parts + 1] = string.format(T("se ne vendono circa %s al giorno", "about %s sell a day"), soldText(sold)) end
	if tonumber(o.lim) then parts[#parts + 1] = string.format(T("ne ha ancora %d", "%d left"), o.lim) end
	local colors = N.COLORS or {}
	return { text = text, color = colors.green, kind = "resale",
		figureText = string.format(T("+%s l'uno", "+%s each"), coins(o.profit)), figureColor = colors.green,
		context = #parts > 0 and N.Capital(table.concat(parts, ", ")) or nil, detail = R.Line(o) }
end

-- The merchant's item under the tooltip: its index when the tooltip is the
-- one of an item of the merchant's page (its owner is the item's button,
-- whose id is the item's index, as the game's MerchantItemButton has it),
-- on the merchant's own tab. nil anywhere else (the same item in the bags).
function R.TooltipIndex(owner, itemID)
	if type(owner) ~= "table" or not onMerchantTab() then return nil end
	local slots = tonumber(MERCHANT_ITEMS_PER_PAGE) or 10
	for i = 1, slots do
		if _G["MerchantItem" .. i .. "ItemButton"] == owner then
			local index = type(owner.GetID) == "function" and tonumber(owner:GetID()) or nil
			if index and GetMerchantItemID and GetMerchantItemID(index) == itemID then return index end
			return nil
		end
	end
	return nil
end

-- Who sells it: «Mercante (demo)», or «Corina Steele (Foresta di Elwynn,
-- non ancora incontrato)» for a merchant of the world catalogue the player has not
-- met yet (its price is the catalogue's); nil when the line does not say.
function R.Who(o)
	if not o.m then return nil end
	if o.cat then
		local zone = type(o.place) == "table" and o.place.z
		return o.m .. " (" .. (zone and zone .. ", " or "") .. T("non ancora incontrato", "you have not met them yet") .. ")"
	end
	return o.m
end

-- The guide's task: «Compra 5 Formula: … da Mercante (demo) e rivendili
-- all'asta».
-- `short`: in the bar's fewer words, «Compra 5 Formula: … da Mercante».
function R.TaskText(o, short)
	local n = tonumber(o.n) or 1
	local name = ns.Plain(o.name or itemName(o.i))
	if short then return string.format(T("Compra %d %s da %s", "Buy %d %s from %s"), n, name, o.m or T("un mercante", "a merchant")) end
	local who = R.Who(o)
	if who then
		if n == 1 then return string.format(T("Compra 1 %s da %s e rivendilo all'asta", "Buy 1 %s from %s and resell it at auction"), name, who) end
		return string.format(T("Compra %d %s da %s e rivendili all'asta", "Buy %d %s from %s and resell them at auction"), n, name, who)
	end
	if n == 1 then return string.format(T("Compra 1 %s da un mercante e rivendilo all'asta", "Buy 1 %s from a merchant and resell it at auction"), name) end
	return string.format(T("Compra %d %s da un mercante e rivendili all'asta", "Buy %d %s from a merchant and resell them at auction"), n, name)
end

-- What the addon adds to a game frame is kept beside it, never in it.
local labels = setmetatable({}, { __mode = "k" })

function R.Added(button)
	return labels[button]
end


-- Labels on the items of the merchant's page (none on the buyback tab or
-- with the window closed). Returns how many are shown.
function R.Paint()
	local per = tonumber(MERCHANT_ITEMS_PER_PAGE) or 10
	local slots = math.max(per, tonumber(BUYBACK_ITEMS_PER_PAGE) or 12)
	local on = onMerchantTab()
	local page = on and math.max(1, tonumber(MerchantFrame.page) or 1) or 1
	local total = on and GetMerchantNumItems and (GetMerchantNumItems() or 0) or 0
	local shown = 0
	for i = 1, slots do
		local button = _G["MerchantItem" .. i .. "ItemButton"]
		if type(button) == "table" then
			local index = (page - 1) * per + i
			local o = on and i <= per and index <= total and R.At(index) or nil
			local label = labels[button]
			if o and not label and type(button.CreateFontString) == "function" then
				label = button:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
				-- At the bottom right of the item's slot, beside its price.
				label:SetPoint("BOTTOMRIGHT", _G["MerchantItem" .. i] or button, "BOTTOMRIGHT", 0, -1)
				label:SetJustifyH("RIGHT")
				labels[button] = label
			end
			if label then
				if o then
					label:SetText(R.Label(o))
					label:Show()
					shown = shown + 1
				else
					label:Hide()
				end
			end
		end
	end
	R.shown = shown
	return shown
end

function R.HideLabels()
	for _, label in pairs(labels) do label:Hide() end
	R.shown = 0
end

-- The game's tooltip of a merchant's item (GameTooltip:SetMerchantItem):
-- one line when reselling it pays.
-- With the addon's block in item tooltips on, the block says it (its head,
-- R.Head); off, this one line.
function R.OnMerchantTooltip(tooltip, index)
	if type(MerchantFrame) == "table" and MerchantFrame.selectedTab and MerchantFrame.selectedTab ~= 1 then return end
	if ns.db and ns.db.settings and ns.db.settings.tooltip and ns.TooltipLines then return end
	local o = R.At(index)
	if not o then return end
	local c = N.COLORS and N.COLORS.green or { 0.4, 0.86, 0.5 }
	tooltip:AddLine(R.Line(o), c[1], c[2], c[3], true)
	tooltip:Show()
end

-- ---------------------------------------------------------------- attach

-- Off when this client lacks what they read (said in /ac selftest).
local WAIT = { "si aggancia quando apri un mercante", "attaches when a merchant opens" }
N.Define("merchant:labels", { "Mercante: guadagno all'asta sulla merce", "Merchant: auction profit on the goods" }, WAIT)
N.Define("merchant:tooltip", { "Mercante: una riga nel tooltip della merce", "Merchant: one line in the goods' tooltip" }, WAIT)

local API = { { "GetMerchantNumItems", "function" }, { "GetMerchantItemID", "function" }, { "C_MerchantFrame.GetItemInfo", "function" } }

function R.Attach()
	N.Try("merchant:labels", function()
		local missing = N.Missing(API) or N.Missing({ { "MerchantFrame", "table" }, { "MerchantFrame_Update", "function" }, { "MerchantItem1ItemButton", "table" } })
		if missing then return false, missing end
		return N.Hook(_G, "MerchantFrame_Update", R.Paint)
	end)
	N.Try("merchant:tooltip", function()
		local missing = N.Missing(API) or N.Missing({ { "GameTooltip.SetMerchantItem", "function" } })
		if missing then return false, missing end
		return N.Hook(GameTooltip, "SetMerchantItem", R.OnMerchantTooltip)
	end)
end

local function on(key) return N.by[key] and N.by[key].state == "attached" end

ns.On("PLAYER_LOGIN", function() R.Attach() end)
ns.On("MERCHANT_SHOW", function()
	R.Attach()
	if on("merchant:labels") then ns.Safe(R.Paint) end
end)
ns.On("MERCHANT_CLOSED", function() R.HideLabels() end)
