-- Azeroth Capital — beside the profession window, two lists and one "Craft"
-- button.
--
--   Plan     the crafts of the app's production plan for the open
--            profession and how many the bags allow; a click starts a batch.
--   Recipes  every recipe you know of this profession with its profit per
--            craft at today's prices (your scan's or the app's), worked out
--            in game: it needs no desktop app. A click crafts one.
--
-- Each click starts one cast; nothing runs on its own.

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
	for _, e in ipairs(C.Log()) do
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

local ROWS = 8

-- Reagents in the bags for one craft of `spell`, from the schematic the
-- addon recorded: how many crafts they allow.
function C.Craftable(spell)
	local s = ns.db and ns.db.schematics and ns.db.schematics[spell]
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

-- One craft of a recipe at today's prices: what the product nets after the
-- house's cut, what the reagents cost (a merchant's price for what
-- merchants sell, else today's value at the auction house), and the profit.
-- `missing` lists what has no price; the profit is then unknown.
function C.Value(spell)
	local s = ns.db and ns.db.schematics and ns.db.schematics[spell]
	local G = ns.Guard
	if not (s and s.out and type(s.r) == "table" and G) then return nil end
	local yield = ((tonumber(s.min) or 1) + (tonumber(s.max) or tonumber(s.min) or 1)) / 2
	local cut = G.Cut()
	local ask, _, sold, source = G.Ask(s.out)
	local v = { spell = spell, name = ns.Plain(s.name or ""), out = s.out, yield = yield, ask = ask, sold = sold, source = source, reagents = {}, missing = {} }
	if ask then v.net = math.floor(ask * (1 - cut)) * yield else v.missing[#v.missing + 1] = itemName(s.out) end
	local cost, resale = 0, 0
	for _, r in ipairs(s.r) do
		local id, qty = r[1], tonumber(r[2]) or 1
		local vendor = ns.VendorBuyPrice and ns.VendorBuyPrice(id)
		local rAsk, value = G.Ask(id)
		local unit = vendor or value
		v.reagents[#v.reagents + 1] = { i = id, n = qty, unit = unit, vendor = vendor ~= nil }
		if unit then cost = cost + unit * qty else v.missing[#v.missing + 1] = itemName(id) end
		-- What the reagents would bring sold as they are (those bought from
		-- a merchant bring nothing back).
		if not vendor and rAsk then resale = resale + math.floor(rAsk * (1 - cut)) * qty end
	end
	if #v.missing == 0 then
		v.cost = math.floor(cost + 0.5)
		v.profit = math.floor(v.net - cost + 0.5)
		v.margin = cost > 0 and v.profit / cost or nil
		-- Selling the reagents as they are would bring more than the product.
		v.sellReagents = resale > v.net
	end
	v.craftable = C.Craftable(spell) or 0
	return v
end

-- Every recipe of the open profession this character knows, the most
-- profitable first; those with no price last.
function C.Recipes()
	local prof = currentProfession()
	local c = ns.Char()
	local known = c and c.recipes or {}
	local out = {}
	for spell, s in pairs(ns.db and ns.db.schematics or {}) do
		if type(s) == "table" and known[spell] and (not prof or not s.prof or s.prof == prof) then
			local v = C.Value(spell)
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
	return ns.T("Nessun prezzo: apri la casa d'aste (la scansione parte da sola) o usa l'app.", "No prices: open the auction house (the scan starts by itself) or use the app.")
end

C.view = "plan"    -- "plan" or "recipes"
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

local function refreshRecipes(f)
	local recipes = C.Recipes()
	C.shown = recipes
	C.offset = math.max(0, math.min(C.offset, math.max(0, #recipes - ROWS)))
	local picked
	for r = 1, ROWS do
		local row, v = f.rows[r], recipes[C.offset + r]
		row.value = v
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
		row.value = nil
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
	f.status:SetText(#entries == 0 and ns.T("Nessun craft del piano per questa professione: guarda Ricette, o crea un piano nell'app.", "No planned craft for this profession: see Recipes, or make a plan in the app.") or C.status)
end
C.Refresh = refresh

function C.Build()
	if C.frame then return C.frame end
	local parent = ProfessionsFrame or TradeSkillFrame or UIParent
	local f = CreateFrame("Frame", "AzerothCapitalCraftPanel", parent, "BasicFrameTemplateWithInset")
	f:SetSize(340, 326)
	-- Clear of the profession tabs the game draws along the window's right
	-- edge (and that must stay clickable).
	f:SetPoint("TOPLEFT", parent, "TOPRIGHT", 48, 0)
	f:Hide()
	local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	title:SetPoint("TOP", f, "TOP", 0, -6)
	title:SetText("Azeroth Capital")
	f.tabs = {}
	for i, view in ipairs({ "plan", "recipes" }) do
		local tab = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
		tab:SetSize(154, 20)
		tab:SetPoint("TOPLEFT", f, "TOPLEFT", 14 + (i - 1) * 158, -30)
		tab:SetText(view == "plan" and ns.T("Piano", "Plan") or ns.T("Ricette e profitto", "Recipes and profit"))
		tab:SetScript("OnClick", function() C.SetView(view) end)
		f.tabs[view] = tab
	end
	-- The Recipes list scrolls with the mouse wheel.
	if f.EnableMouseWheel then f:EnableMouseWheel(true) end
	f:SetScript("OnMouseWheel", function(_, delta)
		if C.view ~= "recipes" then return end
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
			if C.view == "recipes" then
				local v = row.value
				if v then
					C.recipe, C.status = v.spell, ""
					-- The game's own window shows the recipe too.
					if C_TradeSkillUI and C_TradeSkillUI.OpenRecipe then pcall(C_TradeSkillUI.OpenRecipe, v.spell) end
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
			GameTooltip:AddLine(v.name, 0.85, 0.72, 0.4)
			for _, line in ipairs(C.Explain(v)) do GameTooltip:AddLine(line, 1, 1, 1, true) end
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
		if C.view == "recipes" then ns.Safe(C.CraftRecipe) else ns.Safe(C.CraftSelected) end
		refresh()
	end)
	C.frame = f
	return f
end

function C.SetView(view)
	C.view, C.status = view == "recipes" and "recipes" or "plan", ""
	refresh()
end

-- The panel opens with the profession window: on the plan when it has
-- crafts for this profession, else on the recipes and their profit.
local function show()
	if not (ns.db and ns.db.settings.craftPanel ~= false) then return end
	local planned = ns.AppData() and #C.Entries() > 0
	if not planned and #C.Recipes() == 0 then return end
	local f = C.Build()
	if not f:IsShown() then
		C.view, C.offset = planned and "plan" or "recipes", 0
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
ns.On("UNIT_SPELLCAST_INTERRUPTED", castEnded)
ns.On("UNIT_SPELLCAST_FAILED", castEnded)
ns.On("TRADE_SKILL_CLOSE", function() C.pending, C.open = nil, false if C.frame then C.frame:Hide() end end)
