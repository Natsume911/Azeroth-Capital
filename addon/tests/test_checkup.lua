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

-- A check whose frames are played one at a time: `meanwhile` runs once it
-- has made `after` stops.
local function played(after, meanwhile)
	local queue, real = {}, C_Timer.After
	C_Timer.After = function(_, fn) queue[#queue + 1] = fn end
	K.Start()
	local done
	for _ = 1, 60000 do
		if not K.running then break end
		if not done and K.was and K.stops >= after then
			done = true
			meanwhile()
		end
		local fn = table.remove(queue, 1)
		if fn then fn() end
	end
	C_Timer.After = real
	check(done and not K.running, "played to its end")
end

-- What the player does while it runs stays done, and what the addon turned
-- off by itself stays off.
do
	T.ShowTab("today")
	db.settings.scanRemind, db.settings.writeBoxes = nil, nil
	played(5, function() db.settings.scanRemind, db.settings.writeBoxes = false, false end)
	check(db.settings.scanRemind == false and db.settings.writeBoxes == false, "a setting changed meanwhile is the player's")
	check(report():find("settings changed meanwhile, left as they are: scanRemind, writeBoxes", 1, true), "and it is told")
	check(problems() == "", "nothing wrong in it: " .. problems())
	db.settings.scanRemind, db.settings.writeBoxes = nil, nil
	-- Folded to its bar: folded again, where it was.
	T.SetMini(true)
	db.settings.terminalPos = { "CENTER", "CENTER", 7, 9 }
	K.Start()
	check(T.IsMini() and same(db.settings.terminalPos, { "CENTER", "CENTER", 7, 9 }), "a folded window is folded again")
	-- (Left half way: its settings are saved as they were.)
	played(5, function()
		check(not T.IsMini(), "open while it runs")
		mock.fire("PLAYER_LOGOUT")
		check(T.IsMini() and same(db.settings.terminalPos, { "CENTER", "CENTER", 7, 9 }), "the game left half way: as it was")
	end)
	T.SetMini(false)
	db.settings.terminalPos = nil
	-- A page that changes a setting by being opened is a defect.
	local U = ns.Browse.pages.favor
	local view = U.View
	U.View = function(m) view(m) if m == "writs" then db.settings.guard = false end end
	K.Start()
	U.View = view
	check(problems():find("favor/writs: opening it changes the setting guard", 1, true), "a page that moves a setting: " .. problems())
	db.settings.guard = nil
	-- A page opened at once whose later frames (Home.lua H.Ready) are long.
	local P = ns.Perf
	local peak = P.Peak
	check(not report():find("then a frame of", 1, true), "nothing put off: no later frame told")
	P.Peak = function() return 132.44, "stock" end
	K.Start()
	check(report():find("then a frame of 132.4 (stock), ", 1, true) and problems():find("a frame of 132 ms after it opens (stock)", 1, true), "a long frame after the page: " .. problems():sub(1, 120))
	P.Peak = function() return 8.2, "stock" end
	K.Start()
	check(report():find("then a frame of 8.2 (stock), ", 1, true) and problems() == "", "a short one: told, no defect")
	P.Peak = peak
end

-- A click on the window stops the pages; the auction house does too. The
-- rest goes on.
do
	T.ShowTab("today")
	played(4, function()
		check(K.cover:IsShown(), "the window is covered")
		local kinds, _, hovers = {}, K.Examine(T.frame, {})
		for _, h in ipairs(hovers) do if h == K.cover then kinds[1] = true end end
		check(not kinds[1], "the cover is no part of the page")
		K.cover:Click()
		check(not K.cover:IsShown(), "gone at the click")
	end)
	check(problems():find("the pages were not all seen: a click stopped them", 1, true) and K.stops < 8, "stopped: " .. K.stops .. " " .. problems())
	check(report():find("== sums", 1, true) and report():find("what to craft: ", 1, true), "the rest goes on")
	local real = ns.Items.AuctionOpen
	played(4, function() ns.Items.AuctionOpen = function() return true end end)
	ns.Items.AuctionOpen = real
	check(problems():find("the pages were not all seen: the auction house was opened", 1, true) and K.stops < 8, "the auction house: " .. problems())
	K.Start()
	check(problems() == "" and not K.cover:IsShown(), "the next one sees them all: " .. problems())
	-- Asked twice.
	mock.printed = {}
	played(2, function() K.Start() end)
	check(table.concat(mock.printed, "\n"):find("The full check is already running.", 1, true), "a second one says why it does not start")
end

-- The lists' filters as they were, and the words of the search.
do
	local B = ns.Browse.pages
	B.gold.Keep({ 1, true })
	B.quests.Keep({ 3 })
	B.recipes.Keep({ slug = "alchemy", order = "skill" })
	B.recipes.query = "herb"
	T.ShowTab("recipes")
	K.Start()
	check(same(B.gold.Keep(), { 1, true }), "My gold: today, this character only")
	check(same(B.quests.Keep(), { 3 }) and same(B.recipes.Keep(), { slug = "alchemy", order = "skill" }), "the levels, the profession, the order")
	check(B.recipes.query == "herb" and T.panes.recipes.search:GetText() == "herb", "the words searched: " .. tostring(T.panes.recipes.search:GetText()))
	B.recipes.Search("")
	B.gold.Keep({ 7, false })
	B.quests.Keep({ 1 })
end

-- Whatever it opens, the saved data is as it was: but for its own, what the
-- self-test keeps and the steps of time.
do
	db.guide = { at = mock.now - 60 }
	T.ShowTab("today")
	db.guide = { at = mock.now - 60 }
	local OWN = { check = true, selftest = true, visits = true, perf = true, errors = true, errorCount = true }
	local before = {}
	for k, v in pairs(db) do if not OWN[k] then before[k] = copy(v) end end
	local look, looks = ns.Network.Look, 0
	local due = ns.Network.Due
	ns.Network.Due = function() return true end
	ns.Network.Look = function(...) looks = looks + 1 return look(...) end
	K.Start()
	ns.Network.Look, ns.Network.Due = look, due
	for k, v in pairs(db) do
		local ok, at = same(before[k], v)
		if not OWN[k] then check(ok, "the saved " .. k .. " is as it was: " .. tostring(at)) end
	end
	check(looks == 0, "no question on the network")
	check(not db.guide.done, "the first steps are still to do")
	db.guide = nil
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

-- Other players' names, met in the market or the chat, are not told: those
-- of another house's scan, of two letters, or that arrive meanwhile too;
-- nor the player's own, where it would be cut.
do
	local frame, texts = CreateFrame("Frame"), {
		"nan Odric and Vane sell", "nan Sable asks for it", "nan Bo undercuts you", "nan asked by Ilvane Dusk",
		"nan is the price of what was brought by the good old Liraen Ashwood",
	}
	for _, text in ipairs(texts) do frame:CreateFontString():SetText(text) end
	db.scans = { ["eu/pvp/horde"] = { at = mock.now - 60, market = "eu/pvp/horde", items = {}, names = { "Odric Vane" } } }
	db.rivals = { ["Bo"] = { n = 1 } }
	-- (As a page would be looked at, on the second stop.)
	local kinds, real, stop = {}, K.Examine, 0
	local hers = ns.Services.sellers
	K.Examine = function(f, k, private)
		stop = stop + 1
		if stop == 2 then
			real(frame, kinds, false)
			db.rivals, ns.Services.sellers = nil, hers
		end
		return real(f, k, private)
	end
	-- (They show up while the second page opens.)
	local filter, turn = T.SetFilter, 0
	T.SetFilter = function(id)
		turn = turn + 1
		if turn == 1 then
			db.rivals["Sable Finch"] = { n = 1 }
			ns.Services.sellers = { { who = "Ilvane Dusk", last = mock.now } }
		end
		return filter(id)
	end
	K.Start()
	K.Examine, T.SetFilter = real, filter
	local said = table.concat(kinds["no number"], "\n")
	for _, name in ipairs({ "Odric", "Vane", "Sable", "Bo ", "Ilvane", "Dusk", "Liraen", "Ashwood", "Ashw", "Lira", }) do check(not said:find(name, 1, true), name .. " is not told: " .. said) end
	check(said:find("<player>", 1, true) and said:find("<name>", 1, true), "in their place, what they are")
	check(not report():find("Varek", 1, true) and not report():find("Mirella", 1, true), "no seller's name")
	-- Nor in an error's text and its steps; the files keep theirs.
	db.rivals = { ["Sable Finch"] = { n = 1 }, ["Guard"] = { n = 1 } }
	mock.expectErrors("no such seller")
	ns.Trail.Add("asked Odric Vane, “Sable”, «Finch» and Odric’s")
	ns.RecordError("Interface\\AddOns\\AzerothCapital\\Guard.lua:120: no such seller: Sable Finch, Vane.", "x")
	K.Start()
	check(report():find("Guard.lua:120: no such seller: <player> <player>, <player>.", 1, true), "an error: the place and the words, no name")
	for _, name in ipairs({ "Odric", "Vane", "Sable", "Finch" }) do check(not report():find(name, 1, true), name .. " is not in the errors") end
	db.rivals = nil
	db.scans = nil
	-- A name that is a word of the addon's: whole words only.
	local me = ns.Char().name
	ns.Char().name = "Craft"
	local text = ns.CleanError("Interface\\AddOns\\AzerothCapital\\NativeCraft.lua:5: Craft said no to Craft's Crafting, Craft.lua:3")
	ns.Char().name = me
	check(text == "NativeCraft.lua:5: <name> said no to <name>'s Crafting, Craft.lua:3", "only the name goes: " .. text)
end

-- What is cut is never cut in the middle of a letter, and what to look at
-- is not without end.
do
	local RULES = #K.RULES
	for k = 1, 3 do
		K.RULES[RULES + k] = { "rule " .. k, function(bad)
			for i = 1, 6 do bad("%s", string.rep("x", i) .. string.rep("é", 400)) end
			return 6
		end }
	end
	local most = K.LOOK
	K.LOOK = 10
	K.Start()
	K.LOOK = most
	local cut, broken = 0, 0
	for _, list in ipairs({ db.check.l, db.check.look }) do
		for _, l in ipairs(list) do
			if l:find("é", 1, true) then cut = cut + 1 end
			if l:gsub("[\194-\223][\128-\191]", ""):gsub("[\224-\239][\128-\191][\128-\191]", ""):find("[\128-\255]") then broken = broken + 1 end
			if #l > K.WIDE + 3 then check(false, "a line too long: " .. #l) end
		end
	end
	check(cut >= 18 and broken == 0, "whole letters: " .. cut .. " cut, " .. broken .. " broken")
	check(#db.check.look == 10 and db.check.n >= 18, "the first ten, and how many: " .. #db.check.look .. " of " .. db.check.n)
	for k = 1, 3 do K.RULES[RULES + k] = nil end
end

-- What is kept, or bound, is not for sale.
do
	local real, info = T.LocalStock, C_Container.GetContainerItemInfo
	ns.Never.Set(91003, true)
	T.LocalStock = function() return { { i = 91003, n = 4, unit = 300, value = 1200, name = "x" }, { i = 91001, n = 20, unit = 300, value = 6000, name = "y" } } end
	C_Container.GetContainerItemInfo = function(b, s)
		local x = info(b, s)
		if x and x.itemID == 91001 then x.isBound = true end
		return x
	end
	K.Start()
	T.LocalStock, C_Container.GetContainerItemInfo = real, info
	check(problems():find("what to sell: item 91003: to sell, and the player keeps it", 1, true), "kept: " .. problems())
	check(problems():find("what to sell: item 91001: 20 to sell, 0 in the bags", 1, true), "bound: " .. problems())
	ns.Never.Set(91003, false)
end

-- A command typed is a step; a word of the player's is not.
do
	L.Forget()
	for _, msg in ipairs({ "status", "Odric", "rifai", "unkeep Odric", "liraen's gold" }) do ns.Results.Run(msg) end
	local steps = table.concat(L.Last(), "\n")
	check(steps:find("types /ac status", 1, true) and steps:find("types /ac rifai", 1, true) and steps:find("types /ac unkeep", 1, true) and steps:find("types /ac (other words)", 1, true), "the commands: " .. steps)
	check(not steps:lower():find("odric", 1, true) and not steps:lower():find("liraen", 1, true), "no word of the player's: " .. steps)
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
