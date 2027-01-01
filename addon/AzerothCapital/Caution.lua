-- Azeroth Capital — a craft that stopped paying, said before its materials
-- are bought.
--
-- Prices move between the moment the addon says that a craft pays and the
-- one the player buys what it takes: Black Lotus bought out while the player
-- walks to the auction house turns a flask that brought 2g 67s into one that
-- loses 1g 51s. Every price a search brings (the game's, Auctionator's) is
-- weighed against the crafts said to pay in the last hours: Today's, the
-- recipe looked at in the profession window, those on the shopping list or
-- followed. One that turned into a loss because a
-- price moved, and whose materials are still to buy, is said at once: in
-- the middle of the screen, with a sound, in the chat and in the news.
-- Nothing is stopped: buying stays the player's own click.
--
-- A jump to twice the price or more comes back: of 426 measured on hourly
-- prices of two houses (22 November to 21 December 2026, 300 items each),
-- half of the rise was gone within a day 95 times in 100, and the price was
-- within 30% of the day before's within two days 90 times in 100 (the second
-- price on sale, for two hours at least).

local _, ns = ...
local Q = { said = {} }
ns.Caution = Q

local function T(it, en) return ns.T(it, en) end
local function num(v) return tonumber(v) or 0 end

Q.KEEP = 2 * 3600 -- a craft said to pay longer ago than this is not weighed
Q.AGAIN = 600     -- seconds before the same craft is said again
Q.MIN = 20        -- copper: a smaller turn is not worth a word…
Q.SHARE = 0.03    -- …nor one under this share of what the craft costs
Q.JUMP = 2        -- a material at this many times its price before: a buy-out

-- What a valued craft (Crafting.lua C.Value) rests on, a craft each (`left`:
-- what is still to buy of each material).
local function read(v)
	local out = { at = ns.Now(), crafts = num(v.crafts), profit = num(v.profit), cost = num(v.cost), revenue = num(v.revenue), ask = tonumber(v.ask), out = v.out, name = ns.Plain(v.name or ""), units = {} }
	local crafts = math.max(1, num(v.crafts))
	if crafts > 1 then out.profit, out.cost, out.revenue = out.profit / crafts, out.cost / crafts, out.revenue / crafts end
	local function take(i, unit, left)
		local u = out.units[i]
		if not u then
			u = { left = 0, unit = unit }
			out.units[i] = u
		end
		u.left = u.left + left / crafts
	end
	for _, x in ipairs(v.reagents or {}) do
		if x.make then
			for _, r in ipairs(x.make.r or {}) do
				if r.unit and not r.vendor then take(r.i, r.unit, num(r.per) * num(x.make.crafts)) end
			end
		elseif x.i and x.unit and not x.vendor and x.basis ~= "merchant" then
			take(x.i, x.unit, math.max(0, num(x.n) - num(x.held)))
			out.held = out.held or num(x.held) > 0
		end
	end
	return out
end

-- What moved between two readings of a craft, `was` a gain and `is` a loss:
-- { i (a material still to buy), from, to } or { sale = true, from, to }, the
-- part that weighs the most; nil when nothing is left to buy, the turn is
-- small, or it is not the prices' (materials used up since, or those the
-- player has just bought, worth more now than he paid).
function Q.Cause(was, is)
	local fall = was.profit - is.profit
	if fall < math.max(Q.MIN, Q.SHARE * is.cost) then return nil end
	local best, most, sum, left = nil, 0, 0, 0
	for i, u in pairs(is.units) do
		left = left + u.left
		local old = was.units[i]
		local rise = old and (u.unit - old.unit) * u.left or 0
		if rise > 0 then
			sum = sum + rise
			if rise > most or rise == most and best and best.i and i < best.i then best, most = { i = i, from = old.unit, to = u.unit }, rise end
		end
	end
	if left <= 0 then return nil end
	local drop = was.revenue - is.revenue
	if drop > 0 then
		sum = sum + drop
		if drop > most and was.ask and is.ask and is.ask < was.ask then best = { sale = true, i = is.out, from = was.ask, to = is.ask } end
	end
	if not best or sum < fall / 2 then return nil end
	return best
end

-- The news of it, whole and for the middle of the screen.
function Q.Text(is, cause)
	local loss, name = ns.Coins(math.max(1, math.floor(-is.profit + 0.5))), is.name
	local thing, from, to = ns.Sets.Name(cause.i), ns.Coins(cause.from), ns.Coins(cause.to)
	if cause.sale then
		return string.format(T("Fermati: %s ora si vende a %s (prima %s). Con i materiali di adesso perdi %s a creazione: non comprarli.", "Stop: %s sells at %s now (it was %s). With the materials at today's prices you lose %s a craft: do not buy them."), name, to, from, loss),
			string.format(T("Fermati: %s ora si vende a %s, perdi %s a creazione", "Stop: %s sells at %s now, you lose %s a craft"), name, to, loss)
	end
	local text = string.format(T("Fermati: %s ora costa %s (prima %s). Creare %s ti fa perdere %s a creazione: non comprare i materiali.", "Stop: %s costs %s now (it was %s). Crafting %s loses %s a craft: do not buy the materials."), thing, to, from, name, loss)
	if cause.to >= Q.JUMP * cause.from then text = text .. " " .. T("Un salto così di solito rientra in un giorno o due.", "A jump like this usually comes back within a day or two.") end
	return text, string.format(T("Fermati: %s ora costa %s, %s ti fa perdere %s", "Stop: %s costs %s now, %s loses %s"), thing, to, name, loss)
end

-- A craft's figures as just worked out, to show or after a search: kept,
-- and said when they turned from a gain into a loss since the last time it
-- paid (a turn in two steps, the first too small for a word, is one).
-- `mine`: one the player chose (followed, on the list). `n`: how many are
-- still to make, when known: what the bags hold covers the first ones alone,
-- so at the auction house they are weighed all together. Returns the news'
-- item when it was said.
function Q.Say(spell, v, mine, n)
	if not (spell and type(v) == "table" and tonumber(v.profit) and tonumber(v.cost)) then return nil end
	local was, is, now = Q.said[spell], read(v), ns.Now()
	local there = ns.Scan and ns.Scan.atAuctionHouse
	n = math.max(1, math.floor(tonumber(n) or was and was.n or 1))
	mine = mine and n or was and was.mine or nil -- (as many as he chose)
	n = math.max(n, mine or 1)
	if there and is.held and n ~= is.crafts then
		local all = ns.CraftQueue.Value(spell, nil, n)
		if all and tonumber(all.profit) and tonumber(all.cost) then is = read(all) end
	end
	local paid = was and (was.profit > 0 and was or was.paid) or nil
	if paid and now - paid.at > Q.KEEP then paid = nil end
	is.n, is.mine, is.told = n, mine, was and was.told or nil
	Q.said[spell] = is
	if is.profit > 0 then return nil end
	is.paid = paid
	if not (paid and there and is.profit < 0) then return nil end
	local cause = Q.Cause(paid, is)
	if not cause or is.told and now - is.told < Q.AGAIN then return nil end
	is.told, is.cause, is.paid = now, cause, nil
	local text, short = Q.Text(is, cause)
	return ns.Notify and ns.Notify("alert", text, { key = "stop:" .. tostring(spell), action = "production", urgent = true, sound = ns.db and ns.db.settings.alertSound ~= false, short = short })
end

-- Weighs again the crafts said to pay that take or make one of `ids` (a set;
-- nil: after a whole scan, those the player chose alone).
function Q.Weigh(ids)
	local C, now = ns.CraftQueue, ns.Now()
	if not (C and C.Value and ns.db) then return 0 end
	local list, memo, n = {}, {}, 0
	for spell, e in pairs(Q.said) do
		if now - e.at > Q.KEEP then
			Q.said[spell] = nil
		elseif e.profit > 0 or e.paid then
			local hit = ids == nil and e.mine or ids and ids[e.out]
			for i in pairs(ids and not hit and e.units or {}) do if ids[i] then hit = true break end end
			if hit then list[#list + 1] = spell end
		end
	end
	table.sort(list, function(a, b) return tostring(a) < tostring(b) end)
	for _, spell in ipairs(list) do
		local ok, v = pcall(C.Value, spell, memo, Q.said[spell].n)
		if ok and v then
			n = n + 1
			Q.Say(spell, v)
		end
	end
	return n
end

-- The prices a search just brought (Scan.lua): a run of answers (a list's
-- lines, a browse's pages) is weighed once, a moment after the last.
local waiting, all = {}, false
local function weigh()
	local ids, whole = waiting, all
	waiting, all = {}, false
	if whole then Q.Weigh(nil) end
	if next(ids) then Q.Weigh(ids) end
end
function Q.Moved(ids)
	if next(Q.said) == nil then return end
	if ids == nil then all = true end
	for id in pairs(ids or {}) do waiting[id] = true end
	ns.Debounce("caution", 0.3, weigh)
end

-- What `v`'s crafts lose each, and whether that is gold (`true`), or what the
-- materials held would bring over crafting (they are worth more now than
-- when they were bought: crafting still brings more than what is left to buy
-- costs). The crafts the bags already cover are not what the buying is for.
function Q.Loss(v)
	local profit = type(v) == "table" and tonumber(v.cost) and tonumber(v.profit)
	if not profit or profit >= 0 then return nil end
	local crafts, covered, toBuy = math.max(1, num(v.crafts)), nil, 0
	for _, x in ipairs(v.reagents or {}) do
		local n, held = num(x.n), num(x.held)
		if n > 0 and not (x.vendor or x.basis == "merchant") then covered = math.min(covered or crafts, math.floor(held * crafts / n)) end
		toBuy = toBuy + num(x.total) - num(x.heldUnit) * held
	end
	return -profit / crafts, (crafts - (covered or 0)) * num(v.revenue) / crafts < toBuy
end

-- What buying the materials of a recipe set (NativeCraft.lua K.Remembered's:
-- one recipe, or `recipes`) loses at the prices of now, in one line; nil when
-- each pays or nothing tells, and for the path to 300, whose crafts are for
-- the skill.
function Q.LossText(rec)
	local C = ns.CraftQueue
	if type(rec) ~= "table" or rec.follow or not (C and C.Value) then return nil end
	local out, several = {}, type(rec.recipes) == "table" and #rec.recipes > 1
	for _, x in ipairs(type(rec.recipes) == "table" and rec.recipes or { rec, }) do
		local spell, n = tonumber(x.spell), math.max(1, math.floor(num(x.crafts)))
		if spell and x.from ~= "path" then
			local function work() return C.Value(spell, nil, n) or false end
			local v = ns.Memo and ns.Memo("caution:" .. spell .. ":" .. n, work) or not ns.Memo and work()
			local lost, gold = Q.Loss(v)
			if lost then
				local loss, name = ns.Coins(math.max(1, math.floor(lost + 0.5))), ns.Plain(v.name or "")
				if several then
					out[#out + 1] = string.format(gold and T("%s ti fa perdere %s a creazione", "%s loses %s a craft")
						or T("%s rende %s a creazione in meno che rivendere i materiali che hai", "%s brings %s a craft less than selling the materials you hold"), name, loss)
				else
					out[#out + 1] = string.format(gold and T("Ai prezzi di adesso perdi %s a creazione", "At today's prices you lose %s a craft")
						or T("Rivendere i materiali che hai rende %s a creazione in più che creare", "Selling the materials you hold brings %s a craft more than crafting"), loss)
				end
			end
		end
	end
	return out[1] and table.concat(out, " · ") .. "." or nil
end

-- What the player chose to craft (on the shopping list, followed), read as
-- the auction house opens: its prices before any search of this visit. (The
-- app's plan has the most to pay on each of its lines.)
function Q.Chosen()
	local K, F, C = ns.NativeCraft, ns.Follow, ns.CraftQueue
	if not (C and C.Value and ns.db) then return 0 end
	local spells = {}
	local function take(spell, n) if spell then spells[spell] = math.max(spells[spell] or 1, math.floor(num(n))) end end
	local rec = K and K.Remembered and K.Remembered()
	for _, x in ipairs(rec and (rec.recipes or { rec, }) or {}) do take(x.spell, x.crafts) end
	local kind, f = nil, nil
	if F and F.Get then kind, f = F.Get() end
	for _, x in ipairs(kind == "craft" and f.r or {}) do take(x.s, num(x.n) - num(x.made)) end
	local memo, n = {}, 0
	for spell, crafts in pairs(spells) do
		local ok, v = pcall(C.Value, spell, memo, crafts)
		if ok and v then
			n = n + 1
			Q.Say(spell, v, true, crafts)
		end
	end
	return n
end

ns.On("AUCTION_HOUSE_SHOW", function() ns.Safe(Q.Chosen) end)
