-- Azeroth Capital — panel docked to the auction house: Buy, Sell and
-- Undercut tabs over the queues of AuctionQueue.lua. One big button runs
-- the next step; every game action is one click on it.

local _, ns = ...
local Q = ns.Queue
local UI = {}
ns.AuctionUI = UI

local ROWS = 9
local GOLD = { 0.85, 0.72, 0.4 }

local function tabLabel(mode)
	if mode == "buy" then return ns.T("Compra", "Buy") end
	if mode == "post" then return ns.T("Vendi", "Sell") end
	return ns.T("Superate", "Undercut")
end

local function rowText(e)
	if e.kind == "post" then
		return string.format("%s ×%d", e.name, e.need), e.price and ns.Money(e.price) or ns.Money(e.normal)
	elseif e.kind == "cancel" then
		local mark = e.undercut and "|cffff6060▼|r " or (e.results and "|cff60ff60✓|r " or "")
		return mark .. string.format("%s ×%d", e.name, e.need), ns.Money(e.mine)
	end
	local tag = e.kind == "deal" and ns.T(" (occasione)", " (bargain)") or ""
	-- Bought here to be sold at another house.
	if e.kind == "carry" then tag = " |cffd9b866→ " .. Q.HouseName(e.to) .. "|r" end
	local right = "≤ " .. ns.Money(e.max)
	-- Once searched: how many are on sale within the ceiling.
	if e.loss then
		right = "|cffff6060" .. ns.T("non conviene", "not worth it") .. "|r"
	elseif e.results and (e.available or 0) > 0 then
		right = string.format("|cff60ff60%d|r ≤ %s", e.available, ns.Money(e.max))
	elseif e.results then
		right = "|cff9d9d9d" .. ns.T("niente ", "none ") .. right .. "|r"
	end
	return string.format("%s ×%d%s", e.name, e.need, tag), right
end

function UI.Refresh()
	local f = UI.frame
	if not f or not f:IsShown() then return end
	local busy = Q.Busy()
	for mode, tab in pairs(f.tabs) do
		if mode == Q.mode or busy then tab:Disable() else tab:Enable() end
	end
	if busy then f.skip:Disable() else f.skip:Enable() end
	for r = 1, ROWS do
		local row = f.rows[r]
		local e = Q.entries[Q.index + r - 1]
		if e then
			local left, right = rowText(e)
			row.left:SetText(left)
			row.right:SetText(right)
			if r == 1 then
				row.left:SetTextColor(GOLD[1], GOLD[2], GOLD[3])
			else
				row.left:SetTextColor(0.85, 0.85, 0.85)
			end
		else
			row.left:SetText(r == 1 and ns.T("— fine della lista —", "— end of the list —") or "")
			row.right:SetText("")
			row.left:SetTextColor(0.5, 0.5, 0.5)
		end
	end
	f.status:SetText(Q.status or "")
	local label, enabled = Q.PrimaryLabel()
	f.primary:SetText(label)
	if enabled then f.primary:Enable() else f.primary:Disable() end
	local remaining = math.max(0, #Q.entries - Q.index + 1)
	if Q.mode == "buy" then
		f.footer:SetText(string.format(ns.T("Speso %s di %s · %d da fare", "Spent %s of %s · %d to go"), ns.Money(Q.spent), ns.Money(Q.budget), remaining))
	else
		f.footer:SetText(string.format(ns.T("%d da fare", "%d to go"), remaining))
	end
	if Q.mode == "post" then
		f.duration:Show()
		-- It starts from the length advised for the item, and says so.
		local e, hours = Q.Current(), 24
		local id = Q.DurationFor(e)
		for _, d in ipairs(Q.DURATIONS) do if d.id == id then hours = d.hours end end
		if e and e.advised and id == e.advised then
			f.duration:SetText(string.format(ns.T("Durata %d h (consigliata)", "%d h (advised)"), hours))
		else
			f.duration:SetText(string.format(ns.T("Durata %d h", "Duration %d h"), hours))
		end
	else
		f.duration:Hide()
	end
	if Q.mode == "cancel" or Q.mode == "buy" then
		f.checkAll:SetText(Q.mode == "buy" and ns.T("Cerca tutte", "Search all") or ns.T("Controlla tutte", "Check all"))
		f.checkAll:Show()
		-- Pressing it again while searching starts the search over.
		if busy then f.checkAll:Disable() else f.checkAll:Enable() end
	else
		f.checkAll:Hide()
	end
end
ns.OnQueueChanged = function() ns.Safe(UI.Refresh) end

function UI.SetMode(mode)
	if mode == "buy" then
		Q.BuildBuy()
	elseif mode == "post" then
		Q.BuildPost()
	else
		Q.BuildCancel()
		-- Fresh list from the server; the tab updates when it arrives.
		if ns.RequestOwnedAuctions then ns.RequestOwnedAuctions() end
	end
	UI.Refresh()
end

local function button(parent, width, text, onClick)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(width, 22)
	b:SetText(text)
	b:SetScript("OnClick", function() ns.Safe(onClick) UI.Refresh() end)
	return b
end

function UI.Build()
	if UI.frame then return UI.frame end
	local parent = AuctionHouseFrame or UIParent
	local f = CreateFrame("Frame", "AzerothCapitalAuctionPanel", parent, "BasicFrameTemplateWithInset")
	f:SetSize(330, 446)
	-- Beside the auction window; on the screen when another addon shows
	-- its own instead. Dragged, it stays where it is put.
	ns.Windows.Attach(f, "auction", "auction", function(frame, host)
		if host then frame:SetPoint("TOPLEFT", host, "TOPRIGHT", 2, 0) else frame:SetPoint("RIGHT", UIParent, "RIGHT", -40, 0) end
	end)
	ns.Windows.Place("auction")
	f:Hide()
	local title = f:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
	title:SetPoint("TOP", f, "TOP", 0, -6)
	title:SetText("Azeroth Capital")

	f.tabs = {}
	local x = 12
	for _, mode in ipairs({ "buy", "post", "cancel" }) do
		local tab = button(f, 100, tabLabel(mode), function() UI.SetMode(mode) end)
		tab:SetPoint("TOPLEFT", f, "TOPLEFT", x, -32)
		f.tabs[mode] = tab
		x = x + 102
	end

	f.rows = {}
	for r = 1, ROWS do
		local left = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		left:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -62 - (r - 1) * 18)
		left:SetWidth(200)
		left:SetJustifyH("LEFT")
		local right = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		right:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -62 - (r - 1) * 18)
		right:SetJustifyH("RIGHT")
		f.rows[r] = { left = left, right = right }
	end

	f.status = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.status:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -232)
	f.status:SetWidth(298)
	f.status:SetJustifyH("LEFT")
	f.status:SetWordWrap(true)

	f.primary = button(f, 196, "", function() Q.Primary() end)
	f.primary:SetHeight(30)
	f.primary:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 40)

	f.skip = button(f, 100, ns.T("Salta", "Skip"), function() Q.Next() end)
	f.skip:SetHeight(30)
	f.skip:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 40)

	f.duration = button(f, 150, "", function()
		local e = Q.Current()
		Q.duration = Q.DurationFor(e) % #Q.DURATIONS + 1
		if e then
			e.duration = Q.duration
			e.results = nil -- the deposit depends on the duration
		end
		UI.Refresh()
	end)
	f.duration:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 76)

	f.checkAll = button(f, 140, ns.T("Controlla tutte", "Check all"), function() Q.CheckAll() end)
	f.checkAll:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 14, 76)

	-- Two lines: what was spent, then the data attribution.
	f.footer = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.footer:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 26)
	f.footer:SetWidth(298)
	f.footer:SetJustifyH("LEFT")

	local attribution = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	attribution:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 10)
	attribution:SetWidth(298)
	attribution:SetJustifyH("LEFT")
	if attribution.SetWordWrap then attribution:SetWordWrap(false) end
	local d = ns.AppData()
	attribution:SetText(d and ns.Plain(d.attribution) or "")

	UI.frame = f
	return f
end

-- The tab with something to do: undercut auctions reported by the app
-- first, then the shopping list, then the goods to sell.
local function preferredMode()
	local d = ns.AppData()
	if d then
		for _, n in ipairs(d.notices or {}) do
			if n.kind == "undercut" then return "cancel" end
		end
		local lists = ns.Lists()
		if #(lists.shopping or {}) > 0 or #(d.deals or {}) > 0 then return "buy" end
		if #(lists.posts or {}) > 0 then return "post" end
	elseif ns.History and (#ns.History.Deals(nil, 1) > 0 or #ns.History.Carry(1) > 0) then
		-- Without the app: bargains or trades from the addon's own scans,
		-- else what the bags hold that sells.
		return "buy"
	elseif ns.Queue and ns.Queue.OwnPosts and #ns.Queue.OwnPosts() > 0 then
		return "post"
	end
	return "cancel"
end

-- Automatic: with Auctionator the panel stays closed (its lists carry the
-- app's), and /ac ah opens it for good; without, it opens.
function UI.Enabled()
	local s = ns.db and ns.db.settings
	if not s then return false end
	if s.auctionPanel ~= nil then return s.auctionPanel end
	return not (ns.Auctionator and ns.Auctionator.Present())
end

function UI.Show()
	if not UI.Enabled() then return end
	local f = UI.Build()
	ns.Windows.Place("auction")
	f:Show()
	UI.SetMode(preferredMode())
end

function UI.Toggle()
	ns.db.settings.auctionPanel = not UI.Enabled()
	if ns.db.settings.auctionPanel and AuctionHouseFrame and AuctionHouseFrame:IsShown() then
		UI.Show()
	elseif UI.frame then
		UI.frame:Hide()
	end
	return ns.db.settings.auctionPanel
end

ns.On("AUCTION_HOUSE_SHOW", function() UI.Show() end)
ns.On("AUCTION_HOUSE_CLOSED", function() if UI.frame then UI.frame:Hide() end end)

-- ----------------------------------------------------------------- alerts

-- An alert in chat, in the middle of the screen and with a short sound.
function ns.Alert(text)
	ns.Print("|cffff9030" .. text .. "|r")
	if UIErrorsFrame and UIErrorsFrame.AddMessage then UIErrorsFrame:AddMessage(text, 1, 0.6, 0.2) end
	if ns.db and ns.db.settings.alertSound ~= false and PlaySound and SOUNDKIT and SOUNDKIT.TELL_MESSAGE then
		PlaySound(SOUNDKIT.TELL_MESSAGE)
	end
end

-- Notices the app wrote at its last export (undercut auctions, …).
function ns.ShowNotices(limit)
	local d = ns.AppData()
	local list = d and d.notices or {}
	if #list == 0 then return 0 end
	local hours = math.floor((ns.Now() - (d.generated or ns.Now())) / 3600)
	ns.Print(string.format(ns.T("dall'app (%d h fa):", "from the app (%d h ago):"), hours))
	for k = 1, math.min(#list, limit or #list) do
		-- What probably sold is good news, in green; the rest wants a look.
		print("  " .. (list[k].kind == "sold" and "|cff66db80•|r " or "|cffff9030•|r ") .. ns.Plain(list[k].text))
	end
	if limit and #list > limit then
		print("  " .. string.format(ns.T("…e altri %d: /ac notices", "…and %d more: /ac notices"), #list - limit))
	end
	return #list
end

ns.On("PLAYER_LOGIN", function()
	local function show()
		local d = ns.AppData()
		local undercut = 0
		for _, n in ipairs(d and d.notices or {}) do
			if n.kind == "undercut" then undercut = undercut + 1 end
		end
		if undercut > 0 then
			ns.Alert(string.format(ns.T("%d aste superate secondo l'app: apri la casa d'aste.", "%d auctions undercut according to the app: visit the auction house."), undercut))
		end
		ns.ShowNotices(3)
		local soon = ns.NextEvent and ns.NextEvent()
		if soon then ns.Print(soon) end
	end
	if C_Timer and C_Timer.After then C_Timer.After(6, function() ns.Safe(show) end) else ns.Safe(show) end
end)

-- The next game event the app knows of within four days, as a sentence:
-- "Raids open: …: in 2 d 11 h." (nil when none).
function ns.NextEvent()
	local d = ns.AppData()
	local now, best = ns.Now(), nil
	for _, e in ipairs(d and d.events or {}) do
		local at = tonumber(e.at)
		if at and at > now and at - now <= 4 * 86400 and type(e.title) == "string" and (not best or at < best.at) then
			best = { at = at, title = e.title }
		end
	end
	if not best then return nil end
	return ns.Plain(best.title) .. ": " .. ns.Until(best.at) .. "."
end

-- "tra 2 g 11 h" / "in 2 d 11 h", or "in corso" once started.
function ns.Until(at)
	local left = at - ns.Now()
	if left <= 0 then return ns.T("in corso", "under way") end
	local days, hours, minutes = math.floor(left / 86400), math.floor(left % 86400 / 3600), math.floor(left % 3600 / 60)
	if days > 0 then return string.format(ns.T("tra %d g %d h", "in %d d %d h"), days, hours) end
	if hours > 0 then return string.format(ns.T("tra %d h %d min", "in %d h %d min"), hours, minutes) end
	return string.format(ns.T("tra %d min", "in %d min"), minutes)
end

-- What a coming event (within two weeks, or started in the last two days)
-- does to `itemID`: 1 rising, -1 falling, with the event.
function ns.EventFor(itemID)
	local d = ns.AppData()
	local now = ns.Now()
	for _, e in ipairs(d and d.events or {}) do
		local at = tonumber(e.at)
		local dir = type(e.items) == "table" and tonumber(e.items[itemID])
		if at and dir and at > now - 2 * 86400 and at - now <= 14 * 86400 then return dir, e end
	end
	return nil
end
