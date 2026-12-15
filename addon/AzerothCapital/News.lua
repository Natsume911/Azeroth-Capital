-- Azeroth Capital — the news feed. What the addon notices by itself (a
-- scan read, a vendor flip found, an auction undercut, the day's plan at
-- login, a new version, a trainer read, a farming session over) goes in a
-- list of its own instead of the chat, where it was lost among the game's
-- lines (a busy Trade channel scrolls a long login line away in seconds).
-- The minimap button's badge counts what is not read yet; the terminal's
-- Today tab lists it, newest first; the login says, at most, one short line
-- that there is something new.
--
--   ns.Notify(kind, text, opts) — opts: { action, urgent, sound, key, short }
--     action: what a click on the item does, as a key of N.ACTIONS ("vendor",
--             "vendor:12345", "today"…): never a function kept in the saved
--             data, never a purchase, a post, a cancel or a craft;
--     urgent: one short line in the middle of the screen as well, which
--             fades by itself (the game's error line);
--     sound:  the alert's sound, when the feature's own sound rule says so;
--     key:    a later item with the same key replaces this one (the scan in
--             progress by the scan read, the day's plan by today's);
--     short:  the urgent line's text, when the item's is long.
--
-- Kept in db.news (the last N.MAX items, N.DAYS days) and, this session,
-- in N.session. Nothing is sent anywhere: the list is for the player.

local _, ns = ...
local N = { session = {}, pending = {} }
ns.News = N

N.MAX = 50          -- items kept
N.DAYS = 3          -- days an item is kept
N.REPEAT = 60       -- the same line again within a minute is the same item
N.SHORT = 110       -- characters of the line in the middle of the screen

-- What a click can do: open a place of the addon's own windows. The saved
-- item names one of these (with an item or a tab as its argument); a name
-- the list does not know does nothing.
N.ACTIONS = {
	today = function() return ns.Terminal and ns.Terminal.ShowTab("today") end,
	sell = function() return ns.Terminal and ns.Terminal.ShowTab("sell") end,
	production = function() return ns.Terminal and ns.Terminal.ShowTab("production") end,
	market = function(id)
		if not (ns.Terminal and id) then return false end
		ns.Terminal.ShowItem(id)
		return true
	end,
	-- The Vendor tab on the line found (and, at the auction house, the line
	-- searched again: a search needs no click).
	vendor = function(id)
		if not ns.Vendor then return false end
		ns.Vendor.Open(id)
		return true
	end,
	services = function() return ns.Terminal and ns.Terminal.ShowTab("services") end,
	options = function() return ns.Options and ns.Options.Open() ~= "none" end,
	-- The free app's link, to copy (the game cannot open it).
	app = function() return ns.CopyAppLink() end,
}

local listeners = {}
function N.OnChange(fn) listeners[#listeners + 1] = fn end
local function changed()
	for _, fn in ipairs(listeners) do ns.Safe(fn) end
end
N.Changed = changed

-- The saved list, oldest first, every item checked: saved data can be
-- changed by any addon, so an action that is not a plain key is dropped.
local function valid(e)
	return type(e) == "table" and type(e.text) == "string" and e.text ~= "" and tonumber(e.at) ~= nil
end
local function cleanAction(a)
	if type(a) ~= "string" then return nil end
	local name, arg = a:match("^(%a+):?(%d*)$")
	if not (name and N.ACTIONS[name]) then return nil end
	return arg ~= "" and (name .. ":" .. arg) or name
end

local function store()
	local db = ns.db
	if not db then return nil end
	if type(db.news) ~= "table" then db.news = {} end
	return db.news
end

-- Old items go: more than N.DAYS days, more than N.MAX of them.
function N.Prune(now)
	local list = store()
	if not list then return end
	now = now or ns.Now()
	local keep = {}
	for _, e in ipairs(list) do
		if valid(e) and now - e.at <= N.DAYS * 86400 then
			e.action = cleanAction(e.action)
			keep[#keep + 1] = e
		end
	end
	while #keep > N.MAX do table.remove(keep, 1) end
	for i = 1, math.max(#list, #keep) do list[i] = keep[i] end
end

-- `text` cut to at most `n` bytes, never inside a letter of more than one
-- byte (à, ×, —), with "…" when cut.
local function cut(text, n)
	if #text <= n then return text end
	local i = n
	while i > 0 do
		local b = text:byte(i + 1)
		if not b or b < 128 or b >= 192 then break end
		i = i - 1
	end
	return text:sub(1, i) .. "…"
end
N.Cut = cut

-- An item's words as shown: the game's escape sequences (colours, links,
-- textures) neutralised, as for any text from saved data (ns.Plain, without
-- its cut: the whole line shows on hover).
function N.Text(e)
	local text = type(e) == "table" and e.text or e
	return (tostring(text or ""):gsub("|", "||"):gsub("%c", " "))
end

-- The line in the middle of the screen, which fades by itself: the game's
-- error line, as the addon's other alerts.
local function centre(text)
	if type(text) ~= "string" or text == "" then return end
	text = cut(N.Text(text), N.SHORT - 1)
	if UIErrorsFrame and UIErrorsFrame.AddMessage then UIErrorsFrame:AddMessage(text, 1, 0.6, 0.2) end
end

-- A short answer where the player looks, instead of the chat: the middle
-- of the screen, fading by itself (a key pressed where it had nothing to
-- do). Colours and links are dropped; a line too long for it goes whole
-- to the chat as well.
function ns.Flash(text)
	if type(text) ~= "string" or text == "" then return end
	local plain = text:gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", ""):gsub("|H.-|h(.-)|h", "%1"):gsub("|T.-|t", "")
	centre(plain)
	if #plain > N.SHORT then ns.Print(text) end
end

-- Adds an item (see the top of the file). Returns it.
function ns.Notify(kind, text, opts)
	opts = type(opts) == "table" and opts or {}
	text = tostring(text or "")
	if text == "" then return nil end
	text = cut(text, 399)
	local now = ns.Now()
	local item = { at = now, kind = tostring(kind or "info"), text = text, action = cleanAction(opts.action), urgent = opts.urgent and true or nil,
		key = type(opts.key) == "string" and opts.key or nil }
	local list = store()
	local repeated = false
	if list then
		N.Prune(now)
		for i = #list, 1, -1 do
			local e = list[i]
			local same = e.kind == item.kind and e.text == item.text
			if (item.key and e.key == item.key) or (same and now - e.at < N.REPEAT) then
				-- The same news again stays read when it was; a change is new.
				if same then
					item.seen = e.seen
					repeated = now - e.at < N.REPEAT
				end
				table.remove(list, i)
			end
		end
		list[#list + 1] = item
		while #list > N.MAX do table.remove(list, 1) end
	else
		N.pending[#N.pending + 1] = item
	end
	N.session[#N.session + 1] = item
	while #N.session > N.MAX do table.remove(N.session, 1) end
	if item.urgent and not repeated then centre(opts.short or text) end
	if opts.sound and not repeated and PlaySound and SOUNDKIT and SOUNDKIT.TELL_MESSAGE then PlaySound(SOUNDKIT.TELL_MESSAGE) end
	changed()
	return item
end

-- The items, newest first (at most `limit`).
function N.Items(limit)
	local list = store() or N.pending
	local out = {}
	for i = #list, 1, -1 do
		if valid(list[i]) then out[#out + 1] = list[i] end
		if limit and #out >= limit then break end
	end
	return out
end

function N.Unseen()
	local n = 0
	for _, e in ipairs(store() or N.pending) do
		if valid(e) and not e.seen then n = n + 1 end
	end
	return n
end

function N.MarkAllRead()
	for _, e in ipairs(store() or N.pending) do
		if type(e) == "table" then e.seen = true end
	end
	changed()
end

-- What a click on an item does: it is read, and its action runs.
function N.Run(action)
	action = cleanAction(action)
	if not action then return false end
	local name, arg = action:match("^(%a+):?(%d*)$")
	local fn = N.ACTIONS[name]
	if not fn then return false end
	local ok, did = pcall(fn, tonumber(arg))
	if not ok then ns.RecordError(did) return false end
	return did and true or false
end

function N.Open(item)
	if type(item) ~= "table" then return false end
	item.seen = true
	changed()
	return N.Run(item.action)
end

-- What the action of an item does, said on hover; nil without one.
function N.ActionText(action)
	local name = type(action) == "string" and action:match("^(%a+)")
	local words = {
		today = { "Clic: Oggi nel terminale.", "Click: Today in the terminal." },
		sell = { "Clic: la scheda Vendi.", "Click: the Sell tab." },
		production = { "Clic: la scheda Produzione.", "Click: the Production tab." },
		market = { "Clic: prezzi e storico dell'oggetto.", "Click: the item's prices and history." },
		vendor = { "Clic: la scheda Arbitraggio sulla riga.", "Click: the Vendor flip tab on the line." },
		services = { "Clic: la scheda Servizi.", "Click: the Services tab." },
		options = { "Clic: le opzioni.", "Click: the options." },
		app = { "Clic: il link dell'app da copiare.", "Click: the app's link to copy." },
	}
	local w = name and words[name]
	return w and ns.T(w[1], w[2]) or nil
end

-- How long ago, short: "adesso", "12 min", "3 h", "2 g".
function N.Age(at, now)
	local s = math.max(0, (now or ns.Now()) - (tonumber(at) or 0))
	if s < 60 then return ns.T("adesso", "now") end
	if s < 3600 then return string.format("%d min", math.floor(s / 60)) end
	if s < 86400 then return string.format("%d h", math.floor(s / 3600)) end
	return string.format(ns.T("%d g", "%d d"), math.floor(s / 86400))
end

-- The login's one line, when the feed holds something not read yet (and
-- the option leaves it on): «3 novità — clic sul pulsante della
-- minimappa». nil otherwise.
function N.LoginLine()
	local db = ns.db
	if not db or db.settings.newsLine == false then return nil end
	local n = N.Unseen()
	if n == 0 then return nil end
	local where = db.settings.minimap ~= false and ns.T("clic sul pulsante della minimappa", "click the minimap button") or ns.T("scrivi /ac", "type /ac")
	if ns.Language() == "it" then return string.format("%d novità — %s", n, where) end
	return string.format("%d new — %s", n, where)
end

-- The number on the minimap button: news not read yet and the vendor
-- flips a fresh scan of this house found. The second value: whether any of
-- it is news (the badge is gold then, green for flips alone).
function N.BadgeCount()
	local news = N.Unseen()
	local flips = ns.Vendor and ns.Vendor.FreshCount and ns.Vendor.FreshCount() or 0
	return news + flips, news > 0
end

-- Items notified before the saved data was there join it.
ns.On("ADDON_LOADED", function(_, name)
	if name ~= ns.name or not ns.db then return end
	local list = store()
	for _, e in ipairs(N.pending) do list[#list + 1] = e end
	N.pending = {}
	N.Prune()
end)
