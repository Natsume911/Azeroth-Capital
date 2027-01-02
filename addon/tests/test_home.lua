-- Tests of the home (News.lua, Home.lua, the terminal's Today tab, the
-- minimap button) against the simulated client, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_home.lua
--
-- The news feed (storing, caps, the login's one line, the badge, urgent
-- items), the ranking of the opportunities on hand-made cases, the
-- welcome's steps on Today, the tabs shown and hidden, and one count of
-- what to sell for the guide, the minimap and the app's first step.

package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end
local function has(s, part) return type(s) == "string" and s:find(part, 1, true) ~= nil end
local function strip(s) return ((tostring(s or ""):gsub("|c%x%x%x%x%x%x%x%x", "")):gsub("|r", "")) end
local function joined(t) return table.concat(t or {}, " / ") end

AzerothCapitalDB = nil
AzerothCapitalAppData = nil
local ns = mock.loadAddon("../AzerothCapital")
-- (The tie-break failing, on purpose, below.)
mock.expectErrors(": broken")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
local N, H, S, T, B = ns.News, ns.Home, ns.Session, ns.Terminal, ns.MinimapButton
check(N and H and ns.Notify and #ns.MissingFiles() == 0, "the feed and the home load, every file with them")

-- ------------------------------------------------------------------ feed
do
	AzerothCapitalDB.news = {}
	N.session = {}
	mock.onScreen, mock.sounds, mock.printed = {}, 0, {}
	local item = ns.Notify("scan", "Prezzi letti: 18 oggetti.", { action = "today" })
	check(item and item.kind == "scan" and item.text == "Prezzi letti: 18 oggetti." and item.action == "today" and item.at == mock.now and not item.seen and not item.urgent,
		"an item: its time, kind, text, action, unread, not urgent")
	check(#AzerothCapitalDB.news == 1 and AzerothCapitalDB.news[1] == item and N.session[#N.session] == item, "kept in the saved list and the session's")
	check(#mock.onScreen == 0 and mock.sounds == 0 and #mock.printed == 0, "not urgent: no line on screen, no sound, nothing in chat")
	check(N.Unseen() == 1, "one unread")

	-- Urgent: one short line in the middle of the screen; the sound only
	-- when the feature's own rule asks for it.
	local long = string.rep("Molto lungo ", 20)
	ns.Notify("alert", long, { urgent = true })
	check(#mock.onScreen == 1 and #mock.onScreen[1] <= N.SHORT + 2 and mock.sounds == 0, "urgent: one short line on screen, no sound unasked: " .. tostring(#mock.onScreen[1]))
	ns.Notify("undercut", "2 tue aste hanno qualcuno sotto di te", { urgent = true, short = "2 aste sotto", sound = true })
	check(mock.onScreen[2] == "2 aste sotto" and mock.sounds == 1, "the short text on screen, the sound when asked")
	-- The same line again within a minute: the same item, no second alert.
	ns.Notify("undercut", "2 tue aste hanno qualcuno sotto di te", { urgent = true, sound = true })
	check(#mock.onScreen == 2 and mock.sounds == 1 and N.Unseen() == 3, "said again at once: one item, no second alert")

	-- Cut on screen, never inside a letter; the game's escapes neutralised.
	check(N.Cut("aà", 2) == "a…" and N.Cut("abc", 3) == "abc", "a cut keeps whole letters")
	check(N.Text({ text = "|cffff0000x|r |Hitem:1|h" }) == "||cffff0000x||r ||Hitem:1||h", "colours and links from saved data are shown as text")

	-- Newest first.
	local items = N.Items()
	check(items[1].kind == "undercut" and items[3].kind == "scan", "newest first")

	-- A key: the later item replaces the earlier; the same words stay read.
	local a = ns.Notify("plan", "Oggi crea 5 pozioni.", { key = "plan" })
	N.Open(a)
	mock.now = mock.now + 3600
	local b = ns.Notify("plan", "Oggi crea 5 pozioni.", { key = "plan" })
	local count = 0
	for _, e in ipairs(AzerothCapitalDB.news) do if e.key == "plan" then count = count + 1 end end
	check(count == 1 and b.seen == true, "the same plan at the next login: one item, still read")
	local c = ns.Notify("plan", "Oggi crea 7 pozioni.", { key = "plan" })
	check(not c.seen and N.Items(1)[1] == c, "a different plan: new, unread")

	-- What a click does: a key of the list, never code from the saved data.
	check(ns.Notify("x", "y", { action = "vendor:12345" }).action == "vendor:12345", "an action with its item")
	check(ns.Notify("x", "z", { action = "loadstring:1" }).action == nil and ns.Notify("x", "w", { action = function() end }).action == nil,
		"an action the list does not know, or a function: dropped")
	AzerothCapitalDB.news[#AzerothCapitalDB.news].action = "RunScript"
	check(N.Run("RunScript") == false and N.Run("CastSpellByName:1") == false, "a name changed in the saved data does nothing")
	local sell = ns.Notify("sold", "Venduto.", { action = "sell" })
	check(N.Open(sell) and sell.seen and T.frame:IsShown() and T.tab == "sell", "a click: read, and its action (the Sell tab)")
	T.frame:Hide()

	-- Mark all read.
	N.MarkAllRead()
	check(N.Unseen() == 0, "mark all read")

	-- Caps: 50 items, 3 days.
	AzerothCapitalDB.news = {}
	local start = mock.now
	for i = 1, 60 do
		mock.now = start + i * 120
		ns.Notify("info", "riga " .. i)
	end
	check(#AzerothCapitalDB.news == N.MAX and AzerothCapitalDB.news[1].text == "riga 11" and N.Items(1)[1].text == "riga 60", "at most 50, the oldest go: " .. #AzerothCapitalDB.news)
	mock.now = start + 60 * 120 + 3 * 86400 - 1000
	ns.Notify("info", "nuova")
	local kept = 0
	for _, e in ipairs(AzerothCapitalDB.news) do if e.at > start + 60 * 120 + 3 * 86400 - 1000 - 3 * 86400 then kept = kept + 1 end end
	check(#AzerothCapitalDB.news == kept and #AzerothCapitalDB.news < N.MAX, "older than three days: gone (" .. #AzerothCapitalDB.news .. " left)")
	AzerothCapitalDB.news[#AzerothCapitalDB.news + 1] = "not an item"
	AzerothCapitalDB.news[#AzerothCapitalDB.news + 1] = { at = mock.now, kind = "x" }
	N.Prune()
	local bad = 0
	for _, e in ipairs(AzerothCapitalDB.news) do if type(e) ~= "table" or type(e.text) ~= "string" then bad = bad + 1 end end
	check(bad == 0, "what is not an item is dropped")
end

-- ---------------------------------------------------------- the login line
do
	AzerothCapitalDB.news = {}
	check(N.LoginLine() == nil, "nothing new: no line")
	ns.Notify("a", "primo")
	check(N.LoginLine() == "primo", "one alone: said, not counted: " .. tostring(N.LoginLine()))
	N.MarkAllRead()
	ns.Notify("a", ("parola "):rep(20))
	check(N.LoginLine() == "1 novità — clic sul pulsante della minimappa", "too long for one line: where to read it: " .. tostring(N.LoginLine()))
	N.MarkAllRead()
	ns.Notify("a", "uno")
	ns.Notify("b", "due")
	ns.Notify("c", "tre")
	check(N.LoginLine() == "3 novità — clic sul pulsante della minimappa", "the line: " .. tostring(N.LoginLine()))
	ns.SetLanguage("en")
	check(N.LoginLine() == "3 new — click the minimap button", "in English: " .. tostring(N.LoginLine()))
	ns.SetLanguage("it")
	AzerothCapitalDB.settings.minimap = false
	check(N.LoginLine() == "3 novità — scrivi /ac", "the minimap button hidden: where else: " .. tostring(N.LoginLine()))
	AzerothCapitalDB.settings.minimap = nil
	AzerothCapitalDB.settings.newsLine = false
	check(N.LoginLine() == nil, "the option off: no line")
	AzerothCapitalDB.settings.newsLine = nil

	-- At login: the day's plan and the undercuts go to the feed, the chat
	-- gets at most the one short line.
	AzerothCapitalDB.news = {}
	AzerothCapitalAppData = {
		version = 2, generated = mock.now - 3600, market = "eu/normal/alliance",
		prices = { [765] = { 50, 60, 120 } },
		posts = { { i = 765, n = 7, min = 40, normal = 60, max = 90, name = "Silverleaf" } },
		notices = { { kind = "undercut", i = 118, text = "Minor Healing Potion: superata da 40s" } },
		crafts = {}, shopping = {},
	}
	local count = C_Item.GetItemCount
	C_Item.GetItemCount = function(id) if id == 765 then return 7 end return 0 end
	-- (The professions read: their herbs may be sold.)
	local unreadFor = ns.Native.UnreadFor
	ns.Native.UnreadFor = function() return nil end
	mock.printed, mock.onScreen, mock.sounds = {}, {}, 0
	mock.fire("PLAYER_LOGIN")
	ns.Native.UnreadFor = unreadFor
	check(#mock.printed == 1 and has(mock.printed[1], "Azeroth Capital|r: 2 novità — clic sul pulsante della minimappa"), "one short chat line at login: " .. joined(mock.printed))
	local kinds = {}
	for _, e in ipairs(N.Items()) do kinds[e.kind] = e end
	check(kinds.plan and has(kinds.plan.text, "Oggi vendi 1 oggetto") and kinds.plan.action == "today", "the day's plan in the feed: " .. tostring(kinds.plan and kinds.plan.text))
	check(kinds.undercut and kinds.undercut.urgent and has(kinds.undercut.text, "1 tua asta ha qualcuno sotto di te, secondo l'app") and kinds.undercut.action == "sell",
		"the undercut in the feed, urgent, to the Sell tab")
	check(#mock.onScreen == 1 and mock.onScreen[1] == "1 tua asta ha qualcuno sotto di te" and mock.sounds == 1, "and on screen, with the alert's sound, as before")
	N.MarkAllRead()
	mock.printed, mock.onScreen = {}, {}
	mock.now = mock.now + 120
	mock.fire("PLAYER_LOGIN")
	check(#mock.printed == 0, "the next login, nothing new: nothing in chat: " .. joined(mock.printed))
	check(#mock.onScreen == 1, "the undercut still on screen at each login")
	AzerothCapitalDB.settings.alertSound = false
	mock.sounds = 0
	mock.now = mock.now + 120
	mock.fire("PLAYER_LOGIN")
	check(mock.sounds == 0, "the alert's sound option still rules")
	AzerothCapitalDB.settings.alertSound = true
	C_Item.GetItemCount = count
	AzerothCapitalAppData = nil
end

-- ------------------------------------------------------- the minimap badge
do
	AzerothCapitalDB.news = {}
	local button = AzerothCapitalMinimapButton
	B.PaintBadge()
	check(not button.badge:IsShown(), "nothing to read, no flip: no badge")
	ns.Notify("a", "uno")
	ns.Notify("b", "due")
	ns.Notify("c", "tre")
	check(button.badge:IsShown() and button.badge:GetText() == "3", "the badge counts the news not read: " .. tostring(button.badge:GetText()))
	local fresh = ns.Vendor.FreshCount
	ns.Vendor.FreshCount = function() return 2, 5000 end
	B.PaintBadge()
	check(button.badge:GetText() == "5", "plus the vendor flips: " .. tostring(button.badge:GetText()))
	N.MarkAllRead()
	check(button.badge:GetText() == "2", "read: the flips are left")
	ns.Vendor.FreshCount = function() return 120, 5000 end
	B.PaintBadge()
	check(button.badge:GetText() == "99+", "kept short: 99+")
	ns.Vendor.FreshCount = fresh
	B.PaintBadge()
	check(not button.badge:IsShown(), "and gone when there is nothing")
	-- The tooltip: the three latest news.
	ns.Notify("d", "quattro")
	local tt = mock.newTooltip()
	B.Tooltip(tt)
	local text = joined(tt.lines)
	check(has(text, "· quattro") and has(text, "· tre") and has(text, "· due") and not has(text, "· uno"), "the tooltip: the three latest news: " .. text)
	check(has(text, "Novità (1 da leggere)") and has(text, "Clic: Oggi"), "how many to read, and what a click does")
end

-- ----------------------------------------------------------- the ranking
do
	-- The sale chance from the sales a day and what a buyer takes first
	-- (the figures: fixtures/parity.lua's `sale_chance`).
	check(H.SaleChance(0, 3) == 0 and H.SaleChance(nil, 3) == nil, "nobody buys it: none; sales not known: not said")
	check(H.SaleChance(10, 1) > H.SaleChance(10, 5) and H.SaleChance(10, 5) > H.SaleChance(1, 5), "fewer units or more sales: likelier")
	check(H.SaleChance(100, 5, { ahead = 200 }) < 0.5 and H.SaleChance(100, 5) > 0.8, "two hundred cheaper units first: uncertain")
	check(H.SaleChance(100, 5, { held = true }) < H.SaleChance(100, 5), "at a price held over a dump it waits longer")
	check(H.SaleChance(100, 5, { seen = 0 }) < H.SaleChance(100, 5, { seen = 50 }) and H.SaleChance(1, 5, { seen = 0 }) > H.SaleChance(1, 5, { seen = 50 }),
		"an estimate with little seen behind it is less sure, both ways")

	-- The minutes: an action's own, plus the way to each place.
	local A, W = H.ACTION, H.TRAVEL
	local far = function() return "far" end
	local near = function() return "near" end
	check(H.Minutes({ { at = "auction", work = A.buy } }, "auction") == A.buy, "at the auction house already: the purchase alone")
	check(H.Minutes({ { at = "auction", work = A.buy } }, nil, nil, far) == W.far + A.buy, "far from it: the way there too")
	check(H.Minutes({ { at = "auction", work = A.buy } }, nil, nil, near) == W.near + A.buy, "one known on this map: a short way")
	check(H.Minutes({ { at = "auction", work = A.buy }, { at = "merchant", work = A.merchantSell } }, "auction") == A.buy + W.between + A.merchantSell,
		"the next place of the trip: in the same city")
	check(H.Minutes({ { at = "auction", work = A.buy }, { at = "house", work = A.post } }, "auction") == A.buy + W.house + A.post, "the other auction house: the long way")
	check(H.Minutes({ { at = "craft", work = 1 } }, nil, nil, far) == 1, "a profession window opens anywhere")
	check(H.Minutes({ { at = "auction", work = A.buy }, { at = "craft", work = 2 }, { at = "auction", work = A.post } }, "auction") == A.buy + 2 + A.post,
		"bought, crafted and posted without leaving the auction house")
	check(H.Minutes({ { at = "craft", work = 2 }, { at = "auction", work = A.post } }, nil, nil, far) == 2 + W.far + A.post, "crafted anywhere, then the way to the auction house")
	check(H.Minutes({ { at = "merchant", work = 1, wait = 10 } }, nil, nil, far) == 10 + 1 and H.Minutes({ { at = "merchant", work = 1, wait = 2 } }, nil, nil, far) == W.far + 1,
		"a wait counts where the way does not cover it")
	check(H.Minutes({}, nil) == H.MIN_MINUTES, "never less than a minute")

	-- The formula: gold × sale × confidence × 60 / minutes.
	local rate, expected, minutes = H.Rate({ gold = 10000, minutes = 10, sale = 1 })
	check(rate == 60000 and expected == 10000 and minutes == 10, "a gold in ten minutes: six gold an hour")
	rate, expected = H.Rate({ gold = 10000, minutes = 10 })
	check(rate == 30000 and expected == 5000, "a sale nothing says: one in two, not a sure sale")
	check(H.Rate({ gold = 10000, minutes = 10, sale = 0.5 }) == 30000, "half the chance to sell: half")
	check(H.Rate({ gold = 10000, minutes = 10, sale = 0.5, conf = 0.5 }) == 15000, "and half as sure: a quarter")
	check(H.Rate({ gold = 10000, minutes = 0, sale = 1 }) == 600000, "no time at all counts as a minute")
	check(H.Rate({ gold = -5000, minutes = 30 }) < 0, "what costs gold ranks below what earns")
	check(H.Rate({ gold = 10000, minutes = 10, sale = 3 }) == 60000, "a chance over one is one")

	-- Hand-made cases: a quick small flip beats a big slow craft; a sure
	-- merchant beats a slow sale; the big craft, whose sale nothing says,
	-- counts one in two and falls behind the slow bargain; the most gold
	-- breaks a tie.
	local list = {
		{ what = "big craft", gold = 50000, legs = { { at = "auction", work = A.buy }, { at = "craft", work = A.craft + A.craftEach * 1000 }, { at = "auction", work = A.post } } },
		{ what = "flip", gold = 8000, sale = 1, legs = { { at = "auction", work = A.buy }, { at = "merchant", work = A.merchantSell } } },
		{ what = "slow bargain", gold = 20000, sale = 0.1, legs = { { at = "auction", work = A.buy }, { at = "auction", work = A.post } } },
		{ what = "path", gold = -3000, legs = { { at = "craft", work = 1 } } },
		{ what = "carry", gold = 40000, conf = 0.5, legs = { { at = "auction", work = A.buy }, { at = "house", work = A.post } } },
	}
	-- At the auction house, every other place far.
	H.Rank(list, "auction", nil, function(kind) return kind == "auction" and "here" or "far" end)
	local order = {}
	for _, o in ipairs(list) do order[#order + 1] = o.what end
	check(joined(order) == "flip / carry / slow bargain / big craft / path", "ranked by gold an hour: " .. joined(order))
	check(list[1].minutes == A.buy + W.between + A.merchantSell and math.abs(list[1].rate - 8000 * 60 / list[1].minutes) < 1e-6, "the flip's minutes and rate")
	local tie = { { what = "b", gold = 2000, minutes = 2 }, { what = "a", gold = 1000, minutes = 1 }, { what = "c", gold = 1000, minutes = 1 } }
	H.Rank(tie)
	check(tie[1].what == "b" and tie[2].what == "a" and tie[3].what == "c", "a tie: the most gold, then the name")
	-- Its words.
	check(H.MinutesText(4.4) == "~4 min" and H.MinutesText(75) == "~1 h 15", "the minutes in words")
	-- On hover: five lines at most, the figures first.
	local full = H.Tip({ what = "x", where = "y", why = "perché sì", gold = 10000, minutes = 10, rate = 27000, sale = 0.5, conf = 0.9, learn = { text = "le ultime 5 sono andate" }, learnTie = "vale la pena provarla" })
	check(#full == 5 and full[1] == "x" and has(full[2], "Circa +2g 70s l'ora del tuo tempo: +1g in ~10 min."), "the figures right under the title: " .. joined(full))
	check(has(full[3], "Contata al 45%: venderlo in 2 giorni (50%) e quanto sono sicuri i dati (90%).") and full[4] == "y. Perché ora: perché sì" and full[5] == "Le ultime 5 sono andate; vale la pena provarla.", "what they count, where and why, your results: " .. joined(full))
	check(has(H.Tip({ what = "x", gold = 1, minutes = 1, rate = 1, conf = 0.9 })[3], "Contata al 90% per quanto sono sicuri i dati.") and has(H.Tip({ what = "x", gold = 1, minutes = 1, rate = 1, sale = 0.5 })[3], "Contata al 50%: la probabilità"), "one of the two alone")
	check(#H.Tip({ what = "x", where = "", why = "", gold = 1, minutes = 1, rate = 1 }) == 2, "nothing to say, nothing said")
end

-- ------------------------------------------------------- the opportunities
do
	AzerothCapitalAppData = {
		version = 2, generated = mock.now - 3600, market = "eu/normal/alliance",
		prices = { [2447] = { 95, 100, 2500 }, [4368] = { 1000, 1100, 3 }, [8831] = { 400, 500, 10 } },
		deals = { { i = 4368, n = 1, max = 1000, sell = 1800, name = "Flying Tiger Goggles" } },
		carry = { { i = 8831, n = 4, max = 450, sell = 900, at = "neutral", to = "alliance", p = 1500, d = 4, name = "Purple Lotus" } },
		crafts = {}, shopping = {}, posts = {}, notices = {},
	}
	local fresh = ns.Vendor.FreshCount
	ns.Vendor.FreshCount = function() return 3, 6000 end
	mock.now = mock.now + 5
	local opps = H.Opportunities()
	local by = {}
	for _, o in ipairs(opps) do by[o.kind] = o end
	check(by.deal and by.deal.gold == 710 and by.deal.item == 4368 and has(by.deal.where, "casa d'aste"), "a bargain: its gold after the cut: " .. tostring(by.deal and by.deal.gold))
	check(by.carry and by.carry.gold == 1500 and math.abs(by.carry.sale - H.Enough(0.5)) < 1e-9 and by.carry.sale < 0.5 and by.carry.where == "Blackwater, poi Alleanza", "a trade to carry: four days to sell, under one in two within two, from a house to the other in words: " .. tostring(by.carry and by.carry.where))
	check(by.vendor and by.vendor.gold == 6000 and by.vendor.sale == 1, "the vendor flips, the merchant's price sure")
	check(opps[1].kind == "vendor", "the flips first: sure and quick: " .. tostring(opps[1].kind))
	for i = 2, #opps do check(opps[i - 1].rate >= opps[i].rate, "ranked by gold an hour (" .. i .. ")") end
	-- On the tab: what, the gold and minutes, where and why, the rate.
	T.ShowTab("today")
	local row = T.panes.today.opps.rows[1]
	check(row:IsShown() and has(row.left:GetText(), "Sotto il prezzo del mercante: 3 da comprare") and has(strip(row.right:GetText()), "+" .. ns.Money(6000)) and has(row.right:GetText(), "min")
		and has(row.sub:GetText(), "dalla casa d'aste al mercante") and has(row.rate:GetText(), "/ora"), "the row: " .. strip(row.left:GetText()) .. " | " .. strip(row.right:GetText()) .. " | " .. strip(row.sub:GetText()))
	check(type(row.tip) == "table" and has(joined(row.tip), "l'ora del tuo tempo"), "the sum on hover")
	ns.Vendor.FreshCount = function() return 3, 6000, 4500 end
	ns.Touch()
	local priced
	for _, o in ipairs(H.Opportunities(20)) do if o.kind == "vendor" then priced = o end end
	check(priced and priced.cost == 4500, "what it costs goes with the row: " .. tostring(priced and priced.cost))
	ns.Vendor.FreshCount = fresh
	T.frame:Hide()
	AzerothCapitalAppData = nil

	-- A merchant's limited good due back within the hour, worth reselling:
	-- the wait counts where the way does not cover it, and its confidence
	-- with the restocks seen.
	local estimate, value = ns.StockEstimate, ns.Resale.Value
	AzerothCapitalDB.stock = { ["4321:2447"] = { o = { mock.now - 7200, 1, mock.now - 3600, 0 }, r = {}, at = mock.now - 3600 } }
	AzerothCapitalDB.merchants = AzerothCapitalDB.merchants or {}
	AzerothCapitalDB.merchants[4321] = { name = "Nergal", items = { { i = 2447, n = 1, p = 10, a = 0 } } }
	ns.StockEstimate = function() return { next = mock.now + 20 * 60, seen = 2, period = 3600 } end
	local each = 5000
	ns.Resale.Value = function(item, price, stack, available) return { i = item, profit = each, n = available, sold = 30 } end
	local function due()
		mock.now = mock.now + 5
		ns.Touch()
		for _, o in ipairs(H.Opportunities(20)) do if o.kind == "restock" then return o end end
	end
	local restock = due()
	check(restock and restock.gold == 5000 and restock.conf == 0.7 and has(restock.why, "di nuovo tra circa 20 min") and restock.where == "Nergal",
		"a limited good due back: " .. tostring(restock and restock.why))
	-- Not for a few copper, nor for more than the purse pays, nor what the
	-- player wants to hear no more of.
	each = 50
	check(due() == nil, "fifty copper: not a word")
	each = 5000
	local purse = mock.player.money
	mock.player.money = 9
	check(due() == nil, "nor what the purse does not pay")
	mock.player.money = purse
	ns.Never.Set(2447, true)
	check(due() == nil, "nor an item set aside for good")
	ns.Never.Set(2447, false)
	check(due() ~= nil, "and back with it")
	check(restock and restock.minutes == 20 + H.ACTION.merchantBuy + H.TRAVEL.between + H.ACTION.post, "its minutes: the wait, longer than the way, then the purchase and the post: " .. tostring(restock and restock.minutes))
	ns.StockEstimate, ns.Resale.Value = estimate, value
	AzerothCapitalDB.stock, AzerothCapitalDB.merchants[4321] = nil, nil
end

-- ---------------------------------------------- the welcome on Today
do
	-- A new account: no app, no scan, no profession window read.
	local db = AzerothCapitalDB
	local Wc = ns.Welcome
	local saved = { db.schematics, db.scan, db.guide, db.scans }
	db.schematics, db.scan, db.guide, db.scans = {}, nil, nil, nil
	local c = ns.Char()
	local savedRecipes, savedProfs = c.recipes, c.professions
	c.recipes = nil
	c.professions = { { name = "Alchimia", rank = 1, max = 75 }, { name = "Erbalismo", rank = 1, max = 75 } }
	c.seen.professions = mock.now
	ns.Touch()
	local steps = Wc.Steps()
	check(Wc.Active() and Wc.TodayFirst() and #steps == 3 and steps[1].key == "professions" and steps[2].key == "auction" and steps[3].key == "goal", "the welcome: its steps, in order")
	check(steps[1].title == "Apri Alchimia una volta" and not steps[1].done and not steps[2].done and not steps[3].done, "the profession never read, the auction house, the goal: " .. steps[1].title)
	T.ShowTab("today")
	local p = T.panes.today
	check(p.steps[1].text:IsShown() and has(p.steps[1].text:GetText(), "1. Apri Alchimia una volta") and has(p.steps[3].text:GetText(), "3. Scegli un obiettivo") and not p.steps[4].text:IsShown()
		and has(p.stepsTitle:GetText(), "Per cominciare, 3 passi:"), "Today shows them, counted: " .. tostring(p.steps[1].text:GetText()))
	check(not has(p.steps[1].text:GetText(), "|c") , "a step to do in the window's own ink")
	check(not p.guideTitle:IsShown() and not p.opps.title:IsShown() and not p.news.title:IsShown() and not p.header:IsShown() and not p.hero:IsShown()
		and not p.chips[1]:IsShown(), "and only them")
	check(p.guideOpen:IsShown() and p.guideOpen:GetText() == "Apri Alchimia" and not p.guideButton:IsShown(),
		"the button of the first step that has one: Alchemy opened by a secure button")
	-- Alchemy read: the next button is the way to the auction house, when one is known.
	local unreadNow, placeFor = ns.Native.UnreadProfessions, S.PlaceFor
	ns.Native.UnreadProfessions = function() return {} end
	S.PlaceFor = function(kind) return kind == "auction" and { k = "auction", n = "Auctioneer", map = 1453, x = 61.2, y = 70.1 } or nil end
	T.Refresh()
	check(not p.guideOpen:IsShown() and p.guideButton:IsShown() and p.guideButton:GetText() == "Portami lì" and p.guideButton.step == 1, "then the way to the auction house: " .. tostring(p.guideButton:GetText()))
	local went
	local go = ns.Places.Go
	ns.Places.Go = function(place) went = place return true end
	p.guideButton:Click()
	check(went and went.map == 1453, "its click: the way there")
	ns.Places.Go = go
	S.PlaceFor = function() return nil end
	T.Refresh()
	check(not p.guideButton:IsShown() and not p.guideOpen:IsShown(), "no place known: no button, the step says what to do")
	S.PlaceFor = placeFor
	ns.Native.UnreadProfessions = unreadNow
	-- The minimap: the welcome's step while it is under way.
	local tt = mock.newTooltip()
	B.Tooltip(tt)
	check(has(joined(tt.lines), "Per cominciare (1 di 3): Apri Alchimia una volta"), "the minimap's tooltip: " .. joined(tt.lines))
	-- A scan: the prices are there, Today is the home. The welcome goes on
	-- only where it began (the card shown by itself): a scan with none
	-- begun is a player from before.
	db.scan = { at = mock.now, market = ns.Scan.Market(), listings = 10, items = { [2447] = { 95, 20, 1, 100 } } }
	ns.Touch()
	check(Wc.Steps()[2].done and not Wc.TodayFirst() and not Wc.Active(), "a scan, no welcome begun: past it")
	db.guide = { at = mock.now }
	check(Wc.Active() and not Wc.TodayFirst(), "begun: still under way, Today the home")
	T.Refresh()
	check(not p.steps[1].text:IsShown() and p.guideTitle:IsShown() and db.guide.done, "Today is the home now, and the welcome over")
	-- The cards over everything, the one action, the chips; the news is a
	-- chip of its own, secondary.
	-- (Where the prices come from, and how old: the footer's, once for
	-- every tab; the line's hover says it too.)
	check(not p.header:IsShown() and p.stats[1]:IsShown() and p.stats[1].label:GetText() == "Il tuo oro" and has(p.header.text:GetText(), "Oro: ") and not has(p.header.text:GetText(), "prezzi")
		and has(ns.Terminal.Footer(), "Prezzi dalla tua scansione") and has(joined(ns.Terminal.HeaderTip()), "prezzi dalla tua scansione"),
		"the cards, the gold first (its one line in a low window); the prices' source and age in the footer and on hover: " .. tostring(p.stats[1].label:GetText()))
	check(p.hero:IsShown() and p.chips[1]:IsShown() and p.chips[1].label:GetText() == "Tutto" and has(p.chips[5].label:GetText(), "Novità"), "the one action, then the chips: " .. tostring(p.chips[5].label:GetText()))
	db.news = {}
	T.Refresh()
	check(not p.news.title:IsShown() and not p.markRead:IsShown(), "the list, not the news, until its chip is chosen")
	-- A chip with nothing to show says why, never a row made up.
	local ranking = ns.Home.Ranking
	ns.Home.Ranking = function() return {} end
	T.Refresh()
	check(not p.opps.title:IsShown() and not p.opps.rows[1]:IsShown() and p.opps.empty:IsShown() and has(p.opps.empty:GetText(), "il prossimo passo qui sopra"), "no opportunity: no row, why: " .. tostring(p.opps.empty:GetText()))
	ns.Home.Ranking = ranking
	ns.Notify("info", "una novità")
	T.Refresh()
	check(p.chips[5].label:GetText() == "Novità · 1", "the news chip counts what is not read: " .. tostring(p.chips[5].label:GetText()))
	p.chips[5]:Click()
	check(T.filter == "news" and p.news.title:IsShown() and p.news.rows[1]:IsShown() and has(p.news.rows[1].left:GetText(), "una novità") and p.markRead:IsShown() and not p.opps.rows[1]:IsShown(),
		"its chip: the news, with Mark all read")
	p.markRead:Click()
	check(N.Unseen() == 0 and has(p.news.rows[1].left:GetText(), ns.Theme.X.muted), "marked read: greyed")
	p.chips[1]:Click()
	check(T.filter == "all" and not p.news.title:IsShown(), "back to All")
	-- No profession: the market works all the same.
	db.scan = nil
	c.professions = {}
	ns.Touch()
	check(#Wc.Steps() == 2 and Wc.Steps()[1].key == "auction", "no profession: no such step")
	c.professions = { { name = "Erbalismo", rank = 1, max = 75 } }
	ns.Touch()
	check(#Wc.Steps() == 2 and Wc.OpenStep() == nil, "only gathering: nothing to open")
	-- With the app's data there are prices: no welcome.
	AzerothCapitalAppData = { version = 2, generated = mock.now, prices = {}, crafts = {}, shopping = {}, posts = {} }
	check(not Wc.Active() and not Wc.TodayFirst(), "the app's data: no welcome")
	AzerothCapitalAppData = nil
	-- A player from before the welcome (scans already read) is past it.
	db.guide = nil
	db.scan = { at = mock.now - 86400, market = ns.Scan.Market(), listings = 1, items = {} }
	mock.fire("ADDON_LOADED", "AzerothCapital")
	check(type(AzerothCapitalDB.guide) == "table" and AzerothCapitalDB.guide.done ~= nil and not Wc.Active(), "scans from before: past the welcome")
	-- And the guide of before forgets what it kept.
	db = AzerothCapitalDB
	db.guide = { hover = mock.now, done = mock.now }
	mock.fire("ADDON_LOADED", "AzerothCapital")
	check(AzerothCapitalDB.guide.hover == nil and AzerothCapitalDB.guide.done == mock.now, "the old guide's hover is dropped, its end kept")
	c.recipes, c.professions = savedRecipes, savedProfs
	db = AzerothCapitalDB
	db.schematics = saved[1] or db.schematics
	ns.Touch()
	T.frame:Hide()
end

-- ---------------------------------------------------------------- the tabs
do
	local Svc = ns.Services
	local enchanter = Svc.Enchanter
	Svc.Enchanter = function() return false end
	T.ShowTab("today")
	local tabs = T.frame.tabs
	local views = T.frame.views
	check(tabs.today:IsShown() and tabs.market:IsShown() and tabs.crafting:IsShown() and tabs.trade:IsShown() and tabs.hire:IsShown() and not tabs.commands:IsShown(), "five tabs for everyone, the commands behind the options")
	check(tabs.sell == nil and tabs.vendor == nil and tabs.production == nil, "Sell and Under merchant price are views of Trade, Production one of Professions")
	check(tabs.hire:IsShown() and not T.TabShown("services") and T.TabShown("crafters"), "no Enchanting: the Services tab has the crafters only")
	T.Select("trade")
	check(T.tab == "sell" and views.sell:IsShown() and views.gold:IsShown() and not views.vendor:IsShown() and not views.professions:IsShown(), "Trade: Sell and My gold, no vendor flip found yet: no small button for it")
	T.Select("crafting")
	check(T.tab == "professions" and views.professions:IsShown() and views.production:IsShown(), "Professions: the cards first, then what to craft and buy")
	views.production:Click()
	check(T.tab == "production" and T.panes.production:IsShown(), "its second view")
	T.Select("today")
	T.Select("crafting")
	check(T.tab == "production", "a tab opens on its view chosen last")
	-- The commands open them all the same, and their button shows while open.
	ns.Command("services")
	check(T.tab == "services" and T.panes.services:IsShown() and views.services:IsShown() and views.crafters:IsShown(), "/ac services opens the requests anyway")
	ns.Command("vendor")
	check(T.tab == "vendor" and T.panes.vendor:IsShown() and tabs.trade.underline:IsShown() and views.vendor:IsShown() and not views.crafters:IsShown(), "/ac vendor too, on Trade")
	T.Select("today")
	check(not views.vendor:IsShown() and not T.TabShown("services"), "back on Today: hidden again")
	-- An enchanter: Services; a scan that found a flip: Under merchant price.
	Svc.Enchanter = function() return true end
	ns.Vendor.state = ns.Vendor.state or {}
	local groups = ns.Vendor.state.groups
	ns.Vendor.state.groups = { { i = 2447, k = "", n = 1, c = 10, p = 5, roi = 5000 } }
	T.Refresh()
	T.Select("trade")
	check(T.TabShown("services") and views.vendor:IsShown(), "an enchanter, a flip found: Services, and the Under merchant price view")
	T.Select("today")
	ns.Vendor.state.groups = groups
	AzerothCapitalDB.flips = { open = {}, log = { { at = mock.now, e = "d", i = 2447 } } }
	check(ns.VendorUI.Found(), "a flip found before, in the record: the tab stays")
	AzerothCapitalDB.flips = nil
	-- The window drawn already, then a scan's first find: its small button
	-- comes beside the two, and Trade's pages stay under them.
	ns.Vendor.state.groups = nil
	T.Layout()
	local alone = T.panes.sell.h
	ns.Vendor.state.groups = { { i = 2447, k = "", n = 1, c = 10, p = 5, roi = 5000 } }
	T.LayoutTabs()
	check(T.TabShown("vendor") and T.panes.sell.h == alone and T.panes.sell.h == T.panes.market.h - T.VIEWS_H and T.panes.vendor.h * T.panes.vendor.fit <= T.panes.sell.h + 0.01 and T.panes.vendor.h >= 384, "the pages leave room for the views' buttons: " .. tostring(alone) .. " " .. tostring(T.panes.sell.h))
	ns.Vendor.state.groups = groups
	T.LayoutTabs()
	Svc.Enchanter = enchanter
	T.frame:Hide()
end

-- --------------------------------------------- what to sell: one count
do
	AzerothCapitalAppData = {
		version = 2, generated = mock.now - 3600, market = "eu/normal/alliance",
		prices = { [765] = { 50, 60, 120 }, [2447] = { 95, 100, 2500 }, [118] = { 20, 25, 300 } },
		posts = {
			{ i = 765, n = 7, min = 40, normal = 60, max = 90, name = "Silverleaf" },
			{ i = 2447, n = 20, min = 80, normal = 100, max = 120, name = "Peacebloom" },
			{ i = 118, n = 5, min = 20, normal = 25, max = 30, name = "Minor Healing Potion" },
		},
		crafts = {}, shopping = {}, notices = {},
	}
	local count = C_Item.GetItemCount
	-- Silverleaf in the bags, Peacebloom in the bank only, the potions sold.
	C_Item.GetItemCount = function(id, bank)
		if id == 765 then return 7 end
		if id == 2447 then return bank and 20 or 0 end
		return 0
	end
	-- The professions read (a profession not read yet keeps its trade
	-- goods: below).
	local unreadFor = ns.Native.UnreadFor
	ns.Native.UnreadFor = function() return nil end
	local sell = S.ToSell()
	check(sell.n == 2 and sell.bags == 1 and sell.bank == 1, "two to sell: one in the bags, one in the bank: " .. sell.n .. " " .. sell.bags .. " " .. sell.bank)
	ns.Native.UnreadFor = function(id) return id == 2447 and { "Alchimia" } or nil end
	sell = S.ToSell()
	check(sell.n == 1 and sell.bank == 0, "a trade good of a profession not read yet is not counted, as the key and the corners leave it: " .. sell.n)
	ns.Native.UnreadFor = function() return nil end
	local task
	for _, t in ipairs(S.Tasks()) do if t.key == "sell" then task = t end end
	check(task and task.count == 2 and has(task.title, "Metti all'asta 2 oggetti (1 da prendere in banca)"), "the guide: the same two, the bank said: " .. tostring(task and task.title))
	check(S.Today().sell and S.Today().sell.count == 2, "the minimap and the login: the same two")
	check(has(S.DayLine(false), "vendi 2 oggetti"), "the login's plan: " .. tostring(S.DayLine(false)))
	-- Less what was posted since the plan at its house (the sell list's
	-- count: AuctionQueue.lua Q.PostedSince), and never what you keep: the
	-- Silverleaf posted whole, then the Peacebloom kept.
	local c = ns.Char()
	local posts, ends = c.posts, c.ends
	c.posts, c.ends = { "9401:765:7:60:" .. mock.now .. ":24:0::::f" }, {}
	sell = S.ToSell()
	check(sell.n == 1 and sell.bags == 0 and sell.bank == 1, "the Silverleaf posted whole since the plan: one left, in the bank: " .. sell.n)
	task = nil
	for _, t in ipairs(S.Tasks()) do if t.key == "sell" then task = t end end
	check(task and has(task.title, "Metti all'asta 1 oggetto (1 da prendere in banca)"), "the guide counts the same: " .. tostring(task and task.title))
	-- Posted at Blackwater: not this plan's house.
	c.posts = { "9402:765:7:60:" .. mock.now .. ":24:0::::n" }
	check(S.ToSell().n == 2, "posted at Blackwater: the Alliance plan's Silverleaf still to post")
	-- The bank errand takes only what is left to post: 15 of the 20
	-- Peacebloom posted, five to take.
	c.posts = { "9403:2447:15:100:" .. mock.now .. ":24:0::::f" }
	local bank
	for _, e in ipairs(ns.Errands.BankNeeds()) do if e.i == 2447 then bank = e.n end end
	check(bank == 5, "the bank errand: the five left to post: " .. tostring(bank))
	ns.NativeAuction.Keep(2447, true)
	bank = nil
	for _, e in ipairs(ns.Errands.BankNeeds()) do if e.i == 2447 then bank = e.n end end
	check(S.ToSell().n == 1 and bank == nil, "the Peacebloom kept: not counted, not taken from the bank")
	ns.NativeAuction.Keep(2447, false)
	c.posts, c.ends = posts, ends
	check(S.ToSell().n == 2, "as before: two")
	-- The app's first step sells the Peacebloom of the bank: kept, from the bank.
	AzerothCapitalAppData.today = { mean = 1000, n = 1, lines = 1, first = { k = "sell", i = 2447, s = 0, n = 20, g = 0, v = 500, t = "Vendi 20× Peacebloom" } }
	local f = S.PlanStep()
	check(f and f.i == 2447, "the app's sell step, its goods in the bank: still to do")
	local planTask = S.PlanTask(f)
	check(planTask.place == "bank" and has(planTask.title, "Vendi 20× Peacebloom · prima prendilo dalla banca"), "said to come from the bank: " .. planTask.title)
	-- What the app expects it to add, for the one action's figures, and its
	-- line without the figure; the bank first in its work.
	check(planTask.gain == 500 and planTask.brief == "Dal piano dell'app · in più rispetto al mercante" and has(planTask.detail, "circa"), "the step's figure and its line: " .. tostring(planTask.brief))
	local legs = H.PlanLegs(planTask)
	check(legs and legs[1].at == "bank" and legs[2].at == "auction", "its work: the bank, then the auction house")
	check(S.PlanTask({ k = "craft", s = 2330, n = 5, g = 0, v = 0, t = "Crea 5× Minor Healing Potion" }).gain == nil, "no figure from the app: none")
	ns.Native.UnreadFor = unreadFor
	C_Item.GetItemCount = function() return 0 end
	check(S.PlanStep() == nil, "sold everywhere: done")
	C_Item.GetItemCount = count
	AzerothCapitalAppData = nil
end

-- ------------------------------------------------- what each click does
do
	AzerothCapitalDB.guide = { done = mock.now }
	local button = AzerothCapitalMinimapButton
	if T.frame then T.frame:Hide() end
	T.tab = "market"
	button.OnClick(button, "LeftButton")
	check(T.frame:IsShown() and T.tab == "today", "a click: the terminal on Today")
	button.OnClick(button, "LeftButton")
	check(not T.frame:IsShown(), "again: closed")
	T.tab = "sell"
	button.OnClick(button, "RightButton")
	check(T.frame:IsShown() and T.tab == "sell", "a right click: the terminal on the tab last used")
	button.OnClick(button, "LeftButton")
	check(T.frame:IsShown() and T.tab == "today", "a click from another tab: Today")
	button.OnClick(button, "RightButton")
	check(not T.frame:IsShown(), "a right click closes it")
	-- /ac hud: Today, never a card of its own.
	check(S.Toggle() == true and T.frame:IsShown() and T.tab == "today" and AzerothCapitalNextStep == nil, "/ac hud: Today, no card")
	check(S.Toggle() == false and not T.frame:IsShown(), "/ac hud again: closed")
	-- The Next line at the auction house: the key's own action.
	S.at = "auction"
	local tasks = S.Tasks
	S.Tasks = function() return { { key = "sell", place = "auction", count = 1, title = "Metti all'asta 1 oggetto" }, { key = "bank", place = "bank", title = "Prendi 1 oggetto dalla banca" } } end
	-- (With nothing to post and nothing to buy the key would have nothing to
	-- do: no button then.)
	local onSale = ns.NativeAuction.Posts
	ns.NativeAuction.Posts = function() return {} end
	check(S.Next().button.kind == "none", "nothing the key would do: no button")
	ns.NativeAuction.Posts = function() return { { i = 2447, need = 1, net = 0 } } end
	local n = S.Next()
	check(n.title == "Metti all'asta 1 oggetto" and n.button.kind == "key" and n.button.label == "Mettilo nella finestra di vendita", "at the auction house: its step, and the key's button")
	check(S.ButtonFor({ key = "undercut", place = "auction" }).label == "Avanti alla casa d'aste", "a step that neither buys nor sells: the key's own words")
	T.ShowTab("today")
	local p = T.panes.today
	check(p.guideTitle:IsShown() and has(p.guideTitle:GetText(), "Metti all'asta 1 oggetto") and p.guideButton:IsShown() and p.guideButton:GetText() == "Mettilo nella finestra di vendita" and p.guideButton.key,
		"on Today: the Next line and its button")
	-- Pressed, it does the key's own action on the game's window (the
	-- button calls the key's function); so does the step's button should
	-- it be pressed directly: never a window of the addon's own.
	local nativeNext, pressed = ns.Native.Next, 0
	ns.Native.Next = function() pressed = pressed + 1 return "search" end
	AzerothCapital_Next()
	check(pressed == 1, "the button: the key's own action")
	check(ns.NextAction(true) == "search" and pressed == 2, "the step's button pressed directly: the same")
	ns.Native.Next = nativeNext
	S.at = nil
	n = S.Next()
	check(n.title == "Metti all'asta 1 oggetto" and n.button.kind ~= "key", "away from it: the step's own button")
	S.Tasks = tasks
	ns.NativeAuction.Posts = onSale
	T.frame:Hide()
end

-- ---------------------------------------------- lines that left the chat
do
	AzerothCapitalDB.news = {}
	mock.printed, mock.onScreen = {}, {}
	ns.Alert("Peacebloom: prezzo esca")
	check(#mock.printed == 0 and #mock.onScreen == 1 and N.Items(1)[1].kind == "alert" and N.Items(1)[1].urgent, "an alert: on screen and in the feed, not in chat")
	ns.Notify("farm", "Sessione a Elwynn Forest: 23 min")
	check(#mock.printed == 0, "nothing else in chat either")
	-- A vendor flip: the feed and the badge; a big one on screen too.
	local V = ns.Vendor
	mock.now = mock.now + 3600
	mock.onScreen = {}
	V.AlertNew({ market = V.Here(), groups = { { i = 2447, k = "", n = 5, c = 100, p = 20000, roi = 20000, key = "2447|big" } } })
	local item = N.Items(1)[1]
	check(item.kind == "vendor" and item.urgent and item.action == "vendor:2447" and #mock.onScreen == 1 and has(mock.onScreen[1], "Sotto il prezzo del mercante: "), "a flip of two gold: in the feed and on screen")
	check(AzerothCapitalVendorToast == nil and #mock.printed == 0, "no toast, no chat line")
	mock.now = mock.now + 60
	V.AlertNew({ market = V.Here(), groups = { { i = 765, k = "", n = 5, c = 100, p = 2000, roi = 20000, key = "765|small" } } })
	item = N.Items(1)[1]
	check(item.kind == "vendor" and not item.urgent and #mock.onScreen == 1, "a small one: the feed and the badge only")
	-- While something is followed the screen is that one's: the feed only.
	local get = ns.Follow.Get
	ns.Follow.Get = function() return { path = "alchemy" } end
	mock.now = mock.now + 60
	V.AlertNew({ market = V.Here(), groups = { { i = 2449, k = "", n = 5, c = 100, p = 20000, roi = 20000, key = "2449|big" } } })
	item = N.Items(1)[1]
	check(item.action == "vendor:2449" and not item.urgent and #mock.onScreen == 1, "a big one while a path is followed: not on screen")
	ns.Follow.Get = get
	-- Never for more gold than the purse holds: as much as it buys, or
	-- nothing until it can (and then it is told).
	local gold = mock.player.money
	mock.player.money = 3000
	local function offer(key, kind)
		mock.now = mock.now + 60
		local before = N.Items(1)[1]
		V.AlertNew({ market = V.Here(), groups = { { i = 3371, k = "", kind = kind, n = 110, c = 11000, p = 22000, roi = 20000, key = key,
			lots = { { u = 100, n = 10, c = 1000, p = 2000 }, { u = 100, n = 100, c = 10000, p = 20000 } } } } })
		local now = N.Items(1)[1]
		return now ~= before and now.text or nil
	end
	local said = offer("3371|part", "commodity")
	check(has(said, "×30") and has(said, "investi 30s") and has(said, "guadagni 60s"), "30s in the purse: 30 of 110 units, what they earn: " .. tostring(said))
	said = offer("3371|whole", "item")
	check(has(said, "×10") and has(said, "investi 10s") and has(said, "guadagni 20s"), "sold whole: only the listing it can pay: " .. tostring(said))
	mock.player.money = 90
	check(offer("3371|poor", "commodity") == nil and V.DB().seen["3371|poor"] == nil, "not one unit: no alert, and not noted as told")
	mock.player.money = 50000
	said = offer("3371|poor", "commodity")
	check(has(said, "×110") and has(said, "investi 1g 10s"), "with the gold for it: told, all of it: " .. tostring(said))
	mock.player.money = gold
end

-- ------------------------------------- near ties: the player's own results
-- Rows that earn within a hair of each other (Learn.lua L.NEAR_TIE): the
-- one the player has fewer results of goes first (L.BreakRanked), and its
-- hover says why. Everything else keeps the order of the gold an hour.
do
	local L = ns.Learn
	local c = ns.Char()
	c.learn = nil
	AzerothCapitalAppData = {
		version = 2, generated = mock.now - 3600, market = "eu/normal/alliance",
		prices = { [4368] = { 1000, 1100, 5 }, [8831] = { 1000, 1100, 5 } },
		-- A: 4 goggles of the 5 sold a day, +28s 40c, one in two sells in time. B: 4 lotus,
		-- a little less.
		deals = { { i = 4368, n = 4, max = 1000, sell = 1800, sold = 5, name = "Flying Tiger Goggles" }, { i = 8831, n = 4, max = 1000, sell = 1712, sold = 5, name = "Purple Lotus" } },
		crafts = {}, shopping = {}, posts = {}, notices = {},
	}
	mock.now = mock.now + 5
	ns.Touch()
	local function deals()
		local out = {}
		for _, o in ipairs(H.Opportunities(20)) do if o.kind == "deal" then out[#out + 1] = o end end
		return out
	end
	local d = deals()
	check(#d == 2 and d[1].item == 4368 and d[2].item == 8831 and d[1].learnTie == nil and d[2].learnTie == nil and d[1].rate > d[2].rate,
		"no result of the player's own: the order of the gold an hour")
	-- Twelve auctions of A ended (six sold, six expired: one in two, as the
	-- market says), three of B (two sold): B's chance is the less known.
	for i = 1, 12 do L.Record(c, { kind = "deal", key = "4368", at = mock.now - i * 3600, e = i % 2 == 0 and "s" or "e" }) end
	for i = 1, 3 do L.Record(c, { kind = "deal", key = "8831", at = mock.now - i * 3600, e = i < 3 and "s" or "e" }) end
	mock.now = mock.now + 5
	ns.Touch()
	d = deals()
	check(#d == 2 and d[1].item == 8831 and d[2].item == 4368, "level with each other: the one with fewer results goes first: " .. tostring(d[1] and d[1].what))
	check(d[2].rate > d[1].rate and d[1].rate >= d[2].rate * (1 - L.NEAR_TIE), "only within a hair of it: " .. string.format("%.0f, %.0f", d[1].rate, d[2].rate))
	check(d[1].learnTie == "alla pari con quella sopra: ne hai pochi risultati, vale la pena provarla" and d[2].learnTie == nil, "and says why: " .. tostring(d[1].learnTie))
	check(d[1].learn and d[1].learn.cases == 3 and d[2].learn and d[2].learn.cases == 12, "each with its own results behind its chance of selling")
	local tip = joined(H.Tip(d[1]))
	check(has(tip, "Perché ora: ") and has(tip, "vale la pena provarla.") and has(tip, d[1].learn.text:sub(2)), "on hover, after why now: " .. tip)
	check(math.abs(d[1].learn.sale - d[1].sale) > 0.02 and has(tip, string.format("Contata al %d%%", math.floor(d[1].learn.sale * (tonumber(d[1].conf) or 1) * 100 + 0.5))), "at the chance the rate was counted with: " .. tostring(d[1].learn.sale) .. " / " .. tostring(d[1].sale) .. ": " .. tip)
	check(H.LearnText({}) == nil and not has(joined(H.Tip({ what = "x", where = "y", gold = 100, minutes = 1, rate = 6000 })), "provarla"), "a row the results say nothing of: nothing added")
	-- Far apart: nothing moves, whatever the results.
	AzerothCapitalAppData.deals[2].sell = 1500
	mock.now = mock.now + 5
	ns.Touch()
	d = deals()
	check(d[1].item == 4368 and d[2].item == 8831 and d[2].learnTie == nil, "not level: the order of the gold an hour stays")
	-- The tie-break failing leaves the ranking as it is.
	local real = L.BreakRanked
	L.BreakRanked = function() error("broken") end
	mock.now = mock.now + 5
	ns.Touch()
	d = deals()
	check(#d == 2 and d[1].item == 4368, "a failure there: the ranking stands")
	L.BreakRanked = real
	c.learn = nil
	AzerothCapitalAppData = nil
	mock.now = mock.now + 5
	ns.Touch()
end

-- ------------------------------------------ a price nobody is known to pay
do
	-- A craft whose product one player lists at 500g, never seen selling:
	-- never the one action, never gold the goal counts on.
	local c, db = ns.Char(), AzerothCapitalDB
	local HERB, POTION, LONE = 2447, 929, 858
	for id, name in pairs({ [HERB] = "Peacebloom", [POTION] = "Healing Potion", [LONE] = "Lesser Healing Potion" }) do
		mock.itemInfo[id] = { name, 1, 5, 0, 20, id == HERB and 1 or 20, 0, 1, 0 }
		mock.cachedItems[id], mock.commodities[id] = true, true
	end
	local kept = { db.schematics, db.scan, db.history, c.recipes, mock.containers, mock.player.money }
	db.schematics = { [1] = { out = POTION, name = "Healing Potion", min = 1, max = 1, r = { { HERB, 1 } } }, [2] = { out = LONE, name = "Lesser Healing Potion", min = 1, max = 1, r = { { HERB, 1 } } } }
	c.recipes = { [1] = true, [2] = true }
	mock.player.money = 100 * 10000
	mock.containers = { [0] = { { itemID = LONE, stackCount = 1 } } }
	local function look(lone, history)
		db.history = history
		db.scan = { at = mock.now, market = ns.Scan.Market(), listings = 100, items = {
			[HERB] = { 100, 800, 40, 100, { 100, 400, 101, 400 } }, [POTION] = { 1000, 200, 40, 1000, { 1000, 100, 1010, 100 } }, [LONE] = lone } }
		mock.now = mock.now + 5
		ns.Touch()
		local out = {}
		for _, o in ipairs(H.Opportunities(40)) do if o.kind == "craft" then out[#out + 1] = o end end
		local best, goal = H.Best(), {}
		for _, a in ipairs(ns.Goal.Activities()) do goal[a.key] = a end
		return out, best, goal
	end
	local rows, best, goal = look({ 5000000, 1, 1, 5000000, { 5000000, 1 } })
	check(#rows == 2 and rows[1].item == POTION and not rows[1].doubt and rows[2].item == LONE and rows[2].doubt, "after the craft whose product sells, however much it says: " .. tostring(rows[1] and rows[1].what))
	-- (The price under which it brings nothing: what it brings, over the
	-- units it sells, off the price it counts on.)
	local even = ns.Why.Even(1000, rows[1].gold, rows[1].n, ns.Guard.Cut())
	check(even and even > 0 and even < 1000 and rows[1].change == ns.Why.Change(nil, even), "what would change it: " .. tostring(rows[1].change) .. " / " .. tostring(even))
	check(has(rows[2] and rows[2].why, "prezzo da controllare: non risulta che qualcuno lo compri") and not has(rows[2].why, "al giorno"), "and says why: " .. tostring(rows[2] and rows[2].why))
	check(best and not (best.kind == "craft" and best.item == LONE), "never the one action: " .. tostring(best and best.what))
	check(goal["recipe:1"] and not goal["recipe:2"], "nor what the goal counts on")
	check(not goal.sell or goal.sell.perHour * goal.sell.cap / 60 <= 201, "one held counts ten times what a merchant pays at most: " .. tostring(goal.sell and goal.sell.perHour))
	-- The starting prices, older than a week, say what it sold for: the same.
	local usual, bought = ns.History.Usual, ns.History.Bought
	ns.History.Usual = function(id, m) if id == LONE then return 1000, "pack" end return usual(id, m) end
	ns.History.Bought = function() return true end
	rows, best = look({ 5000000, 1, 1, 5000000, { 5000000, 1 } })
	check(rows[2] and rows[2].item == LONE and has(rows[2].why, "prezzo da controllare: di solito si vendeva a 10s"), "five thousand times its starting price: " .. tostring(rows[2] and rows[2].why))
	check(best and not (best.kind == "craft" and best.item == LONE), "not the one action either")
	rows = look({ 1900, 1, 1, 1900, { 1900, 1 } })
	check(#rows == 2 and not rows[1].doubt and not rows[2].doubt, "under twice it: a craft like any other")
	ns.History.Usual, ns.History.Bought = usual, bought
	-- Ten listings of one player's: ten times its cost is still a price to check.
	rows = look({ 5000000, 10, 10, 5000000, { 5000000, 10 } })
	check(rows[2] and rows[2].item == LONE and rows[2].doubt, "ten of them: the same")
	-- Seen selling at the house: a craft like any other.
	local today = math.floor(mock.now / 86400)
	rows, best = look({ 50000, 1, 1, 50000, { 50000, 1 } }, { [ns.Scan.Market()] = { items = { [LONE] = today .. ":50000:50000:1:3" }, scans = {} } })
	check(rows[1] and rows[1].item == LONE and not rows[1].doubt, "seen selling: first by what it earns: " .. tostring(rows[1] and rows[1].what))
	-- What is held covers one craft, and nobody sells the next one's reagent
	-- (only a merchant's price for it is known): the one, and the other
	-- crafts' rows stay.
	do
		local count, lone = C_Item.GetItemCount, db.schematics[2]
		db.schematics[2] = { out = LONE, name = "Lesser Healing Potion", min = 1, max = 1, r = { { 990099, 1 } } }
		C_Item.GetItemCount = function(id) return id == 990099 and 1 or 0 end
		mock.itemInfo[990099], mock.cachedItems[990099] = { "Odd Root", 1, 5, 0, 20, 7, 9, 40, 0 }, true
		rows = look({ 50000, 1, 40, 50000, { 50000, 1 } })
		local one
		for _, x in ipairs(rows) do if x.item == LONE then one = x end end
		check(#rows == 2 and one and one.n == 1 and one.cost == 0, "a reagent held for one craft and without a price: one craft, and the others' rows")
		C_Item.GetItemCount, db.schematics[2] = count, lone
	end
	db.schematics, db.scan, db.history, c.recipes, mock.containers, mock.player.money = kept[1], kept[2], kept[3], kept[4], kept[5], kept[6]
	mock.now = mock.now + 5
	ns.Touch()
end

io.write(string.format("home tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
