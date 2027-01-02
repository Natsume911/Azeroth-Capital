-- A new player's first days, on the simulated client: what the screens say
-- must be true for this character, possible now and said once.
--
--   cd addon/tests && lua5.1 test_newplayer.lua

package.path = "./?.lua;" .. package.path

local failures, passed = 0, 0
local function check(cond, msg)
	if cond then
		passed = passed + 1
	else
		failures = failures + 1
		io.stderr:write("FAIL: " .. msg .. "\n")
	end
end
local function has(text, part) return type(text) == "string" and text:find(part, 1, true) ~= nil end
local function plain(t) return (tostring(t or ""):gsub("|c%x%x%x%x%x%x%x%x", ""):gsub("|r", "")) end

-- A login: the simulated client from the start, `before` run before the
-- addon loads. `hold`: what waits a second or more waits in `mock.waits`
-- until mock.wait(seconds).
local function login(o)
	o = o or {}
	for _, g in ipairs({ "AzerothCapitalDB", "AzerothCapitalAppData", "AzerothCapitalWorldData", "AzerothCapitalWorldPrices", "Auctionator", "TomTom" }) do _G[g] = nil end
	local mock = dofile("wow_mock.lua")
	mock.player = { guid = "Player-0000-DEMO0001", name = "Demo", surname = "", faction = "Alliance", race = "Human", class = "WARRIOR", level = 60, money = 100000 }
	for k, v in pairs(o.player or {}) do mock.player[k] = v end
	mock.containers = { [0] = o.bags or {} }
	mock.owned, mock.mail, mock.merchant = {}, {}, {}
	if o.now then mock.now = o.now end
	GetLocale = function() return o.locale or "enUS" end
	-- (No profession unless given: { { name, rank, max }, … }.)
	GetProfessions = function() local p = o.profs or {} return p[1] and 1, p[2] and 2 end
	GetProfessionInfo = function(i) local p = (o.profs or {})[i] if p then return p[1], 0, p[2], p[3], 0, 0, 100 + i end end
	C_Item.GetItemCount = function(id)
		local n = 0
		for bag = 0, 5 do for _, e in pairs(mock.containers[bag] or {}) do if e.itemID == id then n = n + (e.stackCount or 1) end end end
		return n
	end
	mock.waits, mock.clock = {}, 0
	if o.hold then
		C_Timer.After = function(sec, f) if sec >= 0.2 then mock.waits[#mock.waits + 1] = { mock.clock + sec, f } else f() end end
	end
	function mock.wait(sec)
		local to = mock.clock + sec
		while true do
			local k
			for i, w in ipairs(mock.waits) do if w[1] <= to and (not k or w[1] < mock.waits[k][1]) then k = i end end
			if not k then break end
			local w = table.remove(mock.waits, k)
			mock.clock = w[1]
			w[2]()
		end
		mock.clock = to
	end
	if o.before then o.before(mock) end
	AzerothCapitalDB = nil
	local ns = mock.loadAddon("../AzerothCapital")
	if o.save then
		AzerothCapitalDB = o.save
		o.save.schema = ns.SCHEMA
		for _, k in ipairs({ "characters", "schematics", "points", "settings" }) do o.save[k] = o.save[k] or {} end
	end
	mock.fire("ADDON_LOADED", "AzerothCapital")
	mock.fire("PLAYER_LOGIN")
	mock.fire("PLAYER_ENTERING_WORLD", true, false)
	return ns, mock
end

-- What the addon adds to an item's tooltip, its lines joined.
local function tooltip(mock, id)
	local tt = mock.newTooltip(mock.link(id))
	for _, hook in ipairs(mock.tooltipHooks) do hook(tt, { id = id, type = 0 }) end
	for i, l in ipairs(tt.lines) do tt.lines[i] = plain(l) end
	return table.concat(tt.lines, "\n")
end

-- ------------------------------------- a visit to Blackwater's auction house
-- The newest scan is of another house (Blackwater's, or the other faction's
-- by a second character): this character's own house keeps its scan and its
-- advice.
do
	local now = 1784894400
	local function scan(market, at, price) return { market = market, at = at, listings = 9, items = { [12360] = { price, 40, 300, price, { price, 40 }, 40 }, [765] = { price, 40, 300, price, { price, 40 }, 40 } } } end
	local ns, mock = login({ now = now, bags = { { itemID = 12360, stackCount = 5 } }, save = { scan = scan("eu/normal/neutral", now - 600, 30000), scans = { ["eu/normal/alliance"] = scan("eu/normal/alliance", now - 3600, 20000) }, settings = { autoScan = false } } })
	check(ns.Scan.Market() == "eu/normal/alliance" and ns.Scan.Last().market == "eu/normal/neutral", "away from the goblins, the newest scan is Blackwater's")
	check(ns.GetPrice(12360) == 20000, "the price is the faction house's")
	check(ns.Guard.Ask(12360) == 20000, "what a post can ask, from the same scan: " .. tostring((ns.Guard.Ask(12360))))
	check(ns.Guard.BookFor(12360) ~= nil, "the listings of the faction house's scan too")
	check(has(tooltip(mock, 12360), "Sell 5 at"), "the tooltip still says what to do with it: " .. tooltip(mock, 12360))
	check(#ns.NativeAuction.Posts() == 1, "and it is still among what to post")
	check(ns.Planner.Env("alchemy").source == "scan", "the path's prices are the faction house's scan")
	-- The auction house opened: its own scan is an hour old, whatever was
	-- read at the goblins' ten minutes ago.
	ns.db.settings.autoScan = true
	mock.now = now + 600
	check(ns.Scan.AutoScanDue(), "its prices are read again when it opens")
end

-- ------------------------------------------- the merchant a player is sent to
-- The same goods at the same price from three merchants of the catalogue:
-- the nearest one, never one in a zone far over the character's level, and
-- only as many as the gold pays for.
do
	local now = 1784894400
	local GOODS = 990504
	local function merchants(level, money, map)
		return login({ now = now, player = { level = level, money = money }, before = function(mock)
			mock.itemInfo[GOODS] = { "Demo Goods", 1, 5, 0, 20, 25, 7, 11, 0 }
			mock.cachedItems[GOODS] = true
			mock.position = { map = map or 1429, x = 0.5, y = 0.5, name = "Elwynn Forest" }
			local levels = { [1429] = { 1, 10 }, [1436] = { 6, 20 }, [1437] = { 20, 30 }, [1452] = { 53, 60 } }
			C_Map.GetMapInfo = function(id) return { mapID = id, name = ({ [1429] = "Elwynn Forest", [1436] = "Westfall", [1437] = "Wetlands", [1452] = "Winterspring" })[id], parentMapID = id == 1452 and 1414 or (id > 1415 and 1415 or 0), mapType = id > 1415 and 3 or 2 } end
			C_Map.GetMapLevels = function(id) local l = levels[id] or { 0, 0 } return l[1], l[2], 0, 0 end
			dofile("world_fixture.lua")
			local b, goods = "1.60.1.71309", { GOODS, 500, 5, 0 }
			AzerothCapitalWorldData.V = { [10] = { "Demo Far", 1437, 1, 1, 1, b, goods }, [20] = { "Demo Snow", 1452, 1, 1, 0, b, goods }, [30] = { "Demo Near", 1429, 1, 1, 1, b, goods }, [40] = { "Demo Next", 1436, 1, 1, 1, b, goods } }
			AzerothCapitalWorldData.Z = { [1429] = { 1436 }, [1436] = { 1429 }, [1437] = { 1424 }, [1452] = { 1450 } }
			AzerothCapitalWorldData.F[1437], AzerothCapitalWorldData.F[1452] = {}, {}
		end, save = { settings = { autoScan = false }, client = { build = "1.60.1.71309" }, scan = { market = "eu/normal/alliance", at = now - 60, listings = 9, items = { [GOODS] = { 900, 60, 90, 900, { 900, 60 }, 60 } } },
			history = { ["eu/normal/alliance"] = { day = math.floor(now / 86400), items = {} } } } })
	end
	local function row(ns)
		for _, o in ipairs(ns.Home.Opportunities(20)) do if o.kind == "resale" then return o end end
	end
	local function weighAgain(ns)
		local out = {}
		for k, v in pairs(ns.db.merchants or {}) do out[k] = v end
		ns.db.merchants = out
	end
	local was = nil
	local function only(ns, sold)
		was = ns.Guard.Ask
		-- (What the login worked out ahead is weighed again.)
		weighAgain(ns)
		ns.Guard.Ask = function(id) if id == GOODS then return 900, 900, sold, "scan" end return was(id) end
	end
	local ns, mock = merchants(5, 100000)
	only(ns, 40)
	local o = ns.Resale.OwnLines()[1]
	check(o and o.m == "Demo Near" and o.place.map == 1429, "the merchant beside the player, not the first of the catalogue: " .. tostring(o and o.m))
	local r = row(ns)
	check(r and r.where == "Demo Near (Elwynn Forest, you have not met them yet)", "and where he is, in the row: " .. tostring(r and r.where))
	check(r and r.minutes < 5, "minutes of a merchant on this map: " .. tostring(r and r.minutes))
	-- The next zone: his neighbour there, from the same list.
	mock.position = { map = 1436, x = 0.5, y = 0.5, name = "Westfall" }
	check(ns.Resale.OwnLines()[1].m == "Demo Next", "in the next zone, the one there")
	-- None near: a zone the level cannot reach is not proposed, and one
	-- across the continent counts its way.
	ns, mock = merchants(5, 100000)
	AzerothCapitalWorldData = nil
	only(ns, 40)
	local offers = ns.World.Offers
	weighAgain(ns)
	ns.World.Offers = function() local out = {} for _, x in ipairs(offers()) do if x.npc <= 20 then out[#out + 1] = x end end return out end
	check(#ns.Resale.OwnLines() == 0, "level 5: neither the Wetlands' innkeeper nor Winterspring's")
	mock.player.level = 23
	o = ns.Resale.OwnLines()[1]
	check(o and o.m == "Demo Far", "level 23: the Wetlands' one, not Winterspring's")
	ns.Touch()
	r = row(ns)
	check(r and r.minutes > 10, "with the way there counted: " .. tostring(r and r.minutes))
	-- As many as the gold pays for, whole purchases of the merchant's five,
	-- with what puts them up for sale.
	ns = merchants(5, 1000)
	only(ns, 60)
	local deposit = ns.Guard.Deposit(GOODS, 10, 900, { 0.6, 0.6, 0.6 })
	check(deposit > 0, "ten of them ask a deposit: " .. deposit)
	r = row(ns)
	check(r and r.what == "5× Demo Goods: merchant to auction" and r.cost == 500, "10 silver, the price of ten: five, and their deposit: " .. tostring(r and r.what))
	ns = merchants(5, 1000 + deposit)
	only(ns, 60)
	r = row(ns)
	check(r and r.what == "10× Demo Goods: merchant to auction" and r.cost == 1000, "with their deposit too: ten of them, not fifteen: " .. tostring(r and r.what))
	-- One copper: nothing the player cannot buy as a thing to do.
	ns, mock = merchants(5, 1)
	only(ns, 60)
	r = row(ns)
	check(r and r.later and has(r.what, "when you have") and ns.Home.Action(r) == nil, "a copper: last in the list, with the gold it asks: " .. tostring(r and r.what))
	for _, t in ipairs(ns.Session.Tasks()) do check(t.key ~= "resale", "and never the guide's next step: " .. tostring(t.title)) end
	-- A goal: a purchase today's gold does not pay is no step of it, and the
	-- days ahead still count all the house takes.
	for _, money in ipairs({ 1, 1100, 100000 }) do
		ns = merchants(5, money)
		only(ns, 60)
		ns.Goal.Set(100 * 10000, 30, "usual")
		local act
		for _, a in ipairs(ns.Goal.Activities()) do if a.kind == "resale" then act = a end end
		check(act and act.unit == 500 and math.abs(act.capHour * act.cap / 60 - 1500) < 1e-6, money .. " copper: a purchase of five, fifteen a day: " .. tostring(act and act.unit) .. " " .. tostring(act and act.capHour * act.cap / 60))
		for _, x in ipairs(ns.Goal.Steps().steps) do check(not has(x.text, "when you have"), "no step that waits for gold: " .. tostring(x.text)) end
	end
end

-- ------------------------------------------------- the deposit of a post
-- What the bags hold is sold before anything is bought: the goal's first
-- step at the auction house is the post, with the figures of Today's row;
-- with gold for no deposit, no screen says to post now.
do
	local now = 1784894400
	local GOODS, CLOTH = 990504, 990505
	local function atHouse(money, goal)
		local ns, mock = login({ now = now, player = { level = 23, money = money }, bags = { { itemID = CLOTH, stackCount = 10 } }, before = function(mock)
			for id, d in pairs({ [GOODS] = { "Demo Goods", 1, 5, 0, 20, 25, 7, 11, 0 }, [CLOTH] = { "Demo Cloth", 1, 5, 0, 20, 100, 7, 5, 0 } }) do mock.itemInfo[id], mock.cachedItems[id] = d, true end
			mock.position = { map = 1429, x = 0.5, y = 0.5, name = "Elwynn Forest" }
			dofile("world_fixture.lua")
			AzerothCapitalWorldData.V = { [30] = { "Demo Near", 1429, 1, 1, 1, "1.60.1.71309", { GOODS, 100, 5, 0 } } }
		end, save = { settings = { autoScan = false }, client = { build = "1.60.1.71309" }, history = { ["eu/normal/alliance"] = { day = math.floor(now / 86400), items = {} } },
			scan = { market = "eu/normal/alliance", at = now - 60, listings = 9, items = { [GOODS] = { 900, 60, 90, 900, { 900, 60 }, 60 }, [CLOTH] = { 400, 60, 90, 400, { 400, 60 }, 60 } } } } })
		if goal then ns.Goal.Set(100 * 10000, 30, "usual") end
		AuctionHouseFrame.shown = true
		mock.fire("AUCTION_HOUSE_SHOW")
		mock.now = now + 5
		ns.Touch()
		return ns, mock
	end
	local function row(ns) for _, o in ipairs(ns.Home.Opportunities(20)) do if o.key == "sell:bags" then return o end end end
	-- Two hundred of vendor worth a stack, a merchant's goods that would take
	-- all the gold.
	local ns = atHouse(700, true)
	local asks = ns.Guard.Deposit(CLOTH, 10, 400)
	check(asks > 0, "the post asks a deposit: " .. tostring(asks))
	local s = ns.Goal.Steps()
	check(s.steps[1] and s.steps[1].keys[1] == "sell" and s.steps[1].place == "auction", "what the bags hold first: " .. tostring(s.steps[1] and s.steps[1].text))
	local hero, r = ns.Home.Hero(), row(ns)
	check(hero.source == "goal" and hero.step.keys[1] == "sell", "the one action is that step")
	check(r and hero.gold == r.gold and hero.minutes == r.minutes and hero.rate == r.rate and hero.figures == ns.Home.FiguresText(r), string.format("one figure for one post: %s in %s min, the row %s in %s", tostring(hero.gold), tostring(hero.minutes), tostring(r and r.gold), tostring(r and r.minutes)))
	-- One copper.
	for _, goal in ipairs({ false, true }) do
		ns = atHouse(1, goal)
		hero, r = ns.Home.Hero(), row(ns)
		check(not has(hero.title, "Post"), "one copper" .. (goal and ", with a goal" or "") .. ": not told to post: " .. tostring(hero.title))
		check(r and r.later and has(r.what, "when you have") and has(r.why, "sell something to a merchant first"), "the row says what it takes: " .. tostring(r and r.what))
	end
	local n = ns.Session.Next()
	check(not (n.first and n.first.key == "sell") or n.first.costs, "nor by the guide before what earns")
end

-- ------------------------------------------------------ the first login
-- The usual prices that come with the addon are in before Today opens by
-- itself: its first screen is the home, never the steps for a player
-- without prices, and the footer says where the prices are from. Without
-- them, the steps.
do
	local function first(prices, profs)
		return login({ hold = true, now = 1784894400, player = { level = 12, money = 5000 }, profs = profs or { { "Alchimia", 60, 75 } }, bags = { { itemID = 2447, stackCount = 5 } }, before = function(mock)
			local load = C_AddOns and C_AddOns.LoadAddOn
			mock.position = { map = 1429, x = 0.5, y = 0.5, name = "Elwynn Forest" }
			C_AddOns.GetAddOnInfo = function(name) if name == "AzerothCapital_World" then return name, "x", "x", true, nil end return nil, nil, nil, false, "MISSING" end
			C_AddOns.LoadAddOn = function(name)
				if name ~= "AzerothCapital_World" then return load and load(name) end
				dofile("world_fixture.lua")
				if prices then AzerothCapitalWorldPrices = { format = 1, day = math.floor(1784894400 / 86400) - 1, houses = { ["eu/normal/alliance"] = prices } } end
				mock.fire("ADDON_LOADED", name)
				return true
			end
		end })
	end
	-- (Peacebloom, 2447: 1 silver 20, 90 a day.)
	local pack = "1vzB03c2i"
	local ns, mock = first(pack)
	local T = ns.Terminal
	mock.wait(4.5)
	check(not (T.frame and T.frame:IsShown()), "Today waits for the prices")
	mock.wait(3)
	check(ns.Pack.state == "loaded" and T.frame and T.frame:IsShown() and T.tab == "today", "it opens by itself once they are in: " .. tostring(ns.Pack.state))
	check(ns.PriceSource(2447) == "pack", "with the usual price of the herb: " .. tostring(ns.PriceSource(2447)))
	check(not ns.Welcome.TodayFirst(), "no steps: the home")
	check(not has(plain(T.Footer()), "No prices yet") and has(plain(T.Footer()), "Starting prices of ") and has(plain(T.Footer()), "open the auction house for today's"), "the footer names them, dated: " .. plain(T.Footer()))
	-- One guide at login: no news of what to sell at prices nobody asks
	-- today, beside another first thing to do.
	ns, mock = first(pack, {})
	mock.wait(20)
	check(ns.Session.ToSell().n == 1, "a herb to post, at its usual price")
	for _, e in ipairs(ns.db.news or {}) do check(e.key ~= "plan", "no plan of the day on the usual prices alone: " .. tostring(e.text)) end
	ns, mock = first(nil)
	mock.wait(8)
	check(ns.Terminal.frame:IsShown() and ns.Welcome.TodayFirst() and has(plain(ns.Terminal.Footer()), "No prices yet"), "without them: the steps, as before")
end

-- ------------------------------------------------------- one count, one word
do
	local ns = login({ profs = { { "Alchimia", 60, 75 } } })
	-- A recipe a merchant pays for, materials for thirty: as many on the
	-- profession window's step as on Today's row.
	ns.Terminal.Recipes = function() return { { spell = 2330, out = 118, name = "Demo Kit", craftable = 30, crafts = 1, yield = 1, profit = 100, outlet = "merchant", reagents = {} } } end
	local n = ns.Home.CraftCount({ spell = 2330, out = 118, outlet = "merchant", yield = 1 }, ns.Home.Made())
	local crafts = ns.Session.Crafts()
	check(crafts[1] and crafts[1].spell == 2330 and crafts[1].n == n, string.format("one number of crafts: %s here, %s on Today", tostring(crafts[1] and crafts[1].n), tostring(n)))
	-- The login's line in the client's language.
	for _, l in ipairs({ { "deDE", "neu" }, { "frFR", "lire" }, { "esES", "sin leer" }, { "enUS", "new" } }) do
		ns = login({ locale = l[1], now = 1784894400 })
		ns.db.news = nil
		ns.Notify("plan", ("Demo "):rep(20), { key = "demo" })
		check(has(ns.News.LoginLine(), "1 ") and has(ns.News.LoginLine(), l[2]), l[1] .. ": " .. tostring(ns.News.LoginLine()))
	end
end

-- ------------------------------------------------------ texts whole
-- The sentence of an empty list has its whole row, on two lines; a list
-- with something in it goes back to one line beside its amounts. The bar
-- leaves "nothing yet" out when the step's figures are there.
do
	local ns = login({ now = 1784894400 })
	local T = ns.Terminal
	T.Show()
	T.Select("sell")
	local col = T.panes.sell.notices
	local row, set = col.rows[1], {}
	row.left.SetWidth = function(_, w) set.width = w end
	row.left.SetMaxLines = function(_, n) set.lines = n end
	row.alone = nil
	T.Refresh()
	check(has(plain(row.left:GetText()), "a red label says who sells below you") and set.width == col.width - 12 and set.lines == 2, "the sentence of an empty list: its row's width, two lines: " .. tostring(set.width))
	col:Fill({ { "2× Demo Goods", "at auction · 12s", 1 }, { "1× Demo Cloth", "at auction · 3s", 2 } }, "nothing")
	check(set.width == col.width - math.max(T.TextWidth(row.right) + 10, 0) - 32 and set.lines == 1, "with amounts beside: one line, its own room: " .. tostring(set.width))
	local _, sub = ns.Hud.Lines({ title = "x", gold = 1200, rate = 2400, minutes = 30 })
	check(not has(sub, "nothing yet"), "the bar: the figures alone: " .. plain(sub))
	_, sub = ns.Hud.Lines({ title = "x" })
	check(has(sub, "nothing yet"), "without figures, the session")
end

-- -------------------------------------------------- the day after
-- What a scan said is of its moment ("keep the window open", "Your first
-- step"): gone at the next login, or after a /reload in the middle of it.
do
	local ns, mock = login({ now = 1784894400 })
	ns.Notify("scan", "Your first step: Post 4 items", { key = "first", action = "today" })
	ns.Notify("scan", "Reading the prices, keep the window open", { key = "scan", urgent = true })
	ns.Notify("sold", "Sold 2 auctions", { key = "sold" })
	mock.now = mock.now + 20 * 3600
	ns.Session.LoginNews()
	local keys = {}
	for _, e in ipairs(ns.db.news or {}) do keys[e.key or "?"] = true end
	check(not keys.first and not keys.scan, "yesterday's first step and the scan's words are no news")
	check(keys.sold, "what was sold stays")
end

-- ------------------------------------- the way to the auction house
-- In the jungle, Booty Bay's auctioneer is the nearest ever opened; the
-- figures are the faction house's, and so is the way.
do
	local ns, mock = login({ now = 1784894400, before = function(mock) mock.position = { map = 1434, x = 0.35, y = 0.11, name = "Stranglethorn Vale" } end })
	ns.db.places = { ["npc:1"] = { k = "auction", n = "Auctioneer Demo", id = 1, map = 1434, x = 28, y = 76, z = "Stranglethorn Vale", h = "neutral", at = 1784894300 } }
	local p = ns.Session.PlaceFor("auction")
	check(p and p.h ~= "neutral", "not Blackwater's: " .. tostring(p and p.n))
	check(ns.Home.Reach("auction", nil, nil, 1434) == "far", "nor its minutes")
	ns.CurrentHouse = function() return "neutral" end
	p = ns.Session.PlaceFor("auction")
	check(p and p.h == "neutral" and ns.Home.Reach("auction", nil, nil, 1434) == "near", "in the goblins' town, theirs, whose prices are said there")
end

-- ------------------------------------------ nobody farms in enemy land
-- A dwarf in Dun Morogh, whose lowest creatures the catalogue
-- does not know, was sent to the undead's Tirisfal Glades. Elwynn is his.
do
	local function fill(faction, map, level, money, more)
		more = more or {}
		return login({ now = 1784894400, bags = more.bags, profs = more.profs, save = more.save, player = { level = level or 12, faction = faction, money = money or 100000 }, before = function(mock)
			mock.position = { map = map, x = 0.5, y = 0.5, name = "Here" }
			AzerothCapitalWorldData = {
				format = 1, build = "1.60.1.71309", oldest = "1.60.1.70000", builds = 2, collected = "2026-12-10", credit = { it = "Prova", en = "Test" }, attribution = "Test.",
				V = {}, S = {}, T = {}, D = { c1 = {}, c2 = {}, c3 = {} }, Z = { [1426] = { 1432 }, [1432] = { 1426 }, [1429] = { 1436 }, [1420] = { 1421 }, [1421] = { 1420 } },
				W = { c1 = { "Demo Wolf", 1429, 500, 500, 2, 3, 60, 60, 0, 60, 60, 1200, 60, 0, 0 }, c2 = { "Demo Zombie", 1420, 500, 500, 2, 3, 60, 60, 0, 60, 60, 6000, 60, 0, 0 }, c3 = { "Demo Convert", 2521, 500, 500, 2, 3, 60, 60, 0, 60, 60, 6000, 60, 0, 0 } },
				F = { [1426] = {}, [1429] = { "c1", 500, 500 }, [1420] = { "c2", 500, 500 }, [2521] = { "c3", 500, 500 } },
			}
			for i = 1, 5 do
				AzerothCapitalWorldData.T[i] = { "Demo Undead " .. i, 1420, 1, 1, 2, "alchemy" }
				AzerothCapitalWorldData.T[10 + i] = { "Demo Human " .. i, 1429, 1, 1, 1, "alchemy" }
			end
		end })
	end
	local function names(ns, level)
		local out = {}
		check(ns.World.Ensure() ~= nil, "the catalogue: " .. tostring(ns.World.state))
		local rows, _, _, pending
		for _ = 1, 6 do rows, _, _, pending = ns.World.FarmSpots(level or 12) if not pending then break end ns.Touch() end
		for _, x in ipairs(rows or {}) do out[#out + 1] = ns.World.SourceText(x.key, true):match("Demo %a+") end
		table.sort(out)
		return table.concat(out, ",")
	end
	local ns = fill("Alliance", 1426)
	local got = names(ns)
	check(got == "Demo Wolf", "a dwarf farms in his faction's land, the undead's and a land apart left out: " .. got)
	check(ns.World.Reachable(1429) and not ns.World.Reachable(1420), "nor is he sent to a merchant there")
	got = names((fill("Horde", 1420)))
	check(got == "Demo Zombie", "an undead at home: " .. got)
	got = names((fill("Alliance", 2521)))
	check(got == "Demo Convert,Demo Wolf", "who stands in the land apart farms it: " .. got)
	-- Level 3: nobody walks to Elwynn for a wolf. What is true for him: the
	-- grey things sold, two gathering professions once he can pay them, his
	-- quests with what he holds that sells. One step.
	local SCRAP, ORE, LEATHER, HERB = 990511, 2770, 2318, 2447
	local PRICE = { [ORE] = 120, [LEATHER] = 80, [HERB] = 40 }
	local function low(money, more, after)
		more.save = { settings = { autoScan = false }, scan = { market = "eu/normal/alliance", at = 1784894340, listings = 9, items = { [900099] = { 900, 60, 90, 900, { 900, 60 }, 60 } } },
			history = { ["eu/normal/alliance"] = { day = math.floor(1784894400 / 86400), items = {} } } }
		local ns, mock = fill("Alliance", 1426, 3, money, more)
		mock.itemInfo[SCRAP], mock.cachedItems[SCRAP] = { "Demo Scrap", 0, 5, 0, 20, 9, 15, 0, 0 }, true
		for id, n in pairs({ [ORE] = "Demo Ore", [LEATHER] = "Demo Leather", [HERB] = "Demo Herb" }) do mock.itemInfo[id], mock.cachedItems[id] = { n, 1, 5, 0, 20, 1, 7, 5, 0 }, true end
		local was = ns.Guard.Ask
		ns.Guard.Ask = function(id, c) if PRICE[id] then return PRICE[id], PRICE[id], 50, "scan" end return was(id, c) end
		local d = ns.World.Ensure()
		d.T[30], d.T[31], d.T[32] = { "Demo Miner", 1426, 500, 260, 1, "mining" }, { "Demo Skinner", 1420, 1, 1, 2, "skinning" }, { "Demo Herbalist", 1429, 1, 1, 1, "herbalism" }
		if after then after(ns) end
		check(names(ns, 3) == "", "nothing far away for level 3")
		ns.Touch()
		return ns.Home.Hero() or {}, ns
	end
	local hero, own = low(1, { bags = { { itemID = SCRAP, stackCount = 5, quality = 0 } } })
	check(hero.title == "Sell 5 grey items to a merchant" and hero.gold == 45, "one copper and a few grey things: the merchant: " .. tostring(hero.title))
	hero, own = low(1, {})
	check(hero.source == "young" and hero.title == "Keep questing" and has(hero.detail, "keep cloth, leather, ore and herbs") and hero.button.kind == "none", "one copper, empty bags: his quests: " .. tostring(hero.title) .. " · " .. tostring(hero.detail))
	hero, own = low(300, {})
	check(hero.title == "Take up Mining and Skinning: they pay from the first point", "three silver: what pays most from the first point: " .. tostring(hero.title))
	check(has(hero.detail, "Demo Ore 1s 20c, Demo Leather 80c") and has(hero.detail, "trainer: Demo Miner (") and hero.button.label == "Take me there" and has(table.concat(hero.tip, "|"), "Mining: it takes a "), "with their prices here, the trainer and the tool: " .. tostring(hero.detail))
	-- The Professions page of who has none says it too, at any gold, with
	-- the way to the trainer.
	for _, money in ipairs({ 300, 1 }) do
		hero, own = low(money, {})
		own.Terminal.Show()
		own.Terminal.ShowTab("professions")
		local page = own.Terminal.panes.professions
		check(has(page.empty:GetText(), "No profession yet. What pays most here: Mining and Skinning.") and page.go:IsShown() and page.go:GetText() == "Take me there", "no profession: what to take up: " .. tostring(page.empty:GetText()))
		local went
		own.Places.Go = function(place) went = place end
		page.go:Click()
		check(went and has(own.Places.Describe(went), "Demo Miner"), "and the way to its trainer")
	end
	hero, own = low(300, { profs = { { "Tailoring", 1, 75 } } })
	check(hero.title == "Take up Mining: it pays from the first point", "one free slot: one: " .. tostring(hero.title))
	hero, own = low(300, { profs = { { "Mining", 1, 75 } }, bags = { { itemID = ORE, stackCount = 4 } } }, function(ns) ns.Home.Best = function() return nil end end)
	check(hero.title == "Keep questing" and has(hero.detail, "keep to sell: 4× Demo Ore 4s"), "one taken: his quests, with what he holds: " .. tostring(hero.title) .. " · " .. tostring(hero.detail))
	-- With a goal: the same one step, its measure under it.
	hero, own = low(1, {}, function(ns) ns.Goal.Set(100 * 10000, 30, "usual") end)
	local steps = own.Goal.Steps()
	check(hero.title == "Keep questing" and steps and has(steps.steps[1] and steps.steps[1].text, "Measure: the creatures of your quests for 10 min"), "with a goal, no spot far away either: " .. tostring(hero.title) .. " · " .. tostring(steps and steps.steps[1] and steps.steps[1].text))
	AzerothCapitalWorldData = nil
end

-- The login's "Today sell … (prices from 4 days ago)" and an interrupted
-- scan's words: gone once a scan has read today's prices.
do
	local now = 1784894400
	local CLOTH = 990505
	local ns, mock = login({ now = now, player = { level = 23, money = 50000 }, bags = { { itemID = CLOTH, stackCount = 10 } }, before = function(mock)
		mock.itemInfo[CLOTH], mock.cachedItems[CLOTH] = { "Demo Cloth", 1, 5, 0, 20, 100, 7, 5, 0 }, true
	end, save = { settings = { autoScan = false }, scan = { market = "eu/normal/alliance", at = now - 4 * 86400, listings = 9, items = { [CLOTH] = { 4000, 60, 90, 4000, { 4000, 60 }, 60 } } },
		history = { ["eu/normal/alliance"] = { day = math.floor(now / 86400), items = {} } } } })
	local function said(key) for _, e in ipairs(ns.db.news or {}) do if e.key == key then return e.text or true end end return nil end
	ns.Session.LoginNews()
	check(has(tostring(said("plan")), "4 days ago"), "the login says how old its prices are: " .. tostring(said("plan")))
	mock.replicate = {}
	for k = 0, 59 do mock.replicate[k] = { itemID = CLOTH, count = 5, buyout = 5 * (3900 + k) } end
	AuctionHouseFrame.shown = true
	mock.fire("AUCTION_HOUSE_SHOW")
	-- (Closed before the list came.)
	check(ns.Scan.Start(), "a scan starts: " .. tostring(ns.Scan.status))
	AuctionHouseFrame.shown = false
	mock.fire("AUCTION_HOUSE_CLOSED")
	check(has(tostring(said("scan")), "interrupted") and said("plan"), "cut short, it says so: " .. tostring(said("scan")))
	mock.now = now + 16 * 60
	now = mock.now
	AuctionHouseFrame.shown = true
	mock.fire("AUCTION_HOUSE_SHOW")
	check(ns.Scan.Start(), "and starts again: " .. tostring(ns.Scan.status))
	mock.fire("REPLICATE_ITEM_LIST_UPDATE")
	check(ns.Scan.ForHouse(ns.Scan.Market()).at >= now, "the scan is done")
	check(not said("plan") and not said("scan"), "neither is news any more: " .. tostring(said("plan")) .. ", " .. tostring(said("scan")))
end

-- The headings in capitals: every accent of the addon's languages.
do
	local ns = login()
	check(ns.Upper("d'où ça, prêtes, für Höhle, señal, più già, cœur, ß ÷") == "D'OÙ ÇA, PRÊTES, FÜR HÖHLE, SEÑAL, PIÙ GIÀ, CŒUR, ß ÷", "capitals: " .. ns.Upper("d'où ça, prêtes, für Höhle, señal, più già, cœur, ß ÷"))
end

-- ------------------------------------ the merchant, wherever one stands
-- The best merchant is chosen from where the character is: one of the
-- other faction's land only while standing there, and the nearest one's
-- own lot, not the first's.
do
	local now, GOODS = 1784894400, 990504
	local ns, mock = login({ now = now, player = { level = 20, money = 100000 }, before = function(mock)
		mock.itemInfo[GOODS], mock.cachedItems[GOODS] = { "Demo Goods", 1, 5, 0, 20, 25, 7, 11, 0 }, true
		mock.position = { map = 1411, x = 0.5, y = 0.5, name = "Durotar" }
		dofile("world_fixture.lua")
		local b = "1.60.1.71309"
		AzerothCapitalWorldData.V = { [10] = { "Demo Orc", 1411, 1, 1, 0, b, { GOODS, 500, 5, 0 } }, [30] = { "Demo Near", 1429, 1, 1, 1, b, { GOODS, 100, 1, 0 } } }
		AzerothCapitalWorldData.Z = { [1429] = { 1436 }, [1436] = { 1429 }, [1411] = { 1413 } }
		AzerothCapitalWorldData.T = {}
		for i = 1, 5 do AzerothCapitalWorldData.T[i] = { "Demo Grunt " .. i, 1411, 1, 1, 2, "alchemy" } end
	end, save = { settings = { autoScan = false }, client = { build = "1.60.1.71309" }, scan = { market = "eu/normal/alliance", at = now - 60, listings = 9, items = { [GOODS] = { 900, 60, 90, 900, { 900, 60 }, 60 } } },
		history = { ["eu/normal/alliance"] = { day = math.floor(now / 86400), items = {} } } } })
	local was = ns.Guard.Ask
	ns.Guard.Ask = function(id) if id == GOODS then return 900, 900, 40, "scan" end return was(id) end
	local o = ns.Resale.OwnLines()[1]
	check(o and o.m == "Demo Orc" and o.lot == 500, "standing in Durotar, the merchant there: " .. tostring(o and o.m))
	mock.position = { map = 1429, x = 0.5, y = 0.5, name = "Elwynn Forest" }
	o = ns.Resale.OwnLines()[1]
	check(o and o.m == "Demo Near" and #o.from == 1, "back home, nobody is sent to Durotar: " .. tostring(o and o.m) .. " of " .. tostring(o and #o.from))
	check(o and o.lot == 100 and o.per == 1, "and he asks for one at a time: " .. tostring(o and o.lot) .. " for " .. tostring(o and o.per))
	ns.Guard.Ask, AzerothCapitalWorldData = was, nil
end

-- ------------------------------------------------- the first gold: greys
-- What is grey has a merchant's price and no other: said in the tooltip,
-- in one line of the Sell list, and as the first step of who has nothing.
do
	local now = 1784894400
	local GREY = { 990510, 990511, 990512 }
	local bags = {}
	for i, id in ipairs(GREY) do bags[i] = { itemID = id, stackCount = i + 1, hyperlink = "|Hitem:" .. id .. "::::::::3:::::|h[Demo Scrap " .. i .. "]|h", quality = 0 } end
	bags[4] = { itemID = 990520, stackCount = 2, hyperlink = "|Hitem:990520::::::::3:::::|h[Demo Cloth]|h", quality = 1 }
	local ns, mock = login({ now = now, player = { level = 3, money = 1 }, bags = bags, before = function(mock)
		for i, id in ipairs(GREY) do mock.itemInfo[id], mock.cachedItems[id] = { "Demo Scrap " .. i, 0, 5, 0, 20, i * 4, 15, 0, 0 }, true end
		mock.itemInfo[990520], mock.cachedItems[990520] = { "Demo Cloth", 1, 5, 0, 20, 7, 7, 5, 0 }, true
		mock.position = { map = 1426, x = 0.5, y = 0.5, name = "Dun Morogh" }
	end, save = { settings = { autoScan = false, seen = {} } } })
	local T, H = ns.Terminal, ns.Home
	local v = ns.Verdict(GREY[1], nil, {})
	check(v and v.kind == "vendor" and v.text == "Sell 2 to a merchant" and v.figure == 8, "the tooltip: to a merchant, with his price: " .. tostring(v and v.text) .. " " .. tostring(v and v.figure))
	local cloth = ns.Verdict(990520, nil, {})
	check(not (cloth and cloth.kind == "vendor"), "cloth without a price here is still unknown: " .. tostring(cloth and cloth.text))
	local lines = T.SellLines(12)
	check(#lines == 1 and lines[1][1] == "9 grey items" and lines[1][2]:find("80c", 1, true) and table.concat(lines[1][4], "|"):find("Demo Scrap 2", 1, true), "the Sell list: one line for all of them: " .. tostring(#lines) .. " " .. tostring(lines[1] and lines[1][1]) .. " " .. tostring(lines[1] and lines[1][2]))
	local o = H.Best()
	check(o and o.kind == "junk" and o.what == "Sell 9 grey items to a merchant" and o.gold == 80, "eighty copper is worth a trip for who has one: " .. tostring(o and o.what))
	mock.player.money = 200000
	ns.Touch()
	o = H.Best()
	check(not o, "and is nothing for who has twenty gold: " .. tostring(o and o.what))
	-- With the app's plan: under its lines.
	lines = T.SellLines(3, { { "1", "", 1 }, { "2", "", 2 }, { "3", "", 3 }, { "4", "", 4 } })
	check(#lines == 3 and lines[3][1] == "9 grey items", "with the app's list, under it: " .. tostring(lines[#lines] and lines[#lines][1]))
	-- At a merchant with them in the bags: that is the step, and its button
	-- sells them. Put off, it goes.
	do
		local S = ns.Session
		local welcome = ns.Welcome.Prices
		ns.Welcome.Prices = function() return true end
		S.at = "merchant"
		ns.Touch()
		local hero = H.Hero()
		check(hero.title == "Sell 9 grey items to a merchant" and hero.button.kind == "none" and has(hero.detail, "80c in all: right-click each one in your bags"), "at a merchant: the grey items first: " .. tostring(hero.title) .. " · " .. tostring(hero.detail))
		-- (Where the game lets an addon sell: one press for all of them.)
		local used, was = {}, C_Container.UseContainerItem
		C_Container.UseContainerItem = function(bag, slot) used[#used + 1] = bag .. ":" .. slot end
		if mock.installMerchantFrame then mock.installMerchantFrame() end
		mock.openMerchant()
		ns.Touch()
		hero = H.Hero()
		check(hero.button.kind == "guide" and hero.button.label == "Sell" and has(hero.detail, "80c in all") and not has(hero.detail, "right-click"), "its button: " .. tostring(hero.button.kind) .. " " .. tostring(hero.button.label) .. " · " .. tostring(hero.detail))
		H.Press(hero)
		check(table.concat(used, " ") == "0:3 0:2 0:1", "the three of them with one press, the cloth left alone: " .. table.concat(used, " "))
		mock.closeMerchant()
		C_Container.UseContainerItem, S.at = was, "merchant"
		ns.Touch()
		hero = H.Hero()
		check(ns.NotNow.Put(hero) and H.Hero().title ~= hero.title, "\"Not now\": on to the next: " .. tostring(H.Hero().title))
		ns.NotNow.Clear()
		S.at = nil
		ns.Touch()
		check(H.Hero().title ~= hero.title, "away from it: as before: " .. tostring(H.Hero().title))
		ns.Welcome.Prices = welcome
	end
	-- The house has a price for one of them: weighed as anything else.
	local was = ns.Guard.Ask
	ns.Guard.Ask = function(id, c) if id == GREY[1] then return 5000, 5000, 10, "scan" end return was(id, c) end
	ns.Touch()
	check(ns.Guard.Outlet(GREY[1]).outlet == "auction" and T.Junk().n == 7, "a grey thing people pay for goes to them")
	ns.Guard.Ask = was
end

-- Prices of four days ago and the auction house at hand: opened first,
-- with a goal or without; out of town the goal's own step.
do
	local now = 1784894400
	local CLOTH = 990505
	local function at(map, name, hours, goal)
		local ns, mock = login({ now = now, player = { level = 23, money = 50000 }, bags = { { itemID = CLOTH, stackCount = 10 } }, before = function(mock)
			mock.itemInfo[CLOTH], mock.cachedItems[CLOTH] = { "Demo Cloth", 1, 5, 0, 20, 100, 7, 5, 0 }, true
			mock.position = { map = map, x = 0.5, y = 0.5, name = name }
			dofile("world_fixture.lua")
		end, save = { settings = { autoScan = true }, scan = { market = "eu/normal/alliance", at = now - hours * 3600, listings = 9, items = { [CLOTH] = { 4000, 60, 90, 4000, { 4000, 60 }, 60 } } },
			history = { ["eu/normal/alliance"] = { day = math.floor(now / 86400), items = {} } } } })
		if goal then ns.Goal.Set(100 * 10000, 30, "usual") end
		for _ = 1, 4 do ns.Home.Hero() ns.Touch() end
		return ns.Home.Hero() or {}, ns, mock
	end
	for _, goal in ipairs({ false, true }) do
		local with = goal and " (with a goal)" or ""
		local hero, ns, mock = at(1453, "Stormwind City", 96, goal)
		check(hero.source == "prices" and hero.title == "Open the auction house" and has(hero.detail, "prices from 4 days ago: I read today's in a few seconds") and hero.button.label == "Take me there",
			"in Stormwind, four days later: the auction house first" .. with .. ": " .. tostring(hero.title) .. " · " .. tostring(hero.detail))
		AuctionHouseFrame.shown = true
		mock.replicate = {}
		mock.fire("AUCTION_HOUSE_SHOW")
		hero = ns.Home.Hero()
		check(has(hero.title, "Reading the prices"), "and there, the reading" .. with .. ": " .. tostring(hero.title))
		AuctionHouseFrame.shown = false
		mock.fire("AUCTION_HOUSE_CLOSED")
		hero = at(1453, "Stormwind City", 20, goal)
		check(hero.source ~= "prices", "twenty hours: the step stays" .. with .. ": " .. tostring(hero.title))
		hero = at(1436, "Westfall", 96, goal)
		check(hero.source ~= "prices", "no auction house in Westfall" .. with .. ": " .. tostring(hero.title))
	end
	-- Closed half-way: the game asks a quarter of an hour before another.
	local hero, ns = at(1453, "Stormwind City", 96, false)
	ns.Scan.Wait = function() return 600 end
	ns.Touch()
	hero = ns.Home.Hero()
	check(hero.source ~= "prices", "no scan possible now: nothing promised: " .. tostring(hero.title))
	AzerothCapitalWorldData = nil
end

-- The bar's title in five languages: two lines at most of the room beside
-- its button, and its height follows.
do
	local ns, mock = login({ now = 1784894400, player = { level = 23 } })
	local U, G, H, S = ns.Hud, ns.Goal, ns.Home, ns.Session
	-- Widths in the game's letters, as an even sans serif: a little more
	-- than theirs.
	local THIN, WIDE = "[iljtfI%.,:;'|!%(%)%[%] /%-]", "[mwMW%%]"
	local function width(text, size)
		local w = 0
		for ch in plain(text):gmatch("[%z\1-\127\194-\244][\128-\191]*") do
			w = w + (#ch > 1 and 0.56 or ch:find(THIN) and 0.28 or ch:find(WIDE) and 0.86 or ch:find("%u") and 0.68 or 0.54)
		end
		return w * size
	end
	-- The lines a text takes in `room`, broken at its spaces.
	local function lines(text, room, size)
		local n, line = 1, ""
		for word in plain(text):gmatch("%S+") do
			local longer = line == "" and word or (line .. " " .. word)
			if line ~= "" and width(longer, size) > room then n, line = n + 1, word else line = longer end
		end
		return n
	end
	local room = U.W - 44 - 14 - U.BUTTON_W
	local acts = {
		{ key = "f", rep = "hourly", name = "Shadowforge Commander (lv 38–40)", where = "Stranglethorn Vale 23.4, 27.5", what = "x" },
		{ key = "n", rep = "hourly", name = "Khadgar's Whisker", where = "The Hinterlands 58.8, 44.5", what = "x" },
	}
	local over, longest, wide = {}, 0, {}
	for _, lang in ipairs({ "it", "en", "de", "fr", "es" }) do
		ns.SetLanguage(lang)
		acts[3] = { key = "sell", rep = "once", what = S.PostWords(12) }
		acts[4] = { key = "farm:any", rep = "hourly", name = ns.T("le creature delle tue missioni", "the creatures of your quests"), where = "", what = "x" }
		local said = {
			G.StepText({ place = "farm", keys = { "f" }, minutes = 30, gold = 5000 }, acts, nil, "bar"),
			G.StepText({ place = "farm", keys = { "n" }, minutes = 120, gold = 5000 }, acts, nil, "bar"),
			G.StepText({ place = "farm", keys = { "f" }, minutes = 10, measure = true }, acts, nil, "bar"),
			G.StepText({ place = "farm", keys = { "farm:any" }, minutes = 10, measure = true }, acts, nil, "bar"),
			G.StepText({ place = "auction", keys = { "sell" }, minutes = 5, gold = 5000 }, acts, nil, "bar"),
			ns.Terminal.JunkWords({ n = 14, poor = true }), ns.T("Apri la casa d'aste", "Open the auction house"), ns.T("Continua con le missioni", "Keep questing"),
			string.format(ns.T("Impara %s e %s: rendono dal primo punto", "Take up %s and %s: they pay from the first point"), ns.ProfessionLabel("skinning"), ns.ProfessionLabel("herbalism")),
			ns.Resale.TaskText({ i = 1, n = 12, name = "Formula: Enchant Boots - Lesser Spirit", m = "Kalldan Felmoon", cat = true, place = { z = "Wailing Caverns" } }, true),
			H.PathTitle(ns.ProfessionLabel("leatherworking"), 185, 300, 520000),
		}
		-- (A never tried spot's range in Today's column for the gold an hour.)
		local range = H.RateWords({ rate = 14100, low = 21900, high = 49400 })
		if width(range, 10) > ns.Terminal.HOME.rateW then wide[#wide + 1] = range end
		for _, t in ipairs(said) do
			longest = math.max(longest, lines(t, room, 12))
			if lines(t, room, 12) > 2 then over[#over + 1] = lang .. ": " .. t end
		end
	end
	check(longest == 2 and #over == 0, "every title of the bar fits two lines: " .. table.concat(over, " | "))
	check(#wide == 0, "and a range the column of the gold an hour: " .. table.concat(wide, " | "))
	-- The bar itself: a second line pushes the rest down; its hover keeps
	-- the whole sentence.
	ns.SetLanguage("en")
	local step = { place = "farm", keys = { "f" }, minutes = 30, gold = 5000 }
	local whole = { source = "goal", title = G.StepText(step, acts, nil, true), short = G.StepText(step, acts, nil, "bar"), tip = { "x" }, gold = 11475, minutes = 30, rate = 22900, button = { kind = "action", label = "Take me there", run = function() end } }
	check(has(whole.title, "Stranglethorn Vale 23.4, 27.5") and has(whole.short, "Stranglethorn Vale") and not has(whole.short, "23.4") and not has(whole.short, "lv 38"), "the bar's words leave coordinates and levels out: " .. whole.short)
	local hero, was = H.Hero, U.On()
	H.Hero = function() return whole end
	U.SetOn(true)
	local f = U.frame
	rawset(f, "SetHeight", function(self, v) self.height = v end)
	f.title.GetNumLines = function(self) return lines(self:GetText(), room, 12) end
	f.sub.GetUnboundedStringWidth = function(self) return width(self:GetText(), 10) end
	S.SessionGold = function() return "+13s 3c" end
	U.Refresh()
	check(f.title:GetText() == whole.short and f.height == U.H + U.LINE, "two lines: the bar grows by one: " .. tostring(f.height))
	check(not has(f.sub:GetText(), "this session") and has(f.sub:GetText(), "2g 29s/h"), "the figures stay whole, without the session's gold: " .. tostring(f.sub:GetText()))
	whole = { source = "young", title = "Keep questing", button = { kind = "none" } }
	U.Refresh()
	check(f.height == U.H and has(plain(f.sub:GetText()), "this session +13s 3c"), "one line: its own height again, and the session's gold has room: " .. tostring(f.height) .. " " .. tostring(f.sub:GetText()))
	H.Hero = hero
	U.SetOn(was)
end

-- Small words that made no sense to somebody who has never seen them.
do
	local ORE, CLAM = 2770, 990777
	local now = 1784894400
	local asked = {}
	local ns, mock = login({ now = now, player = { level = 23, money = 50000 }, profs = { { "Mining", 40, 75 } }, bags = { { itemID = ORE, stackCount = 12 } }, before = function(mock)
		mock.itemInfo = mock.itemInfo or {}
		mock.itemInfo[ORE] = { "Copper Ore", 1, 10, 0, 1, 5, 7, 7, 20 }
		dofile("world_fixture.lua")
		AzerothCapitalWorldData.W["i" .. CLAM] = { "", 1429, 1, 1, 0, 0, 2, 0, 0, 2, 0, 0, 0, 0, 0 }
		AzerothCapitalWorldData.S[ORE] = { "i" .. CLAM, 1, 2, 1, 0 }
		C_Item.RequestLoadItemDataByID = function(id) asked[id] = true end
	end })
	local W, N = ns.World, ns.Native
	-- An item whose name the client has not loaded: never its bare number.
	local line = plain(table.concat(W.ItemLines(ORE) or {}, "\n"))
	check(has(line, "Inside: an item you open") and not has(line, "#" .. CLAM) and asked[CLAM], "no number for a name not here yet, and it is asked for: " .. line)
	-- Mining never opened: its ore is what a miner sells.
	check(N.UnreadProfessions().mining ~= nil and N.UnreadFor(ORE) == nil, "Mining's window never opened: the ore is still to sell")
	-- A spot's figure in the goal, under what the meter showed there: why.
	local G = ns.Goal
	local function said(a) a.basis, a.evidence = "measured_here", 1 return G.SourceText(a) end
	check(said({}) == "your pace here (1 session)", "nothing more to say when they agree")
	check(said({ made = 90000, rarer = true }) == "your pace here (1 session) · you made 9g/h, but loot there is less on average", "a lucky session: " .. said({ made = 90000, rarer = true }))
	check(said({ made = 90000 }) == "your pace here (1 session) · you made 9g/h, but the auction house buys less a day", "more than the house takes")
	AzerothCapitalWorldData = nil
end

io.write(string.format("test_newplayer: %d checks, %d failures\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
