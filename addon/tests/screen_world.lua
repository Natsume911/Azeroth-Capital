-- A screen for the tests of where the panels go: the game's windows stand
-- where they are put (left and top, in the units of the interface), and a
-- panel of the addon's where its last anchor says, held by the edges of the
-- screen as the game does (SetClampedToScreen). Not a test itself.

local S = {}

local function shared(f, strata)
	rawset(f, "GetEffectiveScale", function() return UIParent:GetEffectiveScale() end)
	rawset(f, "GetWidth", function(s) return s.w end)
	rawset(f, "GetHeight", function(s) return s.h end)
	rawset(f, "IsVisible", function(s) return s:IsShown() end)
	rawset(f, "GetFrameStrata", function() return strata end)
	rawset(f, "IsForbidden", function() return false end)
	return f
end

-- A screen of so many units; returns the list of what stands on it.
function S.Start(mock, width, height)
	mock.setScreen(width, height, 768 / height)
	UIParent.mockKids = {}
	return UIParent.mockKids
end

-- Puts a window (`mouse` false: it does not take the mouse).
function S.At(f, left, top, width, height, strata, mouse)
	f.L, f.T, f.w, f.h = left, top, width, height
	rawset(f, "GetRect", function(s) return s.L, s.T - s.h, s.w, s.h end)
	rawset(f, "IsMouseEnabled", function() return mouse ~= false end)
	return shared(f, strata or "MEDIUM")
end

local function corner(f, point)
	local l, b, w, h = 0, 0, UIParent:GetWidth(), UIParent:GetHeight()
	if f ~= UIParent then l, b, w, h = f:GetRect() end
	return point:find("RIGHT") and l + w or point:find("LEFT") and l or l + w / 2, point:find("TOP") and b + h or point:find("BOTTOM") and b or b + h / 2
end

-- A panel of the addon's: `moves` counts the places it is given.
function S.Panel(f, width, height)
	f.w, f.h, f.moves = width, height, 0
	rawset(f, "ClearAllPoints", function(s) s.anchor = nil end)
	rawset(f, "SetPoint", function(s, ...) s.anchor, s.moves = { ... }, s.moves + 1 end)
	rawset(f, "GetPoint", function(s) if s.anchor then return unpack(s.anchor) end end)
	rawset(f, "SetHeight", function(s, h) s.h = h end)
	rawset(f, "SetWidth", function(s, w) s.w = w end)
	rawset(f, "SetSize", function(s, w, h) s.w, s.h = w, h end)
	rawset(f, "GetRect", function(s)
		local a = s.anchor
		if not a then return nil end
		local x, y = corner(a[2], a[3])
		x, y = x + (a[4] or 0), y + (a[5] or 0)
		local l = a[1]:find("RIGHT") and x - s.w or a[1]:find("LEFT") and x or x - s.w / 2
		local b = a[1]:find("TOP") and y - s.h or a[1]:find("BOTTOM") and y or y - s.h / 2
		return math.max(0, math.min(l, UIParent:GetWidth() - s.w)), math.max(0, math.min(b, UIParent:GetHeight() - s.h)), s.w, s.h
	end)
	rawset(f, "IsMouseEnabled", function() return true end)
	return shared(f, "HIGH")
end

-- The part of `b` that `a` covers: units of area, and its width and height.
function S.Over(a, b)
	local al, ab, aw, ah = a:GetRect()
	local bl, bb, bw, bh = b:GetRect()
	local w = math.min(al + aw, bl + bw) - math.max(al, bl)
	local h = math.min(ab + ah, bb + bh) - math.max(ab, bb)
	if w <= 0 or h <= 0 then return 0, 0, 0 end
	return w * h, w, h
end

return S
