-- Azeroth Capital — the full auction house scan: every listing of the house
-- you stand at, in one request (the server allows one about every 15
-- minutes), summed up per item: the lowest unit price, the units and
-- auctions on sale, a market value, the cheapest price levels and who
-- sells it (how many sellers, the one with the most units, who sells at
-- the cheapest levels: the game's own window shows every seller's name).
-- Tooltips and the terminal use it at once when it is newer than the
-- app's data; the app imports it at the next save as a price source of its
-- own (it reads the prices, not the names).
--
-- Gear with a random suffix ("of the Bear", "of the Eagle") is one item
-- for the game and as many prices as suffixes: each variant (its link's,
-- ns.VariantFromLink) is summed up apart too, so it has a price of its
-- own (S.VariantPrice); the item's row stays every copy's.
--
-- Reading 80 000 listings at once would freeze the game for a moment, and
-- so would summing them up and adding them to the record of the house:
-- the whole scan is a job done a few milliseconds a frame, and what it
-- changes is written in one go once it is all worked out.
--
-- A scan cut short is not a scan: with the window closed half-way the
-- client may give nothing for the listings still to read, and a listing
-- not read would count as one sold. Such a scan (S.MISSING) is dropped:
-- the prices, the record of the house and the merchant's list stay the
-- last whole scan's.

local _, ns = ...
local S = {}
ns.Scan = S

local COOLDOWN = 15 * 60
local LEVELS = 5     -- cheapest price levels kept per item
local CHEAPEST = 0.15 -- share of the cheapest units the market value is made of
local KEEP = 8       -- other players' cheapest listings an item keeps while read, for who sells at its levels

-- The share of the listings the client gives nothing for (no item: a
-- listing with a bid only is no such row) past which a scan whose window
-- was closed is dropped.
S.MISSING = 0.01

local STALL = 60     -- seconds with no answer and no slice read: the scan is given up

-- Milliseconds of work a frame: a frame at 60 fps lasts about 16, and
-- the game and the other addons need the rest. The status line says how
-- far the reading is four times a second, not every frame.
S.BUDGET = 3
local SAY_EVERY = 250

local function now() return ns.Now() end

-- A clock fine enough to share out a frame, in milliseconds: the game's
-- profiling clock, else the processor time.
local function clock()
	if debugprofilestop then return debugprofilestop() end
	return os.clock() * 1000
end

-- Whether this frame's share of work is used. Another addon may restart
-- the profiling clock (debugprofilestart): a clock gone back counts as
-- the share used, not as more time left.
local function spent()
	local t = clock()
	return t >= S.deadline or t < S.began
end

-- The scan's progress, for /ac scan; not in chat.
local function say(text)
	S.status, S.statusAt = text, now()
end

-- The very first scan (none was ever completed) says when it starts and
-- when it ends, with what to do next, in the news feed and in the middle
-- of the screen (the chat is busy at an auction house). One item, the
-- start replaced by the end. Later scans are silent.
local function firstStart()
	S.first = S.Last() == nil
	if S.first and ns.Welcome and ns.Welcome.RefreshSoon then ns.Safe(ns.Welcome.RefreshSoon) end
	if S.first then
		ns.Notify("scan", ns.T("Leggo i prezzi della casa d'aste (pochi secondi, tieni aperta la finestra)…", "Reading the auction house's prices (a few seconds, keep the window open)…"),
			{ key = "scan", urgent = true })
	end
end
local function firstEnd(count)
	if not S.first then
		-- (An interrupted scan's news, and the login's at the old prices.)
		if ns.News then
			if S.cut then ns.News.Forget("scan") end
			if ns.Session and ns.Session.planOld then ns.News.Forget("plan") end
		end
		if ns.Session then ns.Session.planOld = nil end
		S.cut = nil
		return
	end
	S.first, S.cut = nil, nil
	local text = string.format(ns.T("Prezzi letti: %d oggetti. Passa il mouse su un oggetto: il tooltip dice cosa farne.", "Prices read: %d items. Hover over an item: the tooltip says what to do with it."), count)
	-- (To who has a profession still to open.)
	local W = ns.Welcome
	if W and W.Unread and #W.Unread() > 0 then text = text .. " " .. ns.T("Poi apri la tua professione: ogni ricetta mostra quanto rende.", "Then open your profession: each recipe shows what it earns.") end
	ns.Notify("scan", text,
		{ key = "scan", action = "today", urgent = true, short = ns.T("Prezzi letti: passa il mouse su un oggetto", "Prices read: hover over an item") })
end

-- A scan the closed window cut short: dropped, and said where the player
-- looks, with when the server allows the next one.
local function interrupted()
	S.running, S.acc, S.who, S.vacc, S.gear, S.asks, S.vlost, S.closed = false, nil, nil, nil, nil, nil, nil, nil
	S.first = nil
	local text = string.format(ns.T("Scansione interrotta, i prezzi non sono aggiornati: la prossima tra %d min.", "Scan interrupted, prices not updated: next one in %d min."),
		math.max(1, math.ceil(S.Wait() / 60)))
	say(text)
	ns.Notify("scan", text, { key = "scan", urgent = true })
	S.cut = true
	if ns.Welcome and ns.Welcome.RefreshSoon then ns.Safe(ns.Welcome.RefreshSoon) end
end

-- A scan that hears nothing for a minute (no answer from the server, or a
-- read that broke half-way) is given up, so the next one can start.
-- Checked every minute while a scan runs, and again before any new one.
function S.Watchdog()
	if S.running and now() - (S.progressAt or 0) > STALL then
		S.running, S.acc, S.job, S.who, S.vacc, S.gear, S.asks = false, nil, nil, nil, nil, nil, nil
		say(ns.T("La scansione si è fermata: il server non ha risposto. Riprova tra qualche minuto.", "The scan stalled: the server did not answer. Try again in a few minutes."))
		return true
	end
	return false
end

local function check(at)
	if S.checkAt ~= at then return end
	S.checkAt = nil
	if not S.running or S.Watchdog() then return end
	-- Still running: look again in a minute (a read can progress past one
	-- check and break before the next). No time passed: a test's timer.
	if now() > at then S.Recheck() end
end
function S.Recheck()
	if S.checkAt or not (C_Timer and C_Timer.After) then return end
	local at = now()
	S.checkAt = at
	C_Timer.After(STALL + 1, function() ns.Safe(check, at) end)
end

local function watch()
	S.progressAt = now()
	S.Recheck()
end

-- The newest scan, of whichever house (the app reads it here).
function S.Last()
	local s = ns.db and ns.db.scan
	return type(s) == "table" and type(s.items) == "table" and s or nil
end

-- The last scan of a house: the newest one, or one kept in db.scans when
-- another house was scanned after it (kept a week).
local HOUSE_KEEP = 7 * 86400
function S.ForHouse(market)
	local s = S.Last()
	if s and s.market == market then return s end
	local others = ns.db and ns.db.scans
	local o = type(others) == "table" and others[market]
	if type(o) == "table" and type(o.items) == "table" and now() - (tonumber(o.at) or 0) <= HOUSE_KEEP then return o end
	return nil
end

-- Seconds until the server accepts another scan (0: now).
function S.Wait()
	local last = S.Last()
	local at = math.max(last and tonumber(last.at) or 0, S.requested or 0)
	return math.max(0, at + COOLDOWN - now())
end

-- The house the player stands at, as the app names markets
-- (`eu/normal/alliance`).
local function marketOf(house)
	local c = ns.Char()
	local region = (ns.db and ns.db.client and ns.db.client.region) or (c and c.region) or "eu"
	local ruleset = (c and c.ruleset ~= "auto" and c.ruleset) or "normal"
	local side = house == "neutral" and "neutral" or ((UnitFactionGroup and UnitFactionGroup("player")) or "alliance"):lower()
	return string.format("%s/%s/%s", region, ruleset, side)
end
function S.Market()
	local house = ns.CurrentHouse and ns.CurrentHouse() or "faction"
	local pass = ns.Pass and ns.Pass()
	if not pass then return marketOf(house) end
	local names = pass.markets
	if not names then
		names = {}
		pass.markets = names
	end
	if not names[house] then names[house] = marketOf(house) end
	return names[house]
end

-- Starts a scan; only at the auction house.
function S.Start()
	if not (C_AuctionHouse and C_AuctionHouse.ReplicateItems and C_AuctionHouse.GetNumReplicateItems) then
		S.status = ns.T("Questo client non permette la scansione completa.", "This client does not allow a full scan.")
		return false
	end
	ns.Trail.Add("a scan asked for")
	if not S.atAuctionHouse then
		S.status = ns.T("Apri la casa d'aste per la scansione.", "Open the auction house to scan.")
		return false
	end
	S.Watchdog()
	if S.running then
		S.status = ns.T("Scansione in corso…", "Scanning…")
		return false
	end
	local wait = S.Wait()
	if wait > 0 then
		S.status = string.format(ns.T("Il server permette una scansione ogni 15 minuti: riprova tra %d min.", "The server allows a scan every 15 minutes: try again in %d min."), math.ceil(wait / 60))
		return false
	end
	S.running, S.requested, S.market, S.waitQueue = true, now(), S.Market(), nil
	watch()
	firstStart()
	C_AuctionHouse.ReplicateItems()
	say(ns.T("Scansione di tutta la casa: il server risponde in pochi secondi…", "Scanning the whole house: the server answers in a few seconds…"))
	return true
end

-- The market value of an item from its prices on sale, cheapest first,
-- and the units at each price ({ [price] = units }): the weighted mean of
-- its cheapest units (15 % of those on sale, at least one), so a few
-- absurd listings at the top move nothing.
function S.MarketValue(prices, units, total)
	local want = math.max(1, math.floor(total * CHEAPEST + 0.5))
	local taken, sum = 0, 0
	for _, price in ipairs(prices) do
		local take = math.min(units[price], want - taken)
		taken, sum = taken + take, sum + take * price
		if taken >= want then break end
	end
	return taken > 0 and math.floor(sum / taken + 0.5) or nil
end

-- Inside the job: waits for the next frame once this one's share of work
-- is used (or at once, `fresh`, before a step that wants a frame of its own).
local function pause(fresh)
	if fresh or spent() then coroutine.yield() end
end

-- Who sells at a price level, from an item's cheapest listings of other
-- players (`low`, below): the number of a name there in the scan's
-- `names`; "?" when only listings without a name are there; 0 when none
-- of them is, so only the player's own characters sell at it; nil past
-- what those few listings can tell.
local function levelMark(low, price, nameIndex)
	if not low then return 0 end
	local n, unnamed = #low, false
	for k = 1, n - 1, 2 do
		local unit = low[k]
		if unit > price then break end
		if unit == price then
			if low[k + 1] ~= "" then return nameIndex(low[k + 1]) end
			unnamed = true
		end
	end
	if unnamed then return "?" end
	if n < 2 * KEEP or price < low[n - 1] then return 0 end
	return nil
end

-- Sums up the listings read: { [itemID] = { [unitPrice] = units,
-- [seller] = units, auctions = listings, low = { unit, seller, … } } }.
-- The prices of an item are sorted as plain numbers in one list used
-- again for every item: a table per price level made tens of megabytes of
-- garbage.
--
-- Who sells it goes in one short string, the sixth field: "sellers top
-- share level…", the number of sellers named, the one with the most units
-- and their share of the units in %, then who sells at each of the
-- cheapest levels (levelMark), as far as known. A name is a number in the
-- scan's `names`, each name once however many items it sells: the saved
-- file grows by one line an item, not by a name 25 000 times. An item
-- whose listings carry no name has no sixth field.
local function summarise(acc)
	local items, count = {}, 0
	local prices, size = {}, 0
	local names, index, parts = {}, {}, {}
	local function nameIndex(name)
		local k = index[name]
		if not k then
			k = #names + 1
			names[k], index[name] = name, k
		end
		return k
	end
	for id, byPrice in pairs(acc) do
		local n, total = 0, 0
		local sellers, top, most = 0, nil, 0
		for key, units in pairs(byPrice) do
			if type(key) == "number" then
				n = n + 1
				prices[n] = key
				total = total + units
			elseif key ~= "auctions" and key ~= "low" then
				sellers = sellers + 1
				if units > most or (units == most and key < top) then top, most = key, units end
			end
		end
		for k = n + 1, size do prices[k] = nil end
		size = n
		table.sort(prices)
		local flat = {}
		for i = 1, math.min(LEVELS, n) do
			flat[#flat + 1] = prices[i]
			flat[#flat + 1] = byPrice[prices[i]]
		end
		local row = { prices[1], total, byPrice.auctions, S.MarketValue(prices, byPrice, total), flat }
		if top then
			local m = 3
			parts[1], parts[2], parts[3] = sellers, nameIndex(top), math.floor(most * 100 / total + 0.5)
			for i = 1, math.min(LEVELS, n) do
				local mark = levelMark(byPrice.low, prices[i], nameIndex)
				if mark == nil then break end
				m = m + 1
				parts[m] = mark
			end
			row[6] = table.concat(parts, " ", 1, m)
		end
		items[id] = row
		count = count + 1
		if count % 16 == 0 then pause() end
	end
	return items, count, #names > 0 and names or nil
end

-- Each variant summed up as one short string, "min qty auctions mv p1 q1
-- … p5 q5" (S.ParseVariant): { [itemID] = { [variant] = text } }, nil when
-- the scan saw none. A string, not two tables, for each of thousands.
local function summariseVariants(vacc)
	local out, n = nil, 0
	local prices, size, parts = {}, 0, {}
	for id, byVariant in pairs(vacc) do
		local row = {}
		for variant, byPrice in pairs(byVariant) do
			local k, total = 0, 0
			for key, units in pairs(byPrice) do
				if type(key) == "number" then
					k = k + 1
					prices[k] = key
					total = total + units
				end
			end
			for j = k + 1, size do prices[j] = nil end
			size = k
			if k > 0 then
				table.sort(prices)
				parts[1], parts[2], parts[3], parts[4] = prices[1], total, byPrice.auctions, S.MarketValue(prices, byPrice, total) or prices[1]
				local m = 4
				for j = 1, math.min(LEVELS, k) do
					parts[m + 1], parts[m + 2] = prices[j], byPrice[prices[j]]
					m = m + 2
				end
				row[variant] = table.concat(parts, " ", 1, m)
			end
			n = n + 1
			if n % 16 == 0 then pause() end
		end
		if next(row) then
			out = out or {}
			out[id] = row
		end
	end
	return out
end

-- Runs f(...) as a part of the job: an error in it is recorded and ends
-- only that part, as ns.Safe does for a call made in one go, and it may
-- still wait for the next frame. Its time, frame by frame, counts under
-- `key` (Perf.lua: /ac perf).
local function part(key, f, ...)
	local P = ns.Perf
	local co = coroutine.create(f)
	local t = clock()
	local ok, res = coroutine.resume(co, ...)
	if P then P.Slice(key, clock() - t) end
	while ok and coroutine.status(co) ~= "dead" do
		coroutine.yield()
		t = clock()
		ok, res = coroutine.resume(co)
		if P then P.Slice(key, clock() - t) end
	end
	if P then P.Done(key) end
	if not ok then ns.RecordError(res) end
	return ok, res
end

-- A seller's name, once a scan: another player (OTHER), one of the
-- player's own characters (MINE, Rivals.lua), or no name to use (NONE: an
-- empty one, or one that could be taken for an item's own fields).
local NONE, OTHER, MINE = 0, 1, 2
local function ownerKind(owner)
	local R = ns.Rivals
	if owner == "auctions" or owner == "low" or not (R and R.Clean(owner)) then return NONE end
	return R.Mine(owner) and MINE or OTHER
end

-- An item's cheapest listings that are not the player's own characters'
-- (KEEP of them, cheapest first, a name or "" for none), in one flat list
-- { unit, seller, unit, seller, … }: most listings cost one comparison.
local function keepCheap(byPrice, unit, seller)
	local low = byPrice.low
	if not low then
		byPrice.low = { unit, seller }
		return
	end
	local n = #low
	if n >= 2 * KEEP and unit >= low[n - 1] then return end
	local at = n + 1
	while at > 1 and low[at - 2] > unit do
		low[at], low[at + 1] = low[at - 2], low[at - 1]
		at = at - 2
	end
	low[at], low[at + 1] = unit, seller
	if #low > 2 * KEEP then
		low[2 * KEEP + 2], low[2 * KEEP + 1] = nil, nil
	end
end

-- The variant of a listing's link as ns.VariantFromLink gives it ("" for
-- a plain copy, "s:<suffix>", "b:<sorted bonus ids>"), read without a
-- table a link: the scan reads thousands. The suffix is the 7th field of
-- the item string, the count of bonus ids the 13th, the ids after it.
local bonus = {}
local function variantOf(link)
	if type(link) ~= "string" then return "" end
	local data = link:match("item:([%-%d:]+)")
	if not data then return "" end
	local len, pos, field = #data, 1, 1
	local suffix, count, n = 0, 0, 0
	while pos <= len + 1 do
		local stop = data:find(":", pos, true) or (len + 1)
		if field == 7 then
			suffix = tonumber(data:sub(pos, stop - 1)) or 0
		elseif field == 13 then
			count = tonumber(data:sub(pos, stop - 1)) or 0
			if count <= 0 then break end
		elseif field > 13 then
			local b = tonumber(data:sub(pos, stop - 1))
			if b then
				n = n + 1
				bonus[n] = b
			end
			if field - 13 >= count then break end
		end
		if stop > len then break end
		field, pos = field + 1, stop + 1
	end
	if count <= 0 then return suffix ~= 0 and ("s:" .. suffix) or "" end
	if n == 0 then return "" end
	if n == 1 then return "b:" .. bonus[1] end
	for k = #bonus, n + 1, -1 do bonus[k] = nil end
	table.sort(bonus)
	return "b:" .. table.concat(bonus, ",", 1, n)
end
S.VariantOf = variantOf

-- Whether an item is gear (a weapon or armour), whose copies may be
-- variants: asked once an item a scan.
local function gearOf(itemID)
	local info = C_Item and C_Item.GetItemInfoInstant
	if not info then return false end
	local ok, _, _, _, _, _, class = pcall(info, itemID)
	return ok and (class == 2 or class == 4) or false
end

-- Whether the level an item asks tells the level of who buys it: not a
-- material's nor a recipe's (Levels.lua).
local function wearable(itemID)
	local info = C_Item and C_Item.GetItemInfoInstant
	if not info then return false end
	local ok, _, _, _, _, _, class = pcall(info, itemID)
	return ok and class ~= nil and class ~= 7 and class ~= 9
end

-- A listing of a variant: its units by price and its auctions, apart.
local function keepVariant(vacc, itemID, variant, unit, count)
	local byVariant = vacc[itemID]
	if not byVariant then
		byVariant = {}
		vacc[itemID] = byVariant
	end
	local v = byVariant[variant]
	if not v then
		v = { auctions = 0 }
		byVariant[variant] = v
	end
	v[unit] = (v[unit] or 0) + count
	v.auctions = v.auctions + 1
end

-- The listings, read until the frame's share of work is used (the
-- clock is looked at every 32 listings). The auctions of an item are
-- counted in its own table: a second table as large as the house grew
-- (and was rebuilt) in the same frames. So are its sellers' units, under
-- their names, and its cheapest listings of other players (keepCheap);
-- a piece of gear's variant, from its link, apart too (keepVariant).
local function read()
	local V = ns.Vendor
	local acc, total, who = S.acc, S.total, S.who
	if not who then
		who = {}
		S.who = who
	end
	local vacc, gear = S.vacc, S.gear
	if not vacc then
		vacc, gear = {}, {}
		S.vacc, S.gear = vacc, gear
	end
	local asks = S.asks
	if not asks then
		asks = {}
		S.asks = asks
	end
	local linkOf = C_AuctionHouse.GetReplicateItemLink
	local secret = issecretvalue
	while S.index < total do
		local first = S.index
		local last = math.min(total, first + 32) - 1
		for i = first, last do
			local _, _, count, _, _, level, levelKind, _, _, buyout, _, _, _, owner, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(i)
			if not itemID then S.missed = S.missed + 1 end
			if itemID and type(buyout) == "number" and buyout > 0 and type(count) == "number" and count > 0 then
				local unit = math.floor(buyout / count)
				local byPrice = acc[itemID]
				if not byPrice then byPrice = { auctions = 0 } acc[itemID] = byPrice end
				byPrice[unit] = (byPrice[unit] or 0) + count
				byPrice.auctions = byPrice.auctions + 1
				-- The level it asks, once an item (Levels.lua).
				if asks[itemID] == nil then asks[itemID] = levelKind == "REQ_LEVEL_ABBR" and type(level) == "number" and level > 1 and wearable(itemID) and level or false end
				local kind = NONE
				if owner ~= nil and not (secret and secret(owner)) then
					kind = who[owner]
					if not kind then
						kind = ownerKind(owner)
						who[owner] = kind
					end
					if kind ~= NONE then byPrice[owner] = (byPrice[owner] or 0) + count end
					if kind ~= MINE then keepCheap(byPrice, unit, kind == OTHER and owner or "") end
				else
					keepCheap(byPrice, unit, "")
				end
				-- Gear: its variant, from its link, without the player's
				-- own characters' listings (no competition: the sell window
				-- writes the variant's price one copper under it). A
				-- listing whose link the client does not give (an item it
				-- has not loaded yet) is left out of its variant alone;
				-- links gone because the window closed half-way leave the
				-- variants of this scan out: half of them would be wrong.
				local g = gear[itemID]
				if g == nil then
					g = gearOf(itemID)
					gear[itemID] = g
				end
				if g and linkOf and kind ~= MINE then
					local link = linkOf(i)
					if link then
						local v = variantOf(link)
						if v ~= "" then keepVariant(vacc, itemID, v, unit, count) end
					elseif not S.atAuctionHouse then
						S.vlost = true
					end
				end
				S.read = S.read + 1
				-- The same listing, for the merchant's price (Vendor.lua).
				if V then V.Collect(i, itemID, count, buyout, owner) end
			end
		end
		S.index = last + 1
		if S.index < total and spent() then
			local t = clock()
			if not S.saidAt or t - S.saidAt >= SAY_EVERY or t < S.saidAt then
				S.saidAt = t
				say(string.format(ns.T("Scansione: leggo %d di %d inserzioni…", "Scan: reading %d of %d listings…"), S.index, S.total))
			end
			coroutine.yield()
		end
	end
end

-- The whole job, from the first listing to the new prices.
local function work()
	read()
	if S.closed and S.missed > S.total * S.MISSING then return interrupted() end
	S.closed = nil
	-- The scan's time is its listings': a search made while they were being
	-- read is newer. The house's scan before it, as at this moment.
	local at, market = S.came or now(), S.market
	local previous = S.ForHouse(market)
	say(ns.T("Scansione: preparo i prezzi…", "Scan: working out the prices…"))
	local items, count, names = summarise(S.acc)
	S.who = nil
	local variants = not S.vlost and S.vacc and next(S.vacc) and summariseVariants(S.vacc) or nil
	S.vacc, S.gear, S.vlost = nil, nil, nil
	local scan = { at = at, market = market, listings = S.read, items = items, names = names, variants = variants }
	-- The record of the house, worked out without being written yet.
	local H, change = ns.History, nil
	if H then
		local ok, res = part("history", H.Prepare, scan, previous, pause)
		change = ok and res or nil
	end
	-- In a frame of its own, all at once: the new scan and its record.
	coroutine.yield()
	local db = ns.db
	if type(db.scans) ~= "table" then db.scans = {} end
	-- The newest scan of another house is kept by its market.
	local old = S.Last()
	if old and type(old.market) == "string" and old.market ~= scan.market then db.scans[old.market] = old end
	db.scans[scan.market or ""] = nil
	for m, o in pairs(db.scans) do
		if type(o) ~= "table" or at - (tonumber(o.at) or 0) > HOUSE_KEEP then db.scans[m] = nil end
	end
	db.scan = scan
	-- The searches of this house the scan outdates are forgotten.
	S.PruneSeen(scan.market, scan.at)
	if H and change then
		local t = clock()
		ns.Safe(H.Commit, change)
		if ns.Perf then ns.Perf.Add("history", clock() - t) end
	end
	-- The app's old prices just stood aside for these (Market.lua
	-- ns.AppAside): the starting prices, let be with the app, are needed.
	if ns.AppAside() and ns.Pack and ns.Pack.state == "app" then
		coroutine.yield()
		ns.Safe(ns.Pack.Load)
	end
	-- The walls of a market reset (Anomaly.lua), on the record just written.
	if ns.Anomaly then
		coroutine.yield()
		part("reset", ns.Anomaly.OnScan, scan, previous, pause)
	end
	-- The merchant's prices after the record, in the next frame.
	coroutine.yield()
	if ns.Vendor then ns.Safe(ns.Vendor.EndScan, scan.at) end
	coroutine.yield()
	-- The levels of who buys, from what sells (Levels.lua).
	if ns.Levels then part("levels", ns.Levels.OnScan, scan, S.asks, pause) end
	S.asks = nil
	-- What the tooltips ask of the new prices first, and what the merchants
	-- sell for less, which Today asks: worked out ahead.
	if H and H.Warm then
		part("usual", function()
			H.Warm(pause)
			if ns.Resale and ns.Resale.Warm then ns.Resale.Warm(pause) end
			if ns.CraftQueue and ns.CraftQueue.Warm then ns.CraftQueue.Warm(pause) end
		end)
		coroutine.yield()
	end
	S.running, S.acc = false, nil
	-- The memory after a scan, when it is likeliest at its peak.
	if ns.Perf then ns.Perf.Sample() end
	say(string.format(ns.T("Prezzi aggiornati: %d inserzioni, %d oggetti.", "Prices updated: %d listings, %d items."), S.read, count))
	local first = S.first
	firstEnd(count)
	if ns.Terminal and ns.Terminal.Refresh then ns.Safe(ns.Terminal.Refresh) end
	if ns.Caution then ns.Caution.Moved() end
	if ns.Basket then ns.Safe(ns.Basket.OnScan) end
	-- The account's very first scan: the welcome's first opportunity.
	if first and ns.Welcome and ns.Welcome.FirstScan then ns.Safe(ns.Welcome.FirstScan) end
	-- What is on sale decides which of the plan's sets can be completed.
	if ns.NativeAuction and ns.NativeAuction.RefreshChips then ns.Safe(ns.NativeAuction.RefreshChips) end
end

-- One frame of the job, then the next frame's; a job the watchdog gave
-- up is not resumed. An error stops the job: nothing it worked out is
-- written, and the watchdog ends the scan.
local function step(job)
	if S.job ~= job then return end
	local timers = C_Timer and C_Timer.After
	-- No timers: all at once.
	S.began = timers and clock() or -math.huge
	S.deadline = timers and S.began + S.BUDGET or math.huge
	-- The frame's work counts for /ac perf (Perf.lua): its share, then the
	-- whole scan's at its end.
	local P = ns.Perf
	local t0 = timers and S.began or clock()
	repeat
		local ok, err = coroutine.resume(job)
		if not ok then
			S.job = nil
			ns.RecordError(err)
			if P then
				P.Slice("scan", clock() - t0)
				P.Done("scan")
			end
			return
		end
	until timers or coroutine.status(job) == "dead"
	if P then P.Slice("scan", clock() - t0) end
	if coroutine.status(job) == "dead" then
		if P then P.Done("scan") end
		if S.job == job then S.job = nil end
		return
	end
	S.progressAt = now()
	C_Timer.After(0, function() ns.Safe(step, job) end)
end

-- The server's answer: the listings are ready to read.
function S.OnReplicate()
	S.Watchdog()
	if S.acc then return end
	-- Another addon's scan (Auctionator, the game's own) is read too, when
	-- ours would be allowed: the same listings, for free.
	if not S.running then
		if not S.atAuctionHouse or S.Wait() > 0 then return end
		S.running, S.requested, S.market = true, now(), S.Market()
		firstStart()
	end
	S.total, S.came = C_AuctionHouse.GetNumReplicateItems() or 0, now()
	S.index, S.read, S.missed, S.acc, S.who, S.vacc, S.gear, S.asks, S.vlost, S.closed = 0, 0, 0, {}, {}, {}, {}, {}, nil, nil
	if ns.Vendor then ns.Vendor.BeginScan(S.market) end
	watch()
	if S.total == 0 then
		S.running, S.acc, S.vacc, S.gear, S.asks = false, nil, nil, nil, nil
		say(ns.T("La casa d'aste non ha risposto: riprova tra qualche minuto.", "The auction house did not answer: try again in a few minutes."))
		return
	end
	S.saidAt = nil
	-- A scan given up by the watchdog never ended its measure.
	if ns.Perf then ns.Perf.stats.scan.cur = 0 end
	S.job = coroutine.create(work)
	step(S.job)
end

-- The scan prices come from: with the app's data, the scan of its house
-- when newer than it; without, the scan of the house the player is at
-- (or belongs to), else the newest one.
function S.Current()
	local d = ns.AppData()
	if d then
		local s = type(d.market) == "string" and S.ForHouse(d.market)
		if s and (ns.AppPriced(d) or 0) < (tonumber(s.at) or 0) then return s end
		return nil
	end
	return S.ForHouse(S.Market()) or S.Last()
end

-- ------------------------------------------------ prices seen in searches
-- Between two full scans the game's own searches (the player's, the sell
-- window's, another addon's) bring the lowest price of what they show and
-- the units on sale: kept beside the scans, by the house the scan names
-- (Blackwater apart from the faction's), with the time, as seen in a
-- search. A full scan of the house newer than a search wins over it: the
-- prices read a search only when it is newer than the scan, and a scan
-- forgets the searches it outdates. Only what an event carries is read,
-- when it comes; nothing runs between events.
--
--   db.seen[market] = { at = { [key] = time }, min = { [key] = copper },
--                       qty = { [key] = units } }
--   key: the item ID; a piece of gear with a random suffix also under
--   S.VariantKey (its own price).
S.SEEN_KEEP = 7 * 86400 -- a search older than a week is forgotten
S.BROWSE_BATCH = 500    -- a browse's whole list larger than this was read page by page

local function seenOf(market, create)
	local db = ns.db
	if not db or type(market) ~= "string" then return nil end
	local all = db.seen
	if type(all) ~= "table" then
		if not create then return nil end
		all = {}
		db.seen = all
	end
	local h = all[market]
	if type(h) ~= "table" or type(h.at) ~= "table" or type(h.min) ~= "table" or type(h.qty) ~= "table" then
		if not create then return nil end
		h = { at = {}, min = {}, qty = {} }
		all[market] = h
	end
	return h
end

-- The key of a variant of an item (ns.VariantFromLink: "b:…", "s:…").
function S.VariantKey(itemID, variant)
	return tostring(itemID) .. " " .. tostring(variant)
end

-- Notes the lowest unit price and the units on sale of `key`, seen in a
-- search now at the house the player is at. `merge`: one of several
-- answers of the same moment (a browse's pages, an item's keys): the
-- lowest price of them and the most units. True when noted.
function S.Saw(key, min, qty, merge)
	min, qty = tonumber(min), tonumber(qty) or 0
	if not (key ~= nil and S.atAuctionHouse and min and min > 0 and min < 1e13) then return false end
	local market, at = S.Market(), now()
	-- (A scan of this second is as new: it stands.)
	local scan = S.ForHouse(market)
	if scan and (tonumber(scan.at) or 0) >= at then return false end
	local h = seenOf(market, true)
	if not h then return false end
	if merge and h.at[key] == at then
		min = math.min(min, h.min[key] or min)
		qty = math.max(qty, h.qty[key] or 0)
	end
	h.at[key], h.min[key], h.qty[key] = at, math.floor(min), math.max(0, math.floor(qty))
	return true
end

-- What a search saw of `key` at `market` after `since`: the lowest price,
-- the units on sale and when. nil when no search is newer.
function S.Seen(key, market, since)
	local h = seenOf(market or S.Market())
	local at = h and key ~= nil and h.at[key]
	if not at or at <= (tonumber(since) or 0) then return nil end
	return h.min[key], h.qty[key], at
end

-- The house and the moment a search must be newer than to count for the
-- prices: the scan they come from; without one in use, the app's data
-- (when newer than every scan of its house), else the house the player is
-- at with no scan at all.
local function pricedSince(s)
	if s then return s.market, tonumber(s.at) or 0 end
	local d = ns.AppData and ns.AppData()
	if d and type(d.market) == "string" then return d.market, ns.AppPriced(d) or 0 end
	return S.Market(), 0
end

-- Forgets the searches a scan of `market` made at `at` outdates, and every
-- search older than a week.
function S.PruneSeen(market, at)
	local all = ns.db and ns.db.seen
	if type(all) ~= "table" then return end
	local oldest = now() - S.SEEN_KEEP
	for m, h in pairs(all) do
		if type(h) ~= "table" or type(h.at) ~= "table" or type(h.min) ~= "table" or type(h.qty) ~= "table" then
			all[m] = nil
		else
			local upTo = (m == market and tonumber(at)) or 0
			local left = false
			for key, t in pairs(h.at) do
				if type(t) ~= "number" or t < oldest or t <= upTo then
					h.at[key], h.min[key], h.qty[key] = nil, nil, nil
				else
					left = true
				end
			end
			if not left then all[m] = nil end
		end
	end
	-- Nothing left: nothing in the saved file either.
	if next(all) == nil then ns.db.seen = nil end
end

-- A browse's results (the game's search bar, Auctionator's, any addon's):
-- each item's lowest price and units, its keys together (a sword's
-- suffixes). The number of items noted.
function S.OnBrowse(results)
	if not (S.atAuctionHouse and type(results) == "table") then return 0 end
	local low, units = {}, {}
	for _, r in ipairs(results) do
		local key = type(r) == "table" and r.itemKey
		local id = type(key) == "table" and tonumber(key.itemID)
		local min, qty = type(r) == "table" and tonumber(r.minPrice), type(r) == "table" and tonumber(r.totalQuantity)
		if id and min and min > 0 and qty and qty > 0 then
			if not low[id] or min < low[id] then low[id] = min end
			units[id] = (units[id] or 0) + qty
		end
	end
	local n = 0
	for id, min in pairs(low) do
		if S.Saw(id, min, units[id], true) then n = n + 1 end
	end
	if n > 0 and ns.Touch then ns.Touch() end
	-- (A craft one of them turned into a loss: Caution.lua. The profession's
	-- window, with an item it shows among them: its figures again.)
	if n > 0 and ns.Caution then ns.Caution.Moved(low) end
	if n > 0 and ns.NativeCraft then ns.NativeCraft.PricesSeen(low) end
	return n
end

-- The browse's whole list once more (the client says it changed: a new
-- browse, or an item's price after its own search): read when it is one
-- page; a longer one came page by page through S.OnBrowse already.
function S.OnBrowseUpdated()
	local get = C_AuctionHouse and C_AuctionHouse.GetBrowseResults
	if not (S.atAuctionHouse and type(get) == "function") then return 0 end
	local ok, results = pcall(get)
	if not (ok and type(results) == "table") or #results > S.BROWSE_BATCH then return 0 end
	return S.OnBrowse(results)
end

-- What the client tells of an answer, when this client says it.
local function told(name, arg)
	local f = C_AuctionHouse and C_AuctionHouse[name]
	if type(f) ~= "function" then return nil end
	local ok, v = pcall(f, arg)
	return ok and v or nil
end

-- A commodity's search: its lowest unit price and the units on sale (all
-- of them, when the client says how many its answer holds in all).
function S.OnCommoditySearch(itemID)
	local count = S.atAuctionHouse and itemID and C_AuctionHouse and C_AuctionHouse.GetNumCommoditySearchResults
		and C_AuctionHouse.GetNumCommoditySearchResults(itemID) or 0
	if count == 0 then return false end
	local min, units = nil, 0
	for k = 1, count do
		local r = C_AuctionHouse.GetCommoditySearchResultInfo(itemID, k)
		local unit = type(r) == "table" and tonumber(r.unitPrice)
		if unit and unit > 0 then
			if not min or unit < min then min = unit end
			units = units + (tonumber(r.quantity) or 0)
		end
	end
	local all = tonumber(told("GetCommoditySearchResultsQuantity", itemID))
	if all and all > units then units = all end
	local saw = min ~= nil and S.Saw(itemID, min, units)
	if saw and ns.Touch then ns.Touch() end
	if saw and ns.Caution then ns.Caution.Moved({ [itemID] = true }) end
	return saw
end

-- A listing of the player's own characters: this character's (the game
-- marks it) or another one's (Rivals.lua tells them by name).
local function ownListing(r)
	if r.containsOwnerItem == true then return true end
	local R = ns.Rivals
	if not (R and R.Sellers) then return false end
	local _, alt = R.Sellers(r)
	return alt == true
end

-- An item's search (one key: an item, a level, a suffix): the lowest
-- unit price and the units of each variant it shows (a piece of gear with
-- a random suffix: its own key, the player's own characters' listings
-- left out, as the scan's variants leave them out: no competition), and
-- of the item itself from the plain copies (from all of them when the key
-- names no suffix: the scan's item price is every copy's too).
function S.OnItemSearch(itemKey)
	local id = S.atAuctionHouse and type(itemKey) == "table" and tonumber(itemKey.itemID)
	local count = id and C_AuctionHouse and C_AuctionHouse.GetNumItemSearchResults and C_AuctionHouse.GetNumItemSearchResults(itemKey) or 0
	if count == 0 then return false end
	local whole = (tonumber(itemKey.itemSuffix) or 0) == 0
	local min, units, vmin, vunits = nil, 0, {}, {}
	for k = 1, count do
		local r = C_AuctionHouse.GetItemSearchResultInfo(itemKey, k)
		local buyout, qty = type(r) == "table" and tonumber(r.buyoutAmount), type(r) == "table" and (tonumber(r.quantity) or 1)
		if buyout and buyout > 0 and qty > 0 then
			local unit = ns.ItemRowUnit(id, buyout, qty)
			local v = type(r.itemLink) == "string" and ns.VariantFromLink(r.itemLink) or ""
			if v ~= "" and not ownListing(r) then
				if not vmin[v] or unit < vmin[v] then vmin[v] = unit end
				vunits[v] = (vunits[v] or 0) + qty
			end
			if v == "" or whole then
				if not min or unit < min then min = unit end
				units = units + qty
			end
		end
	end
	local saw = min ~= nil and S.Saw(id, min, units, true) or false
	for v, m in pairs(vmin) do
		if S.Saw(S.VariantKey(id, v), m, vunits[v], true) then saw = true end
	end
	if saw and ns.Touch then ns.Touch() end
	if saw and ns.Caution then ns.Caution.Moved({ [id] = true }) end
	return saw
end

-- The scan's prices for an item: lowest, market value, units on sale; a
-- search of the same house newer than the scan gives the lowest price and
-- the units, and "search" fourth. The scan's market value stays, never
-- under that lowest price: what the cheap units cost says nothing once they
-- are gone (Black Lotus bought out between the scan and the search, 2g 34s
-- to 6g 16s, was still counted at 2g 34s in what a flask costs).
function S.Price(itemID)
	local s = S.Current()
	local p = s and itemID and s.items[itemID]
	if type(p) ~= "table" then p = nil end
	local min, qty = S.Seen(itemID, pricedSince(s))
	if min then return min, math.max(p and tonumber(p[4] or p[1]) or min, min), qty, "search" end
	if not p then return nil end
	return p[1], p[4] or p[1], p[2]
end

-- A variant's string of a scan (summariseVariants) read: min, qty,
-- auctions, market value and its cheapest levels { p1, q1, … }. nil for
-- anything else.
function S.ParseVariant(text)
	if type(text) ~= "string" then return nil end
	local min, qty, auctions, mv, rest = text:match("^(%d+) (%d+) (%d+) (%d+)(.*)$")
	if not min then return nil end
	local flat = {}
	for v in rest:gmatch("%d+") do flat[#flat + 1] = tonumber(v) end
	return tonumber(min), tonumber(qty), tonumber(auctions), tonumber(mv), flat
end

-- The scan a variant's price comes from: the one the item's prices come
-- from, else this house's last (the app's data knows no variants).
local function variantScan()
	return S.Current() or S.ForHouse(S.Market())
end

-- A variant's own prices (`variant`: ns.VariantFromLink's): lowest,
-- market value, units on sale, its cheapest levels ({ p1, q1, … }, nil
-- from a search), where they come from ("scan" or "search": a search of
-- the variant newer than the scan) and when. nil when neither saw it:
-- other variants are no reference.
function S.VariantPrice(itemID, variant)
	if not (itemID and type(variant) == "string" and variant ~= "") then return nil end
	local s = variantScan()
	local row = s and type(s.variants) == "table" and type(s.variants[itemID]) == "table" and s.variants[itemID][variant]
	local min, qty, _, mv, flat = S.ParseVariant(row)
	local smin, sqty, sat = S.Seen(S.VariantKey(itemID, variant), s and s.market or S.Market(), s and s.at or 0)
	if smin then return smin, math.max(mv or smin, smin), sqty, nil, "search", sat end
	if not min then return nil end
	return min, mv or min, qty, flat, "scan", tonumber(s.at)
end

-- When the lowest price of an item was seen in a search, if that is where
-- it comes from (S.Price's fourth value): the time.
function S.SeenAt(itemID)
	local _, _, at = S.Seen(itemID, pricedSince(S.Current()))
	return at
end

-- «la tua ricerca di 5 min fa» / "your search 5 min ago".
function S.SeenText(at)
	local minutes = math.floor((now() - (tonumber(at) or now())) / 60)
	if minutes < 1 then return ns.T("la tua ricerca di adesso", "your search just now") end
	if minutes < 60 then return string.format(ns.T("la tua ricerca di %d min fa", "your search %d min ago"), minutes) end
	if minutes >= 2880 then return string.format(ns.T("la tua ricerca di %d giorni fa", "your search %d days ago"), math.floor(minutes / 1440)) end
	return string.format(ns.T("la tua ricerca di %d h fa", "your search %d h ago"), math.floor(minutes / 60))
end

-- Who sells an item, as a scan noted it (its sixth field, summarise):
-- { n = sellers, top = the name with the most units, share = their % of
-- the units, levels = { who sells at each cheapest price level, as far as
-- known: a name, false for the player's own characters only, true for
-- listings without a name } }. nil when the scan named nobody for it.
function S.Sellers(scan, itemID)
	local p = type(scan) == "table" and type(scan.items) == "table" and scan.items[itemID]
	local text = type(p) == "table" and p[6]
	if type(text) ~= "string" then return nil end
	local n, top, share, rest = text:match("^(%d+) (%d+) (%d+)(.*)$")
	if not n then return nil end
	local names = type(scan.names) == "table" and scan.names or {}
	local levels = {}
	for mark in rest:gmatch("%S+") do
		if mark == "0" then
			levels[#levels + 1] = false
		else
			local name = names[tonumber(mark)]
			levels[#levels + 1] = type(name) == "string" and name or true
		end
	end
	local name = names[tonumber(top)]
	return { n = tonumber(n), top = type(name) == "string" and name or nil, share = tonumber(share), levels = levels }
end

-- An item's cheapest levels in a scan that somebody else sells at, { p1, q1,
-- p2, q2, … }: what there is to buy (the player's own auctions are none).
-- A scan from before sellers were noted gives them all. Second value: the
-- units of the levels left out.
function S.ToBuy(scan, itemID)
	local p = type(scan) == "table" and type(scan.items) == "table" and scan.items[itemID]
	if type(p) ~= "table" then return {}, 0 end
	local flat = type(p[5]) == "table" and p[5] or { p[1], p[2] }
	local who = S.Sellers(scan, itemID)
	if not who then return flat, 0 end
	local out, own = {}, 0
	for k = 1, #flat - 1, 2 do
		if who.levels[(k + 1) / 2] == false then
			own = own + (tonumber(flat[k + 1]) or 0)
		else
			out[#out + 1], out[#out + 2] = flat[k], flat[k + 1]
		end
	end
	if own == 0 then return flat, 0 end
	return out, own
end

-- The cheapest price of an item in a scan that is under `price` and sold
-- by someone other than the player's own characters, and who sells at it
-- (nil when the scan has no name for it). nil when nothing the scan knows
-- is under it. A scan from before sellers were noted gives its cheapest,
-- whoever sells it.
function S.Under(scan, itemID, price)
	local p = type(scan) == "table" and type(scan.items) == "table" and scan.items[itemID]
	local first = type(p) == "table" and tonumber(p[1])
	if not (first and tonumber(price)) then return nil end
	local who = S.Sellers(scan, itemID)
	if not who then
		if first < price then return first end
		return nil
	end
	local flat = type(p[5]) == "table" and p[5] or {}
	for i, seller in ipairs(who.levels) do
		local at = tonumber(flat[2 * i - 1])
		if not at or at >= price then return nil end
		if seller then return at, type(seller) == "string" and seller or nil end
	end
	-- The levels it can tell about are all the player's own: past them
	-- the scan does not say.
	return nil
end

-- One line for an item's tooltip (with Shift), from the scan of this
-- house: how many sellers it has, and the one holding at least half the
-- units («3 venditori · Nome ha il 70%»). nil when the scan named none.
function S.SellersText(itemID)
	local who = S.Sellers(S.ForHouse(S.Market()), itemID)
	if not (who and who.n and who.n > 0) then return nil end
	local text = who.n == 1 and ns.T("1 venditore", "1 seller") or string.format(ns.T("%d venditori", "%d sellers"), who.n)
	if who.top and who.share and who.share >= 50 then
		text = text .. " · " .. string.format(ns.T("%s ha il %d%%", "%s holds %d%%"), ns.Plain(who.top), who.share)
	end
	return text
end

local function houseLabel(market)
	local side = type(market) == "string" and market:match("(%a+)$")
	if side == "neutral" then return "Blackwater" end
	if side == "alliance" then return ns.T("Alleanza", "Alliance") end
	if side == "horde" then return ns.T("Orda", "Horde") end
	return nil
end
S.HouseLabel = houseLabel

-- Realm rulesets as the game's clients call them.
local RULESETS = {
	normal = { "Normale", "Normal" }, pvp = { "PvP", "PvP" }, rp = { "GdR", "RP" }, ["rp-pvp"] = { "GdR-PvP", "RP-PvP" },
	hardcore = { "Hardcore", "Hardcore" },
}

-- A market's key in the player's words: "eu/rp/alliance" → «EU · GdR ·
-- Alleanza»; a goblin town's house «EU · Normale · Blackwater». The
-- character's own market without `market`; nil for a key that is none.
function S.MarketText(market)
	if market == nil then market = S.Market and S.Market() end
	if type(market) ~= "string" then return nil end
	local region, ruleset, house = market:match("^([^/]+)/([^/]+)/([^/]+)$")
	if not region then return nil end
	local r = RULESETS[ruleset]
	return string.format("%s · %s · %s", region:upper(), r and ns.T(r[1], r[2]) or ruleset, houseLabel(market) or house)
end

-- "scan 5 min ago" / "scansione di 5 min fa" (nil without a scan); the
-- house is named when it is not the one the player is at. `s`: a scan
-- (the one prices come from by default).
function S.AgeText(s)
	s = s or S.Current()
	if not s then return nil end
	local minutes = math.floor((now() - (tonumber(s.at) or now())) / 60)
	local text = (minutes < 1 and ns.T("scansione di adesso", "scan just now"))
		or (minutes < 60 and string.format(ns.T("scansione di %d min fa", "scan %d min ago"), minutes))
		or (minutes < 48 * 60 and string.format(ns.T("scansione di %d h fa", "scan %d h ago"), math.floor(minutes / 60)))
		or string.format(ns.T("scansione di %d g fa", "scan %d d ago"), math.floor(minutes / 1440))
	local label = s.market ~= S.Market() and houseLabel(s.market)
	if label then text = text .. " · " .. label end
	return text
end

-- Opening the auction house scans it by itself (a few seconds later, so
-- the window and other addons settle first), when the last scan of this
-- house is over half an hour old. The quiet check of your auctions (the game's Auctions
-- tab, AuctionQueue.lua) goes first: while it runs, the scan waits for it.
-- While the window stays open it is asked again every minute: the house
-- opened too soon after another scan, or kept open for longer than that,
-- is read as soon as it is due.
-- /ac autoscan (or the options page) turns it off.
local AUTO_AFTER = 30 * 60
S.AGAIN = 60
function S.AutoScanDue()
	S.Watchdog()
	if not (ns.db and ns.db.settings.autoScan ~= false) or S.running or S.Wait() > 0 then return false end
	-- Another addon scans by itself (Coexist.lua): its scan is read instead.
	if ns.Coexist and ns.Coexist.ScanLeftTo() then return false end
	local last = S.ForHouse(S.Market())
	return not last or now() - (tonumber(last.at) or 0) >= AUTO_AFTER
end

local function autoStart()
	if not (S.atAuctionHouse and S.AutoScanDue()) then return end
	if ns.Queue and ns.Queue.Searching and ns.Queue.Searching() or ns.Basket and ns.Basket.Searching() then
		S.waitQueue = true
		return
	end
	S.Start()
end

-- The check of your auctions is over: a scan that waited for it starts.
function S.OnQueueIdle()
	if S.waitQueue then
		S.waitQueue = nil
		autoStart()
	end
end

-- Something of the player's under way in the window: goods in the sell
-- window, or a purchase page open. (A scan's new prices would write the
-- price again under the pointer.)
function S.Busy()
	local ah = AuctionHouseFrame
	if type(ah) ~= "table" then return false end
	for _, name in ipairs({ "CommoditiesSellFrame", "ItemSellFrame" }) do
		local f = ah[name]
		if type(f) == "table" and type(f.GetItem) == "function" and f.IsShown and f:IsShown() then
			local ok, item = pcall(f.GetItem, f)
			if ok and item then return true end
		end
	end
	for _, name in ipairs({ "CommoditiesBuyFrame", "ItemBuyFrame" }) do
		local f = ah[name]
		if type(f) == "table" and f.IsShown and f:IsShown() then return true end
	end
	return false
end

-- Asked again while the window is open (S.AGAIN).
function S.Again()
	if S.atAuctionHouse and not ns.InCombat() and not S.Busy() then autoStart() end
end

ns.On("AUCTION_HOUSE_SHOW", function()
	S.atAuctionHouse = true
	if not S.again and C_Timer and C_Timer.NewTicker then S.again = C_Timer.NewTicker(S.AGAIN, function() ns.Safe(S.Again) end) end
	if S.AutoScanDue() then
		if C_Timer and C_Timer.After then C_Timer.After(3, function() ns.Safe(autoStart) end) else autoStart() end
	end
end)
ns.On("AUCTION_HOUSE_CLOSED", function()
	S.atAuctionHouse, S.waitQueue = false, nil
	if S.again then
		if S.again.Cancel then S.again:Cancel() end
		S.again = nil
	end
	-- The listings may go with the window: a scan not answered yet is
	-- dropped, one being read says at its end whether it read them all.
	if S.running then
		if S.acc then S.closed = true else ns.Safe(interrupted) end
	end
end)
ns.On("REPLICATE_ITEM_LIST_UPDATE", function() ns.Safe(S.OnReplicate) end)
-- The game's own searches, whoever made them: their lowest prices.
ns.On("AUCTION_HOUSE_BROWSE_RESULTS_ADDED", function(_, added) ns.Safe(S.OnBrowse, added) end)
ns.On("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED", function() ns.Safe(S.OnBrowseUpdated) end)
ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, itemID) ns.Safe(S.OnCommoditySearch, itemID) end)
ns.On("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey) ns.Safe(S.OnItemSearch, itemKey) end)
-- What is over a week old goes at login.
ns.On("PLAYER_LOGIN", function() ns.Safe(S.PruneSeen) end)
