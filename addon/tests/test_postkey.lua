-- Tests of the key that posts (PostKey.lua), against the simulated client,
-- with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_postkey.lua
--
--   off             until the option is on, no key is taken and none posts;
--   the space bar   taken while a sell window is in view, given back with
--                   it, in a fight and when the player has a key of their
--                   own for it;
--   one press       one post, of what the window shows; the next item is
--                   looked at before it can go;
--   the price       wrong: never; in doubt: a second press;
--   the game        its question, its button off, its answer on the way,
--                   its refusal: the key waits, or goes off.
--
-- The mock fails any restricted call made outside a key press or a click,
-- and a second one inside the same press.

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
local function has(s, part) return type(s) == "string" and s:find(part, 1, true) ~= nil end
local function lastFlash() return mock.onScreen[#mock.onScreen] or "" end

mock.expectErrors("blocked: ")
local clock = 1000
function GetTime() return clock end

local LESSER, HEALING, SWORD = 858, 929, 2140
mock.itemInfo[LESSER] = { "Lesser Healing Potion", 1, 15, 0, 3, 25, 0, 1, 0 }
mock.itemInfo[HEALING] = { "Healing Potion", 1, 25, 0, 12, 100, 0, 1, 0 }
mock.itemInfo[SWORD] = { "Carving Knife", 2, 15, 10, 1, 500, 2, 15, 13 }
for _, id in ipairs({ LESSER, HEALING, SWORD }) do mock.cachedItems[id] = true end
mock.commodities[LESSER], mock.commodities[HEALING] = true, true
local NAMES = { [LESSER] = "Lesser Healing Potion", [HEALING] = "Healing Potion", [SWORD] = "Carving Knife" }
C_Item.GetItemNameByID = function(id) return NAMES[id] end

local function fillBags()
	mock.containers = {
		[0] = { { itemID = LESSER, stackCount = 8 }, { itemID = HEALING, stackCount = 20 }, { itemID = SWORD, stackCount = 1 } },
		[1] = {},
	}
end
fillBags()

AzerothCapitalDB = nil
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
local A, P, G, O = ns.NativeAuction, ns.PostKey, ns.Guard, ns.Options

local ah = mock.installBlizzardFrames()
ah:Show()
mock.fire("ADDON_LOADED", "Blizzard_AuctionHouseUI")
mock.fire("AUCTION_HOUSE_SHOW")
local goods, single = ah.CommoditiesSellFrame, ah.ItemSellFrame

AzerothCapitalAppData = {
	version = 3, generated = mock.now - 600, market = ns.Scan.Market(),
	prices = { [LESSER] = { 900, 950, 300 }, [HEALING] = { 3000, 3100, 300 }, [SWORD] = { 9000, 9500, 3 } },
	shopping = {}, deals = {}, carry = {}, crafts = {}, routes = {}, notices = {},
	posts = {
		{ i = LESSER, n = 8, min = 700, normal = 900, max = 1300, name = "Lesser Healing Potion" },
		{ i = HEALING, n = 20, min = 2500, normal = 3000, max = 4500, name = "Healing Potion" },
	},
}
ns.Touch()

-- What the key bindings run, read from the addon's own Bindings.xml.
local COMMANDS = {}
do
	local f = assert(io.open("../AzerothCapital/Bindings.xml"))
	for name, body in f:read("*a"):gmatch('<Binding name="([%w_]+)"[^>]*>%s*(.-)%s*</Binding>') do COMMANDS[name] = assert(loadstring(body)) end
	f:close()
end
check(COMMANDS.AZEROTHCAPITAL_POST ~= nil and COMMANDS.AZEROTHCAPITAL_NEXT ~= nil and BINDING_NAME_AZEROTHCAPITAL_POST == "Metti in vendita (casa d'aste)", "the key has its place in the game's key bindings")

-- A key pressed by the player: a hardware event, as a click. Returns
-- whether something was bound to it, and what P.Press answered.
local did
local press = P.Press
P.Press = function() did = press() return did end
local function key(name)
	local command = mock.overrides[name]
	for c, k in pairs(mock.bindings) do if k == name and not command then command = c end end
	did = nil
	if not command then return false end
	local b = mock.widget()
	b.OnClick = COMMANDS[command]
	b:Click()
	return true, did
end
local function space() return (select(2, key("SPACE"))) end

-- The game's answers.
local function answer(id, unit, n)
	if mock.commodities[id] then
		mock.commodityResults[id] = { { itemID = id, unitPrice = unit, quantity = n or 40, numOwnerItems = 0 } }
		mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", id)
	else
		mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = id })
	end
	clock = clock + 1
end
local auction = 9000
local function confirm()
	auction = auction + 1
	mock.fire("AUCTION_HOUSE_AUCTION_CREATED", auction)
end
-- The bags lose what was posted, as the game takes it.
local function take(id)
	for slot, e in ipairs(mock.containers[0]) do
		if e.itemID == id then table.remove(mock.containers[0], slot) return end
	end
end

local function newVisit()
	local c = ns.Char()
	c.posts, c.ends = {}, {}
	ns.Auctions.sent = {}
	fillBags()
	mock.commodityResults = {}
	mock.fire("AUCTION_HOUSE_CLOSED")
	mock.fire("AUCTION_HOUSE_SHOW")
	goods.location, single.location, single.PostButton.off, goods.PostButton.off = nil, nil, nil, nil
	single:View(false)
	goods:View(true)
	ah.displayMode = "CommoditiesSell"
	A.lastSell, A.posted, A.lastPost = nil, {}, nil
	P.sent, P.asked, P.pressed = nil, nil, nil
	mock.postAsks, mock.popup = nil, nil
	mock.onScreen, mock.calls, mock.violations = {}, {}, {}
	clock = clock + 100
end

-- ----------------------------------------------------------------- off
do
	newVisit()
	check(not P.On() and not O.State("postKey") and AzerothCapitalDB.settings.postKey == nil, "off until the player turns it on")
	check(next(mock.overrides) == nil and not key("SPACE"), "the space bar is the game's")
	A.PutToSell(HEALING)
	answer(HEALING, 3000)
	mock.bindings.AZEROTHCAPITAL_POST = "F"
	local _, what = key("F")
	check(what == "off" and #mock.calls == 0 and has(lastFlash(), "Avanzate"), "a key given in the game's bindings, the option off: it posts nothing and says where to turn it on: " .. lastFlash())
	mock.bindings = {}
	check(P.Label(goods) == nil or not P.Label(goods):IsShown(), "no key's name beside the game's button")
	check(ns.Native.by["auction:postkey"].state == "attached", "attached to the game's Post buttons")
end

-- ------------------------------------------- how the player learns of it
do
	local function news() local n = 0 for _, e in ipairs(ns.db.news or {}) do if e.key == "postkey" then n = n + 1 end end return n end
	local function byHand(n)
		for _ = 1, n do
			fillBags()
			goods:SetItem({ bag = 0, slot = 2 })
			A.WritePrice(goods, { price = 3000 }, HEALING, false)
			local mouse = mock.widget()
			mouse.OnClick = function() goods.PostButton:Click() end
			mouse:Click()
			confirm()
		end
	end
	newVisit()
	byHand(3)
	newVisit()
	byHand(3)
	for _ = 1, 5 do mock.fire("AUCTION_HOUSE_SHOW_ERROR", 7) end
	check(news() == 0, "three posts with the mouse, twice, and the game's refusals, which are none: nothing said")
	byHand(1)
	check(news() == 1 and not P.On() and next(mock.overrides) == nil, "the fourth of a visit: one line in the news, nothing turned on")
	O.page = "main"
	check(ns.News.Run("postkey") ~= false and O.page == "advanced", "its click opens the options, on the page with the switch")
	newVisit()
	byHand(5)
	check(news() == 1 and AzerothCapitalDB.postKeyTold == true, "never again")
end

-- ------------------------------------------------- the space bar, held
do
	newVisit()
	O.Toggle("postKey")
	check(P.On() and AzerothCapitalDB.settings.postKey == true and mock.overrides.SPACE == "AZEROTHCAPITAL_POST", "on with the sell window in view: the space bar posts, at once")
	check(P.Label(goods) and P.Label(goods):IsShown() and P.Label(goods).text:GetText() == "Space Bar", "its name beside the game's button")
	check(has(O.Said("postKey"), "acceso"), "the option says it is on")
	goods:View(false)
	check(next(mock.overrides) == nil and not P.Label(goods):IsShown(), "another tab: the space bar is the game's again")
	single:View(true)
	check(mock.overrides.SPACE == "AZEROTHCAPITAL_POST" and P.Label(single):IsShown() and not P.Label(goods):IsShown(), "the window for single items too")
	-- A fight: given back before the game locks the bindings.
	mock.fire("PLAYER_REGEN_DISABLED")
	check(next(mock.overrides) == nil, "a fight starts: the space bar is the game's")
	local lock = InCombatLockdown
	InCombatLockdown = function() return true end
	single:View(false)
	single:View(true)
	mock.fire("UPDATE_BINDINGS")
	check(next(mock.overrides) == nil, "in the fight nothing is touched")
	InCombatLockdown = lock
	mock.fire("PLAYER_REGEN_ENABLED")
	check(mock.overrides.SPACE == "AZEROTHCAPITAL_POST", "after it, taken again")
	-- The house closed.
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(next(mock.overrides) == nil, "the auction house closed: given back")
	ah:Show()
	-- The player's own key.
	newVisit()
	check(mock.overrides.SPACE == "AZEROTHCAPITAL_POST", "a new visit: taken")
	mock.bindings.AZEROTHCAPITAL_POST = "F"
	mock.fire("UPDATE_BINDINGS")
	check(next(mock.overrides) == nil and P.Label(goods).text:GetText() == "F", "a key of the player's own: the space bar given back, that key's name shown")
	mock.bindings = {}
	mock.fire("UPDATE_BINDINGS")
	check(mock.overrides.SPACE == "AZEROTHCAPITAL_POST", "taken away: the space bar again")
	-- Turned off in the options.
	O.Toggle("postKey")
	check(next(mock.overrides) == nil and AzerothCapitalDB.settings.postKey == nil and not P.Label(goods):IsShown(), "turned off: given back at once")
	O.Toggle("postKey")
end

-- ------------------------------------------------ one press, one post
do
	newVisit()
	check(space() == "put" and goods.location and #mock.calls == 0, "the window empty: the first press puts the best thing to sell in it, and posts nothing")
	local first = A.lastSell
	check(first == HEALING and goods.qty == 20, "the Healing potions, the plan's 20")
	-- Pressed again at once: the prices are still on their way.
	check(space() == "look" and #mock.calls == 0 and has(lastFlash(), "leggo i prezzi"), "at once again: not before the prices of right now are in")
	clock = clock + 1
	check(space() == "look" and #mock.calls == 0, "a second later, still none: it waits for them")
	mock.commodityResults[HEALING] = { { itemID = HEALING, unitPrice = 2900, quantity = 40, numOwnerItems = 0 } }
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", HEALING)
	check(goods.PriceInput.amount == 2900 or goods.PriceInput.amount == 2899, "the price follows them: " .. goods.PriceInput.amount)
	check(space() == "look" and #mock.calls == 0, "the price just changed: time to see it")
	clock = clock + 0.7
	local price = goods.PriceInput.amount
	check(space() == "posted" and #mock.calls == 1 and mock.calls[1][1] == "PostCommodity" and mock.calls[1][4] == 20 and mock.calls[1][5] == price, "then one press posts what the window shows: 20 at " .. price)
	check(#mock.violations == 0, "inside the player's key press: " .. table.concat(mock.violations, ", "))
	-- Pressed again before the game answers.
	check(space() == "sent" and #mock.calls == 1, "the game has not answered yet: nothing more")
	take(HEALING)
	confirm()
	check(goods.location and select(2, A.SellView()) == LESSER, "confirmed: the next item goes in by itself")
	check(space() == "look" and #mock.calls == 1, "a press too many does not post it unseen")
	answer(LESSER, 900)
	check(space() == "posted" and #mock.calls == 2 and mock.calls[2][4] == 8, "seen: the next press posts it")
	take(LESSER)
	confirm()
	check(space() == "idle" and #mock.calls == 2 and has(lastFlash(), "Niente da vendere"), "nothing left: said: " .. lastFlash())
	check(#mock.violations == 0, "two presses, two posts")

	-- No answer to the search: not for ever.
	newVisit()
	space()
	clock = clock + P.ANSWER + 0.1
	check(space() == "posted" and #mock.calls == 1, "no answer to the search within seconds: the price of the last scan or of the app, checked, is posted")
	-- No answer to the post: neither.
	clock = clock + P.SENT + 0.1
	take(HEALING)
	check(space() == "put", "no answer to the post within seconds: the key goes on")

	-- An item the player put in, on the other window.
	newVisit()
	goods:View(false)
	single:View(true)
	ah:SetPostItem({ bag = 0, slot = 3 })
	A.WritePrice(single, { price = 8999 }, SWORD, false)
	answer(SWORD)
	local unit = single.PriceInput.amount
	check(space() == "posted" and mock.calls[1][1] == "PostItem" and unit >= 8999 and mock.calls[1][6] == unit, "the player's own pick, a single item: posted too, at its buyout")
	check(#mock.violations == 0 and #mock.calls == 1, "once")

	-- A key of the player's own works from the buy pages as well.
	newVisit()
	goods:View(false)
	ah.displayMode = "Buy"
	mock.bindings.AZEROTHCAPITAL_POST = "F"
	check(select(2, key("F")) == "put" and select(2, A.SellView()) == HEALING and #mock.calls == 0, "from the buy pages: the best thing to sell goes in the sell window, nothing posted")
	mock.bindings = {}
end

-- --------------------------------------------------------- the price
do
	-- Under what a merchant pays: never.
	newVisit()
	A.PutToSell(HEALING)
	answer(HEALING, 3000)
	goods.PriceInput.amount = 20
	check(space() == "wrong" and space() == "wrong" and #mock.calls == 0 and has(lastFlash(), "Il prezzo non va"), "less than the merchant pays: not with the key, however often: " .. lastFlash())
	-- A doubt: a second press, not the same one.
	goods.PriceInput.amount = 9000
	check(space() == "asked" and #mock.calls == 0 and has(lastFlash(), "premi di nuovo"), "three times the cheapest: it asks: " .. lastFlash())
	check(space() == "asked" and #mock.calls == 0, "the same press twice is one")
	clock = clock + 1
	goods.PriceInput.amount = 9100
	check(space() == "asked" and #mock.calls == 0, "the price changed after: asked again")
	clock = clock + 20
	check(space() == "asked" and #mock.calls == 0, "too late to be an answer: asked again")
	clock = clock + 1
	check(space() == "posted" and #mock.calls == 1 and mock.calls[1][5] == 9100, "the second press posts it")
	-- The price check off.
	newVisit()
	AzerothCapitalDB.settings.guard = false
	A.PutToSell(HEALING)
	answer(HEALING, 3000)
	check(space() == "unchecked" and #mock.calls == 0 and has(lastFlash(), "Prezzo giusto"), "no price check: the key does not post: " .. lastFlash())
	AzerothCapitalDB.settings.guard = nil
	-- Writing in the game's windows off.
	newVisit()
	A.PutToSell(HEALING)
	answer(HEALING, 3000)
	AzerothCapitalDB.settings.writeBoxes = false
	check(space() == "off" and #mock.calls == 0, "writing in the game's windows off: neither")
	AzerothCapitalDB.settings.writeBoxes = nil
end

-- ---------------------------------------------------------- the game
do
	-- Its question stays the player's.
	newVisit()
	A.PutToSell(HEALING)
	answer(HEALING, 3000)
	mock.postAsks = true
	check(space() == "posted" and #mock.calls == 1 and mock.popup ~= nil, "the game asks about the price")
	clock = clock + 1
	check(space() == "question" and #mock.calls == 1 and has(lastFlash(), "rispondi nella sua finestra"), "the key does not answer for the player: " .. lastFlash())
	-- «Cancel»: the item is still there, and the key works again.
	mock.popup, mock.postAsks = nil, nil
	check(space() == "posted" and #mock.calls == 2, "refused by the player: the next press posts anew")
	-- The game will not have it at all: no post is waited for, and the key
	-- leaves its window to the player.
	newVisit()
	A.PutToSell(HEALING)
	answer(HEALING, 3000)
	mock.postAsks = "error"
	space()
	check(mock.popup == "AUCTION_HOUSE_POST_ERROR" and #ns.Auctions.sent == 0 and A.PlanQuantity(HEALING) == 20, "a post the game will not have: still all to sell: " .. #ns.Auctions.sent)
	clock = clock + 1
	check(space() == "question" and #mock.calls == 1, "its window is the player's to close")
	mock.popup, mock.postAsks = nil, nil
	-- Its button off: why, in the game's words.
	newVisit()
	A.PutToSell(HEALING)
	answer(HEALING, 3000)
	goods.PostButton.off, goods.PostButton.tooltip = true, "Not enough money for the deposit"
	check(space() == "disabled" and #mock.calls == 0 and lastFlash() == "Not enough money for the deposit", "the game's button off: its own reason: " .. lastFlash())
	-- Several going up.
	newVisit()
	A.PutToSell(HEALING)
	answer(HEALING, 3000)
	AuctionHouseMultisellProgressFrame = mock.widget()
	check(space() == "busy" and #mock.calls == 0, "the game still posting several: wait")
	AuctionHouseMultisellProgressFrame = nil
	-- Auctionator's tab.
	newVisit()
	mock.bindings.AZEROTHCAPITAL_POST = "F"
	AuctionatorSellingFrame = mock.widget()
	AuctionatorSellingFrame.IsVisible = function() return true end
	check(select(2, key("F")) == "tab" and #mock.calls == 0, "on Auctionator's tab: its own keys")
	AuctionatorSellingFrame = nil
	-- Away from the auction house.
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(select(2, key("F")) == "closed" and #mock.calls == 0, "away from the auction house: said")
	ah:Show()
	mock.bindings = {}
	-- The game refuses the press: the key goes off, the prices go on.
	newVisit()
	A.PutToSell(HEALING)
	answer(HEALING, 3000)
	check(space() == "posted", "a press")
	mock.fire("ADDON_ACTION_FORBIDDEN", "AzerothCapital", "PostCommodity()")
	check(not P.On() and next(mock.overrides) == nil and ns.WriteBoxes(), "blocked by the game: the key goes off, the prices are still written")
	local news = ns.db.news and ns.db.news[#ns.db.news]
	check(news and has(news.text, "il tasto che mette in vendita"), "and the news say so: " .. tostring(news and news.text))
	-- A block that is not the key's: as before.
	P.Set(true)
	clock = clock + 60
	mock.fire("ADDON_ACTION_FORBIDDEN", "AzerothCapital", "Other()")
	check(P.On() and not ns.WriteBoxes(), "a block long after a press is not the key's")
	AzerothCapitalDB.settings.writeBoxes = nil
end

check(#(AzerothCapitalDB.errors or {}) == 2, "no errors but the two blocks: " .. tostring(#(AzerothCapitalDB.errors or {})))
for _, e in ipairs(AzerothCapitalDB.errors or {}) do if not has(e.m, "blocked:") then io.stderr:write("  " .. tostring(e.m) .. "\n") end end

print(string.format("post key: %d passed, %d failed", passed, failures))
os.exit(failures == 0 and 0 or 1)
