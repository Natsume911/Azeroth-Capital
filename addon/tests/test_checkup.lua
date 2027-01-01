-- Tests of the full check in the game (Checkup.lua, /ac check): every page
-- is opened and looked at, what it moved is put back, nothing of the
-- player's is bought, posted, crafted or sent, what is broken is found,
-- one part that breaks does not stop the others, and no name goes in the
-- text. With Lua 5.1:
--
--   cd addon/tests && lua5.1 test_checkup.lua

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
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")
local db = AzerothCapitalDB
db.settings.autoScan = false
local K, T, L = ns.Checkup, ns.Terminal, ns.Trail
if AuctionHouseFrame then AuctionHouseFrame:Hide() end

local function item(id, name, vendor)
	mock.itemInfo[id] = { name, 2, 20, 0, 20, vendor, 7, 0, 0 }
	mock.cachedItems[id] = true
end
item(91001, "Plain Herb", 10)
item(91002, "Plain Flask", 20)
item(91003, "Plain Ore", 5)
local c = ns.Char()
c.professions = { { name = "Alchemy", rank = 300, max = 300 } }
c.recipes = { [17635] = true }
db.schematics = { [17635] = { out = 91002, name = "Plain Flask", prof = "Alchemy", min = 1, max = 1, r = { { 91001, 2 } } } }
c.purse = { [20000] = { i = { sale = 50000 }, o = { buy = 20000 }, n = 2 } }
local BAG = { { 91003, 40 }, { 91001, 20 } }
C_Container.GetContainerNumSlots = function(b) return b == 0 and #BAG or 0 end
C_Container.GetContainerItemInfo = function(b, s)
	local x = b == 0 and BAG[s]
	return x and { itemID = x[1], stackCount = x[2], hyperlink = "|Hitem:" .. x[1] .. "|h[x]|h", isBound = false } or nil
end
local function scan(items)
	db.scan = { at = mock.now - 60, market = ns.Scan.Market(), listings = 100, names = { "Varek Stone", "Mirella Thorn", }, items = items }
	mock.now = mock.now + 30
	ns.Touch()
	ns.Moved()
end
local GOOD = {
	[91001] = { 500, 400, 30, 520, { 500, 100, 520, 300 } }, [91002] = { 9000, 60, 20, 9100, { 9000, 60 } }, [91003] = { 300, 500, 40, 310, { 300, 500 } },
}
scan(GOOD)

-- What the game would be asked to do with the player's goods or words.
local asked = {}
local function watch(t, name)
	local real = t[name]
	t[name] = function(...)
		asked[#asked + 1] = name
		if real then return real(...) end
	end
end
for _, name in ipairs({ "PostItem", "PostCommodity", "PlaceBid", "CancelAuction", "StartCommoditiesPurchase", "ConfirmCommoditiesPurchase", "SendSearchQuery", "ReplicateItems", }) do watch(C_AuctionHouse, name) end
for _, name in ipairs({ "CraftRecipe", "OpenTradeSkill", "OpenRecipe", }) do watch(C_TradeSkillUI, name) end
for _, name in ipairs({ "SendChatMessage", "InviteUnit", "InitiateTrade", "SendMail", "TakeInboxItem", "TakeInboxMoney", "ChatFrame_OpenChat", "BuyMerchantItem", "ReloadUI", }) do watch(_G, name) end

local function report() return table.concat(K.Report(), "\n") end
local function problems()
	local out = {}
	-- (The simulated game lacks some of the real one's windows.)
	for _, text in ipairs(db.check and db.check.look or {}) do if not text:find("^In game:") and not text:find("^World catalogue") then out[#out + 1] = text end end
	return table.concat(out, "\n")
end
local function copy(t)
	if type(t) ~= "table" then return t end
	local o = {}
	for k, v in pairs(t) do o[k] = copy(v) end
	return o
end
local function same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return a == b end
	for k, v in pairs(a) do if not same(v, b[k]) then return false, k end end
	for k in pairs(b) do if a[k] == nil then return false, k end end
	return true
end

-- -------------------------------------------- before the first one
do
	check(report():find("type /ac check", 1, true), "before the first: how to make one")
	mock.combat = true
	local real = InCombatLockdown
	InCombatLockdown = function() return true end
	local ok, why = K.Start()
	InCombatLockdown = real
	mock.combat = nil
	check(ok == false and why == "combat", "in a fight: not started: " .. tostring(why))
end

-- ------------------------------------------- the whole of it, all fine
do
	T.ShowTab("sell")
	T.SetFilter("craft")
	ns.Browse.pages.recipes.View("learn")
	local settings, filter, tab = copy(db.settings), T.filter, T.tab
	local mode, query = ns.Browse.pages.recipes.mode, ns.Browse.pages.recipes.query
	local ok, why = K.Start()
	check(ok == true, "started: " .. tostring(why))
	check(not K.running and db.check ~= nil, "it ends")
	local text = report()
	check(problems() == "", "nothing to look at: " .. problems())
	check(text:find(db.check.n .. " things to look at, below.", 1, true), "how many, at its top")
	local n = db.check.n
	db.check.n = 0
	check(report():find("All fine: no error found.", 1, true), "or that there is none")
	db.check.n = n
	local d = same(settings, db.settings)
	check(d, "the settings as they were")
	check(T.filter == filter and T.tab == tab and T.frame:IsShown(), "the window as it was: " .. tostring(T.filter) .. " " .. tostring(T.tab))
	check(ns.Browse.pages.recipes.mode == mode and ns.Browse.pages.recipes.query == query, "the lists as they were")
	check(#asked == 0, "the game is asked nothing: " .. table.concat(asked, ", "))
	for _, head in ipairs({ "client", "files and functions", "last steps before the check", "pages", "tooltips", "sums", "what the addon touches", "errors", "cost", "windows of the game", }) do
		check(text:find("== " .. head, 1, true), "a part on " .. head)
	end
	-- Every view of the terminal, and the lists of those with lists.
	for _, g in ipairs(T.GROUPS) do for _, id in ipairs(g.views) do if T.TabShown(id) then check(text:find("\n" .. id .. ": ", 1, true), "the page " .. id) end end end
	for _, id in ipairs({ "recipes", "quests", "favor", "gold", }) do
		for _, view in ipairs(ns.Browse.pages[id].VIEWS) do check(text:find("\n" .. id .. "/" .. view .. ": ", 1, true), "the list " .. id .. "/" .. view) end
	end
	check(text:find("market/item 91003", 1, true), "the market on goods of the bags")
	check(text:find("the scan: 3 looked at, 0 wrong", 1, true), "the scan's rules")
	check(text:find("what to sell: %d+ looked at, 0 wrong"), "what to sell")
	check(text:find("the record of the gold: 2 looked at, 0 wrong", 1, true), "the gold")
	check(not text:find("Liraen", 1, true) and not text:find("Ashwood", 1, true), "no name of the player's")
	check(text:find("Not opened with this version yet: auction house, profession, bank, merchant, mail, trainer, trade window", 1, true), "what was never opened")
	check(_G.AzerothCapitalSelftestWindow:IsShown(), "the text opens by itself")
	for _, l in ipairs(db.check.l) do if #l > K.WIDE + 3 then check(false, "a line too long: " .. l) end end
end

-- ------------------------------------------------ closed: closed again
do
	T.frame:Hide()
	K.Start()
	check(not T.frame:IsShown(), "a window that was closed is closed again")
	local seen = L.Visits()
	mock.fire("MERCHANT_SHOW")
	mock.fire("MERCHANT_CLOSED")
	check(seen.merchant == 1 and not report():find("bank, merchant", 1, true), "a window opened is no more among those to open")
end

-- ------------------------------------------------- what is broken is found
do
	local real = T.Recipes
	-- A page that errors.
	local L0 = ns.Browse.pages.quests.Lines
	local V = T.TabShown
	local U = ns.Browse.pages.favor
	local view = U.View
	U.View = function(m)
		view(m)
		if m == "writs" then error("Interface\\AddOns\\AzerothCapital\\FavorUI.lua:7: boom for Liraen") end
	end
	mock.expectErrors("boom")
	K.Start()
	U.View = view
	local bad = problems()
	check(bad:find("favor/writs: 1 errors", 1, true), "a page that errors: " .. bad)
	check(bad:find("FavorUI.lua:7: boom for <name>", 1, true), "its error, without the name")
	check(report():find("check: favor/writs", 1, true), "the steps before it")
	check(report():find("\nquests: ", 1, true) and report():find("== sums", 1, true), "the rest goes on")
	db.errors, db.errorCount = {}, nil
	check(real == T.Recipes and L0 == ns.Browse.pages.quests.Lines and V == T.TabShown, "as it was")
end

-- A text that holds what it must not.
do
	for _, x in ipairs({ { "profit nan", "no number" }, { "-inf a day", "no number" }, { "1.#IND", "no number" }, { "price nil", "nil" }, { "%d crafts", "a blank not filled" },
		{ "up to %s", "a blank not filled" }, { "table: 0x55", "a table" }, { "|cff12zz", "a code of the game's" } }) do
		check(K.Broken(x[1]) == x[2], "«" .. x[1] .. "»: " .. tostring(K.Broken(x[1])))
	end
	for _, x in ipairs({ "Potion de soins inférieure", "+15% profit", "100%", "Infernal Bolt", "Nile water", "|cffff0000red|r |Ticon:0|t 3g", "Banane", "12 % de bénéfice", "20% down" }) do
		check(K.Broken(x) == nil, "fine: «" .. x .. "»: " .. tostring(K.Broken(x)))
	end
	local frame, f = CreateFrame("Frame"), nil
	local function text(s, l, t, w, h)
		f = frame:CreateFontString()
		f:SetText(s)
		f.GetLeft, f.GetTop, f.GetWidth, f.GetHeight = function() return l end, function() return t end, function() return w end, function() return h end
		f.GetStringWidth, f.GetStringHeight = function() return #s * 5 end, function() return 10 end
		f.GetJustifyH = function() return "LEFT" end
		return f
	end
	frame.GetLeft, frame.GetRight, frame.GetTop, frame.GetBottom = function() return 0 end, function() return 200 end, function() return 100 end, function() return 0 end
	text("fine", 10, 90, 100, 10)
	text("over the next one", 10, 70, 100, 10)
	text("here", 60, 70, 50, 10)
	text("out of it all", 180, 50, 100, 10)
	text("price nan", 10, 30, 100, 10)
	text("long one", 10, 12, 20, 10).IsTruncated = function() return true end
	text("hidden nan", 10, 12, 20, 10).shown = false
	local kinds = {}
	local n = K.Examine(frame, kinds)
	check(n == 6, "the texts shown: " .. n)
	check(kinds["over another"] and kinds["over another"].n == 1, "one over another")
	check(kinds["out of the window"] and kinds["out of the window"].n == 1, "one out of the window")
	check(kinds["no number"] and kinds["no number"].n == 1, "one that is no number")
	check(kinds.cut and kinds.cut.n == 1, "one cut")
	kinds = {}
	K.Examine(frame, kinds, true)
	check(kinds["no number"].n == 1 and #kinds["no number"] == 0, "of a page with other players: no word of it")
end

-- Sums that do not add up.
do
	scan({ [91001] = { 500, 400, 30, 520, { 490, 100, 480, 300 } }, [91002] = { 0, 60, 70, 9100 } })
	c.purse[20001] = { i = { sale = -5 }, o = { buy = 1.5 }, n = 1 }
	db.points = { a = 0 / 0 }
	K.Start()
	local bad = problems()
	check(bad:find("the scan: item 91001: cheapest 500, first level 490", 1, true), "the first level is the cheapest: " .. bad)
	check(bad:find("the scan: item 91001: levels out of order", 1, true), "levels in order")
	check(bad:find("the scan: item 91002: cheapest 0", 1, true) and bad:find("60 units in 70 auctions", 1, true), "a scan line that cannot be")
	check(bad:find("the record of the gold: day 20001, i.sale: -5", 1, true) and bad:find("o.buy: 1.5", 1, true), "amounts of gold that cannot be")
	check(bad:find("the saved data: points.a is no number", 1, true), "a number that is none")
	check(report():find("things to look at, below.", 1, true), "how many, at the top")
	c.purse[20001], db.points = nil, nil
	scan(GOOD)
	-- What is offered for sale is more than there is.
	local real = T.LocalStock
	T.LocalStock = function() return { { i = 91003, n = 41, unit = 300, value = 12000, name = "x" } } end
	K.Start()
	T.LocalStock = real
	check(problems():find("what to sell: item 91003: 41 to sell, 40 in the bags", 1, true), "more to sell than there is: " .. problems())
end

-- ------------------------------------------ it makes way for the game
do
	local real = ns.Items.AuctionOpen
	ns.Items.AuctionOpen = function() return true end
	local ok, why = K.Start()
	ns.Items.AuctionOpen = real
	check(ok == false and why == "auction", "at the auction house: not started")
	-- A frame at a time: it stops at a fight, and goes on after it.
	local queue = {}
	local after = C_Timer.After
	C_Timer.After = function(s, fn) queue[#queue + 1] = { s, fn } end
	local function frames(n) for _ = 1, n do local x = table.remove(queue, 1) if not x then return end x[2]() end end
	K.Start()
	check(K.running and select(2, K.Start()) == "running", "one at a time")
	frames(40)
	local real2 = InCombatLockdown
	InCombatLockdown = function() return true end
	local steps = #L.Last(80)
	queue = { queue[#queue] }
	frames(3)
	check(K.running and #queue == 1 and queue[1][1] >= 1 and steps == #L.Last(80), "a fight: it waits, a second at a time")
	InCombatLockdown = real2
	for _ = 1, 20000 do if not K.running then break end frames(1) end
	C_Timer.After = after
	check(not K.running and problems() == "", "after it, it ends: " .. problems())
end

-- The window closed meanwhile: what was put back, and it is told.
do
	T.ShowTab("today")
	local U = ns.Browse.pages.quests
	local view = U.View
	U.View = function(m) view(m) T.frame:Hide() end
	local settings = copy(db.settings)
	K.Start()
	U.View = view
	check(problems():find("the pages were not all seen", 1, true), "closed meanwhile: told")
	check(T.tab == "today" and same(settings, db.settings), "and put back")
end

-- Other players' names, met in the market or the chat, are not told.
do
	local kinds = {}
	T.ShowTab("today")
	local pages = ns.Browse.pages.recipes
	local lines = pages.Lines
	check(lines ~= nil, "a list")
	K.Start()
	check(not report():find("Varek", 1, true) and not report():find("Mirella", 1, true), "no seller's name")
	check(#kinds == 0, "nothing here")
end

-- The command, the button in the self-test's window, the old one gone.
do
	db.check = nil
	ns.Command("check")
	check(db.check ~= nil, "/ac check")
	db.check = nil
	ns.Command("controllo")
	check(db.check ~= nil, "/ac controllo")
	db.check = nil
	ns.SelftestWindow()
	local w = _G.AzerothCapitalSelftestWindow
	check(w.full:IsShown() and w.clear:IsShown(), "the self-test's window has both")
	w.full:Click()
	check(db.check ~= nil and not w.clear:IsShown(), "its button runs the full one")
	local at = db.check.at
	mock.now = mock.now + 60
	w.again:Click()
	check(db.check.at > at, "again, the same one")
	db.check.at = mock.now - 40 * 86400
	mock.fire("PLAYER_LOGIN")
	check(db.check == nil, "one of a month ago is dropped")
end
check(#asked == 0, "the game was asked nothing, all along: " .. table.concat(asked, ", "))

mock.recorded = {}
io.write(string.format("checkup tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
