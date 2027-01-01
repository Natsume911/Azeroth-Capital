-- Farming sessions measured by the addon (Sessions.lua), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_sessions.lua
--
-- A scripted session on the simulated client (no loot source GUIDs, as on
-- Forever): kills from PARTY_KILL and from corpses looted (under the mouse,
-- targeted), a corpse opened twice, a secret GUID, coins, a gap over three
-- minutes, time away from the keyboard, a herb, a cast of the fishing line,
-- XP and a level, a repair, then a change of zone: the record, its active
-- time and its line in chat (Italian and English); the same GUID never
-- counted twice; area loot and skinning where the client names the
-- sources; containers, short sessions, the end after 10 minutes, logout,
-- the caps; nothing recorded inside an instance or under the game's
-- restrictions (said in the self-test), off on a client without the loot
-- window's functions; /ac farm and the creature's tooltip with and without
-- the player's own pace. It also writes out/farm_sessions.lua, which must
-- match fixtures/farm_sessions.lua (the engine's tests read it).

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
local function joined(lines) return table.concat(lines or {}, " / ") end

local mock = dofile("wow_mock.lua")
local postCalls = {}
TooltipDataProcessor.AddTooltipPostCall = function(kind, fn)
	postCalls[kind] = postCalls[kind] or {}
	table.insert(postCalls[kind], fn)
	mock.tooltipHooks[#mock.tooltipHooks + 1] = fn
end
-- The world catalogue's pack, loadable on demand (as test_world.lua).
C_AddOns.GetAddOnInfo = function(name)
	if name ~= "AzerothCapital_World" then return nil, nil, nil, false, "MISSING" end
	return name, "Azeroth Capital - World", "", true, "DEMAND_LOADED"
end
C_AddOns.LoadAddOn = function(name)
	if name ~= "AzerothCapital_World" then return false, "MISSING" end
	dofile("world_fixture.lua")
	return true
end
local inside, restrictions = false, {}
function IsInInstance() return inside, inside and "party" or "none" end
Enum.AddOnRestrictionType = { Combat = 0, Encounter = 1, Map = 4 }
C_RestrictedActions = { IsAddOnRestrictionActive = function(kind) return restrictions[kind] == true end }
-- The client's names of the gathering spells.
local SPELLS = { [2366] = "Raccolta di erbe", [2368] = "Raccolta di erbe", [2575] = "Estrazione", [8613] = "Scuoiatura", [3365] = "Apertura", [133] = "Palla di fuoco" }
C_Spell = { GetSpellName = function(id) return SPELLS[id] end }
local NAMES = { [1429] = "Elwynn Forest", [1436] = "Westfall" }
C_Map.GetMapInfo = function(id) return { mapID = id, name = NAMES[id] or "?", parentMapID = 0 } end
-- Forever has no GetLootSourceInfo: the GUIDs come from the units.
local sourceInfo = GetLootSourceInfo
GetLootSourceInfo = nil

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
local F, W = ns.Farming, ns.World
-- The end of a session is said in the news feed: the lines said since
-- `farmSaid` (the feed's session list).
local farmSaid = 0
local function farmLines()
	local out = {}
	for i = farmSaid + 1, #ns.News.session do
		if ns.News.session[i].kind == "farm" then out[#out + 1] = ns.News.session[i].text end
	end
	return out
end

local FANG, PEACEBLOOM, FISH, HIDE = 990502, 2447, 765, 990505
mock.itemInfo[FANG] = { "Demo Fang", 0, 5, 0, 20, 25, 15, 0, 0 }
mock.itemInfo[HIDE] = { "Demo Hide", 1, 5, 0, 20, 10, 7, 6, 0 }
mock.cachedItems[FANG], mock.cachedItems[HIDE] = true, true
local ME = mock.player.guid
local function wolf(n) return string.format("Creature-0-1-0-1-990701-%04X", n) end

-- One loot window: `slots` ({ item, n } or { money = copper }), taken
-- whole, closed.
local function loot(slots, opts)
	opts = opts or {}
	mock.loot = {}
	for _, s in ipairs(slots) do
		if s.money then
			mock.loot[#mock.loot + 1] = { money = true, sources = s.sources }
		else
			mock.loot[#mock.loot + 1] = { link = mock.link(s.item), quantity = s.n or 1, sources = s.sources }
		end
	end
	mock.fire("LOOT_OPENED", false, opts.fromItem or false)
	for i, s in ipairs(slots) do
		if not opts.leave then
			if s.money then
				mock.player.money = mock.player.money + s.money
				mock.fire("PLAYER_MONEY")
			end
			mock.fire("LOOT_SLOT_CLEARED", i)
		end
	end
	mock.fire("LOOT_CLOSED")
	mock.loot = {}
end
local function at(t) mock.now = t end
local function units(mouseover, target)
	mock.units = {}
	if mouseover then mock.units.mouseover = { guid = mouseover, dead = true } end
	if target then mock.units.target = { guid = target, dead = true } end
end
local function farm() return AzerothCapitalDB.characters[ME].farm end

-- ------------------------------------------------------ before any session

do
	check(F.on, "on at login: " .. tostring(F.why))
	local row = F.SelftestRow()
	check(row.ok and row.x == "registra da sé: nessuna sessione ancora (uccidi, raccogli o pesca nel mondo aperto)", "the self-test before any session: " .. tostring(row.x))
	-- (The items the login asked the client for have come.)
	local login = mock.now
	at(login + 6)
	mock.printed = {}
	ns.Command("farm")
	local text = table.concat(mock.printed, "\n")
	check(has(text, "Demo Wolf (liv. 36–38)") and has(text, "· farma qui 10 minuti e ti dico quanto rende") and not has(text, "ritmo non misurato"), "/ac farm without a pace: what to do for one, in plain words: " .. text)
	check(has(text, "l'oro all'ora è un conto, non una misura: uccidi, raccogli o pesca almeno 10 minuti e la sessione si registra da sola, poi vale il tuo ritmo"), "and how it comes: " .. text)
	check(has(text, "a 60 uccisioni l'ora: circa 4g 89s (da 3g 26s a 7g 33s)"), "gold an hour as arithmetic, with its range: " .. text)
	check(not has(text, "il tuo ritmo qui"), "no pace said")
	at(login)
end

-- --------------------------------------------------------- the session

local T0 = mock.now
do
	mock.player.xp, mock.player.xpMax = 1000, 2000
	-- Wolf A: killed (PARTY_KILL), then looted from under the mouse.
	at(T0)
	mock.fire("PARTY_KILL", ME, wolf(1))
	check(F.cur and F.cur.m == 1429 and F.cur.src.c990701.n == 1, "a kill starts the session")
	units(wolf(1))
	loot({ { item = FANG }, { money = 80 } })
	check(F.cur.src.c990701.n == 1, "its corpse is the same kill")
	check(F.cur.c == 80 and F.cur.src.c990701.c == 80 and F.cur.src.c990701.i[FANG] == 1, "its coins and fang")
	-- A kill of another player's: not the player's.
	mock.fire("PARTY_KILL", "Player-1403-0BADBEEF", wolf(99))
	check(F.cur.src.c990701.n == 1, "someone else's kill is not counted")
	-- Wolf B: looted only, the dead target; opened again with nothing new.
	at(T0 + 40)
	units(nil, wolf(2))
	loot({ { item = FANG, n = 2 } })
	at(T0 + 45)
	loot({ { item = FANG } }, { leave = true })
	check(F.cur.src.c990701.n == 2 and F.cur.src.c990701.i[FANG] == 3, "a corpse opened twice is one kill: " .. F.cur.src.c990701.n)
	mock.player.xp = 1500
	mock.fire("PLAYER_XP_UPDATE", "player")
	-- Five minutes later: a kill the game keeps secret, then its corpse.
	at(T0 + 345)
	issecretvalue = function(v) return v == wolf(3) end
	mock.fire("PARTY_KILL", ME, wolf(3))
	issecretvalue = nil
	check(F.secret == 1 and F.cur.src.c990701.n == 2, "a secret GUID is left out")
	units(wolf(3))
	loot({ { item = FANG } })
	check(F.cur.src.c990701.n == 3, "its corpse counts it")
	-- Away from the keyboard, then a herb.
	at(T0 + 405)
	mock.player.afk = true
	mock.fire("PLAYER_FLAGS_CHANGED", "player")
	mock.player.afk = false
	at(T0 + 504)
	units()
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-1", 2366)
	at(T0 + 505)
	loot({ { item = PEACEBLOOM, n = 3 } })
	check(F.cur.src.h2447 and F.cur.src.h2447.n == 1 and F.cur.src.h2447.i[PEACEBLOOM] == 3, "a herb by the item it gave most of")
	-- A cast of the fishing line.
	at(T0 + 565)
	mock.fishing = true
	loot({ { item = FISH } })
	mock.fishing = false
	check(F.cur.src.f1429 and F.cur.src.f1429.n == 1, "fishing by zone")
	-- A repair at a merchant during the session.
	at(T0 + 600)
	mock.repairCost = 500
	mock.fire("MERCHANT_SHOW")
	mock.repairCost = 0
	mock.fire("MERCHANT_UPDATE")
	mock.fire("MERCHANT_CLOSED")
	check(F.cur.r == 500, "the repair paid")
	-- A level, then twenty wolves a minute apart.
	mock.player.xp = 200
	mock.fire("PLAYER_XP_UPDATE", "player")
	check(F.cur.x == 1200, "XP across a level: " .. F.cur.x)
	for i = 1, 20 do
		at(T0 + 600 + i * 60)
		units(nil, wolf(10 + i))
		loot({ { item = FANG } })
	end
	-- A spell that is no gathering, then a corpse: a kill.
	check(F.SpellKind(133) == nil and F.SpellKind(2366) == "herb" and F.SpellKind(2368) == "herb" and F.SpellKind(999999) == nil, "the gathering spells")
	SPELLS[424242] = "Scuoiatura"
	check(F.SpellKind(424242) == "skin", "a rank the table lacks, by its name")
	-- The zone changes: the session ends, its line said (in the news feed).
	mock.printed = {}
	farmSaid = #ns.News.session
	mock.position = { map = 1436, x = 0.5, y = 0.5, name = "Westfall" }
	mock.fire("ZONE_CHANGED_NEW_AREA")
	check(F.cur == nil, "a change of zone ends it")
end

local rec = farm() and farm().s[1]
do
	check(rec ~= nil and #farm().s == 1, "the session is kept")
	-- Gaps 0, 40, 5, 0 (wolf A twice, B, B again), 60, 95 and 19 × 60: the
	-- five minutes and the time away left out; plus the first event's share
	-- (1,340 over 26 gaps).
	check(rec.s == 1392 and rec.at == T0 and rec.e == T0 + 1800, "active time: " .. tostring(rec.s))
	check(rec.m == 1429 and rec.k == 23 and rec.c == 80 and rec.x == 1200 and rec.r == 500, "kills, coins, XP, repair")
	check(rec.l == mock.player.level and rec.g == nil, "the character's level, alone: " .. tostring(rec.l))
	check(rec.src.c990701 == "23;80;990502:24" and rec.src.h2447 == "1;0;2447:3" and rec.src.f1429 == "1;0;765:1", "by source: " .. tostring(rec.src.c990701))
	local t = F.DecodeTotal(farm().t.c990701)
	check(t and t.n == 23 and t.t == 1392 and t.k == 1 and t.c == 80 and t.at == T0 + 1800 and t.i[FANG] == 24, "the wolf's totals")
	-- The line: merchants' prices (no scan): 24 fangs at 25c, 3 Peacebloom
	-- at 5c, a Silverleaf at 4c, 80c of coins.
	local lines = farmLines()
	local text = table.concat(lines, "\n")
	local value = 24 * 25 + 3 * 5 + 4 + 80
	local hour = math.floor(value * 3600 / 1392 + 0.5)
	check(has(text, string.format("Sessione a Elwynn Forest: 23 min, 23 uccisioni, 1 raccolta, 1 lancio, bottino ~%s ai prezzi dei mercanti (~%s l'ora)", ns.Coins(value), ns.Coins(hour))), "the line: " .. text)
	check(#lines == 1 and #mock.printed == 0, "said once, in the news, not in chat")
	check(F.LineText(rec, "en") == string.format("Session in Elwynn Forest: 23 min, 23 kills, 1 gathering, 1 cast, loot ~%s at merchants' prices (~%s an hour)", ns.Coins(value), ns.Coins(hour)), "in English: " .. F.LineText(rec, "en"))
	-- At this house's prices: a scan sells the fang at 2s, 40 a day: 10 at
	-- auction (1s 82c each), 14 at the merchant.
	local MARKET = ns.Scan.Market()
	local today = math.floor(mock.now / 86400)
	AzerothCapitalDB.scan = { at = mock.now - 60, market = MARKET, listings = 10, items = { [FANG] = { 200, 10, 10, 200, { 200, 10 } } } }
	-- (188 hours watched and the four of History.lua's starting figure:
	-- eight days of 40.)
	local hours = { [today] = 20 }
	for d = today - 7, today - 1 do hours[d] = 24 end
	AzerothCapitalDB.history = { [MARKET] = { day = today, hours = hours, items = { [FANG] = string.format("%d:%d:%d:%d:%d", today, 200, 200, 10, 40 * 8) } } }
	local priced = 10 * 182 + 14 * 25 + 3 * 5 + 4 + 80
	check(has(F.LineText(rec), string.format("bottino ~%s ai prezzi di oggi (~%s l'ora)", ns.Coins(priced), ns.Coins(math.floor(priced * 3600 / 1392 + 0.5)))), "at today's prices, the market's cap: " .. F.LineText(rec))
	AzerothCapitalDB.scan, AzerothCapitalDB.history = nil, nil
	local row = F.SelftestRow()
	check(row.ok and row.x == "registra da sé: 1 sessioni tenute, ritmo misurato su 3 fonti", "the self-test: " .. tostring(row.x))
end

-- ------------------------------------------- /ac farm and the tooltip

do
	mock.position = { map = 1429, x = 0.4125, y = 0.655, name = "Elwynn Forest" }
	W.cache = {}
	mock.printed = {}
	ns.Command("farm")
	local text = table.concat(mock.printed, "\n")
	-- 23 kills and all the session's loot over its 1,392 s: 24 fangs,
	-- 3 Peacebloom, a Silverleaf and 80c, weighed with 30 windows of the
	-- catalogue's for the same session: 8s 15c a wolf, 8c for the herb.
	local own = W.OwnPace("c990701")
	local mine = 24 * 25 + 3 * 5 + 4 + 80
	check(own and own.n == 23 and own.t == 1392 and own.k == 1 and own.own == math.floor(mine / 23 + 0.5), "the spot's own loot: " .. tostring(own and own.own))
	check(own.per_kill == math.floor((23 * own.own + 30 * (815 + 8 / 23)) / 53 + 0.5) and own.hour == math.floor(own.per_kill * 23 * 3600 / 1392 + 0.5), "its worth and its hour: " .. tostring(own.per_kill))
	local hour = ns.Coins(own.hour)
	check(has(text, "Demo Wolf (liv. 36–38) · Elwynn Forest 40.0, 60.0 · circa 8s 15c a uccisione (su 50 uccisioni)|cffd9b866 · il tuo ritmo qui: 59 uccisioni l'ora, su 1 sessione: circa " .. hour .. " l'ora|r"), "/ac farm says the pace and gold an hour: " .. text)
	-- One herb in a wolves' session is no spot: its minutes are the wolves'.
	check(W.OwnPace("o990801") == nil, "a herb picked on the way is no spot of its own")
	check(has(text, "Demo Herb Node · Elwynn Forest 50.0, 50.0 · circa 8c a raccolta (su 40 raccolte)|cff888888 · al tuo ritmo in altri posti (3 raccolte l'ora): circa 21c l'ora · raccogli qui 10 minuti"), "the node at the pace elsewhere: " .. text)
	check(has(text, "Demo Ogre (liv. 39–40)") and has(text, "su 20 uccisioni)|cff888888 · al tuo ritmo in altri posti (59 uccisioni l'ora): circa 14g 87s l'ora · farma qui 10 minuti e ti dico quanto rende|r"), "a spot never farmed: the pace elsewhere, and what to do for its own figure")
	check(has(text, "l'oro all'ora viene dal tuo ritmo, misurato da solo nelle tue sessioni (almeno 10 minuti attivi)"), "the note: " .. text)
	-- The creature's tooltip.
	local t = mock.newTooltip()
	for _, fn in ipairs(postCalls[2] or {}) do fn(t, { guid = wolf(500) }) end
	check(joined(t.lines) == "Vale circa 8s 15c a uccisione (su 50 uccisioni) (tu: 23 uccisioni)", "the tooltip: " .. joined(t.lines))
	ns.SetLanguage("en")
	W.cache = {}
	t = mock.newTooltip()
	for _, fn in ipairs(postCalls[2] or {}) do fn(t, { guid = wolf(500) }) end
	check(joined(t.lines) == "Worth about 8s 15c a kill (from 50 kills) (you: 23 kills)", "in English: " .. joined(t.lines))
	mock.printed = {}
	ns.Command("farm")
	check(has(table.concat(mock.printed, "\n"), "your pace here: 59 kills an hour, from 1 session: about " .. hour .. " an hour"), "/ac farm in English: " .. table.concat(mock.printed, "\n"))
	ns.SetLanguage("it")
end

-- ----------------------------------------- what is never recorded

do
	local before = #farm().s
	-- Inside an instance, under a restriction: nothing.
	inside = true
	at(mock.now + 3600)
	units(wolf(600))
	loot({ { item = FANG } })
	mock.fire("PARTY_KILL", ME, wolf(601))
	check(F.cur == nil and F.skipped == 1, "inside an instance: nothing")
	check(has(F.SelftestRow().x, "in pausa qui: il gioco limita gli addon (instance), niente viene registrato"), "said in the self-test: " .. F.SelftestRow().x)
	inside = false
	restrictions[1] = true
	loot({ { item = FANG } })
	check(F.cur == nil and F.skipped == 2 and has(F.SelftestRow().x, "(Encounter)"), "under the game's restrictions: nothing")
	restrictions[1] = nil
	-- Combat's own restriction does not stop it (secret values are left out one by one).
	restrictions[0] = true
	units(wolf(602))
	loot({ { item = FANG } })
	check(F.cur ~= nil and F.cur.src.c990701.n == 1, "in combat: recorded")
	restrictions[0] = nil
	-- A container from the bags: its item was loot already.
	loot({ { item = FANG } }, { fromItem = true })
	check(F.cur.src.c990701.n == 1 and not F.cur.src.c0, "a container: nothing")
	-- Too short to keep.
	mock.printed = {}
	farmSaid = #ns.News.session
	F.Close("idle")
	check(#farm().s == before and #mock.printed == 0 and #farmLines() == 0, "a session under a minute is not kept")
	-- Ten minutes without an event: over (the ticker asks).
	at(mock.now + 10)
	units(wolf(603))
	loot({ { item = FANG } })
	for i = 1, 3 do
		at(mock.now + 60)
		units(wolf(603 + i))
		loot({ { item = FANG } })
	end
	at(mock.now + 600)
	check(F.Tick() == nil and F.cur ~= nil, "ten minutes: not yet")
	at(mock.now + 1)
	mock.printed = {}
	farmSaid = #ns.News.session
	local r = F.Tick()
	check(r and F.cur == nil and #farm().s == before + 1 and r.k == 4 and r.s == 240, "past ten minutes it ends: " .. tostring(r and r.k))
	check(#mock.printed == 0 and #farmLines() == 0, "under five active minutes: no line")
	-- The repair at the next merchant after it.
	mock.repairCost = 300
	mock.fire("MERCHANT_SHOW")
	mock.repairCost = 100
	mock.fire("UPDATE_INVENTORY_DURABILITY")
	mock.fire("MERCHANT_CLOSED")
	check(farm().s[#farm().s].r == 200, "the next repair after the session is its")
	mock.repairCost = 0
	mock.fire("MERCHANT_SHOW")
	mock.repairCost = 0
	mock.fire("MERCHANT_CLOSED")
	-- Logout ends it, without a line.
	at(mock.now + 3600)
	for i = 1, 7 do
		at(mock.now + 60)
		units(wolf(700 + i))
		loot({ { item = FANG } })
	end
	mock.printed = {}
	farmSaid = #ns.News.session
	mock.fire("PLAYER_LOGOUT")
	check(F.cur == nil and #farm().s == before + 2 and #mock.printed == 0 and #farmLines() == 0, "logout ends it, quietly")
	-- The line can be turned off (Options).
	check(ns.Options.State("farmLine") == true, "the line is on by default")
	ns.Options.Toggle("farmLine")
	check(AzerothCapitalDB.settings.farmLine == false and not ns.Options.State("farmLine"), "the option turns it off")
	at(mock.now + 3600)
	for i = 1, 8 do
		at(mock.now + 60)
		units(wolf(800 + i))
		loot({ { item = FANG } })
	end
	mock.printed = {}
	farmSaid = #ns.News.session
	mock.position = { map = 1436, x = 0.5, y = 0.5, name = "Westfall" }
	mock.fire("ZONE_CHANGED_NEW_AREA")
	check(#farm().s == before + 3 and #mock.printed == 0 and #farmLines() == 0, "off: the session is kept, nothing said")
	ns.Options.Toggle("farmLine")
	check(AzerothCapitalDB.settings.farmLine == nil, "and on again")
	mock.position = { map = 1429, x = 0.4125, y = 0.655, name = "Elwynn Forest" }
end

-- ------------------------------------- where the client names the sources

do
	GetLootSourceInfo = sourceInfo
	at(mock.now + 3600)
	units()
	-- Area loot: two wolves in one window, each slot its own.
	loot({ { item = FANG, sources = { wolf(900) } }, { item = HIDE, sources = { wolf(901) } }, { money = 30, sources = { wolf(900), wolf(901) } } })
	check(F.cur.src.c990701.n == 2 and F.cur.src.c990701.i[FANG] == 1 and F.cur.src.c990701.i[HIDE] == 1 and F.cur.c == 30, "area loot: two kills")
	mock.fire("PARTY_KILL", ME, wolf(900))
	check(F.cur.src.c990701.n == 2, "a kill already looted is not counted again")
	-- A herb whose node the client names.
	at(mock.now + 30)
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-2", 2366)
	loot({ { item = PEACEBLOOM, n = 2, sources = { "GameObject-0-1-0-1-990801-0000" } } })
	check(F.cur.src.o990801 and F.cur.src.o990801.n == 1, "the node by its object")
	-- Skinning a wolf.
	at(mock.now + 30)
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-3", 8613)
	loot({ { item = HIDE, n = 2, sources = { wolf(900) } } })
	check(F.cur.src.s990701 and F.cur.src.s990701.n == 1 and F.cur.src.s990701.i[HIDE] == 2, "skinning by the creature")
	check(F.cur.src.c990701.n == 2, "a skinning is no kill")
	-- A chest opened: no kill.
	at(mock.now + 30)
	loot({ { item = FANG, sources = { "GameObject-0-1-0-1-424242-0000" } } })
	check(F.cur.src.x0 and F.cur.src.x0.n == 1 and F.cur.src.c990701.n == 2, "another thing opened: no kill")
	-- A corpse the client cannot tell: a creature not told.
	GetLootSourceInfo = nil
	at(mock.now + 30)
	loot({ { item = FANG, n = 4 } }, { leave = true })
	check(F.cur.src.c0 and F.cur.src.c0.n == 1, "an unknown corpse: a kill")
	at(mock.now + 5)
	loot({ { item = FANG, n = 4 } })
	check(F.cur.src.c0.n == 1, "the same corpse opened again with what was left: one kill")
	F.Close("idle")
end

-- ------------------------------------------------ now, alone or in a group

do
	GetLootSourceInfo = nil
	check(F.Now() == nil, "no session under way: nothing of now")
	at(mock.now + 3600)
	local from = mock.now
	units(wolf(950))
	loot({ { item = FANG }, { money = 100 } })
	for i = 1, 12 do
		at(from + i * 60)
		units(wolf(950 + i))
		loot({ { item = FANG }, { money = 100 } })
	end
	local now = F.Now()
	check(now and now.zone == "Elwynn Forest" and now.minutes == 13 and now.kills == 13 and now.gold == 13 * 125, "the session under way: " .. (now and string.format("%s %s %s %s", tostring(now.zone), now.minutes, now.kills, now.gold) or "nil"))
	check(now and now.hour == math.floor(13 * 125 * 60 / 13 + 0.5), "its gold an hour, all its loot over its minutes: " .. tostring(now and now.hour))
	check(now and now.best == nil, "no other spot measured: no best to compare with")
	mock.group = "party"
	at(mock.now + 60)
	units(wolf(980))
	loot({ { item = FANG } })
	mock.group = nil
	at(mock.now + 60)
	units(wolf(981))
	loot({ { item = FANG } })
	F.Close("idle")
	local r = farm().s[#farm().s]
	check(r.g == 1 and r.l == mock.player.level, "once in a group, the session was in a group; the level it began at")
	check(F.Now() == nil, "over: nothing of now")
end

-- --------------------------------------------------------------- caps

do
	local f = farm()
	local kept = #f.s
	for i = 1, 200 - kept do table.insert(f.s, 1, { m = 1429, at = i, e = i, s = 60, k = 0, c = 0, src = {} }) end
	local n = 0
	for key in pairs(f.t) do n = n + 1 end
	for i = n + 1, 300 do f.t["c" .. (5000 + i)] = string.format("1;60;1;0;%d;", i) end
	at(mock.now + 3600)
	for i = 1, 3 do
		at(mock.now + 60)
		units(wolf(1000 + i))
		loot({ { item = FANG } })
	end
	F.Close("idle")
	local count = 0
	for _ in pairs(f.t) do count = count + 1 end
	local first = false
	for _, x in ipairs(f.s) do if x.at == rec.at then first = true end end
	check(#f.s == 200 and f.s[200].k == 3 and f.s[1].at == 200 - kept - 1 and first, "200 sessions at most, the oldest leave: " .. #f.s)
	check(count == 300 and f.t.c990701 ~= nil and f.t["c5001"] == nil, "300 sources at most, those seen longest ago leave: " .. count)
	-- Back to the record of the scripted sessions only.
	for i = #f.s, 1, -1 do if f.s[i].at < 1000000 then table.remove(f.s, i) end end
	for key in pairs(f.t) do if key:match("^c5%d%d%d$") then f.t[key] = nil end end
	check(#f.s == kept + 1, "the test's own sessions: " .. #f.s .. " " .. kept)
end

-- ---------------------------------------------- a client without them

do
	local saved = GetNumLootItems
	GetNumLootItems = nil
	check(F.Attach() == false and F.SelftestRow().x == "spento: manca GetNumLootItems" and not F.SelftestRow().ok, "off without the loot window's functions: " .. F.SelftestRow().x)
	units(wolf(2000))
	mock.loot = { { link = mock.link(FANG) } }
	mock.fire("LOOT_OPENED", false, false)
	check(F.cur == nil, "nothing recorded")
	GetNumLootItems = saved
	check(F.Attach() == true, "back")
	ns.Selftest(true)
	local row, note
	for _, r in ipairs(AzerothCapitalDB.selftest.r) do if r.n == "Sessioni di farming: il tuo ritmo" then row = r end end
	for _, x in ipairs(AzerothCapitalDB.selftest.notes) do if has(x, "farm sessions:") then note = x end end
	check(row and row.ok, "the self-test's row")
	check(note and has(note, "farm sessions: on;") and has(note, "loot source GUIDs absent") and has(note, "kills with secret GUIDs 1") and has(note, "loot windows under restrictions 2 (Encounter)"), "the self-test's note: " .. tostring(note))
	check(#ns.MissingFiles() == 0, "Sessions.lua is in the .toc")
end

-- --------------------------------------------------- the save, for the app

do
	-- The scripted sessions as the client saves them: the engine's tests
	-- read this file (fixtures/farm_sessions.lua).
	local c = AzerothCapitalDB.characters[ME]
	local out = mock.serialize("AzerothCapitalDB", { schema = 2, characters = { [ME] = { guid = ME, name = c.name, surname = c.surname, faction = c.faction, level = c.level, region = c.region, ruleset = c.ruleset, updated = T0 + 30000, farm = c.farm } } })
	os.execute("mkdir -p out")
	local f = assert(io.open("out/farm_sessions.lua", "w"))
	f:write(out)
	f:close()
	local golden = io.open("../../fixtures/farm_sessions.lua")
	local text = golden and golden:read("*a")
	if golden then golden:close() end
	check(text == out, "out/farm_sessions.lua matches fixtures/farm_sessions.lua (copy it there when the format changes on purpose)")
end

check(#(AzerothCapitalDB.errors or {}) == 0, "no error recorded: " .. joined((function() local t = {} for _, e in ipairs(AzerothCapitalDB.errors or {}) do t[#t + 1] = e.m end return t end)()))

-- The login line of a day with nothing to buy still says the rest (the
-- three steps were read with ipairs, which stopped at the first missing).
do
	local S = ns.Session
	local today = S.Today
	S.Today = function() return { crafts = { { n = 5, name = "Minor Mana Potion" } }, sell = { count = 2 } } end
	local line = S.LoginLine()
	S.Today = today
	check(line ~= nil and line:find("Minor Mana Potion", 1, true) ~= nil and (line:find("sell 2 items", 1, true) or line:find("vendi 2 oggetti", 1, true)) ~= nil,
		"nothing to buy: the day still says craft and sell: " .. tostring(line))
end

io.write(string.format("session tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
