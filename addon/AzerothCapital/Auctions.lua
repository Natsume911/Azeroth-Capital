-- Azeroth Capital — the record of your own auctions: each one posted (when,
-- at what price, for how long, the deposit, the units listed cheaper, the
-- advice it answers) and how it ended (sold, expired, cancelled) and when.
-- The app sets it beside what it forecast: how fast your auctions really
-- sell, and at which length. Only facts the game shows you are kept, in
-- one short string per auction; nothing here starts an action, and no
-- other player's name goes in this record. Who sells under your auctions
-- (a name the auction house shows anyone) is kept apart, by Rivals.lua,
-- while its option is on.
--
--   posts = { "id:item:qty:price:at:hours:deposit:ahead:lowest:advice:house", … }
--   ends  = { "id:item:qty:outcome:at:source", … }
--     outcome s (sold), e (expired), c (cancelled);
--     source l (your auctions at the house), m (mail), y (game message),
--     x (cancelled from the addon's own Auction panel, before 0.15.0).
-- At most 400 of each per character, 30 days.

local _, ns = ...
local A = {}
ns.Auctions = A

A.MAX, A.DAYS = 400, 30
A.HOURS = { [1] = 2, [2] = 8, [3] = 24 }
local PENDING_WAIT = 30 -- seconds a post waits for the game to create it

local function list(c, key)
	if type(c[key]) ~= "table" then c[key] = {} end
	return c[key]
end

-- Fields of a record (empty ones are nil).
function A.Fields(s)
	local out = {}
	for f in (tostring(s) .. ":"):gmatch("([^:]*):") do out[#out + 1] = f end
	return out
end

local function num(f) return tonumber(f) end

local function trim(t)
	local oldest = ns.Now() - A.DAYS * 86400
	local keep = {}
	for _, s in ipairs(t) do
		local f = A.Fields(s)
		local at = num(f[5])
		if at and at >= oldest then keep[#keep + 1] = s end
	end
	while #keep > A.MAX do table.remove(keep, 1) end
	return keep
end

-- The posts of a character, parsed: { id, item, qty, price, at, hours, … , index }.
function A.Posts(c)
	local out = {}
	for i, s in ipairs(list(c, "posts")) do
		local f = A.Fields(s)
		out[#out + 1] = { id = num(f[1]) or 0, item = num(f[2]), qty = num(f[3]) or 0, price = num(f[4]), at = num(f[5]) or 0,
			hours = num(f[6]) or 24, deposit = num(f[7]), advice = num(f[10]), house = f[11], index = i }
	end
	return out
end

function A.Ends(c)
	local out = {}
	for _, s in ipairs(list(c, "ends")) do
		local f = A.Fields(s)
		out[#out + 1] = { id = num(f[1]) or 0, item = num(f[2]), qty = num(f[3]) or 0, outcome = f[4], at = num(f[5]) or 0, source = f[6] }
	end
	return out
end

-- Posts still on sale as far as the record knows, oldest first: no end
-- names them, and a sale has not covered all their units.
function A.Open(c, item)
	local ends = A.Ends(c)
	local sold, over = {}, {}
	for _, e in ipairs(ends) do
		if e.id ~= 0 then
			if e.outcome == "s" then sold[e.id] = (sold[e.id] or 0) + (e.qty > 0 and e.qty or 0) end
			if e.outcome ~= "s" then over[e.id] = true end
			if e.outcome == "s" and e.source == "l" then over[e.id] = true end
		end
	end
	local out = {}
	for _, p in ipairs(A.Posts(c)) do
		if (not item or p.item == item) and not (p.id ~= 0 and (over[p.id] or (sold[p.id] or 0) >= p.qty)) then
			out[#out + 1] = p
		end
	end
	table.sort(out, function(a, b) return a.at < b.at end)
	return out
end

-- The house a post was made at is the one the player is at ("n" for
-- Blackwater, "f" for a faction's).
local function here()
	return ns.CurrentHouse and ns.CurrentHouse() == "neutral" and "n" or "f"
end

-- Units of each item this character posted at the house the player is at
-- (`house`, "n" or "f", for another) after `since` (a time), that are
-- still on sale or sold: an auction that expired or was cancelled gave its
-- units back, to be posted again. { [itemID] = units }; the second, the
-- same after `later` (a second time, read in the same pass).
function A.PostedSince(since, later, house)
	local c = ns.Char()
	local out, out2 = {}, {}
	if not c then return out, out2 end
	-- (Read with one pattern a record, not field by field: the sell list
	-- asks on every change of the bags. Only read: a character with no
	-- record gets none saved.)
	local back = {}
	for _, e in ipairs(type(c.ends) == "table" and c.ends or {}) do
		local id, outcome = tostring(e):match("^(%d+):[^:]*:[^:]*:(%a)")
		if id and id ~= "0" and (outcome == "e" or outcome == "c") then back[id] = true end
	end
	local neutral = (house or here()) == "n"
	since, later = tonumber(since) or 0, tonumber(later)
	for _, p in ipairs(type(c.posts) == "table" and c.posts or {}) do
		p = tostring(p)
		local id, item, qty, at = p:match("^(%d+):(%d+):(%d+):[^:]*:(%d+):")
		at = tonumber(at)
		if at and (p:sub(-2) == ":n") == neutral and not (id ~= "0" and back[id]) then
			item, qty = tonumber(item), tonumber(qty)
			if at > since then out[item] = (out[item] or 0) + qty end
			if later and at > later then out2[item] = (out2[item] or 0) + qty end
		end
	end
	return out, out2
end

-- Units of each item this character has on sale at the house the player
-- is at, as far as the record knows (A.Open, their time not run out).
-- { [itemID] = units }.
function A.OnSale()
	local c = ns.Char()
	local out = {}
	if not c then return out end
	local house, now = here(), ns.Now()
	for _, p in ipairs(A.Open(c)) do
		if p.item and (p.house == "n" and "n" or "f") == house and p.at + p.hours * 3600 > now then
			out[p.item] = (out[p.item] or 0) + p.qty
		end
	end
	return out
end

-- What this character's auctions still on sale should bring (copper, the
-- house's cut taken), at either house. One priced over A.DEAR times the
-- usual price, or of an item with no price known, counts for nothing: how
-- often such a lot sells was never measured (Goal.lua G.LOTS).
A.DEAR = 1.25
function A.Coming()
	local c = ns.Char()
	if not (c and type(c.posts) == "table") then return 0 end
	local now, sum = ns.Now(), 0
	for _, p in ipairs(A.Open(c)) do
		local low, usual = ns.GetPrice(p.item)
		usual = tonumber(usual) or low
		if usual and p.price and p.price <= usual * A.DEAR and p.at + p.hours * 3600 > now then
			sum = sum + math.floor(p.price * p.qty * (p.house == "n" and 0.85 or 0.95))
		end
	end
	return sum
end

-- ------------------------------------------------------------ posting

-- Posts sent that the game has not confirmed yet, oldest first: { c, f
-- (the record's fields, its id 0 for now), at, confirm (the game asks the
-- player to confirm it), multi (the game posts several, one by one) }. A
-- post goes in the record only once the game says its auction exists: one
-- the server refused, or never answered, is never an open auction of the
-- record (it would take a later sale). The server answers posts in turn:
-- an answer is the oldest one's.
A.sent = {}

-- The oldest post still waiting; one the server has not answered in
-- PENDING_WAIT seconds is dropped (a dialog waiting for the player's
-- confirmation, or the game posting several, keeps it).
local function oldest()
	while A.sent[1] do
		local p = A.sent[1]
		if p.confirm or p.multi or ns.Now() - p.at <= PENDING_WAIT then return p end
		table.remove(A.sent, 1)
	end
	return nil
end

local function unsend(p)
	for k, x in ipairs(A.sent) do
		if x == p then
			table.remove(A.sent, k)
			return
		end
	end
end

-- Units of each item sent to post at the house the player is at (`house`,
-- "n" or "f", for another) that the game has not confirmed yet: the
-- record has them once it does. Only a post sent less than PENDING_WAIT
-- seconds ago, or one the game is posting as several (one waiting for a
-- confirmation the player may turn down is not counted past that).
-- { [itemID] = units }.
function A.Sending(house)
	local out = {}
	house = house or here()
	for _, p in ipairs(A.sent) do
		local f = p.f
		if (p.multi or ns.Now() - p.at <= PENDING_WAIT) and f[11] == house then
			out[f[2]] = (out[f[2]] or 0) + f[3]
		end
	end
	return out
end

-- A post the game confirmed: in the record, with the game's id (0 when it
-- does not say), and the units created when fewer than posted.
local function keep(p, auctionID, made)
	unsend(p)
	local f = p.f
	f[1] = math.floor(tonumber(auctionID) or 0)
	if made then f[3] = math.floor(made) end
	local posts = list(p.c, "posts")
	posts[#posts + 1] = table.concat(f, ":")
	p.c.posts = trim(posts)
	if ns.Play then ns.Play.Count("posts") end
	if ns.Learn then ns.Safe(ns.Learn.OnPost, p.c, f) end
end

-- A post the game just accepted (from any window: the hooks below), kept
-- until the game says its auction was created.
function A.RecordPost(location, duration, qty, price, commodity)
	local c = ns.Char()
	if not (c and location and tonumber(price) and tonumber(qty)) then return end
	-- A post still waiting for a confirmation the player turned down never
	-- became an auction.
	for k = #A.sent, 1, -1 do
		if A.sent[k].confirm then table.remove(A.sent, k) end
	end
	local item = C_Item and C_Item.GetItemID and C_Item.GetItemID(location)
	if not item then return end
	local hours = A.HOURS[tonumber(duration) or 3] or 24
	local deposit
	if commodity and C_AuctionHouse.CalculateCommodityDeposit then
		deposit = C_AuctionHouse.CalculateCommodityDeposit(item, duration, qty)
	elseif not commodity and C_AuctionHouse.CalculateItemDeposit then
		deposit = C_AuctionHouse.CalculateItemDeposit(location, duration, qty)
	end
	-- Units of others listed cheaper, and the lowest price: from the book
	-- the window just searched, when there is one.
	local ahead, lowest
	local G = ns.Guard
	local book = G and G.BookFor and G.BookFor(item)
	if book then
		ahead, lowest = G.Ahead(book, price), book.lowest
	end
	-- The advice it answers: the app's sell list.
	local advice
	for _, l in ipairs((ns.Lists and ns.Lists().posts) or {}) do
		if l.i == item and tonumber(l.k) then advice = l.k end
	end
	local house = ns.CurrentHouse and ns.CurrentHouse() == "neutral" and "n" or "f"
	A.sent[#A.sent + 1] = { c = c, at = ns.Now(), f = { 0, item, math.floor(qty), math.floor(price), ns.Now(), hours, math.floor(tonumber(deposit) or 0),
		ahead or "", lowest or "", advice or "", house } }
end

-- The game created it: the oldest post waiting goes in the record, with
-- the auction's id.
function A.OnCreated(auctionID)
	local p = oldest()
	if p and tonumber(auctionID) then keep(p, auctionID) end
end

-- The game refused it (an error before the auction existed), or the
-- window closed while it waited for a confirmation that never came.
function A.Drop()
	local p = oldest()
	if p then unsend(p) end
end

-- The game asks the player to confirm the post just made (its dialog).
function A.OnWarning()
	local p = A.sent[#A.sent]
	if p then p.confirm = true end
end

-- The game posts several auctions of one post, one by one: the post is
-- kept once the last is created (without the game's id, which it gives
-- for each auction); stopped half-way, with the units created.
function A.OnMultisell(created, total)
	local p = oldest()
	if not p then return end
	p.multi, p.at = true, ns.Now()
	created, total = tonumber(created), tonumber(total)
	if created and total and created >= total then keep(p, 0) end
end

function A.OnMultisellFailed(created)
	local p = oldest()
	if not (p and p.multi) then return end
	if (tonumber(created) or 0) > 0 then keep(p, 0, created) else unsend(p) end
end

-- ------------------------------------------------------------ endings

-- Which open auction of an item an outcome without the game's id is
-- about: for a sale, one running when it sold (the same quantity and unit
-- price first, when the invoice says them), the oldest; for an expiry,
-- the one whose time ran out last before the letter; for a cancel, the
-- newest running. 0 when none fits.
function A.Resolve(c, item, qty, outcome, at, price)
	local best, score
	for _, p in ipairs(A.Open(c, item)) do
		local ends = p.at + p.hours * 3600
		local s
		if outcome == "s" and p.at <= at + 60 and at <= ends + 3600 then
			s = -p.at
			if qty and qty > 0 and p.qty == qty then s = s + 1e12 end
			if price and p.price and math.abs(p.price - price) <= 1 then s = s + 2e12 end
		elseif outcome == "e" and ends <= at + 3600 then
			s = ends
		elseif outcome == "c" and p.at <= at + 60 and at <= ends then
			s = p.at
		end
		if s and (not score or s > score) then best, score = p, s end
	end
	return best and best.id or 0
end

-- How an auction ended. `id` 0: the game did not say which (A.Resolve).
-- `qty` 0: not said (the game's message; the mail says it). `price`: the
-- unit price, when an invoice tells it.
function A.RecordEnd(id, item, qty, outcome, source, at, price)
	local c = ns.Char()
	item = tonumber(item)
	if not (c and item) then return end
	at = at or ns.Now()
	id = tonumber(id) or 0
	if id == 0 then id = A.Resolve(c, item, tonumber(qty), outcome, at, tonumber(price)) end
	-- One end per auction and kind of news: the same sale seen again in
	-- the list, or the same message, adds nothing.
	for _, e in ipairs(A.Ends(c)) do
		if id ~= 0 and e.id == id and e.outcome == outcome and e.source == source then return end
	end
	local ends = list(c, "ends")
	ends[#ends + 1] = table.concat({ id, item, math.floor(tonumber(qty) or 0), outcome, at, source }, ":")
	c.ends = trim(ends)
	if outcome == "c" and ns.Play then ns.Play.Count("cancels") end
	if ns.Learn then ns.Safe(ns.Learn.OnEnd, c, id, item, tonumber(qty), outcome, at) end
end

-- Your auctions as the house listed them: a sale it marks (waiting for the
-- mail) ends the auction; one gone from the list after its time ended
-- expired. `before`: the previous list of this house.
function A.FromOwnedList(before, now_list, seen)
	for _, a in ipairs(now_list) do
		if a.a and a.s == 1 then A.RecordEnd(a.a, a.i, a.n, "s", "l") end
	end
	local present = {}
	for _, a in ipairs(now_list) do if a.a then present[a.a] = true end end
	for _, a in ipairs(before or {}) do
		if a.a and not present[a.a] and a.s ~= 1 and tonumber(a.t) and tonumber(seen) and seen + a.t <= ns.Now() + 60 then
			A.RecordEnd(a.a, a.i, a.n, "e", "l")
		end
	end
end

-- The client's own words for the auction letters and messages, as
-- patterns: in every language the client speaks.
local function pattern(fmt)
	if type(fmt) ~= "string" or fmt == "" then return nil end
	-- Magic characters escaped, then the placeholders made captures.
	local p = fmt:gsub("([%(%)%.%+%-%*%?%[%]%^%$])", "%%%1")
	p = p:gsub("%%s", "(.+)")
	p = p:gsub("%%d", "%%d+")
	return "^" .. p .. "$"
end
A.Pattern = pattern

-- A letter returning goods: expired or cancelled, by its subject.
function A.ReturnKind(subject)
	if type(subject) ~= "string" then return nil end
	local expired, removed = pattern(AUCTION_EXPIRED_MAIL_SUBJECT), pattern(AUCTION_REMOVED_MAIL_SUBJECT)
	if expired and subject:match(expired) then return "e" end
	if removed and subject:match(removed) then return "c" end
	return nil
end

-- A game message about an auction: the outcome and the item's name.
-- A message the client keeps secret (during an encounter) is left: the
-- letter that follows records the outcome.
function A.MessageKind(text)
	if type(text) ~= "string" or ns.Secret(text) then return nil end
	for outcome, fmt in pairs({ s = ERR_AUCTION_SOLD_S, e = ERR_AUCTION_EXPIRED_S }) do
		local p = pattern(fmt)
		local name = p and text:match(p)
		if name then return outcome, name end
	end
	return nil
end

function A.OnSystemMessage(text)
	local outcome, name = A.MessageKind(text)
	if not outcome then return end
	local id = C_Item and C_Item.GetItemInfoInstant and C_Item.GetItemInfoInstant(name)
	if type(id) == "number" then A.RecordEnd(0, id, 0, outcome, "y") end
end

-- ------------------------------------------------------------ your sales

-- The sale invoices every character kept (Capture.lua: no other player's
-- name in them), by item: { [itemID or name] = { { n, unit, at }, … } },
-- an invoice the client gave no item id for under its name. Kept under
-- the stamp (ns.Memo): a tooltip asks again and again.
local function salesByItem()
	local out = {}
	for _, c in pairs(ns.db and type(ns.db.characters) == "table" and ns.db.characters or {}) do
		for _, e in ipairs(type(c) == "table" and type(c.invoices) == "table" and c.invoices or {}) do
			local units, amount, at = type(e) == "table" and tonumber(e.n) or 0, type(e) == "table" and tonumber(e.amount) or 0, type(e) == "table" and tonumber(e.at)
			local key = type(e) == "table" and e.kind == "sale" and (tonumber(e.itemId) or (type(e.item) == "string" and e.item)) or nil
			if key and units > 0 and amount > 0 and at then
				local list = out[key]
				if not list then
					list = {}
					out[key] = list
				end
				list[#list + 1] = { n = units, unit = math.floor(amount / units + 0.5), at = at }
			end
		end
	end
	return out
end

-- Your last sales of an item at auction, the newest first, `limit` of them
-- (3 by default): { n = units, unit = what a unit brought after the cut,
-- at }, from every character's sale invoices.
function A.LastSales(itemID, limit)
	if not itemID then return {} end
	local index = ns.Memo and ns.Memo("auctions:sales", salesByItem) or salesByItem()
	local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	local name = info and (info(itemID)) or nil
	local out = {}
	for _, list in ipairs({ index[itemID] or {}, type(name) == "string" and index[name] or {} }) do
		for _, x in ipairs(list) do out[#out + 1] = x end
	end
	table.sort(out, function(a, b) return a.at > b.at end)
	for k = #out, (limit or 3) + 1, -1 do out[k] = nil end
	return out
end

local function ago(at)
	local m = math.floor((ns.Now() - at) / 60)
	if m < 1 then return ns.T("adesso", "just now") end
	if m < 60 then return string.format(ns.T("%d min fa", "%d min ago"), m) end
	if m < 48 * 60 then return string.format(ns.T("%d h fa", "%d h ago"), math.floor(m / 60)) end
	return string.format(ns.T("%d g fa", "%d d ago"), math.floor(m / 1440))
end

-- The tooltip's line (with Shift): «Le tue ultime vendite: 5 a 28s 50c
-- netti, 3 g fa · …». nil when there is none.
function A.LastSalesText(itemID)
	local sales = A.LastSales(itemID, 3)
	if #sales == 0 then return nil end
	local parts = {}
	for k, x in ipairs(sales) do
		parts[k] = string.format(ns.T("%d a %s netti, %s", "%d at %s net, %s"), x.n, ns.Coins(x.unit), ago(x.at))
	end
	return ns.T("Le tue ultime vendite: ", "Your last sales: ") .. table.concat(parts, " · ")
end

-- ------------------------------------------------------------ the record

-- How many posts have an end, of those whose time is up: what the record
-- can tell (the self-test and the tests read it).
function A.Coverage(c)
	c = c or ns.Char()
	if not c then return 0, 0 end
	local ended = {}
	for _, e in ipairs(A.Ends(c)) do if e.id ~= 0 then ended[e.id] = true end end
	local due, known = 0, 0
	for _, p in ipairs(A.Posts(c)) do
		if p.at + p.hours * 3600 <= ns.Now() then
			due = due + 1
			if p.id ~= 0 and ended[p.id] then known = known + 1 end
		end
	end
	return known, due
end

-- ------------------------------------------------------------ wiring

if hooksecurefunc and C_AuctionHouse then
	if type(C_AuctionHouse.PostCommodity) == "function" then
		hooksecurefunc(C_AuctionHouse, "PostCommodity", function(location, duration, qty, unit)
			ns.Safe(A.RecordPost, location, duration, qty, unit, true)
		end)
	end
	if type(C_AuctionHouse.PostItem) == "function" then
		hooksecurefunc(C_AuctionHouse, "PostItem", function(location, duration, qty, bid, buyout)
			ns.Safe(A.RecordPost, location, duration, qty, buyout or bid, false)
		end)
	end
end

ns.On("AUCTION_HOUSE_AUCTION_CREATED", function(_, auctionID) ns.Safe(A.OnCreated, auctionID) end)
ns.On("AUCTION_HOUSE_SHOW_ERROR", function() ns.Safe(A.Drop) end)
ns.On("AUCTION_HOUSE_POST_WARNING", function() ns.Safe(A.OnWarning) end)
-- (The game's multisell gives the count created only as it goes.)
local made = 0
ns.On("AUCTION_MULTISELL_START", function() made = 0 end)
ns.On("AUCTION_MULTISELL_UPDATE", function(_, created, total)
	made = tonumber(created) or made
	ns.Safe(A.OnMultisell, created, total)
end)
ns.On("AUCTION_MULTISELL_FAILURE", function() ns.Safe(A.OnMultisellFailed, made) end)
-- The window closed: a post waiting for the player's confirmation never
-- will be.
ns.On("AUCTION_HOUSE_CLOSED", function()
	for k = #A.sent, 1, -1 do
		if A.sent[k].confirm then table.remove(A.sent, k) end
	end
end)
ns.On("CHAT_MSG_SYSTEM", function(_, text) ns.Safe(A.OnSystemMessage, text) end)
