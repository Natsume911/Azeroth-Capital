-- Azeroth Capital — the button on the minimap's edge, with the logo: a
-- click opens the terminal, a right click the Next step panel; drag it
-- along the edge to move it (the place is remembered). /ac minimap hides or
-- shows it.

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
	b:SetScript("OnClick", function(_, button)
		if button == "RightButton" then
			if ns.Session then ns.Safe(ns.Session.Toggle) end
		elseif ns.Terminal then
			ns.Safe(ns.Terminal.Toggle)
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
		GameTooltip:AddLine("Azeroth Capital", 0.85, 0.72, 0.4)
		GameTooltip:AddLine(ns.T("Clic: il terminale", "Click: the terminal"), 1, 1, 1)
		GameTooltip:AddLine(ns.T("Clic destro: Prossimo passo", "Right click: Next step"), 1, 1, 1)
		GameTooltip:AddLine(ns.T("Trascina: sposta il pulsante", "Drag: move the button"), 0.6, 0.6, 0.6)
		GameTooltip:Show()
	end)
	b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	B.button = b
	return b
end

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
