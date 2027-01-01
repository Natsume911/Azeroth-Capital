-- Tests that the terminal draws no block with nothing in it, that a text
-- names a view by the name it has, and that an age is said in days from
-- two days on, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_rooms.lua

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
local function has(s, part) return type(s) == "string" and s:find(part, 1, true) ~= nil end

local ns = mock.loadAddon("../AzerothCapital")
AzerothCapitalAppData = nil
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")
local T, H, S = ns.Terminal, ns.History, ns.Scan
local PEACE, SILVER = 2447, 765
local names = { [PEACE] = "Peacebloom", [SILVER] = "Silverleaf" }
C_Item.GetItemNameByID = function(id) return names[id] end

-- ------------------------------------------------------------ the market
T.Show()
T.Select("market")
local p = T.panes.market
local function top(col) return col.y end
local trend, movers, best = H.Trend, H.Movers, H.Best
H.Trend, H.Movers, H.Best = function() return nil end, function() return {} end, function() return {} end
T.Refresh()
check(p.trend:GetText() == "" and not p.movers.title:IsShown() and not p.best.title:IsShown() and not p.movers.rows[1]:IsShown() and not p.best.rows[1]:IsShown(),
	"nothing known of the market yet: no trend, no list, no title of one")
check(has(p.prices:GetText(), "Or click an item in another tab."), "and no list on the right is named: " .. tostring(p.prices:GetText()))
-- A few hours of scans: what trades most, in the first place.
H.Best = function() return { { i = PEACE, day = 90000 }, { i = SILVER, day = 40000 } } end
T.Refresh()
check(p.best.title:IsShown() and p.best.rows[1].left:GetText() == "Peacebloom" and p.best.rows[2]:IsShown() and not p.best.rows[3]:IsShown() and not p.movers.title:IsShown(),
	"the most traded alone")
check(top(p.best) == -48, "where the first list goes: " .. tostring(top(p.best)))
check(has(p.prices:GetText(), "Or click an item on the right"), "the list on the right is named")
-- Two days: all three, one under the other.
H.Trend = function() return { index = 1.5, up = 3, down = 2, flat = 5 } end
H.Movers = function() return { { i = SILVER, pct = 12 } } end
local trendW = 300
p.trend.GetUnboundedStringWidth = function() return trendW end
T.Refresh()
check(has(p.trend:GetText(), "Market today") and p.movers.title:IsShown() and p.movers.rows[1].left:GetText() == "Silverleaf" and p.best.title:IsShown(), "all three")
check(top(p.movers) == -70 and top(p.best) < top(p.movers) - 20, "one under the other: " .. tostring(top(p.movers)) .. " " .. tostring(top(p.best)))
trendW = 420
T.Refresh()
check(top(p.movers) == -84, "a line wider than its card goes on a second one, the lists under it: " .. tostring(top(p.movers)))
p.trend.GetUnboundedStringWidth = nil
H.Trend, H.Movers, H.Best = trend, movers, best

-- ---------------------------------------------------- the views' own names
do
	local known = {}
	for _, list in ipairs({ T.TABS, T.GROUPS }) do
		for _, t in ipairs(list) do known[t.label[1]:lower()], known[t.label[2]:lower()] = true, true end
	end
	-- (Auctionator's window and the game's auction house have tabs too.)
	local texts = 0
	local function view(name, text)
		texts = texts + 1
		check(known[name:lower()], "no view is called «" .. name .. "»: " .. text)
	end
	for line in io.lines("../AzerothCapital/AzerothCapital.toc") do
		local file = line:match("^([%w_]+%.lua)%s*$")
		local f = file and io.open("../AzerothCapital/" .. file)
		if f then
			for l in f:lines() do
				if not l:match("^%s*%-%-") then
					for it, en in l:gmatch('"([^"]*)", "([^"]*)"') do
						local a = it:match("^Clic: la scheda ([%w ]-)[%.,]") or it:match("^Clic: ([%u][%w ]-), con i pulsanti")
						local b = en:match("^Click: the ([%w ]-) tab[%.,]") or en:match("^Click: ([%u][%w ]-), with the buttons")
						local theirs = has(en, "Auctionator") or has(en, "auction house's")
						if a and not theirs then view(a, it) end
						if b and not theirs then view(b, en) end
					end
				end
			end
			f:close()
		end
	end
	check(texts >= 6, "the texts that name one were found: " .. texts)
	check(ns.News.ActionText("production") == "Click: Professions, To craft and buy.", "the news' word for it: " .. tostring(ns.News.ActionText("production")))
end

-- ------------------------------------------- a price the last scan had not
do
	local a = { can = false, bound = false, value = { sells = true } }
	AzerothCapitalDB.scan = nil
	check(ns.Disenchant.Head(a) == "Auction price unknown: open the auction house", "no scan: what to do for a price")
	AzerothCapitalDB.scan = { at = mock.now - 600, market = S.Market(), listings = 1, items = {} }
	check(ns.Disenchant.Head(a) == "Auction price unknown: none on sale in your last scan", "read ten minutes ago with none on sale: not told to open it again: " .. tostring(ns.Disenchant.Head(a)))
	AzerothCapitalDB.scan.at = mock.now - 5 * 3600
	check(ns.Disenchant.Head(a) == "Auction price unknown: open the auction house", "read hours ago: opening it can help")
end

-- --------------------------------------------------------------- the ages
do
	local function scan(hours) AzerothCapitalDB.scan = { at = mock.now - hours * 3600, market = S.Market(), listings = 1, items = {} } end
	scan(47)
	check(S.AgeText() == "scan 47 h ago", "under two days, in hours: " .. tostring(S.AgeText()))
	scan(48)
	check(S.AgeText() == "scan 2 d ago", "from two days on, in days: " .. tostring(S.AgeText()))
	AzerothCapitalAppData = { generated = mock.now - 47 * 3600, market = S.Market(), prices = {}, deals = {} }
	check(has(T.PricesText(), "prices from the app, 47 h ago"), "the app's prices the same: " .. T.PricesText())
	AzerothCapitalAppData.generated = mock.now - 75 * 3600
	check(has(T.PricesText(), "prices from your scan 2 d ago"), "three days, with a newer scan: the scan's: " .. T.PricesText())
	AzerothCapitalDB.scan = nil
	check(has(T.PricesText(), "prices from the app, 3 d ago"), "three days, with none: " .. T.PricesText())
	AzerothCapitalAppData = nil
	local old = ns.NativeCraft.OldestPrice
	ns.NativeCraft.OldestPrice = function() return 30 * 3600 end
	check(has(ns.NativeCraft.AgeText({}), "prices 30 h old"), "a craft's oldest price: " .. tostring(ns.NativeCraft.AgeText({})))
	ns.NativeCraft.OldestPrice = function() return 50 * 3600 end
	check(has(ns.NativeCraft.AgeText({}), "prices 2 d old"), "and in days")
	ns.NativeCraft.OldestPrice = old
end

io.write(string.format("rooms tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
