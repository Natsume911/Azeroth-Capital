-- Azeroth Capital — orders between two players of the crafters' network
-- (Network.lua). Who found a crafter there orders a thing in a click: how
-- many, whose materials, how much; the crafter sees what it is worth and
-- accepts, asks another price or says no, in a click too. Then quick
-- phrases, each read in the reader's own language, the place where to
-- meet, and at the trade window what was agreed beside what is there.
--
-- What travels, from one to the other only, hidden like the rest of the
-- network, numbers and one letter codes:
--   1O<id>;<spell>;<n>;<b|c>;<copper>;<map>  the order: whose materials (the
--                       buyer's, the crafter's), what is paid in all, the
--                       zone the buyer is in (0: the game does not say)
--   1Y<id>;<copper>;<map>   agreed at this price (the crafter to the order,
--                       the buyer to another price asked), and the zone
--   1P<id>;<copper>     the crafter asks this price instead, once
--   1R<id>;<letter>     r received (the order, a price, a yes), a takes no
--                       orders now, u cannot make it, n no, x called off,
--                       d done; and how the order stands, to a message
--                       about one that is closed here
--   1S<id>;<k>;<map>;<x>;<y>  a phrase of the list (O.PHRASES); the place
--                       only with «I am here»
-- An order never changes: another price is another message, and what is
-- accepted is the price that was read. A word that did not arrive goes
-- again when the other copy is heard, so that both sides know the same.
--
-- Nothing is bound by it: no gold and no item moves here, only in the
-- game's own trade window, by the player's hand. The orders open and of
-- the last day (of the last thirty, while one has something of the other's)
-- stay in this account's saved data (`orders`); the words written are the
-- game's own chat (OrdersUI.lua), kept in memory only.

local _, ns = ...
local O = {}
ns.Orders = O

local floor, max, min = math.floor, math.max, math.min
local NONE = {}

O.ACK = 15 -- seconds for the other copy to say it has a message
O.TRIES, O.APART = 5, 60 -- how often it goes again, and how far apart: a minute, then two, three…
O.WAIT, O.DAY = 1800, 86400 -- an order nobody answered is closed after half an hour, any other a day after its last word; a closed one goes a day later
O.HELD = 30 * 86400 -- but not while one still has something of the other's: it is the only word of who has what
O.STALE = 120 -- a phrase the game kept back longer than this does not leave
O.INBOX, O.EACH, O.KEPT = 10, 3, 30 -- others' orders open at once, orders open with one player, orders saved
O.CRAFTS, O.TOP = 20, 999999999 -- how many crafts in an order, the most copper
O.ALERT, O.AGAIN = 60, 900 -- one alert a minute, one in a quarter of an hour for each player (new orders)
O.TALK, O.ROOM, O.TALKS = 100, 200, 12 -- lines kept of a player's talk, of everybody's; players in the list
O.ALL = "*" -- everybody's room, among the talks

O.talks = {}  -- name (or O.ALL) → { at, unread, lines = { { at, who, text, mine, note, id } } }
O.drafts = {} -- name → { spell, name, n, side, fee, touched }

local function T(it, en) return ns.T(it, en) end
local function net() return ns.Network end
local function me() return UnitGUID and UnitGUID("player") or nil end
local function after(seconds, fn)
	if C_Timer and C_Timer.After then C_Timer.After(seconds, function() ns.Safe(fn) end) end
end
local toMake = ""
local function changed()
	if ns.OrdersUI and ns.OrdersUI.Refresh then ns.OrdersUI.Refresh() end
	if ns.Artisans and ns.Artisans.Changed then ns.Artisans.Changed() end
	-- (The line under an open trade follows it.)
	local S = ns.Services
	if ns.OrdersUI and S and S.trade and not S.trade.done and S.TradeRefresh then S.TradeRefresh() end
	-- (And Today's rows, when what there is to make changed.)
	local now = {}
	for _, o in ipairs(ns.db and ns.db.orders and O.List() or NONE) do
		if O.ToMake(o) then now[#now + 1] = table.concat({ o.id, o.at, o.had or 0, o.given and 1 or 0 }, ":") end
	end
	now = table.concat(now, " ")
	if now ~= toMake then
		toMake = now
		if ns.Moved then ns.Moved() end
	end
end

-- ---------------------------------------------------------- who and where

-- The zone the character is in, by the game's number (0: not said).
function O.Map()
	if not (C_Map and C_Map.GetBestMapForUnit) then return 0 end
	local ok, map = pcall(C_Map.GetBestMapForUnit, "player")
	map = ok and not ns.Secret(map) and tonumber(map) or 0
	return map > 0 and map < 100000 and map or 0
end

-- A zone's name in the player's language; nil for a number the game does
-- not know.
function O.Zone(map)
	map = tonumber(map)
	if not (map and map > 0 and C_Map and C_Map.GetMapInfo) then return nil end
	local ok, info = pcall(C_Map.GetMapInfo, map)
	local name = ok and type(info) == "table" and info.name or nil
	return type(name) == "string" and not ns.Secret(name) and name ~= "" and ns.Plain(name) or nil
end

-- ------------------------------------------------------------- the orders

-- An order as saved: { id, who, mine (this character ordered), spell, n,
-- side = "b" | "c" (whose materials), pay (in all), ask (another price
-- asked), state = "new" | "price" | "yes" | "no" | "off" | "done", why (the
-- letter that closed it), at, last, me (the character's GUID), map (the
-- zone they are in), here (this side's, when it was said), got (the other copy has this side's last word), lost
-- (it does not answer), unsent, tries, told (the word goes again when they
-- are heard: how often it did, and when), yes (this side is who accepted), theirs (done, they say); and of
-- the trades that went through: paid (copper, to the crafter), moved =
-- { [itemID] = n } (the buyer's materials handed over), given (all of
-- them), had (how many of the thing handed over), over (all of it), look (an
-- enchant was put on the buyer's item, not known to be the one); out (this
-- side's last word left the game).
local OPEN = { new = true, price = true, yes = true }
local STATE = { new = true, price = true, yes = true, no = true, off = true, done = true }
function O.IsOpen(o) return OPEN[o.state] or false end

local function count(v, top)
	v = tonumber(v)
	return v and v >= 0 and v <= top and floor(v) or nil
end
local TOPS = { id = 9999, spell = 9999999, n = O.CRAFTS, pay = O.TOP, at = math.huge, last = math.huge }
local MORE = { "ask", "map", "here", "paid", "had", "tries", "told", "said" }
local function valid(o)
	if not (type(o) == "table" and type(o.who) == "string" and STATE[o.state] and (o.side == "b" or o.side == "c")) then return false end
	-- (What a damaged file has in place of numbers.)
	for k, top in pairs(TOPS) do
		o[k] = count(o[k], top)
		if not o[k] then return false end
	end
	for _, k in ipairs(MORE) do if o[k] ~= nil then o[k] = count(o[k], O.TOP * 10) end end
	if o.n < 1 or o.state == "price" and not o.ask then return false end
	if type(o.moved) ~= "table" then o.moved = nil end
	if type(o.spot) ~= "table" then o.spot = nil end
	return true
end

-- What is still to be paid.
local function due(o) return max(0, o.pay - (o.paid or 0)) end
-- Whether something is left to settle after a trade that went through: goods
-- or gold of one in the other's hands, or a thing handed over and not paid.
local function unsettled(o)
	if o.state == "done" then return false end
	if o.over then return due(o) > 0 end
	if (o.paid or 0) > 0 or (o.had or 0) > 0 then return true end
	for _, n in pairs(o.moved or NONE) do if (tonumber(n) or 0) > 0 then return true end end
	return false
end
O.Unsettled = unsettled

-- One too many: the oldest closed order of whoever has the most of them (so
-- that one who orders and withdraws pushes out only their own), else the
-- oldest; one still to settle last of all.
local function spareOne(list)
	local many, at = {}, nil
	for _, o in ipairs(list) do if not OPEN[o.state] and not unsettled(o) then many[o.who] = (many[o.who] or 0) + 1 end end
	for i, o in ipairs(list) do
		if not OPEN[o.state] and not unsettled(o) and (not at or many[o.who] > many[list[at].who]) then at = i end
	end
	for i, o in ipairs(at and NONE or list) do if not unsettled(o) then at = i break end end
	return at or 1
end

-- The saved orders, the old ones gone; every character's.
local function store(now)
	local db = ns.db
	if not db then return {} end
	now = now or ns.Now()
	local list = type(db.orders) == "table" and db.orders or {}
	for i = #list, 1, -1 do
		local o = list[i]
		if not valid(o) or now < o.at - 60 then
			table.remove(list, i)
		else
			local idle, day = now - o.last, unsettled(o) and O.HELD or O.DAY
			if OPEN[o.state] and idle > (o.state == "yes" and day or O.WAIT) then
				o.old = o.state == "yes" or nil -- (it was agreed)
				o.state, o.why, o.last = "off", "t", now
			elseif not OPEN[o.state] and idle > day then
				table.remove(list, i)
			end
		end
	end
	while #list > O.KEPT do table.remove(list, spareOne(list)) end
	db.orders = #list > 0 and list or nil
	return list
end

-- This character's orders, the last touched first; `who`: with them only.
function O.List(who)
	local out, guid = {}, me()
	for _, o in ipairs(store()) do
		if o.me == guid and (not who or o.who == who) then out[#out + 1] = o end
	end
	table.sort(out, function(a, b)
		if O.IsOpen(a) ~= O.IsOpen(b) then return O.IsOpen(a) end
		if a.last ~= b.last then return a.last > b.last end
		return a.id < b.id
	end)
	return out
end

local function find(who, id, mine)
	for _, o in ipairs(O.List(who)) do
		if o.id == id and (mine == nil or (o.mine or false) == mine) then return o end
	end
	return nil
end

local function add(o)
	local list = store()
	o.at, o.last, o.me = ns.Now(), ns.Now(), me()
	list[#list + 1] = o
	ns.db.orders = list
	store()
	return o
end

local function set(o, state, why)
	o.state, o.why, o.last, o.tries, o.told = state, why, ns.Now(), nil, nil
	if ns.News and ns.News.Forget and not OPEN[state] then ns.News.Forget("craftorder") end
end

-- Orders of others waiting for this character's answer.
function O.Waiting()
	local n = 0
	for _, o in ipairs(O.List()) do if not o.mine and o.state == "new" then n = n + 1 end end
	return n
end

-- The name of what is ordered, in the game's words.
function O.Name(spell)
	local e = ns.Artisans.Entry(spell)
	return e and type(e.name) == "string" and e.name ~= "" and e.name or "#" .. tostring(spell)
end
function O.What(o) return (o.n > 1 and (o.n .. " × ") or "") .. O.Name(o.spell) end

-- Whether a recipe is an enchant: it makes nothing to hand over.
function O.Enchant(spell)
	local e, rec = ns.Artisans.Entry(spell), ns.Artisans.Record(spell)
	return e ~= nil and e.slug == "enchanting" and not tonumber(e.out) and not (type(rec) == "table" and tonumber(rec.out)) or false
end

-- What a recipe asks for and makes: { r, out, min, max }, or nil.
local function record(spell)
	local rec = ns.Artisans.Record(spell)
	return type(rec) == "table" and type(rec.r) == "table" and rec or nil
end

-- ------------------------------------------------------------- the prices

-- The steps a price goes up and down by: nothing is typed.
O.STEPS = { 100, 200, 500, 1000, 2000, 3000, 5000, 7500, 10000, 15000, 20000, 25000, 30000, 40000, 50000, 60000, 80000, 100000, 125000, 150000, 200000, 250000,
	300000, 400000, 500000, 600000, 800000, 1000000, 1250000, 1500000, 2000000, 2500000, 3000000, 4000000, 5000000, 7500000, 10000000, 20000000, 50000000, 100000000 }
function O.Step(v, way)
	if way > 0 then
		for _, s in ipairs(O.STEPS) do if s > v then return s end end
		return v
	end
	for i = #O.STEPS, 1, -1 do if O.STEPS[i] < v then return O.STEPS[i] end end
	return 0
end
local function nearest(v)
	local best = O.STEPS[1]
	for _, s in ipairs(O.STEPS) do if math.abs(s - v) < math.abs(best - v) then best = s end end
	return best
end

-- What the product of `n` crafts costs already made, listing after listing:
-- the first ones on sale are the cheap ones. nil when it is not known.
local function made(p, n)
	if not (p and p.auction) then return nil end
	local low = n > 1 and ns.GetPrice and tonumber((ns.GetPrice(p.out))) or 0
	return low > 0 and ns.Artisans.Bought(p.out, (p.units or 1) * n, low) or p.auction * n
end

-- A fair fee for `n` crafts: a tenth of what the materials are worth (for
-- an enchant, the usual tip when it is known), never more than half of what
-- having it made saves on buying it.
function O.Fair(p, n)
	local S = ns.Services
	local base = p and p.cost and p.cost * 0.1 or nil
	if p and not p.out then
		local tip = S.TipMedian and S.TipMedian()
		if tonumber(tip) and tip > 0 then base = tip end
	end
	base = (base or 5000) * n
	local all = made(p, n)
	local room = p and p.room and (all and p.cost and all - p.cost * n or p.room * n) or 0
	if room > 0 then base = min(base, room / 2) end
	return nearest(max(500, base))
end

-- What a draft comes to: { p (Artisans.lua A.Price), cost (the materials
-- for all, nil when a price is missing), pay (to the crafter in all), total
-- (with one's own materials counted), bought (already made at the auction
-- house, nil when unknown), dear (it costs less already made) }.
function O.Quote(d)
	local p = ns.Artisans.Price({ spell = d.spell })
	local q = { p = p, cost = p and p.cost and p.cost * d.n or nil }
	q.pay = d.fee
	if d.side == "c" and q.cost then q.pay = math.ceil(q.cost / 1000) * 1000 + d.fee end
	q.pay = min(O.TOP, q.pay)
	if q.cost then q.total = d.side == "c" and q.pay or q.cost + d.fee end
	q.bought = made(p, d.n)
	q.dear = q.total and q.bought and q.total > q.bought or false
	return q
end

-- Whether an order can be made for a recipe: not for what binds to who
-- makes it, or what the game says nothing of.
function O.CanOrder(e)
	if not (e and tonumber(e.spell)) then return false end
	local p = ns.Artisans.Price(e)
	return not (p and p.way == "bound")
end

-- A draft for a player: with one's own materials when they are all held,
-- else with the crafter's (if their value is known), at a fair price.
function O.Draft(who, e)
	if not (type(who) == "string" and O.CanOrder(e)) then return nil end
	local p = ns.Artisans.Price(e)
	local all = p and p.m and p.m.all
	local d = { spell = e.spell, name = e.name or O.Name(e.spell), n = 1, side = (all or not (p and p.cost)) and "b" or "c" }
	d.one = O.Enchant(e.spell) or nil
	d.fee = O.Fair(p, 1)
	O.drafts[who] = d
	return d
end
-- (An enchant is one: each needs its own item in its own trade.)
function O.DraftN(d, way)
	d.n = d.one and 1 or max(1, min(O.CRAFTS, d.n + way))
	if not d.touched then d.fee = O.Fair(ns.Artisans.Price({ spell = d.spell }), d.n) end
end
function O.DraftFee(d, way) d.fee, d.touched = min(O.TOP, O.Step(d.fee, way)), true end
-- (With the crafter's materials only when their value is known: the price
-- is made of it.)
function O.DraftSide(d)
	if d.side == "c" then d.side = "b" return true end
	if not O.Quote(d).cost then return false end
	d.side = "c"
	return true
end

-- ----------------------------------------------------------- the talks

local function talk(who, create)
	local t = O.talks[who]
	if not t and create then
		t = { at = ns.Now(), unread = 0, lines = {} }
		O.talks[who] = t
	end
	return t
end
O.Talk = talk

-- A line in a talk: { who (nil: the addon's own words), text, mine, note,
-- id (the game's number for the line: its menu can report it) }.
function O.Add(who, line)
	local t = talk(who, true)
	line.at, t.at = ns.Now(), ns.Now()
	t.lines[#t.lines + 1] = line
	while #t.lines > (who == O.ALL and O.ROOM or O.TALK) do table.remove(t.lines, 1) end
	t.made = (t.made or 0) + 1
	if not line.mine and not line.quiet and not (ns.OrdersUI and ns.OrdersUI.Showing and ns.OrdersUI.Showing(who)) then t.unread = t.unread + 1 end
	if ns.OrdersUI and ns.OrdersUI.Line then
		ns.OrdersUI.Line(who, line)
		ns.OrdersUI.Refresh()
	end
	return line
end
local function note(who, text, quiet) return O.Add(who, { text = text, note = true, quiet = quiet }) end

function O.Read(who)
	local t = O.talks[who]
	if t then t.unread = 0 end
end
function O.Unread(who)
	if who then return O.talks[who] and O.talks[who].unread or 0 end
	local n = 0
	for _, t in pairs(O.talks) do n = n + t.unread end
	return n
end

-- The players of the list: who has an order open first, then the last
-- heard; { who, order (the one open, if any), unread }.
function O.People()
	local seen, out = {}, {}
	for _, o in ipairs(O.List()) do
		local x = seen[o.who]
		if not x then
			x = { who = o.who, at = o.last }
			seen[o.who], out[#out + 1] = x, x
		end
		if O.IsOpen(o) then x.open = (x.open or 0) + 1 end
		x.order = x.order or o
	end
	for who, t in pairs(O.talks) do
		if who ~= O.ALL then
			local x = seen[who]
			if x then
				x.at = max(x.at, t.at)
			else
				x = { who = who, at = t.at }
				seen[who], out[#out + 1] = x, x
			end
			x.unread = t.unread
		end
	end
	for who in pairs(O.drafts) do
		if not seen[who] then out[#out + 1] = { who = who, at = ns.Now() } end
	end
	table.sort(out, function(a, b)
		if (a.open or 0) > 0 ~= ((b.open or 0) > 0) then return (a.open or 0) > 0 end
		if a.at ~= b.at then return a.at > b.at end
		return a.who < b.who
	end)
	for i = #out, O.TALKS + 1, -1 do out[i] = nil end
	return out
end

-- Whom the player took off the book (`who`), or everybody with the book
-- turned off: their open orders are called off, and no name stays.
function O.Drop(who)
	for _, o in ipairs(O.List(who)) do
		if O.IsOpen(o) then
			local no = not o.mine and o.state ~= "yes"
			if O.On() then net().Straight(o.who, string.format("R%d;%s", o.id, no and "n" or "x")) end
			set(o, "off", "m")
		end
	end
	local list = type(ns.db and ns.db.orders) == "table" and ns.db.orders or {}
	for i = #list, 1, -1 do if not who or type(list[i]) ~= "table" or list[i].who == who then table.remove(list, i) end end
	if ns.db and #list == 0 then ns.db.orders = nil end
	if ns.News and ns.News.Forget then ns.News.Forget("craftorder") end
	O.Forget(who)
end

-- Takes a player off the list; with an order open, that is called off first
-- (by its own button): false.
function O.Close(who)
	for _, o in ipairs(O.List(who)) do if O.IsOpen(o) then return false end end
	O.talks[who], O.drafts[who] = nil, nil
	local list = store()
	for i = #list, 1, -1 do if list[i].who == who and list[i].me == me() then table.remove(list, i) end end
	store()
	changed()
	return true
end

-- One closed with something to give back, settled since between the two (by
-- mail, in a trade after it): off the list.
function O.Settled(o)
	if O.IsOpen(o) then return false end
	local list = store()
	for i = #list, 1, -1 do if list[i] == o then table.remove(list, i) end end
	changed()
	return true
end

-- ------------------------------------------------------------ the sending

-- This side's last word on an order, as it goes to the other; nil when it is
-- their turn, or it closed by itself.
local function word(o)
	-- (The zone of when the player clicked: sent again, it says no newer one.)
	local here = count(o.here, 99999) or 0
	if o.state == "new" and o.mine then return string.format("O%d;%d;%d;%s;%d;%d", o.id, o.spell, o.n, o.side, o.pay, here) end
	if o.state == "price" and not o.mine and o.ask then return string.format("P%d;%d", o.id, o.ask) end
	if o.state == "yes" and o.yes then return string.format("Y%d;%d;%d", o.id, o.pay, here) end
	if o.state == "done" then return string.format("R%d;d", o.id) end
	if o.why == "m" then return string.format("R%d;%s", o.id, o.state == "no" and "n" or "x") end
	return nil
end

-- Sends it. The other copy says that it has it (R…;r); not said in ACK
-- seconds, or the player not in the game: the window says so, and the word
-- goes again when they are heard (O.Seen).
local function tell(o)
	local text, state = word(o), o.state
	if not text then return end
	-- (That an order is closed is not confirmed: it is said again, twice.)
	o.unsent, o.lost, o.got, o.told, o.out = not OPEN[state] or nil, nil, nil, ns.Now(), nil
	local function missed()
		if o.state ~= state or o.got then return end
		o.unsent, o.lost = true, true
		changed()
	end
	local put = O.On() and net().To(o.who, text, function(left)
		if not left then
			-- (Known not to have reached them: not one of the times it was said.)
			if o.state == state then o.tries = max(0, (o.tries or 0) - 1) end
			return missed()
		end
		if o.state == state then o.out = true end
		if OPEN[state] then after(O.ACK, missed) end
		changed()
	end, function()
		-- (Kept back by the game while the order closed: nothing to say any more.)
		if ns.db then store() end
		return not OPEN[state] or O.IsOpen(o) or o.state == "done"
	end)
	if not put then missed() end
end

-- After a /reload, or with the network turned off, nobody waits any more for
-- the other copy to confirm: what it did not goes again when it is heard.
function O.Unsaid()
	for _, o in ipairs(store()) do if not o.got and word(o) then o.unsent = true end end
end

-- Whether orders can go and come: the network on, and the player taking
-- them.
function O.On() return net() ~= nil and net().On() end
function O.Taking() return O.On() and ns.db.settings.networkPause ~= true end
function O.SetTaking(on)
	if not ns.db then return end
	ns.db.settings.networkPause = not on and true or nil
	changed()
end

local function openWith(who)
	local n = 0
	for _, o in ipairs(O.List(who)) do if O.IsOpen(o) then n = n + 1 end end
	return n
end

-- Sends a player's draft, on the player's click. Returns the order; nil and
-- why otherwise.
-- (`seen`: the price on the button; worth another by now, it is shown again
-- and not sent.)
function O.Send(who, seen)
	local d = O.drafts[who]
	if not d then return nil end
	if not O.On() then return nil, T("Accendi prima la rete.", "Turn the network on first.") end
	if openWith(who) >= O.EACH then return nil, T("Hai già tre ordini aperti con questo giocatore.", "You already have three orders open with this player.") end
	local q = O.Quote(d)
	if d.side == "c" and not q.cost then return nil, T("Il valore dei materiali non è noto: scansiona la casa d'aste.", "The materials' value is not known: scan the auction house.") end
	if seen and seen ~= q.pay then return nil, T("Il prezzo è cambiato: guardalo e premi di nuovo.", "The price has changed: look at it and press again.") end
	-- (The same thing not answered yet: this one takes its place, as it does
	-- on the other side.)
	for _, o in ipairs(O.List(who)) do if o.mine and o.state == "new" and o.spell == d.spell then set(o, "off", "t") end end
	local id
	repeat id = math.random(1, 9999) until not find(who, id)
	local o = add({ id = id, who = who, mine = true, spell = d.spell, n = d.n, side = d.side, pay = q.pay, state = "new", here = O.Map() })
	O.drafts[who] = nil
	talk(who, true)
	tell(o)
	note(who, string.format(T("Hai ordinato %s.", "You ordered %s."), O.What(o)), true)
	changed()
	return o
end

-- The player's answers, each a click.
-- (`seen`: the price on the button; another one by now is not accepted.)
function O.Accept(o, seen)
	local price = o.mine and o.state == "price" and o.ask or not o.mine and o.state == "new" and o.pay or nil
	if not price or seen and seen ~= price or not O.On() then return false end
	o.pay, o.ask, o.yes, o.here = price, nil, true, O.Map()
	set(o, "yes")
	tell(o)
	note(o.who, string.format(T("Hai accettato: %s, %s.", "You accepted: %s, %s."), O.What(o), ns.Coins(price)), true)
	changed()
	return true
end
-- Another price, once for an order: yes or no is the buyer's.
function O.Counter(o, price)
	price = count(price, O.TOP)
	if o.mine or not price or price == 0 or o.state ~= "new" or not O.On() then return false end
	o.ask = price
	set(o, "price")
	tell(o)
	note(o.who, string.format(T("Hai chiesto %s.", "You asked %s."), ns.Coins(price)), true)
	changed()
	return true
end
-- «No» to an order (the crafter), or the order called off (either side).
function O.Refuse(o)
	if not O.IsOpen(o) then return false end
	local no = not o.mine and o.state ~= "yes"
	set(o, no and "no" or "off", "m")
	tell(o)
	note(o.who, no and T("Hai detto di no.", "You said no.") or T("Hai annullato l'ordine.", "You called the order off."), true)
	changed()
	return true
end
-- Done: by the player's click, or at the trade that closed it (O.Traded).
function O.Done(o)
	if o.state ~= "yes" then return false end
	set(o, "done")
	tell(o)
	if o.mine then
		-- (With whom an order went well: in the book, with the rest of them.)
		local r = ns.Artisans.Book()[o.who]
		if type(r) == "table" then r.d = min(999, (tonumber(r.d) or 0) + 1) end
	end
	note(o.who, string.format(T("Fatto: %s.", "Done: %s."), O.What(o)), true)
	changed()
	return true
end
-- How many orders went well with a crafter of the book.
function O.Good(who)
	local r = ns.Artisans.Book()[who]
	return type(r) == "table" and tonumber(r.d) or 0
end

-- The phrases, each said in the reader's language: { what the button says,
-- what is read }. The fourth takes the place along.
O.HERE = 4
O.PHRASES = {
	{ function() return T("Arrivo", "On my way") end, function() return T("Arrivo.", "I am on my way.") end },
	{ function() return T("5 minuti", "5 minutes") end, function() return T("Dammi cinque minuti.", "Give me five minutes.") end },
	{ function() return T("Dove sei?", "Where are you?") end, function() return T("Dove sei?", "Where are you?") end },
	{ function() return T("Sono qui", "I am here") end, function() return T("Sono qui.", "I am here.") end },
	{ function() return T("Pronto", "Ready") end, function() return T("È pronto: vieni pure a prenderlo.", "It is ready: come and get it.") end },
	{ function() return T("Grazie", "Thanks") end, function() return T("Grazie!", "Thank you!") end },
}

local function waiting() return T("Aspetta a partire: adesso il gioco trattiene i messaggi degli addon.", "Waiting to leave: the game is holding back addon messages right now.") end

-- A phrase to the other side of an open order, on the player's click.
function O.Say(o, k)
	local phrase = O.PHRASES[k]
	if not (phrase and O.IsOpen(o) and O.On()) then return false end
	local map, x, y = 0, 0, 0
	if k == O.HERE then
		map = O.Map()
		local at, px, py
		if ns.PlayerPosition then at, px, py = ns.PlayerPosition() end
		if at and at == map then x, y = floor(px * 10 + 0.5), floor(py * 10 + 0.5) end
	end
	local at, held = ns.Now(), net().Held and net().Held() or false
	local zone = k == O.HERE and O.Zone(map)
	local function said() O.Add(o.who, { who = T("Tu", "You"), mine = true, text = phrase[2]() .. (zone and " (" .. zone .. ")" or "") }) end
	local put = net().To(o.who, string.format("S%d;%d;%d;%d;%d", o.id, k, map, x, y), function(left, gone)
		if left then return held and said() end
		note(o.who, gone and T("Non è partito: non è in linea.", "It did not leave: they are not online.") or T("Il gioco non l'ha fatto partire: riprova tra poco.", "The game did not let it leave: try again in a while."))
	end, function() return O.IsOpen(o) and ns.Now() - at <= O.STALE end)
	if not put then return false end -- (the same one is on its way already)
	if o.state == "yes" then o.last = ns.Now() end
	-- (Kept back by the game: it is said when it leaves.)
	if held then note(o.who, waiting(), true) else said() end
	changed()
	return true
end

-- ---------------------------------------------------------- the receiving

local rung, rungOf = nil, {}
-- An alert: the middle of the screen, a sound when the player has them on,
-- and the news, saved without the name.
local function ring(o, text)
	if not ns.Notify or ns.OrdersUI and ns.OrdersUI.Showing and ns.OrdersUI.Showing(o.who) then return end
	ns.Notify("crafters", text, { key = "craftorder", action = "orders", urgent = not ns.InCombat(), sound = ns.Services.SoundOn and ns.Services.SoundOn() })
end
local function ringNew(o)
	local now = ns.Now()
	for who, at in pairs(rungOf) do if now - at > O.AGAIN or now < at then rungOf[who] = nil end end
	if rungOf[o.who] or rung and now >= rung and now - rung < O.ALERT then return end
	rung, rungOf[o.who] = now, now
	ring(o, string.format(T("Un ordine per te: %s, %s.", "An order for you: %s, %s."), O.What(o), ns.Coins(o.pay)))
end

-- How an order stands here, for a copy that thinks otherwise.
local function stands(o)
	if not o then return "x" end
	if OPEN[o.state] then return "r" end
	return o.state == "done" and "d" or o.state == "no" and not o.mine and "n" or "x"
end
local function back(name, id, code) return net().Back(name, "R" .. id .. ";" .. code) end

local function incoming(name, m)
	-- (An order does not change: the same one again only hears how it stands.)
	-- (The number of one of this side's own, by chance: a new order takes
	-- another.)
	local before = find(name, m.id)
	if before then return back(name, m.id, before.mine and "a" or stands(before)) end
	if not O.Taking() then return back(name, m.id, "a") end
	local _, mine = ns.Artisans.Own(m.spell)
	if not mine or not O.CanOrder({ spell = m.spell }) or m.n > 1 and O.Enchant(m.spell) then return back(name, m.id, "u") end
	local all, theirs, waiting = 0, 0, {}
	for _, o in ipairs(O.List()) do
		if not o.mine and O.IsOpen(o) then
			-- The same thing again, not answered yet: the new one takes its place.
			if o.who == name and o.spell == m.spell and o.state == "new" then
				set(o, "off", "x")
			else
				all, theirs = all + 1, theirs + (o.who == name and 1 or 0)
				if o.state == "new" then
					waiting[o.who] = waiting[o.who] or {}
					table.insert(waiting[o.who], o)
				end
			end
		end
	end
	if theirs >= O.EACH then return back(name, m.id, "a") end
	if all >= O.INBOX then
		-- Full: who has more than one waiting makes room for who has none.
		local most
		for who, l in pairs(waiting) do if who ~= name and #l > 1 and (not most or #l > #waiting[most] or #l == #waiting[most] and who < most) then most = who end end
		if theirs > 0 or not most then return back(name, m.id, "a") end
		local o = waiting[most][1]
		for _, x in ipairs(waiting[most]) do if x.at < o.at then o = x end end
		set(o, "off", "t")
		back(o.who, o.id, "a")
	end
	local o = add({ id = m.id, who = name, spell = m.spell, n = m.n, side = m.side, pay = m.pay, state = "new", map = m.map > 0 and m.map or nil })
	back(name, m.id, "r")
	note(name, string.format(T("Ti ordina %s.", "Orders %s from you."), O.What(o)))
	ringNew(o)
	changed()
end

-- A message of an order, from a player the network listens to.
function O.Heard(name, m)
	if m.op == "O" then return incoming(name, m) end
	local o = find(name, m.id)
	-- Closed here, open there: they hear it. (Never an answer to an answer.)
	if not o or not O.IsOpen(o) then
		if m.op ~= "R" then back(name, m.id, stands(o)) end
		return
	end
	if m.op == "S" then
		local phrase = O.PHRASES[m.k]
		if not phrase then return end
		local text = phrase[2]()
		if m.k == O.HERE then
			local zone = O.Zone(m.map)
			if zone then
				o.map = m.map
				o.spot = (m.x > 0 or m.y > 0) and { map = m.map, x = m.x / 10, y = m.y / 10 } or nil
				text = text .. " (" .. zone .. ")"
			end
		end
		O.Add(name, { who = name, text = text })
		if o.state == "yes" then
			o.last = ns.Now()
			-- (In the talk, and once in a while on the screen.)
			local now = ns.Now()
			if not o.said or now - o.said > O.ALERT then
				o.said = now
				ring(o, string.format(T("Per l'ordine di %s: %s", "About the order of %s: %s"), O.Name(o.spell), text))
			end
		end
	elseif m.op == "R" and m.code == "r" then
		if not word(o) then return end
		-- (The time to answer runs from when it arrived.)
		if not o.got and o.state ~= "yes" then o.last = ns.Now() end
		o.got, o.lost, o.unsent = true, nil, nil
	elseif m.op == "R" and (m.code == "a" or m.code == "u" or m.code == "n") and o.state ~= "yes" then
		if not o.mine then return end
		set(o, "no", m.code)
		local text = m.code == "a" and T("Adesso non prende ordini.", "They take no orders now.") or m.code == "u" and T("Il personaggio in linea non può farlo.", "The character online cannot make it.") or T("Ha detto di no.", "They said no.")
		note(name, text)
		ring(o, string.format(T("Il tuo ordine di %s: niente da fare.", "Your order of %s: no luck."), O.Name(o.spell)))
	elseif m.op == "R" and (m.code == "x" or m.code == "n") then
		-- (A «no» that crossed the buyer's yes calls the order off. To a yes
		-- they never had: it had closed there, perhaps by itself.)
		local agreed = o.state == "yes"
		set(o, "off", agreed and o.yes and not o.got and m.code == "x" and "e" or "x")
		note(name, o.why == "e" and T("Da loro l'ordine era già chiuso.", "The order was already closed on their side.") or T("Ha annullato l'ordine.", "They called the order off."))
		if agreed or o.mine then ring(o, string.format(T("L'ordine di %s è stato annullato.", "The order of %s was called off."), O.Name(o.spell))) end
	elseif m.op == "R" and m.code == "d" then
		if o.mine and o.state ~= "yes" then
			-- (Accepted and done there while this side was away.)
			set(o, "off", "d")
			note(name, T("Per loro è fatto: chiuso.", "For them it is done: closed."))
			return changed()
		end
		if o.state ~= "yes" or o.theirs then return end
		o.theirs, o.last = true, ns.Now()
		note(name, T("Per loro è fatto.", "For them it is done."))
	elseif m.op == "P" then
		-- (Once: the price on the screen does not move.)
		if o.mine and o.state == "price" and m.pay == o.ask then return back(name, m.id, "r") end
		if not o.mine or o.state ~= "new" or m.pay == 0 then return end
		o.ask, o.lost, o.unsent = m.pay, nil, nil
		set(o, "price")
		back(name, m.id, "r")
		note(name, string.format(T("Chiede %s.", "Asks %s."), ns.Coins(m.pay)))
		ring(o, string.format(T("Per %s ti chiedono %s.", "For %s they ask %s."), O.Name(o.spell), ns.Coins(m.pay)))
	elseif m.op == "Y" then
		-- Only at the price this side has said, and in its turn.
		if o.state == "yes" and not o.yes and m.pay == o.pay then return back(name, m.id, "r") end
		if o.mine and o.state == "new" and m.pay == o.pay or not o.mine and o.state == "price" and m.pay == o.ask then
			o.pay, o.ask, o.lost, o.unsent = m.pay, nil, nil, nil
			o.map = m.map > 0 and m.map or o.map
			set(o, "yes")
			back(name, m.id, "r")
			local zone = O.Zone(o.map)
			note(name, zone and string.format(T("Ha accettato, ed è a %s.", "They accepted, and are in %s."), zone) or T("Ha accettato.", "They accepted."))
			ring(o, string.format(T("Ordine accettato: %s, %s.", "Order accepted: %s, %s."), O.What(o), ns.Coins(o.pay)))
		else
			return
		end
	else
		return
	end
	changed()
end

-- The network heard that a player is not in the game, or left: what was not
-- said to have come goes again when they are back.
function O.Gone(name)
	if not (ns.db and ns.db.orders) then return end
	for _, o in ipairs(O.List(name)) do
		if O.IsOpen(o) or ns.Now() - o.last < 30 then
			o.lost = true
			if not o.got and word(o) then o.unsent = true end
			changed()
		end
	end
end

-- A player's copy is heard: the word they missed goes again, a few times at
-- most (a copy without orders never says that it has it).
function O.Seen(name)
	if not (ns.db and ns.db.orders) then return end
	for _, o in ipairs(O.List(name)) do
		if o.unsent and word(o) then
			local open, tries = O.IsOpen(o), o.tries or 0
			if tries < (open and O.TRIES or 2) and ns.Now() - (o.told or 0) >= (open and tries or tries + 1) * O.APART then
				o.tries = tries + 1
				tell(o)
			end
		elseif o.lost and not o.unsent then
			o.lost = nil
			changed()
		end
	end
end

-- -------------------------------------------------- the invite, the trade

function O.Invite(who)
	local ok, why = ns.Services.InviteRoom()
	if not ok then return false, why end
	local P = C_PartyInfo
	local fn = type(P) == "table" and type(P.InviteUnit) == "function" and P.InviteUnit or InviteUnit
	return type(fn) == "function" and (pcall(fn, who)) or false
end

-- The unit a player is now: the target, or one of the group; nil otherwise.
function O.Unit(who)
	local units = { "target" }
	for i = 1, 4 do units[#units + 1] = "party" .. i end
	for i = 1, IsInRaid and IsInRaid() and 40 or 0 do units[#units + 1] = "raid" .. i end
	for _, unit in ipairs(units) do if ns.Services.Same(ns.Services.UnitName(unit), who) then return unit end end
	return nil
end

-- Opens the game's trade with a player, on the player's click.
function O.Trade(who)
	local unit = O.Unit(who)
	if not unit then return false, T("Prima invitalo nel gruppo, o prendilo come bersaglio.", "Invite them to your group first, or target them.") end
	return type(InitiateTrade) == "function" and (pcall(InitiateTrade, unit)) or false
end

-- How many of the thing an order means, and its number; true at last for an
-- enchant, nothing when the client does not know what the recipe makes.
local function product(o, rec)
	local e = ns.Artisans.Entry(o.spell)
	local out = rec and tonumber(rec.out) or e and tonumber(e.out) or nil
	return out, out and o.n * max(1, rec and tonumber(rec.min) or 1) or nil, not out and O.Enchant(o.spell)
end
-- Whether the enchant the trade window names is the one ordered: by the last
-- part of the recipe's name («Enchant Weapon - Crusader»: «Crusader»); some
-- are shown by what they give instead, and then nobody can say.
local function same(o, text)
	if type(text) ~= "string" then return false end
	local fold = ns.Services.Fold
	local name = O.Name(o.spell)
	text = fold(text)
	return text == fold(name:match("^.* %- (.+)$") or name) or text == fold(name)
end

-- The materials of an order: { { id, n } … }; none with the crafter's own.
local function materials(o, rec)
	local by, out = {}, {}
	for _, x in ipairs(rec and o.side == "b" and rec.r or NONE) do
		local id, n = tonumber(x[1]), (tonumber(x[2]) or 1) * o.n
		if id and by[id] then
			by[id][2] = by[id][2] + n
		elseif id then
			by[id] = { id, n }
			out[#out + 1] = by[id]
		end
	end
	return out
end
local function itemName(id) return ns.Terminal and ns.Terminal.Name and ns.Terminal.Name(id) or "#" .. id end
local function moved(o, id) return type(o.moved) == "table" and tonumber(o.moved[id]) or 0 end
-- Of the materials, what is still to hand over once `there` is in the trade
-- (and what earlier trades moved).
local function lacking(o, list, there)
	local out = {}
	for _, x in ipairs(list) do
		local n = x[2] - moved(o, x[1]) - (there[x[1]] or 0)
		if n > 0 then out[#out + 1] = { x[1], n } end
	end
	return out
end
local function listed(list)
	local out = {}
	for i, x in ipairs(list) do if i <= 3 then out[i] = x[2] .. " " .. itemName(x[1]) end end
	return table.concat(out, ", ") .. (#list > 3 and "…" or "")
end

-- How much what is in the trade speaks of an order: 3 the thing itself (or
-- the enchant, by its spell or its name), 2 all its materials, or an enchant
-- that cannot be told, 1 some of its materials (or that enchant, for an order
-- that has had one), 0 nothing.
local function speaks(o, snap, cast)
	if o.over then return 0 end -- (only the money is left)
	local rec = record(o.spell)
	local out, _, enchant = product(o, rec)
	local toBuyer, toCrafter = o.mine and snap.items or snap.mine, o.mine and snap.mine or snap.items
	local n = out and (toBuyer[out] or 0) > 0 and 3 or 0
	if enchant then
		local text = o.mine and snap.enchMine or not o.mine and snap.ench or nil
		if not o.mine and cast then n = cast == o.spell and 3 or 0 elseif text then n = same(o, text) and 3 or o.look and 1 or 2 end
	end
	local mats = materials(o, rec)
	if n < 2 and #mats > 0 and not o.given then
		for _, x in ipairs(mats) do if (toCrafter[x[1]] or 0) > 0 then n = max(n, 1) end end
		if n == 1 and #lacking(o, mats, toCrafter) == 0 then n = 2 end
	end
	return n
end

-- What is in the trade, shared out among the orders agreed with that player:
-- { { o, snap (its part of it, as S.TradeRead's; back = { [id] = n }: the
-- materials returned), handed (the thing is there), touched } … }, the one
-- to show first at the head; and what this side puts in for none of them:
-- { { id, n } … }. `chosen`: the one the player is looking at. Each takes
-- only what it still lacks: things, materials, money.
local EMPTY = { items = {}, mine = {}, gave = 0, got = 0 }
function O.Share(partner, snap, cast, chosen)
	snap = snap or EMPTY
	local parts = {}
	for _, o in ipairs(partner and O.List() or NONE) do
		if o.state == "yes" and ns.Services.Same(o.who, partner) then
			local n = speaks(o, snap, cast)
			-- (The thing itself says it before the window does. Nor does the window
			-- when the materials are the other side's, who chose them, or for an
			-- enchant already had. The exact price tells two enchants apart.)
			local key = n + (n > 0 and 8 or 0) + (n == 3 and 16 or 0)
			if chosen == o and (o.mine or n ~= 1) and not (o.look and snap.enchMine) then key = key + 4 end
			if o.mine and n == 2 and snap.enchMine and due(o) == snap.gave then key = key + 0.5 end
			-- (What was handed over and not paid is asked for before the rest.)
			if o.over then key = key + 0.25 end
			parts[#parts + 1] = { o = o, key = key, spoken = n > 0, snap = { items = {}, mine = {}, back = {}, gave = 0, got = 0 } }
		end
	end
	table.sort(parts, function(a, b)
		if a.key ~= b.key then return a.key > b.key end
		if a.o.at ~= b.o.at then return a.o.at < b.o.at end
		return a.o.id < b.o.id
	end)
	local pool = { items = {}, mine = {} }
	for side, all in pairs(pool) do for id, n in pairs(snap[side] or NONE) do all[id] = n end end
	local function take(p, from, to, id, n)
		n = min(n, pool[from][id] or 0)
		if n <= 0 then return end
		pool[from][id] = pool[from][id] - n
		p.snap[to][id] = (p.snap[to][id] or 0) + n
		p.touched = true
	end
	local ench, enchMine, item = snap.ench, snap.enchMine, snap.item
	for _, p in ipairs(parts) do
		local o, rec = p.o, record(p.o.spell)
		local out, want, enchant = product(o, rec)
		local toBuyer, toCrafter = o.mine and "items" or "mine", o.mine and "mine" or "items"
		if o.over then
			p.handed = true
		elseif out then
			take(p, toBuyer, toBuyer, out, want - (o.had or 0))
			p.handed = p.touched
		elseif enchant and o.mine and enchMine then
			p.snap.enchMine, enchMine, p.handed, p.touched = enchMine, nil, true, true
		elseif enchant and not o.mine and (ench or cast and item) and (not cast or cast == o.spell) then
			p.snap.ench, p.snap.item, ench, item, p.handed, p.touched = ench, item, nil, nil, true, true
		end
		for _, x in ipairs(materials(o, rec)) do take(p, toCrafter, toCrafter, x[1], x[2] - moved(o, x[1])) end
	end
	-- Materials that come back.
	for _, p in ipairs(parts) do
		for _, x in ipairs(materials(p.o, record(p.o.spell))) do take(p, p.o.mine and "items" or "mine", "back", x[1], moved(p.o, x[1])) end
	end
	-- The money: for what is handed over first, then in advance; with things
	-- going both ways, what the two owe each other and did not put in is
	-- counted.
	local money, ways, owed = { gave = snap.gave or 0, got = snap.got or 0 }, { gave = 0, got = 0 }, { gave = 0, got = 0 }
	for _, p in ipairs(parts) do
		local k = p.o.mine and "gave" or "got"
		ways[k] = ways[k] + 1
		if p.handed then owed[k] = owed[k] + due(p.o) end
	end
	parts.mutual = max(0, min(owed.gave - money.gave, owed.got - money.got))
	money.gave, money.got = money.gave + parts.mutual, money.got + parts.mutual
	for _, want in ipairs({ "handed", "spoken", "o" }) do
		for _, p in ipairs(parts) do
			local k = p.o.mine and "gave" or "got"
			local n = p[want] and min(money[k], due(p.o) - p.snap[k]) or 0
			if n > 0 then money[k], p.snap[k], p.touched = money[k] - n, p.snap[k] + n, true end
		end
	end
	for _, p in ipairs(parts) do
		local k, other = p.o.mine and "gave" or "got", p.o.mine and "got" or "gave"
		-- (Too much: said of the first.) (Money that comes back.)
		if money[k] > 0 then p.snap[k], money[k], p.touched = p.snap[k] + money[k], 0, true end
		local n = ways[other] == 0 and min(money[other], p.o.paid or 0) or 0
		if n > 0 then money[other], p.snap[other], p.touched = money[other] - n, n, true end
	end
	local none = {}
	for id, n in pairs(pool.mine) do if n > 0 then none[#none + 1] = { id, n } end end
	table.sort(none, function(a, b) return a[1] < b[1] end)
	return parts, none
end

-- What the trade window should say of an order: { head, lines = { { text,
-- tone = "good" | "bad" | nil } }, put (what this side has still to put in:
-- { { id, n } … }), what = "materials" | "item" }.
-- `snap`: its part of the trade (O.Share).
function O.AtTrade(o, snap)
	local rec = record(o.spell)
	local out, want, enchant = product(o, rec)
	local mats = materials(o, rec)
	local v = { lines = {}, head = string.format(T("Ordine: %s · %s", "Order: %s · %s"), O.What(o), O.Terms(o)) }
	local function say(tone, text) v.lines[#v.lines + 1] = { text = text, tone = tone } end
	local makes = out and (o.mine and snap.items or snap.mine)[out] or 0
	local left = want and max(0, want - (o.had or 0)) or 0
	local owed = due(o)
	local lack = lacking(o, mats, o.mine and snap.mine or snap.items)
	if o.mine then
		local gave = snap.gave
		local there = out and makes >= left and left > 0 or enchant and same(o, snap.enchMine)
		local some = there or out and makes > 0 or enchant and snap.enchMine ~= nil
		if there then
			say("good", T("Quello che hai ordinato è nello scambio.", "What you ordered is in the trade."))
		elseif enchant and snap.enchMine then
			say(nil, string.format(T("Sul tuo oggetto: «%s». Controlla che sia quello che hai ordinato.", "On your item: “%s”. Check that it is what you ordered."), snap.enchMine))
		elseif some then
			say("bad", string.format(T("Nello scambio ce ne sono %d su %d.", "There are %d of %d in the trade."), makes, left))
		end
		if #mats > 0 and not o.given then
			if #lack > 0 then
				say(nil, string.format(T("I tuoi materiali: mancano %s.", "Your materials: %s to put in."), listed(lack)))
				v.put, v.what = lack, "materials"
			elseif (out or enchant) and not some and not o.over then
				say("bad", T("Dai i materiali e non torna niente in questo scambio: fallo solo con chi ti fidi.", "You give the materials and nothing comes back in this trade: only with someone you trust."))
			end
		end
		if gave > owed then
			say("bad", owed == 0 and (o.paid or 0) > 0 and string.format(T("Metti %s, ma hai già pagato.", "You put in %s, but you have paid already."), ns.Coins(gave))
				or string.format(T("Metti %s: più dei %s da pagare.", "You put in %s: more than the %s to pay."), ns.Coins(gave), ns.Coins(owed)))
		elseif gave > 0 and (out or enchant) and not some and not o.over then
			say("bad", T("Metti soldi, ma quello che hai ordinato non c'è ancora.", "You put in money, but what you ordered is not there yet."))
		elseif owed == 0 and (o.paid or 0) > 0 then
			say("good", T("Hai già pagato.", "You have paid already."))
		elseif (some or o.over) and gave == owed then
			say((there or o.over) and "good" or nil, string.format(T("Paghi %s, come pattuito.", "You pay %s, as agreed."), ns.Coins(owed)))
		elseif some or o.over or not out then
			say(nil, string.format(T("Da pagare: %s (ora metti %s).", "To pay: %s (you put in %s now)."), ns.Coins(owed), ns.Coins(gave)))
		end
	else
		local got = snap.got
		if #mats > 0 and not o.given then
			if #lack == 0 then say("good", T("I suoi materiali ci sono tutti.", "Their materials are all there."))
			else say(nil, string.format(T("I suoi materiali: mancano %s.", "Their materials: %s missing."), listed(lack))) end
		end
		if out and makes < left and #lack == 0 then v.put, v.what = { { out, left - makes } }, "item" end
		if owed == 0 and (o.paid or 0) > 0 then
			say("good", T("Ti ha già pagato.", "They have paid you already."))
		elseif out and makes > 0 or not out or got > 0 or o.over then
			if got > owed then say("good", string.format(T("Ti dà %s: erano %s.", "They give you %s: it was %s."), ns.Coins(got), ns.Coins(owed)))
			elseif got == owed then say("good", string.format(T("Ti paga %s, come pattuito.", "They pay you %s, as agreed."), ns.Coins(got)))
			else say((makes > 0 or snap.ench or o.over) and "bad" or nil, string.format(T("Ti deve %s: nello scambio ci sono %s.", "They owe you %s: there is %s in the trade."), ns.Coins(owed), ns.Coins(got))) end
		end
	end
	return v
end
function O.Extra(none) return string.format(T("Più di quanto concordato: %s.", "More than agreed: %s."), listed(none)) end

-- What of a list the bags hold and can be traded: { { id, n } … }.
function O.Held(list)
	local out = {}
	local C = C_Container
	if not (C and C.GetContainerNumSlots and C.GetContainerItemInfo) then return out end
	local have = {}
	for bag = 0, 5 do
		for slot = 1, C.GetContainerNumSlots(bag) or 0 do
			local info = C.GetContainerItemInfo(bag, slot)
			-- (What is in the trade already is locked in the bag.)
			if info and info.itemID and not info.isBound and not info.isLocked then have[info.itemID] = (have[info.itemID] or 0) + (tonumber(info.stackCount) or 1) end
		end
	end
	for _, x in ipairs(list or NONE) do if have[x[1]] then out[#out + 1] = { x[1], min(x[2], have[x[1]]) } end end
	return out
end

-- Puts what is missing in the trade, on the player's click, in as few slots
-- as it takes (a trade has six): one stack that is enough, split if it is
-- more, or else the largest whole and on with the rest. Nothing is accepted,
-- no money moves. Returns how many slots it filled; what stays on the cursor
-- goes back.
function O.Put(list)
	local C = C_Container
	if O.noPut or not (C and C.PickupContainerItem and type(ClickTradeButton) == "function" and type(CursorHasItem) == "function" and GetTradePlayerItemLink) then return 0 end
	if CursorHasItem() then return 0 end
	local free = {}
	for i = 1, 6 do if not GetTradePlayerItemLink(i) then free[#free + 1] = i end end
	local stacks = {}
	for bag = 0, 5 do
		for slot = 1, C.GetContainerNumSlots(bag) or 0 do
			local info = C.GetContainerItemInfo(bag, slot)
			local n = info and tonumber(info.stackCount) or 0
			if info and info.itemID and n > 0 and not info.isBound and not info.isLocked then
				local of = stacks[info.itemID] or {}
				stacks[info.itemID], of[#of + 1] = of, { bag = bag, slot = slot, n = n }
			end
		end
	end
	local filled = 0
	for _, x in ipairs(list or NONE) do
		local left, of = x[2], stacks[x[1]] or NONE
		table.sort(of, function(a, b) if a.n ~= b.n then return a.n < b.n end return a.bag * 100 + a.slot < b.bag * 100 + b.slot end)
		while left > 0 and #of > 0 and free[filled + 1] do
			-- The smallest that is enough, or the largest there is.
			local k = #of
			for i, stack in ipairs(of) do if stack.n >= left then k = i break end end
			local stack = table.remove(of, k)
			if stack.n <= left then C.PickupContainerItem(stack.bag, stack.slot) elseif C.SplitContainerItem then C.SplitContainerItem(stack.bag, stack.slot, left) end
			if not CursorHasItem() then return filled end
			ClickTradeButton(free[filled + 1])
			if CursorHasItem() then
				if ClearCursor then ClearCursor() end
				return filled
			end
			filled, left = filled + 1, left - min(stack.n, left)
		end
	end
	return filled
end

-- The game refused the addon's hand at the trade window: it is not tried
-- again in this session (Core.lua ns.Blocked says it).
function O.OnBlocked(_, open)
	if not (open and open.trade) or O.noPut then return nil end
	O.noPut = true
	return T("Nello scambio i materiali li metti tu, trascinandoli dalle borse.", "At the trade you put the materials in yourself, dragging them from the bags.")
end

-- A trade that went through (Services.lua S.Complete): the money paid, the
-- materials given, what was handed over; with all of it, the order is done.
-- An enchant counts by the spell cast (the crafter's side), else by its name
-- on the item; one that cannot be told is left to the player («Done»).
-- (Only for that very player: with a first name alone it may be another.)
function O.Exact(o, partner) return o.who == tostring(partner):gsub("%-.*$", "") end
local function credit(p, cast)
	local o, snap = p.o, p.snap
	local rec = record(o.spell)
	local out, want, enchant = product(o, rec)
	o.lost, o.last = nil, ns.Now()
	o.paid = max(0, (o.paid or 0) + (o.mine and 1 or -1) * (snap.gave - snap.got))
	local mats = materials(o, rec)
	if #mats > 0 then
		local all, there = {}, o.mine and snap.mine or snap.items
		for _, x in ipairs(mats) do all[x[1]] = moved(o, x[1]) + (there[x[1]] or 0) - (snap.back[x[1]] or 0) end
		o.moved = all
		o.given = #lacking(o, mats, NONE) == 0 or nil
	end
	if out then
		o.had = (o.had or 0) + ((o.mine and snap.items or snap.mine)[out] or 0)
		if o.had >= want then o.over = true end
	elseif enchant then
		local text = o.mine and snap.enchMine or not o.mine and snap.ench or nil
		if not o.mine and cast then
			if cast == o.spell and (text or snap.item) then o.over = true end
		elseif same(o, text) then
			o.over = true
		elseif o.mine and text then
			o.look = true
		end
	end
	-- (Handed over: done once it is paid too, in this trade or a later one.)
	if o.over and due(o) == 0 then O.Done(o) end
end
function O.Traded(partner, snap, cast, chosen)
	if not (snap and partner) then return end
	for _, p in ipairs((O.Share(partner, snap, cast, chosen))) do
		if p.touched and O.Exact(p.o, partner) then credit(p, cast) end
	end
	changed()
end

-- ------------------------------------------------------- what is said of it

-- «materiali tuoi, mancia 5g», «materiali suoi, 42g in tutto».
function O.Terms(o, pay)
	pay = pay or o.pay
	if o.side == "c" then
		return string.format(o.mine and T("coi suoi materiali, %s in tutto", "their materials, %s in all") or T("coi tuoi materiali, %s in tutto", "your materials, %s in all"), ns.Coins(pay))
	end
	return string.format(o.mine and T("coi tuoi materiali, %s di tariffa", "your materials, a %s fee") or T("coi suoi materiali, %s di tariffa", "their materials, a %s fee"), ns.Coins(pay))
end

-- What the crafter should know before saying yes: { text, tone }.
function O.Worth(o, pay)
	pay = pay or o.pay
	local slow, running = false, false
	if ns.Home and ns.Home.Cooldown then slow, running = ns.Home.Cooldown(o.spell) end
	if slow and running then return { text = T("La tua ricarica non è finita: adesso non puoi farlo.", "Your cooldown is still running: you cannot make it now."), tone = "bad" } end
	local rec = record(o.spell)
	if o.side == "b" then
		return { text = rec and string.format(T("Ti porta: %s.", "They bring you: %s."), listed(materials(o, rec))) or T("Porta i materiali.", "They bring the materials.") }
	end
	local p = ns.Artisans.Price({ spell = o.spell })
	local cost = p and p.cost and p.cost * o.n
	if not cost then return { text = T("Il valore dei tuoi materiali non è noto: scansiona la casa d'aste.", "Your materials' value is not known: scan the auction house."), tone = "bad" } end
	if pay < cost then return { text = string.format(T("I tuoi materiali valgono %s: ci rimetti %s.", "Your materials are worth %s: you lose %s."), ns.Coins(floor(cost + 0.5)), ns.Coins(floor(cost - pay + 0.5))), tone = "bad" } end
	return { text = string.format(T("I tuoi materiali valgono %s: ti restano %s.", "Your materials are worth %s: you keep %s."), ns.Coins(floor(cost + 0.5)), ns.Coins(floor(pay - cost + 0.5))), tone = "good" }
end

-- What the trades left to settle, in a sentence: who still has what of the
-- other's, or what is not paid yet; nil when nothing is. On an order that
-- closed, as it was then: no trade is counted after it.
function O.Owed(o)
	if not O.Unsettled(o) then return nil end
	if o.over then
		return string.format(o.mine and T("Ce l'hai: restano da pagare %s.", "You have it: %s still to pay.") or T("Consegnato: ti deve ancora %s.", "Handed over: they still owe you %s."), ns.Coins(due(o)))
	end
	local has, out = {}, {}
	for id, n in pairs(o.moved or NONE) do if tonumber(id) and (tonumber(n) or 0) > 0 then has[#has + 1] = { tonumber(id), n } end end
	table.sort(has, function(a, b) return a[1] < b[1] end)
	if #has > 0 then out[1] = listed(has) end
	if (o.paid or 0) > 0 then out[#out + 1] = ns.Coins(o.paid) end
	local text = #out > 0 and string.format(not O.IsOpen(o) and (o.mine and T("Alla chiusura aveva di tuo: %s.", "When it closed they had, of yours: %s.") or T("Alla chiusura avevi di suo: %s.", "When it closed you had, of theirs: %s."))
		or o.mine and T("Ha di tuo: %s.", "They have, of yours: %s.") or T("Hai di suo: %s.", "You have, of theirs: %s."), table.concat(out, ", ")) or nil
	if (o.had or 0) == 0 then return text end
	local some = string.format(o.mine and T("Te ne ha dati %d.", "They gave you %d of them.") or T("Gliene hai dati %d.", "You gave them %d of them."), o.had)
	return text and some .. " " .. text or some
end

-- Whether this side's last word still waits for the game to let it leave.
local function kept(o) return not o.out and not o.got and net() ~= nil and net().Held ~= nil and net().Held() end

-- How an order stands, in a sentence: { text, tone }.
function O.Where(o)
	local zone = O.Zone(o.map)
	if o.state == "new" and o.mine then
		if o.lost then return { text = T("La sua copia non risponde, forse non è in linea: l'ordine riparte quando torna. Oppure scrivigli in chat.", "Their copy does not answer, maybe they are not online: the order goes again when they are back. Or write to them in chat."), tone = "bad" } end
		return { text = o.got and T("Arrivato: aspetta la sua risposta.", "It arrived: wait for their answer.") or kept(o) and waiting() or T("Mandato.", "Sent.") }
	elseif o.state == "new" then
		return O.Worth(o)
	elseif o.state == "price" then
		if o.mine then return { text = string.format(T("Chiede %s invece di %s.", "They ask %s instead of %s."), ns.Coins(o.ask), ns.Coins(o.pay)), tone = "bad" } end
		if o.unsent then return { text = string.format(T("Hai chiesto %s, ma la sua copia non risponde: glielo ridico quando torna.", "You asked %s, but their copy does not answer: they are told again when they are back."), ns.Coins(o.ask)), tone = "bad" } end
		return { text = kept(o) and waiting() or string.format(T("Hai chiesto %s: aspetta la sua risposta.", "You asked %s: wait for their answer."), ns.Coins(o.ask)) }
	elseif o.state == "yes" then
		-- (Something changed hands already, or they say it is done.)
		local owed = O.Owed(o)
		if o.over and owed then return { text = owed, tone = "bad" } end
		local on = o.look and T("L'incantamento è sul tuo oggetto: se è quello che hai ordinato, premi «Fatto».", "The enchant is on your item: if it is what you ordered, press “Done”.")
			or o.theirs and T("Per loro è fatto: se lo è anche per te, premi «Fatto».", "For them it is done: if it is for you too, press “Done”.")
			or o.given and (o.paid or 0) == 0 and (o.mine and T("Ha i tuoi materiali: manca la consegna.", "They have your materials: the thing is still to come.") or T("Hai i suoi materiali: crealo e consegnalo.", "You have their materials: make it and hand it over."))
			or owed and owed .. " " .. (o.mine and T("Manca la consegna.", "The thing is still to come.") or T("Crealo e consegnalo.", "Make it and hand it over."))
		if on then return { text = on .. (o.lost and " " .. T("Adesso non è in linea.", "They are not online now.") or ""), tone = o.theirs and "good" or nil } end
		if o.unsent then return { text = T("La sua copia non risponde: forse non sa che hai accettato. Glielo ridico quando torna.", "Their copy does not answer: they may not know that you accepted. They are told again when they are back."), tone = "bad" } end
		if o.yes and not o.got then return { text = kept(o) and waiting() or T("Hai accettato: aspetto che la sua copia lo confermi.", "You accepted: waiting for their copy to confirm it.") } end
		if o.lost then return { text = T("Non è in linea: scrivigli quando torna.", "They are not online: write to them when they are back."), tone = "bad" } end
		return { text = T("D'accordo.", "Agreed.") .. (zone and " " .. string.format(T("È a %s.", "They are in %s."), zone) or ""), tone = "good" }
	elseif o.state == "done" then
		return { text = T("Fatto.", "Done."), tone = "good" }
	elseif o.state == "no" then
		return { text = o.why == "m" and T("Hai detto di no.", "You said no.") or o.why == "a" and T("Adesso non prende ordini.", "They take no orders now.") or o.why == "u" and T("Il personaggio in linea non può farlo.", "The character online cannot make it.") or T("Ha detto di no.", "They said no.") }
	end
	local text = o.why == "d" and T("Per loro è fatto: chiuso.", "For them it is done: closed.")
		or o.why == "t" and (not o.old and T("Scaduto senza risposta.", "Expired without an answer.") or O.Unsettled(o) and ns.Words(T("Chiuso: %d giorni senza novità.", "Closed: %d days without news."), O.HELD / 86400)
			or T("Chiuso: un giorno senza novità.", "Closed: a day without news."))
		or o.why == "m" and T("Hai annullato l'ordine.", "You called the order off.")
		or o.why == "e" and T("Da loro l'ordine era già chiuso.", "The order was already closed on their side.") or T("Ha annullato l'ordine.", "They called the order off.")
	local owed = O.Owed(o)
	return { text = text .. (owed and " " .. owed or ""), tone = owed and "bad" or nil }
end

-- --------------------------------------------------- the orders to make
-- An order accepted that this character has to make is a thing to do of
-- Today's list too (Home.lua): a promise seen only on the crafters' page is
-- soon forgotten. The row says what is missing for it; a click opens the
-- order. Nothing is bought, made or traded from it.

function O.ToMake(o) return o.state == "yes" and not o.mine and not o.over and not o.theirs end

local function inBags(id)
	local get = C_Item and C_Item.GetItemCount
	local ok, n = pcall(get or function() return 0 end, id, true)
	return ok and tonumber(n) or 0
end

-- The rows (`work`: the minutes of each act, Home.lua H.ACTION): { kind =
-- "order", key (no name in it: it can be saved), what, where, item, gold
-- (what is left once this side's materials are counted; nil when their value
-- is not known), sale, legs, waits (their materials are still to come:
-- nothing to do yet), click }.
function O.Rows(work)
	local out = {}
	for _, o in ipairs(ns.db and ns.db.orders and O.On() and O.List() or NONE) do
		if O.ToMake(o) then
			local rec = record(o.spell)
			local made, want = product(o, rec)
			local left = want and max(0, want - (o.had or 0)) or 0
			local held = made and inBags(made) or 0
			local ready, short, waits = left > 0 and held >= left, {}, false
			-- (How many times it is still to be made.)
			local times = left > 0 and math.ceil(o.n * (left - held) / want) or o.n
			if not ready then
				if o.side == "b" and not o.given then
					short, waits = lacking(o, materials(o, rec), NONE), true
				else
					for _, x in ipairs(rec and rec.r or NONE) do
						local n = (tonumber(x[2]) or 1) * times - inBags(tonumber(x[1]))
						if n > 0 then short[#short + 1] = { tonumber(x[1]), n } end
					end
				end
			end
			local p = o.side == "c" and ns.Artisans.Price({ spell = o.spell }) or nil
			local row = { kind = "order", key = "order:" .. o.id .. ":" .. o.at, item = made, sale = 1, waits = waits and #short > 0 or nil,
				what = string.format(T("Per %s: %s", "For %s: %s"), o.who, O.What(o)),
				gold = o.side == "b" and o.pay or p and p.cost and o.pay - p.cost * o.n or nil,
				legs = { { at = "bags", work = work and work.service + (ready and 0 or work.craft + work.craftEach * times) or 0 } },
				click = function() return O.Show(o.who) end }
			if ready then
				row.where = T("ce l'hai: consegnalo", "you have it: hand it over")
			elseif not rec then
				row.where = O.Where(o).text
			elseif #short == 0 then
				row.where = O.Enchant(o.spell) and T("hai tutti i materiali: lancialo nello scambio", "you have all the materials: cast it in the trade")
					or T("hai tutti i materiali: crealo e consegnalo", "you have all the materials: make it and hand it over")
			else
				if not waits and work then table.insert(row.legs, 1, { at = "auction", work = work.buy }) end
				row.where = string.format(waits and T("ti deve portare %s", "they are to bring you %s") or T("ti mancano %s", "you are short of %s"), listed(short))
			end
			row.where = O.Terms(o) .. " · " .. row.where
			out[#out + 1] = row
		end
	end
	return out
end

-- ------------------------------------------------- the words of the players
-- Two talks are kept in memory for the window: what is said in the
-- network's channel, which no window of the game shows, and the whispers
-- with the players of the list (the game's chat shows those too). The
-- addon writes in neither: the player does, in the game's chat box. What
-- is said here never goes in the crafter book or in the requests.

-- A line as the window shows it: the links of things stay, everything else
-- the game would draw (pictures, colours, other links) is made plain.
local LINKS = { item = true, enchant = true, spell = true, trade = true, quest = true }
function O.Text(text)
	local S = ns.Services
	text = S.Cut(text, 1024)
	local out, at = {}, 1
	while true do
		local from, to, kind = text:find("|c[^|]*|H(%a+):[^|]*|h[^|]*|h|r", at)
		out[#out + 1] = S.Bare(text:sub(at, (from or #text + 1) - 1))
		if not from then break end
		local link = text:sub(from, to)
		out[#out + 1] = LINKS[kind] and link or S.Bare(link)
		at = to + 1
	end
	return table.concat(out)
end

-- Lines of the room not shown: a web address, the same words again within a
-- minute, more than five lines in half a minute from one player.
local ADDRESS = { "https?:", "www%.", "%w%.com%f[%W]", "%w%.net%f[%W]", "%w%.org%f[%W]", "%w%.gg%f[%W]", "%w%.ru%f[%W]", "%w%.shop%f[%W]", "%w%.store%f[%W]", "%w%.io%f[%W]" }
local spoke = {} -- name → { { at, text } … }
local function hush(name, text)
	local low, now = text:lower(), ns.Now()
	for _, a in ipairs(ADDRESS) do if low:find(a) then return true end end
	local l = spoke[name] or {}
	spoke[name] = l
	for i = #l, 1, -1 do if now - l[i][1] > 60 or now < l[i][1] then table.remove(l, i) end end
	local many = 0
	for _, x in ipairs(l) do
		if x[2] == low then return true end
		if now - x[1] <= 30 then many = many + 1 end
	end
	if many >= 5 then return true end
	l[#l + 1] = { now, low }
	return false
end
function O.ForgetSpoken() spoke = {} end

local function censored(id)
	local C = C_ChatInfo
	if not (id and C and C.IsChatLineCensored) then return false end
	local ok, on = pcall(C.IsChatLineCensored, id)
	return ok and not ns.Secret(on) and on == true
end

local function speaker(text, sender)
	if not O.On() or ns.Secret(text) or ns.Secret(sender) or type(text) ~= "string" or type(sender) ~= "string" or text == "" then return nil end
	return ns.Rivals.Clean(Ambiguate and Ambiguate(sender, "none") or sender)
end
local function lineID(id) return not ns.Secret(id) and tonumber(id) or nil end

-- A line typed in the network's channel.
function O.OnChannel(text, sender, base, id)
	if ns.Secret(base) or not O.On() or not net().OwnChannel(base) then return nil end
	local name = speaker(text, sender)
	id = lineID(id)
	if not name or censored(id) then return nil end
	local mine = net().IsMe(name)
	text = O.Text(text)
	if not mine and (not net().Allowed(name) or hush(name, text)) then return nil end
	return O.Add(O.ALL, { who = name, text = text, mine = mine or nil, id = id })
end

-- A whisper with a player of the list, theirs or the player's own.
function O.OnWhisper(text, sender, id, mine)
	local name = speaker(text, sender)
	id = lineID(id)
	if not name or censored(id) or not (O.talks[name] or #O.List(name) > 0) then return nil end
	return O.Add(name, { who = mine and T("Tu", "You") or name, text = O.Text(text), mine = mine or nil, id = id })
end

-- The game's chat box, open and aimed: at the network's channel, or at a
-- player. The player writes and presses Enter. False when it cannot.
function O.Write(who)
	local S = ns.Services
	if who ~= O.ALL then return S.OpenWhisper(who, "") end
	local n = O.On() and net().ChannelNumber()
	return n and S.OpenChat("/" .. n .. " ") or false
end

-- The window on a player (with a thing to order, when given) or on
-- everybody's room.
function O.Show(who)
	if not ns.OrdersUI then return false end
	if not who then
		-- (What waits for an answer first.)
		for _, x in ipairs(O.People()) do
			if (x.unread or 0) > 0 or x.order and O.IsOpen(x.order) then who = x.who break end
		end
	end
	return ns.OrdersUI.Show(who or O.ALL)
end
function O.Open(who, e)
	talk(who, true)
	local open
	for _, o in ipairs(O.List(who)) do if O.IsOpen(o) and e and o.spell == e.spell then open = o end end
	if e and e.spell and not open then O.Draft(who, e) end
	return O.Show(who)
end

-- Turned off, or taken off the list: the talks go.
function O.Forget(who)
	if who then O.talks[who], O.drafts[who] = nil, nil else O.talks, O.drafts, spoke = {}, {}, {} end
	changed()
end

ns.On("CHAT_MSG_CHANNEL", function(_, text, sender, _, _, _, _, _, _, base, _, id) O.OnChannel(text, sender, base, id) end)
ns.On("CHAT_MSG_WHISPER", function(_, text, sender, _, _, _, _, _, _, _, _, id) O.OnWhisper(text, sender, id) end)
ns.On("CHAT_MSG_WHISPER_INFORM", function(_, text, target, _, _, _, _, _, _, _, _, id) O.OnWhisper(text, target, id, true) end)
ns.On("PLAYER_LOGIN", function()
	O.Unsaid()
	if ns.News and ns.News.Forget and O.Waiting() == 0 then ns.News.Forget("craftorder") end
	if C_Timer and C_Timer.NewTicker then
		C_Timer.NewTicker(60, function() ns.Safe(function()
			local before = ns.db and ns.db.orders and #O.List() or 0
			if before > 0 then
				store()
				changed()
			end
		end) end)
	end
end)
