-- Tests that the addon never says to sell what it says to buy: the
-- essences held count converted in what the path to 300 still buys
-- (Leveling.lua L.FromHeld), and what the path needs is not posted
-- (Native.lua N.Spare), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_sellbuy.lua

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
AzerothCapitalDB.settings.autoScan = false
local L, N, Q, A, T = ns.Leveling, ns.Native, ns.Queue, ns.NativeAuction, ns.Terminal
local guid = UnitGUID("player")
local LESSER, GREATER, DUST = 16202, 16203, 16204
local names = { [LESSER] = "Lesser Eternal Essence", [GREATER] = "Greater Eternal Essence", [DUST] = "Illusion Dust" }
for id, name in pairs(names) do
	mock.itemInfo[id] = { name, 2, 55, 0, 10, 0, 7, 12, 0 }
	mock.cachedItems[id] = true
end
C_Item.GetItemNameByID = function(id) return names[id] end

-- The bags: { [itemID] = units }, one slot each; nothing in the bank but `bank`.
local held, bank = {}, {}
local function slots()
	local out = {}
	for _, id in ipairs({ LESSER, GREATER, DUST }) do if held[id] then out[#out + 1] = id end end
	return out
end
C_Container.GetContainerNumSlots = function(bag) return bag == 0 and 16 or 0 end
C_Container.GetContainerItemInfo = function(bag, slot)
	local id = bag == 0 and slots()[slot]
	return id and { itemID = id, stackCount = held[id], isBound = false, hyperlink = "|Hitem:" .. id .. "::::::::|h[" .. names[id] .. "]|h" } or nil
end
C_Item.GetItemCount = function(id, withBank) return (held[id] or 0) + (withBank and bank[id] or 0) end
local function hold(bags, inBank)
	held, bank = bags, inBank or {}
	ns.Touch()
	mock.now = mock.now + 2
end

-- Enchanting at 250: the next step takes ten Lesser Eternal Essence.
ns.Char().professions = { { name = "Enchanting", rank = 250, max = 300 } }
local function step(m) return { k = "c", id = 20008, n = "Enchant Bracer", a = 250, b = 260, y = 260, g = 280, x = 10, c = 100000, r = 0, v = 0, l = "known", ls = 0, li = 0, p = 0, made = 0, kept = 0, ah = 0, ve = 0, m = m, t = { "x" } } end
local function lesser(n, had) return { LESSER, n, had or 0, n - (had or 0), 0, (n - (had or 0)) * 15000, "auction", 0, names[LESSER] } end
local path
local function app(steps, posts, buy)
	path = { name = "Enchanting", from = 250, to = 300, target = 300, crafts = 10, cost = 0, recipes = 0, back = 0, net = 0, at = mock.now, notes = {}, steps = steps, buy = buy or { { LESSER, 10, 0, 150000, false, names[LESSER] } } }
	AzerothCapitalAppData = { generated = mock.now, basis = mock.now, market = ns.Scan.Market(), deals = {},
		prices = { [LESSER] = { 15000, 15000, 100 }, [GREATER] = { 42000, 42000, 100 }, [DUST] = { 5000, 5000, 300 } },
		chars = { [guid] = { shopping = {}, crafts = {}, posts = posts or {}, leveling = { enchanting = path } } } }
	ns.Touch()
	mock.now = mock.now + 2
end
local function buys()
	local rows = L.Rows(path, 250, 300)
	local out = {}
	for _, e in ipairs((L.Shopping(path, rows, 0))) do out[e.i] = e.n end
	return out, rows
end
ns.ProfessionSlug = ns.ProfessionSlug or function() return "enchanting" end

-- Five Greater held: they give the ten Lesser, so nothing is bought.
hold({ [GREATER] = 5 })
app({ step({ lesser(10) }) }, { { i = GREATER, n = 5, min = 38000, normal = 42000, max = 60000, name = names[GREATER] } })
local need, rows = buys()
check(next(need) == nil, "the Greater held give every Lesser: nothing to buy: " .. tostring(need[LESSER]))
local text = table.concat(L.Explain(rows[1], 250, "enchanting", path), "\n")
check(has(text, "Split 4 Greater Eternal Essence you hold (right-click): 10 Lesser Eternal Essence you need not buy."), "the step says to split them: " .. text)
check(N.NeededNow()[GREATER] and N.NeededNow()[GREATER].keep == 4 and N.NeededNow()[GREATER].into == LESSER, "four of them are the path's")
local list = Q.PostList()
check(#list == 1 and list[1].i == GREATER and list[1].need == 1, "the plan's post: only the one the path does not take: " .. tostring(list[1] and list[1].need))
hold({ [GREATER] = 4 })
check(#Q.PostList() == 0 and #A.Posts() == 0, "none to spare: nothing posted")
local v = N.Verdict(GREATER, nil, {})
check(v.kind == "keep" and has(v.text, "Keep it for your Enchanting path") and has(v.context, "Convert 4 (right-click): the steps ahead use Lesser Eternal Essence"), "the tooltip: keep them, and why: " .. tostring(v.text) .. " / " .. tostring(v.context))
-- Two more just came: what the path makes of them is told as it was of
-- four, and the tooltip waits for the new count rather than say to sell.
do
	local needed, spare = N.NeededNow, N.Spare
	local was = needed()
	hold({ [GREATER] = 6 })
	N.NeededNow = function() ns.told = ns.told + 1 return was end
	v = N.Verdict(GREATER, nil, {})
	check(v.kind == "wait" and has(v.text, "one moment"), "two more came: neither sell nor keep yet: " .. tostring(v.text))
	hold({ [GREATER] = 4 })
	v = N.Verdict(GREATER, nil, {})
	check(v.kind == "keep", "as many as were counted: the word stays: " .. tostring(v.text))
	N.NeededNow, N.Spare = needed, spare
end
-- Two in the bank count: all of the bags' four may go but two.
hold({ [GREATER] = 4 }, { [GREATER] = 2 })
check(Q.PostList()[1].need == 2, "what the bank holds counts for the path first: " .. tostring(Q.PostList()[1].need))
-- Two Greater: six Lesser of ten, four still bought.
hold({ [GREATER] = 2 })
check(buys()[LESSER] == 4, "part of them: the rest is bought: " .. tostring(buys()[LESSER]))
-- The Greater the path uses as they are stay whole.
app({ step({ lesser(10), { GREATER, 2, 2, 0, 0, 0, "auction", 0, names[GREATER] } }) })
check(buys()[LESSER] == 10, "the path's own Greater are not split: " .. tostring(buys()[LESSER]))
-- Three Lesser make a Greater.
hold({ [LESSER] = 7 })
app({ step({ { GREATER, 4, 0, 4, 0, 168000, "auction", 0, names[GREATER] } }) }, nil, { { GREATER, 4, 0, 168000, false, names[GREATER] } })
need, rows = buys()
check(need[GREATER] == 2 and has(table.concat(L.Explain(rows[1], 250, "enchanting", path), "\n"), "Combine 6 Lesser Eternal Essence you hold (right-click): 2 Greater Eternal Essence you need not buy."), "seven Lesser give two Greater: " .. tostring(need[GREATER]))
-- Worth clearly more sold than the Lesser they would give: sold, the
-- Lesser bought as they are.
hold({ [GREATER] = 5 })
app({ step({ lesser(10) }) }, { { i = GREATER, n = 5, min = 90000, normal = 100000, max = 120000, name = names[GREATER] } })
AzerothCapitalAppData.prices[GREATER] = { 100000, 100000, 100 }
ns.Touch()
mock.now = mock.now + 2
check(buys()[LESSER] == 10 and Q.PostList()[1].need == 5, "a Greater at 10g for Lesser at 1g 50s: sold, not split")
-- What was bought since the app's export is counted once.
hold({ [GREATER] = 4 })
app({ step({ lesser(24) }) }, nil, { { LESSER, 24, 0, 360000, false, names[LESSER] } })
AzerothCapitalAppData.basis = mock.now - 1000
local since = Q.BoughtSince
ns.Char().seen = { mail = mock.now - 10 }
Q.BoughtSince = function(at) return at < mock.now - 500 and { [GREATER] = 4 } or {} end
check(buys()[LESSER] == 24, "the Greater bought since the export are taken off by the Buy list, not twice: " .. tostring(buys()[LESSER]))
Q.BoughtSince = since

-- A material the path buys again is not posted, whoever's list it is.
hold({ [DUST] = 30 })
app({ step({ { DUST, 25, 0, 25, 0, 125000, "auction", 0, names[DUST] } }) }, { { i = DUST, n = 30, min = 4500, normal = 5000, max = 7000, name = names[DUST] } })
check(#Q.PostList() == 1 and Q.PostList()[1].need == 5, "of thirty Dust the path keeps twenty-five: " .. tostring(Q.PostList()[1] and Q.PostList()[1].need))
hold({ [DUST] = 20 })
check(#Q.PostList() == 0 and N.Verdict(DUST, nil, {}).kind == "keep", "fewer than it uses: none posted, the tooltip says keep")
-- One the path makes on the way it makes again: it may be sold.
app({ step({ { DUST, 25, 0, 25, 0, 125000, "craft", 0, names[DUST] } }) }, { { i = DUST, n = 30, min = 4500, normal = 5000, max = 7000, name = names[DUST] } })
check(#Q.PostList() == 1 and Q.PostList()[1].need == 20, "what it makes on the way is not kept")

-- Without the app, what the bags hold to sell leaves the essences out too.
hold({ [GREATER] = 4 })
app({ step({ lesser(10) }) })
for _, l in ipairs(T.LocalStock()) do check(l.i ~= GREATER, "not among what to sell") end
-- The two lists side by side, for every item: never both.
for _, h in ipairs({ { [GREATER] = 5 }, { [GREATER] = 1, [LESSER] = 2 }, { [LESSER] = 9 }, { [LESSER] = 3, [GREATER] = 3, [DUST] = 40 } }) do
	hold(h)
	app({ step({ lesser(10), { DUST, 25, 0, 25, 0, 125000, "auction", 0, names[DUST] } }) }, {
		{ i = GREATER, n = 5, min = 38000, normal = 42000, max = 60000, name = names[GREATER] }, { i = LESSER, n = 5, min = 14000, normal = 15000, max = 20000, name = names[LESSER] },
		{ i = DUST, n = 40, min = 4500, normal = 5000, max = 7000, name = names[DUST] } }, { { LESSER, 10, 0, 150000, false, names[LESSER] }, { DUST, 25, 0, 125000, false, names[DUST] } })
	-- (The app's path counts what was held at its export: the same here.)
	for _, m in ipairs(path.steps[1].m) do m[3] = math.min(m[2], h[m[1]] or 0) m[4] = m[2] - m[3] end
	ns.Touch()
	mock.now = mock.now + 2
	local buy = {}
	for _, e in ipairs((L.Shopping(path, L.Rows(path, 250, 300), 0))) do buy[L.Converted(e).i] = true end
	for _, e in ipairs(Q.PostList()) do check(not buy[e.i], "posted and bought at once: " .. names[e.i]) end
end

-- Every other place that says to sell: the plan's own step, the day's
-- list, the terminal's Sell tab with its two groups, the bank.
local S = ns.Session
local function first(n) return { k = "sell", i = GREATER, n = n, s = 0, g = 0, v = 1000 * n, t = "Sell them all" } end
local function plan(n)
	app({ step({ lesser(10) }) }, { { i = GREATER, n = n, min = 38000, normal = 42000, max = 60000, name = names[GREATER] } })
	AzerothCapitalAppData.chars[guid].today = { p10 = 1, p50 = 2, p90 = 3, first = first(n) }
	AzerothCapitalAppData.terminal = { stock = { { i = GREATER, n = n, action = "sell", value = 42000 * n, name = names[GREATER], text = "Sell all of them." } } }
	ns.Touch()
	mock.now = mock.now + 2
end
local function sellTab()
	T.Show()
	T.Select("sell")
	T.Refresh()
	local out, group = {}, "sell"
	for _, r in ipairs(T.panes.sell.posts.rows) do
		local text = r:IsShown() and r.left:GetText() or nil
		if text then
			if has(text, "Your professions may use these") then group = "yours" elseif has(text, "Your stock") then group = "stock"
			else out[#out + 1] = group .. ": " .. text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "") end
		end
	end
	return table.concat(out, ", ")
end
hold({ [GREATER] = 4 })
plan(4)
check(S.PlanStep() == nil, "the plan's sale of what the path keeps: no step")
check(S.ToSell().n == 0, "nor on the day's list: " .. S.ToSell().n)
check(sellTab() == "sell: Nothing to post in your bags., yours: 4× Greater Eternal Essence", "on Sell under the professions, and there alone: " .. sellTab())
check(#T.StockAdvice(5) == 0, "nor in the advice on the stock")
local hero = ns.Home.Hero()
check(hero.item ~= GREATER and not has(hero.title, "Greater"), "nor in the one next step: " .. tostring(hero.title))
hold({}, { [GREATER] = 4 })
plan(4)
for _, b in ipairs(ns.Errands.BankNeeds()) do check(b.i ~= GREATER, "nor taken out of the bank to sell") end
-- One more than the path takes: that one, the same everywhere.
hold({ [GREATER] = 5 })
plan(5)
local s = S.PlanStep()
check(s and s.n == 1 and s.v == 1000, "the plan's step sells the one left over: " .. tostring(s and s.n) .. " " .. tostring(s and s.v))
check(S.ToSell().n == 1 and S.ToSell().gold > 0, "one thing to post on the day's list")
check(sellTab() == "sell: 1× Greater Eternal Essence", "one line on Sell too: " .. sellTab())
check(T.panes.sell.posts.title:GetText():find("To post · price and minimum", 1, true) ~= nil, "its title says what the two prices are: " .. tostring(T.panes.sell.posts.title:GetText()))
local notes = table.concat(T.Item(GREATER).notes, " ")
check(has(notes, "To sell: 1 at") and not has(notes, "Sell all of them"), "the item's page too: " .. notes)
local advice = T.StockAdvice(5)
check(#advice == 1 and has(advice[1][1], "1× Greater") and not has(table.concat(advice[1][4], " "), "Sell all"), "the advice says the same units: " .. tostring(advice[1] and advice[1][1]))
hold({}, { [GREATER] = 5 })
plan(5)
local out
for _, b in ipairs(ns.Errands.BankNeeds()) do if b.i == GREATER then out = b end end
check(out and out.n == 1, "from the bank, that one: " .. tostring(out and out.n))
AzerothCapitalAppData = nil

-- Split as the path said, those bought no more: the app's file still says
-- what was held at its export.
hold({ [GREATER] = 5 })
app({ step({ lesser(10) }) })
hold({ [GREATER] = 1, [LESSER] = 12 })
check(buys()[LESSER] == nil, "four Greater split since: nothing to buy: " .. tostring(buys()[LESSER]))
hold({ [LESSER] = 6 })
check(buys()[LESSER] == 4, "two of them: the rest is bought: " .. tostring(buys()[LESSER]))
-- An app that counted them given (its list has no line for them), and they
-- were sold since: bought at the price here.
hold({})
app({ step({ lesser(10) }) }, nil, {})
check(buys()[LESSER] == 10, "sold since: bought after all: " .. tostring(buys()[LESSER]))

io.write(string.format("sell and buy tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
