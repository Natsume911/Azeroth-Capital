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

function Q.Ledger()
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
	local basis = tonumber(d.basis)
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

-- The bargains for this character. With the app: its list (the
-- character's own when the app sent one), the gear to disenchant only
-- when this character can disenchant it and the game has not said it
-- cannot be (Disenchant.lua's D.Never: learned since the app's data was
-- made). Without: the addon's own from its scans of this house, then the
-- gear to disenchant (Disenchant.lua).
function Q.AppDeals()
	local d = ns.AppData()
	if not d then return {} end
	local mine = ns.Lists()
	local list = type(mine.deals) == "table" and mine.deals or (type(d.deals) == "table" and d.deals) or {}
	local D = ns.Disenchant
	local out = {}
	for _, l in ipairs(list) do
		if not l.de or (D and not D.Never(l.i) and D.Can(l.i) ~= false) then out[#out + 1] = l end
	end
	return out
end

function Q.OwnDeals()
	local out = {}
	for _, l in ipairs(ns.History and ns.History.Deals() or {}) do out[#out + 1] = l end
	for _, l in ipairs(ns.Disenchant and ns.Disenchant.Deals and ns.Disenchant.Deals(20) or {}) do out[#out + 1] = l end
	return out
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
	if #p.log > LOG_MAX then p.log = prune(p.log) end
	-- What is held and still to buy changed: what was kept under the stamp
	-- (the tooltip's plan) is worked out again.
	if ns.Touch then ns.Touch() end
end

local function positive(v)
	return type(v) == "number" and v == v and v > 0 and v < 1e15
end

-- Units of each item this character bought at auction since `at`.
function Q.BoughtSince(at)
	local guid = UnitGUID and UnitGUID("player")
	local out = {}
	for _, e in ipairs(Q.Log().log) do
		if (tonumber(e.at) or 0) >= at and not e.v and (not e.c or not guid or e.c == guid) then
			out[e.i] = (out[e.i] or 0) + (tonumber(e.n) or 0)
		end
	end
	return out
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
-- shopping says (the rank's cost, or what to sell first).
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
		elseif total then
			pathNote = ns.T("Per salire ", "To level ") .. total
		end
	end
	sets.pathNote = pathNote
	if not matches and #carry == 0 and #level == 0 and #ownDeals == 0 then return {}, sets end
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
			local same
			for _, e in ipairs(list) do if e.kind == "shop" and e.i == l.i then same = e end end
			if same then
				same.setNeed = same.setNeed or same.need
				same.need, same.max, same.levelNeed = same.need + n, math.min(same.max, l.max), (same.levelNeed or 0) + n
			else
				list[#list + 1] = { kind = "shop", i = l.i, name = ns.Plain(l.name) .. (l.recipe and ns.T(" (da imparare)", " (to learn)") or ""), need = n, max = l.max, level = true, recipe = l.recipe or nil }
			end
		end
	end
	-- The bargains, the gear to disenchant among them (`de`: bought to
	-- disenchant, never sold again).
	for _, l in ipairs(matches and Q.AppDeals() or ownDeals) do
		if positive(l.max) and positive(l.n) then
			local need = fits(l.n - (ledger.bought[l.i] or 0), l.max)
			if need > 0 then
				list[#list + 1] = { kind = "deal", i = l.i, name = ns.Plain(l.name), need = need, max = l.max, sell = l.sell, k = tonumber(l.k), de = l.de and true or nil }
			end
		end
	end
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
	return list, sets
end

-- Q.BuyList()'s list and Q.Ledger() as they stand, kept under the stamp
-- (ns.Memo) for the readers that ask again and again with nothing changed
-- in between (an item's tooltip, drawn several times a second). Shared
-- and read only: the list over the search builds its own.
local function buyList() return (Q.BuyList()) end
function Q.KeptBuyList()
	if not ns.Memo then return buyList() end
	return ns.Memo("queue:buy", buyList)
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
function Q.DealAsks()
	local out = {}
	if ns.AppData() and not Q.HouseMatches() then return out end
	local list = Q.BuyList()
	local ask = {}
	for _, e in ipairs(list or {}) do
		if e.kind == "deal" then ask[e.i] = (ask[e.i] or 0) + (tonumber(e.need) or 0) end
	end
	local bought = Q.Ledger().bought
	for _, l in ipairs(Q.Deals()) do
		if positive(l.n) and positive(l.max) and not out[l.i] then
			local want = math.max(0, l.n - (bought[l.i] or 0))
			local n = math.min(want, ask[l.i] or 0)
			out[l.i] = { n = want, ask = n, short = n < want }
		end
	end
	return out
end

-- First unbound, plain (no random suffix) bag slot holding the item, and
-- how many such units the bags hold.
local function findInBags(itemID)
	if not C_Container then return nil, 0 end
	local total, first = 0, nil
	for bag = 0, 5 do
		for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID == itemID and not info.isBound and ns.VariantFromLink(info.hyperlink) == "" then
				total = total + (info.stackCount or 1)
				first = first or { bag = bag, slot = slot }
			end
		end
	end
	return first, total
end
Q.FindInBags = findInBags

-- Without the app: what the bags hold that pays more at auction than at a
-- merchant, at today's price for this house, never below a floor (what a
-- merchant pays, after the cut, and four fifths of the usual price) nor
-- above a ceiling (one and a half times the usual price), and no more
-- than a day's sales when the addon knows them.
Q.FLOOR = 0.8
function Q.OwnPosts()
	local G, T = ns.Guard, ns.Terminal
	local out = {}
	if not (G and T and T.LocalStock) then return out end
	local cut = G.Cut()
	for _, l in ipairs(T.LocalStock()) do
		if l.action == "sell" then
			local ask, _, sold = G.Ask(l.i)
			local usual = ns.Usual(l.i)
			local vendor = G.VendorPrice(l.i)
			if ask and ask > 0 then
				local min = math.floor((usual or ask) * Q.FLOOR)
				if vendor and vendor > 0 then min = math.max(min, math.ceil(vendor / (1 - cut)) + 1) end
				local max = usual and math.floor(usual * ns.USUAL_CEILING + 0.5) or math.floor(ask * ns.USUAL_CEILING + 0.5)
				local n = l.n
				if sold and sold > 0 then n = math.min(n, math.max(1, math.floor(sold))) end
				if min <= ask and ask <= max then
					out[#out + 1] = { i = l.i, n = n, min = min, normal = ask, max = max, name = l.name }
				end
			end
		end
	end
	return out
end

-- The stock for the reset: one lot of each product the bags hold, posted
-- at today's price within the guard's band (the app sends no band for it).
function Q.ResetLots()
	local d = ns.AppData()
	local r = d and d.reset
	local out = {}
	if type(r) ~= "table" or type(r.lines) ~= "table" then return out end
	local G = ns.Guard
	for _, l in ipairs(r.lines) do
		local id, lots = tonumber(l.i), tonumber(l.lots) or 0
		if id and lots > 0 and G then
			local size = math.max(1, math.ceil(((tonumber(l.n) or 0) + (tonumber(l.h) or 0)) / lots))
			local ask = G.Ask(id)
			if ask and ask > 0 then
				local usual = ns.Usual and ns.Usual(id)
				local min = math.floor((usual or ask) * Q.FLOOR)
				local vendor = G.VendorPrice(id)
				if vendor and vendor > 0 then min = math.max(min, math.ceil(vendor / (1 - G.Cut())) + 1) end
				local max = math.floor((usual or ask) * (ns.USUAL_CEILING or 1.5) + 0.5)
				if min <= ask and ask <= max then
					out[#out + 1] = { i = id, n = size, min = min, normal = ask, max = max, name = l.name, reset = true }
				end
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

-- What there is to post from the bags, without touching the queue: the
-- plan's posts, today's lot of the stock for the reset; without the app,
-- what the addon's own prices say to post. What was bought to disenchant
-- is never offered (Disenchant.lua D.Held).
function Q.PostList()
	local list = {}
	local held = ns.Disenchant and ns.Disenchant.Held and ns.Disenchant.Held() or {}
	if not ns.AppData() then
		for _, l in ipairs(Q.OwnPosts()) do
			local slot, count = findInBags(l.i)
			if slot and count > 0 and not held[l.i] then
				list[#list + 1] = { kind = "post", i = l.i, name = ns.Plain(l.name), need = math.min(l.n, count), min = l.min, normal = l.normal, max = l.max }
			end
		end
		return list
	end
	-- The app's lists are for another house: nothing of them is posted here.
	if not Q.HouseMatches() then return list end
	local seen = {}
	for _, l in ipairs(ns.Lists().posts or {}) do
		local slot, count = findInBags(l.i)
		local qty = math.min(positive(l.n) and l.n or count, count)
		-- A malformed band is never posted.
		local band = positive(l.min) and positive(l.normal) and positive(l.max) and l.min <= l.normal and l.normal <= l.max
		if slot and qty > 0 and band and not held[l.i] then
			seen[l.i] = true
			list[#list + 1] = { kind = "post", i = l.i, name = ns.Plain(l.name), need = qty, min = l.min, normal = l.normal, max = l.max, k = tonumber(l.k) }
		end
	end
	-- Today's lot of the stock for the reset.
	for _, l in ipairs(Q.ResetLots()) do
		local slot, count = findInBags(l.i)
		if slot and count > 0 and not seen[l.i] and not held[l.i] then
			local qty = math.min(l.n, count)
			list[#list + 1] = { kind = "post", i = l.i, name = ns.Plain(l.name) .. ns.T(" (lotto del reset)", " (reset lot)"), need = qty, min = l.min, normal = l.normal, max = l.max, reset = true }
		end
	end
	return list
end

-- The length to post an item for: what the app worked out for it (its
-- `sell` table), else the guard's own rule (G.Duration). An id of
-- Q.DURATIONS.
function Q.AdvisedDuration(itemID, qty, price)
	local hours
	local d = ns.AppData()
	local line = d and type(d.sell) == "table" and d.sell[itemID]
	if type(line) == "table" and tonumber(line.d) then
		hours = tonumber(line.d)
	elseif ns.Guard and ns.Guard.Duration then
		local a = ns.Guard.Duration(itemID, qty, price)
		hours = a and a.best
	end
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
			list[#list + 1] = {
				kind = "cancel", i = id, auctionID = a.auctionID, need = qty, itemKey = a.itemKey,
				name = ns.Plain((C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)) or ("#" .. id)),
				mine = ns.OwnUnitPrice(a.buyoutAmount, qty), buyout = a.buyoutAmount,
			}
		end
	end
	return list
end

-- The list of your auctions to check, built again: a search under way on
-- the old one stops (no search starts here).
function Q.BuildCancel()
	Q.mode, Q.scanAll, Q.waiting = "cancel", false, false
	Q.entries, Q.index = Q.CancelList(), 1
end

-- Your auctions arrived or changed (the client answers a query, a sale, a
-- cancellation): the list follows, keeping what was checked.
function Q.OnOwnedAuctions()
	if Q.mode ~= "cancel" or Q.scanAll then return end
	local checked = {}
	for _, e in ipairs(Q.entries) do
		if e.auctionID then checked[e.auctionID] = e end
	end
	local index = Q.index
	Q.BuildCancel()
	for _, e in ipairs(Q.entries) do
		local old = checked[e.auctionID]
		if old then e.results, e.competitor, e.undercut, e.hold = old.results, old.competitor, old.undercut, old.hold end
	end
	Q.index = math.max(1, math.min(index, #Q.entries))
	-- The Auctions tab opened before your auctions arrived: they are
	-- checked now (NativeAuction.lua).
	if ns.OnOwnedArrived then ns.Safe(ns.OnOwnedArrived) end
end

-- ------------------------------------------------------------- searching

local function sorts()
	if Enum and Enum.AuctionHouseSortOrder then
		return { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } }
	end
	return {}
end

-- `force`: send even if the client still reports its message system busy
-- (it is asked again after the wait, and a dropped query is retried).
function Q.SearchCurrent(force)
	local e = Q.Current()
	if not e or not C_AuctionHouse then return false end
	if not force and C_AuctionHouse.IsThrottledMessageSystemReady and not C_AuctionHouse.IsThrottledMessageSystemReady() then
		-- Busy (another addon's scan, the game's own queries): wait for the
		-- client to say it is ready, or two seconds, then go on by itself.
		Q.waiting = true
		if C_Timer and C_Timer.After then C_Timer.After(2, function() ns.Safe(Q.Resume) end) end
		return true
	end
	Q.waiting = false
	e.key = e.itemKey or (C_AuctionHouse.MakeItemKey and C_AuctionHouse.MakeItemKey(e.i)) or { itemID = e.i }
	e.results = nil
	C_AuctionHouse.SendSearchQuery(e.key, sorts(), true)
	return true
end

-- The next auction not searched yet, after a moment; once all are, only
-- the undercut ones worth cancelling stay, the biggest gap first.
local function continueScan()
	if not Q.scanAll then return end
	for idx = Q.index + 1, #Q.entries do
		if Q.entries[idx].results == nil then
			Q.index = idx
			if C_Timer and C_Timer.After then
				C_Timer.After(0.25, function()
					if not Q.SearchCurrent() then Q.scanAll = false end
				end)
			else
				Q.SearchCurrent()
			end
			return
		end
	end
	Q.scanAll = false
	local undercut = {}
	for _, e in ipairs(Q.entries) do
		if e.undercut and not e.hold then undercut[#undercut + 1] = e end
	end
	table.sort(undercut, function(a, b) return (a.mine - a.competitor) > (b.mine - b.competitor) end)
	Q.entries, Q.index = undercut, 1
	-- The app's undercut notices are answered for this session.
	Q.checkedAt = ns.Now()
	Q.Idle()
end

-- Searches every auction of the list in a row, one search an item: the
-- answer serves every auction of that item (continueScan skips those it
-- already answered). Searches are not restricted: the Auctions tab starts
-- them by itself when it opens.
function Q.CheckAll()
	if #Q.entries == 0 then return false end
	Q.scanAll = true
	Q.index = 1
	for _, e in ipairs(Q.entries) do e.results, e.retried = nil, nil end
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
		e.hold = Q.Hold(e.i, competitor, e.ahead)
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
-- market value) or "soon" (the units others sell under yours, `ahead`,
-- are no more than a quarter of a day's sales: they sell soon anyway).
-- Also the floor and the sales a day. The Auctions tab's labels say the
-- same (NativeAuction.lua).
function Q.Hold(itemID, competitor, ahead)
	local market, _, sold = ns.GetPrice(itemID)
	local floor = market and math.floor(market * 0.75) or nil
	for _, l in ipairs(ns.Lists().posts or {}) do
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
			rows[#rows + 1] = { unit = math.floor(r.buyoutAmount / qty), qty = qty, own = own, alt = alt, seller = seller, auctionID = r.auctionID, buyout = r.buyoutAmount, link = r.itemLink }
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

-- Two item keys of the same item, level, suffix and pet (a missing field
-- reads as 0): the auctions one search answers.
local function sameKey(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return false end
	for _, f in ipairs({ "itemID", "itemLevel", "itemSuffix", "battlePetSpeciesID" }) do
		if (tonumber(a[f]) or 0) ~= (tonumber(b[f]) or 0) then return false end
	end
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

function Q.OnCommodityResults(itemID)
	local e = Q.Current()
	if not e or e.i ~= itemID then return end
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

local watch = { auctions = {}, bids = {} }
Q.watch = watch

-- Auction id -> item, from any item search result the client receives.
function Q.RememberAuctions(itemKey)
	if type(itemKey) ~= "table" or not itemKey.itemID then return end
	for idx = 1, (C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0) do
		local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, idx)
		if r and r.auctionID then
			watch.auctions[r.auctionID] = { i = itemKey.itemID, n = r.quantity or 1, buyout = r.buyoutAmount }
		end
		-- Gear on sale, suffix and all: its stats for the app's comparisons.
		if r and r.itemLink and ns.LearnStats then ns.LearnStats(r.itemLink) end
	end
end

local function hookAH(name, fn)
	if hooksecurefunc and C_AuctionHouse and type(C_AuctionHouse[name]) == "function" then
		hooksecurefunc(C_AuctionHouse, name, function(...) ns.Safe(fn, ...) end)
		return true
	end
	return false
end

Q.tracking = hookAH("StartCommoditiesPurchase", function(itemID, quantity)
	watch.commodity = { i = itemID, n = quantity }
end)
hookAH("ConfirmCommoditiesPurchase", function(itemID, quantity)
	local c = watch.commodity
	if c and c.i == itemID then
		c.n, c.confirmed = quantity or c.n, true
	end
end)
hookAH("PlaceBid", function(auctionID, amount)
	local a = watch.auctions[auctionID]
	-- A bid below the buyout is not a purchase yet.
	if a and type(amount) == "number" and (not a.buyout or a.buyout == 0 or amount >= a.buyout) then
		watch.bids[auctionID] = { i = a.i, n = a.n, s = amount }
	end
end)

-- Returns true when the purchase went into the ledger.
function Q.TrackCommodity(ok)
	local c = watch.commodity
	watch.commodity = nil
	if ok and c and c.confirmed and c.i and c.n then
		Q.Record(c.i, c.n, c.total or 0)
		return true
	end
	return false
end

-- Records a bid the server says went through; returns it (nil when it was
-- not one of ours).
function Q.TrackAuction(auctionID)
	local b = auctionID and watch.bids[auctionID]
	if not b then return nil end
	watch.bids[auctionID] = nil
	watch.auctions[auctionID] = nil
	Q.Record(b.i, b.n, b.s)
	return b
end

-- --------------------------------------------------------------- state

-- The client is ready again (or the wait is over): repeat the search.
function Q.Resume()
	if not Q.waiting then return end
	Q.waiting = false
	Q.SearchCurrent(true)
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

ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, itemID) Q.OnCommodityResults(itemID) end)
ns.On("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey)
	Q.RememberAuctions(itemKey)
	Q.OnItemResults(itemKey)
end)
ns.On("ITEM_SEARCH_RESULTS_ADDED", function(_, itemKey) Q.RememberAuctions(itemKey) end)
ns.On("COMMODITY_PRICE_UPDATED", function(_, _, total)
	if watch.commodity and type(total) == "number" then watch.commodity.total = total end
end)
ns.On("COMMODITY_PURCHASE_SUCCEEDED", function() Q.TrackCommodity(true) end)
ns.On("COMMODITY_PURCHASE_FAILED", function() Q.TrackCommodity(false) end)
ns.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(_, auctionID) Q.TrackAuction(auctionID) end)
ns.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", function() ns.Safe(Q.Resume) end)
-- A query the client dropped for being too fast: wait and send it again.
ns.On("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", function()
	if Q.Current() and Q.Current().results == nil then Q.waiting = true end
end)
ns.On("COMMODITY_PRICE_UNAVAILABLE", function() watch.commodity = nil end)
ns.On("AUCTION_HOUSE_CLOSED", function()
	Q.scanAll = false
	-- Search results go with the window; bids sent stay until answered.
	watch.auctions, watch.commodity = {}, nil
end)
