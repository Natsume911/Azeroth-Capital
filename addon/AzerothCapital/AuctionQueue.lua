-- Azeroth Capital — auction house queues (logic; the panel is AuctionUI.lua).
--
--   buy    : shopping list and bargains exported by the app, bought only at
--            or below the price ceiling the app computed, within a session
--            spending limit;
--   post   : goods in the bags, posted one copper under the cheapest
--            competitor, never below the minimum nor above the maximum;
--   cancel : own auctions that cheaper competitors have undercut.
--
-- Searching is a normal query. Buying, posting and cancelling are
-- restricted by the game to hardware events: each one happens only inside
-- the click handler of the optional panel's button, one game action per
-- click. Nothing here loops over restricted calls or acts on its own. With
-- the panels off (the default) the lists feed the game's own window
-- (NativeAuction.lua: the chips, the sell window's price, the corners) and
-- the Auctions tab's quiet check of your auctions; the game's buttons act.

local _, ns = ...
local Q = {}
ns.Queue = Q

Q.mode = "buy"
Q.entries = {}
Q.index = 1
Q.spent = 0
Q.budget = 0
Q.status = ""
Q.pending = nil     -- purchase in progress
Q.postWarning = nil -- last post, kept in case the game asks to confirm it

-- Seconds, for how long ago something happened within a session.
local function clock()
	return (GetTime and GetTime()) or ns.Now()
end
Q.scanAll = false   -- cancel mode: checking every auction in a row

-- Auction durations of this client: 1 = short, 2 = medium, 3 = long.
Q.DURATIONS = { { id = 1, hours = 2 }, { id = 2, hours = 8 }, { id = 3, hours = 24 } }
Q.duration = 3

local function setStatus(text)
	Q.status = text
	if ns.OnQueueChanged then ns.OnQueueChanged() end
end
Q.SetStatus = setStatus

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

-- Why the app's lists do not apply here, in a sentence (nil when they do).
local function wrongHouseText()
	local ok, exported, here = Q.HouseMatches()
	if ok then return nil end
	local other, mine = Q.OtherEconomy()
	if other then
		return string.format(ns.T("I prezzi esportati sono di %s, ma questo personaggio è su %s: nell'app passa al mercato %s (c'è un pulsante nella Dashboard), poi Sincronizza nel terminale.",
			"The exported prices are for %s, but this character is on %s: in the app switch to the %s market (there is a button on the Dashboard), then Sync in the terminal."), other, mine, mine:upper())
	elseif exported then
		return string.format(ns.T("I prezzi esportati sono della casa %s, ma sei alla casa %s: esporta dall'app per questa casa, poi Sincronizza nel terminale.",
			"The exported prices are for the %s house, but you are at the %s house: export from the app for this house, then Sync in the terminal."),
			houseName(exported), houseName(here))
	end
	return ns.T("Nessun dato dall'app.", "No data from the app.")
end

local function wrongHouse()
	local text = wrongHouseText()
	if not text then return false end
	Q.entries, Q.index = {}, 1
	setStatus(text)
	return true
end

-- A list rebuilt stops whatever was being searched on the old one, and
-- counts (the panel moves on only from a list it opened itself).
Q.builds = 0
local function stopSearching(keep)
	Q.scanAll, Q.probing, Q.waiting = false, nil, false
	if not keep then Q.builds = Q.builds + 1 end
end

-- ------------------------------------------------------------- building

-- What was bought that the app's list does not know about yet. The app
-- exports `basis`, the newest save of this addon it had imported: every
-- purchase up to then is already in its list (bags, bank, mail, or
-- purchases still on their way). Purchases after it are subtracted here,
-- across tabs, visits and reloads. They arrive by mail, so the bags alone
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
-- A purchase at the auction house keeps the house it was made at, the
-- number of the app's advice its line was (`k`) and, for gear bought to
-- disenchant, `de` (never offered for sale afterwards).
function Q.Record(itemID, quantity, copper, vendor)
	local p = Q.Log()
	local c = ns.Char()
	local entry = { at = ns.Now(), c = c and c.guid, i = itemID, n = quantity, s = copper, v = vendor or nil }
	if not vendor then
		entry.h = ns.CurrentHouse and ns.CurrentHouse() == "neutral" and "n" or "f"
		local e = Q.Current()
		if e and e.i == itemID and e.k then entry.k = e.k end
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

-- The Buy tab's lines, worked out without touching the queue: the list,
-- the session's budget and what it already spent, the status line, and the
-- plan's sets (Sets.lua). With Auctionator's list chosen for buying, the
-- plan's lines are bought there and the panel keeps the rest; `all`: every
-- line all the same (the shopping chips over the game's search show the
-- whole list).
--
-- The plan's lines come by complete sets, grouped by craft; the path's,
-- the bargains and the trades to carry follow, within the gold the sets
-- leave of what there is to spend once the plan's reserve is kept.
function Q.BuyList(all)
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
	if not matches and #carry == 0 and #level == 0 and #ownDeals == 0 then
		if pathNote then return {}, 0, 0, pathNote .. ".", sets end
		if alone then
			return {}, 0, 0, ns.T("Niente da comprare adesso. Le occasioni arrivano dalle tue scansioni dopo qualche giorno.",
				"Nothing to buy right now. Bargains come from your scans after a few days."), sets
		end
		return {}, 0, 0, wrongHouseText(), sets
	end
	local d = ns.AppData()
	local ledger = Q.Ledger()
	local list, budget = {}, 0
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
	-- The plan's lines go to Auctionator's list when the player chose it.
	local planHere = all or not (ns.AuctionUI and ns.AuctionUI.BuyWithAuctionator and ns.AuctionUI.BuyWithAuctionator())
	if matches and planHere then
		-- Complete sets, a craft's reagents together; an older app's lines
		-- one by one. (The app already counted bags, bank and mail.)
		for _, e in ipairs(ns.Sets and ns.Sets.All(sets) or {}) do
			if not e.vendor and positive(e.max) and e.need > 0 then
				budget = budget + e.need * e.max
				list[#list + 1] = e
			end
		end
	end
	-- The path's lines (an item the plan buys too is one line, at the lower
	-- ceiling). A recipe to learn says what it is.
	for _, l in ipairs(level) do
		local n = fits(l.n, l.max)
		if n > 0 then
			budget = budget + n * l.max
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
	for _, l in ipairs(matches and planHere and Q.AppDeals() or ownDeals) do
		if positive(l.max) and positive(l.n) then
			local need = fits(l.n - (ledger.bought[l.i] or 0), l.max)
			if need > 0 then
				budget = budget + need * l.max
				list[#list + 1] = { kind = "deal", i = l.i, name = ns.Plain(l.name), need = need, max = l.max, sell = l.sell, k = tonumber(l.k), de = l.de and true or nil }
			end
		end
	end
	-- To buy here and sell at another house (an item already on the list
	-- keeps its line: one purchase, one ceiling).
	local gain = 0
	for _, l in ipairs(carry) do
		local same
		for _, e in ipairs(list) do if e.i == l.i then same = e end end
		local need = not same and fits(l.n - (ledger.bought[l.i] or 0), l.max) or 0
		if need > 0 then
			budget = budget + need * l.max
			gain = gain + (tonumber(l.p) or 0)
			list[#list + 1] = { kind = "carry", i = l.i, name = ns.Plain(l.name), need = need, max = l.max, sell = l.sell, to = l.to, profit = tonumber(l.p), days = tonumber(l.d), k = tonumber(l.k) }
		end
	end
	local status
	if alone then
		status = #list > 0 and string.format(ns.T("%d oggetti da comprare, al massimo %s.", "%d items to buy, at most %s."), #list, ns.Money(budget))
			or ns.T("Quello che c'era da comprare è fatto.", "What there was to buy is done.")
	elseif not matches and #carry == 0 then
		-- Only a path's shopping: no app, or its lists are for another house.
		status = string.format(ns.T("%d oggetti del percorso della professione da comprare, al massimo %s in totale.", "%d items of the profession's path to buy, at most %s in total."), #list, ns.Money(budget))
	elseif not matches then
		status = #list > 0
			and string.format(ns.T("%d oggetti da comprare qui e rivendere alla casa %s: al massimo %s, guadagno atteso %s.", "%d items to buy here and sell at the %s house: at most %s, expected profit %s."),
				#list, houseName(exported), ns.Money(budget), ns.Money(gain))
			or string.format(ns.T("Quello che c'era da comprare qui per la casa %s è fatto.", "What there was to buy here for the %s house is done."), houseName(exported))
	elseif #list > 0 then
		status = string.format(ns.T("%d oggetti da comprare, al massimo %s in totale.", "%d items to buy, at most %s in total."), #list, ns.Money(budget))
	elseif not planHere then
		status = string.format(ns.T("Il piano si compra con la lista di Auctionator «%s».", "The plan is bought with Auctionator's list “%s”."), ns.Auctionator.SHOP[ns.T(1, 2)])
	else
		status = ns.T("Niente da comprare.", "Nothing to buy.")
	end
	-- A batch held back says why, after the rest.
	local why = matches and ns.Sets and ns.Sets.WhyLine(sets)
	if why then status = status .. " " .. why .. "." end
	if pathNote then status = status .. " " .. pathNote .. "." end
	return list, budget, ledger.spent, status, sets
end

-- Q.BuyList(true)'s list and Q.Ledger() as they stand, kept under the
-- stamp (ns.Memo) for the readers that ask again and again with nothing
-- changed in between (an item's tooltip, drawn several times a second).
-- Shared and read only: the queue and the chips build lists of their own.
local function buyList() return (Q.BuyList(true)) end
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
	local list = Q.BuyList(true)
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

function Q.BuildBuy()
	Q.mode, Q.postWarning, Q.skip = "buy", nil, nil
	stopSearching()
	local list, budget, spent, status = Q.BuyList()
	Q.entries, Q.index, Q.budget, Q.spent = list, 1, budget, spent
	setStatus(status or "")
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

-- The stock for the reset: one lot a day of each product the bags hold,
-- posted at today's price within the guard's band (the app sends no band
-- for it). `posted[item]` is the day its last lot went up.
local function today() return math.floor(ns.Now() / 86400) end
function Q.ResetLots()
	local d = ns.AppData()
	local r = d and d.reset
	local out = {}
	if type(r) ~= "table" or type(r.lines) ~= "table" then return out end
	local c = ns.Char and ns.Char()
	local posted = c and type(c.resetLots) == "table" and c.resetLots or {}
	local G = ns.Guard
	for _, l in ipairs(r.lines) do
		local id, lots = tonumber(l.i), tonumber(l.lots) or 0
		if id and lots > 0 and posted[id] ~= today() and G then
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

-- A lot of the stock for the reset went up: the next one tomorrow.
function Q.MarkResetLot(itemID)
	local c = ns.Char and ns.Char()
	if not c then return end
	c.resetLots = type(c.resetLots) == "table" and c.resetLots or {}
	c.resetLots[itemID] = today()
	-- Days gone are forgotten.
	for id, day in pairs(c.resetLots) do
		if type(day) ~= "number" or day < today() - 8 then c.resetLots[id] = nil end
	end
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

-- The Sell tab's lines without touching the queue, and its status line.
-- What was bought to disenchant is never offered (Disenchant.lua D.Held).
function Q.PostList()
	local list = {}
	local held = ns.Disenchant and ns.Disenchant.Held and ns.Disenchant.Held() or {}
	if not ns.AppData() then
		for _, l in ipairs(Q.OwnPosts()) do
			local slot, count = findInBags(l.i)
			if slot and count > 0 and not held[l.i] then
				list[#list + 1] = { kind = "post", i = l.i, name = ns.Plain(l.name), need = math.min(l.n, count), min = l.min, normal = l.normal, max = l.max, advised = Q.AdvisedDuration(l.i, math.min(l.n, count), l.normal) }
			end
		end
		return list, #list > 0 and string.format(ns.T("%d oggetti dalle borse, al prezzo di oggi.", "%d items from your bags, at today's price."), #list)
			or ns.T("Niente da mettere all'asta: nelle borse nulla rende di più all'asta che al mercante.", "Nothing to post: nothing in your bags pays more at auction than at a merchant.")
	end
	local wrong = wrongHouseText()
	if wrong then return list, wrong end
	local seen = {}
	for _, l in ipairs(ns.Lists().posts or {}) do
		local slot, count = findInBags(l.i)
		local qty = math.min(positive(l.n) and l.n or count, count)
		-- A malformed band is never posted.
		local band = positive(l.min) and positive(l.normal) and positive(l.max) and l.min <= l.normal and l.normal <= l.max
		if slot and qty > 0 and band and not held[l.i] then
			seen[l.i] = true
			list[#list + 1] = { kind = "post", i = l.i, name = ns.Plain(l.name), need = qty, min = l.min, normal = l.normal, max = l.max, k = tonumber(l.k), advised = Q.AdvisedDuration(l.i, qty, l.normal) }
		end
	end
	-- Today's lot of the stock for the reset.
	for _, l in ipairs(Q.ResetLots()) do
		local slot, count = findInBags(l.i)
		if slot and count > 0 and not seen[l.i] and not held[l.i] then
			local qty = math.min(l.n, count)
			list[#list + 1] = { kind = "post", i = l.i, name = ns.Plain(l.name) .. ns.T(" (lotto del reset)", " (reset lot)"), need = qty, min = l.min, normal = l.normal, max = l.max, reset = true, advised = Q.AdvisedDuration(l.i, qty, l.normal) }
		end
	end
	return list, #list > 0 and string.format(ns.T("%d oggetti da mettere all'asta.", "%d items to post."), #list)
		or ns.T("Niente da mettere all'asta: nessun oggetto della lista è nelle borse.", "Nothing to post: no listed item is in your bags.")
end

function Q.BuildPost()
	Q.mode, Q.postWarning = "post", nil
	stopSearching()
	local list, status = Q.PostList()
	Q.entries, Q.index = list, 1
	setStatus(status)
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

-- The length the current post goes up for: the one chosen on the panel
-- for it, else the one advised, else the last chosen.
function Q.DurationFor(e)
	return (e and (e.duration or e.advised)) or Q.duration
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
	return list, #list > 0 and string.format(ns.T("%d aste attive da controllare.", "%d active auctions to check."), #list)
		or ns.T("Nessuna asta attiva in questa casa d'aste.", "No active auctions at this auction house.")
end

-- `keep`: the same list again (our auctions arrived), not a new one.
function Q.BuildCancel(keep)
	Q.mode, Q.postWarning = "cancel", nil
	stopSearching(keep)
	local list, status = Q.CancelList()
	Q.entries, Q.index = list, 1
	setStatus(status)
end

-- Our auctions arrived or changed (the client answers a query, a sale, a
-- cancellation): the Undercut list follows, keeping what was checked.
function Q.OnOwnedAuctions()
	if Q.mode ~= "cancel" then
		if ns.OnOwnedArrived then ns.Safe(ns.OnOwnedArrived) end
		return
	end
	if Q.scanAll or Q.Busy() then return end
	local checked = {}
	for _, e in ipairs(Q.entries) do
		if e.auctionID then checked[e.auctionID] = e end
	end
	local index = Q.index
	Q.BuildCancel(true)
	for _, e in ipairs(Q.entries) do
		local old = checked[e.auctionID]
		if old then e.results, e.competitor, e.undercut, e.hold = old.results, old.competitor, old.undercut, old.hold end
	end
	Q.index = math.max(1, math.min(index, #Q.entries))
	if ns.OnQueueChanged then ns.OnQueueChanged() end
	-- The tab opened before our auctions arrived: they are checked now.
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
		setStatus(ns.T("La casa d'aste è occupata: riprendo da solo appena è pronta…", "The auction house is busy: resuming by itself as soon as it is ready…"))
		if C_Timer and C_Timer.After then C_Timer.After(2, function() ns.Safe(Q.Resume) end) end
		return true
	end
	Q.waiting = false
	e.key = e.itemKey or (C_AuctionHouse.MakeItemKey and C_AuctionHouse.MakeItemKey(e.i)) or { itemID = e.i }
	e.results = nil
	C_AuctionHouse.SendSearchQuery(e.key, sorts(), true)
	setStatus(string.format(ns.T("Cerco %s…", "Searching %s…"), tostring(e.name)))
	return true
end

-- ---------------------------------------------------------- live margins
-- The app's plan is made from prices an hour old or more. After the
-- materials, the products of the planned crafts are searched too: with
-- both books in hand each craft is priced again as it stands right now,
-- and what is bought only for crafts that would lose money is left.
-- Searches are not restricted actions; nothing is bought here.

-- The planned crafts still to make, with their product.
function Q.Products()
	local out, seen = {}, {}
	for _, line in ipairs((ns.AppData() and ns.Lists().crafts) or {}) do
		local sch = ns.db.schematics and ns.db.schematics[line.spell]
		local n = tonumber(line.n) or 0
		local left = n - (ns.CraftQueue and ns.CraftQueue.Done(line.spell) or 0)
		if sch and sch.out and left > 0 and not seen[line.spell] then
			seen[line.spell] = true
			out[#out + 1] = { spell = line.spell, i = sch.out, n = left, name = ns.Plain(line.name or sch.name or ""), plan = (tonumber(line.profit) and n > 0) and line.profit / n or nil }
		end
	end
	return out
end

-- Each of them at the prices known now (the books just searched first):
-- `now` is the profit of one craft, nil when a price is missing.
function Q.Margins()
	local out = {}
	for _, p in ipairs(Q.Products()) do
		local v = ns.CraftQueue and ns.CraftQueue.Value and ns.CraftQueue.Value(p.spell)
		out[#out + 1] = { spell = p.spell, name = p.name, n = p.n, plan = p.plan, now = v and v.profit or nil }
	end
	return out
end

local PROBE_WAIT = 3 -- seconds a product's search may take before the next press goes on

-- The plan's sets again, with what the searches found and what was bought
-- since: a set line's quantity follows them, and a line whose craft no
-- longer fits (a reagent gone from under its ceiling, the gold, a craft at
-- a loss now: `Q.skip`) is held back with the reason.
function Q.RefreshSets()
	if not (ns.Sets and Q.mode == "buy") then return nil end
	local sets = ns.Sets.Compute({ skip = Q.skip })
	local now = {}
	for _, l in ipairs(sets.lines) do if not l.vendor then now[l.i] = l end end
	for _, e in ipairs(Q.entries) do
		if e.set then
			local l, level = now[e.i], e.levelNeed or 0
			if l then
				e.need, e.uses, e.cost, e.loss, e.held = l.need + level, l.uses, l.cost, nil, nil
				e.setNeed = level > 0 and l.need or nil
			else
				e.need, e.setNeed = level, level > 0 and 0 or nil
				if level == 0 then
					local spell = e.uses and e.uses[1] and e.uses[1].batch.spell
					for _, b in ipairs(sets.batches) do
						if b.spell == spell then e.loss = ns.Sets.WhyNot(b) end
					end
					e.loss, e.held = e.loss or ns.T("materiali incompleti", "set incomplete"), true
				end
			end
		end
	end
	return sets
end

local probeNext

-- The whole list is searched: what can be bought within its ceiling first
-- (the biggest spend first), lines with nothing under it after, and last
-- what is not worth buying at today's prices.
local function finishBuy()
	Q.scanAll, Q.probing = false, nil
	local margins = Q.HouseMatches() and Q.Margins() or {}
	Q.margins = { at = ns.Now(), list = margins }
	local losing, gaining, names = {}, 0, {}
	Q.skip = {}
	for _, m in ipairs(margins) do
		if m.now and m.now < 0 then
			losing[m.spell] = true
			Q.skip[m.spell] = ns.T("in perdita adesso", "at a loss right now")
			names[#names + 1] = string.format("%s (-%s)", m.name, ns.Money(-m.now))
		elseif m.now then
			gaining = gaining + 1
		end
	end
	-- The sets with what the searches found: a craft at a loss now, or one
	-- whose reagent is gone from under its ceiling, is held back whole.
	Q.RefreshSets()
	-- Who uses each material: one bought only for losing crafts is left.
	local users = {}
	for _, m in ipairs(margins) do
		local sch = ns.db.schematics[m.spell]
		for _, r in ipairs(sch and sch.r or {}) do
			local u = users[r[1]] or { all = 0, losing = 0 }
			u.all = u.all + 1
			if losing[m.spell] then u.losing, u.name = u.losing + 1, m.name end
			users[r[1]] = u
		end
	end
	local ready, none, left, sets = {}, {}, {}, {}
	for _, e in ipairs(Q.entries) do
		if e.kind == "shop" and not e.set then
			local u = users[e.i]
			e.loss = (u and u.all > 0 and u.losing == u.all) and string.format(ns.T("solo per %s, ora in perdita", "only for %s, at a loss now"), u.name) or nil
		end
		if e.loss or e.need <= 0 then
			left[#left + 1] = e
		elseif (e.available or 0) > 0 then
			-- The plan's sets keep their order, a craft's reagents together.
			if e.set then sets[#sets + 1] = e else ready[#ready + 1] = e end
		else
			none[#none + 1] = e
		end
	end
	table.sort(ready, function(a, b) return a.need * a.max > b.need * b.max end)
	for k = #sets, 1, -1 do table.insert(ready, 1, sets[k]) end
	local n = #ready
	for _, e in ipairs(none) do ready[#ready + 1] = e end
	for _, e in ipairs(left) do ready[#ready + 1] = e end
	Q.entries, Q.index = ready, 1
	local text = string.format(ns.T("%d righe da comprare entro il prezzo massimo, %d senza offerte buone oggi.", "%d lines to buy within their ceiling, %d with no good offer today."), n, #none)
	if #names > 0 then
		local warn = string.format(ns.T("In perdita adesso: %s.", "At a loss right now: %s."), table.concat(names, ", "))
		if #left > 0 then warn = warn .. string.format(ns.T(" I %d materiali solo per loro non si comprano.", " The %d materials only for them are not bought."), #left) end
		text = text .. " " .. warn
	elseif gaining > 0 then
		text = text .. " " .. (gaining == 1 and ns.T("Margini controllati adesso: 1 creazione del piano in guadagno.", "Margins checked right now: 1 planned craft still pays.")
			or string.format(ns.T("Margini controllati adesso: %d creazioni del piano in guadagno.", "Margins checked right now: %d planned crafts still pay."), gaining))
	end
	setStatus(text)
	Q.Idle()
end

-- Searches the next product; the answer comes back through the search
-- events.
probeNext = function()
	local p = Q.probing
	if not p then return end
	p.index = p.index + 1
	local item = p.list[p.index]
	if not item then return finishBuy() end
	p.item, p.sent = item.i, ns.Now()
	-- A book of this product searched a moment ago is still good.
	local live = ns.Guard and ns.Guard.live[item.i]
	if live and ns.Now() - live.at < 60 then return probeNext() end
	local key = (C_AuctionHouse.MakeItemKey and C_AuctionHouse.MakeItemKey(item.i)) or { itemID = item.i }
	C_AuctionHouse.SendSearchQuery(key, sorts(), true)
	setStatus(string.format(ns.T("Controllo i margini: %s (%d di %d)…", "Checking the margins: %s (%d of %d)…"), item.name, p.index, #p.list))
	-- A search with no answer does not hold the list: after a few seconds
	-- the check goes on by itself (searching needs no click).
	if C_Timer and C_Timer.After then
		local sent = p.sent
		C_Timer.After(PROBE_WAIT + 1, function()
			if Q.probing == p and p.item == item.i and p.sent == sent and ns.Now() - sent >= PROBE_WAIT then ns.Safe(probeNext) end
		end)
	end
end

-- A search answered while the products are being checked.
function Q.OnProbeResult(itemID, rows, commodity)
	local p = Q.probing
	if not p or p.item ~= itemID then return false end
	if ns.Guard then ns.Guard.Remember(itemID, rows, commodity) end
	p.item = nil
	if C_Timer and C_Timer.After then C_Timer.After(0.25, function() ns.Safe(probeNext) end) else probeNext() end
	return true
end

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
	if Q.mode == "buy" then
		-- The materials are searched: now the products of the planned
		-- crafts, then the margins as they stand.
		-- (At another house than the plan's there are no margins to
		-- check: its crafts are sold at home.)
		Q.probing = { list = Q.HouseMatches() and Q.Products() or {}, index = 0 }
		return probeNext()
	end
	Q.scanAll = false
	if Q.mode == "post" then
		-- Every product priced: those to post first, those better kept
		-- (competition under their floor) at the end.
		local ready, wait = {}, {}
		for _, e in ipairs(Q.entries) do
			if e.price then ready[#ready + 1] = e else wait[#wait + 1] = e end
		end
		for _, e in ipairs(wait) do ready[#ready + 1] = e end
		Q.entries, Q.index = ready, 1
		local n = #ready - #wait
		local first = Q.Current()
		setStatus((#wait > 0
			and string.format(ns.T("%d da mettere all'asta; %d meglio aspettare (concorrenza sotto il tuo minimo).", "%d to post; %d better kept (competition under your floor)."), n, #wait)
			or string.format(ns.T("%d da mettere all'asta, ognuno appena sotto il più economico.", "%d to post, each just under the cheapest."), n))
			.. (first and first.detail and (" " .. first.detail) or ""))
		Q.Idle()
		return
	end
	-- Done: keep only the undercut auctions worth cancelling, biggest gap
	-- first.
	local undercut, held = {}, 0
	for _, e in ipairs(Q.entries) do
		if e.undercut and not e.hold then undercut[#undercut + 1] = e end
		if e.hold then held = held + 1 end
	end
	table.sort(undercut, function(a, b) return (a.mine - a.competitor) > (b.mine - b.competitor) end)
	Q.entries, Q.index = undercut, 1
	-- The app's undercut notices are answered for this session.
	Q.checkedAt = ns.Now()
	if #undercut > 0 then
		setStatus(string.format(ns.T("%d tue aste hanno qualcuno sotto di te: annullale un clic alla volta.", "%d auctions undercut: cancel them one click at a time."), #undercut)
			.. (held > 0 and string.format(ns.T(" Altre %d meglio lasciarle (annullare perde il deposito).", " %d more are better left (cancelling loses the deposit)."), held) or ""))
	elseif held > 0 then
		setStatus(string.format(ns.T("%d tue aste hanno qualcuno sotto di te, ma conviene lasciarle: ripubblicare andrebbe sotto il minimo o le unità più economiche si vendono presto.", "%d auctions undercut, but better left: a repost would go below the floor, or the cheaper units sell soon."), held))
	else
		setStatus(ns.T("Tutte le tue aste sono le più economiche.", "All your auctions are the cheapest."))
	end
	Q.Idle()
end

-- Searches every line in a row: every material on the Buy tab (as
-- Auctionator searches a whole shopping list), every product's lowest price
-- on the Sell tab, every own auction on the Undercut tab. Searches are not
-- restricted: the panel starts them by itself when a tab opens; buying,
-- posting and cancelling stay one click per action.
function Q.CheckAll()
	if #Q.entries == 0 or Q.pending then return false end
	Q.scanAll, Q.probing = true, nil
	Q.index = 1
	for _, e in ipairs(Q.entries) do e.results = nil end
	local ok = Q.SearchCurrent()
	if not ok then Q.scanAll = false end
	return ok
end

-- Normalised result rows: { unit, qty, own, alt, seller, auctionID, buyout }
local function analyse(e, rows)
	table.sort(rows, function(a, b) return a.unit < b.unit end)
	e.results = rows
	-- The cheapest listing that is not yours. To post or to check your
	-- auctions, your other characters' listings (`alt`) are no competition
	-- either: never under them, never undercut by them.
	local selling = e.kind == "post" or e.kind == "cancel"
	local competitor, seller
	for _, r in ipairs(rows) do
		if not r.own and not (selling and r.alt) then competitor, seller = r.unit, r.seller break end
	end
	e.competitor, e.seller = competitor, seller
	if e.kind == "shop" or e.kind == "deal" or e.kind == "carry" then
		local units = 0
		for _, r in ipairs(rows) do
			if r.unit <= e.max and not r.own then units = units + r.qty end
		end
		e.available, e.cheapest = units, competitor
		if e.kind == "deal" and not e.de and ns.Guard then
			-- A bargain is one while the item still sells for more: not when
			-- the price everyone asks has come down to it, nor when the next
			-- listing up nets no more than the ceiling.
			local levels, total = ns.Guard.Levels(rows)
			local book = ns.Guard.Book(levels, total, { commodity = e.commodity })
			local cut, above = ns.Guard.Cut(), nil
			for _, r in ipairs(rows) do
				if not r.own and r.unit > e.max then above = r.unit break end
			end
			local fallen = book and book.real and book.total >= 20 and book.real <= e.max and book.real
			local thin = above and math.floor(above * (1 - cut)) <= e.max and above
			e.loss = (fallen or thin) and string.format(ns.T("ora si vende a %s: rivenderlo non rende più", "it sells at %s now: reselling no longer pays"), ns.Money(fallen or thin)) or nil
		end
		if Q.scanAll then
			setStatus(string.format(ns.T("Cerco i prezzi: %d di %d…", "Searching the prices: %d of %d…"), Q.index, #Q.entries))
			return continueScan()
		end
		if e.loss then
			setStatus(string.format("%s: %s.", e.name, e.loss))
		else
			-- A line of the plan's sets says which craft it is for and what
			-- else the set needs.
			local why = (e.set and ns.Sets) and (" " .. ns.Sets.BuyText(e) .. ".") or ""
			setStatus((units > 0
				and string.format(ns.T("%s: %d disponibili entro %s (minimo %s).", "%s: %d available within %s (lowest %s)."), e.name, units, ns.Money(e.max), ns.Money(competitor))
				or string.format(ns.T("%s: niente sotto %s.", "%s: nothing under %s."), e.name, ns.Money(e.max))) .. why)
		end
	elseif e.kind == "post" then
		-- A few units far below everything else are bait, not competition:
		-- the price goes under the first real level.
		local bait = ""
		if competitor and ns.Guard then
			local levels, total = ns.Guard.Levels(rows)
			local _, _, sold = ns.GetPrice(e.i)
			local book = ns.Guard.Book(levels, total, { commodity = e.commodity, sold = sold })
			if book and book.headUnits > 0 and book.first and book.total >= 20 then
				bait = string.format(ns.T(" Ignorate %d unità a %s: sembrano un'esca.", " Skipped %d units at %s: they look like bait."), book.headUnits, ns.Money(book.headLow))
				competitor = book.first
			end
		end
		local price = competitor and (competitor - 1) or e.normal
		if price < e.min then
			e.price = nil
			if Q.scanAll then
				setStatus(string.format(ns.T("Cerco i prezzi: %d di %d…", "Searching the prices: %d of %d…"), Q.index, #Q.entries))
				return continueScan()
			end
			setStatus(string.format(ns.T("%s: concorrenza a %s, sotto il tuo minimo %s. Meglio aspettare.", "%s: competition at %s, below your minimum %s. Better wait."), e.name, ns.Money(competitor), ns.Money(e.min)))
			return
		end
		e.price = math.max(e.min, math.min(price, e.max))
		local deposit = ""
		if e.commodity and C_AuctionHouse.CalculateCommodityDeposit then
			local dep = C_AuctionHouse.CalculateCommodityDeposit(e.i, Q.DurationFor(e), e.need)
			if dep then deposit = string.format(ns.T(" Deposito %s.", " Deposit %s."), ns.Money(dep)) end
		end
		e.detail = string.format(ns.T("%s: %d a %s.%s%s", "%s: %d at %s.%s%s"), e.name, e.need, ns.Money(e.price), deposit, bait)
		if Q.scanAll then
			setStatus(string.format(ns.T("Cerco i prezzi: %d di %d…", "Searching the prices: %d of %d…"), Q.index, #Q.entries))
			return continueScan()
		end
		setStatus(e.detail)
	elseif e.kind == "cancel" then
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
			local market, _, sold = ns.GetPrice(e.i)
			local floor = market and math.floor(market * 0.75) or nil
			for _, l in ipairs(ns.Lists().posts or {}) do
				if l.i == e.i and positive(l.min) then floor = l.min end
			end
			if floor and competitor - 1 < floor then
				e.hold, e.floor = "floor", floor
			elseif sold and sold > 0 and e.ahead <= sold / 4 then
				e.hold, e.sold = "soon", sold
			end
		end
		if not Q.scanAll then
			if e.hold == "floor" then
				setStatus(string.format(ns.T("%s: c'è chi vende a %s, sotto il tuo minimo %s: meglio aspettare (annullare perde il deposito).", "%s: undercut at %s, below your floor %s: better wait (cancelling loses the deposit)."), e.name, ns.Money(competitor), ns.Money(e.floor)))
			elseif e.hold == "soon" then
				setStatus(string.format(ns.T("%s: qualcuno sotto di te, ma davanti ci sono solo %d unità e se ne vendono circa %d al giorno: meglio aspettare (annullare perde il deposito).", "%s: undercut, but only %d units are ahead and about %d sell a day: better wait (cancelling loses the deposit)."), e.name, e.ahead, math.floor(e.sold + 0.5)))
			else
				local cost = e.undercut and ns.Guard and ns.Guard.CancelCost and ns.Guard.CancelCost(e)
				e.cancelCost = cost
				setStatus(e.undercut
					and string.format(ns.T("%s: c'è chi vende a %s, tu a %s.", "%s: undercut (%s vs your %s)."), e.name, ns.Money(competitor), ns.Money(e.mine))
						.. (cost and (" " .. cost.text) or ns.T(" Annullare perde il deposito.", " Cancelling loses the deposit."))
					or string.format(ns.T("%s: sei ancora il più economico.", "%s: you are still the cheapest."), e.name))
			end
		end
		continueScan()
	end
end
Q.Analyse = analyse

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

function Q.OnCommodityResults(itemID)
	if Q.probing and Q.OnProbeResult(itemID, Q.CommodityRows(itemID), true) then return end
	local e = Q.Current()
	if not e or e.i ~= itemID then return end
	e.commodity = true
	analyse(e, Q.CommodityRows(itemID))
end

function Q.OnItemResults(itemKey)
	if type(itemKey) ~= "table" then return end
	if Q.probing and Q.OnProbeResult(itemKey.itemID, Q.ItemRows(itemKey), false) then return end
	local e = Q.Current()
	if not e or itemKey.itemID ~= e.i then return end
	e.commodity = false
	analyse(e, Q.ItemRows(itemKey))
end

-- --------------------------------------------------------------- actions
-- Each function below makes at most one restricted call and runs only
-- from the panel's click handler.

local function overBudget(amount)
	if Q.spent + amount > Q.budget then
		setStatus(ns.T("Limite di spesa della sessione raggiunto: ricostruisci la lista per continuare.", "Session spending limit reached: rebuild the list to continue."))
		return true
	end
	return false
end

local function nextListing(e)
	for _, r in ipairs(e.results or {}) do
		if not r.own and not r.bought and r.unit <= e.max and r.auctionID and r.qty <= e.need then return r end
	end
	return nil
end

function Q.BuyCurrent()
	local e = Q.Current()
	if not e or Q.pending or (ns.Vendor and ns.Vendor.Busy()) then return false end
	-- A line of the plan's sets buys only while its whole set still fits.
	if e.set then
		Q.RefreshSets()
		if e.need <= 0 then
			setStatus(string.format("%s: %s.", e.name, e.loss or ns.T("materiali incompleti", "set incomplete")))
			return false
		end
	end
	if e.commodity then
		local qty = math.min(e.need, e.available or 0)
		if qty <= 0 then setStatus(ns.T("Niente da comprare a questo prezzo.", "Nothing to buy at this price.")) return false end
		if overBudget(qty * e.max) then return false end
		-- What the cheapest units within the ceiling cost at search time:
		-- the final price must not exceed it (beyond a small tolerance).
		local expected, left = 0, qty
		for _, r in ipairs(e.results or {}) do
			if left <= 0 then break end
			if not r.own and r.unit <= e.max then
				local take = math.min(left, r.qty)
				expected, left = expected + take * r.unit, left - take
			end
		end
		Q.pending = { i = e.i, qty = qty, max = e.max, expected = expected, started = ns.Now() }
		C_AuctionHouse.StartCommoditiesPurchase(e.i, qty)
		setStatus(string.format(ns.T("Verifico il prezzo finale di %d…", "Checking the final price of %d…"), qty))
		return true
	end
	local r = nextListing(e)
	if not r then
		setStatus(ns.T("Nessuna inserzione sotto il prezzo massimo.", "No listing under the price ceiling."))
		return false
	end
	if overBudget(r.buyout) then return false end
	Q.pending = { i = e.i, qty = r.qty, auctionID = r.auctionID, total = r.buyout, row = r, started = ns.Now() }
	C_AuctionHouse.PlaceBid(r.auctionID, r.buyout)
	setStatus(string.format(ns.T("Compro %s a %s…", "Buying %s at %s…"), e.name, ns.Money(r.buyout)))
	return true
end

-- The game reports the final price of a commodity purchase before it is
-- confirmed: confirming (another click) is offered only within the ceiling.
function Q.OnCommodityPrice(unitPrice, totalPrice)
	local p = Q.pending
	if not p or p.auctionID then return end
	local limit = math.floor((p.expected or 0) * 1.01) + p.qty
	local tooHigh = type(unitPrice) ~= "number" or type(totalPrice) ~= "number"
		or unitPrice > p.max or totalPrice > p.qty * p.max or totalPrice > limit
	if tooHigh then
		if C_AuctionHouse.CancelCommoditiesPurchase then C_AuctionHouse.CancelCommoditiesPurchase() end
		Q.pending = nil
		local e = Q.Current()
		if e then e.results = nil end
		setStatus(string.format(ns.T("Prezzo salito a %s, oltre il massimo %s: acquisto annullato.", "Price rose to %s, above the ceiling %s: purchase cancelled."), ns.Money(unitPrice or 0), ns.Money(p.max)))
		return
	end
	p.total = totalPrice
	p.awaitingConfirm = true
	setStatus(string.format(ns.T("Conferma: %d a %s l'uno, totale %s.", "Confirm: %d at %s each, total %s."), p.qty, ns.Money(unitPrice), ns.Money(totalPrice or 0)))
end

function Q.ConfirmCurrent()
	local p = Q.pending
	if not (p and p.awaitingConfirm) then return false end
	p.awaitingConfirm = false
	C_AuctionHouse.ConfirmCommoditiesPurchase(p.i, p.qty)
	return true
end

-- ------------------------------------------------------ purchase tracker
-- Every purchase at the auction house goes into the ledger, whichever
-- window made it: this panel, Auctionator or the game's own. The game's
-- purchase functions are watched after they run (hooksecurefunc taints
-- nothing); a purchase counts once the server confirms it.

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

-- A bid that came through after its line stopped waiting for it: the line
-- needs that many fewer.
function Q.CountLate(bid)
	for _, e in ipairs(Q.entries or {}) do
		if e.i == bid.i and e.kind ~= "post" and e.kind ~= "cancel" and e.need then
			e.need = math.max(0, e.need - (tonumber(bid.n) or 0))
			e.results = nil
			break
		end
	end
	Q.spent = Q.Ledger().spent
	if ns.OnQueueChanged then ns.OnQueueChanged() end
end

-- `recorded`: the tracker already put it in the ledger.
function Q.OnPurchased(ok, recorded)
	local p, e = Q.pending, Q.Current()
	Q.pending = nil
	if not p then return end
	if ok then
		if not recorded then Q.Record(p.i, p.qty, p.total or p.qty * (p.max or 0)) end
		Q.spent = Q.Ledger().spent
		if p.row then p.row.bought = true end
		if e and e.i == p.i then
			e.need = e.need - p.qty
			if e.commodity then e.results = nil end
			if e.need <= 0 then Q.Next() end
		end
		-- The next line (or the rest of this one) is searched right away, so
		-- the next click buys: searching needs no click of yours.
		local nextEntry = Q.Current()
		if Q.mode == "buy" and nextEntry and nextEntry.results == nil then Q.SearchCurrent() end
		setStatus(string.format(ns.T("Comprati %d. Speso in questa sessione: %s di %s.", "Bought %d. Spent this session: %s of %s."), p.qty, ns.Money(Q.spent), ns.Money(Q.budget)))
	else
		if e then e.results = nil end
		setStatus(ns.T("Acquisto non riuscito: qualcuno è stato più veloce. Cerca di nuovo.", "Purchase failed: someone was faster. Search again."))
	end
end

function Q.PostCurrent()
	local e = Q.Current()
	if not e or not e.price then return false end
	local slot, count = findInBags(e.i)
	if not slot or not ItemLocation then
		setStatus(ns.T("Oggetto non più nelle borse.", "Item no longer in your bags."))
		Q.Next()
		return false
	end
	local location = ItemLocation:CreateFromBagAndSlot(slot.bag, slot.slot)
	local commodity = e.commodity
	if C_AuctionHouse.GetItemCommodityStatus and Enum and Enum.ItemCommodityStatus then
		local st = C_AuctionHouse.GetItemCommodityStatus(location)
		if st == Enum.ItemCommodityStatus.Commodity then commodity = true elseif st == Enum.ItemCommodityStatus.Item then commodity = false end
	end
	local qty = 1
	if commodity then
		qty = math.min(e.need, count)
		if C_AuctionHouse.GetAvailablePostCount then qty = math.min(qty, C_AuctionHouse.GetAvailablePostCount(location) or qty) end
	end
	local duration = Q.DurationFor(e)
	-- The line being posted, for the record of the post (its advice).
	Q.lastPost = { e = e, qty = qty }
	if commodity then
		Q.postWarning = { commodity = true, location = location, duration = duration, qty = qty, price = e.price, item = e.i, bag = slot.bag, slot = slot.slot, at = clock() }
		C_AuctionHouse.PostCommodity(location, duration, qty, e.price)
	else
		Q.postWarning = { commodity = false, location = location, duration = duration, qty = 1, price = e.price, item = e.i, bag = slot.bag, slot = slot.slot, at = clock() }
		C_AuctionHouse.PostItem(location, duration, 1, nil, e.price)
	end
	e.need = e.need - qty
	-- Taken back if the server refuses it (an error before the auction is
	-- created).
	Q.lastPost = { e = e, qty = qty }
	setStatus(string.format(ns.T("All'asta %d × %s a %s.", "Posted %d × %s at %s."), qty, e.name, ns.Money(e.price)))
	if e.reset and Q.MarkResetLot then Q.MarkResetLot(e.i) end
	if e.need <= 0 then Q.Next() end
	return true
end

-- The server refused the last post: its units are to post again.
function Q.OnPostFailed()
	local last = Q.lastPost
	Q.lastPost = nil
	if not last then return false end
	last.e.need = last.e.need + last.qty
	for idx, e in ipairs(Q.entries) do
		if e == last.e then Q.index = math.min(Q.index, idx) break end
	end
	setStatus(string.format(ns.T("%s: messa all'asta non riuscita, riprova.", "%s: the post failed, try again."), last.e.name))
	if ns.OnQueueChanged then ns.OnQueueChanged() end
	return true
end

-- The game may ask to confirm a post (for example a price far from the
-- usual one): the panel then offers a Confirm click. Only for the post the
-- panel made a moment ago: a warning about anything else (the game's own
-- sell window, a post long refused) confirms nothing.
function Q.OnPostWarning()
	local w = Q.postWarning
	if w and clock() - (w.at or 0) <= 5 then
		w.awaitingConfirm = true
		setStatus(ns.T("Il gioco chiede di confermare la pubblicazione.", "The game asks to confirm the post."))
	end
end

-- The bag slot still holds the item and the units the post was for.
local function stillThere(w)
	if not (C_Container and C_Container.GetContainerItemInfo and w.bag and w.slot) then return false end
	local info = C_Container.GetContainerItemInfo(w.bag, w.slot)
	return type(info) == "table" and info.itemID == w.item and (info.stackCount or 1) >= (w.qty or 1)
end

function Q.ConfirmPost()
	local w = Q.postWarning
	if not (w and w.awaitingConfirm) then return false end
	Q.postWarning = nil
	if not stillThere(w) then
		setStatus(ns.T("Le borse sono cambiate: non confermata. Rimettila all'asta da Vendi.", "Your bags changed: not confirmed. Post it again from Sell."))
		return false
	end
	if w.commodity then
		C_AuctionHouse.ConfirmPostCommodity(w.location, w.duration, w.qty, w.price)
	else
		C_AuctionHouse.ConfirmPostItem(w.location, w.duration, w.qty, nil, w.price)
	end
	return true
end

function Q.CancelCurrent()
	local e = Q.Current()
	if not e or not e.auctionID or not e.undercut or e.hold then return false end
	C_AuctionHouse.CancelAuction(e.auctionID)
	e.cancelled = true
	if ns.Auctions then ns.Safe(ns.Auctions.RecordEnd, e.auctionID, e.i, e.need, "c", "x") end
	setStatus(string.format(ns.T("Annullata %s: torna per posta; ritirata, la rimetti all'asta da Vendi.", "Cancelled %s: it comes back by mail; once collected, post it again from Sell."), e.name))
	Q.Next()
	return true
end

-- True while a purchase is in flight: skipping or switching lists would
-- lose track of it, so the panel blocks them.
-- The client is ready again (or the wait is over): repeat the search.
function Q.Resume()
	if not Q.waiting then return end
	Q.waiting = false
	Q.SearchCurrent(true)
end

-- True while the tab's lines are being searched (by itself or by a click).
function Q.Searching()
	return Q.scanAll == true or Q.probing ~= nil or Q.waiting == true
end

-- The searches of a tab are over: the full scan waits for this moment, and
-- the panel moves on when the tab has nothing left to do.
function Q.Idle()
	if ns.Scan and ns.Scan.OnQueueIdle then ns.Safe(ns.Scan.OnQueueIdle) end
	if ns.OnQueueIdle then ns.Safe(ns.OnQueueIdle) end
end

-- Lines from the current one on that still have something to do: to search
-- yet, or to buy, post or cancel at the prices found.
function Q.Remaining()
	local n = 0
	for idx = Q.index, #Q.entries do
		local e = Q.entries[idx]
		if e.results == nil and not e.cancelled then
			n = n + 1
		elseif Q.mode == "buy" then
			if not e.loss and ((e.commodity and (e.available or 0) > 0) or (not e.commodity and nextListing(e))) then n = n + 1 end
		elseif Q.mode == "post" then
			if e.price and e.need > 0 then n = n + 1 end
		elseif e.undercut and not e.hold and not e.cancelled then
			n = n + 1
		end
	end
	return n
end

-- Nothing of the tab searched yet.
local function untouched()
	for _, e in ipairs(Q.entries) do if e.results then return false end end
	return true
end

function Q.Busy()
	local p = Q.pending
	if p and p.started and ns.Now() - p.started > 60 then
		-- No answer from the server in a minute: give up on it.
		Q.pending = nil
		return false
	end
	return p ~= nil
end

function Q.Next()
	if Q.Busy() then return end
	if Q.index <= #Q.entries then Q.index = Q.index + 1 end
	if ns.OnQueueChanged then ns.OnQueueChanged() end
end

-- ------------------------------------------------------ the main button

-- The next step of the queue: its action ("search", "buy", "confirm",
-- "post", "confirm-post", "cancel", "next", "wait" or "done").
function Q.NextStep()
	if Q.probing and ns.Now() - (Q.probing.sent or 0) > PROBE_WAIT then return "probe" end
	if Q.scanAll then return "wait" end
	local e = Q.Current()
	if Q.mode == "post" and Q.postWarning and Q.postWarning.awaitingConfirm then return "confirm-post" end
	if not e then return "done" end
	if Q.mode == "buy" then
		if Q.pending then return Q.pending.awaitingConfirm and "confirm" or "wait" end
		if e.results == nil then return "search" end
		if e.loss then return "next" end
		if e.commodity then return (e.available or 0) > 0 and "buy" or "next" end
		return nextListing(e) and "buy" or "next"
	elseif Q.mode == "post" then
		if e.results == nil then return "search" end
		return e.price and "post" or "next"
	end
	if Q.scanAll then return "wait" end
	if e.results == nil then return "search" end
	return (e.undercut and not e.hold) and "cancel" or "next"
end

-- Label of the main button and whether it is enabled.
function Q.PrimaryLabel()
	local step, e = Q.NextStep(), Q.Current()
	if step == "done" then return ns.T("Fine", "Done"), false end
	if step == "wait" then return ns.T("Attendi…", "Wait…"), false end
	if step == "probe" then return ns.T("Continua", "Go on"), true end
	if step == "search" then
		if #Q.entries > 1 and untouched() then return ns.T("Cerca tutte", "Search all"), true end
		return ns.T("Cerca", "Search"), true
	end
	if step == "confirm" then return ns.T("Conferma acquisto", "Confirm purchase"), true end
	if step == "confirm-post" then return ns.T("Conferma pubblicazione", "Confirm post"), true end
	if step == "next" then return ns.T("Avanti", "Next"), true end
	if step == "cancel" then return ns.T("Annulla asta", "Cancel auction"), true end
	if step == "post" then return string.format(ns.T("Metti all'asta a %s", "Post at %s"), ns.Money(e.price)), true end
	if e.commodity then return string.format(ns.T("Compra %d", "Buy %d"), math.min(e.need, e.available)), true end
	return ns.T("Compra a ", "Buy at ") .. ns.Money(nextListing(e).buyout), true
end

-- Runs the next step. Called only from the button's OnClick: at most one
-- restricted call per click.
function Q.Primary()
	local step = Q.NextStep()
	-- A product whose search got no answer: on to the next.
	if step == "probe" then probeNext() return true end
	-- Nothing searched yet: the whole tab at once, as the panel does by
	-- itself when it opens.
	if step == "search" then
		if #Q.entries > 1 and untouched() then return Q.CheckAll() end
		return Q.SearchCurrent()
	end
	if step == "buy" then return Q.BuyCurrent() end
	if step == "confirm" then return Q.ConfirmCurrent() end
	if step == "post" then return Q.PostCurrent() end
	if step == "confirm-post" then return Q.ConfirmPost() end
	if step == "cancel" then return Q.CancelCurrent() end
	if step == "next" then Q.Next() end
	return false
end

-- ----------------------------------------------------------------- events

ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, itemID) Q.OnCommodityResults(itemID) end)
ns.On("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey)
	Q.RememberAuctions(itemKey)
	Q.OnItemResults(itemKey)
end)
ns.On("ITEM_SEARCH_RESULTS_ADDED", function(_, itemKey) Q.RememberAuctions(itemKey) end)
ns.On("COMMODITY_PRICE_UPDATED", function(_, unit, total)
	if watch.commodity and type(total) == "number" then watch.commodity.total = total end
	Q.OnCommodityPrice(unit, total)
end)
ns.On("COMMODITY_PURCHASE_SUCCEEDED", function() Q.OnPurchased(true, Q.TrackCommodity(true)) end)
ns.On("COMMODITY_PURCHASE_FAILED", function()
	Q.TrackCommodity(false)
	Q.OnPurchased(false)
end)
ns.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(_, auctionID)
	local bid = Q.TrackAuction(auctionID)
	local p = Q.pending
	-- An earlier bid of ours that went through after all (after an error
	-- or a wait that gave up on it): counted on its line, while the bid in
	-- flight now still waits for its own answer.
	if bid and (not p or (p.auctionID and auctionID and p.auctionID ~= auctionID)) then
		Q.CountLate(bid)
		return
	end
	Q.OnPurchased(true, bid ~= nil)
end)
ns.On("AUCTION_HOUSE_SHOW_ERROR", function()
	-- A refused post is not confirmed later by a warning about something else.
	Q.postWarning = nil
	if Q.pending then Q.OnPurchased(false) elseif Q.mode == "post" then Q.OnPostFailed() end
end)
ns.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", function() ns.Safe(Q.Resume) end)
-- A query the client dropped for being too fast: wait and send it again.
ns.On("AUCTION_HOUSE_THROTTLED_MESSAGE_DROPPED", function()
	if Q.Current() and Q.Current().results == nil then Q.waiting = true end
end)
ns.On("COMMODITY_PRICE_UNAVAILABLE", function()
	watch.commodity = nil
	if Q.pending and not Q.pending.auctionID then Q.OnPurchased(false) end
end)
ns.On("AUCTION_HOUSE_POST_WARNING", function() Q.OnPostWarning() end)
ns.On("AUCTION_HOUSE_AUCTION_CREATED", function() Q.postWarning, Q.lastPost = nil, nil end)
ns.On("AUCTION_HOUSE_CLOSED", function()
	-- A commodity purchase not yet confirmed is dropped with the window; a
	-- bid already sent stays pending until the server answers.
	if Q.pending and not Q.pending.auctionID and C_AuctionHouse and C_AuctionHouse.CancelCommoditiesPurchase then
		C_AuctionHouse.CancelCommoditiesPurchase()
		Q.pending = nil
	end
	Q.postWarning, Q.scanAll, Q.probing = nil, false, nil
	-- Search results go with the window; bids sent stay until answered.
	watch.auctions, watch.commodity = {}, nil
end)
