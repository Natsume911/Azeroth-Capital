-- A small game behind the mock (wow_mock.lua), and a player in it, for the
-- test that plays whole evenings (test_player.lua): bags and a bank with so
-- many slots, letters, gold, an auction house with its levels, a merchant, a
-- trainer, the profession window, and a clock that moves only when asked.
-- Prices, recipes and names are made up.
--
--   local P = dofile("player_world.lua")
--   local W = P.new({ gold = 50000, skill = 62, cap = 75 })
--   W:sell(P.PEACE, 100, 500)
--   W:login()
--   local me = P.player(W)
--   me:step()  -- presses the one button, goes where it says
--
-- The player knows nothing but what is on screen: the button of the panel
-- beside the game's window, else the button of the next step; with none, he
-- reads the words and goes there.

local World, Player = {}, {}
World.__index, Player.__index = World, Player

local P = { PEACE = 2447, SILVER = 765, VIAL = 3371, ROOT = 2449, POTION = 118, LION = 2454, FISH = 6359, OIL = 6371, KING = 3356, FIRE = 6373, JUNK = 7100,
	MINOR = 2330, LIONS = 3170, FIREOIL = 7837, POWER = 7845 }
P.NAMES = { [2447] = "Peacebloom", [765] = "Silverleaf", [3371] = "Empty Vial", [2449] = "Earthroot", [118] = "Minor Healing Potion", [2454] = "Elixir of Lion's Strength",
	[6359] = "Firefin Snapper", [6371] = "Fire Oil", [3356] = "Kingsblood", [6373] = "Elixir of Firepower", [7100] = "Sticky Ichor" }
P.RECIPES = {
	[2330] = { name = "Minor Healing Potion", out = 118, r = { { 2447, 1 }, { 765, 1 }, { 3371, 1 } }, grey = 95, learn = 1 },
	[3170] = { name = "Elixir of Lion's Strength", out = 2454, r = { { 2447, 1 }, { 2449, 2 }, { 3371, 1 } }, grey = 130, learn = 75, cost = 250 },
	[7837] = { name = "Fire Oil", out = 6371, r = { { 6359, 2 }, { 3371, 1 } }, grey = 150, learn = 130, cost = 500 },
	[7845] = { name = "Elixir of Firepower", out = 6373, r = { { 6371, 2 }, { 3356, 1 }, { 3371, 1 } }, grey = 200, learn = 140, cost = 900 },
}
P.PRICE = { [2447] = 100, [765] = 60, [2449] = 7, [118] = 900, [2454] = 1500, [6359] = 30, [6371] = 300, [3356] = 200, [6373] = 2500 }
-- What a merchant asks for what only he sells, and pays for anything.
local ASKS = { [3371] = 20 }
local PAYS = { [2447] = 2, [765] = 2, [3371] = 1, [2449] = 2, [118] = 5, [2454] = 15, [6359] = 1, [6371] = 20, [3356] = 20, [6373] = 40, [7100] = 30 }
local STACK = 20
local FIRST, LAST = 0, 9
-- (For crafts_world.lua, which adds professions to this world.)
P.ASKS, P.PAYS, P.World, P.Player, P.STACKS = ASKS, PAYS, World, Player, {}
function P.StackOf(id) return P.STACKS[id] or STACK end
function P.Info(id, name) return { name, id == P.JUNK and 0 or 1, 1, 0, STACK, PAYS[id] or 1, 7, 9, 0 } end

-- `o`: gold, skill, cap, learned ({ [recipe] = true }), slots (a bag, two of
-- them), known (the places met before: auction, mail, bank, merchant,
-- trainer), manual (letters and bank moved by the panels' buttons), scan (the
-- auction house read at each visit), verbose.
function P.new(o)
	o = o or {}
	return setmetatable({
		o = o, now = 1784554000, clock = 1000,
		bags = { [0] = {}, [1] = {} }, bank = { [6] = {}, [7] = {} }, mail = {}, slots = o.slots or 16,
		gold = o.gold or 50000, skill = o.skill or 62, cap = o.cap or 75, learned = o.learned or { [2330] = true },
		known = o.known or { auction = true, mail = true, bank = true, merchant = true, trainer = true },
		market = {}, owned = {}, made = {}, trace = {},
	}, World)
end
function World:log(...)
	local t = {}
	for i = 1, select("#", ...) do t[i] = tostring((select(i, ...))) end
	self.trace[#self.trace + 1] = table.concat(t, " ")
	if self.o.verbose then io.write("    . ", self.trace[#self.trace], "\n") end
end

-- ------------------------------------------------------------ bags and bank
local function total(box, id)
	local n = 0
	for _, c in pairs(box) do
		for _, e in ipairs(c) do if e.itemID == id then n = n + e.stackCount end end
	end
	return n
end
function World:count(id, bank) return total(self.bags, id) + (bank and total(self.bank, id) or 0) end
function World:free()
	local n = 0
	for _, c in pairs(self.bags) do n = n + self.slots - #c end
	return n
end
function World:room(id, n)
	local room = self:free() * P.StackOf(id)
	for _, c in pairs(self.bags) do
		for _, e in ipairs(c) do if e.itemID == id then room = room + P.StackOf(id) - e.stackCount end end
	end
	return room >= n
end
-- Put in the bags (or `where`): what did not fit.
function World:give(id, n, where)
	local box = where or self.bags
	for _, c in pairs(box) do
		for _, e in ipairs(c) do
			if e.itemID == id and n > 0 then
				local k = math.max(0, math.min(n, P.StackOf(id) - e.stackCount))
				e.stackCount, n = e.stackCount + k, n - k
			end
		end
	end
	for b = FIRST, LAST do
		local c = box[b]
		while c and n > 0 and #c < self.slots do
			local k = math.min(n, P.StackOf(id))
			c[#c + 1], n = { itemID = id, stackCount = k }, n - k
		end
	end
	return n
end
function World:take(id, n, where)
	local box = where or self.bags
	for b = FIRST, LAST do
		local c = box[b]
		for i = c and #c or 0, 1, -1 do
			local e = c[i]
			if e.itemID == id and n > 0 then
				local k = math.min(n, e.stackCount)
				e.stackCount, n = e.stackCount - k, n - k
				if e.stackCount == 0 then table.remove(c, i) end
			end
		end
	end
	return n
end
local function stacks(id, n)
	local out = {}
	while n > 0 do
		out[#out + 1] = { itemID = id, count = math.min(P.StackOf(id), n) }
		n = n - out[#out].count
	end
	return out
end
function World:letter(subject, items, money, invoice)
	self.mail[#self.mail + 1] = { money = money or 0, daysLeft = 30, subject = subject, items = items or {}, invoice = invoice }
	self.newMail = true
end

-- ---------------------------------------------------------------- the clock
function World:after(dt, f)
	self.seq = (self.seq or 0) + 1
	self.timers[#self.timers + 1] = { at = self.clock + math.max(0, dt or 0), f = f, n = self.seq }
end
function World:sync()
	self.mock.now = math.floor(self.now)
	self.mock.player.money = self.gold
end
function World:advance(dt)
	local stop, guard = self.clock + dt, 0
	while true do
		local best
		for i, t in ipairs(self.timers) do
			local b = best and self.timers[best]
			if t.at <= stop and (not b or t.at < b.at or t.at == b.at and t.n < b.n) then best = i end
		end
		if not best then break end
		local t = table.remove(self.timers, best)
		if t.at > self.clock then self.now, self.clock = self.now + (t.at - self.clock), t.at end
		self:sync()
		t.f()
		guard = guard + 1
		if guard > 20000 then error("timers that never end") end
	end
	self.now, self.clock = self.now + (stop - self.clock), stop
	self:sync()
end
function World:fire(...) self:sync() self.mock.fire(...) end
function World:bagsMoved() self:fire("BAG_UPDATE", 0) self:fire("BAG_UPDATE_DELAYED") end
function World:money(d) self.gold = self.gold + d self:fire("PLAYER_MONEY") end

-- -------------------------------------------------- a login, and a /reload
function World:login()
	local W = self
	GetInboxInvoiceInfo = nil
	local mock = dofile("wow_mock.lua")
	W.mock, W.timers = mock, {}
	mock.containers = {}
	for _, box in ipairs({ W.bags, W.bank }) do for b, c in pairs(box) do mock.containers[b] = c end end
	mock.itemNames = {}
	for id, name in pairs(P.NAMES) do
		mock.itemInfo[id] = P.Info(id, name)
		mock.cachedItems[id], mock.commodities[id], mock.itemNames[name] = true, true, id
	end
	C_Item.GetItemNameByID = function(id) return P.NAMES[id] end
	GetTime = function() return W.clock end
	GetServerTime = function() return math.floor(W.now) end
	C_Timer.After = function(dt, f) W:after(dt, f) end
	C_Timer.NewTicker = function(dt, f, n)
		local t = { left = n }
		function t:Cancel() self.off = true end
		local function go()
			if t.off then return end
			f(t)
			if t.left then t.left = t.left - 1 if t.left <= 0 then return end end
			W:after(dt, go)
		end
		W:after(dt, go)
		return t
	end
	C_Timer.NewTimer = function(dt, f)
		local t = {}
		function t:Cancel() self.off = true end
		W:after(dt, function() if not t.off then f(t) end end)
		return t
	end
	GetMoney = function() return W.gold end
	C_Item.GetItemCount = function(id, bank) return W:count(id, bank) end
	W:bagsApi()
	W:professionApi()
	W:mailApi()
	W:auctionApi()
	W:sync()
	local ns = mock.loadAddon("../AzerothCapital")
	W.ns = ns
	W:fire("ADDON_LOADED", "AzerothCapital")
	local st = AzerothCapitalDB.settings
	st.autoScan = W.o.scan and true or false
	if W.o.manual then st.autoMail, st.autoBank = false, false end
	W:feed()
	W:fire("PLAYER_LOGIN")
	W.ah, W.prof = mock.installBlizzardFrames()
	mock.fire("ADDON_LOADED", "Blizzard_Professions")
	mock.fire("ADDON_LOADED", "Blizzard_AuctionHouseUI")
	mock.craftable = setmetatable({}, { __index = function(_, id) return W:craftable(id) end })
	mock.recasts = 0
	local openRecipe = C_TradeSkillUI.OpenRecipe
	C_TradeSkillUI.OpenRecipe = function(id)
		if not W.learned[id] then return end
		W:openCraft(id)
		openRecipe(id)
	end
	-- What the addon learned before this evening.
	if not W.seeded then
		W.seeded = true
		-- (As the profession's window listed it before: what makes no item and
		-- what is still to learn are kept apart: Capture.lua.)
		local c, db = ns.Char(), AzerothCapitalDB
		db.schematics, db.unlearned, db.effects, c.recipes = {}, {}, {}, {}
		for id, r in pairs(P.RECIPES) do
			if not W.profs or W.profs[r.prof] then
				(not r.out and db.effects or W.learned[id] and db.schematics or db.unlearned)[id] = { name = r.name, prof = r.prof or "Alchemy", out = r.out, min = 1, max = 1, r = r.r }
			end
		end
		for id in pairs(W.learned) do c.recipes[id] = { prof = P.RECIPES[id].prof or "Alchemy" } end
		c.professions = { { name = "Alchemy", rank = W.skill, max = W.cap } }
		W:places()
	end
	ns.RankGuide.where = { ["Trainer A"] = { id = 1, map = 1429, x = 40, y = 60, zone = "Elwynn Forest", area = "Goldshire" } }
	ns.Places.Go = function(p) W.went = p return "pin" end
	ns.Session.startMoney = ns.Session.startMoney or W.gold
	W:advance(4)
	W:bagsMoved()
	W:advance(2)
end
function World:reload()
	self:log("/reload")
	self:leave()
	self:fire("PLAYER_LOGOUT")
	self:login()
end
-- The places met before, as the addon keeps them.
function World:places()
	local db, now, k = AzerothCapitalDB, math.floor(self.now), self.known
	local function city(kind, name, id, x) return { k = kind, n = name, id = id, map = 1453, x = x, y = 70, z = "Stormwind City", f = "Alliance", at = now } end
	db.places = {
		["npc:1"] = k.trainer and { k = "trainer", n = "Trainer A", id = 1, map = 1429, x = 40, y = 60, z = "Elwynn Forest", f = "Alliance", at = now, t = "alchemy" } or nil,
		["auctioneer:1"] = k.auction and city("auction", "Auctioneer", nil, 60) or nil,
		["mailbox:1"] = k.mail and city("mail", "Mailbox", nil, 61) or nil,
		["npc:2"] = k.merchant and city("merchant", "Vial Seller", 2, 62) or nil,
		["npc:3"] = k.bank and city("bank", "Banker", 3, 63) or nil,
	}
	db.merchants = { [2] = k.merchant and { name = "Vial Seller", at = now, b = self.ns.ClientBuild(), faction = "Alliance", items = { { i = P.VIAL, p = ASKS[P.VIAL], n = 1 } } } or nil }
end

-- ------------------------------------------------------------ the app's data
-- `f(world)` makes the file the app writes (P.app below); nil: no app.
function World:feed(f)
	if f then self.app = f end
	AzerothCapitalAppData = self.app and self.app(self) or nil
	if self.ns then self.ns.Touch() end
end
local function material(id, need, held, cost) return { id, need, held, need - held, 0, cost, ASKS[id] and "vendor" or "auction", 0, P.NAMES[id] } end
local function path(W)
	return {
		name = "Alchemy", from = 60, to = 200, target = 300, crafts = 126, cost = 16200, recipes = 1650, back = 1400, net = 15550, at = math.floor(W.now) - 3600,
		steps = {
			{ k = "c", id = 2330, n = "Minor Healing Potion", a = 60, b = 75, y = 55, g = 95, x = 22, c = 2200, r = 0, v = 400, l = "known", ls = 0, li = 0, p = 118, made = 22, kept = 0, ah = 5, ve = 17,
				m = { material(2447, 22, 3, 1900), material(765, 22, 10, 700), material(3371, 22, 0, 440) }, t = {} },
			{ k = "r", rank = "journeyman", n = "Lavorante", a = 75, b = 150, lv = 10, fs = 50, how = "trainer", basis = "guides",
				places = { { "alliance", "Trainer A", "Elwynn Forest", "Goldshire" }, }, t = {} },
			{ k = "c", id = 3170, n = "Elixir of Lion's Strength", a = 75, b = 110, y = 90, g = 130, x = 44, c = 5000, r = 250, v = 0, l = "trainer_estimated", ls = 75, li = 0, p = 2454, made = 44, kept = 0, ah = 0, ve = 44,
				m = { material(2447, 44, 0, 4400), material(2449, 88, 0, 600), material(3371, 44, 0, 880) }, t = {} },
		},
		buy = { { 2447, 63, 0, 6300, false, "Peacebloom" }, { 765, 12, 0, 700, false, "Silverleaf" }, { 2449, 88, 0, 600, false, "Earthroot" }, { 3371, 66, 0, 1320, true, "Empty Vial" } },
	}
end
-- `opt`: path (true: the way to 200), plan ({ { recipe, crafts }, … }), posts
-- ({ { item, units, price }, … }), age (seconds).
function P.app(opt)
	return function(W)
		local prices, crafts, shop, by, posts = {}, {}, {}, {}, {}
		for id, p in pairs(P.PRICE) do prices[id] = { p, p, 5000 } end
		for _, c in ipairs(opt.plan or {}) do
			local rec, r = P.RECIPES[c[1]], {}
			for _, x in ipairs(rec.r) do
				local id, p = x[1], ASKS[x[1]] or P.PRICE[x[1]]
				r[#r + 1] = { i = id, n = x[2] }
				if not by[id] then
					by[id] = { i = id, n = 0, vendor = ASKS[id] ~= nil, max = ASKS[id] or math.floor(p * 1.1), name = P.NAMES[id], u = {} }
					shop[#shop + 1] = by[id]
				end
				local l = by[id]
				l.n = l.n + x[2] * c[2]
				l.cost, l.u[#l.u + 1] = l.n * p, { s = c[1], n = x[2] * c[2] }
			end
			crafts[#crafts + 1] = { spell = c[1], n = c[2], profit = 5000, name = rec.name, r = r }
		end
		for _, p in ipairs(opt.posts or {}) do posts[#posts + 1] = { i = p[1], n = p[2], min = math.floor(p[3] * 0.7), normal = p[3], max = p[3] * 2, name = P.NAMES[p[1]] } end
		return { version = 3, generated = math.floor(W.now) - (opt.age or 600), market = W.ns.Scan.Market(), prices = prices, plan = { gold = W.gold, reserve = 0.25 },
			deals = {}, carry = {}, routes = {}, notices = {}, posts = {}, crafts = crafts, shopping = shop,
			chars = { ["Player-1403-0A1B2C3D"] = { crafts = crafts, shopping = shop, posts = posts, leveling = opt.path and { alchemy = path(W) } or nil } } }
	end
end

-- ------------------------------------------------------------- bags, as API
function World:bagsApi()
	local W = self
	local function box(b) return W.bags[b] or W.bank[b] end
	C_Container.GetContainerNumSlots = function(b) return box(b) and W.slots or 0 end
	C_Container.GetContainerNumFreeSlots = function(b) return box(b) and W.slots - #box(b) or 0 end
	-- A right-click: sold at a merchant's, moved at the bank.
	C_Container.UseContainerItem = function(b, s)
		local c = box(b)
		local e = c and c[s]
		if not e then return end
		if W.place == "merchant" and W.bags[b] then
			table.remove(c, s)
			W:log("sold to the merchant", e.stackCount, P.NAMES[e.itemID])
			W:money((PAYS[e.itemID] or 1) * e.stackCount)
			W:bagsMoved()
		elseif W.place == "bank" then
			table.remove(c, s)
			local from, to = W.bags, W.bank
			if W.bank[b] then from, to = to, from end
			local left = W:give(e.itemID, e.stackCount, to)
			if left > 0 then W:give(e.itemID, left, from) end
			W:after(0.1, function() W:fire("PLAYERBANKSLOTS_CHANGED", 1) W:bagsMoved() end)
		end
	end
	-- A part of a stack on the cursor, and then given to the merchant.
	local cursor
	C_Container.SplitContainerItem = function(b, s, n)
		local e = W.bags[b] and W.bags[b][s]
		if e and n < e.stackCount then cursor = { e, n } end
	end
	PickupMerchantItem = function(i)
		if i ~= 0 or not cursor or W.place ~= "merchant" then return end
		local e, n = cursor[1], cursor[2]
		cursor, e.stackCount = nil, e.stackCount - n
		W:log("sold to the merchant", n, P.NAMES[e.itemID])
		W:money((PAYS[e.itemID] or 1) * n)
		W:bagsMoved()
	end
end

-- -------------------------------------------------------- the profession
function World:professionApi()
	local W, C = self, C_TradeSkillUI
	GetProfessions = function() return 1 end
	GetProfessionInfo = function() return "Alchemy", 1, W.skill, W.cap, 0, 0, 171 end
	C.GetBaseProfessionInfo = function() return W.craftOpen and { professionName = "Alchemy", professionID = 171, skillLevel = W.skill, maxSkillLevel = W.cap } or nil end
	C.GetAllRecipeIDs = function()
		local out = {}
		for id in pairs(W.craftOpen and W.learned or {}) do out[#out + 1] = id end
		table.sort(out)
		return out
	end
	C.GetRecipeInfo = function(id)
		local r = P.RECIPES[id]
		return r and { recipeID = id, name = r.name, learned = W.learned[id] == true, relativeDifficulty = W.skill >= r.grey and 3 or 1, numSkillUps = 1, categoryID = 1 } or nil
	end
	C.GetRecipeCooldown = function() return 0 end
	C.GetRecipeSchematic = function(id)
		local r, slots = P.RECIPES[id], {}
		for _, x in ipairs(r and r.r or {}) do slots[#slots + 1] = { reagentType = 1, quantityRequired = x[2], reagents = { { itemID = x[1] }, } } end
		return { outputItemID = r and r.out, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = slots }
	end
	C.CraftRecipe = function(id, n)
		W.mock.crafted[#W.mock.crafted + 1] = { id, n }
		W:cast(id, n or 1)
	end
end
function World:craftable(id)
	local r = P.RECIPES[id]
	if not r or not self.learned[id] then return 0 end
	local n = math.huge
	for _, x in ipairs(r.r) do n = math.min(n, math.floor(self:count(x[1]) / x[2])) end
	return n
end
-- `n` crafts, one every second and a half.
-- (The room for the product is looked for before the materials are taken.)
function World:roomToMake(out, id)
	if not out or self:room(out, 1) then return true end
	self.casting, self.mock.recasts = nil, 0
	self:log("no room for", P.NAMES[out])
	self:fire("UI_ERROR_MESSAGE", 1, "Inventory is full.")
	self:fire("UNIT_SPELLCAST_FAILED", "player", "c", id)
	return false
end
function World:cast(id, n)
	local W, r = self, P.RECIPES[id]
	if W.casting then return end
	n = math.min(n, W:craftable(id))
	if n <= 0 then return W:after(0.1, function() W:fire("UNIT_SPELLCAST_FAILED", "player", "c", id) end) end
	W:log("crafts", n, P.NAMES[r.out])
	W.casting, W.mock.recasts = true, n
	local function one()
		if not W.casting then return end
		if not W.craftOpen or W:craftable(id) <= 0 then
			W.casting, W.mock.recasts = nil, 0
			return W:fire("UNIT_SPELLCAST_INTERRUPTED", "player", "c", id)
		end
		if not W:roomToMake(r.out, id) then return end
		for _, x in ipairs(r.r) do W:take(x[1], x[2]) end
		W:give(r.out, 1)
		n, W.made[id] = n - 1, (W.made[id] or 0) + 1
		W.mock.recasts = n
		W:fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c" .. W.clock, id)
		W:fire("TRADE_SKILL_ITEM_CRAFTED_RESULT", { itemID = r.out })
		if W.skill < W.cap and W.skill < r.grey then
			W.skill = W.skill + 1
			W:fire("SKILL_LINES_CHANGED")
			W:fire("TRADE_SKILL_LIST_UPDATE")
		end
		W:bagsMoved()
		if n > 0 then W:after(1.5, one) else W.casting = nil end
	end
	W:after(1.5, one)
end
function World:openCraft()
	if self.craftOpen then return end
	self.craftOpen, self.place = true, self.place or "craft"
	ProfessionsFrame.shown = true
	ProfessionsFrame:Show()
	self:log("opens the profession")
	self:fire("TRADE_SKILL_SHOW")
	self:fire("TRADE_SKILL_LIST_UPDATE")
	self:advance(1.5)
end
function World:closeCraft()
	if not self.craftOpen then return end
	self.craftOpen, self.casting, self.mock.recasts, ProfessionsFrame.shown = nil, nil, 0, false
	if self.place == "craft" then self.place = nil end
	self:fire("TRADE_SKILL_CLOSE")
end

-- ------------------------------------------------------------ the mailbox
function World:mailApi()
	local W = self
	W.mock.mail = W.mail
	local function moved() W:fire("MAIL_INBOX_UPDATE") end
	TakeInboxMoney = function(i)
		local m = W.mail[i]
		if not m then return end
		local g = m.money or 0
		m.money = 0
		if #m.items == 0 then table.remove(W.mail, i) end
		W:log("takes the gold of a letter", g)
		W:after(0.15, function() W:money(g) moved() end)
	end
	TakeInboxItem = function(i, a)
		local m = W.mail[i]
		local it = m and m.items[a]
		if not it then return end
		if not W:room(it.itemID, it.count) then return W:fire("UI_ERROR_MESSAGE", 1, "Inventory is full.") end
		table.remove(m.items, a)
		if #m.items == 0 and (m.money or 0) == 0 then table.remove(W.mail, i) end
		W:give(it.itemID, it.count)
		W:log("takes from a letter", it.count, P.NAMES[it.itemID])
		W:after(0.15, function() W:bagsMoved() moved() end)
	end
	HasNewMail = function() return W.newMail and #W.mail > 0 or false end
end

-- -------------------------------------------------------- the auction house
-- So many units on sale at a price, by another player.
function World:sell(id, unit, qty)
	local l = self.market[id] or {}
	self.market[id], l[#l + 1] = l, { unitPrice = unit, quantity = qty }
	table.sort(l, function(a, b) return a.unitPrice < b.unitPrice end)
end
function World:cost(id, qty)
	local t, left = 0, qty
	for _, r in ipairs(self.market[id] or {}) do
		local k = math.min(left, r.quantity)
		t, left = t + k * r.unitPrice, left - k
	end
	return left <= 0 and t or nil
end
function World:auctionApi()
	local W, A, mock = self, C_AuctionHouse, self.mock
	-- (What the server answers, unless the window was closed meanwhile.)
	local function answer(dt, f) W:after(dt, function() if W.place == "auction" then f() end end) end
	A.HasFullCommoditySearchResults = function(id) return W.searched ~= nil and W.searched[id] ~= nil end
	mock.commodityResults = setmetatable({}, { __index = function(_, id) return W.searched and W.searched[id] or nil end })
	A.SendSearchQuery = function(key)
		local id = key.itemID
		mock.searches[#mock.searches + 1] = id
		answer(0.3, function()
			local rows = {}
			for i, r in ipairs(W.market[id] or {}) do rows[i] = { unitPrice = r.unitPrice, quantity = r.quantity, numOwnerItems = 0, owners = {} } end
			W.searched[id] = rows
			W:fire("COMMODITY_SEARCH_RESULTS_UPDATED", id)
		end)
	end
	A.SearchForItemKeys = function(keys)
		answer(0.3, function()
			mock.browse = {}
			for _, k in ipairs(keys) do
				local n, l = 0, W.market[k.itemID] or {}
				for _, r in ipairs(l) do n = n + r.quantity end
				if n > 0 then mock.browse[#mock.browse + 1] = { itemKey = k, totalQuantity = n, minPrice = l[1].unitPrice, containsOwnerItem = false } end
			end
			W:fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED")
		end)
	end
	local start = A.StartCommoditiesPurchase
	A.StartCommoditiesPurchase = function(id, qty)
		start(id, qty)
		answer(0.3, function()
			local c = W:cost(id, qty)
			if c then W:fire("COMMODITY_PRICE_UPDATED", math.floor(c / qty), c) else W:fire("COMMODITY_PRICE_UNAVAILABLE") end
		end)
	end
	A.ConfirmCommoditiesPurchase = function(id, qty)
		answer(0.3, function()
			local c, list, left = W:cost(id, qty), W.market[id], qty
			if not c or c > W.gold then return W:fire("COMMODITY_PURCHASE_FAILED") end
			while left > 0 do
				local k = math.min(left, list[1].quantity)
				list[1].quantity, left = list[1].quantity - k, left - k
				if list[1].quantity == 0 then table.remove(list, 1) end
			end
			W:log("bought", qty, P.NAMES[id], "for", c)
			W:money(-c)
			W:fire("COMMODITY_PURCHASE_SUCCEEDED")
			W:after(1, function()
				W:letter("Auction won", stacks(id, qty), 0, { "buyer", P.NAMES[id], "x", c, c, 0, 0, 0, 0, 0, qty })
				W:fire("UPDATE_PENDING_MAIL")
			end)
		end)
	end
	A.ReplicateItems = function()
		answer(2, function()
			local out = {}
			for id, l in pairs(W.market) do
				for _, r in ipairs(l) do for _, s in ipairs(stacks(id, math.min(600, r.quantity))) do out[#out + 1] = { itemID = id, count = s.count, buyout = s.count * r.unitPrice } end end
			end
			for i = 1, 60 do out[#out + 1] = { itemID = 12360, count = 1, buyout = 20000 + i * 10 } end
			mock.replicate = out
			W:fire("REPLICATE_ITEM_LIST_UPDATE")
		end)
	end
	local post = A.PostCommodity
	A.PostCommodity = function(loc, duration, qty, unit)
		post(loc, duration, qty, unit)
		local e = mock.containers[loc.bag] and mock.containers[loc.bag][loc.slot]
		if not e then return end
		local id = e.itemID
		qty = math.min(qty, W:count(id))
		W:take(id, qty)
		W:log("posted", qty, P.NAMES[id], "at", unit)
		W.auctions = (W.auctions or 100) + 1
		local auction = W.auctions
		W.owned[#W.owned + 1] = { auctionID = auction, itemKey = { itemID = id }, quantity = qty, buyoutAmount = unit, status = 0, timeLeftSeconds = 86400 }
		W:after(0.3, function() W:fire("AUCTION_HOUSE_AUCTION_CREATED", auction) W:bagsMoved() end)
	end
	A.GetAvailablePostCount = function(loc)
		local e = mock.containers[loc.bag] and mock.containers[loc.bag][loc.slot]
		return e and W:count(e.itemID) or 0
	end
	A.GetOwnedAuctions = function() return W.owned end
	A.QueryOwnedAuctions = function() answer(0.2, function() W:fire("OWNED_AUCTIONS_UPDATED") end) end
end
-- The player's auctions end: sold, or back in the mail.
function World:auctionsEnd(sold)
	for _, a in ipairs(self.owned) do
		local id, n, bid = a.itemKey.itemID, a.quantity, a.quantity * a.buyoutAmount
		if sold then
			self:letter("Auction successful: " .. P.NAMES[id], nil, math.floor(bid * 0.95), { "seller", P.NAMES[id], "y", bid, bid, 0, math.floor(bid * 0.05), 0, 0, 0, n })
		else
			self:letter("Auction expired: " .. P.NAMES[id], stacks(id, n))
		end
	end
	self.owned = {}
	self:fire("UPDATE_PENDING_MAIL")
end

-- ------------------------------------------------------------ the trainer
function World:trainerApi()
	local W = self
	local function list()
		local out = {}
		for _, id in ipairs({ 3170, 7837, 7845 }) do
			local r = P.RECIPES[id]
			out[#out + 1] = { r.name, W.learned[id] and "used" or W.skill >= r.learn and "available" or "unavailable", r.cost, "|Hitem:" .. r.out .. "::::::::1:::::::|h[" .. r.name .. "]|h", r.learn, id }
		end
		if W.cap == 75 then
			out[#out + 1] = { "Journeyman Alchemist", W.skill >= 50 and "available" or "unavailable", 500, nil, 50, "rank" }
		elseif W.cap == 150 then
			out[#out + 1] = { "Expert Alchemist", W.skill >= 125 and "available" or "unavailable", 5000, nil, 125, "rank" }
		end
		return out
	end
	GetNumTrainerServices = function() return #list() end
	GetTrainerServiceInfo = function(i) local s = list()[i] if s then return s[1], s[2] end end
	GetTrainerServiceSkillReq = function(i) local s = list()[i] return "Alchemy", s and s[5] or 0, s and W.skill >= s[5] end
	GetTrainerServiceCost = function(i) local s = list()[i] return s and s[3] or 0, false end
	GetTrainerServiceItemLink = function(i) local s = list()[i] return s and s[4] end
	GetTrainerServiceStepIndex = function() for i, s in ipairs(list()) do if s[6] == "rank" then return i end end end
	GetTrainerServiceLevelReq = function() return 1 end
	IsTradeskillTrainer = function() return true end
	BuyTrainerService = function(i)
		local s = list()[i]
		if not s or s[2] ~= "available" then return end
		if W.gold < s[3] then return W:fire("UI_ERROR_MESSAGE", 1, "You don't have enough money.") end
		W:log("learns", s[1])
		W.gold = W.gold - s[3]
		if s[6] == "rank" then W.cap = W.cap == 75 and 150 or 225 else W.learned[s[6]] = true end
		W:after(0.2, function()
			W:fire("PLAYER_MONEY")
			if s[6] ~= "rank" then W:fire("NEW_RECIPE_LEARNED", s[6]) end
			W:fire("SKILL_LINES_CHANGED")
			W:fire("TRAINER_UPDATE")
		end)
	end
end

-- ------------------------------------------------------------ the merchant
function World:merchantApi()
	local W, mock = self, self.mock
	mock.merchant = { { itemID = P.VIAL, name = P.NAMES[P.VIAL], price = ASKS[P.VIAL], stackCount = 1, numAvailable = -1 }, }
	BuyMerchantItem = function(i, qty)
		local e = mock.merchant[i]
		qty = qty or 1
		if qty <= 0 or qty > STACK then return W:log("the merchant refuses", qty) end
		if W.gold < qty * e.price then return W:fire("UI_ERROR_MESSAGE", 1, "You don't have enough money.") end
		if not W:room(e.itemID, qty) then return W:fire("UI_ERROR_MESSAGE", 1, "Inventory is full.") end
		W:log("buys", qty, P.NAMES[e.itemID])
		W.gold = W.gold - qty * e.price
		W:after(0.2, function()
			W:give(e.itemID, qty)
			W:fire("PLAYER_MONEY")
			W:bagsMoved()
			W:fire("MERCHANT_UPDATE")
		end)
	end
end

-- ------------------------------------------------------- going somewhere
function World:leave()
	local p = self.place
	self.place = p == "craft" and p or nil
	if p == "auction" then
		self.ah:Hide()
		self:fire("AUCTION_HOUSE_CLOSED")
	elseif p == "mail" then
		self:fire("MAIL_CLOSED")
	elseif p == "merchant" then
		self.mock.closeMerchant()
	elseif p == "trainer" then
		ClassTrainerFrame:Hide()
		self:fire("TRAINER_CLOSED")
	elseif p == "bank" then
		self:fire("BANKFRAME_CLOSED")
	end
	self:closeCraft()
	self:advance(1)
end
local NPC = { trainer = { 1, "Trainer A" }, merchant = { 2, "Vial Seller" }, bank = { 3, "Banker" } }
function World:go(place)
	if self.place == place then return end
	self:leave()
	self:advance(60)
	self:log("goes to", place)
	self.place = place
	local npc = NPC[place]
	self.mock.npc = npc and { guid = "Creature-0-1-1-1-" .. npc[1] .. "-0000000001", name = npc[2] } or nil
	if place == "auction" then
		self.searched = {}
		self.ah:Show()
		self:fire("AUCTION_HOUSE_SHOW")
		self:after(1.2, function() self:fire("AUCTION_HOUSE_BROWSE_RESULTS_UPDATED") end)
	elseif place == "mail" then
		self.newMail = false
		self:fire("MAIL_SHOW")
		self:fire("MAIL_INBOX_UPDATE")
	elseif place == "merchant" then
		self:merchantApi()
		self.mock.openMerchant()
	elseif place == "trainer" then
		self:trainerApi()
		ClassTrainerFrame.shown = true
		self:fire("TRAINER_SHOW")
	elseif place == "bank" then
		self:fire("BANKFRAME_OPENED")
	elseif place == "craft" then
		self.place = nil
		self:openCraft()
	end
	self:advance(3)
end

-- All there is, in one text: the same before and after a press means that
-- nothing happened.
function World:sign()
	local t = {}
	for id in pairs(P.NAMES) do t[#t + 1] = id .. ":" .. self:count(id) .. ":" .. self:count(id, true) end
	for id in pairs(self.learned) do t[#t + 1] = "r" .. id end
	table.sort(t)
	local m = 0
	for _, x in ipairs(self.mail) do
		m = m + (x.money or 0)
		for _, it in ipairs(x.items) do m = m + it.count * it.itemID end
	end
	t[#t + 1] = table.concat({ self.gold, self.skill, self.cap, m, #self.owned, tostring(self.place), tostring(self.craftOpen) }, "|")
	return table.concat(t, ",")
end

-- -------------------------------------------------------------- the player
function P.player(W) return setmetatable({ W = W, seen = {} }, Player) end
local function has(t, s) return type(t) == "string" and t:find(s, 1, true) ~= nil end
P.has = has
local function shown(f) return f and f.IsShown and f:IsShown() and true or false end

-- The panel beside the game's window that has a button for now: its name,
-- its button.
function Player:panel()
	local ns = self.W.ns
	local B, T, E = ns.Basket, ns.Trainer, ns.Errands
	for _, p in ipairs({ { "basket", B.Shown() and B.frame }, { "trainer", T.frame }, { "merchant", E.merchantFrame }, { "mail", E.mailFrame }, { "bank", E.bankFrame } }) do
		if p[2] and shown(p[2]) and p[2].button:IsEnabled() then return p[1], p[2].button end
	end
	return nil
end
-- Where the words of a step send who reads them.
local WORDS = { { "all'asta", "auction" }, { "casa d'aste", "auction" }, { "asta", "auction" }, { "posta", "mail" }, { "cassetta", "mail" }, { "Ritira", "mail" }, { "mercante", "merchant" },
	{ "banca", "bank" }, { "istruttore", "trainer" }, { "Impara", "trainer" }, { "Crea ", "craft" }, { "Vendi", "auction" } }
local function place(title)
	for _, w in ipairs(WORDS) do if has(title, w[1]) then return w[2] end end
	return nil
end

-- One step: what was read (title, detail, kind, label, bar…) and what came
-- of it (pane, press, went, posted, moved).
function Player:step()
	local W, ns = self.W, self.W.ns
	W:bagsMoved()
	W:advance(1.5)
	local before = W:sign()
	local h = ns.Home.Hero()
	local b = h and h.button or { kind = "none" }
	local s = { sign = before, at = W.place, title = h and h.title, detail = h and h.detail, source = h and h.source, kind = b.kind, label = b.label,
		bar = ns.Follow.BarText(), follow = ns.Follow.Get(), waits = ns.Follow.Waits(), onScreen = ns.Hud.Wanted() }
	W.went = nil
	local pane, button = self:panel()
	if pane then
		s.pane, s.press = pane, button:GetText()
		button:Click()
	elseif b.kind == "open" then
		-- (The profession's secure button: Home.lua H.Arm.)
		s.press = b.label
		if b.spell then ns.Home.PickOnOpen(b.spell, b.n) end
		if b.start then ns.Home.Begin(b.start) end
		W:openCraft()
	elseif b.kind ~= "none" and b.enabled ~= false then
		s.press = b.label
		ns.Home.Press(h)
	end
	W:advance(3)
	local guard = 0
	while W.casting and guard < 400 do W:advance(2) guard = guard + 1 end
	W:advance(1)
	-- (A rank to learn with no profession followed: the window's own Train.)
	if W.place == "trainer" and not pane and b.kind == "none" and has(s.title, "Impara") then
		local rank = GetTrainerServiceStepIndex()
		if rank then BuyTrainerService(rank) end
		W:advance(1)
	end
	W:advance(1)
	-- (The goods are in the game's sell window: its own button posts them.)
	for _, f in ipairs(W.place == "auction" and W.ah:IsShown() and { W.ah.CommoditiesSellFrame, W.ah.ItemSellFrame } or {}) do
		if f.location and f.shown and f.PostButton:IsEnabled() then
			s.posted = true
			W.mock.hardware, W.mock.clickCalls = true, 0
			f.PostButton:Click()
			W.mock.hardware = false
			W:advance(2)
		end
	end
	if W.went then
		s.went = W.went.k
		W:go(s.went)
	elseif W:sign() == before and pane ~= "basket" then
		-- (Nothing moved: the player reads the words.)
		local to = place(s.title)
		if to and to ~= W.place then
			s.walked = to
			W:go(to)
		end
	end
	s.moved = W:sign() ~= before
	if W.o.verbose then
		io.write(string.format("[%s] %s {%s} %s-> %s%s\n", tostring(s.at), tostring(s.title), tostring(s.label), s.pane and "<" .. s.pane .. "> " or "", tostring(s.press),
			s.went and " went " .. s.went or s.walked and " walked to " .. s.walked or s.moved and "" or " NOTHING"))
	end
	return s
end
-- Steps until `stop(step)` says so, `most` at the most: the steps, and
-- whether it stopped there.
function Player:play(most, stop)
	local out = {}
	for i = 1, most do
		out[i] = self:step()
		if stop(out[i]) then return out, true end
	end
	return out, false
end

return P
