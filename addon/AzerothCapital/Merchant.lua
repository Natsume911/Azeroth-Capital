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

-- Whether an item can never go to the auction house: bound when picked up,
-- or a quest item (the client's bindType, read now or noted before); nil
-- when not known yet.
function ns.Bound(itemID)
	if not itemID then return nil end
	local bind
	if C_Item and C_Item.GetItemInfo then bind = select(14, C_Item.GetItemInfo(itemID)) end
	if bind == nil then
		local known = ns.db and type(ns.db.items) == "table" and ns.db.items[itemID]
		bind = type(known) == "table" and known.b or nil
	end
	if bind == nil then return nil end
	return bind == 1 or bind == 4
end

ns.On("GET_ITEM_INFO_RECEIVED", function(_, itemID, success)
	if success and pending[itemID] then
		pending[itemID] = nil
		ns.NoteItem(itemID)
	end
end)

-- ------------------------------------------------------------- merchants

local merchantOpen = false
-- The counts of goods in limited supply seen since this window opened.
local visitCounts = {}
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

-- Whether two records of a merchant say the same: the goods, their prices
-- and counts, the build, the side and the character that saw them.
local function sameVisit(a, b)
	if type(a) ~= "table" or type(a.items) ~= "table" or #a.items ~= #b.items then return false end
	if a.name ~= b.name or a.faction ~= b.faction or a.b ~= b.b or a.c ~= b.c then return false end
	for k, e in ipairs(b.items) do
		local o = a.items[k]
		if type(o) ~= "table" or o.i ~= e.i or o.n ~= e.n or o.p ~= e.p or o.a ~= e.a or o.f ~= e.f then return false end
	end
	return true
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
	-- Goods in limited supply: their counts, on this merchant's layer; a
	-- count lower than this visit's own earlier one is the player's
	-- purchase.
	local layer = ns.LayerOf(UnitGUID and UnitGUID("npc"))
	for _, e in ipairs(list) do
		if e.a then
			local before = visitCounts[e.i]
			visitCounts[e.i] = e.a
			ns.NoteStock(id, e.i, e.a, nil, layer, before ~= nil and e.a < before)
		end
	end
	local old = ns.db.merchants[id]
	local own = ownPrices(old, guid)
	local new = { name = name, at = ns.Now(), faction = c and c.faction, b = ns.ClientBuild(), c = guid, items = list, own = own }
	ns.db.merchants[id] = new
	-- (The window tells of itself several times a visit: the lists built
	-- from the merchants are built again only when something of it changed.)
	if not sameVisit(old, new) then merchantStamp = merchantStamp + 1 end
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
-- (`ns.db.stock["<npc>:<item>"]`) on the layer the merchant stands on: each
-- layer of a realm is a copy of the world with a stock of its own, so the
-- counts of two layers are never compared. Per layer (`L[tag]`): the last
-- count `n`, seen at `t`; `s`, `sh` = the window of a sale from a full
-- stock not yet followed by a restock (where the timer may start); `r` =
-- the restocks seen, each as the window it happened in (flat earliest,
-- latest). Over the layers: `m` = the most units seen; `d` = how long after
-- a sale from a full stock the goods came back (flat shortest, longest);
-- `at` = the last visit; `told` = the restock already in the news. The
-- delay after a sale, once measured, says when the next is due; else the
-- distance between two restocks seen in narrow windows. No data of other
-- projects: only what this player's own visits saw.
local STOCK_EVENTS = 8         -- restocks and delays kept
local STOCK_LAYERS = 3         -- layers kept per good
local STOCK_EVERY = 300        -- an unchanged count is noted again after 5 min
local STOCK_NARROW = 30 * 60   -- a window this narrow is usable
local STOCK_GAP = 8 * 3600     -- intervals longer than this are not trusted
local STOCK_KEEP = 30 * 86400  -- histories untouched this long are dropped

-- The layer an NPC stands on: the server and zone parts of its GUID
-- (Creature-0-<server>-<instance>-<zone>-<id>-<spawn>), which differ from
-- one layer to another (and after a restart, when the stocks are full
-- again anyway); nil when unreadable.
function ns.LayerOf(guid)
	if type(guid) ~= "string" or (ns.Secret and ns.Secret(guid)) then return nil end
	local kind, _, server, _, zone = strsplit("-", guid)
	if (kind ~= "Creature" and kind ~= "Vehicle") or not (server and zone) or server == "" or zone == "" then return nil end
	return server .. "-" .. zone
end

local function trim(list)
	while #list > STOCK_EVENTS * 2 do table.remove(list, 1) table.remove(list, 1) end
end

-- Notes `count` units of `item` at merchant `npc` (at `at`, on `layer`);
-- `bought`: the count fell while the player's window was open (the
-- player's own purchase, this very moment).
function ns.NoteStock(npc, item, count, at, layer, bought)
	count = tonumber(count)
	if not (npc and item and count) then return end
	local db = ns.db
	if type(db.stock) ~= "table" then db.stock = {} end
	at = at or ns.Now()
	local key = tostring(npc) .. ":" .. tostring(item)
	local h = db.stock[key]
	-- (A history of an earlier test build, without layers, starts again.)
	if type(h) ~= "table" or type(h.L) ~= "table" then h = { L = {} } db.stock[key] = h end
	if type(h.d) ~= "table" then h.d = {} end
	local tag = type(layer) == "string" and layer or "?"
	local y = h.L[tag]
	if type(y) == "table" and tonumber(y.t) and tonumber(y.n) then
		if y.n == count and at - y.t < STOCK_EVERY then return end
		if count > y.n and at > y.t then
			-- Back: a restock between the last visit and now.
			y.r = type(y.r) == "table" and y.r or {}
			y.r[#y.r + 1], y.r[#y.r + 2] = y.t, at
			trim(y.r)
			if tonumber(y.s) then
				h.d[#h.d + 1], h.d[#h.d + 2] = math.max(0, y.t - (tonumber(y.sh) or y.s)), at - y.s
				trim(h.d)
			end
			y.s, y.sh = nil, nil
		elseif count < y.n and y.n >= (tonumber(h.m) or 0) and not y.s then
			-- Sold from a full stock: the moment the timer may start (the
			-- player's purchase: now; else since the last visit, if recent).
			if bought then
				y.s, y.sh = at, at
			elseif at - y.t <= STOCK_NARROW then
				y.s, y.sh = y.t, at
			end
		end
		y.t, y.n = at, count
	else
		h.L[tag] = { t = at, n = count }
	end
	h.m = math.max(tonumber(h.m) or 0, count)
	h.at = at
	-- The layers seen last are kept.
	local tags = {}
	for k, v in pairs(h.L) do tags[#tags + 1] = { k, type(v) == "table" and tonumber(v.t) or 0 } end
	if #tags > STOCK_LAYERS then
		table.sort(tags, function(a, b) return a[2] > b[2] end)
		for i = STOCK_LAYERS + 1, #tags do h.L[tags[i][1]] = nil end
	end
	-- Old histories go (a merchant not visited for a month).
	for k, v in pairs(db.stock) do
		if type(v) ~= "table" or at - (tonumber(v.at) or 0) > STOCK_KEEP then db.stock[k] = nil end
	end
end

-- How long after a sale from a full stock the goods come back: the
-- windows measured, newest first, narrowed to what they agree on (one that
-- agrees with none of the newer ones ends it: the timer may have changed).
-- The middle and how many windows agree; nil while still too wide.
local function saleDelay(d)
	local lo, hi, n = nil, nil, 0
	for k = #d - 1, 1, -2 do
		local a, b = tonumber(d[k]), tonumber(d[k + 1])
		if a and b and b >= a and b <= STOCK_GAP then
			local nlo, nhi = math.max(lo or a, a), math.min(hi or b, b)
			if nlo > nhi then break end
			lo, hi, n = nlo, nhi, n + 1
		end
	end
	if not lo or hi - lo > STOCK_NARROW then return nil end
	return math.floor((lo + hi) / 2 + 0.5), n
end

-- What the visits tell of an item's restocks at a merchant, on `layer`
-- (by default the one seen last): { seen (restocks seen), count (the last
-- count seen), at (when), most (the most units seen), layer, delay
-- (seconds from a sale from a full stock to the goods back, with
-- `measured` times), period (seconds between restocks, nil until two
-- usable ones), next (the next restock's expected time, when the merchant
-- had none and the delay or the period is known) }.
function ns.StockEstimate(npc, item, layer)
	local h = ns.db and type(ns.db.stock) == "table" and ns.db.stock[tostring(npc) .. ":" .. tostring(item)]
	if type(h) ~= "table" or type(h.L) ~= "table" then return nil end
	local tag = (layer and type(h.L[layer]) == "table") and layer or nil
	if not tag then
		local newest
		for k, v in pairs(h.L) do
			local t = type(v) == "table" and tonumber(v.t)
			if t and (not newest or t > newest) then tag, newest = k, t end
		end
	end
	local y = tag and h.L[tag]
	if type(y) ~= "table" then return nil end
	-- Intervals between consecutive restocks seen in narrow windows on one
	-- layer: the shortest is the timer (a longer one is restocks missed).
	local seen, best = 0, nil
	for _, l in pairs(h.L) do
		local r = type(l) == "table" and type(l.r) == "table" and l.r or {}
		seen = seen + math.floor(#r / 2)
		for k = 1, #r - 3, 2 do
			local lo1, hi1, lo2, hi2 = r[k], r[k + 1], r[k + 2], r[k + 3]
			if hi1 - lo1 <= STOCK_NARROW and hi2 - lo2 <= STOCK_NARROW then
				local gap = (lo2 + hi2) / 2 - (lo1 + hi1) / 2
				if gap > 0 and gap <= STOCK_GAP and (not best or gap < best) then best = gap end
			end
		end
	end
	local out = { seen = seen, count = tonumber(y.n), at = tonumber(y.t), most = tonumber(h.m), layer = tag }
	out.period = best and math.floor(best + 0.5) or nil
	out.delay, out.measured = saleDelay(type(h.d) == "table" and h.d or {})
	if out.count == 0 then
		local s = tonumber(y.s)
		if s and out.delay then
			local due = (s + (tonumber(y.sh) or s)) / 2 + out.delay
			-- Seen still sold out well past it: not this time.
			if (out.at or 0) <= due + STOCK_NARROW / 2 then out.next = math.floor(due + 0.5) end
		end
		local r = type(y.r) == "table" and y.r or {}
		if not out.next and out.period and #r >= 2 then
			local due = (r[#r - 1] + r[#r]) / 2 + out.period
			while due < (out.at or 0) do due = due + out.period end
			out.next = math.floor(due + 0.5)
		end
	end
	return out
end

local function span(s)
	if s >= 5400 then return (string.format("%.1f h", s / 3600):gsub("%.0 h", " h")) end
	return string.format("%d min", math.max(1, math.floor(s / 60 + 0.5)))
end

local function times(n)
	if n == 1 then return ns.T("1 volta", "once") end
	if n == 2 and ns.Language and ns.Language() ~= "it" then return "twice" end
	return string.format(ns.T("%d volte", "%d times"), n)
end

-- The tooltip's line on an item's restocks at the merchants this player
-- visited: «Nergal: di nuovo tra circa 35 min (~2 h dopo un acquisto,
-- misurato 2 volte)»; nil when the visits tell nothing yet.
function ns.RestockLine(itemID)
	local stock = ns.db and ns.db.stock
	if type(stock) ~= "table" or not itemID then return nil end
	local suffix = ":" .. tostring(itemID)
	local best, bestName
	for key in pairs(stock) do
		if key:sub(-#suffix) == suffix then
			local npc = key:sub(1, #key - #suffix)
			local e = ns.StockEstimate(npc, itemID)
			if e and (e.delay or e.period) and (not best or (e.next or math.huge) < (best.next or math.huge)) then
				best = e
				local m = ns.db.merchants and ns.db.merchants[tonumber(npc) or npc]
				bestName = m and m.name or nil
			end
		end
	end
	if not best then return nil end
	local who = bestName and (ns.Plain(bestName) .. ": ") or ""
	local how
	if best.delay then
		how = string.format(ns.T("~%s dopo un acquisto, misurato %s", "~%s after a purchase, measured %s"), span(best.delay), times(best.measured or 1))
	else
		how = string.format(ns.T("ogni ~%s, visto %s", "every ~%s, seen %s"), span(best.period), times(best.seen))
	end
	if best.next then
		local wait = best.next - ns.Now()
		if wait > 0 then
			return who .. string.format(ns.T("di nuovo tra circa %s (%s)", "back in about %s (%s)"), span(wait), how)
		end
		return who .. string.format(ns.T("dovrebbe essere di nuovo disponibile (%s)", "should be back now (%s)"), how)
	end
	if best.delay then return who .. string.format(ns.T("torna %s", "comes back %s"), how) end
	return who .. string.format(ns.T("si rifornisce %s", "restocks %s"), how)
end

-- The news of a good worth reselling due back at a merchant of the zone
-- the player is in, once a restock: «Nergal: Formula: X dovrebbe tornare
-- tra circa 5 min, +1g 20s all'asta». For as many as the purse buys now:
-- nobody is sent to a merchant for gold they do not have. Also in the middle
-- of the screen, but not over something the player follows. Returns how many
-- were told.
local function goodName(id)
	local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
	if not name and C_Item and C_Item.GetItemInfo then name = C_Item.GetItemInfo(id) end
	local known = ns.db and type(ns.db.items) == "table" and ns.db.items[id]
	return name or (type(known) == "table" and known.n) or ("#" .. tostring(id))
end

local NEWS_AHEAD = 10 * 60   -- told this long before it is due
local NEWS_LATE = 2 * 3600   -- and not this long after
function ns.RestockNews(now)
	local db = ns.db
	local R = ns.Resale
	if not (db and type(db.stock) == "table" and ns.Notify and R and R.Value and ns.PlayerPosition) then return 0 end
	if InCombatLockdown and InCombatLockdown() then return 0 end
	local map = ns.PlayerPosition()
	if not map then return 0 end
	now = now or ns.Now()
	local told = 0
	for key, h in pairs(db.stock) do
		local npc, item = tostring(key):match("^(.-):(%d+)$")
		item = tonumber(item)
		local place = item and type(db.places) == "table" and db.places["npc:" .. npc]
		if type(place) == "table" and place.map == map and type(h) == "table" then
			local e = ns.StockEstimate(npc, item)
			local due = e and e.next
			if due and due - now <= NEWS_AHEAD and now - due <= NEWS_LATE and tonumber(h.told) ~= due then
				local m = type(db.merchants) == "table" and db.merchants[tonumber(npc) or npc]
				local entry
				for _, it in ipairs(type(m) == "table" and type(m.items) == "table" and m.items or {}) do
					if it.i == item and tonumber(it.p) then entry = it end
				end
				local v = entry and R.Value(item, entry.p, entry.n, math.max(1, tonumber(h.m) or 1))
				local purse = GetMoney and tonumber((GetMoney())) or 0
				local n = v and math.min(v.n, math.floor(purse / entry.p) * math.max(1, tonumber(entry.n) or 1)) or 0
				if n > 0 and (tonumber(v.profit) or 0) > 0 then
					h.told = due
					local who = ns.Plain((type(m) == "table" and m.name) or place.n or ns.T("Un mercante", "A merchant"))
					local wait = due - now
					local when = wait >= 60
						and string.format(ns.T("dovrebbe tornare tra circa %d min", "should be back in about %d min"), math.floor(wait / 60 + 0.5))
						or ns.T("dovrebbe essere di nuovo disponibile", "should be back now")
					local text = string.format(ns.T("%s: %s %s, %s all'asta", "%s: %s %s, %s at the auction house"),
						who, ns.Plain(goodName(item)), when, ns.Signed(v.profit * n))
					local following = ns.Follow and ns.Follow.Get() ~= nil
					ns.Notify("restock", text, { action = "today", key = "restock:" .. key, urgent = not following or nil })
					told = told + 1
				end
			end
		end
	end
	return told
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

-- What the app's shopping list says a merchant asks, by item.
local function listedPrices()
	local out = {}
	for _, l in ipairs((ns.Lists and ns.AppData and ns.AppData() and ns.Lists().shopping) or {}) do
		if l.i and out[l.i] == nil and l.vendor and tonumber(l.max) then out[l.i] = tonumber(l.max) end
	end
	return out
end

function ns.VendorBuyPrice(itemID)
	if itemID == nil then return nil end
	local best = vendorPrices()[itemID]
	if best then return best end
	return ns.Once("listed", listedPrices)[itemID]
end

ns.On("MERCHANT_SHOW", function()
	merchantOpen = true
	visitCounts = {}
	ns.Debounce("merchant", 0.5, ns.CaptureMerchant)
end)
ns.On("MERCHANT_UPDATE", function() ns.Debounce("merchant", 0.5, ns.CaptureMerchant) end)
ns.On("MERCHANT_CLOSED", function() merchantOpen = false visitCounts = {} end)

-- Goods worth reselling due back at a merchant nearby: a look each
-- minute and on entering a zone (ns.RestockNews; cheap: a few histories).
ns.On("PLAYER_LOGIN", function()
	if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(60, function() ns.Safe(ns.RestockNews) end) end
end)
ns.On("ZONE_CHANGED_NEW_AREA", function() ns.Debounce("restock-news", 3, ns.RestockNews) end)
