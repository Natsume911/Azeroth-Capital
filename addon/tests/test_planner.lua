-- Tests of the path to 300 the addon works out by itself (Planner.lua,
-- SkillData.lua, RankGuide.lua), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_planner.lua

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
local P, L, C = ns.Planner, ns.Leveling, ns.CraftQueue
AzerothCapitalDB.settings.autoScan = false

-- ------------------------------------------------------ the game's data
check(type(ns.SkillData) == "table" and ns.SkillData.recipes > 2000 and type(ns.SkillData.build) == "string", "the thresholds of the game's recipes come with the addon")
local alchemy = P.Thresholds("alchemy")
check(alchemy[2330] and alchemy[2330][1] == 55 and alchemy[2330][2] == 95, "Minor Healing Potion: yellow at 55, grey at 95")
check(P.Thresholds("cooking")[2538] and P.Thresholds("cooking")[2538][1] == 45, "Charred Wolf Meat: yellow at 45")
check(next(P.Thresholds("nope")) == nil, "no thresholds for what is no profession")
local count = 0
for slug, data in pairs(ns.SkillData.lines) do
	for _ in data:gmatch("%d+:%d+:%d+") do count = count + 1 end
	check(ns.ProfessionSlug(slug) == slug, "a profession the addon knows: " .. slug)
end
check(count == ns.SkillData.recipes, "as many recipes as the file says")
check(#ns.RankGuide.ranks == 4 and ns.RankGuide.ranks[2].key == "journeyman" and ns.RankGuide.ranks[2].cap == 150 and ns.RankGuide.ranks[2].level == 10, "the ranks, as the app has them")
check(ns.RankGuide.professions.cooking.expert.how == "book" and ns.RankGuide.professions.cooking.artisan.from == 225, "how cooking's ranks are learned")

-- ------------------------------------------------------- a small world
-- Items: 101…106 materials, 201…203 products, 9001 an item that teaches.
local function world(o)
	o = o or {}
	local env = { at = 1000, source = "scan" }
	local known = o.known or { [1] = true, [5] = true }
	local trainer = o.trainer or { [2] = { 40, 500 } }
	local items = o.items or { [3] = { item = 9001, price = 100000, vendor = false } }
	local books = o.books or {
		[101] = { levels = { { 100, 5 }, { 200, 5 } }, listed = 10, price = 100 },
		[102] = { price = 50 },
		[103] = { price = 10 },
		[105] = { price = 10 },
		[106] = { vendor = 7 },
	}
	local sell = o.sell or { [201] = 20, [202] = 150, [203] = 1 }
	function env.known(spell) return known[spell] == true end
	function env.trainer(r) local t = trainer[r.id] if t then return t[1], t[2] end end
	function env.recipeItem(r) return items[r.id] end
	function env.book(item) return books[item] end
	function env.vendorSell(item) return sell[item] end
	function env.resale(item) local r = o.resale and o.resale[item] if r then return r[1], r[2] end end
	function env.ask(item) return o.ask and o.ask[item] or nil end
	function env.have(item) return o.have and o.have[item] or 0 end
	function env.name(item) return "Item " .. item end
	function env.trainerRead() return o.trainerRead ~= false end
	function env.faction() return "alliance" end
	return env
end
local function recipes(extra)
	local list = {
		{ id = 1, name = "Alpha", out = 201, yield = 1, r = { { 101, 1 } }, y = 45, g = 85 },   -- known
		{ id = 2, name = "Beta", out = 202, yield = 1, r = { { 102, 2 } }, y = 60, g = 100 },   -- the trainer's, from 40
		{ id = 3, name = "Gamma", out = 203, yield = 1, r = { { 103, 1 } }, y = 90, g = 130 },  -- from a dear item
		{ id = 4, name = "Delta", out = 0, yield = 1, r = { { 103, 1 } }, y = 50, g = 90 },     -- nobody knows from where
		{ id = 5, name = "Epsilon", out = 0, yield = 1, r = { { 104, 1 } }, y = 100, g = 140 }, -- a material with no price
	}
	for _, r in ipairs(extra or {}) do list[#list + 1] = r end
	return list
end
local function plan(o, input)
	local i = { slug = "testing", name = "Testing", skill = 1, cap = 75, level = 60, recipes = recipes(o and o.extra) }
	for k, v in pairs(input or {}) do i[k] = v end
	return P.Plan(i, world(o))
end
local function crafts(p)
	local out = {}
	for _, s in ipairs(p.steps) do
		out[#out + 1] = s.k == "r" and ("rank " .. s.rank) or string.format("%s %d-%d", s.n, s.a, s.b)
	end
	return table.concat(out, ", ")
end

-- ------------------------------------------------------------ the path
local p = plan()
check(p.own == true and p.from == 1 and p.target == 300 and p.source == "scan", "an own path, from where the character stands")
-- Gamma has to be bought to go past 100 anyway: once it is, it takes over
-- from Beta where Beta turns green and costs crafts.
check(crafts(p) == "Alpha 1-40, Beta 40-75, rank journeyman, Beta 75-90, Gamma 90-130, Epsilon 130-140", "the known recipe, then the trainer's from the skill it asks, cut at the rank, then the one that goes on: " .. crafts(p))
check(p.to == 140 and p.stop == "Da 140 nessuna ricetta che conosco dà punti.", "it stops where no recipe goes on, and says so: " .. tostring(p.stop))
check(p.unknown == 1 and p.missing == 1, "one recipe of unknown origin, one with an unpriced material")
local a, b, rank, b2, g = p.steps[1], p.steps[2], p.steps[3], p.steps[4], p.steps[5]
-- The recipe with a material no price is known of goes on only where no
-- priced one does, and says which price it lacks; its cost is in no sum.
local e = p.steps[6]
check(e.n == "Epsilon" and e.np and #e.np == 1 and e.np[1] == 104 and p.np and #p.np == 1 and p.np[1] == 104, "the last stretch lacks a price")
check(has(table.concat(e.t, " "), "Costo non noto: manca il prezzo di Item 104.") and has(table.concat(e.t, " "), "da comprare, prezzo sconosciuto") and not has(table.concat(e.t, " "), "non in vendita ora"),
	"and says which: " .. table.concat(e.t, " / "))
check(not a.np and not g.np, "the others have theirs")
check(a.x == 39 and a.l == "known" and a.r == 0, "orange all the way: a craft a point")
-- 39 units up the book: 5 at 100, 5 at 200, the 29 the house does not list at 200.
check(a.m[1][1] == 101 and a.m[1][4] == 39 and a.m[1][5] == 29 and a.m[1][6] == 7300 and a.c == 7300, "materials bought up the price levels, the unlisted ones at the dearest: " .. tostring(a.c))
check(a.made == 39 and a.ve == 39 and a.v == 39 * 20, "the products go to a merchant")
check(b.l == "trainer" and b.ls == 40 and b.r == 500 and b2.l == "known" and b2.r == 0, "the trainer's recipe is paid once, at its first step")
check(b.m[1][4] == b.x * 2 and b.m[1][6] == b.x * 100, "two units a craft")
check(rank.k == "r" and rank.a == 75 and rank.b == 150 and rank.lv == 10 and has(rank.t[1], "150"), "the rank before the first craft over its cap")
check(g.l == "auction" and g.li == 9001 and g.r == 100000, "a recipe from an item counts the item")
check(p.recipes == 100500 and p.cost == a.c + b.c + b2.c + g.c and p.net == p.cost + p.recipes - p.back, "the sums")
check(#p.buy == 3 and p.buy[1][1] == 101 and p.buy[1][2] == 39 and p.buy[1][3] == 29 and p.buy[1][4] == 7300 and p.buy[1][5] == false, "the shopping list by item")
check(has(a.t[1], "Da 1 a 40: circa 39 creazioni") and has(a.t[2], "Arancione per tutto il tratto"), "a step's sentences: " .. tostring(a.t[1]))
check(has(table.concat(b.t, " "), "dall'istruttore da abilità 40") and has(table.concat(b.t, " "), "letto nella sua finestra"), "where the recipe comes from")
check(has(table.concat(g.t, " "), "Item 9001") and has(table.concat(g.t, " "), "all'asta"), "the item that teaches it")
check(has(table.concat(a.t, " "), "29 non in vendita ora"), "what the house does not list is said")
check(has(table.concat(p.notes, " "), "senza l'app") and has(table.concat(p.notes, " "), "Altre 1 ricette non sono contate"), "the notes say what the path rests on")

-- Each stretch says what else it weighed and what it could not use, as
-- the app's last line of a step does.
check(has(a.t[#a.t], "Alternative considerate: nessun'altra ricetta nota fa tutto questo tratto.") and has(a.t[#a.t], "Non usabili qui: Epsilon (manca il prezzo di Item 104)."),
	"Alpha's stretch: nothing else takes it, Epsilon lacks a price: " .. tostring(a.t[#a.t]))
check(b.alts[1] and b.alts[1].name == "Alpha" and b.alts[1].extra > 0 and has(b.alt, "Alternative considerate: Alpha +"), "Beta's: Alpha weighed, at what it costs more: " .. tostring(b.alt))
check(has(b.alt, "Delta (non so dove si impara)") and has(b.alt, "Epsilon (manca il prezzo di Item 104)") and b.t[#b.t] == b.alt, "and the recipes it could not use, with why: " .. tostring(b.alt))
local two = L.AltLines(b)
check(two and #two == 2 and has(two[1], "Alpha") and has(two[2], "Non usabili qui: "), "in two lines for the profession window's pane")
-- The rank's trainer price: not known until its window is read.
check(rank.fk == false and rank.fee == 0 and p.unread == 1 and p.fees == 0 and has(table.concat(rank.t, " "), "non è ancora noto"), "a rank's price unknown, and said so")
check(has(table.concat(p.notes, " "), "Il prezzo dell'istruttore per 1 rango non è ancora noto"), "in the notes too")
AzerothCapitalDB.trainers = { testing = { at = mock.now, lines = { ["Journeyman Tester"] = { s = 50, c = 500, lv = 10, t = mock.now } } } }
local paid = plan()
local paidRank
for _, s in ipairs(paid.steps) do if s.k == "r" then paidRank = s end end
check(paidRank and paidRank.fk and paidRank.fee == 500 and paid.fees == 500 and paid.unread == 0, "read in the trainer's window: by the level the rank asks")
check(has(table.concat(paidRank.t, " "), "All'istruttore costa " .. ns.Money(500) .. " (letto nella sua finestra)."), "and said: " .. table.concat(paidRank.t, " / "))
-- The line the window offered as its rank, noted with the cap it lifts.
AzerothCapitalDB.trainers.testing.lines["Testing"] = { s = 50, c = 700, rk = 75, t = mock.now }
check(ns.Trainer.RankFee("testing", { key = "journeyman", level = 10, from = 50, cap = 150 }, 75) == 700, "the window's own rank line first")
check(ns.Trainer.RankFee("testing", { key = "expert", level = 20, from = 125, cap = 225 }, 150) == nil, "and nothing for a rank no window offered")
AzerothCapitalDB.trainers = nil

-- The skill an estimated recipe is counted from: the app's rule (the
-- shared cases of fixtures/parity.lua; the engine's side: leveling.rs).
dofile("../../fixtures/parity.lua")
for i, c in ipairs(Parity.learn) do
	local at, est = P.LearnAt(c.y, c.item, c.trainer)
	check(at == c.at and est == c.est, string.format("learn %d: %s %s, not %s %s", i, tostring(at), tostring(est), tostring(c.at), tostring(c.est)))
end
check(#Parity.learn >= 5, "learn cases")
-- An item that does not say its skill: from yellow, marked as a guess.
local noskill = plan({ items = { [3] = { item = 9001, price = 100, vendor = true } } })
for _, s in ipairs(noskill.steps) do
	if s.k == "c" and s.id == 3 then
		check(s.a >= 90 and has(table.concat(s.t, " "), "la conto da 90, dove diventa gialla"), "never earlier than yellow, and said: " .. table.concat(s.t, " / "))
		break
	end
end

-- A product worth more at a merchant than its materials is a wrong price,
-- not a way to make gold: it never counts for more than they cost.
check(b.v == b.x * 150, "what the merchant pays is shown as it is")
local rich = plan({ sell = { [201] = 100000 } })
local alphaEnd, betaThere = 0, false
for _, s in ipairs(rich.steps) do
	if s.k == "c" and s.id == 1 then alphaEnd = math.max(alphaEnd, s.b) end
	if s.k == "c" and s.id == 2 then betaThere = true end
end
check(alphaEnd < 80 and betaThere, "and the path does not chase it: Alpha is not ridden to grey for its merchant price: " .. crafts(rich))

-- What the character has is used first.
local stocked = plan({ have = { [101] = 10 } })
check(stocked.steps[1].m[1][3] == 10 and stocked.steps[1].m[1][4] == 29 and stocked.steps[1].m[1][6] == 5300, "ten in the bags: twenty-nine to buy")

-- A recipe that has to be bought is used only where it saves more than it costs.
local cheap = plan({ items = { [3] = { item = 9001, price = 100, vendor = true, skill = 70 } } })
check(has(crafts(cheap), "Gamma 70-") or has(crafts(cheap), "Gamma 7"), "a cheap recipe from a merchant comes in as soon as it can be learned: " .. crafts(cheap))
local gamma
for _, s in ipairs(cheap.steps) do if s.k == "c" and s.id == 3 then gamma = gamma or s end end
check(gamma and gamma.l == "vendor" and gamma.ls == 70 and gamma.a >= 70, "from the skill its item asks")
-- Without that skill it counts from where the recipe turns yellow.
local late = plan({ items = { [3] = { item = 9001, price = 100, vendor = true } } })
for _, s in ipairs(late.steps) do if s.k == "c" and s.id == 3 then check(s.a >= 90, "never earlier than yellow when the game does not say: " .. s.a) break end end

-- The house buys some of the product when the sales a day are known.
local sold = plan({ resale = { [201] = { 500, 3 } } })
check(sold.steps[1].ah == 3 and sold.steps[1].ve == sold.steps[1].made - 3 and sold.steps[1].v == 3 * 500 + (sold.steps[1].made - 3) * 20, "three at the house's price, the others to a merchant")

-- Without them the house's price of today is said, not counted on.
local priced = plan({ ask = { [201] = 500 } })
check(priced.steps[1].v == priced.steps[1].made * 20 and priced.steps[1].all == priced.steps[1].made * 500 and priced.net == p.net, "today's auction price changes no sum")
check(has(table.concat(priced.steps[1].t, " "), "All'asta, ai prezzi di oggi, varrebbero") and has(table.concat(priced.notes, " "), "il percorso non ci conta"), "but the step and the notes say what it would be")
check(crafts(priced) == crafts(p), "nor the path")

-- A reagent made on the way: Beta's material from a known recipe.
local made = plan({ extra = { { id = 6, name = "Zeta", out = 102, yield = 1, r = { { 105, 1 } }, y = 1, g = 1 } }, known = { [1] = true, [5] = true, [6] = true } })
local beta
for _, s in ipairs(made.steps) do if s.k == "c" and s.id == 2 then beta = beta or s end end
check(beta and beta.m[1][7] == "craft" and beta.m[1][6] == 0 and beta.m[2][1] == 105 and beta.m[2][8] == 102 and beta.m[2][4] == beta.x * 2, "made when that is cheaper: its own materials follow it")
check(has(table.concat(beta.t, " "), "li fai con «Zeta»"), "and the step says with what")
local buy = {}
for _, e in ipairs(made.buy) do buy[e[1]] = e[2] end
check(buy[102] == nil and (buy[105] or 0) > 0, "the shopping list holds what is bought, not what is made")

-- A merchant's goods.
local vend = plan({ extra = { { id = 7, name = "Eta", out = 0, yield = 1, r = { { 106, 3 } }, y = 200, g = 240 } }, known = { [1] = true, [5] = true, [7] = true } }, { skill = 140, cap = 225 })
check(vend.steps[1] and vend.steps[1].n == "Eta" and vend.steps[1].m[1][7] == "vendor" and vend.steps[1].m[1][6] == vend.steps[1].x * 21, "bought from a merchant at the merchant's price")
check(vend.buy[1][5] == true, "and marked so in the list")

-- Recipes on a long cooldown are no way to level.
local cd = plan({ extra = { { id = 18560, name = "Mooncloth", out = 0, yield = 1, r = { { 103, 1 } }, y = 290, g = 300 } }, known = { [1] = true, [18560] = true } }, { skill = 250, cap = 300 })
check(#cd.steps == 0 and cd.to == 250 and has(cd.stop, "250"), "a recipe on a four-day cooldown is not a step")

-- The level a rank asks stops the path.
local young = plan(nil, { level = 5 })
check(young.to == 75 and has(young.stop, "livello 10") and has(young.stop, "75"), "the rank's level stops the path: " .. tostring(young.stop))
check(crafts(young) == "Alpha 1-40, Beta 40-75", "up to the cap: " .. crafts(young))

-- At the cap, the rank is the next thing to do.
local capped = plan(nil, { skill = 75 })
check(capped.steps[1].k == "r" and capped.steps[1].a == 75, "at the cap the rank comes first")

-- Before a trainer was opened, the path says to open one.
local fresh = plan({ trainer = {}, trainerRead = false })
check(has(table.concat(fresh.notes, " "), "Apri il tuo istruttore"), "the note asks for the trainer's window")
check(crafts(fresh) == "Alpha 1-69" or has(crafts(fresh), "Alpha 1-"), "and counts on what is known: " .. crafts(fresh))
check(fresh.unknown == 2, "the trainer's recipe is of unknown origin until then")

-- --------------------------------------------- the first opening
-- No price at all: the route to the end all the same, with the prices it
-- lacks; never "0 steps", never "it pays for itself".
do
	local q = plan({ books = {}, sell = {}, items = {}, known = { [1] = true }, trainer = { [2] = { 40, 500 }, [5] = { 90, 900 } } }, { cap = 75 })
	check(has(crafts(q), "Alpha 1-4") and has(crafts(q), "rank journeyman") and has(crafts(q), "Epsilon 90-140"), "ranks and recipes without a price: " .. crafts(q))
	check(#q.np == 3 and q.net == 0 + q.recipes, "the prices it lacks, once each: " .. #q.np)
	local rows = L.Rows(q, 1, 75)
	local text = L.Status(q, rows, 1, 75)
	check(has(text, "mancano i prezzi di") and not has(text, "si ripaga") and not has(text, " 0 passi"), "the status says what is missing: " .. text)
	local next_ = L.ToNextText(rows, 1)
	check(has(next_, "da 1 a 75") and has(next_, "manca"), "so does the road to the next rank: " .. tostring(next_))
	check(has(table.concat(L.HorizonLines(rows, 1), " "), "mancano i prezzi di") and not has(table.concat(L.HorizonLines(rows, 1), " "), "si ripaga"), "and the one to 300")
	check(L.RowCost(rows[1]) == nil, "no cost made up")
end
-- No recipe known of at all: the next rank, and why there is no stretch.
do
	local q = plan({ known = {}, trainer = {}, items = {}, trainerRead = false }, { skill = 62 })
	check(crafts(q) == "rank journeyman" and q.steps[1].fs == 50 and has(q.stop, "apri il tuo istruttore"), "the next rank is there: " .. crafts(q) .. " " .. tostring(q.stop))
	local text = L.Status(q, L.Rows(q, 62, 75), 62, 75)
	check(not has(text, "0 "), "and no 0 steps: " .. text)
	q = P.Plan({ slug = "testing", name = "Testing", skill = 20, cap = 75, level = 60, recipes = {}, closed = true }, world())
	text = L.Status(q, L.Rows(q, 20, 75), 20, 75)
	check(has(text, "Apri la professione una volta") and not has(text, "0 passi"), "a profession never opened: " .. text)
end
-- A price that comes with the addon, where this house has none.
do
	local Pack, scan = ns.Pack, AzerothCapitalDB.scan
	AzerothCapitalDB.scan = nil
	ns.Pack = { Price = function(item) if item == 2449 then return 77, 5, "2026-12-01" end end }
	local env = P.Env("alchemy")
	check(env.book(2449).price == 77 and env.packed == true, "the price that comes with the addon")
	ns.Pack, AzerothCapitalDB.scan = Pack, scan
	local notes = table.concat(P.Notes({ unknown = 0, missing = 0, unread = 0, fees = 0, cost = 0 }, setmetatable({ source = "none", packed = true }, { __index = env })), " ")
	check(has(notes, "quelli inclusi nell'addon"), "and the notes say so: " .. notes)
end

-- ------------------------------- an essence bought in the cheaper form
do
	local LESSER, GREATER = 16202, 16203
	local function rod(greater, have)
		local books = { [LESSER] = { levels = { { 15000, 40 } }, listed = 40, price = 15000 } }
		if greater then books[GREATER] = { levels = { { greater, 10 } }, listed = 10, price = greater } end
		return P.Plan({ slug = "testing", name = "Testing", skill = 1, cap = 75, target = 7, level = 60, recipes = { { id = 7, name = "Rod", out = 0, yield = 1, r = { { LESSER, 1 } }, y = 400, g = 500 } } },
			world({ books = books, known = { [7] = true }, have = have }))
	end
	-- Six Lesser at 1g 50s (9g), or two Greater at 3g 60s split (7g 20s).
	local p = rod(36000)
	local b = p.buy[1]
	check(#p.buy == 1 and b[1] == LESSER and b[2] == 6 and b[4] == 72000 and b[7] and b[7].i == GREATER and b[7].n == 2 and b[7].way == "split" and b[7].direct == 90000,
		"six Lesser bought as two Greater: " .. tostring(b and b[4]))
	check(p.steps[1].m and p.steps[1].m[1][6] == 72000 and p.cost == 72000, "the step's materials cost that: " .. tostring(p.steps[1].m and p.steps[1].m[1][6]) .. " " .. tostring(p.cost) .. " " .. crafts(p))
	-- The Greater at 5g: as they are.
	p = rod(50000)
	check(p.buy[1] and p.buy[1][4] == 90000 and p.buy[1][7] == nil, "the Greater dearer: six Lesser: " .. tostring(p.buy[1] and p.buy[1][4]) .. " " .. crafts(p))
	-- The Greater not in the scan: as they are.
	p = rod(nil)
	check(p.buy[1][4] == 90000 and p.buy[1][7] == nil, "no Greater on sale: six Lesser")
	-- Those held count converted: their gold is not in the cost (the
	-- app's path alike, leveling.rs). The line keeps what it lacks.
	p = rod(42000, { [GREATER] = 5 })
	check(p.cost == 0 and p.net == 0 and p.steps[1].c == 0 and p.steps[1].m[1][4] == 6, "two of the five split: nothing to pay: " .. tostring(p.cost))
	p = rod(42000, { [GREATER] = 1 })
	check(p.cost == 42000 and p.steps[1].m[1][6] == 42000, "one: the other three paid: " .. tostring(p.cost))
	p = rod(42000, { [GREATER] = 5, [LESSER] = 4 })
	check(p.cost == 0 and p.steps[1].m[1][3] == 4 and p.steps[1].m[1][4] == 2, "the Lesser held first: " .. tostring(p.cost))
end

-- ----------------------------------------------- from the game's tables
-- Alchemy as the game lists it: one recipe known, one the trainer
-- teaches, one nobody told us about; a scan for the prices.
local guid = UnitGUID("player")
AzerothCapitalAppData = nil
local db = AzerothCapitalDB
db.schematics[2330] = { name = "Minor Healing Potion", prof = "Alchemy", out = 118, min = 1, max = 1, r = { { 2447, 1 }, { 765, 1 }, { 3371, 1 } } }
db.unlearned = {
	[3170] = { name = "Weak Troll's Blood Potion", prof = "Alchemy", out = 3382, min = 1, max = 1, r = { { 2447, 1 }, { 2449, 2 }, { 3371, 1 } } },
	[2331] = { name = "Minor Mana Potion", prof = "Alchemy", out = 2455, min = 1, max = 1, r = { { 785, 1 }, { 765, 1 }, { 3371, 1 } } },
}
db.trainers = { alchemy = { at = mock.now, lines = { ["Weak Troll's Blood Potion"] = { s = 15, c = 100, i = 3382, t = mock.now } } } }
db.scan = { at = mock.now - 60, market = ns.Scan.Market(), listings = 10, items = {
	[2447] = { 40, 500, 5, 40, { 40, 500 } }, [765] = { 30, 500, 5, 30, { 30, 500 } }, [2449] = { 60, 500, 5, 60, { 60, 500 } }, [785] = { 80, 500, 5, 80, { 80, 500 } },
} }
db.merchants = { ["Supplier"] = { items = { { i = 3371, p = 20, n = 5 } } } }
local c = ns.Char()
c.recipes = { [2330] = true }
c.professions = { { name = "Alchemy", rank = 20, max = 75 } }
C_Item.GetItemCount = function() return 0 end
P.Listed()

local own, slug = L.Path("Alchemy")
check(own ~= nil and own.own == true and slug == "alchemy", "without the app, the addon's own path")
check(own.from == 20 and own.to >= 75 and own.source == "scan", "from the skill the game reported, as far as the recipes go: " .. tostring(own.to))
local names = {}
for _, s in ipairs(own.steps) do if s.k == "c" then names[#names + 1] = s.n end end
check(has(table.concat(names, ","), "Minor Healing Potion") and not has(table.concat(names, ","), "Minor Mana Potion"), "a recipe nobody said how to learn is not on it: " .. table.concat(names, ","))
check(own.unknown == 1, "and is counted in the notes")
local vial
for _, m in ipairs(own.steps[1].m) do if m[1] == 3371 then vial = m end end
check(vial and vial[7] == "vendor" and vial[6] == vial[4] * 4, "vials at the price of the merchant visited")
check(L.Path("Alchemy") == own, "the same path until something changes")
c.professions[1].rank = 30
local later = L.Path("Alchemy")
check(later ~= own and later.from == 30, "worked out again when the skill moves")
check(L.Path("Sartoria") == nil, "no path for a profession the game has not listed")

-- The game sends an item's facts a moment after they are first asked for:
-- a path worked out without them is worked out again a few seconds later.
-- (An item is asked for again a minute after the last time: Core.lua.)
mock.now = mock.now + 61
local info, asked = C_Item.GetItemInfo, {}
C_Item.GetItemInfo = function(id) if id == 118 then return nil end return info(id) end
C_Item.RequestLoadItemDataByID = function(id) asked[id] = true end
c.professions[1].rank = 31
local waiting = L.Path("Alchemy")
check(asked[118] == true, "the product's facts are asked of the game")
check(L.Path("Alchemy") == waiting, "not at once")
mock.now = mock.now + 6
C_Item.GetItemInfo = info
local settled = L.Path("Alchemy")
check(settled ~= waiting, "but a few seconds later, when they are there")
-- Facts that never come are not asked for ever.
local last
for _ = 1, 10 do
	mock.now = mock.now + 6
	last = L.Path("Alchemy")
end
mock.now = mock.now + 6
check(L.Path("Alchemy") == last, "and not for ever")
c.professions[1].rank = 30
later = L.Path("Alchemy")
check(has(P.Status(), "alchemy 3") and has(P.Status(), "thresholds of"), "the self-test line: " .. P.Status())

-- The terminal's Today, without the app: the path's line for the
-- profession, not just its skill.
local pathLines = ns.Terminal.PathLines(3)
check(#pathLines == 1 and has(pathLines[1][1], "Alchemy 30") and (has(pathLines[1][2], " to ") or has(pathLines[1][2], "fino a ")), "the terminal shows the own path: " .. tostring(pathLines[1] and pathLines[1][1]))
check(has(table.concat(pathLines[1][4], "\n"), "Apri la professione: la ricetta del percorso è segnata «per salire»"), "and its tooltip says where to go: " .. table.concat(pathLines[1][4], " / "))

-- The rows, the shopping and the status read it as they read the app's.
local rows = L.Rows(later, 30, 75)
check(#rows >= 1 and rows[1].kind == "c" and rows[1].from == 30, "the steps ahead")
local auction, vendor = L.Shopping(later, rows, 0)
check(#auction >= 1 and #vendor == 1 and vendor[1].i == 3371 and auction[1].max > 0, "materials for the auction house and for the merchant")
check(has(L.Status(later, rows, 30, 75), "Abilità 30 di 75."), "the status line: " .. L.Status(later, rows, 30, 75))

-- Its shopping reaches the Buy list over the auction house's search with
-- no app at all, at the house whose prices it was worked out at.
local Q = ns.Queue
local sentCount = L.SendToBuy(later, "alchemy", rows)
check(sentCount == #auction and c.levelBuy.own == true and c.levelBuy.market == ns.Scan.Market(), "the own path's shopping remembers its house")
mock.fire("AUCTION_HOUSE_SHOW")
local list = Q.BuyList()
check(#list == #auction and list[1].kind == "shop" and list[1].max > 0, "the Buy list has it without the app: " .. #list)
c.levelBuy.market = "eu/normal/horde"
check(#Q.BuyList() == 0, "but not at another house: its prices are not that house's")
L.ClearBuy()
check(#Q.BuyList() == 0, "and nothing once taken back")
mock.fire("AUCTION_HOUSE_CLOSED")

-- A profession whose window was never opened: its recipes from the game's
-- own schematics, what the trainers teach from the world catalogue.
do
	dofile("world_fixture.lua")
	AzerothCapitalWorldData.R = { ["first-aid"] = { 3276, 40, 100, 3277, 80, 250 } }
	AzerothCapitalWorldData.K = { ["first-aid"] = { 50, 0, 500 } }
	local T, W = C_TradeSkillUI, ns.World
	local schematic, info = T.GetRecipeSchematic, T.GetRecipeInfo
	local names = { [3275] = "Linen Bandage", [3276] = "Heavy Linen Bandage", [3277] = "Wool Bandage" }
	T.GetRecipeInfo = function(id) return names[id] and { recipeID = id, name = names[id], learned = id == 3275 } or nil end
	T.GetRecipeSchematic = function(id)
		if not names[id] then return nil end
		return { outputItemID = id == 3275 and 1251 or id == 3276 and 2581 or 3530, quantityMin = 1, quantityMax = 1,
			reagentSlotSchematics = { { quantityRequired = id == 3276 and 2 or 1, reagents = { { itemID = id == 3277 and 2592 or 2589 } } } } }
	end
	c.professions[2] = { name = "First Aid", rank = 20, max = 75 }
	db.scan.items[2589] = { 100, 500, 5, 100, { 100, 500 } }
	W.Reset()
	check(W.Ensure() ~= nil, "the catalogue is there")
	P.Listed()
	L.Path("First Aid") -- asks the client for the recipes
	local path = L.Path("First Aid")
	check(path and path.closed and path.own, "a path before the window was ever opened")
	local got = path and crafts(path) or ""
	check(has(got, "Linen Bandage 20-") and has(got, "Heavy Linen Bandage") and has(got, "rank journeyman"), "its recipes, what a trainer teaches, the rank: " .. got)
	local heavy, rank
	for _, s in ipairs(path and path.steps or {}) do
		if s.id == 3276 then heavy = heavy or s end
		if s.k == "r" then rank = rank or s end
	end
	check(heavy and heavy.l == "trainer" and heavy.ls == 40 and heavy.r == 100 and has(table.concat(heavy.t, " "), "dal catalogo del mondo"), "taught from skill 40, from the catalogue")
	check(rank and rank.fee == 500 and rank.fk and has(table.concat(rank.t, " "), "dal catalogo del mondo"), "the rank's price too: " .. tostring(rank and table.concat(rank.t, " / ")))
	check(has(table.concat(path.notes, " "), "Non so ancora quali ricette conosci"), "and it says it does not know what is known yet")
	local rows = L.Rows(path, 20, 75)
	check(rows[1].learn == nil and has(L.Status(path, rows, 20, 75), "Apri la professione una volta"), "nothing says to learn a recipe that may be known")
	check(ns.CraftQueue.PathStep("First Aid") == nil, "and nothing is crafted from it")
	T.GetRecipeSchematic, T.GetRecipeInfo = schematic, info
	c.professions[2], db.scan.items[2589] = nil, nil
	AzerothCapitalWorldData = nil
	W.Reset()
	P.Listed()
end

-- The app's path wins when there is one.
AzerothCapitalAppData = { generated = mock.now - 600, market = ns.Scan.Market(), prices = {}, deals = {}, chars = { [guid] = { shopping = {}, posts = {}, crafts = {},
	leveling = { alchemy = { name = "Alchemy", from = 1, to = 75, target = 300, stop = "", notes = {}, steps = {}, buy = {} } } } } }
check(L.Path("Alchemy").own == nil, "the app's path when the app sent one")
AzerothCapitalAppData = nil

-- An enchanter's recipes make no item: the game's list is kept all the same.
C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Enchanting", skillLevel = 5, maxSkillLevel = 75 } end
C_TradeSkillUI.GetAllRecipeIDs = function() return { 7418, 7421 } end
C_TradeSkillUI.GetRecipeInfo = function(id) return { recipeID = id, name = id == 7418 and "Enchant Bracer - Minor Health" or "Runed Copper Rod", learned = true } end
C_TradeSkillUI.GetRecipeSchematic = function(id)
	if id == 7418 then return { reagentSlotSchematics = { { quantityRequired = 1, reagents = { { itemID = 10940 } } } } } end
	return { outputItemID = 6218, quantityMin = 1, quantityMax = 1, reagentSlotSchematics = { { quantityRequired = 1, reagents = { { itemID = 6217 } } } } }
end
ns.CaptureRecipes()
check(db.effects and db.effects[7418] and db.effects[7418].r[1][1] == 10940 and db.schematics[7418] == nil, "an enchantment is kept with its reagents, apart from the recipes that make items")
check(db.schematics[7421] and db.schematics[7421].out == 6218 and db.effects[7421] == nil, "a rod is a recipe like any other")
local listed = {}
for _, r in ipairs(P.Recipes("enchanting")) do listed[r.id] = r end
check(listed[7418] and listed[7418].out == 0 and listed[7421] and listed[7421].out == 6218, "both are recipes of the path")
check(C.Craftable(7418) == 0, "its reagents are counted in the bags")

-- The path's stretches, crafts, purchases and sums: the cases shared with
-- the app (fixtures/parity.lua `path`; leveling.rs `plan`).
local function shared(c)
	local env = { at = 1000, source = "scan" }
	function env.known() return true end
	function env.book(item)
		local b = c.items[item]
		if not (b and (b.vendor or b.price)) then return nil end
		return { levels = b.levels, listed = b.listed, price = b.price, vendor = b.vendor, usual = b.usual }
	end
	function env.vendorSell(item) return c.items[item] and c.items[item].sells end
	function env.resale(item)
		local b = c.items[item]
		if not (b and b.sold) then return nil end
		return math.floor(b.price * 0.95), math.max(1, math.floor(b.sold * 0.7))
	end
	function env.have(item) return c.items[item] and c.items[item].have or 0 end
	function env.name(item) return "Item " .. item end
	function env.trainerRead() return true end
	function env.faction() return "alliance" end
	local list = {}
	for i, r in ipairs(c.recipes) do list[i] = { id = r.id, name = "Recipe " .. r.id, out = r.out or 0, yield = r.yield or 1, r = r.r, y = r.y, g = r.g } end
	return P.Plan({ slug = "testing", name = "Testing", skill = c.skill, cap = 300, level = 60, recipes = list }, env)
end
dofile("../../fixtures/parity.lua")
for i, c in ipairs(Parity.path) do
	local p, steps, buys = shared(c), {}, {}
	for _, s in ipairs(p.steps) do if s.k == "c" then steps[#steps + 1] = table.concat({ s.id, s.a, s.b, s.x, s.c, s.v }, " ") end end
	for _, b in ipairs(p.buy) do buys[#buys + 1] = table.concat({ b[1], b[2], b[3], b[4] }, " ") end
	check(table.concat(steps, ", ") == table.concat(c.steps, ", "), "shared path " .. i .. ": " .. table.concat(steps, ", "))
	check(table.concat(buys, ", ") == table.concat(c.buy, ", "), "shared path " .. i .. " buys: " .. table.concat(buys, ", "))
	check(p.to == c.to and p.cost == c.cost and p.back == c.back, string.format("shared path %d: to %d, %d, %d back", i, p.to, p.cost, p.back))
end
check(#Parity.path >= 16, "shared paths")
check(ns.Anomaly.RESET_RATIO == Parity.dearest.ratio, "three times the usual price")
for _, c in ipairs(Parity.dearest) do check(ns.Anomaly.Dearest(c.usual) == c.most, "the most to pay at a usual price of " .. c.usual .. ": " .. tostring(ns.Anomaly.Dearest(c.usual))) end
check(ns.Anomaly.Dearest(nil) == nil and ns.Anomaly.Dearest(0) == nil, "no usual price, no most")

-- One unit asked 100 g beside a few at the usual price: the path costs what
-- it does without it, says how many are missing and their usual price, and
-- its list never pays over it.
do
	local env = { book = function() return { levels = { { 100, 20 }, { 1000000, 1 } }, listed = 21, price = 100, usual = 102 } end }
	check(P.ShortText(101, 98, env):find("98 solo a più di tre volte il prezzo solito di", 1, true), "only at a dear price: " .. P.ShortText(101, 98, env))
	env.book = function() return { levels = { { 100, 20 } }, listed = 20, price = 100, usual = 102 } end
	check(P.ShortText(101, 98, env):find("98 non in vendita ora, di solito a", 1, true), "not on sale, and what it usually costs: " .. P.ShortText(101, 98, env))
	env.book = function() return { levels = { { 100, 20 } }, listed = 20, price = 100 } end
	check(P.ShortText(101, 98, env) == "98 non in vendita ora", "without a usual price: " .. P.ShortText(101, 98, env))
	local scan, usual = db.scan, ns.Usual
	db.scan = { at = mock.now, market = ns.Scan.Market(), listings = 2, items = { [990011] = { 100, 21, 2, 100, { 100, 20, 1000000, 1 } }, [990012] = { 1000000, 1, 1, 1000000, { 1000000, 1 } } } }
	ns.Usual = function(id) if id == 990011 or id == 990012 then return 102, "scans" end return usual(id) end
	ns.Touch()
	check(P.Env("alchemy").book(990011).usual == 102, "the path knows the usual price")
	check(ns.Leveling.Ceiling(100, 990011) == 111 and ns.Leveling.Ceiling(1000000, 990011) == 306, "a tenth over its price, never over three times the usual one: " .. ns.Leveling.Ceiling(1000000, 990011))
	db.scan, ns.Usual = scan, usual
	ns.Touch()
end

-- What the path's products bring is the one valuation's (Guard.lua
-- G.Outlet): the house's cut and the deposits expected to be lost taken
-- off, against what a merchant pays.
do
	local G, scan, history = ns.Guard, db.scan, db.history
	local items = { [990001] = { 1000, 1500, 3 }, [990002] = { 1000, 6000, 30 }, [990003] = { 1000, 1500, nil } }
	db.scan = { at = mock.now, market = ns.Scan.Market(), listings = 40, items = {} }
	for id, e in pairs(items) do
		mock.itemInfo[id] = { "Boots " .. id, 1, 30, 0, 1, e[1], 4, 2, 0 }
		mock.cachedItems[id] = true
		db.scan.items[id] = { e[2], 40, 40, e[2], { e[2], 40 } }
	end
	local soldOf = ns.History.Sold
	ns.History.Sold = function(id, m) if items[id] then return items[id][3], 48, items[id][3] and "scans" or nil end return soldOf(id, m) end
	ns.Touch()
	local env = P.Env("tailoring")
	local slow, brisk = G.Outlet(990001), G.Outlet(990002)
	check(slow and slow.outlet == "merchant" and slow.sold == 3 and brisk and brisk.outlet == "auction", "a slow one pays more at a merchant, a brisk one at auction: " .. tostring(slow and slow.auction) .. " " .. tostring(brisk and brisk.auction))
	check(env.resale(990001) == nil, "not sent to the auction house to lose its deposits there: " .. tostring(env.resale(990001)))
	local net, takes = env.resale(990002)
	check(net == brisk.auction and takes == 21, "what it nets, deposits lost taken off: " .. tostring(net) .. " " .. tostring(takes))
	check(env.ask(990001) == nil and env.ask(990003) == 1425, "«only the app knows how many sell» only where nothing says it: " .. tostring(env.ask(990001)) .. " " .. tostring(env.ask(990003)))
	ns.History.Sold, db.scan, db.history = soldOf, scan, history
	ns.Touch()
end

-- What the game client says of where a recipe not learned yet comes from:
-- kept as it says it, colours, icons and line breaks aside, read once.
do
	local T = C_TradeSkillUI
	local saved, ids, info = AzerothCapitalDB.sources, T.GetAllRecipeIDs, T.GetRecipeInfo
	AzerothCapitalDB.sources = nil
	T.GetAllRecipeIDs = function() return { 2330, 9999 } end
	T.GetRecipeInfo = function(id) return { recipeID = id, name = "R" .. id, learned = id ~= 9999 } end
	local asked = 0
	T.GetRecipeSourceText = function(id)
		asked = asked + 1
		if id == 9999 then return "|cffffd200Venditore:|r Mallory|n|cffffd200Zona:|r Elwynn |TInterface\\Icons\\coin:0|t" end
		return nil
	end
	check(P.ReadSources() == 1 and AzerothCapitalDB.sources[9999] == "Venditore: Mallory; Zona: Elwynn", "the client's text, plain: " .. tostring(AzerothCapitalDB.sources and AzerothCapitalDB.sources[9999]))
	check(asked == 1, "only the recipe not learned is asked: " .. asked)
	check(P.ReadSources() == 0 and asked == 1, "read once")
	check(L.SourceText(9999) == "Venditore: Mallory; Zona: Elwynn" and L.SourceText(2330) == nil, "the path reads it back")
	check(P.SourceText("|cffff0000|r") == nil and P.SourceText(nil) == nil, "nothing said, nothing kept")
	T.GetRecipeSourceText, T.GetAllRecipeIDs, T.GetRecipeInfo = nil, ids, info
	AzerothCapitalDB.sources = saved
end

-- What the character already has of a product (held, or on sale at the
-- house) is what the house takes first: the path does not count selling
-- it again. A merchant's price stays one when the goods are in the bags.
do
	local A, have = ns.Auctions, P.Have
	P.Have = function() return function(id) return id == 990021 and 4 or 0 end end
	local onSale = A.OnSale
	A.OnSale = function() return { [990021] = 3 } end
	ns.Touch()
	local env = P.Env("alchemy")
	check(env.mine(990021) == 7 and env.have(990021) == 4 and env.mine(990022) == 0, "held and on sale: " .. tostring(env.mine(990021)))
	P.Have, A.OnSale = have, onSale
	local merchants = db.merchants
	db.merchants = { [77] = { name = "Supplier", at = mock.now, faction = "Alliance", items = { { i = 990023, p = 40, n = 4 } } } }
	ns.Touch()
	check(P.MerchantPrice(990023) == 10 and L.FromMerchant(990023) == true, "a merchant's good: " .. tostring(P.MerchantPrice(990023)))
	check(P.MerchantPrice(990024) == nil and L.FromMerchant(990024) == false, "and one no merchant sells")
	db.merchants = merchants
	ns.Touch()
end

-- With no merchant visited, the world catalogue says who sells a good and
-- the item that teaches a recipe.
do
	local W, merchants = ns.World, db.merchants
	db.merchants = {}
	local kept = { W.Loaded, W.Merchants }
	W.Loaded = function() return true end
	W.Merchants = function(id)
		if id ~= 990031 then return {} end
		return { { npc = 5, name = "Far Trader", cost = 900, stack = 1, unit = 900, holds = true, place = { map = 1429, x = 1, y = 1, z = "Elwynn Forest", f = "Alliance" } } }
	end
	ns.Touch()
	local m = L.MerchantOf(990031)
	check(m and m.name == "Far Trader" and m.price == 900 and m.zone == "Elwynn Forest", "the catalogue's merchant: " .. tostring(m and m.text))
	check(L.MerchantOf(990032) == nil, "none known, none said")
	W.Loaded, W.Merchants = kept[1], kept[2]
	db.merchants = merchants
	ns.Touch()
end

-- Gold tied up in goods to sell is not gold back: a product's price at the
-- auction house counts for three quarters when the recipes are chosen.
do
	local two = {
		{ id = 6, name = "Boots", out = 204, yield = 1, r = { { 107, 1 } }, y = 90, g = 130 },
		{ id = 7, name = "Socks", out = 0, yield = 1, r = { { 108, 1 } }, y = 90, g = 130 },
	}
	local function choice(back)
		return plan({ known = { [6] = true, [7] = true }, trainer = {}, items = {}, books = { [107] = { price = 100 }, [108] = { price = 12 } }, sell = {}, resale = { [204] = { back, 1000 } } }, { recipes = two, cap = 75 })
	end
	check(choice(102).steps[1].n == "Socks", "ten times the gold out, back if they sell: the cheap ones instead: " .. crafts(choice(102)))
	local p2 = choice(200)
	check(p2.steps[1].n == "Boots" and p2.back >= p2.steps[1].ah * 200, "goods that bring well more than they cost are made, and counted at their price: " .. crafts(p2) .. " " .. tostring(p2.back))
end

-- Two recipes of one profession with one name: the game's files keep copies
-- from another version of the game, which make another item and turn yellow
-- later. What is found by the name (a trainer's line, a pattern) teaches the
-- first: taken for the copy's too, the path waited at a trainer who had
-- nothing left to teach.
do
	local VEST, COPY = 12048, 439086
	local saved = { db.schematics, db.unlearned, db.trainers, db.merchants, db.scan, c.recipes, c.professions }
	db.schematics = { [VEST] = { name = "Black Mageweave Vest", prof = "Tailoring", out = 9998, min = 1, max = 1, r = { { 4339, 2 }, { 8343, 3 } } } }
	db.unlearned = { [COPY] = { name = "Black Mageweave Vest", prof = "Tailoring", out = 217246, min = 1, max = 1, r = { { 4339, 2 } } } }
	db.trainers = { tailoring = { at = mock.now, lines = { ["Black Mageweave Vest"] = { s = 205, c = 5000, i = 9998, t = mock.now } } } }
	mock.itemInfo[990041] = { "Pattern: Black Mageweave Vest", 1, 41, 0, 1, 1000, 9, 2, 0 }
	mock.cachedItems[990041] = true
	db.merchants = { [78] = { name = "Supplier", at = mock.now, b = ns.ClientBuild(), items = { { i = 990041, p = 900, n = 1 }, { i = 8343, p = 20, n = 1 } } } }
	db.scan = { at = mock.now - 60, market = ns.Scan.Market(), listings = 10, items = { [4339] = { 100, 5000, 50, 100, { 100, 5000 } } } }
	c.recipes, c.professions = { [VEST] = true }, { { name = "Tailoring", rank = 222, max = 300 } }
	P.Listed()
	ns.Touch()
	local by = {}
	for _, r in ipairs(P.Recipes("tailoring")) do by[r.id] = r end
	check(by[VEST] and not by[VEST].copy and by[COPY] and by[COPY].copy, "of two with one name, the later one is the copy")
	local env = P.Env("tailoring")
	check(env.trainer(by[VEST]) == 205 and env.trainer(by[COPY]) == nil, "the trainer's line teaches the first alone: " .. tostring(env.trainer(by[COPY])))
	check(env.recipeItem(by[VEST]) and env.recipeItem(by[VEST]).item == 990041 and env.recipeItem(by[COPY]) == nil, "and so does the pattern")
	local q = L.Path("Tailoring")
	local steps = {}
	for _, s in ipairs(q and q.steps or {}) do steps[#steps + 1] = s.id end
	check(q and q.own and not has(table.concat(steps, ","), tostring(COPY)), "a path never counts on the copy: " .. table.concat(steps, ","))
	db.schematics, db.unlearned, db.trainers, db.merchants, db.scan, c.recipes, c.professions = saved[1], saved[2], saved[3], saved[4], saved[5], saved[6], saved[7]
	P.Listed()
	ns.Touch()
end

io.write(string.format("planner: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
