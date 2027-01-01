-- The path's bar on the game's profession window (NativeCraft.lua): the
-- skill on its way to 300 with the rank's cap and each stretch's end, the
-- next step and what a skill point costs on it, what stands in front of
-- it (a rank, a recipe to learn) and where, the next three stretches on a
-- toggle, a click that picks the recipe in the game's list. With the app's
-- path and with the addon's own. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_pathbar.lua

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
local function plain(text) return (tostring(text or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
local K, L, N = ns.NativeCraft, ns.Leveling, ns.Native
local counts = { [2447] = 3, [765] = 10, [3371] = 65 }
C_Item.GetItemCount = function(id) return counts[id] or 0 end

-- The app's path of Alchemy: a stretch of a known recipe, the rank to
-- learn at 75 (a trainer, and where), a stretch of a recipe known, one of
-- a recipe to buy at auction.
local guid = UnitGUID("player")
local function path()
	return {
		name = "Alchemy", from = 60, to = 150, target = 300, steps = {
			{ k = "c", id = 2330, n = "Minor Healing Potion", a = 60, b = 75, y = 55, g = 95, x = 22, c = 2200, r = 0, v = 400, l = "known", p = 118, m = {}, t = { "Da 60 a 75: circa 22 creazioni." } },
			{ k = "r", rank = "journeyman", n = "Lavorante", a = 75, b = 150, lv = 10, fs = 50, how = "trainer", places = { { "alliance", "Trainer A", "Elwynn Forest", "Goldshire" } },
				t = { "Lavorante (fino a 150).", "Dall'istruttore: Trainer A, Elwynn Forest (Goldshire)." } },
			{ k = "c", id = 3170, n = "Elixir of Lion's Strength", a = 75, b = 110, y = 90, g = 130, x = 44, c = 5000, r = 0, v = 0, l = "known", p = 2454, m = {}, t = {} },
			{ k = "c", id = 9999, n = "Elixir of Wisdom", a = 110, b = 150, y = 120, g = 160, x = 60, c = 9000, r = 500, v = 1000, l = "auction", li = 4567, p = 3383, m = {}, t = {} },
		}, buy = {} }
end
AzerothCapitalAppData = { generated = mock.now - 600, market = ns.Scan.Market(), prices = {}, deals = {}, chars = { [guid] = { shopping = {}, posts = {}, crafts = {}, leveling = { alchemy = path() } } } }
local skill, cap = 62, 75
C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alchemy", skillLevel = skill, maxSkillLevel = cap } end
C_TradeSkillUI.GetRecipeInfo = function(id)
	local names = { [2330] = "Minor Healing Potion", [3170] = "Elixir of Lion's Strength", [9999] = "Elixir of Wisdom" }
	if not names[id] then return nil end
	return { recipeID = id, name = names[id] }
end

-- ---------------------------------------------------------------- the data
do
	local P = K.Progress()
	check(P and P.skill == 62 and P.max == 75 and P.target == 300 and P.slug == "alchemy", "where the skill stands: 62, the rank's cap 75, the path to 300")
	check(#P.lines == 4 and P.lines[1].kind == "craft" and P.lines[2].kind == "rank" and P.lines[3].kind == "craft" and P.lines[4].kind == "learn", "the next step, then three more stretches: " .. #P.lines)
	local rows = L.Rows(L.Path("Alchemy"), 62, 75)
	local c = K.PathCost({ row = rows[1] })
	check(P.lines[1].spell == 2330 and P.lines[1].point == c.point, "the next step's recipe, and what a skill point costs on it (the pane's figure)")
	local first = plain(P.lines[1].text)
	check(first == string.format("Prossimo: %d × Minor Healing Potion, da 62 a 75 · circa %s a punto · a 75: impara Lavorante dall'istruttore", rows[1].crafts, ns.Coins(c.point)),
		"one line: the next step, a point's cost, then what stands in front of the path and where: " .. first)
	check(has(P.lines[1].text, N.HEX.amber .. "a 75: impara Lavorante dall'istruttore|r") and has(P.lines[1].text, N.HEX.gold .. "circa "), "the blocker in amber, the cost in the path's gold")
	check(P.blocker == P.lines[2], "the rank is the next blocker")
	check(plain(P.lines[2].text) == "Poi: Impara Lavorante (fino a 150) dall'istruttore · Trainer A, Elwynn Forest", "the rank's stretch: how and where: " .. plain(P.lines[2].text))
	check(has(plain(P.lines[4].text), "Elixir of Wisdom, da 110 a 150 (da imparare)"), "a recipe still to learn, said: " .. plain(P.lines[4].text))
	-- The ticks: each stretch's end, the rank where it is needed (gold), one a point.
	local ticks = {}
	for _, t in ipairs(P.ticks) do ticks[#ticks + 1] = t.at .. (t.rank and "r" or "") end
	check(table.concat(ticks, ",") == "75r,110,150", "the ticks, the rank's wins at 75: " .. table.concat(ticks, ","))
	-- English.
	ns.SetLanguage("en")
	P = K.Progress()
	check(has(plain(P.lines[1].text), "Next: ") and has(plain(P.lines[1].text), "62 to 75 · about ") and has(plain(P.lines[1].text), "at 75: learn Lavorante at the trainer"), "in English: " .. plain(P.lines[1].text))
	ns.SetLanguage("it")
end

-- ------------------------------------------------------ on the game's window
local ah, prof = mock.installBlizzardFrames()
do
	prof:Show()
	mock.fire("TRADE_SKILL_SHOW")
	check(N.by["craft:path"].state == "attached", "the bar attaches to the game's profession window: " .. tostring(N.by["craft:path"].why))
	local bar = K.bar
	check(bar and bar:IsShown() and _G.AzerothCapitalPathBar == bar, "the bar shows over the window")
	check(rawget(bar, "OnUpdate") == nil and rawget(bar.track, "OnUpdate") == nil, "no work each frame: it is drawn when something moves")
	check(type(rawget(bar.track, "OnSizeChanged")) == "function", "laid out again when the game gives the track its width")
	bar.track.OnSizeChanged(bar.track)
	check(bar:IsShown() and bar.count:GetText() == "62 / 300", "and the same after it")
	check(bar.count:GetText() == "62 / 300", "the skill against 300: " .. tostring(bar.count:GetText()))
	check(bar.lines[1]:IsShown() and not (bar.lines[2] and bar.lines[2]:IsShown()), "compact: one line under the bar")
	check(has(plain(bar.lines[1].text:GetText()), "Prossimo: "), "the next step's line")
	check(bar.toggle:IsShown() and not bar.toggle.open, "a toggle for the next stretches, closed")
	-- A click on the line: its recipe picked in the game's list, its count written.
	mock.craftable[2330] = 30
	bar.lines[1]:Click()
	local form, box = prof.CraftingPage.SchematicForm, prof.CraftingPage.CreateMultipleInputBox
	check(form.recipe and form.recipe.recipeID == 2330, "a click picks the recipe in the game's list")
	check(box.value == L.Rows(L.Path("Alchemy"), 62, 75)[1].crafts, "and the stretch's crafts go in the game's box: " .. tostring(box.value))
	check(#mock.crafted == 0, "nothing crafted: the game's Create button does that")
	-- The toggle: the next three stretches, remembered.
	bar.toggle:Click()
	check(AzerothCapitalDB.settings.pathBarOpen == true and bar.toggle.open, "opened, and remembered")
	check(bar.lines[2]:IsShown() and bar.lines[3]:IsShown() and bar.lines[4]:IsShown(), "four lines: the next step and three stretches")
	mock.onScreen = {}
	bar.lines[2]:Click()
	check(has(table.concat(mock.onScreen, " "), "Dall'istruttore: Trainer A, Elwynn Forest (Goldshire)."), "a click on the rank says where it is learned: " .. table.concat(mock.onScreen, " "))
	bar.lines[3]:Click()
	check(form.recipe.recipeID == 3170, "a click on a later stretch picks its recipe")
	-- Its hover: what the path says, and what a click does.
	GameTooltip.lines = {}
	bar.lines[1].OnEnter(bar.lines[1])
	check(has(table.concat(GameTooltip.lines, "\n"), "Da 60 a 75: circa 22 creazioni.") and has(table.concat(GameTooltip.lines, "\n"), "Clic: la scegli nell'elenco del gioco."), "the line's hover: " .. table.concat(GameTooltip.lines, " / "))
	GameTooltip.lines = {}
	bar.track.OnEnter(bar.track)
	check(has(table.concat(GameTooltip.lines, "\n"), "Alchemy: abilità 62, al massimo 75 con il tuo rango; il percorso va fino a 300."), "the bar's hover: " .. table.concat(GameTooltip.lines, " / "))
	bar.toggle:Click()
	check(AzerothCapitalDB.settings.pathBarOpen == nil and not bar.lines[2]:IsShown(), "closed again")
end

-- ------------------------------------------------------- at the rank's cap
do
	skill = 75
	mock.fire("SKILL_LINES_CHANGED")
	local P = K.progress
	check(P and P.lines[1].kind == "rank" and has(P.lines[1].text, N.HEX.amber), "at the cap: the rank first, in amber")
	check(plain(K.bar.lines[1].text:GetText()) == "Prossimo: Impara Lavorante (fino a 150) dall'istruttore · Trainer A, Elwynn Forest", "what to learn and where: " .. plain(K.bar.lines[1].text:GetText()))
	-- Learned: the next stretch.
	cap = 150
	mock.fire("SKILL_LINES_CHANGED")
	check(K.progress.lines[1].kind == "craft" and K.progress.lines[1].spell == 3170 and K.bar.count:GetText() == "75 / 300", "the rank learned: the next stretch")
end

-- --------------------------------------------- a recipe to learn, in front
do
	skill, cap = 110, 150
	mock.fire("SKILL_LINES_CHANGED")
	local line = K.progress.lines[1]
	check(line.kind == "learn" and line.spell == 9999, "the next recipe is still to learn")
	check(has(plain(line.text), "Per salire: prima compra") and has(plain(line.text), "all'asta") and has(plain(line.text), "a punto"), "what to buy, where, the crafts after, a point's cost: " .. plain(line.text))
	-- Picking held against the addon by this client (NativeCraft.lua
	-- K.MayPick): the click says it, picks nothing.
	AzerothCapitalDB.pickOff = ns.version
	mock.onScreen = {}
	local form = prof.CraftingPage.SchematicForm
	local before = form.recipe
	check(K.PickLine(line) == "said" and form.recipe == before, "no more picked: said")
	AzerothCapitalDB.pickOff = nil
end

-- --------------------------------------------------------- the path's end
do
	skill, cap = 300, 300
	mock.fire("SKILL_LINES_CHANGED")
	check(K.progress and #K.progress.lines == 0 and K.progress.ended == "Sei arrivato." and K.bar.lines[1].text:GetText() == "|cff9e9e9eSei arrivato.|r", "at 300: «Sei arrivato.»")
	check(not K.bar.toggle:IsShown(), "no toggle with nothing ahead")
end

-- ------------------------------------------------ without the app: its own
do
	skill, cap = 62, 75
	AzerothCapitalAppData = nil
	local own = path()
	own.own = true
	local For = ns.Planner.For
	ns.Planner.For = function(slug) if slug == "alchemy" then return own end end
	mock.fire("SKILL_LINES_CHANGED")
	check(K.progress and K.progress.own and K.progress.lines[1].spell == 2330 and K.bar:IsShown(), "the addon's own path, without the app")
	-- No path at all: no bar.
	ns.Planner.For = function() return nil end
	mock.fire("SKILL_LINES_CHANGED")
	check(K.progress == nil and not K.bar:IsShown(), "no path: no bar")
	ns.Planner.For = For
end

-- ------------------------------------------------------------- closed
do
	prof:Hide()
	mock.fire("TRADE_SKILL_CLOSE")
	check(K.RefreshBar() == nil and not K.bar:IsShown(), "the window closed: nothing drawn")
end

io.write(string.format("path bar tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
