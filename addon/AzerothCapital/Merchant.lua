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
