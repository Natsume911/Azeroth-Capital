-- Azeroth Capital — the auction panel («Pannello asta»), docked to the
-- auction house: Buy, Sell and Undercut tabs over the queues of
-- AuctionQueue.lua. It runs itself as far as the game allows: it opens on
-- the first tab with something to do, searches that tab's lines, and when
-- a tab is done moves on to the next one with work (Buy → Sell → Undercut)
-- and searches it. Searching needs no click; every purchase, post and
-- cancel stays one click of the big button (or the Next step key) each.
-- It is one of the optional panels, off by default (Core.lua, ns.PanelsOn).

local _, ns = ...
local Q = ns.Queue
local UI = {}
ns.AuctionUI = UI

local ROWS = 9
local GOLD = { 0.85, 0.72, 0.4 }
UI.ORDER = { "buy", "post", "cancel" }

local function tabLabel(mode)
	if mode == "buy" then return ns.T("Compra", "Buy") end
	if mode == "post" then return ns.T("Vendi", "Sell") end
	return ns.T("Le tue aste", "Undercut")
end
UI.TabLabel = tabLabel

local function rowText(e)
	if e.kind == "post" then
		return string.format("%s ×%d", e.name, e.need), e.price and ns.Money(e.price) or ns.Money(e.normal)
	elseif e.kind == "cancel" then
		local mark = e.undercut and (ns.CROSS .. " ") or (e.results and (ns.TICK .. " ") or "")
		return mark .. string.format("%s ×%d", e.name, e.need), ns.Money(e.mine)
	end
	-- What the line is for, in colour (NativeAuction.lua: the same tags as
	-- the shopping list over the search).
	local A = ns.NativeAuction
	local tag = A and A.PurposeTag and (" " .. A.PurposeTag(e)) or ""
	-- Bought here to be sold at another house.
	if e.kind == "carry" then tag = tag .. " |cffd9b866-> " .. Q.HouseName(e.to) .. "|r" end
	-- A line of the plan's sets: the craft it is for.
	if e.set and e.uses and e.uses[1] and ns.Sets then tag = tag .. " |cff9d9d9d· " .. ns.Sets.For(e) .. "|r" end
	local right = "max " .. ns.Money(e.max)
	-- Once searched: how many are on sale within the most to pay.
	if e.loss then
		right = "|cffff6060" .. (e.held and ns.T("materiali incompleti", "set incomplete") or ns.T("non conviene", "not worth it")) .. "|r"
	elseif e.results and (e.available or 0) > 0 then
		right = string.format("|cff60ff60%d|r max %s", e.available, ns.Money(e.max))
	elseif e.results then
		right = "|cff9d9d9d" .. ns.T("niente ", "none ") .. right .. "|r"
	end
	return string.format("%s ×%d%s", e.name, e.need, tag), right
end

-- With Auctionator, the plan's shopping can stay on its list (an option):
-- the panel then keeps selling and undercuts, and the rest of the buying.
function UI.BuyWithAuctionator()
	local s = ns.db and ns.db.settings
	return (s and s.auctionatorBuy == true and ns.Auctionator and ns.Auctionator.Present()) and true or false
end

-- How much a tab has to do now, before any search: lines to buy, items in
-- the bags to post, own auctions to check.
function UI.Work(mode)
	if mode == "buy" then return #(Q.BuyList()) end
	if mode == "post" then return #(Q.PostList()) end
	return #(Q.CancelList())
end

-- The first tab with something to do (after `after`, when given).
function UI.FirstWork(after)
	local start = 1
	for i, m in ipairs(UI.ORDER) do if m == after then start = i + 1 end end
	for i = start, #UI.ORDER do
		if UI.Work(UI.ORDER[i]) > 0 then return UI.ORDER[i] end
	end
	return nil
end

-- The tab's work is over: nothing searching, nothing in flight, no line
-- left to buy, post or cancel.
function UI.TabDone()
	if Q.Busy() or Q.Searching() then return false end
	if Q.postWarning and Q.postWarning.awaitingConfirm then return false end
	return Q.Remaining() == 0
end

-- The next tab the big button goes to when this one is done (nil: none).
function UI.NextTab()
	if UI.nothing or not UI.TabDone() then return nil end
	-- A post just made may still be asked to be confirmed.
	if Q.mode == "post" and Q.lastPost then return nil end
	return UI.FirstWork(Q.mode)
end

-- The big button's label and whether it is enabled: the queue's next
-- action, or on to the next tab with work.
function UI.PrimaryLabel()
	if UI.nothing then return ns.T("Niente da fare qui", "Nothing to do here"), false end
	local nextTab = UI.NextTab()
	if nextTab then return string.format(ns.T("Avanti: %s", "Next: %s"), tabLabel(nextTab)), true end
	return Q.PrimaryLabel()
end

-- The big button (and the Next step key at the auction house): one action.
function UI.Primary()
	if UI.nothing then return false end
	local nextTab = UI.NextTab()
	if nextTab then
		UI.Open(nextTab)
		return true
	end
	return Q.Primary()
end

-- Where the prices stand: the full scan, or how old the app's data is.
local function infoText()
	local S = ns.Scan
	if S and (S.running or S.waitQueue) and S.status then return S.status end
	local age = ns.Session and ns.Session.DataAgeHours and ns.Session.DataAgeHours()
	if age and age > 12 then
		return "|cffff9030" .. string.format(ns.T("Dati dell'app di %d ore fa: i prezzi possono essere cambiati.", "The app's data is %d hours old: prices may have moved."), math.floor(age)) .. "|r"
	end
	if S and S.status and S.statusAt and ns.Now() - S.statusAt < 120 then return S.status end
	return ""
end

function UI.Refresh()
	local f = UI.frame
	if not f or not f:IsShown() then return end
	local busy = Q.Busy()
	for mode, tab in pairs(f.tabs) do
		if (mode == Q.mode and not UI.nothing) or busy then tab:Disable() else tab:Enable() end
	end
	if busy or UI.nothing then f.skip:Disable() else f.skip:Enable() end
	for r = 1, ROWS do
		local row = f.rows[r]
		local e = not UI.nothing and Q.entries[Q.index + r - 1]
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
			row.left:SetText(r == 1 and not UI.nothing and ns.T("— fine della lista —", "— end of the list —") or "")
			row.right:SetText("")
			row.left:SetTextColor(0.5, 0.5, 0.5)
		end
	end
	f.status:SetText((UI.note and (UI.note .. "\n") or "") .. (Q.status or ""))
	f.info:SetText(infoText())
	local label, enabled = UI.PrimaryLabel()
	f.primary:SetText(label)
	if enabled then f.primary:Enable() else f.primary:Disable() end
	local remaining = math.max(0, #Q.entries - Q.index + 1)
	if UI.nothing then
		f.footer:SetText("")
	elseif Q.mode == "buy" then
		f.footer:SetText(string.format(ns.T("Speso %s di %s · %d da fare", "Spent %s of %s · %d to go"), ns.Money(Q.spent), ns.Money(Q.budget), remaining))
	else
		f.footer:SetText(string.format(ns.T("%d da fare", "%d to go"), remaining))
	end
	if Q.mode == "post" and not UI.nothing then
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
	-- The lines were searched by themselves: this searches them again.
	if #Q.entries > 0 and not UI.nothing then
		f.checkAll:SetText(ns.T("Cerca di nuovo", "Search again"))
		f.checkAll:Show()
		-- Pressed while searching, it starts the search over.
		if busy then f.checkAll:Disable() else f.checkAll:Enable() end
	else
		f.checkAll:Hide()
	end
end

-- After any change of the queue: the panel follows, and a tab whose work
-- is over hands over to the next one with work, searched at once.
local advancing = false
local function advance()
	local f = UI.frame
	if advancing or UI.opening or not (f and f:IsShown()) or UI.nothing or not UI.hadWork or UI.build ~= Q.builds then return end
	local nextTab = UI.NextTab()
	if not nextTab then return end
	advancing = true
	-- What the tab ended with, in a few words, above the next one's status.
	local left = 0
	for _, e in ipairs(Q.entries) do
		if e.results and ((Q.mode == "buy" and e.need > 0) or (Q.mode == "post" and not e.price and e.need > 0)) then left = left + 1 end
	end
	local summary = string.format(ns.T("%s: fatto.", "%s: done."), tabLabel(Q.mode))
	if left > 0 and Q.mode == "buy" then
		summary = string.format(ns.T("Compra: %d righe senza offerte buone oggi.", "Buy: %d lines with no good offer today."), left)
	elseif left > 0 and Q.mode == "post" then
		summary = string.format(ns.T("Vendi: %d meglio tenerli per ora.", "Sell: %d better kept for now."), left)
	end
	ns.Safe(UI.Open, nextTab, "|cff9d9d9d" .. summary .. "|r")
	advancing = false
end
ns.OnQueueChanged = function()
	ns.Safe(UI.Refresh)
	ns.Safe(advance)
end
ns.OnQueueIdle = function() ns.Safe(advance) end

-- Builds a tab's list (no search).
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

-- A tab opened, by the panel or by a click: its list is built and every
-- line searched at once (`note`: what the tab before ended with).
function UI.Open(mode, note)
	UI.opening = true
	UI.nothing, UI.note = false, note
	UI.SetMode(mode)
	UI.build = Q.builds
	UI.hadWork = #Q.entries > 0
	UI.waitOwned = (mode == "cancel" and #Q.entries == 0) or nil
	if #Q.entries > 0 and UI.frame and UI.frame:IsShown() then Q.CheckAll() end
	UI.opening = false
	UI.Refresh()
end

-- Nothing to do in any tab: the panel says so and searches nothing.
function UI.Nothing()
	UI.SetMode("buy")
	UI.nothing, UI.note, UI.hadWork = true, nil, false
	Q.status = ns.T("Niente da fare qui: niente da comprare, niente nelle borse da vendere, nessuna asta tua.", "Nothing to do here: nothing to buy, nothing in your bags to sell, no auctions of yours.")
	UI.Refresh()
	-- Nothing else is coming: the full scan may start.
	Q.Idle()
end

-- Our auctions arrived after the panel opened: the Undercut tab checks
-- them, and a panel with nothing to do looks again.
ns.OnOwnedArrived = function()
	local f = UI.frame
	if not (f and f:IsShown()) then return end
	if UI.nothing then
		local mode = UI.FirstWork()
		if mode then UI.Open(mode) end
	elseif Q.mode == "cancel" and UI.waitOwned and #Q.entries > 0 and not Q.Searching() then
		UI.waitOwned, UI.hadWork = nil, true
		Q.CheckAll()
	end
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
	ns.Windows.Escape("AzerothCapitalAuctionPanel")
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
	title:SetText(ns.T("Pannello asta", "Auction panel"))

	f.tabs = {}
	local x = 12
	for _, mode in ipairs(UI.ORDER) do
		local tab = button(f, 100, tabLabel(mode), function() UI.Open(mode) end)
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
		-- One line each: a long name is cut short ("…") instead of running
		-- onto the row below.
		if left.SetWordWrap then left:SetWordWrap(false) end
		if left.SetMaxLines then left:SetMaxLines(1) end
		local right = f:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
		right:SetPoint("TOPRIGHT", f, "TOPRIGHT", -16, -62 - (r - 1) * 18)
		right:SetJustifyH("RIGHT")
		if right.SetWordWrap then right:SetWordWrap(false) end
		f.rows[r] = { left = left, right = right }
	end

	f.status = f:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	f.status:SetPoint("TOPLEFT", f, "TOPLEFT", 16, -232)
	f.status:SetWidth(298)
	f.status:SetJustifyH("LEFT")
	f.status:SetWordWrap(true)

	-- The full scan and the age of the prices, in one grey line.
	f.info = f:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
	f.info:SetPoint("BOTTOMLEFT", f, "BOTTOMLEFT", 16, 104)
	f.info:SetWidth(298)
	f.info:SetJustifyH("LEFT")

	f.primary = button(f, 196, "", function() UI.Primary() end)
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

	f.checkAll = button(f, 140, ns.T("Cerca di nuovo", "Search again"), function() UI.hadWork = true Q.CheckAll() end)
	f.checkAll:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -14, 76)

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

-- Off by default with the other panels: the game's own auction window
-- carries the shopping chips, the written prices and the gold corners
-- (NativeAuction.lua). With the panels on (options, /ac panels) it opens
-- beside the auction house again, Auctionator or not (beside Auctionator's
-- window for selling and undercuts, and for buying unless its list was
-- chosen); /ac ah turns this one off or on.
function UI.Enabled()
	local s = ns.db and ns.db.settings
	if not s then return false end
	return s.panels == true and s.auctionPanel ~= false
end

-- The panel at the auction house: on the first tab with something to do,
-- searched at once; the path's shopping on the Buy list when the path is
-- what is left. `force`: shown even when turned off (the key asked).
function UI.Show(force)
	if not (force or UI.Enabled()) then return end
	local f = UI.Build()
	ns.Windows.Place("auction")
	f:Show()
	if ns.Leveling and ns.Leveling.AutoSend then ns.Safe(ns.Leveling.AutoSend) end
	local mode = UI.FirstWork()
	if mode then UI.Open(mode) else UI.Nothing() end
end

function UI.Toggle()
	local on = not UI.Enabled()
	ns.db.settings.auctionPanel = on
	-- Turned on by name: the panels open by themselves again.
	if on then ns.db.settings.panels = true end
	if on and AuctionHouseFrame and AuctionHouseFrame:IsShown() then
		UI.Show()
	elseif UI.frame then
		UI.frame:Hide()
	end
	return on
end

ns.On("AUCTION_HOUSE_SHOW", function() UI.Show() end)
ns.On("AUCTION_HOUSE_CLOSED", function()
	UI.note, UI.nothing, UI.hadWork, UI.waitOwned = nil, false, false, nil
	if UI.frame then UI.frame:Hide() end
end)
-- A post the server created: the Sell tab may hand over to the next.
ns.On("AUCTION_HOUSE_AUCTION_CREATED", function() ns.Safe(advance) end)

-- ----------------------------------------------------------------- alerts

-- An alert in chat, in the middle of the screen and with a short sound.
function ns.Alert(text)
	ns.Print("|cffff9030" .. text .. "|r")
	if UIErrorsFrame and UIErrorsFrame.AddMessage then UIErrorsFrame:AddMessage(text, 1, 0.6, 0.2) end
	if ns.db and ns.db.settings.alertSound ~= false and PlaySound and SOUNDKIT and SOUNDKIT.TELL_MESSAGE then
		PlaySound(SOUNDKIT.TELL_MESSAGE)
	end
end

-- Notices the app wrote at its last export (undercut auctions, …), in chat
-- (the terminal's Sell tab lists them too). At login they are part of the
-- day's one chat line (Session.lua).
function ns.ShowNotices(limit)
	local d = ns.AppData()
	local list = d and d.notices or {}
	if #list == 0 then return 0 end
	local hours = math.floor((ns.Now() - (d.generated or ns.Now())) / 3600)
	ns.Print(string.format(ns.T("dall'app (%d h fa):", "from the app (%d h ago):"), hours))
	for k = 1, math.min(#list, limit or #list) do
		-- What probably sold is good news, in green; the rest wants a look.
		-- Undercut but not worth chasing, in grey: its reason is in the text.
		local dot = list[k].kind == "sold" and "|cff66db80•|r " or list[k].kind == "undercut_hold" and "|cff9d9d9d•|r " or "|cffff9030•|r "
		print("  " .. dot .. ns.Plain(list[k].text))
	end
	if limit and #list > limit then
		print("  " .. string.format(ns.T("…e altri %d (terminale, scheda Vendi).", "…and %d more (terminal, Sell tab)."), #list - limit))
	end
	return #list
end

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
