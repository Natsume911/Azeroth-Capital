-- Azeroth Capital — errands around the plan: buy its merchant reagents,
-- collect the auction house mail, take its reagents out of the bank. Each
-- one starts from a click on a button beside the game's own window.

local _, ns = ...
local E = {}
ns.Errands = E

local GOLD = { 0.85, 0.72, 0.4 }
local STEP = 0.35 -- seconds between two mail or bank moves
local MAX_STEPS = 200

local function bagCount(itemID)
	return (C_Item and C_Item.GetItemCount and C_Item.GetItemCount(itemID, false)) or 0
end

local function freeSlots()
	local free = 0
	if C_Container and C_Container.GetContainerNumFreeSlots then
		for _, bag in ipairs(ns.BagIDs and ns.BagIDs() or { 0, 1, 2, 3, 4 }) do
			free = free + (C_Container.GetContainerNumFreeSlots(bag) or 0)
		end
	end
	return free
end

-- A small panel beside `anchor` (or on the left of the screen when another
-- addon replaces that window): a title, a few lines, one button.
local function panel(name, title, onClick, station)
	local f = CreateFrame("Frame", name, UIParent, "BasicFrameTemplateWithInset")
	f:SetSize(260, 190)
	f:SetFrameStrata("HIGH")
	-- Dragged, it stays where it is put; it closes with its game window.
	ns.Windows.Attach(f, station, station, function(frame, host)
		if host then frame:SetPoint("TOPLEFT", host, "TOPRIGHT", 2, 0) else frame:SetPoint("LEFT", UIParent, "LEFT", 20, 60) end
	end)
	f:Hide()
	local t = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	t:SetPoint("TOP", f, "TOP", 0, -6)
	t:SetText(title)
	f.lines = {}
	for r = 1, 6 do
		local l = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		l:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -32 - (r - 1) * 16)
		l:SetWidth(232)
		l:SetJustifyH("LEFT")
		f.lines[r] = l
	end
	f.status = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.status:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 46)
	f.status:SetWidth(232)
	f.status:SetJustifyH("LEFT")
	f.button = CreateFrame("Button", nil, f, "UIPanelButtonTemplate")
	f.button:SetSize(232, 26)
	f.button:SetPoint("BOTTOM", f, "BOTTOM", 0, 14)
	f.button:SetScript("OnClick", function() ns.Safe(onClick) end)
	return f
end

local function setLines(f, lines)
	for r = 1, #f.lines do
		local text = lines[r]
		f.lines[r]:SetText(text or "")
		if r == 1 and text then f.lines[r]:SetTextColor(GOLD[1], GOLD[2], GOLD[3]) else f.lines[r]:SetTextColor(0.85, 0.85, 0.85) end
	end
end

-- ------------------------------------------------------------- merchant

-- The plan's merchant reagents this merchant sells, still to buy.
function E.VendorList()
	local d = ns.AppData()
	if not (d and GetMerchantNumItems and C_MerchantFrame and C_MerchantFrame.GetItemInfo) then return {} end
	local sold = {}
	for index = 1, (GetMerchantNumItems() or 0) do
		local id = GetMerchantItemID and GetMerchantItemID(index)
		local info = C_MerchantFrame.GetItemInfo(index)
		if id and info and (info.price or 0) > 0 and not info.hasExtendedCost and info.numAvailable ~= 0 then
			sold[id] = { index = index, price = info.price, stack = math.max(1, info.stackCount or 1) }
		end
	end
	local bought = ns.Queue and ns.Queue.Ledger and ns.Queue.Ledger().bought or {}
	local out = {}
	for _, l in ipairs(ns.Lists().shopping or {}) do
		local s = l.vendor and sold[l.i]
		local need = (tonumber(l.n) or 0) - (bought[l.i] or 0)
		if s and need > 0 then
			out[#out + 1] = { i = l.i, name = ns.Plain(l.name), need = need, index = s.index, price = s.price, stack = s.stack }
		end
	end
	return out
end

E.merchantStatus = ""

-- How many units the next click buys of `e`: one batch for items sold in
-- stacks, otherwise up to the merchant's limit per purchase and the gold.
local function batch(e)
	if e.stack > 1 then return e.stack, e.price end
	local max = (GetMerchantItemMaxStack and GetMerchantItemMaxStack(e.index)) or 20
	local qty = math.min(e.need, math.max(1, max))
	local affordable = math.floor((GetMoney() or 0) / math.max(1, e.price))
	qty = math.min(qty, affordable)
	return qty, qty * e.price
end

function E.BuyNext()
	local e = E.VendorList()[1]
	if not e then return false end
	if freeSlots() == 0 then
		E.merchantStatus = ns.T("Borse piene.", "Bags full.")
		return false
	end
	local qty, cost = batch(e)
	if qty <= 0 or cost > (GetMoney() or 0) then
		E.merchantStatus = ns.T("Oro insufficiente.", "Not enough gold.")
		return false
	end
	if e.stack > 1 then BuyMerchantItem(e.index) else BuyMerchantItem(e.index, qty) end
	ns.Queue.Record(e.i, qty, cost, true)
	E.merchantStatus = string.format(ns.T("Comprati %d × %s.", "Bought %d × %s."), qty, e.name)
	return true
end

local function refreshMerchant()
	local f = E.merchantFrame
	if not f or not f:IsShown() then return end
	local list = E.VendorList()
	local lines = {}
	for k = 1, math.min(#list, #f.lines) do
		lines[k] = string.format("%s ×%d", list[k].name, list[k].need)
	end
	setLines(f, lines)
	f.status:SetText(E.merchantStatus)
	local e = list[1]
	if e then
		local qty, cost = batch(e)
		f.button:SetText(string.format(ns.T("Compra %d × %s (%s)", "Buy %d × %s (%s)"), qty, e.name, ns.Money(cost)))
		if qty > 0 then f.button:Enable() else f.button:Disable() end
	else
		f.button:SetText(ns.T("Fatto", "Done"))
		f.button:Disable()
	end
end
E.RefreshMerchant = refreshMerchant

ns.On("MERCHANT_SHOW", function()
	if #E.VendorList() == 0 then return end
	E.merchantFrame = E.merchantFrame or panel("AzerothCapitalMerchantPanel", ns.T("Reagenti del piano", "Plan reagents"), function()
		E.BuyNext()
		refreshMerchant()
	end, "merchant")
	E.merchantStatus = ""
	ns.Windows.Place("merchant")
	E.merchantFrame:Show()
	refreshMerchant()
end)
ns.On("MERCHANT_CLOSED", function() if E.merchantFrame then E.merchantFrame:Hide() end end)

-- ----------------------------------------------------------------- mail

-- Letters that could not be taken (a unique item already owned…), by
-- header, so the collection moves on instead of retrying them.
local stuck = {}

local function letterKey(i)
	local _, _, sender, subject, money, _, daysLeft, itemCount = GetInboxHeaderInfo(i)
	return table.concat({ tostring(sender), tostring(subject), tostring(money), tostring(itemCount), tostring(math.floor((daysLeft or 0) * 24)) }, "|")
end

-- System mail without cash on delivery: auction house sales, purchases,
-- expired and cancelled auctions. Letters from players are left alone.
local function collectable(i)
	local _, _, _, _, money, cod, _, itemCount, _, _, _, canReply = GetInboxHeaderInfo(i)
	if (cod or 0) > 0 or canReply then return false end
	if (stuck[letterKey(i)] or 0) >= 2 then return false end
	return (money or 0) > 0 or (itemCount or 0) > 0
end

function E.MailCount()
	local n = 0
	for i = 1, (GetInboxNumItems and GetInboxNumItems() or 0) do
		if collectable(i) then n = n + 1 end
	end
	return n
end

-- One thing out of the first collectable mail: its gold, else one item.
function E.CollectStep()
	for i = 1, (GetInboxNumItems() or 0) do
		if collectable(i) then
			-- Its invoice first: once the gold is taken the letter is gone.
			if ns.CaptureMail then ns.CaptureMail() end
			local key = letterKey(i)
			stuck[key] = (stuck[key] or 0) + 1
			local _, _, _, _, money, _, _, itemCount = GetInboxHeaderInfo(i)
			if (money or 0) > 0 then
				TakeInboxMoney(i)
				return true
			end
			if (itemCount or 0) > 0 then
				if freeSlots() == 0 then return false, ns.T("Borse piene.", "Bags full.") end
				for a = 1, (ATTACHMENTS_MAX_RECEIVE or 16) do
					if GetInboxItem(i, a) then
						TakeInboxItem(i, a)
						return true
					end
				end
			end
		end
	end
	return false
end

E.mailRunning = false
local mailSteps = 0

local function refreshMail()
	local f = E.mailFrame
	if not f or not f:IsShown() then return end
	local n = E.MailCount()
	setLines(f, { string.format(ns.T("%d lettere dalla casa d'aste", "%d auction house letters"), n) })
	if E.mailRunning then
		f.button:SetText(ns.T("Ferma", "Stop"))
		f.button:Enable()
	elseif n > 0 then
		f.button:SetText(ns.T("Raccogli tutto", "Collect all"))
		f.button:Enable()
	else
		f.button:SetText(ns.T("Niente da raccogliere", "Nothing to collect"))
		f.button:Disable()
	end
end
E.RefreshMail = refreshMail

local function mailStep()
	if not E.mailRunning then return end
	mailSteps = mailSteps + 1
	local ok, why = E.CollectStep()
	if ok and mailSteps < MAX_STEPS then
		-- A letter that empties is gone; one that stays is retried twice.
		C_Timer.After(STEP, function() ns.Safe(mailStep) end)
	else
		E.mailRunning = false
		if E.mailFrame then E.mailFrame.status:SetText(why or ns.T("Raccolto.", "Collected.")) end
		-- What is left in the mailbox, for the app.
		if ns.CaptureMail then ns.CaptureMail() end
	end
	refreshMail()
end

function E.ToggleCollect()
	if E.mailRunning then
		E.mailRunning = false
	else
		-- Read the invoices first: once the gold is taken, the letter is gone.
		if ns.CaptureMail then ns.CaptureMail() end
		E.mailRunning, mailSteps = true, 0
		mailStep()
	end
	refreshMail()
end

ns.On("MAIL_SHOW", function()
	E.mailFrame = E.mailFrame or panel("AzerothCapitalMailPanel", ns.T("Posta delle aste", "Auction mail"), E.ToggleCollect, "mail")
	E.mailFrame.status:SetText("")
	ns.Windows.Place("mail")
	E.mailFrame:Show()
	refreshMail()
end)
ns.On("MAIL_INBOX_UPDATE", function() ns.Debounce("mailpanel", 0.3, refreshMail) end)
ns.On("MAIL_CLOSED", function()
	E.mailRunning = false
	if E.mailFrame then E.mailFrame:Hide() end
end)

-- ----------------------------------------------------------------- bank

-- Reagents of the plan's crafts beyond what the bags hold.
function E.BankNeeds()
	local d = ns.AppData()
	if not (d and ns.db) then return {} end
	local need = {}
	for _, line in ipairs(ns.Lists().crafts or {}) do
		local s = ns.db.schematics and ns.db.schematics[line.spell]
		for _, r in ipairs(s and s.r or {}) do
			need[r[1]] = (need[r[1]] or 0) + (tonumber(line.n) or 0) * math.max(1, r[2] or 1)
		end
	end
	local out = {}
	for id, n in pairs(need) do
		local missing = n - bagCount(id)
		if missing > 0 then out[#out + 1] = { i = id, n = missing } end
	end
	table.sort(out, function(a, b) return a.i < b.i end)
	return out
end

-- The first bank slot holding a reagent still missing from the bags.
local function nextBankSlot()
	local missing = {}
	for _, e in ipairs(E.BankNeeds()) do missing[e.i] = true end
	if not (C_Container and C_Container.GetContainerNumSlots) then return nil end
	for _, bag in ipairs(ns.BankIDs and ns.BankIDs() or {}) do
		for slot = 1, (C_Container.GetContainerNumSlots(bag) or 0) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID and missing[info.itemID] and not info.isLocked then return bag, slot end
		end
	end
	return nil
end

E.bankRunning = false
local bankSteps = 0

local function refreshBank()
	local f = E.bankFrame
	if not f or not f:IsShown() then return end
	local lines = {}
	for _, e in ipairs(E.BankNeeds()) do
		if #lines >= #f.lines then break end
		local name = (C_Item and C_Item.GetItemNameByID and C_Item.GetItemNameByID(e.i)) or ("#" .. e.i)
		lines[#lines + 1] = string.format("%s ×%d", ns.Plain(name), e.n)
	end
	setLines(f, lines)
	if E.bankRunning then
		f.button:SetText(ns.T("Ferma", "Stop"))
		f.button:Enable()
	elseif nextBankSlot() then
		f.button:SetText(ns.T("Prendi dalla banca", "Take from the bank"))
		f.button:Enable()
	else
		f.button:SetText(#lines > 0 and ns.T("Non sono in banca", "Not in the bank") or ns.T("Hai già tutto in borsa", "All in your bags"))
		f.button:Disable()
	end
end
E.RefreshBank = refreshBank

local function bankStep()
	if not E.bankRunning then return end
	bankSteps = bankSteps + 1
	local bag, slot = nextBankSlot()
	if bag and freeSlots() > 0 and bankSteps < MAX_STEPS then
		-- With the bank open, using a bank slot moves its stack to the bags.
		C_Container.UseContainerItem(bag, slot)
		C_Timer.After(STEP, function() ns.Safe(bankStep) end)
	else
		E.bankRunning = false
		if E.bankFrame then
			E.bankFrame.status:SetText(bag and freeSlots() == 0 and ns.T("Borse piene.", "Bags full.") or ns.T("Fatto.", "Done."))
		end
	end
	refreshBank()
end

function E.ToggleBank()
	E.bankRunning = not E.bankRunning
	bankSteps = 0
	if E.bankRunning then bankStep() end
	refreshBank()
end

ns.On("BANKFRAME_OPENED", function()
	if #E.BankNeeds() == 0 then return end
	E.bankFrame = E.bankFrame or panel("AzerothCapitalBankPanel", ns.T("Reagenti dalla banca", "Reagents from the bank"), E.ToggleBank, "bank")
	E.bankFrame.status:SetText("")
	ns.Windows.Place("bank")
	E.bankFrame:Show()
	refreshBank()
end)
ns.On("BAG_UPDATE_DELAYED", function()
	refreshBank()
	refreshMerchant()
end)
ns.On("BANKFRAME_CLOSED", function()
	E.bankRunning = false
	if E.bankFrame then E.bankFrame:Hide() end
end)
