-- The shopping list: everything to buy for what the player is making, in one
-- panel beside the auction house, with its total and one button.
--
-- On it, in order and each within the gold that is left above the reserve
-- (Sets.lua S.Budget): what is followed (Follow.lua: a profession's next
-- stretches, or recipes), the recipes remembered from the profession window
-- (NativeCraft.lua), the crafts of the day's plan, then what the player
-- asked by hand (crates, writs). One line an item, whatever it is for.
-- Bargains are not: they stay on the strip over the game's search.
--
-- The prices are read first, a search a line (searches need no click). Then
-- the player reads the list, leaves out what he does not want, and presses
-- the button. The game takes one purchase a press: each press buys the next
-- line whole, on the same button. A commodity's purchase has two steps, the
-- server's final price and the confirmation: the second follows by itself
-- when that price is the one on the list (B.SLACK more at most), and waits
-- for another press when it is not. Never over the line's most to pay, never
-- under the reserve. A price that went up is in red, with how much; one that
-- went up while the player presses stops the button for a moment (B.HOLD).
--
-- Bought, the same button is the next step: the mailbox, the merchant, the
-- profession. What was bought for is followed from the first press
-- (Follow.lua F.Take), so the bar on screen goes on from there.

local _, ns = ...
local B = { visit = {} }
ns.Basket = B

local function T(it, en) return ns.T(it, en) end
local function num(v) return tonumber(v) or 0 end

B.SLACK = 0.02  -- how much over the list's price is still the list's price
B.ANSWER = 8    -- seconds a search may take
B.WAIT = 15     -- seconds a purchase may take
B.QUOTE = 30    -- seconds the server holds a final price, when it does not say
B.ROUNDS = 3    -- times the list is worked out again as its prices come
B.ROWS = 20     -- lines shown; the rest is counted
B.TRIES = 2     -- searches of a line that gets no answer
B.RISE = 0.1    -- a price this much over the one counted on is said
B.HOLD = 0.7    -- seconds the button waits when what it does has changed
B.VAIN = 1800   -- seconds what was not to be had is not asked for again

-- `B.st`, the list on screen: { lines = { { i, name, need, max, uses (what
-- for), of (those recipes), e (the source's line), off (left out), rows, n
-- (units to buy), cost, auctions (goods bought an auction at a time), was (the
-- price a unit counted on before the search), quote ({ n, cost }: what the
-- player read at the first press), up (dearer since), done, got, paid, skip } },
-- by = { [item] = line }, what (what it is for), recipes (those it buys for),
-- merchant, notes, phase ("check", "ready", "buying", "done"), hold (the
-- button waits until then), after (the step that follows: B.After), only (a
-- recipe asked alone) }.
-- `B.pending`: the purchase under way, { l, i, n, cost, auctionID, at, total,
-- awaiting, expires, confirmed }.

-- Whether it opens by itself: until the player closes it with its × before
-- buying; the strip's chip opens it again, from then on by itself.
function B.On()
	local s = ns.db and ns.db.settings
	return not (s and s.basket == false)
end

function B.Shown()
	local f = B.frame
	return B.st ~= nil and f ~= nil and f:IsShown() and true or false
end

-- Its prices are being read: a full scan waits (Scan.lua).
function B.Searching() return B.Shown() and B.st.phase == "check" end

-- ---------------------------------------------------------------- the list

-- The recipes to buy for, each once: followed, remembered, the plan's.
local function recipes(only)
	local recs, seen = {}, {}
	-- (`own`: chosen by the player, whatever it brings.)
	local function add(r, from, own)
		if type(r) ~= "table" or r.follow then return end
		if type(r.recipes) == "table" then
			for _, x in ipairs(r.recipes) do add(x, from, own) end
			return
		end
		local spell = tonumber(r.spell)
		if spell and not seen[spell] and num(r.crafts) > 0 then
			seen[spell] = true
			recs[#recs + 1] = { spell = spell, crafts = r.crafts, from = r.from or from, opts = r.opts, own = own }
		end
	end
	if only then
		add(only, nil, true)
		return recs
	end
	local F, K, Q = ns.Follow, ns.NativeCraft, ns.Queue
	add(F and F.Rec and F.Rec(), nil, true)
	add(K and K.Remembered and K.Remembered(), nil, true)
	if ns.AppData() and Q and Q.HouseMatches and Q.HouseMatches() then
		local lists = ns.Lists()
		local who = type(lists.plan) == "table" and lists.plan.who
		local guid = UnitGUID and UnitGUID("player")
		if not (type(who) == "string" and who ~= "" and guid and who ~= guid) then
			for _, k in ipairs(type(lists.crafts) == "table" and lists.crafts or {}) do
				local spell = type(k) == "table" and tonumber(k.spell)
				if spell and not seen[spell] then add({ spell = spell, crafts = ns.Session.CraftLeft(spell, k.n) }, "plan") end
			end
		end
	end
	return recs
end

-- The plan's crafts that lose gold at the prices just read: not bought for.
local function paying(recs, dropped)
	local C, W = ns.CraftQueue, ns.Caution
	if not (C and C.Value and W and W.Loss) then return recs end
	local out = {}
	for _, r in ipairs(recs) do
		local v = r.from == "plan" and not r.own and C.Value(r.spell, nil, math.max(1, math.floor(num(r.crafts)))) or nil
		if v and W.Loss(v) then dropped[#dropped + 1] = ns.Plain(v.name or "") else out[#out + 1] = r end
	end
	return out
end

local function put(st, e, use)
	local id, need, max = tonumber(e.i), math.floor(num(e.need)), num(e.max)
	if not id or need <= 0 or max <= 0 then return end
	local l = st.by[id]
	if l then
		l.need, l.max = l.need + need, math.min(l.max, max)
		if not l.e.cv then l.e = e end
	else
		l = { i = id, name = ns.Plain(tostring(e.name or ("#" .. id))), need = need, max = max, e = e, uses = {} }
		st.by[id], st.lines[#st.lines + 1] = l, l
	end
	if use then l.uses[#l.uses + 1] = use end
end

local function atMerchant(st, e)
	local id = tonumber(e.i)
	if not id or num(e.need) <= 0 then return end
	local m = st.sold[id]
	if m then m.n = m.n + e.need return end
	m = { i = id, n = e.need, name = ns.Plain(tostring(e.name or "")) }
	st.sold[id], st.merchant[#st.merchant + 1] = m, m
end

-- The list as it stands. `only`: one recipe's (or several') materials;
-- `priced`: its prices were read, so what loses gold is known.
function B.Build(only, priced)
	local S, F, Q = ns.Sets, ns.Follow, ns.Queue
	local st = { lines = {}, by = {}, merchant = {}, sold = {}, what = {}, notes = {}, recipes = {}, was = {}, only = only, phase = "check", round = 0 }
	if not (S and S.ForRecipes and Q) then return st end
	local left, reserve = S.Budget()
	local taken = {}
	-- The profession followed to 300 (with recipes before it, once nothing
	-- of theirs is left to buy).
	local path = not only and F and F.PathSet and F.PathSet(F.Rec() == nil) or nil
	if path then
		local now = F.PathState()
		local use = string.format(T("%s fino a %d", "%s to %d"), now.label, now.reach or now.to or now.target)
		for _, e in ipairs(path.lines) do put(st, e, use) end
		for _, e in ipairs(path.merchant) do atMerchant(st, e) end
		if #st.lines > 0 then st.what[1] = use end
		if path.note then st.notes[#st.notes + 1] = path.note end
		left = left - path.cost
		for _, e in ipairs(path.merchant) do left = left - num(e.need) * num(e.max) end
		left = math.max(0, left)
		for i, n in pairs(now.need) do taken[i] = math.min(num(n), C_Item and C_Item.GetItemCount and num(C_Item.GetItemCount(i, true)) or 0) end
	end
	-- The recipes.
	local recs, dropped = recipes(only), {}
	if priced and not only then recs = paying(recs, dropped) end
	local set = #recs > 0 and S.ForRecipes(recs, { left = left, taken = taken }) or nil
	if set then
		for _, e in ipairs(set.lines) do
			put(st, e)
			local l = st.by[e.i]
			for _, u in ipairs(l and e.uses or {}) do
				l.uses[#l.uses + 1] = u.batch.name
				l.of = l.of or {}
				l.of[u.batch.spell] = true
			end
		end
		for _, e in ipairs(set.merchant) do atMerchant(st, e) end
		local later
		for _, b in ipairs(set.batches) do
			if b.fit > 0 and b.cost > 0 then
				st.what[#st.what + 1] = string.format("%d × %s", b.fit, b.name)
				for _, r in ipairs(recs) do
					if r.spell == b.spell then st.recipes[#st.recipes + 1] = { spell = r.spell, name = b.name, crafts = r.own and r.crafts or b.fit, from = r.from, opts = r.opts } end
				end
			end
			if b.limit == "gold" and b.fit < b.left then later = true end
		end
		if later then st.notes[#st.notes + 1] = string.format(T("Il resto al prossimo giro: %s restano da parte.", "The rest next time: %s stay set aside."), ns.Coins(reserve)) end
		if only and #set.lines == 0 and set.why[1] then st.notes[#st.notes + 1] = set.why[1] end
		left = math.max(0, left - set.cost)
	end
	if dropped[1] then st.notes[#st.notes + 1] = string.format(T("Lasciato fuori, oggi non conviene: %s.", "Left out, it does not pay today: %s."), table.concat(dropped, ", ")) end
	-- (Of what the player chose, a craft that loses at these prices is said.)
	if priced and ns.Caution and ns.Caution.LossText then
		local own = {}
		for _, r in ipairs(recs) do if r.own then own[#own + 1] = r end end
		st.loss = #own > 0 and ns.Caution.LossText({ recipes = own }) or nil
	end
	-- What was asked by hand. (The next step of a profession nobody asked to
	-- raise is not here: it stays on the strip.)
	if not only then
		for _, e in ipairs((Q.BuyList())) do
			if e.kind == "favor" or e.kind == "shop" and not e.set and not e.level then
				local n = math.min(num(e.need), math.floor(left / math.max(1, num(e.max))))
				if n > 0 then
					left = left - n * e.max
					put(st, setmetatable({ need = n }, { __index = e }), e.kind == "favor" and e.why or nil)
				end
			end
		end
	end
	return st
end

-- What a unit was counted to cost before the search: as Today counts it, on
-- the newest prices known.
local function known(id, need)
	local b = ns.Guard and ns.Guard.Newest and ns.Guard.Newest(id)
	local left, sum = need, 0
	for _, x in ipairs(b and b.levels or {}) do
		local n = math.min(left, num(x[2]))
		sum, left = sum + n * num(x[1]), left - n
		if left <= 0 then break end
	end
	if left < need then return sum / (need - left) end
	return ns.GetPrice and num((ns.GetPrice(id))) or 0
end
local function counted(st)
	for _, l in ipairs(st.lines) do
		if not st.was[l.i] then st.was[l.i] = known(l.i, l.need) end
		l.was = st.was[l.i]
	end
end

-- Another reading of the same list: what was read of its prices, and what
-- the player left out, stays.
local function carryOver(new, old)
	new.was = old.was
	counted(new)
	for _, l in ipairs(new.lines) do
		local was = old.by[l.i]
		if was then l.off, l.rows, l.commodity, l.mute, l.tries, l.moved, l.skip = was.off, was.rows, was.commodity, was.mute, was.tries, was.moved, was.skip end
	end
	new.round = old.round
	return new
end

-- What of a line is bought at the prices read: units, cost, and for goods
-- sold an auction at a time, which ones.
function B.Price(l)
	l.n, l.cost, l.auctions = 0, 0, nil
	if not l.rows then return l end
	local rows = {}
	for _, r in ipairs(l.rows) do if not r.own and num(r.unit) > 0 and num(r.qty) > 0 then rows[#rows + 1] = r end end
	table.sort(rows, function(a, b) return a.unit < b.unit end)
	if not l.commodity then l.auctions = {} end
	for _, r in ipairs(rows) do
		if r.unit > l.max or l.n >= l.need then break end
		if l.commodity then
			local n = math.min(r.qty, l.need - l.n)
			l.n, l.cost = l.n + n, l.cost + n * r.unit
		else
			-- (A row of `each`: so many auctions of one copy.)
			local n = r.each and 1 or r.qty
			if r.auctionID and num(r.buyout) > 0 and l.n + n <= l.need then
				l.auctions[#l.auctions + 1] = { id = r.auctionID, n = n, cost = r.buyout }
				l.n, l.cost = l.n + n, l.cost + r.buyout
			end
		end
	end
	return l
end

local function toBuy(l) return not (l.off or l.done or l.skip) and num(l.n) > 0 end

-- What is left to buy: lines, their cost.
function B.Left(st)
	local n, cost = 0, 0
	for _, l in ipairs((st or B.st).lines) do if toBuy(l) then n, cost = n + 1, cost + l.cost end end
	return n, cost
end

local function nextLine(st)
	for _, l in ipairs(st.lines) do if toBuy(l) then return l end end
	return nil
end

-- How much dearer a line is now than the player counts on: than the price
-- he read at the first press; before it, than the one Today counted. A
-- share (0: not dearer), and that price a unit.
function B.Rise(l)
	local p, q = B.pending, l.quote
	if l.done then return 0 end
	local now = p and p.l == l and p.total and p.total / p.n or num(l.n) > 0 and l.cost / l.n or 0
	local was = q and q.n > 0 and q.cost / q.n or num(l.was)
	if was <= 0 or now <= was * (1 + (q and B.SLACK or B.RISE)) then return 0 end
	return now / was - 1, was
end

-- The lines gone up, and what it costs in all: before the first press,
-- those that weigh on the total (a twentieth of it, all together).
local function risen(st)
	local lines, more, all = {}, 0, 0
	for _, l in ipairs(st.lines) do
		if toBuy(l) then all = all + l.cost end
	end
	for _, l in ipairs(st.lines) do
		local r, was = B.Rise(l)
		if r > 0 and toBuy(l) then
			local extra = l.cost - was * l.n
			if extra >= all / 50 then lines[#lines + 1], more = l, more + extra end
		end
	end
	if more < (all - more) / 20 then return {}, 0 end
	return lines, math.floor(more + 0.5)
end

-- The button waits a moment: what it does is no longer what the player was
-- pressing.
local function hold(st)
	st.hold = ns.Clock() + B.HOLD
	if C_Timer and C_Timer.After then C_Timer.After(B.HOLD + 0.05, function() if B.st == st then ns.Safe(B.Draw) end end) end
end
local function holding(st) return st.hold ~= nil and ns.Clock() < st.hold end

-- An item the list looked for and could not have (nobody sells it, too dear,
-- left out by the player), for a while.
B.gone = {}
function B.Tried(item)
	local at = B.gone[item]
	return at ~= nil and ns.Now() - at < B.VAIN
end

-- --------------------------------------------------------------- the prices

local function ready()
	local f = C_AuctionHouse and C_AuctionHouse.IsThrottledMessageSystemReady
	return not (type(f) == "function" and not f())
end

-- Another search of ours under way: this one waits.
local function held()
	return (ns.Queue and ns.Queue.Searching and ns.Queue.Searching()) or (ns.Spots and ns.Spots.run ~= nil) or (ns.Vendor and ns.Vendor.pending ~= nil) or false
end

local function wake()
	if B.ticker or not (C_Timer and C_Timer.NewTicker) then return end
	B.ticker = C_Timer.NewTicker(0.5, function() ns.Safe(B.Tick) end)
end
local function sleep()
	if B.ticker and B.ticker.Cancel then B.ticker:Cancel() end
	B.ticker = nil
end

-- Every price is read: the list is worked out again on them (only whole
-- crafts, at what is on sale), and what that adds is searched too.
local function priced(st)
	if not st.started and st.round < B.ROUNDS then
		st.round = st.round + 1
		local new = carryOver(B.Build(st.only, true), st)
		B.st = new
		for _, l in ipairs(new.lines) do B.Price(l) end
		for _, l in ipairs(new.lines) do if not l.rows and not l.off then return B.Search() end end
		st = new
	end
	st.phase = "ready"
	sleep()
	if ns.Queue and ns.Queue.Idle then ns.Queue.Idle() end
	-- (Nothing to be had of it now: on with the next step.)
	if not nextLine(st) then
		local off
		for _, l in ipairs(st.lines) do off = off or l.off end
		if not off or st.started then return B.Finish() end
	end
	B.Draw()
end

-- The next price not read yet.
function B.Search()
	local st = B.st
	if not (st and st.phase == "check") or st.asked then return end
	local l
	for _, x in ipairs(st.lines) do if not x.rows and not x.off and not x.done then l = x break end end
	if not l then return priced(st) end
	wake()
	B.Draw()
	if held() or not ready() then return end
	st.asked = { l = l, at = ns.Clock() }
	local key = C_AuctionHouse.MakeItemKey and C_AuctionHouse.MakeItemKey(l.i) or { itemID = l.i }
	local order = Enum and Enum.AuctionHouseSortOrder
	C_AuctionHouse.SendSearchQuery(key, order and { { sortOrder = order.Price, reverseSort = false }, } or {}, true)
end

function B.OnResults(itemID, rows, commodity, whole)
	local st = B.st
	local l = st and st.by[itemID]
	if not l or l.done or st.phase == "done" or (B.pending and B.pending.l == l) then return end
	local asked = st.asked and st.asked.l == l
	if asked then st.asked = nil end
	-- (Empty because the client had not loaded the item yet: once more.)
	if #rows == 0 and whole == false and num(l.tries) < B.TRIES then
		l.tries = num(l.tries) + 1
	else
		l.rows, l.commodity, l.mute = rows, commodity, nil
		B.Price(l)
	end
	if st.phase == "check" then B.Search() else B.Draw() end
end

-- Twice a second while something is waited for.
function B.Tick()
	local st, p, now = B.st, B.pending, ns.Clock()
	if not st and not p then return sleep() end
	if p then
		if p.awaiting and now >= num(p.expires) then
			B.Cancel()
			B.Again(p.l)
		elseif p.go and ready() then
			B.Confirm()
		elseif not p.awaiting and now - num(p.sent or p.at) >= B.WAIT then
			-- No answer: what was asked may still go through, so it is never
			-- asked again by itself.
			if p.confirmed or p.auctionID then
				p.l.skip = true
				if st then st.note = string.format(T("%s: il server non ha risposto. Guarda la posta prima di ricomprarlo.", "%s: the server did not answer. Check your mail before buying it again."), p.l.name) end
				B.pending = nil
			else
				B.Cancel()
				B.Again(p.l)
			end
			B.Draw()
		end
		return
	end
	local a = st.asked
	if a and now - a.at >= B.ANSWER then
		st.asked = nil
		a.l.tries = num(a.l.tries) + 1
		if a.l.tries >= B.TRIES then
			a.l.rows, a.l.mute = {}, true
			B.Price(a.l)
		end
	end
	if st.phase == "check" then B.Search() end
end

-- A line's price is no longer the one read: searched again. Twice moved
-- under the player's hand, it is left.
function B.Again(l)
	local st = B.st
	if not (st and l) then return end
	l.moved = num(l.moved) + 1
	if l.moved > 2 then l.skip = true end
	l.rows, l.tries = nil, nil
	if l.skip then
		B.Price(l)
		if not nextLine(st) then return B.Finish() end
		return B.Draw()
	end
	st.phase = "check"
	B.Search()
end

-- ------------------------------------------------------------ the purchases

-- Gives up the price the server holds: nothing is bought.
function B.Cancel()
	local p = B.pending
	B.pending = nil
	if p and not p.auctionID and not p.confirmed and C_AuctionHouse.CancelCommoditiesPurchase then C_AuctionHouse.CancelCommoditiesPurchase() end
end

-- The client refused a confirmation without a press: from now on, with this
-- build of the game, each waits for one.
local function byHand()
	local s = ns.db and ns.db.settings
	return s ~= nil and s.confirmByHand ~= nil and s.confirmByHand == ns.ClientBuild()
end

-- The first press: the prices the player read are those he agreed to, and
-- what he buys for is followed from here on (not what he left a material
-- of out).
local function begin(st)
	st.started = true
	for _, l in ipairs(st.lines) do if toBuy(l) then l.quote = { n = l.n, cost = l.cost } end end
	local out, take = {}, {}
	for _, l in ipairs(st.lines) do if l.off then for spell in pairs(l.of or {}) do out[spell] = true end end end
	for _, r in ipairs(st.recipes) do if not out[r.spell] then take[#take + 1] = r end end
	return take
end

-- Bought: the step that follows, done from the list's own button.
local function onward(st)
	local a = st.after
	B.Close()
	return ns.Session.Take(a) and "next" or "closed"
end

-- The button, pressed: the next line bought, or the final price confirmed.
-- Returns what it did.
function B.Press()
	local st = B.st
	if not st then return nil end
	if holding(st) then return "hold" end
	local p = B.pending
	if p then
		if p.awaiting then
			B.Confirm(true)
			return "confirm"
		end
		return "busy"
	end
	if st.phase == "check" then return "busy" end
	if st.phase == "done" then return onward(st) end
	local l = nextLine(st)
	if not l then
		B.Close()
		return "closed"
	end
	if ns.Vendor and ns.Vendor.pending then return "busy" end
	local spendable, reserve = ns.Sets.Budget()
	local one = l.auctions and l.auctions[1]
	local cost = one and one.cost or l.cost
	if cost > spendable then
		B.Finish(string.format(T("Mi fermo qui: %s restano da parte.", "Stopping here: %s stay set aside."), ns.Coins(math.min(reserve, GetMoney()))))
		return "reserve"
	end
	local take = not st.started and begin(st) or nil
	st.phase, st.note = "buying", nil
	-- (Gone up since, and bought all the same: that is the price now.)
	if l.up then l.up, l.quote = nil, { n = l.n, cost = l.cost } end
	p = { l = l, i = l.i, n = one and one.n or l.n, cost = cost, auctionID = one and one.id or nil, at = ns.Clock() }
	B.pending = p
	ns.Trail.Add(string.format("buys %d of item %d from the list", p.n, p.i))
	wake()
	if one then
		C_AuctionHouse.PlaceBid(one.id, one.cost)
	else
		C_AuctionHouse.StartCommoditiesPurchase(p.i, p.n)
	end
	if take and take[1] and ns.Follow and ns.Follow.Take then ns.Safe(ns.Follow.Take, take) end
	B.Draw()
	return "buy"
end

-- The server's final price.
function B.OnQuote(total)
	local p = B.pending
	if not p or p.auctionID or p.confirmed or p.awaiting then return end
	if type(total) ~= "number" or total <= 0 or total > p.l.max * p.n then
		B.Cancel()
		return B.Again(p.l)
	end
	p.total = total
	local up = total > math.ceil(p.cost * (1 + B.SLACK))
	if up or byHand() then
		if up then hold(B.st) end
		local left = C_AuctionHouse.GetQuoteDurationRemaining and tonumber((C_AuctionHouse.GetQuoteDurationRemaining()))
		p.awaiting, p.expires = true, ns.Clock() + (left and left > 0 and left or B.QUOTE)
		return B.Draw()
	end
	p.go = true
	if ready() then B.Confirm() end
end

-- `press`: from the player's own press.
function B.Confirm(press)
	local p = B.pending
	if not (p and p.total) or p.confirmed then return end
	p.go, p.awaiting = nil, nil
	if p.total > ns.Sets.Budget() then
		B.Cancel()
		return B.Finish(T("Mi fermo qui: il resto è la tua riserva.", "Stopping here: the rest is your reserve."))
	end
	p.confirmed, p.sent, p.press = true, ns.Clock(), press or nil
	C_AuctionHouse.ConfirmCommoditiesPurchase(p.i, p.n)
	B.Draw()
end

-- The game refused an action of the addon (Core.lua ns.Blocked): when it is
-- the confirmation that followed by itself, the price is still there for a
-- press. True when it was.
function B.OnBlocked(fn)
	local p = B.pending
	if not (p and p.confirmed and not p.press and not p.auctionID) then return false end
	if not tostring(fn):find("Confirm") and not tostring(fn):find("UNKNOWN") then return false end
	ns.db.settings.confirmByHand = ns.ClientBuild()
	p.confirmed, p.sent, p.awaiting, p.expires = nil, nil, true, ns.Clock() + B.QUOTE
	B.Draw()
	return true
end

function B.OnBought(ok, auctionID)
	local p, st = B.pending, B.st
	if not p or ok and auctionID ~= p.auctionID then return end
	B.pending = nil
	local l = p.l
	if not ok then
		if st then st.note = string.format(T("%s: qualcuno è stato più veloce.", "%s: someone was faster."), l.name) end
		return B.Again(l)
	end
	l.got, l.paid = num(l.got) + p.n, num(l.paid) + (p.total or p.cost)
	if l.auctions then
		table.remove(l.auctions, 1)
		l.n, l.cost = l.n - p.n, l.cost - p.cost
		if l.quote then l.quote = { n = l.quote.n - p.n, cost = l.quote.cost - p.cost } end
	end
	if not (l.auctions and l.auctions[1]) then l.done = true end
	if not st then return end
	if nextLine(st) then B.Draw() else B.Finish() end
end

-- Another window asked the price of something else: the server holds one at
-- a time, and the next answer is not ours.
function B.OnStarted(itemID, quantity)
	local p = B.pending
	if not p or p.auctionID or p.confirmed or (p.i == itemID and p.n == quantity) then return end
	B.pending = nil
	B.Draw()
end

-- The step that comes after the shopping: that of what is followed, else
-- the mailbox, where the game sends what was bought. { task, title, button },
-- or nil.
function B.After(st)
	local F, S = ns.Follow, ns.Session
	local a = F.Get() and S.Onward() or nil
	if a then
		-- (No mailbox met yet: the way to the merchant after it.)
		local v = a.button.kind == "none" and a.task.key == "mailgo" and ((F.State() or {}).vendor or {})[1]
		local spot = v and F.Merchant(v.i)
		if spot and num(spot.map) > 0 then
			a.title = string.format(T("%s, poi dal mercante", "%s, then the merchant"), a.title)
			a.button = { kind = "go", label = T("Portami dal mercante", "Take me to the merchant"), place = spot }
		end
		return a
	elseif num(st.bought) == 0 then
		return nil
	end
	local place = S.PlaceFor("mail")
	return { task = { key = "mailgo" }, title = T("Ritira la merce dalla posta", "Collect the goods at the mailbox"),
		button = place and num(place.map) > 0 and { kind = "go", label = T("Portami lì", "Take me there"), place = place } or { kind = "none" } }
end

-- All that could be bought is: what it cost, and what comes next.
function B.Finish(why)
	local st = B.st
	if not st then return end
	local n, paid = 0, 0
	for _, l in ipairs(st.lines) do
		if num(l.got) > 0 then n, paid = n + 1, paid + l.paid end
		B.gone[l.i] = num(l.got) < l.need and ns.Now() or nil
	end
	st.phase, st.bought, st.paid, st.note = "done", n, paid, why or st.note
	sleep()
	-- (A press too many does not take the step after.)
	if st.started then hold(st) end
	B.Draw()
	local function after()
		if B.st ~= st then return end
		st.after = B.After(st)
		B.Draw()
	end
	if ns.Home and ns.Home.Soon then ns.Home.Soon("basket", after, true) else ns.Safe(after) end
end

-- ------------------------------------------------------------------ panel

local W, ROW, PAD, WARN = 320, 19, 14, "|cffffc24d"
local function label(parent, role, width)
	local fs = ns.Theme.Text(parent, role, width, "LEFT")
	if fs.SetWordWrap then fs:SetWordWrap(true) end
	if fs.SetMaxLines then fs:SetMaxLines(2) end
	return fs
end

local function rowTip(self)
	local l = self.line
	if not (l and GameTooltip) then return end
	GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
	GameTooltip:AddLine(l.name, 0.85, 0.72, 0.4)
	if #l.uses > 0 then GameTooltip:AddLine(string.format(T("Per: %s", "For: %s"), table.concat(l.uses, ", ")), 1, 1, 1, true) end
	local convert = ns.Sets.ConvertText(l.e)
	if convert then GameTooltip:AddLine(convert, 1, 1, 1, true) end
	GameTooltip:AddLine(string.format(T("A non più di %s l'uno.", "At no more than %s each."), ns.Coins(l.max)), 0.75, 0.75, 0.75, true)
	local up, was = B.Rise(l)
	if up > 0 then GameTooltip:AddLine(string.format(T("Prima costava %s l'uno.", "It was %s each."), ns.Coins(math.floor(was + 0.5))), 1, 0.4, 0.35, true) end
	if l.mute then
		GameTooltip:AddLine(T("La casa d'aste non ha risposto.", "The auction house did not answer."), 1, 0.76, 0.3, true)
	elseif l.rows and not l.done and l.n < l.need then
		local low
		for _, r in ipairs(l.rows) do if not r.own and (not low or r.unit < low) then low = r.unit end end
		GameTooltip:AddLine(l.n > 0 and string.format(T("A quel prezzo ce ne sono %d.", "There are %d at that price."), l.n)
			or low and string.format(T("Adesso costa %s l'uno.", "It costs %s each now."), ns.Coins(low)) or T("Adesso non è in vendita.", "Not on sale right now."), 1, 0.76, 0.3, true)
	end
	GameTooltip:AddLine(T("Clic: la togli o la rimetti. Clic destro: la sua pagina.", "Click: leave it out or put it back. Right-click: its page."), 0.6, 0.6, 0.6, true)
	GameTooltip:Show()
end

local function toggle(l)
	local st = B.st
	if not (st and l) or l.done or st.phase == "done" then return B.Draw() end
	if B.pending and B.pending.l == l then
		-- (Dearer than the list said: left out, it is a no.)
		if not B.pending.awaiting then return B.Draw() end
		B.Cancel()
	end
	l.off = not l.off or nil
	if not l.off then l.skip, l.moved = nil, nil end
	-- (Put back with its price never read.)
	if not l.off and not l.rows and st.phase ~= "check" then st.phase = "check" end
	if st.phase == "check" then return B.Search() end
	if st.started and not B.pending and not nextLine(st) then return B.Finish() end
	B.Draw()
end
B.Toggle = toggle

local function newRow(f, k)
	local r = CreateFrame("Button", nil, f)
	r:SetSize(W - 2 * PAD, ROW)
	r:SetPoint("TOPLEFT", f.rows, "TOPLEFT", 0, -(k - 1) * ROW)
	r.check = ns.Theme.Check(CreateFrame("CheckButton", nil, r, "UICheckButtonTemplate"))
	r.check:SetSize(18, 18)
	r.check:SetPoint("LEFT", r, "LEFT", -2, 0)
	r.icon = ns.Theme.Icon(r:CreateTexture(nil, "ARTWORK"))
	r.icon:SetSize(15, 15)
	r.icon:SetPoint("LEFT", r, "LEFT", 19, 0)
	r.cost = ns.Theme.Text(r, "body", 78, "RIGHT")
	r.cost:SetPoint("RIGHT", r, "RIGHT", 0, 0)
	r.name = ns.Theme.Text(r, "body", W - 2 * PAD - 120, "LEFT")
	r.name:SetPoint("LEFT", r, "LEFT", 39, 0)
	if r.RegisterForClicks then r:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
	r:SetScript("OnClick", function(self, button)
		if button == "RightButton" then
			ns.Safe(ns.NativeAuction.Search, self.line)
		else
			ns.Safe(toggle, self.line)
		end
	end)
	r.check:SetScript("OnClick", function() ns.Safe(toggle, r.line) end)
	r:SetScript("OnEnter", function(self) ns.Safe(rowTip, self) end)
	r:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	return r
end

local function build()
	if B.frame then return B.frame end
	local Th = ns.Theme
	local f = Th.Window("AzerothCapitalBasket", W, 200, "HIGH", T("La tua spesa", "Your shopping"))
	ns.Windows.Attach(f, "basket", "auction", function(frame, host)
		if host then frame:SetPoint("TOPLEFT", host, "TOPRIGHT", 4, 0) else frame:SetPoint("RIGHT", UIParent, "RIGHT", -20, 40) end
	end)
	f:Hide()
	f.what = label(f, "muted", W - 2 * PAD)
	f.what:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -30)
	f.rows = CreateFrame("Frame", nil, f)
	f.rows:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -60)
	f.rows:SetSize(W - 2 * PAD, ROW)
	f.list = {}
	f.more = Th.Text(f, "muted", W - 2 * PAD, "LEFT")
	f.merchant = label(f, "muted", W - 2 * PAD)
	f.note = label(f, "muted", W - 2 * PAD)
	f.total = Th.Text(f, "normal", W - 2 * PAD, "LEFT")
	-- How many are bought, and then the next step.
	f.step = label(f, "label", W - 2 * PAD)
	f.step:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 52)
	f.button = Th.Button(CreateFrame("Button", nil, f, "UIPanelButtonTemplate"), "primary")
	f.button:SetSize(W - 2 * PAD, 30)
	f.button:SetPoint("BOTTOM", f, "BOTTOM", 0, 14)
	f.button:SetScript("OnClick", function() ns.Safe(B.Press) end)
	f.button:SetScript("OnEnter", function(self) ns.Safe(B.ButtonTip, self) end)
	f.button:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	f.close:SetScript("OnClick", function() ns.Safe(B.Shut) end)
	-- (Closed with its ×, or with the auction house.)
	f:HookScript("OnHide", function() ns.Safe(B.Hidden) end)
	B.frame = f
	return f
end

function B.ButtonTip(self)
	local st = B.st
	if not (GameTooltip and st) or st.phase == "done" then return end
	GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
	GameTooltip:AddLine(T("Ogni clic compra un materiale intero, sempre da qui: il gioco ne accetta uno per clic.", "Each click buys one material whole, always from here: the game takes one a click."), 1, 1, 1, true)
	GameTooltip:AddLine(T("Se il prezzo finale è più alto di quello della lista, non compra: te lo chiede.", "If the final price is higher than the list's, it does not buy: it asks you."), 0.75, 0.75, 0.75, true)
	GameTooltip:Show()
end

-- What the button says, and whether it can be pressed.
function B.Label()
	local st, p = B.st, B.pending
	local free = not holding(st)
	if p and p.awaiting then
		if p.total > p.cost then return string.format(T("Ora costa %s: lo compro?", "Now %s: buy it?"), ns.Coins(p.total)), free end
		return string.format(T("Conferma %s", "Confirm %s"), ns.Coins(p.total)), free
	elseif p then
		return T("Compro…", "Buying…"), false
	elseif st.phase == "check" then
		local done, all = 0, 0
		for _, l in ipairs(st.lines) do
			if not l.off then all, done = all + 1, done + ((l.rows or l.done) and 1 or 0) end
		end
		return string.format(T("Controllo i prezzi… %d di %d", "Checking the prices… %d of %d"), done, all), false
	end
	local after = st.phase == "done" and st.after and st.after.button
	if after and after.kind ~= "none" then return after.label, free end
	local l = st.phase ~= "done" and nextLine(st)
	if not l then return T("Chiudi", "Close"), free end
	if not st.started and B.Left(st) > 1 then return T("Inizia acquisti", "Start buying"), true end
	if l.up then return string.format(T("Ora costa %s: lo compro?", "Now %s: buy it?"), ns.Coins(l.cost)), free end
	return string.format(T("Compra %s ×%d", "Buy %s ×%d"), l.name, l.n), free
end

-- A price that went up, in words: what it was, what it is now.
local function riseText(st)
	if st.phase == "done" or st.phase == "check" then return nil end
	local p = B.pending
	local l = p and p.l or st.started and nextLine(st)
	local r, was = 0, 0
	if l then r, was = B.Rise(l) end
	if r > 0 then
		return string.format(T("%s è salito: da %s a %s.", "%s went up: from %s to %s."), l.name, ns.Coins(math.floor(was * l.n + 0.5)), ns.Coins(p and p.total or l.cost))
	elseif st.started then
		return nil
	end
	local lines, more = risen(st)
	if #lines == 1 then
		l = lines[1]
		return string.format(T("%s è salito: da %s a %s.", "%s went up: from %s to %s."), l.name, ns.Coins(l.cost - more), ns.Coins(l.cost))
	elseif #lines > 1 then
		return string.format(T("%d prezzi sono saliti: %s in più del previsto.", "%d prices went up: %s more than expected."), #lines, ns.Coins(more))
	end
	return nil
end

function B.Draw()
	local st, f = B.st, B.frame
	if not (st and f) then return end
	-- (Read again since the first press, and dearer: the button asks.)
	local now = st.started and st.phase ~= "done" and st.phase ~= "check" and not B.pending and nextLine(st)
	if now and not now.up and B.Rise(now) > 0 then
		now.up = true
		hold(st)
	end
	local what = {}
	for k, w in ipairs(st.what) do if k <= 3 then what[k] = w end end
	if #st.what > 3 then what[4] = string.format(T("altre %d ricette", "%d more recipes"), #st.what - 3) end
	f.what:SetText(table.concat(what, " · "))
	local shown = math.min(#st.lines, B.ROWS)
	if #st.lines == B.ROWS + 1 then shown = B.ROWS + 1 end
	local active = B.pending and B.pending.l or st.started and st.phase ~= "done" and nextLine(st) or nil
	for k = 1, shown do
		local l = st.lines[k]
		local r = f.list[k] or newRow(f, k)
		f.list[k] = r
		r.line = l
		r.check:SetChecked(not l.off and not l.skip)
		if l.done then r.check:Hide() else r.check:Show() end
		r.icon:SetTexture(C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(l.i) or nil)
		local n = l.done and num(l.got) or l.n
		local short = l.rows and n < l.need
		local qty = (short and n > 0) and string.format(T("%d di %d", "%d of %d"), n, l.need) or ("×" .. l.need)
		local warn = (short and not (l.off or l.skip)) and WARN or ""
		r.name:SetText(warn .. (ns.Items and ns.Items.Name(l.i, l.name) or l.name) .. " " .. qty)
		-- (Dearer than the player counts on: in red, and by how much.)
		local up = (st.started or st.phase == "ready") and toBuy(l) and B.Rise(l) or 0
		local cost = B.pending and B.pending.l == l and B.pending.total or l.cost
		r.cost:SetWidth(up > 0 and 122 or 78)
		r.name:SetWidth(W - 2 * PAD - (up > 0 and 164 or 120))
		r.cost:SetText(l.done and (ns.Coined(ns.Coins(l.paid)) .. " " .. ns.TICK) or not l.rows and "…"
			or l.n > 0 and ((up > 0 and string.format("+%d%%  ", math.max(1, math.floor(up * 100 + 0.5))) or "") .. ns.Coined(ns.Coins(cost))) or T("non ora", "not now"))
		local ink = (l.off or l.skip) and "soft" or l.done and "gain" or l == active and "accent" or "ink"
		ns.Theme.Ink(r.name, ink)
		ns.Theme.Ink(r.cost, up > 0 and "loss" or ink)
		r:Show()
	end
	for k = shown + 1, #f.list do f.list[k].line = nil f.list[k]:Hide() end
	local y = 60 + shown * ROW + 4
	-- (Two lines at most, as tall as the game says they are.)
	local function under(fs, text)
		if text and text ~= "" then
			fs:ClearAllPoints()
			fs:SetPoint("TOPLEFT", f, "TOPLEFT", PAD, -y)
			fs:SetText(text)
			fs:Show()
			local tall = num((fs:GetStringHeight()))
			y = y + (tall > 0 and math.min(30, tall + 4) or #text > 52 and 30 or 17)
		else
			fs:SetText("")
			fs:Hide()
		end
	end
	under(f.more, #st.lines > shown and string.format(T("e altri %d", "and %d more"), #st.lines - shown) or nil)
	local goods = {}
	for _, m in ipairs(st.merchant) do goods[#goods + 1] = string.format("%d %s", m.n, m.name) end
	under(f.merchant, goods[1] and string.format(T("Poi dal mercante: %s.", "Then from a merchant: %s."), table.concat(goods, ", ")) or nil)
	local rise = riseText(st)
	local note = rise or st.note or st.loss or st.notes[1]
	under(f.note, note and ((not rise and st.note and WARN or "") .. note))
	ns.Theme.Ink(f.note, (rise or st.loss and not st.note) and "loss" or "soft")
	-- The total, and what is left of the player's gold once it is paid.
	local _, cost = B.Left(st)
	if B.pending and B.pending.total then cost = cost + B.pending.total - B.pending.cost end
	local money = GetMoney and num(GetMoney()) or 0
	if st.phase == "done" then
		f.total:SetText(num(st.bought) > 0 and string.format(T("Spesi %s · ti restano %s", "Spent %s · you keep %s"), ns.Coined(ns.Coins(st.paid)), ns.Coined(ns.Coins(money)))
			or st.started and T("Non hai comprato niente.", "You bought nothing.") or T("Niente da comprare adesso.", "Nothing to buy right now."))
	elseif st.phase == "check" and not st.started then
		f.total:SetText("")
	else
		f.total:SetText(string.format(st.started and T("Ancora %s · ti restano %s", "%s to go · you keep %s") or T("Totale %s · ti restano %s", "Total %s · you keep %s"), ns.Coined(ns.Coins(cost)), ns.Coined(ns.Coins(math.max(0, money - cost)))))
	end
	-- From the first press how many are bought; then what to do now.
	local step
	if st.phase == "done" and st.after then
		step = string.format(T("Adesso: %s", "Now: %s"), st.after.title)
	elseif st.started then
		local got, all = 0, 0
		for _, l in ipairs(st.lines) do
			if not l.off then all, got = all + 1, got + (l.done and 1 or 0) end
		end
		step = string.format(all == 1 and T("%d di %d materiale acquistato", "%d of %d material bought") or T("%d di %d materiali acquistati", "%d of %d materials bought"), got, all)
	end
	f.step:SetText(step or "")
	-- (Two lines at most, upwards from the button.)
	local tall = step and num((f.step:GetStringHeight())) or 0
	local above = step and math.max(20, math.min(34, tall + 6)) or 0
	f.total:ClearAllPoints()
	f.total:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", PAD, 52 + above)
	local text, on = B.Label()
	f.button:SetText(text)
	if on then f.button:Enable() else f.button:Disable() end
	f:SetHeight(y + 76 + above)
end

-- --------------------------------------------------------- open and closed

-- Puts the list on screen (`only`: for a recipe asked alone). Returns
-- whether there is something on it.
function B.Open(only)
	if not (ns.Items and ns.Items.AuctionOpen and ns.Items.AuctionOpen()) then return false end
	-- (A purchase under way is not left behind.)
	if B.pending then return B.Shown() end
	local st = B.Build(only)
	if #st.lines == 0 then return false end
	counted(st)
	local f = build()
	B.st, B.visit.seen = st, true
	if not f:IsShown() then
		ns.Windows.Place("basket")
		f:Show()
	end
	B.Search()
	return true
end

function B.Hidden()
	if not B.st then return end
	B.Cancel()
	B.st = nil
	sleep()
	local A = ns.NativeAuction
	if A and A.RefreshChips and ns.Items and ns.Items.AuctionOpen() then ns.Safe(A.RefreshChips) end
	if ns.Queue and ns.Queue.Idle then ns.Queue.Idle() end
end

function B.Close()
	if B.frame and B.frame:IsShown() then B.frame:Hide() end
	B.Hidden()
end

-- Its ×: with nothing bought, it does not come back by itself.
function B.Shut()
	local st = B.st
	if st and not st.started and st.phase ~= "done" and not st.only and ns.db and B.On() then
		ns.db.settings.basket = false
		ns.Flash(T("Non si apre più da sola: la riapri da «La tua spesa», in alto.", "It no longer opens by itself: open it again from “Your shopping”, at the top."))
	end
	B.Close()
end
-- The strip's chip: open again, and by itself from now on.
function B.Reopen()
	if ns.db then ns.db.settings.basket = nil end
	if B.Open() then return true end
	ns.Flash(T("Niente da comprare adesso.", "Nothing to buy right now."))
	return false
end

-- Opens by itself once a visit, as soon as there is something to buy
-- (asked by the strip each time it is drawn: NativeAuction.lua). True when
-- it is on screen.
function B.Offer()
	if B.Shown() then return true end
	local v = B.visit
	if v.seen or not B.On() or not v.open then return false end
	local stamp = ns.Stamp()
	if v.stamp == stamp or v.at and ns.Clock() - v.at < 1 then return false end
	v.stamp, v.at = stamp, ns.Clock()
	return B.Open()
end

-- The Next step key at the auction house: once the player pressed the
-- button, each press of the key buys the next line; before, it says where
-- the button is. nil: nothing of the list's.
function B.Next()
	local st = B.Shown() and B.st
	if not st then return nil end
	local after = st.phase == "done" and st.after and st.after.button
	if after and after.kind ~= "none" then
		B.Press()
		return "basket"
	elseif st.phase == "done" or (st.phase == "ready" and B.Left(st) == 0) then
		B.Close()
		return nil
	end
	if not st.started then
		ns.Flash(T("Guarda la lista, poi premi il suo pulsante.", "Read the list, then press its button."))
		return "basket"
	end
	B.Press()
	return "basket"
end

-- ----------------------------------------------------------------- events

if hooksecurefunc and C_AuctionHouse and type(C_AuctionHouse.StartCommoditiesPurchase) == "function" then
	ns.HookGame(C_AuctionHouse, "StartCommoditiesPurchase", function(...) ns.Safe(B.OnStarted, ...) end)
end
ns.On("AUCTION_HOUSE_SHOW", function() B.visit = { open = true } end)
ns.On("AUCTION_HOUSE_CLOSED", function()
	B.visit = {}
	-- (A purchase confirmed as the window closes is still recorded: AuctionQueue.lua.)
	B.Close()
end)
ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, itemID)
	if B.st then ns.Safe(B.OnResults, itemID, ns.Queue.CommodityRows(itemID), true, ns.Queue.Says("HasFullCommoditySearchResults", itemID)) end
end)
ns.On("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey)
	if B.st and type(itemKey) == "table" then ns.Safe(B.OnResults, itemKey.itemID, ns.Queue.ItemRows(itemKey), false, ns.Queue.Says("HasFullItemSearchResults", itemKey)) end
end)
ns.On("COMMODITY_PRICE_UPDATED", function(_, _, total) ns.Safe(B.OnQuote, total) end)
for event, ok in pairs({ COMMODITY_PURCHASE_SUCCEEDED = true, COMMODITY_PURCHASE_FAILED = false, COMMODITY_PRICE_UNAVAILABLE = false }) do
	ns.On(event, function()
		if B.pending and not B.pending.auctionID then ns.Safe(B.OnBought, ok) end
	end)
end
ns.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(_, auctionID) if B.pending and B.pending.auctionID then ns.Safe(B.OnBought, true, auctionID) end end)
ns.On("AUCTION_HOUSE_SHOW_ERROR", function(_, code)
	if B.pending and ns.Auctions.ErrorFits(code, "buy") then ns.Safe(B.OnBought, false) end
end)
ns.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", function() if B.st or B.pending then ns.Safe(B.Tick) end end)
