-- The steps taken away from what a player already does: one click learns the
-- path's recipes at a trainer, the next recipe is picked when a batch ends,
-- the mailbox gives first what the step waits for, a thing a merchant
-- bought by mistake is one click away. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_fewer_steps.lua

package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
AzerothCapitalDB.settings.autoMail, AzerothCapitalDB.settings.autoBank = false, false
local C, L, F, H, S, E, A, K, U = ns.CraftQueue, ns.Leveling, ns.Follow, ns.Home, ns.Session, ns.Errands, ns.NativeAuction, ns.NativeCraft, ns.Hud

-- Bags and bank apart: what the game counts.
local bags, bank = { [2447] = 3, [765] = 10, [3371] = 0 }, {}
C_Item.GetItemCount = function(id, withBank) return (bags[id] or 0) + (withBank and bank[id] or 0) end
local gold = 50000
GetMoney = function() return gold end
S.startMoney = gold

local PEACEBLOOM, SILVERLEAF, VIAL, ROOT = 2447, 765, 3371, 2449
local guid = UnitGUID("player")
local function path()
	return {
		name = "Alchemy", from = 60, to = 150, target = 300, crafts = 126, cost = 16200, recipes = 750, back = 1400, net = 15550, at = mock.now - 3600,
		steps = {
			{ k = "c", id = 2330, n = "Minor Healing Potion", a = 60, b = 75, y = 55, g = 95, x = 22, c = 2200, r = 0, v = 400, l = "known", ls = 0, li = 0, p = 118, made = 22, kept = 0, ah = 5, ve = 17,
				m = { { PEACEBLOOM, 22, 3, 19, 0, 1900, "auction", 0, "Peacebloom" }, { SILVERLEAF, 22, 10, 12, 0, 700, "auction", 0, "Silverleaf" }, { VIAL, 22, 0, 22, 0, 440, "vendor", 0, "Empty Vial" } }, t = {} },
			{ k = "r", rank = "journeyman", n = "Lavorante", a = 75, b = 150, lv = 10, fs = 50, how = "trainer", basis = "guides", places = { { "alliance", "Trainer A", "Elwynn Forest", "Goldshire" } }, t = {} },
			{ k = "c", id = 3170, n = "Elixir of Lion's Strength", a = 75, b = 110, y = 90, g = 130, x = 44, c = 5000, r = 250, v = 0, l = "trainer_estimated", ls = 85, li = 0, p = 2454, made = 44, kept = 0, ah = 0, ve = 44,
				m = { { PEACEBLOOM, 44, 0, 44, 0, 4400, "auction", 0, "Peacebloom" }, { ROOT, 88, 0, 88, 10, 600, "auction", 0, "Earthroot" }, { VIAL, 44, 0, 44, 0, 880, "vendor", 0, "Empty Vial" } }, t = {} },
		},
		buy = { { PEACEBLOOM, 63, 0, 6300, false, "Peacebloom" }, { SILVERLEAF, 12, 0, 700, false, "Silverleaf" }, { ROOT, 88, 0, 600, false, "Earthroot" }, { VIAL, 66, 0, 1320, true, "Empty Vial" } },
	}
end
AzerothCapitalAppData = { generated = mock.now - 600, market = ns.Scan.Market(), prices = { [PEACEBLOOM] = { u = 100, m = 100 }, [SILVERLEAF] = { u = 60, m = 60 }, [ROOT] = { u = 7, m = 7 }, [118] = { u = 900, m = 900 }, [2454] = { u = 1500, m = 1500 } }, deals = {}, chars = { [guid] = { shopping = {}, posts = {}, crafts = {}, leveling = { alchemy = path() } } } }
local skill, cap = 62, 75
C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alchemy", skillLevel = skill, maxSkillLevel = cap } end
local learned = { [2330] = true }
C_TradeSkillUI.GetRecipeInfo = function(id)
	local names = { [2330] = "Minor Healing Potion", [3170] = "Elixir of Lion's Strength" }
	if not names[id] then return nil end
	return { recipeID = id, name = names[id], learned = learned[id] == true, relativeDifficulty = 1, numSkillUps = 1 }
end
AzerothCapitalDB.schematics = {
	[2330] = { name = "Minor Healing Potion", prof = "Alchemy", out = 118, min = 1, max = 1, r = { { PEACEBLOOM, 1 }, { SILVERLEAF, 1 }, { VIAL, 1 } } },
	[3170] = { name = "Elixir of Lion's Strength", prof = "Alchemy", out = 2454, min = 1, max = 1, r = { { PEACEBLOOM, 1 }, { ROOT, 2 }, { VIAL, 1 } } },
}
ns.Char().recipes = { [2330] = { prof = "Alchemy" } }
local prof = { name = "Alchemy", rank = 62, max = 75 }
ns.Char().professions = { prof }
AzerothCapitalDB.places = {
	["npc:1"] = { k = "trainer", n = "Trainer A", id = 1, map = 1429, x = 40, y = 60, z = "Elwynn Forest", f = "Alliance", at = mock.now, t = "alchemy" },
	["auctioneer:1"] = { k = "auction", n = "Auctioneer", map = 1453, x = 60, y = 70, z = "Stormwind City", f = "Alliance", at = mock.now },
	["mailbox:1"] = { k = "mail", n = "Mailbox", map = 1453, x = 61, y = 71, z = "Stormwind City", f = "Alliance", at = mock.now },
	["npc:3"] = { k = "bank", n = "Banker", id = 3, map = 1453, x = 63, y = 73, z = "Stormwind City", f = "Alliance", at = mock.now },
	["npc:2"] = { k = "merchant", n = "Vial Seller", id = 2, map = 1453, x = 62, y = 72, z = "Stormwind City", f = "Alliance", at = mock.now },
}
AzerothCapitalDB.merchants = { [2] = { name = "Vial Seller", at = mock.now, faction = "Alliance", items = { { i = VIAL, p = 20, n = 1 } } } }
ns.RankGuide.where = { ["Trainer A"] = { id = 1, map = 1429, x = 40, y = 60, zone = "Elwynn Forest", area = "Goldshire" } }
-- What the plan would do with the same bags, so that something competes.
AzerothCapitalAppData.chars[guid].posts = { { i = 858, n = 5, u = 900, t = "Lesser Healing Potion" } }
bags[858] = 5

local function bump()
	mock.now = mock.now + 61
	mock.fire("BAG_UPDATE_DELAYED")
	mock.fire("PLAYER_MONEY")
end
local function hero()
	bump()
	return H.Hero()
end
local function at(h, title, kind, label, why)
	local b = h.button or {}
	check(h.source == "follow" and has(h.title, title) and b.kind == kind and (label == nil or has(b.label, label)),
		string.format("%s: %s | %s | %s %s", why, tostring(h.source), tostring(h.title), tostring(b.kind), tostring(b.label)))
end

-- ------------------------------------------- the trainer: one click learns
do
	skill, cap, prof.rank, prof.max = 90, 150, 90, 150
	bags[PEACEBLOOM], bags[SILVERLEAF] = 0, 0
	local services = {
		{ "Elixirs", "header", 0 },
		{ "Elixir of Lion's Strength", "available", 250, "|Hitem:2454::::::::1:::::::|h[x]|h" },
		{ "Journeyman Alchemist", "available", 500 },
		{ "Elixir of Nothing We Need", "available", 9000, "|Hitem:9999::::::::1:::::::|h[x]|h" },
	}
	GetNumTrainerServices = function() return #services end
	GetTrainerServiceInfo = function(i) return services[i][1], services[i][2] end
	GetTrainerServiceSkillReq = function() return "Alchemy", 85, true end
	GetTrainerServiceCost = function(i) return services[i][3], 0 end
	GetTrainerServiceItemLink = function(i) return services[i][4] end
	GetTrainerServiceStepIndex = function() return 3 end
	IsTradeskillTrainer = function() return true end
	local bought = {}
	BuyTrainerService = function(i) bought[#bought + 1] = i end
	local T = ns.Trainer
	mock.fire("TRAINER_SHOW")
	check(#T.Lessons() == 0 and not (T.frame and T.frame:IsShown()), "nothing followed: the trainer's window is left alone")
	mock.fire("TRAINER_CLOSED")

	F.Path("alchemy")
	bump()
	local said = #mock.printed
	mock.fire("TRAINER_SHOW")
	local list, total = T.Lessons()
	check(#list == 1 and list[1].index == 2 and total == 250, "the path's recipe alone, not the rank nor the others: " .. #list .. ", " .. total)
	check(T.frame and T.frame:IsShown() and has(T.frame.button:GetText(), "Impara ("), "its panel, one button: " .. tostring(T.frame and T.frame.button:GetText()))
	local h = H.Hero()
	check(h.source == "follow" and h.button and h.button.label == "Impara" and h.button.short == "Impara" and S.ButtonFor(F.Task()).run, "the step's button does the same: " .. tostring(h.title) .. " | " .. tostring(h.button and h.button.label))
	T.frame.button:Click()
	check(#bought == 1 and bought[1] == 2 and #mock.printed == said, "one click learns it, with nothing in the chat")
	-- The gold that stays: the first lesson only as long as the purse pays it.
	gold = 200
	check(#T.Lessons() == 0, "too dear for the purse: not offered")
	gold = 50000
	services[2][2] = "used"
	mock.fire("TRAINER_UPDATE")
	check(not T.frame:IsShown(), "learned: the panel goes")
	mock.fire("TRAINER_CLOSED")
	check(not T.Here(), "away from the trainer")
end

-- ------------------------------- the profession window: the next recipe
do
	F.Stop()
	skill, cap, prof.rank, prof.max = 62, 75, 62, 75
	mock.installBlizzardFrames()
	mock.fire("ADDON_LOADED", "Blizzard_Professions")
	ns.Char().recipes[3170] = { prof = "Alchemy" }
	learned[3170] = true
	C_TradeSkillUI.GetRecipeCooldown = function() return 0 end
	bags[PEACEBLOOM], bags[SILVERLEAF], bags[VIAL], bags[ROOT] = 20, 5, 20, 20
	mock.craftable = { [2330] = 5, [3170] = 10 }
	ProfessionsFrame.shown = true
	ProfessionsFrame:Show()
	mock.fire("TRADE_SKILL_SHOW")
	ns.Char().recipes = { [2330] = { prof = "Alchemy" }, [3170] = { prof = "Alchemy" } }
	F.Craft({ spell = 2330, crafts = 5, name = "Minor Healing Potion" })
	F.Craft({ spell = 3170, crafts = 10, name = "Elixir of Lion's Strength" })
	check(F.Get() == "craft", "two recipes followed: " .. tostring(F.Get()))
	bump()
	check(K.Next() == "recipe" and mock.opened == 2330, "the key picks the first: " .. tostring(mock.opened))
	check(K.GoOn() == false, "nothing made yet: it stays")
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", 2330)
	check(K.GoOn() == false and mock.opened == 2330, "one made, more to make: it stays")
	for _ = 1, 4 do mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", 2330) end
	bags[SILVERLEAF], mock.craftable[2330] = 0, 0
	mock.opened = nil
	C_TradeSkillUI.GetRemainingRecasts = function() return 2 end
	check(K.GoOn() == false, "a batch under way: untouched")
	C_TradeSkillUI.GetRemainingRecasts = function() return 0 end
	bump()
	check(mock.opened == 3170, "the batch done: the next one by itself, no click: " .. tostring(mock.opened))
	-- One the player picked stays.
	K.picked = nil
	mock.opened = nil
	check(K.GoOn() == false and mock.opened == nil, "a recipe the player picked is left alone")
	F.Stop()
end

-- ------------------------------------------ the mailbox with the bags nearly full
do
	skill, cap = 62, 75
	bags[PEACEBLOOM], bags[SILVERLEAF], bags[VIAL], bags[ROOT] = 0, 0, 0, 0
	F.Path("alchemy")
	bump()
	local slots = C_Container.GetContainerNumFreeSlots
	C_Container.GetContainerNumFreeSlots = function(bag) return bag == 0 and 1 or 0 end
	local function letter(item, money) return { sender = "Auction House", subject = "x" .. tostring(item or money), money = money or 0, cod = 0, items = item and { { itemID = item, count = 5 } } or {} } end
	mock.mail = { letter(7909), letter(2450), letter(PEACEBLOOM), letter(nil, 1234) }
	mock.taken = {}
	check(E.CollectStep() == true and mock.taken[1][1] == "money" and #mock.mail == 3, "the gold first: it takes no room: " .. tostring(mock.taken[1][2]))
	check(E.CollectStep() == true and mock.taken[2][1] ~= "money" and #mock.mail == 2, "what the step waits for, before the rest: " .. tostring(mock.taken[2][2]))
	local left = {}
	for _, m in ipairs(mock.mail) do left[#left + 1] = m.items[1] and m.items[1].itemID or "gold" end
	check(table.concat(left, ",") == "7909,2450", "the herb first: " .. table.concat(left, ","))
	C_Container.GetContainerNumFreeSlots = function() return 0 end
	table.insert(mock.mail, 1, letter(PEACEBLOOM))
	mock.mail[#mock.mail + 1] = letter(nil, 99)
	check(E.CollectStep() == true and mock.taken[3][1] == "money", "the bags full: the gold still comes, behind a herb the step waits for too")
	local ok, why = E.CollectStep()
	check(not ok and has(why, "Borse piene"), "then it says so")
	C_Container.GetContainerNumFreeSlots = slots
	mock.mail = {}
	F.Stop()
end

-- --------------------------------------- a merchant: every line, one click
do
	local list = E.VendorList
	local AWL, FLASK = 4470, 3372
	mock.merchant = { { itemID = VIAL, name = "Empty Vial", price = 20, stackCount = 5, numAvailable = -1 }, { itemID = FLASK, name = "Leaded Vial", price = 400, stackCount = 5, numAvailable = -1 }, { itemID = AWL, name = "Simple Wood", price = 38, stackCount = 1, numAvailable = -1 } }
	for k, m in ipairs(mock.merchant) do mock.itemInfo[m.itemID], mock.cachedItems[m.itemID] = mock.itemInfo[m.itemID] or { m.name, 1, 1, 0, 20, 1, 7, 9, 0 }, true end
	local want = { [VIAL] = 30, [FLASK] = 10, [AWL] = 1 }
	local real = L.MerchantLines
	L.MerchantLines = function() return { { i = VIAL, n = want[VIAL], ready = true, name = "Empty Vial" }, { i = FLASK, n = want[FLASK], ready = true, name = "Leaded Vial" }, { i = AWL, n = want[AWL], ready = true, name = "Simple Wood" } } end
	for _, id in ipairs({ VIAL, FLASK, AWL }) do bags[id] = 0 end
	local buy = BuyMerchantItem
	BuyMerchantItem = function(index, n)
		mock.bought[#mock.bought + 1] = { index, n }
		local m = mock.merchant[index]
		gold = gold - m.price * math.ceil((n or m.stackCount) / m.stackCount)
	end
	gold = 50000
	mock.bought = {}
	bump()
	mock.fire("MERCHANT_SHOW")
	check(#E.VendorList() == 3 and has(E.merchantFrame.button:GetText(), "Compra tutto ("), "three lines, one button with the whole price: " .. tostring(E.merchantFrame.button:GetText()))
	local before = gold
	E.merchantFrame.button:Click()
	local got = {}
	for _, b in ipairs(mock.bought) do local id = mock.merchant[b[1]].itemID got[id] = (got[id] or 0) + b[2] end
	check(got[VIAL] == 30 and got[FLASK] == 10 and got[AWL] == 1 and before - gold == 120 + 800 + 38, "one click buys them all: " .. tostring(got[VIAL]) .. ", " .. tostring(got[FLASK]) .. ", " .. tostring(got[AWL]) .. " for " .. (before - gold))
	check(has(E.merchantStatus, "Comprati: 30 × Empty Vial, 10 × Leaded Vial, 1 × Simple Wood"), "and says what: " .. tostring(E.merchantStatus))
	check(E.BuyNext() == false, "on their way: a second click buys nothing more")
	mock.fire("MERCHANT_CLOSED")
	-- The gold that stays: the first line is the step's own, the others only
	-- with what is over the reserve.
	mock.now = mock.now + E.ARRIVES + 1
	E.Settle()
	for _, id in ipairs({ VIAL, FLASK, AWL }) do bags[id] = 0 end
	gold, S.startMoney, mock.bought = 300, 300, {}
	bump()
	mock.fire("MERCHANT_SHOW")
	E.BuyNext()
	check(300 - gold <= 225 and #mock.bought > 0, "a quarter of the purse stays in it: " .. gold .. " of 300 left")
	mock.fire("MERCHANT_CLOSED")
	BuyMerchantItem, L.MerchantLines, E.VendorList, gold, S.startMoney = buy, real, list, 50000, 50000
	mock.merchant = {}
end

-- ------------------------------------- the auction house: first thing to sell
do
	for id in pairs(bags) do bags[id] = 0 end
	bags[858] = 5
	local ah = AuctionHouseFrame
	ah:Show()
	mock.fire("ADDON_LOADED", "Blizzard_AuctionHouseUI")
	local M = AuctionHouseFrameDisplayMode
	local posts = A.Posts
	A.Posts = function() return { { i = 858, n = 5, need = 5, name = "Lesser Healing Potion" } } end
	local put = {}
	local toSell = A.PutToSell
	A.PutToSell = function(i) put[#put + 1] = i return true end
	local find = ns.Queue.FindInBags
	ns.Queue.FindInBags = function(i) return i == 858 and { bag = 0, slot = 1 } or nil end
	mock.fire("AUCTION_HOUSE_SHOW")
	ah:SetDisplayMode(M.Buy)
	check(#put == 0, "on the buy side nothing moves")
	ah:SetDisplayMode(M.ItemSell)
	check(#put == 1 and put[1] == 858, "the sell page opened: the first thing to sell is in it: " .. #put)
	ah:SetDisplayMode(M.Buy)
	ah:SetDisplayMode(M.ItemSell)
	check(#put == 1, "once a visit: an item the player takes out does not come back")
	mock.fire("AUCTION_HOUSE_CLOSED")
	AzerothCapitalDB.settings.writeBoxes = false
	mock.fire("AUCTION_HOUSE_SHOW")
	ah:SetDisplayMode(M.ItemSell)
	check(#put == 1, "writing in the game's windows off: nothing goes in")
	AzerothCapitalDB.settings.writeBoxes = nil
	mock.fire("AUCTION_HOUSE_CLOSED")
	ah:SetDisplayMode(M.Buy)
	A.Posts, A.PutToSell, ns.Queue.FindInBags = posts, toSell, find
end

-- ------------------------------------------------ the list closed, and back
do
	bags[858] = 0
	skill, cap = 62, 75
	local B = ns.Basket
	F.Path("alchemy")
	bump()
	mock.fire("AUCTION_HOUSE_SHOW")
	A.RefreshChips()
	check(B.Shown(), "the list is there by itself")
	local function chip() return A.special.basket end
	check(not (chip() and chip():IsShown()), "and the strip does not say it twice")
	mock.onScreen = {}
	B.frame.close:Click()
	A.RefreshChips()
	check(not B.Shown() and chip() and chip():IsShown() and has(mock.onScreen[1], "La tua spesa"), "closed by the player: one chip opens it again, and it says so: " .. tostring(mock.onScreen[1]))
	mock.fire("AUCTION_HOUSE_CLOSED")
	mock.fire("AUCTION_HOUSE_SHOW")
	A.RefreshChips()
	check(not B.Shown() and not B.On(), "at the next visit it stays closed")
	A.ShowRecipe(nil)
	chip():Click()
	check(B.Shown() and B.On() and AzerothCapitalDB.settings.basket == nil, "the chip's click: back, and by itself from now on")
	B.st.started = true
	B.frame.close:Click()
	check(not B.Shown() and B.On(), "closed in the middle of the shopping: that changes nothing for the next time")
	mock.fire("AUCTION_HOUSE_CLOSED")
	F.Stop()
end

if #(ns.db.errors or {}) > 0 then
	for _, e in ipairs(ns.db.errors) do io.stderr:write("ERROR KEPT: " .. tostring(type(e) == "table" and (e.m or e.msg or e.text or e[1]) or e) .. "\n") end
	failures = failures + 1
end
io.write(string.format("fewer steps: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
