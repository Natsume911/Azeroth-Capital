-- Azeroth Capital — the auction house's lists and the quiet check of your
-- auctions (logic: the game's own window shows them, NativeAuction.lua).
--
--   buy    : the plan's complete sets, the path's shopping, the bargains
--            and the trades to carry, each within the price ceiling the app
--            (or the addon's own scans) worked out and the gold the plan's
--            reserve leaves: the list over the game's search;
--   post   : goods in the bags to sell, within the plan's price band: the
--            green corners, the key and the seller's guard;
--   check  : your own auctions, searched when the game's Auctions tab
--            opens, one search an item however many auctions of it, so
--            that its labels say what is undercut.
--
-- It also keeps the ledger of purchases, whichever window made them, and
-- reads the search results the client holds. Searching is a normal query;
-- nothing here buys, posts or cancels: the game's buttons do, each on the
-- player's own click.

local _, ns = ...
local Q = {}
ns.Queue = Q

-- Your auctions being checked: one line each, searched from Q.index on.
-- Q.mode is "cancel" once the Auctions tab has built that list.
Q.mode = nil
Q.entries = {}
Q.index = 1
Q.scanAll = false   -- checking every auction in a row

-- Auction durations of this client: 1 = short, 2 = medium, 3 = long.
Q.DURATIONS = { { id = 1, hours = 2 }, { id = 2, hours = 8 }, { id = 3, hours = 24 } }

function Q.Current()
	return Q.entries[Q.index]
end

-- The house of the exported data ("eu/normal/alliance") must be the one
-- the player is standing at: prices differ between houses.
local function slug(s)
	return type(s) == "string" and s:lower():gsub("[^%w]", "") or nil
end

-- The exported market is eu/normal/alliance: the region and ruleset must be
-- the character's too, or the prices are of another economy.
function Q.OtherEconomy()
	local d = ns.AppData()
	local c = ns.Char()
	if not (d and c and type(d.market) == "string") then return nil end
	local region, ruleset = d.market:match("^([^/]+)/([^/]+)/")
	-- The app already gave this character lists: it trades here.
	local guid = UnitGUID and UnitGUID("player")
	if type(d.chars) == "table" and guid and d.chars[guid] then return nil end
	local mine = tostring(c.region or region) .. "/" .. tostring(c.ruleset or ruleset)
	if region and c.region and slug(region) ~= slug(c.region) then return region .. "/" .. ruleset, mine end
	if ruleset and c.ruleset and c.ruleset ~= "auto" and slug(ruleset) ~= slug(c.ruleset) then return region .. "/" .. ruleset, mine end
	return nil
end

function Q.HouseMatches()
	local d = ns.AppData()
	if not d or type(d.market) ~= "string" then return false, nil, nil end
	if Q.OtherEconomy() then return false, d.market, nil end
	local exported = d.market:match("(%a+)$")
	local here
	if ns.CurrentHouse and ns.CurrentHouse() == "neutral" then
		here = "neutral"
	else
		here = ((UnitFactionGroup and UnitFactionGroup("player")) or ""):lower()
	end
	return exported == here, exported, here
end

local function houseName(h)
	if h == "neutral" then return ns.T("Blackwater (neutrale)", "Blackwater (neutral)") end
	if h == "alliance" then return ns.T("Alleanza", "Alliance") end
	if h == "horde" then return ns.T("Orda", "Horde") end
	return tostring(h)
end
Q.HouseName = houseName

-- ------------------------------------------------------------- building

-- What was bought that the app's list does not know about yet. The app
-- exports `basis`, the newest save of this addon it had imported: every
-- purchase up to then is already in its list (bags, bank, mail, or
-- purchases still on their way). Purchases after it are subtracted here,
-- across visits and reloads. They arrive by mail, so the bags alone
-- cannot tell.
local LOG_MAX, LOG_DAYS = 500, 30

function Q.Log()
	local db = ns.db
	db.purchases = db.purchases or {}
	local p = db.purchases
	if type(p.log) ~= "table" then
		-- Ledger of version 1 (totals per list): kept as one purchase now,
		-- until the app has seen it.
		p.log = {}
		local at = ns.Now()
		for i, n in pairs(type(p.bought) == "table" and p.bought or {}) do
			if type(i) == "number" and type(n) == "number" and n > 0 then
				p.log[#p.log + 1] = { at = at, i = i, n = n, s = 0 }
			end
		end
		if p.log[1] and type(p.spent) == "number" then p.log[1].s = p.spent end
		p.bought, p.spent = nil, nil
	end
	return p
end

-- Purchases older than the mail they arrive in, or beyond the cap, go.
local function prune(log)
	local oldest = ns.Now() - LOG_DAYS * 86400
	local keep = {}
	for _, e in ipairs(log) do
		if type(e) == "table" and (tonumber(e.at) or 0) >= oldest then keep[#keep + 1] = e end
	end
	while #keep > LOG_MAX do table.remove(keep, 1) end
	return keep
end

local function ledger()
	local d = ns.AppData()
	local db = ns.db
	if not (d and db) then return { spent = 0, bought = {} } end
	local p = Q.Log()
	if p.generated ~= d.generated then
		p.generated, p.since = d.generated, ns.Now()
		p.log = prune(p.log)
	end
	-- An export without a basis (older app) counts from the moment the
	-- list was first seen.
	local basis = tonumber(d.basis) and ns.AppBasis(d)
	-- With lists per character, only this character's purchases count.
	local guid = type(d.chars) == "table" and UnitGUID and UnitGUID("player")
	local spent, bought = 0, {}
	for _, e in ipairs(p.log) do
		local at = tonumber(e.at) or 0
		local mine = not guid or not e.c or e.c == guid
		if mine and ((basis and at > basis) or (not basis and at >= (p.since or 0))) then
			-- Merchant purchases count as bought, not against the auction budget.
			if not e.v then spent = spent + (tonumber(e.s) or 0) end
			bought[e.i] = (bought[e.i] or 0) + (tonumber(e.n) or 0)
		end
	end
	return { spent = spent, bought = bought }
end
-- (Read only: one for a whole piece of work, ns.Steady. So the bargains
-- below.)
function Q.Ledger()
	return ns.Once and ns.Once("queue:ledger", ledger) or ledger()
end

-- The bargains for this character. With the app: its list (the
-- character's own when the app sent one), the gear to disenchant only
-- when this character can disenchant it and the game has not said it
-- cannot be (Disenchant.lua's D.Never: learned since the app's data was
-- made). Without: the addon's own from its scans of this house, then the
-- gear to disenchant (Disenchant.lua).
local function appDeals()
	local d = ns.AppData()
	if not d then return {} end
	local mine = ns.Lists()
	local list = type(mine.deals) == "table" and mine.deals or (type(d.deals) == "table" and d.deals) or {}
	local D = ns.Disenchant
	local out = {}
	for _, l in ipairs(ns.Never and ns.Never.Without(list) or list) do
		if not l.de or (D and not D.Never(l.i) and D.Can(l.i) ~= false) then out[#out + 1] = l end
	end
	-- (As they stand at the last scan or search of this house: Spots.lua.)
	return ns.Spots and Q.HouseMatches() and ns.Spots.Merge(out, ns.AppPriced(d)) or out
end
function Q.AppDeals()
	return ns.Once and ns.Once("queue:app", appDeals) or appDeals()
end

local function ownDeals()
	local out = {}
	for _, l in ipairs(ns.History and ns.History.Deals() or {}) do out[#out + 1] = l end
	for _, l in ipairs(ns.Disenchant and ns.Disenchant.Deals and ns.Disenchant.Deals(20) or {}) do out[#out + 1] = l end
	out = ns.Never and ns.Never.Without(out) or out
	-- (Found at the last scan's prices: a search since says more.)
	local scan = ns.Spots and ns.Scan and ns.Scan.ForHouse(ns.Scan.Market())
	return scan and ns.Spots.Merge(out, scan.at) or out
end
function Q.OwnDeals()
	return ns.Once and ns.Once("queue:own", ownDeals) or ownDeals()
end

-- What a bargain is expected to earn, `n` of its units (all by default):
-- the line's own profit (`p`, on `u` units, else on `n`: at the prices it
-- was found at, after the cut and the deposits expected to be lost), a
-- share of it for fewer; without one, as if every unit were bought at the
-- most worth paying. The one figure of a bargain, and its order.
function Q.DealProfit(l, n, cut)
	n = tonumber(n) or tonumber(l.n) or 0
	local p, units = tonumber(l.p), tonumber(l.u) or tonumber(l.n) or 0
	if p and units > 0 then return math.floor(p * math.min(1, n / units) + 0.5), true end
	local sell = tonumber(l.sell) or 0
	local net = (l.vendor or l.de) and sell or math.floor(sell * (1 - (cut or ns.Guard.Cut())))
	return (net - (tonumber(l.max) or 0)) * n, false
end

function Q.Deals()
	if ns.AppData() then return Q.AppDeals() end
	return Q.OwnDeals()
end

-- Whether a purchase of the item at the auction house is one to
-- disenchant: a line of the list to disenchant.
local function toDisenchant(itemID)
	for _, l in ipairs(Q.Deals()) do
		if l.i == itemID and l.de then return true end
	end
	return false
end

-- What moves with each purchase, and not when the oldest ones go: the
-- number of lines stands still once the record is full.
local recorded = 0
function Q.LogKey()
	local log = Q.Log().log
	local last = log[#log]
	return type(last) == "table" and string.format("%d.%s.%s.%s", recorded, tostring(last.at), tostring(last.i), tostring(last.n)) or tostring(recorded)
end

-- Units bought since the auction house last showed an item's auctions: they
-- are no longer there, though what was shown has them still.
local taken = {}

-- `vendor`: bought from a merchant (straight into the bags, not by mail).
-- A purchase at the auction house keeps the house it was made at and, for
-- gear bought to disenchant, `de` (never offered for sale afterwards).
function Q.Record(itemID, quantity, copper, vendor)
	local p = Q.Log()
	local c = ns.Char()
	local entry = { at = ns.Now(), c = c and c.guid, i = itemID, n = quantity, s = copper, v = vendor or nil }
	if not vendor then
		entry.h = ns.CurrentHouse and ns.CurrentHouse() == "neutral" and "n" or "f"
		local ok, de = pcall(toDisenchant, itemID)
		if ok and de then entry.de = true end
		-- Bought to sell to a merchant (Vendor.lua): `vf`.
		local okv, vf = pcall(function() return ns.Vendor and ns.Vendor.TagPurchase(itemID, quantity, copper) end)
		if okv and vf then entry.vf = true end
		if ns.Play then ns.Play.Count("buys") end
	end
	p.log[#p.log + 1] = entry
	if not vendor then taken[itemID] = (taken[itemID] or 0) + (tonumber(quantity) or 0) end
	if #p.log > LOG_MAX then p.log = prune(p.log) end
	recorded = recorded + 1
	-- What is held and still to buy changed: what was kept under the stamp
	-- (the tooltip's plan) is worked out again.
	if ns.Touch then ns.Touch() end
end

local function positive(v)
	return type(v) == "number" and v == v and v > 0 and v < 1e15
end

-- Units of each item this character bought at auction since `at`, those paid
-- for and not answered by the server yet among them (Q.Unanswered).
function Q.BoughtSince(at)
	local guid = UnitGUID and UnitGUID("player")
	local out = Q.Unanswered()
	for _, e in ipairs(Q.Log().log) do
		if (tonumber(e.at) or 0) >= at and not e.v and (not e.c or not guid or e.c == guid) then
			out[e.i] = (out[e.i] or 0) + (tonumber(e.n) or 0)
		end
	end
	return out
end

-- Units of an item that what was seen of the auction house at `at` has too
-- many: bought since (by another character of the player's too), or paid for
-- and not answered yet.
function Q.Took(item, at)
	local sum, log, since = 0, Q.Log().log, tonumber(at) or 0
	for k = #log, 1, -1 do
		local e = log[k]
		if (tonumber(e.at) or 0) <= since then break end
		if e.i == item and not e.v then sum = sum + (tonumber(e.n) or 0) end
	end
	return math.max(taken[item] or 0, sum) + (Q.Unanswered()[item] or 0)
end

-- What this character paid for the goods in the record since `at`, a
-- merchant's too.
function Q.SpentSince(at)
	local guid, sum = UnitGUID and UnitGUID("player"), 0
	for _, e in ipairs(Q.Log().log) do
		if (tonumber(e.at) or 0) >= at and (not e.c or not guid or e.c == guid) then sum = sum + (tonumber(e.s) or 0) end
	end
	return sum
end

-- Goods the app says to buy at the house `here` and sell at another: a
-- trade between houses this character can make and pay with its gold.
function Q.CarryLines(here)
	local out = {}
	local lists = ns.Lists()
	for _, l in ipairs(type(lists.carry) == "table" and lists.carry or {}) do
		if l.at == here and positive(l.max) and positive(l.n) and tonumber(l.i) then out[#out + 1] = l end
	end
	return out
end

-- The lines to buy at this house, worked out without touching the queue:
-- the list over the game's search (NativeAuction.lua), the tooltip's plan
-- (Native.lua) and the bargains' counts (Q.DealAsks) all read it. Second
-- value: the plan's sets (Sets.lua), with `pathNote`, what the path's
-- shopping says (the rank's cost, or what to sell first), and `dealNote`,
-- how many bargains the gold does not pay.
--
-- The plan's lines come by complete sets, grouped by craft; the path's,
-- the bargains and the trades to carry follow, within the gold the sets
-- leave of what there is to spend once the plan's reserve is kept.
function Q.BuyList()
	local matches, exported, here = Q.HouseMatches()
	-- At another house of the same economy (Blackwater for a faction's
	-- prices, or the other way round) the lists of the exported house do
	-- not apply; what the app says to buy here and carry there does.
	local carry = (exported and here) and Q.CarryLines(here) or {}
	-- Without the app: the bargains of this house and the trades to carry
	-- to the other one, worked out from the addon's own scans.
	local alone = not ns.AppData() and ns.History ~= nil
	local ownDeals = {}
	if alone then ownDeals, carry = Q.OwnDeals(), ns.History.Carry() end
	carry = ns.Never and ns.Never.Without(carry) or carry
	-- The materials and recipes of a profession's path, when sent from the
	-- profession window: the app's path is for the house the app exported,
	-- the addon's own for the house whose prices it was worked out at. They
	-- need no app.
	local level = ns.Leveling and ns.Leveling.BuyLines and ns.Leveling.BuyLines(Q.BoughtSince, matches) or {}
	local sets = ns.Sets and ns.Sets.Compute() or { lines = {}, loose = {}, why = {}, left = 0 }
	-- The path's purchases ask the gold first: when what one craft of its
	-- next step lacks costs more than the gold less the reserve leaves, none
	-- of them is offered and the line says what to sell first; otherwise
	-- the rest of the rank's cost is said before the first purchase.
	local pathNote
	if #level > 0 and ns.Leveling and ns.Leveling.PathCapital then
		local cap, total = ns.Leveling.PathCapital(ns.Leveling.Sent(), sets)
		if cap and cap.short then
			level, pathNote = {}, cap.text
		else
			-- As many whole crafts as the gold left pays, said when they are
			-- fewer than the step takes.
			local note
			level, note = ns.Leveling.WithinGold(level, sets.left)
			pathNote = note or total and (ns.T("Per salire ", "To level ") .. total) or nil
		end
	end
	sets.pathNote, sets.dealNote = pathNote, nil
	-- What the next raid nights lack, while it is under its usual price
	-- (Raid.lua): at the house whose prices those are.
	local raid = (matches or alone) and ns.Raid and ns.Raid.ToBuy and ns.Raid.ToBuy() or {}
	-- What the crates and the writs the player chose lack (Favor.lua): asked
	-- by hand, at any house.
	local favor = ns.Favor and ns.Favor.ToBuy and ns.Favor.ToBuy() or {}
	if not matches and #carry == 0 and #level == 0 and #ownDeals == 0 and #raid == 0 and #favor == 0 then return {}, sets end
	local ledger = Q.Ledger()
	local list = {}
	-- Nothing beyond the gold the plan's sets leave, less the reserve (the
	-- plan's, or without the app a quarter of the gold the session started
	-- with): each line gets what it still pays for at its ceiling.
	local left = sets.left
	local function fits(n, max)
		if n <= 0 then return math.max(0, n) end
		n = math.min(n, math.floor(math.max(0, left) / math.max(1, max)))
		left = left - n * max
		return n
	end
	if matches then
		-- Complete sets, a craft's reagents together; an older app's lines
		-- one by one. (The app already counted bags, bank and mail.)
		for _, e in ipairs(ns.Sets and ns.Sets.All(sets) or {}) do
			if not e.vendor and positive(e.max) and e.need > 0 then list[#list + 1] = e end
		end
	end
	-- The path's lines (an item the plan buys too is one line, at the lower
	-- ceiling). A recipe to learn says what it is.
	for _, l in ipairs(level) do
		local n = fits(l.n, l.max)
		if n > 0 then
			-- (An essence bought as the other one of its tier: what of it
			-- the units offered hold.)
			local cv = ns.Leveling.ConvertPart and ns.Leveling.ConvertPart(l.cv, n) or nil
			local same
			for _, e in ipairs(list) do if e.kind == "shop" and e.i == l.i then same = e end end
			if same then
				same.setNeed = same.setNeed or same.need
				same.need, same.max, same.levelNeed = same.need + n, math.min(same.max, l.max), (same.levelNeed or 0) + n
				if cv and same.cv then
					local x = same.cv
					same.cv = { i = x.i, name = x.name, way = x.way, n = x.n + cv.n, cost = x.cost + cv.cost, wanted = x.wanted + cv.wanted,
						direct = (x.direct and cv.direct) and (x.direct + cv.direct) or nil }
				elseif cv then
					same.cv = cv
				end
			else
				list[#list + 1] = { kind = "shop", i = l.i, name = ns.Plain(l.name) .. (l.recipe and ns.T(" (da imparare)", " (to learn)") or ""), need = n, max = l.max, level = true, recipe = l.recipe or nil, cv = cv }
			end
		end
	end
	-- (Chosen by the player: before the bargains take the gold.)
	for _, l in ipairs(favor) do
		local same
		for _, e in ipairs(list) do if e.i == l.i then same = e end end
		local need = not same and fits(l.units, l.max) or 0
		if need > 0 then list[#list + 1] = { kind = "favor", i = l.i, name = ns.Plain(l.name), need = need, max = l.max, why = l.why } end
	end
	-- The bargains, the gear to disenchant among them (`de`: bought to
	-- disenchant, never sold again).
	local unpaid = 0
	for _, l in ipairs(matches and Q.AppDeals() or ownDeals) do
		if positive(l.max) and positive(l.n) then
			local want = l.n - (ledger.bought[l.i] or 0)
			local need = fits(want, l.max)
			if want > 0 and need <= 0 then unpaid = unpaid + 1 end
			if need > 0 then
				list[#list + 1] = { kind = "deal", i = l.i, name = ns.Plain(l.name), need = need, max = l.max, sell = l.sell, k = tonumber(l.k), de = l.de and true or nil, crowd = l.crowd and true or nil, back = l.back and true or nil, up = l.up and true or nil,
					sold = tonumber(l.sold), n = l.n, p = tonumber(l.p), u = tonumber(l.u), vendor = l.vendor and true or nil }
			end
		end
	end
	-- Bargains there are, none of which the gold pays: said, where the
	-- list would be empty without a word.
	sets.dealNote = unpaid > 0 and string.format(ns.T("Occasioni in attesa: %d. L'oro che hai, tolta la riserva di %s, non le paga.", "Bargains waiting: %d. Your gold less the reserve of %s does not pay for them."), unpaid, ns.Coins(sets.reserve or 0)) or nil
	-- To buy here and sell at another house (an item already on the list
	-- keeps its line: one purchase, one ceiling).
	for _, l in ipairs(carry) do
		local same
		for _, e in ipairs(list) do if e.i == l.i then same = e end end
		local need = not same and fits(l.n - (ledger.bought[l.i] or 0), l.max) or 0
		if need > 0 then
			list[#list + 1] = { kind = "carry", i = l.i, name = ns.Plain(l.name), need = need, max = l.max, sell = l.sell, to = l.to, profit = tonumber(l.p), days = tonumber(l.d), k = tonumber(l.k) }
		end
	end
	-- The raid nights' last: with what the lines that earn leave.
	for _, l in ipairs(raid) do
		local same
		for _, e in ipairs(list) do if e.i == l.i then same = e end end
		local need = not same and fits(l.units, l.max) or 0
		if need > 0 then
			list[#list + 1] = { kind = "raid", i = l.i, name = ns.Plain(l.name), need = need, max = l.max,
				why = string.format(ns.T("Per le tue prossime %d serate di raid: ne usano %d, costa il %d %% meno del solito.", "For your next %d raid nights: they use %d, and it is %d %% under its usual price."), ns.Raid.STOCK_NIGHTS, l.need, l.pct) }
		end
	end
	return list, sets
end

-- Q.BuyList()'s list and Q.Ledger() as they stand, kept under the stamp
-- (ns.Memo) for the readers that ask again and again with nothing changed
-- in between (an item's tooltip, drawn several times a second). Shared
-- and read only: the list over the search builds its own.
local function buyList() return (Q.BuyList()) end
function Q.KeptBuyList()
	if not ns.Memo then return buyList() end
	return ns.Memo("queue:buy", buyList, "still")
end
function Q.KeptLedger()
	if not ns.Memo then return Q.Ledger() end
	return ns.Memo("queue:ledger", Q.Ledger)
end

-- Each bargain of this house's list with the units the list over the
-- search asks for now, so every place says the same number: { [itemID] =
-- { n = the line's units still to buy, ask = what the list asks, the gold
-- less the reserve paying for it after the plan's sets and the path's
-- lines (0: none of it), short = the gold makes it fewer } }. Empty at a
-- house the app's list is not for (its bargains are not asked there).
-- Second value: the same for the trades to carry to another house, the
-- units asked alone ({ [itemID] = n }).
function Q.DealAsks()
	local out, carry = {}, {}
	local list = Q.KeptBuyList()
	local ask = {}
	for _, e in ipairs(list or {}) do
		if e.kind == "deal" then ask[e.i] = (ask[e.i] or 0) + (tonumber(e.need) or 0) end
		if e.kind == "carry" then carry[e.i] = tonumber(e.need) or 0 end
	end
	if ns.AppData() and not Q.HouseMatches() then return out, carry end
	local bought = Q.KeptLedger().bought
	for _, l in ipairs(Q.Deals()) do
		if positive(l.n) and positive(l.max) and not out[l.i] then
			local want = math.max(0, l.n - (bought[l.i] or 0))
			local n = math.min(want, ask[l.i] or 0)
			out[l.i] = { n = want, ask = n, short = n < want }
		end
	end
	return out, carry
end

-- First unbound, plain (no random suffix) bag slot holding the item, and
-- how many such units the bags hold.
-- (A list asks for each of its items: the bags are read once for it.)
local function inBags()
	local out = {}
	for bag = 0, 5 do
		for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID and not info.isBound and ns.VariantFromLink(info.hyperlink) == "" then
				local e = out[info.itemID]
				if not e then
					e = { first = { bag = bag, slot = slot }, total = 0 }
					out[info.itemID] = e
				end
				e.total = e.total + (info.stackCount or 1)
			end
		end
	end
	return out
end
local function findInBags(itemID)
	if not (C_Container and itemID) then return nil, 0 end
	local e = ns.Once("bags", inBags)[itemID]
	if not e then return nil, 0 end
	return e.first, e.total
end
Q.FindInBags = findInBags

-- Without the app: what the bags hold that pays more at auction than at a
-- merchant, at today's price for this house, never below a floor (what a
-- merchant pays, after the cut, and four fifths of the usual price) nor
-- above a ceiling (one and a half times the usual price), and no more
-- than a day's sales when the addon knows them, what is on sale of it
-- already (Auctions.lua) counted in. While someone sells it low, the price
-- is the one held (Guard.lua G.Hold); once two auctions at it expired, or
-- the player follows the market for it (G.Following), or when the usual
-- price is a market reset's that ended, the market's.
Q.FLOOR = 0.8

-- The band to post an item at `ask` in without the app: { min, normal, max,
-- market = the market's price when `normal` is one held }, nil when the
-- price is out of it.
local function ownBand(itemID, ask, source)
	local G = ns.Guard
	local usual = ns.Usual and ns.Usual(itemID)
	local least = G.MerchantFloor(G.VendorPrice(itemID), G.Cut()) or 0
	local hold = G.HOLD_SOURCES[source or ""] and G.Hold(itemID, ask) or nil
	-- (No floor from a usual price the item came down from for good: a market
	-- reset that ended, G.LevelPrice, or two auctions that expired; nor one
	-- the player follows the market for.)
	if not hold and usual and ask < usual * G.HOLD_UNDER and (not G.LevelPrice(itemID) or G.Expired(itemID) >= G.HOLD_TRIES or G.Following(itemID)) then usual = nil end
	local normal = hold and hold.price or ask
	local min = math.max(math.floor((usual or ask) * Q.FLOOR), least)
	local max = math.floor((usual or ask) * (ns.USUAL_CEILING or 1.5) + 0.5)
	if min > normal or normal > max then return nil end
	return { min = min, normal = normal, max = max, market = hold and ask or nil }
end
function Q.OwnPosts()
	local G, T = ns.Guard, ns.Terminal
	local out = {}
	if not (G and T and T.LocalStock) then return out end
	local onSale
	for _, l in ipairs(T.LocalStock()) do
		if l.action == "sell" then
			local ask, _, sold, source = G.Ask(l.i)
			local band = ask and ask > 0 and ownBand(l.i, ask, source)
			if band then
				local n = l.n
				if sold and sold > 0 then
					onSale = onSale or (ns.Auctions and ns.Auctions.OnSale and ns.Auctions.OnSale()) or {}
					n = math.min(n, math.max(1, math.floor(sold)) - (onSale[l.i] or 0))
				end
				if n > 0 then
					out[#out + 1] = { i = l.i, n = n, min = band.min, normal = band.normal, max = band.max, market = band.market, name = l.name }
				end
			end
		end
	end
	return out
end

-- The stock for the reset: one lot of each product the bags hold, posted
-- at today's price within the guard's band (the app sends no band for it).
function Q.ResetLots()
	local out = {}
	local G = ns.Guard
	for _, l in ipairs(ns.Never and ns.Never.ResetLines() or {}) do
		local id, lots = tonumber(l.i), tonumber(l.lots) or 0
		if id and lots > 0 and G then
			local size = math.max(1, math.ceil(((tonumber(l.n) or 0) + (tonumber(l.h) or 0)) / lots))
			local ask, _, _, source = G.Ask(id)
			local band = ask and ask > 0 and ownBand(id, ask, source)
			if band then
				out[#out + 1] = { i = id, n = size, min = band.min, normal = band.normal, max = band.max, market = band.market, name = l.name, reset = true }
			end
		end
	end
	return out
end

-- The price band of an item to post: the plan's (min, normal, max) when
-- the app's lists are for this house, else today's lot of the stock for the
-- reset. nil when neither has it (the guard's price stands alone then).
function Q.BandFor(itemID)
	if ns.AppData() and not Q.HouseMatches() then return nil end
	for _, l in ipairs(ns.Lists().posts or {}) do
		if l.i == itemID and positive(l.min) and positive(l.normal) and positive(l.max) and l.min <= l.normal and l.normal <= l.max then
			return { min = l.min, normal = l.normal, max = l.max, plan = true }
		end
	end
	for _, l in ipairs(Q.ResetLots()) do
		if l.i == itemID then return { min = l.min, normal = l.normal, max = l.max, reset = true } end
	end
	return nil
end

-- Units of each item posted since the app's plan was made (the newest
-- save of this addon it had read, else when it made the data), at the
-- house the plan is for, still on sale or sold (Auctions.lua): the plan's
-- posts less them are what is left to post, whatever visit they were
-- posted in. Second value: of those, the last day's (today's lot of the
-- stock for the reset).
local function postedSince()
	local A, d = ns.Auctions, ns.AppData()
	if not (A and A.PostedSince and d) then return {}, {} end
	local since = ns.AppBasis(d) or 0
	-- (The house the plan is for: the one the player is at whenever the
	-- sell list is read, Q.HouseMatches; the guide asks from anywhere.)
	local house = type(d.market) == "string" and (d.market:match("(%a+)$") == "neutral" and "n" or "f") or nil
	return A.PostedSince(since, math.max(since, ns.Now() - 86400), house)
end
Q.PostedSince = postedSince

-- Whether the player keeps an item (NativeAuction.lua A.Kept, /ac keep):
-- never offered for sale.
local function kept(itemID)
	local NA = ns.NativeAuction
	return NA and NA.Kept and NA.Kept(itemID) or false
end
Q.Kept = kept

-- The units of `count` in the bags the path to 300 leaves to sell.
local function spare(itemID, count)
	local N = ns.Native
	return N and N.Spare and count > 0 and N.Spare(itemID, count) or count
end
Q.Spare = spare

-- What there is to post from the bags, without touching the queue: the
-- plan's posts, today's lot of the stock for the reset, each less what
-- was posted of it since; without the app, what the addon's own prices
-- say to post. What was bought to disenchant is never offered
-- (Disenchant.lua D.Held), nor what the player keeps (Q.Kept). The one
-- count of what is left to post: the corners, the key, the quantity of
-- the sell window and the step after a post read it. What the path to 300
-- would buy again is not posted (Native.lua N.Spare). `left`: the units
-- the plan or the lot still has, before the bags' count (nil without one).
function Q.PostList()
	-- (`market`: today's price when `normal` is one held over it, what the
	-- units are worth: a price asked is not a sale.)
	local list = {}
	local held = ns.Disenchant and ns.Disenchant.Held and ns.Disenchant.Held() or {}
	if not ns.AppData() then
		for _, l in ipairs(Q.OwnPosts()) do
			local slot, count = findInBags(l.i)
			if slot and count > 0 and not held[l.i] and not kept(l.i) then
				list[#list + 1] = { kind = "post", i = l.i, name = ns.Plain(l.name), need = math.min(l.n, count), min = l.min, normal = l.normal, max = l.max, market = l.market }
			end
		end
		return list
	end
	-- The app's lists are for another house: nothing of them is posted here.
	if not Q.HouseMatches() then return list end
	local seen = {}
	local posted, today = postedSince()
	for _, l in ipairs(ns.Lists().posts or {}) do
		local slot, count = findInBags(l.i)
		local qty = math.min(positive(l.n) and (l.n - (posted[l.i] or 0)) or count, spare(l.i, count))
		-- A malformed band is never posted.
		local band = positive(l.min) and positive(l.normal) and positive(l.max) and l.min <= l.normal and l.normal <= l.max
		-- (Posted whole since the plan: nothing left of it, and no reset lot.)
		if band then seen[l.i] = true end
		if slot and qty > 0 and band and not held[l.i] and not kept(l.i) then
			list[#list + 1] = { kind = "post", i = l.i, name = ns.Plain(l.name), need = qty, min = l.min, normal = l.normal, max = l.max, market = tonumber(l.market), k = tonumber(l.k),
				left = positive(l.n) and l.n - (posted[l.i] or 0) or nil }
		end
	end
	-- Today's lot of the stock for the reset.
	for _, l in ipairs(Q.ResetLots()) do
		local slot, count = findInBags(l.i)
		local qty = math.min(l.n - (today[l.i] or 0), spare(l.i, count))
		if slot and qty > 0 and not seen[l.i] and not held[l.i] and not kept(l.i) then
			list[#list + 1] = { kind = "post", i = l.i, name = ns.Plain(l.name) .. ns.T(" (lotto del reset)", " (reset lot)"), need = qty, min = l.min, normal = l.normal, max = l.max, market = l.market, reset = true,
				left = l.n - (today[l.i] or 0) }
		end
	end
	return list
end

-- The length to post an item for at `price`: what the app worked out for it
-- (G.AppSell), else the guard's own rule (G.Duration). An id of Q.DURATIONS.
function Q.AdvisedDuration(itemID, qty, price)
	local G = ns.Guard
	local a = G and G.Duration and G.Duration(itemID, qty, price)
	local line = G and G.AppSell and G.AppSell(itemID, price, a and a.first)
	local hours = line and tonumber(line.d) or a and a.best
	for _, x in ipairs(Q.DURATIONS) do
		if x.hours == hours then return x.id end
	end
	return nil
end

-- Your active auctions at this house, without touching the queue.
function Q.CancelList()
	local list = {}
	local owned = C_AuctionHouse and C_AuctionHouse.GetOwnedAuctions and C_AuctionHouse.GetOwnedAuctions() or {}
	for _, a in ipairs(owned) do
		local id = a.itemKey and a.itemKey.itemID
		-- status 1 = sold, waiting for the mail.
		if id and a.status ~= 1 and a.buyoutAmount and a.buyoutAmount > 0 then
			local qty = a.quantity or 1
			local variant = ns.VariantFromLink and ns.VariantFromLink(a.itemLink) or ""
			list[#list + 1] = {
				kind = "cancel", i = id, variant = variant ~= "" and variant or nil, auctionID = a.auctionID, need = qty, itemKey = a.itemKey,
				name = ns.Plain((C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)) or ("#" .. id)),
				mine = ns.OwnUnitPrice(a.buyoutAmount, qty), buyout = a.buyoutAmount,
			}
		end
	end
	return list
end

-- What the check of this visit holds besides the list: each auction's
-- judgement by its id (Q.judged: results, competitor, seller, mine,
-- undercut, hold, ahead, commodity), kept when the list is built again
-- from the client's; whether a check ended this visit (Q.checkedVisit);
-- whether the last one ended without every answer (Q.incomplete: the
-- client stayed busy, or a search was never answered); when the last one
-- began and ended (Q.startedAt, Q.endedAt).
Q.judged, Q.checkedVisit, Q.incomplete = {}, nil, nil
Q.startedAt, Q.endedAt = nil, nil
Q.waiting = false -- waiting for the client to be ready to send
Q.sent = nil      -- our search sent, waiting for its answer: { e, at }
Q.wait = nil      -- the wait for the client: { at }

-- Seconds: the client is asked again every WAIT_STEP whether it can send,
-- up to WAIT_MAX; an answer not come in ANSWER_WAIT is asked once more.
Q.WAIT_STEP, Q.WAIT_MAX, Q.ANSWER_WAIT = 2, 10, 10

local function stopWaiting()
	Q.waiting, Q.wait = false, nil
end

-- A check under way stops: no search goes out for it any more.
local function stopCheck()
	Q.scanAll, Q.sent = false, nil
	stopWaiting()
end

-- The biggest gap first.
local function byGap(list)
	table.sort(list, function(a, b) return (a.mine - a.competitor) > (b.mine - b.competitor) end)
	return list
end

-- The list of your auctions to check, built again: a search under way on
-- the old one stops (no search starts here), and what the last check
-- found goes with it.
function Q.BuildCancel()
	stopCheck()
	Q.mode = "cancel"
	Q.judged, Q.checkedVisit = {}, nil
	Q.entries, Q.index = Q.CancelList(), 1
end

-- Whether a check of your auctions ended this visit.
function Q.CheckedThisVisit()
	return Q.checkedVisit == true
end

-- Seconds a whole check stands: the Auctions tab opened again within them
-- shows what it found instead of searching again (NativeAuction.lua).
Q.FRESH = 300

-- Whether the last check ended this visit with every answer, less than
-- Q.FRESH seconds ago; second value, when it began (its searches are no
-- older).
function Q.CheckFresh()
	if not (Q.checkedVisit and not Q.incomplete and Q.endedAt) then return false end
	if ns.Now() - Q.endedAt >= Q.FRESH then return false end
	return true, Q.startedAt or Q.endedAt
end

-- Whether the last check of this visit ended without every answer.
function Q.CheckIncomplete()
	return Q.checkedVisit == true and Q.incomplete == true
end

-- Your auctions arrived or changed (the client answers a query, a post, a
-- sale, a cancellation): the list follows, each auction keeping what the
-- check found of it. Once a check ended this visit, only the undercut
-- ones worth a cancel stay, as at its end (an auction just posted is not
-- undercut), and nothing is checked again.
function Q.OnOwnedAuctions()
	if Q.mode ~= "cancel" or Q.scanAll then return end
	local index = Q.index
	local list = {}
	for _, e in ipairs(Q.CancelList()) do
		local old = e.auctionID and Q.judged[e.auctionID]
		if old then
			for k, v in pairs(old) do e[k] = v end
		end
		if not Q.checkedVisit or (e.undercut and not e.hold) then list[#list + 1] = e end
	end
	Q.entries = Q.checkedVisit and byGap(list) or list
	Q.index = math.max(1, math.min(index, #Q.entries))
	-- The Auctions tab opened before your auctions arrived: they are
	-- checked now (NativeAuction.lua).
	if not Q.checkedVisit and ns.OnOwnedArrived then ns.Safe(ns.OnOwnedArrived) end
end

-- ------------------------------------------------------------- searching

local function sorts()
	if Enum and Enum.AuctionHouseSortOrder then
		return { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
	end
	return {}
end

-- Two item keys of the same item, level, suffix and pet (a missing field
-- reads as 0): the auctions one search answers.
local function sameKey(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return false end
	for _, f in ipairs({ "itemID", "itemLevel", "itemSuffix", "battlePetSpeciesID" }) do
		if (tonumber(a[f]) or 0) ~= (tonumber(b[f]) or 0) then return false end
	end
	return true
end

-- Whether the client can send a query now.
local function ready()
	local f = C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady
	return not (type(f) == "function" and not f())
end

-- The client is busy (another addon's search, the game's own): the check
-- waits for it to say it is ready (AUCTION_HOUSE_THROTTLED_SYSTEM_READY),
-- asking it again every WAIT_STEP seconds meanwhile (Q.Resume).
local function waitReady()
	if Q.waiting then return end
	local w = { at = ns.Now() }
	Q.waiting, Q.wait = true, w
	if not (C_Timer and C_Timer.After) then return end
	for k = 1, math.ceil(Q.WAIT_MAX / Q.WAIT_STEP) do
		-- (The last a second past WAIT_MAX: the clock counts whole seconds.)
		local delay = k * Q.WAIT_STEP
		if delay >= Q.WAIT_MAX then delay = Q.WAIT_MAX + 1 end
		C_Timer.After(delay, function() if Q.wait == w then ns.Safe(Q.Resume) end end)
	end
end

-- Sends the search of the auction being checked, never while the client
-- says it is busy: a query forced then can make the server drop another
-- one (another addon's, which may never send it again); the check waits
-- instead (waitReady). An answer that has not come in ANSWER_WAIT seconds
-- is asked once more, then left (Q.NoAnswer): the check always ends.
-- True when sent or waiting.
function Q.SearchCurrent()
	local e = Q.Current()
	if not (e and Q.scanAll and C_AuctionHouse) then return false end
	if not ready() then
		waitReady()
		return true
	end
	stopWaiting()
	e.key = e.itemKey or (C_AuctionHouse.MakeItemKey and C_AuctionHouse.MakeItemKey(e.i)) or { itemID = e.i }
	e.results = nil
	local sent = { e = e, at = ns.Now() }
	Q.sent = sent
	C_AuctionHouse.SendSearchQuery(e.key, sorts(), true)
	if C_Timer and C_Timer.After then
		C_Timer.After(Q.ANSWER_WAIT + 1, function() if Q.sent == sent then ns.Safe(Q.NoAnswer, sent) end end)
	end
	return true
end

-- The check is over: only the undercut ones worth cancelling stay, the
-- biggest gap first; a full scan that waited for it starts.
local function finish()
	stopCheck()
	local undercut = {}
	for _, e in ipairs(Q.entries) do
		if e.undercut and not e.hold then undercut[#undercut + 1] = e end
	end
	Q.entries, Q.index = byGap(undercut), 1
	Q.checkedVisit, Q.endedAt = true, ns.Now()
	-- The app's undercut notices are answered for this session, by a
	-- check that had every answer.
	if not Q.incomplete then Q.checkedAt = ns.Now() end
	-- The Auctions tab says what it found (NativeAuction.lua).
	if ns.OnCheckEnded then ns.Safe(ns.OnCheckEnded) end
	Q.Idle()
end

-- The next auction not searched yet, after a moment; once all are, the
-- check is over.
local function continueScan()
	if not Q.scanAll then return end
	-- (Auctions the client's list did not have when the check began: it was
	-- still arriving, or one was posted meanwhile.)
	local known = {}
	for _, e in ipairs(Q.entries) do if e.auctionID then known[e.auctionID] = true end end
	for _, e in ipairs(Q.CancelList()) do
		if e.auctionID and not known[e.auctionID] then Q.entries[#Q.entries + 1] = e end
	end
	for idx = Q.index + 1, #Q.entries do
		local e = Q.entries[idx]
		if e.results == nil and not e.unanswered then
			Q.index = idx
			if C_Timer and C_Timer.After then
				C_Timer.After(0.25, function()
					if Q.scanAll and Q.Current() == e and not Q.SearchCurrent() then Q.scanAll = false end
				end)
			else
				Q.SearchCurrent()
			end
			return
		end
	end
	finish()
end

-- The auction searched (`e`) gets no answer: it and the others the same
-- search would answer stay unjudged, the check said incomplete.
local function unanswered(e)
	local key = e.itemKey or { itemID = e.i }
	for _, o in ipairs(Q.entries) do
		if o.results == nil and (o == e or sameKey(o.itemKey or { itemID = o.i }, key)) then o.unanswered = true end
	end
	Q.incomplete = true
end

-- The answer to our search has not come: asked once more (once an
-- auction, whatever the reason: a query the server dropped too), then
-- left, and the check goes on to the next auction.
function Q.NoAnswer(sent)
	if not (Q.scanAll and Q.sent == sent) or ns.Now() - sent.at < Q.ANSWER_WAIT then return end
	Q.sent = nil
	local e = sent.e
	if Q.Current() ~= e or e.results ~= nil then return end
	if not e.resent then
		e.resent = true
		Q.SearchCurrent()
		return
	end
	unanswered(e)
	continueScan()
end

-- The client says it dropped a query for being too fast. Ours only while
-- our search waits for its answer: sent again once the client is ready
-- (once an auction), else that auction is left. Another addon's or the
-- game's query dropped while ours is not out is none of the check's.
function Q.OnDropped()
	local sent = Q.sent
	if not (Q.scanAll and sent and sent.e == Q.Current()) then return end
	Q.sent = nil
	local e = sent.e
	if e.results ~= nil then return end
	if e.resent then
		unanswered(e)
		continueScan()
		return
	end
	e.resent = true
	Q.SearchCurrent()
end

-- Searches every auction of the list in a row, one search an item: the
-- answer serves every auction of that item (continueScan skips those it
-- already answered). Searches are not restricted: the Auctions tab starts
-- them by itself when it opens.
function Q.CheckAll()
	if #Q.entries == 0 then return false end
	stopCheck()
	Q.scanAll = true
	Q.index = 1
	Q.judged, Q.incomplete = {}, nil
	Q.startedAt, Q.endedAt = ns.Now(), nil
	for _, e in ipairs(Q.entries) do e.results, e.retried, e.resent, e.unanswered = nil, nil, nil, nil end
	local ok = Q.SearchCurrent()
	if not ok then Q.scanAll = false end
	return ok
end

-- One of your auctions against the search's rows: { unit, qty, own, alt,
-- seller, auctionID, buyout }. The rows of one answer may serve several
-- auctions of the item: they are only read (sorting them again changes
-- nothing).
local function judge(e, rows)
	table.sort(rows, function(a, b) return a.unit < b.unit end)
	e.results = rows
	-- The cheapest listing that is not yours. Your other characters'
	-- listings (`alt`) are no competition either: never undercut by them.
	local competitor, seller
	for _, r in ipairs(rows) do
		if not r.own and not r.alt then competitor, seller = r.unit, r.seller break end
	end
	e.competitor, e.seller = competitor, seller
	-- Your own price, as the search shows it: your auction's row for an
	-- item, your units at the matching price for a commodity. It also
	-- tells how this client reports owned stacks.
	for _, r in ipairs(rows) do
		if r.own and e.auctionID and r.auctionID == e.auctionID then e.mine = r.unit end
	end
	if e.buyout and (e.need or 1) > 1 then
		local perUnit, perStack = e.buyout, math.floor(e.buyout / e.need)
		for _, r in ipairs(rows) do
			if r.own and r.unit == perUnit and r.unit ~= perStack then
				e.mine, ns.db.ownPricePerUnit = perUnit, true
			elseif r.own and r.unit == perStack and r.unit ~= perUnit then
				e.mine, ns.db.ownPricePerUnit = perStack, false
			end
		end
	end
	e.undercut = competitor ~= nil and competitor < e.mine
	-- Who sells under you, when the search names them (Rivals.lua).
	if e.undercut and seller and ns.Rivals then ns.Rivals.Saw(seller, e.i, competitor) end
	-- Cancelling loses the deposit: worth it only when the repost stays
	-- above the floor and the cheaper units are not about to sell anyway.
	e.hold, e.ahead = nil, 0
	if e.undercut then
		for _, r in ipairs(rows) do
			if not r.own and not r.alt and r.unit < e.mine then e.ahead = e.ahead + r.qty end
		end
		e.hold = Q.Hold(e.i, competitor, e.ahead, e.need, e.variant)
	end
	e.unanswered = nil
	-- Kept by the auction's id: the list built again keeps it.
	if e.auctionID then
		Q.judged[e.auctionID] = { results = e.results, competitor = e.competitor, seller = e.seller, mine = e.mine,
			undercut = e.undercut, hold = e.hold, ahead = e.ahead, commodity = e.commodity }
	end
end

-- The auction searched, then the next one not answered yet.
local function analyse(e, rows)
	judge(e, rows)
	continueScan()
end
Q.Analyse = analyse

-- Whether cancelling an undercut auction to post it again is worth it
-- (cancelling loses the deposit): nil when it is, else why not: "floor"
-- (going under `competitor`, the cheapest price others ask, would take the
-- price under the floor: the plan's minimum, else three quarters of the
-- market value; at Blackwater never Auctionator's, which mixes the
-- neutral house's prices with the faction's, as Guard.lua valueHere),
-- "dip" (someone is selling low, Guard.lua G.Hold: going down with him
-- costs more than waiting; the usual price in place of the floor), "cost"
-- (the others sell under what the units cost: posted again they would ask
-- the break-even G.SellPrice writes, in place of the floor, not under the
-- cheapest) or "soon" (the units others sell under yours, `ahead`, are no
-- more than a quarter of a day's sales: they sell soon anyway). Also the
-- floor and the sales a day. The Auctions tab's labels say the same
-- (NativeAuction.lua). `units`: how many the auction holds, whose cost
-- counts (cancelled, they are the player's again). `variant`: a piece of
-- gear "of the …" (ns.VariantFromLink's) goes by its own version's prices:
-- the item's, and its sales a day, are those of every version together.
function Q.Hold(itemID, competitor, ahead, units, variant)
	local lowest, market, sold = ns.GetPrice(itemID)
	market = market or lowest
	-- (The app's figures of another house say nothing at this one.)
	local foreign = ns.Guard and ns.Guard.ForeignHouse and ns.Guard.ForeignHouse()
	if foreign then
		sold = ns.Guard.SoldHere(itemID)
		if ns.PriceSource and ns.PriceSource(itemID) == "app" then market = nil end
	end
	-- (The first real price: a unit or two far under the rest are no dump.)
	local G = ns.Guard
	local book, from, usual, held = nil, nil, nil, nil
	if variant then
		local H, S = ns.History, ns.Scan
		sold = nil
		market = S and S.VariantPrice and select(2, S.VariantPrice(itemID, variant)) or nil
		usual = H and H.VariantUsual and H.VariantUsual(itemID, variant) or nil
		if G and G.VariantBook then book, from = G.VariantBook(itemID, variant) end
	else
		if G and G.BookFor then book, from = G.BookFor(itemID, sold) end
		if units then held = units + (ns.Sets and ns.Sets.Holdings and ns.Sets.Holdings()(itemID) or 0) end
	end
	local hold = G and G.Hold and G.Hold(itemID, from and book and book.first or competitor, usual, variant ~= nil, held)
	if hold then return hold.kind, hold.kind == "dip" and hold.usual or hold.price, sold end
	if market and ns.CurrentHouse and ns.CurrentHouse() == "neutral" and ns.PriceSource and ns.PriceSource(itemID) == "auctionator" then market = nil end
	local floor = market and math.floor(market * 0.75) or nil
	for _, l in ipairs(not variant and not foreign and ns.Lists().posts or {}) do
		if l.i == itemID and positive(l.min) then floor = l.min end
	end
	if floor and competitor and competitor - 1 < floor then return "floor", floor, sold end
	if sold and sold > 0 and (tonumber(ahead) or 0) <= sold / 4 then return "soon", floor, sold end
	return nil, floor, sold
end

-- The sellers of a search result that is not all this character's: the
-- first name it lists that is not one of the player's characters
-- (`seller`), and `alt` when the rest is the player's other characters'
-- (Rivals.lua); both nil when nothing tells.
local function sellers(r)
	local R = ns.Rivals
	if not R then return nil, nil end
	local seller, alt = R.Sellers(r)
	return seller, alt or nil
end

-- The search results the client holds for an item, as rows.
function Q.CommodityRows(itemID)
	local rows = {}
	for idx = 1, (C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0) do
		local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, idx)
		if r and r.unitPrice then
			local mine = r.numOwnerItems or 0
			local others = (r.quantity or 0) - mine
			if others > 0 then
				local seller, alt = sellers(r)
				rows[#rows + 1] = { unit = r.unitPrice, qty = others, own = false, alt = alt, seller = seller }
			end
			if mine > 0 then rows[#rows + 1] = { unit = r.unitPrice, qty = mine, own = true } end
		end
	end
	return rows
end

function Q.ItemRows(itemKey)
	local rows = {}
	for idx = 1, (C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0) do
		local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, idx)
		if r and r.buyoutAmount and r.buyoutAmount > 0 then
			local qty = r.quantity or 1
			local own = r.containsOwnerItem == true
			local seller, alt
			if not own then seller, alt = sellers(r) end
			-- (`each`: the row is `qty` auctions of one copy at `buyout`.)
			local unit, each = ns.ItemRowUnit(itemKey.itemID, r.buyoutAmount, qty)
			rows[#rows + 1] = { unit = unit, qty = qty, each = each or nil, own = own, alt = alt, seller = seller, auctionID = r.auctionID, buyout = r.buyoutAmount, link = r.itemLink }
		end
	end
	return rows
end

-- What the client says of an answer: whether it holds every result
-- (nil when this client does not say).
local function says(name, arg)
	local f = C_AuctionHouse and C_AuctionHouse[name]
	if type(f) ~= "function" then return nil end
	local ok, v = pcall(f, arg)
	if not ok then return nil end
	return v
end
Q.Says = says

-- An answer that came back empty while the client says it is not whole:
-- the client had not loaded the item yet, and asking again gets it. The
-- check asks once more, half a second later (once per auction a check);
-- true when it did.
function Q.RetryEmpty(e, count, full)
	if not (Q.scanAll and e and not e.retried and count == 0 and full == false) then return false end
	e.retried = true
	local again = function()
		if Q.scanAll and Q.Current() == e and e.results == nil then Q.SearchCurrent() end
	end
	if C_Timer and C_Timer.After then C_Timer.After(0.5, function() ns.Safe(again) end) else again() end
	return true
end

-- The answer for the auction being searched also answers, while every
-- auction is checked, the others of the same item not answered yet.
local function others(e, match, rows, commodity)
	if not Q.scanAll then return end
	for _, o in ipairs(Q.entries) do
		if o ~= e and o.results == nil and match(o) then
			o.commodity = commodity
			judge(o, rows)
		end
	end
end

-- An answer for the auction being searched came (ours, or a search of
-- the same item made by another window: it serves as well): no longer
-- waited for, nor sent.
local function answered(e)
	if Q.sent and Q.sent.e == e then Q.sent = nil end
	if Q.waiting then stopWaiting() end
end

function Q.OnCommodityResults(itemID)
	local e = Q.Current()
	if not e or e.i ~= itemID then return end
	answered(e)
	local count = C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0
	if Q.RetryEmpty(e, count, says("HasFullCommoditySearchResults", itemID)) then return end
	local rows = Q.CommodityRows(itemID)
	e.commodity = true
	others(e, function(o) return o.i == itemID end, rows, true)
	analyse(e, rows)
end

function Q.OnItemResults(itemKey)
	if type(itemKey) ~= "table" then return end
	local e = Q.Current()
	if not e or itemKey.itemID ~= e.i then return end
	answered(e)
	local count = C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0
	if Q.RetryEmpty(e, count, says("HasFullItemSearchResults", itemKey)) then return end
	local rows = Q.ItemRows(itemKey)
	e.commodity = false
	others(e, function(o) return o.i == itemKey.itemID and sameKey(o.itemKey or { itemID = o.i }, itemKey) end, rows, false)
	analyse(e, rows)
end

-- ------------------------------------------------------ purchase tracker
-- Every purchase at the auction house goes into the ledger, whichever
-- window made it: the game's own, Auctionator's, the vendor flips'. The
-- game's purchase functions are watched after they run (hooksecurefunc
-- taints nothing); a purchase counts once the server confirms it.

-- `commodity`: the price asked of the server last, not agreed to yet; `sent`:
-- the purchases agreed to, oldest first, until the server answers; `bids`:
-- the auctions bought out, by auction, until it does.
local watch = { auctions = {}, bids = {}, sent = {} }
Q.watch = watch

-- Told of each answer to a purchase agreed to: `fn(ok, c)`, `c` = { i, n, s
-- (what it cost), auctionID } (Basket.lua). A late one too. `code`: the game's
-- error, when that is what it was refused with.
local told = {}
function Q.OnAnswer(fn) told[#told + 1] = fn end
local function tell(ok, c, code)
	for _, fn in ipairs(told) do ns.Safe(fn, ok, c, code) end
end

-- What is paid for and unanswered moved: what is held is counted again.
local function moved()
	recorded = recorded + 1
	ns.HeldMoved()
end

-- The purchases agreed to and not answered, no older than Q.LATE: units by
-- item. They are as good as bought: asked for again meanwhile, the same
-- goods would be paid twice.
function Q.Unanswered()
	local out, now = {}, ns.Now()
	for _, c in ipairs(watch.sent) do if now - c.at <= Q.LATE then out[c.i] = (out[c.i] or 0) + c.n end end
	for _, b in pairs(watch.bids) do if not b.refused and now - b.at <= Q.LATE then out[b.i] = (out[b.i] or 0) + b.n end end
	return out
end
-- The gold they take once answered: still in the purse, no longer to spend.
function Q.Owed()
	local sum, now = 0, ns.Now()
	for _, c in ipairs(watch.sent) do if now - c.at <= Q.LATE then sum = sum + c.s end end
	for _, b in pairs(watch.bids) do if not b.refused and now - b.at <= Q.LATE then sum = sum + b.s end end
	return sum
end

-- Those of this moment, each as a key.
function Q.InFlight()
	local out, now = {}, ns.Now()
	for _, c in ipairs(watch.sent) do if now - c.at <= Q.LATE then out[c] = true end end
	for _, b in pairs(watch.bids) do if not b.refused and now - b.at <= Q.LATE then out[b] = true end end
	return out
end

-- Those the server never answered are let go: nothing came of them.
function Q.Expire()
	local now, any = ns.Now(), false
	for k = #watch.sent, 1, -1 do
		if now - watch.sent[k].at > Q.LATE then table.remove(watch.sent, k) any = true end
	end
	for id, b in pairs(watch.bids) do
		if now - b.at > Q.LATE then watch.bids[id] = nil any = true end
	end
	if any then moved() end
end
local function expires()
	if C_Timer and C_Timer.After then C_Timer.After(Q.LATE + 1, function() ns.Safe(Q.Expire) end) end
end

-- Auction id -> item, from any item search result the client receives.
function Q.RememberAuctions(itemKey)
	if type(itemKey) ~= "table" or not itemKey.itemID then return end
	for idx = 1, (C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0) do
		local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, idx)
		if r and r.auctionID then
			-- A row of copies of an item that does not stack: a purchase
			-- buys one of them (ns.ItemRowUnit).
			local _, each = ns.ItemRowUnit(itemKey.itemID, r.buyoutAmount or 0, r.quantity or 1)
			watch.auctions[r.auctionID] = { i = itemKey.itemID, n = each and 1 or (r.quantity or 1), buyout = r.buyoutAmount }
		end
		-- Gear on sale, suffix and all: its stats for the app's comparisons.
		if r and r.itemLink and ns.LearnStats then ns.LearnStats(r.itemLink) end
	end
end

local function hookAH(name, fn)
	if hooksecurefunc and C_AuctionHouse and type(C_AuctionHouse[name]) == "function" then
		ns.HookGame(C_AuctionHouse, name, function(...) ns.Safe(fn, ...) end)
		return true
	end
	return false
end

Q.LATE = 300 -- seconds a purchase agreed to may wait for the server's answer

Q.tracking = hookAH("StartCommoditiesPurchase", function(itemID, quantity)
	watch.commodity = { i = itemID, n = quantity }
end)
hookAH("ConfirmCommoditiesPurchase", function(itemID, quantity)
	local c = watch.commodity
	if c and c.i == itemID then
		watch.commodity = nil
		c.n, c.at, c.s = quantity or c.n, ns.Now(), c.s or 0
		watch.sent[#watch.sent + 1] = c
		moved()
		expires()
	end
end)
hookAH("PlaceBid", function(auctionID, amount)
	local a = watch.auctions[auctionID]
	-- A bid below the buyout is not a purchase yet.
	if a and type(amount) == "number" and (not a.buyout or a.buyout == 0 or amount >= a.buyout) then
		watch.bids[auctionID] = { i = a.i, n = a.n, s = amount, at = ns.Now(), auctionID = auctionID }
		moved()
		expires()
	end
end)

-- The client refused the agreement just sent for an item (ns.Blocked): the
-- price is still only asked.
function Q.Refused(itemID)
	local c = watch.sent[#watch.sent]
	if not c or c.i ~= itemID then return end
	watch.sent[#watch.sent] = nil
	c.at = nil
	watch.commodity = watch.commodity or c
	moved()
end

-- The server's answer to a purchase of goods that stack: it names none, and
-- comes in the order they were agreed to. Returns true when the purchase
-- went into the ledger. `Q.heard`: the purchase the last answer was about.
function Q.TrackCommodity(ok)
	local c = table.remove(watch.sent, 1)
	while c and ns.Now() - c.at > Q.LATE do c = table.remove(watch.sent, 1) end
	Q.heard = c
	if not c then
		-- (None agreed to: the price asked is no longer held.)
		watch.commodity = nil
		return false
	end
	if ok and c.i and c.n then
		Q.Record(c.i, c.n, c.s)
	else
		moved()
	end
	tell(ok, c)
	return ok
end

-- Records a bid the server says went through; returns it (nil when it was
-- not one of ours).
function Q.TrackAuction(auctionID)
	local b = auctionID and watch.bids[auctionID]
	if not b then return nil end
	watch.bids[auctionID] = nil
	watch.auctions[auctionID] = nil
	Q.Record(b.i, b.n, b.s)
	tell(true, b)
	return b
end

-- An error the game shows about a purchase: a bid's has no answer of its own
-- (goods that stack have: COMMODITY_PURCHASE_FAILED). The oldest it may be;
-- should it go through after all, it is still known.
function Q.BidRefused(code)
	local old
	for _, b in pairs(watch.bids) do
		if not b.refused and (not old or b.at < old.at or b.at == old.at and b.auctionID < old.auctionID) then old = b end
	end
	if not old then return end
	old.refused = true
	moved()
	tell(false, old, code)
end

-- --------------------------------------------------------------- state

-- The client may be ready (it said so, or a moment of the wait passed):
-- the search goes. Still busy WAIT_MAX seconds after the wait began: the
-- check ends, said incomplete, rather than forcing a search.
function Q.Resume()
	local w = Q.wait
	if not (Q.waiting and w) then return end
	if not Q.scanAll then
		stopWaiting()
		return
	end
	if ready() then
		stopWaiting()
		Q.SearchCurrent()
	elseif ns.Now() - w.at >= Q.WAIT_MAX then
		Q.incomplete = true
		finish()
	end
end

-- True while your auctions are being searched.
function Q.Searching()
	return Q.scanAll == true or Q.waiting == true
end

-- The searches are over: a full scan that waited for them starts (Scan.lua).
function Q.Idle()
	if ns.Scan and ns.Scan.OnQueueIdle then ns.Safe(ns.Scan.OnQueueIdle) end
end

-- ----------------------------------------------------------------- events

ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, itemID)
	taken[itemID or 0] = nil
	Q.OnCommodityResults(itemID)
end)
ns.On("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey)
	if type(itemKey) == "table" then taken[itemKey.itemID or 0] = nil end
	Q.RememberAuctions(itemKey)
	Q.OnItemResults(itemKey)
end)
ns.On("ITEM_SEARCH_RESULTS_ADDED", function(_, itemKey) Q.RememberAuctions(itemKey) end)
ns.On("COMMODITY_PRICE_UPDATED", function(_, _, total)
	if watch.commodity and type(total) == "number" then watch.commodity.s = total end
end)
ns.On("COMMODITY_PURCHASE_SUCCEEDED", function() Q.TrackCommodity(true) end)
ns.On("COMMODITY_PURCHASE_FAILED", function() Q.TrackCommodity(false) end)
ns.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(_, auctionID) Q.TrackAuction(auctionID) end)
ns.On("AUCTION_HOUSE_SHOW_ERROR", function(_, code) if ns.Auctions.ErrorFits(code, "buy") then Q.BidRefused(code) end end)
ns.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", function() ns.Safe(Q.Resume) end)
ns.On("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", function() ns.Safe(Q.OnDropped) end)
ns.On("COMMODITY_PRICE_UNAVAILABLE", function() watch.commodity = nil end)
-- A new visit: no check of it yet.
ns.On("AUCTION_HOUSE_SHOW", function() Q.checkedVisit = nil end)
ns.On("AUCTION_HOUSE_CLOSED", function()
	-- A check under way stops with the window, its wait for the client
	-- too: nothing of it is still searching at the next visit.
	stopCheck()
	Q.judged, Q.checkedVisit = {}, nil
	-- Search results go with the window; the purchases agreed to stay until
	-- answered.
	watch.auctions, watch.commodity = {}, nil
end)
