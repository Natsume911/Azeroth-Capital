-- Azeroth Capital — with Auctionator installed, the addon is the brain and
-- Auctionator the hands: the addon says what to buy (complete sets, the
-- quantity, the most to pay), Auctionator's Shopping tab searches it and
-- its buttons buy, on the player's clicks. Two ways:
--
--   at the auction house  A.Shop: the lines worked out now (the strip's
--                         list, one recipe's set, a bargain) searched in
--                         Auctionator's Shopping tab, filtered;
--   away from it          the app's lists become Auctionator shopping
--                         lists, updated when the auction house closes.
--
-- Auctionator.API.v1 (its public API, release 358 and 360):
--   ConvertToSearchString(callerID, { searchString, isExact, maxPrice, quantity })
--   CreateShoppingList(callerID, name, searchStrings) -- replaces a list of that name
--   MultiSearchAdvanced(callerID, { { searchString, isExact, maxPrice, quantity }, … })
--     -- the auction house open: opens its Shopping tab and searches the
--     -- terms as a temporary list named after the caller; it refuses (an
--     -- error) a value wrapped in double quotes or holding ; or ^
-- maxPrice is in copper. Every call is guarded: a change on Auctionator's
-- side can never break it or the game, and the outcome is kept for /ac
-- selftest.

local _, ns = ...
local A = {}
ns.Auctionator = A

local CALLER = "AzerothCapital"
local function T(it, en) return ns.T(it, en) end

function A.API()
	local api = Auctionator and Auctionator.API and Auctionator.API.v1
	if type(api) == "table" and type(api.CreateShoppingList) == "function" then return api end
	return nil
end

function A.Present()
	if A.API() then return true end
	local loaded = C_AddOns and C_AddOns.IsAddOnLoaded and C_AddOns.IsAddOnLoaded("Auctionator")
	return loaded and true or false
end

-- Whether our lists go among Auctionator's: an option of its own, and the
-- auction house's switch (Windows.lua W.On).
function A.ListsOn()
	local s = ns.db and ns.db.settings
	return (not s or s.auctionatorLists ~= false) and ns.Windows.On("auction")
end

-- The plan's shopping is bought with Auctionator's list (an option): the
-- Next step says so, and offers no button at the auction house. The list
-- over the game's search keeps every line all the same.
function A.BuyPlan()
	local s = ns.db and ns.db.settings
	return (s and s.auctionatorBuy == true and A.ListsOn() and A.Present()) and true or false
end

-- An exact search for `name`: Auctionator hides the item when its cheapest
-- listing is over `ceiling` (copper per unit; the units it offers may go
-- over it further down the list) and offers `quantity` in its buy window.
function A.Term(api, name, ceiling, quantity)
	if type(api.ConvertToSearchString) == "function" then
		local ok, s = pcall(api.ConvertToSearchString, CALLER, {
			searchString = name,
			isExact = true,
			maxPrice = ceiling and ceiling > 0 and ceiling or nil,
			quantity = quantity and quantity > 0 and quantity or nil,
		})
		if ok and type(s) == "string" and s ~= "" then return s end
	end
	return '"' .. name .. '"'
end

-- Units of an item on sale at `ceiling` or under in a scan: the units of
-- its cheapest levels the scan kept (five) up to the ceiling, never more.
-- Units past those levels have no known price: counting them could send
-- Auctionator up the book over the most to pay. 0 for an item the scan did
-- not see on sale; nil without a scan.
function A.UnderCeiling(scan, itemID, ceiling)
	if type(scan) ~= "table" or type(scan.items) ~= "table" then return nil end
	ceiling = tonumber(ceiling)
	local p = scan.items[itemID]
	if type(p) ~= "table" or not ceiling then return 0 end
	local flat = ns.Scan and ns.Scan.ToBuy and ns.Scan.ToBuy(scan, itemID) or type(p[5]) == "table" and p[5] or { p[1], p[2] }
	local units = 0
	for k = 1, #flat - 1, 2 do
		local unit, n = tonumber(flat[k]) or 0, tonumber(flat[k + 1]) or 0
		if unit > 0 and unit <= ceiling then units = units + n end
	end
	return units
end

-- The name a list's term searches: the client's (Auctionator's search and
-- its exact match are in the client's language: an Italian client finds
-- «Sanguesacro», never «Kingsblood»); the line's own name only while the
-- client has not loaded the item (asked for, so the next push has it).
-- nil for a name Auctionator refuses (; ^ or a double quote) or none.
local function listName(itemID, given)
	local name, why = A.ClientName(itemID)
	if name then return name end
	if why ~= "loading" or type(given) ~= "string" then return nil end
	given = ns.Plain(given)
	if given == "" or given:match("^#%d+$") or given:find("[;%^\"]") then return nil end
	return given
end

-- What is still to buy: the plan's complete sets, a craft's reagents
-- together and only crafts the gold (less the plan's reserve) and the
-- listings can complete (Sets.lua), and the bargains within the gold the
-- sets leave. None when the app's prices are for another region or
-- ruleset than this character's. No line asks for more than the last scan
-- of this house saw on sale within its ceiling (Auctionator hides an item
-- only when its cheapest listing is over the ceiling; the quantity we give
-- it may go up the book past it): the sets are worked out on that scan,
-- however old, so they stay whole, and each bargain is cut to it. Each
-- term names the item as the client does (listName).
function A.Lists(api)
	local shop, deals = {}, {}
	if ns.Queue.OtherEconomy() then return shop, deals end
	local bought = ns.Queue.Ledger().bought
	local d = ns.AppData()
	local Sc = ns.Scan
	local scan = Sc and Sc.ForHouse and Sc.Market and Sc.ForHouse(Sc.Market()) or nil
	local sets = ns.Sets and ns.Sets.Compute({ scan = scan })
	for _, e in ipairs(sets and ns.Sets.All(sets) or {}) do
		local name = not e.vendor and e.need > 0 and listName(e.i, e.name)
		if name then
			local n = e.need
			-- A line outside a set (an older app's, one by one): cut to it too.
			if not e.set then
				local under = A.UnderCeiling(scan, e.i, e.max)
				if under then n = math.min(n, under) end
			end
			if n > 0 then shop[#shop + 1] = A.Term(api, name, tonumber(e.max), n) end
		end
	end
	-- Without the app: the bargains from the addon's own scans, as many of
	-- each as the addon's own list asks (the gold less the reserve). The gear
	-- to disenchant among them only for a character who can.
	local list = ns.Queue.Deals()
	local asks = not d and ns.Queue.DealAsks and ns.Queue.DealAsks() or {}
	local left = sets and sets.left or 0
	for _, l in ipairs(list) do
		local name = not bought[l.i] and listName(l.i, l.name)
		if name then
			local n, max = tonumber(l.n), tonumber(l.max)
			if asks[l.i] then n = asks[l.i].ask end
			-- No more than the last scan saw on sale within the ceiling.
			local under = n and A.UnderCeiling(scan, l.i, max)
			if under then n = math.min(n, under) end
			-- With the app, no more than the gold the sets leave pays.
			if d and n and max and max > 0 then
				n = math.min(n, math.floor(math.max(0, left) / max))
				left = left - n * max
			end
			if (not d and not (n and n <= 0)) or (n and n > 0) then deals[#deals + 1] = A.Term(api, name, max, n) end
		end
	end
	return shop, deals
end

-- Auctionator's own price of an item: the lowest it saw at its last scan
-- or search of this auction house, when no older than two days. A third
-- source of prices, after the player's scan and the app's data: whoever
-- already uses Auctionator has prices from the first minute.
--   Auctionator.API.v1.GetAuctionPriceByItemID(callerID, itemID) -> copper
--   Auctionator.API.v1.GetAuctionAgeByItemID(callerID, itemID)   -> days
local MAX_AGE_DAYS = 2
function A.Price(itemID)
	local api = Auctionator and Auctionator.API and Auctionator.API.v1
	if type(api) ~= "table" or type(api.GetAuctionPriceByItemID) ~= "function" or not itemID then return nil end
	local ok, price = pcall(api.GetAuctionPriceByItemID, CALLER, itemID)
	if not ok or type(price) ~= "number" or price <= 0 then return nil end
	local age
	if type(api.GetAuctionAgeByItemID) == "function" then
		local okAge, days = pcall(api.GetAuctionAgeByItemID, CALLER, itemID)
		-- No age from a version that tells ages: over three weeks old, or
		-- never seen (its own documentation); never «today».
		if not (okAge and type(days) == "number") then return nil end
		age = days
	end
	if age and age > MAX_AGE_DAYS then return nil end
	return price, age
end

-- "Auctionator, today" / "Auctionator, 2 days ago".
function A.AgeText(age)
	if not age or age < 1 then return ns.T("Auctionator, oggi", "Auctionator, today") end
	return string.format(ns.T("Auctionator, %d g fa", "Auctionator, %d d ago"), math.floor(age))
end

-- ------------------------------------------------ the Shopping tab, now

-- Whether Auctionator's Shopping tab can search for us now: its API offers
-- the search, the auction house is open, and Auctionator has not refused
-- one of our searches this visit (an error, or a name it does not take:
-- then the list over the game's search is back, NativeAuction.lua, and
-- every button searches in the game's window until the house closes).
A.refused = nil
function A.CanShop()
	local api = Auctionator and Auctionator.API and Auctionator.API.v1
	if type(api) ~= "table" or type(api.MultiSearchAdvanced) ~= "function" or A.refused then return false end
	return (ns.Items and ns.Items.AuctionOpen and ns.Items.AuctionOpen()) and true or false
end

-- The item's name as the game client says it (the one its auction house
-- searches: an Italian client finds «Sanguesacro», not «Kingsblood»), or
-- nil and why not: "loading" (the client has not loaded it yet: asked
-- for, try again in a moment), "characters" (it holds ; ^ or a double
-- quote, which Auctionator's search refuses).
function A.ClientName(itemID)
	local name = itemID and C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID)
	if type(name) ~= "string" or name == "" then
		local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
		name = itemID and info and (info(itemID)) or nil
	end
	if type(name) ~= "string" or name == "" then
		if itemID then ns.RequestItem(itemID) end
		return nil, "loading"
	end
	if name:find("[;%^\"]") then return nil, "characters" end
	return name
end

-- Our lines ({ i (or item), need (or quantity), max (or ceiling), name })
-- as Auctionator's terms: an exact search of the client's name, the
-- quantity and the most to pay (copper). Second value: what was left out,
-- { i, name, why }.
function A.Terms(lines)
	local terms, skipped, seen = {}, {}, {}
	for _, l in ipairs(type(lines) == "table" and lines or {}) do
		local id = type(l) == "table" and tonumber(l.item or l.i)
		local n = id and math.floor(tonumber(l.quantity or l.need) or 0)
		local max = id and tonumber(l.ceiling or l.max)
		if id and n > 0 and not seen[id] then
			seen[id] = true
			local name, why = A.ClientName(id)
			if name then
				terms[#terms + 1] = { searchString = name, isExact = true, quantity = n, maxPrice = (max and max > 0) and math.floor(max) or nil }
			else
				skipped[#skipped + 1] = { i = id, name = ns.Plain(l.name or ("#" .. id)), why = why }
			end
		end
	end
	return terms, skipped
end

-- Searches `lines` in Auctionator's Shopping tab: it opens, filtered, with
-- each line's quantity and most to pay; the player buys with its buttons.
-- Never a purchase here. `why`: what the lines are for, said with the
-- outcome («Auctionator searches 3 lines for 5 × Elixir of …»). Returns
-- { ok, searched = the terms, skipped = { { i, name, why } }, err }.
function A.Shop(lines, why)
	local out = { ok = false, searched = {}, skipped = {} }
	local api = Auctionator and Auctionator.API and Auctionator.API.v1
	if not A.CanShop() then
		out.err = "closed"
		return out
	end
	local terms, skipped = A.Terms(lines)
	out.searched, out.skipped = terms, skipped
	if #terms > 0 then
		local ok, err = pcall(api.MultiSearchAdvanced, CALLER, terms)
		out.ok = ok and true or false
		if not ok then out.err = tostring(err):sub(1, 200) end
	else
		out.err = "nothing"
	end
	if ns.db then ns.db.auctionatorShop = { at = ns.Now(), searched = #terms, skipped = #skipped, err = out.err } end
	-- What happened, where the player looks.
	local loading, refused = {}, {}
	for _, x in ipairs(skipped) do
		if x.why == "loading" then loading[#loading + 1] = x.name else refused[#refused + 1] = x.name end
	end
	local parts = {}
	if #loading > 0 then parts[#parts + 1] = string.format(T("Non cercati: %s (il gioco non ha ancora caricato il nome: riprova tra un attimo).", "Not searched: %s (the game has not loaded the name yet: try again in a moment)."), table.concat(loading, ", ")) end
	if #refused > 0 then parts[#parts + 1] = string.format(T("Non cercati: %s (Auctionator non accetta il nome: usa la lista sopra la ricerca del gioco).", "Not searched: %s (Auctionator does not take the name: use the list over the game's search)."), table.concat(refused, ", ")) end
	local left = #parts > 0 and table.concat(parts, " ") or nil
	-- Refused (its error, or a name it does not take): the list over the
	-- game's search comes back for this visit, to buy from.
	if (#terms > 0 and not out.ok) or #refused > 0 then
		A.refused = true
		local N = ns.NativeAuction
		if N and N.RefreshChips then ns.Safe(N.RefreshChips) end
	end
	if out.ok then
		local what = (type(why) == "string" and why ~= "") and (" " .. why) or ""
		local head = #terms == 1 and string.format(T("Auctionator cerca 1 riga%s: compri coi suoi pulsanti.", "Auctionator searches 1 line%s: you buy with its buttons."), what)
			or string.format(T("Auctionator cerca %d righe%s: compri coi suoi pulsanti.", "Auctionator searches %d lines%s: you buy with its buttons."), #terms, what)
		ns.Flash(head .. (left and (" " .. left) or ""))
	elseif #terms > 0 then
		ns.Flash(T("Auctionator non ha accettato la ricerca: usa la lista sopra la ricerca del gioco.", "Auctionator did not take the search: use the list over the game's search."))
	elseif left then
		ns.Flash(left)
	end
	return out
end

A.SHOP = { "Azeroth Capital · Spesa", "Azeroth Capital · Shopping" }
A.DEALS = { "Azeroth Capital · Occasioni", "Azeroth Capital · Bargains" }

-- A list of ours taken away. Auctionator's public API removes no list: its
-- own list manager does, else the list is emptied. Returns false where
-- neither says whether it is there.
local function drop(api, name)
	local M = type(Auctionator.Shopping) == "table" and Auctionator.Shopping.ListManager
	if type(M) == "table" and type(M.GetIndexForName) == "function" and type(M.Delete) == "function" then
		pcall(function() if M:GetIndexForName(name) then M:Delete(name) end end)
		return true
	elseif type(api.GetShoppingListItems) == "function" then
		if pcall(api.GetShoppingListItems, CALLER, name) then pcall(api.CreateShoppingList, CALLER, name, {}) end
		return true
	end
	return false
end

-- The lists made under another language's names go when the language
-- changes: nothing would update them, and they would go on offering what
-- was worth buying weeks ago. Only names of ours: the Italian and the
-- English ones, and the last used (`db.auctionator.names`).
local function dropOthers(api)
	local last = type(ns.db.auctionator) == "table" and type(ns.db.auctionator.names) == "table" and ns.db.auctionator.names or {}
	local seen, names = {}, {}
	for k, l in ipairs({ A.SHOP, A.DEALS }) do
		seen[ns.T(l[1], l[2])] = true
		names[#names + 1], names[#names + 2] = l[1], l[2]
		if type(last[k]) == "string" then names[#names + 1] = last[k] end
	end
	for _, name in ipairs(names) do
		if not seen[name] then
			seen[name] = true
			drop(api, name)
		end
	end
end

-- A list with nothing to buy is not made, and goes when it was: never an
-- empty one among the player's, nor a stale one.
function A.Push()
	local api = A.API()
	if not api then return false, "missing" end
	dropOthers(api)
	local made = type(ns.db.auctionator) == "table" and ns.db.auctionator or {}
	local function before(n) return (tonumber(n) or 0) > 0 end
	-- (Turned off: what was written goes, and nothing is.)
	local on = A.ListsOn()
	if not on and not (before(made.shop) or before(made.deals)) then return false, "off" end
	local shop, deals = {}, {}
	if on then shop, deals = A.Lists(api) end
	-- Without the app, the lists are made only when there is something for
	-- them, or emptied when they were made before.
	if on and not ns.AppFile() and #shop == 0 and #deals == 0 and not (before(made.shop) or before(made.deals)) then return false, "no app data" end
	local errors = {}
	for _, l in ipairs({ { A.SHOP, shop, made.shop }, { A.DEALS, deals, made.deals } }) do
		local name = ns.T(l[1][1], l[1][2])
		if #l[2] > 0 or not drop(api, name) and before(l[3]) then
			local ok, err = pcall(api.CreateShoppingList, CALLER, name, l[2])
			if not ok then errors[#errors + 1] = tostring(err) end
		end
	end
	ns.db.auctionator = { at = ns.Now(), shop = #shop, deals = #deals, names = { ns.T(A.SHOP[1], A.SHOP[2]), ns.T(A.DEALS[1], A.DEALS[2]) }, err = errors[1] and errors[1]:sub(1, 200) or nil }
	if not on then return false, "off" end
	return errors[1] == nil, errors[1]
end

-- Only while the auction house is closed: Auctionator's shopping tab runs a
-- search when a list arrives while it is open, which would take it over.
local ahOpen = false
local function push()
	if not ahOpen then ns.Safe(A.Push) end
end
-- After a change of the options: now, or when the auction house closes.
A.Update = push
ns.Windows.OnSwitch(function(station) if station == "auction" then push() end end)
ns.On("PLAYER_LOGIN", function()
	if C_Timer and C_Timer.After then C_Timer.After(5, push) else push() end
end)
ns.On("AUCTION_HOUSE_SHOW", function()
	ahOpen, A.refused = true, nil
end)
-- What was bought leaves the lists for the next visit.
ns.On("AUCTION_HOUSE_CLOSED", function()
	ahOpen, A.refused = false, nil
	if C_Timer and C_Timer.After then C_Timer.After(1, push) else push() end
end)
