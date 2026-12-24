-- The guide around the player, case by case: a mailbox of identical
-- letters, an evening across midnight UTC, the interface hidden and shown
-- again, the close-all key in a fight, a language chosen after login,
-- Shift over a creature. Each case loads the addon anew. Run from this
-- directory: lua5.1 test_guide.lua

package.path = "./?.lua;" .. package.path

local print = print -- (the simulated client has its own)
local passed, failed = 0, 0
local function check(cond, what)
	if cond then passed = passed + 1 else failed = failed + 1 print("FAIL: " .. what) end
end
local function has(text, piece) return tostring(text):find(piece, 1, true) ~= nil end

local mock, ns, timers
local fighting, inside = false, false
-- `before`: what this case changes of the client before the addon loads.
local function fresh(before)
	mock = dofile("wow_mock.lua")
	timers = {}
	C_Timer = { After = function(_, f) timers[#timers + 1] = f end }
	GetLocale = function() return "enUS" end
	fighting, inside = false, false
	InCombatLockdown = function() return fighting end
	IsInInstance = function() return inside, inside and "party" or "none" end
	AzerothCapitalDB, AzerothCapitalAppData = nil, nil
	if before then before() end
	ns = mock.loadAddon("../AzerothCapital")
	mock.fire("ADDON_LOADED", "AzerothCapital")
	mock.fire("PLAYER_LOGIN")
end
local function run()
	for _ = 1, 500 do
		local f = table.remove(timers, 1)
		if not f then return end
		f()
	end
end

-- ------------------------------------------------------------ the mailbox
-- Auctions of one item sold (or expired) in the same hour leave letters
-- with the same sender, subject, gold and days left.
do
	local function letters(n, kind)
		mock.mail, mock.taken = {}, {}
		for i = 1, n do
			local left = 29.99 - i * 0.0002
			mock.mail[i] = kind == "sold"
				and { sender = "Alliance Auction House", subject = "Auction successful: Copper Bar", money = 9500, daysLeft = left, items = {}, invoice = { "seller", "Copper Bar", "Buyer", 10000, 10000, 0, 500, 0, 0, 0, 1 } }
				or { sender = "Alliance Auction House", subject = "Auction expired: Copper Bar", money = 0, daysLeft = left, items = { { itemID = 2840, count = 1 } } }
		end
		mock.fire("MAIL_CLOSED")
		mock.fire("MAIL_SHOW")
		run()
		mock.fire("MAIL_INBOX_UPDATE")
		run()
	end
	fresh()
	for _, kind in ipairs({ "sold", "expired" }) do
		for _, n in ipairs({ 2, 5, 10 }) do
			letters(n, kind)
			check(#mock.mail == 0 and #mock.taken == n and ns.Errands.mailLeft == nil, string.format("%d identical letters, %s: all of them collected (%d left)", n, kind, #mock.mail))
		end
	end
	-- A letter that never empties: tried twice, then left with its reason.
	local take, tries = TakeInboxMoney, 0
	TakeInboxMoney = function() tries = tries + 1 end
	letters(1, "sold")
	check(tries == 2 and #mock.mail == 1 and ns.Errands.mailLeft ~= nil, "one that cannot be taken: tried twice, then said: " .. tries)
	TakeInboxMoney = take
	-- Among others that can: they are taken all the same, by one opening.
	fresh()
	take, tries = TakeInboxMoney, 0
	TakeInboxMoney = function(i)
		if mock.mail[i].money == 7 then tries = tries + 1 return end
		return take(i)
	end
	mock.mail, mock.taken = {}, {}
	for i = 1, 6 do
		mock.mail[i] = { sender = "Alliance Auction House", subject = "Auction successful: Copper Bar", money = i == 2 and 7 or 9500, daysLeft = 29.9, items = {},
			invoice = { "seller", "Copper Bar", "Buyer", 10000, 10000, 0, 500, 0, 0, 0, 1 } }
	end
	mock.fire("MAIL_SHOW")
	run()
	check(#mock.mail == 1 and mock.mail[1].money == 7 and tries == 2, string.format("one of six that cannot be taken: the other five are (%d left, %d tries)", #mock.mail, tries))
	TakeInboxMoney = take
end

-- ------------------------------------------- each letter recorded, once
-- What the mailbox tells of sales and of goods returned: a letter is known
-- by its own time, not by its hour.
do
	local DAY = 86400
	local HOUR = 490277 * 3600
	local letters
	local function sale(at) return { at = at, money = 18050, items = {}, invoice = { "seller", "Peacebloom", "Somebody", 19000, 19000, 0, 950, 0, 0, 0, 20 } } end
	local function back(at) return { at = at, money = 0, subject = "Auction expired: Peacebloom", items = { { itemID = 2447, count = 20 } } } end
	-- The mailbox as it stands: `frozen`, the days left of the first read.
	local function read(frozen)
		mock.mail = {}
		for _, l in ipairs(letters) do
			l.left = frozen and l.left or 30 - (mock.now - l.at) / DAY
			mock.mail[#mock.mail + 1] = { sender = "Auction House", subject = l.subject, money = l.money, daysLeft = l.left, items = l.items, invoice = l.invoice }
		end
		mock.fire("MAIL_INBOX_UPDATE")
		run()
	end
	local function open(now)
		mock.now = now
		mock.fire("MAIL_SHOW")
		run()
		read()
	end
	local function count(kind)
		local c, n = ns.Char(), 0
		if kind == "back" then
			for _ in pairs(c.mailEnds or {}) do n = n + 1 end
			return n
		end
		for _, e in ipairs(c.invoices or {}) do if e.kind == kind then n = n + 1 end end
		return n
	end
	local function start()
		fresh(function() mock.now = HOUR end)
		AzerothCapitalDB.settings.autoMail = false
		ns.Errands.AutoOn = function() return false end
		letters = {}
	end
	-- Six lots at one price sold in one hour, the mailbox emptied each
	-- quarter: six sales; six lots returned: six ends.
	for _, kind in ipairs({ "sale", "back" }) do
		start()
		for visit = 0, 2 do
			local now = HOUR + 300 + visit * 900
			letters = kind == "sale" and { sale(now - 300), sale(now - 200) } or { back(now - 300), back(now - 200) }
			open(now)
			mock.now = now + 60
			read()
			letters = {}
			read()
			mock.fire("MAIL_CLOSED")
		end
		check(count(kind) == 6, kind .. ": six letters in three visits, six recorded: " .. count(kind))
	end
	start()
	-- The app keys them as before: the hour, and the copy's number.
	letters = { sale(HOUR + 10), sale(HOUR + 10), sale(HOUR + 100) }
	open(HOUR + 200)
	local c = ns.Char()
	check(c.invoices[1].id == "sale|Peacebloom|20|18050||490277#1" and c.invoices[3].id == "sale|Peacebloom|20|18050||490277#3", "numbered within the hour: " .. tostring(c.invoices[3] and c.invoices[3].id))
	-- Read again and again, across the hour, days later: no more of them.
	for _, at in ipairs({ HOUR + 201, HOUR + 3599, HOUR + 3601, HOUR + 5 * DAY + 7 }) do
		mock.fire("MAIL_CLOSED")
		open(at)
		mock.now = at + 1
		read()
	end
	check(count("sale") == 3, "left in the mailbox and read ten times: three: " .. count("sale"))
	-- The days left not worked out again while the mailbox stays open.
	start()
	letters = { sale(HOUR + 3500) }
	open(HOUR + 3540)
	mock.now = HOUR + 3540 + 300
	read(true)
	check(count("sale") == 1, "the same days left five minutes on, past the hour: one letter: " .. count("sale"))
	-- A letter an earlier version kept (to the hour, minutes off): known.
	start()
	c = ns.Char()
	c.invoices = { { kind = "sale", item = "Peacebloom", n = 20, amount = 18050, cut = 950, at = HOUR + 600, id = "sale|Peacebloom|20|18050||490277#1" } }
	letters = { sale(HOUR + 100) }
	open(HOUR + 700)
	check(count("sale") == 1, "one kept by the version before is not kept twice: " .. count("sale"))
	letters = { sale(HOUR + 100), sale(HOUR + 800) }
	mock.now = HOUR + 900
	read()
	check(count("sale") == 2, "and another of the same hour is: " .. count("sale"))
	-- Sixty lots taken by one buyer in one go: the mailbox shows fifty, and
	-- the other ten once those are taken.
	start()
	local waiting = 10
	GetInboxNumItems = function() return #mock.mail, #mock.mail + waiting end
	for _ = 1, 50 do letters[#letters + 1] = sale(HOUR + 100) end
	open(HOUR + 200)
	letters = {}
	read()
	waiting = 0
	for _ = 1, 10 do letters[#letters + 1] = sale(HOUR + 100) end
	mock.now = HOUR + 260
	read()
	read()
	check(count("sale") == 60, "sixty letters of one second, fifty shown at a time: " .. count("sale"))
end

-- ------------------------------------------- an evening across midnight UTC

do
	local DAY = 20434 * 86400
	-- Gold made minute by minute between two hours of the day.
	local function evening(from, to, gold)
		mock.now = DAY + from * 3600
		fresh(function() mock.now = DAY + from * 3600 end)
		local steps = math.floor((to - from) * 60)
		for _ = 1, steps do
			mock.now = mock.now + 60
			mock.player.money = mock.player.money + math.floor(gold / steps)
			mock.fire("PLAYER_MONEY")
			mock.fire("BAG_UPDATE_DELAYED")
		end
		return ns.Recap.Summary(true)
	end
	local whole = evening(18, 20.25, 120000)
	local across = evening(-2, 0.25, 120000)
	check(whole and across and whole.hour and math.abs(across.hour - whole.hour) < whole.hour * 0.02, string.format("2 h 15 and 12g: as much an hour across midnight UTC as inside a day: %s and %s", tostring(across and across.hour), tostring(whole and whole.hour)))
	-- The same at the logout, for the card of the next login; after a
	-- /reload the seconds of the evening before are not lost.
	mock.fire("PLAYER_LOGOUT")
	local kept = ns.Char().recap
	check(kept and kept.s and kept.s > 7000 and kept.s < 7300, "the seconds before midnight are kept with the day's gold: " .. tostring(kept and kept.s))
	kept.pending = true
	local later = ns.Recap.Summary(false)
	check(later and math.abs(later.hour - whole.hour) < whole.hour * 0.02, "and the card of the next login says the same: " .. tostring(later and later.hour))
end

-- --------------------------- the interface hidden and shown again (Alt+Z)
-- As the game does it: a frame's OnShow and OnHide run when it becomes
-- visible or not, its parents' too.
do
	local visible
	fresh(function()
		local kids, parents, create = {}, {}, CreateFrame
		visible = function(f)
			while f do
				if not f.shown then return false end
				f = parents[f]
			end
			return true
		end
		local function walk(f, on)
			local h = rawget(f, on and "OnShow" or "OnHide")
			if h then h(f) end
			for _, k in ipairs(kids[f] or {}) do if k.shown then walk(k, on) end end
		end
		local function show(f)
			if f.shown then return end
			local seen = parents[f] == nil or visible(parents[f])
			f.shown = true
			if seen then walk(f, true) end
		end
		local function hide(f)
			if not f.shown then return end
			local seen = visible(f)
			f.shown = false
			if seen then walk(f, false) end
		end
		UIParent.shown, UIParent.Show, UIParent.Hide = true, show, hide
		CreateFrame = function(kind, name, parent, template)
			local f = create(kind, name, parent, template)
			if type(parent) == "table" then
				parents[f] = parent
				kids[parent] = kids[parent] or {}
				table.insert(kids[parent], f)
			end
			f.Show, f.Hide = show, hide
			f.HookScript = function(self, script, fn)
				local was = rawget(self, script)
				self[script] = function(...)
					if was then was(...) end
					fn(...)
				end
			end
			return f
		end
	end)
	AzerothCapitalDB.settings.stepBar = true
	local U = ns.Hud
	U.Update()
	check(visible(U.frame), "the bar on")
	UIParent:Hide()
	mock.fire("ZONE_CHANGED_NEW_AREA")
	check(not visible(U.frame), "Alt+Z hides it with the rest")
	UIParent:Show()
	check(visible(U.frame) and not U.away, "a zone crossed meanwhile: back with the interface")
	UIParent:Hide()
	fighting = true
	mock.fire("PLAYER_REGEN_DISABLED")
	fighting = false
	mock.fire("PLAYER_REGEN_ENABLED")
	UIParent:Show()
	check(visible(U.frame), "a fight meanwhile: back too")
	U.frame:Hide()
	check(U.away == true, "closed by the player: away, as before")
	mock.fire("ZONE_CHANGED_NEW_AREA")
	check(not U.frame.shown, "and it stays away")
end

-- ------------------------------------------ the close-all key, in a fight

do
	local blocked = {}
	fresh(function()
		-- A frame that holds a secure button refuses these in a fight.
		local create, parents, guarded = CreateFrame, {}, {}
		local function guard(f, name)
			for _, m in ipairs({ "Show", "Hide", "SetPoint", "ClearAllPoints", "SetSize", "SetScale", "SetAttribute" }) do
				local was = f[m]
				rawset(f, m, function(self, ...)
					if fighting then
						blocked[#blocked + 1] = tostring(name) .. ":" .. m
						return
					end
					return was(self, ...)
				end)
			end
		end
		CreateFrame = function(kind, name, parent, template)
			local f = create(kind, name, parent, template)
			parents[f] = parent
			rawset(f, "caseName", name)
			if name == "AzerothCapitalStepBar" then
				-- Its OnShow and OnHide run, as in the game.
				f.shown = true
				rawset(f, "Show", function(self)
					if self.shown then return end
					self.shown = true
					if rawget(self, "OnShow") then self.OnShow(self) end
				end)
				rawset(f, "Hide", function(self)
					if not self.shown then return end
					self.shown = false
					if rawget(self, "OnHide") then self.OnHide(self) end
				end)
			end
			if type(template) == "string" and template:find("SecureActionButton", 1, true) then
				local x = f
				while type(x) == "table" and x ~= UIParent do
					if not guarded[x] then
						guarded[x] = true
						guard(x, rawget(x, "caseName"))
					end
					x = parents[x]
				end
			end
			return f
		end
	end)
	AzerothCapitalDB.settings.stepBar = true
	ns.Hud.Update()
	ns.Terminal.Show()
	local bar, terminal = _G.AzerothCapitalStepBar, _G.AzerothCapitalTerminal
	check(bar.shown and terminal.shown, "the bar and the terminal open")
	AzerothCapital_CloseAll()
	check(not bar.shown and not terminal.shown, "the key closes both")
	mock.fire("PLAYER_REGEN_DISABLED")
	fighting = true
	blocked = {}
	AzerothCapital_CloseAll()
	check(#blocked == 0 and not bar.shown, "pressed in a fight: nothing asked of the game: " .. table.concat(blocked, " "))
	fighting = false
	mock.fire("PLAYER_REGEN_ENABLED")
	AzerothCapital_CloseAll()
	check(bar.shown and terminal.shown, "after it, the key brings both back")
	mock.fire("PLAYER_REGEN_DISABLED")
	fighting = true
	blocked = {}
	ns.Command("windows")
	check(#blocked == 0, "/ac windows in a fight: nothing blocked: " .. table.concat(blocked, " "))
	local placed, reset = 0, ns.Terminal.ResetPlace
	ns.Terminal.ResetPlace = function() placed = placed + 1 return reset() end
	fighting = false
	mock.fire("PLAYER_REGEN_ENABLED")
	check(placed == 1, "and the terminal goes to its place after it")
	ns.Terminal.ResetPlace = reset
	ns.Hud.away = nil
	ns.Hud.Update()
	AzerothCapital_CloseAll()
	inside = true
	AzerothCapital_CloseAll()
	check(not bar.shown, "in a dungeon the key does not bring the bar")
end

-- ------------------------------------------ a language, chosen after login

do
	fresh(function()
		GetLocale = function() return "deDE" end
		AzerothCapitalDB = { schema = 2, settings = { lang = "en" }, characters = {} }
	end)
	local function said(run_)
		local n = #mock.printed
		run_()
		local out = {}
		for i = n + 1, #mock.printed do out[#out + 1] = mock.printed[i] end
		return table.concat(out, "\n")
	end
	check(ns.Language() == "en", "a German client whose player chose English")
	check(has(said(function() ns.Options.SetLanguage("de") end), "Deutsch: after /reload."), "German chosen in the options: it says when")
	check(has(said(function() ns.Options.SetLanguage("auto") end), "Deutsch: after /reload."), "«Automatic» too: the client's")
	check(has(said(function() ns.Command("lang auto") end), "Deutsch: after /reload."), "and from the chat")
	check(not has(said(function() ns.Options.SetLanguage("it") end), "/reload") and ns.Language() == "it", "Italian is spoken at once")
end

-- --------------------------------------------------- Shift on a tooltip

do
	fresh()
	Enum.TooltipDataType = Enum.TooltipDataType or { Item = 0, Unit = 2 }
	GameTooltip = GameTooltip or {}
	local kind, drawn = nil, 0
	GameTooltip.IsShown = function() return true end
	GameTooltip.IsTooltipType = function(_, t) return t == kind end
	GameTooltip.RefreshData = function() drawn = drawn + 1 end
	kind = Enum.TooltipDataType.Item
	mock.fire("MODIFIER_STATE_CHANGED", "LSHIFT", 1)
	check(drawn == 1, "an item's: drawn again with more")
	kind = 2
	mock.fire("MODIFIER_STATE_CHANGED", "LSHIFT", 0)
	check(drawn == 1, "a creature's: left alone")
end

print(string.format("guide tests: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
