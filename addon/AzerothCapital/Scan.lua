-- Azeroth Capital — the full auction house scan: every listing of the house
-- you stand at, in one request (the server allows one about every 15
-- minutes), summed up per item: the lowest unit price, the units and
-- auctions on sale, a market value and the cheapest price levels. Tooltips
-- and the terminal use it at once when it is newer than the app's data; the
-- app imports it at the next save as a price source of its own.
--
-- Reading 80 000 listings at once would freeze the game for a moment: they
-- are read in slices, one per frame.

local _, ns = ...
local S = {}
ns.Scan = S

local COOLDOWN = 15 * 60
local SLICE = 1500   -- listings read per frame
local LEVELS = 5     -- cheapest price levels kept per item
local CHEAPEST = 0.15 -- share of the cheapest units the market value is made of

local STALL = 60     -- seconds with no answer and no slice read: the scan is given up

local function now() return ns.Now() end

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
		S.running, S.acc, S.auctions = false, nil, nil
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

-- The market value of an item from its price levels: the weighted mean of
-- its cheapest units (15 % of those on sale, at least one), so a few
-- absurd listings at the top move nothing.
function S.MarketValue(levels, total)
	local want = math.max(1, math.floor(total * CHEAPEST + 0.5))
	local units, sum = 0, 0
	for _, l in ipairs(levels) do
		local take = math.min(l[2], want - units)
		units, sum = units + take, sum + take * l[1]
		if units >= want then break end
	end
	return units > 0 and math.floor(sum / units + 0.5) or nil
end

-- Sums up the listings read: { [itemID] = { [unitPrice] = units } } and
-- auctions per item.
local function summarise(acc, auctions)
	local items, count = {}, 0
	for id, byPrice in pairs(acc) do
		local levels, total = {}, 0
		for price, units in pairs(byPrice) do
			levels[#levels + 1] = { price, units }
			total = total + units
		end
		table.sort(levels, function(a, b) return a[1] < b[1] end)
		local flat = {}
		for i = 1, math.min(LEVELS, #levels) do
			flat[#flat + 1] = levels[i][1]
			flat[#flat + 1] = levels[i][2]
		end
		items[id] = { levels[1][1], total, auctions[id] or 0, S.MarketValue(levels, total), flat }
		count = count + 1
	end
	return items, count
end

local function finish()
	local items, count = summarise(S.acc, S.auctions)
	local scan = { at = now(), market = S.market, listings = S.read, items = items }
	local db = ns.db
	if type(db.scans) ~= "table" then db.scans = {} end
	-- The house's scan before this one (for the sales between them); the
	-- newest scan of another house is kept by its market.
	local previous = S.ForHouse(scan.market)
	local old = S.Last()
	if old and type(old.market) == "string" and old.market ~= scan.market then db.scans[old.market] = old end
	db.scans[scan.market or ""] = nil
	for m, o in pairs(db.scans) do
		if type(o) ~= "table" or now() - (tonumber(o.at) or 0) > HOUSE_KEEP then db.scans[m] = nil end
	end
	db.scan = scan
	if ns.History then ns.Safe(ns.History.Record, scan, previous) end
	if ns.Vendor then ns.Safe(ns.Vendor.EndScan, scan.at) end
	S.running, S.acc, S.auctions = false, nil, nil
	say(string.format(ns.T("Prezzi aggiornati: %d inserzioni, %d oggetti.", "Prices updated: %d listings, %d items."), S.read, count))
	firstEnd(count)
	if ns.Terminal and ns.Terminal.Refresh then ns.Safe(ns.Terminal.Refresh) end
	-- What is on sale decides which of the plan's sets can be completed.
	if ns.NativeAuction and ns.NativeAuction.RefreshChips then ns.Safe(ns.NativeAuction.RefreshChips) end
end

-- Reads one slice of the listings, then the next on the next frame.
local function readSlice()
	if not S.running then return end
	local V = ns.Vendor
	local last = math.min(S.total, S.index + SLICE) - 1
	for i = S.index, last do
		local _, _, count, _, _, _, _, _, _, buyout, _, _, _, owner, _, _, itemID = C_AuctionHouse.GetReplicateItemInfo(i)
		if itemID and type(buyout) == "number" and buyout > 0 and type(count) == "number" and count > 0 then
			local unit = math.floor(buyout / count)
			local byPrice = S.acc[itemID]
			if not byPrice then byPrice = {} S.acc[itemID] = byPrice end
			byPrice[unit] = (byPrice[unit] or 0) + count
			S.auctions[itemID] = (S.auctions[itemID] or 0) + 1
			S.read = S.read + 1
			-- The same listing, for the merchant's price (Vendor.lua).
			if V then V.Collect(i, itemID, count, buyout, owner) end
		end
	end
	S.index = last + 1
	S.progressAt = now()
	say(string.format(ns.T("Scansione: leggo %d di %d inserzioni…", "Scan: reading %d of %d listings…"), S.index, S.total))
	if S.index >= S.total then
		finish()
	elseif C_Timer and C_Timer.After then
		C_Timer.After(0, function() ns.Safe(readSlice) end)
	else
		readSlice()
	end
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
	S.index, S.read, S.acc, S.auctions = 0, 0, {}, {}
	if ns.Vendor then ns.Vendor.BeginScan(S.market) end
	watch()
	if S.total == 0 then
		S.running, S.acc = false, nil
		say(ns.T("La casa d'aste non ha risposto: riprova tra qualche minuto.", "The auction house did not answer: try again in a few minutes."))
		return
	end
	readSlice()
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
