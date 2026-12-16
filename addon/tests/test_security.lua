-- Regression tests of the addon's security review (December 2026): each
-- case is a way the addon could spend gold or items the player did not mean
-- to, or show text another player wrote as if it were the game's. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_security.lua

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

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
-- This file tests the optional panels: the panels are turned on (they are off by default).
AzerothCapitalDB.settings.panels = true
mock.fire("PLAYER_LOGIN")
local Q, UI, C, L = ns.Queue, ns.AuctionUI, ns.CraftQueue, ns.Leveling
AzerothCapitalDB.settings.autoScan = false

local function calls(name)
	local n = 0
	for _, c in ipairs(mock.calls) do if c[1] == name then n = n + 1 end end
	return n
end

AzerothCapitalAppData = {
	version = 2, generated = mock.now - 3600, market = "eu/normal/alliance",
	prices = { [2447] = { 95, 100, 2500 } },
	shopping = { { i = 2447, n = 30, cost = 3000, max = 110, vendor = false, name = "Peacebloom" } },
	deals = {}, crafts = {}, notices = {},
	posts = { { i = 765, n = 7, min = 40, normal = 60, max = 90, name = "Silverleaf" } },
	routes = { { zone = "|cffff2020|Hitem:19019|h[Thunderfury]|h|r |TInterface\\Icons\\INV_Misc_QuestionMark:400|t", map = 1429, points = { { 41, 65, "Peacebloom" } } } },
}

-- -------------------------- a post confirmation is for the post it was made for
mock.fire("AUCTION_HOUSE_SHOW")
local f = UI.frame
f.tabs.post:Click()
f.primary:Click()
mock.commodityResults[765] = { { itemID = 765, unitPrice = 55, quantity = 10, numOwnerItems = 0 } }
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 765)
UI.Refresh()
f.primary:Click()
local post = mock.lastCall()
check(post[1] == "PostCommodity", "the panel posts")
-- The server refuses it; the bags change; a warning about something else.
mock.fire("AUCTION_HOUSE_SHOW_ERROR")
local silverleaf = mock.containers[post[2].bag][post[2].slot]
mock.containers[post[2].bag][post[2].slot] = { itemID = 12360, stackCount = 20 }
mock.fire("AUCTION_HOUSE_POST_WARNING")
UI.Refresh()
check(Q.NextStep() ~= "confirm-post", "a refused post is not confirmed by a later warning: " .. tostring(Q.NextStep()))
local before = calls("ConfirmPostCommodity")
AzerothCapitalNextButton.OnClick(AzerothCapitalNextButton, "LeftButton", true)
check(calls("ConfirmPostCommodity") == before, "nothing is confirmed")
-- A warning for the panel's own post, then the slot changes before the
-- click: refused too.
mock.containers[post[2].bag][post[2].slot] = silverleaf
UI.SetMode("post")
f.primary:Click()
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 765)
UI.Refresh()
f.primary:Click()
local again = mock.lastCall()
check(again ~= post and again[1] == "PostCommodity", "posted again")
mock.fire("AUCTION_HOUSE_POST_WARNING")
check(Q.NextStep() == "confirm-post", "the game's warning on the panel's own post asks for a confirm")
mock.containers[again[2].bag][again[2].slot] = { itemID = 12360, stackCount = 20 }
check(Q.ConfirmPost() == false and calls("ConfirmPostCommodity") == before, "but not once the slot holds another item")
mock.fire("AUCTION_HOUSE_CLOSED")

-- ---------------------------------------- route names into chat are plain text
mock.printed = {}
ns.Command("route list")
local shown = table.concat(mock.printed, "\n")
local live = shown:gsub("^|cff%x+Azeroth Capital|r: ", ""):gsub("||", "")
check(not live:find("|H", 1, true) and not live:find("|T", 1, true) and not live:find("|cff", 1, true) or false, "a route's zone shows no link, texture or colour (an escaped || shows a plain bar): " .. shown)

-- -------------------------------------------- one key press is one step
AzerothCapitalAppData.generated = mock.now - 20 * 3600
mock.merchant[1].stackCount = 1
AzerothCapitalAppData.shopping[2] = { i = 3371, n = 40, cost = 800, max = 21, vendor = true, name = "Empty Vial" }
mock.bought = {}
mock.fire("MERCHANT_SHOW")
local btn = AzerothCapitalNextButton
btn.OnClick(btn, "LeftButton", true)
btn.OnClick(btn, "LeftButton", false)
check(#mock.bought <= 1, "key down and key up of one press do one step: " .. #mock.bought)
mock.fire("MERCHANT_CLOSED")

-- -------------------- a bid answered late is counted on its line, never bought twice
AzerothCapitalAppData = {
	version = 2, generated = mock.now - 3600, basis = mock.now - 3700, market = "eu/normal/alliance", prices = {},
	shopping = { { i = 4368, n = 2, cost = 2000, max = 1000, vendor = false, name = "Flying Tiger Goggles" } },
	deals = {}, crafts = {}, notices = {}, posts = {}, routes = {},
}
mock.calls = {}
mock.fire("AUCTION_HOUSE_SHOW")
UI.SetMode("buy")
mock.itemResults[4368] = {
	{ auctionID = 1, buyoutAmount = 900, quantity = 1 }, { auctionID = 2, buyoutAmount = 950, quantity = 1 }, { auctionID = 3, buyoutAmount = 990, quantity = 1 },
}
f.primary:Click() mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 4368 }) UI.Refresh()
f.primary:Click()                                        -- bid on auction 1
mock.fire("AUCTION_HOUSE_SHOW_ERROR")                    -- an error that is not that bid's
UI.Refresh()
table.remove(mock.itemResults[4368], 1)
f.primary:Click() mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 4368 }) UI.Refresh()
f.primary:Click()                                        -- bid on auction 2
mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 1)         -- auction 1 went through after all
UI.Refresh()
mock.fire("AUCTION_HOUSE_PURCHASE_COMPLETED", 2)
UI.Refresh()
f.primary:Click()
check(calls("PlaceBid") == 2, "two wanted, two bids: " .. calls("PlaceBid"))
check(Q.BoughtSince(0)[4368] == 2, "both counted: " .. tostring(Q.BoughtSince(0)[4368]))
mock.fire("AUCTION_HOUSE_CLOSED")

-- ------------------- the path's shopping sent again does not buy the same twice
mock.now = mock.now + 1000 -- the purchases above are older than this export
local counts = { [2447] = 3, [765] = 10, [3371] = 65 }
C_Item.GetItemCount = function(id) return counts[id] or 0 end
local guid = UnitGUID("player")
local path = {
	name = "Alchemy", from = 60, to = 110, target = 300, at = mock.now - 3600, stop = "", notes = {},
	steps = {
		{ k = "c", id = 2330, n = "Minor Healing Potion", a = 60, b = 75, y = 55, g = 95, x = 22, c = 2200, r = 0, v = 400, l = "known", ls = 0, li = 0, p = 118,
			m = { { 2447, 22, 3, 19, 0, 1900, "auction", 0, "Peacebloom" } }, t = {} },
	},
	buy = { { 2447, 19, 0, 1900, false, "Peacebloom" } },
}
AzerothCapitalAppData = { generated = mock.now - 600, basis = mock.now - 700, market = ns.Scan.Market(), prices = {}, deals = {},
	chars = { [guid] = { shopping = {}, posts = {}, crafts = {}, leveling = { alchemy = path } } } }
ns.db.settings.levelSure = 0
C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alchemy", skillLevel = 60, maxSkillLevel = 75 } end
mock.fire("TRADE_SKILL_SHOW")
C.SetView("level")
local cp = C.frame
cp.shop:Click()
mock.fire("AUCTION_HOUSE_SHOW")
UI.SetMode("buy")
local function entry(id) for k, e in ipairs(Q.entries) do if e.i == id then return e, k end end end
local e, k = entry(2447)
check(e and e.need == 19, "the path's materials on the Buy tab")
Q.index = k
mock.commodityResults[2447] = { { unitPrice = 100, quantity = 500, numOwnerItems = 0 } }
f.primary:Click()
mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
UI.Refresh() f.primary:Click()
mock.fire("COMMODITY_PRICE_UPDATED", 100, e.need * 100)
UI.Refresh() f.primary:Click()
mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
mock.fire("AUCTION_HOUSE_CLOSED")
mock.now = mock.now + 120
cp.shop:Click() -- clear
cp.shop:Click() -- send again
mock.fire("AUCTION_HOUSE_SHOW")
UI.SetMode("buy")
local resent = entry(2447)
check(not resent or resent.need == 0, "sent again after buying them, the materials are not asked for again: " .. tostring(resent and resent.need))
mock.fire("AUCTION_HOUSE_CLOSED")

-- An action the game kept for its own interface and refused to the addon
-- (a Hearthstone used from the bags, say): recorded with what was open,
-- said once in the news, so that a report names what to fix.
do
	AzerothCapitalDB.errors = {}
	mock.fire("ADDON_ACTION_BLOCKED", "SomeOtherAddon", "UseContainerItem()")
	check(#AzerothCapitalDB.errors == 0, "another addon's blocked action: not ours")
	mock.fire("ADDON_ACTION_FORBIDDEN", "AzerothCapital", "UseContainerItem()")
	local e = AzerothCapitalDB.errors[1]
	check(e and e.m:find("blocked: UseContainerItem()", 1, true) ~= nil, "ours: kept with the errors: " .. tostring(e and e.m))
	local item = ns.News and ns.News.Items(1)[1]
	check(item and item.kind == "alert" and item.text:find("UseContainerItem", 1, true) ~= nil and item.text:find("/ac feedback", 1, true) ~= nil,
		"and said in the news, with how to tell us: " .. tostring(item and item.text))
	-- It fails closed: with the auction house open, the addon stops writing
	-- in the game's windows; an errand at work stops and runs by itself no
	-- more; both said, with where to turn them back on.
	AzerothCapitalDB.settings.writeBoxes = nil
	check(ns.WriteBoxes(), "writing in the game's windows: on by default")
	ns.Errands.bankRunning = true
	ns.Blocked("AzerothCapital", "SetAmount()", { "auction", "bank errand" })
	check(not ns.WriteBoxes() and AzerothCapitalDB.settings.writeBoxes == false, "blocked with the auction house open: writing off")
	check(not ns.Errands.bankRunning and AzerothCapitalDB.auto.bank and AzerothCapitalDB.auto.bank.off, "the bank errand stopped and off by itself")
	local said = ns.News.Items(1)[1]
	check(said and said.text:find("Opzioni › Avanzate", 1, true) and said.text:find("scrittura nelle finestre del gioco", 1, true) and said.text:find("prelievo dalla banca", 1, true),
		"the news says what it turned off and where: " .. tostring(said and said.text))
	local off
	for _, e in ipairs(ns.News.Items(5)) do if e.key == "errand-off:bank" then off = e end end
	check(off ~= nil, "the errand's own turning off is said too, once")
	-- /ac feedback after a block: how to get the game's own record of it.
	check(ns.WasBlocked(), "a block of this version is known")
	ns.ShowFeedback()
	local hint = AzerothCapitalCopyBox and AzerothCapitalCopyBox.hint and AzerothCapitalCopyBox.hint:GetText() or ""
	check(hint:find("taintLog 2", 1, true) ~= nil and hint:find("taint.log", 1, true) ~= nil, "the feedback box says how to record the cause: " .. hint)
	AzerothCapitalDB.settings.writeBoxes = nil
	AzerothCapitalDB.auto.bank = nil
	AzerothCapitalDB.errors = {}
end

check(#mock.violations == 0, "restricted calls only in clicks, one per click: " .. table.concat(mock.violations, "; "))
io.write(string.format("security tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
