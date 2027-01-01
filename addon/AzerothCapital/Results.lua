-- Azeroth Capital — what a command answers, in a window instead of the
-- chat, where Trade buries it among a hundred thousand lines.
--
-- A command runs with the addon's chat lines caught (ns.Print and the
-- game's print, for that call only: the game's print handler where the
-- client has one), so no command had to be rewritten. What it said is a
-- result: a title, the time, its lines, the last ten kept with back and
-- forward. Lines that read as a table (a name — then parts · split · like
-- this, or «key: value» under a heading: prices, rivals, farm spots,
-- status, the vendor scan's numbers, the help) are set in columns, by the
-- width the font gives each cell. The terminal's Commands tab shows it
-- (Terminal.lua); in combat, where the terminal stays closed, a small
-- window of its own does. Copy gives the text without the game's colour
-- codes; A− / A+ change its size, remembered.

local _, ns = ...
local R = { history = {}, index = 0, viewers = {} }
ns.Results = R

-- The last results kept, and the lines from which a typed command's
-- answer goes to the window rather than the chat.
R.KEEP = 10
R.LONG = 3
R.SIZE_MIN, R.SIZE_MAX, R.SIZE_DEFAULT = 9, 20, 12

local GOLD_TEXT, RED, GREY = "|cffd9b866", "|cfff2685f", "|cffb3a998"
local DOT, DASH = " · ", " — "

-- ------------------------------------------------------------- text

-- Characters, not bytes (accents are two bytes in UTF-8).
function R.Chars(s)
	return select(2, tostring(s or ""):gsub("[^\128-\191]", ""))
end

-- The text without the game's escape codes: colours, links (their words
-- stay), textures; an escaped bar is a bar again. What Copy gives.
function R.Plain(s)
	s = tostring(s or "")
	s = s:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")
	s = s:gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", ""):gsub("|A.-|a", "")
	return (s:gsub("||", "|"))
end

local function trim(s) return (tostring(s or ""):gsub("^%s+", ""):gsub("%s+$", "")) end

local function split(text, sep)
	local out, start = {}, 1
	while true do
		local i, j = text:find(sep, start, true)
		if not i then
			out[#out + 1] = trim(text:sub(start))
			break
		end
		out[#out + 1] = trim(text:sub(start, i - 1))
		start = j + 1
	end
	return out
end

-- The cells of a line that reads as a row of a table, and whether it was
-- indented; nil for a sentence. «Name — the rest», then the parts split
-- by « · »; an indented «key: value» (status) when the key is short and is
-- neither a command nor a link.
function R.Cells(text)
	text = tostring(text or "")
	local indent, body = text:match("^(%s*)(.-)%s*$")
	if not body or body == "" then return nil end
	local cells
	local dash = body:find(DASH, 1, true)
	if dash then
		cells = { trim(body:sub(1, dash - 1)) }
		for _, c in ipairs(split(body:sub(dash + #DASH), DOT)) do cells[#cells + 1] = c end
	else
		cells = split(body, DOT)
		if #cells == 1 and indent ~= "" then
			local key, value = body:match("^([^:|/]+):%s+(.+)$")
			if key and R.Chars(key) <= 24 then cells = { key .. ":", value } end
		end
	end
	for _, c in ipairs(cells) do
		if c == "" then return nil end
	end
	if #cells < 2 then return nil end
	return cells, indent ~= ""
end

-- A result's lines as the window lays them out: a lead (the first line
-- said under the addon's name, when it introduces the rest), rows of a
-- table, sentences. Each { kind, text } or { kind = "row", cells, indent }.
function R.Shape(result)
	local out = {}
	local lines = type(result) == "table" and result.lines or {}
	local indented = false
	for i = 2, #lines do
		if tostring(lines[i].text):match("^%s") then indented = true end
	end
	for i, l in ipairs(lines) do
		local text = tostring(l.text or "")
		local lead = i == 1 and l.head and #lines > 1 and (R.Plain(text):match(":%s*$") ~= nil or indented)
		local cells, indent
		if not lead then cells, indent = R.Cells(text) end
		if cells then
			out[#out + 1] = { kind = "row", cells = cells, indent = indent }
		else
			out[#out + 1] = { kind = lead and "lead" or "line", text = text, error = l.error }
		end
	end
	return out
end

-- Gains in gold: «+1g 20s», «+54c», in a text with no colour of its own
-- (a coloured one already says what it means).
local function gains(s)
	s = tostring(s or "")
	if s:find("|c", 1, true) then return s end
	local out, pos = {}, 1
	while true do
		local i, j = s:find("%+%d+[gsc]", pos)
		if not i then break end
		-- The amount goes on while « 20s», « 5c» follow.
		local k = j
		while true do
			local _, b = s:find("^ %d+[gsc]", k + 1)
			if not b then break end
			k = b
		end
		-- Part of a longer word («+5cm») is no amount.
		if s:sub(k + 1, k + 1):match("%w") then
			out[#out + 1] = s:sub(pos, k)
		else
			out[#out + 1] = s:sub(pos, i - 1) .. GOLD_TEXT .. s:sub(i, k) .. "|r"
		end
		pos = k + 1
	end
	out[#out + 1] = s:sub(pos)
	return table.concat(out)
end
R.Gains = gains

-- A problem in red: an error caught, how to use a command typed wrong.
local function problem(text)
	local p = R.Plain(text)
	return p:find("^%s*Uso:") ~= nil or p:find("^%s*Usage:") ~= nil
end

-- The lines laid out: the rows of the table padded with spaces so their
-- columns start together (one set of columns for the whole result: the
-- help's headings break no alignment). `measure(plain)` gives a text's
-- width, `space` a space's, `cap` the widest a cell may be and still set
-- its column (a longer one just pushes its own row on). `paint`: the
-- window's colours (gold gains, red problems); without it the plain text,
-- for Copy.
function R.Lay(shape, measure, space, cap, paint)
	local gap = 3 * space
	local widths, most = {}, 0
	for _, e in ipairs(shape) do
		if e.kind == "row" then
			most = math.max(most, #e.cells)
			for c = 1, #e.cells - 1 do
				local w = measure(R.Plain(e.cells[c]))
				if w <= cap and w > (widths[c] or 0) then widths[c] = w end
			end
		end
	end
	local out = {}
	for _, e in ipairs(shape) do
		if e.kind ~= "row" then
			local text = e.text
			if paint then
				if e.error or problem(text) then text = RED .. R.Plain(text) .. "|r"
				elseif e.kind ~= "lead" then text = gains(text) end
			else
				text = R.Plain(text)
			end
			out[#out + 1] = text
		else
			local indent = e.indent and "  " or ""
			local starts = { measure(indent) }
			for c = 1, most - 1 do starts[c + 1] = starts[c] + (widths[c] or 0) + gap end
			local line = indent
			for c, cell in ipairs(e.cells) do
				line = line .. (paint and gains(cell) or R.Plain(cell))
				if c < #e.cells then
					local now = measure(R.Plain(line))
					local target = math.max(starts[c + 1], now + gap)
					line = line .. string.rep(" ", math.max(1, math.floor((target - now) / space + 0.5)))
				end
			end
			out[#out + 1] = line
		end
	end
	return out
end

-- When, as the clock on the player's computer says it.
function R.Clock(at)
	local fmt = date or (os and os.date)
	if not (fmt and at) then return "" end
	local ok, s = pcall(fmt, "%H:%M", at)
	return ok and s or ""
end

-- The whole result as plain text to copy: the title, the command and the
-- time, then the lines, the columns padded for a fixed-width font.
function R.CopyText(result)
	if type(result) ~= "table" then return "" end
	local head = { R.Plain(result.title), "/ac " .. R.Plain(result.cmd) .. " · " .. R.Clock(result.at), "" }
	local body = R.Lay(R.Shape(result), R.Chars, 1, 40, nil)
	for _, l in ipairs(body) do head[#head + 1] = l end
	return table.concat(head, "\n")
end

-- ----------------------------------------------------------- catching

local function joined(...)
	local parts = {}
	for i = 1, select("#", ...) do parts[#parts + 1] = tostring((select(i, ...))) end
	return table.concat(parts, " ")
end

-- Runs fn(...) with the addon's chat lines caught, in the order said:
-- what ns.Print says (`head`: the line under the addon's name) and what
-- print says. Returns the lines, then pcall's ok and error. Nothing
-- reaches the chat meanwhile; everything is put back after, error or not.
-- Inside a run already, the outer run keeps the lines (nil returned).
function R.Capture(fn, ...)
	if R.catching then
		local ok, err = pcall(fn, ...)
		return nil, ok, err
	end
	local lines = {}
	local nsPrint = ns.Print
	ns.Print = function(msg) lines[#lines + 1] = { text = tostring(msg), head = true } end
	-- The game's own hook for print, where it has one; else print itself,
	-- for this call only.
	local handler = type(getprinthandler) == "function" and type(setprinthandler) == "function" and getprinthandler() or nil
	local plain
	if handler then
		setprinthandler(function(...) lines[#lines + 1] = { text = joined(...) } end)
	else
		plain = _G.print
		_G.print = function(...) lines[#lines + 1] = { text = joined(...) } end
	end
	R.catching = true
	local ok, err = pcall(fn, ...)
	R.catching = nil
	ns.Print = nsPrint
	if handler then setprinthandler(handler) else _G.print = plain end
	return lines, ok, err
end

-- ------------------------------------------------------------- history

function R.Current()
	return R.history[R.index]
end

local function changed()
	for _, v in ipairs(R.viewers) do ns.Safe(v.Render, v, true) end
end
R.Changed = changed

-- A new result, the newest: kept with the last R.KEEP.
function R.Add(result)
	R.history[#R.history + 1] = result
	while #R.history > R.KEEP do table.remove(R.history, 1) end
	R.index = #R.history
	changed()
	return result
end

function R.Back()
	if R.index > 1 then R.index = R.index - 1 changed() end
	return R.index
end

function R.Forward()
	if R.index < #R.history then R.index = R.index + 1 changed() end
	return R.index
end

-- Runs a command (what follows /ac) with its lines caught. A result when
-- it said something (an error included: its line in red, the error kept
-- for the self-test), else nil: a command that only opens a window adds
-- nothing.
function R.Run(msg)
	msg = trim(msg)
	local run = ns.Command
	if not run then return nil end
	-- (Its first word, when it is a command's: the rest, or any other, is
	-- the player's and may be a name.)
	local word = (msg:match("^%S+") or ""):lower()
	ns.Trail.Add("types /ac " .. ((word == "" or ns.IsCommand and ns.IsCommand(word)) and word or "(other words)"))
	local lines, ok, err = R.Capture(run, msg)
	if not lines then return nil end
	if not ok then
		ns.RecordError(err)
		lines[#lines + 1] = { text = ns.T("Errore: ", "Error: ") .. tostring(err), head = true, error = true }
	end
	if #lines == 0 then return nil end
	local title = ns.CommandTitle and ns.CommandTitle(msg) or nil
	return R.Add({ title = title or ("/ac " .. msg), cmd = msg, at = ns.Now(), lines = lines, error = not ok or nil })
end

-- The lines back in the chat, as the command said them (a short answer
-- typed, the short help, an error).
function R.Echo(result, onlyErrors)
	for _, l in ipairs(type(result) == "table" and result.lines or {}) do
		if not onlyErrors or l.error then
			if l.error then ns.Print(RED .. R.Plain(l.text) .. "|r")
			elseif l.head then ns.Print(l.text)
			else print(l.text) end
		end
	end
end

-- ------------------------------------------------------------ text size

function R.Size()
	local v = tonumber(ns.db and ns.db.settings and ns.db.settings.resultSize) or R.SIZE_DEFAULT
	return math.max(R.SIZE_MIN, math.min(R.SIZE_MAX, math.floor(v + 0.5)))
end

-- The font the results are written in, at the size chosen (nil where the
-- client makes no font objects).
function R.Font()
	if R.font == nil then
		R.font = CreateFont and CreateFont("AzerothCapitalResultFont") or false
		local base = ChatFontNormal or GameFontHighlightSmall
		if R.font and base and R.font.CopyFontObject then R.font:CopyFontObject(base) end
	end
	if not R.font then return nil end
	local base = ChatFontNormal or GameFontHighlightSmall
	local file, _, flags
	if base and base.GetFont then file, _, flags = base:GetFont() end
	if not file and R.font.GetFont then file, _, flags = R.font:GetFont() end
	if file then R.font:SetFont(file, R.Size(), flags or "") end
	return R.font
end

-- A− / A+: one point smaller or bigger, remembered for the account.
function R.SetSize(delta)
	if not (ns.db and ns.db.settings) then return R.Size() end
	ns.db.settings.resultSize = math.max(R.SIZE_MIN, math.min(R.SIZE_MAX, R.Size() + (tonumber(delta) or 0)))
	if ns.db.settings.resultSize == R.SIZE_DEFAULT then ns.db.settings.resultSize = nil end
	local font = R.Font()
	for _, v in ipairs(R.viewers) do
		if font and v.edit.SetFontObject then v.edit:SetFontObject(font) end
		if font and v.measure.SetFontObject then v.measure:SetFontObject(font) end
	end
	changed()
	return R.Size()
end

-- ------------------------------------------------------------ the viewer

local function W() return ns.Terminal and ns.Terminal.W end

-- What a viewer writes in its box for a result: its lines laid out by the
-- width its font gives each cell (an estimate where the client cannot
-- measure: every character as wide).
function R.Display(result, viewer)
	local size = R.Size()
	local fs = viewer and viewer.measure
	local function measure(plain)
		if plain == "" then return 0 end
		if fs and fs.GetStringWidth then
			-- (a bar measured as the bar it shows, not as an escape)
			fs:SetText((plain:gsub("|", "||")))
			local w = tonumber((fs:GetStringWidth()))
			if w and w > 0 then return w end
		end
		return R.Chars(plain) * size * 0.5
	end
	local space = (measure("x" .. string.rep(" ", 10) .. "x") - measure("xx")) / 10
	if not (space and space > 0) then space = size * 0.5 end
	local cap = math.max(80, ((viewer and viewer.width) or 400) * 0.45)
	return table.concat(R.Lay(R.Shape(result), measure, space, cap, true), "\n")
end

local function tip(owner, title, line)
	if not GameTooltip then return end
	GameTooltip:SetOwner(owner, "ANCHOR_TOP")
	GameTooltip:AddLine(title, 0.85, 0.72, 0.4)
	if line then GameTooltip:AddLine(line, 1, 1, 1, true) end
	GameTooltip:Show()
end

-- A result's window inside `parent`: the title and the time, back and
-- forward, A− / A+, Copy, and the lines in a box that scrolls and can be
-- selected (what is typed in it puts the text back). `name`: a unique
-- prefix for its named parts.
function R.NewViewer(parent, name)
	local w = W()
	local v = { parent = parent, width = 400 }
	v.title = w.text(parent, "GameFontNormal", 200)
	if ns.Theme then ns.Theme.Ink(v.title, "accent") else v.title:SetTextColor(w.GOLD[1], w.GOLD[2], w.GOLD[3]) end
	v.sub = w.text(parent, "GameFontDisableSmall", 200)
	local function small(label, width, run, title, line)
		local b = CreateFrame("Button", nil, parent, "UIPanelButtonTemplate")
		if ns.Theme then ns.Theme.Button(b) end
		b:SetSize(width, 20)
		b:SetText(label)
		b:SetScript("OnClick", function() ns.Safe(run) end)
		b:SetScript("OnEnter", function(self) tip(self, title, line) end)
		b:SetScript("OnLeave", function() if GameTooltip then GameTooltip:Hide() end end)
		return b
	end
	v.back = small("‹", 22, R.Back, ns.T("Risultato precedente", "Previous result"))
	v.forward = small("›", 22, R.Forward, ns.T("Risultato successivo", "Next result"))
	v.smaller = small("A-", 28, function() R.SetSize(-1) end, ns.T("Testo più piccolo", "Smaller text"), ns.T("Ricordato per tutti i personaggi.", "Remembered for every character."))
	v.larger = small("A+", 28, function() R.SetSize(1) end, ns.T("Testo più grande", "Larger text"), ns.T("Ricordato per tutti i personaggi.", "Remembered for every character."))
	v.copy = small(ns.T("Copia", "Copy"), 54, function() R.CopyCurrent() end, ns.T("Copia", "Copy"),
		ns.T("Il risultato come testo semplice, senza i codici dei colori, da copiare (Ctrl+C).", "The result as plain text, without the colour codes, to copy (Ctrl+C)."))
	-- The box: a dark card, the lines over it.
	v.card = CreateFrame("Frame", nil, parent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	w.surface(v.card, w.SURFACE, w.HAIRLINE)
	v.scroll = CreateFrame("ScrollFrame", name .. "Scroll", parent, "UIPanelScrollFrameTemplate")
	v.edit = CreateFrame("EditBox", name .. "Text", v.scroll)
	v.edit:SetMultiLine(true)
	v.edit:SetAutoFocus(false)
	v.edit:SetMaxLetters(0)
	v.edit:EnableMouse(true)
	local font = R.Font()
	v.edit:SetFontObject(font or ChatFontNormal or GameFontHighlightSmall)
	v.edit:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
	v.edit:SetScript("OnTextChanged", function(self, user)
		if user and self:GetText() ~= v.text then self:SetText(v.text or "") end
	end)
	v.scroll:SetScrollChild(v.edit)
	-- The lines over their card, whatever order the client draws siblings in.
	local level = v.card.GetFrameLevel and tonumber((v.card:GetFrameLevel()))
	if level and v.scroll.SetFrameLevel then v.scroll:SetFrameLevel(level + 2) end
	-- Measures text in the box's font (seen by nobody).
	v.measure = parent:CreateFontString(nil, "OVERLAY")
	v.measure:SetFontObject(font or ChatFontNormal or GameFontHighlightSmall)
	if v.measure.SetAlpha then v.measure:SetAlpha(0) end
	v.measure:SetPoint("TOPLEFT", parent, "TOPLEFT", 0, 0)

	-- Where it sits in `parent`: x, y (top left, y downwards negative), its
	-- width and height.
	function v:Place(x, y, width, height)
		self.box = { x = x, y = y, w = width, h = height }
		self.width = width - 34
		self.title:ClearAllPoints()
		self.title:SetPoint("TOPLEFT", parent, "TOPLEFT", x + 2, y - 2)
		self.title:SetWidth(math.max(60, width - 170))
		self.sub:ClearAllPoints()
		self.sub:SetPoint("TOPLEFT", parent, "TOPLEFT", x + 2, y - 20)
		self.sub:SetWidth(math.max(60, width - 4))
		self.copy:ClearAllPoints()
		self.copy:SetPoint("TOPRIGHT", parent, "TOPLEFT", x + width, y)
		self.larger:ClearAllPoints()
		self.larger:SetPoint("RIGHT", self.copy, "LEFT", -4, 0)
		self.smaller:ClearAllPoints()
		self.smaller:SetPoint("RIGHT", self.larger, "LEFT", -2, 0)
		self.forward:ClearAllPoints()
		self.forward:SetPoint("RIGHT", self.smaller, "LEFT", -6, 0)
		self.back:ClearAllPoints()
		self.back:SetPoint("RIGHT", self.forward, "LEFT", -2, 0)
		self.card:ClearAllPoints()
		self.card:SetPoint("TOPLEFT", parent, "TOPLEFT", x, y - 38)
		self.card:SetSize(width, math.max(40, height - 38))
		self.scroll:ClearAllPoints()
		self.scroll:SetPoint("TOPLEFT", parent, "TOPLEFT", x + 6, y - 44)
		self.scroll:SetSize(width - 32, math.max(30, height - 50))
		self.edit:SetWidth(width - 36)
		ns.Safe(self.Render, self)
	end

	-- The result chosen in the history (the newest after a run). Drawn
	-- again only when it, its size or the box's width changed (`force`:
	-- the history moved): a refresh of the terminal for a bag update
	-- leaves a result read halfway down where it is.
	function v:Render(force)
		local r = R.Current()
		local n = #R.history
		local key = table.concat({ tostring(r), R.index, n, R.Size(), self.width, ns.Language() }, ":")
		if key == self.key and not force then return end
		self.key = key
		if r then
			-- (what was typed shown as typed: a bar in it is no code)
			self.title:SetText(r.error and (RED .. ns.Plain(r.title) .. "|r") or ns.Plain(r.title))
			self.sub:SetText(GREY .. "/ac " .. ns.Plain(r.cmd) .. " · " .. R.Clock(r.at) .. (n > 1 and string.format(" · %d/%d", R.index, n) or "") .. "|r")
			self.text = R.Display(r, self)
			self.copy:Enable()
		else
			self.title:SetText(ns.T("Risultati", "Results"))
			self.sub:SetText(GREY .. ns.T("Un clic su un comando: la risposta compare qui, non in chat.", "Click a command: its answer shows here, not in the chat.") .. "|r")
			self.text = ""
			self.copy:Disable()
		end
		self.edit:SetText(self.text)
		if self.edit.SetCursorPosition then self.edit:SetCursorPosition(0) end
		if self.scroll.SetVerticalScroll then self.scroll:SetVerticalScroll(0) end
		if R.index > 1 then self.back:Enable() else self.back:Disable() end
		if R.index < n then self.forward:Enable() else self.forward:Disable() end
		if R.Size() > R.SIZE_MIN then self.smaller:Enable() else self.smaller:Disable() end
		if R.Size() < R.SIZE_MAX then self.larger:Enable() else self.larger:Disable() end
	end

	R.viewers[#R.viewers + 1] = v
	return v
end

-- Copy: the result chosen, as plain text, in the copy box.
function R.CopyCurrent()
	local r = R.Current()
	if not (r and ns.Items and ns.Items.Copy) then return false end
	R.copied = R.CopyText(r)
	return ns.Items.Copy(R.copied, string.format(ns.T("Copia: %s", "Copy: %s"), R.Plain(r.title)))
end

-- ------------------------------------------------------- its own window
-- Where the terminal cannot open (in combat: it holds secure buttons), a
-- small window of its own, the same viewer; Esc and the one key close it.

function R.Window()
	if R.frame then return R.frame end
	local w = W()
	local f = CreateFrame("Frame", "AzerothCapitalResults", UIParent, BackdropTemplateMixin and "BackdropTemplate" or nil)
	local roomW = UIParent and UIParent.GetWidth and tonumber((UIParent:GetWidth())) or 1365
	local roomH = UIParent and UIParent.GetHeight and tonumber((UIParent:GetHeight())) or 768
	local width, height = math.min(560, math.floor(roomW * 0.9)), math.min(380, math.floor(roomH * 0.8))
	f:SetSize(width, height)
	f:SetFrameStrata("HIGH")
	w.surface(f, w.CANVAS, w.EDGE)
	if ns.Windows then
		ns.Windows.Attach(f, "results", nil, function(frame) frame:SetPoint("CENTER", UIParent, "CENTER", 0, 60) end)
		ns.Windows.Escape("AzerothCapitalResults")
	end
	local title = ns.Theme.Text(f, "small", width - 60, "LEFT")
	title:SetPoint("TOPLEFT", f, "TOPLEFT", 12, -9)
	title:SetText("AZEROTH CAPITAL")
	ns.Theme.Ink(title, "accent")
	ns.Theme.Close(f)
	f.viewer = R.NewViewer(f, "AzerothCapitalResultsWindow")
	f.viewer:Place(10, -32, width - 20, height - 42)
	f:Hide()
	R.frame = f
	return f
end

-- Shows the newest result where it can be read: the terminal on its
-- Commands tab, else (in combat) the window of its own. True when one
-- opened.
function R.Present()
	local T = ns.Terminal
	local fighting = InCombatLockdown and InCombatLockdown()
	if T and T.ShowTab and not fighting and T.ShowTab("commands") then return true end
	local ok, f = pcall(R.Window)
	if not (ok and f) then return false end
	if ns.Windows then ns.Windows.Place("results") end
	f:Show()
	ns.Safe(f.viewer.Render, f.viewer)
	return true
end
