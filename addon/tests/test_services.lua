-- Enchanting requests and services (Services.lua), with Lua 5.1:
--
--   cd addon/tests && lua5.1 test_services.lua
--
-- An enchanter on an Italian client: requests read from the chat in
-- English and Italian (words, numbers, links to a spell, an enchant and a
-- recipe item), other enchanters' advertisements and the player's own
-- messages left out, nothing read under the game's chat lockdown or an
-- addon restriction other than combat's, a secret value left out; the rank
-- by the number its description says, the highest without one, a
-- description the client has not given yet (then given); the same ask
-- once, a request gone after 15 minutes, thirty at most; the panel's rows
-- (materials held or missing at today's prices, the price lines without a
-- tip history and with the median of three services), the reply and the
-- ad written in the chat box and never sent, the panel opening by itself
-- but never in combat (after it), the option and the sound; the line under
-- the trade window, services logged on completion (the game's message, or
-- both accepts then the window closing), none for a cancelled trade, no
-- other player's name or message kept; the self-test, /ac ench, the
-- minimap's line, English; no glyph the game's fonts lack.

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

local mock = dofile("wow_mock.lua")

-- Every text the player reads, for the glyph check at the end.
local seen = {}
local function saw(t) if type(t) == "string" then seen[#seen + 1] = t end return t end

-- An enchanter: Incantamento 250 (the game's skill line 333).
function GetProfessions() return 1, nil, nil, nil, nil end
function GetProfessionInfo(i)
	if i == 1 then return "Incantamento", 1, 250, 300, 0, 0, 333 end
end
-- The game's addon restrictions (as test_sessions.lua).
local restrictions = {}
Enum.AddOnRestrictionType = { Combat = 0, Encounter = 1, Map = 4 }
C_RestrictedActions = { IsAddOnRestrictionActive = function(kind) return restrictions[kind] == true end }
local combat = false
function InCombatLockdown() return combat end

local ns = mock.loadAddon("../AzerothCapital")
mock.fire("ADDON_LOADED", "AzerothCapital")
mock.fire("PLAYER_LOGIN")
AzerothCapitalDB.settings.autoScan = false
local S = ns.Services
local ME = mock.player.guid

-- ---------------------------------------------------------------- data

-- Materials, with Italian names (the client is itIT).
local DUST, SOUL, VISION, DREAM, SHARD, ORB, ILLUSION, BOOTS = 10940, 11083, 11137, 11176, 14344, 12811, 16204, 990901
local NAMES = { [DUST] = "Polvere Strana", [SOUL] = "Polvere d'Anima", [VISION] = "Polvere di Visione", [DREAM] = "Polvere di Sogno",
	[SHARD] = "Frammento Brillante Grande", [ORB] = "Orbe Virtuoso", [ILLUSION] = "Polvere Illusoria", [BOOTS] = "Stivali del Cliente" }
for id, name in pairs(NAMES) do
	mock.itemInfo[id] = { name, 1, 50, 0, 20, 0, 7, 12, 0 }
	mock.cachedItems[id] = true
end
-- Holdings: the bags, and the bank on top.
local bags, bank = {}, {}
C_Item.GetItemCount = function(id, withBank) return (bags[id] or 0) + (withBank and (bank[id] or 0) or 0) end

-- The enchants the profession window recorded, and what the client says
-- of each; 13501 and 13648 have no text yet.
local RECIPES = {
	[7867] = { "Enchant Boots - Minor Agility", { { DUST, 6 } }, "Permanently enchant boots to increase Agility by 1." },
	[13637] = { "Enchant Boots - Lesser Agility", { { SOUL, 2 } }, "Permanently enchant boots to increase Agility by 3." },
	[13935] = { "Enchant Boots - Agility", { { VISION, 2 } }, "Permanently enchant boots to increase Agility by 5." },
	[20023] = { "Enchant Boots - Greater Agility", { { DREAM, 8 } }, "Permanently enchant boots to increase Agility by 7." },
	[20020] = { "Enchant Boots - Greater Stamina", { { DREAM, 10 } }, "Permanently enchant boots to increase Stamina by 7." },
	[20034] = { "Enchant Weapon - Crusader", { { SHARD, 4 }, { ORB, 2 } }, "Permanently enchant a melee weapon so that often when attacking in melee it heals for 75 to 125 and increases Strength by 100 for 15 sec." },
	[20025] = { "Enchant Chest - Greater Stats", { { ILLUSION, 5 }, { SHARD, 2 } }, "Permanently enchant a piece of chest armor to grant +4 to all stats." },
	[13501] = { "Enchant Bracer - Lesser Stamina", { { SOUL, 2 } }, nil },
	[13648] = { "Enchant Bracer - Stamina", { { SOUL, 6 } }, nil },
	-- Recorded, not learned.
	[20011] = { "Enchant Bracer - Superior Stamina", { { ILLUSION, 15 } }, "Permanently enchant bracers to increase Stamina by 9." },
}
AzerothCapitalDB.effects = {}
local c = ns.Char()
c.recipes = {}
for spell, r in pairs(RECIPES) do
	AzerothCapitalDB.effects[spell] = { name = r[1], prof = "Enchanting", r = r[2] }
	mock.spellText[spell] = r[3]
	if spell ~= 20011 then c.recipes[spell] = true end
end
-- Today's prices: a scan of this house.
local PRICE = { [DUST] = 50, [SOUL] = 300, [VISION] = 600, [DREAM] = 3000, [SHARD] = 12000, [ORB] = 40000, [ILLUSION] = 5000 }
do
	local items = {}
	for id, p in pairs(PRICE) do items[id] = { p, 100, 10, p, { p, 100 } } end
	AzerothCapitalDB.scan = { at = mock.now - 60, market = ns.Scan.Market(), listings = 100, items = items }
end

local function trade(text, sender, o)
	o = o or {}
	mock.chat(o.event or "CHAT_MSG_CHANNEL", text, sender, { channel = o.channel or 2, index = o.index or 2, base = o.base or "Trade", guid = o.guid })
end
local function rows() return S.Active() end
local function rowOf(name, spell)
	for _, r in ipairs(S.Active()) do
		if r.name == name and (spell == nil or r.spell == spell) then return r end
	end
end
local function reset()
	S.list = {}
	if S.frame then S.frame:Hide() end
end

-- -------------------------------------------------------- reading alone

do
	local function generic(text, lang)
		local r = S.Read(text)
		return r and not r.seller and r.generic and (lang == nil or r.lang == lang)
	end
	check(generic("LF enchanter", "en") and generic("LF ench pls", "en") and generic("need enchant", "en") and generic("WTB enchant", "en") and generic("any enchanter?", "en"),
		"generic asks in English")
	check(generic("cerco incantatore", "it") and generic("serve incantamento", "it") and generic("C'è un incantatore?", "it"), "and in Italian")
	local r = S.Read("LF +7 agi boots")
	check(#r.asks == 1 and r.asks[1].slot == "boots" and r.asks[1].stat == "agility" and r.asks[1].n == 7 and r.lang == "en", "a slot, a stat and a number")
	r = S.Read("cerco incantamento stivali agilità +7")
	check(#r.asks == 1 and r.asks[1].slot == "boots" and r.asks[1].stat == "agility" and r.asks[1].n == 7 and r.lang == "it", "in Italian, the number after the stat")
	r = S.Read("mi serve tempra sui bracciali")
	check(#r.asks == 1 and r.asks[1].slot == "bracer" and r.asks[1].stat == "stamina" and r.asks[1].n == nil, "no number")
	r = S.Read("LF crusader +7 agi boots and +5 stats chest")
	check(#r.asks == 3 and r.asks[1].stat == "crusader" and r.asks[1].slot == "weapon" and r.asks[1].n == nil and r.asks[2].n == 7 and r.asks[3].slot == "chest" and r.asks[3].n == 5,
		"three asks in one message, each with its number")
	r = S.Read("LF crusader on my 2h")
	check(r.asks[1] and r.asks[1].slot == "twohand", "a two-hander")
	check(#S.Read("these boots have +7 agi").asks == 0 and #S.Read("nice boots").asks == 0 and not S.Read("LFM SM cath need tank").generic, "remarks and groups are no request")
	r = S.Read("LF |cffffd000|Hspell:20023:0|h[Enchant Boots - Greater Agility]|h|r")
	check(#r.links == 1 and r.links[1].spell == 20023 and #r.asks == 0, "a spell link, its text not read as words")
	r = S.Read("|Henchant:20034|h[Enchanting: Enchant Weapon - Crusader]|h anyone?")
	check(r.links[1] and r.links[1].spell == 20034 and r.links[1].name == "Enchant Weapon - Crusader", "an enchant link")
	r = S.Read("|cff1eff00|Hitem:16252::::::::60:::::|h[Formula: Enchant Weapon - Crusader]|h|r anyone?")
	check(r.links[1] and r.links[1].item == 16252 and r.links[1].name == "Enchant Weapon - Crusader", "a recipe item: the enchant it teaches")
	-- Other enchanters.
	for _, text in ipairs({ "Enchanter LFW, your mats + tips", "WTS enchants: crusader, +7 agi boots, +5 stats chest", "offro incantamenti, con i tuoi materiali",
		"vendo incantamenti", "enchanter LF work", "who needs enchants? crusader, agi boots", "crusader, +7 agi boots, +5 stats chest, your mats",
		"|Htrade:Player-1:333:333|h[Enchanting]|h", "|Hspell:20023|h[A]|h |Hspell:20034|h[B]|h |Hspell:20025|h[C]|h" }) do
		check(S.Read(text).seller, "an advertisement: " .. text)
	end
	check(not S.Read("LF enchanter, my mats").seller, "a buyer's mats are no advertisement")
	check(S.Read("hey can you enchant?", true).generic and not S.Read("hey can you enchant?").generic, "a whisper naming enchanting asks the player; in a channel it is no ask")
end

-- ------------------------------------------------------ matching a rank

do
	local m = S.Match({ slot = "boots", stat = "agility", n = 7 })
	check(m and m.spell == 20023, "+7 agi boots: the rank that gives 7")
	m = S.Match({ slot = "boots", stat = "agility", n = 3 })
	check(m and m.spell == 13637, "+3: the lesser one")
	m = S.Match({ slot = "boots", stat = "agility" })
	check(m and m.spell == 20023, "no number: the highest rank known")
	check(S.Match({ slot = "boots", stat = "agility", n = 9 }) == nil, "a rank not known: none")
	check(S.Match({ slot = "bracer", stat = "stamina", n = 9 }) ~= nil and select(2, S.Match({ slot = "bracer", stat = "stamina", n = 9 })) == true,
		"descriptions not given yet: the highest rank known, to check")
	m = S.Match({ slot = "twohand", stat = "crusader" })
	check(m and m.spell == 20034, "a weapon's enchant fits a two-hander")
	local r = S.Recipe(20025)
	check(r.slot == "chest" and r.stat == "stats" and r.bonus == 4, "a recipe read from its name and description")
end

-- --------------------------------------------------------- through chat

do
	reset()
	trade("LF +7 agi boots", "Buyer-Realm")
	local row = rowOf("Buyer")
	check(#rows() == 1 and row and row.spell == 20023 and row.who == "Buyer-Realm" and row.where == "Commercio" and row.lang == "en", "a request from Trade: " .. tostring(row and row.spell))
	check(S.frame and S.frame:IsShown(), "the panel opens by itself for an enchanter")
	-- Italian, with a number after the stat.
	trade("cerco incantamento stivali agilità +3", "Cliente")
	check(rowOf("Cliente") and rowOf("Cliente").spell == 13637 and rowOf("Cliente").lang == "it", "in Italian: the rank of +3")
	-- A link to a spell, an enchant, a recipe item; one not known.
	trade("anyone? |Hspell:20034|h[Enchant Weapon - Crusader]|h", "Linker", { channel = 1, index = 1, base = "General" })
	check(rowOf("Linker") and rowOf("Linker").spell == 20034 and rowOf("Linker").where == "Generale", "a spell link, in General")
	trade("|cff1eff00|Hitem:16248::::::::60:::::|h[Formula: Enchant Chest - Greater Stats]|h|r pls", "Formula", { channel = 26, index = 4, base = "LookingForGroup" })
	check(rowOf("Formula") and rowOf("Formula").spell == 20025 and rowOf("Formula").where == "Cerca gruppo", "a recipe item's link, in LookingForGroup")
	trade("LF |Hspell:20011|h[Enchant Bracer - Superior Stamina]|h", "Unknown")
	check(rowOf("Unknown") == nil, "an enchant not known: nothing listed")
	-- A whisper, say, yell, another channel.
	mock.chat("CHAT_MSG_WHISPER", "ciao, mi fai crociato?", "Sussurro")
	check(rowOf("Sussurro") and rowOf("Sussurro").spell == 20034 and rowOf("Sussurro").where == "sussurro", "a whisper")
	mock.chat("CHAT_MSG_SAY", "need +4 stats chest pls", "Vicino")
	mock.chat("CHAT_MSG_YELL", "ANY ENCHANTER?", "Urlo")
	check(rowOf("Vicino") and rowOf("Vicino").spell == 20025 and rowOf("Urlo") and rowOf("Urlo").generic, "say and yell")
	trade("LF enchanter for boots", "Altro", { channel = 0, index = 5, base = "Servizi" })
	check(rowOf("Altro") and rowOf("Altro").generic and rowOf("Altro").where == "Servizi", "any channel, by its base name")
	-- Left out: sellers, the player's own messages, by name or GUID.
	local before = #rows()
	trade("WTS enchants: crusader, +7 agi boots, +5 stats chest", "Seller")
	trade("Enchanter LFW pst, your mats + tip", "Seller2")
	trade("LF +7 agi boots", "Liraen")
	trade("LF enchanter", "Somealt", { guid = ME })
	check(#rows() == before and rowOf("Seller") == nil, "sellers and the player's own messages are left out")
	-- Secret values, the game's chat lockdown, a restriction.
	issecretvalue = function(v) return v == "LF ench, secret" end
	trade("LF ench, secret", "Secret")
	issecretvalue = nil
	check(rowOf("Secret") == nil and S.secret == 1, "a secret value is left out")
	mock.chatLockdown = true
	trade("LF enchanter", "Locked")
	mock.chatLockdown = false
	check(rowOf("Locked") == nil and S.skipped == 1 and S.skipWhy == "chat", "nothing read in the chat lockdown")
	restrictions[1] = true
	trade("LF enchanter", "Encounter")
	restrictions[1] = nil
	check(rowOf("Encounter") == nil and S.skipped == 2 and S.skipWhy == "Encounter", "nor under a restriction")
	restrictions[0] = true
	trade("LF enchanter", "Fighting")
	restrictions[0] = nil
	check(rowOf("Fighting") ~= nil, "combat's own restriction does not stop it")
	check(#mock.chatSent == 0, "nothing sent")
end

-- ---------------------------------------- the same ask, expiry, the cap

do
	reset()
	local T0 = mock.now
	trade("LF +7 agi boots", "Buyer")
	local first = rowOf("Buyer")
	S.frame:Hide()
	mock.now = T0 + 120
	trade("LF +7 agi boots!!", "Buyer")
	check(#rows() == 1 and rowOf("Buyer") == first and first.last == T0 + 120 and not S.frame:IsShown(), "the same ask two minutes later: one request, the panel not opened again")
	mock.now = T0 + 120 + 301
	trade("LF +7 agi boots", "Buyer")
	check(#rows() == 1 and rowOf("Buyer") ~= first and S.frame:IsShown(), "after five minutes it is a new request")
	-- A generic ask, then the same player's specific one: one row.
	trade("cerco incantatore", "Cliente")
	check(rowOf("Cliente").generic, "a generic ask is listed")
	trade("stivali agilità +7 per favore", "Cliente")
	check(#rows() == 2 and not rowOf("Cliente").generic and rowOf("Cliente").spell == 20023, "the specific ask takes its place")
	trade("LF enchanter", "Cliente")
	check(#rows() == 2, "and a generic ask beside it adds nothing")
	-- Gone after 15 minutes.
	mock.now = mock.now + 901
	check(#rows() == 0 and S.Count() == 0, "15 minutes later the requests are gone")
	-- Thirty at most, the oldest leave.
	for i = 1, 35 do
		mock.now = mock.now + 1
		trade("LF enchanter", "Player" .. i)
	end
	check(#S.list == 30 and rowOf("Player1") == nil and rowOf("Player35") ~= nil, "thirty at most: " .. #S.list)
	reset()
end

-- ------------------------------------------------- materials and price

local GREATER_AGI = 8 * 3000
do
	reset()
	local m = S.Materials(20023)
	check(m and m.cost == GREATER_AGI and not m.all and #m.missing == 1 and m.missing[1].n == 8 and m.missingCost == GREATER_AGI, "nothing held: all missing, at today's value")
	check(S.MaterialsText(m) == "mancano: 8 Polvere di Sogno (2g 40s)", "said: " .. S.MaterialsText(m))
	bags[DREAM] = 5
	bank[DREAM] = 1
	m = S.Materials(20023)
	check(S.MaterialsText(m) == "mancano: 2 Polvere di Sogno (60s)", "some held, bank included: " .. S.MaterialsText(m))
	bank[DREAM] = 3
	check(S.MaterialsText(S.Materials(20023)) == "hai tutto (in parte in banca o nella posta) · valore 2g 40s", "all held, some in the bank: " .. S.MaterialsText(S.Materials(20023)))
	bags[DREAM], bank[DREAM] = 10, nil
	check(S.MaterialsText(S.Materials(20023)) == "hai tutto · valore 2g 40s", "all in the bags")
	-- Crusader: two materials, the one valuation's figure.
	m = S.Materials(20034)
	check(m.cost == 4 * 12000 + 2 * 40000, "two materials: " .. tostring(m.cost))
	-- No services yet: the tip as the client likes.
	local lines = S.PriceLines(S.Materials(20023))
	check(lines[1] == "Con i tuoi materiali: mancia libera" and lines[2] == "Con i miei: almeno 2g 40s + mancia", "the price lines: " .. table.concat(lines, " / "))
	check(#S.PriceLines(nil) == 1, "a generic ask: the first line only")
	-- A material with no price.
	PRICE[ORB] = nil
	AzerothCapitalDB.scan.items[ORB] = nil
	lines = S.PriceLines(S.Materials(20034))
	check(lines[2] == "Con i miei: prezzo non noto di Orbe Virtuoso", "a price missing: " .. tostring(lines[2]))
	AzerothCapitalDB.scan.items[ORB] = { 40000, 100, 10, 40000, { 40000, 100 } }
end

-- --------------------------------------------- the panel, reply and ad

do
	reset()
	bags[DREAM] = 10
	trade("LF +7 agi boots", "Buyer-Realm")
	local f = S.frame
	check(f:IsShown() and AzerothCapitalEnchanting == f, "the panel")
	local b = f.rows[1]
	check(has(saw(b.head:GetText()), "Buyer · adesso · Commercio"), "who asks, when, where: " .. tostring(b.head:GetText()))
	check(has(saw(b.ask:GetText()), "«LF +7 agi boots»") and has(b.ask:GetText(), "Enchant Boots - Greater Agility"), "the request and the enchant: " .. tostring(b.ask:GetText()))
	check(has(saw(b.mats:GetText()), "hai tutto · valore 2g 40s"), "the materials: " .. tostring(b.mats:GetText()))
	check(saw(b.price:GetText()) == "Con i tuoi materiali: mancia libera · Con i miei: almeno 2g 40s + mancia", "the price: " .. tostring(b.price:GetText()))
	check(b.tip and has(table.concat(b.tip, "\n"), "8 Polvere di Sogno: ne hai 10"), "the tooltip: the full text and each material")
	for _, l in ipairs(b.tip) do saw(l) end
	-- The reply: in the chat box, in the request's language, never sent.
	mock.chatOpened = {}
	check(b.reply:Click(), "Reply")
	local w = mock.chatOpened[1]
	check(w and w.to == "Buyer-Realm" and saw(w.text) == "Hi! I can do Enchant Boots - Greater Agility. With your materials: tip as you like. With mine: at least 2g 40s + tip. Open a trade whenever you like.",
		"the whisper written for the player to send: " .. tostring(w and w.text))
	check(#mock.chatSent == 0, "nothing sent")
	mock.now = mock.now + 130
	trade("cerco incantatore", "Cliente")
	check(f.rows[1].row.name == "Cliente" and has(saw(f.rows[1].ask:GetText()), "generico"), "the newest first; a generic ask: " .. tostring(f.rows[1].ask:GetText()))
	check(has(saw(f.rows[2].head:GetText()), "Buyer · 2 minuti fa"), "the age moves on: " .. tostring(f.rows[2].head:GetText()))
	f.rows[1].reply:Click()
	check(saw(mock.chatOpened[2].text) == "Ciao! Sono un incantatore: cosa ti serve? Con i tuoi materiali: mancia libera.", "in Italian for an Italian ask: " .. tostring(mock.chatOpened[2].text))
	-- The old global where the client lacks ChatFrameUtil.
	local util = ChatFrameUtil
	ChatFrameUtil = nil
	f.rows[2].reply:Click()
	local old = mock.chatOpened[3]
	check(old and old.old and old.text:sub(1, 16) == "/w Buyer-Realm H", "without ChatFrameUtil: the old chat box, a /w line: " .. tostring(old and old.text))
	ChatFrameUtil = util
	-- × dismisses a row.
	f.rows[1].dismiss:Click()
	check(#rows() == 1 and rows()[1].name == "Buyer", "× takes a request away")
	-- The ad: the best rank of each enchant, the costliest materials first.
	mock.chatOpened = {}
	f.ad:Click()
	local ad = mock.chatOpened[1]
	check(ad and saw(ad.text) == "/2 Incantatore disponibile: Weapon Crusader, Chest Greater Stats, Boots Greater Stamina, Boots Greater Agility, Bracer Stamina. Con i tuoi materiali: mancia. Sussurrami!",
		"the ad for Trade: " .. tostring(ad and ad.text))
	-- The Trade channel's number, as the game numbered it in a message.
	trade("hello", "Someone", { index = 5 })
	ns.Command("ench ad")
	check(mock.chatOpened[2] and mock.chatOpened[2].text:sub(1, 3) == "/5 ", "/ac ench ad, on the Trade channel's number: " .. tostring(mock.chatOpened[2] and mock.chatOpened[2].text))
	S.tradeIndex = nil
	check(#mock.chatSent == 0, "nothing ever sent")
	-- The wheel scrolls past five.
	for i = 1, 7 do trade("LF enchanter", "Many" .. i) end
	check(has(saw(f.more:GetText()), "1-5 di 8"), "more than five: " .. tostring(f.more:GetText()))
	f.OnMouseWheel(f, -1)
	check(S.offset == 1 and has(f.more:GetText(), "2-6 di 8"), "the wheel scrolls")
	reset()
end

-- ------------------------------------- opening by itself, combat, sound

do
	reset()
	check(S.AutoOpen() and AzerothCapitalDB.settings.enchOpen == nil, "on by default for an enchanter")
	combat = true
	local sounds = mock.sounds
	trade("LF +7 agi boots", "Fighter")
	check(not S.frame:IsShown() and S.pendingOpen, "never in combat")
	check(mock.sounds == sounds, "no sound by default")
	combat = false
	mock.fire("PLAYER_REGEN_ENABLED")
	check(S.frame:IsShown() and not S.pendingOpen, "after combat it opens")
	-- The option.
	S.frame:Hide()
	ns.Options.Toggle("enchOpen")
	check(AzerothCapitalDB.settings.enchOpen == false and not S.AutoOpen(), "the option turns it off")
	trade("LF enchanter", "Quiet")
	check(not S.frame:IsShown() and rowOf("Quiet"), "listed, not opened")
	ns.Options.Toggle("enchOpen")
	check(AzerothCapitalDB.settings.enchOpen == nil and S.AutoOpen(), "back to automatic")
	-- The sound, off by default.
	check(not ns.Options.State("enchSound"), "the sound is off by default")
	ns.Options.Toggle("enchSound")
	trade("LF enchanter", "Loud")
	check(mock.sounds == sounds + 1, "on: a sound with a new request")
	ns.Options.Toggle("enchSound")
	check(AzerothCapitalDB.settings.enchSound == nil, "and off again")
	-- A character without Enchanting: off by default, nothing read.
	local profs = GetProfessions
	local known = c.recipes
	GetProfessions = function() return nil end
	c.recipes = {}
	check(not S.Enchanter() and not S.AutoOpen(), "off for a character without Enchanting")
	trade("LF enchanter", "Nobody")
	check(rowOf("Nobody") == nil, "nothing listed without Enchanting")
	GetProfessions, c.recipes = profs, known
	reset()
end

-- --------------------------------------------- a description given late

do
	reset()
	trade("LF +3 stam bracers", "Early")
	local row = rowOf("Early")
	check(row and row.spell == 13648 and row.unsure, "no description yet: the highest rank known, to check")
	S.Show()
	check(has(S.frame.rows[1].ask:GetText(), "(grado da verificare)"), "said on the row: " .. tostring(S.frame.rows[1].ask:GetText()))
	mock.spellText[13501] = "Permanently enchant bracers to increase Stamina by 3."
	mock.spellText[13648] = "Permanently enchant bracers to increase Stamina by 5."
	mock.fire("SPELL_TEXT_UPDATE", 13648)
	trade("LF +3 stam bracers", "Later")
	row = rowOf("Later")
	check(row and row.spell == 13501 and not row.unsure, "once given, the rank that says it")
	reset()
end

-- -------------------------------------------------- the trade window

local function openTrade(partner)
	mock.npc = partner and { name = partner } or nil
	mock.trade = { target = {}, player = {}, targetMoney = 0, playerMoney = 0 }
	mock.fire("TRADE_SHOW")
end
local function put(slot, e)
	mock.trade.target[slot] = e
	mock.fire("TRADE_TARGET_ITEM_CHANGED", slot)
end
local function services() return AzerothCapitalDB.characters[ME].services or {} end

do
	reset()
	bags[DREAM] = 10
	-- A trade with a player who asked: one line under the window.
	trade("LF +7 agi boots", "Buyer-Realm")
	openTrade("Buyer")
	local line = S.tradeFrame and S.tradeFrame:IsShown() and S.tradeFrame.text:GetText()
	check(saw(line) == "Buyer ha chiesto: «LF +7 agi boots» · Enchant Boots - Greater Agility · materiali: ricevuti nessuno; mancano 8 Polvere di Sogno", "the trade line: " .. tostring(line))
	put(1, { id = DREAM, n = 5 })
	line = S.tradeFrame.text:GetText()
	check(saw(line) == "Buyer ha chiesto: «LF +7 agi boots» · Enchant Boots - Greater Agility · materiali: ricevuti 5/8 Polvere di Sogno; mancano 3 Polvere di Sogno", "materials put in: " .. tostring(line))
	put(2, { id = DREAM, n = 3 })
	check(has(saw(S.tradeFrame.text:GetText()), "materiali: tutti ricevuti"), "all received: " .. tostring(S.tradeFrame.text:GetText()))
	-- The enchant on the item not traded, the money, both accept, closed:
	-- a service (both accepts, then the window closing).
	put(7, { id = BOOTS, n = 1, ench = "Enchant Boots - Greater Agility" })
	mock.trade.targetMoney = 5000
	mock.fire("TRADE_MONEY_CHANGED")
	mock.fire("TRADE_ACCEPT_UPDATE", 1, 0)
	mock.fire("TRADE_ACCEPT_UPDATE", 1, 1)
	mock.fire("TRADE_CLOSED")
	mock.fire("TRADE_CLOSED")
	local e = services()[1]
	check(#services() == 1 and e.s == 20023 and e.e == "Enchant Boots - Greater Agility" and e.m == 5000 and e.r[DREAM] == 8 and e.mats == "client" and e.t == 5000,
		"a service logged: " .. tostring(e and e.mats) .. " " .. tostring(e and e.t))
	check(not S.tradeFrame:IsShown() and rowOf("Buyer") == nil, "the line goes; the player served leaves the panel")
	check(S.completion == "accepts", "completion by the accepts (not verified on the client)")
	-- No services before: a tip «libera»; the game's message after the
	-- accepts adds nothing.
	mock.fire("UI_INFO_MESSAGE", 0, "Trade complete.")
	check(#services() == 1, "the message after the accepts: still one")

	-- The game's message, before the window closes; the player's own
	-- materials: the tip is the money less what they are worth.
	openTrade("Nobody")
	check(not S.tradeFrame:IsShown(), "no line for a player who asked nothing")
	put(7, { id = BOOTS, n = 1, ench = "Enchant Boots - Greater Agility" })
	mock.trade.targetMoney = 30000
	mock.fire("TRADE_MONEY_CHANGED")
	mock.fire("TRADE_ACCEPT_UPDATE", 1, 0)
	mock.fire("UI_INFO_MESSAGE", 0, "Trade complete.")
	mock.fire("TRADE_CLOSED")
	e = services()[2]
	check(#services() == 2 and e.mats == "own" and e.v == GREATER_AGI and e.t == 30000 - GREATER_AGI and e.r == nil, "own materials: tip = money less their value: " .. tostring(e and e.t))
	check(S.completion == "message", "completion by the game's message")

	-- Cancelled: nothing.
	openTrade("Buyer")
	put(1, { id = DREAM, n = 8 })
	put(7, { id = BOOTS, n = 1, ench = "Enchant Boots - Greater Agility" })
	mock.fire("TRADE_ACCEPT_UPDATE", 1, 0)
	mock.fire("TRADE_CLOSED")
	mock.fire("UI_INFO_MESSAGE", 0, "Trade cancelled.")
	check(#services() == 2, "a cancelled trade is not logged")
	-- Both accepted, then the game says it failed: nothing.
	local after = C_Timer.After
	local waiting
	C_Timer.After = function(_, f) waiting = f end
	openTrade("Buyer")
	put(7, { id = BOOTS, n = 1, ench = "Enchant Boots - Greater Agility" })
	mock.fire("TRADE_ACCEPT_UPDATE", 1, 1)
	mock.fire("TRADE_CLOSED")
	GetGameMessageInfo = function(kind) return ({ [41] = "ERR_TRADE_TARGET_BAG_FULL", [40] = "ERR_TRADE_COMPLETE" })[kind] end
	mock.fire("UI_ERROR_MESSAGE", 41, "Their bags are full.")
	waiting()
	check(#services() == 2, "both accepted, then a failure: not logged")
	-- A trade with nothing enchanted: nothing.
	openTrade("Buyer")
	put(1, { id = DREAM, n = 8 })
	mock.trade.targetMoney = 100
	mock.fire("TRADE_MONEY_CHANGED")
	mock.fire("UI_INFO_MESSAGE", 40, "Trade done (any text)")
	mock.fire("TRADE_CLOSED")
	check(#services() == 2, "no enchantment on the item not traded: no service")
	C_Timer.After = after
	-- Part of the materials, by the message's name; the enchant told by the
	-- cast when the window does not name it.
	trade("LF +7 agi boots", "Mixed")
	openTrade("Mixed")
	put(1, { id = DREAM, n = 5 })
	put(7, { id = BOOTS, n = 1 })
	mock.fire("UNIT_SPELLCAST_SUCCEEDED", "player", "cast-1", 20023)
	mock.trade.targetMoney = 12000
	mock.fire("TRADE_MONEY_CHANGED")
	mock.fire("UI_INFO_MESSAGE", 40, "Trade done (any text)")
	mock.fire("TRADE_CLOSED")
	e = services()[3]
	check(#services() == 3 and e.s == 20023 and e.mats == "mixed" and e.v == 3 * 3000 and e.t == 12000 - 9000 and e.e == "Enchant Boots - Greater Agility", "mixed materials, by the cast: " .. tostring(e and e.t))
	GetGameMessageInfo = nil
	-- Three services: the tip is their median (5000, 6000, 3000).
	check(S.TipMedian() == 5000 and S.TipText() == "mancia (di solito 50s)", "the median tip: " .. tostring(S.TipMedian()))
	local lines = S.PriceLines(S.Materials(20023))
	check(lines[1] == "Con i tuoi materiali: mancia (di solito 50s)" and lines[2] == "Con i miei: almeno 2g 40s + mancia", "the price lines with a history: " .. table.concat(lines, " / "))
	for _, l in ipairs(lines) do saw(l) end
	-- Kept: no name, no message.
	local saved = mock.serialize("AzerothCapitalDB", AzerothCapitalDB)
	for _, word in ipairs({ "Buyer", "Mixed", "Cliente", "Nobody", "Sussurro", "agi boots", "incantatore", "Realm" }) do
		check(not has(saved, word), "no other player's name or message in the saved variables: " .. word)
	end
	-- The cap.
	for i = 1, 205 do S.Log({ at = i, e = "x", m = 1, mats = "own" }) end
	-- (3 services and 205 more: the 8 oldest leave.)
	check(#services() == 200 and services()[1].at == 6, "200 services at most, the oldest leave")
	AzerothCapitalDB.characters[ME].services = nil
	check(#mock.chatSent == 0, "nothing sent")
end

-- ------------------------------------- self-test, command, minimap

do
	reset()
	trade("LF +7 agi boots", "Buyer")
	ns.Selftest(true)
	local chatRow, tradeRow, note
	for _, r in ipairs(AzerothCapitalDB.selftest.r) do
		if r.n == "Richieste di incantamento: la chat" then chatRow = r end
		if r.n == "Scambio: servizi di incantamento" then tradeRow = r end
	end
	for _, n in ipairs(AzerothCapitalDB.selftest.notes) do
		if has(n, "enchanting requests:") then note = n end
	end
	check(chatRow and chatRow.ok and saw(chatRow.x) == "legge canali, sussurri, vicino e urla; 9 incantamenti che conosci", "the chat's row: " .. tostring(chatRow and chatRow.x))
	check(tradeRow and tradeRow.ok and saw(tradeRow.x) == "0 servizi registrati", "the trade's row: " .. tostring(tradeRow and tradeRow.x))
	check(note and has(note, "listed now") and has(note, "chat skipped 2 (Encounter)") and has(note, "secret 1") and has(note, "9 enchants known")
		and has(note, "trade completion read from message") and has(note, "trade messages seen: ERR_TRADE_COMPLETE, ERR_TRADE_TARGET_BAG_FULL"), "the note: " .. tostring(note))
	mock.chatLockdown = true
	ns.Selftest(true)
	for _, r in ipairs(AzerothCapitalDB.selftest.r) do
		if r.n == "Richieste di incantamento: la chat" then chatRow = r end
	end
	check(chatRow.ok and saw(chatRow.x) == "in pausa ora: il gioco limita la chat agli addon (chat)", "the lockdown said: " .. chatRow.x)
	mock.chatLockdown = false
	local saved = C_EventUtils.IsEventValid
	C_EventUtils.IsEventValid = function(e) return e ~= "CHAT_MSG_YELL" end
	check(S.SelftestRows()[1].ok == false and S.SelftestRows()[1].x == "spento: manca CHAT_MSG_YELL", "an event this client lacks")
	C_EventUtils.IsEventValid = saved
	local get = GetTargetTradeMoney
	GetTargetTradeMoney = nil
	check(S.SelftestRows()[2].ok == false and S.SelftestRows()[2].x == "spento: manca GetTargetTradeMoney", "a trade function this client lacks")
	GetTargetTradeMoney = get
	check(#ns.MissingFiles() == 0, "Services.lua is in the .toc")
	-- /ac ench, /ac help all, the minimap's tooltip.
	S.frame:Hide()
	ns.Command("ench")
	check(S.frame:IsShown(), "/ac ench opens the panel")
	ns.Command("ench")
	check(not S.frame:IsShown(), "and closes it")
	mock.printed = {}
	ns.Command("help all")
	local line
	for _, l in ipairs(mock.printed) do if has(l, "/ac ench") then line = l end end
	check(saw(line) ~= nil, "/ac help all lists it")
	local tt = mock.newTooltip()
	ns.MinimapButton.Tooltip(tt)
	local count
	for _, l in ipairs(tt.lines) do if has(l, "Richieste di incantamento") then count = l end end
	check(saw(count) == "Richieste di incantamento: 1 · /ac ench", "the minimap's line: " .. tostring(count))
	reset()
	tt = mock.newTooltip()
	ns.MinimapButton.Tooltip(tt)
	check(not has(table.concat(tt.lines, "\n"), "Richieste di incantamento"), "no line without requests")
end

-- ---------------------------------------------------------- in English

do
	reset()
	ns.SetLanguage("en")
	bags[DREAM] = 2
	trade("cerco incantamento stivali agilità +7", "Cliente")
	S.Show()
	local b = S.frame.rows[1]
	check(has(saw(b.head:GetText()), "Cliente · just now · Trade"), "English head: " .. tostring(b.head:GetText()))
	check(has(saw(b.mats:GetText()), "missing: 6 Polvere di Sogno (1g 80s)"), "English materials: " .. tostring(b.mats:GetText()))
	check(saw(b.price:GetText()) == "With your materials: tip as you like · With mine: at least 2g 40s + tip", "English price: " .. tostring(b.price:GetText()))
	check(saw(S.ReplyText(rowOf("Cliente"))) == "Ciao! Posso farti Enchant Boots - Greater Agility. Con i tuoi materiali: mancia libera. Con i miei: almeno 2g 40s + mancia. Aprimi lo scambio quando vuoi.",
		"an Italian request is answered in Italian: " .. S.ReplyText(rowOf("Cliente")))
	check(saw(S.ReplyText(rowOf("Cliente"), "en")):sub(1, 3) == "Hi!", "and can be in English")
	check(saw(S.AdText()) == "Enchanter available: Weapon Crusader, Chest Greater Stats, Boots Greater Stamina, Boots Greater Agility, Bracer Stamina. With your materials: a tip. Whisper me!", "the English ad: " .. S.AdText())
	check(saw(S.MaterialsText(nil)) == "materials not known: open the Enchanting window once", "no materials known")
	mock.now = mock.now + 61
	check(S.Age(mock.now - 61) == "1 min ago" and S.Age(mock.now - 600) == "10 min ago", "ages in English")
	ns.SetLanguage("it")
	check(S.Age(mock.now - 61) == "1 minuto fa" and S.Age(mock.now - 600) == "10 minuti fa", "and in Italian")
	reset()
end

-- --------------------------------------------- the game's own glyphs

do
	local bad = {}
	for _, s in ipairs(seen) do
		for _, g in ipairs({ "≤", "−", "✓", "▲", "→", "superat", "tetto", "set completo", " craft", "Maiusc +", "0 min fa", "+0c", "Crealo" }) do
			if has(s, g) then bad[#bad + 1] = g .. " in: " .. s end
		end
	end
	check(#bad == 0, "no glyph the game's fonts lack, no word the Italian client uses otherwise: " .. table.concat(bad, " | "))
	check(#seen > 25, "and enough was read to say so: " .. #seen)
end

check(#mock.chatSent == 0, "SendChatMessage never called")
check(#mock.violations == 0, "no restricted call: " .. table.concat(mock.violations, "; "))
check(#(AzerothCapitalDB.errors or {}) == 0, "no error recorded: " .. table.concat((function() local t = {} for _, e in ipairs(AzerothCapitalDB.errors or {}) do t[#t + 1] = e.m end return t end)(), " | "))

io.write(string.format("services tests: %d passed, %d failed\n", passed, failures))
if failures > 0 then os.exit(1) end
