-- Tests of the terminal's Commands tab and of where a command's answer
-- goes (Commands.lua, Results.lua, Terminal.lua): every command a button
-- under the headings of /ac help all, switches showing their state, the
-- boxes and short lists of the commands that take words, no button that
-- buys, posts or sends; the answer caught into the results' window (its
-- title, time, columns, colours, history, the text to copy without the
-- game's codes, its size); a long answer typed going to the terminal and a
-- short one staying in the chat; the terminal's size dragged within its
-- bounds and remembered, the first size for each screen and UI scale, the
-- automatic fit, the narrow and wide layouts; and the Sell list weighing
-- an item as its tooltip does. Lua 5.1:
--
--   cd addon/tests && lua5.1 test_commands.lua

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
local function strip(t) return ((tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", "")):gsub("|r", "")) end
-- What the chat got since the last call, without the addon's name.
local function chat()
	local out = {}
	for _, l in ipairs(mock.printed) do out[#out + 1] = (l:gsub("^|cffd9b866Azeroth Capital|r: ", "")) end
	mock.printed = {}
	return out
end

-- The client's font objects: one the results are written in, at a size.
local fonts = {}
function CreateFont(name)
	local f = { name = name, size = 12 }
	function f:CopyFontObject() end
	function f:GetFont() return "Fonts\\ARIALN.TTF", self.size, "" end
	function f:SetFont(_, size) self.size = size end
	fonts[name] = f
	return f
end
ChatFontNormal = CreateFont("ChatFontNormal")

local ns = mock.loadAddon("../AzerothCapital")
-- (A command that fails, on purpose, below.)
mock.expectErrors(": rotto")
mock.fire("ADDON_LOADED", "AzerothCapital")
-- (An account past its first login: Today does not open by itself.)
AzerothCapitalDB.guide = { at = 1 }
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("it")
local T, R, O = ns.Terminal, ns.Results, ns.Options
local s = AzerothCapitalDB.settings
check(#ns.MissingFiles() == 0 and R ~= nil, "every file loaded, Results.lua with them")
check(T.frame == nil, "the terminal is not built before it opens")

-- ------------------------------------------------- the first size, per screen
-- UIParent is 768 units high at a UI scale of 1, whatever the resolution:
-- the size follows the room in those units and the screen's physical lines.
do
	local SCALES = { 0.64, 0.8, 1, 1.15 }
	local SCREENS = { { 1366, 768 }, { 1920, 1080 }, { 3840, 2160 } }
	local size = {}
	for _, sc in ipairs(SCREENS) do
		for _, scale in ipairs(SCALES) do
			mock.setScreen(sc[1], sc[2], scale)
			local sw, sh, lines = T.Room()
			check(math.abs(sh - 768 / scale) < 0.01 and math.abs(sw - 768 / scale * sc[1] / sc[2]) < 0.01 and lines == sc[2], "the room in UIParent's units: " .. sc[1] .. "x" .. sc[2] .. " @" .. scale)
			local w, h = T.FirstSize(sw, sh, lines)
			size[sc[1] .. "@" .. scale] = { w = w, h = h, sw = sw, sh = sh }
			local name = string.format("%dx%d at %.2f: %dx%d", sc[1], sc[2], scale, w, h)
			check(w >= T.MIN_W and h >= T.MIN_H and w <= T.FIRST_MAX_W and h <= T.FIRST_MAX_H, name .. ": within the minimum and the ceiling")
			-- It fits the screen at the options' 100 %: no automatic shrink.
			check(w <= sw and h <= sh and T.FitScale(w, h, sw, sh) == 1, name .. ": inside the screen as it is")
			io.write(string.format("  first size %s (%.0f %% x %.0f %% of the screen)\n", name, w / sw * 100, h / sh * 100))
		end
	end
	-- What a player sees at the default UI scale.
	local laptop, hd, uhd = size["1366@1"], size["1920@1"], size["3840@1"]
	check(laptop.w == 738 and laptop.h == 476, "1366x768: compact, 738x476: " .. laptop.w .. "x" .. laptop.h)
	check(hd.w == 819 and hd.h == 522, "1920x1080: 819x522 (the terminal's old 780x500, a little more): " .. hd.w .. "x" .. hd.h)
	check(uhd.w == 901 and uhd.h == 568, "3840x2160: 901x568: " .. uhd.w .. "x" .. uhd.h)
	for _, scale in ipairs(SCALES) do
		local a, b, c = size["1366@" .. scale], size["1920@" .. scale], size["3840@" .. scale]
		check(a.w <= b.w and a.h <= b.h and b.w <= c.w and b.h <= c.h and (a.w < c.w), "at the UI scale " .. scale .. ": a laptop's is the most compact, a 4K screen's the largest")
		check(a.w / a.sw < c.w / c.sw, "at " .. scale .. ": a smaller share of a laptop's screen than of a 4K one")
	end
	-- A smaller UI scale gives more room, and a larger window of it.
	for _, sc in ipairs(SCREENS) do
		for i = 2, #SCALES do
			local small, big = size[sc[1] .. "@" .. SCALES[i - 1]], size[sc[1] .. "@" .. SCALES[i]]
			check(small.w >= big.w and small.h >= big.h, sc[1] .. ": the UI scale " .. SCALES[i - 1] .. " opens it larger than " .. SCALES[i])
		end
	end
	check(size["1366@1.15"].w == 641 and size["1366@1.15"].h == T.MIN_H, "a laptop at the largest UI scale: the smallest it gets: " .. size["1366@1.15"].w .. "x" .. size["1366@1.15"].h)
	check(size["3840@0.64"].w == 1400 and size["3840@0.64"].h == 888, "4K at the smallest UI scale: the ceiling's width: " .. size["3840@0.64"].w .. "x" .. size["3840@0.64"].h)
	-- A wide screen: wider than a 16:9 one, never wider than 1.9 times high.
	mock.setScreen(3440, 1440, 1)
	local sw, sh, lines = T.Room()
	local w, h = T.FirstSize(sw, sh, lines)
	check(w > uhd.w and w <= math.floor(h / 0.74 * 0.74 * 1.9 + 1) and h == uhd.h, "21:9: wider, the same height: " .. w .. "x" .. h)
	-- Without the physical size (an older client): the 16:9 share.
	check(T.FirstSize(1365.33, 768, nil) == 819, "no physical size: the usual share")
end

-- --------------------------------------------- the terminal opens at it
do
	mock.setScreen(1920, 1080, 1)
	T.Show()
	local f = T.frame
	check(f and f:IsShown() and T.size.w == 819 and T.size.h == 522 and T.scale == 1, "first open: the size suited to the screen, at the options' 100 %: " .. T.size.w .. "x" .. T.size.h)
	check(s.terminalSize == nil, "a size not chosen is not saved: a new screen gets its own")
	check(T.bounds[1] == T.MIN_W and T.bounds[2] == T.MIN_H and T.bounds[3] == 1365 and T.bounds[4] == 768, "its corner drags between the minimum and the screen: " .. table.concat(T.bounds, " "))
	check(f.grip and f.grip.OnMouseDown and f.grip.OnMouseUp, "a corner to drag")
	-- The options' scale applies as chosen where the window fits.
	O.SetScale(1.2)
	check(math.abs(T.scale - 1.2) < 1e-9 and T.bounds[3] == math.floor(1365.33 / 1.2), "the options' 120 % as chosen; the bounds follow: " .. T.bounds[3])
	O.SetScale(1)
end

-- ------------------------------------------------- resizing, remembered
do
	local f = T.frame
	local errors = #(AzerothCapitalDB.errors or {})
	f.GetPoint = function() return "TOPLEFT", UIParent, "BOTTOMLEFT", 120, 700 end
	-- The corner dragged: the client sends the sizes as it goes.
	f.grip.OnMouseDown(f.grip, "LeftButton")
	f.OnSizeChanged(f, 1000, 640)
	check(T.size.w == 1000 and T.size.h == 640 and T.panes.today.w == 980 and T.panes.today.h == 528, "while dragged, the panes follow: " .. tostring(T.panes.today.w))
	f.grip.OnMouseUp(f.grip, "LeftButton")
	check(type(s.terminalSize) == "table" and s.terminalSize[1] == 1000 and s.terminalSize[2] == 640, "let go: the size remembered for the account")
	check(T.ChooseSize() == 1000, "and it opens at it next time")
	local pos = s.terminalPos
	check(type(pos) == "table" and pos[1] == "TOPLEFT" and pos[2] == "BOTTOMLEFT" and pos[3] == 120 and pos[4] == 700, "and where it is, as when moved")
	check(#(AzerothCapitalDB.errors or {}) == errors, "nothing went wrong: " .. tostring(ns.lastError))
	-- Too small, too big: within its bounds.
	f.OnSizeChanged(f, 300, 200)
	f.grip.OnMouseUp(f.grip, "LeftButton")
	check(T.size.w == T.MIN_W and T.size.h == T.MIN_H and s.terminalSize[1] == 640 and s.terminalSize[2] == 420, "never under 640x420: " .. T.size.w .. "x" .. T.size.h)
	f.OnSizeChanged(f, 5000, 3000)
	f.grip.OnMouseUp(f.grip, "LeftButton")
	check(T.size.w == 1365 and T.size.h == 768, "never over the screen: " .. T.size.w .. "x" .. T.size.h)
	check(T.Resize(5000, 100) == 1365, "T.Resize keeps to the bounds too")
	-- Folded to a bar and opened again: the size is kept.
	T.Resize(900, 560, true)
	T.SetMini(true)
	f.OnSizeChanged(f, 440, 34)
	check(T.size.w == 900 and T.size.h == 560, "folded: the bar's size is not taken for the terminal's")
	T.SetMini(false)
	check(T.size.w == 900 and T.panes.today:IsShown() == (T.tab == "today"), "open again at 900x560")
	-- A size saved on a bigger screen, the options at 130 %, on a laptop
	-- at the largest UI scale: shrunk to stay inside the screen.
	mock.setScreen(1366, 768, 1.15)
	s.terminalScale = 1.3
	s.terminalSize = { 1000, 600 }
	local w, h = T.ChooseSize()
	T.size = { w = w, h = h }
	local scale = T.ApplyScale()
	local sw, sh = T.Room()
	check(w == 1000 and h == 600 and scale < 1.3 and w * scale <= sw and h * scale <= sh, "would not fit at 130 %: drawn at " .. string.format("%.3f", scale))
	s.terminalSize = { 1600, 1000 }
	w, h = T.ChooseSize()
	check(w == math.floor(sw) and h == math.floor(sh), "a size bigger than this screen: the screen")
	s.terminalScale = nil
	-- /ac windows: the size suited to the screen again.
	mock.setScreen(1920, 1080, 1)
	ns.Command("windows")
	check(s.terminalSize == nil and T.size.w == 819 and T.size.h == 522 and T.scale == 1, "/ac windows forgets the size dragged: " .. T.size.w .. "x" .. T.size.h)
	chat()
	-- The UI scale changed in combat: the terminal (it holds secure
	-- buttons) is fitted to the new screen after the fight.
	T.Resize(1300, 760)
	local fight = InCombatLockdown
	InCombatLockdown = function() return true end
	mock.setScreen(1366, 768, 1.15)
	mock.fire("UI_SCALE_CHANGED")
	check(T.later and T.size.w == 1300 and T.scale == 1, "in combat: nothing moved yet")
	InCombatLockdown = fight
	mock.fire("PLAYER_REGEN_ENABLED")
	sw, sh = T.Room()
	check(not T.later and T.size.w == math.floor(sw) and T.size.h == math.floor(sh) and T.scale == 1,
		"after the fight: the screen's size, its text as it was: " .. T.size.w .. "x" .. T.size.h .. string.format(" at %.2f", T.scale))
	mock.setScreen(1920, 1080, 1)
	mock.fire("UI_SCALE_CHANGED")
	T.Resize(819, 522)
	check(T.scale == 1 and T.size.w == 819, "back on the big screen")
end

-- ------------------------------------------------------ the tabs, all six
-- Six tabs at most (Today, Market, Professions, Trade, Services, and
-- Commands while it is open); ten views, three of the tabs holding two
-- each.
do
	local f = T.frame
	local shown = T.SHOWN
	T.SHOWN = {}
	for _, width in ipairs({ 1365, 900, T.MIN_W }) do
		T.Resize(width, 500)
		local last
		for _, g in ipairs(T.GROUPS) do
			local b = f.tabs[g.id]
			check(b:IsShown(), g.id .. "'s button shows")
			last = b
		end
		check(#T.GROUPS == 6 and T.GROUPS[6].id == "commands" and last == f.tabs.commands, "six tabs, Commands the last")
		check(#T.TABS == 13, "thirteen views: " .. #T.TABS)
		-- As wide as their words, with the icons where there is room;
		-- the room shared where the words are longer.
		local tabW, step = T.TabMetrics(width, 6)
		check(14 + 5 * step + tabW <= width - 14 and (T.tabs == "icons" or T.tabs == "words" or T.tabs == "shared"), width .. " wide: the six in their row (" .. tostring(T.tabs) .. ")")
	end
	T.SHOWN = shown
	T.LayoutTabs()
	check(f.tabs.hire:IsShown() and not f.views.services:IsShown() and not f.tabs.commands:IsShown(), "five for everyone: the crafters, no Commands")
	-- Who does not enchant: the tab goes by its one view's name, its pane
	-- right under the tabs.
	T.ShowTab("crafters")
	check(f.tabs.hire.label:GetText() == "Artigiani" and not f.views.crafters:IsShown() and not f.views.services:IsShown(), "one view: the tab is «Artigiani», no small button: " .. tostring(f.tabs.hire.label:GetText()))
	local alone = T.panes.crafters.h
	local enchanter = ns.Services.Enchanter
	ns.Services.Enchanter = function() return true end
	T.Refresh()
	check(f.tabs.hire.label:GetText() == "Servizi" and f.views.crafters:IsShown() and f.views.services:IsShown() and T.panes.crafters.h == alone - T.VIEWS_H, "an enchanter: «Servizi» with its two, and the pane under them")
	ns.Services.Enchanter = enchanter
	T.Refresh()
	check(f.tabs.hire.label:GetText() == "Artigiani" and T.panes.crafters.h == alone, "and back")
	-- Folded to its bar, no tab comes out when a view changes.
	T.SetMini(true)
	T.LayoutTabs()
	check(not f.tabs.today:IsShown() and not f.tabs.hire:IsShown(), "folded: no tab")
	T.SetMini(false)
	-- The commands: from the options, their tab there while it is open.
	ns.Options.Layout()
	ns.Options.frame.commands:Click()
	check(T.tab == "commands" and f.tabs.commands:IsShown() and T.panes.commands:IsShown(), "the options' button opens them")
	T.Select("today")
	check(not f.tabs.commands:IsShown(), "another tab chosen: theirs goes")
	check(ns.T(T.GROUPS[6].label[1], T.GROUPS[6].label[2]) == "Comandi", "Comandi / Commands")
	-- Every view has its tab.
	for _, tab in ipairs(T.TABS) do check(T.GroupOf(tab.id) ~= nil, tab.id .. " is in a tab") end
end

-- --------------------------------------------- narrow and wide layouts
do
	local p
	T.ShowTab("commands")
	p = T.panes.commands
	check(p:IsShown() and T.tab == "commands" and T.frame.tabs.commands.underline:IsShown(), "the Commands tab, chosen")
	-- Wide: the buttons on the left, the results on the right.
	T.Resize(1100, 700)
	local v = p.viewer
	check(p.layout == "wide" and v.box.x >= p.listBox.x + p.listBox.w and v.box.y == -4 and v.box.h == p.listBox.h, "wide: the buttons left, the results right")
	check(v.box.x + v.box.w <= 1080 and p.cols >= 2, "the results to the pane's edge; buttons two to a row: " .. p.cols)
	-- Narrow: the buttons above, the results under them.
	T.Resize(T.MIN_W, T.MIN_H)
	check(p.layout == "narrow" and v.box.x == 8 and v.box.y < -p.listBox.h and v.box.w == 620 - 16, "narrow: the buttons above, the results below")
	check(v.box.y - v.box.h >= -(T.MIN_H - 112), "the results inside the pane: " .. v.box.y .. " " .. v.box.h)
	-- Every button shown inside the list's width, none overlapping the
	-- next: the main ones, then every one.
	for _, every in ipairs({ false, true }) do
		T.SetAllCommands(every)
		for _, layout in ipairs({ { 1100, 700 }, { T.MIN_W, T.MIN_H }, { 820, 520 } }) do
			T.Resize(layout[1], layout[2])
			local cw = p.listBox.w - 26
			local bad, shownCells = nil, {}
			for _, b in ipairs(p.cells) do if b.listed then shownCells[#shownCells + 1] = b end end
			for i, b in ipairs(shownCells) do
				local width = (b.kind == "run" or b.kind == "toggle") and p.cellW or cw
				if b.x < 0 or b.x + width > cw + 0.5 or b.y > -(T.COMMANDS.chip + 8) then bad = b.e.cmd end
				local nextOne = shownCells[i + 1]
				if nextOne and nextOne.group == b.group and nextOne.y == b.y and nextOne.x <= b.x then bad = b.e.cmd end
			end
			check(not bad, layout[1] .. "x" .. layout[2] .. (every and ", every command" or ", the main ones") .. ": every button inside the list, under the switch: " .. tostring(bad))
			check(p.contentH > 0, "the list's height: " .. p.contentH)
		end
	end
	T.SetAllCommands(false)
	-- The other tabs reflow with the width and the height.
	T.Resize(1200, 760)
	local H = T.HOME
	check(H.width == 1180 - 24 and H.rows > 7, "Today: the one action and the list as wide as the pane, more rows: " .. H.rows)
	check(T.panes.production.crafts:Capacity() > 15 and T.panes.sell.posts:Capacity() > 17, "Production and Sell: more rows in a taller window")
	check(T.panes.professions.fits == 6, "Professions: every card in a tall window")
	check(T.panes.production.shop.x >= T.panes.production.crafts.x + T.panes.production.crafts.width + 24, "the second list after the first, a card each")
	check(T.panes.services.fit == 1 and T.panes.vendor.fit == 1, "Services and Vendor flip at their size")
	T.Resize(T.MIN_W, T.MIN_H)
	check(T.panes.production.crafts:Capacity() < 15 and T.panes.market.best:Capacity() >= 2, "a short window: fewer rows")
	check(H.rows >= 4 and H.width == T.MIN_W - 20 - 24, "Today at the smallest: still four rows or more: " .. H.rows)
	-- Past the welcome, the goal's invitation sits over the list (one line
	-- of chips in Italian, at the narrowest too): three rows or more; put
	-- away, four again.
	local tab, guide = T.tab, AzerothCapitalDB.guide
	AzerothCapitalDB.guide = { done = mock.now }
	T.ShowTab("today")
	T.Refresh()
	check(not ns.Welcome.TodayFirst() and T.panes.today.goal:IsShown() and H.goalH > 0 and H.goalH <= 40 and H.rows >= 3,
		"the goal's invitation over the list at the smallest: one line, three rows or more: " .. H.rows .. ", " .. H.goalH)
	T.SetGoalHidden(true)
	check(H.rows >= 4 and H.goalH == 0 and not T.panes.today.goal:IsShown(), "the invitation put away: four rows or more: " .. H.rows)
	T.SetGoalHidden(false)
	AzerothCapitalDB.guide = guide
	-- The one action's button as wide as its words there: the rest is the
	-- title's (220 of it cut "Buy 2 materials at the auction house").
	do
		local today, title, button = T.panes.today, nil, nil
		today.guideTitle.SetWidth = function(_, w) title = w end
		today.guideButton.SetWidth = function(_, w) button = w end
		T.HeroRoom(today, { label = "Portami lì" })
		check(button < 130 and title > 340, "a short button leaves the title its room: " .. tostring(button) .. ", " .. tostring(title))
		T.HeroRoom(today, { label = "Mettilo nella finestra di vendita" })
		check(button == 220 and title >= 250, "a long one keeps its own: " .. tostring(button) .. ", " .. tostring(title))
		today.guideTitle.SetWidth, today.guideButton.SetWidth = nil, nil
	end
	-- Market: the scan's words whole, the search box giving them the room.
	do
		local market, status, search = T.panes.market, nil, nil
		market.scanStatus.GetUnboundedStringWidth = function() return 125 end
		market.scanStatus.SetWidth = function(_, w) status = w end
		market.search.SetWidth = function(_, w) search = w end
		T.LayoutMarket(market, market.w, market.h)
		check(status >= 125 and search >= 218, "the scan's words fit beside its button: " .. tostring(status) .. ", " .. tostring(search))
		market.scanStatus.GetUnboundedStringWidth, market.scanStatus.SetWidth, market.search.SetWidth = nil, nil, nil
	end
	-- A last sentence too long for its row: on two lines, over the empty row.
	do
		local col, lines, width = T.panes.production.shop, nil, 500
		local row = col.rows[2]
		row.left.SetMaxLines = function(_, n) lines = n end
		row.left.GetUnboundedStringWidth = function() return width end
		col:Fill({ { "2× Peacebloom", "max 10c", 2447 }, { "Elixir: Gromsblood is missing", "" } }, "nothing")
		check(row.alone == true and lines == 2, "a long reason: two lines: " .. tostring(lines))
		width = 100
		col:Fill({ { "2× Peacebloom", "max 10c", 2447 }, { "Elixir: Gromsblood is missing", "" } }, "nothing")
		check(row.alone == false and lines == 1, "a short one: its own row")
		row.left.SetMaxLines, row.left.GetUnboundedStringWidth = nil, nil
		T.Refresh()
	end
	T.ShowTab(tab)
	check(T.panes.professions.fits >= 4, "Professions at the smallest: four cards or more: " .. T.panes.professions.fits)
	check(T.panes.services.fit < 1 and T.panes.vendor.fit < 1, "Services and Vendor flip scaled down to fit: " .. string.format("%.2f", T.panes.services.fit))
	T.Resize(819, 522)
end

-- ------------------------------------------- the main ones, then all
do
	local p = T.panes.commands
	T.ShowTab("commands")
	T.SetAllCommands(false)
	-- At first, the main commands only: the ones a new player needs.
	local listed, words = 0, {}
	for _, b in ipairs(p.cells) do
		if b.listed then
			listed = listed + 1
			words[#words + 1] = b.e.cmd
			check(b:IsShown() and b.e.main, b.e.cmd .. ": a main command, shown")
		else
			check(not b:IsShown() and not b.e.main, b.e.cmd .. ": behind the switch")
		end
	end
	check(listed == 11 and table.concat(words, " ") == "scan guard price shop farm go start feedback hud theme sync",
		"the main commands, in the help's order: " .. table.concat(words, " "))
	check(p.hidden == #p.cells - 11 and #p.cells == 63, "the rest hidden: " .. tostring(p.hidden) .. " of " .. #p.cells)
	check(strip(p.all.label:GetText()) == "Tutti i comandi (+52)" and not p.all.on:IsShown(), "the switch says how many more: " .. tostring(p.all.label:GetText()))
	local heads = {}
	for _, h in ipairs(p.heads) do if h.shown then heads[#heads + 1] = h.text:GetText() end end
	check(table.concat(heads, " / ") == "Asta / Professioni / Mondo / Addon", "a heading with none of its own shown is hidden: " .. table.concat(heads, " / "))
	-- A command behind the switch still works when typed.
	chat()
	ns.Typed("status")
	check(R.Current() and R.Current().cmd == "status", "/ac status typed: its answer, the switch off")
	-- The switch: every command, remembered.
	p.all:Click()
	check(T.AllCommands() and AzerothCapitalDB.settings.allCommands == true, "a click: every command, remembered for the account")
	local all = 0
	for _, b in ipairs(p.cells) do if b.listed and b:IsShown() then all = all + 1 end end
	check(all == 63 and p.hidden == 0 and strip(p.all.label:GetText()) == "Tutti i comandi" and p.all.on:IsShown(), "every command shown, the switch in gold: " .. all)
	heads = {}
	for _, h in ipairs(p.heads) do if h.shown then heads[#heads + 1] = h.text:GetText() end end
	check(#heads == 5, "every heading back")
	-- Remembered: the next build opens on every command.
	T.LayoutCommands(p, 800, 500)
	check(p.hidden == 0, "still every command when drawn again")
	p.all:Click()
	check(not T.AllCommands() and AzerothCapitalDB.settings.allCommands == nil and p.hidden == 52, "a click again: the main ones")
	ns.SetLanguage("en")
	T.Layout()
	check(p.all.label:GetText() == "All commands (+52)", "in English: " .. tostring(p.all.label:GetText()))
	ns.SetLanguage("it")
	T.Layout()
end

-- ------------------------------------------------------------ the buttons
do
	local p = T.panes.commands
	-- The headings of /ac help all, in its order.
	local heads = {}
	for _, h in ipairs(p.heads) do heads[#heads + 1] = h.text:GetText() end
	check(table.concat(heads, " / ") == "Asta / Professioni / Mondo / Servizi / Addon", "the headings of /ac help all: " .. table.concat(heads, " / "))
	-- Every command /ac help all lists has a button.
	chat()
	ns.Command("help all")
	local listed = {}
	for _, l in ipairs(chat()) do
		local word = l:match("^  /ac (%S+)")
		if word and word ~= "—" then listed[#listed + 1] = word end
	end
	local byWord = {}
	for _, b in ipairs(p.cells) do byWord[b.e.cmd:match("^(%S+)")] = b end
	check(#listed >= 37, "the full help's commands: " .. #listed)
	-- The retired panels' commands have no button and no help line.
	for _, word in ipairs({ "ah", "craft", "panels" }) do
		local said = false
		for _, w in ipairs(listed) do if w == word then said = true end end
		check(byWord[word] == nil and not said, "/ac " .. word .. ": no button, no help line (its panel is retired)")
	end
	for _, word in ipairs(listed) do check(byWord[word] ~= nil, "/ac " .. word .. " has a button") end
	-- Each: its name, the command small under it, what it does on hover.
	for _, b in ipairs(p.cells) do
		local tip = T.CommandTip(b.e)
		check(b.label:GetText() ~= "" and has(b.cmd:GetText(), "/ac " .. b.e.cmd:match("^(%S+)")), b.e.cmd .. ": its name and its command: " .. tostring(b.cmd:GetText()))
		check(#tip >= 3 and tip[1] == b.label:GetText() and has(tip[#tip], "/ac "), b.e.cmd .. ": its tooltip says what and how: " .. table.concat(tip, " | "))
	end

	-- A switch: its state, and a click flips it as its command does.
	local tooltip = byWord.tooltip
	T.Refresh()
	local before = O.State("tooltip")
	check(tooltip.kind == "toggle" and strip(tooltip.state:GetText()) == (before and "acceso" or "spento"), "a switch says whether it is on: " .. tostring(tooltip.state:GetText()))
	check(has(T.CommandTip(tooltip.e)[2], "Sotto ogni oggetto"), "in the options page's own words")
	chat()
	tooltip:Click()
	check(O.State("tooltip") == not before and strip(tooltip.state:GetText()) == (before and "spento" or "acceso"), "a click flips it, and it says so")
	local r = R.Current()
	check(r and r.cmd == "tooltip" and r.title == "Consigli nei tooltip" and strip(r.lines[1].text) == "Cosa fare nei tooltip: " .. (before and "spento" or "acceso"), "the answer in the results, in the page's words")
	check(#chat() == 0, "and not in the chat")
	tooltip:Click()
	check(O.State("tooltip") == before, "and back")
	-- The other switches read the settings their commands write.
	local bags
	for _, b in ipairs(p.cells) do
		if b.e.cmd == "vendor bags" then bags = b end
	end
	check(bags.kind == "toggle", "the vendor bags' switch")
	local bagsBefore = ns.Vendor.BagsOn()
	bags:Click()
	check(ns.Vendor.BagsOn() == not bagsBefore and strip(bags.state:GetText()) == (bagsBefore and "spento" or "acceso"), "/ac vendor bags flipped by its button")
	bags:Click()
	-- A setting's value beside its name.
	local reserve
	for _, b in ipairs(p.cells) do if b.e.cmd == "vendor reserve" then reserve = b end end
	check(strip(reserve.state:GetText()) == ns.Vendor.ReservePct() .. " %", "the gold reserve says its value: " .. tostring(reserve.state:GetText()))

	-- A command that takes words: a box, then Enter or Go.
	local price = byWord.price
	check(price.kind == "arg" and price.input and price.go and has(price.cmd:GetText(), "/ac price <oggetto>"), "price: a box and Go")
	local count, current = #R.history, R.Current()
	price.input.SetFocus = function(self) self.focused = true end
	price.input:SetText("")
	price:Click()
	check(R.Current() == current and price.input.focused, "empty, a click asks for the words, runs nothing")
	price.input:SetText("2447")
	price.input.OnEnterPressed(price.input)
	r = R.Current()
	check(#R.history == count + 1 and r.cmd == "price 2447" and r.title == "Prezzo di un oggetto" and has(r.lines[1].text, "Peacebloom"), "Enter: /ac price 2447 in the results: " .. tostring(r.lines[1].text))
	price.input:SetText("")
	-- Optional words: empty, the command alone.
	local rivals = byWord.rivals
	rivals.input:SetText("")
	rivals.go:Click()
	check(R.Current().cmd == "rivals" and R.Current().title == "Chi ti batte", "/ac rivals with an empty box: the list")
	-- A short list: each choice a click, the one in force marked.
	local level = byWord.level
	check(level.kind == "pick" and #level.chips == 3, "the path's shopping: three choices")
	level.chips[3]:Click()
	T.Refresh()
	check(s.levelSure == 0.99 and level.chips[3].chosen and not level.chips[2].chosen and strip(level.state:GetText()) == "99 su 100", "99: chosen and marked")
	level.chips[2]:Click()
	T.Refresh()
	check(s.levelSure == 0.95 and level.chips[2].chosen, "95 again")
	-- Go: the five kinds of place, or a name.
	local go = byWord.go
	local words = {}
	for _, c in ipairs(go.chips) do words[#words + 1] = c.word end
	check(go.kind == "arg" and table.concat(words, " ") == "bank mail auction merchant trainer", "go: a box and the five kinds of place: " .. table.concat(words, " "))
	go.chips[1]:Click()
	check(R.Current().cmd == "go bank" and R.Current().title == "Portami a…", "/ac go bank from its choice")
	-- Farm: a click lists the spots, a number goes to one.
	local farm = byWord.farm
	check(farm.kind == "pick" and #farm.chips == 5, "farm: the list and five numbers")
	farm:Click()
	check(R.Current().cmd == "farm" and R.Current().title == "Dove farmare", "a click on it: /ac farm")

	-- No button buys, posts, cancels or sends: every one clicked, every
	-- choice, every box filled.
	local saved = {}
	for k, v in pairs(s) do saved[k] = v end
	local restricted = { StartCommoditiesPurchase = true, ConfirmCommoditiesPurchase = true, PlaceBid = true, PostItem = true, PostCommodity = true,
		ConfirmPostItem = true, ConfirmPostCommodity = true, CancelAuction = true }
	mock.violations, mock.calls, mock.chatSent, mock.bought = {}, {}, {}, {}
	local SAMPLE = { price = "2447", rivals = "Varek", go = "banca", mark = "Prova [herb]", route = "", ["ench fee"] = "crusader 3g" }
	chat()
	local errors = #(AzerothCapitalDB.errors or {})
	local cells = {}
	for _, b in ipairs(p.cells) do cells[#cells + 1] = b end
	for _, b in ipairs(cells) do
		T.ShowTab("commands")
		if b.input then b.input:SetText(SAMPLE[b.e.cmd] or "") end
		if b.input then b.go:Click() else b:Click() end
		for _, c in ipairs(b.chips or {}) do
			T.ShowTab("commands")
			c:Click()
		end
	end
	local bad = {}
	for _, c in ipairs(mock.calls) do if restricted[c[1]] then bad[#bad + 1] = c[1] end end
	check(#bad == 0 and #mock.violations == 0, "no purchase, post or cancel from any button: " .. table.concat(bad, ", "))
	check(#mock.chatSent == 0 and #mock.bought == 0, "nothing sent to the chat, nothing bought")
	check(#(AzerothCapitalDB.errors or {}) == errors, "and no error behind them: " .. tostring(ns.lastError))
	check(#chat() == 0, "and the chat untouched: every answer in the results")
	for k in pairs(s) do s[k] = nil end
	for k, v in pairs(saved) do s[k] = v end
	ns.SetLanguage("it")
	T.ShowTab("commands")
end

-- --------------------------------------------- an answer in the results
do
	local p = T.panes.commands
	local v = p.viewer
	-- A table: «key: value» under a heading, its values in one column.
	local r = R.Run("status")
	check(r and r.title == "Cosa è registrato" and r.cmd == "status" and type(r.at) == "number", "a title, the command, the time")
	check(v.title:GetText() == "Cosa è registrato" and has(v.sub:GetText(), "/ac status · " .. R.Clock(r.at)), "the window shows them: " .. tostring(v.sub:GetText()))
	local shape = R.Shape(r)
	check(shape[1].kind == "lead" and shape[2].kind == "row" and shape[2].cells[1] == "Borse:", "a lead line, then rows of a table: " .. tostring(shape[2].cells and shape[2].cells[1]))
	-- Laid out: each value starts where the others do.
	local lines = {}
	for l in (v.text .. "\n"):gmatch("(.-)\n") do lines[#lines + 1] = R.Plain(l) end
	local starts = {}
	for _, l in ipairs(lines) do
		local key, pad = l:match("^  (%S[^:]*:)( +)%S")
		if key then starts[#starts + 1] = R.Chars("  " .. key .. pad) end
	end
	local same = #starts >= 5
	for _, x in ipairs(starts) do if x ~= starts[1] then same = false end end
	check(same, "the values in one column: " .. table.concat(starts, " "))
	-- Rows split by « — » and « · »: the vendor scan's numbers, the help.
	r = R.Run("vendor diag")
	shape = R.Shape(r)
	check(#shape == 2 and shape[1].kind == "row" and #shape[1].cells == 5 and #shape[2].cells == 6, "the vendor scan's two lines: five and six columns")
	local a, b = R.Plain(R.Lay(shape, R.Chars, 1, 40)[1]), R.Plain(R.Lay(shape, R.Chars, 1, 40)[2])
	local function second(l) local i = l:find("   %S") return i end
	check(second(a) and second(a) == second(b), "their second column starts together: " .. tostring(second(a)) .. " " .. tostring(second(b)))
	r = R.Run("help all")
	shape = R.Shape(r)
	local rows, cols = 0, {}
	for _, e in ipairs(shape) do
		if e.kind == "row" and e.cells[1]:find("^/ac") then rows = rows + 1 end
	end
	check(shape[1].kind == "lead" and rows >= 30, "the help: a lead, then a row per command: " .. rows)
	local display = R.Display(r, v)
	local dashes = {}
	for l in (display .. "\n"):gmatch("(.-)\n") do
		local plain = R.Plain(l)
		if plain:find("^  /ac s") then dashes[#dashes + 1] = plain end
	end
	local col = {}
	for _, l in ipairs(dashes) do
		local cmd = l:match("^  (/ac %S+)")
		local at = l:find("%S", #("  " .. cmd) + 1)
		col[#col + 1] = at
	end
	local aligned = #col >= 4
	for _, x in ipairs(col) do if x ~= col[1] then aligned = false end end
	check(aligned, "the commands' descriptions in one column: " .. table.concat(col, " "))
	-- Sentences stay sentences.
	check(R.Cells("Nessuno ha venduto sotto le tue aste negli ultimi 30 giorni.") == nil and R.Cells("  /ac rivals <nome>: un sussurro") == nil, "a sentence is no row")
	check(#R.Cells("Varek — 3 volte su Peacebloom · l'ultima 2 h fa") == 3, "a name — the rest · split")

	-- Colours: gains in gold, problems in red.
	check(R.Gains("+1g 20s a creazione") == "|cffd9b866+1g 20s|r a creazione" and R.Gains("+54c") == "|cffd9b866+54c|r", "gains in gold: " .. R.Gains("+1g 20s a creazione"))
	check(R.Gains("+5cm") == "+5cm" and R.Gains("|cff3cc48f+1g|r") == "|cff3cc48f+1g|r", "not in a word, not over a colour of its own")
	r = R.Run("price")
	check(r and has(R.Display(r, v), "|cfff2685fUso: /ac price") and r.error == nil, "how to use a command, in red")
	local real = ns.Command
	ns.Command = function() print("una riga") error("rotto") end
	r = R.Run("x")
	ns.Command = real
	check(r and r.error and has(r.lines[#r.lines].text, "rotto") and has(R.Display(r, v), "|cfff2685f") and has(v.title:GetText(), "|cfff2685f"), "an error caught: its line and title in red")
	check(has(ns.lastError, "rotto"), "and kept for the self-test")

	-- The history: the last ten, back and forward.
	for i = 1, 12 do R.Run("price " .. (i % 2 == 0 and "2447" or "765")) end
	check(#R.history == 10 and R.index == 10, "the last ten kept")
	local newest = R.Current()
	v.back:Click()
	check(R.index == 9 and R.Current() ~= newest and has(v.sub:GetText(), "9/10"), "back: the one before: " .. tostring(v.sub:GetText()))
	v.forward:Click()
	check(R.index == 10 and R.Current() == newest and not v.forward.enabled, "forward: the newest again, and no further")
	for _ = 1, 12 do R.Back() end
	check(R.index == 1 and not v.back.enabled, "back to the oldest, and no further")
	R.Run("version")
	check(R.index == 10 and R.Current().cmd == "version", "a new result: the newest, shown")

	-- Copy: the plain text, in the copy box of several lines.
	R.Run("status")
	check(v.copy:Click() and R.copied ~= nil, "Copy")
	local copied = R.copied
	check(not has(copied, "|c") and not has(copied, "|r") and not has(copied, "|T"), "no colour codes, no textures: " .. copied:sub(1, 80))
	check(copied:find("^Cosa è registrato\n/ac status · ") ~= nil and has(copied, "  Borse: "), "the title, the command and the time, then the lines")
	local long = ns.Items.LongBox()
	check(long and long.edit:GetText() == copied and _G.AzerothCapitalCopyBox:IsShown(), "in the copy box that scrolls, all of it")
	starts = {}
	for l in (copied .. "\n"):gmatch("(.-)\n") do
		local key, pad = l:match("^  (%S[^:]*:)( +)%S")
		if key then starts[#starts + 1] = R.Chars("  " .. key .. pad) end
	end
	same = #starts >= 5
	for _, x in ipairs(starts) do if x ~= starts[1] then same = false end end
	check(same, "its columns padded for a fixed-width font: " .. table.concat(starts, " "))
	_G.AzerothCapitalCopyBox:Hide()
	ns.Items.Copy("Peacebloom")
	check(not long.scroll:IsShown() and _G.AzerothCapitalCopyEdit:GetText() == "Peacebloom", "a name to copy: the one-line box as before")
	_G.AzerothCapitalCopyBox:Hide()

	-- The text's size: A− / A+, remembered, within 9 and 20.
	check(R.Size() == 12 and s.resultSize == nil, "12 to begin with")
	v.larger:Click()
	check(R.Size() == 13 and s.resultSize == 13 and fonts.AzerothCapitalResultFont.size == 13, "A+: 13, remembered, the font set")
	for _ = 1, 20 do v.larger:Click() end
	check(R.Size() == 20 and not v.larger.enabled, "never over 20")
	for _ = 1, 20 do v.smaller:Click() end
	check(R.Size() == 9 and fonts.AzerothCapitalResultFont.size == 9 and not v.smaller.enabled, "never under 9")
	R.SetSize(3)
	check(R.Size() == 12 and s.resultSize == nil, "back at 12: nothing kept")
	-- A bigger font: the columns laid out again for it, still aligned.
	R.SetSize(4)
	check(has(v.text, "Borse:"), "laid out again at the new size")
	R.SetSize(-4)
end

-- ----------------------------------------- what the player types
do
	local term = T.frame
	-- A long answer: the terminal on Commands, nothing in the chat.
	term:Hide()
	chat()
	SlashCmdList.AZEROTHCAPITAL("status")
	check(term:IsShown() and T.tab == "commands" and R.Current().cmd == "status", "/ac status: the terminal opens on Commands with it")
	check(#chat() == 0, "and the chat gets nothing")
	-- A short one: one chat line, and the results too.
	SlashCmdList.AZEROTHCAPITAL("tooltip")
	local l = chat()
	check(#l == 1 and has(l[1], "Cosa fare nei tooltip: ") and R.Current().cmd == "tooltip", "/ac tooltip: one chat line, and in the results")
	SlashCmdList.AZEROTHCAPITAL("tooltip")
	chat()
	term:Hide()
	SlashCmdList.AZEROTHCAPITAL("version")
	check(#chat() == 1 and not term:IsShown(), "a one-line answer does not open the terminal")
	-- The short help: in the chat, as players expect it, and in the terminal.
	SlashCmdList.AZEROTHCAPITAL("help")
	l = chat()
	check(#l == 7 and l[1]:find("i comandi da ricordare", 1, true) == 1 and term:IsShown() and T.tab == "commands" and R.Current().title == "Comandi da ricordare",
		"/ac help: its seven lines in the chat, and the terminal on Commands")
	SlashCmdList.AZEROTHCAPITAL("nonsense")
	check(#chat() == 7 and R.Current().cmd == "nonsense" and R.Current().title == "Comandi da ricordare", "a word it does not know: the short help, both places, titled so")
	-- The full help: only in the terminal.
	SlashCmdList.AZEROTHCAPITAL("help all")
	check(#chat() == 0 and R.Current().title == "Tutti i comandi" and #R.Current().lines > 40, "/ac help all: the terminal only")
	-- An error is always said in the chat.
	local real = ns.Command
	ns.Command = function() print("a") print("b") print("c") error("rotto") end
	SlashCmdList.AZEROTHCAPITAL("x")
	ns.Command = real
	l = chat()
	check(#l == 1 and has(l[1], "rotto") and has(l[1], "|cfff2685f"), "an error typed: its line in the chat, in red: " .. tostring(l[1]))
	-- In combat the terminal stays closed: a window of its own.
	term:Hide()
	local fight = InCombatLockdown
	InCombatLockdown = function() return true end
	SlashCmdList.AZEROTHCAPITAL("status")
	InCombatLockdown = fight
	check(not term:IsShown() and _G.AzerothCapitalResults and _G.AzerothCapitalResults:IsShown() and R.frame.viewer.title:GetText() == "Cosa è registrato", "in combat: the results' own window")
	check(#chat() == 0, "the chat still untouched")
	ns.Windows.CloseAll()
	check(not _G.AzerothCapitalResults:IsShown(), "the one key closes it too")
	ns.Windows.CloseAll()
	_G.AzerothCapitalResults:Hide()
	T.ShowTab("commands")
	-- The commands' own dispatcher, as the options page uses it, still
	-- writes in the chat.
	ns.Command("help all")
	check(#chat() > 40, "ns.Command itself prints as before")
end

-- ------------------------------- /ac today, /ac hud and /ac theme
do
	local term = T.frame
	chat()
	term:Hide()
	SlashCmdList.AZEROTHCAPITAL("today")
	check(term:IsShown() and T.tab == "today" and #chat() == 0, "/ac today: Today opens, no chat line")
	SlashCmdList.AZEROTHCAPITAL("oggi")
	local l = chat()
	check(not term:IsShown() and #l == 1 and has(l[1], "Oggi chiuso") and has(l[1], "minimappa"), "/ac oggi again: closed, and how to open it: " .. tostring(l[1]))
	check(_G.AzerothCapitalNextStep == nil, "and never a card of its own")
	-- /ac hud: the next-step bar, the options' switch.
	SlashCmdList.AZEROTHCAPITAL("hud")
	l = chat()
	check(s.stepBar == true and _G.AzerothCapitalStepBar and _G.AzerothCapitalStepBar:IsShown() and has(l[1], "Barra del prossimo passo: Sempre"), "/ac hud: always: " .. tostring(l[1]))
	SlashCmdList.AZEROTHCAPITAL("hud")
	l = chat()
	check(s.stepBar == false and not _G.AzerothCapitalStepBar:IsShown() and has(l[1], "Solo quello che segui"), "again: only what is followed: " .. tostring(l[1]))
	SlashCmdList.AZEROTHCAPITAL("hud")
	l = chat()
	check(s.stepBar == nil and has(l[1], "Quando serve"), "and again: when needed: " .. tostring(l[1]))
	-- /ac theme: the style, both ways and by its name.
	SlashCmdList.AZEROTHCAPITAL("theme")
	l = chat()
	check(s.theme == "classic" and has(l[1], "Stile delle finestre: Classico"), "/ac theme: Classic: " .. tostring(l[1]))
	SlashCmdList.AZEROTHCAPITAL("theme obsidian")
	check(s.theme == nil and ns.Theme.Name() == "obsidian", "/ac theme obsidian")
	SlashCmdList.AZEROTHCAPITAL("tema classico")
	check(s.theme == "classic", "/ac tema classico")
	chat()
	SlashCmdList.AZEROTHCAPITAL("theme purple")
	l = chat()
	check(s.theme == "classic" and has(l[1], "/ac theme classic|obsidian"), "a word it does not know: the usage: " .. tostring(l[1]))
	SlashCmdList.AZEROTHCAPITAL("theme obsidian")
	chat()
	ns.Command("help all")
	local today, hud
	for _, x in ipairs(chat()) do
		if x:find("  /ac today ", 1, true) == 1 then today = x end
		if x:find("  /ac hud ", 1, true) == 1 then hud = x end
	end
	check(has(today, "Oggi") and has(today, "/ac oggi") and not has(today, "pannell"), "/ac today's help line, the home: " .. tostring(today))
	check(has(hud, "barra del prossimo passo") and has(hud, "(anche nelle Opzioni)"), "/ac hud's: the bar, also in Options: " .. tostring(hud))
	ns.SetLanguage("en")
	ns.Command("help all")
	for _, x in ipairs(chat()) do if x:find("  /ac today ", 1, true) == 1 then today = x end end
	check(has(today, "Today, with the best move at the top"), "in English: " .. tostring(today))
	ns.SetLanguage("it")
end

-- ------------------------------------------- the retired panels' commands
-- /ac ah, /ac craft and /ac panels opened the addon's own panels, retired
-- in 0.15.0: typed, each says so in one line and where things are now;
-- none errors, opens a window or writes a setting.
do
	chat()
	local errors = #(AzerothCapitalDB.errors or {})
	for _, cmd in ipairs({ "ah", "craft", "panels", "pannelli" }) do
		local before = {}
		for k, v in pairs(s) do before[k] = v end
		SlashCmdList.AZEROTHCAPITAL(cmd)
		local l = chat()
		check(#l == 1 and has(l[1], "ritirati") and has(l[1], "finestre del gioco"), "/ac " .. cmd .. ": one line, retired, the game's windows: " .. tostring(l[1]))
		local same = true
		for k, v in pairs(s) do if before[k] ~= v then same = false end end
		for k, v in pairs(before) do if s[k] ~= v then same = false end end
		check(same and s.panels == nil and s.craftPanel == nil and s.auctionPanel == nil, "/ac " .. cmd .. ": no setting written")
	end
	check(#(AzerothCapitalDB.errors or {}) == errors, "none of them errors")
	check(_G.AzerothCapitalAuctionPanel == nil and _G.AzerothCapitalCraftPanel == nil and _G.AzerothCapitalNextStep == nil, "and no window of theirs exists")
	ns.SetLanguage("en")
	SlashCmdList.AZEROTHCAPITAL("ah")
	local l = chat()
	check(#l == 1 and has(l[1], "are retired") and has(l[1], "game's own windows"), "in English: " .. tostring(l[1]))
	ns.SetLanguage("it")
end

-- ------------------------------- the Sell list weighs as the tooltip does
-- Linen: 1s 20c at auction, a merchant's 1s. After the 5 % cut the house
-- nets 1s 14c, over the merchant's 1s; after the deposits expected to be
-- lost on a slow seller it nets less: the tooltip sends it to a merchant,
-- and so does the list. Two swords the house pays well for: at auction,
-- both ways.
do
	local G = ns.Guard
	mock.itemInfo[2589] = { "Linen Cloth", 1, 5, 0, 20, 100, 7, 5, 0 }
	mock.cachedItems[2589], mock.cachedItems[15210] = true, true
	mock.containers = { [0] = { { itemID = 2589, stackCount = 20 }, { itemID = 15210, stackCount = 1 }, { itemID = 15210, stackCount = 1 } } }
	AzerothCapitalAppData = nil
	AzerothCapitalDB.scan = { at = mock.now - 300, market = ns.Scan.Market(), listings = 30, items = {
		[2589] = { 120, 200, 10, 120, { 120, 200 } },
		[15210] = { 8000, 3, 2, 8000, { 8000, 3 } },
	} }
	G.live = {}
	local linen = G.Outlet(2589)
	check(linen.ask == 120 and math.floor(120 * (1 - G.Cut())) > 100, "linen nets more than the merchant's 1s after the cut alone")
	check(linen.outlet == "merchant" and linen.auction < linen.merchant, "after the deposits, a merchant pays more: " .. tostring(linen.auction))
	local stock = {}
	for _, l in ipairs(T.LocalStock()) do stock[l.i] = l end
	local line = stock[2589]
	check(line and line.action == "vendor" and line.unit == 100 and line.value == 100 * 20, "the list: to a merchant, 1s each, 20s in all: " .. tostring(line and line.action))
	local tip = mock.newTooltip(mock.link(2589))
	-- (The client counts the 20 in the bags.)
	local count = C_Item.GetItemCount
	C_Item.GetItemCount = function(id, ...) if id == 2589 then return 20 end return count(id, ...) end
	mock.tooltipHooks[1](tip, { id = 2589 })
	C_Item.GetItemCount = count
	check(tip.lines[1] == "Vendine 20 al mercante | 20s", "the tooltip says the same, 20s in all: " .. tostring(tip.lines[1]))
	-- An item the house pays well for: at auction, both ways, the same net.
	local sword = G.Outlet(15210)
	line = stock[15210]
	check(sword.outlet == "auction" and line and line.n == 2 and line.action == "sell" and line.unit == sword.ask and line.value == sword.auction * 2,
		"the swords: at auction, the tooltip's net times the count: " .. tostring(line and line.value))
	tip = mock.newTooltip(mock.link(15210))
	mock.tooltipHooks[1](tip, { id = 15210 })
	check(has(tip.lines[1], ns.Coins(sword.auction)), "its tooltip, the same net: " .. tostring(tip.lines[1]))
	check(T.LocalStock()[1].i == 15210, "the most valuable first")
	-- The Sell tab shows it so.
	T.ShowTab("sell")
	local shown
	for _, b in ipairs(T.panes.sell.posts.rows) do
		if b:IsShown() and has(b.left:GetText(), "Linen Cloth") then shown = b.right:GetText() end
	end
	check(has(shown, "al mercante"), "the Sell tab: linen to a merchant: " .. tostring(shown))
end

io.write(string.format("command tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
