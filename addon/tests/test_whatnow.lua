-- «And now what?» (Basket.lua, Follow.lua): from the shopping list to the
-- gold, never a moment without the next step and a button that does it. The
-- day's crafts for gold, then the same with a profession followed to 300.
-- Lua 5.1:
--
--   cd addon/tests && lua5.1 test_whatnow.lua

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

local PEACEBLOOM, SILVERLEAF, VIAL, POTION, BREW = 2447, 765, 3371, 118, 2330
for id, name in pairs({ [PEACEBLOOM] = "Peacebloom", [SILVERLEAF] = "Silverleaf", [VIAL] = "Empty Vial", [POTION] = "Minor Healing Potion" }) do
	mock.itemInfo[id] = { name, 1, 1, 0, 20, 1, 7, 9, 0 }
	mock.cachedItems[id] = true
	mock.commodities[id] = true
end
mock.containers = { [0] = {}, [1] = {} }
local clock = 1000
GetTime = function() return clock end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
AzerothCapitalDB.settings.autoMail, AzerothCapitalDB.settings.autoBank = false, false
local F, H, S, B, U = ns.Follow, ns.Home, ns.Session, ns.Basket, ns.Hud
local ah = mock.installBlizzardFrames()

local bags, mailbox = {}, {}
C_Item.GetItemCount = function(id) return bags[id] or 0 end
mock.player.money = 50000
S.startMoney = 50000
local guid = UnitGUID("player")

local learned = { [BREW] = true }
local skill = 62
C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alchemy", skillLevel = skill, maxSkillLevel = 75 } end
C_TradeSkillUI.GetRecipeInfo = function(id)
	return id == BREW and { recipeID = id, name = "Minor Healing Potion", learned = learned[id] == true, relativeDifficulty = 1, numSkillUps = 1 } or nil
end
AzerothCapitalDB.schematics = { [BREW] = { name = "Minor Healing Potion", prof = "Alchemy", out = POTION, min = 1, max = 1, r = { { PEACEBLOOM, 1 }, { SILVERLEAF, 1 }, { VIAL, 1 } } } }
ns.Char().recipes = { [BREW] = { prof = "Alchemy" } }
ns.Char().professions = { { name = "Alchemy", rank = 62, max = 75 } }
AzerothCapitalDB.places = {
	["auctioneer:1"] = { k = "auction", n = "Auctioneer", map = 1453, x = 60, y = 70, z = "Stormwind City", f = "Alliance", at = mock.now },
	["mailbox:1"] = { k = "mail", n = "Mailbox", map = 1453, x = 61, y = 71, z = "Stormwind City", f = "Alliance", at = mock.now },
	["npc:2"] = { k = "merchant", n = "Vial Seller", id = 2, map = 1453, x = 62, y = 72, z = "Stormwind City", f = "Alliance", at = mock.now },
}
AzerothCapitalDB.merchants = { [2] = { name = "Vial Seller", at = mock.now, b = ns.ClientBuild(), faction = "Alliance", items = { { i = VIAL, p = 20, n = 1 } } } }
local went
ns.Places.Go = function(p) went = p return "pin" end

local function path()
	return {
		name = "Alchemy", from = 60, to = 75, target = 300, crafts = 22, cost = 2200, recipes = 0, back = 0, net = 2200, at = mock.now - 600,
		steps = { { k = "c", id = BREW, n = "Minor Healing Potion", a = 60, b = 75, y = 75, g = 95, x = 22, c = 2200, r = 0, v = 400, l = "known", ls = 0, li = 0, p = POTION, made = 22, kept = 0, ah = 5, ve = 17,
			m = { { PEACEBLOOM, 22, 0, 22, 0, 2200, "auction", 0, "Peacebloom" }, { SILVERLEAF, 22, 0, 22, 0, 1320, "auction", 0, "Silverleaf" }, { VIAL, 22, 0, 22, 0, 440, "vendor", 0, "Empty Vial" } }, t = {} } },
		buy = { { PEACEBLOOM, 22, 0, 2200, false, "Peacebloom" }, { SILVERLEAF, 22, 0, 1320, false, "Silverleaf" }, { VIAL, 22, 0, 440, true, "Empty Vial" } },
	}
end
local function data(leveling)
	AzerothCapitalAppData = {
		version = 3, generated = mock.now - 600, market = ns.Scan.Market(),
		prices = { [PEACEBLOOM] = { 100, 100, 5000 }, [SILVERLEAF] = { 60, 60, 5000 }, [POTION] = { 900, 900, 500 } },
		plan = { gold = mock.player.money, reserve = 0.25 }, deals = {}, carry = {}, routes = {}, notices = {}, posts = {},
		crafts = { { spell = BREW, n = 10, profit = 5000, name = "Minor Healing Potion", r = { { i = PEACEBLOOM, n = 1 }, { i = SILVERLEAF, n = 1 }, { i = VIAL, n = 1 } } } },
		shopping = {
			{ i = PEACEBLOOM, n = 10, cost = 1000, max = 110, vendor = false, name = "Peacebloom", u = { { s = BREW, n = 10 } } },
			{ i = SILVERLEAF, n = 10, cost = 600, max = 70, vendor = false, name = "Silverleaf", u = { { s = BREW, n = 10 } } },
			{ i = VIAL, n = 10, cost = 200, max = 20, vendor = true, name = "Empty Vial", u = { { s = BREW, n = 10 } } },
		},
	}
	local d = AzerothCapitalAppData
	d.chars = { [guid] = { crafts = d.crafts, shopping = d.shopping, posts = {}, leveling = leveling and { alchemy = path() } or nil } }
	for id, unit in pairs({ [PEACEBLOOM] = 100, [SILVERLEAF] = 60 }) do
		mock.commodityResults[id] = { { unitPrice = unit, quantity = 300, numOwnerItems = 0 } }
	end
end
local function bump()
	mock.now, clock = mock.now + 61, clock + 61
	mock.fire("BAG_UPDATE_DELAYED")
	mock.fire("PLAYER_MONEY")
end
-- The one step now, with what does it: on Today, and on the bar.
local function step(why, title, kind, label)
	bump()
	local h = H.Hero()
	local b = h.button or {}
	check(has(h.title, title) and b.kind ~= nil and b.kind ~= "none" and (kind == nil or b.kind == kind) and (label == nil or has(b.label, label)),
		string.format("%s: %s | %s | %s", why, tostring(h.title), tostring(b.kind), tostring(b.label)))
	check(U.Wanted(), why .. ": the bar says it")
	return h
end
-- At the auction house: the list, read and bought.
local function shopping()
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	check(B.Shown() or B.Open(), "the list opens")
	for _ = 1, 20 do
		local a = B.st and B.st.asked
		if not a then break end
		mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", a.l.i)
	end
	check(B.frame.button:GetText() == "Inizia acquisti", "one button to start: " .. tostring(B.frame.button:GetText()))
	for _ = 1, 9 do
		if B.st.phase == "done" then break end
		B.frame.button:Click()
		local p = B.pending
		if not p then break end
		mock.fire("COMMODITY_PRICE_UPDATED", 0, p.cost)
		mock.player.money = mock.player.money - p.cost
		mailbox[p.i] = (mailbox[p.i] or 0) + p.n
		mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
	end
	check(B.st.phase == "done" and has(B.frame.step:GetText(), "Adesso: ") and has(B.frame.step:GetText(), "posta"), "bought: what to do now: " .. tostring(B.frame.step:GetText()))
	check(B.frame.button:GetText() == "Portami lì", "and the button that takes there: " .. tostring(B.frame.button:GetText()))
	went = nil
	clock = clock + B.HOLD + 0.1
	B.Draw()
	B.frame.button:Click()
	check(went and went.k == "mail" and not B.Shown(), "to the mailbox")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
end
local function letters()
	step("after the shopping", "Ritira i materiali dalla posta", "guide", "Portami")
	for id, n in pairs(mailbox) do bags[id] = (bags[id] or 0) + n end
	mailbox = {}
end
local function craft(n, out)
	for i = 1, n do mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast" .. i, BREW) end
	for _, id in ipairs({ PEACEBLOOM, SILVERLEAF, VIAL }) do bags[id] = bags[id] - n end
	bags[POTION] = (bags[POTION] or 0) + (out or n)
end

-- ------------------------------------------------- the day's crafts, for gold
do
	data()
	check(F.Get() == nil, "nothing followed")
	shopping()
	check(F.Get() == "craft" and F.Left(BREW) == 10, "what it was bought for is followed")
	letters()
	local h = step("the letters taken", "Empty Vial", "guide", "Portami")
	went = nil
	H.Press(h)
	check(went and went.k == "merchant", "to the merchant who sells the vials")
	-- At the merchant: one click buys them, the next opens the profession.
	mock.merchant = { { itemID = VIAL, name = "Empty Vial", price = 20, stackCount = 1, numAvailable = -1 } }
	mock.openMerchant()
	local mp = AzerothCapitalMerchantPanel
	check(mp and mp:IsShown() and has(mp.button:GetText(), "Compra 10"), "what to buy here: " .. tostring(mp and mp.button:GetText()))
	mp.button:Click()
	check(not mp.button:IsEnabled(), "nothing said until they are in the bags: " .. tostring(mp.button:GetText()) .. " " .. tostring(mp.status:GetText()))
	bags[VIAL] = 10
	mock.fire("BAG_UPDATE_DELAYED")
	check(mp.button:IsEnabled() and has(mp.button:GetText(), "Apri") and has(mp.lines[1]:GetText(), "Adesso: Crea 10 Minor Healing Potion"), "bought: what to do now: " .. tostring(mp.lines[1]:GetText()) .. " | " .. tostring(mp.button:GetText()))
	local opened
	local real = H.OpenRecipe
	H.OpenRecipe = function(spell, n) opened = { spell, n } return true end
	mp.button:Click()
	check(opened and opened[1] == BREW and opened[2] == 10 and not mp:IsShown(), "the profession on its recipe, with the quantity")
	H.OpenRecipe = real
	mock.closeMerchant()
	step("the vials bought", "Crea 10 Minor Healing Potion", "open", "Apri")
	craft(10)
	step("made", "Minor Healing Potion", "guide", "Portami")
	mock.fire("AUCTION_HOUSE_SHOW")
	step("at the auction house", "Minor Healing Potion", "guide", "Mettilo nella finestra di vendita")
	bags[POTION] = 0
	mock.fire("AUCTION_HOUSE_CLOSED")
	h = step("posted", "Fatto: 10 × Minor Healing Potion", "guide", "Prossima mossa")
	H.Press(h)
	check(F.Get() == nil and ns.Terminal.frame and ns.Terminal.frame:IsShown() and ns.Terminal.tab == "today", "on to what is worth doing next, on Today")
	ns.Terminal.frame:Hide()
end

-- ------------------------------ with a profession taken to 300 behind it
do
	mock.now, clock = mock.now + 7200, clock + 7200
	AzerothCapitalDB.purchases.log = {}
	AzerothCapitalDB.crafted = {}
	bags, mailbox = {}, {}
	mock.player.money = 50000
	data(true)
	check(F.Path("alchemy") == true, "Alchemy to 300")
	shopping()
	letters()
	local h = step("the letters taken", "Empty Vial", "guide", "Portami")
	check(h.source == "follow", "of what is followed")
	bags[VIAL] = math.max(bags[PEACEBLOOM] or 0, bags[SILVERLEAF] or 0)
	step("the vials bought", "Minor Healing Potion", "open", "Apri")
	-- All made: the recipes' sale, or the profession's own step, and never
	-- nothing.
	for _ = 1, 12 do
		bump()
		local st = F.State()
		if not st or st.done or (bags[VIAL] or 0) == 0 then break end
		craft(1)
		skill = math.min(75, skill + 1)
	end
	step("crafted", "", nil, nil)
	F.Stop()
	F.Stop()
end

-- --------------------------------- no mailbox met yet, none on the map
do
	mock.now, clock = mock.now + 7200, clock + 7200
	AzerothCapitalDB.purchases.log = {}
	AzerothCapitalDB.crafted = {}
	AzerothCapitalDB.places["mailbox:1"] = nil
	bags, mailbox = {}, {}
	mock.player.money = 50000
	data()
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	check(B.Shown() or B.Open(), "the list opens")
	for _ = 1, 20 do
		local a = B.st and B.st.asked
		if not a then break end
		mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", a.l.i)
	end
	for _ = 1, 9 do
		if B.st.phase == "done" then break end
		B.frame.button:Click()
		local p = B.pending
		if not p then break end
		mock.fire("COMMODITY_PRICE_UPDATED", 0, p.cost)
		mock.player.money = mock.player.money - p.cost
		mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
	end
	check(has(B.frame.step:GetText(), "posta, poi dal mercante"), "the mail is said: " .. tostring(B.frame.step:GetText()))
	check(B.frame.button:GetText() == "Portami dal mercante", "and the button goes where it can: " .. tostring(B.frame.button:GetText()))
	went, clock = nil, clock + B.HOLD + 0.1
	B.Draw()
	B.frame.button:Click()
	check(went and went.k == "merchant", "to the merchant of the vials")
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	F.Stop()
end

check(#(AzerothCapitalDB.errors or {}) == 0, "no error: " .. tostring(AzerothCapitalDB.errors and AzerothCapitalDB.errors[1] and AzerothCapitalDB.errors[1].m))
check(#mock.violations == 0, "every purchase a press: " .. tostring(mock.violations[1]))
io.write(string.format("and now what: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
