-- Azeroth Capital — the raid night: what your own raid nights use up,
-- measured from your bags, and what a night costs at today's prices.
--
-- Inside a raid instance the addon counts the consumables in the bags when
-- you enter and at each change, and keeps the units that went: a drop
-- while a trade, the mailbox, the bank, a merchant, the auction house or
-- a profession window is open (and a few seconds after it closes), or of
-- an item held on the cursor (a destroy), is a move, not a use.
-- Consumables are the items of the Consumable class (flasks, elixirs,
-- potions, food, scrolls, bandages…) and any other item that is no gear
-- and has a use the game names (explosives, oils). A night is one
-- evening's raids: a new one starts after six hours outside any raid, so a
-- night past midnight stays one and Onyxia before Molten Core is the same
-- night. Only nights that used something are kept, the last 8, in the
-- character's record (`raid`), never part of the shared results.
--
-- From them: a typical night, each item at the median of the nights (a
-- night without it counts as none), at today's price (the cheaper of the
-- auction house's and a merchant's); for an item a recipe one of your
-- characters knows makes, the cost of its materials at today's prices,
-- and the cheaper way; one line when an item is clearly under its usual
-- price and you hold less than the next two nights need. Shown in the
-- terminal's Production tab and in the item's tooltip. Only reads.

local _, ns = ...
local R = {}
ns.Raid = R

R.KEEP = 8            -- nights kept
R.GAP = 6 * 3600      -- a night ends after this long outside any raid
R.QUIET = 5           -- seconds after a window closes: a drop is a move
R.STOCK_NIGHTS = 2    -- nights the stock-up line buys for, and what is kept from sale
R.KEEP_DAYS = 14      -- days since the last night after which nothing is kept

-- Item classes that are never used up as a raid's consumables: bags,
-- weapons, armour, ammunition, recipes, quivers, quest items, keys.
local NOT_USED_UP = { [1] = true, [2] = true, [4] = true, [6] = true, [9] = true, [11] = true, [12] = true, [13] = true }
local CONSUMABLE = 0

local inside = false  -- in a raid now
local counts          -- consumables in the bags at the last reading
local current         -- the night being recorded
local open = {}       -- windows where items leave without being used
local quietUntil = 0
local cursorItem, cursorUntil = nil, 0
local kinds = {}      -- [item] = whether it is a consumable

local function clock() return ns.Clock() end

local function call(f, ...)
	if type(f) ~= "function" then return nil end
	local ok, a, b, c, d, e, f2, g, h = pcall(f, ...)
	if not ok then return nil end
	return a, b, c, d, e, f2, g, h
end

-- Whether an item is one a raid uses up: the Consumable class, or no gear
-- and a use the game names. nil (not kept) while the client has not loaded it.
function R.IsConsumable(itemID)
	local k = kinds[itemID]
	if k ~= nil then return k end
	local info = (C_Item and C_Item.GetItemInfoInstant) or GetItemInfoInstant
	local id, _, _, equipLoc, _, classID = call(info, itemID)
	if not id or ns.Secret(classID) then return nil end
	if Enum and Enum.ItemClass and Enum.ItemClass.Consumable then CONSUMABLE = Enum.ItemClass.Consumable end
	local yes = classID == CONSUMABLE
	if not yes and (equipLoc == nil or equipLoc == "") and not NOT_USED_UP[classID] then
		yes = call((C_Item and C_Item.GetItemSpell) or GetItemSpell, itemID) ~= nil
	end
	kinds[itemID] = yes
	return yes
end

-- The raid the player is in: its instance id and name; nil outside one.
function R.Here()
	local inInstance, kind = call(IsInInstance)
	if ns.Secret(inInstance) or ns.Secret(kind) or not inInstance or kind ~= "raid" then return nil end
	local name, _, _, _, _, _, _, id = call(GetInstanceInfo)
	if ns.Secret(id) or ns.Secret(name) then id, name = nil, nil end
	return tonumber(id) or 0, type(name) == "string" and ns.Plain(name):sub(1, 60) or ""
end

-- The consumables in the bags, by item; nil when the client keeps a
-- value from the addon (the next reading counts the difference).
local function readBags()
	local out = {}
	for _, bag in ipairs(ns.BagIDs()) do
		local slots = C_Container.GetContainerNumSlots(bag)
		if ns.Secret(slots) then return nil end
		for slot = 1, slots or 0 do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			local id, n = nil, nil
			if info then id, n = info.itemID, info.stackCount end
			if ns.Secret(id) or ns.Secret(n) then return nil end
			if id and R.IsConsumable(id) then out[id] = (out[id] or 0) + (n or 1) end
		end
	end
	return out
end

local function bagCounts()
	if not (C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerItemInfo and ns.BagIDs) then return nil end
	local ok, out = pcall(readBags)
	return ok and out or nil
end

-- Whether items leaving now are moved rather than used.
local function moving()
	if next(open) then return true end
	return clock() < quietUntil
end

-- The night going on (a new one after R.GAP outside any raid; the last
-- one goes if it used nothing).
local function nightOf(c, now)
	if type(c.raid) ~= "table" then c.raid = {} end
	local list = c.raid
	local last = list[#list]
	if type(last) == "table" and type(last.u) == "table" and now - (tonumber(last.e) or 0) <= R.GAP then return last end
	if type(last) == "table" and (type(last.u) ~= "table" or not next(last.u)) then table.remove(list) end
	local n = { at = now, e = now, r = {}, u = {} }
	list[#list + 1] = n
	return n
end

-- Reads the bags inside a raid: each drop that is no move is a use.
function R.Update()
	if not inside then return end
	local now = bagCounts()
	if not now then return end
	local c = ns.Char()
	if not (c and current) then counts = now return end
	local t = clock()
	local moved = moving()
	local added = false
	for id, before in pairs(counts or {}) do
		local gone = before - (now[id] or 0)
		if gone > 0 and not moved and not (id == cursorItem and t <= cursorUntil) then
			if not next(current.u) then added = true end
			current.u[id] = (tonumber(current.u[id]) or 0) + gone
		end
	end
	counts = now
	current.e = ns.Now()
	-- The first use of a night: the oldest nights beyond R.KEEP go.
	if added then
		while #c.raid > R.KEEP do table.remove(c.raid, 1) end
	end
end

-- Where the player is: inside a raid, the night goes on (a reading of the
-- bags to start from); outside, nothing is read.
function R.Check()
	local id, name = R.Here()
	if not id then
		inside, counts, current = false, nil, nil
		return
	end
	local c = ns.Char()
	if not c then return end
	local now = ns.Now()
	current = nightOf(c, now)
	if id > 0 or name ~= "" then current.r[id] = name ~= "" and name or tostring(id) end
	current.e = now
	if not inside then
		inside = true
		counts = bagCounts()
	end
end

function R.Inside() return inside end

-- ----------------------------------------------------------- the night

-- The nights that used something, oldest first; while inside a raid the
-- night going on waits until it is over.
function R.Nights(c)
	local out = {}
	for _, n in ipairs(c and type(c.raid) == "table" and c.raid or {}) do
		if type(n) == "table" and type(n.u) == "table" and tonumber(n.at) and not (inside and n == current) then
			local used = false
			for id, units in pairs(n.u) do
				if tonumber(id) and (tonumber(units) or 0) > 0 then used = true break end
			end
			if used then out[#out + 1] = n end
		end
	end
	return out
end

-- The median units of each item over the nights (a night without it
-- counts as none): the items above none. The engine's `per_night`
-- (raid_night.rs).
function R.PerNight(nights)
	local n, items, per = #nights, {}, {}
	for _, night in ipairs(nights) do
		for id in pairs(night.u) do
			if tonumber(id) then items[tonumber(id)] = true end
		end
	end
	for id in pairs(items) do
		local v = {}
		for k, night in ipairs(nights) do v[k] = math.max(0, math.floor(tonumber(night.u[id]) or 0)) end
		table.sort(v)
		local m
		if n % 2 == 1 then m = v[(n + 1) / 2] else m = (v[n / 2] + v[n / 2 + 1]) / 2 end
		if m > 0 then per[id] = m end
	end
	return per
end

-- What the next nights take of an item used `per` a night: the engine's
-- `nights_need` (raid_night.rs), the same cases in fixtures/parity.lua.
function R.NightsNeed(per) return math.max(0, math.ceil(R.STOCK_NIGHTS * per - 1e-9)) end

-- Whether the last of the nights is recent enough (R.KEEP_DAYS).
function R.StillRaids(nights)
	local last = nights[#nights]
	return last ~= nil and ns.Now() - (tonumber(last.e) or tonumber(last.at)) <= R.KEEP_DAYS * 86400
end

-- The units of each item this character's next nights use ({ [item] =
-- units }), never offered for sale: the ones to stock up on. Nothing when
-- its last night is over R.KEEP_DAYS ago: it no longer raids.
local function keeps()
	local out = {}
	local guid = UnitGUID and UnitGUID("player")
	local c = guid and ns.db and type(ns.db.characters) == "table" and ns.db.characters[guid]
	if type(c) ~= "table" or type(c.raid) ~= "table" or #c.raid == 0 then return out end
	local nights = R.Nights(c)
	if not R.StillRaids(nights) then return out end
	for id, per in pairs(R.PerNight(nights)) do out[id] = R.NightsNeed(per) end
	return out
end
function R.Keep(itemID)
	local all = ns.Memo and ns.Memo("raid:keep", keeps) or keeps()
	return all[itemID] or 0
end

-- Units as a sentence writes them: «3», «1,5» / «1.5».
function R.Units(u)
	if math.abs(u - math.floor(u + 0.5)) < 1e-9 then return tostring(math.floor(u + 0.5)) end
	local s = string.format("%.1f", u)
	local _, decimal = ns.NumberSeparators()
	return decimal ~= "." and (s:gsub("%.", decimal)) or s
end

-- What buying a unit costs today: the cheaper of a merchant's price and
-- today's value at the auction house (the reagents' rule, Crafting.lua
-- C.Value). Also where: "merchant" or "auction".
local function buyPrice(id, ctx)
	local G = ns.Guard
	local value = G and G.Ask and select(2, G.Ask(id, ctx)) or nil
	local vendor = ns.VendorBuyPrice and ns.VendorBuyPrice(id) or nil
	if vendor and (not value or vendor <= value) then return vendor, "merchant" end
	if value then return value, "auction" end
	return nil
end

-- This character's record as it is (ns.Char() also stamps it: not for a
-- tooltip).
local function me()
	local guid = UnitGUID and UnitGUID("player")
	local c = guid and ns.db and type(ns.db.characters) == "table" and ns.db.characters[guid]
	return type(c) == "table" and c or nil
end

-- Who of the account knows a recipe: this character first.
local function knower(spell)
	local mine = me()
	if mine and type(mine.recipes) == "table" and mine.recipes[spell] then return ns.Plain(mine.name or "") end
	for _, c in pairs(ns.db and ns.db.characters or {}) do
		if type(c) == "table" and type(c.recipes) == "table" and c.recipes[spell] then return ns.Plain(c.name or "") end
	end
	return nil
end

-- The recipes that make each item ({ [item] = { spell, … } }).
local function makers()
	local out = {}
	for spell, s in pairs(ns.db and type(ns.db.schematics) == "table" and ns.db.schematics or {}) do
		local o = type(s) == "table" and tonumber(s.out)
		if o then
			out[o] = out[o] or {}
			table.insert(out[o], spell)
		end
	end
	return out
end

-- What crafting a unit costs at today's material prices (each at the
-- cheaper of the auction house and a merchant, none counted as held), by
-- the cheapest recipe a character of the account knows; its spell and who
-- knows it.
local function craftCost(spells, memo)
	local C = ns.CraftQueue
	if not (C and C.Value and spells) then return nil end
	local best, spell, who
	for _, s in ipairs(spells) do
		local by = knower(s)
		if by then
			local v = C.Value(s, memo)
			local unit = v and v.cost and (v.yield or 0) > 0 and math.floor(v.cost / v.yield + 0.5) or nil
			if unit and (not best or unit < best or (unit == best and s < spell)) then best, spell, who = unit, s, by end
		end
	end
	return best, spell, who
end

local function itemName(id)
	return (ns.Items and ns.Items.Name(id)) or ("#" .. tostring(id))
end

-- The typical night of this character: { nights, lines, total, best,
-- unpriced, stock }; each line { i, name, n (units a night), used (nights
-- it was used in), buy, at, craft, spell, who, cheaper ("craft", "buy"),
-- saving (a unit), night (its night the cheaper way), held }.
local function view()
	local c = me()
	local nights = R.Nights(c)
	local out = { nights = #nights, lines = {}, unpriced = 0 }
	if #nights == 0 then return out end
	local per = R.PerNight(nights)
	local ctx = {}
	local memo = { held = function() return 0 end, noDisenchant = true }
	local made = makers()
	local held = (ns.Sets and ns.Sets.Holdings and ns.Sets.Holdings(true)) or function(id) return (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(id, true)) or 0 end
	local total, best, any = 0, 0, false
	for id, n in pairs(per) do
		local used = 0
		for _, night in ipairs(nights) do
			if (tonumber(night.u[id]) or 0) > 0 then used = used + 1 end
		end
		local buy, at = buyPrice(id, ctx)
		local craft, spell, who = craftCost(made[id], memo)
		local l = { i = id, name = itemName(id), n = n, used = used, buy = buy, at = at, craft = craft, spell = spell, who = who, held = tonumber(held(id)) or 0 }
		if buy and craft then
			l.cheaper = craft < buy and "craft" or "buy"
			l.saving = math.abs(buy - craft)
		end
		local unit = (buy and craft) and math.min(buy, craft) or buy or craft
		if unit then
			l.night = math.floor(unit * n + 0.5)
			any = true
			total = total + math.floor((buy or unit) * n + 0.5)
			best = best + l.night
		else
			out.unpriced = out.unpriced + 1
		end
		out.lines[#out.lines + 1] = l
	end
	table.sort(out.lines, function(a, b)
		if (a.night or -1) ~= (b.night or -1) then return (a.night or -1) > (b.night or -1) end
		return a.name < b.name
	end)
	if any then out.total, out.best = total, best end
	out.stock = R.StockUp(out.lines)
	out.buy = R.StillRaids(nights) and R.StockUps(out.lines) or {}
	return out
end

function R.View()
	return ns.Memo and ns.Memo("raid:view", view) or view()
end

-- When to stock up: an item of the night bought at auction at least the
-- bargains' discount under its usual price (no usual price: nothing), no
-- dearer than crafting it, and fewer held than the next nights need. The
-- one that saves the most gold first; `max`: the most to pay a unit.
function R.StockUps(lines)
	local discount = (ns.History and ns.History.DEAL and ns.History.DEAL.discount) or 0.20
	local out = {}
	for _, l in ipairs(ns.Never and ns.Never.Without(lines) or lines) do
		local usual = l.at == "auction" and ns.Usual and ns.Usual(l.i) or nil
		if usual and usual > 0 and l.buy and (not l.craft or l.buy <= l.craft) then
			local under = 1 - l.buy / usual
			local need = math.max(1, R.NightsNeed(l.n))
			local units = need - (l.held or 0)
			if under + 1e-9 >= discount and units > 0 then
				local max = math.max(l.buy, math.floor(usual * (1 - discount) + 1e-6))
				out[#out + 1] = { i = l.i, name = l.name, pct = math.floor(under * 100 + 0.5), units = units, need = need, saving = (usual - l.buy) * units,
					max = l.craft and math.min(max, l.craft) or max }
			end
		end
	end
	table.sort(out, function(a, b)
		if a.saving ~= b.saving then return a.saving > b.saving end
		return a.i < b.i
	end)
	return out
end

-- The first of them, in a sentence.
function R.StockUp(lines)
	local pick = R.StockUps(lines)[1]
	if pick then
		pick.text = string.format(ns.T("%s costa il %d %% meno del solito: compra per %d serate (%d)", "%s is %d %% under its usual price: buy for %d nights (%d)"),
			pick.name, pick.pct, R.STOCK_NIGHTS, pick.units)
	end
	return pick
end

-- The same purchases for the shopping list (AuctionQueue.lua's Q.BuyList),
-- while the character still raids.
function R.ToBuy() return R.View().buy or {} end

-- An item's line in a sentence: «3 a serata · creare 1g 20s / comprare 1g 45s».
function R.LineText(l)
	local s = string.format(ns.T("%s a serata", "%s a night"), R.Units(l.n))
	if l.craft and l.buy then
		return s .. string.format(ns.T(" · creare %s / comprare %s", " · craft %s / buy %s"), ns.Coins(l.craft), ns.Coins(l.buy))
	elseif l.buy then
		return s .. string.format(ns.T(" · comprare %s", " · buy %s"), ns.Coins(l.buy))
	elseif l.craft then
		return s .. string.format(ns.T(" · creare %s", " · craft %s"), ns.Coins(l.craft))
	end
	return s .. ns.T(" · nessun prezzo", " · no price")
end

-- The tooltip's line for a consumable of the typical night: «La tua
-- serata di raid ne usa 3 · creare 1g 20s / comprare 1g 45s»; nil for
-- any other item.
function R.TooltipLine(itemID)
	if not (itemID and ns.db) then return nil end
	local c = me()
	if not (c and type(c.raid) == "table" and #c.raid > 0) then return nil end
	for _, l in ipairs(R.View().lines) do
		if l.i == itemID then
			local s = string.format(ns.T("La tua serata di raid ne usa %s", "Your raid night uses %s"), R.Units(l.n))
			if l.craft and l.buy then
				return s .. string.format(ns.T(" · creare %s / comprare %s", " · craft %s / buy %s"), ns.Coins(l.craft), ns.Coins(l.buy))
			elseif l.buy then
				return s .. string.format(ns.T(" · comprare %s", " · buy %s"), ns.Coins(l.buy))
			elseif l.craft then
				return s .. string.format(ns.T(" · creare %s", " · craft %s"), ns.Coins(l.craft))
			end
			return s
		end
	end
	return nil
end

-- The terminal's block (Production): a head row with a night's cost, the
-- stock-up line, then the items, at most `room` rows ({ left, right, item,
-- tip, click }); `onHead`, the head row's click. Nothing before the first
-- night.
function R.TerminalLines(room, onHead)
	local out = {}
	if not room or room < 1 then return out end
	local v = R.View()
	local GOLD_TEXT, GREY, GREEN = "|cffd9b866", "|cff9d9d9d", "|cff3fbf7f"
	local how = ns.T("Dentro un'istanza di raid l'addon conta i consumabili che lasciano le borse; non quelli scambiati, spediti, messi in banca, venduti o distrutti. Una serata sono i raid di una sera; contano le ultime 8, ogni oggetto alla mediana delle serate, ai prezzi di oggi.",
		"Inside a raid instance the addon counts the consumables that leave your bags; not those traded, mailed, banked, sold or destroyed. A night is one evening's raids; the last 8 count, each item at the median of the nights, at today's prices.")
	if v.nights == 0 then return out end
	local head = v.total and string.format(ns.T("Serata di raid: circa %s", "Raid night: about %s"), ns.Coins(v.total)) or ns.T("Serata di raid: nessun prezzo", "Raid night: no price")
	local nights = v.nights == 1 and ns.T("1 serata", "1 night") or string.format(ns.T("%d serate", "%d nights"), v.nights)
	local tip = { ns.T("Serata di raid", "Raid night"), how }
	if v.best and v.total and v.best < v.total then
		tip[#tip + 1] = string.format(ns.T("Creando ciò che sai fare: %s.", "Crafting what you can: %s."), ns.Coins(v.best))
	end
	if v.unpriced > 0 then tip[#tip + 1] = string.format(ns.T("%d senza prezzo oggi, non contati.", "%d without a price today, not counted."), v.unpriced) end
	out[1] = { GOLD_TEXT .. head .. "|r", GREY .. nights .. "|r", nil, tip, onHead }
	local function search(item, name)
		return function()
			if not (ns.Items and ns.Items.ToAuction and ns.Items.ToAuction(item, name)) and ns.Terminal and ns.Terminal.ShowItem then ns.Terminal.ShowItem(item) end
		end
	end
	local clickTip = ns.T("Clic con la casa d'aste aperta: lo cerca lì. Altrimenti apre la sua scheda nel Mercato.", "Click with the auction house open: it searches it there. Else it opens its page in the Market tab.")
	if v.stock and #out < room then
		local s = v.stock
		out[#out + 1] = { GREEN .. s.text .. "|r", "", s.i, { s.name, s.text, string.format(ns.T("Ne hai %d, due serate ne usano %d.", "You hold %d; two nights use %d."), s.need - s.units, s.need), clickTip }, search(s.i, s.name) }
	end
	for _, l in ipairs(ns.Never and ns.Never.Without(v.lines) or v.lines) do
		if #out >= room then break end
		local right
		if l.craft and l.buy then
			right = (l.cheaper == "craft" and ns.T("creare ", "craft ") .. ns.Coins(l.craft) or ns.T("comprare ", "buy ") .. ns.Coins(l.buy))
		elseif l.buy or l.craft then
			right = ns.Coins(l.buy or l.craft)
		else
			right = "—"
		end
		local lineTip = { l.name, R.LineText(l) .. ".", string.format(ns.T("Usato in %d serate su %d.", "Used in %d of %d nights."), l.used, v.nights) }
		if l.cheaper == "craft" then
			lineTip[#lineTip + 1] = string.format(ns.T("Crearlo costa %s meno a unità (la ricetta la conosce %s).", "Crafting it costs %s less a unit (%s knows the recipe)."), ns.Coins(l.saving), l.who ~= "" and l.who or "?")
		elseif l.cheaper == "buy" and (l.saving or 0) > 0 then
			lineTip[#lineTip + 1] = string.format(ns.T("Comprarlo costa %s meno a unità che crearlo.", "Buying it costs %s less a unit than crafting it."), ns.Coins(l.saving))
		end
		lineTip[#lineTip + 1] = clickTip
		out[#out + 1] = { string.format("%s× %s", R.Units(l.n), l.name), right, l.i, lineTip, search(l.i, l.name) }
	end
	return out
end

-- ------------------------------------------------------------- events

local function opened(name) return function() open[name] = true end end
local function closed(name)
	return function()
		open[name] = nil
		quietUntil = clock() + R.QUIET
	end
end
for name, events in pairs({
	trade = { "TRADE_SHOW", "TRADE_CLOSED" }, mail = { "MAIL_SHOW", "MAIL_CLOSED" }, bank = { "BANKFRAME_OPENED", "BANKFRAME_CLOSED" },
	merchant = { "MERCHANT_SHOW", "MERCHANT_CLOSED" }, auction = { "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED" },
	guildbank = { "GUILDBANKFRAME_OPENED", "GUILDBANKFRAME_CLOSED" }, profession = { "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE" },
}) do
	ns.On(events[1], opened(name))
	ns.On(events[2], closed(name))
end

-- An item on the cursor (picked up to move or destroy it): its drop is no
-- use while it is there and a few seconds after.
local function cursor()
	local kind, id = call(GetCursorInfo)
	if kind == "item" and tonumber(id) and not ns.Secret(id) then
		cursorItem, cursorUntil = tonumber(id), math.huge
	elseif cursorItem and cursorUntil == math.huge then
		cursorUntil = clock() + R.QUIET
	end
end
ns.On("CURSOR_CHANGED", cursor)
ns.On("CURSOR_UPDATE", cursor)
-- A destroy: whatever drops next is no use.
if type(DeleteCursorItem) == "function" and hooksecurefunc then
	hooksecurefunc("DeleteCursorItem", function() quietUntil = clock() + R.QUIET end)
end

-- A loading screen closes every window: none is left open by a closing
-- event the addon missed.
ns.On("PLAYER_ENTERING_WORLD", function()
	for name in pairs(open) do open[name] = nil end
	R.Check()
end)
ns.On("ZONE_CHANGED_NEW_AREA", function() R.Check() end)
ns.On("BAG_UPDATE_DELAYED", function() if inside then ns.Debounce("raid", 0.5, R.Update) end end)
