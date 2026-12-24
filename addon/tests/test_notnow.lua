-- Tests of «Non adesso» / "Not now" (NotNow.lua): the one action put off
-- with a right click, the next one in its place on the bar and on Today, the
-- way back, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_notnow.lua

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
local L, H, S, N, U, T = ns.NotNow, ns.Home, ns.Session, ns.Never, ns.Hud, ns.Terminal
ns.Welcome.Prices = function() return "scan" end
ns.Welcome.OpenStep = function() return nil end
S.DidToday = function() return true end
mock.player.money = 500000
ns.Touch()

local tasks, list = {}, {}
S.Tasks = function() return tasks end
H.Opportunities = function() return list end
local ranking = H.Ranking
local function deal(id, gold) return { kind = "deal", key = "deal:" .. id, item = id, what = "Bargain " .. id, gold = gold, expected = gold, rate = gold * 12, minutes = 5, cost = 100 } end
local one, two = deal(2447, 5000), deal(765, 4000)

-- ------------------------------------------------ the list's opportunities
list = { one, two }
check(H.Hero().o == one and L.Count() == 0 and L.Offers(H.Hero()) and not L.Offers({ source = "done" }), "the best one first; what can be put off is offered")
check(L.Put(H.Hero()) and H.Hero().o == two and L.Is("deal:2447") and not L.Is("deal:765"), "put off: the next one in its place")
check(L.Put(H.Hero()) and H.Hero().o == nil, "and the next: none of the list")
local hero = H.Hero()
check(hero.kind == "later" and hero.title == "You put the rest off" and hero.button.label == "Show it again", "nothing else left: said so, not «all done»: " .. tostring(hero.title))
local acted = 0
local recap = ns.Recap.Acted
ns.Recap.Acted = function() acted = acted + 1 end
check(H.Press(hero) and L.Count() == 0 and H.Hero().o == one and acted == 0, "its button: everything again, and no step counted as taken")
ns.Recap.Acted = recap
check(#ranking("all", 8) == #ranking("all", 8), "the list itself is untouched")

-- ------------------------------------------------------- the guide's tasks
list = {}
tasks = {
	{ key = "bank", place = "bank", title = "Take 2 items from the bank" },
	{ key = "craft", place = "craft", spell = 2330, n = 5, title = "Craft 5 Minor Healing Potion" },
	{ key = "sell", place = "auction", count = 2, title = "Post 2 items" },
}
check(H.Hero().title == "Take 2 items from the bank" and L.Put(H.Hero()) and H.Hero().title == "Craft 5 Minor Healing Potion", "a guide's task: the next one: " .. H.Hero().title)
check(#S.Card().after == 1, "what comes after leaves it out too")
check(L.Put(H.Hero()) and H.Hero().title == "Post 2 items" and L.Is("recipe:2330"), "the same craft, whoever says it")
L.Clear()
-- At the auction house its own step, passed over too.
S.at = "auction"
check(H.Hero().title == "Post 2 items" and L.Put(H.Hero()) and H.Hero().title ~= "Post 2 items" and L.Is("sell:bags"), "where the player stands: " .. H.Hero().title)
S.at = nil
L.Clear()
-- The bargains to buy: the trip put off, so is each of them.
tasks = { { key = "buy", what = "bargains", place = "auction", count = 2, title = "Buy 2 bargains" } }
S.at = "auction"
check(H.Hero().title == "Buy 2 bargains" and L.Put(H.Hero()) and L.Is("deal:9") and L.Is("carry:9") and not L.Is("craft:9") and not L.Is("sell"), "the trip to buy them: each of them")
S.at = nil
L.Clear()
-- The app's plan, in the list's names; what earns is never hidden with it.
tasks = { { key = "plan", kind = "craft", spell = 2330, place = "craft", title = "Craft 5 Elixir" }, { key = "bank", place = "bank", title = "Take 2 items from the bank" } }
check(H.Hero().title == "Craft 5 Elixir" and L.Put(H.Hero()) and L.Is("craft:2330") and H.Hero().title == "Take 2 items from the bank", "the app's plan's step")
L.Clear()
-- Never the gold waiting, the app's data, the first steps, the farming.
for _, key in ipairs({ "mail", "mailgo", "sync", "other", "nothing", "goal" }) do
	check(L.KeysOf({ source = "guide", next = { task = { key = key } } }) == nil, "never offered: " .. key)
end
check(L.KeysOf({ source = "farming" }) == nil and L.KeysOf({ source = "guide", first = true, next = { task = { key = "professions" } } }) == nil, "nor the farming under way, nor the welcome's steps")
check(L.Put({ source = "farming" }) == false and L.Count() == 0, "and nothing is put off with them")

-- --------------------------------------------------------- a goal's steps
do
	local G = ns.Goal
	local get, steps, text, old = G.Get, G.Steps, G.StepText, S.OldPrices
	S.OldPrices = function() return nil end
	G.Get = function() return { target = 1e6, days = 7, daysLeft = 7, chip = "usual", at = mock.now, minutes = 60 } end
	local acts = {
		{ key = "farm:c1", rep = "hourly", kind = "farm", perHour = 5000, what = "Boars" },
		{ key = "sell", rep = "once", kind = "sell", what = "Post 2 items" },
	}
	local plan = { { place = "farm", keys = { "farm:c1" }, minutes = 20, gold = 2000 }, { place = "auction", keys = { "farm:c1" }, minutes = 0, gold = 0 }, { place = "auction", keys = { "sell", "farm:c1" }, minutes = 2, gold = 900 } }
	G.Steps = function() return { steps = plan, acts = acts } end
	G.StepText = function(s) return s.place .. " " .. table.concat(s.keys, "+") end
	tasks = {}
	hero = H.Hero()
	check(hero.source == "goal" and hero.title == "farm farm:c1" and L.Put(hero), "a goal's first step put off")
	check(H.Hero().title == "auction sell+farm:c1", "its whole trip with it; a trip with something else in it stays: " .. H.Hero().title)
	check(L.Put(H.Hero()) and H.Hero().source ~= "goal" and H.Hero().kind == "later", "all of them: the goal says no step: " .. tostring(H.Hero().title))
	L.Clear()
	check(H.Hero().title == "farm farm:c1", "back")
	-- The item wanted, once its gold is there.
	local bought = ns.Want.Bought
	ns.Want.Bought = function() return false end
	G.Get = function() return { target = 1000, item = 2447, days = 7, daysLeft = 7, chip = "usual", at = mock.now, minutes = 60 } end
	hero = H.Hero()
	check(hero.kind == "want" and L.Put(hero) and H.Hero().kind ~= "want", "the item wanted, not today")
	L.Clear()
	ns.Want.Bought = bought
	G.Get, G.Steps, G.StepText, S.OldPrices = get, steps, text, old
end

-- ------------------------------------------- the menu, the bar, the card
do
	tasks, list = {}, { one, two }
	U.SetOn(true)
	U.Refresh()
	local f = U.frame
	local function right(w) w.OnMouseDown(w, "RightButton") w.OnMouseUp(w, "RightButton") end
	check(f and f:IsShown() and U.hero.o == one, "the bar says the first")
	right(f)
	local menu = AzerothCapitalItemMenu
	check(menu:IsShown() and menu.later:IsShown() and menu.later:GetText() == "Not now" and menu.page:IsShown() and menu.never:IsShown() and not menu.back:IsShown(),
		"a right click on the bar: not now, and the item's own menu")
	menu.later:Click()
	check(not menu:IsShown() and U.hero.o == two, "the bar goes on to the next at once")
	-- Today's card, the same.
	T.ShowTab("today")
	local card = T.panes.today
	check(has(card.guideTitle:GetText(), "Bargain 765"), "Today says the same: " .. tostring(card.guideTitle:GetText()))
	card.hero.OnClick(card.hero, "RightButton")
	check(menu:IsShown() and menu.back:IsShown() and has(menu.back:GetText(), "(1)"), "what was put off, to show again")
	menu.back:Click()
	check(L.Count() == 0 and U.hero.o == one and has(card.guideTitle:GetText(), "Bargain 2447"), "shown again on both")
	-- The rows' own menu is as before.
	N.Menu(2447)
	check(menu:IsShown() and not menu.later:IsShown() and not menu.back:IsShown() and menu.page:IsShown(), "a row's menu: the item's alone")
	menu:Hide()
	-- A step with no item.
	list, tasks = {}, { { key = "bank", place = "bank", title = "Take 2 items from the bank" } }
	ns.Touch()
	U.Refresh()
	right(f)
	check(menu:IsShown() and menu.title:GetText() == "Take 2 items from the bank" and menu.later:IsShown() and not menu.page:IsShown() and not menu.never:IsShown(), "a step with no item: its words, not now")
	menu.close:Click()
	-- Nothing to say: no menu.
	tasks = { { key = "mailgo", place = "mail", title = "You have mail" } }
	ns.Touch()
	U.Refresh()
	right(f)
	check(U.hero.title == "You have mail" and not menu:IsShown(), "gold waiting at the mailbox: nothing to put off")
	-- In Italian.
	ns.SetLanguage("it")
	list, tasks = { one }, {}
	check(L.Hint(H.Hero()) == "Clic destro, «Non adesso»: passo al prossimo.", "its line on hover")
	ns.SetLanguage("en")
end

io.write(string.format("not now tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
