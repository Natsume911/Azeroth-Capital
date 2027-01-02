-- Azeroth Capital — a recipe before you buy it. On the tooltip of an item
-- that teaches a recipe (at the auction house, at a merchant, in the bags):
-- what it teaches, what one craft earns at today's prices, how many of the
-- product sell a day, in how many crafts the recipe pays for itself, who of
-- yours already knows it, and the skill it needs.
--
-- The figures come from the desktop app, which knows which item teaches
-- which recipe (the public catalogue says) and values every recipe as its
-- Production page does. Without the app, a recipe the profession window
-- has listed is matched by its name and valued in game.
--
-- An enchant's formula makes nothing to sell: what counts is how often the
-- enchant was asked for in chat (Services.lua S.AskedFor, with the app's
-- thresholds) and in how many services, at the player's own median tip,
-- its price comes back. Never in how many days: the asks heard are not
-- services sold.
--
-- Where it can be bought: the house's cheapest auction and the merchants
-- the addon saw (their visit still holding: Leveling.lua `L.MerchantOf`),
-- the cheaper in gold counted; a merchant asking Merchant's Favor is said
-- with its Favor cost, never as gold; and what the game client says of
-- where the recipe comes from (Planner.lua `P.ReadSources`), as it says it.

local _, ns = ...
local R = {}
ns.RecipeItems = R

local SHARE = 0.10 -- the part of a product's sales one seller can count on
R.SHARE = SHARE
local THIN = 0.2   -- sold a day below which a product hardly sells

-- A recipe bought at `price`: in how many crafts and days (selling SHARE of
-- the product's sales) it pays for itself, and the verdict ("good", "slow",
-- "bad", "unknown"). The engine's `recipe_offers::payback` follows the same
-- rule; both are checked against fixtures/parity.lua.
function R.Payback(price, profit, sold, cd)
	local crafts, days
	if profit and profit > 0 and price then
		crafts = math.ceil(price / profit)
		-- A cooldown recipe is made once per cooldown, whatever the sales.
		local perDay = 0
		if not cd then perDay = (sold or 0) * SHARE end
		if perDay > 0 then days = crafts / perDay end
	end
	local level
	if not profit then
		level = "unknown"
	elseif profit <= 0 then
		level = "bad"
	elseif not sold or sold < THIN then
		level = "slow"
	elseif not price then
		level = "good"
	elseif cd then
		level = "slow"
	elseif days <= 7 then
		level = "good"
	elseif days <= 30 then
		level = "slow"
	else
		level = "bad"
	end
	return crafts, days, level
end

-- Profession names by the catalogue's slug.
local PROFESSIONS = {
	alchemy = { "Alchimia", "Alchemy" }, blacksmithing = { "Forgiatura", "Blacksmithing" }, cooking = { "Cucina", "Cooking" },
	enchanting = { "Incantamento", "Enchanting" }, engineering = { "Ingegneria", "Engineering" }, ["first-aid"] = { "Primo soccorso", "First Aid" },
	leatherworking = { "Conciatura", "Leatherworking" }, tailoring = { "Sartoria", "Tailoring" }, mining = { "Estrazione", "Mining" },
	fishing = { "Pesca", "Fishing" }, herbalism = { "Erbalismo", "Herbalism" }, skinning = { "Scuoiatura", "Skinning" },
}

local function professionName(slug)
	if ns.ProfessionLabel then return ns.ProfessionLabel(slug) end
	local p = PROFESSIONS[slug or ""]
	if p then return ns.T(p[1], p[2]) end
	return slug and slug ~= "" and slug or nil
end

-- This character's skill in a profession (by either of its names), or nil
-- when it does not have it; second value: whether its professions are known.
local function ownSkill(slug)
	local c = ns.Char()
	local list = c and c.professions
	if type(list) ~= "table" or #list == 0 then return nil, false end
	local names = PROFESSIONS[slug or ""] or { slug or "", slug or "" }
	for _, p in ipairs(list) do
		local name = type(p.name) == "string" and p.name:lower() or ""
		if name == names[1]:lower() or name == names[2]:lower() or (slug and ns.ProfessionSlug and ns.ProfessionSlug(p.name) == slug) then
			return tonumber(p.rank) or 0, true
		end
	end
	return nil, true
end

-- Whether this character already makes `product` with a recipe it knows.
local function makes(product)
	local c = ns.Char()
	for spell in pairs(c and c.recipes or {}) do
		local sch = ns.db.schematics and ns.db.schematics[spell]
		if sch and sch.out == product then return true end
	end
	return false
end

-- The profession a recipe item teaches for, by its subclass of Recipe
-- (class 9); nil for a book (0), which any may use, and for other items.
R.SUBCLASS = {
	[1] = "leatherworking", [2] = "tailoring", [3] = "engineering", [4] = "blacksmithing", [5] = "cooking",
	[6] = "alchemy", [7] = "first-aid", [8] = "enchanting",
}
function R.Profession(itemID)
	local info = C_Item and C_Item.GetItemInfoInstant or GetItemInfoInstant
	if not info then return nil end
	local ok, _, _, _, _, _, class, subclass = pcall(info, itemID)
	return ok and class == 9 and R.SUBCLASS[subclass] or nil
end

-- Without the app: an item named "Recipe: X" (in any language: the part
-- after the colon) against the recipes the profession window listed, of
-- the profession the item is for (two professions have a recipe of one
-- name); of two in one profession, the first to turn yellow (the other is a
-- copy: Planner.lua P.MarkCopies).
local function byName(itemID)
	if not (C_Item and C_Item.GetItemInfoInstant and C_Item.GetItemInfo) then return nil end
	local its = R.Profession(itemID)
	local _, _, _, _, _, class = C_Item.GetItemInfoInstant(itemID)
	if class ~= 9 then return nil end
	local name = C_Item.GetItemInfo(itemID)
	local taught = type(name) == "string" and name:match("^[^:]+:%s*(.+)$")
	if not taught then return nil end
	taught = ns.Plain(taught):lower()
	local function first(sets)
		local found, rec, yellow
		for _, set in ipairs(sets) do
			for spell, r in pairs(type(set) == "table" and set or {}) do
				local of = type(r) == "table" and type(r.prof) == "string" and ns.ProfessionSlug(r.prof) or its
				if type(r) == "table" and type(r.name) == "string" and ns.Plain(r.name):lower() == taught and (not its or of == its) then
					local t = of and ns.Planner and ns.Planner.Thresholds(of)[spell]
					local y = t and t[1] or math.huge
					if not found or y < yellow or y == yellow and spell < found then found, rec, yellow = spell, r, y end
				end
			end
		end
		return found, rec
	end
	local spell, sch = first({ ns.db.unlearned, ns.db.schematics })
	if spell then
		local v = ns.CraftQueue and ns.CraftQueue.Value and ns.CraftQueue.Value(spell)
		return { o = sch.out, n = sch.name, p = v and v.profit or nil, u = v and v.onlyToday and v.usual or nil, d = v and v.sold or nil, local_ = true, spell = spell, prof = sch.prof }
	end
	local effect, e = first({ its == "enchanting" and ns.db.effects or nil })
	if effect then return { n = e.name, f = its, local_ = true, spell = effect, prof = e.prof, effect = true } end
	return nil
end

-- What the app (or the game) knows of the recipe an item teaches.
function R.Entry(itemID)
	local d = ns.AppFile()
	local r = d and type(d.recipes) == "table" and d.recipes[itemID]
	if type(r) == "table" and r.o then return r end
	return byName(itemID)
end

-- Whether this character knows the recipe an entry teaches: it makes its
-- product with a recipe it knows, it knows the very spell, or the app names
-- it among those who know it.
local function knownBy(r)
	if r.o and makes(r.o) then return true end
	local c = ns.Char()
	if r.spell and c and type(c.recipes) == "table" and c.recipes[r.spell] then return true end
	local others = type(r.w) == "string" and r.w or nil
	if others and c and type(c.name) == "string" then
		for name in others:gmatch("[^,]+") do
			if name:gsub("^%s+", ""):gsub("%s+$", "") == c.name then return true end
		end
	end
	return false
end

-- An item that teaches a recipe of one of this character's professions,
-- not known yet: the profession's name (as the game names it); nil for
-- any other item. Such an item is not sold (Native.lua's verdict, the
-- lists of what to sell).
function R.ForMe(itemID)
	local r = itemID and R.Entry(itemID)
	if not r or knownBy(r) then return nil end
	local c = ns.Char()
	local list = c and type(c.professions) == "table" and c.professions or {}
	local slug = r.f or (r.prof and ns.ProfessionSlug and ns.ProfessionSlug(r.prof))
	for _, p in ipairs(list) do
		if type(p.name) == "string" and ((r.prof and p.name == r.prof) or (slug and ns.ProfessionSlug and ns.ProfessionSlug(p.name) == slug)) then return p.name end
	end
	if r.f and ownSkill(r.f) then return professionName(r.f) end
	return nil
end

-- The recipe's cheapest auction: a scan of yours when it is fresher, else
-- the one the app sends with its value (its price list holds only the most
-- traded items), else the price the addon knows.
local function auctionPrice(itemID)
	local min = ns.GetPrice(itemID)
	if ns.PriceSource and ns.PriceSource(itemID) == "scan" and min then return min end
	local d = ns.AppData()
	local r = d and type(d.recipes) == "table" and d.recipes[itemID]
	local sent = type(r) == "table" and tonumber(r.c)
	if sent and sent > 0 then return sent end
	return min
end

-- What the recipe costs to buy in gold: the cheaper of the merchant the
-- addon saw selling it for the least (a tie goes to the merchant: the same
-- price tomorrow) and the house's cheapest auction. Second value: where
-- ("merchant", "auction"); third: the merchant seen (L.MerchantOf), also
-- when the house is cheaper. nil when no gold price is known.
function R.Price(itemID)
	local m = ns.Leveling and ns.Leveling.MerchantOf and ns.Leveling.MerchantOf(itemID) or nil
	local auction = auctionPrice(itemID)
	if m and (not auction or m.price <= auction) then return m.price, "merchant", m end
	if auction then return auction, "auction", m end
	return nil, nil, m
end

-- The spell of the recipe an entry teaches: its own (matched without the
-- app), else the one recipe the profession window listed that makes its
-- product.
local function spellOf(r)
	if r.spell then return r.spell end
	local found
	for _, set in ipairs({ ns.db.unlearned or {}, ns.db.schematics or {} }) do
		for spell, sch in pairs(set) do
			if type(sch) == "table" and r.o and sch.out == r.o then
				if found and found ~= spell then return nil end
				found = spell
			end
		end
	end
	return found
end

-- The advice on an item that teaches a recipe; nil for any other item.
--   level   "good" | "slow" | "bad" | "known" | "unknown"
--   lines   { { left, right, level } … } for the tooltip
--   verdict one sentence
function R.Advice(itemID)
	local r = R.Entry(itemID)
	if not r then return nil end
	-- (What a craft earns is at the app's prices: not while they stand aside.)
	local a = { level = "unknown", lines = {}, teaches = ns.Plain(r.n or ""), product = r.o, profit = not ns.AppAside() and tonumber(r.p) or nil, sold = tonumber(r.d), usual = tonumber(r.u) }
	local function line(left, right, level) a.lines[#a.lines + 1] = { left, right, level } end
	line(ns.T("Insegna", "Teaches"), a.teaches)

	-- Who knows it already.
	local mine = knownBy(r)
	local others = type(r.w) == "string" and r.w or nil
	a.known = mine
	if mine then
		line(ns.T("La conosci già", "You already know it"), ns.T("non serve comprarla", "no need to buy it"), "known")
	elseif others then
		line(ns.T("La conosce già", "Already known by"), ns.Plain(others), "known")
	end

	-- The skill it needs, next to yours.
	local prof = professionName(r.f)
	if prof then
		local need = tonumber(r.k)
		local have, sure = ownSkill(r.f)
		local right, level = prof .. (need and (" " .. need) or ""), nil
		if have then
			right = right .. string.format(ns.T(" (tu %d)", " (you %d)"), have)
			if need and have < need then level = "slow" end
		elseif sure then
			right, level = right .. ns.T(" · non è una tua professione", " · not a profession of yours"), "slow"
		end
		line(ns.T("Richiede", "Needs"), right, level)
	end

	-- What a craft earns and how fast the product sells.
	local asked = r.effect and ns.Services and ns.Services.AskedFor and ns.Services.AskedFor(r.spell) or nil
	if r.effect then
		a.effect, a.asked = true, asked and asked.n or 0
		if asked and asked.l > 0 then
			a.demand = (asked.n >= ns.Services.ASKED and "good") or (asked.n <= ns.Services.RARELY and asked.l >= ns.Services.HEARD_ENOUGH and "bad") or nil
			line(ns.T("Chiesto in chat", "Asked for in chat"), string.format(asked.n == 1 and ns.T("%d volta in %s di ascolto", "%d time in %s of listening") or ns.T("%d volte in %s di ascolto", "%d times in %s of listening"),
				asked.n, ns.Services.Duration(asked.l)), a.demand)
		end
	elseif a.profit then
		line(ns.T("Profitto a creazione", "Profit per craft"), (a.profit < 0 and "-" or "+") .. ns.Money(math.abs(a.profit)), a.profit > 0 and "good" or "bad")
	else
		line(ns.T("Profitto a creazione", "Profit per craft"), ns.T("sconosciuto: manca un prezzo", "unknown: a price is missing"), "unknown")
	end
	if a.sold then line(ns.T("Se ne vendono", "Sold a day"), string.format(ns.T("%.1f al giorno", "%.1f"), a.sold)) end

	-- Where it is sold: the merchant seen (the cheaper one is named), its
	-- Favor cost at a merchant (never a gold value), the auction house.
	local price, from, merchant = R.Price(itemID)
	a.price, a.from, a.merchant = price, from, merchant
	if merchant then
		local left = merchant.left and string.format(ns.T(", ne aveva %d", ", %d left when seen"), merchant.left) or ""
		line(from == "merchant" and ns.T("Dal mercante", "At a merchant") or ns.T("Anche dal mercante", "Also at a merchant"),
			merchant.text .. " · " .. ns.Money(math.floor(merchant.price + 0.5)) .. left, from == "merchant" and "good" or nil)
	end
	local favor = ns.Leveling and ns.Leveling.FavorOf and ns.Leveling.FavorOf(itemID) or nil
	a.favor = favor
	if favor then line(ns.T("A Favor", "For Favor"), string.format("%d · %s", favor.favor, favor.text)) end
	a.said = ns.Leveling and ns.Leveling.SourceText and ns.Leveling.SourceText(spellOf(r)) or nil

	-- In how many crafts it pays for itself.
	-- (None for one that pays at today's price only: `a.usual`.)
	if not a.usual then a.crafts, a.days = R.Payback(price, a.profit, a.sold, r.cd) end

	if mine then
		a.level, a.verdict = "known", ns.T("La conosci già.", "You already know it.")
	elseif r.effect then
		-- Its price in services, at the median of the player's own tips.
		local tip = ns.Services and ns.Services.TipMedian and ns.Services.TipMedian() or nil
		a.services = price and tip and tip > 0 and math.ceil(price / tip) or nil
		a.level = a.demand or "unknown"
		a.verdict = a.demand == "good" and ns.T("Te la chiedono in chat, negli ultimi 30 giorni.", "It is asked for in chat, over the last 30 days.")
			or a.demand == "bad" and ns.T("Quasi nessuno la chiede in chat, negli ultimi 30 giorni.", "Hardly anyone asks for it in chat, over the last 30 days.")
			or ns.T("Non so ancora quanto la chiedono: l'addon conta le richieste in chat mentre sei in città.", "Not known yet how much it is asked for: the addon counts the requests in chat while you are in a city.")
		if a.services then
			a.verdict = a.verdict .. " " .. string.format(a.services == 1 and ns.T("A %s si ripaga in %d servizio, con la tua mancia mediana di %s.", "At %s it pays for itself in %d service, with your median tip of %s.")
				or ns.T("A %s si ripaga in %d servizi, con la tua mancia mediana di %s.", "At %s it pays for itself in %d services, with your median tip of %s."), ns.Money(math.floor(price + 0.5)), a.services, ns.Money(tip))
		end
	elseif not a.profit then
		a.verdict = ns.T("Non so dire se rende: il prodotto o un reagente non ha un prezzo qui.", "Cannot tell whether it pays: the product or a reagent has no price here.")
		if not price and favor then a.verdict = string.format(ns.T("A Favor: %d (%s). ", "For Favor: %d (%s). "), favor.favor, favor.name) .. a.verdict end
	elseif a.profit <= 0 then
		a.level = "bad"
		a.verdict = string.format(ns.T("Non rende: ogni creazione perde %s ai prezzi di oggi.", "It does not pay: every craft loses %s at today's prices."), ns.Money(-a.profit))
	elseif a.usual then
		a.level, a.verdict = "slow", ns.Guard.OnlyToday(a.usual)
	elseif not a.sold or a.sold < THIN then
		a.level = "slow"
		a.verdict = ns.T("Rende sulla carta, ma il prodotto si vende poco o non si sa quanto.", "It pays on paper, but the product hardly sells, or it is not known how much.")
	elseif not price and favor then
		a.level = "good"
		a.verdict = string.format(ns.T("A Favor: %d (%s). Ogni creazione rende e il prodotto si vende.", "For Favor: %d (%s). Every craft pays and the product sells."), favor.favor, favor.name)
	elseif not price then
		a.level = "good"
		a.verdict = ns.T("Ogni creazione rende; non conosco il prezzo della ricetta.", "Every craft pays; the recipe's price is not known.")
	else
		local where = from == "merchant" and ns.T("dal mercante", "at the merchant") or ns.T("al minimo d'asta", "at the lowest auction")
		local head = ns.Words(ns.T("A %s %s si ripaga in %d creazioni", "At %s %s it pays for itself in %d crafts"), ns.Money(math.floor(price + 0.5)), where, a.crafts)
		if r.cd then
			a.level = "slow"
			a.verdict = head .. ns.T(", una per tempo di ricarica.", ", one per cooldown.")
		elseif a.days <= 7 then
			a.level = "good"
			a.verdict = head .. string.format(ns.T(": circa %d giorni vendendo la tua parte.", ": about %d days selling your share."), math.max(1, math.ceil(a.days)))
		elseif a.days <= 30 then
			a.level = "slow"
			a.verdict = head .. string.format(ns.T(": circa %d giorni, lenta.", ": about %d days, slow."), math.ceil(a.days))
		else
			a.level = "bad"
			a.verdict = head .. ns.T(": più di un mese al ritmo di oggi.", ": over a month at today's pace.")
		end
	end
	return a
end

-- The recipes on sale worth buying now, for this character: of a
-- profession it has at the skill needed, not known yet, paying for
-- themselves within a month at the cheapest auction; the quickest first.
function R.Best(limit)
	local d = ns.AppData()
	local out = {}
	for itemID, r in pairs(d and type(d.recipes) == "table" and d.recipes or {}) do
		-- On sale: its own auction the app sent, or a merchant the addon saw.
		local onSale = type(r) == "table" and (tonumber(r.c) or (ns.Leveling and ns.Leveling.MerchantOf and ns.Leveling.MerchantOf(itemID)))
		if onSale and (tonumber(r.p) or 0) > 0 and not r.cd and (tonumber(r.d) or 0) >= THIN then
			local have = ownSkill(r.f)
			if have and (not tonumber(r.k) or have >= tonumber(r.k)) then
				local a = R.Advice(itemID)
				if a and not a.known and a.days and a.days <= 30 then
					a.item = itemID
					out[#out + 1] = a
				end
			end
		end
	end
	table.sort(out, function(x, y)
		if x.days ~= y.days then return x.days < y.days end
		return x.item < y.item
	end)
	while limit and #out > limit do table.remove(out) end
	return out
end

-- /ac recipes: the list in chat.
function R.Print(limit)
	local best = R.Best(limit or 8)
	if not ns.AppData() then
		ns.Print(ns.NeedsApp({ "Le ricette in vendita che si ripagano", "The recipes on sale that pay for themselves" },
			{ "passa il mouse su una ricetta all'asta o dal mercante: il tooltip dice se si ripaga.", "hover over a recipe at the auction house or a merchant: the tooltip says whether it pays." }))
		return 0
	end
	if #best == 0 then
		ns.Print(ns.T("nessuna ricetta in vendita che si ripaghi entro un mese per le tue professioni, ai prezzi di oggi.", "no recipe on sale that pays for itself within a month for your professions, at today's prices."))
		return 0
	end
	ns.Print(ns.T("ricette in vendita che si ripagano prima, per le tue professioni:", "recipes on sale that pay for themselves soonest, for your professions:"))
	for _, a in ipairs(best) do
		print(string.format("  |cff66db80•|r %s — %s %s, +%s %s, %s",
			a.teaches, ns.T("costa", "costs"), ns.Money(math.floor(a.price + 0.5)), ns.Money(a.profit), ns.T("a creazione", "a craft"),
			ns.Words(ns.T("si ripaga in %d creazioni (circa %d giorni)", "pays for itself in %d crafts (about %d days)"), a.crafts, math.max(1, math.ceil(a.days)))))
	end
	return #best
end

local COLOR = { good = { 0.4, 0.86, 0.5 }, slow = { 1, 0.76, 0.3 }, bad = { 1, 0.36, 0.33 }, known = { 0.62, 0.62, 0.62 }, unknown = { 0.62, 0.62, 0.62 } }

-- Adds the advice to an item tooltip; false when the item teaches nothing
-- known.
function R.Tooltip(tooltip, itemID)
	local a = R.Advice(itemID)
	if not a then return false end
	for _, l in ipairs(a.lines) do
		local c = COLOR[l[3] or ""] or { 1, 1, 1 }
		tooltip:AddDoubleLine(l[1], ns.Coined(l[2]), 1, 0.82, 0, c[1], c[2], c[3])
	end
	local c = COLOR[a.level] or COLOR.unknown
	tooltip:AddLine(a.verdict, c[1], c[2], c[3], true)
	-- What the game itself says of where it comes from, as it says it.
	if a.said then tooltip:AddLine(string.format(ns.T("Il gioco dice: %s", "The game says: %s"), a.said), 0.62, 0.62, 0.62, true) end
	return true
end
