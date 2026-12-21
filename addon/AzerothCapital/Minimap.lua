-- Azeroth Capital — the button on the minimap's edge, with the logo: the
-- way home. A click opens the terminal on Today (the Next line, the news,
-- the opportunities) and a second click closes it; a right click opens or
-- closes the terminal on the tab last used; a Shift-click opens or closes
-- the welcome's four steps (Welcome.lua). Its badge counts the news not
-- read yet and the vendor flips found; its tooltip says the next step (or,
-- while the welcome is under way, its step) and the three latest news.
-- Drag it along the edge to move it (the place is remembered). /ac minimap
-- hides or shows it.

local _, ns = ...
local B = {}
ns.MinimapButton = B

local LOGO = "Interface\\AddOns\\AzerothCapital\\Media\\LogoRound"

local function radius()
	local w = Minimap and Minimap.GetWidth and Minimap:GetWidth()
	return ((type(w) == "number" and w > 0) and w or 140) / 2 + 6
end

-- Puts the button on the minimap's edge at `angle` degrees.
function B.Place(angle)
	local b = B.button
	if not b then return end
	angle = tonumber(angle) or 210
	local r = radius()
	b:ClearAllPoints()
	b:SetPoint("CENTER", Minimap, "CENTER", math.cos(math.rad(angle)) * r, math.sin(math.rad(angle)) * r)
end

-- The angle of the cursor around the minimap's centre, in degrees.
local function cursorAngle()
	if not (GetCursorPosition and Minimap and Minimap.GetCenter) then return nil end
	local mx, my = Minimap:GetCenter()
	local cx, cy = GetCursorPosition()
	local scale = Minimap:GetEffectiveScale() or 1
	if not (mx and cx) then return nil end
	return math.deg(math.atan2(cy / scale - my, cx / scale - mx))
end

-- The tooltip: the next step (or, while the welcome is under way, its
-- step), the day's number, the three latest news (not read yet in white),
-- the vendor flips and enchanting requests now, then what the clicks do.
function B.Tooltip(tt)
	tt:AddLine("Azeroth Capital", 0.85, 0.72, 0.4)
	local S, Wc, N = ns.Session, ns.Welcome, ns.News
	local starting
	if Wc and Wc.Active() then
		for i, step in ipairs(Wc.Steps()) do
			if not step.done then
				starting = string.format(ns.T("Per cominciare (%d di 4): %s", "To start (%d of 4): %s"), i, step.title)
				break
			end
		end
	end
	if starting then
		tt:AddLine(starting, 1, 1, 1, true)
	elseif S and S.Next then
		local n = S.Next()
		if n.title then tt:AddLine(ns.T("Prossimo: ", "Next: ") .. n.title, 1, 1, 1, true) end
		local t = S.Today and S.Today()
		local gain = t and S.GainText and S.GainText(t)
		if gain then tt:AddLine(gain, 0.25, 0.75, 0.5) end
	end
	-- The news, newest first.
	local items = N and N.Items(3) or {}
	if #items > 0 then
		tt:AddLine(" ")
		local unseen = N.Unseen()
		tt:AddLine(unseen > 0 and string.format(ns.T("Novità (%d da leggere)", "News (%d unread)"), unseen) or ns.T("Novità", "News"), 0.85, 0.72, 0.4)
		-- Wrapped: a long line keeps the tooltip narrow.
		for _, e in ipairs(items) do
			local shade = e.seen and 0.6 or 1
			tt:AddLine(N.Age(e.at) .. " · " .. N.Text(e), shade, shade, shade, true)
		end
	end
	-- Listings under the merchant's price at this house, from a fresh scan.
	local flips, flipProfit = 0, 0
	if ns.Vendor then flips, flipProfit = ns.Vendor.FreshCount() end
	if flips > 0 then tt:AddLine(string.format(ns.T("Affari col mercante: %d, +%s · /ac vendor", "Vendor flips: %d, +%s · /ac vendor"), flips, ns.Coins(flipProfit)), 0.25, 0.75, 0.5) end
	-- Requests for an enchant this character can do, in the last 15 minutes.
	local asks = ns.Services and ns.Services.Count and ns.Services.Count() or 0
	if asks > 0 then tt:AddLine(string.format(ns.T("Richieste di incantamento: %d · /ac ench", "Enchanting requests: %d · /ac ench"), asks), 0.25, 0.75, 0.5) end
	tt:AddLine(" ")
	tt:AddLine(ns.T("Clic: Oggi (prossimo passo, novità, opportunità) · Clic destro: apri o chiudi la finestra", "Click: Today (next step, news, opportunities) · Right click: open or close the window"), 0.6, 0.6, 0.6)
	tt:AddLine(ns.T("Maiusc+clic: Per cominciare · Trascina: sposta il pulsante", "Shift-click: To start · Drag: move the button"), 0.6, 0.6, 0.6)
end

-- A click: the terminal on Today, the home; on Today already, it closes.
-- A Shift-click: the welcome.
function B.Click(button)
	-- Shift-click: the welcome's four steps (Welcome.lua).
	if button ~= "RightButton" and IsShiftKeyDown and IsShiftKeyDown() and ns.Welcome then
		ns.Welcome.Toggle()
		return
	end
	local T = ns.Terminal
	if not T then return end
	if button == "RightButton" then
		T.Toggle()
		return
	end
	if T.frame and T.frame:IsShown() and T.tab == "today" and not T.IsMini() then
		T.frame:Hide()
	else
		T.ShowTab("today")
	end
end

local function build()
	if not Minimap then return nil end
	local b = CreateFrame("Button", "AzerothCapitalMinimapButton", Minimap)
	b:SetSize(31, 31)
	b:SetFrameStrata("MEDIUM")
	b:SetFrameLevel(8)
	b:RegisterForClicks("LeftButtonUp", "RightButtonUp")
	b:RegisterForDrag("LeftButton")
	-- The usual round button: dark ground, the logo, the gold ring of the
	-- game's tracking border, a glow on hover.
	local bg = b:CreateTexture(nil, "BACKGROUND")
	bg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	bg:SetSize(20, 20)
	bg:SetPoint("CENTER", b, "CENTER", 0, 1)
	b.icon = b:CreateTexture(nil, "ARTWORK")
	b.icon:SetTexture(LOGO)
	b.icon:SetSize(20, 20)
	b.icon:SetPoint("CENTER", b, "CENTER", 0, 1)
	local border = b:CreateTexture(nil, "OVERLAY")
	border:SetTexture("Interface\\Minimap\\MiniMap-TrackingBorder")
	border:SetSize(53, 53)
	border:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
	if b.SetHighlightTexture then b:SetHighlightTexture("Interface\\Minimap\\UI-Minimap-ZoomButton-Highlight") end
	-- The news not read yet and the vendor flips found: a count on the
	-- edge, over a dark disc so it reads on any minimap.
	b.badgeBg = b:CreateTexture(nil, "OVERLAY")
	b.badgeBg:SetTexture("Interface\\Minimap\\UI-Minimap-Background")
	b.badgeBg:SetSize(16, 16)
	b.badgeBg:SetPoint("CENTER", b, "TOPRIGHT", -4, -4)
	b.badgeBg:Hide()
	b.badge = b:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	b.badge:SetPoint("CENTER", b, "TOPRIGHT", -4, -4)
	b.badge:SetTextColor(0.4, 0.86, 0.5)
	b.badge:Hide()
	b:SetScript("OnClick", function(_, button) ns.Safe(B.Click, button) end)
	b:SetScript("OnDragStart", function(self)
		self:SetScript("OnUpdate", function()
			ns.SafeLoop("minimap:drag", function()
				local a = cursorAngle()
				if a then
					ns.db.settings.minimapAngle = a
					B.Place(a)
				end
			end)
		end)
	end)
	b:SetScript("OnDragStop", function(self) self:SetScript("OnUpdate", nil) end)
	b:SetScript("OnEnter", function(self)
		if not GameTooltip then return end
		GameTooltip:SetOwner(self, "ANCHOR_LEFT")
		ns.Safe(B.Tooltip, GameTooltip)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	B.button = b
	return b
end

-- The badge: the news not read yet plus the vendor flips a fresh scan of
-- this house found (News.lua N.BadgeCount); gold while there is news,
-- green for flips alone.
function B.PaintBadge()
	local b = B.button
	if not (b and b.badge) then return end
	local n, news = 0, false
	if ns.News then n, news = ns.News.BadgeCount() end
	if n > 0 then
		b.badge:SetText(n > 99 and "99+" or tostring(n))
		if news then b.badge:SetTextColor(1, 0.82, 0.35) else b.badge:SetTextColor(0.4, 0.86, 0.5) end
		b.badge:Show()
		if b.badgeBg then b.badgeBg:Show() end
	else
		b.badge:Hide()
		if b.badgeBg then b.badgeBg:Hide() end
	end
	B.badgeCount = n
end
if ns.Vendor then ns.Vendor.OnChange(function() ns.Safe(B.PaintBadge) end) end
if ns.News then ns.News.OnChange(function() ns.Safe(B.PaintBadge) end) end

function B.Show()
	B.button = B.button or build()
	if not B.button then return end
	B.Place(ns.db.settings.minimapAngle)
	B.button:Show()
	B.PaintBadge()
end

-- /ac minimap: shows or hides it, remembered.
function B.Toggle()
	local on = ns.db.settings.minimap == false
	ns.db.settings.minimap = on
	if on then B.Show() elseif B.button then B.button:Hide() end
	return on
end

ns.On("PLAYER_LOGIN", function()
	if ns.db and ns.db.settings.minimap ~= false then B.Show() end
end)
