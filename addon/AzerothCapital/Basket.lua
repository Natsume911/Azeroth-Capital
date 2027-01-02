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
-- for), of (the recipes, with the units for each), cut (units of a recipe
-- left out), e (the source's line), off (left out), lost (no longer to be had
-- while the player buys), rows, n (units to buy),
-- cost, auctions (goods bought an auction at a time), was (the price a unit
-- counted on before the search), quote ({ n, cost }: what the player read at
-- the first press), up (dearer since), done, got, paid, skip } }, by = {
-- [item] = line }, what (what it is for; `whose`: of which recipe), recipes (those it
-- buys for), out (the plan's recipes left out: "off" or "lost"), lost (those
-- that lose gold at the prices read), took (those followed from here), flight (the purchases unanswered when it was made, counted as held),
-- merchant, notes, phase ("check", "ready", "buying", "done"), hold (the
-- button waits until then), after (the step that follows: B.After), only (a
-- recipe asked alone) }.
-- `B.pending`: the purchase under way, { l, i, n, cost, auctionID, at, total,
-- awaiting, expires, confirmed }. What it comes to is told by the purchases'
-- ledger (AuctionQueue.lua Q.OnAnswer), which knows whose each answer is: a
-- purchase another window makes of something on the list counts too, and one
-- the server answers late is never made twice.

-- Whether it opens by itself: until the player closes it with its × before
-- buying; the strip's chip opens it again, from then on by itself. Nor does
-- it where they chose to buy with Auctionator's list (an option): one list
-- at a time.
function B.On()
	local s = ns.db and ns.db.settings
	return not (s and s.basket == false) and not (ns.Auctionator and ns.Auctionator.BuyPlan())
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
	-- (`own`: chosen by the player, whatever it brings; so is a craft of the
	-- plan some materials are bought for already.)
	local function add(r, from, own)
		if type(r) ~= "table" or r.follow then return end
		if type(r.recipes) == "table" then
			for _, x in ipairs(r.recipes) do add(x, from, own) end
			return
		end
		local spell = tonumber(r.spell)
		if spell and not seen[spell] and num(r.crafts) > 0 then
			seen[spell] = true
			recs[#recs + 1] = { spell = spell, crafts = r.crafts, from = r.from or from, opts = r.opts, own = own and (r.from ~= "plan" or r.begun) or nil }
		end
	end
	if only then
		add(only, nil, true)
		return recs
	end
	local F, K, Q = ns.Follow, ns.NativeCraft, ns.Queue
	local st = F and F.State and F.State()
	add(st and st.k == "craft" and #st.lines > 0 and st.rec or nil, nil, true)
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

-- The plan's crafts that lose gold at the prices just read: not bought for,
-- here or anywhere else (Sets.lua S.Compute), until the prices are read again
-- ({ [spell] = when }).
B.poor = {}
function B.Poor(spell) return ns.Now() - num(B.poor[spell or 0]) < B.VAIN end
function B.Skips()
	local out = {}
	for spell in pairs(B.poor) do if B.Poor(spell) then out[spell] = T("oggi non conviene", "it does not pay today") end end
	return out
end
local function paying(recs, dropped)
	local C, W = ns.CraftQueue, ns.Caution
	if not (C and C.Value and W and W.Loss) then return recs end
	local out, moved = {}, false
	for _, r in ipairs(recs) do
		local v = r.from == "plan" and not r.own and C.Value(r.spell, nil, math.max(1, math.floor(num(r.crafts)))) or nil
		local loses = v and W.Loss(v) and true or false
		moved = moved or loses ~= B.Poor(r.spell)
		B.poor[r.spell] = loses and ns.Now() or nil
		if loses then
			dropped[#dropped + 1] = ns.Plain(v.name or "")
			dropped.lost[#dropped.lost + 1] = r.spell
		else
			out[#out + 1] = r
		end
	end
	if moved then ns.HeldMoved() end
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
-- `mute`: the items the auction house gave no answer for.
function B.Build(only, priced, mute)
	local S, F, Q = ns.Sets, ns.Follow, ns.Queue
	local st = { lines = {}, by = {}, merchant = {}, sold = {}, what = {}, whose = {}, notes = {}, recipes = {}, was = {}, out = {}, took = {}, lost = {}, flight = {}, only = only, phase = "check", round = 0 }
	if not (S and S.ForRecipes and Q) then return st end
	if Q.InFlight then st.flight = Q.InFlight() end
	local left, reserve = S.Budget()
	local taken = {}
	-- The profession followed to 300 (with recipes before it, once nothing
	-- of theirs is left to buy).
	local path = not only and F and F.PathSet and F.PathSet(not F.ToBuy()) or nil
	-- (Nothing of it by halves: not while the house gives no answer for one.)
	local silent = false
	for _, e in ipairs(path and path.lines or {}) do silent = silent or mute ~= nil and mute[e.i] == true end
	if path and not silent then
		local now = F.PathState()
		st.around = now.around
		local use = string.format(T("%s fino a %d", "%s to %d"), now.label, now.reach or now.to or now.target)
		for _, e in ipairs(path.lines) do put(st, e, use) end
		for _, e in ipairs(path.merchant) do atMerchant(st, e) end
		if #st.lines > 0 then st.what[1], st.whose[1] = use, false end
		if path.note then st.notes[#st.notes + 1] = path.note end
		left = left - path.cost
		for _, e in ipairs(path.merchant) do left = left - num(e.need) * num(e.max) end
		left = math.max(0, left)
		for i, n in pairs(now.need) do taken[i] = math.min(num(n), C_Item and C_Item.GetItemCount and num(C_Item.GetItemCount(i, true)) or 0) end
	end
	-- The recipes. (The path's own, when the plan has it too or the player
	-- asked for so many of it, is made once for both.)
	local recs, dropped = recipes(only), { lost = st.lost }
	for k = #recs, 1, -1 do
		local r = recs[k]
		if path and not silent and r.spell == path.spell then
			r.asked, r.crafts = r.crafts, num(r.crafts) - path.crafts
			if r.crafts <= 0 then table.remove(recs, k) end
		end
	end
	if priced and not only then recs = paying(recs, dropped) end
	if dropped[1] then st.notes[#st.notes + 1] = string.format(T("Lasciato fuori, oggi non conviene: %s.", "Left out, it does not pay today: %s."), table.concat(dropped, ", ")) end
	local set = #recs > 0 and S.ForRecipes(recs, { left = left, taken = taken, none = mute }) or nil
	if set then
		for _, e in ipairs(set.lines) do
			put(st, e)
			local l = st.by[e.i]
			for _, u in ipairs(l and e.uses or {}) do
				l.uses[#l.uses + 1] = u.batch.name
				l.of = l.of or {}
				l.of[u.batch.spell] = num(l.of[u.batch.spell]) + num(u.n)
			end
		end
		for _, e in ipairs(set.merchant) do atMerchant(st, e) end
		local later
		for _, b in ipairs(set.batches) do
			if b.fit > 0 and b.cost > 0 then
				st.what[#st.what + 1], st.whose[#st.what + 1] = string.format("%d × %s", b.fit, b.name), b.spell
				for _, r in ipairs(recs) do
					-- (The path's own with those the path makes of it.)
					if r.spell == b.spell then st.recipes[#st.recipes + 1] = { spell = r.spell, name = b.name, crafts = r.own and (r.asked or r.crafts) or b.fit + (r.asked and path.crafts or 0), from = r.from, opts = r.opts, own = r.own } end
				end
			end
			if b.limit == "gold" and b.fit < b.left then later = true end
		end
		-- (One not on the list because nobody sells a material of it: named.)
		for _, b in ipairs(priced and not only and set.batches or {}) do
			if b.fit == 0 and b.limit == "scan" then
				st.notes[#st.notes + 1] = S.WhyNot(b)
				break
			end
		end
		if later then st.notes[#st.notes + 1] = string.format(T("Il resto al prossimo giro: %s restano da parte.", "The rest next time: %s stay set aside."), ns.Coins(reserve)) end
		if only and #set.lines == 0 and set.why[1] then st.notes[#st.notes + 1] = set.why[1] end
		left = math.max(0, left - set.cost)
	end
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

-- The units of a line still to buy: less those of a recipe left out, and
-- those bought since the list was made.
local function want(l) return math.max(0, l.need - num(l.cut) - num(l.got)) end

-- What the player left out (`off`), or what is no longer to be had while he
-- buys (`lost`), over the whole list. A craft the plan proposes goes with any
-- of its materials: nothing else is bought for it. One the player chose stays,
-- and the material is his to find.
local function share(st)
	local out, own = {}, {}
	for _, r in ipairs(st.recipes) do own[r.spell] = r.own end
	for _, l in ipairs(st.lines) do
		for spell in pairs((l.off or l.lost) and l.of or {}) do
			if not own[spell] then out[spell] = (l.off or out[spell] == "off") and "off" or "lost" end
		end
	end
	st.out = out
	for _, l in ipairs(st.lines) do
		local cut = 0
		for spell, n in pairs(l.of or {}) do if out[spell] then cut = cut + n end end
		if cut ~= num(l.cut) then
			l.cut = cut > 0 and cut or nil
			if not l.done then B.Price(l) end
		end
	end
end

-- Another reading of the same list: what was read of its prices, and what
-- the player left out, stays.
local function carryOver(new, old)
	new.was = old.was
	counted(new)
	for _, l in ipairs(new.lines) do
		local was = old.by[l.i]
		if was then l.off, l.rows, l.commodity, l.mute, l.tries, l.moved, l.skip, l.quote = was.off, was.rows, was.commodity, was.mute, was.tries, was.moved, was.skip, was.quote end
	end
	new.round, new.started, new.took, new.note = old.round, old.started, old.took, old.note
	share(new)
	-- (One nothing answered for is gone from the list, with the crafts that
	-- take it: said. So is one nobody sells, and the path that goes another
	-- way for it.)
	if new.around and new.around ~= old.around then
		table.insert(new.notes, 1, string.format(T("Nessuno vende %s a un prezzo giusto: il percorso passa a un'altra ricetta.", "Nobody sells %s at a fair price: the path takes another recipe."), new.around))
	end
	for _, l in ipairs(old.lines) do
		local left = not new.by[l.i]
		if left and l.mute then
			table.insert(new.notes, 1, string.format(T("%s: la casa d'aste non ha risposto.", "%s: the auction house did not answer."), l.name))
		elseif left and l.rows and not l.off and l.n == 0 and want(l) > 0 then
			B.gone[l.i] = { at = ns.Now(), why = "none", cost = 0 }
		end
	end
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
	local need = want(l)
	for _, r in ipairs(rows) do
		if r.unit > l.max or l.n >= need then break end
		if l.commodity then
			local n = math.min(r.qty, need - l.n)
			l.n, l.cost = l.n + n, l.cost + n * r.unit
		elseif r.auctionID and num(r.buyout) > 0 then
			-- (A row of `each`: so many auctions of one copy. The client
			-- names the first alone: for the next the item is searched
			-- again.)
			local n = r.each and 1 or r.qty
			for k = 1, r.each and r.qty or 1 do
				if l.n + n > need then break end
				l.auctions[#l.auctions + 1] = { id = k == 1 and r.auctionID or nil, n = n, cost = r.buyout }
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

-- An item the list looked for and could not have, for a while: { at, why,
-- cost }: nobody sells it at a fair price ("none"), left out by the player
-- ("left"), or over the gold there is to spend ("gold": until there is that
-- much). (One the auction house gave no answer for is worth another try.)
B.gone = {}
function B.Tried(item)
	local g = B.gone[item]
	if not g or ns.Now() - g.at >= B.VAIN then return false end
	return g.why ~= "gold" or ns.Sets.Budget() < g.cost
end
local function reason(why)
	return why == "left" and T("l'hai lasciato fuori dalla spesa", "you left it out of your shopping")
		or why == "gold" and T("il tuo oro, tolta la riserva, non lo paga", "your gold, less the reserve, does not pay it")
		or why == "mute" and T("la casa d'aste non ha risposto", "the auction house did not answer")
		or T("poco fa nessuno lo vendeva a un prezzo giusto", "a moment ago nobody sold it at a fair price")
end
function B.Why(item)
	return B.Tried(item) and reason(B.gone[item].why) or nil
end

-- A line of the plan's (Sets.lua) without the crafts that wait for an item
-- looked for in vain: the line itself when none does, a copy with the rest,
-- nil with nothing left of it.
function B.Worth(l)
	if B.Tried(l.i) then return nil end
	if not (next(B.gone) and l.uses and l.uses[1]) then return l end
	local uses, n = {}, 0
	for _, u in ipairs(l.uses) do
		local vain = false
		for _, g in ipairs(ns.Sets.Leaves(u.batch)) do vain = vain or num(g.buy) > 0 and B.Tried(g.i) end
		if not vain then uses[#uses + 1], n = u, n + num(u.n) end
	end
	if #uses == #l.uses then return l end
	local need = math.min(num(l.need), n)
	if need <= 0 then return nil end
	local copy = {}
	for k, v in pairs(l) do copy[k] = v end
	copy.uses, copy.need = uses, need
	copy.cost = l.cost and num(l.need) > 0 and num(l.cost) * need / num(l.need) or nil
	return copy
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
-- crafts, at what is on sale), and what that adds is searched too. Once
-- something is bought the list stays as it is, less the crafts a material of
-- which is no longer to be had.
local function priced(st)
	local got = false
	for _, l in ipairs(st.lines) do got = got or num(l.got) > 0 end
	if st.started and got then
		for _, l in ipairs(st.lines) do if l.rows and not (l.off or l.done) and want(l) > 0 then l.lost = num(l.n) == 0 or nil end end
		share(st)
	elseif st.round < B.ROUNDS then
		st.round = st.round + 1
		local mute = {}
		for _, l in ipairs(st.lines) do if l.mute then mute[l.i] = true end end
		for i in pairs(st.mute or {}) do mute[i] = true end
		local new = carryOver(B.Build(st.only, true, mute), st)
		new.mute = mute
		B.st = new
		-- (A craft of the plan no longer on it, with nothing bought for it
		-- yet, is not followed any more.)
		local on = {}
		for _, r in ipairs(new.recipes) do on[r.spell] = true end
		for _, r in ipairs(st.recipes) do if new.took[r.spell] and not (r.own or on[r.spell]) then new.lost[#new.lost + 1] = r.spell end end
		for _, spell in ipairs(new.lost) do
			new.took[spell] = nil
			if num(ns.Follow.Left(spell)) > 0 then ns.Follow.Drop(spell) end
		end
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

-- A scan of the whole house ended (Scan.lua; it waits for the list's own
-- searches): a list read and not bought from yet is worked out again on what
-- it says of the rest, the price of what is made above all. No search more,
-- and what the player left out stays out.
function B.OnScan()
	local st = B.Shown() and B.st
	if not st or st.phase ~= "ready" or st.started or B.pending then return end
	st.round = 0
	priced(st)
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
	ns.Items.AskAuctions(l.i)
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
			-- asked again by itself (the ledger counts it as held meanwhile).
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
		l.lost = true
		B.Price(l)
		share(st)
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

-- The first press: the prices the player read are those he agreed to.
local function begin(st)
	st.started = true
	for _, l in ipairs(st.lines) do if toBuy(l) then l.quote = { n = l.n, cost = l.cost } end end
end

-- What he buys for is followed from here on: the recipes one of the lines to
-- buy is for (one put back later too).
local function follow(st)
	local take = {}
	for _, r in ipairs(st.recipes) do
		if not st.took[r.spell] and not st.out[r.spell] then
			local any = false
			for _, l in ipairs(st.lines) do any = any or l.of and l.of[r.spell] and not l.off end
			if any then st.took[r.spell], take[#take + 1] = true, r end
		end
	end
	if take[1] and ns.Follow and ns.Follow.Take then ns.Safe(ns.Follow.Take, take) end
end

-- Nothing bought because the auction house answered nothing for some of it:
-- the button asks it again.
local function retry(st) return st.phase == "done" and num(st.bought) == 0 and st.mute ~= nil and next(st.mute) ~= nil end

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
	if retry(st) then return B.Open(st.only) and "again" or "closed" end
	if st.phase == "done" then return onward(st) end
	local l = nextLine(st)
	if not l then
		B.Close()
		return "closed"
	end
	if ns.Vendor and ns.Vendor.pending then return "busy" end
	-- (The same goods just paid for in another window: its answer first.)
	for c in pairs(ns.Queue.InFlight()) do
		if c.i == l.i and not st.flight[c] then
			if ns.Now() - c.at < B.WAIT then return "busy" end
			-- (Never answered, and perhaps bought: not again from here.)
			l.skip, st.note = true, string.format(T("%s: il server non ha risposto. Guarda la posta prima di ricomprarlo.", "%s: the server did not answer. Check your mail before buying it again."), l.name)
			if nextLine(st) then B.Draw() else B.Finish() end
			return "busy"
		end
	end
	local spendable, reserve = ns.Sets.Budget()
	local one = l.auctions and l.auctions[1]
	local cost = one and one.cost or l.cost
	if cost > spendable then
		st.stop = "gold"
		B.Finish(string.format(T("Mi fermo qui: %s restano da parte.", "Stopping here: %s stay set aside."), ns.Coins(math.min(reserve, GetMoney()))))
		return "reserve"
	end
	if not st.started then begin(st) end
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
	follow(st)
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
		if B.st then B.st.stop = "gold" end
		return B.Finish(T("Mi fermo qui: il resto è la tua riserva.", "Stopping here: the rest is your reserve."))
	end
	p.confirmed, p.sent, p.press = true, ns.Clock(), press or nil
	C_AuctionHouse.ConfirmCommoditiesPurchase(p.i, p.n)
	-- (Refused while it was asked: the ledger is told once it has it.)
	if B.pending == p and not p.confirmed then ns.Queue.Refused(p.i) end
	B.Draw()
end

-- The game refused an action of the addon (Core.lua ns.Blocked): when it is
-- the confirmation that followed by itself, the price is still there for a
-- press. True when it was.
function B.OnBlocked(fn)
	local p = B.pending
	if not (p and p.confirmed and not p.press and not p.auctionID) then return false end
	-- (One the game does not name is this one only as it is asked.)
	if not tostring(fn):find("Confirm") and not (tostring(fn):find("UNKNOWN") and ns.Clock() - p.sent < 0.5) then return false end
	ns.db.settings.confirmByHand = ns.ClientBuild()
	ns.Queue.Refused(p.i)
	p.confirmed, p.sent, p.awaiting, p.expires = nil, nil, true, ns.Clock() + B.QUOTE
	B.Draw()
	return true
end

-- What was bought, in lines and gold.
local function tally(st)
	st.bought, st.paid = 0, 0
	for _, l in ipairs(st.lines) do if num(l.got) > 0 then st.bought, st.paid = st.bought + 1, st.paid + num(l.paid) end end
end

-- The purchase under way did not go through (`code`: the game's error, when
-- it gave one): somebody else's, or the reason in the game's own words.
local GONE = { "HigherBid", "ItemNotFound", "ItemNotAvailable", }
local function failed(p, code)
	local E = Enum and Enum.AuctionHouseError
	local faster = code == nil or ns.Secret(code) or type(E) ~= "table"
	for _, name in ipairs(GONE) do faster = faster or E[name] == code end
	local why = not faster and ns.Auctions.ErrorText(code)
	if B.st then
		B.st.note = faster and string.format(T("%s: qualcuno è stato più veloce.", "%s: someone was faster."), p.l.name)
			or why and string.format(T("%s: non comprato (%s)", "%s: not bought (%s)"), p.l.name, why)
			or string.format(T("%s: il gioco non l'ha comprato.", "%s: the game did not buy it."), p.l.name)
	end
	return B.Again(p.l)
end

-- `n` units of a line bought, for `paid`: by its own button (`own`), by
-- another window, or answered late.
local function credit(st, l, n, paid, auctionID, own)
	l.got, l.paid = num(l.got) + n, num(l.paid) + paid
	l.skip = nil
	local b
	for k, a in ipairs(l.auctions or {}) do if a.id and a.id == auctionID then b = table.remove(l.auctions, k) break end end
	if b and l.quote then l.quote = { n = l.quote.n - b.n, cost = l.quote.cost - b.cost } end
	if l.auctions then
		l.n, l.cost = l.n - (b and b.n or 0), l.cost - (b and b.cost or 0)
		l.done = want(l) == 0 or not l.auctions[1] or nil
		-- (The next copy of the same row: its auction is not known yet.)
		if not l.done and not l.auctions[1].id and st.phase ~= "done" then l.rows, st.phase = nil, "check" end
	else
		l.done = own or want(l) == 0 or nil
	end
	if not (own or l.done) and l.rows then B.Price(l) end
	for spell in pairs(l.of or {}) do if ns.Follow.Begun then ns.Follow.Begun(spell) end end
	if st.phase == "done" then
		tally(st)
		st.note = nil
		return B.Draw()
	end
	if B.pending then return B.Draw() end
	if st.phase == "check" then return B.Search() end
	if nextLine(st) then B.Draw() else B.Finish() end
end

-- The server's answer to a purchase (`c`, the ledger's: { i, n, s,
-- auctionID }), whoever made it.
function B.OnAnswer(ok, c, code)
	local p, st = B.pending, B.st
	local ours = p ~= nil and p.i == c.i and p.auctionID == c.auctionID and (p.auctionID ~= nil or p.confirmed == true)
	if ours then
		B.pending = nil
	elseif ok and p and p.i == c.i and not p.auctionID and not p.confirmed then
		-- (Bought from another window: the price asked here is for too many.)
		B.Cancel()
	end
	if not st then return end
	local l = st.by[c.i]
	if st.flight[c] then
		-- Counted as held when the list was made: nothing came of it.
		st.flight[c] = nil
		if not ok and not st.started then
			st.phase, st.round = "check", math.min(st.round, B.ROUNDS - 1)
			B.Search()
		end
	elseif not l then
		return
	elseif ok then
		credit(st, l, c.n, num(c.s), c.auctionID, ours)
	elseif ours then
		failed(p, code)
	elseif l.skip and not p and st.phase ~= "done" then
		-- (Given up waiting for, and it did not go through.)
		l.skip, st.note = nil, nil
		B.Again(l)
	end
end

-- The price asked is not to be had, or the game shows an error: not agreed to
-- yet, nothing is bought.
function B.OnBought(ok, auctionID, code)
	local p = B.pending
	if not p or ok and auctionID ~= p.auctionID then return end
	if not ok then
		if p.confirmed or p.auctionID and ns.Queue.watch.bids[p.auctionID] then return end
		B.pending = nil
		return failed(p, code)
	end
	-- (An auction the ledger knows nothing of.)
	B.pending = nil
	if B.st and B.st.by[p.i] == p.l then credit(B.st, p.l, p.n, p.cost, p.auctionID, true) end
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
	local short
	for _, l in ipairs(st.lines) do
		-- (Not bought because another material of its craft was not to be had:
		-- nothing was wrong with it.)
		local with = false
		for spell in pairs(l.of or {}) do with = with or st.out[spell] == "lost" end
		local left = l.off and l.need > num(l.got) or not with and num(l.cut) >= l.need and num(l.got) == 0
		local lack = left and "left" or (l.lost or want(l) > 0) and (st.stop == "gold" and num(l.n) > 0 and "gold" or l.mute and "mute" or "none") or nil
		B.gone[l.i] = lack and lack ~= "mute" and { at = ns.Now(), why = lack, cost = num(l.cost) } or nil
		if lack and lack ~= "left" and not short then short = string.format("%s: %s.", l.name, reason(lack)) end
	end
	tally(st)
	-- (What the guide says goes by what was not to be had: B.Tried.)
	ns.HeldMoved()
	-- (Never an empty hand without its reason.)
	st.phase, st.note = "done", why or st.note or short or nil
	-- A craft of the plan taken from here and left out before anything was
	-- bought for it is not followed.
	for spell in pairs(st.out) do
		local any = false
		for _, l in ipairs(st.lines) do any = any or num(l.got) > 0 and l.of and l.of[spell] end
		if st.took[spell] and not any then ns.Follow.Drop(spell) end
	end
	sleep()
	-- (A press too many does not take the step after.)
	if st.started then hold(st) end
	B.Draw()
	local function after()
		if B.st ~= st then return end
		st.after = B.After(st)
		local t = st.after and st.after.task
		-- (What is followed asks more from here already: its list, at once.)
		if t and t.follow and t.key == "buy" and not t.house and num(st.bought) > 0 and B.Open() then return end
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
	local other = not l.done and ns.Alts and ns.Alts.BuyHint(l)
	if other then GameTooltip:AddLine(other, 1, 0.76, 0.3, true) end
	GameTooltip:AddLine(string.format(T("A non più di %s l'uno.", "At no more than %s each."), ns.Coins(l.max)), 0.75, 0.75, 0.75, true)
	local up, was = B.Rise(l)
	if up > 0 then GameTooltip:AddLine(string.format(T("Prima costava %s l'uno.", "It was %s each."), ns.Coins(math.floor(was + 0.5))), 1, 0.4, 0.35, true) end
	if l.mute then
		GameTooltip:AddLine(T("La casa d'aste non ha risposto.", "The auction house did not answer."), 1, 0.76, 0.3, true)
	elseif l.rows and not l.done and l.n < want(l) then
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
	-- (One that went with its recipe brings back what the recipe went for.)
	local back = l.off and { l } or nil
	if not back and num(l.cut) > 0 and want(l) == 0 then
		back = {}
		for _, x in ipairs(st.lines) do
			for spell in pairs(x.off and x.of or {}) do if l.of[spell] and st.out[spell] then back[#back + 1] = x break end end
		end
	end
	if back then
		for _, x in ipairs(back) do x.off, x.skip, x.moved = nil, nil, nil end
	else
		l.off = true
	end
	share(st)
	for _, x in ipairs(back and st.lines or {}) do
		-- (Bought without the share of what is back: the rest.)
		if x.done and x.of and want(x) > 0 then
			for _, y in ipairs(back) do
				for spell in pairs(y.of or {}) do if x.of[spell] then x.done, x.rows, x.quote = nil, nil, nil end end
			end
		end
		-- (Put back with its price never read.)
		if not (x.rows or x.off or x.done) then st.phase = "check" end
	end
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
			if not l.off and (want(l) > 0 or l.done) then all, done = all + 1, done + ((l.rows or l.done) and 1 or 0) end
		end
		return string.format(T("Controllo i prezzi… %d di %d", "Checking the prices… %d of %d"), done, all), false
	end
	if retry(st) then return T("Riprova", "Try again"), free end
	local after = st.phase == "done" and st.after and st.after.button
	if after and after.kind ~= "none" then return after.label, free end
	local l = st.phase ~= "done" and nextLine(st)
	if not l then return T("Chiudi", "Close"), free end
	if not st.started and B.Left(st) > 1 then return T("Inizia acquisti", "Start buying"), true end
	-- (Goods sold an auction at a time: what this press buys.)
	local one = l.auctions and l.auctions[1] or l
	if l.up then return string.format(T("Ora costa %s: lo compro?", "Now %s: buy it?"), ns.Coins(one.cost)), free end
	return string.format(T("Compra %s ×%d", "Buy %s ×%d"), l.name, one.n), free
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
	for k, w in ipairs(st.what) do
		-- (Not one left out with one of its materials.)
		if not (st.whose[k] and st.out[st.whose[k]]) then what[#what + 1] = w end
	end
	if #what > 4 then
		local more = #what - 3
		for k = #what, 4, -1 do what[k] = nil end
		what[4] = string.format(T("altre %d ricette", "%d more recipes"), more)
	end
	f.what:SetText(table.concat(what, " · "))
	local shown = math.min(#st.lines, B.ROWS)
	if #st.lines == B.ROWS + 1 then shown = B.ROWS + 1 end
	local active = B.pending and B.pending.l or st.started and st.phase ~= "done" and nextLine(st) or nil
	for k = 1, shown do
		local l = st.lines[k]
		local r = f.list[k] or newRow(f, k)
		f.list[k] = r
		r.line = l
		-- (`idle`: it goes with a recipe left out.)
		local idle = not (l.off or l.done) and want(l) == 0
		r.check:SetChecked(not (l.off or l.skip or idle))
		if l.done then r.check:Hide() else r.check:Show() end
		r.icon:SetTexture(C_Item and C_Item.GetItemIconByID and C_Item.GetItemIconByID(l.i) or nil)
		local need = idle and l.need or l.need - num(l.cut)
		local n = num(l.got) + (l.done and 0 or num(l.n))
		local short = l.rows and n < need and not idle
		local qty = (short and n > 0) and string.format(T("%d di %d", "%d of %d"), n, need) or ("×" .. math.max(need, n))
		local warn = (short and not (l.off or l.skip)) and WARN or ""
		r.name:SetText(warn .. (ns.Items and ns.Items.Name(l.i, l.name) or l.name) .. " " .. qty)
		-- (Dearer than the player counts on: in red, and by how much.)
		local up = (st.started or st.phase == "ready") and toBuy(l) and B.Rise(l) or 0
		local cost = B.pending and B.pending.l == l and B.pending.total or l.cost
		r.cost:SetWidth(up > 0 and 122 or 78)
		r.name:SetWidth(W - 2 * PAD - (up > 0 and 164 or 120))
		r.cost:SetText(l.done and (ns.Coined(ns.Coins(num(l.paid))) .. " " .. ns.TICK) or idle and "" or not l.rows and "…"
			or l.n > 0 and ((up > 0 and string.format("+%d%%  ", math.max(1, math.floor(up * 100 + 0.5))) or "") .. ns.Coined(ns.Coins(cost))) or T("non ora", "not now"))
		local ink = (l.off or l.skip or idle) and "soft" or l.done and "gain" or l == active and "accent" or "ink"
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
	-- (Before it is bought twice: what another character holds already.)
	local other
	if not st.started and ns.Alts then
		local all = {}
		for _, l in ipairs(st.lines) do if not (l.off or l.skip) and want(l) > 0 then all[#all + 1] = l end end
		other = ns.Alts.StepText(all)
	end
	local note = rise or st.note or st.loss or other or st.notes[1]
	-- (Two lines for it and one for the step, used or not: the button does
	-- not move under the player's hand.)
	local room = y + 30 + 20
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
	if st.phase == "done" and st.after and not retry(st) then
		step = string.format(T("Adesso: %s", "Now: %s"), st.after.title)
	elseif st.started then
		local got, all = 0, 0
		for _, l in ipairs(st.lines) do
			if not l.off and (want(l) > 0 or l.done) then all, got = all + 1, got + (l.done and 1 or 0) end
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
	f:SetHeight(math.max(room, y + above) + 76)
end

-- --------------------------------------------------------- open and closed

-- Puts the list on screen (`only`: for a recipe asked alone). Returns
-- whether there is something on it.
function B.Open(only)
	if not (ns.Items and ns.Items.AuctionOpen and ns.Items.AuctionOpen()) then return false end
	-- (A purchase under way is not left behind.)
	if B.pending then return B.Shown() end
	local st = B.Build(only)
	if #st.lines == 0 then
		-- (Asked again from its own button: nothing of it any more.)
		if B.st and B.st.phase == "done" then B.Close() end
		return false
	end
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

-- (The whole interface hidden and shown again, Alt+Z, hides it too: it is
-- still there when the game is back.)
function B.Hidden()
	local f = B.frame
	if not B.st or f and f:IsShown() then return end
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

-- Looks for what was not to be had once more, at the player's word.
function B.LookAgain()
	B.gone, B.poor = {}, {}
	ns.HeldMoved()
	return B.Reopen()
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
ns.On("AUCTION_HOUSE_SHOW", function()
	local v = { open = true }
	B.visit = v
	-- (It opens by itself, asked by the strip: drawn again once the game's
	-- window is on screen.)
	if C_Timer and C_Timer.After then
		C_Timer.After(0.3, function()
			local A = ns.NativeAuction
			if B.visit == v and A and A.RefreshChips and ns.Items.AuctionOpen() then ns.Safe(A.RefreshChips) end
		end)
	end
end)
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
ns.Queue.OnAnswer(function(ok, c, code) B.OnAnswer(ok, c, code) end)
for _, event in ipairs({ "COMMODITY_PURCHASE_FAILED", "COMMODITY_PRICE_UNAVAILABLE", }) do
	ns.On(event, function()
		-- (A purchase agreed to has its answer from the ledger.)
		if B.pending and not B.pending.auctionID and not (event == "COMMODITY_PURCHASE_FAILED" and ns.Queue.heard) then ns.Safe(B.OnBought, false) end
	end)
end
ns.On("AUCTION_HOUSE_PURCHASE_COMPLETED", function(_, auctionID) if B.pending and B.pending.auctionID then ns.Safe(B.OnBought, true, auctionID) end end)
ns.On("AUCTION_HOUSE_SHOW_ERROR", function(_, code)
	if B.pending and ns.Auctions.ErrorFits(code, "buy") then ns.Safe(B.OnBought, false, nil, code) end
end)
ns.On("AUCTION_HOUSE_THROTTLED_SYSTEM_READY", function() if B.st or B.pending then ns.Safe(B.Tick) end end)
