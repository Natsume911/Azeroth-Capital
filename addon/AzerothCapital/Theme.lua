-- Azeroth Capital — the look of the addon's own windows: the terminal, the
-- welcome card and the next-step bar (Hud.lua) take their colours, fonts and
-- frames from here. Two styles, one switch (the options page, /ac theme):
--
--   Obsidian  the app's look: warm near-black surfaces, a thin gold edge,
--             gold titles (the default);
--   Classic   closer to the game's own windows: the game's dialog frame and
--             tooltip frame textures, the game's yellow for titles.
--
-- What it hands out is live: Th.C's colours (tables) and Th.X's text
-- colours (escapes) are the same objects whatever the style, their values
-- changed in place when it changes, so a file that keeps `local GOLD =
-- Th.C.accent` reads the style of the moment. What was drawn with a style
-- (a frame's backdrop, a texture's colour, a title's colour) is noted when
-- drawn, and drawn again when the style changes; the windows open then
-- draw themselves again (Th.OnChange).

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
			canvas = { 0.055, 0.047, 0.039, 1 },
			surface = { 0.09, 0.078, 0.063, 0.92 },
			edge = { 0.85, 0.72, 0.4, 0.45 },
			hairline = { 0.85, 0.72, 0.4, 0.18 },
			hover = { 0.85, 0.72, 0.4, 0.08 },
			chosen = { 0.85, 0.72, 0.4, 0.22 },
			idle = { 0.62, 0.6, 0.56, 1 },
			bar = { 0.85, 0.72, 0.4, 0.95 },
			barCap = { 0.85, 0.72, 0.4, 0.28 },
			barBack = { 0, 0, 0, 0.55 },
			gain = { 0.25, 0.75, 0.5, 1 },
		},
		text = {
			accent = "|cffd9b866", gain = "|cff3fbf7f", loss = "|cffe0604a", muted = "|cff9d9d9d", warn = "|cffff9933",
			teal = "|cff4fd6c8", violet = "|cffc79bff", white = "|cffffffff",
		},
		window = { bg = WHITE8, edge = WHITE8, edgeSize = 1, inset = 0, color = "canvas", border = "edge" },
		card = { bg = WHITE8, edge = WHITE8, edgeSize = 1, inset = 0, color = "surface", border = "hairline" },
		chip = { bg = WHITE8, edge = WHITE8, edgeSize = 1, inset = 0, color = "surface", border = "edge" },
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
			hover = { 1, 0.82, 0, 0.1 },
			chosen = { 1, 0.82, 0, 0.25 },
			idle = { 0.8, 0.8, 0.8, 1 },
			bar = { 0.1, 0.75, 0.1, 1 },
			barCap = { 0.6, 0.6, 0.6, 0.35 },
			barBack = { 0, 0, 0, 0.6 },
			gain = { 0.1, 1, 0.1, 1 },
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
		bar = { bg = "Interface\\Tooltips\\UI-Tooltip-Background", edge = "Interface\\Tooltips\\UI-Tooltip-Border", tile = 16, edgeSize = 16, inset = 4,
			color = "surface", border = "edge" },
		barTexture = "Interface\\TargetingFrame\\UI-StatusBar",
	},
}
Th.STYLES.classic.colors.cardEdge = { 0.7, 0.7, 0.72, 1 }
Th.STYLES.obsidian.colors.cardEdge = { 0.85, 0.72, 0.4, 0.18 }

-- The fonts each part is written in: the game's own font objects, the
-- same in both styles (the colours change).
Th.FONT = {
	title = "GameFontNormalLarge", hero = "GameFontHighlightLarge", figure = "GameFontNormalLarge", heading = "GameFontNormalSmall",
	normal = "GameFontHighlight", body = "GameFontHighlightSmall", muted = "GameFontDisableSmall", label = "GameFontNormal",
}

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

-- A font object's name for a part (Th.FONT).
function Th.Font(role) return Th.FONT[role] or Th.FONT.body end

-- What was drawn, to draw again when the style changes (weak keys: a
-- frame the game drops is forgotten).
local surfaces = setmetatable({}, { __mode = "k" })
local tints = setmetatable({}, { __mode = "k" })
local inks = setmetatable({}, { __mode = "k" })
local bars = setmetatable({}, { __mode = "k" })

local function backdrop(f, role)
	local s = Th.Style()
	local b = s[role] or s.card
	local bg, border = Th.C[b.color] or Th.C.surface, Th.C[b.border] or Th.C.edge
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
	end
end

-- A frame's ground and edge for its part: "window" (a window of the
-- addon's), "card" (a block inside one), "chip" (a small switch), "bar"
-- (the next-step bar).
function Th.Surface(f, role)
	if not f then return f end
	surfaces[f] = role or "card"
	backdrop(f, surfaces[f])
	return f
end

-- A texture coloured with one of the style's colours (and an alpha of its
-- own, when given).
function Th.Tint(tex, name, alpha)
	if not tex then return tex end
	tints[tex] = { name, alpha }
	local c = Th.C[name] or Th.C.accent
	tex:SetColorTexture(c[1], c[2], c[3], alpha or c[4])
	return tex
end

-- A text written in one of the style's colours.
function Th.Ink(fs, name)
	if not fs then return fs end
	inks[fs] = name
	local c = Th.C[name] or Th.C.accent
	fs:SetTextColor(c[1], c[2], c[3])
	return fs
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

-- ------------------------------------------------------------- changing

local listeners = {}
-- `fn()` runs when the style changes (after everything is drawn again).
function Th.OnChange(fn) listeners[#listeners + 1] = fn end

-- Everything drawn with a style, drawn with this one.
function Th.Repaint()
	fill()
	for f, role in pairs(surfaces) do ns.Safe(backdrop, f, role) end
	for tex, t in pairs(tints) do ns.Safe(Th.Tint, tex, t[1], t[2]) end
	for fs, name in pairs(inks) do ns.Safe(Th.Ink, fs, name) end
	for bar, name in pairs(bars) do ns.Safe(Th.Bar, bar, name) end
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
