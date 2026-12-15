-- Azeroth Capital — "Prossimo passo" / "Next step": the one guide. A card
-- that says what to do now in plain words, one line, with one big button
-- that does it: where the step happens, the action itself (buy, craft,
-- post, collect, take from the bank); elsewhere, the way there (TomTom or
-- the map pin to the nearest place known) or, for a craft, a secure button
-- that opens the profession. Under it, at most three lines of what comes
-- after; at the bottom, the key that does the same as the button, or a
-- small button to choose one.
--
-- The order: new data from the app > the first step of the app's plan of
-- the day (while its data is fresh: one source for the next step, the
-- line the app ranks first, in its words) > the mail at the mailbox > buy
-- (the plan, the path to 300) > merchant reagents > the bank > craft (the
-- plan, the stock for the reset, the path) > sell (the bags, the reset's
-- lot of today) > undercuts > all done. Without the app, or with its data
-- older than STALE_HOURS, the addon's own order alone. Every press of the
-- button or the key is one action of yours, as Blizzard's rules ask;
-- nothing runs on its own.
--
-- The card is one of the optional panels: off by default, and then its
-- step is the Next line at the top of the terminal's Today tab (S.Next),
-- which the minimap button's click and /ac hud open. The card itself
-- shows only with the panels on. The day's plan goes in the news feed at
-- login (News.lua), and the key acts on the game's own windows
-- (ns.NextAction).

local _, ns = ...
local S = {}
ns.Session = S

local GOLD = "|cffd9b866"
local GREY = "|cff9d9d9d"
local GREEN = "|cff3fbf7f"
local ORANGE = "|cffff9030"
local WIDTH = 290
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

-- Hours since the app wrote its prices and lists (nil without them).
function S.DataAgeHours()
	local d = ns.AppData()
	local at = d and tonumber(d.generated)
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

-- The nearest place known of a kind ("auction", "mail", "bank",
-- "merchant", "trainer"); a merchant who sells `item` when given; for the
-- auction house, the one whose prices the app sent first.
function S.PlaceFor(kind, item)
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
	if kind == "auction" then
		local d = ns.AppData()
		local want = d and type(d.market) == "string" and d.market:match("(%a+)$")
		for _, p in ipairs(want and list or {}) do
			if (want == "neutral") == (p.h == "neutral") then return p end
		end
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
	local T = C_TradeSkillUI
	local info = T and T.GetBaseProfessionInfo and T.GetBaseProfessionInfo()
	if type(info) ~= "table" then return nil end
	return info.professionName, tonumber(info.skillLevel), tonumber(info.maxSkillLevel)
end

local function sameProfession(a, b)
	return a and b and (a == b or (ns.ProfessionSlug(a) ~= nil and ns.ProfessionSlug(a) == ns.ProfessionSlug(b)))
end

-- ----------------------------------------------------------------- tasks

-- The planned craft to make now at the open profession window: the one
-- picked in its panel when the bags allow it, else the first that can be
-- made. Reads only.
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

-- The crafts the bags allow now, in the guide's order: the plan's (the
-- most profitable first), the stock for the reset's, then a path's
-- stretch, or the recipe it asks to learn first. Each { spell, n, name,
-- prof, kind }; a recipe to learn: { kind = "learn", title, place, item }.
function S.Crafts()
	local out = {}
	local C = ns.CraftQueue
	if not C then return out end
	local d = ns.AppData()
	local lists = ns.Lists()
	local planned = {}
	local plan = {}
	for _, line in ipairs(lists.crafts or {}) do
		planned[line.spell] = true
		local sch = ns.db.schematics and ns.db.schematics[line.spell]
		local left = math.max(0, (tonumber(line.n) or 0) - C.Done(line.spell))
		local can = math.min(left, C.Craftable(line.spell) or 0)
		if can > 0 and sch then
			plan[#plan + 1] = { kind = "plan", spell = line.spell, n = can, name = ns.Plain(line.name or sch.name or ""), prof = sch.prof, profit = tonumber(line.profit) or 0,
				outlet = line.outlet, by = line.by }
		end
	end
	table.sort(plan, function(a, b) return a.profit > b.profit end)
	for _, k in ipairs(plan) do out[#out + 1] = k end
	-- The stock for the reset: what is still to make of it.
	for _, l in ipairs(d and type(d.reset) == "table" and type(d.reset.lines) == "table" and d.reset.lines or {}) do
		local spell = tonumber(l.spell)
		local sch = spell and ns.db.schematics and ns.db.schematics[spell]
		if spell and spell > 0 and sch and not planned[spell] then
			local left = math.max(0, (tonumber(l.n) or 0) - C.Done(spell))
			local can = math.min(left, C.Craftable(spell) or 0)
			if can > 0 then out[#out + 1] = { kind = "reset", spell = spell, n = can, name = ns.Plain(l.name or sch.name or ""), prof = sch.prof } end
		end
	end
	-- Without the app: the recipe that pays most and the bags allow, a
	-- day's sales at most.
	if not d and ns.Terminal and ns.Terminal.Recipes then
		for _, v in ipairs(ns.Terminal.Recipes(20)) do
			if (v.craftable or 0) > 0 then
				local n = v.craftable
				local sold = v.out and select(3, ns.GetPrice(v.out))
				if sold then n = math.max(1, math.min(n, math.floor(sold))) end
				local sch = ns.db.schematics and ns.db.schematics[v.spell]
				out[#out + 1] = { kind = "profit", spell = v.spell, n = n, name = ns.Plain(v.name or ""), prof = sch and sch.prof }
				break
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
			out[#out + 1] = { kind = "rank", name = tostring(step.rank.step.n), prof = p.name, places = step.rank.step.places }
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
		elseif step and not step.known and step.learn and ns.Leveling and ns.Leveling.LearnTitle then
			-- The path's next recipe is still to learn: that comes first.
			local learn = step.learn
			local title = ns.Leveling.LearnTitle(step.row)
			local inBags = learn.item and (tonumber(learn.have) or 0) > 0
			if title then
				out[#out + 1] = { kind = "learn", title = title, prof = p.name, item = learn.item,
					place = not inBags and (learn.how == "vendor" and "merchant" or learn.how == "auction" and "auction") or nil }
			end
		end
	end
	return out
end

-- The first step of the app's plan of the day (its `today.first`: the
-- line the app ranks first, { k, i, s, n, g, v, t }), while the app's data
-- is fresh and the step is not done yet; nil without the app, with data
-- older than STALE_HOURS, or with nothing to do.
function S.PlanStep()
	local d = ns.AppData()
	local age = d and S.DataAgeHours()
	if not age or age > STALE_HOURS then return nil end
	local today = ns.Lists().today
	local f = type(today) == "table" and type(today.first) == "table" and today.first or nil
	if not (f and type(f.t) == "string" and f.t ~= "" and type(f.k) == "string") then return nil end
	local n, item = tonumber(f.n) or 0, tonumber(f.i)
	-- Done since the app made its plan: the crafts made, the units bought,
	-- the goods sold.
	if f.k == "craft" or f.k == "cooldown" then
		local C = ns.CraftQueue
		local spell = tonumber(f.s)
		if n > 0 and spell and spell > 0 and C and C.Done and C.Done(spell) >= n then return nil end
	elseif f.k == "flip" or f.k == "disenchant" or f.k == "carry" then
		local bought = (ns.Queue and ns.Queue.Ledger and ns.Queue.Ledger().bought) or {}
		if n > 0 and item and (bought[item] or 0) >= n then return nil end
	elseif f.k == "resale" then
		if n > 0 and item and bagCount(item) >= n then return nil end
	elseif f.k == "sell" then
		-- Held in the bank still counts: the step says to take it first.
		if item and heldCount(item) == 0 then return nil end
	end
	return f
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
	elseif f.k == "resale" then
		place = "merchant"
	elseif (f.k == "craft" or f.k == "cooldown") and not positive(tonumber(f.g)) then
		place = "craft"
	else
		place = "auction"
	end
	local gain = tonumber(f.v)
	local detail
	if gain and gain ~= 0 then
		-- Under a gold in silver and copper, else in whole gold.
		local amount = math.abs(gain) < 10000 and ns.Coins(gain) or S.GoldText(gain)
		detail = f.k == "sell" and string.format(ns.T("Dal piano dell'app · in più rispetto al mercante: circa %s", "From the app's plan · over a merchant's price: about %s"), amount)
			or string.format(ns.T("Dal piano dell'app · guadagno previsto circa %s", "From the app's plan · expected gain about %s"), amount)
	else
		detail = ns.T("Dal piano dell'app", "From the app's plan")
	end
	local title = ns.Plain(f.t)
	if fromBank then title = title .. ns.T(" · prima prendilo dalla banca", " · take it from the bank first") end
	return { key = "plan", kind = f.k, place = place, item = item, spell = tonumber(f.s), n = tonumber(f.n), prof = place == "craft" and sch and sch.prof or nil,
		title = title, detail = detail, bank = fromBank or nil }
end

-- What there is to sell, by one rule for the guide, the minimap, the login
-- and the home: with the app's data, each product of its post list and
-- today's lot of the stock for the reset, held in the bags or the bank
-- (what was bought to disenchant is never for sale); without it, what the
-- bags hold that the addon's own prices say to post. { n = items, bags =
-- of them in the bags, bank = of them in the bank only }.
function S.ToSell()
	local out = { n = 0, bags = 0, bank = 0 }
	local Q = ns.Queue
	if not ns.AppData() then
		out.n = #(Q and Q.OwnPosts and Q.OwnPosts() or {})
		out.bags = out.n
		return out
	end
	local keep = ns.Disenchant and ns.Disenchant.Held and ns.Disenchant.Held() or {}
	local N2 = ns.Native
	local seen = {}
	local function add(i)
		-- (A trade good of a profession not read yet gets no sell advice:
		-- the count says what the key and the corners say.)
		if not i or seen[i] or keep[i] or (N2 and N2.UnreadFor and N2.UnreadFor(i)) then return end
		seen[i] = true
		if bagCount(i) > 0 then
			out.bags = out.bags + 1
		elseif heldCount(i) > 0 then
			out.bank = out.bank + 1
		else
			return
		end
		out.n = out.n + 1
	end
	for _, l in ipairs(ns.Lists().posts or {}) do add(l.i) end
	for _, l in ipairs(Q and Q.ResetLots and Q.ResetLots() or {}) do add(l.i) end
	return out
end

-- What there is to do, in the guide's order. Each task: { key, title,
-- place (where it is done), and what its action needs }. Reads only.
function S.Tasks()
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
	local other = d and Q and Q.OtherEconomy and Q.OtherEconomy()
	if other then
		add({ key = "other", title = string.format(ns.T("Le liste dell'app sono per %s", "The app's lists are for %s"), other),
			detail = ns.T("Nell'app passa al mercato di questo personaggio, poi Sincronizza nel terminale.", "In the app switch to this character's market, then Sync in the terminal.") })
		return tasks
	end
	-- One source for the next step: the app's plan first, while fresh.
	local step = S.PlanStep()
	if step then table.insert(tasks, S.syncReady and 2 or 1, S.PlanTask(step)) end
	local lists = ns.Lists()
	local bought = (Q and Q.Ledger and Q.Ledger().bought) or {}

	-- Prices: without the app, a scan of the house the player belongs to.
	if not d then
		local scan = ns.Scan and ns.Scan.ForHouse(ns.Scan.Market())
		if not scan or ns.Now() - (tonumber(scan.at) or 0) > 12 * 3600 then
			add({ key = "prices", place = "auction", title = ns.T("Apri la casa d'aste: leggo tutti i prezzi in pochi secondi", "Open the auction house: I read all its prices in a few seconds") })
		end
	end

	-- Buy: the plan's complete sets at auction and at a merchant (only the
	-- crafts the gold and the listings can complete), the path's, the
	-- addon's own bargains.
	local auction, vendor = 0, {}
	local sets = d and ns.Sets and ns.Sets.Compute()
	for _, l in ipairs(sets and ns.Sets.All(sets) or {}) do
		if l.need > 0 then
			if l.vendor then
				vendor[#vendor + 1] = l
			elseif positive(l.max) then
				auction = auction + 1
			end
		end
	end
	local held = sets and ns.Sets.WhyLine(sets)
	-- The path's purchases: none when the gold less the reserve does not
	-- pay its next step, which says what to sell first instead.
	local path, capital = 0, nil
	if ns.Leveling and ns.Leveling.ShoppingLeft then path, capital = ns.Leveling.ShoppingLeft() end
	path = path or 0
	if capital then add({ key = "capital", title = capital }) end
	local deals = (not d and ns.History) and (#ns.History.Deals() + #ns.History.Carry()) or 0
	if auction + path + deals > 0 then
		local title
		if auction > 0 and ns.AuctionUI and ns.AuctionUI.BuyWithAuctionator and ns.AuctionUI.BuyWithAuctionator() then
			title = string.format(ns.T("Compra %s con la lista di Auctionator", "Buy %s with Auctionator's list"), count(auction, "materiale", "materiali", "material", "materials"))
		elseif auction + path > 0 then
			title = string.format(ns.T("Compra %s alla casa d'aste", "Buy %s at the auction house"), count(auction + path, "materiale", "materiali", "material", "materials"))
		else
			title = string.format(ns.T("Compra %s alla casa d'aste", "Buy %s at the auction house"), count(deals, "occasione", "occasioni", "bargain", "bargains"))
		end
		add({ key = "buy", place = "auction", title = title, auctionator = auction > 0 and ns.AuctionUI.BuyWithAuctionator() or nil,
			count = auction + path > 0 and auction + path or deals, what = auction + path > 0 and "materials" or "bargains", detail = held or nil })
		held = nil
	end
	if #vendor > 0 then
		add({ key = "merchant", place = "merchant", item = vendor[1].i,
			title = string.format(ns.T("Compra %s da un mercante", "Buy %s from a merchant"), count(#vendor, "reagente", "reagenti", "reagent", "reagents")) })
	end
	-- Gear to buy at auction and disenchant (an enchanter's; the app's or
	-- the addon's own from its scan).
	local toDisenchant = 0
	for _, l in ipairs(Q and Q.Deals and Q.Deals() or {}) do
		if l.de then toDisenchant = toDisenchant + math.max(0, (tonumber(l.n) or 0) - (d and bought[l.i] or 0)) end
	end
	if toDisenchant > 0 then
		add({ key = "debuy", place = "auction", count = toDisenchant,
			title = string.format(ns.T("Compra %s da disincantare all'asta", "Buy %s to disenchant at the auction house"), count(toDisenchant, "oggetto", "oggetti", "item", "items")) })
	end
	-- The best of the goods a merchant sells for less than the auction house
	-- nets (Resale.lua): never the merchant errand's purchase, which buys
	-- the plan's reagents only; the player buys these at the merchant.
	local resale = ns.Resale and ns.Resale.List(1)[1]
	if resale then
		-- A merchant of the world catalogue: its own place, for «Portami lì».
		add({ key = "resale", place = "merchant", item = resale.i, spot = resale.place, title = ns.Resale.TaskText(resale) })
	end

	-- The bank: what the plan still needs and what is to be sold now.
	local inBank = E and E.InBank and E.InBank() or {}
	if #inBank > 0 or (S.at == "bank" and E and E.bankRunning) then
		local n = 0
		for _, e in ipairs(inBank) do n = n + e.n end
		add({ key = "bank", place = "bank", title = string.format(ns.T("Prendi %s dalla banca", "Take %s from the bank"), count(math.max(n, 1), "oggetto", "oggetti", "item", "items")) })
	end
	-- Mail away from the mailbox: purchases and gold waiting.
	if S.at ~= "mail" and HasNewMail and HasNewMail() then
		add({ key = "mailgo", place = "mail", title = ns.T("Ritira la posta alla cassetta", "Collect your mail at a mailbox") })
	end

	-- Craft: the plan's, the reset's, the path's.
	for _, k in ipairs(S.Crafts()) do
		if k.kind == "rank" then
			add({ key = "rank", place = "trainer", title = string.format(ns.T("Impara %s dall'istruttore", "Learn %s at the trainer"), k.name), places = k.places })
		elseif k.kind == "learn" then
			add({ key = "learn", place = k.place, item = k.item, prof = k.prof, title = k.title })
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
		local title = string.format(ns.T("Metti all'asta %s", "Post %s"), count(sell.n, "oggetto", "oggetti", "item", "items"))
		if sell.bank > 0 then title = title .. string.format(ns.T(" (%d da prendere in banca)", " (%d to take from the bank)"), sell.bank) end
		add({ key = "sell", place = "auction", count = sell.n, bank = sell.bank, title = title })
	end

	-- Undercuts the app saw, until the Undercut tab has checked them.
	local undercut = 0
	for _, n in ipairs(d and d.notices or {}) do
		if n.kind == "undercut" then undercut = undercut + 1 end
	end
	if undercut > 0 and not (Q and Q.checkedAt and Q.checkedAt >= (tonumber(d.generated) or 0)) then
		add({ key = "undercut", place = "auction", count = undercut, title = string.format(ns.T("Ricontrolla le tue aste: %s", "Check your auctions: %s"), S.UndercutWords(undercut)) })
	end
	-- A planned craft whose set cannot be completed, when nothing else is
	-- to buy: last, so it holds up nothing.
	if held then add({ key = "sets", title = held }) end
	return tasks
end

-- --------------------------------------------------------------- the card

-- The auction panel's state as the guide's step at the auction house.
local function auctionTitle()
	local Q, UI = ns.Queue, ns.AuctionUI
	if Q.Searching() then return ns.T("Cerco i prezzi alla casa d'aste…", "Checking the prices at the auction house…") end
	local n = Q.Remaining()
	if n == 0 then
		local nextTab = UI.NextTab and UI.NextTab()
		if nextTab then return string.format(ns.T("Avanti con %s", "On to %s"), UI.TabLabel(nextTab)) end
		return nil
	end
	if Q.mode == "buy" then
		local shop = true
		for _, e in ipairs(Q.entries) do if e.kind ~= "shop" then shop = false end end
		return string.format(ns.T("Compra %s alla casa d'aste", "Buy %s at the auction house"), shop and count(n, "materiale", "materiali", "material", "materials") or count(n, "oggetto", "oggetti", "item", "items"))
	elseif Q.mode == "post" then
		return string.format(ns.T("Metti all'asta %s", "Post %s"), count(n, "oggetto", "oggetti", "item", "items"))
	end
	return string.format(ns.T("Annulla %s", "Cancel %s"), count(n, "asta con qualcuno sotto di te", "aste con qualcuno sotto di te", "undercut auction", "undercut auctions"))
end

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

-- The card: { title, after = {…}, note, button = { kind, label, enabled,
-- … }, at }. `kind`: "action" (the step where you stand), "go" (the way
-- there), "open" (a profession, by its secure button), "reload" (the app's
-- new data), "none".
function S.Card()
	local card = { after = {} }
	local tasks = S.Tasks()
	local d = ns.AppData()
	local current
	-- The first time: no prices and no app yet.
	if not d and not (ns.Scan and ns.Scan.Last()) and not S.syncReady then
		card.first = true
		card.title = ns.T("Per cominciare", "To start")
		local key = S.Key()
		card.after = {
			"|cff9d9d9d•|r " .. ns.T("Apri la casa d'aste: leggo tutti i prezzi in pochi secondi", "Open the auction house: I read all its prices in a few seconds"),
			(key and (ns.TICK .. " ") or "|cff9d9d9d•|r ") .. ns.T("Scegli un tasto per il Prossimo passo (facoltativo)", "Choose a key for the Next step (optional)"),
			"|cff9d9d9d•|r " .. ns.T("App desktop gratuita (facoltativa): ", "Free desktop app (optional): ") .. ns.APP_URL,
		}
		-- The app's link, to copy (the game cannot open it).
		card.link = true
		-- At the auction house already, the scan is on its way: no button.
		current = S.at == "auction" and { key = "other" } or { key = "prices", place = "auction" }
	end
	local Q, UI = ns.Queue, ns.AuctionUI
	local pending = Q and (Q.pending or (Q.postWarning and Q.postWarning.awaitingConfirm))
	-- At the auction house with its panel open, the panel is in charge of
	-- the auction house's steps: they are not repeated here.
	local panel = S.at == "auction" and UI and UI.frame and UI.frame:IsShown()
	if panel then
		local rest = {}
		for _, t in ipairs(tasks) do if t.place ~= "auction" then rest[#rest + 1] = t end end
		tasks = rest
	end
	if not current and tasks[1] and tasks[1].key == "sync" and not pending then current = tasks[1] end
	-- Where you stand: that place's step, done there.
	if not current and panel then
		local title = not UI.nothing and auctionTitle()
		if title then
			current = { key = "auction", place = "auction", title = title, here = true }
		end
	elseif not current and S.at == "craft" then
		local k = craftHere()
		if k then
			current = { key = "craft", place = "craft", spell = k.spell, n = k.n, kind = k.kind, here = true,
				title = string.format(ns.T("Crea %d %s%s", "Craft %d %s%s"), k.n, k.name or "", ns.CraftQueue.OutletText(k)) }
		end
	elseif not current and S.at == "auction" then
		-- At the auction house without the panel: its own step (buy, sell,
		-- the undercuts) before one elsewhere.
		for _, t in ipairs(tasks) do
			if t.place == "auction" then
				current = t
				break
			end
		end
	elseif not current and S.at then
		for _, t in ipairs(tasks) do
			if t.place == S.at and t.key ~= "craft" and t.key ~= "learn" then
				local E = ns.Errands
				local doable = (S.at == "mail" and t.key == "mail")
					or (S.at == "merchant" and t.key == "merchant" and E and #E.VendorList() > 0)
					or (S.at == "bank" and E and (E.bankRunning or #E.InBank() > 0))
				if doable then
					current = t
					current.here = true
					break
				end
			end
		end
	end
	current = current or tasks[1]
	if not current then
		card.done = true
		card.title = ns.T("Tutto fatto per oggi", "All done for today")
		local gold = S.SessionGold()
		card.after[1] = gold and (string.format(ns.T("Oro in questa sessione: %s", "Gold this session: %s"), gold)) or nil
	elseif not card.first then
		card.title = current.title
		card.detail = current.detail
		for _, t in ipairs(tasks) do
			if #card.after >= 3 then break end
			if t ~= current then card.after[#card.after + 1] = t.title end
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
		card.note = ORANGE .. (d and ns.T("L'app non ha scritto dati nuovi: è aperta? Poi Sincronizza nel terminale.", "The app wrote no new data: is it open? Then Sync in the terminal.")
			or string.format(ns.T("L'app non ha scritto dati: è installata e aperta? Si scarica da %s.", "The app wrote no data: is it installed and open? It downloads from %s."), ns.APP_DOWNLOAD)) .. "|r"
		card.link = not d or nil
	else
		local age = S.DataAgeHours()
		if age and age > STALE_HOURS then
			card.note = ORANGE .. string.format(ns.T("Dati dell'app di %d ore fa: aprila, poi Sincronizza nel terminale.", "The app's data is %d hours old: open it, then Sync in the terminal."), math.floor(age)) .. "|r"
		end
	end
	return card
end

-- The big button for a step.
function S.ButtonFor(t)
	if not t then return { kind = "none" } end
	if t.key == "sync" then return { kind = "reload", label = ns.T("Carica", "Load") } end
	if t.key == "other" or t.key == "capital" or t.key == "disenchant" then return { kind = "none" } end
	-- At a merchant already: its goods' labels say what to buy, the click is
	-- the player's.
	if (t.key == "resale" or (t.key == "plan" and t.kind == "resale")) and S.at == "merchant" then return { kind = "none" } end
	local E, C = ns.Errands, ns.CraftQueue
	if t.here then
		if t.place == "auction" then
			local label, enabled = ns.AuctionUI.PrimaryLabel()
			return { kind = "action", at = "auction", label = label, enabled = enabled }
		elseif t.place == "craft" then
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
	-- panel opens on it.
	if t.place == "auction" and S.at == "auction" then
		if t.auctionator then return { kind = "none" } end
		return { kind = "action", at = "auction", label = ns.T("Apri il Pannello asta", "Open the Auction panel"), enabled = true }
	end
	-- A craft away from its profession window: open it (a secure button).
	if t.place == "craft" and t.prof then
		local name = S.ProfessionName(t.prof)
		if name then return { kind = "open", label = string.format(ns.T("Apri %s", "Open %s"), name), prof = name } end
	end
	local place
	if t.key == "rank" then
		place = ns.Places and ns.Places.ForRank and ns.Places.ForRank(t.places)
	elseif t.place then
		-- A task that names a merchant of the world catalogue goes to it.
		place = t.spot or S.PlaceFor(t.place, t.item)
	end
	if place and (tonumber(place.map) or 0) > 0 then
		return { kind = "go", label = ns.T("Portami lì", "Take me there"), place = place }
	end
	return { kind = "none" }
end

-- The home's Next line (the terminal's Today tab): the card's step and
-- its one button. With the panels off, at the auction house the button
-- does what the key does there (the next search, the quantity, the next
-- thing to sell put in the game's sell window), never the optional Auction
-- panel; elsewhere it is the card's: the errand where the player stands
-- (mail, bank, merchant), the craft at the profession window, the way
-- there, the profession opened (a secure button), the app's new data.
-- { title, detail, button = { kind, label, enabled, prof, place }, first,
-- done, task }; `kind` "key" for the key's own action.
function S.Next()
	local card = S.Card()
	local out = { title = card.title, first = card.first, done = card.done, task = card.task, button = card.button or { kind = "none" } }
	if card.note then
		out.detail = card.note
	elseif card.detail then
		out.detail = GREY .. card.detail .. "|r"
	elseif card.done or card.first then
		out.detail = card.after[1]
	elseif card.after[1] then
		out.detail = GREY .. ns.T("Poi: ", "Then: ") .. "|r" .. card.after[1]
	end
	local t = card.task
	if not ns.PanelsOn() and S.at == "auction" and t and t.place == "auction" then
		out.button = { kind = "key", label = ns.T("Avanti alla casa d'aste", "Next at the auction house"), enabled = true }
	end
	return out
end

-- ------------------------------------------------------------ the action

-- One step: the button and the key both come here. `direct`: from a
-- button on screen (the key first shows the card when it is hidden, unless
-- there is an action to do where the player stands).
--
-- With the panels off (the default) and the card not called up, the key
-- works on the game's own windows and never opens one of the addon's: at
-- the auction house it searches the next shopping chip, writes the
-- quantity, puts the next thing to sell in the sell window; at a
-- profession it picks the next planned recipe (its quantity written).
-- Buying, posting, cancelling and crafting stay the game's buttons. The
-- errands where you stand (mail, bank, merchant) still run from it; the
-- rest is said in one chat line, with the way there when it is known.
function ns.NextAction(direct)
	if inCombat() then return "combat" end
	local native = not direct and not ns.PanelsOn() and not (S.frame and S.frame:IsShown())
	if native and ns.Native and ns.Native.Next then
		local did = ns.Native.Next()
		if did then return did end
	end
	local card = S.Card()
	local b = card.button or { kind = "none" }
	if native then
		if b.kind == "reload" then return ns.Sync() and "reload" or "idle" end
		if b.kind == "go" then return (ns.Places and ns.Places.Go(b.place)) and "go" or "idle" end
		local errand = b.kind == "action" and (b.at == "mail" or b.at == "bank" or b.at == "merchant")
		if not errand then
			if card.title then ns.Print(card.title) end
			return "said"
		end
	elseif not direct and not (S.frame and S.frame:IsShown()) and b.kind ~= "action" then
		S.Show(true)
		return "shown"
	end
	if b.kind == "reload" then return ns.Sync() and "reload" or "idle" end
	if b.kind == "go" then
		return (ns.Places and ns.Places.Go(b.place)) and "go" or "idle"
	end
	if b.kind ~= "action" then
		-- The key cannot open a profession (only a secure button can): the
		-- card, with that button, comes up instead.
		S.Show(not direct)
		return b.kind == "open" and "open" or "idle"
	end
	if b.at == "auction" then
		local UI = ns.AuctionUI
		-- Another addon may hide the game's auction window and show its own:
		-- the panel then moves to the screen, so the key never acts unseen.
		if UI.frame and UI.frame:IsShown() and UI.frame.IsVisible and UI.frame:IsVisible() == false then
			UI.frame:SetParent(UIParent)
			UI.frame:Show()
		end
		if not (UI.frame and UI.frame:IsShown()) then
			UI.Show(true)
			return "opened"
		end
		local did = UI.Primary()
		UI.Refresh()
		return did and "auction" or "idle"
	elseif b.at == "craft" then
		local C = ns.CraftQueue
		if C.pending then return "busy" end
		local did
		if b.craft == "plan" then
			local _, idx = plannedHere()
			if idx then C.selected = idx end
			did = C.CraftSelected()
		else
			local k = craftHere()
			did = k and C.CraftSpell(k.spell, k.n, k.name)
		end
		if C.Refresh then C.Refresh() end
		return did and "craft" or "idle"
	elseif b.at == "mail" then
		local E = ns.Errands
		if E.mailRunning then return "busy" end
		E.StartCollect(false)
		return "mail"
	elseif b.at == "merchant" then
		local E = ns.Errands
		E.BuyNext()
		if E.RefreshMerchant then E.RefreshMerchant() end
		return "merchant"
	elseif b.at == "bank" then
		local E = ns.Errands
		if E.bankRunning then return "busy" end
		E.StartBank(false)
		return "bank"
	end
	return "idle"
end

-- Key bindings (Options → Keybindings → AddOns) and macros.
BINDING_HEADER_AZEROTHCAPITAL = "Azeroth Capital"
BINDING_NAME_AZEROTHCAPITAL_NEXT = ns.T("Prossimo passo", "Next step")
function AzerothCapital_Next()
	ns.Safe(ns.NextAction)
	ns.Safe(S.Refresh)
end
-- The card's button and the terminal's: the same step, on screen.
function S.Press()
	ns.Safe(ns.NextAction, true)
	ns.Safe(S.Refresh)
	if ns.Terminal and ns.Terminal.Refresh then ns.Safe(ns.Terminal.Refresh) end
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

-- ---------------------------------------------------------------- the key

-- The key of the Next step, as the game shows it ("F"), or nil.
function S.Key()
	local key = GetBindingKey and GetBindingKey("AZEROTHCAPITAL_NEXT")
	if not key then return nil end
	return (GetBindingText and GetBindingText(key)) or key
end

-- "the F key", or how to choose one (the Keybindings menu is never needed).
function S.KeyHint()
	local key = S.Key()
	if key then return string.format(ns.T("Tasto %s: fa il prossimo passo.", "Key %s: does the next step."), key) end
	return ns.T("Scegli un tasto", "Choose a key")
end

local MODIFIERS = { LSHIFT = true, RSHIFT = true, LCTRL = true, RCTRL = true, LALT = true, RALT = true, LMETA = true, RMETA = true, UNKNOWN = true }

-- "Choose a key": the card waits for the next key press and binds the
-- Next step to it (Escape cancels). Out of combat only.
function S.ChooseKey()
	if inCombat() or not (SetBinding and SaveBindings and S.frame) then return false end
	local f = S.frame
	S.capturing = { at = ns.Now() }
	S.keyNote = nil
	if f.EnableKeyboard then f:EnableKeyboard(true) end
	if f.SetPropagateKeyboardInput then f:SetPropagateKeyboardInput(false) end
	f:SetScript("OnKeyDown", function(_, key) ns.Safe(S.KeyPressed, key) end)
	-- A key never pressed does not hold the keyboard: it gives up.
	local token = S.capturing
	if C_Timer and C_Timer.After then
		C_Timer.After(16, function()
			if S.capturing == token and ns.Now() - token.at >= 15 then S.StopCapture() S.Refresh() end
		end)
	end
	S.Refresh()
	return true
end

function S.StopCapture()
	S.capturing = nil
	local f = S.frame
	if not f then return end
	f:SetScript("OnKeyDown", nil)
	if f.EnableKeyboard then f:EnableKeyboard(false) end
end

-- A key pressed while choosing: bound (with its modifiers), replacing the
-- Next step's previous key. Returns what happened.
function S.KeyPressed(key)
	if not S.capturing or type(key) ~= "string" then return "ignored" end
	if key == "ESCAPE" then
		S.StopCapture()
		S.Refresh()
		return "cancelled"
	end
	if MODIFIERS[key] then return "waiting" end
	local combo = ((IsAltKeyDown and IsAltKeyDown()) and "ALT-" or "") .. ((IsControlKeyDown and IsControlKeyDown()) and "CTRL-" or "")
		.. ((IsShiftKeyDown and IsShiftKeyDown()) and "SHIFT-" or "") .. key
	S.StopCapture()
	if inCombat() then S.Refresh() return "combat" end
	local was = GetBindingAction and GetBindingAction(combo) or ""
	for _, old in ipairs({ GetBindingKey and GetBindingKey("AZEROTHCAPITAL_NEXT") }) do
		if old ~= combo then SetBinding(old) end
	end
	local ok = SetBinding(combo, "AZEROTHCAPITAL_NEXT")
	if ok then
		SaveBindings((GetCurrentBindingSet and GetCurrentBindingSet()) or 1)
		if type(was) == "string" and was ~= "" and was ~= "AZEROTHCAPITAL_NEXT" then
			local name = _G["BINDING_NAME_" .. was] or was
			S.keyNote = string.format(ns.T("%s prima faceva «%s».", "%s used to do “%s”."), combo, tostring(name))
		end
	end
	S.Refresh()
	return ok and "bound" or "failed"
end

-- ------------------------------------------------------------- the panel

local function savePosition(f)
	local point, _, relative, x, y = f:GetPoint()
	if point then ns.db.settings.hudPos = { point, relative, x, y } end
end

-- The secure button that opens a profession (a spell only a secure button
-- may cast). It sits over the card's big button out of combat, and leaves
-- the card when combat starts, so the card itself is never protected.
local function secureButton()
	if S.secure then return S.secure end
	if inCombat() or not S.frame then return nil end
	local b = CreateFrame("Button", "AzerothCapitalGuideOpen", S.frame, "SecureActionButtonTemplate,UIPanelButtonTemplate")
	b:RegisterForClicks("AnyUp", "AnyDown")
	b:SetAttribute("type", "spell")
	b:Hide()
	S.secure = b
	return b
end

local function detachSecure()
	local b = S.secure
	if not b then return end
	b:Hide()
	b:ClearAllPoints()
	if b.SetParent then b:SetParent(UIParent) end
	b.attached = nil
end

local function build()
	local f = CreateFrame("Frame", "AzerothCapitalNextStep", UIParent, "BasicFrameTemplateWithInset")
	f:SetSize(WIDTH, 120)
	f:SetFrameStrata("MEDIUM")
	f:SetClampedToScreen(true)
	f:SetMovable(true)
	f:EnableMouse(true)
	f:RegisterForDrag("LeftButton")
	f:SetScript("OnDragStart", function(self) self:StartMoving() end)
	f:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		ns.Safe(savePosition, self)
	end)
	local pos = ns.db.settings.hudPos
	if type(pos) == "table" and type(pos[1]) == "string" then
		f:SetPoint(pos[1], UIParent, pos[2] or pos[1], tonumber(pos[3]) or 0, tonumber(pos[4]) or 0)
	else
		f:SetPoint("TOPRIGHT", UIParent, "TOPRIGHT", -24, -250)
	end
	f.title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	f.title:SetPoint("TOP", f, "TOP", 0, -5)
	-- The step, large; under it what comes after.
	f.step = f:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
	f.step:SetWidth(WIDTH - 24)
	f.step:SetJustifyH("LEFT")
	if f.step.SetWordWrap then f.step:SetWordWrap(true) end
	f.lines = {}
	for r = 1, 4 do
		local l = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		l:SetWidth(WIDTH - 24)
		l:SetJustifyH("LEFT")
		if l.SetWordWrap then l:SetWordWrap(true) end
		f.lines[r] = l
	end
	f.note = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	f.note:SetWidth(WIDTH - 24)
	f.note:SetJustifyH("LEFT")
	if f.note.SetWordWrap then f.note:SetWordWrap(true) end
	-- The big button: the step itself, the way there or the app's new data.
	f.button = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.button:SetSize(WIDTH - 24, 28)
	f.button:SetScript("OnClick", function() S.Press() end)
	-- The free app's link, to copy (the first time, or when it is missing).
	f.link = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.link:SetSize(WIDTH - 24, 18)
	f.link:SetText(ns.T("Copia il link dell'app gratuita", "Copy the free app's link"))
	f.link:SetScript("OnClick", function() ns.CopyAppLink() end)
	f.link:Hide()
	-- At the bottom: the key, or a small button to choose one.
	f.key = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.key:SetSize(WIDTH - 24, 18)
	f.key:SetScript("OnClick", function()
		if S.capturing then S.StopCapture() S.Refresh() else ns.Safe(S.ChooseKey) end
	end)
	-- Closing it is remembered; the minimap button and the key bring it back.
	if type(f.CloseButton) == "table" and f.CloseButton.HookScript then
		f.CloseButton:HookScript("OnClick", function() ns.db.settings.hud = false end)
	end
	f:SetScript("OnHide", function()
		if S.capturing then S.StopCapture() end
		if S.secure and not inCombat() then S.secure:Hide() end
	end)
	f:Hide()
	return f
end

local function place(widget, f, y, height)
	widget:ClearAllPoints()
	widget:SetPoint("TOPLEFT", f, "TOPLEFT", 12, y)
	return y - height
end

local function textHeight(fs, fallback)
	local h = fs.GetStringHeight and fs:GetStringHeight()
	return (type(h) == "number" and h > 0) and h or fallback
end

function S.Refresh()
	local f = S.frame
	if not (f and f:IsShown()) then return end
	local gold = S.SessionGold()
	f.title:SetText(ns.T("Prossimo passo", "Next step") .. (gold and ("  ·  " .. gold) or ""))
	local card = S.Card()
	S.card = card
	local y = -30
	f.step:SetText(card.title or "")
	y = place(f.step, f, y, textHeight(f.step, 16)) - 4
	local lines = {}
	if card.detail then lines[#lines + 1] = card.detail end
	for _, t in ipairs(card.after) do
		lines[#lines + 1] = (card.first or card.done) and t or (GREY .. ns.T("Poi: ", "Then: ") .. "|r" .. t)
	end
	for r = 1, #f.lines do
		local l = f.lines[r]
		if lines[r] then
			l:SetText(lines[r])
			l:Show()
			y = place(l, f, y, textHeight(l, 12)) - 2
		else
			l:SetText("")
			l:Hide()
		end
	end
	if card.note then
		f.note:SetText(card.note)
		f.note:Show()
		y = place(f.note, f, y - 2, textHeight(f.note, 12)) - 2
	else
		f.note:SetText("")
		f.note:Hide()
	end
	if card.link then
		f.link:ClearAllPoints()
		f.link:SetPoint("TOPLEFT", f, "TOPLEFT", 12, y - 2)
		f.link:Show()
		y = y - 22
	else
		f.link:Hide()
	end
	-- The big button, or the secure one that opens a profession.
	local b = card.button
	y = y - 4
	local secure = S.secure
	if b.kind == "open" and not inCombat() then
		f.button:Hide()
		secure = secureButton()
		if secure then
			if not secure.attached then
				if secure.SetParent then secure:SetParent(f) end
				secure.attached = true
			end
			secure:ClearAllPoints()
			secure:SetPoint("TOPLEFT", f, "TOPLEFT", 12, y)
			secure:SetSize(WIDTH - 24, 28)
			secure:SetAttribute("spell", b.prof)
			secure:SetText(b.label)
			secure:Show()
		end
		y = y - 30
	else
		if secure and not inCombat() then secure:Hide() end
		if b.kind == "none" then
			f.button:Hide()
		else
			f.button:ClearAllPoints()
			f.button:SetPoint("TOPLEFT", f, "TOPLEFT", 12, y)
			f.button:SetText(b.kind == "open" and ns.T("Fuori dal combattimento", "Out of combat") or b.label or "")
			if b.enabled == false or b.kind == "open" then f.button:Disable() else f.button:Enable() end
			f.button:Show()
			y = y - 30
		end
	end
	-- The key, or how to choose one.
	if SetBinding and SaveBindings then
		local text
		if S.capturing then
			text = ns.T("Premi un tasto… (Esc annulla)", "Press a key… (Esc cancels)")
		elseif S.keyNote then
			text = S.KeyHint() .. " " .. S.keyNote
		else
			text = S.KeyHint()
		end
		f.key:SetText(text)
		f.key:ClearAllPoints()
		f.key:SetPoint("TOPLEFT", f, "TOPLEFT", 12, y - 2)
		f.key:Show()
		y = y - 22
	else
		f.key:Hide()
	end
	f:SetHeight(-y + 8)
end

-- Shows the card (`remember`: the key or the minimap brought it back).
-- With the panels off there is no card: the terminal opens on Today, whose
-- Next line is the card's step.
function S.Show(remember)
	if not ns.PanelsOn() and not (S.frame and S.frame:IsShown()) then
		if ns.Terminal and ns.Terminal.ShowTab then ns.Terminal.ShowTab("today") end
		return
	end
	S.frame = S.frame or build()
	if remember then ns.db.settings.hud = nil end
	S.frame:Show()
	S.Refresh()
end

-- /ac hud: with the panels on, the card shown or hidden, remembered; with
-- them off (the default), the terminal on Today opened or closed: its
-- Next line is the card's step. Returns whether it is shown now.
function S.Toggle()
	if not ns.PanelsOn() then
		local T = ns.Terminal
		if not T then return false end
		if T.frame and T.frame:IsShown() and T.tab == "today" and not T.IsMini() then
			T.frame:Hide()
			return false
		end
		return T.ShowTab("today") and true or false
	end
	local on = not (S.frame and S.frame:IsShown())
	ns.db.settings.hud = on
	if on then S.Show() elseif S.frame then S.frame:Hide() end
	return on
end

local function refreshSoon()
	if ns.Debounce then ns.Debounce("session", 0.5, S.Refresh) else S.Refresh() end
end
S.RefreshSoon = refreshSoon

-- ------------------------------------------------- the day, without a window

-- Today's plan in three steps, from the guide's tasks: { buy, crafts =
-- { … }, sell, undercut, other, first, gold }. `first`: no prices yet (no
-- app, no scan). `gold`: the day's number (today's median, else its mean,
-- else the plan's expected profit), in copper.
function S.Today()
	local t = { crafts = {} }
	local d = ns.AppData()
	t.first = not d and not (ns.Scan and ns.Scan.Last()) or nil
	local lists = ns.Lists()
	-- The plan's crafts still to make, whether the bags hold their
	-- materials yet or not (they are bought first), the best first.
	local C, seen = ns.CraftQueue, {}
	for _, line in ipairs(lists.crafts or {}) do
		local sch = ns.db and ns.db.schematics and ns.db.schematics[line.spell]
		local left = math.max(0, (tonumber(line.n) or 0) - (C and C.Done and C.Done(line.spell) or 0))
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
		elseif task.key == "sell" then t.sell = task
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
end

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
		sell = string.format(ns.T("vendi %s", "sell %s"), count(t.sell.count, "oggetto", "oggetti", "item", "items"))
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
	local line = ns.T("oggi ", "today ") .. table.concat(parts, ", ") .. "." .. (gain and (" " .. gain .. ".") or "")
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
	local day = S.DayLine(false)
	if day then ns.Notify("plan", capital(day), { key = "plan", action = "today" }) end
	local said, undercut = S.UndercutSentence()
	if said then
		ns.Notify("undercut", said, { key = "undercut", action = "sell", urgent = undercut > 0 or nil, short = undercut > 0 and S.UndercutWords(undercut) or nil,
			sound = undercut > 0 and ns.db.settings.alertSound ~= false })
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
	local d = ns.AppData()
	local u = d and type(d.update) == "table" and d.update
	local latest, current = u and u.v, u and u.cur
	local function version(v) return type(v) == "string" and v:match("^%d+%.%d+%.%d+$") ~= nil end
	if not (version(latest) and version(current)) or latest == current then return nil end
	return string.format(ns.T("È uscita Azeroth Capital %s (hai la %s): aggiornala dall'app.", "Azeroth Capital %s is out (you have %s): update it from the app."), latest, current)
end

-- The panels of before are off now: said once, at the first login after.
function S.MovedLine()
	return ns.T("ora lavora dentro le finestre del gioco: il tooltip dice cosa fare, la professione mostra il profitto e scrive la quantità, la casa d'aste ha la lista sopra la ricerca e il prezzo già scritto. I pannelli sono spenti: riaccendili in Opzioni › Avanzate (Pannelli di Azeroth Capital); il terminale è sul clic destro della minimappa e in /ac.",
		"now works inside the game's own windows: the tooltip says what to do, the profession window shows the profit and writes the quantity, the auction house has the list over its search and the price already written. The panels are off: turn them back on in Options › Advanced (Azeroth Capital panels); the terminal is on the minimap button's right click and /ac.")
end

ns.On("PLAYER_LOGIN", function()
	local function say()
		if ns.panelsMoved then
			ns.panelsMoved = nil
			ns.Notify("info", "Azeroth Capital " .. S.MovedLine(), { key = "moved", action = "options" })
		end
		S.LoginNews()
		-- In chat, at most one short line: that there is news, and where.
		local line = ns.News and ns.News.LoginLine()
		if line then ns.Print(line) end
	end
	if C_Timer and C_Timer.After then C_Timer.After(6, function() ns.Safe(say) end) else ns.Safe(say) end
end)

ns.On("PLAYER_LOGIN", function()
	S.Start()
	-- The card opens by itself only with the panels on; the minimap button,
	-- /ac hud and a sync waiting to load bring it up on demand.
	if ns.PanelsOn() and ns.db.settings.hud ~= false then
		if C_Timer and C_Timer.After then C_Timer.After(7, function() ns.Safe(S.Show) end) else S.Show() end
	end
	-- The countdown and the session's gold move on their own.
	if C_Timer and C_Timer.NewTicker then C_Timer.NewTicker(30, function() ns.Safe(S.Refresh) end) end
end)
for _, event in ipairs({ "BAG_UPDATE_DELAYED", "PLAYER_MONEY", "UPDATE_PENDING_MAIL", "MAIL_SHOW", "MAIL_CLOSED", "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED",
	"MERCHANT_SHOW", "MERCHANT_CLOSED", "BANKFRAME_OPENED", "BANKFRAME_CLOSED", "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE", "TRADE_SKILL_ITEM_CRAFTED_RESULT", "UPDATE_BINDINGS" }) do
	ns.On(event, refreshSoon)
end
-- The auction panel's steps change the card at the auction house (the
-- panel's file is loaded before this one).
local queueChanged = ns.OnQueueChanged
ns.OnQueueChanged = function()
	if queueChanged then queueChanged() end
	if S.at == "auction" then refreshSoon() end
end
-- Combat: the secure button leaves the card before the game locks it, and
-- a key being chosen is given up.
ns.On("PLAYER_REGEN_DISABLED", function()
	if S.capturing then S.StopCapture() end
	detachSecure()
end)
ns.On("PLAYER_REGEN_ENABLED", function() ns.Safe(S.Refresh) end)

-- ------------------------------------------------------------------- sync

-- The game hands its data to the app only when it saves (a reload, a
-- logout), and reads the app's only when it loads: there is no live link,
-- for any addon. Sync makes it two clicks: the first saves and reloads;
-- the app imports the save and writes the new lists in a few seconds; the
-- second (the card's «Carica») loads them. The first press's time is kept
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
	if not ns.AppData() and not S.SyncPending() then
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
	local d = ns.AppData()
	if d and (tonumber(d.generated) or 0) >= (tonumber(sync.at) or 0) then
		-- The app's data is newer than the save that asked for it: loaded.
		-- The card says so (the login keeps the chat to one line at most).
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
		if not (S.frame and S.frame:IsShown()) then S.Show() end
		S.Refresh()
		if ns.Terminal and ns.Terminal.Refresh then ns.Terminal.Refresh() end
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

-- Something happened in game: the time since the last event counts as
-- play (a long pause does not), the hour is marked.
P.last = nil
function P.Tick()
	local c = ns.Char()
	if not c then return end
	local now, day = ns.Now(), today()
	local d = P.Day(c, day)
	if P.last and now > P.last then d.seconds = math.min(86400, d.seconds + math.min(now - P.last, P.GAP)) end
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
local function opened(place) P.opened[place] = ns.Now() P.Tick() end
local function closed(place)
	local at = P.opened[place]
	P.opened[place] = nil
	if at then P.Count(place, math.min(ns.Now() - at, 4 * 3600)) end
end
for place, events in pairs({ auction = { "AUCTION_HOUSE_SHOW", "AUCTION_HOUSE_CLOSED" }, mail = { "MAIL_SHOW", "MAIL_CLOSED" }, craft = { "TRADE_SKILL_SHOW", "TRADE_SKILL_CLOSE" } }) do
	ns.On(events[1], function() ns.Safe(opened, place) end)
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
