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
-- the addon off) } }, by the player's own calendar, E.DAYS days of it;
-- c.purseSince = when it began. The invoice of a sale whose gold was taken
-- says when (`got`, c.invoices).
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
E.IN = { "a", "v", "q", "l", "t", "p", "k", "x", }
E.OUT = { "b", "d", "m", "r", "s", "f", "c", "t", "p", "x", }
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
	if src == "c" then return T("Lettere pagate alla consegna", "Letters paid on delivery") end
	if src == "k" then return T("Depositi e offerte tornati", "Deposits and bids returned") end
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
-- in), left (copper still to come; nil: all of the next change), at, wait
-- (seconds it is good for), most (a change over this is something else) }.
local due = {}
E.WAIT = 8

-- `copper`: signed, the amount; or true / false: whatever comes in / goes
-- out next, within `wait` seconds (E.WAIT).
function E.Expect(src, copper, wait, most)
	if copper == 0 or copper == nil then return end
	local way, left = copper, nil
	if type(copper) == "number" then way, left = copper > 0, math.abs(copper) end
	due[#due + 1] = { src = src, way = way, left = left, at = ns.Now(), wait = wait or E.WAIT, most = most }
end
-- What was to go to a source will not; `one`: the oldest of it alone.
local function forget(src, one)
	local k = 1
	while k <= #due do
		if due[k].src == src then
			table.remove(due, k)
			if one then return end
		else
			k = k + 1
		end
	end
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
	guild = { "GUILDBANKFRAME_OPENED", "GUILDBANKFRAME_CLOSED" },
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

-- Several goods put on sale with one click are posted one by one, each with
-- its deposit: until when what goes is one (each posted keeps it going; the
-- game may stop without a word). `deposit`: what the last post asked, nil
-- when the game does not say: over twice that is not a deposit.
local several, deposit = 0, nil
E.MULTI_WAIT = 30
ns.On("AUCTION_MULTISELL_START", function() several = ns.Now() + E.MULTI_WAIT end)
ns.On("AUCTION_MULTISELL_UPDATE", function(_, done, total) several = ns.Now() + (num(total) > 0 and num(done) >= num(total) and 2 or E.MULTI_WAIT) end)
local function multiOver() several = math.min(several, ns.Now() + 2) end
ns.On("AUCTION_MULTISELL_FAILURE", multiOver)
ns.On("AUCTION_HOUSE_CLOSED", multiOver)

-- Where the player is, for the gold that no doing explains.
local function sourceOf(way, copper)
	local place = open[#open]
	if not place and closed and ns.Now() - closed.at <= AFTER[closed.place] then place = closed.place end
	if place == "auction" and not way and ns.Now() <= several and copper <= (deposit or copper) then return "d" end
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
		if now - e.at > e.wait then
			table.remove(due, k)
		elseif e.way == way and left > 0 and left <= (e.most or left) then
			local take = math.min(left, e.left or left)
			put(e.src, way and take or -take)
			left = left - take
			if e.left then e.left = e.left - take end
			if (e.left or 0) <= 0 then table.remove(due, k) else k = k + 1 end
		else
			k = k + 1
		end
	end
	if left > 0 then put(sourceOf(way, left), way and left or -left) end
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
		c.purse, c.purseSince = {}, ns.Now()
		fromLog(c)
	end
	-- What the gold was when it was last seen, and is not now: changed with
	-- the addon off.
	local latest
	for k, d in pairs(c.purse) do if type(k) == "string" and type(d) == "table" and tonumber(d.g) and (not latest or k > latest) then latest = k end end
	local d = record(c, day)
	if latest and c.purse[latest].g ~= money then d.n = num(d.n) + money - c.purse[latest].g end
	-- (The computer's clock moved back past midnight: a day ahead of today is
	-- not the latest again at the next login.)
	for k, x in pairs(c.purse) do if type(k) == "string" and type(x) == "table" and k > day then x.g = nil end end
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

-- What the money of a letter is: { { src, copper }, …, sale = { item, n,
-- copper } }, as the mailbox's own record of the sale has them (Capture.lua).
local function letter(i)
	local _, _, sender, _, money, _, _, _, _, _, _, canReply = GetInboxHeaderInfo(i)
	money = num(money)
	if money <= 0 then return nil end
	-- (Of the invoice, the kind and the deposit: never the other player's
	-- name.)
	local kind, item, bid, deposit, cut, n
	if GetInboxInvoiceInfo then
		local _
		kind, item, _, bid, _, deposit, cut, _, _, _, n = GetInboxInvoiceInfo(i)
	end
	if kind == "seller" then
		local back = math.min(num(deposit), money)
		return { { "a", money - back }, { "d", back }, sale = { item = item, n = tonumber(n) or 1, amount = num(bid) - num(cut) } }
	end
	if canReply then return { { ns.Rivals and ns.Rivals.Mine(sender) and "o" or "p", money }, } end
	-- A letter of the game's own: a bid that lost comes back.
	return { { "b", money }, }
end

-- The letters as last shown, and what is to pay for those paid on delivery:
-- once taken a letter may be gone. One asked for and still there as it was
-- (`asked`: { its gold and its price, when }) is not to come twice.
local letters, prices, asked, inbox = {}, {}, {}, nil
local function signature(i)
	local _, _, _, _, money, cod = GetInboxHeaderInfo(i)
	return num(money) .. ":" .. num(cod)
end
local function ask(i) asked[i] = { was = signature(i), at = ns.Now() } end
local function readLetters()
	local shown, all = 0, nil
	if GetInboxNumItems then shown, all = GetInboxNumItems() end
	local count = num(shown) .. ":" .. num(all)
	if count ~= inbox then asked, inbox = {}, count end
	letters, prices = {}, {}
	for i = 1, num(shown) do
		local a = asked[i]
		if a and ns.Now() - a.at <= E.WAIT and a.was == signature(i) then
			letters[i], prices[i] = false, 0
		else
			letters[i], prices[i] = letter(i) or false, num((select(6, GetInboxHeaderInfo(i))))
		end
	end
end
-- The sales whose gold was taken, each with its moment: said on its invoice,
-- which the mailbox's record may write a moment later. (Letters alike are
-- worth the same: any of them.)
local got = {}
local function settle()
	local c = ns.Char()
	if #got == 0 or not c then return end
	for k = #got, 1, -1 do
		local s, found = got[k], nil
		for _, e in ipairs(type(c.invoices) == "table" and c.invoices or {}) do
			if not found and type(e) == "table" and e.kind == "sale" and not e.got and e.item == s.item and num(e.n) == s.n and num(e.amount) == s.amount then found = e end
		end
		if found then found.got = s.at end
		if found or ns.Now() - s.at > 3600 then table.remove(got, k) end
	end
end
E.Settle = settle
local function sumOf(parts)
	local sum = 0
	for _, p in ipairs(parts or {}) do sum = sum + p[2] end
	return sum
end
local function taken(i)
	local parts = letters[i]
	if parts == nil then
		parts = letter(i)
	elseif parts and (parts[1][1] == "b" or parts.sale and (type(parts.sale.item) ~= "string" or parts.sale.item == "")) then
		-- (Its invoice, or its item's name, may have come since.)
		local now = letter(i)
		if now and sumOf(now) == sumOf(parts) then parts = now end
	end
	letters[i] = false
	if parts then ask(i) end
	for _, p in ipairs(parts or {}) do E.Expect(p[1], p[2]) end
	local s = parts and parts.sale
	if s and type(s.item) == "string" and s.item ~= "" and s.amount > 0 then
		s.at = ns.Now()
		got[#got + 1] = s
		settle()
	end
end
-- A letter paid on delivery: its goods taken, its price goes.
local function paid(i)
	local cod = num(prices[i])
	if cod > 0 then
		prices[i] = 0
		ask(i)
		E.Expect("c", -cod)
	end
end
ns.On("MAIL_SHOW", function() ns.Safe(readLetters) end)
ns.On("MAIL_INBOX_UPDATE", function() ns.Safe(readLetters) end)
ns.On("MAIL_CLOSED", function() ns.Safe(settle) end)

-- ---------------------------------------------------- what the player does

local function after(name, fn)
	if hooksecurefunc and type(_G[name]) == "function" then hooksecurefunc(name, function(...) ns.Safe(fn, ...) end) end
end
after("TakeInboxMoney", taken)
after("AutoLootMailItem", taken)
after("AutoLootMailItem", paid)
after("TakeInboxItem", paid)
-- (Pressed again with nothing left to repair, no gold goes: not for long.)
after("RepairAllItems", function(guild) if not guild then forget("r") E.Expect("r", false, 3) end end)
after("TakeTaxiNode", function() E.Expect("f", false) end)
-- Gold to one of the player's own characters is not spent (its name is
-- compared, never kept); the postage is. (The game may ask first and keep
-- its button off for a few seconds: good for a minute, or to the next
-- letter.)
after("SendMail", function(to)
	local gold = GetSendMailMoney and num((GetSendMailMoney())) or 0
	forget("o")
	if gold > 0 and ns.Rivals and ns.Rivals.Mine(to) then E.Expect("o", -gold, 60) end
end)
ns.On("MAIL_FAILED", function() forget("o") end)
-- (Goods no merchant buys ask no deposit: nothing to wait for. None said of
-- goods a merchant does buy is an answer not to go by.)
local function posted(commodity, location, duration, qty)
	local item = C_Item and C_Item.GetItemID and location and C_Item.GetItemID(location) or nil
	local asks = C_AuctionHouse[commodity and "CalculateCommodityDeposit" or "CalculateItemDeposit"]
	local copper = asks and item and tonumber((asks(commodity and item or location, duration, qty))) or nil
	if copper == 0 and ns.Guard and ns.Guard.VendorPrice(item) then copper = nil end
	deposit = copper and copper * 2 + num(qty)
	if copper ~= 0 then E.Expect("d", false, nil, deposit) end
end
if hooksecurefunc and C_AuctionHouse then
	for _, name in ipairs({ "PostItem", "PostCommodity", "ConfirmPostItem", "ConfirmPostCommodity", }) do
		local commodity = name:find("Commodity", 1, true) ~= nil
		if type(C_AuctionHouse[name]) == "function" then hooksecurefunc(C_AuctionHouse, name, function(...) ns.Safe(posted, commodity, ...) end) end
	end
end
-- A post the game refused, or asks about first: no deposit goes.
-- (The game answers in order: the oldest one's.)
ns.On("AUCTION_HOUSE_POST_ERROR", function() forget("d", true) end)
ns.On("AUCTION_HOUSE_POST_WARNING", function() forget("d", true) end)
ns.On("AUCTION_HOUSE_SHOW_ERROR", function(_, code)
	if ns.Auctions and ns.Auctions.ErrorFits and ns.Auctions.ErrorFits(code, "post") then forget("d") end
end)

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
local function empty() return { into = {}, out = {}, back = {}, moved = 0, unknown = 0, earned = 0, spent = 0, net = 0 } end
-- (More deposits back than paid in these days: they were paid before.
-- `back`: how much of each source.)
local function close(sum)
	for src, v in pairs(sum.out) do
		if v < 0 then
			sum.back[src], sum.into.k, sum.out[src] = -v, num(sum.into.k) - v, nil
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
-- into, out, back, earned, spent, net, moved, unknown }. Days with nothing are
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
-- the most gold: { c, key, name (with the surname when two share the first
-- name), gold, seen, me }; second value: whether others
-- with gold are left out (the other faction's, another realm's).
function E.Characters()
	local me, out, far = ns.Char(), {}, false
	local names = {}
	if not me then return out, far end
	for guid, c in pairs(ns.db and type(ns.db.characters) == "table" and ns.db.characters or {}) do
		if type(c) == "table" and c ~= me and not (ns.Alts and ns.Alts.Near and ns.Alts.Near(c, me)) then
			far = far or num(c.money) > 0
		elseif type(c) == "table" then
			local mine = c == me
			local name = ns.Plain(c.name or "?")
			names[name] = (names[name] or 0) + 1
			out[#out + 1] = { c = c, key = tostring(guid), name = name, gold = mine and num(GetMoney and GetMoney() or c.money) or num(c.money), seen = type(c.seen) == "table" and tonumber(c.seen.money) or nil, me = mine }
		end
	end
	for _, p in ipairs(out) do
		if names[p.name] > 1 and type(p.c.surname) == "string" then p.name = p.name .. " " .. ns.Plain(p.c.surname) end
	end
	table.sort(out, function(a, b)
		if a.me ~= b.me then return a.me end
		if a.gold ~= b.gold then return a.gold > b.gold end
		if a.name ~= b.name then return a.name < b.name end
		return a.key < b.key
	end)
	return out, far
end

-- What a character has on sale, after the cut, and what waits at its
-- mailbox; second value: how many auctions. (One sold or taken off since
-- the auction house was last seen is no longer on sale: Export.lua.)
function E.Coming(c)
	local worth, n = 0, 0
	for _, a in ipairs(ns.Export and ns.Export.Auctions and (ns.Export.Auctions(c)) or {}) do
		if a.status == "on sale" and a.n > 0 then
			worth, n = worth + num(a.price) * a.n * (a.house == "Blackwater" and 0.85 or 0.95), n + 1
		end
	end
	local waiting = ns.Auctions and ns.Auctions.Waiting and ns.Auctions.Waiting(c)
	return math.floor(worth + 0.5) + (waiting and num(waiting.gold) or 0), n
end

-- --------------------------------------------------------- «Rifallo»

-- The days of sales it looks at.
E.AGAIN_DAYS = 14

-- The crafts under way, which the gold and the materials are for first: {
-- { spell, crafts } }, the app's plan's, those followed (Follow.lua) and those
-- on the shopping list, each once; and which are the plan's, which not.
local function underWay()
	local K, F = ns.NativeCraft, ns.Follow
	local list, plan, own = {}, {}, {}
	local left = ns.Home.PlanLeft() or {}
	for _, l in ipairs(next(left) and ns.Lists().crafts or {}) do
		if num(left[l.spell]) > 0 and not plan[l.spell] then
			plan[l.spell] = left[l.spell]
			list[#list + 1] = { spell = l.spell, crafts = left[l.spell] }
		end
	end
	local function add(spell, n, opts)
		if not (spell and n > 0) or own[spell] then return end
		own[spell] = n
		if not plan[spell] then list[#list + 1] = { spell = spell, crafts = n, opts = opts } end
	end
	local kind, f = nil, nil
	if F and F.Get then kind, f = F.Get() end
	for _, x in ipairs(kind == "craft" and type(f.r) == "table" and f.r or {}) do
		add(tonumber(x.s), num(x.n) - num(x.made), { ceilings = x.c, vendor = x.v })
	end
	local rec = K.Remembered()
	for _, x in ipairs(rec and (rec.recipes or { rec }) or {}) do
		-- (On the list and all made: only to be taken off it.)
		if not (F and F.Left and F.Left(x.spell) == 0) then add(x.spell, x.crafts, x.opts) end
	end
	return list, plan, own
end

-- How many recipes more the shopping list and the bar on screen hold; and
-- how many the one that is full has.
local function room()
	local K, F = ns.NativeCraft, ns.Follow
	local listed, followed = (K.OnList()), 0
	local kind, f = nil, nil
	if F and F.Get then kind, f = F.Get() end
	if kind == "craft" and not (F.State() or {}).done then followed = #(type(f.r) == "table" and f.r or {}) end
	return math.max(0, math.min(K.LIST_MAX - listed, (F and F.RECIPES or K.LIST_MAX) - followed)), listed, followed
end

-- What of the goods this character sold of late still pays to craft, the
-- most gold first: { spell, out, name, n = crafts, gain, plan }, as many as the
-- shopping list still holds. The crafts are those Today would say (Home.lua
-- H.ToMake), as far as the gold pays them beside those under way; the gain is
-- the batch's own (Crafting.lua C.Value: the materials held cover the first
-- crafts, the others buy theirs), at a price to count on. Not a thing whose
-- craft is under way already (`busy`: how many are). `why`: with none, what
-- the first one lacks.
local function again()
	local out = { busy = 0 }
	local c, H, K, S, C = ns.Char(), ns.Home, ns.NativeCraft, ns.Sets, ns.CraftQueue
	if not (c and H and H.ToMake and H.PlanLeft and K and K.OnList and S and S.ForRecipes and C and C.Recipes) then return out end
	local sold, from = {}, ns.Now() - E.AGAIN_DAYS * 86400
	for _, e in ipairs(type(c.invoices) == "table" and c.invoices or {}) do
		if type(e) == "table" and e.kind == "sale" and tonumber(e.itemId) and num(e.at) >= from then sold[tonumber(e.itemId)] = true end
	end
	if not next(sold) then return out end
	local first, plan, own = underWay()
	-- (One recipe a thing: the plan's, else the one that earns most of those
	-- that can be made now.)
	local mine, best, busy = H.Made(), {}, {}
	local all = C.Recipes(true)
	for _, v in ipairs(all) do
		if sold[v.out] and own[v.spell] and not busy[v.out] then busy[v.out], out.busy = true, out.busy + 1 end
	end
	for _, v in ipairs(all) do
		local b = best[v.out]
		if sold[v.out] and not busy[v.out] and v.outlet == "auction" and num(v.profit) > 0 and H.Turn(v.spell) and H.Sure(v)
			and not (b and (plan[b.v.spell] or b.v.profit >= v.profit and not plan[v.spell])) then
			local n = num(H.ToMake(v, mine))
			if n > 0 then best[v.out] = { v = v, n = n } end
		end
	end
	local list, memo = {}, {}
	for item, b in pairs(best) do
		local v = b.v
		local w = C.Value(v.spell, memo, b.n)
		if w and H.Sure(w) then list[#list + 1] = { spell = v.spell, out = item, name = ns.Plain(v.name or ""), n = b.n, gain = w.profit, plan = plan[v.spell] } end
	end
	if #list == 0 then return out end
	table.sort(list, function(a, b)
		if a.gain ~= b.gain then return a.gain > b.gain end
		return a.spell < b.spell
	end)
	local places, by = room(), {}
	if places == 0 then out.full = true return out end
	-- The gold, the materials and what is on sale, once: what is under way
	-- first, then these.
	local recs = {}
	for k, r in ipairs(first) do recs[k] = r end
	for k = 1, math.min(#list, 2 * K.LIST_MAX) do
		local e = list[k]
		by[e.spell] = e
		if not e.plan then recs[#recs + 1] = { spell = e.spell, crafts = e.n } end
	end
	local set, holds, taken = S.ForRecipes(recs), S.Holdings(), {}
	local function held(i) return math.max(0, holds(i) - (taken[i] or 0)) end
	for _, b in ipairs(set and set.batches or {}) do
		local e = by[b.spell]
		if e and b.fit > 0 and #out < places then
			local w = C.Value(b.spell, { held = held }, b.fit)
			-- (The plan's whole batch earns what the app says it does.)
			local said = e.plan == b.fit and tonumber(K.Info(b.spell).profit) or nil
			if w and H.Sure(w) then
				e.n, e.gain = b.fit, said or w.profit
				out[#out + 1] = e
			end
		elseif e and b.fit == 0 and not out.why then
			out.why = S.WhyNot(b)
		end
		for _, g in ipairs(S.Leaves(b)) do taken[g.i] = (taken[g.i] or 0) + num(g.held) end
	end
	table.sort(out, function(a, b)
		if a.gain ~= b.gain then return a.gain > b.gain end
		return a.spell < b.spell
	end)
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
	local n, listed, only, mine = 0, 0, nil, {}
	local all = E.Again()
	-- What each buys when what is held goes once, to those under way first:
	-- a recipe that alone would say it has all may share it with another.
	local recs, buys, uses = {}, {}, {}
	for k, x in ipairs((underWay())) do recs[k] = x end
	for _, e in ipairs(all) do if (not spell or e.spell == spell) and not e.plan then recs[#recs + 1] = { spell = e.spell, crafts = e.n } end end
	local joint = S.ForRecipes(recs)
	for _, l in ipairs(joint and joint.lines or {}) do for _, u in ipairs(l.uses) do buys[u.batch.spell] = true end end
	for _, e in ipairs(all) do
		if not spell or e.spell == spell then
			local r = S.ForRecipe(e.spell, e.n)
			if r then
				-- (Followed as the plan's only when it is all of it: the list
				-- then says the plan's own count.)
				r.from = e.plan == e.n and "plan" or "box"
				-- (With nothing to buy at auction there is nothing to list:
				-- followed alone.)
				local on = (#r.lines > 0 or buys[e.spell]) and K.Remember(r)
				if on then
					listed = listed + 1
					for _, g in ipairs(r.reagents) do uses[g.i] = true end
				end
				if F and F.Craft(r) or on then n, only, mine[e.spell] = n + 1, e.name, true end
			end
		end
	end
	if n == 0 then
		local _, l, f = room()
		ns.Flash(all.full and (l >= K.LIST_MAX and string.format(T("La lista della spesa ha già %d ricette: compra quelle, o togline una.", "The shopping list has %d recipes already: buy those, or take one off."), l)
				or string.format(T("Seguo già %d ricette: questa non sta nella barra sullo schermo.", "%d recipes are followed already: this one is not on the bar on screen."), f))
			or all.why or all.busy > 0 and T("Quello che conviene rifare l'hai già avviato.", "What pays to make again is under way already.")
			or T("Niente di quello che hai venduto conviene rifarlo adesso.", "Nothing you sold pays to make again right now."))
		return nil
	end
	-- Those followed with nothing to buy that share a material with one on the
	-- list: on it too, which else would count what they take as its own.
	local kind, f = nil, nil
	if listed > 0 and F and F.Get then kind, f = F.Get() end
	for _, b in ipairs(kind == "craft" and joint and joint.batches or {}) do
		local x, share = nil, false
		for _, y in ipairs(f.r) do if y.s == b.spell and num(F.Left(y.s)) > 0 and not select(2, K.OnList(y.s)) then x = y end end
		for _, g in ipairs(x and S.Leaves(b) or {}) do share = share or uses[g.i] end
		if share and K.Remember({ spell = x.s, crafts = F.Left(x.s), from = x.from, name = x.t, opts = { ceilings = x.c, vendor = x.v } })
			and mine[x.s] then listed = listed + 1 end
	end
	ns.Moved()
	if listed == n then
		ns.Flash(n == 1 and string.format(T("%s: sulla lista. Ti seguo fino alla vendita.", "%s: on the list. I follow it to its sale."), only)
			or string.format(T("%d ricette sulla lista. Ti seguo fino alla vendita.", "%d recipes on the list. I follow them to their sale."), n))
	else
		ns.Flash(n == 1 and string.format(T("%s: niente da comprare all'asta. Ti seguo fino alla vendita.", "%s: nothing to buy at auction. I follow it to its sale."), only)
			or string.format(T("%d ricette: ti seguo fino alla vendita.", "%d recipes: I follow them to their sale."), n))
	end
	if listed > 0 and A and A.OpenRecipe and ns.Items and ns.Items.AuctionOpen and ns.Items.AuctionOpen() then A.OpenRecipe(K.Remembered()) end
	return n
end
