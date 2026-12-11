-- Azeroth Capital — the profession panel («Pannello professione»), beside
-- the profession window: three lists and one "Craft" button.
--
--   Plan     the crafts of the app's production plan for the open
--            profession and how many the bags allow; a click starts a batch.
--   Profit   every recipe you know of this profession with its profit per
--            craft at today's prices (your scan's or the app's), worked out
--            in game: it needs no desktop app. A click crafts one.
--   Level up the path to 300 (a click crafts the current stretch, as many
--            as the bags allow), or the recipes that still give skill now,
--            by what one skill point costs at today's prices.
--
-- Each click starts one cast (a batch is one cast of the game's); nothing
-- runs on its own. It is one of the optional panels, off by default: the
-- game's own recipe list carries the profit, the plan's marks and count
-- (NativeCraft.lua).

local _, ns = ...
local C = {}
ns.CraftQueue = C

-- Crafts made since the app last counted the character's stock (its
-- export's basis), kept in the saved variables: a /reload or a disconnect
-- does not forget them, so a batch is never made twice. The app's next
-- export counts the products themselves.
local LOG_MAX, LOG_DAYS = 300, 7
function C.Log()
	local db = ns.db
	if type(db.crafted) ~= "table" then db.crafted = {} end
	return db.crafted
end

function C.Done(spell)
	local d = ns.AppData()
	local basis = d and (tonumber(d.basis) or tonumber(d.generated)) or 0
	local guid = UnitGUID and UnitGUID("player")
	local n = 0
	-- Every craft made since, whatever window started it (the game's own
	-- profession window too); the older log of this window's batches only
	-- where that record is still empty (a save from before it existed).
	local produced = type(ns.db.produced) == "table" and ns.db.produced or nil
	local log = (produced and #produced > 0) and produced or C.Log()
	for _, e in ipairs(log) do
		if type(e) == "table" and e.s == spell and (tonumber(e.at) or 0) > basis and (not e.c or e.c == guid) then
			n = n + (tonumber(e.n) or 0)
		end
	end
	return n
end

local function record(spell)
	local log = C.Log()
	local oldest = ns.Now() - LOG_DAYS * 86400
	local guid = UnitGUID and UnitGUID("player")
	local last = log[#log]
	-- One entry per batch: units of the same recipe a moment apart add up.
	if type(last) == "table" and last.s == spell and last.c == guid and ns.Now() - (tonumber(last.at) or 0) < 120 then
		last.n, last.at = (tonumber(last.n) or 0) + 1, ns.Now()
		return
	end
	log[#log + 1] = { at = ns.Now(), c = guid, s = spell, n = 1 }
	if #log > LOG_MAX or (tonumber(log[1].at) or 0) < oldest then
		local keep = {}
		for _, e in ipairs(log) do
			if type(e) == "table" and (tonumber(e.at) or 0) >= oldest then keep[#keep + 1] = e end
		end
		while #keep > LOG_MAX do table.remove(keep, 1) end
		ns.db.crafted = keep
	end
end

-- Every craft made, whatever window started it, for the app's accounting:
-- the reagents a craft used carry their cost over to what it made, so a
-- potion sold is counted against the herbs bought for it. One entry per
-- batch (`t` = when it began, never changed, so the app updates the same
-- entry as the batch grows); kept three weeks.
local PRODUCED_MAX, PRODUCED_DAYS = 1000, 21
function C.Produced(spell)
	local db = ns.db
	if not (db and spell and type(db.schematics) == "table" and db.schematics[spell]) then return end
	if type(db.produced) ~= "table" then db.produced = {} end
	local log, now = db.produced, ns.Now()
	local guid = UnitGUID and UnitGUID("player")
	local last = log[#log]
	if type(last) == "table" and last.s == spell and last.c == guid and now - (tonumber(last.at) or 0) < 120 then
		last.n, last.at = (tonumber(last.n) or 0) + 1, now
		if ns.Play then ns.Play.Count("crafts") end
		return
	end
	-- The number of the app's advice, when the recipe is on its list.
	local k
	for _, l in ipairs((ns.Lists and ns.Lists().crafts) or {}) do
		if l.spell == spell and tonumber(l.k) then k = tonumber(l.k) end
	end
	log[#log + 1] = { t = now, at = now, c = guid, s = spell, n = 1, k = k }
	if ns.Play then ns.Play.Count("crafts") end
	local oldest = now - PRODUCED_DAYS * 86400
	if #log > PRODUCED_MAX or (tonumber(log[1].at) or 0) < oldest then
		local keep = {}
		for _, e in ipairs(log) do
			if type(e) == "table" and (tonumber(e.at) or 0) >= oldest then keep[#keep + 1] = e end
		end
		while #keep > PRODUCED_MAX do table.remove(keep, 1) end
		db.produced = keep
	end
end

local ROWS = 8

-- Reagents in the bags for one craft of `spell`, from the schematic the
-- addon recorded: how many crafts they allow.
function C.Craftable(spell)
	local s = ns.db and ((ns.db.schematics and ns.db.schematics[spell]) or (type(ns.db.effects) == "table" and ns.db.effects[spell]))
	if not s or not s.r or #s.r == 0 then return nil end
	local n = math.huge
	for _, r in ipairs(s.r) do
		local have = (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(r[1], false)) or 0
		n = math.min(n, math.floor(have / math.max(1, r[2])))
	end
	if n == math.huge then return 0 end
	return n
end

local function currentProfession()
	local T = C_TradeSkillUI
	if T and T.GetBaseProfessionInfo then
		local info = T.GetBaseProfessionInfo()
		return info and info.professionName
	end
	return nil
end

-- The plan's crafts that belong to the open profession.
function C.Entries()
	local d = ns.AppData()
	local prof = currentProfession()
	local out = {}
	for _, line in ipairs(d and ns.Lists().crafts or {}) do
		local s = ns.db.schematics[line.spell]
		if s and (not prof or not s.prof or s.prof == prof) then
			local left = math.max(0, (line.n or 0) - C.Done(line.spell))
			if left > 0 then
				-- `now`: one craft at the prices known this minute (nil when one is missing).
				local v = C.Value and C.Value(line.spell)
				out[#out + 1] = { spell = line.spell, name = ns.Plain(line.name or s.name), n = left, profit = tonumber(line.profit) or 0, craftable = C.Craftable(line.spell) or 0, now = v and v.profit or nil }
			end
		end
	end
	table.sort(out, function(a, b) return a.profit > b.profit end)
	return out
end

-- ------------------------------------------------------------- recipes

local function itemName(id)
	local name = C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(id)
	if not name and C_Item and C_Item.GetItemInfo then name = C_Item.GetItemInfo(id) end
	return ns.Plain(name or ("#" .. tostring(id)))
end

-- How likely a craft is to give a skill point, by the recipe's colour in
-- the game's list: orange always does; yellow and green are the middle of
-- their ranges (the game does not say where in the range a recipe stands).
local CHANCE = { [0] = 1, [1] = 0.75, [2] = 0.25 }

-- The recipe's colour as a rank (0 orange, 1 yellow, 2 green, 3 grey) and
-- the skill points one craft can give, when the game tells.
function C.Difficulty(spell)
	local T = C_TradeSkillUI
	local info = T and T.GetRecipeInfo and T.GetRecipeInfo(spell)
	if type(info) ~= "table" or info.relativeDifficulty == nil then return nil end
	local d, E = info.relativeDifficulty, Enum and Enum.TradeskillRelativeDifficulty
	local rank = tonumber(d)
	if E then
		if d == E.Optimal then rank = 0 elseif d == E.Medium then rank = 1 elseif d == E.Easy then rank = 2 elseif d == E.Trivial then rank = 3 end
	end
	return rank, tonumber(info.numSkillUps)
end

-- One craft of a recipe at today's prices: what the product nets after the
-- house's cut, what the reagents cost (a merchant's price for what
-- merchants sell, else today's value at the auction house), and the profit.
-- `missing` lists what has no price; the profit is then unknown.
-- `memo`: prices already asked in this pass (a list of recipes shares its
-- reagents), so each item is priced once.
function C.Value(spell, memo)
	local s = ns.db and ((ns.db.schematics and ns.db.schematics[spell]) or (ns.db.unlearned and ns.db.unlearned[spell]))
	local G = ns.Guard
	if not (s and s.out and type(s.r) == "table" and G) then return nil end
	local function priceOf(id)
		local m = memo and memo[id]
		if not m then
			m = { G.Ask(id, memo) }
			m.vendor = ns.VendorBuyPrice and ns.VendorBuyPrice(id) or false
			if memo then memo[id] = m end
		end
		return m[1], m[2], m[3], m[4], m.vendor or nil
	end
	local yield = ((tonumber(s.min) or 1) + (tonumber(s.max) or tonumber(s.min) or 1)) / 2
	local cut = G.Cut()
	local ask, _, sold, source = priceOf(s.out)
	local v = { spell = spell, name = ns.Plain(s.name or ""), out = s.out, yield = yield, ask = ask, sold = sold, source = source, reagents = {}, missing = {} }
	if ask then
		-- Net of the cut and of the deposits expected to be lost while the
		-- products wait to sell (relisted up to three times).
		local _, _, onSale = ns.Scan and ns.Scan.Price and ns.Scan.Price(s.out)
		v.depositLoss = G.ExpectedDepositLoss(G.VendorPrice(s.out), yield, G.SellThrough(sold, onSale), cut > 0.05)
		v.net = math.floor(ask * (1 - cut)) * yield - v.depositLoss
	else
		v.missing[#v.missing + 1] = itemName(s.out)
	end
	local cost, resale = 0, 0
	for _, r in ipairs(s.r) do
		local id, qty = r[1], tonumber(r[2]) or 1
		local rAsk, value, _, _, vendor = priceOf(id)
		local unit = vendor or value
		v.reagents[#v.reagents + 1] = { i = id, n = qty, unit = unit, vendor = vendor ~= nil }
		if unit then cost = cost + unit * qty else v.missing[#v.missing + 1] = itemName(id) end
		-- What the reagents would bring sold as they are (those bought from
		-- a merchant bring nothing back).
		if not vendor and rAsk then resale = resale + math.floor(rAsk * (1 - cut)) * qty end
	end
	local reagentsPriced = #v.missing == 0 or (#v.missing == 1 and not ask)
	if reagentsPriced then v.cost = math.floor(cost + 0.5) end
	if #v.missing == 0 then
		v.profit = math.floor(v.net - cost + 0.5)
		v.margin = cost > 0 and v.profit / cost or nil
		-- Selling the reagents as they are would bring more than the product.
		v.sellReagents = resale > v.net
	end
	v.craftable = C.Craftable(spell) or 0
	-- What one skill point costs with this recipe: the reagents, less what
	-- the product brings back, over the points a craft is expected to give.
	local rank, ups = C.Difficulty(spell)
	v.rank = rank
	local chance = rank and CHANCE[rank]
	if chance and v.cost and (ups == nil or ups > 0) then
		local points = chance * math.max(1, ups or 1)
		local merchant = (G.VendorPrice(s.out) or 0) * yield
		local sells = v.sold ~= nil and v.sold >= 1
		v.point = {
			chance = chance, ups = math.max(1, ups or 1), sells = sells,
			-- The product handed to a merchant: what the point costs for sure.
			sure = (v.cost - merchant) / points,
			-- The product sold at auction at today's price.
			sold = v.net and (v.cost - v.net) / points or nil,
		}
		-- The auction figure counts only when the app knows the product sells.
		v.point.best = (sells and v.point.sold) or v.point.sure
	end
	return v
end

-- The recipes of the open profession that still give skill, by the cost
-- of one point, the cheapest first.
function C.Leveling()
	local out = {}
	for _, v in ipairs(C.Recipes()) do
		if v.point then out[#out + 1] = v end
	end
	table.sort(out, function(a, b)
		if a.point.best ~= b.point.best then return a.point.best < b.point.best end
		return a.name < b.name
	end)
	return out
end

-- The open profession's skill: level, most it can reach now.
function C.Skill()
	local T = C_TradeSkillUI
	local info = T and T.GetBaseProfessionInfo and T.GetBaseProfessionInfo()
	if type(info) ~= "table" or not tonumber(info.skillLevel) then return nil end
	return tonumber(info.skillLevel), tonumber(info.maxSkillLevel)
end

-- Every recipe of the open profession this character knows, the most
-- profitable first; those with no price last.
function C.Recipes()
	local prof = currentProfession()
	local c = ns.Char()
	local known = c and c.recipes or {}
	local out, memo = {}, {}
	for spell, s in pairs(ns.db and ns.db.schematics or {}) do
		if type(s) == "table" and known[spell] and (not prof or not s.prof or s.prof == prof) then
			local v = C.Value(spell, memo)
			if v then out[#out + 1] = v end
		end
	end
	table.sort(out, function(a, b)
		if (a.profit ~= nil) ~= (b.profit ~= nil) then return a.profit ~= nil end
		if a.profit and b.profit and a.profit ~= b.profit then return a.profit > b.profit end
		return a.name < b.name
	end)
	return out
end

-- Where the prices of the recipes come from, in words.
function C.PriceSource()
	local scan = ns.Scan and ns.Scan.Last()
	local d = ns.AppData()
	if scan and (not d or (tonumber(scan.at) or 0) > (tonumber(d.generated) or 0)) then
		return string.format(ns.T("Prezzi: la tua %s.", "Prices: your %s."), ns.Scan.AgeText() or "scan")
	end
	if d then
		local age = ns.Session and ns.Session.DataAgeHours and ns.Session.DataAgeHours()
		if age and age >= 1 then return string.format(ns.T("Prezzi dell'app di %d h fa.", "The app's prices of %d h ago."), math.floor(age)) end
		return ns.T("Prezzi dell'app.", "The app's prices.")
	end
	if Auctionator and ns.Auctionator and ns.Auctionator.Price and type(Auctionator.API) == "table" then
		return ns.T("Prezzi: quelli di Auctionator. Una scansione all'asta li aggiorna tutti.", "Prices: Auctionator's. A scan at the auction house refreshes them all.")
	end
	return ns.T("Nessun prezzo: apri la casa d'aste (la scansione parte da sola) o usa l'app.", "No prices: open the auction house (the scan starts by itself) or use the app.")
end

C.view = "plan"    -- "plan", "recipes" or "level"
C.offset = 0       -- first recipe shown (the list scrolls)
C.recipe = nil     -- recipe picked in the Recipes list
C.selected = 1
C.status = ""
C.pending = nil

-- Called from the button of the Recipes list: one craft of the recipe
-- picked.
function C.CraftRecipe()
	local spell = C.recipe
	local s = spell and ns.db.schematics[spell]
	if not s then return false end
	if (C.Craftable(spell) or 0) <= 0 then
		C.status = string.format(ns.T("Mancano i reagenti per %s.", "Reagents missing for %s."), ns.Plain(s.name or ""))
		return false
	end
	if not (C_TradeSkillUI and C_TradeSkillUI.CraftRecipe) then return false end
	C.pending = { spell = spell, count = 1, free = true }
	C_TradeSkillUI.CraftRecipe(spell, 1)
	C.status = string.format(ns.T("Creo 1 × %s…", "Crafting 1 × %s…"), ns.Plain(s.name or ""))
	return true
end

-- `count` crafts of a recipe in one cast: the game's CraftRecipe takes how
-- many to make as its second argument (as the plan's batches have always
-- used it). Only from a click or key press.
function C.CraftSpell(spell, count, name)
	if not (C_TradeSkillUI and C_TradeSkillUI.CraftRecipe) or not spell or (count or 0) <= 0 then return false end
	C.pending = { spell = spell, count = count }
	C_TradeSkillUI.CraftRecipe(spell, count)
	C.status = string.format(ns.T("Creo %d × %s…", "Crafting %d × %s…"), count, ns.Plain(name or ""))
	return true
end

-- The current stretch of a profession's path to 300 at `skill` (of `max`):
-- its recipe, the crafts left in it and how many the bags allow; or the rank
-- to learn first. nil when the profession has no path or nothing is left.
function C.PathStep(professionName, skill, max)
	local L = ns.Leveling
	if not (L and professionName and skill) then return nil end
	local path, slug = L.Path(professionName)
	if not path then return nil end
	for _, r in ipairs(L.Rows(path, skill, max or 0)) do
		if r.kind == "r" and r.due then return { rank = r, slug = slug, prof = professionName } end
		if r.kind == "c" then
			local ready = r.known and (C.Craftable(r.step.id) or 0) or 0
			local n = r.crafts and math.min(r.crafts, ready) or ready
			return { spell = r.step.id, name = L.Name(r.step), crafts = r.crafts, ready = ready, n = n, known = r.known,
				enchant = (tonumber(r.step.p) or 0) == 0, learn = r.learn, slug = slug, prof = professionName, row = r }
		end
	end
	return nil
end

-- The path's current stretch, crafted from the panel's button or the key:
-- as many as the stretch takes and the bags allow, in one click.
function C.CraftPath()
	local cur = C.pathCurrent
	if not (cur and cur.known) then return false end
	local spell = cur.step.id
	local ready = C.Craftable(spell) or 0
	local n = cur.crafts and math.min(cur.crafts, ready) or ready
	if n <= 0 then
		C.status = string.format(ns.T("Mancano i reagenti per %s.", "Reagents missing for %s."), ns.Leveling.Name(cur.step))
		return false
	end
	return C.CraftSpell(spell, n, ns.Leveling.Name(cur.step))
end

-- Called from the button: one batch of the selected craft.
function C.CraftSelected()
	local e = C.Entries()[C.selected]
	if not e then return false end
	local count = math.min(e.n, e.craftable)
	if count <= 0 then
		C.status = string.format(ns.T("Mancano i reagenti per %s: guarda la lista della spesa.", "Reagents missing for %s: check the shopping list."), e.name)
		return false
	end
	if not (C_TradeSkillUI and C_TradeSkillUI.CraftRecipe) then return false end
	C.pending = { spell = e.spell, count = count }
	C_TradeSkillUI.CraftRecipe(e.spell, count)
	C.status = string.format(ns.T("Creo %d × %s…", "Crafting %d × %s…"), count, e.name)
	return true
end

function C.OnCrafted()
	local p = C.pending
	if not p then return end
	record(p.spell)
	p.count = p.count - 1
	if p.count <= 0 then C.pending = nil end
end

-- ------------------------------------------------------------------- panel

local function profitText(v)
	if not v.profit then return "|cff9e9e9e" .. ns.T("manca un prezzo", "a price is missing") .. "|r" end
	local color = v.profit >= 0 and "|cff66db80" or "|cffff5c54"
	local text = color .. (v.profit < 0 and "-" or "+") .. ns.Money(math.abs(v.profit)) .. "|r"
	if v.sold then text = text .. string.format(" |cff9e9e9e· %d%s|r", math.floor(v.sold + 0.5), ns.T("/g", "/d")) end
	return text
end

-- The breakdown of a recipe, for the tooltip of its row.
function C.Explain(v)
	local lines = {}
	if v.ask then
		lines[#lines + 1] = string.format(ns.T("Si vende a %s: netti %s dopo il taglio%s.", "Sells at %s: %s net after the cut%s."), ns.Money(v.ask), ns.Money(v.net),
			v.yield ~= 1 and string.format(ns.T(" (ne escono %.1f)", " (makes %.1f)"), v.yield) or "")
	end
	for _, r in ipairs(v.reagents) do
		lines[#lines + 1] = string.format("%d × %s: %s", r.n, itemName(r.i), r.unit and (ns.Money(math.floor(r.unit * r.n + 0.5)) .. (r.vendor and ns.T(" (mercante)", " (merchant)") or "")) or ns.T("prezzo sconosciuto", "price unknown"))
	end
	if v.profit then
		lines[#lines + 1] = string.format(ns.T("Profitto per craft: %s%s", "Profit per craft: %s%s"), (v.profit < 0 and "-" or "+") .. ns.Money(math.abs(v.profit)), v.margin and string.format(" (%d%%)", math.floor(v.margin * 100 + 0.5)) or "")
		if v.sellReagents then lines[#lines + 1] = ns.T("Rende di più vendere i reagenti così come sono.", "Selling the reagents as they are pays more.") end
	else
		lines[#lines + 1] = string.format(ns.T("Manca il prezzo di: %s.", "No price for: %s."), table.concat(v.missing, ", "))
	end
	lines[#lines + 1] = v.sold and string.format(ns.T("Se ne vendono circa %d al giorno.", "About %d sell a day."), math.floor(v.sold + 0.5))
		or ns.T("Vendite al giorno sconosciute: creane poche alla volta.", "Sales a day unknown: craft a few at a time.")
	return lines
end

local RANK_COLOR = { [0] = "|cffff8040", [1] = "|cffffff00", [2] = "|cff40bf40" }

local function pointText(v)
	local cost = v.point.best
	local text = cost <= 0 and ("|cff66db80" .. ns.T("in guadagno", "at a profit") .. "|r") or (ns.Money(math.floor(cost + 0.5)) .. ns.T("/punto", "/point"))
	if v.craftable > 0 then text = text .. string.format(" |cff9e9e9e· %d|r", v.craftable) end
	return text
end

-- The sum behind the cost of a point, for the tooltip of its row.
function C.ExplainPoint(v)
	local p, lines = v.point, {}
	local colour = ({ [0] = ns.T("arancione: un punto a ogni craft", "orange: a point at every craft"), [1] = ns.T("gialla: circa 3 punti ogni 4 craft (stima)", "yellow: about 3 points in 4 crafts (estimate)"), [2] = ns.T("verde: circa 1 punto ogni 4 craft (stima)", "green: about 1 point in 4 crafts (estimate)") })[v.rank]
	lines[#lines + 1] = ns.T("Ricetta ", "Recipe ") .. colour .. (p.ups > 1 and string.format(ns.T(", fino a %d punti", ", up to %d points"), p.ups) or "") .. "."
	lines[#lines + 1] = string.format(ns.T("Reagenti per un craft: %s.", "Reagents for one craft: %s."), ns.Money(v.cost))
	lines[#lines + 1] = string.format(ns.T("Col prodotto dato al mercante: %s a punto.", "With the product given to a merchant: %s a point."), ns.Money(math.max(0, math.floor(p.sure + 0.5))))
	if p.sold then
		local at = p.sold <= 0 and ns.T("sale in guadagno", "levels at a profit") or (ns.Money(math.floor(p.sold + 0.5)) .. ns.T(" a punto", " a point"))
		lines[#lines + 1] = string.format(ns.T("Col prodotto venduto all'asta a %s: %s%s", "With the product sold at auction at %s: %s%s"), ns.Money(v.ask), at,
			p.sells and "." or ns.T(" (non so se si vende: conta il mercante).", " (no sales data: the merchant figure counts)."))
	end
	return lines
end

-- The path of the open profession: the app's, or the addon's own.
local function openPath()
	local T = C_TradeSkillUI
	local info = T and T.GetBaseProfessionInfo and T.GetBaseProfessionInfo()
	if not (ns.Leveling and type(info) == "table") then return nil end
	return ns.Leveling.Path(info.professionName)
end

-- The craft button beside the materials button (the path), or alone.
local function layoutButtons(f, withShop)
	f.craft:ClearAllPoints()
	if withShop then
		f.craft:SetSize(200, 28)
		f.craft:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 14)
		f.shop:Show()
	else
		f.craft:SetSize(312, 28)
		f.craft:SetPoint("BOTTOM", f, "BOTTOM", 0, 14)
		f.shop:Hide()
	end
end

-- The Level up tab with the app's path: the steps still ahead of the
-- skill, the first row switching to the recipes of right now.
local function refreshPath(f, path, slug, skill, max)
	local L = ns.Leveling
	local rows = L.Rows(path, skill, max)
	local list = { { toggle = "now" } }
	for _, r in ipairs(rows) do list[#list + 1] = r end
	C.shown, C.path = list, { path = path, slug = slug, rows = rows, skill = skill }
	C.offset = math.max(0, math.min(C.offset, math.max(0, #list - ROWS)))
	-- The recipe the button crafts: the one picked, else the current step's.
	local current
	for _, r in ipairs(rows) do
		if r.kind == "c" then
			if r.step.id == C.recipe then current = r break end
			current = current or r
		end
	end
	if current and current.step.id ~= C.recipe then
		local picked = false
		for _, r in ipairs(rows) do if r.kind == "c" and r.step.id == C.recipe then picked = true end end
		if not picked then C.recipe = current.step.id end
	end
	for r = 1, ROWS do
		local row, v = f.rows[r], list[C.offset + r]
		row.value = v or false
		if v and v.toggle then
			row.left:SetText("|cffd9b866" .. string.format(ns.T("Percorso fino a %d", "Path to %d"), tonumber(path.target) or 300) .. "|r")
			row.right:SetText(ns.T("clic: ricette di adesso", "click: recipes right now"))
			row.left:SetTextColor(0.85, 0.72, 0.4)
			row:Show()
		elseif v then
			local left, right = L.RowText(v, skill)
			row.left:SetText(left)
			row.right:SetText(right)
			if v.kind == "c" and v.step.id == C.recipe then row.left:SetTextColor(0.85, 0.72, 0.4) else row.left:SetTextColor(0.85, 0.85, 0.85) end
			row:Show()
		else
			row:Hide()
		end
	end
	layoutButtons(f, true)
	f.shop:SetText(L.Sent() == slug and ns.T("Togli spesa", "Clear list") or ns.T("Spesa all'asta", "Shopping"))
	local ready = current and current.known and C.Craftable(current.step.id) or nil
	C.pathCurrent = current
	if current and not current.known then
		f.craft:SetText(ns.T("Ricetta da imparare", "Recipe to learn"))
		f.craft:Disable()
	elseif current and (tonumber(current.step.p) or 0) == 0 then
		-- An enchantment needs the item it goes on: the game's window casts it.
		f.craft:SetText((ready or 0) > 0 and string.format(ns.T("Dalla finestra del gioco (%d pronti)", "From the game's window (%d ready)"), ready) or ns.T("Mancano reagenti", "Missing reagents"))
		f.craft:Disable()
	elseif current then
		-- The whole stretch in one click, as far as the bags allow.
		local n = current.crafts and math.min(current.crafts, ready or 0) or (ready or 0)
		local label = ns.T("Mancano reagenti", "Missing reagents")
		if n > 0 and current.crafts and n >= current.crafts then
			label = string.format(ns.T("Crea tutti (%d)", "Craft all (%d)"), n)
		elseif n > 0 then
			label = string.format(ns.T("Crea %d di %d", "Craft %d of %d"), n, current.crafts or n)
		end
		f.craft:SetText(label)
		if n > 0 and not C.pending then f.craft:Enable() else f.craft:Disable() end
	else
		f.craft:SetText(ns.T("Niente da creare", "Nothing to craft"))
		f.craft:Disable()
	end
	f.status:SetText(C.status ~= "" and C.status or L.Status(path, rows, skill, max, slug))
end

local function refreshLevel(f)
	local path, slug = openPath()
	local skillNow, maxNow = C.Skill()
	if path and skillNow and C.levelMode ~= "now" then return refreshPath(f, path, slug, skillNow, maxNow or 0) end
	C.path, C.pathCurrent = nil, nil
	layoutButtons(f, false)
	local recipes = C.Leveling()
	-- With a path from the app, the first row leads back to it.
	if path and skillNow then
		local list = { { toggle = "path" } }
		for _, v in ipairs(recipes) do list[#list + 1] = v end
		recipes = list
	end
	C.shown = recipes
	C.offset = math.max(0, math.min(C.offset, math.max(0, #recipes - ROWS)))
	local picked
	for r = 1, ROWS do
		local row, v = f.rows[r], recipes[C.offset + r]
		row.value = v or false
		if v and v.toggle then
			row.left:SetText("|cffd9b866" .. ns.T("Ricette di adesso", "Recipes right now") .. "|r")
			row.right:SetText(ns.T("clic: percorso fino a 300", "click: the path to 300"))
			row.left:SetTextColor(0.85, 0.72, 0.4)
			row:Show()
		elseif v then
			row.left:SetText((RANK_COLOR[v.rank] or "") .. v.name .. "|r")
			row.right:SetText(pointText(v))
			row.left:SetTextColor(0.85, 0.85, 0.85)
			if v.spell == C.recipe then picked = v end
			row:Show()
		else
			row:Hide()
		end
	end
	if not picked then
		for _, v in ipairs(recipes) do if v.spell == C.recipe then picked = v end end
	end
	if picked then
		f.craft:SetText(picked.craftable > 0 and string.format(ns.T("Crea 1 (%d pronti)", "Craft 1 (%d ready)"), picked.craftable) or ns.T("Mancano reagenti", "Missing reagents"))
		if picked.craftable > 0 and not C.pending then f.craft:Enable() else f.craft:Disable() end
	else
		f.craft:SetText(ns.T("Scegli una ricetta", "Pick a recipe"))
		f.craft:Disable()
	end
	local skill, max = C.Skill()
	local status
	if C.status ~= "" then
		status = C.status
	elseif skill and max and skill >= max then
		status = string.format(ns.T("Abilità %d di %d: sei al massimo, passa dall'istruttore.", "Skill %d of %d: at the cap, visit the trainer."), skill, max)
	elseif #C.Leveling() == 0 then
		status = ns.T("Nessuna ricetta che dia punti con un prezzo noto: impara ricette nuove dall'istruttore, o fai una scansione all'asta.", "No recipe that gives skill with a known price: learn new recipes at the trainer, or scan the auction house.")
	else
		local best = C.Leveling()[1]
		status = (skill and max and string.format(ns.T("Abilità %d di %d. ", "Skill %d of %d. "), skill, max) or "")
			.. string.format(ns.T("Il punto più economico adesso: %s.", "The cheapest point right now: %s."), best.name)
	end
	f.status:SetText(status)
end

local function refreshRecipes(f)
	local recipes = C.Recipes()
	C.shown = recipes
	C.offset = math.max(0, math.min(C.offset, math.max(0, #recipes - ROWS)))
	local picked
	for r = 1, ROWS do
		local row, v = f.rows[r], recipes[C.offset + r]
		row.value = v or false
		if v then
			row.left:SetText(v.name)
			row.right:SetText(profitText(v))
			if v.spell == C.recipe then picked = v row.left:SetTextColor(0.85, 0.72, 0.4) else row.left:SetTextColor(0.85, 0.85, 0.85) end
			row:Show()
		else
			row:Hide()
		end
	end
	if not picked then
		for _, v in ipairs(recipes) do if v.spell == C.recipe then picked = v end end
	end
	if picked then
		f.craft:SetText(picked.craftable > 0 and string.format(ns.T("Crea 1 (%d pronti)", "Craft 1 (%d ready)"), picked.craftable) or ns.T("Mancano reagenti", "Missing reagents"))
		if picked.craftable > 0 and not C.pending then f.craft:Enable() else f.craft:Disable() end
	else
		f.craft:SetText(ns.T("Scegli una ricetta", "Pick a recipe"))
		f.craft:Disable()
	end
	local status
	if #recipes == 0 then
		status = ns.T("Nessuna ricetta registrata per questa professione: scorri l'elenco del gioco una volta.", "No recipe recorded for this profession: scroll the game's list once.")
	elseif C.status ~= "" then
		status = C.status
	else
		status = C.PriceSource()
		if #recipes > ROWS then status = status .. string.format(ns.T(" %d–%d di %d: scorri con la rotella.", " %d–%d of %d: scroll with the wheel."), C.offset + 1, math.min(#recipes, C.offset + ROWS), #recipes) end
	end
	f.status:SetText(status)
end

local function refresh()
	local f = C.frame
	if not f or not f:IsShown() then return end
	for view, tab in pairs(f.tabs) do
		if view == C.view then tab:Disable() else tab:Enable() end
	end
	if C.view == "level" then return refreshLevel(f) end
	layoutButtons(f, false)
	if C.view == "recipes" then return refreshRecipes(f) end
	local entries = C.Entries()
	if C.selected > #entries then C.selected = math.max(1, #entries) end
	-- Until a row is picked, the selection moves to the first craft the bags
	-- allow when the chosen one has no reagents yet, so the button does not
	-- wait on a blocked row.
	local chosen = entries[C.selected]
	if not C.picked and chosen and math.min(chosen.n, chosen.craftable) <= 0 then
		for idx, e in ipairs(entries) do
			if math.min(e.n, e.craftable) > 0 then C.selected = idx break end
		end
	end
	for r = 1, ROWS do
		local row, e = f.rows[r], entries[r]
		row.value = false
		if e then
			row.left:SetText(string.format("%s ×%d", e.name, e.n))
			-- A planned craft that would lose money at the prices of now says so.
			local profit = (e.now and e.now < 0) and ("|cffff5c54" .. ns.T("ora in perdita", "at a loss now") .. "|r") or ns.Money(e.profit)
			row.right:SetText(string.format("%s · %d %s", profit, e.craftable, ns.T("pronti", "ready")))
			if r == C.selected then row.left:SetTextColor(0.85, 0.72, 0.4) else row.left:SetTextColor(0.85, 0.85, 0.85) end
			row:Show()
		else
			row:Hide()
		end
	end
	local e = entries[C.selected]
	if e then
		local count = math.min(e.n, e.craftable)
		f.craft:SetText(count > 0 and string.format(ns.T("Crea %d", "Craft %d"), count) or ns.T("Mancano reagenti", "Missing reagents"))
		if count > 0 and not C.pending then f.craft:Enable() else f.craft:Disable() end
	else
		f.craft:SetText(ns.T("Niente da creare", "Nothing to craft"))
		f.craft:Disable()
	end
	f.status:SetText(#entries == 0 and ns.T("Nessun craft del piano per questa professione: guarda Profitto, o crea un piano nell'app.", "No planned craft for this profession: see Profit, or make a plan in the app.") or C.status)
end
C.Refresh = refresh

function C.Build()
	if C.frame then return C.frame end
	local parent = ProfessionsFrame or TradeSkillFrame or UIParent
	local f = CreateFrame("Frame", "AzerothCapitalCraftPanel", parent, "BasicFrameTemplateWithInset")
	-- (Room under the eight rows for three lines of status.)
	f:SetSize(340, 344)
	-- Beside the profession window, clear of the tabs the game draws along
	-- its right edge (and that must stay clickable); on the screen when
	-- that window is another addon's. Dragged, it stays where it is put.
	ns.Windows.Attach(f, "craft", "craft", function(frame, host)
		if host then frame:SetPoint("TOPLEFT", host, "TOPRIGHT", 48, 0) else frame:SetPoint("RIGHT", UIParent, "RIGHT", -40, 0) end
	end)
	ns.Windows.Place("craft")
	f:Hide()
	local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	title:SetPoint("TOP", f, "TOP", 0, -6)
	title:SetText(ns.T("Pannello professione", "Profession panel"))
	f.tabs = {}
	local labels = { plan = ns.T("Piano", "Plan"), recipes = ns.T("Profitto", "Profit"), level = ns.T("Per salire", "Level up") }
	for i, view in ipairs({ "plan", "recipes", "level" }) do
		local tab = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		tab:SetSize(102, 20)
		tab:SetPoint("TOPLEFT", f, "TOPLEFT", 14 + (i - 1) * 105, -30)
		tab:SetText(labels[view])
		tab:SetScript("OnClick", function() C.SetView(view) end)
		f.tabs[view] = tab
	end
	-- The Recipes list scrolls with the mouse wheel.
	if f.EnableMouseWheel then f:EnableMouseWheel(true) end
	f:SetScript("OnMouseWheel", function(_, delta)
		if C.view == "plan" then return end
		C.offset = math.max(0, C.offset - (tonumber(delta) or 0) * 3)
		C.Refresh()
	end)
	f.rows = {}
	for r = 1, ROWS do
		local row = CreateFrame("Button", nil, f)
		row:SetSize(312, 22)
		row:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -58 - (r - 1) * 24)
		-- Name and figures in their own columns: a long recipe name is cut
		-- short instead of running under the profit.
		row.left = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		row.left:SetPoint("LEFT", row, "LEFT", 0, 0)
		row.left:SetWidth(186)
		row.left:SetJustifyH("LEFT")
		row.left:SetWordWrap(false)
		row.right = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
		row.right:SetPoint("RIGHT", row, "RIGHT", 0, 0)
		row.right:SetWidth(122)
		row.right:SetJustifyH("RIGHT")
		row.right:SetWordWrap(false)
		row:SetScript("OnClick", function()
			if C.view ~= "plan" then
				local v = row.value
				if v and v.toggle then
					-- The first row of Level up: the app's path, or the recipes of now.
					C.levelMode, C.status, C.offset = v.toggle, "", 0
				elseif v and v.kind == "r" then
					-- The rank's trainer (or where its book or quest is): on
					-- its way, with TomTom or the map's pin.
					C.status = ""
					local place = ns.Places and ns.Places.ForRank(v.step.places)
					if place then ns.Places.Go(place) end
				elseif v then
					local spell = v.kind == "c" and v.step.id or v.spell
					C.recipe, C.status = spell, ""
					-- The game's own window shows the recipe too.
					if C_TradeSkillUI and C_TradeSkillUI.OpenRecipe then pcall(C_TradeSkillUI.OpenRecipe, spell) end
				end
			else
				C.selected, C.picked = r, true
			end
			refresh()
		end)
		row:SetScript("OnEnter", function(self)
			local v = self.value
			if not (v and GameTooltip) then return end
			GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
			if v.toggle then
				GameTooltip:AddLine(ns.T("Per salire", "Level up"), 0.85, 0.72, 0.4)
				local path = (C.path and C.path.path) or openPath()
				GameTooltip:AddLine((path and path.own)
					and ns.T("Il percorso fino a 300 è calcolato qui in gioco, ai prezzi della tua asta; «ricette di adesso» guarda solo quelle che conosci, ai prezzi di questo momento.", "The path to 300 is worked out here in the game, at your auction house's prices; “recipes right now” looks only at the ones you know, at this moment's prices.")
					or ns.T("Il percorso fino a 300 lo calcola l'app ai prezzi della tua asta; «ricette di adesso» guarda solo quelle che conosci, ai prezzi di questo momento.", "The path to 300 is worked out by the app at your auction house's prices; “recipes right now” looks only at the ones you know, at this moment's prices."), 1, 1, 1, true)
				for _, line in ipairs((path and type(path.notes) == "table") and path.notes or {}) do GameTooltip:AddLine(tostring(line), 0.75, 0.75, 0.75, true) end
			elseif v.kind then
				GameTooltip:AddLine(v.kind == "c" and ns.Leveling.Name(v.step) or tostring(v.step.n), 0.85, 0.72, 0.4)
				for _, line in ipairs(ns.Leveling.Explain(v, C.path and C.path.skill or 0, C.path and C.path.slug)) do GameTooltip:AddLine(line, 1, 1, 1, true) end
				local place = v.kind == "r" and ns.Places and ns.Places.ForRank(v.step.places)
				if place then GameTooltip:AddLine(ns.Places.Hint(place), 0.6, 0.9, 0.6, true) end
			else
				GameTooltip:AddLine(v.name, 0.85, 0.72, 0.4)
				for _, line in ipairs((C.view == "level" and v.point) and C.ExplainPoint(v) or C.Explain(v)) do GameTooltip:AddLine(line, 1, 1, 1, true) end
			end
			GameTooltip:Show()
		end)
		row:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		f.rows[r] = row
	end
	f.status = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.status:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 50)
	f.status:SetWidth(312)
	f.status:SetJustifyH("LEFT")
	f.craft = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.craft:SetSize(312, 28)
	f.craft:SetPoint("BOTTOM", f, "BOTTOM", 0, 14)
	f.craft:SetScript("OnClick", function()
		if C.view == "plan" then
			ns.Safe(C.CraftSelected)
		elseif C.view == "level" and C.path then
			ns.Safe(C.CraftPath)
		else
			ns.Safe(C.CraftRecipe)
		end
		refresh()
	end)
	-- With the path: what is left of it to buy goes to the auction panel's
	-- Buy tab (a second click takes it back). Nothing is bought here.
	f.shop = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.shop:SetSize(108, 28)
	f.shop:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 14)
	f.shop:SetScript("OnClick", function() ns.Safe(C.ToggleShopping) refresh() end)
	f.shop:Hide()
	C.frame = f
	return f
end

-- Sends what the rest of the path buys at the auction house to the Buy
-- tab, or takes it back.
function C.ToggleShopping()
	local L, p = ns.Leveling, C.path
	if not (L and p) then return end
	if L.Sent() == p.slug then
		L.ClearBuy()
		-- Taken back by hand: not sent again by itself.
		L.SetAuto(false)
		C.status = ns.T("Materiali del percorso tolti dalla scheda Compra.", "The path's materials are off the Buy tab.")
		return
	end
	L.SetAuto(true)
	local n, vendor, spare, recipes = L.SendToBuy(p.path, p.slug, p.rows)
	if n == 0 and #vendor == 0 then
		C.status = ns.T("Niente da comprare per il resto del percorso.", "Nothing to buy for the rest of the path.")
		return
	end
	local text = string.format(ns.T("%d materiali nella scheda Compra dell'asta.", "%d materials on the auction panel's Buy tab."), n - (recipes or 0))
	-- The recipes to learn are bought with the materials, and listed first.
	if (recipes or 0) > 0 then
		text = string.format(ns.T("Nella scheda Compra dell'asta: %d %s da imparare (in cima) e %d materiali.", "On the auction panel's Buy tab: %d %s to learn (at the top) and %d materials."), recipes,
			recipes == 1 and ns.T("ricetta", "recipe") or ns.T("ricette", "recipes"), n - recipes)
	end
	-- The crafts shown are averages: the list buys what makes each stretch
	-- sure, and says so.
	if (spare or 0) > 0 then
		text = text .. " " .. string.format(ns.T("Bastano %d volte su 100 (%d creazioni oltre la media; l'avanzo si rivende).",
			"Enough %d times in 100 (%d crafts over the average; what is left over sells again)."), math.floor(L.Sure() * 100 + 0.5), spare)
	end
	if #vendor > 0 then
		local names = {}
		for k = 1, math.min(3, #vendor) do names[k] = string.format("%d × %s", vendor[k].n, tostring(vendor[k].name)) end
		text = text .. " " .. ns.T("Dal mercante: ", "From a merchant: ") .. table.concat(names, ", ") .. (#vendor > 3 and "…" or ".")
	end
	C.status = text
end

function C.SetView(view)
	C.view, C.status, C.offset = (view == "recipes" or view == "level") and view or "plan", "", 0
	refresh()
end

-- The panel opens with the profession window: on the plan when it has
-- crafts for this profession, else on the recipes and their profit.
local function show()
	-- One of the optional panels: off by default, the game's window shows the
	-- profit, the plan's marks and quantity by itself (NativeCraft.lua).
	if not (ns.PanelsOn() and ns.db.settings.craftPanel ~= false) then return end
	local planned = ns.AppData() and #C.Entries() > 0
	local recipes = #C.Recipes()
	-- An enchanter knows no recipe that makes an item: the path is the panel.
	if not planned and recipes == 0 and not openPath() then return end
	local f = C.Build()
	if not f:IsShown() then
		C.view, C.offset = planned and "plan" or (recipes > 0 and "recipes" or "level"), 0
		ns.Windows.Place("craft")
		f:Show()
	end
	refresh()
end
C.Show = show

ns.On("TRADE_SKILL_SHOW", function()
	C.picked, C.open = false, true
	ns.Debounce("craftpanel", 0.6, show)
end)
ns.On("TRADE_SKILL_LIST_UPDATE", function()
	ns.Debounce("craftrefresh", 0.4, function()
		if C.frame and C.frame:IsShown() then refresh() elseif C.open then show() end
	end)
end)
ns.On("BAG_UPDATE_DELAYED", function() refresh() end)
ns.On("TRADE_SKILL_ITEM_CRAFTED_RESULT", function() C.OnCrafted() refresh() end)
-- Only the batch's own spell ends it: a failed cast of anything else (a
-- mount, a buff) leaves the count alone.
local function castEnded(_, unit, _, spellID)
	if unit == "player" and C.pending and (spellID == nil or spellID == C.pending.spell) then
		C.pending = nil
		refresh()
	end
end
ns.On("UNIT_SPELLCAST_SUCCEEDED", function(_, unit, _, spellID)
	if unit == "player" then C.Produced(spellID) end
end)
ns.On("UNIT_SPELLCAST_INTERRUPTED", castEnded)
ns.On("UNIT_SPELLCAST_FAILED", castEnded)
ns.On("TRADE_SKILL_CLOSE", function() C.pending, C.open = nil, false if C.frame then C.frame:Hide() end end)
