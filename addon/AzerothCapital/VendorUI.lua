-- Azeroth Capital — the terminal's Under merchant price view («Vendor Flipping /
-- Arbitraggio NPC»): the listings under the merchant's price (Vendor.lua),
-- as a table sorted and filtered by any column, the totals over it, and
-- under it the line chosen, checked again at the auction house before the
-- Buy button (and Confirm for a commodity) is offered. Opened from the
-- terminal, /ac vendor, the auction house's button and the alerts.

local _, ns = ...
local T = ns.Terminal
local V = ns.Vendor
local U = {}
ns.VendorUI = U

local ROWS = 13
local ROW_H = 20
-- The columns: key, label, x, width, alignment.
U.COLUMNS = {
	{ key = "name", label = { "Oggetto", "Item" }, x = 8, w = 200, align = "LEFT" },
	{ key = "buy", label = { "Acquisto", "Buy" }, x = 212, w = 70, align = "RIGHT" },
	{ key = "vs", label = { "Mercante", "Merchant" }, x = 286, w = 64, align = "RIGHT" },
	{ key = "n", label = { "Q.tà", "Qty" }, x = 354, w = 40, align = "RIGHT" },
	{ key = "c", label = { "Investi", "Invest" }, x = 398, w = 74, align = "RIGHT" },
	{ key = "p", label = { "Profitto", "Profit" }, x = 476, w = 74, align = "RIGHT" },
	{ key = "roi", label = { "ROI", "ROI" }, x = 554, w = 52, align = "RIGHT" },
	{ key = "age", label = { "Età", "Age" }, x = 610, w = 48, align = "RIGHT" },
	{ key = "state", label = { "Prezzo", "Price" }, x = 662, w = 90, align = "LEFT" },
}

-- Each column's filter: its choices (the first: none), cycled by a right
-- click on its header.
U.FILTERS = {
	buy = { 0, 100, 1000, 10000 },        -- at most (copper a unit)
	vs = { 0, 100, 1000, 10000 },         -- at least
	n = { 0, 2, 10, 50 },                 -- at least
	c = { 0, -1, 10000, 100000 },         -- at most (-1: the gold to spend)
	p = { 0, 1000, 5000, 10000, 50000 },  -- at least
	roi = { 0, 1000, 2500, 5000, 10000 }, -- at least (basis points)
	age = { 0, 300 },                     -- at most (seconds)
	state = { 0, 1, 2 },                  -- 1 verified by the client, 2 checked now
	name = { 0, 1, 2 },                   -- 1 commodities, 2 items
}
U.filter = {}
U.sortKey, U.sortDesc = "p", true
U.offset = 0
U.query = ""

local function W() return T.W end

-- --------------------------------------------------------------- the rows

-- An opportunity as a row's values.
function U.Values(g, now)
	local age = g.checked and (now - g.checked) or (now - ((V.state and tonumber(V.state.at)) or now))
	return {
		name = V.Name(g.i), buy = g.low, vs = g.vs, n = g.n, c = g.c, p = g.p, roi = g.roi, age = age,
		state = (g.state == "checked" and 3) or (g.state == "live" and 2) or (g.state == "cache" and 1) or 0,
		kind = g.kind,
	}
end

local function passes(v, budget)
	local f = U.filter
	if (f.buy or 0) > 0 and v.buy > f.buy then return false end
	if (f.vs or 0) > 0 and v.vs < f.vs then return false end
	if (f.n or 0) > 0 and v.n < f.n then return false end
	if (f.c or 0) == -1 and v.c > budget then return false end
	if (f.c or 0) > 0 and v.c > f.c then return false end
	if (f.p or 0) > 0 and v.p < f.p then return false end
	if (f.roi or 0) > 0 and v.roi < f.roi then return false end
	if (f.age or 0) > 0 and v.age > f.age then return false end
	if (f.state or 0) == 1 and v.state < 2 then return false end
	if (f.state or 0) == 2 and v.state < 3 then return false end
	if (f.name or 0) == 1 and v.kind ~= "commodity" then return false end
	if (f.name or 0) == 2 and v.kind ~= "item" then return false end
	if U.query ~= "" and not v.name:lower():find(U.query, 1, true) then return false end
	return true
end

-- The table's rows: filtered, sorted, each { g, v }.
function U.Rows()
	local groups = V.Groups()
	local now = ns.Now()
	local budget = V.Budget()
	local out = {}
	for _, g in ipairs(groups) do
		local v = U.Values(g, now)
		if passes(v, budget) then out[#out + 1] = { g = g, v = v } end
	end
	local key, desc = U.sortKey, U.sortDesc
	table.sort(out, function(a, b)
		local x, y = a.v[key], b.v[key]
		if x ~= y then
			if desc then return x > y end
			return x < y
		end
		if a.g.p ~= b.g.p then return a.g.p > b.g.p end
		if a.g.i ~= b.g.i then return a.g.i < b.g.i end
		return a.g.k < b.g.k
	end)
	return out
end

function U.Sort(key)
	if U.sortKey == key then U.sortDesc = not U.sortDesc else U.sortKey, U.sortDesc = key, key ~= "name" and key ~= "buy" and key ~= "age" end
	U.offset = 0
	U.Refresh()
end

function U.CycleFilter(key)
	local list = U.FILTERS[key]
	if not list then return end
	local now = U.filter[key] or 0
	local nextOne = list[1]
	for i, v in ipairs(list) do
		if v == now then nextOne = list[i % #list + 1] end
	end
	U.filter[key] = nextOne ~= 0 and nextOne or nil
	U.offset = 0
	U.Refresh()
end

-- What a header says of its filter: "Profit min 50s", "Buy max 12s"
-- (words the game's fonts draw: they have no ≤ or ≥).
function U.FilterText(key)
	local f = U.filter[key]
	if not f then return nil end
	local c = ns.Coins
	if key == "buy" then return "max " .. c(f) end
	if key == "vs" then return "min " .. c(f) end
	if key == "n" then return "min " .. f end
	if key == "c" then return f == -1 and ns.T("entro il tuo oro", "within your gold") or ("max " .. c(f)) end
	if key == "p" then return "min " .. c(f) end
	if key == "roi" then return "min " .. math.floor(f / 100) .. "%" end
	if key == "age" then return "max 5 min" end
	if key == "state" then return f == 1 and ns.T("verificati", "verified") or ns.T("controllati", "checked") end
	if key == "name" then return f == 1 and ns.T("commodity", "commodities") or ns.T("oggetti", "items") end
	return nil
end

local function ageText(secs)
	if not secs or secs < 0 then return "—" end
	if secs < 60 then return ns.T("ora", "now") end
	if secs < 3600 then return math.floor(secs / 60) .. " min" end
	if secs < 86400 then return math.floor(secs / 3600) .. " h" end
	return math.floor(secs / 86400) .. ns.T(" g", " d")
end
U.AgeText = ageText

local function roiText(bp)
	return string.format("%d%%", math.floor(bp / 100))
end

-- The units of an opportunity the capital plan buys (nil: none).
function U.PlanUnits(g)
	local st = V.state
	local plan = st and st.plan
	if not plan then return nil end
	for gi, gg in ipairs(st.groups or {}) do
		if gg == g then
			local pk = plan.picks[gi]
			return pk and pk.n or nil
		end
	end
	return nil
end

-- The lines over the table: how many, the capital, the profit, the best,
-- what the gold buys.
function U.Summary()
	local groups, here = V.Groups()
	local st = V.state
	if not st then
		return ns.T("Nessuna scansione ancora: apri la casa d'aste, la leggo da sola (o premi Scansiona).", "No scan yet: open the auction house, I read it by myself (or press Scan)."), ""
	end
	local d = V.diag
	if #groups == 0 then
		local covered = d.items > 0 and math.floor((d.priced + d.unsellable) * 1000 / d.items + 0.5) / 10 or 0
		local first = st.partial and string.format(ns.T("Leggo i prezzi dei mercanti: %d richieste in corso…", "Reading the merchants' prices: %d requests pending…"), V.Pending())
			or ((st.missing or 0) > 0 or st.incomplete) and string.format(ns.T("Nessuna inserzione sotto il prezzo del mercante tra gli oggetti con un prezzo; %d senza prezzo non controllati.", "No listing under the merchant's price among the items with a price; %d without a price not checked."), st.missing or 0)
			or ns.T("Nessuna inserzione sotto il prezzo del mercante in questa scansione.", "No listing under the merchant's price in this scan.")
		return first, d.items > 0 and string.format(ns.T("%d oggetti controllati · copertura dei prezzi %.1f%% · %s", "%d items checked · price coverage %.1f%% · %s"), d.items, covered, ageText(V.Age())) or ""
	end
	local capital, profit, best = 0, 0, groups[1]
	for _, g in ipairs(groups) do capital, profit = capital + g.c, profit + g.p end
	local first = string.format(#groups == 1 and ns.T("%d opportunità · investi %s · guadagni %s", "%d opportunity · invest %s · earn %s")
		or ns.T("%d opportunità · investi %s · guadagni %s", "%d opportunities · invest %s · earn %s"), #groups, ns.Coins(capital), ns.Coins(profit))
	if st.partial then first = first .. ns.T(" (prezzi ancora in arrivo)", " (prices still coming)") end
	local plan = st.plan
	local planText = ""
	if plan then
		if plan.all then
			planText = ns.T("il tuo oro le paga tutte", "your gold pays for all of them")
		else
			planText = string.format(ns.T("col tuo oro: +%s su %s (%s)", "with your gold: +%s on %s (%s)"), ns.Coins(plan.p), ns.Coins(plan.c),
				plan.optimal and ns.T("il massimo", "the most") or ns.T("il migliore trovato", "the best found"))
		end
		if V.ReservePct() > 0 then planText = planText .. string.format(ns.T(", riserva %d%%", ", reserve %d%%"), V.ReservePct()) end
	end
	local second = string.format(ns.T("Migliore: %s +%s · %s", "Best: %s +%s · %s"), V.Name(best.i), ns.Coins(best.p), planText):gsub(" · $", "")
	-- Never said to be all there is when some prices were missing.
	if (st.missing or 0) > 0 then
		second = second .. (st.missing == 1 and ns.T(" · incompleta: 1 oggetto senza prezzo", " · incomplete: 1 item without a price")
			or string.format(ns.T(" · incompleta: %d oggetti senza prezzo", " · incomplete: %d items without a price"), st.missing))
	elseif st.incomplete then
		second = second .. ns.T(" · scansione incompleta", " · scan incomplete")
	end
	if not here then
		second = string.format(ns.T("Della casa %s, %s fa: scansiona questa per comprare.", "Of the %s house, %s ago: scan this one to buy."), ns.Scan.HouseLabel(st.market) or tostring(st.market), ageText(V.Age()))
	end
	return first, second
end

-- --------------------------------------------------------------- building

local function headerButton(p, col)
	local w = W()
	local b = CreateFrame("Button", nil, p)
	b:SetSize(col.w, 18)
	b:SetPoint("TOPLEFT", p, "TOPLEFT", col.x, -66)
	if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
	b.label = w.text(b, "GameFontNormalSmall", col.w, col.align)
	b.label:SetPoint(col.align, b, col.align, 0, 0)
	b:SetScript("OnClick", function(_, button)
		if button == "RightButton" then ns.Safe(U.CycleFilter, col.key) else ns.Safe(U.Sort, col.key) end
	end)
	b:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(ns.T(col.label[1], col.label[2]), w.GOLD[1], w.GOLD[2], w.GOLD[3])
		GameTooltip:AddLine(ns.T("Clic: ordina · Clic destro: filtro successivo", "Click: sort · Right click: next filter"), 1, 1, 1, true)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	b.col = col
	return b
end

local function rowButton(p, r)
	local w = W()
	local b = CreateFrame("Button", nil, p)
	b:SetSize(744, ROW_H - 1)
	b:SetPoint("TOPLEFT", p, "TOPLEFT", 8, -86 - (r - 1) * ROW_H)
	if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
	local hl = b:CreateTexture(nil, "HIGHLIGHT")
	hl:SetAllPoints(b)
	ns.Theme.Tint(hl, "hover")
	b.sel = b:CreateTexture(nil, "BACKGROUND")
	b.sel:SetAllPoints(b)
	ns.Theme.Tint(b.sel, "accent", 0.14)
	b.sel:Hide()
	b.icon = ns.Theme.Icon(b:CreateTexture(nil, "ARTWORK"))
	b.icon:SetSize(16, 16)
	b.icon:SetPoint("LEFT", b, "LEFT", 0, 0)
	b.cells = {}
	for _, col in ipairs(U.COLUMNS) do
		local x, width = col.x - 8, col.w
		if col.key == "name" then x, width = 20, col.w - 20 end
		local fs = w.text(b, "GameFontHighlightSmall", width, col.align)
		fs:SetPoint("LEFT", b, "LEFT", x, 0)
		b.cells[col.key] = fs
	end
	b:SetScript("OnClick", function(self, button)
		if not self.g then return end
		if ns.Items and ns.Items.Click(self.g.i, V.Name(self.g.i), button) then return end
		ns.Safe(U.Select, self.g.i)
	end)
	b:SetScript("OnEnter", function(self) if self.g then ns.Safe(U.Tip, self, self.g) end end)
	b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	return b
end

-- A row's tooltip: the price levels, the plan's share, what the merchant
-- price is, what a click does.
function U.Tip(owner, g)
	if not GameTooltip then return end
	local w = W()
	GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
	GameTooltip:AddLine(V.Name(g.i), w.GOLD[1], w.GOLD[2], w.GOLD[3])
	GameTooltip:AddLine(string.format(ns.T("Il mercante paga %s l'uno. %s", "A merchant pays %s each. %s"), ns.Coins(g.vs),
		g.kind == "commodity" and ns.T("Si compra a unità, dalla più economica.", "Bought by the unit, the cheapest first.")
			or ns.T("Ogni asta si compra intera.", "Each auction is bought whole.")), 1, 1, 1, true)
	for j, lot in ipairs(g.lots) do
		if j > 8 then
			GameTooltip:AddLine(string.format(ns.T("…e altri %d livelli", "…and %d more levels"), #g.lots - 8), 0.6, 0.6, 0.6)
			break
		end
		GameTooltip:AddDoubleLine(string.format("%d × %s", lot.n, ns.Coins(lot.u)), ns.Coined("+" .. ns.Coins(lot.p)), 0.9, 0.9, 0.9, 0.25, 0.75, 0.5)
	end
	local planned = U.PlanUnits(g)
	if planned then GameTooltip:AddLine(string.format(ns.T("Il piano col tuo oro ne compra %d.", "The plan with your gold buys %d."), planned), 0.85, 0.72, 0.4, true) end
	local stateLine = g.state == "checked" and ns.T("Controllato ora alla casa d'aste.", "Checked just now at the auction house.")
		or g.state == "live" and ns.T("Prezzo del mercante letto dal client in questa sessione.", "Merchant price read from the client this session.")
		or ns.T("Prezzo del mercante letto dal client con questa versione del gioco: si ricontrolla prima di comprare.", "Merchant price read from the client under this game version: checked again before buying.")
	GameTooltip:AddLine(stateLine, 0.6, 0.6, 0.6, true)
	GameTooltip:AddLine(ns.T("Profitto teorico finché non vendi al mercante.", "Theoretical profit until you sell to a merchant."), 0.6, 0.6, 0.6, true)
	GameTooltip:AddLine(ns.Items and ns.Items.AuctionOpen() and ns.T("Clic: controlla e compra · Clic destro: apri all'asta", "Click: check and buy · Right click: open at the auction house")
		or ns.T("Clic: seleziona · Alla casa d'aste: controlla e compra", "Click: select · At the auction house: check and buy"), 0.6, 0.6, 0.6, true)
	GameTooltip:Show()
end

local function smallButton(p, width, x, y, onClick)
	local b = CreateFrame("Button", nil, p, "UIPanelButtonTemplate")
	ns.Theme.Button(b)
	b:SetSize(width, 20)
	b:SetPoint("TOPLEFT", p, "TOPLEFT", x, y)
	if b.RegisterForClicks then b:RegisterForClicks("LeftButtonUp", "RightButtonUp") end
	b:SetScript("OnClick", function(_, button) ns.Safe(onClick, button) end)
	return b
end

function U.Build(p)
	local w = W()
	U.pane = p
	p.title = w.text(p, "GameFontNormal", 740)
	p.title:SetPoint("TOPLEFT", p, "TOPLEFT", 8, -6)
	ns.Theme.Ink(p.title, "accent")
	p.sub = w.text(p, "GameFontHighlightSmall", 740)
	p.sub:SetPoint("TOPLEFT", p, "TOPLEFT", 8, -22)
	-- The controls: scan, reserve, bags, alerts, the name search.
	p.scan = smallButton(p, 150, 8, -40, function() if ns.Scan then ns.Scan.Start() end U.Refresh() end)
	p.reserve = smallButton(p, 116, 162, -40, function() V.CycleReserve() U.Refresh() end)
	p.bags = smallButton(p, 116, 282, -40, function() V.ToggleBags() U.Refresh() end)
	-- Click: off, then each profit threshold in turn; right click: the ROI.
	p.alerts = smallButton(p, 200, 402, -40, function(button)
		if button == "RightButton" then
			V.CycleAlertRoi()
		elseif not V.AlertsOn() then
			V.ToggleAlerts()
			ns.db.settings.flipAlertProfit = V.ALERT_PROFITS[1]
		elseif V.AlertProfit() == V.ALERT_PROFITS[#V.ALERT_PROFITS] then
			V.ToggleAlerts()
		else
			V.CycleAlertProfit()
		end
		U.Refresh()
	end)
	p.alerts:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(ns.T("Avvisi delle nuove opportunità", "Alerts of new opportunities"), 0.85, 0.72, 0.4)
		GameTooltip:AddLine(ns.T("Clic: profitto minimo (o spenti) · Clic destro: ROI minimo. Il suono si accende in Opzioni › Avanzate.", "Click: least profit (or off) · Right click: least ROI. The sound is in Options › Advanced."), 1, 1, 1, true)
		GameTooltip:Show()
	end)
	p.alerts:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	p.bags:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_TOP")
		GameTooltip:AddLine(ns.T("Limita il piano alle borse libere", "Fit the plan in the free bag slots"), 0.85, 0.72, 0.4)
		GameTooltip:AddLine(ns.T("Gli acquisti all'asta arrivano per posta: le borse contano solo per il giro dal mercante.", "Auction purchases arrive by mail: the bags only matter for the trip to the merchant."), 1, 1, 1, true)
		GameTooltip:Show()
	end)
	p.bags:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	if CreateFrame then
		local box = CreateFrame("EditBox", nil, p, "InputBoxTemplate")
		box:SetSize(132, 20)
		box:SetPoint("TOPLEFT", p, "TOPLEFT", 618, -40)
		if box.SetAutoFocus then box:SetAutoFocus(false) end
		p.hint = ns.Theme.Search(box, ns.T("Cerca", "Search"), 100)
		box:SetScript("OnTextChanged", function(self)
			U.query = tostring(self:GetText() or ""):lower()
			U.offset = 0
			ns.Safe(U.Refresh)
		end)
		box:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
		p.search = box
	end
	p.heads = {}
	for _, col in ipairs(U.COLUMNS) do p.heads[col.key] = headerButton(p, col) end
	w.hairline(p, 8, -84, 744)
	p.rows = {}
	for r = 1, ROWS do p.rows[r] = rowButton(p, r) end
	p.empty = w.text(p, "GameFontDisableSmall", 740)
	p.empty:SetPoint("TOPLEFT", p, "TOPLEFT", 8, -92)
	-- The chosen line: what the check found, and the buttons.
	w.hairline(p, 8, -350, 744)
	p.status = w.text(p, "GameFontHighlightSmall", 420)
	if p.status.SetWordWrap then p.status:SetWordWrap(true) end
	p.status:SetPoint("TOPLEFT", p, "TOPLEFT", 8, -356)
	p.check = smallButton(p, 90, 436, -356, function()
		if V.pending and V.pending.awaiting then V.Decline() U.Refresh() elseif V.selected then V.Verify(V.selected) end
	end)
	p.buy = smallButton(p, 140, 530, -356, function() V.Buy() U.Refresh() end)
	p.confirm = smallButton(p, 80, 674, -356, function() V.Confirm() U.Refresh() end)
	if p.EnableMouseWheel then p:EnableMouseWheel(true) end
	p:SetScript("OnMouseWheel", function(_, delta) ns.Safe(U.Scroll, delta) end)
end

function U.Scroll(delta)
	local n = #U.Rows()
	U.offset = math.max(0, math.min(math.max(0, n - ROWS), U.offset - (delta or 0) * 3))
	U.Refresh()
end

function U.Select(itemID)
	-- Another line chosen while a final price waits: that one is not wanted.
	if V.pending and V.pending.awaiting and V.pending.i ~= itemID then V.Decline() end
	V.selected = itemID
	if ns.Items and ns.Items.AuctionOpen() then V.Verify(itemID) end
	U.Refresh()
end

-- The Buy button's label: what a click buys now.
function U.BuyLabel()
	local b = V.NextBuy()
	if not b then return ns.T("Compra", "Buy"), false end
	return string.format(ns.T("Compra %d (+%s)", "Buy %d (+%s)"), b.qty, ns.Coins(b.profit)), true
end

function U.Fill(p)
	local w = W()
	local first, second = U.Summary()
	p.title:SetText(first)
	p.sub:SetText(second)
	-- Controls.
	local S = ns.Scan
	local wait = S and S.Wait and S.Wait() or 0
	if S and S.running then
		p.scan:SetText(ns.T("Scansione…", "Scanning…")) p.scan:Disable()
	elseif not (S and S.atAuctionHouse) then
		p.scan:SetText(ns.T("Scansiona (all'asta)", "Scan (at the AH)")) p.scan:Disable()
	elseif wait > 0 then
		p.scan:SetText(string.format(ns.T("Scansiona tra %d min", "Scan in %d min"), math.ceil(wait / 60))) p.scan:Disable()
	else
		p.scan:SetText(ns.T("Scansiona ora", "Scan now")) p.scan:Enable()
	end
	p.reserve:SetText(string.format(ns.T("Riserva %d%%", "Reserve %d%%"), V.ReservePct()))
	p.bags:SetText(V.BagsOn() and ns.T("Borse: sì", "Bags: yes") or ns.T("Borse: no", "Bags: no"))
	p.alerts:SetText(V.AlertsOn() and string.format(ns.T("Avvisi da %s, ROI %d%%", "Alerts from %s, ROI %d%%"), ns.Coins(V.AlertProfit()), math.floor(V.AlertRoi() / 100))
		or ns.T("Avvisi spenti", "Alerts off"))
	-- Headers: the sort and the filters.
	for key, h in pairs(p.heads) do
		local col = h.col
		local label = ns.T(col.label[1], col.label[2])
		-- The sort's direction in letters the game's fonts have: "v" the
		-- biggest first, "^" the smallest first.
		if U.sortKey == key then label = label .. (U.sortDesc and " v" or " ^") end
		local f = U.FilterText(key)
		if f then label = label .. " |cff66db80" .. f .. "|r" end
		h.label:SetText(label)
		h.label:SetTextColor(w.GOLD[1], w.GOLD[2], w.GOLD[3])
	end
	-- Rows.
	local rows = U.Rows()
	U.offset = math.max(0, math.min(U.offset, math.max(0, #rows - ROWS)))
	for r, b in ipairs(p.rows) do
		local row = rows[r + U.offset]
		if row then
			local g, v = row.g, row.v
			b.g = g
			local planned = U.PlanUnits(g)
			local mark = planned and (planned < g.n and string.format("|cffd9b866● %d/%d|r ", planned, g.n) or "|cffd9b866●|r ") or ""
			b.cells.name:SetText(mark .. v.name .. (g.k ~= "" and " |cffb3a998*|r" or ""))
			b.cells.buy:SetText(ns.Coined(ns.Coins(v.buy)))
			b.cells.vs:SetText(ns.Coined(ns.Coins(v.vs)))
			b.cells.n:SetText(tostring(v.n))
			b.cells.c:SetText(ns.Coined(ns.Coins(v.c)))
			b.cells.p:SetText(w.GREEN .. ns.Coined("+" .. ns.Coins(v.p)) .. "|r")
			b.cells.roi:SetText(roiText(v.roi))
			b.cells.age:SetText(ageText(v.age))
			b.cells.state:SetText((v.state >= 2 and w.GREEN or w.GREY) .. V.StateText(g.state) .. "|r")
			local icon = w.iconOf(g.i)
			if icon then b.icon:SetTexture(icon) b.icon:Show() else b.icon:Hide() end
			if V.selected == g.i then b.sel:Show() else b.sel:Hide() end
			b:Show()
		else
			b.g = nil
			b:Hide()
		end
	end
	local groups = V.Groups()
	if #rows == 0 and #groups > 0 then
		p.empty:SetText(ns.T("Nessuna riga con questi filtri: clic destro sulle intestazioni per cambiarli.", "No row with these filters: right-click the headers to change them."))
		p.empty:Show()
	else
		p.empty:Hide()
	end
	-- The chosen line.
	local atAH = ns.Items and ns.Items.AuctionOpen()
	local status = V.status
	if not status then
		status = atAH and ns.T("Clic su una riga: la controllo alla casa d'aste, poi Compra.", "Click a row: I check it at the auction house, then Buy.")
			or ns.T("Alla casa d'aste: clic su una riga per controllarla e comprarla. Ogni acquisto è un tuo clic.", "At the auction house: click a row to check and buy it. Every purchase is your click.")
	end
	p.status:SetText(status)
	local awaiting = V.pending and V.pending.awaiting
	if atAH and (awaiting or (V.selected and not V.pending)) then p.check:Enable() else p.check:Disable() end
	p.check:SetText(awaiting and ns.T("Annulla", "Cancel") or ns.T("Controlla", "Check"))
	local label, can = U.BuyLabel()
	p.buy:SetText(label)
	if atAH and can and not V.pending then p.buy:Enable() else p.buy:Disable() end
	p.confirm:SetText(ns.T("Conferma", "Confirm"))
	if V.pending and V.pending.awaiting then p.confirm:Enable() else p.confirm:Disable() end
end

function U.Refresh()
	if T and T.frame and T.frame:IsShown() and T.tab == "vendor" then T.Refresh() end
end

-- Whether a scan ever found a listing under a merchant's price: the
-- scan of this session, else the record (db.flips) of those found before.
function U.Found()
	local groups = V.state and V.state.groups
	if type(groups) == "table" and #groups > 0 then return true end
	local v = ns.db and ns.db.flips
	if type(v) ~= "table" then return false end
	if type(v.open) == "table" and next(v.open) ~= nil then return true end
	for _, e in ipairs(type(v.log) == "table" and v.log or {}) do
		if type(e) == "table" and e.e == "d" then return true end
	end
	return false
end

-- The tab, after Sell (before Services); its button once a scan found
-- something (/ac vendor opens it anyway).
if T and T.TABS then
	-- A view of the Trade tab (Terminal.lua T.GROUPS), beside Sell; `tall`:
	-- down to the second line of what the chosen row's check says.
	table.insert(T.TABS, 6, { id = "vendor", label = { "Sotto il prezzo del mercante", "Under merchant price" }, build = U.Build, fill = U.Fill, tall = 384 })
	if T.SHOWN then T.SHOWN.vendor = U.Found end
end
V.OnChange(function() ns.Debounce("vendorui", 0.2, U.Refresh) end)
-- A scan's first find brings the tab's button.
V.OnChange(function() if T and T.LayoutTabs then ns.Safe(T.LayoutTabs) end end)

-- -------------------------------------------------- the auction house's link
-- A small button on the game's auction window: the opportunities found
-- there, a click opens the tab.

function U.AuctionButton()
	if U.ahButton or type(AuctionHouseFrame) ~= "table" or not CreateFrame then return U.ahButton end
	local b = CreateFrame("Button", "AzerothCapitalVendorButton", AuctionHouseFrame, "UIPanelButtonTemplate")
	b:SetSize(220, 22)
	-- Over the window's top edge, above the shopping strip (NativeAuction.lua),
	-- so it covers none of the game's own controls.
	b:SetPoint("BOTTOMRIGHT", AuctionHouseFrame, "TOPRIGHT", -6, 30)
	b:SetScript("OnClick", function() ns.Safe(V.Open, nil) end)
	b:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		GameTooltip:AddLine(ns.T("Sotto il prezzo del mercante", "Under merchant price"), 0.85, 0.72, 0.4)
		GameTooltip:AddLine(ns.T("Inserzioni che costano meno di quanto paga un mercante. Clic: apri la lista.", "Listings that cost less than a merchant pays. Click: open the list."), 1, 1, 1, true)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	U.ahButton = b
	U.PaintAuctionButton()
	return b
end

function U.PaintAuctionButton()
	local b = U.ahButton
	if not b then return end
	local n, profit = V.FreshCount()
	if n > 0 then
		b:SetText(string.format(ns.T("Sotto il mercante: %d", "Under merchant: %d"), n) .. " |cff66db80+" .. ns.Coins(profit) .. "|r")
	else
		b:SetText(string.format(ns.T("Sotto il mercante: %d", "Under merchant: %d"), 0))
	end
end

V.OnChange(function() ns.Safe(U.PaintAuctionButton) end)
ns.On("AUCTION_HOUSE_SHOW", function() ns.Safe(U.AuctionButton) ns.Safe(U.PaintAuctionButton) end)
