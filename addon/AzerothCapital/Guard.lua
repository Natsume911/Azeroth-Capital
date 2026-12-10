-- Azeroth Capital — the seller's guard. The game's sell window fills in the
-- lowest price on sale by itself: one unit listed at half price is enough
-- to make the next seller post a whole stack at that price, and whoever
-- listed it buys the stack back. The guard reads the price you are about to
-- post against what is really on sale (the search the window just made, or
-- your last scan), the merchant's price and the house's cut, and says so
-- in the auction window before you post.
--
-- It only advises: the post button stays the game's own, and the guard
-- never posts, buys or cancels anything. It needs nothing from the desktop
-- app; with the app's data it also knows the sales per day and your floor.
-- /ac guard turns it off and on.

local _, ns = ...
local G = {}
ns.Guard = G

local LIVE = 180              -- seconds a book read from a search counts as current
local SCAN_MAX_AGE = 2 * 3600 -- the scan's price levels are used up to this age
local WALL_SHARE, WALL_MIN = 0.02, 2
local GAP_COMMODITY, GAP_ITEM = 0.10, 0.25
local LOW = 0.20              -- this far under today's value looks low
local HIGH = 0.25             -- this far over the cheapest is far from selling
local DEPOSIT_HEAVY = 0.20    -- a deposit over this share of the takings
local THIN = 20               -- fewer units than this on sale: a thin market
local RANK = { none = 0, ok = 1, warn = 2, bad = 3 }

G.live = {} -- [itemID] = { at, levels, total, commodity }

local function T(it, en) return ns.T(it, en) end
local function money(c) return ns.Money(c) end

-- A call into a window this addon does not own (the game's sell frame,
-- another addon's): nil when it fails or does not exist.
local function try(f, ...)
	if type(f) ~= "function" then return nil end
	local ok, a, b = pcall(f, ...)
	if ok then return a, b end
	return nil
end

-- ------------------------------------------------------------------ book

-- Other sellers' units by price, cheapest first, from normalised search
-- rows ({ unit, qty, own }).
function G.Levels(rows)
	local byPrice, total = {}, 0
	for _, r in ipairs(rows or {}) do
		if not r.own and type(r.unit) == "number" and r.unit > 0 and (tonumber(r.qty) or 0) > 0 then
			byPrice[r.unit] = (byPrice[r.unit] or 0) + r.qty
			total = total + r.qty
		end
	end
	local levels = {}
	for unit, qty in pairs(byPrice) do levels[#levels + 1] = { unit, qty } end
	table.sort(levels, function(a, b) return a[1] < b[1] end)
	return levels, total
end

-- Reads a book: `real` is the price at which a meaningful quantity is on
-- sale (2 % of the units, at least two; two hours of sales when known),
-- `first` the cheapest price that is not far below it, and the "head" the
-- few units far below it — the bait. `levels` may be only the cheapest
-- ones (a scan keeps five): `total` then counts every unit and `mv`, the
-- market value, stands in when the levels known do not reach the wall.
function G.Book(levels, total, opts)
	opts = opts or {}
	if type(levels) ~= "table" or #levels == 0 then return nil end
	local known = 0
	for _, l in ipairs(levels) do known = known + l[2] end
	total = math.max(tonumber(total) or 0, known)
	local wall = math.max(WALL_MIN, math.ceil(total * WALL_SHARE))
	if opts.sold and opts.sold > 0 then wall = math.max(wall, math.ceil(opts.sold / 12)) end
	wall = math.min(wall, math.max(WALL_MIN, math.ceil(total / 2)))
	local cum, real, realQty = 0, nil, nil
	for _, l in ipairs(levels) do
		cum = cum + l[2]
		if cum >= wall then real, realQty = l[1], l[2] break end
	end
	if not real and known < total then real = tonumber(opts.mv) end
	local gap = opts.commodity == false and GAP_ITEM or GAP_COMMODITY
	local book = { levels = levels, total = total, wall = wall, real = real, realQty = realQty, gap = gap, lowest = levels[1][1], headUnits = 0 }
	if real then
		for _, l in ipairs(levels) do
			if l[1] < real * (1 - gap) then
				book.headUnits = book.headUnits + l[2]
				book.headLow = book.headLow or l[1]
				book.headTop = l[1]
			else
				book.first = l[1]
				break
			end
		end
		book.first = book.first or real
	end
	return book
end

-- Units of other sellers cheaper than `price`.
function G.Ahead(book, price)
	local n = 0
	for _, l in ipairs(book.levels) do
		if l[1] < price then n = n + l[2] else break end
	end
	return n
end

-- ---------------------------------------------------------------- advice

-- What to say about posting `a.qty` units at `a.price` each.
--   a.book     the book read by G.Book (nil when there is none)
--   a.mv       today's market value, used when there is no book
--   a.vendor   what a merchant pays for one
--   a.cut      the house's cut on a sale (0.05, or 0.15 at Blackwater)
--   a.deposit  the deposit for the whole post, lost if it does not sell
--   a.hours    the auction's length
--   a.sold     units sold a day, when known
--   a.floor    the lowest price that still covers your cost
-- Returns { level = "bad" | "warn" | "ok" | "none", lines, suggest, net }.
function G.Assess(a)
	local price = tonumber(a.price)
	if not price or price <= 0 then return nil end
	local out = { level = "none", lines = {}, price = price }
	local function add(level, text)
		out.lines[#out.lines + 1] = { level = level, text = text }
		if RANK[level] > RANK[out.level] then out.level = level end
	end
	local cut = tonumber(a.cut) or 0.05
	local net = math.floor(price * (1 - cut))
	out.net = net
	local book = a.book
	local real = (book and book.real) or tonumber(a.mv)
	local first = (book and book.first) or real
	local gap = book and book.gap or LOW
	local floor, vendor = tonumber(a.floor), tonumber(a.vendor)

	-- The merchant pays as much, at once, with no deposit and no wait.
	if vendor and vendor > 0 and net <= vendor then
		add("bad", string.format(T("Al mercante rende di più: %s l'uno subito, contro %s netti qui.", "The merchant pays more: %s each at once, against %s net here."), money(vendor), money(net)))
	end

	local low = real ~= nil and price < real * (1 - gap)
	if low then
		local loss = math.floor((1 - price / real) * 100 + 0.5)
		if book and book.headUnits > 0 then
			if book.total < THIN then
				add("warn", string.format(T("Prezzo isolato: %d a %s, le altre da %s (poche unità in vendita).", "A price on its own: %d at %s, the rest from %s (few units on sale)."), book.headUnits, money(book.headLow), money(first)))
			elseif book.realQty then
				add("bad", string.format(T("Sembra un'esca: solo %d a %s, poi %d a %s. Copiare quel prezzo ti costa il %d%%.", "This looks like bait: only %d at %s, then %d at %s. Copying that price costs you %d%%."), book.headUnits, money(book.headLow), book.realQty, money(real), loss))
			else
				add("bad", string.format(T("Sembra un'esca: solo %d a %s, mentre il valore di oggi è %s. Copiare quel prezzo ti costa il %d%%.", "This looks like bait: only %d at %s, while today's value is %s. Copying that price costs you %d%%."), book.headUnits, money(book.headLow), money(real), loss))
			end
		else
			add("warn", string.format(T("Sembra basso: il %d%% sotto il prezzo di oggi (%s).", "This looks low: %d%% under today's price (%s)."), loss, money(real)))
		end
		local suggest = math.max(first - 1, floor or 0, vendor and math.ceil(vendor / (1 - cut)) + 1 or 0)
		if suggest > price then out.suggest = suggest end
	end

	if floor and price < floor then
		add("warn", string.format(T("Sotto il tuo minimo di %s: a meno vendi in perdita.", "Under your floor of %s: below it you sell at a loss."), money(floor)))
	end

	-- How long the cheaper units take to sell before yours.
	if book and not low then
		local ahead = G.Ahead(book, price)
		local hours = tonumber(a.hours) or 24
		if a.sold and a.sold > 0 and ahead > 0 then
			if ahead / a.sold * 24 > hours then
				add("warn", string.format(T("Davanti hai %d unità più economiche e se ne vendono circa %d al giorno: difficile che venda in %d ore.", "%d cheaper units are ahead of you and about %d sell a day: unlikely to sell in %d hours."), ahead, math.floor(a.sold + 0.5), hours))
			else
				add("ok", string.format(T("Davanti hai %d unità più economiche; se ne vendono circa %d al giorno.", "%d cheaper units are ahead of you; about %d sell a day."), ahead, math.floor(a.sold + 0.5)))
			end
		elseif first and price > first * (1 + HIGH) then
			add("warn", string.format(T("Il %d%% sopra il più economico (%s): davanti hai %d unità.", "%d%% over the cheapest (%s): %d units are ahead of you."), math.floor((price / first - 1) * 100 + 0.5), money(first), ahead))
		end
	end

	local deposit, qty = tonumber(a.deposit), tonumber(a.qty)
	if deposit and deposit > 0 and qty and qty > 0 and deposit >= DEPOSIT_HEAVY * net * qty then
		add("warn", string.format(T("Deposito alto: %s, persi se non vende (il %d%% dell'incasso).", "A heavy deposit: %s, lost if it does not sell (%d%% of the takings)."), money(deposit), math.floor(deposit / (net * qty) * 100 + 0.5)))
	end

	if out.level == "none" and real then
		add("ok", string.format(T("In linea con quello che è in vendita (da %s).", "In line with what is on sale (from %s)."), money(first)))
	elseif book and not real then
		add("none", string.format(T("Solo %d in vendita (da %s): troppo poche per fare da riferimento.", "Only %d on sale (from %s): too few to be a reference."), book.total, money(book.lowest)))
	end
	table.sort(out.lines, function(x, y)
		if RANK[x.level] ~= RANK[y.level] then return RANK[x.level] > RANK[y.level] end
		return false
	end)
	out.netLine = string.format(T("Netto se vende: %s l'uno (taglio %d%%)", "Net if it sells: %s each (%d%% cut)"), money(net), math.floor(cut * 100 + 0.5))
	if deposit and deposit > 0 then
		out.netLine = out.netLine .. string.format(T(" · deposito %s", " · deposit %s"), money(deposit))
	end
	return out
end

-- ------------------------------------------------------------------ data

-- The book of an item: the search the client just received, else the last
-- scan of this house. Second value: where it comes from.
function G.BookFor(itemID, sold, commodity)
	local live = G.live[itemID]
	if live and ns.Now() - live.at <= LIVE then
		return G.Book(live.levels, live.total, { commodity = live.commodity, sold = sold }), "live"
	end
	local s = ns.Scan and ns.Scan.Last()
	local p = s and s.items[itemID]
	if type(p) == "table" and s.market == ns.Scan.Market() and ns.Now() - (tonumber(s.at) or 0) <= SCAN_MAX_AGE then
		local levels, flat = {}, type(p[5]) == "table" and p[5] or {}
		for i = 1, #flat - 1, 2 do
			if tonumber(flat[i]) and tonumber(flat[i + 1]) then levels[#levels + 1] = { flat[i], flat[i + 1] } end
		end
		if #levels == 0 and tonumber(p[1]) then levels[1] = { p[1], 1 } end
		return G.Book(levels, p[2], { commodity = commodity, sold = sold, mv = p[4] }), "scan"
	end
	return nil, nil
end

function G.VendorPrice(itemID)
	local info = (C_Item and C_Item.GetItemInfo) or GetItemInfo
	if not info then return nil end
	local sell = select(11, info(itemID))
	return type(sell) == "number" and sell > 0 and sell or nil
end

function G.Cut()
	return ns.CurrentHouse and ns.CurrentHouse() == "neutral" and 0.15 or 0.05
end

-- The deposit of a 24-hour auction as a share of what a merchant pays for
-- the units listed: the rate the game asked the last time the player
-- posted for 24 hours at that kind of house (recorded then), else the
-- engine's schedule (60 % at a faction house, 300 % at Blackwater, the
-- latter not yet confirmed in game). The deposit comes back on a sale.
G.DEPOSIT_LONG = { faction = 0.60, neutral = 3.00 }
function G.DepositRate(neutral)
	local seen = ns.db and type(ns.db.depositRate) == "table" and ns.db.depositRate[neutral and "neutral" or "faction"]
	if type(seen) == "number" and seen > 0 and seen < 20 then return seen end
	return neutral and G.DEPOSIT_LONG.neutral or G.DEPOSIT_LONG.faction
end

-- The chance one 24-hour listing sells, from the sales a day and the
-- units already on sale (the engine's sell-through; an even chance when
-- the sales are unknown).
function G.SellThrough(sold, onSale)
	if type(sold) ~= "number" or sold < 0 then return 0.5 end
	return math.max(0.05, math.min(0.95, sold / math.max(1, (tonumber(onSale) or 0) + sold)))
end

-- Deposits expected to be lost before `qty` units sell: a listing that
-- expires keeps its deposit and the units are listed again, at most
-- RELISTS times (after that a player sells to a merchant or stops).
-- deposit × Σ (1 − p)^k for k = 1…RELISTS: the engine's rule.
G.RELISTS = 3
function G.ExpectedDepositLoss(vendor, qty, p, neutral)
	vendor, qty = tonumber(vendor), tonumber(qty) or 1
	if not vendor or vendor <= 0 or qty <= 0 then return 0 end
	p = math.max(0, math.min(1, tonumber(p) or 0.5))
	local deposit = vendor * qty * G.DepositRate(neutral)
	local lost, miss = 0, 1
	for _ = 1, G.RELISTS do
		miss = miss * (1 - p)
		lost = lost + miss
	end
	return math.floor(deposit * lost + 0.5)
end

local HOURS = { 2, 8, 24 }

-- Today's value of an item at the house the player stands at, and the
-- sales a day: from an older scan of this house, else from the app when
-- its prices are for this house. Prices of another house are no reference.
-- `ctx`: a table kept by a caller that asks for many items at once, so the
-- house is checked once for all of them.
local function valueHere(itemID, ctx)
	local min, market, sold = ns.GetPrice(itemID)
	local source = ns.PriceSource and ns.PriceSource(itemID)
	if source == "scan" then
		local s = ns.Scan.Last()
		if s and s.market == ns.Scan.Market() then return market or min, sold, "scan" end
		return nil, sold, nil
	end
	if source == "auctionator" then return market or min, sold, "auctionator" end
	if (market or min) and ns.Queue and ns.Queue.HouseMatches then
		local here = ctx and ctx.house
		if here == nil then
			here = ns.Queue.HouseMatches() and true or false
			if ctx then ctx.house = here end
		end
		if not here then return nil, sold, nil end
	end
	return market or min, sold, (market or min) and "app" or nil
end

-- What a new post of the item can ask today at this house: the first real
-- price of its book (bait skipped) when one is known, else the cheapest
-- listing unless it sits far under today's value. Then today's value (what
-- buying a batch costs), the sales a day and where the prices come from.
-- A sale price no higher than what the item usually sold for at this
-- house, times the ceiling: the only Elixir of Fire Power listed at 1g 11s,
-- when it sells for 72c, says what one seller asks, not what a craft
-- brings. The app's usual prices count only at the house they are for.
local function heldToUsual(itemID, ask, ctx)
	local usual, source = nil, nil
	if ask and ns.Usual then usual, source = ns.Usual(itemID) end
	if not usual then return ask end
	if source == "app" then
		local here = ctx and ctx.house
		if here == nil then
			here = not (ns.Queue and ns.Queue.HouseMatches) or ns.Queue.HouseMatches() and true or false
			if ctx then ctx.house = here end
		end
		-- At another house: the addon's own week of this one, if any.
		if not here then usual = ns.History and ns.History.Usual(itemID) end
		if not usual then return ask end
	end
	return G.CeilToUsual(ask, usual)
end
G.HeldToUsual = heldToUsual

-- A price held to USUAL_CEILING times the usual one: the engine's
-- `held_to_usual`, checked against the same cases (fixtures/parity.lua).
function G.CeilToUsual(ask, usual)
	return math.max(1, math.min(ask, math.floor(usual * ns.USUAL_CEILING + 0.5)))
end

function G.Ask(itemID, ctx)
	local value, sold, source = valueHere(itemID, ctx)
	local book, bookSource = G.BookFor(itemID, sold)
	-- A book searched just now says what buying costs better than any
	-- value worked out earlier.
	if book and book.first then return heldToUsual(itemID, book.first, ctx), (bookSource == "live" and book.real) or value or book.real, sold, bookSource end
	if not value then return nil, nil, sold, nil end
	local min = ns.GetPrice(itemID)
	if min and min >= value * (1 - GAP_COMMODITY) then return heldToUsual(itemID, math.min(min, value), ctx), value, sold, source end
	return heldToUsual(itemID, value, ctx), value, sold, source
end

-- The advice for posting `qty` of an item at `price` each, from everything
-- known now. `o`: link, commodity, deposit, duration (1, 2, 3).
function G.Evaluate(itemID, price, qty, o)
	o = o or {}
	local value, sold, valueSource = valueHere(itemID)
	local variant = o.link and ns.VariantFromLink and ns.VariantFromLink(o.link) ~= ""
	local book, source, floor
	if variant then
		-- "of the Bear" and "of the Eagle" share an item and little else.
		source = "variant"
	else
		book, source = G.BookFor(itemID, sold, o.commodity)
		if not book then source = valueSource end
		for _, l in ipairs((ns.Lists and ns.Lists().posts) or {}) do
			if l.i == itemID and tonumber(l.min) then floor = tonumber(l.min) end
		end
	end
	local a = G.Assess({
		price = price, qty = qty, book = book, mv = not variant and not book and value or nil,
		vendor = G.VendorPrice(itemID), cut = G.Cut(), deposit = o.deposit, hours = HOURS[tonumber(o.duration) or 3],
		sold = sold, floor = floor,
	})
	if a then a.source, a.item = source or "none", itemID end
	return a
end

function G.SourceText(source)
	if source == "live" then return T("confronto con l'asta in questo momento", "compared with the auction house right now") end
	if source == "scan" then return string.format(T("confronto con la tua %s", "compared with your %s"), ns.Scan.AgeText() or "scan") end
	if source == "app" then
		local age = ns.Session and ns.Session.DataAgeHours and ns.Session.DataAgeHours()
		if age and age >= 1 then return string.format(T("confronto con i prezzi dell'app di %d h fa", "compared with the app's prices of %d h ago"), math.floor(age)) end
		return T("confronto con i prezzi dell'app", "compared with the app's prices")
	end
	if source == "auctionator" then return T("confronto con i prezzi di Auctionator", "compared with Auctionator's prices") end
	if source == "variant" then return T("oggetto con variante: le altre varianti non fanno testo", "an item with a variant: other variants are no reference") end
	return T("nessun prezzo di confronto: cerca l'oggetto o fai /ac scan", "no price to compare with: search the item or /ac scan")
end

-- Every search result the client receives, whoever asked: the book of the
-- item being posted is usually the one the sell window just fetched.
function G.Remember(itemID, rows, commodity)
	if not itemID then return end
	local levels, total = G.Levels(rows)
	G.live[itemID] = { at = ns.Now(), levels = levels, total = total, commodity = commodity }
	G.stamp = (G.stamp or 0) + 1
end

-- ---------------------------------------------------------------- window

local COLOR = {
	bad = { 1, 0.36, 0.33 }, warn = { 1, 0.76, 0.3 }, ok = { 0.4, 0.86, 0.5 }, none = { 0.62, 0.62, 0.62 },
}
local HEX = { bad = "ffff5c54", warn = "ffffc24d", ok = "ffffffff", none = "ff9e9e9e" }

function G.Enabled()
	return ns.db ~= nil and ns.db.settings.guard ~= false
end

local function title(level)
	if level == "bad" then return T("Guardia · attenzione al prezzo", "Guard · mind the price") end
	if level == "warn" then return T("Guardia · controlla", "Guard · check this") end
	if level == "ok" then return T("Guardia · prezzo in linea", "Guard · the price is in line") end
	return T("Guardia del venditore", "Seller's guard")
end

local function place(box)
	local anchor = AuctionHouseFrame or UIParent
	local pos = ns.db and ns.db.settings.guardPos
	box:ClearAllPoints()
	if type(pos) == "table" and tonumber(pos[1]) and tonumber(pos[2]) then
		box:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", pos[1], pos[2])
	else
		box:SetPoint("BOTTOMRIGHT", anchor, "BOTTOMRIGHT", -30, 34)
	end
end

local function build(adapter)
	local box = CreateFrame("Frame", nil, adapter.frame, BackdropTemplateMixin and "BackdropTemplate" or nil)
	box.ignoreInLayout = true
	box:SetSize(372, 104)
	box:SetFrameStrata("HIGH")
	if box.SetBackdrop then
		box:SetBackdrop({ bgFile = "Interface\\Buttons\\WHITE8x8", edgeFile = "Interface\\Buttons\\WHITE8x8", edgeSize = 1 })
		box:SetBackdropColor(0.055, 0.047, 0.039, 0.97)
		box:SetBackdropBorderColor(0.85, 0.72, 0.4, 0.45)
	end
	place(box)
	-- Drag it anywhere: the place is kept, relative to the auction window.
	box:EnableMouse(true)
	box:SetMovable(true)
	if box.SetClampedToScreen then box:SetClampedToScreen(true) end
	box:RegisterForDrag("LeftButton")
	box:SetScript("OnDragStart", function(self) self:StartMoving() end)
	box:SetScript("OnDragStop", function(self)
		self:StopMovingOrSizing()
		local anchor = AuctionHouseFrame or UIParent
		local right, bottom = self:GetRight(), self:GetBottom()
		local aRight, aBottom = anchor.GetRight and anchor:GetRight(), anchor.GetBottom and anchor:GetBottom()
		if tonumber(right) and tonumber(bottom) and tonumber(aRight) and tonumber(aBottom) then
			ns.db.settings.guardPos = { right - aRight, bottom - aBottom }
		end
		place(self)
	end)

	box.bar = box:CreateTexture(nil, "ARTWORK")
	box.bar:SetPoint("TOPLEFT", box, "TOPLEFT", 1, -1)
	box.bar:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 1, 1)
	box.bar:SetWidth(3)
	box.title = box:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	box.title:SetPoint("TOPLEFT", box, "TOPLEFT", 12, -8)
	box.text = box:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	box.text:SetPoint("TOPLEFT", box.title, "BOTTOMLEFT", 0, -4)
	box.text:SetWidth(350)
	box.text:SetJustifyH("LEFT")
	box.text:SetJustifyV("TOP")
	if box.text.SetWordWrap then box.text:SetWordWrap(true) end
	if box.text.SetSpacing then box.text:SetSpacing(2) end
	box.source = box:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	box.source:SetPoint("BOTTOMLEFT", box, "BOTTOMLEFT", 12, 8)
	box.source:SetWidth(204)
	box.source:SetJustifyH("LEFT")
	if box.source.SetWordWrap then box.source:SetWordWrap(false) end
	-- Puts the advised price in the price field; posting stays your click
	-- on the game's own button.
	box.use = CreateFrame("Button", nil, box, "UIPanelButtonTemplate")
	box.use:SetSize(144, 20)
	box.use:SetPoint("BOTTOMRIGHT", box, "BOTTOMRIGHT", -8, 6)
	box.use:SetScript("OnClick", function()
		local a = adapter.advice
		if a and a.suggest then
			try(adapter.set, a.suggest)
			adapter.key = nil
			ns.Safe(G.Update, adapter)
		end
	end)
	box:Hide()
	return box
end

local function render(adapter, a)
	local box = adapter.box
	local c = COLOR[a.level] or COLOR.none
	box.bar:SetColorTexture(c[1], c[2], c[3], 1)
	box.title:SetText(title(a.level))
	box.title:SetTextColor(c[1], c[2], c[3])
	local lines = {}
	for i = 1, math.min(2, #a.lines) do
		lines[#lines + 1] = "|c" .. HEX[a.lines[i].level] .. a.lines[i].text .. "|r"
	end
	lines[#lines + 1] = "|cff9e9e9e" .. a.netLine .. "|r"
	box.text:SetText(table.concat(lines, "\n"))
	-- As tall as the advice: it grows upwards from its corner.
	local h = tonumber(box.text.GetStringHeight and box.text:GetStringHeight()) or 62
	box:SetHeight(math.max(84, 26 + h + 32))
	box.source:SetText(G.SourceText(a.source))
	if a.suggest then
		box.use:SetText(string.format(T("Usa %s", "Use %s"), money(a.suggest)))
		box.use:Show()
	else
		box.use:Hide()
	end
	box:Show()
end

-- Reads the window the adapter stands for and shows the advice; works
-- again only when something changed.
function G.Update(adapter)
	local box = adapter.box
	if not box then return end
	if not G.Enabled() then box:Hide() adapter.key = nil return end
	local itemID, location = try(adapter.item)
	local price = tonumber(try(adapter.price)) or 0
	if not itemID or price <= 0 then
		box:Hide()
		adapter.key, adapter.advice, adapter.shown = nil, nil, nil
		return
	end
	local qty = tonumber(try(adapter.qty)) or 1
	local duration = tonumber(try(adapter.duration))
	local deposit = tonumber(try(adapter.deposit))
	local key = table.concat({ itemID, price, qty, duration or 0, deposit or 0, G.stamp or 0, ns.Scan and ns.Scan.Last() and ns.Scan.Last().at or 0 }, ":")
	if key == adapter.key then return end
	adapter.key = key
	local link = location and C_Item and try(C_Item.GetItemLink, location) or nil
	-- What the game asks for a 24-hour post: the real deposit rate of this
	-- kind of house, kept for the figures worked out away from the window.
	local vendor = G.VendorPrice(itemID)
	if deposit and deposit > 0 and duration == 3 and vendor and qty > 0 and ns.db then
		if type(ns.db.depositRate) ~= "table" then ns.db.depositRate = {} end
		ns.db.depositRate[G.Cut() > 0.05 and "neutral" or "faction"] = math.floor(deposit / (vendor * qty) * 1000 + 0.5) / 1000
	end
	local a = G.Evaluate(itemID, price, qty, { link = link, commodity = adapter.commodity, deposit = deposit, duration = duration })
	adapter.advice, adapter.shown = a, a and itemID or nil
	if a then render(adapter, a) else box:Hide() end
end

-- The game's own sell frames (Blizzard_AuctionHouseUI): the item in the
-- slot, the price and quantity fields, the duration and the deposit.
local function gameAdapter(frame, commodity)
	if type(frame) ~= "table" or type(frame.PriceInput) ~= "table" or type(frame.GetItem) ~= "function" then return nil end
	return {
		name = commodity and "game:commodities" or "game:items", frame = frame, commodity = commodity,
		item = function()
			local loc = frame:GetItem()
			if not loc or (loc.IsValid and not loc:IsValid()) then return nil end
			return C_Item.GetItemID(loc), loc
		end,
		price = function() return frame.PriceInput:GetAmount() end,
		qty = function() return frame:GetQuantity() end,
		duration = function() return frame:GetDuration() end,
		deposit = function() return frame:GetDepositAmount() end,
		set = function(v) frame.PriceInput:SetAmount(v) end,
	}
end

-- Auctionator's selling tab: its sale item box holds the item and the
-- price and quantity fields.
local function auctionatorAdapter()
	local f = (type(AuctionatorSellingFrame) == "table" and AuctionatorSellingFrame.SaleItemFrame) or AuctionatorSaleItemFrame
	if type(f) ~= "table" or type(f.Price) ~= "table" then return nil end
	return {
		name = "auctionator", frame = f,
		item = function()
			local i = f.itemInfo
			if type(i) ~= "table" then return nil end
			local id = (type(i.itemKey) == "table" and i.itemKey.itemID) or (type(i.itemLink) == "string" and tonumber(i.itemLink:match("item:(%d+)")))
			return id, i.location
		end,
		price = function() return f.Price:GetAmount() end,
		qty = function() return type(f.Quantity) == "table" and f.Quantity:GetNumber() or 1 end,
		set = function(v) f.Price:SetAmount(v) end,
	}
end

G.adapters = {}

local function attach(adapter)
	if not adapter then return end
	for _, a in ipairs(G.adapters) do
		if a.frame == adapter.frame then return end
	end
	adapter.box = build(adapter)
	-- A child of the window, so it runs only while the window is shown.
	adapter.ticker = CreateFrame("Frame", nil, adapter.frame)
	local wait = 0
	adapter.ticker:SetScript("OnUpdate", function(_, elapsed)
		wait = wait + (tonumber(elapsed) or 0)
		if wait >= 0.2 then
			wait = 0
			ns.Safe(G.Update, adapter)
		end
	end)
	G.adapters[#G.adapters + 1] = adapter
end

-- Looks for the sell windows present (they exist once the auction house
-- has been opened) and stands beside each.
function G.Attach()
	local ah = AuctionHouseFrame
	if type(ah) == "table" then
		attach(gameAdapter(ah.CommoditiesSellFrame, true))
		attach(gameAdapter(ah.ItemSellFrame, false))
	end
	attach(auctionatorAdapter())
	return #G.adapters
end

-- For /ac selftest: which sell windows the guard stands beside.
function G.Status()
	local names = {}
	for _, a in ipairs(G.adapters) do names[#names + 1] = a.name end
	return table.concat(names, ", ")
end

-- /ac guard
function G.Toggle()
	local on = ns.db.settings.guard == false
	ns.db.settings.guard = on
	for _, a in ipairs(G.adapters) do
		a.key = nil
		ns.Safe(G.Update, a)
	end
	return on
end

-- Whether a guard box is showing this item right now.
local function showing(itemID)
	for _, a in ipairs(G.adapters) do
		if a.shown == itemID and a.box and a.box:IsShown() then return true end
	end
	return false
end

-- A post made from a window the guard does not stand beside (another
-- addon's): the same check right after, since before was not possible.
function G.OnPosted(location, duration, qty, price, commodity)
	if not G.Enabled() or not location or not tonumber(price) then return end
	local itemID = C_Item and try(C_Item.GetItemID, location)
	if not itemID or showing(itemID) then return end
	local a = G.Evaluate(itemID, price, qty or 1, { link = try(C_Item.GetItemLink, location), commodity = commodity, duration = duration })
	if a and a.level == "bad" and a.lines[1] then
		local name = (C_Item.GetItemNameByID and C_Item.GetItemNameByID(itemID)) or ("#" .. itemID)
		ns.Alert(ns.Plain(name) .. ": " .. a.lines[1].text)
	end
end

if hooksecurefunc and C_AuctionHouse then
	if type(C_AuctionHouse.PostCommodity) == "function" then
		hooksecurefunc(C_AuctionHouse, "PostCommodity", function(location, duration, qty, unit)
			ns.Safe(G.OnPosted, location, duration, qty, unit, true)
		end)
	end
	if type(C_AuctionHouse.PostItem) == "function" then
		hooksecurefunc(C_AuctionHouse, "PostItem", function(location, duration, qty, bid, buyout)
			ns.Safe(G.OnPosted, location, duration, qty, buyout or bid, false)
		end)
	end
end

ns.On("AUCTION_HOUSE_SHOW", function()
	G.Attach()
	-- Other addons build their tabs when the window opens.
	if C_Timer and C_Timer.After then C_Timer.After(1, function() ns.Safe(G.Attach) end) end
end)
ns.On("COMMODITY_SEARCH_RESULTS_UPDATED", function(_, itemID)
	if ns.Queue and ns.Queue.CommodityRows then G.Remember(itemID, ns.Queue.CommodityRows(itemID), true) end
end)
ns.On("ITEM_SEARCH_RESULTS_UPDATED", function(_, itemKey)
	if type(itemKey) == "table" and ns.Queue and ns.Queue.ItemRows then G.Remember(itemKey.itemID, ns.Queue.ItemRows(itemKey), false) end
end)
