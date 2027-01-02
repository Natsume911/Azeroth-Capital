-- Tests of the addon inside the game's own windows (Native*.lua, the
-- tooltip's verdict, the login line, the migration of the old default),
-- against the simulated client with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_native.lua
--
-- The game's frames are modelled on the client's UI source
-- (wow_mock.lua, M.installBlizzardFrames). The mock fails any restricted
-- call (buy, post, cancel) made outside a click: here nothing of the addon
-- may make one at all, the game's buttons do.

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
local function joined(t) return table.concat(t or {}, "\n") end

local ns = mock.loadAddon("../AzerothCapital")
-- (A row the game cannot set up, on purpose, below.)
mock.expectErrors(": font")
mock.fire("ADDON_LOADED", "AzerothCapital")
local N, A, K, S, Q, G = ns.Native, ns.NativeAuction, ns.NativeCraft, ns.Session, ns.Queue, ns.Guard

-- ---------------------------------------- the addon's own panels, retired
-- The Auction, Profession and Next step panels were retired in 0.15.0:
-- one path remains, the game's own windows.
check(AzerothCapitalDB.settings.native == nil and AzerothCapitalDB.settings.panels == nil and ns.panelsRetired == nil, "a new player: no panel setting, nothing to be told")
check(ns.PanelsOn == nil and ns.AuctionUI == nil, "and no panel to turn on")
-- What the login has to say goes in the news feed; the chat gets one
-- short line that there is news.
local function news(kind)
	for _, e in ipairs(ns.News.Items()) do if e.kind == kind then return e end end
end
mock.printed = {}
mock.fire("PLAYER_LOGIN")
check(#mock.printed == 1 and has(mock.printed[1], "Azeroth Capital|r: 1 novità — clic sul pulsante della minimappa"), "the first time, one short chat line: " .. joined(mock.printed))
check(news("plan") and news("plan").text == "Prima volta? Apri la casa d'aste: leggo tutti i prezzi in pochi secondi. Poi il tooltip di ogni oggetto ti dice cosa farne.",
	"and the news says what to do without prices: " .. tostring(news("plan") and news("plan").text))
check(AzerothCapitalTerminal and AzerothCapitalTerminal:IsShown() and ns.Terminal.tab == "today" and ns.db.guide.at ~= nil, "a new player: Today opens once, with the first steps")
AzerothCapitalTerminal:Hide()
mock.fire("PLAYER_LOGIN")
check(not AzerothCapitalTerminal:IsShown(), "and no window of the addon's own at the logins after")

-- A save with the panels on (0.13.0 to 0.14.3): their switches and places
-- go at load, what only they set on each character too, and the login
-- says once, in one chat line, where everything is now.
local function retiredLines()
	local out = {}
	for _, l in ipairs(mock.printed) do if has(l, "ritirati") then out[#out + 1] = l end end
	return out
end
AzerothCapitalDB = { schema = 2, schematics = {}, points = {},
	characters = { ["Player-1-OTHER"] = { name = "Other", levelAuto = false, resetLots = { [765] = 20000 }, levelBuy = { prof = "alchemy", items = {} } } },
	settings = { tooltip = true, autoScan = false, minimap = false, native = 1, panels = true, craftPanel = true, auctionPanel = true, hud = true,
		hudPos = { "TOPRIGHT", "TOPRIGHT", -24, -250 }, windows = { auction = { "TOPLEFT", "TOPLEFT", 10, -10 }, craft = { "TOPLEFT", "TOPLEFT", 400, -10 }, mail = { "LEFT", "LEFT", 20, 60 } } } }
ns.InitDB()
local s = ns.db.settings
check(s.panels == nil and s.native == nil and s.craftPanel == nil and s.auctionPanel == nil and s.hud == nil and s.hudPos == nil, "the panels' switches are gone")
check(s.windows.auction == nil and s.windows.craft == nil and s.windows.mail ~= nil, "and their places; the mail panel's stays")
check(s.tooltip == true and s.autoScan == false and s.minimap == false, "every other setting as it was")
local other = ns.db.characters["Player-1-OTHER"]
check(other.levelAuto == nil and other.resetLots == nil and other.levelBuy ~= nil, "on each character, what only the panels set goes; the path's list stays")
check(ns.panelsRetired == true, "the player had them on: to be told")
mock.printed = {}
mock.fire("PLAYER_LOGIN")
local told = retiredLines()
check(#told == 1 and has(told[1], "Azeroth Capital|r: i pannelli Asta, Professione e Prossimo passo sono stati ritirati") and has(told[1], "finestre del gioco")
	and has(told[1], "in cima a Oggi"), "the first login after: one plain chat line on where everything is: " .. joined(mock.printed))
check(ns.panelsRetired == nil and news("info") == nil, "said in chat, not in the news")
check(not (AzerothCapitalAuctionPanel or AzerothCapitalCraftPanel or AzerothCapitalNextStep), "and no panel of before is made")
ns.InitDB()
mock.printed = {}
mock.fire("PLAYER_LOGIN")
check(#retiredLines() == 0 and ns.panelsRetired == nil, "said once only: the save no longer has them")
-- In English.
AzerothCapitalDB.settings.panels = true
ns.InitDB()
ns.SetLanguage("en")
mock.printed = {}
mock.fire("PLAYER_LOGIN")
local said = ""
for _, l in ipairs(mock.printed) do if has(l, "are retired") then said = l end end
check(has(said, "the Auction, Profession and Next step panels are retired") and has(said, "game's own windows"), "in English: " .. said)
ns.SetLanguage(nil)
-- A save from before they were off by default (no `native`, 0.12 and
-- older): they were open for that player, told too.
AzerothCapitalDB = { schema = 2, characters = {}, schematics = {}, points = {}, settings = { tooltip = true, craftPanel = true, auctionPanel = true, hud = true } }
ns.InitDB()
check(ns.panelsRetired == true and ns.db.settings.craftPanel == nil and ns.db.settings.auctionPanel == nil and ns.db.settings.hud == nil, "a save from before 0.13.0: told too")
-- One who had them off (the default): nothing to say, the leftovers go.
AzerothCapitalDB = { schema = 2, characters = {}, schematics = {}, points = {}, settings = { tooltip = true, native = 1, craftPanel = true } }
ns.panelsRetired = nil
ns.InitDB()
check(ns.panelsRetired == nil and ns.db.settings.native == nil and ns.db.settings.craftPanel == nil, "panels off (the default): nothing said, the leftovers dropped")
mock.printed = {}
mock.fire("PLAYER_LOGIN")
check(#retiredLines() == 0, "and the login says nothing of them")

-- Nothing of the retired panels is left in the code: no file of the .toc
-- names their windows, their module or their switches (Core.lua's
-- ns.RetirePanels, which drops the old switches at load, apart).
do
	local REMOVED = { "AuctionUI", "AzerothCapitalAuctionPanel", "AzerothCapitalCraftPanel", "AzerothCapitalNextStep", "AzerothCapitalGuideOpen",
		"PanelsOn", "panelsMoved", "BuyWithAuctionator", "MovedLine", "ChooseKey", "ToggleShopping", "L.SetAuto", "Leveling.SetAuto", "CancelCost" }
	local SETTINGS = { "craftPanel", "auctionPanel", "hudPos", "settings.panels", "settings.native", "settings.hud" }
	local function read(path)
		local f = io.open(path, "rb")
		if not f then return nil end
		local s = f:read("*a")
		f:close()
		return s
	end
	local toc = read("../AzerothCapital/AzerothCapital.toc") or ""
	local files, found = {}, {}
	for line in toc:gmatch("[^\r\n]+") do
		if line:match("%.lua$") and not line:match("^#") then files[#files + 1] = line:gsub("\\", "/") end
	end
	check(#files > 50 and not toc:find("AuctionUI.lua", 1, true) and read("../AzerothCapital/AuctionUI.lua") == nil, "the .toc lists no retired file, and AuctionUI.lua is gone: " .. #files .. " files")
	for _, name in ipairs(files) do
		local src = read("../AzerothCapital/" .. name)
		check(src ~= nil, name .. " is there")
		if src and not name:match("^Locales/") then
			-- (The client's own function, that Cancel.lua asks.)
			src = src:gsub("C_AuctionHouse%.GetCancelCost", "")
			for _, word in ipairs(REMOVED) do
				if src:find(word, 1, true) then found[#found + 1] = name .. ": " .. word end
			end
			-- The old switches: only where the load drops them.
			local body = src
			if name == "Core.lua" then
				local a = src:find("-- The addon's own Auction, Profession and Next step panels are retired", 1, true)
				local b = a and src:find("\nend\n", a, true)
				if a and b then body = src:sub(1, a - 1) .. src:sub(b) end
			end
			for _, word in ipairs(SETTINGS) do
				if body:find(word, 1, true) then found[#found + 1] = name .. ": " .. word end
			end
		end
	end
	check(#found == 0, "no retired name in the addon's code: " .. table.concat(found, ", "))
	local bindings = read("../AzerothCapital/Bindings.xml") or ""
	check(bindings:find("AzerothCapital_Next()", 1, true) ~= nil and not bindings:find("Panel", 1, true), "the Next step key's binding stays, calling the step on the game's windows")
end

-- ------------------------------------- hooks off where the frames are not
AzerothCapitalDB.errors = nil
local savedAH, savedProf = AuctionHouseFrame, ProfessionsFrame
AuctionHouseFrame = nil
A.Attach()
check(N.by["auction:chips"].state == "waiting" and has(N.by["auction:chips"].why, "non è ancora caricata"), "before the game loads its auction window, the hooks wait")
-- A client whose window lacks the fields: that part stays off, says why, no error.
AuctionHouseFrame = savedAH
mock.fire("AUCTION_HOUSE_SHOW")
check(N.by["auction:chips"].state == "off" and has(N.by["auction:chips"].why, "AuctionHouseFrame.SearchBar"), "a window without the search bar: the chips are off, and why")
check(N.by["auction:buy"].state == "off" and N.by["auction:sell"].state == "off" and N.by["auction:undercut"].state == "off", "and so are the other auction hooks")
check(N.by["auction:bags"].state == "off" and has(N.by["auction:bags"].why, "ContainerFrameContainer.ContainerFrames"), "bags without the game's own windows: off")
mock.fire("TRADE_SKILL_SHOW")
check(N.by["craft:list"].state == "off" and has(N.by["craft:list"].why, "ProfessionsFrame.CraftingPage"), "a profession window without its crafting page: off")
check(N.by["tooltip"].state == "attached", "the tooltip hook works all the same")
check(#(AzerothCapitalDB.errors or {}) == 0, "no error recorded by any of it")
ns.Selftest(true)
local listed = {}
for _, r in ipairs(AzerothCapitalDB.selftest.r) do listed[r.n] = r end
local chipsResult = listed["Nel gioco: Asta: lista della spesa sopra la ricerca"]
check(chipsResult and chipsResult.ok == false and has(chipsResult.x, "spento: manca AuctionHouseFrame.SearchBar"), "/ac selftest lists the integration as off, with the reason")
check(listed["Nel gioco: Tooltip: cosa fare con l'oggetto"] and listed["Nel gioco: Tooltip: cosa fare con l'oggetto"].x == "agganciato", "and the tooltip as attached")
check(AzerothCapitalDB.selftest.total == #AzerothCapitalDB.selftest.r, "every result counted")
mock.fire("AUCTION_HOUSE_CLOSED")

-- ---------------------------------------------------------- the day's data
local counts = { [2447] = 40, [765] = 7, [3371] = 65 }
C_Item.GetItemCount = function(id) return counts[id] or 0 end
AzerothCapitalDB.settings.autoScan = false
AzerothCapitalDB.settings.basket = false -- the strip, without the list beside the window (test_basket.lua)
ns.Planner.For = function() return nil end
AzerothCapitalAppData = {
	version = 3, generated = mock.now - 3600, market = "eu/normal/alliance", attribution = "Data by Umbral Market",
	prices = { [2447] = { 95, 100, 2500 }, [765] = { 50, 60, 3000 }, [118] = { 900, 950, 400 }, [3371] = { 20, 20, 900 }, [12360] = { 1500, 1600, 20 },
		[2449] = { 300, 320, 50 }, [4368] = { 4000, 4500, 3 } },
	sell = { [765] = { d = 8, p = 9, t = 3, q = 7, s = "within_day" } },
	shopping = { { i = 2447, n = 30, cost = 3000, max = 110, vendor = false, name = "Peacebloom" } },
	deals = {}, carry = {},
	posts = { { i = 765, n = 7, min = 40, normal = 60, max = 90, name = "Silverleaf" } },
	crafts = { { spell = 2330, n = 5, profit = 6000, sells = { d = 1.7, q = 319, v = 198 }, name = "Minor Healing Potion" } },
	plan = { profit = 380000, cash = 3300 },
	terminal = { stock = { { i = 4368, n = 1, action = "keep", value = 4500, name = "Flying Tiger Goggles", text = "il prezzo sale dopo il reset" } } },
	routes = {}, notices = {},
}
-- The recipes and their reagents, read when a profession window opens.
mock.fire("TRADE_SKILL_SHOW")
mock.fire("TRADE_SKILL_CLOSE")
check(ns.db.schematics[2330] and ns.db.schematics[2330].out == 118, "the recipe's schematic is recorded")

-- --------------------------------------------------------------- tooltip
local function tooltip(id, link)
	local t = mock.newTooltip(link)
	mock.tooltipHooks[1](t, { id = id })
	return t
end
local tip = tooltip(2447)
check(tip.lines[1] == "Compra fino a 30, max 1s 10c", "buy: the first line says how many and up to what: " .. joined(tip.lines))
check(#tip.lines == 2 and tip.lines[2] == "|cff666666Maiusc: dettagli|r",
	"then the hint (the price, the sales a day and where the prices come from wait for Shift: they are an hour old): " .. joined(tip.lines))
tip = tooltip(118)
check(tip.lines[1] == "Crea 5 | +60s" and tip.colors[1].left[2] == 0.86 and tip.colors[1].right[2] == 0.86, "craft: the plan's crafts left and what they earn, green: " .. joined(tip.lines))
check(tip.lines[2] == "Si vende in ~2 giorni: 319 in vendita, 198 al giorno" and #tip.lines == 3, "then, one short line, how long the batch takes to sell behind the units on sale: " .. joined(tip.lines))
do
	-- The days, the units ahead and the sales a day, in both languages; the
	-- crafts already made leave only theirs after the queue.
	local S = N.SellsText
	local text, slow = S({ d = 1.7, q = 319, v = 198 })
	check(text == "si vende in ~2 giorni: 319 in vendita, 198 al giorno" and slow == true, "over a day: about how many: " .. tostring(text))
	check(S({ d = 0.4, q = 35, v = 108 }) == "si vende in giornata: 35 in vendita, 108 al giorno" and select(2, S({ d = 0.4, q = 35, v = 108 })) == false, "within the day")
	check(S({ d = 1.2, q = 200, v = 180 }) == "si vende in poco più di un giorno: 200 in vendita, 180 al giorno", "a little over a day")
	check(S({ d = 0.01, q = 0, v = 4.5 }) == "si vende entro un'ora: 0 in vendita, 4.5 al giorno", "within the hour, a slow seller's sales with a decimal")
	-- 5 crafts make 20 units behind 100 (1.2 days at 100 a day); 2 left: 108.
	check(S({ d = 1.2, q = 100, v = 100 }, 2, 5) == "si vende in poco più di un giorno: 100 in vendita, 100 al giorno" and select(2, S({ d = 1.2, q = 100, v = 100 }, 1, 5)) == true, "the crafts left")
	check(select(2, S({ d = 2, q = 100, v = 100 }, 0, 5)) == false, "none left: only the queue")
	check(S(nil) == nil and S({ d = 1, q = 3 }) == nil and S({ d = 1, q = 3, v = 0 }) == nil, "no figures: nothing to say")
	local was = ns.Language()
	ns.SetLanguage("en")
	check(S({ d = 1.7, q = 319, v = 198 }) == "sells in ~2 days: 319 on sale, 198 a day" and S({ d = 0.5, q = 35, v = 108 }) == "sells within the day: 35 on sale, 108 a day", "in English too")
	ns.SetLanguage(was)
end
tip = tooltip(765)
check(tip.lines[1] == "Vendine 7 a 60c | 3s 93c" and tip.lines[2] == "Si vende in giornata · non sotto 40c" and tip.colors[1].right[1] == 0.85, "sell: the units and the price, what they net in gold, how fast it sells and the least to take: " .. joined(tip.lines))
tip = tooltip(4368)
check(tip.lines[1] == "Tienilo | 40s" and tip.lines[2] == "Il prezzo sale dopo il reset", "keep: the app's word on the stock, its price beside it: " .. joined(tip.lines))
do
	-- The app's word to craft with a material held: «Usalo: crea …», not
	-- «Crealo: Crea …» (it is used, not made).
	local stock = AzerothCapitalAppData.terminal.stock
	AzerothCapitalAppData.terminal.stock = { { i = 4368, n = 15, action = "craft", value = 9000, name = "Flying Tiger Goggles", text = "Crea 5× Draught con Liraen: +90s rispetto a vendere." } }
	tip = tooltip(4368)
	check(tip.lines[1] == "Usalo per creare | 40s" and tip.lines[2] == "Crea 5× Draught con Liraen: +90s rispetto a vendere.", "craft with it: use it, then what it makes: " .. joined(tip.lines))
	AzerothCapitalAppData.terminal.stock = stock
end
tip = tooltip(12360)
check(tip.lines[1] == "Vendilo al mercante | 20s", "a merchant pays more than the auction nets: " .. joined(tip.lines))
tip = tooltip(2449)
check(not has(joined(tip.lines), "Azeroth Capital") and #tip.lines == 3 and tip.lines[1] == "Prezzo | 300c" and tip.lines[2] == "Se ne vendono circa 5 al giorno" and tip.lines[3] == "|cff666666Maiusc: dettagli|r", "nothing to do with it: no title line, the price, the sales, the hint: " .. joined(tip.lines))
check(not has(joined(tooltip(4368).lines), "Prezzo"), "beside a verdict the price waits for Shift")
IsShiftKeyDown = function() return true end
check(has(joined(tooltip(4368).lines), "Prezzo"), "with Shift it is there")
IsShiftKeyDown = function() return false end
do
	-- Sales a day as a player reads them: rounded, the thousands grouped
	-- as the language writes them, where they come from.
	check(ns.Count(3146.7) == "3.150" and ns.Count(12.4) == "12" and ns.Count(247) == "250" and ns.Count(12345) == "12.350", "rounded: " .. ns.Count(3146.7))
	local sales = AzerothCapitalAppData.sales
	AzerothCapitalAppData.sales = { from = "house", hours = 62 }
	check(ns.SalesLine(2447, 3146.7) == "Se ne vendono circa 3.150 al giorno (misurate qui)", "measured here: " .. tostring(ns.SalesLine(2447, 3146.7)))
	check(ns.SalesLine(2447, 0.2) == "Se ne vende meno di uno al giorno (misurate qui)" and ns.SalesLine(2447, 1.2) == "Se ne vende circa uno al giorno (misurate qui)", "under one, about one")
	AzerothCapitalAppData.sales = { from = "regional" }
	check(ns.SalesLine(2447, 40) == "Se ne vendono circa 40 al giorno (stima regionale)", "a regional estimate")
	local was = ns.Language()
	ns.SetLanguage("en")
	check(ns.Count(3146.7) == "3,150" and ns.SalesLine(2447, 3146.7) == "About 3,150 sell a day (regional estimate)", "in English: " .. tostring(ns.SalesLine(2447, 3146.7)))
	ns.SetLanguage(was)
	-- Observed first: what the app measured at the house, what it inferred
	-- there from its scans.
	AzerothCapitalAppData.sales = { from = "observed", hours = 168 }
	check(ns.SalesNote(2447) == "misurate qui", "observed: " .. tostring(ns.SalesNote(2447)))
	AzerothCapitalAppData.sales = { from = "inferred", hours = 40 }
	check(ns.SalesNote(2447) == "dedotte qui da due scansioni", "inferred: " .. tostring(ns.SalesNote(2447)))
	-- This account sold 70 here this week, more than the app's figure: the
	-- figure is raised to 10 a day and says so; an old sale and a sale of
	-- the other faction's character do not count.
	local c = ns.Char()
	local invoices, faction, region, ruleset = c.invoices, c.faction, c.region, c.ruleset
	local market = ns.Scan.Market()
	local r, rs, f = market:match("^(%a+)/([%a%-]+)/(%a+)$")
	c.region, c.ruleset, c.faction = r, rs, f:sub(1, 1):upper() .. f:sub(2)
	c.invoices = {
		{ kind = "sale", itemId = 2449, n = 40, amount = 4000, at = ns.Now() - 86400 },
		{ kind = "sale", itemId = 2449, n = 30, amount = 3000, at = ns.Now() - 3 * 86400 },
		{ kind = "sale", itemId = 2449, n = 500, amount = 9000, at = ns.Now() - 9 * 86400 },
		{ kind = "purchase", itemId = 2449, n = 500, amount = 9000, at = ns.Now() - 86400 },
	}
	ns.OwnSalesChanged()
	check(ns.OwnSales(2449, market) == 70, "the week's sales here: " .. tostring(ns.OwnSales(2449, market)))
	local _, _, sold = ns.GetPrice(2449)
	check(sold and math.abs(sold - 10) < 1e-9, "raised to the account's own week: " .. tostring(sold))
	local source, units = ns.SalesSource(2449)
	check(source == "own" and units == 70, "own: " .. tostring(source))
	check(ns.SalesLine(2449, sold) == "Se ne vendono circa 10 al giorno (almeno le tue vendite qui: 70 in 7 giorni)", "said: " .. tostring(ns.SalesLine(2449, sold)))
	check(ns.OwnSales(2449, "eu/normal/neutral") == 0, "the neutral house: not said by an invoice")
	-- A character saved before its region was kept: the region the save's
	-- client plays in, as the app reads it; with none known, not counted
	-- at a house it may not be at.
	local client = AzerothCapitalDB.client.region
	AzerothCapitalDB.characters["Player-0000-0OLD0001"] = { guid = "Player-0000-0OLD0001", name = "Liraen (demo 2)", faction = "Alliance", ruleset = "normal",
		invoices = { { kind = "sale", itemId = 2449, n = 14, amount = 1400, at = ns.Now() - 86400 } } }
	AzerothCapitalDB.client.region = "us"
	ns.OwnSalesChanged()
	check(ns.OwnSales(2449, "us/normal/alliance") == 14 and ns.OwnSales(2449, "eu/normal/alliance") == (r == "eu" and f == "alliance" and 70 or 0),
		"no region of its own: the client's: " .. tostring(ns.OwnSales(2449, "us/normal/alliance")) .. " " .. tostring(ns.OwnSales(2449, "eu/normal/alliance")))
	AzerothCapitalDB.client.region = nil
	ns.OwnSalesChanged()
	check(ns.OwnSales(2449, "us/normal/alliance") == 0 and ns.OwnSales(2449, "eu/normal/alliance") == (r == "eu" and f == "alliance" and 70 or 0),
		"no region known at all: counted nowhere: " .. tostring(ns.OwnSales(2449, "eu/normal/alliance")))
	AzerothCapitalDB.characters["Player-0000-0OLD0001"], AzerothCapitalDB.client.region = nil, client
	c.invoices, c.faction, c.region, c.ruleset = invoices, faction, region, ruleset
	ns.OwnSalesChanged()
	AzerothCapitalAppData.sales = sales
end
-- A reagent the plan needs, with nothing else to say about it.
AzerothCapitalAppData.prices[3371] = { 20, 20, 900 }
check(N.Verdict(3371) and N.Verdict(3371).text == "Tienilo" and N.Verdict(3371).context == "Serve per Minor Healing Potion", "keep: a reagent the plan still needs: " .. tostring(N.Verdict(3371) and N.Verdict(3371).text))
check(N.Verdict(nil) == nil and N.Verdict(99999999) == nil, "no item, or an unknown one: nothing to say")

-- ------------------------------------------------------------ the login
do
	local line = S.LoginLine()
	check(line == "oggi compra 1 materiale, crea 5 Minor Healing Potion, vendi 1 oggetto. Guadagno previsto circa 38 g. Clic sul pulsante della minimappa: il prossimo passo.", "the day's plan in one sentence, the number labelled and where the next step is: " .. tostring(line))
	mock.printed = {}
	mock.fire("PLAYER_LOGIN")
	check(#mock.printed == 1 and has(mock.printed[1], "Azeroth Capital|r: ") and has(mock.printed[1], "novità — clic sul pulsante della minimappa"), "at login one short chat line: " .. joined(mock.printed))
	check(news("plan") and news("plan").text == "Oggi compra 1 materiale, crea 5 Minor Healing Potion, vendi 1 oggetto. Guadagno previsto circa 38 g.",
		"the day's plan in the news, without the hint (it is already there): " .. tostring(news("plan") and news("plan").text))
	AzerothCapitalAppData.notices = { { kind = "undercut", i = 118, text = "Minor Healing Potion: superata" } }
	line = S.LoginLine()
	check(has(line, "il prossimo passo. 1 tua asta ha qualcuno sotto di te, secondo l'app: guardale nella scheda Aste"), "undercuts close the same line: " .. tostring(line))
	-- Undercut but not worth chasing: counted, so the number matches the
	-- auction house, and not to be repeated as a task.
	AzerothCapitalAppData.notices[2] = { kind = "undercut_hold", i = 765, text = "Sotto di te, ma lasciala: Silverleaf — Liraen a 19c: vale 1s 90c in tutto" }
	AzerothCapitalAppData.notices[3] = { kind = "undercut_hold", i = 2447, text = "Sotto di te, ma lasciala: Peacebloom — Liraen a 15c: vale 2s 10c in tutto" }
	line = S.LoginLine()
	check(has(line, "Aste della casa d'aste. Altre 2 tue aste hanno qualcuno sotto, ma non conviene inseguirlo (/ac notices)."), "the rest counted, with where the reasons are: " .. tostring(line))
	local undercutTasks = 0
	for _, t in ipairs(S.Tasks()) do if t.key == "undercut" then undercutTasks = undercutTasks + (t.count or 0) end end
	check(undercutTasks <= 1, "only the one worth reposting is a task: " .. undercutTasks)
	table.remove(AzerothCapitalAppData.notices, 1)
	line = S.LoginLine()
	check(has(line, "2 tue aste hanno qualcuno sotto, ma non conviene inseguirlo, secondo l'app (/ac notices)."), "alone, said with its source: " .. tostring(line))
	mock.printed = {}
	ns.ShowNotices()
	check(has(joined(mock.printed), "|cffb3a998•|r Sotto di te, ma lasciala: Silverleaf"), "in /ac notices, in grey with the reason: " .. joined(mock.printed))
	AzerothCapitalAppData.notices = {}
	local saved = { AzerothCapitalAppData.shopping, AzerothCapitalAppData.posts, AzerothCapitalAppData.crafts, AzerothCapitalAppData.plan }
	AzerothCapitalAppData.shopping, AzerothCapitalAppData.posts, AzerothCapitalAppData.crafts, AzerothCapitalAppData.plan = {}, {}, {}, nil
	-- Nothing left of the plan: what the bags allow and pays now; then none.
	check(has(S.LoginLine(), "Minor Healing Potion"), "the plan done: a recipe that pays with what the bags hold: " .. tostring(S.LoginLine()))
	local recipes = ns.Terminal.Recipes
	ns.Terminal.Recipes = function() return {} end
	ns.Touch()
	check(S.LoginLine() == nil, "nothing to do: no line at all")
	ns.Terminal.Recipes = recipes
	ns.Touch()
	AzerothCapitalAppData.shopping, AzerothCapitalAppData.posts, AzerothCapitalAppData.crafts, AzerothCapitalAppData.plan = saved[1], saved[2], saved[3], saved[4]
	-- The minimap button's tooltip: the next step (one, the guide's), the
	-- day's number, then the latest news, the day's plan among them.
	local tt = mock.newTooltip()
	ns.MinimapButton.Tooltip(tt)
	local text = joined(tt.lines)
	check(has(text, "Prossimo: Compra 1 materiale alla casa d'aste") and has(text, "Guadagno previsto circa 38 g")
		and has(text, "Oggi compra 1 materiale, crea 5 Minor Healing Potion, vendi 1 oggetto."), "the minimap tooltip: the next step and the news: " .. text)
	check(has(text, "Clic: Oggi (prossimo passo, novità, opportunità) · Clic destro: apri o chiudi la finestra"), "and what its clicks do: " .. text)
end

-- ------------------------------------------------------- the game's frames
local ah, prof = mock.installBlizzardFrames()
AzerothCapitalDB.errors = nil

-- ------------------------------------------------- the profession window
do
	local C = ns.CraftQueue
	C.PathStep = function(name, skill)
		return { spell = 3170, name = "Elixir of Lion's Strength", crafts = 3, n = 3, ready = 4, known = true, row = { to = 125 } }
	end
	C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alchemy", skillLevel = 110, maxSkillLevel = 150 } end
	prof:Show()
	mock.fire("TRADE_SKILL_SHOW")
	check(N.by["craft:list"].state == "attached" and N.by["craft:quantity"].state == "attached" and N.by["craft:details"].state == "attached", "the profession hooks attach to the game's crafting page")
	local page = prof.CraftingPage
	local box, form = page.CreateMultipleInputBox, page.SchematicForm
	-- The game's list shows its rows: each gets its label.
	page.RecipeList.ScrollBox:SetRows({ mock.recipeNode(2330), mock.recipeNode(3170), mock.recipeNode(2332) })
	local rows = page.RecipeList.ScrollBox.rows
	local plan = K.Added(rows[1].frame).label
	local potion = ns.CraftQueue.Value(2330)
	check(plan and plan:IsShown() and has(plan:GetText(), "crea 5") and has(plan:GetText(), "|cff66db80" .. ns.Signed(potion.profit) .. "|r") and potion.profit > 0, "a planned recipe: the gold mark and its profit in green: " .. tostring(plan and plan:GetText()))
	ns.SetLanguage("en")
	check(has(K.Label(2330), "craft 5"), "the plan's mark in English, the tooltip's verb: " .. tostring(K.Label(2330)))
	ns.SetLanguage("it")
	local path = K.Added(rows[2].frame).label
	check(path and has(path:GetText(), "per salire") and not has(path:GetText(), "+"), "the path's next recipe: «per salire» (no price known, no profit): " .. tostring(path and path:GetText()))
	check(K.Added(rows[3].frame).label == nil, "a recipe with nothing known: no label")
	-- A row without data (the game's table builder fills it later) loses
	-- its label, so does one whose data the game refuses; an error while the
	-- game sets a row up is caught and never reaches the game's list.
	AzerothCapitalDB.errors = nil
	rows[1].data = nil
	K.PaintList()
	check(not K.Added(rows[1].frame).label:IsShown() and K.Added(rows[2].frame).label:IsShown(), "a row without data loses its label, the others keep theirs")
	rows[1].frame.GetElementData = function() error("no data") end
	K.PaintList()
	check(not K.Added(rows[1].frame).label:IsShown() and #(AzerothCapitalDB.errors or {}) == 0, "a row whose data the game refuses: no label, no error")
	rows[1].frame.GetElementData = nil
	local bad = mock.widget()
	bad.CreateFontString = function() error("font") end
	local listBox = page.RecipeList.ScrollBox
	local raised = not pcall(listBox.TriggerEvent, listBox, ScrollBoxListMixin.Event.OnInitializedFrame, bad, mock.recipeNode(2330))
	check(not raised and #(AzerothCapitalDB.errors or {}) == 1, "an error setting a row up is recorded, never raised inside the game's list")
	AzerothCapitalDB.errors = nil
	listBox:SetRows({ mock.recipeNode(2330), mock.recipeNode(3170), mock.recipeNode(2332) })
	check(K.Added(rows[1].frame).label:IsShown() and has(K.Added(rows[1].frame).label:GetText(), "crea 5"), "its data back: the label again")
	-- A recipe that loses money: grey.
	AzerothCapitalAppData.prices[118] = { 100, 100, 400 }
	K.Forget()
	K.PaintList()
	check(has(K.Added(rows[1].frame).label:GetText(), "|cffff5c54-"), "a recipe that does not pay: its loss in red: " .. K.Added(rows[1].frame).label:GetText())
	AzerothCapitalAppData.prices[118] = { 900, 950, 400 }
	K.Forget()
	K.PaintList()
	-- Picking the planned recipe writes the plan's count in the game's box,
	-- as many as the bags allow.
	mock.craftable[2330], mock.craftable[3170] = 3, 4
	page:SelectRecipe({ recipeID = 2330 })
	check(box.value == 3, "the plan's 5, capped to the 3 the bags allow, in the game's own box: " .. tostring(box.value))
	local pane = K.Added(form).line and K.Added(form).line:GetText()
	check(pane == "Crea 5 · rende circa 60s\n" .. string.format("Costo %s · ricavo %s · %s a creazione", ns.Coins(potion.cost), ns.Coins(potion.revenue), ns.Signed(potion.profit)),
		"the recipe's pane says the plan, then one craft's three facts: " .. tostring(pane))
	mock.craftable[2330] = 10
	page:ValidateControls()
	check(box.value == 5, "the game resets its count when it checks again; the plan's count goes back in: " .. tostring(box.value))
	box.value = 2
	K.Sync()
	check(box.value == 2, "a number the player typed stays")
	box.value = 5
	mock.recasts = 2
	page:ValidateControls()
	check(box.value == 3, "while a batch is under way the game's count stands")
	mock.recasts = 0
	-- The path's next recipe: its stretch.
	page:SelectRecipe({ recipeID = 3170 })
	check(box.value == 3 and has(K.Added(form).line:GetText(), "\nProssimo: 3 × Elixir of Lion's Strength, fino a 125"), "the path's recipe: its next step, «Prossimo: 3 × Elixir of Lion's Strength, fino a 125»: " .. tostring(box.value) .. " " .. tostring(K.Added(form).line:GetText()))
	mock.craftable[2332] = 2
	page:SelectRecipe({ recipeID = 2332 })
	check(box.value == 1 and not K.Added(form).line:IsShown(), "any other recipe: the game's count, no line")
	-- The key picks the next planned recipe in the game's list.
	AzerothCapital_Next()
	check(form.recipe and form.recipe.recipeID == 2330 and box.value == 5, "the Next step key picks the planned recipe, count written")
	-- Through the game's own request, never the page's function (what it
	-- writes would count as the addon's: Clean.lua); the count as a typed
	-- number, for the same reason.
	local direct, typed, set = 0, 0, page.SelectRecipe
	local number = box.SetNumber
	C_TradeSkillUI.OpenRecipe = (function(ask)
		return function(id)
			page.SelectRecipe = set
			ask(id)
			page.SelectRecipe = function(...) direct = direct + 1 return set(...) end
		end
	end)(C_TradeSkillUI.OpenRecipe)
	page.SelectRecipe = function(...) direct = direct + 1 return set(...) end
	box.SetNumber = function(self, n) typed = typed + 1 return number(self, n) end
	check(K.Pick(3170) and form.recipe.recipeID == 3170 and mock.opened == 3170 and direct == 0, "a recipe picked: asked of the game, not of its page: " .. tostring(form.recipe.recipeID) .. " " .. direct)
	check(typed > 0 and box.value == 3, "its count typed in the box: " .. tostring(box.value))
	-- Hidden by the list's search: cleared, and asked for again.
	mock.hiddenRecipes[2330] = true
	local searched = page.RecipeList.SearchBox
	searched.text = "elisir"
	check(K.Pick(2330) and form.recipe.recipeID == 2330 and searched.text == "" and direct == 0, "a recipe the list hides: its search cleared, the recipe on screen: " .. tostring(form.recipe.recipeID))
	-- One that is on screen already: its list is left as the player has it.
	searched.text = "pozione"
	check(K.Pick(2330) and searched.text == "pozione", "a recipe in the list: its search stays")
	-- A recipe of another profession: it would open that one's window.
	C_TradeSkillUI.GetTradeSkillLineForRecipe = function(id) if id == 7000 then return 2001, "Cucina", 185 end return 2002, "Alchimia", 171 end
	local base = C_TradeSkillUI.GetBaseProfessionInfo
	C_TradeSkillUI.GetBaseProfessionInfo = function() return { professionName = "Alchimia", professionID = 171 } end
	mock.opened = nil
	check(not K.Pick(7000) and mock.opened == nil, "a recipe of another profession: not asked for")
	check(K.Pick(2330) and mock.opened == 2330, "one of this profession is")
	-- A window of somebody else's (a link, the guild): left as it is.
	mock.opened = nil
	C_TradeSkillUI.IsTradeSkillLinked = function() return true end
	check(not K.Pick(2330) and K.Next() == nil and mock.opened == nil, "another player's profession on screen: nothing asked for")
	C_TradeSkillUI.IsTradeSkillLinked = nil
	C_TradeSkillUI.GetTradeSkillLineForRecipe, C_TradeSkillUI.GetBaseProfessionInfo = nil, base
	-- One still to learn: the game's list never shows it.
	local facts = C_TradeSkillUI.GetRecipeInfo
	C_TradeSkillUI.GetRecipeInfo = function(id)
		local i = facts(id)
		if id ~= 3170 or type(i) ~= "table" then return i end
		local copy = {}
		for k, v in pairs(i) do copy[k] = v end
		copy.learned = false
		return copy
	end
	searched.text = "pozione"
	check(not K.Pick(3170) and mock.opened == nil and searched.text == "pozione", "a recipe still to learn: not asked for, the search stays")
	C_TradeSkillUI.GetRecipeInfo = facts
	-- The waits, one at a time.
	local after, waits = C_Timer.After, {}
	C_Timer.After = function(_, f) waits[#waits + 1] = f end
	local function pass()
		local l = waits
		waits = {}
		for _, f in ipairs(l) do f() end
	end
	local function hide() mock.hiddenRecipes[3170] = true searched.text = "pozione" end
	set(page, facts(2330))
	hide()
	check(K.Pick(3170) and form.recipe.recipeID == 2330, "a recipe the list hides: not on screen at once")
	pass()
	check(searched.text == "", "a moment later its search is cleared")
	pass()
	check(form.recipe.recipeID == 3170, "and then it is on screen")
	-- The player clicks another one in between: the choice is theirs.
	set(page, facts(2330))
	hide()
	K.Pick(3170)
	set(page, facts(2329))
	pass() pass()
	check(form.recipe.recipeID == 2329 and searched.text == "pozione", "the player's own click in between: left alone, with the search: " .. tostring(form.recipe.recipeID))
	-- The list of a window just opened, still being made: waited for.
	local busy = true
	C_TradeSkillUI.IsDataSourceChanging = function() return busy end
	set(page, facts(2330))
	hide()
	K.Pick(3170)
	pass() pass() pass()
	check(searched.text == "pozione" and #waits == 1, "the list still being made: waited for, nothing cleared")
	set(page, facts(2329)) -- (the window's own first choice)
	busy = false
	pass() pass() pass()
	check(form.recipe.recipeID == 3170 and searched.text == "", "ready: the recipe asked for, in place of the window's first")
	C_TradeSkillUI.IsDataSourceChanging = nil
	C_Timer.After = after
	mock.hiddenRecipes = {}
	page.SelectRecipe, box.SetNumber = set, number
	check(#mock.crafted == 0, "nothing crafted: the game's Create button does that")
	prof:Hide()
	mock.fire("TRADE_SKILL_CLOSE")
end

-- ------------------------------------- a batch the plan disenchants
do
	-- The app plans the batch to disenchant (and says who, when another
	-- character does it): every place that shows the plan's crafts says so.
	local line = AzerothCapitalAppData.crafts[1]
	line.outlet = "disenchant"
	K.Forget()
	check(has(K.Label(2330), "crea 5|r|cff9e9e9e da disincantare|r") and has(K.Label(2330), ns.Signed(1200)), "the profession row: the plan's mark, the outlet, the plan's profit of one craft: " .. tostring(K.Label(2330)))
	check(has(K.DetailText(2330), "Crea 5 (da disincantare) · rende circa 60s"), "the recipe's pane: " .. tostring(K.DetailText(2330)))
	check(N.Verdict(118).text == "Crea 5 (da disincantare)" and N.Verdict(118).figure == 6000, "the product's tooltip: " .. tostring(N.Verdict(118).text))
	check(has(S.LoginLine(), "crea 5 Minor Healing Potion (da disincantare)"), "the login line: " .. tostring(S.LoginLine()))
	local task
	for _, t in ipairs(S.Tasks()) do if t.key == "craft" and t.spell == 2330 then task = t end end
	check(task and task.title == "Crea 5 Minor Healing Potion (da disincantare)", "the guide's craft task: " .. tostring(task and task.title))
	ns.Terminal.Show()
	ns.Terminal.Select("production")
	local row = ns.Terminal.panes.production.crafts.rows[1]
	check(row.left:GetText() == "5× Minor Healing Potion (da disincantare)", "the terminal's Production: " .. tostring(row.left:GetText()))
	-- Another character of the account disenchants it: named.
	line.by = "Liraen Ashwood"
	check(has(K.DetailText(2330), "Crea 5 (da disincantare: lo fa Liraen Ashwood) · rende circa 60s"), "who disenchants it, when another: " .. tostring(K.DetailText(2330)))
	task = nil
	for _, t in ipairs(S.Tasks()) do if t.key == "craft" and t.spell == 2330 then task = t end end
	check(task and task.title == "Crea 5 Minor Healing Potion (da disincantare: lo fa Liraen Ashwood)", "and in the guide: " .. tostring(task and task.title))
	ns.SetLanguage("en")
	task = nil
	for _, t in ipairs(S.Tasks()) do if t.key == "craft" and t.spell == 2330 then task = t end end
	check(task and task.title == "Craft 5 Minor Healing Potion (to disenchant: Liraen Ashwood does it)", "in English: " .. tostring(task and task.title))
	line.by = nil
	task = nil
	for _, t in ipairs(S.Tasks()) do if t.key == "craft" and t.spell == 2330 then task = t end end
	check(task and task.title == "Craft 5 Minor Healing Potion (to disenchant)", "in English, by the crafter: " .. tostring(task and task.title))
	check(has(K.Label(2330), "craft 5|r|cff9e9e9e to disenchant|r"), "the row in English: " .. tostring(K.Label(2330)))
	ns.SetLanguage("it")
	-- A batch that is listed says nothing of it.
	line.outlet = nil
	check(not has(K.Label(2330), "disincant") and not has(S.LoginLine(), "disincant") and ns.CraftQueue.OutletText(line) == "", "a listed batch: no word of it")
	-- A name from the app's file cannot carry the game's escape codes.
	check(ns.CraftQueue.OutletText({ outlet = "disenchant", by = "|cffff0000X|r" }) == " (da disincantare: lo fa ||cffff0000X||r)", "the name is plain text (its escape codes shown, not run)")
	ns.Terminal.frame:Hide()
	K.Forget()
end

-- ------------------------------------------------------ the auction house
mock.commodityResults = {}
-- (The path's recipe looked at above, with the auction house closed, is
-- not remembered for it: the window picks recipes by itself, and only the
-- button's click remembers one, test_shop.lua; here the whole list.)
check(K.Remembered() == nil, "the path's recipe only looked at with the auction house closed: not remembered")
K.ForgetRemembered()
ah:Show()
mock.fire("AUCTION_HOUSE_SHOW")
for _, key in ipairs({ "auction:chips", "auction:buy", "auction:sell", "auction:bags", "auction:undercut" }) do
	check(N.by[key].state == "attached", key .. " attaches to the game's auction window: " .. tostring(N.by[key].state) .. " " .. tostring(N.by[key].why))
end
check(#(AzerothCapitalDB.errors or {}) == 0, "no errors attaching: " .. joined((function() local t = {} for _, e in ipairs(AzerothCapitalDB.errors or {}) do t[#t + 1] = e.m end return t end)()))

-- Buy: the chips, a click, the game's buy page.
do
	local bar = A.bar
	check(bar and bar:IsShown() and bar.chips[1] and bar.chips[1]:IsShown() and bar.chips[1].text:GetText() == "|cff66db80•|r Peacebloom ×30 max 1s 10c" and A.ChipText(bar.chips[1].entry) == "Peacebloom ×30 max 1s 10c · |cff66db80per guadagnare|r", "the shopping list as chips over the search, each with a dot of what it is for (the word in its tooltip): " .. tostring(bar and bar.chips[1] and bar.chips[1].text:GetText()))
	bar.chips[1]:Click()
	local d = ah.CommoditiesBuyFrame.BuyDisplay
	check(ah.selected == 2447 and ah.CommoditiesBuyFrame:IsShown(), "a click runs the game's own search: its buy page opens")
	check(d.QuantityInput.value == 30, "the quantity box gets what is left to buy: " .. tostring(d.QuantityInput.value))
	local ceiling = A.Added(d).ceiling
	check(ceiling and ceiling:IsShown() and has(ceiling:GetText(), "Prezzo massimo 1s 10c · ne mancano 30 · |cff66db80per guadagnare|r"), "the most to pay under the game's price, and what for: " .. tostring(ceiling and ceiling:GetText()))
	-- The search comes in: no more than is on sale within the ceiling.
	mock.commodityResults[2447] = { { unitPrice = 100, quantity = 10, numOwnerItems = 0 }, { unitPrice = 105, quantity = 10, numOwnerItems = 0 }, { unitPrice = 200, quantity = 50, numOwnerItems = 0 } }
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	check(d.QuantityInput.value == 20, "once the search is in: the 20 on sale within the ceiling: " .. tostring(d.QuantityInput.value))
	check(has(ceiling:GetText(), "Prezzo massimo") and d.UnitPrice.amount <= 110, "the game's price is within it")
	d.QuantityInput.value = 25
	A.WriteBuyQuantity(2447)
	check(d.QuantityInput.value == 25, "a number the player typed stays")
	ah:TriggerEvent(AuctionHouseFrameMixin.Event.CommoditiesQuantitySelectionChanged, 70)
	check(has(ceiling:GetText(), "Oltre 20 unità superi il tuo prezzo massimo di 1s 10c: comprane 20."), "over the ceiling, it says so in red: " .. ceiling:GetText())
	-- The game's own question: the server's price over the most to pay is
	-- said under it, before «Buy now»; within it, nothing.
	local ask = ah.BuyDialog
	local function quote(qty, page, total)
		ask:SetItemID(2447, qty, math.floor(page / qty), page)
		ask:Show()
		local before = A.Added(ask).ceiling
		check(not (before and before:IsShown()), "the price not confirmed yet: nothing said")
		-- (What waits a moment runs once the game's own window heard it.)
		local after, moment = C_Timer.After, {}
		C_Timer.After = function(_, f) moment[#moment + 1] = f end
		mock.fire("COMMODITY_PRICE_UPDATED", math.floor(total / qty), total)
		C_Timer.After = after
		for _, f in ipairs(moment) do f() end
		local text = A.Added(ask).ceiling
		return text and text:IsShown() and text:GetText() or nil
	end
	check(quote(20, 2150, 2200) == nil, "the final price at the most to pay: nothing said")
	local over = quote(20, 2150, 2240)
	check(has(over, "Il prezzo finale è 1s 12c l'uno, sopra il tuo prezzo massimo di 1s 10c"), "over it: said on the question: " .. tostring(over))
	check(quote(20, 2050, 2200) == nil, "the next question starts clean")
	check(quote(20, 2050, 2400) == nil, "a rise the game itself refuses: its own words are enough")
	over = quote(20, 2150, 2240)
	mock.fire("COMMODITY_PRICE_UNAVAILABLE")
	check(over and not A.Added(ask).ceiling:IsShown(), "no longer on sale: gone")
	check(#mock.calls == 0, "nothing bought, nothing cancelled: the click is the player's")
	ask:Hide()
	-- Another character of the player's sells it: not on sale to buy.
	local onSale = mock.commodityResults[2447]
	mock.commodityResults[2447] = { { unitPrice = 90, quantity = 7, numOwnerItems = 0, totalNumberOfOwners = 1, owners = {}, containsOwnerItem = false, containsAccountItem = true }, { unitPrice = 200, quantity = 50, numOwnerItems = 0 } }
	d:SetPrice(90, 90)
	check(has(ceiling:GetText(), "Nessuno vende sotto il tuo prezzo massimo di 1s 10c"), "only the player's other character within it: nothing to buy: " .. ceiling:GetText())
	mock.commodityResults[2447] = onSale
	-- The player buys 20 with the game's button (two clicks: Buy, then the
	-- game's confirmation): the line shrinks, the box gets the rest.
	ah:TriggerEvent(AuctionHouseFrameMixin.Event.CommoditiesQuantitySelectionChanged, 20)
	local gameBuy = mock.widget()
	gameBuy.OnClick = function() C_AuctionHouse.StartCommoditiesPurchase(2447, 20) end
	gameBuy:Click()
	mock.fire("COMMODITY_PRICE_UPDATED", 102, 2050)
	local gameConfirm = mock.widget()
	gameConfirm.OnClick = function() C_AuctionHouse.ConfirmCommoditiesPurchase(2447, 20) end
	gameConfirm:Click()
	d.QuantityInput.value = 1 -- the game resets its box after a purchase
	mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
	check(Q.Ledger().bought[2447] == 20, "the purchase made with the game's buttons is in the ledger")
	check(bar.chips[1].text:GetText() == "|cff66db80•|r Peacebloom ×10 max 1s 10c", "the chip says what is left: " .. tostring(bar.chips[1].text:GetText()))
	check(d.QuantityInput.value == 10, "and the box gets the rest: " .. tostring(d.QuantityInput.value))
	gameBuy.OnClick = function() C_AuctionHouse.StartCommoditiesPurchase(2447, 10) end
	gameBuy:Click()
	gameConfirm.OnClick = function() C_AuctionHouse.ConfirmCommoditiesPurchase(2447, 10) end
	gameConfirm:Click()
	mock.fire("COMMODITY_PURCHASE_SUCCEEDED")
	check(not bar:IsShown() and not bar.chips[1]:IsShown(), "a line bought in full leaves the strip")
	check(#mock.violations == 0, "no restricted call outside a click")
end

-- An item bought one auction at a time: the most to pay in the page's
-- header, green, red for the row picked over it, amber with none within.
do
	local page, lines, results = ah.ItemBuyFrame, A.Lines, C_AuctionHouse.GetItemSearchResultInfo
	local count = C_AuctionHouse.GetNumItemSearchResults
	local rows = {}
	C_AuctionHouse.GetNumItemSearchResults = function() return #rows end
	C_AuctionHouse.GetItemSearchResultInfo = function(_, k) return rows[k] end
	mock.itemInfo[70001] = { "Ring of Tests", 2, 30, 25, 1, 5, 7, 9, 0 }
	A.Lines = function() return { { kind = "deal", i = 70001, name = "Ring of Tests", need = 2, max = 50000 } }, nil end
	check(N.by["auction:itembuy"].state == "attached", "attached: " .. tostring(N.by["auction:itembuy"].state))
	ah:SelectBrowseResult({ itemKey = { itemID = 70001 } })
	local text = A.Added(page.ItemDisplay).ceiling
	check(page:IsShown() and text and text:IsShown() and has(text:GetText(), "Prezzo massimo 5g · ne mancano 2"), "before the search is in: the most to pay: " .. tostring(text and text:GetText()))
	rows = { { auctionID = 1, buyoutAmount = 60000, quantity = 1 }, { auctionID = 2, buyoutAmount = 40000, quantity = 1, containsOwnerItem = true } }
	mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 70001 })
	check(has(text:GetText(), "Nessuno vende sotto il tuo prezzo massimo di 5g"), "none within it but the player's own: " .. text:GetText())
	rows[3] = { auctionID = 4, buyoutAmount = 42000, quantity = 1, totalNumberOfOwners = 1, owners = {}, containsAccountItem = true, containsOwnerItem = false }
	mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 70001 })
	check(has(text:GetText(), "Nessuno vende sotto il tuo prezzo massimo di 5g"), "another character's of the player neither: " .. text:GetText())
	rows = { rows[3] }
	mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 70001 })
	check(has(text:GetText(), "Nessuno vende sotto il tuo prezzo massimo di 5g"), "nor when it is the only one: " .. text:GetText())
	rows = { { auctionID = 1, buyoutAmount = 60000, quantity = 1 }, { auctionID = 2, buyoutAmount = 40000, quantity = 1, containsOwnerItem = true } }
	rows = { { auctionID = 3, buyoutAmount = 45000, quantity = 3 }, rows[1], rows[2] }
	mock.fire("ITEM_SEARCH_RESULTS_UPDATED", { itemID = 70001 })
	check(has(text:GetText(), "Prezzo massimo 5g"), "one within it (three copies at 4g 50s each): " .. text:GetText())
	page:Pick(rows[2])
	check(has(text:GetText(), "Sopra il tuo prezzo massimo di 5g: lascia questa"), "the row picked is over it: " .. text:GetText())
	page:Pick(rows[1])
	check(has(text:GetText(), "Prezzo massimo 5g"), "the one within it: " .. text:GetText())
	page:Pick(nil)
	A.Lines = function() return {}, nil end
	page:SetItemKey({ itemID = 70002 })
	check(not text:IsShown(), "an item of no list: no line")
	A.Lines, C_AuctionHouse.GetItemSearchResultInfo, C_AuctionHouse.GetNumItemSearchResults = lines, results, count
	page.shown = false
end

-- A long list: the last chip's hover shows ten lines and how many more
-- (forty-odd covered the screen).
do
	local lines, all = A.Lines, {}
	for k = 1, 47 do all[k] = { kind = "shop", i = 70000 + k, name = "Line " .. k, need = 5, max = 100 } end
	A.Lines = function() return all, nil end
	A.RefreshChips()
	local more, tt = A.bar.more, GameTooltip
	check(more and more:IsShown() and #more.rest > 30, "the lines that do not fit are behind one chip: " .. tostring(more and #more.rest))
	GameTooltip = mock.newTooltip()
	GameTooltip.Show = function() end
	more.OnEnter(more)
	local n, last = #GameTooltip.lines, GameTooltip.lines[#GameTooltip.lines - 1]
	check(n == 13 and has(last, "+" .. (#more.rest - 10) .. " altre") and has(last, "/ac shop"), "its hover: ten of them, how many more and where they are: " .. n .. " " .. tostring(last))
	GameTooltip, A.Lines = tt, lines
	A.RefreshChips()
end

-- Nothing on sale within the ceiling: the box never gets the plan's
-- quantity, only the game's least, and the line says not to buy now.
do
	local line = AzerothCapitalAppData.shopping[1]
	line.n = 60 -- 30 bought above: 30 left
	A.RefreshChips()
	local e = A.Line(2447)
	check(e and e.need == 30, "30 left to buy: " .. tostring(e and e.need))
	A.Search(e)
	local d = ah.CommoditiesBuyFrame.BuyDisplay
	local results = mock.commodityResults[2447]
	mock.commodityResults[2447] = { { unitPrice = 500, quantity = 40, numOwnerItems = 0 } }
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 2447)
	check(d.QuantityInput.value == 1, "nothing within the ceiling: the box holds 1, not the plan's 30: " .. tostring(d.QuantityInput.value))
	local ceiling = A.Added(d).ceiling
	check(ceiling and has(ceiling:GetText(), "Nessuno vende sotto il tuo prezzo massimo di 1s 10c"), "and it says not to buy now: " .. tostring(ceiling and ceiling:GetText()))
	mock.commodityResults[2447] = results
	line.n = 30
	A.RefreshChips()
end

-- Sell: the game's sell window gets the guard's price and length.
do
	local sell = ah.CommoditiesSellFrame
	function sell:GetDepositAmount() return 2 * self.qty end
	local adapter = G.AdapterFor(sell)
	check(adapter and adapter.line, "the guard stands beside the game's sell window, as one line")
	ah:SetPostItem(ItemLocation:CreateFromBagAndSlot(0, 3))
	check(sell.location and sell.PriceInput.amount == 60 and sell.qty == 7, "the price is written for the player: the plan's 60c (no search yet): " .. tostring(sell.PriceInput.amount))
	check(sell.Duration.index == 2 and sell.Duration.Dropdown.generated > 0, "the length the duration advice picks (8 h)")
	check(adapter.line:IsShown() and adapter.line.text:GetText() == "Prezzo giusto · rende 3s 99c", "one line under it says why: " .. tostring(adapter.line.text:GetText()))
	-- The length is the item's: the player's own comes back for one without
	-- advice, in the window and in what the game keeps for the next visit.
	local kept = function() return tonumber(GetCVar("auctionHouseDurationDropdown")) end
	check(kept() == 3, "the player's own length is still the one the game keeps: " .. tostring(kept()))
	mock.containers[0][9], mock.commodities[929] = { itemID = 929, stackCount = 5 }, true
	check(G.SellPrice(929, 5) == nil, "(an item nothing is known of)")
	local plain = ItemLocation:CreateFromBagAndSlot(0, 9)
	ah:SetPostItem(plain)
	check(sell.location == plain and sell.Duration.index == 3, "an item without advice: the player's own length, not the last item's: " .. tostring(sell.Duration.index))
	sell.Duration:SetDuration(1) -- (his choice, in the game's drop-down)
	ah:SetPostItem(ItemLocation:CreateFromBagAndSlot(0, 3))
	check(sell.Duration.index == 2 and kept() == 1, "advised again, his new choice kept: " .. tostring(sell.Duration.index) .. " " .. tostring(kept()))
	sell.Duration:SetDuration(3) -- (changed by hand after ours)
	ah:SetPostItem(plain)
	check(sell.Duration.index == 3 and kept() == 3, "a length changed after ours is his own from then on: " .. tostring(sell.Duration.index))
	mock.containers[0][9], mock.commodities[929] = nil, nil
	ah:SetPostItem(ItemLocation:CreateFromBagAndSlot(0, 3))
	-- Writing in the game's windows off: the line still says the price, the
	-- box is left to the player.
	AzerothCapitalDB.settings.writeBoxes = false
	sell.PriceInput.amount = 0
	ah:SetPostItem(ItemLocation:CreateFromBagAndSlot(0, 3))
	check(sell.PriceInput.amount ~= 60, "writing off: the addon's price is not written in the game's box (the game's own stays): " .. tostring(sell.PriceInput.amount))
	AzerothCapitalDB.settings.writeBoxes = nil
	ah:SetPostItem(ItemLocation:CreateFromBagAndSlot(0, 3))
	check(sell.PriceInput.amount == 60, "back on: written again")
	-- The window's own search comes in: the price follows the market.
	mock.commodityResults[765] = { { unitPrice = 55, quantity = 500, numOwnerItems = 0 }, { unitPrice = 56, quantity = 900, numOwnerItems = 0 } }
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 765)
	check(sell.PriceInput.amount == 54, "one copper under the cheapest seller once the search is in: " .. tostring(sell.PriceInput.amount))
	-- A price typed by the player: read at once; under the cost, it says so.
	sell.PriceInput.amount = 39
	adapter.ticker.OnUpdate(adapter.ticker, 0.3)
	check(adapter.line.text:GetText() == "Attento: sotto il tuo costo (40c).", "under your cost, it says so: " .. tostring(adapter.line.text:GetText()))
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 765)
	check(sell.PriceInput.amount == 39, "and a typed price is not written over")
	-- Bait on sale: the guard's price skips it; copying it is warned.
	mock.commodityResults[765] = { { unitPrice = 30, quantity = 1, numOwnerItems = 0 }, { unitPrice = 60, quantity = 900, numOwnerItems = 0 }, { unitPrice = 61, quantity = 1200, numOwnerItems = 0 } }
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 765)
	ah:SetPostItem(ItemLocation:CreateFromBagAndSlot(0, 3))
	check(sell.PriceInput.amount == 59, "the bait is skipped: 59c, under the real price: " .. tostring(sell.PriceInput.amount))
	sell.PriceInput.amount = 30
	adapter.ticker.OnUpdate(adapter.ticker, 0.3)
	check(has(adapter.line.text:GetText(), "Sembra un'esca") and has(adapter.line.text:GetText(), "Clic: usa 59c"), "the bait warning stays: " .. tostring(adapter.line.text:GetText()))
	-- The competition under your cost: the floor is written, and why.
	mock.commodityResults[765] = { { unitPrice = 35, quantity = 500, numOwnerItems = 0 }, { unitPrice = 36, quantity = 900, numOwnerItems = 0 } }
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 765)
	ah:SetPostItem(ItemLocation:CreateFromBagAndSlot(0, 3))
	check(sell.PriceInput.amount == 40 and has(adapter.line.text:GetText(), "la concorrenza vende sotto il tuo costo"), "competition under the cost: the floor, and better wait: " .. tostring(adapter.line.text:GetText()))
	-- An item with a random suffix: no other suffix is a reference, the
	-- game's price stays and the line says why.
	local itemSell = ah.ItemSellFrame
	ah:SetPostItem(ItemLocation:CreateFromBagAndSlot(1, 2))
	local itemLine = G.AdapterFor(itemSell) and G.AdapterFor(itemSell).line
	check(itemSell.location and itemSell.PriceInput.amount == 100, "a piece with a random suffix: the game's own price stays")
	if itemLine then G.Update(G.AdapterFor(itemSell)) end
	check(itemLine and has(itemLine.text:GetText(), "variante") and not has(itemLine.text:GetText(), "Prezzo giusto"), "and the line says there is no reference: " .. tostring(itemLine and itemLine.text:GetText()))
	-- The guard off: nothing written.
	ns.Command("guard")
	ah:SetPostItem(ItemLocation:CreateFromBagAndSlot(0, 3))
	check(sell.PriceInput.amount == 100, "with the guard off the game's own price stays")
	ns.Command("guard")
	check(#mock.calls == 2 + 2 and #mock.violations == 0, "nothing posted: the game's Post button does it")
end

-- Bags: a green corner on what to sell today.
do
	local first, silverleaf = mock.bagFrames[1].buttons[1], mock.bagFrames[1].buttons[3]
	A.PaintBags()
	check(A.Added(silverleaf).corner and A.Added(silverleaf).corner:IsShown(), "the plan's product in the bags gets a green corner")
	check(not (A.Added(first).corner and A.Added(first).corner:IsShown()), "the rest does not")
	check(A.marked == 1, "one slot marked")
end

-- Undercut: a red label on the game's Auctions tab.
do
	mock.searches = {}
	ah.AuctionsFrame:Show()
	check(mock.searches[1] == 118, "the Auctions tab searches your auctions quietly")
	mock.commodityResults[118] = { { unitPrice = 4000, quantity = 3, numOwnerItems = 0 }, { unitPrice = 4500, quantity = 5, numOwnerItems = 5 } }
	mock.fire("COMMODITY_SEARCH_RESULTS_UPDATED", 118)
	local box = ah.AuctionsFrame.AllAuctionsList.ScrollBox
	box:SetRows({ 1, 2 }, function(frame, data) frame.rowData = mock.owned[data] end)
	local label = A.Added(box.rows[1].frame).label
	-- 3 units under yours, a day's sales 400: they sell soon, a cancel
	-- does not pay (AuctionQueue.lua Q.Hold): amber, «Aspetta».
	check(label and label:IsShown() and label:GetText() == "Aspetta · sotto: 40s",
		"the undercut auction gets a label with what to do (wait, amber) and the price under it: " .. tostring(label and label:GetText()))
	check(A.Added(box.rows[2].frame).label == nil, "a sold one does not")
	-- A row the game has not filled yet (no row data, no element data), or
	-- whose auction the list has just dropped (an index with nothing behind
	-- it, or one the game refuses): no label, nothing recorded.
	AzerothCapitalDB.errors = nil
	local first = box.rows[1]
	first.frame.rowData, first.data = nil, nil
	A.PaintAuctions()
	check(not label:IsShown(), "a row without data loses its label")
	C_AuctionHouse.GetOwnedAuctionInfo = function(i) return mock.owned[i] end
	first.data = 99
	A.PaintAuctions()
	check(not label:IsShown(), "an index the list no longer has: no label")
	C_AuctionHouse.GetOwnedAuctionInfo = function() error("bad index") end
	A.PaintAuctions()
	check(not label:IsShown() and #(AzerothCapitalDB.errors or {}) == 0, "an index the game refuses: no label, no error")
	C_AuctionHouse.GetOwnedAuctionInfo = function(i) return mock.owned[i] end
	first.data = 1
	A.PaintAuctions()
	check(label:IsShown() and label:GetText() == "Aspetta · sotto: 40s", "its data back (an index into your auctions): the label again")
	-- The label keeps to the bid column: its width, on one line, to the
	-- right (a long price is cut short there, never over the item's name).
	local row = mock.widget()
	local made
	rawset(row, "CreateFontString", function()
		made = mock.widget()
		for _, k in ipairs({ "SetWidth", "SetWordWrap", "SetMaxLines", "SetJustifyH" }) do
			rawset(made, k, function(self, v) rawset(self, k, v) end)
		end
		return made
	end)
	row.rowData = mock.owned[1]
	check(A.PaintRow(row) and made and made:GetText() == "Aspetta · sotto: 40s", "a new row's label: " .. tostring(made and made:GetText()))
	check(made and made.SetWidth == (PRICE_DISPLAY_WIDTH or 120) and made.SetWordWrap == false and made.SetMaxLines == 1 and made.SetJustifyH == "RIGHT",
		"as wide as the bid column, one line, to the right")
	C_AuctionHouse.GetOwnedAuctionInfo = nil
	box:SetRows({ 1, 2 }, function(frame, data) frame.rowData = mock.owned[data] end)
	check(A.HasUndercut(), "the key knows there is one")
	check(#mock.violations == 0 and #mock.calls == 4, "nothing cancelled: the game's button does it")
end

-- The key at the auction house: the game's window.
do
	AzerothCapitalAppData.shopping = { { i = 2447, n = 50, cost = 5000, max = 110, vendor = false, name = "Peacebloom" } }
	A.RefreshChips()
	ah.CommoditiesBuyFrame.shown = false
	-- On the game's Buy tab: buying first.
	ah:SetDisplayMode(AuctionHouseFrameDisplayMode.Buy)
	AzerothCapital_Next()
	check(ah.selected == 2447 and ah.CommoditiesBuyFrame.BuyDisplay.QuantityInput.value == 20, "the Next step key searches the next chip; its page gets the quantity")
	AzerothCapitalAppData.shopping = {}
	A.RefreshChips()
	AzerothCapital_Next()
	check(ah.CommoditiesSellFrame.location and ah.CommoditiesSellFrame.location.slot == 3 and ah.CommoditiesSellFrame.PriceInput.amount == 40, "then it puts the next thing to sell in the game's sell window, priced")
	check(not (AzerothCapitalTerminal and AzerothCapitalTerminal:IsShown()) and AzerothCapitalAuctionPanel == nil and AzerothCapitalNextStep == nil, "and opens no window of the addon's own")
	check(#mock.violations == 0 and #mock.calls == 4, "the key never buys, posts or cancels")
end

-- Closed: the corners go.
ah:Hide()
mock.fire("AUCTION_HOUSE_CLOSED")
check(not A.Added(mock.bagFrames[1].buttons[3]).corner:IsShown(), "the corners go when the auction house closes")
do -- a bag window never opened is not asked for its slots: the game would
	-- work out its size then, and hold it against the addon.
	local asked = 0
	local hidden = mock.bagFrames[2]
	local slots, was = hidden.EnumerateValidItems, hidden:IsShown()
	hidden.EnumerateValidItems = function(...) asked = asked + 1 return slots(...) end
	hidden:Hide()
	mock.fire("AUCTION_HOUSE_SHOW")
	A.PaintBags()
	check(asked == 0, "a bag window not on screen is not read: " .. asked)
	mock.fire("AUCTION_HOUSE_CLOSED")
	A.PaintBags()
	check(asked == 0 and A.marked == 0, "nor any with the house closed")
	hidden.EnumerateValidItems = slots
	if was then hidden:Show() end
end
check(#(AzerothCapitalDB.errors or {}) == 0, "no error recorded: " .. joined((function() local t = {} for _, e in ipairs(AzerothCapitalDB.errors or {}) do t[#t + 1] = e.m end return t end)()))

-- The trainer's window: its rows and the game's tooltip of a line.
mock.fire("ADDON_LOADED", "Blizzard_TrainerUI")
check(N.by["trainer:list"].state == "attached" and N.by["trainer:tooltip"].state == "attached", "the trainer hooks attach to the game's row set-up and tooltip")
do
	local row = mock.widget()
	ClassTrainerFrame_InitServiceButton(row, { skillIndex = 1 })
	check(ns.NativeCraft.Added(row).label == nil, "a row of a line the addon knows nothing of gets no label")
end

-- A merchant's window: its label and tooltip hooks attach as it opens.
mock.openMerchant()
mock.closeMerchant()
check(N.by["merchant:labels"].state == "attached" and N.by["merchant:tooltip"].state == "attached", "the merchant's hooks attach: " .. tostring(N.by["merchant:labels"].why) .. " " .. tostring(N.by["merchant:tooltip"].why))

-- ------------------------------------------- one source for the next step
-- With the app's data fresh, the guide's first task is the first step of
-- the app's plan of the day, in its words; the addon's own list follows,
-- as it was. Old data (over 12 hours) or no app: the addon's list alone.
do
	local saved, savedToday, savedAt = AzerothCapitalAppData, AzerothCapitalAppData.today, AzerothCapitalAppData.generated
	local function keys(tasks)
		local out = {}
		for _, t in ipairs(tasks) do out[#out + 1] = t.key end
		return table.concat(out, ",")
	end
	AzerothCapitalAppData.today = nil
	local own = keys(S.Tasks())
	check(not has(own, "plan"), "no plan step when the app sent none: " .. own)
	AzerothCapitalAppData.today = { mean = 380000, ev = "first_estimate", n = 0, lines = 3,
		first = { k = "craft", i = 118, s = 2330, n = 5, g = 0, v = 6000, t = "Crea 5× Minor Healing Potion" } }
	local tasks = S.Tasks()
	check(tasks[1] and tasks[1].key == "plan" and tasks[1].title == "Crea 5× Minor Healing Potion" and tasks[1].place == "craft", "fresh data: the plan's first step first, in the app's words: " .. keys(tasks))
	check(has(tasks[1].detail, "Dal piano dell'app") and has(tasks[1].detail, "60s"), "it says where it comes from and what it adds: " .. tostring(tasks[1].detail))
	local rest = {}
	for k = 2, #tasks do rest[#rest + 1] = tasks[k].key end
	check(table.concat(rest, ",") == own, "then the addon's own list, as it was: " .. table.concat(rest, ",") .. " / " .. own)
	local card = S.Card()
	check(card.title == "Crea 5× Minor Healing Potion", "the card shows it: " .. tostring(card.title))
	-- What is bought at a merchant is done there: the merchant is its place.
	AzerothCapitalAppData.today.first = { k = "resale", i = 4368, n = 2, g = 9000, v = 4000, t = "Compra 2× Flying Tiger Goggles dal mercante e rivendili all'asta" }
	tasks = S.Tasks()
	check(tasks[1].key == "plan" and tasks[1].place == "merchant" and tasks[1].item == 4368, "a resale at the merchant")
	-- Already done since the app made its plan (two in the bags): the step goes.
	counts[4368] = 2
	check(S.Tasks()[1].key ~= "plan", "a step already done is not said again")
	counts[4368] = nil
	-- The app's data 13 hours old: the addon's own list alone.
	AzerothCapitalAppData.generated = mock.now - 13 * 3600
	check(not has(keys(S.Tasks()), "plan"), "old data: the addon's priority list as before")
	AzerothCapitalAppData.generated = savedAt
	-- No app at all: the same.
	AzerothCapitalAppData = nil
	check(not has(keys(S.Tasks()), "plan"), "no app: the addon's priority list")
	AzerothCapitalAppData = saved
	AzerothCapitalAppData.today = savedToday
end

-- /ac selftest, with the game's windows there.
ns.Selftest(true)
local attached = 0
for _, r in ipairs(AzerothCapitalDB.selftest.r) do
	if has(r.n, "Nel gioco:") and r.x == "agganciato" then attached = attached + 1 end
end
check(attached == #N.list, "every integration is listed as attached: " .. attached .. " of " .. #N.list)

io.write(string.format("native tests: %d passed, %d failed\n", passed, failures))
os.exit(failures == 0 and 0 or 1)
