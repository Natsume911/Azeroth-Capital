-- Azeroth Capital — the full auction house scan: every listing of the house
-- you stand at, in one request (the server allows one about every 15
-- minutes), summed up per item: the lowest unit price, the units and
-- auctions on sale, a market value and the cheapest price levels. Tooltips
-- and the terminal use it at once when it is newer than the app's data; the
-- app imports it at the next save as a price source of its own.
--
-- Reading 80 000 listings at once would freeze the game for a moment, and
-- so would summing them up and adding them to the record of the house:
-- the whole scan is a job done a few milliseconds a frame, and what it
-- changes is written in one go once it is all worked out.

local _, ns = ...
local S = {}
ns.Scan = S

local COOLDOWN = 15 * 60
local LEVELS = 5     -- cheapest price levels kept per item
local CHEAPEST = 0.15 -- share of the cheapest units the market value is made of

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

-- The scan's progress goes on the auction panel's status line, not in chat.
local function say(text)
	S.status, S.statusAt = text, now()
	if ns.AuctionUI and ns.AuctionUI.Refresh then ns.Safe(ns.AuctionUI.Refresh) end
end

-- The very first scan (none was ever completed) says in chat when it
-- starts and when it ends, with what to do next: the auction panel that
-- shows its progress is off by default. Later scans are silent.
local function panelShown()
	local UI = ns.AuctionUI
	return UI and UI.frame and UI.frame.IsShown and UI.frame:IsShown() and true or false
end
local function firstStart()
	S.first = S.Last() == nil
	if S.first and not panelShown() then
		ns.Print(ns.T("leggo i prezzi della casa d'aste (pochi secondi, tieni aperta la finestra)…", "reading the auction house's prices (a few seconds, keep the window open)…"))
	end
end
local function firstEnd(count)
	if not S.first then return end
	S.first = nil
	if panelShown() then return end
	ns.Print(string.format(ns.T("prezzi letti: %d oggetti. Passa il mouse su un oggetto: il tooltip dice cosa farne. Poi apri la tua professione: ogni ricetta mostra quanto rende.",
		"prices read: %d items. Hover over an item: the tooltip says what to do with it. Then open your profession: each recipe shows what it earns."), count))
end

-- A scan that hears nothing for a minute (no answer from the server, or a
-- read that broke half-way) is given up, so the next one can start.
-- Checked every minute while a scan runs, and again before any new one.
function S.Watchdog()
	if S.running and now() - (S.progressAt or 0) > STALL then
		S.running, S.acc, S.job = false, nil, nil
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
function S.Market()
	local c = ns.Char()
	local region = (ns.db and ns.db.client and ns.db.client.region) or (c and c.region) or "eu"
	local ruleset = (c and c.ruleset ~= "auto" and c.ruleset) or "normal"
	local house = ns.CurrentHouse and ns.CurrentHouse() == "neutral" and "neutral" or ((UnitFactionGroup and UnitFactionGroup("player")) or "alliance"):lower()
	return string.format("%s/%s/%s", region, ruleset, house)
end

-- Starts a scan; only at the auction house.
function S.Start()
	if not (C_AuctionHouse and C_AuctionHouse.ReplicateItems and C_AuctionHouse.GetNumReplicateItems) then
		S.status = ns.T("Questo client non permette la scansione completa.", "This client does not allow a full scan.")
		return false
	end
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

-- Sums up the listings read: { [itemID] = { [unitPrice] = units,
-- auctions = listings } }. The prices of an item are sorted as plain
-- numbers in one list used again for every item: a table per price level
-- made tens of megabytes of garbage.
local function summarise(acc)
	local items, count = {}, 0
	local prices, size = {}, 0
	for id, byPrice in pairs(acc) do
		local n, total = 0, 0
		for price, units in pairs(byPrice) do
			if price ~= "auctions" then
				n = n + 1
				prices[n] = price
				total = total + units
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
		items[id] = { prices[1], total, byPrice.auctions, S.MarketValue(prices, byPrice, total), flat }
		count = count + 1
		if count % 16 == 0 then pause() end
	end
	return items, count
end

-- Runs f(...) as a part of the job: an error in it is recorded and ends
-- only that part, as ns.Safe does for a call made in one go, and it may
-- still wait for the next frame.
local function part(f, ...)
	local co = coroutine.create(f)
	local ok, res = coroutine.resume(co, ...)
	while ok and coroutine.status(co) ~= "dead" do
		coroutine.yield()
		ok, res = coroutine.resume(co)
	end
	if not ok then ns.RecordError(res) end
	return ok, res
end

-- The listings, read until the frame's share of work is used (the
-- clock is looked at every 32 listings). The auctions of an item are
-- counted in its own table: a second table as large as the house grew
-- (and was rebuilt) in the same frames.
local function read()
	local V = ns.Vendor
	local acc, total = S.acc, S.total
	while S.index < total do
		local first = S.index
		local last = math.min(total, first + 32) - 1
		for i = first, last do
			local _, _, count, _, _, _, _, _, _, buyout, _, _, _, owner, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(i)
			if itemID and type(buyout) == "number" and buyout > 0 and type(count) == "number" and count > 0 then
				local unit = math.floor(buyout / count)
				local byPrice = acc[itemID]
				if not byPrice then byPrice = { auctions = 0 } acc[itemID] = byPrice end
				byPrice[unit] = (byPrice[unit] or 0) + count
				byPrice.auctions = byPrice.auctions + 1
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
	-- Every listing read: the scan's time and the house's scan before it,
	-- as at this moment, though the rest takes a few more frames.
	local at, market = now(), S.market
	local previous = S.ForHouse(market)
	say(ns.T("Scansione: preparo i prezzi…", "Scan: working out the prices…"))
	local items, count = summarise(S.acc)
	local scan = { at = at, market = market, listings = S.read, items = items }
	-- The record of the house, worked out without being written yet.
	local H, change = ns.History, nil
	if H then
		local ok, res = part(H.Prepare, scan, previous, pause)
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
	if H and change then ns.Safe(H.Commit, change) end
	-- The merchant's prices after the record, in the next frame.
	coroutine.yield()
	if ns.Vendor then ns.Safe(ns.Vendor.EndScan, scan.at) end
	coroutine.yield()
	-- What the panels ask of the new prices first, worked out ahead.
	if H and H.Warm then
		part(H.Warm, pause)
		coroutine.yield()
	end
	S.running, S.acc = false, nil
	say(string.format(ns.T("Prezzi aggiornati: %d inserzioni, %d oggetti.", "Prices updated: %d listings, %d items."), S.read, count))
	firstEnd(count)
	if ns.Terminal and ns.Terminal.Refresh then ns.Safe(ns.Terminal.Refresh) end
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
	repeat
		local ok, err = coroutine.resume(job)
		if not ok then
			S.job = nil
			ns.RecordError(err)
			return
		end
	until timers or coroutine.status(job) == "dead"
	if coroutine.status(job) == "dead" then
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
	S.total = C_AuctionHouse.GetNumReplicateItems() or 0
	S.index, S.read, S.acc = 0, 0, {}
	if ns.Vendor then ns.Vendor.BeginScan(S.market) end
	watch()
	if S.total == 0 then
		S.running, S.acc = false, nil
		say(ns.T("La casa d'aste non ha risposto: riprova tra qualche minuto.", "The auction house did not answer: try again in a few minutes."))
		return
	end
	S.saidAt = nil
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
		if s and (tonumber(d.generated) or 0) < (tonumber(s.at) or 0) then return s end
		return nil
	end
	return S.ForHouse(S.Market()) or S.Last()
end

-- The scan's prices for an item: lowest, market value, units on sale.
function S.Price(itemID)
	local s = S.Current()
	local p = s and itemID and s.items[itemID]
	if type(p) ~= "table" then return nil end
	return p[1], p[4] or p[1], p[2]
end

local function houseLabel(market)
	local side = type(market) == "string" and market:match("(%a+)$")
	if side == "neutral" then return "Blackwater" end
	if side == "alliance" then return ns.T("Alleanza", "Alliance") end
	if side == "horde" then return ns.T("Orda", "Horde") end
	return nil
end
S.HouseLabel = houseLabel

-- "scan 5 min ago" / "scansione di 5 min fa" (nil without a scan); the
-- house is named when it is not the one the player is at.
function S.AgeText()
	local s = S.Current()
	if not s then return nil end
	local minutes = math.floor((now() - (tonumber(s.at) or now())) / 60)
	local text = (minutes < 1 and ns.T("scansione di adesso", "scan just now"))
		or (minutes < 60 and string.format(ns.T("scansione di %d min fa", "scan %d min ago"), minutes))
		or string.format(ns.T("scansione di %d h fa", "scan %d h ago"), math.floor(minutes / 60))
	local label = s.market ~= S.Market() and houseLabel(s.market)
	if label then text = text .. " · " .. label end
	return text
end

-- Opening the auction house scans it by itself (a few seconds later, so
-- the window and other addons settle first), when the last scan is over
-- half an hour old. The auction panel's own searches go first: while they
-- run, the scan waits for them and the panel says so. /ac autoscan (or the
-- options page) turns it off.
local AUTO_AFTER = 30 * 60
function S.AutoScanDue()
	S.Watchdog()
	if not (ns.db and ns.db.settings.autoScan ~= false) or S.running or S.Wait() > 0 then return false end
	local last = S.Last()
	return not last or now() - (tonumber(last.at) or 0) >= AUTO_AFTER
end

local function autoStart()
	if not (S.atAuctionHouse and S.AutoScanDue()) then return end
	if ns.Queue and ns.Queue.Searching and ns.Queue.Searching() then
		S.waitQueue = true
		say(ns.T("Scansione di tutta la casa dopo le ricerche del pannello.", "Whole-house scan after the panel's searches."))
		return
	end
	S.Start()
end

-- The panel's searches are over: a scan that waited for them starts.
function S.OnQueueIdle()
	if S.waitQueue then
		S.waitQueue = nil
		autoStart()
	end
end

ns.On("AUCTION_HOUSE_SHOW", function()
	S.atAuctionHouse = true
	if S.AutoScanDue() then
		if C_Timer and C_Timer.After then C_Timer.After(3, function() ns.Safe(autoStart) end) else autoStart() end
	end
end)
ns.On("AUCTION_HOUSE_CLOSED", function()
	S.atAuctionHouse, S.waitQueue = false, nil
	-- The listings go with the window: a scan not read yet is dropped.
	if S.running and not S.acc then S.running = false end
end)
ns.On("REPLICATE_ITEM_LIST_UPDATE", function() ns.Safe(S.OnReplicate) end)
