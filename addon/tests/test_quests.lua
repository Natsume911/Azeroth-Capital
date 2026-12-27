-- Tests of the goods quests ask for (Quests.lua, QuestData.lua), of the
-- level of who buys (Levels.lua) and of their page (QuestsUI.lua): the
-- list read, the titles, whose a quest is, what the log keeps from sale,
-- the goods the character can make first, what a quest takes and costs,
-- the auction house's list, the levels from a scan and against a week
-- before, the page at every size. Every price synthetic. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_quests.lua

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
local function eq(a, b, msg) check(a == b, msg .. " (" .. tostring(a) .. " / " .. tostring(b) .. ")") end
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

local held, done, inLog, titles, asked = {}, {}, {}, {}, {}
C_Item.GetItemCount = function(id) return held[id] or 0 end
GetItemCount = C_Item.GetItemCount
C_QuestLog = {
	IsQuestFlaggedCompleted = function(q) return done[q] == true end,
	IsOnQuest = function(q) return inLog[q] == true end,
	GetTitleForQuestID = function(q) return titles[q] end,
	RequestLoadQuestByID = function(q) asked[#asked + 1] = q end,
}
mock.player.level = 60
local class, side = "WARRIOR", "Alliance"
UnitClass = function() return class, class end
UnitFactionGroup = function() return side end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")
local G, V, F = ns.QuestGoods, ns.Levels, ns.Favor
local function moved() ns.Touch() ns.Moved() end

local prices = {}
local function price(id, p, sold) prices[id] = { p, p, sold } end
AzerothCapitalAppData = { version = 3, generated = mock.now, basis = mock.now, priced = mock.now, market = "eu/normal/alliance", sales = { from = "observed" }, lang = "en", prices = prices, usual = {}, sell = {}, shopping = {}, crafts = {}, plan = {}, deals = {}, resales = {}, routes = {}, carry = {}, posts = {}, notices = {}, events = {}, recipes = {}, terminal = {} }
ns.Pack = { Price = function() return nil end, WAIT = 0 }

-- -------------------------------------------------------------- the list
local ANTHION, LEATHER = 8947, 12810
do
	local all = G.All()
	check(#all > 300, "the quests: " .. #all)
	local bad = 0
	for _, q in ipairs(all) do
		if #q.ids < 1 or #q.goods < 1 or not q.level or q.level > 60 or q.title == "" then bad = bad + 1 end
		for _, g in ipairs(q.goods) do if not (g[1] > 0 and g[2] > 0) then bad = bad + 1 end end
	end
	eq(bad, 0, "every line whole")
	local lines = 0
	for line in ns.QuestData.quests:gmatch("[^\n]+") do if line:find(":", 1, true) then lines = lines + 1 end end
	eq(#all, lines, "none lost while reading")
	local q = G.Quest(ANTHION)
	check(q and q.level == 58 and q.aim == "tier05" and #q.goods == 4, "a quest of the Tier 0.5 chain")
	eq(G.Units(q, LEATHER), 20, "twenty Enchanted Leather")
	local x = G.Of(LEATHER)
	check(x and x.main.id == ANTHION and x.units == 20, "the one named for the leather")
	eq(G.Of(1), nil, "a thing no quest asks")
	eq(G.Line(1), nil, "nothing said of it")
	check(has(G.Line(LEATHER).text, "Anthion") and has(G.Line(LEATHER).text, "20") and has(G.Line(LEATHER).text, "58"), "who asks, how many, from which level: " .. G.Line(LEATHER).text)
	check(has(G.Why(LEATHER), "58") or has(G.Why(LEATHER), "quests"), "a few words beside a craft: " .. tostring(G.Why(LEATHER)))
end

-- ------------------------------------------------------------- the titles
do
	local q = G.Quest(ANTHION)
	local locale = GetLocale
	GetLocale = function() return "enUS" end
	asked = {}
	eq(G.Title(q, true), q.title, "an English client: the list's own")
	eq(#asked, 0, "which asks the game nothing")
	GetLocale = function() return "itIT" end
	eq(G.Title(q, true), q.title, "not loaded yet: the English one")
	G.Title(q, true)
	check(#asked <= 1, "asked once at most")
	titles[ANTHION] = "La strana richiesta di Anthion"
	mock.fire("QUEST_DATA_LOAD_RESULT", ANTHION, true)
	eq(G.waiting, 0, "answered")
	eq(G.Title(q), "La strana richiesta di Anthion", "then the client's own")
	GetLocale = locale
	titles = {}
end

-- ------------------------------------------------------ whose a quest is
do
	local mage, horde, prof
	for _, q in ipairs(G.All()) do
		if q.who == "mage" and q.side ~= "H" then mage = mage or q end
		if q.side == "H" then horde = horde or q end
		if q.who == "blacksmithing" and q.side ~= "H" then prof = prof or q end
	end
	check(horde and not G.ForMe(horde) and not G.OfSide(horde), "the other side's is not")
	if mage then
		check(not G.ForMe(mage), "a mage's is not a warrior's")
		class = "MAGE"
		check(G.ForMe(mage), "it is a mage's")
		class = "WARRIOR"
	end
	if prof then
		check(not G.ForMe(prof), "a smith's is not of who is none")
		local c = ns.Char()
		local was = c.professions
		c.professions = { { name = "Blacksmithing", skill = 300, max = 300 } }
		check(G.ForMe(prof), "it is a smith's")
		c.professions = was
	end
	check(G.ForMe(G.Quest(ANTHION)), "the chain is everybody's")
end

-- ------------------------------------------- what the log keeps from sale
do
	held[LEATHER] = 25
	moved()
	eq(ns.Native.Spare(LEATHER, 25), 25, "no quest in the log: all of it can go")
	inLog[ANTHION] = true
	mock.fire("QUEST_ACCEPTED", ANTHION)
	local n, q = G.Keep(LEATHER)
	check(n == 20 and q.id == ANTHION, "twenty are the quest's")
	eq(ns.Native.Spare(LEATHER, 25), 5, "the others can go")
	check(G.Line(LEATHER).mine and has(G.Line(LEATHER).text, "You need 20"), "said so: " .. G.Line(LEATHER).text)
	held[LEATHER] = 20
	moved()
	eq(ns.Native.Spare(LEATHER, 20), 0, "none to spare")
	inLog = {}
	mock.fire("QUEST_REMOVED", ANTHION)
	eq((G.Keep(LEATHER)), 0, "left the log: free again")
	held = {}
end

-- ---------------------------------------------------- the goods, by order
local SPELL = 990002
do
	price(LEATHER, 19000, 300)
	price(8170, 500, 2000)
	price(12811, 90000, 400)
	moved()
	local goods = G.Goods()
	local at = {}
	for i, e in ipairs(goods) do at[e.item] = i end
	check(at[LEATHER] and not goods[at[LEATHER]].value, "not known: with what sells")
	check(not at[12811] or at[12811] < at[LEATHER], "then by the gold it moves")
	ns.db.schematics = ns.db.schematics or {}
	ns.db.schematics[SPELL] = { prof = "Enchanting", out = LEATHER, min = 1, max = 1, r = { { 8170, 1 } }, name = "Enchanted Leather" }
	ns.Char().recipes = ns.Char().recipes or {}
	ns.Char().recipes[SPELL] = true
	moved()
	goods = G.Goods()
	eq(goods[1].item, LEATHER, "made at a profit: first")
	check(goods[1].value.profit > 0 and goods[1].day and goods[1].day > goods[1].value.profit, "what it earns a day: " .. tostring(goods[1].day))
	price(8170, 50000, 2000)
	moved()
	goods = G.Goods()
	check(goods[1].item ~= LEATHER or not goods[1].value, "at a loss: not proposed to make")
	price(8170, 500, 2000)
	moved()
end

-- ------------------------------------------------- what a quest takes
do
	local x = G.Needs(G.Quest(ANTHION))
	check(x.spend == nil and not x.ready, "a price missing: no sum")
	price(11371, 5000, 50) price(14342, 40000, 50) price(15407, 30000, 50)
	moved()
	x = G.Needs(G.Quest(ANTHION))
	eq(#x.rows, 4, "its four goods")
	local leather
	for _, r in ipairs(x.rows) do if r.i == LEATHER then leather = r end end
	check(leather.how == "make" and leather.make <= 20 * 500, "the leather is made: " .. tostring(leather.make))
	eq(x.spend, 3 * 5000 + 3 * 40000 + 4 * 30000 + leather.make, "bought and made together")
	local missing = G.Missing(ANTHION)
	local by = {}
	for _, l in ipairs(missing) do by[l[1]] = l[2] end
	check(#missing == 3 and by[14342] == 3 and by[LEATHER] == nil, "what is made is not on the auction house's list")
	check(F.Want("quest", ANTHION) == true and F.Wanted("quest", ANTHION), "put on it")
	moved()
	by = {}
	for _, l in ipairs(F.ToBuy()) do by[l.i] = l end
	check(by[11371] and by[11371].units == 3 and has(by[11371].why, "quest") or false, "with what it is for: " .. tostring(by[11371] and by[11371].why))
	held[11371], held[14342], held[15407], held[LEATHER] = 3, 3, 4, 20
	moved()
	x = G.Needs(G.Quest(ANTHION))
	check(x.ready and x.spend == 0 and #F.ToBuy() == 0, "all held: ready, nothing to buy")
	held = {}
	done[ANTHION] = true
	moved()
	check(#F.ToBuy() == 0 and not F.Wanted("quest", ANTHION), "handed in: off the list")
	done = {}
	-- One asked by several numbers (a side's, a class's): any of them.
	local several
	for _, q in ipairs(G.All()) do if #q.ids == 2 and not q.aim and G.ForMe(q) and G.Missing(q.id)[1] == nil then several = several or q end end
	for _, g in ipairs(several.goods) do price(g[1], 3000, 50) end
	moved()
	check(F.Want("quest", several.id) == true and #F.ToBuy() > 0, "one of two numbers put on the list: " .. several.title)
	done[several.ids[2]] = true
	moved()
	check(#F.ToBuy() == 0 and not F.Wanted("quest", several.id), "its second number handed in: off the list")
	done = {}
	-- A city's donation: each of the side's cities asks for it.
	local wool
	for _, q in ipairs(G.All()) do if q.aim == "city" and #q.ids == 10 then wool = wool or q end end
	price(wool.goods[1][1], 200, 5000)
	moved()
	done[wool.ids[1]] = true
	check(G.HandedIn(wool) == 1 and not G.Done(wool), "one city took it: the others still ask")
	check(F.Want("quest", wool.id) == true and F.Wanted("quest", wool.id) and #F.ToBuy() == 1, "for the next one it can be bought again")
	done[wool.ids[2]] = true
	moved()
	check(#F.ToBuy() == 0 and not G.Done(wool), "that one done too: off the list, still not over")
	for k = 3, 5 do done[wool.ids[k]] = true end
	check(G.Done(wool), "all five of the side: done")
	done = {}
	ns.Char().favorBuy = nil
	moved()
end

-- ----------------------------------------------------- the character's own
do
	local function list()
		moved()
		local by = {}
		local mine = G.Mine()
		for i, x in ipairs(mine) do by[x.q.id] = i end
		return mine, by
	end
	local mine, by = list()
	check(by[ANTHION], "at 60 the chain is there")
	for _, x in ipairs(mine) do
		if x.q.side == "H" or x.q.who == "season" or x.q.who == "darkmoon" or x.q.level > 60 then check(false, "not for this one: " .. x.q.title) end
	end
	mock.player.level = 30
	mine, by = list()
	check(not by[ANTHION] and #mine > 0, "at 30 it is not")
	for _, x in ipairs(mine) do check(x.q.level <= 33, "three levels over at most: " .. x.q.level) end
	inLog[ANTHION] = true
	mine = list()
	check(mine[1].q.id == ANTHION and mine[1].log, "in the log: first, at any level")
	inLog, done[ANTHION] = {}, true
	mock.player.level = 60
	_, by = list()
	check(not by[ANTHION], "done: gone")
	done = {}
	moved()
end

-- ------------------------------------------------------ the level of buyers
do
	eq(V.Range(1), nil, "level 1 tells nothing")
	check(V.Range(9) == 1 and V.Range(24) == 3 and V.Range(59) == 6 and V.Range(60) == 7, "the ranges")
	check(V.Label(1) == "1–9" and V.Label(3) == "20–29" and V.Label(7) == "60", "their names")
	eq(V.View(), nil, "nothing scanned: nothing said")
	local H = ns.History
	local real = H.Sales
	local sells = {}
	H.Sales = function(id) return sells[id] end
	local day = math.floor(mock.now / 86400)
	local market = "eu/normal/alliance"
	sells[1] = { day = 40, from = "scans" }
	sells[2] = { day = 60, from = "scans" }
	V.OnScan({ market = market, at = (day - 7) * 86400 }, { [1] = 45, [2] = 55, [3] = 20 })
	moved()
	local v = V.View(market)
	check(v and v.median == 55 and v.was == nil and v.from == "scans", "one day: the level, no comparison")
	eq(V.Growth(v, 58), nil, "and no growth said")
	sells[1], sells[2], sells[3] = { day = 20, from = "scans" }, { day = 80, from = "scans" }, { day = 0 }
	V.OnScan({ market = market, at = day * 86400 }, { [1] = 45, [2] = 55, [3] = 20 })
	moved()
	v = V.View(market)
	check(v.was and v.days == 7 and v.share[6] == 0.8 and v.later[6] > 0.8, "a week later: against the week before: " .. tostring(v.later[6]))
	check(V.Growth(v, 55) > 1 and V.Growth(v, 45) < 1, "who grows, who falls")
	-- Two days are too few to carry on for two weeks.
	local kept = ns.db.levels[market]
	ns.db.levels[market] = { [day] = kept[day], [day - 2] = kept[day - 7] }
	moved()
	check(V.View(market).was == nil and V.View(market).ahead == nil, "two days apart: no comparison yet")
	ns.db.levels[market] = { [day] = kept[day], [day - 5] = kept[day - 7], [day - 1] = kept[day - 7] }
	moved()
	eq(V.View(market).days, 5, "five days apart: compared")
	ns.db.levels[market] = kept
	-- Guessed sales are not compared.
	sells[1], sells[2] = { day = 20, from = "guess" }, { day = 80, from = "guess" }
	V.OnScan({ market = market, at = day * 86400 }, { [1] = 45, [2] = 55 })
	moved()
	eq(V.View(market).was, nil, "sales only guessed: no comparison")
	-- A month and no more.
	V.OnScan({ market = market, at = (day + 40) * 86400 }, { [1] = 45, [2] = 55 })
	local n = 0
	for _ in pairs(ns.db.levels[market]) do n = n + 1 end
	eq(n, 1, "days older than a month go")
	-- The app's own figures come first.
	AzerothCapitalAppData.levels = { now = { 0, 0, 0, 0, 0.2, 0.3, 0.5 }, was = { 0, 0, 0, 0, 0.3, 0.3, 0.4 }, later = { 0, 0, 0, 0, 0.1, 0.3, 0.6 }, total = 1, median = 58, before = 56, ahead = 60, days = 7 }
	moved()
	v = V.View(market)
	check(v.from == "app" and v.median == 58 and V.Growth(v, 60) > 1.19, "with the app, its figures")
	check(V.Growth(v, 58) > V.Growth(v, 55), "from 58 on, those at 60 count too")
	H.Sales = real
end

-- ------------------------------------------------ the levels a scan reads
do
	local S = ns.Scan
	AzerothCapitalAppData.levels = nil
	ns.db.levels = nil
	local seen
	local real = V.OnScan
	V.OnScan = function(scan, asks, pause) seen = asks return real(scan, asks, pause) end
	local instant = C_Item.GetItemInfoInstant
	local classes = { [71001] = 4, [71002] = 7, [71003] = 9, [71004] = 0 }
	C_Item.GetItemInfoInstant = function(id) if classes[id] then return id, "", "", "", 1, classes[id], 1 end return instant and instant(id) end
	local info = C_AuctionHouse.GetReplicateItemInfo
	local levels = { [71001] = { 58, "REQ_LEVEL_ABBR" }, [71002] = { 40, "REQ_LEVEL_ABBR" }, [71003] = { 35, "REQ_LEVEL_ABBR" }, [71004] = { 52, "ITEM_LEVEL_ABBR" } }
	C_AuctionHouse.GetReplicateItemInfo = function(i)
		local r = { info(i) }
		local l = levels[r[17]]
		if l then r[6], r[7] = l[1], l[2] end
		return unpack(r, 1, 18)
	end
	for k = 1, 40 do mock.replicate[k] = { itemID = 71001 + k % 4, count = 1, buyout = 1000 + k } end
	local after, frames, ms, clock = C_Timer.After, {}, 0, debugprofilestop
	C_Timer.After = function(s, f) if s == 0 then frames[#frames + 1] = f end end
	debugprofilestop = function() ms = ms + 1 return ms end
	AzerothCapitalDB.settings.autoScan = false
	mock.fire("AUCTION_HOUSE_SHOW")
	check(S.Start(), "a scan starts: " .. tostring(S.status))
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	while #frames > 0 do
		local list = frames
		frames = {}
		for _, f in ipairs(list) do f() end
	end
	C_Timer.After, debugprofilestop = after, clock
	check(seen ~= nil, "the scan hands the levels over")
	if seen then
		eq(seen[71001], 58, "a piece of gear: the level it asks")
		check(not seen[71002] and not seen[71003] and not seen[71004], "a material, a recipe, an item level: nothing")
	end
	C_AuctionHouse.GetReplicateItemInfo, C_Item.GetItemInfoInstant, V.OnScan = info, instant, real
	mock.fire("AUCTION_HOUSE_CLOSED")
end

-- ---------------------------------------------------------------- the page
do
	local T, U = ns.Terminal, ns.QuestsUI
	ns.db.guide = { done = mock.now }
	check(ns.CommandTitle("quests") ~= nil, "a command of its own")
	for _, lang in ipairs({ "it", "en" }) do
		ns.SetLanguage(lang)
		for _, size in ipairs({ { 640, 420 }, { 819, 522 }, { 1400, 888 } }) do
			T.Show()
			T.Resize(size[1], size[2])
			for _, view in ipairs(U.VIEWS) do
				check(U.Open(view) ~= false and T.tab == "quests" and U.mode == view, "opens on " .. view)
				T.Refresh()
				local p = T.panes.quests
				check(p.view and p.view.name ~= "" and #p.view.rows > 0, view .. ": something is chosen by itself")
				check(p.list.rows[1]:IsShown() and p.parts.rows[1]:IsShown(), view .. ": both lists filled")
			end
		end
	end
	local p = T.panes.quests
	ns.Command("quests")
	eq(U.mode, "goods", "/ac quests")
	U.Choose(LEATHER)
	check(p.view.id == LEATHER and has(p.first:GetText(), "each"), "made at a profit: what it earns: " .. tostring(p.first:GetText()))
	eq(p.buttons[1]:GetText(), "Go and craft it", "and the way to craft it")
	p.buttons[1]:Click()
	eq(T.tab, "production", "there")
	ns.Command("missioni mie")
	check(T.tab == "quests" and U.mode == "mine", "/ac missioni mie")
	U.Choose(ANTHION)
	check(p.view.id == ANTHION and has(p.buttons[1]:GetText(), "Put on the list"), "the quest's button: " .. tostring(p.buttons[1]:GetText()))
	inLog[ANTHION] = true
	U.Refresh()
	check(not has(p.list.rows[1].left:GetText():gsub("^|c%x%x%x%x%x%x%x%x", ""), "|c") and not has(p.list.rows[1].left:GetText(), "||"), "the line chosen has one colour: " .. p.list.rows[1].left:GetText())
	inLog = {}
	p.buttons[1]:Click()
	check(F.Wanted("quest", ANTHION) and has(p.buttons[1]:GetText(), "Take off the list"), "on it")
	p.buttons[1]:Click()
	check(not F.Wanted("quest", ANTHION), "off it")
	-- The levels' chips.
	local row = p.bars[2]
	check(row[1]:IsShown() and row[5]:IsShown() and not row[6]:IsShown(), "five ranges")
	row[2]:Click()
	for _, l in ipairs(G.Mine()) do if l.q.level <= 29 then check(p.view and G.Quest(p.view.id).level <= 29, "only the low ones") break end end
	row[1]:Click()
	-- From a good to one of the character's quests.
	ns.Command("quests")
	U.Choose(LEATHER)
	for _, r in ipairs(p.parts.rows) do
		if r:IsShown() and has(r.left:GetText(), "Anthion") then
			r:Click("LeftButton")
			check(U.mode == "mine" and p.view.id == ANTHION, "a click on the quest opens it: " .. U.mode)
			break
		end
	end
	-- A row's sentences, put together when the mouse is on it.
	ns.Command("quests")
	local said = {}
	GameTooltip = mock.newTooltip()
	GameTooltip.AddLine = function(_, l) said[#said + 1] = l end
	p.list.rows[1].OnEnter(p.list.rows[1])
	GameTooltip = nil
	check(has(table.concat(said, "\n"), "Anthion") and has(table.concat(said, "\n"), "it pays to sell"), "what a row says: " .. table.concat(said, " | "))
	T.frame:Hide()
end

-- ------------------------------------------------------------- the tooltip
do
	moved()
	local function tip(id, shift)
		IsShiftKeyDown = function() return shift and true or false end
		local lines = {}
		local t = mock.newTooltip()
		t.AddLine = function(_, l) lines[#lines + 1] = l end
		t.AddDoubleLine = function(_, a, b) lines[#lines + 1] = tostring(a) .. " " .. tostring(b) end
		ns.TooltipLines(t, id)
		return table.concat(lines, "\n")
	end
	check(has(tip(LEATHER, true), "Anthion"), "the tooltip says who asks for it: " .. tip(LEATHER, true))
end

for _, e in ipairs(mock.recorded or {}) do check(false, "an error was recorded: " .. tostring(e)) end
io.write(string.format("quest goods tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
