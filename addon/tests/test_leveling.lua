-- Tests of the path to 300 (Leveling.lua; Crafting.lua's PathStep), as
-- the profession window, the terminal and the Next step read it, with Lua
-- 5.1:
--
--   cd addon/tests && lua5.1 test_leveling.lua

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
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
local C, L, Q = ns.CraftQueue, ns.Leveling, ns.Queue
AzerothCapitalDB.settings.autoScan = false
local counts = { [2447] = 3, [765] = 10, [3371] = 65 }
C_Item.GetItemCount = function(id) return counts[id] or 0 end

-- ------------------------------------------------------- the game's rule
check(L.Chance(55, 95, 10) == 1 and L.Chance(55, 95, 55) == 1 and L.Chance(55, 95, 75) == 0.5 and L.Chance(55, 95, 95) == 0, "sure below yellow, a straight line to grey, nothing from grey")
check(L.Crafts(55, 95, 40, 50) == 10, "ten orange points are ten crafts")
check(math.abs(L.Crafts(55, 95, 74, 75) - 40 / 21) < 1e-9, "the last yellow point costs about two")
check(L.Crafts(55, 95, 90, 96) == math.huge, "no way through grey")
check(L.Colour(55, 95, 54) == 0 and L.Colour(55, 95, 55) == 1 and L.Colour(55, 95, 75) == 2 and L.Colour(55, 95, 95) == 3, "the colours of a recipe")
check(ns.ProfessionSlug("Alchimia") == "alchemy" and ns.ProfessionSlug("First Aid") == "first-aid" and ns.ProfessionSlug("Nope") == nil, "a profession's key from its name in either language")

-- ------------------------------------------------------ the app's path
local guid = UnitGUID("player")
local function path()
	return {
		name = "Alchemy", from = 60, to = 150, target = 300, crafts = 126, cost = 16200, recipes = 750, back = 1400, net = 15550, at = mock.now - 3600,
		stop = "Il percorso si ferma a 150: il rango Esperto chiede il livello 20 (sei al 12).",
		notes = { "Le creazioni sono attese, non certe." },
		steps = {
			{ k = "c", id = 2330, n = "Minor Healing Potion", a = 60, b = 75, y = 55, g = 95, x = 22, c = 2200, r = 0, v = 400, l = "known", ls = 0, li = 0, p = 118, made = 22, kept = 0, ah = 5, ve = 17,
				m = { { 2447, 22, 3, 19, 0, 1900, "auction", 0, "Peacebloom" }, { 765, 22, 10, 12, 0, 700, "auction", 0, "Silverleaf" }, { 3371, 22, 22, 0, 0, 0, "vendor", 0, "Empty Vial" } },
				t = { "Da 60 a 75: circa 22 creazioni (15 punti).", "Materiali: 22 × Peacebloom." } },
			{ k = "r", rank = "journeyman", n = "Lavorante", a = 75, b = 150, lv = 10, fs = 50, how = "trainer", basis = "guides", places = {},
				t = { "Lavorante (fino a 150): dal livello 10, da abilità 50.", "Da un istruttore della professione.", "Così lo riportano le guide su Forever; non verificato in gioco." } },
			{ k = "c", id = 3170, n = "Elixir of Lion's Strength", a = 75, b = 110, y = 90, g = 130, x = 44, c = 5000, r = 250, v = 0, l = "trainer_estimated", ls = 85, li = 0, p = 2454, made = 44, kept = 0, ah = 0, ve = 44,
				m = { { 2447, 44, 0, 44, 0, 4400, "auction", 0, "Peacebloom" }, { 2449, 88, 0, 88, 10, 600, "auction", 0, "Earthroot" }, { 3371, 44, 0, 44, 0, 880, "vendor", 0, "Empty Vial" } },
				t = { "Da 75 a 110: circa 44 creazioni (35 punti)." } },
			{ k = "c", id = 9999, n = "Elixir of Wisdom", a = 110, b = 150, y = 120, g = 160, x = 60, c = 9000, r = 500, v = 1000, l = "auction", ls = 0, li = 4567, p = 3383, made = 60, kept = 0, ah = 4, ve = 56,
				m = { { 2450, 60, 0, 60, 0, 9000, "auction", 0, "Briarthorn" } }, t = { "Da 110 a 150: circa 60 creazioni (40 punti)." } },
		},
		buy = { { 2447, 63, 0, 6300, false, "Peacebloom" }, { 765, 12, 0, 700, false, "Silverleaf" }, { 2449, 88, 10, 600, false, "Earthroot" }, { 2450, 60, 0, 9000, false, "Briarthorn" }, { 3371, 44, 0, 880, true, "Empty Vial" } },
	}
end
AzerothCapitalAppData = { generated = mock.now - 600, market = ns.Scan.Market(), prices = {}, deals = {}, chars = { [guid] = { shopping = {}, posts = {}, crafts = {}, leveling = { alchemy = path() } } } }
local skill, cap = 62, 75
C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alchemy", skillLevel = skill, maxSkillLevel = cap } end
local learned = { [2330] = true }
C_TradeSkillUI.GetRecipeInfo = function(id)
	local names = { [2330] = "Minor Healing Potion", [3170] = "Elixir of Lion's Strength" }
	if not names[id] then return nil end
	return { recipeID = id, name = names[id], learned = learned[id] == true, relativeDifficulty = 1, numSkillUps = 1 }
end

local p, slug = L.Path("Alchimia")
check(p ~= nil and slug == "alchemy" and #p.steps == 4, "the path of the open profession, by its name in the game")
check(L.Path("Sartoria") == nil, "no path for a profession the app sent none for")

-- From 62 with the Apprentice cap: what is left of the first step, the
-- rank, then the rest.
local rows = L.Rows(p, skill, cap)
check(#rows == 4 and rows[1].kind == "c" and rows[2].kind == "r" and rows[3].kind == "c" and rows[4].kind == "c", "the steps ahead, the rank among them")
local left = L.Crafts(55, 95, 62, 75)
check(rows[1].from == 62 and rows[1].to == 75 and rows[1].crafts == math.ceil(left - 1e-9) and rows[1].current, "the current step from where you stand")
check(math.abs(rows[1].share - left / L.Crafts(55, 95, 60, 75)) < 1e-9, "its share of the whole step")
check(math.abs(rows[1].net - (2200 - 400) * rows[1].share) < 1e-6, "what is left of its cost")
check(rows[2].due == false and rows[3].known == false and rows[3].net == 5000 + 250, "a rank not yet needed; a recipe to learn counts its price")
local crafts, net, steps = L.Remaining(rows)
check(steps == 3 and crafts == rows[1].crafts + rows[3].crafts + rows[4].crafts and math.abs(net - (rows[1].net + rows[3].net + rows[4].net)) < 1e-6, "what is left of the whole path")

-- ------------------------------------------------------------ the step
mock.fire("TRADE_SKILL_SHOW")
check(AzerothCapitalCraftPanel == nil, "no panel of the addon's opens beside the profession window")
-- Where to learn the rank: the trainer of this character's faction, and
-- the way there puts it in TomTom (positions here are synthetic).
local rankStep = AzerothCapitalAppData.chars[guid].leveling.alchemy.steps[2]
local guideWhere = ns.RankGuide.where
rankStep.places = { { "horde", "Trainer H", "Durotar", "" }, { "alliance", "Trainer A", "Elwynn Forest", "Goldshire" } }
ns.RankGuide.where = { ["Trainer A"] = { id = 92001, map = 1429, x = 40.0, y = 60.0, zone = "Elwynn Forest", area = "Goldshire" } }
local added = {}
TomTom = { AddWaypoint = function(_, map, x, y, opts) added[#added + 1] = { map, x, y, opts.title } return #added end }
local trainer = ns.Places.ForRank(L.Rows(p, skill, cap)[2].step.places)
check(trainer and trainer.z == "Elwynn Forest", "the rank's trainer: this faction's, in its zone: " .. tostring(trainer and trainer.z))
ns.Places.Go(trainer)
check(#added == 1 and added[1][1] == 1429 and math.abs(added[1][2] - 0.4) < 1e-9 and added[1][4] == "Trainer A", "the way there: TomTom takes you to its trainer")
TomTom, ns.RankGuide.where, rankStep.places = nil, guideWhere, {}
check(rows[3].from == 75 and rows[3].to == 110 and L.Colour(rows[3].step.y, rows[3].step.g, rows[3].from) == 0, "a later step, orange when you get there")
check(rows[4].from == 110 and rows[4].to == 150 and #rows == 4, "to the end of the path")
local status = L.Status(p, rows, skill, cap, "alchemy")
check(has(status, "Abilità 62 di 75.") and has(status, "Fino a 150: 3 passi") and has(status, "si ferma a 150"), "the status: where you are, what is left, where it stops: " .. status)
local step = C.PathStep("Alchemy", skill, cap)
check(step and step.spell == 2330 and step.known and step.crafts == rows[1].crafts and step.n == 3, "the current step's recipe, as many as the bags allow (the profession window writes it): " .. tostring(step and step.n))

-- The tooltip of a step: where you are, the app's sentences, the bags.
local lines = table.concat(L.Explain(rows[1], skill), "\n")
check(has(lines, "Da dove sei (62): circa " .. rows[1].crafts .. " creazioni fino a 75.") and has(lines, "Da 60 a 75: circa 22 creazioni") and has(lines, "Con i materiali nelle borse: 3 creazioni."), "a step's tooltip: " .. lines)
-- A recipe you do not know: the row says so, and the tooltip opens with
-- what to do about it.
check(rows[1].learn == nil and rows[3].learn and rows[3].learn.how == "trainer_estimated" and rows[3].learn.skill == 85, "what a recipe not known takes to learn")
check(rows[4].learn and rows[4].learn.how == "auction" and rows[4].learn.item == 4567 and rows[4].learn.cost == 500, "an item that teaches it, and its price")
check(L.Explain(rows[3], skill)[1] == "Prima impara Elixir of Lion's Strength dall'istruttore, al più tardi da abilità 85 (una stima: l'istruttore te lo dice quando gli parli).", "an estimate is called one, the trainer says: " .. L.Explain(rows[3], skill)[1])
-- Once a trainer's window listed it, the tooltip gives the real skill at once.
check(not has(table.concat(L.Explain(rows[3], skill, "alchemy"), "\n"), "letto nella sua finestra"), "nothing read at a trainer yet: nothing claimed")
AzerothCapitalDB.trainers = { alchemy = { at = mock.now, lines = { ["Elisir di forza leonina"] = { s = 50, c = 100, i = 2454, t = mock.now } } } }
check(L.Explain(rows[3], skill, "alchemy")[1] == "Prima impara Elixir of Lion's Strength dall'istruttore, da abilità 50, " .. ns.Money(100) .. " (letto nella sua finestra).", "the trainer's own word, by the item the recipe makes: " .. L.Explain(rows[3], skill, "alchemy")[1])
-- A window this character opened that listed what is taught at that level,
-- and not this recipe.
AzerothCapitalDB.trainers = { alchemy = { at = mock.now, lines = { ["Altro"] = { s = 80, c = 100, i = 999, t = mock.now } } } }
check(not has(L.Explain(rows[3], skill, "alchemy")[1], "non c'era"), "another character's window says nothing about this one")
ns.Char().trainers = { alchemy = { r = 80, t = mock.now } }
check(has(L.Explain(rows[3], skill, "alchemy")[1], "(una stima: l'istruttore te lo dice quando gli parli). Nella finestra dell'istruttore che hai aperto non c'era"), "a trainer that does not list it: said, not hidden: " .. L.Explain(rows[3], skill, "alchemy")[1])
ns.Char().trainers = { alchemy = { r = 20, t = mock.now } }
check(not has(L.Explain(rows[3], skill, "alchemy")[1], "non c'era"), "a trainer of the first recipes says nothing about the later ones")
ns.Char().trainers = nil
-- An item that teaches a recipe: where to buy it and for how much.
local learnItem = L.Explain(rows[4], skill, "alchemy")[1]
check(has(learnItem, "Prima compra l'oggetto che insegna Elixir of Wisdom all'asta (circa " .. ns.Money(500) .. ") e usalo") and not has(learnItem, "istruttore"), "a recipe learned from an item is not a trainer's: " .. learnItem)
C_Item.GetItemNameByID = function(id) return id == 4567 and "Recipe: Elixir of Wisdom" or nil end
check(L.Explain(L.Rows(p, skill, cap)[4], skill)[1] == "Prima compra «Recipe: Elixir of Wisdom» all'asta (circa " .. ns.Money(500) .. ") e usalo: insegna Elixir of Wisdom.", "the item by its name once the game knows it: " .. L.Explain(L.Rows(p, skill, cap)[4], skill)[1])
counts[4567] = 1
check(L.Explain(L.Rows(p, skill, cap)[4], skill)[1] == "Hai «Recipe: Elixir of Wisdom» nelle borse: usalo: insegna Elixir of Wisdom.", "the item already in the bags only has to be used: " .. L.Explain(L.Rows(p, skill, cap)[4], skill)[1])
check(L.Status(p, { L.Rows(p, 110, 150)[1] }, 110, 150, "alchemy") == "Abilità 110 di 150. Hai «Recipe: Elixir of Wisdom» nelle borse: usalo. Poi fino a 150: 1 passo, circa 64 creazioni, netto " .. ns.Money(8500) .. ". Il percorso si ferma a 150: il rango Esperto chiede il livello 20 (sei al 12).",
	"the status line is short: " .. L.Status(p, { L.Rows(p, 110, 150)[1] }, 110, 150, "alchemy"))
counts[4567] = nil
-- The step a recipe still to learn stands in front of, in one sentence
-- (the profession window's pane and key), and the task it makes.
check(L.LearnFirst(rows[3]) == "Per salire: prima impara Elixir of Lion's Strength dall'istruttore (da abilità 85, " .. ns.Money(rows[3].learn.cost) .. ", stima), poi " .. rows[3].crafts .. " creazioni fino a 110.",
	"to level, first learn it: " .. tostring(L.LearnFirst(rows[3])))
check(L.LearnTitle(rows[3]) == "Impara Elixir of Lion's Strength dall'istruttore" and L.LearnFirst(rows[1]) == nil and L.LearnTitle(rows[1]) == nil, "the task, and nothing for a recipe known")
AzerothCapitalDB.trainers = { alchemy = { at = mock.now, lines = { ["Elisir di forza leonina"] = { s = 50, c = 100, i = 2454, t = mock.now } } } }
check(L.LearnFirst(rows[3], "alchemy") == "Per salire: prima impara Elixir of Lion's Strength dall'istruttore (da abilità 50, " .. ns.Money(100) .. "), poi " .. rows[3].crafts .. " creazioni fino a 110.",
	"the trainer's own word once its window was read: " .. tostring(L.LearnFirst(rows[3], "alchemy")))
ns.SetLanguage("en")
check(L.LearnFirst(rows[3], "alchemy") == "To level: first learn Elixir of Lion's Strength at the trainer (from skill 50, " .. ns.Money(100) .. "), then " .. rows[3].crafts .. " crafts to 110.",
	"in English: " .. tostring(L.LearnFirst(rows[3], "alchemy")))
check(L.LearnTitle(rows[3]) == "Learn Elixir of Lion's Strength at the trainer", "the task in English")
AzerothCapitalDB.trainers = nil
check(L.LearnFirst(rows[3]) == "To level: first learn Elixir of Lion's Strength at the trainer (from skill 85, " .. ns.Money(rows[3].learn.cost) .. ", estimate), then " .. rows[3].crafts .. " crafts to 110.", "an estimate in English: " .. tostring(L.LearnFirst(rows[3])))
ns.SetLanguage("it")
check(has(L.LearnFirst(rows[4]), "Per salire: prima compra l'oggetto che insegna Elixir of Wisdom all'asta (circa " .. ns.Money(500) .. "), poi"), "an item to buy first: " .. tostring(L.LearnFirst(rows[4])))
-- The same first step alone, for a profession's card (the stretch is the
-- line above it): short, no crafts, an estimate called one.
check(L.LearnStep(rows[4]) == "Prima compra l'oggetto che insegna Elixir of Wisdom all'asta (circa " .. ns.Money(500) .. ")", "the card's line: the first step alone: " .. tostring(L.LearnStep(rows[4])))
check(L.LearnStep(rows[3]) == "Prima impara Elixir of Lion's Strength dall'istruttore (da abilità 85, " .. ns.Money(rows[3].learn.cost) .. ", stima)" and L.LearnStep(rows[1]) == nil,
	"a trainer's estimate, and nothing for a recipe known: " .. tostring(L.LearnStep(rows[3])))
ns.SetLanguage("en")
check(L.LearnStep(rows[4]) == "First buy the item that teaches Elixir of Wisdom at the auction house (about " .. ns.Money(500) .. ")", "in English: " .. tostring(L.LearnStep(rows[4])))
ns.SetLanguage("it")
-- A merchant the addon saw sells the item: who and where.
AzerothCapitalDB.merchants = { [7001] = { name = "Mercante (demo)", b = ns.ClientBuild(), items = { { i = 4567, p = 100, n = 1, a = 1 } } } }
AzerothCapitalDB.places = { ["npc:7001"] = { k = "merchant", n = "Mercante (demo)", id = 7001, map = 1440, x = 30, y = 40, z = "Ashenvale" } }
local m = L.MerchantOf(4567)
check(m and m.price == 100 and m.left == 1 and m.text == "Mercante (demo) (Ashenvale)", "the merchant and where the addon noted them, how many it had: " .. tostring(m and m.text))
-- Seen under an older build (prices change with hotfixes), or before
-- builds were kept: it no longer holds (Resale.lua's rule).
AzerothCapitalDB.merchants[7001].b = "1.59.0.70000"
check(L.MerchantOf(4567) == nil, "a visit under an older build does not hold")
AzerothCapitalDB.merchants[7001].b = nil
check(L.MerchantOf(4567) == nil, "nor one that says no build, once builds are known")
-- This character's own price where it saw the merchant itself.
AzerothCapitalDB.merchants[7001] = { name = "Mercante (demo)", b = ns.ClientBuild(), c = "Player-1-OTHER", items = { { i = 4567, p = 100, n = 1, a = 1 } },
	own = { [UnitGUID("player")] = { at = mock.now, b = ns.ClientBuild(), p = { [4567] = 90 } } } }
check(L.MerchantOf(4567).price == 90, "this character's own price at that merchant")
AzerothCapitalDB.merchants[7001] = { name = "Mercante (demo)", b = ns.ClientBuild(), items = { { i = 4567, p = 100, n = 1, a = 1 }, { i = 4568, n = 1, f = 120 } } }
local favor = L.FavorOf(4568)
check(favor and favor.favor == 120 and favor.text == "Mercante (demo) (Ashenvale)" and L.MerchantOf(4568) == nil, "a Favor cost is no gold price")
AzerothCapitalDB.merchants[7001].items[3] = { i = 4569, n = 1, p = 50, a = 0 }
check(L.MerchantOf(4569) == nil, "sold out when seen")
local bought = { k = "c", id = 3171, n = "Elixir of Wisdom", a = 110, b = 150, y = 90, g = 130, x = 10, c = 0, r = 100, v = 0, l = "vendor", ls = 0, li = 4567, p = 3383, made = 0, kept = 0, ah = 0, ve = 0, m = {}, t = {} }
check(L.LearnText(bought, L.Learn(bought)) == "Prima compra «Recipe: Elixir of Wisdom» da Mercante (demo) (Ashenvale) (" .. ns.Money(100) .. ") e usalo: insegna Elixir of Wisdom.",
	"the learn line names them: " .. L.LearnText(bought, L.Learn(bought)))
-- In a zone for higher levels than the character's: said.
local levels = C_Map.GetMapLevels
C_Map.GetMapLevels = function(map) if map == 1440 then return 45, 55 end end
check(L.MerchantOf(4567).text == "Mercante (demo) (Ashenvale: zona per i livelli 45–55, sei al " .. UnitLevel("player") .. ")", "a zone for higher levels: " .. L.MerchantOf(4567).text)
C_Map.GetMapLevels = levels
AzerothCapitalDB.merchants, AzerothCapitalDB.places = nil, nil
-- What the path weighed, cut for a pane with little room.
local alt = L.AltLines({ t = { "Da 1 a 2.", "Alternative considerate: Beta +5s, 3 creazioni in più. Non usabili qui: Delta (non so dove si impara)." } })
check(alt and #alt == 2 and alt[1] == "Alternative considerate: Beta +5s, 3 creazioni in più." and alt[2] == "Non usabili qui: Delta (non so dove si impara).", "the alternatives line in two: " .. tostring(alt and table.concat(alt, " | ")))
check(L.AltLines({ t = { "Da 1 a 2." } }) == nil and #L.AltLines({ alt = "Alternatives considered: no other known recipe takes all of this stretch." }) == 1, "none without the line; the own path's own")

-- The game's own name of a recipe (the client's language) when it has one.
C_Spell = { GetSpellName = function(id) return id == 3170 and "Elisir di forza leonina" or nil end }
check(L.Name(p.steps[3]) == "Elisir di forza leonina" and L.Name(p.steps[1]) == "Minor Healing Potion", "a recipe is called as the profession window calls it")
C_Spell = nil
AzerothCapitalDB.trainers = nil
check(has(table.concat(L.Explain(rows[2], skill), "\n"), "Così lo riportano le guide su Forever"), "a rank's tooltip says what it rests on")

-- ------------------------------------------- an average is not a sure thing
check(L.SureCrafts(100, 200, 50, 90, 0.95) == 40, "orange all the way: the average is sure")
check(L.SureCrafts(100, 200, 150, 151, 0.95) == 5 and L.SureCrafts(100, 200, 150, 151, 0.99) == 7, "one point at one chance in two: five crafts for 19 in 20, seven for 99 in 100")
do
	local average = math.ceil(L.Crafts(265, 305, 263, 300) - 1e-9)
	local safe, surer = L.SureCrafts(265, 305, 263, 300, 0.95), L.SureCrafts(265, 305, 263, 300, 0.99)
	check(average == 82 and safe >= 100 and safe <= 110 and surer > safe and surer <= 124, "a long green stretch: 82 on average, about 105 to be sure: " .. tostring(safe) .. " " .. tostring(surer))
	check(L.SureCrafts(265, 305, 263, 300, 0.95) == safe, "asked again: the same answer")
end
check(L.SureCrafts(100, 200, 150, 201, 0.95) == nil and L.SureCrafts(100, 200, 150, 150, 0.95) == 0 and L.SureCrafts(100, 200, 150, 160, 1) == nil, "no way through grey; nothing to do; never certain")
check(L.Sure() == 0.95, "the shopping list is sure 19 times in 20 unless told otherwise")
ns.Command("level media")
check(L.Sure() == 0, "/ac level media: the averages alone")

-- ---------------------------------------------------------- materials
local auction, vendor, _, recipeCount = L.Shopping(p, rows)
check(recipeCount == 1 and auction[1].i == 4567 and auction[1].recipe == true and auction[1].n == 1 and auction[1].max == 551, "the item that teaches a recipe to learn is bought too, first, one, a tenth over its price at most")
local byId = {}
for _, e in ipairs(auction) do byId[e.i] = e end
local firstShare = rows[1].share
check(byId[2447] and byId[2447].n == math.ceil(19 * firstShare - 1e-9) + 44 and byId[2447].max == 111, "an item of two steps is one line, a tenth over the app's price at most")
check(byId[765] and byId[765].n == math.ceil(12 * firstShare - 1e-9) and byId[2449].n == 88 and byId[2450].n == 60, "what each step still buys")
check(#vendor == 1 and vendor[1].i == 3371 and vendor[1].n == 44, "merchant materials apart")

-- The whole path sent to the Buy list (a list sent before 0.15.0, from the
-- profession panel, is read the same way).
local sentCount, _, _, sentRecipes = L.SendToBuy(p, "alchemy", rows)
check(L.Sent() == "alchemy" and L.SentStep() == nil and sentCount == 5 and sentRecipes == 1, "the recipe and the materials go to the Buy list")
local buy = L.BuyLines(Q.BoughtSince)
check(#buy == 5 and buy[1].i == 4567 and buy[1].recipe == true and buy[1].n == 1 and buy[2].name == "Briarthorn" and buy[2].n == 60, "the lines for the Buy list, the recipe first")
mock.fire("AUCTION_HOUSE_SHOW")
local inList = {}
for _, e in ipairs(Q.BuyList()) do inList[e.i] = e end
check(inList[2447] and inList[2447].kind == "shop" and inList[2447].need == byId[2447].n and inList[2447].max == 111, "the Buy list has them, with their ceiling")
check(inList[4567] and inList[4567].recipe == true and inList[4567].need == 1 and inList[4567].max == 551 and has(inList[4567].name, "(da imparare)"), "and the recipe to learn, named as such: " .. tostring(inList[4567] and inList[4567].name))
-- Bought since: no longer asked for.
Q.Record(2447, 10, 1000)
inList = {}
for _, e in ipairs(Q.BuyList()) do inList[e.i] = e end
check(inList[2447].need == byId[2447].n - 10, "what was bought since is not asked for again")
mock.fire("AUCTION_HOUSE_CLOSED")
L.ClearBuy()
check(L.Sent() == nil and #L.BuyLines(Q.BoughtSince) == 0, "taken off the Buy list")

-- When the path is what is left to do (no plan left), its shopping goes on
-- the Buy list by itself at the auction house.
do
	local c = ns.Char()
	local profs = c.professions
	c.professions = { { name = "Alchimia", rank = 62, max = 75 } }
	-- By itself, the next step alone (Minor Healing Potion, 62 to 75): its
	-- Peacebloom and Silverleaf; the later steps' Earthroot, Briarthorn and
	-- the recipe they learn wait for their turn.
	local n = L.ShoppingLeft()
	check(n == 2, "the guide counts the next step's lines to buy: " .. n)
	local task
	for _, t in ipairs(ns.Session.Tasks()) do if t.key == "path" then task = t end end
	check(task and task.costs and task.count == 2 and task.cost > 0 and task.title == ns.Home.PathTitle("Alchimia", 62, 75, task.cost), "and says what they are for and their total: " .. tostring(task and task.title))
	mock.fire("AUCTION_HOUSE_SHOW")
	local queued = {}
	local list = Q.BuyList()
	for _, e in ipairs(list) do queued[e.i] = e end
	check(L.Sent() == "alchemy" and L.SentStep() == 75 and #list == 2 and queued[2447] and queued[765] and not queued[2450] and not queued[4567] and not Q.Searching(),
		"the path is what is left: its next step's shopping on the Buy list by itself (searched by the player's click on a chip)")
	mock.fire("AUCTION_HOUSE_CLOSED")
	-- A whole path sent before stays the player's: nothing replaces it.
	L.SendToBuy(p, "alchemy", rows)
	mock.fire("AUCTION_HOUSE_SHOW")
	check(L.Sent() == "alchemy" and L.SentStep() == nil and #L.BuyLines(Q.BoughtSince) == 5, "a whole path sent before: kept, not replaced by the next step")
	mock.fire("AUCTION_HOUSE_CLOSED")
	L.ClearBuy()
	c.professions = profs
end

-- The same list made sure 19 times in 20: every craft over the average
-- takes its full materials, also of what the bags covered.
do
	ns.Command("level 95")
	check(L.Sure() == 0.95, "/ac level 95")
	local sureAuction, sureVendor, spare = L.Shopping(p, rows, L.Sure())
	local sure = {}
	for _, e in ipairs(sureAuction) do sure[e.i] = e end
	local extra = {}
	for k, r in ipairs(rows) do
		if r.kind == "c" then extra[k] = math.max(0, (L.SureCrafts(r.step.y, r.step.g, r.from, r.to, 0.95) or r.crafts) - r.crafts) end
	end
	check(extra[1] > 0 and extra[3] > 0 and extra[4] > 0 and spare == extra[1] + extra[3] + extra[4], "crafts over the average on every stretch that is not orange all the way: " .. tostring(spare))
	check(sure[2450].n == 60 + extra[4] and sure[2449].n == 88 + extra[3] * 2, "one more craft, its materials more: " .. tostring(sure[2450].n) .. " " .. tostring(sure[2449].n))
	check(sure[2447].n == byId[2447].n + extra[1] + extra[3] and sure[765].n == byId[765].n + extra[1], "an item of two steps takes the spare crafts of both")
	check(sureVendor[1].n == 44 + extra[1] + extra[3], "the vials of the spare crafts too, though the bags covered the first step's")
	local _, _, sentSpare = L.SendToBuy(p, "alchemy", rows)
	check(sentSpare == spare, "sent, it says how many crafts over the average it covers: " .. tostring(sentSpare))
	local lines = {}
	for _, l in ipairs(L.BuyLines(Q.BoughtSince)) do lines[l.i] = l end
	check(lines[2450].n == sure[2450].n, "and that is what goes to the Buy list")
	L.ClearBuy()
	check(L.Sent() == nil, "taken back")
end

-- ------------------------------------------------------------- progress
-- At the cap: the rank comes first, with where to learn it.
skill = 75
rows = L.Rows(p, skill, cap)
check(rows[1].kind == "r" and rows[1].due and rows[1].step.n == "Lavorante", "at the cap the rank is the next thing to do")
check(has(L.Status(p, rows, skill, cap), "Sei al massimo del rango: Da un istruttore della professione."), "and the status says where: " .. L.Status(p, rows, skill, cap))
check(C.PathStep("Alchemy", skill, cap).rank ~= nil, "the step is the rank")
-- Journeyman learned, a recipe not known yet.
skill, cap = 80, 150
rows = L.Rows(p, skill, cap)
check(rows[1].kind == "c" and rows[1].from == 80 and rows[1].to == 110 and rows[1].step.id == 3170, "the rank learned is no longer a step")
step = C.PathStep("Alchemy", skill, cap)
check(step and step.spell == 3170 and not step.known and step.n == 0 and step.learn, "a recipe to learn cannot be crafted yet")
check(has(L.Status(p, rows, skill, cap), "Abilità 80 di 150. Prima impara Elixir of Lion's Strength dall'istruttore, al più tardi da abilità 85"), "and the status says what to do first: " .. L.Status(p, rows, skill, cap))
-- Once learned (the profession window lists it as known) it can.
learned[3170] = true
ns.CaptureRecipes()
counts[2449] = 4
step = C.PathStep("Alchemy", skill, cap)
check(step.known and step.n == 2 and step.crafts == L.Rows(p, skill, cap)[1].crafts, "learned: as many as the bags allow: " .. tostring(step.n))
-- Materials for the whole stretch: all of it.
counts[2449] = 400
step = C.PathStep("Alchemy", skill, cap)
check(step.n == step.crafts, "with the materials for the whole stretch: all of it: " .. tostring(step.n))
counts[2449] = 4

-- Past the end of the app's path: it says why it ends.
skill, cap = 150, 150
rows = L.Rows(p, skill, cap)
check(#rows == 0 and has(L.Status(p, rows, skill, cap), "Abilità 150 di 150.") and has(L.Status(p, rows, skill, cap), "si ferma a 150"), "at the end of the path it says why it stops: " .. L.Status(p, rows, skill, cap))

-- Without a path from the app the addon works its own out (test_planner.lua)
-- from the recipes the game has listed.
AzerothCapitalAppData.chars[guid].leveling = nil
skill, cap = 80, 150
local own = L.Path("Alchemy")
check(own ~= nil and own.own == true, "no path from the app: the addon's own")
-- With neither (no recipe of the profession the addon has thresholds for)
-- there is no path.
local planner = ns.Planner.For
ns.Planner.For = function() return nil end
check(L.Path("Alchemy") == nil and C.PathStep("Alchemy", skill, cap) == nil, "no path: no step")
ns.Planner.For = planner

-- ------------------------------------------------ your crafts, counted
AzerothCapitalAppData.chars[guid].leveling = { alchemy = path() }
p = L.Path("Alchemy")
check(L.Measured() == nil, "nothing to say before there is enough")
for _ = 1, 10 do L.Count(p, 2330, 40, 41) end
check((AzerothCapitalDB.skillups and AzerothCapitalDB.skillups.n or 0) == 0, "an orange craft is no evidence: it always gives a point")
for k = 1, 24 do L.Count(p, 2330, 75, k <= 14 and 76 or 75) end
local t = AzerothCapitalDB.skillups
check(t.n == 24 and t.up == 14 and math.abs(t.exp - 12) < 1e-9, "yellow and green crafts are counted against the rule")
check(has(L.Measured(), "14 punti su 24; la regola ne prevedeva 12."), "and the count is said: " .. tostring(L.Measured()))
L.Count(p, 424242, 75, 76)
check(t.n == 24, "a craft that is not of the path is left out")

-- -------------------------------------------- the guide's learn task
-- The path's next recipe is still to learn: the guide says so first, in
-- the form the recipe is learned (trainer, or the item at the auction
-- house), and never as a craft.
do
	local c = ns.Char()
	local profs = c.professions
	local function learnTask()
		for _, task in ipairs(ns.Session.Tasks()) do if task.key == "learn" then return task end end
		return nil
	end
	local function crafts()
		local n = 0
		for _, task in ipairs(ns.Session.Tasks()) do if task.key == "craft" and task.prof == "Alchimia" then n = n + 1 end end
		return n
	end
	c.recipes = c.recipes or {}
	local recipes = c.recipes
	local knew = recipes[3170]
	recipes[3170] = nil
	skill, cap = 80, 150
	c.professions = { { name = "Alchimia", rank = 80, max = 150 } }
	local task = learnTask()
	check(task and task.title == "Impara Elixir of Lion's Strength dall'istruttore" and task.place == "trainer" and crafts() == 0,
		"a recipe from the trainer: the task, and no craft of it: " .. tostring(task and task.title))
	local way = ns.Session.ButtonFor(task)
	check(way.kind == "go" and way.place.k == "trainer" and way.place.map > 0, "the Next step's button goes to a trainer of the profession")
	task.spot = nil
	check(ns.Session.ButtonFor(task).kind == "none", "never to the nearest trainer met, whatever they teach")
	skill = 115
	c.professions[1].rank = 115
	task = learnTask()
	check(task and has(task.title, "all'asta") and task.place == "auction" and task.item == 4567 and crafts() == 0,
		"a recipe sold at the auction house: buy it there: " .. tostring(task and task.title))
	recipes[3170] = knew or { }
	skill, c.professions[1].rank = 80, 80
	check(learnTask() == nil and crafts() == 1, "once learned the task is gone, and the craft takes its place")
	recipes[3170] = knew
	c.professions = profs
	skill, cap = 150, 150
end

-- ------------------------------------------- the capital rule, shared

-- The cases the engine answers too (fixtures/parity.lua's `capital`;
-- the engine's side: crates/capital-engine/src/goal.rs tests).
do
	dofile("../../fixtures/parity.lua")
	local cases = Parity.capital
	check(#cases >= 8, "capital cases")
	for i, c in ipairs(cases) do
		local got = L.CapitalRule(c)
		local want = c.expect
		if not want then
			check(got == nil, string.format("capital %d: nothing to buy", i))
		else
			for _, k in ipairs({ "reserve", "spendable", "short", "below", "missing", "to_have", "verdict" }) do
				check(got and got[k] == want[k], string.format("capital %d: %s = %s, not %s", i, k, tostring(got and got[k]), tostring(want[k])))
			end
		end
	end
	check(ns.Sets.Reserve(40000, 0.25) == 10000 and ns.Sets.Reserve(10001, 2) == 2500 and ns.Sets.Reserve(3, 0.5) == 2, "the reserve: a share rounded half up, the default share when out of range")
end

-- A path keeps its own profession's recipes: a step of a recipe the game
-- lists under another profession (its window, or its skill line's table)
-- is refused. On Forever the healing potions are First Aid's own recipes
-- (Healing Potion: spell 1244433), not Alchemy's (spell 3447).
do
	local lv = AzerothCapitalAppData.chars[guid].leveling
	local function step(id, n, a, b) return { k = "c", id = id, n = n, a = a, b = b, y = a, g = b + 40, x = 10, c = 100, r = 0, v = 0, l = "trainer_estimated", ls = 0, li = 0, p = 0, m = {}, t = {} } end
	lv["first-aid"] = { name = "First Aid", from = 141, to = 300, target = 300, steps = {
		step(3447, "Healing Potion", 141, 165), step(1244433, "Healing Potion", 141, 165), step(990777, "Elixir", 165, 180), step(990778, "Bandage", 180, 210),
	} }
	ns.db.schematics[990777] = { prof = "Alchimia", name = "Elixir", out = 1, min = 1, max = 1, r = { { 2447, 1 } } }
	ns.db.unlearned = ns.db.unlearned or {}
	ns.db.unlearned[990778] = { prof = "Primo soccorso", name = "Bandage", out = 2, min = 1, max = 1, r = { { 2589, 1 } } }
	check(L.RecipeProfession(3447) == "alchemy" and L.RecipeProfession(1244433) == "first-aid" and L.RecipeProfession(990777) == "alchemy" and L.RecipeProfession(990778) == "first-aid",
		"a recipe's profession: the window that listed it, else its skill line: " .. table.concat({ tostring(L.RecipeProfession(3447)), tostring(L.RecipeProfession(1244433)), tostring(L.RecipeProfession(990777)), tostring(L.RecipeProfession(990778)) }, ","))
	local p = L.Path("First Aid")
	local ids = {}
	for _, s in ipairs(p.steps) do ids[#ids + 1] = s.id end
	check(table.concat(ids, ",") == "1244433,990778" and p.refused == 2, "First Aid's path: never an Alchemy recipe, its own Healing Potion kept: " .. table.concat(ids, ","))
	check(#lv["first-aid"].steps == 4 and L.Path("First Aid") == p, "the app's path itself unchanged, the copy made once")
	check(L.Path("Alchimia").refused == nil, "a path of its own recipes is the app's own")
	lv["first-aid"], ns.db.schematics[990777], ns.db.unlearned[990778] = nil, nil, nil
end

-- ---------------------- an essence of the path bought in the cheaper form
do
	local LESSER, GREATER = 16202, 16203
	mock.itemInfo[LESSER] = { "Lesser Eternal Essence", 2, 55, 0, 10, 0, 7, 12, 0 }
	mock.itemInfo[GREATER] = { "Greater Eternal Essence", 2, 60, 0, 10, 0, 7, 12, 0 }
	mock.cachedItems[LESSER], mock.cachedItems[GREATER] = true, true
	local names = { [LESSER] = "Lesser Eternal Essence", [GREATER] = "Greater Eternal Essence" }
	local nameByID = C_Item.GetItemNameByID
	C_Item.GetItemNameByID = function(id) return names[id] or (nameByID and nameByID(id)) end
	local scan = AzerothCapitalDB.scan
	AzerothCapitalDB.scan = { at = mock.now - 60, market = ns.Scan.Market(), listings = 50, items = {
		[LESSER] = { 15000, 40, 1, 15000, { 15000, 40 } }, [GREATER] = { 36000, 10, 1, 36000, { 36000, 10 } } } }
	-- Six Lesser at most 1g 65s each: two Greater (3g 60s) split cost less than six Lesser (1g 50s).
	local e = L.Converted({ i = LESSER, n = 6, max = 16500, name = "Lesser Eternal Essence" })
	check(e.i == GREATER and e.n == 2 and e.max == 49500 and e.name == "Greater Eternal Essence" and e.cv and e.cv.i == LESSER and e.cv.way == "split" and e.cv.wanted == 6 and e.cv.direct == 90000,
		"the path's line: two Greater at three times a Lesser's ceiling: " .. tostring(e.i) .. " " .. tostring(e.n))
	-- No Lesser within the ceiling: the Greater, which is.
	e = L.Converted({ i = LESSER, n = 6, max = 13200, name = "Lesser Eternal Essence" })
	check(e.i == GREATER and e.cv and e.cv.direct == nil, "no Lesser within the most to pay: the Greater")
	-- The Greater over three Lesser's ceiling: as it is.
	e = L.Converted({ i = LESSER, n = 6, max = 11000, name = "Lesser Eternal Essence" })
	check(e.i == LESSER and e.cv == nil, "no Greater within three Lesser's ceiling: the Lesser")
	-- On the Buy list: what is left of it after a Greater bought since, pro rata.
	local c = ns.Char()
	local sentBefore = c.levelBuy
	c.levelBuy = { at = mock.now - 10, prof = "enchanting", items = { [GREATER] = { n = 2, max = 49500, name = "Greater Eternal Essence",
		cv = { i = LESSER, name = "Lesser Eternal Essence", way = "split", n = 2, cost = 72000, wanted = 6, direct = 90000 } } } }
	local lines = L.BuyLines(function() return { [GREATER] = 1 } end)
	check(#lines == 1 and lines[1].i == GREATER and lines[1].n == 1 and lines[1].cv and lines[1].cv.n == 1 and lines[1].cv.cost == 36000 and lines[1].cv.wanted == 3, "one Greater left to buy")
	local line = { i = GREATER, name = "Greater Eternal Essence", need = 1, max = 49500, cv = lines[1].cv }
	check(ns.Sets.ConvertText(line) == "Compra 1 Greater Eternal Essence da dividere (clic destro): 3 Lesser Eternal Essence a 1g 20s l'una invece di 1g 50s", "said: " .. tostring(ns.Sets.ConvertText(line)))
	-- The path takes two Greater as they are and three Lesser, a Greater
	-- split: one line of three Greater, one of them to split, never three.
	local shopping = L.Shopping
	L.Shopping = function() return { { i = GREATER, n = 2, max = 40000, name = "Greater Eternal Essence" }, { i = LESSER, n = 3, max = 16500, name = "Lesser Eternal Essence" } }, {}, 0, 0 end
	L.SendToBuy({ own = true, market = ns.Scan.Market() }, "enchanting", {})
	lines = L.BuyLines(function() return {} end)
	check(#lines == 1 and lines[1].i == GREATER and lines[1].n == 3 and lines[1].cv and lines[1].cv.n == 1 and lines[1].cv.wanted == 3,
		"the line: three Greater, one to split: " .. tostring(lines[1] and lines[1].cv and lines[1].cv.n))
	-- Two of them bought since: the one left is the one to split.
	lines = L.BuyLines(function() return { [GREATER] = 2 } end)
	check(#lines == 1 and lines[1].n == 1 and lines[1].cv and lines[1].cv.n == 1, "one left, to split")
	-- Gold for one Greater: the Buy list offers one, and says one to split.
	L.Shopping = function() return { { i = LESSER, n = 9, max = 16500, name = "Lesser Eternal Essence" } }, {}, 0, 0 end
	L.SendToBuy({ own = true, market = ns.Scan.Market() }, "enchanting", {})
	local money, start = mock.player.money, ns.Session.startMoney
	mock.player.money, ns.Session.startMoney = 120000, 120000
	mock.fire("AUCTION_HOUSE_SHOW")
	local offered
	for _, x in ipairs(Q.BuyList()) do if x.i == GREATER then offered = x end end
	check(offered and offered.need == 1 and offered.cv and offered.cv.n == 1 and has(ns.Sets.ConvertText(offered), "Compra 1 Greater Eternal Essence da dividere (clic destro): 3 Lesser"),
		"the gold pays one: one to split, not three: " .. tostring(offered and ns.Sets.ConvertText(offered)))
	mock.fire("AUCTION_HOUSE_CLOSED")
	-- Gold for one Lesser (1g 65s at most) and not one Greater (4g 95s):
	-- the Lesser as it is, not a Greater the gold never pays.
	mock.player.money, ns.Session.startMoney = 30000, 30000
	L.Shopping = function() return { { i = LESSER, n = 1, max = 16500, name = "Lesser Eternal Essence" } }, {}, 0, 0 end
	L.SendToBuy({ own = true, market = ns.Scan.Market() }, "enchanting", {})
	mock.fire("AUCTION_HOUSE_SHOW")
	offered = nil
	for _, x in ipairs(Q.BuyList()) do if x.i == LESSER or x.i == GREATER then offered = x end end
	check(offered and offered.i == LESSER and offered.need == 1 and not offered.cv, "2g 25s to spend: one Lesser as it is: " .. tostring(offered and offered.i))
	mock.fire("AUCTION_HOUSE_CLOSED")
	mock.player.money, ns.Session.startMoney = money, start
	L.Shopping = shopping
	-- The path priced six Lesser as two Greater split (7g 20s, 1g 20s each).
	-- With no recent scan nothing at the house says the Greater are there:
	-- the line is for the Lesser, and its most to pay is a tenth over its
	-- own price here (1g 50s), never under it, or nobody would sell one.
	AzerothCapitalDB.scan.at = mock.now - 2 * 86400
	AzerothCapitalAppData.prices[LESSER] = { 15000, 15000, 3000 }
	local p = { buy = { { LESSER, 6, 0, 72000, false, "Lesser Eternal Essence" } } }
	local stepRows = { { kind = "c", share = 1, step = { x = 3, m = { { LESSER, 6, 0, 6, 0, 72000, "auction", 0, "Lesser Eternal Essence" } } } } }
	local ask = select(2, ns.Guard.Ask(LESSER))
	local auction = L.Shopping(p, stepRows, 0)
	local lesserLine = auction[1] and L.Converted(auction[1])
	check(ask == 15000 and lesserLine and lesserLine.i == LESSER and lesserLine.max == L.Ceiling(15000),
		"no scan to split by: the Lesser at a tenth over its own price: " .. tostring(ask) .. " " .. tostring(lesserLine and lesserLine.max))
	-- With the scan, the Greater split as the path priced them.
	AzerothCapitalDB.scan.at = mock.now - 60
	lesserLine = L.Converted(L.Shopping(p, stepRows, 0)[1])
	check(lesserLine.i == GREATER and lesserLine.n == 2, "with the scan: two Greater to split")
	AzerothCapitalAppData.prices[LESSER] = nil
	c.levelBuy = sentBefore
	AzerothCapitalDB.scan = scan
	C_Item.GetItemNameByID = nameByID
end

io.write(string.format("leveling tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
