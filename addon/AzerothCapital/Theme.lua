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
-- draw themselves again (Th.OnChange). The addon's own buttons too
-- (Th.Button): drawn by the addon in Obsidian, the game's red ones in
-- Classic.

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

-- -------------------------------------------------------------- buttons
-- The addon's own buttons (made with the game's UIPanelButtonTemplate,
-- secure or not; never one of the game's), in the style's look:
--
--   Obsidian  drawn with colour textures, no file: a dark ground, a thin
--             gold edge and gold text ("ghost"); the one action of Today
--             and of the next-step bar filled in muted gold with dark text
--             ("primary"). Brighter under the mouse, darker while pressed,
--             dim when disabled.
--   Classic   the game's own red button, as it was made.
--
-- The template stays: its own textures are made transparent, never taken
-- away, so a secure button (a profession opened by the player's click)
-- keeps working as it is. A secure button is never touched in combat: a
-- change of style then reaches it after the fight.
Th.BUTTONS = {
	ghost = {
		ground = { 0.11, 0.094, 0.075, 0.96 }, pressed = { 0.05, 0.043, 0.035, 1 }, groundOff = { 0.08, 0.07, 0.06, 0.9 },
		edge = { 0.85, 0.72, 0.4, 0.55 }, edgeOff = { 0.85, 0.72, 0.4, 0.18 }, hover = { 0.85, 0.72, 0.4, 0.14 },
		text = { 0.85, 0.72, 0.4 }, textHover = { 1, 0.88, 0.58 }, textOff = { 0.45, 0.43, 0.39 },
	},
	primary = {
		ground = { 0.72, 0.6, 0.34, 1 }, pressed = { 0.58, 0.48, 0.27, 1 }, groundOff = { 0.32, 0.28, 0.2, 1 },
		edge = { 0.92, 0.8, 0.5, 1 }, edgeOff = { 0.4, 0.35, 0.24, 1 }, hover = { 1, 0.95, 0.8, 0.18 },
		text = { 0.09, 0.07, 0.05 }, textHover = { 0.03, 0.02, 0.01 }, textOff = { 0.2, 0.18, 0.14 }, flat = true,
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
-- style change never makes a small button's words bigger.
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
			local c = Th.BUTTONS[kind][state == "up" and "text" or state == "hover" and "textHover" or "textOff"]
			if f.SetTextColor then f:SetTextColor(c[1], c[2], c[3]) end
			-- Dark text on gold: no black shadow under it.
			if Th.BUTTONS[kind].flat and f.SetShadowColor then f:SetShadowColor(0, 0, 0, 0) end
		end
	end
	fonts[key] = f
	return f or nil
end

-- Its ground, edges and glow (the glow in the highlight layer: shown by
-- the game under the mouse), made once, on first being drawn.
local function ownParts(b)
	local p = rawget(b, "themeParts")
	if p then return p end
	p = {}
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
	b.themeParts = p
	return p
end

local function colour(t, c) t:SetColorTexture(c[1], c[2], c[3], c[4] or 1) end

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
	colour(p.ground, (state == "off" and c.groundOff) or (state == "pressed" and c.pressed) or c.ground)
	for _, k in ipairs({ "top", "bottom", "left", "right" }) do colour(p[k], on and c.edge or c.edgeOff) end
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
		b.themeLook, b.themeTone = "classic", nil
		return
	end
	local p = ownParts(b)
	for _, t in ipairs(gameParts(b)) do t:SetAlpha(0) end
	for _, t in pairs(p) do t:Show() end
	colour(p.glow, Th.BUTTONS[kind].hover)
	local base = b.themeFonts[1] or nil
	local up, hover, off = fontFor(kind, "up", base), fontFor(kind, "hover", base), fontFor(kind, "off", base)
	if up and b.SetNormalFontObject then b:SetNormalFontObject(up) end
	if hover and b.SetHighlightFontObject then b:SetHighlightFontObject(hover) end
	if off and b.SetDisabledFontObject then b:SetDisabledFontObject(off) end
	b.themeLook = "obsidian"
	tone(b)
end

-- A button of the addon's in the style's look: `kind` "primary" (the one
-- action) or nil (every other); `isSecure` for a secure one (a profession
-- opened by the player's click), also known by the game's own flag. Drawn
-- again when the style changes. Returns the button.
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

-- The buttons left as they were by a fight, drawn now.
function Th.AfterFight()
	for b in pairs(afterFight) do ns.Safe(paintButton, b) end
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
	for b in pairs(buttons) do ns.Safe(paintButton, b) end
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
