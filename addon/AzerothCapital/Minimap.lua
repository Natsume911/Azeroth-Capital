-- Azeroth Capital — the button on the minimap's edge, with the logo. Its
-- tooltip says today's plan in three steps and where each is done, with no
-- window of its own; a click opens the Next step card, a right click the
-- terminal (both are optional panels, off by default); drag it along the
-- edge to move it (the place is remembered). /ac minimap hides or shows it.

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

local function upper(s)
	return (tostring(s or ""):gsub("^%l", string.upper))
end

-- The tooltip: today's three steps and where each happens, the day's
-- number, then what the clicks do.
function B.Tooltip(tt)
	tt:AddLine("Azeroth Capital", 0.85, 0.72, 0.4)
	local S = ns.Session
	local t = S and S.Today and S.Today() or { crafts = {} }
	if t.first then
		tt:AddLine(ns.T("Prima volta? Apri la casa d'aste: leggo tutti i prezzi in pochi secondi. Poi il tooltip di ogni oggetto ti dice cosa farne.",
			"First time? Open the auction house: I read all its prices in a few seconds. Then every item's tooltip tells you what to do with it."), 1, 1, 1, true)
	elseif t.other then
		tt:AddLine(t.other.title, 1, 0.56, 0.19, true)
	else
		local buy, craft, sell = S.StepWords(t)
		local any = false
		local function step(text, where)
			tt:AddDoubleLine(upper(text), where, 1, 1, 1, 0.6, 0.6, 0.6)
			any = true
		end
		if buy then step(buy, ns.T("casa d'aste · lista sopra la ricerca", "auction house · list over the search")) end
		if craft then
			local prof = t.crafts[1].prof and S.ProfessionName(t.crafts[1].prof) or t.crafts[1].prof
			step(craft, (prof and (tostring(prof) .. " · ") or "") .. ns.T("quantità già scritta", "quantity written"))
		end
		if sell then step(sell, ns.T("casa d'aste · angolo d'oro nelle borse", "auction house · gold corner in the bags")) end
		if t.undercut then step(t.undercut.title, ns.T("casa d'aste · scheda Aste", "auction house · Auctions tab")) end
		if not any then tt:AddLine(ns.T("Niente da fare per oggi.", "Nothing to do today."), 0.6, 0.6, 0.6) end
		local gain = S.GainText and S.GainText(t)
		if gain then tt:AddLine(gain, 0.25, 0.75, 0.5) end
	end
	-- A new version of the desktop app, as the app found it.
	local update = S and S.UpdateLine and S.UpdateLine()
	if update then tt:AddLine(update, 1, 0.56, 0.19, true) end
	-- Listings under the merchant's price at this house, from a fresh scan.
	local flips, flipProfit = 0, 0
	if ns.Vendor then flips, flipProfit = ns.Vendor.FreshCount() end
	if flips > 0 then tt:AddLine(string.format(ns.T("Arbitraggio NPC: %d, +%s · /ac vendor", "Vendor flips: %d, +%s · /ac vendor"), flips, ns.Coins(flipProfit)), 0.25, 0.75, 0.5) end
	-- Requests for an enchant this character can do, in the last 15 minutes.
	local asks = ns.Services and ns.Services.Count and ns.Services.Count() or 0
	if asks > 0 then tt:AddLine(string.format(ns.T("Richieste di incantamento: %d · /ac ench", "Enchanting requests: %d · /ac ench"), asks), 0.25, 0.75, 0.5) end
	tt:AddLine(" ")
	tt:AddLine(ns.T("Clic: il prossimo passo · Clic destro: terminale", "Click: the next step · Right click: terminal"), 0.6, 0.6, 0.6)
	tt:AddLine(ns.T("Trascina: sposta il pulsante", "Drag: move the button"), 0.6, 0.6, 0.6)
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
	-- The vendor flips found at this house: a green count on the edge.
	b.badge = b:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
	b.badge:SetPoint("TOPRIGHT", b, "TOPRIGHT", 2, 0)
	b.badge:SetTextColor(0.4, 0.86, 0.5)
	b.badge:Hide()
	b:SetScript("OnClick", function(_, button)
		if button == "RightButton" then
			if ns.Terminal then ns.Safe(ns.Terminal.Toggle) end
		elseif ns.Session then
			ns.Safe(ns.Session.Toggle)
		end
	end)
	b:SetScript("OnDragStart", function(self)
		self:SetScript("OnUpdate", function()
			local a = cursorAngle()
			if a then
				ns.db.settings.minimapAngle = a
				B.Place(a)
			end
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

-- The badge: how many vendor flips a fresh scan of this house found.
function B.PaintBadge()
	local b = B.button
	if not (b and b.badge) then return end
	local n = ns.Vendor and ns.Vendor.FreshCount() or 0
	if n > 0 then
		b.badge:SetText(n > 99 and "99+" or tostring(n))
		b.badge:Show()
	else
		b.badge:Hide()
	end
end
if ns.Vendor then ns.Vendor.OnChange(function() ns.Safe(B.PaintBadge) end) end

function B.Show()
	B.button = B.button or build()
	if not B.button then return end
	B.Place(ns.db.settings.minimapAngle)
	B.button:Show()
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
