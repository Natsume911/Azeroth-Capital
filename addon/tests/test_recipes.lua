-- Tests of the advice on items that teach recipes (RecipeItems.lua), with
-- Lua 5.1:
--
--   cd addon/tests && lua5.1 test_recipes.lua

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
local R = ns.RecipeItems
AzerothCapitalDB.settings.autoScan = false
ns.Char().professions = { { name = "Alchemy", rank = 180, max = 225 } }
-- Its Alchemy has been read (a recipe of it known, one no item here
-- teaches): a profession never read has its recipe items say to open it
-- first (test_firstsession.lua).
ns.Char().recipes = { [3170] = true }

AzerothCapitalAppData = {
	version = 2, generated = mock.now - 3600, market = "eu/normal/alliance", attribution = "Data by Umbral Market",
	prices = { [13517] = { 5000, 5200, 10 }, [50003] = { 100000, 100000, 10 }, [50004] = { 5000, 5000, 10 }, [50005] = { 5000, 5000, 10 }, [118] = { 300, 310, 4000 } },
	shopping = {}, deals = {}, posts = {}, crafts = {}, routes = {}, notices = {},
	recipes = {
		[13517] = { o = 118, n = "Minor Healing Potion", f = "alchemy", k = 55, p = 121, d = 400 },
		[13518] = { o = 2454, n = "Elixir of Lion's Strength", f = "alchemy", k = 250, p = -40, d = 12 },
		[50001] = { o = 9, n = "Thin Product", f = "tailoring", p = 500, d = 0.1 },
		[50002] = { o = 10, n = "Mystery", f = "alchemy" },
		[50003] = { o = 11, n = "Cooldown Thing", f = "alchemy", p = 20000, d = 50, cd = true, w = "Other Alt" },
		[50004] = { o = 12, n = "Slow One", f = "alchemy", p = 10, d = 20 },
		[50005] = { o = 13, n = "Middling", f = "alchemy", p = 100, d = 50 },
		[50006] = { o = 14, n = "No Price Known", f = "alchemy", p = 100, d = 50 },
	},
}

-- ------------------------------------------------------------ the advice
check(R.Advice(2447) == nil, "an item that teaches nothing gets no advice")

-- A recipe that pays and sells: bought back in days.
local a = R.Advice(13517)
check(a.teaches == "Minor Healing Potion" and a.profit == 121 and a.sold == 400, "what it teaches, the profit of a craft, the sales a day")
check(a.price == 5000 and a.crafts == 42 and math.abs(a.days - 42 / 40) < 1e-9, "42 crafts to pay for it; a tenth of the sales is yours")
check(a.level == "good" and has(a.verdict, "A 5000c al minimo d'asta si ripaga in 42 creazioni: circa 2 giorni vendendo la tua parte."), "the verdict in a sentence: " .. a.verdict)
check(a.lines[1][1] == "Insegna" and a.lines[1][2] == "Minor Healing Potion", "the first line says what it teaches")
local text = ""
for _, l in ipairs(a.lines) do text = text .. l[1] .. " | " .. l[2] .. "\n" end
check(has(text, "Richiede | Alchimia 55 (tu 180)") and has(text, "Profitto a creazione | +121c") and has(text, "Se ne vendono | 400.0 al giorno"), "skill needed next to yours, profit, sales: " .. text)

-- At a merchant its price there counts when it is the cheaper, limited
-- supply included; the merchant is named, with how many it had.
AzerothCapitalDB.merchants = { [7] = { name = "Recipe Seller", at = mock.now, b = ns.ClientBuild(), items = { { i = 13517, n = 1, p = 2000, a = 1 } } } }
a = R.Advice(13517)
check(a.price == 2000 and a.from == "merchant" and a.crafts == 17 and has(a.verdict, "A 2000c dal mercante si ripaga in 17 creazioni"), "the merchant's price when a merchant sells it for less")
local function lineOf(adv, left) for _, l in ipairs(adv.lines) do if l[1] == left then return l end end end
local seller = lineOf(a, "Dal mercante")
check(seller and seller[2] == "Recipe Seller · " .. ns.Money(2000) .. ", ne aveva 1" and seller[3] == "good", "the cheaper merchant named: " .. tostring(seller and seller[2]))
-- Dearer than the house: the auction counts, the merchant is still said.
AzerothCapitalDB.merchants[7].items[1].p = 9000
a = R.Advice(13517)
check(a.price == 5000 and a.from == "auction" and lineOf(a, "Anche dal mercante"), "the cheaper gold source wins")
-- Seen under an older build: its price no longer holds.
AzerothCapitalDB.merchants[7] = { name = "Recipe Seller", at = mock.now, b = "1.59.0.1", items = { { i = 13517, n = 1, p = 2000, a = 1 } } }
check(R.Advice(13517).price == 5000, "a merchant's price from an older build does not count")
-- Only for Merchant's Favor: its cost in Favor, no gold value.
AzerothCapitalDB.merchants[7] = { name = "Quartiermastro", at = mock.now, b = ns.ClientBuild(), items = { { i = 50006, n = 1, f = 150 } } }
a = R.Advice(50006)
local fav = a and lineOf(a, "A Favor")
check(a and fav and fav[2] == "150 · Quartiermastro" and a.price == nil and a.favor.favor == 150, "the Favor cost said: " .. tostring(fav and fav[2]))
check(a.level == "good" and a.verdict == "A Favor: 150 (Quartiermastro). Ogni creazione rende e il prodotto si vende.", "for Favor only: " .. a.verdict)
AzerothCapitalDB.merchants = {}
-- What the game client says of where the recipe comes from, as it says it.
AzerothCapitalDB.unlearned = AzerothCapitalDB.unlearned or {}
local savedUnlearned = AzerothCapitalDB.unlearned[3171]
AzerothCapitalDB.unlearned[3171] = { name = "Minor Healing Potion", prof = "Alchemy", out = 118, min = 1, max = 1, r = { { 2447, 1 } } }
AzerothCapitalDB.sources = { [3171] = "Venditore: Alchimista Mallory; Zona: Elwynn" }
a = R.Advice(13517)
check(a.said == "Venditore: Alchimista Mallory; Zona: Elwynn", "the client's text, as it is: " .. tostring(a.said))
local tip = { lines = {} }
function tip:AddDoubleLine(l, r) self.lines[#self.lines + 1] = l .. " | " .. r end
function tip:AddLine(t) self.lines[#self.lines + 1] = t end
R.Tooltip(tip, 13517)
check(tip.lines[#tip.lines] == "Il gioco dice: Venditore: Alchimista Mallory; Zona: Elwynn", "on the tooltip, last: " .. tostring(tip.lines[#tip.lines]))
AzerothCapitalDB.unlearned[3171], AzerothCapitalDB.sources = savedUnlearned, nil

-- A recipe whose craft loses money.
a = R.Advice(13518)
check(a.level == "bad" and has(a.verdict, "Non rende: ogni creazione perde 40c"), "a recipe that does not pay says so")
local skillLine
for _, l in ipairs(a.lines) do if l[1] == "Richiede" then skillLine = l end end
check(skillLine and skillLine[2] == "Alchimia 250 (tu 180)" and skillLine[3] == "slow", "a skill you do not have yet is marked")

-- A product that hardly sells.
a = R.Advice(50001)
check(a.level == "slow" and has(a.verdict, "si vende poco"), "profit on paper, no buyers")
for _, l in ipairs(a.lines) do if l[1] == "Richiede" then skillLine = l end end
check(has(skillLine[2], "Sartoria") and has(skillLine[2], "non è una tua professione"), "a profession you do not have")

-- Nothing known about its value.
a = R.Advice(50002)
check(a.level == "unknown" and a.profit == nil and has(a.verdict, "Non so dire se rende"), "no price, no verdict made up")

-- A cooldown recipe, known by another of your characters.
a = R.Advice(50003)
check(a.level == "slow" and a.crafts == 5 and has(a.verdict, "una per tempo di ricarica") and a.days == nil, "a cooldown recipe pays back one craft per cooldown")
text = ""
for _, l in ipairs(a.lines) do text = text .. l[1] .. " | " .. l[2] .. "\n" end
check(has(text, "La conosce già | Other Alt") and not a.known, "who of yours already knows it")

-- Slow and too slow.
a = R.Advice(50005)
check(a.level == "slow" and a.crafts == 50 and has(a.verdict, "circa 10 giorni, lenta"), "ten days is slow: " .. a.verdict)
a = R.Advice(50004)
check(a.level == "bad" and a.crafts == 500 and has(a.verdict, "più di un mese"), "over a month is a no")
a = R.Advice(50006)
check(a.level == "good" and a.price == nil and has(a.verdict, "non conosco il prezzo della ricetta"), "a recipe that pays with no price known for it")
-- Its own cheapest auction comes with its value, when the price list does not hold it.
AzerothCapitalAppData.recipes[50006].c = 3000
a = R.Advice(50006)
check(a.price == 3000 and a.crafts == 30 and has(a.verdict, "A 3000c al minimo d'asta si ripaga in 30 creazioni"), "the recipe's own price sent by the app")
AzerothCapitalAppData.recipes[50006].c = nil

-- The app says this character knows it (by name), or the game does (by product).
AzerothCapitalAppData.recipes[50006].w = "Other Alt, " .. ns.Char().name
a = R.Advice(50006)
check(a.known and a.level == "known" and has(a.verdict, "La conosci già"), "your own name among those who know it")

-- --------------------------------------- the recipes worth buying now
do
	local recipes = AzerothCapitalAppData.recipes
	recipes[13517].c, recipes[50005].c, recipes[50004].c, recipes[13518].c, recipes[50001].c = 5000, 5000, 5000, 900, 100
	recipes[50007] = { o = 15, n = "Too Hard Yet", f = "alchemy", k = 300, p = 5000, d = 100, c = 1000 }
	recipes[50006].c = 3000 -- known by this character (see above)
	local best = R.Best()
	check(#best == 2 and best[1].item == 13517 and best[2].item == 50005, "what pays within a month, the quickest first; no losers, no thin sellers, nothing known, nothing out of reach")
	check(#R.Best(1) == 1, "as many as asked")
	mock.printed = {}
	check(R.Print(8) == 2, "/ac recipes lists them")
	local out = table.concat(mock.printed, "\n")
	check(has(out, "Minor Healing Potion — costa 5000c, +121c a creazione, si ripaga in 42 creazioni (circa 2 giorni)"), "with price, profit and payback: " .. out)
	-- Typed, the list (three lines or more) goes to the terminal's Commands
	-- tab, not the chat.
	mock.printed = {}
	SlashCmdList.AZEROTHCAPITAL("recipes")
	local result = ns.Results.Current()
	local said = {}
	for _, l in ipairs(result and result.lines or {}) do said[#said + 1] = l.text end
	check(has(table.concat(said, "\n"), "ricette in vendita che si ripagano prima") and #mock.printed == 0 and ns.Terminal.tab == "commands"
		and ns.Terminal.frame:IsShown(), "the command: its list in the terminal, the chat left alone")
	for _, id in ipairs({ 13517, 50005, 50004, 13518, 50001, 50006 }) do recipes[id].c = nil end
	recipes[50007] = nil
	mock.printed = {}
	check(R.Print(8) == 0 and has(table.concat(mock.printed, "\n"), "nessuna ricetta in vendita"), "nothing worth buying says so")
end

-- ------------------------------------------------------------ the tooltip
local tip = mock.newTooltip()
mock.tooltipHooks[1](tip, { id = 13517 })
check(tip.lines[1] == "Comprala | +1s 21c a creazione" and tip.lines[2] == "Si ripaga in 42 creazioni" and #tip.lines == 3, "the verdict is the tooltip's first line, the profit of a craft on its right, then when it pays for itself: " .. table.concat(tip.lines, " / "))
IsShiftKeyDown = function() return true end
tip = mock.newTooltip()
mock.tooltipHooks[1](tip, { id = 13517 })
text = table.concat(tip.lines, "\n")
check(has(text, "Insegna | Minor Healing Potion") and has(text, "Profitto a creazione | +121c") and has(text, "si ripaga in 42 creazioni"), "with Shift the advice is on the item's tooltip: " .. text)
-- The sales figure says where it comes from.
do
	local sold = function()
		local t = mock.newTooltip()
		mock.tooltipHooks[1](t, { id = 118 })
		for _, l in ipairs(t.lines) do if has(l, "al giorno") then return l end end
	end
	check(sold() == "Se ne vendono circa 400 al giorno", "no note when the app does not say: " .. tostring(sold()))
	AzerothCapitalAppData.sales = { from = "regional", hours = 0 }
	check(sold() == "Se ne vendono circa 400 al giorno (stima regionale)", "a regional estimate is said to be one: " .. tostring(sold()))
	AzerothCapitalAppData.sales = { from = "house", hours = 31 }
	check(sold() == "Se ne vendono circa 400 al giorno (misurate qui)", "sales measured at this house: " .. tostring(sold()))
	AzerothCapitalAppData.sales = nil
end

-- A recipe with no auction price (a merchant's) still gets its lines.
tip = mock.newTooltip()
mock.tooltipHooks[1](tip, { id = 13518 })
text = table.concat(tip.lines, "\n")
check(has(text, "Insegna | Elixir of Lion's Strength") and has(text, "Non rende"), "also for a recipe that is not on sale at the auction house")
IsShiftKeyDown = function() return false end
tip = mock.newTooltip()
mock.tooltipHooks[1](tip, { id = 765 })
check(not has(table.concat(tip.lines, "\n"), "Insegna"), "nothing on other items")

-- The game knows a recipe that makes the same product: it is known.
mock.fire("TRADE_SKILL_SHOW")
a = R.Advice(13517)
check(a.known and a.level == "known" and a.lines[2][1] == "La conosci già", "a recipe you already know is said to be known")
-- The terminal's item page says it too.
check(has(table.concat(ns.Terminal.Item(50004).notes, "\n"), "Insegna Slow One. A 5000c al minimo d'asta si ripaga in 500 creazioni: più di un mese"), "the terminal's item page carries the verdict")
mock.fire("TRADE_SKILL_CLOSE")

-- ------------------------------------------------------- without the app
do
	AzerothCapitalAppData = nil
	-- The profession window lists the elixir as not learned yet.
	local info = C_TradeSkillUI.GetRecipeInfo
	C_TradeSkillUI.GetRecipeInfo = function(id)
		local r = info(id)
		if r and id == 3170 then r.learned = false end
		return r
	end
	AzerothCapitalDB.schematics[3170] = nil
	ns.Char().recipes[3170] = nil
	mock.fire("TRADE_SKILL_SHOW")
	check(AzerothCapitalDB.unlearned and AzerothCapitalDB.unlearned[3170] and AzerothCapitalDB.unlearned[3170].out == 2454, "a recipe the window lists but you have not learned is kept")
	check(AzerothCapitalDB.schematics[3170] == nil and ns.Char().recipes[3170] == nil, "apart from the ones you know")
	-- Prices from a scan of this house.
	AzerothCapitalDB.scan = { at = mock.now - 300, market = ns.Scan.Market(), listings = 4, items = {
		[2454] = { 500, 900, 20, 510, { 500, 300, 510, 600 } },
		[2449] = { 30, 9000, 90, 32, { 30, 4000, 32, 5000 } },
		[13518] = { 900, 3, 3, 900, { 900, 3 } },
	} }
	a = R.Advice(13518)
	-- 500 less 5 % = 475; two herbs at today's value of 32.
	check(a ~= nil and a.teaches == "Elixir of Lion's Strength" and a.profit == 411, "matched by its name and valued in game: " .. tostring(a and a.profit))
	check(a.price == 900 and a.crafts == 3 and a.level == "good" and has(a.verdict, "si ripaga in 3 creazioni: circa 5 giorni"), "in how many crafts and days, from how many auctions of it there are: " .. tostring(a.verdict))
	-- A week of scans without one going: it hardly sells.
	local today = math.floor(mock.now / 86400)
	local h = { day = today, hours = {}, items = { [2454] = string.format("%d:510:500:900:0", today) } }
	for d = today - 7, today do h.hours[d] = 24 end
	AzerothCapitalDB.scan.items[2454][3] = 1
	AzerothCapitalDB.history = { [ns.Scan.Market()] = h }
	ns.Touch()
	a = R.Advice(13518)
	check(a.level == "slow" and has(a.verdict, "si vende poco"), "never seen going in a week: it says so rather than promise: " .. tostring(a.verdict))
	AzerothCapitalDB.scan.items[2454][3] = 20
	AzerothCapitalDB.history = nil
	ns.Touch()
	a = R.Advice(13517)
	check(a ~= nil and a.known, "a recipe you know is matched by name too")
	-- Two recipes of one name (the second a copy from another version of the
	-- game, never learned): the pattern teaches the first, known already.
	local c = ns.Char()
	local professions = c.professions
	c.professions = { { name = "Tailoring", rank = 222, max = 300 } }
	mock.itemInfo[990042] = { "Pattern: Black Mageweave Vest", 1, 41, 0, 1, 1000, 9, 2, 0 }
	mock.cachedItems[990042] = true
	AzerothCapitalDB.schematics[12048] = { name = "Black Mageweave Vest", prof = "Tailoring", out = 9998, min = 1, max = 1, r = { { 4339, 2 } } }
	AzerothCapitalDB.unlearned[439086] = { name = "Black Mageweave Vest", prof = "Tailoring", out = 217246, min = 1, max = 1, r = { { 4339, 2 } } }
	c.recipes[12048] = true
	local entry = R.Entry(990042)
	check(entry and entry.spell == 12048 and entry.o == 9998, "the pattern teaches the first of its name: " .. tostring(entry and entry.spell))
	check(R.ForMe(990042) == nil, "nothing to learn from it once the first is known: " .. tostring(R.ForMe(990042)))
	AzerothCapitalDB.schematics[12048], AzerothCapitalDB.unlearned[439086], c.recipes[12048], c.professions = nil, nil, nil, professions
	check(R.Advice(271621) == nil and R.Advice(2447) == nil, "items that are not recipes are left alone")
	-- Learned since: no longer among the unlearned.
	C_TradeSkillUI.GetRecipeInfo = info
	mock.fire("TRADE_SKILL_LIST_UPDATE")
	check(AzerothCapitalDB.unlearned[3170] == nil and AzerothCapitalDB.schematics[3170] ~= nil, "once learned it moves to the recipes you know")
	mock.fire("TRADE_SKILL_CLOSE")
end

-- An enchant's formula: how often it is asked for in chat, and in how many
-- services its price comes back.
do
	local S = ns.Services
	mock.itemInfo[16252] = { "Formula: Enchant Weapon - Crusader", 3, 60, 0, 1, 12500, 9, 8, 0 }
	mock.itemInfo[16253] = { "Formula: Enchant Weapon - Of No Window", 3, 60, 0, 1, 12500, 9, 8, 0 }
	mock.cachedItems[16252], mock.cachedItems[16253] = true, true
	local effects, chars = AzerothCapitalDB.effects, AzerothCapitalDB.characters
	AzerothCapitalDB.effects = { [20034] = { name = "Enchant Weapon - Crusader", prof = "Enchanting", r = { { 16204, 5 } } },
		[13898] = { name = "Enchant Weapon - Fiery Weapon", prof = "Enchanting", r = { { 16204, 5 } } } }
	AzerothCapitalAppData = nil
	AzerothCapitalDB.scan = { at = mock.now - 300, market = ns.Scan.Market(), listings = 1, items = { [16252] = { 500000, 1, 1, 500000, { 500000, 1 } } } }
	ns.Touch()
	local me = ns.Char()
	me.professions = { { name = "Enchanting", rank = 300, max = 300 } }
	local hour = math.floor(mock.now / 3600) * 3600
	local function heard(d)
		me.demand = d
		mock.now = mock.now + 61 -- (what was read is kept a minute)
	end
	local function said(adv) for _, l in ipairs(adv.lines) do if l[1] == "Chiesto in chat" then return l[2] end end end
	check(R.Advice(16253) == nil, "a formula no window listed: nothing said")
	heard(nil)
	a = R.Advice(16252)
	check(a and a.effect and a.teaches == "Enchant Weapon - Crusader" and a.level == "unknown" and has(a.verdict, "Non so ancora quanto la chiedono") and said(a) == nil and a.price == 500000, "nothing heard yet: said, no figure: " .. tostring(a and a.verdict))
	heard({ v = 1, h = { [hour] = { l = 7200, k = { [20034] = 1 }, x = { ["weapon:crusader:0"] = 6, ["spell:20034"] = 3, ["weapon:fiery:0"] = 40, ["other:0:0"] = 9 } }, [hour - 3600] = { l = 3600, x = { ["weapon:crusader:0"] = 2 } },
		[hour - 31 * 86400] = { l = 99999, x = { ["weapon:crusader:0"] = 500 } } }, w = {} })
	a = R.Advice(16252)
	check(a.asked == 12 and a.level == "good" and said(a) == "12 volte in 3 h di ascolto", "asks by link and by words, of the last 30 days, not another enchant's: " .. tostring(said(a)))
	check(a.services == nil and a.verdict == "Te la chiedono in chat, negli ultimi 30 giorni.", "no tips yet: no count of services")
	me.services = { { id = "1", at = 1, t = 30000 }, { id = "2", at = 2, t = 50000 }, { id = "3", at = 3, t = 90000 }, { id = "4", at = 4, t = 900000, presumed = true } }
	a = R.Advice(16252)
	check(a.services == 10 and has(a.verdict, "si ripaga in 10 servizi, con la tua mancia mediana di"), "50g at a median tip of 5g: ten services: " .. tostring(a.verdict))
	local v = ns.Native and ns.Native.Verdict and ns.Native.Verdict(16252, nil, {})
	check(not v or v.kind ~= "recipe" or has(v.text, "Te la chiedono in chat") and has(v.context, "10 servizi"), "the tooltip's first line: " .. tostring(v and v.text))
	heard({ v = 1, h = { [hour] = { l = 80000, x = { ["weapon:crusader:0"] = 1 } } }, w = {} })
	a = R.Advice(16252)
	check(a.level == "bad" and has(a.verdict, "Quasi nessuno la chiede") and has(said(a), "1 volta in"), "hardly ever in enough listening: " .. tostring(a.verdict))
	heard({ v = 1, h = { [hour] = { l = 3600, x = { ["weapon:crusader:0"] = 1 } } }, w = {} })
	check(R.Advice(16252).level == "unknown", "once in an hour: too early to say")
	heard({ v = 2, h = { [hour] = { l = 3600, x = { ["weapon:crusader:0"] = 90 } } } })
	check(S.AskedFor(20034).n == 0, "a table of another version is not read")
	heard(nil)
	me.recipes = me.recipes or {}
	me.recipes[20034] = true
	check(R.Advice(16252).known, "known: no need to buy it")
	me.recipes[20034] = nil
	me.services = nil
	AzerothCapitalDB.effects, AzerothCapitalDB.characters = effects, chars
end

check(#ns.MissingFiles() == 0, "every file loaded, this one included")
check(#(AzerothCapitalDB.errors or {}) == 0, "no errors recorded: " .. tostring((AzerothCapitalDB.errors or {})[1] and AzerothCapitalDB.errors[1].e))

io.write(string.format("recipe item tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
