-- Azeroth Capital — facts the game client knows about items and merchants.
--
--   items     : sell price, required level, class, binding of every item seen
--               in the bags and bank (C_Item.GetItemInfo);
--   merchants : what each merchant you open sells, for gold or for
--               Merchant's Favor (currency 3402), with the client build it
--               was seen under (`b`: prices change with hotfixes) and the
--               character who saw it (`c`); the other characters who saw
--               that merchant keep their own gold prices (`own`, by GUID:
--               reputation discounts).
--
-- The desktop app uses them for vendor resale, the value of a Favor point,
-- vendor-bought reagents and the demand forecast. Read-only.

local _, ns = ...

local FAVOR = 3402
local MAX_ITEMS = 20000
local MAX_MERCHANTS = 300
-- Other characters whose own prices a merchant keeps (the latest).
local MAX_OWN = 4
local REFRESH = 30 * 86400 -- item facts older than this are read again

local pending = {}
local itemCount

local function countItems()
	local n = 0
	for _ in pairs(ns.db.items) do n = n + 1 end
	return n
end

-- The client's build number: facts read under another build are read
-- again (a patch can change a merchant's price).
local function buildNumber()
	if not GetBuildInfo then return nil end
	local _, number = GetBuildInfo()
	return tonumber(number)
end

-- Records the facts of one item, now or when the client has loaded it.
-- `force`: read again even if recent (Vendor.lua, a price that changed).
function ns.NoteItem(itemID, force)
	if not (ns.db and itemID and C_Item and C_Item.GetItemInfo) then return end
	ns.db.items = ns.db.items or {}
	local known = ns.db.items[itemID]
	if not force and known and known.v == buildNumber() and ns.Now() - (known.t or 0) < REFRESH then return end
	itemCount = itemCount or countItems()
	if not known and itemCount >= MAX_ITEMS then return end
	local name, _, quality, level, minLevel, _, _, stack, equipLoc, _, sellPrice, classID, subclassID, bindType = C_Item.GetItemInfo(itemID)
	if not name then
		-- Not in the client cache yet: GET_ITEM_INFO_RECEIVED follows.
		if not pending[itemID] and C_Item.RequestLoadItemDataByID then
			pending[itemID] = true
			C_Item.RequestLoadItemDataByID(itemID)
		end
		return
	end
	pending[itemID] = nil
	if not known then itemCount = itemCount + 1 end
	ns.db.items[itemID] = {
		-- What a merchant pays for one unit (the client's sellPrice; 0: no
		-- merchant buys it), read under client build `v`, at `t`.
		s = sellPrice or 0,
		v = buildNumber(),
		n = type(name) == "string" and ns.Plain(name):sub(1, 80) or nil,
		r = minLevel or 0,
		c = classID,
		u = subclassID,
		q = quality,
		st = stack,
		b = bindType,
		l = (level or 0) > 0 and level or nil,
		e = (type(equipLoc) == "string" and equipLoc ~= "") and equipLoc or nil,
		t = ns.Now(),
	}
end

ns.On("GET_ITEM_INFO_RECEIVED", function(_, itemID, success)
	if success and pending[itemID] then
		pending[itemID] = nil
		ns.NoteItem(itemID)
	end
end)

-- ------------------------------------------------------------- merchants

local merchantOpen = false
-- Raised each time a merchant is recorded (see ns.VendorBuyPrice).
local merchantStamp = 0

local function npcID()
	local guid = UnitGUID and UnitGUID("npc")
	if type(guid) ~= "string" then return nil end
	local kind, _, _, _, _, id = strsplit("-", guid)
	if kind ~= "Creature" and kind ~= "Vehicle" then return nil end
	return tonumber(id)
end

local function favorCost(index)
	if not (GetMerchantItemCostInfo and GetMerchantItemCostItem) then return nil end
	for j = 1, (GetMerchantItemCostInfo(index) or 0) do
		local _, value, link = GetMerchantItemCostItem(index, j)
		local currency = type(link) == "string" and tonumber(link:match("currency:(%d+)"))
		if currency == FAVOR and value and value > 0 then return value end
	end
	return nil
end

-- The client's version and build number ("1.60.1.71309"): what an offer
-- is seen under.
function ns.ClientBuild()
	if not GetBuildInfo then return nil end
	local version, number = GetBuildInfo()
	if type(version) ~= "string" or version == "" then return nil end
	number = tostring(number or "")
	if number:match("^%d+$") then return version .. "." .. number end
	return version
end

-- The gold prices of a merchant's visit, by item.
local function goldPrices(items)
	local p = {}
	for _, e in ipairs(type(items) == "table" and items or {}) do
		if type(e) == "table" and e.i and tonumber(e.p) and not e.f then p[e.i] = e.p end
	end
	return p
end

-- The other characters' own prices at a merchant, the previous visitor's
-- among them when another character comes now (`guid`): at most MAX_OWN,
-- the latest.
local function ownPrices(old, guid)
	local own = {}
	if type(old) ~= "table" then return nil end
	for g, o in pairs(type(old.own) == "table" and old.own or {}) do
		if g ~= guid and type(o) == "table" then own[g] = o end
	end
	if type(old.c) == "string" and old.c ~= guid then
		local p = goldPrices(old.items)
		if next(p) then own[old.c] = { at = old.at, b = old.b, f = old.faction, p = p } end
	end
	local list = {}
	for g, o in pairs(own) do list[#list + 1] = { g, tonumber(o.at) or 0 } end
	if #list > MAX_OWN then
		table.sort(list, function(a, b) return a[2] > b[2] end)
		for k = MAX_OWN + 1, #list do own[list[k][1]] = nil end
	end
	return next(own) and own or nil
end

function ns.CaptureMerchant()
	if not merchantOpen or not (C_MerchantFrame and C_MerchantFrame.GetItemInfo and GetMerchantNumItems) then return end
	local id = npcID()
	if not id then return end
	ns.db.merchants = ns.db.merchants or {}
	local list = {}
	for i = 1, (GetMerchantNumItems() or 0) do
		local info = C_MerchantFrame.GetItemInfo(i)
		local itemID = GetMerchantItemID and GetMerchantItemID(i)
		if info and itemID then
			local entry = { i = itemID, n = info.stackCount or 1 }
			if (info.price or 0) > 0 then entry.p = info.price end
			if info.numAvailable and info.numAvailable >= 0 then entry.a = info.numAvailable end
			if info.hasExtendedCost then entry.f = favorCost(i) end
			if entry.p or entry.f then list[#list + 1] = entry end
			ns.NoteItem(itemID)
		end
	end
	if #list == 0 then return end
	local name = UnitName and UnitName("npc")
	local c = ns.Char()
	local guid = UnitGUID and UnitGUID("player")
	if type(guid) ~= "string" or (ns.Secret and ns.Secret(guid)) then guid = nil end
	for _, e in ipairs(list) do
		if e.a then ns.NoteStock(id, e.i, e.a) end
	end
	local own = ownPrices(ns.db.merchants[id], guid)
	ns.db.merchants[id] = { name = name, at = ns.Now(), faction = c and c.faction, b = ns.ClientBuild(), c = guid, items = list, own = own }
	merchantStamp = merchantStamp + 1
	-- Keep the most recently visited merchants.
	local ids = {}
	for k, m in pairs(ns.db.merchants) do ids[#ids + 1] = { k, m.at or 0 } end
	if #ids > MAX_MERCHANTS then
		table.sort(ids, function(a, b) return a[2] < b[2] end)
		for k = 1, #ids - MAX_MERCHANTS do ns.db.merchants[ids[k][1]] = nil end
	end
end

-- ----------------------------------------------------------- restocks
-- Goods in limited supply (a recipe a merchant sells one at a time) come
-- back on a timer of their own. Each visit notes how many the merchant has
-- (`ns.db.stock["<npc>:<item>"]`): `o` = the latest observations as flat
-- time, count pairs (at most STOCK_OBS); `r` = the restocks seen, each as
-- the window it happened in (flat earliest, latest; at most STOCK_EVENTS).
-- From two restocks seen in narrow windows the interval is estimated, and
-- with it when the next is due. No data of other projects: only what this
-- player's own visits saw.
local STOCK_OBS, STOCK_EVENTS = 24, 8
local STOCK_EVERY = 300       -- an unchanged count is noted again after 5 min
local STOCK_NARROW = 30 * 60  -- a restock window this narrow is usable
local STOCK_GAP = 8 * 3600    -- intervals longer than this are not trusted
local STOCK_KEEP = 30 * 86400 -- histories untouched this long are dropped

function ns.NoteStock(npc, item, count, at)
	if not (npc and item and tonumber(count)) then return end
	local db = ns.db
	if type(db.stock) ~= "table" then db.stock = {} end
	at = at or ns.Now()
	local key = tostring(npc) .. ":" .. tostring(item)
	local h = db.stock[key]
	if type(h) ~= "table" then h = { o = {}, r = {} } db.stock[key] = h end
	local o, r = h.o, h.r
	local n = #o
	local lastT, lastN = tonumber(o[n - 1]), tonumber(o[n])
	if lastT and lastN == count and at - lastT < STOCK_EVERY then return end
	if lastT and lastN and count > lastN and at > lastT then
		r[#r + 1], r[#r + 2] = lastT, at
		while #r > STOCK_EVENTS * 2 do table.remove(r, 1) table.remove(r, 1) end
	end
	o[n + 1], o[n + 2] = at, count
	while #o > STOCK_OBS * 2 do table.remove(o, 1) table.remove(o, 1) end
	h.at = at
	-- Old histories go (a merchant not visited for a month).
	for k, v in pairs(db.stock) do
		if type(v) ~= "table" or at - (tonumber(v.at) or 0) > STOCK_KEEP then db.stock[k] = nil end
	end
end

-- What the visits tell of an item's restocks at a merchant: { period
-- (seconds, nil until two usable restocks), seen (restocks seen), count
-- (the last count seen), at (when), next (the next restock's expected
-- time, when the period is known and the merchant had none) }.
function ns.StockEstimate(npc, item)
	local h = ns.db and type(ns.db.stock) == "table" and ns.db.stock[tostring(npc) .. ":" .. tostring(item)]
	if type(h) ~= "table" then return nil end
	local o, r = h.o or {}, h.r or {}
	local out = { seen = #r / 2, count = tonumber(o[#o]), at = tonumber(o[#o - 1]) }
	-- Intervals between consecutive restocks seen in narrow windows: the
	-- shortest is the timer (a longer one is several restocks missed).
	local best
	for k = 1, #r - 3, 2 do
		local lo1, hi1, lo2, hi2 = r[k], r[k + 1], r[k + 2], r[k + 3]
		if hi1 - lo1 <= STOCK_NARROW and hi2 - lo2 <= STOCK_NARROW then
			local gap = (lo2 + hi2) / 2 - (lo1 + hi1) / 2
			if gap > 0 and gap <= STOCK_GAP and (not best or gap < best) then best = gap end
		end
	end
	out.period = best and math.floor(best + 0.5) or nil
	if out.period and out.count == 0 and #r >= 2 then
		local last = (r[#r - 1] + r[#r]) / 2
		local due = last + out.period
		while due < (out.at or 0) do due = due + out.period end
		out.next = math.floor(due + 0.5)
	end
	return out
end

-- The tooltip's line on an item's restocks at the merchants this player
-- visited: «Nergal: di nuovo tra circa 35 min (ogni ~2 h, 3 volte viste)»;
-- nil when the visits tell nothing yet.
function ns.RestockLine(itemID)
	local stock = ns.db and ns.db.stock
	if type(stock) ~= "table" or not itemID then return nil end
	local suffix = ":" .. tostring(itemID)
	local best, bestName
	for key in pairs(stock) do
		if key:sub(-#suffix) == suffix then
			local npc = key:sub(1, #key - #suffix)
			local e = ns.StockEstimate(npc, itemID)
			if e and e.period and (not best or (e.next or math.huge) < (best.next or math.huge)) then
				best = e
				local m = ns.db.merchants and ns.db.merchants[tonumber(npc) or npc]
				bestName = m and m.name or nil
			end
		end
	end
	if not best then return nil end
	local function span(s)
		if s >= 5400 then return (string.format("%.1f h", s / 3600):gsub("%.0 h", " h")) end
		return string.format("%d min", math.max(1, math.floor(s / 60 + 0.5)))
	end
	local who = bestName and (bestName .. ": ") or ""
	local every = string.format(ns.T("ogni ~%s, %d volte viste", "every ~%s, seen %d times"), span(best.period), best.seen)
	if best.next then
		local wait = best.next - ns.Now()
		if wait > 0 then
			return who .. string.format(ns.T("di nuovo tra circa %s (%s)", "back in about %s (%s)"), span(wait), every)
		end
		return who .. string.format(ns.T("dovrebbe essere di nuovo disponibile (%s)", "should be back now (%s)"), every)
	end
	return who .. string.format(ns.T("si rifornisce %s", "restocks %s"), every)
end

-- What a merchant charges for one unit of an item, from the merchants
-- visited (gold prices of goods in unlimited supply) or, failing that, the
-- app's shopping list. nil when no merchant is known to sell it.
-- The cheapest unit price per item over the merchants visited, worked out
-- once and again only when a merchant is recorded: the recipe lists ask
-- for hundreds of prices at a time.
local vendorIndex, vendorOf, vendorStamp = nil, nil, -1
local function vendorPrices()
	local merchants = ns.db and ns.db.merchants
	if vendorIndex and merchants == vendorOf and vendorStamp == merchantStamp then return vendorIndex end
	vendorIndex, vendorOf, vendorStamp = {}, merchants, merchantStamp
	for _, m in pairs(merchants or {}) do
		for _, e in ipairs(type(m) == "table" and m.items or {}) do
			if e.i and tonumber(e.p) and not e.f and not e.a then
				local unit = e.p / math.max(1, tonumber(e.n) or 1)
				if not vendorIndex[e.i] or unit < vendorIndex[e.i] then vendorIndex[e.i] = unit end
			end
		end
	end
	return vendorIndex
end

-- Changes each time a merchant is recorded: lists built from the merchants
-- seen know when to be built again.
function ns.MerchantStamp()
	return merchantStamp
end

function ns.VendorBuyPrice(itemID)
	local best = vendorPrices()[itemID]
	if best then return best end
	for _, l in ipairs((ns.Lists and ns.AppData and ns.AppData() and ns.Lists().shopping) or {}) do
		if l.i == itemID and l.vendor and tonumber(l.max) then return tonumber(l.max) end
	end
	return nil
end

ns.On("MERCHANT_SHOW", function()
	merchantOpen = true
	ns.Debounce("merchant", 0.5, ns.CaptureMerchant)
end)
ns.On("MERCHANT_UPDATE", function() ns.Debounce("merchant", 0.5, ns.CaptureMerchant) end)
ns.On("MERCHANT_CLOSED", function() merchantOpen = false end)
