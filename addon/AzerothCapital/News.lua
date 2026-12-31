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
-- in N.session. Never part of the shared results: the list is for the
-- player.

local _, ns = ...
local N = { session = {}, pending = {} }
ns.News = N

N.MAX = 50          -- items kept
N.DAYS = 3          -- days an item is kept
N.REPEAT = 60       -- the same line again within a minute is the same item
N.SHORT = 110       -- characters of the line in the middle of the screen
N.LINE = 80         -- of an item said whole in the login's line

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
	-- What sold and what of it pays to make again (EarningsUI.lua).
	gold = function() return ns.EarningsUI and ns.EarningsUI.Open("goods") end,
	services = function() return ns.Terminal and ns.Terminal.ShowTab("services") end,
	crafters = function() return ns.Terminal and ns.Terminal.ShowTab("crafters") end,
	-- The same page, on the crafter who is back (Artisans.lua A.Here).
	back = function() return ns.ArtisansUI and ns.ArtisansUI.Back() end,
	-- The same page, with the network's question open.
	network = function() return ns.ArtisansUI and ns.ArtisansUI.Propose() end,
	-- The network's window, on the order that waits (Orders.lua).
	orders = function() return ns.Orders and ns.Orders.Show() end,
	options = function() return ns.Options and ns.Options.Open() ~= "none" end,
	-- The same, on the page with the key that posts (PostKey.lua).
	postkey = function()
		if not ns.Options then return false end
		ns.Options.ShowPage("advanced")
		return ns.Options.Open() ~= "none"
	end,
	-- The way to the merchant nearest to the player.
	seller = function() return ns.Places and ns.Places.Seller() ~= nil end,
	-- The next-step bar turned on (Hud.lua): offered by the news of the
	-- versions before 0.28, which the list may still hold.
	bar = function() return ns.Hud and ns.Hud.SetOn(true) end,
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

-- The item of a key goes: what it said is no longer true.
function N.Forget(key)
	local list = store() or N.pending
	local gone = false
	for i = #list, 1, -1 do
		if type(list[i]) == "table" and key and list[i].key == key then
			table.remove(list, i)
			gone = true
		end
	end
	if gone then changed() end
	return gone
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
		today = { "Clic: apre Oggi.", "Click: opens Today." },
		sell = { "Clic: Compravendita, Vendi.", "Click: Trade, Sell." },
		production = { "Clic: Professioni, Da creare e comprare.", "Click: Professions, To craft and buy." },
		market = { "Clic: prezzi e storico dell'oggetto.", "Click: the item's prices and history." },
		vendor = { "Clic: Sotto il prezzo del mercante, sulla riga.", "Click: Under merchant price, on the line." },
		gold = { "Clic: Il mio oro, quello che hai venduto.", "Click: My gold, what you sold." },
		services = { "Clic: la scheda Servizi.", "Click: the Services tab." },
		crafters = { "Clic: la pagina Artigiani.", "Click: the Crafters page." },
		back = { "Clic: la pagina Artigiani.", "Click: the Crafters page." },
		network = { "Clic: la pagina Artigiani.", "Click: the Crafters page." },
		orders = { "Clic: apre l'ordine.", "Click: opens the order." },
		options = { "Clic: le opzioni.", "Click: the options." },
		seller = { "Clic: ti porto dal mercante più vicino.", "Click: takes you to the nearest merchant." },
		bar = { "Clic: accende la barra del prossimo passo.", "Click: turns the next-step bar on." },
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
	-- One alone is said, where it is short: a count of one says nothing.
	for _, e in ipairs(n == 1 and N.Items() or {}) do
		if not e.seen and #ns.Plain(e.text) <= N.LINE and not e.text:find("\n", 1, true) then return e.text end
	end
	local where = db.settings.minimap ~= false and ns.T("clic sul pulsante della minimappa", "click the minimap button") or ns.T("scrivi /ac", "type /ac")
	return string.format(ns.T("%d novità — %s", "%d new — %s"), n, where)
end

-- The number on the minimap button: news not read yet and the vendor
-- flips a fresh scan of this house found. The second value: whether any of
-- it is news (the badge is gold then, green for flips alone).
function N.BadgeCount()
	local news = N.Unseen()
	local flips = ns.Vendor and ns.Vendor.FreshCount and ns.Vendor.FreshCount() or 0
	return news + flips, news > 0
end

-- ------------------------------------------------ alerts, notices, events

-- An alert in the middle of the screen, with a short sound (the option's),
-- kept in the news feed (no longer in the chat, where it was lost).
function ns.Alert(text)
	ns.Notify("alert", text, { urgent = true, sound = ns.db and ns.db.settings.alertSound ~= false })
end

-- Notices the app wrote at its last export (undercut auctions, …), in chat
-- (the terminal's Sell tab lists them too). At login they are part of the
-- day's one chat line (Session.lua).
function ns.ShowNotices(limit)
	local d = ns.AppFile()
	local list = d and d.notices or {}
	if #list == 0 then return 0 end
	ns.Print(string.format(ns.T("dall'app, %s", "from the app, %s"), ns.AgoText(ns.Now() - (d.generated or ns.Now()))) .. ":")
	for k = 1, math.min(#list, limit or #list) do
		-- What probably sold is good news, in green; the rest wants a look.
		-- Undercut but not worth chasing, in grey: its reason is in the text.
		local dot = list[k].kind == "sold" and "|cff66db80•|r " or list[k].kind == "undercut_hold" and "|cffb3a998•|r " or "|cffff9030•|r "
		print("  " .. dot .. ns.Plain(list[k].text))
	end
	if limit and #list > limit then
		print("  " .. string.format(ns.T("…e altri %d in Compravendita (/ac).", "…and %d more under Trade (/ac)."), #list - limit))
	end
	return #list
end

-- The next game event the app knows of within four days, as a sentence:
-- "Raids open: …: in 2 d 11 h." (nil when none).
function ns.NextEvent()
	local d = ns.AppFile()
	local now, best = ns.Now(), nil
	for _, e in ipairs(d and d.events or {}) do
		local at = tonumber(e.at)
		if at and at > now and at - now <= 4 * 86400 and type(e.title) == "string" and (not best or at < best.at) then
			best = { at = at, title = e.title }
		end
	end
	if not best then return nil end
	return ns.Plain(best.title) .. ": " .. ns.Until(best.at) .. "."
end

-- "tra 2 g 11 h" / "in 2 d 11 h", or "in corso" once started.
function ns.Until(at)
	local left = at - ns.Now()
	if left <= 0 then return ns.T("in corso", "under way") end
	local days, hours, minutes = math.floor(left / 86400), math.floor(left % 86400 / 3600), math.floor(left % 3600 / 60)
	if days > 0 then return string.format(ns.T("tra %d g %d h", "in %d d %d h"), days, hours) end
	if hours > 0 then return string.format(ns.T("tra %d h %d min", "in %d h %d min"), hours, minutes) end
	return string.format(ns.T("tra %d min", "in %d min"), minutes)
end

-- What a coming event (within two weeks, or started in the last two days)
-- does to `itemID`: 1 rising, -1 falling, with the event.
function ns.EventFor(itemID)
	local d = ns.AppFile()
	local now = ns.Now()
	for _, e in ipairs(d and d.events or {}) do
		local at = tonumber(e.at)
		local dir = type(e.items) == "table" and tonumber(e.items[itemID])
		if at and dir and at > now - 2 * 86400 and at - now <= 14 * 86400 then return dir, e end
	end
	return nil
end

-- The same in a sentence, with the direction ("Darkmoon Faire, in 9 d 8 h:
-- more demand is expected for this item."); nil when none.
function ns.EventText(itemID)
	local dir, e = ns.EventFor(itemID)
	if not dir then return nil end
	return string.format(dir > 0 and ns.T("%s, %s: per questo oggetto è attesa più domanda.", "%s, %s: more demand is expected for this item.")
		or ns.T("%s, %s: per questo oggetto è atteso un prezzo più basso.", "%s, %s: a lower price is expected for this item."), ns.Plain(e.title), ns.Until(tonumber(e.at))), dir
end

-- Items notified before the saved data was there join it.
ns.On("ADDON_LOADED", function(_, name)
	if name ~= ns.name or not ns.db then return end
	local list = store()
	for _, e in ipairs(N.pending) do list[#list + 1] = e end
	N.pending = {}
	N.Prune()
end)
