-- A drawing model of the game client's frames: what a window of the addon
-- looks like, worked out without the game. It stands on the tests' fake
-- client (addon/tests/wow_mock.lua) and replaces its widgets with ones that
-- keep their points, sizes, textures, fonts and colours, resolve the layout
-- the way the client does, and write what is on screen as a list of simple
-- drawings (rectangles, pictures, texts) that draw.cjs paints.
--
-- It is a reconstruction, for looking at our own windows while working on
-- them: the game's own art is not here (a plain shape stands in its place)
-- and its font is stood for by a free one, so the pictures are close, not
-- the game's. Never used by the addon, never shipped.

local D = {}

-- ------------------------------------------------------------------ fonts

D.metrics = dofile((arg and arg[0] or ""):match("^(.*[/\\])") and (arg[0]:match("^(.*[/\\])") .. "out/metrics.lua") or "out/metrics.lua")

-- A font file's key in the metrics (what draw.cjs loads).
local function fontKey(file)
	local f = tostring(file or ""):gsub("\\", "/"):lower()
	local base = f:match("([^/]+)$") or f
	base = base:gsub("%.[to]tf$", "")
	if D.metrics[base] then return base end
	if base:find("arial") then return "game-narrow" end
	if base:find("morpheus") or base:find("skurri") then return "game" end
	return "game"
end

local function utf8each(s)
	return s:gmatch("[%z\1-\127\194-\244][\128-\191]*")
end
local function codepoint(c)
	local a, b, d, e = c:byte(1, 4)
	if a < 0x80 then return a end
	if a < 0xE0 then return (a - 0xC0) * 64 + (b - 0x80) end
	if a < 0xF0 then return (a - 0xE0) * 4096 + (b - 0x80) * 64 + (d - 0x80) end
	return (a - 0xF0) * 262144 + (b - 0x80) * 4096 + (d - 0x80) * 64 + (e - 0x80)
end

local function charWidth(key, size, c)
	local m = D.metrics[key]
	local w = m.w[codepoint(c)] or m.w[110] or 0.5
	return w * size
end

-- A text cut in runs: { text, color } or { icon, w, h }, line by line.
-- Escapes: |cAARRGGBB … |r, |T…|t, |H…|h…|h, |n and ||.
local function parse(text)
	local lines, line = {}, {}
	local color
	local buf = {}
	local function flush()
		if #buf > 0 then
			line[#line + 1] = { text = table.concat(buf), color = color }
			buf = {}
		end
	end
	local i, n = 1, #text
	while i <= n do
		local ch = text:sub(i, i)
		if ch == "|" then
			local nx = text:sub(i + 1, i + 1)
			if nx == "c" and text:sub(i + 2, i + 9):match("^%x%x%x%x%x%x%x%x$") then
				flush()
				color = "#" .. text:sub(i + 4, i + 9)
				i = i + 10
			elseif nx == "r" then
				flush()
				color = nil
				i = i + 2
			elseif nx == "T" or nx == "A" then
				local stop = text:find(nx == "T" and "|t" or "|a", i + 2, true)
				if not stop then i = n + 1 break end
				flush()
				local parts = {}
				for part in (text:sub(i + 2, stop - 1) .. ":"):gmatch("(.-):") do parts[#parts + 1] = part end
				line[#line + 1] = { icon = parts[1], h = tonumber(parts[2]) or 0, w = tonumber(parts[3]) or tonumber(parts[2]) or 0 }
				i = stop + 2
			elseif nx == "H" then
				local stop = text:find("|h", i + 2, true)
				i = stop and stop + 2 or n + 1
			elseif nx == "h" then
				i = i + 2
			elseif nx == "n" then
				flush()
				lines[#lines + 1] = line
				line = {}
				i = i + 2
			else
				buf[#buf + 1] = "|"
				i = i + 2
			end
		elseif ch == "\n" then
			flush()
			lines[#lines + 1] = line
			line = {}
			i = i + 1
		else
			local c = text:match("^[%z\1-\127\194-\244][\128-\191]*", i) or ch
			buf[#buf + 1] = c
			i = i + #c
		end
	end
	flush()
	lines[#lines + 1] = line
	return lines
end

local function runWidth(run, key, size)
	if run.icon then return (run.w > 0 and run.w or size) end
	local w = 0
	for c in utf8each(run.text) do w = w + charWidth(key, size, c) end
	return w
end
local function lineWidth(line, key, size)
	local w = 0
	for _, r in ipairs(line) do w = w + runWidth(r, key, size) end
	return w
end

-- One line cut to `width` with «…».
local function cut(line, key, size, width)
	if lineWidth(line, key, size) <= width + 0.01 then return line, false end
	local dots = 3 * charWidth(key, size, ".")
	local out, used = {}, 0
	for _, r in ipairs(line) do
		local w = runWidth(r, key, size)
		if used + w + dots <= width then
			out[#out + 1] = r
			used = used + w
		else
			if r.text then
				local buf = {}
				for c in utf8each(r.text) do
					local cw = charWidth(key, size, c)
					if used + cw + dots > width then break end
					buf[#buf + 1] = c
					used = used + cw
				end
				out[#out + 1] = { text = table.concat(buf) .. "...", color = r.color }
			end
			break
		end
	end
	return out, true
end

-- A line wrapped at its spaces to `width`.
local function wrap(line, key, size, width)
	local out, cur, used = {}, {}, 0
	for _, r in ipairs(line) do
		if r.icon then
			local w = runWidth(r, key, size)
			if used + w > width and used > 0 then
				out[#out + 1] = cur
				cur, used = {}, 0
			end
			cur[#cur + 1] = r
			used = used + w
		else
			for word in r.text:gmatch("%s*%S+%s*$") and r.text:gmatch("%s*%S+") do
				local w = runWidth({ text = word }, key, size)
				if used + w > width and used > 0 then
					out[#out + 1] = cur
					cur, used = {}, 0
					word = word:gsub("^%s+", "")
					w = runWidth({ text = word }, key, size)
				end
				local last = cur[#cur]
				if last and last.text and last.color == r.color then last.text = last.text .. word
				else cur[#cur + 1] = { text = word, color = r.color } end
				used = used + w
			end
			local tail = r.text:match("%S(%s+)$")
			if tail and cur[#cur] and cur[#cur].text then
				cur[#cur].text = cur[#cur].text .. tail
				used = used + runWidth({ text = tail }, key, size)
			end
		end
	end
	out[#out + 1] = cur
	return out
end

-- ------------------------------------------------------------ font objects

local FontMeta = {}
FontMeta.__index = FontMeta
function FontMeta:SetFont(file, size, flags) self.file, self.size, self.flags = file, size, flags return true end
function FontMeta:GetFont() return self.file, self.size, self.flags or "" end
function FontMeta:SetTextColor(r, g, b, a) self.color = { r, g, b, a or 1 } end
function FontMeta:GetTextColor() return unpack(self.color or { 1, 1, 1, 1 }) end
function FontMeta:SetShadowColor(r, g, b, a) self.shadow = { r, g, b, a or 1 } end
function FontMeta:SetShadowOffset(x, y) self.sx, self.sy = x, y end
function FontMeta:CopyFontObject(o)
	if type(o) == "string" then o = _G[o] end
	for _, k in ipairs({ "file", "size", "flags", "color", "shadow", "sx", "sy" }) do self[k] = o[k] end
end
FontMeta.SetFontObject = FontMeta.CopyFontObject
function FontMeta:GetName() return self.name end
function FontMeta:GetObjectType() return "Font" end
function FontMeta:SetJustifyH() end
function FontMeta:SetSpacing(v) self.spacing = v end

function D.font(name, file, size, color, shadow)
	local f = setmetatable({ name = name, file = file, size = size, color = color, shadow = shadow, sx = 1, sy = -1 }, FontMeta)
	_G[name] = f
	return f
end
function CreateFont(name) return D.font(name, "Fonts\\FRIZQT__.TTF", 12, { 1, 1, 1, 1 }) end
function CreateFontFamily(name, members)
	local m = members[1]
	for _, e in ipairs(members) do if e.alphabet == "roman" then m = e end end
	local f = D.font(name, m.file, m.height, { 1, 1, 1, 1 })
	f.flags = m.flags
	return f
end

local FRIZ, ARIAL = "Fonts\\FRIZQT__.TTF", "Fonts\\ARIALN.TTF"
local YELLOW, WHITE, GREY, BLACK = { 1, 0.82, 0, 1 }, { 1, 1, 1, 1 }, { 0.5, 0.5, 0.5, 1 }, { 0, 0, 0, 1 }
for _, e in ipairs({ { "", 12 }, { "Small", 10 }, { "Large", 16 }, { "Huge", 20 }, { "Med1", 13 }, { "Med2", 14 }, { "Med3", 14 } }) do
	D.font("GameFontNormal" .. e[1], FRIZ, e[2], YELLOW, BLACK)
	D.font("GameFontHighlight" .. e[1], FRIZ, e[2], WHITE, BLACK)
	D.font("GameFontDisable" .. e[1], FRIZ, e[2], GREY, BLACK)
	D.font("GameFontGreen" .. e[1], FRIZ, e[2], { 0.1, 1, 0.1, 1 }, BLACK)
	D.font("GameFontRed" .. e[1], FRIZ, e[2], { 1, 0.1, 0.1, 1 }, BLACK)
end
D.font("NumberFontNormal", ARIAL, 14, WHITE, BLACK)
D.font("NumberFontNormalSmall", ARIAL, 12, WHITE, BLACK)
D.font("ChatFontNormal", ARIAL, 14, WHITE, BLACK)
D.font("ChatFontSmall", ARIAL, 12, WHITE, BLACK)
D.font("SystemFont_Shadow_Small", FRIZ, 10, WHITE, BLACK)
D.font("SystemFont_Shadow_Med1", FRIZ, 12, WHITE, BLACK)
D.font("SystemFont_Shadow_Large", FRIZ, 16, WHITE, BLACK)

-- ---------------------------------------------------------------- widgets

-- What each widget is, apart from the table the addon writes its own
-- fields on (a field called `text` never hides the widget's text).
local P = setmetatable({}, { __mode = "k" })
D.P = P
local version = 0
local function touch() version = version + 1 end

local W = {}
local noop = function() end
local meta = { __index = function(_, k) return W[k] or noop end }

local function make(kind, parent, name)
	local o = setmetatable({}, meta)
	P[o] = { kind = kind, parent = parent, children = {}, points = {}, shown = true, alpha = 1, scale = 1, scripts = {}, name = name, enabled = true }
	o.registered = {}
	if parent and P[parent] then
		local c = P[parent].children
		c[#c + 1] = o
	end
	touch()
	return o
end

D.root = make("Frame", nil, "UIParent")
P[D.root].width, P[D.root].height, P[D.root].isRoot = 1365, 768, true

-- Geometry -----------------------------------------------------------------

local function frameOf(o)
	-- The frame whose scale a region is drawn at.
	local p = P[o]
	if p.kind == "Texture" or p.kind == "FontString" or p.kind == "Line" then return p.parent end
	return o
end
local function effScale(o)
	local s = 1
	o = frameOf(o)
	while o do
		s = s * P[o].scale
		o = P[o].parent
	end
	return s
end

local rect
local fontOf, shape

-- The text's own size (its lines cut or wrapped to `width`, in its units).
function shape(o, width)
	local p = P[o]
	if p.shapeAt == version and p.shapeW == width then return p.shape end
	local f = fontOf(o)
	local key = fontKey(f.file)
	local size = f.size
	local text = p.text or ""
	local lines = parse(text)
	local out, cutAny = {}, false
	for _, l in ipairs(lines) do
		if width and p.wrap ~= false then
			for _, w in ipairs(wrap(l, key, size, width)) do out[#out + 1] = w end
		else
			out[#out + 1] = l
		end
	end
	local max = p.maxLines and p.maxLines > 0 and p.maxLines or nil
	local lh = size + (p.spacing or 0)
	if p.height and p.height > 0 and p.wrap ~= false then
		local fit = math.max(1, math.floor((p.height + (p.spacing or 0) + 0.5) / lh))
		max = max and math.min(max, fit) or fit
	end
	if max and #out > max then
		cutAny = true
		for i = #out, max + 1, -1 do out[i] = nil end
		local last = out[max]
		last[#last + 1] = { text = "..." }
	end
	if width then
		for i, l in ipairs(out) do
			local c, was = cut(l, key, size, width)
			out[i] = c
			cutAny = cutAny or was
		end
	end
	local w = 0
	for _, l in ipairs(out) do w = math.max(w, lineWidth(l, key, size)) end
	if text == "" then w = 0 end
	local r = { lines = out, w = w, h = text == "" and size or (#out * size + (#out - 1) * (p.spacing or 0)), key = key, size = size, font = f, cut = cutAny }
	p.shape, p.shapeAt, p.shapeW = r, version, width
	return r
end

function fontOf(o)
	local p = P[o]
	if p.font then return p.font end
	local b = p.fontObject
	if type(b) == "string" then b = _G[b] end
	return b or _G.GameFontNormal
end

local FX = { LEFT = 0, TOPLEFT = 0, BOTTOMLEFT = 0, RIGHT = 1, TOPRIGHT = 1, BOTTOMRIGHT = 1, CENTER = 0.5, TOP = 0.5, BOTTOM = 0.5 }
local FY = { TOP = 1, TOPLEFT = 1, TOPRIGHT = 1, BOTTOM = 0, BOTTOMLEFT = 0, BOTTOMRIGHT = 0, CENTER = 0.5, LEFT = 0.5, RIGHT = 0.5 }

-- A region's rectangle on the screen: left, bottom, width, height (in the
-- screen's units, y up), or nil when it has no place.
function rect(o)
	local p = P[o]
	if p.isRoot then return { 0, 0, p.width, p.height } end
	if p.rectAt == version then return p.rect or nil end
	p.rectAt, p.rect = version, false
	local s = effScale(o)
	local l, r, t, b, cx, cy
	for _, q in ipairs(p.points) do
		local rel = q[2]
		if type(rel) == "string" then rel = _G[rel] end
		rel = rel or p.parent or D.root
		local rr = P[rel] and rect(rel)
		if rr then
			local x = rr[1] + FX[q[3]] * rr[3] + q[4] * s
			local y = rr[2] + FY[q[3]] * rr[4] + q[5] * s
			local fx, fy = FX[q[1]], FY[q[1]]
			if fx == 0 then l = l or x elseif fx == 1 then r = r or x else cx = cx or x end
			if fy == 0 then b = b or y elseif fy == 1 then t = t or y else cy = cy or y end
		end
	end
	if #p.points == 0 then return nil end
	local w, h = (p.width or 0) * s, (p.height or 0) * s
	if l and r then w = r - l end
	if t and b then h = t - b end
	if p.kind == "FontString" then
		local fixed = (l and r) and w / s or (p.width and p.width > 0 and p.width) or nil
		local sh = shape(o, fixed)
		if not fixed then w = sh.w * s end
		if not (t and b) and not (p.height and p.height > 0) then h = sh.h * s end
	end
	if not l then if r then l = r - w elseif cx then l = cx - w / 2 else l = 0 end end
	if not b then if t then b = t - h elseif cy then b = cy - h / 2 else b = 0 end end
	p.rect = { l, b, w, h }
	return p.rect
end
D.rect = rect

-- Regions ------------------------------------------------------------------

local POINTS = FX
function W:SetPoint(point, a, b, c, d)
	local rel, rp, x, y
	if type(a) == "number" or a == nil and b == nil and c == nil then
		rel, rp, x, y = nil, point, tonumber(a) or 0, tonumber(b) or 0
	elseif type(b) == "string" and POINTS[b] then
		rel, rp, x, y = a, b, tonumber(c) or 0, tonumber(d) or 0
	else
		rel, rp, x, y = a, point, tonumber(b) or 0, tonumber(c) or 0
	end
	local pts = P[self].points
	for i, q in ipairs(pts) do if q[1] == point then table.remove(pts, i) break end end
	pts[#pts + 1] = { point, rel, rp, x, y }
	touch()
end
function W:ClearAllPoints() P[self].points = {} touch() end
function W:SetAllPoints(rel)
	rel = type(rel) == "table" and rel or P[self].parent
	P[self].points = { { "TOPLEFT", rel, "TOPLEFT", 0, 0 }, { "BOTTOMRIGHT", rel, "BOTTOMRIGHT", 0, 0 } }
	touch()
end
function W:GetPoint(i)
	local q = P[self].points[i or 1]
	if q then return q[1], q[2], q[3], q[4], q[5] end
end
function W:GetNumPoints() return #P[self].points end
function W:SetSize(w, h) P[self].width, P[self].height = w, h or w touch() if P[self].scripts.OnSizeChanged then P[self].scripts.OnSizeChanged(self, w, h) end end
function W:SetWidth(w) P[self].width = w touch() end
function W:SetHeight(h) P[self].height = h touch() end
function W:GetWidth()
	local r = rect(self)
	if r then return r[3] / effScale(self) end
	if P[self].kind == "FontString" and not P[self].width then return shape(self).w end
	return P[self].width or 0
end
function W:GetHeight()
	local r = rect(self)
	if r then return r[4] / effScale(self) end
	if P[self].kind == "FontString" and not P[self].height then return shape(self, P[self].width).h end
	return P[self].height or 0
end
function W:GetSize() return self:GetWidth(), self:GetHeight() end
function W:GetLeft() local r = rect(self) return r and r[1] / effScale(self) end
function W:GetRight() local r = rect(self) return r and (r[1] + r[3]) / effScale(self) end
function W:GetBottom() local r = rect(self) return r and r[2] / effScale(self) end
function W:GetTop() local r = rect(self) return r and (r[2] + r[4]) / effScale(self) end
function W:GetCenter() local r = rect(self) if r then local s = effScale(self) return (r[1] + r[3] / 2) / s, (r[2] + r[4] / 2) / s end end
function W:GetRect() local r = rect(self) if r then local s = effScale(self) return r[1] / s, r[2] / s, r[3] / s, r[4] / s end end
function W:SetScale(s) P[self].scale = s touch() end
function W:GetScale() return P[self].scale end
function W:GetEffectiveScale() return effScale(self) end
function W:SetAlpha(a) P[self].alpha = a end
function W:GetAlpha() return P[self].alpha end
function W:SetParent(p)
	local old = P[self].parent
	if old then for i, c in ipairs(P[old].children) do if c == self then table.remove(P[old].children, i) break end end end
	P[self].parent = p
	if p then local c = P[p].children c[#c + 1] = self end
	touch()
end
function W:GetParent() return P[self].parent end
function W:GetName() return P[self].name end
function W:GetObjectType() return P[self].kind end
function W:IsObjectType(k) return P[self].kind == k end
-- (A frame's children are its frames; its texts and textures its regions.)
local REGION = { FontString = true, Texture = true, Line = true }
local function under(self, regions)
	local out = {}
	for _, c in ipairs(P[self].children) do if (REGION[P[c].kind] or false) == regions then out[#out + 1] = c end end
	return unpack(out)
end
function W:GetChildren() return under(self, false) end
function W:GetRegions() return under(self, true) end
function W:IsForbidden() return false end
function W:IsProtected() return P[self].secure or false end

local function visible(o)
	while o do
		if not P[o].shown then return false end
		o = P[o].parent
	end
	return true
end
local function run(o, name, ...)
	local fn = P[o].scripts[name]
	if fn then fn(o, ...) end
	for _, h in ipairs(P[o].hooks and P[o].hooks[name] or {}) do h(o, ...) end
end
function W:Show()
	if not P[self].shown then
		P[self].shown = true
		touch()
		run(self, "OnShow")
	end
end
function W:Hide()
	if P[self].shown then
		P[self].shown = false
		touch()
		run(self, "OnHide")
	end
end
function W:SetShown(on) if on then self:Show() else self:Hide() end end
function W:IsShown() return P[self].shown end
function W:IsVisible() return visible(self) end

function W:SetScript(name, fn)
	P[self].scripts[name] = fn
	-- (The fake client's own events are fired on the frame's field.)
	if name == "OnEvent" then rawset(self, "OnEvent", fn) end
end
function W:GetScript(name) return P[self].scripts[name] end
function W:HookScript(name, fn)
	P[self].hooks = P[self].hooks or {}
	P[self].hooks[name] = P[self].hooks[name] or {}
	table.insert(P[self].hooks[name], fn)
end
function W:HasScript() return true end
function W:RegisterEvent(e) self.registered[e] = true end
function W:RegisterUnitEvent(e, ...)
	self.registered[e] = true
	self.units = rawget(self, "units") or {}
	self.units[e] = {}
	for i = 1, select("#", ...) do self.units[e][(select(i, ...))] = true end
end
function W:UnregisterEvent(e) self.registered[e] = nil end
function W:UnregisterAllEvents() self.registered = {} end

function W:SetFrameStrata(s) P[self].strata = s end
function W:GetFrameStrata()
	local o = self
	while o do if P[o].strata then return P[o].strata end o = P[o].parent end
	return "MEDIUM"
end
function W:SetFrameLevel(l) P[self].level = l end
function W:GetFrameLevel()
	local n, o = 0, self
	while o do
		if P[o].level then return P[o].level + n end
		n = n + 1
		o = P[o].parent
	end
	return n
end
function W:Raise() end
function W:SetAttribute(k, v) P[self].attr = P[self].attr or {} P[self].attr[k] = v end
function W:GetAttribute(k) return P[self].attr and P[self].attr[k] end

-- Textures -----------------------------------------------------------------

function W:CreateTexture(name, layer, _, sub)
	local t = make("Texture", self, name)
	P[t].layer, P[t].sub = layer or "ARTWORK", sub or 0
	if name then _G[name] = t end
	return t
end
function W:CreateMaskTexture() return make("Mask", self) end
function W:AddMaskTexture(m) P[self].mask = m end
function W:RemoveMaskTexture() P[self].mask = nil end
function W:CreateLine(name, layer, _, sub)
	local t = make("Line", self, name)
	P[t].layer, P[t].sub = layer or "ARTWORK", sub or 0
	return t
end
function W:SetStartPoint(point, rel, x, y) P[self].from = { point, rel, x or 0, y or 0 } end
function W:SetEndPoint(point, rel, x, y) P[self].to = { point, rel, x or 0, y or 0 } end
function W:SetThickness(v) P[self].thick = v end
function W:SetTexture(tex) P[self].tex, P[self].solid = tex, nil end
function W:GetTexture() return P[self].tex end
function W:SetAtlas(a) P[self].tex, P[self].solid = "atlas:" .. tostring(a), nil end
function W:SetColorTexture(r, g, b, a) P[self].solid, P[self].tex = { r, g, b, a or 1 }, nil end
function W:SetVertexColor(r, g, b, a) P[self].vertex = { r, g, b, a or 1 } end
function W:SetTexCoord(...) P[self].coord = { ... } end
function W:SetBlendMode(m) P[self].blend = m end
function W:SetDesaturated(on) P[self].grey = on end
function W:SetTextureSliceMargins(l, t, r, b) P[self].slice = { l, t, r, b } end
function W:SetTextureSliceMode() end
function W:ClearTextureSlice() P[self].slice = nil end
function W:SetGradient(dir, a, b) P[self].gradient = { dir, { a:GetRGBA() }, { b:GetRGBA() } } end
function W:SetDrawLayer(l, sub) P[self].layer, P[self].sub = l, sub or 0 end
function W:SetRotation(a) P[self].rotation = a end
if not CreateColor then
	function CreateColor(r, g, b, a)
		return { r = r, g = g, b = b, a = a or 1, GetRGBA = function(c) return c.r, c.g, c.b, c.a end, GetRGB = function(c) return c.r, c.g, c.b end }
	end
end

-- Texts --------------------------------------------------------------------

function W:CreateFontString(name, layer, template)
	local t = make("FontString", self, name)
	P[t].layer, P[t].sub, P[t].fontObject = layer or "ARTWORK", 0, template or "GameFontNormal"
	if name then _G[name] = t end
	return t
end
local function textOf(o)
	-- A button's or an edit box's words are its own font string's.
	local p = P[o]
	if p.kind == "FontString" then return o end
	if not p.label then
		p.label = o:CreateFontString(nil, "OVERLAY", p.normalFont or "GameFontNormal")
		if p.kind == "EditBox" then
			P[p.label].points = { { "LEFT", o, "LEFT", p.insetL or 0, 0 }, { "RIGHT", o, "RIGHT", -(p.insetR or 0), 0 } }
			P[p.label].justify, P[p.label].wrap = "LEFT", false
		else
			P[p.label].points = { { "CENTER", o, "CENTER", 0, 0 } }
		end
	end
	return p.label
end
function W:SetText(s)
	local o = textOf(self)
	P[o].text = s ~= nil and tostring(s) or nil
	touch()
	if P[self].kind == "EditBox" then run(self, "OnTextChanged", false) end
end
function W:SetFormattedText(f, ...) self:SetText(string.format(f, ...)) end
function W:GetText()
	local p = P[self]
	if p.kind == "FontString" then return p.text end
	return p.label and P[p.label].text or (p.kind == "EditBox" and "" or nil)
end
function W:GetFontString() return textOf(self) end
function W:SetFontString(fs) P[self].label = fs end
function W:SetFontObject(o)
	if P[self].kind == "FontString" then
		P[self].fontObject, P[self].font = o, nil
	else
		local t = textOf(self)
		P[t].fontObject, P[t].font = o, nil
	end
	touch()
end
function W:GetFontObject() local o = P[textOf(self)].fontObject return type(o) == "string" and _G[o] or o end
function W:SetFont(file, size, flags)
	local t = P[textOf(self)]
	local old = fontOf(textOf(self))
	t.font = setmetatable({ file = file, size = size, flags = flags, color = old.color, shadow = old.shadow, sx = 1, sy = -1 }, FontMeta)
	touch()
	return true
end
function W:GetFont() local f = fontOf(textOf(self)) return f.file, f.size, f.flags or "" end
function W:SetTextColor(r, g, b, a) P[textOf(self)].color = { r, g, b, a or 1 } end
function W:GetTextColor() local t = textOf(self) return unpack(P[t].color or fontOf(t).color or { 1, 1, 1, 1 }) end
function W:SetShadowColor(r, g, b, a) P[textOf(self)].shadow = { r, g, b, a or 1 } end
function W:SetShadowOffset(x, y) P[textOf(self)].sx, P[textOf(self)].sy = x, y end
function W:SetJustifyH(j) P[textOf(self)].justify = j end
function W:SetJustifyV(j) P[textOf(self)].justifyV = j end
function W:GetJustifyH() return P[textOf(self)].justify or "CENTER" end
function W:GetJustifyV() return P[textOf(self)].justifyV or "MIDDLE" end
function W:SetWordWrap(on) P[textOf(self)].wrap = on and true or false touch() end
function W:SetNonSpaceWrap() end
function W:SetMaxLines(n) P[textOf(self)].maxLines = n touch() end
function W:SetSpacing(n) P[textOf(self)].spacing = n touch() end
function W:GetStringWidth()
	local o = textOf(self)
	local p = P[o]
	local r = rect(o)
	local w = p.width and p.width > 0 and p.width or nil
	if not w and r and #p.points > 1 then w = r[3] / effScale(o) end
	-- (Without wrap the client says the whole line's width.)
	return shape(o, p.wrap ~= false and w or nil).w
end
function W:GetUnboundedStringWidth() return shape(textOf(self)).w end
function W:GetStringHeight()
	local o = textOf(self)
	local p = P[o]
	local w = p.width and p.width > 0 and p.width or nil
	local r = rect(o)
	if not w and r and #p.points > 1 then w = r[3] / effScale(o) end
	return shape(o, w).h
end
function W:GetNumLines() return #shape(textOf(self), P[textOf(self)].width).lines end
function W:IsTruncated() local o = textOf(self) return shape(o, P[o].width).cut end
function W:SetTextInsets(l, r) P[self].insetL, P[self].insetR = l, r end

-- Buttons ------------------------------------------------------------------

local function buttonFont(self)
	local p = P[self]
	local f = p.enabled and (p.locked and p.highFont or p.normalFont) or (p.offFont or p.normalFont)
	if p.label and f then P[p.label].fontObject, P[p.label].font = f, nil end
	touch()
end
function W:SetNormalFontObject(f) P[self].normalFont = f textOf(self) buttonFont(self) end
function W:SetHighlightFontObject(f) P[self].highFont = f end
function W:SetDisabledFontObject(f) P[self].offFont = f buttonFont(self) end
function W:GetNormalFontObject() return P[self].normalFont end
function W:GetHighlightFontObject() return P[self].highFont end
function W:GetDisabledFontObject() return P[self].offFont end
function W:Enable() P[self].enabled = true buttonFont(self) end
function W:Disable() P[self].enabled = false buttonFont(self) end
function W:SetEnabled(on) if on then self:Enable() else self:Disable() end end
function W:IsEnabled() return P[self].enabled end
local function stateTexture(key, layer)
	return function(self, t)
		if type(t) == "table" and P[t] then P[self][key] = t return end
		local tex = P[self][key]
		if not tex then
			tex = self:CreateTexture(nil, layer)
			tex:SetAllPoints(self)
			P[self][key] = tex
		end
		tex:SetTexture(t)
	end
end
W.SetNormalTexture = stateTexture("normalTex", "ARTWORK")
W.SetPushedTexture = stateTexture("pushedTex", "PUSHED")
W.SetHighlightTexture = stateTexture("highTex", "HIGHLIGHT")
W.SetDisabledTexture = stateTexture("offTex", "DISABLED")
W.SetCheckedTexture = stateTexture("checkedTex", "CHECKED")
function W:GetNormalTexture() return P[self].normalTex end
function W:GetPushedTexture() return P[self].pushedTex end
function W:GetHighlightTexture() return P[self].highTex end
function W:GetDisabledTexture() return P[self].offTex end
function W:SetChecked(on) P[self].checked = on and true or false end
function W:GetChecked() return P[self].checked or false end
function W:LockHighlight() P[self].locked = true end
function W:UnlockHighlight() P[self].locked = nil end
function W:Click(button) if P[self].enabled then run(self, "OnClick", button or "LeftButton") run(self, "PostClick", button or "LeftButton") end end
-- The mouse over a widget (its highlight layer drawn).
function D.hover(o) P[o].hover = true run(o, "OnEnter") if P[o].highFont and P[o].label then P[P[o].label].fontObject = P[o].highFont touch() end end

-- Bars, sliders, scrolling, boxes ------------------------------------------

function W:SetMinMaxValues(a, b) P[self].min, P[self].max = a, b end
function W:GetMinMaxValues() return P[self].min or 0, P[self].max or 1 end
function W:SetValue(v) P[self].value = v run(self, "OnValueChanged", v) end
function W:GetValue() return P[self].value or 0 end
function W:SetStatusBarTexture(t) P[self].barTex = t end
function W:SetStatusBarColor(r, g, b, a) P[self].barColor = { r, g, b, a or 1 } end
function W:GetStatusBarTexture()
	local p = P[self]
	if not p.fill then
		p.fill = self:CreateTexture(nil, "ARTWORK")
		P[p.fill].isFill = true
	end
	return p.fill
end
function W:SetScrollChild(c)
	P[self].scrollChild = c
	c:SetParent(self)
	if #P[c].points == 0 then P[c].points = { { "TOPLEFT", self, "TOPLEFT", 0, 0 } } touch() end
end
function W:GetScrollChild() return P[self].scrollChild end
function W:SetVerticalScroll(v)
	P[self].scroll = v
	local c = P[self].scrollChild
	if c then P[c].points = { { "TOPLEFT", self, "TOPLEFT", 0, v } } touch() end
end
function W:GetVerticalScroll() return P[self].scroll or 0 end
function W:GetVerticalScrollRange()
	local c = P[self].scrollChild
	return c and math.max(0, c:GetHeight() - self:GetHeight()) or 0
end
function W:SetClipsChildren(on) P[self].clip = on end
function W:SetNumber(n) self:SetText(tostring(n)) end
function W:GetNumber() return tonumber(self:GetText()) or 0 end
function W:SetBackdrop(b) P[self].backdrop = b if b then P[self].bg, P[self].edge = { 1, 1, 1, 1 }, { 1, 1, 1, 1 } end end
function W:GetBackdrop() return P[self].backdrop end
function W:SetBackdropColor(r, g, b, a) P[self].bg = { r, g, b, a or 1 } end
function W:SetBackdropBorderColor(r, g, b, a) P[self].edge = { r, g, b, a or 1 } end
function W:GetBackdropColor() return unpack(P[self].bg or { 1, 1, 1, 1 }) end
-- (A scrolling message frame: its last lines, written as one text.)
function W:AddMessage(m, r, g, b)
	local p = P[self]
	p.messages = p.messages or {}
	p.messages[#p.messages + 1] = { m, r, g, b }
end
function W:Clear() P[self].messages = {} end
function W:CreateAnimationGroup()
	local g = make("AnimationGroup", self)
	return g
end
function W:CreateAnimation() return make("Animation", self) end

-- Creating -----------------------------------------------------------------

local TEMPLATES = {}
TEMPLATES.UIPanelButtonTemplate = function(f)
	local p = P[f]
	p.height = p.height or 22
	p.width = p.width or 80
	for _, k in ipairs({ "Left", "Middle", "Right" }) do
		local t = f:CreateTexture(nil, "BACKGROUND")
		P[t].tex = "game:red-button-" .. k:lower()
		f[k] = t
	end
	P[f.Left].points = { { "TOPLEFT", f, "TOPLEFT", 0, 0 }, { "BOTTOMLEFT", f, "BOTTOMLEFT", 0, 0 } }
	P[f.Left].width = 12
	P[f.Right].points = { { "TOPRIGHT", f, "TOPRIGHT", 0, 0 }, { "BOTTOMRIGHT", f, "BOTTOMRIGHT", 0, 0 } }
	P[f.Right].width = 12
	P[f.Middle].points = { { "TOPLEFT", f.Left, "TOPRIGHT", 0, 0 }, { "BOTTOMRIGHT", f.Right, "BOTTOMLEFT", 0, 0 } }
	p.normalFont, p.highFont, p.offFont = GameFontNormal, GameFontHighlight, GameFontDisable
end
TEMPLATES.UIPanelCloseButton = function(f)
	P[f].width, P[f].height = P[f].width or 32, P[f].height or 32
	f:SetNormalTexture("game:close")
end
TEMPLATES.UICheckButtonTemplate = function(f)
	P[f].width, P[f].height = P[f].width or 32, P[f].height or 32
	f:SetNormalTexture("game:check")
	f:SetCheckedTexture("game:checked")
	f.Text = f:CreateFontString(nil, "ARTWORK", "GameFontNormalSmall")
	f.text = f.Text
	P[f.Text].points = { { "LEFT", f, "RIGHT", 0, 0 } }
end
TEMPLATES.InputBoxTemplate = function(f)
	local t = f:CreateTexture(nil, "BACKGROUND")
	P[t].tex = "game:input"
	P[t].points = { { "TOPLEFT", f, "TOPLEFT", -5, 0 }, { "BOTTOMRIGHT", f, "BOTTOMRIGHT", 5, 0 } }
	P[f].normalFont = ChatFontNormal
	f.Middle = t
end
TEMPLATES.BasicFrameTemplate = function(f)
	local t = f:CreateTexture(nil, "BACKGROUND")
	P[t].tex = "game:window"
	t:SetAllPoints(f)
	f.TitleText = f:CreateFontString(nil, "OVERLAY", "GameFontNormal")
	P[f.TitleText].points = { { "TOP", f, "TOP", 0, -5 } }
	f.CloseButton = CreateFrame("Button", nil, f, "UIPanelCloseButton")
	P[f.CloseButton].points = { { "TOPRIGHT", f, "TOPRIGHT", 4, 4 } }
end
TEMPLATES.UIPanelScrollFrameTemplate = function(f)
	f.ScrollBar = CreateFrame("Slider", nil, f)
	P[f.ScrollBar].points = { { "TOPLEFT", f, "TOPRIGHT", 6, -16 }, { "BOTTOMLEFT", f, "BOTTOMRIGHT", 6, 16 } }
	P[f.ScrollBar].width = 16
	local t = f.ScrollBar:CreateTexture(nil, "BACKGROUND")
	P[t].tex = "game:scrollbar"
	t:SetAllPoints(f.ScrollBar)
end
TEMPLATES.SecureActionButtonTemplate = function(f) P[f].secure = true end
TEMPLATES.BackdropTemplate = noop

function D.install(mock)
	mock.widget = function() return make("Frame", nil) end
	CreateFrame = function(kind, name, parent, template)
		local f = make(kind or "Frame", parent, name)
		mock.frames[#mock.frames + 1] = f
		if name then _G[name] = f end
		for t in tostring(template or ""):gmatch("[^,%s]+") do
			if TEMPLATES[t] then TEMPLATES[t](f) end
		end
		if not (template or ""):find("BackdropTemplate") then
			-- (Without the template a frame has no backdrop: nil, as the game's.)
			rawset(f, "SetBackdrop", false)
		end
		return f
	end
	UIParent = D.root
	_G.WorldFrame = D.root
	GameTooltip = CreateFrame("GameTooltip", "GameTooltip", UIParent)
	GameTooltip:Hide()
	D.tip = {}
	GameTooltip.SetOwner = function(self, o, anchor) D.tip = { owner = o, anchor = anchor, lines = {} } end
	GameTooltip.AddLine = function(_, t, r, g, b, w) if D.tip.lines then table.insert(D.tip.lines, { t, r = r, g = g, b = b, wrap = w }) end end
	GameTooltip.AddDoubleLine = function(_, l, r2) if D.tip.lines then table.insert(D.tip.lines, { l, r2 }) end end
	GameTooltip.SetText = GameTooltip.AddLine
	GetPhysicalScreenSize = function() return 1920, 1080 end
	C_Item = C_Item or {}
	C_Item.GetItemIconByID = function(id) return "icon:" .. tostring(id) end
	GetItemIcon = C_Item.GetItemIconByID
end

-- ---------------------------------------------------------------- drawing

local STRATA = { WORLD = 0, BACKGROUND = 1, LOW = 2, MEDIUM = 3, HIGH = 4, DIALOG = 5, FULLSCREEN = 6, FULLSCREEN_DIALOG = 7, TOOLTIP = 8 }
local LAYER = { BACKGROUND = 0, BORDER = 1, ARTWORK = 2, OVERLAY = 3, HIGHLIGHT = 4 }

local function j(v)
	local t = type(v)
	if t == "nil" then return "null" end
	if t == "boolean" then return v and "true" or "false" end
	if t == "number" then if v ~= v or v == math.huge or v == -math.huge then return "0" end return string.format("%.4f", v):gsub("%.?0+$", "") end
	if t == "string" then
		return '"' .. v:gsub('[%c"\\]', function(c) return string.format("\\u%04x", c:byte()) end) .. '"'
	end
	local out = {}
	if #v > 0 or next(v) == nil then
		for i, e in ipairs(v) do out[i] = (j(e)) end
		return "[" .. table.concat(out, ",") .. "]"
	end
	for k, e in pairs(v) do out[#out + 1] = '"' .. k .. '":' .. (j(e)) end
	return "{" .. table.concat(out, ",") .. "}"
end

local function alphaOf(o)
	local a = 1
	while o do
		a = a * P[o].alpha
		o = P[o].parent
	end
	return a
end

-- What is on screen under `top`, in the order it is painted.
function D.dump(top)
	local ops = {}
	local frames = {}
	local order = 0
	local function walk(o, clip)
		local p = P[o]
		if not p.shown then return end
		order = order + 1
		frames[#frames + 1] = { o = o, strata = STRATA[o:GetFrameStrata()] or 3, level = o:GetFrameLevel(), order = order, clip = clip }
		local inner = clip
		if (p.kind == "ScrollFrame" or p.clip) then inner = rect(o) or clip end
		for _, c in ipairs(p.children) do
			local k = P[c].kind
			if k ~= "Texture" and k ~= "FontString" and k ~= "Line" and k ~= "Mask" and k ~= "AnimationGroup" and k ~= "Animation" then walk(c, inner) end
		end
	end
	walk(top, nil)
	table.sort(frames, function(a, b)
		if a.strata ~= b.strata then return a.strata < b.strata end
		if a.level ~= b.level then return a.level < b.level end
		return a.order < b.order
	end)
	local function add(op, e, o)
		op.clip = e.clip
		op.alpha = alphaOf(o)
		ops[#ops + 1] = op
	end
	for _, e in ipairs(frames) do
		local o, p = e.o, P[e.o]
		local r = rect(o)
		local s = effScale(o)
		if r and p.backdrop then
			add({ k = "backdrop", r = r, s = s, b = { bg = p.backdrop.bgFile or "", edge = p.backdrop.edgeFile or "", size = p.backdrop.edgeSize or 1,
				inset = p.backdrop.insets and p.backdrop.insets.left or 0 }, bg = p.bg, ec = p.edge }, e, o)
		end
		if r and p.barTex and p.value then
			local lo, hi = p.min or 0, p.max or 1
			local f = hi > lo and math.max(0, math.min(1, (p.value - lo) / (hi - lo))) or 0
			p.fillRect = { r[1], r[2], r[3] * f, r[4] }
			add({ k = "tex", r = p.fillRect, s = s, tex = p.barTex, v = p.barColor or { 1, 1, 1, 1 } }, e, o)
		end
		local regions = {}
		for i, c in ipairs(p.children) do
			local q = P[c]
			if (q.kind == "Texture" or q.kind == "FontString" or q.kind == "Line") and q.shown and not q.isFill then
				local on = true
				if q.layer == "HIGHLIGHT" then on = p.hover or p.locked end
				if q.layer == "PUSHED" then on = false end
				if q.layer == "DISABLED" then on = not p.enabled end
				if q.layer == "CHECKED" then on = p.checked end
				if on then regions[#regions + 1] = { c, (LAYER[q.layer] or 2) * 100 + (q.sub or 0) + (q.kind == "FontString" and 0.5 or 0), i } end
			end
		end
		table.sort(regions, function(a, b) if a[2] ~= b[2] then return a[2] < b[2] end return a[3] < b[3] end)
		for _, g in ipairs(regions) do
			local c = g[1]
			local q = P[c]
			if q.kind == "Line" and q.from and q.to then
				local a, b = rect(q.from[2] or o), rect(q.to[2] or o)
				if a and b then
					add({ k = "line", x1 = a[1] + FX[q.from[1]] * a[3] + q.from[3] * s, y1 = a[2] + FY[q.from[1]] * a[4] + q.from[4] * s,
						x2 = b[1] + FX[q.to[1]] * b[3] + q.to[3] * s, y2 = b[2] + FY[q.to[1]] * b[4] + q.to[4] * s, t = (q.thick or 1) * s, v = q.solid or q.vertex }, e, c)
				end
			elseif q.kind == "Texture" then
				local cr = rect(c)
				if cr and (q.tex or q.solid) and cr[3] > 0 and cr[4] > 0 then
					add({ k = "tex", r = cr, s = s, tex = q.tex and tostring(q.tex) or nil, solid = q.solid, v = q.vertex, coord = q.coord, slice = q.slice, grey = q.grey, blend = q.blend, gradient = q.gradient, rot = q.rotation, round = q.mask and 11 / 64 or nil }, e, c)
				end
			elseif q.kind == "FontString" and q.text and q.text ~= "" then
				local cr = rect(c)
				if cr then
					local fixed = (q.width and q.width > 0) or #q.points > 1
					local sh = shape(c, fixed and cr[3] / s or nil)
					add({ k = "text", r = cr, s = s, key = sh.key, size = sh.size, lines = sh.lines, h = sh.h, sp = q.spacing or 0,
						jh = q.justify or "CENTER", jv = q.justifyV or "MIDDLE", c = q.color or sh.font.color or { 1, 1, 1, 1 },
						shadow = q.shadow or sh.font.shadow, sx = q.sx or sh.font.sx or 0, sy = q.sy or sh.font.sy or 0, flags = sh.font.flags or "", cut = sh.cut or nil }, e, c)
				end
			end
		end
		if p.messages and r then
			local lines = {}
			for i = math.max(1, #p.messages - math.floor(r[4] / s / 14)), #p.messages do lines[#lines + 1] = p.messages[i][1] end
			add({ k = "messages", r = r, s = s, lines = lines }, e, o)
		end
	end
	return ops
end

function D.write(path, top, margin, scene)
	local r = rect(top)
	margin = margin or 16
	local out = assert(io.open(path, "w"))
	out:write((j({ name = scene or "", view = { r[1] - margin, r[2] - margin, r[3] + 2 * margin, r[4] + 2 * margin }, ops = D.dump(top) })))
	out:close()
end

-- Every text on screen that the client would cut: { text, width given,
-- width needed }.
function D.cuts(top)
	local out = {}
	local function walk(o)
		if not P[o].shown then return end
		for _, c in ipairs(P[o].children) do
			local q = P[c]
			if q.kind == "FontString" and q.shown and q.text and q.text ~= "" then
				local r = rect(c)
				if r then
					local fixed = (q.width and q.width > 0) or #q.points > 1
					local w = r[3] / effScale(c)
					if fixed and shape(c, w).cut then out[#out + 1] = { q.text, w, shape(c).w } end
				end
			elseif q.kind ~= "Texture" and q.kind ~= "Line" then walk(c) end
		end
	end
	walk(top)
	return out
end

return D
