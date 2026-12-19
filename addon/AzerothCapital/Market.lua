-- Azeroth Capital — market data handed over by the desktop app
-- (Data/AppData.lua): what to do with an item and its price in item
-- tooltips, and a small read-only API.

local _, ns = ...

local function appData()
	local d = AzerothCapitalAppData
	if type(d) == "table" and type(d.prices) == "table" then return d end
	return nil
end
ns.AppData = appData

local function appSold(p)
	local sold = type(p) == "table" and p[3]
	if type(sold) ~= "number" or sold < 0 then return nil end
	return sold / 10
end

-- The house the figures are for: the scan's the prices come from, else
-- the app's, else the one the player is at.
local function pricedMarket()
	local s = ns.Scan and ns.Scan.Current and ns.Scan.Current()
	if s then return s.market end
	local d = appData()
	if d and type(d.market) == "string" then return d.market end
	return ns.Scan and ns.Scan.Market and ns.Scan.Market() or nil
end

-- Sales a day from the addon's own scans of that house (an estimate).
local function ownSold(itemID)
	if not (ns.History and itemID) then return nil end
	return ns.History.Sold(itemID, pricedMarket())
end

-- minBuyout, marketValue, soldPerDay (nil when unknown) in copper. A full
-- scan of this house newer than the app's data gives the prices; sales a
-- day are the app's, else the estimate from the addon's own scans.
function ns.GetPrice(itemID)
	local d = appData()
	local p = d and itemID and d.prices[itemID]
	if type(p) ~= "table" then p = nil end
	local sold = appSold(p)
	if sold == nil then sold = ownSold(itemID) end
	if ns.Scan then
		local min, market = ns.Scan.Price(itemID)
		if min then return min, market, sold end
	end
	if not p then
		-- Neither a scan nor the app: what Auctionator knows, if it is there.
		local price = ns.Auctionator and ns.Auctionator.Price and ns.Auctionator.Price(itemID)
		if price then return price, price, sold end
		return nil
	end
	return p[1], p[2], sold
end

-- Where an item's sales a day come from: "app", or "scans" with the hours
-- of the addon's own scans they rest on, or nil.
function ns.SalesSource(itemID)
	local d = appData()
	if appSold(d and itemID and d.prices[itemID]) then return "app" end
	if not (ns.History and itemID) then return nil end
	local sold, hours = ns.History.Sold(itemID, pricedMarket())
	if sold then return "scans", hours end
	return nil
end

-- What an item usually sold for this past week: the app's figure for its
-- house ("app"), else the addon's own week of scans of the house the
-- player is at ("scans"); nil when neither knows. No sale is expected
-- above USUAL_CEILING times it: a lone auction far above it is one
-- seller's asking price, not what the item sells for.
ns.USUAL_CEILING = 1.5
function ns.Usual(itemID)
	local d = appData()
	local u = d and itemID and type(d.usual) == "table" and d.usual[itemID]
	if type(u) == "number" and u > 0 then return u, "app" end
	local own = ns.History and itemID and ns.History.Usual(itemID)
	if own then return own, "scans" end
	return nil
end

-- Where the prices of an item come from: "scan" (the player's own),
-- "app", "auctionator", or nil when there are none.
function ns.PriceSource(itemID)
	if ns.Scan and ns.Scan.Price(itemID) then return "scan" end
	local d = appData()
	if d and itemID and type(d.prices[itemID]) == "table" then return "app" end
	if ns.Auctionator and ns.Auctionator.Price and ns.Auctionator.Price(itemID) then return "auctionator" end
	return nil
end

-- Where an item's sales a day come from, in a few words: the addon's own
-- estimate, or the app's figure with sales seen at this very auction house
-- in it, or the source's estimate for the whole region (which can be
-- several times what one house sells). nil when nothing says.
function ns.SalesNote(itemID)
	if ns.SalesSource(itemID) == "scans" then return ns.T("stima dalle tue scansioni", "estimate from your scans") end
	local d = appData()
	local s = d and type(d.sales) == "table" and d.sales
	if s and s.from == "house" then return ns.T("misurate qui", "measured here") end
	if s and s.from == "regional" then return ns.T("stima regionale", "regional estimate") end
	return nil
end

-- A count as a player reads it: to the unit under 100, to ten under a
-- thousand, to fifty above; thousands grouped as the language writes them
-- («3.150», «3,150»). Also the number it rounded to.
function ns.Count(v)
	local n
	if v < 100 then
		n = math.floor(v + 0.5)
	elseif v < 1000 then
		n = math.floor(v / 10 + 0.5) * 10
	else
		n = math.floor(v / 50 + 0.5) * 50
	end
	local sep = ns.NumberSeparators()
	local text = tostring(n):reverse():gsub("(%d%d%d)", "%1" .. sep):reverse()
	if text:sub(1, 1) == sep then text = text:sub(2) end
	return text, n
end

-- The sales a day in one line, with where they come from: «Se ne vendono
-- circa 3.150 al giorno (misurate qui)»; under one a day, «Se ne vende
-- meno di uno al giorno». nil when unknown.
function ns.SalesLine(itemID, sold)
	if type(sold) ~= "number" or sold ~= sold or sold < 0 then return nil end
	local note = ns.SalesNote(itemID)
	local tail = note and (" (" .. note .. ")") or ""
	if sold < 0.5 then return ns.T("Se ne vende meno di uno al giorno", "Fewer than one sells a day") .. tail end
	local text, n = ns.Count(sold)
	if n == 1 then return ns.T("Se ne vende circa uno al giorno", "About one sells a day") .. tail end
	return string.format(ns.T("Se ne vendono circa %s al giorno", "About %s sell a day"), text) .. tail
end

-- What the units of an item this character holds were bought for, the
-- newest first (the oldest went first, as the app's FIFO has it): the
-- addon's own purchases since the app's export, then the app's figure (its
-- ledger's lots still open, `paid`). { units, unit, total, held } or nil
-- when no price paid is known.
local function positiveNumber(v) return type(v) == "number" and v == v and v > 0 and v < 1e15 end

-- The purchase record's lines by item ({ [item] = { line numbers, oldest
-- first } }): what an item was bought for is read from its own lines, not
-- from a walk of the whole record (up to 500 lines) at each tooltip. Kept
-- under the stamp (ns.Memo: the record is among what moves it).
local function linesByItem()
	local log = ns.Queue and ns.Queue.Log and ns.db and ns.Queue.Log().log or {}
	local out = {}
	for k = 1, #log do
		local e = log[k]
		local i = type(e) == "table" and e.i
		if i ~= nil then
			local list = out[i]
			if not list then list = {} out[i] = list end
			list[#list + 1] = k
		end
	end
	return { log = log, lines = out }
end
local NO_LINES = {}

-- What this character crafted, by the item made: each batch of the record
-- of crafts (Crafting.lua C.Produced) whose reagents' cost was known when
-- it was made ({ at, units, cost, c }). Kept under the stamp as the
-- purchases are.
local function madeByItem()
	local out = {}
	local log = ns.db and type(ns.db.produced) == "table" and ns.db.produced or {}
	local schematics = ns.db and type(ns.db.schematics) == "table" and ns.db.schematics or {}
	for _, e in ipairs(log) do
		local s = type(e) == "table" and schematics[e.s]
		local out_ = type(s) == "table" and tonumber(s.out)
		local x, n = type(e) == "table" and tonumber(e.x) or 0, type(e) == "table" and tonumber(e.n) or 0
		if out_ and x > 0 and n > 0 then
			local per = tonumber(e.y) or ((math.max(1, tonumber(s.min) or 1) + math.max(1, tonumber(s.max) or tonumber(s.min) or 1)) / 2)
			local list = out[out_]
			if not list then list = {} out[out_] = list end
			list[#list + 1] = { at = tonumber(e.at) or 0, units = math.max(1, math.floor(n * per + 0.5)), cost = x, c = e.c }
		end
	end
	return out
end

-- What the units held cost this character: what it paid at auction (and
-- what the addon bought from a merchant), and what the reagents of what it
-- crafted cost it when it made them (a reagent it crafted itself carries
-- its own cost on: ore to bars to the piece). The newest lots first, up to
-- the units held; then the app's figure. { units, unit, total, held, made
-- (units of them crafted) } or nil.
function ns.Paid(itemID, held)
	if not itemID then return nil end
	held = held or (ns.Sets and ns.Sets.Holdings()(itemID)) or ((C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID, true)) or 0)
	if held <= 0 then return nil end
	local d = appData()
	local basis = d and (tonumber(d.basis) or tonumber(d.generated)) or 0
	local units, cost, made = 0, 0, 0
	local index = ns.Memo and ns.Memo("market:paid", linesByItem) or linesByItem()
	local log, lines = index.log, index.lines[itemID] or NO_LINES
	local guid = UnitGUID and UnitGUID("player")
	local lots = {}
	for x = #lines, 1, -1 do
		local e = log[lines[x]]
		local n, spent = type(e) == "table" and tonumber(e.n) or 0, type(e) == "table" and tonumber(e.s) or 0
		if n > 0 and spent > 0 and e.i == itemID and (tonumber(e.at) or 0) > basis and (not e.c or not guid or e.c == guid) then
			lots[#lots + 1] = { at = tonumber(e.at) or 0, n = n, cost = spent, k = #lots }
		end
	end
	local madeIndex = ns.Memo and ns.Memo("market:made", madeByItem) or madeByItem()
	for _, m in ipairs(madeIndex[itemID] or NO_LINES) do
		if m.at > basis and (not m.c or not guid or m.c == guid) then
			lots[#lots + 1] = { at = m.at, n = m.units, cost = m.cost, made = true, k = #lots }
		end
	end
	-- Newest first (a purchase and a craft at the same moment: the record's order).
	table.sort(lots, function(a, b) if a.at ~= b.at then return a.at > b.at end return a.k < b.k end)
	for _, l in ipairs(lots) do
		if units >= held then break end
		local take = math.min(l.n, held - units)
		units, cost = units + take, cost + take * l.cost / l.n
		if l.made then made = made + take end
	end
	local p = d and type(d.paid) == "table" and d.paid[itemID]
	if units < held and type(p) == "table" and positiveNumber(tonumber(p.c)) and positiveNumber(tonumber(p.n)) then
		local take = math.min(p.n, held - units)
		units, cost = units + take, cost + take * p.c
	end
	if units <= 0 then return nil end
	return { units = units, unit = math.floor(cost / units + 0.5), total = math.floor(cost + 0.5), held = held, made = made }
end

-- The least price a unit can be sold at auction for without a loss: what
-- it cost (ns.Paid) once the house's cut is taken from the sale (5 %, 15 %
-- at Blackwater); the deposit, lost only when it does not sell, apart.
-- What it cost stays what it cost: a market that rose since does not move
-- it. nil when the cost is not known. Also ns.Paid's answer.
function ns.BreakEven(itemID, held)
	local p = ns.Paid(itemID, held)
	if not p then return nil end
	local cut = (ns.Guard and ns.Guard.Cut and ns.Guard.Cut()) or 0.05
	return math.ceil(p.unit / (1 - cut)), p
end

-- What the units held were bought for beside what one nets today, by the
-- one valuation (Guard.lua G.Outlet: at auction after the cut and the
-- deposits expected to be lost, or a merchant's price when that is more),
-- in one short line: «Pagate 14s l'una · oggi ne ricavi 13s: −1g in
-- tutto». nil when the price paid is unknown. It informs only: what was
-- paid is sunk, what to do weighs today's options alone.
function ns.PaidLine(itemID, held)
	local p = ns.Paid(itemID, held)
	if not p then return nil end
	local G = ns.Guard
	local v = G and G.Outlet and G.Outlet(itemID)
	local net = v and v.outlet ~= "unknown" and v.revenue or nil
	if net and net <= 0 and not positiveNumber(v.merchant) then net = nil end
	local part = p.units < p.held and string.format(ns.T(" (%d di %d)", " (%d of %d)"), p.units, p.held) or ""
	local text = (p.made or 0) >= p.units
		and string.format(ns.T("Costate %s l'una in materiali%s", "Cost %s each in materials%s"), ns.Coins(p.unit), part)
		or string.format(ns.T("Pagate %s l'una%s", "Paid %s each%s"), ns.Coins(p.unit), part)
	-- The least price that covers it, after the house's cut.
	local even = ns.BreakEven(itemID, held)
	if even and even > 0 then text = text .. string.format(ns.T(" · pareggio %s", " · break-even %s"), ns.Coins(even)) end
	if not net then return text end
	local diff = (net - p.unit) * p.units
	local signed = (diff > 0 and "+" or (diff < 0 and "-" or "")) .. ns.Coins(diff)
	return text .. string.format(ns.T(" · oggi ne ricavi %s: %s in tutto", " · today they net %s: %s in all"), ns.Coins(net), signed)
end

-- What a craft's product fetches, a unit, at auction (after the cut and
-- the deposits expected to be lost) and from a merchant, the better one
-- first: «2s 5c dal mercante · 1s 75c all'asta». nil for an item no recipe
-- the addon knows makes, or with no price either way.
function ns.WorthLine(itemID)
	local C = ns.CraftQueue
	local w = C and C.ProductWorth and C.ProductWorth(itemID)
	if not w then return nil end
	local auction = w.auction and w.auction > 0 and string.format(ns.T("%s all'asta", "%s at auction"), ns.Coins(w.auction)) or nil
	local merchant = w.merchant and string.format(ns.T("%s dal mercante", "%s from a merchant"), ns.Coins(w.merchant)) or nil
	if auction and merchant then
		if w.outlet == "merchant" then return merchant .. " · " .. auction end
		return auction .. " · " .. merchant
	end
	return auction or merchant
end

-- Whether the prices shown come from the player's own scan.
function ns.PriceFromScan(itemID)
	return ns.Scan ~= nil and ns.Scan.Price(itemID) ~= nil
end

local function money(copper)
	if GetCoinTextureString then return GetCoinTextureString(copper) end
	copper = math.floor(copper + 0.5)
	local g = math.floor(copper / 10000)
	local s = math.floor(copper / 100) % 100
	local c = copper % 100
	-- No leading zero units: "90s 87c", not "0g 90s 87c".
	local G, S, C = ns.Symbol("coin.gold"), ns.Symbol("coin.silver"), ns.Symbol("coin.copper")
	if g > 0 then return string.format("%d%s %02d%s %02d%s", g, G, s, S, c, C) end
	if s > 0 then return string.format("%d%s %02d%s", s, S, c, C) end
	return string.format("%d%s", c, C)
end
ns.Money = money

-- Where the prices of an item come from and how old they are, in one
-- line: «Dati: la tua scansione di 6 h fa», «Dati: Auctionator, oggi»,
-- or the app's source as it asks to be credited and when the app sent
-- the figures («Data by Umbral Market · dall'app, 6 h fa»).
local function sourceLine(itemID, source, d)
	if source == "scan" then
		local age = ns.Scan.AgeText()
		return age and string.format(ns.T("Dati: la tua %s", "Data: your %s"), age) or ns.T("Dati: la tua scansione in gioco", "Data: your in-game scan")
	elseif source == "auctionator" then
		return ns.T("Dati: ", "Data: ") .. ns.Auctionator.AgeText(select(2, ns.Auctionator.Price(itemID)))
	end
	local credit = (d.attribution and d.attribution ~= "") and ns.Plain(tostring(d.attribution)) or nil
	local generated = tonumber(d.generated)
	if not generated then return credit or ns.T("Dati: dall'app", "Data: from the app") end
	local hours = math.floor((ns.Now() - generated) / 3600)
	local age = hours < 1 and ns.T("dall'app, adesso", "from the app, just now") or string.format(ns.T("dall'app, %d h fa", "from the app, %d h ago"), hours)
	return credit and (credit .. " · " .. age) or (ns.T("Dati: ", "Data: ") .. age)
end

-- How old the prices of an item are, in seconds (nil when unknown): the
-- scan's, the app's export, Auctionator's (by the day: today counts as
-- fresh). Past STALE the tooltip says where they come from without Shift,
-- in amber: an old price is worth a look before acting on it.
local STALE = 2 * 3600
local function priceAge(itemID, source, d)
	if source == "scan" then
		local s = ns.Scan.Current and ns.Scan.Current()
		local at = s and tonumber(s.at)
		return at and math.max(0, ns.Now() - at) or nil
	elseif source == "auctionator" then
		local days = select(2, ns.Auctionator.Price(itemID))
		return days and days >= 1 and math.floor(days) * 86400 or 0
	end
	local generated = tonumber(d.generated)
	return generated and math.max(0, ns.Now() - generated) or nil
end

local STAT_NAMES = {
	STRENGTH = { "Forza", "Strength" }, AGILITY = { "Agilità", "Agility" }, STAMINA = { "Tempra", "Stamina" },
	INTELLECT = { "Intelletto", "Intellect" }, SPIRIT = { "Spirito", "Spirit" }, ARMOR = { "Armatura", "Armor" },
	ATTACK_POWER = { "Potenza d'attacco", "Attack power" }, RANGED_ATTACK_POWER = { "Potenza a distanza", "Ranged attack power" },
	DAMAGE_PER_SECOND = { "DPS dell'arma", "Weapon DPS" }, CRIT_RATING = { "Critico", "Crit" }, HIT_RATING = { "Colpire", "Hit" },
	SPELL_POWER = { "Potere magico", "Spell power" }, SPELL_DAMAGE_DONE = { "Danni magici", "Spell damage" },
	SPELL_HEALING_DONE = { "Cure", "Healing" }, MANA_REGENERATION = { "Mana ogni 5 s", "Mana per 5 s" },
	DEFENSE_SKILL_RATING = { "Difesa", "Defense" }, DODGE_RATING = { "Schivata", "Dodge" },
}
local ROLE_NAMES = {
	strength = { "fisico, Forza", "physical, Strength" }, agility = { "fisico, Agilità", "physical, Agility" },
	ranged = { "a distanza", "ranged" }, tank = { "tank", "tank" }, caster = { "incantatore", "caster" }, healer = { "guaritore", "healer" },
}
local function statName(k)
	local n = STAT_NAMES[k]
	if n then return ns.T(n[1], n[2]) end
	return (k:lower():gsub("_", " "))
end
local function number(v)
	if math.abs(v - math.floor(v + 0.5)) < 0.05 then return string.format("%+d", math.floor(v + 0.5)) end
	return string.format("%+.1f", v)
end

-- The piece against the one worn in its slot, in the app's points for this
-- character's role: what to buy (or keep) at a glance.
local function fitLines(tooltip, gain, changes, role, effects)
	local r = ROLE_NAMES[role or ""]
	local label = r and string.format(ns.T("Per te (%s)", "For you (%s)"), ns.T(r[1], r[2])) or ns.T("Per te", "For you")
	if math.abs(gain) < 0.5 then
		tooltip:AddDoubleLine(label, ns.T("come quello che indossi", "same as what you wear"), 1, 1, 1, 0.6, 0.6, 0.6)
	else
		local green = gain > 0
		tooltip:AddDoubleLine(label, string.format(ns.T("%s punti", "%s points"), number(gain)), 1, 1, 1, green and 0.3 or 1, green and 1 or 0.35, green and 0.3 or 0.35)
	end
	local parts = {}
	for i = 1, math.min(3, #changes) do
		parts[#parts + 1] = statName(changes[i].k) .. " " .. number(changes[i].d)
	end
	if #parts > 0 then tooltip:AddLine("|cffaaaaaa" .. table.concat(parts, " · ") .. "|r") end
	-- A proc or a use is worth something the points do not know.
	if effects then tooltip:AddLine("|cff888888" .. ns.T("Effetti speciali (proc, usi) non contati nei punti.", "Special effects (procs, uses) are not counted in the points.") .. "|r") end
end

-- The plan, where it matters: how many are still to buy (and the most to
-- pay), with every craft it is for, the rest of each set and the gold
-- behind it; or the price to sell at and the floor.
local function planLines(tooltip, itemID, posted)
	local lists = ns.Lists and ns.Lists()
	if type(lists) ~= "table" then return false end
	-- (The price to sell at and the floor already said by the first lines.)
	for _, l in ipairs(posted and {} or lists.posts or {}) do
		if l.i == itemID and tonumber(l.normal) and tonumber(l.min) then
			tooltip:AddDoubleLine(ns.T("Vendi a", "Sell at"), money(l.normal) .. "  |cff888888" .. ns.T("non sotto ", "not below ") .. money(l.min) .. "|r", 1, 0.82, 0, 1, 1, 1)
			return true
		end
	end
	-- A trade between houses: where to buy it, up to which price, and
	-- where to sell it.
	for _, l in ipairs(type(lists.carry) == "table" and lists.carry or {}) do
		if l.i == itemID and tonumber(l.max) and tonumber(l.sell) and ns.Queue and ns.Queue.HouseName then
			tooltip:AddDoubleLine(string.format("%s -> %s", ns.Queue.HouseName(l.at), ns.Queue.HouseName(l.to)),
				string.format("%s %s  |cff888888%s %s|r", ns.T("compra fino a", "buy up to"), money(tonumber(l.max)), ns.T("rivendi a", "sell at"), money(tonumber(l.sell))), 1, 0.82, 0, 1, 1, 1)
			return true
		end
	end
	local sets = ns.Sets and appData() and ns.Sets.Current()
	local e = sets and ns.Sets.LineFor(sets, itemID)
	if e and not e.vendor then
		tooltip:AddDoubleLine(ns.T("Da comprare", "To buy"), string.format("%d  |cff888888%s %s|r", e.need, ns.T("al massimo", "at most"), money(tonumber(e.max) or 0)), 1, 0.82, 0, 1, 1, 1)
		if e.set then
			tooltip:AddLine("|cffaaaaaa" .. ns.Sets.BuyText(e, true) .. "|r", 1, 1, 1, true)
			tooltip:AddLine("|cff888888" .. ns.Sets.GoldText(sets) .. "|r", 1, 1, 1, true)
		end
		return true
	end
	-- A reagent of the plan held, or held back with its set: every reagent.
	local text = sets and ns.Sets.ReagentText(sets, itemID, true)
	if text then
		tooltip:AddLine("|cffaaaaaa" .. text .. "|r", 1, 1, 1, true)
		if #sets.why > 0 then tooltip:AddLine("|cff888888" .. ns.Sets.GoldText(sets) .. "|r", 1, 1, 1, true) end
		return true
	end
	for _, l in ipairs(lists.shopping or {}) do
		if l.i == itemID and not l.vendor and tonumber(l.n) then
			tooltip:AddDoubleLine(ns.T("Da comprare", "To buy"), ns.T("fatto", "done"), 1, 0.82, 0, 0.3, 1, 0.3)
			return true
		end
	end
	return false
end

-- The addon's block in an item tooltip, each thing said once and in
-- one to three lines: first what to do with the item, in plain words with
-- the number (Native.lua's verdict; under a planned craft, how long its
-- batch takes to sell; a bargain with where it sells again on the same
-- line), for an item held that was bought what it cost beside what it
-- nets today, for a piece of gear whether to disenchant it (or for an
-- essence whether to convert it), the price only when no verdict says what
-- to do, then one line with the sales a day and, for a sale of the plan,
-- the least to take when it is not the price said, a line when a
-- hotfix moved its price level this week and one when its market here
-- was reset (Anomaly.lua). No title line: with no
-- verdict the price says it all. The rest (the price and what a product
-- fetches beside a verdict, the gear's points, a disenchant's results, a
-- recipe's figures, the plan's details, a coming event, where to find it,
-- a merchant paying more, where the prices come from) only while Shift is
-- held; where the prices come from also without Shift, in amber, once
-- they are over two hours old.
local function build(tooltip, itemID, link, data, state, shift)
	local min, market, sold = ns.GetPrice(itemID)
	if link and ns.LearnStats then ns.LearnStats(link) end
	local gain, changes, role, effects
	if link and ns.Fit then gain, changes, role, effects = ns.Fit(link) end
	local teaches = ns.RecipeItems and ns.RecipeItems.Entry(itemID) ~= nil
	local dir, event
	if ns.EventFor then dir, event = ns.EventFor(itemID) end
	-- A piece of gear: disenchant it, or sell it to a merchant or at
	-- auction (Disenchant.lua); an essence worth converting first.
	-- Where this copy is (`state`): worn (no advice to sell it), bound (no
	-- auction).
	local De = ns.Disenchant
	local de = De and De.Advice(itemID, link, data, state) or nil
	local essence = De and De.EssenceLine(itemID) or nil
	local verdict = ns.Verdict and ns.Verdict(itemID, link, { gain = gain, de = de or false, state = state })
	local plain = not link or ns.VariantFromLink(link) == ""
	-- What the units held were bought for, beside what they net today.
	local paid = plain and ns.PaidLine and ns.PaidLine(itemID) or nil
	-- A craft's product: what it fetches at auction and from a merchant.
	local worth = plain and ns.WorthLine and ns.WorthLine(itemID) or nil
	-- Where to find it (World.lua): the world catalogue, loaded the first
	-- time Shift asks for it.
	local W = ns.World
	local world = W and ((shift and W.ItemLines(itemID)) or (not shift and W.Has(itemID))) or nil
	-- A consumable of your raid nights (Raid.lua): how many a night uses,
	-- what crafting and buying one cost.
	local raid = plain and ns.Raid and ns.Raid.TooltipLine(itemID) or nil
	-- A sealed crate (CrateFavor.lua): the Merchant's Favor your last
	-- hand-ins of it paid.
	local crate = ns.CrateFavor and ns.CrateFavor.TooltipLine(itemID) or nil
	if not min and not gain and not teaches and not event and not verdict and not paid and not worth and not de and not essence and not world and not raid and not crate then return end
	local d = appData() or {}
	local source = ns.PriceSource(itemID)
	-- A sale of the plan: the least to take, when it is not the price said.
	local floor = verdict and verdict.kind == "sell" and tonumber(verdict.floor) or nil
	if floor and floor == tonumber(verdict.price) then floor = nil end
	-- The line that says what to do: the verdict, or for gear the
	-- disenchant's line (both name a price).
	local said = verdict ~= nil or de ~= nil
	local more = gain ~= nil or teaches or event ~= nil or min ~= nil or worth ~= nil or de ~= nil or world ~= nil
	local hint = (more and not shift) and ("|cff666666" .. ns.T("Maiusc: dettagli", "Shift: details") .. "|r") or nil
	-- A profession never read may need it: nothing about selling it.
	local unread = verdict ~= nil and verdict.kind == "unread"
	-- A merchant paying more than the auction house nets, by the one
	-- valuation (Guard.lua G.Outlet, the verdict's own when it has one):
	-- «Mercante 9s · asta ~5s 70c netti». The gear's disenchant line
	-- already weighs both.
	local versus
	if min and not de and not unread and plain and ns.Guard and ns.Guard.Outlet and (shift or (verdict and verdict.kind == "buy")) then
		local v = verdict and verdict.value or ns.Guard.Outlet(itemID, { bound = state == "bound" })
		if v and v.outlet == "merchant" and v.merchant and v.auction then versus = v end
	end
	local function versusText(v)
		return string.format(ns.T("Mercante %s · asta ~%s netti", "Merchant %s · auction ~%s net"), ns.Coins(v.merchant), ns.Coins(v.auction))
	end
	-- Whether anything shows without Shift, and whether the disenchant
	-- line went on the verdict's.
	local first, deMerged = false, false
	if verdict then
		local c = verdict.color or { 0.85, 0.72, 0.4 }
		-- A bargain and where it sells again, one line: the disenchant
		-- line's options for gear, else a merchant paying more.
		local merged
		if verdict.kind == "buy" and de then
			merged, deMerged = select(2, De.Line(de)), true
		elseif verdict.kind == "buy" and versus then
			merged, versus = versusText(versus), nil
		end
		tooltip:AddDoubleLine(verdict.text, merged or hint or "", c[1], c[2], c[3], 1, 1, 1)
		first = true
		-- A planned craft: how long its batch takes to sell, one short line.
		if verdict.sub then
			local s = verdict.subColor or { 0.62, 0.62, 0.62 }
			tooltip:AddLine(verdict.sub, s[1], s[2], s[3])
		end
	end
	if paid then tooltip:AddLine("|cffaaaaaa" .. paid .. "|r") first = true end
	if raid then tooltip:AddLine("|cffd9b866" .. raid .. "|r") first = true end
	if crate then tooltip:AddLine("|cffd9b866" .. crate .. "|r") first = true end
	if de and not deMerged then De.Tooltip(tooltip, de) first = true end
	if essence then tooltip:AddLine("|cffd9b866" .. essence .. "|r", 1, 1, 1, true) first = true end
	-- The value beside the cheapest listing: the scan's market value, or,
	-- when the one valuation skipped a lone cheap listing of this scan as
	-- bait (Guard.lua G.Ask), the price it reads past it, so that «Prezzo
	-- 6s» never stands alone beside a verdict that counted 80s.
	local value = market
	if min and source == "scan" and ns.Guard and ns.Guard.Ask then
		local ask = ns.Guard.Ask(itemID)
		if ask and ask > min and ask > (market or 0) then value = ask end
	end
	local function priceLine()
		tooltip:AddDoubleLine(ns.T("Prezzo", "Price"), money(min) .. ((value and value ~= min) and ("  |cff888888" .. ns.T("valore ", "value ") .. money(value) .. "|r") or ""), 1, 1, 1, 1, 1, 1)
	end
	-- Nothing to do with it: the price is what there is to say.
	if min and not said then priceLine() first = true end
	if min then
		local sales = sold and ns.SalesLine(itemID, sold)
		local least = floor and (ns.T("non sotto ", "not below ") .. ns.Coins(floor)) or nil
		local line = (sales and least) and (sales .. " · " .. least) or sales or (least and (least:sub(1, 1):upper() .. least:sub(2)))
		if line and hint and not said then
			-- No verdict to carry it: the sales line says there is more.
			tooltip:AddDoubleLine(line, hint, 0.82, 0.82, 0.82, 1, 1, 1)
			hint = nil
		elseif line then
			tooltip:AddLine(line, 0.82, 0.82, 0.82)
		end
		if line then first = true end
	end
	-- A hotfix moved its price level this week: its usual price counts only
	-- the days since (History.lua H.LevelNote), one short line.
	local level = (min or said) and ns.History and ns.History.LevelNote and ns.History.LevelNote(itemID)
	if level then tooltip:AddLine(level, 1, 0.76, 0.3, true) first = true end
	-- Its whole offer here was bought out and listed again far above its
	-- usual price (Anomaly.lua): the new level, whether it sells, what the
	-- player's own sales of it realised.
	local reset = (min or said) and plain and ns.Anomaly and ns.Anomaly.TooltipLine(itemID)
	if reset then tooltip:AddLine(reset, 1, 0.76, 0.3, true) first = true end
	if shift then
		if min and said then priceLine() end
		-- Who sells it, from the scan of this house: how many, and the one
		-- holding at least half the units (the scan is part of the stamp,
		-- so a new one redraws it).
		local sellers = ns.Scan and ns.Scan.SellersText and ns.Scan.SellersText(itemID)
		if sellers then tooltip:AddLine(sellers, 0.82, 0.82, 0.82) end
		if worth then tooltip:AddDoubleLine(ns.T("Ricavo", "Fetches"), worth, 1, 1, 1, 1, 1, 1) end
		if gain then fitLines(tooltip, gain, changes or {}, role, effects) end
		-- Each result of a disenchant, its chance and value; the skill.
		if de then De.TooltipDetails(tooltip, de) end
		-- An item that teaches a recipe: whether the recipe is worth buying.
		if teaches then ns.RecipeItems.Tooltip(tooltip, itemID) end
		planLines(tooltip, itemID, verdict ~= nil and (verdict.kind == "sell" or unread))
		-- A coming event that moves this item.
		if dir and event then
			local what = dir > 0 and ns.T("domanda in salita", "demand rising") or ns.T("prezzo in calo", "price falling")
			tooltip:AddDoubleLine(ns.T("Evento", "Event"), what .. " · " .. ns.Until(tonumber(event.at)), 1, 0.82, 0, dir > 0 and 0.3 or 1, dir > 0 and 1 or 0.35, dir > 0 and 0.3 or 0.35)
			tooltip:AddLine("|cff888888" .. ns.Plain(event.title) .. "|r")
		end
		-- The cheapest merchant and the best drop (at most 3 lines).
		if type(world) == "table" then
			for _, line in ipairs(world) do tooltip:AddLine(line, 0.82, 0.82, 0.82, true) end
		end
		-- A merchant pays at once what the auction house would net at best
		-- (the same figures the verdict weighed).
		if versus then
			tooltip:AddDoubleLine(ns.T("Rende di più al mercante", "A merchant pays more"), money(versus.merchant) .. "  |cff888888" .. ns.T("all'asta ", "at auction ") .. money(versus.auction) .. ns.T(" netti", " net") .. "|r", 1, 0.76, 0.3, 1, 1, 1)
		end
	end
	-- Where the prices come from and how old they are: under Shift, or in
	-- amber once they are old.
	if min then
		local age = priceAge(itemID, source, d)
		local stale = age ~= nil and age > STALE
		if shift or stale then
			tooltip:AddLine((stale and "|cffffc24d" or "|cff666666") .. sourceLine(itemID, source, d) .. "|r")
			first = true
		end
	end
	-- Nothing to show without Shift but what Shift shows: the hint alone.
	if not first and hint then tooltip:AddLine(hint) end
	tooltip:Show()
end

-- While the mouse rests on an item the game draws its tooltip again
-- several times a second: the same tooltip, the same item. The block each
-- tooltip got last is kept with what it was for (the item, its link,
-- Shift, the copy: worn, bound, not to disenchant) and given again to that
-- tooltip drawing that item, until the stamp moves (ns.Stamp: the bags,
-- the gold, the mail, a search, a scan, a purchase, …) and at most
-- ns.MEMO_TTL seconds. Another item, or another tooltip, is worked out.
local said = setmetatable({}, { __mode = "k" })
local REPEATABLE = { AddLine = true, AddDoubleLine = true, Show = true }

-- A stand-in for the tooltip: every call goes on to it, and the lines are
-- noted in `calls` ({ method, count, arguments… }). A call that cannot
-- simply be made again (anything but adding a line and showing) marks the
-- block as one not to keep.
local function recorder(tooltip, calls)
	return setmetatable({}, { __index = function(_, method)
		local v = tooltip[method]
		if type(v) ~= "function" then return v end
		return function(_, ...)
			if REPEATABLE[method] then
				calls[#calls + 1] = { method, select("#", ...), ... }
			else
				calls.other = true
			end
			return v(tooltip, ...)
		end
	end })
end

local function addLines(tooltip, itemID, link, data)
	if not (ns.db and ns.db.settings.tooltip) or not itemID then return end
	local state = ns.ItemState and ns.ItemState(data) or nil
	local shift = IsShiftKeyDown and IsShiftKeyDown() and true or false
	if not ns.Stamp then return build(tooltip, itemID, link, data, state, shift) end
	local De = ns.Disenchant
	local flagged = De and De.Flagged and De.Flagged(data) or false
	local key = string.format("%s|%s|%s|%s|%s", tostring(itemID), link or "", shift and "1" or "0", state or "", flagged and "1" or "0")
	local e = said[tooltip]
	if e and e.key == key and ns.Fresh(e.stamp, e.at) then
		-- (The stats of a piece seen are noted as on any showing.)
		if link and ns.LearnStats then ns.LearnStats(link) end
		for _, c in ipairs(e.calls) do tooltip[c[1]](tooltip, unpack(c, 3, c[2] + 2)) end
		return
	end
	said[tooltip] = nil
	local s, t = ns.Stamp(), ns.Clock()
	local calls = {}
	build(recorder(tooltip, calls), itemID, link, data, state, shift)
	if not calls.other then said[tooltip] = { key = key, stamp = s, at = t, calls = calls } end
end
ns.TooltipLines = addLines

local function tooltipLink(tooltip)
	if not (tooltip and tooltip.GetItem) then return nil end
	local ok, _, link = pcall(tooltip.GetItem, tooltip)
	if ok and type(link) == "string" then return link end
	return nil
end

-- Each call's time counts for /ac perf (Perf.lua): how often, the mean,
-- the worst; two looks at the clock and three numbers added, nothing made.
local P = ns.Perf
local clock = P and P.Clock

function ns.OnLoad()
	local N = ns.Native
	if TooltipDataProcessor and TooltipDataProcessor.AddTooltipPostCall and Enum and Enum.TooltipDataType then
		TooltipDataProcessor.AddTooltipPostCall(Enum.TooltipDataType.Item, function(tooltip, data)
			if not (data and data.id) then return end
			local t = clock and clock()
			ns.Safe(addLines, tooltip, data.id, tooltipLink(tooltip), data)
			if t then P.Add("tooltip", clock() - t) end
		end)
		if N then N.Set("tooltip", "attached") end
	elseif GameTooltip and GameTooltip.HookScript then
		GameTooltip:HookScript("OnTooltipSetItem", function(tooltip)
			local t = clock and clock()
			local _, link = tooltip:GetItem()
			local id = link and tonumber(link:match("item:(%d+)"))
			ns.Safe(addLines, tooltip, id, link)
			if t then P.Add("tooltip", clock() - t) end
		end)
		if N then N.Set("tooltip", "attached") end
	elseif N then
		N.Set("tooltip", "off", ns.T("manca TooltipDataProcessor e GameTooltip", "missing TooltipDataProcessor and GameTooltip"))
	end
end

-- Read-only API for other addons: AzerothCapitalAPI.GetPrice(itemID)
-- returns minBuyout, marketValue, soldPerDay (copper; nil when unknown).
AzerothCapitalAPI = {
	version = ns.version,
	GetPrice = function(itemID) return ns.GetPrice(tonumber(itemID)) end,
}
