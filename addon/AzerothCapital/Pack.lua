-- Azeroth Capital — the starting prices: what each item usually sold for,
-- and how many a day, at this house, before the first scan of the player's
-- own. They ship with the addon (at the end of AzerothCapital_World/WorldData.lua,
-- written at each release by scripts/build-price-pack.py from the project's own
-- hourly collection of Blizzard's official API, docs/MARKET-DATA.md) and
-- say their date wherever they show.
--
-- They stand in where nothing fresher speaks (Market.lua ns.GetPrice): the
-- app's prices win, then the player's own scan, then Auctionator. A bargain
-- uses them only as a cap (History.lua), never as the reason to buy, and no
-- price is written in the sell window from them (Guard.lua). After thirty
-- days they say nothing any more.
--
-- The folder is loaded a few seconds after the login, out of combat, only
-- when the app sent no data. Of its houses the strings of this character's
-- region are kept, and a house is read into a table the first time its
-- prices are asked.

local _, ns = ...
local P = {}
ns.Pack = P

local DAY = 86400
P.FORMAT = 1
P.KEEP = 30  -- days after its date the pack still answers
P.WAIT = 5   -- seconds after the login before the folder is loaded

-- What the file said: its day (days since 1970-01-01, UTC), the houses'
-- strings, and each house read ({ price = {}, sold = {} }, false: none);
-- how the bargains followed up to that day turned out (Proof.lua).
local day, texts, houses, proofs, spots = nil, nil, {}, nil, nil
P.state = nil -- nil (not asked yet), "loaded", or why it is not

local function region()
	local market = ns.Scan and ns.Scan.Market and ns.Scan.Market()
	return type(market) == "string" and market:match("^(%a+)/") or nil
end

-- A house's string, one entry after the other: how much the item ID grows
-- (base 36), a capital letter (A: the price as it is, B: ten times, …), the
-- price's three digits in two characters, the units sold a day in two (the
-- two digits and the power of ten of its tenths). See build-price-pack.py.
local function readHouse(text)
	local price, sold, id, n = {}, {}, 0, 0
	for grow, power, value, units in text:gmatch("([%l%d]+)(%u)([%l%d][%l%d])([%l%d][%l%d])") do
		id = id + tonumber(grow, 36)
		price[id] = tonumber(value, 36) * 10 ^ (power:byte() - 65)
		local s = tonumber(units, 36)
		sold[id] = s % 100 * 10 ^ math.floor(s / 100) / 10
		n = n + 1
	end
	return n > 0 and { price = price, sold = sold } or false
end

-- Takes the prices the file defined, once: the strings of the character's
-- region, the rest goes. Nothing is kept with the app's data in hand.
local function take()
	local d = AzerothCapitalWorldPrices
	if type(d) ~= "table" then return false end
	if ns.AppData and ns.AppData() then
		-- (Prices already too old stand aside at the next scan, Market.lua
		-- ns.AppAside: the starting prices wait for it, P.Load.)
		if ns.Now() - (ns.AppPriced(ns.AppData()) or 0) <= ns.APP_HOURS * 3600 then AzerothCapitalWorldPrices = nil end
		P.state = "app"
		return false
	end
	AzerothCapitalWorldPrices = nil
	if d.format ~= P.FORMAT or type(d.day) ~= "number" or type(d.houses) ~= "table" then
		P.state = "invalid"
		return false
	end
	local mine = region()
	texts, houses, day = {}, {}, d.day
	for market, text in pairs(d.houses) do
		if type(market) == "string" and type(text) == "string" and market:match("^(%a+)/") == mine then texts[market] = text end
	end
	proofs = {}
	for market, p in pairs(type(d.proof) == "table" and type(d.proof.houses) == "table" and d.proof.houses or {}) do
		if type(market) == "string" and type(p) == "table" and market:match("^(%a+)/") == mine then
			proofs[market] = { since = tonumber(d.proof.since), steady = p.steady, fast = p.fast }
		end
	end
	spots = {}
	for market, text in pairs(type(d.spots) == "table" and d.spots or {}) do
		if type(market) == "string" and type(text) == "string" and market:match("^(%a+)/") == mine then spots[market] = text end
	end
	P.state = "loaded"
	if ns.Touch then ns.Touch() end
	return true
end

-- The day of the prices (days since 1970-01-01), nil without them or past
-- their thirty days.
local function dayNow()
	if not day or math.floor(ns.Now() / DAY) - day > P.KEEP then return nil end
	return day
end
P.Day = dayNow

-- What a result kept must be worked out again for: 1 while the prices
-- answer, 0 when they do not (yet, or any more).
function P.Stamp() return dayNow() and 1 or 0 end

-- The starting price of an item at a house ("eu/normal/alliance"): copper a
-- unit, units sold a day, and the date (Unix time). nil without the pack,
-- for an item it does not have, from the 31st day after its date, and when
-- a hotfix moved the item's price level since (History.lua H.LevelFrom).
function P.Price(itemID, market)
	local d = itemID and market and dayNow()
	if not d then return nil end
	local h = houses[market]
	if h == nil then
		h = texts[market] and readHouse(texts[market]) or false
		houses[market], texts[market] = h, nil
	end
	local price = h and h.price[itemID]
	if not price then return nil end
	local from = ns.History and ns.History.LevelFrom and ns.History.LevelFrom(itemID, market)
	if from and from > d then return nil end
	return price, h.sold[itemID], d * DAY
end

-- How the bargains like the ones of a house turned out ({ since, steady,
-- fast }: Proof.lua), and the day it is of (Unix time); nil without it.
function P.Proof(market)
	local d = market and dayNow()
	local p = d and proofs and proofs[market]
	if not p then return nil end
	return p, d * DAY
end

-- The items bargains came back on at a house in the week to that day, the
-- ones to ask for first, first: { { itemID, days of seven with one }, … }
-- (Spots.lua); nil without them. The string: a capital letter an item (A: 1
-- day, B: 2, …), then its ID in base 36.
function P.Spots(market)
	local list = market and dayNow() and spots and spots[market]
	if type(list) == "string" then
		local text = list
		list = {}
		for days, id in text:gmatch("(%u)([%l%d]+)") do list[#list + 1] = { tonumber(id, 36), days:byte() - 64 } end
		spots[market] = list
	end
	return list or nil
end

-- How old the prices are, in seconds from the end of their day (nil
-- without them).
function P.Age()
	local d = dayNow()
	return d and math.max(0, ns.Now() - (d + 1) * DAY) or nil
end

-- «settimana fino al 22 dic» / «week to 22 Dec»: what the sales a day rest
-- on (Market.lua ns.SalesNote).
function P.WeekText()
	local d = dayNow()
	if not d then return "" end
	local text, vowel = ns.History.DayText(d)
	return string.format(vowel and ns.T("settimana fino all'%s", "week to %s") or ns.T("settimana fino al %s", "week to %s"), text)
end

-- «prezzi di partenza del 22 dic (API di Blizzard)»: where a price comes
-- from.
function P.SourceText()
	local d = dayNow()
	if not d then return "" end
	local text, vowel = ns.History.DayText(d)
	return string.format(vowel and ns.T("prezzi di partenza dell'%s (API di Blizzard)", "starting prices of %s (Blizzard's API)")
		or ns.T("prezzi di partenza del %s (API di Blizzard)", "starting prices of %s (Blizzard's API)"), text)
end

-- /ac about's line; nil without the pack.
function P.CreditLine()
	return dayNow() and ns.T("Prezzi di partenza: API ufficiale di Blizzard, raccolti da Azeroth Capital", "Starting prices: Blizzard's official API, collected by Azeroth Capital") or nil
end

-- --------------------------------------------------------------- loading

-- Loads the folder when it is needed and can be: not with the app's data,
-- never in combat (ns.Later waits for its end).
function P.Load()
	-- (The app's advice stood aside since.)
	if P.state == "app" and not (ns.AppData and ns.AppData()) then P.state = nil end
	if P.state then return P.state == "loaded" end
	if ns.AppData and ns.AppData() then
		P.state = "app"
		return false
	end
	if AzerothCapitalWorldPrices == nil then
		if ns.InCombat() then return false end
		local W = ns.World
		if not (W and W.Installed and W.Installed() == "installed") then
			P.state = "absent"
			return false
		end
		W.Ensure()
		if P.state == "loaded" then return true end
	end
	if take() then return true end
	P.state = P.state or "absent"
	return false
end

-- What waits for the login's try at the folder, whatever it finds
-- (Welcome.lua: the first screen a new player sees is drawn once, with the
-- prices in it).
local tried, waiting = false, {}
function P.Then(fn)
	if tried then return fn() end
	waiting[#waiting + 1] = fn
end

-- The house's prices read into its table ahead of the first question; a
-- Today opened meanwhile is drawn again with them.
local function load()
	local loaded = P.Load()
	local market = loaded and ns.Scan and ns.Scan.Market and ns.Scan.Market()
	if market then P.Price(0, market) end
	tried = true
	local todo = waiting
	waiting = {}
	for _, fn in ipairs(todo) do ns.Safe(fn) end
	local Te = ns.Terminal
	if loaded and Te and Te.frame and Te.frame:IsShown() and ns.Debounce then ns.Debounce("pack", 0.2, Te.Refresh) end
end

-- For the tests: as after a /reload.
function P.Reset()
	day, texts, houses, proofs, spots, P.state, tried, waiting = nil, nil, {}, nil, nil, nil, false, {}
end

ns.On("PLAYER_LOGIN", function()
	local function later() ns.Later("pack", load) end
	if C_Timer and C_Timer.After then C_Timer.After(P.WAIT, later) else later() end
end)
-- The folder loaded for its places (World.lua): its prices are taken then,
-- or let go.
ns.On("ADDON_LOADED", function(_, name)
	if name == "AzerothCapital_World" then take() end
end)
