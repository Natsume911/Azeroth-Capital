-- Azeroth Capital — the look of the addon's own windows. Every window takes
-- its grounds, edges, letters, icons, buttons and bars from here, and none
-- draws its own, so they read as one thing. Two styles, one switch (the
-- options page, /ac theme):
--
--   Obsidian  the app's look: warm near-black, blocks a shade lighter with
--             round corners and a hair of an edge, letters of the addon's
--             own, gold only on what is chosen, on the one thing to press
--             and on the figure to compare (the default);
--   Classic   closer to the game's own windows: the game's dialog frame and
--             tooltip frame textures, its fonts, its red buttons, the
--             game's yellow for titles.
--
-- What it hands out is live: Th.C's colours (tables) and Th.X's text
-- colours (escapes) are the same objects whatever the style, their values
-- changed in place when it changes, so a file that keeps `local GOLD =
-- Th.C.accent` reads the style of the moment; the letters are font objects
-- of the addon's own, changed in place too. What was drawn with a style (a
-- frame's ground, a texture's colour, a button) is noted when drawn, and
-- drawn again when the style changes; the windows open then draw
-- themselves again (Th.OnChange).
--
-- The round corners, the soft shadow, the line icons and the letters are
-- files of the addon's (Media, made by scripts/gen-addon-media.py). A
-- client that does not have them yet (the addon updated while the game was
-- running: new files are read when the game starts, not on /reload) gets
-- square blocks and the game's letters, never an empty window (Th.Own).

local _, ns = ...
local Th = {}
ns.Theme = Th

local WHITE8 = "Interface\\Buttons\\WHITE8X8"

-- Each style: its colours (r, g, b, a), its text colours (escapes), the
-- backdrops of a window, a card (a block inside a window), a chip (a
-- small switch) and a bar (the next-step bar, on its own on the screen),
-- the texture of its status bars.
Th.STYLES = {
	obsidian = {
		label = { "Obsidian", "Obsidian" },
		colors = {
			accent = { 0.85, 0.72, 0.4, 1 },
			canvas = { 0.063, 0.056, 0.047, 1 },
			surface = { 0.106, 0.095, 0.08, 1 },
			raised = { 0.145, 0.13, 0.11, 1 },
			well = { 0.04, 0.035, 0.029, 1 },
			edge = { 1, 0.94, 0.82, 0.16 },
			hairline = { 1, 0.94, 0.82, 0.09 },
			hover = { 1, 0.94, 0.82, 0.06 },
			chosen = { 0.85, 0.72, 0.4, 0.17 },
			ink = { 0.95, 0.925, 0.875, 1 },
			soft = { 0.725, 0.69, 0.625, 1 },
			idle = { 0.725, 0.69, 0.625, 1 },
			bar = { 0.85, 0.72, 0.4, 1 },
			barCap = { 0.85, 0.72, 0.4, 0.3 },
			barBack = { 1, 0.94, 0.82, 0.08 },
			gain = { 0.235, 0.77, 0.56, 1 },
			loss = { 0.95, 0.41, 0.37, 1 },
		},
		text = {
			accent = "|cffd9b866", gain = "|cff3cc48f", loss = "|cfff2685f", muted = "|cffb3a998", warn = "|cfff0a04b",
			teal = "|cff4fd6c8", violet = "|cffc79bff", white = "|cfff2ecdf",
		},
		-- With the addon's files: round corners (the radius, the soft shadow
		-- of a window); without them the same blocks, square.
		round = {
			window = { r = 10, color = "canvas", border = "edge", shadow = true },
			card = { r = 6, color = "surface", border = "hairline" },
			chip = { r = 6, color = "surface", border = "hairline" },
			well = { r = 6, color = "well", border = "hairline" },
			bar = { r = 10, color = "canvas", border = "edge", shadow = true },
		},
		window = { bg = WHITE8, edge = WHITE8, edgeSize = 1, inset = 0, color = "canvas", border = "edge" },
		card = { bg = WHITE8, edge = WHITE8, edgeSize = 1, inset = 0, color = "surface", border = "hairline" },
		chip = { bg = WHITE8, edge = WHITE8, edgeSize = 1, inset = 0, color = "surface", border = "hairline" },
		well = { bg = WHITE8, edge = WHITE8, edgeSize = 1, inset = 0, color = "well", border = "hairline" },
		bar = { bg = WHITE8, edge = WHITE8, edgeSize = 1, inset = 0, color = "canvas", border = "edge" },
		barTexture = WHITE8,
	},
	classic = {
		label = { "Classico", "Classic" },
		colors = {
			accent = { 1, 0.82, 0, 1 },
			canvas = { 1, 1, 1, 1 },
			surface = { 0.04, 0.04, 0.06, 0.88 },
			edge = { 1, 1, 1, 1 },
			hairline = { 1, 0.82, 0, 0.3 },
			raised = { 0.12, 0.12, 0.15, 0.95 },
			well = { 0, 0, 0, 0.75 },
			hover = { 1, 0.82, 0, 0.1 },
			chosen = { 1, 0.82, 0, 0.25 },
			ink = { 1, 1, 1, 1 },
			soft = { 0.65, 0.65, 0.65, 1 },
			idle = { 0.8, 0.8, 0.8, 1 },
			bar = { 0.1, 0.75, 0.1, 1 },
			barCap = { 0.6, 0.6, 0.6, 0.35 },
			barBack = { 0, 0, 0, 0.6 },
			gain = { 0.1, 1, 0.1, 1 },
			loss = { 1, 0.13, 0.13, 1 },
		},
		text = {
			accent = "|cffffd100", gain = "|cff19ff19", loss = "|cffff2020", muted = "|cff808080", warn = "|cffff8000",
			teal = "|cff4fd6c8", violet = "|cffc79bff", white = "|cffffffff",
		},
		-- The game's dialog frame (the marble ground, the silver border), a
		-- tooltip's frame for the blocks inside it.
		window = { bg = "Interface\\DialogFrame\\UI-DialogBox-Background", edge = "Interface\\DialogFrame\\UI-DialogBox-Border", tile = 32, edgeSize = 24, inset = 6,
			color = "canvas", border = "edge", under = { 0.03, 0.03, 0.04, 0.94 } },
		card = { bg = "Interface\\Tooltips\\UI-Tooltip-Background", edge = "Interface\\Tooltips\\UI-Tooltip-Border", tile = 16, edgeSize = 12, inset = 3,
			color = "surface", border = "cardEdge" },
		chip = { bg = "Interface\\Tooltips\\UI-Tooltip-Background", edge = "Interface\\Tooltips\\UI-Tooltip-Border", tile = 16, edgeSize = 10, inset = 2,
			color = "surface", border = "cardEdge" },
		well = { bg = "Interface\\Tooltips\\UI-Tooltip-Background", edge = "Interface\\Tooltips\\UI-Tooltip-Border", tile = 16, edgeSize = 10, inset = 2,
			color = "well", border = "cardEdge" },
		bar = { bg = "Interface\\Tooltips\\UI-Tooltip-Background", edge = "Interface\\Tooltips\\UI-Tooltip-Border", tile = 16, edgeSize = 16, inset = 4,
			color = "surface", border = "edge" },
		barTexture = "Interface\\TargetingFrame\\UI-StatusBar",
	},
}
Th.STYLES.classic.colors.cardEdge = { 0.7, 0.7, 0.72, 1 }
Th.STYLES.obsidian.colors.cardEdge = { 1, 0.94, 0.82, 0.09 }

-- What each part is written in: the game's own font object in Classic; in
-- Obsidian the addon's letters (Media/Fonts: Text, and Strong for what is
-- to be read first), their size and colour. The addon's are taller than
-- the game's at the same width, so a line of small print reads as normal
-- text does and takes no more room.
Th.TYPE = {
	name = { "GameFontNormalLarge", "Name", 15, "accent" }, -- the addon's name on its window
	title = { "GameFontNormalLarge", "Strong", 16, "ink" }, -- a window's or a page's title
	hero = { "GameFontHighlightLarge", "Strong", 17, "ink" }, -- the one thing to do
	figure = { "GameFontNormalLarge", "Strong", 15, "accent" }, -- the figure to compare
	number = { "GameFontHighlightLarge", "Strong", 18, "ink" }, -- a figure alone in its card
	heading = { "GameFontNormalSmall", "Strong", 12, "ink" }, -- a section's title
	label = { "GameFontNormal", "Strong", 13, "ink" }, -- a word that names something
	normal = { "GameFontHighlight", "Text", 13, "ink" },
	body = { "GameFontHighlightSmall", "Text", 12, "ink" },
	strong = { "GameFontHighlightSmall", "Strong", 12, "ink" },
	muted = { "GameFontDisableSmall", "Text", 12, "soft" },
	small = { "GameFontDisableSmall", "Text", 11, "soft" },
}
-- The game's font object of each part (what a text is made with before it
-- takes the addon's).
Th.FONT = {}
for role, t in pairs(Th.TYPE) do Th.FONT[role] = t[1] end

-- The part a text of the game's font stands for (another file's window
-- asks for its texts by the game's names).
local PARTS = {
	GameFontNormalLarge = "title", GameFontHighlightLarge = "hero", GameFontNormal = "label", GameFontNormalSmall = "heading",
	GameFontHighlight = "normal", GameFontHighlightSmall = "body", GameFontDisable = "muted", GameFontDisableSmall = "muted",
}
local function part(role) return Th.TYPE[role] and role or PARTS[role or ""] or "body" end

-- The live tables: their contents follow the style.
Th.C, Th.X = {}, {}

-- The style chosen: "obsidian" (the default) or "classic".
function Th.Name()
	local s = ns.db and ns.db.settings and ns.db.settings.theme
	return Th.STYLES[s] and s or "obsidian"
end

function Th.Style() return Th.STYLES[Th.Name()] end

-- The style's name in the addon's language.
function Th.Label(name)
	local s = Th.STYLES[name or Th.Name()] or Th.STYLES.obsidian
	return ns.T(s.label[1], s.label[2])
end

-- Th.C and Th.X made the style's, in place.
local function fill()
	local s = Th.Style()
	for k, v in pairs(s.colors) do
		local t = Th.C[k]
		if not t then
			t = {}
			Th.C[k] = t
		end
		t[1], t[2], t[3], t[4] = v[1], v[2], v[3], v[4]
	end
	for k, v in pairs(s.text) do Th.X[k] = v end
end
fill()

-- A colour as an escape, from its name (Th.X), or "".
function Th.Hex(name) return Th.X[name] or "" end

-- The game's font object for a part (Th.FONT), by name: what a text is
-- made with. Th.Text gives it the addon's letters.
function Th.Font(role) return Th.FONT[part(role)] end

-- ------------------------------------------------------ the addon's files

local MEDIA = "Interface\\AddOns\\AzerothCapital\\Media\\"
-- The alphabets the addon's letters do not have: there the game's are used.
local OTHER_LETTERS = { koKR = true, zhCN = true, zhTW = true }

local own
-- Whether the client has the addon's drawing files: asked once, of a
-- letter file (all come together, with the same update).
function Th.Own()
	if own ~= nil then return own end
	own = false
	if type(CreateFont) == "function" then
		local ok, got = pcall(function()
			local probe = CreateFont("AzerothCapitalLetterProbe")
			probe:SetFont(MEDIA .. "Fonts\\Text.ttf", 12, "")
			return (probe:GetFont())
		end)
		own = ok and type(got) == "string" and got:lower():find("azerothcapital", 1, true) ~= nil
	end
	return own
end

-- Whether Obsidian's round look is what is drawn now.
local function round() return Th.Name() == "obsidian" and Th.Own() end

function Th.Media(name) return MEDIA .. name end

-- ------------------------------------------------------------- letters

-- One font object a part, changed in place with the style: every text
-- written in it follows.
local faces = {}
local function dress(role)
	local f, t = faces[role], Th.TYPE[role]
	if not f then return end
	local done = false
	if round() and not OTHER_LETTERS[GetLocale and GetLocale() or ""] then
		done = pcall(function()
			f:SetFont(MEDIA .. "Fonts\\" .. t[2] .. ".ttf", t[3], "")
			-- (No black shadow under them: they are read on the addon's dark
			-- ground, where it only blurs.)
			if f.SetShadowOffset then f:SetShadowOffset(0, 0) end
			if f.SetShadowColor then f:SetShadowColor(0, 0, 0, 0) end
		end)
	end
	if not done and f.CopyFontObject and _G[t[1]] then f:CopyFontObject(_G[t[1]]) end
	-- (Classic: the game's own colours, as copied.)
	if Th.Name() == "obsidian" and f.SetTextColor then
		local c = Th.C[t[4]] or Th.C.ink
		f:SetTextColor(c[1], c[2], c[3])
	end
end

-- The font object of a part, or nil where the client makes none.
function Th.Face(role)
	role = part(role)
	if faces[role] ~= nil then return faces[role] or nil end
	faces[role] = false
	if type(CreateFont) == "function" then
		local ok, f = pcall(CreateFont, "AzerothCapitalLetter" .. role)
		if ok and f then
			faces[role] = f
			dress(role)
		end
	end
	return faces[role] or nil
end

-- A text written as a part (a new one with Th.Text).
function Th.Role(fs, role)
	local face = Th.Face(role)
	if fs and fs.SetFontObject then
		local f = face or _G[Th.Font(role)]
		if f then fs:SetFontObject(f) end
	end
	return fs
end

-- A new text of `parent`'s in a part's letters. `width` (with its
-- justification) for one that must stay inside it: one line, cut by the
-- client with dots.
function Th.Text(parent, role, width, justify, layer)
	local fs = parent:CreateFontString(nil, layer or "OVERLAY", Th.Font(role))
	if Th.Face(role) and fs.SetFontObject then fs:SetFontObject(Th.Face(role)) end
	if width then
		fs:SetWidth(width)
		if fs.SetWordWrap then fs:SetWordWrap(false) end
	end
	if justify then fs:SetJustifyH(justify) end
	return fs
end

-- ------------------------------------------------- grounds, edges, icons

-- What was drawn, to draw again when the style changes (weak keys: a
-- frame the game drops is forgotten).
local surfaces = setmetatable({}, { __mode = "k" })
local tints = setmetatable({}, { __mode = "k" })
local inks = setmetatable({}, { __mode = "k" })
local bars = setmetatable({}, { __mode = "k" })
local icons = setmetatable({}, { __mode = "k" })
local inputs = setmetatable({}, { __mode = "k" })
local checks = setmetatable({}, { __mode = "k" })

-- A white picture of the addon's with round corners of so many pixels
-- (Round10, Ring6…), its corners kept whole at any size.
local function sliced(tex, file, margin)
	tex:SetTexture(MEDIA .. file)
	if tex.SetTextureSliceMargins then tex:SetTextureSliceMargins(margin, margin, margin, margin) end
	if tex.SetTextureSliceMode then tex:SetTextureSliceMode(Enum and Enum.UITextureSliceMode and Enum.UITextureSliceMode.Stretched or 0) end
end

local SHADOW, SHADOW_MARGIN = 20, 30

-- The round ground of a frame, made once: its shadow, its ground, its edge.
local function skin(f)
	local p = rawget(f, "themeSkin")
	if p then return p end
	p = {}
	p.fill = f:CreateTexture(nil, "BACKGROUND", nil, -7)
	p.fill:SetAllPoints(f)
	p.ring = f:CreateTexture(nil, "BACKGROUND", nil, -6)
	p.ring:SetAllPoints(f)
	f.themeSkin = p
	return p
end

local function backdrop(f, role)
	local s = Th.Style()
	local soft = round() and (s.round[role] or s.round.card)
	local p = rawget(f, "themeSkin")
	if soft then
		if f.SetBackdrop then f:SetBackdrop(nil) end
		local u, g = rawget(f, "themeUnder"), rawget(f, "themeGround")
		if u then u:Hide() end
		if g then g:Hide() end
		p = skin(f)
		local r = soft.r
		if p.r ~= r then
			p.r = r
			sliced(p.fill, "Round" .. r, r)
			sliced(p.ring, "Ring" .. r, r)
		end
		if soft.shadow and not p.shadow then
			p.shadow = f:CreateTexture(nil, "BACKGROUND", nil, -8)
			p.shadow:SetPoint("TOPLEFT", f, "TOPLEFT", -SHADOW, SHADOW)
			p.shadow:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", SHADOW, -SHADOW)
			sliced(p.shadow, "Shadow", SHADOW_MARGIN)
			p.shadow:SetVertexColor(0, 0, 0, 1)
		end
		local c, e = Th.C[rawget(f, "themeColor") or soft.color], Th.C[rawget(f, "themeEdge") or soft.border]
		p.fill:SetVertexColor(c[1], c[2], c[3], c[4])
		p.ring:SetVertexColor(e[1], e[2], e[3], e[4])
		p.fill:Show()
		p.ring:Show()
		if p.shadow then if soft.shadow then p.shadow:Show() else p.shadow:Hide() end end
		return
	end
	if p then
		p.fill:Hide()
		p.ring:Hide()
		if p.shadow then p.shadow:Hide() end
	end
	local b = s[role] or s.card
	local bg, border = Th.C[rawget(f, "themeColor") or b.color] or Th.C.surface, Th.C[rawget(f, "themeEdge") or b.border] or Th.C.edge
	if f.SetBackdrop then
		local inset = b.inset or 0
		f:SetBackdrop({ bgFile = b.bg, edgeFile = b.edge, tile = b.tile ~= nil, tileSize = b.tile or 0, edgeSize = b.edgeSize or 1,
			insets = { left = inset, right = inset, top = inset, bottom = inset } })
		f:SetBackdropColor(bg[1], bg[2], bg[3], bg[4])
		f:SetBackdropBorderColor(border[1], border[2], border[3], border[4])
		-- The game's dialog ground lets the world show through: a dark
		-- ground under it, so names behind the window never cross its text.
		local u = rawget(f, "themeUnder")
		if b.under then
			if not u then
				u = f:CreateTexture(nil, "BACKGROUND", nil, -8)
				u:SetPoint("TOPLEFT", f, "TOPLEFT", inset, -inset)
				u:SetPoint("BOTTOMRIGHT", f, "BOTTOMRIGHT", -inset, inset)
				f.themeUnder = u
			end
			u:SetColorTexture(b.under[1], b.under[2], b.under[3], b.under[4])
			u:Show()
		elseif u then
			u:Hide()
		end
	else
		-- Without the backdrop template: a plain ground of the style's colour.
		local t = rawget(f, "themeGround")
		if not t then
			t = f:CreateTexture(nil, "BACKGROUND")
			t:SetAllPoints(f)
			f.themeGround = t
		end
		-- (the Classic window's colour is the texture's own: white, so the
		-- plain ground takes Obsidian's)
		local c = (role == "window" and Th.Name() == "classic") and Th.STYLES.obsidian.colors.canvas or bg
		t:SetColorTexture(c[1], c[2], c[3], c[4])
		t:Show()
	end
end

-- A frame's ground and edge for its part: "window" (a window of the
-- addon's), "card" (a block inside one), "chip" (a small switch), "well"
-- (a place to write in, or a list that scrolls), "bar" (the next-step bar,
-- on its own on the screen).
function Th.Surface(f, role)
	if not f then return f end
	surfaces[f] = role or "card"
	backdrop(f, surfaces[f])
	return f
end

-- A frame's ground or edge in another of the style's colours (the block
-- chosen, the one to look at first), or its part's own again (nil).
function Th.Mark(f, edge, color)
	if not f or (rawget(f, "themeEdge") == edge and rawget(f, "themeColor") == color) then return f end
	f.themeEdge, f.themeColor = edge, color
	if surfaces[f] then backdrop(f, surfaces[f]) end
	return f
end

-- A texture coloured with one of the style's colours (and an alpha of its
-- own, when given).
function Th.Tint(tex, name, alpha)
	if not tex then return tex end
	tints[tex] = { name, alpha }
	local c = Th.C[name] or Th.C.accent
	local r, ring = rawget(tex, "themeRound"), rawget(tex, "themeRing")
	if r and round() then
		if rawget(tex, "themeShape") ~= r then
			tex.themeShape = r
			sliced(tex, (ring and "Ring" or "Round") .. r, r)
		end
		tex:SetVertexColor(c[1], c[2], c[3], alpha or c[4])
	elseif rawget(tex, "themeGlyph") then
		tex:SetVertexColor(c[1], c[2], c[3], alpha or c[4])
	else
		if rawget(tex, "themeShape") then
			-- (A plain colour again: no corners to keep, no colour over it.)
			tex.themeShape = false
			if tex.SetTextureSliceMargins then tex:SetTextureSliceMargins(0, 0, 0, 0) end
			tex:SetVertexColor(1, 1, 1, 1)
		end
		-- (An edge needs the addon's picture of one: none without it.)
		tex:SetColorTexture(c[1], c[2], c[3], ring and 0 or alpha or c[4])
	end
	return tex
end

-- A block of colour inside `parent`, its corners round (`r`: 10, 6, or 3
-- for a thin bar), filling it unless placed: a row's glow, what is chosen.
function Th.Block(parent, layer, name, alpha, r, sub)
	local t = parent:CreateTexture(nil, layer or "BACKGROUND", nil, sub)
	t.themeRound = r or 6
	t:SetAllPoints(parent)
	return Th.Tint(t, name or "surface", alpha)
end

-- A card drawn under a part of a page, by the page itself: its texts and
-- rows stay over it whatever their level. Placed from the page's top left.
function Th.Panel(parent)
	local ground = Th.Block(parent, "BACKGROUND", "surface", nil, 6, -7)
	local edge = parent:CreateTexture(nil, "BACKGROUND", nil, -6)
	edge.themeRound, edge.themeRing = 6, true
	Th.Tint(edge, "hairline")
	edge:SetAllPoints(ground)
	local panel = { ground = ground, edge = edge }
	function panel.Place(_, x, y, w, h)
		ground:ClearAllPoints()
		ground:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y)
		ground:SetSize(math.max(1, w), math.max(1, h))
	end
	function panel.SetShown(_, on)
		if on then ground:Show() edge:Show() else ground:Hide() edge:Hide() end
	end
	return panel
end

-- A row's glow under the mouse.
function Th.Glow(b) return Th.Block(b, "HIGHLIGHT", "hover") end

-- A line one pixel thin.
function Th.Line(parent, layer)
	local t = parent:CreateTexture(nil, layer or "ARTWORK")
	t:SetHeight(1)
	return Th.Tint(t, "hairline")
end

-- A text written in one of the style's colours.
function Th.Ink(fs, name)
	if not fs then return fs end
	inks[fs] = name
	local c = Th.C[name] or Th.C.accent
	fs:SetTextColor(c[1], c[2], c[3])
	return fs
end

-- An item's or a spell's icon: without the game's grey frame around it and
-- with round corners in Obsidian, as the game draws it in Classic.
local function paintIcon(t)
	local on = round()
	if on then t:SetTexCoord(0.08, 0.92, 0.08, 0.92) else t:SetTexCoord(0, 1, 0, 1) end
	local mask = rawget(t, "themeMask")
	if on and not mask then
		local parent = t.GetParent and t:GetParent()
		if parent and parent.CreateMaskTexture and t.AddMaskTexture then
			local ok, m = pcall(parent.CreateMaskTexture, parent)
			if ok and m then
				m:SetTexture(MEDIA .. "IconMask", "CLAMPTOBLACKADDITIVE", "CLAMPTOBLACKADDITIVE")
				m:SetAllPoints(t)
				t:AddMaskTexture(m)
				t.themeMask = m
			end
		end
	elseif mask and not on and t.RemoveMaskTexture then
		t:RemoveMaskTexture(mask)
		t.themeMask = nil
	end
end
function Th.Icon(t)
	if not t then return t end
	icons[t] = true
	paintIcon(t)
	return t
end

-- The addon's own line icons (Media/Icons, 8 to a row, 32 pixels each).
Th.GLYPHS = {
	options = 0, minus = 1, close = 2, sync = 3, search = 4, arrow = 5, tick = 6, coin = 7, clock = 8, rise = 9, fall = 10, bag = 11,
	hammer = 12, list = 13, people = 14, bell = 15, goal = 16, shield = 17, cart = 18, pin = 19, tag = 20, chart = 21, more = 22,
	down = 23, up = 24, mail = 25, chat = 26, lab = 27,
}

-- One of them, `size` wide, in one of the style's colours. nil without the
-- addon's files (what stands for it is the caller's to say).
function Th.Glyph(parent, name, size, colour, layer)
	if not (Th.Own() and Th.GLYPHS[name]) then return nil end
	local t = parent:CreateTexture(nil, layer or "ARTWORK")
	t:SetSize(size or 16, size or 16)
	t.themeGlyph = true
	Th.SetGlyph(t, name)
	return Th.Tint(t, colour or "soft")
end

function Th.SetGlyph(t, name)
	local n = Th.GLYPHS[name]
	if not (t and n) then return t end
	t:SetTexture(MEDIA .. "Icons")
	local x, y = n % 8, math.floor(n / 8)
	t:SetTexCoord(x / 8, (x + 1) / 8, y / 4, (y + 1) / 4)
	return t
end

-- A status bar in the style's texture and colour.
function Th.Bar(bar, name)
	if not bar then return bar end
	bars[bar] = name or "bar"
	if bar.SetStatusBarTexture then bar:SetStatusBarTexture(Th.Style().barTexture) end
	local c = Th.C[bars[bar]] or Th.C.bar
	if bar.SetStatusBarColor then bar:SetStatusBarColor(c[1], c[2], c[3], c[4]) end
	return bar
end

-- How far something is, 0 to 1 (or to its SetMinMaxValues): a thin bar with round ends that fills from
-- the left (a frame with SetValue and GetValue, as a status bar).
function Th.Meter(parent, name)
	local m = CreateFrame("Frame", nil, parent)
	m:SetHeight(6)
	m.back = Th.Block(m, "BACKGROUND", "barBack", nil, 3)
	m.fill = Th.Block(m, "ARTWORK", name or "bar", nil, 3)
	m.fill:ClearAllPoints()
	m.fill:SetPoint("TOPLEFT", m, "TOPLEFT", 0, 0)
	m.fill:SetPoint("BOTTOMLEFT", m, "BOTTOMLEFT", 0, 0)
	m.value, m.top = 0, 1
	local function place(self)
		local w, h = tonumber((self:GetWidth())) or 0, tonumber((self:GetHeight())) or 6
		if self.value > 0 and w > 0 then
			-- (Something is never drawn as nothing.)
			self.fill:SetWidth(math.max(math.min(h, w), w * self.value / self.top))
			self.fill:Show()
		else
			self.fill:Hide()
		end
	end
	-- (From nothing to `top`.)
	function m:SetMinMaxValues(_, top)
		self.top = math.max(1e-9, tonumber(top) or 1)
		self:SetValue(self.value)
	end
	function m:SetValue(v)
		self.value = math.max(0, math.min(self.top, tonumber(v) or 0))
		place(self)
	end
	function m:GetValue() return self.value end
	m:SetScript("OnSizeChanged", place)
	m.fill:Hide()
	return m
end

-- A window comes in over a tenth of a second, instead of at once.
function Th.Fade(f)
	if not (f and f.CreateAnimationGroup) then return f end
	local ok, g = pcall(f.CreateAnimationGroup, f)
	if not (ok and g and g.CreateAnimation) then return f end
	local a = g:CreateAnimation("Alpha")
	if not (a and a.SetFromAlpha) then return f end
	a:SetFromAlpha(0)
	a:SetToAlpha(1)
	a:SetDuration(0.12)
	if a.SetSmoothing then a:SetSmoothing("OUT") end
	f:HookScript("OnShow", function()
		if Th.Name() == "obsidian" then
			g:Stop()
			g:Play()
		end
	end)
	return f
end

-- -------------------------------------------------------------- buttons
-- The addon's own buttons (made with the game's UIPanelButtonTemplate,
-- secure or not; never one of the game's), in the style's look:
--
--   Obsidian  a block a shade lighter than what it lies on, round corners,
--             light letters ("ghost"); the one action of a window filled
--             in gold with dark letters ("primary"); one with nothing under
--             it until the mouse is there ("quiet": the small ones of a
--             window's top). Lighter under the mouse, the letters a pixel
--             down while pressed, dim when disabled.
--   Classic   the game's own red button, as it was made.
--
-- The template stays: its own textures are made transparent, never taken
-- away, so a secure button (a profession opened by the player's click)
-- keeps working as it is. A secure button is never touched in combat: a
-- change of style then reaches it after the fight.
Th.BUTTONS = {
	ghost = {
		ground = { 1, 0.94, 0.82, 0.085 }, pressed = { 1, 0.94, 0.82, 0.04 }, groundOff = { 1, 0.94, 0.82, 0.03 },
		edge = { 1, 0.94, 0.82, 0.13 }, edgeOff = { 1, 0.94, 0.82, 0.05 }, hover = { 1, 0.94, 0.82, 0.09 },
		text = { 0.95, 0.925, 0.875 }, textHover = { 1, 1, 1 }, textOff = { 0.48, 0.455, 0.41 },
	},
	primary = {
		ground = { 0.85, 0.72, 0.4, 1 }, pressed = { 0.74, 0.62, 0.33, 1 }, groundOff = { 0.29, 0.26, 0.19, 1 },
		edge = { 1, 0.9, 0.62, 0.55 }, edgeOff = { 0.4, 0.35, 0.24, 1 }, hover = { 1, 0.97, 0.86, 0.22 },
		text = { 0.09, 0.07, 0.045 }, textHover = { 0.03, 0.02, 0.01 }, textOff = { 0.55, 0.5, 0.4 }, flat = true,
	},
	quiet = {
		ground = { 0, 0, 0, 0 }, pressed = { 1, 0.94, 0.82, 0.04 }, groundOff = { 0, 0, 0, 0 },
		edge = { 0, 0, 0, 0 }, edgeOff = { 0, 0, 0, 0 }, hover = { 1, 0.94, 0.82, 0.1 },
		text = { 0.725, 0.69, 0.625 }, textHover = { 1, 1, 1 }, textOff = { 0.4, 0.38, 0.34 },
	},
}

local buttons = setmetatable({}, { __mode = "k" })
local afterFight = setmetatable({}, { __mode = "k" })

-- The template's own drawing: its three textures (Left, Middle, Right, by
-- key or by name) or its normal, pushed and disabled textures, and its
-- highlight.
local function gameParts(b)
	local out = {}
	local name = b.GetName and b:GetName()
	for _, k in ipairs({ "Left", "Middle", "Right" }) do
		local t = rawget(b, k)
		if type(t) ~= "table" and type(name) == "string" then t = _G[name .. k] end
		if type(t) == "table" and t.SetAlpha then out[#out + 1] = t end
	end
	for _, get in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetDisabledTexture", "GetHighlightTexture" }) do
		local fn = b[get]
		local ok, t = false, nil
		if type(fn) == "function" then ok, t = pcall(fn, b) end
		if ok and type(t) == "table" and t.SetAlpha then out[#out + 1] = t end
	end
	return out
end

-- The text's font in one kind's colour for one state, made once: the
-- button's own font (`base`: the one it was made with, GameFontNormal for
-- the game's template, a small one for a narrow button), recoloured, so a
-- style change never makes a small button's words bigger. With the addon's
-- letters: Strong, a size smaller where the button's own was small.
local fonts = {}
local function fontFor(kind, state, base)
	local name
	if type(base) == "table" and type(base.GetName) == "function" then
		local ok, n = pcall(base.GetName, base)
		name = ok and type(n) == "string" and n or nil
	end
	if not name or name == "GameFontNormal" then base, name = GameFontNormal, nil end
	local key = kind .. state .. (name or "")
	if fonts[key] ~= nil then return fonts[key] or nil end
	local f = false
	if CreateFont and base then
		local ok, made = pcall(CreateFont, "AzerothCapitalButton" .. key)
		if ok and made then
			f = made
			if f.CopyFontObject then f:CopyFontObject(base) end
			if round() and not OTHER_LETTERS[GetLocale and GetLocale() or ""] then
				local small = name and name:find("Small", 1, true)
				pcall(f.SetFont, f, MEDIA .. "Fonts\\Strong.ttf", kind == "primary" and 13 or small and 11 or 12, "")
				if f.SetShadowColor then f:SetShadowColor(0, 0, 0, 0) end
			end
			local c = Th.BUTTONS[kind][state == "up" and "text" or state == "hover" and "textHover" or "textOff"]
			if f.SetTextColor then f:SetTextColor(c[1], c[2], c[3]) end
			-- Dark text on gold: no black shadow under it.
			if Th.BUTTONS[kind].flat and f.SetShadowColor then f:SetShadowColor(0, 0, 0, 0) end
		end
	end
	fonts[key] = f
	return f or nil
end

-- Its ground, edge and glow (the glow in the highlight layer: shown by the
-- game under the mouse), made once, on first being drawn. Without the
-- addon's files: a square ground and four lines.
local function ownParts(b)
	local p = rawget(b, "themeParts")
	if p then return p end
	p = {}
	if Th.Own() then
		p.ground = b:CreateTexture(nil, "BACKGROUND", nil, 1)
		p.ground:SetAllPoints(b)
		sliced(p.ground, "Round6", 6)
		p.ring = b:CreateTexture(nil, "BORDER")
		p.ring:SetAllPoints(b)
		sliced(p.ring, "Ring6", 6)
		p.glow = b:CreateTexture(nil, "HIGHLIGHT")
		p.glow:SetAllPoints(b)
		sliced(p.glow, "Round6", 6)
	else
		p.ground = b:CreateTexture(nil, "BACKGROUND", nil, 1)
		p.ground:SetPoint("TOPLEFT", b, "TOPLEFT", 1, -1)
		p.ground:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -1, 1)
		p.top = b:CreateTexture(nil, "BORDER")
		p.top:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
		p.top:SetPoint("TOPRIGHT", b, "TOPRIGHT", 0, 0)
		p.top:SetHeight(1)
		p.bottom = b:CreateTexture(nil, "BORDER")
		p.bottom:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, 0)
		p.bottom:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
		p.bottom:SetHeight(1)
		p.left = b:CreateTexture(nil, "BORDER")
		p.left:SetPoint("TOPLEFT", b, "TOPLEFT", 0, 0)
		p.left:SetPoint("BOTTOMLEFT", b, "BOTTOMLEFT", 0, 0)
		p.left:SetWidth(1)
		p.right = b:CreateTexture(nil, "BORDER")
		p.right:SetPoint("TOPRIGHT", b, "TOPRIGHT", 0, 0)
		p.right:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", 0, 0)
		p.right:SetWidth(1)
		p.glow = b:CreateTexture(nil, "HIGHLIGHT")
		p.glow:SetPoint("TOPLEFT", b, "TOPLEFT", 1, -1)
		p.glow:SetPoint("BOTTOMRIGHT", b, "BOTTOMRIGHT", -1, 1)
	end
	b.themeParts = p
	return p
end

-- A part in a colour: a round one is white and takes it over, a plain one
-- is the colour.
local function colour(p, k, c)
	local t = p[k]
	if not t then return end
	if p.ring then t:SetVertexColor(c[1], c[2], c[3], c[4] or 1) else t:SetColorTexture(c[1], c[2], c[3], c[4] or 1) end
end

-- Whether a button is enabled (true, or 1 on an older client).
local function enabled(b)
	if not b.IsEnabled then return true end
	local on = b:IsEnabled()
	return on ~= nil and on ~= false and on ~= 0
end

local secure, inFight

-- The ground and edge as the button is now: up, pressed or off (a secure
-- one left as it is in a fight).
local function tone(b)
	if rawget(b, "themeLook") ~= "obsidian" then return end
	if secure(b) and inFight() then return end
	local p, c = rawget(b, "themeParts"), Th.BUTTONS[buttons[b] or "ghost"]
	if not (p and c) then return end
	local on = enabled(b)
	local state = (not on and "off") or (rawget(b, "themePressed") and "pressed") or "up"
	colour(p, "ground", (state == "off" and c.groundOff) or (state == "pressed" and c.pressed) or c.ground)
	for _, k in ipairs({ "ring", "top", "bottom", "left", "right" }) do colour(p, k, on and c.edge or c.edgeOff) end
	local glyph = rawget(b, "themeIcon")
	if glyph then Th.Tint(glyph, state == "off" and "barCap" or "soft") end
	b.themeTone = state
end

function secure(b)
	if rawget(b, "themeSecure") then return true end
	local ok, protected = false, nil
	if b.IsProtected then ok, protected = pcall(b.IsProtected, b) end
	return ok and protected == true
end

function inFight() return InCombatLockdown and InCombatLockdown() and true or false end

-- One button drawn in the style of the moment.
local function paintButton(b)
	local kind = buttons[b]
	if not kind then return end
	if secure(b) and inFight() then
		afterFight[b] = true
		return
	end
	afterFight[b] = nil
	-- The fonts it was made with, to give back in Classic.
	if not rawget(b, "themeFonts") then
		local function get(fn)
			local ok, v = false, nil
			if type(b[fn]) == "function" then ok, v = pcall(b[fn], b) end
			return ok and v or false
		end
		b.themeFonts = { get("GetNormalFontObject"), get("GetHighlightFontObject"), get("GetDisabledFontObject") }
	end
	if Th.Name() == "classic" then
		for _, t in ipairs(gameParts(b)) do t:SetAlpha(1) end
		local p = rawget(b, "themeParts")
		if p then for _, t in pairs(p) do t:Hide() end end
		local f = b.themeFonts
		if f[1] and b.SetNormalFontObject then b:SetNormalFontObject(f[1]) end
		if f[2] and b.SetHighlightFontObject then b:SetHighlightFontObject(f[2]) end
		if f[3] and b.SetDisabledFontObject then b:SetDisabledFontObject(f[3]) end
		if rawget(b, "themeIcon") then Th.Tint(b.themeIcon, "accent") end
		b.themeLook, b.themeTone = "classic", nil
		return
	end
	local p = ownParts(b)
	for _, t in ipairs(gameParts(b)) do t:SetAlpha(0) end
	for _, t in pairs(p) do t:Show() end
	colour(p, "glow", Th.BUTTONS[kind].hover)
	local base = b.themeFonts[1] or nil
	local up, hover, off = fontFor(kind, "up", base), fontFor(kind, "hover", base), fontFor(kind, "off", base)
	if up and b.SetNormalFontObject then b:SetNormalFontObject(up) end
	if hover and b.SetHighlightFontObject then b:SetHighlightFontObject(hover) end
	if off and b.SetDisabledFontObject then b:SetDisabledFontObject(off) end
	if b.SetPushedTextOffset then b:SetPushedTextOffset(0, -1) end
	b.themeLook = "obsidian"
	tone(b)
end

-- A button of the addon's in the style's look: `kind` "primary" (the one
-- action), "quiet" (nothing under it until the mouse is there) or nil
-- (every other); `isSecure` for a secure one (a profession opened by the
-- player's click), also known by the game's own flag. Drawn again when the
-- style changes. Returns the button.
function Th.Button(b, kind, isSecure)
	if not b then return b end
	kind = Th.BUTTONS[kind] and kind or "ghost"
	if isSecure then b.themeSecure = true end
	local first = buttons[b] == nil
	buttons[b] = kind
	b.themeKind = kind
	if first then
		-- Pressed and released, enabled and disabled: its ground follows.
		if b.HookScript then
			pcall(b.HookScript, b, "OnMouseDown", function(self)
				if enabled(self) then
					self.themePressed = true
					tone(self)
				end
			end)
			local release = function(self)
				self.themePressed = nil
				tone(self)
			end
			pcall(b.HookScript, b, "OnMouseUp", release)
			pcall(b.HookScript, b, "OnHide", release)
		end
		if hooksecurefunc then
			for _, m in ipairs({ "Enable", "Disable", "SetEnabled" }) do
				if type(b[m]) == "function" then pcall(hooksecurefunc, b, m, function(self) ns.Safe(tone, self) end) end
			end
		end
	end
	ns.Safe(paintButton, b)
	return b
end

-- A small square button that is an icon (`glyph`, Th.GLYPHS; `word` stands
-- for it without the addon's files), with what it does on hover (`tip`: a
-- function that gives its lines).
function Th.IconButton(parent, glyph, word, size, onClick, tip)
	local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
	b:SetSize(size or 24, size or 24)
	Th.Button(b, "quiet")
	-- (false, not nil: a part a button lacks is never read as there)
	local icon = Th.Glyph(b, glyph, math.floor((size or 24) * 0.68 + 0.5), "soft", "OVERLAY") or false
	b.themeIcon = icon
	if icon then icon:SetPoint("CENTER", b, "CENTER", 0, 0) else b:SetText(word or "") end
	if icon and Th.Name() == "classic" then Th.Tint(icon, "accent") end
	if onClick then b:SetScript("OnClick", function(self, button) ns.Safe(onClick, self, button) end) end
	b:HookScript("OnEnter", function(self)
		if icon and enabled(self) then Th.Tint(icon, "ink") end
		local lines = tip and tip(self)
		if not (lines and GameTooltip) then return end
		GameTooltip:SetOwner(self, "ANCHOR_BOTTOM")
		for i, line in ipairs(lines) do
			if i == 1 then GameTooltip:AddLine(line, 1, 1, 1) else GameTooltip:AddLine(line, 0.8, 0.77, 0.7, true) end
		end
		GameTooltip:Show()
	end)
	b:HookScript("OnLeave", function(self)
		if icon then Th.Tint(icon, Th.Name() == "classic" and "accent" or enabled(self) and "soft" or "barCap") end
		if GameTooltip then GameTooltip:Hide() end
	end)
	return b
end

-- Another icon on one (`word` where there are no icons).
function Th.SetIcon(b, glyph, word)
	local icon = rawget(b, "themeIcon")
	if icon then Th.SetGlyph(icon, glyph) else b:SetText(word or "") end
	return b
end

-- The cross of a window of the addon's, in its top right corner. `onClick`:
-- nil hides the window.
function Th.Close(f, onClick)
	local b = Th.IconButton(f, "close", "×", 22, onClick or function() f:Hide() end, function() return { ns.T("Chiudi", "Close") } end)
	b:SetPoint("TOPRIGHT", f, "TOPRIGHT", -6, -6)
	f.close = b
	return b
end

-- A window of the addon's, empty: its ground, its title in the top left
-- corner and its cross. The caller places it (Windows.lua).
function Th.Window(name, width, height, strata, title)
	local f = CreateFrame("Frame", name, UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	f:SetSize(width, height)
	f:SetFrameStrata(strata or "HIGH")
	Th.Surface(f, "window")
	f.title = Th.Text(f, "label", width - 48, "LEFT")
	f.title:SetPoint("TOPLEFT", f, "TOPLEFT", 14, -11)
	f.title:SetText(title or "")
	Th.Close(f)
	return f
end

-- The buttons left as they were by a fight, drawn now.
function Th.AfterFight()
	for b in pairs(afterFight) do ns.Safe(paintButton, b) end
end

-- ------------------------------------------- chips, boxes, lists

-- A chip: a small switch, gold when chosen. `b.on` is what says chosen,
-- `b.label` its word; Th.Choose turns it on or off.
function Th.Chip(b)
	Th.Surface(b, "chip")
	b.on = Th.Block(b, "BORDER", "chosen")
	b.on:Hide()
	Th.Glow(b)
	b.label = Th.Text(b, "body", nil, "CENTER")
	if b.label.SetWordWrap then b.label:SetWordWrap(false) end
	b.label:SetPoint("CENTER", b, "CENTER", 0, 0)
	return b
end

function Th.Choose(b, on)
	if on then b.on:Show() else b.on:Hide() end
	Th.Ink(b.label, on and "accent" or "idle")
	Th.Mark(b, on and "barCap" or nil)
	return b
end

-- The game's art of a box to write in or to tick, shown in Classic only.
local function gameArt(o, on)
	local name = o.GetName and o:GetName()
	for _, k in ipairs({ "Left", "Middle", "Right", "Mid" }) do
		local t = rawget(o, k)
		if type(t) ~= "table" and type(name) == "string" then t = _G[name .. k] end
		if type(t) == "table" and t.SetAlpha then t:SetAlpha(on and 1 or 0) end
	end
end

-- A box to write in (made with the game's InputBoxTemplate).
local function paintInput(e)
	local on = round()
	gameArt(e, not on)
	local well = rawget(e, "themeWell")
	if on and not well then
		well = CreateFrame("Frame", nil, e)
		well:SetPoint("TOPLEFT", e, "TOPLEFT", -8, 1)
		well:SetPoint("BOTTOMRIGHT", e, "BOTTOMRIGHT", 4, -1)
		local level = e.GetFrameLevel and tonumber((e:GetFrameLevel()))
		if level and well.SetFrameLevel then well:SetFrameLevel(math.max(0, level - 1)) end
		Th.Surface(well, "well")
		e.themeWell = well
	end
	if well then if on then well:Show() else well:Hide() end end
	local face = Th.Face("normal")
	if on and face and e.SetFontObject then
		e:SetFontObject(face)
	elseif not on and e.SetFontObject and rawget(e, "themeFont") then
		e:SetFontObject(e.themeFont)
	end
end
function Th.Input(e)
	if not e then return e end
	if not inputs[e] then
		e.themeFont = _G.ChatFontNormal
		inputs[e] = true
		if e.HookScript then
			pcall(e.HookScript, e, "OnEditFocusGained", function(self) if rawget(self, "themeWell") then Th.Mark(self.themeWell, "barCap") end end)
			pcall(e.HookScript, e, "OnEditFocusLost", function(self) if rawget(self, "themeWell") then Th.Mark(self.themeWell) end end)
		end
	end
	ns.Safe(paintInput, e)
	return e
end

-- A box to search with: a lens, and `words` (what to write in it) in the
-- box itself until something is. Returns the words' text.
function Th.Search(e, words, width)
	Th.Input(e)
	local lens = Th.Glyph(e, "search", 14, "soft")
	if lens then
		lens:SetPoint("LEFT", e, "LEFT", 0, 0)
		if e.SetTextInsets then e:SetTextInsets(20, 4, 0, 0) end
	end
	local hint = Th.Text(e, "muted", width, "LEFT")
	hint:SetPoint("LEFT", e, "LEFT", lens and 20 or 2, 0)
	hint:SetPoint("RIGHT", e, "RIGHT", -4, 0)
	hint:SetText(words)
	local writing = false
	local function show(self)
		if writing or (self:GetText() or "") ~= "" then hint:Hide() else hint:Show() end
	end
	e:HookScript("OnEditFocusGained", function(self) writing = true show(self) end)
	e:HookScript("OnEditFocusLost", function(self) writing = false show(self) end)
	e:HookScript("OnTextChanged", show)
	return hint
end

-- A box to tick (made with the game's UICheckButtonTemplate): a round box,
-- gold with a dark tick when on.
local function paintCheck(c)
	local on = round()
	for _, get in ipairs({ "GetNormalTexture", "GetPushedTexture", "GetHighlightTexture", "GetCheckedTexture", "GetDisabledCheckedTexture" }) do
		local ok, t = false, nil
		if type(c[get]) == "function" then ok, t = pcall(c[get], c) end
		if ok and type(t) == "table" and t.SetAlpha then t:SetAlpha(on and 0 or 1) end
	end
	local p = rawget(c, "themeBox")
	if on and not p then
		p = CreateFrame("Frame", nil, c)
		p:SetSize(16, 16)
		p:SetPoint("CENTER", c, "CENTER", 0, 0)
		if p.EnableMouse then p:EnableMouse(false) end
		Th.Surface(p, "well")
		Th.Mark(p, "edge")
		p.on = Th.Block(p, "ARTWORK", "accent")
		p.tick = Th.Glyph(p, "tick", 14, "canvas", "OVERLAY")
		if p.tick then p.tick:SetPoint("CENTER", p, "CENTER", 0, 0) end
		c.themeBox = p
	end
	if not p then return end
	if on then p:Show() else p:Hide() end
	local ticked = c.GetChecked and c:GetChecked() and true or false
	if ticked then p.on:Show() else p.on:Hide() end
	if p.tick then if ticked then p.tick:Show() else p.tick:Hide() end end
end
function Th.Check(c)
	if not c then return c end
	if not checks[c] then
		checks[c] = true
		if hooksecurefunc and type(c.SetChecked) == "function" then pcall(hooksecurefunc, c, "SetChecked", function(self) ns.Safe(paintCheck, self) end) end
		if c.HookScript then pcall(c.HookScript, c, "OnClick", function(self) ns.Safe(paintCheck, self) end) end
	end
	ns.Safe(paintCheck, c)
	return c
end

-- ------------------------------------------------------------- changing

local listeners = {}
-- `fn()` runs when the style changes (after everything is drawn again).
function Th.OnChange(fn) listeners[#listeners + 1] = fn end

-- Everything drawn with a style, drawn with this one.
function Th.Repaint()
	fill()
	for role in pairs(faces) do ns.Safe(dress, role) end
	for f, role in pairs(surfaces) do ns.Safe(backdrop, f, role) end
	for tex, t in pairs(tints) do ns.Safe(Th.Tint, tex, t[1], t[2]) end
	for fs, name in pairs(inks) do ns.Safe(Th.Ink, fs, name) end
	for bar, name in pairs(bars) do ns.Safe(Th.Bar, bar, name) end
	for t in pairs(icons) do ns.Safe(paintIcon, t) end
	for b in pairs(buttons) do ns.Safe(paintButton, b) end
	for e in pairs(inputs) do ns.Safe(paintInput, e) end
	for c in pairs(checks) do ns.Safe(paintCheck, c) end
end

-- The style chosen: "obsidian" or "classic" (anything else: Obsidian).
-- Returns the style now.
function Th.Set(name)
	if not ns.db then return Th.Name() end
	ns.db.settings.theme = (name == "classic") and "classic" or nil
	Th.Repaint()
	for _, fn in ipairs(listeners) do ns.Safe(fn) end
	return Th.Name()
end

-- One style, then the other.
function Th.Toggle()
	return Th.Set(Th.Name() == "classic" and "obsidian" or "classic")
end

-- /ac theme [classic|obsidian]: the word read in either language; nil for
-- a word it does not know.
local WORDS = { classic = "classic", classico = "classic", classica = "classic", obsidian = "obsidian", ossidiana = "obsidian" }
function Th.Word(word)
	word = tostring(word or ""):lower():gsub("^%s+", ""):gsub("%s+$", "")
	if word == "" then return "toggle" end
	return WORDS[word]
end

-- The saved data is there: the style chosen before.
ns.On("ADDON_LOADED", function(_, name)
	if name == ns.name then Th.Repaint() end
end)
-- A style changed in a fight reaches the secure buttons after it.
ns.On("PLAYER_REGEN_ENABLED", function() Th.AfterFight() end)
