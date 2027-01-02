-- Azeroth Capital — the full check in the game: /ac check.
--
-- One click, and the addon goes through itself, in the real game and on
-- the player's own data, as no test outside it can:
--   * its files, the game's functions it needs, its notes (Selftest.lua);
--   * every page, list and filter of its window, opened one after the
--     other: what breaks, texts cut, out of the window or over another,
--     numbers that are no numbers, what each costs, and every hover;
--   * the tooltips of what the bags hold and the recipes make;
--   * the sums, by rules that always hold: what is said to make, to sell
--     and to keep, the record of the gold, the scan, the saved data;
--   * every piece of the game it touches (Traces.lua);
--   * the errors recorded, each with the steps before it (Trail.lua), what
--     it costs (Perf.lua), and the game's windows never opened with this
--     version: what was not tried yet;
--   * what the game answered to what only it can say (Answers.lua).
--
-- It makes one text to copy, and the app's diagnostics carry it too. What
-- to look at is at its top, each line marked «!!».
--
-- Nothing is bought, posted, crafted, sent nor written in a game's window:
-- it only opens the addon's own pages, and puts back what it moved (never
-- what the player changed meanwhile). It runs a few milliseconds a frame,
-- out of combat, away from the auction house; while the pages go by a
-- click on the window stops them, and does nothing else.
-- No name of a character goes in the text: the account's own are taken out
-- (ns.Cleaner), the pages where other players stand are looked at without
-- a word of theirs, and a name known from the market becomes <player>.

local _, ns = ...
local P, L = ns.Perf, ns.Trail
local K = { LINES = 700, WIDE = 240, LOOK = 60, BUDGET = 10, KEEP = 30 * 86400, HOVERS = 120, ITEMS = 60 }
ns.Checkup = K

-- Pages with other players' names: never a word of theirs in the text.
K.PRIVATE = { services = true, crafters = true }

local clock = P.Clock

local function num(v) return tonumber(v) or 0 end

-- ------------------------------------------------------------ the text

local out, look, clean, piece
local strangers = {}

-- A text not longer than `most` bytes, never cut in the middle of a letter
-- (the game's text boxes may refuse the whole of one that is).
local function short(text, most)
	if #text <= most then return text end
	return (text:sub(1, most):gsub("[\192-\255][\128-\191]*$", "")) .. "..."
end

-- A line of the text, in English: it is for who mends the addon.
local function say(fmt, ...)
	local text = select("#", ...) > 0 and string.format(fmt, ...) or fmt
	if #out >= K.LINES then
		if #out == K.LINES then out[#out + 1] = "(the rest is left out)" end
		return
	end
	out[#out + 1] = short((clean(text):gsub("%c", " ")), K.WIDE)
end

-- One to look at: at the top too.
local function wrong(fmt, ...)
	local text = select("#", ...) > 0 and string.format(fmt, ...) or fmt
	look.n = (look.n or 0) + 1
	if look.n <= K.LOOK then look[#look + 1] = short((clean(text):gsub("%c", " ")), K.WIDE) end
	say("!! " .. text)
end

-- Many short things on as few lines as they take.
local function wrap(head, list)
	local line = head
	for i, text in ipairs(list) do
		text = tostring(text)
		if #line + #text + 2 > K.WIDE - 10 and line ~= head then
			say("%s", line)
			line = "   "
		end
		line = line .. (line == head and " " or line == "   " and "" or ", ") .. text
		if i == #list then say("%s", line) end
	end
end

-- Waits for the next frame when this one's share is used, or at once.
local function rest(fresh)
	if fresh or clock() >= (K.deadline or 0) or clock() < (K.began or 0) then coroutine.yield() end
end

-- The names of other players the addon knows, by word, into `strangers`:
-- who sells in the scans kept (once: a scan is made at the auction house,
-- and there the pages stop), then, before the words of a page are told, who
-- undercuts, who crafts, who asks or orders: some arrive while it runs.
local function add(name)
	if type(name) == "string" then for w in name:gmatch("[%a\128-\255]+") do if #w > 1 then strangers[w] = true end end end
end
local function sellers()
	local scans, n = { ns.db.scan or false }, 0
	for _, scan in pairs(type(ns.db.scans) == "table" and ns.db.scans or {}) do scans[#scans + 1] = scan end
	for _, scan in ipairs(scans) do
		for _, name in ipairs(type(scan) == "table" and type(scan.names) == "table" and scan.names or {}) do
			add(name)
			n = n + 1
			if n % 500 == 0 then rest() end
		end
	end
end
local peopled -- the frame they were last looked up in
local function people()
	peopled = K.began
	for name in pairs(type(ns.db.rivals) == "table" and ns.db.rivals or {}) do add(name) end
	for _, book in pairs(type(ns.db.crafters) == "table" and ns.db.crafters or {}) do
		for name, e in pairs(type(book) == "table" and book or {}) do
			add(name)
			add(type(e) == "table" and e.name)
		end
	end
	for _, list in ipairs({ type(ns.db.orders) == "table" and ns.db.orders or {}, ns.Services and ns.Services.list or {}, ns.Services and ns.Services.sellers or {}, }) do
		for _, e in pairs(list) do
			if type(e) == "table" then
				add(e.who)
				add(e.name)
			end
		end
	end
end

-- A text without them (the names of files stay; quotes and points beyond
-- ASCII are no letters of a name).
local function hide(text)
	text = text:gsub("\1", " "):gsub("\194[\128-\191]", "\1%0\1"):gsub("\226\128[\128-\191]", "\1%0\1")
	text = text:gsub("([%a\128-\255]+)(%.?l?u?a?)", function(w, tail) if strangers[w] and tail ~= ".lua" then return "<player>" .. tail end end)
	return (text:gsub("\1", ""))
end
local function unnamed(text)
	if peopled ~= K.began then people() end
	return hide(tostring(text))
end

-- A text of a page as it can be told: no colours, no player's name, short.
local function plain(text)
	text = tostring(text):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|cn[^:|]*:", ""):gsub("|r", ""):gsub("|T.-|t", ""):gsub("|A.-|a", ""):gsub("|H.-|h", ""):gsub("|h", ""):gsub("|n", " ")
	return (text:gsub("%c", " "):gsub("^%s+", ""))
end
-- (The names go before it is cut: the half of one would be known to none.)
local function told(text)
	if peopled ~= K.began then people() end
	text = plain(text)
	if clean then text = clean(text) end
	return "\"" .. short(hide(text), 60) .. "\""
end

-- What a text must never hold; nil when it is fine.
local function broken(text)
	local t = plain(text):lower()
	-- (A word of its own: «inférieure» is none, its accent is no letter here.)
	local function word(w) return t:find("%f[%w\128-\255]" .. w .. "%f[^%w\128-\255]") end
	if word("nan") or word("inf") or t:find("1%.#") then return "no number" end
	if word("nil") then return "nil" end
	if t:find("%%[%d%.]*[dsf]%f[^%w\128-\255]") then return "a blank not filled" end
	if t:find("table: ", 1, true) or t:find("function: ", 1, true) then return "a table" end
	-- (Two of them are one upright bar, written as it is.)
	if t:gsub("||", ""):find("|", 1, true) then return "a code of the game's" end
	return nil
end
K.Broken = broken

local function errors() return (ns.ErrorCounts()) end

-- ------------------------------------------------------------- the client

local function client()
	local version, build, _, interface
	if GetBuildInfo then version, build, _, interface = GetBuildInfo() end
	say("addon %s%s, client %s (%s, %s), %s, %s", tostring(ns.version), ns.build and (" build " .. tostring(ns.build)) or "", tostring(version), tostring(build), tostring(interface),
		tostring(GetLocale and GetLocale()), IsMacClient and IsMacClient() and "Mac" or "Windows")
	local w, h
	if GetPhysicalScreenSize then w, h = GetPhysicalScreenSize() end
	local scale = UIParent and UIParent.GetEffectiveScale and tonumber((UIParent:GetEffectiveScale()))
	say("screen %sx%s, scale %s, language %s, style %s", tostring(w), tostring(h), scale and string.format("%.3f", scale) or "?", tostring(ns.Options and ns.Options.Language and ns.Options.Language() or "?"),
		ns.Theme.Name())
	local c = ns.Char and ns.Char()
	local skills = {}
	for _, p in ipairs(c and type(c.professions) == "table" and c.professions or {}) do skills[#skills + 1] = string.format("%s %s/%s", ns.ProfessionSlug(p.name) or "?", tostring(p.rank), tostring(p.max)) end
	say("level %s, professions: %s; prices: %s", tostring(UnitLevel and UnitLevel("player")), #skills > 0 and table.concat(skills, ", ") or "none",
		ns.AppData and ns.AppData() and "the app's" or ns.Scan and ns.Scan.Current and ns.Scan.Current() and "a scan's" or "none")
	local A, list = C_AddOns, {}
	if A and A.GetNumAddOns and A.GetAddOnInfo then
		for i = 1, num((A.GetNumAddOns())) do
			local name = A.GetAddOnInfo(i)
			if type(name) == "string" and A.IsAddOnLoaded(name) and not name:find("^Blizzard_") then
				local _, v = pcall(function() return A.GetAddOnMetadata and A.GetAddOnMetadata(name, "Version") end)
				list[#list + 1] = name .. (type(v) == "string" and (" " .. v) or "")
			end
		end
	end
	wrap("addons:", list)
	-- (A text or a list is not told: it may be the player's own words.)
	local set = {}
	for key, v in pairs(ns.db.settings) do
		set[#set + 1] = tostring(key) .. "=" .. ((type(v) == "boolean" or type(v) == "number") and tostring(v) or type(v) == "string" and v:match("^[%l%d%-]+$") or "...")
	end
	table.sort(set)
	wrap("settings:", set)
end

-- -------------------------------------------------------------- the files

local function files()
	local passed, total = ns.Selftest(true, rest)
	say("%s of %s fine", tostring(passed), tostring(total))
	for _, r in ipairs(ns.db.selftest.r) do
		if not r.ok then wrong("%s: %s", tostring(r.n), tostring(r.x or "no")) elseif r.x then say("ok %s: %s", tostring(r.n), tostring(r.x)) end
	end
	for _, n in ipairs(ns.db.selftest.notes) do say("%s", tostring(n)) end
end

-- -------------------------------------------------------------- the pages

-- Where the letters of a text are, a little inside: left, right, top,
-- bottom; nil when the client does not say.
local function letters(f)
	local l, t = (f:GetLeft()), (f:GetTop())
	local w, h = (f:GetWidth()), (f:GetHeight())
	local tw, th = (f:GetStringWidth()), (f:GetStringHeight())
	if not (tonumber(l) and tonumber(t) and tonumber(w) and tonumber(h) and tonumber(tw) and tonumber(th)) then return nil end
	if tw > w and w > 0 then tw = w end
	if th > h and h > 0 then th = h end
	local across, down = (f.GetJustifyH and f:GetJustifyH()), (f.GetJustifyV and f:GetJustifyV())
	if across == "RIGHT" then l = l + w - tw elseif across ~= "LEFT" then l = l + (w - tw) / 2 end
	if down == "BOTTOM" then t = t - h + th elseif down ~= "TOP" then t = t - (h - th) / 2 end
	return l + 1, l + tw - 1, t - 2, t - th + 2
end

-- What a window shows: its texts, and what reacts to the pointer.
local function gather(frame, texts, hovers, clipped)
	for _, r in ipairs({ frame:GetRegions() }) do
		if r.GetObjectType and r:GetObjectType() == "FontString" and r:IsShown() then
			local text = r:GetText()
			if not ns.Secret(text) and type(text) == "string" and text ~= "" then texts[#texts + 1] = { r, text, clipped } end
		end
	end
	for _, c in ipairs({ frame:GetChildren() }) do
		if c ~= K.cover and c:IsShown() and not (c.IsForbidden and c:IsForbidden()) then
			if c.GetScript and c:GetScript("OnEnter") then hovers[#hovers + 1] = c end
			local kind = c.GetObjectType and c:GetObjectType()
			gather(c, texts, hovers, clipped or kind == "ScrollFrame")
		end
	end
end

-- The same problem of a page is told once, with a few of its texts; a
-- text that stays as the lists beside it change, on its first page.
local once -- { [kind .. text] = true }: of a whole tour, each once
local function tally(kinds, kind, text)
	if once and text then
		if once[kind .. text] then return end
		once[kind .. text] = true
	end
	local k = kinds[kind]
	if not k then
		k = { n = 0 }
		kinds[kind], kinds[#kinds + 1] = k, kind
	end
	k.n = k.n + 1
	if text and #k < 5 then k[#k + 1] = text end
end

-- A window looked at as it is on screen. Returns how many texts it shows
-- and what has an OnEnter.
function K.Examine(frame, kinds, private)
	local texts, hovers = {}, {}
	gather(frame, texts, hovers, false)
	local fl, fr, ft, fb = tonumber((frame:GetLeft())), tonumber((frame:GetRight())), tonumber((frame:GetTop())), tonumber((frame:GetBottom()))
	local scale = frame.GetEffectiveScale and tonumber((frame:GetEffectiveScale())) or 1
	local said = private and function() return nil end or told
	local boxes = {}
	for _, t in ipairs(texts) do
		local f, text = t[1], t[2]
		local bad = broken(text)
		if bad then tally(kinds, bad, said(text)) end
		if f.IsTruncated and f:IsTruncated() == true then tally(kinds, "cut", said(text)) end
		local l, r, up, down = letters(f)
		if l and r > l and up > down and not t[3] then
			-- (A part may have a scale of its own.)
			local own = (f.GetEffectiveScale and tonumber((f:GetEffectiveScale())) or scale) / scale
			l, r, up, down = l * own, r * own, up * own, down * own
			if fl and fr and ft and fb and (l < fl - 1 or r > fr + 1 or up > ft + 1 or down < fb - 1) then tally(kinds, "out of the window", said(text)) end
			boxes[#boxes + 1] = { l, r, up, down, text }
		end
	end
	for i = 1, #boxes do
		local a = boxes[i]
		for j = i + 1, #boxes do
			local b = boxes[j]
			if a[1] < b[2] and b[1] < a[2] and a[4] < b[3] and b[4] < a[3] then tally(kinds, "over another", not private and (told(a[5]) .. " and " .. told(b[5])) or nil) end
		end
	end
	return #texts, hovers
end

-- Kinds that are a mistake whatever the page; the others (a long name cut
-- in a narrow column) are told, not pointed at.
local SERIOUS = { ["no number"] = true, ["nil"] = true, ["a blank not filled"] = true, ["a table"] = true, ["a code of the game's"] = true,
	["out of the window"] = true, ["over another"] = true }

local function tell(label, kinds)
	for _, kind in ipairs(kinds) do
		local k = kinds[kind]
		local text = string.format("%s: %s x%d%s", label, kind, k.n, #k > 0 and (": " .. table.concat(k, ", ")) or "")
		if SERIOUS[kind] then wrong("%s", text) else say("   %s", text) end
	end
end

local function tooltipTexts()
	local lines, t = {}, GameTooltip
	local n = type(t) == "table" and t.NumLines and tonumber((t:NumLines())) or 0
	for i = 1, math.min(40, n) do
		for _, side in ipairs({ "Left", "Right", }) do
			local f = _G["GameTooltipText" .. side .. i]
			local text = type(f) == "table" and f.IsShown and f:IsShown() and f:GetText()
			if not ns.Secret(text) and type(text) == "string" then lines[#lines + 1] = text end
		end
	end
	return lines
end

-- The pointer on each part of the page, and off it: what a hover of the
-- player's does. Nothing is clicked.
local function hover(hovers, kinds, private)
	for i, b in ipairs(hovers) do
		if i > K.HOVERS then break end
		local on, off = b:GetScript("OnEnter"), b:GetScript("OnLeave")
		local ok, err = pcall(on, b)
		if not ok then ns.RecordError(err, "check") end
		for _, text in ipairs(tooltipTexts()) do
			local bad = broken(text)
			if bad then tally(kinds, bad, not private and told(text) or nil) end
		end
		if type(off) == "function" then
			ok, err = pcall(off, b)
			if not ok then ns.RecordError(err, "check") end
		end
		rest()
	end
	if GameTooltip and GameTooltip.Hide then GameTooltip:Hide() end
end

local function shown() local T = ns.Terminal return T.frame ~= nil and T.frame:IsShown() and not T.IsMini() end

-- The work a page put off, done: a few seconds at most, and less once
-- something long was met (a scan being read).
local function settle()
	rest(true)
	local n = 0
	while P.Busy() and n < K.patience do
		n = n + 1
		rest(true)
	end
	if n >= K.patience then K.patience = 20 end
	rest(true)
end

-- Over the window while its pages go by: a click meant for one of them
-- would land on another. It stops the pages, and the rest goes on.
local function cover()
	local f, c = ns.Terminal.frame, K.cover
	if not c then
		c = CreateFrame("Button", nil, f)
		K.cover = c
		c:SetAllPoints(f)
		c:EnableMouse(true)
		if c.EnableMouseWheel then
			c:EnableMouseWheel(true)
			c:SetScript("OnMouseWheel", function() end)
		end
		c:RegisterForClicks("AnyUp")
		c:SetScript("OnClick", function(self)
			K.stop = true
			self:Hide()
		end)
		local bar = CreateFrame("Frame", nil, c, BackdropTemplateMixin and "BackdropTemplate" or nil)
		bar:SetPoint("BOTTOM", c, "BOTTOM", 0, 10)
		bar:SetSize(470, 30)
		ns.Theme.Surface(bar, "bar")
		c.words = ns.Theme.Text(bar, "body", 450, "CENTER")
		c.words:SetPoint("CENTER", bar, "CENTER", 0, 0)
	end
	c:SetFrameLevel((tonumber((f:GetFrameLevel())) or 1) + 500)
	c.words:SetText(ns.T("Controllo completo in corso. Un clic ferma il giro delle pagine.", "Full check under way. A click stops the tour of the pages."))
	c:Show()
end

-- Why no other page can be shown now; nil when one can. (At the auction
-- house the window is at work on what is bought and sold there.)
local function halted()
	if K.stop then return "a click stopped them" end
	if ns.InCombat() then return "a fight began" end
	if ns.Items and ns.Items.AuctionOpen() then return "the auction house was opened" end
	return nil
end

local copy, same

-- One stop: `open` shows it. False when the pages cannot go on (K.why).
local function visit(label, private, open)
	K.why = halted()
	if K.why then return false end
	L.Add("check: " .. label)
	local was = copy(ns.db.settings)
	P.Peak()
	local before, t = errors(), clock()
	local ok, err = pcall(open)
	local ms = clock() - t
	if not ok then ns.RecordError(err, "check") end
	if shown() then cover() end
	-- (Nothing of the player's came between: what is chosen is theirs, and
	-- no page may change it by being opened.)
	for key, v in pairs(ns.db.settings) do if not K.MOVES[key] and not same(v, was[key]) then wrong("%s: opening it changes the setting %s", label, tostring(key)) end end
	for key in pairs(was) do if not K.MOVES[key] and ns.db.settings[key] == nil then wrong("%s: opening it takes the setting %s away", label, tostring(key)) end end
	settle()
	-- (A page that rests on everything is drawn in the frames after.)
	local after, piece = P.Peak()
	K.why = halted() or not shown() and "the window was closed" or nil
	if K.why then return false end
	people()
	local kinds = {}
	local n, hovers = K.Examine(ns.Terminal.frame, kinds, private)
	rest()
	hover(hovers, kinds, private)
	K.stops = K.stops + 1
	say("%s: %.1f ms%s, %d texts, %d hovers", label, ms, after and after >= 1 and string.format(", then a frame of %.1f (%s)", after, tostring(piece)) or "", n, #hovers)
	tell(label, kinds)
	if errors() > before then wrong("%s: %d errors (below)", label, errors() - before) end
	if ms > 100 then wrong("%s: takes %d ms to open", label, ms) end
	if after and after > 100 then wrong("%s: a frame of %d ms after it opens (%s)", label, after, tostring(piece)) end
	K.why = halted() or not shown() and "the window was closed" or nil
	return not K.why
end

-- A view of the shared shape (Browse.lua): each of its lists, the chips
-- of its filters, and the first, the middle and the last of a list. (A chip
-- alone in its row is a button that does something: not pressed.)
local function browse(id, U)
	local mode, query, kept = U.mode, U.query, U.Keep and U.Keep()
	local function bars()
		local rows = {}
		for _, row in ipairs(U.Bars(U.mode)) do if #row > 1 then rows[#rows + 1] = row end end
		return rows
	end
	for _, view in ipairs(U.VIEWS) do
		local name = id .. "/" .. tostring(view)
		if not visit(name, false, function() U.View(view) end) then return false end
		local chosen, at = U.pick[view], { U.at.list, U.at.parts }
		local lines, keys = U.Lines(view), {}
		for _, l in ipairs(lines) do if l.key ~= nil then keys[#keys + 1] = l.key end end
		for _, k in ipairs(#keys > 2 and { 1, math.ceil(#keys / 2), #keys } or { 1, 2 }) do
			if keys[k] ~= nil and not visit(string.format("%s %d of %d", name, k, #keys), false, function() U.Choose(keys[k]) end) then return false end
		end
		U.pick[view] = chosen
		for r, row in ipairs(bars()) do
			for c = 1, #row do
				local ok = visit(string.format("%s filter %d.%d", name, r, c), false, function()
					local now = bars()[r]
					if now and now[c] and not now[c].on then now[c].click() end
				end)
				if not ok then return false end
			end
			if U.Keep then U.Keep(kept) end
		end
		U.at.list, U.at.parts = at[1], at[2]
	end
	if U.query ~= query then U.Search(query) end
	U.View(mode)
	return true
end

-- Every page, then what each holds to choose from.
local function pages()
	local T, B = ns.Terminal, ns.Browse
	if not visit("today", false, function() T.ShowTab("today") end) then return false end
	for _, id in ipairs(T.CHIPS) do
		if not visit("today/" .. id, false, function() T.SetFilter(id) end) then return false end
	end
	T.SetFilter(K.was.filter)
	for _, g in ipairs(T.GROUPS) do
		for _, id in ipairs(g.views) do
			if id ~= "today" and (T.TabShown(id) or id == "commands") then
				if not visit(id, K.PRIVATE[id], function() T.ShowTab(id) end) then return false end
				if id == "market" then
					local stock, recipes = T.LocalStock(), T.Recipes(nil, true)
					-- (Goods held, one the player makes, one that is never sold.)
					for _, item in ipairs({ stock[1] and stock[1].i or false, recipes[1] and recipes[1].out or false, 6948, }) do
						if item and not visit("market/item " .. item, false, function() T.ShowItem(item) end) then return false end
					end
				elseif B.pages[id] and not browse(id, B.pages[id]) then
					return false
				end
			end
		end
	end
	return true
end

function copy(t)
	if type(t) ~= "table" then return t end
	local c = {}
	for k, v in pairs(t) do c[k] = copy(v) end
	return c
end
function same(a, b)
	if type(a) ~= "table" or type(b) ~= "table" then return a == b end
	for k, v in pairs(a) do if not same(v, b[k]) then return false end end
	for k in pairs(b) do if a[k] == nil then return false end end
	return true
end

-- The settings the tour itself moves (the folded window opens, where it
-- stands is written again). The others are the player's, or the addon's own
-- care (`writeBoxes`, off once the game refused an action): never put back.
K.MOVES = { terminalMini = true, terminalPos = true }
local function settingsBack(was)
	for key in pairs(K.MOVES) do ns.db.settings[key] = copy(was.settings[key]) end
end

-- What the tour moved, as it was. Also run when the check breaks.
function K.Restore()
	local was, T = K.was, ns.Terminal
	if not was then return end
	K.was = nil
	if K.cover then K.cover:Hide() end
	T.filter, T.item, T.lastView, T.tab = was.filter, was.item, was.lastView, was.tab
	for id, v in pairs(was.views) do
		local U = ns.Browse.pages[id]
		if U.Keep then U.Keep(v.kept) end
		U.mode, U.query, U.at.list, U.at.parts = v.mode, v.query, v.list, v.parts
		for view in pairs(U.pick) do if v.pick[view] == nil then U.pick[view] = nil end end
		for view, key in pairs(v.pick) do U.pick[view] = key end
		local p = T.panes and T.panes[id]
		local box = p and rawget(p, "search")
		if box then box:SetText(v.query) end
	end
	if not ns.InCombat() and T.frame then
		if was.mini then T.SetMini(true) end
		if was.open then T.Refresh() else T.frame:Hide() end
	end
	settingsBack(was)
end

-- (The game left or reloaded half way: its settings are saved as they were.)
ns.On("PLAYER_LOGOUT", function()
	if K.was and ns.db then settingsBack(K.was) end
end)

local function tour()
	local T = ns.Terminal
	K.stops, K.patience, K.stop, K.why, once = 0, 300, nil, nil, {}
	if ns.Items and ns.Items.AuctionOpen() then
		say("left out: the auction house is open")
		return
	end
	K.was = { open = T.frame ~= nil and T.frame:IsShown(), mini = T.IsMini(), tab = T.tab, filter = T.filter, item = T.item, lastView = copy(T.lastView), settings = copy(ns.db.settings), views = {} }
	for id, U in pairs(ns.Browse.pages) do
		local pick = {}
		for view, key in pairs(U.pick) do pick[view] = key end
		K.was.views[id] = { mode = U.mode, pick = pick, query = U.query, list = U.at.list, parts = U.at.parts, kept = U.Keep and U.Keep() }
	end
	local whole = pages()
	local moved = {}
	for key, v in pairs(ns.db.settings) do if not K.MOVES[key] and not same(v, K.was.settings[key]) then moved[#moved + 1] = tostring(key) end end
	for key in pairs(K.was.settings) do if not K.MOVES[key] and ns.db.settings[key] == nil then moved[#moved + 1] = tostring(key) end end
	table.sort(moved)
	K.Restore()
	say("%d stops%s", K.stops, #moved > 0 and ("; settings changed meanwhile, left as they are: " .. table.concat(moved, ", ")) or "")
	K.toured, once = whole, nil
	if not whole then wrong("the pages were not all seen: %s", K.why or "the window was closed") end
	-- What is written to be copied.
	if ns.Export and ns.Export.Text then
		local before, t = errors(), clock()
		local ok, text = pcall(ns.Export.Text)
		if not ok then ns.RecordError(text, "check") end
		local kinds, n = {}, 0
		for line in (ok and type(text) == "string" and text or ""):gmatch("[^\n]+") do
			n = n + 1
			local bad = broken(line)
			if bad then tally(kinds, bad, told(line)) end
		end
		say("sheet to copy: %.1f ms, %d lines", clock() - t, n)
		tell("sheet to copy", kinds)
		if errors() > before then wrong("sheet to copy: %d errors (below)", errors() - before) end
	end
end

-- ------------------------------------------------------------ the tooltips

-- A tooltip nobody sees: what is written in it is kept.
local function unseen()
	local t = { got = {} }
	function t:AddLine(text) self.got[#self.got + 1] = tostring(text) end
	function t:AddDoubleLine(a, b) self.got[#self.got + 1] = tostring(a) .. " / " .. tostring(b) end
	return setmetatable(t, { __index = function() return function() end end })
end

local function tooltips()
	if not ns.TooltipLines then return end
	local items, seen = {}, {}
	local function add(id)
		id = tonumber(id)
		if id and not seen[id] and #items < K.ITEMS then seen[id], items[#items + 1] = true, id end
	end
	for bag = 0, 5 do
		for slot = 1, num(C_Container and C_Container.GetContainerNumSlots and C_Container.GetContainerNumSlots(bag)) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			add(info and info.itemID)
		end
	end
	for _, v in ipairs(ns.Terminal.Recipes(20, true)) do add(v.out) end
	local lines, worst, item, before = 0, 0, nil, errors()
	for _, id in ipairs(items) do
		local t = clock()
		local a, b = unseen(), unseen()
		ns.Safe(ns.Steady, ns.TooltipLines, a, id)
		local ms = clock() - t
		ns.Safe(ns.Steady, ns.TooltipLines, b, id)
		if ms > worst then worst, item = ms, id end
		lines = lines + #a.got
		for _, text in ipairs(a.got) do
			local bad = broken(text)
			if bad then wrong("tooltip of item %d: %s: %s", id, bad, told(text)) end
		end
		-- (Written twice at once it says the same, or it would flicker.)
		if table.concat(a.got, "\n") ~= table.concat(b.got, "\n") then wrong("tooltip of item %d: two readings at once differ", id) end
		rest()
	end
	say("%d items, %d lines, the slowest %.1f ms%s", #items, lines, worst, item and (" (item " .. item .. ")") or "")
	if errors() > before then wrong("tooltips: %d errors (below)", errors() - before) end
end

-- ---------------------------------------------------------------- the sums

-- Each rule: its name, and what goes through the data telling what breaks
-- it (`bad`) and how many it looked at (returned).
local RULES = {}
K.RULES = RULES

-- The saved data: no number that is no number, no day to come.
RULES[#RULES + 1] = { "the saved data", function(bad)
	local now, total, parts = ns.Now(), 0, {}
	-- (A key may be a name: only the addon's own words are told.)
	local function word(k) return type(k) == "number" and "n" or type(k) == "string" and k:match("^%l[%w_]*$") and #k < 16 and k or "*" end
	for part, root in pairs(ns.db) do
		local count, stack = 0, { { root, tostring(part) } }
		while #stack > 0 do
			local e = table.remove(stack)
			if type(e[1]) == "table" then
				for k, v in pairs(e[1]) do
					count = count + 1
					if type(v) == "table" then
						stack[#stack + 1] = { v, e[2] .. "." .. (#stack < 200 and word(k) or "*") }
					elseif type(v) == "number" then
						if v ~= v or v == math.huge or v == -math.huge then bad("%s.%s is no number", e[2], word(k))
						elseif (k == "at" or k == "seen") and v > now + 2 * 86400 then bad("%s.%s is %d days ahead", e[2], word(k), math.floor((v - now) / 86400)) end
					end
				end
				rest()
			end
		end
		total = total + count
		parts[#parts + 1] = { tostring(part), count }
	end
	table.sort(parts, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
	for i, p in ipairs(parts) do parts[i] = p[1] .. " " .. p[2] end
	wrap("values saved:", parts)
	return total
end }

-- A scan: the cheapest price first, whole and never nothing. (The last one
-- saved, also while the prices come from the app.)
RULES[#RULES + 1] = { "the scan", function(bad)
	local scan, n = ns.Scan and ns.Scan.Last and ns.Scan.Last(), 0
	for id, p in pairs(type(scan) == "table" and type(scan.items) == "table" and scan.items or {}) do
		if type(p) == "table" then
			n = n + 1
			local low, units, auctions = num(p[1]), num(p[2]), num(p[3])
			if low <= 0 or low ~= math.floor(low) then bad("item %s: cheapest %s", tostring(id), tostring(p[1])) end
			if units < auctions or auctions < 1 then bad("item %s: %s units in %s auctions", tostring(id), tostring(p[2]), tostring(p[3])) end
			local levels, last = type(p[5]) == "table" and p[5] or {}, 0
			for k = 1, #levels, 2 do
				if num(levels[k]) <= last or num(levels[k + 1]) < 1 then bad("item %s: levels out of order", tostring(id)) break end
				last = num(levels[k])
			end
			if levels[1] and levels[1] ~= p[1] then bad("item %s: cheapest %s, first level %s", tostring(id), tostring(p[1]), tostring(levels[1])) end
		end
		if n % 200 == 0 then rest() end
	end
	return n
end }

-- What is said to make: whole crafts, one of what shares a cooldown, none
-- while it runs, the same number on Today and in All recipes.
RULES[#RULES + 1] = { "what to craft", function(bad)
	local H, R, shared = ns.Home, ns.AllRecipes, ns.Planner.SHARED
	local own, left, group = {}, H.PlanLeft(), {}
	H.OwnCrafts(own, left)
	for spell, n in pairs(left or {}) do
		if n ~= math.floor(n) or n < 0 then bad("the plan's recipe %d: %s left", spell, tostring(n)) end
		if n > 0 and shared[spell] then group[shared[spell]] = (group[shared[spell]] or 0) + 1 end
	end
	rest()
	for _, e in ipairs(own) do
		if e.n < 1 or e.n ~= math.floor(e.n) then bad("recipe %d: %s crafts", e.spell, tostring(e.n)) end
		if not (num(e.gold) > 0 and num(e.gold) < math.huge) then bad("recipe %d: gold %s", e.spell, tostring(e.gold)) end
		if shared[e.spell] then
			group[shared[e.spell]] = (group[shared[e.spell]] or 0) + 1
			if select(2, H.Cooldown(e.spell)) then bad("recipe %d: offered while its cooldown runs", e.spell) end
			if e.n ~= 1 then bad("recipe %d: %d crafts on one cooldown", e.spell, e.n) end
		end
		local entry, v = R.Get(e.spell), ns.CraftQueue.Value(e.spell)
		if entry and not (e.doubt or e.later or v and v.onlyToday) then
			local n, sure = R.Crafts(entry)
			if sure and n ~= e.n then bad("recipe %d: %d crafts on Today, %d in All recipes", e.spell, e.n, n) end
		end
		rest()
	end
	for _, n in pairs(group) do if n > 1 then bad("%d recipes of one cooldown at once", n) end end
	local m = 0
	for _, v in ipairs(ns.CraftQueue.Recipes(true)) do
		m = m + 1
		if v.profit and v.revenue and v.cost and math.abs(v.revenue - v.cost - v.profit) > 1.5 then bad("recipe %d: %s less %s is not %s", v.spell, tostring(v.revenue), tostring(v.cost), tostring(v.profit)) end
		for _, key in ipairs({ "profit", "revenue", "cost", }) do
			local x = v[key]
			if x ~= nil and (type(x) ~= "number" or x ~= x or x == math.huge or x == -math.huge) then bad("recipe %d: %s %s", v.spell, key, tostring(x)) end
		end
		if m % 20 == 0 then rest() end
	end
	return #own + m
end }

-- What is said to sell: no more than there is, never what is kept.
RULES[#RULES + 1] = { "what to sell", function(bad)
	-- (Only the copies that can change hands.)
	local held, N, A = {}, ns.Native, ns.NativeAuction
	for bag = 0, 5 do
		for slot = 1, num(C_Container.GetContainerNumSlots(bag)) do
			local info = C_Container.GetContainerItemInfo(bag, slot)
			if info and info.itemID and not info.isBound then held[info.itemID] = (held[info.itemID] or 0) + (info.stackCount or 1) end
		end
	end
	local stock = ns.Terminal.LocalStock()
	for _, l in ipairs(stock) do
		if A and A.Kept and A.Kept(l.i) then bad("item %d: to sell, and the player keeps it", l.i) end
		if l.n < 1 or l.n > (held[l.i] or 0) then bad("item %d: %d to sell, %d in the bags", l.i, l.n, held[l.i] or 0) end
		if l.n > N.Spare(l.i, held[l.i] or 0) then bad("item %d: %d to sell, %d to spare", l.i, l.n, N.Spare(l.i, held[l.i] or 0)) end
		if not (num(l.value) > 0 and num(l.value) < math.huge) then bad("item %d: worth %s", l.i, tostring(l.value)) end
		rest()
	end
	for _, k in ipairs(ns.Session.Crafts()) do
		local sch = ns.db.schematics and ns.db.schematics[k.spell or 0]
		for _, r in ipairs(k.kind == "profit" and sch and sch.r or {}) do
			local bag = held[r[1]] or 0
			if bag > 0 and N.Spare(r[1], bag) > math.max(0, bag - r[2]) then bad("item %d: a material of the next craft is offered for sale", r[1]) end
		end
	end
	return #stock
end }

-- The record of the gold: whole amounts, the days make the total.
RULES[#RULES + 1] = { "the record of the gold", function(bad)
	local E, n = ns.Earnings, 0
	for _, c in pairs(ns.db.characters or {}) do
		if type(c) == "table" and type(c.purse) == "table" then
			for day, d in pairs(c.purse) do
				for _, side in ipairs({ "i", "o", }) do
					for src, v in pairs(type(d) == "table" and type(d[side]) == "table" and d[side] or {}) do
						n = n + 1
						if type(v) ~= "number" or v < 0 or v ~= math.floor(v) then bad("day %s, %s.%s: %s", tostring(day), side, tostring(src), tostring(v)) end
					end
				end
			end
			local total, sum = E.Total({ c }, 90).net, 0
			for _, d in ipairs(E.Days({ c }, 90)) do sum = sum + d.net end
			if math.abs(total - sum) > 0.5 then bad("the days add up to %s, the total says %s", tostring(sum), tostring(total)) end
			rest()
		end
	end
	return n
end }

-- The one action: its words are whole.
RULES[#RULES + 1] = { "the next step", function(bad)
	local S, n = ns.Session, 0
	local function texts(t, deep)
		for _, v in pairs(type(t) == "table" and t or {}) do
			if type(v) == "string" then
				n = n + 1
				local why = broken(v)
				if why then bad("%s: %s", why, told(v)) end
			elseif type(v) == "table" and deep > 0 then
				texts(v, deep - 1)
			end
		end
	end
	texts(S.Card(), 2)
	return n
end }

local function sums()
	for _, rule in ipairs(RULES) do
		local found, t = 0, clock()
		local function bad(fmt, ...)
			found = found + 1
			if found <= 6 then wrong(rule[1] .. ": " .. fmt, ...) end
		end
		local co = coroutine.create(rule[2])
		while true do
			local ok, n = coroutine.resume(co, bad)
			if not ok then
				ns.RecordError(n, "check")
				wrong("%s: stopped by an error: %s", rule[1], unnamed(n))
				break
			end
			if coroutine.status(co) == "dead" then
				say("%s: %s looked at, %d wrong", rule[1], tostring(n), found)
				break
			end
			coroutine.yield()
		end
		if found > 6 then say("   and %d more", found - 6) end
		if clock() - t > 5000 then say("   it took %d ms", clock() - t) end
	end
end

-- --------------------------------------------------- what the addon touches

local function touched()
	local R = ns.Traces
	local found = R.Walk(nil, rest)
	if not found then
		say("this client does not say who wrote a field")
	else
		say("%d fields of %d tables looked at%s%s; the addon's own names: %d", found.fields, found.tables, found.cut and " (stopped there)" or "",
			found.failed > 0 and string.format(", %d more could not be read", found.failed) or "", found.own)
		say("fields of the game's tables written by the addon: %d", #found.mine)
		for _, line in ipairs(R.Say(found.mine)) do say("   %s", line) end
		say("the addon's own frames in the game's windows: %d", #found.frames)
		for _, line in ipairs(R.Say(found.frames)) do say("   %s", line) end
		local others = {}
		for addon, n in pairs(found.others) do others[#others + 1] = { addon, n } end
		table.sort(others, function(a, b) if a[2] ~= b[2] then return a[2] > b[2] end return a[1] < b[1] end)
		for i, o in ipairs(others) do others[i] = o[1] .. " " .. o[2] end
		wrap("written by other addons:", others)
	end
	for _, s in ipairs(L.STATIONS) do
		if R.left[s.key] then wrap("left in the " .. s.name .. " after a visit:", #R.left[s.key] > 0 and R.left[s.key] or { "nothing" }) end
	end
	for _, m in ipairs(ns.Clean and ns.Clean.Marks() or {}) do if m[2] == ns.name then wrong("the game's %s is written by the addon", m[1]) end end
	-- (Ten rows of one list are one hook.)
	local hooks, seen = {}, {}
	for _, h in ipairs(ns.hooks) do
		h = h:gsub("%x%x%x%x%x%x+", "#")
		if seen[h] then hooks[seen[h]][2] = hooks[seen[h]][2] + 1 else hooks[#hooks + 1] = { h, 1 } seen[h] = #hooks end
	end
	for i, h in ipairs(hooks) do hooks[i] = h[1] .. (h[2] > 1 and (" x" .. h[2]) or "") end
	wrap("the game's functions and windows it watches:", hooks)
	local events = {}
	for event in pairs(P.events) do events[#events + 1] = event end
	table.sort(events)
	wrap("the game's events it listens to (" .. #events .. "):", events)
end

-- -------------------------------------------------------------- the errors

local function mistakes()
	local list, older = ns.CurrentErrors()
	say("%d kinds, %d times; %d of an older version", #list, errors(), older)
	say("errors nobody caught: %s; other addons' this session: %d", L.hears and "heard" or "not told by this client", L.others)
	for i = #list, 1, -1 do
		local e = list[i]
		wrong("%sx %s", tostring(e.n or 1), unnamed(e.m))
		for _, step in ipairs(type(e.t) == "table" and e.t or {}) do say("      %s", unnamed(step)) end
	end
end

local function speed()
	for _, k in ipairs(P.KEYS) do
		local s = P.stats[k[1]]
		if s and s.n > 0 then
			say("%s: %d times, mean %.1f ms, worst %.1f, worst frame %.1f%s", k[3], s.n, s.sum / s.n, s.max, s.fmax, s.piece and (" (" .. tostring(s.piece) .. ")") or "")
		end
	end
	local slow = {}
	for event, r in pairs(P.events) do if r.max >= 10 then slow[#slow + 1] = { event, r.max, r.n } end end
	table.sort(slow, function(a, b) return a[2] > b[2] end)
	for i, e in ipairs(slow) do slow[i] = string.format("%s %.1f ms (%d times)", e[1], e[2], e[3]) end
	wrap("events over 10 ms:", slow)
	local kb = P.Memory()
	if kb then say("memory %.1f MB, peak %.1f", kb / 1024, num(P.peak) / 1024) end
	local still = ns.tooltipStill
	if still then say("tooltips written again unchanged: %s, changed: %s%s", tostring(still.n), tostring(still.changed), still.item and (" (last item " .. tostring(still.item) .. ")") or "") end
end

-- What was opened with this version, and what never was.
local function unseenStations()
	local seen, list = L.Visits(), {}
	for _, s in ipairs(L.STATIONS) do if num(seen[s.key]) == 0 then list[#list + 1] = s end end
	return list
end
local function visited()
	local seen, parts = L.Visits(), {}
	for _, s in ipairs(L.STATIONS) do parts[#parts + 1] = s.name .. " " .. num(seen[s.key]) end
	wrap("the game's windows opened with this version:", parts)
end

local function steps()
	for _, step in ipairs(L.Last(40)) do say("%s", unnamed(step)) end
end

-- What was tried and never worked is one to look at.
local function answered()
	for _, l in ipairs(ns.Answers.Say()) do (l.bad and wrong or say)("%s", unnamed(l.text)) end
end

-- ------------------------------------------------------------------ the run

-- (The errors after what may make some.)
local PARTS = {
	{ "client", client }, { "files and functions", files }, { "last steps before the check", steps }, { "pages", tour }, { "tooltips", tooltips }, { "sums", sums },
	{ "what the addon touches", touched }, { "errors", mistakes }, { "cost", speed }, { "windows of the game", visited },
	{ "what the game answered", answered },
}

-- One part after the other, each on its own: one that breaks is told, and
-- the next goes on.
local function work()
	out, look, clean, strangers = {}, {}, ns.Cleaner(), {}
	local t = clock()
	sellers()
	people()
	for _, part in ipairs(PARTS) do
		say("")
		say("== " .. part[1])
		piece = part[1]
		local co = coroutine.create(part[2])
		while true do
			local ok, err = coroutine.resume(co)
			if not ok then
				ns.RecordError(err, "check")
				wrong("%s: stopped by an error: %s", part[1], unnamed(err))
				if K.was then ns.Safe(K.Restore) end
				break
			end
			if coroutine.status(co) == "dead" then break end
			coroutine.yield()
		end
		rest()
	end
	local n = look.n or 0
	look.n = nil
	ns.db.check = { at = ns.Now(), v = ns.version, b = ns.build, n = n, look = look, l = out, s = math.floor((clock() - t) / 1000 + 0.5) }
	out, look, clean, piece, strangers = nil, nil, nil, nil, {}
end

-- Its own frames, not the queue's (Perf.lua): the pages put work in that,
-- and wait for it.
local function drive(run, done)
	local co, ticking, again = coroutine.create(run), false, false
	local function tick()
		if ticking then again = true return end
		ticking = true
		repeat
			again = false
			if ns.InCombat() then
				C_Timer.After(1, tick)
			else
				K.began = clock()
				K.deadline = K.began + K.BUDGET
				local ok, err = coroutine.resume(co)
				P.Slice("check", clock() - K.began, piece)
				if not ok then ns.RecordError(err, "check") end
				if coroutine.status(co) == "dead" then
					P.Done("check")
					ticking = false
					done(ok)
					return
				end
				if C_Timer and C_Timer.After then C_Timer.After(0, tick) else again = true end
			end
		until not again
		ticking = false
	end
	tick()
end

-- Starts it: false and why when it cannot run now.
function K.Start()
	if K.running then
		ns.Print(ns.T("Il controllo completo è già in corso.", "The full check is already running."))
		return false, "running"
	end
	if ns.InCombat() then
		ns.Print(ns.T("Il controllo completo si fa fuori dal combattimento.", "The full check runs out of combat."))
		return false, "combat"
	end
	if ns.Items and ns.Items.AuctionOpen() then
		ns.Print(ns.T("Chiudi la casa d'aste, poi rifai il controllo completo: apre le pagine una a una.", "Close the auction house, then run the full check again: it opens the pages one by one."))
		return false, "auction"
	end
	K.running = true
	ns.Print(ns.T("Controllo completo in corso: le pagine si aprono da sole, una dopo l'altra. Non compra, non vende e non invia niente.", "Full check under way: the pages open by themselves, one after the other. It buys, sells and sends nothing."))
	drive(work, function(ok)
		K.running = nil
		if K.was then ns.Safe(K.Restore) end
		if ok then ns.Safe(K.Window) else ns.Print(ns.T("Il controllo completo si è fermato per un errore: /ac selftest lo mostra.", "The full check stopped on an error: /ac selftest shows it.")) end
	end)
	return true
end

-- -------------------------------------------------------------- the report

local function stationName(key)
	if key == "auction" then return ns.T("casa d'aste", "auction house") end
	if key == "profession" then return ns.T("professione", "profession") end
	if key == "bank" then return ns.T("banca", "bank") end
	if key == "merchant" then return ns.T("mercante", "merchant") end
	if key == "mail" then return ns.T("posta", "mail") end
	if key == "trainer" then return ns.T("istruttore", "trainer") end
	return ns.T("scambio", "trade window")
end

-- The last one as lines: its outcome in the player's words, then the rest.
function K.Report()
	local c = ns.db and ns.db.check
	if type(c) ~= "table" or type(c.l) ~= "table" then return { ns.T("Nessun controllo completo ancora: scrivi /ac check.", "No full check yet: type /ac check.") } end
	local lines = {}
	local ok, when = pcall(date, "%d/%m %H:%M", num(c.at))
	lines[1] = string.format(ns.T("Controllo completo · addon %s · %s", "Full check · addon %s · %s"), tostring(c.v), ok and when or "?")
	local n = num(c.n)
	lines[2] = n == 0 and ns.T("Tutto a posto: nessun errore trovato.", "All fine: no error found.")
		or n == 1 and ns.T("1 cosa da guardare, qui sotto.", "1 thing to look at, below.")
		or string.format(ns.T("%d cose da guardare, qui sotto.", "%d things to look at, below."), n)
	local missing = {}
	for _, s in ipairs(unseenStations()) do missing[#missing + 1] = stationName(s.key) end
	if #missing > 0 then
		lines[#lines + 1] = string.format(ns.T("Non ancora aperti con questa versione: %s. Aprili una volta e rifai il controllo: guarda anche cosa ci lascia l'addon.",
			"Not opened with this version yet: %s. Open each once and check again: it also looks at what the addon leaves there."), table.concat(missing, ", "))
	end
	lines[#lines + 1] = ns.T("Per mandarcelo: «Seleziona tutto», copia e incollalo su Discord (il link è in /ac feedback); è anche nel file di diagnostica dell'app. Non contiene i nomi dei tuoi personaggi, né quelli dei giocatori che l'addon ha incontrato.",
		"To send it to us: “Select all”, copy and paste it on Discord (/ac feedback has the link); it is in the app's diagnostics file too. Your characters' names are left out, and those of the players the addon has met.")
	lines[#lines + 1] = ""
	for i, text in ipairs(type(c.look) == "table" and c.look or {}) do
		if i > K.LOOK then break end
		lines[#lines + 1] = "!! " .. text
	end
	for _, text in ipairs(c.l) do lines[#lines + 1] = text end
	return lines
end

function K.Window() return ns.ReportWindow(ns.T("Azeroth Capital · controllo completo", "Azeroth Capital · full check"), K.Report(), K.Start) end

-- (One of a month ago says nothing of now.)
ns.On("PLAYER_LOGIN", function()
	local c = ns.db and ns.db.check
	if c and (type(c) ~= "table" or num(c.at) < ns.Now() - K.KEEP) then ns.db.check = nil end
end)
