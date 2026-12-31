-- The orders of the crafters' network (Orders.lua) and its window
-- (OrdersUI.lua), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_orders.lua
--
-- Two players and more, each with a copy of the addon (network_world.lua):
-- an order goes, is answered, changes price, is called off, survives a
-- reload; a copy that lies, repeats, floods or does not know the letters
-- changes nothing it should not. Then the chat apart, and the trade window.

local X = dofile("network_world.lua")
local mock, ns, W, newWorld, run, player = X.mock, X.ns, X.W, X.newWorld, X.run, X.player
local check, eq, has, E, count = X.check, X.eq, X.has, X.E, X.count
local VEST, REAPER = X.VEST, X.REAPER
local G, SILVER = 10000, 100
local STORMWIND, IRONFORGE = 1453, 1455

-- What a thing is worth, the same for everybody: 100g of materials, 140g
-- already made.
local function priced(c, o)
	o = o or {}
	c.A.Price = function(e)
		if o.none then return nil end
		return { m = { all = o.all == true, parts = {}, missing = o.all and {} or { { i = 1 } } }, cost = not o.unknown and (o.cost or 100 * G) or nil, out = 900000 + e.spell, units = 1,
			auction = o.auction or 140 * G, room = (o.auction or 140 * G) - (o.cost or 100 * G), way = o.bound and "bound" or "make" }
	end
	c.A.Record = function(spell) return { r = { { 14342, 4 }, { 7078, 2 } }, out = 900000 + spell, min = 1, max = 1 } end
	return c
end
local function last(c, who) local t = c.O.Talk(who) return t and t.lines[#t.lines] and t.lines[#t.lines].text end
local function pair(o)
	newWorld()
	local buyer, tailor = priced(player("Asks Around", {}), o and o.buyer), priced(player("Sews Well", { profs = { tailoring = 300 }, recipes = { VEST } }), o and o.tailor)
	buyer.map, buyer.x, buyer.y, tailor.map, tailor.x, tailor.y = STORMWIND, 55.5, 61.2, IRONFORGE, 24, 75.1
	run(90)
	return buyer, tailor
end
local function wire(from) local o = {} for _, m in ipairs(W.sent) do if m.from == from and not m.text:find("^1[HEQA]") then o[#o + 1] = m end end return o end

-- ------------------------------------------------- an order, to the end

do
	local buyer, tailor = pair({ buyer = { all = true } })
	buyer.N.Ask(E(VEST))
	run(10)
	check(buyer.O.Send("Sews Well") == nil, "no draft, no order")
	local d = buyer.O.Draft("Sews Well", E(VEST))
	check(d and d.side == "b" and d.n == 1, "a draft, with the materials held")
	eq(d.fee, 10 * G, "a tenth of the materials' worth")
	eq(buyer.O.Quote(d).pay, 10 * G, "the fee alone is paid")
	eq(buyer.O.Quote(d).total, 110 * G, "the whole counts the materials")
	check(not buyer.O.Quote(d).dear, "less than already made")
	buyer.O.DraftFee(d, 1)
	check(d.fee == 12.5 * G, "a step up")
	buyer.O.DraftFee(d, -1)
	buyer.O.DraftFee(d, -1)
	check(d.fee == 8 * G, "and down: no number is typed")
	buyer.O.DraftFee(d, 1)
	local before = #wire("Asks Around")
	local o = buyer.O.Send("Sews Well")
	check(o and o.state == "new" and o.mine and not buyer.O.drafts["Sews Well"], "sent")
	eq(buyer.O.Where(o).text, "Sent.", "on its way")
	run(5)
	local out = wire("Asks Around")
	eq(#out - before, 1, "one message")
	check(out[#out].chat == "WHISPER" and out[#out].target == "Sews Well" and out[#out].text:match("^1O%d+;18456;1;b;100000;1453$"), "to that player only, numbers only: " .. out[#out].text)
	local t = tailor.O.List()[1]
	check(t and t.who == "Asks Around" and t.state == "new" and not t.mine and t.pay == 10 * G and t.map == STORMWIND, "the tailor has it")
	check(o.got and has(buyer.O.Where(o).text, "wait for their answer"), "and the buyer knows it arrived")
	eq(tailor.O.Waiting(), 1, "one to answer")
	eq(tailor.notes[#tailor.notes].text, "An order for you: Truefaith Vestments, " .. ns.Coins(10 * G) .. ".", "said, with no name in the saved news")
	for _, n in ipairs(buyer.notes) do check(not has(n.text, "Sews"), "no name in the buyer's news either") end
	check(tailor.O.Terms(t) == "their materials, a " .. ns.Coins(10 * G) .. " fee" and buyer.O.Terms(o) == "your materials, a " .. ns.Coins(10 * G) .. " fee", "each reads it from their side")
	check(not buyer.O.Accept(o) and not buyer.O.Counter(o, 5 * G), "the buyer cannot accept in the crafter's place")
	check(tailor.O.Accept(t) and t.state == "yes", "accepted, in a click")
	run(5)
	check(o.state == "yes" and o.map == IRONFORGE, "the buyer has the answer, and where")
	eq(buyer.O.Where(o).text, "Agreed. They are in Ironforge.", "in words")
	check(has(buyer.notes[#buyer.notes].text, "Order accepted: Truefaith Vestments"), "and on the screen")
	-- The phrases, each in the reader's language: only a number travels.
	local talked = #wire("Sews Well")
	tailor.O.Say(t, 2)
	run(3)
	eq(last(buyer, "Sews Well"), "Give me five minutes.", "a phrase")
	tailor.O.Say(t, tailor.O.HERE)
	run(3)
	eq(last(buyer, "Sews Well"), "I am here. (Ironforge)", "the place")
	check(o.spot and o.spot.map == IRONFORGE and o.spot.x == 24 and o.spot.y == 75.1, "the point, to be taken there")
	eq(wire("Sews Well")[talked + 1].text:match("^1S%d+;(.*)$"), "2;0;0;0", "the place travels with «I am here» only")
	check(tailor.O.Say(t, 9) == false and tailor.O.Say(t, 0) == false, "no phrase out of the list")
	-- Done.
	check(tailor.O.Done(t) and t.state == "done", "done, for the tailor")
	run(3)
	check(o.state == "yes" and o.theirs and has(buyer.O.Where(o).text, "For them it is done"), "the buyer decides for themselves")
	buyer.O.Done(o)
	eq(buyer.O.Good("Sews Well"), 1, "an order that went well, in the buyer's book only")
	eq(tailor.O.Good("Asks Around"), 0, "(a buyer is not in the book)")
	run(5)
	check(not buyer.O.Say(o, 1) and not buyer.O.Refuse(o) and not buyer.O.Accept(o) and not buyer.O.Done(o), "a closed order takes no more")
	-- Every word on the wire: numbers and codes.
	local strange
	for _, m in ipairs(W.sent) do
		if m.text:match("[^%w;,]") or #m.text > 60 or m.text:match("^1[OYPRS]") and m.chat ~= "WHISPER" then strange = m.text .. " " .. m.chat end
		if m.text:match("^1[OYPRS]") and not tailor.N.Parse(m.text) then strange = "not understood: " .. m.text end
	end
	check(not strange, "only numbers and letters travel, an order to one player only: " .. tostring(strange))
	eq(#mock.chatSent, 0, "no chat line was ever sent by the addon")
end

-- ----------------------------------------- another price, no, called off

do
	local buyer, tailor = pair({ buyer = { all = true } })
	local d = buyer.O.Draft("Sews Well", E(VEST))
	check(buyer.O.DraftSide(d) and d.side == "c", "with the crafter's materials")
	eq(buyer.O.Quote(d).pay, 110 * G, "their worth is in the price")
	buyer.O.DraftN(d, 1)
	eq(buyer.O.Quote(d).pay, 220 * G, "two: twice as much")
	eq(d.fee, 20 * G, "the fee too, until it is touched")
	for _ = 1, 40 do buyer.O.DraftN(d, 1) end
	eq(d.n, buyer.O.CRAFTS, "twenty at most")
	for _ = 1, 40 do buyer.O.DraftN(d, -1) end
	eq(d.n, 1, "one at least")
	local o = buyer.O.Send("Sews Well")
	run(5)
	local t = tailor.O.List()[1]
	eq(tailor.O.Worth(t).text, "Your materials are worth " .. ns.Coins(100 * G) .. ": you keep " .. ns.Coins(10 * G) .. ".", "the crafter sees what is left")
	check(tailor.O.Worth(t, 90 * G).tone == "bad", "and a loss for what it is")
	check(tailor.O.Counter(t, 120 * G) and t.state == "price", "another price")
	run(5)
	check(o.state == "price" and o.ask == 120 * G and o.pay == 110 * G, "asked, not agreed")
	eq(buyer.O.Where(o).text, "They ask " .. ns.Coins(120 * G) .. " instead of " .. ns.Coins(110 * G) .. ".", "in words")
	check(not tailor.O.Accept(t), "the tailor waits")
	-- One other price for an order: what is on the button does not move.
	check(not tailor.O.Counter(t, 200 * G) and t.ask == 120 * G, "another price is asked once")
	tailor.N.To("Asks Around", string.format("P%d;%d", t.id, 200 * G))
	run(5)
	check(o.ask == 120 * G and o.state == "price", "nor does a copy that asks more move it")
	check(not buyer.O.Accept(o, 110 * G) and o.state == "price", "a click on another price than the one here counts for nothing")
	check(buyer.O.Accept(o, 120 * G), "on the one read it does")
	eq(o.pay, 120 * G, "agreed at what was read")
	run(5)
	check(t.state == "yes" and t.pay == 120 * G and o.got, "for both")
	tailor.O.Done(t)
	run(5)
	buyer.O.Done(o)
	o = buyer.O.Send("Sews Well")
	check(o == nil, "no order without a draft")
	buyer, tailor = pair()
	buyer.O.Draft("Sews Well", E(VEST))
	o = buyer.O.Send("Sews Well")
	run(5)
	t = tailor.O.List()[1]
	tailor.O.Counter(t, 121 * G)
	run(5)
	buyer.O.Refuse(o)
	run(5)
	check(o.state == "off" and t.state == "off" and has(tailor.O.Where(t).text, "They called the order off"), "called off by the buyer")
	-- No.
	buyer.O.Draft("Sews Well", E(VEST))
	o = buyer.O.Send("Sews Well")
	run(5)
	tailor.O.Refuse(tailor.O.List()[1])
	run(5)
	check(o.state == "no" and buyer.O.Where(o).text == "They said no.", "no")
	-- Called off after the yes.
	buyer.O.Draft("Sews Well", E(VEST))
	o = buyer.O.Send("Sews Well")
	run(5)
	t = tailor.O.List()[1]
	tailor.O.Accept(t)
	run(5)
	tailor.O.Refuse(t)
	run(5)
	check(o.state == "off" and has(buyer.notes[#buyer.notes].text, "was called off"), "who had a yes is told")
	-- Both at once: the yes and the withdrawal cross.
	buyer.O.Draft("Sews Well", E(VEST))
	o = buyer.O.Send("Sews Well")
	run(5)
	t = tailor.O.List()[1]
	tailor.O.Accept(t)
	buyer.O.Refuse(o)
	run(5)
	check(o.state == "off" and t.state == "off", "the yes and the withdrawal crossing: off for both")
end

-- ------------------------------------------------ who does not answer

do
	local buyer, tailor = pair()
	-- Not taking orders: no question answered, no order kept.
	tailor.O.SetTaking(false)
	buyer.N.Ask(E(VEST))
	run(10)
	eq(select(2, buyer.N.Asked(VEST)), 0, "not taking orders: the network does not answer for them")
	buyer.O.Draft("Sews Well", E(VEST))
	local o = buyer.O.Send("Sews Well")
	run(5)
	check(o.state == "no" and has(buyer.O.Where(o).text, "take no orders now") and #tailor.O.List() == 0, "and says so to who orders")
	tailor.O.SetTaking(true)
	check(tailor.db.settings.networkPause == nil, "taking them again")
	-- Another character: cannot make it.
	buyer.O.Draft("Sews Well", E(REAPER))
	o = buyer.O.Send("Sews Well")
	run(5)
	check(o.state == "no" and has(buyer.O.Where(o).text, "cannot make it"), "a thing they cannot make")
	-- In a dungeon: it arrives as anywhere, and where they are is not told.
	tailor.inside = true
	buyer.O.Draft("Sews Well", E(VEST))
	o = buyer.O.Send("Sews Well")
	run(5)
	check(o.got and buyer.O.Where(o).text == "It arrived: wait for their answer." and wire("Sews Well")[#wire("Sews Well")].text:match("^1R%d+;r$"), "in a dungeon: received, no more")
	tailor.inside = false
	buyer.O.Refuse(o)
	run(5)
	-- 0.22, which knows no orders: the message is left alone, and said.
	local old = player("Older Copy", { profs = { tailoring = 300 }, recipes = { VEST }, old = true })
	run(60)
	check(buyer.N.Online("Older Copy"), "an older copy is there")
	buyer.O.Draft("Older Copy", E(VEST))
	o = buyer.O.Send("Older Copy")
	run(10)
	check(not o.lost and o.state == "new", "a moment of patience")
	run(10)
	check(o.lost and has(buyer.O.Where(o).text, "does not answer"), "then: write to them")
	eq(old.N.stats.heard > 0, true, "(it went on listening)")
	-- Not in the game.
	tailor.online = false
	buyer.O.Draft("Sews Well", E(VEST))
	o = buyer.O.Send("Sews Well")
	run(5)
	check(o.lost and not buyer.N.Online("Sews Well"), "not in the game: known at once")
	-- (On the client that says it with a line of chat.)
	buyer.oldClient = true
	buyer.O.Draft("Gone Away", E(VEST))
	o = buyer.O.Send("Gone Away")
	run(5)
	check(o.lost and buyer.held[1], "the same by the game's line, which is held back")
	-- Half an hour without an answer.
	run(buyer.O.WAIT + 120)
	check(o.state == "off" and buyer.O.Where(o).text == "Expired without an answer.", "after half an hour it closes by itself")
	run(buyer.O.DAY + 120)
	eq(#buyer.O.List(), 0, "and a day later it is gone")
	check(buyer.db.orders == nil, "nothing left in the saved data")
	-- What cannot be ordered.
	priced(buyer, { bound = true })
	check(buyer.O.Draft("Sews Well", E(VEST)) == nil, "what binds to who makes it is not ordered")
	priced(buyer, { unknown = true })
	local d = buyer.O.Draft("Sews Well", E(VEST))
	check(d.side == "b" and not buyer.O.DraftSide(d), "without the materials' value, one's own only")
	d.side = "c"
	check(buyer.O.Send("Sews Well") == nil, "(nor by another way)")
	buyer.N.SetOn(false)
	buyer.O.Draft("Sews Well", E(VEST))
	check(buyer.O.Send("Sews Well") == nil and #buyer.O.List() == 0, "network off: no order")
end

-- ------------------------------------------- the two sides always agree

do
	-- A yes that does not arrive goes again when the buyer is back.
	local buyer, tailor = pair()
	local function ordered()
		buyer.O.Draft("Sews Well", E(VEST))
		local o = buyer.O.Send("Sews Well")
		run(5)
		return o, tailor.O.List()[1]
	end
	local o, t = ordered()
	buyer.away = true
	tailor.O.Accept(t)
	run(5)
	check(t.state == "yes" and t.unsent and has(tailor.O.Where(t).text, "may not know that you accepted"), "a yes to who is not there: said")
	buyer.away = nil
	run(700)
	check(o.state == "yes" and t.got and not t.unsent and tailor.O.Where(t).tone == "good", "back: they hear it, and the crafter knows")
	-- Heard twice, it is one yes; a phrase to it counts.
	local lines = #buyer.O.Talk("Sews Well").lines
	tailor.N.To("Asks Around", string.format("Y%d;%d;0", t.id, t.pay))
	run(5)
	check(#buyer.O.Talk("Sews Well").lines == lines and o.state == "yes", "the same yes again changes nothing")
	-- Called off while the crafter is away: they hear it when they are back.
	tailor.away = true
	buyer.O.Refuse(o)
	run(5)
	check(o.state == "off" and t.state == "yes", "off for one, agreed for the other")
	tailor.away = nil
	run(700)
	check(t.state == "off" and has(tailor.O.Where(t).text, "They called the order off"), "until they are back")
	-- A price that did not arrive.
	o, t = ordered()
	buyer.away = true
	tailor.O.Counter(t, 150 * G)
	run(5)
	check(t.unsent and has(tailor.O.Where(t).text, "does not answer: they are told again"), "a price to who is not there: said")
	buyer.away = nil
	run(700)
	check(o.state == "price" and o.ask == 150 * G and t.got, "it goes again too")
	-- The order itself.
	buyer.O.Refuse(o)
	run(5)
	tailor.away = true
	buyer.O.Draft("Sews Well", E(VEST))
	o = buyer.O.Send("Sews Well")
	run(5)
	check(o.lost and has(buyer.O.Where(o).text, "goes again when they are back"), "an order to who is not there")
	tailor.away = nil
	run(700)
	check(o.got and tailor.O.List()[1].id == o.id and tailor.O.List()[1].state == "new", "arrives when they are")
	-- Closed on one side only (the saved data lost): the first word says it.
	t = tailor.O.List()[1]
	tailor.O.Accept(t)
	run(5)
	tailor.db.orders = nil
	buyer.O.Say(o, 1)
	run(5)
	check(o.state == "off", "an order they do not have is off here too")
	o, t = ordered()
	tailor.O.Accept(t)
	run(5)
	buyer.db.orders = nil
	tailor.O.Say(t, 1)
	run(5)
	eq(t.state, "off", "on either side")
	-- One done there and still open here.
	o, t = ordered()
	tailor.O.Accept(t)
	run(5)
	tailor.O.Done(t)
	run(12)
	o.theirs = nil
	buyer.O.Say(o, 1)
	run(5)
	check(o.state == "yes" and o.theirs, "done for them: said again, decided here")
	-- Never an answer to an answer.
	local before = #wire("Sews Well")
	tailor.N.Heard("AzCapNet", "1R4321;r", "WHISPER", "Asks Around")
	tailor.N.Heard("AzCapNet", "1R4322;x", "WHISPER", "Asks Around")
	run(5)
	eq(#wire("Sews Well"), before, "an answer about nothing is not answered")
	-- Who says goodbye with an order open; who is taken off the book.
	buyer.O.Done(o)
	o, t = ordered()
	tailor.O.Accept(t)
	run(5)
	buyer.N.SetOn(false)
	run(3)
	check(t.lost and has(tailor.O.Where(t).text, "not online"), "the network off: said to the other side")
	buyer.N.SetOn(true)
	run(700)
	check(not t.lost, "and on again")
	tailor.A.Hide("Asks Around")
	run(5)
	check(o.state == "off" and #tailor.O.List() == 0 and not tailor.O.talks["Asks Around"], "taken off the book: the order is called off, and nothing of them stays")
	-- An older copy: three times more, then no.
	player("Older Copy", { profs = { tailoring = 300 }, recipes = { VEST }, old = true })
	run(60)
	before = #wire("Asks Around")
	buyer.O.Draft("Older Copy", E(VEST))
	buyer.O.Send("Older Copy")
	run(1700)
	check(#wire("Asks Around") - before <= 1 + buyer.O.TRIES, "a copy that never answers is not asked for ever: " .. #wire("Asks Around") - before)
end

do
	-- The crafter book turned off: the orders open are called off first.
	local buyer, tailor = pair()
	local other = priced(player("Buys Too", {}))
	run(90)
	for _, c in ipairs({ buyer, other }) do
		c.O.Draft("Sews Well", E(VEST))
		c.O.Send("Sews Well")
	end
	run(5)
	tailor.O.Accept(tailor.O.List("Asks Around")[1])
	run(5)
	tailor.A.SetOn(false)
	run(5)
	check(buyer.O.List()[1].state == "off" and other.O.List()[1].state == "no", "one hears that it is off, the other no")
	check(tailor.db.orders == nil and tailor.db.crafters == nil and next(tailor.O.talks) == nil, "and no name stays")
	check(not tailor.N.On(), "the network is off too")
end

do
	-- What the game does not let leave is not «not online».
	local buyer, tailor = pair()
	buyer.O.Draft("Sews Well", E(VEST))
	local o = buyer.O.Send("Sews Well")
	run(5)
	local t = tailor.O.List()[1]
	tailor.O.Accept(t)
	run(5)
	local before = buyer.N.To
	buyer.N.To = function(_, _, done) done(false) return true end
	buyer.O.Say(o, 1)
	check(has(last(buyer, "Sews Well"), "On my way") or has(last(buyer, "Sews Well"), "on my way"), "(the phrase)")
	local seen
	for _, l in ipairs(buyer.O.Talk("Sews Well").lines) do if has(l.text, "did not let it leave") then seen = true end end
	check(seen, "put off by the game: said as it is")
	buyer.N.To = before
	-- The phrases keep an agreed order alive, not one nobody answered.
	local new
	buyer.O.Draft("Sews Well", E(VEST))
	buyer.O.Done(o)
	new = buyer.O.Send("Sews Well")
	run(5)
	for _ = 1, 5 do
		run(420)
		buyer.O.Say(new, 3)
	end
	run(120)
	check(new.state == "off" and tailor.O.List()[1].state ~= "new", "an order nobody answers expires, phrases or not")
	-- Full: who has more than one waiting makes room for who has none.
	buyer, tailor = pair()
	tailor.A.Own = function() return { "Sews Well" }, true end
	local k = 0
	for i = 1, 4 do
		for j = 1, i < 4 and 3 or 1 do
			k = k + 1
			tailor.N.Heard("AzCapNet", string.format("1O%d;%d;1;b;50000;0", k, j == 1 and VEST or j == 2 and REAPER or X.POTION), "WHISPER", "Many Hands" .. string.char(96 + i))
			run(2)
		end
	end
	eq(tailor.O.Waiting(), tailor.O.INBOX, "the list is full")
	tailor.N.Heard("AzCapNet", "1O99;18456;1;b;50000;0", "WHISPER", "Many Handsa")
	run(2)
	eq(tailor.O.Waiting(), tailor.O.INBOX, "(one of theirs again takes its own place)")
	buyer.O.Draft("Sews Well", E(VEST))
	o = buyer.O.Send("Sews Well")
	run(8)
	check(o.got and o.state == "new" and tailor.O.Waiting() == tailor.O.INBOX, "a player with none finds a place")
end

-- Words lost without anybody knowing (a loading screen), a /reload or the
-- network turned off before the other copy has confirmed.
do
	local buyer, tailor = pair()
	local function ordered()
		buyer.O.Draft("Sews Well", E(VEST))
		local o = buyer.O.Send("Sews Well")
		run(5)
		return o, tailor.O.List()[1]
	end
	local o, t = ordered()
	buyer.deaf = true
	tailor.O.Accept(t)
	eq(tailor.O.Where(t).text, "You accepted: waiting for their copy to confirm it.", "accepted, not confirmed yet: said")
	run(2)
	tailor.on.PLAYER_LOGIN() -- (as after a /reload)
	check(t.unsent, "a /reload before it is confirmed: it will go again")
	buyer.deaf = nil
	run(700)
	check(o.state == "yes" and t.got, "and it does")
	-- Called off, and lost.
	buyer.deaf = true
	tailor.O.Refuse(t)
	run(20)
	check(o.state == "yes" and t.state == "off", "a call-off that got lost")
	buyer.deaf = nil
	run(900)
	check(o.state == "off", "is said again")
	local before = #wire("Sews Well")
	run(3000)
	check(#wire("Sews Well") - before <= 2, "a few times, not for ever: " .. #wire("Sews Well") - before)
	-- Accepted, and the network off before the word leaves.
	o, t = ordered()
	tailor.O.Accept(t)
	tailor.N.SetOn(false)
	run(30)
	check(o.state == "new" and t.unsent, "the network off at once: the yes stays here")
	tailor.N.SetOn(true)
	run(700)
	check(o.state == "yes" and t.got, "and goes when it is on again")
	buyer.O.Done(o)
	tailor.O.Done(t)
	run(200)
	-- Accepted and done while the buyer hears nothing.
	o, t = ordered()
	buyer.deaf = true
	tailor.O.Accept(t)
	run(5)
	tailor.O.Done(t)
	run(20)
	check(o.state == "new", "(nothing heard)")
	buyer.deaf = nil
	run(900)
	check(o.state == "off" and buyer.O.Where(o).text == "For them it is done: closed.", "done there and never agreed here: closed, and said")
	-- Taken off the book while they are away: they learn it when they speak.
	o, t = ordered()
	tailor.O.Accept(t)
	run(5)
	buyer.away = true
	tailor.A.Hide("Asks Around")
	run(10)
	buyer.away = nil
	run(20)
	eq(o.state, "yes", "(away as they were taken off)")
	buyer.O.Say(o, 1)
	run(5)
	eq(o.state, "off", "their next word is answered: it is off")
	before = #wire("Sews Well")
	buyer.O.Draft("Sews Well", E(VEST))
	buyer.O.Send("Sews Well")
	run(20)
	eq(#wire("Sews Well"), before, "a new order of theirs is not")
	-- An agreed order nobody spoke of for a day.
	buyer, tailor = pair()
	o, t = ordered()
	tailor.O.Accept(t)
	run(5)
	run(buyer.O.DAY + 200)
	eq(buyer.O.Where(o).text, "Closed: a day without news.", "an agreed one is not said to have had no answer")
end

-- Random clicks on both sides, one or the other out of reach at times: with
-- both back, an order agreed for one is agreed for the other at the same
-- price (or done), or who said yes knows that it may not have arrived.
do
	local agreed, wrong = 0, nil
	for seed = 1, 60 do
		newWorld()
		local a, b = priced(player("Asks Around", { profs = { tailoring = 300 }, recipes = { VEST } }), { all = true }), priced(player("Sews Well", { profs = { tailoring = 300 }, recipes = { VEST } }), { all = true })
		a.A.Own, b.A.Own = function() return { a.name }, true end, function() return { b.name }, true end
		run(90)
		math.randomseed(seed)
		local r, things = math.random, { VEST, REAPER, X.POTION }
		for _ = 1, 40 do
			local c, d = a, b
			if r(2) == 1 then c, d = b, a end
			local k, list = r(12), {}
			for _, o in ipairs(c.O.List()) do if c.O.IsOpen(o) then list[#list + 1] = o end end
			local o = #list > 0 and list[r(#list)]
			if k <= 3 then
				c.O.Draft(d.name, E(things[r(3)]))
				c.O.Send(d.name)
			elseif k == 10 then
				c.away = not c.away or nil
			elseif o then
				if k == 4 then c.O.Counter(o, r(100, 200) * G) elseif k <= 7 then c.O.Accept(o) elseif k == 8 then c.O.Refuse(o) elseif k == 9 then c.O.Done(o) else c.O.Say(o, r(6)) end
			end
			run(r(4) == 1 and r(30, 400) or r() * 3)
		end
		a.away, b.away = nil, nil
		run(1500)
		for _, p in ipairs({ { a, b }, { b, a } }) do
			for _, o in ipairs(p[1].O.List()) do
				local x
				for _, y in ipairs(p[2].O.List()) do if y.id == o.id and (y.mine or false) ~= (o.mine or false) then x = y end end
				if o.state == "yes" then
					agreed = agreed + 1
					if not o.unsent and (not x or x.pay ~= o.pay or x.state ~= "yes" and x.state ~= "done") then wrong = string.format("seed %d, order %d: yes / %s", seed, o.id, x and x.state or "none") end
				end
			end
		end
	end
	check(agreed > 30 and not wrong, "two copies clicked at random agree in the end: " .. tostring(wrong or agreed))
end

-- ----------------------------------------------- who wants to do harm

do
	local buyer, tailor = pair()
	local liar = priced(player("Tells Lies", { profs = { tailoring = 300 }, recipes = { VEST } }))
	run(60)
	buyer.O.Draft("Sews Well", E(VEST))
	local o = buyer.O.Send("Sews Well")
	run(5)
	local t = tailor.O.List()[1]
	-- (The world hands a message over with the name of who sends it.)
	local function say(from, to, text) to.N.Heard("AzCapNet", text, "WHISPER", from.name) run(1) end
	say(liar, buyer, string.format("1Y%d;%d;0", o.id, o.pay))
	check(o.state == "new", "a yes in another's place counts for nothing")
	say(liar, tailor, string.format("1R%d;x", o.id))
	check(t.state == "new", "nor an order called off by another")
	say(tailor, buyer, string.format("1Y%d;%d;0", o.id, o.pay * 2))
	check(o.state == "new", "a yes at another price is no yes")
	say(tailor, buyer, string.format("1Y%d;%d;0", o.id % 9999 + 1, o.pay))
	check(o.state == "new", "nor to an order never made")
	say(buyer, tailor, string.format("1O%d;%d;1;b;1;0", o.id, VEST))
	check(t.pay ~= 1 and #tailor.O.List() == 1, "an order does not change under who reads it")
	say(buyer, tailor, string.format("1Y%d;1;0", o.id))
	check(t.state == "new", "the buyer cannot accept for the crafter")
	say(buyer, tailor, string.format("1P%d;1", o.id))
	check(t.state == "new" and not t.ask, "nor ask a price as one")
	say(tailor, buyer, string.format("1P%d;0", o.id))
	check(o.state == "new", "a price of nothing is no price")
	-- The channel, the guild: an order comes by whisper only.
	tailor.N.Heard("AzCapNet", "1O77;18456;1;b;50000;0", "CHANNEL", "Tells Lies")
	eq(#tailor.O.List(), 1, "an order aloud is not heard")
	-- The same thing again takes the first one's place; three things at most.
	say(liar, tailor, "1O78;18456;1;b;50000;0")
	run(12)
	say(liar, tailor, "1O79;18456;1;b;60000;0")
	local open = 0
	for _, x in ipairs(tailor.O.List("Tells Lies")) do if tailor.O.IsOpen(x) then open = open + 1 end end
	eq(open, 1, "the same thing ordered again: one, the last")
	-- Many players, many orders: ten open, the others are told.
	for i = 1, 14 do tailor.N.Heard("AzCapNet", string.format("1O%d;18456;1;b;50000;0", i), "WHISPER", "Many Hands" .. string.char(96 + i)) run(2) end
	open = 0
	for _, x in ipairs(tailor.O.List()) do if tailor.O.IsOpen(x) then open = open + 1 end end
	eq(open, tailor.O.INBOX, "ten orders open at most")
	check(#tailor.db.orders <= tailor.O.KEPT, "and few saved")
	local rings = 0
	for _, n in ipairs(tailor.notes) do if n.key == "craftorder" then rings = rings + 1 end end
	check(rings <= 2, "the screen is not flooded: " .. rings)
	-- Ignored: nothing kept, nothing answered.
	tailor.ignored["Tells Lies"] = true
	local sent = tailor.sent
	say(liar, tailor, "1O81;18456;1;b;50000;0")
	run(5)
	check(tailor.O.List("Tells Lies")[1].id ~= 81 and tailor.sent == sent, "a player the game ignores is not heard, nor told")
	-- Words that are none.
	for _, text in ipairs({ "1O", "1O1", "1O1;18456;0;b;1;0", "1O1;18456;21;b;1;0", "1O1;18456;1;x;1;0", "1O1;18456;1;b;-1;0", "1O1;18456;1;b;1234567890;0", "1O1;18456;1;b;1;123456",
		"1O1;18456;1;b;1;0;0", "1O12345;18456;1;b;1;0", "1O1;12345678;1;b;1;0", "1O1;18456;1;b;1.5;0", "1Y1;1", "1P1;", "1P1;1e9", "1R1;z", "1R1;rr", "1S1;0;0;0;0", "1S1;10;0;0;0", "1S1;4;1453;1001;0",
		"1S1;4;1453;1;0;|cff", "1O1;18456;1;b;1;0\n", "2O1;18456;1;b;1;0", "1o1;18456;1;b;1;0" }) do
		check(tailor.N.Parse(text) == nil, "not a message: " .. text)
	end
	check(tailor.N.Parse("1S1;4;1453;1000;1000") ~= nil and tailor.N.Parse("1O9999;1234567;20;c;999999999;99999") ~= nil, "(the longest ones are)")
	-- A zone the game does not know is not shown.
	tailor.O.Accept(t)
	run(5)
	say(tailor, buyer, string.format("1S%d;4;9999;500;500", o.id))
	check(o.spot == nil and last(buyer, "Sews Well") == "I am here.", "a place that is none: the phrase alone")
	-- Off again, everything said is forgotten; the orders stay a day.
	buyer.N.SetOn(false)
	run(1)
	check(next(buyer.O.talks) == nil and #buyer.O.List() == 1, "off: the talks go")
end

-- -------------------------------------------------- after a /reload

do
	local buyer, tailor = pair()
	buyer.O.Draft("Sews Well", E(VEST))
	local o = buyer.O.Send("Sews Well")
	run(5)
	tailor.O.Accept(tailor.O.List()[1])
	run(5)
	eq(o.state, "yes", "agreed")
	-- The same saved data, a new session.
	local again = loadfile("../AzerothCapital/Orders.lua")
	local fresh = setmetatable({}, { __index = buyer.ns })
	setfenv(again, getfenv(1))("AzerothCapital", fresh)
	UnitGUID, X.guid = function() return "Player-1-AsksAround" end, UnitGUID
	local saved = fresh.Orders.List()
	check(#saved == 1 and saved[1].state == "yes" and saved[1].who == "Sews Well", "the order is there after a reload")
	UnitGUID = function() return "Player-1-Another" end
	eq(#fresh.Orders.List(), 0, "another character of the account has its own")
	UnitGUID = X.guid
	-- Damaged data: what is not an order goes, without an error.
	buyer.db.orders = { 1, "x", {}, { who = "A", id = 1 }, { who = {}, id = 1, spell = 1, n = 1, pay = 1, side = "b", state = "yes", at = 1, last = 1 }, o,
		{ who = "Bad State", id = 1, spell = 1, n = 1, pay = 1, side = "b", state = "zzz", at = 1, last = 1 } }
	eq(#buyer.O.List(), 1, "damaged entries go, the good one stays")
	-- Every field, each with what it should not hold.
	local good = {}
	for k, v in pairs({ id = 5, who = "Sews Well", mine = true, spell = VEST, n = 1, side = "b", pay = 5, ask = 6, state = "yes", at = o.at, last = o.last, me = o.me, map = 1453, here = 1453, got = true, lost = true,
		unsent = true, tries = 1, told = 1, yes = true, paid = 1, moved = { [14342] = 1 }, given = true, had = 1, look = true, spot = { map = 1453, x = 1, y = 1 }, said = 1, old = true }) do good[k] = v end
	local broke
	for k in pairs(good) do
		for _, bad in ipairs({ "1", "x", {}, true, -1, 1 / 0, 0 / 0, 1.5 }) do
			for _, state in ipairs({ "yes", "new", "price", "done", "off" }) do
				local one = {}
				for a, b in pairs(good) do one[a] = b end
				one.state = state
				one[k] = bad
				local two = {}
				for a, b in pairs(good) do two[a] = b end
				two.id = 6
				buyer.db.orders = { one, two }
				local O2 = buyer.O
				local ok, err = pcall(function()
					O2.Unsaid()
					O2.Seen("Sews Well")
					O2.People()
					for _, x in ipairs(O2.List()) do O2.Where(x) O2.Terms(x) O2.What(x) O2.Worth(x) end
					for _, p in ipairs((O2.Share("Sews Well", { items = { [900000 + VEST] = 1 }, mine = { [14342] = 9 }, gave = 9, got = 0 }))) do O2.AtTrade(p.o, p.snap) end
					O2.Heard("Sews Well", { op = "S", id = 5, k = 1, map = 0, x = 0, y = 0 })
					O2.Traded("Sews Well", { items = { [900000 + VEST] = 1 }, mine = { [14342] = 9 }, gave = 9, got = 0 })
				end)
				if not ok then broke = k .. " = " .. tostring(bad) .. " (" .. state .. "): " .. tostring(err) end
			end
		end
	end
	check(not broke, "no field of a damaged order raises an error: " .. tostring(broke))
	buyer.db.orders = "nothing"
	eq(#buyer.O.List(), 0, "nor does a list that is none")
	buyer.O.Draft("Sews Well", E(VEST))
	check(buyer.O.Send("Sews Well") ~= nil and #buyer.O.List() == 1, "and it starts again")
end

-- ------------------------------------------------------- the chat apart

do
	local buyer, tailor = pair()
	local O = buyer.O
	local function line(text, from, id) return buyer.on.CHAT_MSG_CHANNEL(nil, text, from, "", "5. AzCapNet", "", "", 0, 5, "AzCapNet", 0, id or 1, "g") end
	local function room() return O.Talk(O.ALL) and #O.Talk(O.ALL).lines or 0 end
	line("anybody for a raid tonight", "Sews Well")
	eq(room(), 1, "a line of the network's channel, in its own chat")
	local books, asks = buyer.A.Count(), #buyer.A.Asks()
	line("300 tailor LFW your mats, cheap", "Sells Stuff")
	line("LF tailor for Truefaith Vestments", "Wants Stuff")
	eq(room(), 3, "shown")
	check(buyer.A.Count() == books and #buyer.A.Asks() == asks and not buyer.A.Book()["Sells Stuff"], "and never read by the book")
	eq(O.Unread(), 3, "three not read yet")
	O.Read(O.ALL)
	eq(O.Unread(), 0, "read")
	-- Not shown: addresses, the same words again, too many at once.
	for _, spam in ipairs({ "cheap gold www.gold", "go to goldshop.com now", "https://x.y", "join discord.gg/abc", "best.shop here" }) do line(spam, "Spams A Lot") end
	eq(room(), 3, "no web address")
	line("1.5g each, 20 left", "Sews Well")
	line("fine.thanks", "Sews Well")
	eq(room(), 5, "(a price or a dot is none)")
	for _ = 1, 5 do line("WTB things", "Says It Again") end
	eq(room(), 6, "the same words once")
	for i = 1, 20 do line("line " .. i, "Talks A Lot") end
	eq(room(), 11, "five lines in half a minute, no more")
	run(61)
	line("line 1", "Talks A Lot")
	eq(room(), 12, "a minute later, again")
	buyer.ignored["Talks A Lot"] = true
	line("line 99", "Talks A Lot")
	buyer.A.Hide("Sews Well")
	line("hello again", "Sews Well")
	eq(room(), 12, "who is ignored, or taken off the book, is not shown")
	-- One's own line; a secret one; another channel.
	line("my own words", "Asks Around")
	local own = O.Talk(O.ALL).lines[13]
	check(own and own.mine and own.text == "my own words", "one's own line shows as such")
	ns.Secret = (function(before) X.secret = before return function(v) return v == "hush" or before(v) end end)(ns.Secret)
	line("hush", "Some Other")
	ns.Secret = X.secret
	buyer.on.CHAT_MSG_CHANNEL(nil, "in Trade", "Some Other", "", "2. Trade", "", "", 2, 2, "Trade - City", 0, 1, "g")
	eq(room(), 13, "no secret line, no other channel")
	-- What the game would draw in a line: things stay, the rest is made plain.
	local link = "|cff1eff00|Hitem:2447::::::::38:::::|h[Peacebloom]|h|r"
	eq(O.Text("got " .. link .. " x20"), "got " .. link .. " x20", "a thing's link stays")
	eq(O.Text("|cnIQ1:|Hitem:2447::::::::38:::::|h[Peacebloom]|h|r"), "|cnIQ1:|Hitem:2447::::::::38:::::|h[Peacebloom]|h|r", "(in the client's new colours too)")
	eq(O.Text("|TInterface\\Icons\\x:200|t hi |cffff0000red|r |Hplayer:Boss|h[Boss]|h"), "  hi red [Boss]", "pictures, colours and other links do not")
	check(not O.Text("|Hurl:x|h[y]|h |K1|k |A:x|a |"):find("|", 1, true), "nor anything else")
	check(not O.Text("|cff000000|Hitem:1|h[|T:99|t]|h|r"):find("|T", 1, true), "nor a picture in a thing's name")
	-- The whispers with the players of the list, and no others.
	buyer.on.CHAT_MSG_WHISPER(nil, "psst", "Some Stranger", "", "", "", "", 0, 0, "", 0, 9, "g")
	check(O.Talk("Some Stranger") == nil, "a stranger's whisper stays in the game's chat")
	O.Draft("Sews Well", E(VEST))
	O.Send("Sews Well")
	buyer.on.CHAT_MSG_WHISPER(nil, "coming", "Sews Well-Our Realm", "", "", "", "", 0, 0, "", 0, 9, "g")
	eq(last(buyer, "Sews Well"), "coming", "one's with an order shows with it")
	buyer.on.CHAT_MSG_WHISPER_INFORM(nil, "great", "Sews Well", "", "", "", "", 0, 0, "", 0, 10, "g")
	local lines = O.Talk("Sews Well").lines
	check(lines[#lines].mine and lines[#lines].text == "great", "and one's own answer")
	for i = 1, 300 do buyer.on.CHAT_MSG_WHISPER(nil, "n" .. i, "Sews Well", "", "", "", "", 0, 0, "", 0, 9, "g") end
	eq(#O.Talk("Sews Well").lines, O.TALK, "a hundred lines of a talk, in memory")
	local dump = {}
	local function walk(t) for k, v in pairs(t) do if type(v) == "table" then walk(v) else dump[#dump + 1] = tostring(k) .. "=" .. tostring(v) end end end
	walk(buyer.db)
	dump = table.concat(dump, "\n")
	check(not has(dump, "n300") and not has(dump, "coming") and not has(dump, "raid tonight"), "no word of the chat is ever saved")
	-- Writing: the game's chat box, aimed; the player sends.
	buyer.ns.Services.OpenChat = function(text) buyer.box = { text = text } return true end
	check(O.Write(O.ALL) and buyer.box.text == "/1 ", "the chat box on the network's channel")
	check(O.Write("Sews Well") and buyer.box.to == "Sews Well" and buyer.box.text == "", "or on the player")
	-- The list: who has an order first; closed only when nothing is open.
	eq(O.People()[1].who, "Sews Well", "the player with an order")
	check(O.Close("Sews Well") == false, "with an order open they stay")
	O.Refuse(O.List("Sews Well")[1])
	check(O.Close("Sews Well") and #O.People() == 0 and #O.List() == 0, "then they go")
	check(tailor ~= nil, "(both played)")
end

-- ------------------------------------------ what the trades leave to settle

do
	local thing, cloth, orb = 900000 + VEST, 14342, 7078
	local function agreed(o)
		local buyer, tailor = pair(o)
		local d = buyer.O.Draft("Sews Well", E(VEST))
		if d.side ~= (o and o.side or "c") then buyer.O.DraftSide(d) end
		local mine = buyer.O.Send("Sews Well")
		run(5)
		local theirs = tailor.O.List()[1]
		tailor.O.Accept(theirs)
		run(5)
		return buyer, tailor, mine, theirs
	end
	-- One trade, as both see it: `b` what the buyer gives, `c` the crafter.
	local function trade(buyer, tailor, b, c, cast)
		local bi, ci = b.items or {}, c.items or {}
		buyer.O.Traded("Sews Well", { items = ci, mine = bi, gave = b.gold or 0, got = c.gold or 0, enchMine = c.ench })
		tailor.O.Traded("Asks Around", { items = bi, mine = ci, gave = c.gold or 0, got = b.gold or 0, ench = c.ench, item = c.ench and true }, cast)
		run(5)
	end
	-- Handed over in one trade, paid in the next two.
	local buyer, tailor, o, t = agreed()
	trade(buyer, tailor, {}, { items = { [thing] = 1 } })
	check(o.state == "yes" and t.state == "yes", "handed over and not paid: not done")
	eq(tailor.O.Where(t).text, "Handed over: they still owe you " .. ns.Coins(110 * G) .. ".", "the crafter reads what is owed")
	eq(buyer.O.Where(o).text, "You have it: " .. ns.Coins(110 * G) .. " still to pay.", "and the buyer what is to pay")
	eq(buyer.O.Good("Sews Well"), 0, "nor has it gone well yet")
	local empty = { items = {}, mine = {}, got = 0, gave = 0 }
	local function lines(c, who, snap)
		local parts, out = c.O.Share(who, snap), {}
		for _, l in ipairs(parts[1] and c.O.AtTrade(parts[1].o, parts[1].snap).lines or {}) do out[#out + 1] = l.text end
		return table.concat(out, " ")
	end
	check(has(lines(tailor, "Asks Around", empty), "They owe you " .. ns.Coins(110 * G)), "the next trade says it at once")
	check(has(lines(buyer, "Sews Well", { items = {}, mine = {}, got = 0, gave = 50 * G }), "To pay: " .. ns.Coins(110 * G)) and not has(lines(buyer, "Sews Well", { items = {}, mine = {}, got = 0, gave = 50 * G }), "not there yet"),
		"on both sides")
	trade(buyer, tailor, { gold = 50 * G }, {})
	eq(tailor.O.Where(t).text, "Handed over: they still owe you " .. ns.Coins(60 * G) .. ".", "a part of it")
	check(has(lines(buyer, "Sews Well", { items = {}, mine = {}, got = 0, gave = 60 * G }), "as agreed"), "the rest put in: as agreed")
	trade(buyer, tailor, { gold = 60 * G }, {})
	check(o.state == "done" and t.state == "done" and buyer.O.Good("Sews Well") == 1, "paid: done, on both sides")
	-- The money goes first to what was handed over, not to the older order.
	buyer, tailor, o, t = agreed()
	buyer.A.Own, tailor.A.Own = function() return { "x" }, true end, function() return { "x" }, true end
	buyer.O.DraftSide(buyer.O.Draft("Sews Well", E(REAPER)))
	local o2 = buyer.O.Send("Sews Well")
	run(5)
	for _, x in ipairs(tailor.O.List()) do if x.state == "new" then tailor.O.Accept(x) end end
	run(5)
	trade(buyer, tailor, {}, { items = { [900000 + REAPER] = 1 } })
	trade(buyer, tailor, { gold = o2.pay }, {})
	check(o2.state == "done" and o.state == "yes" and (o.paid or 0) == 0, "two orders: the money is for the thing they had")
	-- An enchant: cast first, paid after.
	buyer, tailor = pair({ buyer = { all = true } })
	for _, c in ipairs({ buyer, tailor }) do
		c.O.Enchant = function() return true end
		c.A.Record = function() return { r = { { cloth, 4 } }, min = 1, max = 1 } end
		c.A.Price = function() return { m = { all = true, parts = {}, missing = {} }, cost = 20 * G, way = "only" } end
	end
	buyer.O.Draft("Sews Well", E(VEST))
	o = buyer.O.Send("Sews Well")
	run(5)
	t = tailor.O.List()[1]
	tailor.O.Accept(t)
	run(5)
	trade(buyer, tailor, { items = { [cloth] = 4 } }, { ench = "Truefaith Vestments" }, VEST)
	check(t.state == "yes" and has(tailor.O.Where(t).text, "still owe you " .. ns.Coins(o.pay)), "an enchant cast and not paid: owed")
	trade(buyer, tailor, { gold = o.pay }, {})
	eq(t.state, "done", "and done with the money")

	-- Goods in the other's hands: the order does not close by itself in a day.
	buyer, tailor, o, t = agreed({ side = "b", buyer = { all = true } })
	trade(buyer, tailor, { items = { [cloth] = 4 }, gold = 10 * G }, {})
	check(has(buyer.O.Where(o).text, "They have, of yours: 4 ") and has(buyer.O.Where(o).text, ns.Coins(10 * G)) and has(buyer.O.Where(o).text, "still to come"), "a part of the materials and the gold: named: " .. buyer.O.Where(o).text)
	check(has(tailor.O.Where(t).text, "You have, of theirs: 4 "), "by the crafter too")
	trade(buyer, tailor, { items = { [orb] = 2 } }, {})
	run(3 * 86400)
	check(#buyer.O.List() == 1 and o.state == "yes" and t.state == "yes", "three days without a word: still there")
	eq(#tailor.O.Share("Asks Around", empty), 1, "and at the trade window")
	buyer.O.Refuse(o)
	run(30)
	check(has(tailor.O.Where(t).text, "They called the order off.") and has(tailor.O.Where(t).text, "When it closed you had, of theirs: "), "called off: what they had stays written: " .. tailor.O.Where(t).text)
	run(3 * 86400)
	eq(#tailor.O.List(), 1, "for a month, not a day")
	run(28 * 86400)
	eq(#tailor.O.List(), 0, "then the name goes")
	buyer, tailor, o, t = agreed({ side = "b", buyer = { all = true } })
	trade(buyer, tailor, { items = { [cloth] = 4, [orb] = 2 } }, {})
	run(31 * 86400)
	check(has(buyer.O.Where(o).text, "Closed: 30 days without news.") and has(buyer.O.Where(o).text, "When it closed they had, of yours: "), "a month without a word: closed, with what they had: " .. buyer.O.Where(o).text)
	-- With the list full they are the last to go.
	for i = 1, buyer.O.KEPT + 5 do
		buyer.db.orders[#buyer.db.orders + 1] = { id = i, who = "Someone " .. string.char(64 + i % 20), spell = VEST, n = 1, side = "b", pay = 1, state = "off", why = "m", at = mock.now, last = mock.now, me = o.me }
	end
	local there
	for _, x in ipairs(buyer.O.List()) do there = there or x == o end
	check(there and #buyer.db.orders == buyer.O.KEPT, "the closed ones with nothing to settle go before")
end

-- One who orders and withdraws again and again pushes out only their own.
do
	local buyer, tailor = pair()
	buyer.O.Draft("Sews Well", E(VEST))
	local o = buyer.O.Send("Sews Well")
	run(5)
	tailor.O.Accept(tailor.O.List()[1])
	run(5)
	buyer.O.Done(o)
	tailor.O.Done(tailor.O.List()[1])
	local other = priced(player("Same Again", {}))
	run(90)
	for _ = 1, tailor.O.KEPT + 5 do
		other.O.Draft("Sews Well", E(VEST))
		local x = other.O.Send("Sews Well")
		run(8)
		if x then other.O.Refuse(x) end
		run(8)
	end
	eq(#tailor.db.orders, tailor.O.KEPT, "the list is full")
	eq(#tailor.O.List("Asks Around"), 1, "the order with another player is still in it")
end

-- The game holds the addons' messages back: said, and what is late is not
-- sent afterwards.
do
	local buyer, tailor = pair()
	buyer.locked = true
	buyer.O.Draft("Sews Well", E(VEST))
	local o = buyer.O.Send("Sews Well")
	run(20)
	check(has(buyer.O.Where(o).text, "holding back addon messages"), "not «Sent.»: " .. buyer.O.Where(o).text)
	buyer.O.Say(o, 1)
	check(has(last(buyer, "Sews Well"), "holding back addon messages"), "nor «You: I am on my way»: " .. tostring(last(buyer, "Sews Well")))
	buyer.locked = false
	run(20)
	check(o.got and tailor.O.List()[1] and has(last(tailor, "Asks Around"), "on my way") and has(last(buyer, "Sews Well"), "on my way"), "free again: both leave, and are said")
	check(buyer.O.Say(o, 2) and buyer.O.Say(o, 2) == false, "the same phrase twice at once is one")
	run(5)
	-- Half an hour of it: the order is over before it could leave.
	buyer.locked = true
	buyer.O.DraftSide(buyer.O.Draft("Sews Well", E(REAPER)))
	o = buyer.O.Send("Sews Well")
	buyer.O.Say(o, 1)
	run(buyer.O.WAIT + 300)
	eq(o.state, "off", "expired")
	local before = #wire("Asks Around")
	buyer.locked = false
	run(60)
	eq(#wire("Asks Around"), before, "and it does not go out any more")
end

-- Expired there before the yes came: nobody called it off.
do
	local buyer, tailor = pair()
	buyer.O.Draft("Sews Well", E(VEST))
	local o = buyer.O.Send("Sews Well")
	run(5)
	local t = tailor.O.List()[1]
	buyer.away = true
	run(300)
	tailor.O.Accept(t)
	run(2400)
	buyer.away = nil
	run(900)
	check(o.state == "off" and t.state == "off", "closed on both sides")
	eq(tailor.O.Where(t).text, "The order was already closed on their side.", "and said as it was")
end

-- What several cost already made: listing after listing.
do
	local buyer = pair()
	local levels = { 140 * G, 1, 300 * G, 30 }
	buyer.ns.GetPrice = function() return 140 * G end
	buyer.ns.PriceSource = function() return "scan" end
	buyer.ns.Scan = { Current = function() return {} end, ToBuy = function() return levels end }
	local d = buyer.O.Draft("Sews Well", E(VEST))
	eq(buyer.O.Quote(d).bought, 140 * G, "one: the cheapest")
	d.n = 5
	eq(buyer.O.Quote(d).bought, 1340 * G, "five: one at that price, four at the next")
	d.n, d.fee = 2, 100 * G
	local q = buyer.O.Quote(d)
	check(q.total == 300 * G and not q.dear, "having two made is not dearer than buying them")
	eq(buyer.O.Fair({ cost = 100 * G, out = 1, units = 1, auction = 101 * G, room = 1 * G }, 2), 20 * G, "the fee is measured on what they save together")
end

-- An order to make is a row of Today's (Home.lua), with what is missing.
do
	local buyer, tailor = pair({ buyer = { all = true } })
	buyer.O.Draft("Sews Well", E(VEST))
	local o = buyer.O.Send("Sews Well")
	run(5)
	eq(#tailor.O.Rows(), 0, "not accepted yet: no row")
	local t, moved = tailor.O.List()[1], 0
	tailor.ns.Moved = function() moved = moved + 1 end
	tailor.O.Accept(t)
	run(5)
	check(moved == 1, "accepted: Today's list is worked out again, once: " .. moved)
	local r = tailor.O.Rows()[1]
	check(r and r.kind == "order" and r.what == "For Asks Around: Truefaith Vestments" and r.gold == 10 * G and r.waits, "their materials to come: a row, nothing to do yet")
	check(has(r.where, "they are to bring you 4 ") and not has(r.key, "Asks"), "what is missing, by number; no name in its key: " .. r.where)
	eq(#buyer.O.Rows(), 0, "who ordered has nothing to make")
	t.moved, t.given = { [14342] = 4, [7078] = 2 }, true
	local bags = {}
	local real = C_Item.GetItemCount
	C_Item.GetItemCount = function(id) return bags[id] or 0 end
	bags[14342] = 1
	r = tailor.O.Rows()[1]
	check(not r.waits and has(r.where, "you are short of 3 "), "given, but not all in the bags: " .. r.where)
	bags[14342], bags[7078] = 4, 2
	check(has(tailor.O.Rows()[1].where, "you have all the materials"), "all there")
	bags[900000 + VEST] = 1
	check(has(tailor.O.Rows()[1].where, "you have it: hand it over"), "made: to hand over")
	-- Two of three handed over already: only the third is counted.
	t.n, t.had, bags[900000 + VEST], bags[14342], bags[7078] = 3, 2, 0, 0, 2
	check(has(tailor.O.Rows()[1].where, "you are short of 4 "), "the materials of what is left to make: " .. tailor.O.Rows()[1].where)
	t.n, t.had = 1, nil
	C_Item.GetItemCount = real
	local shown
	tailor.O.Show = function(who) shown = who end
	tailor.O.Rows()[1].click()
	eq(shown, "Asks Around", "a click opens the order")
	tailor.O.Done(t)
	eq(#tailor.O.Rows(), 0, "done: gone")
	check(o ~= nil and moved == 2, "and said")
	-- With one's own materials: what is left once they are counted.
	buyer, tailor = pair()
	buyer.O.DraftSide(buyer.O.Draft("Sews Well", E(VEST)))
	buyer.O.DraftSide(buyer.O.drafts["Sews Well"])
	buyer.O.Send("Sews Well")
	run(5)
	tailor.O.Accept(tailor.O.List()[1])
	eq(tailor.O.Rows()[1].gold, 10 * G, "the materials' worth is not gain")
	tailor.A.Price = function() return nil end
	eq(tailor.O.Rows()[1].gold, nil, "not known: no figure")
end

-- ----------------------------------------------- the prices, by themselves

do
	local O = ns.Orders
	eq(O.Step(10 * G, 1), 12.5 * G, "a step up")
	eq(O.Step(10 * G, -1), 8 * G, "and down")
	eq(O.Step(100, -1), 0, "down to nothing")
	eq(O.Step(O.STEPS[#O.STEPS], 1), O.STEPS[#O.STEPS], "not past the last")
	for i = 2, #O.STEPS do check(O.STEPS[i] > O.STEPS[i - 1], "the steps go up") end
	eq(O.Fair({ cost = 100 * G, out = 1, room = 8 * G }, 1), 4 * G, "never more than half of what it saves")
	eq(O.Fair({ cost = 100 * G, out = 1, room = -5 * G }, 1), 10 * G, "(dearer than bought: the usual)")
	eq(O.Fair({ cost = 1 * G, out = 1 }, 1), 10 * SILVER, "small things, small fees")
	eq(O.Fair({ cost = 10, out = 1 }, 1), 5 * SILVER, "never less than five silver")
	eq(O.Fair(nil, 1), 50 * SILVER, "nothing known: half a gold")
end

X.finish("orders")
