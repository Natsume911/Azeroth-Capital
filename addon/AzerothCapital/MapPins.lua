-- Azeroth Capital — points and routes on the game's own world map.
--
-- When the world map shows a zone, the app's farming route for it is drawn
-- there (numbered nodes and the loop between them, in gold); a zone with no
-- route shows the gathering nodes recorded in it (not beside an addon made
-- to show them: Coexist.lua). Hover a node for its
-- name. The places you used there (trainers, merchants, the auction house,
-- the bank, mailboxes) are shown too, and the rank trainers the path
-- names. A click on any of them is a TomTom waypoint (or the game's pin).
-- The map itself is the game's: nothing here changes it, and the pins sit
-- on a layer of their own over its canvas. `/ac pins` turns them off and
-- on.

local _, ns = ...
local M = {}
ns.MapPins = M

local MAX_PINS = 200
local COLOURS = {
	herb = { 0.4, 0.9, 0.4 }, ore = { 0.95, 0.7, 0.3 }, fish = { 0.4, 0.75, 1 }, manual = { 0.85, 0.72, 0.4 },
	-- Places: white for the trainers, light blue for the rest.
	trainer = { 1, 1, 1 }, merchant = { 0.7, 0.85, 1 }, auction = { 0.7, 0.85, 1 }, bank = { 0.7, 0.85, 1 }, mail = { 0.7, 0.85, 1 },
}

local layer
local pins, lines = {}, {}
M.pins, M.lines = pins, lines

function M.Enabled()
	return not (ns.db and ns.db.settings and ns.db.settings.mapPins == false)
end

-- The places of a map, as pins.
local function placesOn(mapID)
	local out = {}
	for _, p in ipairs(ns.Places and ns.Places.OnMap(mapID) or {}) do
		out[#out + 1] = { x = tonumber(p.x) or 0, y = tonumber(p.y) or 0, name = ns.Places.Describe(p), kind = p.k, place = p }
		if #out >= MAX_PINS then break end
	end
	return out
end

local GATHERED = { herb = true, ore = true, fish = true }

-- What to draw on a map: { points = { { x, y, name, kind } }, loop = bool,
-- places = { { x, y, name, kind, place } } }.
function M.For(mapID)
	mapID = tonumber(mapID)
	if not mapID then return { points = {}, places = {} } end
	local d = ns.AppFile and ns.AppFile()
	for _, r in ipairs(d and type(d.routes) == "table" and d.routes or {}) do
		if tonumber(r.map) == mapID and type(r.points) == "table" and #r.points > 0 then
			local out = {}
			for i, p in ipairs(r.points) do
				if i > MAX_PINS then break end
				out[#out + 1] = { x = tonumber(p[1]) or 0, y = tonumber(p[2]) or 0, name = ns.Plain(tostring(p[3] or "")), kind = "manual", n = i }
			end
			return { points = out, loop = #out > 1, places = placesOn(mapID) }
		end
	end
	local out = {}
	local own = not ns.Coexist or ns.Coexist.OwnNodes()
	for _, p in ipairs(ns.db and type(ns.db.points) == "table" and ns.db.points or {}) do
		-- (Beside GatherMate2 what is gathered is left to it; a mark of the
		-- player's own, /ac mark, it does not know.)
		if type(p) == "table" and tonumber(p.map) == mapID and (own or not GATHERED[p.kind]) then
			out[#out + 1] = { x = tonumber(p.x) or 0, y = tonumber(p.y) or 0, name = ns.Plain(tostring(p.name or "")), kind = p.kind }
			if #out >= MAX_PINS then break end
		end
	end
	return { points = out, places = placesOn(mapID) }
end

local function canvas()
	return WorldMapFrame and WorldMapFrame.ScrollContainer and WorldMapFrame.ScrollContainer.Child
end

local function pin(i)
	local p = pins[i]
	if p then return p end
	p = CreateFrame("Frame", nil, layer)
	p:SetSize(12, 12)
	p.dot = p:CreateTexture(nil, "OVERLAY")
	p.dot:SetAllPoints(p)
	p.dot:SetTexture("Interface\\COMMON\\Indicator-Gray")
	p.label = p:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
	p.label:SetPoint("LEFT", p, "RIGHT", 1, 0)
	if p.EnableMouse then p:EnableMouse(true) end
	p:SetScript("OnEnter", function(self)
		if not (GameTooltip and self.name) then return end
		GameTooltip:SetOwner(self, "ANCHOR_RIGHT")
		GameTooltip:AddLine(self.name, 0.85, 0.72, 0.4)
		GameTooltip:AddLine(string.format("%.1f, %.1f", self.x or 0, self.y or 0), 0.8, 0.8, 0.8)
		if ns.Places then GameTooltip:AddLine(ns.Places.Hint(self.place or { map = self.map, x = self.x, y = self.y, n = self.name }), 0.6, 0.9, 0.6, true) end
		GameTooltip:Show()
	end)
	p:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
	-- A click: the way there.
	p:SetScript("OnMouseUp", function(self)
		if ns.Places then ns.Safe(ns.Places.Go, self.place or { map = self.map, x = self.x, y = self.y, n = self.name }) end
	end)
	pins[i] = p
	return p
end

local function line(i)
	local l = lines[i]
	if l or not (layer and layer.CreateLine) then return l end
	l = layer:CreateLine(nil, "ARTWORK")
	l:SetThickness(2)
	l:SetColorTexture(0.85, 0.72, 0.4, 0.8)
	lines[i] = l
	return l
end

local function hideFrom(list, first)
	for i = first, #list do list[i]:Hide() end
end

function M.Refresh()
	local child = canvas()
	if not child then return end
	if not (M.Enabled() and WorldMapFrame:IsShown()) then
		if layer then layer:Hide() end
		return
	end
	if not layer then
		layer = CreateFrame("Frame", nil, child)
		layer:SetAllPoints(child)
		if layer.SetFrameLevel and child.GetFrameLevel then layer:SetFrameLevel((child:GetFrameLevel() or 0) + 20) end
	end
	layer:Show()
	local mapID = WorldMapFrame.GetMapID and WorldMapFrame:GetMapID()
	local what = M.For(mapID)
	local w, h = child:GetWidth() or 0, child:GetHeight() or 0
	if w <= 0 or h <= 0 then return end
	local at = {}
	for i, p in ipairs(what.points) do
		local f = pin(i)
		f.name, f.x, f.y, f.map, f.place = p.name, p.x, p.y, mapID, false
		local c = COLOURS[p.kind] or COLOURS.manual
		f.dot:SetVertexColor(c[1], c[2], c[3])
		f.label:SetText(p.n and tostring(p.n) or "")
		f:ClearAllPoints()
		at[i] = { p.x / 100 * w, -p.y / 100 * h }
		f.px, f.py = at[i][1], at[i][2]
		f:SetPoint("CENTER", layer, "TOPLEFT", at[i][1], at[i][2])
		f:Show()
	end
	-- The places, after the route's points (no line joins them).
	local n = #what.points
	for _, p in ipairs(what.places or {}) do
		if n >= MAX_PINS * 2 then break end
		n = n + 1
		local f = pin(n)
		f.name, f.x, f.y, f.map, f.place = p.name, p.x, p.y, mapID, p.place
		local c = COLOURS[p.kind] or COLOURS.manual
		f.dot:SetVertexColor(c[1], c[2], c[3])
		f.label:SetText("")
		f:ClearAllPoints()
		f.px, f.py = p.x / 100 * w, -p.y / 100 * h
		f:SetPoint("CENTER", layer, "TOPLEFT", f.px, f.py)
		f:Show()
	end
	hideFrom(pins, n + 1)
	local used = 0
	if what.loop then
		for i = 1, #at do
			local l = line(i)
			if not l then break end
			local nextAt = at[i % #at + 1]
			l:SetStartPoint("TOPLEFT", layer, at[i][1], at[i][2])
			l:SetEndPoint("TOPLEFT", layer, nextAt[1], nextAt[2])
			l:Show()
			used = i
		end
	end
	hideFrom(lines, used + 1)
	M.shown = n
end

function M.Toggle()
	ns.db.settings.mapPins = not M.Enabled()
	M.Refresh()
	return M.Enabled()
end

-- The world map is the game's; it is only listened to.
ns.On("PLAYER_LOGIN", function()
	if not WorldMapFrame then return end
	ns.HookScript(WorldMapFrame, "OnShow", function() ns.Safe(M.Refresh) end)
	if WorldMapFrame.OnMapChanged and hooksecurefunc then
		ns.HookGame(WorldMapFrame, "OnMapChanged", function() ns.Safe(M.Refresh) end)
	end
	local child = canvas()
	if child and child.HookScript then ns.HookScript(child, "OnSizeChanged", function() ns.Safe(M.Refresh) end) end
end)
