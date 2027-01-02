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
--     source l (your auctions at the house), m (mail), y (the game's own
--     notice, wherever you are), x (cancelled from the addon's own Auction
--     panel, before 0.15.0).
-- At most 400 of each per character, 30 days.
--   unsold = { ["item:house"] = "over:over", … }
--     when the last auctions of an item that ran out unsold one after the
--     other were over (noteUnsold), for the seller's guard.
--
-- From the same record: a line when an auction sells (A.Say), the gold
-- sold and not collected (A.Waiting), what ended while nobody looked
-- (A.EndedAway).

local _, ns = ...
local A = {}
ns.Auctions = A

A.MAX, A.DAYS = 400, 30
A.HOURS = { [1] = 2, [2] = 8, [3] = 24 }
A.LETTER = 3600 -- the letter of an auction comes within the hour after its end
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

-- (Read only: a record never written is not made by looking at it.)
local function read(c, key)
	return type(c) == "table" and type(c[key]) == "table" and list(c, key) or {}
end

-- The posts of a character, parsed: { id, item, qty, price, at, hours, … , index }.
function A.Posts(c)
	local out = {}
	for i, s in ipairs(read(c, "posts")) do
		local f = A.Fields(s)
		out[#out + 1] = { id = num(f[1]) or 0, item = num(f[2]), qty = num(f[3]) or 0, price = num(f[4]), at = num(f[5]) or 0,
			hours = num(f[6]) or 24, deposit = num(f[7]), advice = num(f[10]), house = f[11], index = i }
	end
	return out
end

function A.Ends(c)
	local out = {}
	for _, s in ipairs(read(c, "ends")) do
		local f = A.Fields(s)
		out[#out + 1] = { id = num(f[1]) or 0, item = num(f[2]), qty = num(f[3]) or 0, outcome = f[4], at = num(f[5]) or 0, source = f[6] }
	end
	return out
end

-- Posts still on sale as far as the record knows, oldest first: no end
-- names them, and a sale has not covered all their units (`left`: those
-- not sold yet).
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
			p.left = p.qty - (p.id ~= 0 and sold[p.id] or 0)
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

-- The posts still on sale now: open in the record (A.Open), their time not
-- run out, and in the house's own list of your auctions when it was read
-- whole after they were made (Capture.lua `owned`), with the units left
-- there (`left`). An auction can be sold, its letter taken, without the
-- record ever knowing which it was.
local JUST_POSTED = 5 -- seconds a new auction takes to be in the list
local function stillUp(c)
	local now, up, some = ns.Now(), {}, {}
	for _, a in ipairs(type(c.auctions) == "table" and c.auctions or {}) do
		if type(a) == "table" and a.s ~= 1 then
			local house = a.h == "neutral" and "n" or "f"
			if tonumber(a.a) then up[a.a] = tonumber(a.n) or 1 end
			if tonumber(a.i) then some[house .. a.i] = true end
		end
	end
	local out = {}
	for _, p in ipairs(A.Open(c)) do
		local house = p.house == "n" and "n" or "f"
		local read = type(c.owned) == "table" and tonumber(c.owned[house]) or nil
		-- (Several posted at once have no id in the record: gone when the
		-- list has none of the item.)
		local listed = read and p.at + JUST_POSTED <= read
		if listed and p.id ~= 0 then p.left = math.min(p.left, up[p.id] or 0) end
		if listed and p.id == 0 and not some[house .. tostring(p.item)] then p.left = 0 end
		if p.at + p.hours * 3600 > now and p.left > 0 then out[#out + 1] = p end
	end
	return out
end

-- Units of each item this character has on sale at the house the player
-- is at, as far as is known (stillUp). { [itemID] = units }.
function A.OnSale()
	local c = ns.Char()
	local out = {}
	if not c then return out end
	local house = here()
	for _, p in ipairs(stillUp(c)) do
		if p.item and (p.house == "n" and "n" or "f") == house then out[p.item] = (out[p.item] or 0) + p.left end
	end
	return out
end

-- What `units` of a post bring, the house's cut taken.
local function net(p, units)
	return math.floor((p.price or 0) * units * (p.house == "n" and 0.85 or 0.95))
end

-- What this character's auctions still on sale should bring (copper, the
-- house's cut taken), at either house, and the gold of those sold and not
-- collected yet. One on sale priced over A.DEAR times the
-- usual price, or of an item with no price known, counts for nothing: how
-- often such a lot sells was never measured (Goal.lua G.LOTS).
A.DEAR = 1.25
function A.Coming()
	local c = ns.Char()
	if not (c and type(c.posts) == "table") then return 0 end
	local sum, told = A.Waiting().gold, {}
	-- (A stack some of which sold, nobody says how much of it: its gold is
	-- counted above, the rest is not sure.)
	for _, e in ipairs(A.Untaken(c, "s")) do told[e.id] = true end
	for _, p in ipairs(stillUp(c)) do
		local low, usual = ns.GetPrice(p.item)
		usual = tonumber(usual) or low
		if usual and p.price and p.price <= usual * A.DEAR and not (p.id ~= 0 and told[p.id]) then
			sum = sum + net(p, p.left)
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
-- an answer is the oldest one's, unless the client knows the auction it
-- names (A.OnCreated).
A.sent = {}

-- The post an error took off that may have been about something else (the
-- game has one event for every error of its window): its auction can still
-- come, for PENDING_WAIT seconds or until the next post.
local doubt

-- What the game last said of a post: { at (this frame), what ("confirm",
-- "multi", "refused"), p (the post it was taken to be about), was, k }. The
-- game says some of it inside its own call, before the hook below has the
-- post: it was about the one recorded right after (A.RecordPost).
local early
local function heard(what, p, k)
	early = { at = ns.Clock(), what = what, p = p, was = p and p[what], k = k }
end

-- The errors that are about one kind of thing only: "post", "buy" (a bid
-- too), "cancel". Every other one (the gold, the server busy) can be about
-- any of them.
local ABOUT = {
	NotEnoughItems = "post", RepairItem = "post", UsedCharges = "post", QuestItem = "post", BoundItem = "post", ConjuredItem = "post",
	LimitedDurationItem = "post", IsBag = "post", EquippedBag = "post", WrappedItem = "post", LootItem = "post", ItemBoundToAccountUntilEquip = "post",
	HigherBid = "buy", BidIncrement = "buy", BidOwn = "buy", MinBid = "buy", DoubleBid = "buy", ItemHasQuote = "buy cancel", FavoritesMaxed = "none",
}

-- Whether an error of the auction house (AUCTION_HOUSE_SHOW_ERROR's code)
-- can be about a post, a purchase or a cancel (`what`, as above); the
-- second value, whether it can be about nothing else.
function A.ErrorFits(code, what)
	local E = Enum and Enum.AuctionHouseError
	if type(E) ~= "table" or code == nil or ns.Secret(code) then return true end
	for name, about in pairs(ABOUT) do
		if E[name] == code then return about:find(what, 1, true) ~= nil, about == what end
	end
	return true
end

-- What the game says of an error's code, in its own words; nil when it does not.
function A.ErrorText(code)
	local U = AuctionHouseUtil
	local ok, why = pcall(function() return U.GetErrorText(code) end)
	return ok and type(why) == "string" and why ~= "" and not ns.Secret(why) and why or nil
end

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
	if doubt == p then doubt = nil end
	local f = p.f
	f[1] = math.floor(tonumber(auctionID) or 0)
	if made then f[3] = math.floor(made) end
	local posts = list(p.c, "posts")
	posts[#posts + 1] = table.concat(f, ":")
	p.c.posts = trim(posts)
	if p.tied and f[1] > 0 then
		local ties = list(p.c, "ties")
		for id, x in pairs(ties) do
			if type(x) ~= "table" or (tonumber(x[2]) or 0) < f[5] - 2 * 86400 then ties[id] = nil end
		end
		ties[f[1]] = { p.tied, f[5] }
	end
	if ns.Play then ns.Play.Count("posts") end
	if ns.Learn then ns.Safe(ns.Learn.OnPost, p.c, f) end
end

-- The units of others at the very price of one of your auctions of goods
-- that stack when it was posted, noted beside the record (nil when the
-- window had not just searched it). At the same price the last one listed
-- sells first (docs/MARKET-DATA.md, measured auction by auction on 36
-- houses): what is there now over these was listed after it, and goes
-- before it.
function A.TiedAtPost(auctionID)
	local c = ns.Char()
	local x = c and type(c.ties) == "table" and c.ties[tonumber(auctionID) or 0]
	return type(x) == "table" and tonumber(x[1]) or nil
end

-- A post the game just accepted (from any window: the hooks below), kept
-- until the game says its auction was created.
function A.RecordPost(location, duration, qty, price, commodity)
	-- What the game said inside this very call: put on the post before by
	-- mistake, taken back from it.
	local e = early
	early = nil
	if e and e.at ~= ns.Clock() then e = nil end
	if e and e.p then
		if e.k then
			table.insert(A.sent, e.k, e.p)
		else
			e.p[e.what] = e.was
		end
	end
	doubt = nil
	local c = ns.Char()
	if not (c and location and tonumber(price) and tonumber(qty)) then return end
	-- A post still waiting for a confirmation the player turned down never
	-- became an auction; one of several the game stopped posting without a
	-- word is over (it posts nothing else meanwhile).
	for k = #A.sent, 1, -1 do
		local p = A.sent[k]
		if p.confirm or (p.multi and ns.Now() - p.at > PENDING_WAIT) then table.remove(A.sent, k) end
	end
	local item = ns.ItemAt(location)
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
	local ahead, lowest, tied
	local G = ns.Guard
	local book, from
	if G and G.BookFor then book, from = G.BookFor(item) end
	if book then
		ahead, lowest = G.Ahead(book, price), book.lowest
		if commodity and from == "live" then tied = G.Tied(book, price) end
	end
	-- The advice it answers: the app's sell list.
	local advice
	for _, l in ipairs((ns.Lists and ns.Lists().posts) or {}) do
		if l.i == item and tonumber(l.k) then advice = l.k end
	end
	local house = ns.CurrentHouse and ns.CurrentHouse() == "neutral" and "n" or "f"
	local p = { c = c, at = ns.Now(), tied = tied, f = { 0, item, math.floor(qty), math.floor(price), ns.Now(), hours, math.floor(tonumber(deposit) or 0),
		ahead or "", lowest or "", advice or "", house } }
	if e and e.what == "refused" then
		if e.doubt then doubt = p end
		return
	end
	if e then p[e.what] = true end
	A.sent[#A.sent + 1] = p
end

-- What the client knows of one of your auctions: its item, and its units
-- when it says them (nil: nothing yet).
local function auctionOf(id)
	local owned = C_AuctionHouse.GetOwnedAuctions and C_AuctionHouse.GetOwnedAuctions()
	for _, a in ipairs(type(owned) == "table" and owned or {}) do
		if a.auctionID == id then return a.itemKey and a.itemKey.itemID, tonumber(a.quantity) end
	end
	if type(C_AuctionHouse.GetAuctionInfoByID) ~= "function" then return nil end
	local ok, a = pcall(C_AuctionHouse.GetAuctionInfoByID, id)
	return ok and type(a) == "table" and type(a.itemKey) == "table" and a.itemKey.itemID or nil
end

-- The game created it: the oldest post waiting goes in the record, with
-- the auction's id. When the client knows the auction, the oldest of its
-- item (its units first): those before it had no answer and never will.
function A.OnCreated(auctionID)
	early = nil
	local id = tonumber(auctionID)
	if not id then return end
	local p = oldest()
	local item, units = auctionOf(id)
	if item then
		p = nil
		for _, x in ipairs(A.sent) do
			if x.f[2] == item and (not p or (p.f[3] ~= units and x.f[3] == units)) then p = x end
		end
		while p and A.sent[1] ~= p do table.remove(A.sent, 1) end
	end
	if not p and doubt and ns.Now() - doubt.at <= PENDING_WAIT and (not item or doubt.f[2] == item) then p = doubt end
	if not p then return end
	-- One of several: the post is kept once, when the last is created.
	if p.multi then
		p.at = ns.Now()
		return
	end
	keep(p, id)
end

-- The game refused it (an error before the auction existed: `code`, which
-- one), or the window closed while it waited for a confirmation that never
-- came.
function A.Drop(code)
	local fits, sure = A.ErrorFits(code, "post")
	if not fits then return end
	local p = oldest()
	heard("refused", p, 1)
	early.doubt = not sure
	if p then
		unsend(p)
		doubt = not sure and p or nil
	end
end

-- The game asks the player to confirm the post just made (its dialog).
function A.OnWarning()
	local p = A.sent[#A.sent]
	heard("confirm", p)
	if p then p.confirm = true end
end

-- The game will not have the post just made (its dialog says why): there
-- is no auction, and nothing to confirm.
function A.OnPostError()
	local p = A.sent[#A.sent]
	heard("refused", p, #A.sent)
	if p then unsend(p) end
end

-- The game posts several auctions of one post, one by one: the post is
-- kept once the last is created (without the game's id, which it gives
-- for each auction); stopped half-way, with the units created.
function A.OnMultisellStart()
	local p = A.sent[#A.sent]
	heard("multi", p)
	if p then p.multi = true end
end

local function several()
	for _, p in ipairs(A.sent) do
		if p.multi then return p end
	end
	return doubt and doubt.multi and ns.Now() - doubt.at <= PENDING_WAIT and doubt or nil
end

function A.OnMultisell(created, total)
	early = nil
	local p = several() or oldest()
	if not p then return end
	p.multi, p.at = true, ns.Now()
	created, total = tonumber(created), tonumber(total)
	if created and total and created >= total then keep(p, 0) end
end

function A.OnMultisellFailed(created)
	early = nil
	local p = several()
	if not p then return end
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

-- The auctions the game told the end of (its notice, the list of your
-- auctions: `outcome`), whose letter was not read yet, oldest first: {
-- { id, item, qty (0: how many was not said), at }, … }. A letter takes
-- its units off; one whose auction has no id in the record, the oldest of
-- its item.
function A.Untaken(c, outcome)
	local list = {}
	local function find(id, item)
		for k, x in ipairs(list) do
			if x.id == id and (id ~= 0 or x.item == item) then return k, x end
		end
	end
	for _, e in ipairs(A.Ends(c)) do
		if e.outcome == outcome then
			local k, x = find(e.id, e.item)
			if e.source == "m" then
				if x and x.qty > e.qty and e.qty > 0 then x.qty = x.qty - e.qty elseif x then table.remove(list, k) end
			elseif x and e.id ~= 0 then
				if e.qty > 0 then x.qty = e.qty end
			else
				list[#list + 1] = { id = e.id, item = e.item, qty = e.qty, at = e.at }
			end
		end
	end
	return list
end

-- The post of an auction: by the game's id, else (several posted at once
-- have none in the record) the last one of the item without an id made
-- before `at`. nil when the record has neither.
local function postOf(c, id, item, at)
	local loose
	for _, p in ipairs(A.Posts(c)) do
		if id ~= 0 and p.id == id then return p end
		if p.id == 0 and p.item == item and p.at <= at + 60 then loose = p end
	end
	return loose
end

-- The same from the list of your auctions as it was last read (Capture.lua),
-- for one posted without the addon: nil when it is not there, or its price
-- is not.
local function listedPost(c, id, item)
	if id == 0 then return nil end
	for _, a in ipairs(type(c.auctions) == "table" and c.auctions or {}) do
		if num(a.a) == id and a.i == item and (num(a.p) or 0) > 0 then
			return { id = id, item = item, price = num(a.p), qty = math.max(1, num(a.n) or 1), house = a.h == "neutral" and "n" or "f" }
		end
	end
	return nil
end

-- The auction a letter is about, among those the game already told of
-- (A.Untaken) no earlier than two hours before the letter came (it comes
-- within the hour): the same unit price when the letter says it, the same
-- units first, the oldest. nil when none fits.
local function toldOf(c, item, qty, outcome, price, at)
	local best, score
	for k, x in ipairs(A.Untaken(c, outcome)) do
		if x.item == item and at <= x.at + 2 * A.LETTER then
			local p = price and postOf(c, x.id, item, x.at)
			if not p or not p.price or math.abs(p.price - price) <= 1 then
				local s = -k
				if qty and qty > 0 and (x.qty == qty or (p and p.qty == qty)) then s = s + 1e6 end
				if not score or s > score then best, score = x, s end
			end
		end
	end
	return best and best.id
end

-- The last auctions of an item that ran out unsold, one after the other
-- (several up at the same time are one), kept apart from the record: 400
-- posts are less than two days of a busy seller's, and the seller's guard
-- counts them over eight (Guard.lua G.Expired). Those over before a sale
-- no longer count.
local function noteUnsold(c, id, item, outcome, at)
	local G = ns.Guard
	if outcome == "s" then
		for _, house in ipairs({ "f", "n" }) do
			local key, after = item .. ":" .. house, {}
			local v = type(c.unsold) == "table" and c.unsold[key]
			for _, over in ipairs(v and A.Fields(v) or {}) do
				if (num(over) or 0) > at then after[#after + 1] = over end
			end
			if v then c.unsold[key] = after[1] and table.concat(after, ":") or nil end
		end
		return
	end
	local p = outcome == "e" and G and postOf(c, id, item, at) or nil
	if not p then return end
	local over = p.at + p.hours * 3600
	if over > at + A.LETTER then return end
	if type(c.unsold) ~= "table" then c.unsold = {} end
	local old = ns.Now() - G.HOLD_DAYS * 86400
	for key, v in pairs(c.unsold) do
		if (num(tostring(v):match("(%d+)$")) or 0) <= old then c.unsold[key] = nil end
	end
	local key = item .. ":" .. (p.house == "n" and "n" or "f")
	local ends = A.Fields(c.unsold[key] or "")
	if p.at < (num(ends[#ends]) or 0) then return end
	ends[#ends + 1] = tostring(over)
	while #ends > G.HOLD_TRIES or ends[1] == "" do table.remove(ends, 1) end
	c.unsold[key] = table.concat(ends, ":")
end

-- How an auction ended. `id` 0: the game did not say which (A.Resolve).
-- `qty` 0: not said (the game's notice; the mail says it). `price`: the
-- unit price, when an invoice tells it.
function A.RecordEnd(id, item, qty, outcome, source, at, price)
	local c = ns.Char()
	item = tonumber(item)
	if not (c and item) then return end
	at = at or ns.Now()
	id = tonumber(id) or 0
	qty = math.floor(tonumber(qty) or 0)
	-- A letter: first the auction the game already told the end of.
	local told = source == "m" and id == 0 and toldOf(c, item, qty, outcome, tonumber(price), at) or nil
	if told then id = told elseif id == 0 then id = A.Resolve(c, item, qty, outcome, at, tonumber(price)) end
	-- One end per auction and kind of news: the same sale seen again in
	-- the list, or the same notice, adds nothing. A stack sells in more
	-- than one go: every sale letter counts (each is read once), and a
	-- notice after the letter of the one before is another sale.
	local again = false
	for _, e in ipairs(A.Ends(c)) do
		if id ~= 0 and e.id == id and e.outcome == outcome then
			if e.source == source and not (source == "m" and outcome == "s") then
				again = true
			elseif e.source == "m" and source == "y" and outcome == "s" then
				again = false
			end
		end
	end
	if again then return end
	local known -- when this end was first heard of
	for _, e in ipairs(id ~= 0 and A.Ends(c) or {}) do
		if e.id == id and e.outcome == outcome then known = math.min(known or e.at, e.at) end
	end
	local ends = list(c, "ends")
	ends[#ends + 1] = table.concat({ id, item, qty, outcome, at, source }, ":")
	c.ends = trim(ends)
	noteUnsold(c, id, item, outcome, at)
	if outcome == "c" and not known and ns.Play then ns.Play.Count("cancels") end
	-- What came of the advice: a stack's sale waits for its letter, which
	-- says how many units went, at the time the sale was heard.
	if ns.Learn and not (outcome == "s" and qty == 0) then ns.Safe(ns.Learn.OnEnd, c, id, item, qty, outcome, known or at) end
end

-- The record put right by the house's list of your auctions: a post noted
-- under the id of an auction of another item (an answer of the game taken
-- for another post's) takes the id of an auction of its own that no post
-- has, at its price and units first; with none, it never was an auction.
-- Only by a whole list, and for the posts of its house.
function A.Mend(mine)
	local c = ns.Char()
	local whole = C_AuctionHouse and C_AuctionHouse.HasFullOwnedAuctionResults
	if not (c and type(c.posts) == "table") or (type(whole) == "function" and not whole()) then return end
	local neutral = here() == "n"
	local rows, wrong = {}, {}
	for _, a in ipairs(mine) do if a.a then rows[a.a] = a end end
	for k, s in ipairs(c.posts) do
		s = tostring(s)
		local id, item = s:match("^(%d+):(%d+):")
		id = tonumber(id)
		local a = (s:sub(-2) == ":n") == neutral and rows[id] or nil
		if a and a.i == tonumber(item) then rows[id] = nil elseif a then wrong[k] = id end
	end
	if not next(wrong) then return end
	local ties, moved, gone = list(c, "ties"), {}, {}
	for _, p in ipairs(A.Posts(c)) do
		if wrong[p.index] then
			local best, score
			for id, a in pairs(rows) do
				if a.i == p.item then
					local s = (a.p == p.price and 2 or 0) + (a.n == p.qty and 1 or 0)
					if not best or s > score or (s == score and id < best) then best, score = id, s end
				end
			end
			if best then
				rows[best] = nil
				moved[best] = ties[p.id]
				c.posts[p.index] = (c.posts[p.index]:gsub("^[^:]*", string.format("%d", best)))
			else
				gone[p.index] = true
			end
		end
	end
	for _, id in pairs(wrong) do ties[id] = nil end
	for id, x in pairs(moved) do ties[id] = x end
	for k = #c.posts, 1, -1 do if gone[k] then table.remove(c.posts, k) end end
end

-- Your auctions as the house listed them: a sale it marks (waiting for the
-- mail) ends the auction; one gone from the list after its time ended
-- expired. `before`: the previous list of this house.
function A.FromOwnedList(before, now_list, seen)
	A.Mend(now_list)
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

-- The item of a name (or a link) the game wrote.
local function itemOf(text)
	if type(text) ~= "string" then return nil end
	local id = tonumber(text:match("|Hitem:(%d+)"))
	if id then return id end
	id = C_Item and C_Item.GetItemInfoInstant and C_Item.GetItemInfoInstant(text)
	return type(id) == "number" and id or nil
end

-- What the game told of one of your auctions, wherever you are: its
-- outcome, the item's name, the auction's id when it says it. A sale is
-- kept to be said (A.Say).
local function told(outcome, name, auctionID)
	local c = ns.Char()
	if not c then return end
	local id, at = math.floor(tonumber(auctionID) or 0), ns.Now()
	local post = id ~= 0 and postOf(c, id, nil, at) or nil
	local item = post and post.item or itemOf(name)
	if item and id == 0 then id = A.Resolve(c, item, nil, outcome, at) end
	post = post or (item and (postOf(c, id, item, at) or listedPost(c, id, item))) or nil
	-- One unit on sale, or one of several posted at once: that unit. Of a
	-- stack the game does not say how many went: the letter will.
	local units = post and (post.qty == 1 or post.id == 0) and 1 or 0
	if item then A.RecordEnd(id, item, outcome == "s" and units or 0, outcome, "y", at) end
	if outcome == "s" then
		local sale = { id = id, name = type(name) == "string" and ns.Plain(name:match("|h%[(.-)%]|h") or name) or nil, sure = post == nil or units > 0 }
		if post and post.price then sale.gold = net(post, sale.sure and 1 or post.qty) end
		A.fresh[#A.fresh + 1] = sale
		ns.Debounce("sold", A.TOGETHER, A.Say)
	end
	if ns.Touch then ns.Touch() end
end

-- The game's notices about your auctions (AUCTION_HOUSE_SHOW_FORMATTED_
-- NOTIFICATION: the kind, the item's name, the auction's id; the plain one
-- has the kind alone, nothing to record). The client writes them in the
-- chat window by itself: CHAT_MSG_SYSTEM never carries them, and once a
-- notice was heard that way is left alone (the same sale twice).
function A.OnNotice(kind, name, auctionID)
	local E = Enum and Enum.AuctionHouseNotification
	if not E or kind == nil or ns.Secret(kind) then return end
	local outcome = (kind == E.AuctionSold and "s") or (kind == E.AuctionExpired and "e") or (kind == E.AuctionRemoved and "c") or nil
	if not outcome then return end
	if name ~= nil and ns.Secret(name) then name = nil end
	if auctionID ~= nil and ns.Secret(auctionID) then auctionID = nil end
	if name == nil and auctionID == nil then return end
	A.noticed = true
	-- (A cancel without the auction's id: its own event has it, below.)
	if outcome == "c" and auctionID == nil then return end
	told(outcome, name, auctionID)
end

-- An auction cancelled, from any window (AUCTION_CANCELED: its id): what
-- it held waits at the mailbox (A.Cancelled) until its letter is read.
function A.OnCanceled(id)
	id = tonumber(id) or 0
	local c = ns.Char()
	if id == 0 or not c then return end
	-- (What it held: your auctions as last listed, Capture.lua.)
	local link
	for _, a in ipairs(type(c.auctions) == "table" and c.auctions or {}) do
		if a.a == id then link = "|Hitem:" .. a.i .. "|h" end
	end
	told("c", link, id)
end

function A.OnSystemMessage(text)
	if A.noticed then return end
	local outcome, name = A.MessageKind(text)
	if outcome and itemOf(name) then told(outcome, name) end
end

-- ------------------------------------------------- sold, not collected

-- (A mailbox read over an hour after a sale, A.LETTER, has shown its
-- letter.)
local function mailRead(c)
	return type(c.seen) == "table" and tonumber(c.seen.mail) or 0
end

-- This character's auctions known sold and not collected: { n = how many,
-- gold = copper after the cut, upTo = at most }. The letters waiting at
-- the mailbox when it was last read (Capture.lua `mailSales`), and the
-- sales the game told of since. Of a stack that sold nobody knows how much
-- of, `gold` counts one unit and `upTo` all of it. One posted without the
-- addon has its price in the list of your auctions (Capture.lua); of one
-- with no price anywhere, `unpriced` counts it and no gold does. `c`: another
-- character of the account, as it was last seen. A letter older than A.DAYS
-- is gone: the game keeps them no longer.
function A.Waiting(c)
	c = c or ns.Char()
	local out = { n = 0, gold = 0, upTo = 0, unpriced = 0 }
	if not c then return out end
	local oldest = ns.Now() - A.DAYS * 86400
	local letters = type(c.mailSales) == "table" and mailRead(c) > oldest and c.mailSales or {}
	out.n, out.gold = tonumber(letters.n) or 0, tonumber(letters.gold) or 0
	out.upTo = out.gold
	if type(c.ends) ~= "table" then return out end
	local read = mailRead(c)
	for _, e in ipairs(A.Untaken(c, "s")) do
		if e.at + A.LETTER > read and e.at > oldest then
			local p = postOf(c, e.id, e.item, e.at)
			if not (p and p.price) then p = listedPost(c, e.id, e.item) or p end
			out.n = out.n + 1
			if p and p.price then
				local units = e.qty > 0 and e.qty or 1
				out.gold = out.gold + net(p, units)
				out.upTo = out.upTo + net(p, e.qty > 0 and e.qty or p.qty)
			else
				out.unpriced = out.unpriced + 1
			end
		end
	end
	return out
end

-- How many auctions this character cancelled since the mailbox was last
-- read: what they held waits there, to be posted again.
function A.Cancelled()
	local c, n = ns.Char(), 0
	if not (c and type(c.ends) == "table") then return 0 end
	local read = mailRead(c)
	for _, e in ipairs(A.Untaken(c, "c")) do
		if e.at > read then n = n + 1 end
	end
	return n
end

-- This character's auctions whose time is over and whose end nobody told
-- (sold or expired, the mailbox says): { n, upTo = copper after the cut if
-- everything sold }. Nothing past a mailbox read since. `c`: another
-- character of the account, as it was last seen.
function A.EndedAway(c)
	c = c or ns.Char()
	local out = { n = 0, upTo = 0 }
	if not (c and type(c.posts) == "table") then return out end
	local now, read = ns.Now(), mailRead(c)
	-- Units each auction is known to have sold, and the ends of auctions
	-- the record has no id for, by item: they are the ones posted several
	-- at once.
	local ids, sold, loose, sale = {}, {}, {}, {}
	for _, p in ipairs(A.Posts(c)) do ids[p.id] = true end
	for _, e in ipairs(A.Ends(c)) do
		if e.id ~= 0 and ids[e.id] then
			if e.outcome == "s" then sold[e.id] = (sold[e.id] or 0) + e.qty end
		elseif e.source ~= "m" or e.id == 0 then
			loose[e.item] = (loose[e.item] or 0) + math.max(1, e.qty)
		end
	end
	for _, e in ipairs(A.Untaken(c, "s")) do sale[e.id] = true end
	for _, p in ipairs(A.Open(c)) do
		local ends = p.at + p.hours * 3600
		local known = p.id ~= 0 and sale[p.id]
		if p.id == 0 and (loose[p.item] or 0) >= p.qty then
			loose[p.item], known = loose[p.item] - p.qty, true
		end
		if not known and ends <= now and ends + A.LETTER > read and ends > now - A.DAYS * 86400 then
			out.n = out.n + 1
			out.upTo = out.upTo + net(p, math.max(0, p.qty - (p.id ~= 0 and sold[p.id] or 0)))
		end
	end
	return out
end

-- What waits on the account's other characters, as the addon last saw each
-- of them, the most gold first: { { name, sold, gold, soldUpTo, ended, upTo,
-- ready = { spells whose cooldown is over } }, … }. Nothing older than
-- A.DAYS, so a character deleted since is said no more.
function A.Others()
	local out, me, now = {}, ns.Char(), ns.Now()
	for _, c in pairs(ns.db and type(ns.db.characters) == "table" and ns.db.characters or {}) do
		if c ~= me and type(c) == "table" and type(c.name) == "string" and c.name ~= "" then
			local x = { name = c.name, ready = {} }
			local w, e = A.Waiting(c), A.EndedAway(c)
			x.sold, x.gold, x.soldUpTo, x.ended, x.upTo = w.n, w.gold, w.upTo, e.n, e.upTo
			for spell, at in pairs(type(c.cooldowns) == "table" and c.cooldowns or {}) do
				at = tonumber(at)
				if tonumber(spell) and at and at <= now and at > now - A.DAYS * 86400 then x.ready[#x.ready + 1] = tonumber(spell) end
			end
			table.sort(x.ready)
			if x.sold + x.ended + #x.ready > 0 then out[#out + 1] = x end
		end
	end
	table.sort(out, function(a, b)
		local ga, gb = a.soldUpTo + a.upTo, b.soldUpTo + b.upTo
		if ga ~= gb then return ga > gb end
		return a.name < b.name
	end)
	return out
end

-- ------------------------------------------------------ «it sold»

-- The sales heard and not said yet: { id, name, gold (copper after the
-- cut, nil: its price is not in the record), sure (false: a stack, up to
-- all of it) }. Those that arrive together make one line, after the fight
-- if there is one.
A.fresh = {}
A.TOGETHER = 2 -- seconds

-- «Venduto: Spadone arcanite, 42g 75s · in tutto 120g alla cassetta (3
-- vendite)»: the item, its gold after the cut, all that waits.
function A.SaleText(sales, waiting)
	local gold, sure, seen, n = 0, true, {}, 0
	local priced = true
	for _, s in ipairs(sales) do
		if s.id == 0 or not seen[s.id] then
			seen[s.id], n = true, n + 1
			gold, sure, priced = gold + (s.gold or 0), sure and s.sure, priced and s.gold ~= nil
		end
	end
	local worth = gold > 0 and (sure and ns.Coins(gold) or string.format(ns.T("fino a %s", "up to %s"), ns.Coins(gold))) or nil
	if worth and not priced then worth = string.format(ns.T("almeno %s", "at least %s"), ns.Coins(gold)) end
	local text
	if n == 1 then
		local name = sales[1].name or ns.T("un oggetto", "an item")
		text = worth and string.format(ns.T("Venduto: %s, %s", "Sold: %s, %s"), name, worth) or string.format(ns.T("Venduto: %s", "Sold: %s"), name)
	else
		text = worth and string.format(ns.T("Vendute %d aste: %s", "%d auctions sold: %s"), n, worth) or string.format(ns.T("Vendute %d aste", "%d auctions sold"), n)
	end
	if waiting and waiting.n > n and waiting.upTo > 0 then
		local all = ns.Coins(waiting.upTo)
		if waiting.upTo > waiting.gold then all = string.format(ns.T("fino a %s", "up to %s"), all) end
		text = text .. string.format(ns.T(" · in tutto %s alla cassetta (%d vendite)", " · %s in all at the mailbox (%d sales)"), all, waiting.n)
	else
		text = text .. ns.T(" · in arrivo alla cassetta", " · on its way to the mailbox")
	end
	return text
end

-- Whether a sale is said (the options page's «Avviso quando vendi»).
function A.SaysSales()
	return not (ns.db and ns.db.settings and ns.db.settings.saleLine == false)
end

function A.Say()
	if #A.fresh == 0 or ns.InCombat() then return end
	local sales = A.fresh
	A.fresh = {}
	if A.SaysSales() then ns.Notify("sold", A.SaleText(sales, A.Waiting()), { key = "sale", action = "sell", urgent = true }) end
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
		ns.HookGame(C_AuctionHouse, "PostCommodity", function(location, duration, qty, unit)
			ns.Safe(A.RecordPost, location, duration, qty, unit, true)
		end)
	end
	if type(C_AuctionHouse.PostItem) == "function" then
		ns.HookGame(C_AuctionHouse, "PostItem", function(location, duration, qty, bid, buyout)
			ns.Safe(A.RecordPost, location, duration, qty, buyout or bid, false)
		end)
	end
end

ns.On("AUCTION_HOUSE_AUCTION_CREATED", function(_, auctionID) ns.Safe(A.OnCreated, auctionID) end)
ns.On("AUCTION_HOUSE_SHOW_ERROR", function(_, code) ns.Safe(A.Drop, code) end)
ns.On("AUCTION_HOUSE_POST_WARNING", function() ns.Safe(A.OnWarning) end)
ns.On("AUCTION_HOUSE_POST_ERROR", function() ns.Safe(A.OnPostError) end)
ns.On("AUCTION_CANCELED", function(_, id) ns.Safe(A.OnCanceled, id) end)
-- (The game's multisell gives the count created only as it goes.)
local made = 0
ns.On("AUCTION_MULTISELL_START", function()
	made = 0
	ns.Safe(A.OnMultisellStart)
end)
ns.On("AUCTION_MULTISELL_UPDATE", function(_, created, total)
	made = tonumber(created) or made
	ns.Safe(A.OnMultisell, created, total)
end)
ns.On("AUCTION_MULTISELL_FAILURE", function() ns.Safe(A.OnMultisellFailed, made) end)
-- The window closed: a post waiting for the player's confirmation never
-- will be.
ns.On("AUCTION_HOUSE_CLOSED", function()
	early = nil
	for k = #A.sent, 1, -1 do
		if A.sent[k].confirm then table.remove(A.sent, k) end
	end
end)
ns.On("AUCTION_HOUSE_SHOW_FORMATTED_NOTIFICATION", function(_, kind, name, auctionID) ns.Safe(A.OnNotice, kind, name, auctionID) end)
ns.On("AUCTION_HOUSE_SHOW_NOTIFICATION", function(_, kind) ns.Safe(A.OnNotice, kind) end)
ns.On("CHAT_MSG_SYSTEM", function(_, text) ns.Safe(A.OnSystemMessage, text) end)
ns.On("PLAYER_REGEN_ENABLED", function() ns.Safe(A.Say) end)
