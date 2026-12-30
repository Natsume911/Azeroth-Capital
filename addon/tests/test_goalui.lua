-- Tests of «Obiettivo da zero» as the player sees it (Goal.lua's card,
-- the terminal's Today, Hud.lua's bar, Recap.lua's card, the Next step
-- key) against the simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_goalui.lua
--
-- The goal's card in every state (none: the invitation and its two
-- clicks; set: measuring, the odds and the likely day, not likely within
-- the horizon; reached; the deadline passed), changed and cleared from the
-- card; the next three steps (the first the one action of Today, the bar
-- and the key; the two after it in rows with a button each); the bar's
-- goal line; the session's card with a goal; and the guard: a page drawn
-- never works the odds out.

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

-- The world catalogue's pack, loadable on demand (as test_world.lua).
C_AddOns.GetAddOnInfo = function(name)
	if name ~= "AzerothCapital_World" then return nil, nil, nil, false, "MISSING" end
	return name, "Azeroth Capital - World", "", true, "DEMAND_LOADED"
end
C_AddOns.LoadAddOn = function(name)
	if name ~= "AzerothCapital_World" then return false, "MISSING" end
	dofile("world_fixture.lua")
	return true
end
local inside, fighting = false, false
function IsInInstance() return inside, inside and "party" or "none" end
function InCombatLockdown() return fighting end
local NAMES = { [1429] = "Elwynn Forest", [1436] = "Westfall" }
C_Map.GetMapInfo = function(id) return { mapID = id, name = NAMES[id] or "?", parentMapID = 0 } end

-- Timers: at once (the mock's), or kept until run (`held`), as frames.
local held
local atOnce = C_Timer.After
C_Timer.After = function(delay, f)
	if held then held[#held + 1] = f else atOnce(delay, f) end
end
local function frames()
	local n = 0
	while held and held[1] do
		local f = table.remove(held, 1)
		f()
		n = n + 1
		if n > 100000 then break end
	end
	return n
end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
mock.fire("PLAYER_ENTERING_WORLD", true, false)
-- (No window of the game's is open: the mock's are shown until hidden.)
AuctionHouseFrame:Hide()
ProfessionsFrame:Hide()
local db = AzerothCapitalDB
db.settings.autoScan = false
db.guide = { done = mock.now }
AzerothCapitalAppData = nil
local G, H, T, U, R, S, L = ns.Goal, ns.Home, ns.Terminal, ns.Hud, ns.Recap, ns.Session, ns.Learn
check(G and H and T and U and R and #ns.MissingFiles() == 0, "the files load")

local GOLD = 10000
local guid = UnitGUID("player")
mock.player.money = 1
mock.player.level = 38
mock.position = { map = 1429, x = 0.4125, y = 0.655, name = "Elwynn Forest" }
ns.SetLanguage("it")

-- The Monte Carlo counted: how many times the odds were worked out.
local sims = 0
local simulate = G.Simulate
G.Simulate = function(input)
	sims = sims + 1
	return simulate(input)
end

local c = db.characters[guid]
ns.World.Ensure()
ns.Touch()
T.ShowTab("today")
local p = T.panes.today
local g = p.goal
-- (What the mock's widgets do not keep: a bar's value, a frame's height.)
local function keeps(w)
	rawset(w, "SetValue", function(self, v) self.value = v end)
	rawset(w, "SetHeight", function(self, v) self.height = v end)
end
keeps(g.bar)
local function labels(list)
	local out = {}
	for _, b in ipairs(list) do if b:IsShown() then out[#out + 1] = b.label:GetText() end end
	return table.concat(out, " ")
end
local function chip(list, label)
	-- (Under level 40, 100g is the riding training's too: "100g mount".)
	for _, b in ipairs(list) do if b:IsShown() and (b.label:GetText() == label or b.label:GetText() == label .. " mount") then return b end end
end

-- ------------------------------------------------ no goal: the invitation
do
	local card = G.Card()
	check(card.state == "none" and G.Steps() == nil and G.BarText() == nil, "no goal: the card says so, no steps, no line for the bar")
	check(g:IsShown() and g.words.goal:GetText() == "Obiettivo:" and g.words.by:GetText() == "entro" and not g.words.play:IsShown(),
		"the invitation reads as a sentence: " .. tostring(g.words.goal:GetText()) .. " … " .. tostring(g.words.by:GetText()))
	check(labels(g.amounts) == "10g 50g 100g mount 250g 500g", "with 1 copper: the next round amount, then the presets, the riding training named: " .. labels(g.amounts))
	check(labels(g.spans) == "1 settimana 2 settimane 1 mese" and labels(g.times) == "", "the deadlines; the play time comes after: " .. labels(g.spans))
	check(g.hide:IsShown() and not g.change:IsShown() and not g.clear:IsShown() and not g.bar:IsShown(), "its close button; nothing of a goal set")
	check(not p.goalSteps[1]:IsShown() and T.HOME.stepsH == 0 and T.HOME.goalH > 0 and T.HOME.goalH <= 40, "one line of chips over the one action: " .. T.HOME.goalH)
	check(H.Hero().source ~= "goal", "no goal: the one action is the guide's or the list's")
	ns.SetLanguage("en")
	T.Refresh()
	check(g.words.goal:GetText() == "Goal:" and g.words.by:GetText() == "within" and labels(g.spans) == "1 week 2 weeks 1 month", "in English: " .. labels(g.spans))
	ns.SetLanguage("it")
	T.Refresh()
	-- With gold: only amounts above it, three at least.
	mock.player.money = 60 * GOLD
	ns.Touch()
	T.Refresh()
	check(labels(g.amounts) == "100g mount 250g 500g", "with 60g: what is above it: " .. labels(g.amounts))
	mock.player.money = 600 * GOLD
	ns.Touch()
	T.Refresh()
	check(labels(g.amounts) == "1000g 2500g 5000g", "with 600g: the next round amounts: " .. labels(g.amounts))
	mock.player.money = 1
	ns.Touch()
	-- Put away, and back with /ac goal.
	g.hide:Click()
	check(T.GoalHidden() and db.settings.goalInvite == false and not g:IsShown() and T.HOME.goalH == 0, "the close button: the invitation put away, remembered")
	mock.printed = {}
	ns.Command("goal")
	check(not T.GoalHidden() and db.settings.goalInvite == nil and g:IsShown() and has(table.concat(mock.printed, "\n"), "sceglilo in Oggi con due clic"),
		"/ac goal brings it back, and says where: " .. table.concat(mock.printed, " | "))
end

-- ------------------------------------------------ two clicks set the goal
do
	sims = 0
	chip(g.amounts, "100g"):Click()
	check(G.Get() == nil and T.goalPick and T.goalPick.target == 100 * GOLD and chip(g.amounts, "100g").on:IsShown(), "the first click: the amount chosen, in gold, nothing set yet")
	chip(g.spans, "1 settimana"):Click()
	local goal = G.Get()
	check(goal and goal.target == 100 * GOLD and goal.days == 7 and goal.chip == "usual" and T.goalPick == nil, "the second click: 100g in a week at the usual time")
	check(c.goal.t == 100 * GOLD and c.goal.d == 7 and c.goal.chip == "usual", "saved on the character")
end

-- A day by the player's calendar, as the card says it.
do
	local now = mock.now
	check(G.WhenText(now, "it", now) == "oggi" and G.WhenText(now + 86400, "en", now) == "tomorrow", "today and tomorrow")
	local t = os.date("*t", now + 3 * 86400)
	local days = { "domenica", "lunedì", "martedì", "mercoledì", "giovedì", "venerdì", "sabato" }
	check(G.WhenText(now + 3 * 86400, "it", now) == days[t.wday], "within a week: the day's name: " .. G.WhenText(now + 3 * 86400, "it", now))
	local far = os.date("*t", now + 20 * 86400)
	local text = G.WhenText(now + 20 * 86400, "it", now)
	check(text:match("^il " .. far.day .. " %a+$") ~= nil, "further: the date: " .. text)
	check(G.WhenText(now + 20 * 86400, "en", now):match("^" .. far.day .. " %u%a+$") ~= nil, "and in English: " .. G.WhenText(now + 20 * 86400, "en", now))
	-- The article elided before 8 and 11, as the app says it (goal.rs).
	local later = os.date("*t", now + 40 * 86400)
	local function on(day) return os.time({ year = later.year, month = later.month, day = day, hour = 12 }) end
	local eighth, eleventh, twelfth = G.WhenText(on(8), "it", now), G.WhenText(on(11), "it", now), G.WhenText(on(12), "it", now)
	check(eighth:match("^l'8 %a+$") and eleventh:match("^l'11 %a+$") and twelfth:match("^il 12 %a+$"), "«l'8», «l'11», «il 12»: " .. eighth .. ", " .. eleventh .. ", " .. twelfth)
	check(G.WhenText(on(8), "en", now):match("^8 %u%a+$") ~= nil, "in English the date alone: " .. G.WhenText(on(8), "en", now))
	check(G.PercentText(0.352) == "35%" and G.PercentText(0.01) == "meno del 5%" and G.PercentText(0.99, "en") == "over 95%" and G.PercentText(0.5) == "50%",
		"a chance to the nearest 5%, and its ends in words")
end

local deadline = G.WhenText(G.Get().deadline, "it")

-- ------------------------------------- set, nothing measured: farm first
do
	local card = G.Card()
	check(card.state == "measure" and card.title == "100g entro " .. deadline .. ": farma 10 minuti e ti dico le probabilità", "nothing measured: the odds wait, said so: " .. tostring(card.title))
	check(g.title:IsShown() and has(g.title:GetText(), card.title) and g.bar:IsShown() and g.bar.value == card.progress and card.progress < 0.001,
		"the card: the line, the bar from nothing")
	check(has(g.have:GetText(), "1c di 100g") and has(g.have:GetText(), "45 min al giorno"), "the gold now of the target, the play time: " .. tostring(g.have:GetText()))
	check(g.change:IsShown() and g.change:GetText() == "Cambia" and g.clear:IsShown() and g.clear:GetText() == "Togli" and not g.hide:IsShown() and labels(g.amounts) == "",
		"Cambia and Togli; the chips are gone")
	check(not g.lever:IsShown(), "no lever before the odds")
	local steps = card.steps
	check(#steps >= 1 and steps[1].measure and has(steps[1].text, "Misura:") and has(steps[1].text, "10 min"), "the honest first step: farm 10 minutes: " .. tostring(steps[1] and steps[1].text))
	-- The one action is that step, with the way there.
	local hero = H.Hero()
	check(hero.source == "goal" and has(hero.title, "Misura:") and hero.figures == nil and has(hero.detail, "non ancora misurato"), "the one action is the goal's first step: " .. tostring(hero.title) .. " · " .. tostring(hero.detail))
	check(hero.button.kind == "action" and hero.button.label == "Portami lì", "its button: the way to the spot: " .. tostring(hero.button.label))
	check(has(p.guideTitle:GetText(), "Misura:") and p.guideButton:IsShown() and p.guideButton:GetText() == "Portami lì", "on Today's card: " .. tostring(p.guideTitle:GetText()))
	ns.SetLanguage("en")
	local en = G.Card()
	check(has(en.title, "100g by ") and has(en.title, ": farm 10 minutes and I'll tell you the odds"), "in English: " .. en.title)
	ns.SetLanguage("it")
	T.Refresh()
end

-- ------------------------------------------- measured: the odds, the steps
do
	-- The player's own pace on the wolf.
	c.farm = { s = { { m = 1429, at = mock.now - 4000, e = mock.now - 2600, s = 1392, c = 18745, k = 23, src = { c990701 = "23;18745;" } } },
		t = { c990701 = "23;1392;1;0;" .. mock.now .. ";" } }
	ns.Touch()
	sims = 0
	-- Drawn with the work held back: nothing is worked out in the draw.
	held = {}
	T.Refresh()
	check(sims == 0, "Today drawn: no odds worked out in the draw: " .. sims)
	local card = G.Card()
	check(card.state == "working" and has(card.title, "calcolo le probabilità…") and has(g.title:GetText(), "calcolo le probabilità…"), "the work is on its way, said so: " .. tostring(card.title))
	check(#card.steps >= 1 and card.steps[1].place == "farm" and not card.steps[1].measure, "the steps are there at once: they need no odds: " .. tostring(card.steps[1] and card.steps[1].text))
	T.Refresh()
	T.Refresh()
	check(sims == 0, "drawn again and again: still none: " .. sims)
	-- The frames after: the odds, then the levers.
	frames()
	held = nil
	local worked = sims
	check(worked >= 1 and worked <= 6, "worked out once over the next frames (the odds, then one for each lever): " .. worked)
	card = G.Card()
	check((card.state == "set" or card.state == "hard") and card.odds and card.odds.measurable, "the odds are there: " .. tostring(card.title))
	check(has(card.title, "100g entro " .. deadline .. ": ") and (has(card.title, "%") and (has(card.title, " · probabile entro ") or has(card.note, "non è probabile nemmeno in 120 giorni"))),
		"one plain line: the target, the deadline, the odds, the likely day: " .. card.title)
	check(has(g.title:GetText(), card.title), "on the card: " .. tostring(g.title:GetText()))
	-- The guard: drawing does not work them out again.
	for _ = 1, 20 do
		T.Refresh()
		U.Refresh()
		G.Card()
		H.Hero()
	end
	check(sims == worked, "twenty draws of Today, the bar and the one action: no odds worked out: " .. (sims - worked))
	-- The gold moves a little: nothing for five minutes; then once.
	mock.player.money = 2 * GOLD
	ns.Touch()
	T.Refresh()
	check(sims == worked, "the gold moved: not again within five minutes")
	mock.now = mock.now + G.ODDS_EVERY + 1
	ns.Touch()
	T.Refresh()
	check(sims > worked, "after five minutes: worked out again")
	worked = sims
	T.Refresh()
	check(sims == worked, "and kept")
	-- Never in combat.
	mock.now = mock.now + G.ODDS_EVERY + 1
	mock.player.money = 3 * GOLD
	ns.Touch()
	fighting = true
	check(G.Work() == false and G.Shown().odds ~= nil and sims == worked, "in combat: nothing worked out, what is kept is shown")
	-- /ac goal in combat, the play time changed by it: the odds kept are
	-- said, none worked out (they come after the fight).
	mock.printed = {}
	ns.Goal.Command("long")
	check(sims == worked and G.Get().chip == "long" and has(table.concat(mock.printed, "\n"), "Entro la scadenza:"),
		"/ac goal in combat: nothing worked out, the odds kept said: " .. (sims - worked) .. " · " .. table.concat(mock.printed, " | "))
	ns.Goal.Command("usual")
	check(sims == worked and G.Get().chip == "usual", "and back: still nothing worked out")
	fighting = false
	T.ShowTab("today")
	check(sims > worked, "after the fight: worked out")
	-- The work takes longer than half a minute (many fights, few frames a
	-- second) and the bar is drawn all along: one round of it, not one more
	-- each half minute.
	local function round(draws)
		mock.now = mock.now + G.ODDS_EVERY + 1
		mock.player.money = mock.player.money + 2 * GOLD
		ns.Touch()
		worked, held = sims, {}
		for _ = 1, draws do
			T.Refresh()
			mock.now = mock.now + 31
			ns.Touch()
		end
		frames()
		held = nil
		return sims - worked
	end
	local one = round(1)
	local four = round(4)
	check(one >= 1 and four == one, "drawn for two minutes while the odds are worked out: once: " .. four .. " simulations against " .. one)
	T.Refresh()
	check(not G.Shown().pending, "and the odds are there")
	mock.player.money = 1
	ns.Touch()
	mock.now = mock.now + G.ODDS_EVERY + 1
	T.Refresh()
end

-- The steps: the first is the one action; the two after it in rows.
do
	local card = G.Card()
	local steps = card.steps
	check(#steps == 3, "three steps at a time: " .. #steps)
	local hero = H.Hero()
	check(steps[1].place == "farm" and has(steps[1].text, "Farma 30 min: Demo ") and has(steps[1].text, "(~"), "the first step: a farm block of the usual chip, with what it makes: " .. steps[1].text)
	check(hero.source == "goal" and hero.step == steps[1] and has(steps[1].text, hero.title) and has(hero.title, "Farma 30 min: Demo ") and not has(hero.title, "(~"),
		"the first step is the one action, its gold said apart: " .. tostring(hero.title))
	check(hero.gold == steps[1].gold and hero.minutes == 30 and has(hero.figures, "Circa") and has(hero.figures, "~30 min") and hero.rate and hero.rate > 0,
		"about how much, in how long: " .. tostring(hero.figures))
	check(has(hero.detail, "il tuo ritmo qui (1 sessione)") or has(hero.detail, "il tuo ritmo in altri posti"), "where its figure comes from: " .. tostring(hero.detail))
	check(hero.button.kind == "action" and hero.button.label == "Portami lì" and hero.o.kind == "farm" and hero.o.strategy == "farm" and steps[1].keys[1] == "farm:" .. tostring(hero.o.farm),
		"its button: the way to the spot; what Learn is told: a creature farmed")
	check(has(p.guideTitle:GetText(), hero.title) and p.guideButton:IsShown() and p.guideButton:GetText() == "Portami lì", "Today's one action: " .. tostring(p.guideTitle:GetText()))
	-- Its button pressed: the way set, a step taken on the addon's advice.
	local before = R.steps
	mock.userWaypoint = nil
	p.guideButton:Click()
	check(R.steps == before + 1, "pressed: a step taken on the addon's advice")
	check(mock.userWaypoint ~= nil, "and the way to the spot set (the game's pin)")
	local acted = c.learn and c.learn.a and c.learn.a[#c.learn.a]
	check(acted and acted.k == "farm" and acted.key == hero.o.farm and acted.h and acted.h > 0, "Learn is told what was acted on: the spot and its gold an hour")
	-- The rows under the one action.
	local r1, r2 = p.goalSteps[1], p.goalSteps[2]
	check(r1:IsShown() and r2:IsShown() and has(r1.text:GetText(), "2.") and has(r1.text:GetText(), steps[2].text) and has(r2.text:GetText(), "3.") and has(r2.text:GetText(), steps[3].text),
		"the two after it, numbered: " .. tostring(r1.text:GetText()) .. " / " .. tostring(r2.text:GetText()))
	check(T.HOME.stepsH == 2 * T.HOME.stepH + 4, "the list moves down by them")
	local any = false
	for i, row in ipairs(p.goalSteps) do
		local a = H.StepAction(steps[i + 1], card.acts)
		check((row.go:IsShown() and a ~= nil and a.kind == "action") or (not row.go:IsShown() and (a == nil or a.kind ~= "action")), "row " .. (i + 1) .. ": a button where there is something to press")
		any = any or row.go:IsShown()
	end
	check(steps[2].place ~= "farm" and has(steps[2].text, "vendi il bottino"), "after the farm block, the trip that sells its loot: " .. steps[2].text)
	-- Refilled as each is done: ten minutes farmed, the first block is shorter.
	ns.Farming.cur = { m = 1429, at = mock.now - 600, e = mock.now, s = 600, n = 1, c = 0, x = 0, src = {} }
	ns.Touch()
	local again = G.Card().steps
	check(#again == 3 and again[1].minutes == 20, "ten minutes farmed: the block has twenty left, three steps still: " .. tostring(again[1].text))
	ns.Farming.cur = nil
	ns.Touch()
end

-- Where the player stands at the step's place with the guide's own step
-- there (the key's action at the auction house, an errand): that button.
-- The app's new data to load comes before the goal's step.
do
	local next, at = S.Next, S.at
	local step = G.Card().steps[1]
	S.at = step.place
	S.Next = function() return { title = "guide", button = { kind = "key", label = "Avanti alla casa d'aste", enabled = true } } end
	local hero = H.Hero()
	check(hero.source == "goal" and hero.button.kind == "guide" and hero.button.key == true and hero.button.label == "Avanti alla casa d'aste",
		"at the step's place: the guide's own button there, the goal's words")
	S.at = "mail"
	hero = H.Hero()
	check(hero.source == "goal" and hero.button.kind == "action", "elsewhere: the step's own button")
	S.Next = function() return { title = "Carica i dati nuovi", button = { kind = "reload", label = "Carica" } } end
	hero = H.Hero()
	check(hero.source == "guide" and hero.button.kind == "guide", "new data from the app: loaded first")
	S.Next, S.at = next, at
end

-- The Next step key serves the goal's first step.
do
	mock.printed = {}
	local before = R.steps
	AzerothCapital_Next()
	local said = table.concat(mock.printed, "\n")
	check(has(said, "Farma 30 min: Demo ") and has(said, G.Card().steps[1].text), "the key says the goal's first step: " .. said)
	check(R.steps == before + 1, "and takes it (the way there): a step on the addon's advice")
	local M = ns.Meter
	check(M.Shown() and has(M.frame.title:GetText(), "Farma 30 min: Demo ") and has(M.frame.goal:GetText(), "Obiettivo:") and M.frame.stop:IsShown(),
		"the farm set off to stays on screen, in the goal's own words: " .. tostring(M.frame and M.frame.title:GetText()))
	M.Stop()
end

-- The bar: the one action is the goal's step, and the goal's thin line.
do
	U.SetOn(true)
	local f = U.frame
	keeps(f.goalBar)
	keeps(f)
	U.Refresh()
	check(f and f:IsShown() and has(f.title:GetText(), "Farma 30 min: Demo "), "the bar's line: the goal's first step: " .. tostring(f and f.title:GetText()))
	local text, progress = U.GoalLine()
	check(has(text, "Obiettivo: 1c di 100g") and has(text, " entro " .. deadline) and progress < 0.001, "the goal's line: how far, the odds by the deadline: " .. tostring(text))
	check(f.goal:IsShown() and f.goal:GetText() == text and f.goalBar:IsShown() and f.goalBar.value == progress and f.height == U.GOAL_H, "shown under the step, with its thin bar")
	check(f.button:IsShown() and f.button:GetText() == "Portami lì", "its button: the step's")
	ns.SetLanguage("en")
	U.Refresh()
	check(has(f.goal:GetText(), "Goal: 1c of 100g") and has(f.goal:GetText(), " by "), "in English: " .. tostring(f.goal:GetText()))
	ns.SetLanguage("it")
	U.Refresh()
end

-- A step's button, by what the step is (Home.lua H.StepAction): the first
-- step of it from where the player stands, through what the addon has.
do
	local place = { map = 1429, x = 0.5, y = 0.5 }
	local placeFor, at = S.PlaceFor, S.at
	S.PlaceFor = function(kind) return (kind == "auction" or kind == "merchant") and place or nil end
	local acts = {
		{ key = "farm:c1", rep = "hourly", kind = "farm", farm = "c1", spot = place, perHour = 5000, what = "Farma X" },
		{ key = "farm:o1", rep = "hourly", kind = "gather", farm = "o1", spot = place, perHour = 4000, what = "Raccogli Y" },
		{ key = "junk", rep = "once", kind = "junk", what = "Vendi al mercante 3 oggetti" },
		{ key = "sell", rep = "once", kind = "sell", item = 2447, what = "Metti all'asta 2 oggetti delle borse" },
		{ key = "craft:1", rep = "daily", kind = "craft", row = { kind = "craft", prof = "Alchemy", spell = 2330, what = "Crea 5 pozioni", gold = 900 } },
		{ key = "nothing", rep = "once", kind = "junk" },
	}
	local a, o = H.StepAction({ place = "farm", keys = { "farm:c1" }, gold = 2500 }, acts)
	check(a and a.kind == "action" and a.label == "Portami lì" and o.kind == "farm" and o.strategy == "farm" and o.farm == "c1" and o.hour == 5000, "a farm block: the way to the spot; a creature is farming")
	a, o = H.StepAction({ place = "farm", keys = { "farm:o1" } }, acts)
	check(a and o.strategy == "gather" and o.farm == "o1", "a herb or a vein: gathering, for the player's own results")
	a = H.StepAction({ place = "merchant", keys = { "farm:c1" } }, acts)
	check(a and a.kind == "action" and a.label == "Portami lì", "the trip that sells the loot: the way to a merchant")
	a = H.StepAction({ place = "merchant", keys = { "junk" } }, acts)
	check(a and a.label == "Portami lì", "the bags to a merchant: the way there")
	S.at = "merchant"
	check(H.StepAction({ place = "merchant", keys = { "junk" } }, acts) == nil, "at the merchant already: selling is the player's own click, no button")
	S.at = at
	a, o = H.StepAction({ place = "auction", keys = { "sell" } }, acts)
	check(a and a.label == "Portami lì" and o.kind == "sell" and o.item == 2447, "goods to post, away from the auction house: the way there")
	AuctionHouseFrame:Show()
	a = H.StepAction({ place = "auction", keys = { "sell" } }, acts)
	check(a and a.label == "Mettilo nella finestra di vendita", "at the auction house: the item put in the game's sell window (posting stays the player's click): " .. tostring(a and a.label))
	AuctionHouseFrame:Hide()
	a, o = H.StepAction({ place = "craft", keys = { "craft:1" } }, acts)
	local own = H.Action(acts[5].row)
	check(o == acts[5].row and ((a == nil and own == nil) or (a ~= nil and own ~= nil and a.kind == own.kind and a.label == own.label)), "a ranked row's step: that row's own button (a profession opens by its secure button)")
	a, o = H.StepAction({ place = "merchant", keys = { "junk", "sell" } }, acts)
	check(a and o.kind == "junk", "a trip of several things: the first with something to press")
	S.PlaceFor = function() return nil end
	local here = ns.World.MerchantHere
	a = here() and H.StepAction({ place = "merchant", keys = { "junk" } }, acts)
	check(not here() or a and a.label == "Portami lì", "none met: the catalogue's merchant of this map")
	ns.World.MerchantHere = function() return nil end
	check(H.StepAction({ place = "merchant", keys = { "junk" } }, acts) == nil and H.StepAction({ place = "x", keys = { "unknown" } }, acts) == nil and H.StepAction(nil) == nil,
		"no place known, or nothing it names: no button, never a made-up one")
	S.PlaceFor, ns.World.MerchantHere = placeFor, here
end

-- ------------------------------------------------------ change and clear
do
	local at = c.goal.at
	g.change:Click()
	check(T.goalPick and T.goalPick.changing and g.words.play:IsShown() and g.words.play:GetText() == "giocando" and labels(g.times) == "Poco tempo Il solito Tanto tempo",
		"Cambia: the chips again, the play time among them: " .. labels(g.times))
	check(chip(g.amounts, "100g").on:IsShown() and chip(g.spans, "1 settimana").on:IsShown() and chip(g.times, "Il solito").on:IsShown(), "the goal's own chosen")
	check(g.cancel:IsShown() and g.cancel:GetText() == "Annulla" and not p.goalSteps[1]:IsShown(), "Annulla; the steps' rows give way to the chips")
	check(chip(g.times, "Tanto tempo").tip[2] == "90 minuti al giorno", "a play time's minutes on hover: " .. tostring(chip(g.times, "Tanto tempo").tip[2]))
	chip(g.times, "Tanto tempo"):Click()
	local goal = G.Get()
	check(goal.chip == "long" and goal.minutes == 90 and goal.target == 100 * GOLD and goal.days == 7 and T.goalPick == nil, "one click changes one thing: plenty of time")
	check(c.goal.at == at, "the play time alone changed: the deadline stays")
	check(has(g.have:GetText(), "90 min al giorno") and has(G.Card().steps[1].text, "Farma 45 min"), "the steps follow the chip: blocks of 45 minutes: " .. G.Card().steps[1].text)
	g.change:Click()
	g.cancel:Click()
	check(T.goalPick == nil and G.Get().chip == "long" and g.change:IsShown(), "Annulla: nothing changed")
	g.change:Click()
	chip(g.spans, "1 mese"):Click()
	check(G.Get().days == 30 and G.Get().chip == "long" and c.goal.at >= at, "another deadline: a month from now")
	g.clear:Click()
	check(G.Get() == nil and c.goal == nil and G.Card().state == "none" and g.words.goal:IsShown() and H.Hero().source ~= "goal", "Togli: no goal, the invitation again, the one action the list's")
	check(not U.frame.goal:IsShown() or U.GoalLine() == nil, "the bar's line goes with it")
	U.Refresh()
	check(not U.frame.goal:IsShown() and U.frame.height == U.H, "the bar back to its height")
end

-- --------------------------------------- not feasible, reached, expired
do
	G.Set(500 * GOLD, 7, "short")
	G.Forget()
	T.Refresh()
	local card = G.Card()
	check(card.state == "hard" and has(card.title, "500g entro ") and has(card.title, ": meno del 5%") and card.note == "Con questo piano non è probabile nemmeno in 120 giorni.",
		"500g in a week with 20 minutes a day: said as it is: " .. tostring(card.title) .. " / " .. tostring(card.note))
	check(g.note:IsShown() and g.note:GetText() == card.note, "on the card, under the bar")
	check(card.lever == nil or has(card.lever, "Aiuta di più: "), "the lever, when one helps: " .. tostring(card.lever))
	check(#card.steps >= 1 and has(card.steps[1].text, "Farma 20 min") and H.Hero().source == "goal", "the steps go on all the same, in blocks of the chip: " .. tostring(card.steps[1] and card.steps[1].text))
	ns.SetLanguage("en")
	check(has(G.Card().title, ": under 5%") and G.Card().note == "With this plan it is not likely even in 120 days.", "in English: " .. G.Card().title .. " / " .. tostring(G.Card().note))
	ns.SetLanguage("it")
	-- A goal within reach: likely by a day, and the lever in one line.
	G.Set(10 * GOLD, 30, "usual")
	G.Forget()
	T.Refresh()
	card = G.Card()
	check(card.state == "set" and has(card.title, "10g entro ") and has(card.title, "% · probabile entro ") and has(card.note, "Qui vicino forse rende di più: Demo Ogre") and g.note:IsShown(), "10g in a month: the odds and the likely day, a better spot nearby offered beside them: " .. tostring(card.title) .. " / " .. tostring(card.note))
	if card.lever then
		check(has(card.lever, "Aiuta di più: ") and has(card.lever, "%") and g.lever:IsShown() and has(g.lever:GetText(), card.lever), "the lever in one line, with what it does: " .. card.lever)
	end
	-- Reached.
	mock.player.money = 12 * GOLD
	ns.Touch()
	T.Refresh()
	card = G.Card()
	check(card.state == "achieved" and card.title == "Obiettivo raggiunto: 10g" and card.line == "Scegli il prossimo:" and card.progress == 1, "the gold is there: said: " .. tostring(card.title))
	check(g.title:IsShown() and has(g.title:GetText(), "Obiettivo raggiunto: 10g") and labels(g.amounts) == "25g 50g 100g mount 250g 500g" and labels(g.times) ~= "",
		"with the chips for the next: " .. labels(g.amounts))
	check(G.Steps() == nil and H.Hero().source ~= "goal" and not p.goalSteps[1]:IsShown(), "no step of a goal reached: the one action is the list's again")
	check(U.GoalLine() == "Obiettivo raggiunto: 10g", "the bar says it too")
	chip(g.amounts, "50g"):Click()
	chip(g.spans, "2 settimane"):Click()
	check(G.Get().target == 50 * GOLD and G.Get().days == 14 and G.Get().chip == "usual" and G.Card().state ~= "achieved", "two clicks: the next goal, at the same play time")
	-- The deadline passed.
	mock.now = mock.now + 15 * 86400
	ns.Touch()
	T.Refresh()
	card = G.Card()
	check(card.state == "expired" and card.title == "Tempo scaduto: sei a 12g di 50g" and G.Steps() == nil, "the deadline passed: said, with how far: " .. tostring(card.title))
	check(has(g.title:GetText(), "Tempo scaduto") and labels(g.amounts) == "25g 50g 100g mount 250g 500g", "and the chips for the next")
	ns.SetLanguage("en")
	check(G.Card().title == "Time is up: you are at 12g of 50g" and G.Card().line == "Choose the next one:", "in English: " .. G.Card().title)
	ns.SetLanguage("it")
	-- The same goal chosen again: its deadline starts again.
	chip(g.amounts, "50g"):Click()
	chip(g.spans, "2 settimane"):Click()
	check(G.Get().daysLeft == 14 and G.Card().state ~= "expired", "the same goal again after its deadline: two weeks from now")
	G.Clear()
	mock.player.money = 1
	ns.Touch()
end

-- -------------------------------------- the session's card with a goal
do
	mock.fire("PLAYER_LOGIN")
	mock.fire("PLAYER_ENTERING_WORLD", true, false)
	check(R.Goal() == nil and not R.Qualifies(), "no goal, nothing made: no card")
	G.Set(100 * GOLD, 7, "usual")
	G.Forget()
	T.Refresh()
	check(R.Goal() == nil, "a session under five minutes is no checkpoint")
	-- Thirty minutes played, 80 silver made.
	local P = ns.Play
	local day = math.floor(mock.now / 86400)
	local d = P.Day(c, day)
	c.play[day] = nil
	c.goal.open.s = d.seconds
	c.goal.open.d = day
	local function played(seconds)
		local Pd = P.Day
		P.Day = function(ch, dd)
			local out = Pd(ch, dd)
			if dd == day then return { seconds = c.goal.open.s + seconds } end
			return out
		end
		return function() P.Day = Pd end
	end
	local restore = played(1800)
	mock.player.money = 1 + 8000
	ns.Touch()
	local s = R.Goal()
	check(s and math.abs(s.minutes - 30) < 1e-6 and s.real == 8000 and s.planned and s.planned > 0 and s.p ~= nil, "thirty minutes: planned and real, the odds now")
	local text = G.SessionText(s)
	check(has(text, "Sessione: previsto +") and has(text, ", reale +80s") and has(text, " · 100g entro ") and has(text, "%"), "the line: " .. tostring(text))
	check(has(G.SessionText(s, "en"), "This session: planned +") and has(G.SessionText(s, "en"), ", real +80s") and has(G.SessionText(s, "en"), "100g by "), "in English: " .. G.SessionText(s, "en"))
	check(R.Qualifies() and not R.Earned(), "a goal's checkpoint has a card whatever it made, advice followed or not")
	local count = db.recapCount or 0
	check(R.OnEnd() and R.frame:IsShown() and has(R.frame.line:GetText(), "Il tuo oro oggi: ") and has(R.frame.line:GetText(), "+80s"), "the card, in its own honest words: " .. tostring(R.frame.line:GetText()))
	check(R.frame.goal:IsShown() and R.frame.goal:GetText() == G.SessionText(R.Goal()), "and the goal's line under them: " .. tostring(R.frame.goal:GetText()))
	check((db.recapCount or 0) == count + 1, "a session that made gold counts as before")
	check(not R.frame.said:IsShown() and R.SaidText(true) == nil, "one session: nothing to sum yet")
	-- What was planned and made over the last ten, from the third.
	R.Cancelled()
	local saved = G.Checkpoints
	local past = {}
	G.Checkpoints = function() return past end
	local function add(planned, gold) past[#past + 1] = { at = mock.now - (100 - #past) * 3600, minutes = 40, gold = gold, planned = planned, planned_minutes = 60 } end
	add(20000, 15000)
	add(nil, 90000)
	check(R.SaidText() == nil and R.SaidText(true) == nil, "two with a forecast, this one with them: not yet")
	add(20000, -5000)
	add(20000, 14000)
	check(R.SaidText() == "Le tue ultime 3 sessioni: previsto 6g, fatto 2g 40s", "three with a forecast: planned and made in the purse, a loss counted, one without a forecast left out: " .. tostring(R.SaidText()))
	R.shown = false
	check(R.OnEnd() and R.frame.said:IsShown() and has(R.frame.said:GetText(), "Le tue ultime 4 sessioni: previsto "), "on the session's card, this one with them: " .. tostring(R.frame.said:GetText()))
	for _ = 1, 12 do add(10000, 9000) end
	check(R.SaidText() == "Le tue ultime 10 sessioni: previsto 10g, fatto 9g", "the last ten: " .. tostring(R.SaidText()))
	for k = 1, #past do past[k].gold = -100 end
	check(has(R.SaidText(), "fatto -10s"), "gold lost: said with its sign: " .. tostring(R.SaidText()))
	ns.SetLanguage("en")
	for k = 1, #past do past[k].planned, past[k].gold = 41000, 36000 end
	check(R.SaidText() == "Your last 10 sessions: planned 41g, made 36g", "in English: " .. tostring(R.SaidText()))
	ns.SetLanguage("it")
	G.Checkpoints = saved
	R.Cancelled()
	-- A session that lost gold: said as it is, never asking for a review.
	mock.player.money = 1
	ns.Session.startMoney = 5001
	c.goal.open.g = 5001
	ns.Touch()
	local sum = R.Summary(true)
	check(sum and sum.gold < 0 and sum.goal and has(R.Text(sum), "-"), "a session that lost gold has its card too: " .. tostring(sum and R.Text(sum)))
	check(has(R.GoalText(sum), "reale -"), "real, with its sign: " .. tostring(R.GoalText(sum)))
	db.recapCount, db.recapInvited = 5, nil
	R.shown = false
	check(R.OnEnd() and R.frame.goal:IsShown() and not R.frame.ask:IsShown() and db.recapCount == 5 and db.recapInvited == nil, "no review asked after a session that made nothing")
	R.Cancelled()
	-- Nothing measured: no forecast, said so.
	local none = G.SessionText({ real = 300, target = 100 * GOLD, deadline = mock.now + 86400 })
	check(none == "Sessione: reale +3s, ancora nessuna previsione", "nothing measured to plan with: said: " .. tostring(none))
	check(has(G.SessionText({ planned = 100, real = 200, target = 10 * GOLD, reached = true }), "Obiettivo raggiunto: 10g"), "a goal reached in the session")
	-- The logout keeps it for a card at the next login (no odds worked out
	-- at the logout itself).
	ns.Session.startMoney = 1
	c.goal.open.g = 1
	mock.player.money = 1 + 8000
	ns.Touch()
	R.shown = false
	local before = sims
	mock.now = mock.now + G.ODDS_EVERY + 1
	R.Fold()
	check(sims == before, "the logout works no odds out")
	check(type(c.recap.goal) == "table" and c.recap.goal.real == 8000 and c.recap.pending, "kept for the next login: " .. tostring(c.recap.goal and c.recap.goal.real))
	-- The day's first session, no gold made (gathered, nothing sold yet),
	-- no advice followed, ended by an instant logout: a goal's checkpoint
	-- all the same, its card waits for the next login.
	c.recap = nil
	R.shown, R.steps, R.carried = false, 0, 0
	ns.Session.startMoney = 1
	mock.player.money = 1
	ns.Touch()
	R.Fold()
	check(type(c.recap) == "table" and type(c.recap.goal) == "table" and c.recap.goal.real == 0 and c.recap.pending, "a goal's session that made no gold: kept for the next login")
	check(R.Pending() and R.frame:IsShown() and R.frame.goal:IsShown() and has(R.frame.goal:GetText(), "reale pari"), "and its card shown then: " .. tostring(R.frame.goal:GetText()))
	R.frame:Hide()
	restore()
	-- Without a goal: as before.
	G.Clear()
	R.shown, R.steps = false, 0
	check(not R.Qualifies() and R.Goal() == nil and R.GoalText(R.Summary(true) or {}) == nil, "no goal: the card as it was")
end

-- --------------------------------- what the player's own sessions make
do
	mock.player.money = 1
	ns.Touch()
	G.Set(100 * GOLD, 7, "usual")
	local key = H.Hero().o.farm
	local function spot()
		for _, a in ipairs(G.Activities()) do if a.key == "farm:" .. key then return a end end
	end
	local base = spot()
	check(base and base.perHour and has(base.src, "il tuo ritmo qui (1 sessione)"), "one session there: its own figure, said so")
	local was = base.perHour
	-- Five more there that looted three times as much.
	local one = c.farm.s[1]
	for i = 1, 5 do
		c.farm.s[#c.farm.s + 1] = { m = one.m, at = one.at + i * 10, e = one.e + i * 10, s = one.s, c = 3 * one.c, k = one.k, src = { [key] = "23;" .. 3 * 18745 .. ";" } }
	end
	ns.Touch()
	local own = spot()
	-- 138 kills at (5 × 3 + 1) / 6 of the catalogue's worth, weighed with
	-- 30 of the catalogue's own.
	local each = math.floor((138 * math.floor(815 * 16 / 6 + 0.5) + 30 * ns.World.KillValue(key).per_kill) / 168 + 0.5)
	check(math.abs(own.perHour - each * 23 * 3600 / 1392) < 1 and own.perHour > 2 * was, "their loot counts, weighed with the catalogue's: " .. math.floor(was) .. " then " .. math.floor(own.perHour))
	-- (Its sessions made more than that: the card says both, and why.)
	local made = ns.World.OwnPace(key).made
	check(own.made == made and own.rarer and has(own.src, "hai fatto " .. H.RateText(made) .. ", ma in media lì si raccoglie meno"), "what they made, beside the lower figure: " .. tostring(own.src))
	check(own.learn == nil and has(own.src, "il tuo ritmo qui (6 sessioni)"), "counted once, from the sessions: " .. tostring(own.src))
	check(H.Hero().o.farm == key and has(H.Hero().detail, "il tuo ritmo qui (6 sessioni)"), "said under the one action: " .. tostring(H.Hero().detail))
	-- A spot the market says pays nothing is never moved.
	check(L.Rate("farm", key, { gold = 0, goldHour = 0 }).adjusted.moved == false, "an activity that makes nothing stays as the market says")
	G.Clear()
end

io.write(string.format("goal ui tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
