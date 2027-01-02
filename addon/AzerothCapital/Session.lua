-- Azeroth Capital — "Prossimo passo" / "Next step": the one guide. What
-- to do now in plain words, one line, with one button that does it: where
-- the step happens, the errand itself (collect the mail, take from the
-- bank, buy the merchant reagents) or the craft at the profession window;
-- elsewhere, the way there (TomTom or the map pin to the nearest place
-- known), or a secure button that opens the profession. Where the player
-- stands (or with the app's plan, or when nothing better is found) it is
-- the one action at the top of the terminal's Today tab (Home.lua H.Hero,
-- Terminal.lua), which the minimap button's click and /ac today open, and
-- of the next-step bar (Hud.lua); the minimap's tooltip says it too.
--
-- The order: new data from the app > the mail (what your auctions brought
-- while away) > the first step of the app's plan of the day (while its data
-- is fresh: one source for the next step, the line the app ranks first, in
-- its words) > the prices when they are old > buy what the plan needs >
-- merchant reagents > the bank > craft (the plan, the stock for the reset,
-- the path) > sell (the bags, the reset's lot of today) > undercuts > what
-- costs gold (a path's materials, a rank, a recipe): never before what
-- earns > a profession never opened, a goal to choose > all done, only
-- when something was done. Without the app, or with its data older than
-- STALE_HOURS, the addon's own order alone.
--
-- The Next step key (Bindings.xml, /click AzerothCapitalNextButton) works
-- on the game's own windows (ns.NextAction): at the auction house it
-- searches the next line of the list, writes the quantity, puts the next
-- thing to sell in the sell window; at a profession it picks the next
-- planned recipe. Every press is one action of the player's, as
-- Blizzard's rules ask; nothing runs on its own. The day's plan goes in the
-- news feed at login (News.lua).

local _, ns = ...
local S = {}
ns.Session = S

local GREY = "|cffb3a998"
local GREEN = "|cff3cc48f"
local ORANGE = "|cffff9030"
-- Beyond this many hours the app's prices are called old.
local STALE_HOURS = 12

local function positive(v)
	return type(v) == "number" and v == v and v > 0 and v < 1e15
end

local function bagCount(itemID)
	return (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID, false)) or 0
end

-- The bags and the bank together (the game's own count).
local function heldCount(itemID)
	return (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID, true)) or bagCount(itemID)
end

local function inCombat()
	return InCombatLockdown and InCombatLockdown() or false
end

-- Without the app the prices are those of the last scan: past this many
-- hours they say no more what to buy, craft or post today.
S.OLD_HOURS = 12

-- How old the prices are, in words, when the steps that rest on them must
-- wait for a visit to the auction house (which reads them again): the last
-- scan past S.OLD_HOURS («prezzi di 10 giorni fa»), or the usual prices
-- that come with the addon, never today's. nil while they are fresh, with
-- the app's (which says its own age), with Auctionator's (it keeps them
-- itself), or with none.
function S.OldPrices()
	if ns.AppData() then return nil end
	local Sc = ns.Scan
	local scan = Sc and Sc.ForHouse and Sc.ForHouse(Sc.Market())
	local at = scan and tonumber(scan.at)
	if not at then
		local W = ns.Welcome
		return W and W.Prices and W.Prices() == "pack" and ns.T("prezzi soliti, non di oggi", "usual prices, not today's") or nil
	end
	local hours = (ns.Now() - at) / 3600
	if hours <= S.OLD_HOURS then return nil end
	if hours < 48 then return string.format(ns.T("prezzi di %d ore fa", "prices from %d hours ago"), math.floor(hours)) end
	return string.format(ns.T("prezzi di %d giorni fa", "prices from %d days ago"), math.floor(hours / 24))
end

-- Whether opening the auction house comes before everything else: the last
-- scan of this market is over a day old (S.READ_HOURS; or only the usual
-- prices are known), an auction house of it is on the map the character
-- stands on (or its window is open), and the game allows a scan now. A few
-- seconds, and the next step is worked out on today's prices. In words how
-- old they are; nil otherwise.
S.READ_HOURS = 24
function S.PricesFirst()
	local old, Sc, H = S.OldPrices(), ns.Scan, ns.Home
	if not (old and Sc and Sc.Wait and H and H.Reach) then return nil end
	local scan = Sc.ForHouse and Sc.ForHouse(Sc.Market())
	local at = scan and tonumber(scan.at)
	if at and ns.Now() - at <= S.READ_HOURS * 3600 then return nil end
	if S.at == "auction" then return (Sc.running or Sc.Wait() <= 0) and old or nil end
	if S.at or Sc.Wait() > 0 or H.Reach("auction", nil, nil, H.CurrentMap()) ~= "near" then return nil end
	return old
end

-- What waits at the mailbox, in one line: auctions the game said sold and
-- not collected yet, auctions whose time is over (nothing says whether
-- they sold: «up to»), auctions cancelled (their goods, to post again),
-- else the mail the game reports. «3 delle tue aste sono finite, fino a 1g
-- 14s: ritira alla cassetta». Second value: how many are known sold or
-- cancelled. nil when there is nothing.
function S.WaitingText()
	local A = ns.Auctions
	local w = A and A.Waiting and A.Waiting()
	local e = not S.mailSeen and A and A.EndedAway and A.EndedAway() or nil
	local sold, gold = type(w) == "table" and tonumber(w.n) or 0, type(w) == "table" and tonumber(w.gold) or 0
	-- (Of a stack that sold in part `gold` counts the one unit that is sure.)
	local most = type(w) == "table" and tonumber(w.upTo) or gold
	local ended, upTo = type(e) == "table" and tonumber(e.n) or 0, type(e) == "table" and tonumber(e.upTo) or 0
	local parts = {}
	-- (A figure only when there is one: a post's price can be unknown.)
	if sold > 0 then
		parts[1] = string.format(sold == 1 and ns.T("%d delle tue aste è venduta", "%d of your auctions has sold") or ns.T("%d delle tue aste sono vendute", "%d of your auctions have sold"), sold)
			.. (most > gold and string.format(ns.T(", fino a %s", ", up to %s"), ns.Coins(most)) or gold > 0 and (", " .. ns.Coins(gold)) or "")
	end
	if ended > 0 then
		local one, words = ended == 1
		if sold > 0 then
			words = one and ns.T("%d è finita", "%d has ended") or ns.T("%d sono finite", "%d have ended")
		else
			words = one and ns.T("%d delle tue aste è finita", "%d of your auctions has ended") or ns.T("%d delle tue aste sono finite", "%d of your auctions have ended")
		end
		parts[#parts + 1] = string.format(words, ended) .. (upTo > 0 and string.format(ns.T(", fino a %s", ", up to %s"), ns.Coins(upTo)) or "")
	end
	local back = A and A.Cancelled and tonumber((A.Cancelled())) or 0
	if back > 0 then
		local words = back == 1 and ns.T("1 asta annullata", "1 cancelled auction") or string.format(ns.T("%d aste annullate", "%d cancelled auctions"), back)
		if #parts == 0 then return string.format(ns.T("%s: ritira alla cassetta, poi rimetti in vendita", "%s: collect at the mailbox, then post again"), words), back end
		parts[#parts + 1] = words
	end
	if #parts > 0 then return string.format(ns.T("%s: ritira alla cassetta", "%s: collect at the mailbox"), table.concat(parts, "; ")), sold + back end
	if HasNewMail and HasNewMail() then return ns.T("Hai posta da ritirare alla cassetta", "You have mail to collect at a mailbox"), 0 end
	return nil
end
-- What waits on the player's other characters, one line each: «Bram: 3 aste
-- vendute, 12g · 2 finite, fino a 3g · di nuovo pronto: Transmute: Iron to
-- Gold». It is what the addon last saw of them.
function S.OtherLines()
	local out = {}
	-- What each of them still has to buy and this one holds (Alts.lua).
	local wants = ns.Alts and ns.Alts.Wanted() or {}
	local said = {}
	for _, x in ipairs(ns.Auctions and ns.Auctions.Others and ns.Auctions.Others() or {}) do
		local parts = {}
		if x.sold > 0 then
			parts[1] = string.format(x.sold == 1 and ns.T("%d asta venduta", "%d auction sold") or ns.T("%d aste vendute", "%d auctions sold"), x.sold)
				.. (x.soldUpTo > x.gold and string.format(ns.T(", fino a %s", ", up to %s"), ns.Coins(x.soldUpTo)) or x.gold > 0 and (", " .. ns.Coins(x.gold)) or "")
		end
		if x.ended > 0 then
			parts[#parts + 1] = string.format(x.ended == 1 and ns.T("%d asta finita", "%d auction ended") or ns.T("%d aste finite", "%d auctions ended"), x.ended)
				.. (x.upTo > 0 and string.format(ns.T(", fino a %s", ", up to %s"), ns.Coins(x.upTo)) or "")
		end
		local names = {}
		for _, spell in ipairs(x.ready) do
			local name = (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(spell)) or (GetSpellInfo and (GetSpellInfo(spell)))
			if type(name) == "string" and name ~= "" and #names < 2 then names[#names + 1] = ns.Plain(name) end
		end
		if names[1] then parts[#parts + 1] = string.format(ns.T("di nuovo pronto: %s", "ready again: %s"), table.concat(names, ", ")) end
		for _, w in ipairs(wants) do
			if w.name == x.name and not said[w] then
				said[w] = true
				parts[#parts + 1] = ns.Alts.WantedText(w)
			end
		end
		if parts[1] then out[#out + 1] = ns.Plain(x.name) .. ": " .. table.concat(parts, " · ") end
	end
	for _, w in ipairs(wants) do
		if not said[w] then out[#out + 1] = ns.Plain(w.name) .. ": " .. ns.Alts.WantedText(w) end
	end
	return out
end

-- The mailbox was opened and closed this session: what had ended before is
-- known, and is not said again.
ns.On("MAIL_CLOSED", function() S.mailSeen = true end)

-- The gold at login, for the session's change.
function S.Start()
	S.startMoney = GetMoney and GetMoney() or nil
end

-- "+1g 20s", "-35s" (nil before the session started).
function S.SessionGold()
	if not (S.startMoney and GetMoney) then return nil end
	local delta = GetMoney() - S.startMoney
	if delta == 0 then return nil end
	return (delta > 0 and "+" or "-") .. ns.Money(math.abs(delta))
end

-- "1 materiale" / "3 materiali", "1 material" / "3 materials".
local function count(n, it1, itN, en1, enN)
	return n .. " " .. (n == 1 and ns.T(it1, en1) or ns.T(itN, enN))
end

-- Your auctions with someone selling for less: «2 tue aste hanno qualcuno
-- sotto di te» ("superata" is the game's word for an outbid bid).
function S.UndercutWords(n)
	if n == 1 then return ns.T("1 tua asta ha qualcuno sotto di te", "1 auction of yours is undercut") end
	return string.format(ns.T("%d tue aste hanno qualcuno sotto di te", "%d auctions of yours are undercut"), n)
end

-- How old the app's prices are, in hours (nil without them): its lists
-- are worked out on them.
function S.DataAgeHours()
	local at = ns.AppPriced(ns.AppFile())
	if not at then return nil end
	return math.max(0, (ns.Now() - at) / 3600)
end

-- ------------------------------------------------------- where you stand

-- Where the player stands, from the game's own window events. Several
-- windows can be open at once (the profession beside the auction house):
-- the last one opened that is still open counts.
S.at = nil
local opened = {}
local function settle()
	S.at = opened[#opened]
end
for place, events in pairs({
	auction = { "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED" },
	craft = { "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE" },
	mail = { "MAIL_SHOW", "MAIL_CLOSED" },
	merchant = { "MERCHANT_SHOW", "MERCHANT_CLOSED" },
	bank = { "BANKFRAME_OPENED", "BANKFRAME_CLOSED" },
}) do
	ns.On(events[1], function()
		for i = #opened, 1, -1 do if opened[i] == place then table.remove(opened, i) end end
		opened[#opened + 1] = place
		settle()
	end)
	ns.On(events[2], function()
		for i = #opened, 1, -1 do if opened[i] == place then table.remove(opened, i) end end
		settle()
	end)
end

-- The same, with nothing to do in the profession's window: one opened beside
-- the auction house (or a merchant's) does not take the player away from it.
function S.Where()
	return S.at == "craft" and opened[#opened - 1] or S.at
end

-- Whether a place is an auction house of the market the figures are of: the
-- app's, else the one the character is at or belongs to.
function S.SameHouse(p)
	local d = ns.AppData()
	local market = d and type(d.market) == "string" and d.market or ns.Scan and ns.Scan.Market and ns.Scan.Market()
	return (type(market) == "string" and market:match("(%a+)$") == "neutral") == (p.h == "neutral")
end

-- The nearest place known of a kind ("auction", "mail", "bank",
-- "merchant", "trainer"); a merchant who sells `item` when given; for the
-- auction house, the one whose prices the figures are of first
-- (Blackwater's, opened once and nearer, is another market's), or one of
-- `house` alone when it is given.
function S.PlaceFor(kind, item, house)
	local P = ns.Places
	if not (P and P.Find) then return nil end
	local list = P.Find(kind)
	if kind == "merchant" and item then
		for _, p in ipairs(list) do
			local m = p.id and ns.db and type(ns.db.merchants) == "table" and ns.db.merchants[p.id]
			for _, it in ipairs(type(m) == "table" and type(m.items) == "table" and m.items or {}) do
				if it.i == item then return p end
			end
		end
		return nil
	end
	if kind == "auction" and house then
		for _, p in ipairs(list) do if (p.h == "neutral") == (house == "neutral") then return p end end
		return nil
	elseif kind == "auction" then
		for _, p in ipairs(list) do if S.SameHouse(p) then return p end end
	end
	return list[1]
end

-- A profession of this character as the game names it (what its secure
-- button casts), from any name of it (either language) or its key.
function S.ProfessionName(name)
	local slug = ns.ProfessionSlug and ns.ProfessionSlug(name) or name
	if not (slug and GetProfessions and GetProfessionInfo) then return nil end
	for _, index in pairs({ GetProfessions() }) do
		local own = index and GetProfessionInfo(index)
		if own and ns.ProfessionSlug(own) == slug then return own end
	end
	return nil
end

-- The profession whose window is open, and its skill.
local function openProfession()
	local info = ns.OpenProfession()
	if not info then return nil end
	return info.professionName, tonumber(info.skillLevel), tonumber(info.maxSkillLevel)
end

local function sameProfession(a, b)
	return a and b and (a == b or (ns.ProfessionSlug(a) ~= nil and ns.ProfessionSlug(a) == ns.ProfessionSlug(b)))
end

-- ----------------------------------------------------------------- tasks

-- The planned craft to make now at the open profession window: the one
-- the Next line's button crafted last when the bags still allow it, else
-- the first that can be made. Reads only.
local function plannedHere()
	local C = ns.CraftQueue
	local entries = C.Entries()
	local chosen = entries[C.selected]
	if chosen and math.min(chosen.n, chosen.craftable) > 0 then return chosen, C.selected end
	for idx, e in ipairs(entries) do
		if math.min(e.n, e.craftable) > 0 then return e, idx end
	end
	return nil
end

local function inBags(id) return (C_Item and C_Item.GetItemCount and tonumber(C_Item.GetItemCount(id, false))) or 0 end

-- ------------------------------------------ is a step still to do, for how many

-- The house the app's lists are for («horde», «neutral») when the character
-- is at another one: nothing of them is bought or posted here. nil at that
-- house, and without the app.
function S.Elsewhere()
	local Q = ns.Queue
	if not (Q and Q.HouseMatches) then return nil end
	local matches, exported, here = Q.HouseMatches()
	return not matches and exported and here and exported or nil
end

-- A step's words with the house it is done at, when that is another one.
function S.AtHouse(text, house)
	if not house then return text end
	return text .. string.format(ns.T(" · casa d'aste: %s", " · auction house: %s"), ns.Queue.HouseName(house))
end

-- How many of `n` crafts of a line of the plan are still to make: less those
-- made since (Crafting.lua C.Done), none while the cooldown runs. Second
-- value: why none.
function S.CraftLeft(spell, n)
	local C, H, c = ns.CraftQueue, ns.Home, ns.Char and ns.Char()
	local left = math.max(0, (tonumber(n) or 0) - (C and C.Done and C.Done(spell) or 0))
	if left <= 0 then return 0, "done" end
	-- (Asked for each craft at each tooltip: only with a cooldown recorded.)
	if type(c) == "table" and type(c.cooldowns) == "table" and next(c.cooldowns) and H and H.Cooldown and select(2, H.Cooldown(spell)) then return 0, "cooldown" end
	return left
end

-- How many of the `n` units of a line to sell are still to post, of those in
-- the bags and the bank (`n` nil: all of them): less what was posted since
-- the plan (`posted`, else AuctionQueue.lua Q.PostedSince), never what was
-- bought to disenchant, what the player keeps, what a profession never read
-- may need, nor what the path to 300 would buy again. Second value: why none.
function S.SellLeft(item, n, posted)
	local Q, N2, D = ns.Queue, ns.Native, ns.Disenchant
	local held = heldCount(item)
	if held <= 0 then return 0, "done" end
	if not posted then posted = Q and Q.PostedSince and Q.PostedSince() or {} end
	local left = n and n > 0 and math.min(held, n - (posted[item] or 0)) or held
	if left <= 0 then return 0, "done" end
	if (D and D.Held and D.Held() or {})[item] or (Q and Q.Kept and Q.Kept(item)) or (N2 and N2.UnreadFor and N2.UnreadFor(item)) then return 0, "kept" end
	left = math.min(left, Q and Q.Spare and Q.Spare(item, held) or left)
	if left <= 0 then return 0, "kept" end
	return left
end

-- Of `left` crafts, those that can be made now and where their next move is:
-- the auction house or a merchant for what is still to buy (as many whole
-- sets as Sets.lua finds on sale and the gold pays), the bank or the mail for
-- what waits there, the profession. The same values as S.StillToDo.
local function craftNow(spell, left, buys, away)
	local ready = ns.CraftQueue and ns.CraftQueue.Craftable(spell)
	if ready and ready >= left then return left, nil, "craft" end
	local sets, batch = ns.AppData() and ns.Sets and ns.Sets.Current(), nil
	for _, b in ipairs(sets and sets.batches or {}) do if b.spell == spell then batch = b end end
	-- (Its reagents not known: as the app says it.)
	if not batch or batch.limit == "unknown" then return left, nil, buys and "auction" or "craft", buys and away or nil end
	if batch.fit <= 0 then
		if away then return left, nil, "auction", away end
		return 0, batch.limit == "gold" and "gold" or "gone"
	end
	local n, merchant, bank = math.min(left, batch.fit), nil, nil
	for _, g in ipairs(ns.Sets.Leaves(batch)) do
		if g.cv or (g.buy > 0 and not g.vendor) then return n, nil, "auction", away end
		if g.buy > 0 then merchant = merchant or g.i end
		if bagCount(g.i) < (tonumber(g.per) or 1) and heldCount(g.i) > bagCount(g.i) then bank = true end
	end
	if merchant then return n, nil, "merchant", nil, merchant end
	if (ready or 0) > 0 then return math.min(n, ready), nil, "craft" end
	if bank then return n, nil, "bank" end
	-- (A material it makes first, or the purchases still in the mail.)
	for _, p in ipairs(ns.Sets.Pieces and ns.Sets.Pieces() or {}) do
		if p.of[spell] and p.craftable > 0 then return n, nil, "craft" end
	end
	return n, nil, ready and "mail" or "craft"
end

-- The one answer to «is this step still to do, here and now, and for how
-- many?», for a line of the app's plan (its `today.first`, { k, i, s, n, g }),
-- by the lists that show the same line elsewhere: the crafts made and what
-- their sets lack, the list over the auction house's search, the units
-- posted, the merchant's goods. Returns the units (0: none), why none
-- («done», «gone»: no more there at that price, «gold»: the gold does not pay
-- one, «cooldown», «kept»), the place of its next move, the house when it is
-- not the one the character is at, and the item to get at that place when it
-- is not the line's. nil when the line says no number.
function S.StillToDo(f)
	local n, item, spell = tonumber(f.n) or 0, tonumber(f.i), tonumber(f.s)
	local Q, lists, away = ns.Queue, ns.Lists(), S.Elsewhere()
	local bought = item and Q and Q.KeptLedger and Q.KeptLedger().bought[item] or 0
	if f.k == "sell" and item then
		local left, why = S.SellLeft(item, n)
		if left <= 0 then return 0, why end
		if bagCount(item) <= 0 then return left, nil, "bank" end
		if away then return left, nil, "auction", away end
		-- (As many as the gold pays the deposit of, at the plan's price.)
		for _, l in ipairs(ns.Guard and lists.posts or {}) do
			if l.i == item and positive(l.normal) then
				local here = math.min(left, bagCount(item))
				local paid = ns.Guard.DepositsPaid({ { i = item, need = here, normal = l.normal } })[1]
				if not paid then return 0, "gold" end
				if paid.need < here then left = paid.need end
				break
			end
		end
		return left, nil, "auction"
	end
	if n <= 0 then return nil end
	if (f.k == "craft" or f.k == "cooldown") and spell and spell > 0 then
		local left, why = S.CraftLeft(spell, n)
		if left <= 0 then return 0, why end
		return craftNow(spell, left, positive(tonumber(f.g)), away)
	elseif f.k == "resale" and item then
		for _, o in ipairs(ns.Resale and ns.Resale.List() or {}) do
			if o.i == item then
				if o.short then return 0, "gold" end
				return math.min(n, tonumber(o.n) or n), nil, "merchant"
			end
		end
		-- (On the app's list and not on the one it leaves: bought.)
		for _, l in ipairs(type(lists.resales) == "table" and lists.resales or {}) do
			if type(l) == "table" and tonumber(l.i) == item then return 0, "done" end
		end
		if bagCount(item) >= n then return 0, "done" end
		return n - bagCount(item), nil, "merchant"
	elseif (f.k == "flip" or f.k == "disenchant" or f.k == "carry") and item then
		local left = n - bought
		if left <= 0 then return 0, "done" end
		local asks, carried = {}, {}
		if Q and Q.DealAsks then asks, carried = Q.DealAsks() end
		if f.k == "carry" then
			local _, _, here = Q.HouseMatches()
			for _, l in ipairs(type(lists.carry) == "table" and lists.carry or {}) do
				if l.i == item and l.at then
					if l.at ~= here then return left, nil, "auction", l.at end
					if not carried[item] then return 0, "gold" end
					return math.min(left, carried[item]), nil, "auction"
				end
			end
		elseif not away and type(lists.deals or (ns.AppData() or {}).deals) == "table" then
			local a = asks[item]
			if not a then return 0, "gone" end
			if a.ask <= 0 then return 0, a.n > 0 and "gold" or "done" end
			return math.min(left, a.ask), nil, "auction"
		end
		return left, nil, "auction", away
	end
	return n
end

-- The crafts the bags allow now, in the guide's order: the plan's (the
-- most profitable first), the stock for the reset's, then a path's
-- stretch, or the recipe it asks to learn first. Each { spell, n, name,
-- prof, kind }; a recipe to learn: { kind = "learn", title, place, item }.
function S.Crafts()
	local out = {}
	local C = ns.CraftQueue
	if not C then return out end
	local lists = ns.Lists()
	local reset = ns.Never and ns.Never.ResetLines() or {}
	local planned = {}
	local plan = {}
	for _, line in ipairs(lists.crafts or {}) do
		planned[line.spell] = true
		local sch = ns.db.schematics and ns.db.schematics[line.spell]
		local can = math.min((S.CraftLeft(line.spell, line.n)), C.Craftable(line.spell) or 0)
		if can > 0 and sch then
			plan[#plan + 1] = { kind = "plan", spell = line.spell, n = can, name = ns.Plain(line.name or sch.name or ""), prof = sch.prof, profit = tonumber(line.profit) or 0,
				outlet = line.outlet, by = line.by }
		end
	end
	table.sort(plan, function(a, b) return a.profit > b.profit end)
	-- What they have made first (Sets.lua S.Pieces), before them.
	for _, p in ipairs(#(lists.crafts or {}) > 0 and ns.Sets and ns.Sets.Pieces() or {}) do
		local ours = false
		for spell in pairs(p.of) do ours = ours or planned[spell] end
		local can = ours and math.min(p.n, p.craftable) or 0
		if can > 0 then out[#out + 1] = { kind = "plan", spell = p.spell, n = can, name = p.name, prof = p.prof, profit = 0, first = true } end
	end
	for _, k in ipairs(plan) do out[#out + 1] = k end
	-- The stock for the reset: what is still to make of it.
	for _, l in ipairs(reset) do
		local spell = tonumber(l.spell)
		local sch = spell and ns.db.schematics and ns.db.schematics[spell]
		if spell and spell > 0 and sch and not planned[spell] then
			local can = math.min((S.CraftLeft(spell, l.n)), C.Craftable(spell) or 0)
			if can > 0 then out[#out + 1] = { kind = "reset", spell = spell, n = can, name = ns.Plain(l.name or sch.name or ""), prof = sch.prof } end
		end
	end
	-- Without the app, or with nothing of its plan left to craft: the recipe
	-- that pays most and the bags allow, whatever its profession, as many as
	-- Today would make (Home.lua H.CraftCount; none while its cooldown runs),
	-- at a price to count on, and of those that share a cooldown the best.
	if #out == 0 and not (ns.Guard.ForeignHouse and ns.Guard.ForeignHouse()) and ns.Terminal and ns.Terminal.Recipes then
		local Ho = ns.Home
		for _, v in ipairs(ns.Terminal.Recipes(nil, true)) do
			-- (With what it makes itself made of what the bags hold.)
			local can = v.craftable or 0
			if v.looks and Ho then can = math.max(can, C.Allows(v, inBags, Ho.CRAFT_CAP)) end
			if can > 0 and not planned[v.spell] and not (Ho and Ho.Sure and not (Ho.Sure(v) and Ho.Turn(v.spell))) then
				local n = Ho and Ho.CraftCount and (Ho.Pays(v, math.min(can, (Ho.CraftCount(v, Ho.Made()))))) or can
				if n > 0 then
					local sch = ns.db.schematics and ns.db.schematics[v.spell]
					for _, p in ipairs(v.looks and ns.Sets and select(2, ns.Sets.Takes(v.spell, n, nil, inBags)) or {}) do
						if p.craftable > 0 then out[#out + 1] = { kind = "profit", spell = p.spell, n = math.min(p.n, p.craftable), name = p.name, prof = p.prof, first = true } end
					end
					n = math.min(n, v.craftable or 0)
					if n > 0 then out[#out + 1] = { kind = "profit", spell = v.spell, n = n, name = ns.Plain(v.name or ""), prof = sch and sch.prof } end
					break
				end
			end
		end
	end
	-- The path to 300 of each profession: its current stretch, as many as
	-- the bags allow; or the rank to learn first.
	local c = ns.Char and ns.Char()
	local openName, openSkill, openMax = openProfession()
	for _, p in ipairs(type(c) == "table" and type(c.professions) == "table" and c.professions or {}) do
		local skill, max = tonumber(p.rank) or 0, tonumber(p.max) or 0
		if C.open and sameProfession(openName, p.name) and openSkill then skill, max = openSkill, openMax or max end
		local step = C.PathStep and C.PathStep(p.name, skill, max)
		if step and step.rank then
			local x, Tr = step.rank.step, ns.Trainer
			out[#out + 1] = { kind = "rank", title = ns.Leveling.RankTitle(x), prof = p.name, spot = ns.Leveling.RankPlace(step.slug, x),
				cost = tonumber(x.fee) or Tr and Tr.RankFee and Tr.RankFee(step.slug, { key = x.rank, cap = x.b, level = x.lv, from = x.fs }, max) or nil }
		elseif step and step.known and not step.enchant and step.n > 0 then
			-- The same recipe already on the list (it pays and it levels):
			-- one line, as many as the larger of the two asks.
			local twin
			for _, e in ipairs(out) do
				if e.spell and e.spell == step.spell then twin = e break end
			end
			if twin then
				twin.n = math.max(tonumber(twin.n) or 0, step.n)
				twin.levels = true
			else
				out[#out + 1] = { kind = "path", spell = step.spell, n = step.n, name = step.name, prof = p.name }
			end
		elseif step and (step.part or not step.known and step.learn) and ns.Leveling and ns.Leveling.LearnTitle then
			-- The path's next recipe is still to learn, or that of a
			-- material it makes on the way: that comes first.
			local row = not step.known and step.learn and step.row or step.part
			local learn = row.learn
			local title = ns.Leveling.LearnTitle(row)
			local inBags = learn.item and (tonumber(learn.have) or 0) > 0
			if title then
				out[#out + 1] = { kind = "learn", title = title, prof = p.name, item = learn.item, cost = not inBags and tonumber(learn.cost) or nil, spot = ns.Leveling.LearnPlace(row, step.slug),
					place = not inBags and (learn.how == "vendor" and "merchant" or learn.how == "auction" and "auction" or "trainer") or nil }
			end
		end
	end
	return out
end

-- The first step of the app's plan of the day (its `today.first`: the
-- line the app ranks first, { k, i, s, n, g, v, t }), while the app's data
-- is fresh and there is still some of it to do (S.StillToDo): the units
-- left, with their share of the gain, and where (`place`, `house`, `need`);
-- nil without the app, with data older than STALE_HOURS, or with nothing
-- to do.
function S.PlanStep()
	local d = ns.AppData()
	local age = d and S.DataAgeHours()
	if not age or age > STALE_HOURS then return nil end
	local today = ns.Lists().today
	local f = type(today) == "table" and type(today.first) == "table" and today.first or nil
	if not (f and type(f.t) == "string" and f.t ~= "" and type(f.k) == "string") then return nil end
	local n = tonumber(f.n) or 0
	-- (Nor one that loses gold at the prices just read: Basket.lua B.poor.)
	if f.k == "craft" and ns.Basket and ns.Basket.Poor(tonumber(f.s)) then return nil end
	local left, _, place, house, need = S.StillToDo(f)
	if not left then return f end
	if left <= 0 or place == "auction" and need and ns.Basket and ns.Basket.Tried(need) then return nil end
	local part = {}
	for k, v in pairs(f) do part[k] = v end
	part.place, part.house, part.need = place, house, need
	if n > 0 and left < n then
		part.n, part.v, part.g = left, tonumber(f.v) and math.floor(f.v * left / n + 0.5) or nil, tonumber(f.g) and math.floor(f.g * left / n + 0.5) or nil
		-- (The app's own words say all of them: with the number that is left.)
		local words, found = f.t:gsub("%f[%d]" .. string.format("%d", n) .. "×", string.format("%d", left) .. "×", 1)
		part.t = words
		if found == 0 and not S.PlanTask(part).named then return nil end
	end
	return part
end

-- The guide's task for the plan's first step: where it is done (the
-- auction house for what is bought there first, the merchant, the
-- profession window), what it is expected to add.
function S.PlanTask(f)
	local place
	local sch = ns.db and ns.db.schematics and ns.db.schematics[tonumber(f.s) or 0]
	local item = tonumber(f.i)
	-- What to sell is in the bank only: the bank comes first.
	local fromBank = f.k == "sell" and item and bagCount(item) == 0 and heldCount(item) > 0
	if fromBank then
		place = "bank"
	elseif f.place then
		place = f.place
	elseif f.k == "resale" then
		place = "merchant"
	elseif (f.k == "craft" or f.k == "cooldown") and not positive(tonumber(f.g)) then
		place = "craft"
	else
		place = "auction"
	end
	local gain = tonumber(f.v)
	local detail
	-- Where the figure comes from, without it: the line under the one
	-- action when its figures are said beside it (Home.lua H.Hero).
	local brief = f.k == "sell" and ns.T("Dal piano dell'app · in più rispetto al mercante", "From the app's plan · over a merchant's price")
		or ns.T("Dal piano dell'app", "From the app's plan")
	if gain and gain ~= 0 then
		-- Under a gold in silver and copper, else in whole gold.
		local amount = math.abs(gain) < 10000 and ns.Coins(gain) or S.GoldText(gain)
		detail = f.k == "sell" and string.format(ns.T("Dal piano dell'app · in più rispetto al mercante: circa %s", "From the app's plan · over a merchant's price: about %s"), amount)
			or string.format(ns.T("Dal piano dell'app · guadagno previsto circa %s", "From the app's plan · expected gain about %s"), amount)
	else
		detail = ns.T("Dal piano dell'app", "From the app's plan")
		gain = nil
	end
	-- The title in the addon's language when its parts are known (the app
	-- writes it in its own, which may not be the game's): «Sell 6× Vision
	-- Dust», «Craft 1 Transmute: Iron to Gold»; the app's text otherwise.
	local title
	local count = tonumber(f.n)
	if count and count > 0 then
		if f.k == "sell" and item then
			local name = ns.Items and ns.Items.Name and ns.Items.Name(item)
			if name then title = string.format(ns.T("Vendi %d× %s", "Sell %d× %s"), count, name) end
		elseif (f.k == "craft" or f.k == "cooldown") and tonumber(f.s) then
			local spellName = (C_Spell and C_Spell.GetSpellName and C_Spell.GetSpellName(tonumber(f.s)))
				or (GetSpellInfo and (GetSpellInfo(tonumber(f.s))))
			if type(spellName) == "string" and spellName ~= "" then title = string.format(ns.T("Crea %d %s", "Craft %d %s"), count, spellName) end
		end
	end
	local named = title ~= nil
	title = title or ns.Plain(f.t)
	if fromBank then
		title = title .. ns.T(" · prima prendilo dalla banca", " · take it from the bank first")
	elseif f.k ~= "resale" and place == "bank" then
		title = title .. ns.T(" · prima prendi i materiali dalla banca", " · take the materials from the bank first")
	elseif f.k ~= "resale" and place == "mail" then
		title = title .. ns.T(" · prima ritira i materiali dalla posta", " · collect the materials from the mail first")
	elseif f.k ~= "resale" and place == "merchant" then
		title = title .. ns.T(" · prima compra i materiali da un mercante", " · buy the materials from a merchant first")
	end
	title = S.AtHouse(title, f.house)
	-- `gain`: what the app expects the step to add (its median, else its
	-- mean), nil when it says none.
	return { key = "plan", kind = f.k, place = place, house = f.house, item = f.need or item, spell = tonumber(f.s), n = tonumber(f.n), prof = place == "craft" and sch and sch.prof or nil,
		title = title, named = named, detail = detail, brief = brief, gain = gain, bank = fromBank or nil }
end

-- What there is to sell, by one rule for the guide, the minimap, the login
-- and the home: with the app's data, each product of its post list and
-- today's lot of the stock for the reset with units left to post (less
-- what was posted of it since the plan, as the sell list counts them:
-- AuctionQueue.lua Q.PostedSince), held in the bags or the bank (what was
-- bought to disenchant, and what the player keeps, is never for sale);
-- without it, what the bags hold that the addon's own prices say to post.
-- { n = items, bags = of them in the bags, bank = of them in the bank
-- only, gold = what those in the bags net (NativeAuction.lua A.Posts),
-- asks = the deposit to pay when the gold pays for none }.
function S.ToSell()
	local out = { n = 0, bags = 0, bank = 0, gold = 0 }
	local Q, A = ns.Queue, ns.NativeAuction
	local posts = A and A.Posts and A.Posts() or {}
	for _, e in ipairs(posts) do out.gold = out.gold + math.max(0, tonumber(e.net) or 0) end
	if not ns.AppData() then
		-- (What the gold pays the deposits of; none: `asks`, the smallest.)
		local paid, asks = A.PostsPaid()
		if #paid == 0 then
			paid, out.asks = posts, asks
		else
			out.gold = 0
			for _, e in ipairs(paid) do out.gold = out.gold + math.max(0, tonumber(e.net) or 0) end
		end
		out.n = #paid
		out.bags, out.first = out.n, paid[1]
		return out
	end
	local posted, today = {}, {}
	if Q and Q.PostedSince then posted, today = Q.PostedSince() end
	local seen = {}
	-- (Each by the guide's one answer, S.SellLeft: `n` the units of the line,
	-- nil for whatever is held. A line posted whole since the plan: nothing of
	-- it, and no reset lot either.)
	local function add(i, n, since)
		if not i or seen[i] then return end
		seen[i] = true
		if S.SellLeft(i, n, since) <= 0 then return end
		local at = bagCount(i) > 0 and "bags" or "bank"
		out[at], out.n = out[at] + 1, out.n + 1
	end
	for _, l in ipairs(ns.Lists().posts or {}) do add(l.i, tonumber(l.n), posted) end
	for _, l in ipairs(Q and Q.ResetLots and Q.ResetLots() or {}) do add(l.i, l.n, today) end
	-- (The gold pays the deposit of none of those in the bags: said, with
	-- what the first asks.)
	if out.bags > 0 and out.bank == 0 and #posts > 0 then
		local paid, asks = A.PostsPaid()
		if #paid == 0 then out.asks, out.first = asks, out.n == 1 and posts[1] or nil end
	end
	return out
end

-- «Metti all'asta 4 oggetti» / «Post 4 items», with one its name («Post 1×
-- Raider Shortsword»; `first`: a line of A.Posts): one wording everywhere.
-- `asks`: the deposit the gold does not pay yet.
function S.PostWords(n, first, asks)
	local words
	if n == 1 and first then
		words = string.format(ns.T("Metti all'asta %d× %s", "Post %d× %s"), math.max(1, tonumber(first.need) or 1), ns.Plain(first.name or ""))
	else
		words = string.format(ns.T("Metti all'asta %s", "Post %s"), count(n, "oggetto", "oggetti", "item", "items"))
	end
	return asks and string.format(ns.T("%s, quando avrai %s", "%s, when you have %s"), words, ns.Coins(math.max(100, math.ceil(asks / 100) * 100))) or words
end

-- What buying some lines takes and what for: «Circa 2g 12s, per creare 20
-- Major Mana Potion e un'altra ricetta». `lines`: Sets.lua's, each with its
-- cost and the batches it is for; `batches` when they do not say them ({
-- { fit, name } }; `what`: its words, with no count). nil when there is
-- nothing to pay.
function S.SpendWords(lines, batches)
	local cost, of, seen = 0, {}, {}
	local function take(b)
		if seen[b] or (tonumber(b.fit) or 0) <= 0 then return end
		seen[b] = true
		of[#of + 1] = b
	end
	for _, l in ipairs(lines) do
		cost = cost + (tonumber(l.cost) or (tonumber(l.need) or 0) * (tonumber(l.max) or 0))
		for _, u in ipairs(not batches and l.uses or {}) do take(u.batch) end
	end
	for _, b in ipairs(batches or {}) do take(b) end
	if cost <= 0 then return nil end
	local gold = ns.Coins(math.ceil(cost / 100) * 100)
	if not of[1] then return string.format(ns.T("Circa %s in tutto", "About %s in all"), gold) end
	local what = of[1].what or string.format("%d %s", of[1].fit, ns.Plain(tostring(of[1].name or "")))
	if #of == 2 then
		what = what .. ns.T(" e un'altra ricetta", " and one more recipe")
	elseif #of > 2 then
		what = what .. string.format(ns.T(" e altre %d ricette", " and %d more recipes"), #of - 1)
	end
	return string.format(ns.T("Circa %s, per creare %s", "About %s, to make %s"), gold, what)
end

-- The same for bargains: the most they take (each has its ceiling) and
-- which they are.
function S.DealWords(lines)
	local cost, names = 0, {}
	for _, e in ipairs(lines) do
		cost = cost + (tonumber(e.need) or 0) * (tonumber(e.max) or 0)
		if #names < 2 then names[#names + 1] = string.format("%d %s", tonumber(e.need) or 1, ns.Plain(tostring(e.name or ""))) end
	end
	if cost <= 0 then return nil end
	return string.format(ns.T("Al massimo %s, da rivendere: %s", "At most %s, to resell: %s"), ns.Coins(math.ceil(cost / 100) * 100), table.concat(names, ", "))
		.. (#lines > #names and string.format(ns.T(" e altri %d", " and %d more"), #lines - #names) or "")
end

-- Why a post waits for gold, and where the first of it is.
function S.DepositWords()
	return ns.T("il deposito dell'asta si paga subito: prima vendi qualcosa a un mercante", "the auction's deposit is paid up front: sell something to a merchant first")
end

-- What there is to do, in the guide's order. Each task: { key, title,
-- place (where it is done), and what its action needs }. Reads only, and
-- so do those who ask (once for a draw that asks twice).
local function tasksNow()
	local tasks = {}
	local function add(t) tasks[#tasks + 1] = t end
	local d = ns.AppData()
	local E, Q = ns.Errands, ns.Queue
	if S.syncReady then
		add({ key = "sync", title = ns.T("Dati nuovi dall'app", "New data from the app") })
	end
	if S.at == "mail" and E and (E.mailRunning or E.MailCount() > 0) then
		add({ key = "mail", place = "mail", title = string.format(ns.T("Ritira la posta delle aste (%d)", "Collect the auction mail (%d)"), E.MailCount()) })
	end
	-- What waits at the mailbox comes first: gold already made. (Mail still
	-- unread after a visit to it: later, below.)
	local waiting, sure
	if S.at ~= "mail" then waiting, sure = S.WaitingText() end
	if waiting and (sure > 0 or not S.mailSeen) then
		add({ key = "mailgo", place = "mail", title = waiting })
		waiting = nil
	end
	local other = d and Q and Q.OtherEconomy and Q.OtherEconomy()
	if other then
		add({ key = "other", title = string.format(ns.T("Le liste dell'app sono per %s", "The app's lists are for %s"), other),
			detail = ns.T("Nell'app passa al mercato di questo personaggio, poi Sincronizza (/ac sync).", "In the app switch to this character's market, then Sync (/ac sync).") })
		return tasks
	end
	-- One source for the next step: the app's plan first, while fresh.
	local step = S.PlanStep()
	if step then
		local first = 1
		while tasks[first] and (tasks[first].key == "sync" or tasks[first].key == "mailgo") do first = first + 1 end
		table.insert(tasks, first, S.PlanTask(step))
	end
	local bought = (Q and Q.Ledger and Q.Ledger().bought) or {}
	-- (The app's lists are bought and posted at the house they are for: at
	-- another one the step says which.)
	local away = S.Elsewhere()

	-- Prices: without the app, a scan of the house the player belongs to.
	if not d then
		local scan = ns.Scan and ns.Scan.ForHouse(ns.Scan.Market())
		if not scan or ns.Now() - (tonumber(scan.at) or 0) > S.OLD_HOURS * 3600 then
			local Sc = ns.Scan
			if not (Sc and S.at == "auction") then
				add({ key = "prices", place = "auction", title = ns.T("Apri la casa d'aste: leggo tutti i prezzi in pochi secondi", "Open the auction house: I read all its prices in a few seconds") })
			elseif Sc.running then
				add({ key = "prices", place = "auction", title = ns.T("Leggo i prezzi: tieni aperta la finestra", "Reading the prices: keep the window open"), button = { kind = "none" } })
			elseif Sc.Wait() <= 0 then
				-- (Scanning by itself is off, or it was closed half-way.)
				add({ key = "prices", place = "auction", title = ns.T("Leggi i prezzi di questa casa d'aste", "Read this auction house's prices"),
					button = { kind = "action", label = ns.T("Scansiona l'asta", "Scan the auction house"), run = function() return Sc.Start() end } })
			end
		end
	end

	-- Buy: the plan's complete sets at auction and at a merchant (only the
	-- crafts the gold and the listings can complete), the addon's own
	-- bargains; the path's after everything that earns (below).
	local auction, vendor, wanted = 0, {}, {}
	local sets = d and ns.Sets and ns.Sets.Current()
	for _, l in ipairs(sets and ns.Sets.All(sets) or {}) do
		-- (A craft the shopping list had no luck for just now, or the player
		-- left out, sends nobody for its materials.)
		if l.need > 0 then l = ns.Basket and ns.Basket.Worth(l) or not ns.Basket and l or nil end
		if l and l.need > 0 then
			if l.vendor then
				vendor[#vendor + 1] = l
			elseif positive(l.max) then
				auction = auction + 1
				wanted[auction] = l
			end
		end
	end
	-- (What another of the player's characters holds is said beside the
	-- cost: Alts.lua. Why the plan's other crafts wait, on hover.)
	local alts = ns.Alts and ns.Alts.StepText(wanted) or nil
	local why = sets and ns.Sets.WhyLine(sets) or nil
	local held = alts or why
	-- The path's purchases: none when the gold less the reserve does not
	-- pay its next step, which says what to sell first instead.
	local path, capital = 0, nil
	if ns.Leveling and ns.Leveling.ShoppingLeft then path, capital = ns.Leveling.ShoppingLeft() end
	path = path or 0
	if capital then add({ key = "capital", title = capital }) end
	-- (Those the list over the search asks for: the gold less the reserve
	-- pays them, less what was bought.)
	local deals = {}
	for _, e in ipairs(not d and Q and Q.KeptBuyList and Q.KeptBuyList() or {}) do
		if (e.kind == "deal" and not e.de) or e.kind == "carry" then deals[#deals + 1] = e end
	end
	if auction + #deals > 0 then
		local title
		local A = ns.Auctionator
		if auction > 0 and A and A.BuyPlan() then
			title = string.format(ns.T("Compra %s con la lista di Auctionator", "Buy %s with Auctionator's list"), count(auction, "materiale", "materiali", "material", "materials"))
		elseif auction > 0 then
			title = string.format(ns.T("Compra %s alla casa d'aste", "Buy %s at the auction house"), count(auction, "materiale", "materiali", "material", "materials"))
		else
			title = string.format(ns.T("Compra %s alla casa d'aste", "Buy %s at the auction house"), count(#deals, "occasione", "occasioni", "bargain", "bargains"))
		end
		-- (What it costs and what for: no purchase without both.)
		local spend
		if auction > 0 then spend = S.SpendWords(wanted) else spend = S.DealWords(deals) end
		add({ key = "buy", place = "auction", house = away, title = S.AtHouse(title, away), auctionator = auction > 0 and A and A.BuyPlan() or nil,
			count = auction > 0 and auction or #deals, what = auction > 0 and "materials" or "bargains", spend = spend,
			detail = spend and spend .. (alts and " · " .. alts or "") or held or nil, tip = spend and why or nil })
		held = nil
	end
	if #vendor > 0 then
		add({ key = "merchant", place = "merchant", item = vendor[1].i, detail = S.SpendWords(vendor),
			title = string.format(ns.T("Compra %s da un mercante", "Buy %s from a merchant"), count(#vendor, "reagente", "reagenti", "reagent", "reagents")) })
	end
	-- The path's own merchant materials, once nothing of its next step is
	-- left to buy at auction (added with what costs gold, below).
	local reagent
	for _, l in ipairs(#vendor == 0 and path == 0 and not capital and ns.Leveling and ns.Leveling.MerchantLines and ns.Leveling.MerchantLines() or {}) do
		if l.ready and not reagent then reagent = l end
	end
	-- Gear to buy at auction and disenchant (an enchanter's; the app's or
	-- the addon's own from its scan).
	local toDisenchant = 0
	local asks = Q and Q.DealAsks and Q.DealAsks() or {}
	for _, l in ipairs(Q and Q.Deals and Q.Deals() or {}) do
		if l.de then toDisenchant = toDisenchant + (asks[l.i] and asks[l.i].ask or math.max(0, (tonumber(l.n) or 0) - (d and bought[l.i] or 0))) end
	end
	if toDisenchant > 0 then
		add({ key = "debuy", place = "auction", house = away, count = toDisenchant,
			title = S.AtHouse(string.format(ns.T("Compra %s da disincantare all'asta", "Buy %s to disenchant at the auction house"), count(toDisenchant, "oggetto", "oggetti", "item", "items")), away) })
	end
	-- The best of the goods a merchant sells for less than the auction house
	-- nets (Resale.lua): never the merchant errand's purchase, which buys
	-- the plan's reagents only; the player buys these at the merchant. Only
	-- one the gold pays for.
	local resale
	for _, o in ipairs(ns.Resale and ns.Resale.List(5) or {}) do
		if not resale and not o.short then resale = o end
	end
	if resale then
		-- A merchant of the world catalogue: its own place, for «Portami lì».
		add({ key = "resale", place = "merchant", item = resale.i, spot = resale.place, title = ns.Resale.TaskText(resale), short = ns.Resale.TaskText(resale, true) })
	end

	-- The bank: what the plan still needs and what is to be sold now.
	local inBank = E and E.InBank and E.InBank() or {}
	if #inBank > 0 or (S.at == "bank" and E and E.bankRunning) then
		local n = 0
		for _, e in ipairs(inBank) do n = n + e.n end
		local hand = S.at == "bank" and E.ByHand(inBank) or nil
		add({ key = "bank", place = "bank", button = hand and { kind = "none" } or nil, title = hand or string.format(ns.T("Prendi %s dalla banca", "Take %s from the bank"), count(math.max(n, 1), "oggetto", "oggetti", "item", "items")) })
	end

	if waiting then add({ key = "mailgo", late = true, place = "mail", title = waiting }) end

	-- Craft: the plan's, the reset's, the path's. What is learned costs gold.
	-- (One the purse does not pay is no step: nobody is sent there for nothing.)
	local purse = GetMoney and GetMoney() or 0
	for _, k in ipairs(S.Crafts()) do
		local paid = (k.cost or 0) <= purse
		if k.kind == "rank" then
			if paid then add({ key = "rank", costs = true, place = "trainer", title = k.title, spot = k.spot }) end
		elseif k.kind == "learn" then
			if paid then add({ key = "learn", costs = true, place = k.place, item = k.item, prof = k.prof, title = k.title, spot = k.spot }) end
		else
			-- «Crea 5 X (da disincantare)»: where the plan's batch goes when it is not the auction house.
			local what = k.kind == "reset" and ns.T(" per il reset", " for the reset") or (k.kind == "path" and ns.T(" (per salire)", " (to level)") or ns.CraftQueue.OutletText(k))
			add({ key = "craft", place = "craft", spell = k.spell, n = k.n, prof = k.prof, kind = k.kind, name = k.name,
				title = string.format(ns.T("Crea %d %s%s", "Craft %d %s%s"), k.n, k.name, what) })
		end
	end

	-- What was bought to disenchant, in the bags: the player casts it.
	local disenchant = 0
	for _, n in pairs(ns.Disenchant and ns.Disenchant.Held and ns.Disenchant.Held() or {}) do disenchant = disenchant + n end
	if disenchant > 0 then
		add({ key = "disenchant", count = disenchant, title = string.format(ns.T("Disincanta %s", "Disenchant %s"), count(disenchant, "oggetto", "oggetti", "item", "items")) })
	end

	-- Sell: the plan's products and the reset's lot of today, in the bags
	-- or the bank (S.ToSell: the one count). What is in the bank is said to
	-- be there; the bank's step above takes it.
	local sell = S.ToSell()
	if sell.n > 0 then
		local title = S.PostWords(sell.n, sell.first, sell.asks)
		if sell.bank > 0 then title = title .. string.format(ns.T(" (%d da prendere in banca)", " (%d to take from the bank)"), sell.bank) end
		add({ key = "sell", place = "auction", house = away, count = sell.n, bank = sell.bank, title = S.AtHouse(title, away), gain = sell.gold > 0 and not sell.asks and sell.gold or nil,
			costs = sell.asks and true or nil, detail = sell.asks and S.DepositWords() or nil })
	end

	-- Undercuts the app saw, until the game's Auctions tab has checked
	-- them (NativeAuction.lua).
	local undercut = 0
	for _, n in ipairs(d and d.notices or {}) do
		if n.kind == "undercut" then undercut = undercut + 1 end
	end
	if undercut > 0 and not (Q and Q.checkedAt and Q.checkedAt >= (ns.AppPriced(d) or 0)) then
		add({ key = "undercut", place = "auction", count = undercut, title = string.format(ns.T("Ricontrolla le tue aste: %s", "Check your auctions: %s"), S.UndercutWords(undercut)) })
	end
	-- The path's materials: gold spent to level, with its total and what it
	-- is for.
	-- (Of a profession followed on screen, that step says it: Follow.lua.)
	if path > 0 and not (ns.Follow and ns.Follow.IsPath()) then
		local title, cost, slug = S.PathWords()
		local A = ns.NativeAuction
		add({ key = "path", place = "auction", costs = true, count = path, cost = cost, title = title, slug = slug,
			detail = ns.Alts and ns.Alts.Any() and A and A.ToBuy and ns.Alts.StepText((A.ToBuy())) or nil })
	end
	if reagent then
		add({ key = "merchant", place = "merchant", costs = true, item = reagent.i, count = reagent.n,
			title = string.format(ns.T("Compra %d %s da un mercante (per salire)", "Buy %d %s from a merchant (to level)"), reagent.n, ns.Plain(reagent.name or "")) })
	end
	-- What costs gold comes after everything that earns.
	local earns, costs = {}, {}
	for _, t in ipairs(tasks) do
		local list = t.costs and costs or earns
		list[#list + 1] = t
	end
	for _, t in ipairs(costs) do earns[#earns + 1] = t end
	-- A planned craft whose set cannot be completed, when nothing else is
	-- to buy: last, so it holds up nothing.
	if held then earns[#earns + 1] = { key = "sets", title = held } end
	return earns
end
S.Tasks = ns.Steadily(function() return ns.Once("tasks", tasksNow) end)

-- The path's materials left to buy, as what they are: «Incantamento da 285
-- a 300: circa 52g». Second value: their cost at the auction house, copper;
-- third, the profession.
function S.PathWords()
	local L = ns.Leveling
	local lines, slug, step = {}, nil, nil
	if L and L.Sent and L.Sent() then
		lines, slug = L.BuyLines(ns.Queue and ns.Queue.BoughtSince, nil), L.Sent()
		local _, rows = L.Current(slug)
		step = rows and L.StepRows(rows)
	end
	if #lines == 0 and L and L.NextShopping then
		local s = L.NextShopping()
		if s then lines, slug, step = L.StepLines(s), s.slug, s.step end
	end
	local cost = 0
	for _, l in ipairs(lines) do
		local min, market = ns.GetPrice(l.i)
		cost = cost + (tonumber(l.n) or 0) * (tonumber(min) or tonumber(market) or tonumber(l.max) or 0)
	end
	cost = math.floor(cost + 0.5)
	local from, to
	for _, r in ipairs(step or {}) do
		if r.kind == "c" and not from then from, to = tonumber(r.from), tonumber(r.to) end
	end
	local name = slug and ns.ProfessionLabel and ns.ProfessionLabel(slug)
	if name and from and to and to > from then return ns.Home.PathTitle(name, from, to, cost), cost, slug end
	return string.format(ns.T("Materiali per salire: circa %s", "Materials to level: about %s"), ns.Coins(math.ceil(cost / 100) * 100)), cost, slug
end

-- Whether something of the advice was there to do and is done: the app's
-- plan with lines of its own or purchases for it, a step taken this
-- session, an auction posted or a craft made in the last half day. «All
-- done» is said only then.
function S.DidToday()
	if ns.AppData() then
		local l = ns.Lists()
		if type(l.today) == "table" or #(l.crafts or {}) + #(l.shopping or {}) + #(l.posts or {}) > 0 then return true end
		if ns.Queue and ns.Queue.Ledger and next(ns.Queue.Ledger().bought) then return true end
	end
	if ns.Recap and ns.Recap.did then return true end
	local since, c = ns.Now() - 12 * 3600, ns.Char and ns.Char()
	for _, p in ipairs(c and ns.Auctions and ns.Auctions.Posts and ns.Auctions.Posts(c) or {}) do
		if (tonumber(p.at) or 0) >= since then return true end
	end
	local guid = UnitGUID and UnitGUID("player")
	for _, e in ipairs(ns.db and type(ns.db.produced) == "table" and ns.db.produced or {}) do
		if type(e) == "table" and e.c == guid and (tonumber(e.at) or 0) >= since then return true end
	end
	return false
end

-- The side of the auction house the Next step key works on first: the sale
-- when the one action is one, so the key does what the line says; nil: the
-- side the player is on.
function S.KeySide()
	local hero = ns.Home and ns.Home.Hero and ns.Home.Hero()
	return hero and hero.kind == "sell" and "sell" or nil
end

-- --------------------------------------------------------------- the step

-- What the craft at the open profession window is: the plan's batch, the
-- reset's, the path's stretch, for the profession that is open.
local function craftHere()
	local C = ns.CraftQueue
	if not (C and C.open) then return nil end
	local e = plannedHere()
	if e then return { kind = "plan", spell = e.spell, n = math.min(e.n, e.craftable), name = e.name, outlet = e.outlet, by = e.by } end
	local openName = openProfession()
	for _, k in ipairs(S.Crafts()) do
		if k.kind ~= "plan" and k.kind ~= "rank" and k.kind ~= "learn" and (not k.prof or not openName or sameProfession(k.prof, openName)) then return k end
	end
	return nil
end

-- At a merchant, what the bags hold that is good for nothing else: said,
-- with what it brings, and sold by the step's button (where it cannot, how
-- the game sells it). nil with no grey items. `all`: what the merchant pays
-- more than the auction house for, too.
local function junkHere(all)
	local T2 = ns.Terminal
	local j = T2 and T2.Junk and T2.Junk(not all)
	if not j then return nil end
	local b = ns.Errands.SellButton(j.want)
	return { key = "junk", place = "merchant", title = T2.JunkWords(j), button = b,
		detail = string.format(b.kind ~= "none" and ns.T("%s in tutto", "%s in all") or ns.T("%s in tutto: clic destro su ognuno nelle borse", "%s in all: right-click each one in your bags"), ns.Coins(j.value)) }
end

-- The bags are full and the step `t` would put something in them (the mail,
-- the bank, a merchant's goods): what makes room comes first. At a merchant
-- what he buys, at the auction house what is to post; from elsewhere the
-- merchant, else the auction house. With nothing to sell it is said, with
-- the step that waits. `t` itself with room for it.
local FILLS = { mail = true, mailgo = true, bank = true, merchant = true }
-- (So does a craft whose product joins no stack of its own there: the game
-- looks for its room before it takes the materials.)
local function asksSlot(t)
	local r = t.key == "craft" and t.spell and ns.CraftQueue and ns.CraftQueue.Record(t.spell)
	local stack = type(r) == "table" and tonumber(r.out) and ns.Vendor and ns.Vendor.StackKnown(r.out)
	if not stack then return false end
	return (stack - bagCount(r.out) % stack) % stack < math.max(1, tonumber(r.min) or 1)
end
function S.MakeRoom(t, tasks)
	if not (type(t) == "table" and (FILLS[t.key] or asksSlot(t))) then return t end
	local V, T2 = ns.Vendor, ns.Terminal
	local free = V and V.FreeSlots and V.FreeSlots()
	if not free or free > 0 then return t end
	local E, at = ns.Errands, S.Where()
	-- (Gold takes no room.)
	if at == "mail" and E and E.GoldMail and E.GoldMail() then return t end
	local out
	local all = not (S.OldPrices and S.OldPrices())
	local j = at ~= "auction" and T2 and T2.Junk and T2.Junk(not all)
	if j and E.Frees(j.want) then
		if at == "merchant" then out = junkHere(all) else out = { key = "junk", place = "merchant", title = T2.JunkWords(j), spot = S.PlaceFor("merchant") } end
	end
	for _, x in ipairs(not out and tasks or {}) do
		if x.key == "sell" and not x.costs and (tonumber(x.count) or 0) > (tonumber(x.bank) or 0) and (not x.item or E.Frees({ [x.item] = x.count })) then
			out = out or { key = "sell", place = x.place, title = x.title, item = x.item, count = x.count, bank = x.bank, gain = x.gain, button = x.button }
		end
	end
	-- (Nothing the plan posts today: the most valuable of what is for sale.)
	for _, l in ipairs(not out and all and T2 and T2.LocalStock() or {}) do
		-- (Nor one whose deposit the gold does not pay.)
		if l.action == "sell" and not out and E.Frees({ [l.i] = l.n }) and ns.Guard.Deposit(l.i, l.n) <= ((GetMoney and GetMoney()) or 0) then
			local id, n = l.i, l.n
			out = { key = "sell", place = "auction", item = id, count = l.n, title = S.PostWords(1, { need = l.n, name = l.name }),
				button = at == "auction" and ns.NativeAuction.SellButton(id, n) or nil }
		end
	end
	if not out then return { key = "room", follow = t.follow, title = ns.T("Borse piene: libera un posto", "Bags full: free a slot"), detail = string.format(ns.T("Poi: %s", "Then: %s"), t.title), button = { kind = "none" } } end
	out.follow, out.detail = t.follow, ns.T("Borse piene: prima serve posto", "Bags full: you need room first")
	return out
end

-- The guide's step: { title, after = {…}, note, button = { kind, label,
-- enabled, … } }. `kind`: "action" (the step where you stand), "key" (the
-- key's own action on the game's window: the auction house), "go" (the way
-- there), "open" (a profession, by its secure button), "reload" (the app's
-- new data), "none".
S.Card = ns.Steadily(function()
	local card = { after = {} }
	local tasks = S.Tasks()
	-- What the player put off (NotNow.lua) is passed over.
	local L = ns.NotNow
	if L and L.Count() > 0 then
		local left = {}
		for _, t in ipairs(tasks) do if not L.Task(t) then left[#left + 1] = t end end
		tasks = left
	end
	local d = ns.AppData()
	local current
	-- The first time: no price from anywhere. The first of the welcome's
	-- steps still to do (Welcome.lua), with its place among them.
	-- (What the player started goes on, where its step asks no prices.)
	local Wc = ns.Welcome
	local own = ns.Follow and ns.Follow.Task(tasks)
	if not d and Wc and not Wc.Prices() and not S.syncReady and not (own and own.key ~= "prices") then
		local steps = Wc.Steps()
		local step, i = Wc.Current(steps)
		if step then
			card.first, card.count = true, { i = i, n = #steps }
			current = { key = step.key == "auction" and "prices" or step.key, title = step.title, detail = step.note, button = step.button or { kind = "none" } }
			for _, s in ipairs(steps) do
				if not s.done and s ~= step then card.after[#card.after + 1] = s.title end
			end
		end
	end
	if not current and tasks[1] and tasks[1].key == "sync" then current = tasks[1] end
	-- What the player started and is not finished (Follow.lua): its step,
	-- wherever they stand.
	current = current or own
	-- Where you stand: that place's step, done there.
	if not current and S.at == "craft" then
		local k = craftHere()
		if k and not (L and L.Is("craft:" .. tostring(k.spell))) then
			current = { key = "craft", place = "craft", spell = k.spell, n = k.n, kind = k.kind, here = true,
				title = string.format(ns.T("Crea %d %s%s", "Craft %d %s%s"), k.n, k.name or "", ns.CraftQueue.OutletText(k)) }
		end
	end
	local at = S.Where()
	if not current and at == "auction" then
		-- At the auction house: its own step (buy, sell, the undercuts)
		-- before one elsewhere.
		-- (What is done at another one waits.)
		for _, t in ipairs(tasks) do
			if t.place == "auction" and not t.house then
				current = t
				break
			end
		end
	elseif not current and at then
		for _, t in ipairs(tasks) do
			if t.place == at and t.key ~= "craft" and t.key ~= "learn" then
				local E = ns.Errands
				local doable = (at == "mail" and t.key == "mail")
					or (at == "merchant" and t.key == "merchant" and E and E.Buys())
					or (at == "bank" and E and (E.bankRunning or #E.InBank() > 0))
				if doable then
					current = t
					current.here = true
					break
				end
			end
		end
		-- (At a merchant with nothing to buy there: the grey items to sell,
		-- the first gold there is. The selling is the game's own click.)
		if not current and at == "merchant" and not (L and L.Is("junk")) then current = junkHere() end
	end
	current = current or tasks[1]
	-- What the player follows waits for something: before what only costs.
	if not card.first and (not current or current.costs or current.key == "nothing" or current.key == "sets") then current = ns.Follow and ns.Follow.Waiting() or current end
	-- Nothing that earns: a profession never opened comes before what costs
	-- gold, a goal to choose after it (Home.lua H.Useful).
	local H = ns.Home
	if not card.first and (not current or current.costs) and S.at == nil then current = (H and H.OpenStep and H.OpenStep()) or current end
	if not current and not S.DidToday() then current = H and H.Useful and H.Useful() or nil end
	-- Nothing left but what was put off: said so, with the way back.
	if L and not card.first and (not current or current.key == "nothing") then current = L.Rest() or current end
	if current and not card.first then current = S.MakeRoom(current, tasks) end
	if not current then
		card.done = true
		card.title = ns.T("Tutto fatto per oggi", "All done for today")
		local gold = S.SessionGold()
		card.after[1] = gold and (string.format(ns.T("Oro in questa sessione: %s", "Gold this session: %s"), gold)) or nil
	elseif card.first then
		card.title, card.detail = current.title, current.detail
	else
		card.title = current.title
		card.detail = current.detail
		for _, t in ipairs(tasks) do
			if #card.after >= 3 then break end
			if t ~= current then card.after[#card.after + 1] = t.short or t.title end
		end
	end
	card.task = current
	card.button = S.ButtonFor(current)
	-- A line on what the place's errand just did, or on old data.
	local E = ns.Errands
	if S.at == "mail" and E and E.mailResult and E.mailResult.taken > 0 then
		local r = E.mailResult
		card.note = GREEN .. string.format(ns.T("Posta delle aste ritirata%s.", "Auction mail collected%s."), r.gold > 0 and (" (+" .. ns.Money(r.gold) .. ")") or "") .. "|r"
			.. (r.players > 0 and (" " .. GREY .. string.format(ns.T("%s di giocatori restano a te.", "%s from players left to you."), count(r.players, "lettera", "lettere", "letter", "letters")) .. "|r") or "")
	elseif S.at == "bank" and E and E.bankResult and E.bankResult.moved > 0 then
		card.note = GREEN .. string.format(ns.T("Presi dalla banca: %d.", "Taken from the bank: %d."), E.bankResult.moved) .. "|r"
	elseif S.syncDone and ns.Now() - S.syncDone < 600 then
		card.note = GREEN .. ns.T("Dati dell'app aggiornati.", "The app's data is up to date.") .. "|r"
	elseif S.syncNothing then
		card.note = ORANGE .. (ns.AppFile() and ns.T("L'app non ha scritto dati nuovi: è aperta? Poi Sincronizza (/ac sync).", "The app wrote no new data: is it open? Then Sync (/ac sync).")
			or string.format(ns.T("L'app non ha scritto dati: è installata e aperta? Si scarica da %s.", "The app wrote no data: is it installed and open? It downloads from %s."), ns.APP_DOWNLOAD)) .. "|r"
	else
		local age = S.DataAgeHours()
		if age and ns.AppAside() then
			-- (Its advice stands aside for the player's own scan.)
			card.note = ORANGE .. (age < 48 and string.format(ns.T("Dati dell'app di %d ore fa: i prezzi sono quelli della tua scansione. Apri l'app, poi Sincronizza (/ac sync).", "The app's data is %d hours old: the prices are your own scan's. Open the app, then Sync (/ac sync)."), math.floor(age))
				or string.format(ns.T("Dati dell'app di %d giorni fa: i prezzi sono quelli della tua scansione. Apri l'app, poi Sincronizza (/ac sync).", "The app's data is %d days old: the prices are your own scan's. Open the app, then Sync (/ac sync)."), math.floor(age / 24))) .. "|r"
		elseif age and age > STALE_HOURS then
			card.note = ORANGE .. (age < 48 and string.format(ns.T("Dati dell'app di %d ore fa: aprila, poi Sincronizza (/ac sync).", "The app's data is %d hours old: open it, then Sync (/ac sync)."), math.floor(age))
				or string.format(ns.T("Dati dell'app di %d giorni fa: aprila, poi Sincronizza (/ac sync).", "The app's data is %d days old: open it, then Sync (/ac sync)."), math.floor(age / 24))) .. "|r"
		end
	end
	return card
end)

-- Whether the key has something to do on the auction house's window: a line
-- to search, something to sell, an auction to check (NativeAuction.lua
-- A.Next, in its order). (On Auctionator's tabs, or with the writing in the
-- game's windows off, it says the step.)
local function keyHas()
	local A, F = ns.NativeAuction, ns.Follow
	if not (A and A.Lines and A.Posts) or not (ns.Items and ns.Items.AuctionOpen()) then return true end
	return #A.Lines() > 0 or #A.Posts() > 0 or A.HasUndercut() or (F and F.ToSell and F.ToSell() and true)
		or (not A.recipe and ns.Spots and ns.Spots.Due and ns.Spots.Due()) or false
end

-- The big button for a step.
local SEARCHES = { buy = true, debuy = true, path = true }
function S.ButtonFor(t)
	if not t then return { kind = "none" } end
	if t.button then return t.button end
	if t.key == "sync" then return { kind = "reload", label = ns.T("Carica", "Load") } end
	if t.key == "other" or t.key == "capital" or t.key == "disenchant" then return { kind = "none" } end
	-- At a merchant already: its goods' labels say what to buy, the click is
	-- the player's.
	local at = S.Where()
	if (t.key == "resale" or (t.key == "plan" and t.kind == "resale")) and at == "merchant" then return { kind = "none" } end
	local E, C = ns.Errands, ns.CraftQueue
	-- (A rank is learned in the trainer's own window.)
	if t.key == "rank" and ns.Trainer and ns.Trainer.Here and ns.Trainer.Here() then return { kind = "none" } end
	-- (Nor the way to the merchant of a recipe whose window is open.)
	if t.key == "learn" and at == "merchant" and E.Here(t.item) then return { kind = "none" } end
	if t.here then
		if t.place == "craft" then
			return { kind = "action", at = "craft", label = string.format(ns.T("Crea %d", "Craft %d"), t.n or 0), enabled = not C.pending, spell = t.spell, n = t.n, craft = t.kind }
		elseif t.place == "mail" then
			return { kind = "action", at = "mail", label = E.mailRunning and ns.T("Sto ritirando…", "Collecting…") or ns.T("Ritira", "Collect"), enabled = not E.mailRunning }
		elseif t.place == "merchant" then
			return { kind = "action", at = "merchant", label = ns.T("Compra", "Buy"), enabled = true }
		elseif t.place == "bank" then
			return { kind = "action", at = "bank", label = E.bankRunning and ns.T("Sto prendendo…", "Taking…") or ns.T("Prendi dalla banca", "Take from the bank"), enabled = not E.bankRunning }
		end
	end
	-- At the auction house already, for a step of the auction house: the
	-- key's own action there (the next search, the quantity, the next
	-- thing to sell put in the game's sell window).
	if t.place == "auction" and at == "auction" and not t.house then
		-- (What is followed asks something more, with the list closed: opened
		-- again, whatever else there is to sell here.)
		local Ba = ns.Basket
		if t.follow and t.key == "buy" and Ba and not Ba.Shown() and (Ba.On() or not keyHas()) then
			return { kind = "action", label = ns.T("Apri la tua spesa", "Open your shopping"), enabled = true, run = Ba.Reopen }
		end
		-- The app's stretch of a profession: followed from here, and bought
		-- from the one list, not searched a material at a time.
		local F = ns.Follow
		if t.key == "path" and t.slug and F and F.CanPath(t.slug) and Ba and Ba.On() then
			return { kind = "action", label = ns.T("Portami a 300", "Take me to 300"), enabled = true, run = function()
				if not F.Path(t.slug) then return false end
				return Ba.Shown() or Ba.Open() or true
			end }
		end
		if not keyHas() then
			-- (The undercuts of the app's last look: read again on the game's tab.)
			local ah, D = AuctionHouseFrame, AuctionHouseFrameDisplayMode
			if t.key ~= "undercut" or not (D and type(ah) == "table" and type(ah.SetDisplayMode) == "function") then return { kind = "none" } end
			return { kind = "action", label = ns.T("Apri le tue aste", "Open your auctions"), enabled = true, run = function() return ns.Items.Page("Auctions") end }
		end
		-- (Said as what the click does: A.Next's sale for a sale; for a
		-- purchase its search, where the player is not on the sell side.)
		local A = ns.NativeAuction
		if t.key == "sell" then
			return A.SellButton()
		elseif SEARCHES[t.key] and ns.Basket and ns.Basket.Shown() then
			-- (The shopping list beside the window has its own button.)
			return { kind = "none" }
		elseif SEARCHES[t.key] and not (A and A.Side and A.Side() == "sell") then
			return { kind = "key", label = ns.T("Cerca il prossimo", "Search the next one"), short = ns.T("Cerca", "Search"), enabled = true }
		end
		return { kind = "key", label = ns.T("Avanti alla casa d'aste", "Next at the auction house"), enabled = true }
	end
	-- A craft away from its profession window: open it (a secure button).
	if t.place == "craft" and t.prof then
		local name = S.ProfessionName(t.prof)
		if name then return { kind = "open", label = string.format(ns.T("Apri %s", "Open %s"), name), prof = name } end
	end
	local place
	if t.key == "rank" or t.place == "trainer" then
		-- (Never the nearest trainer met: another profession's, or one who
		-- does not teach it.)
		place = t.spot
	elseif t.place then
		-- A task that names a merchant of the world catalogue goes to it; for
		-- goods no merchant met sells, the catalogue's.
		place = t.spot or S.PlaceFor(t.place, t.item, t.house)
		if not place and t.place == "merchant" and t.item and ns.Follow and ns.Follow.Merchant then place = ns.Follow.Merchant(t.item) end
	end
	if place and (tonumber(place.map) or 0) > 0 then
		return { kind = "go", label = ns.T("Portami lì", "Take me there"), place = place }
	end
	return { kind = "none" }
end

-- The home's Next line (the terminal's Today tab): the step and its one
-- button. At the auction house the button does what the key does there
-- (the next search, the quantity, the next thing to sell put in the
-- game's sell window); elsewhere the errand where the player stands
-- (mail, bank, merchant), the craft at the profession window, the way
-- there, the profession opened (a secure button), the app's new data.
-- { title, after (the step after it), detail, brief (the app's plan: its line without the figure),
-- button = { kind, label, enabled, prof, place }, first (with `count`, the
-- welcome's step and how many they are), done, task }; `kind` "key" for the
-- key's own action.
S.Next = ns.Steadily(function()
	local card = S.Card()
	local out = { title = card.title, after = card.after[1], first = card.first, count = card.count, done = card.done, task = card.task, button = card.button or { kind = "none" } }
	if card.note then
		out.detail = card.note
	elseif card.detail then
		out.detail = GREY .. card.detail .. "|r"
		-- The plan's step without its figure, for a line that shows it apart.
		if type(card.task) == "table" and card.task.brief then out.brief = GREY .. card.task.brief .. "|r" end
	elseif card.done then
		out.detail = card.after[1]
	elseif card.after[1] then
		out.detail = GREY .. ns.T("Poi: ", "Then: ") .. "|r" .. card.after[1]
	end
	return out
end)

-- ------------------------------------------------------------ the action

-- One step: the key and the Next line's button both come here. `direct`:
-- from the button on screen (the terminal's Today tab).
--
-- The key works on the game's own windows and never opens one of the
-- addon's: at the auction house it searches the next shopping chip,
-- writes the quantity, puts the next thing to sell in the sell window; at
-- a profession it picks the next planned recipe (its quantity written).
-- Buying, posting, cancelling and crafting stay the game's buttons. The
-- errands where you stand (mail, bank, merchant) run from it; the rest is
-- said in one chat line, the one action's (Home.lua H.Hero) as Today says
-- it, with its first move from here.
function ns.NextAction(direct)
	ns.Trail.Add("next step")
	if inCombat() then return "combat" end
	if not direct and ns.Native and ns.Native.Next then
		local did = ns.Native.Next()
		if did then return did end
	end
	local card = S.Card()
	local b = card.button or { kind = "none" }
	if b.kind == "reload" then return ns.Sync() and "reload" or "idle" end
	local E = ns.Errands
	if b.kind == "action" and b.at == "mail" then
		if E.mailRunning then return "busy" end
		E.StartCollect(false)
		return "mail"
	elseif b.kind == "action" and b.at == "merchant" then
		E.BuyNext()
		if E.RefreshMerchant then E.RefreshMerchant() end
		return "merchant"
	elseif b.kind == "action" and b.at == "bank" then
		if E.bankRunning then return "busy" end
		E.StartBank(false)
		return "bank"
	end
	-- A step's own move (the way there, the item put in the sell window).
	local function move(act)
		if not (act and act.kind == "action" and type(act.run) == "function") then return false end
		local ok, did = pcall(act.run)
		if not ok then ns.RecordError(did) end
		return ok and did ~= false and did ~= nil
	end
	-- The key away from the game's windows: the one action, a goal's first
	-- step or the best of the list, said as Today says it.
	local hero = (not direct) and ns.Home and ns.Home.Hero and ns.Home.Hero() or nil
	if hero and (hero.source == "goal" or hero.source == "opportunity" or hero.source == "young" or hero.source == "prices") then
		ns.Print(hero.step and hero.step.text or hero.title)
		return move(hero.button) and (hero.source == "goal" and "goal" or "step") or "said"
	end
	if type(b.run) == "function" then
		if not direct and card.title then ns.Print(card.title) end
		return move(b) and "step" or "said"
	end
	if b.kind == "go" then return (ns.Places and ns.Places.Go(b.place)) and "go" or "idle" end
	if not direct then
		if card.title then ns.Print(card.title) end
		return "said"
	end
	-- The button at the auction house: the key's own action there.
	if b.kind == "key" then
		return (ns.Native and ns.Native.Next and ns.Native.Next()) or "idle"
	end
	if b.kind == "action" and b.at == "craft" then
		local C = ns.CraftQueue
		if C.pending then return "busy" end
		local did
		if b.craft == "plan" then
			local _, idx = plannedHere()
			if idx then C.selected = idx end
			did = C.CraftSelected()
		elseif b.craft == "follow" then
			did = C.CraftSpell(b.spell, b.n)
		else
			local k = craftHere()
			did = k and C.CraftSpell(k.spell, k.n)
		end
		return did and "craft" or "idle"
	end
	-- Nothing to do from here: Today, where the step is said (a profession
	-- opens only from a secure button, which Today has).
	if ns.Terminal and ns.Terminal.ShowTab then ns.Terminal.ShowTab("today") end
	return b.kind == "open" and "open" or "idle"
end

-- Key bindings (Options → Keybindings → AddOns) and macros.
BINDING_HEADER_AZEROTHCAPITAL = "Azeroth Capital"
BINDING_NAME_AZEROTHCAPITAL_NEXT = ns.T("Prossimo passo", "Next step")
-- What the key did that was a step of the addon's advice (not a word
-- said, Today opened, nothing to do), for the session's summary.
local NOTHING = { idle = true, combat = true, busy = true, said = true, open = true }
function AzerothCapital_Next()
	local did
	ns.Safe(function() did = ns.NextAction() end)
	if did and not NOTHING[did] and ns.Recap then ns.Recap.Acted() end
end
-- The Next line's button on Today: the same step, on screen.
function S.Press()
	ns.Safe(ns.NextAction, true)
	if ns.Terminal and ns.Terminal.Refresh then ns.Safe(ns.Terminal.Refresh) end
end

-- What comes after a place's errand is done, for the button that did it
-- (the shopping list's, the merchant panel's): { task, title, button }, the
-- step of what is followed, else what Today and the bar say (`hero`), else
-- the guide's; nil when nothing is left to do. S.Take does it.
local ELSEWHERE = { opportunity = true, goal = true, prices = true, young = true }
function S.Onward()
	local F, H = ns.Follow, ns.Home
	local t = F and F.Get() and F.Task(S.Tasks()) or nil
	if not t then
		local card = S.Card()
		t = not (card.done or card.first) and card.task or nil
		local hero = t and H and H.Hero and H.Hero()
		if hero and ELSEWHERE[hero.source] and hero.title then
			local b = hero.button or { kind = "none" }
			return { task = { key = hero.source, place = b.place, spell = b.spell, n = b.n, start = b.start }, title = hero.title, button = b, hero = hero }
		end
	else
		t = S.MakeRoom(t, S.Tasks())
	end
	if not t or t.key == "nothing" then return nil end
	local b = S.ButtonFor(t)
	-- (A profession with no recipe to open it on: only its own button can.)
	if b.kind == "open" and not t.spell then b = { kind = "none" } end
	return { task = t, title = t.title, button = b }
end
function S.Take(a)
	local b = a and a.button or { kind = "none" }
	if b.kind == "none" or b.enabled == false then return false end
	if b.kind == "open" then
		ns.Home.OpenRecipe(a.task.spell, a.task.n)
		if a.task.start then ns.Home.Begin(a.task.start) end
	elseif a.hero then
		ns.Home.Press(a.hero)
	elseif b.kind == "go" then
		ns.Places.Go(b.place)
	else
		S.Press()
	end
	return true
end

local nextButton = CreateFrame("Button", "AzerothCapitalNextButton", UIParent)
-- A macro bound to a key may click on key down or key up: both are
-- listened to. A binding that sends both (SetBindingClick) would make one
-- press two steps: a second click within a moment of the first is the same
-- press, and does nothing.
nextButton:RegisterForClicks("AnyUp", "AnyDown")
local lastClick = -1
nextButton:SetScript("OnClick", function()
	local now = (GetTime and GetTime()) or 0
	if now - lastClick < 0.3 then return end
	lastClick = now
	AzerothCapital_Next()
end)
nextButton:Hide()

-- /ac today: the terminal on Today, whose top is the one action now,
-- opened or closed. Returns whether it is shown now.
function S.Toggle()
	local T = ns.Terminal
	if not T then return false end
	if T.frame and T.frame:IsShown() and T.tab == "today" and not T.IsMini() then
		T.frame:Hide()
		return false
	end
	return T.ShowTab("today") and true or false
end

-- ------------------------------------------------- the day, without a window

-- Today's plan in three steps, from the guide's tasks: { buy, crafts =
-- { … }, sell, undercut, other, first, gold }. `first`: no prices yet (no
-- app, no scan). `gold`: the day's number (today's median, else its mean,
-- else the plan's expected profit), in copper.
S.Today = ns.Steadily(function()
	local t = { crafts = {} }
	local Wc = ns.Welcome
	t.first = not (Wc and Wc.Prices()) or nil
	local lists = ns.Lists()
	-- The plan's crafts still to make, whether the bags hold their
	-- materials yet or not (they are bought first), the best first.
	local seen = {}
	for _, line in ipairs(lists.crafts or {}) do
		local sch = ns.db and ns.db.schematics and ns.db.schematics[line.spell]
		local left = S.CraftLeft(line.spell, line.n)
		if left > 0 and not seen[line.spell] then
			seen[line.spell] = true
			t.crafts[#t.crafts + 1] = { key = "craft", kind = "plan", spell = line.spell, n = left, name = ns.Plain(line.name or (sch and sch.name) or ""), prof = sch and sch.prof, profit = tonumber(line.profit) or 0,
				outlet = line.outlet, by = line.by }
		end
	end
	table.sort(t.crafts, function(a, b) return a.profit > b.profit end)
	for _, task in ipairs(S.Tasks()) do
		if task.key == "buy" then t.buy = task
		elseif task.key == "craft" and not seen[task.spell] then t.crafts[#t.crafts + 1] = task
		elseif task.key == "sell" then
			-- (Not what the gold cannot pay the deposit of.)
			if not task.costs then t.sell = task end
		elseif task.key == "undercut" then t.undercut = task
		elseif task.key == "other" then t.other = task end
	end
	-- What the plan sells is the guide's sell step: the same count (S.ToSell)
	-- in the minimap, the login's news and the home.
	local today = type(lists.today) == "table" and lists.today or nil
	local gold
	if today and tonumber(today.lines) ~= 0 then gold = tonumber(today.p50) or tonumber(today.mean) end
	if not gold and type(lists.plan) == "table" then gold = tonumber(lists.plan.profit) end
	t.gold = positive(gold) and gold or nil
	return t
end)

-- "38 g" / "38g", or silver and copper under a gold.
function S.GoldText(copper)
	local g = ns.Terminal and ns.Terminal.Gold and ns.Terminal.Gold(copper) or math.floor((tonumber(copper) or 0) / 10000 + 0.5)
	if g < 1 then return ns.Coins(copper) end
	return string.format(ns.T("%d g", "%dg"), g)
end

-- The three steps as words: "compra 6 materiali", "crea 5 Elixir e
-- un'altra ricetta", "vendi 4 prodotti" (nil for a step with nothing).
function S.StepWords(t)
	local buy, craft, sell
	if t.buy and (t.buy.count or 0) > 0 then
		buy = string.format(ns.T("compra %s", "buy %s"), t.buy.what == "bargains" and count(t.buy.count, "occasione", "occasioni", "bargain", "bargains")
			or count(t.buy.count, "materiale", "materiali", "material", "materials"))
	end
	local first = t.crafts[1]
	if first then
		local outlet = ns.CraftQueue and ns.CraftQueue.OutletText and ns.CraftQueue.OutletText(first) or ""
		craft = string.format(ns.T("crea %d %s%s", "craft %d %s%s"), first.n or 0, tostring(first.name or ""), outlet)
		if #t.crafts > 1 then
			craft = craft .. (#t.crafts == 2 and ns.T(" e un'altra ricetta", " and one more recipe")
				or string.format(ns.T(" e altre %d ricette", " and %d more recipes"), #t.crafts - 1))
		end
	end
	if t.sell and (t.sell.count or 0) > 0 then
		local what = count(t.sell.count, "oggetto", "oggetti", "item", "items")
		sell = string.format(ns.T("vendi %s", "sell %s"), what)
		-- (With the app the day's expected profit is said after.)
		if t.sell.gain and not t.gold then sell = string.format(ns.T("vendi %s, circa %s", "sell %s, about %s"), what, ns.Coins(t.sell.gain)) end
	end
	return buy, craft, sell
end

-- "Guadagno previsto circa 38 g" (nil without the day's number).
function S.GainText(t)
	if not t.gold then return nil end
	return string.format(ns.T("Guadagno previsto circa %s", "Expected profit about %s"), S.GoldText(t.gold))
end

-- The day in one sentence (nil when there is nothing to say):
--   "oggi compra 6 materiali, crea 5 Elixir, vendi 4 oggetti. Guadagno
--   previsto circa 38 g."
-- the first time "prima volta? Apri la casa d'aste: …". `hint`: with where
-- the next step is ("Clic sul pulsante della minimappa: il prossimo
-- passo.").
function S.DayLine(hint)
	local t = S.Today()
	if t.first then
		return ns.T("prima volta? Apri la casa d'aste: leggo tutti i prezzi in pochi secondi. Poi il tooltip di ogni oggetto ti dice cosa farne.",
			"first time? Open the auction house: I read all its prices in a few seconds. Then every item's tooltip tells you what to do with it.")
	end
	if t.other then return t.other.title .. ". " .. (t.other.detail or "") end
	local parts = {}
	-- Buy, craft, sell in this order, any of them missing (ipairs over
	-- the three values stopped at the first missing one: a day with
	-- nothing to buy said nothing at all).
	local buy, craft, sell = S.StepWords(t)
	for _, w in ipairs({ buy or false, craft or false, sell or false }) do if w then parts[#parts + 1] = w end end
	if #parts == 0 then return nil end
	local gain = S.GainText(t)
	-- (On old prices, dated.)
	local old = S.OldPrices()
	local line = ns.T("oggi ", "today ") .. table.concat(parts, ", ") .. (old and (" (" .. old .. ")") or "") .. "." .. (gain and (" " .. gain .. ".") or "")
	-- Where the steps are, one click away.
	if hint and ns.db and ns.db.settings.minimap ~= false then
		line = line .. " " .. ns.T("Clic sul pulsante della minimappa: il prossimo passo.", "Click the minimap button: the next step.")
	end
	return line
end

-- The undercut auctions the app found, in a sentence (nil for none), and
-- how many are worth chasing. Those not worth it (worth little, or the
-- cheaper ones sell far below the usual) are counted too, so the number
-- matches what the auction house shows, with where the reasons are.
function S.UndercutSentence()
	local d = ns.AppData()
	local undercut, hold = 0, 0
	for _, n in ipairs(d and d.notices or {}) do
		if n.kind == "undercut" then undercut = undercut + 1 end
		if n.kind == "undercut_hold" then hold = hold + 1 end
	end
	local line
	if undercut > 0 then
		line = string.format(ns.T("%s, secondo l'app: guardale nella scheda Aste della casa d'aste.", "%s, according to the app: see the auction house's Auctions tab."),
			S.UndercutWords(undercut))
	end
	if hold > 0 then
		local said = hold == 1 and ns.T("Un'altra tua asta ha qualcuno sotto, ma non conviene inseguirlo (/ac notices).", "One more auction of yours is undercut, but not worth chasing (/ac notices).")
			or string.format(ns.T("Altre %d tue aste hanno qualcuno sotto, ma non conviene inseguirlo (/ac notices).", "%d more auctions of yours are undercut, but not worth chasing (/ac notices)."), hold)
		if undercut == 0 then
			said = hold == 1 and ns.T("Una tua asta ha qualcuno sotto, ma non conviene inseguirlo, secondo l'app (/ac notices).", "One auction of yours is undercut, but not worth chasing, according to the app (/ac notices).")
				or string.format(ns.T("%d tue aste hanno qualcuno sotto, ma non conviene inseguirlo, secondo l'app (/ac notices).", "%d auctions of yours are undercut, but not worth chasing, according to the app (/ac notices)."), hold)
		end
		line = line and (line .. " " .. said) or said
	end
	return line, undercut
end

-- What probably sold while away, when the app said so (nil otherwise).
function S.SoldLine()
	local d = ns.AppData()
	for _, n in ipairs(d and d.notices or {}) do
		if n.kind == "sold" then return ns.Plain(n.text) end
	end
	return nil
end

-- The day and the undercuts in one sentence, as the login used to say
-- them in chat (the news at login is made of the same parts):
--   "oggi compra 6 materiali, crea 5 Elixir, vendi 4 oggetti. Guadagno
--   previsto circa 38 g. Clic sul pulsante della minimappa: il prossimo
--   passo."
-- the undercut auctions the app found at the end of it; with nothing else
-- to say, what probably sold while away. Returns it and the undercuts.
function S.LoginLine()
	local line = S.DayLine(true)
	local said, undercut = S.UndercutSentence()
	if said then line = line and (line .. " " .. said) or said end
	if not line then
		local d = ns.AppData()
		local first = d and d.notices and d.notices[1]
		if first and first.kind == "sold" then line = ns.Plain(first.text) end
	end
	return line, undercut
end

-- Upper case for the first letter of a line in the feed.
local function capital(s)
	return (tostring(s):gsub("^%l", string.upper))
end

-- The login's news (News.lua), where the long chat line of before went:
-- the day's plan, the undercut auctions the app found (in the middle of
-- the screen too, with the alert's sound, as before), what sold while
-- away, a newer version. Each replaces the one of the last login (its
-- key): read once, it stays read while it says the same.
function S.LoginNews()
	if not ns.Notify then return end
	-- (What a scan said is of its moment, "keep the window open" and the
	-- first step after it: at a login, or after a /reload, no longer true.)
	if ns.News then
		ns.News.Forget("first")
		ns.News.Forget("scan")
	end
	-- (Not on the usual prices alone, before any scan: Today and the bar say
	-- the one thing to do, and it is not to sell at a price nobody asks.)
	local day = not (S.OldPrices() and not ns.Scan.ForHouse(ns.Scan.Market())) and S.DayLine(false)
	if day then ns.Notify("plan", capital(day), { key = "plan", action = "today" }) end
	S.planOld = day and S.OldPrices() and true or nil
	local said, undercut = S.UndercutSentence()
	if said then
		ns.Notify("undercut", said, { key = "undercut", action = "sell", urgent = undercut > 0 or nil, short = undercut > 0 and S.UndercutWords(undercut) or nil,
			sound = undercut > 0 and ns.db.settings.alertSound ~= false })
	end
	-- What waits on the other characters: three of them at most, the rest on
	-- hover of Today's first line.
	local others = S.OtherLines()
	if others[1] then
		local more = #others - 3
		for k = #others, 4, -1 do others[k] = nil end
		ns.Notify("sold", ns.T("Altri personaggi", "Other characters") .. " - " .. table.concat(others, "; ")
			.. (more > 0 and string.format(ns.T("; e altri %d", "; and %d more"), more) or ""), { key = "others", action = "today" })
	elseif ns.News then
		ns.News.Forget("others")
	end
	local sold = S.SoldLine()
	if sold then ns.Notify("sold", sold, { key = "sold", action = "sell" }) end
	-- A new version of the app, else a newer addon heard of, or the
	-- reminder of an old release (Updates.lua).
	local update = S.UpdateLine() or (ns.Updates and ns.Updates.LoginLine())
	if update then ns.Notify("update", update, { key = "update" }) end
end

-- A newer desktop app the app's own check found (AppData `update`): the
-- addon cannot reach the internet, the app tells it. nil when there is
-- none.
function S.UpdateLine()
	local d = ns.AppFile()
	local u = d and type(d.update) == "table" and d.update
	local latest, current = u and u.v, u and u.cur
	local function version(v) return type(v) == "string" and v:match("^%d+%.%d+%.%d+$") ~= nil end
	if not (version(latest) and version(current)) or latest == current then return nil end
	return string.format(ns.T("È uscita Azeroth Capital %s (hai la %s): aggiornala dall'app.", "Azeroth Capital %s is out (you have %s): update it from the app."), latest, current)
end

ns.On("PLAYER_LOGIN", function()
	local function say()
		-- A player who had the addon's own panels: where everything is now,
		-- once (Core.lua dropped their settings at load).
		if ns.panelsRetired then
			ns.panelsRetired = nil
			ns.Print(ns.RetiredPanels())
		end
		S.LoginNews()
		-- In chat, at most one short line: what waits at the mailbox, else
		-- that there is news, and where.
		local line = S.WaitingText() or (ns.News and ns.News.LoginLine())
		if line then ns.Print(line) end
	end
	-- (What the day is worth asks thousands of merchants' goods, the week of
	-- every item of the house and each recipe known: weighed a little a frame
	-- before, never all in one. After the line, what the Market tab shows.)
	local function work(pause)
		local H = ns.History
		-- What the day's line is made of (Home.lua H.Ready), then the line
		-- from them (ns.Patiently: kept results, whatever the frames took).
		if ns.Home and ns.Home.Ready then ns.Home.Ready(pause) end
		pause(true, "day")
		ns.Safe(ns.Patiently, say)
		pause(true, "warm")
		if H and H.Warm then H.Warm(pause) end
	end
	if C_Timer and C_Timer.After then C_Timer.After(6, function() ns.Later("usual", work) end) else ns.Safe(say) end
end)

-- The gold at login, for the session's change.
ns.On("PLAYER_LOGIN", function() S.Start() end)

-- ------------------------------------------------------------------- sync

-- The game hands its data to the app only when it saves (a reload, a
-- logout), and reads the app's only when it loads: there is no live link,
-- for any addon. Sync makes it two clicks: the first saves and reloads;
-- the app imports the save and writes the new lists in a few seconds; the
-- second (the Next line's «Carica», on Today) loads them. The first press's time is kept
-- while the sync is pending, so data the app wrote after it counts as new.
-- What was open (the terminal) opens again after the reload.
local SYNC_WAIT = 15
local SYNC_MAX_LOADS = 2

function S.SyncPending()
	local sync = ns.db and ns.db.sync
	return type(sync) == "table" and ns.Now() - (tonumber(sync.at) or 0) < 600
end

function ns.Sync()
	if inCombat() then
		ns.Print(ns.T("Non in combattimento.", "Not in combat."))
		return false
	end
	if not ReloadUI then return false end
	-- No data from the app has ever been loaded: there is nothing to
	-- exchange, and a reload would only lead to «no new data». The first
	-- press says where the free app is (its link to copy); a second press
	-- soon after, from a player who has just installed it, reloads.
	if not ns.AppFile() and not S.SyncPending() then
		local asked = S.syncAsked and ns.Now() - S.syncAsked < 120
		if not asked then
			S.syncAsked = ns.Now()
			ns.Print(string.format(ns.T("Sincronizza serve all'app desktop gratuita (facoltativa): si scarica da %s. Senza app l'addon fa tutto da solo con i prezzi della casa d'aste. Già installata e aperta? Premi di nuovo: ricarico il gioco e leggo i suoi dati.",
				"Sync is for the free desktop app (optional): it downloads from %s. Without it the addon does everything by itself with the auction house's prices. Already installed and open? Press again: I reload the game and read its data."), ns.APP_DOWNLOAD))
			ns.CopyAppLink()
			if ns.Terminal and ns.Terminal.Refresh then ns.Safe(ns.Terminal.Refresh) end
			return false
		end
		S.syncAsked = nil
	end
	if S.SyncPending() then
		-- The second press loads: the first press's time stands.
		ns.db.sync.loads = (tonumber(ns.db.sync.loads) or 0) + 1
	else
		ns.db.sync = { at = ns.Now() }
	end
	ns.db.sync.terminal = (ns.Terminal and ns.Terminal.frame and ns.Terminal.frame:IsShown()) and (ns.Terminal.tab or "today") or nil
	ReloadUI()
	return true
end

ns.On("PLAYER_LOGIN", function()
	S.syncReady, S.syncNothing, S.syncDone = nil, nil, nil
	local sync = ns.db and ns.db.sync
	-- The terminal open before the reload opens again.
	local tab = type(sync) == "table" and sync.terminal
	if tab and ns.Terminal and ns.Terminal.Show then
		sync.terminal = nil
		local reopen = function()
			if inCombat() then return end
			ns.Terminal.Show()
			if ns.Terminal.Select and type(tab) == "string" then ns.Terminal.Select(tab) end
		end
		if C_Timer and C_Timer.After then C_Timer.After(1, function() ns.Safe(reopen) end) else ns.Safe(reopen) end
	end
	if not S.SyncPending() then
		if ns.db then ns.db.sync = nil end
		return
	end
	local d = ns.AppFile()
	if d and (tonumber(d.generated) or 0) >= (tonumber(sync.at) or 0) then
		-- The app's data is newer than the save that asked for it: loaded.
		-- The Next line says so (the login keeps the chat to one line at most).
		ns.db.sync = nil
		S.syncDone = ns.Now()
		return
	end
	if (tonumber(sync.loads) or 0) >= SYNC_MAX_LOADS then
		-- Loaded twice and still nothing new: the app is not writing.
		ns.db.sync = nil
		S.syncNothing = true
		return
	end
	local ready = function()
		if not S.SyncPending() then return end
		S.syncReady = true
		-- Today's Next line offers to load it.
		local T = ns.Terminal
		if T and T.ShowTab and not (T.frame and T.frame:IsShown()) then T.ShowTab("today") end
		if T and T.Refresh then T.Refresh() end
	end
	if C_Timer and C_Timer.After then C_Timer.After(SYNC_WAIT, function() ns.Safe(ready) end) else ready() end
end)

-- --------------------------------------------------------- time played
-- How long the character plays each day, how long with the auction house,
-- the mailbox and a profession window open, how many auctions, purchases,
-- crafts and cancellations, and in which hours (UTC) it was in game: the
-- app learns from it how often the player comes back to list again (the
-- length of auctions depends on it) and, later, what the minutes are
-- worth. One string a day, 35 days:
--   play[day] = "seconds:auction:mail:craft:posts:buys:crafts:cancels:hours"
local P = {}
ns.Play = P
P.DAYS = 35
P.GAP = 600 -- a pause longer than this between two events is not play
local FIELDS = { "seconds", "auction", "mail", "craft", "posts", "buys", "crafts", "cancels", "hours" }

local function today() return math.floor(ns.Now() / 86400) end

function P.Day(c, day)
	c = c or ns.Char()
	if not c then return nil end
	if type(c.play) ~= "table" then c.play = {} end
	local s = c.play[day or today()]
	local out = {}
	local i = 0
	for f in ((type(s) == "string" and s or "") .. ":"):gmatch("([^:]*):") do
		i = i + 1
		if FIELDS[i] then out[FIELDS[i]] = tonumber(f) or 0 end
	end
	for _, k in ipairs(FIELDS) do out[k] = out[k] or 0 end
	return out
end

local function save(c, day, d)
	local parts = {}
	for i, k in ipairs(FIELDS) do parts[i] = string.format("%d", math.floor(d[k] or 0)) end
	c.play[day] = table.concat(parts, ":")
	local oldest = day - P.DAYS + 1
	for k in pairs(c.play) do
		if type(k) ~= "number" or k < oldest then c.play[k] = nil end
	end
end

-- The day of `t` by the player's own calendar (the computer's clock):
-- «20261220». nil where the client gives no date.
function P.LocalDay(t)
	local fmt = date or (os and os.date)
	if not (fmt and tonumber(t)) then return nil end
	local ok, s = pcall(fmt, "%Y%m%d", t)
	return ok and s or nil
end

-- The seconds played today, the player's own day: those of the record above
-- turn at midnight UTC, in America the middle of the evening. Kept apart,
-- c.playToday = { d = the day, s = seconds }; a character with none yet has
-- those of the record.
function P.TodaySeconds(c)
	c = c or ns.Char()
	if not c then return 0 end
	local r, day = c.playToday, P.LocalDay(ns.Now())
	if type(r) ~= "table" or not day then return P.Day(c).seconds end
	return r.d == day and tonumber(r.s) or 0
end

-- Something happened in game: the time since the last event counts as
-- play (a long pause does not), the hour is marked.
P.last = nil
function P.Tick()
	local c = ns.Char()
	if not c then return end
	local now, day = ns.Now(), today()
	local d = P.Day(c, day)
	local since = P.last and now > P.last and math.min(now - P.last, P.GAP) or 0
	c.playToday = { d = P.LocalDay(now), s = math.min(86400, P.TodaySeconds(c) + since) }
	d.seconds = math.min(86400, d.seconds + since)
	P.last = now
	local hour = math.floor(now / 3600) % 24
	local bit = 2 ^ hour
	if math.floor(d.hours / bit) % 2 == 0 then d.hours = d.hours + bit end
	save(c, day, d)
end

function P.Count(what, n)
	local c = ns.Char()
	if not c then return end
	P.Tick()
	local day = today()
	local d = P.Day(c, day)
	d[what] = (d[what] or 0) + (n or 1)
	save(c, day, d)
end

-- Seconds a window stayed open: added when it closes.
P.opened = {}
local function openedAt(place) P.opened[place] = ns.Now() P.Tick() end
local function closed(place)
	local at = P.opened[place]
	P.opened[place] = nil
	if at then P.Count(place, math.min(ns.Now() - at, 4 * 3600)) end
end
for place, events in pairs({ auction = { "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED" }, mail = { "MAIL_SHOW", "MAIL_CLOSED" }, craft = { "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE" } }) do
	ns.On(events[1], function() ns.Safe(openedAt, place) end)
	ns.On(events[2], function() ns.Safe(closed, place) end)
end
ns.On("PLAYER_LOGIN", function() P.last = ns.Now() ns.Safe(P.Tick) end)
ns.On("PLAYER_MONEY", function() ns.Safe(P.Tick) end)
ns.On("BAG_UPDATE_DELAYED", function() ns.Safe(P.Tick) end)
ns.On("PLAYER_LOGOUT", function()
	for place in pairs(P.opened) do ns.Safe(closed, place) end
	ns.Safe(P.Tick)
end)

-- The hours in game (one bit an hour) of the days the character came to the
-- auction house, for the hours it lists at (Guard's G.MeasuredHours).
function P.DayMasks(c)
	c = c or ns.Char()
	if not (c and type(c.play) == "table") then return nil end
	local out = {}
	for day in pairs(c.play) do
		local d = P.Day(c, day)
		if d.auction > 0 or d.posts > 0 then out[#out + 1] = d.hours end
	end
	return out
end

-- Times a day the character came to the auction house, over the days it
-- did (runs of hours in game), once seven such days are known.
function P.SessionsPerDay(c)
	c = c or ns.Char()
	if not (c and type(c.play) == "table") then return nil end
	local counts = {}
	for day in pairs(c.play) do
		local d = P.Day(c, day)
		if d.auction > 0 or d.posts > 0 then
			local n, inside = 0, false
			for h = 0, 23 do
				local on = math.floor(d.hours / 2 ^ h) % 2 == 1
				if on and not inside then n = n + 1 end
				inside = on
			end
			if n > 1 and d.hours % 2 == 1 and math.floor(d.hours / 2 ^ 23) % 2 == 1 then n = n - 1 end
			counts[#counts + 1] = math.max(1, n)
		end
	end
	if #counts < 7 then return nil end
	table.sort(counts)
	return math.max(1, math.min(3, counts[math.floor(#counts / 2) + 1]))
end
