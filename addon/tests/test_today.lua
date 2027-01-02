-- Tests of «Make me gold» (Home.lua's one action and ranking, the
-- terminal's Today and Professions views, Hud.lua's next-step bar,
-- Theme.lua's two styles) against the simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_today.lua
--
-- The ranking with the farm spots of the world catalogue (a measured pace
-- ranked in the same unit as every source, a spot not measured said so and
-- never given a figure), the chips; the one action's choice (where the
-- player stands, the app's plan, the best opportunity, the guide's step,
-- all done) and its button; the next-step bar (off until asked, hidden in
-- combat and in instances, its button, the key that closes every window);
-- the styles switched live; the professions' cards from the path to 300;
-- the tabs merged.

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
local function joined(t) return table.concat(t or {}, " / ") end

-- The world catalogue's pack, loadable on demand (as test_world.lua).
local loads = 0
C_AddOns.GetAddOnInfo = function(name)
	if name ~= "AzerothCapital_World" then return nil, nil, nil, false, "MISSING" end
	return name, "Azeroth Capital - World", "", true, "DEMAND_LOADED"
end
C_AddOns.LoadAddOn = function(name)
	if name ~= "AzerothCapital_World" then return false, "MISSING" end
	loads = loads + 1
	dofile("world_fixture.lua")
	return true
end
local inside, fighting = false, false
function IsInInstance() return inside, inside and "party" or "none" end
function InCombatLockdown() return fighting end
local NAMES = { [1429] = "Elwynn Forest", [1436] = "Westfall" }
C_Map.GetMapInfo = function(id) return { mapID = id, name = NAMES[id] or "?", parentMapID = 0 } end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
-- (A few seconds after the login the folder loads for its starting prices,
-- without the app's data: test_pack.lua. Here that wait never ends.)
local soon = C_Timer.After
C_Timer.After = function(s, f) if s ~= ns.Pack.WAIT then soon(s, f) end end
mock.fire("PLAYER_LOGIN")
C_Timer.After = soon
local db = AzerothCapitalDB
db.settings.autoScan = false
db.guide = { done = mock.now }
-- (The goal's invitation on Today is put away here: its card, its steps
-- and the rows they leave the list are test_goalui.lua's.)
db.settings.goalInvite = false
AzerothCapitalAppData = nil
local H, T, S, W, F, Th, U, O = ns.Home, ns.Terminal, ns.Session, ns.World, ns.Farming, ns.Theme, ns.Hud, ns.Options
check(H and T and S and W and F and Th and U and #ns.MissingFiles() == 0, "the files load, Theme.lua and Hud.lua with them")
mock.position = { map = 1429, x = 0.4125, y = 0.655, name = "Elwynn Forest" }
local guid = UnitGUID("player")

-- --------------------------------------------- the ranking: farm spots
-- Here only the player's pace measured on a spot gives its gold an hour (a
-- typical pace, or the one of other spots: test_firstminute.lua).
do
	local spots = ns.World.FarmSpots
	ns.World.FarmSpots = function(...)
		local list = spots(...)
		for _, spot in ipairs(list or {}) do if spot.basis ~= "here" then spot.hour, spot.basis, spot.low, spot.high, spot.travel = nil, nil, nil, nil, nil end end
		return list
	end
end
do
	check(not W.Loaded() and #H.Ranking("farm") == 0, "the world catalogue not loaded yet: no farm row, none made up")
	check(has(T.EmptyText("farm"), "si carica"), "the Farm chip says it is loading: " .. T.EmptyText("farm"))
	-- Today asks for it once: loaded, out of combat, put off.
	T.ShowTab("today")
	check(W.Loaded() and loads == 1, "Today drawn: the catalogue loaded once")
	T.Refresh()
	check(loads == 1, "and only once")
	-- No pace measured on any spot: the rows say so, without a figure.
	ns.Touch()
	local farm = H.Ranking("farm", 10)
	check(#farm >= 3, "the spots of the character's level, here and nearby: " .. #farm)
	local wolf
	for _, o in ipairs(farm) do
		check(o.kind == "farm" and o.rate == nil and o.gold == nil and has(o.why, "farma qui 10 minuti e ti dico quanto rende") and not has(o.why, "ritmo non misurato"),
			"no pace, no figure, and what to do for one in plain words: " .. tostring(o.what) .. " · " .. tostring(o.why))
		if o.farm == "c990701" then wolf = o end
	end
	check(wolf and has(wolf.what, "Farma Demo Wolf") and has(wolf.where, "Elwynn Forest 40.0, 60.0") and has(wolf.why, "a uccisione"), "the wolf's row: " .. tostring(wolf and wolf.what))
	check(#H.Opportunities(20) == 0 or H.Opportunities(20)[1].kind ~= "farm", "a spot with no figure is never among the ranked opportunities")
	local all = H.Ranking("all", 20)
	local extras = 0
	for _, o in ipairs(all) do if o.kind == "farm" then extras = extras + 1 end end
	check(extras == 2, "under All, at most two rows without a figure: " .. extras)
	check(#H.Ranking("craft", 20) == 0 or H.Ranking("craft", 20)[1].kind ~= "farm", "the Craft chip has no farm row")

	-- The player's own pace on the wolf: 23 kills in 1,392 active seconds.
	db.characters[guid].farm = { s = { { m = 1429, at = mock.now - 4000, e = mock.now - 2600, s = 1392, c = 18745, k = 23, src = { c990701 = "23;18745;" } } }, t = { c990701 = "23;1392;1;18745;" .. mock.now .. ";" } }
	ns.Touch()
	local hour = W.OwnPace("c990701").hour
	check(hour and hour == math.floor(math.floor((23 * 815 + 30 * W.KillValue("c990701").per_kill) / 53 + 0.5) * 23 * 3600 / 1392 + 0.5), "the wolf's gold an hour at the player's pace: " .. tostring(hour))
	local measured
	for _, o in ipairs(H.Opportunities(20)) do if o.kind == "farm" then measured = o end end
	check(measured and measured.farm == "c990701", "measured: ranked among the opportunities")
	-- The same unit as every source: what H.FARM_MINUTES of farming make,
	-- the way there counted (the spot on this map: a short way).
	local minutes = H.FARM_MINUTES + H.TRAVEL.near
	check(measured and math.abs(measured.gold - hour * H.FARM_MINUTES / 60) < 1e-6 and math.abs(measured.minutes - minutes) < 1e-6,
		"its gold and minutes: " .. tostring(measured and measured.gold) .. " in " .. tostring(measured and measured.minutes))
	check(measured and math.abs(measured.rate - measured.gold * 60 / minutes) < 1e-6 and measured.sale == 1, "ranked by H.Rate, like the others")
	check(measured and has(measured.why, "il tuo ritmo: 59 uccisioni l'ora"), "why: the pace: " .. tostring(measured and measured.why))
	-- The card at the top: the figure alone, "an hour" in the line under it.
	local card = T.StatCards()[2]
	check(card.label == "Resa migliore adesso" and not has(card.figure, "ora") and H.RateWords(measured) == H.RateFigure(measured) .. "/ora" and card.sub == "all'ora, la prima della lista",
		"the card of the best pay: " .. tostring(card.figure) .. " · " .. tostring(card.sub))
	check(H.SureText(measured) == "ritmo da 1 sessione", "how sure: the sessions its pace is from")
	-- Its button: the way there.
	local a = H.Action(measured)
	check(a and a.kind == "action" and a.label == "Portami lì" and a.short == "Vai", "its button: Take me there")
	mock.userWaypoint = nil
	a.run()
	check(mock.userWaypoint and mock.userWaypoint.map == 1429, "the way there: the game's pin on the spot")
	check(ns.Meter.Shown() and H.Hero().source == "trip", "and it stays on screen until it is farmed (test_meter.lua)")
	ns.Meter.Stop()
	-- The chips.
	local function kinds(list)
		local out = {}
		for _, o in ipairs(list) do out[o.kind] = true end
		return out
	end
	check(kinds(H.Ranking("farm", 20)).farm and not kinds(H.Ranking("trade", 20)).farm and not kinds(H.Ranking("craft", 20)).farm, "Farm only under Farm and All")
	-- On Today: the rows, the gold an hour in big figures, the button.
	T.Refresh()
	local p = T.panes.today
	local row
	for _, b in ipairs(p.opps.rows) do if b:IsShown() and b.o and b.o.farm == "c990701" and b.o.rate then row = b end end
	check(row and has(row.rate:GetText(), "/ora") and has(row.right:GetText(), "~") and row.go:IsShown() and row.go:GetText() == "Vai", "Today's row: " .. tostring(row and row.rate:GetText()))
	check(row and has(joined(row.tip), "l'ora del tuo tempo"), "the sum on hover")
	T.SetFilter("farm")
	local shown = 0
	for _, b in ipairs(p.opps.rows) do if b:IsShown() then shown = shown + 1 end end
	check(T.filter == "farm" and shown >= 3 and p.chips[2].on:IsShown() and not p.chips[1].on:IsShown(), "the Farm chip: its rows, chosen in gold: " .. shown)
	local unmeasured
	for _, b in ipairs(p.opps.rows) do if b:IsShown() and b.o and not b.o.rate then unmeasured = b end end
	check(unmeasured and has(unmeasured.rate:GetText(), "—") and unmeasured.right:GetText() == "" and has(joined(unmeasured.tip), "non ne inventa"), "a row with no figure: a dash, and why on hover")
	T.SetFilter("all")
end

-- ----------------------------------------------------- the one action
do
	-- Away from the auction house.
	AuctionHouseFrame:Hide()
	local next, opps, placeFor = S.Next, H.Opportunities, S.PlaceFor
	local said
	local function guide(n) said = n S.Next = function() return said end end
	local list = {}
	H.Opportunities = function() return list end
	S.PlaceFor = function(kind) return kind == "auction" and { k = "auction", map = 1453, x = 61, y = 70 } or nil end
	local good = { kind = "deal", what = "5× Peacebloom: occasione", where = "casa d'aste · fino a 90c l'uno", why = "sotto il prezzo solito", gold = 5000, expected = 2500,
		rate = 30000, sale = 0.5, minutes = 5, item = 2447, cost = 450, click = function() end }
	list = {
		{ kind = "path", what = "a stretch of a path", gold = 50000, expected = 50000, rate = 9e9 },
		{ kind = "deal", what = "too dear", gold = 50000, expected = 25000, rate = 8e9, cost = 1e9 },
		{ kind = "deal", what = "under a silver", gold = 60, expected = 60, rate = 7e9 },
		good,
	}
	-- 1. Where the player stands: the guide's step there, the key's button.
	guide({ title = "Metti all'asta 1 oggetto", button = { kind = "key", label = "Avanti alla casa d'aste" }, task = { key = "sell", place = "auction" } })
	local hero = H.Hero()
	check(hero.source == "guide" and hero.title == "Metti all'asta 1 oggetto" and hero.button.kind == "guide" and hero.button.key, "at the auction house: its step, the key's button")
	-- 2. The app's plan: its first step.
	guide({ title = "Crea 5 Elixir", button = { kind = "go", label = "Portami lì" }, task = { key = "plan", place = "auction" } })
	check(H.Hero().source == "guide", "the app's plan: its first step")
	check(H.Hero().figures == nil and H.Hero().rate == nil, "no figure from the app: none made up")
	-- With what the app expects it to add: that figure, the list's minutes
	-- for the same work and the gold an hour, as an opportunity's (no word
	-- on how sure: the app's figure is its expectation already); the line
	-- under it says where it comes from, the figure once.
	guide({ title = "Crea 5× Minor Healing Potion", detail = "|cffb3a998Dal piano dell'app · guadagno previsto circa 60s|r", brief = "|cffb3a998Dal piano dell'app|r",
		button = { kind = "open", label = "Apri Alchimia", prof = "Alchimia" },
		task = { key = "plan", kind = "craft", place = "craft", spell = 2330, n = 5, gain = 6000, brief = "Dal piano dell'app", title = "Crea 5× Minor Healing Potion" } })
	local plan = H.Hero()
	local minutes = H.Minutes(H.PlanLegs(said.task), S.at, H.CurrentMap())
	check(plan.source == "guide" and plan.gold == 6000 and plan.minutes == minutes and math.abs(plan.rate - 6000 * 60 / minutes) < 0.001,
		"the plan's step: the app's figure, the list's minutes for a craft, the gold an hour: " .. tostring(plan.minutes) .. " " .. tostring(plan.rate))
	check(has(plan.figures, "Circa ") and has(plan.figures, ns.Signed(6000)) and has(plan.figures, H.MinutesText(minutes)) and not has(plan.figures, "probabil") and not has(plan.figures, "incerto"),
		"its figures line: " .. tostring(plan.figures))
	check(plan.detail == said.brief and has(joined(plan.tip), "l'ora del tuo tempo"), "the line under it without the figure, the sum on hover: " .. tostring(plan.detail))
	-- The same on the card and on the bar; one colour for the title.
	T.ShowTab("today")
	local card = T.panes.today
	check(has(card.heroFigures:GetText(), ns.Signed(6000)) and has(card.heroFigures:GetText(), "/ora") and card.guideTitle:GetText():sub(1, 10) == Th.X.white,
		"Today's card: the figures, the title in the window's ink: " .. tostring(card.heroFigures:GetText()) .. " | " .. tostring(card.guideTitle:GetText()))
	local _, barLine = U.Lines(plan)
	check(has(barLine, ns.Signed(6000)) and has(barLine, H.MinutesText(minutes)) and has(barLine, "/ora"), "the bar: the same figures: " .. tostring(barLine))
	T.frame:Hide()
	-- Each kind of step, the work the list counts for it; a kind it has no
	-- row like, no minutes and so no figure.
	for _, k in ipairs({ "craft", "cooldown", "flip", "disenchant", "carry", "resale", "sell" }) do
		check(type(H.PlanLegs({ kind = k, n = 3, place = "auction" })) == "table", "the work of a " .. k .. " step")
	end
	said.task = { key = "plan", kind = "mystery", gain = 6000, brief = "Dal piano dell'app" }
	check(H.PlanLegs(said.task) == nil and H.Hero().figures == nil and H.Hero().rate == nil, "a kind of step the list does not know: no figure")
	-- 3. Elsewhere, without the app: the best of the list that qualifies.
	guide({ title = "Prendi 1 oggetto dalla banca", button = { kind = "go", label = "Portami lì" }, task = { key = "bank", place = "bank" } })
	hero = H.Hero()
	check(hero.source == "opportunity" and hero.o == good and hero.title == good.what, "the best opportunity: never a path, what the gold cannot pay or under a silver: " .. tostring(hero.title))
	check(hero.gold == good.gold and hero.minutes == good.minutes and hero.rate == good.rate, "its figures on the one action, as the plan's")
	check(has(hero.figures, "Circa ") and has(hero.figures, "~5 min") and has(hero.figures, "incerto"), "what, about how much, how long, how sure: " .. tostring(hero.figures))
	check(hero.detail == "casa d'aste · fino a 90c l'uno · sotto il prezzo solito", "where and why: " .. tostring(hero.detail))
	check(hero.button.kind == "action" and hero.button.label == "Portami lì", "its button: away from the auction house, the way there")
	-- With the app's data fresh: the plan's order.
	AzerothCapitalAppData = { version = 2, generated = mock.now - 600, market = ns.Scan.Market(), prices = {}, crafts = {}, shopping = {}, posts = {} }
	check(H.Hero().source == "guide", "the app's data fresh: the guide's step of its plan")
	AzerothCapitalAppData.generated = mock.now - 20 * 3600
	check(H.Hero().source == "opportunity", "old: the best opportunity again")
	AzerothCapitalAppData = nil
	-- On Today: the card, its figures, its button; a press runs it.
	T.ShowTab("today")
	local p = T.panes.today
	check(p.hero:IsShown() and has(p.guideTitle:GetText(), good.what) and p.guideTitle:GetText():sub(1, 10) == Th.X.white and has(p.heroFigures:GetText(), "/ora") and p.guideButton:IsShown() and p.guideButton:GetText() == "Portami lì",
		"Today's card: " .. tostring(p.guideTitle:GetText()) .. " | " .. tostring(p.heroFigures:GetText()))
	local went
	local go = ns.Places.Go
	ns.Places.Go = function(place) went = place return true end
	p.guideButton:Click()
	check(went and went.map == 1453, "its button: the way to the auction house")
	ns.Places.Go = go
	-- 4. Nothing qualifies: the guide's step.
	list = { list[1] }
	ns.Touch()
	hero = H.Hero()
	check(hero.source == "guide" and hero.title == "Prendi 1 oggetto dalla banca", "nothing qualifies: the guide's step")
	-- 5. Nothing at all: all done.
	guide({ title = "Tutto fatto per oggi", done = true, button = { kind = "none" } })
	hero = H.Hero()
	check(hero.source == "done" and hero.button.kind == "none", "nothing left: all done")
	-- The guide's own button: the key's action at the auction house, else
	-- the Next line's (S.Press), never a window of the addon's.
	local nativeNext, presses = ns.Native.Next, 0
	ns.Native.Next = function() presses = presses + 1 return "search" end
	check(H.Press({ button = { kind = "guide", key = true } }) and presses == 1, "the key's own action")
	local press, direct = S.Press, 0
	S.Press = function() direct = direct + 1 end
	check(H.Press({ button = { kind = "guide" } }) and direct == 1, "the Next line's action")
	S.Press = press
	ns.Native.Next = nativeNext
	fighting = true
	check(not H.Press({ button = { kind = "action", run = function() return true end } }), "nothing in combat")
	fighting = false
	-- A craft: the profession opened by a secure button, the recipe picked
	-- once its window opens.
	local craft = { kind = "craft", what = "Crea 3 Minor Healing Potion", where = "Alchimia", why = "nel piano", gold = 3000, expected = 3000, rate = 20000, minutes = 9, spell = 2330, prof = "Alchimia", sale = 1 }
	list = { craft }
	guide({ title = "Prendi 1 oggetto dalla banca", button = { kind = "go", label = "Portami lì" }, task = { key = "bank", place = "bank" } })
	ns.Touch()
	T.Refresh()
	check(p.guideOpen:IsShown() and not p.guideButton:IsShown() and p.guideOpen:GetText() == "Apri Alchimia" and p.guideOpen.spell == 2330, "a craft: Open Alchemy, a secure button, with its recipe")
	local picked
	local pick = ns.NativeCraft.Pick
	ns.NativeCraft.Pick = function(spell) picked = spell return true end
	p.guideOpen.PostClick(p.guideOpen)
	check(H.pick and H.pick.spell == 2330, "clicked: the recipe to pick once the window opens")
	mock.fire("TRADE_SKILL_SHOW")
	check(picked == 2330 and H.pick == nil, "the window opened: the recipe picked")
	H.PickOnOpen(2330)
	mock.now = mock.now + H.PICK_SECONDS + 1
	picked = nil
	mock.fire("TRADE_SKILL_SHOW")
	check(picked == nil and H.pick == nil, "a window opened long after: nothing picked")
	ns.NativeCraft.Pick = pick
	mock.fire("TRADE_SKILL_CLOSE")
	S.Next, H.Opportunities, S.PlaceFor = next, opps, placeFor
	ns.Touch()
	T.frame:Hide()
end

-- ------------------------------------------------------ the next-step bar
do
	check(not U.On() and _G.AzerothCapitalStepBar == nil, "off until the player asks: not even built")
	local frames = #mock.frames
	mock.fire("BAG_UPDATE_DELAYED")
	mock.fire("PLAYER_REGEN_ENABLED")
	check(_G.AzerothCapitalStepBar == nil and #mock.frames == frames, "events do not build it while it is off")
	local next = S.Next
	local ran = 0
	S.Next = function() return { title = "Prendi 1 oggetto dalla banca", button = { kind = "go", label = "Portami lì" }, task = { key = "bank", place = "bank" } } end
	local opps = H.Opportunities
	local o = { kind = "farm", what = "Farma Demo Wolf", where = "Elwynn Forest", why = "il tuo ritmo", gold = 50000, expected = 50000, rate = 90000, minutes = 33, sale = 1,
		spot = { map = 1429, x = 40, y = 60 } }
	H.Opportunities = function() return { o } end
	local go = ns.Places.Go
	ns.Places.Go = function() ran = ran + 1 return true end
	-- On: shown, the one action in one line, the session's gold.
	O.Toggle("hud")
	local f = _G.AzerothCapitalStepBar
	check(U.On() and db.settings.stepBar == true and f and f:IsShown(), "the options' switch: on, shown")
	check(f.title:GetText() == "Farma Demo Wolf" and has(f.sub:GetText(), "/ora") and not has(f.sub:GetText(), "ancora niente"), "one line, the step's figures: " .. tostring(f.sub:GetText()))
	local made = S.SessionGold
	S.SessionGold = function() return "+4g 20s" end
	U.Update()
	check(has(f.sub:GetText(), "/ora") and has(f.sub:GetText(), "in questa sessione") and has(f.sub:GetText(), "+4g 20s"), "and the session's gold once there is any: " .. tostring(f.sub:GetText()))
	S.SessionGold = made
	U.Update()
	check(f.button:IsShown() and f.button:GetText() == "Portami lì" and not f.open:IsShown(), "its button")
	f.button:Click()
	check(ran == 1, "pressed: the one action's first step")
	-- (A farm spot: the meter has the bar's place now. Its × gives it back.)
	check(ns.Meter.Shown() and not f:IsShown(), "set off to a farm: the meter in the bar's place")
	ns.Meter.frame.stop:Click()
	check(not ns.Meter.Shown() and f:IsShown(), "its ×: the bar back")
	check(rawget(f, "OnUpdate") == nil, "no work every frame")
	-- Combat: hidden just before, back after.
	mock.fire("PLAYER_REGEN_DISABLED")
	fighting = true
	check(not f:IsShown(), "combat: hidden")
	mock.fire("BAG_UPDATE_DELAYED")
	U.Update()
	check(not f:IsShown(), "and stays hidden while it lasts")
	fighting = false
	mock.fire("PLAYER_REGEN_ENABLED")
	check(f:IsShown(), "after the fight: back")
	-- An instance: hidden, back outside.
	inside = true
	mock.fire("ZONE_CHANGED_NEW_AREA")
	check(not f:IsShown(), "inside an instance: hidden")
	inside = false
	mock.fire("PLAYER_ENTERING_WORLD")
	check(f:IsShown(), "outside: back")
	-- The key that closes every window: closed, and stays so; again: back.
	-- (The game runs a frame's OnHide and OnShow; the simulated one does
	-- not by itself.)
	ns.Windows.CloseAll()
	f.OnHide(f)
	check(not f:IsShown() and U.away, "the close key: closed")
	mock.fire("PLAYER_REGEN_ENABLED")
	check(not f:IsShown(), "and not back by itself")
	ns.Windows.CloseAll()
	f.OnShow(f)
	U.Refresh()
	check(f:IsShown() and not U.away, "the key again: back")
	-- Its size follows the terminal's.
	rawset(f, "SetScale", function(self, v) rawset(self, "scale", v) end)
	O.SetScale(1.2)
	check(rawget(f, "scale") == 1.2, "the terminal's size: the bar's too")
	O.SetScale(1)
	-- A profession to open: the secure twin.
	o = { kind = "craft", what = "Crea 3 Minor Healing Potion", where = "Alchimia", gold = 3000, expected = 3000, rate = 20000, minutes = 9, spell = 2330, prof = "Alchimia", sale = 1 }
	ns.Touch()
	U.Refresh()
	check(f.open:IsShown() and not f.button:IsShown() and f.open.spell == 2330 and f.open:GetText() == "Apri Alchimia", "a craft: the secure button, its recipe")
	-- A click on its line: Today.
	f.OnMouseDown(f)
	f.OnMouseUp(f, "LeftButton")
	check(T.frame:IsShown() and T.tab == "today", "a click on the line: Today")
	T.frame:Hide()
	-- /ac hud: off.
	ns.Command("hud")
	check(not U.On() and db.settings.stepBar == false and not f:IsShown(), "/ac hud: only what is followed, nothing here")
	ns.Command("hud")
	db.settings.stepBar = nil
	ns.Places.Go, S.Next, H.Opportunities = go, next, opps
	ns.Touch()

	-- Setting off to a farm spot puts it on screen, with the bar off, and
	-- nothing in the news (Meter.lua: test_meter.lua).
	local M = ns.Meter
	ns.Places.Go = function() return true end
	local news = #ns.News.Items()
	local farm = { kind = "farm", farm = "c990701", what = "Farma Demo Wolf", spot = { map = 1429, x = 40, y = 60 } }
	H.Action(farm).run()
	check(M.Shown() and has(M.frame.title:GetText(), "Farma Demo Wolf") and not f:IsShown() and #ns.News.Items() == news, "a farm row clicked: on screen until it is farmed, no news for it")
	M.Stop()
	check(not M.Shown(), "let go: gone")
	U.SetOn(true)

	-- While the player farms the meter takes the bar's place: where, the
	-- gold, the gold an hour, whether it beats the best elsewhere.
	local bar = f
	check(bar:IsShown() and not M.Shown(), "the bar on, nothing farmed: the bar")
	local F = ns.Farming
	local now = F.Now
	local live = { zone = "Westfall", minutes = 12, gold = 12000, hour = 60000, best = 45000, kills = 30 }
	F.Now = function() return live end
	U.Update()
	f = M.frame
	check(f and f:IsShown() and not bar:IsShown(), "farming: the meter, in the bar's place")
	check(f.title:GetText() == "Stai farmando: Westfall" and has(f.sub:GetText(), "1g 20s") and has(f.sub:GetText(), "~12 min") and has(f.sub:GetText(), "6g/ora")
		and has(f.sub:GetText(), "più del tuo meglio altrove (4g 50s/ora)"), "farming: " .. tostring(f.title:GetText()) .. " | " .. tostring(f.sub:GetText()))
	check(not f.button:IsShown() and not f.stop:IsShown() and rawget(f, "OnUpdate") == nil, "no button, no work every frame")
	-- The farming over, a zone crossed: Today, the bar and the minimap say
	-- the same step.
	do
		T.ShowTab("today")
		T.Refresh()
		local p = T.panes.today
		local function same()
			local title = tostring((H.Hero() or {}).title)
			local on = M.Shown() and M.frame or bar
			return has(p.guideTitle:GetText(), title) and on:IsShown() and has(on.title:GetText(), title), tostring(p.guideTitle:GetText()) .. " / " .. tostring(on.title:GetText()) .. " / " .. title
		end
		check(has(p.guideTitle:GetText(), "Westfall"), "Today says it too: " .. tostring(p.guideTitle:GetText()))
		local cur, close = F.cur, F.Close
		F.Now = function() return nil end
		F.cur = { e = mock.now - F.END - 1 }
		F.Close = function() F.cur = nil return {} end
		F.Tick()
		local ok, words = same()
		check(ok, "ten minutes idle, the session closed: one step everywhere: " .. words)
		F.cur, F.Close = cur, close
		for _, event in ipairs({ "ZONE_CHANGED_NEW_AREA", "PLAYER_ENTERING_WORLD" }) do
			F.Now = function() return live end
			T.Refresh()
			F.Now = function() return nil end
			mock.fire(event, false, false)
			ok, words = same()
			check(ok, event .. ": the same: " .. words)
		end
		F.Now = function() return live end
		T.frame:Hide()
		U.Update()
		check(M.Shown() and not bar:IsShown(), "farming again: the meter again")
	end
	-- What is looted moves it, once a burst.
	local after = C_Timer.After
	local waits = {}
	C_Timer.After = function(delay, fn) waits[#waits + 1] = { delay, fn } end
	live.gold, live.hour = 13000, 40000
	for _ = 1, 20 do mock.fire("CHAT_MSG_LOOT", "") mock.fire("CHAT_MSG_MONEY", "") end
	check(has(f.sub:GetText(), "1g 20s") and #waits == 1 and waits[1][1] >= 3, "twenty drops: one draw, a few seconds later: " .. #waits)
	waits[1][2]()
	check(#waits == 1 and has(f.sub:GetText(), "1g 30s") and has(f.sub:GetText(), "meno del tuo meglio altrove"), "and it says so when another spot is better: " .. tostring(f.sub:GetText()))
	live.best = nil
	M.Update()
	check(not has(f.sub:GetText(), "altrove") and has(H.Hero().detail, "nessun altro posto misurato"), "no other spot measured: nothing compared")
	C_Timer.After, F.Now = after, now
	M.Update()
	check(not f:IsShown() and bar:IsShown() and bar.title:GetText() ~= "Stai farmando: Westfall", "the session over: the bar again, with the one action")
	ns.Places.Go = go
	U.SetOn(false)
end

-- ------------------------------------------------------------- the styles
do
	check(Th.Name() == "obsidian" and Th.C.accent[1] == 0.85 and Th.X.accent == "|cffd9b866" and T.W.GREEN == "|cff3cc48f", "Obsidian by default, the app's gold")
	local accent, gold = Th.C.accent, T.W.GOLD
	T.ShowTab("today")
	local f = T.frame
	local seen
	rawset(f, "SetBackdrop", function(self, b) seen = b end)
	T.panes.today.header.text:SetText("x")
	check(O.Toggle("classic") == true and db.settings.theme == "classic" and Th.Name() == "classic", "the options' switch: Classic")
	check(accent[1] == 1 and accent[2] == 0.82 and gold == accent and Th.X.accent == "|cffffd100" and T.W.GREEN == "|cff19ff19", "the same colour tables, the game's yellow; the text colours too")
	check(seen and seen.bgFile == "Interface\\DialogFrame\\UI-DialogBox-Background" and seen.edgeFile == "Interface\\DialogFrame\\UI-DialogBox-Border",
		"the terminal drawn again in the game's dialog frame: " .. tostring(seen and seen.bgFile))
	check(T.panes.today.header.text:GetText() ~= "x", "Today drawn again")
	check(has(O.Said("classic"), "Stile classico: acceso"), "said as the page says it: " .. O.Said("classic"))
	O.Toggle("classic")
	check(db.settings.theme == nil and accent[1] == 0.85 and seen.bgFile == "Interface\\Buttons\\WHITE8X8", "and back to Obsidian, at once")
	db.settings.theme = "pink"
	check(Th.Name() == "obsidian", "a style it does not know: Obsidian")
	db.settings.theme = nil
	check(Th.Word("Classico") == "classic" and Th.Word("ossidiana") == "obsidian" and Th.Word("") == "toggle" and Th.Word("blue") == nil, "the words of /ac theme")
	rawset(f, "SetBackdrop", nil)
	f:Hide()
end

-- --------------------------------------------------------- professions
do
	local c = ns.Char()
	local saved = c.professions
	c.professions = { { name = "Alchimia", rank = 62, max = 75 }, { name = "Erbalismo", rank = 170, max = 225 } }
	c.recipes = c.recipes or {}
	c.recipes[2330], c.recipes[3170] = true, nil
	AzerothCapitalAppData = { generated = mock.now - 600, market = ns.Scan.Market(), prices = {}, deals = {}, chars = { [guid] = { shopping = {}, posts = {}, crafts = {}, leveling = { alchemy = {
		name = "Alchemy", from = 60, to = 150, target = 300, at = mock.now - 3600,
		steps = {
			{ k = "c", id = 2330, n = "Minor Healing Potion", a = 60, b = 75, y = 55, g = 95, x = 22, c = 2200, r = 0, v = 400, l = "known", ls = 0, li = 0, p = 118, m = {}, t = { "Da 60 a 75." } },
			{ k = "r", rank = "journeyman", n = "Lavorante", a = 75, b = 150, lv = 10, fs = 50, how = "trainer", places = { { "alliance", "Trainer A", "Elwynn Forest", "Goldshire" } }, t = { "Lavorante (fino a 150)." } },
			{ k = "c", id = 3170, n = "Elixir of Lion's Strength", a = 75, b = 110, y = 90, g = 130, x = 44, c = 5000, r = 250, v = 0, l = "trainer_estimated", ls = 85, li = 0, p = 2454, m = {}, t = {} },
		},
	} } } } }
	ns.Touch()
	local cards = T.ProfessionCards()
	check(#cards == 2 and cards[1].slug == "alchemy" and cards[2].slug == "herbalism", "a card each, the crafting one first")
	local a = cards[1]
	check(a.skill == 62 and a.max == 75 and a.target == 300, "its skill, cap and the end of the bar: " .. a.skill .. "/" .. a.max)
	check(a.stretch and a.stretch.from == 62 and a.stretch.to == 75 and a.stretch.recipe == "Minor Healing Potion" and a.stretch.spell == 2330 and a.stretch.crafts > 0,
		"the stretch now: how many of which recipe to where")
	check(type(a.stretch.point) == "number" and (has(T.PointText(a.stretch.point), "a punto") or T.PointText(a.stretch.point) == "si ripaga"), "what a point costs: " .. tostring(T.PointText(a.stretch.point)))
	check(a.nextRank and a.nextRank.name == "Lavorante" and a.nextRank.at == 75, "the next rank, and from which skill")
	check(a.button and a.button.kind == "open" and a.button.prof == "Alchimia" and a.button.spell == 2330, "its button: the profession opened on the recipe")
	local one, two = T.ProfessionLines(a)
	check(has(one, "Minor Healing Potion") and has(two, "Prossimo rango: Lavorante, da abilità 75"), "its lines: " .. tostring(one) .. " | " .. tostring(two))
	-- No glyph the game's fonts lack, anywhere on a card.
	local glyphs = joined(a.tip) .. " " .. tostring(one) .. " " .. tostring(two) .. " " .. tostring(a.button.label)
	for _, g in ipairs({ "→", "≤", "−", "✓", "▲", "★" }) do check(not has(glyphs, g), "no " .. g .. " on a card") end
	local herb = cards[2]
	check(herb.gather and herb.button and herb.button.label == "Dove farmare", "a gathering profession: where to farm")
	herb.button.run()
	check(T.frame:IsShown() and T.tab == "today" and T.filter == "farm", "Today's Farm chip")
	T.SetFilter("all")
	-- At the rank's cap: the rank first, with its trainer.
	c.professions[1].rank, c.professions[1].max = 75, 75
	ns.RankGuide.where = ns.RankGuide.where or {}
	local where = ns.RankGuide.where["Trainer A"]
	ns.RankGuide.where["Trainer A"] = { id = 92001, map = 1429, x = 40.0, y = 60.0, zone = "Elwynn Forest", area = "Goldshire" }
	ns.Touch()
	a = T.ProfessionCards()[1]
	one, two = T.ProfessionLines(a)
	check(a.rank and a.rank.name == "Lavorante" and has(two, "Impara Lavorante dall'istruttore") and has(two, "Trainer A"), "a rank due: learn it, and where: " .. tostring(two))
	check(a.button and a.button.label == "Portami dall'istruttore", "its button: the way to the trainer")
	ns.RankGuide.where["Trainer A"] = where
	-- Past the rank: the recipe to learn first, said.
	c.professions[1].rank, c.professions[1].max = 80, 150
	ns.Touch()
	a = T.ProfessionCards()[1]
	one, two = T.ProfessionLines(a)
	-- The line under the stretch: the first step alone, short (the crafts
	-- are the line above), an estimate called one; the whole on hover.
	check(a.stretch and a.stretch.recipe == "Elixir of Lion's Strength" and has(two, "Prima impara Elixir of Lion's Strength dall'istruttore (da abilità 85, ")
		and has(two, "stima)") and not has(two, "Per salire") and not has(two, "creazioni") and not has(two, "da confermare"), "a recipe to learn first, in a short line: " .. tostring(two))
	check(has(one, "Elixir of Lion's Strength") and has(joined(a.tip), "Prima impara Elixir of Lion's Strength dall'istruttore") and has(joined(a.tip), "una stima"), "the stretch above it, the whole on hover: " .. joined(a.tip))
	-- The view: a card each, its bar.
	T.ShowTab("professions")
	local p = T.panes.professions
	local b = p.cards[1]
	rawset(b.bar, "SetValue", function(self, v) rawset(self, "value", v) end)
	T.Refresh()
	check(T.tab == "professions" and b:IsShown() and b.name:GetText() == "Alchimia" and rawget(b.bar, "value") == 80 and has(b.skill:GetText(), "80 / 150"), "the view: its card and bar")
	check(p.cards[2]:IsShown() and not p.cards[3]:IsShown(), "no more cards than professions")
	check(T.frame.tabs.crafting.underline:IsShown() and T.frame.views.professions:IsShown() and T.frame.views.production:IsShown(), "the Professions tab, its two views")
	-- The bar runs to 300: not said again on every card; the second line
	-- short enough for its room.
	check(b.skill:GetText() == "80 / 150" and not has(b.skill:GetText(), "fino a"), "the skill and the rank's cap alone: " .. tostring(b.skill:GetText()))
	check(has(b.two:GetText(), "Prima impara Elixir of Lion's Strength") and not has(b.two:GetText(), "poi "), "the second line: the first step alone: " .. tostring(b.two:GetText()))
	-- A path that stops before 300 says where.
	local cards300 = T.ProfessionCards
	T.ProfessionCards = function()
		local list = cards300()
		list[1].target = 225
		return list
	end
	T.Refresh()
	check(has(b.skill:GetText(), "80 / 150") and has(b.skill:GetText(), "fino a 225"), "a path to 225: said: " .. tostring(b.skill:GetText()))
	T.ProfessionCards = cards300
	-- The professions at their end after the ones on their way: 300 of 300
	-- (crafting or gathering) last, the crafting ones first among each.
	c.professions = { { name = "Cucina", rank = 300, max = 300 }, { name = "Erbalismo", rank = 300, max = 300 }, { name = "Alchimia", rank = 80, max = 150 }, { name = "Primo soccorso", rank = 120, max = 150 } }
	ns.Touch()
	local order = {}
	for i, card in ipairs(T.ProfessionCards()) do order[i] = card.slug .. (card.done and "!" or "") end
	check(table.concat(order, " ") == "alchemy first-aid cooking! herbalism!", "on their way first, those at 300 after: " .. table.concat(order, " "))
	T.Refresh()
	check(p.cards[1].name:GetText() == "Alchimia" and p.cards[3].name:GetText() == "Cucina" and p.cards[4].name:GetText() == "Erbalismo", "and so on the view: " .. tostring(p.cards[1].name:GetText()))

	-- «Non la salgo»: a profession left as it is, from its card.
	local L, N, S = ns.Leveling, ns.Native, ns.Session
	c.professions = { { name = "Alchimia", rank = 62, max = 75 }, { name = "Erbalismo", rank = 170, max = 225 }, { name = "Cucina", rank = 300, max = 300 } }
	local lists = AzerothCapitalAppData.chars[guid]
	lists.leveling.alchemy.steps[1].m = { { 2447, 22, 0, 22, 10, 0, "auction" } }
	lists.leveling.alchemy.steps[1].c = 0
	lists.leveling.alchemy.buy = { { 2447, 22, 0, 220 } }
	AzerothCapitalAppData.prices = { [2447] = { 10, 10, 300 } }
	ns.Touch()
	local function kinds()
		local out = {}
		for _, k in ipairs(S.Crafts()) do out[#out + 1] = k.kind end
		return table.concat(out, " ")
	end
	c.levelBuy = { at = mock.now, prof = "alchemy", items = { [2447] = { n = 22, max = 10, name = "Peacebloom" } }, step = 75 }
	check(N.NeededNow()[2447] ~= nil and L.NextShopping() ~= nil and ns.CraftQueue.PathStep("Alchimia", 62, 75) ~= nil and #T.PathLines(3) > 0 and #L.BuyLines(nil, nil) == 1, "the path asks for its herbs")
	T.ShowTab("professions")
	T.Refresh()
	check(b.name:GetText() == "Alchimia" and b.off:IsShown() and has(b.off.text:GetText(), "Non la salgo") and has(joined(b.off.tip), "quello che sa già creare te lo propongo ancora"),
		"its card says it can be left out, and what that means: " .. tostring(b.off.text:GetText()))
	check(p.cards[2].off:IsShown() and p.cards[3].name:GetText() == "Cucina" and not p.cards[3].off:IsShown(), "a gathering one too; one at 300 has nothing left to raise")
	-- «Portami a 300»: gold with a step to do; plain with none, and the
	-- click says why in place of following an empty path.
	do
		local path, flash, said = lists.leveling.alchemy, ns.Flash, nil
		local steps = path.steps
		ns.Flash = function(text) said = text end
		check(b.take:IsShown() and b.take.themeKind == "primary" and not b.take.why, "a step to do: the gold button")
		path.steps = {}
		ns.Touch()
		T.Refresh()
		check(b.take:IsShown() and b.take.themeKind == "ghost" and has(b.take:GetText(), "Portami a 300"), "no step: a plain one: " .. tostring(b.take.themeKind))
		b.take:Click()
		check(ns.Follow.Get() == nil and has(said, "Alchimia: nessuna ricetta che conosco"), "its click says why, and follows nothing: " .. tostring(said))
		path.steps, ns.Flash = steps, flash
		ns.Touch()
		T.Refresh()
	end
	b.off:Click()
	check(L.Off("alchemy") and c.levelOff.alchemy == true and c.professions[1].off == true and L.OffList()[1] == "alchemy", "kept for the character, and on the profession's line for the app")
	check(N.NeededNow()[2447] == nil and N.Spare(2447, 40) == 40, "none of its materials kept out of what is sold")
	check(L.NextShopping() == nil and c.levelBuy == nil and #L.BuyLines(nil, nil) == 0 and (L.ShoppingLeft()) == 0, "nothing to buy for it, and what was on the list is gone")
	local lines = {}
	for _, l in ipairs(T.PathLines(3)) do lines[#lines + 1] = l[1] end
	check(ns.CraftQueue.PathStep("Alchimia", 62, 75) == nil and not has(joined(lines), "Alchimia") and kinds() == "", "no step anywhere: " .. kinds() .. " " .. joined(lines))
	for _, o in ipairs(H.Opportunities and H.Opportunities() or {}) do check(o.kind ~= "path", "no path on Today") end
	-- Never opened, and left out: nothing asks to open it.
	local three = c.professions
	c.professions = { { name = "Sartoria", rank = 40, max = 75 } }
	ns.Touch()
	check(N.UnreadProfessions().tailoring == "Sartoria", "never opened: asked for")
	L.SetOff("tailoring", true)
	check(N.UnreadProfessions().tailoring == nil, "left out: not asked for")
	c.professions = three
	c.levelOff = { alchemy = true }
	-- What it can already make is still offered: the app's plan.
	lists.crafts = { { spell = 2330, n = 3, name = "Minor Healing Potion", profit = 500 } }
	local craftable = ns.CraftQueue.Craftable
	ns.CraftQueue.Craftable = function() return 5 end
	ns.Touch()
	check(kinds():find("plan", 1, true) ~= nil and not kinds():find("path", 1, true), "what it can already make stays offered: " .. kinds())
	ns.CraftQueue.Craftable = craftable
	lists.crafts = {}
	-- Its card: last, quiet, with the way back.
	T.Refresh()
	check(p.cards[3].name:GetText() == "Alchimia" and p.cards[1].name:GetText() == "Erbalismo", "its card goes last: " .. tostring(p.cards[1].name:GetText()))
	local quiet = p.cards[3]
	check(has(quiet.one:GetText(), "Non la sali") and quiet.two:GetText() == "" and has(quiet.off.text:GetText(), "Torna a salirla"), "and says so: " .. tostring(quiet.one:GetText()))
	check(has(O.LevelsText(), "Alchimia") and not has(O.LevelsText(), "Cucina"), "the options name it: " .. O.LevelsText())
	-- Read again at login or after a point: still left out.
	local byIndex = GetProfessionInfo
	local all = GetProfessions
	GetProfessions = function() return 1 end
	GetProfessionInfo = function() return "Alchimia", 1, 63, 75 end
	ns.CaptureProfessionLevels()
	check(c.professions[1].rank == 63 and c.professions[1].off == true and L.Off("alchemy"), "the skill read again: still left out")
	GetProfessions, GetProfessionInfo = all, byIndex
	c.professions = { { name = "Alchimia", rank = 62, max = 75, off = true }, { name = "Erbalismo", rank = 170, max = 225 } }
	ns.Touch()
	T.Refresh()
	p.cards[2].off:Click()
	check(not L.Off("alchemy") and c.levelOff == nil and c.professions[1].off == nil and L.NextShopping() ~= nil and N.NeededNow()[2447] ~= nil, "a click on its card: raised again, all of it back")
	check(b.name:GetText() == "Alchimia" and has(O.LevelsText(), "nessuna"), "first again, and the options say none")
	c.professions = saved
	AzerothCapitalAppData = nil
	ns.Touch()
	T.frame:Hide()
end

-- ---------------------------------------------------------- what it costs
do
	local P = ns.Perf
	local before = P.stats.today.n
	T.ShowTab("today")
	T.Refresh()
	check(P.stats.today.n >= before + 2, "Today's draw is measured (/ac perf): " .. P.stats.today.n)
	T.frame:Hide()
end

-- What the first in-game screenshots of 0.16 showed.
do
	local H, T = ns.Home, ns.Terminal
	-- Gold an hour written alike on every row: no lone «1g» beside «99s 74c».
	check(has(H.RateText(18000), "1g 80s") and not has(H.RateText(18000), "c/"), "1g 80s an hour: " .. H.RateText(18000))
	check(has(H.RateText(9940), "99s") and not has(H.RateText(9940), "40c"), "under a gold, no coppers: " .. H.RateText(9940))
	check(H.RateFigure({ low = 81200, high = 99500 }) == "8g–10g" and H.RateFigure({ low = 67800, high = 68700 }) == "7g" and H.RateFigure({ low = 1600, high = 13500 }) == "16s–1g",
		"a range's ends in whole gold from one up: " .. H.RateFigure({ low = 81200, high = 99500 }))
	check(has(H.RateText(123456), "12g") and not has(H.RateText(123456), "s/"), "from ten gold up, whole gold: " .. H.RateText(123456))
	-- No zero units at the end of an amount, when the client draws no coins.
	local coins = GetCoinTextureString
	GetCoinTextureString = nil
	check(ns.Money(57600) == "5g 76s" and ns.Money(50000) == "5g" and ns.Money(5000) == "50s" and ns.Money(57601) == "5g 76s 01c",
		"no «00c»: " .. ns.Money(57600) .. " / " .. ns.Money(50000) .. " / " .. ns.Money(5000) .. " / " .. ns.Money(57601))
	GetCoinTextureString = coins
	-- A profession at its end says it once.
	local one, two = T.ProfessionLines({ there = true, status = "Abilità 300 di 300. Sei arrivato." })
	check(one == "Abilità 300 di 300." and has(two, "Sei arrivato."), "«Sei arrivato» once: " .. tostring(one) .. " | " .. tostring(two))
	-- A title too long for its line: its last part goes to the line under it.
	T.ShowTab("today")
	local p = T.panes.today
	local hero, sw, w = H.Hero, p.guideTitle.GetStringWidth, p.guideTitle.GetWidth
	H.Hero = function() return { source = "guide", title = "Vendi 6× Waylaid Crate · prima prendilo dalla banca", detail = "Dal piano dell'app", button = { kind = "none" } } end
	p.guideTitle.GetStringWidth = function(self) return #(self:GetText() or "") > 30 and 900 or 200 end
	p.guideTitle.GetWidth = function() return 400 end
	T.FillHero(p)
	check(has(p.guideTitle:GetText(), "Vendi 6× Waylaid Crate") and not has(p.guideTitle:GetText(), "banca"), "the title alone: " .. tostring(p.guideTitle:GetText()))
	check(has(p.guideLines[1]:GetText(), "Prima prendilo dalla banca · Dal piano dell'app"), "the rest under it: " .. tostring(p.guideLines[1]:GetText()))
	H.Hero, p.guideTitle.GetStringWidth, p.guideTitle.GetWidth = hero, sw, w
	T.frame:Hide()
end

-- What the 0.16.2 screenshots showed.
do
	local H, T, S, Th = ns.Home, ns.Terminal, ns.Session, ns.Theme
	-- A stretch of the path is spent to level: its cost, no red gold an hour.
	local left, right, sub, rate = T.OpportunityText({ kind = "path", what = "Crea 33 Wizard Oil (verso 300)", where = "Incantamento",
		why = "da 279 a 300 · circa 14s a punto", gold = -33100, minutes = 5, rate = -397200 })
	check(has(rate, "per salire") and not has(rate, "/ora") and has(right, "-33100c") and has(right, "~5 min"), "the path's row: its cost, to level: " .. tostring(right) .. " | " .. tostring(rate))
	-- The plan's step titled in the addon's language from its parts.
	local name = ns.Items.Name
	ns.Items.Name = function() return "Vision Dust" end
	local task = S.PlanTask({ k = "sell", n = 6, i = 11176, t = "Sell 6× Vision Dust", v = 5765 })
	check(task.title == "Vendi 6× Vision Dust" or has(task.title, "Vision Dust · "), "the plan's title in the addon's language: " .. tostring(task.title))
	ns.Items.Name = function() return nil end
	task = S.PlanTask({ k = "sell", n = 6, i = 11176, t = "Vendi 6× Polvere", v = 5765 })
	check(has(task.title, "Vendi 6× Polvere"), "no name known: the app's own title: " .. tostring(task.title))
	ns.Items.Name = name
	-- The Classic window: a dark ground under the game's marble, so the world
	-- never shows through; Obsidian's canvas opaque.
	T.ShowTab("today")
	Th.Set("classic")
	local under = rawget(T.frame, "themeUnder")
	check(under and under:IsShown(), "Classic: a dark ground under the window")
	Th.Set("obsidian")
	check(not under or not under:IsShown(), "Obsidian: no extra ground (its canvas is opaque)")
	check(Th.STYLES.obsidian.colors.canvas[4] == 1, "Obsidian's canvas opaque")
	T.frame:Hide()
end

-- ------------------------------------ 0.17: the buttons in the style
-- Our own buttons drawn in Obsidian (dark, a thin gold edge, gold text;
-- the one action filled in muted gold), the game's red ones in Classic;
-- changed live, the secure ones only out of a fight.
do
	local H, T, Th, U = ns.Home, ns.Terminal, ns.Theme, ns.Hud
	Th.Set("obsidian")
	T.ShowTab("today")
	local p, f = T.panes.today, T.frame
	U.SetOn(true)
	local bar = U.frame
	check(p.guideButton.themeKind == "primary" and p.guideOpen.themeKind == "primary" and bar.button.themeKind == "primary" and bar.open.themeKind == "primary",
		"the one action's button, on Today and on the bar: the primary one")
	check(f.options.themeKind == "quiet" and f.mini.themeKind == "quiet" and f.close.themeKind == "quiet", "the title bar's small buttons: a sign, no box")
	check(f.sync.themeKind == "ghost" and p.opps.rows[1].go.themeKind == "ghost" and p.markRead.themeKind == "ghost",
		"every other button of the window: the quiet one")
	local all = { p.guideButton, p.guideOpen, bar.button, bar.open, f.options, f.sync, f.mini, p.opps.rows[1].go, p.opps.rows[1].open, p.markRead,
		T.panes.services.buyer, T.panes.market.scan, T.panes.commands.viewer.copy }
	for _, b in ipairs(T.panes.commands.cells) do
		if b.go then all[#all + 1] = b.go end
		for _, c in ipairs(b.chips or {}) do all[#all + 1] = c end
	end
	local function looks(look)
		local bad = {}
		for _, b in ipairs(all) do if b.themeLook ~= look then bad[#bad + 1] = tostring(b:GetText()) end end
		return bad
	end
	check(#looks("obsidian") == 0, "Obsidian: every button drawn by the addon: " .. joined(looks("obsidian")))
	local parts = rawget(p.guideButton, "themeParts")
	check(parts and parts.ground and parts.top and parts.glow and parts.ground:IsShown(), "drawn with colour textures: a ground, its edges, a glow under the mouse")
	check(rawget(p.guideOpen, "themeSecure") and rawget(bar.open, "themeSecure") and not rawget(p.guideButton, "themeSecure"), "the secure ones known as such (their template kept)")
	-- Disabled: dim; enabled again: as before.
	p.markRead:Disable()
	check(p.markRead.themeTone == "off", "a disabled button dims")
	p.markRead:Enable()
	check(p.markRead.themeTone == "up", "and comes back")
	-- Classic, live: the game's red buttons, the addon's drawing hidden.
	Th.Set("classic")
	check(#looks("classic") == 0, "Classic: the game's own buttons, at once: " .. joined(looks("classic")))
	check(not parts.ground:IsShown() and not parts.glow:IsShown(), "the addon's drawing hidden")
	-- A change in a fight: the plain buttons follow, the secure ones after it.
	fighting = true
	Th.Set("obsidian")
	check(p.guideButton.themeLook == "obsidian" and f.options.themeLook == "obsidian", "in a fight: the plain buttons follow")
	check(p.guideOpen.themeLook == "classic" and bar.open.themeLook == "classic", "the secure ones are not touched in a fight")
	fighting = false
	mock.fire("PLAYER_REGEN_ENABLED")
	check(#looks("obsidian") == 0, "after the fight, every one: " .. joined(looks("obsidian")))
	-- A button built in a fight waits too.
	fighting = true
	local late = Th.Button(CreateFrame("Button"), "primary", true)
	check(rawget(late, "themeLook") == nil, "a secure button made in a fight: left as the game made it")
	fighting = false
	mock.fire("PLAYER_REGEN_ENABLED")
	check(late.themeLook == "obsidian", "drawn after it")
	-- The game's own buttons: never ours to draw.
	check(_G.AzerothCapitalVendorButton == nil or rawget(_G.AzerothCapitalVendorButton, "themeKind") == nil, "the button on the game's auction house window keeps the game's look")
	U.SetOn(false)
	T.frame:Hide()
end

-- ------------------------------------------- the orders accepted (Orders.lua)
-- A row of its own, from the third place at the latest, never left out as
-- small; the one action only when nothing else is.
do
	local H, T, O = ns.Home, ns.Terminal, ns.Orders
	local memo, fake = ns.Memo, nil
	ns.Memo = function(key, fn)
		if key == "home.opportunities" and fake then return fake end
		return memo(key, fn)
	end
	local opened = 0
	local function row(kind, what, rate, waits)
		local gold = rate and math.floor(rate / 10) or nil
		return { kind = kind, key = kind .. ":" .. what, what = what, where = "x", rate = rate, gold = gold, minutes = rate and 6 or nil, sale = 1, expected = gold, waits = waits,
			click = kind == "order" and function() opened = opened + 1 end or nil }
	end
	local function names(list)
		local out = {}
		for _, o in ipairs(list) do out[#out + 1] = o.what end
		return table.concat(out, ", ")
	end
	local deals = {}
	for i = 1, 6 do deals[i] = row("deal", "D" .. i, 900000 - i * 1000) end
	deals[7] = row("order", "For Odo", 300)
	fake = { ranked = deals, extra = { row("order", "For Vera", nil, true) } }
	check(names(H.Ranking("all", 5, true)) == "D1, D2, For Odo, For Vera, D3", "in sight, third at the latest: " .. names(H.Ranking("all", 5, true)))
	check(names(H.Ranking("craft", 5)) == "For Odo, For Vera" and names(H.Ranking("trade", 9)) == "D1, D2, D3, D4, D5, D6", "under Craft, not under Trade")
	check(H.Best().what == "D1", "something that earns: that first")
	fake = { ranked = { row("order", "For Odo", 300) }, extra = {} }
	check(H.Best() and H.Best().what == "For Odo", "nothing else: the order is the next step, whatever it brings")
	local a = H.Action(H.Best())
	check(a and a.kind == "action" and a.label == "Apri l'ordine", "its button")
	a.run()
	check(opened == 1, "a click opens the order")
	fake = { ranked = {}, extra = { row("order", "For Vera", nil, true) } }
	check(H.Best() == nil, "the buyer's materials still to come: nothing to do yet")
	fake = { ranked = {}, extra = { row("order", "For Vera") } }
	check(H.Best() and H.Best().what == "For Vera", "no figure known: still to do")
	local W = ns.World
	ns.World = setmetatable({ Loaded = function() return true end, YOUNG = 99, FarmSpots = function() return {} end }, { __index = W })
	local hero = H.YoungHero({})
	ns.World = W
	check(hero and hero.title == "For Vera" and hero.figures == nil and hero.tip[2] == "x" and hero.button.label == "Apri l'ordine", "as the next step, with no figure made up")
	T.ShowTab("today")
	T.Refresh()
	fake = nil
	-- From the orders themselves to the list.
	local rows = O.Rows
	O.Rows = function(work)
		return { { kind = "order", key = "order:1:1", what = "For Odo", where = "x", gold = 100, sale = 1, legs = { { at = "bags", work = work.service } }, click = function() end },
			{ kind = "order", key = "order:2:1", what = "For Vera", where = "x", gold = 90000, sale = 1, waits = true, legs = {}, click = function() end } }
	end
	ns.Touch()
	local list = H.Ranking("craft", 20)
	local odo, vera
	for _, o in ipairs(list) do if o.what == "For Odo" then odo = o elseif o.what == "For Vera" then vera = o end end
	check(odo and odo.rate == 100 * 60 / H.ACTION.service and vera and vera.rate == nil, "the orders of this character are in it, one that waits with no gold an hour")
	O.Rows = rows
	ns.Memo = memo
	ns.Touch()
end

-- ------------------------------------------- 0.17: Today without pennies
-- A row under a tenth of the best row's gold an hour and under 20s an
-- hour is left out of Today, unless fewer than three rows would be left;
-- «Mostra tutto» shows them again; rows with no figure stay, after.
do
	local H, T = ns.Home, ns.Terminal
	local memo, fake = ns.Memo, nil
	ns.Memo = function(key, fn)
		if key == "home.opportunities" and fake then return fake end
		return memo(key, fn)
	end
	local function row(kind, what, rate, gold)
		return { kind = kind, key = kind .. ":" .. what, what = what, where = "", why = "", rate = rate, gold = gold or math.floor(rate / 10), minutes = 6, sale = 1, expected = 1 }
	end
	local function names(list)
		local out = {}
		for _, o in ipairs(list) do out[#out + 1] = o.what end
		return table.concat(out, ", ")
	end
	local screenshot = { ranked = { row("deal", "Transmute Iron", 24300), row("deal", "Transmute Mithril", 6500), row("vendor", "Vendor flips", 500),
		row("path", "Wizard Oil (to 300)", -397200, -33100) },
		extra = { { kind = "farm", key = "farm:a", what = "Farm Glassweb Spider", where = "", why = "" }, { kind = "farm", key = "farm:b", what = "Fish in Elwynn", where = "", why = "" } } }
	fake = screenshot
	local list, hidden = H.Ranking("all", 10, true)
	check(names(list) == "Transmute Iron, Transmute Mithril, Wizard Oil (to 300), Farm Glassweb Spider, Fish in Elwynn" and hidden == 1,
		"the vendor flips at 5s an hour beside 2g 43s: left out; the path and the rows with no figure stay: " .. names(list))
	check(H.PENNIES == 2000 and H.PENNY_SHARE == 0.1 and H.MIN_ROWS == 3, "the rule: a tenth of the best, and 20s an hour")
	list, hidden = H.Ranking("all", 10)
	check(hidden == 0 and names(list) == "Transmute Iron, Transmute Mithril, Vendor flips, Wizard Oil (to 300), Farm Glassweb Spider, Fish in Elwynn", "asked for all: every row")
	-- Never fewer than three rows: the best of the small ones stay.
	fake = { ranked = { row("deal", "A", 24300), row("vendor", "B", 500), row("resale", "C", 300) }, extra = {} }
	list, hidden = H.Ranking("all", 10, true)
	check(hidden == 0 and names(list) == "A, B, C", "three rows at most would be left: none left out")
	fake = { ranked = { row("deal", "A", 24300), row("vendor", "B", 500), row("resale", "C", 300), row("resale", "D", 200) }, extra = {} }
	list, hidden = H.Ranking("all", 10, true)
	check(hidden == 1 and names(list) == "A, B, C", "four: the smallest left out, three kept: " .. names(list))
	-- Both conditions: under a tenth of the best and under 20s an hour.
	fake = { ranked = { row("deal", "A", 3000), row("deal", "B", 1500), row("deal", "C", 1400), row("deal", "D", 1300) }, extra = {} }
	list, hidden = H.Ranking("all", 10, true)
	check(hidden == 0, "under 20s but over a tenth of the best: kept")
	fake = { ranked = { row("deal", "A", 90000), row("deal", "B", 3000), row("deal", "C", 2500), row("deal", "D", 2100) }, extra = {} }
	list, hidden = H.Ranking("all", 10, true)
	check(hidden == 0, "under a tenth of the best but over 20s an hour: kept")
	-- The count says only what showing every row would bring into the rows
	-- shown: nine good rows and three small ones in seven rows, a click
	-- would show the same seven: no «(+3)».
	local nine = {}
	for i = 1, 9 do nine[#nine + 1] = row("deal", "Good " .. i, 30000 - i * 100) end
	for i = 1, 3 do nine[#nine + 1] = row("vendor", "Small " .. i, 400 - i) end
	fake = { ranked = nine, extra = {} }
	list, hidden = H.Ranking("all", 7, true)
	check(#list == 7 and hidden == 0, "9 good rows and 3 small in 7 rows: none of them would show, none counted: " .. hidden)
	list, hidden = H.Ranking("all", 10, true)
	check(#list == 9 and hidden == 1, "in 10 rows: the one a click would bring in: " .. hidden)
	list, hidden = H.Ranking("all", 20, true)
	check(hidden == 3, "in 20 rows: all three")
	-- On Today: the chip, its count, the rows.
	fake = screenshot
	AzerothCapitalDB.settings.todayAll = nil
	T.ShowTab("today")
	T.SetFilter("all")
	local p = T.panes.today
	local function shown()
		local out = {}
		for _, b in ipairs(p.opps.rows) do if b:IsShown() and b.o then out[#out + 1] = b.o.what end end
		return table.concat(out, ", ")
	end
	check(p.allRows:IsShown() and p.allRows.label:GetText() == "Mostra tutto (+1)" and not p.allRows.on:IsShown(), "the chip: «Mostra tutto (+1)»: " .. tostring(p.allRows.label:GetText()))
	check(not has(shown(), "Vendor flips") and has(shown(), "Transmute Mithril") and has(shown(), "Farm Glassweb Spider"), "the row left out: " .. shown())
	p.allRows:Click()
	check(T.AllRows() and AzerothCapitalDB.settings.todayAll == true and has(shown(), "Vendor flips") and p.allRows.on:IsShown() and p.allRows.label:GetText() == "Mostra tutto",
		"a click: every row, the chip in gold, remembered: " .. shown())
	p.allRows:Click()
	check(not T.AllRows() and AzerothCapitalDB.settings.todayAll == nil and not has(shown(), "Vendor flips"), "again: left out")
	ns.SetLanguage("en")
	T.Refresh()
	check(p.allRows.label:GetText() == "Show all (+1)", "in English: " .. tostring(p.allRows.label:GetText()))
	ns.SetLanguage("it")
	-- The note on the right («oro per ora del tuo tempo») shows only when
	-- it fits whole beside the chips: at the narrowest window, in German
	-- with unread news and «Alle anzeigen (+1)», it gives way.
	-- (The client's measure of the note: 150 px, its German words'.)
	local note = p.opps.title
	local measure = note.GetStringWidth
	note.GetStringWidth = function() return 150 end
	local size = { T.size.w, T.size.h }
	T.Resize(1000, T.MIN_H)
	T.Refresh()
	check(p.allRows:IsShown() and note:IsShown() and p.opps.fits, "a wide window: the chip and the note, side by side")
	T.Resize(T.MIN_W, T.MIN_H)
	T.Refresh()
	check(p.allRows:IsShown() and not note:IsShown() and p.opps.fits == false, "the narrowest window, the chip shown: no room for the note, it gives way rather than run under the chip")
	check(not T.FitNote(p, 140) and T.FitNote(p, 160), "140 px for its 150: hidden; 160: shown")
	T.Resize(size[1], size[2])
	note.GetStringWidth = measure
	T.Refresh()
	-- Nothing to leave out: no chip; the news: no chip.
	fake = { ranked = { row("deal", "A", 24300), row("deal", "B", 6500) }, extra = {} }
	T.Refresh()
	check(not p.allRows:IsShown(), "nothing left out: no chip")
	fake = screenshot
	T.SetFilter("news")
	check(not p.allRows:IsShown(), "on the news: no chip")
	T.SetFilter("all")
	ns.Memo = memo
	ns.Touch()
	T.frame:Hide()
end

-- ------------------------------------ 0.17: the session's summary card
-- When a session ends having made gold with the addon's advice followed:
-- one card, once, never in a fight, an instance or the chat; the review's
-- line once per account from the third.
do
	local R, S, H, O = ns.Recap, ns.Session, ns.Home, ns.Options
	local db, c = AzerothCapitalDB, ns.Char()
	local day = math.floor(mock.now / 86400)
	local function newSession(gain)
		R.steps, R.best, R.bestGold, R.shown, R.carried = 0, nil, nil, false, 0
		S.startMoney = mock.player.money
		mock.player.money = mock.player.money + (gain or 0)
		if R.frame then R.frame:Hide() end
	end
	c.recap, db.recapCount, db.recapInvited = nil, nil, nil
	c.play = c.play or {}
	c.play[day] = "3600:0:0:0:0:0:0:0:0"
	local copied
	local copy = ns.Items.Copy
	ns.Items.Copy = function(text, title) copied = { text = text, title = title } return true end
	local printed = 0
	local p0 = ns.Print
	ns.Print = function(...) printed = printed + 1 return p0(...) end
	newSession(125000)
	-- Gold made, but no step taken on the addon's advice: nothing.
	check(not R.Qualifies() and not R.OnEnd() and not (R.frame and R.frame:IsShown()), "gold with no advice followed: no card")
	-- Today's big button (H.Press): a step on the advice, with its words and figure.
	local hero = { title = "Vendi 6× Vision Dust", gold = 5765, button = { kind = "action", run = function() return true end } }
	check(H.Press(hero) and R.steps == 1 and R.best == "Vendi 6× Vision Dust", "the one action pressed: counted, its words kept")
	H.Press({ title = "Crea 33 Wizard Oil", gold = -33100, button = { kind = "action", run = function() return true end } })
	check(R.steps == 2 and R.best == "Vendi 6× Vision Dust", "a step that costs (to level) is never the best")
	H.Press({ title = "Nothing", button = { kind = "action", run = function() return false end } })
	check(R.steps == 2, "a press that did nothing: not counted")
	-- The Next step key: counted when it did something.
	local nextAction = ns.NextAction
	ns.NextAction = function() return "idle" end
	AzerothCapital_Next()
	check(R.steps == 2, "the key with nothing to do: not counted")
	ns.NextAction = function() return "craft" end
	AzerothCapital_Next()
	check(R.steps == 3, "the key that crafted: counted")
	ns.NextAction = nextAction
	-- Under a gold: not a session that counts.
	mock.player.money = S.startMoney + 5000
	check(not R.Qualifies(), "under a gold: no card")
	mock.player.money = S.startMoney + 125000
	check(R.Qualifies(), "12g 50s with the advice followed: a session that counts")
	-- Never in a fight or an instance.
	fighting = true
	check(not R.OnEnd() and not (R.frame and R.frame:IsShown()), "in a fight: no card")
	fighting = false
	inside = true
	check(not R.OnEnd() and not (R.frame and R.frame:IsShown()), "in an instance: no card")
	inside = false
	-- The logout's countdown: the card, once.
	mock.fire("PLAYER_CAMPING")
	local f = R.frame
	check(f and f:IsShown() and f.line:GetText() == "Il tuo oro oggi: |cff3cc48f+12g 50s|r  ·  12g 50s all'ora  ·  consiglio seguito: Vendi 6× Vision Dust",
		"the card: today's gold, an hour, the best move: " .. tostring(f and f.line:GetText()))
	check(f.title:GetText() == "AZEROTH CAPITAL" and not f.ask:IsShown() and not f.link:IsShown() and db.recapCount == 1, "no review's line on the first")
	f:Hide()
	mock.fire("PLAYER_CAMPING")
	check(not f:IsShown(), "once a session")
	check(printed == 0 and #(mock.chatSent or {}) == 0, "nothing in the chat")
	-- The logout: the day saved, nothing left waiting (it was shown).
	mock.fire("PLAYER_LOGOUT")
	check(c.recap and c.recap.d == day and c.recap.g == 125000 and c.recap.best == "Vendi 6× Vision Dust" and not c.recap.pending, "the logout: the day's figures saved, no card waiting")
	-- The next session, logged out at once (an inn): the card waits for the
	-- next login, the day's figures summed, the best of the day.
	newSession(30000)
	R.Acted({ what = "Crea 3 Minor Healing Potion", gold = 9000 })
	mock.fire("PLAYER_LOGOUT")
	check(c.recap.g == 155000 and c.recap.best == "Crea 3 Minor Healing Potion" and c.recap.pending, "an instant logout: the card waits: " .. tostring(c.recap.g))
	newSession(0)
	check(R.Pending() and f:IsShown() and has(f.line:GetText(), "Il tuo oro oggi: |cff3cc48f+15g 50s|r") and has(f.line:GetText(), "Crea 3 Minor Healing Potion") and not c.recap.pending and db.recapCount == 2,
		"at the next login: shown, once: " .. tostring(f.line:GetText()))
	check(not R.Pending(), "and not again")
	-- The third: the review's line, with the link to copy; once per account.
	f:Hide()
	c.recap.pending, c.recap.d, c.recap.at = true, day - 1, mock.now - 86400
	check(R.Pending() and has(f.line:GetText(), "Il tuo oro ieri: ") and f.ask:IsShown() and f.link:IsShown() and db.recapInvited == true and db.recapCount == 3,
		"the third card: yesterday's, the review's line: " .. tostring(f.ask:GetText()))
	check(f.ask:GetText() == "Ti è utile? Una recensione su CurseForge aiuta altri giocatori a trovarlo." and f.link:GetText() == "Link di CurseForge", "its words: " .. tostring(f.link:GetText()))
	f.link:Click()
	check(copied and copied.text == "https://www.curseforge.com/wow/addons/azeroth-capital", "its button: the page's link to copy, nothing opened")
	f:Hide()
	c.recap.pending, c.recap.d, c.recap.at = true, day, mock.now
	check(R.Pending() and not f.ask:IsShown() and not f.link:IsShown(), "the fourth: no review's line again")
	-- A reload of the interface (the app's sync makes one) is no end: the
	-- game says logout and login around it; the session goes on, no card.
	f:Hide()
	newSession(20000)
	R.Acted({ what = "Vendi 2× Elixir", gold = 4000 })
	local steps = R.steps
	mock.fire("PLAYER_LOGOUT")
	check(c.recap.pending and c.recap.carry and c.recap.carry.g == 20000, "the logout before a reload: the session kept for it")
	newSession(0)
	check(R.Entered(false, true) == "reload" and R.steps == steps and R.carried == 20000 and R.best == "Vendi 2× Elixir" and not c.recap.pending and c.recap.carry == nil and not f:IsShown(),
		"the reload: the same session goes on, nothing shown")
	check(R.SessionGold() == 20000 and R.Qualifies(), "its gold before the reload still counts")
	-- A client that does not say: a login right after the logout is a reload.
	mock.fire("PLAYER_LOGOUT")
	newSession(0)
	check(R.Entered(nil, nil) == "reload" and R.carried == 20000, "no word from the game, within 30 seconds: a reload")
	mock.fire("PLAYER_LOGOUT")
	newSession(0)
	c.recap.carry.at = mock.now - 120
	local count = db.recapCount
	check(R.Entered(nil, nil) == "login" and R.steps == 0 and f:IsShown() and db.recapCount == count + 1, "later: a login, the card it left shown")
	-- Too old: dropped. Off: none.
	f:Hide()
	c.recap.pending, c.recap.d, c.recap.at = true, day - 2, mock.now - 2 * 86400
	check(not R.Pending() and not c.recap.pending and not f:IsShown(), "two days old: dropped")
	O.Toggle("recap")
	check(db.settings.recap == false and not R.On(), "Options, Advanced: the card off")
	newSession(125000)
	R.Acted(hero)
	mock.fire("PLAYER_CAMPING")
	check(not f:IsShown(), "off: no card")
	O.Toggle("recap")
	check(db.settings.recap == nil and R.On(), "on again")
	-- A number not known is left out: no hour under 10 minutes of play.
	c.play[day] = "300:0:0:0:0:0:0:0:0"
	local sum = R.Summary(true)
	check(sum and sum.hour == nil and not has(R.Text(sum), "all'ora"), "under 10 minutes of play: no figure an hour: " .. R.Text(sum))
	R.best, R.bestGold, c.recap = nil, nil, nil
	check(not has(R.Text(R.Summary(true)), "migliore"), "no step with a figure: no best move")
	-- A fight hides it.
	mock.fire("PLAYER_CAMPING")
	check(f:IsShown(), "shown")
	mock.fire("PLAYER_REGEN_DISABLED")
	check(not f:IsShown(), "a fight starts: hidden")
	ns.SetLanguage("en")
	check(R.Text({ when = "today", gold = 125000, hour = 125000, best = "Sell 6× Vision Dust" }) == "Your gold today: |cff3cc48f+12g 50s|r  ·  12g 50s an hour  ·  advice you followed: Sell 6× Vision Dust", "in English")
	ns.SetLanguage("it")
	-- A logout cancelled (the countdown's Cancel, a move, Escape: the game
	-- says LOGOUT_CANCEL): the card goes, the session goes on, and its end
	-- sums the day again; the card seen is not counted twice.
	c.recap, db.recapCount, db.recapInvited = nil, 5, true
	newSession(125000)
	R.counted, R.up = nil, nil
	R.Acted(hero)
	mock.fire("PLAYER_CAMPING")
	check(f:IsShown() and R.shown and db.recapCount == 6, "the countdown: the card")
	mock.now = mock.now + 10
	mock.fire("LOGOUT_CANCEL")
	check(not f:IsShown() and not R.shown and db.recapCount == 6, "cancelled after a look: the card goes, its count stays")
	mock.player.money = mock.player.money + 500000
	mock.fire("PLAYER_CAMPING")
	check(f:IsShown() and has(f.line:GetText(), "Il tuo oro oggi: |cff3cc48f+62g 50s|r") and db.recapCount == 6, "the real logout: the day summed again with what came after, not counted twice: " .. tostring(f.line:GetText()))
	mock.now = mock.now + 20
	mock.fire("PLAYER_LOGOUT")
	check(c.recap.g == 625000 and not c.recap.pending, "and saved, nothing left waiting")
	-- Cancelled at once (the card had no time to be read): as if not shown.
	c.recap, db.recapCount = nil, 5
	newSession(125000)
	R.counted, R.up = nil, nil
	R.Acted(hero)
	mock.fire("PLAYER_CAMPING")
	mock.fire("LOGOUT_CANCEL")
	check(not f:IsShown() and not R.shown and db.recapCount == 5, "cancelled at once: gone, its count given back")
	-- An instant logout (an inn, a city) that still raised the countdown's
	-- event: the card was up for a moment, unseen. It waits for the next
	-- login, and neither the count nor the review's line is spent on it.
	c.recap, db.recapCount, db.recapInvited = nil, 2, nil
	newSession(125000)
	R.counted, R.up = nil, nil
	R.Acted(hero)
	mock.fire("PLAYER_CAMPING")
	check(f:IsShown() and db.recapCount == 3 and db.recapInvited == true and f.ask:IsShown(), "the third card, with the review's line")
	mock.fire("PLAYER_LOGOUT")
	check(c.recap.pending and db.recapCount == 2 and db.recapInvited == nil, "logged out at once: not seen; it waits, the line not spent")
	newSession(0)
	R.counted, R.up = nil, nil
	check(R.Pending() and f:IsShown() and db.recapCount == 3 and f.ask:IsShown() and db.recapInvited == true, "the next login: the card, with its line")
	-- Where it shows: under the game's countdown window (StaticPopup1, its
	-- Cancel and Exit buttons), a layer under it; dragged over it, still
	-- under its buttons; with no popup, clear of where they show.
	local anchor, strata
	rawset(f, "SetPoint", function(_, ...) anchor = { ... } end)
	rawset(f, "SetFrameStrata", function(_, layer) strata = layer end)
	StaticPopup1 = mock.widget()
	rawset(StaticPopup1, "GetFrameStrata", function() return "DIALOG" end)
	db.settings.windows = db.settings.windows or {}
	db.settings.windows.recap = nil
	c.recap = nil
	f:Hide()
	newSession(125000)
	R.counted, R.up = nil, nil
	R.Acted(hero)
	mock.fire("PLAYER_CAMPING")
	check(f:IsShown() and anchor and anchor[1] == "TOP" and anchor[2] == StaticPopup1 and anchor[3] == "BOTTOM" and (anchor[5] or 0) < 0 and strata == "HIGH",
		"under the countdown window, never on it: " .. tostring(anchor and anchor[3]) .. " " .. tostring(strata))
	rawset(StaticPopup1, "GetFrameStrata", function() return "MEDIUM" end)
	R.Place()
	check(strata == "LOW", "a popup in the middle layer: the card one under it: " .. tostring(strata))
	db.settings.windows.recap = { "TOP", "TOP", 0, -150 }
	R.Place()
	check(anchor[2] == UIParent and anchor[5] == -150 and strata == "LOW", "dragged over it: its place kept, its layer still under the popup's")
	db.settings.windows.recap = nil
	StaticPopup1:Hide()
	R.Place()
	check(anchor[2] == UIParent and anchor[1] == "TOP" and anchor[3] == "TOP" and anchor[5] == -260 and strata == "HIGH", "no popup: lower than where they show: " .. tostring(anchor[5]))
	StaticPopup1 = nil
	rawset(f, "SetPoint", nil)
	rawset(f, "SetFrameStrata", nil)
	-- «Oggi» / «Ieri» by the player's own calendar: a card left at 23:45
	-- reads «Ieri» at a login at 00:30, though the server's day (UTC) has
	-- not turned yet (a player an hour east of it).
	local realDate, realNow = date, mock.now
	date = function(fmt, t) return os.date("!" .. fmt, (t or mock.now) + 3600) end
	local base = math.floor(mock.now / 86400) * 86400
	mock.now = base + 22 * 3600 + 45 * 60
	c.recap = nil
	f:Hide()
	newSession(125000)
	R.counted, R.up = nil, nil
	R.Acted(hero)
	mock.fire("PLAYER_LOGOUT")
	mock.now = base + 22 * 3600 + 55 * 60
	newSession(0)
	check(c.recap.pending and R.Summary(false) and R.Summary(false).when == "today", "ten minutes later, the same evening: «Oggi»")
	mock.now = base + 23 * 3600 + 30 * 60
	check(math.floor(mock.now / 86400) == c.recap.d and R.Pending() and has(f.line:GetText(), "Il tuo oro ieri: "), "after midnight on the player's clock, the server's day the same: «Ieri»: " .. tostring(f.line:GetText()))
	date, mock.now = realDate, realNow
	f:Hide()
	ns.Items.Copy, ns.Print = copy, p0
end

io.write(string.format("today tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
