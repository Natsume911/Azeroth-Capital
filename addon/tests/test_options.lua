-- Tests of the options page and the commands a player has to remember
-- (Options.lua, Commands.lua): settings saved by an earlier version read
-- the same and are left as they were, the nine choices of the first page
-- and what each writes (Sounds silencing every sound the addon makes, and
-- putting each back), the language's three choices, the page fitting the
-- game's options canvas without a line running into the next, the short
-- help's exact lines, the full help's headings, and every older command
-- still answering. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_options.lua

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
local function chars(s) return select(2, tostring(s):gsub("[^\128-\191]", "")) end
-- What the chat got since the last call, without the addon's name.
local function chat()
	local out = {}
	for _, l in ipairs(mock.printed) do out[#out + 1] = (l:gsub("^|cffd9b866Azeroth Capital|r: ", "")) end
	mock.printed = {}
	return out
end

-- ------------------------------------------- settings an earlier version saved
-- A player who set many switches away from their defaults, in English,
-- with the addon's own panels on (native = 1, panels = true): the panels
-- were retired in 0.15.0, so their three settings go at load and the
-- login says so once; every other setting stays as it was.
local OLD = {
	native = 1, tooltip = false, autoScan = false, guard = false, alertSound = false,
	flipSound = true, flipAlerts = false, enchSound = true, enchAlert = false, enchOpen = false,
	autoMail = false, mapPins = false, autoNodes = true, farmLine = false, versionCheck = false,
	rivals = false, panels = true, auctionatorBuy = true, minimap = false, craftPanel = true,
	lang = "en", levelSure = 0.99, terminalScale = 1.2, ruleset = "pvp",
}
local saved = {}
for k, v in pairs(OLD) do saved[k] = v end
AzerothCapitalDB = { schema = 2, characters = {}, schematics = {}, points = {}, settings = saved }

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
local O, s = ns.Options, AzerothCapitalDB.settings
check(#ns.MissingFiles() == 0 and O ~= nil and AzerothCapitalOptions ~= nil, "the files load and the page is built at login")
local retired = 0
for _, l in ipairs(chat()) do if l:find("are retired", 1, true) then retired = retired + 1 end end
check(retired == 1, "the panels were on: the login says once that they are retired")

local RETIRED = { panels = true, native = true, craftPanel = true }
local function unchanged(why)
	local diff = {}
	for k, v in pairs(OLD) do
		if RETIRED[k] then
			if s[k] ~= nil then diff[#diff + 1] = k .. "=" .. tostring(s[k]) end
		elseif s[k] ~= v then
			diff[#diff + 1] = k .. "=" .. tostring(s[k])
		end
	end
	check(#diff == 0, why .. ": " .. joined(diff))
end
unchanged("every setting saved before reads back as it was, the retired panels' gone")
check(ns.Language() == "en", "the language chosen before")
-- Each switch reads the old setting the way its feature does.
local expect = {
	tooltip = false, autoscan = false, guard = false, sound = false, vendorSound = true, vendorAlerts = false,
	enchSound = true, enchAlert = false, enchOpen = false, autoMail = false, autoBank = true, pins = false,
	nodes = true, farmLine = false, versionCheck = false, rivals = false, auctionatorBuy = true,
	minimap = false, newsLine = true, errands = true, sounds = true, mapPoints = true,
}
for key, want in pairs(expect) do
	check(O.State(key) == want, key .. " reads the saved setting: " .. tostring(O.State(key)))
end
check(O.SureText() == "99 times in 100" and O.Scale() == 1.2, "the path's shopping and the terminal's size too")
-- Opening the page, each of its three, and refreshing it write nothing.
check(O.Open() == "window" and AzerothCapitalOptions:IsShown(), "the page opens as a window of its own")
O.ShowPage("game")
O.ShowPage("advanced")
O.ShowPage("main")
O.Refresh()
unchanged("opening the page writes nothing")
check(s.newsLine == nil and s.restore == nil, "no new key written by reading")

-- ------------------------------------------------------- the page itself
do
	local olds = { "auctionatorBuy", "autoMail", "autoBank", "autoscan", "tooltip", "guard", "sound", "rivals", "minimap",
		"pins", "nodes", "farmLine", "vendorAlerts", "vendorSound", "versionCheck", "enchOpen", "enchAlert", "enchSound" }
	local onPage = {}
	for _, k in ipairs(O.MAIN) do onPage[k] = "main" end
	for _, k in ipairs(O.ADVANCED) do onPage[k] = "advanced" end
	for _, list in ipairs({ O.WINDOWS, O.OTHERS }) do for _, k in ipairs(list) do onPage[k] = "game" end end
	for _, k in ipairs(O.WIDE) do onPage[k] = "wide" end
	local missing = {}
	for _, k in ipairs(olds) do if not onPage[k] then missing[#missing + 1] = k end end
	check(#missing == 0, "every switch of before is still on the page: " .. joined(missing))
	check(onPage.panels == nil and O.rows.panels == nil, "but not the retired panels' switch")
	check(#O.MAIN == 10 and O.MAIN[1] == "tooltip" and O.MAIN[10] == "lang", "ten rows on the first page, the language last")
	local mainOnly = { tooltip = true, autoscan = true, guard = true, errands = true, sounds = true, enchOpen = true, mapPoints = true, classic = true, newsLine = true, lang = true }
	for _, k in ipairs(O.MAIN) do check(mainOnly[k], k .. " is one of the ten") end
	for _, it in ipairs(O.ITEMS) do check(onPage[it.key] ~= nil, it.key .. " has a row") end
	-- The second page: a switch for each of the game's windows the addon
	-- works in, the bar, the list, the other addons.
	check(#O.WINDOWS == #ns.Windows.SWITCHES, "a switch for each window: " .. joined(O.WINDOWS))
	for i, station in ipairs(ns.Windows.SWITCHES) do check(O.WINDOWS[i] == "window:" .. station, "in their order: " .. station) end
	check(joined(O.WIDE) == "hud / basket" and joined(O.OTHERS) == "auctionatorBuy / auctionatorLists / ownNodes / tomtom", "then the bar, the list, the others")
	-- The renamed guard, and the main switches' names in both languages.
	ns.SetLanguage("it")
	check(O.Said("guard") == "Prezzo giusto quando vendi: spento" and O.Said("tooltip") == "Cosa fare nei tooltip: spento", "the guard's new name: " .. O.Said("guard"))
	ns.SetLanguage("en")
	check(O.Said("guard") == "Price check when you sell: off" and O.Said("errands") == "Errands by themselves (mail and bank): on", "in English: " .. O.Said("guard"))
	-- One short line each: at most 70 characters across the page, 44 in two
	-- columns, where a name has at most 38; both languages.
	local long = {}
	local function measure(key, it, most, mostLabel)
		for lang = 1, 2 do
			if chars(it.line[lang]) > most then long[#long + 1] = key .. " line " .. lang .. " " .. chars(it.line[lang]) end
			if mostLabel and chars(it.label[lang]) > mostLabel then long[#long + 1] = key .. " label " .. lang end
			check(chars(it.help[lang]) > chars(it.line[lang]), key .. ": the hover says more than the line")
		end
	end
	for _, it in ipairs(O.ITEMS) do
		local across = onPage[it.key] == "main" or onPage[it.key] == "wide"
		measure(it.key, it, across and 70 or 44, across and 40 or 38)
	end
	check(#long == 0, "every line fits its row: " .. joined(long))
	-- The session card's switch says what the card says (Recap.lua R.Text):
	-- your gold today and the advice you followed, never a "best move".
	local recap
	for _, it in ipairs(O.ITEMS) do if it.key == "recap" then recap = it end end
	-- (German, French and Spanish: their catalogues as the game loads them.)
	local function catalogue(code)
		local entries = {}
		loadfile("../AzerothCapital/Locales/" .. code .. ".lua")("AzerothCapital", { LocaleWanted = function() return true end, AddCatalogue = function(_, t) entries = t end })
		return entries
	end
	for _, case in ipairs({ { "it", "consiglio seguito", "mossa" }, { "en", "advice you followed", "best move" }, { "de", "befolgte", "Zug" }, { "fr", "conseil suivi", "coup" }, { "es", "consejo seguido", "jugada" } }) do
		local line, help
		if case[1] == "it" or case[1] == "en" then
			ns.SetLanguage(case[1])
			line, help = ns.T(recap.line[1], recap.line[2]), ns.T(recap.help[1], recap.help[2])
		else
			local t = catalogue(case[1])
			line, help = t[recap.line[2]], t[recap.help[2]]
		end
		check(has(line, case[2]) and has(help, case[2]) and not has(line, case[3]) and not has(help, case[3]), "the session card's switch in its words (" .. case[1] .. "): " .. tostring(line) .. " / " .. tostring(help))
	end
	ns.SetLanguage("it")
end

-- The layout: rows one under the other at their measured height, the
-- footer under both pages, within the game's options canvas (~620×600).
local function fits(why)
	local L = O.Layout()
	check(L.height <= 600, why .. ": the page fits the game's options canvas: " .. L.height)
	for _, page in ipairs({ "main", "game", "advanced" }) do
		local rows = L[page]
		for i = 2, #rows do
			local a, b = rows[i - 1], rows[i]
			if b.col == nil or b.col == 0 then
				check(b.y <= a.y - a.h, why .. ": " .. b.key .. " starts under " .. a.key)
			else
				check(b.y == a.y and a.col == 0, why .. ": " .. b.key .. " beside " .. a.key)
			end
		end
		local last = rows[#rows]
		check(last.y - last.h >= L[page .. "Bottom"] and L[page .. "Bottom"] > L.footer, why .. ": the " .. page .. " page ends over the footer")
	end
	return L
end
do
	local others = AzerothCapitalOptions.others
	for _, lang in ipairs({ "it", "en" }) do
		ns.SetLanguage(lang)
		mock.addons.Auctionator = nil
		O.Refresh()
		local L = fits(lang .. " alone")
		check(#L.advanced == 19 and #L.game == 8 and not O.rows.auctionatorBuy.anchor:IsShown() and not others:IsShown(), lang .. ": no other addon, no row and no heading for them")
		-- Without the game's measure, a line is guessed from its length:
		-- every row is one name and one line.
		for _, r in ipairs(L.main) do check(r.h == L.main[1].h, lang .. ": " .. r.key .. " is one line high") end
		for _, r in ipairs(L.game) do check(r.h == L.game[r.col and 1 or #L.game].h, lang .. ": " .. r.key .. " is one line high") end
		mock.addons.Auctionator = true
		O.Refresh()
		L = fits(lang .. " with Auctionator")
		local function row(key) for _, r in ipairs(L.game) do if r.key == key then return r end end end
		-- (Its list in place of ours: nothing of ours to open by itself.)
		check(s.auctionatorBuy == true and #L.game == 9 and row("auctionatorBuy") and row("auctionatorLists") and not row("basket") and others:IsShown(), lang .. ": with Auctionator, its rows under their heading: " .. #L.game)
		s.auctionatorBuy = nil
		O.Refresh()
		L = O.Layout()
		check(#L.game == 10 and row("basket"), lang .. ": our list, its switch: " .. #L.game)
		mock.addons.TomTom, mock.addons.GatherMate2 = true, true
		O.Refresh()
		L = fits(lang .. " with all of them")
		check(#L.game == 12 and row("tomtom") and row("ownNodes").col == 0, lang .. ": a row for each that is there")
		mock.addons.TomTom, mock.addons.GatherMate2, s.auctionatorBuy = nil, nil, true
	end
	-- A line that wraps in the game (measured three lines high) pushes the
	-- next row down instead of running into it.
	O.Refresh()
	local before = O.Layout()
	rawset(O.rows.guard.line, "GetStringHeight", function() return 36 end)
	local after = fits("a line on three lines")
	local function at(L, key) for i, r in ipairs(L.main) do if r.key == key then return r, L.main[i + 1] end end end
	local g0, n0 = at(before, "guard")
	local g1, n1 = at(after, "guard")
	check(g1.h == g0.h + 24 and n1.y == n0.y - 24, "the guard's row grows by two lines, the next row moves down: " .. g1.h .. ", " .. n1.y)
	rawset(O.rows.guard.line, "GetStringHeight", nil)
	mock.addons.Auctionator = nil
	O.Refresh()
end

-- Three pages, a tab each.
do
	local f = AzerothCapitalOptions
	local function open()
		local out = {}
		for _, page in ipairs({ "main", "game", "advanced" }) do
			if f[page]:IsShown() then out[#out + 1] = page end
			if f.tabs[page].on:IsShown() then out[#out + 1] = "(" .. page .. ")" end
		end
		return joined(out)
	end
	O.ShowPage("main")
	check(O.page == "main" and open() == "main / (main)", "the first page shows, its tab lit: " .. open())
	check(f.tabs.main.label:GetText() == "Main" and f.tabs.game.label:GetText() == "In the game's windows" and f.tabs.advanced.label:GetText() == "Advanced", "the three tabs: " .. tostring(f.tabs.game.label:GetText()))
	check(has(f.sub:GetText(), "always yours"), "what every choice leaves to the player: " .. tostring(f.sub:GetText()))
	f.tabs.game:Click()
	check(O.page == "game" and open() == "game / (game)" and has(f.sub:GetText(), "Each window has its switch"), "a click: the game's windows: " .. open())
	f.tabs.advanced:Click()
	check(O.page == "advanced" and open() == "advanced / (advanced)" and has(f.sub:GetText(), "always yours"), "a click: Advanced: " .. open())
	check(f.sure:GetText() == "Path shopping: 99 times in 100" and f.scale:GetText() == "Window at 120%" and f.windows:GetText() ~= nil and f.selftest:GetText() ~= nil,
		"Advanced keeps the path's shopping, the window's size, the windows and the self-test: " .. tostring(f.sure:GetText()))
	check(f.feedback:GetText() == "Feedback and Discord" and f.terminal:GetText() == "Open Azeroth Capital", "feedback and the window under every page")
	check(f.commands:GetText() == "Commands", "and the commands")
	f.tabs.main:Click()
	check(O.page == "main" and open() == "main / (main)", "and back")
	check(O.ShowPage("nowhere") == "main", "a page that is not there: the first")
	-- The hover: the name, everything it does, its command.
	local tip = mock.newTooltip()
	tip.Hide = function(self) self.shown = false end
	GameTooltip = tip
	local box = O.rows.guard.anchor
	box.OnEnter(box)
	check(tip.owner == box and tip.lines[1] == "Price check when you sell" and has(tip.lines[2], "warns if it copies bait") and has(tip.lines[2], "/ac guard"), "the hover says all of it: " .. joined(tip.lines))
	box.OnLeave(box)
	check(tip.shown == false, "and goes away")
	tip.lines = {}
	O.rows.lang.button.OnEnter(O.rows.lang.button)
	-- The catalogues shipped (German, French, Spanish) are offered too.
	check(tip.lines[1] == "Language" and has(tip.lines[2], "Automatic") and has(tip.lines[2], "/ac lang it|en|de|es|fr|auto"), "the language's hover: " .. joined(tip.lines))
	GameTooltip = nil
	-- A click on a box flips its switch.
	local before = O.State("tooltip")
	O.boxes.tooltip:Click()
	check(O.State("tooltip") == not before, "a click on a box flips it")
	O.boxes.tooltip:Click()
end

-- ------------------------------------------------- the main switches
ns.SetLanguage("it")
do
	-- What to do in tooltips, the scan, the price check: their own keys.
	check(O.Toggle("tooltip") == true and s.tooltip == true and O.Toggle("tooltip") == false and s.tooltip == false, "tooltip: true and false, as /ac tooltip wrote it")
	check(O.Toggle("autoscan") == true and s.autoScan == true and O.Toggle("autoscan") == false and s.autoScan == false, "the scan when the house opens: autoScan")
	check(O.Toggle("guard") == true and s.guard == true and ns.Guard.Enabled(), "the price check: the guard's own switch")
	check(O.Toggle("guard") == false and s.guard == false and not ns.Guard.Enabled(), "and off")

	-- Errands: both, then each as it was.
	local E = ns.Errands
	AzerothCapitalDB.auto = { mail = { off = true }, bank = { off = true } }
	check(O.State("errands") and not E.Auto("mail") and E.Auto("bank"), "errands on while one of them is (the bank)")
	check(O.Toggle("errands") == false and s.autoMail == false and s.autoBank == false and not E.Auto("mail") and not E.Auto("bank"), "off: mail and bank")
	check(O.Toggle("errands") == true and s.autoMail == false and s.autoBank == nil and s.restore == nil, "on again: each as it was")
	O.Set("autoBank", false)
	check(not O.State("errands"), "both off one by one: the main switch shows off")
	check(O.Toggle("errands") == true and s.autoMail == nil and s.autoBank == nil and E.AutoOn("mail") and E.AutoOn("bank"), "on: both, and an errand that failed tries again")

	-- Sounds: every sound the addon makes, for every character.
	local S, V = ns.Services, ns.Vendor
	local enchanter = S.Enchanter
	S.Enchanter = function() return true end
	s.alertSound, s.flipSound, s.enchSound, s.enchAlert = true, true, nil, nil
	check(O.State("sounds") and V.SoundOn() and S.SoundOn(), "with every sound on")
	check(O.Toggle("sounds") == false, "Sounds off")
	check(s.alertSound == false and s.flipSound == nil and s.enchSound == false, "each key off: " .. tostring(s.alertSound) .. tostring(s.flipSound) .. tostring(s.enchSound))
	local n = mock.sounds
	ns.Alert("test")
	check(mock.sounds == n, "the auction alerts: silent")
	check(not V.SoundOn(), "the vendor flips: silent")
	check(not S.SoundOn(), "the enchanting requests: silent for an enchanter")
	S.Enchanter = function() return false end
	check(not S.SoundOn(), "and for any other character")
	S.Enchanter = function() return true end
	S.alertAt = nil
	check(S.Alert({ spell = 1 }, false, mock.now) == "shown" and mock.sounds == n, "a request comes: its alert, no sound")
	check(not O.State("sound") and not O.State("vendorSound") and not O.State("enchSound"), "Advanced shows each off")
	check(O.Toggle("sounds") == true and s.alertSound == true and s.flipSound == true and s.enchSound == nil and s.restore == nil, "Sounds on: each back as it was, the enchanting sound automatic again")
	-- Another alert: the news feed sounds the same one only once in a while.
	ns.Alert("test, again")
	check(mock.sounds == n + 1, "the alerts sound again")
	S.alertAt = nil
	S.Alert({ spell = 1 }, false, mock.now + 60)
	check(mock.sounds == n + 2, "and the requests")
	-- Off, then one of them changed by hand: nothing old to put back.
	O.Toggle("sounds")
	O.Toggle("vendorSound")
	O.Toggle("vendorSound")
	check(s.restore == nil and not O.State("sounds"), "changed one by one, the main switch forgets what it would put back")
	check(O.Toggle("sounds") == true and s.alertSound == true and V.SoundOn() and S.SoundOn(), "on: every sound")
	S.Enchanter = enchanter

	-- Enchanting requests: the panel opening by itself.
	local open = S.AutoOpen()
	check(O.Toggle("enchOpen") == not open and S.AutoOpen() == not open, "enchanting requests: the panel opening by itself")
	O.Toggle("enchOpen")

	-- Map points: the points and the node recording.
	check(O.State("mapPoints") and not ns.MapPins.Enabled() and s.autoNodes == true, "map points on with the nodes recorded, points hidden")
	check(O.Toggle("mapPoints") == false and s.mapPins == false and s.autoNodes == false, "off: both")
	check(O.Toggle("mapPoints") == true and s.mapPins == false and s.autoNodes == true, "on: each as it was")
	O.Set("nodes", false)
	check(O.Toggle("mapPoints") == true and ns.MapPins.Enabled() and s.autoNodes == true, "from both off: both on")

	-- The news line at login: nil on, false off, as the feed reads it.
	check(s.newsLine == nil and O.State("newsLine"), "the news line: on by default")
	check(O.Toggle("newsLine") == false and s.newsLine == false and not (ns.db.settings.newsLine ~= false), "off: false")
	check(O.Toggle("newsLine") == true and s.newsLine == nil, "on: nil again")
end

-- -------------------------------------------- in the game's windows
do
	local W, U = ns.Windows, ns.Hud
	-- A switch for each window, the same one the windows read.
	for _, station in ipairs(W.SWITCHES) do
		local key = "window:" .. station
		check(O.State(key) and W.On(station), key .. ": on as it comes")
		check(O.Toggle(key) == false and not W.On(station) and s.off[station] == true, key .. ": off, for whoever draws there")
		for _, other in ipairs(W.SWITCHES) do check(other == station or W.On(other), key .. " leaves " .. other .. " alone") end
		check(O.Toggle(key) == true and W.On(station) and s.off == nil, key .. ": and back, nothing kept")
	end
	O.Set("window:craft", false)
	check(not W.On("trainer"), "the trainer goes with the professions")
	O.Set("window:craft", true)
	local told = 0
	W.OnSwitch(function(station, on) if station == "bank" and not on then told = told + 1 end end)
	O.Set("window:bank", false)
	O.Set("window:bank", false)
	check(told == 1, "who draws there is told once: " .. told)
	O.Set("window:bank", true)
	ns.SetLanguage("it")
	check(O.Said("window:auction") == "Casa d'aste: acceso" and O.Said("window:craft") == "Professioni e istruttore: acceso", "in the page's words: " .. O.Said("window:auction"))

	-- The next-step bar: three ways, its button moves to the next.
	local b = O.rows.hud.button
	O.Refresh()
	check(U.Mode() == "needed" and s.stepBar == nil and b:GetText() == "Quando serve", "the bar: when needed, as it comes: " .. tostring(b:GetText()))
	b:Click()
	check(U.Mode() == "always" and s.stepBar == true and b:GetText() == "Sempre" and O.State("hud"), "a click: always")
	b:Click()
	check(U.Mode() == "followed" and s.stepBar == false and b:GetText() == "Solo quello che segui" and not O.State("hud"), "a click: only what is followed")
	check(O.Said("hud") == "Barra del prossimo passo: Solo quello che segui", "the command answers the same: " .. O.Said("hud"))
	b:Click()
	check(U.Mode() == "needed" and s.stepBar == nil and b:GetText() == "Quando serve", "and round again")
	check(rawget(O.rows.hud, "box") == nil and O.boxes.hud == nil, "a choice has no box")

	-- The list: closed with its ×, the switch goes off, and turns it back on.
	check(O.State("basket") and O.Toggle("basket") == false and s.basket == false and not ns.Basket.On(), "the list that opens by itself: off as its × leaves it")
	check(O.Toggle("basket") == true and s.basket == nil, "and on again")

	-- Auctionator's lists, the map's nodes, TomTom.
	mock.addons.Auctionator = true
	local pushes, push = 0, ns.Auctionator.Push
	ns.Auctionator.Push = function() pushes = pushes + 1 end
	check(O.State("auctionatorLists") and O.Toggle("auctionatorLists") == false and s.auctionatorLists == false and pushes == 1, "the lists in Auctionator: off, they go at once")
	check(O.Toggle("auctionatorLists") == true and s.auctionatorLists == nil and pushes == 2, "on, they are written")
	ns.Auctionator.Push, mock.addons.Auctionator = push, nil
	check(ns.Coexist.OwnNodes(), "our gathering points on the map")
	mock.addons.GatherMate2 = true
	check(not O.State("ownNodes") and not ns.Coexist.OwnNodes(), "not beside GatherMate2")
	check(O.Toggle("ownNodes") == true and s.ownNodes == true and ns.Coexist.OwnNodes(), "unless asked for")
	O.Toggle("ownNodes")
	mock.addons.GatherMate2 = nil
	TomTom = { AddWaypoint = function() return {} end }
	check(O.State("tomtom") and ns.Coexist.TomTom(), "TomTom shows the way")
	check(O.Toggle("tomtom") == false and not ns.Coexist.TomTom() and O.Toggle("tomtom") == true and s.tomtom == nil, "or the map's own pin")
	TomTom = nil
	check(not ns.Coexist.TomTom(), "without it, the pin")
	O.Refresh()
end

-- ---------------------------------------------------------- the language
do
	s.lang = "en"
	ns.SetLanguage("en")
	O.Refresh()
	local r = O.rows
	check(O.Language() == "en" and r.lang.button:GetText() == "English" and r.tooltip.label:GetText() == "What to do in tooltips", "English, chosen")
	check(O.CycleLanguage() == "auto" and s.lang == nil and ns.Language() == "it", "a click: automatic, the game's Italian")
	check(r.lang.button:GetText() == "Automatica (italiano)" and r.tooltip.label:GetText() == "Cosa fare nei tooltip" and r.guard.line:GetText() == "Scrive il prezzo giusto quando metti all'asta e dice perché.",
		"the page speaks it at once: " .. tostring(r.tooltip.label:GetText()))
	check(AzerothCapitalOptions.tabs.advanced.label:GetText() == "Avanzate" and has(AzerothCapitalOptions.sub:GetText(), "sempre tu"), "its tabs and headings too")
	check(O.CycleLanguage() == "it" and s.lang == "it" and r.lang.button:GetText() == "Italiano", "then Italiano")
	check(O.CycleLanguage() == "en" and s.lang == "en" and ns.Language() == "en" and r.lang.button:GetText() == "English" and r.sounds.label:GetText() == "Sounds", "then English")
	check(O.CycleLanguage() == "auto" and s.lang == nil, "and round again")
	-- The app's language comes before the game's.
	AzerothCapitalAppData = AzerothCapitalAppData or {}
	AzerothCapitalAppData.lang = "en"
	O.SetLanguage("auto")
	check(ns.Language() == "en" and r.lang.button:GetText() == "Automatic (English)", "automatic: the app's language")
	AzerothCapitalAppData.lang = nil
	-- /ac lang stores the same thing, and answers in the page's words.
	chat()
	ns.Command("lang it")
	check(s.lang == "it" and O.Language() == "it" and has(chat()[1], "Lingua: Italiano. I pannelli già aperti"), "/ac lang it, in the page's words")
	ns.Command("lang en")
	check(s.lang == "en" and has(chat()[1], "Language: English."), "/ac lang en")
	ns.Command("lang auto")
	check(s.lang == nil and has(chat()[1], "Lingua: Automatica (italiano)"), "/ac lang auto")
	ns.Command("lang xx")
	check(s.lang == nil and chat()[1] == "/ac lang it|en|de|es|fr|auto", "anything else: how to use it")
end

-- ----------------------------------------------------------- the short help
do
	ns.SetLanguage("it")
	chat()
	ns.Command("help")
	local l = chat()
	local want = {
		"i comandi da ricordare (il resto è nelle finestre del gioco e nelle opzioni):",
		"  /ac — la finestra di Azeroth Capital: Oggi, Mercato, Professioni, Compravendita, Artigiani",
		"  /ac options — le opzioni, ognuna con la sua spiegazione; da lì, ogni comando come pulsante",
		"  /ac price <oggetto> — prezzo dalla tua scansione",
		"  /ac close — chiude tutte le finestre dell'addon; di nuovo, le riapre",
		"  /ac feedback — un problema o un'idea? Il link per scrivercelo e il Discord",
		"  /ac help all — tutti i comandi",
	}
	check(#l == #want, "/ac help: seven lines: " .. #l)
	for i, line in ipairs(want) do check(l[i] == line, "/ac help line " .. i .. ": " .. tostring(l[i])) end
	ns.SetLanguage("en")
	ns.Command("help")
	l = chat()
	want = {
		"the commands to remember (the rest is in the game's own windows and the options):",
		"  /ac — the Azeroth Capital window: Today, Market, Professions, Trade, Crafters",
		"  /ac options — the options, each with what it does; from there, every command as a button",
		"  /ac price <item> — price from your scan",
		"  /ac close — closes every window of the addon; again, reopens them",
		"  /ac feedback — a problem or an idea? The link to tell us, and the Discord",
		"  /ac help all — every command",
	}
	check(#l == #want, "/ac help in English: seven lines")
	for i, line in ipairs(want) do check(l[i] == line, "/ac help in English, line " .. i .. ": " .. tostring(l[i])) end
	ns.Command("nonsense")
	check(#chat() == 7, "a word it does not know: the short help")
end

-- ---------------------------------------------------- the full help
do
	ns.SetLanguage("it")
	ns.Command("help all")
	local l = chat()
	local all = joined(l)
	local headings = {}
	for i, line in ipairs(l) do
		local h = line:match("^|cffd9b866(.-)|r$")
		if h then headings[#headings + 1] = h end
		check(i == 1 or line:sub(1, 2) == "  " or h ~= nil, "every line a command or a heading: " .. line)
	end
	check(joined(headings) == "Asta / Professioni / Mondo / Servizi / Addon", "five headings: " .. joined(headings))
	-- The toggles the page covers say so; the others do not.
	local function line(cmd)
		for _, x in ipairs(l) do if x:find("  " .. cmd .. " ", 1, true) == 1 then return x end end
	end
	for _, cmd in ipairs({ "/ac autoscan", "/ac guard", "/ac sound", "/ac tooltip", "/ac minimap", "/ac pins", "/ac nodes", "/ac lang", "/ac level", "/ac vendor", "/ac hud", "/ac theme" }) do
		check(has(line(cmd), "anche nelle Opzioni"), cmd .. " is also in the options: " .. tostring(line(cmd)))
	end
	for _, cmd in ipairs({ "/ac scan", "/ac price", "/ac close", "/ac feedback", "/ac rivals", "/ac today", "/ac ench" }) do
		check(line(cmd) ~= nil and not has(line(cmd), "Opzioni)"), cmd .. " is not a switch of the page")
	end
	for _, cmd in ipairs({ "/ac ah", "/ac craft", "/ac panels" }) do
		check(line(cmd) == nil, cmd .. " is no longer listed: its panel is retired")
	end
	for _, cmd in ipairs({ "/ac", "/ac help", "/ac options", "/ac status", "/ac shop", "/ac go", "/ac farm", "/ac mark", "/ac route", "/ac servizi",
		"/ac windows", "/ac ruleset", "/ac selftest", "/ac discord", "/ac about", "/ac version", "/ac sync", "/ac recipes", "/ac notices" }) do
		check(line(cmd) ~= nil, cmd .. " is listed")
	end
	check(has(all, "/ac rivals [nome]") and has(all, "/ac vendor [diag|alerts|sound|reserve|bags]"), "with their arguments")
	ns.SetLanguage("en")
	ns.Command("help all")
	l = chat()
	check(has(joined(l), "/ac tooltip — what to do in tooltips on/off (also in Options)") and has(joined(l), "|cffd9b866Auction house|r"), "in English: " .. tostring(l[5]))
	ns.SetLanguage("it")
end

-- ------------------------------------------- every command of before
-- The toggles: the switch flips, the answer is the page's words.
do
	local toggles = {
		{ "tooltip", "tooltip", "Cosa fare nei tooltip" },
		{ "autoscan", "autoscan", "Scansione quando apri l'asta" },
		{ "guard", "guard", "Prezzo giusto quando vendi" },
		{ "sound", "sound", "Suono degli avvisi" },
		{ "minimap", "minimap", "Pulsante sulla minimappa" },
		{ "pins", "pins", "Punti sulla mappa del mondo" },
		{ "nodes", "nodes", "Registra i nodi di raccolta" },
		{ "vendor alerts", "vendorAlerts", "Avvisi sotto il prezzo del mercante" },
		{ "vendor avvisi", "vendorAlerts", "Avvisi sotto il prezzo del mercante" },
		{ "vendor sound", "vendorSound", "Suono sotto il prezzo del mercante" },
		{ "npc suono", "vendorSound", "Suono sotto il prezzo del mercante" },
		{ "arbitraggio suono", "vendorSound", "Suono sotto il prezzo del mercante" },
	}
	chat()
	for _, t in ipairs(toggles) do
		local cmd, key, words = t[1], t[2], t[3]
		local before = O.State(key)
		ns.Command(cmd)
		local l = chat()
		local after = O.State(key)
		check(after == not before, "/ac " .. cmd .. " flips " .. key)
		check(l[1] ~= nil and l[1]:find(words .. ": " .. (after and "acceso" or "spento"), 1, true) == 1, "/ac " .. cmd .. " answers in the page's words: " .. tostring(l[1]))
		ns.Command(cmd)
		check(O.State(key) == before, "/ac " .. cmd .. " flips back")
		local back = chat()[1]
		check(back ~= nil and back:find(words .. ": " .. (before and "acceso" or "spento"), 1, true) == 1, "and says so: " .. tostring(back))
	end
	-- The owner's example, in both languages.
	s.tooltip = true
	ns.Command("tooltip")
	check(chat()[1] == "Cosa fare nei tooltip: spento", "/ac tooltip: Cosa fare nei tooltip: spento")
	ns.SetLanguage("en")
	ns.Command("tooltip")
	check(chat()[1] == "What to do in tooltips: on", "/ac tooltip: What to do in tooltips: on")
	ns.SetLanguage("it")
	-- A switch that hides the way back says where it is.
	s.minimap = true
	ns.Command("minimap")
	check(chat()[1] == "Pulsante sulla minimappa: spento. Lo riaccendi in /ac options", "hidden, the minimap button says how to bring it back")
	ns.Command("minimap")
	check(chat()[1] == "Pulsante sulla minimappa: acceso", "shown: just the switch")
	-- The command and the page are one switch.
	AzerothCapitalOptions:Show()
	s.autoScan = true
	ns.Command("autoscan")
	check(O.State("autoscan") == false and s.autoScan == false, "a command typed in chat is the page's switch")
end

-- Every other word the dispatcher knew still answers: no error, never the
-- short help instead (the help itself apart).
do
	local SHORT = "i comandi da ricordare"
	local words = {
		"", "terminal", "help", "aiuto", "help all", "help tutti", "minimap", "recipes", "rivals", "rivali", "scan", "status",
		"price 2447", "shop", "mark Peacebloom [herb]", "go bank", "vai banca", "farm", "about", "info", "close", "chiudi", "version", "versione",
		"route", "route list", "route next", "route clear", "ruleset pvp", "ruleset auto", "ah", "hud", "hud", "today", "oggi", "theme", "theme", "level 99", "level media", "level 95",
		"options", "opzioni", "config", "windows", "notices", "craft", "selftest", "log", "errors", "feedback", "bug", "segnala", "discord",
		"ench", "enchant", "incanti", "richieste", "ench ad", "ench cerco", "ench buy", "ench fee", "ench tariffa", "vendor", "npc", "arbitraggio",
		"vendor diag", "vendor reserve", "vendor riserva", "vendor bags", "vendor borse", "servizi", "services", "debug", "debug", "sync",
		"guard", "autoscan", "tooltip", "panels", "pannelli", "pins", "nodes", "sound", "lang it", "lang auto",
	}
	local errors = #(AzerothCapitalDB.errors or {})
	for _, w in ipairs(words) do
		chat()
		local ok, err = pcall(ns.Command, w)
		check(ok, "/ac " .. w .. " runs: " .. tostring(err))
		local l = chat()
		local helped = l[1] ~= nil and l[1]:find(SHORT, 1, true) == 1
		check(not helped or w == "help" or w == "aiuto", "/ac " .. w .. " is still a command, not the short help")
	end
	check(#(AzerothCapitalDB.errors or {}) == errors, "and nothing went wrong behind it: " .. tostring(ns.lastError))
	-- The two the task named, by what they say.
	ns.Command("rivals")
	check(#chat() > 0, "/ac rivals answers")
	ns.Command("version")
	check(#chat() == 1, "/ac version answers")
	check(s.levelSure == 0.95, "/ac level still sets the path's shopping")
end

-- ------------------------------------------------- a fresh player
-- Every switch's default, from no saved settings at all.
do
	local fresh = {}
	for k in pairs(s) do fresh[#fresh + 1] = k end
	for _, k in ipairs(fresh) do s[k] = nil end
	s.tooltip, s.alertSound = true, true
	check(O.State("tooltip") and O.State("autoscan") and O.State("guard") and O.State("errands") and O.State("sounds") and O.State("mapPoints") and O.State("newsLine"),
		"a new player: the main switches on")
	check(not O.State("vendorSound") and O.State("vendorAlerts") and O.Language() == "auto", "the vendor sound off, the language automatic")
end

io.write(string.format("options tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
