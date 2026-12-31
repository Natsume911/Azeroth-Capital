-- The network's window and the line under the trade window (OrdersUI.lua),
-- with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_orders_ui.lua
--
-- What the window shows for each state of an order, its buttons (one just
-- changed by the other side does not take the click), the talks, the links;
-- and the trade: what was agreed beside what is there, the materials put in
-- by a click, the order closed by the trade that went through.

package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then passed = passed + 1 else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end
local function eq(a, b, msg) check(a == b, msg .. " (" .. tostring(a) .. " / " .. tostring(b) .. ")") end
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
ns.SetLanguage("en")

local G = 10000
local ELIXIR, HERB, VIAL, CAST, RING = 3390, 2447, 3371, 11448, 13898
local now, clock = 1765000000, 100
mock.now = now
function GetTime() return clock end
local function pass(s) clock, now = clock + s, now + s mock.now = now end

-- The network on, with what it sends kept here.
local N, O, U, A = ns.Network, ns.Orders, ns.OrdersUI, ns.Artisans
local sent = {}
ns.db.settings.network = true
N.state = "channel"
N.ChannelNumber = function() return 5 end
N.To = function(name, text, done) sent[#sent + 1] = { name, text } if done then done(true) end return true end
N.Back = function(name, text) sent[#sent + 1] = { name, text } return true end
O.ACK = 0
local later = {}
C_Timer.After = function(_, f) later[#later + 1] = f end
local function settle() local l = later later = {} for _, f in ipairs(l) do f() end end

ns.db.schematics[CAST] = { name = "Elixir of Agility", prof = "Alchimia", out = ELIXIR, min = 1, max = 1, r = { { HERB, 2 }, { VIAL, 1 } } }
ns.db.schematics[RING] = { name = "Enchant Weapon - Fiery Weapon", prof = "Incantamento", r = { { HERB, 4 } } }
A.Forget = A.ForgetKnown()
local value = { cost = 8 * G, auction = 12 * G }
A.Price = function(e)
	if e.spell == RING then return { m = { all = true, parts = {}, missing = {} }, cost = 5 * G, way = "only" } end
	return { m = { all = value.all, parts = {}, missing = value.all and {} or { { i = HERB, name = "Peacebloom" } } }, cost = value.cost, out = ELIXIR, units = 1, auction = value.auction, room = value.auction - value.cost, way = "make" }
end
A.Own = function() return { "Liraen" }, true end
local flashed = {}
ns.Flash = function(t) flashed[#flashed + 1] = t end

local function labels(s) local o = {} for i, b in ipairs(s and s.buttons or {}) do o[i] = b.label end return table.concat(o, " | ") end
local function click(s, label) for _, b in ipairs(s.buttons) do if b.label == label then b.click() return true end end return false end

-- ------------------------------------------------------------ the window

check(not U.Showing(O.ALL), "closed at first")
ns.Command("chat")
check(U.frame and U.frame:IsShown() and U.who == O.ALL, "/ac chat opens it on everybody's room")
check(U.Strip(O.ALL) == nil and has(U.Empty(O.ALL), "you send the line, with Enter"), "the room, empty: what it is")
local drawn = {}
U.frame.lines.AddMessage = function(_, text) drawn[#drawn + 1] = text end
U.frame.lines.Clear = function() drawn = {} end
mock.fire("CHAT_MSG_CHANNEL", "hello there", "Varek Stone", "", "5. AzCapNet", "", "", 0, 5, "AzCapNet", 0, 41, "Player-1403-0000AAAA")
settle()
check(#drawn == 1 and has(drawn[1], "|Hplayer:Varek Stone:41:CHANNEL:5|h[Varek Stone]|h") and has(drawn[1], "hello there"), "a line, with the name to click: " .. tostring(drawn[1]))
eq(O.Unread(), 0, "read as it comes, with the window on it")
eq(U.Rows()[1].who, O.ALL, "everybody first")

-- The game's own menu on a name, its own answer to a thing's link.
local menus, refs = {}, {}
FriendsFrame_ShowDropdown = function(...) menus[#menus + 1] = { ... } end
SetItemRef = function(...) refs[#refs + 1] = { ... } end
U.OnLink("player:Varek Stone:41:CHANNEL:5", "[Varek Stone]", "RightButton")
check(#menus == 1 and menus[1][1] == "Varek Stone" and menus[1][3] == 41 and menus[1][4] == "CHANNEL", "right click on a name: the game's menu, with the line to report")
U.OnLink("item:2447::::", "[Peacebloom]", "LeftButton")
check(#refs == 1 and refs[1][1] == "item:2447::::", "a thing's link: the game's window")
U.OnLink("player:Varek Stone:41:CHANNEL:5", "[Varek Stone]", "LeftButton")
check(U.who == "Varek Stone" and U.Strip("Varek Stone") == nil, "a click on a name: the talk with them")
FriendsFrame_ShowDropdown = nil
check(U.OnLink("player:Varek Stone:41:CHANNEL:5", "[Varek Stone]", "RightButton") == false, "(a client without that menu)")

-- A draft, from the crafter's name.
O.Open("Varek Stone", { spell = CAST, name = "Elixir of Agility" })
local s = U.Strip("Varek Stone")
check(s.draft and s.title == "Order: Elixir of Agility" and s.item == ELIXIR, "the order ready")
eq(s.side, "materials: theirs", "without the materials, theirs")
eq(s.fee, ns.Coins(0.75 * G), "a fair fee")
eq(labels(s), "Send the order | Never mind", "its buttons")
check(s.tone == "good" and has(s.text, "already made"), "what it comes to, beside what it costs made: " .. tostring(s.text))
O.DraftSide(s.draft)
s = U.Strip("Varek Stone")
eq(labels(s), "Send the order | Find the materials | Never mind", "one's own materials, not all held: where to find them")
value.all = true
eq(labels(U.Strip("Varek Stone")), "Send the order | Never mind", "all held: nothing to find")
value.auction = 7 * G
s = U.Strip("Varek Stone")
check(s.tone == "bad" and has(s.text, "already made, the auction house asks " .. ns.Coins(7 * G)), "dearer than made: said")
value.auction = 12 * G
click(U.Strip("Varek Stone"), "Send the order")
settle()
local o = O.List("Varek Stone")[1]
check(o and o.lost and sent[#sent][1] == "Varek Stone" and sent[#sent][2]:match("^O%d+;11448;1;b;7500;%d+$"), "sent: " .. tostring(sent[#sent][2]))
eq(labels(U.Strip("Varek Stone")), "Whisper them | Withdraw", "no answer from their copy: write to them")
O.Heard("Varek Stone", { op = "R", id = o.id, code = "r" })
eq(labels(U.Strip("Varek Stone")), "Withdraw", "(it came late)")
O.Heard("Varek Stone", { op = "P", id = o.id, pay = 2 * G })
eq(labels(U.Strip("Varek Stone")), "Agree to " .. ns.Coins(2 * G) .. " | No", "another price: the button says it")

-- The strip changed by the other side: a click on its way does not count.
settle()
U.frame.strip.buttons[1]:Click()
check(o.state == "price", "a price just come takes no click meant for something else")
pass(2)
U.frame.strip.buttons[1]:Click()
check(o.state == "yes" and o.pay == 2 * G and sent[#sent][2]:match("^Y%d+;20000;"), "a moment later it does")
settle()
s = U.Strip("Varek Stone")
eq(labels(s), "Done | Call it off", "agreed")
O.Heard("Varek Stone", { op = "S", id = o.id, k = O.HERE, map = 1453, x = 550, y = 612 })
C_Map = C_Map or {}
local info = C_Map.GetMapInfo
C_Map.GetMapInfo = function(id) return id == 1453 and { name = "Stormwind City" } or info and info(id) end
O.Heard("Varek Stone", { op = "S", id = o.id, k = O.HERE, map = 1453, x = 550, y = 612 })
local went
ns.Places.Go = function(p) went = p end
s = U.Strip("Varek Stone")
eq(labels(s), "Take me there | Done | Call it off", "where they are")
click(s, "Take me there")
check(went and went.map == 1453 and went.x == 55 and went.y == 61.2 and went.n == "Varek Stone", "the way there")
settle()
check(U.frame.phrases[1]:IsShown() and U.frame.phrases[1]:GetText() == "On my way", "the phrases")
pass(2)
U.frame.phrases[1]:Click()
check(sent[#sent][2]:match("^S%d+;1;0;0;0$"), "a click says one")

-- An order that comes: accept, another price, no.
ns.db.crafters = nil
O.Heard("Mira Dale", { op = "O", id = 7, spell = CAST, n = 2, side = "c", pay = 20 * G, map = 1453 })
settle()
local rows = U.Rows()
check(rows[2].who == "Mira Dale" or rows[3].who == "Mira Dale", "in the list")
local mira = O.List("Mira Dale")[1]
check(mira and sent[#sent][2] == "R7;r", "kept, and said to have come")
s = U.Strip("Mira Dale")
check(s.title == "Wants: 2 × Elixir of Agility" and s.terms == "your materials, " .. ns.Coins(20 * G) .. " in all", "what, and on what terms")
eq(s.text, "Your materials are worth " .. ns.Coins(16 * G) .. ": you keep " .. ns.Coins(4 * G) .. ".", "what is left")
eq(labels(s), "Accept | Another price | No", "the answers")
U.Select("Mira Dale")
click(s, "Another price")
s = U.Strip("Mira Dale")
check(s.counter and s.fee == ns.Coins(25 * G) and labels(s) == "Ask this | Back", "another price, by steps")
click(s, "Back")
check(U.Strip("Mira Dale").counter == nil, "back")
click(U.Strip("Mira Dale"), "Another price")
settle()
U.frame.strip.fee.more:Click()
settle()
eq(U.counter.pay, 30 * G, "a step more")
click(U.Strip("Mira Dale"), "Ask this")
check(mira.state == "price" and mira.ask == 30 * G and labels(U.Strip("Mira Dale")) == "Withdraw", "asked")
O.Heard("Mira Dale", { op = "Y", id = 7, pay = 30 * G, map = 0 })
eq(mira.state, "yes", "and agreed")
-- Two open with the same player: one at a time.
O.Heard("Mira Dale", { op = "O", id = 8, spell = RING, n = 1, side = "b", pay = 3 * G, map = 0 })
s = U.Strip("Mira Dale")
check(s.next and has(s.title, "/2") and s.order.id == 8, "two orders with them: the one that waits for an answer first")
local first = s.order
settle()
U.frame.strip.more:Click()
settle()
check(U.Strip("Mira Dale").order ~= first, "the other one, by its button")
-- Everything in Italian too, and in every style.
ns.SetLanguage("it")
for _, x in ipairs(U.Rows()) do U.Select(x.who) end
check(has(U.Strip("Mira Dale").title, "Vuole: "), "in Italian")
ns.SetLanguage("en")

-- The Crafters page shows them.
local lines, title = ns.ArtisansUI.AskLines(8)
check(has(title, "Looking for you · 3") and has(lines[1][1] .. lines[2][1] .. lines[3][1], "Order from Mira Dale"), "the open orders on the Crafters page: " .. title)
lines[1][5]()
check(U.frame:IsShown(), "a click opens it")
U.Toggle()
check(not U.frame:IsShown(), "closed")
O.Heard("Mira Dale", { op = "S", id = 7, k = 1, map = 0, x = 0, y = 0 })
eq(O.Unread("Mira Dale"), 1, "closed, what comes waits to be read")
ns.News.ACTIONS.orders()
check(U.frame:IsShown() and U.who == "Mira Dale" and O.Unread() == 0, "the news opens the window on it")

-- ------------------------------------------------------- the trade window

-- Mira pays 30g for two elixirs, my materials.
eq(ns.Services.Same("Mira Dale", "Mira"), true, "a name with and without the surname")
eq(ns.Services.Same("Mira Dale", "Mira Hill"), false, "another surname, another player")
eq(ns.Services.Same("Mira Dale-Realm", "Mira Dale"), true, "the realm does not count")
O.Refuse(O.List("Mira Dale")[1].id == 8 and O.List("Mira Dale")[1] or O.List("Mira Dale")[2])
local put, cursor = {}, nil
mock.containers[0] = { { itemID = ELIXIR, stackCount = 5 }, { itemID = HERB, stackCount = 20 }, { itemID = HERB, stackCount = 1 }, { itemID = VIAL, stackCount = 9 }, { itemID = ELIXIR, stackCount = 1, isBound = true } }
mock.containers[1], mock.containers[5] = {}, {}
C_Container.PickupContainerItem = function(b, sl) cursor = { mock.containers[b][sl].itemID, mock.containers[b][sl].stackCount } end
C_Container.SplitContainerItem = function(b, sl, n) cursor = { mock.containers[b][sl].itemID, n } end
function CursorHasItem() return cursor ~= nil end
function ClearCursor() cursor = nil end
function ClickTradeButton(i)
	put[#put + 1] = { i, cursor[1], cursor[2] }
	mock.trade.player[i] = { id = cursor[1], n = cursor[2] }
	cursor = nil
end
local realName = UnitName
function UnitName(unit) if unit == "NPC" and mock.npc then return mock.npc.name, mock.npc.surname end return realName(unit) end
local function trade(name, surname) mock.npc = { guid = "Player-1403-00000BBB", name = name, surname = surname } mock.trade.target, mock.trade.player, mock.trade.targetMoney, mock.trade.playerMoney = {}, {}, 0, 0 mock.fire("TRADE_SHOW") end
local function text() return U.tradeFrame and U.tradeFrame:IsShown() and U.tradeFrame.text:GetText() or nil end

trade("Somebody", "Else")
check(text() == nil, "a trade with another player: nothing of the orders")
mock.fire("TRADE_CLOSED")
trade("Mira", "Dale")
check(has(text(), "Order: 2 × Elixir of Agility"), "what was agreed, under the trade: " .. tostring(text()))
check(U.tradeFrame.put:IsShown() and U.tradeFrame.put:GetText() == "Put the item in", "the thing to put in")
U.tradeFrame.put:Click()
check(#put == 1 and put[1][2] == ELIXIR and put[1][3] == 2, "a click: two of the five")
U.tradeFrame.put:Click()
mock.fire("BAG_UPDATE_DELAYED")
check(#put == 1 and not U.tradeFrame.put:IsShown(), "a second click, before the trade says what is in it, puts nothing")
pass(2)
mock.fire("TRADE_PLAYER_ITEM_CHANGED", 1)
check(not U.tradeFrame.put:IsShown() and has(text(), "They owe you " .. ns.Coins(30 * G)), "then what they owe")
mock.trade.targetMoney = 10 * G
mock.fire("TRADE_MONEY_CHANGED")
check(has(text(), "there is " .. ns.Coins(10 * G)) and has(text(), ns.Theme.Hex("loss")), "too little: in red")
mock.trade.targetMoney = 30 * G
mock.fire("TRADE_MONEY_CHANGED")
check(has(text(), "They pay you " .. ns.Coins(30 * G) .. ", as agreed"), "all of it: " .. tostring(text()))
eq(#mock.chatSent, 0, "nothing said by itself")
mock.fire("TRADE_ACCEPT_UPDATE", 1, 1)
mock.fire("UI_INFO_MESSAGE", 1, ERR_TRADE_COMPLETE)
mock.fire("TRADE_CLOSED")
check(mira.state == "done" and sent[#sent][2] == "R7;d", "the trade that went through closes the order")
check(text() == nil, "and the line goes")

-- I buy from Varek: my materials first, then the elixir.
eq(o.state, "yes", "the order with Varek is open")
put = {}
pass(2)
trade("Varek", "Stone")
check(U.tradeFrame.put:GetText() == "Put the materials in" and has(text(), "to put in"), "my materials to give")
U.tradeFrame.put:Click()
eq(#put, 2, "both, in two slots")
check(put[1][2] == HERB and put[1][3] == 2 and put[2][2] == VIAL and put[2][3] == 1, "the herbs from the stack that is enough, and the vial")
mock.fire("TRADE_PLAYER_ITEM_CHANGED", 1)
check(not U.tradeFrame.put:IsShown(), "nothing more to put in")
check(has(text(), "nothing comes back in this trade"), "giving, with nothing coming back: said")
mock.trade.playerMoney = 1 * G
mock.fire("TRADE_MONEY_CHANGED")
check(has(text(), "what you ordered is not there yet"), "nor is money put in for nothing")
mock.trade.playerMoney = 0
mock.fire("TRADE_ACCEPT_UPDATE", 1, 1)
mock.fire("UI_INFO_MESSAGE", 1, ERR_TRADE_COMPLETE)
mock.fire("TRADE_CLOSED")
check(o.state == "yes" and o.given, "the materials given: the order goes on")
eq(O.Where(o).text, "They have your materials: the thing is still to come.", "in words")
pass(2)
trade("Varek")
check(not has(text(), "nothing comes back") and not U.tradeFrame.put:IsShown(), "(by the first name alone) nothing more to give")
mock.trade.target[1] = { id = ELIXIR, n = 1 }
mock.trade.playerMoney = 5 * G
mock.fire("TRADE_TARGET_ITEM_CHANGED", 1)
check(has(text(), "is in the trade") and has(text(), "more than the " .. ns.Coins(2 * G) .. " to pay"), "too much money: said")
mock.trade.playerMoney = 2 * G
mock.fire("TRADE_MONEY_CHANGED")
check(has(text(), "You pay " .. ns.Coins(2 * G) .. ", as agreed"), "right: " .. tostring(text()))
-- In as few slots as it takes: 23 of 20 + 5 + 1 are three stacks at most.
do
	local bags, there = mock.containers[0], mock.trade.player
	mock.containers[0] = { { itemID = HERB, stackCount = 5 }, { itemID = HERB, stackCount = 1 }, { itemID = HERB, stackCount = 20 }, { itemID = HERB, stackCount = 20, locked = true } }
	mock.trade.player, put = {}, {}
	eq(O.Put({ { HERB, 23 } }), 2, "the large one whole, the rest from the one that is enough")
	check(put[1][3] == 20 and put[2][3] == 3, "twenty and three")
	mock.trade.player = { { id = 1, n = 1 }, { id = 1, n = 1 }, { id = 1, n = 1 }, { id = 1, n = 1 }, { id = 1, n = 1 } }
	eq(O.Put({ { HERB, 26 } }), 1, "one slot free: one stack")
	local click = ClickTradeButton
	ClickTradeButton = function() end
	mock.trade.player = {}
	check(O.Put({ { HERB, 1 } }) == 0 and cursor == nil, "not taken by the trade: back in the bags")
	ClickTradeButton = click
	mock.containers[0], mock.trade.player = bags, there
end
-- A trade that fails closes nothing.
mock.fire("UI_ERROR_MESSAGE", 1, ERR_TRADE_CANCELLED)
mock.fire("TRADE_CLOSED")
eq(o.state, "yes", "called off: the order stays")
trade("Varek", "Stone")
mock.trade.target[1], mock.trade.playerMoney = { id = ELIXIR, n = 1 }, 2 * G
mock.fire("TRADE_TARGET_ITEM_CHANGED", 1)
mock.fire("TRADE_ACCEPT_UPDATE", 1, 1)
mock.fire("UI_INFO_MESSAGE", 1, ERR_TRADE_COMPLETE)
mock.fire("TRADE_CLOSED")
eq(o.state, "done", "handed over: done")
check(labels(U.Strip("Varek Stone")) == "Order again", "and it can be ordered again")

-- The game refuses the addon's hand once: it is not tried again.
O.Heard("Mira Dale", { op = "O", id = 9, spell = CAST, n = 1, side = "c", pay = 20 * G, map = 0 })
O.Accept(O.List("Mira Dale")[1])
trade("Mira", "Dale")
check(U.tradeFrame.put:IsShown(), "to put in")
TradeFrame = CreateFrame("Frame")
mock.fire("ADDON_ACTION_BLOCKED", "AzerothCapital", "UNKNOWN()")
check(O.noPut == true, "blocked by the game: known")
mock.fire("TRADE_PLAYER_ITEM_CHANGED", 1)
check(not U.tradeFrame.put:IsShown() and O.Put({ { ELIXIR, 1 } }) == 0, "no button any more")
mock.fire("TRADE_CLOSED")
mock.expectErrors("blocked: UNKNOWN()")
do
	local found
	for _, e in ipairs(ns.News.Items(20)) do if has(ns.News.Text(e), "blocked an action") then found = ns.News.Text(e) end end
	check(found and has(found, "you put the materials in yourself") and not has(found, "materials (back on") and has(found, "). At the trade"), "said for what it is: " .. tostring(found))
end
O.noPut = nil
-- An enchant: nothing is handed over, the enchant on their thing is it.
O.Refuse(O.List("Mira Dale")[1])
O.Heard("Mira Dale", { op = "O", id = 10, spell = RING, n = 1, side = "b", pay = 3 * G, map = 0 })
local ench = O.List("Mira Dale")[1]
O.Accept(ench)
TradeFrame = nil
trade("Mira", "Dale")
check(has(text(), "Their materials: 4 "), "an enchant: their materials: " .. tostring(text()))
mock.trade.target[1], mock.trade.target[7], mock.trade.targetMoney = { id = HERB, n = 4 }, { id = 4368, n = 1, ench = "Fiery Weapon" }, 3 * G
mock.fire("TRADE_TARGET_ITEM_CHANGED", 7)
check(has(text(), "all there") and has(text(), "as agreed"), "all there, and paid: " .. tostring(text()))
mock.fire("TRADE_ACCEPT_UPDATE", 1, 1)
mock.fire("UI_INFO_MESSAGE", 1, ERR_TRADE_COMPLETE)
mock.fire("TRADE_CLOSED")
eq(ench.state, "done", "done with the trade")

-- Another enchant than the one ordered: the crafter's spell says it, and
-- the order stays.
local S = ns.Services
local function closed(cast)
	if S.trade then S.trade.cast = cast end
	mock.fire("TRADE_ACCEPT_UPDATE", 1, 1)
	mock.fire("UI_INFO_MESSAGE", 1, ERR_TRADE_COMPLETE)
	mock.fire("TRADE_CLOSED")
	pass(5)
end
local function order(who, id, spell, side, pay, n)
	O.Heard(who, { op = "O", id = id, spell = spell, n = n or 1, side = side, pay = pay, map = 0 })
	local x
	for _, y in ipairs(O.List(who)) do if y.id == id then x = y end end
	if x then O.Accept(x) end
	return x
end
local AGILITY = 13620
ns.db.schematics[AGILITY] = { name = "Enchant Gloves - Fiery Weapon", prof = "Incantamento", r = { { VIAL, 1 } } }
ench = order("Mira Dale", 11, RING, "c", 3 * G)
trade("Mira", "Dale")
mock.trade.target[7], mock.trade.targetMoney = { id = 4368, n = 1, ench = "Fiery Weapon" }, 3 * G
mock.fire("TRADE_TARGET_ITEM_CHANGED", 7)
closed(AGILITY)
check(ench.state == "yes" and ench.paid == 3 * G, "another spell than the one ordered: the order stays, what was paid is known")
trade("Mira", "Dale")
check(has(text(), "They have paid you already"), "and it says so: " .. tostring(text()))
closed(RING)
eq(ench.state, "yes", "the spell cast, and nothing of theirs there to take it: not done")
trade("Mira", "Dale")
mock.trade.target[7] = { id = 4368, n = 1 }
mock.fire("TRADE_TARGET_ITEM_CHANGED", 7)
closed(RING)
eq(ench.state, "done", "the spell ordered closes it, whatever the window calls it")
check(order("Mira Dale", 12, RING, "c", 3 * G, 2) == nil and sent[#sent][2] == "R12;u", "two enchants in one order: not taken")
-- On the buyer's side the window's name says it, or the buyer does.
O.Open("Varek Stone", { spell = RING, name = "Enchant Weapon - Fiery Weapon" })
s = U.Strip("Varek Stone")
O.DraftN(s.draft, 1)
check(s.draft.n == 1, "an enchant is ordered one at a time")
if s.draft.side == "b" then O.DraftSide(s.draft) end
click(s, "Send the order")
check(O.drafts["Varek Stone"] and has(flashed[#flashed], "The price has changed"), "the price is another than the one on the button: not sent")
s = U.Strip("Varek Stone")
local fee = O.Quote(s.draft).pay
click(s, "Send the order")
local mine = O.List("Varek Stone")[1]
O.Heard("Varek Stone", { op = "Y", id = mine.id, pay = mine.pay, map = 0 })
trade("Varek", "Stone")
mock.trade.player[7] = { id = 4368, n = 1 }
mock.trade.playerMoney = fee
mock.fire("TRADE_MONEY_CHANGED")
check(has(text(), "what you ordered is not there yet"), "money for an enchant that is not there: said: " .. tostring(text()))
mock.trade.player[7].ench = "+5 Agility"
mock.fire("TRADE_PLAYER_ITEM_CHANGED", 7)
check(has(text(), "On your item: “+5 Agility”. Check") and not has(text(), "is in the trade"), "an enchant that cannot be told: shown, the buyer checks")
closed()
check(mine.state == "yes" and mine.look and has(O.Where(mine).text, "press “Done”"), "and it is the buyer who says it is done")
O.Refuse(mine)

-- Paid before, handed over in more than one trade.
local many = order("Mira Dale", 13, CAST, "b", 5 * G, 3)
trade("Mira", "Dale")
mock.trade.target[1], mock.trade.targetMoney = { id = HERB, n = 4 }, 5 * G
mock.fire("TRADE_TARGET_ITEM_CHANGED", 1)
check(has(text(), "Their materials: 2 ") and has(text(), "3 "), "part of the materials: what is missing: " .. tostring(text()))
closed()
check(many.paid == 5 * G and not many.given and many.moved[HERB] == 4, "kept")
trade("Mira", "Dale")
check(has(text(), "Their materials: 2 ") and has(text(), "paid you already"), "the rest, and nothing more to pay: " .. tostring(text()))
mock.trade.target[1], mock.trade.target[2] = { id = HERB, n = 2 }, { id = VIAL, n = 3 }
mock.fire("TRADE_TARGET_ITEM_CHANGED", 2)
check(has(text(), "all there"), "with what came before, all there")
closed()
check(many.given and many.state == "yes", "the materials are all given")
trade("Mira", "Dale")
check(U.tradeFrame.put:IsShown() and U.tradeFrame.put.list[1][2] == 3, "three to put in")
mock.trade.player[1] = { id = ELIXIR, n = 2 }
mock.fire("TRADE_PLAYER_ITEM_CHANGED", 1)
closed()
check(many.state == "yes" and many.had == 2, "two of three handed over: it goes on")
trade("Mira", "Dale")
eq(U.tradeFrame.put.list and U.tradeFrame.put.list[1][2], 1, "one to go")
mock.trade.player[1] = { id = ELIXIR, n = 4 }
mock.fire("TRADE_PLAYER_ITEM_CHANGED", 1)
check(has(text(), "More than agreed: 3 "), "more than the one: said: " .. tostring(text()))
mock.trade.player[1] = { id = ELIXIR, n = 1 }
mock.fire("TRADE_PLAYER_ITEM_CHANGED", 1)
closed()
eq(many.state, "done", "all three: done")

-- The crafters' page: what is owed first, in the row itself.
do
	O.Heard("Odo Marsh", { op = "O", id = 901, spell = CAST, n = 1, side = "c", pay = 20 * G, map = 0 })
	local x = O.List("Odo Marsh")[1]
	O.Accept(x)
	O.Heard("Vera Knoll", { op = "O", id = 902, spell = CAST, n = 1, side = "c", pay = 5 * G, map = 0 })
	trade("Odo", "Marsh")
	mock.trade.player[1] = { id = ELIXIR, n = 1 }
	mock.fire("TRADE_PLAYER_ITEM_CHANGED", 1)
	closed()
	eq(x.state, "yes", "handed over, not paid: open")
	local lines = ns.ArtisansUI.AskLines(12)
	check(has(lines[1][1], "Odo Marsh · ") and has(lines[1][1], "they still owe you " .. ns.Coins(20 * G)), "first on the page, and what: " .. lines[1][1])
	local opened
	local show = O.Show
	O.Show = function(who) opened = who end
	lines[1][5]()
	O.Show = show
	eq(opened, "Odo Marsh", "a click opens the order")
	check(lines[1][6] == nil and O.Settled(x) == false, "one still open is not taken off so")
	-- Closed with something of theirs still here: it stays on the page.
	O.Heard("Tessa Vale", { op = "O", id = 903, spell = CAST, n = 1, side = "b", pay = 5 * G, map = 0 })
	local y = O.List("Tessa Vale")[1]
	O.Accept(y)
	trade("Tessa", "Vale")
	mock.trade.target[1] = { id = HERB, n = 1 }
	mock.fire("TRADE_TARGET_ITEM_CHANGED", 1)
	closed()
	O.Refuse(y)
	local row
	for _, l in ipairs(ns.ArtisansUI.AskLines(12)) do if has(l[1], "Tessa Vale") then row = l end end
	check(row and has(row[1], "you had, of theirs: 1 ") and row[2] == "", "called off with their herb here: still on the page: " .. tostring(row and row[1]))
	row[6]()
	eq(#O.List("Tessa Vale"), 0, "given back: a right click takes it off")
	O.Done(x)
	O.Refuse(O.List("Vera Knoll")[1])
end

-- Two agreed with one player: the one what is in the trade belongs to.
local older, newer = order("Mira Dale", 14, CAST, "c", 20 * G), nil
pass(60)
newer = order("Mira Dale", 15, RING, "c", 6 * G)
U.Toggle()
trade("Mira", "Dale")
check(has(text(), "Order: Elixir of Agility"), "nothing there: the first agreed")
mock.trade.target[7] = { id = 4368, n = 1, ench = "Fiery Weapon" }
mock.trade.targetMoney = 6 * G
mock.fire("TRADE_TARGET_ITEM_CHANGED", 7)
check(has(text(), "Order: Enchant Weapon") and has(text(), "as agreed"), "an enchant there: that order: " .. tostring(text()))
closed(RING)
check(newer.state == "done" and older.state == "yes", "and that one is done, not the other")
-- By the first name alone: what was agreed, and no hand.
trade("Mira")
check(has(text(), "Order: Elixir") and not U.tradeFrame.put:IsShown(), "a name without the surname: nothing is offered")
mock.fire("TRADE_CLOSED")
trade("Mira", "Dale")
check(U.tradeFrame.put:IsShown(), "(with it, it is)")
mock.fire("TRADE_CLOSED")
trade("Mira")
mock.trade.player[1] = { id = ELIXIR, n = 1 }
mock.fire("TRADE_PLAYER_ITEM_CHANGED", 1)
closed()
check(older.state == "yes" and not older.had, "nor is another player's trade counted for theirs")
-- Called off while the trade is open: the line goes, and its button.
trade("Mira", "Dale")
O.Heard("Mira Dale", { op = "R", id = older.id, code = "x" })
check(older.state == "off" and text() == nil, "called off during the trade: the line goes")
put = {}
U.tradeFrame.put:Click()
eq(#put, 0, "and a click puts nothing")
mock.fire("TRADE_CLOSED")

-- Several orders with one player, one trade.
do
	local BREW, BOLT = 11450, 2996
	ns.db.schematics[BREW] = { name = "Brew of Two", prof = "Alchimia", out = BOLT, min = 1, max = 1, r = { { HERB, 3 } } }
	local price = A.Price
	A.Price = function(e) local p = price(e) if e.spell == BREW then p.out = BOLT end return p end
	local function buy(who, spell, side, fee)
		O.Draft(who, { spell = spell })
		local d = O.drafts[who]
		if d.side ~= side then O.DraftSide(d) end
		d.fee = fee
		local x = O.Send(who)
		O.Heard(who, { op = "Y", id = x.id, pay = x.pay, map = 0 })
		pass(30)
		return x
	end
	-- Mine, two of them: the materials go to the one I look at.
	local a, b = buy("Varek Stone", CAST, "b", 1 * G), buy("Varek Stone", BREW, "b", 2 * G)
	U.Show("Varek Stone")
	U.Select("Varek Stone")
	U.picked = b
	settle()
	U.Draw()
	put = {}
	trade("Varek", "Stone")
	check(has(text(), "Brew of Two") and U.tradeFrame.put:IsShown(), "the line follows the order on the screen")
	U.tradeFrame.put:Click()
	check(#put == 1 and put[1][3] == 3, "its materials: three")
	U.Toggle()
	pass(2)
	mock.fire("TRADE_PLAYER_ITEM_CHANGED", 1)
	closed()
	check(b.given and not a.given and (not a.moved or (a.moved[HERB] or 0) == 0), "they count for that one, with the window closed too")
	-- The thing of one and the materials of the other.
	trade("Varek", "Stone")
	mock.trade.target[1] = { id = BOLT, n = 1 }
	mock.trade.player[1], mock.trade.player[2] = { id = HERB, n = 2 }, { id = VIAL, n = 1 }
	mock.trade.playerMoney = 2 * G
	mock.fire("TRADE_PLAYER_ITEM_CHANGED", 1)
	check(has(text(), "Order: Brew of Two") and has(text(), "You pay " .. ns.Coins(2 * G) .. ", as agreed") and has(text(), "Order: Elixir of Agility"), "both are shown: " .. tostring(text()))
	closed()
	check(b.state == "done" and a.given and a.state == "yes" and not (a.paid and a.paid > 0), "each has its part")
	-- The materials given back.
	trade("Varek", "Stone")
	mock.trade.target[1] = { id = HERB, n = 2 }
	mock.fire("TRADE_TARGET_ITEM_CHANGED", 1)
	closed()
	check(not a.given and a.moved[HERB] == 0 and a.moved[VIAL] == 1, "given back: they count no more")
	trade("Varek", "Stone")
	check(has(text(), "Your materials: 2 ") and not has(text(), "More than agreed"), "and can be put in again")
	mock.fire("TRADE_CLOSED")
	-- An enchant the window names by what it gives, beside an older order.
	local e = buy("Varek Stone", RING, "c", 1 * G)
	trade("Varek", "Stone")
	mock.trade.player[7], mock.trade.playerMoney = { id = 4368, n = 1, ench = "+5 Agility" }, e.pay
	mock.fire("TRADE_PLAYER_ITEM_CHANGED", 7)
	check(has(text(), "On your item") and has(text(), "You pay " .. ns.Coins(e.pay) .. ", as agreed") and not has(text(), "not there yet"), "the money is the enchant's: " .. tostring(text()))
	closed()
	check(e.paid == e.pay and e.look and not (a.paid and a.paid > 0), "and stays with it")
	O.Refuse(a)
	O.Refuse(e)
	-- As the crafter: two things, paid together.
	local c, d = order("Mira Dale", 31, CAST, "c", 20 * G), order("Mira Dale", 32, BREW, "c", 7 * G)
	trade("Mira", "Dale")
	mock.trade.player[1], mock.trade.player[2], mock.trade.targetMoney = { id = ELIXIR, n = 1 }, { id = BOLT, n = 1 }, 25 * G
	mock.fire("TRADE_PLAYER_ITEM_CHANGED", 1)
	check(has(text(), "They owe you " .. ns.Coins(7 * G) .. ": there is " .. ns.Coins(5 * G)), "two short of both: " .. tostring(text()))
	mock.trade.targetMoney = 27 * G
	mock.fire("TRADE_MONEY_CHANGED")
	check(not has(text(), "They owe you"), "both paid")
	closed()
	check(c.state == "done" and d.state == "done", "both done")
	-- Both ways: I owe for one, they owe for the other, one sum of money.
	c, d = order("Mira Dale", 33, CAST, "c", 20 * G), buy("Mira Dale", BREW, "c", 1 * G)
	trade("Mira", "Dale")
	mock.trade.player[1], mock.trade.target[1], mock.trade.targetMoney = { id = ELIXIR, n = 1 }, { id = BOLT, n = 1 }, 20 * G - d.pay
	mock.fire("TRADE_PLAYER_ITEM_CHANGED", 1)
	check(has(text(), "counted together") and not has(text(), "They owe") and not has(text(), "To pay"), "one sum for both: " .. tostring(text()))
	closed()
	check(c.state == "done" and d.state == "done", "both done")
	-- Each paying the whole instead: no sum is taken off.
	c, d = order("Mira Dale", 35, CAST, "c", 20 * G), buy("Mira Dale", BREW, "c", 1 * G)
	U.frame:Hide()
	trade("Mira", "Dale")
	mock.trade.player[1], mock.trade.target[1], mock.trade.targetMoney = { id = ELIXIR, n = 1 }, { id = BOLT, n = 1 }, 20 * G
	mock.fire("TRADE_PLAYER_ITEM_CHANGED", 1)
	check(has(text(), "They pay you " .. ns.Coins(20 * G) .. ", as agreed") and has(text(), "To pay: " .. ns.Coins(d.pay)) and not has(text(), "counted together"), "they paid theirs, I have not: " .. tostring(text()))
	mock.trade.playerMoney = d.pay
	mock.fire("TRADE_MONEY_CHANGED")
	check(has(text(), "They pay you " .. ns.Coins(20 * G) .. ", as agreed") and has(text(), "You pay " .. ns.Coins(d.pay) .. ", as agreed") and not has(text(), "more than"), "both paid whole: " .. tostring(text()))
	closed()
	check(c.state == "done" and c.paid == c.pay and d.state == "done" and d.paid == d.pay, "both done and paid")
	-- Two enchants of one enchanter: its name says which, whatever the window
	-- is on.
	local BOOTS, GLOVES = 13935, 13939
	ns.db.schematics[BOOTS] = { name = "Enchant Boots - Agility", prof = "Incantamento", r = { { VIAL, 1 } } }
	ns.db.schematics[GLOVES] = { name = "Enchant Gloves - Greater Strength", prof = "Incantamento", r = { { VIAL, 2 } } }
	local w, x = buy("Mira Dale", RING, "c", 2 * G), buy("Mira Dale", BOOTS, "c", 5 * G)
	U.Show("Mira Dale")
	U.picked = x
	settle()
	U.Draw()
	trade("Mira", "Dale")
	mock.trade.player[7], mock.trade.playerMoney = { id = 4368, n = 1, ench = "Fiery Weapon" }, w.pay
	mock.fire("TRADE_PLAYER_ITEM_CHANGED", 7)
	check(has(text(), "What you ordered is in the trade") and has(text(), "You pay " .. ns.Coins(w.pay) .. ", as agreed"), "its own name says which: " .. tostring(text()))
	closed()
	check(w.state == "done" and x.state == "yes" and not (x.paid and x.paid > 0), "that one is closed")
	-- Named by what they give, one trade after the other; then the second
	-- ordered done first, told by its price.
	for _, first in ipairs({ 1, 2 }) do
		if first == 2 then x = buy("Mira Dale", BOOTS, "c", 5 * G) end
		local y = buy("Mira Dale", GLOVES, "c", 9 * G)
		U.frame:Hide()
		for k = 1, 2 do
			local z = (k == first) and x or y
			trade("Mira", "Dale")
			mock.trade.player[7], mock.trade.playerMoney = { id = 4368, n = 1, ench = z == x and "+5 Agility" or "+7 Strength" }, z.pay
			mock.fire("TRADE_PLAYER_ITEM_CHANGED", 7)
			check(has(text(), "You pay " .. ns.Coins(z.pay) .. ", as agreed") and not has(text(), "paid already"), "enchant " .. k .. " of order " .. first .. ": " .. tostring(text()))
			closed()
			check(z.look and z.paid == z.pay, "and it is that one's")
		end
		O.Done(x)
		O.Done(y)
	end
	-- As the crafter: the buyer's materials are for the order they fill, not
	-- for the one my window is on.
	c, d = order("Mira Dale", 36, CAST, "b", 2 * G), order("Mira Dale", 37, BREW, "b", 1 * G)
	U.Show("Mira Dale")
	U.picked = c
	settle()
	U.Draw()
	trade("Mira", "Dale")
	mock.trade.target[1] = { id = HERB, n = 3 }
	mock.fire("TRADE_TARGET_ITEM_CHANGED", 1)
	closed()
	check(d.given and not c.given and not (c.moved and (c.moved[HERB] or 0) > 0), "three herbs are the Brew's")
	O.Refuse(c)
	O.Refuse(d)
	-- The same enchant ordered twice (a modified copy): one spell, one done.
	c, d = order("Mira Dale", 38, BOOTS, "c", 5 * G), order("Mira Dale", 39, BOOTS, "c", 5 * G)
	if check(c and d and c.state == "yes" and d.state == "yes", "(two of the same)") ~= false then
		O.Traded("Mira Dale", { items = {}, mine = {}, gave = 0, got = 5 * G, item = true }, BOOTS)
		check((c.state == "done") ~= (d.state == "done"), "one spell closes one order")
	end
	for _, z in ipairs({ c or false, d or false }) do if z and O.IsOpen(z) then O.Refuse(z) end end
	-- More than was agreed, and what is no order's.
	c = order("Mira Dale", 34, CAST, "c", 20 * G)
	trade("Mira", "Dale")
	mock.trade.player[1], mock.trade.player[2], mock.trade.targetMoney = { id = ELIXIR, n = 1 }, { id = VIAL, n = 5 }, 30 * G
	mock.fire("TRADE_PLAYER_ITEM_CHANGED", 1)
	check(has(text(), "They give you " .. ns.Coins(30 * G) .. ": it was " .. ns.Coins(20 * G)) and has(text(), "More than agreed: 5 "), "said for what they are: " .. tostring(text()))
	mock.fire("TRADE_CLOSED")
	-- The things that are all in the trade already are not offered.
	mock.containers[0] = { { itemID = ELIXIR, stackCount = 1, locked = true } }
	trade("Mira", "Dale")
	check(not U.tradeFrame.put:IsShown(), "a locked stack is not held")
	mock.fire("TRADE_CLOSED")
	O.Refuse(c)
	A.Price = price
end

-- ------------------------------------------ what comes while one looks

U.Show("Mira Dale")
O.Close("Mira Dale")
settle()
check(not U.frame.strip:IsShown(), "nothing between them")
pass(5)
O.Heard("Mira Dale", { op = "O", id = 21, spell = CAST, n = 1, side = "c", pay = 20 * G, map = 0 })
settle()
local came = O.List("Mira Dale")[1]
U.frame.strip.buttons[1]:Click()
check(came.state == "new", "an order that appears under the mouse takes no click for a moment")
pass(2)
U.frame.strip.buttons[1]:Click()
eq(came.state, "yes", "then it does")
-- «I am here» adds a button before the others: they wait too.
O.Heard("Mira Dale", { op = "S", id = came.id, k = O.HERE, map = 1453, x = 550, y = 612 })
settle()
eq(U.frame.strip.buttons[2]:GetText(), "Done", "one button more")
U.frame.strip.buttons[2]:Click()
check(came.state == "yes", "a click meant for what was there does nothing")
pass(2)
-- What waits for an answer comes before the draft, and the steps under it
-- do not touch what is hidden.
O.Open("Mira Dale", { spell = RING, name = "Enchant Weapon - Fiery Weapon" })
settle()
local draft, was = O.drafts["Mira Dale"], O.drafts["Mira Dale"].fee
check(U.Strip("Mira Dale").draft == draft, "a draft")
O.Heard("Mira Dale", { op = "O", id = 22, spell = CAST, n = 1, side = "c", pay = 22 * G, map = 0 })
s = U.Strip("Mira Dale")
check(not s.draft and s.order.id == 22, "an order that comes shows, over the draft")
settle()
pass(2)
click(s, "Another price")
settle()
U.frame.strip.fee.more:Click()
settle()
check(draft.fee == was and U.counter.pay == 30 * G, "the steps are the other price's")
click(U.Strip("Mira Dale"), "Ask this")
check(U.Strip("Mira Dale").draft == draft, "answered: the draft again")
click(U.Strip("Mira Dale"), "Never mind")
-- The order gone to with the button stays there, whatever is touched last.
settle()
check(U.view.next, "two open")
local at = U.view.order
U.frame.strip.more:Click()
settle()
local chosen = U.view.order
check(chosen ~= at, "the other")
O.Say(at, 1)
settle()
check(U.view.order == chosen, "and it stays on it")
-- The room, open and quiet: a line shows at once.
U.Select(O.ALL)
pass(100)
mock.fire("CHAT_MSG_CHANNEL", "anyone there", "Varek Stone", "", "5. AzCapNet", "", "", 0, 5, "AzCapNet", 0, 42, "Player-1403-0000AAAA")
settle()
check(not U.frame.empty:IsShown() and O.Unread(O.ALL) == 0, "a line in the room takes the place of the words about it")

-- ------------------------------------------------- the invite, the trade

local traded, invited
function InitiateTrade(unit) traded = unit end
C_PartyInfo = { InviteUnit = function(n) invited = n end }
check(O.Trade("Mira Dale") == false, "not near: no trade")
function UnitName(unit) if unit == "party2" then return "Mira", "Dale" end return realName(unit == "target" and "player" or unit) end
check(O.Trade("Mira Dale") and traded == "party2", "in the group: the trade opens")
O.Invite("Mira Dale")
eq(invited, "Mira Dale", "the invite, by a click")

-- Off: what the window says.
N.state = "off"
ns.db.settings.network = nil
U.Show(O.ALL)
check(has(U.Empty(O.ALL), "The crafters' network is off") and U.frame.write:GetText() == "Turn the network on", "off: how to turn it on")
eq(#mock.chatSent, 0, "the addon wrote nothing in the chat")

io.write(string.format("orders window tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
