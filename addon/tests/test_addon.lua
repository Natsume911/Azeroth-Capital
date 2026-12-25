-- Test suite of the Azeroth Capital addon, run with Lua 5.1 (the game's
-- Lua version) against the simulated client API:
--
--   cd addon/tests && lua5.1 test_addon.lua
--
-- It also writes out/AzerothCapital.lua in the client's SavedVariables
-- format; CI imports that file with the desktop engine, so the addon and
-- the app can never drift apart silently.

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
local function count(t) local n = 0 for _ in pairs(t or {}) do n = n + 1 end return n end

-- Load like the client: files in .toc order, then ADDON_LOADED, login.
local ns = mock.loadAddon("../AzerothCapital")
-- (Raised on purpose below: a row painter, the game's list mid-change, a
-- function that fails twice. Each is checked where it is raised.)
mock.expectErrors("row painter", "ScrollBox.lua:612", "ScrollBox.lua:595", ": boom")
check(AzerothCapitalAppData == nil, "placeholder AppData is nil")
check(type(SlashCmdList.AZEROTHCAPITAL) == "function", "slash command registered")
mock.fire("ADDON_LOADED", "SomeOtherAddon")
check(AzerothCapitalDB == nil, "ignores other addons' ADDON_LOADED")
mock.fire("ADDON_LOADED", "AzerothCapital")
check(type(AzerothCapitalDB) == "table" and AzerothCapitalDB.schema == 2, "database initialised with schema 2")
check(AzerothCapitalDB.client.interface == 16001 and AzerothCapitalDB.client.region == "eu", "client info recorded")
mock.fire("PLAYER_LOGIN")

local c = AzerothCapitalDB.characters[mock.player.guid]
check(c ~= nil, "character created")
check(c.name == "Liraen" and c.surname == "Ashwood", "name and surname")
check(c.region == "eu" and c.ruleset == "normal", "region and ruleset detected")
check(c.money == 312045, "money")
check(#c.bags == 6, "bags + reagent bag captured: " .. #c.bags)
local bound, variant = false, nil
for _, e in ipairs(c.bags) do
	if e.b then bound = true end
	if e.v then variant = e.v end
end
check(bound, "bound flag")
check(variant == "b:12743", "variant key from bonus ids: " .. tostring(variant))
check(#c.equipped == 1 and c.equipped[1].i == 4368, "equipment")
check(c.currencies[1].id == 3402 and c.currencies[1].n == 37, "Merchant's Favor")
check(c.reputations[1].value == 1200 and c.reputations[1].max == 6000, "reputation progress within the standing")
check(#c.professions == 2 and c.professions[1].rank == 165, "profession levels")
check(c.seen.bags == mock.now, "observation timestamps")

-- Item facts from the client, as items are seen.
local items = AzerothCapitalDB.items
check(items[2447] and items[2447].s == 5 and items[2447].c == 7 and items[2447].st == 20, "item facts recorded from the bags")
check(items[6948] and items[6948].b == 1, "binding recorded")
check(items[15210] == nil and mock.loadRequests[1] == 15210, "uncached item requested from the client")
mock.cachedItems[15210] = true
mock.fire("GET_ITEM_INFO_RECEIVED", 15210, true)
check(items[15210] and items[15210].s == 900, "recorded once the client has it")

-- Ruleset detection from game rules, and manual override.
mock.rules[Enum.GameRule.PvPRuleset] = true
mock.rules[Enum.GameRule.RPRuleset] = true
check(ns.DetectRuleset() == "rp-pvp", "RP-PvP detected from game rules")
mock.rules = {}
ns.Command("ruleset pvp")
check(ns.Char().ruleset == "pvp", "manual ruleset override")
ns.Command("ruleset auto")
check(ns.Char().ruleset == "normal", "back to automatic detection")
ns.Command("ruleset bogus")
check(ns.Char().ruleset == "normal", "invalid ruleset ignored")

-- Bank: only while open.
mock.fire("PLAYERBANKSLOTS_CHANGED")
check(c.bank == nil, "bank not read while closed")
mock.fire("BANKFRAME_OPENED")
check(c.bank and #c.bank == 2, "bank tabs captured")
mock.fire("BANKFRAME_CLOSED")

-- Professions and schematics.
mock.fire("TRADE_SKILL_SHOW")
check(c.recipes[2330] and c.recipes[3170] and not c.recipes[9999], "known recipes")
local s = AzerothCapitalDB.schematics[2330]
check(s and s.out == 118 and #s.r == 3 and s.prof == "Alchemy", "schematic with basic reagents only")
check(AzerothCapitalDB.schematics[3170].r[1][2] == 2, "reagent quantity")
check(AzerothCapitalDB.schematics[2332] == nil, "schematic without output skipped")
check(c.cooldowns and c.cooldowns[3170] == mock.now + 72000 and c.cooldowns[2330] == nil, "cooldown recorded as ready time")
mock.cooldown3170 = 0
mock.fire("TRADE_SKILL_LIST_UPDATE")
check(c.cooldowns[3170] == mock.now, "cooldown over: ready now")
check(AzerothCapitalDB.cdlen == nil, "no length from a cooldown first seen already running")
mock.cooldown3170 = nil
mock.fire("TRADE_SKILL_LIST_UPDATE")
check(AzerothCapitalDB.cdlen and AzerothCapitalDB.cdlen[3170] == 72000, "a cooldown seen starting after it was ready: its length as the game gave it")

-- Money log: one point per change, at most every 10 minutes.
check(#c.moneyLog == 1 and c.moneyLog[1][2] == 312045, "money logged at login")
mock.player.money = 312100
ns.CaptureBags()
check(#c.moneyLog == 1 and c.moneyLog[1][2] == 312100, "same window: latest amount kept")
mock.now = mock.now + 700
mock.player.money = 300000
ns.CaptureBags()
check(#c.moneyLog == 2 and c.moneyLog[2][1] == mock.now, "new point after 10 minutes")
mock.now = mock.now - 700
mock.player.money = 312045
ns.CaptureBags()

-- Mail: invoices de-duplicated across reads. (The auction mail is
-- collected by itself at the mailbox: test_auction.lua tests that; here the
-- letters stay to be read.)
AzerothCapitalDB.settings.autoMail = false
mock.fire("MAIL_INBOX_UPDATE")
check(c.invoices == nil, "mail not read while closed")
mock.fire("MAIL_SHOW")
mock.fire("MAIL_INBOX_UPDATE")
mock.fire("MAIL_INBOX_UPDATE")
check(#c.invoices == 2, "two invoices, no duplicates: " .. #(c.invoices or {}))
local sale = c.invoices[1]
check(sale.kind == "sale" and sale.amount == 42750 and sale.cut == 2250 and sale.n == 5, "sale invoice net of the cut")
check(c.invoices[2].kind == "purchase" and c.invoices[2].amount == 6000, "purchase invoice")
check(#c.mail == 1 and c.mail[1].n == 10, "mail attachments")
check(sale.id and sale.id:find("#1$") ~= nil, "invoice keyed by its copy number")
-- Two identical letters (same item, amount, buyer, hour) are two sales.
table.insert(mock.mail, 2, { money = 42750 + 900, daysLeft = 29.5, items = {}, invoice = { "seller", "Elixir of Lion's Strength", "Somebuyer", 45000, 45000, 900, 2250, 0, 0, 0, 5 } })
mock.fire("MAIL_INBOX_UPDATE")
mock.fire("MAIL_INBOX_UPDATE")
check(#c.invoices == 3 and c.invoices[3].id:find("#2$") ~= nil, "identical letters counted apart, once each: " .. #c.invoices)
-- No other player's name is kept: not in the invoice, not in its id.
local named = false
for _, e in ipairs(c.invoices) do
	if e.who or tostring(e.id):find("Somebuyer") or tostring(e.id):find("Someseller") then named = true end
end
check(not named, "no buyer's or seller's name kept")
check(c.invoices[1].id == "sale|Elixir of Lion's Strength|5|42750||" .. math.floor(c.invoices[1].at / 3600) .. "#1", "the key keeps an empty slot where the name was: " .. tostring(c.invoices[1].id))
check(c.invoices[1].dep == 900, "the deposit of a sale")
table.remove(mock.mail, 2)
-- A purchase letter read before the client has the item's name: left for
-- the next read, then kept once, with its name (it was kept twice before).
do
	local before, savedMoney, savedMail = #c.invoices, c.mailMoney, c.mail
	local letter = { money = 0, daysLeft = 29.9, items = {}, invoice = { "buyer", nil, "Someseller", 83700, 83700, 0, 0, 0, 0, 0, 57 } }
	table.insert(mock.mail, letter)
	mock.fire("MAIL_INBOX_UPDATE")
	check(#c.invoices == before, "an invoice without its item's name is not kept yet")
	letter.invoice[2] = "Firebloom"
	mock.fire("MAIL_INBOX_UPDATE")
	mock.fire("MAIL_INBOX_UPDATE")
	check(#c.invoices == before + 1 and c.invoices[#c.invoices].item == "Firebloom" and c.invoices[#c.invoices].n == 57, "then once, with its name")
	table.remove(mock.mail)
	-- (The save the engine's tests read stays as it was.)
	while #c.invoices > before do table.remove(c.invoices) end
	c.mailMoney, c.mail = savedMoney, savedMail
end
mock.fire("MAIL_CLOSED")
AzerothCapitalDB.settings.autoMail = nil

-- Own auctions.
mock.fire("AUCTION_HOUSE_SHOW")
check(mock.ownedQueried >= 1, "owned auctions requested")
mock.fire("OWNED_AUCTIONS_UPDATED")
-- The sold one (waiting for the mail) is kept, marked, for the record of
-- how it ended; the app does not count it as goods on sale.
check(#c.auctions == 2 and c.auctions[1].p == 4500 and c.auctions[1].a == 1 and c.auctions[1].s == nil, "active own auctions with unit price and the game's id")
check(c.auctions[2].s == 1 and c.auctions[2].a == 2, "a sold auction is marked, not dropped")
check(c.ends and c.ends[1] == "2:2454:1:s:" .. mock.now .. ":l", "the sale the house lists is an outcome: " .. tostring(c.ends and c.ends[1]))
check(c.auctions[1].t == 43200 and c.auctions[1].h == nil, "seconds left and faction house recorded")
mock.fire("AUCTION_HOUSE_CLOSED")

-- Merchants: gold prices and Merchant's Favor costs.
mock.npc = { guid = "Creature-0-1403-0-1-256389-0000ABCDEF", name = "Supply Officer Tamelyn Aldridge" }
mock.fire("MERCHANT_SHOW")
local m = AzerothCapitalDB.merchants[256389]
check(m and m.name == "Supply Officer Tamelyn Aldridge" and m.faction == "Alliance", "merchant recorded by NPC id")
check(m.b == "1.60.1.71309" and m.c == UnitGUID("player") and m.own == nil, "with the client's version and build, and who saw it")
check(m and #m.items == 4, "items for gold or Favor kept, other currencies skipped: " .. (m and #m.items or 0))
check(m.items[1].i == 3371 and m.items[1].p == 20 and m.items[1].a == nil, "unlimited vendor item with its price")
check(m.items[2].a == 2, "limited supply recorded")
check(m.items[3].f == 1000 and m.items[3].p == nil, "Favor cost")
check(AzerothCapitalDB.items[271621] and AzerothCapitalDB.items[271621].b == 1, "merchant items' facts recorded")
mock.fire("MERCHANT_CLOSED")
mock.npc = nil

-- A profession trainer's window: what it teaches, at which skill and price.
do
	local services = {
		{ "Cooking", "header" },
		{ "Spider Sausage", "unavailable", 200, 5000, "|cffffffff|Hitem:17222::::::::60:::::|h[Spider Sausage]|h|r" },
		{ "Journeyman Cook", "available", 50, 500, nil, 10 },
		{ "Riding", "available", 0, 200000, nil },
	}
	GetNumTrainerServices = function() return #services end
	GetTrainerServiceInfo = function(i) return services[i][1], services[i][2], nil, services[i][6] end
	GetTrainerServiceSkillReq = function(i) if services[i][1] == "Riding" then return nil end return "Cooking", services[i][3], true end
	GetTrainerServiceCost = function(i) return services[i][4], 0 end
	GetTrainerServiceItemLink = function(i) return services[i][5] end
	IsTradeskillTrainer = function() return true end
	mock.printed = {}
	local said = #ns.News.session
	mock.fire("TRAINER_SHOW")
	mock.fire("TRAINER_UPDATE")
	local t = AzerothCapitalDB.trainers and AzerothCapitalDB.trainers.cooking
	check(t and t.lines["Spider Sausage"] and t.lines["Spider Sausage"].s == 200 and t.lines["Spider Sausage"].c == 5000 and t.lines["Spider Sausage"].i == 17222, "a recipe of the trainer's window: skill asked, price, the item it makes")
	check(t and t.lines["Journeyman Cook"] and t.lines["Journeyman Cook"].s == 50 and t.lines["Journeyman Cook"].lv == 10 and t.lines["Journeyman Cook"].i == nil, "a rank: the skill and the level it asks")
	check(t and t.lines["Cooking"] == nil and t.lines["Riding"] == nil, "headers and lines that ask no profession are left out")
	-- Said once a visit, in the news feed (no longer in the chat).
	local told = 0
	for i = said + 1, #ns.News.session do
		if ns.News.session[i].text:find("Istruttore di Cooking letto: 2 righe. Il percorso verso 300 ne tiene già conto.", 1, true) then told = told + 1 end
	end
	check(told == 1 and not table.concat(mock.printed, "\n"):find("Istruttore", 1, true), "said once a visit, though the window was read twice, in the news: " .. told)
	local skill, cost = ns.Trainer.Fact("cooking", 17222, "whatever the client calls it")
	check(skill == 200 and cost == 5000 and ns.Trainer.Fact("cooking", 0, "Journeyman Cook") == 50 and ns.Trainer.Fact("cooking", 1, "Nothing") == nil and ns.Trainer.Fact("alchemy", 17222) == nil, "a fact by the item made, else by name")
	-- How far this character's own windows go: the lines that name an item
	-- (a rank asking more says nothing of the recipes taught).
	local mine = ns.Char().trainers and ns.Char().trainers.cooking
	check(mine and mine.r == 200 and ns.Trainer.Seen("cooking", 210) and not ns.Trainer.Seen("cooking", 240) and not ns.Trainer.Seen("alchemy", 1), "the reach of the trainer's window this character opened")
	IsTradeskillTrainer = function() return false end
	services[2][3] = 1
	mock.fire("TRAINER_SHOW")
	check(t.lines["Spider Sausage"].s == 200, "a class trainer's window is not read")
	IsTradeskillTrainer = function() return true end
end

-- Map points.
ns.Command("mark Peacebloom [herb]")
local p = AzerothCapitalDB.points[1]
check(p and p.name == "Peacebloom" and p.kind == "herb" and p.map == 1429 and p.x == 41.25, "map point marked")
mock.position = nil
check(ns.Mark("Somewhere") == false, "no position inside instances")
mock.position = { map = 1429, x = 0.5, y = 0.5, name = "Elwynn Forest" }
check(ns.Mark(string.rep("x", 80)) == false, "overlong names refused")

-- Gathering nodes record themselves from the loot of a game object.
do
	local before = #AzerothCapitalDB.points
	mock.loot = { { link = mock.link(2447), source = "GameObject-0-1-2-3-1617-0000" } }
	mock.fire("LOOT_OPENED")
	local p = AzerothCapitalDB.points[#AzerothCapitalDB.points]
	check(#AzerothCapitalDB.points == before + 1 and p.name == "Peacebloom" and p.kind == "herb", "herb node recorded by itself")
	mock.fire("LOOT_OPENED")
	check(#AzerothCapitalDB.points == before + 1, "the same node is not recorded twice")
	mock.loot = { { link = mock.link(2447), source = "Creature-0-1-2-3-299-0000" } }
	mock.fire("LOOT_OPENED")
	check(#AzerothCapitalDB.points == before + 1, "loot from a creature is no node")
	mock.loot = {}
end

-- App data: tooltip, price, shopping list, routes.
AzerothCapitalAppData = {
	version = 1, generated = mock.now - 7200, market = "eu/normal/alliance", attribution = "Data by Umbral Market",
	prices = { [2447] = { 95, 100, 2500 }, [118] = { 900, 950, -1 }, [4368] = { 4000, 4500, 3 } },
	shopping = { { i = 3371, n = 20, cost = 400, vendor = true, name = "Empty Vial" } },
	crafts = {},
	routes = { { zone = "Elwynn Forest", map = 1429, points = { { 41.2, 65.5, "Peacebloom" }, { 50, 50, "Silverleaf" } } } },
}
local min, market, sold = AzerothCapitalAPI.GetPrice(2447)
check(min == 95 and market == 100 and sold == 250, "public API prices")
check(select(3, AzerothCapitalAPI.GetPrice(118)) == nil, "unknown volume is nil")
local tip = mock.newTooltip()
mock.tooltipHooks[1](tip, { id = 2447 })
check(#tip.lines == 3, "tooltip block: three lines: " .. table.concat(tip.lines, " / "))
check(not tip.shown, "the block only adds lines: the game shows its own tooltip after them")
check(tip.lines[1] == "Prezzo | 95c" and tip.lines[2] == "Se ne vendono circa 250 al giorno" and tip.lines[3] == "|cff666666Maiusc: dettagli|r",
	"nothing to do with it: the price as its head, the sales a day as its context, then the hint that Shift shows more: " .. table.concat(tip.lines, " / "))
check(tip.colors[1].right[1] == 0.85 and tip.colors[1].right[2] == 0.72, "the price in gold, on the right")
check(not table.concat(tip.lines, "\n"):find("Umbral", 1, true), "prices two hours old: where they come from waits for Shift")
IsShiftKeyDown = function() return true end
tip = mock.newTooltip()
mock.tooltipHooks[1](tip, { id = 2447 })
check(tip.lines[#tip.lines] == "|cff666666Data by Umbral Market · dall'app, 2 h fa|r" and not table.concat(tip.lines, "\n"):find("Maiusc", 1, true), "with Shift: the references, the attribution last: " .. table.concat(tip.lines, " / "))
check(tip.lines[1] == "Prezzo | 95c  |cff888888valore 100c|r" and tip.lines[2] == "Se ne vendono circa 250 al giorno", "with Shift the same head, the value beside the price: " .. table.concat(tip.lines, " / "))
IsShiftKeyDown = function() return false end
-- Over two hours old: said without Shift, in amber, last.
AzerothCapitalAppData.generated = mock.now - 7201
tip = mock.newTooltip()
mock.tooltipHooks[1](tip, { id = 2447 })
check(#tip.lines == 3 and tip.lines[3] == "|cff666666Maiusc: dettagli|r | prezzi di 2 h fa" and tip.colors[3].right[2] == 0.76, "older prices: how old, in amber, beside the hint: " .. table.concat(tip.lines, " / "))
AzerothCapitalAppData.generated = mock.now - 7200
ns.db.settings.tooltip = false
local quiet = mock.newTooltip()
mock.tooltipHooks[1](quiet, { id = 2447 })
check(#quiet.lines == 0, "tooltip can be turned off")
ns.db.settings.tooltip = true
-- The app's calendar: the next event within four days, said at login.
AzerothCapitalAppData.events = { { at = mock.now + 2 * 86400 + 11 * 3600 + 60, title = "Raids open" }, { at = mock.now + 9 * 86400, title = "Later" } }
check(ns.NextEvent() == "Raids open: tra 2 g 11 h.", "the next event and when: " .. tostring(ns.NextEvent()))
AzerothCapitalAppData.events = { { at = mock.now + 9 * 86400, title = "Later" } }
check(ns.NextEvent() == nil, "nothing beyond four days")
-- The items an event moves, in their tooltip.
AzerothCapitalAppData.events = { { at = mock.now + 2 * 86400 + 11 * 3600 + 60, title = "Raids open", items = { [2447] = 1 } } }
local ev = mock.newTooltip()
mock.tooltipHooks[1](ev, { id = 2447 })
check(table.concat(ev.lines, "\n"):find("Evento", 1, true) == nil and #ev.lines == 3, "the event waits for Shift")
IsShiftKeyDown = function() return true end
ev = mock.newTooltip()
mock.tooltipHooks[1](ev, { id = 2447 })
check(table.concat(ev.lines, "\n"):find(", tra 2 g 11 h: per questo oggetto è attesa più domanda.", 1, true) ~= nil, "the event in the tooltip with Shift: " .. table.concat(ev.lines, " / "))
IsShiftKeyDown = function() return false end
AzerothCapitalAppData.events = nil
-- The plan in the tooltip: what is still to buy, the price to sell at.
AzerothCapitalAppData.shopping[#AzerothCapitalAppData.shopping + 1] = { i = 2447, n = 12, cost = 1200, max = 110, vendor = false, name = "Peacebloom" }
AzerothCapitalAppData.posts = { { i = 4368, n = 1, min = 3500, normal = 4400, max = 6000, name = "Flying Tiger Goggles" } }
local planned = mock.newTooltip()
mock.tooltipHooks[1](planned, { id = 2447 })
check(planned.lines[1]:find("Compra fino a 12, max 1s 10c", 1, true) == 1, "still to buy, the tooltip's first line: " .. table.concat(planned.lines, " / "))
local selling = mock.newTooltip()
mock.tooltipHooks[1](selling, { id = 4368 })
check(selling.lines[1]:find("Vendi a 44s", 1, true) == 1, "the price to sell at, the tooltip's first line: " .. table.concat(selling.lines, " / "))
check(table.concat(selling.lines, "\n"):find("· non sotto 35s", 1, true) ~= nil and table.concat(selling.lines, "\n"):find("Prezzo", 1, true) == nil,
	"the plan's floor on the sales line, said once; the price waits for Shift: " .. table.concat(selling.lines, " / "))
IsShiftKeyDown = function() return true end
selling = mock.newTooltip()
mock.tooltipHooks[1](selling, { id = 4368 })
local sold = table.concat(selling.lines, "\n")
check(sold:find("Prezzo | 4000c", 1, true) ~= nil and sold:find("Vendi a |", 1, true) == nil and select(2, sold:gsub("non sotto", "")) == 1,
	"with Shift the price, and the sale and its floor not again: " .. table.concat(selling.lines, " / "))
IsShiftKeyDown = function() return false end
AzerothCapitalAppData.posts = nil
table.remove(AzerothCapitalAppData.shopping)
-- A trade between houses in the tooltip: where to buy, up to which price,
-- where to sell.
AzerothCapitalAppData.carry = { { i = 4368, n = 2, max = 3000, sell = 4400, at = "neutral", to = "alliance", p = 2000, d = 1.5, name = "Flying Tiger Goggles" } }
local carried = mock.newTooltip()
mock.tooltipHooks[1](carried, { id = 4368 })
check(carried.lines[1] == "Compra fino a 2, max 30s | +20s" and carried.lines[2] == "Rivendi a 44s alla casa d'aste Alleanza", "a trade between houses: what to buy and what it earns, then where to sell it: " .. table.concat(carried.lines, " / "))
IsShiftKeyDown = function() return true end
carried = mock.newTooltip()
mock.tooltipHooks[1](carried, { id = 4368 })
check(table.concat(carried.lines, "\n"):find("Blackwater (neutrale) -> Alleanza | compra fino a 3000c", 1, true) ~= nil and table.concat(carried.lines, "\n"):find("rivendi a 4400c", 1, true) ~= nil,
	"with Shift, where to buy and sell: " .. table.concat(carried.lines, " / "))
IsShiftKeyDown = function() return false end
AzerothCapitalAppData.carry = nil

mock.printed = {}
ns.Command("shop")
check(#mock.printed >= 3, "shopping list printed")
ns.Command("price 2447")
-- The item's name, not its number, and where the price comes from.
check(mock.printed[#mock.printed]:find("Peacebloom: minimo 95c · mercato 100c · 250.0 venduti al giorno (dall'app)", 1, true) ~= nil and not mock.printed[#mock.printed]:find("#2447", 1, true),
	"price command: " .. tostring(mock.printed[#mock.printed]))

ns.Command("route")
check(mock.userWaypoint and mock.userWaypoint.map == 1429 and math.abs(mock.userWaypoint.x - 0.412) < 1e-9, "map pin without TomTom")
ns.Command("route next")
check(mock.userWaypoint.x == 0.5, "next point")
ns.Command("route clear")
check(mock.userWaypoint == nil, "route cleared")

local added = {}
TomTom = {
	AddWaypoint = function(self, map, x, y, opts) added[#added + 1] = { map, x, y, opts.title } return #added end,
	RemoveWaypoint = function(self, uid) added[uid] = nil end,
}
ns.Command("route elwynn")
check(#added == 2 and added[1][1] == 1429 and added[1][4] == "1. Peacebloom", "TomTom waypoints")
ns.Command("route clear")
check(count(added) == 0, "TomTom waypoints removed")
TomTom = nil

-- Robustness.
check(ns.VariantFromLink(mock.link(2447)) == "", "plain link has no variant")
check(ns.VariantFromLink(mock.link(1, { 30, 10 })) == "b:10,30", "bonus ids sorted")
check(ns.VariantFromLink("|Hitem:15210::::::1019::38::::::|h") == "s:1019", "legacy suffix id")
check(ns.VariantFromLink(nil) == "", "nil link")
-- A potion's link from the profession window carries ids of its own: the
-- same potion as any other, with the item's own price.
check(mock.itemInfo[13518] and not ns.CanVary(13518) and ns.VariantFromLink(mock.link(13518, { 30, 10 })) == "", "only gear has variants")
ns.On("EVENT_NOT_IN_THIS_CLIENT", function() end)
check(true, "unknown events do not raise")
mock.fire("PLAYER_LOGOUT")
check(c.updated == mock.now, "logout stamp")

-- Character sheet: gear, talents, stats, and the slot of priced items.
check(c.gear and #c.gear == 1 and c.gear[1].s == 1 and c.gear[1].i == 4368 and c.gear[1].l == 28 and c.gear[1].e == nil, "gear with item level, no enchant")
local st = c.gear[1].st
check(st and st.AGILITY == 4 and st.STAMINA == 3 and st.ARMOR == 40, "the worn piece's stats, as the game computes them")
check(c.gear[1].n == "Flying Tiger Goggles", "the name from the link")
check(AzerothCapitalDB.itemStats and AzerothCapitalDB.itemStats["4368"] and AzerothCapitalDB.itemStats["4368"].s.ARMOR == 40, "worn stats kept for the app")

-- Gear stats for the app: asked by it, learned in game, and the tooltip's
-- points for the character's role.
do
	local guid = mock.player.guid
	AzerothCapitalAppData.chars = { [guid] = { shopping = {}, posts = {}, crafts = {}, role = "agility",
		w = { AGILITY = 1, STAMINA = 0.6, ARMOR = 0.03, DAMAGE_PER_SECOND = 3 }, want = { 15211, 15210, 4368 } } }
	-- (Of the sword in the bags the client knows nothing any more.)
	mock.loadRequests, mock.cachedItems[15210], AzerothCapitalDB.itemStats["15210"] = {}, nil, nil
	local asked = ns.ReadWantedStats()
	check(asked == 2 and #mock.loadRequests == 2, "the items the app asked about are loaded (the known one is not)")
	mock.cachedItems[15211] = true
	mock.fire("GET_ITEM_INFO_RECEIVED", 15211, true)
	check(AzerothCapitalDB.itemStats["15211"] and AzerothCapitalDB.itemStats["15211"].s.ARMOR == 45, "stats read when the item arrives")
	-- A random suffix shown in a tooltip.
	mock.cachedItems[15210] = true
	local sword = mock.link(15210, nil, "of the Monkey")
	mock.tooltipHooks[1](mock.newTooltip(sword), { id = 15210 })
	local monkey = AzerothCapitalDB.itemStats["15210|of the Monkey"]
	check(monkey and monkey.s.AGILITY == 5 and monkey.s.DAMAGE_PER_SECOND == 9.5, "suffix stats learned from a tooltip")
	-- The worn head (Agility 4, Stamina 3, Armor 40) against a cap with
	-- Armor 45 only: 1.35 - 7 = -5.65 points.
	local cap = mock.link(15211)
	local gain, changes = ns.Fit(cap)
	check(gain and math.abs(gain + 5.65) < 1e-6 and changes[1].k == "AGILITY" and changes[1].d == -4, "points against the worn piece: " .. tostring(gain))
	local tt = mock.newTooltip(cap)
	mock.tooltipHooks[1](tt, { id = 15211 })
	check(tt.lines[1] == "Prezzo all'asta sconosciuto: apri la casa d'aste" and tt.lines[2] == "Per te: -6 punti" and not table.concat(tt.lines, "\n"):find("Agilità -4", 1, true),
		"a piece no better for you: what to do with it first, its points as the context; the breakdown waits for Shift: " .. table.concat(tt.lines, " / "))
	IsShiftKeyDown = function() return true end
	tt = mock.newTooltip(cap)
	mock.tooltipHooks[1](tt, { id = 15211 })
	local joined = table.concat(tt.lines, "\n")
	check(joined:find("Per te (fisico, Agilità)", 1, true) and joined:find("punti", 1, true) and joined:find("Agilità -4", 1, true), "with Shift the tooltip says the points and why: " .. joined)
	check(ns.Fit(mock.link(4368)) == nil, "the worn piece is not compared with itself")
	-- An effect the stats do not tell (a proc, a use) is said to be left out.
	check(select(4, ns.Fit(cap)) == false and not joined:find("Effetti speciali", 1, true), "no note when neither piece has an effect")
	C_Item.GetItemSpell = function(l) if type(l) == "string" and l:find("item:4368", 1, true) then return "Proc", 1 end end
	check(select(4, ns.Fit(cap)) == true, "the worn piece has an effect the points leave out")
	local noted = mock.newTooltip(cap)
	mock.tooltipHooks[1](noted, { id = 15211 })
	check(table.concat(noted.lines, "\n"):find("Effetti speciali (proc, usi) non contati nei punti", 1, true) ~= nil, "and the tooltip says so")
	IsShiftKeyDown = function() return false end
	C_Item.GetItemSpell = nil
	mock.cachedItems[15212] = true
	check(ns.Fit(mock.link(15212)) == nil, "a plate helm gives a priest no points, however good its stats")
	AzerothCapitalAppData.chars = nil
	check(ns.Fit(cap) == nil, "no points without the app's weights")
end
check(c.talents and #c.talents == 3 and c.talents[2].n == "Holy" and c.talents[2].p == 21 and #c.talents[2].t == 2, "talent trees and talents taken")
check(c.freeTalents == 3, "unspent talent points")
check(c.stats and c.stats.int == 54 and c.stats.armor == 320 and c.stats.ap == 54, "stats")
-- Forever's trait-based talents, when the classic functions are absent.
do
	local tabs = GetNumTalentTabs
	GetNumTalentTabs = nil
	C_ClassTalents = { GetActiveConfigID = function() return 7 end }
	C_Traits = {
		GetConfigInfo = function() return { treeIDs = { 900 } } end,
		GetTreeCurrencyInfo = function() return { { quantity = 2 } } end,
		GetTreeNodes = function() return { 1, 2, 3 } end,
		GetNodeInfo = function(_, id)
			return ({ { activeRank = 3, maxRanks = 5, activeEntry = { entryID = 11 }, subTreeID = 41 },
				{ activeRank = 0, maxRanks = 1 },
				{ activeRank = 1, maxRanks = 1, activeEntry = { entryID = 13 }, subTreeID = 42 } })[id]
		end,
		GetEntryInfo = function(_, e) return { definitionID = e * 10 } end,
		GetDefinitionInfo = function(d) return { overrideName = "Def" .. d } end,
		GetSubTreeInfo = function(_, id) return { name = id == 41 and "Holy" or "Shadow" } end,
	}
	ns.CaptureTalents()
	check(#c.talents == 2 and c.talents[1].n == "Holy" and c.talents[1].p == 3 and c.talents[1].t[1].n == "Def110", "talents from the trait system")
	check(c.freeTalents == 2, "unspent points from the trait currency")
	-- Forever: one tree, the Classic trees as named groups of it, in the
	-- game's order whatever order the nodes come in.
	C_Traits.GetTreeNodes = function() return { 1, 2, 3, 4 } end
	C_Traits.GetNodeInfo = function(_, id)
		return ({ { activeRank = 5, maxRanks = 5, activeEntry = { entryID = 11 }, groupIDs = { 302 } },
			{ activeRank = 0, maxRanks = 1, groupIDs = { 301 } },
			{ activeRank = 2, maxRanks = 3, activeEntry = { entryID = 13 }, groupIDs = { 999, 301 } },
			{ activeRank = 3, maxRanks = 3, activeEntry = { entryID = 14 }, groupIDs = { 302 } } })[id]
	end
	C_Traits.GetGroupDisplayInfoByTreeID = function()
		return { { groupID = 301, orderIndex = 1, displayName = "Balance" }, { groupID = 302, orderIndex = 2, displayName = "Feral Combat" },
			{ groupID = 303, orderIndex = 3, displayName = "Restoration" } }
	end
	ns.CaptureTalents()
	check(#c.talents == 2 and c.talents[1].n == "Balance" and c.talents[1].p == 2 and c.talents[2].n == "Feral Combat" and c.talents[2].p == 8,
		"Forever's trees from the talent groups, named and in order")
	check(c.talents[1].o == nil, "no ordering key left in the saved data")
	check(ns.TalentShape():find("groups Balance/Feral Combat/Restoration", 1, true) ~= nil, "the self-test names the groups")
	GetNumTalentTabs, C_ClassTalents, C_Traits = tabs, nil, nil
	ns.CaptureTalents()
end
local id, enchant, gems = ns.ParseItemLink("|cff1eff00|Hitem:4368:15:7909::::::38::::::|h[Goggles]|h|r")
check(id == 4368 and enchant == 15 and #gems == 1 and gems[1] == 7909, "enchant and gems from the link")
check(AzerothCapitalDB.items[4368] == nil or AzerothCapitalDB.items[4368].e == "INVTYPE_HEAD", "item facts carry the slot")

-- Values the client keeps secret (during an encounter) are left alone.
do
	local secretText = "A buyer has been found for your auction of Linen Cloth."
	issecretvalue = function(v) return v == secretText or v == 77777 end
	check(ns.Auctions.MessageKind(secretText) == nil, "a secret game message is not read")
	check(ns.Auctions.MessageKind("A buyer has been found for your auction of Wool Cloth.") == "s", "a message that is not secret still is")
	local power = UnitAttackPower
	UnitAttackPower = function() return 77777, 4, 0 end
	ns.CaptureStats()
	local st = ns.Char().stats
	check(st.ap == nil and st.str ~= nil, "a secret attack power is not added up or kept")
	UnitAttackPower, issecretvalue = power, nil
	ns.CaptureStats()
	check(ns.Char().stats.ap == 54, "attack power read again once it is not secret")
	-- A game list not laid out yet (no view): its rows are not asked for.
	local box = mock.scrollBox()
	box:SetRows({ {}, {} })
	local seen = 0
	check(ns.Native.EachRow(box, function() seen = seen + 1 end) and seen == 2, "rows of a list laid out")
	box.view = nil
	check(ns.Native.EachRow(box, function() seen = seen + 1 end) == false and seen == 2, "a list with no view yet is left alone")
	-- A row without data (the game's table builder has not filled it yet):
	-- the painter still runs on it, so a reused row loses its label; a
	-- painter's true value never stops the game's loop; an error on one row
	-- leaves the others and is recorded once, under this version.
	box.view = {}
	box:SetRows({ { a = 1 }, { a = 2 }, { a = 3 } })
	box.rows[2].data = nil
	local got = {}
	check(ns.Native.EachRow(box, function(_, data)
		got[#got + 1] = data and tostring(data.a) or "none"
		return true
	end) and table.concat(got, ",") == "1,none,3", "every row, the one without data too, whatever the painter returns: " .. table.concat(got, ","))
	local savedErrors = AzerothCapitalDB.errors
	AzerothCapitalDB.errors = {}
	local n = 0
	check(ns.Native.EachRow(box, function()
		n = n + 1
		if n == 2 then error("row painter") end
	end) and n == 3, "an error on one row leaves the others: " .. n)
	check(#AzerothCapitalDB.errors == 1 and AzerothCapitalDB.errors[1].m:find("row painter", 1, true) ~= nil and AzerothCapitalDB.errors[1].v == ns.version, "and is recorded, with this version")
	-- The game's own loop failing (a list mid-change): caught, said false.
	local broken = mock.scrollBox()
	broken.ForEachFrame = function() error("ScrollBox.lua:612: attempt to index a nil value") end
	check(ns.Native.EachRow(broken, function() end) == false and #AzerothCapitalDB.errors == 2, "the game's loop failing is caught and recorded, never raised")
	AzerothCapitalDB.errors = savedErrors
end

-- Self-test and the error log.
check(AzerothCapitalDB.selftest ~= nil and AzerothCapitalDB.selftest.b == "dev", "self-test ran by itself at login, with the addon's build")
check(#ns.MissingFiles() == 0 and AzerothCapitalDB.selftest.r[1].ok, "every file of the addon loaded")
mock.printed = {}
local stOk, stTotal = ns.Selftest()
check(stTotal >= 10 and stOk >= 1 and AzerothCapitalDB.selftest.total == stTotal, "self-test saved: " .. stOk .. "/" .. stTotal)
do
	-- The report in a window to read and copy; one line in chat.
	local w = AzerothCapitalSelftestWindow
	check(#mock.printed == 1 and mock.printed[1]:find("su " .. stTotal .. " a posto", 1, true) ~= nil, "one line in chat: " .. tostring(mock.printed[1]))
	check(w and w:IsShown() and w.text:find("OK  File dell'addon", 1, true) ~= nil and w.text:find("client 1.60.1", 1, true) ~= nil, "the window shows the results and the notes")
	check(w.edit:GetText() == w.text and not w.text:find("|c", 1, true), "plain text, ready to copy")
	w.edit.OnTextChanged(w.edit, true)
	w.edit:SetText("typed")
	w.edit.OnTextChanged(w.edit, true)
	check(w.edit:GetText() == w.text, "typing into it puts the report back")
	check(ns.Command and true, "commands loaded")
	mock.printed = {}
	ns.Command("log")
	check(#mock.printed == 1 and w:IsShown(), "/ac log opens the same window")
end
do
	-- A file the game did not load (added by an update, before a restart).
	local saved = ns.Auctionator
	ns.Auctionator = nil
	ns.Selftest(true)
	local r = AzerothCapitalDB.selftest.r[1]
	check(not r.ok and r.x:find("Auctionator.lua", 1, true) ~= nil, "a file not loaded is named, with what to do: " .. tostring(r.x))
	ns.Auctionator = saved
	ns.Selftest(true)
end
local function boomer() error("boom") end
ns.Safe(boomer)
ns.Safe(boomer)
local boom
for _, e in ipairs(AzerothCapitalDB.errors) do if e.m:find("boom", 1, true) then boom = e end end
check(boom and boom.n == 2, "errors kept once, counted")
do
	local w = ns.SelftestWindow()
	check(w.text:find("2 volte", 1, true) ~= nil and w.text:find("boom", 1, true) ~= nil and w.clear:IsEnabled(), "the window lists the errors, with how many times")
	local saved = AzerothCapitalDB.errors
	w.clear:Click()
	check(#AzerothCapitalDB.errors == 0 and w.text:find("nessuno", 1, true) ~= nil and not w.clear:IsEnabled(), "the errors can be cleared from the window")
	AzerothCapitalDB.errors = saved
end
do
	-- Errors an older version recorded (its causes may be fixed): one line,
	-- not listed; this version's are. The same error again under this
	-- version is a line of its own, never counted on the old one.
	local saved = AzerothCapitalDB.errors
	local old = "ScrollBox.lua:595: attempt to index a nil value"
	AzerothCapitalDB.errors = {
		{ at = mock.now - 86400, m = old, n = 543, v = "0.9.0" },
		{ at = mock.now - 3600, m = "Old.lua:1: gone", n = 2, v = "0.9.8" },
	}
	ns.RecordError(old)
	local e = AzerothCapitalDB.errors
	check(#e == 3 and e[1].n == 543 and e[3].m == old and e[3].v == ns.version and e[3].n == 1, "this version's error is its own line: " .. #e)
	local current, older = ns.CurrentErrors()
	check(#current == 1 and older == 2, "one of this version, two older")
	local w = ns.SelftestWindow()
	check(w.text:find("Errori registrati: 1", 1, true) ~= nil and w.text:find("2 errori di versioni precedenti (non elencati; «Svuota gli errori» li cancella).", 1, true) ~= nil,
		"the window lists this version's and counts the older ones in one line: " .. w.text:sub(-300))
	check(w.text:find("543 volte", 1, true) == nil and w.text:find("Old.lua", 1, true) == nil and w.text:find("addon 0.9.0", 1, true) == nil, "the older ones are not listed")
	-- Only older ones: none of this version, the line, the button clears them.
	AzerothCapitalDB.errors = { { at = mock.now - 86400, m = old, n = 543, v = "0.9.0" } }
	mock.printed = {}
	ns.Selftest()
	check(mock.printed[1] and mock.printed[1]:find("errori registrati", 1, true) == nil, "the chat line counts this version's errors only: " .. tostring(mock.printed[1]))
	w = AzerothCapitalSelftestWindow
	check(w.text:find("Errori registrati: nessuno.", 1, true) ~= nil and w.text:find("1 errore di una versione precedente (non elencato; «Svuota gli errori» lo cancella).", 1, true) ~= nil and w.clear:IsEnabled(),
		"none of this version, the older one counted, and it can be cleared: " .. w.text:sub(-200))
	ns.SetLanguage("en")
	local report = ns.SelftestReport()
	check(report[#report - 2] == "1 error from an earlier version (not listed; «Clear the errors» removes it).", "in English: " .. tostring(report[#report - 2]))
	check(report[#report] == "Problems? /ac feedback · Discord: https://discord.gg/Mbw7CKqhy", "the report ends with where to send it: " .. report[#report])
	ns.SetLanguage("it")
	w.clear:Click()
	check(#AzerothCapitalDB.errors == 0 and w.text:find("versione precedente", 1, true) == nil, "«Svuota gli errori» clears them with the rest")
	AzerothCapitalDB.errors = saved
end
for _, e in ipairs(AzerothCapitalDB.errors) do if e ~= boom then io.stderr:write("recorded error: " .. e.m .. "\n") end end
AzerothCapitalDB.errors = nil

-- A raid night, for the app: two potions drunk inside a raid instance and
-- one handed over in a trade (a move, not a use); the stack goes after.
do
	-- (A minute on: the windows the tests above closed are well shut.)
	local before = mock.now
	mock.now = mock.now + 60
	mock.itemInfo[13444] = { "Major Mana Potion", 1, 59, 49, 5, 1000, 0, 1, 0 }
	mock.cachedItems[13444] = true
	local bag = mock.containers[0]
	local stack = { itemID = 13444, stackCount = 5 }
	bag[#bag + 1] = stack
	mock.fire("BAG_UPDATE_DELAYED")
	mock.instance = { "Molten Core", "raid", 409 }
	mock.fire("PLAYER_ENTERING_WORLD")
	stack.stackCount = 3
	mock.fire("BAG_UPDATE_DELAYED")
	mock.fire("TRADE_SHOW")
	stack.stackCount = 2
	mock.fire("BAG_UPDATE_DELAYED")
	mock.fire("TRADE_CLOSED")
	mock.instance = nil
	mock.fire("PLAYER_ENTERING_WORLD")
	table.remove(bag)
	mock.now = before
	mock.fire("BAG_UPDATE_DELAYED")
	local raid = AzerothCapitalDB.characters[mock.player.guid].raid
	check(raid and #raid == 1 and raid[1].u[13444] == 2 and raid[1].r[409] == "Molten Core", "a raid night: two potions used, the traded one not")
end

-- What the game says of a piece of gear, for the app: its tooltip data
-- says it cannot be disenchanted, kept with the client build.
do
	local WAND = 990601
	mock.itemInfo[WAND] = { "Demo Recluse's Wand", 2, 20, 15, 1, 500, 2, 19, 2, "INVTYPE_RANGEDRIGHT" }
	mock.cachedItems[WAND] = true
	ITEM_DISENCHANT_NOT_DISENCHANTABLE = "Cannot be disenchanted"
	local tooltipInfo = C_TooltipInfo
	C_TooltipInfo = { GetItemByID = function(id) return { lines = { { leftText = "Demo Recluse's Wand" }, id == WAND and { leftText = "Cannot be disenchanted" } or nil } } end }
	check(ns.Disenchant.Checked(WAND) and AzerothCapitalDB.noDisenchant[WAND] == "1.60.1.71309", "the game's word, with the client build it was read under")
	C_TooltipInfo, ITEM_DISENCHANT_NOT_DISENCHANTABLE = tooltipInfo, nil
end

-- SavedVariables output for the cross-language contract test.
os.execute("mkdir -p out")
-- The install's random number and secret (Share.lua): fixed ones here.
check(#AzerothCapitalDB.share.id == 22 and #AzerothCapitalDB.share.key == 43, "the install's number and secret in the save")
AzerothCapitalDB.share.id, AzerothCapitalDB.share.key = "Demo0000000000000Card0", "DemoSecret00000000000000000000000000Harness"
local f = assert(io.open("out/AzerothCapital.lua", "w"))
f:write(mock.serialize("AzerothCapitalDB", AzerothCapitalDB))
f:close()

io.write(string.format("addon tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
