-- Azeroth Capital — «Il mio oro» / "My gold": where the character's gold
-- comes from and where it goes, day by day, and what it sold that pays to
-- make again. The page is EarningsUI.lua's.
--
-- Every time the gold changes the difference goes to a source: what was
-- just done says it (a sale's letter taken, a quest handed in, a repair, a
-- flight, an auction posted), else the window that is open (the auction
-- house, a merchant, the mailbox, a trainer, a trade), else, with none
-- open, loot for what comes in. Nobody else's name is kept, only copper by
-- source and day. Gold mailed between the player's own characters is moved,
-- neither earned nor spent.
--
-- c.purse = { ["20261231"] = { g = the gold at its last change, i = { a =
-- copper, … } (came in, by source), o = { b = … } (went out), n = net
-- copper nothing says the source of (before this record, or changed with
-- the addon off) } }, by the player's own calendar, E.DAYS days of it.
--
--   E.Book(copper)          the gold changed by that much (signed)
--   E.Expect(src, copper)   the next change that way is that source's
--   E.Days(c, days)         a character's days, the latest first
--   E.Total(list, days)     the sums of some characters over the last days
--   E.Characters()          the player's, whose gold can reach this one
--   E.Again()               what sold and still pays, to make again
--   E.MakeAgain(spell)      puts it on the shopping list and follows it

local _, ns = ...

local E = {}
ns.Earnings = E
local function T(it, en) return ns.T(it, en) end
local function num(v) return tonumber(v) or 0 end

E.DAYS = 90

-- The sources, in the order they are listed: what comes in, what goes out.
E.IN = { "a", "v", "q", "l", "t", "p", "x", }
E.OUT = { "b", "d", "m", "r", "s", "f", "t", "p", "x", }
function E.SourceName(src, out)
	if src == "a" then return T("Vendite all'asta", "Auction sales") end
	if src == "v" then return T("Venduto ai mercanti", "Sold to merchants") end
	if src == "q" then return T("Missioni", "Quests") end
	if src == "l" then return T("Bottino", "Loot") end
	if src == "b" then return T("Acquisti all'asta", "Auction purchases") end
	if src == "d" then return T("Depositi non tornati", "Deposits not returned") end
	if src == "m" then return T("Comprato dai mercanti", "Bought from merchants") end
	if src == "r" then return T("Riparazioni", "Repairs") end
	if src == "s" then return T("Istruttori", "Trainers") end
	if src == "f" then return T("Voli", "Flights") end
	if src == "t" then return T("Scambi con altri giocatori", "Trades with other players") end
	if src == "p" then return out and T("Lettere spedite", "Letters sent") or T("Lettere di altri giocatori", "Letters from other players") end
	return T("Altro", "Other")
end

-- --------------------------------------------------------------- the record

local function record(c, day)
	if type(c.purse) ~= "table" then c.purse = {} end
	local d = c.purse[day]
	if type(d) ~= "table" then
		d = { i = {}, o = {} }
		c.purse[day] = d
		-- The oldest days go: the keys are dates, in order as words are.
		local clock = ns.Play and ns.Play.LocalDay(ns.Now() - E.DAYS * 86400)
		for k in pairs(clock and c.purse or {}) do if type(k) ~= "string" or k < clock then c.purse[k] = nil end end
	end
	if type(d.i) ~= "table" then d.i = {} end
	if type(d.o) ~= "table" then d.o = {} end
	return d
end

local function dayNow() return ns.Play and ns.Play.LocalDay(ns.Now()) or nil end

-- The day a source's copper was last booked in: what is said a moment
-- after the gold changed (a quest's reward) is moved to its own.
local last

local function put(src, copper)
	local c, day = ns.Char(), dayNow()
	if not (c and day) or copper == 0 then return end
	local d = record(c, day)
	local side = copper > 0 and d.i or d.o
	side[src] = num(side[src]) + math.abs(copper)
	last = { side = side, src = src, copper = math.abs(copper), at = ns.Now(), way = copper > 0 }
end

-- -------------------------------------------------- what is known to come

-- What was just done, for the change of gold that follows: { src, way (true:
-- in), left (copper still to come; nil: all of the next change), at }.
local due = {}
E.WAIT = 8

-- `copper`: signed, the amount; or true / false: whatever comes in / goes
-- out next.
function E.Expect(src, copper)
	if copper == 0 or copper == nil then return end
	if type(copper) == "boolean" then due[#due + 1] = { src = src, way = copper, at = ns.Now() } return end
	due[#due + 1] = { src = src, way = copper > 0, left = math.abs(copper), at = ns.Now() }
end

-- The windows open, the last one opened last; the one just closed still
-- counts for a moment where the gold moves as it closes (a trade, a flight).
local open, closed = {}, nil
local PLACE = {
	auction = { "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED" },
	merchant = { "MERCHANT_SHOW", "MERCHANT_CLOSED" },
	mail = { "MAIL_SHOW", "MAIL_CLOSED" },
	trainer = { "TRAINER_SHOW", "TRAINER_CLOSED" },
	trade = { "TRADE_SHOW", "TRADE_CLOSED" },
	taxi = { "TAXIMAP_OPENED", "TAXIMAP_CLOSED" },
	bank = { "BANKFRAME_OPENED", "BANKFRAME_CLOSED" },
}
local AFTER = { trade = 2, taxi = 3, merchant = 1, auction = 1, trainer = 1 }
local function leave(place)
	for k = #open, 1, -1 do if open[k] == place then table.remove(open, k) end end
end
for place, events in pairs(PLACE) do
	ns.On(events[1], function() leave(place) open[#open + 1] = place end)
	ns.On(events[2], function()
		leave(place)
		if AFTER[place] then closed = { place = place, at = ns.Now() } end
	end)
end

-- Where the player is, for the gold that no doing explains.
local function sourceOf(way)
	local place = open[#open]
	if not place and closed and ns.Now() - closed.at <= AFTER[closed.place] then place = closed.place end
	if place == "auction" then return "b" end
	if place == "merchant" then
		if way then return "v" end
		return type(InRepairMode) == "function" and InRepairMode() and "r" or "m"
	end
	if place == "mail" then return "p" end
	if place == "trade" then return "t" end
	if place == "trainer" and not way then return "s" end
	if place == "taxi" and not way then return "f" end
	if place or not way then return "x" end
	return "l"
end

function E.Book(copper)
	local way, left = copper > 0, math.abs(copper)
	local now = ns.Now()
	local k = 1
	while k <= #due do
		local e = due[k]
		if now - e.at > E.WAIT then
			table.remove(due, k)
		elseif e.way == way and left > 0 then
			local take = math.min(left, e.left or left)
			put(e.src, way and take or -take)
			left = left - take
			if e.left then e.left = e.left - take end
			if (e.left or 0) <= 0 then table.remove(due, k) else k = k + 1 end
		else
			k = k + 1
		end
	end
	if left > 0 then put(sourceOf(way), way and left or -left) end
end

local held -- the gold as last seen
local function changed()
	local money = GetMoney and tonumber((GetMoney()))
	local c, day = ns.Char(), dayNow()
	if not (money and c and day) then return end
	if held and money ~= held then E.Book(money - held) end
	held = money
	record(c, day).g = money
end

-- The days before this record, from the points of gold kept for "gold
-- earned today" (Capture.lua ns.LogMoney): their net, by no source.
local function fromLog(c)
	local before
	for _, p in ipairs(type(c.moneyLog) == "table" and c.moneyLog or {}) do
		local at, money = type(p) == "table" and tonumber(p[1]), type(p) == "table" and tonumber(p[2])
		local day = at and at > ns.Now() - E.DAYS * 86400 and ns.Play.LocalDay(at)
		if day and money then
			local d = record(c, day)
			if before then d.n = num(d.n) + money - before end
			d.g, before = money, money
		end
	end
end

function E.Start()
	local c, day, money = ns.Char(), dayNow(), GetMoney and tonumber((GetMoney()))
	if not (c and day and money) then return end
	if type(c.purse) ~= "table" then
		c.purse = {}
		fromLog(c)
	end
	-- What the gold was when it was last seen, and is not now: changed with
	-- the addon off.
	local latest
	for k, d in pairs(c.purse) do if type(k) == "string" and type(d) == "table" and tonumber(d.g) and (not latest or k > latest) then latest = k end end
	local d = record(c, day)
	if latest and c.purse[latest].g ~= money then d.n = num(d.n) + money - c.purse[latest].g end
	d.g, held = money, money
end
ns.On("PLAYER_LOGIN", function() ns.Safe(E.Start) end)
ns.On("PLAYER_MONEY", function() ns.Safe(changed) end)

-- A quest's money, told before or after the gold changes.
ns.On("QUEST_TURNED_IN", function(_, _, _, money)
	money = num(money)
	if money <= 0 then return end
	if last and last.way and last.src == "l" and ns.Now() - last.at <= 2 and last.copper >= money then
		local side = last.side
		side.l = num(side.l) - money
		if side.l <= 0 then side.l = nil end
		side.q = num(side.q) + money
		last = nil
	else
		E.Expect("q", money)
	end
end)

-- ------------------------------------------------------------- the letters

-- What the money of a letter is: { { src, copper }, … }.
local function letter(i)
	local _, _, sender, _, money, _, _, _, _, _, _, canReply = GetInboxHeaderInfo(i)
	money = num(money)
	if money <= 0 then return nil end
	-- (Of the invoice, the kind and the deposit: never the other player's
	-- name.)
	local kind, deposit
	if GetInboxInvoiceInfo then kind, deposit = GetInboxInvoiceInfo(i), select(6, GetInboxInvoiceInfo(i)) end
	if kind == "seller" then
		local back = math.min(num(deposit), money)
		return { { "a", money - back }, { "d", back }, }
	end
	if canReply then return { { ns.Rivals and ns.Rivals.Mine(sender) and "o" or "p", money }, } end
	-- A letter of the game's own: a bid that lost comes back.
	return { { "b", money }, }
end

-- The letters as last shown: once its gold is taken a letter may be gone.
local letters = {}
local function readLetters()
	letters = {}
	for i = 1, (GetInboxNumItems and (GetInboxNumItems()) or 0) do letters[i] = letter(i) or false end
end
local function taken(i)
	local parts = letters[i]
	if parts == nil then parts = letter(i) end
	letters[i] = false
	for _, p in ipairs(parts or {}) do E.Expect(p[1], p[2]) end
end
ns.On("MAIL_SHOW", function() ns.Safe(readLetters) end)
ns.On("MAIL_INBOX_UPDATE", function() ns.Safe(readLetters) end)

-- ---------------------------------------------------- what the player does

local function after(name, fn)
	if hooksecurefunc and type(_G[name]) == "function" then hooksecurefunc(name, function(...) ns.Safe(fn, ...) end) end
end
after("TakeInboxMoney", taken)
after("AutoLootMailItem", taken)
after("RepairAllItems", function(guild) if not guild then E.Expect("r", false) end end)
after("TakeTaxiNode", function() E.Expect("f", false) end)
-- Gold to one of the player's own characters is not spent (its name is
-- compared, never kept); the postage is.
after("SendMail", function(to)
	local gold = GetSendMailMoney and num((GetSendMailMoney())) or 0
	if gold > 0 and ns.Rivals and ns.Rivals.Mine(to) then E.Expect("o", -gold) end
end)
if hooksecurefunc and C_AuctionHouse then
	for _, name in ipairs({ "PostItem", "PostCommodity", }) do
		if type(C_AuctionHouse[name]) == "function" then hooksecurefunc(C_AuctionHouse, name, function() ns.Safe(E.Expect, "d", false) end) end
	end
end

-- ----------------------------------------------------------------- the sums

-- The day `back` days before today: its key, and noon of it.
function E.DayBack(back)
	local fmt, clock = date or (os and os.date), time or (os and os.time)
	local ok, t = pcall(function()
		local d = fmt("*t", ns.Now())
		return clock({ year = d.year, month = d.month, day = d.day - back, hour = 12 })
	end)
	if not ok then t = ns.Now() - back * 86400 end
	return ns.Play and ns.Play.LocalDay(t) or nil, t
end

-- What came in and went out by source, `add`ed to a sum: bids and deposits
-- that came back lower what was spent; gold moved between the player's own
-- characters is left out.
local function add(sum, d)
	for src, v in pairs(type(d.i) == "table" and d.i or {}) do
		if src == "b" or src == "d" then sum.out[src] = num(sum.out[src]) - num(v)
		elseif src == "o" then sum.moved = sum.moved + num(v)
		else sum.into[src] = num(sum.into[src]) + num(v) end
	end
	for src, v in pairs(type(d.o) == "table" and d.o or {}) do
		if src == "o" then sum.moved = sum.moved - num(v) else sum.out[src] = num(sum.out[src]) + num(v) end
	end
	sum.unknown = sum.unknown + num(d.n)
end
local function empty() return { into = {}, out = {}, moved = 0, unknown = 0, earned = 0, spent = 0, net = 0 } end
-- (More deposits back than paid in these days: they were paid before.)
local function close(sum)
	for src, v in pairs(sum.out) do
		if v < 0 then
			sum.into.x, sum.out[src] = num(sum.into.x) - v, nil
		elseif v == 0 then
			sum.out[src] = nil
		end
	end
	for _, v in pairs(sum.into) do sum.earned = sum.earned + v end
	for _, v in pairs(sum.out) do sum.spent = sum.spent + v end
	sum.net = sum.earned - sum.spent + sum.unknown
	return sum
end

-- Some characters' days, the latest first, of the last `days`: { key, at,
-- into, out, earned, spent, net, moved, unknown }. Days with nothing are
-- left out.
function E.Days(list, days)
	local out = {}
	for back = 0, math.max(1, days or 30) - 1 do
		local key, at = E.DayBack(back)
		local sum, any = empty(), false
		for _, c in ipairs(list) do
			local d = key and type(c.purse) == "table" and c.purse[key]
			if type(d) == "table" and (next(type(d.i) == "table" and d.i or {}) or next(type(d.o) == "table" and d.o or {}) or num(d.n) ~= 0) then
				add(sum, d)
				any = true
			end
		end
		if any then
			close(sum)
			sum.key, sum.at = key, at
			out[#out + 1] = sum
		end
	end
	return out
end

-- The same as one sum over the last `days`.
function E.Total(list, days)
	local sum = empty()
	for back = 0, math.max(1, days or 30) - 1 do
		local key = E.DayBack(back)
		for _, c in ipairs(list) do
			local d = key and type(c.purse) == "table" and c.purse[key]
			if type(d) == "table" then add(sum, d) end
		end
	end
	return close(sum)
end

-- The player's characters whose gold can reach this one, it first, then
-- the most gold: { c, name, gold, seen, me }.
function E.Characters()
	local me, out = ns.Char(), {}
	if not me then return out end
	for _, c in pairs(ns.db and type(ns.db.characters) == "table" and ns.db.characters or {}) do
		if type(c) == "table" and (c == me or ns.Alts and ns.Alts.Near and ns.Alts.Near(c, me)) then
			local mine = c == me
			out[#out + 1] = { c = c, name = ns.Plain(c.name or "?"), gold = mine and num(GetMoney and GetMoney() or c.money) or num(c.money), seen = type(c.seen) == "table" and tonumber(c.seen.money) or nil, me = mine }
		end
	end
	table.sort(out, function(a, b)
		if a.me ~= b.me then return a.me end
		if a.gold ~= b.gold then return a.gold > b.gold end
		return a.name < b.name
	end)
	return out
end

-- What a character has on sale, after the cut, and what waits at its
-- mailbox; second value: how many auctions.
function E.Coming(c)
	local seen, worth, n = type(c.seen) == "table" and tonumber(c.seen.auctions), 0, 0
	for _, a in ipairs(seen and type(c.auctions) == "table" and c.auctions or {}) do
		if a.s ~= 1 and not (tonumber(a.t) and seen + a.t <= ns.Now()) then
			worth, n = worth + num(a.p) * (tonumber(a.n) or 1) * (a.h == "neutral" and 0.85 or 0.95), n + 1
		end
	end
	local waiting = ns.Auctions and ns.Auctions.Waiting and ns.Auctions.Waiting(c)
	return math.floor(worth + 0.5) + (waiting and num(waiting.gold) or 0), n
end

-- --------------------------------------------------------- «Rifallo»

-- The days of sales it looks at.
E.AGAIN_DAYS = 14

-- What this character crafted and sold of late that still pays to craft, the
-- most gold first: { spell, out, name, n = crafts, gain }, as many as the
-- shopping list still holds; the crafts are those Today would say (Home.lua
-- H.ToMake), at a price to count on, that the gold pays all together. One
-- already on the list is left out.
local function again()
	local out = {}
	local c, H, K, S, C = ns.Char(), ns.Home, ns.NativeCraft, ns.Sets, ns.CraftQueue
	if not (c and H and H.ToMake and K and K.OnList and S and S.ForRecipes and C and C.Recipes) then return out end
	local sold, from = {}, ns.Now() - E.AGAIN_DAYS * 86400
	for _, e in ipairs(type(c.invoices) == "table" and c.invoices or {}) do
		if type(e) == "table" and e.kind == "sale" and tonumber(e.itemId) and num(e.at) >= from then sold[tonumber(e.itemId)] = true end
	end
	if not next(sold) then return out end
	local mine, best = H.Made(), {}
	for _, v in ipairs(C.Recipes(true)) do
		local b = best[v.out]
		if sold[v.out] and v.outlet == "auction" and num(v.profit) > 0 and not (b and b.profit >= v.profit) and H.Turn(v.spell) and H.Sure(v) then best[v.out] = v end
	end
	local list, recs = {}, {}
	for item, v in pairs(best) do
		local n = select(2, K.OnList(v.spell)) and 0 or num(H.ToMake(v, mine))
		if n > 0 then list[#list + 1] = { spell = v.spell, out = item, name = ns.Plain(v.name or ""), n = n, each = v.profit } end
	end
	table.sort(list, function(a, b)
		local x, y = a.each * a.n, b.each * b.n
		if x ~= y then return x > y end
		return a.spell < b.spell
	end)
	local room = K.LIST_MAX - (K.OnList())
	for k, e in ipairs(list) do if k <= room then recs[k] = { spell = e.spell, crafts = e.n } end end
	local set = #recs > 0 and S.ForRecipes(recs)
	for _, b in ipairs(set and set.batches or {}) do
		for _, e in ipairs(list) do
			if e.spell == b.spell and b.fit > 0 then
				e.n, e.gain = b.fit, e.each * b.fit
				out[#out + 1] = e
			end
		end
	end
	return out
end
function E.Again() return ns.Memo and ns.Memo("earnings:again", again) or again() end

-- Of one product (its item number): the line of the list above; nil.
function E.AgainOf(item)
	for _, e in ipairs(E.Again()) do if e.out == item then return e end end
	return nil
end

-- The gold of the sales just taken from the mailbox: once a day, a line that
-- says how much of what sold pays to make again; its click opens the page.
function E.Offer()
	local c = ns.Char()
	local day = E.DayBack(0)
	if not c or c.againDay == day then return nil end
	local all, gain = E.Again(), 0
	for _, e in ipairs(all) do gain = gain + e.gain end
	if #all == 0 then return nil end
	c.againDay = day
	return ns.Notify and ns.Notify("sold", #all == 1 and string.format(T("%s si è venduto e rende ancora: rifarlo dà circa %s.", "%s sold and still pays: making it again brings about %s."), all[1].name, ns.Coins(gain))
		or string.format(T("%d cose che hai venduto rendono ancora: rifarle dà circa %s.", "%d things you sold still pay: making them again brings about %s."), #all, ns.Coins(gain)), { key = "again", action = "gold", urgent = true })
end

-- Puts it all (or one recipe) on the shopping list and follows it to its
-- sale, as «Buy the materials» does; with the auction house open, its strip
-- is on it. Nothing is bought here. How many recipes; nil: none.
function E.MakeAgain(spell)
	local K, S, F, A = ns.NativeCraft, ns.Sets, ns.Follow, ns.NativeAuction
	local n, only, buy = 0, nil, false
	for _, e in ipairs(E.Again()) do
		if not spell or e.spell == spell then
			local r = S.ForRecipe(e.spell, e.n)
			if r then
				r.from = K.Info(e.spell).plan and "plan" or "box"
				-- (With every material held there is nothing to buy: followed
				-- alone.)
				local listed = #r.lines > 0 and K.Remember(r)
				buy = buy or listed
				if F and F.Craft(r) or listed then n, only = n + 1, e.name end
			end
		end
	end
	if n == 0 then
		ns.Flash(T("Niente di quello che hai venduto conviene rifarlo adesso.", "Nothing you sold pays to make again right now."))
		return nil
	end
	ns.Moved()
	ns.Flash(n == 1 and string.format(T("%s: sulla lista. Ti seguo fino alla vendita.", "%s: on the list. I follow it to its sale."), only)
		or string.format(T("%d ricette sulla lista. Ti seguo fino alla vendita.", "%d recipes on the list. I follow them to their sale."), n))
	if buy and A and A.OpenRecipe and ns.Items and ns.Items.AuctionOpen and ns.Items.AuctionOpen() then A.OpenRecipe(K.Remembered()) end
	return n
end
