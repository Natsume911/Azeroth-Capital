-- The welcome, «Per cominciare» / «To start» (Welcome.lua), against the
-- simulated client with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_welcome.lua
--
-- Who sees it (a new account at its first login, once; not a player with
-- scans or the app's data; after the fight, never in it), its steps in one
-- place, Today (a profession to open once, only while one is not read; the
-- auction house, with what a merchant pays for the bags when it is worth
-- saying; the goal), counted from the list everywhere; the same one action
-- on Today, the bar and the minimap; the first scan's end said with its
-- gold; Auctionator's prices and those that come with the addon as prices;
-- which opportunity is the one action (what earns most an hour of the
-- player's time; never what costs gold, brings under a silver or spends
-- more than the character has) and what its button does in each case
-- (nothing bought, posted or crafted by the addon); /ac start.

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
local function joined(t) return table.concat(t or {}, " / ") end
local function strip(s) return ((tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", "")):gsub("|r", "")) end

AzerothCapitalDB = nil
AzerothCapitalAppData = nil
mock.player.money = 85000
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
ns.SetLanguage("en")
local Wc, S, H, T, B, A, G = ns.Welcome, ns.Session, ns.Home, ns.Terminal, ns.MinimapButton, ns.NativeAuction, ns.Goal
check(Wc and #ns.MissingFiles() == 0, "the welcome loads, every file with it")

-- Every text Today shows, for the glyph check at the end.
local seen = {}
local function page()
	local p = T.panes.today
	local out = { title = strip(p.stepsTitle:GetText()), steps = {}, home = p.hero:IsShown() }
	for i, st in ipairs(p.steps) do
		if st.text:IsShown() then
			out.steps[i] = { title = strip(st.text:GetText()), note = strip(st.note:GetText()) }
			seen[#seen + 1] = st.text:GetText()
			seen[#seen + 1] = st.note:GetText()
		end
	end
	if p.guideOpen:IsShown() then out.open = p.guideOpen:GetText() end
	if p.guideButton:IsShown() then out.button = p.guideButton:GetText() end
	out.hero = strip(p.guideTitle:GetText())
	seen[#seen + 1] = tostring(p.guideTitle:GetText())
	seen[#seen + 1] = tostring(p.guideLines[1]:GetText())
	return out
end
local function minimap()
	local tt = mock.newTooltip()
	B.Tooltip(tt)
	for _, l in ipairs(tt.lines) do seen[#seen + 1] = tostring(l) end
	return tt.lines[2], joined(tt.lines)
end

-- ------------------------------------------------------ the first login
mock.printed = {}
mock.fire("PLAYER_LOGIN")
do
	check(T.frame and T.frame:IsShown() and T.tab == "today" and rawget(_G, "AzerothCapitalWelcome") == nil, "a new account: Today opens by itself at the first login, and no card beside it")
	check(AzerothCapitalDB.guide and AzerothCapitalDB.guide.at == mock.now and not AzerothCapitalDB.guide.done, "the welcome begins, noted for the account")
	local c = page()
	check(c.title == "To start, 3 steps:" and #c.steps == 3 and not c.home, "its steps, counted: " .. c.title)
	check(c.steps[1].title == "1. Open Alchemy once" and c.steps[1].note == "each recipe then shows what it earns" and c.open == "Open Alchemy",
		"1. the profession never read, in the addon's language, with its secure button: " .. c.steps[1].title)
	check(c.steps[2].title == "2. Open the auction house" and has(c.steps[2].note, "I read all its prices in a few seconds"), "2. the auction house: " .. c.steps[2].note)
	check(c.steps[3].title == "3. Choose a goal" and has(c.steps[3].note, "how much gold, by when"), "3. the goal: " .. c.steps[3].note)
	check(#mock.printed <= 1, "nothing more in chat")
	-- The same step on the minimap, with its place in the list, and as the
	-- one action everywhere.
	local hero = H.Hero()
	check(hero.title == "Open Alchemy once" and hero.first and hero.count.i == 1 and hero.count.n == 3 and hero.button.kind == "open" and hero.button.prof == "Alchimia", "the one action: that step: " .. tostring(hero.title))
	local line, all = minimap()
	check(line == "To start (1 of 3): Open Alchemy once", "the minimap: the same step and count: " .. tostring(line))
	check(not has(all, "Shift-click"), "and no second way to the same page")
	check(ns.Hud.Lines(hero) == "Open Alchemy once", "the bar: the same")
end

-- ----------------------------------- opened once, out of combat, by hand
do
	T.frame:Hide()
	mock.fire("PLAYER_LOGIN")
	check(not T.frame:IsShown(), "the next login: not by itself again")
	mock.printed = {}
	SlashCmdList.AZEROTHCAPITAL("start")
	check(T.frame:IsShown() and T.tab == "today" and #mock.printed == 0, "/ac start: Today, no chat line")
	T.frame:Hide()
	SlashCmdList.AZEROTHCAPITAL("inizia")
	check(T.frame:IsShown(), "/ac inizia too")
	T.frame:Hide()
	check(ns.CommandTitle("inizia") == "To start" and ns.CommandTitle("start") == "To start", "its button's name: " .. tostring(ns.CommandTitle("start")))
	local fighting = true
	InCombatLockdown = function() return fighting end
	mock.printed = {}
	ns.Command("start")
	check(not T.frame:IsShown() and has(mock.printed[1], "“To start” opens after the fight."), "asked in combat: after the fight: " .. tostring(mock.printed[1]))
	fighting = false
	mock.fire("PLAYER_REGEN_ENABLED")
	check(T.frame:IsShown(), "the fight over, it opens")
	T.frame:Hide()
	-- The first login of an account in a fight: after it.
	AzerothCapitalDB.guide = nil
	fighting = true
	Wc.AtLogin()
	check(not T.frame:IsShown() and Wc.pending == "auto", "the first login in a fight: it waits")
	fighting = false
	mock.fire("PLAYER_REGEN_ENABLED")
	check(T.frame:IsShown() and AzerothCapitalDB.guide.at ~= nil, "and opens after it")
	T.frame:Hide()
	InCombatLockdown = function() return false end
	mock.printed = {}
	ns.Command("help all")
	local help
	for _, l in ipairs(mock.printed) do if l:find("  /ac start ", 1, true) == 1 then help = l end end
	check(has(help, "opens Today: the steps to start while there are no prices"), "/ac help all lists it: " .. tostring(help))
end

-- ------------------------------------------------ what a step is worth
do
	-- Nothing to open: two steps, the auction house first.
	local unread, placeFor = ns.Native.UnreadProfessions, S.PlaceFor
	ns.Native.UnreadProfessions = function() return {} end
	local steps = Wc.Steps()
	check(#steps == 2 and steps[1].key == "auction" and steps[2].key == "goal", "every profession read (or none): no such step")
	-- What a merchant pays for the bags, only when it is worth saying,
	-- nothing bound counted.
	local vendor, containers = ns.Guard.VendorPrice, mock.containers
	ns.Guard.VendorPrice = function(id) return ({ [2447] = 5, [15210] = 900 })[id] end
	mock.containers = { [0] = { { itemID = 2447, stackCount = 20 }, { itemID = 15210, stackCount = 1, isBound = true } } }
	check(Wc.BagsWorth() == 100 and Wc.Steps()[1].more == nil, "1s in the bags: not said")
	mock.containers = { [0] = { { itemID = 2447, stackCount = 20 }, { itemID = 15210, stackCount = 1 } } }
	check(Wc.BagsWorth() == 1000 and Wc.Steps()[1].more == "a merchant pays 10s for what your bags hold: here I tell you what is worth more",
		"10s: said, with who pays it: " .. tostring(Wc.Steps()[1].more))
	ns.Guard.VendorPrice, mock.containers = vendor, containers
	-- The way there when an auction house is known.
	S.PlaceFor = function(kind) return kind == "auction" and { k = "auction", map = 1453, x = 61, y = 70 } or nil end
	T.ShowTab("today")
	local c = page()
	check(c.steps[1].title == "1. Open the auction house" and c.button == "Take me there", "the way to the auction house, when one is known: " .. tostring(c.button))
	T.frame:Hide()
	S.PlaceFor, ns.Native.UnreadProfessions = placeFor, unread
	-- Prices that do not need a visit: Auctionator's, or those that come
	-- with the addon. No welcome then: a figure from the first minute.
	check(Wc.Prices() == nil and Wc.TodayFirst(), "no price from anywhere: the steps")
	local source = ns.PriceSource
	for _, from in ipairs({ "auctionator", "pack" }) do
		ns.PriceSource = function() return from end
		ns.Touch()
		check(Wc.Prices() == from and not Wc.TodayFirst() and not S.Next().first, from .. ": prices, so the home")
	end
	check(S.OldPrices() == "usual prices, not today's", "the pack's are said to be the usual ones")
	ns.PriceSource = source
	ns.Touch()
end

-- ------------------------------------------------------- the first scan
-- Bags: Peacebloom (Alchemy's: not offered while Alchemy is unread) and a
-- Raider Shortsword the house pays well for.
mock.itemInfo = mock.itemInfo or {}
mock.itemInfo[2447] = { "Peacebloom", 1, 5, 0, 20, 5, 7, 9, 0 }
mock.itemInfo[15210] = { "Raider Shortsword", 2, 20, 15, 1, 900, 2, 7, 2, "INVTYPE_WEAPON" }
mock.cachedItems[2447], mock.cachedItems[15210] = true, true
C_Item.GetItemNameByID = function(id) return ({ [2447] = "Peacebloom", [15210] = "Raider Shortsword" })[id] end
mock.containers = { [0] = { { itemID = 2447, stackCount = 20 }, { itemID = 15210, stackCount = 1 } } }
local counts = { [2447] = 20, [15210] = 1 }
C_Item.GetItemCount = function(id) return counts[id] or 0 end
mock.replicate = {}
for _, m in ipairs({ { 2447, 20, 18, 12 }, { 15210, 1, 8000, 2 } }) do
	for _ = 1, m[4] do mock.replicate[#mock.replicate + 1] = { itemID = m[1], count = m[2], buyout = m[2] * m[3] } end
end
mock.owned = {}
local ah, prof = mock.installBlizzardFrames()
ah:Show()
mock.fire("ADDON_LOADED", "Blizzard_AuctionHouseUI")
mock.onScreen = {}
mock.fire("AUCTION_HOUSE_SHOW")
do
	check(H.Hero().title == "Open the auction house" and has(H.Hero().detail, "keep the window open"), "at the auction house, while it reads: its own step: " .. tostring(H.Hero().detail))
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	check(not T.frame:IsShown(), "the first scan's end: no window over the auction house")
	local hero = H.Hero()
	check(hero.title == "Post 1× Raider Shortsword" and hero.gold > 6000 and has(hero.figures, "About ") and has(hero.figures, "uncertain") and hero.button.kind ~= "none", "the one action: the sword to post, with its gold and how sure it is: " .. hero.title .. " " .. strip(hero.figures))
	local first = ns.News.Items(1)[1]
	check(first and has(first.text, "Your first step: Post 1× Raider Shortsword · About +") and first.action == "today" and has(joined(mock.onScreen), "Your first step"),
		"said in the feed and on screen, with the gold: " .. tostring(first and first.text))
	local stale
	for _, e in ipairs(ns.News.Items()) do if has(e.text, "First time?") then stale = e.text end end
	check(stale == nil, "«First time? Open the auction house» is gone from the feed")
	local line = minimap()
	check(line == "Next: Post 1× Raider Shortsword", "the minimap says the same: " .. tostring(line))
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(ns.News.Open(first) and T.frame:IsShown(), "its click: Today")
	local c = page()
	check(c.home and #c.steps == 0 and c.hero == "Post 1× Raider Shortsword", "Today is the home, the same action first: " .. c.hero)
	check(has(T.panes.today.heroFigures:GetText(), "About "), "with its gold: " .. strip(T.panes.today.heroFigures:GetText()))
	check(AzerothCapitalDB.guide.done == mock.now and not Wc.Active(), "shown: the welcome is over")
	T.frame:Hide()
	-- At the auction house its button puts the sword in the sell window.
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	local o = hero.o or H.Best()
	check(o and o.kind == "sell" and H.Action(o).label == "Put it in the sell window" and H.Action(o).run() ~= nil, "its button there: the sell window")
	local loc = rawget(ah.ItemSellFrame, "location") or rawget(ah.CommoditiesSellFrame, "location")
	local info = loc and C_Container.GetContainerItemInfo(loc.bag, loc.slot)
	check(info and info.itemID == 15210 and #mock.violations == 0, "the sword in it, nothing posted by the addon")
	ah.ItemSellFrame.location, ah.CommoditiesSellFrame.location = nil, nil
	-- A later scan says nothing more.
	mock.now = mock.now + 31 * 60
	local n = #ns.News.Items()
	mock.fire("AUCTION_HOUSE_CLOSED")
	mock.fire("AUCTION_HOUSE_SHOW")
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	check(#ns.News.Items() == n and not T.frame:IsShown(), "a later scan: nothing said, nothing opened")
	mock.fire("PLAYER_LOGIN")
	check(not T.frame:IsShown(), "nor a later login")
end

-- ---------------------------------------------- choosing the opportunity
do
	local opps = H.Opportunities
	local list = {}
	H.Opportunities = function() return list end
	list = {
		{ kind = "path", what = "a stretch of a path", gold = 50000, expected = 50000, rate = 9e9 },
		{ kind = "deal", what = "too dear", gold = 50000, expected = 25000, rate = 8e9, cost = 10000000 },
		{ kind = "deal", what = "under a silver", gold = 60, expected = 60, rate = 7e9 },
		{ kind = "deal", what = "costs", gold = -500, expected = -500, rate = 6e9 },
		{ kind = "deal", what = "on old prices", gold = 9000, expected = 9000, rate = 5e9, old = "prices from 3 days ago" },
		{ kind = "deal", what = "the one", gold = 5000, expected = 2500, rate = 1000, cost = 2000, item = 2447, sale = 0.5, minutes = 3, where = "auction house · up to 10c each", why = "under the usual price" },
	}
	check(H.Best() and H.Best().what == "the one", "never a path, what the gold cannot pay, under a silver, a loss, or old prices: " .. tostring(H.Best() and H.Best().what))
	-- How sure, in a word.
	check(H.SureText({ sale = 1 }) == "very likely" and H.SureText({ sale = 0.7 }) == "likely" and H.SureText({}) == "uncertain"
		and H.SureText({ sale = 1, conf = 0.5 }) == "uncertain" and H.SureText({ sale = 1, conf = 0.9 }) == "very likely", "very likely, likely, uncertain")
	list = {}
	check(H.Best() == nil, "nothing: no opportunity made up")

	-- Each kind's button: the first step of it, where the player stands.
	local function action(o) ns.Touch() return H.Action(o) end
	local placeFor = S.PlaceFor
	S.PlaceFor = function() return nil end
	-- A sale, away from the auction house: the way there when known.
	ah:Hide()
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(action({ kind = "sell", item = 15210 }) == nil, "a sale, away, no auction house known: no button")
	S.PlaceFor = function(kind) return kind == "auction" and { k = "auction", map = 1453, x = 61, y = 70 } or nil end
	local b = action({ kind = "sell", item = 15210 })
	check(b and b.label == "Take me there", "a sale, away: the way to the auction house")
	-- A bargain: searched at the auction house; away, the way there, else Market.
	b = action({ kind = "deal", item = 2447 })
	check(b and b.label == "Take me there", "a bargain, away: the way there")
	S.PlaceFor = function() return nil end
	b = action({ kind = "deal", item = 2447 })
	check(b and b.label == "See it in Market", "no auction house known: its page in Market")
	b.run()
	check(T.frame:IsShown() and T.tab == "market" and T.item == 2447, "its page in Market")
	T.frame:Hide()
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	b = action({ kind = "deal", item = 2447 })
	check(b and b.label == "Search it at the auction house" and b.run() == "page", "at the auction house: searched")
	S.PlaceFor = placeFor
	-- The vendor flips: their tab.
	b = action({ kind = "vendor", click = function() ns.VendorUI = ns.VendorUI ns.Terminal.ShowTab("vendor") end })
	check(b and b.label == "Show the listings", "the listings under a merchant's price: their tab")
	b.run()
	check(T.tab == "vendor", "opened")
	T.frame:Hide()
	-- A craft: the profession opened (a secure button), or the recipe picked.
	b = action({ kind = "craft", spell = 2330, prof = "Alchimia" })
	check(b and b.kind == "open" and b.prof == "Alchimia" and b.label == "Open Alchemy", "a craft: its profession opened by a secure button")
	prof:Show()
	mock.fire("TRADE_SKILL_SHOW")
	C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alchimia", skillLevel = 165, maxSkillLevel = 225 } end
	b = action({ kind = "craft", spell = 2330, prof = "Alchimia" })
	check(b and b.kind == "action" and b.label == "Pick the recipe", "its window open: the recipe picked")
	check(b.run() and prof.CraftingPage.SchematicForm.recipe and prof.CraftingPage.SchematicForm.recipe.recipeID == 2330, "picked in the game's list")
	prof:Hide()
	mock.fire("TRADE_SKILL_CLOSE")
	-- A merchant's goods: the way there; at the merchant, its labels.
	b = action({ kind = "resale", item = 2447, spot = { map = 1429, x = 40, y = 60 } })
	check(b and b.label == "Take me there", "a merchant's goods: the way there")
	mock.fire("MERCHANT_SHOW")
	check(action({ kind = "resale", item = 2447, spot = { map = 1429, x = 40, y = 60 } }) == nil, "at the merchant: no button, its labels say it")
	mock.fire("MERCHANT_CLOSED")
	H.Opportunities = opps
	ns.Touch()
end

-- ------------------------------------------------------ returning players
do
	-- A save from before, with scans: past it, nothing at login.
	AzerothCapitalDB.guide = nil
	mock.fire("ADDON_LOADED", "AzerothCapital")
	ns.SetLanguage("en")
	check(AzerothCapitalDB.guide and AzerothCapitalDB.guide.done and not Wc.Active(), "scans from before: past it")
	mock.fire("PLAYER_LOGIN")
	check(not T.frame:IsShown(), "nothing opens at login")
	-- A player of the app: nothing either.
	local scan, scans = AzerothCapitalDB.scan, AzerothCapitalDB.scans
	AzerothCapitalDB.guide, AzerothCapitalDB.scan, AzerothCapitalDB.scans = nil, nil, nil
	AzerothCapitalAppData = { version = 3, generated = mock.now, market = "eu/normal/alliance", prices = {}, crafts = {}, shopping = {}, posts = {}, deals = {}, notices = {} }
	ns.Touch()
	check(not Wc.Active(), "the app's data: no welcome")
	mock.fire("PLAYER_LOGIN")
	check(not T.frame:IsShown(), "nothing opens at login")
	ns.Command("start")
	check(T.frame:IsShown() and page().home, "asked: Today, the home")
	T.frame:Hide()
	AzerothCapitalAppData = nil
	AzerothCapitalDB.scan, AzerothCapitalDB.scans = scan, scans
	ns.Touch()
end

-- ------------------------------- in Italian, and a goal chosen on the way
-- A new character, far from an auction house: the goal is chosen from the
-- chips under the steps (two clicks), and the one action is then the
-- goal's first step everywhere: with nothing measured yet, «farm here 10
-- minutes», said as it is, with the way to the spot. (The world catalogue,
-- never asked for before, is loaded in the frames after.)
do
	C_AddOns.GetAddOnInfo = function(name)
		if name ~= "AzerothCapital_World" then return nil, nil, nil, false, "MISSING" end
		return name, "Azeroth Capital - World", "", true, "DEMAND_LOADED"
	end
	C_AddOns.LoadAddOn = function(name)
		if name ~= "AzerothCapital_World" then return false, "MISSING" end
		dofile("world_fixture.lua")
		return true
	end
	local names = { [1429] = "Elwynn Forest", [1436] = "Westfall" }
	C_Map.GetMapInfo = function(id) return { mapID = id, name = names[id] or "?", parentMapID = 0 } end
	mock.position = { map = 1429, x = 0.4125, y = 0.655, name = "Elwynn Forest" }
	mock.player.money = 1
	AzerothCapitalDB.guide = nil
	AzerothCapitalDB.scan, AzerothCapitalDB.scans = nil, nil
	ns.World.Reset()
	ns.World.state = nil
	H.worldAsked = nil
	ns.SetLanguage("it")
	ns.Touch()
	ns.Command("inizia")
	local c = page()
	-- (Alchemy was opened above: two steps left.)
	check(c.title == "Per cominciare, 2 passi:" and c.steps[1].title == "1. Apri la casa d'aste" and c.steps[2].title == "2. Scegli un obiettivo", "in Italian, the profession read: " .. c.title .. " " .. c.steps[1].title)
	ns.SetLanguage("en")
	T.Refresh()
	local g = T.panes.today.goal
	local function chips(list)
		local out = {}
		for _, b in ipairs(list) do if b:IsShown() then out[#out + 1] = b.label:GetText() seen[#seen + 1] = b.label:GetText() end end
		return table.concat(out, " ")
	end
	local function chip(list, label)
		-- (Under level 40, 100g is the riding training's too: "100g mount".)
		for _, b in ipairs(list) do if b:IsShown() and (b.label:GetText() == label or b.label:GetText() == label .. " mount") then return b end end
	end
	check(g:IsShown() and chips(g.amounts) == "10g 50g 100g mount 250g 500g" and chips(g.spans) == "1 week 2 weeks 1 month", "the goal's chips under the steps: " .. chips(g.amounts) .. " / " .. chips(g.spans))
	-- (Timers kept until run, as frames: the load is put off to them.)
	local held, after = {}, C_Timer.After
	C_Timer.After = function(_, fn) held[#held + 1] = fn end
	chip(g.amounts, "100g"):Click()
	check(G.Get() == nil and chip(g.amounts, "100g").on:IsShown(), "the first click: the amount chosen")
	chip(g.spans, "1 week"):Click()
	local goal = G.Get()
	check(goal and goal.target == 1000000 and goal.days == 7 and goal.chip == "usual", "the second: 100g in a week, at the usual play time")
	check(not ns.World.Loaded() and #held > 0, "the catalogue asked for, not loaded inside the click")
	local n = 0
	while held[1] and n < 1000 do
		table.remove(held, 1)()
		n = n + 1
	end
	C_Timer.After = after
	check(ns.World.Loaded(), "loaded the frames after")
	T.Refresh()
	c = page()
	check(not Wc.TodayFirst() and c.home and #c.steps == 0 and has(c.hero, "Measure: ") and has(c.hero, "for 10 min, then I'll tell you what it pays") and c.button == "Take me there",
		"Today: the goal's card and its first step, with the way to the spot: " .. c.hero)
	check(g:IsShown() and has(g.title:GetText(), "100g by ") and Wc.Active(), "no prices yet: the welcome is not over: " .. tostring(g.title:GetText()))
	check(minimap() == "Next: " .. H.Hero().title and ns.Hud.Lines(H.Hero()) == (H.Hero().short or H.Hero().title) and c.hero == H.Hero().title, "the same sentence on the minimap and the bar: " .. tostring(minimap()))
	mock.userWaypoint = nil
	T.panes.today.guideButton:Click()
	check(mock.userWaypoint ~= nil, "the button: the way to the spot")
	G.Clear()
	T.frame:Hide()
	ns.Touch()
end

-- --------------------------------------------------- the game's glyphs
do
	local bad = {}
	for _, s in ipairs(seen) do
		for _, g in ipairs({ "≤", "−", "✓", "▲", "→", "Maiusc +" }) do
			if has(s, g) then bad[#bad + 1] = g .. " in: " .. s end
		end
	end
	check(#bad == 0, "no glyph the game's fonts lack: " .. joined(bad))
	check(#seen > 25, "and enough was read to say so: " .. #seen)
end

check(#mock.recorded == 0, "no error: " .. tostring(mock.recorded[1]))
check(#mock.violations == 0, "nothing bought, posted or crafted by the addon itself")
io.write(string.format("welcome tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
