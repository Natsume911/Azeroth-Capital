-- Azeroth Capital — never half a recipe. The plan's purchases are offered
-- by complete sets, worked out live:
--
--   what      for each planned craft batch, what one craft takes (the
--             app's `r` on the craft line; the recipe as the profession
--             window showed it when the app did not say), times the crafts
--             still to make;
--   held      less what the character holds: bags and bank, the mailbox
--             as last seen and what was bought at auction since (it waits
--             there);
--   price     each missing unit at the cheapest units on sale within its
--             line's ceiling (the game's search the client holds, else the
--             last scan of this house, else the ceiling itself), or at the
--             merchant's price for what the plan buys from a merchant;
--   sure      what is on sale is known three ways: the game's search now
--             ("now"), the scan ("scan"), or not at all ("unknown": priced
--             at the ceiling). A reagent not known at all comes first in
--             its craft's purchases and says to search it first, so the
--             rest of the set is never bought before it;
--   essences  a lesser or greater essence (one greater splits into three
--             lesser, three lesser make one greater, in the bags, at no
--             cost): the other one of its tier held covers a need first;
--             what is still missing is bought as it is or as the other one,
--             whichever costs less (Disenchant.lua D.EssenceBuy), only
--             units on sale within the other one's ceiling (three times a
--             lesser's, a third of a greater's) and never on a price no
--             search or scan says. A lesser left over by a split is held
--             for the next crafts. Such a line is for the essence bought,
--             with what it is for (`cv`), and says to split or combine it;
--   fit       a batch gets the fewest of: the plan's crafts still to make,
--             the whole sets the gold of the moment pays once the plan's
--             reserve is kept (a share of the gold the plan was made
--             with), and the sets on sale within the ceilings. Batches are
--             served in the plan's order and share the gold, the bags and
--             the listings.
--
-- A batch that fits no craft offers none of its reagents, and says why in
-- one line. Every place that suggests a purchase reads from here: the
-- chips, the buy page and the key at the auction house (NativeAuction.lua,
-- from AuctionQueue.lua's list), Auctionator's list, the merchant's
-- errand, the tooltip, the Next step and the terminal; each
-- says which craft a purchase is for and what else the set needs. Lines
-- from an older app (no `u`) are offered one by one as before, within the
-- same gold. Nothing here buys.

local _, ns = ...
local S = {}
ns.Sets = S

-- The planner's default share of the gold kept back, when the app does not
-- say; a scan older than this says nothing of what is on sale now.
S.RESERVE = 0.25
S.SCAN_HOURS = 24

local function num(v) return tonumber(v) or 0 end
local function positive(v) return type(v) == "number" and v == v and v > 0 and v < 1e15 end
local function T(it, en) return ns.T(it, en) end

-- An item's name: the app's line, else the game's.
function S.Name(item, line)
	if line and type(line.name) == "string" and line.name ~= "" then return ns.Plain(line.name) end
	local n = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(item)
	if not n and C_Item and C_Item.GetItemInfo then n = C_Item.GetItemInfo(item) end
	return type(n) == "string" and ns.Plain(n) or ("#" .. tostring(item))
end

-- The reserve kept on `base`, the gold the plan was made with: `share` of
-- it, rounded half up; a share outside 0 ≤ share < 1 is S.RESERVE. The
-- engine's rule too (leveling.rs `reserve_of`; the shared cases are
-- fixtures/parity.lua's `capital`).
function S.Reserve(base, share)
	share = tonumber(share)
	if not (share and share == share and share >= 0 and share < 1) then share = S.RESERVE end
	return math.floor(math.max(0, num(base)) * share + 0.5)
end

-- The most gold the character had in the purse in the last S.TOP_HOURS
-- (`c.most` = { g, at }): gold spent on materials does not lower the reserve
-- at the next visit to the auction house, or three visits in a row would
-- leave a few silver of it.
S.TOP_HOURS = 24
function S.Purse()
	local c, money = ns.db and ns.Char and ns.Char(), GetMoney and GetMoney()
	if type(c) ~= "table" or not money then return end
	local m = c.most
	if type(m) ~= "table" or money >= num(m.g) or ns.Now() - num(m.at) > S.TOP_HOURS * 3600 then c.most = { g = money, at = ns.Now() } end
end
for _, event in ipairs({ "PLAYER_LOGIN", "PLAYER_MONEY", "AUCTION_HOUSE_SHOW", }) do ns.On(event, function() ns.Safe(S.Purse) end) end

-- What the purse held before the goods bought since then: the gold of now
-- and what they cost, never more than it held at most (what sold meanwhile
-- was part of it once already; gold spent on anything else, a mount, is
-- gone and is not counted). Second value: whether the record says so.
local function before(money)
	local c, Q = ns.Char and ns.Char(), ns.Queue
	local m = type(c) == "table" and type(c.most) == "table" and c.most or nil
	if not (m and Q and Q.SpentSince) or ns.Now() - num(m.at) > S.TOP_HOURS * 3600 then return money, false end
	return math.max(money, math.min(num(m.g), money + Q.SpentSince(num(m.at)))), true
end

-- The gold there is to spend now (the gold of the moment less the plan's
-- reserve, and less what is paid for and not answered yet), the reserve and
-- the gold. The reserve is a share of the gold
-- the plan was made with: it stays put as purchases spend the gold, so
-- they never eat into it. Without one, an older app's data, or a plan made
-- with another character's gold: a quarter of what the purse held before what
-- was bought since (S.Purse), else of the gold the session started with. With
-- more in the purse than that (goods sold since), the share is of what the
-- purse holds: what it held when the auction house opened, while it is
-- open, and before the materials bought in the last day (S.Purse). Gold in the purse alone: never what the goods still to sell are worth.
function S.Budget(lists)
	lists = lists or ns.Lists()
	local plan = type(lists.plan) == "table" and lists.plan or {}
	local money = (GetMoney and GetMoney()) or 0
	local guid = UnitGUID and UnitGUID("player")
	local mine = not (type(plan.who) == "string" and plan.who ~= "" and guid ~= nil and plan.who ~= guid)
	local base = mine and tonumber(plan.gold) or nil
	local held, known = before(money)
	if not (base and base > 0) then
		-- (A mount bought since leaves a quarter of what is left, not of what
		-- there was: the purse's own record, where there is one.)
		local session = ns.Session
		base = known and held or (session and tonumber(session.startMoney)) or money
	end
	local visit = ns.Leveling and ns.Leveling.visit
	base = math.max(base, visit and num(visit.money) or 0, held)
	-- (The share is the player's own setting: it stands when the app's prices
	-- are too old for its plan.)
	local file = ns.AppLists().plan
	local share = plan.reserve or (type(file) == "table" and file.reserve or nil)
	local reserve = S.Reserve(base, share)
	-- (Also the base and the share, for the capital rule: Leveling.lua.)
	local owed = ns.Queue and ns.Queue.Owed and ns.Queue.Owed() or 0
	return math.max(0, money - owed - reserve), reserve, money, base, share
end
-- The gold the purse has to hold for `cost` to be spent and the reserve kept
-- («when you have…», in Today's list).
function S.Asks(cost)
	local _, reserve, _, base, share = S.Budget()
	local asks = math.ceil(num(cost) + reserve)
	if asks <= base then return asks end
	local of = S.Reserve(1e6, share) / 1e6
	return math.max(asks, math.ceil(num(cost) / (1 - of)))
end

-- What waits in the mailbox, by item: the mail as last seen and what was
-- bought at auction since. Reading it walks the purchase record (up to
-- 500 lines), and a tooltip asks for it several times a draw: it is kept
-- under the stamp (ns.Memo: the mail, the record and the character are
-- among what moves it). Read only.
local function waiting()
	local c = ns.Char and ns.Char() or {}
	local mail = {}
	for _, h in ipairs(type(c.mail) == "table" and c.mail or {}) do
		if type(h) == "table" and tonumber(h.i) then mail[h.i] = (mail[h.i] or 0) + num(h.n) end
	end
	local seen = type(c.seen) == "table" and tonumber(c.seen.mail) or 0
	local Q = ns.Queue
	for id, n in pairs(Q and Q.BoughtSince and Q.BoughtSince(seen) or {}) do mail[id] = (mail[id] or 0) + n end
	return mail
end

-- What the character holds of an item: bags and bank, the mailbox as last
-- seen, and what was bought at auction since (it waits in the mailbox).
-- Returns a function, each item read once (`direct`: read each time, for
-- a caller that asks for each item once anyway).
function S.Holdings(direct)
	local mail = ns.Memo and ns.Memo("sets:mail", waiting, "still") or waiting()
	if direct then
		return function(item)
			return ((C_Item and C_Item.GetItemCount and C_Item.GetItemCount(item, true)) or 0) + (mail[item] or 0)
		end
	end
	local memo = {}
	return function(item)
		local v = memo[item]
		if v == nil then
			v = ((C_Item and C_Item.GetItemCount and C_Item.GetItemCount(item, true)) or 0) + (mail[item] or 0)
			memo[item] = v
		end
		return v
	end
end

-- The last scan of the house the player is at, while recent.
local function houseScan()
	local Sc = ns.Scan
	local s = Sc and Sc.ForHouse and Sc.Market and Sc.ForHouse(Sc.Market())
	if s and ns.Now() - num(s.at) <= S.SCAN_HOURS * 3600 then return s end
	return nil
end

-- Units others sell within `max` (never the player's other characters'),
-- cheapest first ({ unit, units }), and where that comes from: the game's
-- search the client holds ("search"), else the scan's cheapest price
-- levels, put right by a search made after it (Guard.lua G.Newest: "scan";
-- an item the scan did not see is not on sale). With no recent scan, that
-- search alone, when it showed all there is. nil when nothing tells. Less
-- what was bought since (AuctionQueue.lua Q.Took). `age`: seconds past which
-- a search tells nothing. Third value: when that was seen.
S.LOOK = 1800 -- seconds a search that found nothing is believed
local function less(levels, item, at)
	local gone = ns.Queue and ns.Queue.Took and ns.Queue.Took(item, at) or 0
	table.sort(levels, function(a, b) return a[1] < b[1] end)
	while gone > 0 and levels[1] do
		local n = math.min(gone, levels[1][2])
		gone, levels[1][2] = gone - n, levels[1][2] - n
		if levels[1][2] <= 0 then table.remove(levels, 1) end
	end
	return levels
end
function S.OnSale(item, max, scan, age)
	local Q = ns.Queue
	if C_AuctionHouse and C_AuctionHouse.GetNumCommoditySearchResults and Q and Q.CommodityRows
		and (C_AuctionHouse.GetNumCommoditySearchResults(item) or 0) > 0 then
		local out = {}
		for _, r in ipairs(Q.CommodityRows(item)) do
			if not r.own and not r.alt and r.unit <= max and r.qty > 0 then out[#out + 1] = { r.unit, r.qty } end
		end
		return less(out, item, math.huge), "search", ns.Now()
	end
	local p = scan and type(scan.items) == "table" and scan.items[item]
	local G, now, from, at = ns.Guard, nil, nil, nil
	if G and G.Newest and ns.Scan and (not scan or scan.market == ns.Scan.Market()) then now, from, at = G.Newest(item, S.SCAN_HOURS * 3600) end
	if now and age and ns.Now() - num(at) > age then now = nil end
	if now and from ~= "scan" and (scan or now.whole) then
		local out = {}
		for _, l in ipairs(now.levels) do
			if l[1] > 0 and l[1] <= max and l[2] > 0 then out[#out + 1] = { l[1], l[2] } end
		end
		less(out, item, at)
		-- (Nobody sold it, or the player bought it all, a good while ago: not
		-- for good. What was known before, and it is looked for again.)
		if out[1] or ns.Now() - num(at) <= S.LOOK then return out, "scan", num(at) end
	end
	if not scan then return nil end
	local out = {}
	if type(p) == "table" then
		-- (Another addon's lists, as a scan, name no seller.)
		local flat = ns.Scan and ns.Scan.ToBuy and ns.Scan.ToBuy(scan, item) or type(p[5]) == "table" and p[5] or { p[1], p[2] }
		for k = 1, #flat - 1, 2 do
			local unit, units = num(flat[k]), num(flat[k + 1])
			if unit > 0 and unit <= max and units > 0 then out[#out + 1] = { unit, units } end
		end
	end
	return less(out, item, num(scan.at)), "scan", num(scan.at)
end

-- How many units of an item others sell within `max`, as seen in the last
-- S.LOOK seconds: by a search that showed them all, or by a scan. nil when
-- that is not known (a scan keeps the cheapest levels alone).
function S.Supply(item, max)
	local scan = ns.Scan and ns.Scan.ForHouse and ns.Scan.ForHouse(ns.Scan.Market()) or nil
	if scan and ns.Now() - num(scan.at) > S.LOOK then scan = nil end
	local levels, _, at = S.OnSale(item, max, scan, S.LOOK)
	if not levels then return nil end
	local n = 0
	for _, l in ipairs(levels) do n = n + l[2] end
	local p = scan and scan.items[item]
	if type(p) == "table" and num(at) <= num(scan.at) then
		local flat, shown = ns.Scan.ToBuy(scan, item), 0
		for k = 2, #flat, 2 do shown = shown + num(flat[k]) end
		if shown < num(p[2]) and num(flat[#flat - 1]) <= max then return nil, at end
	end
	return n, at
end

-- What a merchant charges for a unit: the merchants visited, else the app.
local function merchantPrice(item, r, line)
	local p = ns.VendorBuyPrice and ns.VendorBuyPrice(item)
	if not positive(p) then p = tonumber(r and r.p) end
	if not positive(p) and line and positive(tonumber(line.n)) and positive(tonumber(line.cost)) then p = math.ceil(line.cost / line.n) end
	return positive(p) and p or 0
end

-- A thing to have for a craft: { i, per (units a craft takes), vendor, price,
-- max, name, line }. `r.v`, `r.p`: the plan's word that a merchant sells it,
-- and for how much.
local function leaf(i, per, r, shop)
	local line = shop[i]
	if not line then return { i = i, per = per, vendor = r.v, name = S.Name(i), price = r.v and merchantPrice(i, r) or nil } end
	local vendor = r.v or line.vendor == true
	local max = not line.vendor and tonumber(line.max) or nil
	return { i = i, per = per, vendor = vendor, line = line, name = S.Name(i, line), max = max and max > 0 and max or nil,
		price = vendor and merchantPrice(i, r, line) or nil }
end

-- What one craft of a planned recipe takes, a leaf each; one the crafter
-- makes itself first carries how (`make`: { spell, yield, r = { { i, per, v,
-- p } } }, S.Leaves). nil for a craft of an older app that names no reagents
-- (no set to keep); an empty list when the set cannot be known.
local function reagentsOf(k, spell, shop, bound)
	local list = {}
	if type(k.r) == "table" and #k.r > 0 then
		for _, r in ipairs(k.r) do
			if type(r) == "table" and tonumber(r.i) and num(r.n) > 0 then list[#list + 1] = { i = tonumber(r.i), per = num(r.n), v = r.v == true, p = r.p, mk = r.mk } end
		end
	elseif bound then
		-- (As any window had it: an enchantment makes no item.)
		local C = ns.CraftQueue
		local sch = C and C.Record and C.Record(spell)
		for _, r in ipairs(type(sch) == "table" and type(sch.r) == "table" and sch.r or {}) do
			if tonumber(r[1]) and num(r[2]) > 0 then list[#list + 1] = { i = tonumber(r[1]), per = num(r[2]), v = false } end
		end
	else
		return nil
	end
	local out, at = {}, {}
	for _, r in ipairs(list) do
		local g = at[r.i]
		if g then
			g.per = g.per + r.per
		else
			g = leaf(r.i, r.per, r, shop)
			-- (The app's: { s = the recipe, y = the units it gives, r }.)
			local m = type(r.mk) == "table" and type(r.mk.r) == "table" and r.mk or nil
			if m and tonumber(m.s) and num(m.y) > 0 then
				g.make = { spell = tonumber(m.s), yield = num(m.y), r = {} }
				for _, x in ipairs(m.r) do
					if type(x) == "table" and tonumber(x.i) and num(x.n) > 0 then g.make.r[#g.make.r + 1] = { i = tonumber(x.i), per = num(x.n), v = x.v == true, p = x.p } end
				end
				if #g.make.r == 0 then g.make = nil end
			end
			at[r.i] = g
			out[#out + 1] = g
		end
	end
	return out
end

-- What a recipe makes itself, by the one valuation of a craft (Crafting.lua
-- C.Value: what the figures shown count); the plan's lines say their own.
local function ownMakes(reagents, spell, crafts)
	local C = ns.CraftQueue
	local v = C and C.Value and C.Value(spell, nil, crafts) or nil
	for _, x in ipairs(v and v.reagents or {}) do
		for _, g in ipairs(x.make and reagents or {}) do
			if g.i == x.i then
				g.make = { spell = x.make.spell, yield = x.make.yield, r = {} }
				for _, r in ipairs(x.make.r) do g.make.r[#g.make.r + 1] = { i = r.i, per = r.per, v = false } end
			end
		end
	end
end

-- One way for each material over crafts bought for together (`list`: { {
-- spell, reagents } }): what one of them makes itself the others make too,
-- else what is bought for one would be used by another and asked for again.
-- (Not a recipe whose own product goes into it.)
local function oneWay(list)
	local how
	for _, b in ipairs(#list > 1 and list or {}) do
		for _, g in ipairs(b.reagents) do
			if g.make and not (how and how[g.i]) then
				how = how or {}
				how[g.i] = g.make
			end
		end
	end
	if not how then return end
	local C = ns.CraftQueue
	for _, b in ipairs(list) do
		local rec = C.Record(b.spell) or {}
		for _, g in ipairs(b.reagents) do
			local m = how[g.i]
			if m and not g.make and m.spell ~= b.spell then
				local r = {}
				for k, x in ipairs(m.r) do
					if x.i == tonumber(rec.out) then r = nil break end
					r[k] = { i = x.i, per = x.per, v = x.v, p = x.p }
				end
				if r then g.make = { spell = m.spell, yield = m.yield, r = r } end
			end
		end
	end
end

-- Everything there is to hold for a batch, one line an item: its reagents
-- (`b.reagents`) and what those it makes itself are made of (`b.leaves`;
-- the same table when it makes none). A material of a material the recipe
-- also takes as it is shares its line.
local function leavesOf(b, shop)
	local makes = nil
	b.leaves = b.reagents
	for _, g in ipairs(b.reagents) do makes = makes or g.make end
	if not makes then return b end
	local at, out = {}, nil
	for _, g in ipairs(b.reagents) do at[g.i] = g end
	for _, g in ipairs(b.reagents) do
		for _, r in ipairs(g.make and g.make.r or {}) do
			if not out then
				out = {}
				for k, x in ipairs(b.reagents) do out[k] = x end
			end
			if not at[r.i] then
				at[r.i] = leaf(r.i, 0, r, shop)
				out[#out + 1] = at[r.i]
			end
			r.leaf = at[r.i]
		end
	end
	b.leaves, b.makes = out or b.reagents, out ~= nil or nil
	return b
end
-- (A batch put together elsewhere, Follow.lua's: its reagents are all.)
function S.Leaves(b) return b.leaves or b.reagents end

-- The units each thing asks for `n` crafts of a batch, `held(item)` being
-- what is left of what is held: calls f(leaf, units). A material it makes
-- itself: the units held as they are, and for the others what making them
-- takes. Returns what is to be made: { { g, units, crafts, back (units the
-- last craft makes beyond) } }, or nil.
local function needsOf(b, n, held, f)
	local made
	for _, g in ipairs(b.reagents) do
		local m, need = g.make, g.per * n
		if m and not m.off then
			local h = math.min(held(g.i), need)
			f(g, h)
			if need > h then
				local crafts = math.ceil((need - h) / m.yield)
				made = made or {}
				made[#made + 1] = { g = g, units = need - h, crafts = crafts, back = crafts * m.yield - (need - h) }
				for _, r in ipairs(m.r) do f(r.leaf, crafts * r.per) end
			end
		else
			f(g, need)
		end
	end
	return made
end

-- Whether a craft of the plan has something made first.
local function hasMakes(line)
	for _, r in ipairs(type(line.r) == "table" and line.r or {}) do
		if type(r) == "table" and type(r.mk) == "table" then return true end
	end
	return false
end

-- What `n` crafts of a recipe take, item by item, a material it makes itself
-- taken apart: { { i, n } }, in the recipe's order; second value, what is to
-- be made first: { { spell, item, n (crafts), units, name, prof, craftable
-- (crafts the bags allow) } }. `held(item)`: S.Holdings.
local function takes(b, n, held)
	b = leavesOf(b, {})
	local by, out, first = {}, {}, {}
	local made = needsOf(b, n, held, function(g, need) by[g] = (by[g] or 0) + need end)
	for _, g in ipairs(b.leaves) do
		if (by[g] or 0) > 0 then out[#out + 1] = { i = g.i, n = by[g] } end
	end
	local C = ns.CraftQueue
	for _, m in ipairs(made or {}) do
		local sch = C.Record(m.g.make.spell) or {}
		first[#first + 1] = { spell = m.g.make.spell, item = m.g.i, n = m.crafts, units = m.units, name = ns.Plain(sch.name or m.g.name), prof = sch.prof,
			craftable = num(C.Craftable(m.g.make.spell)) }
	end
	return out, first
end

-- What a craft of the plan that makes nothing first takes: as it is.
local function plain(c)
	local out, C = {}, ns.CraftQueue
	local sch = C and C.Record and C.Record(c.spell)
	if type(c.line.r) == "table" and #c.line.r > 0 then
		for _, r in ipairs(c.line.r) do
			if type(r) == "table" and tonumber(r.i) and num(r.n) > 0 then out[#out + 1] = { i = tonumber(r.i), n = num(r.n) * c.n } end
		end
	else
		for _, r in ipairs(type(sch) == "table" and type(sch.r) == "table" and sch.r or {}) do
			if tonumber(r[1]) then out[#out + 1] = { i = tonumber(r[1]), n = math.max(1, num(r[2])) * c.n } end
		end
	end
	return out
end

-- The same of several crafts bought for together (`list`: { { spell, n, line
-- } }), in their order: { { takes, first } }. `line`: the plan's, when it is
-- one of its crafts (else what C.Value makes itself). What is held counts
-- once: `used` ({ [item] = units }) is what crafts before these take of it.
function S.TakesAll(list, held, used)
	used = used or {}
	local batches, out, makes = {}, {}, false
	for _, c in ipairs(list) do makes = makes or not c.line or hasMakes(c.line) end
	if not makes then
		for k, c in ipairs(list) do
			out[k] = { takes = plain(c), first = {} }
			for _, t in ipairs(out[k].takes) do used[t.i] = (used[t.i] or 0) + t.n end
		end
		return out
	end
	held = held or S.Holdings()
	for k, c in ipairs(list) do
		-- (A line that names no reagents: the recipe as its window had it.)
		local line = c.line and { r = c.line.r } or {}
		batches[k] = { spell = c.spell, reagents = reagentsOf(line, c.spell, {}, true) or {} }
		if not c.line then ownMakes(batches[k].reagents, c.spell, c.n) end
	end
	oneWay(batches)
	local function left(i) return math.max(0, num(held(i)) - (used[i] or 0)) end
	for k, c in ipairs(list) do
		local need, first = takes(batches[k], c.n, left)
		for _, t in ipairs(need) do used[t.i] = (used[t.i] or 0) + t.n end
		out[k] = { takes = need, first = first }
	end
	return out
end

-- What one recipe takes alone, and what it has made first.
function S.Takes(spell, n, line, held)
	local r = S.TakesAll({ { spell = spell, n = n, line = line } }, held)[1]
	return r.takes, r.first
end

-- What is to be made first for the plan's crafts still to make and for the
-- recipes the player follows (Follow.lua), what is held counted once: { {
-- spell, item, n, units, name, prof, craftable, of = { [the recipe it is
-- for] = true } } }, in their order.
function S.Pieces()
	local function work()
		local F, some = ns.Follow, false
		local kind, f = nil, nil
		if F and F.Get then kind, f = F.Get() end
		for _, l in ipairs(ns.AppData() and ns.Lists().crafts or {}) do some = some or hasMakes(l) end
		if not some and kind ~= "craft" then return {} end
		local out, by, used, held = {}, {}, {}, S.Holdings()
		local function add(list)
			for k, r in ipairs(S.TakesAll(list, held, used)) do
				for _, p in ipairs(r.first) do
					local e = by[p.spell]
					if e then
						e.n, e.units = e.n + p.n, e.units + p.units
					else
						e, p.of = p, {}
						by[p.spell], out[#out + 1] = p, p
					end
					e.of[list[k].spell] = true
				end
			end
		end
		-- (Those followed, then the plan's: each lot is bought for by itself.)
		local seen, own, plan = {}, {}, {}
		for _, x in ipairs(kind == "craft" and f.r or {}) do
			seen[x.s] = true
			local n = num(x.n) - num(x.made)
			if n > 0 then own[#own + 1] = { spell = x.s, n = n } end
		end
		for _, l in ipairs(ns.AppData() and ns.Lists().crafts or {}) do
			local n = not seen[l.spell] and ns.Session.CraftLeft(l.spell, l.n) or 0
			if n > 0 then plan[#plan + 1] = { spell = l.spell, n = n, line = l } end
		end
		add(own)
		add(plan)
		return out
	end
	return ns.Memo and ns.Memo("sets:pieces", work) or work()
end

-- What `b`'s crafts left still lack against what is held (`free`: { [item] =
-- units left }, shared by the batches in their order): each leaf's `have` and
-- `missing`, and of a material it makes itself how many are `toMake`.
local function lacks(b, free, held)
	if not b.makes then
		for _, g in ipairs(b.reagents) do
			local i, need = g.i, g.per * b.left
			local have = free[i] or held(i)
			local h = have < need and have or need
			g.have, g.missing, free[i] = have, need - h, have - h
		end
		return
	end
	local function left(i)
		if free[i] == nil then free[i] = held(i) end
		return free[i]
	end
	for _, g in ipairs(b.leaves) do g.have, g.missing, g.toMake = left(g.i), 0, nil end
	local made = needsOf(b, b.left, left, function(g, need)
		local h = math.min(left(g.i), need)
		free[g.i] = free[g.i] - h
		g.missing = g.missing + need - h
	end)
	for _, m in ipairs(made or {}) do m.g.toMake = m.units end
end

-- The cost of `n` units from what is still on sale within `max` (nil
-- levels: unknown, at the ceiling), and how many there are.
local function price(levels, n, max)
	if not levels then return n * max, n end
	local cost, got = 0, 0
	for _, l in ipairs(levels) do
		if got >= n or l[1] > max then break end
		local take = math.min(n - got, l[2])
		cost, got = cost + take * l[1], got + take
	end
	return cost, got
end

local function take(levels, n)
	for _, l in ipairs(levels or {}) do
		if n <= 0 then break end
		local t = math.min(n, l[2])
		l[2], n = l[2] - t, n - t
	end
end

-- What the batches served so far leave: the gold (`left`), what is held
-- (each item read once, then less what a craft took) and what is on sale
-- (each item read once, then less what a craft bought; each reagent counts
-- what is within its own ceiling).
-- `none`: the items known not to be had ({ [item] = true }).
local function newPool(left, held, scan, none)
	local st = { left = left, pool = {}, sale = {} }
	function st.held(i)
		if st.pool[i] == nil then st.pool[i] = held(i) end
		return st.pool[i]
	end
	function st.onSale(g)
		local i = type(g) == "table" and g.i or g
		local s = st.sale[i]
		if s == nil then
			local levels, how = S.OnSale(i, math.huge, scan)
			if none and none[i] then levels, how = {}, "search" end
			s = { levels = levels, how = how }
			st.sale[i] = s
		end
		return s.levels, s.how
	end
	return st
end

-- The other essence of a tier, its ceiling for `g` (three times a
-- lesser's, a third of a greater's) and whether `g` is the greater one;
-- nil for a reagent that is no essence, one bought from a merchant, or one
-- whose batch takes the other one too.
local function otherEssence(b, g)
	local D = ns.Disenchant
	-- (Called apart: `a and f()` keeps only the first of f's answers.)
	local other, greater
	if D and D.EssencePair then other, greater = D.EssencePair(g.i) end
	if not other or g.vendor then return nil end
	for _, x in ipairs(S.Leaves(b)) do if x.i == other then return nil end end
	local max = g.max and (greater and math.floor(g.max / 3) or g.max * 3) or nil
	return other, max, greater
end

-- Buying `n` units of the essence `g` as the other one of its tier, when
-- that costs less than `own` (their cost as they are; nil: fewer on sale)
-- and the other one is on sale within its ceiling (a search or a scan says
-- so: never at a ceiling nothing tells). { i, n, cost, extra, max, how,
-- direct, wanted, greater }, or nil.
local function convert(st, b, g, n, own)
	local other, max, greater = otherEssence(b, g)
	if not (other and max and max > 0) then return nil end
	local levels, how = st.onSale(other)
	if not levels then return nil end
	local units = ns.Disenchant.EssenceUnits(n, greater)
	local cost, got = price(levels, units, max)
	if got < units then return nil end
	local D = ns.Disenchant
	local lesser = greater and other or g.i
	local u, extra = D.EssenceBuy(n, greater, own, cost, D.UnitAsIs and D.UnitAsIs(lesser) or nil)
	if not u then return nil end
	return { i = other, n = u, cost = cost, extra = extra, max = max, how = how, direct = own, wanted = n, greater = greater }
end

-- One craft more of a batch: what it takes, what it costs, what it makes
-- first; or why there is none (`limit`, `short`).
local function another(b, st)
	local step, cost = {}, 0
	local needs = b.makes and {} or nil
	local made = needs and needsOf(b, 1, st.held, function(g, n) needs[g] = (needs[g] or 0) + n end) or nil
	for _, g in ipairs(b.leaves) do
		local per = needs and (needs[g] or 0) or g.per
		local h = math.min(st.held(g.i), per)
		local n, c = per - h, 0
		-- An essence short: the other one of its tier held, split or
		-- combined (`oh` taken of it, `back` lesser left over).
		local other, _, greater = nil, nil, nil
		if n > 0 then other, _, greater = otherEssence(b, g) end
		local oh, back = 0, 0
		if other and st.held(other) > 0 then
			local held = st.held(other)
			if greater then
				local k = math.min(n, math.floor(held / 3))
				oh, n = k * 3, n - k
			else
				local k = math.min(held, math.ceil(n / 3))
				oh, back, n = k, math.max(0, k * 3 - n), math.max(0, n - k * 3)
			end
		end
		local cv, direct
		if n > 0 then
			if g.vendor then
				c = n * (g.price or 0)
				g.avail = "merchant"
			elseif not g.max then
				-- (A reagent no price says anything of: "price"; one searched a
				-- moment ago and sold by nobody: "scan".)
				local levels = g.noPrice and st.onSale(g)
				return nil, nil, nil, levels and not levels[1] and "scan" or g.noPrice and "price" or "list", g
			else
				local levels, how = st.onSale(g)
				g.avail = how == "search" and "now" or (how == "scan" and "scan" or "unknown")
				local got
				c, got = price(levels, n, g.max)
				direct = got >= n and c or nil
				cv = convert(st, b, g, n, direct)
				if cv then
					c = cv.cost
				elseif got < n then
					return nil, nil, nil, "scan", g
				end
			end
		end
		step[#step + 1] = { g = g, h = h, n = n, c = c, cv = cv, direct = direct, other = other, oh = oh, back = back }
		cost = cost + c
	end
	-- (An essence bought the other way can cost more gold at once than
	-- as it is, the lesser left over aside: as it is, when only that
	-- way the gold pays the craft.)
	for _, t in ipairs(step) do
		if cost > st.left and t.cv and t.direct then
			cost, t.c, t.cv = cost - t.c + t.direct, t.direct, nil
		end
	end
	if cost > st.left then return nil, nil, nil, "gold" end
	return step, cost, made
end

-- A material the batch makes itself, of something not to be had (`short`):
-- bought as it is from now on, where it can be. Whether one was.
local function asIs(b, short)
	for _, g in ipairs(b.makes and b.reagents or {}) do
		local m = g.make
		for _, r in ipairs(m and not m.off and (g.vendor or g.max) and m.r or {}) do
			if r.leaf == short then
				m.off = true
				return true
			end
		end
	end
	return false
end

-- Fits a batch, one craft at a time, while a whole craft is held, on sale
-- within the ceilings and paid by the gold left (`st`: newPool, shared by
-- the batches in the plan's order). Sets b.fit, b.cost, b.limit and
-- b.short, each leaf's held, buy, cost and avail, and of a material it makes
-- itself the units and the crafts (`make.units`, `make.crafts`).
local function fit(b, st)
	for _, g in ipairs(b.leaves) do g.held, g.buy, g.cost, g.cv = 0, 0, 0, nil end
	for _, g in ipairs(b.makes and b.reagents or {}) do if g.make then g.make.units, g.make.crafts, g.make.off = 0, 0, nil end end
	while not b.limit and b.fit < b.left do
		local step, cost, made, limit, short = another(b, st)
		if not step then
			if limit == "gold" or not asIs(b, short) then b.limit, b.short = limit, short end
		else
			for _, t in ipairs(step) do
				local g = t.g
				st.pool[g.i] = st.pool[g.i] - t.h
				if t.oh > 0 then st.pool[t.other] = st.pool[t.other] - t.oh end
				g.held = g.held + t.h
				if t.cv then
					-- Bought as the other one; a lesser left over is held for
					-- the next craft.
					local x = g.cv or { i = t.cv.i, n = 0, cost = 0, wanted = 0, direct = 0, extra = 0, max = t.cv.max, greater = t.cv.greater }
					x.n, x.cost, x.wanted, x.extra = x.n + t.cv.n, x.cost + t.cv.cost, x.wanted + t.cv.wanted, x.extra + t.cv.extra
					x.direct = (x.direct and t.cv.direct) and (x.direct + t.cv.direct) or nil
					x.avail = t.cv.how == "search" and "now" or "scan"
					g.cv = x
					take(st.onSale(t.cv.i), t.cv.n)
					st.pool[g.i] = st.pool[g.i] + t.cv.extra
				else
					g.buy, g.cost = g.buy + t.n, g.cost + t.c
					if t.n > 0 and not g.vendor then take(st.onSale(g), t.n) end
				end
				if t.back > 0 then st.pool[g.i] = st.pool[g.i] + t.back end
			end
			-- What the last craft of a material makes beyond is held for the
			-- next one.
			for _, m in ipairs(made or {}) do
				m.g.make.units, m.g.make.crafts = m.g.make.units + m.units, m.g.make.crafts + m.crafts
				st.pool[m.g.i] = st.pool[m.g.i] + m.back
			end
			b.fit, b.cost, st.left = b.fit + 1, b.cost + cost, st.left - cost
		end
	end
end

-- Everything there is to buy for the plan now. `opts.skip`: { [spell] =
-- reason } for batches not to serve (a craft at a loss right now); by default
-- those the shopping list just left out (Basket.lua B.Skips).
-- `opts.scan`: the scan that says what is on sale (Auctionator's lists:
-- this house's last, however old); by default this house's last while
-- a day old at most.
--   lines    the plan's purchases, a line per item, grouped by craft in
--            the plan's order: { kind = "shop", set = true, i, name, need,
--            max (the ceiling; a merchant's price for `vendor`), vendor,
--            k, cost, uses = { { batch, n } } }
--   loose    an older app's lines, one by one within the gold left
--   batches  { spell, name, left, fit, limit, short, cost, reagents = {
--            { i, name, per, vendor, held, buy, cost, missing } } }
--   why      a line for each batch that fits no craft
--   spendable, reserve, money, left (the gold the plan's purchases leave),
--            base and share (the gold the reserve is a share of, and the share)
function S.Compute(opts)
	opts = opts or {}
	local out = { lines = {}, loose = {}, batches = {}, why = {}, spent = 0 }
	local lists = ns.Lists()
	local spendable, reserve, money, base, share = S.Budget(lists)
	out.spendable, out.reserve, out.money, out.left = spendable, reserve, money, spendable
	out.base, out.share = base, share
	if not (ns.AppData and ns.AppData()) then return out end
	local plan = type(lists.plan) == "table" and lists.plan or {}
	out.planGold = tonumber(plan.gold)
	local guid = UnitGUID and UnitGUID("player")
	local foreign = type(plan.who) == "string" and plan.who ~= "" and guid ~= nil and plan.who ~= guid
	local shop, bound = {}, {}
	for _, l in ipairs(type(lists.shopping) == "table" and lists.shopping or {}) do
		local i = type(l) == "table" and tonumber(l.i)
		if i then
			shop[i] = shop[i] or l
			for _, u in ipairs(type(l.u) == "table" and l.u or {}) do
				if type(u) == "table" and tonumber(u.s) then bound[tonumber(u.s)] = true end
			end
		end
	end
	local held = S.Holdings()
	for _, k in ipairs(type(lists.crafts) == "table" and lists.crafts or {}) do
		local spell = type(k) == "table" and tonumber(k.spell)
		local reagents = spell and reagentsOf(k, spell, shop, bound[spell])
		if reagents then
			-- (None while its cooldown runs: the gold is for what can be made.)
			local left = ns.Session.CraftLeft(spell, k.n)
			out.batches[#out.batches + 1] = { spell = spell, name = ns.Plain(k.name or ""), left = left, fit = 0, cost = 0, reagents = reagents }
		end
	end
	oneWay(out.batches)
	for _, b in ipairs(out.batches) do leavesOf(b, shop) end

	-- The whole batch against what is held (what a held reagent's tooltip
	-- says is still missing).
	local whole = {}
	for _, b in ipairs(out.batches) do
		lacks(b, whole, held)
		for _, g in ipairs(b.leaves) do
			-- (An essence: the other one of its tier held covers it too.)
			local other, _, greater = otherEssence(b, g)
			if other and g.missing > 0 then
				if whole[other] == nil then whole[other] = held(other) end
				if greater then
					local k = math.min(g.missing, math.floor(whole[other] / 3))
					whole[other], g.missing = whole[other] - k * 3, g.missing - k
				else
					-- (A lesser left over by the split is held for the next batch.)
					local k = math.min(whole[other], math.ceil(g.missing / 3))
					whole[other], whole[g.i] = whole[other] - k, whole[g.i] + math.max(0, k * 3 - g.missing)
					g.missing = math.max(0, g.missing - k * 3)
				end
			end
		end
	end

	-- The crafts that fit, one at a time, batch after batch.
	local st = newPool(out.left, held, opts.scan or houseScan())
	local skip = opts.skip or ns.Basket and ns.Basket.Skips() or {}
	for _, b in ipairs(out.batches) do
		for _, g in ipairs(b.leaves) do g.held, g.buy, g.cost = 0, 0, 0 end
		if foreign then
			b.limit = "foreign"
		elseif skip[b.spell] then
			b.limit, b.skipWhy = "skip", tostring(skip[b.spell])
		elseif #b.reagents == 0 then
			b.limit = "unknown"
		end
		fit(b, st)
		out.left = st.left
		-- (One left out for what it loses was said by the list: whoever asks
		-- what to do next hears of something else.)
		if b.left > 0 and b.fit == 0 and b.limit ~= "skip" then
			local why = S.WhyNot(b)
			local dup = false
			for _, w in ipairs(out.why) do if w == why then dup = true end end
			if not dup then out.why[#out.why + 1] = why end
		end
	end

	-- A line per item, in the order of the first craft that buys it; within
	-- a craft, a reagent nothing says is on sale first.
	local byItem = {}
	for _, b in ipairs(out.batches) do
		local ordered = {}
		for _, g in ipairs(b.fit > 0 and b.leaves or {}) do if g.avail == "unknown" then ordered[#ordered + 1] = g end end
		for _, g in ipairs(b.fit > 0 and b.leaves or {}) do if g.avail ~= "unknown" then ordered[#ordered + 1] = g end end
		for _, g in ipairs(ordered) do
			if g.buy > 0 then
				local e = byItem[g.i]
				if not e then
					e = { kind = "shop", set = true, i = g.i, name = g.name, need = 0, cost = 0, vendor = g.vendor, uses = {}, avail = g.avail,
						max = g.vendor and (g.price or 0) or g.max, k = g.line and tonumber(g.line.k) or nil }
					byItem[g.i] = e
					out.lines[#out.lines + 1] = e
				elseif e.cv and g.max then
					-- (A line bought as the other essence too: the lower ceiling.)
					e.max = math.min(e.max or g.max, g.max)
				end
				e.need, e.cost = e.need + g.buy, e.cost + g.cost
				e.uses[#e.uses + 1] = { batch = b, n = g.buy }
			end
			S.AddConverted(byItem, out.lines, b, g)
		end
	end

	-- An older app's lines (no crafts named): one by one, within the gold
	-- left, at their ceiling.
	local Q = ns.Queue
	local bought = Q and Q.Ledger and Q.Ledger().bought or {}
	for _, l in ipairs(type(lists.shopping) == "table" and lists.shopping or {}) do
		local i = type(l) == "table" and tonumber(l.i)
		if i and type(l.u) ~= "table" and positive(tonumber(l.n)) then
			local need = l.n - (bought[i] or 0)
			local unit = l.vendor and merchantPrice(i, nil, l) or tonumber(l.max)
			if need > 0 and positive(unit) then
				local n = math.min(need, math.floor(out.left / unit))
				if n > 0 then
					out.loose[#out.loose + 1] = { kind = "shop", i = i, name = S.Name(i, l), need = n, max = l.vendor and unit or l.max, vendor = l.vendor == true, k = tonumber(l.k), cost = n * unit }
					out.left = out.left - n * unit
				end
			end
		end
	end
	out.spent = spendable - out.left
	return out
end

-- The line of an essence `g` bought as the other one of its tier (`g.cv`):
-- one line for the essence bought, at its ceiling, saying what it is for
-- (`cv`: the essence needed, how many, the way, the gold and what the
-- same as they are would cost). An essence the plan also buys as it is
-- shares that line (one purchase, the lower ceiling).
function S.AddConverted(byItem, lines, b, g)
	local x = g.cv
	if not (x and x.n > 0) then return end
	local e = byItem[x.i]
	if not e then
		e = { kind = "shop", set = true, i = x.i, name = S.Name(x.i), need = 0, cost = 0, vendor = false, uses = {}, avail = x.avail, max = x.max }
		byItem[x.i] = e
		lines[#lines + 1] = e
	else
		e.max = math.min(e.max or x.max, x.max)
	end
	e.need, e.cost = e.need + x.n, e.cost + x.cost
	e.uses[#e.uses + 1] = { batch = b, n = x.n }
	local cv = e.cv or { i = g.i, name = g.name, way = x.greater and "join" or "split", n = 0, cost = 0, wanted = 0, direct = 0 }
	cv.n, cv.cost, cv.wanted = cv.n + x.n, cv.cost + x.cost, cv.wanted + x.wanted
	cv.direct = (cv.direct and x.direct) and (cv.direct + x.direct) or nil
	e.cv = cv
end

-- Buying `n` units of the essence `item` within its ceiling `max` in one
-- purchase alone (the path's lines, outside the plan's sets): as the other
-- essence of its tier when that costs less (Disenchant.lua D.EssenceBuy)
-- and it is on sale within its own ceiling (three times a lesser's, a
-- third of a greater's) at this house's last scan or the game's search;
-- the essence as it is at what is on sale within its ceiling (at the
-- ceiling when nothing tells). { i, n, max, cost, way, wanted, direct },
-- or nil.
function S.ConvertOne(item, n, max, scan)
	local D = ns.Disenchant
	local other, greater
	if D and D.EssencePair then other, greater = D.EssencePair(item) end
	n, max = math.floor(num(n)), tonumber(max)
	if not (other and positive(max) and n > 0) then return nil end
	scan = scan or houseScan()
	local omax = greater and math.floor(max / 3) or max * 3
	local olevels = omax > 0 and S.OnSale(other, omax, scan)
	if not olevels then return nil end
	local units = D.EssenceUnits(n, greater)
	local cost, got = price(olevels, units, omax)
	if got < units then return nil end
	local own
	local levels = S.OnSale(item, max, scan)
	if levels then
		local c, g = price(levels, n, max)
		if g >= n then own = c end
	else
		own = n * max
	end
	local u = D.EssenceBuy(n, greater, own, cost, D.UnitAsIs and D.UnitAsIs(greater and other or item) or nil)
	if not u then return nil end
	return { i = other, n = u, max = omax, cost = cost, way = greater and "join" or "split", wanted = n, direct = own }
end

-- What a line bought as the other essence of its tier says to do: «Compra
-- 2 Greater Eternal Essence da dividere (clic destro): 6 Lesser Eternal
-- Essence a 1g 20s l'una invece di 1g 50s» (Disenchant.lua D.BuyText).
-- nil for any other line.
function S.ConvertText(e)
	local cv = e and e.cv
	local D = ns.Disenchant
	if not (cv and D and D.BuyText) then return nil end
	return D.BuyText({ way = cv.way, n = cv.n, cost = cv.cost, wanted = cv.wanted, direct = cv.direct }, e.name, cv.name)
end

-- S.Compute() as it stands, kept under the stamp (ns.Memo) for the readers
-- that ask for it again and again with nothing changed in between (an
-- item's tooltip, drawn several times a second). Shared and read only: a
-- caller that adjusts the lines (the buy list, the queue as it buys) works
-- on a S.Compute() of its own.
function S.Current()
	if not ns.Memo then return S.Compute() end
	return ns.Memo("sets:plan", S.Compute, "still")
end

-- Everything the plan suggests buying now: the sets' lines, then an older
-- app's.
function S.All(r)
	local out = {}
	for _, e in ipairs(r.lines) do out[#out + 1] = e end
	for _, e in ipairs(r.loose) do out[#out + 1] = e end
	return out
end

-- The plan's line for an item (merchant or auction), or nil.
function S.LineFor(r, item)
	for _, e in ipairs(r.lines) do if e.i == item then return e end end
	for _, e in ipairs(r.loose) do if e.i == item then return e end end
	return nil
end

-- The first batch of the plan with crafts left that takes an item, and
-- the reagent.
function S.BatchOf(r, item)
	for _, b in ipairs(r.batches) do
		if b.left > 0 then
			for _, g in ipairs(S.Leaves(b)) do
				if g.i == item then return b, g end
			end
		end
	end
	return nil
end

-- One recipe's complete sets, for the profession window's «Buy the
-- materials» (NativeCraft.lua) and the auction house's strip when it serves
-- that recipe alone (NativeAuction.lua): `crafts` of `spell` by the rules
-- above (what one craft takes, less what is held, each missing unit at the
-- cheapest on sale within its ceiling, only whole crafts the gold less the
-- plan's reserve and the listings allow), the recipe alone with all the
-- gold there is to spend. Its reagents: the plan's craft line's, else the
-- recipe as the profession window showed it. Each reagent's ceiling, with
-- where it comes from (`from`): the plan's line ("plan"), else
-- `opts.ceilings` ("path": the path's, Leveling.lua L.Shopping), else a
-- tenth over its price at this house ("price": the path's own rule,
-- L.Ceiling); none ("price" missing): the set cannot be closed. A merchant's
-- reagent: the plan's word, `opts.vendor` (the path's), else one a merchant
-- visited sells for no more than its price here (L.FromMerchant).
-- Returns { spell, name, crafts, fit, limit, short, cost, batch, reagents,
-- lines (to buy at auction, S.Compute's lines' shape), merchant (to buy
-- from a merchant), why (a line when no craft fits), spendable, reserve,
-- money }; nil when the recipe's reagents are not known.
function S.ForRecipe(spell, crafts, opts)
	return S.ForRecipes({ { spell = spell, crafts = crafts, opts = opts } })
end

-- A recipe asked for by the player as a batch to fit: its reagents. nil when
-- they are not known.
local function recipeBatch(rec, lists, app, shop)
	local opts = type(rec.opts) == "table" and rec.opts or {}
	local spell, crafts = tonumber(rec.spell), math.floor(num(rec.crafts))
	if not spell or crafts <= 0 then return nil end
	local k, name
	for _, line in ipairs(app and type(lists.crafts) == "table" and lists.crafts or {}) do
		if type(line) == "table" and tonumber(line.spell) == spell and type(line.r) == "table" and #line.r > 0 then
			k, name = line, ns.Plain(line.name or "")
			break
		end
	end
	if not k then
		local C = ns.CraftQueue
		-- (One no window listed: as the game's own schematic has it.)
		local A = ns.Artisans
		local r = C and C.Record and C.Record(spell) or A and A.Record and A.Record(spell)
		if type(r) ~= "table" or type(r.r) ~= "table" then return nil end
		k, name = { r = {} }, ns.Plain(r.name or C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spell) or "")
		for _, x in ipairs(r.r) do
			if type(x) == "table" and tonumber(x[1]) then k.r[#k.r + 1] = { i = tonumber(x[1]), n = x[2] } end
		end
	end
	local reagents = reagentsOf(k, spell, shop, false) or {}
	if not k.spell then ownMakes(reagents, spell, crafts) end
	return { spell = spell, name = name ~= "" and name or ("#" .. spell), left = crafts, fit = 0, cost = 0, reagents = reagents, opts = opts }
end

-- Its materials, those of what it makes itself among them, each with its
-- ceiling.
local function priceBatch(b, shop)
	leavesOf(b, shop)
	local L, ceilings, vendor = ns.Leveling, b.opts.ceilings or {}, b.opts.vendor or {}
	for _, g in ipairs(b.leaves) do
		if g.line and not g.line.vendor then
			g.from = "plan"
		elseif not g.vendor then
			if vendor[g.i] then
				g.vendor = true
			elseif tonumber(ceilings[g.i]) then
				g.max, g.from = tonumber(ceilings[g.i]), "path"
			elseif not g.line then
				local merchant, value
				if L and L.FromMerchant then merchant, value = L.FromMerchant(g.i) end
				if merchant then
					g.vendor = true
				elseif positive(value) and L and L.Ceiling then
					g.max, g.from = L.Ceiling(value, g.i), "price"
				else
					g.noPrice = true
				end
			end
			if g.vendor then g.price, g.max = merchantPrice(g.i, nil, g.line), nil end
		end
	end
	if #b.reagents == 0 then b.limit = "unknown" end
end

-- Several recipes bought in one go (the shopping list of the profession
-- window, NativeCraft.lua): `recs` = { { spell, crafts, opts } }, each as
-- S.ForRecipe takes it, served in that order from one pool: what is held,
-- what is on sale and the gold count once. The same table as one recipe's,
-- with `batches` and, when more than one is known, `many` (how many; its
-- `batch` is the first that does not fit whole).
-- `opts` (the shopping list, Basket.lua): `left`, the gold there is for
-- them when something before them takes some; `taken`, the units held that
-- are spoken for ({ [item] = units }); `none`, the items the auction house
-- gave no answer for ({ [item] = true }): nothing is bought for their crafts.
function S.ForRecipes(recs, opts)
	local lists = ns.Lists()
	local app = ns.AppData and ns.AppData()
	local shop = {}
	for _, l in ipairs(app and type(lists.shopping) == "table" and lists.shopping or {}) do
		local i = type(l) == "table" and tonumber(l.i)
		if i then shop[i] = shop[i] or l end
	end
	local batches = {}
	for _, rec in ipairs(recs) do batches[#batches + 1] = recipeBatch(rec, lists, app, shop) end
	local first = batches[1]
	if not first then return nil end
	oneWay(batches)
	for _, b in ipairs(batches) do priceBatch(b, shop) end
	-- One ceiling an item: the lowest of the recipes' own.
	local lowest = {}
	for _, b in ipairs(batches) do
		for _, g in ipairs(b.leaves) do
			if g.max and not g.vendor and not (lowest[g.i] and lowest[g.i] <= g.max) then lowest[g.i] = g.max end
		end
	end
	for _, b in ipairs(batches) do
		for _, g in ipairs(b.leaves) do if g.max and not g.vendor then g.max = lowest[g.i] end end
	end
	local spendable, reserve, money = S.Budget(lists)
	if opts and opts.left then spendable = math.max(0, math.min(spendable, opts.left)) end
	local held = S.Holdings()
	if opts and opts.taken then
		local all = held
		held = function(i) return math.max(0, all(i) - num(opts.taken[i])) end
	end
	local free = {}
	for _, b in ipairs(batches) do lacks(b, free, held) end
	local out = { spell = first.spell, name = first.name, crafts = 0, fit = 0, cost = 0, limit = first.limit, short = first.short, batch = first, batches = batches,
		reagents = S.Leaves(first), lines = {}, merchant = {}, why = {}, spendable = spendable, reserve = reserve, money = money }
	local pool = newPool(spendable, held, houseScan(), opts and opts.none)
	local byItem, vendors, lame = {}, {}, nil
	for _, b in ipairs(batches) do
		fit(b, pool)
		out.crafts, out.fit, out.cost = out.crafts + b.left, out.fit + b.fit, out.cost + b.cost
		if b.fit < b.left and not lame then lame = b end
		if b.fit == 0 then out.why[#out.why + 1] = S.WhyNot(b) end
		-- A reagent nothing says is on sale first, as in the plan's lines.
		local ordered = {}
		for _, g in ipairs(b.leaves) do if g.avail == "unknown" then ordered[#ordered + 1] = g end end
		for _, g in ipairs(b.leaves) do if g.avail ~= "unknown" then ordered[#ordered + 1] = g end end
		for _, g in ipairs(ordered) do
			if g.buy > 0 then
				local at = g.vendor and vendors or byItem
				local e = at[g.i]
				if not e then
					e = { kind = "shop", set = true, i = g.i, name = g.name, need = 0, cost = 0, vendor = g.vendor, avail = g.avail,
						max = g.vendor and (g.price or 0) or g.max, from = g.from, uses = {} }
					at[g.i] = e
					local list = g.vendor and out.merchant or out.lines
					list[#list + 1] = e
				elseif e.cv and g.max then
					-- (A line bought as the other essence too: the lower ceiling.)
					e.max = math.min(e.max or g.max, g.max)
				end
				e.need, e.cost = e.need + g.buy, e.cost + g.cost
				e.uses[#e.uses + 1] = { batch = b, n = g.buy }
			end
			S.AddConverted(byItem, out.lines, b, g)
		end
	end
	out.batch = lame or first
	out.limit, out.short = out.batch.limit, out.batch.short
	if #batches > 1 then out.many = #batches end
	return out
end

-- What a set is for, in a few words: «5 × Elixir of X», «3 ricette».
function S.What(r)
	if r.many then return string.format(T("%d ricette", "%d recipes"), r.many) end
	return string.format("%d × %s", r.fit, r.name)
end

-- ---------------------------------------------------------------- words

-- "a, b e c" / "a, b and c", at most `limit` shown then "e altri 2".
local function list(parts, limit)
	limit = limit or #parts
	local shown = {}
	for k = 1, math.min(#parts, limit) do shown[k] = parts[k] end
	local more = #parts - #shown
	if more > 0 then return table.concat(shown, ", ") .. string.format(T(" e altri %d", " and %d more"), more) end
	if #shown <= 1 then return shown[1] or "" end
	return table.concat(shown, ", ", 1, #shown - 1) .. T(" e ", " and ") .. shown[#shown]
end

-- What a batch still needs besides `item`: what is bought for the crafts
-- that fit, or (`missing`) all the plan's crafts still lack. nil: nothing.
function S.Rest(b, item, limit, missing)
	local parts = {}
	for _, g in ipairs(S.Leaves(b)) do
		local n = missing and g.missing or g.buy
		if g.i ~= item and (n or 0) > 0 then
			parts[#parts + 1] = string.format("%d %s", n, g.name) .. (g.vendor and T(" dal mercante", " from a merchant") or "")
		end
		-- (An essence bought as the other one of its tier: that one.)
		if not missing and g.cv and g.cv.n > 0 and g.cv.i ~= item and g.i ~= item then
			parts[#parts + 1] = string.format("%d %s", g.cv.n, S.Name(g.cv.i))
		end
	end
	if #parts == 0 then return nil end
	return list(parts, limit)
end

-- "per 20 Elixir of Greater Firepower" (and the other crafts, or how many).
function S.For(e, long)
	local first = e.uses and e.uses[1]
	if not first then return "" end
	local text = string.format(T("per %d %s", "for %d %s"), first.batch.fit, first.batch.name)
	if #e.uses > 1 then
		if long then
			local more = {}
			for k = 2, #e.uses do more[#more + 1] = string.format("%d %s", e.uses[k].batch.fit, e.uses[k].batch.name) end
			text = text .. T(" e ", " and ") .. list(more)
		elseif #e.uses == 2 then
			text = text .. T(" e un'altra ricetta", " and one more recipe")
		else
			text = text .. string.format(T(" e altre %d ricette", " and %d more recipes"), #e.uses - 1)
		end
	end
	return text
end

-- "servono anche 20 Crystal Vial dal mercante e 60 Fire Oil", or that the
-- rest is held.
function S.Also(e, long)
	local first = e.uses and e.uses[1]
	if not first then return nil end
	local rest = S.Rest(first.batch, e.i, long and 99 or 2)
	return rest and string.format(T("servono anche %s", "also needs %s"), rest) or T("il resto ce l'hai", "you have the rest")
end

-- A purchase in one line: «Compra 60 · per 20 Elixir of Greater Firepower
-- (servono anche 20 Crystal Vial dal mercante e 60 Fire Oil)». `long`
-- (Shift): every craft and every reagent.
function S.BuyText(e, long)
	if not e.set then
		if e.vendor then return string.format(T("Compra %d da un mercante", "Buy %d from a merchant"), e.need) end
		return string.format(T("Compra fino a %d, max %s", "Buy up to %d, max %s"), e.need, ns.Coins(e.max))
	end
	-- (A line bought as the other essence alone says so in place of how
	-- many; one bought both ways, as it is too, says how many first.)
	local both = e.cv and (tonumber(e.need) or 0) > (tonumber(e.cv.n) or 0)
	local head = e.vendor and string.format(T("Compra %d da un mercante · %s", "Buy %d from a merchant · %s"), e.setNeed or e.need, S.For(e, long))
		or (e.cv and not both and (S.ConvertText(e) .. " · " .. S.For(e, long)))
		or string.format(T("Compra %d · %s", "Buy %d · %s"), e.setNeed or e.need, S.For(e, long))
	if e.levelNeed and e.levelNeed > 0 then head = head .. string.format(T(", +%d per salire di professione", ", +%d to level the profession"), e.levelNeed) end
	if both then head = head .. " · " .. S.ConvertText(e) end
	return head .. " (" .. S.Also(e, long) .. ")" .. (S.SureText(e) or "")
end

-- A purchase in the tooltip's head (the whole sentence is S.BuyText, under
-- Shift): «Compra 60, max 15s» (from a merchant: «Compra 20 da un
-- mercante»), what the crafts it is for earn by the plan (their share of
-- each batch's profit: the crafts the sets fit, over the batch), and what
-- it is for in a few words («Per 20 Elixir of Greater Firepower»), or, in
-- amber, to search it first when nothing says how many are on sale.
function S.BuyHead(e)
	local n = tonumber(e.need) or 0
	local colors = ns.Native and ns.Native.COLORS or {}
	local out = { kind = "buy", color = colors.green, line = e }
	if e.vendor then
		out.text = string.format(T("Compra %d da un mercante", "Buy %d from a merchant"), n)
		-- (The auction house's lines say the whole sentence under Shift with
		-- the ceiling; a merchant's here.)
		if e.set then out.detail = S.BuyText(e, true) end
	elseif e.set then
		out.text = string.format(T("Compra %d, max %s", "Buy %d, max %s"), n, ns.Coins(e.max))
	else
		out.text = string.format(T("Compra fino a %d, max %s", "Buy up to %d, max %s"), n, ns.Coins(e.max))
		-- (What your raid nights lack: why now.)
		if e.kind == "raid" or e.kind == "favor" then out.detail = e.why end
	end
	if not e.set then return out end
	local lists = ns.Lists and ns.Lists() or {}
	local gain, seen = 0, {}
	for _, u in ipairs(e.uses or {}) do
		local b = u.batch
		if b and not seen[b.spell] then
			seen[b.spell] = true
			for _, l in ipairs(type(lists.crafts) == "table" and lists.crafts or {}) do
				if tonumber(l.spell) == b.spell and tonumber(l.profit) and num(l.n) > 0 then
					gain = gain + l.profit * num(b.fit) / num(l.n)
				end
			end
		end
	end
	if gain >= 0.5 then out.figure, out.fig = math.floor(gain + 0.5), "gain" end
	local sure = S.SureText(e)
	if sure then
		out.context, out.contextColor = (sure:gsub("^ · ", ""):gsub("^%l", string.upper)), colors.amber
	elseif e.cv then
		-- Bought as the other essence of its tier: what to do with it.
		out.context = S.ConvertText(e) .. " · " .. S.For(e)
	else
		local text = S.For(e)
		if e.levelNeed and e.levelNeed > 0 then text = text .. string.format(T(", +%d per salire di professione", ", +%d to level the profession"), e.levelNeed) end
		out.context = (text:gsub("^%l", string.upper))
	end
	return out
end

-- A reagent nothing says is on sale (no search now, no recent scan): to
-- search before the rest of its set.
function S.SureText(e)
	if e.avail ~= "unknown" then return nil end
	return T(" · cercalo per primo: nessuna scansione recente dice quanti ce ne sono", " · search it first: no recent scan says how many there are")
end

-- Why a batch fits no craft, in one line.
function S.WhyNot(b)
	if b.limit == "scan" then
		return string.format(T("%s: nessuno vende %s sotto il prezzo massimo — non comprare il resto", "%s: no %s within the most to pay — do not buy the rest"), b.name, b.short.name)
	elseif b.limit == "gold" then
		return string.format(T("%s: l'oro non basta per tutti i materiali di una creazione", "%s: your gold does not pay all the materials of one craft"), b.name)
	elseif b.limit == "list" then
		return string.format(T("%s: manca %s e il piano non lo compra — sincronizza", "%s: %s is missing and the plan does not buy it — sync"), b.name, b.short.name)
	elseif b.limit == "price" then
		return string.format(T("%s: nessun prezzo per %s — cercalo alla casa d'aste", "%s: no price for %s — search it at the auction house"), b.name, b.short.name)
	elseif b.limit == "unknown" then
		return string.format(T("%s: reagenti sconosciuti — apri la professione", "%s: reagents unknown — open the profession"), b.name)
	elseif b.limit == "foreign" then
		return T("Il piano è di un altro personaggio: sincronizza nell'app", "The plan is another character's: sync in the app")
	elseif b.limit == "skip" then
		return string.format("%s: %s", b.name, b.skipWhy or "")
	end
	return b.name
end

-- Why a batch fits fewer crafts than asked, in a few words: «3 di 5
-- creazioni: l'oro non basta per le altre». nil when all fit.
function S.FitText(b)
	if not b or b.fit >= b.left then return nil end
	if b.fit == 0 then return S.WhyNot(b) end
	local why
	if b.limit == "gold" then
		why = T("l'oro non basta per le altre", "your gold does not pay the rest")
	elseif b.limit == "scan" then
		why = string.format(T("non ci sono abbastanza %s sotto il prezzo massimo", "not enough %s on sale within the most to pay"), b.short.name)
	else
		why = S.WhyNot(b)
	end
	return string.format(T("%d di %d creazioni: %s", "%d of %d crafts: %s"), b.fit, b.left, why)
end

-- The strip's one line: the first reason, and how many more.
function S.WhyLine(r)
	if #r.why == 0 then return nil end
	return r.why[1] .. (#r.why > 1 and string.format(" (+%d)", #r.why - 1) or "")
end

-- A reagent of the plan the player holds, or one of a batch that fits no
-- craft: «Hai 60 · per 20 Elixir of X: mancano 20 Crystal Vial e 60 Fire
-- Oil», or «Non comprarlo ora: …». nil when the item is neither.
function S.ReagentText(r, item, long)
	local head, why, how = S.ReagentHead(r, item, long)
	if not head then return nil end
	if how == "held" then return why, how end
	return head .. ": " .. why, how
end

-- The same in the tooltip's head: what to do («Tienilo», «Non comprarlo
-- ora») and the rest of the sentence as its context. nil when the item is
-- neither.
function S.ReagentHead(r, item, long)
	local b = S.BatchOf(r, item)
	if not b then return nil end
	local have = S.Holdings()(item)
	if have > 0 then
		local rest = S.Rest(b, item, long and 99 or 2, true)
		local head = string.format(T("Hai %d · per %d %s", "You have %d · for %d %s"), have, b.left, b.name)
		if rest then return T("Tienilo", "Keep it"), head .. string.format(T(": mancano %s", ": still missing %s"), rest), "held" end
		return T("Tienilo", "Keep it"), head .. T(": hai tutti i materiali", ": you have all the materials"), "held"
	end
	if b.fit == 0 then
		local wait = T("Non comprarlo ora", "Do not buy it now")
		if b.limit == "scan" then
			return wait, string.format(T("per %s nessuno vende %s sotto il prezzo massimo", "for %s, no %s within the most to pay"), b.name, b.short.name), "wait"
		elseif b.limit == "gold" then
			return wait, string.format(T("l'oro non basta per tutti i materiali di una creazione di %s", "your gold does not pay all the materials of one craft of %s"), b.name), "wait"
		end
		return wait, S.WhyNot(b), "wait"
	end
	return nil
end

-- The gold behind the suggestions, for the Shift lines.
function S.GoldText(r)
	return string.format(T("Oro %s: %s restano da parte (riserva), puoi spenderne %s; il piano ne usa %s.", "Gold %s: %s stay aside (the reserve), you can spend %s; the plan uses %s."),
		ns.Coins(r.money), ns.Coins(r.reserve), ns.Coins(r.spendable), ns.Coins(r.spent))
end
