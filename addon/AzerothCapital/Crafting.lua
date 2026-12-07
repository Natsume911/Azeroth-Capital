-- Azeroth Capital — craft queue beside the profession window: the crafts of
-- the app's production plan for the open profession, how many the bags
-- allow, and one "Craft" button. Each click starts one batch; nothing runs
-- on its own.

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
				out[#out + 1] = { spell = line.spell, name = ns.Plain(line.name or s.name), n = left, profit = tonumber(line.profit) or 0, craftable = C.Craftable(line.spell) or 0 }
			end
		end
	end
	table.sort(out, function(a, b) return a.profit > b.profit end)
	return out
end

C.selected = 1
C.status = ""
C.pending = nil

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

local function refresh()
	local f = C.frame
	if not f or not f:IsShown() then return end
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
		if e then
			row.left:SetText(string.format("%s ×%d", e.name, e.n))
			row.right:SetText(string.format("%s · %d %s", ns.Money(e.profit), e.craftable, ns.T("pronti", "ready")))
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
	f.status:SetText(#entries == 0 and ns.T("Nessun craft del piano per questa professione. Crea un piano nell'app ed esporta.", "No planned craft for this profession. Make a plan in the app and export.") or C.status)
end
C.Refresh = refresh

function C.Build()
	if C.frame then return C.frame end
	local parent = ProfessionsFrame or TradeSkillFrame or UIParent
	local f = CreateFrame("Frame", "AzerothCapitalCraftPanel", parent, "BasicFrameTemplateWithInset")
	f:SetSize(340, 300)
	-- Clear of the profession tabs the game draws along the window's right
	-- edge (and that must stay clickable).
	f:SetPoint("TOPLEFT", parent, "TOPRIGHT", 48, 0)
	f:Hide()
	local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	title:SetPoint("TOP", f, "TOP", 0, -6)
	title:SetText(ns.T("Azeroth Capital — da creare", "Azeroth Capital — to craft"))
	f.rows = {}
	for r = 1, ROWS do
		local row = CreateFrame("Button", nil, f)
		row:SetSize(312, 22)
		row:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -34 - (r - 1) * 24)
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
		row:SetScript("OnClick", function() C.selected, C.picked = r, true refresh() end)
		f.rows[r] = row
	end
	f.status = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.status:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 50)
	f.status:SetWidth(312)
	f.status:SetJustifyH("LEFT")
	f.craft = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.craft:SetSize(312, 28)
	f.craft:SetPoint("BOTTOM", f, "BOTTOM", 0, 14)
	f.craft:SetScript("OnClick", function() ns.Safe(C.CraftSelected) refresh() end)
	C.frame = f
	return f
end

local function show()
	if not (ns.db and ns.db.settings.craftPanel ~= false) then return end
	local d = ns.AppData()
	if not d or #(ns.Lists().crafts or {}) == 0 then return end
	C.Build():Show()
	refresh()
end

ns.On("TRADE_SKILL_SHOW", function()
	C.picked = false
	ns.Debounce("craftpanel", 0.6, show)
end)
ns.On("TRADE_SKILL_LIST_UPDATE", function() ns.Debounce("craftrefresh", 0.4, refresh) end)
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
ns.On("TRADE_SKILL_CLOSE", function() C.pending = nil if C.frame then C.frame:Hide() end end)
