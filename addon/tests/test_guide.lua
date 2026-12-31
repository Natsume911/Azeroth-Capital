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

-- ------------------------------- the app's prices, days old, and a new scan
-- (Market.lua ns.AppAside.)
do
	local HOUR, DAY = 3600, 86400
	local ELIXIR, FLASK, HERB, ORE = 4368, 4369, 2447, 2770
	local held, market = {}, nil
	-- The world: a character with ten elixirs, the app's file made `hours`
	-- ago, a scan of `house` made `ago` seconds ago with the elixir at five
	-- times the app's price and the herb no bargain any more.
	local function world(hours, ago, house, more)
		held = { [ELIXIR] = 10 }
		fresh(function()
			GetLocale = function() return "enUS" end
			C_Container = C_Container or {}
		end)
		mock.player.money = 5000000
		for id, name in pairs({ [ELIXIR] = "Demo Elixir", [FLASK] = "Demo Flask", [HERB] = "Peacebloom", [ORE] = "Copper Ore" }) do
			mock.itemInfo[id], mock.cachedItems[id] = { name, 1, 20, 0, 20, 100, 0, 1, 0 }, true
		end
		C_Item.GetItemCount = function(id) return held[id] or 0 end
		C_Container.GetContainerNumSlots = function(bag) return bag == 0 and 4 or 0 end
		C_Container.GetContainerItemInfo = function(bag, slot)
			if bag == 0 and slot == 1 and (held[ELIXIR] or 0) > 0 then return { itemID = ELIXIR, stackCount = held[ELIXIR], hyperlink = "|Hitem:4368|h[Demo Elixir]|h", isBound = false } end
		end
		ns.db.settings.autoScan = false
		ns.Char().professions = {}
		market = ns.Scan.Market()
		local at = mock.now - hours * HOUR
		local app = { version = 3, generated = at, basis = at, priced = at, market = market, prices = { [ELIXIR] = { 20000, 19000, 600 }, [HERB] = { 200, 190, 9000 } }, usual = {}, notices = {}, events = {},
			chars = { [UnitGUID("player")] = {
				posts = { { i = ELIXIR, n = 10, min = 15000, normal = 19000, max = 30000, name = "Demo Elixir" } },
				deals = { { i = HERB, n = 5, max = 100, sell = 200, p = 400, u = 5, sold = 60, name = "Peacebloom" } }, shopping = {}, crafts = {},
			} } }
		for k, v in pairs(more or {}) do app[k] = v end
		AzerothCapitalAppData = app
		if ago then
			ns.db.scan = { at = mock.now - ago, market = house or market, listings = 6000,
				items = { [ELIXIR] = { 100000, 300, 60, 100000, { 100000, 300 } }, [FLASK] = { 5000, 340, 60, 5100, { 5000, 40, 5100, 300 } }, [HERB] = { 190, 500, 60, 195, { 190, 500 } } } }
		end
		ns.Touch()
		return app
	end
	-- All a player reads, in one text.
	local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
	local function read()
		ns.Touch()
		local out = {}
		local function add(...) for i = 1, select("#", ...) do out[#out + 1] = plain((select(i, ...))) end end
		local h = ns.Home.Hero()
		add(h.title, h.detail, h.figures, h.button and h.button.label)
		for _, t in ipairs(ns.Session.Tasks()) do add(t.key, t.title, t.detail) end
		for _, r in ipairs(ns.Home.Ranking("all", 12)) do add(r.kind, r.what, r.why, r.gold) end
		for _, id in ipairs({ ELIXIR, FLASK, HERB }) do
			local v = ns.Native.Verdict(id)
			add(id, v and v.text, ns.GetPrice(id))
			local w = ns.Guard.SellPrice(id, 5)
			add(w and w.price, ns.Queue.AdvisedDuration(id, 5, w and w.price))
		end
		for _, e in ipairs(ns.Queue.BuyList()) do add("buy", e.i, e.need, e.max) end
		for _, e in ipairs(ns.Queue.PostList()) do add("post", e.i, e.need, e.min, e.normal, e.max) end
		for _, e in ipairs(ns.Queue.Deals()) do add("deal", e.i, e.n, e.max) end
		add(ns.Terminal.PricesText(), ns.Terminal.HeaderLine())
		return table.concat(out, "\n")
	end
	local app = world(72, 300)
	local with = read()
	check(ns.AppData() == nil and ns.AppAside() and ns.AppFile() == app and #ns.Lists().posts == 0, "three days old, scanned five minutes ago: the app's advice stands aside")
	AzerothCapitalAppData = nil
	local alone = read()
	check(with == alone, "and everything advised is what the addon says without the app:\n" .. with .. "\n-- without:\n" .. alone)
	AzerothCapitalAppData = app
	ns.Touch()
	local w = ns.Guard.SellPrice(ELIXIR, 10)
	check(w and w.price > 90000, "the elixir is put up at today's price, not at a fifth of it: " .. tostring(w and w.price))
	local note = plain(ns.Session.Card().note)
	check(note == "The app's data is 3 days old: the prices are your own scan's. Open the app, then Sync (/ac sync).", "said once, where its age is said: " .. note)
	check(ns.Terminal.SyncState() == "sync", "the button still syncs, it does not offer the app to one who has it")
	check(ns.NeedsApp({ "A", "The plan" }) == "The plan: needs new data from the app: open it, then Sync (/ac sync).", "nor does what needs it: " .. ns.NeedsApp({ "A", "The plan" }))

	-- What does not age is still the app's.
	world(72, 300, nil, { excluded = { [ORE] = true }, paid = { [ELIXIR] = { c = 12000, n = 10 } }, routes = { { zone = "Durotar", map = 1411, points = { { 10, 20, "x" } } } },
		update = { v = "9.9.9", cur = "0.29.0" }, notices = { { kind = "sold", text = "Sold" } }, events = { { at = mock.now + DAY, title = "Raids open", items = { [HERB] = 1 } } },
		recipes = { [2555] = { n = "Swiftness Potion", f = "alchemy", o = 2459, p = 500, c = 900, d = 20, w = "Somebody" } } })
	local mine = AzerothCapitalAppData.chars[UnitGUID("player")]
	mine.goal, mine.plan = { t = 1000000, d = 30, chip = "usual", at = mock.now }, { reserve = 0.4, gold = 100, who = UnitGUID("player") }
	ns.Touch()
	check(ns.AppAside() and ns.Never.Is(ORE), "what the player never wants offered")
	check((ns.Paid(ELIXIR, 10) or {}).unit == 12000, "what the bags were paid: " .. tostring((ns.Paid(ELIXIR, 10) or {}).unit))
	check(ns.Goal.FromApp() == "set" and ns.Char().goal.t == 1000000, "the goal set in the app")
	ns.Session.startMoney = 5000000
	local _, reserve, _, base, share = ns.Sets.Budget()
	check(share == 0.4 and base == 5000000 and reserve == 2000000, "the share kept in reserve, of the gold there is, not of the old plan's: " .. tostring(base))
	check(#ns.MapPins.For(1411).points > 0, "the routes")
	check(ns.Session.UpdateLine() ~= nil and ns.NextEvent() ~= nil and ns.EventFor(HERB) == 1, "a new version, the events to come")
	check(ns.ShowNotices() == 1, "its notices, asked for, with their age")
	local a = ns.RecipeItems.Advice(2555)
	check(a and a.teaches == "Swiftness Potion" and a.profit == nil, "what an item teaches, not what it earned three days ago")

	-- When it does not stand aside.
	local function stays(hours, ago, house, why)
		local d = world(hours, ago, house)
		check(ns.AppData() == d and not ns.AppAside() and #ns.Lists().posts == 1, why)
	end
	stays(72, nil, nil, "days old, with no scan of one's own: the app's, as before")
	stays(72, 80 * HOUR, nil, "nor with a scan older than it")
	stays(72, 300, "eu/normal/neutral", "nor with a scan of the other house")
	stays(20, 300, nil, "nor under a day old")

	-- The hour it turns a day old, with nothing else moving.
	world(23, 300)
	local price = ns.Guard.Ask(ELIXIR)
	local s, wide, p = ns.Stamp(), ns.WideStamp(), ns.PriceStamp()
	check(ns.Stamp() == s and ns.PriceStamp() == p and ns.Queue.BandFor(ELIXIR).normal == 19000, "23 hours old: its price for the elixir")
	mock.now = mock.now + 2 * HOUR
	check(ns.Stamp() ~= s and ns.WideStamp() ~= wide and ns.PriceStamp() ~= p, "the stamps move")
	check(ns.AppAside() and ns.Queue.BandFor(ELIXIR) == nil and ns.Guard.Ask(ELIXIR) == price, "and what was kept is worked out again")
	check(ns.Steady(function()
		local before = ns.AppAside()
		mock.now = mock.now - 2 * HOUR
		return before == ns.AppAside()
	end), "one answer from the start to the end of a piece of work")

	-- Sales a day do not age as prices do: what the app measured here still
	-- says more than how many are on sale.
	world(72, 300, nil, { sales = { from = "observed" } })
	local sold = select(3, ns.GetPrice(ELIXIR))
	check(sold and math.abs(sold - 60) < 6 and ns.SalesSource(ELIXIR) == "app" and ns.SalesNote(ELIXIR) == "measured here", "the sales measured here: " .. tostring(sold))
	world(72, 300, nil, { sales = { from = "regional" } })
	check(ns.SalesSource(ELIXIR) == "listed", "an estimate for the region is not one")
end

-- ------------------------------- a step of the app's plan: is it still to do
-- (Session.lua S.StillToDo.) A table of cases for each kind of step: as
-- the app wrote it, done, done in part, no more there, too poor, on its
-- cooldown, at another auction house. What the guide says first, its
-- figure, the tooltip and the key at the auction house say the same.
do
	local ELIXIR, HERB, VIAL, BREW, SLOW = 4368, 2447, 3371, 2330, 17187
	local SCAN = { [ELIXIR] = { 20000, 300, 60, 20000, { 11000, 20, 20000, 280 } }, [HERB] = { 100, 5000, 60, 100, { 100, 5000 } } }
	local DEAR = { [ELIXIR] = { 19000, 300, 60, 20000, { 19000, 300 } }, [HERB] = { 100, 5000, 60, 100, { 100, 5000 } } }
	local NOHERB = { [ELIXIR] = { 20000, 300, 60, 20000, { 20000, 300 } }, [HERB] = { 900, 5000, 60, 100, { 900, 5000 } } }
	local bags, bank, house
	-- The world of a case: `c.bags`, `c.bank`, `c.money`, `c.house` (where the
	-- character is), `c.scan` (its own, newer than the app's prices),
	-- `c.bought`, `c.made`, `c.posted` (units since the plan), `c.running` (a
	-- cooldown), `c.lists` (the app's), `c.first` (its first step).
	local function world(c)
		bags, bank, house = c.bags or {}, c.bank or {}, c.house
		fresh(function()
			UnitFactionGroup = function() return "Alliance" end
			C_Spell = C_Spell or {}
			C_Spell.GetSpellName = function(id) return ({ [BREW] = "Demo Brew", [SLOW] = "Transmute: Demo" })[id] end
		end)
		local market = ns.Scan.Market()
		ns.CurrentHouse = function() return house or "faction" end
		mock.player.money = c.money or 5000000
		for id, name in pairs({ [ELIXIR] = "Demo Elixir", [HERB] = "Peacebloom", [VIAL] = "Empty Vial" }) do
			mock.itemInfo[id], mock.cachedItems[id], mock.commodities[id] = { name, 1, 20, 0, 20, 100, 7, 1, 0 }, true, true
		end
		C_Item.GetItemCount = function(id, all) return (bags[id] or 0) + (all and bank[id] or 0) end
		C_Container.GetContainerNumSlots = function(bag) return bag == 0 and 4 or 0 end
		C_Container.GetContainerItemInfo = function(bag, slot)
			local id = bag == 0 and ({ ELIXIR, HERB, VIAL })[slot]
			if id and (bags[id] or 0) > 0 then return { itemID = id, stackCount = bags[id], hyperlink = "|Hitem:" .. id .. "|h[x]|h", isBound = false } end
		end
		ns.db.settings.autoScan = false
		local me, guid = ns.Char(), UnitGUID("player")
		me.professions, me.recipes = { { name = "Alchemy", rank = 300, max = 300 } }, { [BREW] = true, [SLOW] = true }
		for spell, name in pairs({ [BREW] = "Demo Brew", [SLOW] = "Transmute: Demo" }) do
			ns.db.schematics[spell] = { name = name, prof = "Alchemy", out = ELIXIR, n = 1, r = { { HERB, 2 } } }
		end
		me.cooldowns = c.running and { [SLOW] = mock.now + 36000 } or nil
		ns.db.produced = c.made and { { at = mock.now - 10, c = guid, s = c.first.s, n = c.made } } or {}
		me.posts = c.posted and { string.format("9401:%d:%d:19000:%d:24:0::::f", ELIXIR, c.posted, mock.now - 10) } or {}
		local at = mock.now - 3600
		AzerothCapitalAppData = { version = 3, generated = at, basis = at, priced = at, market = market, prices = { [ELIXIR] = { 20000, 19000, 60 }, [HERB] = { 100, 95, 900 } }, usual = {}, notices = {}, events = {} }
		local lists = { posts = {}, deals = {}, shopping = {}, crafts = {}, resales = {}, carry = {}, plan = { gold = c.money or 5000000, reserve = 0 }, today = { lines = 1, mean = 1000, first = c.first } }
		for k, v in pairs(c.lists or {}) do lists[k] = v end
		AzerothCapitalAppData.chars = { [guid] = lists }
		ns.Queue.Ledger()
		if c.bought then ns.Queue.Record(ELIXIR, c.bought, 11000 * c.bought, c.rs and true or nil) ns.Queue.Log().log[1].rs = c.rs end
		if c.scan then ns.db.scan = { at = mock.now - 60, market = ns.Scan.Market(), listings = 6000, items = c.scan } end
		ns.Touch() ns.Moved()
	end
	local FLIP = { k = "flip", i = ELIXIR, s = 0, n = 5, g = 60000, v = 35000, t = "Buy 5× Demo Elixir and post them again" }
	local DEAL = { deals = { { i = ELIXIR, n = 5, max = 12000, sell = 20000, p = 40000, u = 5, sold = 60, name = "Demo Elixir" } } }
	local SELL = { k = "sell", i = ELIXIR, s = 0, n = 20, g = 0, v = 100000, t = "Sell 20× Demo Elixir" }
	local POST = { posts = { { i = ELIXIR, n = 20, min = 15000, normal = 19000, max = 30000, name = "Demo Elixir" } } }
	local CRAFT = { k = "craft", i = ELIXIR, s = BREW, n = 10, g = 2000, v = 180000, t = "Buy the materials and craft 10× Demo Elixir" }
	local BATCH = { crafts = { { spell = BREW, n = 10, profit = 180000, name = "Demo Brew", r = { { i = HERB, n = 2 } } } },
		shopping = { { i = HERB, n = 20, max = 150, name = "Peacebloom", u = { { s = BREW, n = 20 } } } } }
	local ONCE = { k = "cooldown", i = ELIXIR, s = SLOW, n = 1, g = 0, v = 18000, t = "Craft 1× Transmute: Demo (cooldown ready)" }
	local SLOWLY = { crafts = { { spell = SLOW, n = 1, profit = 18000, name = "Transmute: Demo", r = { { i = HERB, n = 2 } } } } }
	local RESALE = { k = "resale", i = ELIXIR, s = 0, n = 8, g = 40000, v = 80000, t = "Buy 8× Demo Elixir from the merchant and sell them at auction" }
	local GOODS = { resales = { { i = ELIXIR, n = 8, buy = 5000, net = 15000, sell = 20000, sold = 60, m = "Demo Merchant", name = "Demo Elixir" } } }
	local CARRY = { k = "carry", i = ELIXIR, s = 0, n = 5, g = 60000, v = 35000, t = "Buy 5× Demo Elixir and sell them at the other auction house" }
	local function trade(at, to) return { carry = { { i = ELIXIR, n = 5, max = 12000, sell = 20000, p = 40000, at = at, to = to, name = "Demo Elixir" } } } end

	-- { what, the world, the units still to do, its place or why none, the
	-- words of the step }.
	local cases = {
		{ "a bargain", { first = FLIP, lists = DEAL, scan = SCAN }, 5, "auction", "Buy 5× Demo Elixir" },
		{ "3 of 5 bought", { first = FLIP, lists = DEAL, scan = SCAN, bought = 3 }, 2, "auction", "Buy 2× Demo Elixir and post them again" },
		{ "all of it bought", { first = FLIP, lists = DEAL, scan = SCAN, bought = 5 }, 0, "done" },
		{ "none left at that price", { first = FLIP, lists = DEAL, scan = DEAR }, 0, "gone" },
		{ "a bargain and no gold", { first = FLIP, lists = DEAL, scan = SCAN, money = 100 }, 0, "gold" },
		{ "the gold for two", { first = FLIP, lists = DEAL, scan = SCAN, money = 25000 }, 2, "auction", "Buy 2× " },
		{ "a bargain, at Blackwater", { first = FLIP, lists = DEAL, house = "neutral" }, 5, "auction", "Buy 5× Demo Elixir and post them again · auction house: Alliance", "alliance" },
		{ "goods to sell", { first = SELL, lists = POST, bags = { [ELIXIR] = 60 } }, 20, "auction", "Sell 20× Demo Elixir" },
		{ "5 of 20 posted", { first = SELL, lists = POST, bags = { [ELIXIR] = 55 }, posted = 5 }, 15, "auction", "Sell 15× Demo Elixir" },
		{ "all 20 posted, 40 left in the bags", { first = SELL, lists = POST, bags = { [ELIXIR] = 40 }, posted = 20 }, 0, "done" },
		{ "in the bank", { first = SELL, lists = POST, bank = { [ELIXIR] = 20 } }, 20, "bank", "Sell 20× Demo Elixir · take it from the bank first" },
		{ "no gold for a deposit", { first = SELL, lists = POST, bags = { [ELIXIR] = 20 }, money = 0 }, 0, "gold" },
		{ "goods to sell, at Blackwater", { first = SELL, lists = POST, bags = { [ELIXIR] = 20 }, house = "neutral" }, 20, "auction", "Sell 20× Demo Elixir · auction house: Alliance", "alliance" },
		{ "a craft, its materials to buy", { first = CRAFT, lists = BATCH, scan = SCAN }, 10, "auction", "Craft 10 Demo Brew" },
		{ "a craft, its materials bought", { first = CRAFT, lists = BATCH, scan = SCAN, bags = { [HERB] = 20 } }, 10, "craft", "Craft 10 Demo Brew" },
		{ "7 of 10 made", { first = CRAFT, lists = BATCH, scan = SCAN, bags = { [HERB] = 6 }, made = 7 }, 3, "craft", "Craft 3 Demo Brew" },
		{ "all of them made", { first = CRAFT, lists = BATCH, scan = SCAN, made = 10 }, 0, "done" },
		{ "its materials in the bank", { first = CRAFT, lists = BATCH, scan = SCAN, bank = { [HERB] = 20 } }, 10, "bank", "Craft 10 Demo Brew · take the materials from the bank first" },
		{ "its materials too dear now", { first = CRAFT, lists = BATCH, scan = NOHERB }, 0, "gone" },
		{ "a craft and no gold", { first = CRAFT, lists = BATCH, scan = SCAN, money = 100 }, 0, "gold" },
		{ "the gold for four", { first = CRAFT, lists = BATCH, scan = SCAN, money = 900 }, 4, "auction", "Craft 4 Demo Brew" },
		{ "its materials to buy, at Blackwater", { first = CRAFT, lists = BATCH, house = "neutral" }, 10, "auction", "Craft 10 Demo Brew · auction house: Alliance", "alliance" },
		{ "its materials in the bags, at Blackwater", { first = CRAFT, lists = BATCH, house = "neutral", bags = { [HERB] = 20 } }, 10, "craft", "Craft 10 Demo Brew" },
		{ "a cooldown ready", { first = ONCE, lists = SLOWLY, bags = { [HERB] = 2 } }, 1, "craft", "Craft 1 Transmute: Demo" },
		{ "a cooldown running", { first = ONCE, lists = SLOWLY, bags = { [HERB] = 2 }, running = true }, 0, "cooldown" },
		{ "goods of a merchant", { first = RESALE, lists = GOODS }, 8, "merchant", "Buy 8× Demo Elixir from the merchant" },
		{ "6 of 8 bought and posted", { first = RESALE, lists = GOODS, bought = 6, rs = true, posted = 6 }, 2, "merchant", "Buy 2× Demo Elixir from the merchant" },
		{ "all 8 bought and posted", { first = RESALE, lists = GOODS, bought = 8, rs = true, posted = 8 }, 0, "done" },
		{ "to carry from here", { first = CARRY, lists = trade("alliance", "neutral"), scan = SCAN }, 5, "auction", "Buy 5× Demo Elixir" },
		{ "to carry from the other house", { first = CARRY, lists = trade("neutral", "alliance") }, 5, "auction", "Buy 5× Demo Elixir and sell them at the other auction house · auction house: Blackwater (neutral)", "neutral" },
	}
	local function plain(s) return (tostring(s):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end
	for _, c in ipairs(cases) do
		local what, w, n, place, words, elsewhere = c[1], c[2], c[3], c[4], c[5], c[6]
		world(w)
		local step = ns.Session.PlanStep()
		local task = ns.Session.Tasks()[1]
		task = task and task.key == "plan" and task or nil
		if n == 0 then
			check(step == nil and task == nil, what .. ": not said again: " .. tostring(task and task.title))
			check(ns.Session.StillToDo and select(2, ns.Session.StillToDo(w.first)) == place, what .. ": why: " .. tostring(ns.Session.StillToDo and select(2, ns.Session.StillToDo(w.first))))
		else
			check(step and step.n == n and task and task.place == place and task.house == elsewhere, string.format("%s: %d at the %s: %s, %s, %s", what, n, place, tostring(step and step.n), tostring(task and task.place), tostring(task and task.house)))
			check(task and has(task.title, words), what .. ": its words: " .. tostring(task and task.title))
			check(step and step.v == math.floor(w.first.v * n / w.first.n + 0.5), what .. ": its share of the gain: " .. tostring(step and step.v))
		end
		-- The tooltip of what is sold: the same units.
		if w.first.k == "sell" and (bags[ELIXIR] or 0) > 0 and (n > 0 or place == "done") then
			local v = ns.Native.Verdict(ELIXIR)
			if n == 0 then check(not (v and v.kind == "sell"), what .. ": the tooltip says no more to sell: " .. tostring(v and v.text))
			else check(v and has(v.text, "Sell " .. n .. " at") and (elsewhere == nil or has(v.context, "auction house: Alliance")), what .. ": the tooltip: " .. tostring(v and v.text) .. " · " .. tostring(v and v.context)) end
		end
		-- What to do now: as many as the step says, no row for none.
		if w.first == CRAFT then
			local row
			for _, o in ipairs(ns.Home.Ranking("all", 50)) do if o.key == "craft:" .. BREW then row = o end end
			check(n == 0 and row == nil or n > 0 and row and has(row.what, "Craft " .. n .. " "), what .. ": the row of what to do now: " .. tostring(row and row.what))
		end
		-- The day's crafts: none that cannot be made now.
		if place == "cooldown" then
			check(#ns.Session.Today().crafts == 0 and #ns.Session.Crafts() == 0, what .. ": not in the day's words nor in the guide's tasks")
		end
		-- With the auction house's window open, the key's button only when the
		-- key has something to do.
		mock.installBlizzardFrames():Show()
		mock.fire("ADDON_LOADED", "Blizzard_AuctionHouseUI")
		mock.fire("AUCTION_HOUSE_SHOW")
		ns.Touch()
		local button = ns.Home.Hero().button
		local key = button.key and ns.Native.Next()
		check(not button.key or key ~= nil and key ~= "idle", what .. ": at the auction house, the key does what its button says: " .. plain(ns.Home.Hero().title) .. ": " .. tostring(key))
		if place == "auction" and not elsewhere then check(button.key, what .. ": at the auction house, the key: " .. plain(ns.Home.Hero().title)) end
		mock.fire("AUCTION_HOUSE_CLOSED")
		AuctionHouseFrame = nil
	end

	-- Two crafts of the plan and the gold for one, the first one's cooldown
	-- running: the gold, the bank and the window go to the other.
	local two = { crafts = { { spell = SLOW, n = 1, profit = 180000, name = "Transmute: Demo", r = { { i = VIAL, n = 10 } } }, BATCH.crafts[1] },
		shopping = { { i = VIAL, n = 10, max = 300, name = "Empty Vial", u = { { s = SLOW, n = 10 } } }, BATCH.shopping[1] } }
	local books = { [ELIXIR] = SCAN[ELIXIR], [HERB] = SCAN[HERB], [VIAL] = { 250, 5000, 60, 250, { 250, 5000 } } }
	local function both(running)
		world({ first = { k = "cooldown", i = ELIXIR, s = SLOW, n = 1, g = 2500, v = 180000, t = "x" }, lists = two, scan = books, running = running, money = 2600, bank = { [VIAL] = 10 } })
		local fits = {}
		for _, b in ipairs(ns.Sets.Current().batches) do fits[b.spell] = b.fit end
		local vial = false
		for _, b in ipairs(ns.Errands.BankNeeds()) do vial = vial or b.i == VIAL end
		return fits, vial, ns.NativeCraft.Info(SLOW).plan
	end
	local fits, vial, plan = both(false)
	check(fits[SLOW] == 1 and vial and plan == 1, "the cooldown ready: " .. tostring(fits[SLOW]) .. ", " .. tostring(vial) .. ", " .. tostring(plan))
	fits, vial, plan = both(true)
	check(fits[SLOW] == 0 and fits[BREW] == 10 and not vial and plan == nil, "the cooldown running: " .. tostring(fits[SLOW]) .. ", " .. tostring(fits[BREW]) .. ", " .. tostring(vial) .. ", " .. tostring(plan))
end

print(string.format("guide tests: %d passed, %d failed", passed, failed))
if failed > 0 then os.exit(1) end
