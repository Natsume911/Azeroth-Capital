-- Azeroth Capital — the bargains there are now.
--
-- Bargains go, one in three within the hour: a list made this morning names
-- many that are gone. But they come back on the same items
-- (docs/MARKET-DATA.md). So the bargains' list is kept true in three ways:
--
--   P.List   the items bargains come back on at this house, each with the
--            price to buy it under: from the app's data, or without it from
--            the starting prices' list (Pack.lua) at the addon's own
--            ceilings (History.lua H.Spots);
--   P.Merge  a bargain of the list whose price a newer scan or search saw
--            go up leaves it, and an item of P.List seen under its ceiling
--            enters it;
--   P.Check  one click («Cerca gli affari», over the auction house's
--            search) asks the game for the lowest price of all of them, in
--            up to three searches of P.ASK items each, then shows in the
--            game's own list the ones that are bargains now.
--
-- The searches are the client's own (C_AuctionHouse.SearchForItemKeys, what
-- the game's window uses for your favourites); each waits for the one
-- before. Nothing here buys.

local _, ns = ...
local P = {}
ns.Spots = P

P.ASK = 90          -- items a search asks for (past 100 the server may close the connection)
P.ROUNDS = 3        -- searches a click makes, at most
P.ANSWER = 8        -- seconds an answer may take
P.EMPTY = 30        -- asked for this many, an answer with none of them is no answer
P.READY = 15        -- seconds the client may stay busy before the check gives up
P.FRESH = 3600      -- a price seen longer ago makes no bargain of its own
P.AGAIN = 10 * 60   -- the key checks again after this long
P.WHOLE = 500       -- listings of a scan that says an item it did not see is not on sale
P.OFTEN = 6         -- days of the last seven with a bargain: an item that has one almost every day
P.FADE = { often = 0.2, other = 0.4, unknown = 0.28, pace = 3 } -- how fast a bargain goes (P.StillThere)
P.SHOWN = 5         -- items named in the button's tooltip

local function now() return ns.Now() end
local function market() return ns.Scan and ns.Scan.Market and ns.Scan.Market() or nil end

-- --------------------------------------------------------------- the list

local function positive(v) return type(v) == "number" and v == v and v > 0 and v < 1e15 end

local function build()
	local out = {}
	local d = ns.AppData and ns.AppData()
	local from
	if d then
		if ns.Queue and ns.Queue.HouseMatches and ns.Queue.HouseMatches() then from = d.spots end
	elseif ns.Pack and ns.Pack.Spots and ns.History and ns.History.Spots then
		from = ns.History.Spots(market(), ns.Pack.Spots(market()))
	end
	for _, l in ipairs(type(from) == "table" and from or {}) do
		if #out >= P.ASK * P.ROUNDS then break end
		if type(l) == "table" and positive(l.i) and positive(l.n) and positive(l.max) and positive(l.sell) and positive(l.net) then out[#out + 1] = l end
	end
	return ns.Never and ns.Never.Without(out) or out
end

-- The items bargains come back on here, the ones to ask for first, first:
-- { { i, k = days of the last seven with one, n = units worth buying, max,
-- sell, net = what is left of a unit once sold, sold, name }, … }. Shared:
-- read it, never change it.
function P.List()
	if ns.Memo then return ns.Memo("spots:list", build) end
	return build()
end

-- ------------------------------------------------------- how long it stays

-- The chance that a bargain seen `hours` ago is still on sale under its
-- ceiling, for an item with one on `days` of the last seven (nil: not
-- known). Measured on the 36 auction houses (docs/MARKET-DATA.md); the
-- engine counts the same (trading.rs still_there, fixtures/parity.lua).
function P.StillThere(hours, days)
	local by = not days and P.FADE.unknown or days >= P.OFTEN and P.FADE.often or P.FADE.other
	return (1 + P.FADE.pace * math.max(0, tonumber(hours) or 0)) ^ -by
end

local function daysOf()
	local out = {}
	for _, l in ipairs(P.List()) do out[l.i] = tonumber(l.k) or 0 end
	return out
end

-- The same for a bargain's line (`at`: when it was last seen; the app's
-- prices without it); second value, the hours since. 1 for what no time is
-- known of.
function P.Chance(l)
	local d = ns.AppData and ns.AppData()
	local at = tonumber(l.at) or d and ns.AppPriced(d)
	if not at then return 1, 0 end
	-- (By quarters of an hour: a list does not move at every second.)
	local hours = math.floor(math.max(0, now() - at) / 900) / 4
	local list = ns.Memo and ns.Memo("spots:days", daysOf) or daysOf()
	-- (The days are the resales': not of what a merchant pays more for, nor
	-- of what is bought to disenchant.)
	local days = not (l.vendor or l.de) and next(list) and (list[l.i] or 0) or nil
	return P.StillThere(hours, days), hours
end

-- What it says beside the bargain, from an hour on; nil before.
function P.ChanceText(l)
	local there, hours = P.Chance(l)
	if hours < 1 then return nil end
	local n, h = math.max(1, math.min(9, math.floor(there * 10 + 0.5))), math.floor(hours)
	if h == 1 then return string.format(ns.T("Visto un'ora fa: c'è ancora circa %d volte su 10.", "Seen an hour ago: still there about %d times in 10."), n) end
	if h < 48 then return string.format(ns.T("Visto %d ore fa: c'è ancora circa %d volte su 10.", "Seen %d hours ago: still there about %d times in 10."), h, n) end
	return string.format(ns.T("Visto %d giorni fa: c'è ancora circa %d volte su 10.", "Seen %d days ago: still there about %d times in 10."), math.floor(h / 24), n)
end

-- ------------------------------------------------------- what is there now

-- The items a whole answer of a check did not have: none on sale then.
-- { market, at = { [itemID] = time } }.
local none = { at = {} }

-- The lowest price a unit of this character's own auctions of each item
-- here: a search does not say whose the lowest is, and one's own is no
-- bargain.
local function ownPrices()
	local out, A, c = {}, ns.Auctions, ns.Char and ns.Char()
	if not (A and A.Open and c) then return out end
	local house = ns.CurrentHouse and ns.CurrentHouse() == "neutral" and "n" or "f"
	for _, p in ipairs(A.Open(c)) do
		if p.item and p.price and (p.house == "n" and "n" or "f") == house and p.at + p.hours * 3600 > now() then
			out[p.item] = math.min(out[p.item] or p.price, p.price)
		end
	end
	return out
end

-- The newest price of an item here from a scan or a search after `since`:
-- the lowest, when, the units on sale (of a search) and the cheapest levels
-- (of a scan: { p1, q1, … }, without the player's own). 0 with nothing on
-- sale; nil when nothing newer saw it, or a search saw only the player's.
local function seen(id, m, scan, since, own)
	local S = ns.Scan
	local at = scan and tonumber(scan.at) or 0
	local min, qty, when = S.Seen(id, m, math.max(at, since))
	local gone = none.market == m and none.at[id] or nil
	if gone and gone > math.max(when or 0, at, since) then return 0, gone end
	if min and min == own[id] then return nil end
	if min then return min, when, qty end
	if at <= since then return nil end
	local p = scan.items[id]
	if type(p) ~= "table" then
		if (tonumber(scan.listings) or 0) < P.WHOLE then return nil end
		return 0, at
	end
	local flat = S.ToBuy(scan, id)
	if not flat[1] then return 0, at end
	return flat[1], at, nil, flat
end

-- A bargain's line for an item of the list on sale under its ceiling (as
-- the lists of the app and History.lua H.Deals have them), nil when it earns
-- too little. A search tells the lowest price alone: one unit is known at
-- it, and its profit is that unit's.
local function line(l, min, at, qty, flat)
	local units, cost = 0, 0
	for k = 1, #(flat or {}) - 1, 2 do
		if flat[k] <= l.max and units < l.n then
			local take = math.min(l.n - units, flat[k + 1])
			units, cost = units + take, cost + take * flat[k]
		end
	end
	local known = units > 0
	if not known then units, cost = 1, min end
	local share = ns.History.DEAL.discount
	-- (Whether the line is worth its room: as if the units on sale were all
	-- at the lowest price, when only that one is known.)
	local all = known and 1 or math.max(1, math.min(l.n, tonumber(qty) or 1))
	if not ns.History.Worth((l.net * units - cost) * all, cost * all, share) then return nil end
	return { i = l.i, n = l.n, max = l.max, sell = l.sell, p = l.net * units - cost, u = units, sold = l.sold, name = l.name, at = at, live = true, days = l.k }
end

local function live()
	local out = {}
	local S, m = ns.Scan, market()
	if not (S and m and ns.History) then return out end
	local scan, d, own = S.ForHouse(m), ns.AppData and ns.AppData(), ownPrices()
	local since = math.max(now() - P.FRESH, d and ns.AppPriced(d) or 0)
	for _, l in ipairs(P.List()) do
		local min, at, qty, flat = seen(l.i, m, scan, since, own)
		if min and min > 0 and min <= l.max then out[#out + 1] = line(l, min, at, qty, flat) end
	end
	return out
end

-- The items of the list a scan or a search of the last hour saw under
-- their ceiling, newer than the app's own prices.
function P.Live()
	if ns.Memo then return ns.Memo("spots:live", live) end
	return live()
end

-- The bargains `list`, found at prices read at `priced`, as they stand:
-- without those a newer scan or search of this house saw over their
-- ceiling, with those it saw on the list's items (P.Live). `at` of a line:
-- when its price was last seen under the ceiling.
function P.Merge(list, priced)
	local S, m = ns.Scan, market()
	if not (S and S.Seen and m) then return list end
	local scan, out, has, own = S.ForHouse(m), {}, {}, ownPrices()
	for _, l in ipairs(list) do
		local min, at = seen(l.i, m, scan, tonumber(priced) or 0, own)
		if not min or (min > 0 and min <= (tonumber(l.max) or 0)) then
			has[l.i] = true
			local copy = {}
			for k, v in pairs(l) do copy[k] = v end
			copy.at = at or tonumber(priced)
			out[#out + 1] = copy
		end
	end
	for _, l in ipairs(P.Live()) do
		if not has[l.i] then out[#out + 1] = l end
	end
	-- First what a merchant pays more for, then by what each earns times
	-- the chance it is still there: the gold goes to them in this order.
	local worth, place = {}, {}
	for k, l in ipairs(out) do
		worth[l] = ns.Queue.DealProfit(l) * (P.Chance(l))
		place[l] = k
	end
	table.sort(out, function(a, b)
		if (a.vendor or false) ~= (b.vendor or false) then return a.vendor or false end
		if worth[a] ~= worth[b] then return worth[a] > worth[b] end
		return place[a] < place[b]
	end)
	return out
end

-- ------------------------------------------------------------ the check

local sorts = function()
	if Enum and Enum.AuctionHouseSortOrder then return { { sortOrder = Enum.AuctionHouseSortOrder.Price, reverseSort = false } } end
	return {}
end

local function client()
	local C = C_AuctionHouse
	return type(C) == "table" and type(C.SearchForItemKeys) == "function" and type(C.MakeItemKey) == "function" and type(C.GetBrowseResults) == "function" and C or nil
end

-- Whether the button has something to ask here.
function P.Can()
	return ns.Scan ~= nil and ns.Scan.atAuctionHouse == true and client() ~= nil and #P.List() > 0
end

-- Whether the key should check: never done here in the last P.AGAIN
-- seconds.
function P.Due()
	local last = P.last
	return P.Can() and not P.run and not (last and last.market == market() and now() - last.at < P.AGAIN)
end

-- Gear is on sale under its item level's own key.
local function isGear(id)
	local get = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
	if type(get) ~= "function" then return false end
	local _, _, _, _, _, class = get(id)
	return class == 2 or class == 4
end
local function keyOf(C, id)
	local level
	if isGear(id) then
		local get = C_Item and C_Item.GetItemInfo or GetItemInfo
		if type(get) == "function" then level = select(4, get(id)) end
	end
	local ok, key
	if tonumber(level) then ok, key = pcall(C.MakeItemKey, id, level) else ok, key = pcall(C.MakeItemKey, id) end
	return ok and type(key) == "table" and key or nil
end

local function refresh()
	if ns.Touch then ns.Touch() end
	if ns.NativeAuction and ns.NativeAuction.RefreshChips then ns.Safe(ns.NativeAuction.RefreshChips) end
end

local function stop(text)
	P.run = nil
	refresh()
	if text then ns.Flash(text) end
end

local function send(keys)
	local C = client()
	return C ~= nil and pcall(C.SearchForItemKeys, keys, sorts())
end

local function ready()
	local f = C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady
	if type(f) == "function" and not f() then return false end
	-- (The check of your auctions goes on first: its answers are its own.)
	return not (ns.Queue and ns.Queue.Searching and ns.Queue.Searching())
end

-- The bargains the check found, the most earned first.
local function found(since)
	local out = {}
	for _, l in ipairs(P.Live()) do if l.at >= since then out[#out + 1] = l end end
	return out
end

local function finish(run)
	-- (What the check asked is what it says, whatever a filter hides.)
	refresh()
	local list = found(run.at)
	P.last = { market = run.market, at = now(), n = run.asked, found = #list }
	-- The game's own list shows them alone.
	if #list > 0 and ready() then
		local C, keys = client(), {}
		for _, l in ipairs(list) do if #keys < P.ASK then keys[#keys + 1] = keyOf(C, l.i) end end
		send(keys)
	end
	stop(#list == 1 and string.format(ns.T("Un affare adesso, su %d oggetti controllati: è nei risultati e nella lista sopra la ricerca.", "One bargain now, of %d items checked: it is in the results and in the list over the search."), run.asked)
		or #list > 1 and string.format(ns.T("%d affari adesso, su %d oggetti controllati: sono nei risultati e nella lista sopra la ricerca.", "%d bargains now, of %d items checked: they are in the results and in the list over the search."), #list, run.asked)
		or string.format(ns.T("Nessun affare adesso: %d oggetti controllati. Tornano spesso su questi: riprova più tardi.", "No bargain now: %d items checked. They often come back on these: try again later."), run.asked))
end

-- The next search of the check, once the client is ready; without any left,
-- the check is over.
function P.Ask()
	local run = P.run
	if not run or run.waiting then return end
	if not (ns.Scan and ns.Scan.atAuctionHouse) then return stop() end
	local ids = run.rounds[run.k + 1]
	if not ids then return finish(run) end
	if not ready() then
		run.busy = run.busy or ns.Clock()
		if ns.Clock() - run.busy > P.READY then return stop(ns.T("La casa d'aste è occupata: riprova tra poco.", "The auction house is busy: try again shortly.")) end
		-- (Asked again when it says so, and each second.)
		if not run.timer and C_Timer and C_Timer.After then
			run.timer = true
			C_Timer.After(1, function()
				run.timer = nil
				if P.run == run then ns.Safe(P.Ask) end
			end)
		end
		return
	end
	run.busy = nil
	local C, keys, set = client(), {}, {}
	for _, id in ipairs(ids) do
		local key = keyOf(C, id)
		if key then keys[#keys + 1], set[id] = key, true end
	end
	run.k = run.k + 1
	local waiting = { ids = set, n = #keys }
	run.waiting = waiting
	refresh()
	if #keys == 0 or not send(keys) then return stop(ns.T("Il gioco non ha accettato la ricerca.", "The game did not accept the search.")) end
	if C_Timer and C_Timer.After then
		C_Timer.After(P.ANSWER, function()
			if P.run == run and run.waiting == waiting then
				ns.Safe(run.asked > 0 and finish or stop, run.asked > 0 and run or ns.T("La casa d'aste non ha risposto: riprova.", "The auction house did not answer: try again."))
			end
		end)
	end
end

-- An answer came: ours when it holds only items asked for. Its prices are
-- noted by Scan.lua; an item asked for and not in it is not on sale (gear
-- apart: a copy of another level has a key of its own).
function P.OnAnswer()
	local run = P.run
	local w = run and run.waiting
	local C = client()
	if not (w and C) then return end
	local ok, results = pcall(C.GetBrowseResults)
	if not (ok and type(results) == "table") then return end
	local there = {}
	for _, r in ipairs(results) do
		local id = type(r) == "table" and type(r.itemKey) == "table" and tonumber(r.itemKey.itemID)
		if not (id and w.ids[id]) then return end
		there[id] = true
	end
	-- (Nothing at all of so many things that sell is the list just emptied,
	-- not an answer: the real one follows, or P.ANSWER runs out.)
	if not next(there) and w.n >= P.EMPTY then return end
	if type(C.HasFullBrowseResults) == "function" and not C.HasFullBrowseResults() and type(C.RequestMoreBrowseResults) == "function" then
		pcall(C.RequestMoreBrowseResults)
		return
	end
	if none.market ~= run.market then none = { market = run.market, at = {} } end
	for id in pairs(w.ids) do
		none.at[id] = (not there[id] and not isGear(id)) and now() or nil
	end
	run.waiting, run.asked = nil, run.asked + w.n
	P.Ask()
end

-- One click: every item of the list asked for. "running", "started", or
-- nil when there is nothing to ask here.
function P.Check()
	if P.run then return "running" end
	if not P.Can() then return nil end
	local rounds, list = {}, P.List()
	for k, l in ipairs(list) do
		local r = math.ceil(k / P.ASK)
		rounds[r] = rounds[r] or {}
		rounds[r][#rounds[r] + 1] = l.i
	end
	P.run = { at = now(), market = market(), rounds = rounds, k = 0, asked = 0, n = #list }
	-- The game's results list in view (an item's own page may be open).
	local ah = AuctionHouseFrame
	if type(ah) == "table" and AuctionHouseFrameDisplayMode and type(ah.SetDisplayMode) == "function" then pcall(ah.SetDisplayMode, ah, AuctionHouseFrameDisplayMode.Buy) end
	P.Ask()
	return "started"
end

-- ------------------------------------------------------------ the button

function P.ButtonText()
	local run = P.run
	if run then return string.format(ns.T("Cerco… %d di %d", "Searching… %d of %d"), run.asked, run.n) end
	return ns.T("Cerca gli affari", "Find bargains")
end

function P.Tooltip(tt)
	local list, last = P.List(), P.last
	tt:AddLine(ns.T("Gli affari che ci sono adesso", "The bargains there are now"), 0.85, 0.72, 0.4)
	tt:AddLine(string.format(ns.T("Un clic chiede insieme il prezzo di %d oggetti: quelli su cui in questa casa d'aste gli affari tornano più spesso.", "One click asks the price of %d items together: the ones bargains come back on most at this auction house."), #list), 1, 1, 1, true)
	for k = 1, math.min(P.SHOWN, #list) do
		local l = list[k]
		tt:AddLine(string.format(ns.T("%s: sotto %s in %d degli ultimi 7 giorni", "%s: under %s on %d of the last 7 days"), ns.Plain(l.name or ("#" .. l.i)), ns.Coins(l.max), tonumber(l.k) or 0), 0.75, 0.75, 0.75, true)
	end
	if last and last.market == market() then
		tt:AddLine(string.format(ns.T("Ultimo controllo %d min fa: %d affari su %d oggetti.", "Last check %d min ago: %d bargains of %d items."), math.floor((now() - last.at) / 60), last.found, last.n), 0.85, 0.72, 0.4, true)
	end
	tt:AddLine(ns.T("Non compra niente: quelli trovati vanno in questa lista e nei risultati del gioco.", "It buys nothing: the ones found go in this list and in the game's results."), 0.6, 0.6, 0.6, true)
end

-- For the tests: as after a /reload.
function P.Reset() P.run, P.last, none = nil, nil, { at = {} } end

ns.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function() ns.Safe(P.OnAnswer) end)
ns.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", function() ns.Safe(P.OnAnswer) end)
ns.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", function() if P.run then ns.Safe(P.Ask) end end)
ns.On("AUCTION_HOUSE_CLOSED", function() P.run = nil end)
