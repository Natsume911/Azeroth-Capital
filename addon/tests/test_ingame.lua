-- Tests of what the game's own windows showed wrong: the text of the
-- profession window never over the recipe's reagents; the app's sentences
-- left out when they are in another language than the one chosen in game; a
-- sale whose price nobody told never read as zero; Today's title never cut
-- where a line under it can take the rest; a stretch of a path the gold
-- cannot start said to be so. Against the simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_ingame.lua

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
local function eq(a, b, msg) check(a == b, msg .. " (" .. tostring(a) .. " / " .. tostring(b) .. ")") end
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end
local function plain(s) return (tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

AzerothCapitalAppData = nil
local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.db.settings.autoScan = false
C_Item.GetItemCount = function() return 0 end
local K, L, H, T, A = ns.NativeCraft, ns.Leveling, ns.Home, ns.Terminal, ns.Auctions
local c = ns.Char()

-- ------------------------------------- the pane, under the reagents only
do
	-- A pane 530 wide from 100 up, a letter 6 wide, a line 12 high.
	local form, button, line = mock.widget(), mock.widget(), mock.widget()
	local most, points = 0, {}
	form.GetWidth, form.GetBottom = function() return 530 end, function() return 100 end
	button.GetWidth = function() return 150 end
	button.shown = true
	line.ClearAllPoints = function() points = {} end
	line.SetPoint = function(_, ...) points[#points + 1] = { ... } end
	line.SetWidth = function(self, w) self.wide = w end
	line.SetMaxLines = function(_, n) most = n end
	line.GetStringHeight = function(self)
		local rows = 0
		for l in (self:GetText() .. "\n"):gmatch("(.-)\n") do rows = rows + math.max(1, math.ceil(#plain(l) * 6 / self.wide)) end
		return 12 * (most > 0 and math.min(most, rows) or rows)
	end
	local function reagents(low)
		form.Reagents = mock.widget()
		form.Reagents.shown = true
		form.Reagents.GetBottom = function() return low end
	end
	local function top() return points[1][5] + line:GetStringHeight() end
	local facts, step, long = "Cost 59c · fetches 86c · +27c a craft", "Next: 42 × Minor Mana Potion, 62 to 90", string.rep("what else the path weighed ", 9)
	local text = table.concat({ facts, step, long, long }, "\n")
	reagents(400)
	eq(K.Fit(form, line, button, text), text, "with the room it needs, all of it")
	check(points[2][2] == button and points[1][5] == K.PANE.foot, "beside the button")
	reagents(275)
	eq(K.Fit(form, line, button, text), text, "taller than the button leaves: all of it still")
	check(points[1][5] == K.PANE.above and points[2][2] == form and line.wide == 530 - 44, "above the button, as wide as the pane")
	check(top() <= 175 - K.PANE.gap, "and under the reagents: " .. top())
	reagents(245)
	eq(K.Fit(form, line, button, text), table.concat({ facts, step, long }, "\n"), "less room: the last sentences go first")
	check(top() <= 145 - K.PANE.gap, "under the reagents: " .. top())
	reagents(190)
	eq(K.Fit(form, line, button, long .. "\n" .. facts), long, "the first alone when no more fits")
	check(most >= 1 and top() <= 90 - K.PANE.gap + 12, "cut to the lines there are: " .. most)
	-- Optional reagents lie lower, and the text stays under them too.
	reagents(400)
	form.OptionalReagents = mock.widget()
	form.OptionalReagents.shown = true
	form.OptionalReagents.GetBottom = function() return 245 end
	eq(K.Fit(form, line, button, text), table.concat({ facts, step, long }, "\n"), "under the optional reagents")
	eq(most, 0, "nothing is cut to a number of lines any more")
	form.OptionalReagents.shown = false
	eq(K.Fit(form, line, button, text), text, "hidden, they take no room")
	-- Without the button, down to the pane's foot.
	button.shown = false
	reagents(250)
	eq(K.Fit(form, line, button, text), text, "with no button the room is wider")
	check(points[1][5] == K.PANE.foot and top() <= 150 - K.PANE.gap, "from the foot, under the reagents: " .. top())
	-- A client that does not say where things are: as it always was.
	form.Reagents, form.OptionalReagents = nil, nil
	button.shown = true
	eq(K.Fit(form, line, button, text), text, "no measures: the text whole, beside the button")
	check(points[2][2] == button, "beside the button")
end

-- --------------------------- the app's sentences, in the language in game
local function feed(lang, said, stop)
	AzerothCapitalAppData = { version = 3, generated = mock.now - 600, basis = mock.now - 600, market = ns.Scan.Market(), lang = lang, said = said,
		prices = { [2447] = { 95, 100, 2500 }, [765] = { 50, 60, 3000 }, [118] = { 900, 950, 400 }, [3371] = { 20, 20, 900 } },
		shopping = {}, deals = {}, carry = {}, posts = {}, crafts = {}, routes = {}, notices = {},
		leveling = { alchemy = { name = "Alchemy", from = 60, to = 150, target = 300, crafts = 22, cost = 2200, recipes = 0, back = 400, net = 1800, at = mock.now, stop = stop or "", notes = { "Una nota dell'app." }, buy = {},
			steps = {
				{ k = "c", id = 2330, n = "Minor Healing Potion", a = 60, b = 75, y = 55, g = 95, x = 22, c = 2200, r = 0, v = 400, l = "known", ls = 0, li = 0, p = 118, m = { { 2447, 22, 100, 0, 0, 0 } }, t = { "Da 60 a 75: circa 22 creazioni (15 punti).", "Alternative considerate: nessun'altra." } },
				{ k = "r", rank = "journeyman", n = "Lavorante", a = 75, b = 150, lv = 10, fs = 50, how = "trainer", basis = "guides", places = {}, t = { "Lavorante (fino a 150): dal livello 10, da abilità 50." } },
			} } } }
	ns.Touch()
	return L.Path("Alchemy")
end
do
	c.professions = { { name = "Alchemy", rank = 62, max = 75 } }
	ns.SetLanguage("en")
	local path = feed("it", nil, "Il percorso si ferma a 150: manca il livello.")
	check(path and #path.steps == 2, "the app's path is still the one used")
	local rows = L.Rows(path, 62, 75)
	local said = {}
	for _, r in ipairs(rows) do for _, l in ipairs(L.Explain(r, 62, "alchemy", path)) do said[#said + 1] = l end end
	local all = table.concat(said, "\n") .. "\n" .. L.Status(path, rows, 62, 75, "alchemy") .. "\n" .. table.concat(path.notes, "\n")
	check(has(all, "60 to 75") and has(all, "22"), "its figures, in the addon's words: " .. all)
	for _, word in ipairs({ "Da 60", "creazioni", "Alternative considerate", "Lavorante", "percorso", "nota", "abilità" }) do check(not has(all, word), "no Italian in an English addon: " .. word .. " in " .. all) end
	eq(path.steps[2].n, "Journeyman", "the rank by its name in the language spoken")
	check(has(path.stop, "150"), "where it stops, in the addon's words: " .. tostring(path.stop))
	eq(L.AltLines(path.steps[1]), nil, "the alternatives the app weighed, in Italian: left out")
	eq(AzerothCapitalAppData.leveling.alchemy.steps[2].n, "Lavorante", "the app's own data stays as it came")
	eq(L.Path("Alchemy"), path, "worked out once")
	-- The app that knows the language chosen in game writes in it.
	path = feed("it", "en")
	eq(path.steps[1].t[1], "Da 60 a 75: circa 22 creazioni (15 punti).", "sentences said to be in the language spoken are the app's")
	-- The language of both: the app's, untouched.
	ns.SetLanguage("it")
	path = feed("it")
	check(path.steps[2].n == "Lavorante" and L.AltLines(path.steps[1])[1] == "Alternative considerate: nessun'altra.", "in the app's language, the app's sentences")
	eq(#path.notes, 1, "and its notes")
end

-- -------------------------------------- a sale whose price is not known
do
	ns.SetLanguage("en")
	c.posts, c.ends, c.mailSales, c.auctions = nil, nil, nil, nil
	c.seen = type(c.seen) == "table" and c.seen or {}
	c.seen.mail = 0
	local function card() ns.Touch() return T.StatCards()[4] end
	A.RecordEnd(501, 1728, 1, "s", "l")
	A.RecordEnd(502, 1728, 1, "s", "l")
	local w = A.Waiting()
	check(w.n == 2 and w.gold == 0 and w.unpriced == 2, "two sold, no price known")
	check(plain(card().figure) == "—" and has(card().sub, "2 sold"), "a dash, never zero: " .. plain(card().figure))
	-- One of them is in the list of your auctions, with its price.
	c.auctions = { { i = 1728, n = 1, a = 501, p = 10000, s = 1 } }
	w = A.Waiting()
	check(w.gold == 9500 and w.unpriced == 1, "the price it was listed at, after the cut: " .. w.gold)
	check(has(plain(card().figure), "at least ") and has(plain(card().figure), plain(ns.Money(9500))), "one known: at least that: " .. plain(card().figure))
	c.auctions[2] = { i = 1728, n = 1, a = 502, p = 20000, s = 1, h = "neutral" }
	w = A.Waiting()
	check(w.gold == 9500 + 17000 and w.unpriced == 0, "each house's own cut: " .. w.gold)
	eq(plain(card().figure), plain(ns.Money(26500)), "all known: the sum")
	c.ends, c.auctions = nil, nil
end

-- ---------------------------------------------------- Today's title whole
do
	AzerothCapitalAppData = nil
	ns.Touch()
	T.ShowTab("today")
	local p = T.panes.today
	p.guideTitle.GetWidth = function() return 300 end
	p.guideTitle.GetStringWidth = function(self) return #plain(self:GetText()) * 7 end
	T.FillHero(p, { source = "guide", title = "2 of your auctions have sold; 1 cancelled auction: collect at the mailbox", detail = "Then post again", button = { kind = "none" } })
	eq(plain(p.guideTitle:GetText()), "2 of your auctions have sold; 1 cancelled auction", "the title up to the colon")
	eq(plain(p.guideLines[1]:GetText()), "Collect at the mailbox · Then post again", "the rest on the line under it")
	T.FillHero(p, { source = "guide", title = "Sold: collect it", button = { kind = "none" } })
	eq(plain(p.guideTitle:GetText()), "Sold: collect it", "one that fits stays whole")
	T.FillHero(p, { source = "guide", title = "Post 6× Enchanted Thorium: first take it · it is in the bank", button = { kind = "none" } })
	eq(plain(p.guideTitle:GetText()), "Post 6× Enchanted Thorium: first take it", "the point first, as before")
	p.guideTitle.GetWidth, p.guideTitle.GetStringWidth = nil, nil
end

-- ------------------------------- a stretch of a path the gold cannot start
do
	ns.SetLanguage("en")
	feed("en")
	c.recipes = { [2330] = true }
	c.professions = { { name = "Alchemy", rank = 62, max = 75 } }
	ns.db.schematics = { [2330] = { out = 118, name = "Minor Healing Potion", prof = "Alchemy", min = 1, max = 1, r = { { 2447, 1 }, { 765, 1 } } } }
	local function row()
		ns.Touch()
		if ns.Moved then ns.Moved() end
		for _, o in ipairs(H.Opportunities(20)) do if o.kind == "path" then return o end end
	end
	mock.player.money = 0
	local o = row()
	check(o and has(o.why, " short to start") and o.later and o.later > 0, "no gold and nothing in the bags: what is missing: " .. tostring(o and o.why))
	check(o and H.Action(o) == nil, "and no button for what cannot be done yet")
	check(o and not has(o.what .. " " .. tostring(o.where), "300"), "to level, not to 300: " .. tostring(o and o.where))
	mock.player.money = 1000000
	o = row()
	check(o and not has(o.why, "short to start") and not o.later, "with the gold: as before: " .. tostring(o and o.why))
end

io.write(string.format("in-game defects tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
