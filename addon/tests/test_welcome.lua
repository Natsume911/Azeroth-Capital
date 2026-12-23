-- The welcome, «Per cominciare» / «To start» (Welcome.lua), against the
-- simulated client with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_welcome.lua
--
-- Who sees it (a new account at login; not a player with scans or the
-- app's data; closed, it stays closed but for the first scan's end), its
-- five steps ticking themselves (the character and its market, the
-- professions, the auction house, the first opportunity), the card's
-- rules (dragged and remembered, Esc and the one key, never in combat),
-- how the first opportunity is chosen (what earns most an hour of the
-- player's time; never what costs gold, brings under a silver or spends
-- more than the character has; nothing honest said when nothing
-- qualifies), what its button does in each case (nothing bought, posted
-- or crafted by the addon), /ac start and the minimap's Shift-click.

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

-- Every text the card shows, for the glyph check at the end.
local seen = {}
local function card()
	local f = AzerothCapitalWelcome
	local out = { title = f.title:GetText(), rows = {} }
	seen[#seen + 1] = tostring(out.title)
	for i, r in ipairs(f.rows) do
		local row = { done = r.done, title = strip(r.title:GetText()), lines = {} }
		for _, l in ipairs(r.lines) do
			if l:IsShown() then
				row.lines[#row.lines + 1] = strip(l:GetText())
				seen[#seen + 1] = tostring(l:GetText())
			end
		end
		if r.button:IsShown() then row.button = r.button:GetText() end
		if r.open and r.open:IsShown() then row.open = r.open:GetText() end
		seen[#seen + 1] = row.title
		seen[#seen + 1] = tostring(row.button or row.open or "")
		out.rows[i] = row
	end
	return out
end

UISpecialFrames = {}
AzerothCapitalDB = nil
AzerothCapitalAppData = nil
mock.player.money = 85000
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
ns.SetLanguage("en")
local Wc, S, T, B, A = ns.Welcome, ns.Session, ns.Terminal, ns.MinimapButton, ns.NativeAuction
check(Wc and #ns.MissingFiles() == 0, "the welcome loads, every file with it")

-- ------------------------------------------------------ the first login
mock.printed = {}
mock.fire("PLAYER_LOGIN")
local f = AzerothCapitalWelcome
check(f and f:IsShown(), "a new account: the card opens by itself at login")
-- As the game's frames do: hidden or shown, its scripts run.
f.Hide = function(self) local was = self.shown self.shown = false if was and rawget(self, "OnHide") then self.OnHide(self) end end
f.Show = function(self) local was = self.shown self.shown = true if not was and rawget(self, "OnShow") then self.OnShow(self) end end
check(AzerothCapitalDB.guide and AzerothCapitalDB.guide.at == mock.now and not AzerothCapitalDB.guide.done, "the welcome begins, noted for the account")
do
	local c = card()
	check(c.title == "AZEROTH CAPITAL · TO START", "its title: " .. tostring(c.title))
	check(c.rows[1].done and c.rows[1].title == "1. Character detected" and c.rows[1].lines[1] == "Liraen, level 38 · EU · Normal · Alliance",
		"1. the character, its level and its market: " .. joined(c.rows[1].lines))
	check(c.rows[2].done and c.rows[2].title == "2. Professions detected" and c.rows[2].lines[1] == "Alchemy 165, Herbalism 170"
		and c.rows[2].lines[2] == "open Alchemy once: each recipe shows what it earns" and c.rows[2].open == "Open Alchemy",
		"2. the professions, in the addon's language, and Alchemy never read, with its button: " .. joined(c.rows[2].lines))
	check(not c.rows[3].done and c.rows[3].title == "3. Open the auction house" and c.rows[3].lines[1] == "to analyse your market: I read all its prices in a few seconds"
		and c.rows[3].button == "Take me there", "3. the auction house: the way there, never opened yet: " .. tostring(c.rows[3].button))
	check(not c.rows[4].done and c.rows[4].title == "4. Choose a goal" and has(c.rows[4].lines[1], "how much gold, by when: I tell you how likely it is and the steps to get there"),
		"4. the goal, to choose: " .. joined(c.rows[4].lines))
	check(not c.rows[5].done and c.rows[5].title == "5. Your first opportunity" and has(c.rows[5].lines[1], "with the auction house's prices: the best thing to do"),
		"5. waits for the prices: " .. joined(c.rows[5].lines))
	check(not f.after:IsShown() and not f.app:IsShown() and not f.link:IsShown() and has(f.rules:GetText(), "Every purchase, post and craft stays your click"),
		"no app before the first opportunity; the rule under the steps")
	check(#mock.printed <= 1, "nothing more in chat")
end

-- ------------------------------------------------------------ the market
do
	local house = ns.CurrentHouse
	ns.CurrentHouse = function() return "neutral" end
	check(Wc.MarketText() == "EU · Normal · Blackwater", "in a goblin town: Blackwater: " .. tostring(Wc.MarketText()))
	ns.CurrentHouse = house
	mock.rules[101] = true
	ns.Char()
	check(Wc.MarketText() == "EU · PvP · Alliance", "a PvP ruleset: " .. tostring(Wc.MarketText()))
	mock.rules[102] = true
	ns.Char()
	check(Wc.MarketText() == "EU · RP-PvP · Alliance", "RP-PvP: " .. tostring(Wc.MarketText()))
	ns.SetLanguage("it")
	check(Wc.MarketText() == "EU · GdR-PvP · Alleanza", "in Italian: " .. tostring(Wc.MarketText()))
	ns.SetLanguage("en")
	mock.rules[101], mock.rules[102] = nil, nil
	ns.Char()
	check(Wc.MarketText() == "EU · Normal · Alliance", "back to normal")
end

-- ------------------------------------------------- the card's own rules
do
	local esc = {}
	for _, n in ipairs(UISpecialFrames) do esc[n] = true end
	check(esc.AzerothCapitalWelcome, "Esc closes it")
	-- Dragged: where it was dropped is remembered.
	f.GetPoint = function() return "TOPLEFT", nil, "BOTTOMLEFT", 300, 600 end
	check(type(f.OnDragStart) == "function" and f.dragHandle ~= nil, "it can be dragged, by its title bar too")
	f.OnDragStart(f)
	f.OnDragStop(f)
	local pos = AzerothCapitalDB.settings.windows.welcome
	check(type(pos) == "table" and pos[1] == "TOPLEFT" and pos[3] == 300 and pos[4] == 600, "where it was dropped is remembered")
	-- The key that closes every window closes it, and brings it back.
	check(ns.Windows.CloseAll() >= 1 and not f:IsShown(), "the one key closes it")
	check(ns.Windows.CloseAll() < 0 and f:IsShown(), "pressed again, it comes back")
	AzerothCapitalDB.guide.closed = nil
	-- Combat closes it without counting as the player's, and brings it back.
	local fighting = false
	InCombatLockdown = function() return fighting end
	fighting = true
	mock.fire("PLAYER_REGEN_DISABLED")
	check(not f:IsShown() and not AzerothCapitalDB.guide.closed, "combat closes it; not the player's choice")
	mock.printed = {}
	ns.Command("start")
	check(not f:IsShown() and has(mock.printed[1], "“To start” opens after the fight."), "asked in combat: after the fight: " .. tostring(mock.printed[1]))
	fighting = false
	mock.fire("PLAYER_REGEN_ENABLED")
	check(f:IsShown(), "the fight over, it is back")
	InCombatLockdown = function() return false end
end

-- --------------------------------------------- closed by the player
do
	f.close:Click()
	check(not f:IsShown() and AzerothCapitalDB.guide.closed == mock.now, "closed by its button: noted")
	mock.fire("PLAYER_LOGIN")
	check(not f:IsShown(), "the next login: it stays closed")
	-- /ac start and /ac inizia bring it back, typed or as the Commands tab's button.
	mock.printed = {}
	SlashCmdList.AZEROTHCAPITAL("start")
	check(f:IsShown() and #mock.printed == 0, "/ac start: the card, no chat line")
	f:Hide()
	SlashCmdList.AZEROTHCAPITAL("inizia")
	check(f:IsShown(), "/ac inizia too")
	check(ns.CommandTitle("inizia") == "To start" and ns.CommandTitle("start") == "To start", "its button's name: " .. tostring(ns.CommandTitle("start")))
	f:Hide()
	-- The minimap: Shift-click opens and closes it; the tooltip says the step.
	local shift = IsShiftKeyDown
	IsShiftKeyDown = function() return true end
	B.Click("LeftButton")
	check(f:IsShown(), "Shift-click on the minimap button: the card")
	B.Click("LeftButton")
	check(not f:IsShown(), "again: closed")
	IsShiftKeyDown = shift
	local tt = mock.newTooltip()
	B.Tooltip(tt)
	check(has(joined(tt.lines), "To start (3 of 4): Open the auction house") and has(joined(tt.lines), "Shift-click: To start"), "the tooltip: the welcome's step, and the Shift-click: " .. joined(tt.lines))
	mock.printed = {}
	ns.Command("help all")
	local help
	for _, l in ipairs(mock.printed) do if l:find("  /ac start ", 1, true) == 1 then help = l end end
	check(has(help, "the five steps to start, up to your first step that earns"), "/ac help all lists it: " .. tostring(help))
end

-- ------------------------------------------------------- the first scan
-- Bags: Peacebloom (Alchemy's: not offered while Alchemy is unread) and a
-- Raider Shortsword the house pays well for; a lone Shortsword under a
-- merchant's price.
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
mock.fire("AUCTION_HOUSE_SHOW")
do
	check(not f:IsShown(), "closed before the scan")
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	check(f:IsShown(), "the first scan's end brings it back once, closed or not")
	local c = card()
	check(c.rows[3].done and has(c.rows[3].lines[1], "prices read (scan just now): hover over an item, its tooltip says what to do with it"), "3. ticked: " .. joined(c.rows[3].lines))
	check(c.rows[5].done and c.rows[5].lines[1] == "Post 1× Raider Shortsword" and has(c.rows[5].lines[2], "About +") and has(c.rows[5].lines[2], " in ~1 min · uncertain")
		and c.rows[5].lines[3] == "from your bags, at 80s each · sales a day unknown", "5. the first opportunity: " .. joined(c.rows[5].lines))
	check(c.rows[5].button == "Put it in the sell window", "its button at the auction house: " .. tostring(c.rows[5].button))
	check(AzerothCapitalDB.guide.done == mock.now and not Wc.Active(), "shown: the welcome is over")
	check(f.after:IsShown() and f.today:IsShown() and f.app:IsShown() and f.link:IsShown() and has(f.app:GetText(), "free desktop app (optional)"), "then, and only then, Today and the app")
	-- Its button: the sword in the game's sell window, nothing posted.
	f.rows[5].button:Click()
	local loc = rawget(ah.ItemSellFrame, "location") or rawget(ah.CommoditiesSellFrame, "location")
	local info = loc and C_Container.GetContainerItemInfo(loc.bag, loc.slot)
	check(info and info.itemID == 15210 and AzerothCapitalDB.guide.acted == mock.now, "the button: the sword in the sell window, noted")
	check(#mock.violations == 0, "nothing posted by the addon")
	ah.ItemSellFrame.location, ah.CommoditiesSellFrame.location = nil, nil
	-- Open Today from it.
	f.today:Click()
	check(not f:IsShown() and T.frame:IsShown() and T.tab == "today" and T.panes.today.guideTitle:IsShown(), "Open Today: the home")
	T.frame:Hide()
	-- A later scan says nothing more.
	mock.now = mock.now + 31 * 60
	mock.fire("AUCTION_HOUSE_CLOSED")
	mock.fire("AUCTION_HOUSE_SHOW")
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	check(not f:IsShown(), "a later scan: no card")
	mock.fire("PLAYER_LOGIN")
	check(not f:IsShown(), "nor a later login")
end

-- ---------------------------------------------- choosing the opportunity
do
	local H = ns.Home
	local opps, posts = H.Opportunities, A.Posts
	local list = {}
	H.Opportunities = function() return list end
	A.Posts = function() return {} end
	local function first()
		ns.Touch()
		return Wc.First()
	end
	list = {
		{ kind = "path", what = "a stretch of a path", gold = 50000, expected = 50000, rate = 9e9 },
		{ kind = "deal", what = "too dear", gold = 50000, expected = 25000, rate = 8e9, cost = 10000000 },
		{ kind = "deal", what = "under a silver", gold = 60, expected = 60, rate = 7e9 },
		{ kind = "deal", what = "costs", gold = -500, expected = -500, rate = 6e9 },
		{ kind = "deal", what = "the one", gold = 5000, expected = 2500, rate = 1000, cost = 2000, item = 2447, sale = 0.5, minutes = 3, where = "auction house · up to 10c each", why = "under the usual price" },
	}
	check(first() and first().what == "the one", "never a path, what the gold cannot pay, under a silver, or a loss: " .. tostring(first() and first().what))
	-- What the bags hold to post, when it earns more an hour, wins.
	A.Posts = function() return { { i = 15210, name = "Raider Shortsword", need = 1, normal = 8000, net = 7500 } } end
	check(first() and first().kind == "sell" and first().rate > 1000, "a sale from the bags that earns more an hour: " .. tostring(first() and first().what))
	A.Posts = function() return { { i = 15210, name = "Raider Shortsword", need = 1, normal = 80, net = 70 } } end
	check(first() and first().what == "the one", "a sale under a silver: not it")
	-- How sure, in a word.
	check(Wc.SureText({ sale = 1 }) == "very likely" and Wc.SureText({ sale = 0.7 }) == "likely" and Wc.SureText({}) == "uncertain"
		and Wc.SureText({ sale = 1, conf = 0.5 }) == "uncertain" and Wc.SureText({ sale = 1, conf = 0.9 }) == "very likely", "very likely, likely, uncertain")
	-- Nothing qualifies: said, and what helps next.
	list = {}
	A.Posts = function() return {} end
	check(first() == nil, "nothing: no opportunity made up")
	local unread = ns.Native.UnreadProfessions
	ns.Native.UnreadProfessions = function() return { alchemy = "Alchimia" } end
	local s = Wc.Steps()[5]
	check(s.note == "no sure opportunity at your market's prices yet" and s.more == "open Alchemy once: each recipe shows what it earns" and s.button and s.button.kind == "open"
		and s.button.prof == "Alchimia", "nothing, Alchemy unread: open it: " .. tostring(s.more))
	ns.Native.UnreadProfessions = function() return {} end
	ns.Touch()
	s = Wc.Steps()[5]
	check(not s.button and has(s.more, "hover over the items in your bags"), "nothing, everything read: the tooltips, and the next scan: " .. tostring(s.more))
	ns.Native.UnreadProfessions = unread

	-- Each kind's button: the first step of it, where the player stands.
	local function action(o) ns.Touch() return Wc.ActionFor(o) end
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
	check(b and b.label == "Show the vendor flips", "the vendor flips: their tab")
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
	H.Opportunities, A.Posts = opps, posts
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
	check(not f:IsShown(), "no card at login")
	-- A player of the app: nothing either.
	local scan, scans = AzerothCapitalDB.scan, AzerothCapitalDB.scans
	AzerothCapitalDB.guide, AzerothCapitalDB.scan, AzerothCapitalDB.scans = nil, nil, nil
	AzerothCapitalAppData = { version = 3, generated = mock.now, market = "eu/normal/alliance", prices = {}, crafts = {}, shopping = {}, posts = {}, deals = {}, notices = {} }
	ns.Touch()
	check(not Wc.Active(), "the app's data: no welcome")
	mock.fire("PLAYER_LOGIN")
	check(not f:IsShown(), "no card at login")
	-- Asked for, it shows all the same, the prices the app's.
	ns.Command("start")
	local c = card()
	check(f:IsShown() and c.rows[3].done and c.rows[3].lines[1] == "prices from the desktop app" and not f.app:IsShown(), "asked: the steps, the app's prices, no app offered: " .. joined(c.rows[3].lines))
	f:Hide()
	AzerothCapitalAppData = nil
	AzerothCapitalDB.scan, AzerothCapitalDB.scans = scan, scans
	ns.Touch()
end

-- ----------------------------------------------------------- in Italian
do
	ns.SetLanguage("it")
	AzerothCapitalDB.guide = nil
	local scan = AzerothCapitalDB.scan
	AzerothCapitalDB.scan, AzerothCapitalDB.scans = nil, nil
	ns.Touch()
	ns.Command("inizia")
	local c = card()
	check(c.title == "AZEROTH CAPITAL · PER COMINCIARE" and c.rows[1].lines[1] == "Liraen, livello 38 · EU · Normale · Alleanza" and c.rows[2].lines[1] == "Alchimia 165, Erbalismo 170",
		"in Italian: " .. joined({ c.title, c.rows[1].lines[1], c.rows[2].lines[1] }))
	check(c.rows[4].title == "4. Scegli un obiettivo" and c.rows[5].title == "5. La tua prima opportunità" and has(c.rows[5].lines[1], "con i prezzi della casa d'aste"), "4. and 5. in Italian: " .. joined(c.rows[5].lines))
	f:Hide()
	AzerothCapitalDB.scan = scan
	ns.SetLanguage("en")
	ns.Touch()
end

-- ------------------------------------------ the first ten minutes: a goal
-- A new character, far from an auction house: the goal is chosen from the
-- card's chips (two clicks), and the first step is the goal's: with
-- nothing measured yet, «farm here 10 minutes», said as it is, with the
-- way to the spot. Today then is the home, whose one action is that step.
-- The welcome is over once there are prices too.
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
	local G, H = ns.Goal, ns.Home
	local money = mock.player.money
	mock.player.money = 1
	AzerothCapitalDB.guide = nil
	local scan, scans = AzerothCapitalDB.scan, AzerothCapitalDB.scans
	AzerothCapitalDB.scan, AzerothCapitalDB.scans = nil, nil
	-- (Asked before, when this client had no way to load it.)
	ns.World.state = nil
	ns.World.Ensure()
	ns.Touch()
	ns.Command("start")
	local function chips(list)
		local out = {}
		for _, b in ipairs(list) do if b:IsShown() then out[#out + 1] = b.label:GetText() end end
		return table.concat(out, " ")
	end
	local function chip(list, label)
		-- (Under level 40, 100g is the riding training's too: "100g mount".)
		for _, b in ipairs(list) do if b:IsShown() and (b.label:GetText() == label or b.label:GetText() == label .. " mount") then return b end end
	end
	local c = card()
	check(f:IsShown() and Wc.Active() and Wc.TodayFirst() and not c.rows[4].done and c.rows[4].title == "4. Choose a goal", "the welcome under way, the goal to choose")
	check(chips(f.amounts) == "10g 50g 100g mount 250g 500g" and chips(f.spans) == "1 week 2 weeks 1 month", "its chips on the card: the amounts, the deadlines: " .. chips(f.amounts) .. " / " .. chips(f.spans))
	for _, b in ipairs(f.amounts) do seen[#seen + 1] = tostring(b.label:GetText()) end
	for _, b in ipairs(f.spans) do seen[#seen + 1] = tostring(b.label:GetText()) end
	-- Today, the first time: the five steps, and the same chips under them.
	T.ShowTab("today")
	local today = T.panes.today
	check(today.steps[5].text:IsShown() and today.goal:IsShown() and today.goal.words.goal:GetText() == "Goal:" and not today.hero:IsShown(),
		"Today the first time: the steps, and the goal's chips under them")
	-- Two clicks.
	chip(f.amounts, "100g"):Click()
	check(G.Get() == nil and chip(f.amounts, "100g").on:IsShown(), "the first click: the amount chosen")
	chip(f.spans, "1 week"):Click()
	local goal = G.Get()
	check(goal and goal.target == 1000000 and goal.days == 7 and goal.chip == "usual", "the second: 100g in a week, at the usual play time")
	c = card()
	check(c.rows[4].done and has(c.rows[4].lines[1], "100g by ") and has(c.rows[4].lines[1], "farm 10 minutes and I'll tell you the odds") and c.rows[4].lines[2] == "change it any time in Today"
		and chips(f.amounts) == "" and chips(f.spans) == "", "4. ticked: the goal in one line, honest about the odds; the chips gone: " .. joined(c.rows[4].lines))
	check(c.rows[5].title == "5. Your first step" and has(c.rows[5].lines[1], "Measure: ") and has(c.rows[5].lines[1], "for 10 min, then I'll tell you what it pays")
		and has(joined(c.rows[5].lines), "not measured yet"), "5. the honest first step: farm here 10 minutes: " .. joined(c.rows[5].lines))
	check(c.rows[5].button == "Take me there", "with the way to the spot: " .. tostring(c.rows[5].button))
	check(not c.rows[5].done and Wc.Active() and not (AzerothCapitalDB.guide or {}).done and not f.after:IsShown(), "no prices yet: the welcome goes on (the first scan brings it back)")
	-- Its button: the way set, noted.
	mock.userWaypoint = nil
	f.rows[5].button:Click()
	check(mock.userWaypoint ~= nil and AzerothCapitalDB.guide.acted ~= nil, "the button: the way to the spot, noted")
	-- Today is the home now: the goal's card, the step as the one action.
	T.Refresh()
	check(not Wc.TodayFirst() and today.hero:IsShown() and not today.steps[1].text:IsShown() and has(today.guideTitle:GetText(), "Measure: ")
		and today.goal:IsShown() and has(today.goal.title:GetText(), "100g by "), "Today: the goal's card and its first step: " .. strip(today.guideTitle:GetText()))
	seen[#seen + 1] = tostring(today.guideTitle:GetText())
	seen[#seen + 1] = tostring(today.goal.title:GetText())
	-- The prices come: the welcome is over, with the step on the card.
	AzerothCapitalDB.scan, AzerothCapitalDB.scans = scan, scans
	ns.Touch()
	Wc.Refresh()
	c = card()
	check(c.rows[3].done and c.rows[5].done and c.rows[5].title == "5. Your first step" and AzerothCapitalDB.guide.done ~= nil and f.after:IsShown(),
		"with prices: the welcome has done its job: " .. joined(c.rows[5].lines))
	-- Without a goal: the first opportunity, as before.
	G.Clear()
	ns.Touch()
	Wc.Refresh()
	c = card()
	check(not c.rows[4].done and c.rows[5].title == "5. Your first opportunity" and chips(f.amounts) ~= "", "no goal: the first opportunity, and the chips again: " .. c.rows[5].title)
	f:Hide()
	T.frame:Hide()
	mock.player.money = money
	ns.Touch()
end

-- The goal chosen on the card before anything loaded the world catalogue
-- (Today never drawn, as at a first login): the goal asks for it, and the
-- fifth step is the goal's first step all the same, with the way there.
do
	local G = ns.Goal
	local money = mock.player.money
	mock.player.money = 1
	AzerothCapitalDB.guide = nil
	local scan, scans = AzerothCapitalDB.scan, AzerothCapitalDB.scans
	AzerothCapitalDB.scan, AzerothCapitalDB.scans = nil, nil
	ns.World.Reset()
	ns.Home.worldAsked = nil
	ns.Touch()
	ns.Command("start")
	check(not ns.World.Loaded() and Wc.TodayFirst(), "the catalogue not loaded yet, the welcome under way")
	local function chip(list, label)
		-- (Under level 40, 100g is the riding training's too: "100g mount".)
		for _, b in ipairs(list) do if b:IsShown() and (b.label:GetText() == label or b.label:GetText() == label .. " mount") then return b end end
	end
	-- (Timers kept until run, as frames: the load is put off to them.)
	local held, after = {}, C_Timer.After
	C_Timer.After = function(_, fn) held[#held + 1] = fn end
	chip(f.amounts, "100g"):Click()
	chip(f.spans, "1 week"):Click()
	check(G.Get() ~= nil and not ns.World.Loaded() and #held > 0, "the goal set; the catalogue asked for, not loaded inside the click")
	local n = 0
	while held[1] and n < 1000 do
		table.remove(held, 1)()
		n = n + 1
	end
	C_Timer.After = after
	local c = card()
	check(ns.World.Loaded(), "the goal asked for the catalogue: loaded the frames after")
	check(c.rows[5].title == "5. Your first step" and has(c.rows[5].lines[1], "Measure: ") and c.rows[5].button == "Take me there",
		"5. drawn again by itself: the goal's first step, where to farm and the way there: " .. c.rows[5].title .. " · " .. joined(c.rows[5].lines))
	G.Clear()
	f:Hide()
	AzerothCapitalDB.scan, AzerothCapitalDB.scans = scan, scans
	mock.player.money = money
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
	check(#seen > 40, "and enough was read to say so: " .. #seen)
end

check(#mock.violations == 0, "nothing bought, posted or crafted by the addon itself")
io.write(string.format("welcome tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
