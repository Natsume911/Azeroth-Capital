-- The world catalogue in the addon (World.lua), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_world.lua [pack.lua]
--
-- With a file given, only its shape is checked (the pack
-- scripts/build-world-pack.py writes; scripts/test-all.sh passes one made
-- from synthetic data). Otherwise, on the hand-written world_fixture.lua:
-- the pack's shape; loading it on demand (once, never in combat, and
-- what is said when it is missing or disabled); Shift on an item's tooltip
-- («Dove trovarlo»: the cheapest merchant of the character's side whose
-- price holds, the best drop with its chance or the counts); the
-- creature's tooltip (what a kill is worth, only in the open world, never
-- with a secret GUID or under the game's restrictions); /ac farm (the
-- character's level, elites and skills left out, the way there); the
-- catalogue's merchants in the resales, marked, with «Portami lì»; the
-- self-test's rows; /ac about's credit.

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

-- ------------------------------------------------------------ the shape

local function isInt(v) return type(v) == "number" and v == math.floor(v) end
local function rows(t, stride, kinds, what)
	if type(t) ~= "table" or #t % stride ~= 0 then return false, what .. ": not rows of " .. stride end
	for k = 1, #t, stride do
		for j = 1, stride do
			local want, v = kinds:sub(j, j), t[k + j - 1]
			if (want == "i" and not isInt(v)) or (want == "s" and type(v) ~= "string") then
				return false, string.format("%s: field %d of row %d is %s", what, j, (k - 1) / stride + 1, tostring(v))
			end
		end
	end
	return true
end

-- Every table of the pack as World.lua reads it: nil when right, else why.
local function shape(d)
	if type(d) ~= "table" or d.format ~= 1 then return "no pack of format 1" end
	for _, f in ipairs({ "build", "oldest", "collected", "attribution" }) do
		if type(d[f]) ~= "string" or d[f] == "" then return "missing " .. f end
	end
	if not (type(d.credit) == "table" and has(d.credit.it, "Efficient Games (CC BY 4.0)") and has(d.credit.en, "Efficient Games (CC BY 4.0)")) then return "no credit line" end
	for _, k in ipairs({ "V", "T", "W", "S", "F", "D", "Z" }) do
		if type(d[k]) ~= "table" then return "missing table " .. k end
	end
	for npc, m in pairs(d.V) do
		local ok, why = rows(m, 7, "siiiis?", "V[" .. tostring(npc) .. "]")
		if not ok or not isInt(npc) then return why or "V key" end
		ok, why = rows(m[7], 4, "iiii", "V[" .. npc .. "] goods")
		if not ok then return why end
		if m[2] <= 0 or m[3] < 0 or m[3] > 1000 or m[4] < 0 or m[4] > 1000 or m[5] < 0 or m[5] > 2 then return "V[" .. npc .. "] place or side" end
	end
	for npc, t in pairs(d.T) do
		local ok, why = rows(t, 8, "siiiisii", "T[" .. tostring(npc) .. "]")
		if not ok then return why end
	end
	for key, s in pairs(d.W) do
		if type(key) ~= "string" or not key:match("^[csofi]%d+$") then return "W key " .. tostring(key) end
		local ok, why = rows(s, 16, "siiiiiiiiiiiiiii", "W." .. key)
		if not ok then return why end
		if s[2] > 0 and s[16] > 0 then return "W." .. key .. ": a zone and a dungeon" end
	end
	for item, list in pairs(d.S) do
		local ok, why = rows(list, 5, "siiii", "S[" .. tostring(item) .. "]")
		if not ok then return why end
		for k = 1, #list, 5 do
			if not d.W[list[k]] then return "S[" .. item .. "] names " .. list[k] .. ", not in W" end
		end
	end
	for map, list in pairs(d.F) do
		local ok, why = rows(list, 3, "sii", "F[" .. tostring(map) .. "]")
		if not ok then return why end
		for k = 1, #list, 3 do
			if not (d.W[list[k]] and d.D[list[k]]) then return "F[" .. map .. "] names " .. list[k] .. ", not in W and D" end
		end
	end
	for key, list in pairs(d.D) do
		local ok, why = rows(list, 3, "iii", "D." .. tostring(key))
		if not ok then return why end
	end
	-- Who teaches each recipe: a mask for each, of bits that trainers have.
	for slug, masks in pairs(d.G or {}) do
		local ok, why = rows(masks, 1, "i", "G." .. tostring(slug))
		if not ok then return why end
		if #masks * 3 ~= #(d.R and d.R[slug] or {}) then return "G." .. slug .. ": not one for each recipe" end
		local bits = 0
		for _, t in pairs(d.T) do
			if t[6] == slug and t[7] > 0 and math.floor(bits / t[7]) % 2 == 0 then bits = bits + t[7] end
		end
		for k, mask in ipairs(masks) do
			if mask <= 0 or mask > bits then return "G." .. slug .. ": nobody teaches recipe " .. k end
		end
	end
	for map, list in pairs(d.Z) do
		local ok, why = rows(list, 1, "i", "Z[" .. tostring(map) .. "]")
		if not ok then return why end
	end
	return nil
end

if arg and arg[1] then
	AzerothCapitalWorldData = nil
	dofile(arg[1])
	local why = shape(AzerothCapitalWorldData)
	if why then
		io.stderr:write("FAIL: " .. arg[1] .. ": " .. why .. "\n")
		os.exit(1)
	end
	io.write(arg[1] .. ": the world pack's shape is right\n")
	-- A dungeon World.lua has no door of: said, and no failure (what drops
	-- there has no place on the map).
	local file = assert(io.open("../AzerothCapital/World.lua", "r"))
	local doors = file:read("*a"):match("W%.DOORS = (%b{})")
	file:close()
	local new = {}
	for _, s in pairs(AzerothCapitalWorldData.W) do
		if s[16] > 0 and not doors:find("[" .. s[16] .. "] = ", 1, true) then new[s[16]] = (new[s[16]] or 0) + 1 end
	end
	for map, n in pairs(new) do io.write(string.format("  a dungeon with no door in World.lua: map %d (%d sources)\n", map, n)) end
	os.exit(0)
end

dofile("world_fixture.lua")
check(shape(AzerothCapitalWorldData) == nil, "the fixture has the pack's shape: " .. tostring(shape(AzerothCapitalWorldData)))
AzerothCapitalWorldData = nil

-- ------------------------------------------------------------ the client

local mock = dofile("wow_mock.lua")
local postCalls = {}
TooltipDataProcessor.AddTooltipPostCall = function(kind, fn)
	postCalls[kind] = postCalls[kind] or {}
	table.insert(postCalls[kind], fn)
	mock.tooltipHooks[#mock.tooltipHooks + 1] = fn
end
-- The pack's addon: installed and loadable on demand.
local loads, packState = 0, "installed"
C_AddOns.GetAddOnInfo = function(name)
	if name ~= "AzerothCapital_World" or packState == "absent" then return nil, nil, nil, false, "MISSING" end
	if packState == "disabled" then return name, "Azeroth Capital - World", "", false, "DISABLED" end
	return name, "Azeroth Capital - World", "", true, "DEMAND_LOADED"
end
C_AddOns.LoadAddOn = function(name)
	if name ~= "AzerothCapital_World" or packState ~= "installed" then return false, "MISSING" end
	loads = loads + 1
	dofile("world_fixture.lua")
	mock.addons[name] = true
	return true
end
local inside, restrictions = false, {}
function IsInInstance() return inside, inside and "party" or "none" end
Enum.AddOnRestrictionType = { Combat = 0, Encounter = 1 }
C_RestrictedActions = { IsAddOnRestrictionActive = function(kind) return restrictions[kind] == true end }

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
-- (A few seconds after the login the folder loads for its starting prices,
-- without the app's data: test_pack.lua. Here that wait never ends.)
local soon = C_Timer.After
C_Timer.After = function(s, f) if s ~= ns.Pack.WAIT then soon(s, f) end end
mock.fire("PLAYER_LOGIN")
C_Timer.After = soon
AzerothCapitalDB.settings.autoScan = false
local W, R, N, S = ns.World, ns.Resale, ns.Native, ns.Session

local FANG, HERB, PATTERN, HIDE, TOKEN = 990502, 990503, 990504, 990505, 990506
-- name, quality, ilvl, min level, stack, what a merchant pays, class, subclass, bind
mock.itemInfo[FANG] = { "Demo Fang", 0, 5, 0, 20, 25, 15, 0, 0 }
mock.itemInfo[PATTERN] = { "Demo Pattern", 2, 30, 0, 1, 1000, 9, 8, 0 }
mock.itemInfo[HIDE] = { "Demo Hide", 1, 5, 0, 20, 10, 7, 6, 0 }
mock.itemInfo[TOKEN] = { "Demo Token", 1, 5, 0, 1, 0, 12, 0, 4 }
for _, id in ipairs({ FANG, PATTERN, HIDE, TOKEN }) do mock.cachedItems[id] = true end
local names = { [FANG] = "Demo Fang", [PATTERN] = "Demo Pattern", [HIDE] = "Demo Hide", [TOKEN] = "Demo Token" }
C_Item.GetItemNameByID = function(id) return names[id] end

-- 188 hours watched: with the four of the starting figure (History.lua),
-- eight days of sales.
local function week(today)
	local hours = { [today] = 20 }
	for d = today - 7, today - 1 do hours[d] = 24 end
	return hours
end

-- --------------------------------------------------- loaded on demand

do
	check(not W.Loaded() and loads == 0, "nothing loads the catalogue at login")
	check(N.by["world:unit"] and N.by["world:unit"].state == "attached", "the creature tooltip attaches through the game's tooltip data: " .. tostring(N.by["world:unit"] and N.by["world:unit"].why))
	local row = W.SelftestRow()
	check(row.ok and row.x == "installato, si carica al primo uso", "the self-test: installed, loads at first use: " .. tostring(row.x))

	-- In combat: not loaded, tried again after it.
	InCombatLockdown = function() return true end
	check(W.Ensure() == nil and W.state == "combat" and loads == 0, "never loaded in combat")
	InCombatLockdown = function() return false end
	mock.fire("PLAYER_REGEN_ENABLED")
	check(W.Ensure() ~= nil and loads == 1 and W.Loaded(), "loaded out of combat, once the fight is over")
	check(W.Ensure() ~= nil and loads == 1, "loaded once")
	row = W.SelftestRow()
	check(row.ok and row.x == "caricato: build 1.60.1.71309, dati fino al 2026-12-10", "the self-test says its build and date: " .. tostring(row.x))
	check(has(W.Status(), "loaded, build 1.60.1.71309 (2 builds from 1.60.1.70000), collected up to 2026-12-10; 4 merchants, 5 items with sources, 2 zones to farm"), "the self-test's note: " .. W.Status())
end

-- ------------------------------------------------- the rules on the pack

do
	-- The wolf: 30 fangs in 40 windows, a fifth of 50 solo corpses empty.
	local chance, shown = W.Chance(30, 40, 50, 10)
	check(math.abs(chance - 0.6) < 1e-9 and shown, "a chance from the share with loot: " .. tostring(chance))
	check(W.ChanceText(30, 40, 50, 10, "it") == "60%" and W.ChanceText(1, 6, nil, nil, "en") == "seen dropping once in 6", "shown or counted")
	check(W.ChanceText(1, 0) == nil, "no windows: no chance")
end

-- ------------------------------------------------- the item's tooltip

local function tooltipFor(id, shift)
	IsShiftKeyDown = function() return shift end
	local t = mock.newTooltip(mock.link(id))
	for _, fn in ipairs(postCalls[0] or {}) do fn(t, { id = id }) end
	IsShiftKeyDown = function() return false end
	return t.lines
end

do
	local lines = tooltipFor(2447, true)
	local text = joined(lines)
	check(has(text, "Dove trovarlo"), "Shift: «Dove trovarlo»: " .. text)
	-- The Horde merchant is cheaper and the older build's too: the one of
	-- this side whose price holds.
	check(has(text, "Mercante: Demo Merchant N (Elwynn Forest) · 60c · prezzo di una build precedente"), "the cheapest merchant of the side, an earlier build of the same version said: " .. text)
	check(not has(text, "Demo Merchant H"), "never the other side's")
	check(has(text, "Raccolta: Demo Herb Node (Elwynn Forest) · 95%"), "the best source with its chance: " .. text)
	local n = 0
	for _, l in ipairs(lines) do if has(l, "Dove trovarlo") or has(l, "Mercante:") or has(l, "Raccolta: ") then n = n + 1 end end
	check(n == 3, "at most three lines: " .. n)
	check(not has(joined(tooltipFor(2447, false)), "Dove trovarlo"), "without Shift: nothing of it")

	text = joined(tooltipFor(765, true))
	check(has(text, "Mercante: Demo Merchant B (Elwynn Forest) · 1s 50c per 5"), "a stack's price: " .. text)
	check(has(text, "Cade da: Demo Spider (Elwynn Forest, liv. 37–38) · visto cadere 1 volta su 6"), "few windows: the counts: " .. text)
	-- Nothing else to say on the item: the block is there for the catalogue.
	text = joined(tooltipFor(PATTERN, true))
	check(has(text, "Mercante: Demo Merchant A (Elwynn Forest) · 40s · limitato"), "a limited good: " .. text)
	text = joined(tooltipFor(HIDE, true))
	check(has(text, "Scuoiando: Demo Wolf (Elwynn Forest, liv. 36–38) · 100%"), "skinning: " .. text)
	text = joined(tooltipFor(TOKEN, true))
	check(has(text, "Cade da: Demo Ogre (Elwynn Forest, liv. 39–40) · visto cadere 3 volte su 20 · solo con la missione"), "a quest drop: " .. text)
	check(has(joined(tooltipFor(HIDE, false)), "Maiusc: dettagli"), "without Shift, the hint that there is more")

	-- The other side sees the Horde merchant.
	mock.player.faction = "Horde"
	text = joined(tooltipFor(2447, true))
	check(has(text, "Mercante: Demo Merchant H (Elwynn Forest) · 50c"), "a Horde character, the Horde merchant: " .. text)
	mock.player.faction = "Alliance"

	ns.SetLanguage("en")
	text = joined(tooltipFor(765, true))
	check(has(text, "Where to find it") and has(text, "Merchant: Demo Merchant B (Elwynn Forest) · 1s 50c for 5") and has(text, "Drops from: Demo Spider (Elwynn Forest, lv 37–38) · seen dropping once in 6"), "in English: " .. text)
	ns.SetLanguage("it")
end

-- ------------------------------------------------ the creature's tooltip

local function unitTooltip(guid)
	local t = mock.newTooltip()
	for _, fn in ipairs(postCalls[2] or {}) do fn(t, { guid = guid }) end
	return joined(t.lines)
end

do
	local WOLF = "Creature-0-1-0-1-990701-0000"
	-- 800 in coins a kill (0.8 of 10s a window), 0.6 fangs at 25c: 815.
	check(unitTooltip(WOLF) == "Vale circa 8s 15c a uccisione (su 50 uccisioni)", "what a kill is worth: " .. unitTooltip(WOLF))
	local v = W.KillValue("c990701")
	check(v and v.per_kill == 815 and v.unpriced == 0 and v.cap_kills == nil, "the value: " .. tostring(v and v.per_kill))
	check(unitTooltip("Creature-0-1-0-1-990705-0000") == "", "under 10 windows: nothing")
	check(unitTooltip("Creature-0-1-0-1-424242-0000") == "", "a creature the catalogue does not know: nothing")
	check(unitTooltip("Player-1403-0A1B2C3D") == "", "a player: nothing")
	issecretvalue = function(x) return x == WOLF end
	check(unitTooltip(WOLF) == "", "a GUID the game keeps secret: nothing")
	issecretvalue = nil
	inside = true
	check(unitTooltip(WOLF) == "", "inside an instance: nothing")
	inside = false
	restrictions[1] = true
	check(unitTooltip(WOLF) == "", "under the game's addon restrictions: nothing")
	restrictions[1] = nil
	AzerothCapitalDB.settings.tooltip = false
	check(unitTooltip(WOLF) == "", "the tooltip setting off: nothing")
	AzerothCapitalDB.settings.tooltip = true
	ns.SetLanguage("en")
	W.cache = {}
	check(unitTooltip(WOLF) == "Worth about 8s 15c a kill (from 50 kills)", "in English: " .. unitTooltip(WOLF))
	ns.SetLanguage("it")

	-- An item the client has not loaded yet: asked for, and the value
	-- worked out again a few seconds later.
	mock.cachedItems[FANG] = nil
	W.cache = {}
	v = W.KillValue("c990701")
	check(v.per_kill == 800 and v.unpriced == 1, "the fang not loaded: not counted yet: " .. v.per_kill)
	mock.cachedItems[FANG] = true
	check(W.KillValue("c990701").per_kill == 800, "kept a few seconds")
	mock.now = mock.now + 6
	check(W.KillValue("c990701").per_kill == 815, "then worked out again")

	-- At this house's prices: a scan sells the fang at 2s, 40 a day.
	local MARKET = ns.Scan.Market()
	local today = math.floor(mock.now / 86400)
	AzerothCapitalDB.scan = { at = mock.now - 60, market = MARKET, listings = 10, items = { [FANG] = { 200, 10, 10, 200, { 200, 10 } } } }
	AzerothCapitalDB.history = { [MARKET] = { day = today, hours = week(today), items = { [FANG] = string.format("%d:%d:%d:%d:%d", today, 200, 200, 10, 40 * 8) } } }
	v = W.KillValue("c990701")
	-- 2s less the 5 % cut and 8c of deposits expected to be lost: 1s 82c,
	-- 0.6 a kill; past 16 kills a day (a quarter of 40 sold), 25c each.
	check(v.per_kill == 909 and v.cap_kills == 16 and v.after_cap == 815 and v.values[1] == 182, "at auction: " .. string.format("%s %s %s %s", v.per_kill, tostring(v.cap_kills), tostring(v.after_cap), tostring(v.values[1])))
	mock.printed = {}
	ns.Command("farm")
	check(has(table.concat(mock.printed, "\n"), "circa 9s 9c a uccisione (su 50 uccisioni)|cff888888 · oltre 16 uccisioni al giorno: circa 8s 15c|r"), "/ac farm says the market's cap: " .. table.concat(mock.printed, "\n"))
	AzerothCapitalDB.scan, AzerothCapitalDB.history = nil, nil
	W.cache = {}
end

-- ------------------------------------------------------------- /ac farm

do
	mock.printed = {}
	ns.Command("farm")
	local text = table.concat(mock.printed, "\n")
	check(has(text, "Dove farmare al livello 38 (Elwynn Forest e dintorni), ai prezzi della casa d'aste della tua fazione:"), "the heading: " .. text)
	check(has(text, "1. Demo Ogre (liv. 39–40) · Elwynn Forest 55.0, 45.0 · circa 25s 1c a uccisione (su 20 uccisioni)"), "the best first, from a nearby zone: " .. text)
	check(has(text, "2. Demo Wolf (liv. 36–38) · Elwynn Forest 40.0, 60.0 · circa 8s 15c a uccisione (su 50 uccisioni)"), "then the wolf: " .. text)
	check(has(text, "3. Demo Herb Node · Elwynn Forest 50.0, 50.0 · circa 8c a raccolta (su 40 raccolte)"), "a herb for a herbalist: " .. text)
	check(not has(text, "Demo Spider"), "a creature looted under ten times: left out")
	check(not has(text, "Demo Elite") and not has(text, "Demo Kobold") and not has(text, "Pesca"), "no elite, no creature far under the level, no fishing without Fishing")
	check(has(text, "a 60 uccisioni l'ora: circa 15g (da 10g a 22g 50s)") and has(text, "a 30 raccolte l'ora: circa 2s 40c (da 1s 60c a 3s 60c)"), "gold an hour on every row, as arithmetic: " .. text)
	check(has(text, "farma qui 10 minuti e ti dico quanto rende") and not has(text, "ritmo non misurato") and has(text, "élite e rari esclusi (1)") and has(text, "nodi: l'abilità richiesta non è nota"), "the notes: " .. text)
	check(has(text, "Nessun prezzo di questa casa d'aste"), "without prices, said: " .. text)
	check(has(text, "Dati del mondo: Efficient Games (CC BY 4.0), selezionati e uniti tra le build del gioco"), "the credit line")
	check(has(text, "(/ac farm 1: portami lì)"), "without addon links, the command: " .. text)
	mock.printed = {}
	ns.Command("farm 2")
	check(mock.userWaypoint and mock.userWaypoint.map == 1429 and math.abs(mock.userWaypoint.x - 0.4) < 1e-9 and math.abs(mock.userWaypoint.y - 0.6) < 1e-9, "/ac farm 2: the wolf's spot pinned on the map")
	check(has(table.concat(mock.printed, "\n"), "Segnato sulla mappa: Demo Wolf"), "said in chat: " .. table.concat(mock.printed, "\n"))

	-- A chat link where the client passes addon links on.
	local callbacks = {}
	EventRegistry = { RegisterCallback = function(_, event, fn, owner) callbacks[event] = { fn, owner } end }
	mock.printed = {}
	ns.Command("farm")
	text = table.concat(mock.printed, "\n")
	check(has(text, "|Haddon:AzerothCapital:farm:1|h[Portami lì]|h"), "the link: " .. text)
	mock.userWaypoint = nil
	callbacks.SetItemRef[1](callbacks.SetItemRef[2], "addon:AzerothCapital:farm:1")
	check(mock.userWaypoint and mock.userWaypoint.map == 1436, "a click on it: the way there")
	EventRegistry = nil

	-- Lower: the kobolds come in, the ogre goes out.
	mock.player.level = 13
	local spots, left = W.FarmSpots(13)
	local keys = {}
	for _, s in ipairs(spots) do keys[#keys + 1] = s.key end
	check(table.concat(keys, ",") == "c990703,o990801", "at level 13: " .. table.concat(keys, ","))
	-- (Westfall, whose creatures start at 39, is out of reach: its ogre
	-- goes out with the zone.)
	check(left.level == 1 and left.elite == 1 and left.zone == 1, string.format("left out by level (the spider has too few windows to count), as elite and by the zone: %d, %d, %d", left.level, left.elite, left.zone))
	mock.player.level = 38
end

-- ---------------------------------------- the catalogue's merchants resell

do
	local MARKET = ns.Scan.Market()
	local today = math.floor(mock.now / 86400)
	-- (Another moment than the scan above: a scan is known by its time.)
	AzerothCapitalDB.scan = { at = mock.now - 50, market = MARKET, listings = 10, items = { [PATTERN] = { 9000, 4, 4, 9000, { 9000, 4 } } } }
	AzerothCapitalDB.history = { [MARKET] = { day = today, hours = week(today), items = { [PATTERN] = string.format("%d:%d:%d:%d:%d", today, 9000, 9000, 4, 8 * 8) } } }
	local lines = R.OwnLines()
	local o
	for _, l in ipairs(lines) do if l.i == PATTERN then o = l end end
	check(o and o.cat and o.npc == 990601 and o.m == "Demo Merchant A" and o.profit == 4025 and o.n == 2 and o.lim == 3, "a catalogue merchant's pattern, by the one valuation: " .. (o and string.format("%s %s %s", tostring(o.profit), tostring(o.n), tostring(o.lim)) or "nil"))
	check(o and R.TaskText(o) == "Compra 2 Demo Pattern da Demo Merchant A (Elwynn Forest, non ancora incontrato) e rivendili all'asta", "the guide's task names it: " .. tostring(o and R.TaskText(o)))
	local b = S.ButtonFor({ key = "resale", place = "merchant", item = PATTERN, spot = o and o.place, title = "x" })
	check(b.kind == "go" and b.label == "Portami lì" and b.place.map == 1429 and math.abs(b.place.x - 41.2) < 1e-9, "«Portami lì» to the catalogue's merchant")
	local tip = ns.Terminal.DealLines(5)
	local found
	for _, row in ipairs(tip) do if has(joined(row[4]), "Demo Merchant A (Elwynn Forest, non ancora incontrato)") then found = true end end
	check(found, "the terminal's row says where from")

	-- A merchant seen here: its own prices win over the catalogue's.
	mock.npc = { guid = "Creature-0-1-0-1-990601-0000", name = "Demo Merchant A" }
	mock.merchant = { { itemID = PATTERN, price = 6000, stackCount = 1, numAvailable = 1 } }
	mock.fire("MERCHANT_SHOW")
	mock.fire("MERCHANT_CLOSED")
	mock.npc = nil
	o = nil
	for _, l in ipairs(R.OwnLines()) do if l.i == PATTERN then o = l end end
	check(o and not o.cat and o.buy == 6000 and o.lim == 1, "its own visit's price instead: " .. tostring(o and o.buy))
	check(W.Merchants(PATTERN)[1].seen and W.Merchants(PATTERN)[1].cost == 6000, "and in the tooltip")
	AzerothCapitalDB.merchants[990601] = nil
	-- The client moved to a new game version: none of the catalogue's prices
	-- hold (a new scan, as after a patch, so the list is made again).
	GetBuildInfo = function() return "1.60.2", "71500", "Dec 20 2026", 16001 end
	AzerothCapitalDB.scan.at = mock.now - 30
	o = nil
	for _, l in ipairs(R.OwnLines()) do if l.i == PATTERN then o = l end end
	check(o == nil, "a newer client: the catalogue's prices no longer hold")
	check(has(joined(tooltipFor(PATTERN, true)), "· prezzo di una build precedente"), "the tooltip says the price is of an earlier build")
	GetBuildInfo = function() return "1.60.1", "71309", "Dec 5 2026", 16001 end
	AzerothCapitalDB.scan, AzerothCapitalDB.history = nil, nil
end

-- ------------------------------------------------- missing, disabled

do
	W.Reset()
	AzerothCapitalWorldData = nil
	packState = "absent"
	check(W.ItemLines(2447) == nil and W.state == "absent", "no pack: no lines")
	mock.printed = {}
	ns.Command("farm")
	check(has(mock.printed[1], "Manca il catalogo del mondo (la cartella AzerothCapital_World). Se l'addon è appena stato installato o aggiornato, chiudi e riapri WoW: il gioco vede le cartelle nuove solo all'avvio, /reload non basta."), "/ac farm says why, and that a new folder needs the game restarted: " .. tostring(mock.printed[1]))
	local row = W.SelftestRow()
	check(not row.ok and has(row.x, "Manca il catalogo del mondo"), "the self-test row: " .. tostring(row.x))
	-- The self-test before anything asked for the catalogue says the same.
	W.Reset()
	row = W.SelftestRow()
	check(not row.ok and has(row.x, "Manca il catalogo del mondo"), "the self-test row, first thing: " .. tostring(row.x))
	check(unitTooltip("Creature-0-1-0-1-990701-0000") == "", "no creature line")
	W.Reset()
	packState = "disabled"
	check(W.Ensure() == nil and has(W.Why(), "disattivato nell'elenco degli addon"), "disabled: " .. W.Why())
	-- A client that answers only by index: found in the list, loaded by it.
	W.Reset()
	AzerothCapitalWorldData = nil
	packState = "installed"
	local byName, byIndex = C_AddOns.GetAddOnInfo, C_AddOns.LoadAddOn
	local list = { "AzerothCapital", "AzerothCapital_World" }
	C_AddOns.GetNumAddOns = function() return #list end
	C_AddOns.GetAddOnInfo = function(k)
		if type(k) == "number" then
			if list[k] == "AzerothCapital_World" then return list[k], "Azeroth Capital - World", "", true, "DEMAND_LOADED" end
			return list[k], list[k], "", true, nil
		end
		return nil, nil, nil, false, "MISSING"
	end
	C_AddOns.LoadAddOn = function(k)
		if k == 2 then return byIndex("AzerothCapital_World") end
		return false, "MISSING"
	end
	check(W.Installed() == "installed" and W.Lookup().index == 2, "found going through the list by index")
	check(W.Ensure() ~= nil and W.state == "loaded", "loaded by its index: " .. tostring(W.state))
	-- Not in the list at all: absent, and the notes say what the game answered.
	W.Reset()
	AzerothCapitalWorldData = nil
	list = { "AzerothCapital" }
	check(W.Installed() == "absent", "not in the list: absent")
	W.Ensure()
	local notes = W.Status()
	check(has(notes, "world pack: absent; by name: nil") and has(notes, "list: 1 addons, 1 AzerothCapital") and has(notes, "last load:") == false,
		"the notes say what the game answered: " .. notes)
	C_AddOns.GetAddOnInfo, C_AddOns.LoadAddOn, C_AddOns.GetNumAddOns = byName, byIndex, nil
	W.Reset()
	packState = "installed"
	check(W.Ensure() ~= nil, "back")
end

-- ------------------------------------------------------- self-test, about

do
	ns.Selftest(true)
	local st = AzerothCapitalDB.selftest
	local row, unit
	for _, r in ipairs(st.r) do
		if has(r.n, "Catalogo del mondo") then row = r end
		if has(r.n, "Tooltip delle creature") then unit = r end
	end
	check(row and row.ok and has(row.x, "caricato: build 1.60.1.71309"), "the self-test's row for the pack")
	check(unit and unit.ok and unit.x == "agganciato", "the self-test's row for the creature tooltip")
	local credit
	for _, n in ipairs(st.notes) do if n == "World data: Efficient Games (CC BY 4.0), selected and merged across game builds" then credit = true end end
	check(credit, "the credit in the self-test's notes")
	check(#ns.MissingFiles() == 0, "World.lua is in the .toc")
	mock.printed = {}
	ns.Command("about")
	local text = table.concat(mock.printed, "\n")
	check(has(text, "Dati del mondo: Efficient Games (CC BY 4.0), selezionati e uniti tra le build del gioco.") and has(text, "licensed under CC BY 4.0") and has(text, "Catalogo: build 1.60.1.71309, dati fino al 2026-12-10."), "/ac about: " .. text)
	-- The app's catalogue newer than the pack: said.
	AzerothCapitalAppData = { prices = {}, generated = mock.now, world = { v = "1.60.1.71346", at = "2026-12-12" } }
	check(has(W.SelftestRow().x, "caricato: build 1.60.1.71309, dati fino al 2026-12-10; l'app ne ha uno più recente (dati fino al 2026-12-12): aggiorna l'addon"), "the app's newer catalogue: " .. W.SelftestRow().x)
	AzerothCapitalAppData.world = { v = "1.60.1.71309", at = "2026-12-10" }
	check(W.SelftestRow().x == "caricato: build 1.60.1.71309, dati fino al 2026-12-10", "the same: nothing more")
	AzerothCapitalAppData = nil
end

-- --------------------------------------------- the pack's addon, packaged

do
	local toc = assert(io.open("../AzerothCapital_World/AzerothCapital_World.toc")):read("*a")
	local main = assert(io.open("../AzerothCapital/AzerothCapital.toc")):read("*a")
	check(toc:match("## LoadOnDemand: 1") and toc:match("## Dependencies: AzerothCapital") and toc:match("## Interface: 16001"), "the pack's .toc loads on demand, after the addon")
	check(toc:match("## Version: ([%d%.]+)") == main:match("## Version: ([%d%.]+)"), "the pack's version is the addon's")
	check(toc:match("WorldData%.lua"), "the pack's .toc lists its data")
end

check(#(AzerothCapitalDB.errors or {}) == 0, "no error recorded: " .. joined((function() local t = {} for _, e in ipairs(AzerothCapitalDB.errors or {}) do t[#t + 1] = e.m end return t end)()))

io.write(string.format("world tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
