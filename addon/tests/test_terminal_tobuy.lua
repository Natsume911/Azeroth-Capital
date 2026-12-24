-- Tests of the terminal's «Da comprare» / «To buy» list when its rows do
-- not all fit (Terminal.lua T.FitList): the lines that say why a craft
-- cannot be bought (what the gold lacks) stay, and one row says how many
-- more there are, a click showing the whole list (/ac shop). Against the
-- simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_terminal_tobuy.lua
--
-- The world: sets_world.lua, with the gold for one craft of the first
-- elixir only (three lines to buy) and the second held back (one line
-- saying why).

package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")
local W = dofile("sets_world.lua")

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end
local function has(s, part) return type(s) == "string" and s:find(part, 1, true) ~= nil end
local function strip(t) return ((tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", "")):gsub("|r", "")) end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
local T = ns.Terminal

-- ----------------------------------------------------------- the cut
do
	local function rows(n, tag)
		local out = {}
		for k = 1, n do out[k] = { tag .. k, "" } end
		return out
	end
	local all = T.FitList(rows(3, "r"), rows(1, "w"), 10)
	check(#all == 4 and all[1][1] == "r1" and all[4][1] == "w1", "room for all: the rows, then why")
	local cut = T.FitList(rows(5, "r"), rows(2, "w"), 5)
	check(#cut == 5 and cut[1][1] == "r1" and cut[2][1] == "r2" and has(strip(cut[3][1]), "+3 altre: clic per la lista intera") and cut[4][1] == "w1" and cut[5][1] == "w2",
		"five rows of room: two rows, how many more, both reasons: " .. strip(cut[3][1]))
	check(strip(cut[3][2]) == "/ac shop" and type(cut[3][5]) == "function" and type(cut[3][4]) == "table" and has(cut[3][4][2], "/ac shop"), "the row names the whole list, and a click shows it")
	local whys = T.FitList(rows(2, "r"), rows(4, "w"), 3)
	check(#whys == 3 and has(strip(whys[1][1]), "+4 altre") and whys[2][1] == "w1" and whys[3][1] == "w2", "more reasons than room: as many as fit, the rest counted")
	check(#T.FitList({}, {}, 5) == 0, "nothing: nothing")
	ns.SetLanguage("en")
	check(has(strip(T.FitList(rows(4, "r"), {}, 2)[2][1]), "+3 more: click for the whole list"), "in English")
	ns.SetLanguage("it")
end

-- «Nobody sells under your auctions»: the app's word, as old as its prices,
-- and never against what the auction house shows.
do
	local app, seen, A = AzerothCapitalAppData, ns.NativeAuction.HasUndercut, ns.NativeAuction
	AzerothCapitalAppData = nil
	check(has(T.NoUndercutText(), "etichetta rossa dice chi vende sotto di te"), "without the app: where to look")
	AzerothCapitalAppData = { prices = {}, priced = mock.now - 60, generated = mock.now }
	A.HasUndercut = function() return false end
	check(T.NoUndercutText() == "Nessuno vende sotto le tue aste.", "prices just read: " .. T.NoUndercutText())
	AzerothCapitalAppData.priced = mock.now - 5 * 3600
	check(T.NoUndercutText() == "Nessuno vendeva sotto le tue aste ai prezzi di 5 h fa.", "prices of hours ago: " .. T.NoUndercutText())
	A.HasUndercut = function() return true end
	check(has(T.NoUndercutText(), "Qualcuno vende sotto di te"), "the auction house says someone does: " .. T.NoUndercutText())
	AzerothCapitalAppData, A.HasUndercut = app, seen
end

-- The other lists (Sell, the recipes, your auctions): how many are left out.
do
	local rows = {}
	for k = 1, 39 do rows[k] = { "r" .. k, "", k } end
	local cut = T.CutList(rows, 17)
	check(#cut == 17 and cut[16][1] == "r16" and strip(cut[17][1]) == "+23 altre" and has(cut[17][4][2], "finestra"), "39 rows in 17: sixteen, and 23 more: " .. strip(cut[17][1]))
	check(T.CutList(rows, 39) == rows and #T.CutList(rows, 1) == 1 and T.CutList(rows, 1)[1][1] == "r1", "all when they fit, the first in a single row")
	-- The bags' goods, more than the Sell column shows.
	local stock = T.LocalStock
	local goods = {}
	for k = 1, 39 do goods[k] = { i = 90000 + k, n = 20, unit = 100, value = 2000, name = "Good " .. k } end
	T.LocalStock = function() return goods, {} end
	local lines = T.SellLines(17)
	check(#lines == 17 and has(strip(lines[17][1]), "+23 altre"), "Sell says how many it leaves out: " .. strip(lines[17][1]))
	T.LocalStock = function() return goods, goods end
	lines = T.SellLines(17)
	check(#lines == 17 and has(strip(lines[13][1]), "+27 altre") and has(strip(lines[17][1]), "+37 altre"), "and so do both its groups: " .. strip(lines[13][1]) .. " " .. strip(lines[17][1]))
	T.LocalStock = stock
end

-- ---------------------------------------------------- in the terminal
W.state(mock, ns, { money = W.KEPT + 1500 })
do
	T.ShowTab("production")
	local p = T.panes.production
	local function shown()
		local out = {}
		for _, b in ipairs(p.shop.rows) do if b:IsShown() then out[#out + 1] = b end end
		return out
	end
	local list = shown()
	check(#list == 4 and has(list[1].left:GetText(), "Firebloom") and has(strip(list[4].left:GetText()), "Elixir of Brute Force: l'oro non basta"), "a tall window: three lines to buy, then why the other waits")
	-- A short window: three rows.
	p.shop:Place(-8, 3)
	T.Refresh()
	list = shown()
	check(#list == 3 and has(list[1].left:GetText(), "Firebloom"), "three rows: the first line to buy")
	check(has(strip(list[2].left:GetText()), "+2 altre: clic per la lista intera") and strip(list[2].right:GetText()) == "/ac shop", "then how many more: " .. strip(list[2].left:GetText()))
	check(has(strip(list[3].left:GetText()), "Elixir of Brute Force: l'oro non basta per tutti i materiali di una creazione"), "and why the other waits, never cut: " .. strip(list[3].left:GetText()))
	-- A click on it: the whole list, in the Commands tab.
	list[2].click()
	local r = ns.Results.Current()
	check(r and r.cmd == "shop" and T.tab == "commands", "a click: /ac shop, its answer in the Commands tab")
	local text = {}
	for _, l in ipairs(r and r.lines or {}) do text[#text + 1] = strip(l.text) end
	text = table.concat(text, "\n")
	check(has(text, "Fire Oil") and has(text, "Crystal Vial") and has(text, "l'oro non basta"), "the whole list there: " .. text)
end

check(#(AzerothCapitalDB.errors or {}) == 0, "no error recorded: " .. ((AzerothCapitalDB.errors or {})[1] and AzerothCapitalDB.errors[1].m or ""))

io.write(string.format("terminal to buy tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
