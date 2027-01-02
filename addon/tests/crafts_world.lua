-- The simulated player's world (player_world.lua) with more professions, for
-- test_flows.lua: enchantments, which make no item, and the essences of a
-- tier that become one another; wands, bags and recipes sold an auction at a
-- time; a craft with a cooldown; a trainer a profession, and a merchant for
-- what each takes. Prices are made up.
--
--   local P = dofile("crafts_world.lua")
--   local W = P.new({ profs = { Enchanting = { 167, 225 } }, learned = { [7420] = true } })
local P = dofile("player_world.lua")
local World, Player, ASKS, PAYS = P.World, P.Player, P.ASKS, P.PAYS
local STACK = 20
local function def(id, name, price, pays, asks) P.NAMES[id] = name if price then P.PRICE[id] = price end PAYS[id] = pays or 5 if asks then ASKS[id] = asks end end
def(10940, "Strange Dust", 100, 0) def(10938, "Lesser Magic Essence", 200, 0) def(10939, "Greater Magic Essence", 600, 0)
def(10998, "Lesser Astral Essence", 700, 0) def(11082, "Greater Astral Essence", 2100, 0) def(11083, "Soul Dust", 500, 0)
def(4470, "Simple Wood", nil, 9, 38) def(6217, "Copper Rod", nil, 25, 124) def(6218, "Runed Copper Rod", nil, 31)
def(11287, "Lesser Magic Wand", 900, 100) def(11288, "Greater Magic Wand", 2500, 200)
def(2589, "Linen Cloth", 30, 13) def(2592, "Wool Cloth", 60, 33) def(2996, "Bolt of Linen Cloth", 90, 40) def(2997, "Bolt of Woolen Cloth", 200, 100)
def(2320, "Coarse Thread", nil, 2, 10) def(2321, "Fine Thread", nil, 25, 100)
def(4238, "Linen Bag", 700, 50) def(4240, "Woolen Bag", 1500, 200) def(14256, "Felcloth", 5000, 2000) def(14342, "Mooncloth", 60000, 4000)
def(4343, "Brown Linen Pants", 100, 25) def(4344, "Brown Linen Shirt", 40, 5)
def(3575, "Iron Bar", 300, 200) def(3577, "Gold Bar", 2500, 600)
def(3390, "Elixir of Lesser Agility", 2000, 35) def(3355, "Wild Steelbloom", 200, 25) def(2452, "Swiftthistle", 300, 15)
def(3396, "Recipe: Elixir of Lesser Agility", 3000, 250)
def(6344, "Formula: Enchant Bracer - Minor Spirit", 800, 100)
def(4345, "Pattern: Red Woolen Boots", 2000, 100)
P.ITEMRECIPE = { [3396] = 2333, [6344] = 7766 }
P.SINGLE = { [3396] = true, [6344] = true, [4238] = true, [4240] = true, [11287] = true, [11288] = true }
for id in pairs(P.SINGLE) do P.STACKS[id] = 1 end
P.CLASS = { [3396] = { 9, 6 }, [6344] = { 9, 8 }, [4345] = { 9, 2 }, [4238] = { 1, 0 }, [4240] = { 1, 0 }, [11287] = { 2, 19 }, [11288] = { 2, 19 } }
function P.Info(id, name)
	local c = P.CLASS[id] or { 7, 9 }
	return { name, id == P.JUNK and 0 or P.CLASS[id] and 2 or 1, 1, 0, P.StackOf(id), PAYS[id] or 1, c[1], c[2], 0 }
end
for id, r in pairs(P.RECIPES) do r.prof = "Alchemy" end
local R = P.RECIPES
R[2333] = { prof = "Alchemy", name = "Elixir of Lesser Agility", out = 3390, r = { { 3355, 1 }, { 2452, 1 }, { 3371, 1 } }, grey = 205, item = 3396 }
R[11479] = { prof = "Alchemy", name = "Transmute: Iron to Gold", out = 3577, r = { { 3575, 1 } }, grey = 280, cd = 86400 }
R[7421] = { prof = "Enchanting", name = "Runed Copper Rod", out = 6218, r = { { 6217, 1 }, { 10940, 1 }, { 10938, 1 } }, grey = 10 }
R[7418] = { prof = "Enchanting", name = "Enchant Bracer - Minor Health", r = { { 10940, 1 } }, grey = 110 }
R[7420] = { prof = "Enchanting", name = "Enchant Chest - Minor Health", r = { { 10940, 1 } }, grey = 110, learn = 15, cost = 100 }
R[7443] = { prof = "Enchanting", name = "Enchant Chest - Minor Mana", r = { { 10938, 1 } }, grey = 120, learn = 20, cost = 200 }
R[7457] = { prof = "Enchanting", name = "Enchant Bracer - Minor Stamina", r = { { 10940, 3 } }, grey = 140, learn = 50, cost = 250 }
R[7766] = { prof = "Enchanting", name = "Enchant Bracer - Minor Spirit", r = { { 10938, 2 } }, grey = 145, item = 6344 }
R[14293] = { prof = "Enchanting", name = "Lesser Magic Wand", out = 11287, r = { { 4470, 1 }, { 10938, 1 } }, grey = 115, learn = 10, cost = 200 }
R[14807] = { prof = "Enchanting", name = "Greater Magic Wand", out = 11288, r = { { 4470, 1 }, { 10939, 1 } }, grey = 150, learn = 70, cost = 500 }
R[2963] = { prof = "Tailoring", name = "Bolt of Linen Cloth", out = 2996, r = { { 2589, 2 } }, grey = 50, learn = 1 }
R[2964] = { prof = "Tailoring", name = "Bolt of Woolen Cloth", out = 2997, r = { { 2592, 3 } }, grey = 105, learn = 75, cost = 200 }
R[3755] = { prof = "Tailoring", name = "Linen Bag", out = 4238, r = { { 2996, 3 }, { 2320, 3 } }, grey = 95, learn = 45, cost = 100 }
R[3757] = { prof = "Tailoring", name = "Woolen Bag", out = 4240, r = { { 2997, 3 }, { 2321, 1 } }, grey = 130, learn = 80, cost = 300 }
R[3914] = { prof = "Tailoring", name = "Brown Linen Pants", out = 4343, r = { { 2996, 2 }, { 2320, 1 } }, grey = 85, learn = 30, cost = 50 }
R[18560] = { prof = "Tailoring", name = "Mooncloth", out = 14342, r = { { 14256, 2 } }, grey = 300, cd = 342000 }
P.LINES = { Alchemy = { 1, 171, 1 }, Enchanting = { 2, 333, 2 }, Tailoring = { 3, 197, 3 } }
local ORDER = { "Alchemy", "Enchanting", "Tailoring" }
-- The merchants and the trainers: id, name, goods.
P.NPCS = {
	{ id = 1, k = "trainer", name = "Trainer A", prof = "Alchemy" }, { id = 11, k = "trainer", name = "Trainer E", prof = "Enchanting" }, { id = 12, k = "trainer", name = "Trainer T", prof = "Tailoring" },
	{ id = 2, k = "merchant", name = "Vial Seller", goods = { 3371 } }, { id = 21, k = "merchant", name = "Enchanting Supplies", goods = { 4470, 6217 } },
	{ id = 22, k = "merchant", name = "Thread Seller", goods = { 2320, 2321 } },
	{ id = 3, k = "bank", name = "Banker" },
}
local function npcOf(k, id) for _, n in ipairs(P.NPCS) do if n.k == k and (id == nil or n.id == id) then return n end end end

local new = P.new
function P.new(o)
	local W = new(o)
	-- (`profs`: { [name] = { skill, cap } }.)
	W.profs = o.profs or { Alchemy = { o.skill or 62, o.cap or 75 } }
	W.cd = {}
	return W
end
local login = World.login
function World:login()
	local W = self
	local first = not W.seeded
	W.skill, W.cap = 1, 75
	login(W)
	if first then
		W:fire("SKILL_LINES_CHANGED")
		if W.ns.Planner.Listed then W.ns.Planner.Listed() end
		W.ns.Moved()
	end
	local where = {}
	for _, n in ipairs(P.NPCS) do if n.k == "trainer" then where[n.name] = { id = n.id, map = 1429, x = 40 + n.id, y = 60, zone = "Elwynn Forest", area = "Goldshire" } end end
	-- (The guide's own trainers, by profession, stand where these do.)
	for slug, g in pairs(W.ns.RankGuide.professions) do
		for _, rank in pairs(g) do
			for _, pl in ipairs(type(rank) == "table" and rank.places or {}) do
				for _, n in ipairs(P.NPCS) do if n.prof and n.prof:lower() == slug then where[pl[2]] = where[n.name] end end
			end
		end
	end
	W.ns.RankGuide.where = where
	W:advance(4)
end
function World:places()
	local db, now, k = AzerothCapitalDB, math.floor(self.now), self.known
	db.places = {
		["auctioneer:1"] = k.auction and { k = "auction", n = "Auctioneer", map = 1453, x = 60, y = 70, z = "Stormwind City", f = "Alliance", at = now } or nil,
		["mailbox:1"] = k.mail and { k = "mail", n = "Mailbox", map = 1453, x = 61, y = 70, z = "Stormwind City", f = "Alliance", at = now } or nil,
	}
	db.merchants = {}
	for _, n in ipairs(P.NPCS) do
		if k[n.k] and (n.k ~= "trainer" or self.profs[n.prof]) then
			db.places["npc:" .. n.id] = { k = n.k, n = n.name, id = n.id, map = 1453, x = 40 + n.id, y = 60, z = "Stormwind City", f = "Alliance", at = now, t = n.prof and n.prof:lower() or nil }
		end
		if n.k == "merchant" and k.merchant then
			local items = {}
			for _, id in ipairs(n.goods) do items[#items + 1] = { i = id, p = ASKS[id], n = 1 } end
			db.merchants[n.id] = { name = n.name, at = now, b = self.ns.ClientBuild(), faction = "Alliance", items = items }
		end
	end
end
-- A long time in one leap: the clock's timers go with it.
function World:jump(dt)
	for _, t in ipairs(self.timers) do t.at = t.at + dt end
	self.now, self.clock = self.now + dt, self.clock + dt
	self:sync()
	self:advance(5)
end
-- Using an item from the bags: an essence of a tier into the other, a recipe.
local PAIRS = { { 10938, 10939 }, { 10998, 11082 } }
function World:use(id)
	local W = self
	if W:count(id) <= 0 then return W:log("nothing to use", id) end
	for _, p in ipairs(PAIRS) do
		if id == p[1] and W:count(id) >= 3 then
			W:take(id, 3) W:give(p[2], 1) W:log("combines 3 into 1", P.NAMES[p[2]]) return W:after(0.2, function() W:bagsMoved() end)
		elseif id == p[2] then
			W:take(id, 1) W:give(p[1], 3) W:log("splits 1 into 3", P.NAMES[p[1]]) return W:after(0.2, function() W:bagsMoved() end)
		end
	end
	local spell = P.ITEMRECIPE[id]
	if spell and not W.learned[spell] then
		W:take(id, 1)
		W.learned[spell] = true
		W:log("learns by using", P.NAMES[id])
		W:after(0.2, function() W:bagsMoved() W:fire("NEW_RECIPE_LEARNED", spell) W:fire("SKILL_LINES_CHANGED") end)
	end
end
local bagsApi = World.bagsApi
function World:bagsApi()
	bagsApi(self)
	local W = self
	local use = C_Container.UseContainerItem
	C_Container.UseContainerItem = function(b, s)
		local e = W.bags[b] and W.bags[b][s]
		if e and W.place ~= "merchant" and W.place ~= "bank" then return W:use(e.itemID) end
		return use(b, s)
	end
end
local professionApi = World.professionApi
function World:professionApi()
	local W, C = self, C_TradeSkillUI
	professionApi(self)
	GetProfessions = function()
		local a = {}
		for _, n in ipairs(ORDER) do if W.profs[n] then a[#a + 1] = P.LINES[n][1] end end
		return unpack(a)
	end
	GetProfessionInfo = function(i)
		for n, l in pairs(P.LINES) do if l[1] == i and W.profs[n] then return n, 1, W.profs[n][1], W.profs[n][2], 0, 0, l[2] end end
	end
	C.GetBaseProfessionInfo = function()
		local n = W.craftOpen
		return n and { professionName = n, professionID = P.LINES[n][2], skillLevel = W.profs[n][1], maxSkillLevel = W.profs[n][2] } or nil
	end
	C.GetAllRecipeIDs = function()
		local out = {}
		for id in pairs(W.craftOpen and W.learned or {}) do if P.RECIPES[id].prof == W.craftOpen then out[#out + 1] = id end end
		table.sort(out)
		return out
	end
	C.GetRecipeInfo = function(id)
		local r = P.RECIPES[id]
		return r and { recipeID = id, name = r.name, learned = W.learned[id] == true, relativeDifficulty = (W.profs[r.prof] or { 0 })[1] >= ((W.ns and W.ns.Planner and W.ns.Planner.Thresholds(r.prof:lower())[id] or { 0, r.grey })[2]) and 3 or 1, numSkillUps = 1, categoryID = 1 } or nil
	end
	C.GetRecipeCooldown = function(id) return math.max(0, (W.cd[id] or 0) - W.now) end
	W.mock.knownSpells = W.learned
	IsPlayerSpell = function(id) return W.learned[id] == true end
end
function World:openCraft(prof)
	local W = self
	if type(prof) == "number" then prof = P.RECIPES[prof] and P.RECIPES[prof].prof end
	prof = prof or "Alchemy"
	if not W.profs[prof] then return W:log("no such profession", prof) end
	if W.craftOpen == prof then return end
	if W.craftOpen then W:closeCraft() end
	W.craftOpen, W.place = prof, W.place or "craft"
	ProfessionsFrame.shown = true
	ProfessionsFrame:Show()
	W:log("opens " .. prof)
	W:fire("TRADE_SKILL_SHOW")
	W:fire("TRADE_SKILL_LIST_UPDATE")
	W:advance(1.5)
end
local craftable = World.craftable
function World:craftable(id)
	if (self.cd[id] or 0) > self.now then return 0 end
	return craftable(self, id)
end
function World:cast(id, n)
	local W, r = self, P.RECIPES[id]
	if W.casting then return end
	local wanted = n
	n = math.min(n, W:craftable(id), r.cd and 1 or math.huge)
	if W.craftOpen ~= r.prof then n = 0 W:log("WRONG WINDOW", r.name, W.craftOpen) end
	if n <= 0 then return W:after(0.1, function() W:fire("UNIT_SPELLCAST_FAILED", "player", "c", id) end) end
	W:log("crafts", n, r.name)
	W.casting, W.mock.recasts = true, n
	local function one()
		if not W.casting then return end
		if not W.craftOpen or W:craftable(id) <= 0 then
			W.casting, W.mock.recasts = nil, 0
			return W:fire("UNIT_SPELLCAST_INTERRUPTED", "player", "c", id)
		end
		if not W:roomToMake(r.out, id) then return end
		for _, x in ipairs(r.r) do W:take(x[1], x[2]) end
		if r.out then W:give(r.out, 1) end
		if r.cd then W.cd[id] = W.now + r.cd end
		n, W.made[id] = n - 1, (W.made[id] or 0) + 1
		W.mock.recasts = n
		W:fire("UNIT_SPELLCAST_SUCCEEDED", "player", "c" .. W.clock, id)
		if r.out then W:fire("TRADE_SKILL_ITEM_CRAFTED_RESULT", { itemID = r.out }) end
		local p = W.profs[r.prof]
		-- (The game's own thresholds: always below yellow, less and less to grey.)
		local th = W.ns.Planner.Thresholds(r.prof:lower())[id]
		local y, g = th and th[1] or 1, th and th[2] or r.grey
		local chance = p[1] < y and 1 or p[1] >= g and 0 or (g - p[1]) / (g - y)
		W.luck = (W.luck or 0) + chance
		if W.luck >= 1 and p[1] >= p[2] then W.luck = 0 end
		if p[1] < p[2] and W.luck >= 1 then
			W.luck = W.luck - 1
			p[1] = p[1] + 1
			W:fire("SKILL_LINES_CHANGED")
			W:fire("TRADE_SKILL_LIST_UPDATE")
		end
		W:bagsMoved()
		if n > 0 then W:after(1.5, one) else
			W.casting = nil
			-- (The cast after a cooldown's: refused.)
			if r.cd and wanted > 1 then W:after(0.1, function() W:fire("UNIT_SPELLCAST_FAILED", "player", "c", id) end) end
		end
	end
	W:after(1.5, one)
end
-- Single auctions: recipe items, bags, wands.
local auctionApi = World.auctionApi
function World:auctionApi()
	auctionApi(self)
	local W, A, mock = self, C_AuctionHouse, self.mock
	for id in pairs(P.SINGLE) do mock.commodities[id] = nil end
	local function answer(dt, f) W:after(dt, function() if W.place == "auction" then f() end end) end
	mock.itemResults = setmetatable({}, { __index = function(_, id) return P.SINGLE[id] and W.searched and W.searched[id] or nil end })
	mock.commodityResults = setmetatable({}, { __index = function(_, id) return not P.SINGLE[id] and W.searched and W.searched[id] or nil end })
	A.HasFullItemSearchResults = function() return true end
	local search = A.SendSearchQuery
	A.SendSearchQuery = function(key, ...)
		local id = key.itemID
		if not P.SINGLE[id] then return search(key, ...) end
		mock.searches[#mock.searches + 1] = id
		answer(0.3, function()
			local rows = {}
			for i, r in ipairs(W.market[id] or {}) do for q = 1, math.min(10, r.quantity) do rows[#rows + 1] = { itemKey = { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 }, auctionID = id * 1000 + i * 100 + q, buyoutAmount = r.unitPrice, quantity = 1, owners = { "x" }, containsOwnerItem = false, row = r } end end
			W.searched[id] = rows
			W:fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = id, itemLevel = 0, itemSuffix = 0, battlePetSpeciesID = 0 })
		end)
	end
	local bid = A.PlaceBid
	A.PlaceBid = function(auction, amount)
		bid(auction, amount)
		answer(0.3, function()
			for id, rows in pairs(W.searched) do
				if P.SINGLE[id] then
					for k, a in ipairs(rows) do
						if a.auctionID == auction then
							if W.gold < amount then return W:fire("UI_ERROR_MESSAGE", 1, "no gold") end
							a.row.quantity = a.row.quantity - 1
							if a.row.quantity <= 0 then for j, r in ipairs(W.market[id]) do if r == a.row then table.remove(W.market[id], j) end end end
							table.remove(rows, k)
							W:log("bought one", P.NAMES[id], "for", amount)
							W:money(-amount)
							W:fire("AUCTION_HOUSE_PURCHASE_COMPLETED", auction)
							W:after(1, function() W:letter("Auction won", { { itemID = id, count = 1 } }, 0, { "buyer", P.NAMES[id], "x", amount, amount, 0, 0, 0, 0, 0, 1 }) W:fire("UPDATE_PENDING_MAIL") end)
							return
						end
					end
				end
			end
		end)
	end
	local post = A.PostItem
	A.PostItem = function(loc, duration, qty, b, buyout)
		post(loc, duration, qty, b, buyout)
		local e = mock.containers[loc.bag] and mock.containers[loc.bag][loc.slot]
		if not e then return end
		local id = e.itemID
		qty = math.min(qty or 1, W:count(id))
		W:take(id, qty)
		W:log("posted", qty, P.NAMES[id], "at", buyout)
		for _ = 1, qty do
			W.auctions = (W.auctions or 100) + 1
			local auction = W.auctions
			W.owned[#W.owned + 1] = { auctionID = auction, itemKey = { itemID = id, itemLevel = 0, itemSuffix = 0 }, quantity = 1, buyoutAmount = buyout, status = 0, timeLeftSeconds = 86400 }
			W:after(0.3, function() W:fire("AUCTION_HOUSE_AUCTION_CREATED", auction) W:bagsMoved() end)
		end
	end
end
function World:trainerApi()
	local W = self
	local npc = npcOf("trainer", W.npcID) or npcOf("trainer")
	local prof = npc.prof
	local p = W.profs[prof] or { 0, 0 }
	local function list()
		local out, ids = {}, {}
		for id, r in pairs(P.RECIPES) do if r.prof == prof and r.learn and r.cost then ids[#ids + 1] = id end end
		table.sort(ids)
		for _, id in ipairs(ids) do
			local r = P.RECIPES[id]
			out[#out + 1] = { r.name, W.learned[id] and "used" or p[1] >= r.learn and "available" or "unavailable", r.cost, r.out and ("|Hitem:" .. r.out .. "::::::::1:::::::|h[" .. r.name .. "]|h") or nil, r.learn, id }
		end
		if p[2] == 75 then out[#out + 1] = { "Journeyman " .. prof, p[1] >= 50 and "available" or "unavailable", 500, nil, 50, "rank" }
		elseif p[2] == 150 then out[#out + 1] = { "Expert " .. prof, p[1] >= 125 and "available" or "unavailable", 5000, nil, 125, "rank" } end
		return out
	end
	GetNumTrainerServices = function() return #list() end
	GetTrainerServiceInfo = function(i) local s = list()[i] if s then return s[1], s[2] end end
	GetTrainerServiceSkillReq = function(i) local s = list()[i] return prof, s and s[5] or 0, s and p[1] >= s[5] end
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
		if s[6] == "rank" then p[2] = p[2] == 75 and 150 or 225 else W.learned[s[6]] = true end
		W:after(0.2, function()
			W:fire("PLAYER_MONEY")
			if s[6] ~= "rank" then W:fire("NEW_RECIPE_LEARNED", s[6]) end
			W:fire("SKILL_LINES_CHANGED")
			W:fire("TRAINER_UPDATE")
		end)
	end
end
function World:merchantApi()
	local W, mock = self, self.mock
	local npc = npcOf("merchant", W.npcID) or npcOf("merchant")
	mock.merchant = {}
	for _, id in ipairs(npc.goods) do mock.merchant[#mock.merchant + 1] = { itemID = id, name = P.NAMES[id], price = ASKS[id], stackCount = 1, numAvailable = -1 } end
	BuyMerchantItem = function(i, qty)
		local e = mock.merchant[i]
		qty = qty or 1
		if qty <= 0 or qty > STACK then return W:log("the merchant refuses", qty) end
		if W.gold < qty * e.price then return W:fire("UI_ERROR_MESSAGE", 1, "You don't have enough money.") end
		if not W:room(e.itemID, qty) then return W:fire("UI_ERROR_MESSAGE", 1, "Inventory is full.") end
		W:log("buys", qty, P.NAMES[e.itemID])
		W.gold = W.gold - qty * e.price
		W:after(0.2, function() W:give(e.itemID, qty) W:fire("PLAYER_MONEY") W:bagsMoved() W:fire("MERCHANT_UPDATE") end)
	end
end
-- (The NPC chosen, by its number: else the one the words name.)
function World:go(place, id)
	if self.place == place and (id == nil or id == self.npcID) then return end
	self:leave()
	self:advance(60)
	self:log("goes to", place, id or "")
	self.place = place
	local npc = npcOf(place, id) or npcOf(place)
	self.npcID = npc and npc.id or nil
	self.mock.npc = npc and { guid = "Creature-0-1-1-1-" .. npc.id .. "-0000000001", name = npc.name } or nil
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
		self:openCraft(id)
	end
	self:advance(3)
end
local sign = World.sign
function World:sign()
	local t = {}
	for _, n in ipairs(ORDER) do local p = self.profs[n] if p then t[#t + 1] = p[1] .. "/" .. p[2] end end
	return sign(self) .. "|" .. table.concat(t, ",") .. "|" .. tostring(self.npcID)
end

local WORDS = { { "all'asta", "auction" }, { "casa d'aste", "auction" }, { "asta", "auction" }, { "posta", "mail" }, { "cassetta", "mail" }, { "Ritira", "mail" }, { "mercante", "merchant" },
	{ "banca", "bank" }, { "istruttore", "trainer" }, { "Impara", "trainer" }, { "Crea ", "craft" }, { "Vendi", "auction" } }
local has = P.has
local function place(title) for _, w in ipairs(WORDS) do if has(title, w[1]) then return w[2] end end return nil end
function Player:step()
	local W, ns = self.W, self.W.ns
	W:bagsMoved()
	W:advance(1.5)
	local before = W:sign()
	local h = ns.Home.Hero()
	local b = h and h.button or { kind = "none" }
	local s = { sign = before, at = W.place, title = h and h.title, detail = h and h.detail, source = h and h.source, kind = b.kind, label = b.label,
		bar = ns.Follow.BarText(), follow = ns.Follow.Get(), waits = ns.Follow.Waits(), onScreen = ns.Hud.Wanted(), b = b }
	W.went = nil
	local pane, button = self:panel()
	if pane then
		s.pane, s.press = pane, button:GetText()
		button:Click()
	elseif b.kind == "open" then
		s.press = b.label
		if b.item then
			W:use(b.item)
		else
			if b.spell then ns.Home.PickOnOpen(b.spell, b.n) end
			if b.start then ns.Home.Begin(b.start) end
			W:openCraft(b.prof or b.spell)
		end
	elseif b.kind ~= "none" then
		s.press = b.label
		ns.Home.Press(h)
		-- (An enchantment: the player puts it on his own ring, as many as said.)
		if has(b.label, "Scegli la ricetta") then
			for id, r in pairs(P.RECIPES) do
				if not r.out and has(s.title, r.name) and W.craftOpen == r.prof then W:advance(1) W:cast(id, tonumber(s.title:match("Crea (%d+)")) or 1) end
			end
		end
	end
	W:advance(3)
	local guard = 0
	while W.casting and guard < 400 do W:advance(2) guard = guard + 1 end
	W:advance(1)
	if W.place == "trainer" and not pane and b.kind == "none" and has(s.title, "Impara") then
		local rank = GetTrainerServiceStepIndex()
		if rank then BuyTrainerService(rank) end
		W:advance(1)
	end
	W:advance(1)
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
		W:go(s.went, W.went.id)
	elseif W:sign() == before and pane ~= "basket" then
		local to = place(s.title)
		if to and to ~= W.place then s.walked = to W:go(to) end
	end
	s.moved = W:sign() ~= before
	if W.o.verbose then
		io.write(string.format("[%s] %s {%s:%s} %s-> %s%s | %s\n", tostring(s.at), tostring(s.title), tostring(s.kind), tostring(s.label), s.pane and "<" .. s.pane .. "> " or "", tostring(s.press),
			s.went and " went " .. s.went .. " " .. tostring(W.npcID) or s.walked and " walked to " .. s.walked or s.moved and "" or " NOTHING", tostring(s.detail):sub(1, 220)))
	end
	return s
end
return P
