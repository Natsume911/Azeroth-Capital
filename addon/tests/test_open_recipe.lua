-- Tests of a proposed craft opened with one click: its profession's window
-- on its recipe, with its quantity (NativeCraft.lua K.Open, Home.lua
-- H.OpenRecipe), against the simulated client with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_open_recipe.lua
--
-- With the writing in the game's windows off too (the game itself picks the
-- recipe); the window closed, open, open on another profession; a fight; a
-- client that refuses it or whose window does not come (the page with the
-- secure buttons instead); the addon's window under the profession's until
-- that closes; an action refused while the recipe shown is held to be the
-- addon's.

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

local ns = mock.loadAddon("../AzerothCapital")
mock.expectErrors("blocked: ")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
mock.installBlizzardFrames()
AuctionHouseFrame:Hide()
local K, H, T, C = ns.NativeCraft, ns.Home, ns.Terminal, ns.CraftQueue
local TS = C_TradeSkillUI
local page, box, form = ProfessionsFrame.CraftingPage, ProfessionsFrame.CraftingPage.CreateMultipleInputBox, ProfessionsFrame.CraftingPage.SchematicForm
local POTION = 2330
ns.Char().recipes = ns.Char().recipes or {}
ns.Char().recipes[POTION] = true
mock.craftable[POTION] = 60

-- The clock in the test's hands: what is put off runs when its time comes.
local clock, waiting = 0, {}
C_Timer.After = function(s, f) waiting[#waiting + 1] = { at = clock + s, f = f } end
local function wait(s)
	clock = clock + s
	local again = true
	while again do
		again = false
		for i, w in ipairs(waiting) do
			if w.at <= clock then
				table.remove(waiting, i)
				w.f()
				again = true
				break
			end
		end
	end
end

-- The game: a recipe asked for opens its profession's window, which has
-- its list a moment later.
local asked, opens = {}, true
local pickIt = TS.OpenRecipe
TS.OpenRecipe = function(id)
	asked[#asked + 1] = id
	if ProfessionsFrame:IsShown() then return pickIt(id) end
	if opens then
		C_Timer.After(0.1, function()
			ProfessionsFrame:Show()
			mock.fire("TRADE_SKILL_SHOW")
			mock.fire("TRADE_SKILL_LIST_UPDATE")
		end)
	end
end
local function close()
	ProfessionsFrame:Hide()
	form.recipe = nil
	box.value = 0
	mock.fire("TRADE_SKILL_CLOSE")
end
local strata
local function watch() T.frame.SetFrameStrata = function(_, s) strata = s end end

-- ------------------------------------------------------- closed, writing off
T.ShowTab("today")
watch()
AzerothCapitalDB.settings.writeBoxes = false
check(not ns.WriteBoxes() and K.MayPick(), "the writing off: the recipe is still picked")
check(H.OpenRecipe(POTION, 40) == true, "a craft's click opens its recipe")
check(asked[1] == POTION, "asked of the game")
wait(1)
check(ProfessionsFrame:IsShown() and form.recipe and form.recipe.recipeID == POTION, "its window open, on it")
check(H.pick == nil, "nothing left to pick")
check(K.Want(POTION) == 40 and box.value ~= 40, "40 to make, said and not written: " .. tostring(box.value))
check(has(K.DetailText(POTION), "Crea 40"), "said on the recipe: " .. tostring(K.DetailText(POTION)))
check(strata == "LOW" and T.lowered.craft, "the addon's window goes under the profession's")
check(T.tab == "today" and T.frame:IsShown(), "and stays as it was")
wait(5)
check(not K.shut and not K.missed, "the window came: nothing to note")
-- Made one by one: as many less.
mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", POTION)
check(K.ChosenLeft(POTION) == 39, "one made: 39 left")
mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", 2332)
mock.fire("UNIT_SPELLCAST_SUCCEEDED", "party1", "x", POTION)
check(K.ChosenLeft(POTION) == 39, "another spell, or another player's: none")
close()
check(strata == "HIGH" and not T.lowered.craft, "the profession closed: over the rest again")
H.OpenRecipe(POTION, 40)
wait(0.5)
close()
wait(5)
check(not K.missed and T.tab == "today", "opened and closed at once: the window did come")

-- ------------------------------------------------------- with the writing on
AzerothCapitalDB.settings.writeBoxes = true
H.OpenRecipe(POTION, 40)
wait(1)
check(box.value == 40, "the writing on: 40 in the game's box: " .. tostring(box.value))
K.Choose(POTION, 1)
mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", POTION)
check(K.ChosenLeft(POTION) == nil and K.chosen == nil, "the last one made: forgotten")
-- Open already: picked at once, the window not asked for again.
form.recipe = nil
asked, strata = {}, nil
T.Select("today")
check(strata == "HIGH", "a tab pressed: the addon's window over the rest")
check(H.OpenRecipe(POTION, 7) and form.recipe and form.recipe.recipeID == POTION and box.value == 7, "the window open: the recipe picked at once, 7 written")
check(strata == "LOW", "and under it")
T.frame:GetScript("OnDragStart")(T.frame)
check(strata == "HIGH", "its title dragged: over it")
-- Auction house open beside it: «open» is no secure spell, which would
-- close the window.
local at = ns.Session.at
ns.Session.at = "auction"
local base = TS.GetBaseProfessionInfo
TS.GetBaseProfessionInfo = function() return { professionName = "Alchimia", professionID = 171 } end
if H.Crafting("Alchimia") then
	check(H.WindowOn("Alchimia"), "its window on screen beside the auction house")
	local a = H.Action({ kind = "craft", spell = POTION, n = 3, prof = "Alchimia" })
	check(a and a.kind == "action" and a.label == "Scegli la ricetta", "a craft's button: pick the recipe, not its profession's spell: " .. tostring(a and a.label))
	a.run()
	check(K.ChosenLeft(POTION) == 3 and box.value == 3, "with its quantity")
	check(ns.Follow.Get() == "craft" and ns.Follow.Left(POTION) == 3, "and followed from its materials to its sale")
	ns.Follow.Stop()
else
	check(false, "the profession open is known")
end
TS.GetBaseProfessionInfo = base
ns.Session.at = at
close()

-- ---------------------------------------------------------------- a fight
local fighting = InCombatLockdown
InCombatLockdown = function() return true end
asked, mock.flashed = {}, nil
local flash, said = ns.Flash, nil
ns.Flash = function(text) said = text return flash(text) end
check(H.OpenRecipe(POTION, 5) == true and #asked == 0, "in a fight: not asked for")
check(has(said, "dopo il combattimento"), "and said: " .. tostring(said))
InCombatLockdown = fighting

-- ------------------------------------------------- what cannot be opened
asked = {}
check(H.OpenRecipe(99999, 5) == false and #asked == 0 and T.tab == "production", "a recipe the character has not: the page with the buttons")
T.Select("today")

-- The window does not come: the buttons' page, the recipe waiting for
-- them; twice, and it is no longer asked for.
opens, asked, said = false, {}, nil
check(H.OpenRecipe(POTION, 5) == true and #asked == 1 and T.tab == "today", "asked for")
wait(3)
check(T.tab == "production" and has(said, "col suo pulsante") and not K.shut, "no window: the page with the professions' buttons, and said")
check(H.pick and H.pick.spell == POTION and H.pick.n == 5, "the recipe waits for the button")
ProfessionsFrame:Show()
mock.fire("TRADE_SKILL_SHOW")
wait(1)
check(form.recipe and form.recipe.recipeID == POTION and box.value == 5, "opened with it: on the recipe, 5 written")
close()
H.OpenRecipe(POTION, 5)
wait(3)
check(K.shut, "twice: this client does not")
T.Select("today")
asked = {}
check(H.OpenRecipe(POTION, 5) == false and #asked == 0 and T.tab == "production" and H.pick and H.pick.spell == POTION, "then the page at once, the recipe waiting for its button")
K.shut, K.missed, opens = nil, nil, true
T.Select("today")

-- ------------------------------------------------ refused by the game
AzerothCapitalDB.settings.writeBoxes = true
H.OpenRecipe(POTION, 5)
mock.fire("ADDON_ACTION_BLOCKED", "AzerothCapital", "C_TradeSkillUI.OpenRecipe()")
check(K.shut and T.tab == "production" and ns.WriteBoxes(), "refused: the buttons' page; nothing else turned off")
wait(3)
close()
K.shut = nil
-- Another action refused while the recipe shown is held to be the addon's.
ProfessionsFrame:Show()
mock.fire("ADDON_ACTION_BLOCKED", "AzerothCapital", "UseContainerItem()")
check(K.MayPick(), "a recipe that is the game's own: still picked")
local writer = ns.Clean.Writer
ns.Clean.Writer = function(t, key) if t == form and key == "currentRecipeInfo" then return "AzerothCapital" end return writer(t, key) end
mock.fire("ADDON_ACTION_BLOCKED", "AzerothCapital", "UseContainerItem()")
ns.Clean.Writer = writer
check(not K.MayPick() and not K.Pick(POTION), "held to be the addon's: no more picked with this version")
asked = {}
close()
check(H.OpenRecipe(POTION, 5) == false and #asked == 0, "nor opened")
check(has(said, "poi scegli: "), "the page with the buttons says which one to pick: " .. tostring(said))
ns.Options.Set("writeBoxes", true)
check(K.MayPick(), "the writing turned on again in the options: picked again")
check(H.OpenRecipe(99999, 5) == false and has(said, "poi scegli: #99999"), "nor is one the character has not said to be picked: " .. tostring(said))

-- -------------------- the game's page of professions, this one open behind
do
	ProfessionsFrame:Show()
	page:Hide()
	local atNow = ns.Session.at
	ns.Session.at = "craft"
	local was = TS.GetBaseProfessionInfo
	TS.GetBaseProfessionInfo = function() return { professionName = "Alchimia", professionID = 171 } end
	check(H.Crafting("Alchimia") and not H.WindowOn("Alchimia"), "its recipes are not on screen")
	local shut = 0
	TS.CloseTradeSkill = function()
		shut = shut + 1
		ProfessionsFrame:Hide()
		page:Show()
		mock.fire("TRADE_SKILL_CLOSE")
	end
	form.recipe = nil
	check(H.OpenRecipe(POTION, 4) == true, "a craft's click there")
	wait(1)
	check(shut == 1 and form.recipe and form.recipe.recipeID == POTION, "closed and opened again on its recipe")
	TS.CloseTradeSkill, TS.GetBaseProfessionInfo, ns.Session.at = nil, was, atNow
	close()
end

-- ------------------------------------ a material it has made first: said
do
	local AGAIN = 2332
	ns.Char().recipes[AGAIN] = true
	local first = C.PickFirst
	C.PickFirst = function(spell) if spell == POTION then return AGAIN, 10 end return spell end
	H.OpenRecipe(POTION, 5)
	wait(1)
	check(form.recipe and form.recipe.recipeID == AGAIN and K.Want(AGAIN) == 10 and K.ChosenLeft(POTION) == 5, "the window on the material, as many as it takes: " .. tostring(K.Want(AGAIN)))
	check(has(said, "Prima crea 10 × ") and has(said, ": serve per "), "and why: " .. tostring(said))
	for _ = 1, 10 do mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", AGAIN) end
	check(K.ChosenLeft(AGAIN) == nil and K.ChosenLeft(POTION) == 5, "made: the craft itself is next")
	C.PickFirst = first
	close()
end

-- The materials bought for it are as many as its page said.
H.OpenRecipe(POTION, 40)
wait(1)
box.value = 0
check(K.Crafts(POTION) == 40 and select(2, K.Crafts(POTION)) == "chosen", "its materials: for 40, whatever the game's box holds")
close()
-- To the auction house and back: still 40. Hours later the window opened by
-- hand is for the number in its box.
do
	local was = mock.now
	local function byHand(minutes)
		mock.now = mock.now + minutes * 60
		ProfessionsFrame:Show()
		mock.fire("TRADE_SKILL_SHOW")
		K.Pick(POTION)
		wait(1)
		box.value = 5
		local n, from = K.Crafts(POTION)
		close()
		return n, from
	end
	check(byHand(10) == 40, "ten minutes later: still for 40")
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", POTION)
	check(byHand(25) == 39, "one made meanwhile: 39, and the time starts again")
	local n, from = byHand(31)
	check(n == 5 and from == "box" and K.chosen == nil and K.Want(POTION) ~= 39, "half an hour of nothing: as many as the box says, " .. tostring(n) .. " " .. tostring(from))
	-- One made when nobody asked for hours: not for forty again.
	H.OpenRecipe(POTION, 40)
	wait(1)
	close()
	mock.now = mock.now + K.CHOSEN + 60
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "x", POTION)
	check(K.chosen == nil and K.ChosenLeft(POTION) == nil, "one made an hour later: the time does not start again")
	-- Opened from a page that says no number: the one of before is gone.
	H.OpenRecipe(POTION, 40)
	wait(1)
	check(K.ChosenLeft(POTION) == 40, "for 40")
	H.OpenRecipe(POTION)
	wait(1)
	box.value = 2
	check(K.Crafts(POTION) == 2, "opened without a number, the window there already: the box's " .. tostring(K.Crafts(POTION)))
	close()
	mock.now = was
end
K.chosen = nil
ns.Flash = flash

-- The path's next step too, opened for forty: one number everywhere; opened
-- for as many as the path says, it is the path's (its ceilings, its skill).
do
	local was, base = C.PathStep, TS.GetBaseProfessionInfo
	C.PathStep = function() return { spell = POTION, name = "Potion", known = true, crafts = 7, n = 7, row = { to = 75 }, path = {} } end
	TS.GetBaseProfessionInfo = function() return { professionName = "Alchimia", professionID = 171, skillLevel = 60, maxSkillLevel = 75 } end
	H.OpenRecipe(POTION, 40)
	wait(1)
	check(K.Info(POTION).path == 7, "the path's step: 7")
	local n, from = K.Crafts(POTION)
	check(box.value == 40 and n == 40 and from == "chosen" and has(K.DetailText(POTION), "Crea 40"), "forty in the box, on the recipe and for its materials: " .. tostring(box.value) .. " " .. tostring(n) .. " " .. tostring(from))
	close()
	H.OpenRecipe(POTION, 7)
	wait(1)
	n, from = K.Crafts(POTION)
	check(n == 7 and from == "path" and not has(K.DetailText(POTION), "Crea 7"), "opened for the path's seven: the path's: " .. tostring(n) .. " " .. tostring(from))
	close()
	-- With a material to make first: as many of it as it takes.
	local first = C.PickFirst
	C.PickFirst = function(spell) if spell == POTION then return 2332, 14 end return spell end
	H.OpenRecipe(POTION, 7)
	wait(1)
	check(form.recipe and form.recipe.recipeID == 2332 and K.Want(2332) == 14, "the material it has made first: fourteen: " .. tostring(K.Want(2332)))
	check(K.ChosenLeft(POTION) == nil and K.Crafts(POTION) == 7 and select(2, K.Crafts(POTION)) == "path", "the recipe itself stays the path's seven")
	C.PickFirst = first
	close()
	C.PathStep, TS.GetBaseProfessionInfo, K.chosen = was, base, nil
end

-- ------------------------------------- a page asked for while it is behind
T.ShowTab("today")
T.UnderCraft()
T.ShowTab("sell")
check(strata == "HIGH" and T.tab == "sell", "a page asked for from elsewhere: over the rest")
T.UnderCraft()
T.Toggle()
check(T.frame:IsShown() and strata == "HIGH", "its key while behind: over the rest, not closed")
T.Toggle()
check(not T.frame:IsShown(), "again: closed")
T.ShowTab("today")

-- ------------------------------------------------ every row that proposes one
do
	local o = { kind = "craft", what = "Crea 40", spell = POTION, rate = 100, gold = 100, minutes = 1 }
	check(has(table.concat(H.Tip(o), "\n"), "apre la professione su questa ricetta"), "a craft's hover says what its click does")
end

io.write(string.format("open recipe tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
