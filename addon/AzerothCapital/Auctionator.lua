-- Azeroth Capital — with Auctionator installed, the app's lists become
-- Auctionator shopping lists: buy with Auctionator's window, from the
-- lists the app worked out, each line with its quantity and price ceiling.
--
-- Auctionator.API.v1 (Source/API/v1/ShoppingLists.lua, release 358):
--   ConvertToSearchString(callerID, { searchString, isExact, maxPrice, quantity })
--   CreateShoppingList(callerID, name, searchStrings) -- replaces a list of that name
-- Every call is guarded: a change on Auctionator's side can never break it
-- or the game, and the outcome is kept for /ac selftest.

local _, ns = ...
local A = {}
ns.Auctionator = A

local CALLER = "AzerothCapital"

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

-- An exact search for `name`: Auctionator shows only listings at or under
-- `ceiling` (copper per unit) and offers `quantity` in its buy window.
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

-- What is still to buy: the shopping list less what was bought since the
-- app's export (with any window), and the bargains. None when the app's
-- prices are for another region or ruleset than this character's.
function A.Lists(api)
	local shop, deals = {}, {}
	if ns.Queue.OtherEconomy() then return shop, deals end
	local bought = ns.Queue.Ledger().bought
	for _, l in ipairs(ns.Lists().shopping or {}) do
		local need = (tonumber(l.n) or 0) - (bought[l.i] or 0)
		if not l.vendor and need > 0 and type(l.name) == "string" then
			shop[#shop + 1] = A.Term(api, ns.Plain(l.name), tonumber(l.max), need)
		end
	end
	local d = ns.AppData()
	-- Without the app: the bargains from the addon's own scans.
	local list = d and d.deals or (ns.History and ns.History.Deals()) or {}
	for _, l in ipairs(list) do
		if type(l.name) == "string" and not bought[l.i] then
			deals[#deals + 1] = A.Term(api, ns.Plain(l.name), tonumber(l.max), tonumber(l.n))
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
		if okAge and type(days) == "number" then age = days end
	end
	if age and age > MAX_AGE_DAYS then return nil end
	return price, age
end

-- "Auctionator, today" / "Auctionator, 2 days ago".
function A.AgeText(age)
	if not age or age < 1 then return ns.T("Auctionator, oggi", "Auctionator, today") end
	return string.format(ns.T("Auctionator, %d g fa", "Auctionator, %d d ago"), math.floor(age))
end

A.SHOP = { "Azeroth Capital · Spesa", "Azeroth Capital · Shopping" }
A.DEALS = { "Azeroth Capital · Occasioni", "Azeroth Capital · Bargains" }

-- Lists with nothing left are emptied, never left stale.
function A.Push()
	local api = A.API()
	if not api then return false, "missing" end
	local shop, deals = A.Lists(api)
	-- Without the app, the lists are made only when the addon has bargains
	-- of its own, or emptied when it made them before.
	if not ns.AppData() and #deals == 0 and not (ns.db.auctionator and (ns.db.auctionator.deals or 0) > 0) then return false, "no app data" end
	local errors = {}
	for _, l in ipairs({ { A.SHOP, shop }, { A.DEALS, deals } }) do
		local ok, err = pcall(api.CreateShoppingList, CALLER, ns.T(l[1][1], l[1][2]), l[2])
		if not ok then errors[#errors + 1] = tostring(err) end
	end
	ns.db.auctionator = { at = ns.Now(), shop = #shop, deals = #deals, err = errors[1] and errors[1]:sub(1, 200) or nil }
	return errors[1] == nil, errors[1]
end

-- Only while the auction house is closed: Auctionator's shopping tab runs a
-- search when a list arrives while it is open, which would take it over.
local ahOpen = false
local function push()
	if not ahOpen then ns.Safe(A.Push) end
end
ns.On("PLAYER_LOGIN", function()
	if C_Timer and C_Timer.After then C_Timer.After(5, push) else push() end
end)
ns.On("AUCTION_HOUSE_SHOW", function() ahOpen = true end)
-- What was bought leaves the lists for the next visit.
ns.On("AUCTION_HOUSE_CLOSED", function()
	ahOpen = false
	if C_Timer and C_Timer.After then C_Timer.After(1, push) else push() end
end)
