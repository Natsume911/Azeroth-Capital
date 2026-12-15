-- Tests of the path to 300 beside the profession window (Leveling.lua and
-- the Level up tab of Crafting.lua), with Lua 5.1:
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
-- This file tests the optional Profession panel: the panels are turned on (they are off by default).
AzerothCapitalDB.settings.panels = true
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

-- ------------------------------------------------------------ the panel
mock.fire("TRADE_SKILL_SHOW")
local cp = AzerothCapitalCraftPanel
check(cp ~= nil and cp:IsShown(), "the panel opens beside the profession window")
cp.tabs.level:Click()
check(C.view == "level", "the Level up tab")
check(has(cp.rows[1].left:GetText(), "Percorso fino a 300") and has(cp.rows[1].right:GetText(), "ricette di adesso"), "the first row names the path and leads to the recipes of now")
check(has(cp.rows[2].left:GetText(), "62–75 Minor Healing Potion") and has(cp.rows[2].left:GetText(), "|cffffff00"), "the current step, in the colour it has now: " .. tostring(cp.rows[2].left:GetText()))
check(has(cp.rows[2].right:GetText(), "×" .. rows[1].crafts), "with the crafts left: " .. tostring(cp.rows[2].right:GetText()))
check(has(cp.rows[3].left:GetText(), "Lavorante") and has(cp.rows[3].right:GetText(), "istruttore"), "the rank to learn next")
-- Where to learn it: the trainer of this character's faction, and a click
-- puts it in TomTom (positions here are synthetic).
local rankStep = AzerothCapitalAppData.chars[guid].leveling.alchemy.steps[2]
local guideWhere = ns.RankGuide.where
rankStep.places = { { "horde", "Trainer H", "Durotar", "" }, { "alliance", "Trainer A", "Elwynn Forest", "Goldshire" } }
ns.RankGuide.where = { ["Trainer A"] = { id = 92001, map = 1429, x = 40.0, y = 60.0, zone = "Elwynn Forest", area = "Goldshire" } }
local added = {}
TomTom = { AddWaypoint = function(_, map, x, y, opts) added[#added + 1] = { map, x, y, opts.title } return #added end }
C.Refresh()
check(has(cp.rows[3].right:GetText(), "Elwynn Forest"), "the rank's row names the zone of this faction's trainer: " .. tostring(cp.rows[3].right:GetText()))
cp.rows[3]:Click()
check(#added == 1 and added[1][1] == 1429 and math.abs(added[1][2] - 0.4) < 1e-9 and added[1][4] == "Trainer A", "a click on the rank: TomTom takes you to its trainer")
TomTom, ns.RankGuide.where, rankStep.places = nil, guideWhere, {}
C.Refresh()
check(has(cp.rows[4].left:GetText(), "75–110 Elixir of Lion's Strength") and has(cp.rows[4].left:GetText(), "|cffff8040"), "a later step, orange when you get there")
check(has(cp.rows[5].left:GetText(), "110–150 Elixir of Wisdom") and not cp.rows[6]:IsShown(), "to the end of the path")
check(has(cp.status:GetText(), "Abilità 62 di 75.") and has(cp.status:GetText(), "Fino a 150: 3 passi") and has(cp.status:GetText(), "si ferma a 150"), "the status: where you are, what is left, where it stops: " .. tostring(cp.status:GetText()))
check(C.recipe == 2330 and cp.craft:GetText() == "Crea 3 di " .. rows[1].crafts and cp.craft:IsEnabled(), "the button crafts the current step's recipe, as many as the bags allow: " .. tostring(cp.craft:GetText()))
check(cp.shop:IsShown() and cp.shop:GetText() == "Spesa all'asta", "the materials button is there")

-- The tooltip of a step: where you are, the app's sentences, the bags.
local lines = table.concat(L.Explain(rows[1], skill), "\n")
check(has(lines, "Da dove sei (62): circa " .. rows[1].crafts .. " creazioni fino a 75.") and has(lines, "Da 60 a 75: circa 22 creazioni") and has(lines, "Con i materiali nelle borse: 3 creazioni."), "a step's tooltip: " .. lines)
-- A recipe you do not know: the row says so, and the tooltip opens with
-- what to do about it.
check(rows[1].learn == nil and rows[3].learn and rows[3].learn.how == "trainer_estimated" and rows[3].learn.skill == 85, "what a recipe not known takes to learn")
check(rows[4].learn and rows[4].learn.how == "auction" and rows[4].learn.item == 4567 and rows[4].learn.cost == 500, "an item that teaches it, and its price")
local _, right = L.RowText(rows[3], skill)
check(has(right, "impara") and has(right, "×" .. rows[3].crafts) and not has(select(2, L.RowText(rows[1], skill)), "impara"), "the row of a recipe to learn says so: " .. right)
check(L.Explain(rows[3], skill)[1] == "Prima impara Elixir of Lion's Strength dall'istruttore, al più tardi da abilità 85 (da confermare dall'istruttore).", "an estimate is called one, to be confirmed at the trainer: " .. L.Explain(rows[3], skill)[1])
-- Once a trainer's window listed it, the tooltip gives the real skill at once.
check(not has(table.concat(L.Explain(rows[3], skill, "alchemy"), "\n"), "letto nella sua finestra"), "nothing read at a trainer yet: nothing claimed")
AzerothCapitalDB.trainers = { alchemy = { at = mock.now, lines = { ["Elisir di forza leonina"] = { s = 50, c = 100, i = 2454, t = mock.now } } } }
check(L.Explain(rows[3], skill, "alchemy")[1] == "Prima impara Elixir of Lion's Strength dall'istruttore, da abilità 50, " .. ns.Money(100) .. " (letto nella sua finestra).", "the trainer's own word, by the item the recipe makes: " .. L.Explain(rows[3], skill, "alchemy")[1])
-- A window this character opened that listed what is taught at that level,
-- and not this recipe.
AzerothCapitalDB.trainers = { alchemy = { at = mock.now, lines = { ["Altro"] = { s = 80, c = 100, i = 999, t = mock.now } } } }
check(not has(L.Explain(rows[3], skill, "alchemy")[1], "non c'era"), "another character's window says nothing about this one")
ns.Char().trainers = { alchemy = { r = 80, t = mock.now } }
check(has(L.Explain(rows[3], skill, "alchemy")[1], "(da confermare dall'istruttore). Nella finestra dell'istruttore che hai aperto non c'era"), "a trainer that does not list it: said, not hidden: " .. L.Explain(rows[3], skill, "alchemy")[1])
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
check(L.LearnFirst(rows[3]) == "Per salire: prima impara Elixir of Lion's Strength dall'istruttore (da abilità 85, " .. ns.Money(rows[3].learn.cost) .. ", da confermare), poi " .. rows[3].crafts .. " creazioni fino a 110.",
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
check(L.LearnFirst(rows[3]) == "To level: first learn Elixir of Lion's Strength at the trainer (from skill 85, " .. ns.Money(rows[3].learn.cost) .. ", to be confirmed), then " .. rows[3].crafts .. " crafts to 110.", "an estimate in English: " .. tostring(L.LearnFirst(rows[3])))
ns.SetLanguage("it")
check(has(L.LearnFirst(rows[4]), "Per salire: prima compra l'oggetto che insegna Elixir of Wisdom all'asta (circa " .. ns.Money(500) .. "), poi"), "an item to buy first: " .. tostring(L.LearnFirst(rows[4])))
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

-- The stretch in one click: as many as the bags allow (the game makes them
-- one after the other), one cast of the game's.
mock.crafted = {}
cp.craft:Click()
check(#mock.crafted == 1 and mock.crafted[1][1] == 2330 and mock.crafted[1][2] == 3 and mock.crafted[1][3] == true, "one click crafts what the bags allow of the stretch")
mock.fire("TRADE_SKILL_ITEM_CRAFTED_RESULT")
mock.fire("UNIT_SPELLCAST_INTERRUPTED", "player", nil, 2330)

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

cp.shop:Click()
check(L.Sent() == "alchemy" and has(cp.status:GetText(), "Nella scheda Compra dell'asta: 1 ricetta da imparare (in cima) e 4 materiali.") and has(cp.status:GetText(), "Dal mercante: 44 × Empty Vial."), "the recipe and the materials go to the Buy tab: " .. tostring(cp.status:GetText()))
check(cp.shop:GetText() == "Togli spesa", "the button now takes them back")
local buy = L.BuyLines(Q.BoughtSince)
check(#buy == 5 and buy[1].i == 4567 and buy[1].recipe == true and buy[1].n == 1 and buy[2].name == "Briarthorn" and buy[2].n == 60, "the lines for the auction panel, the recipe first")
mock.fire("AUCTION_HOUSE_SHOW")
Q.BuildBuy()
local inQueue = {}
for _, e in ipairs(Q.entries) do inQueue[e.i] = e end
check(inQueue[2447] and inQueue[2447].kind == "shop" and inQueue[2447].need == byId[2447].n and inQueue[2447].max == 111, "the Buy tab lists them, with their ceiling")
check(inQueue[4567] and inQueue[4567].recipe == true and inQueue[4567].need == 1 and inQueue[4567].max == 551 and has(inQueue[4567].name, "(da imparare)"), "and the recipe to learn, named as such: " .. tostring(inQueue[4567] and inQueue[4567].name))
check(Q.budget >= byId[2447].n * 111, "and they count in the session's spending limit")
-- Bought since: no longer asked for.
Q.Record(2447, 10, 1000)
Q.BuildBuy()
inQueue = {}
for _, e in ipairs(Q.entries) do inQueue[e.i] = e end
check(inQueue[2447].need == byId[2447].n - 10, "what was bought since is not asked for again")
mock.fire("AUCTION_HOUSE_CLOSED")
cp.shop:Click()
check(L.Sent() == nil and #L.BuyLines(Q.BoughtSince) == 0 and cp.shop:GetText() == "Spesa all'asta", "a second click takes them off the Buy tab")

-- When the path is what is left to do (no plan left), its shopping goes on
-- the Buy list by itself at the auction house; taken back by hand, it stays
-- off until sent again.
do
	local c = ns.Char()
	local profs = c.professions
	c.professions = { { name = "Alchimia", rank = 62, max = 75 } }
	check(c.levelAuto == false and L.ShoppingLeft() == 0, "taken back by hand: remembered, and not counted")
	mock.fire("AUCTION_HOUSE_SHOW")
	check(L.Sent() == nil, "so it is not sent by itself")
	mock.fire("AUCTION_HOUSE_CLOSED")
	L.SetAuto(true)
	-- By itself, the next step alone (Minor Healing Potion, 62 to 75): its
	-- Peacebloom and Silverleaf; the later steps' Earthroot, Briarthorn and
	-- the recipe they learn wait for their turn (the panel's button sends
	-- the whole path, as above).
	local n = L.ShoppingLeft()
	check(n == 2, "the guide counts the next step's lines to buy: " .. n)
	local task
	for _, t in ipairs(ns.Session.Tasks()) do if t.key == "buy" then task = t end end
	check(task and task.title == "Compra 2 materiali alla casa d'aste", "and says to buy them: " .. tostring(task and task.title))
	mock.fire("AUCTION_HOUSE_SHOW")
	local queued = {}
	for _, e in ipairs(Q.entries) do queued[e.i] = e end
	check(L.Sent() == "alchemy" and L.SentStep() == 75 and Q.mode == "buy" and #Q.entries == 2 and queued[2447] and queued[765] and not queued[2450] and not queued[4567] and Q.Searching(),
		"the path is what is left: its next step's shopping on the Buy tab by itself, searched")
	mock.fire("AUCTION_HOUSE_CLOSED")
	-- The panel's button still sends the whole path in its place.
	cp.shop:Click()
	check(L.Sent() == "alchemy" and L.SentStep() == nil and #L.BuyLines(Q.BoughtSince) == 5, "the panel's button: the whole path, chosen")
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
	cp.shop:Click()
	check(has(cp.status:GetText(), "Bastano 95 volte su 100") and has(cp.status:GetText(), tostring(spare) .. " creazioni oltre la media"), "the status says the list is a sure one: " .. tostring(cp.status:GetText()))
	local lines = {}
	for _, l in ipairs(L.BuyLines(Q.BoughtSince)) do lines[l.i] = l end
	check(lines[2450].n == sure[2450].n, "and that is what goes to the Buy tab")
	cp.shop:Click()
	check(L.Sent() == nil, "taken back")
	C.status = ""
end

-- ------------------------------------------------------------- progress
-- At the cap: the rank comes first, with where to learn it.
skill = 75
C.status = ""
C.Refresh()
check(has(cp.rows[2].left:GetText(), "Ora:") and has(cp.rows[2].left:GetText(), "Lavorante"), "at the cap the rank is the next thing to do")
check(has(cp.status:GetText(), "Sei al massimo del rango: Da un istruttore della professione."), "and the status says where: " .. tostring(cp.status:GetText()))
-- Journeyman learned, a recipe not known yet.
skill, cap = 80, 150
C.recipe = nil
C.Refresh()
check(has(cp.rows[2].left:GetText(), "80–110 Elixir of Lion's Strength") and not has(cp.rows[2].left:GetText(), "Lavorante"), "the rank learned is no longer a step")
check(cp.craft:GetText() == "Ricetta da imparare" and not cp.craft:IsEnabled(), "a recipe to learn cannot be crafted yet")
check(has(cp.rows[2].right:GetText(), "impara") and has(cp.status:GetText(), "Abilità 80 di 150. Prima impara Elixir of Lion's Strength dall'istruttore, al più tardi da abilità 85"), "and the panel says what to do first: " .. tostring(cp.status:GetText()))
-- Once learned (the profession window lists it as known) it can.
learned[3170] = true
ns.CaptureRecipes()
counts[2449] = 4
C.Refresh()
check(has(cp.craft:GetText(), "Crea 2 di ") and cp.craft:IsEnabled(), "learned: the button crafts it: " .. tostring(cp.craft:GetText()))
-- Materials for the whole stretch: all of it in one click.
counts[2449] = 400
C.Refresh()
check(cp.craft:GetText() == "Crea tutti (" .. L.Rows(p, skill, cap)[1].crafts .. ")", "with the materials for the whole stretch: Craft all: " .. tostring(cp.craft:GetText()))
counts[2449] = 4
C.Refresh()

-- The first row switches to the recipes of now, and back.
cp.rows[1]:Click()
check(C.levelMode == "now" and has(cp.rows[1].left:GetText(), "Ricette di adesso") and not cp.shop:IsShown(), "the recipes of right now, one click away")
cp.rows[1]:Click()
check(C.levelMode == "path" and has(cp.rows[1].left:GetText(), "Percorso fino a 300") and cp.shop:IsShown(), "and back to the path")

-- Past the end of the app's path: it says why it ends.
skill, cap = 150, 150
C.status = ""
C.Refresh()
check(not cp.rows[2]:IsShown() and has(cp.status:GetText(), "Abilità 150 di 150.") and has(cp.status:GetText(), "si ferma a 150"), "at the end of the path it says why it stops: " .. tostring(cp.status:GetText()))

-- Without a path from the app the addon works its own out (test_planner.lua)
-- from the recipes the game has listed.
AzerothCapitalAppData.chars[guid].leveling = nil
skill, cap = 80, 150
C.levelMode = nil
C.Refresh()
local first = cp.rows[1]:IsShown() and cp.rows[1].left:GetText() or ""
local own = L.Path("Alchemy")
check(own ~= nil and own.own == true and has(first, "Percorso fino a 300") and cp.shop:IsShown(), "no path from the app: the addon's own, in the same tab: " .. first)
-- With neither (no recipe of the profession the addon has thresholds for)
-- the tab is the list of right now, as before.
local planner = ns.Planner.For
ns.Planner.For = function() return nil end
C.Refresh()
first = cp.rows[1]:IsShown() and cp.rows[1].left:GetText() or ""
check(not has(first, "Percorso") and not has(first, "Ricette di adesso") and not cp.shop:IsShown(), "no path: the recipes of right now, and no first row: " .. first)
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
	check(task and task.title == "Impara Elixir of Lion's Strength dall'istruttore" and task.place == nil and crafts() == 0,
		"a recipe from the trainer: the task, and no craft of it: " .. tostring(task and task.title))
	local card = ns.Session.Card()
	check(card.task and card.task.key == "learn" and card.button.kind == "none", "the card says it, with no button that would do something else")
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

io.write(string.format("leveling tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
