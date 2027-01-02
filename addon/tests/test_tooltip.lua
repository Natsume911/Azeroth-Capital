-- The item tooltip's structure (Market.lua), the same for every kind of
-- item it speaks of, with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_tooltip.lua
--
-- Without Shift: one verdict line (what to do, in the colour code of the
-- game's windows) with its one number on the right (green a gain, red a
-- loss, gold a net or a price), at most one short line of context, then
-- the grey «Shift: details» (with, in amber on its right, how old the
-- prices are once they are over two hours old). With Shift: the same head
-- first, then everything else, nothing of before lost.

package.path = "./?.lua;" .. package.path
local mock = dofile("wow_mock.lua")
local W = dofile("sets_world.lua")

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

-- ---------------------------------------------------------------- items
local HELM, SOUL, LESSER_MYSTIC, GREATER_MYSTIC, SMALL_GLOWING = 990101, 11083, 11134, 11135, 11138
local CAP, CRATE, FLASK, NOTHING = 15211, 248767, 13512, 990999
-- name, quality, ilvl, min level, stack, what a merchant pays, class, subclass, bind, slot
mock.itemInfo[HELM] = { "Demo Scaled Helm", 2, 33, 28, 1, 8600, 4, 3, 2, "INVTYPE_HEAD" }
mock.itemInfo[SOUL] = { "Soul Dust", 1, 30, 0, 20, 0, 7, 12, 0 }
mock.itemInfo[LESSER_MYSTIC] = { "Lesser Mystic Essence", 2, 35, 0, 10, 0, 7, 12, 0 }
mock.itemInfo[GREATER_MYSTIC] = { "Greater Mystic Essence", 2, 40, 0, 10, 0, 7, 12, 0 }
mock.itemInfo[SMALL_GLOWING] = { "Small Glowing Shard", 2, 35, 0, 20, 0, 7, 12, 0 }
mock.itemInfo[CRATE] = { "A Sealed Crate", 1, 1, 0, 1, 0, 15, 0, 0 }
mock.itemInfo[FLASK] = { "Flask of Supreme Power", 1, 60, 50, 1, 1000, 0, 3, 0 }
for _, id in ipairs({ HELM, SOUL, LESSER_MYSTIC, GREATER_MYSTIC, SMALL_GLOWING, CRATE, FLASK }) do mock.cachedItems[id] = true end
local names = { [SOUL] = "Soul Dust", [LESSER_MYSTIC] = "Lesser Mystic Essence", [SMALL_GLOWING] = "Small Glowing Shard" }
local nameOf = C_Item.GetItemNameByID
C_Item.GetItemNameByID = function(id) return names[id] or nameOf(id) end

local enchanting
GetProfessions = function() return 1, nil, nil, nil, nil end
GetProfessionInfo = function()
	if enchanting then return "Incantamento", 1, enchanting, 150, 0, 0, 333 end
	return "Alchimia", 1, 165, 225, 0, 0, 171
end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
-- The recipes the profession window reads (Minor Healing Potion makes 118).
mock.fire("TRADE_SKILL_SHOW")
mock.fire("TRADE_SKILL_CLOSE")
local N = ns.Native
local C = N.COLORS
local HINT = "|cff666666Maiusc: dettagli|r"

local function tooltip(id, opts)
	opts = opts or {}
	local before = IsShiftKeyDown
	IsShiftKeyDown = function() return opts.shift == true end
	local t = mock.newTooltip(opts.link or mock.link(id))
	mock.tooltipHooks[1](t, { id = id, lines = opts.lines })
	IsShiftKeyDown = before
	return t
end
local function same(a, b) return a and b and math.abs(a[1] - b[1]) < 1e-9 and math.abs(a[2] - b[2]) < 1e-9 and math.abs(a[3] - b[3]) < 1e-9 end

-- The rules of the structure, for one kind of item:
--   o.head     the verdict line, exactly
--   o.color    its colour (the code: green, amber, red, grey, gold)
--   o.figure   the colour of its number on the right (nil: none)
--   o.context  the one line of context, exactly (false: none)
--   o.shift    what only Shift shows (each a part of a line)
local function structure(kind, id, o)
	local t = tooltip(id, o)
	local n = #t.lines
	-- (Nothing more to say under Shift: no hint either.)
	local hinted = o.hint ~= false
	local body = hinted and n - 1 or n
	check(body >= 1 and body <= 2 and n <= 3, kind .. ": a verdict and at most one line of context, then the hint: " .. joined(t.lines))
	check(t.lines[1] == o.head, kind .. ": the verdict first: " .. tostring(t.lines[1]))
	check(same(t.colors[1].left, o.color), kind .. ": its colour")
	if o.figure then
		check(t.colors[1].double and same(t.colors[1].right, o.figure), kind .. ": its number on the right, in its colour: " .. tostring(t.lines[1]))
	else
		check(not t.colors[1].double, kind .. ": no number, the verdict alone: " .. tostring(t.lines[1]))
	end
	if o.context then
		check(body == 2 and t.lines[2] == o.context, kind .. ": one line of context: " .. joined(t.lines))
	else
		check(body == 1, kind .. ": no context: " .. joined(t.lines))
	end
	if hinted then
		check(t.lines[n] == HINT or has(t.lines[n], HINT .. " | "), kind .. ": the hint last: " .. tostring(t.lines[n]))
	end
	for _, part in ipairs(o.shift or {}) do
		check(not has(joined(t.lines), part), kind .. ": «" .. part .. "» waits for Shift")
	end
	-- With Shift: the same head, the context, then the rest; nothing lost.
	local s = tooltip(id, { shift = true, link = o.link, lines = o.lines })
	check(s.lines[1] == t.lines[1] or (o.price and has(s.lines[1], t.lines[1])), kind .. ": the same head with Shift: " .. tostring(s.lines[1]))
	if o.context then check(s.lines[2] == o.context, kind .. ": the same context with Shift") end
	check(#s.lines >= body, kind .. ": nothing lost under Shift: " .. joined(s.lines))
	check(not has(joined(s.lines), "Maiusc: dettagli"), kind .. ": no hint under Shift")
	for _, part in ipairs(o.shift or {}) do
		check(has(joined(s.lines), part), kind .. ": «" .. part .. "» under Shift: " .. joined(s.lines))
	end
	return t, s
end

-- ------------------------------------------------------- an item with no data
do
	AzerothCapitalAppData = nil
	local t = tooltip(NOTHING)
	check(#t.lines == 0, "an item nothing is known of: no line at all: " .. joined(t.lines))
end

-- ------------------------------------------------------ an item with a price
do
	AzerothCapitalAppData = { version = 3, generated = mock.now - 600, market = ns.Scan.Market(), prices = { [2449] = { 300, 320, 50 } }, crafts = {}, shopping = {}, posts = {}, deals = {} }
	structure("a price, nothing to do", 2449, { head = "Prezzo | 300c", color = { 0.82, 0.82, 0.82 }, figure = C.gold, context = "Se ne vendono circa 5 al giorno", price = true,
		shift = { "valore 320c", "Dati: " } })
	-- Prices over two hours old: how old, in amber, on the hint's right.
	AzerothCapitalAppData.generated = mock.now - 5 * 3600
	ns.Touch()
	local t = tooltip(2449)
	check(t.lines[#t.lines] == HINT .. " | prezzi di 5 h fa" and same(t.colors[#t.lines].right, C.amber) and #t.lines == 3, "old prices: said beside the hint, in amber, no line more: " .. joined(t.lines))
	AzerothCapitalAppData.generated = mock.now - 600
	ns.Touch()
end

-- --------------------------------------------- a reagent of the plan, to buy
do
	W.state(mock, ns, { only = true })
	local t, s = structure("a reagent of the plan to buy", W.FIREBLOOM, { head = "Compra 60, max 1s 10c | +6g", color = C.green, figure = C.green,
		context = "Per 20 Elixir of Greater Firepower", shift = { "servono anche 20 Crystal Vial dal mercante e 60 Fire Oil", "Da comprare | 60", "Oro 100g" } })
	check(has(s.lines[#s.lines], "Dati: "), "where the prices come from, last")
	-- From a merchant: the same structure.
	structure("a merchant's reagent of the plan", W.VIAL, { head = "Compra 20 da un mercante | +6g", color = C.green, figure = C.green, context = "Per 20 Elixir of Greater Firepower",
		shift = { "servono anche 60 Firebloom e 60 Fire Oil" } })
end

-- ------------------------------------------ a reagent of the plan, held
do
	W.state(mock, ns, { bags = { [W.FIREBLOOM] = 80 } })
	structure("a reagent of the plan you hold", W.FIREBLOOM, { head = "Tienilo | 80× 1s = 80s", color = C.grey, figure = C.gold,
		context = "Hai 80 · per 20 Elixir of Greater Firepower: mancano 20 Crystal Vial dal mercante e 60 Fire Oil", shift = { "Prezzo | 100c" } })
	-- One the gold cannot complete a set of: wait, in amber.
	W.state(mock, ns, { money = W.KEPT + 1500 })
	structure("a reagent to wait for", W.GROMSBLOOD, { head = "Non comprarlo ora | 3s 50c", color = C.amber, figure = C.gold,
		context = "L'oro non basta per tutti i materiali di una creazione di Elixir of Brute Force", shift = { "Prezzo | 350c" } })
end

-- --------------------------------------------------- your own crafted product
do
	AzerothCapitalAppData = { version = 3, generated = mock.now - 600, market = ns.Scan.Market(), prices = { [118] = { 900, 950, 1980 } }, shopping = {}, posts = {}, deals = {},
		crafts = { { spell = 2330, n = 5, profit = 6000, name = "Minor Healing Potion", sells = { d = 1.7, q = 319, v = 198 } } } }
	ns.db.scan = nil
	ns.Touch()
	structure("a product of the plan", 118, { head = "Crea 5 | +60s", color = C.green, figure = C.green, context = "Si vende in ~2 giorni: 319 in vendita, 198 al giorno",
		shift = { "Prezzo | 900c", "Ricavo | " } })
	-- Selling it, as the plan says, once made.
	AzerothCapitalAppData.crafts = {}
	AzerothCapitalAppData.posts = { { i = 118, n = 7, min = 800, normal = 900, max = 1200, name = "Minor Healing Potion" } }
	ns.Touch()
	local count = C_Item.GetItemCount
	C_Item.GetItemCount = function(id, ...) if id == 118 then return 7 end return count(id, ...) end
	local v = ns.Guard.Outlet(118, { qty = 7, ask = 900 })
	structure("a sale of the plan", 118, { head = "Vendine 7 a 9s | " .. ns.Coins(v.auction), color = C.green, figure = C.gold, context = "Si vende in giornata · non sotto 8s", shift = { "Prezzo | 900c" } })
	C_Item.GetItemCount = count
end

-- ------------------------------------------- gear to disenchant or to sell
local function gearPrices(helm)
	AzerothCapitalAppData = {
		generated = mock.now - 600, market = ns.Scan.Market(), deals = {}, chars = {}, crafts = {}, shopping = {}, posts = {},
		prices = { [SOUL] = { 2105, 2105, 900 }, [LESSER_MYSTIC] = { 11052, 11052, 300 }, [SMALL_GLOWING] = { 21052, 21052, 50 },
			[GREATER_MYSTIC] = { 30000, 30000, 100 }, [HELM] = { helm, helm, 100 } },
	}
	ns.Touch()
end
do
	gearPrices(9000)
	enchanting = 120
	structure("gear an enchanter disenchants", HELM, { head = "Disincantalo | ~94s", color = C.green, figure = C.gold,
		shift = { "Disincanto ~94s (stima) · mercante 86s · asta ~45s 27c netti", "75%  2-5 × Soul Dust", "Richiede Incantamento 75 (tu 120)" } })
	enchanting = nil
	structure("gear to sell", HELM, { head = "Vendilo al mercante | 86s", color = C.green, figure = C.gold,
		shift = { "Mercante 86s · asta ~45s 27c netti", "Un incantatore ne ricaverebbe ~94s" } })
	-- Worn: nothing to sell or disenchant.
	local location = C_Item.GetItemLocation
	C_Item.GetItemLocation = function(guid) return { IsEquipmentSlot = function() return guid == "Item-worn" end } end
	local t = mock.newTooltip(mock.link(HELM))
	mock.tooltipHooks[1](t, { id = HELM, guid = "Item-worn" })
	check(t.lines[1] == "Lo indossi" and same(t.colors[1].left, C.grey) and #t.lines <= 3, "a worn piece: information, grey: " .. joined(t.lines))
	C_Item.GetItemLocation = location
end

-- ----------------------------------------------------------------- an essence
do
	gearPrices(9000)
	structure("an essence worth converting", GREATER_MYSTIC, { head = "Convertila prima di vendere | +30s", color = C.green, figure = C.green,
		context = "3 Inferiori valgono più di 1 Superiore", shift = { "Prezzo | 30000c" } })
end

-- ------------------------------------------------------------------ a bargain
do
	gearPrices(9000)
	AzerothCapitalAppData.prices[4368] = { 570, 572, 1000 }
	AzerothCapitalAppData.deals = { { i = 4368, n = 1, max = 843, sell = 1012, name = "Flying Tiger Goggles" } }
	ns.Touch()
	structure("a bargain", 4368, { head = "Compra fino a 1, max 8s 43c | +1s 18c", color = C.green, figure = C.green, context = "Un'occasione: rivendila a 10s 12c",
		shift = { "Prezzo | 570c" } })
	-- With how the ones like it turned out: in the same line, whole on Shift.
	AzerothCapitalAppData.proof = { at = mock.now - 3600, steady = { 89, 581, false }, fast = { 93, 120, true } }
	ns.Touch()
	structure("a bargain with its proof", 4368, { head = "Compra fino a 1, max 8s 43c | +1s 18c", color = C.green, figure = C.green, context = "Un'occasione: rivendila a 10s 12c · 93 su 100 riuscite",
		shift = { "Occasioni come questa in questa casa d'aste negli ultimi 7 giorni: 93 su 100 sono tornate al prezzo di rivendita entro 3 giorni (120 seguite).", "Prezzo | 570c" } })
end

-- --------------------------------------------------------- a recipe item
do
	ns.Char().recipes = { [3170] = true }
	AzerothCapitalAppData = { version = 3, generated = mock.now - 600, market = ns.Scan.Market(), crafts = {}, shopping = {}, posts = {}, deals = {},
		prices = { [13517] = { 5000, 5200, 10 }, [118] = { 300, 310, 4000 } },
		recipes = { [13517] = { o = 118, n = "Minor Healing Potion", f = "alchemy", k = 55, p = 121, d = 400, c = 5000 } } }
	ns.Touch()
	structure("a recipe worth buying", 13517, { head = "Comprala | +1s 21c a creazione", color = C.green, figure = C.green, context = "Si ripaga in 42 creazioni",
		shift = { "Insegna | Minor Healing Potion", "Profitto a creazione | +121c" } })
	AzerothCapitalAppData.recipes[13517].p = -40
	ns.Touch()
	structure("a recipe that does not pay", 13517, { head = "Non comprarla: non rende | -40c a creazione", color = C.red, figure = C.red,
		shift = { "Insegna | Minor Healing Potion" } })
end

-- ------------------------------------------ a sealed crate, a raid consumable
do
	AzerothCapitalAppData = { version = 3, generated = mock.now - 600, market = ns.Scan.Market(), crafts = {}, shopping = {}, posts = {}, deals = {}, prices = { [CRATE] = { 2500, 2600, 30 } } }
	ns.Touch()
	local crateLine, raidLine = ns.CrateFavor.TooltipLine, ns.Raid.TooltipLine
	ns.CrateFavor.TooltipLine = function(id) if id == CRATE then return "Ultima consegna: +10 Favore del Mercante" end end
	structure("a sealed crate", CRATE, { head = "Prezzo | 2500c", color = { 0.82, 0.82, 0.82 }, figure = C.gold, context = "Ultima consegna: +10 Favore del Mercante", price = true,
		shift = { "Se ne vendono circa 3 al giorno", "Dati: " } })
	ns.Raid.TooltipLine = function(id) if id == FLASK then return "La tua serata di raid ne usa 3 · comprare 65s" end end
	structure("a raid consumable", FLASK, { head = "Tienilo per la serata di raid", color = C.grey, context = "La tua serata di raid ne usa 3 · comprare 65s", hint = false })
	ns.CrateFavor.TooltipLine, ns.Raid.TooltipLine = crateLine, raidLine
end

-- ---------------------------------------------------- what to mind first
do
	-- A new price level this week: the caution takes the one line of
	-- context, the verdict's own waits for Shift.
	AzerothCapitalAppData = { version = 3, generated = mock.now - 600, market = ns.Scan.Market(), prices = { [118] = { 900, 950, 1980 } }, shopping = {}, posts = {}, deals = {},
		crafts = { { spell = 2330, n = 5, profit = 6000, name = "Minor Healing Potion", sells = { d = 1.7, q = 319, v = 198 } } } }
	ns.Touch()
	local note = ns.History.LevelNote
	ns.History.LevelNote = function(id) if id == 118 then return "Nuovo livello di prezzo dal 17 dic" end end
	local t, s = structure("a caution before the verdict's why", 118, { head = "Crea 5 | +60s", color = C.green, figure = C.green, context = "Nuovo livello di prezzo dal 17 dic",
		shift = { "Si vende in ~2 giorni: 319 in vendita, 198 al giorno" } })
	check(same(t.colors[2].left, C.amber), "the caution in amber")
	ns.History.LevelNote = note
end

-- ------------------------------------------------- the colour code's figures
do
	check(N.Figure(6000, "gain") == "+60s" and same(select(2, N.Figure(6000, "gain")), C.green), "a gain: its sign, green")
	check(N.Figure(-116, "gain") == "-1s 16c" and same(select(2, N.Figure(-116, "gain")), C.red), "a loss: its sign, red")
	check(N.Figure(256, "net") == "2s 56c" and same(select(2, N.Figure(256, "net")), C.gold), "a net: no sign, gold")
	check(N.Figure(9400, "approx") == "~94s", "an estimate: «~»")
	check(N.Figure(0, "gain") == nil and N.Figure(0, "net") == nil and N.Figure(nil, "gain") == nil, "nothing: no number (never «+0c»)")
	check(N.HEX.green == "|cff66db80" and N.HEX.amber == "|cffffc24d" and N.HEX.red == "|cffff5c54" and N.HEX.grey == "|cff9e9e9e" and N.HEX.gold == "|cffd9b866", "the same colours as escape codes")
end

-- ------------------------------------------ a grey item: only under Shift
do
	local TUSK, CLAW = 990301, 990302
	mock.itemInfo[TUSK] = { "Demo Broken Tusk", 0, 20, 0, 5, 120, 15, 0, 0 }
	mock.itemInfo[CLAW] = { "Demo Sharp Claw", 1, 20, 0, 5, 120, 15, 0, 0 }
	mock.cachedItems[TUSK], mock.cachedItems[CLAW] = true, true
	AzerothCapitalAppData = { version = 3, generated = mock.now - 600, market = ns.Scan.Market(), prices = { [TUSK] = { 30, 30, 10 }, [CLAW] = { 30, 30, 10 } }, crafts = {}, shopping = {}, posts = {}, deals = {} }
	ns.Touch()
	check(tooltip(CLAW).lines[1] == "Vendilo al mercante | 1s 20c", "a white item a merchant pays more for: said: " .. joined(tooltip(CLAW).lines))
	check(#tooltip(TUSK).lines == 0, "a grey one: every player knows, no line at all: " .. joined(tooltip(TUSK).lines))
	check(tooltip(TUSK, { shift = true }).lines[1] == "Vendilo al mercante | 1s 20c", "under Shift, all of it: " .. joined(tooltip(TUSK, { shift = true }).lines))
	AzerothCapitalAppData = nil
	ns.Touch()
end

-- ------------------------------------- the hint goes once Shift is known
do
	AzerothCapitalAppData = { version = 3, generated = mock.now - 600, market = ns.Scan.Market(), prices = { [2449] = { 300, 320, 50 } }, crafts = {}, shopping = {}, posts = {}, deals = {} }
	ns.Touch()
	local clock, now = ns.Clock, ns.Clock() + 1000
	ns.Clock = function() return now end
	local kept = AzerothCapitalDB.hints
	AzerothCapitalDB.hints = nil
	local function last() local t = tooltip(2449) return t.lines[#t.lines] end
	check(last() == HINT, "the hint, for who does not know Shift yet")
	for k = 1, 3 do
		now = now + 61
		tooltip(2449, { shift = true })
		-- (The same moment: the game draws it again and again.)
		for _ = 1, 20 do now = now + 0.2 tooltip(2449, { shift = true }) end
		check(AzerothCapitalDB.hints.shift == k, "held " .. k .. " times, counted once each: " .. tostring(AzerothCapitalDB.hints.shift))
		now = now + 61
		if k < 3 then check(last() == HINT, "still there after " .. k) end
	end
	check(last() == "Se ne vendono circa 5 al giorno", "after three times it goes: " .. tostring(last()))
	AzerothCapitalAppData.generated = mock.now - 5 * 3600
	ns.Touch()
	local t = tooltip(2449)
	check(t.lines[#t.lines] == "Prezzi di 5 h fa" and same(t.colors[#t.lines].left, C.amber), "old prices still say so, alone: " .. joined(t.lines))
	now = now + 61
	tooltip(2449, { shift = true })
	check(AzerothCapitalDB.hints.shift == 3, "and nothing more is counted")
	ns.Clock, AzerothCapitalDB.hints, AzerothCapitalAppData = clock, kept, nil
	ns.Touch()
end

-- ------------------------------------------------------- in English
do
	ns.SetLanguage("en")
	AzerothCapitalAppData = { version = 3, generated = mock.now - 600, market = ns.Scan.Market(), prices = { [2449] = { 300, 320, 50 } }, crafts = {}, shopping = {}, posts = {}, deals = {} }
	ns.Touch()
	local t = tooltip(2449)
	check(t.lines[1] == "Price | 300c" and t.lines[2] == "About 5 sell a day" and t.lines[3] == "|cff666666Shift: details|r", "in English: " .. joined(t.lines))
	ns.SetLanguage("it")
end

-- ------------------------- the mouse still on an item, a merchant's window open
-- The game draws the tooltip under the mouse again five times a second.
-- Something the addon needs for it is an item the server never answers
-- for (a consumable of the raid night, say): it is asked for once, not at
-- each redraw, an answer that there is none does not have everything
-- worked out again, the text stays the same, and the addon never shows
-- the tooltip itself (the game does, right after). (Asked at each redraw,
-- with a bag and a merchant's window open, the tooltip flickered.)
do
	local GONE = 999771
	mock.itemInfo[GONE] = nil
	AzerothCapitalAppData = { version = 3, generated = mock.now - 600, market = ns.Scan.Market(), prices = { [2449] = { 300, 320, 50 }, [GONE] = { 500, 520, 5 } }, crafts = {}, shopping = {}, posts = {}, deals = {} }
	local c = ns.Char()
	local before = c.raid
	mock.installBlizzardFrames()
	mock.npc = { guid = "Creature-0-1-0-1-990001-0000", name = "Mercante (demo)" }
	local shop = ns.MerchantStamp()
	mock.openMerchant()
	local now = 5000
	local clock, getTime = ns.Clock, GetTime
	ns.Clock = function() return now end
	local asked, load = {}, C_Item.RequestLoadItemDataByID
	C_Item.RequestLoadItemDataByID = function(id) asked[#asked + 1] = id end
	-- (From here on: opening the merchant reads the raid nights' items too.)
	c.raid = { { d = "2026-12-16", at = mock.now - 86400, r = { [409] = "Molten Core" }, u = { [GONE] = 3 } } }
	ns.Moved()
	local worked, price = 0, ns.GetPrice
	ns.GetPrice = function(id) if id == 2449 then worked = worked + 1 end return price(id) end
	ns.Perf.Reset()
	local tt = mock.newTooltip(mock.link(2449))
	local shows, texts, answered = 0, {}, 0
	tt.Show = function() shows = shows + 1 end
	for _ = 1, 50 do -- ten seconds
		now = now + 0.2
		tt.lines, tt.colors = {}, {}
		mock.tooltipHooks[1](tt, { id = 2449 })
		texts[joined(tt.lines)] = true
		-- The server's answer to each request: no such item.
		while answered < #asked do
			answered = answered + 1
			mock.fire("ITEM_DATA_LOAD_RESULT", asked[answered], false)
			mock.fire("GET_ITEM_INFO_RECEIVED", asked[answered], false)
		end
	end
	local n = 0
	for _ in pairs(texts) do n = n + 1 end
	check(#asked == 1 and asked[1] == GONE, "an item's data is asked for once, not at every redraw: " .. #asked .. " times")
	check(n == 1, "the text stays the same: " .. n .. " texts")
	check(shows == 0, "the addon never shows the tooltip itself: " .. shows .. " times")
	check(worked <= 11 * 3, "worked out once a second, not at every redraw: " .. worked .. " reads of the price")
	check(ns.tooltipStill.n == 49 and ns.tooltipStill.changed == 0, "counted for /ac perf: 49 redraws, none changed")
	check(has(table.concat(ns.Perf.Report(), "\n"), "ridisegnato 49 volte, testo cambiato 0 · dati chiesti al server 1"), "and said there")
	-- A minute later once more, three times in all; then never again.
	for _ = 1, 6 do
		now = now + 61
		ns.RequestItem(GONE)
		ns.RequestItem(GONE)
	end
	check(#asked == 3, "again a minute later, three times in all: " .. #asked)
	-- Data that did come: worked out again at once.
	local stamp = ns.Stamp()
	mock.fire("ITEM_DATA_LOAD_RESULT", 2449, false)
	check(ns.Stamp() == stamp, "an answer that there is no data changes nothing")
	mock.fire("ITEM_DATA_LOAD_RESULT", 2449, true)
	check(ns.Stamp() ~= stamp, "data that came does")
	-- A text that did change while the mouse stayed is counted.
	tt.lines, tt.colors = {}, {}
	mock.tooltipHooks[1](tt, { id = 2449 })
	AzerothCapitalAppData.prices[2449] = { 310, 320, 50 }
	ns.Touch()
	mock.tooltipHooks[1](tt, { id = 2449 })
	check(ns.tooltipStill.changed == 1 and ns.tooltipStill.item == 2449, "a text that changed under the mouse is counted, with its item")
	ns.Perf.Reset()
	check(ns.tooltipStill.n == 0 and ns.tooltipStill.changed == 0 and ns.itemRequests == 0, "/ac perf reset: from zero")
	-- The game's comparison with what you wear stays the game's.
	local worn = mock.newTooltip(mock.link(2449))
	worn.CompareHeader = {}
	mock.tooltipHooks[1](worn, { id = 2449 })
	check(#worn.lines == 0, "no line in the game's comparison tooltips")
	-- The merchant's window telling of itself again, with nothing new:
	-- nothing built from the merchants is built again.
	local first = ns.MerchantStamp()
	check(first == shop + 1, "a merchant seen for the first time: built")
	mock.now = mock.now + 1
	ns.CaptureMerchant()
	check(ns.MerchantStamp() == first, "the same goods again: nothing to build again")
	mock.merchant[1].price = (mock.merchant[1].price or 0) + 7
	ns.CaptureMerchant()
	check(ns.MerchantStamp() == first + 1, "a price that moved: built again")
	mock.merchant[1].price = mock.merchant[1].price - 7
	mock.closeMerchant()
	mock.npc = nil
	ns.Clock, GetTime, C_Item.RequestLoadItemDataByID, ns.GetPrice, c.raid = clock, getTime, load, price, before
	ns.Touch()
end

io.write(string.format("tooltip structure tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
