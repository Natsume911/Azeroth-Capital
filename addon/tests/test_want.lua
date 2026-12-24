-- Tests of «Voglio questo» / "I want this" (Want.lua) against the simulated
-- client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_want.lua
--
-- An item too dear says when it can be bought (its tooltip, its page, the
-- strip over the auction house), one click makes it the goal at its lowest
-- price, the target follows the price, the gold there means going to buy
-- it, and in the bags it is the player's. The goals that ended are kept,
-- with the chance given at the start, and the one reached has a line to
-- copy that names nobody.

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

C_AddOns.GetAddOnInfo = function(name)
	if name ~= "AzerothCapital_World" then return nil, nil, nil, false, "MISSING" end
	return name, "Azeroth Capital - World", "", true, "DEMAND_LOADED"
end
C_AddOns.LoadAddOn = function(name)
	if name ~= "AzerothCapital_World" then return false, "MISSING" end
	dofile("world_fixture.lua")
	return true
end
local NAMES = { [1429] = "Elwynn Forest", [1436] = "Westfall" }
C_Map.GetMapInfo = function(id) return { mapID = id, name = NAMES[id] or "?", parentMapID = 0 } end
local inBags = {}
C_Item.GetItemCount = function(id) return inBags[id] or 0 end

mock.cachedItems[15210], mock.cachedItems[2447] = true, true
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
-- (An account past its first login: Today does not open by itself.)
AzerothCapitalDB.guide = { done = 1 }
mock.fire("PLAYER_LOGIN")
mock.fire("PLAYER_ENTERING_WORLD", true, false)
local ah = mock.installBlizzardFrames()
local db = AzerothCapitalDB
db.settings.autoScan = false
db.guide = { done = mock.now }
AzerothCapitalAppData = nil
local W, G, T, A = ns.Want, ns.Goal, ns.Terminal, ns.NativeAuction
check(W and G and #ns.MissingFiles() == 0, "Want.lua loads with the others")

local GOLD = 10000
local SWORD, HERB = 15210, 2447
local guid = UnitGUID("player")
local c = db.characters[guid]
mock.player.money, mock.player.level = 1, 38
mock.position = { map = 1429, x = 0.4125, y = 0.655, name = "Elwynn Forest" }
ns.SetLanguage("en")
ns.World.Ensure()

-- The prices of the house, as the scan of the moment gives them.
local prices = { [SWORD] = 45 * GOLD, [HERB] = 30 }
local getPrice = ns.GetPrice
ns.GetPrice = function(id) if prices[id] then return prices[id], prices[id], 2 end return getPrice(id) end

local function money(v)
	mock.player.money = v
	ns.Touch()
	mock.fire("PLAYER_MONEY")
end
local function tooltip(id)
	local t = mock.newTooltip(mock.link(id))
	mock.tooltipHooks[1](t, { id = id })
	return t
end
local function lineWith(t, part)
	for _, l in ipairs(t.lines) do if has(l, part) then return l end end
	return nil
end
local function paced(perKill)
	c.farm = { s = { { m = 1429, at = mock.now - 4000, e = mock.now - 2600, s = 1392, c = 0, k = perKill, src = { c990701 = perKill .. ";0;" } } },
		t = { c990701 = perKill .. ";1392;1;0;" .. mock.now .. ";" } }
	ns.Touch()
	W.Forget()
end

-- ------------------------------------------------ nothing measured yet
do
	check(W.Reach(45 * GOLD) == nil and W.When(SWORD) == nil, "no pace measured: no day is said")
	check(lineWith(tooltip(SWORD), "At your pace") == nil, "nor in its tooltip")
	check(W.Can(SWORD) and W.Offer(SWORD) and not W.Offer(999999), "it can be the goal all the same; what has no price cannot")
	inBags[SWORD] = 1
	check(W.Can(SWORD) and not W.Offer(SWORD), "one in the bags: not offered (its page says what to do with it)")
	inBags[SWORD] = nil
	check(W.Span(45 * GOLD) == 14, "with no pace: two weeks")
end

-- ------------------------------------------------ when it can be bought
do
	paced(23)
	local d = W.Reach(45 * GOLD)
	check(type(d) == "number" and d >= 1, "measured: the day the gold makes it: " .. tostring(d))
	check(W.Reach(1) == 0, "what the gold pays now: today")
	local before = 0
	for _, g in ipairs({ 1, 2, 5, 10, 20, 45, 100 }) do
		local x = W.Reach(g * GOLD)
		check(x >= before, "dearer is never sooner: " .. g .. "g in " .. x)
		before = x
	end
	check(W.Reach(19000 * GOLD) == W.FAR, "out of the days looked at: far")
	check(has(W.DaysText(W.FAR, "it"), "in più di 4 mesi") and W.DaysText(1, "en") == "tomorrow" and W.DaysText(9, "en") == "in about 9 days" and W.DaysText(20, "en") == "in about 3 weeks"
		and W.DaysText(90, "it") == "in circa 3 mesi", "the days in words")
	local when = W.When(SWORD)
	check(has(when, "At your pace you can buy it "), "said of the item: " .. tostring(when))
	if d >= 2 then check(lineWith(tooltip(SWORD), "At your pace") ~= nil, "in its tooltip") end
	check(lineWith(tooltip(HERB), "At your pace") == nil, "never in a herb's")
	inBags[SWORD] = 1
	check(lineWith(tooltip(SWORD), "At your pace") == nil, "nor of what is in the bags")
	inBags[SWORD] = nil
	money(50 * GOLD)
	check(W.When(SWORD) == nil and not W.Can(SWORD), "with the gold: nothing to say")
	local done, why = W.Set(SWORD)
	check(done == false and has(why, "You have the gold already"), "and no goal to make of it: " .. tostring(why))
	done, why = W.Set(999999)
	check(done == false and has(why, "I don't know its price"), "a price not known: says to search it: " .. tostring(why))
	money(1)
	W.Forget()
end

-- ------------------------------------- the tooltip does no work of its own
do
	local ladders, ladder = 0, G.Ladder
	G.Ladder = function(i) ladders = ladders + 1 return ladder(i) end
	W.Reach(45 * GOLD)
	ladders = 0
	for _ = 1, 50 do tooltip(SWORD) end
	check(ladders == 0, "fifty tooltips: the path is worked out once and read: " .. ladders)
	G.Ladder = ladder
end

-- ------------------------------------------------ one click: the goal
do
	local span = W.Span(45 * GOLD)
	T.ShowItem(SWORD)
	local p = T.panes.market
	check(p.want:IsShown() and p.want:GetText() == "I want this" and has(p.notes[1]:GetText(), "At your pace"), "its page: the line and the button: " .. tostring(p.notes[1]:GetText()))
	p.want:Click()
	local g = G.Get()
	check(g and g.item == SWORD and g.target == 45 * GOLD and g.days == span, "the click: its price is the target, a deadline the pace makes")
	check(c.goal.i == SWORD and c.goal.g0 == 1 and c.goal.d0 ~= nil, "saved, with the gold it started from")
	check(G.Name(g) == "Raider Shortsword (45g)", "its name: " .. G.Name(g))
	local card = G.Card()
	check(has(card.title, "Raider Shortsword (45g) by "), "the card names it: " .. card.title)
	check(card.odds and card.odds.measurable and c.goal.p0 == math.floor(card.odds.p * 100 + 0.5), "the first chance said is kept: " .. tostring(c.goal.p0))
	check(has(W.When(SWORD), "Your goal: "), "its tooltip says the goal's chance: " .. tostring(W.When(SWORD)))
	check(lineWith(tooltip(SWORD), "Your goal: ") ~= nil, "in the tooltip")
	T.ShowItem(SWORD)
	check(not p.want:IsShown() and not W.Offer(SWORD), "no offer of what is the goal already")
	check(has(G.Lines("en")[1], "Raider Shortsword (45g)"), "/ac goal names it: " .. G.Lines("en")[1])
	-- Another time a day: the item stays.
	T.ShowTab("today")
	G.Set(g.target, g.days, "long", g.item)
	check(c.goal.i == SWORD and c.goal.chip == "long" and c.goal.g0 == 1 and c.goal.p0 ~= nil, "the play time changed: the same goal")
	G.Set(g.target, g.days, "usual", g.item)
end

-- ------------------------------------------------ the price moves
do
	local at = c.goal.at
	prices[SWORD] = 46 * GOLD
	check(not W.Follow(c) and c.goal.t == 45 * GOLD, "within a twentieth: the target stays")
	prices[SWORD] = 60 * GOLD
	check(W.Follow(c) and c.goal.t == 60 * GOLD and c.goal.t0 == 45 * GOLD and c.goal.at == at, "past it: the target follows, the deadline stays")
	local card = G.Card()
	check(card.moved == "Its price moved: 60g, it was 45g when you chose it.", "said on the card: " .. tostring(card.moved))
	prices[SWORD] = nil
	check(not W.Follow(c) and c.goal.t == 60 * GOLD, "no price now: nothing moves")
	prices[SWORD] = 45 * GOLD
	W.Follow(c)
	check(c.goal.t == 45 * GOLD and G.Card().moved == nil, "back where it was: nothing to say")
end

-- ------------------------------------------------ reached, bought
do
	mock.now = mock.now + 5 * 86400 + 3600
	money(45 * GOLD)
	check(c.goal.done and c.goal.kept and #c.goals == 1, "the gold is there: reached, kept: " .. tostring(c.goals and c.goals[1]))
	local card = G.Card()
	check(card.state == "achieved" and card.buy == SWORD and card.title == "You have the gold for Raider Shortsword (45g): now buy it.", "now buy it: " .. card.title)
	-- The one action is to go and buy it, before what would spend that gold.
	ns.Touch()
	local hero = ns.Home.Hero()
	check(hero.kind == "want" and hero.title == "Buy Raider Shortsword (45g)" and hero.item == SWORD and hero.button and has(hero.button.label, "Take me there"), "the one action buys it: " .. tostring(hero.title))
	T.ShowTab("today")
	T.Refresh()
	local g = T.panes.today.goal
	check(g.buy:IsShown() and g.buy:GetText() == "Buy it" and g.share:IsShown(), "with its button, and the line to share")
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	g.buy:Click()
	check(ah.selected == SWORD, "the button opens its page at the auction house, the purchase stays the player's")
	ah.selected = nil
	ns.Touch()
	hero = ns.Home.Hero()
	check(hero.kind == "want" and hero.button.kind == "action" and hero.button.run() and ah.selected == SWORD, "at the auction house its button opens the same page")
	-- Bought.
	inBags[SWORD] = 1
	money(2 * GOLD)
	card = G.Card()
	check(card.state == "achieved" and card.title == "It's yours: Raider Shortsword (45g)", "in the bags: it's yours: " .. card.title)
	check(#c.goals == 1 and G.Steps() == nil, "kept once, no steps left")
	local s = W.ShareText(W.LastReached(), "en")
	check(s == "From 1c to 45g in 6 days, for Raider Shortsword. WoW Forever, Azeroth Capital: azerothcapital.com" or has(s, "From 1c to 45g in 6 days"), "the line to copy: " .. s)
	check(not has(s, c.name or "Liraen") and not has(s, GetRealmName and GetRealmName() or "?"), "it names nobody")
	check(W.RecordText() == nil, "one goal is no record yet")
end

-- ------------------------------------------------ the record
do
	inBags[SWORD] = nil
	-- A goal whose time ran out.
	G.Set(100 * GOLD, 7, "usual")
	check(c.goal.i == nil and c.goal.g0 == 2 * GOLD and not c.goal.done and #c.goals == 1, "the next one starts from the gold of now")
	G.Card()
	mock.now = mock.now + 8 * 86400
	check(W.Check() and #c.goals == 2, "its deadline passed: kept")
	check(not W.Check() and #c.goals == 2, "once")
	check(has(G.Card("en").record, "Your goals: 1 of 2 reached"), "the record on the card: " .. tostring(G.Card("en").record))
	check(has(W.RecordText("it"), "I tuoi obiettivi: 1 raggiunti su 2"), "in Italian: " .. tostring(W.RecordText("it")))
	-- One changed at once was only being chosen; one after a day is kept as dropped.
	G.Set(250 * GOLD, 7, "usual")
	G.Set(500 * GOLD, 7, "usual")
	check(#c.goals == 2, "changed at once: not kept")
	mock.now = mock.now + 2 * 86400
	G.Clear()
	check(#c.goals == 3 and has(W.RecordText("en"), "(1 dropped before the end)"), "cleared after two days: counted apart: " .. W.RecordText("en"))
	local r = W.Record()
	check(r.ended == 2 and r.reached == 1 and r.dropped == 1, "1 of 2, and one dropped")
	local lines = W.Lines("en")
	check(#lines == 4 and has(lines[2], "dropped after 2 days") and has(lines[3], "not reached in 7 days") and has(lines[4], "reached in 6 days"), "/ac goal history, the newest first: " .. table.concat(lines, " | "))
	mock.printed = {}
	ns.Command("goal history")
	check(has(table.concat(mock.printed, "\n"), "not reached in 7 days"), "by the command")
end

-- ------------------------------------------------ what is not known is not made up
do
	-- A goal of a version before this one, set days ago.
	c.goal = { t = 20 * GOLD, d = 14, chip = "usual", at = mock.now - 5 * 86400 }
	ns.Touch()
	money(3 * GOLD)
	W.Check()
	check(c.goal.g0 == false and c.goal.p0 == false, "its start is not known: not made up")
	G.Card()
	check(c.goal.p0 == false, "nor the chance at the start")
	money(21 * GOLD)
	local e = W.LastReached()
	check(e and e.target == 20 * GOLD and e.gold == nil and e.p == nil and has(W.ShareText(e, "en"), "20g in 5 days"), "reached: told without them: " .. tostring(W.ShareText(e, "en")))
	-- Damaged entries: left out, never an error.
	c.goals[#c.goals + 1] = "x:y:z"
	c.goals[#c.goals + 1] = 7
	local n = #W.Past()
	check(n == 4, "damaged entries are left out: " .. n)
	-- At most W.MAX.
	for i = 1, 60 do
		c.goal = { t = i * GOLD, d = 7, chip = "usual", at = mock.now, g0 = 1, d0 = 0, s0 = 0 }
		W.Keep(c, "m")
	end
	check(#c.goals == W.MAX, "at most " .. W.MAX .. ": " .. #c.goals)
	mock.now = mock.now + 401 * 86400
	check(#W.Past() == 0, "and 400 days")
end

-- ------------------------------------------------ at the auction house
do
	c.goal, c.goals = nil, nil
	money(1)
	paced(23)
	ah:Show()
	mock.fire("AUCTION_HOUSE_SHOW")
	ah:SelectBrowseResult({ itemKey = { itemID = SWORD } })
	A.RefreshChips()
	local b
	b = A.special.want
	check(A.page == SWORD and b and b:IsShown() and A.bar:IsShown(), "an item's page too dear: the strip offers it")
	if b then
		b:Click()
		check(G.Get() and G.Get().item == SWORD, "one click: the goal")
		A.RefreshChips()
		check(not b:IsShown(), "and the offer goes")
	end
	-- By the command, with a link.
	G.Clear()
	mock.printed = {}
	ns.Command("goal " .. mock.link(SWORD))
	check(G.Get() and G.Get().item == SWORD and has(table.concat(mock.printed, "\n"), "Raider Shortsword (45g)"), "/ac goal and a link: " .. table.concat(mock.printed, " | "))
end

-- ------------------------------------------------ the riding training
do
	G.Clear()
	mock.player.level = 20
	local function hundred()
		for _, a in ipairs(G.Presets("en").amounts) do if a.value == 100 * GOLD then return a end end
	end
	check(hundred().label == "100g mount" and has(hundred().tip, "the riding trainer says the exact price"), "under level 40: the 100g is the mount's")
	mock.player.level = 45
	check(hundred().label == "100g" and hundred().tip == nil, "from 40 on: an amount")
end

io.write(string.format("want tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
